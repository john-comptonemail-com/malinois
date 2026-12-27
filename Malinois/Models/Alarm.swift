//
//  Alarm.swift
//  Malinois
//
//  The alarm as one value, and the network's loss as another (BACKLOG 290; docs/design/1.17/response-table.md, step 4; ADR 0126). What is up
//  and what waits for the typing are two parts, since the one can end while the other still comes. They hold what is; what starts or ends it
//  is `ResponseTable`'s to say.
//

import Foundation

/// What is up on the armed screen, and the trip's warning that waits for the typing to end.
struct Alarm: Equatable, Sendable {
    struct Current: Equatable, Sendable {
        /// Its own: work that was begun for another alarm can tell that this is not the one.
        let number: Int
        let kind: AlarmKind
        /// When it is over, whatever comes meanwhile: the network's alarm alone has such an end. On the clock that no setting moves, and that goes on while
        /// the phone sleeps.
        var end: ContinuousClock.Instant?
        /// What the photos and clips of the records it stands for came to (BACKLOG 276's f5v4).
        fileprivate(set) var captures = AlertCaptures()

        func isOver(at now: ContinuousClock.Instant) -> Bool { end.map { now >= $0 } ?? false }
    }

    /// Up until it is ended, which can be a moment after its end: `current` says what is up in truth.
    private(set) var up: Current?
    private var ranOut = 0
    /// What its photos and clips came to; nil while none waits.
    private(set) var waiting: AlertCaptures?
    private var numbersGiven = 0

    /// `kind` is up, with a number of its own, until `end` if it has one. What it takes over from leaves it its captures: for whoever looks it is one
    /// alert.
    mutating func start(_ kind: AlarmKind, until end: ContinuousClock.Instant? = nil) {
        numbersGiven += 1
        up = Current(number: numbersGiven, kind: kind, end: end, captures: up?.captures ?? AlertCaptures())
    }

    func current(at now: ContinuousClock.Instant) -> Current? { up?.isOver(at: now) == true ? nil : up }

    /// How many alarms have come to their own end. A trip takes this number along: if it is another by the time the trip could start the network's
    /// alarm, that alarm has run out its time since, and the trip came before (the response page's change 3). A count, so that no clock's change matters.
    func haveRunOut(at now: ContinuousClock.Instant) -> Int { ranOut + (up?.isOver(at: now) == true ? 1 : 0) }

    /// What a photo or clip came to, for what is up.
    mutating func note(_ captures: AlertCaptures) { up?.captures.merge(captures) }

    /// A trip's warning waits, with what its photo or clip came to; with one that waits already they are one.
    mutating func wait(_ captures: AlertCaptures) {
        var all = waiting ?? AlertCaptures()
        all.merge(captures)
        waiting = all
    }

    /// What waited, which no longer does.
    mutating func stopWaiting() -> AlertCaptures? {
        defer { waiting = nil }
        return waiting
    }

    /// What was up is over. What waits still comes.
    mutating func end(at now: ContinuousClock.Instant) -> Current? {
        ranOut = haveRunOut(at: now)
        defer { up = nil }
        return up
    }

    /// An arm: what an earlier armed session's photos and clips came to is not told of this one.
    mutating func forgetItsCaptures() {
        up?.captures = AlertCaptures()
        if waiting != nil { waiting = AlertCaptures() }
    }

    /// Whether the screens would show the same.
    func looksTheSame(as other: Alarm) -> Bool { up?.kind == other.up?.kind }
}

/// The network's loss that is on now: none since `since`. It ends with the network's return, and what it holds goes with it. A failed send
/// makes none.
struct NetworkLoss: Equatable, Sendable {
    /// What the log says of it: nothing; that the network is gone, by a quiet entry or by "Signal loss", so that its return is written too; or that it
    /// is gone with its return not recorded, which stays so whatever is written of it later.
    enum Said: Equatable, Sendable { case nothing, gone, goneWithNoReturn }

    let since: Date
    /// The same moment on the clock that no setting moves, and that goes on while the phone sleeps: how long it lasts is told by it.
    var began = ContinuousClock.now
    /// The network's alarm has started for it.
    var hasHadItsAlarm = false
    /// It had lasted long enough for one while the alarm of a failed send sounded: that one stands for both, and the loss starts none by itself.
    var isCovered = false
    /// Its last check ran while the phone watched, past the "Calibrated" card, whatever it decided. One that comes while a trip or a noise is answered decides
    /// nothing, and is still to be made.
    var wasLookedAt = false
    private(set) var said = Said.nothing

    mutating func isInTheLog(withNoReturn: Bool = false) {
        if said != .goneWithNoReturn { said = withNoReturn ? .goneWithNoReturn : .gone }
    }

    /// An arm: what an earlier armed session did about it is not this one's.
    mutating func isAnEarlierSessions() {
        hasHadItsAlarm = false
        isCovered = false
        wasLookedAt = false
        said = .nothing
    }

    func hasLasted(_ seconds: TimeInterval, at now: Date = Date()) -> Bool { now.timeIntervalSince(since) >= seconds }
}
