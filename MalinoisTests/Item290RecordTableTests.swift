//
//  Item290RecordTableTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.17's event log page, stage 1 (ruled 2026-12-21; docs/design/1.17/event-log.md, Appendix B): one table
//  of what Malinois saves, sends, signs, shows and decides for every kind of entry, so that a change to one cannot move another
//  unseen. The table is `RecordTable.json`, made once by running this code and kept. A change on purpose changes the file, and the
//  file's difference shows everything it changed. How to make it: docs/design/1.17/event-log/table.md.
//
//  Until the table is made, the two comparisons and the check of its reasons fail and say so.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290RecordTableTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Table")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let notMade = "the table has not been made yet: docs/design/1.17/event-log/table.md says how"

    // MARK: - The comparison

    /// Every record's answers, as kept.
    func testEveryRecordIsSavedSentSignedShownAndDecidedAsTheTableHasIt() throws {
        let kept = try RecordTable.kept(in: Bundle(for: Self.self))
        let made = try RecordTable.made()
        try report(RecordTable.differences(kept: kept.rows, now: made), kept: kept) { $0.rows = RecordTable.withItsReasons(made, from: kept.rows) }
    }

    /// The four answers that a whole store or an armed phone gives, for the mixes, as kept.
    func testTheStoreAndTheEngineDecideAsTheTableHasIt() async throws {
        let kept = try RecordTable.kept(in: Bundle(for: Self.self))
        let made = try await RecordTable.askedByRunning()
        try report(RecordTable.differences(kept: kept.byRunning, now: made), kept: kept) {
            $0.byRunning = RecordTable.withItsReasons(made, from: kept.byRunning)
        }
    }

    /// Fails with each difference, and leaves the table as this code makes it beside the test's result and in the Simulator's temporary
    /// folder, to be compared and, if the change is meant, kept.
    private func report(_ differences: [String], kept: RecordTable.Kept, file: StaticString = #filePath, line: UInt = #line,
                        _ change: (inout RecordTable.Kept) -> Void) throws {
        XCTAssertFalse(kept.madeFrom.isEmpty, Self.notMade, file: file, line: line)
        guard !differences.isEmpty else { return }
        var now = kept
        change(&now)
        let data = try RecordTable.text(of: now)
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("RecordTable-\(name.filter(\.isLetter)).json")
        try data.write(to: place)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = place.lastPathComponent
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail("\(differences.count) answers differ from the table. The first: \(differences.prefix(20).joined(separator: " | ")). "
                + "The table as it is now: \(place.path)", file: file, line: line)
    }

    // MARK: - What the table covers

    /// Guard: every kind that the app lists somewhere is in the table: a setting's change, a PIN pad, an outage's end and a stop of
    /// Vision's. The kinds it lists nowhere are spelled out in `TableRecords.fixed`; stage 2 gives them one list.
    func testEveryKindTheAppListsIsInTheTable() {
        let kinds = Set((TableRecords.fixedKinds + TableRecords.families).compactMap(\.event.stateChange))
        XCTAssertEqual(Event.protectionChangeKinds.subtracting(kinds), [], "the settings' changes")
        XCTAssertEqual(Set(WrongPINPad.allCases.map(\.kind)).subtracting(kinds), [], "the PIN pads")
        XCTAssertEqual(Set(Event.OutageEnd.allCases.map { Event.outageEndKind($0, seconds: 95) }).subtracting(kinds), [], "the outages' ends")
        XCTAssertEqual(Set(InterruptionCause.allCases.map(\.rawValue)), Set(TableRecords.causes), "the interruptions' causes")
        XCTAssertEqual(Set(TableRecords.fixed).count, TableRecords.fixed.count, "each fixed kind once")
        for kind in kinds { XCTAssertFalse(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: kind)
            .sensorSummary.contains("does not recognize"), "a kind this version knows: \(kind)") }
        for kind in TableRecords.refused { XCTAssertTrue(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: kind)
            .sensorSummary.contains("does not recognize"), "a kind no version writes: \(kind)") }
    }

    /// Guard: every stored field of a record is in one of the records whose fields are changed one at a time, so a new field cannot
    /// join the log without a place in the table.
    func testEveryStoredFieldIsInTheTable() throws {
        let covered = try Set(TableRecords.withEveryField.flatMap { try RecordTable.object(of: $0.event).keys })
        let fields = Set(Mirror(reflecting: TableRecords.made()).children.compactMap(\.label))
        XCTAssertEqual(fields.subtracting(covered), [], "fields the table does not change")
        XCTAssertGreaterThanOrEqual(fields.count, 43, "the fields are read")
    }

    /// Guard: the table does not depend on when, where or on whose phone it is made: made twice, and in another time zone, under another
    /// device's name, it is the same.
    func testTheTableIsTheSameWhereverItIsMade() throws {
        let made = try RecordTable.made()
        let (zone, name, identifier) = (NSTimeZone.default, DeviceInfo.name, DeviceIdentity.overrideForTesting)
        defer {
            NSTimeZone.default = zone
            DeviceInfo.name = name
            DeviceIdentity.overrideForTesting = identifier
        }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Pacific/Auckland"))
        DeviceInfo.name = "Somebody's iPhone"
        DeviceIdentity.overrideForTesting = UUID()
        XCTAssertEqual(RecordTable.differences(kept: made, now: try RecordTable.made()), [])
        XCTAssertGreaterThan(made.count, 500, "the rows are made")
    }

    // MARK: - The comparison itself, and the reasons

    /// Guard: one answer changed, a record gone and a record added are each named.
    func testADifferenceIsNamed() {
        let kept = ["trip": RecordTable.Row(cells: ["words": "Touch", "icon": "camera"]), "flood": RecordTable.Row(cells: ["words": "Touch"]),
                    "flood > copy": RecordTable.Row(base: "flood", cells: ["icon": "lock"])]
        var now = kept
        XCTAssertEqual(RecordTable.differences(kept: kept, now: now), [])
        now["trip"]?.cells["words"] = "Signal loss"
        now["flood"] = nil
        now["flood > copy"]?.cells = [:]
        now["resumed"] = RecordTable.Row(cells: [:])
        XCTAssertEqual(RecordTable.differences(kept: kept, now: now),
                       ["flood: in the table, and not made any more", "flood > copy, icon: kept lock, now (as flood)",
                        "resumed: a record the table does not have", "trip, words: kept Touch, now Signal loss"])
    }

    /// Where 1.17 answers otherwise than 1.16 on purpose, the row has 1.16's answer and the reason.
    func testEveryRowThatDiffersFrom116SaysWhy() throws {
        let kept = try RecordTable.kept(in: Bundle(for: Self.self))
        XCTAssertFalse(kept.madeFrom.isEmpty, Self.notMade)
        for (name, row) in kept.rows.merging(kept.byRunning, uniquingKeysWith: { row, _ in row }) {
            XCTAssertEqual(row.in116?.isEmpty ?? true, row.why?.isEmpty ?? true, "\(name): 1.16's answers and the reason come together")
            for (question, answer) in row.in116 ?? [:] {
                XCTAssertNotEqual(row.cells[question], answer, "\(name), \(question): 1.16 answered the same")
            }
        }
    }
}
