//
//  Item290EveryOrderSessionTests.swift
//  MalinoisTests
//
//  Every order of what can happen to an armed session, on the one value that says what it is (`ArmedSession`, ADR 0122), moved as the engine
//  moves it. Rules 1 to 6 of the armed phone:
//
//  1. Only its ten moves lead from one stage to another. A move that is refused changes nothing.
//  2. It is live only after its countdown has run out and a calibration has followed, with Malinois on the screen throughout that calibration.
//  3. The only way out of a live session is its end, and the end leads to "disarmed" from everywhere.
//  4. Once a disarm has begun, nothing but its end is possible.
//  5. A live session keeps its name and its start. No number is given twice, so late work of an earlier session never acts on a later one.
//  6. An arm the owner started and left past the countdown's end never becomes live. An automatic re-arm left in the same way goes on at the
//     return, and says since when nothing was monitored.
//
//  Beside them, promise 9 as far as this value holds it: changing the iPhone's clock moves no length of the countdown. Until row 98 of 1.18 it did, on the screen,
//  and stood here as two known lines.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290EveryOrderSessionTests: XCTestCase {

    func testEveryOrderOfTheArmedSession() {
        var orders = EveryOrder<EveryOrderSessionPhone>("the armed session")
        let night = EveryOrderLength.isNight
        orders.walk(from: [EveryOrderSessionPhone()], length: EveryOrderLength.of(8, night: 11))
        orders.holds(known: [], atLeast: night ? 5_000_000 : 50_000)
    }

    /// In orders of any length; and in each situation every one of the ten moves is tried, with its own number and with another.
    func testEverySituationOfTheArmedSession() {
        var orders = EveryOrder<EveryOrderSessionPhone>("the armed session")
        orders.visitEachSituation(from: [EveryOrderSessionPhone()])
        orders.holds(known: [], atLeast: 4_000)
        XCTAssertNil(EveryOrder<EveryOrderSessionPhone>.leavesSomethingOut(from: [EveryOrderSessionPhone()], length: 7), "what is remembered")
    }
}

/// Everything of these tests that begins an armed session goes through here.
enum EveryOrderArm {
    static func begin(_ session: inout ArmedSession, _ origin: ArmOrigin) -> ArmedSession.Terms? {
        session.begin(origin: origin, brightness: 0.8).admitted
    }
}

// MARK: - The phone

/// A phone, as far as the armed session's value goes, with two clocks.
struct EveryOrderSessionPhone: EveryOrderPhone {
    enum Thing: String, CaseIterable {
        case armIsTapped = "ARM is tapped"
        case aReArmBegins = "the automatic re-arm begins"
        case theCountdownStarts = "the countdown starts"
        case theNextStep = "the timer of the countdown or the calibration comes"
        case seventySecondsPass = "seventy seconds pass"
        case theCardGoes = "the Calibrated card goes"
        case aTripComes = "a trip comes"
        case itsPhotoIsDone = "its photo is done"
        case malinoisLeaves = "Malinois leaves the screen"
        case malinoisIsBack = "Malinois is back on the screen"
        case theRightPIN = "the right PIN or Cancel"
        case theClockGoesBack = "the clock is set back an hour"
        case theClockGoesForward = "the clock is set forward an hour"
        case workComesLate = "work of the session before comes late"
    }

    private static let countdown = 60.0, anHour = 3_600.0

    let start = "a disarmed phone"
    private var session = ArmedSession()
    /// The clock that no setting moves, in seconds, and the iPhone's against it.
    private var t = 0.0, set = 0.0
    private var onScreen = true

    // What truly happened, held beside the value.
    private var countdownFrom: Double?
    private var leftAt: Double?, leftDate: Date?
    /// Malinois has left the screen since this calibration began.
    private var calibrationWasLeft = false
    /// Its countdown ran out while Malinois was off the screen, or its calibration was left: since this time by the iPhone's clock.
    private var lostSince: Date?
    private var numbers = 0, runs = 0
    private var hasJustWaited = false
    private var before: Late?
    private var broken: [String] = []

    /// What work of an earlier session still holds.
    private struct Late: Equatable {
        let number: Int, run: Int
        let deadline: ContinuousClock.Instant?
    }

    private static let date = Date(timeIntervalSince1970: 1_800_000_000)
    private static let instant = ContinuousClock.now
    private var date: Date { Self.date.addingTimeInterval(t + set) }
    private var now: ContinuousClock.Instant { Self.instant + .seconds(t) }
    private var moment: ArmedSession.Moment { .init(date: date, instant: now) }
    /// Long after everything here.
    private static let farAhead = instant + .seconds(10_000_000)

    // MARK: What can follow what

    func canHappen(_ thing: Thing) -> Bool {
        let phase = session.phase
        switch thing {
        case .armIsTapped, .aReArmBegins: return phase == .disarmed && onScreen
        case .theCountdownStarts: return phase == .guidedAccessCheck && onScreen
        case .theNextStep: return phase == .countdown || phase == .calibrating
        case .seventySecondsPass:   // while it can still change something: three times in a countdown, and once at a time in a live session
            return phase.isLive ? !hasJustWaited : phase != .disarmed && countdownFrom.map { t - $0 < 200 } ?? false
        case .theCardGoes: return phase == .card
        case .aTripComes: return phase == .card || phase == .watching
        case .itsPhotoIsDone: return phase == .responding
        case .malinoisLeaves: return onScreen && phase != .disarmed
        case .malinoisIsBack: return !onScreen
        case .theRightPIN: return phase != .disarmed && onScreen
        case .theClockGoesBack: return phase != .disarmed && set > -Self.anHour
        case .theClockGoesForward: return phase != .disarmed && set < Self.anHour
        case .workComesLate: return before != nil
        }
    }

    // MARK: What it does

    mutating func happens(_ thing: Thing) -> [String] {
        broken = []
        t += 0.01   // no two things at one moment
        hasJustWaited = thing == .seventySecondsPass
        let was = session
        switch thing {
        case .armIsTapped: begins(.ownerTap)
        case .aReArmBegins: begins(.automaticReArm)
        case .theCountdownStarts:
            if session.startCountdown(endsAt: now + .seconds(Self.countdown)).admitted != nil { countdownFrom = t }
        case .theNextStep: theTimerComes()
        case .seventySecondsPass: t += 70
        case .theCardGoes: session.goCovert()
        case .aTripComes:
            if session.phase == .card { session.goCovert() }
            session.respond()
        case .itsPhotoIsDone: session.returnToWatching(after: session.number)
        case .malinoisLeaves:
            onScreen = false
            calibrationWasLeft = session.phase == .calibrating
            if session.leave(at: moment).admitted != nil { (leftAt, leftDate) = (t, date) }
        case .malinoisIsBack: isBack()
        case .theRightPIN: ends()
        case .theClockGoesBack, .theClockGoesForward:
            set += thing == .theClockGoesBack ? -Self.anHour : Self.anHour
        case .workComesLate: workComesLate()
        }
        asksRules1To5(was, thing)
        return broken
    }

    private mutating func begins(_ origin: ArmOrigin) {
        guard let terms = EveryOrderArm.begin(&session, origin) else { return }
        if terms.number <= numbers { broken.append("Rule 5: a session's number is given twice") }
        numbers = max(numbers, terms.number)
        (countdownFrom, leftAt, lostSince) = (nil, nil, nil)
    }

    /// The countdown's tick, or the calibration's end.
    private mutating func theTimerComes() {
        if let deadline = session.countdownEndsAt {
            let isOver = countdownFrom.map { t - $0 >= Self.countdown } ?? false
            calibrates(after: deadline)
            if onScreen, isOver, session.phase == .countdown { broken.append("Rule 2: the countdown is over and does not end") }
        } else if case .arming(_, .calibrating(let run)) = session.stage {
            session.goLive(run: run, as: .init(id: UUID(), since: date))
            guard session.phase.isLive else { return }
            if !onScreen { broken.append("Rule 2: live, with Malinois off the screen") }
            else if calibrationWasLeft { broken.append("Rule 2: live after a calibration during which Malinois was off the screen") }
            if let terms = session.terms, let lostSince {
                if terms.origin == .ownerTap { broken.append("Rule 6: an arm the owner had started and left past its end is live") }
                else if terms.notMonitoredSince != lostSince { broken.append("Rule 6: a re-arm that was left does not say since when nothing was monitored") }
            } else if session.terms?.notMonitoredSince != nil {
                broken.append("Rule 6: a re-arm that was not left says that nothing was monitored")
            }
        }
    }

    private mutating func calibrates(after deadline: ContinuousClock.Instant) {
        guard let run = session.startCalibrating(after: deadline, now: now).admitted else { return }
        if run <= runs { broken.append("Rule 5: a calibration's number is given twice") }
        runs = max(runs, run)
        calibrationWasLeft = false
        if !onScreen { broken.append("Rule 2: calibrating, with Malinois off the screen") }
        guard let from = countdownFrom else { return broken.append("Rule 2: calibrating with no countdown before") }
        if t - from < Self.countdown { broken.append("Rule 2: calibrating before the countdown is over") }
    }

    private mutating func isBack() {
        onScreen = true
        let isOwners = session.terms?.origin == .ownerTap
        // Over, by the clock that no setting moves; or a calibration that was left.
        let isLate = leftAt != nil && countdownFrom.map { t - $0 >= Self.countdown } ?? false
        if isLate, lostSince == nil { lostSince = leftDate }
        switch session.comeBack(at: now) {
        case .admitted(.stops):
            if !isOwners { broken.append("Rule 6: a re-arm that was left stops") }
            ends()
        case .admitted(.calibrates(let deadline)):
            if isOwners { broken.append("Rule 6: an arm the owner had started and left goes on") }
            calibrates(after: deadline)
            if session.phase != .calibrating { broken.append("Rule 6: a re-arm that was left does not go on") }
        case .admitted(.countsDown):
            if isLate { broken.append("Rule 6: a countdown that ran out off the screen counts down") }
            if let from = countdownFrom, let end = session.countdownEndsAt, abs((end - now) / .seconds(1) - (Self.countdown - (t - from))) > 0.001 {
                broken.append("Promise 9: after a return the countdown has another time left than it had")
            }
        case .refused:
            break
        }
        leftAt = nil
    }

    /// The disarm, or a cancel: `stopsCounting`, what it writes, and its end.
    private mutating func ends() {
        let was = session
        if was.phase != .disarmed { before = Late(number: was.number, run: runs, deadline: was.countdownEndsAt) }
        session.stopsCounting()
        nothingButItsEnd()
        let finished = session.end(at: date)
        if session.phase != .disarmed { broken.append("Rule 3: the end does not disarm") }
        if (finished?.start ?? .distantPast) != (was.watch?.since ?? .distantPast) { broken.append("Rule 3: the end of a live session is not told as its end") }
        (countdownFrom, leftAt, lostSince) = (nil, nil, nil)
    }

    private mutating func nothingButItsEnd() {
        guard session.phase != .disarmed else { return }
        for (name, tried) in Self.tries(on: session, date: date, moment: moment) where tried.now != session {
            broken.append("Rule 4: once the disarm has begun, \(name) still does something")
        }
    }

    /// Work that began in the session before: a photo's end, a calibration's, a countdown's.
    private mutating func workComesLate() {
        guard let before else { return }
        session.returnToWatching(after: before.number)
        session.goLive(run: before.run, as: .init(id: UUID(), since: date))
        if let deadline = before.deadline { session.startCalibrating(after: deadline, now: Self.farAhead) }
    }

    // MARK: Rules 1 to 5

    /// From where to where each thing may lead. What is not here is broken.
    private static func mayLead(_ thing: Thing, from: SessionPhase) -> Set<SessionPhase> {
        switch thing {
        case .armIsTapped, .aReArmBegins: return [.guidedAccessCheck]
        case .theCountdownStarts: return [.countdown]
        case .theNextStep: return from == .countdown ? [.countdown, .calibrating] : [.calibrating, .card]
        case .theCardGoes: return [.watching]
        case .aTripComes: return [.responding]
        case .itsPhotoIsDone: return [.watching]
        case .malinoisLeaves: return from == .calibrating ? [.countdown] : [from]
        case .malinoisIsBack: return from == .countdown ? [.countdown, .calibrating, .disarmed] : [from]
        case .theRightPIN: return [.disarmed]
        case .seventySecondsPass, .theClockGoesBack, .theClockGoesForward, .workComesLate: return [from]
        }
    }

    private mutating func asksRules1To5(_ was: ArmedSession, _ thing: Thing) {
        let from = was.phase, to = session.phase
        if thing == .workComesLate, session != was { broken.append("Rule 5: late work of an earlier session acts on this one") }
        if from.isLive, thing != .theRightPIN {
            if !to.isLive { broken.append("Rule 3: a live session is left without its end") }
            else if session.watch != was.watch || session.number != was.number { broken.append("Rule 5: a live session has another name, start or number") }
        }
        if !from.isLive, to.isLive, thing != .theNextStep { broken.append("Rule 2: live by something else than the end of a calibration") }
        if !Self.mayLead(thing, from: from).contains(to) { broken.append("Rule 1: \(thing.rawValue), and \(from) becomes \(to)") }
    }

    /// Each move but the end, on a copy: what it leaves, and whether it says that it was admitted. With its own number, run and deadline, and with others.
    private static func tries(on session: ArmedSession, date: Date, moment: ArmedSession.Moment) -> [(name: String, tried: (now: ArmedSession, admitted: Bool))] {
        func tried(_ move: (inout ArmedSession) -> Bool) -> (now: ArmedSession, admitted: Bool) {
            var copy = session
            let admitted = move(&copy)
            return (copy, admitted)
        }
        let run = if case .arming(_, .calibrating(let own)) = session.stage { own } else { 1 }
        let number = session.terms?.number ?? 0, deadline = session.countdownEndsAt ?? moment.instant
        let watch = ArmedSession.Watch(id: UUID(), since: date)
        return [
            ("begin", tried { EveryOrderArm.begin(&$0, .ownerTap) != nil }),
            ("startCountdown", tried { $0.startCountdown(endsAt: moment.instant).admitted != nil }),
            ("startCalibrating", tried { $0.startCalibrating(after: deadline, now: farAhead).admitted != nil }),
            ("startCalibrating too early", tried { $0.startCalibrating(after: deadline, now: deadline - .seconds(1)).admitted != nil }),
            ("startCalibrating after another deadline", tried { $0.startCalibrating(after: deadline - .seconds(7), now: farAhead).admitted != nil }),
            ("goLive", tried { $0.goLive(run: run, as: watch).admitted != nil }),
            ("goLive by another run", tried { $0.goLive(run: run + 1, as: watch).admitted != nil }),
            ("goCovert", tried { $0.goCovert().admitted != nil }),
            ("respond", tried { $0.respond().admitted != nil }),
            ("returnToWatching", tried { $0.returnToWatching(after: number).admitted != nil }),
            ("returnToWatching after another answer", tried { $0.returnToWatching(after: number + 1).admitted != nil }),
            ("leave", tried { $0.leave(at: moment).admitted != nil }),
            ("comeBack", tried { $0.comeBack(at: moment.instant).admitted != nil })
        ]
    }

    /// Rule 1, in this situation: each move is admitted from its own stage and from no other, leads where it should, and changes nothing when it is refused.
    func lookedAt() -> [String] {
        var broken: [String] = []
        let phase = session.phase, isAway = leftAt != nil
        let admitted: [String: SessionPhase] = switch phase {
        case .disarmed: ["begin": .guidedAccessCheck]
        case .guidedAccessCheck: ["startCountdown": .countdown]
        case .countdown: isAway ? ["comeBack": .countdown] : ["startCalibrating": .calibrating, "leave": .countdown]
        case .calibrating: ["goLive": .card, "leave": .countdown]
        case .card: ["goCovert": .watching]
        case .watching: ["respond": .responding]
        case .responding: ["returnToWatching": .watching]
        }
        for (name, tried) in Self.tries(on: session, date: date, moment: moment) {
            if let to = admitted[name] {
                if !tried.admitted || tried.now.phase != to { broken.append("Rule 1: \(name) does not lead from \(phase) to \(to)") }
            } else if tried.admitted || tried.now != session {
                broken.append("Rule 1: \(name) is not refused at \(phase), or changes something")
            }
        }
        var ended = session
        ended.end(at: date)
        if ended.phase != .disarmed { broken.append("Rule 3: the end does not disarm") }
        var other = session   // the two changes that are no moves
        other.setGuidedAccessLift(true)
        other.stopsCounting()
        if other.phase != phase || other.watch != session.watch { broken.append("Rule 1: something that is no move leads from \(phase) to \(other.phase)") }
        return broken
    }

    // MARK: What is remembered

    /// Times in tens of seconds from now, and only while they still count: the hundredths that each thing takes decide nothing.
    struct Remembered: Hashable {
        let phase: SessionPhase
        let origin: Bool?, onScreen: Bool, saysSinceWhen: Bool
        let deadline: Int?, away: Int?, deadlineWhenItLeft: Int?
        let countdownFor: Int?, isLost: Bool
        let set: Int, hasJustWaited: Bool, calibrationWasLeft: Bool
        let late: Bool, lateRunIsTheLast: Bool, lateDeadline: Bool
    }

    var remembered: Remembered {
        func tens(_ seconds: Double) -> Int { Int((min(max(seconds, -20_000), 20_000) / 10).rounded()) }
        var left: ArmedSession.Moment?
        if case .arming(_, .countdown(_, let its)) = session.stage { left = its }
        let deadline = session.countdownEndsAt
        return Remembered(phase: session.phase, origin: session.terms.map { $0.origin == .ownerTap }, onScreen: onScreen,
                          saysSinceWhen: session.terms?.notMonitoredSince != nil,
                          deadline: deadline.map { tens(($0 - now) / .seconds(1)) }, away: leftAt.map { tens(t - $0) },
                          deadlineWhenItLeft: left.flatMap { at in deadline.map { tens(($0 - at.instant) / .seconds(1)) } },
                          countdownFor: session.phase.isLive ? nil : countdownFrom.map { min(tens(t - $0), 21) },
                          isLost: lostSince != nil,
                          set: tens(set), hasJustWaited: session.phase.isLive && hasJustWaited, calibrationWasLeft: calibrationWasLeft,
                          late: before != nil, lateRunIsTheLast: before?.run == runs, lateDeadline: before?.deadline != nil)
    }
}
