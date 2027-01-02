//
//  Item290OldGraphTests.swift
//  MalinoisTests
//
//  An event's graph shows that event's readings, and none from before its tripwire stopped. Before 1.18 a microphone that a call had taken at 2:40 gave an
//  event at 3:12 the sound of 2:40. By the age of the newest reading, on the clock that goes on while the iPhone sleeps. Written before the change, red at
//  that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290OldGraphTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290OldGraph")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The clock that goes on asleep, as the test moves it.
    private final class Clock {
        let start = ContinuousClock.now - .seconds(60)   // not the real time: whoever asks that one in place of this is found out
        var passed: Duration = .zero
        var now: ContinuousClock.Instant { start + passed }
    }

    // MARK: - The rule alone

    /// Readings are an event's while the newest is no older than three seconds; after a longer silence the next begins a new graph; and no more are kept than
    /// a graph has. Red: no rule.
    func testHowLongReadingsAreAnEvents() {
        let clock = Clock()
        var readings = RecentReadings(capacity: 3)
        XCTAssertEqual(readings.recent(at: clock.now), [], "none yet")
        for value in [1.0, 2, 3, 4] { readings.append(value, at: clock.now) }
        XCTAssertEqual(readings.recent(at: clock.now), [2, 3, 4])
        clock.passed = .seconds(3)
        XCTAssertEqual(readings.recent(at: clock.now), [2, 3, 4], "a short pause costs none")
        clock.passed = .milliseconds(3_001)
        XCTAssertEqual(readings.recent(at: clock.now), [], "too old for an event")
        readings.append(5, at: clock.now)
        XCTAssertEqual(readings.recent(at: clock.now), [5], "a new graph, and none of the old")
        readings.removeAll()
        XCTAssertEqual(readings.recent(at: clock.now), [])
    }

    /// Each reading by its own age, also where the silence between two was shorter than three seconds: a peak from before it is not drawn a point beside what came
    /// after. Red: with one recent reading all of them were an event's.
    func testAReadingFromBeforeAShortSilenceIsNotDrawnBesideTheNext() {
        let clock = Clock()
        var readings = RecentReadings(capacity: 30)
        for tenth in 0..<30 {
            clock.passed = .milliseconds(tenth * 100)
            readings.append(tenth == 5 ? -20 : -52, at: clock.now)
        }
        clock.passed = .milliseconds(4_900)
        readings.append(-50, at: clock.now)
        let drawn = readings.recent(at: clock.now)
        XCTAssertFalse(drawn.contains(-20), "the peak is 4.4 seconds old: \(drawn)")
        XCTAssertEqual(drawn, Array(repeating: -52, count: 11) + [-50], "from 1.9 seconds on")
    }

    // MARK: - In Test sensors

    /// Once no reading has come for three seconds, Test sensors shows none: a hard shake that was the last one does not go on saying WOULD TRIP, nor a quiet one
    /// that all is well. The next reading is there at once. Red: the last one, for as long as the test ran.
    func testTestSensorsShowsNoOldReading() {
        let clock = Clock(), motion = MotionMonitor()
        motion.steadyForTesting = { clock.now }
        XCTAssertNil(motion.liveReading(), "none yet")
        for (accel, hot) in [(0.9, true), (0.001, false)] {
            motion.sampleForTesting(gravity: (0, 0, -1), accel: accel, at: Date())
            clock.passed += .seconds(3)
            XCTAssertEqual(motion.liveReading()?.hot, hot, "\(accel), three seconds old")
            clock.passed += .milliseconds(1)
            XCTAssertNil(motion.liveReading(), "\(accel), older")
        }
        let audio = AudioMonitor()
        audio.steadyForTesting = { clock.now }
        audio.recorderStartForTesting = { (true, true) }
        audio.recordingForTesting = { true }
        audio.currentLevelForTesting = { -52 }
        audio.start()
        defer { audio.stop() }
        audio.queuedMeterTickForTesting(calibration: false)()
        XCTAssertEqual(audio.liveReading()?.value, "-52 dBFS")
        clock.passed += .milliseconds(3_001)
        XCTAssertNil(audio.liveReading(), "Sound's")
    }

    /// After a calibration that heard nothing Sound learns the room from its first fifteen levels, and none of them can trip: the row shows each and says of none that
    /// it would, not even of the last. The next one can, as the first one can after a calibration that heard the room. Red: WOULD TRIP of a loud one among the fifteen.
    func testSoundSaysNothingOfATripWhileItLearnsTheRoom() {
        for heard in [false, true] {
            let audio = AudioMonitor()
            var level = heard ? -52.0 : -160, trips = 0
            audio.recorderStartForTesting = { (true, true) }
            audio.recordingForTesting = { true }
            audio.currentLevelForTesting = { level }
            audio.deactivateAudioSessionForTesting = {}
            audio.onTrip = { _ in trips += 1 }
            audio.beginCalibration()
            audio.queuedMeterTickForTesting(calibration: true)()
            audio.endCalibration()
            audio.start()
            defer { audio.stop() }
            let read = audio.queuedMeterTickForTesting(calibration: false)
            for number in heard ? 0..<0 : 1..<16 {
                level = number == 1 || number == 15 ? -20 : -52
                read()
                XCTAssertEqual(audio.liveReading()?.value, String(format: "%.0f dBFS", level), "level \(number) of the fifteen")
                XCTAssertEqual(audio.liveReading()?.hot, false, "level \(number) of the fifteen")
            }
            XCTAssertEqual(trips, 0)
            level = -20
            read()
            XCTAssertEqual(audio.liveReading()?.hot, true, "the calibration heard the room: \(heard)")
            XCTAssertEqual(trips, 1, "and the row says what the detector does")
        }
    }

    /// The good result of the calibration stands above a row whose readings have stopped, or never came: after three seconds the row says so, and the next reading is
    /// there at once. Red: a dash and "…" for as long as the test ran.
    func testARowWithoutReadingsSaysSo() throws {
        let phone = phone([.touch, .motion, .audio]), clock = Clock()
        let motion = try XCTUnwrap(phone.engine.monitorForTesting(.motion) as? MotionMonitor), audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        var level = -52.0
        phone.engine.lapseClockForTesting = { clock.now }
        motion.steadyForTesting = { clock.now }
        audio.steadyForTesting = { clock.now }
        audio.recorderStartForTesting = { (true, true) }
        audio.recordingForTesting = { true }
        audio.currentLevelForTesting = { level }
        audio.deactivateAudioSessionForTesting = {}
        let rows = { phone.engine.dryRunReadings }, pump = Item265ArmingRig.pump
        phone.engine.startDryRun()
        defer { phone.engine.stopDryRun() }
        XCTAssertTrue(pump({ rows()[.audio]?.value == "-52 dBFS" }, 8), "a control: the test watches: \(rows())")
        XCTAssertNil(rows()[.motion], "it waits for its first reading")
        level = -160   // the recorder goes on and hears nothing
        clock.passed += .milliseconds(3_001)
        for sensor in [SensorType.motion, .audio] {
            let words = (sensor == .motion ? "Device motion" : "Sound") + " gets no readings, so it can't trip."
            XCTAssertTrue(pump({ rows()[sensor]?.detail == words }, 2), "\(sensor): \(String(describing: rows()[sensor]))")
            XCTAssertEqual(rows()[sensor]?.value, "-")
            XCTAssertEqual(rows()[sensor]?.hot, false)
        }
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.004, at: Date())
        level = -52
        XCTAssertTrue(pump({ rows()[.motion]?.value == "0.004 g" && rows()[.audio]?.value == "-52 dBFS" }, 2), "back at once: \(rows())")
        clock.passed += .milliseconds(3_001)
        XCTAssertTrue(pump({ rows()[.motion]?.value == "-" }, 2), "stopped again: \(String(describing: rows()[.motion]))")
    }

    // MARK: - On the event's screen

    /// The first reading after a silence can be the one that trips: a graph of it alone is an empty box, so it has none. Red: the box.
    func testOneReadingAloneHasNoGraph() throws {
        let phone = phone([.touch])
        for (motion, sound) in [([0.6], [-52.0, -31]), ([0.6, 0.4], [-52])] {
            let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], motionTrace: motion, audioTrace: sound)
            let shown = try shownOnScreen(NavigationStack { EventDetailView(event: event) }.environmentObject(phone.store).environmentObject(phone.engine)).shown
            XCTAssertEqual(shown.contains("Motion (g)"), motion.count > 1, "\(motion): \(shown)")
            XCTAssertEqual(shown.contains("Sound (dBFS)"), sound.count > 1, "\(sound): \(shown)")
        }
    }

    // MARK: - In an armed session

    private func phone(_ sensors: Set<SensorType>) -> Item265ArmingPhone {
        Item265ArmingRig.phone(timing: EngineCharacterizationTests.fastTiming) {
            $0.responseMode = .stealth
            $0.enabledSensors = sensors
        }
    }

    /// The newest incident, once its response has ended.
    private func touch(_ phone: Item265ArmingPhone, file: StaticString = #filePath, line: UInt = #line) throws -> Event {
        let before = Set(phone.store.events.map(\.id))
        phone.engine.handleTrip(.touch)
        let found = { phone.store.events.first { $0.stateChange == nil && !before.contains($0.id) } }
        XCTAssertTrue(Item265ArmingRig.pump(until: { found() != nil && !phone.engine.tripResponder.isHandlingTrigger }, timeout: 3), "the event",
                      file: file, line: line)
        return try XCTUnwrap(found(), file: file, line: line)
    }

    /// Motion's readings stopped long ago: the event has no graph of them. A second after them it has one, and after a glance at Control Center, under which
    /// Motion goes on reading, too. Red: an hour later the old graph.
    func testAnEventLongAfterMotionStoppedHasNoGraphOfIt() throws {
        let phone = phone([.touch, .motion]), clock = Clock()
        let motion = try XCTUnwrap(phone.engine.motionMonitorForTesting)
        motion.steadyForTesting = { clock.now }
        Item265ArmingRig.arm(phone)
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.004, at: Date())   // under its bar: no trip
        clock.passed = .seconds(1)
        XCTAssertEqual(try touch(phone).motionTrace, [0.004], "a second later it is the event's own")
        phone.engine.handleScenePhase(false)   // Control Center, and back
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(try touch(phone).motionTrace, [0.004], "a glance at Control Center takes none away")
        clock.passed = .seconds(3_600)
        XCTAssertEqual(try touch(phone).motionTrace, [], "an hour later there is none")
    }

    /// The microphone that is really made anew, as after a call that has ended, keeps what it heard just before. A guard.
    func testAMicrophoneMadeAnewKeepsWhatItHeard() {
        let clock = Clock(), audio = AudioMonitor()
        var made = 0
        audio.steadyForTesting = { clock.now }
        audio.recorderStartForTesting = { made += 1; return (true, true) }
        audio.recordingForTesting = { true }
        audio.currentLevelForTesting = { -52 }
        audio.start()
        defer { audio.stop() }
        let tick = audio.queuedMeterTickForTesting(calibration: false), before = made
        tick()
        audio.currentLevelForTesting = nil   // the test's level stands in place of the microphone and its restart
        tick()
        XCTAssertGreaterThan(made, before, "a control: it was made anew")
        clock.passed = .seconds(2)
        audio.currentLevelForTesting = { -47 }
        tick()
        XCTAssertEqual(audio.recentTrace(), [-52, -47])
    }

    /// The same of Sound, whose microphone a call holds, and the first reading after it begins a new graph. Red: the sound from before the call.
    func testAnEventLongAfterSoundStoppedHasNoGraphOfIt() throws {
        let clock = Clock()
        let audio = AudioMonitor()
        audio.steadyForTesting = { clock.now }
        audio.recorderStartForTesting = { (true, true) }
        var hears = true
        audio.recordingForTesting = { hears }
        audio.currentLevelForTesting = { hears ? -52 : -160 }
        audio.start()
        defer { audio.stop() }
        let tick = audio.queuedMeterTickForTesting(calibration: false)
        tick()
        tick()
        XCTAssertGreaterThanOrEqual(audio.recentTrace().count, 2, "a control: it hears")
        hears = false
        tick()
        clock.passed = .seconds(2)
        tick()
        XCTAssertGreaterThanOrEqual(audio.recentTrace().count, 2, "a microphone that starts anew costs no reading")
        clock.passed = .seconds(1_920)
        tick()
        XCTAssertEqual(audio.recentTrace(), [], "half an hour into the call")
        hears = true
        tick()
        XCTAssertEqual(audio.recentTrace(), [-52], "after the call: what it hears now, and nothing from before")
    }
}
