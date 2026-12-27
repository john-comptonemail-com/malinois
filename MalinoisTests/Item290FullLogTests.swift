//
//  Item290FullLogTests.swift
//  MalinoisTests
//
//  BACKLOG 290, stage 5: what a full log may take before its owner has seen it (full-211 and full-183 of 1.17's reviews; ADR 0114).
//  A record marked "You (disarm)", whose photo may be of somebody else who knew the PIN, no longer goes first while nobody has
//  seen it; and the first ten wrong-PIN entries nobody has seen stay. Seen, both go as before. Through a real store at the real
//  limits. Red at that commit.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290FullLogTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290FullLog")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func incident(_ n: Int, owner: Bool = false) -> Event {
        let time = Date(timeIntervalSinceNow: TimeInterval(n) - 100_000)
        return Event(startDate: time, endDate: time, triggeredSensors: [.touch], cloudSyncState: .synced, ownerAttributed: owner ? true : nil)
    }

    private func entry(_ kind: String, _ n: Int) -> Event {
        let time = Date(timeIntervalSinceNow: TimeInterval(n) - 100_000)
        return Event(startDate: time, endDate: time, triggeredSensors: [], cloudSyncState: .synced, stateChange: kind)
    }

    /// The log an earlier start left, `oldestFirst`, all of it seen, read by a new store.
    private func store(oldestFirst rows: [Event]) throws -> EventStore {
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(rows.reversed())).write(to: folder.appendingPathComponent("events.json"))
        let store = EventStore()
        store.markAllSeen()
        XCTAssertEqual(store.events.count, rows.count, "read whole - a control")
        return store
    }

    private func isThere(_ record: Event, in store: EventStore) -> Bool { store.events.contains { $0.id == record.id } }

    /// Somebody who knew the PIN disarmed the phone, and their photo is marked as the owner's. The log is full, and the owner comes back
    /// and trips the phone. Red: that photo was the first thing to go, before anybody had seen it.
    func testARecordMarkedAsYoursDoesNotGoFirstWhileNobodyHasSeenIt() throws {
        let store = try store(oldestFirst: (0..<EventStore.maxIncidentEvents).map { incident($0) })
        let theirs = incident(1_000, owner: true)
        store.add(theirs)
        for n in 0..<20 { store.add(incident(2_000 + n)) }
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "a full log - a control")
        XCTAssertTrue(isThere(theirs, in: store), "nobody has seen it: it stays")
        store.markAllSeen()
        let last = incident(3_000)
        store.add(last)
        XCTAssertFalse(isThere(theirs, in: store), "seen, it goes first, as before")
        XCTAssertTrue(isThere(last, in: store))
    }

    /// Somebody tries PINs on Home, and then fills the log with countdowns they start and close. Red: the wrong PINs were gone, and the
    /// owner found a hundred odd entries and no word of them. The first ten stay, so that nobody can push the true ones out with
    /// others like them, and what is kept stays far below the limit.
    func testTheFirstTenWrongPINsNobodyHasSeenStay() throws {
        let store = try store(oldestFirst: (0..<EventStore.maxAuditEvents).map { entry("armingCancelled", $0) })
        let wrong = (0..<14).map { entry(WrongPINPad.allCases[$0 % WrongPINPad.allCases.count].kind, 1_000 + $0) }
        for record in wrong { store.add(record) }
        let others = (0..<150).map { entry("armingInterrupted", 2_000 + $0) }
        for record in others { store.add(record) }
        XCTAssertEqual(store.events.count, EventStore.maxAuditEvents, "a full log - a control")
        XCTAssertEqual(wrong.map { isThere($0, in: store) }, Array(repeating: true, count: 10) + Array(repeating: false, count: 4))
        store.markAllSeen()
        for n in 0..<EventStore.maxAuditEvents { store.add(entry("armingInterrupted", 5_000 + n)) }
        XCTAssertEqual(wrong.filter { isThere($0, in: store) }.count, 0, "seen, they go in their turn")
    }

    /// A start brings back what the journal has and the log has not, and trims the log before it is on screen. What has been seen is known by
    /// then, so a record marked "You (disarm)" that was seen goes first there too. Red: it stayed, and other evidence went.
    func testAStartKnowsWhatHasBeenSeenBeforeItTrims() throws {
        let theirs = incident(400, owner: true)
        let rows = (0..<EventStore.maxIncidentEvents).map { $0 == 400 ? theirs : incident($0) }
        try store(oldestFirst: rows).drainIOForTesting()
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let brought = (0..<3).map { incident(1_000 + $0) }
        let lines = try brought.map { try XCTUnwrap(EventStore.journalLine(for: $0), "its line") }
        try Data(lines.joined()).write(to: folder.appendingPathComponent(Item290Stop.journalName))
        let next = EventStore()
        XCTAssertEqual(brought.map { isThere($0, in: next) }, [true, true, true], "brought back - a control")
        XCTAssertEqual(next.events.count, EventStore.maxIncidentEvents, "a full log - a control")
        XCTAssertFalse(isThere(theirs, in: next), "seen, it goes first")
        XCTAssertEqual(rows.prefix(3).map { isThere($0, in: next) }, [false, false, true], "and two others, not three")
        next.drainIOForTesting()
    }

    /// Another device's wrong PINs keep to the places of the other devices, as before (a guard).
    func testAnotherDevicesWrongPINsTakeNoneOfThePlaces() {
        let events = (0..<30).map { n -> Event in
            var copy = entry(WrongPINPad.log.kind, n)
            copy.sourceDevice = "iPad"
            return copy
        }
        XCTAssertEqual(EventStore.unseenPins(events.reversed(), seen: []), [])
    }
}
