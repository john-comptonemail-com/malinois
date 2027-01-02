//
//  Item290DisarmAgainTests.swift
//  MalinoisTests
//
//  1.18, row 25's small half: a disarm that didn't get through, as when the iPhone leaves the Wi-Fi. The owner's other devices went on listing it as armed
//  and no alert told them, until somebody opened Malinois again. Now it is sent again while Malinois runs: at once, and then every five minutes, here
//  half a second (ADR 0092).
//

import CloudKit
import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item290DisarmAgainTests: XCTestCase {

    private typealias Rig = Item265Rig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290DisarmAgain")
    }

    override func tearDown() {
        CloudExfiltrator.deadlineScaleForTesting = 1
        MainActor.assumeIsolated { BackgroundAssertion.providerForTesting = nil }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Five minutes are half a second.
    private static let quick: EngineTiming = {
        var timing = EngineCharacterizationTests.fastTiming
        timing.heartbeatInterval = 0.5
        return timing
    }()

    /// A phone whose launch is over, with nothing waiting, armed if `armed`.
    private func phone(armed: Bool, timing: EngineTiming = EngineCharacterizationTests.fastTiming) async throws -> Item265Phone {
        let phone = try await Rig.phone(timing: timing) { $0.gracePeriodSeconds = 0 }
        phone.engine.beatResultForTesting = { _ in .nothing }
        await Rig.launchReadIsOver(phone)
        if armed {
            let live = await Rig.arm(phone)
            XCTAssertTrue(live, "armed - a control")
        }
        let quiet = await Rig.waitUntil(timeout: 10) {
            !phone.engine.cloudCoordinator.somethingWaitsForASweep && !phone.engine.pendingSweepActive && phone.engine.armICloudChecks?.out != true
        }
        XCTAssertTrue(quiet, "nothing waits - a control")
        phone.saves.reset()
        return phone
    }

    /// The disarm's record, or its alert, doesn't get through once. The network is there, and nobody touches the iPhone: both arrive, the alert once. Red:
    /// the record, or the alert, waited for the next look at Malinois.
    func testADisarmThatDidNotGetThroughGoesAgainByItself() async throws {
        for lost in ["state-v2-", "disarm-v2-"] {
            let phone = try await phone(armed: true)
            var failed = 0
            phone.saves.answer = { record in
                guard record.recordID.recordName.hasPrefix(lost), failed == 0 else { return nil }
                failed += 1
                return CKError(.permissionFailure)   // not a refused field, which is sent again at once without it
            }
            phone.engine.disarm()
            let there = await Rig.waitUntil(timeout: 5) {
                !phone.saves.landed("state-v2-").isEmpty && !phone.saves.landed("disarm-v2-").isEmpty
            }
            XCTAssertTrue(there, "\(lost) lost once: record and alert are in iCloud: \(phone.saves.attempts)")
            XCTAssertEqual(failed, 1, "\(lost): lost once - a control")
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(phone.saves.landed("disarm-v2-").count, 1, "\(lost): one alert")
        }
    }

    /// Malinois is started, or comes back to the screen, with a disarm that still waits, and the run that this begins doesn't get it through either. Left open on
    /// Home, it goes within five minutes. Red: it waited for the next look.
    func testLeftOnHomeADisarmThatStillWaitsIsTriedEveryFiveMinutes() async throws {
        for start in [true, false] {
            let first = try await phone(armed: false, timing: Self.quick)
            let disarm = Rig.statusEntry(first, "disarmed")
            var phone = first
            if start {
                phone = try await Rig.phone(enrollment: first.enrollment, store: first.store, timing: Self.quick,
                                            answering: { $0.answer = { _ in CKError(.serverRejectedRequest) } })
            } else {
                phone.saves.answer = { _ in CKError(.serverRejectedRequest) }
                phone.engine.handleScenePhase(true)
            }
            let tried = await Rig.waitUntil(timeout: 5) { !phone.saves.attempted("state-v2-").isEmpty && !phone.engine.pendingSweepActive }
            XCTAssertTrue(tried, "start \(start): its run tried it - a control")
            XCTAssertNotEqual(Rig.logged(phone, disarm)?.cloudSyncState, .synced, "start \(start): and it didn't get through - a control")
            phone.saves.answer = { _ in nil }
            let gone = await Rig.waitUntil(timeout: 5) { Rig.logged(phone, disarm)?.cloudSyncState == .synced }
            XCTAssertTrue(gone, "start \(start): it goes by itself")
            XCTAssertEqual(phone.saves.landed("disarm-v2-").count, 1, "start \(start): with its alert")
        }
    }

    /// What iOS was asked for, in order: its extra seconds begun and given back, by their names.
    @MainActor private final class ExtraSeconds {
        private(set) var said: [String] = []
        private var names: [UIBackgroundTaskIdentifier: String] = [:]
        private var last = 1

        var provider: BackgroundAssertion.Provider {
            BackgroundAssertion.Provider(begin: { name, _ in
                self.last += 1
                let id = UIBackgroundTaskIdentifier(rawValue: self.last)
                self.names[id] = name
                self.said.append("begin " + name)
                return id
            }, end: { self.said.append("end " + (self.names[$0] ?? "?")) })
        }
    }

    /// The owner disarms and locks the iPhone at once. iOS's extra seconds for the next tries are asked for before those of the first sending are given back,
    /// or iOS would stop Malinois in between, and they are given back once the disarm is in iCloud. Red: none were asked for.
    func testTheExtraSecondsReachFromTheFailureToTheNextTries() async throws {
        let phone = try await phone(armed: true)
        let seconds = ExtraSeconds()
        BackgroundAssertion.providerForTesting = seconds.provider
        var failed = 0
        phone.saves.answer = { _ in
            failed += 1
            return failed == 1 ? CKError(.permissionFailure) : nil
        }
        phone.engine.disarm()
        let there = await Rig.waitUntil(timeout: 5) { !phone.saves.landed("disarm-v2-").isEmpty && !phone.engine.pendingSweepActive }
        XCTAssertTrue(there, "it got through - a control")
        await Rig.waitUntil(timeout: 2) { seconds.said.contains("end malinois-disarm-again") }
        let begun = try XCTUnwrap(seconds.said.firstIndex(of: "begin malinois-disarm-again"), "asked for: \(seconds.said)")
        let first = try XCTUnwrap(seconds.said.firstIndex(of: "end malinois-state-task"), "a control: \(seconds.said)")
        XCTAssertLessThan(begun, first, "before the first sending's are given back: \(seconds.said)")
        XCTAssertEqual(seconds.said.filter { $0 == "end malinois-disarm-again" }.count, 1, "and given back once: \(seconds.said)")
    }

    /// Another device's alert wakes this iPhone while a disarm waits: it is sent in the seconds that iOS gives. With nothing waiting, no run begins.
    /// Red: Malinois only read.
    func testWokenByAnAlertMalinoisSendsADisarmThatWaits() async throws {
        let phone = try await phone(armed: false)
        phone.engine.cloudFetchForTesting = { _ in ([], true) }
        var runs = 0
        let listening = phone.engine.$pendingSweepActive.dropFirst().filter { $0 }.sink { _ in runs += 1 }
        defer { listening.cancel() }
        _ = await phone.engine.handleRemotePush()
        XCTAssertEqual(runs, 0, "nothing waits: nothing is asked of iCloud for it")
        let disarm = Rig.statusEntry(phone, "disarmed")
        _ = await phone.engine.handleRemotePush()
        XCTAssertEqual(Rig.logged(phone, disarm)?.cloudSyncState, .synced, "sent before iOS is told that the work is done")
        XCTAssertEqual(phone.saves.landed("disarm-v2-").count, 1, "with its alert")
    }

    /// Woken so, with a photo waiting as well that takes long to send: iOS is told within seconds that the read is done, and the photo goes on by itself. Told
    /// only at its end, iOS would wake Malinois less often.
    func testWokenByAnAlertMalinoisDoesNotWaitForAPhoto() async throws {
        let phone = try await phone(armed: false)
        phone.engine.cloudFetchForTesting = { _ in ([], true) }
        CloudExfiltrator.deadlineScaleForTesting = 0.05   // the ten seconds are half of one
        let gate = Item265Gate()
        defer { gate.open() }
        phone.saves.gate = { $0.recordID.recordName.hasPrefix("photo-") ? gate : nil }
        try Rig.evidence(phone)
        let disarm = Rig.statusEntry(phone, "disarmed")
        let began = Date()
        _ = await phone.engine.handleRemotePush()
        XCTAssertLessThan(Date().timeIntervalSince(began), 3, "iOS is told")
        XCTAssertTrue(gate.waiting && !gate.opened, "while the photo is still on its way - a control")
        XCTAssertEqual(Rig.logged(phone, disarm)?.cloudSyncState, .synced, "and the disarm has gone")
    }

    /// A disarm from the time of another iCloud account can never go up here: nothing waits for it, and no tries begin.
    func testADisarmOfAnotherAccountBeginsNoTries() async throws {
        let phone = try await phone(armed: false)
        Rig.statusEntry(phone, "disarmed")
        XCTAssertTrue(phone.engine.cloudCoordinator.aDisarmWaits, "a control")
        let verified = await phone.enrollment.enroll(account: "account-b", resolve: { "account-b" })
        XCTAssertTrue(verified, "another account is verified - a control")
        XCTAssertFalse(phone.engine.cloudCoordinator.aDisarmWaits)
        XCTAssertFalse(phone.engine.cloudCoordinator.somethingThatAlertsWaits, "nor does a run wait for the alerts because of it")
    }

    /// What ends the tries, and what begins none: the disarm in iCloud, a new armed session, whose own check takes over, and iCloud backup off; a photo or an
    /// event that waits without a disarm; and without a network they only look.
    func testWhenTheTriesEnd() async throws {
        let ends: [(String, (Item265Phone) async -> Void)] = [
            ("in iCloud", { $0.saves.answer = { _ in nil } }),
            ("a new armed session", { _ = await Rig.arm($0) }),
            ("backup off", { $0.settings.cloudBackup = false }),
        ]
        func trying(_ phone: Item265Phone) -> Bool { phone.engine.cloudCoordinator.disarmTries.timer != nil }
        for (end, go) in ends {
            let phone = try await phone(armed: false, timing: Self.quick)
            phone.saves.answer = { $0.recordID.recordName.contains("-v2-") ? CKError(.serverRejectedRequest) : nil }
            try Rig.evidence(phone)
            await phone.engine.retryPendingSync()
            await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
            XCTAssertFalse(trying(phone), "\(end): an event alone waits: no tries")
            Rig.statusEntry(phone, "armingCancelled")
            await phone.engine.retryPendingSync()
            let begun = await Rig.waitUntil(timeout: 5) { trying(phone) }
            XCTAssertTrue(begun, "\(end): a cancelled countdown waits: tries")

            await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
            phone.engine.simulateConnectivityForTesting(online: false)
            let before = phone.saves.attempts.count
            try await Task.sleep(for: .milliseconds(1200))
            XCTAssertEqual(phone.saves.attempts.count, before, "\(end): no network: nothing is tried")
            XCTAssertTrue(trying(phone), "\(end): and it goes on looking")
            phone.engine.simulateConnectivityForTesting(online: true)
            await go(phone)
            let over = await Rig.waitUntil(timeout: 5) { !trying(phone) }
            XCTAssertTrue(over, "\(end): the tries end")
            phone.engine.disarm()
        }
    }
}
