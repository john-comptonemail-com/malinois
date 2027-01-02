//
//  Item290SteadyClockTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.18's row 64: iOS can set the iPhone's clock back or forward while Malinois is armed. A flood's next photo and its next save waited until a
//  clock that was set back by an hour had caught up, and one set forward forgot the trips of the last minute. What Malinois times by itself runs on the clock that no
//  setting moves (`lapseNow`), which a test can turn: here it goes on, while the iPhone's own stands still beside it. The lost network and the countdown (row 98)
//  likewise. Written before each change, red at that commit unless marked a guard.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290SteadyClockTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290SteadyClock")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The clock no setting moves, as far ahead as a test says.
    @MainActor private final class SteadyClock {
        var ahead = Duration.zero
        func use(on phone: Item290ArmedPhone) { phone.engine.lapseClockForTesting = { [self] in ContinuousClock.now + ahead } }
    }

    /// Armed, with the app's own times for a flood; photos, where the camera is on, with the front one.
    private func armed(_ clock: SteadyClock, camera: Bool = false) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sustainedIdleClear = 30
        timing.floodCaptureInterval = 20
        timing.floodSendInterval = 20
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = camera ? [.touch, .motion, .power, .camera] : [.touch, .motion, .power]
            $0.captureMode = .photo
            $0.cameraPosition = .front
        }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        clock.use(on: phone)
        Item290ArmedRig.arm(phone)
        return phone
    }

    private func trip(_ phone: Item290ArmedPhone, _ sensor: SensorType = .motion, line: UInt = #line) {
        phone.engine.handleTrip(sensor)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching && !phone.engine.cadenceCaptureBusy }, timeout: 3),
                      "answered - a control", line: line)
    }

    /// Eleven trips of Motion: the last begins a flood.
    private func inAFlood(_ clock: SteadyClock, camera: Bool = false) -> Item290ArmedPhone {
        let phone = armed(clock, camera: camera)
        for _ in 0...ResponseTable.tripsOfOneTripwire { trip(phone) }
        XCTAssertNotNil(phone.engine.liveFloodAnchorID, "a flood - a control")
        return phone
    }

    private func incidents(_ phone: Item290ArmedPhone) -> Int { Item290ArmedRig.incidents(phone.store).count }

    /// Twenty seconds after its last photo a flood has its next one. Red: it waited for the iPhone's own clock.
    func testAFloodsNextPhotoComesByTheSteadyClock() {
        let clock = SteadyClock(), phone = inAFlood(clock, camera: true)
        let taken = phone.camera.stills.count
        /// A photo is taken a moment after its trip.
        func anotherComes(after number: Int) -> Bool { Item290ArmedRig.pump(until: { phone.camera.stills.count > number }, timeout: 0.5) }
        trip(phone)
        XCTAssertFalse(anotherComes(after: taken), "just after its first - a control")
        clock.ahead += .seconds(21)
        trip(phone)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.camera.stills.count == taken + 1 && !phone.engine.cadenceCaptureBusy }, timeout: 3),
                      "twenty seconds later, and the camera is free again: while it is busy no trip has a photo")
        trip(phone)
        XCTAssertFalse(anotherComes(after: taken + 1), "and none just after that one")
        phone.engine.disarm()
    }

    /// Its count is saved every two seconds at most, so that a stop loses no more. Red: the save waited for the iPhone's own clock.
    func testAFloodsCountIsSavedByTheSteadyClock() throws {
        let clock = SteadyClock(), phone = inAFlood(clock), flood = try XCTUnwrap(phone.engine.liveFloodAnchorID)
        func saved() -> Int? {
            phone.store.drainIOForTesting()
            return EventStore().events.first { $0.id == flood }?.sustainedCount
        }
        trip(phone)   // the first that joins is saved at once
        Item290ArmedRig.pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(saved(), 2, "a control")
        trip(phone)
        XCTAssertEqual(saved(), 2, "within two seconds it is only counted - a control")
        clock.ahead += .seconds(3)
        trip(phone)
        XCTAssertEqual(saved(), 4)
        phone.engine.disarm()
    }

    /// Eleven trips of one tripwire within a minute are a flood, and sixteen of any. Those of more than a minute ago are none, or the next visit would be taken for
    /// noise and have no photo of its own. Red: they counted, a minute later by the steady clock.
    func testTheTripsOfTheLastMinuteAreCountedByTheSteadyClock() {
        for alternating in [false, true] {
            let clock = SteadyClock(), phone = armed(clock), sensors: [SensorType] = alternating ? [.motion, .touch, .power] : [.motion]
            let enough = alternating ? MonitoringEngine.aggregateFloodThreshold : ResponseTable.tripsOfOneTripwire
            for number in 0..<enough { trip(phone, sensors[number % sensors.count]) }
            XCTAssertNil(phone.engine.liveFloodAnchorID, "not yet - a control")
            clock.ahead += .seconds(61)
            trip(phone, sensors[enough % sensors.count])
            XCTAssertNil(phone.engine.liveFloodAnchorID, "alternating: \(alternating)")
            for number in 0..<enough { trip(phone, sensors[number % sensors.count]) }
            XCTAssertNotNil(phone.engine.liveFloodAnchorID, "as many within one minute, alternating: \(alternating) - a control")
            phone.engine.disarm()
        }
    }

    /// A tripwire that joins a flood of another's has its own record first, and again once a minute has gone by. Red: only the first time.
    func testAnotherTripwiresOwnRecordIsTimedByTheSteadyClock() {
        let clock = SteadyClock(), phone = inAFlood(clock)
        for _ in 0..<5 { trip(phone) }   // past fifteen in all
        let before = incidents(phone)
        trip(phone, .touch)
        XCTAssertEqual(incidents(phone), before + 1, "its own - a control")
        trip(phone, .touch)
        XCTAssertEqual(incidents(phone), before + 1, "then it joins - a control")
        for _ in 0..<4 {   // the flood goes on for more than a minute
            clock.ahead += .seconds(16)
            for _ in 0..<6 { trip(phone) }
        }
        XCTAssertEqual(incidents(phone), before + 1, "a control")
        trip(phone, .touch)
        XCTAssertEqual(incidents(phone), before + 2, "a minute later: its own again")
        phone.engine.disarm()
    }

    /// The counts of the flood that went out, each as it was asked for.
    @MainActor private final class Counts {
        var sent: [Int] = []
        init(_ phone: Item290ArmedPhone) {
            phone.engine.cloudCoordinator.factPushedForTesting = { [weak self] event in
                if let count = event.sustainedCount, !event.isStateChange { self?.sent.append(count) }
            }
        }
    }

    /// While a flood lasts its count goes to iCloud every twenty seconds at most, by the same clock as the rest. Red: by another, which a test can't turn.
    func testAFloodsCountGoesOutByTheSteadyClock() {
        let clock = SteadyClock(), phone = inAFlood(clock)
        let counts = Counts(phone)
        for _ in 0..<12 { trip(phone) }
        XCTAssertEqual(counts.sent, [], "within twenty seconds - a control")
        clock.ahead += .seconds(21)
        trip(phone)
        XCTAssertEqual(counts.sent, [14])
        phone.engine.disarm()
    }

    // MARK: - The lost network

    /// Armed with "Alarm on suspected attack" on, without a camera, and at rest; the timers of the 30 seconds never come by themselves.
    private func armedWithTheSwitch(_ clock: SteadyClock, card: TimeInterval? = nil) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 30
        timing.alertDuration = 30
        if let card { timing.calibrationReview = card }
        let phone = Item290ArmedRig.phone(timing: timing) { $0.jammingResponse = true }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        clock.use(on: phone)
        return phone
    }

    private func soundsTheNetworksAlarm(_ phone: Item290ArmedPhone, within seconds: TimeInterval = 2) -> Bool {
        Item290ArmedRig.pump(until: { phone.engine.escalation == .blackout }, timeout: seconds)
    }

    /// The network goes, and somebody takes the phone three seconds later: the alarm. The first two seconds are a change between Wi-Fi and cellular. Red: iOS set the
    /// clock back meanwhile, and the two seconds were not over before it had caught up.
    func testATripOnALostNetworkSoundsTheAlarmByTheSteadyClock() {
        let clock = SteadyClock(), phone = armedWithTheSwitch(clock)
        Item290ArmedRig.arm(phone)
        phone.engine.simulateConnectivityForTesting(online: false)
        trip(phone, .touch)
        XCTAssertFalse(soundsTheNetworksAlarm(phone, within: 0.3), "within two seconds - a control")
        clock.ahead += .seconds(3)
        phone.engine.handleTrip(.touch)
        XCTAssertTrue(soundsTheNetworksAlarm(phone), "three seconds after it went")
        phone.engine.disarm()
    }

    /// The network has been gone for long. A phone that was moved in the last ten seconds may have been carried out of its reach, and has no alarm of its own; one at
    /// rest has. The whole 30 seconds pass here, and a trip of Device motion is what notes the move. Red: by the iPhone's clock it was still "just moved".
    func testAPhoneAtRestIsToldByTheSteadyClock() {
        for seconds in [5, 11] {
            let clock = SteadyClock(), phone = armedWithTheSwitch(clock)
            Item290ArmedRig.arm(phone)
            XCTAssertNil(phone.engine.tally.lastMotionTrip, "not moved yet - a control")
            trip(phone, .motion)
            XCTAssertNotNil(phone.engine.tally.lastMotionTrip, "a trip notes the move")
            phone.engine.simulateConnectivityForTesting(online: false)
            clock.ahead += .seconds(30 - seconds)
            phone.engine.tripNoteMotion()   // the hook: a trip now would sound the alarm by itself
            clock.ahead += .seconds(seconds)
            phone.engine.networkHasBeenGoneForLongForTesting()
            XCTAssertEqual(soundsTheNetworksAlarm(phone, within: 0.3), seconds > 10, "\(seconds) seconds after it was moved")
            phone.engine.disarm()
        }
    }

    /// The network goes under the "Calibrated" card, where no alarm starts, and is gone for 40 seconds as the card goes: the alarm comes then. Red: another 30 seconds
    /// later, since by the iPhone's clock it had only just gone.
    func testTheAlarmThatIsOwedAfterTheCardComesByTheSteadyClock() {
        let clock = SteadyClock(), phone = armedWithTheSwitch(clock, card: 60)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .card }, timeout: 5), "the card - a control")
        phone.engine.simulateConnectivityForTesting(online: false)
        clock.ahead += .seconds(40)
        phone.engine.networkHasBeenGoneForLongForTesting()
        XCTAssertFalse(soundsTheNetworksAlarm(phone, within: 0.2), "under the card - a control")
        phone.engine.tripGoCovert()
        XCTAssertTrue(soundsTheNetworksAlarm(phone))
        phone.engine.disarm()
    }

    // MARK: - The countdown (row 98)

    /// A countdown of a minute, the owner's or an automatic re-arm's, takes a minute, whatever becomes of the iPhone's clock: the screen counts down and calibration
    /// begins by the clock that no setting moves. Set back an hour, the iPhone's own would arm the phone an hour late, with nobody there who knows it. Red: it did.
    func testTheCountdownEndsByTheSteadyClock() {
        for reArm in [false, true] {
            var timing = EngineCharacterizationTests.fastTiming
            timing.calibrationDuration = 30
            let clock = SteadyClock(), phone = Item290ArmedRig.phone(timing: timing) { $0.gracePeriodSeconds = 60 }
            clock.ahead = .seconds(1_000)
            clock.use(on: phone)
            if reArm {
                UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
                phone.engine.performRecoveryReArm()
            } else {
                phone.engine.beginArming()
                phone.engine.confirmGuidedAccessAndStartGrace()
            }
            XCTAssertEqual(phone.engine.sessionPhase, .countdown, "an automatic re-arm: \(reArm) - a control")
            clock.ahead += .seconds(20)
            Item290ArmedRig.pump(until: { (1...40).contains(phone.engine.graceRemaining) }, timeout: 1)
            XCTAssertEqual(Double(phone.engine.graceRemaining), 39.5, accuracy: 1.5, "twenty seconds later, an automatic re-arm: \(reArm)")
            XCTAssertEqual(phone.engine.sessionPhase, .countdown, "an automatic re-arm: \(reArm)")
            clock.ahead += .seconds(41)
            Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .calibrating }, timeout: 1)
            XCTAssertEqual(phone.engine.sessionPhase, .calibrating, "over, an automatic re-arm: \(reArm)")
            phone.engine.disarm()
        }
    }
}
