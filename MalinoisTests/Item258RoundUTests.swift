//
//  Item258RoundUTests.swift
//  MalinoisTests
//
//  BACKLOG item 258, round u (the owner, 2026-11-24: "a"; the words approved the same day: "wording approved"), from
//  gpt6.2-astra's short look at round t (its report names itself GPT-6), each finding checked by Claude. Found beside
//  t.4: with the camera not allowed (denied, or not yet asked under Guided Access), the list says nothing of Vision.
//  GPT-6-t.7: no test told a minute counted from the run's first cancel from one that slides with each cancel. Round
//  v (the owner, 2026-11-24: "b") withdrew round u's alarm changes for 1.14, and their tests with them
//  (Item258RoundVTests has the alarm's behaviour since). Written before the change, red at that commit; the tests
//  named as guards pass on both sides.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item258RoundUTests: XCTestCase {

    // MARK: - The approved words (round u's W1), written out: a test that read the app's own constant would pass a typo.

    private let cameraNotAllowedLine = "Malinois isn't allowed to use the camera, so Vision won't monitor this armed "
        + "session."
    private let cameraOffLine = "Camera is off, so Vision won't monitor this armed session. Turn Camera on in Settings "
        + "to use it."

    /// The one-time screens before an arm acknowledged, and "has armed once" set, as on a phone that has armed before
    /// (round t's setup). Put back after. Unsafe by the promise that XCTest calls `setUp`, the test and `tearDown` one
    /// after another on the main thread.
    nonisolated(unsafe) private var onboardingFlags: [Bool] = []

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem258U")
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.cancelRunKey)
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
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.cancelRunKey)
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
        let camera: FakeCamera
        let cloud: CloudExfiltrator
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
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: timing, thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.simulateGuidedAccessForTesting(on: true)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        engine.freeStorageForTesting = { 50_000_000_000 }
        engine.chargingForTesting = true
        return Rig(engine: engine, store: store, settings: settings, camera: camera, cloud: cloud)
    }

    // MARK: - Found beside GPT-6-t.4: the camera not allowed

    /// Round t's rig for the list: no countdown needed, on a charger, Guided Access on, Pro, Vision and Camera on with
    /// Instant, so that only the camera's permission decides Vision's line.
    private func makeListRig() async throws -> Rig {
        try await makeRig {
            $0.enabledSensors = [.touch, .motion, .camera, .vision]
            $0.cameraReadiness = .instant
        }
    }

    private func texts(_ rig: Rig) -> [String] { ArmCheck.lines(rig.engine.armCheckInput).map(\.text) }

    /// The camera denied: the list says Vision won't monitor. Red: no Vision line.
    func testADeniedCameraSaysVisionWontMonitor() async throws {
        let rig = try await makeListRig()
        rig.camera.videoPermission = .denied
        XCTAssertTrue(texts(rig).contains(cameraNotAllowedLine), "\(texts(rig))")
    }

    /// The camera not yet asked for, as when Guided Access was on at the ARM tap: the same line. Red: no Vision line.
    func testACameraNotYetAllowedSaysVisionWontMonitor() async throws {
        let rig = try await makeListRig()
        rig.camera.videoPermission = .notDetermined
        XCTAssertTrue(texts(rig).contains(cameraNotAllowedLine), "\(texts(rig))")
    }

    /// Guard: an allowed camera gives no such line; nor, with Camera off, does a denied one, which keeps round t's
    /// Camera-off line.
    func testAnAllowedCameraOrCameraOffGivesNoSuchLine() async throws {
        let rig = try await makeListRig()
        rig.camera.videoPermission = .authorized
        XCTAssertFalse(texts(rig).contains(cameraNotAllowedLine), "\(texts(rig))")
        rig.settings.enabledSensors = [.touch, .motion, .vision]
        rig.camera.videoPermission = .denied
        XCTAssertFalse(texts(rig).contains(cameraNotAllowedLine), "\(texts(rig))")
        XCTAssertTrue(texts(rig).contains(cameraOffLine), "\(texts(rig))")
    }

    // MARK: - GPT-6-t.7: the minute counts from the run's first cancel

    private struct Phone {
        let engine: MonitoringEngine
        let store: EventStore
    }

    /// Round t's phone (item 169's): Pro, verified for "owner", offline, disarmed on Home, the PIN set and entered
    /// recently, so ARM asks for nothing.
    private func offlinePhone() async throws -> Phone {
        try KeychainTestEntitlement.require()
        XCTAssertTrue(KeychainService.setPIN("7391"))
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let gate = CloudEnrollment(file: root.appendingPathComponent("enrollment-258u/state.json"),
                                   authenticate: { _ in true })
        let enrolled = await gate.enroll(account: "owner", resolve: { "owner" })
        XCTAssertTrue(enrolled)
        let cloud = CloudExfiltrator(enrollment: gate)
        cloud.accountIdentityForTesting = { nil }   // offline: no account answers
        cloud.saveAttemptForTesting = { _ in throw CKError(.networkUnavailable) }
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        engine.simulateGuidedAccessForTesting(on: true)
        return Phone(engine: engine, store: store)
    }

    private func cancelACountdown(_ phone: Phone) {
        XCTAssertFalse(phone.engine.armPINCheckIsDue)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming)
        phone.engine.cancelArming()
        XCTAssertEqual(phone.engine.state, .disarmed)
    }

    private func cancels(_ phone: Phone) -> [Event] {
        phone.store.events.filter { $0.stateChange == "armingCancelled" }
    }

    /// Moves each time the run keeps on disk, its last cancel and the one the other devices were told of, `seconds`
    /// back, each from where it is: the history a real run of cancels leaves (GPT-6-t.7).
    private func ageTheRun(by seconds: TimeInterval) throws {
        var run = try XCTUnwrap(UserDefaults.standard.dictionary(forKey: MonitoringEngine.cancelRunKey))
        for key in ["last", "told"] {
            let time = try XCTUnwrap(run[key] as? TimeInterval, "the run's \(key)")
            run[key] = time - seconds
        }
        UserDefaults.standard.set(run, forKey: MonitoringEngine.cancelRunKey)
    }

    /// Guard: cancels 31 and 61 seconds after the run's first make two records, the second its own, the first having
    /// been told 61 seconds before it though the last cancel was only 30. A minute that slid with each cancel, which
    /// round t's two tests could not tell from round t's, would have joined all three.
    func testTheMinuteCountsFromTheRunsFirstCancelNotItsLast() async throws {
        let phone = try await offlinePhone()
        cancelACountdown(phone)
        try markTheFirstFiveCancelsTold()   // BACKLOG 290, full-77
        try ageTheRun(by: 31)
        cancelACountdown(phone)
        XCTAssertEqual(cancels(phone).count, 1, "31 seconds after the first: on its record")
        try ageTheRun(by: 30)
        cancelACountdown(phone)
        XCTAssertEqual(cancels(phone).count, 2, "61 seconds after the first: a record of its own")
        cancelACountdown(phone)
        XCTAssertEqual(cancels(phone).count, 2, "and that one starts no new five")
    }
}
