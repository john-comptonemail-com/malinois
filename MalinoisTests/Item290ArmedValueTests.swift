//
//  Item290ArmedValueTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 3 (docs/design/1.17/armed-session.md, Appendices A to D; ADR 0122): the armed session
//  as one value. Every move from every stage, with where it leads or why it is refused; what a move is admitted on (this
//  countdown's own end, this calibration, this session's answer), once; what a disarm takes and in which order; and the last
//  completed watch, kept through every later attempt. No engine, no clock and no screen: the times are the tests' own. Written
//  before the moves, red at that commit.
//

import XCTest
@testable import Malinois

/// A moment at which the two clocks agree, as they do while nobody moves the phone's.
private extension ArmedSession.Moment {
    static let start = ContinuousClock.now
    init(_ date: Date) { self.init(date: date, instant: Self.instant(of: date)) }
    static func instant(of date: Date) -> ContinuousClock.Instant { start.advanced(by: .seconds(date.timeIntervalSince1970 - 1_800_000_000)) }
}

private extension ArmedSession {
    @discardableResult mutating func leave(at date: Date) -> Answer<Terms> { leave(at: Moment(date)) }
    @discardableResult mutating func comeBack(at date: Date) -> Answer<Return> { comeBack(at: Moment(date)) }
}

@MainActor
final class Item290ArmedValueTests: XCTestCase {
    private static let noon = Date(timeIntervalSince1970: 1_800_000_000)
    private static let deadline = noon.addingTimeInterval(10)
    private static let watch = ArmedSession.Watch(id: UUID(), since: noon.addingTimeInterval(20))

    private static let stages: [SessionPhase] = [.disarmed, .guidedAccessCheck, .countdown, .calibrating, .card, .watching, .responding]

    /// A session brought to `stage` by its moves, from `start` (by default a new one), and the calibration run it went through.
    private func session(at stage: SessionPhase, from start: ArmedSession = ArmedSession(),
                         as watch: ArmedSession.Watch = Item290ArmedValueTests.watch,
                         origin: ArmOrigin = .ownerTap) -> (session: ArmedSession, run: Int) {
        var session = start
        var run = 0
        guard stage != .disarmed else { return (session, run) }
        session.begin(origin: origin, proKnown: true, pro: true, brightness: 0.7)
        if stage == .guidedAccessCheck { return (session, run) }
        session.startCountdown(endsAt: Self.deadline)
        if stage == .countdown { return (session, run) }
        run = session.startCalibrating(after: Self.deadline, now: Self.deadline).admitted ?? 0
        if stage == .calibrating { return (session, run) }
        session.goLive(run: run, as: watch)
        if stage == .card { return (session, run) }
        session.goCovert()
        if stage == .watching { return (session, run) }
        session.respond()
        return (session, run)
    }

    // MARK: - Every move from every stage

    private typealias Move = (name: ArmedMove, make: (inout ArmedSession, Int) -> ArmedSession.Refusal?)

    /// The seven moves that can be refused, each with what this session came with. What each answers: nil for admitted.
    private static let moves: [Move] = [
        (.begin, { session, _ in refusal(session.begin(origin: .ownerTap, proKnown: true, pro: true, brightness: 0.7)) }),
        (.startCountdown, { session, _ in refusal(session.startCountdown(endsAt: deadline)) }),
        (.startCalibrating, { session, _ in refusal(session.startCalibrating(after: deadline, now: deadline)) }),
        (.goLive, { session, run in refusal(session.goLive(run: run, as: watch)) }),
        (.goCovert, { session, _ in refusal(session.goCovert()) }),
        (.respond, { session, _ in refusal(session.respond()) }),
        (.returnToWatching, { session, _ in refusal(session.returnToWatching(after: session.number)) })
    ]

    private static func refusal<Given>(_ answer: ArmedSession.Answer<Given>) -> ArmedSession.Refusal? {
        if case .refused(let refusal) = answer { return refusal }
        return nil
    }

    /// Where each move is admitted, and where it leads. From every other stage it is refused, always for the same reason.
    private static let admitted: [(move: ArmedMove, from: SessionPhase, to: SessionPhase, otherwise: ArmedSession.Refusal)] = [
        (.begin, .disarmed, .guidedAccessCheck, .alreadyUnderWay),
        (.startCountdown, .guidedAccessCheck, .countdown, .notOnTheFirstScreen),
        (.startCalibrating, .countdown, .calibrating, .notThisCountdownsEnd),
        (.goLive, .calibrating, .card, .notThisCalibration),
        (.goCovert, .card, .watching, .noCardUp),
        (.respond, .watching, .responding, .notWatching),
        (.returnToWatching, .responding, .watching, .notThisSessionsAnswer)
    ]

    /// Seven moves from seven stages: 7 admitted, 42 refused, each saying why. A refused move changes nothing at all.
    func testEveryMoveFromEveryStage() throws {
        XCTAssertEqual(Self.moves.map { $0.name } + [.leave, .comeBack, .end], ArmedMove.allCases, "every move - a control")
        var admissions = 0
        for (move, row) in zip(Self.moves, Self.admitted) {
            XCTAssertEqual(move.name, row.move, "the same order - a control")
            for stage in Self.stages {
                let (before, run) = session(at: stage)
                XCTAssertEqual(before.phase, stage, "at \(stage) - a control")
                var after = before
                let refused = move.make(&after, run)
                if stage == row.from {
                    admissions += 1
                    XCTAssertNil(refused, "\(move.name), at \(stage)")
                    XCTAssertEqual(after.phase, row.to, "\(move.name), at \(stage)")
                } else {
                    XCTAssertEqual(refused, row.otherwise, "\(move.name), at \(stage)")
                    XCTAssertEqual(after, before, "\(move.name), refused at \(stage), changes nothing")
                }
            }
        }
        XCTAssertEqual(admissions, 7, "one stage for each - a control")
    }

    // MARK: - Off the screen before it is live (stage 7)

    /// Malinois leaves the screen: admitted while the countdown runs and while it calibrates, refused from every other stage. A departure
    /// from a live session is not one of these.
    func testLeavingIsAdmittedBeforeGoingLiveAlone() {
        for stage in Self.stages {
            let (before, _) = session(at: stage)
            var after = before
            let refused = Self.refusal(after.leave(at: Self.noon))
            if stage == .countdown || stage == .calibrating {
                XCTAssertNil(refused, "at \(stage)")
                XCTAssertEqual(after.phase, .countdown, "at \(stage): it waits as a countdown does")
                let away = after
                XCTAssertEqual(Self.refusal(after.leave(at: Self.noon.addingTimeInterval(9))), .alreadyAway, "at \(stage), a second time")
                XCTAssertEqual(after, away, "at \(stage): the first time stands")
            } else {
                XCTAssertEqual(refused, .notCountingDown, "at \(stage)")
                XCTAssertEqual(after, before, "at \(stage): nothing changes")
            }
            var back = before
            XCTAssertEqual(Self.refusal(back.comeBack(at: Self.noon)), .notAway, "at \(stage): it has not left")
            XCTAssertEqual(back, before, "at \(stage)")
        }
    }

    /// Off the screen nothing goes on to being armed: not the countdown's end, however late, and not the calibration it had come to.
    func testNothingGoesLiveOffTheScreen() {
        var counting = session(at: .countdown).session
        counting.leave(at: Self.deadline.addingTimeInterval(-5))
        XCTAssertEqual(counting.startCalibrating(after: Self.deadline, now: Self.deadline.addingTimeInterval(3_600)), .refused(.offTheScreen))
        var (calibrating, run) = session(at: .calibrating)
        XCTAssertTrue(calibrating.isCalibrating(run: run), "a control")
        calibrating.leave(at: Self.deadline.addingTimeInterval(1))
        XCTAssertFalse(calibrating.isCalibrating(run: run), "its run is over")
        XCTAssertEqual(calibrating.goLive(run: run, as: Self.watch), .refused(.notThisCalibration))
        XCTAssertNil(calibrating.watch)
    }

    /// An arm the owner started goes no further after a wait: not where its countdown ran out meanwhile, not where it calibrated, and not where
    /// the clock was set back. Nothing of it can be armed from there. Red: it calibrated at once, in the hand of whoever had come back.
    func testAnArmTheOwnerStartedStopsAfterAWait() {
        let left = Self.deadline.addingTimeInterval(-5), late = Self.deadline.addingTimeInterval(3_600)
        for (stage, back) in [(SessionPhase.countdown, late), (.calibrating, late), (.calibrating, left)] {
            var session = session(at: stage).session
            session.leave(at: left)
            XCTAssertEqual(session.comeBack(at: back), .admitted(.stops), "left at \(stage), back at \(back)")
            XCTAssertNil(session.startCalibrating(after: Self.deadline, now: late).admitted, "left at \(stage), back at \(back)")
            XCTAssertNil(session.startCalibrating(after: .distantPast, now: late).admitted, "left at \(stage), back at \(back)")
            XCTAssertNil(session.terms?.notMonitoredSince, "Home says it, and not the arming screens")
            session.end(at: late)
            XCTAssertEqual(session.phase, .disarmed)
            XCTAssertNil(session.lastCompleted, "it never was armed")
        }
    }

    /// Back with time left, the countdown goes on to the end it had, and nothing was missed. Back after it, an automatic re-arm calibrates,
    /// and the time of leaving is held, on to the Calibrated card and until the attempt ends.
    func testAReturnFindsTheCountdownAsTheClockHasIt() throws {
        let left = Self.deadline.addingTimeInterval(-5)
        var early = session(at: .countdown).session
        early.leave(at: left)
        XCTAssertEqual(early.comeBack(at: Self.deadline.addingTimeInterval(-1)), .admitted(.countsDown))
        XCTAssertEqual(early.countdownEndsAt, Self.deadline, "the end it had")
        XCTAssertNil(early.terms?.notMonitoredSince, "nothing was missed")
        XCTAssertNotNil(early.startCalibrating(after: Self.deadline, now: Self.deadline).admitted, "and it ends as any other")

        var late = session(at: .countdown, origin: .automaticReArm).session
        late.leave(at: left)
        let back = Self.deadline.addingTimeInterval(3_600)
        XCTAssertEqual(late.comeBack(at: back), .admitted(.calibrates(after: Self.deadline)))
        XCTAssertEqual(late.terms?.notMonitoredSince, left)
        let run = try XCTUnwrap(late.startCalibrating(after: Self.deadline, now: back).admitted, "it calibrates")
        late.goLive(run: run, as: Self.watch)
        XCTAssertEqual(late.terms?.notMonitoredSince, left, "on the card too")
        late.end(at: back.addingTimeInterval(60))
        late.begin(origin: .ownerTap, proKnown: true, pro: true, brightness: 0.7)
        XCTAssertNil(late.terms?.notMonitoredSince, "the next arm's own")
    }

    /// Left while it calibrates, an automatic re-arm calibrates anew at the return, whatever the clock says by then, as a run of its own. Of several such times
    /// the first is held: nothing was monitored from then on.
    func testACalibrationThatWasLeftBeginsAnew() throws {
        var (session, first) = session(at: .calibrating, origin: .automaticReArm)
        let left = Self.deadline.addingTimeInterval(1)
        session.leave(at: left)
        let clockSetBack = Self.deadline.addingTimeInterval(-86_400)
        guard case .admitted(.calibrates(let after)) = session.comeBack(at: clockSetBack) else { return XCTFail("it calibrates again") }
        let second = try XCTUnwrap(session.startCalibrating(after: after, now: clockSetBack).admitted)
        XCTAssertNotEqual(second, first, "a run of its own")
        XCTAssertEqual(session.terms?.notMonitoredSince, left)
        session.leave(at: left.addingTimeInterval(600))
        session.comeBack(at: left.addingTimeInterval(900))
        XCTAssertEqual(session.terms?.notMonitoredSince, left, "the first time stands")
    }

    /// How long the wait was is measured on the clock no setting moves: past the countdown's end it is over, wherever the phone's clock stands by then,
    /// before the time of leaving, between that and the end, or after it. Red, before stage 7 came to it and again until it was measured so: the countdown went on.
    func testAWaitPastTheEndIsOverWhereverTheClockStands() throws {
        let left = Self.deadline.addingTimeInterval(-5)
        for clock in [-86_400.0, -4, -1, 3_600] {
            let back = ArmedSession.Moment(date: Self.deadline.addingTimeInterval(clock), instant: ArmedSession.Moment.instant(of: left).advanced(by: .seconds(6)))
            var owners = self.session(at: .countdown).session
            owners.leave(at: left)
            XCTAssertEqual(owners.comeBack(at: back), .admitted(.stops), "the clock at the end and \(clock) s")
            var session = self.session(at: .countdown, origin: .automaticReArm).session
            session.leave(at: left)
            guard case .admitted(.calibrates(let after)) = session.comeBack(at: back) else { return XCTFail("it calibrates, the clock at the end and \(clock) s") }
            XCTAssertNotNil(session.startCalibrating(after: after, now: back.date).admitted, "the clock at the end and \(clock) s")
            XCTAssertEqual(session.terms?.notMonitoredSince, left)
        }
    }

    /// Back in time, the countdown goes on for what was left of it: its end stays where it was, or moves with a clock that was moved by a second or more.
    func testBackInTimeTheEndMovesWithTheClock() throws {
        let left = Self.deadline.addingTimeInterval(-5)
        for (clock, moves) in [(0.0, false), (0.9, false), (-0.9, false), (1.1, true), (-3, true), (-86_400, true), (86_400, true)] {
            for origin in [ArmOrigin.ownerTap, .automaticReArm] {
                var session = self.session(at: .countdown, origin: origin).session
                session.leave(at: left)
                let back = ArmedSession.Moment(date: left.addingTimeInterval(3 + clock), instant: ArmedSession.Moment.instant(of: left).advanced(by: .seconds(3)))
                XCTAssertEqual(session.comeBack(at: back), .admitted(.countsDown), "moved by \(clock) s")
                let end = try XCTUnwrap(session.countdownEndsAt)
                XCTAssertEqual(end.timeIntervalSince(Self.deadline), moves ? clock : 0, accuracy: 0.001, "moved by \(clock) s")
                XCTAssertNil(session.terms?.notMonitoredSince, "nothing was missed")
            }
        }
    }

    /// A disarm that has begun ends the wait too: no return brings an arm back after it.
    func testNoReturnBringsAnEndingArmBack() {
        var session = session(at: .countdown).session
        session.leave(at: Self.noon)
        session.stopsCounting()
        XCTAssertEqual(session.comeBack(at: Self.deadline.addingTimeInterval(60)), .refused(.notAway))
        session.end(at: Self.noon)
        XCTAssertEqual(session.comeBack(at: Self.deadline.addingTimeInterval(60)), .refused(.notAway))
        XCTAssertEqual(session.phase, .disarmed)
    }

    /// The disarm is never refused, from no stage, and always leads to disarmed.
    func testTheEndIsNeverRefused() {
        for stage in Self.stages {
            var (session, _) = session(at: stage)
            XCTAssertEqual(session.phase, stage, "at \(stage) - a control")
            session.stopsCounting()
            XCTAssertEqual(session.phase, stage, "at \(stage), the disarm begun: the screens show what they did")
            session.end(at: Self.noon)
            XCTAssertEqual(session.phase, .disarmed, "from \(stage)")
            XCTAssertNil(session.terms, "from \(stage): nothing of it is left")
            XCTAssertNil(session.watch, "from \(stage)")
        }
    }

    /// An arm waits for the Pro check: refused before it has answered, whatever it would say. Asked first and then made, the
    /// answer is the same.
    func testAnArmWaitsForTheProCheck() {
        var session = ArmedSession()
        XCTAssertEqual(session.refusalToBegin(proKnown: false), .proNotKnown)
        XCTAssertEqual(session.begin(origin: .ownerTap, proKnown: false, pro: true, brightness: 0.7), .refused(.proNotKnown))
        XCTAssertEqual(session, ArmedSession(), "nothing begun")
        XCTAssertNil(session.refusalToBegin(proKnown: true))
        XCTAssertNotNil(session.begin(origin: .ownerTap, proKnown: true, pro: true, brightness: 0.7).admitted)
        XCTAssertEqual(session.refusalToBegin(proKnown: true), .alreadyUnderWay)
    }

    // MARK: - What a move is admitted on

    /// The countdown ends at its own deadline and not before, and once. A tick of another countdown does nothing.
    func testACountdownEndsOnceAtItsOwnDeadline() {
        var (session, _) = session(at: .countdown)
        XCTAssertEqual(session.countdownEndsAt, Self.deadline)
        XCTAssertEqual(session.startCalibrating(after: Self.deadline, now: Self.deadline.addingTimeInterval(-0.1)),
                       .refused(.notThisCountdownsEnd), "a tick before the deadline")
        XCTAssertEqual(session.startCalibrating(after: Self.noon, now: Self.deadline.addingTimeInterval(60)),
                       .refused(.notThisCountdownsEnd), "an earlier countdown's tick")
        XCTAssertEqual(session.phase, .countdown, "it still runs")
        XCTAssertNotNil(session.startCalibrating(after: Self.deadline, now: Self.deadline.addingTimeInterval(0.1)).admitted)
        XCTAssertNil(session.countdownEndsAt)
        XCTAssertEqual(session.startCalibrating(after: Self.deadline, now: Self.deadline.addingTimeInterval(0.2)),
                       .refused(.notThisCountdownsEnd), "a second tick past the end")
    }

    /// A second Start countdown leaves the first one's deadline as it is.
    func testASecondStartKeepsTheFirstDeadline() {
        var (session, _) = session(at: .countdown)
        XCTAssertEqual(session.startCountdown(endsAt: Self.deadline.addingTimeInterval(30)), .refused(.notOnTheFirstScreen))
        XCTAssertEqual(session.countdownEndsAt, Self.deadline)
    }

    /// A calibration leads to one armed session, and only its own: not a second time, and not for a later attempt.
    func testACalibrationGoesLiveOnce() throws {
        let (calibrating, run) = session(at: .calibrating)
        var first = calibrating
        XCTAssertTrue(first.isCalibrating(run: run))
        XCTAssertNil(first.refusalToGoLive(run: run))
        XCTAssertEqual(first.goLive(run: run, as: Self.watch), .admitted(Self.watch))
        XCTAssertFalse(first.isCalibrating(run: run))
        let another = ArmedSession.Watch(id: UUID(), since: Self.noon)
        XCTAssertEqual(first.goLive(run: run, as: another), .refused(.notThisCalibration), "the same run again")
        XCTAssertEqual(first.watch, Self.watch, "the live session keeps its ID and its start")
        first.end(at: Self.noon)
        let (again, nextRun) = session(at: .calibrating, from: first)
        var next = again
        XCTAssertNotEqual(nextRun, run, "each calibration is a run of its own")
        XCTAssertEqual(next.refusalToGoLive(run: run), .notThisCalibration)
        XCTAssertEqual(next.goLive(run: run, as: another), .refused(.notThisCalibration), "the earlier attempt's run")
        XCTAssertEqual(next.phase, .calibrating)
    }

    /// An answer brings back its own session alone: one that ended meanwhile, with another armed and answering since, is let be.
    func testAnAnswerBringsBackItsOwnSessionAlone() throws {
        var (session, _) = session(at: .watching)
        let old = try XCTUnwrap(session.respond().admitted, "answering - a control")
        session.stopsCounting()
        XCTAssertEqual(session.returnToWatching(after: old), .refused(.notThisSessionsAnswer), "the disarm has begun")
        session.end(at: Self.noon)
        XCTAssertEqual(session.returnToWatching(after: old), .refused(.notThisSessionsAnswer), "disarmed")
        var (next, _) = self.session(at: .responding, from: session)
        XCTAssertNotEqual(next.number, old, "a number of its own")
        XCTAssertEqual(next.refusalToReturn(after: old), .notThisSessionsAnswer)
        XCTAssertEqual(next.returnToWatching(after: old), .refused(.notThisSessionsAnswer), "the next session goes on answering")
        XCTAssertEqual(next.phase, .responding)
        XCTAssertNotNil(next.returnToWatching(after: next.number).admitted, "its own answer brings it back")
    }

    // MARK: - What it holds

    /// A live session always has its ID and its start, in each of its parts, and the same ones. Before it goes live there is
    /// neither.
    func testALiveSessionAlwaysHasItsIDAndItsStart() {
        for stage in Self.stages {
            let (session, _) = session(at: stage)
            XCTAssertEqual(session.phase, stage, "at \(stage) - a control")
            XCTAssertEqual(session.watch, stage.isLive ? Self.watch : nil, "at \(stage)")
        }
    }

    /// What the owner armed with is held from the first screen to the disarm, whatever changes meanwhile.
    func testTheTermsOfAnArmAreHeldToItsEnd() {
        var session = ArmedSession()
        session.begin(origin: .automaticReArm, proKnown: true, pro: false, brightness: 0.35)
        for stage in Self.stages where stage != .disarmed {
            XCTAssertEqual(session.phase, stage, "at \(stage) - a control")
            XCTAssertEqual(session.terms?.origin, .automaticReArm, "at \(stage)")
            XCTAssertEqual(session.terms?.pro, false, "at \(stage)")
            XCTAssertEqual(session.terms?.brightness, 0.35, "at \(stage)")
            switch stage {
            case .guidedAccessCheck: session.startCountdown(endsAt: Self.deadline)
            case .countdown: session.startCalibrating(after: Self.deadline, now: Self.deadline)
            case .calibrating: session.goLive(run: 1, as: Self.watch)
            case .card: session.goCovert()
            default: session.respond()
            }
        }
    }

    /// A lift of the Guided Access requirement is for one attempt: it goes with it, and the next begins without.
    func testALiftIsForOneAttempt() {
        var session = ArmedSession()
        session.setGuidedAccessLift(true)
        XCTAssertEqual(session, ArmedSession(), "with no attempt there is nothing to lift")
        session.begin(origin: .ownerTap, proKnown: true, pro: true, brightness: 0.7)
        XCTAssertEqual(session.terms?.guidedAccessLifted, false)
        session.setGuidedAccessLift(true)
        XCTAssertEqual(session.terms?.guidedAccessLifted, true)
        session.startCountdown(endsAt: Self.deadline)
        XCTAssertEqual(session.terms?.guidedAccessLifted, true, "through its countdown")
        session.setGuidedAccessLift(false)
        XCTAssertEqual(session.terms?.guidedAccessLifted, false, "and taken back when the arming screen goes")
        XCTAssertEqual(session.phase, .countdown, "the countdown goes on")
        session.setGuidedAccessLift(true)
        session.end(at: Self.noon)
        session.begin(origin: .ownerTap, proKnown: true, pro: true, brightness: 0.7)
        XCTAssertEqual(session.terms?.guidedAccessLifted, false, "the next attempt asks again")
    }

    // MARK: - The end

    /// As a disarm begins, the attempt's number, its Pro, its origin and its lift count no more, so nothing late takes them for
    /// its own. Its ID, its start and its brightness are still to be read, for what the disarm writes.
    func testAsADisarmBeginsTheTermsCountNoMore() {
        for stage in Self.stages where stage != .disarmed {
            var (session, _) = session(at: stage)
            let number = session.number
            XCTAssertEqual(session.currentTerms?.number, number, "at \(stage) - a control")
            let before = session
            session.stopsCounting()
            XCTAssertNil(session.currentTerms, "at \(stage)")
            XCTAssertNotEqual(session.number, number, "at \(stage)")
            XCTAssertEqual(session.terms?.brightness, 0.7, "at \(stage)")
            XCTAssertEqual(session.watch, before.watch, "at \(stage)")
            XCTAssertTrue(session.looksTheSame(as: before), "at \(stage): nothing to tell the screens")
        }
    }

    /// Once a disarm has begun, no move is admitted from the stage it is made at: each is refused for its own reason and changes
    /// nothing. Red: a countdown, a calibration and going live were.
    func testNothingBeginsInASessionThatIsEnding() {
        for (move, row) in zip(Self.moves, Self.admitted) where row.from != .disarmed {
            var (ending, run) = session(at: row.from)
            let number = ending.number
            ending.stopsCounting()
            let before = ending
            // An answer is asked for under the number it began with, as it would be.
            let refused = row.move == .returnToWatching ? Self.refusal(ending.returnToWatching(after: number)) : move.make(&ending, run)
            XCTAssertEqual(refused, row.otherwise, "\(row.move), at \(row.from)")
            XCTAssertEqual(ending, before, "\(row.move), at \(row.from), changes nothing")
        }
        var (first, _) = session(at: .guidedAccessCheck)
        first.stopsCounting()
        XCTAssertEqual(first.refusalToStartCountdown, .notOnTheFirstScreen, "asked first, the same answer")
        var (calibrating, run) = session(at: .calibrating)
        calibrating.stopsCounting()
        XCTAssertEqual(calibrating.refusalToGoLive(run: run), .notThisCalibration, "asked first, the same answer")
        XCTAssertEqual(calibrating.refusalToBegin(proKnown: true), .alreadyUnderWay, "and an arm waits for its end")
    }

    /// No two attempts share a number, a cancelled one's included, and while disarmed the number is no attempt's that has been.
    func testEachAttemptHasANumberOfItsOwn() {
        var session = ArmedSession()
        var numbers: [Int] = []
        for _ in 0..<3 {
            XCTAssertFalse(numbers.contains(session.number), "disarmed")
            session.begin(origin: .ownerTap, proKnown: true, pro: true, brightness: 0.7)
            numbers.append(session.terms?.number ?? -1)
            session.stopsCounting()
            session.end(at: Self.noon)
        }
        XCTAssertEqual(Set(numbers).count, 3)
        XCTAssertFalse(numbers.contains(-1), "each has one")
    }

    /// The last completed watch: from going live to the disarm. It stays through every later attempt, wherever that is
    /// cancelled, and only the next completed watch takes its place.
    func testTheLastCompletedWatchStaysThroughEveryAttempt() {
        var session = ArmedSession()
        XCTAssertNil(session.end(at: Self.noon), "from disarmed no watch is invented")
        XCTAssertNil(session.lastCompleted)
        (session, _) = self.session(at: .watching)
        let end = Self.watch.since.addingTimeInterval(3600)
        let completed = ArmedSession.Finished(start: Self.watch.since, end: end)
        XCTAssertNil(session.lastCompleted, "not before the disarm")
        XCTAssertEqual(session.end(at: end), completed)
        XCTAssertEqual(session.lastCompleted, completed)
        for stage in [SessionPhase.guidedAccessCheck, .countdown, .calibrating] {
            (session, _) = self.session(at: stage, from: session)
            XCTAssertEqual(session.phase, stage, "at \(stage) - a control")
            XCTAssertEqual(session.lastCompleted, completed, "at \(stage)")
            XCTAssertNil(session.end(at: end.addingTimeInterval(60)), "cancelled at \(stage): no watch")
            XCTAssertEqual(session.lastCompleted, completed, "cancelled at \(stage)")
        }
        let later = ArmedSession.Watch(id: UUID(), since: end.addingTimeInterval(120))
        (session, _) = self.session(at: .card, from: session, as: later)
        XCTAssertEqual(session.lastCompleted, completed, "live again: still the last completed one")
        session.end(at: end.addingTimeInterval(180))
        XCTAssertEqual(session.lastCompleted, ArmedSession.Finished(start: later.since, end: end.addingTimeInterval(180)))
    }

    // MARK: - The two copies of its ID

    /// The published name and the heartbeats' session are the live session's own ID, or none. Each that differs is said by
    /// itself, another session's ID included; the heartbeats are asked where they begin and end.
    func testACopyThatDiffersIsSaid() {
        let (live, _) = session(at: .card)
        let id = Self.watch.id
        let other = UUID()
        func says(_ session: ArmedSession, _ move: ArmedMove, name: UUID?, beats: UUID?) -> [String] {
            ArmedSessionCopies(name: name, heartbeats: beats).disagreements(with: session, after: move)
        }
        XCTAssertEqual(says(live, .goLive, name: id, beats: id), [], "live, and each says so")
        XCTAssertEqual(says(ArmedSession(), .end, name: nil, beats: nil), [], "disarmed, and each says so")
        XCTAssertEqual(says(live, .goCovert, name: nil, beats: id), ["the live session is \(id.uuidString); its name says none"])
        XCTAssertEqual(says(live, .goCovert, name: other, beats: id),
                       ["the live session is \(id.uuidString); its name says \(other.uuidString)"])
        XCTAssertEqual(says(live, .goLive, name: id, beats: nil),
                       ["the live session is \(id.uuidString); the heartbeats run for none"])
        XCTAssertEqual(says(ArmedSession(), .end, name: nil, beats: id),
                       ["the live session is none; the heartbeats run for \(id.uuidString)"])
        XCTAssertEqual(says(live, .respond, name: id, beats: nil), [], "asked at go-live and at the end alone")
    }
}
