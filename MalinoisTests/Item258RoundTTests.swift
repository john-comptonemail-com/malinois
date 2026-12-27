//
//  Item258RoundTTests.swift
//  MalinoisTests
//
//  BACKLOG item 258, round t (the owner, 2026-11-23: "a"; the words approved the same day: "wording approved, except
//  change "Vision won't watch" to "vision won't monitor""), from the full review of 1.14 (92) at 42c2924 by
//  gpt6.2-astra, Gemini 4 Neon and Mythos 5.2. Codex-1 and mythos-5 (b): with Vision on, the arming screens never say
//  when it will not monitor (Camera off, on battery with Auto, Battery saver, its frames not come up), and can say
//  "Nothing to fix." above it. Codex-4: the motion stall's entry says a few seconds whatever the outage. Codex-7:
//  Settings offers Touch a sensitivity nothing reads. W8: the Device label's caption names Home. mythos-6: a countdown
//  cancelled more than a minute after the last cancel the other devices were told of tells them nothing. mythos-7: the
//  alarm an upload's failure raises while the network looks up stands down only when the network drops and returns, and
//  a sweep's retry of an earlier armed session's record raises it. Written before the change, red at that commit; the
//  tests named as guards pass on both sides. Round v (the owner, 2026-11-24: "b") withdrew mythos-7's stand-down for
//  1.14, and its test with it (Item258RoundVTests has the alarm's behaviour since); its live-session guard stays.
//

import CloudKit
import XCTest
import SwiftUI
@testable import Malinois

@MainActor
final class Item258RoundTTests: XCTestCase {

    // MARK: - The approved words (round t's W1 to W8), written out: a test that read the app's own constants would pass
    // a typo in them (item 248's GPT-6-s.7).

    private let cameraOffLine = "Camera is off, so Vision won't monitor this armed session. Turn Camera on in Settings "
        + "to use it."
    private let onBatteryLine = "This iPhone is on battery, so Vision won't monitor until it's plugged in (Battery mode "
        + "Auto). Choose Instant to keep Vision monitoring on battery."
    private let batterySaverLine = "Battery mode is Battery saver, so Vision won't monitor. Choose Auto or Instant in "
        + "Settings to use it."
    private let framesUnavailableLine = "Vision detection isn't running on this device with the current camera setup - "
        + "there wasn't capacity for it alongside the capture. The other tripwires still run."
    private let visionCaption = "Movement seen by the camera - with Camera on, and only while the camera is warm "
        + "(Battery mode on Instant, or on Auto while plugged in)."
    private let motionStallEntry = "Motion tripwire stalled and was restarted"
    private let sensitivityCaption = "Power and Touch have no sensitivity: a cable change or any touch trips them."
    private let deviceLabelCaption = "Names this device in evidence and on your other devices' Home. Leave blank to use "
        + "the model name shown; give two devices of the same model different labels."
    private var visionLines: [String] { [cameraOffLine, onBatteryLine, batterySaverLine, framesUnavailableLine] }

    /// The one-time screens before an arm acknowledged, and "has armed once" set, as on a phone that has armed before
    /// (round s's setup): the first arm lifts the Guided Access requirement by itself (BACKLOG 68). Put back after.
    /// Unsafe by the promise that XCTest calls `setUp`, the test and `tearDown` one after another on the main thread.
    nonisolated(unsafe) private var onboardingFlags: [Bool] = []

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem258T")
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
        let entitlements: ProEntitlements
        let camera: FakeCamera
        let cloud: CloudExfiltrator
    }

    /// Round s's rig, with its camera kept: an engine whose volume, passcode and free storage are stood in so the
    /// Simulator's own leave no line, on a charger, online, a minute's countdown, Require Guided Access on and Guided
    /// Access on, the Touch and Motion tripwires unless the test says otherwise.
    private func makeRig(cloud: CloudExfiltrator = CloudExfiltrator(), status: ProEntitlements.Status = .trial,
                         configure: (AppSettings) -> Void = { _ in }) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = true
        settings.responseMode = .siren
        settings.jammingResponse = true
        settings.enabledSensors = [.touch, .motion]
        configure(settings)
        let store = EventStore()
        let entitlements = ProEntitlements(resolvedAs: status)
        let camera = FakeCamera()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.simulateGuidedAccessForTesting(on: true)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        engine.freeStorageForTesting = { 50_000_000_000 }
        engine.chargingForTesting = true
        return Rig(engine: engine, store: store, settings: settings, entitlements: entitlements, camera: camera,
                   cloud: cloud)
    }

    /// Counts the arm's alert setups as they finish.
    private final class AlertCalls {
        var setupsFinished = 0
    }

    /// Round s's verified rig: an installation verified for "account-a", iCloud's answers stood in, cross-device alerts
    /// on, so that a healthy phone has no line in the list.
    private func makeVerifiedRig(configure: (AppSettings) -> Void = { _ in }) async throws
        -> (Rig, AlertCalls, CloudEnrollment) {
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
        let rig = makeRig(cloud: cloud) {
            $0.notifyOtherDevices = true
            configure($0)
        }
        return (rig, calls, enrollment)
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    /// Spins the main run loop until `condition` holds or `timeout` passes (item 77's).
    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return condition()
    }

    /// Spins the main run loop for `seconds`: the wait a test needs when what it checks is that nothing happens.
    private func settle(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func texts(_ rig: Rig) -> [String] { ArmCheck.lines(rig.engine.armCheckInput).map(\.text) }

    private func visionLinesShown(_ rig: Rig) -> [String] { texts(rig).filter { visionLines.contains($0) } }

    // MARK: - Screens (round s's)

    private func arming(_ rig: Rig) -> some View {
        ArmingView()
            .environmentObject(rig.engine)
            .environmentObject(rig.entitlements)
            .environmentObject(rig.settings)
    }

    private func settingsScreen(_ rig: Rig) -> some View {
        SettingsView()
            .environmentObject(rig.settings).environmentObject(rig.cloud)
            .environmentObject(rig.entitlements).environmentObject(rig.engine)
            .environmentObject(rig.store).environmentObject(CameraController())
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

    /// Tall enough for every row of Settings (round m5's).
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

    // MARK: - Codex-1 and mythos-5 (b): the arm check says when Vision will not monitor

    /// Vision on with Pro, Camera off: the engine never starts Vision (`MonitoringEngine.swift:1707`), and the list says
    /// so. Red: no line.
    func testVisionWithCameraOffSaysItWontMonitor() {
        let rig = makeRig { $0.enabledSensors = [.touch, .motion, .vision]; $0.cameraReadiness = .instant }
        XCTAssertEqual(visionLinesShown(rig), [cameraOffLine], "\(texts(rig))")
        // Beside it, the alarm's whole line, last (BACKLOG 276's mythos-8; gpt6.3-astra-f4x6): Siren mode's own words, and
        // the failed send's sentence when this phone's list names an upload.
        let input = rig.engine.armCheckInput
        let upload = input.pro && input.backupOn && !input.cloudUnavailable
        let row = upload ? Item276AlarmWordsTests.sirenModeLine + " " + Item276AlarmWordsTests.failedSendSentence
                         : Item276AlarmWordsTests.sirenModeLine
        XCTAssertEqual(ArmCheck.lines(input).last, ArmCheck.Line(.grey, row, systemImage: "speaker.wave.2"), "\(texts(rig))")
    }

    /// Vision and Camera on, Battery mode Auto, on battery: the camera is not kept warm, so Vision does not monitor
    /// until the phone is plugged in; plugged in, the line goes. Red: no line.
    func testVisionOnBatteryWithAutoSaysItWontMonitorUntilPluggedIn() {
        let rig = makeRig { $0.enabledSensors = [.touch, .motion, .vision, .camera]; $0.cameraReadiness = .auto }
        rig.engine.chargingForTesting = false
        XCTAssertEqual(visionLinesShown(rig), [onBatteryLine], "\(texts(rig))")
        rig.engine.chargingForTesting = true
        XCTAssertEqual(visionLinesShown(rig), [], "on a charger, Vision monitors: \(texts(rig))")
    }

    /// Battery saver never keeps the camera warm: Vision does not monitor, charger or not. Red: no line.
    func testVisionWithBatterySaverSaysItWontMonitor() {
        let rig = makeRig { $0.enabledSensors = [.touch, .motion, .vision, .camera]; $0.cameraReadiness = .batterySaver }
        XCTAssertEqual(visionLinesShown(rig), [batterySaverLine], "\(texts(rig))")
    }

    /// Vision's frames did not come up with the camera (the camera's tap stayed inactive at the arm's warm-up): the
    /// countdown's sentence, now in the list. Red: no line.
    func testVisionWhoseFramesDidNotComeUpSaysSoInTheList() async {
        let rig = makeRig { $0.enabledSensors = [.touch, .motion, .vision, .camera]; $0.cameraReadiness = .instant }
        rig.camera.visionTapActive = false
        rig.engine.beginArming()
        let reported = await waitUntil(timeout: 3) { rig.engine.visionTapUnavailable }
        XCTAssertTrue(reported, "the arm's warm-up reports the tap that did not come up")
        XCTAssertEqual(visionLinesShown(rig), [framesUnavailableLine], "\(texts(rig))")
        rig.engine.cancelArming()
    }

    /// The first arming screen of a healthy Pro phone with Vision on and Camera off shows the line, and not "Nothing to
    /// fix.". Red: "Nothing to fix." above a Vision that will not monitor.
    func testTheArmingScreenSaysVisionWontMonitorNotNothingToFix() async throws {
        let (rig, calls, _) = try await makeVerifiedRig { $0.enabledSensors = [.touch, .motion, .vision] }
        let screen = try layOut(arming(rig))
        defer { screen.close() }
        rig.engine.beginArming()
        let setUp = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(setUp, "the arm's alert setup answered")
        let shown = await waitUntil(timeout: 5) { screen.recorder.shown.contains(self.cameraOffLine) }
        XCTAssertTrue(shown, "the line on the first arming screen: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "\(screen.recorder.shown)")
        rig.engine.cancelArming()
    }

    /// Guard: Vision off, or on and able to monitor (Instant; Auto on a charger), gives no Vision line.
    func testVisionThatWillMonitorOrIsOffHasNoLine() {
        let off = makeRig { $0.enabledSensors = [.touch, .motion]; $0.cameraReadiness = .batterySaver }
        XCTAssertEqual(visionLinesShown(off), [])
        let instant = makeRig { $0.enabledSensors = [.touch, .motion, .vision, .camera]; $0.cameraReadiness = .instant }
        instant.engine.chargingForTesting = false
        XCTAssertEqual(visionLinesShown(instant), [], "Instant monitors on battery too")
        let charging = makeRig { $0.enabledSensors = [.touch, .motion, .vision, .camera]; $0.cameraReadiness = .auto }
        XCTAssertEqual(visionLinesShown(charging), [], "Auto on a charger monitors")
    }

    /// Guard: on the free tier Vision is Pro's and does not run, which the free tier's own line covers: no Vision line.
    func testTheFreeTierHasNoVisionLine() {
        let rig = makeRig(status: .free) { $0.enabledSensors = [.touch, .motion, .vision]; $0.cameraReadiness = .instant }
        XCTAssertEqual(visionLinesShown(rig), [], "\(texts(rig))")
    }

    /// Vision's caption in Settings names the Camera switch it needs. Red: the caption named only a warm camera.
    func testVisionsCaptionNamesCamera() {
        XCTAssertEqual(SensorType.vision.summary, visionCaption)
    }

    // MARK: - Codex-4: the motion stall's entry claims no length

    /// The entry says what happened and claims no length: a stall that the restarts do not end lasts as long as it
    /// lasts. Older entries read the new words, the summary being read from the kind. Red: "a few seconds were not
    /// watched".
    func testTheMotionStallsEntryClaimsNoLength() {
        let entry = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced,
                          stateChange: "motionStalled")
        XCTAssertEqual(entry.sensorSummary, motionStallEntry)
    }

    // MARK: - Codex-7 and W8: Settings

    /// Settings offers a sensitivity for Motion, Sound and Vision, not for Touch, which trips on any contact whatever
    /// the setting, and its caption says so. Red: a Touch picker nothing reads, and the old caption.
    func testSettingsOffersNoSensitivityForTouch() async throws {
        let rig = makeRig()
        let screen = try layOut(settingsScreen(rig), height: 12_000)
        defer { screen.close() }
        try await openSettingsPage(.tripwires, in: screen.recorder)
        let shown = await waitUntil(timeout: 5) { screen.recorder.shown.contains(self.sensitivityCaption) }
        XCTAssertTrue(shown, "the caption: \(screen.recorder.shown)")
        for sensor in [SensorType.motion, .audio, .vision] {
            XCTAssertTrue(screen.recorder.shown.contains("Sensitivity: " + sensor.displayName),
                          "\(sensor.displayName)'s picker: \(screen.recorder.shown)")
        }
        XCTAssertFalse(screen.recorder.shown.contains("Sensitivity: " + SensorType.touch.displayName),
                       "no picker for Touch: \(screen.recorder.shown)")
    }

    /// The Device label's caption names Home and asks for different labels on two devices of one model (item 258's
    /// Codex-2: Home's list goes by name). Red: the old caption.
    func testTheDeviceLabelsCaptionNamesHome() async throws {
        let rig = makeRig()
        let screen = try layOut(settingsScreen(rig), height: 12_000)
        defer { screen.close() }
        try await openSettingsPage(.iCloud, in: screen.recorder)
        let shown = await waitUntil(timeout: 5) { screen.recorder.shown.contains(self.deviceLabelCaption) }
        XCTAssertTrue(shown, "the caption: \(screen.recorder.shown)")
    }

    // MARK: - mythos-6: a later cancel tells the other devices again

    private struct Phone {
        let engine: MonitoringEngine
        let store: EventStore
        let enrollment: CloudEnrollment
    }

    /// Item 169's phone: Pro, verified for "owner", offline, disarmed on Home, the PIN set and entered recently, so ARM
    /// asks for nothing.
    private func offlinePhone() async throws -> Phone {
        try KeychainTestEntitlement.require()
        XCTAssertTrue(KeychainService.setPIN("7391"))
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let gate = CloudEnrollment(file: root.appendingPathComponent("enrollment-258/state.json"), authenticate: { _ in true })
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
        return Phone(engine: engine, store: store, enrollment: gate)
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

    /// Ages the run kept on disk: its last cancel and the last the other devices were told of, `seconds` ago.
    private func ageTheRun(by seconds: TimeInterval) throws {
        var run = try XCTUnwrap(UserDefaults.standard.dictionary(forKey: MonitoringEngine.cancelRunKey))
        let then = Date().addingTimeInterval(-seconds).timeIntervalSince1970
        run["last"] = then
        run["told"] = then
        UserDefaults.standard.set(run, forKey: MonitoringEngine.cancelRunKey)
    }

    /// The owner cancels, starts the countdown again and leaves; someone cancels it more than a minute later. That
    /// cancel is a record of its own, which uploads and alerts as any cancel does. Red: it counted on the first
    /// cancel's record, and no device was told.
    func testACancelMoreThanAMinuteAfterTheLastToldIsARecordOfItsOwn() async throws {
        let phone = try await offlinePhone()
        cancelACountdown(phone)
        try ageTheRun(by: 61)
        cancelACountdown(phone)
        XCTAssertEqual(cancels(phone).count, 2, "a record of its own: \(cancels(phone).map { $0.cancelCount ?? 1 })")
    }

    /// Guard: cancels within a minute of the last the other devices were told of still count on its record (item 169's
    /// rule: repeated cancels cannot push older status entries out).
    func testACancelWithinAMinuteOfTheLastToldCountsOnItsRecord() async throws {
        let phone = try await offlinePhone()
        cancelACountdown(phone)
        try markTheFirstFiveCancelsTold()   // BACKLOG 290, full-77
        try ageTheRun(by: 30)
        cancelACountdown(phone)
        XCTAssertEqual(cancels(phone).count, 1)
        XCTAssertEqual(cancels(phone).first?.cancelCount, 2)
    }

    // MARK: - mythos-7: the alarm an upload's failure raised

    /// Item 77's rig: Pro, no Guided Access requirement, no countdown, the camera off.
    private func makeUploadRig() -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.jammingResponse = true
        settings.enabledSensors.remove(.camera)
        let store = EventStore()
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let camera = FakeCamera()
        let cloud = CloudExfiltrator()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Rig(engine: engine, store: store, settings: settings, entitlements: entitlements, camera: camera,
                   cloud: cloud)
    }

    /// Arms through grace (0 s), calibration and the review, to `.armed` (item 77's).
    private func arm(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 5),
                      "grace 0 + calibration + review should reach .armed", file: file, line: line)
    }

    /// The records the stand-in was asked to send (round u, GPT-6-t.8).
    private final class Tried {
        var ids: [UUID] = []
    }

    /// An earlier armed session's record, still waiting to upload, fails for a network reason in the five-minute
    /// check's sweep while the phone reports a network: no alarm, since nothing of this armed session failed. Red: the
    /// sweep's retry raised the full siren with no trip. Since round u it first waits for the record's try, so a sweep
    /// that left it out cannot pass for one that kept quiet (GPT-6-t.8). The launch's own sweep has tried it before the arm, so that
    /// try is forgotten first: left out while armed, the record would stay on this iPhone until the disarm (BACKLOG 290, the
    /// audit's 256).
    func testAnEarlierSessionsRecordFailingInTheSweepRaisesNoAlarm() async throws {
        let (rig, _, enrollment) = try await makeVerifiedRig {
            $0.gracePeriodSeconds = 0
            $0.enabledSensors = [.touch, .motion]
        }
        let earlier = Date().addingTimeInterval(-3600)
        var waiting = Event(startDate: earlier, endDate: earlier, triggeredSensors: [.motion], cloudSyncState: .pending)
        waiting.armedSession = UUID().uuidString   // an earlier armed session's
        enrollment.registerLocalEvent(waiting)
        rig.store.add(waiting)
        let tried = Tried()
        rig.engine.evidencePushForTesting = { event in
            tried.ids.append(event.id)
            return .init(syncState: .localOnly, metaFailureWasInterference: true)
        }
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        let armed = await waitUntil(timeout: 5) { rig.engine.state == .armed }
        XCTAssertTrue(armed, "armed")
        defer { rig.engine.disarm() }
        tried.ids.removeAll()
        rig.engine.runArmedCheck()
        let attempted = await waitUntil(timeout: 3) { tried.ids.contains(waiting.id) }
        XCTAssertTrue(attempted, "the sweep tried the earlier session's record")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotEqual(rig.engine.escalation, .blackout, "no alarm for an earlier session's record")
    }

    /// Guard: a record of this armed session that fails so raises the alarm, as before.
    func testThisSessionsRecordFailingStillRaisesTheAlarm() {
        let rig = makeUploadRig()
        rig.engine.evidencePushForTesting = { _ in .init(syncState: .localOnly, metaFailureWasInterference: true) }
        rig.engine.simulateConnectivityForTesting(online: true)
        arm(rig)
        defer { rig.engine.disarm() }
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 3), "the alarm goes up")
    }
}
