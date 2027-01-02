//
//  VisionWatch.swift
//  Malinois
//
//  Since when Vision's next picture is expected in an armed session, and what is to blame if none comes. One value, without a camera and without an engine, so that a
//  test goes through every order of what can happen (`Item290PicturesOrderTests`). The engine tells it what happens, and writes what it answers
//  (`MonitoringEngine+TripwireOutages.swift`).
//
//  **One silence has one beginning and one deadline.** It begins with the last picture, or with what first had one expected, such as the end of Malinois's own photo or clip.
//  Once 30 seconds of it on the screen have passed, whatever happens next tells of the outage, the timer among it. What comes in between begins no new one: it names the
//  cause where pictures still came until then, and else the silence goes on with the cause that it had.
//
//  | What happens (first, always: is the time over? then "out") | Paused | Expected | Out |
//  |---|---|---|---|
//  | The camera is asked for, and no photo or clip has it | expected: "did not start" | "no pictures" becomes "did not start" | stays |
//  | It runs, and none has it | expected: "no pictures" | "did not start" becomes "no pictures" | stays |
//  | A picture (1) | stays | from it on; the time before it can be a short stop. "Did not start" stays the cause, and after "still in use" nothing changes | stays |
//  | Vision compares one (1) | stays | "did not start" becomes "no pictures": the camera works | expected from it on, and the outage's end |
//  | iOS takes it on the screen, or the change to battery | expected: that cause | that cause, up to five seconds after the last picture; later it goes on as it is | stays |
//  | A photo or clip takes it | stays | paused, but not after iOS or the change to battery | stays |
//  | Its time runs out, and it keeps it | expected: "still in use" | goes on | stays |
//  | It lets it go | expected: "no pictures", if Vision needs it | "still in use" becomes "no pictures"; paused if Vision doesn't need it | stays |
//  | Vision needs it no more | stays | paused | stays |
//
//  (1) While a photo or clip has the camera: paused, in place of "expected from it on". Its end begins the next wait.
//
//  A picture taken before iOS or the charger took the camera last, or before the last return to the screen, says nothing. Off the screen nothing is told and no time passes.
//

import Foundation

struct VisionWatch: Equatable, Sendable {
    /// What keeps the pictures away, as the entry names it.
    enum Cause: Equatable, Sendable, CaseIterable {
        case stoodDown, interrupted, notStarted, captureStuck, noPictures

        var entry: StatusKind.Fixed {
            switch self {
            case .stoodDown: .visionStoodDown
            case .interrupted: .visionInterrupted
            case .notStarted: .visionNotStarted
            case .captureStuck: .visionCaptureStuck
            case .noPictures: .visionNoPictures
            }
        }

        fileprivate var isFromOutside: Bool { self == .stoodDown || self == .interrupted }
    }

    struct Wait: Equatable, Sendable {
        let cause: Cause
        /// The last picture's time, or that of what began the wait; and the away clock then, which can't be read back once Malinois has been away since.
        let since: TimeInterval, away: TimeInterval
        /// Whether a short one is added up with others: one that a picture, iOS or the charger began, and not one that Malinois's own start or capture did.
        let isAddedUp: Bool
    }

    enum State: Equatable, Sendable {
        /// None is expected: a photo or clip has the camera, or Vision needs none.
        case paused
        case expected(Wait)
        /// The outage is told, or past the last that is, until Vision compares a picture again.
        case out(Wait)
    }

    enum Happening: Equatable, Sendable {
        /// Nothing did: somebody asks.
        case look
        case cameraIsAskedFor, cameraRuns, picture, comparison
        case iOSTakesTheCamera, changeToBattery, needsNoCamera
        case captureTakesTheCamera, captureKeepsTheCamera, captureLetsTheCameraGo(isNeeded: Bool)
        case malinoisLeaves, malinoisIsBack
    }

    /// What is to be written: the owner's entries, and for the iPhone's own system log each time without pictures that ended before it was an outage.
    enum Said: Equatable, Sendable {
        case unavailable(Cause), watchesAgain(after: TimeInterval), unavailableMoreThanOnce
        case shortStop(Cause, TimeInterval, isAddedUp: Bool)
    }

    private(set) var state = State.paused
    /// Whether Vision has compared a picture in this armed session, with the camera warm under the engine's policy.
    private(set) var hasCompared = false
    private(set) var outages = OutageTracker()
    private var shortStops = ShortGaps()
    private var isAway: Bool
    /// A picture taken before this, and still on its way, says nothing: the last return, and the last time iOS or the charger took the camera.
    private var noneBefore = -TimeInterval.infinity
    /// Whether a photo or clip of this armed session has the camera.
    private var isCaptured = false
    /// The time without a picture that is told, as Sound's.
    static let threshold = SoundHealthTracker.threshold

    init(isAway: Bool = false) { self.isAway = isAway }

    /// The wait under way, told or not.
    var wait: Wait? {
        switch state {
        case .paused: nil
        case .expected(let wait), .out(let wait): wait
        }
    }

    /// Whether Vision sees nothing now, for a record's readings: not between the camera's start and its first picture, which follows each photo.
    func isOut(at now: TimeInterval) -> Bool {
        switch state {
        case .paused: false
        case .expected(let wait): wait.cause != .noPictures || time(of: wait, to: now) >= Self.threshold
        case .out: true
        }
    }

    /// How much is left of the time that the next picture has, for the timer; nil while none is expected, it is told, or Malinois is off the screen.
    func timeLeft(at now: TimeInterval) -> TimeInterval? {
        guard case .expected(let wait) = state, !isAway else { return nil }
        return max(0, Self.threshold - time(of: wait, to: now))
    }

    /// The timer that was set for this wait has run out: its time is over, unless a picture or something else has begun another.
    mutating func timeIsUp(of wait: Wait) -> [Said] { state == .expected(wait) && !isAway ? tell(wait) : [] }

    mutating func happens(_ what: Happening, at now: TimeInterval) -> [Said] {
        switch what {
        case .malinoisLeaves:
            outages.appLeft(at: now)
            isAway = true
            return []
        case .malinoisIsBack:
            outages.appReturned(at: now)
            (isAway, noneBefore) = (false, now)
        case .captureTakesTheCamera, .captureKeepsTheCamera: isCaptured = true
        case .captureLetsTheCameraGo: isCaptured = false
        case .picture, .comparison:
            if isAway || now < max(noneBefore, wait?.since ?? now) { return [] }
        default: break
        }
        var said: [Said] = []
        if case .expected(let wait) = state, !isAway, time(of: wait, to: now) >= Self.threshold { said = tell(wait) }
        return said + changes(what, now)
    }

    // MARK: - The table

    private mutating func changes(_ what: Happening, _ now: TimeInterval) -> [Said] {
        switch (what, state) {
        case (.cameraIsAskedFor, .paused) where !isCaptured: begin(.notStarted, now)
        case (.cameraIsAskedFor, .expected(let wait)) where wait.cause == .noPictures: blame(.notStarted, wait, isAddedUp: wait.isAddedUp && isLong(wait, now))
        case (.cameraRuns, .paused) where !isCaptured, (.captureLetsTheCameraGo(isNeeded: true), .paused): begin(.noPictures, now)
        case (.cameraRuns, .expected(let wait)) where wait.cause == .notStarted,
             (.captureLetsTheCameraGo(isNeeded: true), .expected(let wait)) where wait.cause == .captureStuck: blame(.noPictures, wait)
        case (.picture, .expected(let wait)) where wait.cause != .captureStuck:
            // It can be of the camera's last start: a request stands until Vision compares one.
            if wait.cause == .notStarted { begin(.notStarted, now) } else { afterAPicture(now) }
            return ends(wait, now)
        case (.comparison, _):
            hasCompared = true
            if case .expected(let wait) = state, wait.cause == .notStarted { afterAPicture(now) }
            guard case .out = state else { break }
            afterAPicture(now)
            return outages.end(at: now).map { [.watchesAgain(after: $0)] } ?? []
        case (.iOSTakesTheCamera, _) where !isAway: comesFromOutside(.interrupted, now)
        case (.changeToBattery, _): comesFromOutside(.stoodDown, now)
        case (.captureTakesTheCamera, .expected(let wait)) where !wait.cause.isFromOutside,
             (.captureLetsTheCameraGo(isNeeded: false), .expected(let wait)) where wait.cause == .captureStuck, (.needsNoCamera, .expected(let wait)):
            state = .paused
            return ends(wait, now, isCutShort: true)
        case (.captureKeepsTheCamera, .paused): begin(.captureStuck, now)
        default: break
        }
        return []
    }

    /// iOS or the charger took the camera. Where pictures came until just now, that is why the next doesn't come. A longer silence was there before it, and goes on.
    private mutating func comesFromOutside(_ cause: Cause, _ now: TimeInterval) {
        noneBefore = now
        switch state {
        case .paused: begin(cause, now, isAddedUp: true)
        case .expected(let wait) where !wait.cause.isFromOutside && wait.cause != .captureStuck && !isLong(wait, now): blame(cause, wait, isAddedUp: true)
        default: break
        }
    }

    // MARK: - Its steps

    private func time(of wait: Wait, to now: TimeInterval) -> TimeInterval { now - wait.since - (outages.awayClock(at: now) - wait.away) }

    /// Longer than Vision still compares two pictures over.
    private func isLong(_ wait: Wait, _ now: TimeInterval) -> Bool { time(of: wait, to: now) > VisionMonitor.frameGapForResettle }

    private mutating func begin(_ cause: Cause, _ now: TimeInterval, isAddedUp: Bool = false) {
        state = .expected(Wait(cause: cause, since: now, away: outages.awayClock(at: now), isAddedUp: isAddedUp))
    }

    /// The next is expected from this one on, but not while a photo or clip has the camera: its end begins that.
    private mutating func afterAPicture(_ now: TimeInterval) {
        if isCaptured { state = .paused } else { begin(.noPictures, now, isAddedUp: true) }
    }

    /// The same silence, with another cause.
    private mutating func blame(_ cause: Cause, _ wait: Wait, isAddedUp: Bool? = nil) {
        state = .expected(Wait(cause: cause, since: wait.since, away: wait.away, isAddedUp: isAddedUp ?? wait.isAddedUp))
    }

    private mutating func tell(_ wait: Wait) -> [Said] {
        state = .out(wait)
        return outages.open(since: wait.since, awayAtSince: wait.away) ? [.unavailable(wait.cause)] : []
    }

    /// The wait is over before it was an outage. It is added up with the session's others, unless it is Malinois's own, was cut short, or has time off the screen in it,
    /// which has entries of its own. Where pictures stopped by themselves, from the length on at which Vision takes a new one to compare with and has compared nothing.
    private mutating func ends(_ wait: Wait, _ now: TimeInterval, isCutShort: Bool = false) -> [Said] {
        guard isLong(wait, now) || wait.cause != .noPictures || !wait.isAddedUp else { return [] }   // the next picture, as always
        let length = time(of: wait, to: now)
        let counts = wait.isAddedUp && !isCutShort && outages.awayClock(at: now) == wait.away
        let told = counts && shortStops.end(after: length)
        return [.shortStop(wait.cause, length, isAddedUp: counts)] + (told ? [.unavailableMoreThanOnce] : [])
    }
}
