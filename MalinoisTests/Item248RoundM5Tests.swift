//
//  Item248RoundM5Tests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round m5 (the owner, 2026-11-21: "a, wording approved"): the look at round m4 by gpt6.2-astra
//  (GPT-6), answered by the owner's rule. An arm whose alert setup the owner's "off" made stand down owes it while the
//  switch still reads on, so the five-minute check sets the alerts up again after an off that failed (GPT-6-m4.1); an
//  evidence upload whose account lookup failed, or whose refusal began before a newer one, changes no full iCloud's
//  refusal (m4.2, m4.10); the test's line that names a full iCloud goes with the refusal (m4.4); signed out of iCloud,
//  neither the arm check nor Home names a full iCloud (m4.5); a test record whose save got no answer is listed for
//  removal, and the line then claims nothing of iCloud's part, in the owner's approved words (m4.3); the test's button
//  is greyed on every screen while the alerts switch's change runs (m4.12); an ended test's late save lists its own
//  record and leaves the last name to the newer test (m4.14); Home's invitation asks Guided Access before it reads the
//  enrollment's file (m4.15); Settings' notifications row, on the mounted screen, shows iOS's answer right after the
//  switch's prompt (m4.9). Written before the change, red at that commit; the tests named as guards pass on both sides,
//  and the mounted Settings row's test, which checks code already right, is shown catching its fault by round m5's
//  undo list.
//

import XCTest
import CloudKit
import Combine
import SwiftUI
import UserNotifications
@testable import Malinois

@MainActor
final class Item248RoundM5Tests: XCTestCase {

    nonisolated private static let settingsKey = "com.malinois.settings"
    /// Round l's flags of the one-time screen, round j2's stored settings and canary, and Home's Hide, each put back by
    /// `tearDown`. Unsafe by the promise that XCTest calls `setUp`, the test and `tearDown` one after another on the
    /// main thread, and nothing else touches them.
    nonisolated(unsafe) private var briefingFlags: [Bool] = []
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated(unsafe) private var wasHidden = false

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248M5")
        emergencyCallsPart()   // acknowledged: its tests are in Item290SecondRoundTests
        briefingFlags = [OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedGuidedAccessBriefing,
                         OnboardingState.acknowledgedVoiceControlBriefing, OnboardingState.acknowledgedSideButtonBriefing,
                         OnboardingState.acknowledgedNoDeleteBriefing]
        OnboardingState.acknowledgedDisarmBriefing = true
        OnboardingState.acknowledgedGuidedAccessBriefing = true
        OnboardingState.acknowledgedVoiceControlBriefing = true
        OnboardingState.acknowledgedSideButtonBriefing = true
        OnboardingState.acknowledgedNoDeleteBriefing = true
        wasHidden = OnboardingState.notificationAskHidden
        OnboardingState.notificationAskHidden = false
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem248M5Canary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canaryFolder.appendingPathComponent("canary")
        clearTheTestsKeys()
    }

    override func tearDown() {
        NotificationPermission.statusForTesting = nil
        NotificationPermission.requestForTesting = nil
        clearTheTestsKeys()
        TestIsolation.tearDown()
        if briefingFlags.count == 5 {
            OnboardingState.acknowledgedDisarmBriefing = briefingFlags[0]
            OnboardingState.acknowledgedGuidedAccessBriefing = briefingFlags[1]
            OnboardingState.acknowledgedVoiceControlBriefing = briefingFlags[2]
            OnboardingState.acknowledgedSideButtonBriefing = briefingFlags[3]
            OnboardingState.acknowledgedNoDeleteBriefing = briefingFlags[4]
        }
        OnboardingState.notificationAskHidden = wasHidden
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) } else { defaults.removeObject(forKey: Self.settingsKey) }
        AppSettings.canaryURLOverrideForTesting = nil
        try? FileManager.default.removeItem(at: canaryFolder)
        super.tearDown()
    }

    nonisolated private func clearTheTestsKeys() {
        let defaults = UserDefaults.standard
        for key in [TestAlert.lastStartKey, CloudExfiltrator.lastTestRecordKey, CloudExfiltrator.testRecordsToRemoveKey,
                    MonitoringEngine.retiredFullICloudRefusalKey] {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: - An arm while the owner's "off" runs (GPT-6-m4.1)

    /// An arm begun while the owner's "off" is under way stands its alert setup down, and owes it while the switch
    /// still reads on: when the off then fails, having perhaps removed the tamper alert, the five-minute check's setup
    /// puts the alerts back. Red: the setup that stood down answered that nothing was owed, so no check repaired it.
    func testAnArmWhileTheOwnersOffRunsOwesTheSetupWhileTheSwitchReadsOn() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        let subscriptions = SubscriptionCalls()
        let removal = Gate()
        standIn(cloud, subscriptions, removal: removal, removalLands: false)
        let off = Task { await rig.engine.changeCrossDeviceAlerts(false) }   // as Settings changes it (GPT-6-m6.7)
        let underWay = await waitUntil(timeout: 3) { removal.waiting }
        XCTAssertTrue(underWay, "the owner's off is removing the alerts")
        let arm = try await beginArmingAndItsSetup(rig)
        let answered = await waitUntil(timeout: 3) { rig.engine.alertSetupAnsweredGeneration == arm }
        XCTAssertTrue(answered, "the arm's setup answered")
        XCTAssertEqual(subscriptions.saved, [], "it stood down: nothing saved while the off runs")
        XCTAssertTrue(rig.engine.alertSetupOwed, "owed: the switch still reads on")
        removal.open()
        let landed = await off.value
        XCTAssertFalse(landed, "the off failed")
        XCTAssertTrue(rig.engine.alertSetupOwed, "still owed once the switch has answered")
        XCTAssertTrue(rig.settings.notifyOtherDevices, "the switch stays on")
        rig.engine.refreshAlertSetup()   // the five-minute check's step while a setup is owed
        let check = rig.engine.alertSetupGeneration
        let repaired = await waitUntil(timeout: 3) { rig.engine.alertSetupAnsweredGeneration == check }
        XCTAssertTrue(repaired, "the check's setup answered")
        XCTAssertEqual(subscriptions.saved, alertSubscriptions, "the alerts set up again")
        XCTAssertFalse(rig.engine.alertSetupOwed)
        rig.engine.cancelArming()
    }

    /// Guard: an off that lands leaves nothing owed at the next check, and nothing is set up against it.
    func testAnOffThatLandsLeavesNothingOwedAtTheNextCheck() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        let subscriptions = SubscriptionCalls()
        let removal = Gate()
        standIn(cloud, subscriptions, removal: removal, removalLands: true)
        let off = Task { await rig.engine.changeCrossDeviceAlerts(false) }   // as Settings changes it (GPT-6-m6.7)
        let underWay = await waitUntil(timeout: 3) { removal.waiting }
        XCTAssertTrue(underWay, "the owner's off is removing the alerts")
        let arm = try await beginArmingAndItsSetup(rig)
        let answered = await waitUntil(timeout: 3) { rig.engine.alertSetupAnsweredGeneration == arm }
        XCTAssertTrue(answered, "the arm's setup answered")
        removal.open()
        let landed = await off.value
        XCTAssertTrue(landed, "the off landed")
        XCTAssertFalse(rig.engine.alertSetupOwed, "nothing owed once the switch has answered")
        rig.settings.notifyOtherDevices = false   // as Settings saves it once the off has landed
        rig.engine.refreshAlertSetup()   // the five-minute check's step
        try await Task.sleep(nanoseconds: 300_000_000)   // time for anything the step began to save
        XCTAssertFalse(rig.engine.alertSetupOwed, "nothing owed with the alerts off")
        XCTAssertEqual(subscriptions.saved, [], "and nothing set up against the owner's off")
        rig.engine.cancelArming()
    }

    // MARK: - An upload's refusal and a full iCloud's (GPT-6-m4.2, m4.10)

    /// An evidence upload whose account lookup is throttled tries no save: iCloud gave no reason of its own, so a full
    /// iCloud's refusal stays named and saved, beside Home's notice that an upload was refused. Red: the lookup was taken
    /// for a refusal for another reason, which replaced the full-iCloud line and deleted the saved refusal.
    func testAnUploadWhoseLookupIsThrottledLeavesTheFullICloudRefusal() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "a test met a full iCloud")
        XCTAssertNil(savedRefusal(), "none saved (since 1.15)")
        cloud.accountIdentityForTesting = { throw CKError(.requestRateLimited) }
        let event = pendingEvent(rig)
        let uploaded = await rig.engine.exfiltrate(event)
        XCTAssertFalse(uploaded, "no lease, no save")
        XCTAssertTrue(rig.engine.cloudPushRefused, "Home says an upload was refused")
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "a full iCloud, still named")
        XCTAssertNil(savedRefusal(), "and none saved")
    }

    /// An evidence upload refused for another reason, whose answer comes after a test's newer full-iCloud refusal,
    /// leaves that refusal: it began before it. Red: the older answer replaced the full iCloud and deleted the saved one.
    func testAnOlderRefusalForAnotherReasonLeavesANewerFullICloud() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        let gate = Gate()
        rig.engine.evidencePushForTesting = { _ in
            await gate.wait()
            return CloudExfiltrator.ExfilOutcome(syncState: .localOnly, metaFailureWasInterference: false)
        }
        let event = pendingEvent(rig)
        let pushing = Task { await rig.engine.exfiltrate(event) }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the upload is under way")
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "a test met a full iCloud")
        gate.open()
        _ = await pushing.value
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "the newer full iCloud stays named")
        XCTAssertNil(savedRefusal(), "and none saved")
    }

    // MARK: - The test's line and the refusal it names (GPT-6-m4.4)

    /// The test's line that names a full iCloud goes when the refusal does: an upload that went through after it.
    /// Red: "Free up iCloud storage before you leave." stayed under the button.
    func testTheTestsFullICloudLineGoesWithTheRefusal() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.notSentLine + " " + ArmCheck.iCloudFullLine, "the test's line")
        rig.engine.evidencePushForTesting = { _ in
            CloudExfiltrator.ExfilOutcome(syncState: .synced, metaFailureWasInterference: nil)
        }
        let uploaded = await rig.engine.exfiltrate(pendingEvent(rig))
        XCTAssertTrue(uploaded, "an upload went through")
        XCTAssertFalse(rig.engine.cloudPushRefusedForQuota, "it cleared the refusal")
        XCTAssertNil(rig.engine.testAlertLine, "and the line that named it")
    }

    // MARK: - Signed out of iCloud (GPT-6-m4.5)

    /// Signed out of iCloud, neither the arm check nor Home names a full iCloud: the refusal is the verified account's,
    /// and stays saved for its return. Red: both named it beside "iCloud isn't available".
    func testSignedOutNeitherTheArmCheckNorHomeNamesAFullICloud() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        cloud.accountStatusForTesting = .noAccount
        await cloud.refreshAccountState()
        guard case .noAccount = cloud.accountState else { return XCTFail("signed out: \(cloud.accountState)") }
        let lines = ArmCheck.lines(rig.engine.armCheckInput).map(\.text)
        XCTAssertFalse(lines.contains(ArmCheck.iCloudFullLine), "the arm check: \(lines)")
        let home = try shownOnScreen(HomeView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(cloud)
            .environmentObject(rig.store).environmentObject(rig.entitlements)).shown
        XCTAssertFalse(home.contains(ArmCheck.iCloudFullLine), "Home: \(home)")
        XCTAssertNil(savedRefusal(), "none saved (since 1.15)")
    }

    // MARK: - A test record's save that got no answer (GPT-6-m4.3)

    /// A test record whose save got no answer may have landed, and alerted the other devices: it is listed for removal,
    /// and the removal after the send takes it. Red: its name was forgotten, and the record stayed in iCloud for good.
    func testAnUnansweredTestRecordIsListedForRemoval() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let sent = Names()
        cloud.testRecordSaveForTesting = { record in
            sent.list.append(record.recordID.recordName)   // iCloud took it; its answer was lost
            throw CKError(.serverResponseLost)
        }
        await rig.engine.sendTestAlert()
        let record = try XCTUnwrap(sent.list.first)
        XCTAssertEqual(calls.recordsDeleted, [record], "the record it may have left is removed")
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: CloudExfiltrator.testRecordsToRemoveKey) ?? [], [])
        XCTAssertNil(UserDefaults.standard.string(forKey: CloudExfiltrator.lastTestRecordKey), "not taken for a sent one")
    }

    /// With no answer from iCloud, the line claims nothing of iCloud's part (the owner's words, approved 2026-11-21); a
    /// refusal still says the test wasn't sent. Red: "The test wasn't sent." and "… Apple Watch only." before it.
    func testNoAnswerClaimsNothingOfICloudsPart() {
        let now = Date()
        XCTAssertEqual(TestAlert.line(iCloud: .noAnswer, watchSent: false, at: now),
                       "iCloud didn't answer. Try again in a minute.")
        XCTAssertEqual(TestAlert.line(iCloud: .noAnswer, watchSent: true, at: now),
                       "Sent to this iPhone's paired Apple Watch. iCloud didn't answer. Try again in a minute.")
        XCTAssertEqual(TestAlert.line(iCloud: .refused, watchSent: false, at: now),
                       "The test wasn't sent. iCloud refused the test. Try again later.", "a refusal, as before")
        XCTAssertEqual(TestAlert.line(iCloud: .refused, watchSent: true, at: now),
                       "Sent to this iPhone's paired Apple Watch only. iCloud refused the test. Try again later.")
    }

    // MARK: - The button while the alerts switch's change runs (GPT-6-m4.12)

    /// While the alerts switch's change runs, the test's button is greyed wherever it is shown, the first arming screen
    /// included: the row greys the button its availability does not make ready, and no test begins then. Red: ready,
    /// and a tap did nothing.
    func testTheButtonIsGreyedWhileTheSwitchIsChanging() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: true)
        XCTAssertTrue(rig.engine.testAlertAvailability.isReady, "ready before")
        cloud.subscriptionRemovalForTesting = { _ in false }
        let gate = Gate()
        cloud.accountIdentityForTesting = {
            await gate.wait()
            return "account-a"
        }
        let changing = Task { await cloud.setCrossDeviceAlerts(false) }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the switch's change is under way")
        XCTAssertFalse(rig.engine.testAlertAvailability.isReady, "greyed while it runs")
        gate.open()
        let landed = await changing.value
        XCTAssertFalse(landed)
        XCTAssertTrue(rig.engine.testAlertAvailability.isReady, "ready again once it has answered")
    }

    // MARK: - An ended test's late save (GPT-6-m4.14)

    /// A test that a countdown ended, whose record's save returns after a newer test's, lists its own record for
    /// removal and leaves the last record's name the newer test's. Red: the older record became the last one, and the
    /// newer one was listed for removal.
    func testAnEndedTestsLateSaveListsItsOwnRecordAndLeavesTheLastName() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let gates = Gates()
        let sent = Names()
        cloud.testRecordSaveForTesting = { record in
            sent.list.append(record.recordID.recordName)
            await gates.next().wait()
            calls.recordsSaved.append(record.recordID.recordName)
        }
        rig.engine.beginArming()
        let first = Task { await rig.engine.sendTestAlert() }
        let firstHeld = await waitUntil(timeout: 3) { gates.waiting(0) }
        guard firstHeld else {   // fail cleanly: open what waits, then stop (GPT-6-m5.10)
            gates.openAll()
            await first.value
            return XCTFail("the first test's record never waited")
        }
        rig.engine.startCountdownTapped()
        rig.engine.cancelArming()
        allowAnotherTest(rig)
        let second = Task { await rig.engine.sendTestAlert() }
        let secondHeld = await waitUntil(timeout: 3) { gates.waiting(1) }
        guard secondHeld, sent.list.count == 2 else {   // before the names are read (GPT-6-m5.10)
            gates.openAll()
            await first.value
            await second.value
            return XCTFail("a newer test never reached its save: \(sent.list)")
        }
        let older = sent.list[0]
        let newer = sent.list[1]
        gates.open(1)   // the newer test's save returns first
        await second.value
        gates.open(0)   // then the ended test's
        await first.value
        XCTAssertEqual(UserDefaults.standard.string(forKey: CloudExfiltrator.lastTestRecordKey), newer,
                       "the last record is the newer test's")
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: CloudExfiltrator.testRecordsToRemoveKey) ?? [], [older],
                       "the ended test's own record waits for removal")
    }

    // MARK: - Home's invitation under Guided Access (GPT-6-m4.15)

    /// Under Guided Access, where Home never offers the notifications line, the invitation reads no file, though its
    /// other cheap conditions hold. Red: Guided Access was asked after the enrollment's file was read.
    func testHomesInvitationReadsNoFileUnderGuidedAccess() async throws {
        let (engine, enrollment, _, file) = try await makeDamagedEnrollmentRig()
        engine.simulateGuidedAccessForTesting(on: true)
        try FileManager.default.removeItem(at: file)   // a read now would start a new grant, which announces itself
        let published = Counter()
        let watching = enrollment.objectWillChange.sink { _ in published.count += 1 }
        defer { watching.cancel() }
        for _ in 0..<3 { XCTAssertFalse(engine.notificationAskDue, "never under Guided Access") }
        XCTAssertEqual(published.count, 0, "no file read, nothing announced")
    }

    // MARK: - Settings' notifications row after the switch's prompt (GPT-6-m4.9)

    /// On the mounted Settings, turning the alerts on asks iOS, and the notifications row shows the answer at once,
    /// before iCloud answers the change, which then fails: the row as the screen draws it, not the order of three
    /// stand-ins. iOS's answer and prompt are stood in, so the simulator is never asked; iCloud's lookup is held
    /// while the row is read, so a read moved to after iCloud's answer shows (GPT-6-m5.8).
    func testSettingsRowShowsTheAnswerRightAfterThePromptThoughICloudFails() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        rig.settings.notifyOtherDevices = false
        let lookup = Gate()
        defer { lookup.open() }
        cloud.accountIdentityForTesting = {   // held, then no account: the change fails
            await lookup.wait()
            return nil
        }
        let permission = Permission()
        NotificationPermission.statusForTesting = { permission.status }
        NotificationPermission.requestForTesting = { permission.status = .authorized }
        let screen = try layOut(settingsScreen(rig, cloud))
        defer { screen.close() }
        try await openSettingsPage(.iCloud, in: screen.recorder)
        let drawn = await waitUntil(timeout: 5) {
            screen.recorder.actions[SettingsView.alertsSwitchAction] != nil
                && screen.recorder.actions[SettingsView.notificationsAllow] != nil
        }
        XCTAssertTrue(drawn, "the switch, and the row offering Allow: \(screen.recorder.shown)")
        screen.recorder.actions[SettingsView.alertsSwitchAction]?()
        let asking = await waitUntil(timeout: 5) { lookup.waiting }
        XCTAssertTrue(asking, "iCloud's answer to the change is awaited")
        let shown = await waitUntil(timeout: 5) { screen.recorder.shown.contains(SettingsView.notificationsAllowed) }
        XCTAssertTrue(shown, "the row shows iOS's answer before iCloud's: \(screen.recorder.shown)")
    }

    // MARK: - Rigs and waits

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let entitlements: ProEntitlements
        let enrollment: CloudEnrollment
        let enrollmentFile: URL
    }

    private final class Calls {
        var recordError: Error?
        var recordsSaved: [String] = []
        var recordsDeleted: [String] = []
        var watchSent: [WatchAlertMessage] = []
    }

    /// The alert subscriptions saved, by identifier, in order.
    /// With the alerts off in the stored settings, not by a change that landed through the engine (the settings read after
    /// a wait can turn them off so), the five-minute check notes nothing owed for a setup the arm left owed, and sets
    /// nothing up against the off (GPT-6-m4.1). Item 248's test gap 248m5-2, written with BACKLOG 265's group 4.
    func testTheCheckWithTheAlertsOffNotesNothingOwed() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        cloud.subscriptionSaveForTesting = { _ in false }   // the arm's setup fails
        let arm = try await beginArmingAndItsSetup(rig)
        let answered = await waitUntil(timeout: 3) { rig.engine.alertSetupAnsweredGeneration == arm }
        XCTAssertTrue(answered, "the arm's setup answered")
        XCTAssertTrue(rig.engine.alertSetupOwed, "owed")
        let subscriptions = SubscriptionCalls()
        cloud.subscriptionSaveForTesting = { subscription in
            subscriptions.saved.append(subscription.subscriptionID)
            return true
        }
        rig.settings.notifyOtherDevices = false   // off in the stored settings, with no change through the engine
        rig.engine.refreshAlertSetup()   // the five-minute check's step while a setup is owed
        XCTAssertFalse(rig.engine.alertSetupOwed, "nothing owed with the alerts off")
        try await Task.sleep(nanoseconds: 300_000_000)   // time for anything the step began to save
        XCTAssertEqual(subscriptions.saved, [], "and nothing set up against the off")
        rig.engine.cancelArming()
    }

    private final class SubscriptionCalls { var saved: [String] = [] }
    private final class Counter { var count = 0 }
    private final class Names { var list: [String] = [] }
    private final class Permission { var status: UNAuthorizationStatus = .notDetermined }

    /// The tamper and disarm subscriptions' identifiers, in the order they are saved.
    private var alertSubscriptions: [String] {
        [CloudExfiltrator.makeTamperSubscription().subscriptionID, CloudExfiltrator.makeDisarmSubscription().subscriptionID]
    }

    /// Opens the first arming screen and returns its alert setup's generation, once that setup has begun.
    private func beginArmingAndItsSetup(_ rig: Rig) async throws -> Int {
        let before = rig.engine.alertSetupGeneration
        rig.engine.beginArming()
        let began = await waitUntil(timeout: 3) { rig.engine.alertSetupGeneration > before }
        XCTAssertTrue(began, "the arm's setup began")
        return rig.engine.alertSetupGeneration
    }

    /// The alert subscriptions' saves counted, and the owner's off's removal held at `removal` until the test opens it,
    /// then landing or failing as `removalLands` says.
    private func standIn(_ cloud: CloudExfiltrator, _ subscriptions: SubscriptionCalls, removal: Gate, removalLands: Bool) {
        cloud.subscriptionSaveForTesting = { subscription in
            subscriptions.saved.append(subscription.subscriptionID)
            return true
        }
        cloud.subscriptionRemovalForTesting = { _ in
            await removal.wait()
            return removalLands
        }
    }

    /// Round m3's rig: an installation verified for "account-a", Pro, alerts and backup on, online, with iCloud's and the
    /// watch's answers stood in.
    private func makeTestRig(watch: Bool) async throws -> (Rig, CloudExfiltrator, Calls) {
        let (enrollment, file) = try await verifiedEnrollment()
        let calls = Calls()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { [] }
        cloud.subscriptionSaveForTesting = { _ in true }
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
            return true
        }
        let arm = makeArmRig(cloud: cloud) {
            $0.responseMode = .siren
            $0.notifyOtherDevices = true
            $0.cloudBackup = true
        }
        arm.engine.testAlertWatchReadyForTesting = watch
        arm.engine.testAlertWatchSendForTesting = { message in calls.watchSent.append(message) }
        let rig = Rig(engine: arm.engine, store: arm.store, settings: arm.settings, entitlements: arm.entitlements,
                      enrollment: enrollment, enrollmentFile: file)
        return (rig, cloud, calls)
    }

    /// Round l's rig: no camera or microphone tripwire, the volume and passcode stood in, a minute's countdown.
    private func makeArmRig(cloud: CloudExfiltrator = CloudExfiltrator(), configure: (AppSettings) -> Void = { _ in })
        -> (engine: MonitoringEngine, store: EventStore, settings: AppSettings, entitlements: ProEntitlements) {
        let settings = AppSettings(alarm: true)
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

    /// An installation whose enrollment file holds bytes that do not decode, Pro, alerts on, iCloud's account ready and
    /// iOS never asked for notifications: every condition of Home's invitation but a verification. Returns the file too.
    private func makeDamagedEnrollmentRig() async throws -> (MonitoringEngine, CloudEnrollment, AppSettings, URL) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a grant".utf8).write(to: file)
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .available
        cloud.accountIdentityForTesting = { "account-a" }
        let arm = makeArmRig(cloud: cloud) { $0.notifyOtherDevices = true }
        await cloud.refreshAccountState()
        arm.engine.setNotificationFactsForTesting(MonitoringEngine.NotificationFacts(authUndetermined: true))
        return (arm.engine, enrollment, arm.settings, file)
    }

    private func verifiedEnrollment() async throws -> (CloudEnrollment, URL) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        return (enrollment, file)
    }

    /// An event waiting for its upload, bound to the verified account and in the log.
    private func pendingEvent(_ rig: Rig) -> Event {
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        rig.enrollment.registerLocalEvent(event)
        rig.store.add(event)
        return event
    }

    /// The minute between tests, taken back as a new launch an hour later would have it.
    private func allowAnotherTest(_ rig: Rig) {
        rig.engine.testAlertLastStart = nil
        UserDefaults.standard.set(Date().addingTimeInterval(-3600), forKey: TestAlert.lastStartKey)
    }

    private func savedRefusal() -> Any? { UserDefaults.standard.object(forKey: MonitoringEngine.retiredFullICloudRefusalKey) }

    private func settingsScreen(_ rig: Rig, _ cloud: CloudExfiltrator) -> some View {
        SettingsView()
            .environmentObject(rig.settings).environmentObject(cloud)
            .environmentObject(rig.entitlements).environmentObject(rig.engine)
            .environmentObject(rig.store).environmentObject(CameraController())
    }

    /// Holds a stand-in's answers until the test opens it: every caller's, since the rig's own launch work asks the same
    /// stand-ins (the checklist's "a test's gate holds every waiter").
    private final class Gate: @unchecked Sendable {
        private var continuations: [CheckedContinuation<Void, Never>] = []
        private(set) var waiting = false
        private var opened = false

        @MainActor func wait() async {
            guard !opened else { return }
            waiting = true
            await withCheckedContinuation { self.continuations.append($0) }
        }

        @MainActor func open() {
            opened = true
            let held = continuations
            continuations.removeAll()
            held.forEach { $0.resume() }
        }
    }

    /// One gate per call, in the order the calls come.
    @MainActor
    private final class Gates {
        private var gates: [Gate] = []
        /// Set by `openAll`: a save that arrives later gets an open gate, so a merely late save cannot hang the
        /// cleanup (GPT-6-m6.10).
        private var allOpen = false

        func next() -> Gate {
            let gate = Gate()
            gates.append(gate)
            if allOpen { gate.open() }
            return gate
        }

        func waiting(_ index: Int) -> Bool { gates.indices.contains(index) && gates[index].waiting }
        func open(_ index: Int) { if gates.indices.contains(index) { gates[index].open() } }
        func openAll() {
            allOpen = true
            gates.forEach { $0.open() }
        }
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

    /// Async tests wait by suspending (round k's rule): a run-loop wait inside one lets no main-actor work run.
    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
