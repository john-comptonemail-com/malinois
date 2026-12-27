//
//  Item290AutoLensTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, full-2 of the full review of 2026-12-22, confirmed by the owner on an iPhone with 1.16 the same day: with
//  Portrait Orientation Lock on, the camera choice Auto took the front camera on a phone lying face down, since the
//  orientation iOS reports stands still under the lock. Auto now asks the accelerometer. The Simulator has none, so the
//  tests give the readings, and what iOS's orientation says: portrait throughout, as under the lock. Written before the fix,
//  red at that commit; the guards say so. For 1.16.1, and for 1.17 as it is.
//

import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290AutoLensTests: XCTestCase {

    /// The uptime clock, moved by the test.
    private final class Clock { var now: TimeInterval = 1_000 }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290AutoLens")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A Pro phone with the camera on Auto and no Motion tripwire, its readings on `clock`. Vision is on: Auto counts only with it
    /// (ADR 0012), and is the front camera otherwise.
    private func autoPhone(_ clock: Clock, _ configure: (AppSettings) -> Void = { _ in }) -> Item265ArmingPhone {
        let phone = Item265ArmingRig.phone {
            $0.enabledSensors = [.touch, .camera, .vision]
            $0.captureMode = .photo
            $0.cameraPosition = .auto
            $0.cameraReadiness = .batterySaver
            $0.responseMode = .stealth
            configure($0)
        }
        phone.engine.phonePosition.uptimeForTesting = { clock.now }
        phone.engine.iOSSaysFaceDownForTesting = false   // portrait, and the lock keeps it so
        return phone
    }

    /// A second of readings along the axis through the screen, in g, ten in all: 1 lying face down, -1 on its back, 0 upright.
    private func lies(_ phone: Item265ArmingPhone, _ clock: Clock, _ readings: [Double]) {
        for z in readings {
            clock.now += 0.1
            phone.engine.phonePosition.take(z)
        }
    }
    private static let faceDown = Array(repeating: 1.0, count: 10)
    private static let inTheHand = Array(repeating: -0.5, count: 10)

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    /// The lens of the photo a trip takes now, once its response is over.
    private func tripsLens(_ phone: Item265ArmingPhone, line: UInt = #line) -> String? {
        let before = Set(phone.store.events.map(\.id))
        phone.engine.handleTrip(.touch)
        var lens: String?
        XCTAssertTrue(pump(until: {
            lens = phone.store.events.first { !before.contains($0.id) && !$0.isStateChange && $0.mediaFilename != nil }?.primaryCamera
            return lens != nil && !phone.engine.tripResponder.isHandlingTrigger && !phone.engine.capturePipeline.isBusy
        }, timeout: 5), "the trip's photo, and its response's end", line: line)
        return lens
    }

    /// The lens of the photo a flood or a signal loss takes now, once it is over.
    private func cadenceLens(_ phone: Item265ArmingPhone, blackout: Bool, line: UInt = #line) -> String? {
        let before = Set(phone.store.events.filter { $0.mediaFilename != nil }.map(\.id))
        Task { await phone.engine.captureCadenceForTesting(blackout: blackout) }
        var lens: String?
        XCTAssertTrue(pump(until: {
            lens = phone.store.events.first { !before.contains($0.id) && $0.mediaFilename != nil }?.primaryCamera
            return lens != nil && !phone.engine.tripResponder.cadenceCaptureBusy
        }, timeout: 5), "the photo, and its end", line: line)
        return lens
    }

    /// iOS says portrait throughout, and the phone lies face down from the countdown on: Vision's camera comes up on the rear lens as
    /// the sensors start, and the photos of a trip, of a flood and of a signal loss are the rear camera's. Lifted and turned over,
    /// they are the front's. With the Motion tripwire off and on. Red: the front each time.
    func testUnderTheRotationLockTheLensFollowsHowThePhoneLies() {
        for motion in [false, true] {
            let clock = Clock(), what = motion ? "Motion on" : "Motion off"
            let phone = autoPhone(clock) {
                if motion { $0.enabledSensors.insert(.motion) }
                $0.cameraReadiness = .instant
            }
            phone.engine.beginArming()
            XCTAssertTrue(pump(until: { phone.camera.engineWarmUpAsks.last == .front }, timeout: 3), "a control: in the hand")
            lies(phone, clock, Self.inTheHand)
            phone.engine.confirmGuidedAccessAndStartGrace()
            lies(phone, clock, Self.faceDown)
            XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 5), "armed, \(what)")
            pump(until: { false }, timeout: 0.3)
            XCTAssertEqual(phone.camera.engineWarmUpAsks.last, .rear, "Vision's lens at go-live, \(what)")
            XCTAssertEqual(tripsLens(phone), "rear", "a trip's photo, \(what)")
            XCTAssertEqual(cadenceLens(phone, blackout: false), "rear", "a flood's, \(what)")
            XCTAssertEqual(cadenceLens(phone, blackout: true), "rear", "a signal loss's, \(what)")
            lies(phone, clock, Self.inTheHand)
            XCTAssertEqual(tripsLens(phone), "front", "a trip's photo once lifted, \(what)")
            XCTAssertEqual(cadenceLens(phone, blackout: false), "front", "a flood's once lifted, \(what)")
            XCTAssertEqual(cadenceLens(phone, blackout: true), "front", "a signal loss's once lifted, \(what)")
            phone.engine.disarm()
        }
    }

    /// A guard: with no reading at all, as on a phone that withholds its motion data, iOS's orientation decides as it did in 1.16,
    /// for Vision's lens and for the photos: rear where it says face down, front otherwise.
    func testWithNoReadingAtAllIOSDecidesAsBefore() {
        for faceDown in [true, false] {
            let phone = autoPhone(Clock()) { $0.cameraReadiness = .instant }
            phone.engine.iOSSaysFaceDownForTesting = faceDown
            Item265ArmingRig.arm(phone)
            pump(until: { false }, timeout: 0.3)
            XCTAssertEqual(phone.camera.engineWarmUpAsks.last, faceDown ? .rear : .front, "Vision's lens")
            XCTAssertEqual(tripsLens(phone), faceDown ? "rear" : "front", "a trip's photo")
            phone.engine.disarm()
        }
    }

    /// A guard: where the two disagree, the present reading decides and not iOS, in either direction, for a photo too; iOS's word
    /// counts again once the reading is old. (With iOS saying portrait and the reading face down: the test under the rotation lock.)
    func testAPresentReadingOverrulesIOSSayingFaceDown() {
        let clock = Clock()
        let phone = autoPhone(clock)
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.iOSSaysFaceDownForTesting = true
        lies(phone, clock, Array(repeating: -1, count: 10))
        XCTAssertEqual(phone.engine.resolveAutoCamera(), .front, "on its back, whatever iOS says")
        XCTAssertEqual(tripsLens(phone), "front", "a trip's photo")
        clock.now += 1.1
        XCTAssertEqual(phone.engine.resolveAutoCamera(), .rear, "no present reading: iOS's word")
        XCTAssertEqual(tripsLens(phone), "rear", "a trip's photo then")
    }

    /// A reading of a moment ago is not how the phone lies now: once the readings stop, iOS's own orientation answers, as it does
    /// before the first one. Red: no reading counted at all.
    func testAnOldReadingDoesNotCountAsThePresentOne() {
        let clock = Clock()
        let phone = autoPhone(clock)
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        XCTAssertNil(phone.engine.phonePosition.isFaceDown, "a control: nothing read yet")
        lies(phone, clock, Self.faceDown)
        XCTAssertEqual(phone.engine.phonePosition.isFaceDown, true, "a reading of just now counts")
        clock.now += 1.1
        XCTAssertNil(phone.engine.phonePosition.isFaceDown, "one of more than a second ago does not")
        XCTAssertEqual(phone.engine.resolveAutoCamera(), .front, "iOS's own, portrait")
        phone.engine.iOSSaysFaceDownForTesting = true
        XCTAssertEqual(phone.engine.resolveAutoCamera(), .rear, "iOS's own, face down")
        clock.now += 60
        lies(phone, clock, [-1])
        XCTAssertEqual(phone.engine.phonePosition.isFaceDown, false, "the first new reading stands alone, the old ones gone")
    }

    /// A knock does not turn the phone over: one reading far off among those of a second changes nothing. A phone on a slope still
    /// lies face down, up to about 37 degrees; one that stands, leans further or lies on its back does not. Red: never face down.
    func testAKnockChangesNothingAndASlopeIsStillFaceDown() {
        let clock = Clock()
        let phone = autoPhone(clock)
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        let position = phone.engine.phonePosition
        let cases: [(what: String, readings: [Double], faceDown: Bool)] = [
            ("knocked while face down", [1, 1, 1, 1, 1, 1, 1, 1, 1, -0.5], true),
            ("a slope of 25 degrees", Array(repeating: 0.91, count: 10), true),
            ("leaning at 45 degrees", Array(repeating: 0.71, count: 10), false),
            ("standing", Array(repeating: 0.0, count: 10), false),
            ("knocked while on its back", [-1, -1, -1, -1, -1, -1, -1, -1, -1, 2], false),
            ("turned over a moment ago", [1, 1, 1, 1, 1, 1, 1, -1, -1, -1], false),
        ]
        for (what, readings, faceDown) in cases {
            clock.now += 5
            lies(phone, clock, readings)
            XCTAssertEqual(position.isFaceDown, faceDown, what)
        }
    }

    /// The accelerometer is read from the ARM tap to the disarm or the cancel of the countdown, and in Test Sensors, though the Motion
    /// tripwire is off. Red: never.
    func testThePositionIsReadWithoutTheMotionTripwireAndOnlyWhileItIsNeeded() {
        let clock = Clock()
        let phone = autoPhone(clock)
        let position = phone.engine.phonePosition
        XCTAssertFalse(position.isRunning, "a control: not on Home")
        phone.engine.beginArming()
        XCTAssertTrue(position.isRunning, "from the ARM tap")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 5), "armed")
        XCTAssertTrue(position.isRunning, "armed")
        lies(phone, clock, Self.faceDown)
        phone.engine.disarm()
        XCTAssertFalse(position.isRunning, "to the disarm")
        XCTAssertNil(position.isFaceDown, "and nothing is kept")
        phone.engine.beginArming()
        XCTAssertTrue(position.isRunning, "again from the next ARM tap")
        phone.engine.cancelArming()
        XCTAssertFalse(position.isRunning, "to the cancel")
        phone.settings.gracePeriodSeconds = 30
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "a control: the countdown runs")
        XCTAssertTrue(position.isRunning, "in the countdown")
        phone.engine.cancelArming()
        XCTAssertFalse(position.isRunning, "to the countdown's cancel")
        phone.engine.startDryRun()
        XCTAssertTrue(position.isRunning, "in Test Sensors")
        phone.engine.stopDryRun()
        XCTAssertFalse(position.isRunning, "and no longer")
    }

    /// A guard: with another camera chosen, the camera off, or Vision off, without which Auto is the front camera (ADR 0012),
    /// nothing is read.
    func testWithAnotherCameraChosenNothingIsRead() {
        for (what, change) in [("Front", { $0.cameraPosition = .front }), ("Rear", { $0.cameraPosition = .rear }),
                               ("Both", { $0.cameraPosition = .both }),
                               ("the camera off", { $0.enabledSensors.remove(.camera) }),
                               ("Vision off", { $0.enabledSensors.remove(.vision) })] as [(String, (AppSettings) -> Void)] {
            let phone = autoPhone(Clock(), change)
            phone.engine.beginArming()
            XCTAssertFalse(phone.engine.phonePosition.isRunning, what)
            phone.engine.cancelArming()
        }
    }

    /// Malinois asks iOS to report how the phone lies, which Auto goes by where the accelerometer has said nothing for a second.
    /// Unasked, iOS says "unknown" and such a phone, left face down, takes its photos with the camera that sees only the table
    /// (BACKLOG 290, the audit's 24). iOS counts the requests of everything that asked before, so those are taken back first, and
    /// made again at the end.
    func testMalinoisAsksIOSHowThePhoneLies() {
        let device = UIDevice.current
        var takenBack = 0
        while device.isGeneratingDeviceOrientationNotifications, takenBack < 100_000 {
            device.endGeneratingDeviceOrientationNotifications()
            takenBack += 1
        }
        defer { for _ in 0..<takenBack { device.beginGeneratingDeviceOrientationNotifications() } }
        XCTAssertFalse(device.isGeneratingDeviceOrientationNotifications, "nobody asks - a control")
        let phone = autoPhone(Clock())
        XCTAssertTrue(device.isGeneratingDeviceOrientationNotifications, "asked for as the engine is made")
        XCTAssertEqual(phone.engine.state, .disarmed, "before any arm - a control")
    }
}
