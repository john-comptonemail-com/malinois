//
//  Item265PadQuietTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6, part 6 (docs/design/arming-share-settings.md, section 6; ADR 0115, changing ADR 0060's
//  decision 2): two deadlines where there was one. A fresh warning waits while a key was pressed in the last 20 seconds,
//  and never past 30 seconds after the pad opened; the front camera's white light still waits for 20 seconds after each
//  key, with no 30-second end. Both on the uptime clock, each pad numbered, a timer's callback reading the deadlines
//  again, a deadline passed while away acted on once at the return. The test gives the pad its clock and fires the
//  deadline's callback when that clock says; the real timers are set far off. Written before the change, red at that
//  commit. Two guards of the first TestFlight candidate's look run the pad's own timer on a clock that runs with the
//  real one, and type on the armed screen's own pad.
//

import Combine
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

/// A disarm host that counts what the pad asks of it.
@MainActor
final class Item265PadHost: DisarmEntryHost {
    var isSessionActive = true
    private(set) var proximityPauses = 0
    private(set) var proximityResumes = 0
    private(set) var presentationChanges = 0
    func pauseProximityForEntry() { proximityPauses += 1 }
    func resumeProximityAfterEntry() { proximityResumes += 1 }
    func disarmPresentationChanged() { presentationChanges += 1 }
}

@MainActor
final class Item265PadQuietTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265PadQuiet")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The design's windows, the pad's own timers set far off so only the test's callbacks end a window.
    private static let timing: EngineTiming = {
        var t = EngineCharacterizationTests.fastTiming
        t.disarmActivityGrace = 20
        t.disarmWarningCap = 30
        t.disarmEntryTimeout = 600
        t.disarmEntryCeiling = 1_200
        return t
    }()

    /// The pad's clock, moved by the test: the uptime, and the phone's adjustable clock moving with it unless a test
    /// sets that apart.
    private final class Clock {
        var now = ContinuousClock.now
        var wall = Date()
        func advance(_ seconds: Double) {
            now = now.advanced(by: .milliseconds(Int64(seconds * 1_000)))
            wall = wall.addingTimeInterval(seconds)
        }
    }

    /// The pad's clock running with the real one, moved ahead by the test: a real timer the pad sets for a deadline ends
    /// when this clock says the deadline has come.
    private final class RunningClock {
        private var ahead = Duration.zero
        var now: ContinuousClock.Instant { ContinuousClock.now.advanced(by: ahead) }
        var wall: Date { Date().addingTimeInterval(ahead / .milliseconds(1) / 1_000) }
        /// Moves the clock ahead until `seconds` have passed since `start`.
        func move(to seconds: Double, since start: ContinuousClock.Instant) {
            ahead += .milliseconds(Int64(seconds * 1_000)) - (now - start)
        }
    }

    /// An armed phone in Alert mode, the settings the warning tests use.
    private func armedPhone() -> Item265ArmingPhone {
        let phone = Item265ArmingRig.phone(timing: Self.timing) {
            $0.responseMode = .alert; $0.captureMode = .photo; $0.cameraPosition = .front
            $0.enabledSensors = [.touch, .motion]
        }
        Item265ArmingRig.arm(phone)
        return phone
    }

    /// An armed phone in Alert mode with a warning owed while the pad is up: the pad open, the test's clock given to it.
    private func padOpenWithAWarningOwed() -> (Item265ArmingPhone, DisarmEntryCoordinator, Clock) {
        let phone = armedPhone()
        let pad = phone.engine.disarmEntryForTesting
        let clock = Clock()
        pad.uptimeForTesting = { clock.now }
        pad.wallClockForTesting = { clock.wall }
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)   // a trip while the owner may be typing: its warning is owed
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .armed }, timeout: 3), "the trip's response ends")
        XCTAssertFalse(phone.engine.alertActive, "held back while a key was pressed in the last 20 seconds")
        return (phone, pad, clock)
    }

    /// Keys every 5 seconds: the owed warning shows above the pad at 30 seconds from its opening. Red: only when the pad
    /// closes.
    func testTheWarningWaitsAtMostThirtySecondsFromTheOpening() {
        let (phone, pad, clock) = padOpenWithAWarningOwed()
        defer { phone.engine.disarm() }
        for _ in 0..<5 {
            clock.advance(5)
            phone.engine.noteDisarmActivity()
        }
        clock.advance(4)   // 29 s: still waiting
        pad.quietWindowEndedForTesting(pad: pad.padNumber)
        XCTAssertFalse(phone.engine.alertActive, "29 s")
        clock.advance(1)   // 30 s
        pad.quietWindowEndedForTesting(pad: pad.padNumber)
        XCTAssertTrue(phone.engine.alertActive, "shown at 30 s, keys still coming")
        XCTAssertTrue(phone.engine.disarmEntryActive, "above the pad, still open")
    }

    /// A key at 29.8 seconds leaves the 30-second deadline to a real 0.2-second timer; a key 0.25 seconds later, before
    /// that timer has run, finds the deadline passed: the owed warning shows at once, with the real timer and no test
    /// callback (the end look's astra-7). Red: that key took the timer away, and nothing showed the warning.
    func testAKeyJustPastThirtySecondsShowsTheOwedWarning() {
        let (phone, _, clock) = padOpenWithAWarningOwed()
        defer { phone.engine.disarm() }
        clock.advance(29.8)
        phone.engine.noteDisarmActivity()   // the cap's real timer, 0.2 s
        clock.advance(0.25)
        phone.engine.noteDisarmActivity()   // no run-loop turn between: that timer has not run
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.alertActive }, timeout: 1), "shown past 30 s")
        XCTAssertTrue(phone.engine.disarmEntryActive, "above the pad, still open")
    }

    /// Keys every 5 seconds, the last at 28, then none: the owed warning shows at 30 seconds from the opening, by the real
    /// timer that last key set for the 2 seconds left, not for its own 20, with no test callback (the candidate's look,
    /// gpt6.2-astra-10). The pad's clock runs with the real one, moved ahead at each key. Passes at red: a guard against
    /// a timer set for the key's 20 seconds alone, which would show it 20 seconds after that key.
    func testTheLastKeyBeforeThirtySecondsLeavesTheWarningToARealTimer() {
        let phone = armedPhone()
        defer { phone.engine.disarm() }
        let pad = phone.engine.disarmEntryForTesting
        let clock = RunningClock()
        pad.uptimeForTesting = { clock.now }
        pad.wallClockForTesting = { clock.wall }
        let opened = clock.now
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)   // a trip while the owner may be typing: its warning is owed
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .armed }, timeout: 3), "the trip's response ends")
        for seconds in [5.0, 10, 15, 20, 25, 28] {
            clock.move(to: seconds, since: opened)
            phone.engine.noteDisarmActivity()
        }
        XCTAssertFalse(phone.engine.alertActive, "28 s: held back")
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.alertActive }, timeout: 6),
                      "shown at 30 s by the pad's own timer")
        XCTAssertTrue(phone.engine.disarmEntryActive, "above the pad, still open")
    }

    /// A key typed on the armed screen's own pad reaches the engine: 25 seconds after the pad opened with no key since,
    /// the white light no longer waits, and a key typed on the screen's pad makes it wait again (the candidate's look,
    /// gpt6.2-astra-13). The other tests tell the engine of a key themselves. Passes at red: a guard against a pad that
    /// no longer passes its keys on.
    func testAKeyTypedOnTheArmedScreensPadReachesTheEngine() throws {
        let phone = armedPhone()
        defer { phone.engine.disarm() }
        let pad = phone.engine.disarmEntryForTesting
        let clock = Clock()
        pad.uptimeForTesting = { clock.now }
        pad.wallClockForTesting = { clock.wall }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let recorder = OnScreenRecorder()
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: ArmedView()
            .environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(CameraController())
            .environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        phone.engine.beginDisarmEntry()
        XCTAssertTrue(Item265ArmingRig.pump(until: { recorder.actions["PIN key 1"] != nil }, timeout: 3),
                      "the pad's keys: \(recorder.shown)")
        clock.advance(25)
        XCTAssertFalse(pad.lightSuppressed, "25 s without a key: the light no longer waits")
        recorder.actions["PIN key 1"]?()
        XCTAssertTrue(pad.lightSuppressed, "a key on the screen's pad: it waits again")
    }

    /// The white light still waits while keys come, at 31 seconds, with and without a warning owed. Red if the two
    /// deadlines were one.
    func testTheLightStillWaitsForTheKeysAfterThirtySeconds() {
        let (phone, pad, clock) = padOpenWithAWarningOwed()
        defer { phone.engine.disarm() }
        for _ in 0..<6 {
            clock.advance(5)
            phone.engine.noteDisarmActivity()
        }
        clock.advance(1)   // 31 s, a key a second ago
        pad.quietWindowEndedForTesting(pad: pad.padNumber)
        XCTAssertTrue(phone.engine.alertActive, "the warning shown")
        XCTAssertFalse(pad.warningSuppressed, "the warning's deadline passed")
        XCTAssertTrue(pad.lightSuppressed, "the light's not: a key a second ago")
        XCTAssertFalse(phone.engine.mayFlashScreen, "no white light")
    }

    /// A correct PIN at 29 seconds: no warning (a control). An idle pad: the warning at 20 seconds after the last key (a
    /// control).
    func testACorrectPINBeforeTheDeadlineAndAnIdlePad() {
        var (phone, pad, clock) = padOpenWithAWarningOwed()
        clock.advance(29)
        phone.engine.disarm()   // the correct PIN
        XCTAssertFalse(phone.engine.alertActive)
        (phone, pad, clock) = padOpenWithAWarningOwed()
        defer { phone.engine.disarm() }
        clock.advance(19)
        pad.quietWindowEndedForTesting(pad: pad.padNumber)
        XCTAssertFalse(phone.engine.alertActive, "19 s idle")
        clock.advance(1)
        pad.quietWindowEndedForTesting(pad: pad.padNumber)
        XCTAssertTrue(phone.engine.alertActive, "20 s idle")
    }

    /// A deadline that passed while the app was away is acted on once at the return, before a key can move it. Red: the
    /// return showed nothing.
    func testADeadlinePassedWhileAwayIsActedOnAtTheReturn() {
        let (phone, _, clock) = padOpenWithAWarningOwed()
        defer { phone.engine.disarm() }
        clock.advance(35)   // away, no timer fired
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(phone.engine.alertActive, "shown at the return")
    }

    /// A key after the 20 seconds ran out and before the timer's callback, in both orders (-49, -73): key first, nothing
    /// at the stale callback and exactly one warning at the recomputed deadline with the pad still open; callback first,
    /// exactly one, at the callback; then the stale callbacks again, still one. Red.
    func testAKeyBetweenTheDeadlineAndItsCallbackInBothOrders() {
        for keyFirst in [true, false] {
            let (phone, pad, clock) = padOpenWithAWarningOwed()
            var shown = 0
            let watch = phone.engine.$alertActive.dropFirst().filter { $0 }.sink { _ in shown += 1 }
            let number = pad.padNumber
            clock.advance(20.1)
            if keyFirst {
                phone.engine.noteDisarmActivity()
                pad.quietWindowEndedForTesting(pad: number)
                XCTAssertEqual(shown, 0, "key first: nothing at the stale callback")
                clock.advance(9.9)   // 30 s from the opening: the warning's deadline
                pad.quietWindowEndedForTesting(pad: number)
                XCTAssertEqual(shown, 1, "key first: one at the recomputed deadline")
            } else {
                pad.quietWindowEndedForTesting(pad: number)
                XCTAssertEqual(shown, 1, "callback first: one, at the callback")
                phone.engine.noteDisarmActivity()
            }
            pad.quietWindowEndedForTesting(pad: number)
            pad.quietWindowEndedForTesting(pad: number)
            XCTAssertEqual(shown, 1, "\(keyFirst ? "key" : "callback") first: still one")
            XCTAssertTrue(phone.engine.disarmEntryActive, "the pad's lifetime as before")
            watch.cancel()
            phone.engine.disarm()
        }
    }

    /// A timer from an earlier pad is refused. Red: it ended the window of the pad open now.
    func testATimerFromAnEarlierPadIsRefused() {
        let (phone, pad, clock) = padOpenWithAWarningOwed()
        defer { phone.engine.disarm() }
        let earlier = pad.padNumber
        phone.engine.endDisarmEntry()
        XCTAssertTrue(phone.engine.alertActive, "the pad closed without a PIN: shown")
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.alertActive }, timeout: 5), "and over")
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .armed }, timeout: 3))
        XCTAssertNotEqual(pad.padNumber, earlier, "a pad of its own")
        clock.advance(25)
        pad.quietWindowEndedForTesting(pad: earlier)
        XCTAssertFalse(phone.engine.alertActive, "the earlier pad's timer refused")
    }

    /// The deadlines are not moved by a change of the phone's clock. Red: read from the adjustable clock.
    func testTheDeadlinesAreNotMovedByAChangeOfThePhonesClock() {
        let host = Item265PadHost()
        let pad = DisarmEntryCoordinator(timing: Self.timing)
        pad.host = host
        let clock = Clock()
        pad.uptimeForTesting = { clock.now }
        var wall = Date()
        pad.wallClockForTesting = { wall }
        pad.begin()
        wall = wall.addingTimeInterval(3_600)   // the phone's clock set an hour ahead
        clock.advance(1)
        XCTAssertTrue(pad.warningSuppressed, "a second after the opening")
        XCTAssertTrue(pad.lightSuppressed)
    }

    /// T1: the engine's own pad pauses the proximity tripwire at its opening and resumes it at its Cancel (a guard).
    func testTheProximityTripwireIsPausedWhileThePadIsUp() {
        let phone = Item265ArmingRig.phone(timing: Self.timing) { $0.enabledSensors = [.touch, .motion, .proximity] }
        let proximity = FakeSensorMonitor(type: .proximity)
        phone.engine.replaceMonitorForTesting(proximity)
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        XCTAssertTrue(proximity.isWatching)
        phone.engine.beginDisarmEntry()
        XCTAssertFalse(proximity.isWatching, "paused at the opening")
        phone.engine.endDisarmEntry()
        XCTAssertTrue(proximity.isWatching, "resumed at the Cancel")
    }
}
