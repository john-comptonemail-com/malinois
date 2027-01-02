//
//  MotionMonitor.swift
//  Malinois
//
//  The primary tripwire. Uses CoreMotion device-motion to learn the resting
//  gravity vector and a noise floor during calibration, then trips on either:
//    • the gravity vector tilting beyond a threshold angle (device lifted/tilted)
//    • a user-acceleration spike above the learned noise floor (device bumped)
//
//  Tuned so a light table bump trips it, but a passing truck / HVAC vibration
//  on a resting table does not.
//

import Foundation
import CoreMotion

@MainActor
final class MotionMonitor: SensorMonitor {

    let type: SensorType = .motion
    var isEnabled: Bool = true
    var sensitivity: Sensitivity = .medium
    var onTrip: ((SensorType) -> Void)?

    var requiresCalibration: Bool { true }

    /// The app's one motion manager, as Apple asks: `PhonePosition` reads the accelerometer through it.
    static let manager = CMMotionManager()
    private let manager = MotionMonitor.manager
    private let queue = OperationQueue()

    // Calibration results.
    private var restingGravity: (x: Double, y: Double, z: Double) = (0, 0, -1)
    /// The pose learned at calibration. Unlike `restingGravity` this is NEVER moved by
    /// a re-baseline, so cumulative drift from it can be checked (anti-ratcheting).
    private var sessionRestingGravity: (x: Double, y: Double, z: Double) = (0, 0, -1)
    private var noiseFloor: Double = MotionMonitor.defaultNoiseFloor   // g; std of user-accel at rest
    /// The noise before a calibration learns one, and after one that learns none.
    nonisolated static let defaultNoiseFloor: Double = 0.02
    /// The bar the last calibration learned, in whole micro-g, with its sensitivity; nil when it learned none.
    private var learnedBar: (microG: Int, sensitivity: Sensitivity)?
    #if DEBUG
    /// The calibration's readings with their times, for the development build's measurements.
    private var measuredCalibration: [MotionReadingsRecorder.Reading] = []
    #endif
    private var lastGravity: (x: Double, y: Double, z: Double)?   // most recent sample
    /// Whether the resting pose is this session's: false from each calibration's start until its readings set one, or,
    /// with none, until the first watched reading does.
    private var poseKnown = false

    // Calibration accumulation.
    private var calibrating = false
    private var gravitySamples: [(Double, Double, Double)] = []
    private var accelSamples: [Double] = []

    // Event trace ring buffer (last ~3s at 20 Hz).
    private var traceBuffer = RecentReadings(capacity: 60)

    private var hasTripped = false

    // MARK: - Before the countdown

    /// Why Device motion can't trip, though it is on: iOS keeps motion data from Malinois, says that there is no sensor, or
    /// no reading has come for `stallThreshold`. `firstAwaited`: none has come yet, and that is not known to be wrong.
    enum Silence: Sendable { case notAllowed, noSensor, noReadings, firstAwaited }

    /// The answer while the arming list shows or Settings is open; nil with readings coming, or outside them.
    private var silence: Silence? {
        didSet { if silence != oldValue { onSilence?(silence) } }
    }
    /// Called on the main actor when the answer changes.
    var onSilence: ((Silence?) -> Void)?
    /// When the look for readings began, and when it last asked for them; nil outside it.
    private var look: (startedAt: TimeInterval, askedAt: TimeInterval)?
    /// Which request for readings goes, a look's or a watch's. One that an earlier request brought and the main actor takes late doesn't say that they come now.
    private var request = 0

    /// From the ARM tap until the calibration begins or the arm ends, and while Settings is open: whether readings come. Asked for again every
    /// `stallThreshold` while none do. `anew`: one that goes already ends, and this one begins.
    func startLooking(anew: Bool = false) {
        guard Self.sensorIsThere != nil else { return }
        if anew { stopLooking() }
        guard look == nil else { return }
        look = (uptime(), uptime())
        lastSampleAt = nil
        askForReadings()
        lookAgain()
        watchdog?.invalidate()
        watchdog = Timer.commonMode(interval: 1, repeats: true) { [weak self] in self?.lookAgain() }
    }

    private func askForReadings() {
        request += 1
        // @Sendable: CoreMotion calls this on `queue`, never the main actor (as in `startUpdates`).
        manager.startDeviceMotionUpdates(to: queue) { @Sendable [weak self, request] motion, _ in
            guard let self, motion != nil else { return }
            Task { @MainActor in self.readingCame(from: request) }
        }
    }

    private func readingCame(from request: Int) {
        guard look != nil, request == self.request else { return }
        lastSampleAt = uptime()
        if silence == .noReadings || silence == .firstAwaited { silence = nil }
    }

    private func lookAgain() {
        guard let look else { return }
        let now = uptime()
        let quiet = Self.isStalled(lastSample: lastSampleAt, startedAt: look.startedAt, now: now)
        if Self.isKeptFromMalinois { silence = .notAllowed }
        else if Self.sensorIsThere == false { silence = .noSensor }
        else { silence = quiet ? .noReadings : lastSampleAt == nil ? .firstAwaited : nil }
        guard quiet, now - look.askedAt > Self.stallThreshold else { return }
        self.look?.askedAt = now
        manager.stopDeviceMotionUpdates()
        askForReadings()
    }

    /// Ends a look that is neither an arm's nor followed by its calibration.
    func endLooking() { stopLooking() }

    private func stopLooking() {
        guard look != nil else { return }
        look = nil
        watchdog?.invalidate(); watchdog = nil
        manager.stopDeviceMotionUpdates()
        silence = nil
    }

    /// iOS's answer, since 27.2, that Malinois may not read the motion sensors.
    static var isKeptFromMalinois: Bool {
        #if DEBUG
        if notAllowedForTesting { return true }
        #endif
        guard #available(iOS 27.2, *) else { return false }
        let answer = CMMotionManager.authorizationStatus
        return answer == .denied || answer == .restricted
    }

    /// iOS's answer to whether the sensor is there; nil in the Simulator, which has none and stands for an iPhone that has:
    /// its silence is said nowhere.
    private static var sensorIsThere: Bool? {
        #if DEBUG
        if let sensorForTesting { return sensorForTesting }
        #endif
        #if targetEnvironment(simulator)
        return nil
        #else
        return manager.isDeviceMotionAvailable
        #endif
    }

    // MARK: - Delivery watchdog

    /// Motion's readings come as a continuous stream (20 Hz). If, while watching, no sample
    /// arrives for `stallThreshold`, the stream has stalled — an OS throttle under pressure, an
    /// interruption nothing reports — and the PRIMARY tripwire is silently deaf with no sign of
    /// it. Mirrors AudioMonitor's self-heal: restart the updates. The stall clock restarts with them, so a
    /// genuinely unavailable sensor is restarted at most once per `stallThreshold` and cannot thrash (a backoff of 2 s
    /// beside it could never decide). Measured on the uptime clock, which setting the time cannot
    /// move: on the calendar clock, a clock set back hid a stall, and one set forward made one.
    private var lastSampleAt: TimeInterval?
    private var watchStartedAt: TimeInterval?
    private var watchdog: Timer?
    nonisolated static let stallThreshold: TimeInterval = 3
    private let watchdogInterval: TimeInterval = 1.5
    /// Stalls detected this watch, counted afresh at each `start()`.
    private(set) var stallCount = 0
    /// Whether a stall was reported and no real reading has come since: the next one ends the outage.
    private var awaitingReadingAfterStall = false
    /// Whether a reading has come since the watch began.
    private var hadAReading = false
    /// Called on the main actor after a stall is detected and the restart issued, with this watch's count and how long the
    /// stream had been quiet: since its last real reading, or the start of monitoring or of the resume when there was
    /// none. The engine writes every stall to the system log, and the first of an outage to the
    /// owner's log.
    var onStall: ((Int, TimeInterval) -> Void)?
    /// Called on the main actor at the first real reading after a stall: the outage ends.
    var onReadingsBack: (() -> Void)?

    /// Pure (unit-tested): has the stream gone quiet past the threshold? Measured from the last
    /// sample, or from when the watch started if nothing has arrived yet — a stream that never
    /// delivers its first sample is just as deaf as one that stopped.
    nonisolated static func isStalled(lastSample: TimeInterval?, startedAt: TimeInterval, now: TimeInterval,
                                      threshold: TimeInterval = stallThreshold) -> Bool {
        now - (lastSample ?? startedAt) > threshold
    }

    /// The uptime clock's reading now.
    private func uptime() -> TimeInterval {
        #if DEBUG
        if let uptimeForTesting { return uptimeForTesting() }
        #endif
        return ProcessInfo.processInfo.systemUptime
    }

    /// The clock by which a reading grows old, asleep too (`RecentReadings`).
    private func steadyNow() -> ContinuousClock.Instant {
        #if DEBUG
        if let steadyForTesting { return steadyForTesting() }
        #endif
        return .now
    }

    private func checkForStall(now given: TimeInterval? = nil) {
        let now = given ?? uptime()
        guard let startedAt = watchStartedAt,
              Self.isStalled(lastSample: lastSampleAt, startedAt: startedAt, now: now) else { return }
        // Where iOS refuses motion data and none ever came, nothing has stopped: the arming list said so, and the "armed" entry does.
        guard hadAReading || !Self.isKeptFromMalinois else { return }
        // How long the stream has been quiet, read before the clocks reset.
        let quietFor = now - (lastSampleAt ?? startedAt)
        stallCount += 1
        awaitingReadingAfterStall = true
        manager.stopDeviceMotionUpdates()
        startUpdates()
        // Reset the stall clock so a recovering stream isn't re-reported every tick.
        watchStartedAt = now
        lastSampleAt = nil
        onStall?(stallCount, quietFor)
    }

    /// A real reading at `time`, on the uptime clock: the stall clock's sample, and the end of an outage when a stall was
    /// reported since the last one.
    private func noteSample(at time: TimeInterval) {
        lastSampleAt = time
        hadAReading = true
        guard awaitingReadingAfterStall else { return }
        awaitingReadingAfterStall = false
        onReadingsBack?()
    }

    /// Back from a suspension it could not watch through. The stall clock restarts:
    /// a stream that delivered nothing while the app was suspended has not stalled, and the lapse has records of its own
    /// (interrupted, then resumed with its length); before, the watchdog's first tick back took it for a stall and wrote
    /// a stall's entry for a lock of any length. The pose needs no step of its own: the first fresh
    /// sample is compared with the pose learned at calibration, which only a trip moves, so a phone moved while nobody
    /// could watch trips at once; one put back in the same pose cannot be told.
    func resumeAfterSuspension() {
        guard watchStartedAt != nil else { return }   // not watching
        watchStartedAt = uptime()
        lastSampleAt = nil
    }

    #if DEBUG
    /// A test's answer to whether the sensor is there: the Simulator has none.
    static var sensorForTesting: Bool?
    /// A test's answer that iOS keeps motion data from Malinois.
    static var notAllowedForTesting = false
    /// A reading that comes while the arming list shows, as CoreMotion would give it.
    func readingForTesting() { readingCame(from: request) }

    /// The uptime clock a test drives.
    var uptimeForTesting: (() -> TimeInterval)?
    /// The clock that goes on asleep, as a test drives it.
    var steadyForTesting: (() -> ContinuousClock.Instant)?

    /// A watch the test drives in place of CoreMotion, which the Simulator lacks: the pose learned
    /// at calibration, and the watch started at `start`.
    func startWatchingForTesting(at start: Date, restingGravity gravity: (x: Double, y: Double, z: Double)) {
        restingGravity = gravity
        sessionRestingGravity = gravity
        poseKnown = true
        hasTripped = false
        watchStartedAt = uptime(at: start)
        lastSampleAt = nil
        stallCount = 0
        awaitingReadingAfterStall = false
        hadAReading = false
    }

    /// A calibration from its start to its end with these readings as CoreMotion would deliver them, each with a resting
    /// pose: its start is the real one (the Simulator has no motion to start).
    func calibrateForTesting(readings: [Double]) {
        beginCalibration()
        useReadingsForTesting(readings)
        calibrating = false
        learnFromCalibration()
    }

    /// The readings each calibration gets in place of CoreMotion's, which the Simulator lacks.
    var calibrationReadingsForTesting: [Double]?

    private func useReadingsForTesting(_ readings: [Double]) {
        gravitySamples = readings.map { _ in (0, 0, -1) }
        accelSamples = readings
        let start = Date()
        measuredCalibration = readings.enumerated().map {
            .init(uptime: Double($0.offset) * 0.05, wall: start.addingTimeInterval(Double($0.offset) * 0.05), g: $0.element)
        }
    }

    /// One sample as CoreMotion would deliver it, at `time`.
    func sampleForTesting(gravity: (x: Double, y: Double, z: Double), accel: Double = 0, at time: Date) {
        noteSample(at: uptime(at: time))
        evaluate(gravity: CMAcceleration(x: gravity.x, y: gravity.y, z: gravity.z), accelMagnitude: accel)
    }

    /// The watchdog's check, as its timer runs it, at `now`.
    func checkForStallForTesting(now: Date) { checkForStall(now: uptime(at: now)) }

    /// A test's date, as the uptime clock reads it: its distance from now, from the clock's reading now.
    private func uptime(at date: Date) -> TimeInterval { uptime() + date.timeIntervalSinceNow }
    #endif

    /// The update stream itself, separated out so the watchdog can restart it in place.
    private func startUpdates() {
        request += 1
        // @Sendable: CoreMotion calls this on `queue`, never the main actor; unmarked, Swift 6 would
        // take it for main-actor code and stop the app at its first call.
        manager.startDeviceMotionUpdates(to: queue) { @Sendable [weak self, request] motion, _ in
            guard let self, let motion else { return }
            let g = motion.gravity
            let a = motion.userAcceleration
            let mag = sqrt(a.x*a.x + a.y*a.y + a.z*a.z)
            Task { @MainActor in self.take(gravity: g, accelMagnitude: mag, from: request) }
        }
    }

    /// One reading, as the main actor takes it: late, on a busy iPhone. After a restart one of the request before is still evidence and can trip, but it doesn't end
    /// the outage; after the watch's end it is nothing.
    private func take(gravity: CMAcceleration, accelMagnitude: Double, from request: Int) {
        guard watchStartedAt != nil else { return }
        if request == self.request { noteSample(at: uptime()) }
        evaluate(gravity: gravity, accelMagnitude: accelMagnitude)
    }

    init() {
        manager.deviceMotionUpdateInterval = 1.0 / 20.0   // 20 Hz
        queue.maxConcurrentOperationCount = 1
    }

    // MARK: - Thresholds (internal so they can be unit-tested against the README)

    /// Max gravity-tilt (degrees) tolerated before tripping.
    var tiltThresholdDegrees: Double { Self.tiltThreshold(sensitivity) }

    /// Spike multiplier over the noise floor.
    var spikeMultiplier: Double { Self.spikeMultiplier(sensitivity) }

    /// Absolute floor so a dead-quiet calibration can't set an impossibly low bar.
    var minimumSpike: Double { Self.minimumSpike(sensitivity) }

    /// Ceiling on the learned noise floor. Without it, calibrating on a
    /// vibrating surface (deliberately or not) sets a bar the sensor can never reach —
    /// a poisoned baseline that silently disables the spike path for the session.
    nonisolated static let maxNoiseFloor: Double = 0.05

    /// Cumulative tilt from the pose at *calibration* that always trips, no matter how
    /// many small re-baselines happened since. This is what stops "ratcheting":
    /// tilting a few degrees at a time, each under `tiltThresholdDegrees`, to rotate the
    /// device to any orientation without ever firing.
    nonisolated static let sessionTiltLimitDegrees: Double = 15

    // MARK: - Calibration

    func beginCalibration() {
        stopLooking()   // the arming list is gone
        // Each calibration starts from the default, so no earlier arm's noise carries over.
        noiseFloor = Self.defaultNoiseFloor
        learnedBar = nil
        // Nor its pose: until this session's readings set one, it is unknown.
        poseKnown = false
        lastGravity = nil
        // An earlier calibration's readings go too, so one that gets none learns nothing from them.
        gravitySamples.removeAll()
        accelSamples.removeAll()
        #if DEBUG
        measuredCalibration = []
        #endif
        guard manager.isDeviceMotionAvailable else { return }
        calibrating = true
        hasTripped = false
        // @Sendable: CoreMotion calls this on `queue`, never the main actor; unmarked, Swift 6 would
        // take it for main-actor code and stop the app at its first call.
        manager.startDeviceMotionUpdates(to: queue) { @Sendable [weak self] motion, _ in
            guard let self, let motion else { return }
            let g = motion.gravity
            let a = motion.userAcceleration
            let mag = sqrt(a.x*a.x + a.y*a.y + a.z*a.z)
            Task { @MainActor in
                guard self.calibrating else { return }
                self.gravitySamples.append((g.x, g.y, g.z))
                self.accelSamples.append(mag)
                #if DEBUG
                self.measuredCalibration.append(.init(uptime: self.uptime(), wall: Date(), g: mag))
                #endif
            }
        }
    }

    func endCalibration() {
        calibrating = false
        manager.stopDeviceMotionUpdates()
        #if DEBUG
        if let readings = calibrationReadingsForTesting { useReadingsForTesting(readings) }
        #endif
        learnFromCalibration()
    }

    /// What the calibration's readings teach: the resting pose and the noise.
    private func learnFromCalibration() {
        if !gravitySamples.isEmpty {
            let n = Double(gravitySamples.count)
            let sum = gravitySamples.reduce((0.0, 0.0, 0.0)) {
                ($0.0 + $1.0, $0.1 + $1.1, $0.2 + $1.2)
            }
            restingGravity = (sum.0 / n, sum.1 / n, sum.2 / n)
            sessionRestingGravity = restingGravity   // the immovable anchor for this watch
            poseKnown = true
        }
        // Clamped at BOTH ends: a dead-quiet calibration can't set an impossibly low bar, and a vibrating one can't set an
        // unreachable bar. Fewer than two readings learn nothing, and the default stands.
        if let estimate = Self.noiseEstimate(accelSamples) {
            noiseFloor = estimate
            learnedBar = (Self.joltBarMicroG(noise: estimate, sensitivity: sensitivity), sensitivity)
        }
        #if DEBUG
        MotionReadingsRecorder.saveCalibration(measuredCalibration)
        #endif
    }

    /// Pure (unit-tested): the learned noise floor, bounded at both ends.
    nonisolated static func clampedNoiseFloor(_ measured: Double) -> Double {
        min(max(measured, 0.005), maxNoiseFloor)
    }

    /// Pure (unit-tested): the sample standard deviation of a calibration's readings,
    /// bounded; nil for fewer than two.
    nonisolated static func noiseEstimate(_ readings: [Double]) -> Double? {
        guard readings.count > 1 else { return nil }
        let mean = readings.reduce(0, +) / Double(readings.count)
        let variance = readings.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(readings.count - 1)
        return clampedNoiseFloor(sqrt(variance))
    }

    /// Pure (unit-tested): the bar a noise sets at a sensitivity, in whole millionths of a g, the nearest.
    nonisolated static func joltBarMicroG(noise: Double, sensitivity: Sensitivity) -> Int {
        let bar = max(noise * spikeMultiplier(sensitivity), minimumSpike(sensitivity))
        return Int((bar * 1_000_000).rounded())
    }

    nonisolated static func spikeMultiplier(_ sensitivity: Sensitivity) -> Double {
        switch sensitivity {
        case .high:   return 3.0
        case .medium: return 5.0
        case .low:    return 9.0
        }
    }

    nonisolated static func minimumSpike(_ sensitivity: Sensitivity) -> Double {
        switch sensitivity {
        case .high:   return 0.03
        case .medium: return 0.06
        case .low:    return 0.12
        }
    }

    /// The bar a jolt is compared with now, in g.
    var joltBar: Double { max(noiseFloor * spikeMultiplier, minimumSpike) }

    /// The bar the last calibration learned, in whole micro-g, with its sensitivity; nil when it learned none
    /// (0 or 1 reading), the default's bar then standing.
    var calibratedBar: (microG: Int, sensitivity: Sensitivity)? { learnedBar }

    /// Whether the last calibration got too few readings to learn from; never in the Simulator, unless a test
    /// gives it a sensor or the calibration's readings.
    var calibrationLearnedNothing: Bool {
        #if DEBUG
        if calibrationReadingsForTesting != nil { return learnedBar == nil }
        #endif
        return learnedBar == nil && Self.sensorIsThere != nil
    }

    /// How many readings the last calibration got.
    var calibrationReadingCount: Int { accelSamples.count }

    /// Pure (unit-tested): whether a recorded bar is raised, above its sensitivity's floor.
    nonisolated static func isRaised(microG: Int, sensitivity: Sensitivity) -> Bool {
        microG > Int((minimumSpike(sensitivity) * 1_000_000).rounded())
    }

    /// The tilt a sensitivity trips at, in degrees.
    nonisolated static func tiltThreshold(_ sensitivity: Sensitivity) -> Double {
        switch sensitivity {
        case .high:   return 1.5
        case .medium: return 3.0
        case .low:    return 6.0
        }
    }

    /// Pure (unit-tested): angle in degrees between two gravity vectors.
    nonisolated static func tiltDegrees(_ a: (x: Double, y: Double, z: Double),
                                        _ b: (x: Double, y: Double, z: Double)) -> Double {
        let dot = a.x*b.x + a.y*b.y + a.z*b.z
        let magA = sqrt(a.x*a.x + a.y*a.y + a.z*a.z)
        let magB = sqrt(b.x*b.x + b.y*b.y + b.z*b.z)
        guard magA > 0, magB > 0 else { return 0 }
        return acos(max(-1, min(1, dot / (magA * magB)))) * 180 / .pi
    }

    /// Pure (unit-tested): does the current pose trip on tilt? Either it deviates from the
    /// (re-baselineable) resting pose past the sensitivity threshold, or its cumulative
    /// tilt from the session anchor exceeds the fixed limit. A stationary device whose two
    /// anchors both sit at its current pose must return false — it once returned
    /// true forever because the session anchor never moved.
    nonisolated static func tiltTrips(current: (x: Double, y: Double, z: Double),
                                      resting: (x: Double, y: Double, z: Double),
                                      session: (x: Double, y: Double, z: Double),
                                      tiltThreshold: Double, sessionLimit: Double) -> Bool {
        tiltDegrees(current, resting) > tiltThreshold || tiltDegrees(current, session) > sessionLimit
    }

    // MARK: - Watching

    func start() {
        guard manager.isDeviceMotionAvailable else { return }
        hasTripped = false
        traceBuffer.removeAll()
        watchStartedAt = uptime()
        lastSampleAt = nil
        stallCount = 0
        awaitingReadingAfterStall = false
        hadAReading = false
        startUpdates()
        watchdog?.invalidate()
        watchdog = Timer.commonMode(interval: watchdogInterval, repeats: true) { [weak self] in self?.checkForStall() }
    }

    func stop() {
        stopLooking()
        watchdog?.invalidate(); watchdog = nil
        watchStartedAt = nil
        awaitingReadingAfterStall = false
        manager.stopDeviceMotionUpdates()
        hasTripped = false
        #if DEBUG
        MotionReadingsRecorder.flush()
        #endif
    }

    /// Latch-only re-arm (the refractory sweep). Keeps the
    /// resting reference where it is — re-baselining here would let an attacker ratchet
    /// the device round in sub-threshold steps, each one aging out and re-anchoring.
    func rearm() {
        hasTripped = false
    }

    /// Post-trigger re-arm, at each look of an until-clear recording and at the response's end: adopt the
    /// current position as the new resting reference, so
    /// a device moved and left in a new spot doesn't trip forever on gravity deviation.
    /// The session anchor advances TOO — a trigger already fired means the tamper was
    /// captured and pushed, so there's nothing left to hide by re-anchoring, and leaving
    /// the anchor fixed here caused a stationary phone resting >15° from its calibration
    /// pose to re-trip on every sample forever. The anti-ratcheting defence lives
    /// in `rearm()` (the refractory sweep), which still moves NEITHER anchor.
    func rearmAndRebaseline() {
        if let lastGravity {
            restingGravity = lastGravity
            sessionRestingGravity = lastGravity
        }
        hasTripped = false
    }

    private func evaluate(gravity g: CMAcceleration, accelMagnitude mag: Double) {
        lastGravity = (g.x, g.y, g.z)   // remembered for re-baselining on rearm()
        // A calibration that got no reading learned no pose: this session's first reading is it; acceleration is still
        // judged.
        if !poseKnown {
            restingGravity = (g.x, g.y, g.z)
            sessionRestingGravity = restingGravity
            poseKnown = true
        }

        // Maintain trace ring buffer regardless of trip state.
        traceBuffer.append(mag, at: steadyNow())
        #if DEBUG
        MotionReadingsRecorder.noteArmed(.init(uptime: uptime(), wall: Date(), g: mag), bar: hasTripped ? nil : joltBar)
        #endif

        guard !hasTripped else { return }

        let current = (x: g.x, y: g.y, z: g.z)

        // Tilt: from the (re-baselineable) resting pose past the sensitivity threshold,
        // OR cumulative tilt from the session anchor past the fixed limit. The refractory
        // sweep moves neither anchor, so a slow ratchet still accumulates and fires here.
        if Self.tiltTrips(current: current, resting: restingGravity, session: sessionRestingGravity,
                          tiltThreshold: tiltThresholdDegrees, sessionLimit: Self.sessionTiltLimitDegrees) {
            trip(); return
        }

        // 2) Acceleration spike above the noise floor.
        let spikeThreshold = max(noiseFloor * spikeMultiplier, minimumSpike)
        if mag > spikeThreshold { trip() }
    }

    private func trip() {
        hasTripped = true
        onTrip?(.motion)
    }

    func recentTrace() -> [Double] { traceBuffer.recent(at: steadyNow()) }

    /// Its readings emptied, whether or not its sampling can start: `start()` empties them only
    /// when it samples.
    func clearReadings() { traceBuffer.removeAll() }

    /// The learned resting noise floor (g) — surfaced in the calibration summary.
    var calibratedNoiseFloor: Double { noiseFloor }

    func liveReading() -> SensorReading? {
        guard let mag = recentTrace().last else { return nil }
        let threshold = max(noiseFloor * spikeMultiplier, minimumSpike)
        return SensorReading(
            value: String(format: "%.3f g", mag),
            detail: String(format: "trips above %.3f g (or a %.1f° tilt)", threshold, tiltThresholdDegrees),
            level: min(mag / (threshold * 1.5), 1),
            hot: mag > threshold)
    }
}
