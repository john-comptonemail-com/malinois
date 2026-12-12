//
//  Item265TripwireOutageTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3, part 4 (docs/design/owner-told.md, sections 4 and 9; mythos-5 (a), Codex-4; the looks' -15,
//  -16, -36, -37): Sound's outage rule for all three tripwires. An outage writes an entry when it opens and one when it
//  ends, Motion's and Vision's end with its length; at most three of each tripwire per armed session, the third's end not
//  written; the disarm ends nothing; a suspension's lapse is left out of an open outage's length, and a 30 s not yet run
//  starts again on return. Motion's outage runs from its last real reading to its first after the stall; Vision's from
//  the engine's stand-down on battery under Auto, or iOS's interruption in front, to the first frame evaluated again.
//  Written before the change, red at that commit unless marked a control. The end look's -4 (time away before an
//  outage opens) and -5 (Control Centre over the app is no lapse) came with their fixes, red before them.
//

import XCTest
@testable import Malinois

@MainActor
final class Item265TripwireOutageTests: XCTestCase {
    // The MainActor tests and XCTest's synchronous main-thread tearDown are the only accesses.
    nonisolated(unsafe) private var storesForTeardown: [EventStore] = []

    private struct Rig {
        let engine: MonitoringEngine
        let camera: FakeCamera
        let store: EventStore
    }

    /// The uptime clock the test drives, for the monitors and the engine's outages alike.
    private final class Clock { var now: TimeInterval = 0 }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Outage")
    }

    override func tearDown() {
        let stores = storesForTeardown
        MainActor.assumeIsolated {
            TestIsolation.letQueuedWorkLand()
            TestIsolation.disarmTrackedEngines()
            stores.forEach { $0.drainIOForTesting() }
        }
        storesForTeardown.removeAll()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The tracker (pure)

    /// Zero to four openings: none open ends nothing; an outage already open is the same outage; the first and second
    /// end with their lengths; the third's end is not written, and a fourth writes nothing.
    func testZeroToFourOpeningsAndTheThirdsEndNotWritten() {
        var tracker = OutageTracker()
        XCTAssertNil(tracker.end(at: 10), "none open: no end")
        XCTAssertTrue(open(&tracker, since: 100), "the first opens")
        XCTAssertFalse(open(&tracker, since: 105), "one open already: the same outage")
        XCTAssertEqual(tracker.end(at: 225), 125, "its length from its start")
        XCTAssertNil(tracker.end(at: 230), "ended already")
        XCTAssertTrue(open(&tracker, since: 300), "the second opens")
        XCTAssertEqual(tracker.end(at: 310), 10)
        XCTAssertTrue(open(&tracker, since: 400), "the third opens")
        XCTAssertNil(tracker.end(at: 410), "the third's end is not written: the log errs toward unavailable")
        XCTAssertFalse(open(&tracker, since: 500), "a fourth is not written")
        XCTAssertNil(tracker.end(at: 510))
    }

    /// An outage opened from `since`, with the away clock's reading at `since` (taken then, as the engine does at a stop or
    /// a first missed beat; read now, here, with no time away since).
    private func open(_ tracker: inout OutageTracker, since: TimeInterval) -> Bool {
        tracker.open(since: since, awayAtSince: tracker.awayClock(at: since))
    }

    /// A suspension's lapse is left out of an open outage's length, on the tracker's own clock; one with nothing open
    /// changes nothing; the outage stays open across it, with its count.
    func testASuspensionsLapseIsLeftOutOfAnOpenOutagesLength() {
        var tracker = OutageTracker()
        tracker.appLeft(at: 10)
        tracker.appReturned(at: 70)
        XCTAssertTrue(open(&tracker, since: 100))
        tracker.appLeft(at: 130)
        tracker.appReturned(at: 190)
        XCTAssertFalse(open(&tracker, since: 192), "still open across the lapse")
        XCTAssertEqual(tracker.end(at: 200), 40, "30 s before the lapse and 10 s after it")
    }

    /// Time away from the time an outage is dated back to, before it opens, is left out of its length too (the end look's
    /// -4): stopped at 100, away from 110 to 710, opened after the return, ended at 750: 50 s. Time away that ended before
    /// that time is not left out, and a spell still under way at the end is. Red: only time away while the outage was
    /// open was left out, so 650 s.
    func testTimeAwayBeforeTheOpeningFromTheTimeItIsDatedBackToIsLeftOut() {
        var tracker = OutageTracker()
        tracker.appLeft(at: 10)
        tracker.appReturned(at: 70)   // over before the stop: counts for nothing
        let atTheStop = tracker.awayClock(at: 100)
        tracker.appLeft(at: 110)
        tracker.appReturned(at: 710)
        XCTAssertTrue(tracker.open(since: 100, awayAtSince: atTheStop), "opens after the return, dated back to the stop")
        XCTAssertEqual(tracker.end(at: 750), 50, "10 s before the app left, 40 s after it came back")
        tracker.appLeft(at: 800)
        XCTAssertTrue(tracker.open(since: 790, awayAtSince: tracker.awayClock(at: 790)))
        XCTAssertEqual(tracker.end(at: 900), 10, "a spell under way at the end is left out")
    }

    // MARK: - The rig

    /// A Pro phone armed with no grace and no Guided Access, the Power tripwire off (an unplug trips nothing); `vision`
    /// adds the camera and Vision, under Battery mode Auto, on the front camera, its frame tap as `tap` says; `sound` adds
    /// the Sound tripwire.
    private func makeRig(charging: Bool = true, vision: Bool = false, sound: Bool = false, tap: Bool? = true,
                         threshold: TimeInterval = 0.3) -> Rig {
        var timing = EngineCharacterizationTests.fastTiming
        timing.tripwireOutageThreshold = threshold
        let settings = AppSettings()
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.responseMode = .alert
        settings.captureMode = .photo
        settings.cameraPosition = .front
        settings.cameraReadiness = .auto
        if vision {
            settings.enabledSensors.insert(.camera)
            settings.enabledSensors.insert(.vision)
        }
        if sound { settings.enabledSensors.insert(.audio) }
        settings.enabledSensors.remove(.power)
        let camera = FakeCamera()
        camera.visionTapActive = tap
        let store = EventStore()
        storesForTeardown.append(store)
        let cloud = CloudExfiltrator()
        cloud.accountIdentityForTesting = { nil }
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: timing, thermalState: { .nominal }))
        engine.chargingForTesting = charging
        return Rig(engine: engine, camera: camera, store: store)
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    /// Arms and waits until the screen is covert, and what going live owed has come.
    private func watching(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .watching }, timeout: 5), "watching", file: file, line: line)
        pump(until: { false }, timeout: 0.3)
    }

    /// The outage entries in the log, oldest first.
    private func outageKinds(_ rig: Rig) -> [String] {
        let kinds = ["motionStalled", "visionStoodDown", "visionInterrupted"]
        let ends = Event.OutageEnd.allCases.filter { $0 != .iCloud }.map { $0.rawValue + "." }
        return rig.store.events.sorted { $0.startDate < $1.startDate }.compactMap(\.stateChange)
            .filter { kind in kinds.contains(kind) || ends.contains { kind.hasPrefix($0) } }
    }

    // MARK: - Motion, through the engine's own monitor

    /// The engine's own Motion monitor, watching from the clock's now (the Simulator has no CoreMotion: the test drives
    /// the watch), the engine's outages on the same clock.
    private func watchedMotion(_ rig: Rig, clock: Clock) throws -> MotionMonitor {
        let motion = try XCTUnwrap(rig.engine.monitorForTesting(.motion) as? MotionMonitor)
        motion.uptimeForTesting = { clock.now }
        rig.engine.outageClockForTesting = { clock.now }
        motion.startWatchingForTesting(at: Date(), restingGravity: (0, 0, -1))
        return motion
    }

    private func reading(_ motion: MotionMonitor) { motion.sampleForTesting(gravity: (0, 0, -1), at: Date()) }
    private func stallCheck(_ motion: MotionMonitor) { motion.checkForStallForTesting(now: Date()) }

    /// A stall of several restarts is one outage: its first stall writes the entry, the restarts within it none, and the
    /// first real reading after it ends it, with the gap from the last real reading (-16): 2 min 5 s.
    func testAStallOfSeveralRestartsIsOneOutageItsGapFromTheLastReading() throws {
        let rig = makeRig()
        watching(rig)
        let clock = Clock()
        clock.now = 1_000
        let motion = try watchedMotion(rig, clock: clock)
        reading(motion)
        clock.now = 1_004
        stallCheck(motion)
        clock.now = 1_008
        stallCheck(motion)
        clock.now = 1_012
        stallCheck(motion)
        XCTAssertEqual(motion.stallCount, 3, "three restarts")
        XCTAssertEqual(outageKinds(rig), ["motionStalled"], "one outage")
        clock.now = 1_125
        reading(motion)
        reading(motion)
        XCTAssertEqual(outageKinds(rig), ["motionStalled", "motionRestored.125"], "from the last real reading, once")
        rig.engine.disarm()
    }

    /// A stall with no reading since the start of monitoring runs from that start.
    func testAStallWithNoReadingSinceTheStartRunsFromTheStart() throws {
        let rig = makeRig()
        watching(rig)
        let clock = Clock()
        clock.now = 2_000
        let motion = try watchedMotion(rig, clock: clock)
        clock.now = 2_004
        stallCheck(motion)
        clock.now = 2_010
        reading(motion)
        XCTAssertEqual(outageKinds(rig), ["motionStalled", "motionRestored.10"])
        rig.engine.disarm()
    }

    /// Four outages in one armed session: the first three open with an entry, the first two end with one, the third's
    /// end and the fourth write nothing.
    func testFourMotionOutagesWriteThreeOpeningsAndTwoEnds() throws {
        let rig = makeRig()
        watching(rig)
        let clock = Clock()
        clock.now = 3_000
        let motion = try watchedMotion(rig, clock: clock)
        for outage in 0..<4 {
            clock.now = 3_000 + Double(outage) * 100
            reading(motion)
            clock.now += 4
            stallCheck(motion)
            clock.now += 6
            reading(motion)
        }
        XCTAssertEqual(outageKinds(rig), ["motionStalled", "motionRestored.10", "motionStalled", "motionRestored.10",
                                          "motionStalled"])
        rig.engine.disarm()
    }

    /// The disarm ends nothing (its own record marks the end), and a late callback writes nothing; the next armed
    /// session counts from zero.
    func testTheDisarmEndsNothingALateCallbackWritesNothingAndANewArmedSessionCountsFromZero() throws {
        let rig = makeRig()
        watching(rig)
        let clock = Clock()
        clock.now = 4_000
        var motion = try watchedMotion(rig, clock: clock)
        for outage in 0..<3 {
            clock.now = 4_000 + Double(outage) * 100
            reading(motion)
            clock.now += 4
            stallCheck(motion)
            clock.now += 6
            reading(motion)
        }
        clock.now = 4_500
        reading(motion)
        clock.now = 4_504
        stallCheck(motion)
        let before = outageKinds(rig)
        XCTAssertEqual(before, ["motionStalled", "motionRestored.10", "motionStalled", "motionRestored.10",
                                "motionStalled"], "the cap reached: the fourth wrote nothing")
        rig.engine.disarm()
        motion.onReadingsBack?()
        motion.onStall?(1, 4)
        XCTAssertEqual(outageKinds(rig), before, "the disarm and a late callback write nothing")
        watching(rig)
        clock.now = 5_000
        motion = try watchedMotion(rig, clock: clock)
        reading(motion)
        clock.now = 5_004
        stallCheck(motion)
        clock.now = 5_030
        reading(motion)
        XCTAssertEqual(Array(outageKinds(rig).dropFirst(before.count)), ["motionStalled", "motionRestored.30"],
                       "a new armed session counts from zero")
        rig.engine.disarm()
    }

    /// A suspension's lapse is left out of an open Motion outage's length: 10 s before the app left, 10 s after it came
    /// back, and the 60 s away not counted (-37's clocks: the resume entry's seconds are never taken from it).
    func testASuspensionsLapseIsLeftOutOfAnOpenMotionOutage() throws {
        let rig = makeRig()
        watching(rig)
        let clock = Clock()
        clock.now = 6_000
        let motion = try watchedMotion(rig, clock: clock)
        reading(motion)
        clock.now = 6_004
        stallCheck(motion)
        clock.now = 6_010
        rig.engine.handleEnteredBackground()
        clock.now = 6_070
        rig.engine.handleScenePhase(true)
        clock.now = 6_080
        reading(motion)
        XCTAssertEqual(outageKinds(rig), ["motionStalled", "motionRestored.20"])
        rig.engine.disarm()
    }

    // MARK: - Sound

    /// The microphone down 10 s, the app away 60 s with the phone awake, still down on its return: nothing is written
    /// until 30 s after the return (-37). Before, the 30 s ran across the time away, and the first tick back wrote the
    /// outage.
    func testSoundsThirtySecondsStartAgainOnTheReturn() {
        let audio = AudioMonitor()
        var uptime: TimeInterval = 5_000
        var recording = true
        var reports: [SoundHealthTracker.Report] = []
        audio.currentLevelForTesting = { -50 }
        audio.recordingForTesting = { recording }
        audio.uptimeForTesting = { uptime }
        audio.deactivateAudioSessionForTesting = {}
        audio.onHealthReport = { reports.append($0) }
        defer { audio.stop() }
        audio.start()
        let tick = audio.queuedMeterTickForTesting(calibration: false)
        tick()
        recording = false
        tick()
        uptime += 10
        tick()
        uptime += 60   // away, the phone awake: no ticks
        audio.resumeAfterSuspension()
        tick()
        XCTAssertEqual(reports, [], "nothing at the return")
        uptime += 29
        tick()
        XCTAssertEqual(reports, [], "nothing 29 s after it")
        uptime += 1
        tick()
        XCTAssertEqual(reports, [.unavailable], "30 s after the return")
    }

    /// The engine's own Sound monitor's microphone, on the test's uptime.
    private final class Microphone {
        var uptime: TimeInterval = 5_000
        var recording = true
    }

    /// Armed with the Sound tripwire, its microphone stood in by `mic`: the meter's tick, after one with the microphone
    /// working in this armed session.
    private func armedSound(_ rig: Rig, _ mic: Microphone) throws -> () -> Void {
        let audio = try XCTUnwrap(rig.engine.monitorForTesting(.audio) as? AudioMonitor)
        audio.currentLevelForTesting = { -50 }
        audio.recordingForTesting = { mic.recording }
        audio.uptimeForTesting = { mic.uptime }
        audio.deactivateAudioSessionForTesting = {}
        watching(rig)
        let tick = audio.queuedMeterTickForTesting(calibration: false)
        tick()
        return tick
    }

    private func soundKinds(_ rig: Rig) -> [String] {
        rig.store.events.sorted { $0.startDate < $1.startDate }.compactMap(\.stateChange).filter { $0.hasPrefix("sound") }
    }

    /// Control Centre, the notification shade or a call banner over the app is no lapse (the end look's -5): the
    /// microphone down 40 s, Control Centre closing 20 s into it, writes the outage at 30 s from its start. Only a
    /// recorded background lapse starts the 30 s again (-37). Red: every return to the app started it again, so nothing
    /// was written by 40 s.
    func testControlCentreOverTheAppDoesNotStartSoundsThirtySecondsAgain() throws {
        let rig = makeRig(sound: true)
        let mic = Microphone()
        let tick = try armedSound(rig, mic)
        mic.recording = false
        tick()
        mic.uptime += 20
        tick()
        rig.engine.handleScenePhase(false)   // Control Centre over the app: inactive, never the background
        rig.engine.handleScenePhase(true)
        mic.uptime += 10
        tick()
        mic.uptime += 10
        tick()
        XCTAssertEqual(soundKinds(rig), ["soundUnavailable"], "written 30 s from the start: 40 s down")
        rig.engine.disarm()
    }

    /// Control (-37, through the engine): a recorded background lapse starts the 30 s again: the microphone down 10 s,
    /// the app in the background 60 s, nothing written until 30 s after the return.
    func testControlABackgroundLapseStartsSoundsThirtySecondsAgain() throws {
        let rig = makeRig(sound: true)
        let mic = Microphone()
        let tick = try armedSound(rig, mic)
        mic.recording = false
        tick()
        mic.uptime += 10
        tick()
        rig.engine.handleEnteredBackground()
        mic.uptime += 60   // away, no ticks
        rig.engine.handleScenePhase(true)
        tick()
        XCTAssertEqual(soundKinds(rig), [], "nothing at the return")
        mic.uptime += 29
        tick()
        XCTAssertEqual(soundKinds(rig), [], "nothing 29 s after it")
        mic.uptime += 1
        tick()
        XCTAssertEqual(soundKinds(rig), ["soundUnavailable"], "30 s after the return")
        rig.engine.disarm()
    }

    // MARK: - Vision

    private static let scene = VisionFrame(luma: [UInt8](repeating: 120, count: VisionFrame.width * VisionFrame.height))

    private func frame(_ rig: Rig, _ count: Int = 1) {
        for _ in 0..<count { rig.camera.onVisionFrame?(Self.scene, nil) }
    }

    /// The engine's Vision monitor and outages on the clock, armed.
    @discardableResult
    private func armedVision(_ rig: Rig, clock: Clock) throws -> VisionMonitor {
        let vision = try XCTUnwrap(rig.engine.monitorForTesting(.vision) as? VisionMonitor)
        vision.uptimeForTesting = { clock.now }
        rig.engine.outageClockForTesting = { clock.now }
        watching(rig)
        return vision
    }

    /// Armed on the charger, Vision evaluates frames: it runs. The first frame seeds its reference (calibration had
    /// none), the rest are judged.
    @discardableResult
    private func visionRunning(_ rig: Rig, clock: Clock) throws -> VisionMonitor {
        let vision = try armedVision(rig, clock: clock)
        for _ in 0..<5 {
            frame(rig)
            clock.now += 1
        }
        return vision
    }

    private func unplug(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        let before = rig.camera.shutDowns
        rig.engine.chargingForTesting = false
        rig.engine.handleBatteryStateChange(charging: false)
        XCTAssertTrue(pump(until: { rig.camera.shutDowns > before }, timeout: 2), "the camera stood down on battery",
                      file: file, line: line)
    }

    private func plugIn(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        let before = rig.camera.warmUps.count
        rig.engine.chargingForTesting = true
        rig.engine.handleBatteryStateChange(charging: true)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > before }, timeout: 2), "warmed on the charger",
                      file: file, line: line)
        pump(until: { false }, timeout: 0.1)   // the warm-up's answer lands
    }

    /// Unplugged under Auto with Vision running, the camera stands down: the outage opens once Vision has evaluated no
    /// frame for the threshold (a frame met while the camera stands down counts for nothing), and ends at the first
    /// frame evaluated after the replug, with the length from the stop: not at the warm-up, nor at the frames that
    /// re-anchor or settle after the long cold spell.
    func testUnpluggedUnderAutoTheOutageOpensAfterTheThresholdAndEndsAtTheFirstFrameEvaluated() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        frame(rig)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        clock.now = 1_720
        plugIn(rig)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "the warm-up ends nothing")
        frame(rig, 4)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "frames re-anchoring or settling end nothing")
        frame(rig)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown", "visionRestored.720"])
        frame(rig)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown", "visionRestored.720"], "once")
        rig.engine.disarm()
    }

    /// iOS interrupting the camera while Malinois is in front is Vision's outage too, ended by the first frame evaluated
    /// once the camera is up again, not by the interruption's end or its warm-up.
    func testAnInterruptionInFrontIsVisionsOutageUntilAFrameIsEvaluatedAgain() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 2_000
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionInterrupted"] }, timeout: 2), "\(outageKinds(rig))")
        clock.now = 2_090
        let warmed = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed again")
        pump(until: { false }, timeout: 0.1)
        XCTAssertEqual(outageKinds(rig), ["visionInterrupted"], "the end of the interruption and its warm-up end nothing")
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), ["visionInterrupted", "visionRestored.90"])
        rig.engine.disarm()
    }

    /// An interruption over a stand-down is one outage, named for its first stop, with one end.
    func testAnInterruptionOverAStandDownIsOneOutage() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        clock.now = 1_010
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertTrue(pump(until: { !self.outageKinds(rig).isEmpty }, timeout: 2))
        pump(until: { false }, timeout: 0.6)   // past a second threshold
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "one outage")
        rig.camera.onSessionEvent?(.interruptionEnded)
        clock.now = 1_100
        plugIn(rig)
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown", "visionRestored.100"])
        rig.engine.disarm()
    }

    /// A trip's clip holding the camera, its end held at `gate` (the test camera answers `endClip` only once it opens).
    private func holdATripsClip(_ rig: Rig, gate: Item265Gate, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.settings.captureMode = .clip3
        rig.camera.endClipProbeForTesting = { await gate.wait() }
        let before = rig.camera.clips.count
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(pump(until: { rig.camera.clips.count > before }, timeout: 3), "the trip's clip has the camera",
                      file: file, line: line)
    }

    /// The held clip's end answers; the response ends, and its one decision about the camera has been made.
    private func releaseTheClip(_ rig: Rig, gate: Item265Gate, file: StaticString = #filePath, line: UInt = #line) {
        gate.open()
        XCTAssertTrue(pump(until: { !rig.engine.isHandlingTrigger && !rig.engine.capturePipeline.isBusy }, timeout: 8),
                      "the clip let the camera go", file: file, line: line)
        pump(until: { false }, timeout: 0.1)
    }

    /// A long clip on battery ends nothing, and its release's stand-down is the stop (section 9). Vision ran on the
    /// charger; the phone goes on battery while a trip's clip has the camera, and the engine stands nothing down then;
    /// frames Vision evaluates during the clip, past the capture's own pause, come from a camera the policy no longer
    /// keeps warm, and count for nothing; the clip's release stands the camera down, and that is the stop: the outage
    /// opens a threshold after the release, and its length runs from the release.
    func testALongClipOnBatteryEndsNothingAndItsReleasesStandDownIsTheStop() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        let gate = Item265Gate()
        clock.now = 100
        holdATripsClip(rig, gate: gate)
        let held = rig.camera.shutDowns
        clock.now = 1_000
        rig.engine.chargingForTesting = false
        rig.engine.handleBatteryStateChange(charging: false)
        frame(rig, 6)   // one ends the capture's pause, three settle, two are evaluated
        pump(until: { false }, timeout: 0.6)   // past the threshold
        XCTAssertEqual(rig.camera.shutDowns, held, "nothing stands the camera down while the clip has it")
        XCTAssertEqual(outageKinds(rig), [], "the clip's frames end nothing, and nothing has stopped yet")
        clock.now = 1_500
        releaseTheClip(rig, gate: gate)
        XCTAssertEqual(rig.camera.shutDowns, held + 1, "the clip's release stands the camera down")
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        clock.now = 2_100
        plugIn(rig)
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown", "visionRestored.600"], "its length from the release")
        rig.engine.disarm()
    }

    /// An outage already open when a clip starts on battery: the clip's frames, evaluated once its pause is over, end
    /// nothing; its release's stand-down is the same outage; the first frame evaluated after the replug ends it, its
    /// length from the first stop.
    func testAClipDuringAnOpenOutageEndsNothingAndItsReleaseIsTheSameOutage() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        let gate = Item265Gate()
        clock.now = 1_100
        holdATripsClip(rig, gate: gate)
        clock.now = 1_200
        frame(rig, 6)   // one ends the capture's pause, three settle, two are evaluated
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "the clip's frames end nothing")
        clock.now = 1_400
        releaseTheClip(rig, gate: gate)
        pump(until: { false }, timeout: 0.6)   // past a second threshold
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "the release's stand-down is the same outage")
        clock.now = 2_000
        plugIn(rig)
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown", "visionRestored.1000"], "one outage, from the first stop")
        rig.engine.disarm()
    }

    /// A warm-up whose frame tap did not come up ends nothing: the outage stays open.
    func testAWarmUpWhoseTapDidNotComeUpEndsNothing() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        rig.camera.visionTapActive = false
        clock.now = 1_500
        plugIn(rig)
        frame(rig, 5)   // a tap that did not come up delivers none; any that came would count for nothing
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"])
        rig.engine.disarm()
    }

    /// Frames lens-paused, suppressed or settling end no outage (-36); the first frame judged after them does.
    func testFramesLensPausedSuppressedOrSettlingEndNoOutage() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        let vision = try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        clock.now = 1_300
        plugIn(rig)
        vision.pauseForLensChange()
        frame(rig, 6)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "lens-paused frames end nothing")
        vision.endLensPause()
        rig.engine.suppressVision(for: 60)
        frame(rig, 6)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "suppressed frames end nothing")
        clock.now = 1_400
        frame(rig, 4)   // the suppression's end re-anchors, then three settle
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "settling frames end nothing")
        frame(rig)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown", "visionRestored.400"])
        rig.engine.disarm()
    }

    /// A 30 s not yet run when the app leaves starts again on its return: nothing while away, nor at the return, and the
    /// outage opens a threshold after it (-37's rule, for Vision).
    func testVisionsPendingThresholdStartsAgainOnTheReturn() throws {
        let rig = makeRig(vision: true, threshold: 0.6)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        rig.engine.handleEnteredBackground()
        pump(until: { false }, timeout: 0.9)
        XCTAssertEqual(outageKinds(rig), [], "nothing while the app is away")
        rig.engine.handleScenePhase(true)
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(outageKinds(rig), [], "nothing before a threshold from the return")
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        rig.engine.disarm()
    }

    /// Time away before the outage opens is left out of its length too, from the stop (the end look's -4): the camera
    /// stands down on battery, the app leaves 10 s later and comes back after 10 minutes, the outage opens a threshold
    /// after the return, and a frame 40 s after the return ends it: 50 s. Red: 10 min 50 s, the time away before the
    /// opening counted.
    func testTimeAwayBeforeVisionsOutageOpensIsLeftOutOfItsLength() throws {
        let rig = makeRig(vision: true, threshold: 0.6)   // no opening before the app leaves
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        clock.now = 1_010
        rig.engine.handleEnteredBackground()
        clock.now = 1_610
        rig.engine.handleScenePhase(true)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        clock.now = 1_650
        plugIn(rig)
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown", "visionRestored.50"], "10 s before the app left, 40 s after")
        rig.engine.disarm()
    }

    /// The disarm ends nothing; the next armed session's frames end nothing of the last, and a stop it cuts short writes
    /// nothing, then or later (-15: the threshold's timer carries the armed session it began in).
    func testTheDisarmEndsNothingAndAStopItCutsShortWritesNothingLater() throws {
        let rig = makeRig(vision: true, threshold: 0.6)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        rig.engine.disarm()
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "the disarm ends nothing: its own record marks the end")
        rig.engine.chargingForTesting = true
        watching(rig)
        clock.now = 2_000
        for _ in 0..<5 {
            frame(rig)
            clock.now += 1
        }
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "the next armed session's frames end nothing of the last")
        unplug(rig)
        rig.engine.disarm()
        rig.engine.chargingForTesting = true
        watching(rig)
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "a stop the disarm cut short writes nothing, then or later")
        rig.engine.disarm()
    }

    /// Control: a stop shorter than the threshold writes nothing.
    func testControlAStopShorterThanTheThresholdWritesNothing() throws {
        let rig = makeRig(vision: true, threshold: 1.5)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        clock.now = 1_010
        plugIn(rig)
        frame(rig, 5)
        pump(until: { false }, timeout: 1.8)
        XCTAssertEqual(outageKinds(rig), [])
        rig.engine.disarm()
    }

    /// Control: armed on battery (Vision never ran), then plugged in: nothing is written.
    func testControlArmedOnBatteryThenPluggedInWritesNothing() throws {
        let rig = makeRig(charging: false, vision: true)
        let clock = Clock()
        try armedVision(rig, clock: clock)
        clock.now = 1_000
        plugIn(rig)
        frame(rig, 5)
        pump(until: { false }, timeout: 0.6)
        XCTAssertEqual(outageKinds(rig), [])
        rig.engine.disarm()
    }

    /// Control: a tap that came up and gave Vision no frame writes nothing at a stand-down (RULED 36 a): Vision never ran.
    func testControlATapThatCameUpAndGaveNoFrameWritesNothing() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try armedVision(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(rig), [])
        rig.engine.disarm()
    }

    /// Control: frames of calibration's learning alone do not make Vision run: a stand-down after them writes nothing.
    func testControlFramesOfCalibrationAloneMakeNoOutage() throws {
        let rig = makeRig(vision: true)
        let vision = try XCTUnwrap(rig.engine.monitorForTesting(.vision) as? VisionMonitor)
        let clock = Clock()
        vision.uptimeForTesting = { clock.now }
        rig.engine.outageClockForTesting = { clock.now }
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .calibrating }, timeout: 5), "calibrating")
        frame(rig, 3)
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .watching }, timeout: 5), "watching")
        pump(until: { false }, timeout: 0.3)
        clock.now = 1_000
        unplug(rig)
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(rig), [])
        rig.engine.disarm()
    }
}
