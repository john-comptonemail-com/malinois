//
//  Item276ScreensFixesBuildTests.swift
//  MalinoisTests
//
//  BACKLOG 276's feature 5, task 1's build (the owner, 2026-12-16: "a, and yes to the three choices"), from the design
//  page (docs/design/pin-answers-and-rec-badge.md at 2110a1d) with gpt6.3-astra's directions from its design follow-up
//  look (f5r1 to f5r28); Home's one-at-a-time order is task 4's. Here: a pad's own checks (the page's 2.2.2 to 2.2.6;
//  f5d2, f5d17, f5d18, f5r5, f5e3's pad part), the PIN reset's count (2.4; f5d14), the REC row at the root of every
//  screen the camera can be live behind (C′; f5d9, f5d21, f5d22, f5d28, f5r8, f5r13, f5r18), Guided Access read again
//  as calibration starts and just before the sensors start, the line's rule through calibration (f5d13), f5f5 with its
//  elapsed-time guard (f5d15, f5d24, f5d27), and the skipped re-arm notice's key read only as a stored true (the owner,
//  2026-12-16: "a"). Written before the change, red at that commit against compile-only stubs; the tests named as
//  guards pass on both sides and fail under the mutation named (f5r21). Then the Guided Access line's place on the four
//  screens, first and whole at every text size, drawn no larger than accessibility size 3 (the owner's choice,
//  2026-12-16: "a"), red first on its own. Then the round after gpt6.3-astra's end look at 98c9e36 (the owner, 2026-12-16:
//  "a"; f5b1 to f5b11, in the extension at the end): REC's row of its own above every screen's scrolling region, the
//  Calibrated card's notices in view at the large text sizes, one request for one end of Guided Access, and the checks
//  astra found missing.
//

import Combine
import LocalAuthentication
import Security
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item276ScreensFixesBuildTests: XCTestCase {

    private static let enrolled = Data("faces".utf8)
    private static let pin = "2468"
    private static let logGate = HomeView.Gate.log.prompt
    private static let logPad = "Enter PIN to view log"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276Build")
    }

    override func tearDown() {
        // XCTest's tearDown runs on the main thread, not as main-actor code (item 97).
        MainActor.assumeIsolated {
            PINScreenAuthentication.evaluateForTesting = nil
            PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = nil
            PINScreenAuthentication.guidedAccessForTesting = nil
            PINScreenAuthentication.contextForTesting = nil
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

    // MARK: - The skipped re-arm notice's saved key, read only as a stored true (the owner, 2026-12-16: "a")

    /// Preferences edited by hand to put a "yes" text, or the number 1, under the skipped re-arm notice's saved key: a
    /// launch shows no notice, as the key is read only as a stored true. The control: a stored true still shows it. Red:
    /// the text and the number read as true.
    func testAYesTextUnderTheSkippedReArmNoticesKeyBringsNoNoticeBack() {
        for edited: Any in ["yes", 1] {
            storeAlone(edited, under: MonitoringEngine.reArmSkippedNoticeKey)
            let engine = launch()
            Item265ArmingRig.pump(until: { engine.reArmSkipped }, timeout: 1)
            XCTAssertFalse(engine.reArmSkipped, "\(edited) under the key is not a stored true")
        }
        storeAlone(true, under: MonitoringEngine.reArmSkippedNoticeKey)
        let engine = launch()
        XCTAssertTrue(Item265ArmingRig.pump(until: { engine.reArmSkipped }, timeout: 3), "the control")
    }

    /// `value` alone under `key`: the key emptied first, so the value stored before cannot stand in for it (true stored
    /// over the number 1 did not show f5w8's line in the simulator).
    private func storeAlone(_ value: Any, under key: String) {
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.set(value, forKey: key)
    }

    /// An engine launched on fresh settings, the Pro check not yet answered.
    private func launch() -> MonitoringEngine {
        let settings = AppSettings(alarm: true)
        settings.requireGuidedAccess = false
        settings.enabledSensors = [.touch, .motion]
        return TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(), cloud: CloudExfiltrator(),
                                                    camera: FakeCamera(), entitlements: ProEntitlements.unresolvedForTesting(),
                                                    timing: EngineCharacterizationTests.fastTiming))
    }

    // MARK: - f5f5 with its elapsed-time guard (f5d15, f5d24, f5d27)

    /// A ramped start whose first attempt fails and whose retry comes `late` seconds after the siren was asked for, on a
    /// clock the test sets: the level it opened at, the fades it was given, and the hold its timer was set for.
    private func rampedStart(succeedingAt late: TimeInterval)
        -> (level: Float?, fades: [SirenPlayer.Fade], hold: TimeInterval?) {
        let siren = SirenPlayer()
        var now: TimeInterval = 1_000
        siren.uptimeForTesting = { now }
        siren.activationFailuresForTesting = 1
        siren.start(rampUp: true)
        defer { siren.stop() }
        now = 1_000 + late
        Item265ArmingRig.pump(until: { siren.startLevelForTesting != nil }, timeout: 3)
        return (siren.startLevelForTesting, siren.fadesForTesting, siren.rampHoldForTesting)
    }

    /// The retry that first starts a ramped siren comes late: at 15 s it opens at the ramp's level then (0.575) and rises
    /// to full over the 5 s left; at 20 s and at 23 s it opens at full volume, with no fade at all. Red: the first level,
    /// 0.15, each time, and fades of 0 and -3 seconds.
    func testARampedSirenThatFirstStartsLateOpensWhereTheRampIsAndFromTwentySecondsAtFull() {
        let at15 = rampedStart(succeedingAt: 15)
        XCTAssertEqual(at15.level ?? -1, 0.575, accuracy: 0.0001, "the ramp's level 15 s in")
        XCTAssertEqual(at15.fades, [SirenPlayer.Fade(level: 1, seconds: 5)], "to full over the 5 s left")
        for late in [20.0, 23.0] {
            let start = rampedStart(succeedingAt: late)
            XCTAssertEqual(start.level, 1, "full at \(late) s")
            XCTAssertTrue(start.fades.isEmpty, "no fade at \(late) s: \(start.fades)")
        }
    }

    /// An ordinary retry 0.4 s in opens quiet, at the first level, and holds for what is left of the ten seconds, 9.6 s,
    /// with no fade yet. A guard: it fails under astra's M1 (a fresh ten seconds at the retry, f5d24).
    func testAnOrdinaryRetryOpensQuietAndHoldsForWhatIsLeftOfTheTenSeconds() {
        let start = rampedStart(succeedingAt: 0.4)
        XCTAssertEqual(start.level, SirenPlayer.rampStartVolume, "quiet")
        XCTAssertEqual(start.hold ?? -1, 9.6, accuracy: 0.1, "the hold left")
        XCTAssertTrue(start.fades.isEmpty, "no fade yet: \(start.fades)")
    }

    // MARK: - A pad's own checks (the page's 2.2.2 to 2.2.6)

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

    /// A number a closure sets and the test reads.
    private final class Count { var value = 0 }

    /// The app's scene phase, set by the test.
    private final class Phase: ObservableObject {
        @Published var value: ScenePhase = .active
    }

    private struct PhaseHost<Content: View>: View {
        @ObservedObject var phase: Phase
        let content: Content
        var body: some View { content.environment(\.scenePhase, phase.value) }
    }

    /// The log's gate alone, with Face ID unlock on and bound (or its first read sealed), laid out in a window; its
    /// presenter leaves it up after its Cancel, as a cover that is closing does for a moment, and runs `cancelled`. With
    /// `answersForIOS` false the pad's request goes on to iOS's own call, on the context the test gave it.
    private func faceIDPad(_ held: HeldAnswer, opened: Count = Count(), phase: Phase = Phase(), sealed: Bool = false,
                           answersForIOS: Bool = true, cancelled: @escaping @MainActor () -> Void = {}) throws -> Screen {
        KeychainService.resetAttempts()
        let settings = AppSettings(alarm: true)
        settings.biometricUnlock = true
        BiometricBinding.canEvaluateForTesting = true
        BiometricBinding.stateForTesting = { Self.enrolled }
        BiometricBinding.protectedDataAvailableForTesting = !sealed
        BiometricBinding.bindingReadForTesting = { (errSecSuccess, Self.enrolled) }
        if answersForIOS {
            PINScreenAuthentication.evaluateForTesting = { policy, reply in
                held.policies.append(policy)
                held.reply = reply
            }
        }
        let pad = PINEntryView(title: Self.logGate, allowBiometrics: true, onSuccess: { opened.value += 1 },
                               onCancel: cancelled, onFailure: {})
            .environmentObject(settings)
        return try layOut(PhaseHost(phase: phase, content: pad))
    }

    private func pressCancel(on screen: Screen) {
        screen.recorder.actions["Cancel: " + Self.logGate]?()
    }

    /// The pad alone, its presenter leaving it up: its Cancel has ended the Face ID request when the presenter's Cancel
    /// runs (read inside it), and a late success then opens nothing (f5d17, the page's check 4; f5e3's pad part). Red:
    /// Cancel left the request out, and the late success opened the screen.
    func testThePadsCancelEndsItsRequestBeforeItsPresentersCancelRuns() async throws {
        let held = HeldAnswer()
        let opened = Count()
        let endedAtCancel = Count()
        endedAtCancel.value = -1
        let screen = try faceIDPad(held, opened: opened) {
            endedAtCancel.value = PINScreenAuthentication.requestsEndedForTesting
        }
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked")
        let before = PINScreenAuthentication.requestsEndedForTesting
        pressCancel(on: screen)
        XCTAssertEqual(endedAtCancel.value, before + 1, "the request had ended when the presenter's Cancel ran")
        held.give(true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(opened.value, 0, "a success after Cancel opens nothing")
    }

    /// The pad opened under Guided Access (no Face ID request), Cancel with the pad still up, then Guided Access's end and
    /// its notice 50 ms later: no request (f5d2, the page's check 5). Opened under Guided Access, so the notice's handler
    /// reaches the offer (chain 1.16a's `undo_276f5a.py` 31); `testALaterEndOfGuidedAccessStillOffers` is its control.
    /// Red: the notice made a new offer on the pad whose visit had ended.
    func testAfterCancelTheGuidedAccessNoticeMakesNoSecondRequest() async throws {
        PINScreenAuthentication.guidedAccessForTesting = true
        let held = HeldAnswer()
        let screen = try faceIDPad(held)
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(held.policies.isEmpty, "none under Guided Access: \(held.policies)")
        pressCancel(on: screen)
        try await Task.sleep(for: .milliseconds(50))
        PINScreenAuthentication.guidedAccessForTesting = false
        postGuidedAccessNotice()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(held.policies.isEmpty, "no request after Cancel: \(held.policies)")
    }

    /// A sealed first read (no offer; its one retry waiting), then Cancel, then the protected data's notice: no request
    /// (f5d2, the page's check 5, f5r15). The control first: on a pad still asking, the same notice makes its one retry.
    /// A guard: today's Cancel drops the retry; it fails with that drop and the visit's check both undone.
    func testAfterCancelTheProtectedDataNoticeMakesNoRequest() async throws {
        let controlHeld = HeldAnswer()
        let control = try faceIDPad(controlHeld, sealed: true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(controlHeld.policies.isEmpty, "a sealed read offers nothing")
        BiometricBinding.protectedDataAvailableForTesting = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let retried = await settles { controlHeld.reply != nil }
        XCTAssertTrue(retried, "the control: the notice makes the one retry")
        control.close()

        let held = HeldAnswer()
        let screen = try faceIDPad(held, sealed: true)
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(held.policies.isEmpty, "a sealed read offers nothing")
        pressCancel(on: screen)
        BiometricBinding.protectedDataAvailableForTesting = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(held.policies.isEmpty, "no request after Cancel: \(held.policies)")
    }

    /// Cancel, the pad still up, then Face ID's failure: no key is drawn on that pad (f5d18, the page's check 6, its pad
    /// part). The control first: a failure on a live visit draws the keys. Red: the keys drawn after Cancel.
    func testAfterItsCancelAFailureDrawsNoKeyOnThePad() async throws {
        let liveHeld = HeldAnswer()
        let live = try faceIDPad(liveHeld)
        let liveAsked = await settles { liveHeld.reply != nil }
        XCTAssertTrue(liveAsked, "Face ID is asked")
        liveHeld.give(false)
        let keys = await settles { live.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the control: a failure on a live visit draws the keys")
        live.close()

        let held = HeldAnswer()
        let screen = try faceIDPad(held)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked")
        pressCancel(on: screen)
        held.give(false)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(screen.recorder.offeredEver.contains("PIN key 1"), "a key drawn after Cancel")
    }

    /// The pad appears while Malinois is not active (iOS's own screen over it, or the moment of a return): no Face ID
    /// request until it is; then exactly one (the page's 2.2.3). Red: the request made at once.
    func testThePadAsksForFaceIDOnlyOnceMalinoisIsActive() async throws {
        let held = HeldAnswer()
        let phase = Phase()
        phase.value = .inactive
        let screen = try faceIDPad(held, phase: phase)
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(held.policies.isEmpty, "no request while not active: \(held.policies)")
        phase.value = .active
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "the request once active")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(held.policies.count, 1, "exactly one")
    }

    /// Malinois becoming active again asks nothing more of a pad that was not waiting to ask: with its request out (iOS's
    /// own sheet makes Malinois inactive), after a failure drew its keys, and after its Cancel (f5r5). A guard: it fails
    /// under an offer made at every activation.
    func testBecomingActiveMakesNoOfferThatWasNotWaiting() async throws {
        let held = HeldAnswer()
        let phase = Phase()
        let screen = try faceIDPad(held, phase: phase)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked")
        await leaveAndReturn(phase)
        XCTAssertEqual(held.policies.count, 1, "the request out is not replaced")
        held.give(false)
        let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the keys after the failure")
        await leaveAndReturn(phase)
        XCTAssertEqual(held.policies.count, 1, "no new request after a failure")
        pressCancel(on: screen)
        await leaveAndReturn(phase)
        XCTAssertEqual(held.policies.count, 1, "none after Cancel")
    }

    /// Malinois inactive for a moment, then active again.
    private func leaveAndReturn(_ phase: Phase) async {
        phase.value = .inactive
        try? await Task.sleep(for: .milliseconds(100))
        phase.value = .active
        try? await Task.sleep(for: .milliseconds(300))
    }

    // MARK: - The PIN reset's count (the page's 2.4; f5d14)

    /// The reset's count directly: a request begun, the permission revoked, then its success: stale, no authorization; a
    /// request begun at the new count succeeds; a stale success and a stale failure after that grant change nothing
    /// (f5d14, the page's check 13). Red: the stale success authorized.
    func testAStaleResetAnswerChangesNothing() throws {
        try KeychainTestEntitlement.require()
        let permission = PINResetPermission()
        let first = permission.count
        permission.revoke()   // "Cancel reset", the background or the screen leaving
        XCTAssertEqual(permission.authenticationFinished(success: true, count: first), .stale)
        XCTAssertFalse(permission.authorized, "no authorization from a stale answer")
        let second = permission.count
        XCTAssertEqual(permission.authenticationFinished(success: true, count: second), .authorized)
        XCTAssertTrue(permission.authorized, "the current request's success authorizes")
        XCTAssertEqual(permission.authenticationFinished(success: true, count: first), .stale)
        XCTAssertEqual(permission.authenticationFinished(success: false, count: first), .stale)
        XCTAssertTrue(permission.authorized, "the newer grant stands")
    }

    /// On the reset's screen (a PIN that cannot be read): the device owner's request out, Malinois to the background and
    /// back, then that request's late success, the PIN's storage sealed meanwhile: no storage line, which a success
    /// applied would show (f5d14's screen part). A guard: the screen's own request check drops it today; it fails with
    /// that check and the reset's count both undone.
    func testALateResetSuccessAfterTheBackgroundShowsNothing() async throws {
        let held = HeldAnswer()
        PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = true
        PINScreenAuthentication.evaluateForTesting = { policy, reply in
            held.policies.append(policy)
            held.reply = reply
        }
        let phase = Phase()
        let screen = try layOut(PhaseHost(phase: phase,
                                          content: PINContinuityView(kind: .lostHash, onWrongPIN: {}, onDone: {})))
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "the device owner's authentication is asked")
        let late = held.reply
        phase.value = .background
        try await Task.sleep(for: .milliseconds(100))
        phase.value = .active
        try await Task.sleep(for: .milliseconds(100))
        KeychainService.readStatusForTesting = errSecInteractionNotAllowed
        late?(true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(screen.recorder.shown.contains(PINContinuityView.storageUnavailableLine),
                       "a late answer applied: \(screen.recorder.shown)")
    }

    // MARK: - C′: the REC row at the root of every screen the camera can be live behind

    /// The row `place` names on `screen`: there while the camera's signal is on, gone when it is off, back when it is on
    /// again, the screen staying as it was (f5d22: each row by its place).
    private func assertTheRowFollows(_ place: String, _ camera: FakeCamera, on screen: Screen,
                                     file: StaticString = #filePath, line: UInt = #line) async {
        let row = "REC: " + place
        camera.setRecordingActive(true)
        let on = await settles { screen.recorder.shown.contains(row) }
        XCTAssertTrue(on, "\(row): \(screen.recorder.shown)", file: file, line: line)
        camera.setRecordingActive(false)
        let off = await settles { !screen.recorder.shown.contains(row) }
        XCTAssertTrue(off, "\(row) gone with the camera", file: file, line: line)
        camera.setRecordingActive(true)
        let again = await settles { screen.recorder.shown.contains(row) }
        XCTAssertTrue(again, "\(row) back with the camera", file: file, line: line)
    }

    /// Home's navigation stack carries one row over Home and every screen pushed on it: on Home, then on the Event Log
    /// opened through its gate, the camera's signal on, off and on again on the log, which stays open (C′; f5d9, the
    /// page's checks 14 and 16). Red: no row of the stack's own.
    func testHomesStackShowsItsRowOverHomeAndTheEventLog() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeRig()
        let screen = try layOut(home(rig))
        defer { screen.close() }
        await assertTheRowFollows(HomeView.stackBadgePlace, rig.camera, on: screen)
        await press(HomeView.eventLogAction, on: screen)
        await submit(Self.pin, on: screen)
        let open = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        XCTAssertTrue(open, "the log is open: \(screen.recorder.actions.keys.sorted())")
        await assertTheRowFollows(HomeView.stackBadgePlace, rig.camera, on: screen)
        XCTAssertNotNil(screen.recorder.actions[HomeView.eventLogBack], "still on the log")
    }

    /// Settings has its own row (C′). Red: none.
    func testSettingsShowsItsOwnRow() async throws {
        let rig = makeRig()
        let screen = try layOut(settingsScreen(rig))
        defer { screen.close() }
        await assertTheRowFollows(SettingsView.badgePlace, rig.camera, on: screen)
    }

    /// Test Sensors' row reads the engine's camera, which production shares with the screen (f5d21): the test drives it
    /// there. Red: the screen's own badge read another camera object, which never came on.
    func testTestSensorsRowFollowsTheEnginesCamera() async throws {
        let rig = makeRig()
        let screen = try layOut(DryRunView().environmentObject(rig.engine).environmentObject(rig.settings)
            .environmentObject(rig.entitlements).environmentObject(CameraController()))
        defer { screen.close() }
        await assertTheRowFollows(DryRunView.badgePlace, rig.camera, on: screen)
    }

    /// Change PIN has one row through both its steps: the current PIN's pad, then the new PIN's setup (C′; f5r18). Red:
    /// none.
    func testChangePINShowsItsRowThroughBothSteps() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeRig()
        let screen = try layOut(ChangePINView().environmentObject(rig.engine).environmentObject(rig.settings))
        defer { screen.close() }
        await assertTheRowFollows(ChangePINView.badgePlace, rig.camera, on: screen)
        await submit(Self.pin, on: screen)
        let setNew = await settles { !screen.recorder.shown.contains("Enter current PIN") }
        XCTAssertTrue(setNew, "the new PIN's step: \(screen.recorder.shown)")
        await assertTheRowFollows(ChangePINView.badgePlace, rig.camera, on: screen)
    }

    /// A set-aside log's Delete PIN pad, over everything, has its own row (C′). Red: none.
    func testTheDeletePINPadShowsItsOwnRow() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeRig()
        let log = try aSetAsideLog(in: rig.store)
        let screen = try layOut(NavigationStack { SetAsideLogView(log: SetAsideLog(url: log)) }
            .environmentObject(rig.store).environmentObject(rig.engine).environmentObject(rig.entitlements)
            .environmentObject(rig.settings).environment(\.scenePhase, .active))
        defer { screen.close() }
        await press(SetAsideLogWords.deleteButton, on: screen)
        let pad = await settles { screen.recorder.shown.contains(SetAsideLogWords.deletePINTitle) }
        XCTAssertTrue(pad, "the Delete PIN pad: \(screen.recorder.shown)")
        await assertTheRowFollows(SetAsideLogView.deletePadBadgePlace, rig.camera, on: screen)
    }

    /// The first run's screens before any PIN, laid out alone with the root's signal or the engine: Welcome, the Verify
    /// step and the trial welcome, each its own row (C′; f5d28, f5r13). Red: none.
    func testTheFirstRunsScreensShowTheirOwnRows() async throws {
        let rig = makeRig()
        let signal = rig.camera.isRecordingActivePublisher
        let welcome = try layOut(WelcomeView(onSeeItWork: {}, onSetAPIN: {}).environment(\.recordingSignal, signal))
        await assertTheRowFollows(WelcomeView.badgePlace, rig.camera, on: welcome)
        welcome.close()
        let verify = try layOut(FirstRunVerificationView(onDone: {}).environmentObject(rig.engine)
            .environmentObject(rig.cloud).environmentObject(rig.settings).environment(\.recordingSignal, signal))
        await assertTheRowFollows(FirstRunVerificationView.badgePlace, rig.camera, on: verify)
        verify.close()
        let trial = try layOut(TrialWelcomeView(onDismiss: {}).environmentObject(rig.entitlements)
            .environment(\.recordingSignal, signal))
        defer { trial.close() }
        await assertTheRowFollows(TrialWelcomeView.badgePlace, rig.camera, on: trial)
    }

    /// From the app's root, with no PIN yet: Welcome's row from the root's signal, Welcome's "See it work" with Test
    /// Sensors' row, and after "Set a PIN" the setup's own row (C′; f5d28, f5r18: both of Test Sensors' entries). Red:
    /// none.
    func testFromTheRootWelcomeItsTestAndThePINSetupEachShowTheirRow() async throws {
        KeychainService.wipeStalePINData()
        try KeychainTestEntitlement.require()
        UserDefaults.standard.removeObject(forKey: "com.malinois.setupCompleted")   // KeychainService's setup flag
        let rig = makeRig()
        let screen = try layOut(root(rig))
        defer { screen.close() }
        await assertTheRowFollows(WelcomeView.badgePlace, rig.camera, on: screen)
        await press(Welcome.seeItWork, on: screen)
        await assertTheRowFollows(DryRunView.badgePlace, rig.camera, on: screen)
        screen.host.dismiss(animated: false)
        let closed = await settles { !screen.recorder.shown.contains("REC: " + DryRunView.badgePlace) }
        XCTAssertTrue(closed, "Test Sensors closed: \(screen.recorder.shown)")
        await press(Welcome.setAPIN, on: screen)
        await assertTheRowFollows(PINSetupView.badgePlace, rig.camera, on: screen)
    }

    /// Each row of a screen with a navigation bar sits above the bar, the screen's title, Done and Share
    /// included, inside the window, at the standard and the largest text size, with the system's safe areas (f5r8, f5r18;
    /// the page's check 15): Home's stack with the Event Log open, Settings and Test Sensors. Red: no
    /// such rows.
    func testEachRowIsAboveItsScreensNavigationBar() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        for size in [DynamicTypeSize.large, .accessibility5] {
            let rig = makeRig()
            rig.camera.setRecordingActive(true)
            let home = try layOut(self.home(rig).environment(\.dynamicTypeSize, size), safeAreas: true)
            await press(HomeView.eventLogAction, on: home)
            await submit(Self.pin, on: home)
            let open = await settles { home.recorder.actions[HomeView.eventLogBack] != nil }
            XCTAssertTrue(open, "the log is open")
            try await assertAboveTheBar(HomeView.stackBadgePlace, on: home, size)
            home.close()
            let settings = try layOut(settingsScreen(rig).environment(\.dynamicTypeSize, size), safeAreas: true)
            try await assertAboveTheBar(SettingsView.badgePlace, on: settings, size)
            settings.close()
            let test = try layOut(DryRunView().environmentObject(rig.engine).environmentObject(rig.settings)
                .environmentObject(rig.entitlements).environmentObject(CameraController())
                .environment(\.dynamicTypeSize, size), safeAreas: true)
            try await assertAboveTheBar(DryRunView.badgePlace, on: test, size)
            test.close()
        }
    }

    /// The row `place` names is inside the window and above every navigation bar on `screen`.
    private func assertAboveTheBar(_ place: String, on screen: Screen, _ size: DynamicTypeSize,
                                   file: StaticString = #filePath, line: UInt = #line) async throws {
        let row = "REC: " + place
        let shown = await settles { screen.recorder.shown.contains(row) }
        XCTAssertTrue(shown, "\(row) at \(size): \(screen.recorder.shown)", file: file, line: line)
        try await Task.sleep(for: .milliseconds(400))
        screen.host.view.layoutIfNeeded()
        let frame = try XCTUnwrap(screen.recorder.frames[row], "\(row) at \(size): not placed", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, -0.5, "\(row) at \(size): inside the window", file: file, line: line)
        let bars = Self.navigationBars(in: screen.window)
        XCTAssertFalse(bars.isEmpty, "\(place) at \(size): no navigation bar found", file: file, line: line)
        for bar in bars {
            XCTAssertLessThanOrEqual(frame.maxY, bar.minY + 0.5, "\(row) at \(size): \(frame) over the bar \(bar)",
                                     file: file, line: line)
        }
    }

    /// The navigation bars on screen in `window`, in its coordinates.
    private static func navigationBars(in window: UIWindow) -> [CGRect] {
        var found: [CGRect] = []
        var pending: [UIView] = [window]
        while let next = pending.popLast() {
            pending.append(contentsOf: next.subviews)
            if let bar = next as? UINavigationBar, !bar.isHidden, bar.alpha > 0.01, bar.bounds.height > 0 {
                found.append(bar.convert(bar.bounds, to: window))
            }
        }
        return found
    }

    // MARK: - Guided Access read again in calibration, and the line's rule through it (f5d13)

    /// An engine on Pro with the requirement on, not the first arm, a one-second countdown and a calibration long enough
    /// to act in.
    private func requirementOnRig() -> Rig {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 1.5
        timing.calibrationReview = 10
        let rig = makeRig(timing: timing)
        rig.settings.requireGuidedAccess = true
        rig.settings.gracePeriodSeconds = 1
        return rig
    }

    private func warned(_ rig: Rig) -> Bool {
        ArmCheck.lines(rig.engine.armCheckInput).map(\.text).contains(ArmingView.unconfinedWarning)
    }

    /// Guided Access on at the countdown's start; iOS's answer turns off during the countdown, its notice not handled:
    /// entering calibration reads it, and the line's rule holds through calibration (the page's 4.1 and 4.4, check 19).
    /// Red: no read as calibration starts, and a rule for the countdown alone.
    func testEnteringCalibrationReadsGuidedAccessAndTheLinesRuleHoldsThere() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true   // not the first arm, which lifts the requirement once
        defer { OnboardingState.hasArmedOnce = armedOnce }
        let rig = requirementOnRig()
        rig.engine.simulateGuidedAccessForTesting(on: true)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown runs")
        defer { rig.engine.disarm() }
        rig.engine.setGuidedAccessAnswerForTesting(on: false)
        let calibrating = await settles { rig.engine.state == .calibrating }
        XCTAssertTrue(calibrating, "calibration (\(rig.engine.state))")
        XCTAssertFalse(rig.engine.guidedAccessEnabled, "read as calibration starts")
        XCTAssertTrue(warned(rig), "the line's rule holds in calibration")
    }

    /// Guided Access turned off during calibration (its notice handled), then on again just before the sensors start,
    /// its notice not handled: read again as the sensors start, before the card (the page's 4.4, check 19). Red: no read
    /// there; the card came with the line.
    func testGuidedAccessIsReadAgainJustBeforeTheSensorsStart() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        let rig = requirementOnRig()
        rig.engine.simulateGuidedAccessForTesting(on: true)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        defer { rig.engine.disarm() }
        let calibrating = await settles { rig.engine.state == .calibrating }
        XCTAssertTrue(calibrating, "calibration (\(rig.engine.state))")
        rig.engine.simulateGuidedAccessForTesting(on: false)
        rig.engine.setGuidedAccessAnswerForTesting(on: true)
        let card = await settles { rig.engine.showingCalibrationReview }
        XCTAssertTrue(card, "the card")
        XCTAssertTrue(rig.engine.guidedAccessEnabled, "read again just before the sensors start")
        XCTAssertFalse(warned(rig), "on: no line")
    }

    // MARK: - The Guided Access line's place: first, whole, at the largest text on the smallest phone (the owner's choice)

    /// The smallest phone the app supports, below its status bar (item 82's short screen).
    private static let small = CGSize(width: 375, height: 647)

    private func arming(_ rig: Rig) -> some View {
        ArmingView()
            .environmentObject(rig.engine)
            .environmentObject(rig.entitlements)
            .environmentObject(rig.settings)
    }

    /// The two text sizes each screen is checked at: the standard and the largest.
    private static let sizes: [DynamicTypeSize] = [.large, .accessibility5]

    /// `view` laid out on the smallest phone at each of the two sizes, the screen reported as recorded.
    private func layOutAtBothSizes<V: View>(_ view: V) throws -> [(DynamicTypeSize, Screen)] {
        try Self.sizes.map { size in
            (size, try layOut(view.environment(\.isSceneCaptured, true).environment(\.dynamicTypeSize, size),
                              size: Self.small))
        }
    }

    /// On each of `screens`, the line `place` names is shown, first and whole.
    private func assertTheLineIsFirstAndWhole(_ place: String, on screens: [(DynamicTypeSize, Screen)],
                                              file: StaticString = #filePath, line: UInt = #line) async throws {
        for (size, screen) in screens {
            try await assertTheLineIsFirstAndWhole(place, on: screen, at: size, file: file, line: line)
        }
    }

    /// The line `place` names on `screen`: shown, under REC and the screen-recording line, and whole inside the
    /// smallest phone's screen at `size` (f5r9 to f5r11, f5r19: each screen's line by its place).
    private func assertTheLineIsFirstAndWhole(_ place: String, on screen: Screen, at size: DynamicTypeSize,
                                              file: StaticString = #filePath, line: UInt = #line) async throws {
        let fact = ArmingWarnings.lineReport(place)
        let shown = await settles { screen.recorder.shown.contains(fact) }
        XCTAssertTrue(shown, "\(fact) at \(size): \(screen.recorder.shown)", file: file, line: line)
        try await Task.sleep(for: .milliseconds(400))
        screen.host.view.layoutIfNeeded()
        let words = try XCTUnwrap(screen.recorder.frames[fact], "\(fact): not placed", file: file, line: line)
        let capture = try XCTUnwrap(screen.recorder.frames[ScreenCapture.line], "the screen-recording line", file: file,
                                    line: line)
        let rec = try XCTUnwrap(screen.recorder.frames["REC"], "REC", file: file, line: line)
        XCTAssertGreaterThanOrEqual(capture.minY, rec.maxY - 0.5, "the recording line under REC", file: file, line: line)
        XCTAssertGreaterThanOrEqual(words.minY, capture.maxY - 0.5, "\(place) at \(size): under the recording line",
                                    file: file, line: line)
        XCTAssertGreaterThanOrEqual(words.minY, -0.5, "\(place) at \(size): its top inside the screen", file: file,
                                    line: line)
        XCTAssertLessThanOrEqual(words.maxY, Self.small.height + 0.5,
                                 "\(place) at \(size): its end inside the screen: \(words)", file: file, line: line)
    }

    /// The requirement on, Guided Access on at the countdown's start and turned off in calibration: on "Calibrating
    /// sensors…" the line comes first, under REC and the screen-recording line, whole on the smallest phone at the
    /// standard and the largest text; on: gone; off: back; then the same on the Calibrated card, whose press is still a Touch trip (the
    /// page's 4.2, check 17; f5r9). The screens are laid out once calibration has begun: a test's recorder keeps the last
    /// place each text reported, and the countdown's own screen-recording line, going, could report after calibration's
    /// and stay recorded (BACKLOG 286, task 4). Red: no line on either screen.
    func testCalibrationAndTheCardShowTheLineFirstAndWholeAtTheLargestText() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 4
        timing.calibrationReview = 30
        let rig = makeRig(timing: timing)
        rig.settings.requireGuidedAccess = true
        rig.settings.gracePeriodSeconds = 1
        rig.camera.setRecordingActive(true)
        rig.engine.simulateGuidedAccessForTesting(on: true)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        defer { rig.engine.disarm() }
        let calibrating = await settles { rig.engine.state == .calibrating }
        XCTAssertTrue(calibrating, "calibration (\(rig.engine.state))")
        let screens = try layOutAtBothSizes(arming(rig))
        defer { screens.forEach { $0.1.close() } }
        rig.engine.simulateGuidedAccessForTesting(on: false)
        try await assertTheLineIsFirstAndWhole(ArmingWarnings.calibrationPlace, on: screens)
        let fact = ArmingWarnings.lineReport(ArmingWarnings.calibrationPlace)
        rig.engine.simulateGuidedAccessForTesting(on: true)
        let gone = await settles { screens.allSatisfy { !$0.1.recorder.shown.contains(fact) } }
        XCTAssertTrue(gone, "on: gone")
        rig.engine.simulateGuidedAccessForTesting(on: false)
        let back = await settles { screens.allSatisfy { $0.1.recorder.shown.contains(fact) } }
        XCTAssertTrue(back, "off: back")
        let card = await settles(within: 8) { rig.engine.showingCalibrationReview }
        XCTAssertTrue(card, "the card")
        try await assertTheLineIsFirstAndWhole(ArmingWarnings.cardPlace, on: screens)
        for (size, screen) in screens {
            XCTAssertTrue(screen.recorder.shown.contains("Touch tripwire"), "the card's press is a Touch trip at \(size)")
        }
    }

    /// An automatic re-arm's stop pad, Guided Access off: the line in the pad's own region at its top, under REC and the
    /// screen-recording line, whole on the smallest phone at the standard and the largest text; the pad below it, its
    /// keys reached by scrolling, Cancel there (the page's 4.3, check 18; f5r10). Red: no line on the pad.
    func testTheStopPadShowsTheLineAtItsTopWithItsKeysReachableBelow() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeRig()   // "Require Guided Access" off: every arm without it is warned, as the automatic re-arm is
        rig.camera.setRecordingActive(true)
        rig.engine.simulateGuidedAccessForTesting(on: false)
        for (size, screen) in try layOutAtBothSizes(RecoveryCancelPINView(onDone: {}).environmentObject(rig.engine)
            .environmentObject(rig.settings)) {
            try await assertTheStopPadsKeysAreBelowItsLine(on: screen, at: size)
            screen.close()
        }
    }

    /// On the stop pad at `size`: the line first and whole, and the pad below it, its keys reached by scrolling.
    private func assertTheStopPadsKeysAreBelowItsLine(on screen: Screen, at size: DynamicTypeSize) async throws {
        try await assertTheLineIsFirstAndWhole(ArmingWarnings.stopPadPlace, on: screen, at: size)
        let words = try XCTUnwrap(screen.recorder.frames[ArmingWarnings.lineReport(ArmingWarnings.stopPadPlace)])
        let pad = try XCTUnwrap(Self.scrollViews(in: screen.window).first { $0.convert($0.bounds, to: screen.window).minY
            >= words.maxY - 0.5 }, "the pad's own scrolling region below the line")
        let region = pad.convert(pad.bounds, to: screen.window)
        XCTAssertGreaterThanOrEqual(region.height, 72, "room for a row of keys at \(size): \(region)")
        XCTAssertTrue(pad.isScrollEnabled, "the pad scrolls")
        // Each row is reached by scrolling: the last row's key, brought to the region's top, fits whole in it.
        let key = try XCTUnwrap(screen.recorder.frames["PIN key 0"], "the last row's key")
        let most = max(0, pad.contentSize.height - pad.bounds.height + pad.adjustedContentInset.bottom)
        let offset = min(most, max(0, pad.contentOffset.y + key.minY - region.minY))
        pad.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
        screen.host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let last = try XCTUnwrap(screen.recorder.frames["PIN key 0"], "the last row's key")
        XCTAssertTrue(region.insetBy(dx: -0.5, dy: -0.5).contains(last),
                      "the last row in reach at \(size): \(last) in \(region)")
        XCTAssertNotNil(screen.recorder.actions["Cancel: Enter PIN to stop re-arming"], "Cancel at \(size)")
    }

    /// The countdown: the line at its top, out of the list below, whole on the smallest phone at the standard and the
    /// largest text with REC and the screen-recording line, following off, on and off; the list says it no more (f5r11; the page's check
    /// 20). Red: the line in the list, below the screen.
    func testTheCountdownShowsTheLineAtItsTopAndFollowsIt() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        let rig = makeRig()
        rig.settings.requireGuidedAccess = true
        rig.camera.setRecordingActive(true)
        rig.engine.simulateGuidedAccessForTesting(on: true)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        defer { rig.engine.cancelArming() }
        let screens = try layOutAtBothSizes(arming(rig))
        defer { screens.forEach { $0.1.close() } }
        rig.engine.simulateGuidedAccessForTesting(on: false)
        try await assertTheLineIsFirstAndWhole(ArmingWarnings.countdownPlace, on: screens)
        for (size, screen) in screens {
            XCTAssertEqual(screen.recorder.shown.filter { $0 == ArmingView.unconfinedWarning }.count, 1,
                           "said once at \(size), at the top")
        }
        let fact = ArmingWarnings.lineReport(ArmingWarnings.countdownPlace)
        rig.engine.simulateGuidedAccessForTesting(on: true)
        let gone = await settles { screens.allSatisfy { !$0.1.recorder.shown.contains(fact) } }
        XCTAssertTrue(gone, "on: gone")
        rig.engine.simulateGuidedAccessForTesting(on: false)
        let back = await settles { screens.allSatisfy { $0.1.recorder.shown.contains(fact) } }
        XCTAssertTrue(back, "off: back")
        XCTAssertEqual(rig.engine.state, .arming, "the countdown runs")
    }

    /// A pad whose keys show (Face ID failed), its presenter leaving it up after its Cancel: the keys go with the visit
    /// (2.2.2). A guard: it fails when the keys do not check the visit.
    func testAfterItsCancelThePadsKeysGo() async throws {
        let held = HeldAnswer()
        let screen = try faceIDPad(held)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked")
        held.give(false)
        let keys = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the keys after the failure")
        pressCancel(on: screen)
        let gone = await settles { screen.recorder.actions["PIN key 1"] == nil }
        XCTAssertTrue(gone, "no keys once the visit has ended")
    }

    // MARK: - Guards: the entries drawn whole (f5d25, f5r20) and the reset screen's scrolling (f5d26)

    /// The three entries that say later ones are not recorded, on a screen narrow enough that each needs more than three
    /// lines: each drawn as tall as the same words, in the same font, with no line limit, at the row's measured width,
    /// within a display pixel (the page's check 23). A guard: it fails under astra's M3 (three lines).
    func testTheThreeEntriesAreDrawnWholeWhereTheyNeedMoreThanThreeLines() throws {
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let size = CGSize(width: 220, height: 800)
        let oneLine = UIFont.preferredFont(forTextStyle: .caption1).lineHeight
        for kind in [Event.signalLossCappedKind, Event.lapsesCappedKind, Event.countdownLapsesCappedKind] {
            let event = entry(kind)
            let frames = try shownOnScreen(EventRow(event: event).environmentObject(entitlements), in: size).frames
            let drawn = try XCTUnwrap(frames[EventRow.summaryFrame], "\(kind): no summary")
            let whole = UIHostingController(rootView: Text(event.sensorSummary).font(.caption)
                .fixedSize(horizontal: false, vertical: true))
                .sizeThatFits(in: CGSize(width: drawn.width, height: .greatestFiniteMagnitude)).height
            XCTAssertGreaterThan(whole, oneLine * 3.5, "\(kind): more than three lines at \(drawn.width) points")
            XCTAssertEqual(drawn.height, whole, accuracy: 1.0 / 3, "\(kind): drawn whole")
        }
    }

    /// The PIN reset's screen at the largest text size on the small screen, its storage line showing: its scroll view
    /// scrolls, with scrolling and its pan both on, and scrolling to the end brings the whole line into view (the page's
    /// check 24). A guard: it fails under astra's M4 (scrolling turned off).
    func testTheResetScreenScrollsToItsWholeLineAtTheLargestTextSize() async throws {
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
        let said = await settles { screen.recorder.shown.contains(PINContinuityView.storageUnavailableLine) }
        XCTAssertTrue(said, "the line: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        screen.host.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(Self.scrollViews(in: screen.window).first { $0.contentSize.height > $0.bounds.height + 1 },
                                   "a scroll view taller than its room")
        XCTAssertTrue(scroll.isScrollEnabled, "scrolling on")
        XCTAssertTrue(scroll.panGestureRecognizer.isEnabled, "its pan on")
        let end = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
        screen.host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let line = try XCTUnwrap(screen.recorder.frames[PINContinuityView.storageUnavailableLine], "the line's place")
        XCTAssertGreaterThanOrEqual(line.minY, -0.5, "the line's top in view: \(line)")
        XCTAssertLessThanOrEqual(line.maxY, size.height + 0.5, "the line's end in view: \(line)")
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

    // MARK: - Helpers

    private struct Rig {
        let engine: MonitoringEngine
        let camera: FakeCamera
        let store: EventStore
        let settings: AppSettings
        let cloud: CloudExfiltrator
        let entitlements: ProEntitlements
    }

    /// An engine on Pro with "Require Guided Access" switched off, a fake camera, and a countdown long enough to look at.
    private func makeRig(timing: EngineTiming = EngineCharacterizationTests.fastTiming) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        let camera = FakeCamera()
        let store = EventStore()
        let cloud = CloudExfiltrator()
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: entitlements, timing: timing))
        return Rig(engine: engine, camera: camera, store: store, settings: settings, cloud: cloud,
                   entitlements: entitlements)
    }

    private func home(_ rig: Rig) -> some View {
        HomeView()
            .environmentObject(rig.engine)
            .environmentObject(rig.settings)
            .environmentObject(rig.cloud)
            .environmentObject(rig.store)
            .environmentObject(rig.entitlements)
            .environment(\.scenePhase, .active)
    }

    private func settingsScreen(_ rig: Rig) -> some View {
        SettingsView()
            .environmentObject(rig.settings).environmentObject(rig.cloud)
            .environmentObject(rig.entitlements).environmentObject(rig.engine)
            .environmentObject(rig.store).environmentObject(CameraController())   // the Debug rows read the log
    }

    private func root(_ rig: Rig) -> some View {
        RootView()
            .environmentObject(rig.engine)
            .environmentObject(rig.settings)
            .environmentObject(rig.cloud)
            .environmentObject(rig.store)
            .environmentObject(rig.entitlements)
            .environmentObject(CameraController())   // as the app hands its screens one (the Debug rows read it)
            .environment(\.scenePhase, .active)
    }

    /// Sets the PIN. Skips only when the build has no Keychain entitlement; any other failure to set it fails the test
    /// (BACKLOG 284).
    private func usePIN() throws {
        try KeychainTestEntitlement.require()
        XCTAssertTrue(KeychainService.setPIN(Self.pin), "the PIN was set")
        KeychainService.removeLastEntryForTesting()
    }

    /// A set-aside log in `store`'s folder, one entry long, as the Event Log lists it.
    private func aSetAsideLog(in store: EventStore) throws -> URL {
        store.drainIOForTesting()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let log = root.appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode([entry("disarmed")]).write(to: log)
        store.refreshSetAsideLogs()
        return log
    }

    private func entry(_ kind: String) -> Event {
        let at = Date(timeIntervalSince1970: 1_780_000_000)
        return Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: kind)
    }

    /// Types `pin` on the pad up, then ✓ if the pad asks for it.
    private func submit(_ pin: String, on screen: Screen) async {
        for digit in pin.map(String.init) { await press("PIN key " + digit, on: screen) }
        if screen.recorder.actions["PIN key ✓"] != nil { await press("PIN key ✓", on: screen) }
    }

    /// Presses the key or button `label` names on the laid-out screen, once it is offered.
    private func press(_ label: String, on screen: Screen, file: StaticString = #filePath, line: UInt = #line) async {
        let up = await settles { screen.recorder.actions[label] != nil }
        XCTAssertTrue(up, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())", file: file, line: line)
        screen.recorder.actions[label]?()
        try? await Task.sleep(for: .milliseconds(50))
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

    /// `view` in a window of `size`, at the origin; without the system's safe areas unless `safeAreas` (the bars' test).
    private func layOut<V: View>(_ view: V, size: CGSize = CGSize(width: 402, height: 874),
                                 safeAreas: Bool = false) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        if !safeAreas { host.safeAreaRegions = [] }
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }
}

// MARK: - The round after gpt6.3-astra's end look at 98c9e36 (the owner, 2026-12-16: "a"; f5b1 to f5b11)

extension Item276ScreensFixesBuildTests {

    // MARK: f5b1: REC in a row of its own above every screen's scrolling region

    /// The view of what is in front on `screen`: the last controller it presented, or its own.
    private static func front(_ screen: Screen) -> UIView {
        var top: UIViewController = screen.host
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top.view
    }

    /// The rows `rows` name on `screen`, and every region that scrolls on its front screen: each region begins at or below
    /// the rows' lowest edge and clips what it scrolls, so nothing scrolled is drawn over a row (gpt6.3-astra-f5b1).
    private func assertNoRegionUnder(_ rows: [String], on screen: Screen, _ what: String,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        screen.host.view.layoutIfNeeded()
        var bottom: CGFloat = 0
        for row in rows {
            let frame = try XCTUnwrap(screen.recorder.frames[row], "\(what): no \(row)", file: file, line: line)
            bottom = max(bottom, frame.maxY)
        }
        let regions = Self.scrollViews(in: Self.front(screen))
        XCTAssertFalse(regions.isEmpty, "\(what): no scrolling region", file: file, line: line)
        for region in regions {
            let frame = region.convert(region.bounds, to: screen.window)
            XCTAssertGreaterThanOrEqual(frame.minY, bottom - 0.5,
                                        "\(what): a region from \(frame.minY), under the rows down to \(bottom)",
                                        file: file, line: line)
            XCTAssertTrue(region.clipsToBounds, "\(what): the region clips what it scrolls", file: file, line: line)
        }
    }

    /// On `screen`, the camera on and the rows `rows` up (REC's first): each region that scrolls is scrolled until `title`
    /// reaches the rows' top (halfway when no title is given) and left there; the camera then goes off and on while it
    /// is scrolled. At each step nothing scrolled is drawn over a row, and each region stays the same one, where it was
    /// (gpt6.3-astra-f5b1: settled scroll positions with the title under REC's edge, the camera toggled while scrolled).
    private func assertScrolledClearOfTheRows(_ rows: [String], title: String?, camera: FakeCamera, on screen: Screen,
                                              _ what: String, file: StaticString = #filePath,
                                              line: UInt = #line) async throws {
        camera.setRecordingActive(true)
        let up = await settles { rows.allSatisfy { screen.recorder.shown.contains($0) } }
        XCTAssertTrue(up, "\(what): the rows \(rows): \(screen.recorder.shown)", file: file, line: line)
        try await Task.sleep(for: .milliseconds(400))
        try assertNoRegionUnder(rows, on: screen, what + ", at rest", file: file, line: line)
        let regions = Self.scrollViews(in: Self.front(screen)).filter { $0.contentSize.height > $0.bounds.height + 1 }
        XCTAssertFalse(regions.isEmpty, "\(what): nothing scrolls", file: file, line: line)
        let top = rows.compactMap { screen.recorder.frames[$0]?.minY }.min() ?? 0
        let bottom = rows.compactMap { screen.recorder.frames[$0]?.maxY }.max() ?? 0
        for region in regions {
            let most = region.contentSize.height - region.bounds.height + region.adjustedContentInset.bottom
            var target = region.contentOffset.y + (most - region.contentOffset.y) / 2
            // The title's top just inside the rows' lower edge: under REC's edge, as the owner would leave it.
            if let title, let words = screen.recorder.frames[title] {
                target = region.contentOffset.y + words.minY - (bottom - 8)
            }
            region.setContentOffset(CGPoint(x: 0, y: min(most, max(-region.adjustedContentInset.top, target))),
                                    animated: false)
        }
        screen.host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        if let title {
            let words = try XCTUnwrap(screen.recorder.frames[title], "\(what): no \(title)", file: file, line: line)
            XCTAssertTrue(words.minY < bottom && words.maxY > top,
                          "\(what): the title scrolled to the rows' edge: \(words), the rows \(top)-\(bottom)",
                          file: file, line: line)
        }
        try assertNoRegionUnder(rows, on: screen, what + ", scrolled", file: file, line: line)
        var offsets = regions.map { (ObjectIdentifier($0), $0.contentOffset.y) }
        camera.setRecordingActive(false)
        let gone = await settles { !screen.recorder.shown.contains(rows[0]) }
        XCTAssertTrue(gone, "\(what): REC gone with the camera", file: file, line: line)
        try await Task.sleep(for: .milliseconds(400))
        // Where each region may be: where it was, unless the room REC's row gave back moved the content's end above it,
        // as at the end of any content.
        offsets = offsets.map { id, offset in
            guard let region = regions.first(where: { ObjectIdentifier($0) == id }) else { return (id, offset) }
            let end = region.contentSize.height - region.bounds.height + region.adjustedContentInset.bottom
            return (id, min(offset, max(-region.adjustedContentInset.top, end)))
        }
        camera.setRecordingActive(true)
        let back = await settles { rows.allSatisfy { screen.recorder.shown.contains($0) } }
        XCTAssertTrue(back, "\(what): REC back with the camera", file: file, line: line)
        try await Task.sleep(for: .milliseconds(400))
        try assertNoRegionUnder(rows, on: screen, what + ", the camera off and on while scrolled", file: file, line: line)
        let now = Self.scrollViews(in: Self.front(screen))
        for (id, offset) in offsets {
            let same = try XCTUnwrap(now.first { ObjectIdentifier($0) == id },
                                     "\(what): the same region after the camera's change", file: file, line: line)
            XCTAssertEqual(same.contentOffset.y, offset, accuracy: 1, "\(what): where it was", file: file, line: line)
        }
    }

    /// The PIN pads at the largest text size on the small phone, the camera on: Change PIN's two steps (two digits typed
    /// before the camera's change and two after: one pad throughout), Home's log gate, a set-aside log's Delete pad and
    /// the first PIN's setup. Scrolled with the title at REC's edge, and the camera off and on while scrolled, nothing
    /// scrolled is drawn under REC (gpt6.3-astra-f5b1). Red: each pad's scroll view painted under REC's inset.
    func testThePINPadsScrollBelowTheirRECRowsNeverUnderThem() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let size = DynamicTypeSize.accessibility5
        var rig = makeRig()
        let change = try layOut(ChangePINView().environmentObject(rig.engine).environmentObject(rig.settings)
            .environment(\.dynamicTypeSize, size), size: Self.small)
        await press("PIN key 2", on: change)
        await press("PIN key 4", on: change)
        try await assertScrolledClearOfTheRows(["REC: " + ChangePINView.badgePlace], title: "Enter current PIN",
                                               camera: rig.camera, on: change, "Change PIN's current PIN")
        await press("PIN key 6", on: change)
        await press("PIN key 8", on: change)
        if change.recorder.actions["PIN key ✓"] != nil { await press("PIN key ✓", on: change) }
        let setNew = await settles { !change.recorder.shown.contains("Enter current PIN") }
        XCTAssertTrue(setNew, "the digits typed before the camera's change count: the new PIN's step")
        try await assertScrolledClearOfTheRows(["REC: " + ChangePINView.badgePlace], title: nil, camera: rig.camera,
                                               on: change, "Change PIN's new PIN")
        change.close()

        // A pad over another screen takes its text size from the window, as on the phone.
        rig = makeRig()
        let home = try layOut(home(rig), size: Self.small)
        await press(HomeView.eventLogAction, on: home)
        let gate = await settles { home.recorder.shown.contains(Self.logPad) }
        XCTAssertTrue(gate, "the log's gate: \(home.recorder.shown)")
        home.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        try await assertScrolledClearOfTheRows(["REC: " + HomeView.gateBadgePlace], title: Self.logPad,
                                               camera: rig.camera, on: home, "the log's gate")
        home.close()

        rig = makeRig()
        let log = try aSetAsideLog(in: rig.store)
        let delete = try layOut(NavigationStack { SetAsideLogView(log: SetAsideLog(url: log)) }
            .environmentObject(rig.store).environmentObject(rig.engine).environmentObject(rig.entitlements)
            .environmentObject(rig.settings).environment(\.scenePhase, .active), size: Self.small)
        await press(SetAsideLogWords.deleteButton, on: delete)
        let pad = await settles { delete.recorder.shown.contains(SetAsideLogWords.deletePINTitle) }
        XCTAssertTrue(pad, "the Delete PIN pad: \(delete.recorder.shown)")
        delete.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        try await assertScrolledClearOfTheRows(["REC: " + SetAsideLogView.deletePadBadgePlace],
                                               title: SetAsideLogWords.deletePINTitle, camera: rig.camera, on: delete,
                                               "the Delete pad")
        delete.close()

        KeychainService.wipeStalePINData()
        UserDefaults.standard.removeObject(forKey: "com.malinois.setupCompleted")   // KeychainService's setup flag
        rig = makeRig()
        let setup = try layOut(root(rig).environment(\.dynamicTypeSize, size), size: Self.small)
        defer { setup.close() }
        await press(Welcome.setAPIN, on: setup)
        try await assertScrolledClearOfTheRows(["REC: " + PINSetupView.badgePlace], title: nil, camera: rig.camera,
                                               on: setup, "the first PIN's setup")
    }

    /// The first run's screens at the largest text size on the small phone, each with the root's signal or the engine's:
    /// Welcome, the Verify step, the trial welcome and the Guided Access walkthrough (as the root puts its row on it):
    /// nothing scrolled is drawn under REC, at rest, scrolled, or with the camera off and on while scrolled
    /// (gpt6.3-astra-f5b1). Red: each scroll view painted under REC's inset.
    func testTheFirstRunsScreensScrollBelowTheirRECRowsNeverUnderThem() async throws {
        let rig = makeRig()
        let signal = rig.camera.isRecordingActivePublisher
        let size = DynamicTypeSize.accessibility5
        let welcome = try layOut(WelcomeView(onSeeItWork: {}, onSetAPIN: {}).environment(\.recordingSignal, signal)
            .environment(\.dynamicTypeSize, size), size: Self.small)
        try await assertScrolledClearOfTheRows(["REC: " + WelcomeView.badgePlace], title: Welcome.summary,
                                               camera: rig.camera, on: welcome, "Welcome")
        welcome.close()
        let verify = try layOut(FirstRunVerificationView(onDone: {}).environmentObject(rig.engine)
            .environmentObject(rig.cloud).environmentObject(rig.settings).environment(\.recordingSignal, signal)
            .environment(\.dynamicTypeSize, size), size: Self.small)
        try await assertScrolledClearOfTheRows(["REC: " + FirstRunVerificationView.badgePlace],
                                               title: FirstRunVerification.title, camera: rig.camera, on: verify,
                                               "the Verify step")
        verify.close()
        let trial = try layOut(TrialWelcomeView(onDismiss: {}).environmentObject(rig.entitlements)
            .environment(\.recordingSignal, signal).environment(\.dynamicTypeSize, size), size: Self.small)
        try await assertScrolledClearOfTheRows(["REC: " + TrialWelcomeView.badgePlace], title: nil, camera: rig.camera,
                                               on: trial, "the trial welcome")
        trial.close()
        let walkthrough = try layOut(GuidedAccessPromptView(onDismiss: {})
            .recordingBadge(whileLive: signal, reportedAs: GuidedAccessPromptView.badgePlace)
            .environment(\.dynamicTypeSize, size), size: Self.small)
        defer { walkthrough.close() }
        try await assertScrolledClearOfTheRows(["REC: " + GuidedAccessPromptView.badgePlace], title: nil,
                                               camera: rig.camera, on: walkthrough, "the walkthrough")
    }

    /// The disarm pad of an armed session at the largest text size on the small phone, the camera on: the armed time
    /// and REC each in a row of its own above the pad's scrolling region; scrolled with the title at their edge, and
    /// the camera off and on while scrolled, nothing scrolled is drawn under either (gpt6.3-astra-f5b1; item 126's own
    /// promise). Red: the pad's scroll view painted under both insets.
    func testTheDisarmPadScrollsBelowTheArmedTimeAndRECNeverUnderThem() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        var timing = EngineCharacterizationTests.fastTiming
        timing.disarmEntryTimeout = 120   // the pad stays up while the test scrolls it
        let rig = makeRig(timing: timing)
        rig.settings.gracePeriodSeconds = 1
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        defer { rig.engine.disarm() }
        let armed = await settles(within: 10) { rig.engine.state == .armed && rig.engine.armedSince != nil }
        XCTAssertTrue(armed, "armed (\(rig.engine.state))")
        rig.engine.beginDisarmEntry()
        let screen = try layOut(ArmedView().environmentObject(rig.engine).environmentObject(rig.settings)
            .environmentObject(CameraController()).environment(\.dynamicTypeSize, .accessibility5), size: Self.small)
        defer { screen.close() }
        try await assertScrolledClearOfTheRows(["REC", "Armed for"], title: "Enter PIN to disarm", camera: rig.camera,
                                               on: screen, "the disarm pad")
    }

    /// The first arm's briefing at the standard and the largest text size, the countdown and an automatic re-arm's stop
    /// pad at the largest, on the small phone, the camera on: nothing scrolled is drawn under REC, at rest, scrolled, or
    /// with the camera off and on while scrolled (gpt6.3-astra-f5b1). Red: the briefing's scroll view painted under REC's
    /// inset; the countdown and the stop pad were clear already (their regions sit below a region of their own), guards.
    func testTheBriefingAndTheArmingScreensScrollBelowRECNeverUnderIt() async throws {
        let rig = makeRig()
        let parts = FirstArmBriefing.Parts(disarm: true, guidedAccess: true, voiceControl: true, sideButton: true,
                                           noDelete: true, emergencyCalls: true)
        for size in [DynamicTypeSize.large, .accessibility5] {
            let briefing = try layOut(FirstArmBriefingView(parts: parts, recording: rig.camera.isRecordingActivePublisher,
                                                           onAcknowledge: {})
                .environment(\.dynamicTypeSize, size), size: Self.small)
            try await assertScrolledClearOfTheRows(["REC"], title: FirstArmBriefing.title, camera: rig.camera,
                                                   on: briefing, "the briefing at \(size)")
            briefing.close()
        }
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        rig.engine.simulateGuidedAccessForTesting(on: false)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        defer { rig.engine.cancelArming() }
        let countdown = try layOut(arming(rig).environment(\.dynamicTypeSize, .accessibility5), size: Self.small)
        try await assertScrolledClearOfTheRows(["REC"], title: nil, camera: rig.camera, on: countdown, "the countdown")
        countdown.close()
        let stop = try layOut(RecoveryCancelPINView(onDone: {}).environmentObject(rig.engine)
            .environmentObject(rig.settings).environment(\.dynamicTypeSize, .accessibility5), size: Self.small)
        defer { stop.close() }
        try await assertScrolledClearOfTheRows(["REC"], title: "Enter PIN to stop re-arming", camera: rig.camera,
                                               on: stop, "the stop pad")
    }

    // MARK: f5b2: the Calibrated card's notices in view at the large text sizes

    /// The Calibrated card on the small phone at the two largest standard text sizes, REC on, Guided Access off (its line
    /// first), with three notices: iCloud backup off, the camera's warm-up failure and the microphone denied: every notice
    /// whole in view without a drag, where a press is a Touch trip (gpt6.3-astra-f5b2). Red: the notices came after the
    /// summary, below the screen.
    func testTheCardShowsEveryNoticeWholeAtTheLargeTextSizesOnTheSmallPhone() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 0.5
        timing.calibrationReview = 60
        let rig = makeRig(timing: timing)
        rig.settings.gracePeriodSeconds = 1
        rig.settings.cloudBackup = false
        rig.settings.cameraReadiness = .instant
        rig.settings.captureMode = .clip3
        rig.settings.clipAudio = true
        rig.camera.warmUpError = NSError(domain: "AVFoundationErrorDomain", code: -11_800,
                                         userInfo: [NSLocalizedDescriptionKey: "The operation could not be completed"])
        rig.camera.microphonePermission = .denied
        rig.camera.setRecordingActive(true)
        rig.engine.simulateGuidedAccessForTesting(on: false)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        defer { rig.engine.disarm() }
        let screens = try [DynamicTypeSize.xxLarge, .xxxLarge].map {
            ($0, try layOut(arming(rig).environment(\.dynamicTypeSize, $0), size: Self.small))
        }
        defer { screens.forEach { $0.1.close() } }
        let card = await settles(within: 10) { rig.engine.showingCalibrationReview }
        XCTAssertTrue(card, "the card")
        let notices = [MonitoringEngine.backupOffNotice, rig.engine.cameraNotice, rig.engine.audioNotice].compactMap { $0 }
        XCTAssertEqual(notices.count, 3, "three notices: \(notices)")
        try await Task.sleep(for: .milliseconds(500))
        for (size, screen) in screens {
            screen.host.view.layoutIfNeeded()
            let view = Self.scrollViews(in: screen.window).first.map { $0.convert($0.bounds, to: screen.window) }
                ?? CGRect(origin: .zero, size: Self.small)
            XCTAssertTrue(screen.recorder.shown.contains(ArmingWarnings.lineReport(ArmingWarnings.cardPlace)),
                          "the Guided Access line at \(size)")
            for notice in notices {
                let frame = try XCTUnwrap(screen.recorder.frames[notice], "\(notice) at \(size)")
                XCTAssertGreaterThanOrEqual(frame.minY, view.minY - 0.5, "\(notice) at \(size): its top in view")
                XCTAssertLessThanOrEqual(frame.maxY, view.maxY + 0.5,
                                         "\(notice) at \(size): whole in view without a drag: \(frame) in \(view)")
            }
            XCTAssertTrue(screen.recorder.shown.contains("Touch tripwire"), "the card's press is a Touch trip at \(size)")
        }
    }

    // MARK: f5b3: one end of Guided Access, one request

    private func postGuidedAccessNotice() {
        NotificationCenter.default.post(name: UIAccessibility.guidedAccessStatusDidChangeNotification, object: nil)
    }

    /// One end of Guided Access whose notice comes after a read that already found it off: one Face ID request, whichever
    /// comes first (gpt6.3-astra-f5b3, astra's table): activation, then the notice with the request out; activation, a
    /// refusal, then the notice; the first prompt making Malinois inactive, the notice, the refusal, activation; a
    /// refusal and a key typed, then the notice. Red: the notice ended the request out, or asked again after the refusal.
    func testOneEndOfGuidedAccessMakesOneRequestWhicheverComesFirst() async throws {
        var held = HeldAnswer()
        var phase = Phase()
        phase.value = .inactive
        var pad = try faceIDPad(held, phase: phase)
        try await Task.sleep(for: .milliseconds(200))
        phase.value = .active
        var asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "asked once active")
        postGuidedAccessNotice()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(held.policies.count, 1, "the notice with the request out: \(held.policies)")
        pad.close()

        held = HeldAnswer()
        phase = Phase()
        phase.value = .inactive
        pad = try faceIDPad(held, phase: phase)
        try await Task.sleep(for: .milliseconds(200))
        phase.value = .active
        asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "asked once active")
        held.give(false)
        var keys = await settles { pad.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the keys after the refusal")
        postGuidedAccessNotice()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(held.policies.count, 1, "the notice after a refusal: \(held.policies)")
        XCTAssertNotNil(pad.recorder.actions["PIN key 1"], "the keys stay")
        pad.close()

        held = HeldAnswer()
        phase = Phase()
        pad = try faceIDPad(held, phase: phase)
        asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "asked")
        phase.value = .inactive
        try await Task.sleep(for: .milliseconds(100))
        postGuidedAccessNotice()
        try await Task.sleep(for: .milliseconds(100))
        held.give(false)
        try await Task.sleep(for: .milliseconds(100))
        phase.value = .active
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(held.policies.count, 1, "inactive, the notice, the refusal, activation: \(held.policies)")
        pad.close()

        held = HeldAnswer()
        phase = Phase()
        pad = try faceIDPad(held, phase: phase)
        defer { pad.close() }
        asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "asked")
        held.give(false)
        keys = await settles { pad.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the keys after the refusal")
        await press("PIN key 1", on: pad)
        postGuidedAccessNotice()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(held.policies.count, 1, "a key typed, then the notice: \(held.policies)")
        XCTAssertNotNil(pad.recorder.actions["PIN key 2"], "the keys stay under the typing")
    }

    /// Guided Access on as the pad appears: no request; its end, with iOS's notice: one; refused, then Guided Access on
    /// and off again: a second request, for that later end (gpt6.3-astra-f5b3: a genuine later end still offers). A
    /// guard: it fails when an end of Guided Access no longer offers.
    func testALaterEndOfGuidedAccessStillOffers() async throws {
        PINScreenAuthentication.guidedAccessForTesting = true
        let held = HeldAnswer()
        let pad = try faceIDPad(held)
        defer { pad.close() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(held.policies.isEmpty, "none under Guided Access")
        PINScreenAuthentication.guidedAccessForTesting = false
        postGuidedAccessNotice()
        let first = await settles { held.reply != nil }
        XCTAssertTrue(first, "its end: the request")
        held.give(false)
        let keys = await settles { pad.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "the keys after the refusal")
        PINScreenAuthentication.guidedAccessForTesting = true
        postGuidedAccessNotice()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(held.policies.count, 1, "on again: no request")
        PINScreenAuthentication.guidedAccessForTesting = false
        postGuidedAccessNotice()
        let second = await settles { held.policies.count == 2 }
        XCTAssertTrue(second, "a later end: a second request: \(held.policies)")
    }

    // MARK: f5b5: the pad's Cancel invalidates the request's context itself

    /// A context that tells whether it was invalidated, and stands in for iOS at its own call: what iOS was asked, and an answer when
    /// the test says.
    private final class WatchedContext: LAContext {
        private(set) var invalidated = false
        private(set) var asked: [LAPolicy] = []
        private var reply: (@Sendable (Bool, (any Error)?) -> Void)?

        override func invalidate() {
            invalidated = true
            super.invalidate()
        }

        override func evaluatePolicy(_ policy: LAPolicy, localizedReason: String,
                                     reply: @escaping @Sendable (Bool, (any Error)?) -> Void) {
            asked.append(policy)
            self.reply = reply
        }

        /// iOS's answer, on a thread of its own, as iOS gives it.
        func give(_ ok: Bool) {
            guard let reply else { return }
            self.reply = nil
            DispatchQueue.global().async { reply(ok, nil) }
        }
    }

    /// The contexts a pad made.
    private final class Contexts { var made: [WatchedContext] = [] }

    /// The pad alone, its presenter leaving it up: its Cancel has invalidated the Face ID request's context itself (not
    /// only counted the request ended) when the presenter's Cancel runs, read inside it; a late success opens nothing
    /// (gpt6.3-astra-f5b5). A guard: it fails when the context is not invalidated.
    func testThePadsCancelInvalidatesItsRequestsContextBeforeItsPresentersCancelRuns() async throws {
        let contexts = Contexts()
        PINScreenAuthentication.contextForTesting = {
            let context = WatchedContext()
            contexts.made.append(context)
            return context
        }
        let held = HeldAnswer()
        let opened = Count()
        let atCancel = Count()
        atCancel.value = -1
        let screen = try faceIDPad(held, opened: opened) { atCancel.value = contexts.made.last?.invalidated == true ? 1 : 0 }
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "Face ID is asked")
        XCTAssertEqual(contexts.made.count, 1, "the request's context")
        XCTAssertFalse(contexts.made.first?.invalidated ?? true, "not invalidated before Cancel")
        pressCancel(on: screen)
        XCTAssertEqual(atCancel.value, 1, "the context invalidated when the presenter's Cancel ran")
        held.give(true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(opened.value, 0, "a success after Cancel opens nothing")
    }

    /// What iOS itself is asked for at the Event Log's pad: a face or a finger, and never the iPhone's passcode in its place. Otherwise
    /// anyone who knows that passcode opens the log without the Malinois PIN. Its no leaves the keys, its yes opens the log (BACKLOG 290,
    /// the audit's 384; the tests before stood in one step before iOS's own call).
    func testThePadAsksIOSForAFaceOrFingerAlone() async throws {
        for given in [false, true] {
            let contexts = Contexts()
            PINScreenAuthentication.contextForTesting = {
                let context = WatchedContext()
                contexts.made.append(context)
                return context
            }
            let opened = Count()
            let screen = try faceIDPad(HeldAnswer(), opened: opened, answersForIOS: false)
            defer { screen.close() }
            let asked = await settles { contexts.made.last?.asked.isEmpty == false }
            XCTAssertTrue(asked, "iOS is asked - a control")
            XCTAssertEqual(contexts.made.flatMap(\.asked), [.deviceOwnerAuthenticationWithBiometrics],
                           "for a face or a finger, never for the iPhone's passcode")
            contexts.made.last?.give(given)
            let done = await settles { given ? opened.value == 1 : screen.recorder.actions["PIN key 1"] != nil }
            XCTAssertTrue(done, given ? "given, the log opens" : "refused, the keys are there")
            XCTAssertEqual(opened.value, given ? 1 : 0, "opened by iOS's yes alone")
        }
    }

    // MARK: f5b6: the protected data's notice to an inactive pad; the retry dropped apart from the visit's end

    /// A sealed read, then Malinois inactive and the protected data's notice: no request until Malinois is active, then
    /// one; refused: the keys (gpt6.3-astra-f5b6, astra's M4). A guard: it fails when the direct retry does not wait.
    func testTheProtectedDataNoticeToAnInactivePadAsksOnceMalinoisIsActive() async throws {
        let held = HeldAnswer()
        let phase = Phase()
        let pad = try faceIDPad(held, phase: phase, sealed: true)
        defer { pad.close() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(held.policies.isEmpty, "a sealed read offers nothing")
        phase.value = .inactive
        try await Task.sleep(for: .milliseconds(100))
        BiometricBinding.protectedDataAvailableForTesting = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(held.policies.isEmpty, "no request while Malinois is not active: \(held.policies)")
        phase.value = .active
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "the request once active")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(held.policies.count, 1, "exactly one")
        held.give(false)
        let keys = await settles { pad.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "refused: the keys")
    }

    /// A key typed after a sealed read, or the background and the return, drops its retry and nothing else: the protected
    /// data's notice then asks nothing, and the visit goes on, its keys and its Cancel there (gpt6.3-astra-f5b6). A guard:
    /// it fails when the key or the background leaves the retry.
    func testAKeyOrTheBackgroundDropsTheRetryWithoutEndingTheVisit() async throws {
        for viaBackground in [false, true] {
            let what = viaBackground ? "the background" : "a key"
            let held = HeldAnswer()
            let phase = Phase()
            let pad = try faceIDPad(held, phase: phase, sealed: true)
            let keys = await settles { pad.recorder.actions["PIN key 1"] != nil }
            XCTAssertTrue(keys, "\(what): the keys after a sealed read")
            if viaBackground {
                phase.value = .background
                try await Task.sleep(for: .milliseconds(100))
                phase.value = .active
                try await Task.sleep(for: .milliseconds(200))
            } else {
                await press("PIN key 1", on: pad)
            }
            BiometricBinding.protectedDataAvailableForTesting = true
            NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(held.policies.isEmpty, "\(what): no request: \(held.policies)")
            XCTAssertNotNil(pad.recorder.actions["PIN key 2"], "\(what): the visit goes on, its keys")
            XCTAssertNotNil(pad.recorder.actions["Cancel: " + Self.logGate], "\(what): and its Cancel")
            pad.close()
        }
    }

    // MARK: f5b7: no key after any exit, read from the exit on

    /// After each exit of a visit the pad draws no key, whatever follows: Cancel with the Face ID symbol up, a success,
    /// and Cancel after a refusal drew the keys, each followed by the background and the return. The keys offered are read
    /// from the exit on, and none is up at the end (gpt6.3-astra-f5b7). A guard: it fails when the keys' decision does
    /// not check the visit.
    func testNoKeyIsDrawnAfterAnyExitOfTheVisit() async throws {
        for exit in ["Cancel", "a success", "Cancel after a refusal"] {
            let held = HeldAnswer()
            let phase = Phase()
            let pad = try faceIDPad(held, phase: phase)
            let asked = await settles { held.reply != nil }
            XCTAssertTrue(asked, "\(exit): Face ID is asked")
            var mark = 0
            switch exit {
            case "Cancel":
                mark = pad.recorder.offeredInOrder.count
                pressCancel(on: pad)
            case "a success":
                mark = pad.recorder.offeredInOrder.count
                held.give(true)
            default:
                held.give(false)
                let keys = await settles { pad.recorder.actions["PIN key 1"] != nil }
                XCTAssertTrue(keys, "\(exit): the keys after the refusal")
                mark = pad.recorder.offeredInOrder.count
                pressCancel(on: pad)
            }
            try await Task.sleep(for: .milliseconds(200))
            phase.value = .background
            try await Task.sleep(for: .milliseconds(100))
            phase.value = .active
            try await Task.sleep(for: .milliseconds(300))
            let after = pad.recorder.offeredInOrder.dropFirst(mark).filter { $0.hasPrefix("PIN key") }
            XCTAssertTrue(after.isEmpty, "\(exit): keys drawn after the exit: \(after)")
            XCTAssertNil(pad.recorder.actions["PIN key 1"], "\(exit): no key up at the end")
            pad.close()
        }
    }

    // MARK: f5b8: the reset's parent, past its screen's own check

    /// The PIN reset's screen of `kind`, iOS's answers held, its scene phase the test's.
    private func resetScreen(_ kind: KeychainService.RecoveryKind, _ held: HeldAnswer, phase: Phase) throws -> Screen {
        PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = true
        PINScreenAuthentication.evaluateForTesting = { policy, reply in
            held.policies.append(policy)
            held.reply = reply
        }
        return try layOut(PhaseHost(phase: phase, content: PINContinuityView(kind: kind, onWrongPIN: {}, onDone: {})))
    }

    /// The success of a request begun before the background, handed to the parent past the screen's own check: no grant
    /// and no storage line (gpt6.3-astra-f5b8, astra's M2: the parent's own check of the count). A guard.
    func testTheResetsParentDropsAnEarlierRequestsSuccessAfterTheBackground() async throws {
        let held = HeldAnswer()
        let phase = Phase()
        let screen = try resetScreen(.lostHash, held, phase: phase)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "the device owner's authentication is asked")
        let earlier = try XCTUnwrap(screen.recorder.actions[PINRecoveryView.successPastItsOwnCheck], "the request's success")
        phase.value = .background
        try await Task.sleep(for: .milliseconds(100))
        phase.value = .active
        try await Task.sleep(for: .milliseconds(200))
        earlier()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(screen.recorder.actions[PINContinuityView.cancelReset], "no grant")
        XCTAssertFalse(screen.recorder.shown.contains(PINContinuityView.storageUnavailableLine), "no storage line")
    }

    /// A grant, "Cancel reset" and the screen asking again: the first request's success, handed to the parent past the
    /// screen's own check, changes nothing; the new request's success grants (gpt6.3-astra-f5b8: post-grant Cancel and
    /// re-ask; astra's M2). A guard.
    func testAfterCancelResetTheEarlierRequestsSuccessChangesNothingAndTheNewOneGrants() async throws {
        try KeychainTestEntitlement.require()
        let held = HeldAnswer()
        let screen = try resetScreen(.lostHash, held, phase: Phase())
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "asked")
        let earlier = try XCTUnwrap(screen.recorder.actions[PINRecoveryView.successPastItsOwnCheck], "the request's success")
        held.give(true)
        let granted = await settles { screen.recorder.actions[PINContinuityView.cancelReset] != nil }
        XCTAssertTrue(granted, "granted")
        await press(PINContinuityView.cancelReset, on: screen)
        let again = await settles { held.policies.count == 2 && held.reply != nil }
        XCTAssertTrue(again, "asked again: \(held.policies)")
        earlier()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(screen.recorder.actions[PINContinuityView.cancelReset], "the earlier success grants nothing")
        held.give(true)
        let regranted = await settles { screen.recorder.actions[PINContinuityView.cancelReset] != nil }
        XCTAssertTrue(regranted, "the new request's success grants")
    }

    /// A surviving PIN's "Forgot PIN?", the request out, then the screen's Cancel: that request's success, handed to the parent
    /// past the screen's own check, changes nothing (gpt6.3-astra-f5b8: lost-setup-flag Cancel). Red: that Cancel left the
    /// reset's count where it was, and the success granted the reset.
    func testTheSurvivingPINsCancelLeavesTheEarlierRequestsSuccessChangingNothing() async throws {
        let held = HeldAnswer()
        let screen = try resetScreen(.lostSetupFlag, held, phase: Phase())
        defer { screen.close() }
        await press(PINContinuityView.forgotPIN, on: screen)
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "asked")
        let earlier = try XCTUnwrap(screen.recorder.actions[PINRecoveryView.successPastItsOwnCheck], "the request's success")
        await press("Cancel: Reset Malinois PIN", on: screen)
        let back = await settles { screen.recorder.actions[PINContinuityView.useExistingPIN] != nil }
        XCTAssertTrue(back, "back on the surviving PIN's screen")
        earlier()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(screen.recorder.actions[PINContinuityView.cancelReset], "the earlier success grants nothing")
        XCTAssertFalse(screen.recorder.shown.contains(PINContinuityView.storageUnavailableLine), "no storage line")
    }

    /// The device owner's check cancelled or failed: the screen offers to ask again and no new PIN can be chosen; asked again and
    /// passed, it can (BACKLOG 290, the audit of the tests, 2026-12-22: its 380). Without a PIN and with one that was kept. Nor can one be
    /// chosen on an iPhone without a passcode, where nobody can be asked for anything: otherwise whoever holds it chooses the PIN and reads
    /// the log (its 379).
    func testACancelledOrFailedCheckGrantsNoReset() async throws {
        try KeychainTestEntitlement.require()
        for kind in [KeychainService.RecoveryKind.lostHash, .lostSetupFlag] {
            let held = HeldAnswer()
            let screen = try resetScreen(kind, held, phase: Phase())
            defer { screen.close() }
            if kind == .lostSetupFlag { await press(PINContinuityView.forgotPIN, on: screen) }
            let asked = await settles { held.reply != nil }
            XCTAssertTrue(asked, "\(kind): the device owner is asked - a control")
            held.give(false)
            let offered = await settles {
                screen.recorder.actions["Authenticate"] != nil || screen.recorder.actions[PINContinuityView.cancelReset] != nil
            }
            XCTAssertTrue(offered, "\(kind): the answer came - a control")
            XCTAssertNil(screen.recorder.actions[PINContinuityView.cancelReset], "\(kind): no new PIN can be chosen")
            PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = false   // no passcode on this iPhone
            await press("Authenticate", on: screen)
            let told = await settles {
                screen.recorder.actions["Try Again"] != nil || screen.recorder.actions[PINContinuityView.cancelReset] != nil
            }
            XCTAssertTrue(told, "\(kind): the screen has its answer - a control")
            XCTAssertNil(screen.recorder.actions[PINContinuityView.cancelReset], "\(kind): no passcode, and no new PIN can be chosen")
            XCTAssertEqual(held.policies.count, 1, "\(kind): iOS was asked nothing more - a control")
            PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = true   // one was set
            await press("Try Again", on: screen)
            let again = await settles { held.reply != nil }
            XCTAssertTrue(again, "\(kind): asked again")
            held.give(true)
            let granted = await settles { screen.recorder.actions[PINContinuityView.cancelReset] != nil }
            XCTAssertTrue(granted, "\(kind): passed, a new PIN can be chosen")
        }
    }

    // MARK: f5b9: the rows on the real routes

    /// From the app's root with no PIN: Welcome, "Set a PIN", both entries, and the trial welcome that follows with backup
    /// off, its row from the root's signal, following the camera on, off and on (gpt6.3-astra-f5b9, astra's M3: the
    /// root's signal supplied only inside the first cover). A guard.
    func testTheTrialWelcomeReachedFromSetupShowsItsRowFromTheRootsSignal() async throws {
        KeychainService.wipeStalePINData()
        try KeychainTestEntitlement.require()
        UserDefaults.standard.removeObject(forKey: "com.malinois.setupCompleted")   // KeychainService's setup flag
        defer { KeychainService.wipeStalePINData() }
        let seen = OnboardingState.hasSeenTrialWelcome
        OnboardingState.hasSeenTrialWelcome = false
        defer { OnboardingState.hasSeenTrialWelcome = seen }
        let rig = makeRig()
        rig.settings.cloudBackup = false
        let screen = try layOut(root(rig))
        defer { screen.close() }
        await press(Welcome.setAPIN, on: screen)
        await submit("7394", on: screen)   // a PIN the setup takes, as item 246's test enters
        try await Task.sleep(for: .seconds(1))   // the move to "Confirm your PIN", and its animation
        await submit("7394", on: screen)
        await assertTheRowFollows(TrialWelcomeView.badgePlace, rig.camera, on: screen)
    }

    /// An event's detail pushed on Home's stack, at the standard and the largest text size: its Share in the bar, the
    /// stack's row above the bar (gpt6.3-astra-f5b9: pushed Share actions). A guard.
    func testAPushedEventsShareIsBelowTheStacksRow() async throws {
        let rig = makeRig()
        rig.camera.setRecordingActive(true)
        let event = entry("disarmed")
        for size in Self.sizes {
            let screen = try layOut(NavigationStack {
                Color.clear.navigationDestination(isPresented: .constant(true)) { EventDetailView(event: event) }
            }
            .recordingRowAboveBar(reportedAs: HomeView.stackBadgePlace, whileLive: rig.camera.isRecordingActivePublisher)
            .environmentObject(rig.store).environmentObject(rig.engine).environmentObject(rig.entitlements)
            .environmentObject(rig.settings).environmentObject(rig.cloud)
            .environment(\.dynamicTypeSize, size), safeAreas: true)
            let pushed = await settles { screen.recorder.actions["Share evidence"] != nil }
            XCTAssertTrue(pushed, "the pushed detail's Share at \(size)")
            try await assertAboveTheBar(HomeView.stackBadgePlace, on: screen, size)
            screen.close()
        }
    }

    /// Each of Home's four gates, ARM's included, its own pad with its own row, following the camera on, off and on
    /// (gpt6.3-astra-f5b9; the page's check 14). A guard.
    func testEachOfHomesGatesShowsItsOwnRow() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let gates: [(String, HomeView.Gate)] = [(HomeView.eventLogAction, .log), (HomeView.testSensorsAction, .test),
                                                (HomeView.settingsAction, .settings), (HomeView.armAction, .arm)]
        for (action, gate) in gates {
            let rig = makeRig()
            let screen = try layOut(home(rig))
            await press(action, on: screen)
            // Its own gate, by its own words (gpt6.3-astra-f5c7), not any PIN prompt.
            let pad = await settles { screen.recorder.actions["Cancel: " + gate.prompt] != nil }
            XCTAssertTrue(pad, "\(action): its gate: \(screen.recorder.actions.keys.sorted())")
            await assertTheRowFollows(HomeView.gateBadgePlace, rig.camera, on: screen)
            screen.close()
        }
    }

    // MARK: f5b10: the line's checks against an independent height, through every phase, on a live re-arm

    /// The line `place` names on `screen` at `size`: drawn as tall as the same words in the same font with no line limit,
    /// at the drawn width and at the size the line is drawn no larger than (gpt6.3-astra-f5b10: an independent height).
    private func assertTheLineIsDrawnWhole(_ place: String, on screen: Screen, at size: DynamicTypeSize,
                                           file: StaticString = #filePath, line: UInt = #line) throws {
        let drawn = try XCTUnwrap(screen.recorder.frames[ArmingWarnings.lineReport(place)], "\(place) at \(size)",
                                  file: file, line: line)
        let whole = UIHostingController(rootView:
            Text("\(Image(systemName: "exclamationmark.triangle.fill")) \(ArmingView.unconfinedWarning)")
                .font(.caption)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.dynamicTypeSize, min(size, ArmingWarnings.largestTextSize)))
            .sizeThatFits(in: CGSize(width: drawn.width, height: .greatestFiniteMagnitude)).height
        XCTAssertEqual(drawn.height, whole, accuracy: 1.0 / 3, "\(place) at \(size): drawn whole", file: file, line: line)
    }

    /// The line on `screens` follows Guided Access off, on and off.
    private func assertTheLineFollows(_ place: String, _ rig: Rig, on screens: [(DynamicTypeSize, Screen)],
                                      file: StaticString = #filePath, line: UInt = #line) async {
        let fact = ArmingWarnings.lineReport(place)
        rig.engine.simulateGuidedAccessForTesting(on: true)
        let gone = await settles { screens.allSatisfy { !$0.1.recorder.shown.contains(fact) } }
        XCTAssertTrue(gone, "\(place): on, gone", file: file, line: line)
        rig.engine.simulateGuidedAccessForTesting(on: false)
        let back = await settles { screens.allSatisfy { $0.1.recorder.shown.contains(fact) } }
        XCTAssertTrue(back, "\(place): off, back", file: file, line: line)
    }

    /// The countdown, "Calibrating sensors…" and the Calibrated card: the line drawn as tall as an unlimited label of its
    /// words at the standard and the largest text size, and following off, on and off in each phase; the card's Touch
    /// layer over the whole screen (gpt6.3-astra-f5b10). A real press needs a UI test, which the project does not have:
    /// a stated limit. A guard.
    func testTheLineIsWholeAndFollowsInEveryPhase() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 4
        timing.calibrationReview = 30
        let rig = makeRig(timing: timing)
        rig.settings.gracePeriodSeconds = 3
        rig.camera.setRecordingActive(true)
        rig.engine.simulateGuidedAccessForTesting(on: false)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        defer { rig.engine.disarm() }
        let screens = try layOutAtBothSizes(arming(rig))
        defer { screens.forEach { $0.1.close() } }
        for (place, phase) in [(ArmingWarnings.countdownPlace, MonitoringState.arming),
                               (ArmingWarnings.calibrationPlace, .calibrating)] {
            let reached = await settles(within: 8) { rig.engine.state == phase && !rig.engine.showingCalibrationReview }
            XCTAssertTrue(reached, "\(place) (\(rig.engine.state))")
            try await assertTheLineIsFirstAndWhole(place, on: screens)
            for (size, screen) in screens { try assertTheLineIsDrawnWhole(place, on: screen, at: size) }
            await assertTheLineFollows(place, rig, on: screens)
        }
        let card = await settles(within: 8) { rig.engine.showingCalibrationReview }
        XCTAssertTrue(card, "the card")
        try await assertTheLineIsFirstAndWhole(ArmingWarnings.cardPlace, on: screens)
        for (size, screen) in screens {
            try assertTheLineIsDrawnWhole(ArmingWarnings.cardPlace, on: screen, at: size)
            let layer = try XCTUnwrap(screen.recorder.frames["Touch tripwire"], "the card's Touch layer at \(size)")
            XCTAssertTrue(layer.insetBy(dx: -0.5, dy: -0.5).contains(CGRect(origin: .zero, size: Self.small)),
                          "the Touch layer over the whole screen at \(size): \(layer)")
        }
        await assertTheLineFollows(ArmingWarnings.cardPlace, rig, on: screens)
    }

    /// An engine launched with an automatic re-arm owed, as after an interruption: the re-arm's countdown starts once the
    /// Pro check has resolved.
    private func reArmingRig(grace: Int = 60, timing: EngineTiming = EngineCharacterizationTests.fastTiming) -> Rig {
        UserDefaults.standard.set(true, forKey: MonitoringEngine.pendingReArmKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: "com.malinois.recovery.lastAt")
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = grace
        settings.requireGuidedAccess = false
        let camera = FakeCamera()
        let store = EventStore()
        let cloud = CloudExfiltrator()
        let entitlements = ProEntitlements.unresolvedForTesting()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: entitlements,
                                                          timing: timing))
        entitlements.resolveForTesting(as: .trial)
        return Rig(engine: engine, camera: camera, store: store, settings: settings, cloud: cloud,
                   entitlements: entitlements)
    }

    /// An automatic re-arm's stop pad on the live re-arm, at the standard and the largest text size on the small phone:
    /// the line first and whole; every key reached by scrolling, each in the pad's region; Cancel closes the pad with
    /// the countdown running on; the PIN typed stops the re-arm (gpt6.3-astra-f5b10: every key and Cancel on a live
    /// fixture). A guard.
    func testTheStopPadOfALiveReArmReachesEveryKeyAndItsCancelWorks() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = reArmingRig()
        let reArming = await settles { rig.engine.state == .arming && rig.engine.armWasAutoRecovered }
        XCTAssertTrue(reArming, "the automatic re-arm's countdown (\(rig.engine.state))")
        defer { rig.engine.disarm() }
        rig.camera.setRecordingActive(true)
        rig.engine.simulateGuidedAccessForTesting(on: false)
        let closed = Count()
        let pad = RecoveryCancelPINView { closed.value += 1 }.environmentObject(rig.engine).environmentObject(rig.settings)
        for (size, screen) in try layOutAtBothSizes(pad) {
            try await assertTheLineIsFirstAndWhole(ArmingWarnings.stopPadPlace, on: screen, at: size)
            try assertTheLineIsDrawnWhole(ArmingWarnings.stopPadPlace, on: screen, at: size)   // its height measured
            let words = try XCTUnwrap(screen.recorder.frames[ArmingWarnings.lineReport(ArmingWarnings.stopPadPlace)])
            let region = try XCTUnwrap(Self.scrollViews(in: screen.window).first {
                $0.convert($0.bounds, to: screen.window).minY >= words.maxY - 0.5 }, "the pad's region below the line")
            let room = region.convert(region.bounds, to: screen.window)
            for key in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "⌫"].map({ "PIN key " + $0 }) {
                let at = try XCTUnwrap(screen.recorder.frames[key], "\(key) at \(size)")
                let most = max(0, region.contentSize.height - region.bounds.height + region.adjustedContentInset.bottom)
                let offset = min(most, max(0, region.contentOffset.y + at.minY - room.minY))
                region.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
                screen.host.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(150))
                let placed = try XCTUnwrap(screen.recorder.frames[key], "\(key) at \(size)")
                XCTAssertTrue(room.insetBy(dx: -0.5, dy: -0.5).contains(placed), "\(key) in reach at \(size): \(placed)")
            }
            await press("Cancel: Enter PIN to stop re-arming", on: screen)
            XCTAssertEqual(rig.engine.state, .arming, "Cancel at \(size): the countdown runs on")
            screen.close()
        }
        XCTAssertEqual(closed.value, 2, "Cancel closed the pad each time")
        let screen = try layOut(pad, size: Self.small)
        defer { screen.close() }
        await submit(Self.pin, on: screen)
        let stopped = await settles { rig.engine.state == .disarmed }
        XCTAssertTrue(stopped, "the PIN stops the re-arm (\(rig.engine.state))")
    }

    // MARK: f5b11: the reset screen's controls in reach

    /// The PIN reset's screen at the largest text size on the small phone, its storage line showing: scrolled to its
    /// end, its Authenticate control is in view, and pressed, it asks again (gpt6.3-astra-f5b11: the controls reached,
    /// not only the line). A guard.
    func testTheResetScreensControlIsReachedAtTheLargestTextSize() async throws {
        let held = HeldAnswer()
        PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = true
        PINScreenAuthentication.evaluateForTesting = { policy, reply in
            held.policies.append(policy)
            held.reply = reply
        }
        let screen = try layOut(PINContinuityView(kind: .lostHash, onWrongPIN: {}, onDone: {})
            .environment(\.scenePhase, .active)
            .environment(\.dynamicTypeSize, .accessibility5), size: Self.small)
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "the device owner's authentication is asked")
        KeychainService.readStatusForTesting = errSecInteractionNotAllowed
        held.give(true)
        let said = await settles { screen.recorder.shown.contains(PINContinuityView.storageUnavailableLine) }
        XCTAssertTrue(said, "the line: \(screen.recorder.shown)")
        KeychainService.readStatusForTesting = nil
        try await Task.sleep(for: .milliseconds(300))
        screen.host.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(Self.scrollViews(in: screen.window).first {
            $0.contentSize.height > $0.bounds.height + 1 }, "a scroll view taller than its room")
        let end = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
        screen.host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let control = try XCTUnwrap(screen.recorder.frames["Authenticate"], "the Authenticate control")
        let room = scroll.convert(scroll.bounds, to: screen.window)
        XCTAssertTrue(room.insetBy(dx: -0.5, dy: -0.5).contains(control), "in view: \(control) in \(room)")
        await press("Authenticate", on: screen)
        let again = await settles { held.policies.count == 2 }
        XCTAssertTrue(again, "pressed, it asks again: \(held.policies)")
    }
}

// MARK: - The last round after gpt6.3-astra's follow-up look at 4d00dda (the owner, 2026-12-16: "a"; f5c3 to f5c8)

extension Item276ScreensFixesBuildTests {

    /// A flag a test turns, for a host that shows a screen pushed over another, or the screen as recorded.
    private final class Flag: ObservableObject {
        @Published var on: Bool
        init(_ on: Bool) { self.on = on }
    }

    /// `content` at the root of a navigation stack, with another screen pushed over it while `pushed` is on.
    private struct PushHost<Content: View>: View {
        @ObservedObject var pushed: Flag
        let content: Content
        var body: some View {
            NavigationStack { content.navigationDestination(isPresented: $pushed.on) { Text("Over the screen") } }
        }
    }

    /// `content` reported as recorded or mirrored while `captured` is on.
    private struct CaptureHost<Content: View>: View {
        @ObservedObject var captured: Flag
        let content: Content
        var body: some View { content.environment(\.isSceneCaptured, captured.on) }
    }

    /// The disarm pad of an armed session with a trip's warning up above it, at the largest text size on the small phone:
    /// REC, the armed time and the warning each in a row of their own above the pad's scrolling region, at rest, scrolled
    /// and with the camera off and on while scrolled (gpt6.3-astra-f5c3, astra's M1: the warning alone back in a top
    /// inset). A guard.
    func testTheDisarmPadScrollsBelowALiveWarningNeverUnderIt() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        var timing = EngineCharacterizationTests.fastTiming
        timing.disarmEntryTimeout = 120
        timing.disarmEntryCeiling = 240
        timing.disarmActivityGrace = 0.5
        timing.alertDuration = 120
        let rig = makeRig(timing: timing)
        rig.settings.gracePeriodSeconds = 1
        rig.settings.responseMode = .alert
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        defer { rig.engine.disarm() }
        let armed = await settles(within: 10) { rig.engine.state == .armed && rig.engine.armedSince != nil }
        XCTAssertTrue(armed, "armed (\(rig.engine.state))")
        rig.engine.beginDisarmEntry()
        try await Task.sleep(for: .milliseconds(800))
        rig.engine.handleTrip(.motion)
        let up = await settles { rig.engine.alertActive }
        XCTAssertTrue(up, "the trip's warning is up")
        let message = MonitoringEngine.sanitizedAlertMessage(rig.settings.alertMessage, fallback: AppSettings.defaultAlertMessage)
        let screen = try layOut(ArmedView().environmentObject(rig.engine).environmentObject(rig.settings)
            .environmentObject(CameraController()).environment(\.dynamicTypeSize, .accessibility5), size: Self.small)
        defer { screen.close() }
        try await assertScrolledClearOfTheRows(["REC", "Armed for", message], title: "Enter PIN to disarm",
                                               camera: rig.camera, on: screen, "the disarm pad under a warning")
    }

    /// Guided Access on as the pad appears; its end: one request, refused. Then, Malinois inactive, Guided Access on again
    /// (iOS's notice seen while inactive) and off again before the return, the activation reading it off before its
    /// notice, which comes late: one more request for that second end, and its success opens once
    /// (gpt6.3-astra-f5c4, astra's M2: the barring noted but never cleared). A guard.
    func testASecondEndSeenAtActivationBeforeItsNoticeMakesOneRequest() async throws {
        PINScreenAuthentication.guidedAccessForTesting = true
        let held = HeldAnswer()
        let phase = Phase()
        let opened = Count()
        let pad = try faceIDPad(held, opened: opened, phase: phase)
        defer { pad.close() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(held.policies.isEmpty, "none under Guided Access")
        PINScreenAuthentication.guidedAccessForTesting = false
        postGuidedAccessNotice()
        let first = await settles { held.reply != nil }
        XCTAssertTrue(first, "the first end: a request")
        held.give(false)
        let keys = await settles { pad.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(keys, "refused: the keys")
        phase.value = .inactive
        try await Task.sleep(for: .milliseconds(100))
        PINScreenAuthentication.guidedAccessForTesting = true
        postGuidedAccessNotice()
        try await Task.sleep(for: .milliseconds(100))
        PINScreenAuthentication.guidedAccessForTesting = false
        phase.value = .active
        let second = await settles { held.policies.count == 2 && held.reply != nil }
        XCTAssertTrue(second, "the second end, read at activation: a request (\(held.policies))")
        postGuidedAccessNotice()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(held.policies.count, 2, "two ends, two requests")
        held.give(true)
        let opens = await settles { opened.value == 1 }
        XCTAssertTrue(opens, "the second request's success opens, once")
    }

    /// The reset's verification screen alone, left up after its own Cancel: a success to its request then reaches no one
    /// (gpt6.3-astra-f5c5, astra's M3: the screen's own Cancel not ending its request, masked on the real path by its
    /// departure). A guard.
    func testTheResetScreensOwnCancelEndsItsRequestWhileItIsStillUp() async throws {
        let held = HeldAnswer()
        PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = true
        PINScreenAuthentication.evaluateForTesting = { policy, reply in
            held.policies.append(policy)
            held.reply = reply
        }
        let answered = Count()
        let screen = try layOut(PINRecoveryView(kind: .lostHash, replacingExistingPIN: true, countAtRequest: { 0 },
                                                onAuthenticated: { _ in answered.value += 1 }, onCancel: {})
            .environment(\.scenePhase, .active))
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "the device owner's authentication is asked")
        await press("Cancel: Reset Malinois PIN", on: screen)
        held.give(true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(answered.value, 0, "a success after the screen's own Cancel reaches no one")
    }

    /// The reset's screen leaves (another screen pushed over it) and comes back, asking again: the earlier request's
    /// success, handed to the parent past the screen's own check, grants nothing (gpt6.3-astra-f5c5: the parent at its
    /// departure). A guard.
    func testTheResetsParentDropsAnEarlierRequestsSuccessAfterItsDeparture() async throws {
        let held = HeldAnswer()
        PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = true
        PINScreenAuthentication.evaluateForTesting = { policy, reply in
            held.policies.append(policy)
            held.reply = reply
        }
        let pushed = Flag(false)
        let screen = try layOut(PushHost(pushed: pushed, content: PINContinuityView(kind: .lostHash, onWrongPIN: {},
                                                                                     onDone: {}))
            .environment(\.scenePhase, .active))
        defer { screen.close() }
        let asked = await settles { held.reply != nil }
        XCTAssertTrue(asked, "asked")
        let earlier = try XCTUnwrap(screen.recorder.actions[PINRecoveryView.successPastItsOwnCheck], "the request's success")
        pushed.on = true
        try await Task.sleep(for: .milliseconds(800))
        pushed.on = false
        let again = await settles { held.policies.count == 2 }
        XCTAssertTrue(again, "back, it asks again: \(held.policies)")
        earlier()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(screen.recorder.actions[PINContinuityView.cancelReset], "the earlier success grants nothing")
    }

    /// The Calibrated card on the small phone at the two largest standard text sizes, REC on, Guided Access off, iCloud
    /// backup off and the microphone never asked about: the unanswered microphone's line whole in view without a drag
    /// (gpt6.3-astra-f5c6, astra's M4: that line alone after the summary). A guard.
    func testTheCardShowsTheUnansweredMicrophoneLineWholeAtTheLargeTextSizes() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 0.5
        timing.calibrationReview = 60
        let rig = makeRig(timing: timing)
        rig.settings.gracePeriodSeconds = 1
        rig.settings.cloudBackup = false
        rig.settings.captureMode = .clip3
        rig.settings.clipAudio = true
        rig.camera.microphonePermission = .undetermined
        rig.camera.setRecordingActive(true)
        rig.engine.simulateGuidedAccessForTesting(on: false)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        defer { rig.engine.disarm() }
        let screens = try [DynamicTypeSize.xxLarge, .xxxLarge].map {
            ($0, try layOut(arming(rig).environment(\.dynamicTypeSize, $0), size: Self.small))
        }
        defer { screens.forEach { $0.1.close() } }
        let card = await settles(within: 10) { rig.engine.showingCalibrationReview }
        XCTAssertTrue(card, "the card")
        let clause = try XCTUnwrap(rig.engine.micUnanswered, "the microphone never asked about")
        let line = ArmCheck.unansweredMicLine(clause, on: .calibration)
        try await Task.sleep(for: .milliseconds(500))
        for (size, screen) in screens {
            screen.host.view.layoutIfNeeded()
            let view = Self.scrollViews(in: screen.window).first.map { $0.convert($0.bounds, to: screen.window) }
                ?? CGRect(origin: .zero, size: Self.small)
            let frame = try XCTUnwrap(screen.recorder.frames[line], "the line at \(size)")
            XCTAssertGreaterThanOrEqual(frame.minY, view.minY - 0.5, "at \(size): its top in view")
            XCTAssertLessThanOrEqual(frame.maxY, view.maxY + 0.5, "at \(size): whole in view: \(frame) in \(view)")
        }
    }

    /// From an armed session, the disarm, Home from the app's root, the log's own gate (its own words), the PIN, and the
    /// log open with the stack's row above its bar, the camera on (gpt6.3-astra-f5c7: the front route from the disarm).
    /// An event's detail is pushed by a row's link, which a unit test cannot press: the pushed detail's bar is checked
    /// in `testAPushedEventsShareIsBelowTheStacksRow`. The Guided Access walkthrough, which the first disarm brings over Home,
    /// is behind the owner here: with it up no button of Home's can be pressed. A guard.
    func testFromADisarmHomesLogGateAndTheLogShowTheirRows() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let seen = OnboardingState.hasSeenGuidedAccessPrompt
        OnboardingState.hasSeenGuidedAccessPrompt = true
        defer { OnboardingState.hasSeenGuidedAccessPrompt = seen }
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        let rig = makeRig()
        rig.settings.gracePeriodSeconds = 1
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        let armed = await settles(within: 10) { rig.engine.state == .armed }
        XCTAssertTrue(armed, "armed (\(rig.engine.state))")
        rig.camera.setRecordingActive(true)
        let screen = try layOut(root(rig), safeAreas: true)
        defer { screen.close() }
        rig.engine.disarm()
        let home = await settles { screen.recorder.actions[HomeView.eventLogAction] != nil }
        XCTAssertTrue(home, "Home after the disarm")
        await press(HomeView.eventLogAction, on: screen)
        let gate = await settles { screen.recorder.actions["Cancel: " + Self.logPad] != nil }
        XCTAssertTrue(gate, "the log's own gate: \(screen.recorder.actions.keys.sorted())")
        XCTAssertTrue(screen.recorder.shown.contains("REC: " + HomeView.gateBadgePlace), "the gate's row")
        await submit(Self.pin, on: screen)
        let open = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        XCTAssertTrue(open, "the log is open: \(screen.recorder.shown)")
        try await assertAboveTheBar(HomeView.stackBadgePlace, on: screen, .large)
    }

    /// An automatic re-arm's one stop pad, open from the countdown through calibration to the Calibrated card at the
    /// largest text on the small phone: in each phase a digit typed, the Guided Access line off, on and off, and the
    /// screen-recording line gone and back; the fourth digit stops the re-arm (gpt6.3-astra-f5c8: one pad across the
    /// phases, with both warnings changing and the digits partly typed). A guard.
    func testOneStopPadFollowsEveryPhaseOfALiveReArmWithItsDigits() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 6
        timing.calibrationReview = 60
        let rig = reArmingRig(grace: 8, timing: timing)
        let reArming = await settles { rig.engine.state == .arming && rig.engine.armWasAutoRecovered }
        XCTAssertTrue(reArming, "the automatic re-arm's countdown (\(rig.engine.state))")
        defer { rig.engine.disarm() }
        rig.camera.setRecordingActive(true)
        rig.engine.simulateGuidedAccessForTesting(on: false)
        let captured = Flag(true)
        let screen = try layOut(CaptureHost(captured: captured, content: RecoveryCancelPINView {}
            .environmentObject(rig.engine).environmentObject(rig.settings))
            .environment(\.dynamicTypeSize, .accessibility5), size: Self.small)
        defer { screen.close() }
        let fact = ArmingWarnings.lineReport(ArmingWarnings.stopPadPlace)
        let phases: [(String, () -> Bool)] = [
            ("the countdown", { rig.engine.state == .arming }),
            ("calibration", { rig.engine.state == .calibrating && !rig.engine.showingCalibrationReview }),
            ("the card", { rig.engine.showingCalibrationReview }),
        ]
        for ((name, reached), digit) in zip(phases, Self.pin.map(String.init)) {
            let there = await settles(within: 12, reached)
            XCTAssertTrue(there, "\(name) (\(rig.engine.state))")
            await press("PIN key " + digit, on: screen)
            rig.engine.simulateGuidedAccessForTesting(on: true)
            let gone = await settles { !screen.recorder.shown.contains(fact) }
            XCTAssertTrue(gone, "\(name): Guided Access on, the line gone")
            rig.engine.simulateGuidedAccessForTesting(on: false)
            let back = await settles { screen.recorder.shown.contains(fact) }
            XCTAssertTrue(back, "\(name): off, the line back")
            captured.on = false
            let unrecorded = await settles { !screen.recorder.shown.contains(ScreenCapture.line) }
            XCTAssertTrue(unrecorded, "\(name): the recording line gone")
            captured.on = true
            let recorded = await settles { screen.recorder.shown.contains(ScreenCapture.line) }
            XCTAssertTrue(recorded, "\(name): the recording line back")
        }
        await press("PIN key " + String(Self.pin.last ?? "0"), on: screen)
        if screen.recorder.actions["PIN key ✓"] != nil { await press("PIN key ✓", on: screen) }
        let stopped = await settles { rig.engine.state == .disarmed }
        XCTAssertTrue(stopped, "the fourth digit stops the re-arm (\(rig.engine.state))")
    }
}
