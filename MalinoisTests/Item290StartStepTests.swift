//
//  Item290StartStepTests.swift
//  MalinoisTests
//
//  What Malinois does at each start, beside looking at what an earlier run left: it listens for what the event log's limit removed, tries
//  the automatic re-arm that is owed, sends what waits for iCloud, and reads iCloud. Once, in that order, and not while its parts are still
//  being joined. And what is written while they are, such as the entry of an armed session that was cut off, reaches iCloud and the watch
//  as one record and one alert, though two ways lead there. Should Malinois come on screen before that work had its turn, the screen
//  brings it.
//

import CloudKit
import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item290StartStepTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290StartStep")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Once, in order, and not while Malinois is built

    /// The pieces of a start's work as they come.
    @MainActor private final class Pieces {
        static let all = ["listens, re-arms", "sends", "has sent", "reads iCloud"]

        private(set) var seen: [String] = []
        private var listening: AnyCancellable?

        /// Hears `phone` from here on. `waiting`: the event that waits for iCloud.
        init(_ phone: Phone, waiting: Event) {
            listening = phone.engine.armedSessionToldForTesting.sink { [weak self, store = phone.store] session in
                guard session.phase == .guidedAccessCheck else { return }
                self?.seen.append(store.onCountEviction == nil ? "re-arms, with nobody listening for removals" : "listens, re-arms")
            }
            phone.engine.sweepUploadForTesting = { [weak self] event in
                guard event.id == waiting.id else { return (.synced, nil) }
                self?.seen.append("sends")
                try? await Task.sleep(for: .milliseconds(50))
                self?.seen.append("has sent")
                return (.synced, nil)
            }
            phone.engine.cloudFetchForTesting = { [weak self] _ in
                self?.seen.append("reads iCloud")
                return ([], true)
            }
            phone.engine.cloudPresenceForTesting = { Set($0) }
        }
    }

    /// `phone` has just been built, and nothing of the start's work has begun: the log's removals have no listener, the phone is disarmed
    /// with its re-arm still owed, and iCloud is not asked.
    private func assertNothingHasBegun(_ phone: Phone, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(phone.store.onCountEviction, "\(what): nobody listens for removals yet", file: file, line: line)
        XCTAssertEqual(phone.engine.state, .disarmed, "\(what): nor does the re-arm begin", file: file, line: line)
        XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "\(what): which stays owed", file: file, line: line)
        XCTAssertNil(Item290Mark.saved()[.lastReArm], "\(what): and was not tried", file: file, line: line)
        XCTAssertFalse(phone.engine.pendingSweepActive, "\(what): nothing is sent", file: file, line: line)
        XCTAssertFalse(phone.engine.cloudRestoreInProgress, "\(what): and iCloud is not read", file: file, line: line)
    }

    /// The start's work comes to its end, each of its pieces once and in order, and what the log's limit took is said once.
    private func assertAllIsDoneOnce(_ phone: Phone, _ pieces: Pieces, _ what: String,
                                     file: StaticString = #filePath, line: UInt = #line) async throws {
        try await waitForTheEnd(phone, pieces, what, file: file, line: line)
        XCTAssertEqual(pieces.seen, Pieces.all, "\(what): each once, in order", file: file, line: line)
        XCTAssertEqual(phone.engine.state, .arming, "\(what): the re-arm's countdown runs", file: file, line: line)
        XCTAssertEqual(phone.engine.launchPullsEndedForTesting, 1, "\(what): iCloud was read once", file: file, line: line)
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == "unsyncedRemoved" }.count, 1, "\(what): said once",
                       file: file, line: line)
    }

    /// Waits until iCloud was read and what the log's limit took was said.
    private func waitForTheEnd(_ phone: Phone, _ pieces: Pieces, _ what: String, file: StaticString, line: UInt) async throws {
        let done = await Item265Rig.waitUntil(timeout: 15) {
            phone.engine.launchPullsEndedForTesting > 0 && phone.store.events.contains { $0.stateChange == "unsyncedRemoved" }
        }
        XCTAssertTrue(done, "\(what): the end of it: \(pieces.seen)", file: file, line: line)
        // Once that entry is on disk, Malinois notes that it was said today. Waited for here: written after this test's end, the note
        // would keep the next test's entry away.
        let noted = await Item265Rig.waitUntil(timeout: 15) { phone.engine.lastUnsyncedRemovalMarker != nil }
        XCTAssertTrue(noted, "\(what): noted as said today - a control", file: file, line: line)
        try await Task.sleep(for: .milliseconds(300))
    }

    /// An event log over its limit, with a re-arm owed and an event that waits for iCloud. As Malinois's parts are built nothing of
    /// the four begins. A moment later all four are done, each once, and each only after the one before it: the read of iCloud not before
    /// the sending has ended. Nothing here says that Malinois is on screen, since a push can start it with no screen, and it sends and reads
    /// then too.
    func testAStartDoesItsFourPiecesOnceInOrderAndNoneWhileMalinoisIsBuilt() async throws {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let (oldest, waiting) = try logOverItsLimit(enrollment)
        Item290Mark.put([.reArmOwed: NSNumber(value: true)])
        let phone = start(enrollment)
        XCTAssertTrue(phone.store.removalsAwaitingReport.contains(oldest.id), "the limit took the oldest as the log was read - a control")
        assertNothingHasBegun(phone, "while it is built")
        try await assertAllIsDoneOnce(phone, Pieces(phone, waiting: waiting), "a moment later")
    }

    /// Started by a push, Malinois is in the background and has no screen. It listens, sends and reads iCloud all the same; the re-arm stays
    /// owed, untried, since nobody could see its countdown or cancel it. As Malinois comes on screen it begins, once, and nothing else is
    /// done again.
    func testAStartInTheBackgroundLeavesTheReArmForTheScreen() async throws {
        MonitoringEngine.onScreenForTesting = false
        defer { MonitoringEngine.onScreenForTesting = nil }
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let (_, waiting) = try logOverItsLimit(enrollment)
        Item290Mark.put([.reArmOwed: NSNumber(value: true)])
        let phone = start(enrollment)
        let pieces = Pieces(phone, waiting: waiting)
        try await waitForTheEnd(phone, pieces, "in the background", file: #filePath, line: #line)
        XCTAssertEqual(pieces.seen, Array(Pieces.all.dropFirst()), "in the background: all but the re-arm")
        XCTAssertEqual(phone.engine.state, .disarmed, "in the background: no countdown")
        XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "in the background: the re-arm stays owed")
        XCTAssertNil(Item290Mark.saved()[.lastReArm], "in the background: and was not tried")
        MonitoringEngine.onScreenForTesting = nil
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.state, .arming, "on screen, the re-arm begins")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(pieces.seen, Array(Pieces.all.dropFirst()) + Pieces.all.prefix(1), "on screen: the re-arm alone, once")
    }

    /// iOS says that Malinois is in front a moment before there is a first screen to hear it. The re-arm that is owed begins all the same, by the start's own
    /// step, and once: the notice of a later return begins no second one. A guard.
    func testAReArmBeginsThoughNoScreenHeardThatMalinoisIsInFront() async throws {
        try Item290AppOnScreen.setPIN()
        MonitoringEngine.holdsTheStartsStepForTesting = true
        defer { MonitoringEngine.holdsTheStartsStepForTesting = false }
        defer { KeychainService.wipeStalePINData() }
        Item290Mark.put([.reArmOwed: NSNumber(value: true)])
        let phone = start(try await Item265Rig.verifiedEnrollment())
        var countdowns = 0
        let told = phone.engine.armedSessionToldForTesting.sink { if $0.phase == .guidedAccessCheck { countdowns += 1 } }
        defer { told.cancel() }
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        let app = try Item290AppOnScreen(phone.engine, phone.store)
        defer { app.close() }
        app.draw()
        XCTAssertEqual(phone.engine.state, .disarmed, "nobody heard the notice")
        XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "and the re-arm stays owed")
        phone.engine.letTheStartsStepGoForTesting()
        let begun = await Item265Rig.waitUntil(timeout: 5) { phone.engine.state == .arming }
        XCTAssertTrue(begun, "the start's own step begins it: \(phone.engine.state)")
        await app.cover()
        await app.uncover()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(countdowns, 1, "and the notice of a later return begins no second one")
        XCTAssertEqual(phone.engine.state, .arming)
    }

    /// Malinois comes on screen before the start's step had its turn: the screen brings the step, so that a re-arm which is owed is never
    /// left waiting with nothing that says so. The same four pieces, once, in the same order, though the screen sends what waits as well,
    /// and nothing more when the step's own turn comes after all.
    func testAScreenBeforeTheStartsStepBringsItOnce() async throws {
        try await aScreenBeforeTheStep(leaving: [.reArmOwed: NSNumber(value: true)], unlocked: true)
    }

    /// The same on a phone that was still locked as Malinois was built, and whose armed session was cut off: the screen is then also what
    /// lets the start look at what was left, and that look sends too.
    func testAScreenThatEndsALockedStartsWaitBringsTheStepOnce() async throws {
        try await aScreenBeforeTheStep(leaving: [.armed: NSNumber(value: 0.5), .session: UUID().uuidString as NSString], unlocked: false)
    }

    private func aScreenBeforeTheStep(leaving marks: [Item290Mark: NSObject], unlocked: Bool) async throws {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let (_, waiting) = try logOverItsLimit(enrollment)
        Item290Mark.put(marks)
        let phone = start(enrollment, unlocked: unlocked)
        XCTAssertNil(phone.store.onCountEviction, "the step has not had its turn - a control")
        XCTAssertEqual(phone.engine.launchRecoveryWaiting, !unlocked, "a locked phone's start waits - a control")
        let pieces = Pieces(phone, waiting: waiting)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.state, .arming, "on screen, the re-arm begins")
        try await assertAllIsDoneOnce(phone, pieces, "the screen first")
    }

    /// The step first, then the screen, twice: nothing of the start's work is done again.
    func testAScreenAfterTheStartsStepRepeatsNothing() async throws {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let (_, waiting) = try logOverItsLimit(enrollment)
        Item290Mark.put([.reArmOwed: NSNumber(value: true)])
        let phone = start(enrollment)
        let pieces = Pieces(phone, waiting: waiting)
        try await assertAllIsDoneOnce(phone, pieces, "the step first")
        for _ in 0..<2 {
            phone.engine.handleScenePhase(true)
            try await assertAllIsDoneOnce(phone, pieces, "then the screen")
        }
    }

    /// Posts iOS's notices that Malinois is on screen and the phone unlocked as soon as the setting `key` is gone.
    @MainActor private final class Notices {
        private(set) var posted = false
        private var token: NSObjectProtocol?

        init(onceGone key: String) {
            token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
                guard Thread.isMainThread else { return }   // another part of iOS, on a thread of its own
                MainActor.assumeIsolated {
                    guard let self, !self.posted, UserDefaults.standard.object(forKey: key) == nil else { return }
                    self.posted = true
                    NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
                    NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
                }
            }
        }

        func end() {
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
        }
    }

    /// iOS says that Malinois is on screen, and the phone unlocked, while its parts are still being built: nothing begins inside the
    /// building all the same, and all of it a moment later. The notices come as the end of the building removes an old version's setting.
    func testANoticeOfTheScreenWhileMalinoisIsBuiltBeginsNothing() async throws {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let (_, waiting) = try logOverItsLimit(enrollment)
        Item290Mark.put([.reArmOwed: NSNumber(value: true)])
        let oldSetting = "com.malinois.guidedAccess.atLastDisarm"
        UserDefaults.standard.set(true, forKey: oldSetting)
        defer { UserDefaults.standard.removeObject(forKey: oldSetting) }
        let notices = Notices(onceGone: oldSetting)
        let phone = start(enrollment, unlocked: false)
        XCTAssertTrue(notices.posted, "the notices came inside the building - a control")
        notices.end()
        assertNothingHasBegun(phone, "while it is built")
        try await assertAllIsDoneOnce(phone, Pieces(phone, waiting: waiting), "a moment later")
    }

    /// The automatic re-arm waits for the start's own step, whatever else would let it go: iOS already calls the phone unlocked.
    /// Neither a re-arm owed from an earlier start nor the one that this start owes for an armed session that
    /// was cut off begins while Malinois is built. Held back, it is no try: it stays owed, and the time of the last try is not noted. The step
    /// then begins it.
    func testAReArmNeverBeginsWhileMalinoisIsBuilt() async throws {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let found: [(String, [Item290Mark: NSObject])] = [
            ("owed from an earlier start", [.reArmOwed: NSNumber(value: true)]),
            ("owed for a stop found at this one", [.armed: NSNumber(value: 0.5), .session: UUID().uuidString as NSString])]
        for (what, marks) in found {
            Item290Mark.put(marks)
            let phone = start(enrollment)
            assertNothingHasBegun(phone, what)
            let begun = await Item265Rig.waitUntil(timeout: 15) { phone.engine.state == .arming }
            XCTAssertTrue(begun, "\(what): the start's step begins it")
            XCTAssertTrue(phone.engine.armWasAutoRecovered, "\(what): the automatic one")
            XCTAssertNil(Item290Mark.saved()[.reArmOwed], "\(what): owed no more")
            phone.engine.disarm()
        }
    }

    // MARK: - An entry written while Malinois is built

    /// An armed session that was cut off is recorded while Malinois is still being built. Two ways lead from there to iCloud, the entry's
    /// own and the start's sending of what waits: one record of it lands, never two saves of it at a time, and the watch hears once.
    func testAStopWrittenWhileMalinoisIsBuiltIsOneRecordAndOneAlert() async throws {
        let session = UUID().uuidString
        let found = try await written(leaving: [.armed: NSNumber(value: 0.5), .session: session as NSString]) { $0.interrupted == true }
        XCTAssertEqual(found.landed, ["meta-v2-" + found.entry.id.uuidString], "one record, whose creation is the other devices' alert")
        XCTAssertEqual(found.watch.map(\.eventID), [found.entry.id], "and one alert to the watch")
    }

    /// The same for an entry that alerts nobody: a countdown that was cut off.
    func testAnEntryWrittenWhileMalinoisIsBuiltIsOneRecordAndNoAlert() async throws {
        let found = try await written(leaving: [.countdown: NSNumber(value: true)]) { $0.stateChange == "armingInterrupted" }
        XCTAssertEqual(found.landed, ["state-v2-" + found.entry.id.uuidString], "one record, and no alert's beside it")
        XCTAssertEqual(found.watch.count, 0, "nothing to the watch")
    }

    /// Malinois started on `marks`, until its start's work is over: the entry it wrote, the names that landed in iCloud, each once, and
    /// what the watch was sent.
    private func written(leaving marks: [Item290Mark: NSObject], file: StaticString = #filePath, line: UInt = #line,
                         _ wanted: (Event) -> Bool) async throws -> (entry: Event, landed: Set<String>, watch: [WatchAlertMessage]) {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        Item290Mark.put(marks)
        let phone = start(enrollment)
        let entry = try XCTUnwrap(phone.store.events.first(where: wanted), "written while it is built - a control", file: file, line: line)
        XCTAssertEqual(phone.store.events.count, 1, "and nothing else - a control", file: file, line: line)
        phone.engine.cloudFetchForTesting = { _ in ([], true) }
        phone.engine.cloudPresenceForTesting = { Set($0) }
        let done = await Item265Rig.waitUntil(timeout: 15) {
            phone.engine.launchPullsEndedForTesting > 0 && !phone.engine.pendingSweepActive
                && phone.store.events.first(where: { $0.id == entry.id })?.cloudSyncState == .synced
        }
        XCTAssertTrue(done, "sent: \(phone.saves.landed)", file: file, line: line)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(phone.store.events.filter(wanted).count, 1, "one entry in the log", file: file, line: line)
        XCTAssertEqual(phone.saves.atOnce, [], "no record saved twice at a time", file: file, line: line)
        return (entry, Set(phone.saves.landed), phone.watch.sent)
    }

    // MARK: - A start

    /// What was sent to the watch.
    @MainActor private final class Watch {
        var sent: [WatchAlertMessage] = []
    }

    /// Every save of a record in iCloud, each taking a moment, and the names that two saves had under way at a time.
    @MainActor private final class Saves {
        private(set) var landed: [String] = []
        private(set) var atOnce: Set<String> = []
        private var underWay: [String: Int] = [:]

        func save(_ records: [CKRecord]) async {
            let names = records.map(\.recordID.recordName)
            for name in names {
                underWay[name, default: 0] += 1
                if underWay[name, default: 0] > 1 { atOnce.insert(name) }
            }
            try? await Task.sleep(for: .milliseconds(30))
            for name in names { underWay[name, default: 1] -= 1 }
            landed += names
        }
    }

    private struct Phone {
        let engine: MonitoringEngine
        let store: EventStore
        let relay: WatchAlertRelay
        let saves: Saves
        let watch: Watch
    }

    /// Malinois as it starts on what is on disk: its event log first, then the watch's alerts, then the engine. It finds a phone that iOS
    /// already calls unlocked, so that what an earlier run left is looked at while it is built, unless `unlocked` says otherwise. iCloud's
    /// answers are stood in for.
    private func start(_ enrollment: CloudEnrollment, unlocked: Bool = true) -> Phone {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        settings.enabledSensors = [.touch, .motion]
        settings.notifyOtherDevices = true
        settings.cloudBackup = true
        let saves = Saves(), watch = Watch()
        let cloud = Item265Rig.cloud(enrollment: enrollment, saves: Item265Saves(), checks: Item265Checks())
        cloud.saveAttemptForTesting = { records in await saves.save(records) }
        let store = EventStore()
        let relay = WatchAlertRelay(store: store, settings: settings, send: { watch.sent.append($0) })
        relay.start()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud, camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          protectedDataAvailable: { unlocked }, thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.outputVolumeForTesting = { 1.0 }
        engine.batteryForTesting = { (level: 0.9, state: .unplugged) }
        engine.devicePasscodeMissingForTesting = false
        return Phone(engine: engine, store: store, relay: relay, saves: saves, watch: watch)
    }

    /// An event log on disk with one incident more than its limit. The oldest and the newest were meant for iCloud and never reached it: the
    /// oldest is what the limit takes as the log is read, and the newest still waits to be sent. Those between stay on this phone.
    private func logOverItsLimit(_ enrollment: CloudEnrollment) throws -> (oldest: Event, waiting: Event) {
        XCTAssertNil(UserDefaults.standard.object(forKey: MonitoringEngine.lastMarkerAtKey), "nothing was said today yet - a control")
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let now = Date()
        let log = (0...EventStore.maxIncidentEvents).map { index in
            let at = now.addingTimeInterval(-Double(index + 60))
            var event = Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .pending)
            if index > 0, index < EventStore.maxIncidentEvents { event.keptLocal = true }
            return event
        }
        let waiting = log[0], oldest = log[EventStore.maxIncidentEvents]
        enrollment.registerLocalEvent(waiting)
        enrollment.registerLocalEvent(oldest)
        try JSONEncoder().encode(log).write(to: root.appendingPathComponent(Item290Stop.logName))
        return (oldest, waiting)
    }
}
