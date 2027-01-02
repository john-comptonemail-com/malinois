//
//  Item281CapMarkTests.swift
//  MalinoisTests
//
//  BACKLOG 281's fable-1, its marking half (Fable 5.2's review; the owner's "a", 2026-12-17): every unsynced file the
//  size limit removes, a flood record's photo or opening clip included, is marked on its event, so SECURITY.md's "marked
//  on its event" holds. Written before the change, red at that commit. The order in which the limit removes files was left as it was then; since 1.18 a flood's files go by
//  their age, like any other.
//

import XCTest
@testable import Malinois

@MainActor
final class Item281CapMarkTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem281CapMark")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The limit's order, pure: of the flood files it takes, the unsynced one is
    /// reported for its event's mark, and the synced one, which iCloud has, is not. Red: no flood file was reported.
    func testAnUnsyncedFloodFileTheLimitRemovesIsReported() {
        func flood(_ state: CloudSyncState) -> Event {
            var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: state)
            event.sustainedCount = 1
            return event
        }
        let still = flood(.pending), syncedFlood = flood(.synced), log = [syncedFlood, still]
        let order = EventStore.mediaToRemove(from: EventStore.mediaRows(of: log, bytes: [still.id: 3, syncedFlood.id: 2]), budget: 0)
        XCTAssertEqual(order.removed, [still.id, syncedFlood.id])
        XCTAssertEqual(order.notInICloud, [still.id], "the unsynced one, for its event's mark")
    }

    /// The store: an unsynced flood record's photo over the limit is removed and its record marked as owed iCloud's check
    /// of the loss (the store's default before the engine wires it), not yet as lost, which only that check may say
    /// (f6d8: either mark passed before), for a flood of one trigger and of eight, and so after a reload (f6r4: a loss
    /// marked at once above one trigger passed before). Red: removed with no mark.
    func testAnUnsyncedFloodPhotoTheLimitRemovesIsMarkedOnItsEvent() async throws {
        for count in [1, 8] {
            let store = EventStore()
            store.mediaBudgetForTesting = 10
            try FileManager.default.createDirectory(at: store.mediaDirectory, withIntermediateDirectories: true)
            var flood = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending)
            flood.sustainedCount = count
            flood.mediaFilename = "flood-photo-\(count).jpg"
            flood.primaryCamera = "front"
            try Data(count: 100).write(to: store.mediaDirectory.appendingPathComponent("flood-photo-\(count).jpg"))
            store.add(flood)
            let removed = await waitUntil(timeout: 3) { store.events.first { $0.id == flood.id }?.mediaFilename == nil }
            XCTAssertTrue(removed, "the limit removed the photo (\(count))")
            let event = try XCTUnwrap(store.events.first { $0.id == flood.id })
            XCTAssertEqual(event.mediaDiscardUnchecked, true, "owed iCloud's check of its loss (\(count))")
            XCTAssertNotEqual(event.mediaDiscarded, true, "not yet lost: iCloud may have it (\(count))")
            store.drainIOForTesting()
            let reloaded = try XCTUnwrap(EventStore().events.first { $0.id == flood.id }, "saved (\(count))")
            XCTAssertEqual(reloaded.mediaDiscardUnchecked, true, "and so after a reload (\(count))")
            XCTAssertNotEqual(reloaded.mediaDiscarded, true, "not lost after a reload (\(count))")
        }
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
