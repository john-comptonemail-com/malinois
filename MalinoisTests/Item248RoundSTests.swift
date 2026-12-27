//
//  Item248RoundSTests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round s (the owner, 2026-11-23: "a, wording approved"): the look at all of 1.14 (gpt6.2-astra,
//  malinois-review-1.14-44f370f) found two gaps on the arming screens with Guided Access off. GPT-6-c.1: a repeat arm
//  with Require Guided Access on said "Nothing to fix." above a Start countdown greyed out for Guided Access. GPT-6-c.2:
//  the automatic re-arm after an interruption counts down with Guided Access off, on purpose (F-12), and never said that
//  anyone can leave Malinois and use the unlocked phone. Written before the change, red at that commit; the tests named
//  as guards pass on both sides.
//

import XCTest
import SwiftUI
@testable import Malinois

@MainActor
final class Item248RoundSTests: XCTestCase {

    /// The one-time screens before an arm acknowledged, and "has armed once" set, as on a phone that has armed before:
    /// the first arm lifts the Guided Access requirement by itself (BACKLOG 68), and these tests are about the arms
    /// after it. Put back after (the onboarding flags are not among those `TestIsolation` clears). Unsafe by the
    /// promise that XCTest calls `setUp`, the test and `tearDown` one after another on the main thread, and nothing else
    /// touches it.
    nonisolated(unsafe) private var onboardingFlags: [Bool] = []

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248S")
        emergencyCallsPart()   // acknowledged: its tests are in Item290SecondRoundTests
        onboardingFlags = [OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedGuidedAccessBriefing,
                           OnboardingState.acknowledgedVoiceControlBriefing, OnboardingState.acknowledgedSideButtonBriefing,
                           OnboardingState.acknowledgedNoDeleteBriefing, OnboardingState.hasArmedOnce]
        OnboardingState.acknowledgedDisarmBriefing = true
        OnboardingState.acknowledgedGuidedAccessBriefing = true
        OnboardingState.acknowledgedVoiceControlBriefing = true
        OnboardingState.acknowledgedSideButtonBriefing = true
        OnboardingState.acknowledgedNoDeleteBriefing = true
        OnboardingState.hasArmedOnce = true
    }

    override func tearDown() {
        TestIsolation.tearDown()   // the recovery flags go with it
        if onboardingFlags.count == 6 {
            OnboardingState.acknowledgedDisarmBriefing = onboardingFlags[0]
            OnboardingState.acknowledgedGuidedAccessBriefing = onboardingFlags[1]
            OnboardingState.acknowledgedVoiceControlBriefing = onboardingFlags[2]
            OnboardingState.acknowledgedSideButtonBriefing = onboardingFlags[3]
            OnboardingState.acknowledgedNoDeleteBriefing = onboardingFlags[4]
            OnboardingState.hasArmedOnce = onboardingFlags[5]
        }
        super.tearDown()
    }

    // MARK: - Rigs and waits

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let entitlements: ProEntitlements
    }

    /// Round l's rig: an engine with no camera or microphone tripwire, its volume and passcode stood in so the
    /// Simulator's own leave no line, a minute's countdown, Require Guided Access on, and Guided Access as the test says.
    private func makeRig(cloud: CloudExfiltrator, guidedAccessOn: Bool,
                         configure: (AppSettings) -> Void = { _ in }) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = true
        settings.responseMode = .siren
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
        engine.simulateGuidedAccessForTesting(on: guidedAccessOn)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        engine.freeStorageForTesting = { 50_000_000_000 }
        return Rig(engine: engine, store: store, settings: settings, entitlements: entitlements)
    }

    /// Counts the arm's alert setups as they finish.
    private final class AlertCalls {
        var setupsFinished = 0
    }

    /// Round l's verified rig: an installation verified for "account-a", with iCloud's answers stood in so the
    /// Simulator's missing container is never asked, and cross-device alerts on, so that a healthy phone has no line in
    /// the list.
    private func makeVerifiedRig(guidedAccessOn: Bool) async throws -> (Rig, AlertCalls) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        let calls = AlertCalls()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { [] }
        cloud.subscriptionSaveForTesting = { _ in true }
        cloud.automaticSetupFinishedForTesting = { calls.setupsFinished += 1 }
        cloud.readSubmitForTesting = { _ in }
        cloud.readDeadlineForTesting = 0.2
        let rig = makeRig(cloud: cloud, guidedAccessOn: guidedAccessOn) { $0.notifyOtherDevices = true }
        return (rig, calls)
    }

    /// A launch that owes the automatic re-arm after an interruption (its last attempt ten minutes ago, so no crash
    /// loop), with Require Guided Access on and Guided Access as the test says from the start, as after a restart that
    /// ended it. The re-arm runs once the Pro check resolves, as on the phone, and counts down a minute (round l's
    /// `testTheAutomaticReArmNeverWaitsForArmAnyway`, item 168's `launchOwingAReArm`).
    private func launchOwingAReArm(guidedAccessOn: Bool) async -> Rig {
        UserDefaults.standard.set(true, forKey: "com.malinois.recovery.pendingReArm")
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: "com.malinois.recovery.lastAt")
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = true
        settings.responseMode = .alert
        settings.enabledSensors = [.touch, .motion]
        let store = EventStore()
        let entitlements = ProEntitlements.unresolvedForTesting()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        engine.simulateGuidedAccessForTesting(on: guidedAccessOn)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        entitlements.resolveForTesting(as: .trial)
        let counting = await waitUntil(timeout: 5) { engine.state == .arming }
        XCTAssertTrue(counting, "the owed re-arm counts down")
        XCTAssertTrue(engine.armWasAutoRecovered, "the automatic re-arm")
        return Rig(engine: engine, store: store, settings: settings, entitlements: entitlements)
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    private func texts(_ input: ArmCheck.Input) -> [String] { ArmCheck.lines(input).map(\.text) }

    /// A healthy phone in Siren mode with Alarm on suspected attack on: no warning, and the alarm's grey line last (since
    /// 1.16, BACKLOG 276's mythos-8, the end look's round), its failed send after it or not as the build's iCloud answered.
    private func assertNoWarningButTheAlarmsLine(_ input: ArmCheck.Input, file: StaticString = #filePath,
                                                 line: UInt = #line) {
        let lines = ArmCheck.lines(input)
        XCTAssertEqual(lines.filter { $0.level != .grey }.map(\.text), [], "no warning on this phone", file: file, line: line)
        // The rig has Camera off, which 1.17 says in grey (BACKLOG 290, the second round).
        XCTAssertEqual(lines.filter { !$0.text.hasPrefix("Camera is off") }.count, 1, "one line: \(lines.map(\.text))", file: file, line: line)
        XCTAssertTrue(lines.last?.text.hasPrefix(Item276AlarmWordsTests.sirenModeLine) == true,
                      "the alarm's grey line: \(lines.map(\.text))", file: file, line: line)
    }

    // MARK: - The screens (round l's)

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
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }

    // MARK: - GPT-6-c.1: "Nothing to fix." above a Start countdown greyed out for Guided Access

    /// A repeat arm on a healthy Pro phone, Require Guided Access on and Guided Access off: Start countdown is greyed
    /// out, so the list does not say "Nothing to fix."; once Guided Access is on, it does. Red: the list read only its
    /// own lines, and said "Nothing to fix." above the greyed-out button. Since 1.16's feature 4 (BACKLOG 276's
    /// mythos-8, the end look's round), Siren mode with Alarm on suspected attack on shows the alarm's grey line, with
    /// its failed send or without it as the Simulator's iCloud has answered: no warning, so the list may still say
    /// "Nothing to fix.".
    func testARepeatArmWaitingForGuidedAccessDoesNotSayNothingToFix() async throws {
        let (rig, calls) = try await makeVerifiedRig(guidedAccessOn: false)
        let screen = try layOut(arming(rig))
        defer { screen.close() }
        rig.engine.beginArming()
        let setUp = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(setUp, "the arm's alert setup answered")
        assertNoWarningButTheAlarmsLine(rig.engine.armCheckInput)
        XCTAssertTrue(rig.engine.armingBlockedByGuidedAccess, "Start countdown waits for Guided Access")
        let laidOut = await waitUntil(timeout: 5) {
            [ArmCheck.heading, "Start countdown"].allSatisfy { screen.recorder.frames[$0] != nil }
        }
        XCTAssertTrue(laidOut, "the first arming screen is up: \(screen.recorder.shown)")
        let said = await waitUntil(timeout: 1) { screen.recorder.shown.contains("Nothing to fix.") }
        XCTAssertFalse(said, "not \"Nothing to fix.\" above a greyed-out Start countdown: \(screen.recorder.shown)")
        // The same screen once Guided Access is on: nothing waits, and the list says so.
        rig.engine.simulateGuidedAccessForTesting(on: true)
        XCTAssertFalse(rig.engine.armingBlockedByGuidedAccess, "Start countdown is ready")
        let saidOnceOn = await waitUntil(timeout: 5) { screen.recorder.shown.contains("Nothing to fix.") }
        XCTAssertTrue(saidOnceOn, "\"Nothing to fix.\" once Guided Access is on: \(screen.recorder.shown)")
        rig.engine.cancelArming()
    }

    /// Guard: Require Guided Access on and Guided Access already on, a healthy phone's list says "Nothing to fix.", the
    /// alarm's grey line beside it since 1.16 (BACKLOG 276's mythos-8, the end look's round).
    func testWithGuidedAccessOnTheListStillSaysNothingToFix() async throws {
        let (rig, calls) = try await makeVerifiedRig(guidedAccessOn: true)
        let screen = try layOut(arming(rig))
        defer { screen.close() }
        rig.engine.beginArming()
        let setUp = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(setUp, "the arm's alert setup answered")
        assertNoWarningButTheAlarmsLine(rig.engine.armCheckInput)
        XCTAssertFalse(rig.engine.armingBlockedByGuidedAccess)
        let said = await waitUntil(timeout: 5) { screen.recorder.shown.contains("Nothing to fix.") }
        XCTAssertTrue(said, "\"Nothing to fix.\": \(screen.recorder.shown)")
        rig.engine.cancelArming()
    }

    // MARK: - GPT-6-c.2: the automatic re-arm with Guided Access off

    /// After a restart that ended Guided Access, the automatic re-arm still counts down on its own (F-12), and its
    /// countdown, the only screen with the list on this path, says what the owner's own arm without Guided Access says: anyone
    /// who picks the phone up can leave Malinois and use it. Red: the warning read only a lift the owner made, which
    /// the automatic re-arm never makes.
    func testTheAutomaticReArmWithGuidedAccessOffSaysThePhoneIsNotConfined() async throws {
        let rig = await launchOwingAReArm(guidedAccessOn: false)
        XCTAssertTrue(texts(rig.engine.armCheckInput).contains(ArmingView.unconfinedWarning),
                      "\(texts(rig.engine.armCheckInput))")
        let screen = try layOut(arming(rig))
        defer { screen.close() }
        let shown = await waitUntil(timeout: 5) {
            [DisarmTip.countdownReminder, ArmingView.unconfinedWarning].allSatisfy { screen.recorder.shown.contains($0) }
        }
        XCTAssertTrue(shown, "the warning on the recovery countdown: \(screen.recorder.shown)")
        XCTAssertEqual(rig.engine.state, .arming, "still counting down: the re-arm stays automatic")
        rig.engine.disarm()
    }

    /// Guard (item 258's s.6, BACKLOG 265's group 6): one automatic re-arm whose countdown sees Guided Access turned on and
    /// then off, the list following each change, where the tests above build one engine per state.
    func testTheAutomaticReArmsListFollowsGuidedAccessDuringItsCountdown() async throws {
        let rig = await launchOwingAReArm(guidedAccessOn: false)
        XCTAssertTrue(texts(rig.engine.armCheckInput).contains(ArmingView.unconfinedWarning), "off: the warning")
        rig.engine.simulateGuidedAccessForTesting(on: true)
        XCTAssertFalse(texts(rig.engine.armCheckInput).contains(ArmingView.unconfinedWarning), "on: none")
        rig.engine.simulateGuidedAccessForTesting(on: false)
        XCTAssertTrue(texts(rig.engine.armCheckInput).contains(ArmingView.unconfinedWarning), "off again: the warning")
        XCTAssertEqual(rig.engine.state, .arming, "still the same countdown")
        rig.engine.disarm()
    }

    /// Guard: the automatic re-arm with Guided Access on has no such warning.
    func testTheAutomaticReArmWithGuidedAccessOnHasNoWarning() async throws {
        let rig = await launchOwingAReArm(guidedAccessOn: true)
        XCTAssertFalse(rig.engine.armCheckInput.unconfined)
        XCTAssertFalse(texts(rig.engine.armCheckInput).contains(ArmingView.unconfinedWarning))
        rig.engine.disarm()
    }

    /// The owner's own arm with Require Guided Access off and Guided Access off: since 1.16 it has the warning too, beside
    /// the arming screen's recommendation, as every arm that goes ahead with Guided Access off does (BACKLOG 276's
    /// mythos-17; until then this guard left it out, and the list said "Nothing to fix.").
    func testTheOwnersArmWithTheRequirementOffIsWarnedToo() {
        let rig = makeRig(cloud: CloudExfiltrator(), guidedAccessOn: false) { $0.requireGuidedAccess = false }
        rig.engine.beginArming()
        XCTAssertFalse(rig.engine.armWasAutoRecovered, "the owner's own arm")
        XCTAssertTrue(rig.engine.armCheckInput.unconfined)
        rig.engine.cancelArming()
    }
}
