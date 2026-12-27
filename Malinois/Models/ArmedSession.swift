//
//  ArmedSession.swift
//  Malinois
//
//  The armed session as one value (BACKLOG 290; ADR 0122): what it is, which part of it Malinois is in, the ten moves that
//  change it, and beside it the last completed watch. What an armed session has counted is a second value, `SessionTally`. No
//  screen, sensor or iCloud type is in either. The engine keeps both and gives the older names (`state`, `armedSince`, …) as
//  read-only views of them (MonitoringEngine+ArmedSession.swift).
//

import Foundation

/// Who began an arm (BACKLOG 265's group 3, part 3): the owner's ARM tap, or the automatic re-arm after a relaunch, which
/// runs no check of iCloud and which only the PIN cancels.
enum ArmOrigin: Equatable, Sendable { case ownerTap, automaticReArm }

/// The moves of an armed session.
enum ArmedMove: String, CaseIterable, Sendable {
    case begin, startCountdown, startCalibrating, goLive, goCovert, respond, returnToWatching, leave, comeBack, end
}

/// Whether Malinois is disarmed, arming or live, and what belongs to that.
///
/// It goes from one stage to another by its ten moves alone. (Within one, a lift of the Guided Access requirement is noted, and a disarm
/// that begins makes its terms count no more.) A move is admitted whole, with what its caller needs, or refused, saying why, and a
/// refused move changes nothing. A refusal is expected (a second tap, a tick that comes late), so it is quiet. A move with
/// steps that cannot be undone before the value changes is asked about first (`refusalTo…`), by the same rule as the move's own.
struct ArmedSession: Equatable, Sendable {

    enum Stage: Equatable, Sendable {
        case disarmed
        case arming(Terms, Step)
        case live(Terms, Watch, Part)
    }

    /// One moment by two clocks: the phone's, which is shown and saved and which can be set, and the one no setting moves, which measures a wait.
    struct Moment: Equatable, Sendable {
        let date: Date
        let instant: ContinuousClock.Instant
    }

    /// The steps before the sensors run.
    enum Step: Equatable, Sendable {
        case firstScreen
        /// `leftAt`: Malinois is off the screen since then, and nothing goes on from here until it is back. A calibration that was left waits
        /// here too, its countdown long over.
        case countdown(endsAt: Date, leftAt: Moment?)
        case calibrating(run: Int)
    }

    /// The parts of a live session. The sensors run in each.
    enum Part: Equatable, Sendable {
        /// The "Calibrated" card is up; the screen is not yet covert.
        case card
        case watching
        /// A trip or a wrong PIN is being answered.
        case responding
    }

    /// What an attempt was begun with, held until it ends.
    struct Terms: Equatable, Sendable {
        /// The attempt's own: work that began under another number is late (`number`).
        let number: Int
        let origin: ArmOrigin
        /// Pro as it answered at the arm: an entitlement that ends meanwhile takes nothing from this session.
        let pro: Bool
        /// The display's level while the owner still held the phone.
        let brightness: CGFloat
        /// "Require Guided Access" was lifted for this one attempt.
        fileprivate(set) var guidedAccessLifted = false
        /// Of an automatic re-arm: Malinois left the screen then and the countdown ran out meanwhile, or left while it calibrated, and nothing was
        /// monitored from then until it was back. The first such time of this attempt.
        fileprivate(set) var notMonitoredSince: Date?
    }

    /// A session that went live: always with its ID, which its "armed" entry carries (ADR 0095), and its start.
    struct Watch: Equatable, Sendable {
        let id: UUID
        let since: Date
    }

    /// A completed watch, from going live to the disarm.
    struct Finished: Equatable, Sendable {
        let start: Date
        let end: Date
    }

    /// Why a move was refused.
    enum Refusal: String, Equatable, Sendable {
        case alreadyUnderWay
        /// The Pro check has not answered yet.
        case proNotKnown
        case notOnTheFirstScreen
        /// No countdown runs, or this is not its deadline, or the deadline has not passed.
        case notThisCountdownsEnd
        case notThisCalibration
        case noCardUp
        /// Not live, the card still up, or an answer under way.
        case notWatching
        /// The answer is an earlier session's, or none is under way.
        case notThisSessionsAnswer
        /// No countdown runs and nothing calibrates.
        case notCountingDown
        case alreadyAway
        case notAway
        case offTheScreen
    }

    /// What a return to the screen finds before the armed session is live.
    enum Return: Equatable, Sendable {
        /// The countdown has time left.
        case countsDown
        /// It has run out, or the calibration it had come to was left: calibration begins, from its beginning, after this deadline.
        case calibrates(after: Date)
        /// It is over as well, and the owner had started it: it goes no further.
        case stops
    }

    enum Answer<Admitted: Equatable & Sendable>: Equatable, Sendable {
        case admitted(Admitted)
        case refused(Refusal)

        /// What an admitted move gives its caller; nil when it was refused.
        var admitted: Admitted? {
            if case .admitted(let given) = self { return given }
            return nil
        }
    }

    private(set) var stage = Stage.disarmed
    /// The last completed watch, for Home's "Last armed": kept through every later attempt, and replaced only when a live
    /// session ends.
    private(set) var lastCompleted: Finished?

    private var numbersGiven = 0
    private var runsGiven = 0
    /// The disarm has begun: the terms no longer count as current (`stopsCounting`), and no move but its end is admitted.
    private var isEnding = false

    // MARK: - What it says

    /// The part of the armed session in one word, for the questions `SessionPhase` answers.
    var phase: SessionPhase {
        switch stage {
        case .disarmed:                  return .disarmed
        case .arming(_, .firstScreen):   return .guidedAccessCheck
        case .arming(_, .countdown):     return .countdown
        case .arming(_, .calibrating):   return .calibrating
        case .live(_, _, .card):         return .card
        case .live(_, _, .watching):     return .watching
        case .live(_, _, .responding):   return .responding
        }
    }

    /// What this attempt was begun with, until the disarm is complete; nil while disarmed.
    var terms: Terms? {
        switch stage {
        case .disarmed:                                 return nil
        case .arming(let terms, _), .live(let terms, _, _): return terms
        }
    }

    /// The terms while they count: nil from the moment a disarm begins, so that nothing late takes them for its own.
    var currentTerms: Terms? { isEnding ? nil : terms }

    /// The live session's ID and start, until the disarm is complete; nil before it goes live.
    var watch: Watch? {
        guard case .live(_, let watch, _) = stage else { return nil }
        return watch
    }

    /// The current attempt's number, or, with none, the next one's: never that of an attempt which has ended.
    var number: Int { currentTerms?.number ?? numbersGiven + 1 }

    var countdownEndsAt: Date? {
        guard case .arming(_, .countdown(let deadline, _)) = stage else { return nil }
        return deadline
    }

    /// Whether the calibration `run` is still going on.
    func isCalibrating(run: Int) -> Bool { stageIsCalibrating(run) != nil }

    /// Whether the screens would show the same: a number that stopped counting is nothing they show.
    func looksTheSame(as other: ArmedSession) -> Bool { stage == other.stage && lastCompleted == other.lastCompleted }

    // MARK: - The moves

    func refusalToBegin(proKnown: Bool) -> Refusal? {
        guard case .disarmed = stage else { return .alreadyUnderWay }
        return proKnown ? nil : .proNotKnown
    }

    /// The ARM tap, or the automatic re-arm: the first arming screen, under a number of its own. The last completed watch stays.
    @discardableResult
    mutating func begin(origin: ArmOrigin, proKnown: Bool, pro: Bool, brightness: CGFloat) -> Answer<Terms> {
        if let refusal = refusalToBegin(proKnown: proKnown) { return .refused(refusal) }
        numbersGiven += 1
        let terms = Terms(number: numbersGiven, origin: origin, pro: pro, brightness: brightness)
        stage = .arming(terms, .firstScreen)
        return .admitted(terms)
    }

    var refusalToStartCountdown: Refusal? {
        guard !isEnding, case .arming(_, .firstScreen) = stage else { return .notOnTheFirstScreen }
        return nil
    }

    /// The countdown, to `deadline`. Asked twice, the first deadline stands.
    @discardableResult
    mutating func startCountdown(endsAt deadline: Date) -> Answer<Terms> {
        guard refusalToStartCountdown == nil, let terms else { return .refused(.notOnTheFirstScreen) }
        stage = .arming(terms, .countdown(endsAt: deadline, leftAt: nil))
        return .admitted(terms)
    }

    /// The countdown to `deadline` has run out at `now`, once: calibration, as a run of its own, whose number the caller needs. Not while
    /// Malinois is off the screen, where the sensors would soon be stopped by iOS and nothing watched.
    @discardableResult
    mutating func startCalibrating(after deadline: Date, now: Date) -> Answer<Int> {
        guard !isEnding, case .arming(let terms, .countdown(let own, let leftAt)) = stage, own == deadline, now >= deadline else {
            return .refused(.notThisCountdownsEnd)
        }
        guard leftAt == nil else { return .refused(.offTheScreen) }
        runsGiven += 1
        stage = .arming(terms, .calibrating(run: runsGiven))
        return .admitted(runsGiven)
    }

    func refusalToGoLive(run: Int) -> Refusal? { stageIsCalibrating(run) == nil ? .notThisCalibration : nil }

    /// The calibration `run` is complete, once: live as `watch`, the "Calibrated" card up.
    @discardableResult
    mutating func goLive(run: Int, as watch: Watch) -> Answer<Watch> {
        guard let terms = stageIsCalibrating(run) else { return .refused(.notThisCalibration) }
        stage = .live(terms, watch, .card)
        return .admitted(watch)
    }

    /// The card goes, by its time or because something must be answered.
    @discardableResult
    mutating func goCovert() -> Answer<Watch> {
        guard !isEnding, case .live(let terms, let watch, .card) = stage else { return .refused(.noCardUp) }
        stage = .live(terms, watch, .watching)
        return .admitted(watch)
    }

    /// An answer begins, under the session's number, which it brings back when it is done. One runs at a time: what comes
    /// meanwhile joins it.
    @discardableResult
    mutating func respond() -> Answer<Int> {
        guard !isEnding, case .live(let terms, let watch, .watching) = stage else { return .refused(.notWatching) }
        stage = .live(terms, watch, .responding)
        return .admitted(terms.number)
    }

    func refusalToReturn(after number: Int) -> Refusal? {
        guard !isEnding, case .live(let terms, _, .responding) = stage, terms.number == number else { return .notThisSessionsAnswer }
        return nil
    }

    /// The answer begun under `number` is done, and its session is still the live one.
    @discardableResult
    mutating func returnToWatching(after number: Int) -> Answer<Watch> {
        guard refusalToReturn(after: number) == nil, let terms, let watch else { return .refused(.notThisSessionsAnswer) }
        stage = .live(terms, watch, .watching)
        return .admitted(watch)
    }

    /// Malinois leaves the screen before the session is live: it waits, from here, for its return. A calibration under way is over, and what it had
    /// learned with it. From a live session a departure is no move: it stays live, and its time away is recorded.
    @discardableResult
    mutating func leave(at now: Moment) -> Answer<Terms> {
        guard !isEnding, case .arming(let terms, let step) = stage else { return .refused(.notCountingDown) }
        switch step {
        case .firstScreen:                 return .refused(.notCountingDown)
        case .countdown(_, .some):         return .refused(.alreadyAway)
        case .countdown(let deadline, nil): stage = .arming(terms, .countdown(endsAt: deadline, leftAt: now))
        case .calibrating:                 stage = .arming(terms, .countdown(endsAt: .distantPast, leftAt: now))   // over, however soon it is back
        }
        return .admitted(terms)
    }

    /// Malinois is back on the screen at `now`. How long it was away is measured on the clock no setting moves; the phone's own may have been set or
    /// corrected meanwhile. With time left the countdown goes on to the end it had, moved with the clock where that was moved by a second or more, so
    /// that the time that was left is still left. Otherwise an arm the owner started stops, and nothing of it goes on from here: they have the phone in
    /// their hand and want to see what happened. For an automatic re-arm, which only the PIN ends, calibration is due.
    @discardableResult
    mutating func comeBack(at now: Moment) -> Answer<Return> {
        guard !isEnding, case .arming(var terms, .countdown(let deadline, .some(let left))) = stage else { return .refused(.notAway) }
        let away = max((now.instant - left.instant) / .seconds(1), 0)
        guard away >= deadline.timeIntervalSince(left.date) else {
            let moved = now.date.timeIntervalSince(left.date) - away
            stage = .arming(terms, .countdown(endsAt: abs(moved) < 1 ? deadline : deadline.addingTimeInterval(moved), leftAt: nil))
            return .admitted(.countsDown)
        }
        if terms.origin == .ownerTap { return .admitted(.stops) }
        if terms.notMonitoredSince == nil { terms.notMonitoredSince = left.date }
        let end = now.date < deadline ? .distantPast : deadline   // over, whatever the phone's clock says
        stage = .arming(terms, .countdown(endsAt: end, leftAt: nil))
        return .admitted(.calibrates(after: end))
    }

    /// The disarm has begun: from here the attempt's number counts no more, nor who began it, nor a lift, while its Pro answer, its ID,
    /// its start and its brightness are still to be read (`terms`, `watch`) for what the disarm writes. Nothing on screen changes with it.
    mutating func stopsCounting() { if terms != nil { isEnding = true } }

    /// The disarm is complete: never refused. A live session becomes the last completed watch; a cancelled attempt leaves that
    /// alone, and from disarmed there is nothing to end.
    @discardableResult
    mutating func end(at time: Date) -> Finished? {
        let finished = watch.map { Finished(start: $0.since, end: time) }
        if let finished { lastCompleted = finished }
        stage = .disarmed
        isEnding = false
        return finished
    }

    /// "Require Guided Access" is lifted for this attempt, or its lift has run out. With none under way there is nothing to lift.
    mutating func setGuidedAccessLift(_ lifted: Bool) {
        switch stage {
        case .disarmed:
            break
        case .arming(var terms, let step):
            terms.guidedAccessLifted = lifted
            stage = .arming(terms, step)
        case .live(var terms, let watch, let part):
            terms.guidedAccessLifted = lifted
            stage = .live(terms, watch, part)
        }
    }

    private func stageIsCalibrating(_ run: Int) -> Terms? {
        guard !isEnding, case .arming(let terms, .calibrating(let own)) = stage, own == run else { return nil }
        return terms
    }
}

/// What an armed session has counted and written once, for the limits on its entries: made afresh by each arm.
struct SessionTally: Equatable, Sendable {
    /// Its new signal losses, for the cap on their records (BACKLOG 265's group 3, part 6).
    var signalLosses = 0
    /// Its lost networks that have a quiet entry, for the cap on those, which is their own (BACKLOG 290).
    var networkLosses = 0
    /// Its times off the screen, for the cap on their records (BACKLOG 265's group 6, part 7).
    var lapses = 0
    /// Whether Guided Access was on at any moment of its countdown or calibration (full-199, BACKLOG 290).
    var guidedAccessWhileArming = false
    /// The volume, output and battery entries it has written, each once (part 8).
    var entriesLogged: Set<String> = []
    /// The heat records it has written, each once (item 38).
    var thermalKindsLogged: Set<String> = []
    /// When the motion sensor last tripped, for the stationary check. Cleared at go-live too: a late sample can move it meanwhile.
    var lastMotionTrip: Date?
    /// Whether a usable network path has been seen in this armed session: what the network shows when the sensors start, or a
    /// path seen at any moment since, by a returning connection or a five-minute check (ADR 0100's decision 4). Only a loss of
    /// a path we had is treated as suspicious.
    var connectionSeen = false
    /// Whether a two-camera start failed in this armed session, in a capture's fallback or in the engine's (BACKLOG 265's group
    /// 2, B's rule 5): the engine then warms the front camera alone until the next arm. Captures still try both each time.
    var bothCamerasFailed = false
}

// MARK: - The three names

extension SessionPhase {
    /// An attempt or an armed session is under way: everything but disarmed, the first arming screen included.
    var isUnderWay: Bool { self != .disarmed }

    /// The countdown has begun, and the phone is not disarmed since: what the black cover follows. Not the first arming screen.
    var countdownHasBegun: Bool { isUnderWay && self != .guidedAccessCheck }

    /// The armed session is live: from go-live to the disarm, the "Calibrated" card included. Its sensors run.
    var isLive: Bool { sensorsRunning }

    /// The phase as `MonitoringState` names it, where the card and calibration before it are one.
    var state: MonitoringState {
        switch self {
        case .disarmed:            return .disarmed
        case .guidedAccessCheck:   return .guidedAccessCheck
        case .countdown:           return .arming
        case .calibrating, .card:  return .calibrating
        case .watching:            return .armed
        case .responding:          return .triggered
        }
    }
}

// MARK: - The two copies of its ID

/// The live session's ID as two others keep it for themselves: the name that the log and the camera's own queue read
/// (`LiveSession`), and the session the heartbeats run for. Everything else asks the value.
struct ArmedSessionCopies: Equatable, Sendable {
    let name: UUID?
    let heartbeats: UUID?

    /// Where a copy and the value differ once `move` is complete, in words; none when they agree. The heartbeats are asked at
    /// go-live and at the end, the two moves that give them their session and take it.
    func disagreements(with session: ArmedSession, after move: ArmedMove) -> [String] {
        var found: [String] = []
        func compare(_ what: String, _ copy: UUID?) {
            guard copy != session.watch?.id else { return }
            found.append("the live session is \(Self.words(session.watch?.id)); \(what) \(Self.words(copy))")
        }
        compare("its name says", name)
        if move == .goLive || move == .end { compare("the heartbeats run for", heartbeats) }
        return found
    }

    private static func words(_ id: UUID?) -> String { id?.uuidString ?? "none" }
}
