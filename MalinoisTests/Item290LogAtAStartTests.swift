//
//  Item290LogAtAStartTests.swift
//  MalinoisTests
//
//  Three small ones of the event log. Another device's copy that comes before the log can be read is compared like any other, so what joined it is "New".
//  What was read is saved again where that failed. And a stop stands above its own session's entries, though the clock had been ahead (ADR 0100,
//  ADR 0140).
//

import XCTest
@testable import Malinois

@MainActor
final class Item290LogAtAStartTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290LogStart")
    }

    override func tearDown() {
        if let folder = EventStore.rootOverrideForTesting { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func folder() throws -> URL { try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder") }

    /// An event of another device's, `sensors` in it.
    private func copy(_ id: UUID, _ sensors: [SensorType], revision: Int) -> Event {
        var event = Event(id: id, startDate: Date(timeIntervalSinceNow: -60), endDate: Date(timeIntervalSinceNow: -50), triggeredSensors: sensors, cloudSyncState: .synced)
        event.sourceDevice = "iPad"
        event.cloudRevision = revision
        return event
    }

    // MARK: - A copy that comes before the log can be read

    /// The owner has read the other device's event. A tripwire joins it there, and the copy that says so arrives while the iPhone is locked since a restart. Once
    /// the log is read, the event is new again. Red: it stayed read.
    func testACopyThatComesBeforeTheLogIsReadIsNewAgain() throws {
        let id = UUID(), untouched = UUID()
        let before = EventStore()
        before.completeRestore()   // whose copies are history, whatever joined them
        before.mergeFromCloud([copy(id, [.motion], revision: 1), copy(untouched, [.motion], revision: 1)])
        before.markAllSeen()
        XCTAssertEqual(before.newRecordCount, 0, "read - a control")
        before.drainIOForTesting()
        let log = try folder().appendingPathComponent(Item290Stop.logName)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)
        let lock = LockState()
        let store = EventStore(protectedDataAvailable: { lock.unlocked })
        XCTAssertTrue(store.isWaitingForUnlock, "a control")
        store.mergeFromCloud([copy(id, [.motion, .touch], revision: 2), copy(untouched, [.motion], revision: 2)])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        lock.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        XCTAssertTrue(Item290ArmedRig.pump(until: { !store.isWaitingForUnlock }, timeout: 3))
        XCTAssertEqual(store.events.first { $0.id == id }?.triggeredSensors.count, 2, "the newer copy is there - a control")
        XCTAssertFalse(store.hasBeenSeen(id))
        XCTAssertTrue(store.hasBeenSeen(untouched), "one that nothing joined stays read")
        XCTAssertEqual(store.newRecordCount, 1)
    }

    // MARK: - What was read

    /// The mark of what was read can't be written as the log is opened. It is written at the next return to the screen or the five-minute check, and the next start
    /// counts nothing as new. Red: written once, and never asked.
    func testWhatWasReadIsSavedAgain() throws {
        let tries: [(String, @MainActor (Item290ArmedPhone) -> Void)] = [
            ("the return to the screen", { $0.engine.handleScenePhase(true) }),
            ("the five-minute check", { $0.engine.runArmedCheck() }),
        ]
        for (what, tryAgain) in tries {
            let (phone, own) = try Item290ArmedRig.launch(after: Item290Stop(after: "nothing", marks: [:], journal: nil, log: nil), held: false, grace: 0)
            if what == "the five-minute check" { Item290ArmedRig.arm(phone) }
            phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
            phone.store.drainIOForTesting()
            let seen = own.appendingPathComponent(EventStore.seenFileName)
            try? FileManager.default.removeItem(at: seen)
            try FileManager.default.createDirectory(at: seen, withIntermediateDirectories: false)   // no file can take a folder's place
            try Data().write(to: seen.appendingPathComponent("inside"))
            phone.store.markAllSeen(opening: true)
            XCTAssertTrue(phone.store.seenMarkIsUnsaved, "\(what) - a control")
            try FileManager.default.removeItem(at: seen)
            tryAgain(phone)
            XCTAssertFalse(phone.store.seenMarkIsUnsaved, what)
            let stored = try JSONDecoder().decode([UUID].self, from: Data(contentsOf: seen))
            XCTAssertEqual(Set(stored), phone.store.seenIDs, what)
            phone.engine.disarm()
        }
    }

    /// The log was opened, and the next start can read when, but not what was read: an entry from before that opening may have been read. So it is where neither can be
    /// read, since the number of openings is kept elsewhere. An entry since the opening is new. Red: it was not asked.
    func testAnOpeningIsKnownWhereWhatWasReadIsLost() throws {
        let entry = Date().addingTimeInterval(-60), folder = EventStore().openings
        XCTAssertFalse(folder.mayHaveBeenOpened(since: entry), "never opened - a control")
        func disarmed(_ at: Date) -> Event { Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: "disarmed") }
        let first = EventStore()
        first.add(disarmed(entry))
        first.markAllSeen(opening: true)
        first.markAllSeen()
        first.add(disarmed(Date().addingTimeInterval(1)))
        first.drainIOForTesting()
        XCTAssertEqual(HomeAfterDisarm(of: first, reArmNotice: false).lines, [.readTheLog], "one that nobody has read, with no arm in the log - a control")
        XCTAssertTrue(first.openings.mayHaveBeenOpened(since: entry), "in this run")
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try Data("damaged".utf8).write(to: root.appendingPathComponent(EventStore.seenFileName))
        let again = EventStore()
        XCTAssertEqual(again.seenIDs, [], "what was read is not known - a control")
        XCTAssertEqual(HomeAfterDisarm(of: again, reArmNotice: false).lines, [.readTheLog], "Home asks for the log")
        XCTAssertNil(HomeAfterDisarm(of: again, reArmNotice: false).disarms, "and says no number")
        XCTAssertTrue(again.openings.mayHaveBeenOpened(since: entry), "after a start")
        XCTAssertFalse(again.openings.mayHaveBeenOpened(since: Date().addingTimeInterval(60)), "an entry since")
        try Data("damaged".utf8).write(to: root.appendingPathComponent(LogOpenings.fileName))
        XCTAssertTrue(EventStore().openings.mayHaveBeenOpened(since: entry), "nor is the opening's time known")
    }

    /// One that was saved is not written at every check.
    func testWhatWasSavedIsNotWrittenAgain() throws {
        let store = EventStore()
        store.markAllSeen()
        let seen = try folder().appendingPathComponent(EventStore.seenFileName)
        try FileManager.default.removeItem(at: seen)
        store.trySeenMarkAgain()
        XCTAssertFalse(FileManager.default.fileExists(atPath: seen.path))
    }

    // MARK: - A stop's place in the log

    private func row(_ at: TimeInterval, session: String, kind: String? = nil, from device: String? = nil) -> Event {
        let time = Date(timeIntervalSince1970: 1_800_000_000 + at)
        var event = Event(startDate: time, endDate: time, triggeredSensors: kind == nil ? [.motion] : [], cloudSyncState: .pending, stateChange: kind)
        event.armedSession = session
        event.sourceDevice = device
        return event
    }

    private func stop(_ from: TimeInterval, _ to: TimeInterval, of session: String) -> Event {
        var event = Event(startDate: Date(timeIntervalSince1970: 1_800_000_000 + from), endDate: Date(timeIntervalSince1970: 1_800_000_000 + to),
                          triggeredSensors: [], cloudSyncState: .pending, interrupted: true, interruptionCause: InterruptionCause.rebooted.rawValue)
        event.armedSession = session
        return event
    }

    /// One row far down is dated ahead, from a day when the clock was. The stop stands where it belongs, among the newest. Red: below that row, with the oldest.
    func testARowDatedAheadMovesNoStop() {
        let session = UUID().uuidString, old = UUID().uuidString
        let log = [row(900, session: Event.noArmedSession, kind: "pinChanged"), row(500, session: session), row(400, session: session, kind: "armed"),
                   row(300, session: old), row(90_000, session: old), row(200, session: old)]
        let stop = stop(500, 800, of: session)
        XCTAssertEqual(EventStore.place(of: stop, in: log), 1, "above its session, below what came after")
        let store = EventStore()
        for event in log.reversed() { store.add(event) }
        store.add(stop, placedByItsTime: true)
        XCTAssertEqual(store.events.map(\.id), [log[0].id, stop.id] + log.dropFirst().map(\.id))
        XCTAssertEqual(EventStore.merged(local: log, incoming: [stop]).map(\.id), store.events.map(\.id), "and as the journal's recovery places it")
    }

    /// The clock was ahead during the session itself, and right again after the restart: the stop is dated now, before every entry of its session, and stands above
    /// them all the same. Red: below them, and below whatever is older.
    func testAStopStandsAboveItsOwnSessionWhateverTheClockSaid() {
        let session = UUID().uuidString
        let log = [row(86_500, session: session), row(86_400, session: session, kind: "armed"), row(100, session: Event.noArmedSession)]
        XCTAssertEqual(EventStore.place(of: stop(500, 800, of: session), in: log), 0)
    }

    /// A stop that names no session, as before 1.14, or that ended none, has none whose entries it could stand above: its time alone gives its place, also among rows that
    /// name none either. Red: they counted as one session, and it stood on top of everything.
    func testAStopWithoutASessionIsPlacedByItsTimeAlone() {
        for name in [nil, Event.noArmedSession] {
            var log = [row(900, session: "a"), row(500, session: "a"), row(100, session: "a")], nameless = stop(400, 800, of: "a")
            for at in log.indices { log[at].armedSession = name }
            nameless.armedSession = name
            XCTAssertEqual(EventStore.place(of: nameless, in: log), 2, name ?? "no name")
        }
    }

    /// The other records that are placed by their time stand as before, below every row newer than they are (a guard).
    func testOthersStandBelowEveryNewerRow() {
        let log = [row(500, session: "a"), row(300, session: "a"), row(90_000, session: "a"), row(200, session: "a")]
        XCTAssertEqual(EventStore.place(of: row(400, session: "b", from: "iPad"), in: log), 3)
        XCTAssertEqual(EventStore.place(of: row(100_000, session: "b", from: "iPad"), in: log), 0)
        var mirrored = stop(400, 800, of: "a")
        mirrored.sourceDevice = "iPad"
        XCTAssertEqual(EventStore.place(of: mirrored, in: log), 3, "another device's stop too")
        XCTAssertEqual(EventStore.place(of: stop(10, 20, of: "none of them"), in: log), 4)
    }
}
