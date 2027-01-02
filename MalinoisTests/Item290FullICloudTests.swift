//
//  Item290FullICloudTests.swift
//  MalinoisTests
//
//  1.18, row 44: a full iCloud. Every five minutes all that waits was sent again, each record and each clip, and the iPhone got warm and its battery went
//  down. While iCloud turns all of it down the five-minute check now waits longer from run to run, and a sign of life that gets through again ends the
//  wait (ADR 0137). Nothing but the check waits: a trip, a disarm and every other trigger go as before.
//

import CloudKit
import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item290FullICloudTests: XCTestCase {

    private typealias Rig = Item265Rig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290FullICloud")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Counts the runs of uploads that begin from here on.
    @MainActor private final class Runs {
        private(set) var begun = 0
        private var listening: AnyCancellable?
        init(_ phone: Item265Phone) {
            listening = phone.engine.$pendingSweepActive.dropFirst().filter { $0 }.sink { [weak self] _ in self?.begun += 1 }
        }
    }

    /// Armed and online, everything sent, then iCloud full: it turns down every save, or, `nearly`, the photos alone. One event with a photo waits.
    private func armed(nearly: Bool = false, waits: Bool = true) async throws -> Item265Phone {
        let phone = try await Rig.phone { $0.gracePeriodSeconds = 0 }
        phone.engine.beatResultForTesting = { _ in .nothing }   // a sign of life only where a test sends one
        await Rig.launchReadIsOver(phone)
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        let quiet = await Rig.waitUntil(timeout: 10) {
            !phone.engine.cloudCoordinator.somethingWaitsForASweep && !phone.engine.pendingSweepActive && phone.engine.armICloudChecks?.out != true
        }
        XCTAssertTrue(quiet, "everything is sent - a control")
        phone.saves.reset()
        phone.saves.answer = { !nearly || $0.recordID.recordName.hasPrefix("photo-") ? CKError(.quotaExceeded) : nil }
        if waits { try Rig.evidence(phone) }
        return phone
    }

    private func check(_ phone: Item265Phone) async throws {
        phone.engine.runArmedCheck()
        try await Task.sleep(for: .milliseconds(30))
        await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
    }

    /// iCloud turns down everything, or, nearly full, only the photos. Red: a run at each of the 27 checks.
    func testWhileICloudTurnsEverythingDownTheChecksWaitLonger() async throws {
        for nearly in [false, true] {
            let phone = try await armed(nearly: nearly)
            defer { phone.engine.disarm() }
            let runs = Runs(phone)
            var minutes: [Int] = []
            for number in 1...27 {
                let before = runs.begun
                try await check(phone)
                if runs.begun > before { minutes.append(number * 5) }
            }
            XCTAssertEqual(minutes, [5, 15, 35, 75, 135], "nearly full \(nearly): the checks that began a run, in minutes")
            XCTAssertEqual(phone.saves.attempted("photo-").count, 5, "nearly full \(nearly): the photo was tried once in each")
        }
    }

    /// Room was made in iCloud. A sign of life goes out every five minutes anyway: one that gets through after one that was turned down starts a run at once, and
    /// the checks begin anew. Signs of life that always get through start none. Red: the waiting event went with the next check, and with the wait
    /// it would have waited up to an hour.
    func testASignOfLifeThatGetsThroughAgainSendsWhatWaits() async throws {
        try await signsOfLifeAfter(quota: true)
    }

    /// The same where iCloud turns everything down for another reason than a full iCloud, as by a fault of its own. The next sign of life tells the other devices "just
    /// heard from", so a tamper that was turned down meanwhile goes at once too. Red: it waited for the check, up to an hour.
    func testASignOfLifeAfterAnotherRefusalSendsWhatWaitsToo() async throws {
        try await signsOfLifeAfter(quota: false)
    }

    private func signsOfLifeAfter(quota: Bool) async throws {
        let phone = try await armed()
        defer { phone.engine.disarm() }
        if !quota { phone.saves.answer = { _ in CKError(.serverRejectedRequest) } }
        for _ in 1...3 { try await check(phone) }   // two runs; the next is four checks away
        let runs = Runs(phone)
        func signOfLife(_ result: CloudExfiltrator.BeatResult) async throws {
            phone.engine.beatResultForTesting = { _ in result }
            phone.engine.beatNowForTesting()
            try await Task.sleep(for: .milliseconds(200))
        }
        try await signOfLife(.landed)
        XCTAssertEqual(runs.begun, 0, "none was turned down before: no run")
        try await signOfLife(.answered(quota: quota))
        XCTAssertEqual(runs.begun, 0, "turned down: no run")
        phone.saves.answer = { _ in nil }
        try await signOfLife(.landed)
        let gone = await Rig.waitUntil(timeout: 5) { !phone.engine.cloudCoordinator.somethingWaitsForASweep }
        XCTAssertTrue(gone, "there is room again: what waited is in iCloud")
        XCTAssertEqual(runs.begun, 1, "by one run, at once")
        try await signOfLife(.landed)
        XCTAssertEqual(runs.begun, 1, "and the next one starts none")
    }

    /// While the check waits, all else goes as before: a trip with its record, a disarm with its alert, and a run by the network's return, the return to the
    /// screen, the Event Log and its Retry. It holds before and after.
    func testNothingButTheCheckWaits() async throws {
        let starts: [(String, (Item265Phone) async -> Void)] = [
            ("the network's return", { phone in
                phone.engine.simulateConnectivityForTesting(online: false)
                phone.engine.simulateConnectivityForTesting(online: true)
            }),
            ("the return to the screen", { $0.engine.handleScenePhase(true) }),
            ("the Event Log", { await $0.engine.eventLogOpened() }),
            ("Retry", { await $0.engine.eventLogPullDown() }),
        ]
        let phone = try await armed()
        for (start, go) in starts {
            for _ in 1...3 { try await check(phone) }
            let runs = Runs(phone)
            await go(phone)
            let began = await Rig.waitUntil(timeout: 5) { runs.begun >= 1 && !phone.engine.pendingSweepActive }
            XCTAssertTrue(began, "\(start): a run at once")
        }
        phone.saves.reset()
        phone.engine.handleTrip(.motion)
        let trip = await Rig.waitUntil(timeout: 5) { !phone.saves.attempted("meta-v2-").isEmpty }
        XCTAssertTrue(trip, "a trip's record is tried at once")
        phone.saves.answer = { _ in nil }
        phone.engine.disarm()
        let disarm = await Rig.waitUntil(timeout: 5) { !phone.saves.landed("disarm-v2-").isEmpty }
        XCTAssertTrue(disarm, "a disarm and its alert go at once")
    }

    /// While the check waits, a trip's sending is lost on the way. That is no answer of iCloud's: the next check sends it. Without this the wait would have
    /// held it back.
    func testATripThatIsLostOnTheWayGoesWithTheNextCheck() async throws {
        let phone = try await armed()
        defer { phone.engine.disarm() }
        for _ in 1...3 { try await check(phone) }   // the next run is four checks away
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        phone.engine.handleTrip(.motion)
        let made = await Rig.waitUntil(timeout: 5) { phone.engine.state == .armed && phone.store.events.filter { !$0.triggeredSensors.isEmpty }.count == 2 }
        XCTAssertTrue(made, "a trip - a control")
        let trip = try XCTUnwrap(phone.store.events.first { $0.triggeredSensors.contains(.motion) })
        await Rig.waitUntil(timeout: 5) { Rig.logged(phone, trip)?.cloudSyncState == .localOnly }
        try await Task.sleep(for: .milliseconds(200))
        phone.cloud.accountIdentityForTesting = { "account-a" }
        phone.saves.answer = { _ in nil }
        try await check(phone)
        let gone = await Rig.waitUntil(timeout: 5) { Rig.logged(phone, trip)?.cloudSyncState == .synced }
        XCTAssertTrue(gone, "the next check sends it")
    }

    /// The same of an entry of the log, which has no quick record before it: its one sending is lost on the way, and the next check sends it. It holds before and after.
    func testAnEntryThatIsLostOnTheWayGoesWithTheNextCheck() async throws {
        let phone = try await armed()
        defer { phone.engine.disarm() }
        for _ in 1...3 { try await check(phone) }   // the next run is four checks away
        phone.saves.answer = { CKError($0.recordID.recordName.hasPrefix("state-v2-") ? .networkFailure : .quotaExceeded) }
        let entry = phone.engine.logStateChange(.fixed(.volumeLow))
        let lost = await Rig.waitUntil(timeout: 5) { Rig.logged(phone, entry)?.cloudSyncState == .localOnly }
        XCTAssertTrue(lost, "its sending is lost - a control")
        try await Task.sleep(for: .milliseconds(100))
        phone.saves.answer = { _ in nil }
        try await check(phone)
        let gone = await Rig.waitUntil(timeout: 5) { Rig.logged(phone, entry)?.cloudSyncState == .synced }
        XCTAssertTrue(gone, "the next check sends it")
    }

    /// While the check waits, a record that goes by itself, as a long handling's new count does, is lost on the way, or its account's lookup is. The next check begins a
    /// run. One that iCloud turns down changes nothing. Red: only a whole event's sending ended the wait, and this one's change waited up to an hour.
    func testAQuickRecordThatIsLostOnTheWayGoesWithTheNextCheck() async throws {
        for (what, code, lookup, begins) in [("the record", CKError.Code.networkFailure, false, 1), ("the lookup", .networkFailure, true, 1),
                                             ("turned down", .quotaExceeded, false, 0)] {
            let phone = try await armed()
            defer { phone.engine.disarm() }
            for _ in 1...3 { try await check(phone) }   // the next run is four checks away
            let event = try XCTUnwrap(phone.store.events.first { $0.triggeredSensors == [.touch] })
            phone.saves.answer = { _ in CKError(code) }
            if lookup { phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) } }
            let landed = await phone.cloud.pushFact(event)
            XCTAssertFalse(landed, "\(what): it doesn't get through - a control")
            phone.cloud.accountIdentityForTesting = { "account-a" }
            phone.saves.answer = { _ in CKError(.quotaExceeded) }
            let runs = Runs(phone)
            try await check(phone)
            XCTAssertEqual(runs.begun, begins, "\(what): what the next check begins")
        }
    }

    /// iOS says that the account changed, and iCloud doesn't answer whose it is. The next check asks again, however long the wait had grown.
    func testAfterANoticeWithoutAnAnswerTheNextCheckAsks() async throws {
        let phone = try await armed()
        defer { phone.engine.disarm() }
        for _ in 1...3 { try await check(phone) }   // the next run is four checks away
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
        try await Task.sleep(for: .milliseconds(300))
        phone.cloud.accountIdentityForTesting = { "account-a" }
        let runs = Runs(phone)
        try await check(phone)
        XCTAssertEqual(runs.begun, 1, "the next check begins a run")
    }

    /// A new armed session begins with a check that sends after five minutes, whatever the last one ended with.
    func testEachArmBeginsAnew() async throws {
        let phone = try await armed()
        for _ in 1...7 { try await check(phone) }   // three runs; the next is eight checks away
        phone.engine.disarm()
        await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed again - a control")
        await Rig.waitUntil(timeout: 5) { phone.engine.armICloudChecks?.out != true && !phone.engine.pendingSweepActive }
        let runs = Runs(phone)
        try await check(phone)
        XCTAssertEqual(runs.begun, 1, "the first check begins a run")
        phone.engine.disarm()
    }

    /// What a run's end says to the wait: only a run of which iCloud turned down each part lengthens it. One that got something through, or lost its way, ends
    /// it; one that sent nothing, or was told by iCloud when to come again, says nothing.
    func testHowARunsEndCounts() {
        func end(_ landed: Bool, _ refused: [Bool], named: Bool = false) -> UploadRules.PassEnd {
            UploadRules.passEnd(landed: landed, refused: refused, namedAWait: named)
        }
        XCTAssertEqual([end(false, [true, true]), end(false, [true, false]), end(true, [true]), end(false, []), end(false, [true], named: true)],
                       [.allTurnedDown, .other, .other, .saysNothing, .saysNothing])
        var wait = UploadRules.CheckWait()
        wait.note(.allTurnedDown)
        wait.note(.saysNothing)
        XCTAssertEqual([wait.mayBegin(), wait.mayBegin()], [false, true], "after one: the second check")
        wait.note(.allTurnedDown)
        wait.note(.other)
        XCTAssertTrue(wait.mayBegin(), "and over: the next check")
    }

    /// iCloud turns an event down again, and nothing about it has changed: the event log isn't written to the storage once more. Red: it was, whole, after
    /// each refusal.
    func testAnEventTurnedDownAgainIsNotWrittenAgain() throws {
        let store = EventStore()
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting), log = folder.appendingPathComponent("events.json")
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        store.add(event)
        store.setSyncState(.localOnly, for: event.id)
        store.drainIOForTesting()
        XCTAssertTrue(FileManager.default.fileExists(atPath: log.path), "a new state is written - a control")
        try FileManager.default.removeItem(at: log)
        store.setSyncState(.localOnly, for: event.id)
        store.drainIOForTesting()
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path), "the same state is not")
    }
}
