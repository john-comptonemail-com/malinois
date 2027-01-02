//
//  Item290LightGoesOffTests.swift
//  MalinoisTests
//
//  BACKLOG item 290's full-66 (docs/design/1.17/warning-light.md; the developer, 2026-12-23): in a dark room a photo or clip is lit by
//  Malinois's own light, the screen or the lamp. When that goes off, Vision took the dark for movement, with a clip and an alert of
//  its own. It waits a second now, and takes what it sees then as the new normal, as it does after a capture's start. Written
//  before the change, red at that commit; the guard passes on both sides, and says so.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290LightGoesOffTests: XCTestCase {

    /// The clock Vision's pauses run on, moved by the test.
    private final class Clock { var now: TimeInterval = 1_000 }

    /// The room in the dark, the same as the camera gets used to the dark, lit from the phone, and somebody across that.
    private static let dark = VisionFrame(luma: [UInt8](repeating: 3, count: VisionFrame.width * VisionFrame.height))
    private static let darkSeenBetter = VisionFrame(luma: (0..<(VisionFrame.width * VisionFrame.height)).map {
        $0 % VisionFrame.width < VisionFrame.width / 2 ? UInt8(3) : UInt8(43)
    })
    private static let lit = VisionFrame(luma: (0..<(VisionFrame.width * VisionFrame.height)).map {
        $0 % VisionFrame.width < VisionFrame.width / 2 ? UInt8(40) : UInt8(200)
    })
    private static let somebody = VisionFrame(luma: (0..<(VisionFrame.width * VisionFrame.height)).map {
        $0 % VisionFrame.width < VisionFrame.width / 2 ? UInt8(200) : UInt8(40)
    })

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290LightGoesOff")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    /// Armed with Vision on and the light always on, Vision's pauses on `clock` and its view of the dark room taken in. `alarm`: "Alarm on suspected attack" is on,
    /// and a lost network's alarm lasts that many seconds.
    private func watching(_ mode: ResponseMode, _ position: CameraChoice, _ capture: CaptureMode, _ clock: Clock, light: IlluminationMode = .on,
                          alarm: TimeInterval? = nil) throws -> Item265ArmingPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.untilClearIdle = 1
        timing.blackoutDebounce = 0.2
        timing.disarmEntryTimeout = 60   // the PIN pad stays open past the alarm's end
        if let alarm { timing.networkAlarmDuration = alarm }
        let camera = FakeCamera()
        camera.supportsMultiCam = true
        let phone = Item265ArmingRig.phone(timing: timing, camera: camera) {
            $0.enabledSensors = [.touch, .motion, .vision, .camera]
            $0.cameraReadiness = .instant
            $0.cameraPosition = position
            $0.captureMode = capture
            $0.illumination = light
            $0.responseMode = mode
            $0.jammingResponse = alarm != nil
        }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        phone.engine.simulateConnectivityForTesting(online: true)
        Item265ArmingRig.arm(phone)
        pump(until: { false }, timeout: 0.3)   // what going live owed: the camera's warm-up
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        vision.uptimeForTesting = { clock.now }
        see(Self.dark, 5, phone, clock)
        earlier = Set(phone.store.events.map(\.id))
        return phone
    }

    /// What the log had as this phone was armed: the phones of one test read the same file.
    private var earlier: Set<UUID> = []

    private func see(_ view: VisionFrame, _ frames: Int, _ phone: Item265ArmingPhone, _ clock: Clock) {
        for _ in 0..<frames {
            clock.now += 0.1
            phone.camera.onVisionFrame?(view, nil)
        }
        pump(until: { false }, timeout: 0.1)
    }

    /// The incidents of this armed session.
    private func incidents(_ phone: Item265ArmingPhone) -> [Event] {
        phone.store.events.filter { $0.stateChange == nil && !earlier.contains($0.id) }
    }

    /// A clip longer than Vision's pause from its start, lit by the screen (Front), the lamp (Rear) or both: once it ends and the
    /// room is dark again there is the one event of the trip, in Alert and in Stealth, also as the camera gets used to the dark. A second
    /// later Vision takes what it sees as the new normal and watches as before: somebody who moves then is an event. Red: the light
    /// going off was one, "Vision".
    func testMalinoissOwnLightGoingOffIsNoMovement() throws {
        for mode in [ResponseMode.alert, .stealth] {
            for position in [CameraChoice.front, .rear, .both] {
                let what = "\(mode), \(position)"
                let clock = Clock()
                let phone = try watching(mode, position, .untilClear, clock)
                defer { phone.engine.disarm() }
                phone.engine.handleTrip(.motion)
                XCTAssertTrue(pump(until: { self.clipRuns(phone, position) }, timeout: 3), "a lit clip, \(what)")
                clock.now += 4   // the pause from the capture's start is over, the light still on
                see(Self.lit, 5, phone, clock)
                XCTAssertTrue(pump(until: { self.clipEnded(phone, position) }, timeout: 5), "the clip ends, \(what)")
                see(Self.dark, 6, phone, clock)
                see(Self.darkSeenBetter, 2, phone, clock)   // 0.8 s after the light
                XCTAssertEqual(incidents(phone).map(\.triggeredSensors), [[.motion]], "the light went off, \(what)")
                if mode == .alert, position != .rear {   // the warning's light goes off after it, and has a second of its own (2026-12-29)
                    XCTAssertTrue(pump(until: { !phone.engine.alertActive }, timeout: 3), "the warning's end - a control, \(what)")
                    clock.now += 0.7
                }
                clock.now += 0.3
                see(Self.darkSeenBetter, 5, phone, clock)   // the wait's end, then the settle frames
                XCTAssertEqual(incidents(phone).count, 1, "the dark room is the new normal, \(what)")
                see(Self.somebody, 1, phone, clock)
                XCTAssertTrue(incidents(phone).contains { $0.triggeredSensors == [.vision] }, "Vision watches again, \(what)")
            }
        }
    }

    /// The capture tells its host when the lamp it lit goes off, once: the rear camera's photo and clip, and Both's; not one that was not
    /// lit, nor the front camera's, whose light is the screen's.
    func testACaptureTellsWhenItsLampGoesOff() async {
        var timing = EngineCharacterizationTests.fastTiming
        timing.untilClearIdle = 0.1
        for mode in [CaptureMode.photo, .untilClear] {
            for (position, light, times) in [(CameraChoice.rear, IlluminationMode.on, 1), (.both, .on, 1), (.rear, .off, 0),
                                             (.both, .off, 0), (.front, .on, 0)] {
                let camera = FakeCamera()
                camera.supportsMultiCam = true
                let host = FakeCaptureHost()
                let pipeline = EvidenceCapturePipeline(camera: camera, timing: timing)
                pipeline.host = host
                if position == .both {
                    _ = await pipeline.captureBoth(mode: mode, illumination: light)
                } else {
                    _ = await pipeline.capture(from: position, mode: mode, illumination: light)
                }
                XCTAssertEqual(host.lampsOff, times, "\(position), \(light), \(mode)")
            }
        }
    }

    /// The rear camera's lamp goes off as its clip ends, before the file is measured, which can take a while: the host hears of it then,
    /// or Vision would see the dark meanwhile and put its name to the event. Red: only once the file was measured.
    func testTheLampIsToldOfBeforeTheClipIsMeasured() async {
        var timing = EngineCharacterizationTests.fastTiming
        timing.untilClearIdle = 0.1
        let host = FakeCaptureHost()
        let pipeline = EvidenceCapturePipeline(camera: FakeCamera(), timing: timing)
        pipeline.host = host
        var toldByThen: Int?
        pipeline.clipClassifiedForTesting = { _ in toldByThen = host.lampsOff }
        _ = await pipeline.capture(from: .rear, mode: .untilClear, illumination: .on)
        XCTAssertEqual(toldByThen, 1)
    }

    /// A photo whose time runs out stops the camera, and its lamp with it: the host hears of that too, and once. Red: never.
    func testALampThatGoesOffWithATimeoutIsToldOf() async {
        var timing = EngineCharacterizationTests.fastTiming
        timing.captureFinalizationDeadline = 0.03
        timing.warmUpDeadline = 0.2
        let camera = FakeCamera()
        camera.holdStills = true
        let host = FakeCaptureHost()
        let pipeline = EvidenceCapturePipeline(camera: camera, timing: timing)
        pipeline.host = host
        let outcome = await pipeline.capture(from: .rear, mode: .photo, illumination: .on)
        XCTAssertEqual(outcome.failure, .captureTimedOut, "a control")
        XCTAssertEqual(host.lampsOff, 1)
        camera.releaseStills()
        for _ in 0..<100 where pipeline.isBusy { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(pipeline.isBusy, "a control: the late photo came")
        XCTAssertEqual(host.lampsOff, 1, "once")
    }

    /// A guard: the second after the light cuts no longer wait short. A photo's light goes off well inside the 4 seconds from the
    /// photo's start, and those 4 seconds stand.
    func testTheWaitAfterTheLightCutsNoLongerOneShort() throws {
        let clock = Clock()
        let phone = try watching(.stealth, .front, .photo, clock)
        defer { phone.engine.disarm() }
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { phone.camera.stills.count == 1 && !phone.engine.tripResponder.isHandlingTrigger
                                    && !phone.engine.captureFlash }, timeout: 3), "a lit photo, taken")
        clock.now += 2
        see(Self.dark, 5, phone, clock)
        see(Self.somebody, 1, phone, clock)
        XCTAssertEqual(incidents(phone).count, 1, "still inside the 4 seconds")
        clock.now += 2
        see(Self.dark, 5, phone, clock)
        see(Self.somebody, 1, phone, clock)
        XCTAssertEqual(incidents(phone).count, 2, "a control: past them, Vision watches")
    }

    // MARK: - The network's alarm

    /// The network goes, and its alarm lights the room for Vision, which takes the bright screen's view as the normal one.
    private func loseTheNetwork(_ phone: Item265ArmingPhone, _ clock: Clock) {
        phone.engine.simulateConnectivityForTesting(online: false)
        XCTAssertTrue(pump(until: { self.isLoud(phone) }, timeout: 3), "its alarm - a control")
        XCTAssertTrue(pump(until: { phone.camera.stills.count == 1 && !phone.engine.cadenceCaptureBusy }, timeout: 3), "and its photo - a control")
        clock.now += 4.1   // the pause from the photo's start is over, the alarm's screen still bright
        see(Self.lit, 5, phone, clock)
        XCTAssertFalse(visionTripped(phone), "a control")
    }

    private func isLoud(_ phone: Item265ArmingPhone) -> Bool { phone.engine.escalation == .blackout }
    private func visionTripped(_ phone: Item265ArmingPhone) -> Bool { incidents(phone).contains { $0.triggeredSensors.contains(.vision) } }

    /// The network's alarm ends by itself, with the network still gone: the room is dark again, which is no movement. So Vision has no event of
    /// nobody, whose answer would start the alarm again, two minutes on end until somebody comes. A second later it takes the dark room as the new
    /// normal and watches: somebody who moves then is an event, and starts it. Red: the dark did.
    func testTheEndOfTheNetworksAlarmIsNoMovement() throws {
        for mode in [ResponseMode.alert, .stealth] {
            let clock = Clock()
            let phone = try watching(mode, .front, .photo, clock, light: .off, alarm: 2.6)
            defer { phone.engine.disarm() }
            loseTheNetwork(phone, clock)
            XCTAssertTrue(pump(until: { !self.isLoud(phone) }, timeout: 4), "its end, \(mode)")
            see(Self.dark, 6, phone, clock)
            XCTAssertFalse(visionTripped(phone), "nobody moved, \(mode)")
            pump(until: { false }, timeout: 0.6)
            XCTAssertFalse(isLoud(phone), "and nothing starts it again, \(mode)")
            clock.now += 0.5
            see(Self.dark, 5, phone, clock)   // the wait's end, then the settle frames
            see(Self.somebody, 1, phone, clock)
            XCTAssertTrue(pump(until: { self.visionTripped(phone) && self.isLoud(phone) }, timeout: 3), "Vision watches again, \(mode)")
        }
    }

    /// The same where the network's return ends it: no event of nobody, which in Siren mode would sound the siren. Red: there is one.
    func testTheNetworksReturnIsNoMovementEither() throws {
        let clock = Clock()
        let phone = try watching(.alert, .front, .photo, clock, light: .off, alarm: 60)
        defer { phone.engine.disarm() }
        loseTheNetwork(phone, clock)
        phone.engine.simulateConnectivityForTesting(online: true)
        XCTAssertTrue(pump(until: { !self.isLoud(phone) }, timeout: 3), "its end")
        see(Self.dark, 6, phone, clock)
        XCTAssertFalse(visionTripped(phone))
    }

    /// Vision waits only where the alarm's end darkens the screen (a guard). Under the PIN pad nothing goes dark; and while a photo is lit the screen stays
    /// lit, and that light tells of its own end. In both somebody who moves just after the alarm's end is seen.
    func testVisionGoesOnWatchingWhereTheScreenStaysLit() throws {
        for underThePad in [true, false] {
            let what = underThePad ? "the pad" : "a photo's light"
            let clock = Clock()
            let phone = try watching(.alert, .front, .photo, clock, light: underThePad ? .off : .on, alarm: 2)
            defer { phone.engine.disarm() }
            loseTheNetwork(phone, clock)
            if underThePad {
                phone.engine.beginDisarmEntry()
            } else {
                phone.camera.holdStills = true
                phone.engine.handleTrip(.motion)
                XCTAssertTrue(pump(until: { phone.camera.stills.count == 2 && phone.engine.captureFlash }, timeout: 3), "a lit photo - a control")
                clock.now += 4.1
                see(Self.lit, 5, phone, clock)
            }
            XCTAssertTrue(isLoud(phone), "a control: \(what)")
            XCTAssertTrue(pump(until: { !self.isLoud(phone) }, timeout: 4), "its end, under \(what)")
            XCTAssertEqual(phone.engine.disarmEntryActive, underThePad, "the pad is still open then - a control: \(what)")
            XCTAssertEqual(phone.engine.captureFlash, !underThePad, "a control: \(what)")
            see(Self.somebody, 1, phone, clock)
            phone.camera.releaseStills()
            XCTAssertTrue(pump(until: { self.visionTripped(phone) }, timeout: 3), "seen under \(what)")
        }
    }

    // MARK: - An ordinary warning, and the Calibrated card (the review of 2026-12-29, W6-8 and G1-2)

    /// An ordinary warning ends in a dark room, in Alert and in Siren mode: its light goes off, which is no movement. Red: Vision took it for one, and its event
    /// brought the next warning, with nobody there, every ten seconds until somebody came. A second later Vision takes the dark room as the new normal and watches:
    /// somebody who moves then is an event.
    ///
    /// With the rear lens, which doesn't see the screen, Vision goes on watching: somebody who moves right after the warning is seen (a guard).
    func testTheEndOfAWarningIsNoMovement() throws {
        for (mode, position) in [(ResponseMode.alert, CameraChoice.front), (.siren, .front), (.alert, .rear)] {
            let what = "\(mode), \(position)"
            let clock = Clock()
            let phone = try watching(mode, position, .photo, clock, light: .off)
            defer { phone.engine.disarm() }
            phone.settings.sirenRampUp = false
            phone.engine.handleTrip(.motion)
            XCTAssertTrue(pump(until: { phone.engine.alertActive && !phone.engine.tripResponder.isHandlingTrigger }, timeout: 3), "a warning - a control, \(what)")
            clock.now += 4.1
            see(position == .rear ? Self.dark : Self.lit, 5, phone, clock)
            XCTAssertTrue(pump(until: { !phone.engine.alertActive }, timeout: 12), "its end, \(what)")
            if position == .rear {
                see(Self.somebody, 1, phone, clock)
                XCTAssertTrue(pump(until: { self.visionTripped(phone) }, timeout: 3), "seen at once, \(what)")
                continue
            }
            see(Self.dark, 6, phone, clock)
            XCTAssertFalse(visionTripped(phone), "nobody moved, \(what)")
            clock.now += 0.5
            see(Self.dark, 5, phone, clock)   // the wait's end, then the settle frames
            XCTAssertFalse(visionTripped(phone), "the dark room is the new normal, \(what)")
            see(Self.somebody, 1, phone, clock)
            XCTAssertTrue(pump(until: { self.visionTripped(phone) }, timeout: 3), "Vision watches again, \(what)")
        }
    }

    /// Vision learns the room in the light of the arming screens, and the Calibrated card's end takes that light away: no movement either. Red: an event at the first
    /// picture after the card, at every arm in a dim room.
    func testTheEndOfTheCalibratedCardIsNoMovement() throws {
        let clock = Clock()
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationReview = 1
        let phone = Item265ArmingRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .vision, .camera]
            $0.cameraReadiness = .instant
            $0.cameraPosition = .front
            $0.captureMode = .photo
            $0.illumination = .off
            $0.responseMode = .stealth
            $0.jammingResponse = false
        }
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        vision.uptimeForTesting = { clock.now }
        earlier = Set(phone.store.events.map(\.id))
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        defer { phone.engine.disarm() }
        XCTAssertTrue(pump(until: { phone.engine.showingCalibrationReview && phone.camera.running }, timeout: 5), "the card - a control")
        see(Self.lit, 6, phone, clock)
        XCTAssertFalse(visionTripped(phone), "a control")
        XCTAssertTrue(pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3), "the screen is black - a control")
        see(Self.dark, 6, phone, clock)
        XCTAssertFalse(visionTripped(phone), "nobody moved")
        clock.now += 0.5
        see(Self.dark, 5, phone, clock)
        see(Self.somebody, 1, phone, clock)
        XCTAssertTrue(pump(until: { self.visionTripped(phone) }, timeout: 3), "Vision watches again")
    }

    private func clipRuns(_ phone: Item265ArmingPhone, _ position: CameraChoice) -> Bool {
        switch position {
        case .rear: phone.camera.clips == [true]   // its lamp on
        case .both: phone.camera.bothClips == 1 && phone.engine.captureFlash
        case .front, .auto: phone.camera.clips.count == 1 && phone.engine.captureFlash
        }
    }

    private func clipEnded(_ phone: Item265ArmingPhone, _ position: CameraChoice) -> Bool {
        (position == .both ? phone.camera.bothClipEnds : phone.camera.clipEnds) == 1
            && !phone.engine.tripResponder.isHandlingTrigger && !phone.engine.captureFlash
    }
}
