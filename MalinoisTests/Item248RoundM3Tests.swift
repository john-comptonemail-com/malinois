//
//  Item248RoundM3Tests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round m3 (the owner, 2026-11-20: "a, wording approved"): the look at round m2 by gpt6.2-astra
//  (GPT-6) and Gemini 4 Neon, answered by the owner's rule. The test's send ends before the earlier records' removal,
//  which needs backup on and its own test's lease and stops at the first that fails (GPT-6-m2.1, m2.9,
//  gemini-4-neon-m2.1, m2.8); an alert setup that gave no answer never silences an older one's failure, and the arm's
//  answer comes before its warm-up (m2.3, m2.7); the deferred stop record is written after the settings are read and
//  offered to a sweep (m2.4, gemini m2.3); a countdown ends a test for good (m2.8); a server's wait is a refusal
//  (m2.11); an arm record that goes through clears a full iCloud (m2.5); the kept refusal is forgotten at another
//  refusal or account (m2.6, gemini m2.5); Home's invitation follows the switch and the notifications are read again
//  after an answer (m2.13, gemini m2.4); TestIsolation clears the test alert's keys (m2.14); the arming screens follow
//  the volume each second (m2.15, a guard); "Arm anyway" once the first-arm screen has gone (gemini m2.7); the network
//  line beside alerts off and a full iCloud (m2.10, the owner's line); an account-status error does not grey the test
//  (m2.12). Written before the change, red at that commit; the tests named as guards pass on both sides, among them
//  the order in which an unlock reads the settings before the store's deferred work (gemini m2.3's part on the
//  settings, which the red run showed this order answers) and the deferred stop record's sweep, whose red this rig
//  cannot show.
//

import XCTest
import CloudKit
import SwiftUI
@testable import Malinois

@MainActor
final class Item248RoundM3Tests: XCTestCase {

    nonisolated private static let settingsKey = "com.malinois.settings"
    /// Round l's flags of the one-time screen, round j2's stored settings and canary, and the folder a test made
    /// read-only, each put back by `tearDown`. Unsafe by the promise that XCTest calls `setUp`, the test and `tearDown`
    /// one after another on the main thread, and nothing else touches them.
    nonisolated(unsafe) private var briefingFlags: [Bool] = []
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated(unsafe) private var lockedFolder: (url: URL, permissions: Any)?

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248M3")
        briefingFlags = [OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedGuidedAccessBriefing,
                         OnboardingState.acknowledgedVoiceControlBriefing, OnboardingState.acknowledgedSideButtonBriefing,
                         OnboardingState.acknowledgedNoDeleteBriefing]
        OnboardingState.acknowledgedDisarmBriefing = true
        OnboardingState.acknowledgedGuidedAccessBriefing = true
        OnboardingState.acknowledgedVoiceControlBriefing = true
        OnboardingState.acknowledgedSideButtonBriefing = true
        OnboardingState.acknowledgedNoDeleteBriefing = true
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem248M3Canary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canaryFolder.appendingPathComponent("canary")
        clearTheTestsKeys()
    }

    override func tearDown() {
        restoreFolderPermissions()
        clearTheTestsKeys()
        TestIsolation.tearDown()
        if briefingFlags.count == 5 {
            OnboardingState.acknowledgedDisarmBriefing = briefingFlags[0]
            OnboardingState.acknowledgedGuidedAccessBriefing = briefingFlags[1]
            OnboardingState.acknowledgedVoiceControlBriefing = briefingFlags[2]
            OnboardingState.acknowledgedSideButtonBriefing = briefingFlags[3]
            OnboardingState.acknowledgedNoDeleteBriefing = briefingFlags[4]
        }
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) } else { defaults.removeObject(forKey: Self.settingsKey) }
        AppSettings.canaryURLOverrideForTesting = nil
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: canaryFolder.path)
        try? FileManager.default.removeItem(at: canaryFolder)
        super.tearDown()
    }

    nonisolated private func clearTheTestsKeys() {
        let defaults = UserDefaults.standard
        for key in Self.testAlertKeys { defaults.removeObject(forKey: key) }
    }

    nonisolated private static let testAlertKeys = [TestAlert.lastStartKey, CloudExfiltrator.lastTestRecordKey,
                                                    CloudExfiltrator.testRecordsToRemoveKey, MonitoringEngine.retiredFullICloudRefusalKey]

    // MARK: - The words (the owner's, 2026-11-20)

    /// Guard: the line for no network with Cross-device alerts off is the owner's, as approved.
    func testTheNewNetworkLineIsTheOwners() {
        XCTAssertEqual(ArmCheck.noNetworkUploadsOnlyLine, "No network right now: uploads wait until there is one.")
    }

    // MARK: - The earlier records' removal (GPT-6-m2.1, m2.9; gemini-4-neon-m2.1, m2.8)

    /// The send ends before this iPhone's earlier records are removed: while a removal is under way the button no longer
    /// says it is sending. Red: "Sent" and "Sending the test…" both, until the removals ended.
    func testTheSendEndsBeforeTheEarlierRecordsAreRemoved() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        await rig.engine.sendTestAlert()   // its record is this iPhone's last
        allowAnotherTest(rig)
        let gate = Gate()
        cloud.testRecordDeleteForTesting = { name in
            calls.recordsDeleted.append(name)
            await gate.wait()
            return true
        }
        let sending = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the earlier record's removal is under way")
        XCTAssertFalse(rig.engine.testAlertSending, "the send has ended")
        XCTAssertTrue(rig.engine.testAlertLine?.hasPrefix("Sent at ") ?? false, "and its line says so")
        gate.open()
        await sending.value
    }

    /// A test refused for a full iCloud still removes the records owed, with its own lease. Red: only a new record's save
    /// opened the removals.
    func testARefusedTestStillRemovesTheRecordsOwed() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        await rig.engine.sendTestAlert()
        let first = try XCTUnwrap(calls.recordsSaved.first)
        calls.failingDeletes = [first]
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()   // its removal of the first fails
        XCTAssertEqual(calls.recordsDeleted, [first])
        calls.failingDeletes = []
        calls.recordError = CKError(.quotaExceeded)
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()   // refused for a full iCloud
        XCTAssertEqual(calls.recordsDeleted, [first, first], "the record owed is removed all the same")
    }

    /// A test that a countdown stopped removes this iPhone's earlier record itself (since 1.15) and leaves no removal
    /// behind for a later test: with backup off, a test of the watch alone removes nothing more from iCloud. Red: the
    /// stopped test's lease was used by the later one.
    func testATestThatACountdownStoppedLeavesNoRemovalForALaterTest() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: true)
        await rig.engine.sendTestAlert()   // the first record is this iPhone's last
        allowAnotherTest(rig)
        cloud.testRecordSaveForTesting = { record in
            calls.recordsSaved.append(record.recordID.recordName)
            rig.engine.beginArming()
            rig.engine.startCountdownTapped()   // a countdown begins while iCloud saves the record
        }
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown")
        // Since 1.15 the stopped test removes this iPhone's earlier record itself, as the ordinary end does (ADR 0113).
        let removedByTheStoppedTest = calls.recordsDeleted
        XCTAssertEqual(removedByTheStoppedTest, Array(calls.recordsSaved.prefix(1)), "the first record, by the stopped test")
        rig.engine.cancelArming()
        rig.settings.cloudBackup = false
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()   // the watch's part alone
        XCTAssertEqual(calls.recordsDeleted, removedByTheStoppedTest, "nothing more is removed from iCloud with backup off")
    }

    /// The removals stop at the first that fails, so one test's removals take one deadline at most; the rest wait for the
    /// next test. Red: every name was tried after a failure.
    func testTheRemovalsStopAtTheFirstThatFails() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        await rig.engine.sendTestAlert()
        let first = try XCTUnwrap(calls.recordsSaved.first)
        calls.failingDeletes = [first]
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()   // the first's removal fails
        let second = try XCTUnwrap(calls.recordsSaved.last)
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()   // owed: the first, then the second; the first fails again
        XCTAssertEqual(calls.recordsDeleted, [first, first], "the second waits")
        XCTAssertFalse(calls.recordsDeleted.contains(second))
    }

    // MARK: - The alert setup's answers (GPT-6-m2.3, m2.7; gemini-4-neon-m2.2)

    /// A test whose lookup times out never reaches the setup and gives no answer, so the arm's setup, begun before it and
    /// failing, is still noted, and the five-minute check retries it. Red: the test's generation silenced it.
    func testASetupThatGaveNoAnswerDoesNotSilenceAnOlderOnesFailure() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let gate = Gate()
        let saves = Counter()
        cloud.subscriptionSaveForTesting = { subscription in
            saves.count += 1
            if saves.count == 1 {   // the arm's first save, held, then failing
                await gate.wait()
                return false
            }
            calls.subscriptionsSaved.append(subscription.subscriptionID)
            return true
        }
        rig.engine.beginArming()
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the arm's setup waits at its first save")
        cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.noAnswerLine, "no setup, no answer")
        cloud.accountIdentityForTesting = { "account-a" }
        gate.open()
        let owed = await waitUntil(timeout: 5) { rig.engine.alertSetupOwed }
        XCTAssertTrue(owed, "the arm's failure is noted: no newer setup answered")
        rig.engine.cancelArming()
    }

    /// The arm's setup gives its answer before its warm-up query: a failed setup shows at once, not after the query's
    /// deadline. Red: the answer waited for the query.
    func testTheArmsSetupAnswersBeforeItsWarmUp() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        cloud.subscriptionSaveForTesting = { _ in false }
        cloud.readDeadlineForTesting = 5   // the warm-up query, never answered, waits this long
        rig.engine.beginArming()
        let owed = await waitUntil(timeout: 2) { rig.engine.alertSetupOwed }
        XCTAssertTrue(owed, "the failed setup is noted before the warm-up's query ends")
        rig.engine.cancelArming()
    }

    // MARK: - The deferred stop record (GPT-6-m2.4; gemini-4-neon-m2.3)

    /// Guard: a stop record written once the event log has been read is offered to a sweep, as one written at once is,
    /// though its alert's push went through. Its red is the reviewers' probe (gemini-4-neon-m2.3), not this rig: here the
    /// owed re-arm writes a record while the log waits, whose sweep takes the stop record too; on a phone with nothing
    /// else waiting, both sweeps had looked before it was written.
    func testTheDeferredStopRecordIsOfferedToASweep() async throws {
        let enrollment = try await verifiedEnrollment()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.saveAttemptForTesting = { _ in }   // the alert's push goes through
        let settings = AppSettings()
        settings.cloudBackup = true
        settings.gracePeriodSeconds = 60   // the owed re-arm's countdown outlasts the test
        let launch = try launchAfterAKill(settings: settings, cloud: cloud, entitlements: ProEntitlements(resolvedAs: .trial))
        let offered = Offered()
        launch.engine.sweepUploadForTesting = { event in
            offered.ids.append(event.id)
            return (.synced, nil)
        }
        defer { launch.engine.sweepUploadForTesting = nil }
        try await unlock(launch)
        let record = try XCTUnwrap(launch.store.events.first { $0.interrupted == true }, "the stop record")
        let swept = await waitUntil(timeout: 5) { offered.ids.contains(record.id) }
        XCTAssertTrue(swept, "offered to a sweep")
        if launch.engine.state == .arming { launch.engine.cancelArming() }
    }

    /// Guard: the deferred stop record is written after the settings are read, so with backup on it is bound to the
    /// verified account: the settings' own unlock wait reads them in the unlock's notice, before the store's deferred work
    /// runs on a later turn (gemini-4-neon-m2.3's part on the settings, which this order answers).
    func testTheDeferredStopRecordIsWrittenAfterTheSettingsAreRead() async throws {
        let enrollment = try await verifiedEnrollment()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        let stored = AppSettings()
        stored.cloudBackup = true
        stored.save()
        let canary = canaryFolder.appendingPathComponent("canary")
        try Data("1".utf8).write(to: canary)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: canary.path)   // sealed
        let settings = AppSettings.load()
        XCTAssertTrue(settings.awaitingUnlock, "the settings wait for the unlock")
        settings.useProtectedDataAnswerForTesting { false }
        let launch = try launchAfterAKill(settings: settings, cloud: cloud, entitlements: ProEntitlements.unresolvedForTesting())
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
        try await unlock(launch)
        let record = try XCTUnwrap(launch.store.events.first { $0.interrupted == true }, "the stop record")
        XCTAssertFalse(settings.awaitingUnlock, "the settings were read first")
        XCTAssertTrue(enrollment.isBound(record, to: "account-a"), "bound by the backup rule, as backup is on")
    }

    // MARK: - A countdown ends a test (GPT-6-m2.8)

    /// A countdown ends a test under way for good: cancelled back to Home, the test still sends nothing. Red: the test
    /// asked which screen was showing then, and went on.
    func testACountdownEndsATestForGoodEvenIfCancelled() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: true)
        let gate = Gate()
        cloud.subscriptionSaveForTesting = { subscription in
            if subscription.subscriptionID == CloudExfiltrator.testSubscriptionID { await gate.wait() }
            calls.subscriptionsSaved.append(subscription.subscriptionID)
            return true
        }
        rig.engine.beginArming()
        let sending = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the test waits on its subscription")
        rig.engine.startCountdownTapped()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown")
        rig.engine.cancelArming()
        gate.open()
        await sending.value
        XCTAssertEqual(calls.recordsSaved, [], "no record")
        XCTAssertEqual(calls.watchSent, [], "no watch part")
    }

    // MARK: - A server's wait (GPT-6-m2.11)

    /// A lookup the server answered with a wait is iCloud refusing for now (T9), not iCloud not answering (T7b). Red: T7b.
    func testAServersWaitIsARefusalNotNoAnswer() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        cloud.accountIdentityForTesting = { throw CKError(.requestRateLimited) }
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.notSentLine + " " + TestAlert.refusedLine)
    }

    // MARK: - The full-iCloud refusal (GPT-6-m2.5, m2.6; gemini-4-neon-m2.5)

    /// An arm record that goes through clears a full iCloud's refusal and the test's kept one. Red: only a test or an
    /// evidence upload cleared them.
    func testAnArmRecordThatGoesThroughClearsAFullICloud() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "full")
        cloud.saveAttemptForTesting = { _ in }   // iCloud has room again
        var armed = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: "armed")
        armed.armedSession = UUID().uuidString
        rig.enrollment.registerLocalEvent(armed)
        rig.store.add(armed)
        await rig.engine.exfiltrate(armed)
        XCTAssertFalse(rig.engine.cloudPushRefusedForQuota, "an arm record went through")
        XCTAssertNil(UserDefaults.standard.object(forKey: MonitoringEngine.retiredFullICloudRefusalKey),
                     "and none saved (since 1.15, BACKLOG 265's group 3, part 3(c))")
    }

    /// An evidence upload refused for another reason forgets the test's kept full-iCloud refusal, so the next launch does
    /// not name a full iCloud again. Red: the launch brought it back.
    func testARefusalForAnotherReasonForgetsTheKeptOne() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        cloud.saveAttemptForTesting = { _ in throw CKError(.permissionFailure) }
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        rig.enrollment.registerLocalEvent(event)
        rig.store.add(event)
        await rig.engine.exfiltrate(event)
        XCTAssertTrue(rig.engine.cloudPushRefused, "refused, not for a full iCloud")
        XCTAssertFalse(relaunch().cloudPushRefusedForQuota, "the next launch names no full iCloud")
    }

    /// Another iCloud account named by iCloud forgets the test's full-iCloud refusal. Red: it stayed. Since 1.15 none is
    /// saved, and the line in memory is what goes (BACKLOG 265's group 3, part 3(c)).
    func testAnAccountChangeForgetsTheKeptRefusal() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "named")
        cloud.accountIdentityForTesting = { "account-b" }
        _ = await cloud.userRecordName()
        XCTAssertFalse(rig.engine.cloudPushRefusedForQuota, "another account: forgotten")
    }

    // MARK: - Home's notifications (GPT-6-m2.13; gemini-4-neon-m2.4)

    /// Home's invitation to allow notifications follows the alerts switch as it is now. Red: it kept the switch as at the
    /// last refresh.
    func testHomesInvitationFollowsTheSwitch() async throws {
        let wasHidden = OnboardingState.notificationAskHidden
        OnboardingState.notificationAskHidden = false   // the simulator's own Hide is not this test's (GPT-6-m3.15)
        defer { OnboardingState.notificationAskHidden = wasHidden }
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        await cloud.refreshAccountState()
        rig.engine.setNotificationFactsForTesting(MonitoringEngine.NotificationFacts(authUndetermined: true))
        XCTAssertTrue(rig.engine.notificationAskDue, "asked while alerts are on")
        rig.settings.notifyOtherDevices = false
        XCTAssertFalse(rig.engine.notificationAskDue, "alerts off: no invitation")
    }

    /// Settings reads the notifications again after the alerts switch's change lands and after the permission's answer,
    /// and Home when Settings closes, so a refusal just given shows on Home. Red: neither read them again.
    func testSettingsAndHomeReadTheNotificationsAgainAfterAnAnswer() throws {
        let settingsView = try source("Malinois/Views/SettingsView.swift")
        XCTAssertGreaterThanOrEqual(settingsView.components(separatedBy: "engine.refreshNotificationHealth()").count - 1, 2,
                                    "after the switch's change and after the permission's answer")
        let home = try source("Malinois/Views/HomeView.swift")
        let sheet = try XCTUnwrap(home.range(of: ".sheet(isPresented: $showSettings"), "Home's Settings sheet")
        let after = home[sheet.upperBound...].prefix(240)
        XCTAssertTrue(after.contains("refreshNotificationHealth()"), "read again when Settings closes")
    }

    // MARK: - TestIsolation (GPT-6-m2.14)

    /// TestIsolation clears every key the test alert keeps, so no test inherits another's. Red: they leaked.
    func testTestIsolationClearsEveryTestAlertKey() {
        for key in Self.testAlertKeys { UserDefaults.standard.set(true, forKey: key) }
        TestIsolation.clearRecoveryFlags()
        for key in Self.testAlertKeys { XCTAssertNil(UserDefaults.standard.object(forKey: key), key) }
    }

    // MARK: - The volume on the arming screens (GPT-6-m2.15)

    /// Guard: the arming screens read the volume themselves, each second: after the screen's own first read, turned up,
    /// the line goes; turned down, it comes back; and the countdown's list follows too.
    func testTheArmingScreensFollowTheVolumeEachSecond() async throws {
        let rig = makeArmRig { $0.responseMode = .siren }
        let volume = Volume(0.1)
        rig.engine.outputVolumeForTesting = {
            volume.reads += 1
            return volume.level
        }
        rig.engine.beginArming()
        let atTheTap = volume.reads
        let screen = try layOut(ArmingView().environmentObject(rig.engine).environmentObject(rig.entitlements)
            .environmentObject(rig.settings))
        defer { screen.close() }
        let firstRead = await waitUntil(timeout: 3) { volume.reads > atTheTap }
        XCTAssertTrue(firstRead, "the screen reads the volume itself")
        volume.level = 0.9
        let up = await waitUntil(timeout: 3) { !rig.engine.sirenVolumeLow }
        XCTAssertTrue(up, "turned up, the line goes")
        volume.level = 0.1
        let down = await waitUntil(timeout: 3) { rig.engine.sirenVolumeLow }
        XCTAssertTrue(down, "turned down, it comes back")
        rig.engine.startCountdownTapped()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown")
        volume.level = 0.9
        let countdown = await waitUntil(timeout: 3) { !rig.engine.sirenVolumeLow }
        XCTAssertTrue(countdown, "the countdown's list follows too")
        rig.engine.cancelArming()
    }

    // MARK: - "Arm anyway" after the first-arm screen (gemini-4-neon-m2.7)

    /// "Arm anyway" is asked once the first-arm screen has gone, not while it is still closing, when the system refuses
    /// the alert and Start countdown stayed stuck. Red: asked at "I understand".
    func testArmAnywayIsAskedOnceTheFirstArmScreenHasGone() async throws {
        OnboardingState.acknowledgedDisarmBriefing = false
        let rig = makeArmRig()
        rig.engine.beginArming()
        rig.engine.startCountdownTapped()
        XCTAssertNotNil(rig.engine.firstArmBriefing, "the first-arm screen is up")
        try await makeTheLogFail(rig.store)
        rig.engine.acknowledgeFirstArmBriefing()
        XCTAssertFalse(rig.engine.armAnywayAsked, "not while the screen is still closing")
        rig.engine.firstArmBriefingDismissed()
        XCTAssertTrue(rig.engine.armAnywayAsked, "asked once it has gone")
        XCTAssertEqual(rig.engine.state, .guidedAccessCheck, "no countdown before the answer")
        rig.engine.cancelArming()
    }

    // MARK: - The network line (GPT-6-m2.10)

    /// Offline with Cross-device alerts off, the network line speaks of uploads only, in the owner's words. Red: N10's
    /// alerts.
    func testOfflineWithAlertsOffSaysUploadsWaitOnly() {
        let lines = texts(input { $0.online = false; $0.alertsOn = false })
        XCTAssertTrue(lines.contains(ArmCheck.noNetworkUploadsOnlyLine), "\(lines)")
        XCTAssertFalse(lines.contains(ArmCheck.noNetworkUploadsLine))
    }

    /// Offline beside the full-iCloud line, no line says uploads wait for a network: a network alone will not send them.
    /// Red: N10 beside N7.
    func testOfflineBesideAFullICloudSaysNothingOfWaiting() {
        let lines = texts(input { $0.online = false; $0.uploadRefused = true; $0.refusedForQuota = true })
        XCTAssertTrue(lines.contains(ArmCheck.iCloudFullLine), "\(lines)")
        XCTAssertFalse(lines.contains(ArmCheck.noNetworkUploadsLine))
        XCTAssertFalse(lines.contains(ArmCheck.noNetworkUploadsOnlyLine))
    }

    // MARK: - An account-status error (GPT-6-m2.12)

    /// An account status that ended in an error does not grey the test: its own lookup decides. Red: greyed with N6.
    func testAnAccountStatusErrorDoesNotGreyTheTest() async throws {
        XCTAssertNil(TestAlert.iCloudReason(input { $0.accountUnavailable = true; $0.accountStatusError = true }))
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        cloud.accountStatusForTesting = .error("timed out")
        await cloud.refreshAccountState()
        XCTAssertTrue(rig.engine.armCheckInput.accountStatusError, "the engine says so")
        guard case .ready = rig.engine.testAlertAvailability else {
            return XCTFail("the button is ready: \(rig.engine.testAlertAvailability)")
        }
    }

    /// Guard: a confirmed absence of an account still greys the test with N6.
    func testAConfirmedAbsenceStillGreysTheTest() {
        XCTAssertEqual(TestAlert.iCloudReason(input { $0.accountUnavailable = true }), ArmCheck.iCloudUnavailableLine)
    }

    // MARK: - Rigs and waits

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let entitlements: ProEntitlements
        let enrollment: CloudEnrollment
    }

    private final class Calls {
        var subscriptionsSaved: [String] = []
        var recordError: Error?
        var recordsSaved: [String] = []
        var recordsDeleted: [String] = []
        var failingDeletes: Set<String> = []
        var watchSent: [WatchAlertMessage] = []
    }

    private final class Counter { var count = 0 }
    private final class Offered { var ids: [UUID] = [] }

    /// Round m2's rig: an installation verified for "account-a", Pro, alerts and backup on, online, with iCloud's and the
    /// watch's answers stood in.
    private func makeTestRig(watch: Bool) async throws -> (Rig, CloudExfiltrator, Calls) {
        let enrollment = try await verifiedEnrollment()
        let calls = Calls()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { [] }
        cloud.subscriptionSaveForTesting = { subscription in
            calls.subscriptionsSaved.append(subscription.subscriptionID)
            return true
        }
        cloud.readSubmitForTesting = { _ in }
        // The ARM tap's check of iCloud (BACKLOG 265's group 3, part 3), answered here as the rig answers the arm's other
        // iCloud calls: its real save would mark iCloud unavailable on the simulator, and the test alert with it.
        cloud.armCheckSaveForTesting = { _, _ in }
        cloud.armCheckDeleteForTesting = { _ in true }
        cloud.readDeadlineForTesting = 0.2
        cloud.testRecordSaveForTesting = { record in
            if let error = calls.recordError { throw error }
            calls.recordsSaved.append(record.recordID.recordName)
        }
        cloud.testRecordDeleteForTesting = { name in
            calls.recordsDeleted.append(name)
            return !calls.failingDeletes.contains(name)
        }
        let arm = makeArmRig(cloud: cloud) {
            $0.responseMode = .siren
            $0.notifyOtherDevices = true
            $0.cloudBackup = true
        }
        arm.engine.testAlertWatchReadyForTesting = watch
        arm.engine.testAlertWatchSendForTesting = { message in calls.watchSent.append(message) }
        let rig = Rig(engine: arm.engine, store: arm.store, settings: arm.settings, entitlements: arm.entitlements,
                      enrollment: enrollment)
        return (rig, cloud, calls)
    }

    /// Round l's rig: no camera or microphone tripwire, the volume and passcode stood in, a minute's countdown.
    private func makeArmRig(cloud: CloudExfiltrator = CloudExfiltrator(), configure: (AppSettings) -> Void = { _ in })
        -> (engine: MonitoringEngine, store: EventStore, settings: AppSettings, entitlements: ProEntitlements) {
        let settings = AppSettings()
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        settings.responseMode = .alert
        settings.jammingResponse = true
        settings.enabledSensors = [.touch, .motion]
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
        return (engine, store, settings, entitlements)
    }

    /// A launch after a kill of an armed session, while the event log's reading waits for the unlock and the engine's
    /// own answer is unlocked, as when the app is active an instant before the keys arrive (round m2's m.3 rig): the
    /// session's synced arm record in the sealed log, and its last check five minutes back.
    private func launchAfterAKill(settings: AppSettings, cloud: CloudExfiltrator, entitlements: ProEntitlements)
        throws -> Launch {
        let now = try XCTUnwrap(BootStamp.current())
        let session = UUID().uuidString
        var armed = Event(startDate: Date().addingTimeInterval(-900), endDate: Date().addingTimeInterval(-900),
                          triggeredSensors: [], stateChange: "armed")
        armed.armedSession = session
        armed.cloudSyncState = .synced
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let log = root.appendingPathComponent("events.json")
        try JSONEncoder().encode([armed]).write(to: log)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        let defaults = UserDefaults.standard
        defaults.set(0.5, forKey: MonitoringEngine.armedMarkerKey)
        defaults.set(session, forKey: MonitoringEngine.armedSessionKey)
        defaults.set(now.bootTime, forKey: MonitoringEngine.armedBootTimeKey)   // this boot: a kill
        defaults.set(now.takenAt - 7_200, forKey: MonitoringEngine.armedBootStampAtKey)
        defaults.set(Date().addingTimeInterval(-300).timeIntervalSince1970, forKey: "com.malinois.armedSession.lastRan")
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked })
        XCTAssertTrue(store.isWaitingForUnlock, "the event log's reading waits")
        // The production timing, so an owed re-arm stays in its countdown while the test looks.
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          protectedDataAvailable: { true }, thermalState: { .nominal }))
        return Launch(engine: engine, store: store, phone: phone, log: log)
    }

    private struct Launch {
        let engine: MonitoringEngine
        let store: EventStore
        let phone: LockState
        let log: URL
    }

    /// The keys arrive: the log readable, UIKit unlocked and the notice posted; returns once the reading has settled.
    private func unlock(_ launch: Launch) async throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: launch.log.path)
        launch.phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let read = await waitUntil(timeout: 5) { !launch.store.isWaitingForUnlock }
        XCTAssertTrue(read, "the log is read")
        _ = await waitUntil(timeout: 3) { launch.store.events.contains { $0.interrupted == true } }
        launch.store.drainIOForTesting()
    }

    private func verifiedEnrollment() async throws -> CloudEnrollment {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        return enrollment
    }

    /// The minute between tests, taken back as a new launch an hour later would have it.
    private func allowAnotherTest(_ rig: Rig) {
        rig.engine.testAlertLastStart = nil
        UserDefaults.standard.set(Date().addingTimeInterval(-3600), forKey: TestAlert.lastStartKey)
    }

    /// A new launch's engine, on the same phone's stored state.
    private func relaunch() -> MonitoringEngine {
        TestIsolation.track(MonitoringEngine(settings: AppSettings(), eventStore: EventStore(), cloud: CloudExfiltrator(),
                                             camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
                                             timing: EngineCharacterizationTests.fastTiming, thermalState: { .nominal }))
    }

    nonisolated private func restoreFolderPermissions() {
        guard let locked = lockedFolder else { return }
        try? FileManager.default.setAttributes([.posixPermissions: locked.permissions], ofItemAtPath: locked.url.path)
        lockedFolder = nil
    }

    /// The event log's writes fail, as on a full disk (round l's way).
    private func makeTheLogFail(_ store: EventStore) async throws {
        let first = Date()
        store.add(Event(startDate: first, endDate: first, triggeredSensors: [.touch], cloudSyncState: .pending))
        store.drainIOForTesting()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let permissions = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions])
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        lockedFolder = (root, permissions)
        let second = Date()
        store.add(Event(startDate: second, endDate: second, triggeredSensors: [.touch], cloudSyncState: .pending))
        store.drainIOForTesting()
        let failed = await waitUntil(timeout: 5) { store.persistDegraded }
        XCTAssertTrue(failed, "the log's write must actually fail")
    }

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private func texts(_ input: ArmCheck.Input) -> [String] { ArmCheck.lines(input).map(\.text) }

    private func input(_ change: (inout ArmCheck.Input) -> Void) -> ArmCheck.Input {
        var input = ArmCheck.Input()
        change(&input)
        return input
    }

    /// Holds a stand-in's answer until the test opens it.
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

    /// UIKit's answer on whether the phone is unlocked, as the test sets it.
    private final class LockState: @unchecked Sendable {
        var unlocked = false
    }

    /// The output volume, as the test sets it, and how many times it was read.
    private final class Volume {
        var level: Float
        var reads = 0
        init(_ level: Float) { self.level = level }
    }

    private struct Screen {
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V) throws -> Screen {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 2_400)
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.isHidden = false
        return Screen(host: host, window: window)
    }

    /// Async tests wait by suspending (round k's rule): a run-loop wait inside one lets no main-actor work run.
    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
