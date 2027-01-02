//
//  Item290EveryOrderPromisesTests.swift
//  MalinoisTests
//
//  The questions of `EveryOrderPromises` themselves, on logs that are made up: of a right one none complains, and each notices its own fault. A question
//  that never complained would pass in every order. And `EveryOrderStops`: it sees a change to an event that is in the log already.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290EveryOrderPromisesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisEveryOrderPromises")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Logs that are made up

    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let session = UUID()

    private func entry(_ kind: String, id: UUID = UUID(), after minutes: Double = 1) -> Event {
        let at = Self.start.addingTimeInterval(minutes * 60)
        var event = Event(id: id, startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending, stateChange: kind)
        event.armedSession = session.uuidString
        return event
    }

    private func incident(_ sensors: [SensorType] = [.motion], pins: Int? = nil, trips: Int? = nil, id: UUID = UUID(), after minutes: Double = 5) -> Event {
        let at = Self.start.addingTimeInterval(minutes * 60)
        var event = Event(id: id, startDate: at, endDate: at, triggeredSensors: sensors, cloudSyncState: .pending, sustainedCount: trips, wrongPINCount: pins)
        event.armedSession = session.uuidString
        return event
    }

    private func stop(_ cause: InterruptionCause?, after minutes: Double = 9) -> Event {
        let at = Self.start.addingTimeInterval(minutes * 60)
        var event = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending, interrupted: true, interruptionCause: cause?.rawValue)
        event.armedSession = session.uuidString
        return event
    }

    private var armed: Event { entry("armed", id: session, after: 0) }

    /// An armed phone with `log` on top of its "armed".
    private func watching(_ log: [Event] = [], _ change: (inout EveryOrderMoment) -> Void = { _ in }) -> EveryOrderMoment {
        var moment = EveryOrderMoment(log: log + [armed], phase: .watching, session: session)
        change(&moment)
        return moment
    }

    /// The same, disarmed, with Home as the app makes it of that log.
    private func disarmed(_ log: [Event]) -> EveryOrderMoment {
        let all = log + [armed]
        return EveryOrderMoment(log: all, home: HomeAfterDisarm(log: all, seen: [], state: .whole, reArmNotice: false).lines)
    }

    private func broken(_ thing: EveryOrderThing, _ was: EveryOrderMoment, _ now: EveryOrderMoment, before: EveryOrderTruth = .init(),
                        _ truth: (inout EveryOrderTruth) -> Void = { _ in }) -> [String] {
        var after = before
        truth(&after)
        return EveryOrderPromises(thing, was: was, now: now, before: before, truth: after).broken
    }

    // MARK: - Each promise

    func testAnAbsenceAndItsLength() {
        let away = stop(.backgrounded), resumed = entry(Event.resumedKind(seconds: 90))
        let left = watching([away]) { $0.onScreen = false }
        XCTAssertEqual(broken(.malinoisLeaves, watching(), left) { $0.absences = 1 }, [])
        XCTAssertEqual(broken(.malinoisLeaves, watching(), watching { $0.onScreen = false }) { $0.absences = 1 }, ["Promise 1: an absence is told 0 times"])
        XCTAssertEqual(broken(.malinoisLeaves, watching(), watching { $0.onScreen = false }) { $0.absences = 6 }, ["Promise 1: the sixth absence has no entry, or two"])
        XCTAssertEqual(broken(.malinoisLeaves, watching(), watching { $0.onScreen = false }) { $0.absences = 7 }, [], "the end of the armed session tells of it")
        XCTAssertEqual(broken(.malinoisIsBack, left, watching([resumed, away])) { $0.seconds = 90 }, [])
        XCTAssertEqual(broken(.malinoisIsBack, left, watching([away])), ["Promise 1: the length of an absence is told 0 times"])
        let deaf = watching([away]) { ($0.onScreen, $0.returnsToldOf) = (false, 1) }
        XCTAssertEqual(broken(.malinoisIsBack, deaf, watching([resumed, away]) { $0.returnsToldOf = 1 }) { $0.seconds = 90 },
                       ["Promise 10: after the return a tripwire goes on as if nobody had been away"])
        XCTAssertEqual(broken(.malinoisIsBack, deaf, watching([resumed, away]) { $0.returnsToldOf = 2 }) { $0.seconds = 90 }, [])
        XCTAssertEqual(broken(.malinoisIsBack, left, watching([resumed, away])) { $0.seconds = 3_690 },
                       ["Promise 9: an absence of 3690 seconds is told as one of 90"])
    }

    /// The entry on all absences of an armed session, from the sixth on: at its disarm, and at the start after a stop.
    func testMoreThanFiveAbsencesAreSummedUp() {
        let end = entry("disarmed", after: 60), six = EveryOrderTruth(absences: 6, secondsAway: 540, secondsAwayAndBack: 450)
        func summary(_ times: Int = 6, _ seconds: Int = 540) -> Event { entry(Event.timeAwayKind(times: times, seconds: seconds), after: 60) }
        func atTheDisarm(_ log: [Event], _ truth: EveryOrderTruth) -> [String] {
            broken(.theRightPIN, watching(), disarmed(log), before: truth) { $0.unread.disarms = 1 }
        }
        XCTAssertEqual(atTheDisarm([end, summary()], six), [])
        XCTAssertEqual(atTheDisarm([end], six), ["Promise 1: 6 absences are summed up 0 times, or under another armed session's name"])
        XCTAssertEqual(atTheDisarm([end, summary(), summary()], six), ["Promise 1: 6 absences are summed up 2 times, or under another armed session's name"])
        XCTAssertEqual(atTheDisarm([end, summary(5)], six), ["Promise 1: 6 absences are summed up as 5"])
        XCTAssertEqual(atTheDisarm([end, summary(6, 450)], six), ["Promise 9: absences of 540 to 540 seconds in all are summed up as 450"], "one that is still open counts")
        XCTAssertEqual(atTheDisarm([summary(), end], six), ["Promise 1: absences are summed up elsewhere than just before \"disarmed\""])
        let tooMany = ["Promise 7: absences are summed up that were five or fewer, or of no armed session that ends here"]
        XCTAssertEqual(atTheDisarm([end, summary(5)], EveryOrderTruth(absences: 5, secondsAway: 540)), tooMany)
        XCTAssertEqual(broken(.theNetwork, watching(), watching([summary()]), before: six), ["Promise 7: something is told that was not: timeAway"], "it is not over")
        var another = summary()
        another.armedSession = UUID().uuidString
        XCTAssertEqual(atTheDisarm([end, another], six), ["Promise 1: 6 absences are summed up 1 times, or under another armed session's name"])

        func atAStart(_ log: [Event]) -> [String] {
            let armsAgain = EveryOrderMoment(log: log + [stop(.terminated), armed], phase: .countdown, isAReArm: true)
            return broken(.closedAndOpened, watching(), armsAgain, before: six) { $0.unread.stops = 1 }
        }
        func atLeast(_ seconds: Int) -> Event { entry(Event.timeAwayBeforeStopKind(times: 6, seconds: seconds), after: 60) }
        XCTAssertEqual(atAStart([atLeast(450)]), [], "the last one's end is not known")
        XCTAssertEqual(atAStart([atLeast(540)]), [])
        XCTAssertEqual(atAStart([atLeast(360)]), ["Promise 9: absences of 450 to 540 seconds in all are summed up as 360"])
        XCTAssertEqual(atAStart([atLeast(600)]), ["Promise 9: absences of 450 to 540 seconds in all are summed up as 600"])
        XCTAssertEqual(atAStart([]), ["Promise 1: 6 absences are summed up 0 times, or under another armed session's name"])
        XCTAssertEqual(atAStart([summary()]), ["Promise 7: something is told that was not: timeAway"], "that one is the disarm's")
    }

    func testAStop() {
        let armsAgain = EveryOrderMoment(log: [stop(.terminated), armed], phase: .countdown, isAReArm: true)
        XCTAssertEqual(broken(.closedAndOpened, watching(), armsAgain) { $0.unread.stops = 1 }, [])
        XCTAssertEqual(broken(.restarted, watching(), armsAgain) { $0.unread.stops = 1 }, ["Promise 7: a stop is told with another cause"])
        let nothing = broken(.closedAndOpened, watching(), EveryOrderMoment(log: [armed]))
        XCTAssertEqual(nothing, ["Promise 6: an armed session has no end", "Promise 2: a stop is not told", "Promise 2: after a stop the phone neither arms itself again nor says why not"])
        XCTAssertTrue(broken(.aTrip, watching(), EveryOrderMoment(log: [])).contains("Promises 1 to 3: an entry is gone from the log"))
    }

    /// What a full iPhone could not save is gone after a start, and the log says so once. The stop has an entry in any case, or the departure that is still there.
    func testAFullIPhone() {
        let full = EveryOrderTruth(isFull: true), said = entry("eventsNotSaved"), trip = incident(), away = stop(.backgrounded), end = entry("disarmed", after: 60)
        func opened(_ was: EveryOrderMoment, _ log: [Event], _ truth: EveryOrderTruth = EveryOrderTruth(isFull: true)) -> [String] {
            broken(.closedAndOpened, was, EveryOrderMoment(log: log, phase: .countdown, isAReArm: true), before: truth) { $0.unread.stops = 1 }
        }
        XCTAssertEqual(opened(watching([trip]), [said, stop(.terminated), armed]), [EveryOrderKnown.fullIPhone])
        XCTAssertEqual(opened(watching([trip]), [stop(.terminated), armed]), ["Promises 1 to 3: entries are gone from the log, and it says so 0 times"])
        XCTAssertEqual(opened(watching([trip]), [said, stop(.terminated), armed], .init()), ["Promises 1 to 3: an entry is gone from the log"], "only a full iPhone loses one")
        XCTAssertEqual(opened(watching([trip]), [said, stop(.terminated), armed], EveryOrderTruth(saved: [trip.id], isFull: true)),
                       ["Promises 1 to 3: an entry is gone from the log"], "it was on the storage")
        XCTAssertEqual(opened(watching([trip]), [said, stop(.terminated), trip, armed]), ["Promise 7: the log says that events may be missing, and none is"])
        let left = watching([away]) { $0.onScreen = false }
        XCTAssertEqual(opened(left, [away, armed]), [], "the departure is there and stands for the stop")
        XCTAssertEqual(opened(left, [stop(.terminated), away, armed]), ["Promise 7: a stop is told 1 times, or beside its departure"])
        XCTAssertEqual(opened(left, [stop(.terminated), away, armed], EveryOrderTruth(hasLeftWhileFull: true)), [EveryOrderKnown.toldAfterRoom], "saved once there was room")
        XCTAssertEqual(opened(left, [stop(.terminated), stop(.terminated), away, armed], EveryOrderTruth(hasLeftWhileFull: true)),
                       ["Promise 6: an armed session has 2 ends", "Promise 7: a stop is told 2 times, or beside its departure"], "once, and no more")
        XCTAssertEqual(opened(left, [said, stop(.terminated), armed]), [EveryOrderKnown.fullIPhone], "it is gone, and the stop is told in its place")
        XCTAssertEqual(opened(left, [said, stop(.terminated), stop(.terminated), armed]),
                       [EveryOrderKnown.fullIPhone, "Promise 6: an armed session has 2 ends", "Promise 7: a stop is told 2 times, or beside its departure"])
        // A quiet night whose "disarmed" is gone.
        let quiet = disarmed([end]), after = broken(.closedAndOpened, quiet, disarmed([said]), before: full) { $0.unread.disarms = 1 }
        XCTAssertEqual(after, [EveryOrderKnown.fullIPhone], "that entry stands for the end, and is Home's reason")
        var ofNobody = said
        ofNobody.armedSession = Event.noArmedSession
        XCTAssertEqual(broken(.closedAndOpened, quiet, disarmed([ofNobody]), before: full) { $0.unread.disarms = 1 },
                       [EveryOrderKnown.fullIPhone, "Promise 6: an armed session has no end"])
        XCTAssertEqual(broken(.closedAndOpened, quiet, disarmed([ofNobody]), before: full) { ($0.unread.disarms, $0.hasRefusedNewNames) = (1, true) },
                       [EveryOrderKnown.fullIPhone, EveryOrderKnown.noNewName], "its file could have no other name")
        XCTAssertTrue(broken(.closedAndOpened, quiet, disarmed([]), before: .init()) { ($0.unread.disarms, $0.hasRefusedNewNames) = (1, true) }
            .contains("Promise 6: an armed session has no end"), "only where the log says that some may be missing")
        var calm = disarmed([said])
        calm.home = [.noEvents]
        XCTAssertEqual(broken(.closedAndOpened, quiet, calm, before: full) { $0.unread.disarms = 1 },
                       [EveryOrderKnown.fullIPhone, "Promise 8: Home sounds calm though entries are gone from the log"])
    }

    func testATripAndAWrongPIN() {
        let trip = incident(), photo = EveryOrderTruth.Photo(of: trip.id)
        let answering = watching([trip]) { $0.phase = .responding }
        XCTAssertEqual(broken(.aTrip, watching(), answering) { $0.photo = photo }, [])
        XCTAssertEqual(broken(.aTrip, watching(), watching()), ["Promises 3 and 10: a trip has no trace"])
        XCTAssertEqual(broken(.aTrip, watching(), watching([trip])), ["Promise 10: a trip has an event, and nothing answers it"])
        var busy = trip
        busy.captureFailure = CaptureFailureReason.cameraBusy.rawValue
        XCTAssertEqual(broken(.aTrip, watching { $0.cameraIsTaken = true }, watching([busy])), [], "a late photo has the camera, and its event says so")
        XCTAssertEqual(broken(.aTrip, watching(), watching([busy])), ["Promise 10: a trip has an event, and nothing answers it"], "nothing had the camera")
        var elsewhere = incident([.touch], pins: 1)
        XCTAssertEqual(broken(.aWrongPIN, watching(), watching([elsewhere])), [])
        elsewhere.armedSession = UUID().uuidString
        XCTAssertEqual(broken(.aWrongPIN, watching(), watching([elsewhere])), ["Promise 3: a wrong PIN is no event of its own"], "of another armed session")
        XCTAssertEqual(broken(.aWrongPIN, watching(), watching()), ["Promise 3: a wrong PIN has no trace"])
    }

    /// While a photo is taken, another tripwire's name joins its event, and a wrong PIN is an event of its own.
    func testWhatComesDuringAPhoto() {
        let trip = incident(), named = incident([.motion, .touch], id: trip.id), typed = incident([.touch], pins: 1), photo = EveryOrderTruth.Photo(of: trip.id)
        func answering(_ log: [Event]) -> EveryOrderMoment { watching(log) { $0.phase = .responding } }
        XCTAssertEqual(broken(.anotherTripwire, answering([trip]), answering([named])) { $0.photo = photo }, [])
        XCTAssertEqual(broken(.anotherTripwire, answering([trip]), answering([trip])) { $0.photo = photo }, ["Promises 3 and 10: a trip has no trace"])
        XCTAssertEqual(broken(.aTrip, answering([trip]), answering([trip])) { $0.photo = photo }, [], "its name is there already")
        XCTAssertEqual(broken(.aWrongPIN, answering([trip]), answering([typed, named])), [])
        XCTAssertEqual(broken(.aWrongPIN, answering([trip]), answering([named])), ["Promise 3: a wrong PIN has no trace"])
        XCTAssertEqual(broken(.aWrongPIN, answering([trip]), answering([incident([.motion, .touch], pins: 1, id: trip.id)])),
                       ["Promise 3: a wrong PIN is no event of its own"])
        let joined = EveryOrderTruth(photo: .init(of: trip.id, trips: [.touch]))
        XCTAssertEqual(broken(.thePhotoEnds, answering([named]), watching([named]), before: joined) { $0.photo = nil }, [])
        XCTAssertEqual(broken(.thePhotoEnds, answering([trip]), watching([trip]), before: joined) { $0.photo = nil },
                       ["Promise 3: a trip that joined a photo is not on its event"])
        func again(_ event: Event) -> EveryOrderMoment { EveryOrderMoment(log: [stop(.terminated), event, armed], phase: .countdown, isAReArm: true) }
        XCTAssertEqual(broken(.closedAndOpened, answering([named]), again(named), before: joined), [])
        XCTAssertEqual(broken(.closedAndOpened, answering([named]), again(trip), before: joined), [Self.nameIsGone])
    }

    private static let nameIsGone = "Promise 3: the name of a tripwire that joined an event is gone after a stop"

    func testAFlood() {
        let flood = incident(trips: 11), more = incident(trips: 12, id: flood.id)
        let was = watching([flood]) { $0.flood = flood.id }
        XCTAssertEqual(broken(.aTrip, was, watching([more]) { $0.flood = flood.id }), [])
        XCTAssertEqual(broken(.aTrip, was, was), ["Promises 3 and 10: a trip has no trace"])
        let noTrace = "Promises 3 and 10: a trip has no trace", notAnswered = "Promise 10: a trip has an event, and nothing answers it", next = incident(trips: 1)
        func then(_ log: [Event]) -> EveryOrderMoment { watching(log) { $0.flood = flood.id } }
        XCTAssertEqual(broken(.aTrip, was, then([next, more])) { $0.photo = .init(of: next.id) }, [], "the flood's next photo has an event of its own")
        XCTAssertEqual(broken(.aTrip, was, then([next, more])), [notAnswered], "an event that is not that photo's")
        XCTAssertEqual(broken(.anotherTripwire, was, then([more])), [noTrace], "counted, and not named")
        XCTAssertEqual(broken(.anotherTripwire, was, then([incident([.motion, .touch], trips: 12, id: flood.id)])), [])
        XCTAssertEqual(broken(.aTrip, was, then([incident(trips: 13, id: flood.id)])), [noTrace], "one trip is counted once")
        XCTAssertEqual(broken(.aTrip, was, watching([incident(trips: 1), flood]) { $0.flood = flood.id }),
                       ["Promise 10: a trip has an event, and nothing answers it"], "not counted")
        let again = EveryOrderMoment(log: [stop(.terminated), flood, armed], phase: .countdown, isAReArm: true)
        XCTAssertEqual(broken(.closedAndOpened, watching([more]) { $0.flood = flood.id }, again), [EveryOrderKnown.floodsNumber])
        let named = incident([.motion, .touch], trips: 11, id: flood.id)
        XCTAssertEqual(broken(.closedAndOpened, watching([named]) { $0.flood = flood.id }, again), [Self.nameIsGone], "its number is right")
    }

    /// Only the right PIN and a stop end an armed session. A departure stands for an end only while nobody has come back from it.
    func testOnlyThePINEndsAnArmedSession() {
        let away = stop(.backgrounded), resumed = entry(Event.resumedKind(seconds: 90))
        let ends = "Promise 6: an armed session ended, and not by the PIN", noEnd = "Promise 6: an armed session has no end"
        func after(_ was: EveryOrderMoment, _ now: EveryOrderMoment, _ arm: EveryOrderTruth.Arm, isAReArm: Bool = false) -> [String] {
            broken(.theNetwork, was, now) { ($0.arm, $0.isAReArm) = (arm, isAReArm) }
        }
        func over(_ log: [Event]) -> EveryOrderMoment { EveryOrderMoment(log: log + [armed], home: [.readTheLog]) }
        XCTAssertEqual(after(watching([resumed, away]), over([resumed, away]), .live), [ends, noEnd])
        XCTAssertEqual(after(watching([away]) { $0.onScreen = false }, over([away]), .live), [ends], "still away: the departure is its end in the log")
        XCTAssertEqual(after(watching(), EveryOrderMoment(log: [armed], phase: .watching, session: UUID()), .live), ["Promise 6: an armed session goes on as another", noEnd])
        XCTAssertEqual(after(watching(), watching(), .live), [])
        XCTAssertEqual(after(EveryOrderMoment(), EveryOrderMoment(phase: .countdown), .disarmed), ["Promise 6: the phone arms itself, or is still armed, and nobody asked for it"])
        let countdown = EveryOrderMoment(phase: .countdown)
        XCTAssertEqual(after(countdown, EveryOrderMoment(), .countdown), ["Promise 5: a countdown ended, or went on, by itself"])
        XCTAssertEqual(after(countdown, EveryOrderMoment(phase: .calibrating), .countdown), ["Promise 5: a countdown ended, or went on, by itself"])
        XCTAssertEqual(after(countdown, countdown, .calibrationLeft), [])
        // The same departure, and Malinois ends the session with it: the log looks as it should.
        XCTAssertEqual(broken(.malinoisLeaves, watching(), over([away])) { ($0.arm, $0.absences) = (.live, 1) }, [ends])
        XCTAssertEqual(broken(.closedAndOpened, watching([resumed, away]), EveryOrderMoment(log: [resumed, away, armed], phase: .countdown, isAReArm: true)),
                       [noEnd, "Promise 2: a stop is not told"])
        XCTAssertEqual(after(EveryOrderMoment(phase: .countdown, isAReArm: true), EveryOrderMoment(), .countdown, isAReArm: true),
                       ["Promise 6: an automatic re-arm ended, and not by the PIN"])
        XCTAssertEqual(broken(.closedAndOpened, watching(), EveryOrderMoment(log: [stop(nil), armed], phase: .countdown, isAReArm: true)),
                       ["Promise 7: a stop is told with another cause"], "a cause that is not said")
    }

    /// An event says no less after a thing than before it, and one thing makes one event.
    func testNoEventLosesWhatItSaid() {
        let trip = incident(), less = "Promise 3: an event loses a tripwire, a wrong PIN or a count"
        let joined = EveryOrderTruth(photo: .init(of: trip.id, trips: [.touch])), named = watching([incident([.motion, .touch], id: trip.id)]) { $0.phase = .responding }
        XCTAssertEqual(broken(.thePhotoEnds, named, watching([incident([.touch], id: trip.id)]), before: joined) { $0.photo = nil }, [less], "the trip that began it")
        for (before, after) in [(incident(pins: 2, id: trip.id), incident(pins: 1, id: trip.id)), (incident(trips: 12, id: trip.id), incident(trips: 11, id: trip.id))] {
            XCTAssertEqual(broken(.theNetwork, watching([before]), watching([after])), [less])
            XCTAssertEqual(broken(.theNetwork, watching([after]), watching([before])), [], "more is not less")
        }
        XCTAssertEqual(broken(.aTrip, watching(), watching([incident(), trip]) { $0.phase = .responding }), ["Promise 7: one thing is told as 2 events"])
    }

    /// Only the right PIN makes an event the owner's.
    func testOnlyTheRightPINMarks() {
        let trip = incident(), end = entry("disarmed", after: 60)
        var its = trip
        its.ownerAttributed = true
        let early = "Promise 11: an event is marked as the owner's without the right PIN"
        XCTAssertEqual(broken(.theNetwork, watching([trip]), watching([its])), [early])
        XCTAssertEqual(broken(.theNetwork, watching([its]), watching([its])), [], "it was before")
        XCTAssertEqual(broken(.theRightPIN, watching([trip]), disarmed([end, its])), [])
    }

    func testArmingAndItsEnds() {
        let countdown = EveryOrderMoment(phase: .countdown), away = EveryOrderMoment(phase: .countdown, onScreen: false)
        XCTAssertEqual(broken(.theNextStep, away, EveryOrderMoment(phase: .calibrating, onScreen: false)), ["Promise 4: arming goes on while Malinois is off the screen"])
        let armed = entry("armed"), live = EveryOrderMoment(log: [armed], phase: .card, session: armed.id)
        XCTAssertEqual(broken(.theNextStep, EveryOrderMoment(phase: .calibrating), live), [])
        for step in [EveryOrderMoment(phase: .calibrating), countdown] {   // Malinois hasn't heard that it left
            let next = step.phase == .calibrating ? live : EveryOrderMoment(phase: .calibrating)
            XCTAssertEqual(broken(.theNextStep, step, next) { $0.isInFront = false }, ["Promise 4: arming goes on while Malinois is off the screen"])
        }
        XCTAssertEqual(broken(.theNextStep, EveryOrderMoment(phase: .calibrating), EveryOrderMoment(phase: .card)), ["Promise 6: the phone is armed without one entry that says so"])
        XCTAssertEqual(broken(.cancel, countdown, EveryOrderMoment(log: [entry("armingCancelled")])), [])
        XCTAssertEqual(broken(.cancel, countdown, EveryOrderMoment()), ["Promise 5: a cancelled countdown is told 0 times"])
        let reArm = EveryOrderMoment(phase: .countdown, isAReArm: true)
        XCTAssertEqual(broken(.cancel, reArm, reArm), [])
        XCTAssertEqual(broken(.cancel, reArm, EveryOrderMoment(log: [entry("armingCancelled")])), ["Promise 6: a Cancel without the PIN ends an automatic re-arm"])
        XCTAssertEqual(broken(.closedAndOpened, countdown, EveryOrderMoment()), ["Promise 5: a countdown that was stopped is told 0 times"])
        XCTAssertEqual(broken(.closedAndOpened, countdown, EveryOrderMoment(log: [entry("armingInterrupted")], phase: .countdown, isAReArm: true)),
                       ["Promise 6: the owner's countdown arms the phone by itself after a stop"])
        let left = EveryOrderMoment(phase: .countdown, onScreen: false, calibrationWasLeft: true)
        XCTAssertEqual(broken(.malinoisIsBack, left, EveryOrderMoment(log: [entry(Event.stayedDisarmedKind)])), [])
        XCTAssertEqual(broken(.malinoisIsBack, left, EveryOrderMoment()),
                       ["Promise 5: a calibration that was left neither begins again nor is told as one that came to nothing"])
    }

    func testTheDisarmAndWhoseItIs() {
        let end = entry("disarmed", after: 60)
        XCTAssertEqual(broken(.theRightPIN, watching(), disarmed([end])) { $0.unread.disarms = 1 }, [])
        XCTAssertEqual(broken(.theRightPIN, watching(), disarmed([])), ["Promise 6: an armed session has no end", "Promise 6: the end of an armed session is told 0 times"])
        XCTAssertEqual(broken(.aTrip, watching(), disarmed([end])), ["Promise 7: something is told that was not: disarmed", "Promises 3 and 10: a trip has no trace"])
        var pins = incident([.touch], pins: 1, after: 60), early = incident(after: 60), noise = incident([.audio], after: 60), older = incident(after: 60)
        noise.persistentNoise = true
        older.armedSession = UUID().uuidString
        let was = watching([pins, early, noise, older])
        for event in [pins, early, noise, older] { XCTAssertNil(event.ownerAttributed, "a control") }
        pins.ownerAttributed = true
        early.ownerAttributed = true
        noise.ownerAttributed = true
        older.ownerAttributed = true
        let marked = disarmed([entry("disarmed", after: 60.1), pins, early, noise, older])
        XCTAssertEqual(broken(.theRightPIN, was, marked) { ($0.logAtTheLastWrongPIN, $0.unread.disarms, $0.unread.trips) = ([early.id], 1, 3) },
                       ["Promise 11: a wrong PIN is marked as the owner's", "Promise 11: something from before the last wrong PIN is marked as the owner's",
                        "Promise 11: a noise that persists is marked as the owner's", "Promise 11: something of an earlier session is marked as the owner's"])
    }

    func testWhatNeverWas() {
        XCTAssertEqual(broken(.theNetwork, watching(), watching([stop(.backgrounded)])), ["Promise 7: an absence is told that was none"])
        XCTAssertEqual(broken(.theNetwork, watching(), watching([stop(.terminated)])), ["Promise 7: a stop is told that was none"])
        XCTAssertEqual(broken(.theNetwork, watching(), watching([incident()])), ["Promise 7: an event is told that was none"])
        XCTAssertEqual(broken(.theNetwork, watching(), watching([entry("motionStalled")])), ["Promise 7: something is told that was not: motionStalled"])
        XCTAssertEqual(broken(.theNetwork, watching(), watching([entry(Event.resumedKind(seconds: 90))])), ["Promise 7: something is told that was not: resumed"])
        XCTAssertEqual(broken(.theNetwork, watching(), watching([entry("networkLost")])), [], "that is the network's")
        XCTAssertEqual(broken(.theClockIsSet, watching(), watching([entry("networkLost")])), ["Promise 7: something is told that was not: networkLost"])
        XCTAssertEqual(broken(.malinoisLeaves, watching(), watching([entry(Event.countdownLapsesCappedKind)]) { $0.onScreen = false }) { $0.absences = 6 },
                       ["Promise 1: the sixth absence has no entry, or two"], "that is the countdown's")
    }

    func testATripwireThatStops() {
        let out = watching([entry("motionStalled")])
        XCTAssertEqual(broken(.aTripwireStops, watching(), out) { $0.tripwireOut = .motion }, [])
        for other in ["soundUnavailable", Event.visionStoodDownKind, Event.visionInterruptedKind, Event.visionNotStartedKind, Event.visionCaptureStuckKind] {
            XCTAssertEqual(broken(.aTripwireStops, watching(), watching([entry(other)])) { $0.tripwireOut = .motion },
                           ["Promise 12: another tripwire is said to have stopped than the one that did"], other)
        }
        XCTAssertEqual(broken(.aTripwireStops, watching(), watching()), ["Promise 12: a tripwire that stops watching is told 0 times"])
        let back = entry(Event.outageEndKind(.motion, seconds: 45))
        var isOut = EveryOrderTruth()
        isOut.tripwireOut = .motion
        XCTAssertEqual(broken(.itWatchesAgain, out, watching([back] + out.log.dropLast()), before: isOut) { $0.seconds = 45 }, [])
        let anothers = entry(Event.outageEndKind(.vision, seconds: 45))
        XCTAssertEqual(broken(.itWatchesAgain, out, watching([anothers] + out.log.dropLast()), before: isOut) { $0.seconds = 45 },
                       ["Promise 12: another tripwire is said to watch again than the one that does"])
        XCTAssertEqual(broken(.itWatchesAgain, out, out), ["Promise 12: a tripwire that watches again is told 0 times"])
        XCTAssertEqual(broken(.itWatchesAgain, out, watching([back] + out.log.dropLast()), before: isOut) { $0.seconds = 300 },
                       ["Promise 12: a tripwire that was out for 300 seconds is told as out for 45"])
    }

    /// Both halves: calm only where nothing happened, and where nothing happened, calm or a reason.
    func testHome() {
        let end = entry("disarmed", after: 60), quiet = disarmed([end])
        XCTAssertEqual(quiet.home, [.noEvents], "a control")
        XCTAssertEqual(broken(.theRightPIN, watching(), quiet) { ($0.unread.disarms, $0.unread.wrongPINs) = (1, 1) },
                       ["Promise 8: Home sounds calm though something happened"])
        XCTAssertEqual(broken(.theRightPIN, watching(), quiet) { ($0.unread.disarms, $0.unread.trips) = (1, 1) }, ["Promise 8: Home says that there were no events, and there was a trip"])
        var until = quiet
        until.home = [.noEventsUntil(seconds: 12)]
        for calm in [quiet, until] {
            XCTAssertEqual(broken(.theRightPIN, watching(), calm) { $0.unread.disarms = 1 }, [], "\(calm.home)")
            XCTAssertEqual(broken(.theRightPIN, watching(), calm) { $0.unread.disarms = 2 }, ["Promise 8: Home sounds calm though somebody has disarmed more than once"], "\(calm.home)")
        }
        var silent = quiet
        silent.home = []
        XCTAssertEqual(broken(.theRightPIN, watching(), silent) { $0.unread.disarms = 1 }, ["Promise 8: a quiet session is over, and Home does not say so"])
        XCTAssertEqual(broken(.theRightPIN, watching(), silent) { $0.unread.disarms = 2 }, [], "another disarm that nobody has read is a reason")
        let error = entry("cameraError")
        silent.log.insert(error, at: 1)
        XCTAssertEqual(broken(.theRightPIN, watching([error]), silent) { $0.unread.disarms = 1 }, [], "an entry gives the reason")
    }

    // MARK: - What can follow what, and the lists

    func testWhatCanFollowWhat() {
        func can(_ now: EveryOrderMoment, _ truth: EveryOrderTruth = .init()) -> Set<EveryOrderThing> {
            Set(EveryOrderThing.plain.filter { EveryOrderFollows.canHappen($0, at: now, truth) })
        }
        let always: Set<EveryOrderThing> = [.theNetwork, .closedAndOpened, .restarted, .theClockIsSet]
        XCTAssertEqual(can(EveryOrderMoment()), always.union([.armAndStart, .malinoisLeaves]))
        XCTAssertEqual(can(EveryOrderMoment(phase: .countdown)), always.union([.theNextStep, .cancel, .malinoisLeaves]))
        XCTAssertEqual(can(EveryOrderMoment(phase: .countdown, isAReArm: true)), always.union([.theNextStep, .cancel, .theRightPIN, .aWrongPIN, .malinoisLeaves]))
        XCTAssertEqual(can(watching()), always.union([.theRightPIN, .aWrongPIN, .aTrip, .anotherTripwire, .malinoisLeaves, .aTripwireStops]))
        XCTAssertEqual(can(watching { $0.onScreen = false }), always.union([.aTrip, .malinoisIsBack]), "no PIN and no touch off the screen")
        XCTAssertEqual(can(EveryOrderMoment(), .init(isFull: true)), always.union([.armAndStart, .malinoisLeaves, .thereIsRoom]))
        XCTAssertEqual(EveryOrderThing.plain.count, 17)
        XCTAssertEqual(EveryOrderThing.allCases.count, 23)
        XCTAssertEqual(Set(EveryOrderKnown.inTheNight).count, EveryOrderKnown.inTheNight.count, "each line once")
    }

    // MARK: - A stop at each write

    /// The log's save is seen after the line of its journal, and a change to an event that is in the log already is seen too. Until it is saved, a stop loses it.
    func testAChangeToAnEventInTheLogIsSeen() throws {
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder"), switches = EventStore.SwitchesForTesting()
        let store = EventStore(switchesForTesting: switches)
        let writes = EveryOrderStops(of: store, switches, in: folder)
        defer { writes.finish() }
        var event = store.add(incident())
        UserDefaults.standard.set(true, forKey: Item290Mark.leftScreen.rawValue)
        XCTAssertEqual(writes.stops.map(\.after), ["wrote an event", "saved leftScreen"], "the log's own save waits")
        writes.letTheLogBeSaved()
        event.triggeredSensors = [.motion, .touch]
        event.wrongPINCount = 1
        store.update(event)
        XCTAssertEqual(writes.stops.count, 2, "a change has no line of its own")
        XCTAssertEqual(writes.stops.last?.records.first?.wrongPINCount, nil, "stopped here, it is lost")
        writes.letTheLogBeSaved()
        XCTAssertEqual(writes.stops.last?.after, "changed an event: its tripwires, changed an event: its wrong PINs")
        XCTAssertEqual(writes.stops.count, 3)
        XCTAssertEqual(writes.stops.last?.logged.first?.wrongPINCount, 1)
        for pins in [2, 3] {   // two saves that wait one behind the other: a stop between them leaves the first
            event.wrongPINCount = pins
            store.update(event)
        }
        writes.letTheLogBeSaved()
        XCTAssertEqual(writes.stops.map { $0.logged.first?.wrongPINCount }.suffix(2), [2, 3])
        XCTAssertEqual(writes.stops.count, 5)
    }

    private func asked(_ thing: EveryOrderThing, _ was: EveryOrderMoment, saved: [Event], found: [Event], _ truth: EveryOrderTruth = .init(), last: Bool = false,
                       its: Set<UUID>? = nil, absences: Int = 0, left: [Item290Mark: NSObject] = [:], owed: Bool = true) -> [String] {
        let stop = Item290Stop(after: "", marks: left, journal: nil, log: try? JSONEncoder().encode(saved))
        return EveryOrderAfterAStop(thing: thing, was: was, truth: truth, stop: stop,
                                    found: Item290Found(before: saved, events: found, marks: [.reArmOwed: NSNumber(value: owed)], homeSaysInterrupted: false),
                                    isTheLast: last,
                                    absences: absences, itsEvents: its ?? Set(found.map(\.id)).subtracting(was.ids)).broken
    }

    /// A made-up start after a stop, and what is asked of it.
    func testWhatIsAskedAfterAStopAtAWrite() {
        let trip = incident(), end = entry("disarmed", after: 60)
        let all = entry(Event.timeAwayBeforeStopKind(times: 6, seconds: 450)), stopped = [stop(.terminated), armed]
        XCTAssertEqual(asked(.malinoisLeaves, watching(), saved: [armed], found: [all] + stopped, absences: 6), [])
        XCTAssertEqual(asked(.malinoisLeaves, watching(), saved: [armed], found: stopped, absences: 6), ["Promise 1: after a stop 6 absences are summed up as []"])
        XCTAssertEqual(asked(.theRightPIN, watching(), saved: [armed], found: [all, entry(Event.timeAwayKind(times: 6, seconds: 450))] + stopped, absences: 6),
                       ["Promise 1: after a stop 6 absences are summed up as [6, 6]"])
        XCTAssertEqual(asked(.malinoisLeaves, watching(), saved: [armed], found: [all] + stopped, absences: 5), ["Promise 1: after a stop 5 absences are summed up as [6]"])
        XCTAssertEqual(asked(.aTrip, watching(), saved: [trip, armed], found: [stop(.terminated), trip, armed], last: true), [])
        XCTAssertEqual(asked(.aTrip, watching(), saved: [trip, armed], found: [stop(.terminated), armed]),
                       ["Promises 1 to 3: what was on the storage at a stop is not in the log after it"])
        XCTAssertEqual(asked(.aTrip, watching(), saved: [incident(pins: 1, id: trip.id), armed], found: [stop(.terminated), trip, armed]),
                       ["Promises 1 to 3: what was on the storage at a stop is not in the log after it"], "a change that had been saved")
        XCTAssertEqual(asked(.aTrip, watching(), saved: [armed], found: [stop(.terminated), armed], last: true),
                       ["Promise 3: a trip or a wrong PIN has no trace after a stop that followed at once"])
        XCTAssertEqual(asked(.theNetwork, watching(), saved: [armed], found: [armed]), ["Promises 2 and 6: an armed session was stopped, and nothing is told of it"])
        XCTAssertEqual(asked(.theRightPIN, watching(), saved: [end, armed], found: [stop(.terminated), end, armed], owed: false),
                       ["Promises 6 and 7: a stop is told beside \"disarmed\""])
        XCTAssertEqual(asked(.theNextStep, EveryOrderMoment(phase: .calibrating), saved: [], found: [stop(.terminated)], left: [.armed: NSNumber(value: 0.8)]),
                       [EveryOrderKnown.noBeginning])
        let away = watching([stop(.backgrounded)]) { $0.onScreen = false }
        XCTAssertEqual(asked(.restarted, away, saved: away.log, found: away.log), ["Promise 2: a restart while Malinois is off the screen is not told"])
        XCTAssertEqual(asked(.malinoisLeaves, watching(), saved: away.log, found: [stop(.terminated)] + away.log), [EveryOrderKnown.toldASecondWay])
        XCTAssertEqual(asked(.theNetwork, watching(), saved: [armed], found: [stop(.terminated)] + stopped), ["Promise 7: one stop of an armed session is told 2 times"])
        XCTAssertEqual(asked(.theNetwork, watching(), saved: [armed], found: [entry("eventsNotSaved")] + stopped),
                       ["Promise 7: the log says that events may be missing, and none is"])
        // An earlier start on a full iPhone had told both, of a session whose "armed" it could not save; now there is room.
        let missing = entry("eventsNotSaved"), later = EveryOrderMoment(log: [missing, stop(.terminated)])
        XCTAssertEqual(asked(.theNetwork, later, saved: later.log, found: later.log, owed: false), [], "they stay")
        XCTAssertEqual(asked(.theNetwork, later, saved: later.log, found: [entry("eventsNotSaved"), stop(.terminated)] + later.log, owed: false),
                       ["Promise 7: the log says that events may be missing, and none is", "Promise 7: a stop is told of an armed session that the log doesn't have"], "and neither comes again")
    }

    /// The same, where a trip or a wrong PIN comes during a photo or a flood, and Malinois is stopped before the log is saved.
    func testAStopBeforeTheSaveOfWhatJoins() {
        let trip = incident(), typed = incident([.touch], pins: 1), flood = incident(trips: 11), gone = stop(.terminated)
        let nothing = "Promise 3: a trip or a wrong PIN has no trace after a stop that followed at once"
        let photo = EveryOrderTruth(photo: .init(of: trip.id, trips: [.touch])), answering = watching([trip]) { $0.phase = .responding }
        func duringThePhoto(_ thing: EveryOrderThing, _ found: [Event], its: Set<UUID>? = nil) -> [String] {
            asked(thing, answering, saved: answering.log, found: [gone] + found + [armed], photo, last: true, its: its)
        }
        XCTAssertEqual(duringThePhoto(.anotherTripwire, [trip]), [EveryOrderKnown.nameBeforeTheSave])
        XCTAssertEqual(duringThePhoto(.anotherTripwire, [incident([.motion, .touch], id: trip.id)]), [])
        XCTAssertEqual(duringThePhoto(.aTrip, [trip]), [], "its name was there already")
        XCTAssertEqual(duringThePhoto(.aWrongPIN, [trip]), [nothing], "it waits for no save")
        XCTAssertEqual(duringThePhoto(.aWrongPIN, [typed, trip]), [])
        XCTAssertEqual(duringThePhoto(.aWrongPIN, [incident([.touch]), trip]), [nothing], "a touch is no wrong PIN")
        XCTAssertEqual(duringThePhoto(.aWrongPIN, [typed, trip], its: [UUID()]), [nothing], "not the event that Malinois had")
        XCTAssertEqual(duringThePhoto(.anotherTripwire, [incident(), trip]), [EveryOrderKnown.nameBeforeTheSave], "another tripwire's event is no trace of it")
        var elsewhere = incident([.touch])
        XCTAssertEqual(duringThePhoto(.anotherTripwire, [elsewhere, trip]), [], "its own is")
        elsewhere.armedSession = UUID().uuidString
        XCTAssertEqual(duringThePhoto(.anotherTripwire, [elsewhere, trip]), [EveryOrderKnown.nameBeforeTheSave], "of another armed session")
        let inAFlood = watching([flood]) { $0.flood = flood.id }
        func duringTheFlood(_ thing: EveryOrderThing, _ found: Event) -> [String] { asked(thing, inAFlood, saved: inAFlood.log, found: [gone, found, armed], last: true) }
        XCTAssertEqual(duringTheFlood(.aTrip, flood), [EveryOrderKnown.floodsNumber])
        XCTAssertEqual(duringTheFlood(.anotherTripwire, flood), [EveryOrderKnown.nameBeforeTheSave])
        XCTAssertEqual(duringTheFlood(.aTrip, incident(trips: 12, id: flood.id)), [])
    }

    /// What goes on after a stop, whoever told of it: an armed session or a re-arm that the PIN has not ended, and never the owner's own countdown.
    func testWhatIsOwedAfterAStop() {
        func owed(_ thing: EveryOrderThing, _ was: EveryOrderMoment, _ found: [Event], _ owes: Bool, left: [Item290Mark: NSObject] = [:]) -> [String] {
            let stop = Item290Stop(after: "", marks: left, journal: nil, log: nil), marks: [Item290Mark: NSObject] = [.reArmOwed: NSNumber(value: owes)]
            let opened = Item290Found(before: [], events: found, marks: marks, homeSaysInterrupted: false)
            return EveryOrderAfterAStop(thing: thing, was: was, truth: .init(), stop: stop, found: opened, isTheLast: false).broken
        }
        let told = [stop(.terminated), armed], end = [entry("disarmed", after: 60), armed]
        let ends = "Promise 6: a stop ends an armed session or an automatic re-arm without the PIN"
        XCTAssertEqual(owed(.theNetwork, watching(), told, false), [ends], "a mark that says no")
        XCTAssertEqual(owed(.theNetwork, watching(), [entry("reArmSkipped")] + told, false), [], "declined, and the log says so")
        XCTAssertEqual(owed(.theRightPIN, watching(), told, false), [ends], "its \"disarmed\" is not there yet")
        XCTAssertEqual(owed(.theRightPIN, watching(), end, false), [])
        let again = "Promise 6: the right PIN has ended an armed session, and after a stop the phone arms itself again"
        XCTAssertEqual(owed(.theRightPIN, watching(), end, true), [again])
        let reArm = EveryOrderMoment(phase: .countdown, isAReArm: true), owners = EveryOrderMoment(phase: .countdown)
        XCTAssertEqual(owed(.theNetwork, reArm, [], false), [ends])
        XCTAssertEqual(owed(.theRightPIN, reArm, [entry("armingCancelled")], true), [], "said once more, as known")
        let nothing = "Promise 5: a countdown was stopped, and nothing is told of it"
        let itself = "Promise 6: after a stop the owner's countdown arms the phone by itself"
        XCTAssertEqual(owed(.cancel, owners, [], false), [nothing])
        XCTAssertEqual(owed(.cancel, owners, [entry("armingCancelled")], false), [])
        XCTAssertEqual(owed(.theNetwork, owners, [entry("armingInterrupted")], true), [itself])
        XCTAssertEqual(owed(.armAndStart, EveryOrderMoment(), [], false, left: [.countdown: NSNumber(value: true)]), [nothing], "it began with the thing")
        XCTAssertEqual(owed(.armAndStart, EveryOrderMoment(), [], false), [])
    }

    /// A stop can leave an event twice, as its journal line had it first and as the log has it now. Neither may be richer than what is found after it.
    func testBothCopiesOfAnEventCount() throws {
        let sparse = incident(), rich = incident(pins: 1, id: sparse.id)
        let both = Item290Stop(after: "", marks: [:], journal: try XCTUnwrap(EventStore.journalLine(for: sparse)), log: try JSONEncoder().encode([rich]))
        XCTAssertEqual(both.records.map(\.wrongPINCount), [nil], "one of them alone - a control")
        func isAllThere(_ event: Event) -> Bool {
            EveryOrderAfterAStop.isAllThere(both, Item290Found(before: [], events: [event], marks: [:], homeSaysInterrupted: false))
        }
        XCTAssertFalse(isAllThere(sparse))
        XCTAssertTrue(isAllThere(rich))
    }

    // MARK: The full iPhone

    /// A full iPhone stays full. The journal of what came just before is tidied up a moment later, and must not go then: a new one would have room for one line. Red: the
    /// first event was saved, and not the one after it.
    func testAFullIPhoneStaysFull() throws {
        let switches = EventStore.SwitchesForTesting(), store = EventStore(switchesForTesting: switches)
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder"), journal = folder.appendingPathComponent(Item290Stop.journalName)
        store.add(incident())
        store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        Item290ArmedRig.pump(until: { !FileManager.default.fileExists(atPath: journal.path) }, timeout: 0.5)
        let later = [incident(), incident()]
        func saved() -> [Bool] {
            let ids = Set(Item290Stop.now(after: "", in: folder).records.map(\.id))
            return later.map { ids.contains($0.id) }
        }
        later.forEach { store.add($0) }
        store.drainIOForTesting()
        XCTAssertEqual(saved(), [false, false])
        Item290ArmedRig.makeRoomForTheLog(switches)
        store.flush()
        XCTAssertTrue(Item290ArmedRig.pump(until: { saved() == [true, true] }, timeout: 3), "with room again both are - a control")
    }
}
