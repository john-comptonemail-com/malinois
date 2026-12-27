//
//  Item290NoiseLineTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, with the noise that persists (ADR 0127; the line's words approved by the developer, 2026-12-24): with Sound on and
//  Vision off, the arming list says what Sound misses during such a noise and what would still watch. Written before the change, red at
//  that commit.
//

import AVFoundation
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290NoiseLineTests: XCTestCase {

    // The approved words, written out: a test that read the app's own constant would pass a typo in it.
    private static let noise = "During a persistent noise, Sound can't hear quieter ones. With Vision on, the camera still watches."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290NoiseLine")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A phone on its charger with Sound and Camera on and Vision off, allowed to use both: the line's one case.
    private func phone(pro: Bool = true, _ configure: (AppSettings) -> Void = { _ in }) -> Item265ArmingPhone {
        let phone = Item265ArmingRig.phone(pro: pro) {
            $0.enabledSensors = [.touch, .motion, .audio, .camera]
            $0.gracePeriodSeconds = 60
            configure($0)
        }
        phone.engine.chargingForTesting = true
        return phone
    }

    /// Touch and Device motion on, and of the other three those that are true.
    private static func switches(sound: Bool, camera: Bool, vision: Bool) -> Set<SensorType> {
        var on: Set<SensorType> = [.touch, .motion]
        if sound { on.insert(.audio) }
        if camera { on.insert(.camera) }
        if vision { on.insert(.vision) }
        return on
    }

    private func list(_ phone: Item265ArmingPhone) -> [ArmCheck.Line] { ArmCheck.lines(phone.engine.armCheckInput) }

    private func says(_ phone: Item265ArmingPhone) -> Bool { list(phone).contains { $0.text == Self.noise } }

    /// Of the eight ways the three switches can stand, one has the line, and it is Pro's, as Sound is. Red: none has it.
    func testTheListSaysWhatSoundMissesWithVisionOff() {
        for sound in [true, false] {
            for camera in [true, false] {
                for vision in [true, false] {
                    let phone = phone { $0.enabledSensors = Self.switches(sound: sound, camera: camera, vision: vision) }
                    XCTAssertEqual(says(phone), sound && camera && !vision, "Sound \(sound), Camera \(camera), Vision \(vision): \(list(phone).map(\.text))")
                }
            }
        }
        XCTAssertFalse(says(phone(pro: false)), "Sound is Pro's")
    }

    /// Only where Vision would watch if it were on. Battery mode decides with the charger: Instant with and without it, Auto on it alone,
    /// Battery saver never; and Malinois has to be allowed to use the camera. The line comes with what was missing. Red: it never comes.
    func testTheLineIsThereOnlyWhereVisionWouldWatch() {
        let cases: [(CameraReadiness, charging: Bool, Bool)] = [(.instant, true, true), (.instant, false, true), (.auto, true, true),
                                                                (.auto, false, false), (.batterySaver, true, false), (.batterySaver, false, false)]
        for (mode, charging, expected) in cases {
            let phone = phone { $0.cameraReadiness = mode }
            phone.engine.chargingForTesting = charging
            XCTAssertEqual(says(phone), expected, "\(mode.displayName), on the charger: \(charging): \(list(phone).map(\.text))")
        }
        let refused = phone()
        for answer in [AVAuthorizationStatus.denied, .restricted, .notDetermined] {
            refused.camera.videoPermission = answer
            XCTAssertFalse(says(refused), "the camera not allowed: \(answer.rawValue)")
        }
        refused.camera.videoPermission = .authorized
        XCTAssertTrue(says(refused), "allowed")
    }

    /// Not beside a line that says that the camera fails: one iOS holds, until it lets go, one that did not start, one an earlier photo or
    /// clip still has. Where Both runs on the front camera alone the line stands: Vision would watch through that one. Red: it never comes.
    func testTheLineGoesWhileTheCameraFails() {
        let held = phone()
        held.engine.beginArming()
        defer { held.engine.cancelArming() }
        XCTAssertTrue(says(held), "\(list(held).map(\.text))")
        held.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertNotNil(held.engine.cameraNotice, "a control: the list says that iOS has the camera")
        XCTAssertFalse(says(held), "iOS has the camera: \(list(held).map(\.text))")
        held.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(says(held), "iOS let go")

        for (notice, stands) in [(MonitoringEngine.warmUpFailedNotice, false), (MonitoringEngine.stuckCameraLine, false),
                                 (MonitoringTripResponder.cameraSessionFailedNotice, false),
                                 ("A camera line written after this test", false),
                                 (MonitoringEngine.bothUnsupportedNotice, true), (MonitoringEngine.bothFallbackNotice, true)] {
            var input = phone().engine.armCheckInput
            input.cameraNotice = notice
            XCTAssertEqual(ArmCheck.lines(input).contains { $0.text == Self.noise }, stands, notice)
        }
    }

    /// Grey, since it is no fault: "Nothing to fix." may stand above it. It comes after every warning and before the alarm's line, which
    /// stays last. Red: there is no such line.
    func testItIsGreyAndStandsBeforeTheAlarmsLine() throws {
        let lines = list(phone { $0.enabledSensors.remove(.motion) })
        let line = try XCTUnwrap(lines.first { $0.text == Self.noise }, "\(lines.map(\.text))")
        XCTAssertEqual(line.level, .grey)
        XCTAssertEqual(line.systemImage, "waveform", "Sound's own picture")
        XCTAssertTrue(ArmCheck.showsNothingToFix([line]), "no fault")
        XCTAssertTrue(lines.contains { $0.level == .orange }, "a control: a warning, that Device motion is off")
        XCTAssertEqual(lines.map(\.level), lines.map(\.level).sorted(), "red, then orange, then grey")
        XCTAssertEqual(lines.suffix(2).map(\.systemImage), ["waveform", "speaker.wave.2"], "the alarm's stays last: \(lines.map(\.text))")
    }

    /// Never beside the line on Camera, nor the one on Vision's camera: however the three switches stand, at most two grey lines, the
    /// alarm's one of them. Red: with Sound and Camera on and Vision off there is the alarm's alone.
    func testAtMostTwoGreyLinesAtOnce() {
        for (camera, vision, expected) in [(true, false, "waveform"), (false, false, "video.slash"), (true, true, "eye")] {
            let phone = phone { $0.enabledSensors = Self.switches(sound: true, camera: camera, vision: vision) }
            let grey = list(phone).filter { $0.level == .grey }
            XCTAssertEqual(grey.map(\.systemImage), [expected, "speaker.wave.2"], "Camera \(camera), Vision \(vision): \(grey.map(\.text))")
        }
    }

    /// The first arming screen and the countdown both show it, and it comes and goes with Vision's switch. Red: neither has it.
    func testBothArmingScreensShowTheLine() throws {
        let phone = phone()
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertTrue(try screen(phone).contains(Self.noise), "the first screen")
        phone.settings.enabledSensors.insert(.vision)
        XCTAssertFalse(try screen(phone).contains(Self.noise), "Vision on")
        phone.settings.enabledSensors.remove(.vision)
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "a control: the countdown")
        XCTAssertTrue(try screen(phone).contains(Self.noise), "the countdown")
    }

    /// The charger pulled out and plugged in again while the list is up, in Auto, on the first screen and on the countdown: the line goes and
    /// comes back by itself. iOS's own notice says so, and nothing else is told. Red: it is never there.
    func testTheLineFollowsTheChargerWhileTheListIsUp() async throws {
        let phone = phone { $0.cameraReadiness = .auto }
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "a scene - a control")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 402, height: 874))
        window.rootViewController = UIHostingController(rootView: ArmingView().environmentObject(phone.engine).environmentObject(phone.entitlements)
            .environmentObject(phone.settings).environment(\.onScreenRecorder, recorder))
        window.isHidden = false
        phone.engine.beginArming()
        defer {
            phone.engine.cancelArming()
            window.isHidden = true
            window.rootViewController = nil
        }
        for place in ["the first screen", "the countdown"] {
            let there = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(Self.noise) }
            XCTAssertTrue(there, "\(place), on the charger: \(recorder.shown)")
            IOSNotice.charger(false, phone.engine)
            let gone = await Item265Rig.waitUntil(timeout: 5) { !recorder.shown.contains(Self.noise) }
            XCTAssertTrue(gone, "\(place), pulled out")
            IOSNotice.charger(true, phone.engine)
            let back = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(Self.noise) }
            XCTAssertTrue(back, "\(place), plugged in again: \(recorder.shown)")
            if phone.engine.state != .arming { phone.engine.confirmGuidedAccessAndStartGrace() }
        }
        XCTAssertEqual(phone.engine.state, .arming, "a control: the second was the countdown")
    }

    private func screen(_ phone: Item265ArmingPhone) throws -> [String] {
        try shownOnScreen(ArmingView().environmentObject(phone.engine).environmentObject(phone.entitlements)
            .environmentObject(phone.settings)).shown
    }
}
