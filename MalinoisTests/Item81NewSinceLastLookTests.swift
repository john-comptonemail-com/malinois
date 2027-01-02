//
//  Item81NewSinceLastLookTests.swift
//  MalinoisTests
//
//  BACKLOG 81 (1.4, the owner's ruling 2026-09-25: option 3): Home's Event Log button counts what
//  is new since the owner last looked, "Event Log (3 new)", hidden at 0, instead of a total that
//  leaves out arm/disarm and sticks at the cap. The owner's ruling 2026-09-26: the app remembers
//  which records were in the log when it was last opened or closed ("remember what I've seen"),
//  so a record that reaches this phone late still counts; the log's history when the feature
//  arrives counts as seen, and so does a restore into an empty log. Written before the change,
//  red at that commit. The launch-pull tests (the 1.4 review, item 89, C1) were written before
//  their fix and were red at that commit too; they drive the pull through the engine's iCloud
//  stand-in.
//

import XCTest
import SwiftUI
@testable import Malinois

@MainActor
final class Item81NewSinceLastLookTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem81-")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func tamper(_ secondsAgo: TimeInterval = 0) -> Event {
        let at = Date().addingTimeInterval(-secondsAgo)
        return Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .localOnly)
    }

    private func armed() -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .localOnly, stateChange: "armed")
    }

    private func disarmed() -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .localOnly, stateChange: "disarmed")
    }

    /// Another device's tamper, as a pull from iCloud brings it. A negative age is a time after now.
    private func mirror(_ secondsAgo: TimeInterval) -> Event {
        let at = Date().addingTimeInterval(-secondsAgo)
        return Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced,
                     sourceDevice: "iPhone Air")
    }

    /// One launch of a Pro phone: the log as the last launch left it, the start's own step,
    /// and the launch pull in it, answered by `records` when it reaches
    /// iCloud (`reached`) and by nothing when it does not. Returns once the pull has merged what
    /// came back, with the store and how many records the pull asked for.
    private func launch(iCloud records: [Event], reached: Bool) async -> (store: EventStore, asked: Int?) {
        let store = EventStore()
        let engine = TestIsolation.trackHeld(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store,
                                                              cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                              timing: EngineCharacterizationTests.fastTiming))
        var asked: Int?
        engine.cloudFetchForTesting = { limit in
            asked = limit
            return (reached ? records : [], reached)
        }
        engine.letTheStartsStepGoForTesting()
        let deadline = Date().addingTimeInterval(5)
        while (asked == nil || engine.cloudRestoreInProgress) && Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNotNil(asked, "the launch pull ran")
        return (store, asked)
    }

    // MARK: - The rule

    /// Pure: the records Home counts (everything but arm/disarm and the other state records)
    /// that the owner has not seen; nothing is new until the seen mark exists.
    func testNewMeansNotSeenAndNotAStateRecord() {
        let seenTamper = tamper(60), newTamper = tamper(), state = armed()
        let events = [newTamper, state, seenTamper]
        XCTAssertEqual(EventStore.newRecordCount(in: events, seen: [seenTamper.id]), 1, "the unseen tamper only")
        XCTAssertEqual(EventStore.newRecordCount(in: events, seen: []), 2, "state records never count")
        XCTAssertEqual(EventStore.newRecordCount(in: events, seen: nil), 0, "no mark yet: nothing is new")
    }

    /// Pure: the button's words. No em-dash, hidden at 0.
    func testTheButtonSaysHowManyAreNew() {
        XCTAssertEqual(HomeView.eventLogTitle(newCount: 0), "Event Log")
        XCTAssertEqual(HomeView.eventLogTitle(newCount: 1), "Event Log (1 new)")
        XCTAssertEqual(HomeView.eventLogTitle(newCount: 3), "Event Log (3 new)")
    }

    /// Pure (item 89, C1): what a pull inserts is history when it is dated before the install
    /// (a reinstall, or a new device on the account); anything later is news.
    func testHistoryIsWhatPredatesTheInstall() {
        let installedAt = Date()
        let before = mirror(60), after = mirror(-60)
        XCTAssertEqual(EventStore.historyIDs(inserted: [before, after], installedAt: installedAt), [before.id])
    }

    /// Pure (item 89, C1): the launch pull asks for everything while a restore is owed, however
    /// many rows the log gained meanwhile, as it does for an empty log; one page otherwise.
    func testTheLaunchPullAsksForEverythingWhileARestoreIsOwed() {
        XCTAssertEqual(MonitoringEngine.launchSyncLimit(localEventCount: 2, restoreOwed: true, cap: 500, page: 100), 500)
        XCTAssertEqual(MonitoringEngine.launchSyncLimit(localEventCount: 2, restoreOwed: false, cap: 500, page: 100), 100)
        XCTAssertEqual(MonitoringEngine.launchSyncLimit(localEventCount: 0, restoreOwed: false, cap: 500, page: 100), 500)
    }

    // MARK: - The store

    /// Opening the log (the mark) and what comes after it.
    func testRecordsAfterTheLogWasOpenedAreNewAndStateRecordsAreNot() {
        let store = EventStore()
        store.add(tamper(120))
        store.markAllSeen()
        XCTAssertEqual(store.newRecordCount, 0, "just looked")
        store.add(tamper())
        XCTAssertEqual(store.newRecordCount, 1, "one tamper since")
        store.add(armed())
        XCTAssertEqual(store.newRecordCount, 1, "an arm is not news")
        store.markAllSeen()
        XCTAssertEqual(store.newRecordCount, 0, "looked again")
    }

    /// A log with entries and no mark of what was read: nobody can say, so nothing counts as read (ADR 0140). The mark could not be saved, as on a full
    /// iPhone; or the log is one of 1.3.x, whose old events then read as new, once. Until 1.18 all of it counted as read, and hid whatever had happened.
    func testWhereNothingSaysWhatWasReadNothingCountsAsRead() throws {
        let before = EventStore()
        for age in [300.0, 200, 100] { before.add(tamper(age)) }
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(EventStore.seenFileName))   // a 1.3.x folder
        let updated = EventStore()
        XCTAssertEqual(updated.newRecordCount, 3)
        updated.add(tamper())
        XCTAssertEqual(updated.newRecordCount, 4)
        updated.markAllSeen()
        XCTAssertEqual(EventStore().newRecordCount, 0, "and once it was read, it is")
    }

    /// Someone handles a new phone while its clock is set back, before the first full pull from iCloud: what that pull brings
    /// from before the install is history, and this phone's own incident stays new (BACKLOG 290, the audit's 20).
    func testARestoreLeavesThisPhonesOwnIncidentNewThoughItsClockWasSetBack() {
        let store = EventStore()
        XCTAssertNotNil(store.restoreOwedSince, "a new install owes a restore - a control")
        store.add(tamper(3600))
        XCTAssertEqual(store.newRecordCount, 1, "new, though dated before the install - a control")
        store.mergeFromCloud([mirror(7200)])
        XCTAssertEqual(store.events.count, 2, "the older record came in - a control")
        XCTAssertEqual(store.newRecordCount, 1, "this phone's own incident is still new; the restored one is history")
    }

    /// The mark is kept with the log, so a relaunch does not forget what the owner saw.
    func testTheMarkSurvivesARelaunch() {
        let first = EventStore()
        first.add(tamper(200))
        first.add(tamper(100))
        first.markAllSeen()
        first.add(tamper())
        let relaunched = EventStore()
        XCTAssertEqual(relaunched.newRecordCount, 1, "two seen before the relaunch, one new")
    }

    /// "(1 new)" on Home goes as the log opens, so the log's own rows say which they are, for that visit: the records Home counted,
    /// and those that come while the log is open; not an arm, which Home never counts; and none at the next visit (BACKLOG 290's
    /// number 19; the owner's word, 2026-12-22). Red: no row said it.
    func testTheEventLogsRowsSayWhichAreNewForThatVisit() throws {
        let store = EventStore()
        store.completeRestore()
        store.add(tamper(300))
        store.markAllSeen()
        store.add(tamper(200))
        store.add(armed())
        store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .localOnly,
                        stateChange: Event.unlockEnrollmentChangedKind))
        XCTAssertEqual(store.newRecordCount, 2, "a control: a tamper, and the one status entry of its kind that Home counts")
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        func marks() throws -> Int {
            try shownOnScreen(NavigationStack { EventLogView() }.environmentObject(store).environmentObject(engine)
                .environmentObject(engine.cloud).environmentObject(engine.settings))
                .shown.filter { $0 == "New" }.count
        }
        var presented = false
        let route = HomeView.eventLogPresentation(Binding(get: { presented }, set: { presented = $0 }), store: store)
        route.wrappedValue = true
        XCTAssertEqual(store.newRecordCount, 0, "a control: Home's count has gone")
        XCTAssertEqual(try marks(), 2, "what was new as the log opened")
        store.mergeFromCloud([mirror(100)])
        XCTAssertEqual(try marks(), 3, "and what came during the visit")
        store.markSeenByATouch()   // a finger on the list
        XCTAssertEqual(try marks(), 3, "read, and still marked for this visit")
        store.markSeenByATouch()   // and one on Back
        route.wrappedValue = false
        route.wrappedValue = true
        XCTAssertEqual(try marks(), 0, "the next visit")
        route.wrappedValue = false
    }

    /// The authenticated route must clear the badge before publishing the new screen,
    /// without waiting for SwiftUI's appearance/disappearance callbacks to catch up.
    func testLogNavigationClearsSeenCountBeforePublishingOpenAndClose() {
        let store = EventStore()
        store.completeRestore()
        store.add(tamper())
        var presented = false
        var countsAtTransition: [Int] = []
        let destination = Binding(get: { presented }, set: {
            countsAtTransition.append(store.newRecordCount)
            presented = $0
        })
        let route = HomeView.eventLogPresentation(destination, store: store)
        route.wrappedValue = true  // called only after PIN/biometric success
        XCTAssertTrue(presented)
        XCTAssertEqual(countsAtTransition, [0], "the opening screen must observe the cleared count")
        store.mergeFromCloud([mirror(600)])  // a delayed arrival during the visit
        route.wrappedValue = false          // Back or backgrounding
        XCTAssertFalse(presented)
        XCTAssertEqual(countsAtTransition, [0, 1], "nobody touched the list after it came: Home still counts it")
        XCTAssertEqual(store.newRecordCount, 1)
        route.wrappedValue = true
        store.mergeFromCloud([mirror(500)])
        store.markSeenByATouch()            // a finger on the list
        store.markSeenByATouch()            // and one on Back
        route.wrappedValue = false
        XCTAssertEqual(countsAtTransition.last, 0, "Home must see zero on the first return")
        XCTAssertEqual(store.newRecordCount, 0)
    }

    /// A delayed cloud pull that completes after the visit remains unread. Neither a
    /// duplicate dismissal nor a cancelled PIN request is permission to mark it seen.
    func testLateCloudArrivalAfterLogExitStaysNewUntilNextAuthenticatedVisit() async {
        let store = EventStore()
        store.completeRestore()
        var presented = true
        let route = HomeView.eventLogPresentation(Binding(get: { presented }, set: { presented = $0 }), store: store)
        route.wrappedValue = false
        await Task.yield()   // stand in for the suspended pull resuming after navigation
        store.mergeFromCloud([mirror(3600)])
        XCTAssertEqual(store.newRecordCount, 1)
        route.wrappedValue = false   // already closed / PIN cancelled
        XCTAssertEqual(store.newRecordCount, 1, "closing an area that was never reopened cannot acknowledge news")
        route.wrappedValue = true
        XCTAssertEqual(store.newRecordCount, 0, "one authenticated visit suffices")
        route.wrappedValue = false
        XCTAssertEqual(store.newRecordCount, 0)
    }

    // MARK: - The launch pull (the 1.4 review, item 89, C1)

    /// The review's case. A reinstall whose first launch cannot reach iCloud (offline); the owner
    /// arms and disarms; the next launch reaches it. What comes down from before the install is
    /// history, whatever the log gained meanwhile; another device's tamper since the install is
    /// news; and the pull asks for everything, as a restore does.
    func testARestoreThatWaitsPastTheFirstArmIsStillHistory() async {
        let first = await launch(iCloud: [], reached: false)
        first.store.add(armed())
        first.store.add(disarmed())
        let fromBefore = (1...5).map { mirror(Double($0) * 3600) }   // hours before the install
        let next = await launch(iCloud: fromBefore + [mirror(-60)], reached: true)
        XCTAssertEqual(next.store.newRecordCount, 1, "five old tampers are history; the one since the install is news")
        XCTAssertEqual(next.asked, EventStore.maxEvents, "the owed restore asks for everything, not one page")
    }

    /// A phone that only ever receives (the owner's everyday iPhone) keeps an empty log until the
    /// first mirror arrives. When that mirror comes down with a launch pull (its push missed), it
    /// is news: a log that is empty because nothing has happened yet is not a restore.
    func testTheFirstMirrorOnAPhoneThatOnlyReceivesIsNews() async {
        _ = await launch(iCloud: [], reached: true)   // the first launch: iCloud holds nothing yet
        let next = await launch(iCloud: [mirror(-60)], reached: true)
        XCTAssertEqual(next.store.newRecordCount, 1, "the first mirror is news")
    }

    /// A restore counts nothing from before the install (history, not news); once it is
    /// settled, what arrives counts, a late mirror from before the install included.
    func testARestoreIsHistoryButLaterMirrorsAreNews() {
        let store = EventStore()   // a new install: the log starts empty, so a restore is owed
        let restored = (1...5).map { mirror(Double($0) * 100) }
        store.mergeFromCloud(restored)
        XCTAssertEqual(store.newRecordCount, 0, "five restored, none new")
        store.completeRestore()
        store.mergeFromCloud([mirror(3600)])
        XCTAssertEqual(store.newRecordCount, 1, "once the restore is settled, another device's tamper is news")
    }

    /// The owed restore (item 89, C1) is noted when an install first reads an empty log, is still
    /// owed after a relaunch, whatever the log gained, and stays settled once settled.
    func testARestoreIsOwedByANewInstallUntilSettled() {
        let installed = EventStore()
        XCTAssertNotNil(installed.restoreOwedSince, "an empty log on the first read: a restore is owed")
        installed.add(armed())
        XCTAssertNotNil(EventStore().restoreOwedSince, "a relaunch still owes it")
        installed.completeRestore()
        XCTAssertNil(EventStore().restoreOwedSince, "settled, and it stays settled")
    }

    /// An update from 1.3.x: the log already holds records the first time it is read with the
    /// feature, so they are history and no restore is owed.
    func testAnUpdateOwesNoRestore() throws {
        let before = EventStore()
        before.add(tamper(100))
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        for name in [EventStore.seenFileName, EventStore.restoreOwedFileName] {   // a 1.3.x folder
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        XCTAssertNil(EventStore().restoreOwedSince)
    }

    // MARK: - A copy that changed after it was read (1.17's full review, astra-117-1)

    /// What another device's reader makes of `event` as it is now, through the app's own writer and reader.
    private func copy(of event: Event) throws -> Event {
        try XCTUnwrap(CloudExfiltrator.event(from: CloudExfiltrator.makeMetaRecord(event, deviceName: "iPhone Air", thumbnailURL: nil)), "a control: read")
    }

    /// A store that has the copy of `event`, read with the Event Log and closed again.
    private func readerOf(_ event: Event) throws -> EventStore {
        let store = EventStore()
        store.completeRestore()
        store.mergeFromCloud([try copy(of: event)])
        XCTAssertEqual(store.newRecordCount, 1, "a control: the first copy is news")
        store.markAllSeen(opening: true)
        store.markAllSeen()
        XCTAssertEqual(store.newRecordCount, 0, "a control: read")
        return store
    }

    /// The armed iPhone records a noise that persists; the other device's owner reads its copy. Then Device motion joins it, under the same ID. The fuller copy
    /// counts again, on Home, in the header and by "New" on its row, also after a new start. Read once more, and merged again as it is, it does not. The armed
    /// iPhone's own record is never concerned. Red: the change showed nowhere.
    func testACopyThatATripwireJoinedAfterItWasReadIsNewAgain() throws {
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        EventStore.rootOverrideForTesting = folder.appendingPathComponent("armed")
        let armedPhone = EventStore()
        armedPhone.completeRestore()
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.audio], cloudSyncState: .pending)
        event.persistentNoise = true
        armedPhone.add(event)
        armedPhone.markAllSeen()
        EventStore.rootOverrideForTesting = folder.appendingPathComponent("other")
        let other = try readerOf(event)
        event.triggeredSensors = [.motion, .audio]
        event.mediaFilename = "still.jpg"
        armedPhone.update(event)
        let fuller = try copy(of: XCTUnwrap(armedPhone.events.first))

        XCTAssertEqual(other.mergeFromCloud([fuller]), 1, "a control: it takes the place of the first")
        XCTAssertEqual(other.newRecordCount, 1, "Home counts it")
        let held = try XCTUnwrap(other.events.first)
        XCTAssertEqual(held.triggeredSensors, [.audio, .motion].sorted { $0.rawValue < $1.rawValue }, "a control")
        XCTAssertTrue(other.isNew(held), "its row says New")
        other.drainIOForTesting()
        XCTAssertEqual(EventStore().newRecordCount, 1, "after a new start")
        other.markAllSeen(opening: true)
        let words = try XCTUnwrap(EventLogHeader.Words(visit: other.openings.visit, events: other.events, seen: other.seenIDs, iCloud: .finished))
        XCTAssertEqual(words.since?.value, "1 event", "the header")
        XCTAssertTrue(other.isNew(held), "New for this visit")
        other.markAllSeen()
        XCTAssertEqual(other.mergeFromCloud([fuller]), 0, "the same copy again")
        XCTAssertEqual(other.newRecordCount, 0)

        XCTAssertEqual(armedPhone.mergeFromCloud([fuller]), 0, "the armed iPhone keeps its own")
        XCTAssertEqual(armedPhone.newRecordCount, 0)
        armedPhone.drainIOForTesting()
        other.drainIOForTesting()
    }

    /// Each change that is news to who has read the record, and each that is not: an upload's progress, a late photo, a flood's count, a wrong PIN after the
    /// first, and "You (disarm)", alone or with a tripwire or a wrong PIN beside it. Red: none was.
    func testOnlyATripwireMoreOrTheFirstWrongPINIsNewAgain() throws {
        func incident(_ sensors: [SensorType] = [.touch], _ change: (inout Event) -> Void = { _ in }) -> Event {
            var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: sensors, cloudSyncState: .pending)
            change(&event)
            return event
        }
        func photo(_ event: inout Event) { (event.mediaFilename, event.primaryCamera) = ("still.jpg", "front") }
        let cases: [(what: String, first: Event, change: (inout Event) -> Void, isNew: Bool)] = [
            ("a tripwire more", incident(), { photo(&$0); $0.triggeredSensors = [.touch, .motion] }, true),
            ("a tripwire more in a flood", incident { $0.sustainedCount = 2 }, { $0.sustainedCount = 30; $0.triggeredSensors = [.touch, .motion] }, true),
            ("its first wrong PIN", incident(), { $0.wrongPINCount = 1 }, true),
            ("Sound itself trips in a noise", incident([.audio]) { $0.persistentNoise = true }, { photo(&$0); $0.persistentNoise = nil }, true),
            ("a late photo", incident(), { photo(&$0) }, false),
            ("why there is no photo", incident(), { $0.captureFailure = CaptureFailureReason.cameraBusy.rawValue }, false),
            ("its upload's progress", incident(), { photo(&$0); $0.cloudSyncState = .synced; $0.uploadedMedia = ["front"] }, false),
            ("a flood's count", incident { $0.sustainedCount = 2 }, { $0.sustainedCount = 30 }, false),
            ("another wrong PIN", incident { $0.wrongPINCount = 1 }, { $0.wrongPINCount = 2 }, false),
            ("You (disarm)", incident(), { $0.ownerAttributed = true }, false),
            ("You (disarm) with a tripwire more", incident(), { $0.ownerAttributed = true; $0.triggeredSensors = [.touch, .motion] }, false),
            ("You (disarm) with a wrong PIN", incident(), { $0.ownerAttributed = true; $0.wrongPINCount = 1 }, false)
        ]
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        for (index, one) in cases.enumerated() {
            EventStore.rootOverrideForTesting = folder.appendingPathComponent("case\(index)")
            let store = try readerOf(one.first)
            var later = one.first
            one.change(&later)
            XCTAssertEqual(store.mergeFromCloud([try copy(of: later)]), 1, "a control, \(one.what): it is taken in")
            XCTAssertEqual(store.newRecordCount, one.isNew ? 1 : 0, one.what)
            store.drainIOForTesting()
        }
    }

    /// While a restore is owed, what is dated before the install is history, a copy that changes meanwhile too. A guard.
    func testARestoresCopyThatChangesIsStillHistory() throws {
        let store = EventStore()
        XCTAssertNotNil(store.restoreOwedSince, "a control: a new install")
        let at = Date().addingTimeInterval(-600)
        var event = Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .pending)
        store.mergeFromCloud([try copy(of: event)])
        XCTAssertEqual(store.newRecordCount, 0, "a control: history")
        event.triggeredSensors = [.touch, .motion]
        event.mediaFilename = "still.jpg"
        XCTAssertEqual(store.mergeFromCloud([try copy(of: event)]), 1, "a control: it is taken in")
        XCTAssertEqual(store.newRecordCount, 0)
    }
}
