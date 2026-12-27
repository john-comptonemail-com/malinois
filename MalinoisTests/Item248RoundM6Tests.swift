//
//  Item248RoundM6Tests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round m6 (the owner, 2026-11-21: "a"): the look at round m5 by gpt6.2-astra (its report names
//  itself GPT-6), answered by the owner's rule. An "on" of the alerts switch that lands answers for the alert setup, so
//  an arm whose setup the change made stand down owes nothing (GPT-6-m5.6); a failed account lookup is no refusal of
//  iCloud's: it neither keeps an upload's full-iCloud answer from being named nor a test that went through from
//  clearing one (m5.3); signed out, the test's own line names no full iCloud (m5.4); iOS's account notice and the app
//  coming forward read the account state again, so Home and the arm check follow a sign-out (m5.5). Written before the
//  change, red at that commit.
//

import XCTest
import CloudKit
import Combine
import SwiftUI
import UserNotifications
@testable import Malinois

@MainActor
final class Item248RoundM6Tests: XCTestCase {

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
        TestIsolation.setUp(folderPrefix: "MalinoisItem248M6")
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
            .appendingPathComponent("MalinoisItem248M6Canary-" + UUID().uuidString, isDirectory: true)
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

    // MARK: - An arm while the owner's "on" lands (GPT-6-m5.6)

    /// An arm begun while the owner's "on" is saving, whose setup answers once the "on" has landed, owes nothing: the
    /// "on" saved every subscription. The "on" goes through the mounted Settings' own switch. Red: the arm's setup,
    /// stood down by the change, read the switch now on and was marked owed, so the arm check said the alerts weren't
    /// set up.
    func testAnArmWhileTheOwnersOnLandsOwesNothing() async throws {
        let (rig, cloud, _) = try await makeTestRig(watch: false)
        rig.settings.notifyOtherDevices = false
        NotificationPermission.statusForTesting = { .authorized }
        NotificationPermission.requestForTesting = {}
        let subscriptions = SubscriptionCalls()
        let saves = Gate()
        cloud.subscriptionSaveForTesting = { subscription in
            await saves.wait()
            subscriptions.saved.append(subscription.subscriptionID)
            return true
        }
        let lookups = Gate()
        let holdLookups = Flag()
        cloud.accountIdentityForTesting = {
            if holdLookups.on { await lookups.wait() }
            return "account-a"
        }
        let screen = try layOut(settingsScreen(rig, cloud))
        defer { screen.close() }
        try await openSettingsPage(.iCloud, in: screen.recorder)
        let drawn = await waitUntil(timeout: 5) { screen.recorder.actions[SettingsView.alertsSwitchAction] != nil }
        XCTAssertTrue(drawn, "the switch: \(screen.recorder.shown)")
        screen.recorder.actions[SettingsView.alertsSwitchAction]?()   // the owner's "on"
        let saving = await waitUntil(timeout: 5) { saves.waiting }
        XCTAssertTrue(saving, "the on is saving the subscriptions")
        holdLookups.on = true
        let finished = Counter()
        cloud.automaticSetupFinishedForTesting = { finished.count += 1 }
        rig.engine.beginArming()
        let armLooking = await waitUntil(timeout: 5) { lookups.waiting }
        XCTAssertTrue(armLooking, "the arm's setup waits on its account lookup")
        saves.open()
        let landed = await waitUntil(timeout: 5) { rig.settings.notifyOtherDevices }
        XCTAssertTrue(landed, "the on landed: the switch reads on")
        XCTAssertEqual(subscriptions.saved, alertSubscriptions, "it saved both subscriptions")
        lookups.open()
        let answered = await waitUntil(timeout: 5) { finished.count >= 1 }
        XCTAssertTrue(answered, "the arm's setup finished")
        XCTAssertFalse(rig.engine.alertSetupOwed, "nothing owed: the on saved every subscription")
        XCTAssertFalse(ArmCheck.lines(rig.engine.armCheckInput).map(\.text).contains(ArmCheck.alertSetupOwedLine),
                       "the arm check does not say the alerts aren't set up")
        rig.engine.cancelArming()
    }

    // MARK: - A failed lookup is no refusal of iCloud's (GPT-6-m5.3)

    /// A test that goes through clears a full iCloud's refusal, though an upload's account lookup failed while it was
    /// saving: the lookup tried no save. Red: the lookup was counted as a refusal noted since the test began, so the
    /// full-iCloud line and its saved copy stayed beside the test's "Sent at".
    func testATestThatGoesThroughClearsAFullICloudThoughALookupFailedMeanwhile() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "a test met a full iCloud")
        calls.recordError = nil
        allowAnotherTest(rig)
        let gate = Gate()
        cloud.testRecordSaveForTesting = { record in
            await gate.wait()
            calls.recordsSaved.append(record.recordID.recordName)
        }
        let sending = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the second test's record waits")
        rig.engine.evidencePushForTesting = { _ in
            CloudExfiltrator.ExfilOutcome(syncState: .localOnly, metaFailureWasInterference: false, lookupFailed: true)
        }
        _ = await rig.engine.exfiltrate(pendingEvent(rig))   // its lookup throttled: no save tried
        gate.open()
        await sending.value
        XCTAssertTrue(rig.engine.testAlertLine?.hasPrefix("Sent at ") ?? false, "the test went through")
        XCTAssertFalse(rig.engine.cloudPushRefusedForQuota, "it cleared the full iCloud")
        XCTAssertNil(savedRefusal(), "and its saved copy")
    }

    /// An upload's full-iCloud answer is named though another upload's account lookup failed after it began: the lookup
    /// is no refusal of iCloud's, so it is not the newer one. Red: counted as a refusal noted since the first upload
    /// began, it kept the full iCloud from being named.
    func testAnUploadsFullICloudIsNamedThoughAnotherUploadsLookupFailedMeanwhile() async throws {
        let (rig, _, _) = try await makeTestRig(watch: false)
        // The sweep's own uploads are kept out, so only this test's pushes reach the stand-in, whatever the
        // order of the main actor's work (GPT-6-m6.9).
        rig.engine.sweepUploadForTesting = { _ in (state: .localOnly, transient: nil) }
        let full = pendingEvent(rig)
        let gate = Gate()
        let pushes = Counter()
        rig.engine.evidencePushForTesting = { event in
            if event.id == full.id {
                pushes.count += 1
                // Only the push held here, begun before the other upload's lookup failed, answers: a pending sweep's
                // later push of the same upload gives no verdict, as a declined one does.
                guard pushes.count == 1 else {
                    return CloudExfiltrator.ExfilOutcome(syncState: .localOnly, metaFailureWasInterference: nil)
                }
                await gate.wait()
                return CloudExfiltrator.ExfilOutcome(syncState: .localOnly, metaFailureWasInterference: false,
                                                     metaFailureWasQuota: true)
            }
            return CloudExfiltrator.ExfilOutcome(syncState: .localOnly, metaFailureWasInterference: false, lookupFailed: true)
        }
        let pushing = Task { await rig.engine.exfiltrate(full) }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the first upload is under way")
        _ = await rig.engine.exfiltrate(pendingEvent(rig))   // another upload's lookup throttled
        XCTAssertTrue(rig.engine.cloudPushRefused, "Home says an upload was refused")
        gate.open()
        _ = await pushing.value
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "the first upload's full iCloud is named")
    }

    // MARK: - Signed out, the test's line (GPT-6-m5.4)

    /// Signed out of iCloud, the first arming screen names no full iCloud, the test's own line under its button
    /// included; the saved refusal stays for the account's return. Red: the test's line still said to free up iCloud
    /// storage beside "iCloud isn't available".
    func testSignedOutTheTestsLineNamesNoFullICloud() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        let fullLine = TestAlert.notSentLine + " " + ArmCheck.iCloudFullLine
        XCTAssertEqual(rig.engine.testAlertLine, fullLine, "the test's line names a full iCloud")
        rig.engine.beginArming()
        let screen = try layOut(armingScreen(rig))
        defer { screen.close() }
        // Shown on each side of the sign-out, so a line hidden for good does not pass (GPT-6-m6.8).
        let shownSignedIn = await waitUntil(timeout: 5) { screen.recorder.shown.contains(fullLine) }
        XCTAssertTrue(shownSignedIn, "signed in, the test's line is shown: \(screen.recorder.shown)")
        cloud.accountStatusForTesting = .noAccount
        cloud.accountIdentityForTesting = { nil }   // signed out: no lookup names the account either
        await cloud.refreshAccountState()
        let hidden = await waitUntil(timeout: 5) { !screen.recorder.shown.contains { $0.hasSuffix(ArmCheck.iCloudFullLine) } }
        XCTAssertTrue(hidden, "signed out, no full iCloud named: \(screen.recorder.shown)")
        XCTAssertNil(savedRefusal(), "none saved (since 1.15)")
        cloud.accountStatusForTesting = .available   // the same account back
        cloud.accountIdentityForTesting = { "account-a" }
        await cloud.refreshAccountState()
        let shownAgain = await waitUntil(timeout: 5) { screen.recorder.shown.contains(fullLine) }
        XCTAssertTrue(shownAgain, "the same account back, the line is shown again: \(screen.recorder.shown)")
        rig.engine.cancelArming()
    }

    // MARK: - The account state after a sign-out (GPT-6-m5.5)

    /// iOS's notice that the account changed reads the account state again: signed out, the arm check says iCloud
    /// isn't available and names no full iCloud. Red: the state read when Home last appeared stayed, so the list named
    /// a full iCloud and left out that iCloud isn't available.
    func testTheAccountNoticeReadsTheAccountStateAgain() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(cloud.accountState.isReady, "the account, as the test's lookup named it")
        cloud.accountStatusForTesting = .noAccount   // what iOS now says
        cloud.accountIdentityForTesting = { nil }   // and no lookup names the account
        NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
        let read = await waitUntil(timeout: 3) { ArmCheck.accountUnavailable(cloud.accountState) }
        XCTAssertTrue(read, "the state read again: \(cloud.accountState)")
        assertSignedOutLines(rig)
    }

    /// The app coming forward reads the account state again, as for Guided Access, since iOS's notice may have come
    /// while the app was suspended. Red: the old state stayed.
    func testComingForwardReadsTheAccountStateAgain() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(cloud.accountState.isReady, "the account, as the test's lookup named it")
        cloud.accountStatusForTesting = .noAccount
        cloud.accountIdentityForTesting = { nil }   // signed out: the foreground sweep's lookup names no account
        rig.engine.handleScenePhase(true)
        let read = await waitUntil(timeout: 3) { ArmCheck.accountUnavailable(cloud.accountState) }
        XCTAssertTrue(read, "the state read again: \(cloud.accountState)")
        assertSignedOutLines(rig)
    }

    private func assertSignedOutLines(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        let lines = ArmCheck.lines(rig.engine.armCheckInput).map(\.text)
        XCTAssertTrue(lines.contains(ArmCheck.iCloudUnavailableLine) || lines.contains(ArmCheck.iCloudUnavailableUnverifiedLine),
                      "the arm check says iCloud isn't available: \(lines)", file: file, line: line)
        XCTAssertFalse(lines.contains(ArmCheck.iCloudFullLine), "and names no full iCloud", file: file, line: line)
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
    private final class SubscriptionCalls { var saved: [String] = [] }
    private final class Counter { var count = 0 }
    private final class Flag { var on = false }

    /// The tamper and disarm subscriptions' identifiers, in the order they are saved.
    private var alertSubscriptions: [String] {
        [CloudExfiltrator.makeTamperSubscription().subscriptionID, CloudExfiltrator.makeDisarmSubscription().subscriptionID]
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

    private func armingScreen(_ rig: Rig) -> some View {
        ArmingView()
            .environmentObject(rig.engine)
            .environmentObject(rig.entitlements)
            .environmentObject(rig.settings)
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
