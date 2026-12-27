//
//  Item258RoundVTests.swift
//  MalinoisTests
//
//  BACKLOG item 258, round v (the owner, 2026-11-24: "b"; its words the same day: "wording approved"), after
//  gpt6.2-astra's short look at round u (its report names itself GPT-6) found new cases in what ends the upload alarm,
//  three looks in a row: for 1.14 the alarm's stand-down as in 1.13. An alarm an upload's failure raised while the phone
//  reported a network stays when a later upload goes through, until the network's return or the PIN; the network's
//  return ends the whole alert, a trip's warning and siren still timed with it. Both are limits SECURITY.md states; what
//  ends this alarm is for 1.15's design. And u.8: with the camera not allowed, the countdown's guidance no longer says
//  how Vision watches, beside the list's line that it won't. Written before the change, red at that commit (the
//  countdown's guidance reported to the tests there, its words unchanged); the test named as a guard passes on both
//  sides.
//

import AVFoundation
import CloudKit
import XCTest
import SwiftUI
@testable import Malinois

@MainActor
final class Item258RoundVTests: XCTestCase {

    /// The one-time screens before an arm acknowledged, and "has armed once" set, as on a phone that has armed before
    /// (round t's setup). Put back after. Unsafe by the promise that XCTest calls `setUp`, the test and `tearDown` one
    /// after another on the main thread.
    nonisolated(unsafe) private var onboardingFlags: [Bool] = []

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem258V")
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
        TestIsolation.tearDown()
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
        let camera: FakeCamera
    }

    /// Round t's verified rig: an installation verified for "account-a", iCloud's answers stood in, cross-device alerts
    /// on, online, Guided Access on, no countdown, Pro (the trial), Touch and Motion, Siren mode without its ramp, and
    /// the engine's timing as the test needs.
    private func makeRig(timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                         configure: (AppSettings) -> Void = { _ in }) async throws -> Rig {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { [] }
        cloud.subscriptionSaveForTesting = { _ in true }
        cloud.readSubmitForTesting = { _ in }
        cloud.readDeadlineForTesting = 0.2
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = true
        settings.responseMode = .siren
        settings.sirenRampUp = false
        settings.jammingResponse = true
        settings.notifyOtherDevices = true
        settings.enabledSensors = [.touch, .motion]
        configure(settings)
        let store = EventStore()
        let camera = FakeCamera()
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: entitlements,
                                                          timing: timing, thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.simulateGuidedAccessForTesting(on: true)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        engine.freeStorageForTesting = { 50_000_000_000 }
        engine.chargingForTesting = true
        return Rig(engine: engine, store: store, settings: settings, entitlements: entitlements, camera: camera)
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    /// What the uploads' stand-in answers.
    private final class Uploads {
        static let interference = CloudExfiltrator.ExfilOutcome(syncState: .localOnly, metaFailureWasInterference: true)
        static let through = CloudExfiltrator.ExfilOutcome(syncState: .synced, metaFailureWasInterference: nil)
        /// Held on this phone: no save tried, so no answer either way.
        static let heldHere = CloudExfiltrator.ExfilOutcome(syncState: .localOnly, metaFailureWasInterference: nil)
        var answer = Uploads.interference
    }

    /// Armed, a connection seen, then a trip whose upload fails for a network reason while the phone reports a network:
    /// the alarm, its siren sounding (its start is a task of its own).
    private func raiseTheUploadAlarm(_ rig: Rig, _ uploads: Uploads) async throws {
        rig.engine.evidencePushForTesting = { _ in uploads.answer }
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        let armed = await waitUntil(timeout: 5) { rig.engine.state == .armed }
        XCTAssertTrue(armed, "armed")
        rig.engine.runArmedCheck()   // a connection seen while armed (ADR 0100's decision 4)
        rig.engine.handleTrip(.touch)
        let loud = await waitUntil(timeout: 3) { rig.engine.escalation == .blackout }
        XCTAssertTrue(loud, "the alarm goes up")
        let sounding = await waitUntil(timeout: 2) { rig.engine.siren.isPlaying }
        XCTAssertTrue(sounding, "the alarm's siren sounds")
    }

    // MARK: - The alarm's stand-down as in 1.13

    /// Wi-Fi up and the internet gone behind it: a trip's upload fails and raises the alarm; once uploads go through
    /// again, the alarm stays, until the network drops and returns (or the PIN). Red: round u stood it down at the
    /// retry's landing.
    func testAnUploadFailuresAlarmStaysWhenALaterUploadGoesThrough() async throws {
        let rig = try await makeRig()
        let uploads = Uploads()
        try await raiseTheUploadAlarm(rig, uploads)
        defer { rig.engine.disarm() }
        uploads.answer = Uploads.through   // the internet back behind the Wi-Fi
        await rig.engine.retryPendingSync()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(rig.engine.escalation, .blackout, "a later upload that goes through does not stand it down")
        rig.engine.simulateConnectivityForTesting(online: false)
        rig.engine.simulateConnectivityForTesting(online: true)
        let down = await waitUntil(timeout: 2) { rig.engine.escalation == nil }
        XCTAssertTrue(down, "the network's return stands it down")
    }

    /// The network's return ends the whole alert at once, a trip's warning and siren still timed (three seconds here)
    /// with it. Red: round u let them run to the trip's own end.
    func testTheNetworksReturnEndsATripsWarningAtOnce() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 3
        let rig = try await makeRig(timing: timing)
        let uploads = Uploads()
        try await raiseTheUploadAlarm(rig, uploads)
        defer { rig.engine.disarm() }
        uploads.answer = Uploads.heldHere   // the retry the return starts answers nothing
        rig.engine.simulateConnectivityForTesting(online: false)
        rig.engine.simulateConnectivityForTesting(online: true)
        XCTAssertNil(rig.engine.escalation, "the network's return stands the alarm down")
        XCTAssertFalse(rig.engine.alertActive, "the trip's warning ends with it")
        XCTAssertFalse(rig.engine.siren.isPlaying, "and its siren")
    }

    // MARK: - u.8: the countdown's guidance with the camera not allowed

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

    private func layOut<V: View>(_ view: V, height: CGFloat = 874) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: height)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }

    /// The countdown's guidance as shown: it opens with Auto's sentence.
    private func guidance(_ screen: Screen) -> String? {
        screen.recorder.shown.first { $0.hasPrefix("On a charger the camera stays warm") }
    }

    /// The countdown with Vision and Camera on, Auto, and the camera as `permission` says.
    private func countdown(permission: AVAuthorizationStatus) async throws -> (Rig, Screen) {
        let rig = try await makeRig {
            $0.gracePeriodSeconds = 60
            $0.enabledSensors = [.touch, .motion, .camera, .vision]
            $0.cameraReadiness = .auto
        }
        rig.camera.videoPermission = permission
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown")
        let screen = try layOut(arming(rig))
        let shown = await waitUntil(timeout: 5) { self.guidance(screen) != nil }
        XCTAssertTrue(shown, "the countdown's guidance: \(screen.recorder.shown)")
        return (rig, screen)
    }

    /// The camera denied: the list says Vision won't monitor (round u's W1), and the guidance below it says nothing of
    /// Vision. Red: it said Vision watches through the camera while it's warm.
    func testWithTheCameraNotAllowedTheCountdownSaysNothingOfVision() async throws {
        let (rig, screen) = try await countdown(permission: .denied)
        defer { screen.close(); rig.engine.cancelArming() }
        let text = try XCTUnwrap(guidance(screen))
        XCTAssertFalse(text.contains("Vision"), text)
    }

    /// Guard: with the camera allowed, the guidance still says how Vision watches.
    func testWithTheCameraAllowedTheCountdownStillSaysHowVisionWatches() async throws {
        let (rig, screen) = try await countdown(permission: .authorized)
        defer { screen.close(); rig.engine.cancelArming() }
        let text = try XCTUnwrap(guidance(screen))
        XCTAssertTrue(text.contains("Vision detection watches through the camera only while it's warm"), text)
    }
}
