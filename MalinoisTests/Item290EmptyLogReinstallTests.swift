//
//  Item290EmptyLogReinstallTests.swift
//  MalinoisTests
//
//  The empty Event Log after a reinstall (BACKLOG 290; the developer, 2026-12-23). Malinois notes at a launch that it was
//  reinstalled, and writes the entry that says so at the first Verify iCloud access or the first armed session (item 148's 5).
//  Until then the log is empty, and it said "No tamper events have been recorded." The empty log now says the entry's own
//  words first, and what it says of iCloud after them; a log that other entries have filled by then has the same sentence as
//  its first line. Through the real Event Log and the engine, iCloud's answers stood in.
//  Written before the change, red at that commit, except the tests named as guards.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290EmptyLogReinstallTests: XCTestCase {

    private static let title = "No events on this device yet"
    private static let reinstalled = "Malinois was reinstalled: its earlier event log was deleted with the app."
    private static let unread = "Your event log in iCloud hasn't been read yet. Pull down to try again."
    private static let neverVerified = "To see events from your iCloud here, including your other devices', verify iCloud access in Settings."
    private static let spoken = "Spoken: " + reinstalled   // the first line's, as VoiceOver reads it
    private static let allClearTitle = "No events"
    private static let allClear = "No tamper events have been recorded."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Reinstall")
        Self.clearTheRecoverysNotes()
    }

    override func tearDown() {
        Self.clearTheRecoverysNotes()
        while let folder = EventStore.rootOverrideForTesting, folder.lastPathComponent == Self.next {   // the first phone's goes, the later ones' inside it
            EventStore.rootOverrideForTesting = folder.deletingLastPathComponent()
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Where a test's next phone keeps its log, inside the last one's folder.
    nonisolated private static let next = "next"

    nonisolated private static func clearTheRecoverysNotes() {
        for key in [MonitoringEngine.reinstallRecordOwedKey, MonitoringEngine.earlierEvidenceAtRecoveryKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// The three phones whose Event Log can be empty, and what it says there with no reinstall to tell.
    private enum Phone: CaseIterable {
        case iCloudRead, neverVerified, iCloudUnread

        @MainActor var words: (title: String, detail: String) {
            switch self {
            case .iCloudRead:        return (allClearTitle, allClear)
            case .neverVerified: return (title, Item290EmptyLogReinstallTests.neverVerified)
            case .iCloudUnread:  return (title, unread)
            }
        }
    }

    /// A phone of that kind, its log empty: verified, with iCloud read to its end on this visit; never verified for iCloud; or verified and
    /// offline, so that no read of this visit can end.
    private func emptyPhone(_ kind: Phone) async throws -> Item265Phone {
        let phone: Item265Phone
        switch kind {
        case .iCloudRead:
            phone = try await Item265Rig.phone()
            phone.engine.cloudFetchForTesting = { _ in ([], true) }
        case .neverVerified:
            let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
                .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
            phone = try await Item265Rig.phone(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        case .iCloudUnread:
            phone = try await Item265Rig.phone()
        }
        _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress }
        if kind == .iCloudUnread { phone.engine.simulateConnectivityForTesting(online: false) }
        XCTAssertEqual(phone.store.events, [], "a control: an empty log (\(kind))")
        return phone
    }

    /// The next phone of a test begins with an empty log and nothing noted.
    private func nextPhone() throws {
        Self.clearTheRecoverysNotes()
        EventStore.rootOverrideForTesting = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent(Self.next)
    }

    /// The launch recovery of a reinstall ends: a PIN survived, and neither the setup's mark nor a log did.
    private func reinstall(_ phone: Item265Phone) {
        phone.engine.noteRecoveryFinished(.lostSetupFlag, priorLocalEvidence: false)
    }

    private func log(_ phone: Item265Phone) -> some View {
        NavigationStack { EventLogView() }.environmentObject(phone.store).environmentObject(phone.engine)
            .environmentObject(phone.cloud)
    }

    /// The Event Log in a window that stays up until it is closed.
    private func layOut(_ phone: Item265Phone) throws -> (recorder: OnScreenRecorder, close: () -> Void) {
        let recorder = OnScreenRecorder()
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UIHostingController(rootView: log(phone).environment(\.onScreenRecorder, recorder))
        window.isHidden = false
        return (recorder, {
            window.isHidden = true
            window.rootViewController = nil
        })
    }

    /// After a reinstall each empty Event Log says so first, then what it says of iCloud, whole; the all-clear stands nowhere. Red:
    /// not a word of the reinstall, and with iCloud read "No tamper events have been recorded."
    func testAnEmptyEventLogSaysFirstThatMalinoisWasReinstalled() async throws {
        for kind in Phone.allCases {
            let phone = try await emptyPhone(kind)
            reinstall(phone)
            let words = kind == .iCloudRead ? Self.reinstalled : Self.reinstalled + " " + kind.words.detail
            let shown = try await shownOnScreen(log(phone), until: { $0.contains(words) }).shown
            XCTAssertTrue(shown.contains(Self.title), "\(kind): \(shown)")
            for untrue in [Self.allClear, Self.allClearTitle] { XCTAssertFalse(shown.contains(untrue), "\(kind): \(shown)") }
            XCTAssertFalse(shown.contains(Self.spoken), "\(kind), in the empty log's words alone, not as a line too: \(shown)")
        }
    }

    /// The Event Log's own read has ended and found a record that this version can't read, while the start's read of iCloud still runs: the log says so, and no all-clear
    /// (1.18's full review, G2-4). What an earlier read left stands back while the start's runs, until this visit's own has ended. Red: "No tamper events have been recorded."
    func testAnEmptyLogSaysThatARecordCantBeReadWhileTheStartsReadGoesOn() async throws {
        let phone = try await emptyPhone(.iCloudRead), log = try layOut(phone)
        defer { log.close() }
        let clear = await Item265Rig.waitUntil(timeout: 5) { log.recorder.shown.contains(Self.allClear) }
        XCTAssertTrue(clear, "a control: read to its end, and nothing in it: \(log.recorder.shown)")
        phone.engine.cloudCoordinator.cloudRestoreInProgress = true
        phone.engine.cloudCoordinator.lastCloudPull = CloudPullOutcome(complete: true, unreadable: 1)
        let says = "1 record in iCloud can't be read by this version of Malinois and isn't shown."
        let said = await Item265Rig.waitUntil(timeout: 3) { log.recorder.shown.contains(says) }
        XCTAssertTrue(said, "\(log.recorder.shown)")
        for untrue in [Self.allClear, Self.allClearTitle] { XCTAssertFalse(log.recorder.shown.contains(untrue), "\(log.recorder.shown)") }
        phone.engine.cloudCoordinator.cloudRestoreInProgress = false
        let offline = try await emptyPhone(.iCloudUnread), unread = try layOut(offline)
        defer { unread.close() }
        offline.engine.cloudCoordinator.cloudRestoreInProgress = true
        offline.engine.cloudCoordinator.lastCloudPull = CloudPullOutcome(complete: true, unreadable: 1)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(unread.recorder.shown.contains(says), "an earlier read's, while this visit's own has not ended: \(unread.recorder.shown)")
        offline.engine.cloudCoordinator.cloudRestoreInProgress = false
    }

    /// A guard: with no reinstall to tell, each empty Event Log says what it did. A fresh install has none, nor has a damaged
    /// credential, nor a reinstall whose earlier log is still there.
    func testWithNoReinstallToTellTheEmptyEventLogIsAsItWas() async throws {
        let none: [(KeychainService.RecoveryKind?, Bool)] = [(nil, false), (.lostHash, false), (.lostSetupFlag, true)]
        for kind in Phone.allCases {
            for (recovery, earlierLog) in none {
                let phone = try await emptyPhone(kind)
                phone.engine.noteRecoveryFinished(recovery, priorLocalEvidence: earlierLog)
                let shown = try await shownOnScreen(log(phone), until: { $0.contains(kind.words.detail) }).shown
                XCTAssertTrue(shown.contains(kind.words.title), "\(kind), \(String(describing: recovery)): \(shown)")
                XCTAssertFalse(shown.contains { $0.contains(Self.reinstalled) }, "\(kind), \(String(describing: recovery)): \(shown)")
            }
        }
    }

    /// The entry takes the sentence's place on the open Event Log as it is written, in the same words, and from then on an empty
    /// log says nothing of a reinstall. Red: the sentence was never there.
    func testTheEntryTakesTheSentencesPlaceAndEndsIt() async throws {
        let phone = try await emptyPhone(.iCloudRead)
        reinstall(phone)
        let entry = String(Self.reinstalled.dropLast())   // the entry has no full stop
        let (recorder, close) = try layOut(phone)
        defer { close() }
        let said = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(Self.reinstalled) }
        XCTAssertTrue(said, "the sentence: \(recorder.shown)")
        phone.engine.writeOwedReinstallRecord()
        XCTAssertEqual(phone.store.events.map(\.sensorSummary), [entry], "the entry, in the same words")
        let gone = await Item265Rig.waitUntil(timeout: 5) { !recorder.shown.contains(Self.reinstalled) && !recorder.shown.contains(Self.title) }
        XCTAssertTrue(gone, "the entry in the sentence's place: \(recorder.shown)")

        // The same install with an empty log again: nothing is owed any more.
        EventStore.rootOverrideForTesting = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent(Self.next)
        let later = try await emptyPhone(.iCloudRead)
        let shown = try await shownOnScreen(log(later), until: { $0.contains(Self.allClear) }).shown
        XCTAssertFalse(shown.contains(Self.reinstalled), "\(shown)")
    }

    /// iCloud brings the earlier events back at the first verification: the entry is in the log before iCloud is asked for one, so
    /// the open Event Log goes from the sentence to a list that has the entry, and never to the earlier events without it. A guard
    /// but for its first line. Red: the sentence was never there.
    func testTheEarlierEventsComeBackUnderTheEntry() async throws {
        let phone = try await emptyPhone(.neverVerified)
        reinstall(phone)
        _ = try await shownOnScreen(log(phone), until: { $0.contains(Self.reinstalled + " " + Self.neverVerified) })
        let earlier = Event(startDate: Date(timeIntervalSinceNow: -86_400), endDate: Date(timeIntervalSinceNow: -86_390),
                            triggeredSensors: [.motion], cloudSyncState: .synced)
        var kindsWhenAsked: [[String?]] = []
        phone.engine.cloudFetchForTesting = { _ in
            kindsWhenAsked.append(phone.store.events.map(\.stateChange))
            return ([earlier], true)
        }
        let verified = await phone.enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a control: verified")
        await phone.engine.cloudAccessVerified()
        XCTAssertEqual(kindsWhenAsked.first, ["reinstalled"], "the entry stood before iCloud was asked")
        XCTAssertEqual(Set(phone.store.events.map(\.id)).contains(earlier.id), true, "a control: the earlier event is back")
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == "reinstalled" }.count, 1)
        let shown = try await shownOnScreen(log(phone), until: { !$0.contains(Self.title) }).shown
        XCTAssertFalse(shown.contains { $0.contains(Self.reinstalled) }, "\(shown)")
    }

    // MARK: - A log that other entries have filled (the developer, the same day)

    /// Another entry comes before the reinstall's own: a wrong PIN on the resume screen, or iCloud backup turned off. The sentence is
    /// the log's first line, once, above that entry, and VoiceOver reads it. The first armed session writes the reinstall's entry,
    /// and the line goes by itself from the open log. Red: the earlier events gone, and not a word of why.
    func testTheSentenceIsTheFirstLineOfALogThatOtherEntriesHaveFilled() async throws {
        let entries: [(kind: String, write: (MonitoringEngine) -> Void)] = [
            (WrongPINPad.resume.kind, { $0.noteWrongPIN(on: .resume) }), (Event.backupOffKind, { $0.setCloudBackup(false) })
        ]
        for (kind, write) in entries {
            let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 0 }
            write(phone.engine)
            reinstall(phone)
            XCTAssertEqual(phone.store.events.map(\.stateChange), [kind], "a control: that entry alone")
            let (recorder, close) = try layOut(phone)
            defer { close() }
            let said = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(Self.reinstalled) }
            XCTAssertTrue(said, "\(kind): \(recorder.shown)")
            XCTAssertEqual(recorder.shown.filter { $0 == Self.reinstalled }.count, 1, "\(kind), once: \(recorder.shown)")
            XCTAssertTrue(recorder.shown.contains(Self.spoken), "\(kind), read by VoiceOver: \(recorder.shown)")
            let entry = try XCTUnwrap(recorder.frames[EventRow.summaryFrame], "a control: the entry's row")
            let line = try XCTUnwrap(recorder.frames[Self.reinstalled], "\(kind): \(recorder.shown)")
            XCTAssertLessThanOrEqual(line.maxY, entry.minY, "\(kind): above it")

            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            let armed = await Item265Rig.waitUntil(timeout: 10) { phone.engine.state == .armed }
            XCTAssertTrue(armed, "a control: armed")
            XCTAssertEqual(phone.store.events.filter { $0.stateChange == "reinstalled" }.count, 1, "a control: the reinstall's own entry")
            let gone = await Item265Rig.waitUntil(timeout: 5) { !recorder.shown.contains(Self.reinstalled) }
            XCTAssertTrue(gone, "\(kind), gone by itself: \(recorder.shown)")
            phone.engine.disarm()
            try nextPhone()
        }
    }

    /// What was lost stands before what is late: the sentence comes above iCloud's own notice, over an entry and in a log that has
    /// that notice alone, where the empty log's words don't show. Red: iCloud's notice alone.
    func testTheSentenceStandsAboveICloudsNotice() async throws {
        for filled in [false, true] {
            let phone = try await Item265Rig.phone()
            _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress }
            phone.engine.cloudFetchForTesting = { _ in ([], false) }
            await phone.engine.eventLogPullDown()
            if filled { phone.engine.noteWrongPIN(on: .resume) }
            reinstall(phone)
            let shown = try await shownOnScreen(log(phone), until: {
                $0.contains(Self.reinstalled) && $0.contains(CloudPullOutcome.logIncomplete)
            })
            XCTAssertEqual(shown.shown.filter { $0 == Self.reinstalled }.count, 1, "filled \(filled), once: \(shown.shown)")
            let line = try XCTUnwrap(shown.frames[Self.reinstalled], "filled \(filled)")
            let notice = try XCTUnwrap(shown.frames[CloudPullOutcome.logIncomplete], "filled \(filled)")
            XCTAssertLessThanOrEqual(line.maxY, notice.minY, "filled \(filled)")
            try nextPhone()
        }
    }

    /// The sentence never stands beside its own entry, though Malinois was closed between writing that and noting it; an entry that
    /// tells of another device's reinstall, or came back from iCloud, takes nothing away. Red for the second: no sentence.
    func testTheSentenceNeverStandsBesideItsOwnEntry() async throws {
        let own = try await emptyPhone(.iCloudRead)
        reinstall(own)
        own.engine.writeOwedReinstallRecord()
        reinstall(own)   // still noted as owed, as after such a stop
        XCTAssertEqual(own.store.events.map(\.stateChange), ["reinstalled"], "a control: its entry")
        let beside = try shownOnScreen(log(own))
        XCTAssertNotNil(beside.frames[EventRow.summaryFrame], "a control: the entry's row")
        XCTAssertFalse(beside.shown.contains(Self.reinstalled), "beside its entry: \(beside.shown)")

        try nextPhone()
        let other = try await emptyPhone(.iCloudRead)
        let at = Date(timeIntervalSinceNow: -3_600)
        other.store.add(Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .synced, stateChange: "reinstalled",
                              sourceDevice: "iPad mini"))
        reinstall(other)
        _ = try await shownOnScreen(log(other), until: { $0.contains(Self.reinstalled) })
    }

    /// A guard: with no reinstall to tell, a log with an entry has no such line.
    func testWithNoReinstallToTellAFilledLogHasNoSuchLine() async throws {
        let none: [(KeychainService.RecoveryKind?, Bool)] = [(nil, false), (.lostHash, false), (.lostSetupFlag, true)]
        for (recovery, earlierLog) in none {
            let phone = try await Item265Rig.phone()
            phone.engine.noteWrongPIN(on: .log)
            phone.engine.noteRecoveryFinished(recovery, priorLocalEvidence: earlierLog)
            let screen = try shownOnScreen(log(phone))
            XCTAssertNotNil(screen.frames[EventRow.summaryFrame], "a control: the entry's row")
            XCTAssertFalse(screen.shown.contains { $0.contains(Self.reinstalled) }, "\(String(describing: recovery)): \(screen.shown)")
            try nextPhone()
        }
    }

    /// The entry's row shows its whole sentence, as wide as the smallest iPhone and at the largest text too: what was deleted stands at its
    /// end. Red: one line, "Malinois was reinstalled: its earlier event log was...".
    func testTheEntrysRowShowsItsWholeSentence() throws {
        func entry(_ kind: String) -> Event { Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .localOnly, stateChange: kind) }
        XCTAssertNil(EventRow.summaryLineLimit(for: entry("reinstalled")), "every word")
        XCTAssertEqual(EventRow.summaryLineLimit(for: entry("disarmed")), 1, "a control: another entry as before")
        func height(_ kind: String, _ size: DynamicTypeSize) throws -> CGFloat {
            let row = EventRow(event: entry(kind)).dynamicTypeSize(size).frame(width: 320)
            return try XCTUnwrap(shownOnScreen(row, in: CGSize(width: 320, height: 2_000)).frames[EventRow.summaryFrame], "\(kind): no summary").height
        }
        for size in [DynamicTypeSize.large, .accessibility5] {
            XCTAssertGreaterThan(try height("reinstalled", size), try height("disarmed", size) * 1.5, "\(size): more than one line")
        }
    }
}
