//
//  Item290ReviewTripwiresTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the large review of 2026-12-29 (docs/design/1.18/wednesday-review/sorting.md, section 8): what an arm on battery says (G1-1), motion data that iOS refuses
//  (G3-1), a cable that is out and in again within one step (W7-1), a trip between two readings of the clock (W5-4, W1-5), and a loud room on the Calibrated card (W6-5).
//  The lights (G1-2, W6-8) stand in Item290LightGoesOffTests. Written before the cures, red at that commit unless marked a guard.
//

import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290ReviewTripwiresTests: XCTestCase {
    private static let onBattery = "Monitoring armed, on battery"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290ReviewTripwires")
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            MotionMonitor.sensorForTesting = nil
            MotionMonitor.notAllowedForTesting = false
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func pump(_ timeout: TimeInterval = 3, until condition: () -> Bool = { false }) -> Bool { Item265ArmingRig.pump(until: condition, timeout: timeout) }
    private func armedEntry(_ store: EventStore) throws -> Event { try XCTUnwrap(store.events.first { $0.stateChange == "armed" }, "the entry - a control") }
    private func home(_ phone: Item265ArmingPhone) -> [HomeAfterDisarm.Line] { HomeAfterDisarm(of: phone.store, reArmNotice: false).lines }

    // MARK: - On battery as monitoring begins (G1-1)

    /// The cable comes out between Start countdown and the end of the calibration, or was never in: Power takes "on battery" as the normal state, and the entry says so. On a
    /// charger, with a battery whose state iOS doesn't know, or with Power switched off, it says nothing of it. Home doesn't ask for the log: whoever starts the countdown
    /// and then takes the phone off its charger would be asked every morning. Red: "Monitoring armed" each time.
    func testAnArmOnBatterySaysSo() throws {
        for (tripwires, atTheTap, atTheEnd, words) in [
            ([SensorType.power], UIDevice.BatteryState.full, UIDevice.BatteryState.unplugged, Self.onBattery),
            ([.power], .unplugged, .unplugged, Self.onBattery),
            ([.power], .unplugged, .charging, "Monitoring armed"),
            ([.power], .unknown, .unknown, "Monitoring armed"),
            ([.motion], .full, .unplugged, "Monitoring armed"),
        ] {
            let rig = try RealTripwires(tripwires), what = "\(tripwires), \(atTheTap.rawValue) and then \(atTheEnd.rawValue)"
            rig.senses.battery = atTheTap
            rig.phone.engine.beginArming()
            rig.phone.engine.confirmGuidedAccessAndStartGrace()
            rig.battery(becomes: atTheEnd)
            XCTAssertTrue(pump(until: { rig.phone.engine.state == .armed }), "armed - a control, \(what)")
            let entry = try armedEntry(rig.phone.store)
            XCTAssertEqual(entry.sensorSummary, words, what)
            XCTAssertEqual(RecordRules.isShownWhole(entry), words == Self.onBattery, "its row, \(what)")
            rig.phone.engine.disarm()
            XCTAssertEqual(home(rig.phone), [.noEvents], what)
            rig.phone.store.markAllSeen()
            rig.phone.store.drainIOForTesting()
        }
    }

    /// It stands before what didn't work, whose parts follow as they did. Its row is shown whole. Red: the parts alone.
    func testOnBatteryStandsBeforeWhatDidNotWork() throws {
        let rig = try RealTripwires([.power, .audio])
        rig.senses.battery = .unplugged
        rig.senses.microphoneUp = false
        rig.arm()
        let entry = try armedEntry(rig.phone.store)
        XCTAssertEqual(entry.sensorSummary, "Monitoring armed, on battery; Sound got no readings while it calibrated")
        XCTAssertTrue(RecordRules.isShownWhole(entry))
        var copy = entry
        copy.sourceDevice = "iPad mini"
        XCTAssertEqual(copy.sensorSummary, "Monitoring armed", "another device's copy, as with the other parts")
        rig.phone.engine.disarm()
    }

    // MARK: - Motion data that iOS refuses (G3-1)

    /// iOS keeps motion data from Malinois, and the arming list has said so. The entry keeps its words, and in the morning Home is quiet about it, as with Sound without its
    /// permission; where Malinois armed by itself it asks for the log. Motion that is allowed and gets no readings is another matter. Red: it asked every morning.
    func testMotionThatIsNotAllowedIsNoReasonToAsk() throws {
        MotionMonitor.sensorForTesting = true
        for (allowed, byItself, asks) in [(false, false, false), (false, true, true), (true, false, true), (true, true, true)] {
            let what = "allowed: \(allowed), armed by itself: \(byItself)"
            MotionMonitor.notAllowedForTesting = !allowed
            let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion] }
            phone.engine.motionMonitorForTesting?.calibrationReadingsForTesting = []
            if byItself {
                UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
                phone.engine.performRecoveryReArm()
                XCTAssertTrue(pump(5, until: { phone.engine.state == .armed }), "armed again - a control")
            } else {
                Item265ArmingRig.arm(phone)
            }
            let entry = try armedEntry(phone.store)
            XCTAssertEqual(entry.sensorSummary, "Monitoring armed; Motion got no readings while it calibrated", what)
            phone.engine.disarm()
            XCTAssertEqual(home(phone), [asks ? .readTheLog : .noEvents], what)
            phone.store.markAllSeen()
            phone.store.drainIOForTesting()
        }
    }

    /// Nor is it a stream that stopped: where iOS refuses and no reading ever came in this armed session, no stall is told, however long it lasts. One that is allowed is told
    /// when it never begins, and so is one that had readings, whatever iOS says by then. Red: a stall, and half a minute later that the readings are not back.
    func testNoStallIsToldOfReadingsThatIOSRefuses() {
        for (allowed, hadOne, stalls) in [(false, false, 0), (true, false, 1), (false, true, 1), (true, true, 1)] {
            let motion = MotionMonitor()
            var uptime: TimeInterval = 1_000, told = 0
            motion.uptimeForTesting = { uptime }
            motion.onStall = { _, _ in told += 1 }
            motion.startWatchingForTesting(at: Date(), restingGravity: (0, 0, -1))
            if hadOne { motion.sampleForTesting(gravity: (0, 0, -1), at: Date()) }
            MotionMonitor.notAllowedForTesting = !allowed
            uptime += 5
            motion.checkForStallForTesting(now: Date())
            XCTAssertEqual(told, stalls, "allowed: \(allowed), a reading before: \(hadOne)")
        }
        // Back from the background, with readings before it and none since: the watch had some.
        let motion = MotionMonitor()
        var uptime: TimeInterval = 1_000
        motion.uptimeForTesting = { uptime }
        motion.startWatchingForTesting(at: Date(), restingGravity: (0, 0, -1))
        motion.sampleForTesting(gravity: (0, 0, -1), at: Date())
        motion.resumeAfterSuspension()
        MotionMonitor.notAllowedForTesting = true
        uptime += 5
        motion.checkForStallForTesting(now: Date())
        XCTAssertEqual(motion.stallCount, 1)
    }

    // MARK: - The cable, out and in again within one step (W7-1)

    /// iOS's two notices come one right after the other, before anything else runs: the pull is an event all the same. Red: none, since the battery was read a step
    /// later, when it was charging again.
    func testACableOutAndInAgainWithinOneStepIsAnEvent() throws {
        let rig = try RealTripwires([.power])
        rig.arm()
        defer { rig.phone.engine.disarm() }
        rig.battery(becomes: .unplugged)
        rig.battery(becomes: .charging)
        XCTAssertTrue(rig.hasAnswered(.power, 1), "\(rig.incidents(.power)) events")
    }

    /// So with the engine's own look at the battery: at 15% the pull has its entry. Red: none.
    func testTheEngineReadsTheBatteryInTheNoticeToo() {
        let phone = Item290ArmedRig.phone { $0.enabledSensors = [.touch] }
        phone.engine.chargingForTesting = true
        phone.engine.batteryForTesting = { (level: 0.15, state: .charging) }
        Item290ArmedRig.arm(phone)
        defer { phone.engine.disarm() }
        for charging in [false, true] {
            phone.engine.chargingForTesting = charging
            phone.engine.batteryForTesting = { (level: 0.15, state: charging ? .charging : .unplugged) }
            NotificationCenter.default.post(name: UIDevice.batteryStateDidChangeNotification, object: UIDevice.current)
        }
        _ = pump(0.3)
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == Event.batteryLow20Kind }.count, 1)
    }

    // MARK: - A trip between two readings of the clock (W5-4, W1-5)

    /// The iPhone corrects its clock by five seconds between the trip's date and the look at which trips are recent. The trip is an event all the same, with the date
    /// it had, and the clock is read once for it. The first reading lies a minute back, so that a direct look at the iPhone's clock, for the date or for what is
    /// recent, fails here too (astra-118K-17). Red: it was dropped as an old one, and nothing told of it.
    func testATripIsNotLostWhereTheClockIsSetForwardInBetween() throws {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        defer { phone.engine.disarm() }
        let tripped = Date().addingTimeInterval(-60)
        var readings = 0
        phone.engine.tripResponder.dateForTesting = {
            readings += 1
            return readings == 1 ? tripped : tripped.addingTimeInterval(5)
        }
        phone.engine.handleTrip(.touch)
        XCTAssertEqual(readings, 1, "read once for the trip")
        _ = pump(1, until: { !Item290ArmedRig.incidents(phone.store).isEmpty })
        let event = try XCTUnwrap(Item290ArmedRig.incidents(phone.store).first, "the event")
        XCTAssertEqual(event.triggeredSensors, [.touch])
        XCTAssertEqual(event.startDate, tripped)
    }

    // MARK: - A loud room on the Calibrated card (W6-5)

    /// Sound calibrates in a room louder than the ceiling of its bar. The card says how loud the room is, and that Sound may trip in it; the bar keeps its ceiling. A
    /// quiet room is as before. Red: "Moderate", at -35 dBFS, the ceiling: "Noisy" could never appear.
    func testTheCardSaysThatALoudRoomIsNoisy() throws {
        for (level, quality, detail) in [(-24.0, "Noisy - may false-trip", "ambient -24 dBFS"), (-33, "Moderate", "ambient -33 dBFS"),
                                         (-60, "Very quiet", "ambient -60 dBFS")] {
            let phone = Item290ArmedRig.phone { $0.enabledSensors = [.touch, .audio] }
            let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
            audio.recorderStartForTesting = { (true, true) }
            audio.recordingForTesting = { true }
            audio.currentLevelForTesting = { level }
            audio.deactivateAudioSessionForTesting = {}
            Item290ArmedRig.arm(phone)
            XCTAssertEqual(phone.engine.lastCalibration?.audioQuality, quality, "\(level)")
            XCTAssertEqual(phone.engine.lastCalibration?.audioDetail, detail, "\(level)")
            XCTAssertEqual(audio.calibratedBaselineDB, min(level, -35), accuracy: 0.01, "its bar, as before, \(level)")
            phone.engine.disarm()
        }
    }
}
