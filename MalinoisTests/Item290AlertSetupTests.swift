//
//  Item290AlertSetupTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, the audit's gaps 1, 11 to 13 and 15 (docs/verification/1.17-test-gaps.md): the sign-ups for alerts that an iCloud
//  account holds, one for a trip and one for a disarm, and what an arm does with them. Every device of the owner's hangs on them, and
//  nothing on a screen shows that one is missing or wrong but the arming list's line. Before, the tests asked the rules, or an account
//  that held no alert at all. Here the account holds some (`ICloudStandIn`), and the arm's own setup reads and changes them through
//  the uploader's real operations. They pass on the code as it is; each was written for the breakages it names
//  (docs/design/1.17/test-gaps/undo_290gaps.py).
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290AlertSetupTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Alerts")
    }

    override func tearDown() {
        CloudExfiltrator.deadlineScaleForTesting = 1
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let tamper = CloudExfiltrator.makeTamperSubscription()
    private static let disarm = CloudExfiltrator.makeDisarmSubscription()

    /// How many alert setups a phone has ended by itself: an arm's, a returning connection's.
    @MainActor
    private final class Setups { var ended = 0 }

    /// A verified Pro phone whose iCloud is `icloud`.
    private func phone(_ icloud: ICloudStandIn, _ setups: Setups, alertsOn: Bool = true) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone { $0.notifyOtherDevices = alertsOn }
        icloud.serve(phone.cloud)
        phone.cloud.automaticSetupFinishedForTesting = { setups.ended += 1 }
        return phone
    }

    private func ids(_ alerts: [CKSubscription]) -> Set<String> { Set(alerts.map(\.subscriptionID)) }

    /// `alert` under its own ID and with its own words, but set off by heartbeats.
    private static func onHeartbeats(_ alert: CKQuerySubscription) -> CKQuerySubscription {
        let wrong = CKQuerySubscription(recordType: CloudExfiltrator.beatRecordTypeV2, predicate: alert.predicate,
                                        subscriptionID: alert.subscriptionID, options: alert.querySubscriptionOptions)
        wrong.notificationInfo = alert.notificationInfo
        return wrong
    }

    /// The owner arms an iPhone whose own Cross-device alerts switch is off. The account's alerts, set up by another device, stay: they
    /// are every device's. Taken away, a trip or a disarm on the owner's other phones would alert nobody (BACKLOG 290, the audit's 1).
    func testArmingWithAlertsOffLeavesTheAccountsAlertsAlone() async throws {
        let icloud = ICloudStandIn(), setups = Setups()
        icloud.alerts = [Self.tamper, Self.disarm]
        let phone = try await phone(icloud, setups, alertsOn: false)
        phone.engine.beginArming()
        let ended = await Item265Rig.waitUntil(timeout: 5) { setups.ended == 1 }
        XCTAssertTrue(ended, "a control: the arm has done what it does about the alerts")
        XCTAssertEqual(ids(icloud.alerts), ids([Self.tamper, Self.disarm]), "both are still there")
        phone.engine.cancelArming()
        let off = await phone.cloud.setCrossDeviceAlerts(false)   // the switch in Settings, which is for every device
        XCTAssertTrue(off, "a control: the switch's own \"off\"")
        XCTAssertEqual(ids(icloud.alerts), [], "a control: it does take them away")
    }

    /// The network is weak as the owner arms, and the account's alerts can't be read. The arming list says that they aren't set up yet, and
    /// goes on saying it after a test alert that can't read them either; the next connection sets them up. Taken for done at either
    /// step, nothing would say so and nothing would try again, and a trip might alert none of the other devices (BACKLOG 290, the
    /// audit's 11 and 15).
    func testAlertsThatCannotBeReadStayOwedAtTheArmAndAfterATestAlert() async throws {
        let icloud = ICloudStandIn(), setups = Setups()
        icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .fails(.networkFailure) : .does }
        let phone = try await phone(icloud, setups)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let owed = await Item265Rig.waitUntil(timeout: 5) { phone.engine.alertSetupOwed }
        XCTAssertTrue(owed, "the arm's setup is still to be done")
        let list = Item265Rig.armCheck(phone)
        XCTAssertTrue(list.contains(ArmCheck.alertSetupOwedLine), "the arming list says so: \(list)")
        await phone.engine.sendTestAlert()
        let line = phone.engine.testAlertLine ?? "no line"
        XCTAssertTrue(line.contains(TestAlert.setupFailedLine), "a control: the test alert couldn't read them either: \(line)")
        XCTAssertTrue(phone.engine.alertSetupOwed, "and it is still to be done")
        icloud.answer = { _ in .does }
        phone.engine.simulateConnectivityForTesting(online: false)
        phone.engine.simulateConnectivityForTesting(online: true)
        let done = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.alertSetupOwed }
        XCTAssertTrue(done, "a control: the next connection does it")
        XCTAssertEqual(ids(icloud.alerts), ids([Self.tamper, Self.disarm]), "a control: both are there")
    }

    /// The account holds an alert under the right name that heartbeats set off, and not a trip, or not a disarm. The arm puts it right and
    /// leaves the other alone. Left as it was, the arm would report the alerts as set up, and nobody would be told (BACKLOG 290, the
    /// audit's 12).
    func testAnArmPutsRightAnAlertThatFiresOnTheWrongRecords() async throws {
        for (alert, other) in [(Self.tamper, Self.disarm), (Self.disarm, Self.tamper)] {
            let icloud = ICloudStandIn(), setups = Setups()
            icloud.alerts = [Self.onHeartbeats(alert), other]
            let phone = try await phone(icloud, setups)
            phone.engine.beginArming()
            let ended = await Item265Rig.waitUntil(timeout: 5) { setups.ended == 1 }
            XCTAssertTrue(ended, "a control: the arm's setup has ended")
            phone.engine.cancelArming()
            let saved = icloud.alertChanges.flatMap { $0.subscriptionsToSave ?? [] }.map(\.subscriptionID)
            XCTAssertEqual(saved, [alert.subscriptionID], "the wrong one is saved again, and it alone")
            let now = try XCTUnwrap(icloud.alerts.first { $0.subscriptionID == alert.subscriptionID })
            XCTAssertEqual(CloudExfiltrator.shape(of: now), CloudExfiltrator.shape(of: alert), "it fires on what it should")
        }
    }

    /// The network hangs as the owner arms, and the disarm alert is missing: iCloud takes its save and never answers. After its twenty
    /// seconds, here one, the setup gives up, the arming list says that the alerts aren't set up yet, and the five-minute check tries again.
    /// With a longer limit all of that would wait as long (BACKLOG 290, the audit's 13).
    func testAnAlertSaveICloudNeverAnswersEndsTheSetupWithinItsTwentySeconds() async throws {
        let icloud = ICloudStandIn(), setups = Setups()
        icloud.alerts = [Self.tamper]
        icloud.answer = { $0 is CKModifySubscriptionsOperation ? .silent : .does }
        let phone = try await phone(icloud, setups)
        CloudExfiltrator.deadlineScaleForTesting = 0.05   // the asset saves' ten minutes would be half a minute
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let ended = await Item265Rig.waitUntil(timeout: 10) { setups.ended == 1 }
        XCTAssertTrue(ended, "the setup gave up")
        XCTAssertEqual(icloud.alertChanges.map(\.isCancelled), [true], "and its one save with it")
        let owed = await Item265Rig.waitUntil(timeout: 2) { phone.engine.alertSetupOwed }
        XCTAssertTrue(owed, "it is still to be done")
        let list = Item265Rig.armCheck(phone)
        XCTAssertTrue(list.contains(ArmCheck.alertSetupOwedLine), "the arming list says so: \(list)")
    }
}
