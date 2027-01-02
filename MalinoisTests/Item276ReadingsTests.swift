//
//  Item276ReadingsTests.swift
//  MalinoisTests
//
//  1.16's feature 3, task 1 (BACKLOG item 276; item 275's astra-2 and Gemini 4 Neon's neon-2, -8 and -9): a record's
//  sensor readings are its own armed session's, the screen flash is not asked for while the disarm pad is up, a
//  two-camera capture that falls back and captures nothing leaves the front camera's own notice, and a running
//  two-camera setup rebuilt lets exposure settle. Written before the fixes, red at the red commit for the reasons each
//  test names; the guard of the emptying at Test sensors' start came after the fix, its undo mutation its red. neon-1's
//  test is in MonitoringEngineTests, which the gate's ThreadSanitizer pass runs; neon-20's check is the static rule
//  no-public-error-description. The end look's round (gpt6.3-astra at 0f69625; the owner's "a"): its probes turned round
//  for an empty calibration that carried Vision's noise, Sound's room level or Motion's pose from an earlier session
//  (f3e1, f3e7, f3e8), the front fallback's early notice (f3e3), the clip microphone's flag (f3e9), and two guards made
//  wider (f3e12, f3e14); red at the round's red commit but for the guards. The follow-up look's round (gpt6.3-astra at
//  8bd530a; the owner's "a"): a Sound calibration that read the recorder's no-data value, alone or with a real reading
//  (f3f1), red at its red commit; one real reading is a room heard (f3f7) and the rear camera's setup starts with no
//  missing microphone (f3f8), guards, each red under its undo mutation (astra's New A and New B).
//

import AVFoundation
import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item276ReadingsTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276Readings")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The rig

    /// A phone on the charger with the camera ready (Auto), front photos, Stealth, the tripwires `configure` leaves.
    private func phone(timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                       _ configure: (AppSettings) -> Void = { _ in }) -> Item265ArmingPhone {
        let camera = FakeCamera()
        camera.visionTapActive = true
        let phone = Item265ArmingRig.phone(timing: timing, camera: camera) {
            $0.responseMode = .stealth
            $0.captureMode = .photo
            $0.cameraPosition = .front
            $0.cameraReadiness = .auto
            $0.illumination = .off
            configure($0)
        }
        phone.engine.chargingForTesting = true
        return phone
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    /// Arms, and waits until the sensors run and what going live owed (the camera's warm-up) has come.
    private func watching(_ phone: Item265ArmingPhone, file: StaticString = #filePath, line: UInt = #line) {
        Item265ArmingRig.arm(phone, file: file, line: line)
        pump(until: { false }, timeout: 0.3)
    }

    private static let scene = VisionFrame(luma: [UInt8](repeating: 100, count: VisionFrame.width * VisionFrame.height))
    /// A hand across half the view: Vision trips on it.
    private static let handAcross = VisionFrame(luma: (0..<(VisionFrame.width * VisionFrame.height)).map {
        $0 % VisionFrame.width < VisionFrame.width / 2 ? UInt8(20) : UInt8(220)
    })
    /// Fifteen of the 768 cells changed: a change Vision reads, under its trip bar (5% at Medium).
    private static let slightChange = VisionFrame(luma: (0..<(VisionFrame.width * VisionFrame.height)).map {
        $0 < 15 ? UInt8(200) : UInt8(100)
    })
    /// Thirty-two cells 20 brighter: over a fresh detector's threshold of 12, under the 36 of a noise at its cap.
    private static let smallChange = VisionFrame(luma: (0..<(VisionFrame.width * VisionFrame.height)).map {
        $0 < 32 ? UInt8(120) : UInt8(100)
    })
    /// Sixty-four cells 20 brighter: a Vision trip for a fresh detector.
    private static let changeOf64 = VisionFrame(luma: (0..<(VisionFrame.width * VisionFrame.height)).map {
        $0 < 64 ? UInt8(120) : UInt8(100)
    })
    /// Half the view darker, half lighter: two calibration frames this far apart set the noise at its cap.
    private static let halfShade = VisionFrame(luma: (0..<(VisionFrame.width * VisionFrame.height)).map {
        $0 < 384 ? UInt8(76) : UInt8(124)
    })

    /// A frame from the camera's Vision tap, as the camera delivers it.
    private func frame(_ phone: Item265ArmingPhone, _ frame: VisionFrame) {
        phone.camera.onVisionFrame?(frame, nil)
    }

    /// The newest incident whose tripwires are `sensors`, once its response has ended.
    private func record(_ phone: Item265ArmingPhone, sensors: [SensorType],
                        file: StaticString = #filePath, line: UInt = #line) -> Event? {
        let found = {
            phone.store.events.filter { $0.stateChange == nil && $0.triggeredSensors == sensors }
                .max { $0.startDate < $1.startDate }
        }
        XCTAssertTrue(pump(until: { found() != nil && !phone.engine.tripResponder.isHandlingTrigger }, timeout: 3),
                      "the \(sensors) record, its response ended", file: file, line: line)
        return found()
    }

    /// The peaks iCloud's record of `event` carries.
    private func peaks(_ event: Event) throws -> (motion: Double?, vision: Double?) {
        let data = try XCTUnwrap(event.metadataJSON)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return ((payload["motionPeak"] as? NSNumber)?.doubleValue, (payload["visionPeak"] as? NSNumber)?.doubleValue)
    }

    // MARK: - astra-2: a record's readings are its own armed session's

    /// gpt6.2-astra's first probe (item 275's astra-2), turned round: Motion and Vision read in Test sensors, both then
    /// switched off with the camera, an arm, a touch. The Touch record carries nothing the test read: no reading in its
    /// traces, none among what its signature covers, no peak in iCloud's record. Red: it carried both, as astra found.
    func testTestSensorsReadingsReachNoRecordOfALaterArm() throws {
        let phone = phone { $0.enabledSensors = [.touch, .motion, .vision, .camera] }
        let motion = try XCTUnwrap(phone.engine.monitorForTesting(.motion) as? MotionMonitor)
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        phone.engine.startDryRun()
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.vision] != nil }, timeout: 8), "the test is watching")
        pump(until: { false }, timeout: 0.2)
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.21, at: Date())
        frame(phone, Self.scene)
        frame(phone, Self.handAcross)
        XCTAssertTrue(motion.recentTrace().contains(0.21), "the test read Motion")
        XCTAssertFalse(vision.recentTrace().isEmpty, "and Vision")
        phone.engine.stopDryRun()
        phone.settings.enabledSensors = [.touch]
        watching(phone)
        defer { phone.engine.disarm() }
        phone.engine.handleTrip(.touch)
        let touch = try XCTUnwrap(record(phone, sensors: [.touch]))
        XCTAssertEqual(touch.motionTrace, [], "no Motion readings: Motion did not run in this armed session")
        XCTAssertEqual(touch.visionTrace ?? [], [], "no Vision readings either")
        let signed = touch.evidenceAttachments(primary: nil, secondary: nil).map(\.name)
        XCTAssertFalse(signed.contains("motionTrace"), "nothing of the test's among what the signature covers: \(signed)")
        XCTAssertFalse(signed.contains("visionTrace"), "\(signed)")
        let peaks = try peaks(touch)
        XCTAssertEqual(peaks.motion, 0, "no Motion peak in iCloud's record")
        XCTAssertEqual(peaks.vision, 0, "no Vision peak")
    }

    /// Vision waits a second as the Calibrated card's light goes off, and then takes the scene as its reference (the large review of 1.18, G1-2).
    private func pastTheCardsLight(_ phone: Item265ArmingPhone) {
        pump(until: { false }, timeout: VisionMonitor.waitAfterALight + 0.1)
        for _ in 0...VisionMonitor.settleFrames { frame(phone, Self.scene) }
    }

    /// gpt6.2-astra's second probe, turned round: Vision on through two armed sessions. In the first it reads a change;
    /// in the second, a fresh calibration and start, one unchanged frame is judged; the second session's record carries
    /// that one reading of no change and nothing of the first. Red: it carried the first session's change too.
    func testVisionsReadingsStartAgainAtEachArm() throws {
        let phone = phone { $0.enabledSensors = [.touch, .vision, .camera] }
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        watching(phone)
        pastTheCardsLight(phone)
        frame(phone, Self.slightChange)
        XCTAssertEqual(vision.recentTrace().count, 1, "the first armed session read a change")
        XCTAssertGreaterThan(vision.recentTrace().first ?? 0, 0)
        phone.engine.disarm()
        watching(phone)
        defer { phone.engine.disarm() }
        pastTheCardsLight(phone)   // the reference: the calibration had no frame
        frame(phone, Self.scene)   // judged: nothing changed
        phone.engine.handleTrip(.touch)
        let touch = try XCTUnwrap(record(phone, sensors: [.touch]))
        XCTAssertEqual(touch.visionTrace, [0], "one fresh reading of no change, nothing of the first armed session")
    }

    /// Motion on through two armed sessions: what it read in the first is not in the second's records, whether or not
    /// its sampling could start (the Simulator has no CoreMotion, and Motion empties its readings only at a start that
    /// samples). Red: the second session's record carried the first's reading.
    func testMotionsReadingsStartAgainAtEachArm() throws {
        let phone = phone { $0.enabledSensors = [.touch, .motion] }
        let motion = try XCTUnwrap(phone.engine.monitorForTesting(.motion) as? MotionMonitor)
        watching(phone)
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.004, at: Date())   // under its bar: no trip
        XCTAssertEqual(motion.recentTrace(), [0.004], "the first armed session read Motion")
        phone.engine.disarm()
        watching(phone)
        defer { phone.engine.disarm() }
        phone.engine.handleTrip(.touch)
        let touch = try XCTUnwrap(record(phone, sensors: [.touch]))
        XCTAssertEqual(touch.motionTrace, [], "nothing of the first armed session")
    }

    /// A guard of the rule's other start: each start of Test sensors reads from nothing earlier. Motion's row in a second
    /// test shows nothing of the first's reading. The Simulator has no CoreMotion, so only the engine's emptying at the
    /// test's start shows here; on a phone, Motion's own start empties it too.
    func testEachStartOfTestSensorsReadsFromNothingEarlier() throws {
        let phone = phone { $0.enabledSensors = [.touch, .motion, .vision, .camera] }
        let motion = try XCTUnwrap(phone.engine.monitorForTesting(.motion) as? MotionMonitor)
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        phone.engine.startDryRun()
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.vision] != nil }, timeout: 8), "the first test is watching")
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.004, at: Date())   // under its bar: no trip
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.motion]?.value == "0.004 g" }, timeout: 2),
                      "the first test read Motion")
        frame(phone, Self.scene)
        frame(phone, Self.slightChange)
        XCTAssertEqual(vision.recentTrace().count, 1, "and Vision (f3e12)")
        phone.engine.stopDryRun()
        phone.engine.startDryRun()
        defer { phone.engine.stopDryRun() }
        XCTAssertEqual(motion.recentTrace(), [], "the second test starts from no reading")
        XCTAssertEqual(vision.recentTrace(), [], "Vision's too")
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.vision] != nil }, timeout: 8), "the second test is watching")
        XCTAssertNil(phone.engine.dryRunReadings[.motion], "its row shows nothing of the first test, nor a 0.000 g that nobody measured")
    }

    /// Recalibrate, and one frame of the new test: it is the new normal, and nothing was compared yet, so Vision's row has no result, and not the one from before that
    /// would trip. The next frame has its own. Where no frame comes for more than five seconds the row has none either. Red: the old result, in red, until a second frame.
    func testVisionShowsNoResultFromBeforeRecalibrate() throws {
        let phone = phone { $0.enabledSensors = [.touch, .vision, .camera] }
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        var uptime: TimeInterval = 1_000
        vision.uptimeForTesting = { uptime }
        phone.engine.startDryRun()
        defer { phone.engine.stopDryRun() }
        XCTAssertTrue(pump(until: { phone.engine.lastCalibration != nil }, timeout: 8), "the first test is watching")
        frame(phone, Self.scene)
        frame(phone, Self.handAcross)
        XCTAssertEqual(vision.liveReading()?.hot, true, "a control: \(String(describing: vision.liveReading()))")
        phone.engine.recalibrateDryRun()
        XCTAssertTrue(pump(until: { phone.engine.lastCalibration != nil }, timeout: 8), "the second is watching")
        frame(phone, Self.scene)
        XCTAssertEqual(vision.liveReading()?.value, "-", "nothing compared yet")
        frame(phone, Self.scene)
        XCTAssertEqual(vision.liveReading()?.value, "0% of view changed")
        uptime += 5
        XCTAssertNotNil(vision.liveReading(), "five seconds without a frame")
        uptime += 0.1
        XCTAssertNil(vision.liveReading(), "and more")
    }

    /// A frame that Vision doesn't compare takes the last result away: after a gap in the frames, on another lens, after a light of Malinois's own, and the few that
    /// follow each. Meanwhile the row waits, and doesn't say that Vision gets no readings, since frames come. Red: the old result, in red, under a fresh time.
    func testAFrameThatIsNotComparedTakesTheLastResultAway() throws {
        let phone = phone { $0.enabledSensors = [.touch, .vision, .camera] }
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor), start = ContinuousClock.now
        var uptime: TimeInterval = 1_000
        vision.uptimeForTesting = { uptime }
        phone.engine.startDryRun()
        defer { phone.engine.stopDryRun() }
        XCTAssertTrue(pump(until: { phone.engine.lastCalibration != nil }, timeout: 8), "a control: the test is watching")
        phone.engine.lapseClockForTesting = { start + .seconds(60) }   // long past the first three seconds
        frame(phone, Self.scene)
        let row = { phone.engine.dryRunReadings[.vision] }
        for why in ["a gap", "another lens", "a light of its own"] {
            frame(phone, Self.scene)
            vision.rearm()
            frame(phone, Self.handAcross)
            XCTAssertEqual(vision.liveReading()?.hot, true, "a control, \(why): \(String(describing: vision.liveReading()))")
            switch why {
            case "a gap": uptime += VisionMonitor.frameGapForResettle + 1
            case "another lens":
                vision.pauseForLensChange()
                frame(phone, Self.scene)
                XCTAssertEqual(vision.liveReading()?.value, "-", "while the lens changes")
                vision.endLensPause()
            default:
                vision.lightWentOff()
                frame(phone, Self.scene)
                XCTAssertEqual(vision.liveReading()?.value, "-", "while it waits after the light")
                uptime += VisionMonitor.waitAfterALight
            }
            for number in 0..<(why == "another lens" ? VisionMonitor.settleFrames : VisionMonitor.settleFrames + 1) {
                frame(phone, Self.scene)
                XCTAssertEqual(vision.liveReading()?.value, "-", "\(why), frame \(number)")
                XCTAssertEqual(vision.liveReading()?.hot, false, "\(why), frame \(number)")
            }
            XCTAssertTrue(pump(until: { row()?.value == "-" }, timeout: 2), "\(why): \(String(describing: row()))")
            XCTAssertEqual(row()?.detail, "…", "it waits, and is not silent")
            frame(phone, Self.scene)
            XCTAssertEqual(vision.liveReading()?.value, "0% of view changed", "\(why): the first that is compared")
        }
        uptime += VisionMonitor.frameGapForResettle + 1
        XCTAssertTrue(pump(until: { row()?.detail == "Vision gets no readings, so it can't trip." }, timeout: 2), "none comes: \(String(describing: row()))")
    }

    /// The sentence at the top holds whichever tripwires are on: it asks for no noise, since Sound is off in a new install and nothing there would hear it. Sound's own row
    /// asks for a clap or a word (the first look at 1.18's pictures, 02). Red: "make noise".
    func testTheTopAsksForNoNoise() throws {
        for sensors in [Set<SensorType>([.touch, .motion]), [.touch, .audio]] {
            let phone = phone { $0.enabledSensors = sensors }
            defer { phone.engine.stopDryRun() }
            let shown = try shownOnScreen(DryRunView().environmentObject(phone.engine).environmentObject(phone.settings), in: CGSize(width: 402, height: 2_000)).shown
            XCTAssertTrue(shown.contains("Move or tap the phone to see each sensor react. Nothing is recorded and no events are logged."), "\(sensors): \(shown)")
            XCTAssertFalse(shown.contains { $0.contains("noise") }, "\(sensors): \(shown)")
            XCTAssertEqual(shown.contains("Clap or speak close to the phone."), sensors.contains(.audio), "\(sensors): \(shown)")
        }
    }

    /// Vision is on and Camera is off: its row says so in Settings' words from the start, and asks nobody to wave. With both on it has its hint, and with Vision off there is
    /// no row. Red: a dash and the hint, for as long as the test ran.
    func testVisionsRowSaysThatCameraIsOff() throws {
        let says = "Camera is off, so Vision won't monitor. Turn Camera on in Capture."
        for (sensors, told, asked) in [(Set<SensorType>([.touch, .vision]), true, false), ([.touch, .vision, .camera], false, true), ([.touch], false, false)] {
            let phone = phone { $0.enabledSensors = sensors }
            defer { phone.engine.stopDryRun() }
            let shown = try shownOnScreen(DryRunView().environmentObject(phone.engine).environmentObject(phone.settings), in: CGSize(width: 402, height: 2_000)).shown
            XCTAssertEqual(shown.contains(says), told, "\(sensors): \(shown)")
            XCTAssertEqual(shown.contains(SensorType.vision.testHint), asked, "\(sensors): \(shown)")
        }
    }

    /// Vision and Camera are on and iOS keeps the camera from Malinois, or Battery mode is Battery saver: Vision's row says that in Settings' words, and doesn't ask
    /// for a charger or a wave (1.18's large review, G3-3). On Auto without a charger it says as before that no picture comes, and why. Red: "No frames", for all of them.
    func testVisionsRowSaysWhyTheCameraGivesNoPicture() throws {
        let refused = "Malinois isn't allowed to use the camera, so Vision won't monitor."
        let neverAsked = "Camera access hasn't been allowed yet, so Vision won't monitor. Malinois asks for it at an ARM tap that needs it, with Guided Access off."
        let saver = "Battery mode is Battery saver, so Vision won't monitor. Choose Auto or Instant in Capture."
        let cases: [(what: String, video: AVAuthorizationStatus, mode: CameraReadiness, says: String?)] = [
            ("refused", .denied, .auto, refused), ("not allowed to anybody", .restricted, .instant, refused), ("never asked", .notDetermined, .auto, neverAsked),
            ("Battery saver", .authorized, .batterySaver, saver), ("Auto without a charger", .authorized, .auto, nil)
        ]
        for (what, video, mode, says) in cases {
            let phone = phone { $0.enabledSensors = [.touch, .vision, .camera]; $0.cameraReadiness = mode }
            phone.camera.videoPermission = video
            phone.camera.visionTapActive = nil
            phone.engine.chargingForTesting = false
            defer { phone.engine.stopDryRun() }
            phone.engine.startDryRun()
            XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.vision]?.value == "No frames" }, timeout: 8), "\(what): no picture comes - a control")
            let shown = try shownOnScreen(DryRunView().environmentObject(phone.engine).environmentObject(phone.settings), in: CGSize(width: 402, height: 2_000)).shown
            for words in [refused, neverAsked, saver] { XCTAssertEqual(shown.contains(words), words == says, "\(what): \(words): \(shown)") }
            XCTAssertEqual(shown.contains("needs the camera warm - plugged in (Auto) or Instant mode"), says == nil, "\(what): \(shown)")
            XCTAssertEqual(shown.contains(SensorType.vision.testHint), says == nil, "\(what): \(shown)")
        }
    }

    /// A tripwire off for the armed session gives its records nothing, whatever its monitor holds: here a reading
    /// delivered to Motion while it is off, as a stopped sampling run's late answer would be. The response's record and
    /// the Signal loss record read by the same rule. Red: both carried it.
    func testATripwireOffForTheArmedSessionGivesItsRecordsNoReadings() throws {
        let phone = phone { $0.enabledSensors = [.touch] }
        let motion = try XCTUnwrap(phone.engine.monitorForTesting(.motion) as? MotionMonitor)
        watching(phone)
        defer { phone.engine.disarm() }
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.004, at: Date())   // under its bar: no trip
        XCTAssertEqual(motion.recentTrace(), [0.004], "a reading reached the monitor while Motion was off")
        phone.engine.handleTrip(.touch)
        let touch = try XCTUnwrap(record(phone, sensors: [.touch]))
        XCTAssertEqual(touch.motionTrace, [], "the response's record: nothing from a tripwire that is off")
        let signalLoss = phone.engine.logBlackoutRecord()
        XCTAssertEqual(signalLoss.motionTrace, [], "the Signal loss record: the same")
    }

    // MARK: - neon-2: no screen flash asked for while the disarm pad is up

    /// The pad's windows as Item265PadQuietTests has them, its own timers set far off.
    private static let padTiming: EngineTiming = {
        var t = EngineCharacterizationTests.fastTiming
        t.disarmActivityGrace = 20
        t.disarmWarningCap = 30
        t.disarmEntryTimeout = 600
        t.disarmEntryCeiling = 1_200
        return t
    }()

    /// The pad's clock, moved by the test.
    private final class PadClock {
        var now = ContinuousClock.now
        var wall = Date()
        func advance(_ seconds: Double) {
            now = now.advanced(by: .milliseconds(Int64(seconds * 1_000)))
            wall = wall.addingTimeInterval(seconds)
        }
    }

    /// Every value the engine's screen flash takes.
    private final class FlashRecorder {
        var values: [Bool] = []
        var subscription: AnyCancellable?
    }

    /// Gemini 4 Neon's neon-2 (item 275): the armed screen draws no white light while the disarm pad is up, so the engine
    /// asks for none. A front photo with the light on, while the pad is up and no key has been pressed for 25 seconds: no
    /// flash asked for. Red: the engine asked for it, the screen at full brightness, for a light the screen never drew.
    func testNoScreenFlashIsAskedForWhileTheDisarmPadIsUp() throws {
        let phone = phone(timing: Self.padTiming) {
            $0.enabledSensors = [.touch, .motion, .camera]
            $0.illumination = .on
        }
        watching(phone)
        defer { phone.engine.disarm() }
        let pad = phone.engine.disarmEntryForTesting
        let clock = PadClock()
        pad.uptimeForTesting = { clock.now }
        pad.wallClockForTesting = { clock.wall }
        let flashes = FlashRecorder()
        flashes.subscription = phone.engine.$captureFlash.sink { flashes.values.append($0) }
        phone.engine.beginDisarmEntry()
        clock.advance(25)
        XCTAssertTrue(phone.engine.disarmEntryActive, "the pad is up")
        XCTAssertFalse(pad.lightSuppressed, "25 s without a key")
        let stills = phone.camera.stills.count
        phone.engine.handleTrip(.motion)
        let trip = try XCTUnwrap(record(phone, sensors: [.motion]))
        XCTAssertGreaterThan(phone.camera.stills.count, stills, "the photo was taken")
        XCTAssertNotNil(trip.mediaFilename)
        XCTAssertFalse(flashes.values.contains(true), "no screen flash asked for while the pad is up: \(flashes.values)")
    }

    // MARK: - neon-8: a two-camera fallback that captures nothing leaves the front camera's own notice

    /// The pipeline alone, a fake camera and a fake host, as EvidenceCapturePipelineTests runs it.
    private func pipeline(_ configure: (FakeCamera) -> Void) -> (EvidenceCapturePipeline, FakeCamera, FakeCaptureHost) {
        var timing = EngineTiming.production
        timing.reconfigureSettle = 0.01
        timing.autoExposureSettle = 0.01
        timing.flashSettle = 0.01
        timing.warmUpDeadline = 0.2
        let camera = FakeCamera()
        camera.supportsMultiCam = true
        configure(camera)
        let host = FakeCaptureHost()
        let pipeline = EvidenceCapturePipeline(camera: camera, timing: timing)
        pipeline.host = host
        return (pipeline, camera, host)
    }

    /// Gemini 4 Neon's neon-8 (item 275): the two-camera setup fails, the front camera's fallback photo fails too. Home's
    /// last notice is the front camera's own, not "Rear camera unavailable", which said nothing of a total failure. Red:
    /// "Rear camera unavailable" replaced it.
    func testAFallbackWhosePhotoFailsLeavesTheFrontCamerasOwnNotice() async {
        let (pipeline, _, host) = pipeline {
            $0.multiCamWarmUpError = CameraController.CameraError.unavailable
            $0.stillError = CameraController.CameraError.captureFailed
        }
        let both = await pipeline.captureBoth(mode: .photo, illumination: .off)
        XCTAssertNil(both.front)
        XCTAssertNil(both.rear)
        XCTAssertEqual(host.notices.last ?? nil, "A camera capture failed - an event may be missing its photo or clip.",
                       "the front camera's own notice: \(host.notices)")
    }

    /// The same when the front camera's own warm-up fails: its notice stays. Red: "Rear camera unavailable" replaced it.
    func testAFallbackWhoseWarmUpFailsLeavesTheFrontCamerasOwnNotice() async {
        let (pipeline, _, host) = pipeline { $0.warmUpError = CameraController.CameraError.unavailable }
        let both = await pipeline.captureBoth(mode: .photo, illumination: .off)
        XCTAssertNil(both.front)
        XCTAssertEqual(host.notices.last ?? nil,
                       "Camera unavailable - an evidence capture failed. Check camera permission in iOS Settings.",
                       "the front camera's own notice: \(host.notices)")
    }

    /// A guard: a fallback whose front photo is taken still says the rear camera is unavailable.
    func testAFallbackWithItsFrontPhotoSaysTheRearCameraIsUnavailable() async {
        let (pipeline, _, host) = pipeline { $0.multiCamWarmUpError = CameraController.CameraError.unavailable }
        let both = await pipeline.captureBoth(mode: .photo, illumination: .off)
        XCTAssertNotNil(both.front, "the front's photo")
        XCTAssertEqual(host.notices.last ?? nil, "Rear camera unavailable - see the event for capture details.")
    }

    // MARK: - neon-9: a running two-camera setup rebuilt lets exposure settle

    /// Gemini 4 Neon's neon-9 (item 275): the two-camera setup, running, rebuilt (from clips to photos, as a siren's
    /// escalation asks) answers that exposure must settle, as the single camera's warm-up does; one used as it is does
    /// not. The camera's test switches stand in for the hardware the Simulator lacks: the setup counts as running, and
    /// its configuration answers whether it rebuilt. Red: a rebuild while running answered no settle.
    func testARunningTwoCameraSetupRebuiltLetsExposureSettle() async throws {
        let controller = CameraController()
        controller.testHooks.withLock {
            $0.cameraRuns = true
            $0.multiCamSupported = true
            $0.multiCamRebuilt = true
        }
        let rebuilt = try await controller.warmUpMultiCam(forClips: false)
        XCTAssertTrue(rebuilt.settle, "rebuilt while running: exposure settles")
        XCTAssertEqual(rebuilt.state, .running)
        controller.testHooks.withLock { $0.multiCamRebuilt = false }
        let reused = try await controller.warmUpMultiCam(forClips: false)
        XCTAssertFalse(reused.settle, "used as it is while running: nothing to settle")
    }

    // MARK: - The end look's round: an empty calibration carries nothing of an earlier session (f3e1, f3e7, f3e8)

    /// gpt6.3-astra's f3e1, turned round: an arm whose calibration gets no frame judges with a fresh detector's noise.
    /// The first arm's two calibration frames set the noise at its cap; the second arm's calibration gets none. The same
    /// change then reads as a fresh detector reads it. Red: it read 0%, under a threshold three times the fresh one's.
    func testAnArmWhoseCalibrationGetsNoFrameJudgesWithAFreshDetectorsNoise() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 0.6
        let phone = phone(timing: timing) { $0.enabledSensors = [.touch, .camera, .vision] }
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { phone.engine.state == .calibrating && phone.engine.armedSince == nil }, timeout: 2),
                      "the first arm calibrates")
        frame(phone, Self.scene)
        frame(phone, Self.handAcross)
        XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 3))
        phone.engine.disarm()
        watching(phone)
        defer { phone.engine.disarm() }
        var fresh = VisionDetector()
        fresh.beginCalibration()
        fresh.endCalibration()
        _ = fresh.evaluate(Self.scene, tripFraction: 0.05)
        _ = fresh.evaluate(Self.smallChange, tripFraction: 0.05)
        XCTAssertGreaterThan(fresh.trace.first ?? 0, 0.04, "a fresh detector reads the change")
        XCTAssertEqual(vision.recentTrace(), [])
        pastTheCardsLight(phone)
        frame(phone, Self.smallChange)
        phone.engine.handleTrip(.touch)
        let touch = try XCTUnwrap(record(phone, sensors: [.touch]))
        XCTAssertEqual(touch.visionTrace, fresh.trace, "the same change read as a fresh detector reads it")
    }

    /// f3e1 through Test sensors, turned round: an arm on battery, its camera warmed only once plugged in (no frame in its
    /// calibration), reads the same change the same whether or not Test sensors learned a noise before it. Red: after
    /// Test sensors the change read 0%, and no Vision event came.
    func testTestSensorsDoNotChangeWhatALaterArmsVisionReads() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 0.5
        let phone = phone(timing: timing) { $0.enabledSensors = [.touch, .vision, .camera] }
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        func armOnBatteryThenPlugIn() -> [Double] {
            phone.engine.chargingForTesting = false
            watching(phone)
            defer { phone.engine.disarm() }
            phone.engine.chargingForTesting = true
            let warmUps = phone.camera.warmUps.count
            phone.engine.handleBatteryStateChange(charging: true)
            XCTAssertTrue(pump(until: { phone.camera.warmUps.count > warmUps }, timeout: 1), "plugged in: the camera warms")
            pastTheCardsLight(phone)
            frame(phone, Self.changeOf64)
            let read = vision.recentTrace()
            XCTAssertTrue(pump(until: { !phone.engine.tripResponder.isHandlingTrigger }, timeout: 2))
            return read
        }
        let before = armOnBatteryThenPlugIn()
        XCTAssertEqual(before, [64.0 / 768], "with no earlier calibration: the change read in full")
        phone.engine.startDryRun()
        XCTAssertTrue(pump(until: { phone.engine.dryRunCountdown == nil }, timeout: 5), "Test sensors calibrates")
        frame(phone, Self.scene)
        frame(phone, Self.halfShade)
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.vision] != nil }, timeout: 2))
        phone.engine.stopDryRun()
        XCTAssertEqual(armOnBatteryThenPlugIn(), before, "Test sensors changed nothing of the later arm's reading")
        XCTAssertEqual(phone.store.events.filter { $0.triggeredSensors == [.vision] }.count, 2, "a Vision event each time")
    }

    /// f3e1's other half: a calibration's start forgets the earlier session's noise and scene, so one that gets no frame
    /// leaves a fresh detector's noise, and a rebaseline before the session's first frame finds no scene to take. Red:
    /// the noise stood at its cap, and the rebaseline took the frame the earlier session saw last.
    func testACalibrationsStartForgetsTheEarlierNoiseAndScene() {
        var detector = VisionDetector()
        detector.beginCalibration()
        detector.calibrate(Self.scene)
        detector.calibrate(Self.handAcross)
        detector.endCalibration()
        XCTAssertEqual(detector.noise, VisionDetector.maxNoise, "two calibration frames far apart: the noise at its cap")
        _ = detector.evaluate(Self.scene, tripFraction: 0.05)
        detector.beginCalibration()
        detector.endCalibration()
        XCTAssertEqual(detector.noise, VisionDetector.minNoise, "a fresh detector's noise")
        detector.rebaseline()
        XCTAssertFalse(detector.hasBaseline, "no scene of the earlier session")
    }

    /// The microphone, as a test sets it for Sound: up or down, and the level it reads.
    private final class Microphone {
        var up = true
        var level = -62.0
    }

    /// gpt6.3-astra's f3e7, turned round: an arm whose calibration hears nothing (the microphone down) does not judge with
    /// the room level an earlier calibration learned; its warm-up learns the room first, as on a fresh install. Red: the
    /// earlier session's quiet level made the first louder reading a Sound trip. The reading is over the trip bar of the
    /// default level too, so only the warm-up keeps it from tripping (chain 1.16a's `undo_276f3a.py` 22).
    func testSoundsArmWithNoCalibrationSampleLearnsTheRoomFirst() throws {
        let phone = phone { $0.enabledSensors = [.touch, .audio] }
        let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        let mic = Microphone()
        audio.recordingForTesting = { mic.up }
        audio.currentLevelForTesting = { mic.level }
        audio.deactivateAudioSessionForTesting = {}
        watching(phone)
        XCTAssertEqual(audio.calibratedBaselineDB, -62, "the first arm learned a quiet room")
        phone.engine.disarm()
        mic.up = false
        watching(phone)
        defer { phone.engine.disarm() }
        mic.level = -30   // over the default -50 plus Medium's 14 dB, as well as the earlier -62's bar
        mic.up = true
        audio.queuedMeterTickForTesting(calibration: false)()
        mic.up = false
        pump(until: { false }, timeout: 0.3)
        XCTAssertFalse(phone.store.events.contains { $0.triggeredSensors == [.audio] },
                       "the first reading, over the trip bar, is the room's, being learned: no Sound trip")
    }

    /// gpt6.3-astra's f3e8, turned round: an arm whose calibration gets no Motion reading takes its first watched reading
    /// as the pose, not the pose an earlier session left. The first arm learned face up and was stood upright (a Motion
    /// trip, its pose moved there); the second arm's calibration gets nothing and the phone lies face up: no trip, and a
    /// tilt from there still trips. Red: judged against the earlier upright pose, the first reading tripped Motion.
    func testMotionTakesItsFirstReadingAsThePoseWhenItsCalibrationGetsNone() throws {
        let phone = phone { $0.enabledSensors = [.touch, .motion] }
        let motion = try XCTUnwrap(phone.engine.monitorForTesting(.motion) as? MotionMonitor)
        motion.calibrationReadingsForTesting = [0.010, 0.011, 0.012]   // each with a face-up pose
        watching(phone)
        motion.sampleForTesting(gravity: (0, 1, 0), accel: 0.004, at: Date())
        _ = try XCTUnwrap(record(phone, sensors: [.motion]), "stood upright: the first arm's Motion trip")
        phone.engine.disarm()
        motion.calibrationReadingsForTesting = []
        watching(phone)
        defer { phone.engine.disarm() }
        let trips = { phone.store.events.filter { $0.triggeredSensors == [.motion] }.count }
        let before = trips()
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.004, at: Date())
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(trips(), before, "lying face up, still: its first reading is the pose")
        motion.sampleForTesting(gravity: (0, 1, 0), accel: 0.004, at: Date())
        XCTAssertTrue(pump(until: { trips() > before }, timeout: 2), "stood upright from there: a Motion trip")
    }

    /// f3e7's other half, a guard: after a calibration that heard nothing, Sound's warm-up learns a louder room from the
    /// default level, not from an earlier quiet room's, so the room's own sounds 10 dB over it do not trip. Its red is the
    /// undo list's mutation that leaves the earlier level standing at the calibration's start.
    func testSoundsWarmUpAfterAnEmptyCalibrationStartsFromTheDefaultLevel() throws {
        let phone = phone { $0.enabledSensors = [.touch, .audio] }
        let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        let mic = Microphone()
        audio.recordingForTesting = { mic.up }
        audio.currentLevelForTesting = { mic.level }
        audio.deactivateAudioSessionForTesting = {}
        watching(phone)
        XCTAssertEqual(audio.calibratedBaselineDB, -62, "the first arm learned a quiet room")
        phone.engine.disarm()
        mic.up = false
        watching(phone)
        defer { phone.engine.disarm() }
        XCTAssertEqual(audio.calibratedBaselineDB, AudioMonitor.defaultBaselineDB, "a calibration that heard nothing")
        mic.level = -44
        mic.up = true
        let tick = audio.queuedMeterTickForTesting(calibration: false)
        for _ in 0..<15 { tick() }   // the warm-up learns the room
        mic.level = -34
        tick()
        mic.up = false
        pump(until: { false }, timeout: 0.3)
        XCTAssertFalse(phone.store.events.contains { $0.triggeredSensors == [.audio] }, "10 dB over a room at -44: no trip")
    }

    /// f3e8's other half, a guard: a re-arm before Motion's first reading takes no pose from an earlier session. The first
    /// arm ended upright; the second learned face up from its calibration; a touch's response re-arms every tripwire
    /// before Motion reads anything; then the phone, still face up, reads: no trip. Its red is the undo list's mutation
    /// that leaves the last reading of the earlier session standing at the calibration's start.
    func testARearmBeforeMotionsFirstReadingTakesNoPoseFromAnEarlierSession() throws {
        let phone = phone { $0.enabledSensors = [.touch, .motion] }
        let motion = try XCTUnwrap(phone.engine.monitorForTesting(.motion) as? MotionMonitor)
        motion.calibrationReadingsForTesting = [0.010, 0.011, 0.012]   // each with a face-up pose
        watching(phone)
        motion.sampleForTesting(gravity: (0, 1, 0), accel: 0.004, at: Date())
        _ = try XCTUnwrap(record(phone, sensors: [.motion]), "stood upright: the first arm's Motion trip")
        phone.engine.disarm()
        watching(phone)
        defer { phone.engine.disarm() }
        phone.engine.handleTrip(.touch)
        _ = try XCTUnwrap(record(phone, sensors: [.touch]), "a touch's response, its re-arm before any Motion reading")
        let trips = { phone.store.events.filter { $0.triggeredSensors == [.motion] }.count }
        let before = trips()
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.004, at: Date())
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(trips(), before, "still face up, as calibrated: no trip")
    }

    // MARK: - The end look's round: the task's own (f3e3, f3e9, f3e14)

    /// gpt6.3-astra's f3e3, turned round: the two-camera setup fails and the owner disarms while the front camera's
    /// fallback warms. Nothing was recorded, and Home claims no front recording. Red: "Multi-cam capture unavailable -
    /// recorded the front camera only." stood on Home, posted before the front camera was asked for anything.
    func testADisarmDuringTheFrontFallbackLeavesNoClaimOfAFrontRecording() throws {
        let phone = phone {
            $0.enabledSensors = [.touch, .motion, .camera]
            $0.cameraPosition = .both
        }
        phone.camera.supportsMultiCam = true
        watching(phone)
        phone.engine.beginDisarmEntry()
        phone.camera.multiCamWarmUpError = CameraController.CameraError.unavailable
        let warming = TestFlag()
        phone.camera.onWarmUpForTesting = { warming.value = true }
        phone.camera.warmUpDelay = 0.45
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { warming.value }, timeout: 1), "the front camera's fallback warms")
        phone.engine.disarm()
        // The trip's response writes the capture's failure a turn after the pipeline stops being busy: wait for the record.
        XCTAssertTrue(pump(until: { phone.store.events.first { $0.triggeredSensors == [.motion] }?.captureFailure != nil },
                           timeout: 2), "the trip's record carries its capture's failure")
        let trip = try XCTUnwrap(phone.store.events.first { $0.triggeredSensors == [.motion] })
        XCTAssertNil(trip.mediaFilename)
        XCTAssertNil(trip.secondaryMediaFilename)
        XCTAssertEqual(trip.captureFailure, CaptureFailureReason.disarmed.rawValue)
        XCTAssertEqual(phone.camera.stills.count, 0, "no photo was taken")
        XCTAssertFalse(phone.engine.cameraNotice?.contains("recorded the front camera only") == true,
                       "Home: \(phone.engine.cameraNotice ?? "no notice")")
    }

    /// gpt6.3-astra's f3e9, turned round: each single-camera setup starts with no missing microphone, set again only when
    /// a clip's microphone cannot attach, so a photo setup after a silent clip setup leaves no clip warning standing. The
    /// Simulator has no camera: what runs is the setup's start, before the camera is looked up. Red: the flag stood.
    func testASingleCameraSetupStartsWithNoMissingMicrophone() async throws {
        let controller = CameraController()
        controller.testHooks.withLock { $0.cameraRuns = true }
        controller.writeFlagsOnTheQueueForTesting(visionTapActive: nil, micUnavailableForClips: true)
        _ = try? await controller.warmUp(forClips: false, camera: .front)
        XCTAssertFalse(controller.micUnavailableForClips, "a photo setup asks for no microphone")
    }

    /// gpt6.3-astra's f3e14: a two-camera fallback whose front clip does not start leaves the front camera's own notice.
    /// A guard, passing before the round: the notice tests above take photos.
    func testAFallbackWhoseClipDoesNotStartLeavesTheFrontCamerasOwnNotice() async {
        let (pipeline, _, host) = pipeline {
            $0.multiCamWarmUpError = CameraController.CameraError.unavailable
            $0.clipStartRefused = true
        }
        let both = await pipeline.captureBoth(mode: .clip3, illumination: .off)
        XCTAssertNil(both.front)
        XCTAssertNil(both.rear)
        XCTAssertEqual(host.notices.last ?? nil, "A camera capture failed - an event may be missing its photo or clip.")
    }

    // MARK: - The follow-up look's round: what Sound's calibration counts (f3f1, f3f7) and the rear camera's setup (f3f8)

    /// Counts a monitor's trips.
    private final class Trips {
        var count = 0
    }

    /// Sound's monitor on its own: its recorder says it records, reads `mic.level`, and its trips are counted.
    private func sound() -> (audio: AudioMonitor, mic: Microphone, trips: Trips) {
        let audio = AudioMonitor()
        let mic = Microphone()
        let trips = Trips()
        audio.recordingForTesting = { mic.up }
        audio.currentLevelForTesting = { mic.level }
        audio.deactivateAudioSessionForTesting = {}
        audio.onTrip = { _ in trips.count += 1 }
        return (audio, mic, trips)
    }

    /// A calibration that reads each of `levels` once, then go-live.
    private func calibrateAndGoLive(_ audio: AudioMonitor, _ mic: Microphone, levels: [Double]) {
        audio.beginCalibration()
        let read = audio.queuedMeterTickForTesting(calibration: true)
        for level in levels {
            mic.level = level
            read()
        }
        audio.endCalibration()
        audio.start()
    }

    /// gpt6.3-astra's f3f1, turned round: a recorder just restarted says it records before it has measured anything and
    /// reads its no-data value, -160 dBFS. A calibration of only those readings heard no room, so Sound learns the room
    /// first from the default level, and the unchanged room trips nothing when it is heard. Red: the no-data value was
    /// learned as a -160 room, Sound went live at once, and the room's first reading was a Sound trip.
    func testACalibrationOfOnlyTheRecordersNoDataValueLearnsNoRoom() {
        let (audio, mic, trips) = sound()
        defer { audio.stop() }
        calibrateAndGoLive(audio, mic, levels: [-160, -160, -160])
        XCTAssertEqual(audio.calibratedBaselineDB, AudioMonitor.defaultBaselineDB, "no room was heard")
        XCTAssertEqual(audio.warmupSamplesRemainingForTesting, 15, "Sound learns the room first")
        mic.level = -50   // the room, unchanged
        audio.queuedMeterTickForTesting(calibration: false)()
        XCTAssertEqual(trips.count, 0, "the room's first reading: no Sound trip")
    }

    /// f3f1's mixed case: a calibration that read the no-data value and one real reading learns the room from the real
    /// one alone and hears at once. Red: the two readings' median, -105, made the unchanged room a Sound trip.
    func testACalibrationLearnsTheRoomFromItsRealReadingsAlone() {
        let (audio, mic, trips) = sound()
        defer { audio.stop() }
        calibrateAndGoLive(audio, mic, levels: [-160, -50])
        XCTAssertEqual(audio.calibratedBaselineDB, -50, "the room, from its one real reading")
        XCTAssertEqual(audio.warmupSamplesRemainingForTesting, 0, "a room heard: Sound hears at once")
        audio.queuedMeterTickForTesting(calibration: false)()
        XCTAssertEqual(trips.count, 0, "the unchanged room: no Sound trip")
    }

    /// gpt6.3-astra's f3f7, a guard: one real reading is a room heard, so Sound hears at once after it, and a loud sound
    /// at go-live trips. Its red is the undo list's mutation that asks for more than one reading (astra's New A).
    func testOneRealCalibrationReadingIsARoomHeard() {
        let (audio, mic, trips) = sound()
        defer { audio.stop() }
        calibrateAndGoLive(audio, mic, levels: [-50])
        XCTAssertEqual(audio.calibratedBaselineDB, -50, "the room, from its one reading")
        XCTAssertEqual(audio.warmupSamplesRemainingForTesting, 0, "a room heard: Sound hears at once")
        mic.level = -20
        audio.queuedMeterTickForTesting(calibration: false)()
        XCTAssertEqual(trips.count, 1, "a sound 30 dB over the room at go-live trips")
    }

    /// gpt6.3-astra's f3f8, a guard: the rear camera's setup also starts with no missing microphone, so a photo setup there
    /// after a silent clip setup leaves no clip warning standing. Its red is the undo list's mutation that empties the
    /// flag for the front camera's setup only (astra's New B).
    func testARearCameraSetupStartsWithNoMissingMicrophone() async throws {
        let controller = CameraController()
        controller.testHooks.withLock { $0.cameraRuns = true }
        controller.writeFlagsOnTheQueueForTesting(visionTapActive: nil, micUnavailableForClips: true)
        _ = try? await controller.warmUp(forClips: false, camera: .rear)
        XCTAssertFalse(controller.micUnavailableForClips, "a photo setup asks for no microphone")
    }
}
