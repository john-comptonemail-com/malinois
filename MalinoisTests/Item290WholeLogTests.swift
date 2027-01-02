//
//  Item290WholeLogTests.swift
//  MalinoisTests
//
//  The event log is saved whole (ADR 0139's way for the armed session's file): written beside its place, pushed through to the storage and only then moved there, and
//  the two files that have to be there before it are saved the same way. Until 1.18 iOS put a save on the storage in its own time, so a power cut could leave
//  a log that can't be read. The stand-in for a stop is a copy of the store's folder in the middle of a save; that the storage obeys, no test can show.
//  Written before the change, red at that commit unless marked a guard.
//

import CryptoKit
import XCTest
@testable import Malinois

@MainActor
final class Item290WholeLogTests: XCTestCase {
    private let switches = EventStore.SwitchesForTesting()
    private var root: URL!

    private struct Refused: Error {}

    /// The steps of the saves as the file queue comes to them, and the one that is refused.
    private final class Steps: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [(file: String, step: WholeFile.Step)] = []
        private var refusal: (file: String, step: WholeFile.Step)?

        func add(_ file: String, _ step: WholeFile.Step) throws {
            let isRefused = lock.withLock {
                list.append((file, step))
                return refusal.map { $0.file == file && $0.step == step } == true
            }
            if isRefused { throw Refused() }
        }
        func refuse(_ step: WholeFile.Step?, of file: String) { lock.withLock { refusal = step.map { (file, $0) } } }
        func clear() { lock.withLock { list = [] } }
        var all: [(file: String, step: WholeFile.Step)] { lock.withLock { list } }
        func of(_ file: String) -> [WholeFile.Step] { all.filter { $0.file == file }.map(\.step) }
    }

    override func setUp() async throws {
        try await super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290WholeLog")
        root = try XCTUnwrap(EventStore.rootOverrideForTesting)
    }

    override func tearDown() async throws {
        TestIsolation.tearDown()
        try await super.tearDown()
    }

    /// Stopped just before the new log goes into its place: the old one is there whole, and the new event comes back from the journal. The file beside it goes with
    /// the next save. Red: no such moment, iOS wrote the log in its own way.
    func testAStopBeforeTheMoveLeavesTheOldLogWhole() async throws {
        let store = EventStore(switchesForTesting: switches), folder = try XCTUnwrap(root)
        let first = event(1), second = event(2)
        store.add(first)
        store.drainIOForTesting()
        let copy = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + "-stopped", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: copy) }
        switches.saveStep = { file, step in
            guard file == "events.json", step == .move, !FileManager.default.fileExists(atPath: copy.path) else { return }
            try? FileManager.default.copyItem(at: folder, to: copy)
        }
        store.add(second)
        store.drainIOForTesting()
        switches.saveStep = nil

        XCTAssertEqual(try logged(in: folder), [second.id, first.id], "nothing stopped this one - a control")
        XCTAssertEqual(beside(folder), [], "and nothing is left beside it")
        XCTAssertEqual(try logged(in: copy), [first.id], "the old log")
        XCTAssertEqual(beside(copy), [".events.json.new"])

        EventStore.rootOverrideForTesting = copy
        let next = EventStore()
        EventStore.rootOverrideForTesting = folder   // which the end of the test clears
        XCTAssertEqual(next.events.map(\.id), [second.id, first.id], "from the log, and from the journal")
        XCTAssertFalse(next.logWasQuarantined)
        next.drainIOForTesting()
        XCTAssertEqual(try logged(in: copy), [second.id, first.id])
        XCTAssertEqual(beside(copy), [], "what the stop left is cleared")
    }

    /// Each save of the log is written and pushed through before the move, and its folder and the log itself once more after it. Red: iOS's own write, which none of this is
    /// known of.
    func testEachSaveOfTheLogIsPushedThroughBeforeTheMove() {
        let steps = watched()
        let store = EventStore(switchesForTesting: switches)
        for number in 1...3 { store.add(event(number)) }
        store.drainIOForTesting()
        let saves = steps.of("events.json")
        XCTAssertGreaterThanOrEqual(saves.count, WholeFile.Step.allCases.count)
        XCTAssertEqual(saves, (0..<(saves.count / 6)).flatMap { _ in WholeFile.Step.allCases })
    }

    /// Whichever step fails, on a full iPhone say: the old log stays, nothing is left beside it, and Home says it until a save gets through. Red: none could be refused.
    func testAStepThatFailsLeavesTheOldLogAndHomeSaysIt() async throws {
        let steps = watched(), store = EventStore(switchesForTesting: switches)
        store.add(event(1))
        store.drainIOForTesting()
        for (number, step) in [WholeFile.Step.create, .write, .flush, .move].enumerated() {
            let before = try Data(contentsOf: root.appendingPathComponent("events.json"))
            steps.refuse(step, of: "events.json")
            store.add(event(number + 2))
            store.drainIOForTesting()
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("events.json")), before, "\(step)")
            XCTAssertEqual(beside(root), [], "\(step)")
            await eventually { store.persistDegraded }
            XCTAssertTrue(store.persistDegraded, "\(step)")
            steps.refuse(nil, of: "events.json")
            store.tryAFailedSaveAgain()
            await eventually { !store.persistDegraded }
            XCTAssertFalse(store.persistDegraded, "\(step), and then a save that gets through")
            XCTAssertEqual(try logged(in: root).count, number + 2, "\(step)")
        }
    }

    /// The folder can't be pushed through: the log is saved all the same, and nothing is said to have failed. The journal's lines wait for the push of the log itself,
    /// so they go: an iPhone that refuses to push a folder must not keep every line for good. Red: no such step.
    func testAFolderThatCannotBePushedIsNoFailedSave() async throws {
        let steps = watched(), store = EventStore(switchesForTesting: switches)
        steps.refuse(.flushTheFolder, of: "events.json")
        let new = event(1)
        store.add(new)
        store.drainIOForTesting()
        XCTAssertTrue(steps.of("events.json").contains(.flushTheFolder), "it was asked for")
        XCTAssertEqual(try logged(in: root), [new.id])
        let journal = root.appendingPathComponent("events.journal")
        await eventually { ((try? Data(contentsOf: journal)) ?? Data()).isEmpty }
        XCTAssertEqual((try? Data(contentsOf: journal)) ?? Data(), Data(), "the line has gone")
        XCTAssertFalse(store.persistDegraded)
    }

    /// A folder under the name beside the log, which only an edited backup brings, stops no save. A guard.
    func testAFolderBesideTheLogStopsNoSave() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".events.json.new/inside"), withIntermediateDirectories: true)
        let store = EventStore(switchesForTesting: switches), new = event(1)
        store.add(new)
        store.drainIOForTesting()
        XCTAssertEqual(try logged(in: root), [new.id])
        XCTAssertEqual(beside(root), [".events.json.new"], "the folder alone")
    }

    /// The log is full, and a new event takes the oldest one's place: what says that the limit took it, and the report that is owed for it, are on the storage before the log
    /// without it goes into its place. Turned round by a power cut, the signed event would read as gone. Red: no steps, iOS put all three on the storage in its own time.
    func testWhatTheLimitTookIsOnTheStorageBeforeTheLogWithoutIt() throws {
        let key = SymmetricKey(size: .bits256), full = (1...EventStore.maxIncidentEvents).reversed().map { event($0) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(full).write(to: root.appendingPathComponent("events.json"))
        switches.limitRemovalsKey = { _ in key }
        let steps = watched(), store = EventStore(switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(store.events.count, full.count, "full, and nothing is gone yet - a control")
        steps.clear()
        store.add(event(full.count + 1))
        store.drainIOForTesting()
        XCTAssertFalse(try logged(in: root).contains(full.last!.id), "the oldest is out - a control")

        let whole: [WholeFile.Step] = [.create, .write, .flush, .move, .flushTheFolder, .flushAgain]
        let untilTheLog = steps.all.prefix { $0.file != "events.json" }
        for file in [EventStore.limitRemovalsFileName, EventStore.reportsOwedFileName] {
            XCTAssertEqual(untilTheLog.filter { $0.file == file }.map(\.step), whole, file)
        }
        XCTAssertEqual(Array(steps.of("events.json").prefix(6)), whole, "then the log")
    }

    /// Two stores on one folder, as only a test has them, each saving again and again: every save gets into its place. Red: each took away what the other had written
    /// beside the log, and those saves failed.
    func testTwoStoresOfOneFolderSaveInTurn() {
        let steps = watched(), stores = [0, 1].map { _ in EventStore(switchesForTesting: switches) }
        for number in 1...60 { stores[number % 2].add(event(number)) }
        for store in stores { store.drainIOForTesting() }
        let begun = steps.of("events.json").filter { $0 == .create }.count
        XCTAssertGreaterThan(begun, 20, "a control")
        XCTAssertEqual(steps.of("events.json").filter { $0 == .flushAgain }.count, begun)
    }

    // MARK: - Helpers

    private func watched() -> Steps {
        let steps = Steps()
        switches.saveStep = { try steps.add($0, $1) }
        return steps
    }

    private func event(_ number: Int) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000 + Double(number) * 60)
        return Event(startDate: at, endDate: at.addingTimeInterval(1), triggeredSensors: [.motion], cloudSyncState: .localOnly)
    }

    private func logged(in folder: URL) throws -> [UUID] {
        try StoredJSON.decode([Event].self, from: Data(contentsOf: folder.appendingPathComponent("events.json"))).map(\.id)
    }

    /// The files that a save makes beside its place.
    private func beside(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".new") }
    }

    /// Waits until `condition` holds, for at most five seconds.
    private func eventually(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }
}
