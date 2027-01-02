//
//  Item290UnsavedEntriesTests.swift
//  MalinoisTests
//
//  An iPhone so full that not even the short line of a new record can be written (ADR 0140): the record is in memory alone and gone once Malinois is
//  closed. The next start says that some may be missing, in the Event Log and on Home, and calls no earlier night a quiet one. A line that could not
//  be written is tried again; what was read, and Home's warning, hold after a full iPhone too.
//

import os
import XCTest
@testable import Malinois

@MainActor
final class Item290UnsavedEntriesTests: XCTestCase {
    private let kind = "eventsNotSaved"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Unsaved")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func folder() throws -> URL { try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder") }

    /// An armed session, the iPhone full from `full` on, a trip, the disarm, Malinois closed.
    private enum Full { case beforeTheArm, afterTheArm, afterTheArmWithNoNewName }
    private func aNight(_ full: Full, quietNightBefore: Bool = false) throws -> Item290Stop {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches))
        phone.store.markAllSeen(opening: true)
        phone.store.markAllSeen()
        if quietNightBefore {
            Item290ArmedRig.arm(phone)
            phone.engine.disarm()
        }
        phone.store.drainIOForTesting()
        if full == .beforeTheArm {   // nor can the armed session's file be written
            try Item290ArmedRig.fillTheDisk(switches, in: try folder())
            phone.engine.saved.file.stepsForTesting = { _, step in if step == .write { throw CocoaError(.fileWriteOutOfSpace) } }
        }
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        if full != .beforeTheArm { try Item290ArmedRig.fillTheDisk(switches, in: try folder()) }
        if full == .afterTheArmWithNoNewName {
            phone.engine.saved.file.stepsForTesting = { _, step in if step == .write || step == .move { throw CocoaError(.fileWriteOutOfSpace) } }
        }
        phone.engine.handleTrip(.motion)
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.store.persistDegraded }, timeout: 3), "Home says that new events aren't being saved - a control")
        return .now(after: "a night on a full iPhone", in: try folder())
    }

    private func homeSays(_ phone: Item290ArmedPhone) -> [HomeNotice] {
        HomeNotice.now(log: phone.store.events, seen: phone.store.seenIDs, logsSetAside: 0)
    }

    // MARK: - Said at the next start

    /// Armed with room, then full: a trip and the disarm are lost with the memory. The next start says so once, in the log and on Home, and neither tells a stop nor
    /// arms the phone. Red: not a word of it.
    func testANightOnAFullIPhoneIsSaidToLackEntries() throws {
        let night = try aNight(.afterTheArm)
        XCTAssertEqual(Array(night.files.keys), ["entries-missing.json"], "the file has its other name")
        let found = try Item290ArmedRig.openedAgain(after: night)
        XCTAssertEqual(found.says, kind)
        XCTAssertNil(found.marks[.reArmOwed])
        XCTAssertFalse(found.homeSaysInterrupted)

        let (phone, folder) = try Item290ArmedRig.launch(after: night)
        XCTAssertEqual(homeSays(phone), [.eventsNotSaved])
        phone.engine.beginArming()
        phone.engine.cancelArming()
        XCTAssertEqual(homeSays(phone), [.eventsNotSaved], "ARM and Cancel take nothing away")
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Stop.files(in: folder).isEmpty && Item290Mark.saved()[.unsaved] == nil }, timeout: 3),
                      "the note and the file go with the entry on the storage")
        phone.store.drainIOForTesting()
        let again = try Item290ArmedRig.openedAgain(after: .now(after: "said", in: folder))
        XCTAssertEqual(again.says, "no record", "once")
    }

    /// A limit (ADR 0140): with nothing left an iPhone refuses the armed session's file its other name too, 43 of 44 times on an iPhone Air. The settings say then that the
    /// session is over: no stop is told and nothing arms itself, and the entry on what is missing comes. But it names no session, so the log shows one with no end. And after
    /// a restart that took the settings back, a stop is told and a re-arm owed after the owner's own disarm.
    func testWhereTheFileKeepsItsNameTheSessionHasNoEndInTheLog() throws {
        let night = try aNight(.afterTheArmWithNoNewName)
        let session = try XCTUnwrap(night.records.first { $0.stateChange == "armed" }?.id.uuidString)
        XCTAssertEqual(Array(night.files.keys), ["live-session.json"], "its first name - a control")
        XCTAssertEqual(night.marks[.fileIsOver], session as NSString, "a setting says it")
        let found = try Item290ArmedRig.openedAgain(after: night)
        XCTAssertEqual(found.says, kind)
        XCTAssertNil(found.marks[.reArmOwed])
        XCTAssertFalse(found.homeSaysInterrupted)
        XCTAssertEqual(found.events.filter { $0.stateChange == kind }.map(\.armedSession), [Event.noArmedSession], "of no session")
        XCTAssertFalse(found.events.contains { $0.stateChange == "disarmed" }, "nor does anything else say its end")

        let armed: [Item290Mark: NSObject] = [.armed: NSNumber(value: 0.8), .session: session as NSString]
        let restarted = try Item290ArmedRig.openedAgain(after: night.afterAPowerCut(marks: armed))
        XCTAssertTrue(restarted.events.contains { $0.interrupted == true && $0.armedSession == session }, restarted.says)
        XCTAssertNotNil(restarted.marks[.reArmOwed], restarted.says)
    }

    /// The same after a restart that took the settings back: the file's name alone says it, and that the session was disarmed, though the settings of before
    /// the disarm may be there again. Red: nothing, or a stop and a re-arm.
    func testAfterARestartTheFilesNameSaysIt() throws {
        let night = try aNight(.afterTheArm)
        let session = try XCTUnwrap(night.records.first { $0.stateChange == "armed" }?.id.uuidString)
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: night.afterAPowerCut()).says, kind)
        let armed: [Item290Mark: NSObject] = [.armed: NSNumber(value: 0.8), .session: session as NSString]
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: night.afterAPowerCut(marks: armed)).says, kind, "no stop and no re-arm")
    }

    /// Two power cuts, one after the disarm and one just after the start that said it, which has deleted the file: the settings of before the disarm are back again. The
    /// entry says in the file's place that the session was disarmed. No stop, no re-arm, and no second entry, also where the file is still there.
    func testASecondPowerCutBringsNoStopAndNoSecondEntry() throws {
        let night = try aNight(.afterTheArm)
        let session = try XCTUnwrap(night.records.first { $0.stateChange == "armed" }?.id.uuidString)
        let armed: [Item290Mark: NSObject] = [.armed: NSNumber(value: 0.8), .session: session as NSString]
        let (phone, folder) = try Item290ArmedRig.launch(after: night.afterAPowerCut(marks: armed))
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Stop.files(in: folder).isEmpty }, timeout: 3), "said - a control")
        phone.store.drainIOForTesting()
        let said = Item290Stop.now(after: "said", in: folder)
        XCTAssertEqual(said.records.first { $0.stateChange == kind }?.armedSession, session)
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: said.afterAPowerCut(marks: armed)).says, "no record")
        let withTheFile = Item290Stop(after: "the file still there", marks: armed, journal: said.journal, log: said.log, files: night.files)
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: withTheFile).says, "no record")
    }

    // MARK: - Stopped while armed

    /// Armed with room, then full, a trip, and Malinois is stopped with no disarm.
    private func aStopOnAFullIPhone() throws -> (left: Item290Stop, session: String) {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches))
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: try folder())
        XCTAssertEqual(Array(Item290Stop.files(in: try folder()).keys), ["live-session.json"], "a control")
        phone.engine.handleTrip(.motion)
        let left = Item290Stop.now(after: "a trip on a full iPhone", in: try folder())
        let session = try XCTUnwrap(phone.engine.armedSession.watch?.id.uuidString)
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        return (left, session)
    }

    /// The phone fills up while armed, something happens, and the iPhone is restarted by force before any disarm. The next start tells the stop, and that
    /// entries may be missing, each once, though the restart took the settings back. Red: the stop alone.
    func testAForcedRestartOnAFullIPhoneSaysThatEntriesAreMissing() throws {
        let (left, session) = try aStopOnAFullIPhone()
        XCTAssertEqual(Array(left.files.keys), ["live-entries-missing.json"], "from the first line that failed")
        let both = "\(kind) and a stop of its session (closed), re-arm owed"
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: left).says, both, "after a close")
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: left.afterAPowerCut()).says, both)
        let older = try JSONEncoder().encode(UnsavedEntries.Note(numbers: left.records.map(\.id))) as NSData
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: left.afterAPowerCut(marks: [.unsaved: older])).says, both, "an older note, whose numbers are in the log by now")

        let (phone, folder) = try Item290ArmedRig.launch(after: left.afterAPowerCut())
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Stop.files(in: folder).isEmpty && Item290Mark.saved()[.unsaved] == nil }, timeout: 3), "with the entry")
        XCTAssertNil(Item290Mark.saved()[.fileIsOver])
        phone.store.drainIOForTesting()
        let said = Item290Stop.now(after: "said", in: folder)
        XCTAssertNotEqual(said.records.first { $0.stateChange == kind }?.armedSession, session, "which would stand for its disarm")
        for again in [said, said.afterAPowerCut(marks: [.armed: NSNumber(value: 0.8), .session: session as NSString])] {
            XCTAssertEqual(try Item290ArmedRig.openedAgain(after: again).says, "no record, re-arm owed", again.after)
        }
    }

    /// Stopped again after any write of the start that says both, by a close or by a power cut that leaves nothing of the settings: in the end the log has the one stop
    /// and the one entry, and the phone arms itself again.
    func testASecondStopLosesNothingOfWhatTheFileSays() throws {
        let (left, _) = try aStopOnAFullIPhone()
        let (phone, folder) = try Item290ArmedRig.launch(after: left.afterAPowerCut(), unlocked: false)
        let writes = Item290Writes(of: phone.store, in: folder, file: phone.engine.saved.file)
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Stop.files(in: folder).isEmpty }, timeout: 3), "a control")
        writes.finish()
        phone.store.drainIOForTesting()
        XCTAssertTrue(["wrote a stop", "wrote \(kind)", "unmarked the file", "removed the file"].allSatisfy { step in writes.stops.contains { $0.after.contains(step) } },
                      "\(writes.stops.map(\.after)) - a control")
        for stop in writes.stops {
            for again in [stop, stop.afterAPowerCut()] {
                let found = try Item290ArmedRig.openedAgain(after: again)
                XCTAssertEqual(found.events.filter { $0.interrupted == true }.count, 1, again.after)
                XCTAssertEqual(found.events.filter { $0.stateChange == kind }.count, 1, again.after)
                // With the file gone as well and none of the settings, nothing says any more that a re-arm is owed. The stop is told, and the phone stays disarmed: as ruled
                // for a power cut in that moment (`armed-marks.md`, Table B, row 16).
                if !again.files.isEmpty || !again.marks.isEmpty { XCTAssertNotNil(found.marks[.reArmOwed], again.after) }
            }
        }
    }

    /// The start on a full iPhone could save neither, and the automatic re-arm went live, with room for its small file: that one takes over that entries are missing. The
    /// earlier session was stopped and not disarmed, so nothing says that of it. Red: its file got the name for a disarmed one, and the entry named it.
    func testTheReArmsFileTakesOverThatEntriesAreMissing() throws {
        let (left, session) = try aStopOnAFullIPhone()
        let switches = EventStore.SwitchesForTesting()
        let (phone, folder) = try Item290ArmedRig.launch(after: left.afterAPowerCut(), switches: switches, unlocked: false, grace: 0)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        phone.engine.handleScenePhase(true)
        phone.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "re-armed - a control")
        let second = try XCTUnwrap(phone.engine.armedSession.watch?.id)
        XCTAssertNotEqual(second.uuidString, session, "a control")
        let full = Item290Stop.now(after: "the re-arm is live", in: folder)
        XCTAssertEqual(Array(full.files.keys), ["live-entries-missing.json"])
        XCTAssertEqual(phone.engine.saved.file.whatIsLeft(protectedDataAvailable: { true }).live.session?.id, second)
        phone.engine.disarm()
        phone.store.drainIOForTesting()
        let found = try Item290ArmedRig.openedAgain(after: full.afterAPowerCut())
        XCTAssertEqual(found.events.filter { $0.stateChange == kind }.map(\.armedSession), [Event.noArmedSession], "once, and of no session")
        XCTAssertTrue(found.written.contains { $0.interrupted == true && $0.armedSession == second.uuidString }, found.says)
    }

    /// The iPhone is still full at the next start: the file stays as it is until both are on the storage, and then goes.
    func testOnAnIPhoneThatIsStillFullTheFileStaysUntilBothAreSaved() throws {
        let (left, session) = try aStopOnAFullIPhone()
        let switches = EventStore.SwitchesForTesting()
        let (phone, folder) = try Item290ArmedRig.launch(after: left.afterAPowerCut(), switches: switches, unlocked: false)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        phone.engine.handleScenePhase(true)
        phone.store.drainIOForTesting()
        let full = Item290Stop.now(after: "a start on a full iPhone", in: folder)
        XCTAssertEqual(full.files, left.files)
        XCTAssertEqual(full.marks[.fileIsOver], session as NSString)
        for again in [full, full.afterAPowerCut()] {
            let found = try Item290ArmedRig.openedAgain(after: again)
            XCTAssertEqual(found.events.filter { $0.interrupted == true }.count, 1, again.after)
            XCTAssertEqual(found.events.filter { $0.stateChange == kind }.count, 1, again.after)
            XCTAssertNotNil(found.marks[.reArmOwed], again.after)
        }
        Item290Mark.put(full.marks)
        Item290ArmedRig.makeRoomForTheLog(switches)
        phone.store.flush()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Stop.files(in: folder).isEmpty }, timeout: 3), "\(Item290Stop.files(in: folder).keys)")
        XCTAssertEqual([Item290Mark.saved()[.stopsToRecord], Item290Mark.saved()[.unsaved], Item290Mark.saved()[.fileIsOver]], [nil, nil, nil])
    }

    /// An earlier session's file says that it was disarmed with entries missing, which the log has by now, and the live one's that some of its own are: one entry, and it
    /// is about the live one's, whatever an older note says.
    func testBothFilesAtOnceAreOneEntry() throws {
        let old = UUID(), live = UUID()
        func entry(_ state: String, of session: UUID, id: UUID = UUID()) -> Event {
            var event = Event(id: id, startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced, stateChange: state)
            event.armedSession = session.uuidString
            return event
        }
        func file(_ id: UUID) throws -> Data { try JSONEncoder().encode(LiveSessionFile.Session(id: id, brightness: 0.8, startUp: nil, device: nil)) }
        let note = try JSONEncoder().encode(UnsavedEntries.Note(numbers: [old])) as NSData
        let stop = Item290Stop(after: "both", marks: [.unsaved: note], journal: nil,
                               log: try JSONEncoder().encode([entry("armed", of: live, id: live), entry("disarmed", of: old), entry("armed", of: old, id: old)]),
                               files: ["live-entries-missing.json": try file(live), "entries-missing.json": try file(old)])
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: stop).says, "\(kind) and a stop of its session (cause not known), re-arm owed")
        let (_, folder) = try Item290ArmedRig.launch(after: stop)
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Stop.files(in: folder).isEmpty }, timeout: 3), "and both go")
    }

    /// Another record's line fails while the entry is on its way to the storage: the file goes with the entry all the same, and doesn't stay behind as a live one.
    func testARecordThatFailsMeanwhileLeavesNoFileBehind() throws {
        let (left, _) = try aStopOnAFullIPhone()
        let switches = EventStore.SwitchesForTesting()
        switches.writeDelay = 0.3
        switches.journalOpenFails = true
        let (phone, folder) = try Item290ArmedRig.launch(after: left.afterAPowerCut(), switches: switches)
        XCTAssertEqual(Item290Stop.files(in: folder), left.files, "until the entry is on the storage - a control")
        phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        XCTAssertEqual(phone.store.unsaved.ofThisRun.count, 3, "the stop, the entry and this one - a control")
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.store.unsaved.ofThisRun.isEmpty }, timeout: 5), "saved with the log - a control")
        XCTAssertEqual(Item290Stop.files(in: folder), [:])
        XCTAssertNil(Item290Mark.saved()[.fileIsOver])
    }

    /// There is room again while the phone is armed, and everything is saved: the file has its first name again, and a restart then tells the stop alone.
    func testWithRoomAgainWhileArmedNothingIsSaidToBeMissing() throws {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches))
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: try folder())
        phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        XCTAssertEqual(Array(Item290Stop.files(in: try folder()).keys), ["live-entries-missing.json"], "a control")
        switches.journalOpenFails = false
        phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))
        XCTAssertEqual(Array(Item290Stop.files(in: try folder()).keys), ["live-session.json"])
        let left = Item290Stop.now(after: "room again", in: try folder())
        phone.engine.disarm()
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: left.afterAPowerCut()).says, "a stop of its session (closed), re-arm owed")
    }

    /// An earlier quiet night is unread, and the iPhone was full before the arm: Home must not call it quiet. Red: "No events recorded while armed."
    func testHomeCallsNoEarlierNightQuiet() throws {
        let night = try aNight(.beforeTheArm, quietNightBefore: true)
        let (phone, _) = try Item290ArmedRig.launch(after: night)
        XCTAssertEqual(phone.store.events.first?.stateChange, kind)
        let home = HomeAfterDisarm(log: phone.store.events, seen: phone.store.seenIDs, state: phone.store.stateForHome, reArmNotice: false)
        XCTAssertFalse(home.lines.contains { line in
            switch line {
            case .noEvents, .noEventsUntil: true
            default: false
            }
        }, "\(home.lines)")
        XCTAssertTrue(home.lines.contains(.readTheLog), "it asks for the log")
        XCTAssertNil(home.lastArmed, "which would name the wrong night")
        XCTAssertEqual(homeSays(phone), [.eventsNotSaved])
    }

    /// The trip on the full iPhone had reached iCloud, and its copy is back in the log before the start looks: another device's alert had started Malinois off the
    /// screen. This iPhone's own record is lost all the same, and a copy ends no doubt, as Home leaves copies out. Red: no entry, and "No events recorded while
    /// armed." for the quiet night before. Nor does a copy of the entry itself stand for it.
    func testACopyFromICloudIsNoRecordOfThisIPhones() throws {
        let night = try aNight(.beforeTheArm, quietNightBefore: true)
        let data = try XCTUnwrap(night.marks[.unsaved] as? Data)
        let numbers = try JSONDecoder().decode(UnsavedEntries.Note.self, from: data).numbers
        XCTAssertGreaterThan(numbers.count, 1, "a control")
        let copies = numbers.map { number -> Event in
            var copy = Event(id: number, startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .synced)
            copy.sourceDevice = "This iPhone, from iCloud"
            return copy
        }
        let withCopies = Item290Stop(after: "its copies are back", marks: night.marks, journal: nil, log: try JSONEncoder().encode(copies + night.records))
        let (phone, folder) = try Item290ArmedRig.launch(after: withCopies)
        XCTAssertEqual(homeSays(phone), [.eventsNotSaved])
        let home = HomeAfterDisarm(log: phone.store.events, seen: phone.store.seenIDs, state: phone.store.stateForHome, reArmNotice: false)
        XCTAssertFalse(home.lines.contains { if case .noEvents = $0 { true } else { false } }, "\(home.lines)")
        phone.store.drainIOForTesting()

        let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == kind })
        var back = Event(id: entry.id, startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced, stateChange: kind)
        back.sourceDevice = "This iPhone, from iCloud"
        let note = try JSONEncoder().encode(UnsavedEntries.Note(numbers: numbers, more: true, entry: entry.id)) as NSData
        let lost = Item290Stop(after: "the entry is a copy", marks: [.unsaved: note], journal: nil, log: try JSONEncoder().encode([back] + night.records))
        XCTAssertEqual(homeSays(try Item290ArmedRig.launch(after: lost).phone), [.eventsNotSaved])
        XCTAssertEqual(Item290Stop.files(in: folder), [:])
    }

    /// The iPhone fills up while armed: the entry on the battery has no line, and then a trip has none. The disarm finds room for its own line and the battery's, not for
    /// the trip's. The power goes, and the settings are back as of the moment between the two losses: every number that they have is in the log. The file's name says it
    /// all the same. Red: the note counted for more, and Home said "No events recorded while armed."
    func testAnOlderNoteHidesNoLaterLoss() throws {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches))
        phone.store.markAllSeen()
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: try folder())
        let battery = phone.engine.logStateChange(.fixed(.batteryLow20))
        let older = Item290Mark.saved()
        let trip = phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        var lines = 0
        phone.store.journalSyncObserverForTesting = {   // room for two
            lines += 1
            if lines == 2 { switches.journalOpenFails = true }
        }
        switches.journalOpenFails = false
        phone.engine.disarm()
        phone.store.journalSyncObserverForTesting = nil
        phone.store.drainIOForTesting()
        let left = Item290Stop.now(after: "room for two lines", in: try folder())
        XCTAssertEqual(Array(left.files.keys), ["entries-missing.json"], "a control")
        XCTAssertTrue(left.records.contains { $0.id == battery.id } && left.records.contains { $0.stateChange == "disarmed" }, "a control")
        XCTAssertFalse(left.records.contains { $0.id == trip.id }, "a control")
        let (again, _) = try Item290ArmedRig.launch(after: left.afterAPowerCut(marks: older).withARestartSince())
        XCTAssertEqual(homeSays(again), [.eventsNotSaved])
        let home = HomeAfterDisarm(log: again.store.events, seen: again.store.seenIDs, state: again.store.stateForHome, reArmNotice: false)
        XCTAssertFalse(home.lines.contains { line in
            switch line {
            case .noEvents, .noEventsUntil: true
            default: false
            }
        }, "\(home.lines)")
    }

    /// The iPhone is still full at the start that says it: the entry is in memory alone, and the owner reads it. What is lost after that, or nothing more, and Malinois is
    /// closed. The next start says it anew, since that entry was never saved. Red: it came back under the same number and counted as read, the later loss with it.
    func testAnEntryThatWasReadAndNeverSavedSaysNothingOfWhatIsLostLater() throws {
        for isMoreLost in [true, false] {
            let switches = EventStore.SwitchesForTesting()
            switches.logSaveFails = true
            switches.journalOpenFails = true
            let (phone, folder) = try Item290ArmedRig.launch(after: try aNight(.afterTheArm), switches: switches)
            let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == kind })
            phone.store.markAllSeen(opening: true)
            phone.store.markAllSeen()
            XCTAssertTrue(phone.store.hasBeenSeen(entry.id) && !phone.store.seenMarkIsUnsaved, "read, and that is noted - a control")
            var lost = [entry.id]
            if isMoreLost {
                phone.engine.beginArming()
                phone.engine.confirmGuidedAccessAndStartGrace()
                XCTAssertEqual(phone.engine.state, .arming, "the countdown runs - a control")
                phone.engine.cancelArming()
                lost.append(try XCTUnwrap(phone.store.events.first { $0.stateChange == "armingCancelled" }, "the later loss - a control").id)
            }
            phone.store.drainIOForTesting()
            let left = Item290Stop.now(after: "read, and closed", in: folder)
            XCTAssertEqual(phone.store.unsaved.ofThisRun.filter(lost.contains), lost, "none could be saved - a control")
            XCTAssertFalse(left.records.contains { lost.contains($0.id) }, "nor is one on the storage - a control")
            let (again, second) = try Item290ArmedRig.launch(after: left)
            XCTAssertEqual(homeSays(again), [.eventsNotSaved], "more lost: \(isMoreLost)")
            again.store.markAllSeen()
            again.store.drainIOForTesting()
            XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Stop.files(in: second).isEmpty && Item290Mark.saved()[.unsaved] == nil }, timeout: 3))
            let (third, _) = try Item290ArmedRig.launch(after: .now(after: "saved, and read", in: second))
            XCTAssertEqual(homeSays(third), [], "once it is saved and read, it is said")
        }
    }

    /// Opening the log takes Home's line away, and the entry stays in the log.
    func testOpeningTheLogTakesTheLineAwayAndNotTheEntry() throws {
        let (phone, _) = try Item290ArmedRig.launch(after: try aNight(.afterTheArm))
        phone.store.markAllSeen(opening: true)
        XCTAssertEqual(homeSays(phone), [])
        XCTAssertTrue(phone.store.events.contains { $0.stateChange == kind })
    }

    /// The iPhone is still full at the next start: it says so in that run, and the one after it writes the entry, under the same number. That number is the file's
    /// session's; where the iPhone was full before the arm there is no file, and the note alone has it.
    func testAnEntryThatCannotBeSavedIsWrittenByTheNextStart() throws {
        for full in [Full.afterTheArm, .beforeTheArm] {
            let night = try aNight(full), switches = EventStore.SwitchesForTesting()
            XCTAssertEqual(Array(night.files.keys), full == .afterTheArm ? ["entries-missing.json"] : [], "a control")
            switches.logSaveFails = true
            switches.journalOpenFails = true
            let (phone, folder) = try Item290ArmedRig.launch(after: night, switches: switches)
            XCTAssertEqual(homeSays(phone), [.eventsNotSaved])
            let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == kind }?.id)
            phone.store.drainIOForTesting()
            let left = Item290Stop.now(after: "still full", in: folder)
            XCTAssertEqual(left.files, night.files, "until the entry is saved")
            let found = try Item290ArmedRig.openedAgain(after: left)
            XCTAssertEqual(found.written.map(\.id), [entry], "full \(full)")
            XCTAssertEqual(found.says, kind)
        }
    }

    /// The entry is written, and its line saved, though the log is not. Then the iPhone is full again, and one more record is lost, on a disarmed phone. The next
    /// start says that by an entry of its own. Red: the first entry stood for it, and nothing was said.
    func testWhatIsLostAfterTheWordHasAWordOfItsOwn() throws {
        for full in [Full.afterTheArm, .beforeTheArm] {
            let switches = EventStore.SwitchesForTesting()
            switches.logSaveFails = true
            let (phone, folder) = try Item290ArmedRig.launch(after: try aNight(full), switches: switches)
            XCTAssertEqual(phone.store.events.filter { $0.stateChange == kind }.count, 1, "a control")
            XCTAssertNil(Item290Mark.saved()[.unsaved], "said, with its line - full \(full)")
            switches.journalOpenFails = true
            phone.engine.logStateChange("pinChanged")
            phone.store.drainIOForTesting()
            let found = try Item290ArmedRig.openedAgain(after: .now(after: "one more is lost", in: folder))
            XCTAssertEqual(found.says, kind, "full \(full)")
            XCTAssertEqual(found.events.filter { $0.stateChange == kind }.count, 2, "full \(full)")
        }
    }

    /// A stop that could not be saved is told by itself, from the settings: it is no entry that is missing.
    func testAStopThatWaitsIsNotSaidToBeMissing() throws {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        let armed = Item290Stop.now(after: "armed", in: try folder())
        phone.engine.disarm()
        let switches = EventStore.SwitchesForTesting()
        let (next, folder) = try Item290ArmedRig.launch(after: armed, switches: switches, unlocked: false)
        next.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        next.engine.handleScenePhase(true)
        next.store.drainIOForTesting()
        let left = Item290Stop.now(after: "a start on a full iPhone", in: folder)
        XCTAssertNotNil(left.marks[.unsaved], "its number is noted as well - a control")
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: left).says, "a stop of its session (closed), re-arm owed")
    }

    // MARK: - Saved after all

    /// Only the line fails, and the log is saved: nothing is missing and nothing is said. Where Malinois is closed in the moment before the file has gone, its name
    /// still speaks, once: the note beside it could be an older one, so nobody can say that nothing is missing.
    func testWhatTheLogHasIsNotSaidToBeMissing() throws {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches))
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        switches.journalOpenFails = true
        switches.writeDelay = 0.3
        try Data().write(to: try folder().appendingPathComponent(Item290Stop.journalName))
        phone.engine.disarm()
        let noted = Item290Mark.saved()
        XCTAssertNotNil(noted[.unsaved], "until the save lands - a control")
        XCTAssertEqual(Array(Item290Stop.files(in: try folder()).keys), ["entries-missing.json"], "a control")
        let files = Item290Stop.files(in: try folder())
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.unsaved] == nil }, timeout: 3))
        XCTAssertEqual(Item290Stop.files(in: try folder()), [:], "the renamed file goes with the note")
        phone.store.drainIOForTesting()
        let saved = Item290Stop.now(after: "saved", in: try folder())
        XCTAssertEqual(try Item290ArmedRig.openedAgain(after: saved).says, "no record")
        let before = Item290Stop(after: "saved, the note still there", marks: noted, journal: saved.journal, log: saved.log, files: files)
        let (again, folder) = try Item290ArmedRig.launch(after: before)
        XCTAssertEqual(again.store.events.filter { $0.stateChange == kind }.count, 1)
        XCTAssertFalse(again.store.events.contains { $0.interrupted == true })
        XCTAssertNil(Item290Mark.saved()[.unsaved])
        XCTAssertEqual(Item290Stop.files(in: folder), [:])
    }

    /// Only the line fails, and the log is saved. Until that save is pushed through to the storage, a power cut can bring the old log back, without the trip.
    /// So what says that
    /// something may be missing stays until then: the note, the file's name, and Home's warning. Red: all three went with the save, and a restart at that
    /// moment left a calm Home over a lost event.
    func testTheNoteStaysUntilTheSavedLogIsPushedThrough() throws {
        let (phone, folder, switches) = try armedWithNoLines()
        switches.fullSyncFails = true
        let trip = phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        phone.store.drainIOForTesting()
        Item290ArmedRig.pump(until: { false }, timeout: 0.5)
        XCTAssertTrue(Item290Stop.now(after: "", in: folder).records.contains { $0.id == trip.id }, "saved - a control")
        XCTAssertNotNil(Item290Mark.saved()[.unsaved])
        XCTAssertEqual(Array(Item290Stop.files(in: folder).keys), ["live-entries-missing.json"])
        XCTAssertTrue(phone.store.journalDegraded)
        switches.fullSyncFails = false
        phone.store.flush()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.unsaved] == nil }, timeout: 3), "with the next save")
        XCTAssertEqual(Array(Item290Stop.files(in: folder).keys), ["live-session.json"])
        phone.engine.disarm()
        phone.store.drainIOForTesting()
    }

    /// The same on a locked iPhone, which lets nobody open the saved log again: the save itself has pushed it through, so what says that something may be missing goes at
    /// once. Red: it stayed until the first save after the unlock, over a log that has everything.
    func testTheNoteGoesThoughTheSavedLogCannotBeOpenedAgain() throws {
        let (phone, folder, switches) = try armedWithNoLines(), log = folder.appendingPathComponent(Item290Stop.logName)
        switches.checkpointObserver = { _, _, _ in try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path) }
        phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        XCTAssertNotNil(Item290Mark.saved()[.unsaved], "it has no line - a control")
        phone.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.unsaved] == nil }, timeout: 3))
        XCTAssertNil(try? Data(contentsOf: log), "it can't be opened - a control")
        switches.checkpointObserver = nil
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        phone.engine.disarm()
        phone.store.drainIOForTesting()
    }

    /// An armed phone whose journal takes no line.
    private func armedWithNoLines() throws -> (phone: Item290ArmedPhone, folder: URL, switches: EventStore.SwitchesForTesting) {
        let switches = EventStore.SwitchesForTesting()
        let (phone, folder) = try Item290ArmedRig.launch(after: Item290Stop(after: "nothing", marks: [:], journal: nil, log: nil), held: false, switches: switches, grace: 0)
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        let journal = folder.appendingPathComponent(Item290Stop.journalName)
        if !FileManager.default.fileExists(atPath: journal.path) { try Data().write(to: journal) }
        switches.journalOpenFails = true
        return (phone, folder, switches)
    }

    /// An iPhone that never pushes a folder through to the storage: the log's own push is enough, and what says that something may be missing goes with it. Red: it stayed for
    /// good, over a log that has everything.
    func testAFolderThatIsNeverPushedThroughLeavesNoNote() throws {
        let (phone, _, switches) = try armedWithNoLines(), refused = OSAllocatedUnfairLock(initialState: 0)
        switches.saveStep = { file, step in
            guard file == Item290Stop.logName, step == .flushTheFolder else { return }
            refused.withLock { $0 += 1 }
            throw CocoaError(.fileWriteUnknown)
        }
        phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        XCTAssertNotNil(Item290Mark.saved()[.unsaved], "it has no line - a control")
        phone.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { Item290Mark.saved()[.unsaved] == nil }, timeout: 3))
        XCTAssertGreaterThan(refused.withLock { $0 }, 0, "the folder's push was refused - a control")
        switches.saveStep = nil
        phone.engine.disarm()
        phone.store.drainIOForTesting()
    }

    /// There is room again for the short lines and not for the log: each missed line is written with the next record, at the five-minute check and at the return
    /// to the screen, as its record is by then. The next start has the events, though the log was never saved. Red: they are lost.
    func testAMissedLineIsTriedAgain() throws {
        let tries: [(String, @MainActor (Item290ArmedPhone) -> Void)] = [
            ("the next record", { $0.engine.logStateChange("pinChanged") }),
            ("the five-minute check", { $0.engine.runArmedCheck() }),
            ("the return to the screen", { $0.engine.handleScenePhase(true) }),
        ]
        for (what, tryAgain) in tries {
            let switches = EventStore.SwitchesForTesting()
            let (phone, folder) = try Item290ArmedRig.launch(after: Item290Stop(after: "nothing", marks: [:], journal: nil, log: nil), held: false, switches: switches, grace: 0)
            Item290ArmedRig.arm(phone)
            phone.store.drainIOForTesting()
            try Item290ArmedRig.fillTheDisk(switches, in: folder)
            let trip = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]), second = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
            phone.store.add(trip)
            phone.store.add(second)
            phone.store.markOwnerAttributed([trip.id])   // a change since
            XCTAssertTrue(phone.store.journalDegraded, "a control")
            switches.journalOpenFails = false
            tryAgain(phone)
            phone.store.drainIOForTesting()
            let left = Item290Stop.now(after: what, in: folder)
            let lines = EventStore.journaledEvents(in: try XCTUnwrap(left.journal))
            XCTAssertEqual(lines.filter { $0.id == trip.id }.map(\.ownerAttributed), [true], "\(what): once, and as it is now")
            XCTAssertTrue(lines.contains { $0.id == second.id }, what)
            XCTAssertNil(left.marks[.unsaved], "\(what): nothing is missing any more")
            XCTAssertFalse(phone.store.journalDegraded, what)
            phone.engine.disarm()
        }
    }

    /// A round ends at the first line that fails again, and what is asked of the record that began it is that record's own line.
    func testARoundOfLinesEndsAtTheFirstThatFails() throws {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches))
        try Item290ArmedRig.fillTheDisk(switches, in: try folder())
        for _ in 0..<3 { phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])) }
        XCTAssertEqual(phone.store.unsaved.ofThisRun.count, 3)
        phone.store.tryMissedLinesAgain()
        XCTAssertEqual(phone.store.unsaved.ofThisRun.count, 3)
        XCTAssertTrue(phone.store.journalDegraded)
        switches.journalOpenFails = false
        var syncs = 0
        phone.store.journalSyncObserverForTesting = {   // room for the new record's line and one more
            syncs += 1
            if syncs == 2 { switches.journalOpenFails = true }
        }
        phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))
        phone.store.journalSyncObserverForTesting = nil
        XCTAssertEqual(phone.store.unsaved.ofThisRun.count, 2, "the oldest is written")
        XCTAssertFalse(phone.store.journalDegraded, "the new record's own line is there")
    }

    // MARK: - What was read, and Home's warning

    /// The very first start is on a full iPhone, so "nothing read yet" could not be saved. Then something happens, and Malinois is opened again: it is new. Red: with
    /// no mark at all the whole log counted as read.
    func testAnEventAfterAFirstStartOnAFullIPhoneIsNew() throws {
        let first = EventStore()
        first.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        first.drainIOForTesting()
        try FileManager.default.removeItem(at: try folder().appendingPathComponent(EventStore.seenFileName))
        XCTAssertEqual(EventStore().newRecordCount, 1)
    }

    /// Home's "Recent events may not survive a crash" goes once the log is saved again. Where the log is saved each time and only the lines fail, it stays.
    /// Red: it stayed until the next event.
    func testTheWarningOfRecentEventsGoesWithTheNextSave() throws {
        let switches = EventStore.SwitchesForTesting()
        let store = EventStore(switchesForTesting: switches)
        try Item290ArmedRig.fillTheDisk(switches, in: try folder())
        store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        XCTAssertTrue(Item290ArmedRig.pump(until: { store.persistDegraded }, timeout: 3))
        XCTAssertTrue(store.journalDegraded)
        Item290ArmedRig.makeRoomForTheLog(switches)
        store.tryAFailedSaveAgain()
        XCTAssertTrue(Item290ArmedRig.pump(until: { !store.persistDegraded && !store.journalDegraded }, timeout: 3))
        store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))   // its line fails, the save works
        store.drainIOForTesting()
        Item290ArmedRig.pump(until: { store.unsaved.ofThisRun.isEmpty }, timeout: 3)
        XCTAssertTrue(store.journalDegraded, "the lines fail still")
    }
}
