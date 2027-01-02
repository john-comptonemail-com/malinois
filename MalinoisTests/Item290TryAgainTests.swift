//
//  Item290TryAgainTests.swift
//  MalinoisTests
//
//  What failed is tried again at the five-minute check while armed and at each return to the screen, from one list and in its order
//  (ADR 0100). The two places don't ask for the same: these tests hold where they differ, and that no caller can change the order. That a
//  save of the event log, an upload and an alert setup are tried again at all is held by Item290FailedSaveTests and Item248RoundKTests.
//

import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item290TryAgainTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290TryAgain")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Armed, with everything sent. The check then begins no round of uploads, which would ask iCloud about the account every five minutes
    /// for nothing. Malinois coming back to the screen begins one all the same: a round also asks whose account is signed in, and acts on a reset
    /// of iCloud's protected data.
    func testWithNothingWaitingTheCheckBeginsNoRoundAndAReturnDoes() async throws {
        let phone = try await armedWithEverythingSent()
        defer { phone.engine.disarm() }
        let rounds = Rounds(phone)

        phone.engine.runArmedCheck()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(rounds.begun, 0, "nothing waits: the check asks iCloud nothing")

        phone.engine.handleScenePhase(true)
        let begun = await Item265Rig.waitUntil(timeout: 3) { rounds.begun == 1 && !phone.engine.pendingSweepActive }
        XCTAssertTrue(begun, "the return begins one, and it ends: \(rounds.begun)")
    }

    /// An upload that waits begins a round at the check, one for all that waits.
    func testWithAnUploadWaitingTheCheckBeginsOneRound() async throws {
        let phone = try await armedWithEverythingSent()
        defer { phone.engine.disarm() }
        let rounds = Rounds(phone)
        let waiting = Item265Rig.statusEntry(phone, Event.resumedKind(seconds: 40))

        phone.engine.runArmedCheck()
        let sent = await Item265Rig.waitUntil(timeout: 3) {
            Item265Rig.logged(phone, waiting)?.cloudSyncState == .synced && !phone.engine.pendingSweepActive
        }
        XCTAssertTrue(sent, "the check sent it")
        XCTAssertEqual(rounds.begun, 1, "in one round")
    }

    /// An alert setup that failed is tried again by the check. A return to the screen leaves it to the check, and to the network's return.
    func testAFailedAlertSetupIsTriedAgainByTheCheckAndNotByAReturn() async throws {
        let phone = try await armedWithEverythingSent()
        defer { phone.engine.disarm() }
        var asked = 0
        phone.cloud.existingSubscriptionsForTesting = { asked += 1; return [] }
        phone.engine.alertSetupOwed = true

        phone.engine.handleScenePhase(true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(asked, 0, "the return doesn't ask for the account's alerts")
        XCTAssertTrue(phone.engine.alertSetupOwed, "and the setup is still to be done")

        phone.engine.runArmedCheck()
        let done = await Item265Rig.waitUntil(timeout: 3) { !phone.engine.alertSetupOwed }
        XCTAssertTrue(done, "the check does it")
        XCTAssertGreaterThan(asked, 0, "by asking for the account's alerts")
    }

    /// The order is the list's, whatever a caller names and however it names it: the event log's save first, which needs no network and which
    /// a sending may need.
    func testTheOrderIsTheListsWhateverACallerNames() {
        XCTAssertEqual(TryAgain.allCases, [.missedLines, .logSave, .accountNote, .seenMark, .waitingUploads, .uploadRound, .alertSetup])
        XCTAssertEqual(TryAgain.inOrder([.alertSetup, .waitingUploads, .logSave]), [.logSave, .waitingUploads, .alertSetup])
        XCTAssertEqual(TryAgain.inOrder([.uploadRound, .logSave]), [.logSave, .uploadRound])
        XCTAssertEqual(TryAgain.inOrder(TryAgain.onThisPhone), [.missedLines, .logSave, .accountNote, .seenMark], "what needs no network")
        XCTAssertEqual(TryAgain.inOrder([]), [])
    }

    /// And that is the order in which the engine asks: with an upload and an alert setup waiting, the round of uploads begins first, and the
    /// setup of the account's alerts after it. A guard; the test above holds the list alone.
    func testTheEngineAsksInThatOrder() async throws {
        let phone = try await armedWithEverythingSent()
        defer { phone.engine.disarm() }
        var asked: [String] = []
        let listening = phone.engine.$pendingSweepActive.dropFirst().filter { $0 }.sink { _ in asked.append("uploads") }
        defer { listening.cancel() }
        phone.cloud.automaticSetupBeganForTesting = { asked.append("alerts") }   // as it begins: how long its answers take says nothing
        _ = Item265Rig.statusEntry(phone, Event.resumedKind(seconds: 40))
        phone.engine.alertSetupOwed = true
        phone.engine.tryAgain([.alertSetup, .waitingUploads, .logSave])
        let done = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.alertSetupOwed && !phone.engine.pendingSweepActive }
        XCTAssertTrue(done, "both are done")
        XCTAssertEqual(asked, ["uploads", "alerts"])
    }

    // MARK: - The phone

    /// Counts the rounds of uploads that begin from here on.
    @MainActor private final class Rounds {
        private(set) var begun = 0
        private var listening: AnyCancellable?
        init(_ phone: Item265Phone) {
            listening = phone.engine.$pendingSweepActive.dropFirst().filter { $0 }.sink { [weak self] _ in self?.begun += 1 }
        }
    }

    /// Armed and online, its alerts set up, with nothing left to send.
    private func armedWithEverythingSent() async throws -> Item265Phone {
        let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 0 }
        await Item265Rig.launchReadIsOver(phone)
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed - a control")
        let quiet = await Item265Rig.waitUntil(timeout: 10) {
            !phone.engine.cloudCoordinator.somethingWaitsForASweep && !phone.engine.pendingSweepActive && phone.engine.armICloudChecks?.out != true
        }
        XCTAssertTrue(quiet, "everything is sent - a control")
        XCTAssertFalse(phone.engine.alertSetupOwed, "and the alerts are set up - a control")
        return phone
    }
}
