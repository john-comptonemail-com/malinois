//
//  Item248RoundMTests.swift
//  MalinoisTests
//
//  BACKLOG item 248's first everyday item, round m (ADR 0102; the owner, 2026-11-20: "a, a, a, wording approved", then,
//  after the second path inventory, "a, a, wording approved"): the test alert. One tap sends a test to the owner's other
//  devices through iCloud, with a record type and subscription of its own, and to this iPhone's paired Apple Watch
//  through the direct link, each part wherever a real alert's part would go; it arrives as a tamper alert does (Time
//  Sensitive, waking the apps), outside the burst count and every event log; the line under the button says what went and
//  why the rest did not. Written before the change, red at that commit; the tests named as guards pass on both sides.
//

import XCTest
import CloudKit
import SwiftUI
import UserNotifications
@testable import Malinois

@MainActor
final class Item248RoundMTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248M")
        UserDefaults.standard.removeObject(forKey: TestAlert.lastStartKey)
        UserDefaults.standard.removeObject(forKey: CloudExfiltrator.lastTestRecordKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: TestAlert.lastStartKey)
        UserDefaults.standard.removeObject(forKey: CloudExfiltrator.lastTestRecordKey)
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The words (T1 to T13, the owner's)

    /// Guard: the words are the owner's, as approved (2026-11-20).
    func testTheWordsAreTheOwners() {
        XCTAssertEqual(TestAlert.buttonTitle, "Send a test alert")
        // Since 1.17 that a test speaks of now alone (A3, field-19; the owner, 2026-12-22: "Approve all eight").
        XCTAssertEqual(TestAlert.captionText, "Sends a test to your other devices and this iPhone's paired Apple Watch, to "
                       + "show that alerts from this iPhone reach them. "
                       + "It shows that they arrive now. Send one again after a new iPhone, Apple Account password or Wi-Fi.")
        XCTAssertEqual(TestAlert.alertBody, "Test alert: Malinois alerts reach this device.")
        XCTAssertEqual(TestAlert.notSentLine, "The test wasn't sent.")
        XCTAssertEqual(TestAlert.watchOnlyLine, "Sent to this iPhone's paired Apple Watch only.")
        XCTAssertEqual(TestAlert.setupFailedLine, "The alerts couldn't be set up in iCloud. Try again in a minute.")
        XCTAssertEqual(TestAlert.noAnswerLine, "iCloud didn't answer. Try again in a minute.")
        XCTAssertEqual(TestAlert.refusedLine, "iCloud refused the test. Try again later.")
        XCTAssertEqual(TestAlert.accountChangedLine, "The iCloud account changed during the test.")
        XCTAssertEqual(TestAlert.ownAlertFailedLine,
                       "iCloud couldn't set up the test's own alert. Your tamper and disarm alerts are set up.")
        XCTAssertEqual(TestAlert.sendingLine, "Sending the test…")
        XCTAssertEqual(TestAlert.againLine, "You can send another test in a minute.")
    }

    /// T4 names the time the test went, and the watch only when its part went. Red: no such line.
    func testTheSentLineNamesTheTimeAndTheWatch() {
        let at = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let time = at.formatted(date: .omitted, time: .shortened)
        XCTAssertEqual(TestAlert.sentLine(at: at, watch: true),
                       "Sent at \(time). Within a minute it should show on your other devices and on this iPhone's paired "
                       + "Apple Watch, but not on this iPhone itself. Where it doesn't show, check that device's "
                       + "notification settings for Malinois and for any Focus that is on.")
        XCTAssertEqual(TestAlert.sentLine(at: at, watch: false),
                       "Sent at \(time). Within a minute it should show on your other devices, but not on this iPhone "
                       + "itself. Where it doesn't show, check that device's notification settings for Malinois and for "
                       + "any Focus that is on.")
    }

    /// The line under the button says what went, then why the rest did not (the owner's (3) after the inventory). Red: no
    /// line.
    func testTheLineSaysWhatWentThenWhyTheRestDidNot() {
        let at = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertEqual(TestAlert.line(iCloud: .sent, watchSent: true, at: at), TestAlert.sentLine(at: at, watch: true))
        XCTAssertEqual(TestAlert.line(iCloud: .sent, watchSent: false, at: at), TestAlert.sentLine(at: at, watch: false))
        let cases: [(TestAlert.ICloudOutcome, String)] = [
            (.full, ArmCheck.iCloudFullLine),
            (.notTried(ArmCheck.backupOffNoAlertsLine), ArmCheck.backupOffNoAlertsLine),
            (.setupFailed, TestAlert.setupFailedLine),
            (.refused, TestAlert.refusedLine),
            (.accountChanged, TestAlert.accountChangedLine),
            (.ownAlertFailed, TestAlert.ownAlertFailedLine),
        ]
        for (outcome, reason) in cases {
            XCTAssertEqual(TestAlert.line(iCloud: outcome, watchSent: true, at: at), TestAlert.watchOnlyLine + " " + reason)
            XCTAssertEqual(TestAlert.line(iCloud: outcome, watchSent: false, at: at), TestAlert.notSentLine + " " + reason)
        }
        // No answer claims nothing of iCloud's part, which may have gone (the owner's words, 2026-11-21; GPT-6-m4.3).
        XCTAssertEqual(TestAlert.line(iCloud: .noAnswer, watchSent: true, at: at),
                       TestAlert.sentToWatchLine + " " + TestAlert.noAnswerLine)
        XCTAssertEqual(TestAlert.line(iCloud: .noAnswer, watchSent: false, at: at), TestAlert.noAnswerLine)
    }

    // MARK: - The button

    /// Guard: on the free tier there is no button (alerts are Pro).
    func testTheButtonIsHiddenOnTheFreeTier() {
        var input = ArmCheck.Input()
        input.pro = false
        XCTAssertEqual(TestAlert.availability(input, watchReady: true, sending: false, tooSoon: false), .hidden)
    }

    /// With Cross-device alerts off the button is greyed, with the arm check's N8 under it. Red: hidden.
    func testWithAlertsOffTheButtonIsGreyedWithTheArmChecksLine() {
        var input = ArmCheck.Input()
        input.alertsOn = false
        XCTAssertEqual(TestAlert.availability(input, watchReady: true, sending: false, tooSoon: false),
                       .greyed(ArmCheck.alertsOffLine))
        input.backupOn = false
        XCTAssertEqual(TestAlert.availability(input, watchReady: true, sending: false, tooSoon: false),
                       .greyed(ArmCheck.alertsOffLine), "N8 with backup off too")
    }

    /// While a test is under way the button reads T12, and for a minute after it began, T13. Red: hidden.
    func testWhileATestIsUnderWayAndForAMinuteTheButtonIsGreyed() {
        let input = ArmCheck.Input()
        XCTAssertEqual(TestAlert.availability(input, watchReady: true, sending: true, tooSoon: true),
                       .greyed(TestAlert.sendingLine))
        XCTAssertEqual(TestAlert.availability(input, watchReady: true, sending: false, tooSoon: true),
                       .greyed(TestAlert.againLine))
    }

    /// Each reason iCloud's part cannot go is the arm check's own line, in the order the arm check gives them. Red: none.
    func testEachReasonICloudCannotTakeTheTestIsTheArmChecksLine() {
        XCTAssertNil(TestAlert.iCloudReason(ArmCheck.Input()), "everything in place")
        var input = ArmCheck.Input()
        input.backupOn = false
        XCTAssertEqual(TestAlert.iCloudReason(input), ArmCheck.backupOffNoAlertsLine, "N5")
        input = ArmCheck.Input()
        input.cloudUnavailable = true
        XCTAssertEqual(TestAlert.iCloudReason(input), ArmCheck.iCloudUnavailableLine, "N6, no container")
        input = ArmCheck.Input()
        input.accountUnavailable = true
        XCTAssertEqual(TestAlert.iCloudReason(input), ArmCheck.iCloudUnavailableLine, "N6, no account")
        input = ArmCheck.Input()
        input.verified = false
        input.newEventsBound = false
        XCTAssertEqual(TestAlert.iCloudReason(input), ArmCheck.iCloudNotVerifiedLine, "N4")
        input.newEventsBound = true
        XCTAssertNil(TestAlert.iCloudReason(input), "new events wait for the verified account: the arm check says nothing")
        input = ArmCheck.Input()
        input.online = false
        XCTAssertEqual(TestAlert.iCloudReason(input), ArmCheck.noNetworkUploadsLine, "N10")
    }

    /// Where iCloud's part cannot go, a paired watch's part still can, as a real alert's does (the owner's (2)); with no
    /// watch the button is greyed with the reason. With everything in place, both parts go. Red: hidden.
    func testTheWatchsPartGoesWhereICloudsCannotAndBothGoWhenTheyCan() {
        var input = ArmCheck.Input()
        XCTAssertEqual(TestAlert.availability(input, watchReady: true, sending: false, tooSoon: false),
                       .ready(iCloudReason: nil, watch: true))
        XCTAssertEqual(TestAlert.availability(input, watchReady: false, sending: false, tooSoon: false),
                       .ready(iCloudReason: nil, watch: false))
        input.online = false
        XCTAssertEqual(TestAlert.availability(input, watchReady: true, sending: false, tooSoon: false),
                       .ready(iCloudReason: ArmCheck.noNetworkUploadsLine, watch: true))
        XCTAssertEqual(TestAlert.availability(input, watchReady: false, sending: false, tooSoon: false),
                       .greyed(ArmCheck.noNetworkUploadsLine))
    }

    /// Another test waits a minute: in this run by the clock no setting moves, across a launch by the wall clock, unless
    /// that clock was set back past the last. Red: never waits.
    func testAnotherTestWaitsAMinuteInThisRunAndAcrossALaunch() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertTrue(TestAlert.tooSoon(sinceInThisRun: 30, lastWall: nil, now: now))
        XCTAssertFalse(TestAlert.tooSoon(sinceInThisRun: 61, lastWall: now, now: now), "this run's clock decides")
        XCTAssertTrue(TestAlert.tooSoon(sinceInThisRun: nil, lastWall: now.addingTimeInterval(-30), now: now))
        XCTAssertFalse(TestAlert.tooSoon(sinceInThisRun: nil, lastWall: now.addingTimeInterval(-61), now: now))
        XCTAssertFalse(TestAlert.tooSoon(sinceInThisRun: nil, lastWall: now.addingTimeInterval(600), now: now),
                       "a clock set back past the last cannot measure it")
        XCTAssertFalse(TestAlert.tooSoon(sinceInThisRun: nil, lastWall: nil, now: now))
    }

    // MARK: - iCloud's part: its subscription and its record

    /// The test's own subscription: its record type, its ID, T3, and a real alert's sound, wake and extension, so it
    /// arrives as a tamper alert does (the owner's (1)). Red: a stand-in.
    func testTheTestHasASubscriptionOfItsOwnThatAlertsAsARealAlertDoes() throws {
        let subscription = CloudExfiltrator.makeTestSubscription()
        XCTAssertEqual(subscription.recordType, "TamperEventTestV2")
        XCTAssertEqual(subscription.subscriptionID, "malinois-test-v2-sub")
        XCTAssertEqual(subscription.predicate, NSPredicate(value: true))
        XCTAssertEqual(subscription.querySubscriptionOptions, [.firesOnRecordCreation])
        let info = try XCTUnwrap(subscription.notificationInfo)
        XCTAssertEqual(info.title, "Malinois")
        XCTAssertEqual(info.alertBody, TestAlert.alertBody)
        XCTAssertEqual(info.soundName, "default")
        XCTAssertTrue(info.shouldSendContentAvailable, "it wakes the apps, as a real alert does")
        XCTAssertTrue(info.shouldSendMutableContent, "the extension makes it Time Sensitive")
        XCTAssertNil(info.desiredKeys, "it asks for no field (ADR 0046)")
    }

    /// The test record holds no field and is named for the test; only such a name is a test record's. Red: a stand-in.
    func testTheTestRecordHasNoFieldAndANameOfItsOwn() {
        let id = UUID()
        let record = CloudExfiltrator.makeTestRecord(id: id)
        XCTAssertEqual(record.recordType, "TamperEventTestV2")
        XCTAssertEqual(record.recordID.recordName, "test-v2-" + id.uuidString)
        XCTAssertEqual(record.allKeys(), [])
        XCTAssertEqual(record.encryptedValues.allKeys(), [])
        XCTAssertTrue(CloudExfiltrator.isTestRecordName("test-v2-" + id.uuidString))
        XCTAssertFalse(CloudExfiltrator.isTestRecordName("meta-v2-" + id.uuidString), "an evidence record")
        XCTAssertFalse(CloudExfiltrator.isTestRecordName("test-v2-not-an-id"))
    }

    /// Guard: the alert setup an arm or a returning connection makes leaves the test's subscription out, so its failure
    /// can never read as the alert setup's.
    func testTheAlertSetupLeavesTheTestSubscriptionOut() {
        XCTAssertEqual(CloudExfiltrator.subscriptionsToSave(existing: [:]).map(\.subscriptionID),
                       [CloudExfiltrator.makeTamperSubscription().subscriptionID,
                        CloudExfiltrator.makeDisarmSubscription().subscriptionID])
        XCTAssertFalse(CloudExfiltrator.subscriptionIDsToRemove.contains("malinois-test-v2-sub"),
                       "not among the IDs whose removal the switch's off counts")
    }

    /// Turning alerts off removes the test's subscription in the same step, and its failure there does not count. Red: it
    /// is left.
    func testTurningAlertsOffRemovesTheTestSubscriptionWithoutCountingIt() async throws {
        let cloud = try await verifiedCloud()
        var asked: [String] = []
        cloud.subscriptionDeleteSubmitForTesting = { operation in
            asked = operation.subscriptionIDsToDelete ?? []
            for id in asked {
                let result: Result<Void, Error> = id == "malinois-test-v2-sub" ? .failure(CKError(.permissionFailure)) : .success(())
                operation.perSubscriptionDeleteBlock?(id, result)
            }
            let partial = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey:
                ["malinois-test-v2-sub": CKError(.permissionFailure)]])
            operation.modifySubscriptionsResultBlock?(.failure(partial))
        }
        let removed = await cloud.setCrossDeviceAlerts(false)
        XCTAssertTrue(asked.contains("malinois-test-v2-sub"), "the test's subscription is asked to go: \(asked)")
        XCTAssertTrue(removed, "its failure does not count")
    }

    /// iCloud's part checks for itself, at each step, what the button checked before it began: no account (N6), an
    /// installation not verified (N4), backup off (N5) before the setup and again after its waits, and the alerts switch
    /// turned off during the setup (N8). Nothing is saved past the step that refused. Red: nothing is checked.
    func testTheCloudsPartChecksTheAccountTheBackupAndTheAlertsSwitchAtEachStep() async throws {
        let noAccount = try await verifiedCloud()
        noAccount.accountIdentityForTesting = { nil }
        let none = await noAccount.sendTestAlert(id: UUID()) { true }
        XCTAssertEqual(none.outcome, .notTried(ArmCheck.iCloudUnavailableLine))
        XCTAssertNil(none.setupDone)
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let unverified = CloudExfiltrator(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        unverified.accountIdentityForTesting = { "account-a" }
        let notVerified = await unverified.sendTestAlert(id: UUID()) { true }
        XCTAssertEqual(notVerified.outcome, .notTried(ArmCheck.iCloudNotVerifiedLine))
        var asked: [String] = []
        var records: [String] = []
        let cloud = try await verifiedCloud()
        cloud.existingSubscriptionsForTesting = { [] }
        cloud.subscriptionSaveForTesting = { subscription in asked.append(subscription.subscriptionID); return true }
        cloud.testRecordSaveForTesting = { record in records.append(record.recordID.recordName) }
        cloud.backupOn = { false }
        let backupOff = await cloud.sendTestAlert(id: UUID()) { true }
        XCTAssertEqual(backupOff.outcome, .notTried(ArmCheck.backupOffNoAlertsLine))
        XCTAssertNil(backupOff.setupDone, "refused before the setup")
        XCTAssertEqual(asked, [], "nothing set up")
        var backup = true
        cloud.backupOn = { backup }
        cloud.subscriptionSaveForTesting = { subscription in
            asked.append(subscription.subscriptionID)
            backup = false   // turned off while the setup waits
            return true
        }
        let turnedOff = await cloud.sendTestAlert(id: UUID()) { true }
        XCTAssertEqual(turnedOff.outcome, .notTried(ArmCheck.backupOffNoAlertsLine), "read again after the setup")
        XCTAssertEqual(turnedOff.setupDone, true)
        XCTAssertEqual(records, [], "no record")
        var alerts = true
        cloud.backupOn = { true }
        cloud.subscriptionSaveForTesting = { subscription in
            asked.append(subscription.subscriptionID)
            if subscription.subscriptionID == "malinois-disarm-v2-sub" { alerts = false }   // the switch, during the setup
            return true
        }
        let alertsOff = await cloud.sendTestAlert(id: UUID()) { alerts }
        XCTAssertEqual(alertsOff.outcome, .notTried(ArmCheck.alertsOffLine), "the switch, asked after each wait")
        XCTAssertEqual(records, [], "no record")
    }

    // MARK: - A test, through the engine

    /// A test makes the alert setup, then its own subscription, then its record, and then tells the watch, in that order;
    /// the line is T4; nothing enters the event log. Red: nothing is sent.
    func testATestSetsTheAlertsUpThenItsSubscriptionThenItsRecordThenTellsTheWatch() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: true)
        let before = rig.store.events.count
        await rig.engine.sendTestAlert()
        let record = try XCTUnwrap(calls.recordsSaved.first, "a test record")
        XCTAssertTrue(CloudExfiltrator.isTestRecordName(record))
        let watch = try XCTUnwrap(calls.watchSent.first, "the watch is told")
        XCTAssertEqual(watch.kind, .test)
        XCTAssertEqual("test-v2-" + watch.eventID.uuidString, record, "the watch pairs the two copies by the test's ID")
        XCTAssertEqual(calls.order, ["sub:malinois-tamper-meta-v2-sub", "sub:malinois-disarm-v2-sub",
                                     "sub:malinois-test-v2-sub", "record:" + record, "watch"])
        let line = try XCTUnwrap(rig.engine.testAlertLine)
        XCTAssertTrue(line.hasPrefix("Sent at ") && line.contains("paired Apple Watch, but not on this iPhone"), line)
        XCTAssertEqual(rig.store.events.count, before, "never in the event log")
        XCTAssertFalse(rig.engine.testAlertSending)
    }

    /// Without a paired watch the line leaves the watch out; the account's existing subscriptions are not saved again.
    /// Red: nothing is sent.
    func testATestWithoutAWatchSkipsTheSubscriptionsTheAccountHas() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        calls.existing = [CloudExfiltrator.makeTamperSubscription(), CloudExfiltrator.makeDisarmSubscription(),
                          CloudExfiltrator.makeTestSubscription()]
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.subscriptionsSaved, [], "the account has all three")
        XCTAssertEqual(calls.recordsSaved.count, 1)
        XCTAssertEqual(calls.watchSent, [])
        let line = try XCTUnwrap(rig.engine.testAlertLine)
        XCTAssertTrue(line.contains("on your other devices, but not on this iPhone itself"), line)
    }

    /// A test iCloud refuses for a full iCloud says so (N7) and sets the arm check's full-iCloud line; with a watch, its
    /// part still went. Red: nothing is said or set.
    func testAFullICloudIsSaidAndSetsTheFullLine() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: true)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.watchOnlyLine + " " + ArmCheck.iCloudFullLine)
        XCTAssertTrue(rig.engine.cloudPushRefused)
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota)
        XCTAssertTrue(ArmCheck.lines(rig.engine.armCheckInput).contains { $0.text == ArmCheck.iCloudFullLine })
        XCTAssertEqual(calls.watchSent.count, 1, "the watch's part went after iCloud's answer")
    }

    /// A test that goes through clears a full iCloud's refusal, and only that: another refusal stays for the upload it
    /// is about. Red: nothing is cleared.
    func testATestThatGoesThroughClearsOnlyAFullICloudsRefusal() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "full first")
        allowAnotherTest(rig)
        calls.recordError = nil
        await rig.engine.sendTestAlert()
        XCTAssertFalse(rig.engine.cloudPushRefused, "the full iCloud's refusal is cleared")
        XCTAssertFalse(rig.engine.cloudPushRefusedForQuota)
        // An evidence upload refused for another reason stays refused through a test that goes through.
        cloud.saveAttemptForTesting = { _ in throw CKError(.permissionFailure) }
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        rig.enrollment.registerLocalEvent(event)
        rig.store.add(event)
        await rig.engine.exfiltrate(event)
        XCTAssertTrue(rig.engine.cloudPushRefused, "refused, not for a full iCloud")
        XCTAssertFalse(rig.engine.cloudPushRefusedForQuota)
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefused, "a test does not clear another refusal")
    }

    /// An alert setup that fails sends no record and says T7, and the setup is owed, as an arm's would be; the watch's
    /// part still goes. Red: nothing is sent.
    func testASetupThatFailsSendsNoRecordAndIsOwed() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: true)
        calls.failingSubscriptions = ["malinois-tamper-meta-v2-sub"]
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.recordsSaved, [], "no record")
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.watchOnlyLine + " " + TestAlert.setupFailedLine)
        XCTAssertTrue(rig.engine.alertSetupOwed, "owed, as an arm's failed setup is")
        XCTAssertEqual(calls.watchSent.count, 1)
    }

    /// The test's own subscription failing says T11, while the tamper and disarm alerts are set up and nothing is owed.
    /// Red: nothing is sent.
    func testTheTestsOwnSubscriptionFailingSaysSo() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        rig.engine.alertSetupOwed = true
        calls.failingSubscriptions = ["malinois-test-v2-sub"]
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.recordsSaved, [])
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.notSentLine + " " + TestAlert.ownAlertFailedLine)
        XCTAssertFalse(rig.engine.alertSetupOwed, "the tamper and disarm alerts are set up")
    }

    /// No answer, a refusal, and an account change during the test each say so. Red: nothing is sent.
    func testNoAnswerARefusalAndAnAccountChangeEachSaySo() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.networkFailure)
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.noAnswerLine)   // no claim of iCloud's part (GPT-6-m4.3)
        allowAnotherTest(rig)
        calls.recordError = CKError(.permissionFailure)
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.notSentLine + " " + TestAlert.refusedLine)
        XCTAssertFalse(rig.engine.cloudPushRefused, "a test's refusal is not an evidence upload's")
        allowAnotherTest(rig)
        calls.recordError = nil
        cloud.testRecordSaveForTesting = { _ in
            NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
        }
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.notSentLine + " " + TestAlert.accountChangedLine)
    }

    /// With backup off only the watch's part goes, as real alerts do, and the line says why (N5). Red: nothing is sent.
    func testWithBackupOffOnlyTheWatchsPartGoes() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: true) { $0.cloudBackup = false }
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.order, ["watch"], "no subscription saved and no record")
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.watchOnlyLine + " " + ArmCheck.backupOffNoAlertsLine)
    }

    /// Each test removes this phone's last test record, and never a record whose name is not a test's (a name read back
    /// from the phone's own settings, which a backup can hand in), whether it stands there as the last one's or among those still to
    /// remove (BACKLOG 290, the audit's 199). Red: nothing is sent.
    func testEachTestReplacesThisPhonesLastTestRecordAndNothingElse() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        await rig.engine.sendTestAlert()
        let first = try XCTUnwrap(calls.recordsSaved.first)
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.recordsSaved.count, 2)
        XCTAssertEqual(calls.recordsDeleted, [first], "the first test's record goes with the second test")
        allowAnotherTest(rig)
        let evidence = "meta-v2-" + UUID().uuidString
        UserDefaults.standard.set(evidence, forKey: CloudExfiltrator.lastTestRecordKey)
        UserDefaults.standard.set([evidence], forKey: CloudExfiltrator.testRecordsToRemoveKey)
        await rig.engine.sendTestAlert()
        XCTAssertFalse(calls.recordsDeleted.contains(evidence), "never a record that is not a test's")
    }

    /// Another test waits a minute after the last began, and the button says so; a second tap sends nothing. Red: nothing
    /// is sent.
    func testAnotherTestWaitsAMinute() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.recordsSaved.count, 1)
        XCTAssertEqual(rig.engine.testAlertAvailability, .greyed(TestAlert.againLine))
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.recordsSaved.count, 1, "nothing more within the minute")
    }

    /// While a test is under way the button reads T12. Red: the button is hidden and nothing is sent.
    func testWhileATestIsUnderWayTheButtonSaysSo() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        let gate = Gate()
        cloud.testRecordSaveForTesting = { _ in await gate.wait() }
        let test = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the record's save is under way")
        XCTAssertEqual(rig.engine.testAlertAvailability, .greyed(TestAlert.sendingLine))
        gate.open()
        await test.value
        XCTAssertNotNil(rig.engine.testAlertLine)
    }

    // MARK: - The iPhone's alert extension, and a tapped test

    /// The extension shows a test Time Sensitive, as a tamper alert, and never counts it in the burst, nor shows it in the
    /// burst's words. Red: as sent, at the ordinary level.
    func testTheIPhonesExtensionShowsATestTimeSensitiveAndOutsideTheBurst() {
        let test = pushContent(subscriptionID: "malinois-test-v2-sub", recordName: "test-v2-" + UUID().uuidString,
                               body: TestAlert.alertBody)
        XCTAssertFalse(NotificationService.isTamperAlert(test.userInfo), "not counted in the burst")
        let now = Date()
        let burst = [now.addingTimeInterval(-30), now.addingTimeInterval(-20), now.addingTimeInterval(-10)]
        let shown = NotificationService.leveled(test, earlierTamperArrivals: burst, burstLast: now.addingTimeInterval(-5),
                                                now: now)
        XCTAssertEqual(shown.interruptionLevel, .timeSensitive)
        XCTAssertEqual(shown.body, TestAlert.alertBody, "never the burst's words")
        XCTAssertNotNil(shown.sound)
    }

    /// Guard: a tamper alert keeps its burst rule, and the disarm alert its level.
    func testATamperAlertKeepsItsBurstRule() {
        let tamper = pushContent(subscriptionID: "malinois-tamper-meta-v2-sub", recordName: "meta-v2-" + UUID().uuidString,
                                 body: "Tamper detected on your device.")
        XCTAssertTrue(NotificationService.isTamperAlert(tamper.userInfo))
        let now = Date()
        let burst = [now.addingTimeInterval(-30), now.addingTimeInterval(-20), now.addingTimeInterval(-10)]
        XCTAssertEqual(NotificationService.leveled(tamper, earlierTamperArrivals: burst, now: now).interruptionLevel, .passive)
        XCTAssertEqual(NotificationService.leveled(tamper, now: now).interruptionLevel, .timeSensitive)
        let disarm = pushContent(subscriptionID: "malinois-disarm-v2-sub", recordName: "disarm-v2-" + UUID().uuidString,
                                 body: "Malinois was disarmed, or arming was cancelled, on one of your devices.")
        XCTAssertNotEqual(NotificationService.leveled(disarm, now: now).interruptionLevel, .timeSensitive)
    }

    /// A tapped test opens Home: there is nothing of it in the Event Log. A tamper or disarm alert still opens the log.
    /// Red: every iCloud alert opens the log.
    func testATappedTestOpensHomeNotTheEventLog() {
        let test = pushContent(subscriptionID: "malinois-test-v2-sub", recordName: "test-v2-" + UUID().uuidString,
                               body: TestAlert.alertBody)
        XCTAssertFalse(AppDelegate.isTamperAlert(userInfo: test.userInfo))
        let tamper = pushContent(subscriptionID: "malinois-tamper-meta-v2-sub", recordName: "meta-v2-" + UUID().uuidString,
                                 body: "Tamper detected on your device.")
        XCTAssertTrue(AppDelegate.isTamperAlert(userInfo: tamper.userInfo))
    }

    // MARK: - The watch

    /// The relay's test: T3 with no time, Time Sensitive, its own identifier, and never summed up, however late. Red: a
    /// stand-in kind.
    func testTheWatchsMessageForATest() throws {
        let id = UUID()
        let at = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let message = WatchAlertMessage(kind: .test, eventID: id, at: at)
        XCTAssertEqual(message.body, TestAlert.alertBody)
        XCTAssertEqual(message.body(deliveredAt: at.addingTimeInterval(30)), TestAlert.alertBody, "no time added")
        XCTAssertTrue(message.isTimeSensitive)
        XCTAssertEqual(message.notificationIdentifier, "malinois-relay-test-" + id.uuidString)
        XCTAssertEqual(WatchAlertMessage(userInfo: message.userInfo), message)
        XCTAssertFalse(message.isSummarized(handledAt: at.addingTimeInterval(7200)), "never summed up")
        XCTAssertTrue(message.isDropped(handledAt: at.addingTimeInterval(601)), "dropped once stale")
        XCTAssertFalse(message.isDropped(handledAt: at.addingTimeInterval(30)))
        XCTAssertFalse(WatchAlertMessage(kind: .tamper, eventID: id, at: at).isDropped(handledAt: at.addingTimeInterval(7200)),
                       "a real alert is never dropped for being late")
    }

    /// The watch pairs a test's two copies by its record's name, shows iCloud's Time Sensitive on its own and quietly
    /// beside the relay's, and never counts it in the burst. Red: iCloud's test is not recognized.
    func testTheWatchPairsATestsTwoCopies() {
        let id = UUID()
        let iCloud = pushContent(subscriptionID: "malinois-test-v2-sub", recordName: "test-v2-" + id.uuidString,
                                 body: TestAlert.alertBody)
        XCTAssertEqual(WatchAlertPairing.iCloudKind(userInfo: iCloud.userInfo), .test)
        XCTAssertEqual(WatchAlertPairing.iCloudAlert(userInfo: iCloud.userInfo),
                       WatchAlertPairing.Pair(kind: .test, eventID: id))
        XCTAssertFalse(WatchAlertPairing.isICloudTamperAlert(userInfo: iCloud.userInfo))
        let alone = WatchAlertPairing.iCloudContent(iCloud, deliveredIdentifiers: [])
        XCTAssertEqual(alone.interruptionLevel, .timeSensitive)
        let relayed = WatchAlertMessage(kind: .test, eventID: id, at: Date()).notificationIdentifier
        let beside = WatchAlertPairing.iCloudContent(iCloud, deliveredIdentifiers: [relayed])
        XCTAssertEqual(beside.interruptionLevel, .passive, "quiet beside the relay's copy")
    }

    /// The watch never holds a test as owed, never sums one up, drops one that is stale, and shows a fresh one once, Time
    /// Sensitive, in T3. Red: a test is held, and a late one joins the summary.
    func testTheWatchNeverHoldsSavesOrSumsUpATest() async throws {
        let suite = "MalinoisItem248M-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let late = WatchAlertMessage(kind: .test, eventID: UUID(), at: now.addingTimeInterval(-7200))
        WatchRelayOwed.note(late, defaults: defaults)
        XCTAssertEqual(WatchRelayOwed.all(defaults: defaults), [], "a test is never held as owed")
        var posted: [UNNotificationRequest] = []
        let inbox = WatchRelayInbox(defaults: defaults, now: { now }, post: { posted.append($0) })
        let shownLate = await inbox.receive(late)
        XCTAssertFalse(shownLate, "a stale test is dropped")
        XCTAssertEqual(posted, [], "and not summed up")
        let memory = WatchRelayMemory.read(defaults.data(forKey: WatchRelayInbox.memoryKey))
        XCTAssertNil(memory?.summary, "no summary holds a test")
        let fresh = WatchAlertMessage(kind: .test, eventID: UUID(), at: now.addingTimeInterval(-5))
        let shown = await inbox.receive(fresh)
        let again = await inbox.receive(fresh)
        XCTAssertTrue(shown)
        XCTAssertFalse(again, "shown once")
        let request = try XCTUnwrap(posted.first)
        XCTAssertEqual(request.content.body, TestAlert.alertBody)
        XCTAssertEqual(request.content.interruptionLevel, .timeSensitive)
        XCTAssertEqual(posted.count, 1)
    }

    // MARK: - The screens

    /// Settings shows the button and its caption under Cross-device alerts, on Pro; not on the free tier. Red: no button.
    func testSettingsHasTheButtonUnderCrossDeviceAlerts() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: true)
        let screen = try layOut(settings(rig, cloud))
        defer { screen.close() }
        try await openSettingsPage(.iCloud, in: screen.recorder)
        let laidOut = await waitUntil(timeout: 5) {
            screen.recorder.actions[TestAlert.buttonTitle] != nil && screen.recorder.shown.contains(TestAlert.captionText)
        }
        XCTAssertTrue(laidOut, "the button and its caption: \(screen.recorder.shown)")
        let free = try settingsShownOnScreen(.iCloud, status: .free) { $0.notifyOtherDevices = true }
        XCTAssertFalse(free.contains(TestAlert.captionText), "not on the free tier")
    }

    /// The first arming screen has the button at the foot of its list; the countdown does not. Red: no button.
    func testTheFirstArmingScreenHasTheButtonAtTheFootOfItsList() async throws {
        let (rig, _, _) = try await makeTestRig(watch: true)
        let screen = try layOut(arming(rig))
        defer { screen.close() }
        rig.engine.beginArming()
        let laidOut = await waitUntil(timeout: 5) {
            screen.recorder.actions[TestAlert.buttonTitle] != nil && screen.recorder.frames[ArmCheck.heading] != nil
                && screen.recorder.frames["Start countdown"] != nil
        }
        XCTAssertTrue(laidOut, "the button on the first arming screen: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(TestAlert.captionText), "the caption is Settings' own")
        rig.engine.cancelArming()
    }

    /// Pressing the button sends the test and shows its line under the button. Red: no button.
    func testPressingTheButtonSendsTheTestAndShowsItsLine() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let screen = try layOut(settings(rig, cloud))
        defer { screen.close() }
        try await openSettingsPage(.iCloud, in: screen.recorder)
        let offered = await waitUntil(timeout: 5) { screen.recorder.actions[TestAlert.buttonTitle] != nil }
        XCTAssertTrue(offered, "the button: \(screen.recorder.shown)")
        screen.recorder.actions[TestAlert.buttonTitle]?()
        let sent = await waitUntil(timeout: 5) {
            screen.recorder.shown.contains { $0.hasPrefix("Sent at ") }
        }
        XCTAssertTrue(sent, "the line under the button: \(screen.recorder.shown)")
        XCTAssertEqual(calls.recordsSaved.count, 1)
    }

    // MARK: - Rigs and waits

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let entitlements: ProEntitlements
        let enrollment: CloudEnrollment
    }

    /// What the test's iCloud and watch stand-ins were asked, in order: "sub:" and an ID for a subscription saved,
    /// "record:" and a name for a record saved, "watch" for the watch's part.
    private final class Calls {
        var existing: [CKSubscription] = []
        var failingSubscriptions: Set<String> = []
        var subscriptionsSaved: [String] = []
        var recordError: Error?
        var recordsSaved: [String] = []
        var recordsDeleted: [String] = []
        var watchSent: [WatchAlertMessage] = []
        var order: [String] = []
    }

    /// An installation verified for "account-a", Pro, alerts and backup on, online, with iCloud's and the watch's answers
    /// stood in: the account and its subscriptions (none, unless the test says), each save as the test says.
    /// The alerts switch turned off during the alert setup's last save: the test saves no subscription of its own, and no
    /// record; the switch is asked after the setup's last wait, before the test's own subscription (codex-21). Item 248's
    /// test gap 248m-43, written with BACKLOG 265's group 4.
    func testASwitchTurnedOffDuringTheSetupSavesNoSubscriptionOfTheTestsOwn() async throws {
        var asked: [String] = []
        var records: [String] = []
        var alerts = true
        let cloud = try await verifiedCloud()
        cloud.existingSubscriptionsForTesting = { [] }
        cloud.testRecordSaveForTesting = { record in records.append(record.recordID.recordName) }
        let disarm = CloudExfiltrator.makeDisarmSubscription().subscriptionID
        cloud.subscriptionSaveForTesting = { subscription in
            asked.append(subscription.subscriptionID)
            if subscription.subscriptionID == disarm { alerts = false }   // the switch, during the setup's last save
            return true
        }
        let alertsOff = await cloud.sendTestAlert(id: UUID(), alertsWanted: { alerts })
        XCTAssertEqual(alertsOff.outcome, .notTried(ArmCheck.alertsOffLine))
        XCTAssertEqual(asked, [CloudExfiltrator.makeTamperSubscription().subscriptionID, disarm],
                       "the setup's two subscriptions, not the test's own")
        XCTAssertEqual(records, [], "no record")
    }

    private func makeTestRig(watch: Bool, configure: (AppSettings) -> Void = { _ in }) async throws
        -> (Rig, CloudExfiltrator, Calls) {
        let enrollment = try await verifiedEnrollment()
        let calls = Calls()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { calls.existing }
        cloud.subscriptionSaveForTesting = { subscription in
            calls.order.append("sub:" + subscription.subscriptionID)
            guard !calls.failingSubscriptions.contains(subscription.subscriptionID) else { return false }
            calls.subscriptionsSaved.append(subscription.subscriptionID)
            return true
        }
        cloud.readSubmitForTesting = { _ in }
        cloud.readDeadlineForTesting = 0.2
        cloud.testRecordSaveForTesting = { record in
            calls.order.append("record:" + record.recordID.recordName)
            if let error = calls.recordError { throw error }
            calls.recordsSaved.append(record.recordID.recordName)
        }
        cloud.testRecordDeleteForTesting = { name in
            calls.recordsDeleted.append(name)
            return true
        }
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        settings.responseMode = .siren
        settings.enabledSensors = [.touch, .motion]
        settings.notifyOtherDevices = true
        settings.cloudBackup = true
        configure(settings)
        let store = EventStore()
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        engine.testAlertWatchReadyForTesting = watch
        engine.testAlertWatchSendForTesting = { message in
            calls.order.append("watch")
            calls.watchSent.append(message)
        }
        let rig = Rig(engine: engine, store: store, settings: settings, entitlements: entitlements, enrollment: enrollment)
        return (rig, cloud, calls)
    }

    private func verifiedEnrollment() async throws -> CloudEnrollment {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        return enrollment
    }

    private func verifiedCloud() async throws -> CloudExfiltrator {
        let cloud = CloudExfiltrator(enrollment: try await verifiedEnrollment())
        cloud.accountIdentityForTesting = { "account-a" }
        return cloud
    }

    /// The minute between tests, taken back as a new launch an hour later would have it.
    private func allowAnotherTest(_ rig: Rig) {
        rig.engine.testAlertLastStart = nil
        UserDefaults.standard.set(Date().addingTimeInterval(-3600), forKey: TestAlert.lastStartKey)
    }

    /// A query subscription's alert as CloudKit sends it: the alert, the subscription that sent it, and the record that
    /// fired it (item 140's tests' form).
    private func pushContent(subscriptionID: String, recordName: String, body: String) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Malinois"
        content.body = body
        content.sound = .default
        content.userInfo = ["aps": ["alert": ["title": "Malinois", "body": body], "content-available": 1,
                                    "mutable-content": 1, "sound": "default"],
                            "ck": ["ce": 2, "cid": "iCloud.com.johncompton.Malinois", "nid": UUID().uuidString,
                                   "qry": ["dbs": 2, "fo": 1, "rid": recordName, "sid": subscriptionID,
                                           "zid": "_defaultZone", "zoid": "_defaultOwner"]]]
        return content
    }

    /// Holds the test record's save until the test opens it.
    private final class Gate: @unchecked Sendable {
        private var continuation: CheckedContinuation<Void, Never>?
        private(set) var waiting = false
        private var opened = false

        @MainActor func wait() async {
            guard !opened else { return }
            waiting = true
            await withCheckedContinuation { self.continuation = $0 }
        }

        @MainActor func open() {
            opened = true
            continuation?.resume()
            continuation = nil
        }
    }

    private func settings(_ rig: Rig, _ cloud: CloudExfiltrator) -> some View {
        SettingsView()
            .environmentObject(rig.settings).environmentObject(cloud)
            .environmentObject(rig.entitlements).environmentObject(rig.engine)
            .environmentObject(rig.store).environmentObject(CameraController())
    }

    private func arming(_ rig: Rig) -> some View {
        ArmingView()
            .environmentObject(rig.engine)
            .environmentObject(rig.entitlements)
            .environmentObject(rig.settings)
    }

    /// A screen laid out in a window that stays up until `close()`, with what it reports (item 122's pattern).
    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 12_000)   // tall enough for every row of Settings
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
