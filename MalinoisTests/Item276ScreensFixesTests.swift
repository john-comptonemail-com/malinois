//
//  Item276ScreensFixesTests.swift
//  MalinoisTests
//
//  BACKLOG 276's feature 5, "Screens and texts", task 1: the fixes that need no new words. Item 272 (RULED "A", the
//  owner, 2026-12-11): while Face ID answers, a PIN gate shows its title and a Face ID symbol, not its dots and keys,
//  and the keys come at once when Face ID fails, is cancelled or is not offered. Item 273 (RULED 2026-12-11): the
//  microphone caption's warning states in orange; the arming list's heading "Check before you arm". From 1.15's full
//  review (item 275): mythos-6 (Home's REC badge while the camera stops after a disarm), mythos-13 (the three "later ones
//  are not recorded" entries shown whole), mythos-15 (another device's alert in Notification Center while armed, with
//  no banner and no sound), mythos-17 (an arm without Guided Access warned about with "Require Guided Access" off),
//  neon-13 (the PIN reset's verification screen says when the PIN's storage locked just after) and neon-16 (a ramped
//  siren whose start waits to retry comes back quiet). Written before the change, red at that commit against
//  compile-only stubs; the tests named as guards pass on both sides.
//

import AVFoundation
import LocalAuthentication
import Security
import SwiftUI
import UIKit
import UserNotifications
import XCTest
@testable import Malinois

@MainActor
final class Item276ScreensFixesTests: XCTestCase {

    private static let enrolled = Data("faces".utf8)
    private static let logGate = HomeView.Gate.log.prompt
    private static let storageUnavailable = "PIN storage is unavailable. Unlock this device and try again."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276Screens")
    }

    override func tearDown() {
        // XCTest's tearDown runs on the main thread, not as main-actor code (item 97).
        MainActor.assumeIsolated {
            PINScreenAuthentication.evaluateForTesting = nil
            PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = nil
            KeychainService.resetAttempts()
        }
        BiometricBinding.canEvaluateForTesting = nil
        BiometricBinding.stateForTesting = nil
        BiometricBinding.protectedDataAvailableForTesting = nil
        BiometricBinding.bindingReadForTesting = nil
        KeychainService.readStatusForTesting = nil
        KeychainService.clearEnrolledBiometricState()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Item 272: the PIN gate while Face ID answers

    /// iOS's answer to a PIN screen's request, given when the test says.
    private final class HeldAnswer {
        var reply: (@Sendable (Bool) -> Void)?
        var policies: [LAPolicy] = []

        func give(_ ok: Bool) {
            let reply = self.reply
            self.reply = nil
            reply?(ok)
        }
    }

    /// How many times a pad opened.
    private final class Count { var value = 0 }

    /// Home's log gate laid out with Face ID unlock on and tied to the faces enrolled, its request to iOS unanswered: the
    /// state of the owner's report on TestFlight 94 (a tapped alert's gate). `allow` false is a gate that never offers
    /// Face ID (Settings', ARM's, the disarm pad).
    private func faceIDGate(_ held: HeldAnswer, allow: Bool = true, opened: Count = Count(),
                            phase: Phase? = nil) throws -> Screen {
        KeychainService.resetAttempts()
        let settings = AppSettings(alarm: true)
        settings.biometricUnlock = true
        BiometricBinding.canEvaluateForTesting = true
        BiometricBinding.stateForTesting = { Self.enrolled }
        BiometricBinding.protectedDataAvailableForTesting = true
        BiometricBinding.bindingReadForTesting = { (errSecSuccess, Self.enrolled) }
        PINScreenAuthentication.evaluateForTesting = { policy, reply in
            held.policies.append(policy)
            held.reply = reply
        }
        let pad = PINEntryView(title: Self.logGate, allowBiometrics: allow, onSuccess: { opened.value += 1 },
                               onCancel: {}, onFailure: {})
            .environmentObject(settings)
        if let phase { return try layOut(PhaseHost(phase: phase, content: pad)) }
        return try layOut(pad.environment(\.scenePhase, .active))
    }

    /// While Face ID answers, the gate shows its title and the symbol and draws no key, Cancel standing. Red: the dots and
    /// keys from the start, under iOS's prompt.
    func testWhileFaceIDAnswersTheGateShowsTheSymbolAndNoKeys() async throws {
        let held = HeldAnswer()
        let screen = try faceIDGate(held)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked: \(screen.recorder.shown)")
        XCTAssertEqual(held.policies, [.deviceOwnerAuthenticationWithBiometrics], "Face ID or Touch ID alone")
        let symbol = await settles { screen.recorder.shown.contains(PINEntryView.biometricWaitReport) }
        XCTAssertTrue(symbol, "the symbol while Face ID answers: \(screen.recorder.shown)")
        XCTAssertTrue(screen.recorder.shown.contains(Self.logGate), "the title")
        XCTAssertFalse(screen.recorder.offeredEver.contains("PIN key 1"), "a key drawn while Face ID answers")
        XCTAssertNotNil(screen.recorder.actions["Cancel: " + Self.logGate], "Cancel stands")
        held.give(false)
    }

    /// Face ID fails or is cancelled: the keys at once, the symbol gone. A guard: at the red commit the keys were there all
    /// along.
    func testWhenFaceIDFailsTheKeysShowAtOnce() async throws {
        let held = HeldAnswer()
        let screen = try faceIDGate(held)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked")
        held.give(false)
        let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the keys after Face ID failed: \(screen.recorder.actions.keys.sorted())")
        XCTAssertFalse(screen.recorder.shown.contains(PINEntryView.biometricWaitReport), "the symbol gone")
    }

    /// Face ID succeeds: the gate opens once, and no key is drawn on the way out; the symbol stays until the pad closes.
    /// Red: the keys from the start.
    func testAfterASuccessTheGateOpensWithNoKeyDrawn() async throws {
        let held = HeldAnswer()
        let opened = Count()
        let screen = try faceIDGate(held, opened: opened)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked")
        held.give(true)
        let open = await settles { opened.value == 1 }
        XCTAssertTrue(open, "the gate opens")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(opened.value, 1, "once")
        XCTAssertFalse(screen.recorder.offeredEver.contains("PIN key 1"), "a key drawn on the way out")
        XCTAssertTrue(screen.recorder.shown.contains(PINEntryView.biometricWaitReport), "the symbol until the pad closes")
    }

    /// A gate that never offers Face ID (Settings', ARM's, the disarm pad) draws its keys from the start, with the unlock
    /// on, and asks iOS nothing. A guard.
    func testAGateThatOffersNoFaceIDDrawsItsKeysFromTheStart() async throws {
        let held = HeldAnswer()
        let screen = try faceIDGate(held, allow: false)
        defer { screen.close() }
        let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the keys: \(screen.recorder.actions.keys.sorted())")
        XCTAssertNil(held.reply, "nothing asked of iOS")
        XCTAssertFalse(screen.recorder.shown.contains(PINEntryView.biometricWaitReport))
    }

    /// Malinois goes to the background while Face ID answers: the request ends, and the keys are there on the return; a
    /// late answer opens nothing. A guard: at the red commit the keys were there all along.
    func testTheBackgroundEndsTheRequestAndTheKeysAreThereOnTheReturn() async throws {
        let held = HeldAnswer()
        let opened = Count()
        let phase = Phase()
        let screen = try faceIDGate(held, opened: opened, phase: phase)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked")
        phase.value = .background
        try await Task.sleep(for: .milliseconds(100))
        phase.value = .active
        let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the keys on the return: \(screen.recorder.actions.keys.sorted())")
        held.give(true)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(opened.value, 0, "a late answer to an ended request opens nothing")
    }

    /// The rule itself: no key while Face ID answers, and none for the moment before a gate that may offer it has decided
    /// whether it does; a gate that never offers it, its keys at once. Red: the keys always.
    func testTheKeysRule() {
        XCTAssertFalse(PINEntryView.showsKeys(awaitingBiometric: true, offerSettled: true, allowBiometrics: true))
        XCTAssertTrue(PINEntryView.showsKeys(awaitingBiometric: false, offerSettled: true, allowBiometrics: true))
        XCTAssertFalse(PINEntryView.showsKeys(awaitingBiometric: false, offerSettled: false, allowBiometrics: true),
                       "before the gate has decided")
        XCTAssertTrue(PINEntryView.showsKeys(awaitingBiometric: false, offerSettled: false, allowBiometrics: false),
                      "a gate that never offers Face ID")
    }

    // MARK: - Item 273 (2): the microphone caption's colour

    /// Orange with Record audio in clips on and the microphone never asked (W1) or turned off; grey otherwise, Both's
    /// caption included. Red: grey always.
    func testTheMicrophoneCaptionIsOrangeInItsTwoWarningStates() {
        XCTAssertTrue(SettingsView.clipAudioCaptionWarns(clipAudio: true, mic: .undetermined, bothShown: false), "W1")
        XCTAssertTrue(SettingsView.clipAudioCaptionWarns(clipAudio: true, mic: .denied, bothShown: false),
                      "on, the microphone turned off")
        XCTAssertFalse(SettingsView.clipAudioCaptionWarns(clipAudio: true, mic: .granted, bothShown: false))
        for mic: CameraController.MicrophonePermission in [.granted, .undetermined, .denied] {
            XCTAssertFalse(SettingsView.clipAudioCaptionWarns(clipAudio: false, mic: mic, bothShown: false), "off: \(mic)")
            XCTAssertFalse(SettingsView.clipAudioCaptionWarns(clipAudio: true, mic: mic, bothShown: true), "Both: \(mic)")
        }
    }

    /// Settings draws the caption in that colour, as laid out with the simulator's own microphone answer; never asked
    /// there, W1 in orange. Red: no colour reported.
    func testSettingsDrawsTheCaptionInItsColour() throws {
        let mic = CameraController.microphonePermission
        let shown = try settingsShownOnScreen(.capture) {
            $0.captureMode = .clip3
            $0.clipAudio = true
            $0.responseMode = .alert
            $0.cameraPosition = .front
        }
        let warns = SettingsView.clipAudioCaptionWarns(clipAudio: true, mic: mic, bothShown: false)
        XCTAssertTrue(shown.contains(SettingsView.clipAudioCaptionReport(warns: warns)), "\(mic): \(shown)")
        if mic == .undetermined { XCTAssertTrue(warns, "never asked: W1, in orange") }
    }

    // MARK: - Item 273 (3): the arming list's heading

    /// "Check before you arm" (the owner's words, 2026-12-11), on the first arming screen as laid out. Red: "Check before
    /// you leave".
    func testTheArmingListsHeadingIsCheckBeforeYouArm() throws {
        XCTAssertEqual(ArmCheck.heading, "Check before you arm")
        let rig = makeRig()
        rig.engine.beginArming()
        defer { rig.engine.cancelArming() }
        let shown = try shownOnScreen(arming(rig)).shown
        XCTAssertTrue(shown.contains("Check before you arm"), "\(shown)")
        XCTAssertFalse(shown.contains("Check before you leave"), "\(shown)")
    }

    // MARK: - mythos-6: Home's REC badge while the camera stops

    /// Home with the camera still running, as for the second or two it takes to stop after a disarm: the REC badge, gone
    /// with the camera. Red: no badge on Home.
    func testHomeShowsTheRECBadgeWhileTheCameraStillRuns() async throws {
        let rig = makeRig()
        rig.camera.setRecordingActive(true)
        let screen = try layOut(home(rig))
        defer { screen.close() }
        let shown = await settles { screen.recorder.shown.contains("REC") }
        XCTAssertTrue(shown, "no REC badge on Home while the camera runs: \(screen.recorder.shown)")
        rig.camera.setRecordingActive(false)
        let gone = await settles { !screen.recorder.shown.contains("REC") }
        XCTAssertTrue(gone, "the badge goes with the camera")
    }

    /// With the camera stopped, Home shows no badge. A guard.
    func testHomeShowsNoBadgeWithTheCameraStopped() throws {
        let shown = try shownOnScreen(home(makeRig())).shown
        XCTAssertFalse(shown.contains("REC"), "\(shown)")
    }

    // MARK: - mythos-13: the "later ones are not recorded" entries, whole

    /// The two entries of 1.15 and feature 4's countdown entry show every word; another entry stays on one line. Red: one
    /// line each.
    func testTheThreeLaterOnesAreNotRecordedEntriesShowEveryWord() {
        for kind in [Event.signalLossCappedKind, Event.lapsesCappedKind, Event.countdownLapsesCappedKind] {
            XCTAssertNil(EventRow.summaryLineLimit(for: entry(kind)), "\(kind): the row shows every word")
        }
        XCTAssertEqual(EventRow.summaryLineLimit(for: entry("disarmed")), 1, "a control: one line")
    }

    // MARK: - mythos-15: another device's alert while armed

    /// While armed (or arming), another device's alert goes to Notification Center alone: no banner and no sound on the
    /// covert screen. Disarmed, as before. Red: nothing at all while armed.
    func testWhileArmedAnotherDevicesAlertGoesToNotificationCenterAlone() {
        XCTAssertEqual(AppDelegate.foregroundPresentation(covert: true), [.list])
        XCTAssertEqual(AppDelegate.foregroundPresentation(covert: false), [.banner, .sound, .list], "disarmed: as before")
    }

    // MARK: - mythos-17: an arm without Guided Access, the requirement switched off

    /// "Require Guided Access" switched off and Guided Access off: the list warns, as for a lifted arm, and does not say
    /// "Nothing to fix.". Red: "Nothing to fix.".
    func testWithTheRequirementOffAnArmWithoutGuidedAccessIsWarnedAbout() throws {
        let rig = makeRig()
        rig.engine.beginArming()
        defer { rig.engine.cancelArming() }
        XCTAssertTrue(ArmCheck.lines(rig.engine.armCheckInput).map(\.text).contains(ArmingView.unconfinedWarning),
                      "the warning on the list")
        let shown = try shownOnScreen(arming(rig)).shown
        XCTAssertTrue(shown.contains(ArmingView.unconfinedWarning), "\(shown)")
        XCTAssertFalse(shown.contains(ArmCheck.nothingToFix), "\(shown)")
    }

    /// With Guided Access on, no warning. A guard.
    func testWithGuidedAccessOnThereIsNoWarning() {
        let rig = makeRig()
        rig.engine.simulateGuidedAccessForTesting(on: true)
        rig.engine.beginArming()
        defer { rig.engine.cancelArming() }
        XCTAssertFalse(ArmCheck.lines(rig.engine.armCheckInput).map(\.text).contains(ArmingView.unconfinedWarning))
    }

    // MARK: - neon-13: the PIN reset's verification screen

    /// The PIN's storage locks just after the device owner's authentication was given: the verification screen says
    /// so. Red: nothing said there (the line is drawn only on the resume screen).
    func testTheResetsVerificationScreenSaysWhenThePINsStorageLockedJustAfter() async throws {
        let held = HeldAnswer()
        PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = true
        PINScreenAuthentication.evaluateForTesting = { policy, reply in
            held.policies.append(policy)
            held.reply = reply
        }
        let screen = try layOut(PINContinuityView(kind: .lostHash, onWrongPIN: {}, onDone: {})
            .environment(\.scenePhase, .active))
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "the device owner's authentication is asked")
        XCTAssertEqual(held.policies, [.deviceOwnerAuthentication])
        KeychainService.readStatusForTesting = errSecInteractionNotAllowed   // the phone locked: the storage sealed
        held.give(true)
        let said = await settles { screen.recorder.shown.contains(Self.storageUnavailable) }
        XCTAssertTrue(said, "the line on the verification screen: \(screen.recorder.shown)")
    }

    // MARK: - neon-16: a ramped siren's start that waits to retry

    /// A ramped start's first attempt fails (iOS refuses the audio session) and its retry waits; the re-check comes in that wait:
    /// the siren starts at the ramp's quiet level, not at full volume. Red: full volume.
    func testARestartWhileARampedStartWaitsToRetryComesBackQuiet() {
        let siren = SirenPlayer()
        var now: TimeInterval = 1_000
        siren.uptimeForTesting = { now }
        siren.activationFailuresForTesting = 1
        siren.start(rampUp: true)
        defer { siren.stop() }
        XCTAssertNil(siren.startLevelForTesting, "nothing sounded yet: the retry waits")
        now += 0.1
        siren.ensureSounding()
        XCTAssertEqual(siren.startLevelForTesting, SirenPlayer.rampStartVolume, "the ramp's quiet start")
    }

    // MARK: - The end look's round (gpt6.3-astra's f5e1 to f5e11 at fb2b26f; the owner, 2026-12-15: "A")

    /// f5e1: with Require Guided Access on, the countdown started with Guided Access on; it ends during the countdown:
    /// the list warns, and follows it on, off, on and off in the same countdown. Red: no warning once the countdown ran.
    func testWithTheRequirementOnGuidedAccessEndingDuringTheCountdownIsWarnedAbout() async throws {
        let rig = makeRig()
        rig.settings.requireGuidedAccess = true
        rig.engine.simulateGuidedAccessForTesting(on: true)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown runs")
        let screen = try layOut(arming(rig))
        defer { screen.close(); rig.engine.cancelArming() }
        let warned = { ArmCheck.lines(rig.engine.armCheckInput).map(\.text).contains(ArmingView.unconfinedWarning) }
        XCTAssertFalse(warned(), "on: no warning")
        rig.engine.simulateGuidedAccessForTesting(on: false)
        XCTAssertTrue(warned(), "ended during the countdown: the warning")
        let shown = await settles { screen.recorder.shown.contains(ArmingView.unconfinedWarning) }
        XCTAssertTrue(shown, "on the countdown: \(screen.recorder.shown)")
        rig.engine.simulateGuidedAccessForTesting(on: true)
        XCTAssertFalse(warned(), "on again: none")
        rig.engine.simulateGuidedAccessForTesting(on: false)
        XCTAssertTrue(warned(), "off again: the warning")
        XCTAssertEqual(rig.engine.state, .arming, "no block: the countdown goes on")
    }

    /// The camera refused, or never asked because Guided Access was on first (astra-118-12): the countdown's list says so, and nothing under it speaks of instant
    /// capture or of clips (118U-2). Allowed, it does - a control.
    /// Red: both under "Camera access is denied".
    func testTheCountdownSpeaksOfNoCaptureWhereTheCameraIsRefused() async throws {
        for permission in [AVAuthorizationStatus.authorized, .denied, .restricted, .notDetermined] {
            let allowed = permission == .authorized
            let rig = makeRig()
            rig.camera.videoPermission = permission
            (rig.settings.responseMode, rig.settings.captureMode, rig.settings.clipAudio) = (.alert, .clip3, false)
            rig.settings.cameraReadiness = .auto
            rig.engine.simulateGuidedAccessForTesting(on: true)
            rig.engine.beginArming()
            rig.engine.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(rig.engine.state, .arming, "the countdown runs")
            XCTAssertEqual(rig.camera.videoPermission, permission, "a control: under Guided Access nothing asks")
            let screen = try layOut(arming(rig))
            defer { screen.close(); rig.engine.cancelArming() }
            func says(_ words: String) -> Bool { screen.recorder.shown.contains { $0.contains(words) } }
            let isUp = await settles { says("A power-connection change") }
            XCTAssertTrue(isUp, "a control: the advice is on the screen: \(screen.recorder.shown)")
            XCTAssertEqual(says("On a charger the camera stays warm for instant capture"), allowed, "\(permission.rawValue): \(screen.recorder.shown)")
            XCTAssertEqual(says("Clips are video only."), allowed, "\(permission.rawValue)")
            XCTAssertEqual(says("The screen stays on (black) while armed"), !allowed, "\(permission.rawValue)")
        }
    }

    /// Tonight's words, as the developer approved them (2026-12-30, "words approved"): what trips Power / Cable, and the siren's screen after a lost network, which
    /// is suspected and not known (118U-5, -43). Red: the cable alone, and "DETECTED".
    func testPowerNamesThePowerAndTheLostNetworksSirenSaysPossible() {
        XCTAssertEqual(SensorType.power.summary, "The power goes or comes back: at the cable, the charger or the wall socket.")
        XCTAssertEqual(Escalation.blackout.message, "POSSIBLE SIGNAL INTERFERENCE\nTHIS DEVICE IS PROTECTED")
        XCTAssertEqual(Escalation.flood.message, "SUSTAINED TAMPERING DETECTED\nTHIS DEVICE IS PROTECTED", "a control: that one is counted")
    }

    /// Guided Access off, the countdown's warning ends "Stay nearby.", so nothing under it says to step back; Guided Access on, it does (the first look at 1.18's
    /// pictures, 08), and asks to wait for the Calibrated card, which alone says whether the spot is a good one (118U-27). Followed off, on and off in one countdown.
    /// Red: "step away", fifteen seconds before anything is watched.
    func testTheCountdownAsksNobodyToStepAwayUnderStayNearby() async throws {
        let away = "Set the device down, step back, and wait for the Calibrated card before you leave. Don't lock it: the screen goes dark by itself."
        let nearby = "Set the device down. Don't lock it: the screen goes dark by itself."
        let rig = makeRig()
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown runs")
        let screen = try layOut(arming(rig))
        defer { screen.close(); rig.engine.cancelArming() }
        for on in [false, true, false] {
            rig.engine.simulateGuidedAccessForTesting(on: on)
            let warned = await settles { screen.recorder.shown.contains(ArmingView.unconfinedWarning) != on }
            XCTAssertTrue(warned, "a control: the warning only without Guided Access (on: \(on)): \(screen.recorder.shown)")
            let follows = await settles { screen.recorder.shown.filter { $0.hasPrefix("Set the device down") } == [on ? away : nearby] }
            XCTAssertTrue(follows, "Guided Access on: \(on): \(screen.recorder.shown)")
        }
    }

    /// The first screen with the requirement on and Guided Access off still blocks with its own notice, not the
    /// warning (f5e1's other half, as before). A guard.
    func testWithTheRequirementOnTheFirstScreenStillBlocksWithoutTheWarning() {
        let rig = makeRig()
        rig.settings.requireGuidedAccess = true
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true   // not the first arm, which lifts the requirement once
        defer { OnboardingState.hasArmedOnce = armedOnce }
        rig.engine.beginArming()
        defer { rig.engine.cancelArming() }
        XCTAssertTrue(rig.engine.armingBlockedByGuidedAccess, "blocked")
        XCTAssertFalse(ArmCheck.lines(rig.engine.armCheckInput).map(\.text).contains(ArmingView.unconfinedWarning))
    }

    /// The install as the app builds it, laid out from its root, with a PIN: what f5e2's screens need. Skips only when
    /// the build has no Keychain entitlement; any other failure to set the PIN fails the test (BACKLOG 284).
    private func rootRig() throws -> Rig {
        try KeychainTestEntitlement.require()
        XCTAssertTrue(KeychainService.setPIN("2468"), "the PIN was set")
        let rig = makeRig()
        rig.settings.gracePeriodSeconds = 0
        return rig
    }

    private func root(_ rig: Rig) -> some View {
        RootView()
            .environmentObject(rig.engine)
            .environmentObject(rig.settings)
            .environmentObject(rig.cloud)
            .environmentObject(rig.store)
            .environmentObject(CameraController())   // as the app hands its screens one (the Debug rows read it)
            .environment(\.scenePhase, .active)
    }

    /// Arms `engine` through the countdown and calibration to the armed screen, suspending while it does (an async
    /// test's wait: spinning the run loop would stall the main actor's work).
    private func arm(_ engine: MonitoringEngine) async {
        engine.beginArming()
        engine.confirmGuidedAccessAndStartGrace()
        let armed = await settles { engine.state == .armed }
        XCTAssertTrue(armed, "armed (\(engine.state))")
    }

    /// f5e2 and f5e10: the first disarm, the camera still stopping, brings up the Guided Access walkthrough over Home: the
    /// walkthrough shows its own REC badge, gone once the camera stops. Red: Home's only, behind the walkthrough.
    func testTheWalkthroughAtADisarmShowsTheRECBadgeWhileTheCameraStops() async throws {
        let rig = try rootRig()
        defer { KeychainService.wipeStalePINData() }
        let seen = OnboardingState.hasSeenGuidedAccessPrompt
        OnboardingState.hasSeenGuidedAccessPrompt = false
        defer { OnboardingState.hasSeenGuidedAccessPrompt = seen }
        let screen = try layOut(root(rig))
        defer { screen.close() }
        await arm(rig.engine)
        rig.camera.setRecordingActive(true)
        rig.engine.disarm()
        let up = await settles { screen.recorder.actions[GuidedAccessPromptView.doneAction] != nil }
        XCTAssertTrue(up, "the walkthrough is up: \(screen.recorder.shown)")
        let badge = "REC: " + GuidedAccessPromptView.badgePlace
        let shown = await settles { screen.recorder.shown.contains(badge) }
        XCTAssertTrue(shown, "the walkthrough's own badge: \(screen.recorder.shown)")
        rig.camera.setRecordingActive(false)
        let gone = await settles { !screen.recorder.shown.contains(badge) }
        XCTAssertTrue(gone, "gone with the camera: \(screen.recorder.shown)")
    }

    /// f5e2 and f5e10: an alert tapped while armed opens the log's gate at the disarm, the camera still stopping: the
    /// gate shows its own REC badge, gone once the camera stops. Red: Home's only, behind the gate.
    func testAQueuedAlertsGateAtADisarmShowsTheRECBadgeWhileTheCameraStops() async throws {
        let rig = try rootRig()
        defer { KeychainService.wipeStalePINData() }
        let seen = OnboardingState.hasSeenGuidedAccessPrompt
        OnboardingState.hasSeenGuidedAccessPrompt = true   // the walkthrough not due: the gate alone
        defer { OnboardingState.hasSeenGuidedAccessPrompt = seen }
        let screen = try layOut(root(rig))
        defer { screen.close() }
        await arm(rig.engine)
        RemotePushCoordinator.shared.onOpenEventLog?()   // an alert tapped while armed: the log, once Home is back
        rig.camera.setRecordingActive(true)
        rig.engine.disarm()
        let up = await settles { screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(up, "the log's gate is up: \(screen.recorder.shown)")
        let badge = "REC: " + HomeView.gateBadgePlace
        let shown = await settles { screen.recorder.shown.contains(badge) }
        XCTAssertTrue(shown, "the gate's own badge: \(screen.recorder.shown)")
        rig.camera.setRecordingActive(false)
        let gone = await settles { !screen.recorder.shown.contains(badge) }
        XCTAssertTrue(gone, "gone with the camera: \(screen.recorder.shown)")
    }

    /// Home laid out with Face ID unlock on and tied to the faces enrolled, iOS's answers given when the test says; its
    /// scene phase from `phase` when one is given.
    private func faceIDHome(_ held: HeldAnswer, phase: Phase? = nil) throws -> (Rig, Screen) {
        KeychainService.resetAttempts()
        let rig = makeRig()
        rig.settings.biometricUnlock = true
        BiometricBinding.canEvaluateForTesting = true
        BiometricBinding.stateForTesting = { Self.enrolled }
        BiometricBinding.protectedDataAvailableForTesting = true
        BiometricBinding.bindingReadForTesting = { (errSecSuccess, Self.enrolled) }
        PINScreenAuthentication.evaluateForTesting = { policy, reply in
            held.policies.append(policy)
            held.reply = reply
        }
        if let phase { return (rig, try layOut(PhaseHost(phase: phase, content: homeContent(rig)))) }
        return (rig, try layOut(home(rig)))
    }

    private func press(_ label: String, on screen: Screen) async {
        let offered = await settles { screen.recorder.actions[label] != nil }
        XCTAssertTrue(offered, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())")
        screen.recorder.actions[label]?()
    }

    /// f5e4: Test sensors' gate waits for Face ID; an alert tapped then retargets the gate to the log: no key is drawn
    /// through the switch, and the log's gate asks Face ID afresh; the first gate's late answer opens nothing. Three
    /// times, as a leaving gate's keys showed in some switches only (SwiftUI's timing). Red: a key drawn as the first
    /// gate left.
    func testAnAlertRetargetingAGateThatWaitsForFaceIDDrawsNoKey() async throws {
        let held = HeldAnswer()
        let (_, screen) = try faceIDHome(held)
        defer { screen.close() }
        for round in 1...3 {
            held.reply = nil
            await press(HomeView.testSensorsAction, on: screen)
            let first = await settles { held.reply != nil && screen.recorder.shown.contains(HomeView.Gate.test.prompt) }
            XCTAssertTrue(first, "\(round): Test sensors' gate waits for Face ID: \(screen.recorder.shown)")
            let firstReply = held.reply
            held.reply = nil
            RemotePushCoordinator.shared.onOpenEventLog?()   // an alert tapped
            let second = await settles { screen.recorder.shown.contains(Self.logGate) && held.reply != nil
                && screen.recorder.shown.contains(PINEntryView.biometricWaitReport) }
            XCTAssertTrue(second, "\(round): the log's gate asks Face ID afresh: \(screen.recorder.shown)")
            try await Task.sleep(for: .milliseconds(600))   // the switch's animations done
            XCTAssertFalse(screen.recorder.offeredEver.contains("PIN key 1"), "\(round): a key drawn through the switch")
            firstReply?(true)   // the first gate's late answer
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertNil(screen.recorder.actions[HomeView.eventLogBack], "\(round): the first gate's answer opens nothing")
            await press("Cancel: " + Self.logGate, on: screen)
            let closed = await settles { !screen.recorder.shown.contains(Self.logGate) }
            XCTAssertTrue(closed, "\(round): the log's gate closed")
            try await Task.sleep(for: .milliseconds(400))
        }
    }

    /// f5e11's Cancel (and f5e4's departing gate): the log's gate, waiting for Face ID, is cancelled: no key is drawn as
    /// it leaves, and a success answered after it left opens nothing then, nor at the next gate's close. A check of the
    /// behaviour, not a guard of one line: with the gate's own end of its request undone, the success still opened
    /// nothing in the simulator once the gate's screen had gone (the round's run at a29b3536).
    func testHomesGateCancelledWhileFaceIDAnswersLeavesNothingBehind() async throws {
        let held = HeldAnswer()
        let (_, screen) = try faceIDHome(held)
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        let waiting = await settles { held.reply != nil && screen.recorder.shown.contains(PINEntryView.biometricWaitReport) }
        XCTAssertTrue(waiting, "the log's gate waits for Face ID")
        let reply = held.reply
        await press("Cancel: " + Self.logGate, on: screen)
        let gone = await settles { !screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(gone, "the gate left: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(screen.recorder.offeredEver.contains("PIN key 1"), "the leaving gate drew a key")
        reply?(true)   // a success after it left
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(screen.recorder.actions[HomeView.eventLogBack], "nothing opens")
        await press(HomeView.settingsAction, on: screen)
        let settingsGate = await settles { screen.recorder.shown.contains(HomeView.Gate.settings.prompt) }
        XCTAssertTrue(settingsGate, "Settings' gate")
        await press("Cancel: " + HomeView.Gate.settings.prompt, on: screen)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(screen.recorder.actions[HomeView.eventLogBack], "no log opened by the next gate's close")
    }

    /// f5e11: the owner leaves Malinois just as Face ID recognises them at Home's log gate: the gate's close is under way
    /// when Malinois goes to the background, and Home ends what it was due to open. Nothing is open on the return. A
    /// guard: it fails when Home's background leaves the opening that was due. A success answered while Home closes a
    /// gate that is still waiting can still open the log on the return (gpt6.3-astra-f5e3, a stated limit to the
    /// release after).
    func testASuccessAsMalinoisLeavesOpensNothingOnTheReturn() async throws {
        let held = HeldAnswer()
        let phase = Phase()
        let (_, screen) = try faceIDHome(held, phase: phase)
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        let waiting = await settles { held.reply != nil && screen.recorder.shown.contains(PINEntryView.biometricWaitReport) }
        XCTAssertTrue(waiting, "the log's gate waits for Face ID")
        held.give(true)
        try await Task.sleep(for: .milliseconds(20))   // the answer reaches the gate: its close begins
        phase.value = .background
        let closed = await settles { !screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(closed, "the gate closed: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(600))
        phase.value = .active
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(screen.recorder.actions[HomeView.eventLogBack], "the log shut on the return")
    }

    /// f5e11: the owner leaves Malinois while Face ID answers at Home's log gate; Home closes the gate on the way out, and
    /// iOS's failure (it ends Face ID as the app leaves) comes during that close. On the return: no gate, no keys, the
    /// log shut. A guard: it fails when Home's background leaves the gate up.
    func testAFailureDuringHomesCloseAtTheBackgroundLeavesNoGate() async throws {
        let held = HeldAnswer()
        let phase = Phase()
        let (_, screen) = try faceIDHome(held, phase: phase)
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        let waiting = await settles { held.reply != nil && screen.recorder.shown.contains(PINEntryView.biometricWaitReport) }
        XCTAssertTrue(waiting, "the log's gate waits for Face ID")
        phase.value = .background
        try await Task.sleep(for: .milliseconds(20))   // Home's close under way
        held.give(false)
        let gone = await settles { !screen.recorder.shown.contains(Self.logGate) }
        XCTAssertTrue(gone, "Home closed the gate: \(screen.recorder.shown)")
        phase.value = .active
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(screen.recorder.shown.contains(Self.logGate), "no gate on the return")
        XCTAssertNil(screen.recorder.actions["PIN key 1"], "no keys on the return")
        XCTAssertNil(screen.recorder.actions[HomeView.eventLogBack], "the log shut on the return")
    }

    /// f5e5: the PIN reset's storage line at the largest text size on a small screen: the screen scrolls, as the one
    /// beside it does, so the line and what follows are reachable. Red: a screen that cannot scroll, the line cut short.
    func testTheResetsStorageLineScrollsAtTheLargestTextSize() async throws {
        let held = HeldAnswer()
        PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = true
        PINScreenAuthentication.evaluateForTesting = { policy, reply in
            held.policies.append(policy)
            held.reply = reply
        }
        let size = CGSize(width: 375, height: 647)
        let screen = try layOut(PINContinuityView(kind: .lostHash, onWrongPIN: {}, onDone: {})
            .environment(\.scenePhase, .active)
            .environment(\.dynamicTypeSize, .accessibility5), size: size)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "the device owner's authentication is asked")
        KeychainService.readStatusForTesting = errSecInteractionNotAllowed
        held.give(true)
        let said = await settles { screen.recorder.shown.contains(Self.storageUnavailable) }
        XCTAssertTrue(said, "the line: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        screen.host.view.layoutIfNeeded()
        let scrolls = Self.scrollViews(in: screen.window).contains { $0.contentSize.height > $0.bounds.height + 1 }
        XCTAssertTrue(scrolls, "the screen scrolls at the largest text size")
    }

    /// The scroll views under `view`.
    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        var pending: [UIView] = [view]
        while let next = pending.popLast() {
            pending.append(contentsOf: next.subviews)
            if let scroll = next as? UIScrollView, !scroll.isHidden, scroll.bounds.height > 0 { found.append(scroll) }
        }
        return found
    }

    /// f5e6: a ramped start's first attempt fails and its retry succeeds 0.4 s later; a stop and the re-check 10.3 s
    /// after the first attempt come back at the ramp's level then, counted from the first attempt. Red: counted from the
    /// retry, still quiet.
    func testARampsTimeRunsFromItsFirstAttemptThroughItsRetry() {
        let siren = SirenPlayer()
        var now: TimeInterval = 1_000
        siren.uptimeForTesting = { now }
        siren.activationFailuresForTesting = 1
        siren.start(rampUp: true)
        defer { siren.stop() }
        now = 1_000.4
        XCTAssertTrue(Item265ArmingRig.pump(until: { siren.startLevelForTesting != nil }, timeout: 3), "the retry started it")
        XCTAssertEqual(siren.startLevelForTesting, SirenPlayer.rampStartVolume, "quiet")
        now = 1_010.3
        siren.silenceForTesting()
        siren.ensureSounding()
        XCTAssertEqual(siren.startLevelForTesting ?? -1, SirenPlayer.rampLevel(afterSeconds: 10.3), accuracy: 0.0001,
                       "the ramp's level 10.3 s after it was asked for")
    }

    /// A value a nonisolated callback sets and a test reads.
    private final class OptionsBox: @unchecked Sendable {
        private let lock = NSLock()
        private var options: UNNotificationPresentationOptions?
        var value: UNNotificationPresentationOptions? {
            get { lock.withLock { options } }
            set { lock.withLock { options = newValue } }
        }
    }

    /// A notification as iOS hands one to the app's delegate.
    private static func aNotification() throws -> UNNotification {
        let content = UNMutableNotificationContent()
        content.body = "Tamper detected on your device."
        let request = UNNotificationRequest(identifier: "item276-f5e7", content: content, trigger: nil)
        let made = (UNNotification.self as AnyObject).perform(NSSelectorFromString("notificationWithRequest:date:"),
                                                              with: request, with: Date())
        return try XCTUnwrap(made?.takeUnretainedValue() as? UNNotification, "no notification made for the test")
    }

    /// f5e7: the app delegate's own answer to iOS for an alert that arrives while Malinois is open: Notification Center
    /// alone with an armed engine, and everything once disarmed. A guard: it fails when the delegate answers otherwise. And iOS
    /// asks that delegate, which the launch gives it: otherwise another device's alert is not shown while Malinois is open, and a
    /// tapped one does not lead to the Event Log (BACKLOG 290, the audit's 149).
    func testTheDelegatesOwnAnswerWhileArmedIsNotificationCenterAlone() async throws {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion] }
        await arm(phone.engine)
        let notification = try Self.aNotification()
        let delegate = AppDelegate()
        _ = delegate.application(UIApplication.shared, didFinishLaunchingWithOptions: nil)
        defer {   // the test runner's app has neither
            UNUserNotificationCenter.current().delegate = nil
            PrivacyCover.shared.stopForTesting()
        }
        XCTAssertTrue(UNUserNotificationCenter.current().delegate === delegate, "the launch has iOS ask Malinois")
        let box = OptionsBox()
        delegate.userNotificationCenter(UNUserNotificationCenter.current(), willPresent: notification) { box.value = $0 }
        let armed = await settles { box.value != nil }
        XCTAssertTrue(armed, "the delegate answered")
        XCTAssertEqual(box.value, [.list], "armed: Notification Center alone")
        phone.engine.disarm()
        box.value = nil
        delegate.userNotificationCenter(UNUserNotificationCenter.current(), willPresent: notification) { box.value = $0 }
        let disarmed = await settles { box.value != nil }
        XCTAssertTrue(disarmed, "the delegate answered")
        XCTAssertEqual(box.value, [.banner, .sound, .list], "disarmed: as any alert")
    }

    /// Whether `image` has pixels, drawn opaque, of Settings' warning colour in the light look: a dark amber, red 0.59, green
    /// 0.31, blue 0.05 (item 278's design; iOS's orange, with red 1, is hard to read on white and is not it).
    private static func hasAmberPixels(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return false }
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 200 {
            let alpha = Double(pixels[index + 3])
            let red = Double(pixels[index]) / alpha, green = Double(pixels[index + 1]) / alpha
            let blue = Double(pixels[index + 2]) / alpha
            if red > 0.5 && red < 0.7 && green > 0.24 && green < 0.4 && blue < 0.17 { return true }
        }
        return false
    }

    /// f5e8: the caption under Record audio in clips as drawn, in the light look: amber pixels when it warns, none otherwise.
    /// Red: the caption drawn grey whatever it says.
    func testTheMicrophoneCaptionIsDrawnInItsColour() throws {
        let words = "Microphone access hasn't been allowed yet, so clips have no sound."
        for warns in [true, false] {
            let renderer = ImageRenderer(content: ClipAudioCaption(text: words, warns: warns).frame(width: 300)
                .environment(\.colorScheme, .light))
            renderer.scale = 3
            let image = try XCTUnwrap(renderer.uiImage, "nothing drawn")
            XCTAssertEqual(Self.hasAmberPixels(image), warns, warns ? "the warning in amber" : "the plain caption grey")
        }
    }

    /// f5e9: each entry that says later ones are not recorded, laid out on a narrow screen, is drawn on more than two
    /// lines; another entry on one. A guard: it fails when a row is cut to one line where it is drawn.
    func testTheThreeEntriesAreDrawnWholeOnANarrowScreen() throws {
        let size = CGSize(width: 320, height: 400)
        let oneLine = try XCTUnwrap(try shownOnScreen(EventRow(event: entry("disarmed")),
                                                      in: size).frames[EventRow.summaryFrame], "the control's summary").height
        for kind in [Event.signalLossCappedKind, Event.lapsesCappedKind, Event.countdownLapsesCappedKind] {
            let frames = try shownOnScreen(EventRow(event: entry(kind)), in: size).frames
            let height = try XCTUnwrap(frames[EventRow.summaryFrame], "\(kind): no summary").height
            XCTAssertGreaterThan(height, oneLine * 2.5, "\(kind): drawn whole (one line is \(oneLine) points)")
        }
    }

    // MARK: - Helpers

    private struct Rig {
        let engine: MonitoringEngine
        let camera: FakeCamera
        let store: EventStore
        let settings: AppSettings
        let cloud: CloudExfiltrator
    }

    /// An engine on Pro with "Require Guided Access" switched off, a fake camera, and a countdown long enough to look at.
    private func makeRig() -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        let camera = FakeCamera()
        let store = EventStore()
        let cloud = CloudExfiltrator()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Rig(engine: engine, camera: camera, store: store, settings: settings, cloud: cloud)
    }

    private func home(_ rig: Rig) -> some View {
        homeContent(rig).environment(\.scenePhase, .active)
    }

    /// Home and what it reads, its scene phase left to the caller.
    private func homeContent(_ rig: Rig) -> some View {
        HomeView()
            .environmentObject(rig.engine)
            .environmentObject(rig.settings)
            .environmentObject(rig.cloud)
            .environmentObject(rig.store)
    }

    private func arming(_ rig: Rig) -> some View {
        ArmingView()
            .environmentObject(rig.engine)
            .environmentObject(rig.settings)
    }

    private func entry(_ kind: String) -> Event {
        let at = Date(timeIntervalSince1970: 1_780_000_000)
        return Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: kind)
    }

    /// The app's scene phase, set by the test.
    private final class Phase: ObservableObject {
        @Published var value: ScenePhase = .active { didSet { IOSNotices.send(value, after: oldValue) } }
    }

    private struct PhaseHost<Content: View>: View {
        @ObservedObject var phase: Phase
        let content: Content
        var body: some View { content.environment(\.scenePhase, phase.value) }
    }

    /// Waits, releasing the main actor for SwiftUI, until `condition` holds or `seconds` pass.
    private func settles(within seconds: Int = 5, _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(seconds))
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// A screen laid out in a window that stays up until `close()`, with what it reports.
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

    private func layOut<V: View>(_ view: V, size: CGSize = CGSize(width: 402, height: 874)) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }
}
