//
//  Item276HostileValuesFuzzTests.swift
//  MalinoisTests
//
//  BACKLOG 276's feature 6, task C (item 270's #10; the owner's 5 (a), 2026-12-17): item 148's seeded fuzzers carried to
//  hostile values, across seventeen readers of stored or received data in the iPhone app, its alert extension and the
//  Apple Watch app's inbox (the development record names those left out): NaN, infinities and numbers out of range, negative and huge lengths, counts and times, and keys
//  written twice with values that disagree, in either order. Each test has a fixed seed, and a failure names it and the
//  input's number. A JSON text's keys are sorted before its change and the fixtures are fixed (f6c5), so the inputs are
//  the same on every run, but in three tests whose starting text changes from launch to launch (f6q2): the settings'
//  and the protection baseline's lists, written in the order a set gives them, and the verification record's own
//  installation ID. A failure in the settings' or the record's test also prints its input's bytes, which replay it. Every input must end without a trap and in the
//  outcome its reader promises: a line or a record dropped, a value bounded, nothing read, a file set aside, the iCloud
//  gate shut. Typed JSON decoding refuses the words NaN and Infinity outright, so for its readers the hostile numbers
//  that get through are the negative, huge and negative-zero ones; NaN and infinity reach the readers of defaults, user
//  infos and CloudKit records, which carry real numbers. Test-only: it records what each reader does today.
//

import CloudKit
import CryptoKit
import UserNotifications
import XCTest
@testable import Malinois

/// The first few misses of a fuzz run, each with its seed and input number, as item 148's fuzzers report them.
private struct Misses {
    let seed: UInt64
    /// The input's bytes, set by a test whose starting text changes from launch to launch: a miss prints them, so it
    /// replays in any launch (f6q2).
    var bytes: Data?
    private(set) var messages: [String] = []
    private(set) var count = 0

    mutating func check(_ holds: Bool, _ input: Int, _ what: @autoclosure () -> String) {
        guard !holds else { return }
        count += 1
        guard messages.count < 5 else { return }
        let replay = bytes.map { "; its input, base64: \($0.base64EncodedString())" } ?? ""
        messages.append("seed \(String(seed, radix: 16)), input \(input): \(what())" + replay)
    }

    func report(file: StaticString = #filePath, line: UInt = #line) {
        for message in messages { XCTFail(message, file: file, line: line) }
        if count > messages.count { XCTFail("and \(count - messages.count) more", file: file, line: line) }
    }
}

/// One hostile change to a JSON text the app wrote: a number's text replaced, a key written a second time with a value
/// that disagrees (before its first writing or after it, in the same object), or a key's value replaced by one of
/// another type or out of every range the app writes.
enum HostileJSON {
    /// Number texts no writer of this app writes: words JSON has no place for, numbers out of range, and numbers in
    /// range that are negative, huge, fractional or negative zero.
    static let numbers = ["NaN", "-NaN", "Infinity", "-Infinity", "1e999", "-1e999", "1e-999", "-0", "-1", "-0.5",
                          "-9223372036854775808", "9223372036854775807", "9223372036854775808", "1e300", "-1e300",
                          "4294967296", "1.5"]
    /// A key's second value: other types, empty values, and numbers JSON can carry that no writer here writes.
    static let values = ["null", "true", "false", "\"\"", "\"x\"", "[]", "{}", "-1", "0", "1", "1e999",
                         "9223372036854775807", "-9223372036854775808", "\"00000000-0000-0000-0000-000000000000\""]
    /// A key's replaced value, as JSONSerialization writes it.
    static var foundationValues: [Any] {
        [NSNull(), -1, Int.min, Int.max, -1e300, 1e300, -0.5, "", String(repeating: "9", count: 400), [Any](),
         [String: Any](), true, [-1, -2], ["x": -1]]
    }

    /// One change, made to the JSON's canonical form, so a seed changes the same bytes whatever key order the encoder
    /// chose in this launch (f6c5).
    static func change(_ json: Data, _ rng: inout SeededGenerator) -> Data {
        let json = canonical(json)
        switch Int.random(in: 0..<3, using: &rng) {
        case 0: return replacingANumber(json, &rng)
        case 1: return writingAKeyTwice(json, &rng)
        default: return replacingAValue(json, &rng)
        }
    }

    /// The same JSON with its keys sorted, as JSONSerialization writes it; a text that is not JSON, as it is.
    static func canonical(_ json: Data) -> Data {
        guard let object = try? JSONSerialization.jsonObject(with: json, options: [.fragmentsAllowed]),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .fragmentsAllowed])
        else { return json }
        return data
    }

    /// A number's text, after a colon, a bracket or a comma, replaced by one of `numbers`.
    static func replacingANumber(_ json: Data, _ rng: inout SeededGenerator) -> Data {
        guard let text = String(data: json, encoding: .utf8),
              let pattern = try? NSRegularExpression(pattern: "(?<=[:\\[,])-?[0-9][0-9.eE+-]*") else { return json }
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard let match = matches.randomElement(using: &rng), let range = Range(match.range, in: text) else {
            return json
        }
        var damaged = text
        damaged.replaceSubrange(range, with: numbers.randomElement(using: &rng)!)
        return Data(damaged.utf8)
    }

    /// One object key written a second time with one of `values`: just before its first writing, or last in its object.
    static func writingAKeyTwice(_ json: Data, _ rng: inout SeededGenerator) -> Data {
        let bytes = [UInt8](json)
        guard let key = keys(in: bytes).randomElement(using: &rng) else { return json }
        let pair = Array(bytes[key.start..<key.afterColon]) + Array(values.randomElement(using: &rng)!.utf8)
        if Bool.random(using: &rng) {
            return Data(Array(bytes[..<key.start]) + pair + Array(",".utf8) + Array(bytes[key.start...]))
        }
        guard let close = closingBrace(in: bytes, from: key.afterColon) else { return json }
        return Data(Array(bytes[..<close]) + Array(",".utf8) + pair + Array(bytes[close...]))
    }

    /// One dictionary's value, anywhere in the text, replaced by one of `foundationValues`.
    static func replacingAValue(_ json: Data, _ rng: inout SeededGenerator) -> Data {
        guard let root = try? JSONSerialization.jsonObject(with: json, options: [.fragmentsAllowed]) else { return json }
        let total = dictionaries(in: root)
        guard total > 0 else { return json }
        var target = Int.random(in: 0..<total, using: &rng)
        let replacement = foundationValues.randomElement(using: &rng)!
        let pick = UInt64.random(in: 0...UInt64.max, using: &rng)
        let changed = replacing(in: root, target: &target, with: replacement, pick: pick)
        guard JSONSerialization.isValidJSONObject(changed),
              let data = try? JSONSerialization.data(withJSONObject: changed, options: [.sortedKeys]) else { return json }
        return data
    }

    /// Where each object key is: its opening quote, and the byte after its colon (outside strings' contents).
    static func keys(in bytes: [UInt8]) -> [(start: Int, afterColon: Int)] {
        var found: [(start: Int, afterColon: Int)] = []
        var index = 0
        while index < bytes.count {
            guard bytes[index] == UInt8(ascii: "\"") else { index += 1; continue }
            let start = index
            index += 1
            while index < bytes.count, bytes[index] != UInt8(ascii: "\"") {
                index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
            }
            index += 1
            var after = index
            while after < bytes.count, [UInt8(ascii: " "), UInt8(ascii: "\n"), UInt8(ascii: "\t")].contains(bytes[after]) {
                after += 1
            }
            if after < bytes.count, bytes[after] == UInt8(ascii: ":") { found.append((start, after + 1)) }
        }
        return found
    }

    /// The brace that closes the object around `from`, outside strings.
    static func closingBrace(in bytes: [UInt8], from: Int) -> Int? {
        var depth = 0
        var index = from
        while index < bytes.count {
            switch bytes[index] {
            case UInt8(ascii: "\""):
                index += 1
                while index < bytes.count, bytes[index] != UInt8(ascii: "\"") {
                    index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
                }
            case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "]"): depth -= 1
            case UInt8(ascii: "}"):
                if depth == 0 { return index }
                depth -= 1
            default: break
            }
            index += 1
        }
        return nil
    }

    private static func dictionaries(in value: Any) -> Int {
        if let object = value as? [String: Any] { return 1 + object.values.reduce(0) { $0 + dictionaries(in: $1) } }
        if let array = value as? [Any] { return array.reduce(0) { $0 + dictionaries(in: $1) } }
        return 0
    }

    /// `value` with the `target`th dictionary (counted as `dictionaries(in:)` counts, keys in order) changed at one key.
    private static func replacing(in value: Any, target: inout Int, with replacement: Any, pick: UInt64) -> Any {
        if var object = value as? [String: Any] {
            let keys = object.keys.sorted()
            if target == 0 {
                target = -1
                if !keys.isEmpty { object[keys[Int(pick % UInt64(keys.count))]] = replacement }
                return object
            }
            target -= 1
            for key in keys where target >= 0 {
                object[key] = replacing(in: object[key]!, target: &target, with: replacement, pick: pick)
            }
            return object
        }
        if var array = value as? [Any] {
            for index in array.indices where target >= 0 {
                array[index] = replacing(in: array[index], target: &target, with: replacement, pick: pick)
            }
            return array
        }
        return value
    }
}

/// Real numbers no writer here stores: the ones JSON cannot carry, and finite ones out of every range the app writes.
private let hostileDoubles: [Double] = [.nan, -.nan, .infinity, -.infinity, -1, -0.0, -0.5, .greatestFiniteMagnitude,
                                        -.greatestFiniteMagnitude, .leastNonzeroMagnitude, 1e300, -1e300, 9.3e18, -9.3e18]

@MainActor
final class Item276HostileValuesFuzzTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276HostileValues")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The event log: its journal, its full log, a set-aside log

    /// The journal's lines, each input with one hostile change to one line: every line the change did not touch is read
    /// back, in order, never more events than lines, and whatever decodes renders. Duplicate keys and a value of another
    /// type are new beside item 148's fuzzer.
    func testTheJournalKeepsEveryLineAHostileValueDidNotTouch() throws {
        let seed: UInt64 = 0x276F_6C01
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let pool = Self.samples(&rng)
        let lines = try pool.map { try XCTUnwrap(EventStore.journalLine(for: $0)) }
        for input in 0..<2_000 {
            let picked = Array(pool.indices.shuffled(using: &rng).prefix(Int.random(in: 1...pool.count, using: &rng)))
            var parts = picked.map { lines[$0] }
            let target = Int.random(in: 0..<parts.count, using: &rng)
            parts[target] = HostileJSON.change(parts[target].dropLast(), &rng) + Data([0x0A])
            let read = EventStore.journaledEvents(in: parts.reduce(Data(), +))
            let untouched = picked.enumerated().filter { $0.offset != target }.map { pool[$0.element].id }
            misses.check(Self.isSubsequence(untouched, of: read.map(\.id)), input, "a line the change did not touch was lost")
            misses.check(read.count <= parts.count, input, "more events than lines")
            for event in read { Self.render(event) }
        }
        misses.report()
    }

    /// The full log read by a new store, with one hostile change: either it reads, each record within a copy's bounds,
    /// or the file is set aside (never deleted) and the log starts empty. And the small files beside it
    /// (the seen mark, a restore owed, the reports owed, the Deletes' notes), each with one hostile change, never stop
    /// a valid log from reading.
    func testAFullLogWithAHostileValueReadsOrIsSetAsideAndTheFilesBesideItNeverStopIt() throws {
        let seed: UInt64 = 0x276F_6C02
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let files = FileManager.default
        let pool = Self.samples(&rng)
        let log = try JSONEncoder().encode(pool)
        let beside: [(name: String, valid: Data)] = [
            (EventStore.seenFileName, try JSONEncoder().encode(pool.map(\.id))),
            (EventStore.restoreOwedFileName, Data("{\"since\":786000000}".utf8)),
            (EventStore.reportsOwedFileName,
             Data("[{\"id\":\"6C276F00-0000-4000-8000-000000000001\",\"events\":".utf8) + (try JSONEncoder().encode([pool[0]]))
                + Data(",\"watch\":786000000,\"session\":\"none\"}]".utf8)),
            (EventStore.setAsideDeletesOwedFileName,
             Data("[{\"id\":\"6C276F00-0000-4000-8000-000000000002\",\"log\":\"events-set-aside.json\",".utf8)
                + Data("\"setAsideAt\":786000000,\"at\":786000100,\"staysOnThisPhone\":false}]".utf8)),
        ]
        for input in 0..<60 {
            try? files.removeItem(at: root)
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            let besideChanged = input.isMultiple(of: 2)
            if besideChanged {
                try log.write(to: root.appendingPathComponent("events.json"))
                let file = beside[Int.random(in: 0..<beside.count, using: &rng)]
                try HostileJSON.change(file.valid, &rng).write(to: root.appendingPathComponent(file.name))
            } else {
                try HostileJSON.change(log, &rng).write(to: root.appendingPathComponent("events.json"))
            }
            let store = EventStore()
            store.drainIOForTesting()
            if besideChanged {
                misses.check(Set(pool.map(\.id)).isSubset(of: Set(store.events.map(\.id))), input,
                             "a hostile file beside the log stopped its records reading")
            } else {
                // Read: its records came through (a key written twice may have changed one's ID), or set aside.
                let read = store.events.count >= pool.count
                let setAside = !SetAsideLog.all(in: root).isEmpty
                misses.check(read || setAside, input, "a log neither read nor set aside")
                misses.check(!(read && setAside), input, "a log read and set aside both")
            }
            for event in store.events {
                misses.check(CloudExfiltrator.boundedCopy(event) == event || !event.isMirrored, input,
                             "a copy from iCloud read outside its bounds")
                Self.render(event)
            }
        }
        misses.report()
    }

    /// A set-aside log's bytes with one hostile change: each record read or counted unreadable, never more records than
    /// objects, every record read within a copy's bounds, and each renders.
    func testASetAsideLogWithAHostileValueReadsEachRecordOrCountsItUnreadable() throws {
        let seed: UInt64 = 0x276F_6C03
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let pool = Self.samples(&rng)
        let log = try JSONEncoder().encode(pool)
        for input in 0..<1_000 {
            let reading = SetAsideLog.reading(HostileJSON.change(log, &rng))
            misses.check(reading.records.count <= pool.count, input, "more records than objects")
            misses.check(reading.unreadable >= 0, input, "a negative count of unreadable records")
            for record in reading.records {
                misses.check(CloudExfiltrator.boundedCopy(record) == record, input, "a record outside a copy's bounds")
                Self.render(record)
            }
        }
        misses.report()
    }

    // MARK: - The settings, the status sessions, the protection baseline, the signature file

    /// The stored settings with one hostile change: they load, or they are set aside, the bytes stored under a key of their
    /// own and the settings reset. Nothing traps.
    func testHostileSettingsLoadOrAreSetAsideAndReset() throws {
        let seed: UInt64 = 0x276F_6C04
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let key = "com.malinois.settings"
        let defaults = UserDefaults.standard
        let valid = try JSONEncoder().encode(AppSettings(alarm: true))
        defer {
            defaults.removeObject(forKey: key)
            for stash in defaults.dictionaryRepresentation().keys where stash.hasPrefix(key + ".corrupt-") {
                defaults.removeObject(forKey: stash)
            }
        }
        for input in 0..<300 {
            let bytes = HostileJSON.change(valid, &rng)
            misses.bytes = bytes   // the settings' lists vary by launch (f6q2)
            defaults.set(bytes, forKey: key)
            let loaded = AppSettings.load()
            let decodes = (try? StoredJSON.decode(AppSettings.self, from: bytes)) != nil
            let stashed = defaults.dictionaryRepresentation().contains { $0.key.hasPrefix(key + ".corrupt-") && ($0.value as? Data) == bytes }
            misses.check(decodes || stashed, input, "undecodable settings not set aside")
            _ = loaded.gracePeriodSeconds
            for stash in defaults.dictionaryRepresentation().keys where stash.hasPrefix(key + ".corrupt-") {
                defaults.removeObject(forKey: stash)
            }
        }
        misses.report()
    }

    /// The armed sessions' list of status entries with one hostile change: read whole or not at all, every start a
    /// finite time.
    func testHostileStatusSessionsReadWholeOrNotAtAll() throws {
        let seed: UInt64 = 0x276F_6C05
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let key = "com.malinois.beats.sessions"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let valid = try JSONEncoder().encode((0..<4).map { BeatSession(id: Self.seededUUID(&rng),
                                                                         start: Date(timeIntervalSinceReferenceDate: 786_000_000 + Double($0))) })
        for input in 0..<1_000 {
            UserDefaults.standard.set(HostileJSON.change(valid, &rng), forKey: key)
            let sessions = BeatSessionRegistry.read()
            misses.check(sessions.count <= 5, input, "more sessions than written")
            misses.check(sessions.allSatisfy { $0.start.timeIntervalSinceReferenceDate.isFinite }, input, "a start not a time")
        }
        misses.report()
    }

    /// The protection baseline with one hostile change: read or nothing; nothing traps.
    func testAHostileProtectionBaselineReadsOrIsNothing() throws {
        let seed: UInt64 = 0x276F_6C06
        var rng = SeededGenerator(seed: seed)
        let key = "com.malinois.protection.recorded"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let valid = try JSONEncoder().encode(ProtectionSettings(AppSettings(alarm: true)))
        for _ in 0..<1_000 {
            UserDefaults.standard.set(HostileJSON.change(valid, &rng), forKey: key)
            _ = MonitoringEngine.recordedProtection()?.fillingMissing(from: ProtectionSettings(AppSettings(alarm: true)))
        }
    }

    /// The evidence signatures' file with one hostile change to one line: never more entries than lines, the lines the
    /// change did not touch read.
    func testTheSignatureFileReadsEveryLineAHostileValueDidNotTouch() throws {
        let seed: UInt64 = 0x276F_6C07
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(EvidenceSignatureFile.name)
        let entries = (0..<4).map { index in
            EvidenceSignatureFile.Entry(kind: index == 0 ? .keyPending : .signature, key: Data(repeating: UInt8(index), count: 32),
                                        statement: Data("statement \(index)".utf8))
        }
        let lines = try entries.map { try JSONEncoder().encode($0) }
        for input in 0..<500 {
            var parts = lines
            let target = Int.random(in: 0..<parts.count, using: &rng)
            parts[target] = HostileJSON.change(parts[target], &rng)
            try parts.map { $0 + Data([0x0A]) }.reduce(Data(), +).write(to: url)
            let read = EvidenceSignatureFile(url: url).read() ?? []
            misses.check(read.count <= parts.count, input, "more entries than lines")
            let untouched = entries.enumerated().filter { $0.offset != target }.map(\.element)
            misses.check(untouched.allSatisfy { read.contains($0) }, input, "a line the change did not touch was not read")
        }
        misses.report()
    }

    // MARK: - The iCloud verification record, the limit's removals, an attachment's intent

    /// The iCloud verification record with one hostile change: read as written, or the gate shut and the file never
    /// written over by the reading.
    func testAHostileVerificationRecordReadsOrShutsTheGateAndIsNeverOverwritten() async throws {
        let seed: UInt64 = 0x276F_6C08
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let file = root.appendingPathComponent("Enrollment-276f6c/state.json")
        let gate = CloudEnrollment(file: file, authenticate: { _ in true })
        let enrolled = await gate.enroll(account: "owner", resolve: { "owner" })
        XCTAssertTrue(enrolled, "the enrollment was written")   // a file write, not the Keychain: never a skip (BACKLOG 284)
        let at = Date(timeIntervalSinceReferenceDate: 786_000_000)   // fixed, as the other fixtures (f6c5)
        gate.registerLocalEvent(Event(id: UUID(uuidString: "6C276F00-0000-4000-8000-000000000003")!, startDate: at, endDate: at,
                                      triggeredSensors: [.touch]))
        let valid = try Data(contentsOf: file)
        for input in 0..<300 {
            let hostile = HostileJSON.change(valid, &rng)
            misses.bytes = hostile   // the record's own installation ID varies by launch (f6q2)
            try hostile.write(to: file)
            let reopened = CloudEnrollment(file: file, authenticate: { _ in false })
            let lease = reopened.authorize(account: "owner")
            _ = reopened.authorize(account: "someone else")
            guard reopened.notice == CloudEnrollment.damagedNotice else { continue }
            misses.check(lease == nil, input, "a damaged record opened the gate")
            misses.check((try? Data(contentsOf: file)) == hostile, input, "the reading wrote over a damaged record")
        }
        misses.report()
    }

    /// The iCloud verification record damaged in known ways, each still naming the verified account where it can: a
    /// newer version, a field of the wrong kind, cut short, not JSON. Each is read as damaged and shuts the gate: no
    /// lease for that account, Settings and an event's row say the record cannot be read, a Verify grants nothing, and
    /// the file is never written over. A guard (BACKLOG 284): the fuzz above checks only what the loader called damaged,
    /// so it cannot fail if the loader stops noticing the damage; this test does.
    func testAKnownDamagedVerificationRecordShutsTheGate() async throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let file = root.appendingPathComponent("Enrollment-284/state.json")
        let gate = CloudEnrollment(file: file, authenticate: { _ in true })
        let enrolled = await gate.enroll(account: "owner", resolve: { "owner" })
        XCTAssertTrue(enrolled, "a control: the record was written")
        let valid = try Data(contentsOf: file)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [String: Any])
        XCTAssertEqual(fields["account"] as? String, "owner", "a control: the record names the verified account")
        XCTAssertEqual(fields["version"] as? Int, 1, "a control: the record's version")
        func changed(_ key: String, to value: Any) throws -> Data {
            var copy = fields
            copy[key] = value
            return try JSONSerialization.data(withJSONObject: copy, options: [.sortedKeys])
        }
        let damaged: [(what: String, bytes: Data)] = [
            ("a newer version", try changed("version", to: 2)),
            ("the bindings not a table", try changed("owners", to: "owner")),
            ("the installation not an ID", try changed("installation", to: "not an ID")),
            ("the account not text", try changed("account", to: 7)),
            ("cut short", valid.prefix(valid.count / 2)),
            ("not JSON", Data("owner".utf8))
        ]
        let at = Date(timeIntervalSinceReferenceDate: 786_000_000)
        let record = Event(id: UUID(uuidString: "6C276F00-0000-4000-8000-000000000284")!, startDate: at, endDate: at,
                           triggeredSensors: [.touch])
        for (what, bytes) in damaged {
            try bytes.write(to: file)
            let reopened = CloudEnrollment(file: file, authenticate: { _ in true })
            let lease = reopened.authorize(account: "owner")
            XCTAssertNil(lease, "\(what): no lease")
            XCTAssertTrue(reopened.isDamaged, "\(what): read as damaged")
            XCTAssertEqual(reopened.notice, CloudEnrollment.damagedNotice, "\(what): Settings' notice")
            XCTAssertEqual(reopened.uploadHoldReason(for: record), .damaged, "\(what): the event's row")
            XCTAssertNil(reopened.enrolledAccount, "\(what): no verified account")
            let verified = await reopened.enroll(account: "owner", resolve: { "owner" })
            XCTAssertFalse(verified, "\(what): a Verify grants nothing over it")
            XCTAssertEqual(try Data(contentsOf: file), bytes, "\(what): the file not written over")
        }
    }

    /// The limit's removals with one hostile change: nil, or exactly what was written; no change ever passes its check
    /// as something else, duplicate keys included.
    func testHostileLimitRemovalsReadAsWrittenOrNotAtAll() throws {
        let seed: UInt64 = 0x276F_6C09
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let key = SymmetricKey(data: Data(repeating: 0x27, count: 32))   // fixed, so an input replays (f6q2)
        var removals: [UUID: RecordIdentity] = [:]
        for index in 0..<5 {
            removals[Self.seededUUID(&rng)] = RecordIdentity(start: 786_000_000 + Int64(index),
                                                             kind: index == 0 ? "armed" : nil, interrupted: index == 1)
        }
        let valid = try EventStore.limitRemovalsData(removals, key: key)
        XCTAssertEqual(EventStore.limitRemovals(in: valid, key: key), removals, "the file as written reads")
        for input in 0..<1_000 {
            let read = EventStore.limitRemovals(in: HostileJSON.change(valid, &rng), key: key)
            misses.check(read == nil || read == removals, input, "a changed file passed its check as something else")
        }
        misses.report()
    }

    // MARK: - iCloud's records

    /// Evidence records whose numbers and dates are NaN, infinite, negative or huge, and whose JSON blob carries one
    /// hostile change: decoded only with a real event id and start date, and then every value bounded as the decoder
    /// promises; nothing traps.
    func testCloudEvidenceRecordsWithHostileNumbersAreBoundedOrDropped() throws {
        let seed: UInt64 = 0x276F_6C0A
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let blob = try JSONSerialization.data(withJSONObject: [
            "interrupted": true, "interruptionCause": InterruptionCause.allCases.first?.rawValue ?? "",
            "sustainedCount": 3, "primaryCamera": "front", "secondaryCamera": "rear", "primaryDuration": 4.5,
            "secondaryDuration": 2.0, "wrongPINCount": 2, "media": ["front", "rear"], "thermalState": "serious",
        ], options: [.sortedKeys])
        for input in 0..<2_000 {
            let record = CKRecord(recordType: CloudExfiltrator.metaRecordTypeV2)
            let start = Bool.random(using: &rng) ? Date(timeIntervalSinceReferenceDate: 786_000_000)
                : Date(timeIntervalSinceReferenceDate: hostileDoubles.randomElement(using: &rng)!)
            let end = Bool.random(using: &rng) ? start.addingTimeInterval(5)
                : Date(timeIntervalSinceReferenceDate: hostileDoubles.randomElement(using: &rng)!)
            Self.set(record, "eventID", Self.seededUUID(&rng).uuidString as CKRecordValue, &rng)
            Self.set(record, "startDate", start as CKRecordValue, &rng)
            Self.set(record, "endDate", end as CKRecordValue, &rng)
            Self.set(record, "triggeredSensors", "motion,touch" as CKRecordValue, &rng)
            Self.set(record, "deviceName", "Hall iPhone" as CKRecordValue, &rng)
            Self.set(record, "revision", (Bool.random(using: &rng) ? hostileDoubles.randomElement(using: &rng)! as NSNumber
                                          : NSNumber(value: Int.random(in: -5...5, using: &rng))) as CKRecordValue, &rng)
            Self.set(record, "metadataJSON", (String(bytes: HostileJSON.change(blob, &rng), encoding: .utf8) ?? "") as CKRecordValue,
                     &rng)
            guard let event = CloudExfiltrator.event(from: record) else { continue }
            misses.check(start.timeIntervalSinceReferenceDate.isFinite, input, "a record without a real start was read")
            misses.check(event.startDate.timeIntervalSinceReferenceDate.isFinite
                         && event.endDate.timeIntervalSinceReferenceDate.isFinite, input, "a time not a number")
            misses.check(event.startDate <= Date().addingTimeInterval(86_400), input, "start not clamped")
            misses.check(event.endDate >= event.startDate, input, "end before start")
            misses.check(event.cloudRevision.map { (1...CloudExfiltrator.maxCloudRevision).contains($0) } ?? true,
                         input, "revision out of bounds")
            misses.check(event.sustainedCount.map { (1...CloudExfiltrator.maxCloudSustainedCount).contains($0) } ?? true,
                         input, "sustained count out of bounds")
            misses.check(event.wrongPINCount.map { (1...CloudExfiltrator.maxCloudWrongPINCount).contains($0) } ?? true,
                         input, "wrong-PIN count out of bounds")
            for duration in [event.primaryDuration, event.secondaryDuration].compactMap({ $0 }) {
                misses.check(duration.isFinite && duration >= 0 && duration <= 86_400, input, "duration \(duration)")
            }
            Self.render(event)
        }
        misses.report()
    }

    /// Status records whose dates are NaN, infinite, negative or huge: admitted only with a real start, clamped, and
    /// with words in the log; nothing traps.
    func testCloudStatusRecordsWithHostileDatesAreAdmittedOnlyWithARealTime() {
        let seed: UInt64 = 0x276F_6C0B
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        for input in 0..<1_000 {
            let record = CKRecord(recordType: CloudExfiltrator.stateRecordTypeV2)
            let start = Date(timeIntervalSinceReferenceDate: hostileDoubles.randomElement(using: &rng)!)
            Self.set(record, "eventID", Self.seededUUID(&rng).uuidString as CKRecordValue, &rng)
            Self.set(record, "startDate", start as CKRecordValue, &rng)
            Self.set(record, "kind", ["armed", "disarmed", Event.clockChangeKind(seconds: -60)].randomElement(using: &rng)!
                     as CKRecordValue, &rng)
            Self.set(record, "deviceName", "Hall iPhone" as CKRecordValue, &rng)
            guard let event = CloudExfiltrator.stateEvent(from: record) else { continue }
            misses.check(event.startDate.timeIntervalSinceReferenceDate.isFinite, input, "a start not a time was admitted")
            misses.check(event.startDate <= Date().addingTimeInterval(86_400), input, "start not clamped")
            Self.render(event)
        }
        misses.report()
    }

    // MARK: - The alert extension

    /// A tamper alert's JSON blob with one hostile change: counts bounded, the cause allow-listed, the alert's words made;
    /// nothing traps.
    func testATamperAlertsHostileBlobIsBoundedAndTheAlertMade() throws {
        let seed: UInt64 = 0x276F_6C0C
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let causes = Set(InterruptionCause.allCases.map(\.rawValue))
        let blob = try JSONSerialization.data(withJSONObject: [
            "interrupted": true, "interruptionCause": InterruptionCause.allCases.first?.rawValue ?? "",
            "wrongPINCount": 2, "sustainedCount": 40,
        ], options: [.sortedKeys])
        for input in 0..<2_000 {
            let start = Bool.random(using: &rng) ? nil : Date(timeIntervalSinceReferenceDate: 786_000_000)
            let event = AlertRewrite.tamperEvent(sensorsField: "motion,touch",
                                                 metadataJSON: String(bytes: HostileJSON.change(blob, &rng), encoding: .utf8),
                                                 startDate: start)
            misses.check(event.wrongPINCount.map { (1...1_000).contains($0) } ?? true, input, "wrong-PIN count unbounded")
            misses.check(event.sustainedCount.map { (1...100_000).contains($0) } ?? true, input, "flood count unbounded")
            misses.check(event.interruptionCause.map { causes.contains($0) } ?? true, input, "cause not allow-listed")
            _ = AlertRewrite.forTamper(event, deviceName: "Hall iPhone")
        }
        misses.report()
    }

    /// The alert extensions' burst record with NaN, infinite, negative or huge times in it, then tamper alerts every 20
    /// seconds for 25 minutes: each decided and written without a trap, and no ten minutes of the flood pass without a
    /// sound, from its first alert to its last, as after a record of real times (ADR 0113; f6c13: one sound after ten
    /// minutes met the earlier check).
    func testABurstRecordWithHostileTimesNeverSilencesAFloodsReminder() throws {
        let seed: UInt64 = 0x276F_6C0D
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let suite = "Item276HostileBurst-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        func time(_ rng: inout SeededGenerator) -> Double {
            Bool.random(using: &rng) ? hostileDoubles.randomElement(using: &rng)!
                : base.timeIntervalSince1970 + Double.random(in: -600...0, using: &rng)
        }
        for input in 0..<2_000 {
            var stored: [String: Any] = ["arrivals": (0..<Int.random(in: 0...8, using: &rng)).map { _ in time(&rng) }]
            if Bool.random(using: &rng) { stored["burstLast"] = time(&rng) }
            if Bool.random(using: &rng) { stored["lastSounded"] = time(&rng) }
            defaults.set(stored, forKey: "burst")
            let sounded = (0..<75).map { Double($0) * 20 }.filter { offset in
                !AlertBurst.arriveRecorded(at: { base.addingTimeInterval(offset) }, sounds: true, defaults: defaults,
                                           key: "burst")
            }
            let marks = [0] + sounded + [1_480]   // the flood's first and last alerts, around its sounds
            misses.check(zip(marks, marks.dropFirst()).allSatisfy { $1 - $0 <= AlertBurst.reminder }, input,
                         "ten minutes of the flood passed without a sound, after the record \(stored): \(sounded)")
            defaults.removeObject(forKey: "burst")
        }
        misses.report()
    }

    // MARK: - Replaying a miss (f6c5)

    /// f6c5: a seed gives the same hostile input whatever key order the app's encoder chose in this launch, so a miss's
    /// seed and input number replay it. Red: the change went by byte position, and one object written in two key
    /// orders gave two inputs.
    func testASeedGivesTheSameInputWhateverTheKeyOrder() {
        let one = Data(#"{"a":1,"b":[2,-3.5],"c":{"d":4,"e":"f"},"g":true}"#.utf8)
        let other = Data(#"{"g":true,"c":{"e":"f","d":4},"b":[2,-3.5],"a":1}"#.utf8)
        for seed in UInt64(0x276F_6C10)..<0x276F_6C50 {
            var first = SeededGenerator(seed: seed), second = SeededGenerator(seed: seed)
            XCTAssertEqual(HostileJSON.change(one, &first), HostileJSON.change(other, &second), "seed \(String(seed, radix: 16))")
        }
    }

    // MARK: - The Apple Watch app's inbox

    /// The phone's alert message with hostile values in its user info: read only with its kind, a UUID and a finite
    /// time, and a read one makes its notification; nothing traps.
    func testAWatchMessageWithHostileValuesIsReadOnlyWhole() {
        let seed: UInt64 = 0x276F_6C0E
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let kinds: [Any] = ["tamper", "disarm", "test", "TAMPER", "", 1, NSNull()]
        for input in 0..<2_000 {
            var info: [String: Any] = [:]
            if Int.random(in: 0..<8, using: &rng) > 0 { info["malinoisAlert"] = kinds.randomElement(using: &rng)! }
            if Int.random(in: 0..<8, using: &rng) > 0 {
                info["id"] = Bool.random(using: &rng) ? Self.seededUUID(&rng).uuidString : "not a uuid"
            }
            if Int.random(in: 0..<8, using: &rng) > 0 {
                info["at"] = Bool.random(using: &rng) ? 786_000_000.0 as Any : hostileDoubles.randomElement(using: &rng)! as Any
            }
            guard let message = WatchAlertMessage(userInfo: info) else { continue }
            misses.check(message.at.timeIntervalSinceReferenceDate.isFinite, input, "a time not a number was read")
            _ = WatchRelayInbox.request(for: message, now: Date())
        }
        misses.report()
    }

    /// The watch's memory of its alerts and its list of owed alerts, each with one hostile change: read to their limits
    /// or not at all, and a refused post counted without a trap.
    func testTheWatchsStoredListsWithAHostileValueReadOrStartAgain() throws {
        let seed: UInt64 = 0x276F_6C0F
        var rng = SeededGenerator(seed: seed)
        var misses = Misses(seed: seed)
        let suite = "Item276HostileWatch-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let messages = (0..<4).map { WatchAlertMessage(kind: .tamper, eventID: Self.seededUUID(&rng),
                                                       at: Date(timeIntervalSinceReferenceDate: 786_000_000 + Double($0))) }
        let owed = try JSONEncoder().encode(messages.map {
            WatchRelayOwed.Entry(kind: $0.kind, eventID: $0.eventID, at: $0.at, refusedPosts: 1)
        })
        let memory = try JSONEncoder().encode(WatchRelayMemory(
            shown: messages.map(\.notificationIdentifier),
            summed: messages.map { WatchRelayMemory.Summed(id: $0.notificationIdentifier, at: $0.at) }, summary: nil))
        for input in 0..<1_000 {
            if let read = WatchRelayMemory.read(HostileJSON.change(memory, &rng)) {
                misses.check(read.summed.count <= WatchRelayMemory.summedLimit, input, "more remembered than the limit")
                misses.check(read.summed.map(\.at) == read.summed.map(\.at).sorted(), input, "remembered out of order")
            }
            defaults.set(HostileJSON.change(owed, &rng), forKey: WatchRelayOwed.key)
            let read = WatchRelayOwed.all(defaults: defaults)
            misses.check(read.count <= messages.count + 1, input, "more owed alerts than written")
            for entry in read { WatchRelayOwed.postRefused(entry.message.notificationIdentifier, defaults: defaults) }
        }
        misses.report()
    }

    // MARK: - Inputs

    /// Eight real events of different shapes, with ids from the generator, whose numbers a hostile change can reach:
    /// times, durations, counts, a trace, a revision.
    private static func samples(_ rng: inout SeededGenerator) -> [Event] {
        let at = Date(timeIntervalSinceReferenceDate: 786_000_000)
        return [
            Event(id: seededUUID(&rng), startDate: at, endDate: at.addingTimeInterval(5), triggeredSensors: [.motion, .touch],
                  mediaFilename: "a.jpg", primaryCamera: "front", primaryDuration: 5, motionTrace: [0.1, 2.5], sustainedCount: 3),
            Event(id: seededUUID(&rng), startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .synced,
                  stateChange: "armed"),
            Event(id: seededUUID(&rng), startDate: at, endDate: at, triggeredSensors: [],
                  stateChange: Event.clockChangeKind(seconds: 8_040)),
            Event(id: seededUUID(&rng), startDate: at, endDate: at, triggeredSensors: [.touch], wrongPINCount: 2),
            Event(id: seededUUID(&rng), startDate: at, endDate: at.addingTimeInterval(1), triggeredSensors: [],
                  interrupted: true, interruptionCause: InterruptionCause.allCases.first?.rawValue),
            Event(id: seededUUID(&rng), startDate: at, endDate: at, triggeredSensors: [.audio], cloudSyncState: .synced,
                  sourceDevice: "iPhone Air", cloudRevision: 2, cloudMediaManifest: ["front"]),
            Event(id: seededUUID(&rng), startDate: at, endDate: at, triggeredSensors: [], stateChange: "reinstalled"),
            Event(id: seededUUID(&rng), startDate: at, endDate: at, triggeredSensors: [.vision],
                  captureFailure: CaptureFailureReason.allCases.first?.rawValue, thermalState: "serious"),
        ]
    }

    private static func seededUUID(_ rng: inout SeededGenerator) -> UUID {
        let high = rng.next(), low = rng.next()
        var b = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            b[i] = UInt8(truncatingIfNeeded: high >> (8 * i))
            b[8 + i] = UInt8(truncatingIfNeeded: low >> (8 * i))
        }
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    /// A field in one namespace, chosen at random, as item 148's fuzzer sets it.
    private static func set(_ record: CKRecord, _ key: String, _ value: CKRecordValue?, _ rng: inout SeededGenerator) {
        guard let value else { return }
        if Bool.random(using: &rng) { record.encryptedValues[key] = value } else { record[key] = value }
    }

    /// Reads every value the log shows for an event: a trap in one fails the run.
    private static func render(_ event: Event) {
        _ = event.sensorSummary
        _ = event.durationSummary
        _ = event.shareClause
        _ = event.thermalStateSummary
        _ = event.isSignalLoss
        _ = event.duration
    }

    private static func isSubsequence(_ needles: [UUID], of haystack: [UUID]) -> Bool {
        var rest = haystack[...]
        for needle in needles {
            guard let at = rest.firstIndex(of: needle) else { return false }
            rest = rest[rest.index(after: at)...]
        }
        return true
    }
}
