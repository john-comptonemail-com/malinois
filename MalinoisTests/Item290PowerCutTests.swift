//
//  Item290PowerCutTests.swift
//  MalinoisTests
//
//  A power cut just after arming or just after a disarm (ADR 0139). iOS puts a saved setting on the storage some time after it was set, so the cut can
//  take the last ones back, while the event log's line and the armed session's file are there. A stop is made by hand here: what is on disk just
//  after a write, with the settings as iOS may still have them. Then Malinois is opened again on it. A stop after each write by a close alone is in
//  Item290ArmedStopsTests.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290PowerCutTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Power")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private struct Refused: Error {}
    private typealias Marks = [Item290Mark: NSObject]
    private let ofItsSession = "a stop of its session (closed), re-arm owed"

    // MARK: - Just after arming, and just after a disarm

    /// The "armed" line is on the storage and none of the settings is: the file tells of the session, and of the iPhone's restart where there was one, as after a
    /// real power cut. Red: no stop, no alert and no re-arm.
    func testAPowerCutJustAfterArmingIsTold() throws {
        let stop = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        for (left, says) in [(stop.afterAPowerCut(), ofItsSession),
                             (try stop.afterAPowerCut().withARestartSince(), "a stop of its session (restarted), re-arm owed")] {
            let found = try Item290ArmedRig.openedAgain(after: left)
            XCTAssertEqual(found.says, says)
            XCTAssertEqual(found.sessionsWithoutAnEnd, [], says)
            XCTAssertTrue(found.homeSaysInterrupted, says)
            XCTAssertEqual(found.marks.keys.sorted { $0.rawValue < $1.rawValue }, [.reArmOwed], "nothing else is left, \(says)")
        }
    }

    /// The file is on the storage, its content and its place in the folder, before the "armed" line is written. Red: there is none.
    func testTheFileIsOnTheStorageBeforeTheArmedEntry() throws {
        let phone = Item290ArmedRig.phone()
        var steps: [WholeFile.Step] = [], atTheEntry: [WholeFile.Step]?
        phone.engine.saved.file.stepsForTesting = { _, step in steps.append(step) }
        let folder = try folder()
        phone.store.journalSyncObserverForTesting = {
            guard atTheEntry == nil, Item290Stop.now(after: "", in: folder).records.contains(where: { $0.stateChange == "armed" }) else { return }
            atTheEntry = steps
        }
        Item290ArmedRig.arm(phone)
        phone.store.journalSyncObserverForTesting = nil
        XCTAssertEqual(atTheEntry, [.create, .write, .flush, .move, .flushTheFolder, .flushAgain])
        let file = phone.engine.saved.file.read(.live, protectedDataAvailable: { true })
        XCTAssertEqual(file.session?.id, phone.engine.armedSession.watch?.id)
        XCTAssertEqual(file.session?.brightness, 0.8, "the owner's level, not the dark screen's")
        phone.engine.disarm()
        XCTAssertEqual(phone.engine.saved.file.read(.live, protectedDataAvailable: { true }), .nothing, "gone with the disarm")
    }

    /// Stopped just after "disarmed", or after any later write of the disarm, by a close, or by a power cut that brings the settings back as they were: the
    /// PIN was right, and it is over. No stop, no re-arm, the brightness back, and nothing left of it. Red: a stop and a re-arm.
    func testAStopJustAfterADisarmIsNoStop() throws {
        var before: Marks = [:]
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        before = Item290Mark.saved()
        let writes = Item290Writes(of: phone.store, in: try folder(), file: phone.engine.saved.file)
        phone.engine.disarm()
        writes.finish()
        XCTAssertEqual(writes.stops.first?.after, "wrote disarmed", "a control")
        XCTAssertEqual(writes.stops.last?.after, "removed the file", "the file goes last")
        for stop in writes.stops {
            for left in [stop, stop.afterAPowerCut(marks: before)] {
                let (again, folder) = try Item290ArmedRig.launch(after: left)
                let found = Item290Found(before: left.records, events: again.store.events, marks: Item290Mark.saved(),
                                         homeSaysInterrupted: again.engine.recoveredInterruptedSession)
                XCTAssertEqual(found.says, "no record", left.after)
                XCTAssertFalse(found.homeSaysInterrupted, left.after)
                XCTAssertEqual(found.marks, [:], "no mark left, \(left.after)")
                XCTAssertEqual(Item290Stop.files(in: folder), [:], "no file left, \(left.after)")
                again.store.drainIOForTesting()
            }
        }
    }

    /// Armed and disarmed again within seconds, and the power gone before iOS has stored anything of it: the settings are back as of any moment before "armed". No stop,
    /// no re-arm. Those of the countdown alone leave the quiet entry on an arm that did not complete, since a countdown can have begun after the disarm.
    func testASessionOfSecondsLeavesNoStop() throws {
        let phone = Item290ArmedRig.phone()
        let writes = Item290Writes(of: phone.store, in: try folder(), file: phone.engine.saved.file)
        Item290ArmedRig.arm(phone)
        writes.finish()
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let disarmed = Item290Stop.now(after: "the PIN", in: try folder())
        let before = [[:]] + writes.stops.map(\.marks).filter { $0[.armed] == nil || $0[.session] != nil }   // but for the moment with no name yet
        XCTAssertTrue(before.contains { $0[.countdown] != nil } && before.contains { $0[.session] != nil }, "a control")
        for marks in before {
            let found = try Item290ArmedRig.openedAgain(after: disarmed.afterAPowerCut(marks: marks)), what = "\(marks.keys.map { "\($0)" }.sorted())"
            XCTAssertEqual(found.says, marks[.armed] == nil && marks[.countdown] != nil ? "arming did not complete" : "no record", what)
            XCTAssertEqual(found.marks, [:], what)
        }
    }

    /// iOS keeps the file out of backups by request alone. Come along to another iPhone all the same, it tells a stop, as the settings do there, and claims no cause: the
    /// start-up time in it is of the iPhone that wrote it.
    func testAFileFromAnotherIPhoneClaimsNoCause() throws {
        let now = try XCTUnwrap(BootStamp.current(), "the start-up time - a control")
        let there = BootStamp(bootTime: now.bootTime - 86_400, takenAt: now.bootTime - 3_600)   // here it would say "restarted"
        let file = try JSONEncoder().encode(LiveSessionFile.Session(id: UUID(), brightness: 0.8, startUp: there, device: UUID()))
        let stop = Item290Stop(after: "another iPhone's", marks: [:], journal: nil, log: Data("[]".utf8), files: ["live-session.json": file])
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).says, "a stop of a session not in the log (cause not known), re-arm owed")
    }

    /// The display is dark in an armed session, and a disarm that was cut off may not have given its level back.
    func testTheBrightnessOfADisarmedSessionIsGivenBack() throws {
        let disarmed = try stops("wrote disarmed") {
            Item290ArmedRig.arm($0)
            $0.engine.disarm()
        }
        for left in [disarmed, disarmed.afterAPowerCut()] {   // from the settings; from the file alone
            let (phone, _) = try Item290ArmedRig.launch(after: left, unlocked: false)
            phone.display.brightness = 0
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(phone.display.brightness, 0.8, accuracy: 0.001, left.after)
        }
    }

    // MARK: - Two places that contradict each other

    /// Disarmed, armed again, and the power gone at once: the settings still name the first session, which is over by the log, and the file the second, which was
    /// never disarmed. The log is asked of each by itself. The second one's stop is told, with its own start-up time.
    func testAnOlderDisarmedSessionInTheSettingsHidesNoNewerOne() throws {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        var older = Item290Mark.saved()
        older[.startUp] = NSNumber(value: try XCTUnwrap(older[.startUp] as? NSNumber).doubleValue - 86_400)   // whose times would say "restarted"
        older[.leftScreen] = NSNumber(value: true)   // and that a departure's record stands for its stop
        phone.engine.disarm()
        let second = try stops("wrote armed", of: phone) { Item290ArmedRig.arm($0) }
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: second.afterAPowerCut(marks: older)).says, ofItsSession)
    }

    /// The same with an older session whose stop was told: the power went just after an automatic re-arm had gone live. The file comes first.
    func testAnOlderSessionThatWasToldHidesNoNewerOne() throws {
        let first = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let (phone, folder) = try Item290ArmedRig.launch(after: first, grace: 0)
        let writes = Item290Writes(of: phone.store, in: folder)
        phone.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "re-armed - a control")
        writes.finish()
        phone.engine.disarm()
        let second = try XCTUnwrap(writes.stops.last { $0.after == "wrote armed" }, "a control")
        XCTAssertEqual(second.records.filter { $0.interrupted == true }.count, 1, "the first one's stop - a control")
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: second.afterAPowerCut(marks: first.marks)).says, ofItsSession)
    }

    /// "Disarmed" of another session, or in another device's copy, ends nothing.
    func testOnlyItsOwnDisarmEndsASession() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let session = try XCTUnwrap(armed.records.first { $0.stateChange == "armed" }?.id.uuidString)
        func disarmed(_ name: String, from device: String? = nil) -> Event {
            var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced, stateChange: "disarmed")
            event.armedSession = name
            event.sourceDevice = device
            return event
        }
        for (what, entry) in [("another session's", disarmed(UUID().uuidString)), ("another device's", disarmed(session, from: "iPad"))] {
            let log = try JSONEncoder().encode([entry] + armed.records)
            for marks in [armed.marks, [:]] {
                let stop = Item290Stop(after: what, marks: marks, journal: nil, log: log, files: armed.files)
                XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).says, ofItsSession, what)
            }
        }
    }

    /// A disarm that was cut off between its settings, by a close, and the next arm just before its own name was saved. The mark has no name then, and the old
    /// one, which the log calls disarmed, doesn't stand in its place.
    func testAnOldNameIsGoneBeforeTheNextSessionIsLive() throws {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        let name = try XCTUnwrap(Item290Mark.saved()[.session])
        phone.engine.disarm()
        UserDefaults.standard.set(name, forKey: Item290Mark.session.rawValue)   // as that disarm left it
        let live = try stops("saved armed", of: phone) { Item290ArmedRig.arm($0) }
        XCTAssertNil(live.marks[.session])
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: live).says, "a stop of no session (cause not known), re-arm owed")
    }

    /// The log can't answer, damaged and set aside: the file and the settings decide, and the stop is told.
    func testADamagedLogEndsNoSession() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        for marks in [armed.marks, [:]] {
            let stop = Item290Stop(after: "a damaged log", marks: marks, journal: nil, log: Data("[{".utf8), files: armed.files)
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).says, "a stop of a session not in the log (closed), re-arm owed")
        }
    }

    /// The same where the log's other entries can be read: a start puts them back before it asks. With "disarmed" among them the session is over, as by a log that is
    /// whole. Where "disarmed" itself is the damaged one nobody can know it, and the stop is told. Red: every entry was out of the log, and a stop told both times.
    func testADamagedLogStillAnswersWithWhatCanBeRead() throws {
        let id = UUID(), at = Date(timeIntervalSinceNow: -600)
        let log = [entry("disarmed", of: id, at: at + 120), Event(startDate: at + 60, endDate: at + 61, triggeredSensors: [.motion]), entry("armed", of: id, id: id, at: at)]
        for (damaged, says) in [(1, "no record"), (0, "a stop of its session (cause not known), re-arm owed")] {
            let marks: Marks = [.armed: NSNumber(value: 0.8), .session: id.uuidString as NSString]
            let stop = Item290Stop(after: "a damaged log", marks: marks, journal: nil, log: try Item290Damage.log(log, at: [damaged]))
            let (phone, _) = try Item290ArmedRig.launch(after: stop)
            let found = Item290Found(before: log, events: phone.store.events, marks: Item290Mark.saved(), homeSaysInterrupted: phone.engine.recoveredInterruptedSession)
            XCTAssertEqual(found.says, says)
            phone.store.drainIOForTesting()
        }
    }

    // MARK: - Settings of before the disarm

    /// A stop, the re-arm that follows it, the right PIN, and the power gone. What is on disk then, and the settings as they were at any moment from the first arm to
    /// the re-arm's countdown.
    private func aReArmEndedWithThePIN() throws -> (disarmed: Item290Stop, older: [Marks]) {
        let first = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let (phone, folder) = try Item290ArmedRig.launch(after: first, unlocked: false, grace: 0)
        let writes = Item290Writes(of: phone.store, in: folder, file: phone.engine.saved.file)
        phone.engine.handleScenePhase(true)
        phone.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "re-armed - a control")
        writes.finish()
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        // Without the moment between going live and the session's name, a few milliseconds: the same settings are left by a session that was stopped just there,
        // and that one is told (`testWhatBeganAfterTheDisarmIsStillTold`).
        return (.now(after: "the PIN", in: folder), [first.marks] + writes.stops.map(\.marks).filter { $0[.armed] == nil || $0[.session] != nil })
    }

    /// Those that name a session owe nothing: it was disarmed, or its stop is in the log and a session that began after it was disarmed. Red, before ADR 0139: a stop
    /// and a re-arm.
    func testSettingsOfBeforeTheDisarmOweNothing() throws {
        let (disarmed, older) = try aReArmEndedWithThePIN()
        var named = older.filter { $0[.armed] != nil }
        XCTAssertGreaterThanOrEqual(Set(named.compactMap { $0[.session] }).count, 2, "of the first session and of its re-arm's - a control")
        var gone = try XCTUnwrap(named.first)
        gone[.leftScreen] = NSNumber(value: true)   // a departure's too
        named.append(gone)
        for (number, marks) in named.enumerated() {
            let found = try Item290ArmedRig.openedAgain(after: disarmed.afterAPowerCut(marks: marks))
            let what = "settings no. \(number): \(marks.keys.map { "\($0)" }.sorted())"
            XCTAssertEqual(found.says, "no record", what)
            XCTAssertFalse(found.homeSaysInterrupted, what)
            XCTAssertEqual(found.marks, [:], what)
        }
    }

    /// Those with a re-arm that is owed or under way name no session, so nobody can say what it belongs to. It stays owed: the phone counts down once more, and never
    /// once less. Red: a "disarmed" above ended it, one that was written late too.
    func testAReArmInSettingsOfBeforeTheDisarmComesOnceMore() throws {
        let (disarmed, older) = try aReArmEndedWithThePIN()
        var nameless = older.filter { $0[.armed] == nil && ($0[.reArming] != nil || $0[.reArmOwed] != nil) }
        XCTAssertTrue(nameless.contains { $0[.reArming] != nil } && nameless.contains { $0[.reArming] == nil }, "the countdown, and owed - a control")
        nameless.append([.reArming: NSNumber(value: true), .countdown: NSNumber(value: true), .leftScreen: NSNumber(value: true)])   // a departure's too
        for (number, marks) in nameless.enumerated() {
            let found = try Item290ArmedRig.openedAgain(after: disarmed.afterAPowerCut(marks: marks))
            let what = "settings no. \(number): \(marks.keys.map { "\($0)" }.sorted())"
            XCTAssertEqual(found.written.map(\.armedSession), marks[.reArming] == nil || marks[.leftScreen] != nil ? [] : [Event.noArmedSession], what)
            XCTAssertNotNil(found.marks[.reArmOwed], what)
        }
    }

    /// Where "disarmed" itself could not be saved, the renamed file says it, of the session that began after the one in the settings.
    func testTheRenamedFileOfALaterSessionOwesNothingEither() throws {
        let first = UUID(), second = UUID(), at = Date(timeIntervalSinceNow: -600)
        let file = try JSONEncoder().encode(LiveSessionFile.Session(id: second, brightness: 0.8, startUp: nil, device: nil))
        for (name, isOwed) in [(second, false), (UUID(), true)] {
            let log = [entry("armed", of: name, id: name, at: at + 180), aStop(of: first, at: at + 120), entry("armed", of: first, id: first, at: at)]
            let stop = Item290Stop(after: "a renamed file", marks: [.armed: NSNumber(value: 0.8), .session: first.uuidString as NSString], journal: nil,
                                   log: try JSONEncoder().encode(log), files: ["entries-missing.json": file])
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).says, "eventsNotSaved" + (isOwed ? ", re-arm owed" : ""), "\(isOwed)")
        }
    }

    /// Settings that name an earlier session, whose stop or departure is in the log. It is over once a session that began after it was disarmed. "After" is read from
    /// the later one's "armed": above the earlier one's last entry, and dated neither before that nor before its "armed". On a full iPhone lines are written late, so
    /// they can stand above what came after them, and the clock can have been set back: then the stop is told, or a re-arm is owed. Red: the newest "disarmed" ended
    /// it, whosever it was.
    func testASessionIsOverOnceALaterOneWasDisarmed() throws {
        let first = UUID(), second = UUID(), start = Date(timeIntervalSinceNow: -7_200)
        func at(_ minute: Double) -> Date { start + minute * 60 }
        let armed = entry("armed", of: first, id: first, at: at(1)), stop = aStop(of: first, at: at(3)), left = aStop(of: first, .locked, at: at(3))
        func next(_ minute: Double) -> Event { entry("armed", of: second, id: second, at: at(minute)) }
        func ended(_ minute: Double) -> Event { entry("disarmed", of: second, at: at(minute)) }
        let back = entry(Event.resumedKind(seconds: 60), of: first, at: at(4))
        let told = "a stop of an earlier session (cause not known), re-arm owed", owed = "no record, re-arm owed"
        let cases: [(String, [Event], String)] = [
            ("its stop, and the next one disarmed", [ended(5), next(4), stop, armed], "no record"),
            ("its departure, and the next one disarmed", [ended(5), next(4), left, armed], "no record"),
            ("no word of its end", [ended(5), next(4), armed], told),
            ("the next one not disarmed", [next(4), stop, armed], owed),
            ("the next one's \"armed\" is missing", [ended(5), stop, armed], owed),
            ("its own \"armed\" is missing", [ended(5), next(4), stop], owed),
            ("the next one dated before it", [ended(5), next(2), stop, armed], owed),
            ("an earlier one's \"disarmed\" written late, the clock set back since, and it had come back", [back, ended(90), left, armed, next(80)],
             "a stop of its session (cause not known), re-arm owed"),
            ("that one's \"armed\" late as well", [back, ended(90), next(80), left, armed], told),
            ("both late, and then its departure", [left, ended(90), next(80), armed], told),
            ("one late before its departure and one after", [ended(90), left, next(80), armed], told),
        ]
        for (what, log, says) in cases {
            let marks: Marks = [.armed: NSNumber(value: 0.8), .session: first.uuidString as NSString]
            let left = Item290Stop(after: what, marks: marks, journal: nil, log: try JSONEncoder().encode(log))
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: left).says, says, what)
        }
    }

    /// An iPhone too full to keep its settings or to write the file: the settings still name the first session, and two have been armed since. The second was
    /// disarmed. The third was armed by hand, and the iPhone restarts. The newest of them answers, so a stop is told, if under the first one's name, or the re-arm
    /// is owed. Red: the second one's "disarmed" ended the first, and nothing was said of the third.
    func testTheNewestOfTheLaterSessionsAnswersForAnEarlierOne() throws {
        let first = UUID(), second = UUID(), third = UUID(), at = Date(timeIntervalSinceNow: -600)
        let since = [entry("armed", of: third, id: third, at: at + 300), entry("disarmed", of: second, at: at + 240), entry("armed", of: second, id: second, at: at + 180)]
        let armed = entry("armed", of: first, id: first, at: at), stop = aStop(of: first, at: at + 120), left = aStop(of: first, .locked, at: at + 120)
        let ended = entry("disarmed", of: third, at: at + 360)
        let renamed = try JSONEncoder().encode(LiveSessionFile.Session(id: third, brightness: 0.8, startUp: nil, device: nil))
        let cases: [(String, [Event], [String: Data], String)] = [
            ("the first one's departure", since + [left, armed], [:], "a stop of an earlier session (cause not known), re-arm owed"),
            ("its stop", since + [stop, armed], [:], "no record, re-arm owed"),
            ("the third disarmed too", [ended] + since + [left, armed], [:], "no record"),
            ("the renamed file says so", since + [left, armed], ["entries-missing.json": renamed], "eventsNotSaved"),
        ]
        for (what, log, files, says) in cases {
            let marks: Marks = [.armed: NSNumber(value: 0.8), .session: first.uuidString as NSString]
            let found = Item290Stop(after: what, marks: marks, journal: nil, log: try JSONEncoder().encode(log), files: files)
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: found).says, says, what)
        }
    }

    /// A departure with the session's return above it is no end of it: Malinois was back, and a stop since is told. A stop's own entry is one all the same. First with
    /// the later session's file saying that it was disarmed. Then with the clock set back between the two, and the first one's "armed" line written only after the
    /// second one's return: the first one's "disarmed", which is older than all of the second, ends nothing. Red: any departure was an end, and the stop had not a word.
    func testADepartureWithAReturnAboveItIsNoEnd() throws {
        let first = UUID(), second = UUID(), start = Date(timeIntervalSinceNow: -7_200)
        func at(_ minute: Double) -> Date { start + minute * 60 }
        func left(_ session: UUID, _ minute: Double) -> Event { aStop(of: session, .locked, at: at(minute)) }
        func back(_ session: UUID, _ minute: Double) -> Event { entry(Event.resumedKind(seconds: 60), of: session, at: at(minute)) }
        func armed(_ session: UUID, _ minute: Double) -> Event { entry("armed", of: session, id: session, at: at(minute)) }
        func file(_ session: UUID) throws -> Data { try JSONEncoder().encode(LiveSessionFile.Session(id: session, brightness: 0.8, startUp: nil, device: nil)) }
        func marks(_ session: UUID) -> Marks { [.armed: NSNumber(value: 0.8), .session: session.uuidString as NSString] }
        let told = "a stop of an earlier session (cause not known), re-arm owed"
        let cases: [(String, [Event], String)] = [
            ("it came back", [armed(second, 9), back(first, 4), left(first, 3), armed(first, 1)], "eventsNotSaved and " + told),
            ("it never came back", [armed(second, 9), left(first, 3), armed(first, 1)], "eventsNotSaved"),
            ("it left once more", [armed(second, 9), left(first, 5), back(first, 4), left(first, 3), armed(first, 1)], "eventsNotSaved"),
            ("its stop has its entry, though below the return", [armed(second, 9), back(first, 4), aStop(of: first, at: at(3)), left(first, 3), armed(first, 1)], "eventsNotSaved"),
        ]
        for (what, log, says) in cases {
            let left = Item290Stop(after: what, marks: marks(first), journal: nil, log: try JSONEncoder().encode(log), files: ["entries-missing.json": try file(second)])
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: left).says, says, what)
        }
        let log = [armed(first, 60), back(second, 3), left(second, 2), armed(second, 1), entry("disarmed", of: first, at: at(61))]
        let live = Item290Stop(after: "a late \"armed\"", marks: marks(second), journal: nil, log: try JSONEncoder().encode(log), files: ["live-session.json": try file(second)])
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: live).says, told, "the second one, in the settings and in the file")
        let (phone, folder) = try Item290ArmedRig.launch(after: live)
        XCTAssertEqual(phone.store.events.filter(RecordRules.isAStop).map(\.armedSession), [second.uuidString])
        phone.store.drainIOForTesting()
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: .now(after: "told", in: folder)).says, "no record, re-arm owed", "once")
    }

    /// The newest of the later sessions is found by its place, and only then asked for its time. The third of three was armed after the clock was set back, or its
    /// "armed" line is missing and its other entries name it: what became of it is open, and the second one doesn't answer for it. An entry that names no session
    /// changes nothing. Red: the second one's "disarmed" ended the first, and nothing was said of the third.
    func testNoOlderSessionAnswersForTheNewest() throws {
        let first = UUID(), second = UUID(), third = UUID(), at = Date(timeIntervalSinceNow: -600)
        let itsEnd = entry("disarmed", of: second, at: at + 240), itsArm = entry("armed", of: second, id: second, at: at + 180)
        func thirds(_ seconds: Double) -> Event { entry("armed", of: third, id: third, at: at + seconds) }
        let armed = entry("armed", of: first, id: first, at: at), stop = aStop(of: first, at: at + 120), left = aStop(of: first, .locked, at: at + 120)
        var cancelled = [entry("armingCancelled", of: third, at: at + 330), entry("armingCancelled", of: third, at: at + 300)]
        (cancelled[0].armedSession, cancelled[1].armedSession) = (nil, Event.noArmedSession)
        let cases: [(String, [Event], Bool)] = [
            ("the third dated before the first one's end", [thirds(60), itsEnd, itsArm], true),
            ("and before its \"armed\"", [thirds(-60), itsEnd, itsArm], true),
            ("and the second one's \"disarmed\" written late", [itsEnd, thirds(60), itsArm], true),
            ("the third one's \"armed\" is missing",
             [entry(Event.resumedKind(seconds: 60), of: third, at: at + 360), aStop(of: third, .locked, at: at + 300), itsEnd, itsArm], true),
            ("two cancelled countdowns", cancelled + [itsEnd, itsArm], false),
        ]
        for (what, since, isOpen) in cases {
            for (end, says) in [(left, "a stop of an earlier session (cause not known), re-arm owed"), (stop, "no record, re-arm owed")] {
                let marks: Marks = [.armed: NSNumber(value: 0.8), .session: first.uuidString as NSString]
                let found = Item290Stop(after: what, marks: marks, journal: nil, log: try JSONEncoder().encode(since + [end, armed]))
                XCTAssertEqual(try Item290ArmedRig.openedAgain(after: found).says, isOpen ? says : "no record", what)
            }
        }
    }

    /// The same where the first session was stopped off the screen, so that its departure stands for the stop and no other entry does. Red: "restarted while armed", an
    /// alert and a new countdown, after the right PIN.
    func testADepartureThatStoodForTheStopOwesNothingAfterTheDisarm() throws {
        let away = try stops("saved leftScreen") {
            Item290ArmedRig.arm($0)
            $0.engine.handleEnteredBackground()
        }
        let (phone, folder) = try Item290ArmedRig.launch(after: away, unlocked: false, grace: 0)
        phone.engine.handleScenePhase(true)
        phone.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "re-armed - a control")
        XCTAssertFalse(phone.store.events.contains(where: RecordRules.isAStop), "a control")
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let disarmed = Item290Stop.now(after: "the PIN", in: folder).afterAPowerCut(marks: away.marks)
        for left in [disarmed, try disarmed.withARestartSince()] {
            let found = try Item290ArmedRig.openedAgain(after: left)
            XCTAssertEqual(found.says, "no record")
            XCTAssertEqual(found.marks, [:])
        }
    }

    /// What can have begun after the log's last "disarmed" is still told: a session that went live and was stopped before its name was saved, the owner's own
    /// countdown, and a re-arm after a stop, a departure or the entry on missing records. Another device's "disarmed" says nothing.
    func testWhatBeganAfterTheDisarmIsStillTold() throws {
        let old = UUID(), new = UUID(), yes = NSNumber(value: true)
        let disarmed = [entry("disarmed", of: old), entry("armed", of: old, id: old)]
        var others = entry("disarmed", of: UUID())
        others.sourceDevice = "iPad"
        let late = entry("disarmed", of: old, at: Date(timeIntervalSinceNow: -600))   // its line was written only after the next session had begun
        let aboveTheDeparture = [late, aStop(of: new, .locked), entry("armed", of: new, id: new)]
        var nameless = aStop(of: old)
        nameless.armedSession = Event.noArmedSession
        let itsOwn: Marks = [.armed: NSNumber(value: 0.8), .session: new.uuidString as NSString]
        let cases: [(String, Marks, [Event], String)] = [
            ("no name yet", [.armed: NSNumber(value: 0.8)], disarmed, "a stop of no session (cause not known), re-arm owed"),
            ("no name yet, and an old stop that has none either", [.armed: NSNumber(value: 0.8)], disarmed + [nameless],
             "a stop of no session (cause not known), re-arm owed"),
            ("the owner's countdown", [.countdown: yes], disarmed, "arming did not complete"),
            ("a departure since, above a \"disarmed\" that was written late", [.reArmOwed: yes], [aStop(of: new, .locked), late, entry("armed", of: new, id: new)],
             "no record, re-arm owed"),
            ("a session that is live still, its departure below such a line", itsOwn, aboveTheDeparture, "a stop of its session (cause not known), re-arm owed"),
            ("the re-arm after that departure", [.reArmOwed: yes], aboveTheDeparture, "no record, re-arm owed"),
            ("its countdown", [.reArming: yes, .countdown: yes], aboveTheDeparture, "a stop of no session (cause not known), re-arm owed"),
            ("a stop since", [.reArmOwed: yes], [aStop(of: new), entry("armed", of: new, id: new)] + disarmed, "no record, re-arm owed"),
            ("a departure since", [.reArmOwed: yes], [aStop(of: new, .locked), entry("armed", of: new, id: new)] + disarmed, "no record, re-arm owed"),
            ("the entry on missing records, above a stop", [.reArmOwed: yes], [entry("eventsNotSaved", of: old), aStop(of: new), entry("armed", of: new, id: new)],
             "no record, re-arm owed"),
            ("another device's", [.reArmOwed: yes], [others, aStop(of: new), entry("armed", of: new, id: new)], "no record, re-arm owed"),
        ]
        for (what, marks, log, says) in cases {
            let stop = Item290Stop(after: what, marks: marks, journal: nil, log: try JSONEncoder().encode(log))
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).says, says, what)
        }
    }

    /// The iPhone is full as session A is disarmed. B is armed in the same run, leaves the screen, and only then A's "disarmed" gets its line, above B's
    /// departure. B is closed off the screen, and once more on the automatic countdown: that stop is told and the re-arm stays owed. Or B came back, the clock had been
    /// set back between the two, and B is closed on the screen: its stop is told. Red: the late line ended each, without a word.
    func testALateDisarmEndsNeitherTheNextReArmNorASessionThatCameBack() throws {
        for cameBack in [false, true] {
            let a = UUID(), b = UUID(), now = Date()
            let first = entry("armed", of: a, id: a, at: now - 900), late = entry("disarmed", of: a, at: now - (cameBack ? 30 : 300))
            var lines = [entry("armed", of: b, id: b, at: now - 180), aStop(of: b, .locked, at: now - 120), late]
            var marks: Marks = [.armed: NSNumber(value: 0.8), .session: b.uuidString as NSString]
            if cameBack { lines.append(entry(Event.resumedKind(seconds: 60), of: b, at: now - 60)) } else { marks[.leftScreen] = NSNumber(value: true) }
            let live = LiveSessionFile.Session(id: b, brightness: 0.8, startUp: nil, device: nil)
            let stop = Item290Stop(after: "a late line", marks: marks, journal: try lines.reduce(into: Data()) { $0.append(try XCTUnwrap(EventStore.journalLine(for: $1))) },
                                   log: try JSONEncoder().encode([first]), files: ["live-session.json": try JSONEncoder().encode(live)])
            guard !cameBack else {
                XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).says, "a stop of its session (cause not known), re-arm owed")
                continue
            }
            let (phone, folder) = try Item290ArmedRig.launch(after: stop)
            XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "the departure stands for the stop - a control")
            phone.engine.letTheStartsStepGoForTesting()
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .arming }, timeout: 3), "the automatic countdown - a control")
            phone.store.drainIOForTesting()
            let second = Item290Stop.now(after: "closed on it", in: folder)
            phone.engine.disarm()
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: second).says, "a stop of no session (closed), re-arm owed")
        }
    }

    private func entry(_ kind: String, of session: UUID, id: UUID = UUID(), at time: Date = Date()) -> Event {
        var event = Event(id: id, startDate: time, endDate: time, triggeredSensors: [], cloudSyncState: .synced, stateChange: kind)
        event.armedSession = session.uuidString
        return event
    }

    private func aStop(of session: UUID, _ cause: InterruptionCause = .terminated, at time: Date = Date()) -> Event {
        var event = Event(startDate: time, endDate: time, triggeredSensors: [], cloudSyncState: .synced)
        event.interrupted = true
        event.interruptionCause = cause.rawValue
        event.armedSession = session.uuidString
        return event
    }

    // MARK: - Where something fails

    /// The file can't be written: the phone is armed all the same, and a close is told as before.
    func testAFileThatCannotBeWrittenStopsNoArm() throws {
        let phone = Item290ArmedRig.phone()
        phone.engine.saved.file.stepsForTesting = { _, _ in throw Refused() }
        let armed = try stops("wrote armed", of: phone) { Item290ArmedRig.arm($0) }
        XCTAssertEqual(armed.files, [:], "none - a control")
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: armed).says, ofItsSession)
    }

    /// The file can't be deleted at the disarm: the phone is disarmed, and a close brings no stop, though "disarmed" could not be saved either.
    func testAFileThatCannotBeDeletedAtADisarmMakesNoStop() throws {
        for isFull in [false, true] {
            let switches = EventStore.SwitchesForTesting()
            let (phone, folder) = try freshPhone(switches)
            Item290ArmedRig.arm(phone)
            phone.store.drainIOForTesting()
            phone.engine.saved.file.stepsForTesting = { _, _ in throw Refused() }
            if isFull { try Item290ArmedRig.fillTheDisk(switches, in: folder) }
            phone.engine.disarm()
            XCTAssertEqual(phone.engine.state, .disarmed)
            phone.store.drainIOForTesting()
            let left = Item290Stop.now(after: "a disarm", in: folder)
            XCTAssertEqual(Array(left.files.keys), ["live-session.json"], "still there - a control")
            XCTAssertEqual(left.records.contains { $0.stateChange == "disarmed" }, !isFull, "a control")
            let found = try Item290ArmedRig.openedAgain(after: left)
            XCTAssertFalse(found.events.contains { $0.interrupted == true }, "no stop, full: \(isFull)")
            XCTAssertNil(found.marks[.reArmOwed], "no re-arm, full: \(isFull)")
        }
    }

    /// Nor at a start, which has told the stop and owes the re-arm: the next one tells no second stop, whether the note of it is there or a restart took it back.
    func testAFileThatCannotBeDeletedAtAStartMakesNoSecondStop() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let (phone, folder) = try Item290ArmedRig.launch(after: armed, unlocked: false)
        phone.engine.saved.file.stepsForTesting = { _, _ in throw Refused() }
        phone.engine.handleScenePhase(true)
        phone.store.drainIOForTesting()
        let told = Item290Stop.now(after: "a start", in: folder)
        XCTAssertNotNil(told.files["live-session.json"], "still there - a control")
        XCTAssertNotNil(told.marks[.fileIsOver])
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: told).says, "no record, re-arm owed")
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: told.afterAPowerCut()).says, "no record, re-arm owed", "the note is gone too")
        // The re-arm has gone meanwhile, declined or ended with the PIN: the file brings none back while the note is there.
        var settled = told.marks
        settled[.reArmOwed] = nil
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: Item290Stop(after: "settled", marks: settled, journal: told.journal, log: told.log, files: told.files)).says,
                       "no record")
    }

    /// The old session's stop is told and its file could not be deleted; the new session's could not be written, and a restart took the note back. The new
    /// session's stop is told, and the old one's no second time.
    func testAnOldFileWhoseStopIsToldHidesNoNewerSession() throws {
        let first = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let (phone, folder) = try Item290ArmedRig.launch(after: first, unlocked: false, grace: 0)
        phone.engine.saved.file.stepsForTesting = { _, _ in throw Refused() }
        phone.engine.handleScenePhase(true)
        phone.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "re-armed - a control")
        phone.store.drainIOForTesting()
        let second = Item290Stop.now(after: "the re-arm is live", in: folder)
        phone.engine.disarm()
        XCTAssertEqual(second.files, first.files, "the first session's file still - a control")
        var marks = second.marks
        marks[.fileIsOver] = nil
        let found = try Item290ArmedRig.openedAgain(after: second.afterAPowerCut(marks: marks))
        XCTAssertEqual(found.says, ofItsSession)
        XCTAssertEqual(found.events.filter { $0.interrupted == true }.count, 2, "one stop each")
    }

    /// A damaged file, a folder or a link, and no settings: a session was live, and nobody knows which. One stop with no known cause, one re-arm, and then it is
    /// gone. With settings that name a session, they answer.
    func testAFileThatCannotBeReadIsOneStopWithNoKnownCause() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        for what in ["damaged", "a folder", "a link"] {
            for marks in [[:], armed.marks] {
                let (phone, folder) = try Item290ArmedRig.launch(after: Item290Stop(after: what, marks: marks, journal: armed.journal, log: armed.log), unlocked: false)
                let files = folder.appendingPathComponent("LiveSession"), other = folder.appendingPathComponent("other")
                let place = files.appendingPathComponent("live-session.json")
                try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
                try Data("mine".utf8).write(to: other)
                switch what {
                case "damaged": try Data("{".utf8).write(to: place)
                case "a folder": try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false)
                default: try FileManager.default.createSymbolicLink(at: place, withDestinationURL: other)
                }
                phone.engine.handleScenePhase(true)
                let found = Item290Found(before: armed.records, events: phone.store.events, marks: Item290Mark.saved(),
                                         homeSaysInterrupted: phone.engine.recoveredInterruptedSession)
                XCTAssertEqual(found.says, marks.isEmpty ? "a stop of no session (cause not known), re-arm owed" : ofItsSession, what)
                XCTAssertEqual(ProtectedFile.look(at: place), .nothing, what)
                XCTAssertEqual(try Data(contentsOf: other), Data("mine".utf8), what)
                phone.store.drainIOForTesting()
            }
        }
    }

    /// The start that tells of a damaged file notes that a re-arm is owed before the file goes. Stopped between the two, the next one finds both, and tells no second
    /// stop (a guard). The price is a limit that ADR 0139 states: beside a re-arm that an earlier stop left owed, a damaged file has no word.
    func testADamagedFileIsNotToldTwiceOnceTheReArmIsOwed() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let damaged = Item290Stop(after: "damaged", marks: [:], journal: armed.journal, log: armed.log, files: ["live-session.json": Data("{".utf8)])
        let (phone, folder) = try Item290ArmedRig.launch(after: damaged, unlocked: false)
        let writes = Item290Writes(of: phone.store, in: folder, file: phone.engine.saved.file)
        phone.engine.handleScenePhase(true)
        writes.finish()
        XCTAssertEqual(writes.stops.map(\.after), ["wrote a stop", "saved reArmOwed", "removed the file"])
        for stop in writes.stops.dropFirst() { XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).says, "no record, re-arm owed", stop.after) }
    }

    /// The file was damaged while the phone was armed. The disarm takes it away all the same, and the next start tells no stop that never was.
    func testAFileDamagedWhileArmedGoesWithTheDisarm() throws {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        let place = try folder().appendingPathComponent("LiveSession/live-session.json")
        try Data("{".utf8).write(to: place)
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let left = Item290Stop.now(after: "a disarm", in: try folder())
        XCTAssertEqual(left.files, [:])
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: left).says, "no record")
    }

    /// The file goes only once the stop's entry is on the storage. On a full iPhone the entry is not: the file stays, the stop waits in the settings, and the next
    /// start tells it, once, from the settings or, where a power cut took those back, from the file.
    func testTheFileStaysUntilTheStopIsSaved() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let switches = EventStore.SwitchesForTesting()
        let (phone, folder) = try Item290ArmedRig.launch(after: armed, switches: switches, unlocked: false)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        phone.engine.handleScenePhase(true)
        phone.store.drainIOForTesting()
        let full = Item290Stop.now(after: "a start on a full iPhone", in: folder)
        XCTAssertNotNil(full.files["live-session.json"])
        XCTAssertNotNil(full.marks[.stopsToRecord])
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: full).says, ofItsSession, "from the settings")
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: full.afterAPowerCut()).says, ofItsSession, "from the file")
        Item290Mark.put(full.marks)
        Item290ArmedRig.makeRoomForTheLog(switches)
        phone.store.flush()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Stop.files(in: folder).isEmpty && Item290Mark.saved()[.stopsToRecord] == nil }, timeout: 3),
                      "with the entry on the storage both go")
        XCTAssertNil(Item290Mark.saved()[.fileIsOver])
    }

    /// The same, and the automatic re-arm goes live before there is room: its file takes the old one's place, and both sessions' stops are told in the end. The old
    /// one's entry, saved late, doesn't take the new one's file away.
    func testAStopThatWaitsAndAReArmAreBothTold() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let switches = EventStore.SwitchesForTesting()
        let (phone, folder) = try Item290ArmedRig.launch(after: armed, switches: switches, unlocked: false, grace: 0)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        phone.engine.handleScenePhase(true)
        phone.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "re-armed - a control")
        let session = try XCTUnwrap(phone.engine.armedSession.watch?.id)
        phone.store.drainIOForTesting()
        let full = Item290Stop.now(after: "the re-arm is live", in: folder)
        let found = try Item290ArmedRig.openedAgain(after: full)
        XCTAssertEqual(Set(found.events.filter { $0.interrupted == true }.compactMap(\.armedSession)),
                       [session.uuidString, try XCTUnwrap(armed.marks[.session] as? String)])
        Item290Mark.put(full.marks)
        Item290ArmedRig.makeRoomForTheLog(switches)
        switches.journalOpenFails = false
        phone.store.flush()
        // The Malinois opened again above shares the settings and can take the waiting stop out of them first, so this one's file is waited for as well: it has its first
        // name back only with this one's save.
        XCTAssertTrue(Item290ArmedRig.pump(until: {
            Item290Mark.saved()[.stopsToRecord] == nil && phone.engine.saved.file.read(.live, protectedDataAvailable: { true }).session?.id == session
        }, timeout: 3), "the old one's stop is saved, and the live session's file stays: \(Item290Stop.files(in: folder).keys)")
        phone.engine.disarm()
    }

    /// The same, but the re-arm is ended with the PIN, and there is room again for the short lines alone: the waiting stop is on the storage with them. The next
    /// start finds it there, and brings no re-arm back that the PIN has ended.
    func testAReArmEndedWithThePINStaysEndedThoughAStopHadWaited() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let switches = EventStore.SwitchesForTesting()
        let (phone, folder) = try Item290ArmedRig.launch(after: armed, switches: switches, unlocked: false)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        phone.engine.handleScenePhase(true)
        phone.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .arming }, timeout: 3), "the re-arm's countdown - a control")
        switches.journalOpenFails = false
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let left = Item290Stop.now(after: "the PIN on the re-arm", in: folder)
        XCTAssertNotNil(left.files["live-session.json"], "still there - a control")
        XCTAssertTrue(left.records.contains { $0.interrupted == true }, "the stop's line - a control")
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: left).says, "no record")
    }

    /// On the full iPhone the re-arm's own file can't be written, so the old session's stays, and the new one is disarmed. The old one was never disarmed: its file
    /// keeps its name, and after a power cut its stop is told all the same.
    func testADisarmOfTheNextSessionHidesNoStopThatWaits() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let switches = EventStore.SwitchesForTesting()
        let (phone, folder) = try Item290ArmedRig.launch(after: armed, switches: switches, unlocked: false, grace: 0)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        phone.engine.saved.file.stepsForTesting = { _, step in if step == .write { throw Refused() } }
        phone.engine.handleScenePhase(true)
        phone.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "re-armed - a control")
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let left = Item290Stop.now(after: "the next session's disarm", in: folder)
        XCTAssertEqual(left.files, armed.files)
        XCTAssertNotNil(left.marks[.fileIsOver], "and the setting is of the old one still")
        let found = try Item290ArmedRig.openedAgain(after: left.afterAPowerCut(marks: armed.marks))
        XCTAssertTrue(found.written.contains { $0.interrupted == true }, "\(found.says)")
        XCTAssertFalse(try Item290ArmedRig.openedAgain(after: left).marks.keys.contains(.reArmOwed), "after a close no re-arm: the PIN has ended it")
    }

    /// A re-arm is still owed, the owner arms by hand and disarms. Stopped after any write of that disarm, the phone doesn't arm itself again.
    func testADisarmEndsAReArmThatWasStillOwed() throws {
        UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
        let phone = TestIsolation.holdingTheStart(Item290ArmedRig.phone())
        Item290ArmedRig.arm(phone)
        XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "still owed - a control")
        let writes = Item290Writes(of: phone.store, in: try folder(), file: phone.engine.saved.file)
        phone.engine.disarm()
        writes.finish()
        XCTAssertTrue(writes.stops.contains { $0.after == "removed reArmOwed" }, "a control")
        for stop in writes.stops { XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).says, "no record", stop.after) }
    }

    // MARK: - The start waits

    /// The file, the log or the settings can't be read yet: nothing is told and nothing is taken away. A power cut then loses nothing, and once they can be read the
    /// stop is told once, with its cause.
    func testAStartThatCannotReadYetTakesNothingAway() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        for what in ["the file", "the log"] {
            let lock = LockState()
            let (phone, folder) = try Item290ArmedRig.launch(after: armed, unlocked: false, logSealed: what == "the log" ? lock : nil)
            let place = folder.appendingPathComponent("LiveSession/live-session.json"), log = folder.appendingPathComponent(Item290Stop.logName)
            if what == "the file" { try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: place.path) }
            phone.engine.handleScenePhase(true)
            XCTAssertFalse(phone.engine.startHasLooked, what)
            XCTAssertEqual(Item290Mark.saved(), armed.marks, "every mark, \(what)")
            XCTAssertFalse(phone.store.events.contains { $0.interrupted == true }, what)
            for path in [place.path, log.path] where FileManager.default.fileExists(atPath: path) {
                try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
            }
            phone.store.drainIOForTesting()
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: .now(after: "stopped again", in: folder)).says, ofItsSession, "a second stop, \(what)")
            Item290Mark.put(armed.marks)
            lock.unlocked = true
            NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.startHasLooked }, timeout: 3), what)
            let found = Item290Found(before: armed.records, events: phone.store.events, marks: Item290Mark.saved(),
                                     homeSaysInterrupted: phone.engine.recoveredInterruptedSession)
            XCTAssertEqual(found.says, ofItsSession, "once it can, \(what)")
        }
    }

    /// ARM, tapped before the start has read, has it read first: the old session's stop is told, and the re-arm that it owes begins. Where it can't read yet,
    /// nothing is armed over what is still to be told.
    func testAnArmTapLetsTheStartReadFirst() throws {
        let armed = try stops("wrote armed") { Item290ArmedRig.arm($0) }
        let (phone, _) = try Item290ArmedRig.launch(after: armed, unlocked: false)
        phone.engine.beginArming()
        XCTAssertEqual(phone.store.events.filter { $0.interrupted == true }.count, 1)
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "and the owner's own arm goes on, as the start's own step is still to come")
        phone.engine.cancelArming()

        let lock = LockState()
        let (locked, folder) = try Item290ArmedRig.launch(after: armed, unlocked: false, logSealed: lock)
        locked.engine.beginArming()
        XCTAssertEqual(locked.engine.state, .disarmed)
        XCTAssertEqual(Item290Mark.saved(), armed.marks)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: folder.appendingPathComponent(Item290Stop.logName).path)
    }

    /// Nor does anything else clear what the start has still to read: the PIN, the automatic re-arm, the return to the screen.
    func testNothingClearsWhatTheStartHasStillToRead() throws {
        var armed = try stops("saved leftScreen") {
            Item290ArmedRig.arm($0)
            $0.engine.handleEnteredBackground()
        }
        armed = Item290Stop(after: "off the screen", marks: armed.marks.merging([.reArmOwed: NSNumber(value: true)]) { mark, _ in mark }, journal: armed.journal,
                            log: armed.log ?? Data("[]".utf8), files: armed.files)
        let lock = LockState()
        let (phone, folder) = try Item290ArmedRig.launch(after: armed, held: false, unlocked: false, logSealed: lock)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(Item290Mark.saved(), armed.marks, "the return")
        phone.engine.tryTheOwedReArm(onScreen: true)
        XCTAssertEqual(phone.engine.state, .disarmed, "the re-arm")
        phone.engine.disarm()
        XCTAssertEqual(Item290Mark.saved(), armed.marks, "the PIN")
        XCTAssertEqual(Item290Stop.files(in: folder), armed.files)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: folder.appendingPathComponent(Item290Stop.logName).path)
    }

    // MARK: - Helpers

    private func folder() throws -> URL { try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder") }

    /// What a stop just after the write `after` leaves, while `phone` does `what`; then the phone is disarmed.
    private func stops(_ after: String, of phone: Item290ArmedPhone? = nil, while what: (Item290ArmedPhone) -> Void) throws -> Item290Stop {
        let phone = phone ?? Item290ArmedRig.phone()
        let writes = Item290Writes(of: phone.store, in: try folder(), file: phone.engine.saved.file)
        what(phone)
        writes.finish()
        phone.engine.disarm()
        return try XCTUnwrap(writes.stops.first { $0.after == after }, "\(after), among \(writes.stops.map(\.after)) - a control")
    }

    /// A phone in a folder of its own.
    private func freshPhone(_ switches: EventStore.SwitchesForTesting) throws -> (Item290ArmedPhone, URL) {
        let nothing = Item290Stop(after: "nothing", marks: [:], journal: nil, log: nil)
        return try Item290ArmedRig.launch(after: nothing, held: false, switches: switches, grace: 0)
    }
}
