//
//  MonitoringEngine+TripwireOutages.swift
//  Malinois
//
//  BACKLOG 265's group 3, part 4 (docs/design/owner-told.md, section 4): when a tripwire stops and starts again. Sound's
//  outage rule for Motion and Vision: an entry when an outage opens and one when it ends, with its length; at most three
//  of each per armed session, the third's end not written; the disarm ends nothing; the app's time away is left out of a
//  length, from the time the outage is dated back to (the end look's -4), and a threshold not yet run starts again on the
//  return. Since 1.17 a camera that was asked for and did not start is Vision's outage too (BACKLOG 290).
//

import Foundation

/// Pure (unit-tested; BACKLOG 265's group 3, part 4): one tripwire's outages in an armed session, by Sound's rule. Times
/// are readings of one uptime clock, in seconds. The app's time away runs on an away clock, the total of its spells away
/// in the armed session: an outage takes the clock's reading at the time it is dated back to (Vision's stop, the first
/// counted missed beat, a stall's last real reading) and leaves out all the clock ran from then to its end, the time
/// before its opening included (the end look's -4).
struct OutageTracker: Equatable, Sendable {
    /// At most this many outages of a tripwire are written per armed session, counted by openings.
    static let maxOutages = 3

    /// How many outages have opened in this armed session.
    private(set) var openings = 0
    /// When the open outage began; nil while none is open.
    private(set) var openedAt: TimeInterval?
    /// The away clock's reading when the open outage began.
    private var awayAtStart: TimeInterval = 0
    /// The app's time away in this armed session, spells already over.
    private var awayDone: TimeInterval = 0
    /// When the app left the screen; nil while it is on screen.
    private var awaySince: TimeInterval?

    /// Whether an outage is open.
    var isOpen: Bool { openedAt != nil }

    /// The away clock at `time`: the app's time away in this armed session, the spells over and the one under way up to
    /// `time`. Taken at a stop or a send, it dates the time away an outage leaves out from then; read later for an
    /// earlier time, it is exact back to the app's last return.
    func awayClock(at time: TimeInterval) -> TimeInterval {
        awayDone + (awaySince.map { max(0, time - $0) } ?? 0)
    }

    /// An outage opens, timed from `since`, with the away clock's reading then (`awayAtSince`): true when its entry is to
    /// be written. One already open is the same outage, and past `maxOutages` openings nothing opens.
    mutating func open(since: TimeInterval, awayAtSince: TimeInterval) -> Bool {
        guard openedAt == nil, openings < Self.maxOutages else { return false }
        openings += 1
        openedAt = since
        awayAtStart = awayAtSince
        return true
    }

    /// The open outage ends at `now`: its length, all the away clock ran from its start left out (to `awayAtEnd`, the
    /// clock's reading at `now` taken earlier, as at a beat's send; else read now); nil when none is open or its end is
    /// not written (the last outage's: the log errs toward "unavailable").
    mutating func end(at now: TimeInterval, awayAtEnd: TimeInterval? = nil) -> TimeInterval? {
        guard let start = openedAt else { return nil }
        let away = (awayAtEnd ?? awayClock(at: now)) - awayAtStart
        openedAt = nil
        guard openings < Self.maxOutages else { return nil }
        return max(0, now - start - away)
    }

    /// The app left the screen at `now`: the away clock runs.
    mutating func appLeft(at now: TimeInterval) {
        guard awaySince == nil else { return }
        awaySince = now
    }

    /// The app is back at `now`: the away clock stops, the spell added to it.
    mutating func appReturned(at now: TimeInterval) {
        guard let left = awaySince else { return }
        awaySince = nil
        awayDone += max(0, now - left)
    }
}

/// Motion's and Vision's outages in the live armed session (BACKLOG 265's group 3, part 4), bundled in one stored
/// property of the engine.
struct TripwireOutages {
    /// What stopped Vision, as its entry names it.
    enum VisionStop: String {
        case stoodDown = "visionStoodDown", interrupted = "visionInterrupted", notStarted = "visionNotStarted"
        case captureStuck = "visionCaptureStuck"
    }

    /// The live armed session these belong to: another, or none, starts them afresh.
    var session: UUID?
    var motion = OutageTracker()
    /// Motion's stall since its last reading, an outage or past the cap: its start, the away clock then, and whether the log says that
    /// the restarts did not bring the readings back (full-181).
    var motionStall: (since: TimeInterval, awayAtStart: TimeInterval, notBackSaid: Bool)?
    /// Whether it said so of a stall past the cap: once in the armed session.
    var motionNotBackSaidPastTheCap = false
    var vision = OutageTracker()
    /// Whether Vision has evaluated a frame in this armed session, with the camera warm under the engine's policy.
    var visionRan = false
    /// Vision's stop, from the stand-down, iOS's interruption or the request for a camera that has not run yet, until a
    /// frame is evaluated again: what stopped it, when, the away clock then (the end look's -4), and whether its threshold
    /// has passed (an outage, written or past the cap).
    var visionStop: (kind: VisionStop, since: TimeInterval, awayAtStop: TimeInterval, opened: Bool)?
    /// Whether the camera has been asked for and has not run yet, or a photo or clip whose time ran out still has it, the
    /// threshold still to pass (BACKLOG 290).
    var awaitsTheCamera: Bool { visionStop.map { [.notStarted, .captureStuck].contains($0.kind) && !$0.opened } ?? false }
    /// The threshold's timer, for a stop not yet an outage.
    var visionThreshold: Timer?
    /// Whether the app is away from the screen.
    var appAway = false
}

extension MonitoringEngine {
    /// The uptime clock outages are timed on, which no setting moves and which stops while the phone sleeps: the cloud
    /// coordinator's, which times iCloud's outage on it too (part 5(b)).
    func outageNow() -> TimeInterval { cloudCoordinator.outageNow() }

    /// Whether an outage may open or end now: a live armed session with its sensors running, the "Calibrated" card
    /// included. The outages start afresh in each armed session, so a timer or callback from an earlier one changes
    /// nothing (-15).
    private func outagesCount() -> Bool {
        guard let session = liveArmedSession, isLive else { return false }
        if outages.session != session {
            outages.visionThreshold?.invalidate()
            let away = outages.appAway
            outages = TripwireOutages(session: session)
            outages.appAway = away
        }
        return true
    }

    // MARK: Motion

    /// A stall the monitor has answered by restarting its stream (BACKLOG 5), the stream quiet for `quietFor`: since its
    /// last real reading, or the start of monitoring or of the resume. Every stall goes to the system log; the first of an
    /// outage opens it, with an entry in the owner's log while fewer than three have opened. A later one, once the stall is
    /// as old as Sound's outage before it is told, says that the restarts did not bring the readings back, once an outage, and once more
    /// in the armed session past the three: the first entry's last word is "restarted" (full-181; BACKLOG 290). Like the Sound and heat
    /// records, it rides the silent audit type: never a siren or a cross-device alert, since a stall comes from iOS.
    func handleMotionStall(count: Int, quietFor: TimeInterval = 0) {
        Log.engine.warning("Motion stream stalled while watching (#\(count)); restarted")
        guard outagesCount() else { return }
        // The away clock read back at the last real reading is exact: the quiet time runs from the resume at the latest.
        let now = outageNow(), since = now - quietFor
        guard let stall = outages.motionStall else {
            let away = outages.motion.awayClock(at: since)
            outages.motionStall = (since, away, false)
            if outages.motion.open(since: since, awayAtSince: away) { logStateChange("motionStalled") }
            return
        }
        let away = outages.motion.awayClock(at: now) - stall.awayAtStart
        guard !stall.notBackSaid, now - stall.since - away >= SoundHealthTracker.threshold else { return }
        outages.motionStall?.notBackSaid = true
        if !outages.motion.isOpen {   // past the cap
            guard !outages.motionNotBackSaidPastTheCap else { return }
            outages.motionNotBackSaidPastTheCap = true
        }
        logStateChange(Event.motionNotBackKind)
    }

    /// The first real reading after a stall: the outage ends, with the gap from the last real reading before it.
    func handleMotionReadingsBack() {
        guard outagesCount() else { return }
        outages.motionStall = nil
        guard let length = outages.motion.end(at: outageNow()) else { return }
        logStateChange(Event.outageEndKind(.motion, seconds: Int(length.rounded())))
    }

    // MARK: Vision

    /// A frame Vision evaluated. It counts with the camera warm under the engine's own policy and its frame tap up, in the
    /// live armed session, not Test Sensors: Vision runs, and a stop ends. A stop shorter than the threshold writes
    /// nothing; an outage's end is written with its length from the stop. A frame the camera handed over before the stop, evaluated
    /// after it, ends nothing (full-191; BACKLOG 290).
    func handleVisionFrameEvaluated(takenAt: TimeInterval? = nil) {
        guard outagesCount(), !dryRunActive, cameraShouldBeWarm, camera.visionTapActive == true else { return }
        outages.visionRan = true
        guard let stop = outages.visionStop, (takenAt ?? outageNow()) >= stop.since else { return }
        outages.visionStop = nil
        outages.visionThreshold?.invalidate()
        outages.visionThreshold = nil
        guard stop.opened, let length = outages.vision.end(at: outageNow()) else { return }
        logStateChange(Event.outageEndKind(.vision, seconds: Int(length.rounded())))
    }

    /// Vision stopped: the engine stood the camera down on battery under Auto, or iOS interrupted it with Malinois in
    /// front. Only once Vision has run in this armed session, or where it was to watch as the countdown began (full-9 for a
    /// stand-down; 1.17's review by Mythos, finding 5, for an interruption); a stop while one is pending or open is the same outage. A
    /// camera asked for and not up yet gives way: iOS's interruption says why, and a stand-down ends the request.
    func noteVisionStopped(_ kind: TripwireOutages.VisionStop) {
        guard outagesCount(), !dryRunActive else { return }
        if outages.awaitsTheCamera {
            if kind == .interrupted {
                if !outages.appAway { outages.visionStop?.kind = .interrupted }   // away: the suspension's own
                return
            }
            endTheWaitForTheCamera()
        }
        guard outages.visionRan || visionToWatchAtTheCountdown, outages.visionStop == nil else { return }
        if kind == .stoodDown {
            guard settings.cameraReadiness == .auto, !cameraShouldBeWarm else { return }   // on battery under Auto
        } else if outages.appAway {
            return
        }
        let now = outageNow()
        outages.visionStop = (kind, now, outages.vision.awayClock(at: now), false)
        startVisionThreshold()
    }

    /// The engine asks for the camera (BACKLOG 290): where Vision should be watching, a stop begins, whether Vision has run
    /// in this armed session or not, and ends when the camera runs. So a start that fails in any way, or never answers, is
    /// Vision's outage once the threshold passes. Not for a refused camera, which the arming screen has said.
    /// `.captureStuck`: a photo or clip whose time ran out still has the camera, as its time runs out or as the camera is next asked for;
    /// it gives its cause to an earlier request, which cannot be answered before the camera is free, and whose threshold runs on.
    func noteVisionAwaitsTheCamera(_ kind: TripwireOutages.VisionStop = .notStarted) {
        guard outagesCount(), !dryRunActive, visionTapWanted, cameraShouldBeWarm,
              camera.videoPermission == .authorized else { return }
        if kind == .captureStuck, outages.awaitsTheCamera { outages.visionStop?.kind = .captureStuck }
        guard outages.visionStop == nil else { return }
        let now = outageNow()
        outages.visionStop = (kind, now, outages.vision.awayClock(at: now), false)
        if !outages.appAway { startVisionThreshold() }   // away: it starts on the return
    }

    /// The camera asked for runs, or is asked for no more, or the capture that kept it let it go: with its threshold still to pass,
    /// nothing is written.
    func endTheWaitForTheCamera() {
        guard outages.awaitsTheCamera else { return }
        outages.visionStop = nil
        outages.visionThreshold?.invalidate()
        outages.visionThreshold = nil
    }

    /// The threshold's timer, carrying the armed session it began in.
    private func startVisionThreshold() {
        outages.visionThreshold?.invalidate()
        let session = outages.session
        outages.visionThreshold = Timer.commonMode(interval: timing.tripwireOutageThreshold, repeats: false) { [weak self] in
            self?.visionThresholdPassed(session: session)
        }
    }

    /// No frame evaluated for the threshold from the stop: the outage opens, with its entry while fewer than three have.
    private func visionThresholdPassed(session: UUID?) {
        guard outagesCount(), outages.session == session, let stop = outages.visionStop, !stop.opened else { return }
        outages.visionThreshold = nil
        // A photo or clip has the camera: its release decides, and asks for it again.
        if stop.kind == .notStarted, capturePipeline.isBusy { return endTheWaitForTheCamera() }
        outages.visionStop?.opened = true
        guard outages.vision.open(since: stop.since, awayAtSince: stop.awayAtStop) else { return }
        logStateChange(stop.kind.rawValue)
    }

    // MARK: The app away

    /// The app left the screen with an armed session: the outages' away clocks run, and Vision's threshold not yet run
    /// starts again on the return (-37).
    func noteOutagesAppLeft() {
        _ = outagesCount()
        outages.appAway = true
        let now = outageNow()
        outages.motion.appLeft(at: now)
        outages.vision.appLeft(at: now)
        outages.visionThreshold?.invalidate()
        outages.visionThreshold = nil
        cloudCoordinator.noteAppLeft(at: now)
    }

    /// The app is back on screen: the away clocks stop, and Vision's threshold not yet run starts again from now.
    func noteOutagesAppReturned() {
        guard outages.appAway else { return }
        outages.appAway = false
        let now = outageNow()
        outages.motion.appReturned(at: now)
        outages.vision.appReturned(at: now)
        cloudCoordinator.noteAppReturned(at: now)
        guard outagesCount(), let stop = outages.visionStop, !stop.opened else { return }
        startVisionThreshold()
    }
}
