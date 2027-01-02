//
//  Item290WarningLightTests.swift
//  MalinoisTests
//
//  BACKLOG item 290 (docs/design/1.17/warning-light.md; the developer's idea, 2026-12-23): in the dark, what the front camera takes
//  while the warning is up was black, since the screen was lit for the first photo or clip alone. The warning stands on the white
//  screen now, in black, while the camera takes something that Illumination lights. Written before the change, red at that commit; the
//  guards pass on both sides, and say so.
//

import Combine
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290WarningLightTests: XCTestCase {

    /// The screen's light went on or off, and whether the warning was up then.
    private struct LightChange: Equatable { let on: Bool, warned: Bool }

    /// Each time it did.
    private final class Lights {
        var changes: [LightChange] = []
        var subscription: AnyCancellable?
        var lit: [Bool] { changes.filter(\.on).map(\.warned) }
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290WarningLight")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    /// Armed, taking photos with the light always on unless `configure` says otherwise, a warning staying up for 20 seconds.
    private func armed(_ mode: ResponseMode, _ position: CameraChoice = .front,
                       _ configure: (AppSettings) -> Void = { _ in }) -> (Item265ArmingPhone, Lights) {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 20
        timing.untilClearIdle = 1.5
        timing.sustainedIdleClear = 30
        timing.disarmEntryTimeout = 30
        let camera = FakeCamera()
        camera.supportsMultiCam = true
        let phone = Item265ArmingRig.phone(timing: timing, camera: camera) {
            $0.enabledSensors = [.touch, .motion, .vision, .camera]
            $0.cameraPosition = position
            $0.captureMode = .photo
            $0.illumination = .on
            $0.responseMode = mode
            $0.jammingResponse = false
            configure($0)
        }
        Item265ArmingRig.arm(phone)
        let lights = Lights()
        lights.subscription = phone.engine.$captureFlash.dropFirst().sink { [weak engine = phone.engine] on in
            guard let engine, engine.captureFlash != on else { return }
            lights.changes.append(.init(on: on, warned: engine.alertActive))
        }
        return (phone, lights)
    }

    /// One trip, its photo taken and its response ended.
    private func trip(_ phone: Item265ArmingPhone, _ sensor: SensorType = .motion, file: StaticString = #filePath, line: UInt = #line) {
        let taken = phone.camera.stills.count + phone.camera.bothStills
        phone.engine.handleTrip(sensor)
        XCTAssertTrue(pump(until: { phone.camera.stills.count + phone.camera.bothStills > taken
                                    && !phone.engine.tripResponder.isHandlingTrigger && !phone.engine.captureFlash }, timeout: 3),
                      "the photo of a \(sensor) trip", file: file, line: line)
    }

    // MARK: - What is taken under the warning

    /// The first photo is lit before the warning, as ever: it shows a face that does not know yet. The next one, under the warning, is
    /// lit too, in Alert and in Siren mode, with the front camera alone and with both. Red: only the first.
    func testWhatTheFrontCameraTakesUnderTheWarningIsLit() {
        for (mode, position) in [(ResponseMode.alert, CameraChoice.front), (.alert, .both), (.siren, .front)] {
            let (phone, lights) = armed(mode, position)
            defer { phone.engine.disarm() }
            trip(phone)
            XCTAssertEqual(lights.lit, [false], "the first, before the warning: \(mode), \(position)")
            XCTAssertTrue(phone.engine.alertActive, "a control: the warning is up")
            trip(phone)
            XCTAssertEqual(lights.lit, [false, true], "the next, under it: \(mode), \(position)")
            XCTAssertEqual(lights.changes.last, .init(on: false, warned: true), "and the light went off again")
        }
    }

    /// Illumination still decides: Off lights nothing, and Auto nothing in a room that is light enough. A guard.
    func testIlluminationStillDecidesUnderTheWarning() {
        for setting in [IlluminationMode.off, .auto] {
            let (phone, lights) = armed(.alert) { $0.illumination = setting }
            defer { phone.engine.disarm() }
            trip(phone)
            trip(phone)
            XCTAssertEqual(lights.lit, [], "\(setting)")
        }
    }

    // MARK: - The screen

    /// The armed screen while a photo is taken under the warning: white, and the warning on it in black, message and all. Once the photo is
    /// taken it is white on black again. Red: the photo is not lit.
    func testTheArmedScreenShowsTheWarningInBlackOnTheLitScreen() throws {
        let (phone, _) = armed(.alert)
        defer { phone.engine.disarm() }
        trip(phone)
        phone.camera.holdStills = true
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { phone.engine.captureFlash }, timeout: 2), "the light is on for the photo")
        let screen = ArmedView().environmentObject(phone.engine).environmentObject(phone.settings)
            .environmentObject(CameraController())
        let lit = try shownOnScreen(screen).shown
        XCTAssertTrue(lit.contains("Warning: black on white"), "\(lit)")
        XCTAssertTrue(lit.contains(AppSettings.defaultAlertMessage), "\(lit)")
        // Drawn by the system from a window, as somebody at the phone sees it. SwiftUI's own `ImageRenderer`, which the app uses nowhere, twice gave a
        // picture without the words though the warning was up (iOS 18.0, 2026-12-30).
        let drawn = try drawnInAWindow(screen)
        XCTAssertTrue(phone.engine.alertActive && phone.engine.captureFlash, "the warning is up, and the light on - a control")
        XCTAssertGreaterThan(drawn.bright, 0.8, "the screen is white")
        XCTAssertGreaterThan(drawn.dark, 0.002, "and the warning can be read on it: \(drawn)")
        phone.camera.releaseStills()
        XCTAssertTrue(pump(until: { !phone.engine.captureFlash }, timeout: 3), "the photo is taken")
        let after = try shownOnScreen(screen).shown
        XCTAssertTrue(after.contains("Warning: white on black"), "\(after)")
        XCTAssertGreaterThan(try drawnInAWindow(screen).dark, 0.8, "the screen is black again")
    }

    /// The warning leaves the screen light enough to light the scene, with the longest standard text and the tip on how to disarm, on a
    /// small phone and a large one: over 85% of a white screen's light. Red: drawn on black.
    func testTheLitWarningStillLightsTheScene() throws {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 440, height: 956)] {
            let warning = AlertMessageView(message: AppSettings.defaultAlertMessage,
                                           disarmTip: DisarmTip.alertTip(hasDisarmedOnce: false), lit: true)
            XCTAssertGreaterThan(try drawing(warning, in: size).light, 0.85, "\(size)")
        }
    }

    // MARK: - A flood

    /// The next photo of a flood that a noise makes: whether the warning was up each time the screen was lit for it, none if it was not.
    @discardableResult
    private func floodsPhoto(_ phone: Item265ArmingPhone, _ lights: Lights, file: StaticString = #filePath, line: UInt = #line) -> [Bool] {
        pump(until: { false }, timeout: 0.35)   // the photos of a flood come at intervals
        let taken = phone.camera.stills.count
        lights.changes = []
        phone.engine.handleTrip(.audio)
        XCTAssertTrue(pump(until: { phone.camera.stills.count > taken && !phone.engine.tripResponder.cadenceCaptureBusy
                                    && !phone.engine.captureFlash }, timeout: 3), "the flood's photo", file: file, line: line)
        return lights.lit
    }

    /// Somebody at the phone during the flood, whatever Malinois makes of the trip then: a record of its own, or one of the flood's.
    private func handle(_ phone: Item265ArmingPhone, _ sensor: SensorType) {
        phone.engine.handleTrip(sensor)
        XCTAssertTrue(pump(until: { !phone.engine.tripResponder.isHandlingTrigger && !phone.engine.capturePipeline.isBusy }, timeout: 3))
    }

    private func startAFlood(_ phone: Item265ArmingPhone, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0...ResponseTable.tripsOfOneTripwire { trip(phone, .audio, file: file, line: line) }
        XCTAssertNotNil(phone.engine.tripResponder.sustainedEvent, "a control: a flood", file: file, line: line)
    }

    /// A noise that goes on all night, with nobody at the phone: the photo that comes every 20 seconds is not lit under the warning, or
    /// the room would flash white until the morning. For a minute after somebody touched, moved or unplugged the phone it is. Red: it
    /// always was, since the warning stands on the light.
    func testAFloodsPhotoIsLitUnderTheWarningOnlyForSomebodyAtThePhone() {
        for mode in [ResponseMode.alert, .siren] {
            let (phone, lights) = armed(mode)
            defer { phone.engine.disarm() }
            startAFlood(phone)
            XCTAssertTrue(phone.engine.alertActive, "a control: the warning is up, \(mode)")
            XCTAssertEqual(floodsPhoto(phone, lights), [], "nobody at the phone, \(mode)")
            for sensor in [SensorType.touch, .motion, .power] {
                handle(phone, sensor)
                XCTAssertEqual(floodsPhoto(phone, lights), [true], "\(sensor), \(mode)")
                phone.engine.tripResponder.lastHandled = ContinuousClock.now - .seconds(MonitoringTripResponder.handledFor + 1)
                XCTAssertEqual(floodsPhoto(phone, lights), [], "over a minute after it, \(mode)")
            }
        }
    }

    @MainActor private final class SteadyClock { var ahead = Duration.zero }

    /// That minute runs on the clock that no setting moves. Red: on the iPhone's own, which can be set back, and the room then flashed on for as long.
    func testTheMinuteAfterAHandRunsOnTheSteadyClock() {
        let (phone, lights) = armed(.alert), clock = SteadyClock()
        phone.engine.lapseClockForTesting = { ContinuousClock.now + clock.ahead }
        defer { phone.engine.disarm() }
        startAFlood(phone)
        handle(phone, .touch)
        XCTAssertEqual(floodsPhoto(phone, lights), [true], "just after it - a control")
        clock.ahead += .seconds(30)
        for _ in 0...ResponseTable.tripsOfOneTripwire { phone.engine.handleTrip(.audio) }   // the noise goes on
        XCTAssertEqual(floodsPhoto(phone, lights), [true], "half a minute later - a control")
        clock.ahead += .seconds(31)
        XCTAssertEqual(floodsPhoto(phone, lights), [], "over a minute after it")
    }

    /// A guard: what is lit today stays lit. In Stealth, where no warning is up, the photo of a noise's flood can be the only picture of
    /// somebody who is in the room and touches nothing; and the rear camera's lamp is not the screen's light.
    func testStealthsFloodAndTheRearCamerasLampAreLitAsBefore() {
        let (stealth, lights) = armed(.stealth)
        defer { stealth.engine.disarm() }
        startAFlood(stealth)
        XCTAssertEqual(floodsPhoto(stealth, lights), [false], "Stealth, nobody at the phone")

        let (rear, rearLights) = armed(.alert, .rear)
        defer { rear.engine.disarm() }
        startAFlood(rear)
        XCTAssertTrue(rear.engine.alertActive, "a control: the warning is up")
        floodsPhoto(rear, rearLights)
        XCTAssertEqual(rear.camera.stills.last, true, "the rear camera's lamp")
    }

    // MARK: - The PIN pad

    /// A guard: a warning that comes while the PIN pad is open ends a light still on behind it, as before: the screen would be at full
    /// brightness for a light the pad covers.
    func testAWarningWhileThePadIsOpenEndsTheLightBehindIt() {
        let (phone, _) = armed(.alert) { $0.captureMode = .untilClear }
        defer { phone.engine.disarm() }
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { phone.engine.captureFlash }, timeout: 3), "a lit clip")
        phone.engine.beginDisarmEntry()
        XCTAssertTrue(phone.engine.captureFlash, "a control: its light stays on behind the pad")
        phone.engine.escalate(.flood)
        XCTAssertTrue(phone.engine.alertActive, "a control: a warning")
        XCTAssertFalse(phone.engine.captureFlash)
    }

    // MARK: - Drawn

    /// How much of a picture is near white and near black, and its mean light, each from 0 to 1.
    private typealias Shades = (bright: Double, dark: Double, light: Double)

    private func shades(of image: CGImage) -> Shades {
        var grey = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = grey.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        XCTAssertTrue(drawn, "no picture to measure")
        var bright = 0, dark = 0, light = 0
        for shade in grey {
            if shade > 200 { bright += 1 }
            if shade < 60 { dark += 1 }
            light += Int(shade)
        }
        let count = Double(grey.count)
        return (Double(bright) / count, Double(dark) / count, Double(light) / count / 255)
    }

    /// `view` drawn by itself, in no window.
    private func drawing<V: View>(_ view: V, in size: CGSize) throws -> Shades {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        return shades(of: try XCTUnwrap(renderer.cgImage, "nothing drawn"))
    }

    /// `view` as the system draws it in a window the size of a phone's screen, half a second after it came up, past its fades.
    private func drawnInAWindow<V: View>(_ view: V) throws -> Shades {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let controller = UIHostingController(rootView: view)
        controller.safeAreaRegions = []
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        pump(until: { false }, timeout: 0.5)
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, window.traitCollection.displayScale)
        format.opaque = true
        format.preferredRange = .standard
        let bounds = window.bounds
        var drewAll = false
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            drewAll = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(drewAll, "the window drawn")
        return shades(of: try XCTUnwrap(image.cgImage, "nothing drawn"))
    }
}
