//
//  Item290ICloudOffTests.swift
//  MalinoisTests
//
//  1.18, row 21: somebody with the unlocked iPhone switches iCloud off for Malinois in iOS Settings, or signs out. Uploads and iCloud's alerts stop, and only
//  Home said so, and only while it was so. The Event Log keeps it now, and that it is back (ADR 0138).
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290ICloudOffTests: XCTestCase {

    private typealias Rig = Item265Rig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290ICloudOff")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// iOS answers `state` from now on, and says so by its notice.
    private func iOSSays(_ state: CloudExfiltrator.AccountState, to phone: Item265Phone) async throws {
        phone.cloud.accountStatusForTesting = state
        phone.cloud.accountIdentityForTesting = { state == .available ? "account-a" : nil }
        NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
        await Rig.waitUntil(timeout: 5) { phone.cloud.accountState == state && phone.enrollment.verified == (state == .available) }
        try await Task.sleep(for: .milliseconds(50))
    }

    /// The entries on it, the oldest first, each with whether it names an armed session.
    private func said(_ phone: Item265Phone) -> [String] {
        phone.store.events.reversed().filter { ["iCloudOffOrSignedOut", "iCloudAvailableAgain"].contains($0.stateChange ?? "") }
            .map { ($0.stateChange == "iCloudAvailableAgain" ? "back" : "off") + ($0.armedSession == Event.noArmedSession ? "" : ", armed") }
    }

    private func phone(_ configure: (AppSettings) -> Void = { _ in }) async throws -> Item265Phone {
        let phone = try await Rig.phone {
            $0.gracePeriodSeconds = 0
            configure($0)
        }
        phone.engine.beatResultForTesting = { _ in .nothing }   // a sign of life would ask for this Simulator's own iCloud
        await Rig.launchReadIsOver(phone)
        await phone.cloud.refreshAccountState()
        XCTAssertEqual(said(phone), [], "nothing to say yet - a control")
        return phone
    }

    /// Switched off, and on again: an entry for each, once however often iOS is asked meanwhile. The first goes to the owner's other devices once iCloud is back.
    /// Red: neither was written.
    func testOffAndOnAgainAreInTheEventLog() async throws {
        let phone = try await phone()
        try await iOSSays(.noAccount, to: phone)
        for _ in 1...3 { await phone.cloud.refreshAccountState() }
        XCTAssertEqual(said(phone), ["off"], "once")
        let off = try XCTUnwrap(phone.store.events.first { $0.stateChange == "iCloudOffOrSignedOut" })
        XCTAssertEqual(off.sensorSummary, "iCloud off or signed out: uploads and iCloud alerts wait until it is back")
        XCTAssertTrue(phone.enrollment.isBound(off, to: "account-a"), "it belongs to the verified account")
        try await iOSSays(.available, to: phone)
        for _ in 1...3 { await phone.cloud.refreshAccountState() }
        XCTAssertEqual(said(phone), ["off", "back"], "and that it is back, once")
        let gone = await Rig.waitUntil(timeout: 5) { Rig.logged(phone, off)?.cloudSyncState == .synced }
        XCTAssertTrue(gone, "the entry is in iCloud then")
    }

    /// Malinois was closed when iCloud came back: the next start says that it is available, and doesn't say "off" a second time. Red: nothing was written.
    func testAStartGoesOnWhereTheLastOneEnded() async throws {
        let first = try await phone()
        try await iOSSays(.noAccount, to: first)
        XCTAssertEqual(said(first), ["off"], "a control")
        first.store.drainIOForTesting()
        let saves = Item265Saves(), checks = Item265Checks(), camera = FakeCamera(), store = EventStore()
        let cloud = Rig.cloud(enrollment: first.enrollment, saves: saves, checks: checks)
        cloud.accountStatusForTesting = .noAccount   // before the start asks
        cloud.accountIdentityForTesting = { nil }
        let engine = TestIsolation.track(MonitoringEngine(settings: first.settings, eventStore: store, cloud: cloud, camera: camera,
                                                          timing: EngineCharacterizationTests.fastTiming, thermalState: { .nominal }))
        let second = Item265Phone(engine: engine, store: store, settings: first.settings, cloud: cloud, enrollment: first.enrollment,
                                  saves: saves, checks: checks, camera: camera)
        engine.simulateConnectivityForTesting(online: true)
        await Rig.launchReadIsOver(second)
        await cloud.refreshAccountState()
        XCTAssertEqual(cloud.accountState, .noAccount, "a control")
        XCTAssertEqual(said(second), ["off"], "still off: nothing new")
        cloud.accountStatusForTesting = .available
        cloud.accountIdentityForTesting = { "account-a" }
        await cloud.refreshAccountState()
        _ = await cloud.acquireCloudLease()   // as the start's own run asks
        XCTAssertEqual(said(second), ["off", "back"])
    }

    /// Signed out, and then somebody signs in with an account of their own. Nothing uploads, and the log doesn't say that iCloud is available again: it isn't, for
    /// this iPhone's evidence. Once the owner's own account is back, it does.
    func testAnotherAccountSignedInIsNotICloudBack() async throws {
        let phone = try await phone()
        try await iOSSays(.noAccount, to: phone)
        phone.cloud.accountStatusForTesting = .available
        phone.cloud.accountIdentityForTesting = { "account-b" }
        NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
        let other = await Rig.waitUntil(timeout: 5) { phone.enrollment.anotherAccountSeen }
        XCTAssertTrue(other, "another account is named - a control")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(said(phone), ["off"])
        try await iOSSays(.available, to: phone)
        let back = await Rig.waitUntil(timeout: 5) { self.said(phone) == ["off", "back"] }
        XCTAssertTrue(back, "\(said(phone))")
    }

    /// Again and again: three in an armed session and three between two. The third stands for all that follow in its time, so that the log's last word is never
    /// "available again" while iCloud may be off once more. The next time begins with what is so then. Red: none.
    func testThreeInAnArmedSessionAndThreeBetweenTwo() async throws {
        let phone = try await phone()
        func fiveTimes() async throws {
            for _ in 1...5 {
                try await iOSSays(.noAccount, to: phone)
                try await iOSSays(.available, to: phone)
            }
        }
        try await fiveTimes()
        let before = ["off", "back", "off", "back", "off"]
        XCTAssertEqual(said(phone), before, "three before the arm")
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        let there = await Rig.waitUntil(timeout: 5) { self.said(phone).last == "back, armed" }
        XCTAssertTrue(there, "iCloud is there as the armed session begins: \(said(phone))")
        try await fiveTimes()
        let during = ["back, armed", "off, armed", "back, armed", "off, armed", "back, armed", "off, armed"]
        XCTAssertEqual(Array(said(phone).suffix(6)), during, "three in it, after what is so as it begins")
        try await iOSSays(.noAccount, to: phone)
        phone.engine.disarm()
        await phone.cloud.refreshAccountState()
        XCTAssertEqual(said(phone).last, "off", "still off after the disarm: said once more, since it may have been back meanwhile")
    }

    /// Where iCloud was never verified, or backup is off, nothing waits for iCloud, and nothing is said; nor of iOS's other answers. It holds before and after.
    func testWhereNothingWaitsForICloudNothingIsSaid() async throws {
        let off = try await phone { $0.cloudBackup = false }
        try await iOSSays(.noAccount, to: off)
        XCTAssertEqual(said(off), [], "backup off")
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("none/state.json")
        let never = try await Rig.phone(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        never.cloud.accountStatusForTesting = .noAccount
        await never.cloud.refreshAccountState()
        XCTAssertEqual(said(never), [], "never verified")
        let phone = try await phone()
        for state in [CloudExfiltrator.AccountState.temporarilyUnavailable, .restricted, .error("x"), .available] {
            phone.cloud.accountStatusForTesting = state
            await phone.cloud.refreshAccountState()
            XCTAssertEqual(said(phone), [], "\(state)")
        }
    }
}
