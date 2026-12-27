//
//  Item265MicrophoneAskTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6, part 1 (docs/design/arming-share-settings.md, section 1; ADR 0115, changing ADR 0011's
//  decision 3): one pure rule gives the armed session's needs (the camera, Sound and clips with sound); the owner's ARM
//  tap asks for the microphone after the camera's question when Sound or clips need it, iOS has never asked and Guided
//  Access is off; under Guided Access the owner's tap shows the microphone's box (W3) beside the camera's (W4), an
//  automatic re-arm none; a camera or microphone still unanswered gets a line (W5, W6) with the step its screen allows;
//  Settings says when a permission is unanswered (W1, W2, W25, W30) and its Both caption follows the camera the armed
//  session would use (W29); a clip's sound stays the grant's alone. The test's camera answers for the microphone.
//  Written before the change, red at that commit. The first TestFlight candidate's look (2026-12-07) adds its words
//  (A1 to A3) and guards for the gaps its reviewers found.
//

import AVFoundation
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item265MicrophoneAskTests: XCTestCase {
    static let w1 = "Microphone access hasn't been allowed yet, so clips have no sound. Malinois asks for it at an ARM tap "
        + "that needs it, with Guided Access off."
    static let w2 = "Microphone access hasn't been allowed yet, so the Sound tripwire can't listen. Malinois asks for it "
        + "at an ARM tap that needs it, with Guided Access off."
    static let w25 = "Camera access hasn't been allowed yet, so no photo or clip can be captured. Malinois asks for it at an "
        + "ARM tap that needs it, with Guided Access off."
    /// W28 and W29 as the candidate's look changed them (gpt6.2-astra-4; the owner, 2026-12-07: "A, wording approved").
    static let w28 = "With the camera on Both, clips of both cameras are video only and will not contain audio. If the "
        + "iPhone can't run the two cameras at once, the front camera records alone, and its clip can have sound if "
        + "Record audio in clips is on and the microphone is allowed. If one camera's recording fails or stops while "
        + "both run, the other's clip is saved, without sound."
    static let w29 = "With the camera on Both, clips of both cameras are video only: recording both cameras at once leaves "
        + "no room for the microphone. If the iPhone can't run the two cameras at once, the front camera records "
        + "alone, and its clip can have sound if this is on and the microphone is allowed. If one camera's recording "
        + "fails or stops while both run, the other's clip is saved, without sound."
    /// The Camera picker's caption with Both, in a clip mode (A1).
    static let bothPickerCaption = "Captures the front and rear cameras simultaneously. Video only; clips of both cameras "
        + "will not contain audio."
    /// A2, under the capture Mode picker while the response is Siren and the mode is a clip (gpt6.2-astra-2).
    static let sirenClipNote = "Siren mode takes photos instead of clips, so the clip settings apply "
        + "when Tripwire Response is Alert or Stealth."
    static let w30 = "Clips are video only. Turn this on to add sound from the microphone; iOS asks for microphone access "
        + "the first time you turn it on with Guided Access off."
    /// With clip audio off, the microphone allowed, and refused (the end look's astra-1; "wording approved").
    static let clipAudioOffAllowed = "Clips are video only. Turn this on to add sound from the microphone."
    static let clipAudioOffRefused = "Clips are video only. Microphone access is off for Malinois in iOS Settings, so turning "
        + "this on adds no sound until you allow it under iOS Settings → Apps → Malinois."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Microphone")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private typealias Rig = Item265ArmingRig

    // MARK: - (a) The rule

    private func needs(_ sensors: Set<SensorType>, pro: Bool = true, mode: ResponseMode = .alert,
                       capture: CaptureMode = .clip3, position: CameraChoice = .front, multiCam: Bool = false,
                       clipAudio: Bool = true, cameraAllowed: Bool = true) -> ArmNeeds {
        let settings = AppSettings(alarm: true)
        settings.enabledSensors = sensors
        settings.responseMode = mode
        settings.captureMode = capture
        settings.cameraPosition = position
        settings.clipAudio = clipAudio
        return ArmNeeds.forArm(settings: settings, pro: pro, multiCam: multiCam, cameraAllowed: cameraAllowed)
    }

    /// The armed session's needs, from Pro as it answers now and the settings it gives. Red: nothing needed.
    func testTheNeedsOfTheArmAboutToStart() {
        XCTAssertTrue(needs([.touch, .audio]).sound, "Pro with Sound: Sound")
        XCTAssertFalse(needs([.touch, .audio], pro: false).sound, "free with Sound saved: none (Settings' \"needs Pro\")")
        XCTAssertTrue(needs([.touch, .camera]).clips, "clips with sound")
        XCTAssertTrue(needs([.touch, .camera]).camera, "the camera, Camera on")
        let both = needs([.touch, .camera], position: .both, multiCam: true)
        XCTAssertFalse(both.clips, "Both on a two-camera phone: its clips have no sound")
        // Unasked, those clips would be silent and nothing would say so (BACKLOG 290, the audit's 309).
        XCTAssertTrue(needs([.touch, .camera], position: .both).clips, "Both on a one-camera phone: the front camera's clips have sound")
        XCTAssertFalse(needs([.touch, .camera], cameraAllowed: false).microphone, "a camera refused or unanswered, Sound off: none")
        XCTAssertTrue(needs([.touch, .camera, .audio], cameraAllowed: false).sound, "with Sound on: Sound")
        XCTAssertFalse(needs([.touch, .camera], mode: .siren).clips, "Siren mode's captures are photos")
        XCTAssertFalse(needs([.touch, .camera], clipAudio: false).clips, "Record audio in clips off")
        XCTAssertFalse(needs([.touch, .vision]).camera, "Vision saved with Camera off: no camera need (-34)")
        XCTAssertEqual(needs([.touch, .camera, .audio]).micClause, .both)
        XCTAssertEqual(needs([.touch, .audio]).micClause, .sound)
        XCTAssertEqual(needs([.touch, .camera]).micClause, .clips)
    }

    // MARK: - (b) The ARM tap's questions

    private func phone(mic: CameraController.MicrophonePermission = .undetermined,
                       video: AVAuthorizationStatus = .authorized,
                       _ configure: (AppSettings) -> Void) -> Item265ArmingPhone {
        let camera = FakeCamera()
        camera.microphonePermission = mic
        camera.videoPermission = video
        return Rig.phone(camera: camera, configure)
    }

    /// Sound on, Guided Access off, iOS never asked: one question, after the camera's when both are due. Red: never.
    func testTheARMTapAsksForTheMicrophoneAfterTheCamera() {
        let phone = phone(video: .notDetermined) { $0.enabledSensors = [.touch, .camera, .audio] }
        var order: [String] = []
        phone.camera.duringVideoAccessRequest = { order.append("camera") }
        phone.camera.duringMicrophoneAccessRequest = { order.append("microphone") }
        phone.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { phone.engine.state != .disarmed }, timeout: 3), "the arming begins")
        XCTAssertEqual(order, ["camera", "microphone"], "the camera's question first")
        XCTAssertEqual(phone.camera.microphoneAccessRequests, 1)
        phone.engine.cancelArming()
    }

    /// Clips with Record audio in clips on: the same question. Red: never.
    func testClipsWithSoundAskToo() {
        let phone = phone { $0.enabledSensors = [.touch, .camera]; $0.captureMode = .clip3; $0.clipAudio = true }
        phone.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { phone.engine.state != .disarmed }, timeout: 3))
        XCTAssertEqual(phone.camera.microphoneAccessRequests, 1)
        phone.engine.cancelArming()
    }

    /// Guided Access turned on during the camera's question, the engine not told: the ARM tap reads it again after that
    /// question, and the microphone's is not asked (a guard: asked were it not read again; the end look's astra-20). An
    /// answered microphone is not asked (a control).
    func testNoQuestionUnderGuidedAccessOrOnceAnswered() {
        let phone = phone(video: .notDetermined) { $0.enabledSensors = [.touch, .camera, .audio] }
        phone.camera.duringVideoAccessRequest = { phone.engine.setGuidedAccessAnswerForTesting(on: true) }
        phone.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { phone.engine.state != .disarmed }, timeout: 3))
        XCTAssertEqual(phone.camera.microphoneAccessRequests, 0, "not asked under Guided Access")
        phone.engine.cancelArming()
        let answered = self.phone(mic: .denied) { $0.enabledSensors = [.touch, .audio] }
        answered.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { answered.engine.state != .disarmed }, timeout: 3))
        XCTAssertEqual(answered.camera.microphoneAccessRequests, 0, "answered: not asked")
        answered.engine.cancelArming()
    }

    /// Never asked at the countdown, by an automatic re-arm or by Test sensors with its real warm-up (-21; controls).
    func testNothingElseAsks() {
        let phone = phone { $0.enabledSensors = [.touch, .camera, .audio]; $0.captureMode = .clip3; $0.clipAudio = true }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(Rig.pump(until: { phone.engine.state == .armed }, timeout: 5))
        phone.engine.disarm()
        phone.engine.startDryRun()
        phone.engine.warmCameraForTestSensors()
        phone.engine.stopDryRun()
        XCTAssertEqual(phone.camera.microphoneAccessRequests, 0, "the countdown, the arm and Test sensors asked nothing")
    }

    /// Settings' switches ask only with Guided Access off (-52). Red: asked under Guided Access.
    func testSettingsSwitchesAskOnlyWithGuidedAccessOff() {
        XCTAssertTrue(SettingsView.asksForMicrophone(switchedOn: true, guidedAccessOn: false))
        XCTAssertFalse(SettingsView.asksForMicrophone(switchedOn: true, guidedAccessOn: true), "under Guided Access")
        XCTAssertFalse(SettingsView.asksForMicrophone(switchedOn: false, guidedAccessOn: false))
    }

    /// A refusal at the question still arms, with today's denied notice; a grant attaches the microphone to clips. Red:
    /// no question.
    func testARefusalArmsWithTheDeniedNoticeAndAGrantGivesClipsSound() {
        let refused = phone { $0.enabledSensors = [.touch, .camera]; $0.captureMode = .clip3; $0.clipAudio = true }
        refused.camera.microphoneAccessAnswer = .denied
        refused.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { refused.engine.state == .guidedAccessCheck }, timeout: 3), "armed")
        XCTAssertTrue(refused.engine.audioNotice?.hasPrefix("Microphone access is denied") ?? false,
                      "the denied notice: \(refused.engine.audioNotice ?? "none")")
        refused.engine.cancelArming()
        let granted = phone { $0.enabledSensors = [.touch, .camera]; $0.captureMode = .clip3; $0.clipAudio = true }
        granted.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { granted.engine.state == .guidedAccessCheck }, timeout: 3))
        granted.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(Rig.pump(until: { granted.engine.state == .armed }, timeout: 5))
        XCTAssertTrue(granted.camera.clipAudio, "the clip session attaches the microphone")
        granted.engine.disarm()
    }

    /// The camera refused at the ARM tap, clips with sound the only need: no microphone question, as no clip can be
    /// captured; the camera allowed, one (a control; the end look's astra-18).
    func testACameraRefusedAtTheTapLeavesClipsNoQuestion() {
        for (answer, asked) in [(AVAuthorizationStatus.denied, 0), (.authorized, 1)] {
            let phone = phone(video: .notDetermined) {
                $0.enabledSensors = [.touch, .camera]; $0.captureMode = .clip3; $0.clipAudio = true
            }
            phone.camera.videoAccessAnswer = answer
            phone.engine.armAfterPINCheck()
            XCTAssertTrue(Rig.pump(until: { phone.engine.state != .disarmed }, timeout: 3), "camera \(answer.rawValue)")
            XCTAssertEqual(phone.camera.microphoneAccessRequests, asked, "camera \(answer.rawValue)")
            phone.engine.cancelArming()
        }
    }

    /// With the camera on Both, the clip session's microphone follows the grant alone, which Both's single-camera
    /// fallback would use: granted, attached; never asked, not attached and no question (-33). No camera fails here.
    func testBothsFallbackUsesTheGrantAlone() {
        for (mic, attached) in [(CameraController.MicrophonePermission.granted, true), (.undetermined, false)] {
            let camera = FakeCamera()
            camera.supportsMultiCam = true
            camera.microphonePermission = mic
            let phone = Rig.phone(camera: camera) {
                $0.enabledSensors = [.touch, .camera]; $0.captureMode = .clip3; $0.clipAudio = true; $0.cameraPosition = .both
                $0.cameraReadiness = .instant
            }
            Rig.arm(phone)
            XCTAssertEqual(phone.camera.clipAudio, attached, "\(mic): the grant decides")
            XCTAssertEqual(phone.camera.microphoneAccessRequests, 0, "\(mic): no question")
            phone.engine.disarm()
        }
    }

    // MARK: - (c) The boxes

    private func lines(_ phone: Item265ArmingPhone) -> [ArmCheck.Line] { ArmCheck.lines(phone.engine.armCheckInput) }

    /// Under Guided Access at the owner's tap: the microphone's box with the clause for what needs it, beside the camera's
    /// when Sound needs it, neither promising the other's tripwires (-32, t.4); each names the Home button beside the
    /// side button (the candidate's look, gpt6.2-astra-3). Red.
    func testTheBoxesAtTheOwnersTapUnderGuidedAccess() {
        let sound = phone { $0.enabledSensors = [.touch, .audio] }
        sound.engine.simulateGuidedAccessForTesting(on: true)
        sound.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { sound.engine.state == .guidedAccessCheck }, timeout: 3))
        let box = lines(sound).first { $0.title == "Allow the microphone first" }
        XCTAssertEqual(box?.text, "iOS can't show the microphone permission while Guided Access is on, so the Sound tripwire "
                       + "can't listen yet. Tap Cancel, end Guided Access (triple-click the side (or Home) button), tap ARM "
                       + "again and allow the microphone, then start Guided Access.")
        sound.engine.cancelArming()
        let both = phone(video: .notDetermined) {
            $0.enabledSensors = [.touch, .camera, .audio]; $0.captureMode = .clip3; $0.clipAudio = true
        }
        both.engine.simulateGuidedAccessForTesting(on: true)
        both.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { both.engine.state == .guidedAccessCheck }, timeout: 3))
        let camera = lines(both).first { $0.title == "Allow the camera first" }
        XCTAssertEqual(camera?.text, "iOS can't show the camera permission while Guided Access is on, so no photo or clip can "
                       + "be captured yet. Tap Cancel, end Guided Access (triple-click the side (or Home) button), tap ARM "
                       + "again and allow the camera, then start Guided Access.", "W4: no promise of the other tripwires")
        XCTAssertTrue(lines(both).first { $0.title == "Allow the microphone first" }?.text
                        .contains("so the Sound tripwire can't listen yet.") ?? false, "Sound's clause alone")
        both.engine.cancelArming()
        let clips = phone(video: .notDetermined) { $0.enabledSensors = [.touch, .camera]; $0.captureMode = .clip3; $0.clipAudio = true }
        clips.engine.simulateGuidedAccessForTesting(on: true)
        clips.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { clips.engine.state == .guidedAccessCheck }, timeout: 3))
        XCTAssertFalse(lines(clips).contains { $0.title == "Allow the microphone first" },
                       "clips alone, the camera's question stopped too: no microphone box")
        clips.engine.cancelArming()
    }

    /// Guided Access ended on the arming screen after the owner's tap was stopped: no box telling them to end it, but the
    /// line with this screen's step, for the microphone and for the camera (the end look's astra-3). Red: the boxes stay.
    func testTheBoxesGoWhenGuidedAccessEnds() {
        let sound = phone { $0.enabledSensors = [.touch, .audio] }
        sound.engine.simulateGuidedAccessForTesting(on: true)
        sound.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { sound.engine.state == .guidedAccessCheck }, timeout: 3))
        XCTAssertTrue(lines(sound).contains { $0.title == "Allow the microphone first" }, "the box under Guided Access")
        sound.engine.simulateGuidedAccessForTesting(on: false)
        XCTAssertFalse(lines(sound).contains { $0.title == "Allow the microphone first" }, "no box once it ended")
        XCTAssertTrue(lines(sound).contains { $0.text == ArmCheck.unansweredMicLine(.sound, on: .ownArm) },
                      "W6 with the owner's arm's step: \(lines(sound).map(\.text))")
        sound.engine.cancelArming()
        let camera = phone(video: .notDetermined) { $0.enabledSensors = [.touch, .camera] }
        camera.engine.simulateGuidedAccessForTesting(on: true)
        camera.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { camera.engine.state == .guidedAccessCheck }, timeout: 3))
        XCTAssertTrue(lines(camera).contains { $0.title == "Allow the camera first" }, "the box under Guided Access")
        camera.engine.simulateGuidedAccessForTesting(on: false)
        XCTAssertFalse(lines(camera).contains { $0.title == "Allow the camera first" }, "no box once it ended")
        XCTAssertTrue(lines(camera).contains { $0.text == ArmCheck.unansweredCameraLine(on: .ownArm) },
                      "W5 with the owner's arm's step: \(lines(camera).map(\.text))")
        camera.engine.cancelArming()
    }

    /// The other places that tell the owner to triple-click name the Home button beside the side button too, as the
    /// arming screen's own steps do: an iPhone SE's is its Home button (the candidate's look, gpt6.2-astra-3). The boxes'
    /// words are the test above's. Red: "the side button" alone.
    func testEveryTripleClickNamesTheHomeButtonToo() {
        XCTAssertEqual(AppLinks.footer(guidedAccessActive: true), "Links open in Safari. Guided Access is on, so end it first "
                       + "(triple-click the side (or Home) button) - or long-press a row to copy its address.", "the links")
        XCTAssertEqual(PINRecoveryView.guidedAccessBlockedLine, "End Guided Access first (triple-click the side (or Home) "
                       + "button) - iOS won't show the verification screen while it's on. Then tap Try Again.",
                       "the PIN's verification")
        XCTAssertEqual(GuidedAccessPromptView.armingStep, "Then whenever you arm Malinois: tap ARM first, and on the arming "
                       + "screen triple-click the side (or Home) button and tap Start.", "the Guided Access setup's steps")
    }

    // MARK: - (d) The lines, by screen

    /// W5 and W6 with each screen's step, never naming Guided Access as the reason (-21, -32). Red.
    func testTheUnansweredLinesNameTheStepEachScreenAllows() {
        let steps: [(ArmCheck.PermissionScreen, String)] = [
            (.home, "To allow it, tap ARM with Guided Access off."),
            (.ownArm, "To allow it, tap Cancel, end Guided Access if it's on, and tap ARM again."),
            (.reArmCountdown, "To allow it, tap Cancel and enter your PIN, then tap ARM with Guided Access off."),
            (.calibration, "To allow it, once armed, disarm, then tap ARM with Guided Access off."),
        ]
        for (screen, step) in steps {
            XCTAssertEqual(ArmCheck.unansweredCameraLine(on: screen),
                           "The camera hasn't been allowed yet, so no photo or clip can be captured. " + step, "\(screen)")
            XCTAssertEqual(ArmCheck.unansweredMicLine(.both, on: screen),
                           "Microphone access hasn't been allowed yet, so clips have no sound and the Sound tripwire can't "
                           + "listen. " + step, "\(screen)")
            XCTAssertFalse(ArmCheck.unansweredCameraLine(on: screen).contains("can't ask while Guided Access"))
        }
    }

    /// An automatic re-arm made no question: no box, and its countdown's line names its own step (s.1). Red: the
    /// camera's box, and "End Guided Access".
    func testAnAutomaticReArmShowsNoBox() async throws {
        UserDefaults.standard.set(true, forKey: MonitoringEngine.pendingReArmKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: "com.malinois.recovery.lastAt")
        let camera = FakeCamera()
        camera.videoPermission = .notDetermined
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.enabledSensors = [.touch, .camera]
        let entitlements = ProEntitlements.unresolvedForTesting()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(), cloud: CloudExfiltrator(),
                                                          camera: camera, entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        engine.simulateGuidedAccessForTesting(on: true)
        entitlements.resolveForTesting(as: .trial)
        let counting = await Item265Rig.waitUntil(timeout: 5) { engine.state == .arming }
        XCTAssertTrue(counting, "the automatic re-arm counts down")
        let shown = ArmCheck.lines(engine.armCheckInput)
        XCTAssertFalse(shown.contains { $0.title == "Allow the camera first" }, "no box")
        XCTAssertTrue(shown.contains { $0.text == ArmCheck.unansweredCameraLine(on: .reArmCountdown) },
                      "the line with its countdown's step: \(shown.map(\.text))")
        engine.disarm()
    }

    /// Home's lines after a cancelled arm, once the owner answers iOS or switches off what needed it: gone at the return
    /// to the screen, the microphone's (granted, or Sound off) and the camera's (allowed) (the end look's astra-2). Red:
    /// the last arm's lines until the next arm.
    func testHomesLinesGoOnceAnsweredOrNoLongerNeeded() {
        for change in ["the microphone granted", "Sound off"] {
            let phone = phone { $0.enabledSensors = [.touch, .audio] }
            phone.engine.simulateGuidedAccessForTesting(on: true)
            phone.engine.armAfterPINCheck()
            XCTAssertTrue(Rig.pump(until: { phone.engine.state == .guidedAccessCheck }, timeout: 3))
            phone.engine.cancelArming()
            XCTAssertEqual(phone.engine.micUnanswered, .sound, "\(change): Home's line after the cancel")
            if change == "Sound off" {
                phone.settings.enabledSensors = [.touch]
            } else {
                phone.camera.microphonePermission = .granted
            }
            phone.engine.handleScenePhase(true)
            XCTAssertNil(phone.engine.micUnanswered, "\(change): gone at the return")
        }
        let camera = phone(video: .notDetermined) { $0.enabledSensors = [.touch, .camera] }
        camera.engine.simulateGuidedAccessForTesting(on: true)
        camera.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { camera.engine.state == .guidedAccessCheck }, timeout: 3))
        camera.engine.cancelArming()
        XCTAssertTrue(camera.engine.cameraUnanswered, "the camera's line after the cancel")
        camera.camera.videoPermission = .authorized
        camera.engine.handleScenePhase(true)
        XCTAssertFalse(camera.engine.cameraUnanswered, "gone at the return")
    }

    /// Home's microphone line follows what still needs the microphone: clips and Sound after the cancel, then clips alone
    /// at the return once Sound is switched off (the candidate's look, gpt6.2-astra-11). Passes at red: a guard against
    /// the line keeping its clause while anything still needs the microphone.
    func testHomesMicrophoneLineMovesToWhatStillNeedsIt() {
        let phone = phone { $0.enabledSensors = [.touch, .camera, .audio]; $0.captureMode = .clip3; $0.clipAudio = true }
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.armAfterPINCheck()
        XCTAssertTrue(Rig.pump(until: { phone.engine.state == .guidedAccessCheck }, timeout: 3))
        phone.engine.cancelArming()
        XCTAssertEqual(phone.engine.micUnanswered, .both, "clips and Sound after the cancel")
        phone.settings.enabledSensors = [.touch, .camera]
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.micUnanswered, .clips, "clips alone at the return")
    }

    /// A return to the screen adds no line where there was none: the camera and the microphone never asked, both
    /// needed, no arm yet (the candidate's look, Gemini 4 Neon-2). Passes at red: a guard; only an arm adds a line.
    func testAReturnToTheScreenAddsNoLine() {
        let phone = phone(video: .notDetermined) { $0.enabledSensors = [.touch, .camera, .audio] }
        phone.engine.handleScenePhase(true)
        XCTAssertFalse(phone.engine.cameraUnanswered, "no camera line")
        XCTAssertNil(phone.engine.micUnanswered, "no microphone line")
    }

    /// A return to the screen while armed changes no line, though the camera and the microphone were allowed meanwhile:
    /// the armed session's lines stand until the disarm (the candidate's look, Gemini 4 Neon-3). Passes at red: a guard;
    /// the return's refresh runs only while disarmed.
    func testAReturnWhileArmedChangesNoLine() {
        let phone = phone(video: .notDetermined) { $0.enabledSensors = [.touch, .camera, .audio] }
        Rig.arm(phone)   // the owner's arm with Guided Access off: its lines, and no question at the countdown
        defer { phone.engine.disarm() }
        XCTAssertTrue(phone.engine.cameraUnanswered, "the arm's camera line")
        XCTAssertEqual(phone.engine.micUnanswered, .sound, "the arm's microphone line")
        phone.camera.videoPermission = .authorized
        phone.camera.microphonePermission = .granted
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(phone.engine.cameraUnanswered, "the camera's, unchanged while armed")
        XCTAssertEqual(phone.engine.micUnanswered, .sound, "the microphone's, unchanged while armed")
    }

    /// Closing Settings, opened from Home through its PIN, takes away Home's line for what was switched off there: Home
    /// reads its lines again when the sheet closes (the candidate's look, Gemini 4 Neon-4). Settings' Done is pressed as
    /// a test presses Home's buttons. Red: a test cannot press Done.
    func testClosingSettingsTakesAwayALineSwitchedOffThere() async throws {
        try XCTSkipUnless(KeychainService.setPIN(Self.pin), "Keychain unavailable in this build")
        defer { KeychainService.wipeStalePINData() }
        let unasked = FakeCamera()
        unasked.microphonePermission = .undetermined
        let phone = Rig.phone(pro: false, camera: unasked) {   // free: nothing leaves for CloudKit
            $0.enabledSensors = [.touch, .camera]; $0.captureMode = .clip3; $0.clipAudio = true
        }
        phone.engine.cloudFetchForTesting = { _ in ([], true) }   // Home's pulls read nothing
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.armAfterPINCheck()
        let stopped = await Item265Rig.waitUntil(timeout: 3) { phone.engine.state == .guidedAccessCheck }
        XCTAssertTrue(stopped, "the arm's first screen")
        phone.engine.cancelArming()
        phone.engine.simulateGuidedAccessForTesting(on: false)
        XCTAssertEqual(phone.engine.micUnanswered, .clips, "Home's line after the cancel")
        let screen = try layOut(HomeView()
            .environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.engine.cloud)
            .environmentObject(phone.store).environmentObject(phone.entitlements).environmentObject(CameraController()))
        defer { screen.close() }
        await press(HomeView.settingsAction, on: screen)
        let padUp = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(padUp, "Settings' PIN pad: \(screen.recorder.shown)")
        for digit in Self.pin.map(String.init) { await press("PIN key " + digit, on: screen) }
        if screen.recorder.actions["PIN key ✓"] != nil { await press("PIN key ✓", on: screen) }
        let open = await settles { screen.recorder.actions[SettingsView.doneAction] != nil }
        XCTAssertTrue(open, "Settings open, its Done offered: \(screen.recorder.actions.keys.sorted())")
        guard open else { return }
        phone.settings.clipAudio = false   // Record audio in clips switched off there
        XCTAssertEqual(phone.engine.micUnanswered, .clips, "the line while Settings is open")
        await press(SettingsView.doneAction, on: screen)
        let gone = await settles { phone.engine.micUnanswered == nil }
        XCTAssertTrue(gone, "gone once Settings closed")
    }

    // MARK: - (e) Settings, and the arming list's Both caption

    /// W1 under clip audio and W2 under Sound with the microphone unanswered, W25 under Camera with the camera
    /// unanswered, W30 with clip audio off; with clip audio off and the microphone answered, the end look's two captions
    /// (astra-1; red); with it on and answered, today's words (controls).
    func testSettingsSaysWhenAPermissionIsUnanswered() {
        XCTAssertEqual(SettingsView.clipAudioCaption(clipAudio: true, mic: .undetermined, bothShown: false), Self.w1)
        XCTAssertEqual(SettingsView.clipAudioCaption(clipAudio: false, mic: .undetermined, bothShown: false), Self.w30)
        XCTAssertEqual(SettingsView.clipAudioCaption(clipAudio: false, mic: .granted, bothShown: false),
                       Self.clipAudioOffAllowed, "off, allowed: no question promised (the end look's astra-1)")
        XCTAssertEqual(SettingsView.clipAudioCaption(clipAudio: false, mic: .denied, bothShown: false),
                       Self.clipAudioOffRefused, "off, refused: where to allow it")
        XCTAssertEqual(SettingsView.clipAudioCaption(clipAudio: true, mic: .granted, bothShown: false),
                       "Clips include sound from the microphone.", "a control")
        XCTAssertTrue(SettingsView.clipAudioCaption(clipAudio: true, mic: .denied, bothShown: false)
                        .hasPrefix("Microphone access is off for Malinois"), "a control")
        XCTAssertEqual(SettingsView.soundCaption(mic: .undetermined), Self.w2)
        XCTAssertNil(SettingsView.soundCaption(mic: .granted), "a control")
        XCTAssertEqual(SettingsView.cameraCaption(video: .notDetermined), Self.w25)
        XCTAssertNil(SettingsView.cameraCaption(video: .authorized), "a control")
    }

    /// Settings' Both caption only when the camera the armed session would use is Both on a phone that records both
    /// (W29, -62); Both saved without Pro: the single-camera captions. Red: read from the saved choice.
    func testSettingsBothCaptionFollowsTheCameraInUse() {
        XCTAssertTrue(SettingsView.bothCaptionShown(saved: .both, pro: true, multiCam: true))
        XCTAssertFalse(SettingsView.bothCaptionShown(saved: .both, pro: false, multiCam: true), "free: the front camera")
        XCTAssertFalse(SettingsView.bothCaptionShown(saved: .both, pro: true, multiCam: false))
        XCTAssertEqual(SettingsView.clipAudioCaption(clipAudio: true, mic: .granted, bothShown: true), Self.w29)
    }

    /// The Camera picker's caption with Both saved: the two cameras' sentence only when the armed session would use
    /// Both, its clips' words those of the candidate's look (A1); a free phone, which uses the front camera, none; a phone
    /// that cannot record both, its sentence as before (the end look's astra-4). Red: "clips will not contain audio".
    func testTheCameraPickersCaptionFollowsTheCameraInUse() {
        let both = Self.bothPickerCaption
        XCTAssertEqual(SettingsView.bothPickerCaption(saved: .both, pro: true, multiCam: true, clip: true), both)
        XCTAssertNil(SettingsView.bothPickerCaption(saved: .both, pro: false, multiCam: true, clip: true),
                     "free: the front camera")
        XCTAssertEqual(SettingsView.bothPickerCaption(saved: .both, pro: false, multiCam: false, clip: true),
                       "This device doesn't support multi-cam - “Both” will capture the front camera only.", "as before")
        XCTAssertNil(SettingsView.bothPickerCaption(saved: .front, pro: true, multiCam: true, clip: true), "not Both")
    }

    /// The Camera picker's caption with Both saved in photo mode: the two cameras' sentence without the clips' words (the
    /// candidate's look, Gemini 4 Neon-5). Passes at red: a guard against the clips' caption in photo mode.
    func testTheCameraPickersCaptionInPhotoMode() {
        XCTAssertEqual(SettingsView.bothPickerCaption(saved: .both, pro: true, multiCam: true, clip: false),
                       "Captures the front and rear cameras simultaneously.")
    }

    /// Settings' Camera caption as the screen shows it, with Both and a clip mode saved on a phone that records both
    /// cameras at once: none on a free phone, whose armed session uses the front camera; the two cameras' sentence with
    /// Pro (a control). Settings asks the engine's camera whether the phone records both, as the arm does, so the test's
    /// camera answers (the candidate's look, gpt6.2-astra-12). Red: Settings asked the hardware, and the simulator records
    /// one camera.
    func testSettingsShowsTheTwoCamerasCaptionOnlyWhenTheArmWouldUseBoth() throws {
        for (status, shown) in [(ProEntitlements.Status.free, false), (.trial, true)] {
            let camera = FakeCamera()
            camera.supportsMultiCam = true
            let screen = try settingsShownOnScreen(.capture, status: status, camera: camera) {
                $0.cameraPosition = .both; $0.captureMode = .clip3; $0.enabledSensors = [.touch, .camera]
            }
            XCTAssertEqual(screen.contains(Self.bothPickerCaption), shown, "\(status): \(screen)")
        }
    }

    /// A2: under the capture Mode picker, while the response is Siren and the mode is a clip, Settings says that Siren
    /// mode takes photos and where the clip settings apply (the candidate's look, gpt6.2-astra-2): shown with Siren and a
    /// clip (a control), not with Alert or Stealth, nor with photos. Red: no such line.
    func testSettingsSaysSirenModeTakesPhotosBesideTheClipSettings() throws {
        let cases: [(ResponseMode, CaptureMode, Bool)] = [(.siren, .clip3, true), (.alert, .clip3, false),
                                                          (.stealth, .clip3, false), (.siren, .photo, false)]
        for (response, capture, shown) in cases {
            let screen = try settingsShownOnScreen(.capture) { $0.responseMode = response; $0.captureMode = capture }
            XCTAssertEqual(screen.contains(Self.sirenClipNote), shown, "\(response), \(capture): \(screen)")
        }
    }

    /// W28, the arming list's caption with the camera on Both (-55, -62; the candidate's look's A1). Red: today's words.
    func testTheArmingListsBothCaption() {
        XCTAssertEqual(ArmingView.bothCaption, Self.w28)
    }

    // MARK: - Home laid out, for the Settings sheet's close

    private static let pin = "4821"

    /// A screen laid out in a window that stays up until `close()`, with what it reports (item 122's pattern).
    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        /// Whatever the screen still has up goes with it.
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

    /// Presses the key or button `label` names on the laid-out screen, once it is offered.
    private func press(_ label: String, on screen: Screen) async {
        let up = await settles { screen.recorder.actions[label] != nil }
        XCTAssertTrue(up, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())")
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
}
