//
//  Item290DamagedLogTests.swift
//  MalinoisTests
//
//  An event log with damaged bytes (ADR 0078). The reader of a set-aside log goes on behind the damage, at the next record's beginning: until 1.18 one
//  damaged quotation mark could hide every record after it, and the screen spoke of "1 unreadable". And a file that can't be read is read once more
//  before it is called damaged. Written before the change, red at that commit unless marked a guard.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290DamagedLogTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290DamagedLog")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The reader goes on

    /// Five records, a quotation mark of the second gone: the four others are read. Red: the first alone, and "1 unreadable" for all the rest.
    func testADamagedQuotationMarkCostsItsRecordAlone() throws {
        let log = log(5)
        let reading = SetAsideLog.reading(try damaged(log, 1) { $0.replacing("\"startDate\":", with: "startDate\":", maxReplacements: 1) })
        XCTAssertEqual(reading.records.map(\.id), log.map(\.id).leavingOut(1))
        XCTAssertEqual(reading.unreadable, 1)
    }

    /// Damage in the second and in the fourth: three are read, two parts are not.
    func testDamageInTwoPlacesCostsTwoRecords() throws {
        let log = log(5)
        var texts = try texts(of: log)
        for place in [1, 3] { texts[place] = texts[place].replacing("\"endDate\":", with: "\"endDate:", maxReplacements: 1) }
        let reading = SetAsideLog.reading(joined(texts))
        XCTAssertEqual(reading.records.map(\.id), [log[0].id, log[2].id, log[4].id])
        XCTAssertEqual(reading.unreadable, 2)
    }

    /// Whatever is damaged in one record, or between two, is one part that can't be read. And which records are lost with it.
    func testWhatEachKindOfDamageCosts() throws {
        let log = log(5)
        func text(_ change: (inout [String]) -> Void) throws -> Data {
            var texts = try texts(of: log)
            change(&texts)
            return joined(texts)
        }
        let whole = try XCTUnwrap(String(bytes: try text { _ in }, encoding: .utf8))
        func costs(_ what: String, _ data: Data, lost: [Int]) {
            let reading = SetAsideLog.reading(data)
            XCTAssertEqual(reading.records.map(\.id), log.enumerated().filter { !lost.contains($0.offset) }.map(\.element.id), what)
            XCTAssertEqual(reading.unreadable, 1, what)
        }
        costs("a closing brace is gone", try text { $0[1].removeLast() }, lost: [1])
        costs("an opening brace is gone", try text { $0[1].removeFirst() }, lost: [1])
        costs("a list's closing bracket is gone", try text { $0[1] = $0[1].replacing("\"motionTrace\":[]", with: "\"motionTrace\":[") }, lost: [1])
        costs("a quotation mark behind an object inside it is gone", try text { $0[1] = #"{"an":{"object":1},"# + $0[1].dropFirst(2) }, lost: [1])
        costs("a piece is zeros", try text { $0[1] = String(repeating: "\0", count: $0[1].utf8.count) }, lost: [1])
        costs("zeros up to the next one's beginning", Data(whole.replacing(try texts(of: log)[1] + ",", with: String(repeating: "\0", count: 60)).utf8), lost: [1])
        costs("a comma between two is another sign", Data(whole.replacing("},{", with: "};{", maxReplacements: 1).utf8), lost: [])
        costs("a comma between two is a colon", Data(whole.replacing("},{", with: "}:{", maxReplacements: 1).utf8), lost: [])
        costs("a comma between two is a list's end", Data(whole.replacing("},{", with: "}]{", maxReplacements: 1).utf8), lost: [])
        costs("the file's first sign is another", Data(("x" + whole.dropFirst()).utf8), lost: [])
        costs("the file's first sign is gone", Data(whole.dropFirst().utf8), lost: [])
        costs("no list at all", Data(#"{"a":{"b":1},"c":["d"]}"#.utf8), lost: [0, 1, 2, 3, 4])
        costs("the file's beginning is zeros", Data((String(repeating: "\0", count: 40) + whole.dropFirst(40)).utf8), lost: [0])
        costs("the file ends in the fourth", Data(whole.utf8.prefix(whole.utf8.count - (try texts(of: log)[4].utf8.count) - 20)), lost: [3, 4])
    }

    /// Every second of 40 records has lost its closing brace: the 20 others are read. Red: the first alone.
    func testDamageInEverySecondRecordCostsThoseAlone() throws {
        let log = log(40)
        let half = joined(try texts(of: log).enumerated().map { $0.offset.isMultiple(of: 2) ? $0.element : String($0.element.dropLast()) })
        let reading = SetAsideLog.reading(half)
        XCTAssertEqual(reading.records.map(\.id), log.enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element.id))
        XCTAssertEqual(reading.unreadable, 20)
    }

    /// A text that ends in ",{" looks like a record's beginning. In a whole record nobody looks for one; in a damaged one the false start is no record,
    /// so it costs nothing but a part too many, and the next record is read.
    func testATextThatLooksLikeABeginningCostsNoOtherRecord() throws {
        var log = log(4)
        for place in log.indices { log[place].sourceDevice = "Kim's },{" }
        XCTAssertEqual(SetAsideLog.reading(try JSONEncoder().encode(log)).records.map(\.id), log.map(\.id), "whole, every record is read")
        let reading = SetAsideLog.reading(try damaged(log, 1) { $0.replacing("\"startDate\":", with: "startDate\":", maxReplacements: 1) })
        XCTAssertEqual(reading.records.map(\.id), log.map(\.id).leavingOut(1))
        XCTAssertEqual(reading.unreadable, 2, "the damaged one, and what looks like a record in it")
    }

    /// A record that this build doesn't know, whole as JSON, is one part, and reading goes on after its end, whatever is inside it: a later build may keep
    /// a list of objects in a record. A guard.
    func testAWholeRecordOfALaterBuildIsOnePart() throws {
        var list = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(log(3))) as? [[String: Any]])
        let first = try XCTUnwrap(list[0]["id"] as? String), last = try XCTUnwrap(list[2]["id"] as? String)
        list[1]["cloudSyncState"] = "fromALaterBuild"
        list[1]["films"] = [["a": 1], ["b": 2], ["c": 3]]
        let reading = SetAsideLog.reading(try JSONSerialization.data(withJSONObject: list))
        XCTAssertEqual(reading.records.map(\.id.uuidString), [first, last])
        XCTAssertEqual(reading.unreadable, 1)
    }

    /// The same with nine objects in the list, more than the search for a record's end passes: the record's insides are looked at, and the list's end among them doesn't end
    /// the reading. Red: every record behind it was lost, though each was whole.
    func testALongListInARecordOfALaterBuildCostsNoOtherRecord() throws {
        var list = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(log(4))) as? [[String: Any]])
        let ids = try list.map { try XCTUnwrap($0["id"] as? String) }
        list[1]["films"] = (1...9).map { ["a": $0] }
        let reading = SetAsideLog.reading(try JSONSerialization.data(withJSONObject: list) + Data("x".utf8))
        XCTAssertEqual(reading.records.map(\.id.uuidString), ids.leavingOut(1))
        XCTAssertEqual(reading.unreadable, 12, "the record, its nine objects, their list's end, and what stands behind the log")
    }

    /// Files made to be slow, 1,000 braces that nothing closes: the searches for a record's end look at each byte about ten times at most. Without a bound each of them
    /// would go to the end of the file, and the saves wait for this reading. Added with the change, where the bound exists.
    func testAFileMadeToBeSlowIsReadWithinABound() {
        for piece in [#"{"id":,"#, #"{{"a":1}"#, #"{{"a":1},"#, #"{["#, #"{ "a":[1],"#, #"]{"a":["#] {
            let made = Data(("[" + String(repeating: piece, count: 1_000) + "]").utf8)
            SetAsideLog.bytesLookedAtForTesting = 0
            let reading = SetAsideLog.reading(made)
            XCTAssertEqual(reading.records, [], piece)
            XCTAssertGreaterThan(SetAsideLog.bytesLookedAtForTesting, 0, "a control: they are counted, \(piece)")
            XCTAssertLessThan(SetAsideLog.bytesLookedAtForTesting, made.count * 11, piece)
        }
    }

    // MARK: - A file is read once more before it is called damaged

    /// The phone is unlocked in the moment between a read that failed and the question whether it is locked: the file is whole, and read. Red: broken.
    func testAFileThatOpensAtTheUnlockIsReadOnceMore() throws {
        let file = try sealedFile()
        var asked = 0
        let reading = ProtectedFile.read(file, protectedDataAvailable: {
            asked += 1
            self.unseal(file)
            return true
        })
        XCTAssertEqual(reading, .bytes(Data("whole".utf8)))
        XCTAssertEqual(asked, 1, "read, and nothing more to ask")
    }

    /// It is locked again by the second question: the reading waits for the unlock. Red: broken, on the first answer.
    func testAFileThatIsSealedAgainWaits() throws {
        let file = try sealedFile()
        defer { unseal(file) }
        var answers = [true, false]
        XCTAssertEqual(ProtectedFile.read(file, protectedDataAvailable: { answers.removeFirst() }), .sealed)
        XCTAssertEqual(answers, [], "asked twice")
    }

    /// One that can't be read on an unlocked phone, twice, is broken, and one on a locked phone waits at the first answer. A guard.
    func testAFileThatCannotBeReadIsStillBrokenOrSealed() throws {
        let file = try sealedFile()
        defer { unseal(file) }
        XCTAssertEqual(ProtectedFile.read(file, protectedDataAvailable: { true }), .unreadable)
        XCTAssertEqual(ProtectedFile.read(file, protectedDataAvailable: { false }), .sealed)
    }

    /// The same at a start: the event log opens at the unlock in just that moment. It is read, and nothing is set aside. Red: a whole log was set aside, and the
    /// Event Log began empty.
    func testAWholeLogThatOpensAtTheUnlockIsNotSetAside() throws {
        let events = log(3), root = try XCTUnwrap(EventStore.rootOverrideForTesting), file = root.appendingPathComponent("events.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(events).write(to: file)
        seal(file)
        let store = EventStore(protectedDataAvailable: {
            self.unseal(file)
            return true
        })
        store.drainIOForTesting()
        XCTAssertEqual(store.events.map(\.id), events.map(\.id))
        XCTAssertFalse(store.logWasQuarantined)
        XCTAssertEqual(store.setAsideLogs, [])
    }

    /// A file whose bytes can't be read, as a locked phone's: the Simulator keeps no such lock, so its permissions stand in.
    private func sealedFile() throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting), file = root.appendingPathComponent("a-file")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("whole".utf8).write(to: file)
        seal(file)
        return file
    }

    private func seal(_ file: URL) { try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path) }
    private func unseal(_ file: URL) { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }

    // MARK: - The words

    /// The approved words of a set-aside log's screen where its readable records are back in the event log; the older ones stay for a log that an earlier version set aside.
    func testTheWordsOfALogWhoseRecordsAreBack() {
        XCTAssertEqual(SetAsideLogWords.explanationWhereItsRecordsAreBack, "This log couldn't be read as a whole, so Malinois set it aside and started a new one with "
            + "the records it could read. They are listed here, and marked while they are in your event log too. A badge shows whether a record was "
            + "backed up to iCloud when the log was set aside; Malinois doesn't check again.")
        XCTAssertNotEqual(SetAsideLogWords.explanation, SetAsideLogWords.explanationWhereItsRecordsAreBack)
    }

    // MARK: - Logs

    /// `count` records, the newest first.
    private func log(_ count: Int) -> [Event] {
        (0..<count).map { place in
            let at = Date(timeIntervalSince1970: 1_793_000_000 - Double(place) * 60)
            return Event(startDate: at, endDate: at.addingTimeInterval(1), triggeredSensors: [.motion], cloudSyncState: .localOnly)
        }
    }

    /// Each record's text, its parts always in the same order. The order is iOS's to choose otherwise, and on iOS 18 a record written twice can have two.
    private func texts(of log: [Event]) throws -> [String] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try log.map { try XCTUnwrap(String(bytes: try encoder.encode($0), encoding: .utf8)) }
    }

    private func joined(_ texts: [String]) -> Data { Data(("[" + texts.joined(separator: ",") + "]").utf8) }

    /// `log` as it is saved, with the record at `place` changed by `change`. It doesn't decode as a whole any more.
    private func damaged(_ log: [Event], _ place: Int, _ change: (String) -> String) throws -> Data {
        var texts = try texts(of: log)
        let before = texts[place]
        texts[place] = change(before)
        XCTAssertNotEqual(texts[place], before, "a control: it is damaged")
        let data = joined(texts)
        XCTAssertThrowsError(try StoredJSON.decode([Event].self, from: data), "a control: such a log is set aside")
        return data
    }
}

private extension Array {
    func leavingOut(_ place: Int) -> [Element] { enumerated().filter { $0.offset != place }.map(\.element) }
}
