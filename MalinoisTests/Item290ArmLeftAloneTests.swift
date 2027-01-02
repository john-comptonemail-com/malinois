//
//  Item290ArmLeftAloneTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.18's row 23: "Before you arm" comes up, the phone is put down, and after a minute without a touch the arm ends by itself. Nothing said so:
//  whoever walked away believed that the phone was armed (ADR 0072's decision 7 had "no record"). Now an entry says it, and Home since when nothing was monitored
//  (words.html, 18, 30 and 31; approved by the developer, 2026-12-24). Written before the entry, red at that commit unless marked a guard. And, after the
//  outside look at Tripwires (A8), Malinois ended on that screen: the last two.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290ArmLeftAloneTests: XCTestCase {
    private static let kind = "armingLeftUntouched"
    nonisolated private static let screens = ["Disarm", "GuidedAccess", "VoiceControl", "NoDelete"].map { "com.malinois.onboarding.acknowledged\($0)Briefing" }
    /// The Simulator's own acknowledgments, put back after each test.
    nonisolated(unsafe) private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290ArmLeftAlone")
        for key in Self.screens {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(false, forKey: key)   // a new install: the screen is due
        }
    }

    override func tearDown() {
        for key in Self.screens {
            if let value = saved[key] { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The clock that no setting moves and that goes on through sleep, as a test turns it.
    private final class Clock {
        private let start = ContinuousClock.now
        /// Whether it runs by itself, as an iPhone's does.
        var runs = true
        var ahead = Duration.zero
        private var stoppedAt: ContinuousClock.Instant?
        var now: ContinuousClock.Instant {
            if runs { return ContinuousClock.now + ahead }
            stoppedAt = stoppedAt ?? ContinuousClock.now
            return (stoppedAt ?? start) + ahead
        }
    }

    private struct Phone {
        let engine: MonitoringEngine, store: EventStore, clock: Clock
        @MainActor var entries: [Event] { store.events.filter { $0.stateChange == Item290ArmLeftAloneTests.kind } }
        @MainActor var home: [HomeAfterDisarm.Line] { HomeAfterDisarm(of: store, reArmNotice: false).lines }
    }

    private func phone(minute: TimeInterval = 0.3) -> Phone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.firstArmBriefingTimeout = minute
        let settings = AppSettings(alarm: true), store = EventStore(), clock = Clock()
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(), camera: FakeCamera(), timing: timing))
        engine.lapseClockForTesting = { clock.now }
        return Phone(engine: engine, store: store, clock: clock)
    }

    private func leaveAlone(_ phone: Phone, line: UInt = #line) {
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        XCTAssertNotNil(phone.engine.firstArmBriefing, "the screen shows - a control", line: line)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .disarmed }, timeout: 4), "the arm ends by itself - a control", line: line)
    }

    /// The minute passes: one entry in the approved words, of no armed session and with no alert, and Home says since when nothing has been monitored, in
    /// orange. Red: neither.
    func testAMinuteWithoutATouchLeavesAnEntryAndHomeSaysSo() throws {
        let phone = phone(), before = Date()
        leaveAlone(phone)
        XCTAssertEqual(phone.store.events.compactMap(\.stateChange), [Self.kind], "one entry, and nothing else")
        let entry = try XCTUnwrap(phone.entries.first)
        XCTAssertEqual(entry.sensorSummary, "Arming stopped: the “Before you arm” screen was left untouched for a minute")
        XCTAssertEqual(entry.armedSession, Event.noArmedSession, "it belongs to no armed session")
        XCTAssertTrue((before...Date()).contains(entry.startDate), "\(entry.startDate)")
        XCTAssertEqual(phone.home, [.armingStopped(entry.startDate, armedSince: false)])
        XCTAssertEqual(phone.home.map(\.warns), [true])
        XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: Self.kind), "no alert")
    }

    /// Without Guided Access the iPhone sleeps on this screen, and the wait ends only when somebody wakes it. The entry has the time at which the minute was
    /// over, not that of the waking: "Arming stopped at 7:01 AM. Nothing has been monitored since." would read as if Malinois had watched until 7:01. Red once
    /// there is an entry: it had the time of the waking.
    func testAfterANightsSleepTheEntryHasTheMinutesEnd() throws {
        let phone = phone(minute: 1)
        phone.engine.logStateChange(.fixed(.gaLifted))   // dated after the minute's end, by the calendar
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        phone.clock.ahead = .seconds(8 * 3_600)   // the iPhone slept, and wakes
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .disarmed }, timeout: 4), "a control")
        let entry = try XCTUnwrap(phone.entries.first, "no entry")
        XCTAssertEqual(Date().timeIntervalSince(entry.startDate), 8 * 3_600, accuracy: 5)
        XCTAssertEqual(entry.endDate, entry.startDate)
        XCTAssertEqual(phone.home, [.armingStopped(entry.startDate, armedSince: false)])
        XCTAssertEqual(phone.store.events.first?.id, entry.id, "in its place in the log: the last thing that happened")
    }

    /// Anybody can tap ARM and wait. While the last entry in the log is one of these, less than ten minutes old, and nobody has read it, another says nothing new:
    /// Home's line has the first one's time and stays true. After ten minutes, after anything else in the log, or once the log was opened, it is told again.
    /// Red: no entry at all.
    func testOneThatNobodyHasReadStandsForTenMinutes() throws {
        let phone = phone()
        leaveAlone(phone)
        let first = try XCTUnwrap(phone.entries.first, "no entry").startDate
        leaveAlone(phone)
        XCTAssertEqual(phone.entries.count, 1, "a second within ten minutes")
        XCTAssertEqual(phone.home, [.armingStopped(first, armedSince: false)])
        phone.engine.logStateChange(.fixed(.gaLifted))
        leaveAlone(phone)
        XCTAssertEqual(phone.entries.count, 2, "after something else in the log")
        phone.store.markAllSeen()
        leaveAlone(phone)
        XCTAssertEqual(phone.entries.count, 3, "once the log was opened")
        XCTAssertEqual(phone.home, [.armingStopped(try XCTUnwrap(phone.entries.first).startDate, armedSince: false)], "and Home says so again")
    }

    /// The same by the times in the log alone: ten minutes later there is another, and so there is with the clock set back, which gives the last one a time to come.
    func testAfterTenMinutesItIsToldAgain() {
        for (ago, more) in [(590.0, 0), (610, 1), (-120, 1)] {
            let phone = phone()
            phone.engine.logStateChange(.fixed(.armingLeftUntouched), at: Date().addingTimeInterval(-ago), armedSession: Event.noArmedSession)
            let earlier = phone.entries.count
            leaveAlone(phone)
            XCTAssertEqual(phone.entries.count - earlier, more, "the last one \(ago) s ago")
        }
    }

    /// The minute runs on the clock that no setting moves: the iPhone's own, set forward by an hour, ends it early no more, and the entry's "for a minute" is true.
    /// Here that clock stands while the iPhone's own goes on. Red: the arm ended.
    func testTheIPhonesOwnClockDoesNotEndTheMinute() {
        let phone = phone()
        phone.clock.runs = false
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        XCTAssertNotNil(phone.engine.firstArmBriefing, "the screen stays")
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck)
        phone.clock.ahead = .seconds(0.2)
        phone.engine.noteFirstArmBriefingActivity()
        phone.clock.ahead = .seconds(0.4)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertNotNil(phone.engine.firstArmBriefing, "a touch began the minute anew")
        phone.clock.ahead = .seconds(0.6)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .disarmed }, timeout: 3), "and it ends by that clock - a control")
        XCTAssertEqual(phone.entries.count, 1)
    }

    /// An arm that the owner ends or takes further leaves no such entry. A guard.
    func testAnArmThatGoesOnOrIsCancelledLeavesNone() {
        let phone = phone()
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        phone.engine.cancelArming()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(phone.store.events.count, 0, "Cancel on the first screen")
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        phone.engine.acknowledgeFirstArmBriefing()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(phone.engine.state, .arming, "the countdown goes on - a control")
        XCTAssertEqual(phone.entries.count, 0)
        phone.engine.cancelArming()
    }

    // MARK: - Malinois ended on that screen

    private static let ended = "Arming did not complete: Malinois ended before the phone was armed"

    /// What the next start of Malinois finds, and does, after this one was ended.
    private func openedAgain() -> Phone {
        let phone = phone()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        phone.store.drainIOForTesting()
        return phone
    }

    /// The iPhone was put down on that screen and slept, and iOS ended Malinois before anybody woke it: the minute's own entry was never written. The next start
    /// says that the phone was not armed, once, and Home asks for the log. Red: nothing said so, and Home stayed calm about the session before.
    func testWhereMalinoisEndedOnThatScreenTheNextStartSaysSo() throws {
        let first = phone(minute: 60)
        first.engine.beginArming()
        first.engine.startCountdownTapped()
        XCTAssertNotNil(first.engine.firstArmBriefing, "the screen shows - a control")
        let next = openedAgain()
        XCTAssertEqual(next.store.events.map(\.sensorSummary), [Self.ended], "one entry, and nothing else")
        XCTAssertEqual(next.home, [.readTheLog])
        XCTAssertEqual(next.engine.state, .disarmed, "and it arms nothing by itself")
        XCTAssertNil(Item290Mark.saved()[.countdown], "said, so its mark is gone")
        XCTAssertEqual(openedAgain().store.events.count, 1, "once")
        // "I understand", and ended in the countdown that follows: the same words.
        first.engine.acknowledgeFirstArmBriefing()
        XCTAssertEqual(first.engine.state, .arming, "a control")
        XCTAssertEqual(openedAgain().store.events.map(\.sensorSummary), [Self.ended, Self.ended])
    }

    /// Only there: whoever has not tapped Start countdown yet knows that nothing counts down, and an arm that was cancelled, or that ended by itself after the
    /// minute, has said what it had to. A guard.
    func testNothingIsSaidOfAnArmThatHadNotStartedOrWasOver() {
        let phone = phone()
        phone.engine.beginArming()
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "the arming screen - a control")
        XCTAssertEqual(openedAgain().store.events.count, 0, "ended before Start countdown")
        phone.engine.startCountdownTapped()
        XCTAssertNotNil(phone.engine.firstArmBriefing, "the screen shows - a control")
        phone.engine.cancelArming()
        XCTAssertEqual(openedAgain().store.events.count, 0, "Cancel")
        leaveAlone(phone)
        XCTAssertEqual(openedAgain().store.events.compactMap(\.stateChange), [Self.kind], "a minute without a touch")
    }
}
