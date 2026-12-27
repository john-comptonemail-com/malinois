//
//  Item290ArmedAnswerTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 4 (docs/design/1.17/armed-session.md, Appendices A and D; ADR 0122): the one start of
//  an answer. A trip, a flood's first trip and a wrong PIN on the armed screen's pad begin alike, from the "Calibrated" card and from
//  the armed screen, and each keeps what is its own. Guards: so it was before. That there is one start in the code is the static
//  rule "one-place" (tools/release/lib/static_rules.py).
//

import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item290ArmedAnswerTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Answer")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// What is answered.
    private enum Kind: CaseIterable { case trip, floodsFirst, wrongPIN }

    /// It happens on `phone`. For a flood, its tripwire has tripped just as often before as is still no flood.
    private func happens(_ kind: Kind, on phone: Item290ArmedPhone) {
        switch kind {
        case .trip:
            phone.engine.handleTrip(.motion)
        case .floodsFirst:
            phone.engine.tripResponder.sensorTripTimes[.motion] = Array(repeating: Date(), count: MonitoringEngine.floodTripThreshold)
            phone.engine.handleTrip(.motion)
        case .wrongPIN:
            phone.engine.noteWrongDisarmPIN()
        }
    }

    /// The incidents in the log now: the phones of one test share it.
    private func incidents(_ phone: Item290ArmedPhone) -> Set<UUID> { Set(Item290ArmedRig.incidents(phone.store).map(\.id)) }

    /// The one record of what happened since the log had `earlier`, once the phone watches again.
    private func record(on phone: Item290ArmedPhone, since earlier: Set<UUID>, _ place: String, line: UInt = #line) throws -> Event {
        func new() -> [Event] { Item290ArmedRig.incidents(phone.store).filter { !earlier.contains($0.id) } }
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed && new().count == 1 }, timeout: 5),
                      "\(place): recorded, and watching again - a control", line: line)
        return try XCTUnwrap(new().first, "\(place): its record - a control", line: line)
    }

    /// Whichever it is, and whether the "Calibrated" card is still up or the phone already watches: the card goes first, the answer is
    /// under way in the same step, what joined an earlier answer of this session is not on its record, another session's waits for its
    /// own, and the record names the session. A flood's later photos are timed from its first, and nothing else sets that time.
    func testEachKindOfAnswerBeginsAlike() throws {
        for stage in [SessionPhase.card, .watching] {
            for kind in Kind.allCases {
                let place = "\(kind), at \(stage)"
                let phone = Item290ArmedRig.phone(at: stage)
                let responder = phone.engine.tripResponder
                let session = phone.engine.armSession
                let name = try XCTUnwrap(phone.engine.liveArmedSession, "\(place): live - a control").uuidString
                let known = incidents(phone)
                responder.tripsDuringCapture = [session: [.audio], session - 1: [.power]]
                responder.wrongPINsDuringCapture = [session: 3, session - 1: 2]
                phone.engine.lastTriggerDate = nil
                var phases: [SessionPhase] = []
                let listening = phone.engine.armedSessionToldForTesting.sink { phases.append($0.phase) }
                happens(kind, on: phone)
                listening.cancel()
                XCTAssertEqual(phases, stage == .card ? [.watching, .responding] : [.responding], place)
                XCTAssertNotNil(phone.engine.lastTriggerDate, "\(place): its time is taken")
                XCTAssertNil(responder.tripsDuringCapture[session], "\(place): no trip of an earlier answer")
                XCTAssertNil(responder.wrongPINsDuringCapture[session], "\(place): no wrong PIN of one")
                XCTAssertEqual(responder.tripsDuringCapture[session - 1], [.power], "\(place): another session's trips wait for its own")
                XCTAssertEqual(responder.wrongPINsDuringCapture[session - 1], 2, "\(place): and its wrong PINs")
                XCTAssertEqual(responder.lastFloodCapture != nil, kind == .floodsFirst, "\(place): a flood's photos are timed from its first")
                let record = try record(on: phone, since: known, place)
                XCTAssertEqual(record.armedSession, name, place)
                XCTAssertEqual(record.triggeredSensors, kind == .wrongPIN ? [.touch] : [.motion], place)
                XCTAssertEqual(record.wrongPINCount, kind == .wrongPIN ? 1 : nil, place)
                XCTAssertEqual(record.sustainedCount, kind == .floodsFirst ? 1 : nil, place)
                phone.engine.disarm()
            }
        }
    }

    /// A trip's record begins with the earliest of the trips it answers; a wrong PIN's with the wrong PIN, and it takes none of them.
    func testEachKindOfAnswerKeepsItsOwnTime() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.correlationWindow = 30
        for kind in Kind.allCases {
            let phone = Item290ArmedRig.phone(timing: timing)
            Item290ArmedRig.arm(phone)
            let earlier = Date().addingTimeInterval(-5)
            phone.engine.tripResponder.recentTrips = [.audio: earlier]
            let known = incidents(phone)
            let now = Date()
            happens(kind, on: phone)
            let record = try record(on: phone, since: known, "\(kind)")
            if kind == .wrongPIN {
                XCTAssertGreaterThanOrEqual(record.startDate, now, "\(kind): its own time")
                XCTAssertEqual(record.triggeredSensors, [.touch], "\(kind)")
            } else {
                XCTAssertEqual(record.startDate.timeIntervalSince(earlier), 0, accuracy: 0.01, "\(kind): the earliest trip's time")
                XCTAssertEqual(Set(record.triggeredSensors), [.audio, .motion], "\(kind)")
            }
            phone.engine.disarm()
        }
    }
}
