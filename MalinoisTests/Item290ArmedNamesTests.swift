//
//  Item290ArmedNamesTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 2 (docs/design/1.17/armed-session.md, section 3 and Appendix B): the three names
//  under which the app asks whether it is armed. Each name over every stage; every door a person or a sensor has, from every
//  stage; and the comparison once a move is complete, never midway, which stops a Debug build when it finds a difference.
//  Written before the names, red at that commit. Since stage 3 (ADR 0122) the names and the older fields are read from one
//  value, so what is still compared is the live session's ID with the two copies others keep of it.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290ArmedNamesTests: XCTestCase {
    /// "Before you arm"'s parts, acknowledged here, so that Start countdown starts it; the last comes with 1.17's small fixes.
    nonisolated private static let briefings = ["Disarm", "GuidedAccess", "VoiceControl", "SideButton", "NoDelete", "EmergencyCalls"]
        .map { "com.malinois.onboarding.acknowledged\($0)Briefing" }
    // Read and written by setUp and tearDown alone, which XCTest runs on the main thread, one test at a time.
    nonisolated(unsafe) private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Names")
        for key in Self.briefings {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    override func tearDown() {
        for key in Self.briefings {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        saved = [:]
        TestIsolation.tearDown()
        super.tearDown()
    }

    nonisolated private static let stages: [SessionPhase] = [.disarmed, .guidedAccessCheck, .countdown, .calibrating, .card, .watching,
                                                             .responding]

    // MARK: - The names

    /// Each name over every stage (Appendix B).
    func testEachNameOverEveryStage() {
        let expected: [(SessionPhase, underWay: Bool, begun: Bool, live: Bool)] = [
            (.disarmed, false, false, false), (.guidedAccessCheck, true, false, false), (.countdown, true, true, false),
            (.calibrating, true, true, false), (.card, true, true, true), (.watching, true, true, true),
            (.responding, true, true, true)
        ]
        XCTAssertEqual(expected.map { $0.0 }, Self.stages, "every stage - a control")
        for (stage, underWay, begun, live) in expected {
            XCTAssertEqual(stage.isUnderWay, underWay, "under way: \(stage)")
            XCTAssertEqual(stage.countdownHasBegun, begun, "the countdown has begun: \(stage)")
            XCTAssertEqual(stage.isLive, live, "live: \(stage)")
        }
    }

    /// Each name answers as the ways it replaces do, whatever the state and whether a start is set: what lets a place change its
    /// question and nothing else.
    func testEachNameAnswersAsTodaysWaysDo() {
        for state in [MonitoringState.disarmed, .guidedAccessCheck, .arming, .calibrating, .armed, .triggered] {
            for started in [false, true] {
                let phase = SessionPhase(state: state, sensorsStarted: started)
                XCTAssertEqual(phase.isUnderWay, state != .disarmed, "\(state), started \(started)")
                XCTAssertEqual(phase.countdownHasBegun, state.isActive, "\(state), started \(started)")
                XCTAssertEqual(phase.countdownHasBegun, !(state == .disarmed || state == .guidedAccessCheck), "\(state), started \(started)")
                XCTAssertEqual(phase.isLive, phase.sensorsRunning, "\(state), started \(started)")
            }
        }
    }

    // MARK: - Every door from every stage

    /// What a person or a sensor can do, and where it leads from each stage. A refused door changes nothing and is quiet. (The moves
    /// that only time makes, calibration, go-live, the card's end and the end of an answer, are in the walk below.)
    private static let doors: [(name: String, open: @MainActor (MonitoringEngine) -> Void)] = [
        ("the ARM tap", { $0.beginArming() }),
        ("Start countdown", { $0.startCountdownTapped() }),
        ("a trip", { $0.handleTrip(.touch) }),
        ("a wrong PIN", { $0.noteWrongDisarmPIN() }),
        ("Cancel", { $0.cancelArming() }),
        ("the right PIN", { $0.disarm() })
    ]
    private static let leadsTo: [(from: SessionPhase, to: [SessionPhase])] = [
        (.disarmed, [.guidedAccessCheck, .disarmed, .disarmed, .disarmed, .disarmed, .disarmed]),
        (.guidedAccessCheck, [.guidedAccessCheck, .countdown, .guidedAccessCheck, .guidedAccessCheck, .disarmed, .disarmed]),
        (.countdown, [.countdown, .countdown, .countdown, .countdown, .disarmed, .disarmed]),
        (.calibrating, [.calibrating, .calibrating, .calibrating, .calibrating, .disarmed, .disarmed]),
        (.card, [.card, .card, .responding, .responding, .card, .disarmed]),
        (.watching, [.watching, .watching, .responding, .responding, .watching, .disarmed]),
        (.responding, [.responding, .responding, .responding, .responding, .responding, .disarmed])
    ]

    /// Every door from every stage: 42. The names follow, and the copies of the session's ID agree.
    func testEveryDoorFromEveryStage() {
        XCTAssertEqual(Self.leadsTo.map { $0.from }, Self.stages, "every stage - a control")
        for (stage, ends) in Self.leadsTo {
            for (door, end) in zip(Self.doors, ends) {
                let phone = Item290ArmedRig.phone(at: stage)
                var found: [String] = []
                phone.engine.moveComparedForTesting = { _, disagreements in found += disagreements }
                door.open(phone.engine)
                XCTAssertEqual(phone.engine.sessionPhase, end, "\(door.name), at \(stage)")
                XCTAssertEqual(found, [], "\(door.name), at \(stage): the copies of its ID agree")
                phone.camera.releaseStills()
                phone.engine.disarm()
            }
        }
    }

    // MARK: - The comparison

    /// One arm, a trip and the disarm: each of the eight moves is compared once, when it is complete, at the stage it leads to, and
    /// the copies of the session's ID agree with it. Midway they need not: at go-live the session has its ID before its name is out.
    func testEachMoveIsComparedWhenItIsComplete() {
        let phone = Item290ArmedRig.phone()
        var heard: [String] = []
        phone.engine.moveComparedForTesting = { [weak engine = phone.engine] move, disagreements in
            heard.append("\(move): \(engine?.sessionPhase ?? .disarmed)" + disagreements.map { "; " + $0 }.joined())
        }
        Item290ArmedRig.arm(phone)
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3), "answered - a control")
        phone.engine.disarm()
        XCTAssertEqual(heard, ["begin: guidedAccessCheck", "startCountdown: countdown", "startCalibrating: calibrating", "goLive: card",
                               "goCovert: watching", "respond: responding", "returnToWatching: watching", "end: disarmed"])
    }

    /// A trip under the "Calibrated" card ends the card first: two moves, each compared.
    func testATripUnderTheCardIsTwoMoves() {
        let phone = Item290ArmedRig.phone(at: .card)
        var heard: [ArmedMove] = []
        phone.engine.moveComparedForTesting = { move, _ in heard.append(move) }
        phone.engine.handleTrip(.motion)
        XCTAssertEqual(heard, [.goCovert, .respond])
        phone.engine.disarm()
    }

    /// The session's published name lost while armed: the next move says so (it would stop a Debug build), and the phone goes on. It
    /// answers the trip, still says that it is live, and the right PIN still ends it.
    func testAfterADisagreementTheSessionGoesOn() throws {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        var found: [String] = []
        phone.engine.moveComparedForTesting = { move, disagreements in found += disagreements.map { "\(move): \($0)" } }
        let id = try XCTUnwrap(phone.engine.liveArmedSession, "its name is out - a control").uuidString
        phone.engine.liveArmedSession = nil
        phone.engine.handleTrip(.motion)
        XCTAssertEqual(found, ["respond: the live session is \(id); its name says none"])
        XCTAssertTrue(phone.engine.isLive, "live all the same")
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3), "the trip is answered")
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).count, 1, "and recorded")
        phone.engine.disarm()
        XCTAssertEqual(found.last, "returnToWatching: the live session is \(id); its name says none", "and at the end all agree again")
        XCTAssertFalse(phone.engine.isUnderWay)
    }
}
