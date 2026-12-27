//
//  Item290VisionLensLineTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, from the look at the default settings (docs/design/1.17/settings-defaults.md, its point 2; the developer,
//  2026-12-23): with Vision on, the arming list says which camera it watches through. On a phone lying face down the front camera,
//  the default, sees only the table, and nothing said so before the arm. Written before the change, red at that commit.
//

import AVFoundation
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290VisionLensLineTests: XCTestCase {

    // The approved words, written out: a test that read the app's own constants would pass a typo in them.
    private static let front = "Vision watches through the front camera. With this iPhone face down, it sees only the table."
    private static let rear = "Vision watches through the rear camera."
    private static let auto = "Vision watches through the front camera, or through the rear one while this iPhone lies face down."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290VisionLens")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A phone on its charger with Vision and Camera on, which Vision will watch from.
    private func phone(pro: Bool = true, camera: FakeCamera = FakeCamera(),
                       _ configure: (AppSettings) -> Void = { _ in }) -> Item265ArmingPhone {
        let phone = Item265ArmingRig.phone(pro: pro, camera: camera) {
            $0.enabledSensors = [.touch, .motion, .vision, .camera]
            $0.gracePeriodSeconds = 60
            configure($0)
        }
        phone.engine.chargingForTesting = true
        return phone
    }

    private func list(_ phone: Item265ArmingPhone) -> [ArmCheck.Line] { ArmCheck.lines(phone.engine.armCheckInput) }

    /// What the list says of the camera Vision watches through: none, or one of the three lines.
    private func lensLines(_ lines: [ArmCheck.Line]) -> [String] {
        lines.map(\.text).filter { [Self.front, Self.rear, Self.auto].contains($0) }
    }

    /// Each choice of Which camera has its own line, Both the front camera's, whether the iPhone runs the two at once or not. Grey: it
    /// is no fault, so "Nothing to fix." may stand above it. Red: no line.
    func testTheListSaysWhichCameraVisionWatchesThrough() {
        let cases: [(CameraChoice, multiCam: Bool, String)] = [
            (.front, true, Self.front), (.both, true, Self.front), (.both, false, Self.front), (.rear, true, Self.rear),
            (.auto, true, Self.auto),
        ]
        for (choice, multiCam, expected) in cases {
            let camera = FakeCamera()
            camera.supportsMultiCam = multiCam
            let lines = list(phone(camera: camera) { $0.cameraPosition = choice })
            XCTAssertEqual(lensLines(lines), [expected], "\(choice), two cameras at once: \(multiCam): \(lines.map(\.text))")
            XCTAssertEqual(lines.first { $0.text == expected }?.level, .grey, "\(choice)")
            XCTAssertEqual(lines.map(\.level), lines.map(\.level).sorted(), "red, then orange, then grey")
        }
        var input = ArmCheck.Input()
        input.visionOn = true
        XCTAssertEqual(lensLines(ArmCheck.lines(input)), [Self.front])
        XCTAssertTrue(ArmCheck.showsNothingToFix(ArmCheck.lines(input)), "no fault")
    }

    /// Only while Vision will watch: with it off, without Pro, and wherever its own orange line says that it won't, there is no line on
    /// the camera, and it comes with what was missing. Red: it never comes.
    func testTheLineIsThereOnlyWhileVisionWillWatch() {
        let off = phone { $0.enabledSensors = [.touch, .motion, .camera] }
        XCTAssertEqual(lensLines(list(off)), [], "Vision off")
        off.settings.enabledSensors.insert(.vision)
        XCTAssertEqual(lensLines(list(off)), [Self.front], "Vision on")

        XCTAssertEqual(lensLines(list(phone(pro: false))), [], "Vision is Pro's")

        let cameraOff = phone { $0.enabledSensors = [.touch, .motion, .vision] }
        XCTAssertEqual(lensLines(list(cameraOff)), [], "Camera off")
        cameraOff.settings.enabledSensors.insert(.camera)
        XCTAssertEqual(lensLines(list(cameraOff)), [Self.front], "Camera on")

        let refused = phone()
        refused.camera.videoPermission = .denied
        XCTAssertEqual(lensLines(list(refused)), [], "the camera not allowed")
        refused.camera.videoPermission = .authorized
        XCTAssertEqual(lensLines(list(refused)), [Self.front], "allowed")

        let saver = phone { $0.cameraReadiness = .batterySaver }
        XCTAssertEqual(lensLines(list(saver)), [], "Battery saver")
        saver.settings.cameraReadiness = .auto
        XCTAssertEqual(lensLines(list(saver)), [Self.front], "Auto, on the charger")
        saver.engine.chargingForTesting = false
        XCTAssertEqual(lensLines(list(saver)), [], "Auto, on battery")
        saver.settings.cameraReadiness = .instant
        XCTAssertEqual(lensLines(list(saver)), [Self.front], "Instant, on battery")

        var input = ArmCheck.Input()
        input.visionOn = true
        input.visionFramesUnavailable = true
        XCTAssertEqual(lensLines(ArmCheck.lines(input)), [], "its pictures did not come up with the camera")
    }

    /// Not beside a line that says the camera fails, which Vision goes blind with: one iOS holds, until it lets go, one that did not
    /// start, one an earlier photo or clip still has. A Both that runs on the front camera alone says so, and the line stands: Vision
    /// watches through that one anyway. Red: the line is never there.
    func testTheLineGoesWhileTheCameraFails() {
        let held = phone { $0.cameraPosition = .rear }
        held.engine.beginArming()
        defer { held.engine.cancelArming() }
        XCTAssertEqual(lensLines(list(held)), [Self.rear], "\(list(held).map(\.text))")
        held.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertNotNil(held.engine.cameraNotice, "a control: the list says that iOS has the camera")
        XCTAssertEqual(lensLines(list(held)), [], "iOS has the camera: \(list(held).map(\.text))")
        held.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertEqual(lensLines(list(held)), [Self.rear], "iOS let go")

        for (notice, stands) in [(MonitoringEngine.warmUpFailedNotice, false), (MonitoringEngine.stuckCameraLine, false),
                                 (MonitoringTripResponder.cameraSessionFailedNotice, false),
                                 ("A camera line written after this test", false),
                                 (MonitoringEngine.bothUnsupportedNotice, true), (MonitoringEngine.bothFallbackNotice, true)] {
            var input = ArmCheck.Input()
            input.visionOn = true
            input.cameraNotice = notice
            XCTAssertEqual(lensLines(ArmCheck.lines(input)), stands ? [Self.front] : [], notice)
        }
    }

    /// The first arming screen and the countdown both show it. Red: neither.
    func testBothArmingScreensShowTheLine() throws {
        let phone = phone { $0.cameraPosition = .auto }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertTrue(try screen(phone).contains(Self.auto), "the first screen")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "a control: the countdown")
        XCTAssertTrue(try screen(phone).contains(Self.auto), "the countdown")
    }

    private func screen(_ phone: Item265ArmingPhone) throws -> [String] {
        try shownOnScreen(ArmingView().environmentObject(phone.engine).environmentObject(phone.entitlements)
            .environmentObject(phone.settings)).shown
    }
}
