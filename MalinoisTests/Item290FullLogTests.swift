//
//  Item290FullLogTests.swift
//  MalinoisTests
//
//  BACKLOG 290, stage 5: what a full log may take before its owner has seen it (full-211 and full-183 of 1.17's reviews; ADR 0114).
//  A record that the right PIN marked, whose photo may be of somebody else who knew it, goes no sooner than another (since 1.18; 1.17 let it go
//  first once it was seen); and the first ten wrong-PIN entries nobody has seen stay until they are. Through a real store at the real limits.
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

    /// Somebody who knew the PIN disarmed the phone, and the photo of them has the right PIN's mark. The log is full, somebody with the PIN has opened it, and
    /// the phone is tripped again. Red: that photo was the first thing to go.
    func testARecordWithTheRightPINsMarkGoesNoSoonerThanAnother() throws {
        let older = (0..<EventStore.maxIncidentEvents).map { incident($0) }
        let store = try store(oldestFirst: older)
        let theirs = incident(1_000, owner: true)
        store.add(theirs)
        for n in 0..<20 { store.add(incident(2_000 + n)) }
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "a full log - a control")
        XCTAssertTrue(isThere(theirs, in: store), "nobody has seen it: it stays")
        store.markAllSeen()
        let last = incident(3_000)
        store.add(last)
        XCTAssertTrue(isThere(theirs, in: store), "nor does it go first once it is seen")
        XCTAssertEqual((20...22).map { isThere(older[$0], in: store) }, [false, false, true], "the oldest did")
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

    /// Fifty events have the places of an armed session's first ones, and then somebody tries the PIN on the armed screen, twelve times. Each is an event of its own.
    /// They go on for hours, too slowly for a flood. The first ten of the wrong PINs stay until the log has been opened, beside the ten on the other pads, and other
    /// devices' take none of their places. Red: they went with the oldest, and nothing said that somebody had tried the PIN.
    func testTheFirstTenWrongPINsOnTheArmedScreenStay() throws {
        let store = try store(oldestFirst: []), session = UUID().uuidString
        store.armedSessionForNewEvents = { session }
        func add(_ n: Int, wrongPIN: Bool = false, from device: String? = nil) -> Event {
            var event = incident(n)
            (event.armedSession, event.sourceDevice) = (device == nil ? session : nil, device)
            if wrongPIN { (event.triggeredSensors, event.wrongPINCount) = ([], 1) }
            store.add(event)
            return event
        }
        for n in 0..<50 { _ = add(n) }
        for n in 0..<12 { _ = add(50 + n, wrongPIN: true, from: "iPad") }
        let onHome = (0..<10).map { entry(WrongPINPad.log.kind, 80 + $0) }
        onHome.forEach { store.add($0) }
        let wrong = (0..<12).map { add(100 + $0, wrongPIN: true) }
        for n in 0..<460 { _ = add(1_000 + n) }
        XCTAssertEqual(store.events.filter { !$0.isStateChange && !$0.isMirrored }.count, EventStore.maxIncidentEvents, "a full log - a control")
        XCTAssertEqual(wrong.map { isThere($0, in: store) }, Array(repeating: true, count: 10) + [false, false])
        XCTAssertEqual(onHome.filter { isThere($0, in: store) }.count, 10, "and none of the others' places is taken")
        store.markAllSeen()
        store.armedSessionForNewEvents = { UUID().uuidString }
        for n in 0..<500 { store.add(incident(5_000 + n)) }
        XCTAssertEqual(wrong.filter { isThere($0, in: store) }.count, 0, "seen, they go in their turn")
    }

    /// A start brings back what the journal has and the log has not, and trims the log before it is on screen. What has been read is known by then: 500 old
    /// events that were read and never uploaded, and three of last night that iCloud has. Red: two of the three went, since iCloud has them.
    func testAStartKnowsWhatHasBeenReadBeforeItTrims() throws {
        let rows = (0..<EventStore.maxIncidentEvents).map { n -> Event in
            var old = incident(n)
            old.cloudSyncState = .localOnly
            return old
        }
        try store(oldestFirst: rows).drainIOForTesting()
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let brought = (0..<3).map { incident(1_000 + $0) }
        let lines = try brought.map { try XCTUnwrap(EventStore.journalLine(for: $0), "its line") }
        try Data(lines.joined()).write(to: folder.appendingPathComponent(Item290Stop.journalName))
        let next = EventStore()
        XCTAssertEqual(next.events.count, EventStore.maxIncidentEvents, "a full log - a control")
        XCTAssertEqual(brought.map { isThere($0, in: next) }, [true, true, true], "last night's")
        XCTAssertEqual(rows.prefix(4).map { isThere($0, in: next) }, [false, false, false, true], "the three oldest went")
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
