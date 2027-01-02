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
//  outage opens) and -5 (Control Centre over the app is no lapse) came with their fixes, red before them. 1.17's third cause
//  of Vision's outage (BACKLOG 290; the owner, 2026-12-21: "Add the entry"), a camera that did not start, likewise.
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
        /// The entries its log opened with: the phones of one test share the test's folder, so a second one finds the first's.
        let before: Set<UUID>
    }

    /// The uptime clock the test drives, for the monitors and the engine's outages alike.
    @MainActor private final class Clock {
        var now: TimeInterval = 0 { didSet { moved?() } }
        /// Told each time it has moved.
        var moved: (() -> Void)?
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Outage")
    }

    override func tearDown() {
        TestIsolation.tearDown(draining: storesForTeardown)
        storesForTeardown.removeAll()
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
                         threshold: TimeInterval = 0.3, cameraWait: TimeInterval = 60, captureTime: TimeInterval? = nil,
                         calibration: TimeInterval? = nil) -> Rig {
        var timing = EngineCharacterizationTests.fastTiming
        if let calibration { timing.calibrationDuration = calibration }
        if let captureTime { (timing.warmUpDeadline, timing.captureFinalizationDeadline) = (captureTime, captureTime) }
        timing.tripwireOutageThreshold = threshold
        timing.cameraErrorDebounce = cameraWait
        let settings = AppSettings(alarm: true)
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
                                                          camera: camera,
                                                          timing: timing, thermalState: { .nominal }))
        engine.chargingForTesting = charging
        return Rig(engine: engine, camera: camera, store: store, before: Set(store.events.map(\.id)))
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    /// Arms and waits until the screen is covert, and what going live owed has come. `asItWatches` runs before that: the camera's first picture, most often.
    private func watching(_ rig: Rig, asItWatches: () -> Void = {}, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .watching }, timeout: 5), "watching", file: file, line: line)
        asItWatches()
        pump(until: { false }, timeout: 0.3)
    }

    /// The outage entries `rig` wrote, oldest first.
    private func outageKinds(_ rig: Rig) -> [String] {
        let kinds = ["motionStalled", "motionNotBack", "visionStoodDown", "visionInterrupted", "visionNotStarted", "visionCaptureStuck", "visionNoPictures",
                     "visionUnavailableRepeatedly"]
        let ends = Event.OutageEnd.allCases.filter { $0 != .iCloud }.map { $0.rawValue + "." }
        return rig.store.events.filter { !rig.before.contains($0.id) }.sorted { $0.startDate < $1.startDate }
            .compactMap(\.stateChange)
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

    /// Motion whose readings don't come back: the first entry says "stalled and was restarted", so once the outage is 30 s old, the
    /// app's time away left out, a second says that the restarts didn't bring them back; once an outage, and before its end
    /// (full-181; BACKLOG 290, the second round). Red: every later stall went to the system log alone, and the owner's log read as if
    /// Motion were working.
    func testMotionThatDoesNotComeBackIsSaidOnceInEachOutage() throws {
        let rig = makeRig()
        watching(rig)
        let clock = Clock()
        clock.now = 7_000
        let motion = try watchedMotion(rig, clock: clock)
        func stallChecks(to end: TimeInterval) { while clock.now + 4 <= end { clock.now += 4; stallCheck(motion) } }
        reading(motion)
        stallChecks(to: 7_028)
        XCTAssertEqual(outageKinds(rig), ["motionStalled"], "a control: 28 s without readings")
        stallChecks(to: 7_040)
        XCTAssertEqual(outageKinds(rig), ["motionStalled", "motionNotBack"], "30 s, and once")
        clock.now = 7_125
        reading(motion)
        let first = ["motionStalled", "motionNotBack", "motionRestored.125"]
        XCTAssertEqual(outageKinds(rig), first)
        clock.now = 8_000
        reading(motion)
        stallChecks(to: 8_012)
        rig.engine.handleEnteredBackground()
        clock.now = 8_072
        rig.engine.handleScenePhase(true)
        stallChecks(to: 8_084)
        XCTAssertEqual(outageKinds(rig), first + ["motionStalled"], "a control: 24 s of it on screen")
        stallChecks(to: 8_096)
        XCTAssertEqual(outageKinds(rig), first + ["motionStalled", "motionNotBack"], "each outage says it")
        rig.engine.disarm()
    }

    /// Past the three outages that the log writes, Motion's last word is not "restarted" either: a fourth stall whose readings don't come
    /// back is said once in the armed session, when it is 30 s old (the look at BACKLOG 290's second round, finding 4). A short one
    /// writes nothing, as before. Red: Motion was dead for the rest of the night and the log ended in "stalled and was restarted".
    func testPastTheThirdOutageMotionThatDoesNotComeBackIsSaidOnce() throws {
        let rig = makeRig()
        watching(rig)
        let clock = Clock()
        clock.now = 9_000
        let motion = try watchedMotion(rig, clock: clock)
        func stall(for seconds: TimeInterval) {
            reading(motion)
            let end = clock.now + seconds
            while clock.now + 4 <= end { clock.now += 4; stallCheck(motion) }
        }
        for _ in 0..<4 { stall(for: 8) }
        let three = ["motionStalled", "motionRestored.8", "motionStalled", "motionRestored.8", "motionStalled"]
        XCTAssertEqual(outageKinds(rig), three, "a control: the fourth, a short one, writes nothing")
        stall(for: 28)
        XCTAssertEqual(outageKinds(rig), three, "a control: 28 s of the fifth")
        stall(for: 40)
        XCTAssertEqual(outageKinds(rig), three + ["motionNotBack"], "30 s of the sixth: said")
        stall(for: 40)
        XCTAssertEqual(outageKinds(rig), three + ["motionNotBack"], "and once in the armed session")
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

    private func frame(_ rig: Rig, _ count: Int = 1, takenAt: TimeInterval? = nil) {
        for _ in 0..<count { rig.camera.onVisionFrame?(VisionFrame(luma: Self.scene.luma, takenAt: takenAt), nil) }
    }

    /// The engine's Vision monitor and outages on the clock, armed. The camera gives its first picture, which Vision takes as its reference and doesn't judge, unless
    /// `aPicture` says otherwise: since 1.18 a camera that runs and gives none is an outage (Item290VisionPicturesTests). And where a test moves the clock the camera has
    /// gone on giving pictures meanwhile, unless something has stopped it: a night without any is that outage too.
    @discardableResult
    private func armedVision(_ rig: Rig, clock: Clock, aPicture: Bool = true) throws -> VisionMonitor {
        let vision = try XCTUnwrap(rig.engine.monitorForTesting(.vision) as? VisionMonitor)
        var sinceTheCard: TimeInterval = 0
        vision.uptimeForTesting = { clock.now + sinceTheCard }
        rig.engine.outageClockForTesting = { clock.now }
        clock.moved = { [weak engine = rig.engine] in
            guard let engine, engine.outages.visionStop == nil, !engine.outages.appAway, var time = engine.outages.vision.wait?.since else { return }
            while time < clock.now {
                time = min(time + 4, clock.now)
                engine.handleVisionPicture(takenAt: time)
            }
        }
        watching(rig) {
            sinceTheCard = VisionMonitor.waitAfterALight   // Vision waits as the Calibrated card's light goes off (the large review of 1.18, G1-2)
            if aPicture { frame(rig) }
        }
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

    /// A picture the camera handed over just before it stopped, evaluated just after, says nothing of the camera now: it ends neither a
    /// stop under way nor an open outage (full-191; BACKLOG 290, the second round). Red: it counted as "working again", so a Vision
    /// that stayed blind had no entry.
    func testAPictureFromBeforeTheStopEndsNoOutage() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 6   // a second after the last frame: a longer gap would only re-anchor
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        frame(rig, takenAt: 5.98)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionInterrupted"] }, timeout: 2), "\(outageKinds(rig))")
        frame(rig, takenAt: 5.99)
        XCTAssertEqual(outageKinds(rig), ["visionInterrupted"], "nor an open one")
        clock.now = 96
        let warmed = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed again")
        pump(until: { false }, timeout: 0.1)
        frame(rig, 5, takenAt: 96)
        XCTAssertEqual(outageKinds(rig), ["visionInterrupted", "visionRestored.90"])
        rig.engine.disarm()
    }

    /// An event made while Vision is out carries no readings of it: those the monitor holds are from before, minutes or hours old, and
    /// read as if Vision had been watching (full-76's Vision half; the look at BACKLOG 290's second round, finding 1). Red: it carried
    /// them.
    func testAnEventWhileVisionIsOutCarriesNoReadingsOfIt() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        func touched(_ what: String) throws -> Event {
            let before = Set(rig.store.events.map(\.id))
            func made() -> Event? { rig.store.events.first { !before.contains($0.id) && $0.triggeredSensors == [.touch] } }
            rig.engine.handleTrip(.touch)
            XCTAssertTrue(pump(until: { made() != nil && !rig.engine.isHandlingTrigger && !rig.engine.capturePipeline.isBusy }, timeout: 8),
                          what)
            pump(until: { false }, timeout: 0.4)   // past the window in which trips join one event
            return try XCTUnwrap(made(), what)
        }
        XCTAssertEqual(try touched("watching").visionTrace?.isEmpty, false, "a control: its last readings")
        clock.now = 100
        frame(rig, 5)
        unplug(rig)
        XCTAssertEqual(try touched("on battery").visionTrace, [])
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
        watching(rig) { frame(rig) }
        clock.now = 2_000
        for _ in 0..<5 {
            frame(rig)
            clock.now += 1
        }
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "the next armed session's frames end nothing of the last")
        unplug(rig)
        rig.engine.disarm()
        rig.engine.chargingForTesting = true
        watching(rig) { frame(rig) }
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"], "a stop the disarm cut short writes nothing, then or later")
        rig.engine.disarm()
    }

    // MARK: - Vision: a camera that did not start (1.17, BACKLOG 290)

    /// How a start of the camera fails, and how it is put right.
    private static let failedStarts: [(name: String, fail: (FakeCamera) -> Void)] = [
        ("throws", { $0.warmUpError = NSError(domain: "Item290", code: 1) }),
        ("past its deadline", { $0.warmUpError = CameraController.CameraError.timedOut }),
        ("left stopped", { $0.notRunningAfterStart = [.front] }),
    ]

    private func putRight(_ rig: Rig) {
        rig.camera.warmUpError = nil
        rig.camera.notRunningAfterStart = []
        rig.camera.interruptedAfterStart = []
    }

    /// The camera does not come back after a trip's clip, however its start fails: Vision's outage opens a threshold after
    /// the release, and ends at the first frame evaluated once the camera is up again, with the length from the release.
    /// Red: no entry; Vision was blind and the log said nothing.
    func testACameraThatDoesNotComeBackAfterATripIsVisionsOutage() throws {
        for start in Self.failedStarts {
            let rig = makeRig(vision: true, threshold: 1)   // the request comes only as the trip's answer ends, on a busy Mac well after the release
            let clock = Clock()
            try visionRunning(rig, clock: clock)
            let gate = Item265Gate()
            clock.now = 100
            holdATripsClip(rig, gate: gate)
            start.fail(rig.camera)
            clock.now = 1_000
            releaseTheClip(rig, gate: gate)
            XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionNotStarted"] }, timeout: 4),
                          "\(start.name): \(outageKinds(rig))")
            putRight(rig)
            unplug(rig)
            clock.now = 1_300
            plugIn(rig)
            XCTAssertEqual(outageKinds(rig), ["visionNotStarted"], "\(start.name): the warm-up ends nothing")
            frame(rig, 5)
            XCTAssertEqual(outageKinds(rig), ["visionNotStarted", "visionRestored.300"], start.name)
            rig.engine.disarm()
        }
    }

    /// The cable slips out after the owner has read the countdown, before the sensors start: Vision was to watch and never does, so
    /// its outage opens a threshold after going live, with the cause, and ends at the first frame once the phone has power again,
    /// timed from going live (full-9; BACKLOG 290, the second round). Red: no entry, since a stand-down counted only once Vision had
    /// run in the armed session.
    func testACableThatSlipsOutInTheCountdownIsVisionsOutage() throws {
        let rig = makeRig(vision: true, calibration: 1)   // time to pull it on a busy Mac
        let clock = Clock()
        let vision = try XCTUnwrap(rig.engine.monitorForTesting(.vision) as? VisionMonitor)
        vision.uptimeForTesting = { clock.now }
        rig.engine.outageClockForTesting = { clock.now }
        clock.now = 500
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .calibrating }, timeout: 5), "a control: before the sensors start")
        unplug(rig)
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .watching }, timeout: 5), "watching")
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        clock.now = 560
        plugIn(rig)
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown", "visionRestored.60"])
        rig.engine.disarm()
    }

    /// The other way round: on battery as the countdown starts, on the charger before the sensors do, and the charger slips out before the first picture. The arm's entry
    /// says nothing of Vision, since it was to watch, and it never does. Red: no entry, since only the countdown's start was asked.
    func testAChargerThatCameInTheCountdownAndSlipsOutIsVisionsOutage() throws {
        let rig = makeRig(charging: false, vision: true, calibration: 1)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .calibrating }, timeout: 5), "a control: before the sensors start")
        plugIn(rig)
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .watching }, timeout: 5), "watching")
        XCTAssertNil(rig.store.events.first { $0.stateChange == "armed" }?.visionHadNoCamera, "the arm says that Vision watches - a control")
        unplug(rig)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        plugIn(rig)
        pump(until: { false }, timeout: VisionMonitor.waitAfterALight)   // Vision's wait as the card's light goes off
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig).count, 2, "and its end: \(outageKinds(rig))")
        rig.engine.disarm()
    }

    /// The charger slips out just as the arm's entry is written. That entry says nothing of Vision, so Vision was to watch: the outage is told. Red: the charger was asked
    /// once more after the entry, and that answer counted.
    func testAChargerThatSlipsOutAsTheArmIsWrittenIsVisionsOutage() throws {
        let rig = makeRig(charging: false, vision: true, calibration: 1)
        rig.store.journalSyncObserverForTesting = { [weak engine = rig.engine] in
            MainActor.assumeIsolated { if engine?.liveArmedSession != nil { engine?.chargingForTesting = false } }
        }
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .calibrating }, timeout: 5), "a control: before the sensors start")
        rig.engine.chargingForTesting = true
        rig.engine.handleBatteryStateChange(charging: true)
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .watching }, timeout: 5), "watching")
        XCTAssertEqual(rig.engine.chargingForTesting, false, "it slipped out - a control")
        XCTAssertNil(rig.store.events.first { $0.stateChange == "armed" }?.visionHadNoCamera, "the arm says that Vision watches - a control")
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 2), "\(outageKinds(rig))")
        rig.engine.disarm()
    }

    /// Controls: a phone that starts its countdown on battery, or in Battery saver, was never to watch, and its arming list said so;
    /// one plugged in again within the threshold missed nothing worth an entry.
    func testControlAPhoneMeantToBeOnBatteryWritesNothingAtGoLive() throws {
        let meant: [(String, Bool, CameraReadiness)] = [("on battery", false, .auto), ("Battery saver", true, .batterySaver)]
        for (what, charging, readiness) in meant {
            let rig = makeRig(charging: charging, vision: true)
            rig.engine.settings.cameraReadiness = readiness
            watching(rig)
            pump(until: { false }, timeout: 0.6)
            XCTAssertEqual(outageKinds(rig), [], what)
            rig.engine.disarm()
        }
        let back = makeRig(vision: true, threshold: 1.5, calibration: 1)
        back.engine.beginArming()
        back.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { back.engine.state == .calibrating }, timeout: 5), "a control: before the sensors start")
        unplug(back)
        XCTAssertTrue(pump(until: { back.engine.sessionPhase == .watching }, timeout: 5), "watching")
        plugIn(back)
        frame(back, 5)
        pump(until: { false }, timeout: 1.8)
        XCTAssertEqual(outageKinds(back), [], "power again within the threshold")
        back.engine.disarm()
    }

    /// iOS takes the camera once its start at go-live has answered, before Vision has judged a picture, and keeps it: Vision was to watch
    /// and never does, so its outage opens a threshold later, named as iOS's interruption, and ends at the first picture judged once iOS
    /// gives the camera back (1.17's review by Mythos, finding 5; BACKLOG 290). Red: no entry, since an interruption counted only once
    /// Vision had run in the armed session.
    func testAnInterruptionBeforeVisionsFirstPictureIsItsOutage() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try armedVision(rig, clock: clock)
        XCTAssertFalse(rig.engine.outages.visionRan, "a control: no picture judged yet")
        XCTAssertNil(rig.engine.outages.visionStop, "a control: the camera's start has answered")
        clock.now = 2_000
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionInterrupted"] }, timeout: 2), "\(outageKinds(rig))")
        clock.now = 2_090
        let warmed = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed again")
        pump(until: { false }, timeout: 0.1)
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), ["visionInterrupted", "visionRestored.90"])
        rig.engine.disarm()
    }

    /// Controls: before Vision's first picture too, an interruption that ends within the threshold is none, nor one that comes with
    /// Malinois being away, which has an entry of its own, nor one on a phone that began its countdown on battery, where Vision was
    /// never to watch.
    func testControlAnInterruptionBeforeVisionsFirstPictureThatIsNoOutage() throws {
        let short = makeRig(vision: true, threshold: 1.5)
        try armedVision(short, clock: Clock())
        let warmed = short.camera.warmUps.count
        short.camera.onSessionEvent?(.interrupted(.anotherApp))
        short.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { short.camera.warmUps.count > warmed }, timeout: 1), "warmed again")
        frame(short, 5)
        XCTAssertTrue(short.engine.outages.visionRan, "a control: pictures judged")
        pump(until: { false }, timeout: 1.8)
        XCTAssertEqual(outageKinds(short), [], "ended within the threshold")
        short.engine.disarm()

        let away = makeRig(vision: true)
        try armedVision(away, clock: Clock())
        away.engine.handleEnteredBackground()
        away.camera.onSessionEvent?(.interrupted(.anotherApp))
        pump(until: { false }, timeout: 0.6)
        XCTAssertEqual(outageKinds(away), [], "with Malinois away")
        away.engine.disarm()

        let battery = makeRig(charging: false, vision: true)
        try armedVision(battery, clock: Clock())
        battery.camera.onSessionEvent?(.interrupted(.anotherApp))
        pump(until: { false }, timeout: 0.6)
        XCTAssertEqual(outageKinds(battery), [], "on battery from the countdown on")
        battery.engine.disarm()
    }

    /// The camera's session fails, comes back, and fails again within the minute between two failures: Vision's outage opens a
    /// threshold after the second failure, though the camera is started again only when the minute is over, and ends at the
    /// first frame evaluated then, with the length from the second failure. Red: no entry; the second failure was passed over,
    /// Vision was blind until the next photo, and the log said nothing (the test audit of 2026-12-22).
    func testACameraThatFailsTwiceWithinTheMinuteIsVisionsOutage() throws {
        let rig = makeRig(vision: true, cameraWait: 1.5)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 100
        let asked = rig.camera.engineWarmUpCalls
        rig.camera.onSessionEvent?(.runtimeError("a test's error"))
        XCTAssertTrue(pump(until: { rig.camera.engineWarmUpCalls == asked + 1 }, timeout: 0.5), "a control: started at once")
        pump(until: { false }, timeout: 0.1)
        frame(rig, 5)
        clock.now = 110
        rig.camera.onSessionEvent?(.runtimeError("a test's error"))
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionNotStarted"] }, timeout: 1), "\(outageKinds(rig))")
        XCTAssertEqual(rig.camera.engineWarmUpCalls, asked + 1, "a control: within the minute it is left alone")
        XCTAssertTrue(pump(until: { rig.camera.engineWarmUpCalls == asked + 2 }, timeout: 3), "started when the minute is over")
        pump(until: { false }, timeout: 0.1)
        clock.now = 170
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), ["visionNotStarted", "visionRestored.60"])
        rig.engine.disarm()
    }

    /// A camera that never starts in the armed session, at go-live or when the charger is plugged in later: the outage is
    /// written though Vision never ran. Red: no entry, as no stop counted before Vision had run.
    func testACameraThatNeverStartsInTheArmedSessionIsVisionsOutage() throws {
        let atGoLive = makeRig(vision: true)
        atGoLive.camera.warmUpError = NSError(domain: "Item290", code: 1)
        try armedVision(atGoLive, clock: Clock())
        XCTAssertTrue(pump(until: { self.outageKinds(atGoLive) == ["visionNotStarted"] }, timeout: 2),
                      "at go-live: \(outageKinds(atGoLive))")
        atGoLive.engine.disarm()

        let later = makeRig(charging: false, vision: true)
        later.camera.warmUpError = NSError(domain: "Item290", code: 1)
        try armedVision(later, clock: Clock())
        pump(until: { false }, timeout: 0.6)
        XCTAssertEqual(outageKinds(later), [], "on battery nothing is asked of the camera")
        later.engine.chargingForTesting = true
        later.engine.handleBatteryStateChange(charging: true)
        XCTAssertTrue(pump(until: { self.outageKinds(later) == ["visionNotStarted"] }, timeout: 2),
                      "plugged in later: \(outageKinds(later))")
        later.engine.disarm()
    }

    /// Both cameras fail and the front alone fails after them: one outage. With the front alone running, none. Red: none
    /// for either.
    func testAFailedBothIsVisionsOutageOnlyWhenTheFrontFailsToo() throws {
        let cases: [(stopped: Set<CameraChoice>, kinds: [String])] = [([.both, .front], ["visionNotStarted"]), ([.both], [])]
        for (stopped, kinds) in cases {
            let rig = makeRig(vision: true)
            rig.engine.settings.cameraPosition = .both
            rig.camera.supportsMultiCam = true
            rig.camera.notRunningAfterStart = stopped
            try armedVision(rig, clock: Clock())
            pump(until: { false }, timeout: 0.8)
            XCTAssertEqual(outageKinds(rig), kinds, "left stopped: \(stopped)")
            rig.engine.disarm()
        }
    }

    /// A start that ends late: under the threshold nothing is written; past it the entry stands, and the late start's first
    /// frame ends it. Red: no entry for the second.
    func testALateStartWritesNothingUnderTheThresholdAndEndsTheOutagePastIt() throws {
        let cases: [(threshold: TimeInterval, kinds: [String])] = [(1.5, []), (0.3, ["visionNotStarted", "visionRestored.40"])]
        for (threshold, kinds) in cases {
            let rig = makeRig(charging: false, vision: true, threshold: threshold)
            let clock = Clock()
            try armedVision(rig, clock: clock)
            clock.now = 1_000
            rig.camera.holdNextWarmUp = true
            rig.engine.chargingForTesting = true
            rig.engine.handleBatteryStateChange(charging: true)
            XCTAssertTrue(pump(until: { rig.camera.heldWarmUps == 1 }, timeout: 2), "the start waits")
            pump(until: { false }, timeout: 0.6)
            rig.camera.holdNextWarmUp = false
            rig.camera.releaseHeldWarmUp()
            pump(until: { false }, timeout: 0.2)   // the late start's answer
            clock.now = kinds.isEmpty ? 1_010 : 1_040
            frame(rig, 5)
            pump(until: { false }, timeout: 1.2)   // past the longer threshold
            XCTAssertEqual(outageKinds(rig), kinds, "a threshold of \(threshold) s")
            rig.engine.disarm()
        }
    }

    /// iOS has the camera: a start it interrupts, and an interruption while a failed start's threshold runs, are named as an
    /// interruption, once, though Vision never ran in the armed session. Red: no entry.
    func testAnInterruptedStartIsNamedAsIOSsInterruption() throws {
        let answered = makeRig(vision: true)
        answered.camera.interruptedAfterStart = [.front]
        try armedVision(answered, clock: Clock(), aPicture: false)
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(answered), ["visionInterrupted"], "the start's own answer")
        answered.engine.disarm()

        let told = makeRig(vision: true, threshold: 1)
        told.camera.warmUpError = NSError(domain: "Item290", code: 1)
        try armedVision(told, clock: Clock())
        told.camera.onSessionEvent?(.interrupted(.anotherApp))
        pump(until: { false }, timeout: 1.5)
        XCTAssertEqual(outageKinds(told), ["visionInterrupted"], "iOS's notice within the threshold")
        told.engine.disarm()

        // Plugged in only after go-live, so Vision was not to watch as the countdown began: the request for the camera alone says it.
        let later = makeRig(charging: false, vision: true)
        try armedVision(later, clock: Clock())
        later.camera.interruptedAfterStart = [.front]
        plugIn(later)
        pump(until: { false }, timeout: 0.8)
        XCTAssertFalse(later.engine.visionToWatchAtTheCountdown, "a control: on battery as the countdown began")
        XCTAssertEqual(outageKinds(later), ["visionInterrupted"], "plugged in later")
        later.engine.disarm()
    }

    /// A failed Both whose front camera iOS then interrupts: the interruption is named, not a camera that did not start.
    func testAFailedBothWhoseFrontIOSInterruptsIsNamedAsTheInterruption() throws {
        let rig = makeRig(vision: true)
        rig.engine.settings.cameraPosition = .both
        rig.camera.supportsMultiCam = true
        rig.camera.notRunningAfterStart = [.both]
        rig.camera.interruptedAfterStart = [.front]
        try armedVision(rig, clock: Clock(), aPicture: false)
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(rig), ["visionInterrupted"])
        rig.engine.disarm()
    }

    /// The app leaves while a failed start's threshold runs: nothing is written while it is away, an interruption that
    /// comes with being away is not named, and the entry comes a threshold after the return.
    func testAFailedStartsThresholdStartsAgainOnTheReturnAndKeepsItsCause() throws {
        let rig = makeRig(vision: true, threshold: 1)
        rig.camera.warmUpError = NSError(domain: "Item290", code: 1)
        try armedVision(rig, clock: Clock())
        rig.engine.handleEnteredBackground()
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        pump(until: { false }, timeout: 1.4)
        XCTAssertEqual(outageKinds(rig), [], "nothing while the app is away")
        rig.engine.handleScenePhase(true)
        XCTAssertTrue(pump(until: { !self.outageKinds(rig).isEmpty }, timeout: 3), "after the return")
        XCTAssertEqual(outageKinds(rig), ["visionNotStarted"])
        rig.engine.disarm()
    }

    /// Three outages of any cause are written, the third's end not, and a fourth writes nothing: the camera stood down on
    /// battery, a start that failed after a clip, iOS's interruption, and a second failed start. Red: the failed start
    /// missing.
    func testTheThreeOutagesAreCountedOverEveryCause() throws {
        let rig = makeRig(vision: true, threshold: 1)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 1_000
        unplug(rig)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionStoodDown"] }, timeout: 4), "\(outageKinds(rig))")
        clock.now = 1_100
        plugIn(rig)
        frame(rig, 5)
        func failAfterAClip(at time: TimeInterval) {
            let gate = Item265Gate()
            holdATripsClip(rig, gate: gate)
            rig.camera.warmUpError = NSError(domain: "Item290", code: 1)
            clock.now = time
            releaseTheClip(rig, gate: gate)
            pump(until: { false }, timeout: 1.4)
            putRight(rig)
        }
        failAfterAClip(at: 2_000)
        unplug(rig)
        clock.now = 2_200
        plugIn(rig)
        frame(rig, 5)
        let two = ["visionStoodDown", "visionRestored.100", "visionNotStarted", "visionRestored.200"]
        XCTAssertEqual(outageKinds(rig), two)
        clock.now = 3_000
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        pump(until: { false }, timeout: 1.4)
        rig.camera.onSessionEvent?(.interruptionEnded)
        pump(until: { false }, timeout: 0.2)
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), two + ["visionInterrupted"], "the third's end is not written")
        failAfterAClip(at: 4_000)
        XCTAssertEqual(outageKinds(rig), two + ["visionInterrupted"], "a fourth writes nothing")
        rig.engine.disarm()
    }

    // MARK: - A photo or clip that never finishes (BACKLOG 290, the second round; full-193)

    /// A trip's photo whose time ran out and that still has the camera.
    private func holdATripsPhotoPastItsTime(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.holdStills = true
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(pump(until: { rig.engine.capturePipeline.holdsExpiredCapture && !rig.engine.isHandlingTrigger }, timeout: 6),
                      "its time ran out, and the response is over", file: file, line: line)
    }

    /// The photo's work ends at last, and what follows it has come.
    private func letTheCameraGo(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy }, timeout: 3), "the camera let go", file: file, line: line)
        pump(until: { false }, timeout: 0.1)
    }

    /// A photo or clip that never finishes keeps the camera, and Vision sees nothing meanwhile: an outage of its own cause a threshold
    /// after its time ran out, which ends at the first frame once the camera is free. Red: Home's line said it while it lasted, and
    /// the log said nothing, then or later.
    func testAPhotoThatNeverFinishesIsVisionsOutage() throws {
        let rig = makeRig(vision: true, captureTime: 0.4)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        clock.now = 100
        holdATripsPhotoPastItsTime(rig)
        XCTAssertTrue(pump(until: { self.outageKinds(rig) == ["visionCaptureStuck"] }, timeout: 2), "\(outageKinds(rig))")
        clock.now = 160
        letTheCameraGo(rig)
        frame(rig, 5)
        XCTAssertEqual(outageKinds(rig), ["visionCaptureStuck", "visionRestored.60"])
        rig.engine.disarm()
    }

    /// The same camera, still held when the owner arms again without closing Malinois: the new armed session has its own entry, for Vision
    /// is blind in it from its start; and one held since its time ran out on battery is Vision's outage once the phone is plugged in,
    /// where Vision should watch (the look at BACKLOG 290's second round, finding 5). Red: an entry only at the moment the time ran out.
    func testACameraStillHeldIsVisionsOutageInTheNextArmedSessionAndAfterPluggingIn() throws {
        let again = makeRig(vision: true, captureTime: 0.4)
        let clock = Clock()
        try visionRunning(again, clock: clock)
        clock.now = 100
        holdATripsPhotoPastItsTime(again)
        XCTAssertTrue(pump(until: { self.outageKinds(again) == ["visionCaptureStuck"] }, timeout: 2), "a control: \(outageKinds(again))")
        again.engine.disarm()
        clock.now = 200
        watching(again)
        XCTAssertTrue(again.engine.capturePipeline.holdsExpiredCapture, "a control: held still")
        XCTAssertTrue(pump(until: { self.outageKinds(again) == ["visionCaptureStuck", "visionCaptureStuck"] }, timeout: 2),
                      "\(outageKinds(again))")
        clock.now = 260
        letTheCameraGo(again)
        frame(again, 5)
        XCTAssertEqual(outageKinds(again), ["visionCaptureStuck", "visionCaptureStuck", "visionRestored.60"])
        again.engine.disarm()

        let plugged = makeRig(charging: false, vision: true, captureTime: 0.4)
        try armedVision(plugged, clock: Clock())
        holdATripsPhotoPastItsTime(plugged)
        pump(until: { false }, timeout: 0.6)
        XCTAssertEqual(outageKinds(plugged), [], "a control: on battery Vision was not to watch")
        plugged.engine.chargingForTesting = true
        plugged.engine.handleBatteryStateChange(charging: true)
        XCTAssertTrue(pump(until: { self.outageKinds(plugged) == ["visionCaptureStuck"] }, timeout: 2), "\(outageKinds(plugged))")
        letTheCameraGo(plugged)
        plugged.engine.disarm()
    }

    /// Controls: a camera free again within the threshold writes nothing, and one that then does not start is named so; on battery
    /// Vision was not watching, and the photo took nothing from it.
    func testControlAPhotoThatLetsGoWithinTheThresholdIsNotVisionsOutage() throws {
        let cases: [(fails: Bool, kinds: [String])] = [(false, []), (true, ["visionNotStarted"])]
        for (fails, kinds) in cases {
            let rig = makeRig(vision: true, threshold: 2, captureTime: 0.4)
            let clock = Clock()
            try visionRunning(rig, clock: clock)
            clock.now = 100
            holdATripsPhotoPastItsTime(rig)
            if fails { rig.camera.warmUpError = NSError(domain: "Item290", code: 1) }
            letTheCameraGo(rig)
            clock.now = 110
            if !fails { frame(rig, 5) }
            pump(until: { false }, timeout: 2.5)
            XCTAssertEqual(outageKinds(rig), kinds, fails ? "the camera does not start" : "Vision watches again")
            rig.engine.disarm()
        }
        let onBattery = makeRig(charging: false, vision: true, captureTime: 0.4)
        try armedVision(onBattery, clock: Clock())
        holdATripsPhotoPastItsTime(onBattery)
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(onBattery), [], "on battery")
        letTheCameraGo(onBattery)
        onBattery.engine.disarm()
    }

    /// A clip with sound that never finishes has the microphone too: Sound hears nothing, and after thirty seconds the log says so, as
    /// of any microphone that is down; its end follows once the clip lets go. Red: Sound's clock was stopped for the clip, so
    /// nothing was written.
    func testAClipThatNeverFinishesIsSoundsOutage() throws {
        let rig = makeRig(sound: true, captureTime: 0.4)
        rig.engine.settings.enabledSensors.insert(.camera)
        rig.engine.settings.clipAudio = true
        let mic = Microphone()
        _ = try armedSound(rig, mic)
        XCTAssertTrue(rig.camera.clipAudio, "a control: clips take the microphone")
        let gate = Item265Gate()
        holdATripsClip(rig, gate: gate)
        XCTAssertTrue(pump(until: { rig.engine.capturePipeline.holdsExpiredCapture }, timeout: 6), "its time ran out")
        mic.uptime += 20
        pump(until: { false }, timeout: 1.2)
        XCTAssertEqual(soundKinds(rig), [], "a control: twenty seconds of it")
        mic.uptime += 11
        XCTAssertTrue(pump(until: { self.soundKinds(rig) == ["soundUnavailable"] }, timeout: 3), "\(soundKinds(rig))")
        releaseTheClip(rig, gate: gate)
        XCTAssertTrue(pump(until: { self.soundKinds(rig) == ["soundUnavailable", "soundRestored"] }, timeout: 2),
                      "\(soundKinds(rig))")
        rig.engine.disarm()
    }

    /// Control: with the siren sounding, which has the audio, a clip with sound that never finishes keeps nothing from Sound: no entry says
    /// that the microphone could not be restarted (the look at BACKLOG 290's second round). Red: it did, thirty seconds into the siren.
    /// In Stealth, so that no warning of the trip's own ends the siren, and with it the time this is about.
    func testAClipThatNeverFinishesUnderTheSirenIsNotSoundsOutage() throws {
        let rig = makeRig(sound: true, captureTime: 0.4)
        rig.engine.settings.responseMode = .stealth
        rig.engine.settings.enabledSensors.insert(.camera)
        rig.engine.settings.clipAudio = true
        let mic = Microphone()
        _ = try armedSound(rig, mic)
        let gate = Item265Gate()
        holdATripsClip(rig, gate: gate)
        rig.engine.soundSiren(fullVolume: false)
        XCTAssertTrue(pump(until: { rig.engine.capturePipeline.holdsExpiredCapture }, timeout: 6), "its time ran out")
        mic.uptime += 40
        pump(until: { false }, timeout: 2.2)
        XCTAssertTrue(rig.engine.audioPausedForSiren, "a control: the siren still has the audio")
        XCTAssertEqual(soundKinds(rig), [])
        rig.engine.resumeAudioAfterSiren()
        releaseTheClip(rig, gate: gate)
        rig.engine.disarm()
    }

    /// Control: a refused camera writes nothing: the arming screen has said that Vision won't monitor.
    func testControlARefusedCameraWritesNothing() throws {
        let rig = makeRig(vision: true)
        rig.camera.videoPermission = .denied
        rig.camera.warmUpError = CameraController.CameraError.unauthorized
        try armedVision(rig, clock: Clock())
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(rig), [])
        rig.engine.disarm()
    }

    /// Unplugged while a failed start's threshold runs: nothing is asked of the camera any more, and the stand-down is the outage, the
    /// only one, whether Vision had run or, since the look at BACKLOG 290's second round (finding 8), was to watch as the countdown began
    /// and had not judged a picture yet. Until then that case wrote nothing, and Vision was off all night. Red for it.
    func testControlAnUnpluggedChargerWithinTheThresholdTakesTheFailedStartsPlace() throws {
        let never = makeRig(vision: true, threshold: 1)
        never.camera.warmUpError = NSError(domain: "Item290", code: 1)
        try armedVision(never, clock: Clock())
        unplug(never)
        pump(until: { false }, timeout: 1.5)
        XCTAssertEqual(outageKinds(never), ["visionStoodDown"])
        never.engine.disarm()

        let ran = makeRig(vision: true, threshold: 1)
        let clock = Clock()
        try visionRunning(ran, clock: clock)
        let gate = Item265Gate()
        holdATripsClip(ran, gate: gate)
        ran.camera.warmUpError = NSError(domain: "Item290", code: 1)
        releaseTheClip(ran, gate: gate)
        unplug(ran)
        pump(until: { false }, timeout: 1.5)
        XCTAssertEqual(outageKinds(ran), ["visionStoodDown"])
        ran.engine.disarm()
    }

    /// Armed on battery, so Vision was not to watch. The charger comes, the camera doesn't start, or iOS takes it at once, and the charger goes again before that is an
    /// outage: nothing is told, then or later. Red where iOS had taken it: the log blamed iOS for a Vision that was not to watch, and had no end for it.
    func testAChargerThatComesAndGoesOnAPhoneArmedOnBatterySaysNothing() throws {
        for iOSTakesIt in [false, true] {
            let rig = makeRig(charging: false, vision: true, threshold: 1.5)
            if iOSTakesIt { rig.camera.interruptedAfterStart = [.front] } else { rig.camera.warmUpError = NSError(domain: "Item290", code: 1) }
            try armedVision(rig, clock: Clock(), aPicture: false)
            rig.engine.chargingForTesting = true
            rig.engine.handleBatteryStateChange(charging: true)
            XCTAssertTrue(pump(until: { rig.engine.outages.vision.wait?.cause == (iOSTakesIt ? .interrupted : .notStarted) }, timeout: 1), "it is asked for - a control")
            unplug(rig)
            XCTAssertEqual(rig.engine.outages.vision.state, .paused, "and no more, iOS has it: \(iOSTakesIt)")
            pump(until: { false }, timeout: 2)
            XCTAssertEqual(outageKinds(rig), [], "iOS has it: \(iOSTakesIt)")
            rig.engine.disarm()
        }
    }

    /// Control: a trip's clip has the camera as a failed start's threshold ends: nothing is written, and the camera, asked
    /// for again at the clip's end, runs.
    func testControlAClipThatHoldsTheCameraAsTheThresholdEndsWritesNothing() throws {
        let rig = makeRig(vision: true, threshold: 1)
        rig.camera.warmUpError = NSError(domain: "Item290", code: 1)
        try armedVision(rig, clock: Clock())
        putRight(rig)
        let gate = Item265Gate()
        holdATripsClip(rig, gate: gate)
        pump(until: { false }, timeout: 1.5)
        XCTAssertEqual(outageKinds(rig), [], "the clip has the camera")
        releaseTheClip(rig, gate: gate)
        XCTAssertTrue(pump(until: { rig.engine.outages.visionStop?.kind == .noPictures }, timeout: 0.8), "it runs afterwards")
        frame(rig)
        pump(until: { false }, timeout: 1.5)
        XCTAssertEqual(outageKinds(rig), [], "and gives its pictures")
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

    /// iOS takes the camera for `seconds`, and Vision sees again.
    private func interrupted(_ rig: Rig, for seconds: TimeInterval, clock: Clock, during: () -> Void = {}) {
        let warmed = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        during()
        clock.now += seconds
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed again")
        pump(until: { false }, timeout: 0.1)
        frame(rig, 5)
        XCTAssertNil(rig.engine.outages.visionStop, "Vision sees again - a control")
        clock.now += 60
    }

    /// iOS takes the camera for 16 seconds, twice, or the cable slips out as long: each too short for an entry, and together more than 30 seconds in which Vision
    /// saw nothing. Once in the armed session an entry says so, in the approved words. One alone doesn't. Red: nothing.
    func testVisionsShortStopsAreToldOnceTheyAddUp() throws {
        for byTheCable in [false, true] {
            let rig = makeRig(vision: true, threshold: 60)
            let clock = Clock()
            try visionRunning(rig, clock: clock)
            func stopped() {
                guard byTheCable else { return interrupted(rig, for: 16, clock: clock) }
                unplug(rig)
                clock.now += 16
                plugIn(rig)
                frame(rig, 5)
                clock.now += 60
            }
            stopped()
            XCTAssertEqual(outageKinds(rig), [], "one, by the cable: \(byTheCable)")
            stopped()
            XCTAssertEqual(outageKinds(rig), ["visionUnavailableRepeatedly"], "two, by the cable: \(byTheCable)")
            stopped()
            XCTAssertEqual(outageKinds(rig), ["visionUnavailableRepeatedly"], "once, by the cable: \(byTheCable)")
            XCTAssertEqual(rig.store.events.first { $0.stateChange == "visionUnavailableRepeatedly" }?.sensorSummary,
                           "Vision tripwire unavailable more than once while armed, for 30 s or more in all")
            rig.engine.disarm()
        }
    }

    /// One night in which iOS takes the microphone for 16 seconds, then the camera, and so on in turn. The two are not added to each other: each has its entry once it was out
    /// for thirty seconds by itself, once in the armed session, with no alarm. The next armed session counts anew. A guard (BACKLOG 289, what no test held).
    func testSoundsAndVisionsShortStopsInOneNightAreCountedEachByItself() throws {
        let rig = makeRig(vision: true, sound: true, threshold: 60)
        let clock = Clock(), audio = try XCTUnwrap(rig.engine.monitorForTesting(.audio) as? AudioMonitor), mic = Microphone()
        audio.currentLevelForTesting = { -50 }
        audio.recordingForTesting = { mic.recording }
        audio.uptimeForTesting = { clock.now }
        audio.recorderStartForTesting = { (true, true) }
        audio.deactivateAudioSessionForTesting = {}
        for night in 1...2 {
            let earlier = (sound: soundKinds(rig).count, vision: outageKinds(rig).count)
            func told() -> [String] { Array(soundKinds(rig).dropFirst(earlier.sound) + outageKinds(rig).dropFirst(earlier.vision)) }
            try visionRunning(rig, clock: clock)
            let tick = audio.queuedMeterTickForTesting(calibration: false)
            func soundIsOut() {
                tick()
                mic.recording = false
                tick()
                clock.now += 16
                mic.recording = true
                tick()
                clock.now += 60
            }
            func visionIsOut() { interrupted(rig, for: 16, clock: clock) }
            soundIsOut()
            visionIsOut()
            XCTAssertEqual(told(), [], "32 s of the two together, night \(night)")
            soundIsOut()
            XCTAssertEqual(told(), ["soundUnavailableRepeatedly"], "32 s of Sound, night \(night)")
            visionIsOut()
            XCTAssertEqual(told().sorted(), ["soundUnavailableRepeatedly", "visionUnavailableRepeatedly"], "and of Vision, night \(night)")
            soundIsOut()
            visionIsOut()
            XCTAssertEqual(told().count, 2, "once each, night \(night)")
            XCTAssertFalse(rig.engine.alertActive, "no alarm, night \(night)")
            XCTAssertEqual(rig.engine.sessionPhase, .watching, "night \(night)")
            rig.engine.disarm()
            XCTAssertTrue(HomeAfterDisarm(of: rig.store, reArmNotice: false).lines.contains(.interrupted), "and Home says so, night \(night)")
        }
    }

    /// The camera takes a second or two to start again after each photo and clip. That is Malinois's own, and a night with forty of them is not one in which Vision
    /// was out. Nor does a stop count that has time off the screen in it, which has entries of its own. A guard.
    func testTheCamerasOwnStartsAndTimeAwayAreNoShortStops() throws {
        let rig = makeRig(vision: true, threshold: 60)
        let clock = Clock()
        try visionRunning(rig, clock: clock)
        for _ in 0..<40 {
            rig.engine.noteVisionAwaitsTheCamera()
            XCTAssertNotNil(rig.engine.outages.visionStop, "a control")
            clock.now += 1.5
            frame(rig, 5)
            XCTAssertNil(rig.engine.outages.visionStop, "a control")
            clock.now += 10
        }
        XCTAssertEqual(outageKinds(rig), [], "forty starts, a minute in all")
        interrupted(rig, for: 20, clock: clock) {
            rig.engine.noteOutagesAppLeft()
            clock.now += 15
            rig.engine.noteOutagesAppReturned()
        }
        interrupted(rig, for: 16, clock: clock)
        XCTAssertEqual(outageKinds(rig), [], "20 s on the screen with time away in them, and 16 s")
        rig.engine.noteVisionAwaitsTheCamera()
        clock.now += 1.5
        frame(rig, 5)
        interrupted(rig, for: 25, clock: clock)
        XCTAssertEqual(outageKinds(rig), ["visionUnavailableRepeatedly"], "and 25 s: after all those the sum still counts")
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

    /// A tap that came up and gave Vision no frame is an outage of its own (RULED 2026-12-27, in place of 36 a), and a stand-down after it is the same one. Until 1.18
    /// the missing frames alone wrote nothing.
    func testATapThatCameUpAndGaveNoFrameIsOneOutageWithTheStandDownAfterIt() throws {
        let rig = makeRig(vision: true)
        let clock = Clock()
        try armedVision(rig, clock: clock, aPicture: false)
        XCTAssertTrue(pump(until: { !self.outageKinds(rig).isEmpty }, timeout: 2))
        XCTAssertEqual(outageKinds(rig), ["visionNoPictures"], "the missing frames alone")
        clock.now = 1_000
        unplug(rig)
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(rig), ["visionNoPictures"])
        rig.engine.disarm()
    }

    /// Control: frames of calibration's learning alone do not make Vision run. A stand-down after them is Vision's outage all the same, by
    /// what the countdown noted (finding 8, as above).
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
        XCTAssertTrue(pump(until: { rig.engine.outages.visionStop?.kind == .noPictures }, timeout: 0.25), "the camera runs - a control")
        XCTAssertFalse(rig.engine.outages.visionRan, "calibration's frames alone")
        unplug(rig)   // while the first picture is still expected
        pump(until: { false }, timeout: 0.8)
        XCTAssertEqual(outageKinds(rig), ["visionStoodDown"])
        rig.engine.disarm()
    }
}
