//
//  Item265SwitchesTests.swift
//  MalinoisTests
//
//  BACKLOG item 265's base, line 2 (the owner's ruling "1", 2026-11-28; the design docs/design/event-store-split.md):
//  the event store's test switches are a value each store is given when it is built, not statics every store in the
//  process shares, and the launch's sweep of waiting clips is handed the store's folder instead of reading the tests'
//  static folder off the main thread. Written before the change, red at its commit against compile-only stubs.
//

import Foundation
import XCTest
@testable import Malinois

@MainActor
final class Item265SwitchesTests: XCTestCase {
    /// The stores a test made: their queues are drained before the isolation's folder goes.
    private var stores: [EventStore] = []
    /// Folders a test made beside the isolation's own, removed at its end.
    private var extraFolders: [URL] = []

    // The async forms, so that they run on the main actor with the class's state, as Item180ReviewTests' do.
    override func setUp() async throws {
        try await super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265")
    }

    override func tearDown() async throws {
        for store in stores { store.drainIOForTesting() }
        stores = []
        for folder in extraFolders { try? FileManager.default.removeItem(at: folder) }
        extraFolders = []
        TestIsolation.tearDown()
        try await super.tearDown()
    }

    // MARK: - A store's switch reaches that store only

    /// Two stores, each with its own folder and records, one whose log saves fail: only that store says its log could
    /// not be saved, and the other's write is on disk. Red at its red commit: the stores still read the process-wide
    /// switch, which no test set, so neither failed.
    func testAStoresSwitchReachesThatStoreOnly() async throws {
        let failing = EventStore.SwitchesForTesting()
        failing.logSaveFails = true
        let first = makeStore(switches: failing)
        let secondFolder = try newFolder()
        let second = makeStore(in: secondFolder)
        let a = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        let b = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.power])
        first.add(a)
        second.add(b)
        first.drainIOForTesting()
        second.drainIOForTesting()
        let degraded = await eventually { first.persistDegraded }
        XCTAssertTrue(degraded, "the store whose switch is on says its log could not be saved")
        XCTAssertFalse(second.persistDegraded, "the other store does not")
        XCTAssertEqual(try savedIDs(in: secondFolder), [b.id], "the other store's write is on disk")
        XCTAssertFalse(try savedIDs(in: rootFolder()).contains(a.id), "the first store's is not")
    }

    /// Two stores built with no switches of their own each get a value of their own, every switch off: one turned on in
    /// one store stays off in the other. A value the initializer's default shared between stores would turn it on in
    /// both (gpt6.2-astra-3 on aca31bf).
    func testStoresBuiltWithoutSwitchesGetAValueEach() throws {
        let isolation = try rootFolder()
        let first = EventStore()
        stores.append(first)
        EventStore.rootOverrideForTesting = try newFolder()
        defer { EventStore.rootOverrideForTesting = isolation }
        let second = EventStore()
        stores.append(second)
        first.switchesForTesting.logSaveFails = true
        XCTAssertFalse(second.switchesForTesting.logSaveFails, "a switch turned on in one store is off in the other")
        XCTAssertFalse(first.switchesForTesting === second.switchesForTesting, "each store has a value of its own")
    }

    // MARK: - A switch is read when a write runs, not when it is queued

    /// The first write held on the file queue, a second queued behind it, the log's save failure turned on, the first let
    /// go: the second write fails, and the log on disk keeps the first record only. Red at its red commit: the store did
    /// not call the observer it was given, so the first write was never held, nor did it read the switch.
    func testASwitchIsReadWhenTheWriteRuns() async throws {
        let switches = EventStore.SwitchesForTesting()
        let held = DispatchSemaphore(value: 0)
        let reached = DispatchSemaphore(value: 0)
        let writes = WriteCount()
        let heldTooLong = TestFlag()
        switches.checkpointObserver = { _, _, _ in
            if writes.next() == 1 {   // the first write waits on the file queue until the test lets it go
                reached.signal()
                // Bounded (gpt6.2-astra-5 on aca31bf): an observer called while the switches' lock is held would keep
                // the test from setting the next switch, and the run would stand still to the runner's five minutes.
                if held.wait(timeout: .now() + 5) == .timedOut { heldTooLong.value = true }
            }
        }
        let store = makeStore(switches: switches)
        let first = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        let second = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.power])
        store.add(first)
        let wasHeld = waits(for: reached, seconds: 5)
        XCTAssertTrue(wasHeld, "the first write reached the observer the store was given")
        store.add(second)   // queued behind the held write
        switches.logSaveFails = true
        held.signal()
        store.drainIOForTesting()
        XCTAssertFalse(heldTooLong.value, "the test could not let the held write go: the observer held the switches' lock")
        let degraded = await eventually { store.persistDegraded }
        XCTAssertTrue(degraded, "the second write read the switch as it ran, and failed")
        let saved = try savedIDs(in: rootFolder())
        XCTAssertTrue(saved.contains(first.id), "the first record is on disk")
        XCTAssertFalse(saved.contains(second.id), "the second is not")
    }

    // MARK: - The launch's sweep reads the notes in the store's folder

    /// The launch's sweep of waiting clips, handed the store's folder and the camera's as two different folders while the
    /// tests' static folder points at a third, empty one: an old clip a note in the store's folder names stays, an old clip
    /// nothing names goes, and notes that cannot be read keep every clip. Red at its red commit, at its first assertion: the
    /// stub store ignored the switches that make its save of the clip refused (the sweep's own stub read the static folder,
    /// which its undo check's mutation shows this test catches too).
    func testTheLaunchSweepReadsTheNotesInTheStoresFolder() async throws {
        let waiting = try newFolder()   // the camera's folder of waiting clips
        let storeFolder = try rootFolder()
        let switches = EventStore.SwitchesForTesting()
        switches.pendingClipsFolder = waiting
        let store = makeStore(switches: switches)
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        store.add(event)
        store.drainIOForTesting()
        let named = try clip(in: waiting)
        switches.clipProtectionRefused = true   // iOS refuses the clip's protection: it stays waiting, named by its note
        let stored = await store.store(.clip(named), ext: "mov", attachingTo: event, camera: "rear", duration: 1)
        switches.clipProtectionRefused = false
        store.drainIOForTesting()
        XCTAssertNil(stored, "the save was refused: the clip waits, named by its note in the store's folder")
        let stray = try clip(in: waiting)
        let elsewhere = try newFolder()   // the tests' static folder, pointing at another, empty folder
        EventStore.rootOverrideForTesting = elsewhere
        defer { EventStore.rootOverrideForTesting = storeFolder }
        CameraController.sweepPendingClipsAtLaunch(storeFolder: storeFolder, in: waiting, now: Self.aMonthLater)
        XCTAssertTrue(exists(named), "the clip a note in the store's folder names stays")
        XCTAssertFalse(exists(stray), "the clip nothing names goes")

        let another = try clip(in: waiting)
        let attachments = storeFolder.appendingPathComponent("MediaAttachments")
        let notes = try FileManager.default.contentsOfDirectory(at: attachments, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        let note = try XCTUnwrap(notes.first, "the refused save's note")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: note.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: note.path) }
        CameraController.sweepPendingClipsAtLaunch(storeFolder: storeFolder, in: waiting, now: Self.aMonthLater)
        XCTAssertTrue(exists(named), "a note that cannot be read keeps the clip it names")
        XCTAssertTrue(exists(another), "and every other clip, since it might name any of them")
    }

    // MARK: - Helpers

    /// A store built in `folder` (the isolation's folder by default) with `switches`, every one off by default.
    private func makeStore(in folder: URL? = nil,
                           switches: EventStore.SwitchesForTesting = EventStore.SwitchesForTesting()) -> EventStore {
        let isolation = EventStore.rootOverrideForTesting
        if let folder { EventStore.rootOverrideForTesting = folder }
        defer { EventStore.rootOverrideForTesting = isolation }
        let store = EventStore(switchesForTesting: switches)
        stores.append(store)
        return store
    }

    /// The isolation's folder, where a store built with no folder named keeps its files.
    private func rootFolder() throws -> URL {
        try XCTUnwrap(EventStore.rootOverrideForTesting)
    }

    /// A new, empty folder of the test's own.
    private func newFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem265-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        extraFolders.append(folder)
        return folder
    }

    /// The IDs of the records in the log on disk in `folder`; none while there is no log.
    private func savedIDs(in folder: URL) throws -> [UUID] {
        let log = folder.appendingPathComponent("events.json")
        guard FileManager.default.fileExists(atPath: log.path) else { return [] }
        return try JSONDecoder().decode([Event].self, from: Data(contentsOf: log)).map(\.id)
    }

    /// A clip waiting in `folder`, named as the camera names its recordings.
    private func clip(in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(UUID().uuidString + ".mov")
        try Data(count: 4_096).write(to: url)
        return url
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// Waits on the calling thread for `semaphore`, at most `seconds`: the file queue's work it waits for needs no main
    /// thread.
    private nonisolated func waits(for semaphore: DispatchSemaphore, seconds: Double) -> Bool {
        semaphore.wait(timeout: .now() + seconds) == .success
    }

    /// Polls until `condition` holds, for at most three seconds.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// A launch a month and a day after the clips were recorded: past the sweep's month.
    private static var aMonthLater: Date { Date().addingTimeInterval(31 * 86_400) }
}

/// Counts the file queue's calls of an observer, from any thread.
private final class WriteCount: @unchecked Sendable {   // the lock is what makes its uses one at a time
    private let lock = NSLock()
    private var count = 0

    /// The count after this call: 1 for the first.
    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}
