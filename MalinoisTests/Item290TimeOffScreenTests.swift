//
//  Item290TimeOffScreenTests.swift
//  MalinoisTests
//
//  The summary of the times that Malinois was off the screen in an armed session (ADR 0134): from the sixth on they have no entry of their own, so one
//  more entry gives the number and the length of them all, at the disarm, or at the next start where Malinois was closed or the iPhone restarted. Until
//  then an hour off the screen could leave no trace. Malinois is stopped after each write that it takes, and opened again. Red at the commit before.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290TimeOffScreenTests: XCTestCase {
    /// The clock that a time off the screen is measured on, in the test's hand.
    private final class Clock {
        var now = ContinuousClock.now
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290TimeOffScreen")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Helpers

    private func folder() throws -> URL { try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder") }

    private func armedPhone(_ clock: Clock, store: EventStore? = nil) -> Item290ArmedPhone {
        let phone = Item290ArmedRig.phone(store: store)
        phone.engine.lapseClockForTesting = { clock.now }
        Item290ArmedRig.arm(phone)
        return phone
    }

    private func leave(_ phone: Item290ArmedPhone) { phone.engine.handleEnteredBackground() }

    private func comeBack(_ phone: Item290ArmedPhone, _ clock: Clock, after seconds: Double) {
        clock.now += .seconds(seconds)
        phone.engine.handleScenePhase(true)
    }

    private func leaveAndComeBack(_ phone: Item290ArmedPhone, _ clock: Clock, after lengths: [Double]) {
        for length in lengths {
            leave(phone)
            comeBack(phone, clock, after: length)
        }
    }

    private func isASummary(_ event: Event) -> Bool { event.stateChange?.hasPrefix("timeAway") == true }
    private func summaries(_ store: EventStore) -> [String] { store.events.filter { !$0.isMirrored && isASummary($0) }.compactMap(\.stateChange) }

    /// The session of the newest "armed" entry.
    private func session(_ store: EventStore) throws -> String {
        try XCTUnwrap(store.events.first { $0.stateChange == "armed" }?.id.uuidString, "armed - a control")
    }

    /// The phone stopped now, its log saved.
    private func stop(_ phone: Item290ArmedPhone, _ what: String) throws -> Item290Stop {
        phone.store.drainIOForTesting()
        return Item290Stop.now(after: what, in: try folder())
    }

    // MARK: - At the disarm

    /// Nine times, 1 h 4 min in all, and then the right PIN: one entry with the number and the length of all nine, just before "disarmed" and under the
    /// session's name, so that a ZIP of that session shows it. It alerts nobody, doesn't count as new, and Home says that monitoring was interrupted.
    /// Red: no entry, and an hour of it nowhere.
    func testNineTimesOffTheScreenHaveASummaryAtTheDisarm() throws {
        let clock = Clock(), phone = armedPhone(clock), name = try session(phone.store)
        leaveAndComeBack(phone, clock, after: [600, 600, 600, 600, 600, 300, 300, 180, 60])
        XCTAssertEqual(summaries(phone.store), [], "not before the session is over")
        phone.engine.disarm()
        XCTAssertEqual(summaries(phone.store), ["timeAway.9.3840"], "once")
        XCTAssertEqual(phone.store.events.prefix(2).map(\.stateChange), ["disarmed", "timeAway.9.3840"], "just before \"disarmed\"")
        let summary = phone.store.events[1]
        XCTAssertEqual(summary.sensorSummary, "Malinois left the screen 9 times while armed: 1 h 4 min not watched in all")
        XCTAssertEqual(summary.armedSession, name)
        let disarmed = phone.store.events[0]
        XCTAssertTrue(EvidenceExporter.watch(around: disarmed, in: phone.store.events).contains(summary.id), "in a ZIP of the session")
        XCTAssertNil(RecordRules.alertOnTheWatch(summary), "no alert on the Watch")
        XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: "timeAway.9.3840"), "nor on another device")
        XCTAssertFalse(RecordRules.isNewUntilRead(summary), "not counted as new")
        XCTAssertFalse(summary.staysByItsKind, "and it goes up with the others")
        XCTAssertNil(Item290Mark.saved()[.timeOffScreen], "nothing is left for a start")
        XCTAssertEqual(HomeAfterDisarm.place(of: summary), .interrupted, "Home says that monitoring was interrupted")
    }

    /// Five times have an entry each, with its length, and nothing more is said of them. Six have the summary. The next session counts from none.
    func testFiveTimesHaveNoSummaryAndSixHaveOne() {
        let clock = Clock(), phone = armedPhone(clock)
        leaveAndComeBack(phone, clock, after: [10, 10, 10, 10, 10])
        XCTAssertNil(Item290Mark.saved()[.timeOffScreen], "nothing is saved before the sixth")
        phone.engine.disarm()
        XCTAssertEqual(summaries(phone.store), [])
        Item290ArmedRig.arm(phone)
        leaveAndComeBack(phone, clock, after: [10, 10, 10, 10, 10, 10])
        phone.engine.disarm()
        XCTAssertEqual(summaries(phone.store), ["timeAway.6.60"], "the second session's own six")
        Item290ArmedRig.arm(phone)
        leaveAndComeBack(phone, clock, after: [10])
        phone.engine.disarm()
        XCTAssertEqual(summaries(phone.store), ["timeAway.6.60"], "a third with one: none")
    }

    /// Ten times of 0.7 s are seven seconds, not ten times none; and six that are over at once are said to be a second, never none.
    func testShortTimesAddUp() {
        let clock = Clock(), phone = armedPhone(clock)
        leaveAndComeBack(phone, clock, after: Array(repeating: 0.7, count: 10))
        phone.engine.disarm()
        XCTAssertEqual(summaries(phone.store), ["timeAway.10.7"])
        Item290ArmedRig.arm(phone)
        leaveAndComeBack(phone, clock, after: Array(repeating: 0.01, count: 6))
        phone.engine.disarm()
        XCTAssertEqual(summaries(phone.store).first, "timeAway.6.1")
    }

    /// iOS never said that Malinois was back, and the right PIN came all the same: the time until then counts, and the next session's first time off the
    /// screen has its entry.
    func testATimeStillOpenAtTheDisarmCounts() {
        let clock = Clock(), phone = armedPhone(clock)
        leaveAndComeBack(phone, clock, after: [10, 10, 10, 10, 10])
        leave(phone)
        clock.now += .seconds(300)
        phone.engine.disarm()
        XCTAssertEqual(summaries(phone.store), ["timeAway.6.350"])
        Item290ArmedRig.arm(phone)
        leaveAndComeBack(phone, clock, after: [20])
        XCTAssertEqual(phone.store.events.first?.stateChange, "resumed.20")
        phone.engine.disarm()
    }

    /// A countdown that is left again and again was never armed: no summary of it, and a stopped session's, which a start has still to write, stays.
    func testACountdownHasNoSummaryAndTakesNoneAway() {
        let clock = Clock()
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 60 }
        phone.engine.lapseClockForTesting = { clock.now }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        for _ in 0..<7 {
            leave(phone)
            phone.engine.handleScenePhase(true)
        }
        let earlier = SavedSession.TimeOffScreen(session: UUID().uuidString, times: 7, seconds: 70)
        SavedSession().timeOffScreen(is: earlier)
        phone.engine.cancelArming()
        XCTAssertEqual(phone.engine.state, .disarmed, "a control")
        XCTAssertEqual(summaries(phone.store), [])
        XCTAssertEqual(SavedSession().readAtAStart(startUp: nil).timeOffScreen, earlier, "another session's stays")
    }

    // MARK: - After a stop

    /// Malinois closed while it was off the screen for the ninth time: nine times, and at least the length of the eight that ended. Closed on the screen after
    /// the ninth: the length of all nine. The same where the iPhone was restarted. Each once, just after the stop's entry and under the stopped session's name;
    /// and the start after that writes none. Red: only that monitoring was interrupted.
    func testAStopHasItsSummaryAtTheNextStart() throws {
        for (offTheScreen, restarted, kind, words) in [
            (true, false, "timeAwayBeforeStop.9.3780", "Malinois left the screen 9 times before it stopped: at least 1 h 3 min not watched in all"),
            (true, true, "timeAwayBeforeStop.9.3780", "Malinois left the screen 9 times before it stopped: at least 1 h 3 min not watched in all"),
            (false, false, "timeAwayBeforeStop.9.3840", "Malinois left the screen 9 times before it stopped: at least 1 h 4 min not watched in all"),
            (false, true, "timeAwayBeforeStop.9.3840", "Malinois left the screen 9 times before it stopped: at least 1 h 4 min not watched in all")
        ] {
            let what = "\(offTheScreen ? "off" : "on") the screen, \(restarted ? "restarted" : "closed")"
            let clock = Clock(), phone = armedPhone(clock), name = try session(phone.store)
            let earlier = summaries(phone.store)   // of the rounds before this one, whose log it goes on with
            leaveAndComeBack(phone, clock, after: [600, 600, 600, 600, 600, 300, 300, 180])
            leave(phone)
            if !offTheScreen { comeBack(phone, clock, after: 60) }
            var stop = try stop(phone, what)
            if restarted {
                var marks = stop.marks
                let now = try XCTUnwrap(BootStamp.current(), "the start-up time - a control")
                marks[.startUp] = NSNumber(value: now.bootTime - 86_400)
                marks[.startUpRead] = NSNumber(value: now.bootTime - 3_600)
                stop = Item290Stop(after: what, marks: marks, journal: stop.journal, log: stop.log)
            }
            phone.engine.disarm()   // this one ends here: only what it left on disk goes on
            phone.store.drainIOForTesting()

            let (next, folder) = try Item290ArmedRig.launch(after: stop)
            XCTAssertEqual(summaries(next.store), [kind] + earlier, what)
            let place = try XCTUnwrap(next.store.events.firstIndex { isASummary($0) }), summary = next.store.events[place]
            XCTAssertEqual(summary.sensorSummary, words, what)
            XCTAssertEqual(summary.armedSession, name, what)
            let before = next.store.events[place + 1]
            XCTAssertEqual(before.interruptionCause, restarted ? InterruptionCause.rebooted.rawValue : InterruptionCause.terminated.rawValue,
                           "just after the stop's own entry, \(what)")
            XCTAssertEqual(before.armedSession, name, what)
            next.store.drainIOForTesting()
            XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.timeOffScreen] == nil }, timeout: 3), "on disk, nothing more is owed, \(what)")
            let (third, _) = try Item290ArmedRig.launch(after: .now(after: "that start", in: folder))
            XCTAssertEqual(summaries(third.store), [kind] + earlier, "once, \(what)")
            third.store.drainIOForTesting()
            TestIsolation.clearRecoveryFlags()
        }
    }

    /// Each write of the sixth time off the screen, the seventh and the disarm, and what Malinois finds when it is opened again after it. The value is
    /// saved before anything is written of a departure. From the disarm's own summary on a start writes none.
    func testAStopAfterAnyWriteLeavesOneSummary() throws {
        let clock = Clock(), phone = armedPhone(clock)
        leaveAndComeBack(phone, clock, after: [10, 10, 10, 10, 10])
        phone.store.drainIOForTesting()
        let writes = Item290Writes(of: phone.store, in: try folder())
        leaveAndComeBack(phone, clock, after: [100, 200])
        phone.engine.disarm()
        writes.finish()
        phone.store.drainIOForTesting()
        let stopped = "a stop of its session (closed), re-arm owed"
        func told(_ times: Int, _ seconds: Int) -> String { "timeAwayBeforeStop.\(times).\(seconds) and " + stopped }
        let expected: [(after: String, says: String, summary: String?)] = [
            ("saved timeOffScreen", told(6, 50), "timeAwayBeforeStop.6.50"),        // the sixth begins
            ("wrote lapsesCapped", told(6, 50), "timeAwayBeforeStop.6.50"),
            ("saved timeOffScreen", told(6, 150), "timeAwayBeforeStop.6.150"),      // and ends
            ("saved timeOffScreen", told(7, 150), "timeAwayBeforeStop.7.150"),      // the seventh
            ("saved timeOffScreen", told(7, 350), "timeAwayBeforeStop.7.350"),
            ("wrote timeAway.7.350", stopped, "timeAway.7.350"),                    // the disarm
            ("wrote disarmed", "no record", "timeAway.7.350"),                      // from here on it is over (ADR 0139)
            ("removed timeOffScreen", "no record", "timeAway.7.350"),
            ("removed armed", "no record", "timeAway.7.350"),
            ("removed session", "no record", "timeAway.7.350"),
            ("removed startUp", "no record", "timeAway.7.350"),
            ("removed startUpRead", "no record", "timeAway.7.350")
        ]
        XCTAssertEqual(writes.stops.map(\.after), expected.map(\.after), "the writes, in their order")
        for (stop, one) in zip(writes.stops, expected) {
            let again = try Item290ArmedRig.openedAgain(after: stop)
            XCTAssertEqual(again.says, one.says, "after: \(stop.after)")
            XCTAssertEqual(again.events.filter(isASummary).map(\.stateChange), [one.summary], "one summary, after: \(stop.after)")
        }
    }

    /// The start that tells of the stop, stopped itself after each of its writes: the start after it has the summary, once. "wrote a stop" and its marks gone
    /// among them, where nothing else says any more that a session was stopped.
    func testAStopOfTheNextStartLeavesOneSummaryToo() throws {
        let clock = Clock(), phone = armedPhone(clock)
        leaveAndComeBack(phone, clock, after: [10, 10, 10, 10, 10, 100, 200])
        let closed = try stop(phone, "closed on the screen")
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let (next, folder) = try Item290ArmedRig.launch(after: closed, unlocked: false)
        let writes = Item290Writes(of: next.store, in: folder)
        next.engine.handleScenePhase(true)
        next.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.timeOffScreen] == nil }, timeout: 3), "told - a control")
        writes.finish()
        XCTAssertEqual(writes.stops.map(\.after), [
            "wrote a stop", "wrote timeAwayBeforeStop.7.350", "saved reArmOwed", "removed armed", "removed session", "removed startUp", "removed startUpRead",
            "removed timeOffScreen"
        ])
        for stop in writes.stops {
            let again = try Item290ArmedRig.openedAgain(after: stop)
            XCTAssertEqual(again.events.filter(isASummary).map(\.stateChange), ["timeAwayBeforeStop.7.350"], "after: \(stop.after)")
            XCTAssertEqual(again.sessionsWithoutAnEnd, [], "after: \(stop.after)")
        }
        // The marks of the stop gone, its record there, and the summary not yet written.
        let first = try XCTUnwrap(writes.stops.first { $0.after == "wrote a stop" })
        let bare = Item290Stop(after: "all but the value gone", marks: first.marks.filter { $0.key == .timeOffScreen }, journal: first.journal, log: first.log)
        let again = try Item290ArmedRig.openedAgain(after: bare)
        XCTAssertEqual(again.says, "timeAwayBeforeStop.7.350")
    }

    /// Malinois comes on screen before the log can be read, as just after a restart: nothing of the summary is written or taken away until the unlock; then it is
    /// there, once, after the stop's own entry; and none at the start after.
    func testWithTheLogLockedTheSummaryWaits() throws {
        let clock = Clock(), phone = armedPhone(clock)
        leaveAndComeBack(phone, clock, after: [10, 10, 10, 10, 10, 100])
        let closed = try stop(phone, "closed on the screen")
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let lock = LockState()
        let (next, folder) = try Item290ArmedRig.launch(after: closed, unlocked: false, logSealed: lock)
        XCTAssertTrue(next.store.isWaitingForUnlock, "the log's reading waits - a control")
        next.engine.handleScenePhase(true)
        XCTAssertEqual(summaries(next.store), [])
        XCTAssertEqual(Item290Mark.saved()[.timeOffScreen], closed.marks[.timeOffScreen], "kept until then")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: folder.appendingPathComponent(Item290Stop.logName).path)
        lock.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        XCTAssertTrue(Item290ArmedRig.pump(until: { !summaries(next.store).isEmpty }, timeout: 3), "at the unlock")
        XCTAssertEqual(summaries(next.store), ["timeAwayBeforeStop.6.150"])
        let place = try XCTUnwrap(next.store.events.firstIndex { isASummary($0) })
        XCTAssertEqual(next.store.events[place + 1].interruptionCause, InterruptionCause.terminated.rawValue, "just after the stop's own entry")
        next.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.timeOffScreen] == nil }, timeout: 3))
        let (third, _) = try Item290ArmedRig.launch(after: .now(after: "that start", in: folder))
        XCTAssertEqual(summaries(third.store), ["timeAwayBeforeStop.6.150"], "once")
        third.store.drainIOForTesting()
    }

    /// The start that finds the stop is on a full iPhone, where no record can be saved, and is closed too: the start after it, with room again, writes the
    /// summary. Red if what was saved had gone with the entry in memory.
    func testOnAFullIPhoneTheSummaryIsTriedAgainAtTheNextStart() throws {
        let clock = Clock(), phone = armedPhone(clock)
        leaveAndComeBack(phone, clock, after: [10, 10, 10, 10, 10, 100])
        let closed = try stop(phone, "closed on the screen")
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let switches = EventStore.SwitchesForTesting()
        let (next, folder) = try Item290ArmedRig.launch(after: closed, switches: switches, unlocked: false)
        next.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        next.engine.handleScenePhase(true)
        XCTAssertEqual(summaries(next.store), ["timeAwayBeforeStop.6.150"], "in memory - a control")
        next.store.drainIOForTesting()
        Item290ArmedRig.pump(until: { false }, timeout: 0.3)
        let again = try Item290ArmedRig.openedAgain(after: .now(after: "a start on a full iPhone", in: folder))
        XCTAssertEqual(again.events.filter(isASummary).map(\.stateChange), ["timeAwayBeforeStop.6.150"])
        XCTAssertFalse(again.events.contains { $0.stateChange == "eventsNotSaved" }, "under the same number at each start: nothing is missing")
    }

    // MARK: - Whose it is

    /// Malinois is closed after the seventh time, and at the next start it arms the phone again by itself. The new session counts from none: five times leave
    /// nothing saved and nothing more in the log, and the sixth gives its own disarm a summary of six. The stopped one's stays as it was. A guard.
    func testAnAutomaticReArmCountsFromNone() throws {
        let clock = Clock(), phone = armedPhone(clock), name = try session(phone.store)
        leaveAndComeBack(phone, clock, after: [100, 100, 100, 100, 100, 100, 100])
        let closed = try stop(phone, "closed on the screen after the seventh")
        phone.engine.disarm()
        phone.store.drainIOForTesting()

        let (next, _) = try Item290ArmedRig.launch(after: closed, grace: 0)
        next.engine.lapseClockForTesting = { clock.now }
        next.engine.handleScenePhase(true)
        next.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { next.engine.state == .armed }, timeout: 5), "armed again by itself - a control")
        let second = try session(next.store)
        XCTAssertNotEqual(second, name, "a session of its own - a control")
        XCTAssertEqual(summaries(next.store), ["timeAwayBeforeStop.7.700"])
        next.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.timeOffScreen] == nil }, timeout: 3), "told, and on disk")
        leaveAndComeBack(next, clock, after: [10, 10, 10, 10, 10])
        XCTAssertNil(Item290Mark.saved()[.timeOffScreen], "five of its own")
        leaveAndComeBack(next, clock, after: [10])
        next.engine.disarm()
        XCTAssertEqual(summaries(next.store), ["timeAway.6.60", "timeAwayBeforeStop.7.700"])
        XCTAssertEqual(next.store.events.filter(isASummary).map(\.armedSession), [second, name], "each under its own session's name")
        next.store.drainIOForTesting()
    }

    /// What an earlier session left stands beside a later one that was stopped: the entry is the earlier one's, with its own numbers and under its name. The later
    /// one's sixth time writes over what is left, and its summary has its own numbers.
    func testEachSessionHasItsOwnNumbers() throws {
        let clock = Clock(), phone = armedPhone(clock), name = try session(phone.store), earlier = UUID().uuidString
        SavedSession().timeOffScreen(is: .init(session: earlier, times: 12, seconds: 1_200))
        leaveAndComeBack(phone, clock, after: [10, 10])
        let closed = try stop(phone, "closed after two")
        leaveAndComeBack(phone, clock, after: [10, 10, 10, 10])
        XCTAssertEqual(SavedSession().readAtAStart(startUp: nil).timeOffScreen, .init(session: name, times: 6, seconds: 60), "written over")
        phone.engine.disarm()
        XCTAssertEqual(summaries(phone.store), ["timeAway.6.60"])
        phone.store.drainIOForTesting()

        let (next, folder) = try Item290ArmedRig.launch(after: closed)
        XCTAssertEqual(next.store.events.filter(isASummary).map { [$0.stateChange, $0.armedSession] }, [["timeAwayBeforeStop.12.1200", earlier]])
        next.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.timeOffScreen] == nil }, timeout: 3))
        let (third, _) = try Item290ArmedRig.launch(after: .now(after: "that start", in: folder))
        XCTAssertEqual(summaries(third.store).count, 1, "once")
        third.store.drainIOForTesting()
    }

    /// The night before has its summary in the log, and the next one is cut off after six times: it has one of its own.
    func testAnEarlierNightsSummaryDoesNotStandForThisOne() throws {
        let clock = Clock(), phone = armedPhone(clock)
        leaveAndComeBack(phone, clock, after: [10, 10, 10, 10, 10, 10])
        phone.engine.disarm()
        Item290ArmedRig.arm(phone)
        leaveAndComeBack(phone, clock, after: [20, 20, 20, 20, 20, 20])
        let closed = try stop(phone, "the second night, closed")
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let (next, _) = try Item290ArmedRig.launch(after: closed)
        XCTAssertEqual(summaries(next.store), ["timeAwayBeforeStop.6.120", "timeAway.6.60"])
        next.store.drainIOForTesting()
    }

    /// The disarm takes its own session's value away, before the armed mark, and leaves another's; and what is told of takes only its own.
    func testOnlyItsOwnSessionTakesItAway() {
        let mine = UUID(), saved = SavedSession(), time = SavedSession.TimeOffScreen(session: mine.uuidString, times: 6, seconds: 60.5)
        var gone: [String] = []
        saved.retiredForTesting = { gone.append($0) }
        for (name, stays) in [(mine, false), (UUID(), true)] {
            Item290Mark.put([.armed: NSNumber(value: 0.5)])
            saved.named(name)
            saved.timeOffScreen(is: time)
            gone = []
            saved.ended(withThePIN: true)
            XCTAssertEqual(SavedSession().readAtAStart(startUp: nil).timeOffScreen, stays ? time : nil)
            XCTAssertEqual(gone, (stays ? [] : [SavedSession.Mark.timeOffScreen.rawValue]) + [SavedSession.Mark.armed.rawValue], "before the armed mark")
        }
        saved.timeOffScreenIsTold(of: UUID().uuidString)
        XCTAssertNotNil(Item290Mark.saved()[.timeOffScreen], "told of another session")
        saved.timeOffScreenIsTold(of: mine.uuidString)
        XCTAssertNil(Item290Mark.saved()[.timeOffScreen])
    }

    /// A damaged value, or one that Malinois never saves, makes no entry, such as "2 times" of one, and does not stay.
    func testADamagedValueMakesNoEntry() throws {
        let session = UUID().uuidString
        func value(_ session: String, _ times: Int, _ seconds: Double) throws -> NSObject {
            NSData(data: try JSONEncoder().encode(SavedSession.TimeOffScreen(session: session, times: times, seconds: seconds)))
        }
        let damaged: [NSObject] = [NSData(data: Data("no value".utf8)), NSNumber(value: 6), try value(session, 5, 50), try value(session, 1, 50), try value(session, 0, 0),
                                   try value(session, -6, 50), try value(session, 6, -1), try value("no session", 6, 50), try value(Event.noArmedSession, 6, 50)]
        for value in damaged {
            let (phone, _) = try Item290ArmedRig.launch(after: Item290Stop(after: "damaged", marks: [.timeOffScreen: value], journal: nil, log: nil))
            XCTAssertEqual(phone.store.events.map(\.stateChange), [], "\(value)")
            XCTAssertNil(Item290Mark.saved()[.timeOffScreen], "\(value)")
            phone.store.drainIOForTesting()
        }
        let longest = try value(session, 6, 1e300)
        let (phone, _) = try Item290ArmedRig.launch(after: Item290Stop(after: "very long", marks: [.timeOffScreen: longest], journal: nil, log: nil))
        XCTAssertEqual(summaries(phone.store), ["timeAwayBeforeStop.6.\(100 * 365 * 86_400)"], "no length stops a start")
        phone.store.drainIOForTesting()
    }

    // MARK: - On a full log

    /// Somebody who has the disarmed phone fills the log: ten wrong PINs, then 150 countdowns begun and cancelled. The summary is there until the Event Log was
    /// opened, and the ten wrong PINs with it.
    func testNobodyPushesTheSummaryOutBeforeItIsRead() throws {
        let clock = Clock(), phone = armedPhone(clock)
        leaveAndComeBack(phone, clock, after: [600, 600, 600, 600, 600, 600])
        phone.engine.disarm()
        for _ in 0..<10 { phone.engine.logStateChange(WrongPINPad.log.kind) }
        for _ in 0..<150 { phone.engine.logStateChange("armingCancelled") }
        XCTAssertEqual(phone.store.events.count, EventStore.maxAuditEvents, "a full log - a control")
        XCTAssertEqual(summaries(phone.store), ["timeAway.6.3600"], "unread, it stays")
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == WrongPINPad.log.kind }.count, 10)
        XCTAssertTrue(HomeAfterDisarm(of: phone.store, reArmNotice: false).lines.contains(.interrupted), "and Home goes on asking")
        phone.store.markAllSeen()
        for _ in 0..<100 { phone.engine.logStateChange("armingCancelled") }
        XCTAssertEqual(summaries(phone.store), [], "read, it goes in its turn")
    }
}
