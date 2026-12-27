//
//  Item290ArmedStopsTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 1's first test (docs/design/1.17/armed-session.md, section 5): Malinois can be
//  stopped between any two of its writes, by a close or a crash. At each write of an arm, a departure, the five-minute check, a
//  disarm, a cancel and a launch, the event log, its journal and the ten saved settings are kept as they are then, and
//  Malinois is opened again on them. The promise: no armed session without its end in the log, and no stop without its
//  session. What each stop leaves is written out, today's gaps too, each said to be one. A forced restart is harder: iOS puts a
//  saved setting on the iPhone's storage a little later, where the journal's line is at once. One test shows what a restart in
//  that moment costs; how long the moment is, no test can say. Written on 1.16.1's code and true of it.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290ArmedStopsTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Stops")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The watcher

    /// A control for the others: the watcher sees a change of a setting and a line of the journal inside the call that makes it,
    /// and nothing that is not one of the ten.
    func testTheWatcherSeesEachWriteAsItIsMade() throws {
        let phone = Item290ArmedRig.phone()
        let writes = Item290Writes(of: phone.store, in: try folder())
        defer { writes.finish() }
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: Item290Mark.countdown.rawValue)
        XCTAssertEqual(writes.stops.map(\.after), ["saved countdown"], "seen as it is saved - a control")
        defaults.set(true, forKey: Item290Mark.countdown.rawValue)
        XCTAssertEqual(writes.stops.count, 1, "saved again as it was: no change - a control")
        defaults.removeObject(forKey: Item290Mark.countdown.rawValue)
        XCTAssertEqual(writes.stops.map(\.after), ["saved countdown", "removed countdown"], "and as it goes - a control")
        phone.engine.logStateChange("pinChanged")
        XCTAssertEqual(writes.stops.last?.after, "wrote pinChanged", "a line of the journal - a control")
        XCTAssertEqual(writes.stops.last?.records.map(\.stateChange), ["pinChanged"], "on disk by then - a control")
    }

    // MARK: - An armed session, from the countdown to the disarm

    /// Each write, and what Malinois finds when it is opened again after it.
    private typealias Writes = [(after: String, says: String)]

    /// From the ARM tap to the "armed" entry. Not what one would wish, in 1.16 and not changed here: between the armed mark and
    /// that entry a stop is of no session, or of one that the log does not have.
    private static let theArm: Writes = [
        ("saved countdown", "arming did not complete"),
        ("saved armed", "a stop of no session (cause not known), re-arm owed"),
        ("saved startUp", "a stop of no session (cause not known), re-arm owed"),
        ("saved startUpRead", "a stop of no session (closed), re-arm owed"),
        ("removed countdown", "a stop of no session (closed), re-arm owed"),
        ("saved session", "a stop of a session not in the log (closed), re-arm owed"),
        ("wrote armed", "a stop of its session (closed), re-arm owed")
    ]

    /// Malinois leaves the screen and comes back. One more of today's gaps: a stop just after the departure's record is a second record.
    /// The departure's mark goes before "resumed" is written, so a stop just after either is recorded (full-190). Red: it went at the end
    /// of the return, and until then a stop was taken for the departure's.
    private static let theDeparture: Writes = [
        ("wrote a departure", "a stop of its session (closed), re-arm owed"),
        ("saved leftScreen", "no record, re-arm owed"),
        ("removed leftScreen", "a stop of its session (closed), re-arm owed"),
        ("wrote resumed", "a stop of its session (closed), re-arm owed")
    ]

    /// The five-minute check, then the disarm. The last gap: a stop just after "disarmed" is recorded beside it, and re-arms.
    private static let theCheckAndTheDisarm: Writes = [
        ("saved lastRan", "a stop of its session (closed), re-arm owed"),
        ("wrote disarmed", "a stop of its session (closed), re-arm owed"),
        ("removed armed", "no record"),
        ("removed session", "no record"),
        ("removed startUp", "no record"),
        ("removed startUpRead", "no record"),
        ("removed lastRan", "no record")
    ]

    /// An armed session that never leaves the screen: an arm, the five-minute check and the disarm, stopped after each write.
    /// "disarmed" is on disk before the armed mark goes: with neither, the log would have an armed session and no end of it.
    func testAStopAfterAnyWriteOfAnArmedSessionOnScreen() throws {
        let phone = Item290ArmedRig.phone()
        let writes = Item290Writes(of: phone.store, in: try folder())
        Item290ArmedRig.arm(phone)
        phone.engine.runArmedCheck()
        phone.engine.disarm()
        writes.finish()
        try check(writes, Self.theArm + Self.theCheckAndTheDisarm)
    }

    /// The same with a departure and its return in it, stopped after each write.
    func testAStopAfterAnyWriteOfAnArmedSession() throws {
        let phone = Item290ArmedRig.phone()
        let writes = Item290Writes(of: phone.store, in: try folder())
        Item290ArmedRig.arm(phone)
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        phone.engine.runArmedCheck()
        phone.engine.disarm()
        writes.finish()
        // Before Malinois is back and has said so, the departure's record stands for the stop: the log has no other end.
        try check(writes, Self.theArm + Self.theDeparture + Self.theCheckAndTheDisarm,
                  departureStandsAfter: ["saved leftScreen"])
    }

    /// A countdown that Malinois leaves and comes back to, then Cancel. It never re-arms by itself, and until the cancel's mark
    /// is gone the next start says that arming did not complete, beside the cancel's own entry.
    func testAStopAfterAnyWriteOfACancelledCountdown() throws {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 60 }
        let writes = Item290Writes(of: phone.store, in: try folder())
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "the countdown runs - a control")
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        phone.engine.cancelArming()
        writes.finish()
        try check(writes, [
            ("saved countdown", "arming did not complete"),
            ("wrote a departure", "arming did not complete"),
            ("saved leftScreen", "arming did not complete"),   // since 1.17: the departure says that Malinois waits, and this that it waits no more
            ("removed leftScreen", "arming did not complete"),
            ("wrote armingCancelled", "arming did not complete"),
            ("removed countdown", "no record")
        ])
    }

    /// The countdown over while Malinois is away, and the return that leaves the phone disarmed. Until its entry is there, the next start says that
    /// arming did not complete; after it, for one moment, both do, and never neither.
    func testAStopAfterAnyWriteOfAReturnThatStaysDisarmed() throws {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 1 }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        phone.engine.handleEnteredBackground()
        Item290ArmedRig.pump(until: { false }, timeout: 1.3)
        let writes = Item290Writes(of: phone.store, in: try folder())
        phone.engine.handleScenePhase(true)
        writes.finish()
        XCTAssertEqual(phone.engine.state, .disarmed, "it stays disarmed - a control")
        try check(writes, [
            ("removed leftScreen", "arming did not complete"),
            ("wrote stayedDisarmed", "arming did not complete"),
            ("removed countdown", "no record")
        ])
    }

    // MARK: - A launch, and the re-arm that follows it

    /// The launch after a stop while armed, then its automatic re-arm to the armed screen, stopped again after each write: the
    /// first stop's record is never lost, and until the phone is armed again a re-arm is always owed. From the launch's first
    /// write on the start-up time is gone, so a second stop there takes the cause with it: "closed" or "restarted" is not known.
    func testAStopAfterAnyWriteOfALaunchAndItsReArm() throws {
        let armed = try stopWhileArmed()
        let (phone, folder) = try Item290ArmedRig.launch(after: armed, unlocked: false, grace: 0)
        let writes = Item290Writes(of: phone.store, in: folder)
        phone.engine.handleScenePhase(true)   // on screen: the waiting launch does its part
        XCTAssertEqual(phone.engine.state, .disarmed, "the re-arm waits for Pro - a control")
        phone.entitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "re-armed - a control")
        writes.finish()
        phone.engine.disarm()
        try check(writes, [
            ("removed startUp", "a stop of its session (cause not known), re-arm owed"),
            ("removed startUpRead", "a stop of its session (cause not known), re-arm owed"),
            ("removed lastRan", "a stop of its session (cause not known), re-arm owed"),
            ("wrote a stop", "a stop of its session (cause not known), re-arm owed"),
            ("saved reArmOwed", "a stop of its session (cause not known), re-arm owed"),
            ("removed armed", "no record, re-arm owed"),
            ("removed session", "no record, re-arm owed"),
            ("saved lastReArm", "no record, re-arm owed"),
            ("saved reArming", "a stop of no session (cause not known), re-arm owed"),
            ("saved startUp", "a stop of no session (cause not known), re-arm owed"),
            ("saved startUpRead", "a stop of no session (closed), re-arm owed"),
            ("removed reArmOwed", "a stop of no session (closed), re-arm owed"),
            ("saved countdown", "a stop of no session (closed), re-arm owed"),
            ("saved armed", "a stop of no session (closed), re-arm owed"),
            ("saved startUpRead", "a stop of no session (closed), re-arm owed"),
            ("removed reArming", "a stop of no session (closed), re-arm owed"),
            ("removed countdown", "a stop of no session (closed), re-arm owed"),
            ("saved session", "a stop of a session not in the log (closed), re-arm owed"),
            ("wrote armed", "a stop of its session (closed), re-arm owed")
        ])
    }

    /// The iPhone locked while armed, which is a departure and has its record, then forced to restart; and the launch after that
    /// stopped again after each write. f17, a stated limit (the design's section 7), tested and not changed: stopped a second time
    /// in the launch's first three writes, the restart is told by nobody. The departure's record stands, and a re-arm is owed.
    /// Stopped after the departure's mark has gone, the stop has a record again, a second one once the first is written, which no
    /// longer knows the cause.
    func testASecondStopCanHideARestart() throws {
        let away = try stopWhileArmed(leavingTheScreen: true)
        let now = try XCTUnwrap(BootStamp.current(), "the start-up time - a control")
        var marks = away.marks   // armed before the iPhone's present start-up: that one was a day earlier
        marks[.startUp] = NSNumber(value: now.bootTime - 86_400)
        marks[.startUpRead] = NSNumber(value: now.bootTime - 3_600)
        XCTAssertNotNil(marks[.leftScreen], "the departure has its record - a control")
        let restarted = Item290Stop(after: "a restart off the screen", marks: marks, journal: away.journal, log: away.log)
        let (phone, folder) = try Item290ArmedRig.launch(after: restarted, unlocked: false)
        let writes = Item290Writes(of: phone.store, in: folder)
        phone.engine.handleScenePhase(true)
        writes.finish()
        let told = phone.store.events.filter { $0.interrupted == true && !Item290Found.isADeparture($0) }
        XCTAssertEqual(told.map(\.interruptionCause), [InterruptionCause.rebooted.rawValue], "left alone, the launch tells of the restart")
        try check(writes, [
            ("removed startUp", "no record, re-arm owed"),
            ("removed startUpRead", "no record, re-arm owed"),
            ("removed lastRan", "no record, re-arm owed"),
            ("removed leftScreen", "a stop of its session (cause not known), re-arm owed"),
            ("wrote a stop", "a stop of its session (cause not known), re-arm owed"),
            ("saved reArmOwed", "a stop of its session (cause not known), re-arm owed"),
            ("removed armed", "no record, re-arm owed"),
            ("removed session", "no record, re-arm owed")
        ], departureStandsAfter: ["removed startUp", "removed startUpRead", "removed lastRan"])
    }

    /// The right PIN on the re-arm's countdown. A stop just after its entry still re-arms, as in 1.16: the phone protects itself
    /// once more than asked, never once less.
    func testAStopAfterAnyWriteOfAReArmStoppedWithThePIN() throws {
        let owed = Item290Stop(after: "a launch that never came on screen", marks: [.reArmOwed: NSNumber(value: true)],
                               journal: nil, log: nil)
        let (phone, folder) = try Item290ArmedRig.launch(after: owed, entitlements: ProEntitlements(resolvedAs: .trial))
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .arming }, timeout: 3), "the re-arm's countdown - a control")
        XCTAssertTrue(phone.engine.armWasAutoRecovered, "begun by Malinois - a control")
        let writes = Item290Writes(of: phone.store, in: folder)
        phone.engine.disarm()
        writes.finish()
        try check(writes, [
            ("wrote armingCancelled", "a stop of no session (closed), re-arm owed"),
            ("removed reArming", "arming did not complete"),
            ("removed countdown", "no record"),
            ("removed startUp", "no record"),
            ("removed startUpRead", "no record"),
            ("removed lastReArm", "no record")
        ])
    }

    // MARK: - A forced restart before iOS has stored the marks

    /// The "armed" line is on the iPhone's storage as soon as it is written; the marks saved a moment before it may not be. A forced
    /// restart in that moment leaves an armed session without its end, no record of the stop, and no re-arm. Every mark of an armed
    /// session rests on the same saving (the design's Appendix K). A stop made by hand, since the Simulator has no such restart.
    func testARestartBeforeTheMarksAreStoredLosesTheStop() throws {
        let phone = Item290ArmedRig.phone()
        let writes = Item290Writes(of: phone.store, in: try folder())
        Item290ArmedRig.arm(phone)
        writes.finish()
        phone.engine.disarm()
        let armed = try XCTUnwrap(writes.stops.first { $0.after == "wrote armed" }, "the \"armed\" line - a control")
        let restarted = Item290Stop(after: "a restart just after it", marks: [:], journal: armed.journal, log: armed.log)
        let again = try Item290ArmedRig.openedAgain(after: restarted)
        XCTAssertEqual(again.says, "no record", "no stop and no re-arm: what such a restart costs")
        XCTAssertEqual(again.sessionsWithoutAnEnd.count, 1, "the armed session has no end in the log")
    }

    // MARK: - A full disk

    /// A disarm on a full disk. The right PIN never waits for storage, so the phone is disarmed and stays so; the entry is in
    /// memory alone, and Home says that new events aren't being saved. Closed before a save works, the log has an armed session
    /// with no end: what SECURITY.md says of a full disk.
    func testOnAFullDiskADisarmsRecordIsLostAndNothingReArms() throws {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches))
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        XCTAssertFalse(phone.store.persistDegraded || phone.store.journalDegraded, "the arm was saved - a control")
        try Item290ArmedRig.fillTheDisk(switches, in: try folder())
        phone.engine.disarm()
        XCTAssertEqual(phone.engine.state, .disarmed, "the right PIN waits for nothing")
        XCTAssertTrue(phone.store.events.contains { $0.stateChange == "disarmed" }, "in memory")
        phone.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.store.persistDegraded }, timeout: 3),
                      "Home says that new events aren't being saved")
        let again = try Item290ArmedRig.openedAgain(after: .now(after: "a disarm on a full disk", in: try folder()))
        XCTAssertEqual(again.says, "no record", "no false stop, and no re-arm of a phone its owner disarmed")
        XCTAssertEqual(again.sessionsWithoutAnEnd.count, 1, "what a full disk costs: the session's end")
    }

    /// A launch after a stop, on a full disk, then a second stop: the first one's record is lost, and the re-arm it owes is not.
    func testOnAFullDiskAStopsRecordIsLostAndItsReArmIsNot() throws {
        let armed = try stopWhileArmed()
        let switches = EventStore.SwitchesForTesting()
        let (phone, folder) = try Item290ArmedRig.launch(after: armed, switches: switches, unlocked: false)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(phone.store.events.contains { $0.interrupted == true }, "recorded, in memory - a control")
        phone.store.drainIOForTesting()
        let again = try Item290ArmedRig.openedAgain(after: .now(after: "a launch on a full disk", in: folder))
        XCTAssertEqual(again.says, "no record, re-arm owed", "the phone still protects itself again")
        XCTAssertEqual(again.sessionsWithoutAnEnd.count, 1, "what a full disk costs: the stop's record")
    }

    // MARK: - The log still locked

    /// Malinois comes on screen a moment before the log can be read, as just after a restart. The stop's record waits for the reading,
    /// and a second stop in that moment does not lose it: the next start writes it, once, with the first one's times; the re-arm stays owed
    /// (audit-19). Red: it was lost, and nothing in the log said that the armed session had ended.
    func testASecondStopWhileTheLogIsLockedKeepsTheFirstOnesRecord() throws {
        let armed = try stopWhileArmed()
        let (phone, folder, _) = try launchWithTheLogLocked(after: armed)
        XCTAssertFalse(phone.store.events.contains { $0.interrupted == true }, "the record waits for the reading - a control")
        phone.store.drainIOForTesting()
        let log = folder.appendingPathComponent(Item290Stop.logName)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)   // for the test to read it
        let second = Item290Stop.now(after: "a launch before the log could be read", in: folder)
        XCTAssertEqual(second.log, armed.log, "a log that could not be read is not written over")
        let foundAt = Date()
        Item290ArmedRig.pump(until: { false }, timeout: 1.2)
        let (next, folder2) = try Item290ArmedRig.launch(after: second)
        let again = Item290Found(before: second.records, events: next.store.events, marks: Item290Mark.saved(),
                                 homeSaysInterrupted: next.engine.recoveredInterruptedSession)
        XCTAssertEqual(again.says, "a stop of its session (closed), re-arm owed")
        XCTAssertEqual(again.sessionsWithoutAnEnd, [])
        let record = try XCTUnwrap(again.written.first, "its record - a control")
        XCTAssertLessThanOrEqual(record.endDate, foundAt, "recorded as found by the start before this one")
        next.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.stopsToRecord] == nil }, timeout: 3), "it waits no more, once it is on disk")
        let third = try Item290ArmedRig.openedAgain(after: .now(after: "the record on disk", in: folder2))
        XCTAssertEqual(third.says, "no record, re-arm owed", "once")
    }

    /// Stopped again just after that start had written it, before the log was saved: the start after writes no second one.
    func testARecordThatWaitedIsWrittenOnceWhateverComesNext() throws {
        let (phone, folder, _) = try launchWithTheLogLocked(after: try stopWhileArmed())
        phone.store.drainIOForTesting()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: folder.appendingPathComponent(Item290Stop.logName).path)
        let waiting = try XCTUnwrap(Item290Mark.saved()[.stopsToRecord], "it waits - a control")
        let (next, nextFolder) = try Item290ArmedRig.launch(after: .now(after: "a launch before the log could be read", in: folder))
        XCTAssertEqual(next.store.events.filter { $0.interrupted == true }.count, 1, "written by the next start - a control")
        next.store.drainIOForTesting()
        let written = Item290Stop.now(after: "its record written", in: nextFolder)
        var marks = written.marks
        marks[.stopsToRecord] = waiting   // as a stop before the mark had gone leaves it
        let third = Item290Stop(after: "and the mark still there", marks: marks, journal: written.journal, log: written.log)
        let again = try Item290ArmedRig.openedAgain(after: third)
        XCTAssertEqual(again.says, "no record, re-arm owed")
        XCTAssertEqual(again.events.filter { $0.interrupted == true }.count, 1, "one stop, one record")

        // On Pro each record is an alert on the owner's other devices: this one was sent as it was written.
        let sent = Sent()
        for (stop, count) in [(Item290Stop(after: "not yet written", marks: marks, journal: nil, log: nil), 1), (third, 0)] {
            sent.stops = 0
            let (listening, _) = try Item290ArmedRig.launch(after: stop, entitlements: ProEntitlements(resolvedAs: .trial), unlocked: false)
            listening.engine.cloudCoordinator.factPushedForTesting = { if $0.interrupted == true { sent.stops += 1 } }
            listening.engine.handleScenePhase(true)
            XCTAssertEqual(sent.stops, count, "sent, \(stop.after)")
            listening.engine.disarm()
        }
    }

    @MainActor private final class Sent { var stops = 0 }

    /// And with no second stop, the record is written once the log can be read, and names its session.
    func testTheRecordThatWaitedForTheLogNamesItsSession() throws {
        let armed = try stopWhileArmed()
        let (phone, folder, lock) = try launchWithTheLogLocked(after: armed)
        let log = folder.appendingPathComponent(Item290Stop.logName)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        lock.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.store.events.contains { $0.interrupted == true } }, timeout: 3),
                      "written once the log is read")
        let found = Item290Found(before: armed.records, events: phone.store.events, marks: Item290Mark.saved(),
                                 homeSaysInterrupted: phone.engine.recoveredInterruptedSession)
        XCTAssertEqual(found.says, "a stop of its session (closed), re-arm owed")
        XCTAssertEqual(found.sessionsWithoutAnEnd, [])
    }

    // MARK: - When monitoring last ran, after a departure

    /// One entry of the log that a restart finds, its times in seconds from the departure.
    private enum Entry {
        case trip(from: TimeInterval, to: TimeInterval), departure(TimeInterval), quiet(TimeInterval, String)
    }

    /// What a restart of the iPhone leaves of an armed session that Malinois had left the screen in, a minute before the iPhone started up again: the "armed" entry
    /// of ten minutes before that, and `entries`, in the order in which they came. `isAway`: the departure goes on, so its mark is there. The five-minute check had
    /// run three minutes before it.
    private func restart(after entries: [Entry], isAway: Bool) throws -> (stop: Item290Stop, departure: Date) {
        let startUp = try XCTUnwrap(BootStamp.current(), "the start-up time - a control")
        let departure = Date(timeIntervalSince1970: (startUp.bootTime - 60).rounded()), session = UUID()
        func event(_ from: TimeInterval, _ to: TimeInterval, id: UUID = UUID(), sensors: [SensorType] = [], departure isADeparture: Bool = false,
                   kind: String? = nil) -> Event {
            var event = Event(id: id, startDate: departure.addingTimeInterval(from), endDate: departure.addingTimeInterval(to), triggeredSensors: sensors,
                              interrupted: isADeparture ? true : nil, interruptionCause: isADeparture ? InterruptionCause.backgrounded.rawValue : nil, stateChange: kind)
            event.armedSession = session.uuidString
            return event
        }
        let log = [event(-600, -600, id: session, kind: "armed")] + entries.map { entry in
            switch entry {
            case .trip(let from, let to): event(from, to, sensors: [.touch])
            case .departure(let at): event(at, at, departure: true)
            case .quiet(let at, let kind): event(at, at, kind: kind)
            }
        }
        var marks: [Item290Mark: NSObject] = [
            .armed: NSNumber(value: 0.5), .session: session.uuidString as NSString, .startUp: NSNumber(value: startUp.bootTime - 86_400),
            .startUpRead: NSNumber(value: startUp.bootTime - 3_600), .lastRan: NSNumber(value: departure.timeIntervalSince1970 - 180),
        ]
        if isAway { marks[.leftScreen] = NSNumber(value: true) }
        return (Item290Stop(after: "a restart", marks: marks, journal: nil, log: try JSONEncoder().encode(Array(log.reversed()))), departure)
    }

    /// How long after the departure the stop's record begins, as the start after `stop` writes it.
    private func beginning(after stop: Item290Stop, _ departure: Date) throws -> TimeInterval {
        let found = try Item290ArmedRig.openedAgain(after: stop)
        XCTAssertEqual(found.says, "a stop of its session (restarted), re-arm owed", "a control")
        return try XCTUnwrap(found.written.first { $0.interrupted == true }, "the stop's record - a control").startDate.timeIntervalSince(departure)
    }

    /// Monitoring ended as Malinois left the screen. What is written after that, while iOS still lets Malinois run or wakes it, does not say that it went on: a
    /// photo that is saved a few seconds later, the network's loss, a new output. After a restart the record of the stop begins at the departure, the last one of
    /// several. Red: at the latest of those times.
    func testAStopAfterARecordedDepartureBeginsWithIt() throws {
        let cases: [(String, [Entry])] = [
            ("a photo that was being taken", [.trip(from: -2, to: 6), .departure(0)]),
            ("the network's loss", [.departure(0), .quiet(30, Event.networkLostKind)]),
            ("a new output", [.departure(0), .quiet(3, Event.outputConnectedKind(name: "AirPods"))]),
            ("the second departure", [.departure(-500), .quiet(-400, Event.resumedKind(seconds: 100)), .trip(from: -2, to: 6), .departure(0)]),
        ]
        for (what, entries) in cases {
            let (stop, departure) = try restart(after: entries, isAway: true)
            XCTAssertEqual(try beginning(after: stop, departure), 0, accuracy: 0.01, what)
        }
    }

    /// Back on the screen it monitors again, and what comes then counts, a photo's end too. So does what is there where no departure has a record: past the fifth of
    /// an armed session, and where the log no longer has it. The stop then begins as before, with the newest of the session (a guard, but for the last: the mark
    /// alone names no time).
    func testWithoutADepartureThatGoesOnTheNewestRecordCounts() throws {
        let cases: [(String, [Entry], isAway: Bool, TimeInterval)] = [
            ("a trip after the return", [.departure(0), .quiet(20, Event.resumedKind(seconds: 20)), .trip(from: 40, to: 45)], false, 45),
            ("a departure past the fifth", [.quiet(0, Event.lapsesCappedKind), .trip(from: -2, to: 6)], false, 6),
            ("a departure's record that is gone", [.trip(from: -2, to: 6)], true, 6),
        ]
        for (what, entries, isAway, expected) in cases {
            let (stop, departure) = try restart(after: entries, isAway: isAway)
            XCTAssertEqual(try beginning(after: stop, departure), expected, accuracy: 0.01, what)
        }
    }

    /// The log can't be read yet at the first start after the restart, and that one is stopped too: the next still knows that Malinois had left the screen. Red: it
    /// begins at the photo's end.
    func testAStopThatWaitedForTheLogBeginsWithTheDepartureToo() throws {
        let (stop, departure) = try restart(after: [.trip(from: -2, to: 6), .departure(0)], isAway: true)
        let (phone, folder, _) = try launchWithTheLogLocked(after: stop)
        phone.store.drainIOForTesting()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: folder.appendingPathComponent(Item290Stop.logName).path)
        XCTAssertNotNil(Item290Mark.saved()[.stopsToRecord], "it waits - a control")
        XCTAssertEqual(try beginning(after: .now(after: "a start before the log could be read", in: folder), departure), 0, accuracy: 0.01)
    }

    /// An armed session's first five departures each have a record and its mark; the sixth and the seventh have neither. After a restart during the sixth the stop does not
    /// begin with the fifth's record, which was over (a guard).
    func testADepartureWithoutARecordLeavesNoMark() throws {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        var sixth: Item290Stop?
        for number in 1...7 {
            phone.engine.handleEnteredBackground()
            XCTAssertEqual(Item290Mark.saved()[.leftScreen] != nil, number <= 5, "departure \(number)")
            Item290ArmedRig.pump(until: { false }, timeout: 0.05)
            if number == 6 {
                phone.store.drainIOForTesting()
                sixth = .now(after: "the sixth departure", in: try folder())
            }
            phone.engine.handleScenePhase(true)
            XCTAssertNil(Item290Mark.saved()[.leftScreen], "back from \(number)")
        }
        phone.engine.disarm()
        let left = try XCTUnwrap(sixth, "a control"), startUp = try XCTUnwrap(BootStamp.current(), "the start-up time - a control")
        let fifth = try XCTUnwrap(left.records.filter { $0.interrupted == true }.map(\.startDate).max(), "the fifth's record - a control")
        XCTAssertEqual(left.records.filter { $0.interrupted == true }.count, 5, "a control")
        var marks = left.marks   // the iPhone started up again since
        marks[.startUp] = NSNumber(value: startUp.bootTime - 86_400)
        marks[.startUpRead] = NSNumber(value: startUp.bootTime - 3_600)
        let found = try Item290ArmedRig.openedAgain(after: Item290Stop(after: left.after, marks: marks, journal: left.journal, log: left.log))
        XCTAssertEqual(found.says, "a stop of its session (restarted), re-arm owed", "a control")
        let stop = try XCTUnwrap(found.written.first { $0.interrupted == true }, "its record - a control")
        XCTAssertGreaterThan(stop.startDate, fifth, "not with the fifth departure")
    }

    // MARK: - Helpers

    /// The test's own store's folder.
    private func folder() throws -> URL { try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder") }

    /// The writes were these, in this order; opened again after each, Malinois finds what stands beside it; and the promise holds
    /// after each, whatever their order: every armed session in the log has its end there, but for the writes named in
    /// `departureStandsAfter`, where today a departure's record stands for it; and every stop that names a session has it.
    private func check(_ writes: Item290Writes, _ expected: Writes, departureStandsAfter: Set<String> = [],
                       file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(writes.stops.map(\.after), expected.map { $0.after }, "the writes, in their order", file: file, line: line)
        var found: [String] = []
        for stop in writes.stops {
            let again = try Item290ArmedRig.openedAgain(after: stop)
            found.append(stop.after + ": " + again.says)
            XCTAssertEqual(again.sessionsWithoutAnEnd.count, departureStandsAfter.contains(stop.after) ? 1 : 0,
                           "an armed session without its end, stopped after: \(stop.after)", file: file, line: line)
            XCTAssertEqual(again.sessionsNothingIsSaidOf, [], "an armed session with neither end nor departure, stopped after: \(stop.after)",
                           file: file, line: line)
            // Between its ID's save and its "armed" entry a session has a name that no entry has yet.
            XCTAssertEqual(again.stopsWithoutASession.count, stop.after == "saved session" ? 1 : 0,
                           "a stop without its session, stopped after: \(stop.after)", file: file, line: line)
        }
        XCTAssertEqual(found, expected.map { $0.after + ": " + $0.says }, "opened again after each write", file: file, line: line)
    }

    /// A phone stopped while armed, after its five-minute check: on screen, or off it, the departure recorded.
    private func stopWhileArmed(leavingTheScreen: Bool = false) throws -> Item290Stop {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        phone.engine.runArmedCheck()
        if leavingTheScreen { phone.engine.handleEnteredBackground() }
        phone.store.drainIOForTesting()
        let stop = Item290Stop.now(after: leavingTheScreen ? "a departure" : "the five-minute check", in: try folder())
        XCTAssertNotNil(stop.marks[.armed], "armed - a control")
        XCTAssertNotNil(stop.log, "the log is on disk - a control")
        phone.engine.disarm()   // this one ends here: only what it left on disk goes on
        return stop
    }

    /// Malinois on screen while the log is still locked: the launch has done its part, but for the record.
    private func launchWithTheLogLocked(after stop: Item290Stop) throws
        -> (phone: Item290ArmedPhone, folder: URL, lock: LockState) {
        let lock = LockState()
        let (phone, folder) = try Item290ArmedRig.launch(after: stop, unlocked: false, logSealed: lock)
        XCTAssertTrue(phone.store.isWaitingForUnlock, "the log's reading waits - a control")
        phone.engine.handleScenePhase(true)
        XCTAssertNil(Item290Mark.saved()[.armed], "the launch did its part - a control")
        return (phone, folder, lock)
    }
}
