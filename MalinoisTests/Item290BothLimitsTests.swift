//
//  Item290BothLimitsTests.swift
//  MalinoisTests
//
//  BACKLOG 290, row 73 of 1.18's list ("the over-full log", asked for by a review of 1.16): a log and its photos past both limits at once, as
//  after a year of use. The two limits are tested each by itself; what one takes, the other has to count. No line of the app changed.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290BothLimitsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290BothLimits")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let bytesOfAFile = 1_000

    /// A log near its limits, with twice the photos that the phone may keep, and then a week with ten events and three status entries a day.
    /// The newest stay, and the photo of the newest that iCloud doesn't have yet. The log keeps to its number, the photos to their size and not far below it. The log and
    /// the folder agree: no file without its event, and no event that names a file which has gone. An event whose photo went before iCloud had
    /// it says so. And the next start finds it all as it was.
    func testAYearsUseLeavesALogAndAFolderThatAgree() async throws {
        let store = EventStore()
        let budget = Int64(300 * Self.bytesOfAFile)
        store.mediaBudgetForTesting = budget
        let year = Date().addingTimeInterval(-365 * 86_400)
        var written = Set<String>()
        func incident(_ at: Date, _ number: Int) throws -> Event {
            var event = Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: number.isMultiple(of: 3) ? .synced : .pending)
            event.mediaFilename = try file(in: store)
            if number.isMultiple(of: 5) { event.secondaryMediaFilename = try file(in: store) }
            written.formUnion(event.storedMediaNames)
            return event
        }
        let earlier = try (0..<480).map { try incident(year.addingTimeInterval(TimeInterval($0) * 60_000), $0) }
        let entries = (0..<95).map { entry(year.addingTimeInterval(TimeInterval($0) * 300_000)) }
        store.merge((earlier + entries).sorted { $0.startDate > $1.startDate })
        try await settled(store)

        var added: [Event] = []
        for hour in 0..<91 {
            let at = Date().addingTimeInterval(TimeInterval(hour - 91) * 3_600)
            added.append(store.add(hour % 13 < 10 ? try incident(at, hour) : entry(at)))
        }
        try await settled(store)

        let log = store.events
        XCTAssertEqual(log.count { !$0.isStateChange }, EventStore.maxIncidentEvents, "the events, at their limit")
        XCTAssertEqual(log.count(where: \.isStateChange), EventStore.maxAuditEvents, "the status entries, at theirs")
        XCTAssertEqual(Set(added.map(\.id)).subtracting(log.map(\.id)), [], "the newest are all there")
        let newest = try XCTUnwrap(added.last { !$0.isStateChange && $0.cloudSyncState != .synced }, "a control")
        XCTAssertNotNil(log.first { $0.id == newest.id }?.mediaFilename, "the newest event that iCloud doesn't have has its photo")

        let named = log.flatMap(\.storedMediaNames), kept = try files(of: store)
        XCTAssertEqual(kept.subtracting(named), [], "files that no event names")
        XCTAssertEqual(Set(named).subtracting(kept), [], "files that an event names and that have gone")
        let bytes = Int64(kept.count * Self.bytesOfAFile)
        XCTAssertLessThanOrEqual(bytes, budget, "the photos keep to their limit")
        XCTAssertGreaterThan(bytes, budget * 9 / 10, "and no more goes than has to")
        let silent = log.filter { !$0.isStateChange && $0.cloudSyncState != .synced && $0.storedMediaNames.isEmpty
            && $0.mediaDiscarded != true && $0.mediaDiscardUnchecked != true }
        XCTAssertEqual(silent.count, 0, "photos that iCloud never had have gone, and their events say nothing of it")
        XCTAssertGreaterThan(log.count { $0.mediaDiscarded == true || $0.mediaDiscardUnchecked == true }, 20, "a control: some have gone")

        let next = EventStore()
        next.mediaBudgetForTesting = budget
        try await settled(next)
        XCTAssertEqual(next.events.map(\.id), log.map(\.id), "the next start has the same log")
        XCTAssertEqual(try files(of: next), kept, "and the same files")
        XCTAssertGreaterThan(written.count, 2 * kept.count, "a control: far more were written")
    }

    // MARK: - Helpers

    private func entry(_ at: Date) -> Event {
        Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .synced, stateChange: "settingsReset")
    }

    private func file(in store: EventStore) throws -> String {
        let name = "\(UUID().uuidString).jpg"
        try FileManager.default.createDirectory(at: store.mediaDirectory, withIntermediateDirectories: true)
        try Data(repeating: 0xD8, count: Self.bytesOfAFile).write(to: store.mediaDirectory.appendingPathComponent(name))
        return name
    }

    private func files(of store: EventStore) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: store.mediaDirectory.path).filter { $0.hasSuffix(".jpg") })
    }

    /// The limits have had their look, and their files are gone. A look can ask for another, and each queues its deletes: asked twice.
    private func settled(_ store: EventStore) async throws {
        for _ in 0..<2 {
            let idle = await Item265Rig.waitUntil(timeout: 20) { store.byteCapPruneIdleForTesting }
            XCTAssertTrue(idle, "the look at the photos' size is over - a control")
            store.drainIOForTesting()
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
