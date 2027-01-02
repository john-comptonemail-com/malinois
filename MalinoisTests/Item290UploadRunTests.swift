//
//  Item290UploadRunTests.swift
//  MalinoisTests
//
//  BACKLOG 290, iCloud's step 2 in 1.17 (docs/design/1.17/icloud.md, Appendix A, 2): an upload run belongs to Malinois, not
//  to the screen that asked for it. Opening the Event Log starts a run, and closing the log cancelled the run's first pass:
//  what was under way did not count and the rest was not sent, until the next trigger. Written before the change: the test
//  of the closed log is red at that commit; the control passes on both sides. That the caller waits for the first pass and no
//  longer is Item79RegressionTests' (`testAThrottleEndsThePassAndTheWaitIsPublished`). iCloud's answers are stood in.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290UploadRunTests: XCTestCase {

    private typealias Rig = Item265Rig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Run")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A phone whose launch's own run and read have ended.
    private func settledPhone() async throws -> Item265Phone {
        let phone = try await Rig.phone()
        let settled = await Rig.waitUntil(timeout: 10) {
            phone.engine.launchPullsEndedForTesting > 0 && !phone.engine.cloudRestoreInProgress
                && !phone.engine.pendingSweepActive
        }
        XCTAssertTrue(settled, "the launch's run and read ended")
        return phone
    }

    /// `count` records without files that wait to go up, a second apart, the newest last.
    private func waiting(_ count: Int, on phone: Item265Phone) throws -> [Event] {
        let start = Date().addingTimeInterval(-600)
        return try (0..<count).map { try Rig.evidence(phone, cameras: [], at: start.addingTimeInterval(Double($0))) }
    }

    private func sent(_ events: [Event], on phone: Item265Phone) -> Int {
        events.filter { Rig.logged(phone, $0)?.cloudSyncState == .synced }.count
    }

    /// The Event Log closed while the first pass has three uploads under way and two more to hand out: all five reach
    /// iCloud, and the log's own read does not start. Red: none counted as sent, and the last two were never tried.
    func testClosingTheEventLogStopsItsOwnReadAndNoUpload() async throws {
        let phone = try await settledPhone()
        var reads = 0
        phone.engine.cloudFetchForTesting = { _ in
            reads += 1
            return ([], true)
        }
        let gate = Item265Gate()
        defer { gate.open() }
        phone.saves.reset()
        phone.saves.gate = { _ in gate }
        let events = try waiting(5, on: phone)

        let log = Task { await phone.engine.eventLogOpened() }
        let underWay = await Rig.waitUntil(timeout: 5) { phone.saves.attempts.count == 3 }
        XCTAssertTrue(underWay, "three uploads under way")
        log.cancel()   // the Event Log closes
        gate.open()
        await log.value
        await Rig.waitUntil(timeout: 10) { !phone.engine.pendingSweepActive }

        XCTAssertEqual(sent(events, on: phone), 5, "closing the log stops no upload")
        XCTAssertEqual(phone.saves.attempts.count, 5, "each record tried once")
        XCTAssertEqual(reads, 0, "the closed log's own read does not start")

        let before = reads
        await phone.engine.eventLogOpened()
        XCTAssertEqual(reads - before, 1, "a control: a log that stays open reads")
    }

    /// Guard: the Event Log closed while the first pass has three uploads under way and two more to hand out, and then the run is stopped, by
    /// another account named on the phone or by backup turned off: that the caller has gone does not carry the run past the stop. The two
    /// are never begun, and what another account's phone had under way does not count as sent.
    func testARunWhoseCallerIsGoneStillStops() async throws {
        for stop in ["another account", "backup turned off"] {
            let phone = try await settledPhone()
            let gate = Item265Gate()
            defer { gate.open() }
            phone.saves.reset()
            phone.saves.gate = { _ in gate }
            let events = try waiting(5, on: phone)
            let log = Task { await phone.engine.eventLogOpened() }
            let underWay = await Rig.waitUntil(timeout: 5) { phone.saves.attempts.count == 3 }
            XCTAssertTrue(underWay, "three uploads under way")
            log.cancel()   // the Event Log closes
            if stop == "another account" {
                phone.cloud.accountIdentityForTesting = { "account-b" }
                phone.cloud.noteAccountChanged()
            } else {
                phone.settings.cloudBackup = false
            }
            gate.open()
            await log.value
            await Rig.waitUntil(timeout: 10) { !phone.engine.pendingSweepActive }
            XCTAssertEqual(phone.saves.attempts.count, 3, "\(stop): the two that waited are not begun")
            XCTAssertEqual(sent(events, on: phone), stop == "another account" ? 0 : 3, "\(stop): what counts as sent")
        }
    }

    /// The length of an entry is added once it is known, on this phone alone: no status entry's record carries an end. An entry that gets
    /// its end while it goes up is the one that was sent, so iCloud's answer counts: saved once, or a full iCloud said. A trip that
    /// changes meanwhile still counts as changed. Red: the answer was thrown away, and the entry sent again.
    func testAnEntryThatGetsItsEndWhileItGoesUpIsTheOneThatWasSent() async throws {
        for full in [false, true] {
            let phone = try await settledPhone()
            let entry = Rig.statusEntry(phone, "thermalSerious", at: Date().addingTimeInterval(-60))
            let gate = Item265Gate()
            defer { gate.open() }
            phone.saves.reset()
            phone.saves.gate = { _ in gate }
            phone.saves.answer = { _ in full ? CKError(.quotaExceeded) : nil }
            let upload = Task { await phone.engine.exfiltrate(entry) }
            let underWay = await Rig.waitUntil(timeout: 5) { phone.saves.attempts.count == 1 }
            XCTAssertTrue(underWay, "its upload under way")
            var longer = entry
            longer.endDate = entry.startDate.addingTimeInterval(45)
            phone.store.update(longer)
            gate.open()
            _ = await upload.value
            XCTAssertEqual(Rig.logged(phone, entry)?.endDate, longer.endDate, "a control: the log has its length")
            XCTAssertEqual(sent([entry], on: phone), full ? 0 : 1, "iCloud's answer counts")
            XCTAssertEqual(phone.engine.uploadRefusalLine, full ? ArmCheck.iCloudFullLine : nil, "a full iCloud is said")
            guard !full else { continue }
            await phone.engine.retryPendingSync()
            await Rig.waitUntil(timeout: 10) { !phone.engine.pendingSweepActive }
            XCTAssertEqual(phone.saves.attempts.count, 1, "sent once")
        }
        let start = Date(), trip = Event(startDate: start, endDate: start, triggeredSensors: [.motion])
        var longer = trip
        longer.endDate = start.addingTimeInterval(5)
        XCTAssertFalse(MonitoringCloudCoordinator.isAsSent(longer, trip), "a trip's end is part of its record")
    }

    /// An interruption goes up as evidence does, and its record carries its end, which is when monitoring began again or was found stopped. One
    /// whose end changed while it went up is not the one that was sent, after a full send as after a failed first one. A status entry's end is not
    /// in its record. A guard.
    func testAnInterruptionThatGetsAnotherEndIsNotTheOneThatWasSent() {
        let start = Date()
        func both(_ make: (inout Event) -> Void) -> (sent: Event, now: Event) {
            var sent = Event(startDate: start, endDate: start, triggeredSensors: [])
            make(&sent)
            var now = sent
            now.endDate = start.addingTimeInterval(600)
            return (sent, now)
        }
        let stop = both { $0.interrupted = true; $0.interruptionCause = InterruptionCause.rebooted.rawValue }, entry = both { $0.stateChange = "covered" }
        for failed in [false, true] {
            XCTAssertFalse(MonitoringCloudCoordinator.isAsSent(stop.now, stop.sent, forFailedFact: failed), "an interruption, failed first: \(failed)")
            XCTAssertTrue(MonitoringCloudCoordinator.isAsSent(entry.now, entry.sent, forFailedFact: failed), "a status entry, failed first: \(failed)")
        }
    }

    /// Control: two requests in one moment are one run, then one more after it, never two side by side. The first answer
    /// for each record is a refusal, which starts no pass of its own, so the second try is the second run's.
    func testControlTwoRequestsAtOnceAreOneRunThenOneMore() async throws {
        let phone = try await settledPhone()
        var tries: [UUID: Int] = [:]
        var together = 0, most = 0
        phone.engine.sweepUploadForTesting = { event in
            tries[event.id, default: 0] += 1
            let answer: CloudSyncState = tries[event.id] == 1 ? .localOnly : .synced
            together += 1
            most = max(most, together)
            try? await Task.sleep(nanoseconds: 20_000_000)
            together -= 1
            return (answer, nil)
        }
        let events = try waiting(4, on: phone)

        let engine = phone.engine
        let first = Task { await engine.retryPendingSync() }
        let second = Task { await engine.retryPendingSync() }
        await first.value
        await second.value
        await Rig.waitUntil(timeout: 10) { self.sent(events, on: phone) == 4 && !engine.pendingSweepActive }

        XCTAssertEqual(sent(events, on: phone), 4, "the second run sent what the first could not")
        XCTAssertEqual(events.map { tries[$0.id] ?? 0 }, [2, 2, 2, 2], "one run, then one more")
        XCTAssertLessThanOrEqual(most, 3, "never two runs side by side")
    }
}
