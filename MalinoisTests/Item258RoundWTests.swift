import CloudKit
import XCTest
@testable import Malinois

/// A subscription's save counts only when iCloud confirms that subscription itself, as a record's save does (`saveError`)
/// and a deletion's does (BACKLOG 258, round w). The stand-in drives the real operation's callbacks as CloudKit would:
/// each subscription's own answer, then the operation's.
@MainActor
final class Item258RoundWTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisRoundW")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
    }

    /// What iCloud's stand-in answers and was asked: a refused subscription gets a failure of its own, an unanswered one
    /// no answer at all; every operation itself answers success, as on 2026-11-24.
    private final class Calls {
        var existing: [CKSubscription] = []
        var refused: Set<String> = []
        var unanswered: Set<String> = []
        var asked: [String] = []
        var recordsSaved: [String] = []
    }

    private static func answer(_ operation: CKModifySubscriptionsOperation, _ calls: Calls) {
        for subscription in operation.subscriptionsToSave ?? [] {
            let id = subscription.subscriptionID
            calls.asked.append(id)
            if calls.unanswered.contains(id) { continue }
            operation.perSubscriptionSaveBlock?(id, calls.refused.contains(id)
                ? .failure(CKError(.invalidArguments)) : .success(subscription))
        }
        operation.modifySubscriptionsResultBlock?(.success(()))
    }

    private func verifiedEnrollment() async throws -> CloudEnrollment {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        return enrollment
    }

    private func makeCloud(_ calls: Calls) async throws -> CloudExfiltrator {
        let cloud = CloudExfiltrator(enrollment: try await verifiedEnrollment())
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { calls.existing }
        cloud.subscriptionSaveSubmitForTesting = { operation in Self.answer(operation, calls) }
        cloud.readSubmitForTesting = { _ in }
        cloud.readDeadlineForTesting = 0.2
        cloud.testRecordSaveForTesting = { record in calls.recordsSaved.append(record.recordID.recordName) }
        cloud.testRecordDeleteForTesting = { _ in true }
        return cloud
    }

    /// Round m's test rig, with no paired watch: an installation verified for "account-a", Pro, alerts and backup on,
    /// online; the account already has the tamper and disarm subscriptions as this build makes them, so a test saves only
    /// its own.
    private func makeTestRig(_ calls: Calls) async throws -> Rig {
        calls.existing = [CloudExfiltrator.makeTamperSubscription(), CloudExfiltrator.makeDisarmSubscription()]
        let cloud = try await makeCloud(calls)
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        settings.responseMode = .siren
        settings.jammingResponse = true
        settings.enabledSensors = [.touch, .motion]
        settings.notifyOtherDevices = true
        settings.cloudBackup = true
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        engine.testAlertWatchReadyForTesting = false
        engine.testAlertWatchSendForTesting = { _ in }
        return Rig(engine: engine, store: store, settings: settings)
    }

    /// The case of 2026-11-24: iCloud refuses the test's own subscription and the operation still answers success. The
    /// test is not sent, its record is not saved, and the line says why in the approved words (T11). Red: "Sent at …",
    /// with the record saved and no device alerted.
    func testATestWhoseOwnSubscriptionICloudRefusesSaysItWasNotSent() async throws {
        let calls = Calls()
        calls.refused = [CloudExfiltrator.testSubscriptionID]
        let rig = try await makeTestRig(calls)
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.asked, [CloudExfiltrator.testSubscriptionID], "only the test's own subscription was missing")
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.notSentLine + " " + TestAlert.ownAlertFailedLine)
        XCTAssertEqual(calls.recordsSaved, [], "no record without the subscription it would fire")
    }

    /// iCloud's operation answers success without a word for the test's own subscription: silence is not success. Red:
    /// "Sent at …".
    func testATestWhoseOwnSubscriptionICloudLeavesUnansweredSaysItWasNotSent() async throws {
        let calls = Calls()
        calls.unanswered = [CloudExfiltrator.testSubscriptionID]
        let rig = try await makeTestRig(calls)
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.notSentLine + " " + TestAlert.ownAlertFailedLine)
        XCTAssertEqual(calls.recordsSaved, [])
    }

    /// Guard: iCloud confirms the test's own subscription, so the test is sent and its record saved.
    func testATestWhoseOwnSubscriptionICloudConfirmsIsSent() async throws {
        let calls = Calls()
        let rig = try await makeTestRig(calls)
        await rig.engine.sendTestAlert()
        let line = try XCTUnwrap(rig.engine.testAlertLine)
        XCTAssertTrue(line.hasPrefix("Sent at "), line)
        XCTAssertEqual(calls.recordsSaved.count, 1)
    }

    /// The alert setup shares the save: iCloud refusing the disarm subscription leaves Cross-device alerts unconfirmed,
    /// though the tamper one was saved and both operations answered success. Red: confirmed.
    func testTheAlertSetupIsNotConfirmedWhenICloudRefusesTheDisarmSubscription() async throws {
        let calls = Calls()
        calls.refused = [CloudExfiltrator.makeDisarmSubscription().subscriptionID]
        let cloud = try await makeCloud(calls)
        let enabled = await cloud.setCrossDeviceAlerts(true)
        XCTAssertFalse(enabled)
        XCTAssertEqual(Set(calls.asked), Set([CloudExfiltrator.makeTamperSubscription().subscriptionID,
                                              CloudExfiltrator.makeDisarmSubscription().subscriptionID]))
    }

    /// The rule, as a record's save has it: an operation error stands, but a partial one, which the answers settle; then
    /// a refusal of the subscription stands; then a subscription with no answer fails; and another subscription's
    /// refusal in the same operation does not count. Red: only the operation's own error counted.
    func testTheRuleForASubscriptionsSave() {
        let results = CloudExfiltrator.SubscriptionSaveResults()
        results.record("saved", .success(CloudExfiltrator.makeTamperSubscription()))
        results.record("refused", .failure(CKError(.invalidArguments)))
        XCTAssertNil(results.error(operationError: nil, expecting: ["saved"]))
        XCTAssertEqual((results.error(operationError: nil, expecting: ["refused"]) as? CKError)?.code, .invalidArguments)
        XCTAssertNotNil(results.error(operationError: nil, expecting: ["unanswered"]))
        XCTAssertEqual((results.error(operationError: CKError(.networkFailure), expecting: ["saved"]) as? CKError)?.code,
                       .networkFailure)
        XCTAssertNil(results.error(operationError: CKError(.partialFailure), expecting: ["saved"]))
        XCTAssertNotNil(results.error(operationError: CKError(.partialFailure), expecting: ["refused"]))
    }
}
