//
//  AudioMonitor.swift
//  Malinois
//
//  Trips on sound above a rolling baseline — footsteps, a chair scrape, someone
//  picking the phone up. Uses AVAudioRecorder metering into /dev/null (we never
//  keep the audio; only the level matters).
//
//  During calibration we sample the ambient room level to set the baseline, then
//  trip when the level exceeds baseline + a sensitivity-dependent margin. A slow
//  rolling update lets the baseline track gradual changes (HVAC) without letting
//  a sharp transient (a footstep) raise the bar before it trips. A room that has
//  grown much louder that way, and stays so, is an event too (`PersistentNoise`).
//

import Foundation
import AVFoundation
import OSLog

@MainActor
final class AudioMonitor: SensorMonitor {

    let type: SensorType = .audio
    var isEnabled: Bool = true
    var sensitivity: Sensitivity = .medium
    var onTrip: ((SensorType) -> Void)?
    /// An outage of the metering recorder during a live watch, and its recovery
    /// (`SoundHealthTracker` decides). The engine records each as a quiet status entry.
    var onHealthReport: ((SoundHealthTracker.Report) -> Void)?
    private var healthTracker = SoundHealthTracker()
    /// A noise that persists (`PersistentNoise` decides; ADR 0127): the engine makes its event, and answers whether it did. It is asked at each reading until then,
    /// since a photo or clip being taken lets no other begin.
    var onPersistentNoise: (() -> Bool)?
    private var noise = PersistentNoise()
    /// The calibrated room as it was measured, with no ceiling: `baselineDB` has one, for the trip's bar, and against that a phone armed in a loud room would hear a
    /// noise that is only the room. Where the calibration heard nothing, the first warm-up's room; nil until then.
    private var roomDB: Double?

    var requiresCalibration: Bool { true }

    private var recorder: AVAudioRecorder?
    /// False when the recorder couldn't be built or started: a dead mic path reports
    /// the -160 dBFS floor, which the calibration summary would otherwise praise as
    /// "Very quiet" — a failure dressed as excellence. The UI reads this to say so.
    private(set) var healthy = true
    /// Whether iOS allowed the microphone when the recorder was last asked to start: what tells a recorder that did not
    /// start from a permission that is missing.
    private(set) var allowed = true
    private var meterTimer: Timer?

    /// The room level (dBFS) a fresh monitor starts from, and each calibration until its samples set one.
    nonisolated static let defaultBaselineDB: Double = -50
    private var baselineDB: Double = AudioMonitor.defaultBaselineDB
    private var rollingDB: Double = AudioMonitor.defaultBaselineDB
    private var hasTripped = false

    /// After start(), snap the rolling baseline to the current ambient for a
    /// short window (no trips) — so resuming after the siren, when the room may
    /// have changed, doesn't fire a burst of false positives against a stale
    /// calibration baseline. Skipped on the start that follows a calibration, where the
    /// baseline is seconds old (`baselineFresh`).
    private var warmupSamples = 0
    private let warmupSampleCount = 15        // ~1.5s at 10 Hz

    /// Pure (unit-tested): how many samples to hold fire for after
    /// `start()`. The warm-up exists for a resume after the siren or a capture, when the room
    /// may have changed since the baseline was set; the start that follows a calibration has a
    /// baseline seconds old, and holding fire there was 1.5 s of deafness at go-live for nothing.
    nonisolated static func warmupSampleCount(afterCalibration: Bool, standard: Int = 15) -> Int {
        afterCalibration ? 0 : standard
    }

    #if DEBUG
    var warmupSamplesRemainingForTesting: Int { warmupSamples }
    var deactivateAudioSessionForTesting: (() -> Void)?
    var currentLevelForTesting: (() -> Double)?
    var recordingForTesting: (() -> Bool)?
    /// The uptime clock a test drives.
    var uptimeForTesting: (() -> TimeInterval)?
    /// The clock that goes on asleep, as a test drives it.
    var steadyForTesting: (() -> ContinuousClock.Instant)?
    /// Stands in for the recorder's rebuild, so a test counts restarts without audio.
    var restartForTesting: (() -> Void)?
    /// Stands in for iOS's answer on the microphone and the recorder's start, which the Simulator's host cannot
    /// give: whether Malinois may use it, and whether the recorder started.
    var recorderStartForTesting: (() -> (allowed: Bool, started: Bool))?
    /// One level read, as the watching tick takes it.
    func levelForTesting() -> Double { currentLevel() }
    func queuedMeterTickForTesting(calibration: Bool) -> () -> Void {
        { [weak self] in
            if calibration { self?.sampleCalibration() } else { self?.evaluate() }
        }
    }
    #endif
    private var warmupBuffer: [Double] = []
    /// The last level was one of those the room is learned from, none of which can trip.
    private var lastLevelWasForLearning = false

    // Calibration accumulation.
    private var calibrating = false
    /// Whether the last calibration got no sound at all, not the room's quiet but the recorder's "no data".
    private(set) var calibrationHeardNothing = false
    /// Set by `endCalibration`, spent by the next `start()`: the baseline is seconds old, so
    /// that start holds no warm-up fire. A later restart warms up.
    private var baselineFresh = false
    private var calibrationSamples: [Double] = []

    // Event trace ring buffer (~3s at 10 Hz).
    private var traceBuffer = RecentReadings(capacity: 30)

    /// dB above baseline required to trip. Internal so it can be unit-tested.
    var marginDB: Double {
        switch sensitivity {
        case .high:   return 8
        case .medium: return 14
        case .low:    return 22
        }
    }

    /// The rolling baseline may adapt upward for legitimate ambient changes (HVAC),
    /// but never more than this above the *calibrated* quiet. This caps "baseline
    /// poisoning" — a slow noise ramp designed to walk the trip bar up and mask
    /// handling sounds — to at most this many dB.
    private let maxBaselineDrift: Double = 12

    // MARK: - Session / recorder

    /// Set in `init` and read in `deinit`, never concurrently.
    nonisolated(unsafe) private var routeObserver: NSObjectProtocol?

    init() {
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                // Read here: a `Notification` does not cross into the main actor.
                let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
                guard reason == .newDeviceAvailable else { return }
                MainActor.assumeIsolated {   // on the main queue: no step in between
                    guard let self, self.recorder != nil else { return }
                    self.askForThisIPhonesMicrophone()
                }
            }
    }

    deinit {
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
    }

    /// Sound listens with this iPhone's own microphone, whatever is plugged in: iOS takes the one that was connected last, and that one can lie elsewhere or
    /// hear nothing. A wish that iOS need not keep to, so it is made again at each start of the recorder and as a device is connected.
    private func askForThisIPhonesMicrophone() {
        let session = AVAudioSession.sharedInstance()
        guard let own = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else { return }
        try? session.setPreferredInput(own)
    }

    private func makeRecorderIfNeeded() {
        guard recorder == nil else { return }
        #if DEBUG
        if let recorderStartForTesting { (allowed, healthy) = recorderStartForTesting(); return }
        #endif
        // Never start recording without the permission already granted: with it undetermined,
        // iOS would raise the microphone prompt here, in the middle of arming. The
        // Sound tripwire asks when it is switched on; until then the monitor reports unhealthy.
        allowed = AVAudioApplication.shared.recordPermission == .granted
        guard allowed else { healthy = false; return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .measurement,
                                 options: [.mixWithOthers, .defaultToSpeaker])
        try? session.setActive(true)
        askForThisIPhonesMicrophone()

        let url = URL(fileURLWithPath: "/dev/null")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless,
            AVSampleRateKey: 12_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.min.rawValue
        ]
        recorder = try? AVAudioRecorder(url: url, settings: settings)
        recorder?.isMeteringEnabled = true
        let started = recorder?.record() ?? false
        healthy = (recorder != nil) && started
    }

    /// When a recorder that says it records began to give only its floor, "no data"; nil once it gives the room's level.
    private var silentSince: TimeInterval?
    /// How long it may, before it is made anew: longer than a recorder just started takes to its first level, and well before the
    /// 30 s at which Sound is reported unavailable.
    private let silenceBeforeRestart: TimeInterval = 10

    /// On the uptime clock, which setting the time cannot move.
    private var lastRestartAttempt: TimeInterval?
    private let restartBackoff: TimeInterval = 2

    private func currentLevel() -> Double {
        #if DEBUG
        if let currentLevelForTesting { return currentLevelForTesting() }
        #endif
        // Self-heal: a clip capture's mic input, a phone call, or a route change
        // can interrupt our metering recorder. Nothing restarts it otherwise, so it would
        // report a frozen/floor value for the rest of the session — a tripwire that
        // reports numbers and can't fire. Verify liveness on every tick and rebuild if it
        // stalled — but at most once per `restartBackoff`, so a genuinely unavailable mic
        // (a call in progress, another app holding it) doesn't turn into a 10 Hz session-
        // thrash loop. The engine also pauses us around clip capture (pauseAudioForCapture).
        let now = uptime()
        if recorder?.isRecording != true, lastRestartAttempt.map({ now - $0 > restartBackoff }) ?? true {
            lastRestartAttempt = now
            restartRecorder()
        }
        recorder?.updateMeters()
        return Double(recorder?.averagePower(forChannel: 0) ?? -160)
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

    private func restartRecorder() {
        #if DEBUG
        if let restartForTesting {
            restartForTesting()
            return
        }
        #endif
        recorder?.stop()
        recorder = nil
        makeRecorderIfNeeded()   // rebuilds the session + recorder and calls record()
    }

    private func deactivateAudioSession() {
        #if DEBUG
        if let deactivateAudioSessionForTesting {
            deactivateAudioSessionForTesting()
            return
        }
        #endif
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Calibration

    func beginCalibration() {
        healthTracker.reset()   // a new watch
        noise = PersistentNoise()
        roomDB = nil
        makeRecorderIfNeeded()
        calibrating = true
        calibrationSamples.removeAll()
        calibrationHeardNothing = false
        baselineDB = Self.defaultBaselineDB   // no earlier session's room
        meterTimer?.invalidate()   // never assign over a live timer: the old one would tick for the life of the process
        meterTimer = Timer.commonMode(interval: 0.1, repeats: true) { [weak self] in self?.sampleCalibration() }
    }

    private func sampleCalibration() {
        guard calibrating, meterTimer?.isValid == true else { return }
        let level = currentLevel()
        // A microphone that is down reads the -160 dBFS floor. That is missing
        // data, not a quiet room: learning it would set a baseline the room itself then trips.
        guard recorderIsRecording else { return }
        healthTracker.noteCalibrationSample()
        // And a recorder just restarted says it records before it has measured anything, reading that same floor: the
        // recorder seen working, but no reading of the room. Skipped as the live path skips it, so
        // a calibration of only such readings heard nothing and learns the room at go-live.
        guard Self.isSample(level) else { return }
        calibrationSamples.append(level)
    }

    func endCalibration() {
        calibrating = false
        meterTimer?.invalidate(); meterTimer = nil
        let heard = !calibrationSamples.isEmpty
        calibrationHeardNothing = !heard
        if !heard { healthTracker.noteASilentCalibration() }
        if heard {
            // Median (resists a loud transient during the window) AND a ceiling:
            // calibrating in a loud room can't set an unreachable bar. The calibrated
            // quiet is the anchor everything else clamps to, so it must be bounded too.
            roomDB = Self.median(calibrationSamples)
            baselineDB = Self.clampedCalibratedBaseline(roomDB ?? baselineDB)
        }
        rollingDB = baselineDB
        // The armed session that follows hears at once when the calibration heard the room; one that
        // heard nothing learned no room, and the warm-up at its start learns it.
        baselineFresh = heard
    }

    /// Ceiling on the calibrated quiet (dBFS). Above this, we assume the room was noisy
    /// at calibration and cap it so the sensor can still fire.
    nonisolated static let maxCalibratedBaselineDB: Double = -35
    nonisolated static func clampedCalibratedBaseline(_ measured: Double) -> Double {
        min(measured, maxCalibratedBaselineDB)
    }

    // MARK: - Watching

    func start() {
        makeRecorderIfNeeded()
        hasTripped = false
        traceBuffer.removeAll()
        rollingDB = baselineDB
        warmupSamples = Self.warmupSampleCount(afterCalibration: baselineFresh)
        baselineFresh = false
        warmupBuffer.removeAll()
        meterTimer?.invalidate()   // as in `beginCalibration`
        meterTimer = Timer.commonMode(interval: 0.1, repeats: true) { [weak self] in self?.evaluate() }
    }

    /// Stops metering while the camera borrows the microphone. The capture session is
    /// already warm: deactivating the shared AVAudioSession here silences its audio track.
    func pauseForCapture() { stopMetering() }

    /// The capture this pause was for did not finish in its time and still has the microphone: nothing is heard,
    /// so the outage's 30 s run, as for any microphone down, until the next start, pause or stop. The recorder is not made anew: that
    /// would take the audio session from the camera.
    func captureKeepsTheMicrophone() {
        _ = healthTracker.observe(recording: false, at: uptime())   // the clock starts now
        meterTimer?.invalidate()
        meterTimer = Timer.commonMode(interval: 1, repeats: true) { [weak self] in self?.noteTheMicrophoneIsKept() }
    }

    private func noteTheMicrophoneIsKept() {
        guard meterTimer?.isValid == true else { return }   // a tick already queued, as `evaluate` rejects it
        if let report = healthTracker.observe(recording: false, at: uptime()) { onHealthReport?(report) }
    }

    /// Back from a suspension: the 30 s of an outage not yet reported starts again,
    /// as after a planned pause, rather than running across the time away; an outage already reported stays open. The
    /// engine calls it after a recorded lapse only, never for Control Centre or a banner over the app.
    func resumeAfterSuspension() {
        dropTheGapUnderWay()
        silentSince = nil
    }

    /// Ends monitoring and releases the shared session for disarm or the siren.
    func stop() {
        stopMetering()
        deactivateAudioSession()
    }

    /// A gap under way that Malinois itself cuts short counts nowhere. Its length goes to the iPhone's own system log, for a trial on a phone.
    private func dropTheGapUnderWay() {
        if let since = healthTracker.downSince {
            Log.engine.notice("Sound heard nothing for \(self.uptime() - since, format: .fixed(precision: 1)) s until a pause; not counted")
        }
        healthTracker.pause()
    }

    private func stopMetering() {
        dropTheGapUnderWay()   // a planned pause restarts the outage clock
        silentSince = nil
        meterTimer?.invalidate(); meterTimer = nil
        recorder?.stop(); recorder = nil
        hasTripped = false
        traceBuffer.removeAll()
        calibrationSamples.removeAll()
        warmupSamples = 0
        warmupBuffer.removeAll()
        baselineFresh = false
    }

    func rearm() {
        hasTripped = false
        rollingDB = baselineDB   // reset the rolling baseline so it re-adapts
    }

    /// After a real trigger, at each look of an until-clear recording and at the response's end: the latch cleared, the level
    /// the room has adapted to kept. Resetting it here made an unchanged room that had grown louder slowly
    /// trip at every look, holding a still phone's clip open to its ceiling, and raise another event once the watch was back. The
    /// calibrated baseline and `maxBaselineDrift` stand, so the bar moves no further than SECURITY.md says, and a sound above it
    /// still trips and holds a clip open.
    func rearmAndRebaseline() {
        hasTripped = false
    }

    private func evaluate() {
        // Invalidating a timer cannot cancel a main-actor tick already queued by it.
        // Reject that tick before currentLevel can restart the recorder during capture.
        guard meterTimer?.isValid == true else { return }
        let level = currentLevel()
        // While the microphone is down (a restart failed, or a call holds it),
        // its -160 dBFS reading is not silence. Feeding it to the rolling baseline sank the trip
        // bar by tens of dB, so the unchanged room tripped a false Sound event when the microphone
        // came back. Skip the tick: the warm-up, the baseline and the trace wait for real samples.
        // A recorder just restarted says it records before it has metered anything, and reads
        // its floor, -160 dBFS, "no data". That is not the room: no trip, no trace, no baseline, as for a microphone down.
        guard observeRecorderHealth(level: level) else { return }
        traceBuffer.append(level, at: steadyNow())

        // Warm-up: collect ambient samples without tripping, then set the baseline
        // to their MEDIAN. Using the median (not the latest sample) means a loud
        // transient during the window — a chair scrape as the owner walks away —
        // can't inflate the bar and suppress real trips right after arming.
        lastLevelWasForLearning = warmupSamples > 0
        if warmupSamples > 0 {
            warmupSamples -= 1
            warmupBuffer.append(level)
            if warmupSamples == 0 {
                // Clamp the warm-up baseline too, not just the steady-state one:
                // sustained noise across the ~1.5s window (which recurs on every siren
                // stand-down) must not set the trip bar past calibrated + drift, which is
                // the guarantee SECURITY.md makes. Without this the median is unbounded.
                let room = Self.median(warmupBuffer)
                if roomDB == nil { roomDB = room }
                rollingDB = Self.clampedRolling(room ?? baselineDB, baseline: baselineDB, maxDrift: maxBaselineDrift)
                warmupBuffer.removeAll()
            }
            return
        }

        let trips = level > rollingDB + marginDB, wasLatched = hasTripped
        if trips, !wasLatched {   // before the noise, which waits for the trip's photo and has its own event after it
            hasTripped = true
            onTrip?(.audio)
        }
        listenForANoise(trips: trips)
        guard !trips, !wasLatched else { return }

        // Slow rolling baseline (tracks gradual ambient changes only), clamped so a
        // deliberate noise ramp can't walk the trip bar up past calibrated + drift.
        rollingDB = Self.clampedRolling(rollingDB * 0.98 + level * 0.02,
                                        baseline: baselineDB, maxDrift: maxBaselineDrift)
    }

    /// Whether the room has a noise that persists, by the level that Sound follows. Its trips stay as they are.
    private func listenForANoise(trips: Bool) {
        guard let roomDB else { return }
        let now = uptime()
        if noise.isDue(rise: rollingDB - roomDB, trips: trips, at: now), onPersistentNoise?() == true { noise.heard(at: now) }
    }

    /// Samples the recorder's liveness on each watching tick. `currentLevel` has
    /// just rebuilt the recorder if a rebuild was due, so one still not recording is down.
    /// So is one that records and gives only silence: made anew each `silenceBeforeRestart`, and an outage
    /// as any other. Returns whether this tick's level is a real sample.
    private func observeRecorderHealth(level: Double) -> Bool {
        let recording = recorderIsRecording, hears = recording && Self.isSample(level)
        // On the uptime clock, as the restart backoff: on the calendar clock, a clock set back
        // delayed the outage report and one set forward brought it early.
        let now = uptime(), silence = hears ? healthTracker.downSince.map { now - $0 } : nil, gaps = healthTracker.gaps.number
        if let report = healthTracker.observe(recording: hears, at: now) { onHealthReport?(report) }
        if let silence {
            Log.engine.notice("Sound heard nothing for \(silence, format: .fixed(precision: 1)) s; a short gap: \(self.healthTracker.gaps.number > gaps)")
        }
        if hears || !recording {
            silentSince = nil   // one that does not record at all is `currentLevel`'s to make anew
        } else if let since = silentSince, now - since >= silenceBeforeRestart {
            silentSince = now
            restartRecorder()
        } else if silentSince == nil {
            silentSince = now
        }
        return hears
    }

    /// Whether the metering recorder is running, so that the level just read came from the room.
    private var recorderIsRecording: Bool {
        #if DEBUG
        if let recordingForTesting { return recordingForTesting() }
        #endif
        return recorder?.isRecording == true
    }

    /// Pure: whether a reading is the room's, not the recorder's floor (−160 dBFS, which it reads with no data).
    nonisolated static func isSample(_ level: Double) -> Bool { level > -160 }

    /// Pure: the next rolling baseline, capped at `baseline + maxDrift` (unit-tested).
    nonisolated static func clampedRolling(_ proposed: Double, baseline: Double, maxDrift: Double) -> Double {
        min(proposed, baseline + maxDrift)
    }

    func recentTrace() -> [Double] { traceBuffer.recent(at: steadyNow()) }

    /// The learned ambient baseline (dBFS), at its ceiling in a louder room.
    var calibratedBaselineDB: Double { baselineDB }
    /// The room as it was measured (dBFS), however loud: what the Calibrated card says.
    var calibratedRoomDB: Double { roomDB ?? baselineDB }

    /// Beside "Microphone unavailable" when the permission is fine, on the Calibrated card and in Test Sensors.
    nonisolated static let didNotStart = "allowed, but didn't start"
    /// In place of a level nobody measured, where the calibration got no sound at all: on the card after it, and on Test Sensors' row until
    /// the first real level.
    nonisolated static let heardNothing = "Microphone heard nothing"

    func liveReading() -> SensorReading? {
        guard healthy else {
            return SensorReading(value: "Mic unavailable",
                                 detail: allowed ? Self.didNotStart : "check microphone permission", level: 0, hot: false)
        }
        if calibrationHeardNothing, traceBuffer.isEmpty {
            return SensorReading(value: Self.heardNothing, detail: "", level: 0, hot: false)
        }
        guard let level = recentTrace().last else { return nil }
        let threshold = rollingDB + marginDB
        return SensorReading(
            value: String(format: "%.0f dBFS", level),
            detail: String(format: "trips above %.0f dBFS", threshold),
            level: min(max((level + 70) / 70, 0), 1),   // map -70…0 dBFS to 0…1
            hot: level > threshold && !lastLevelWasForLearning)
    }

    /// Median of a sample set (nil if empty). Used to pick a robust warm-up
    /// baseline that ignores a single loud outlier. `nonisolated` (it's pure) so
    /// tests can call it off the main actor.
    nonisolated static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}

/// Pure (unit-tested): turns the Sound recorder's liveness, sampled on each tick of
/// a live watch, into one `unavailable` report per outage and a `restored` report when the recorder
/// works again. An outage is a recorder that worked earlier this watch, in calibration or live, and
/// has then been down for `threshold` seconds in a row; one that never worked (no microphone
/// permission) is shown as "Mic unavailable" before go-live and is not reported. Planned pauses (a clip recording audio, the
/// siren) restart the clock. At most `maxOutagesPerWatch` outages are reported, so a flapping
/// microphone cannot fill the status history, and the last one's recovery is not reported: the log
/// errs toward "unavailable". Those that end sooner are added up, and told once a watch (`ShortGaps`).
struct SoundHealthTracker: Equatable, Sendable {
    /// `unavailableRepeatedly`: more than once, each time for less than `threshold`, and as long as that in all.
    /// `outageThatIsOver`: as long as `threshold`, and heard again before a reading could tell of it.
    enum Report: Equatable, Sendable { case unavailable, restored, unavailableRepeatedly, outageThatIsOver }

    static let threshold: TimeInterval = 30
    static let maxOutagesPerWatch = 3
    /// A recorder that was just started gives only its floor for a moment, and Malinois's own photos and clips can bring that about, with a pause of its own or
    /// without one. So a silence is a gap once it lasts this long.
    static let shortestGap: TimeInterval = 2

    private(set) var hasRecorded = false
    private(set) var downSince: TimeInterval?
    private(set) var reportedDown = false
    private(set) var outagesReported = 0
    private(set) var gaps = ShortGaps()
    /// The arm's entry says that Sound got no readings (`ArmFacts`): the first real one after it is told as an outage's end is.
    private var owesTheFirstReading = false

    /// `now` is an uptime reading, in seconds.
    mutating func observe(recording: Bool, at now: TimeInterval) -> Report? {
        if recording {
            let silence = downSince.map { now - $0 }
            (hasRecorded, downSince) = (true, nil)
            let owed = owesTheFirstReading
            owesTheFirstReading = false
            if reportedDown {
                reportedDown = false
                return outagesReported < Self.maxOutagesPerWatch ? .restored : nil
            }
            if let silence, silence >= Self.threshold, outagesReported < Self.maxOutagesPerWatch {
                outagesReported += 1
                return outagesReported < Self.maxOutagesPerWatch ? .outageThatIsOver : .unavailable
            }
            guard let silence, silence < Self.threshold, silence >= Self.shortestGap else { return owed ? .restored : nil }
            return gaps.end(after: silence) ? .unavailableRepeatedly : owed ? .restored : nil
        }
        guard hasRecorded, !reportedDown else { return nil }
        guard let since = downSince else { downSince = now; return nil }
        guard now - since >= Self.threshold, outagesReported < Self.maxOutagesPerWatch else { return nil }
        reportedDown = true
        outagesReported += 1
        return .unavailable
    }

    /// The recorder was seen recording during calibration, whether or not its reading was the room's yet:
    /// the review shows it working, so a failure from here is an outage, even before the armed session's first
    /// live reading.
    mutating func noteCalibrationSample() { hasRecorded = true }

    /// The calibration ended without one real reading.
    mutating func noteASilentCalibration() { owesTheFirstReading = true }

    /// A planned pause: the outage clock restarts when metering resumes, and a gap under way is dropped.
    mutating func pause() { downSince = nil }

    /// A new watch.
    mutating func reset() { self = SoundHealthTracker() }
}
