//
//  Item290AccountNoticeTests.swift
//  MalinoisTests
//
//  1.18, row 37: iOS tells Malinois that something about the iCloud account changed, a new sign-in or a password entered again. Every upload
//  stops, since Malinois can't know whose iCloud it would end in. Once iOS and iCloud have answered, and it is the verified account, what waits is
//  sent with no other trigger.
//

import CloudKit
import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item290AccountNoticeTests: XCTestCase {

    private typealias Rig = Item265Rig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Notice")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// iOS's own notice, as the uploader hears it.
    private func iOSSaysThatTheAccountChanged() { NotificationCenter.default.post(name: .CKAccountChanged, object: nil) }

    /// A phone whose launch is over, with nothing waiting and no run under way.
    private func quietPhone() async throws -> Item265Phone {
        let phone = try await Rig.phone()
        await Rig.launchReadIsOver(phone)
        let quiet = await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive && !phone.engine.cloudCoordinator.somethingWaitsForASweep }
        XCTAssertTrue(quiet, "nothing waits - a control")
        return phone
    }

    /// An event made without a network, which waits for a run.
    private func waitingEvent(on phone: Item265Phone) throws -> Event {
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        defer { phone.cloud.accountIdentityForTesting = { "account-a" } }
        return try Rig.evidence(phone, cameras: [])
    }

    private func synced(_ event: Event, on phone: Item265Phone) -> Bool { Rig.logged(phone, event)?.cloudSyncState == .synced }

    /// An event waits, the iPhone is disarmed, and the password of the iCloud account was entered again. Red: it waited for the next look at
    /// Malinois, however long that took.
    func testAfterTheNoticeWhatWaitsIsSent() async throws {
        let phone = try await quietPhone()
        let event = try waitingEvent(on: phone)
        iOSSaysThatTheAccountChanged()
        XCTAssertFalse(phone.enrollment.verified, "uploads stop at the notice - a control")
        let gone = await Rig.waitUntil(timeout: 5) { self.synced(event, on: phone) }
        XCTAssertTrue(gone, "once iCloud has named the account, the event goes")
    }

    /// With nothing waiting, as at a start, where the notice comes by itself, no run begins. With another account signed in, none does either, and
    /// the event stays.
    func testNoRunWithNothingWaitingOrUnderAnotherAccount() async throws {
        let phone = try await quietPhone()
        var began = 0
        let listening = phone.engine.$pendingSweepActive.dropFirst().filter { $0 }.sink { _ in began += 1 }
        defer { listening.cancel() }
        iOSSaysThatTheAccountChanged()
        let named = await Rig.waitUntil(timeout: 5) { phone.enrollment.verified }
        XCTAssertTrue(named, "iCloud has named the account again - a control")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(began, 0, "nothing waits: no run")

        let event = try waitingEvent(on: phone)
        phone.cloud.accountIdentityForTesting = { "account-b" }
        iOSSaysThatTheAccountChanged()
        let other = await Rig.waitUntil(timeout: 5) { phone.enrollment.anotherAccountSeen }
        XCTAssertTrue(other, "iCloud has named another account - a control")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(began, 0, "another account's iCloud: no run")
        XCTAssertFalse(synced(event, on: phone), "and the event stays")
    }

    /// The notice comes while a run is sending. What it had under way doesn't count, and one more run follows it, which sends the event. Red: the
    /// event waited.
    func testANoticeDuringARunBringsOneMoreAfterIt() async throws {
        let phone = try await quietPhone()
        let gate = Item265Gate()
        defer { gate.open() }
        let event = try waitingEvent(on: phone)
        phone.saves.reset()
        phone.saves.gate = { _ in gate }
        let run = Task { await phone.engine.retryPendingSync() }
        let underWay = await Rig.waitUntil(timeout: 5) { gate.waiting }
        XCTAssertTrue(underWay, "a run is sending it - a control")
        iOSSaysThatTheAccountChanged()
        let named = await Rig.waitUntil(timeout: 5) { phone.enrollment.verified }
        XCTAssertTrue(named, "iCloud has named the account again - a control")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(phone.saves.attempts.count, 1, "never two runs side by side")
        gate.open()
        await run.value
        let gone = await Rig.waitUntil(timeout: 5) { self.synced(event, on: phone) }
        XCTAssertTrue(gone, "the next one sends it")
    }
}
