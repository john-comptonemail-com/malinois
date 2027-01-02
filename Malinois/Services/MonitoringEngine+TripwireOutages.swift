//
//  MonitoringEngine+TripwireOutages.swift
//  Malinois
//
//  When a tripwire stops and starts again. Sound's
//  outage rule for Motion and Vision: an entry when an outage opens and one when it ends, with its length; at most three
//  of each per armed session, the third's end not written; the disarm ends nothing; the app's time away is left out of a
//  length, from the time the outage is dated back to. Since 1.17 a camera that was asked for and did not start is Vision's
//  outage too, and since 1.18 one that runs and gives Vision no picture. What Vision's state is, and what follows what,
//  is in `VisionWatch`; here is what the engine tells it, and what it writes of its answers.
//

import Foundation

/// Pure (unit-tested): one tripwire's outages in an armed session, by Sound's rule. Times
/// are readings of one uptime clock, in seconds. The app's time away runs on an away clock, the total of its spells away
/// in the armed session: an outage takes the clock's reading at the time it is dated back to (Vision's stop, the first
/// counted missed beat, a stall's last real reading) and leaves out all the clock ran from then to its end, the time
/// before its opening included.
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

/// Pure (unit-tested): how often in an armed session a tripwire was out for less time than an outage takes to be told, and for how long in all.
struct ShortGaps: Equatable, Sendable {
    private(set) var number = 0
    private var seconds: TimeInterval = 0
    private var isTold = false

    /// One more ends, after so many seconds: true when an entry is to say it, once in the armed session, from the second gap on, with as much in all as one outage.
    mutating func end(after length: TimeInterval) -> Bool {
        number += 1
        seconds += max(0, length)
        guard !isTold, number > 1, seconds >= SoundHealthTracker.threshold else { return false }
        isTold = true
        return true
    }
}

/// Motion's and Vision's outages in the live armed session, bundled in one stored
/// property of the engine.
struct TripwireOutages {
    /// The live armed session these belong to: another, or none, starts them afresh.
    var session: UUID?
    var motion = OutageTracker()
    /// Motion's stall since its last reading, an outage or past the cap: its start, the away clock then, and whether the log says that
    /// the restarts did not bring the readings back.
    var motionStall: (since: TimeInterval, awayAtStart: TimeInterval, notBackSaid: Bool)?
    /// Whether it said so of a stall past the cap: once in the armed session.
    var motionNotBackSaidPastTheCap = false
    /// Since when Vision's next picture is expected, and its outages.
    var vision = VisionWatch()
    /// The timer for that wait.
    var visionTimer: Timer?
    /// Whether the app is away from the screen.
    var appAway = false
}

extension MonitoringEngine {
    /// The uptime clock outages are timed on, which no setting moves and which stops while the phone sleeps: the cloud
    /// coordinator's, which times iCloud's outage on it too.
    func outageNow() -> TimeInterval { cloudCoordinator.outageNow() }

    /// Whether an outage may open or end now: a live armed session with its sensors running, the "Calibrated" card
    /// included. The outages start afresh in each armed session, so a timer or callback from an earlier one changes
    /// nothing.
    private func outagesCount() -> Bool {
        guard let session = liveArmedSession, isLive else { return false }
        if outages.session != session {
            outages.visionTimer?.invalidate()
            let away = outages.appAway
            outages = TripwireOutages(session: session, vision: VisionWatch(isAway: away), appAway: away)
        }
        return true
    }

    // MARK: Motion

    /// A stall the monitor has answered by restarting its stream, the stream quiet for `quietFor`: since its
    /// last real reading, or the start of monitoring or of the resume. Every stall goes to the system log; the first of an
    /// outage opens it, with an entry in the owner's log while fewer than three have opened. A later one, once the stall is
    /// as old as Sound's outage before it is told, says that the restarts did not bring the readings back, once an outage, and once more
    /// in the armed session past the three: the first entry's last word is "restarted". Like the Sound and heat
    /// records, it rides the silent audit type: never a siren or a cross-device alert, since a stall comes from iOS.
    func handleMotionStall(count: Int, quietFor: TimeInterval = 0) {
        Log.engine.warning("Motion stream stalled while watching (#\(count)); restarted")
        guard outagesCount() else { return }
        // The away clock read back at the last real reading is exact: the quiet time runs from the resume at the latest.
        let now = outageNow(), since = now - quietFor
        guard let stall = outages.motionStall else {
            let away = outages.motion.awayClock(at: since)
            outages.motionStall = (since, away, false)
            if outages.motion.open(since: since, awayAtSince: away) { logStateChange(.fixed(.motionStalled)) }
            return
        }
        let away = outages.motion.awayClock(at: now) - stall.awayAtStart
        guard !stall.notBackSaid, now - stall.since - away >= SoundHealthTracker.threshold else { return }
        outages.motionStall?.notBackSaid = true
        if !outages.motion.isOpen {   // past the cap
            guard !outages.motionNotBackSaidPastTheCap else { return }
            outages.motionNotBackSaidPastTheCap = true
        }
        logStateChange(.fixed(.motionNotBack))
    }

    /// The first real reading after a stall: the outage ends, with the gap from the last real reading before it.
    func handleMotionReadingsBack() {
        guard outagesCount() else { return }
        outages.motionStall = nil
        guard let length = outages.motion.end(at: outageNow()) else { return }
        logStateChange(.outageEnded(.motion, seconds: Int(length.rounded())))
    }

    // MARK: Vision

    /// Tells Vision's watch what happened, writes what it answers, and sees that a timer runs while a picture is expected. It is set anew for whatever can begin a wait,
    /// and not for each picture.
    private func visionHas(_ what: VisionWatch.Happening, at time: TimeInterval? = nil) {
        guard outagesCount(), !dryRunActive else { return }
        write(outages.vision.happens(what, at: time ?? outageNow()))
        if ![.look, .picture, .comparison].contains(what) {
            setVisionsTimer(within: timing.tripwireOutageThreshold)   // the same 30 seconds, and shorter in a test
        } else if outages.visionTimer == nil {
            setVisionsTimer()
        }
    }

    /// The timer for the wait under way. As it fires, that wait's time is over; where a picture has begun another since, it is set again for what is left of that one.
    private func setVisionsTimer(within longest: TimeInterval = .infinity) {
        outages.visionTimer?.invalidate()
        outages.visionTimer = nil
        guard let wait = outages.vision.wait, let left = outages.vision.timeLeft(at: outageNow()) else { return }
        outages.visionTimer = Timer.commonMode(interval: min(left, longest), repeats: false) { [weak self] in
            guard let self, outagesCount() else { return }
            write(outages.vision.timeIsUp(of: wait))
            setVisionsTimer()
        }
    }

    private func write(_ said: [VisionWatch.Said]) {
        for one in said {
            switch one {
            case .unavailable(let cause): logStateChange(.fixed(cause.entry))
            case .watchesAgain(let length): logStateChange(.outageEnded(.vision, seconds: Int(length.rounded())))
            case .unavailableMoreThanOnce: logStateChange(.fixed(.visionUnavailableRepeatedly))
            case .shortStop(let cause, let length, let isAddedUp):
                Log.engine.notice("Vision saw nothing for \(length, format: .fixed(precision: 1)) s (\(cause.entry.rawValue, privacy: .public)); added up: \(isAddedUp)")
            }
        }
    }

    private var visionNeedsTheCamera: Bool { visionTapWanted && cameraShouldBeWarm && camera.videoPermission == .authorized }

    /// The camera handed Vision a picture, whatever Vision makes of it: it leaves pictures out on purpose, around a photo's light and while the lens changes, and a
    /// camera that gives those is not one without pictures. One that still comes after the change to battery is none.
    func handleVisionPicture(takenAt: TimeInterval? = nil) {
        if cameraShouldBeWarm { visionHas(.picture, at: takenAt) }
    }

    /// Vision compared a picture. It counts with the camera warm under the engine's own policy and its frame tap up.
    func handleVisionFrameEvaluated(takenAt: TimeInterval? = nil) {
        guard cameraShouldBeWarm, camera.visionTapActive == true else { return }
        visionHas(.comparison, at: takenAt)
    }

    /// The check every five minutes, and the disarm: a camera that gives no pictures any more.
    func lookAtVisionsPictures() { visionHas(.look) }

    /// The engine asks for the camera, or a photo or clip whose time ran out still has it (`.captureKeepsTheCamera`). A start that fails in any way, or never answers, is
    /// Vision's outage. Not for a refused camera, which the arming screen has said, nor while a capture has it, whose release decides.
    func noteVisionAwaitsTheCamera(_ what: VisionWatch.Happening = .cameraIsAskedFor) {
        guard visionNeedsTheCamera, what == .captureKeepsTheCamera || !capturePipeline.isBusy else { return }
        visionHas(what)
    }

    /// The camera asked for runs.
    func noteVisionsCameraRuns() {
        if visionNeedsTheCamera { visionHas(.cameraRuns) }
    }

    /// A photo or clip takes the camera, and lets it go: from there on the next picture is expected, whether or not the camera is asked for again.
    func captureTakesTheCamera() { visionHas(.captureTakesTheCamera) }
    /// Where Vision doesn't need the camera, the decision about it that follows says what that means (`noteVisionStopped`).
    func noteThatACaptureLetTheCameraGo() { visionHas(.captureLetsTheCameraGo(isNeeded: visionNeedsTheCamera)) }

    /// The engine stood the camera down on battery under Auto, or iOS took it with Malinois in front. Only once Vision has compared a picture in this armed session,
    /// where it was to watch as the countdown began, or, for iOS, where a picture is expected.
    func noteVisionStopped(_ cause: VisionWatch.Cause) {
        guard outagesCount() else { return }
        let wasToWatch = outages.vision.hasCompared || visionToWatchAtTheCountdown
        if cause == .interrupted {
            if wasToWatch || outages.vision.wait != nil { visionHas(.iOSTakesTheCamera) }
        } else {
            visionHas(wasToWatch && settings.cameraReadiness == .auto && !cameraShouldBeWarm ? .changeToBattery : .needsNoCamera)
        }
    }

    // MARK: The app away

    /// The app left the screen with an armed session: the outages' away clocks run, and Vision's timer waits for the return.
    func noteOutagesAppLeft() {
        _ = outagesCount()
        outages.appAway = true
        let now = outageNow()
        outages.motion.appLeft(at: now)
        visionHas(.malinoisLeaves)
        cloudCoordinator.noteAppLeft(at: now)
    }

    /// The app is back on screen: the away clocks stop, and Vision's wait goes on with what is left of it.
    func noteOutagesAppReturned() {
        guard outages.appAway else { return }
        outages.appAway = false
        let now = outageNow()
        outages.motion.appReturned(at: now)
        cloudCoordinator.noteAppReturned(at: now)
        visionHas(.malinoisIsBack)
    }
}
