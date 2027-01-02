import XCTest
@testable import Malinois

/// Item 140's A1 (gpt6-astra-1 in the top-down review of 1.8 (73)): the byte-limit cleanup takes a snapshot of each
/// event's media, measures the files off the main actor, then deletes. A late capture that attached to a synced event
/// while the files were measured (`EvidenceCapturePipeline.preserveLate`: the file, `updateAndReopenForReupload`) was
/// deleted with the event's other media, and its loss went unmarked: the snapshot still said the event was synced.
/// The first test is gpt6-astra's probe, adapted.
@MainActor
final class Item140CleanupRaceTests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem140")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    /// A synced event, `secondsAgo` old, with one 100-byte file from the front camera.
    private func syncedEvent(in store: EventStore, secondsAgo: TimeInterval) throws -> Event {
        let start = Date().addingTimeInterval(-secondsAgo)
        var event = Event(startDate: start, endDate: start, triggeredSensors: [.motion], cloudSyncState: .synced)
        let name = UUID().uuidString + ".jpg"
        event.mediaFilename = name
        event.primaryCamera = "front"
        try Data(count: 100).write(to: store.mediaDirectory.appendingPathComponent(name))
        return event
    }

    /// What `preserveLate` does when the rear camera's capture lands late: the file, then `updateAndReopenForReupload`
    /// (one write since item 155's S1).
    private func attachLateRear(to id: UUID, in store: EventStore) throws -> String {
        let name = UUID().uuidString + ".jpg"
        try Data(count: 100).write(to: store.mediaDirectory.appendingPathComponent(name))
        var current = try XCTUnwrap(store.events.first { $0.id == id })
        current.secondaryMediaFilename = name
        current.secondaryCamera = "rear"
        store.updateAndReopenForReupload(current)
        return name
    }

    /// Holds the cleanup's pass once its files are measured, until `hold` is cleared.
    private func holdAfterMeasuring(_ store: EventStore, measured: TestFlag, hold: TestFlag) {
        store.mediaMeasuredForTesting = {
            measured.value = true
            while hold.value { try? await Task.sleep(nanoseconds: 10_000_000) }
        }
    }

    private func media(of id: UUID, in store: EventStore) -> [String] {
        guard let event = store.events.first(where: { $0.id == id }) else { return [] }
        return [event.mediaFilename, event.secondaryMediaFilename].compactMap { $0 }
    }

    private func fileExists(_ name: String, in store: EventStore) -> Bool {
        FileManager.default.fileExists(atPath: store.mediaDirectory.appendingPathComponent(name).path)
    }

    /// An event `secondsAgo` old whose photo has never reached iCloud: 100 bytes, from the front camera.
    private func pendingEvent(in store: EventStore, secondsAgo: TimeInterval) throws -> Event {
        var event = try syncedEvent(in: store, secondsAgo: secondsAgo)
        event.cloudSyncState = .pending
        return event
    }

    /// Whether the record still names the event's photo and the photo is there, once the store's file work is done.
    private func hasItsPhoto(_ event: Event, in store: EventStore) -> Bool {
        store.drainIOForTesting()
        guard let name = event.mediaFilename else { return false }
        return media(of: event.id, in: store) == [name] && fileExists(name, in: store)
    }

    /// gpt6-astra's probe: one synced event over a 10-byte limit gains a late rear capture while its files are
    /// measured. The limit still takes it (a storage emergency), but on the record: evidence that never uploaded is
    /// never deleted unmarked.
    func testALateCaptureTheLimitTakesIsMarkedLost() async throws {
        let store = EventStore(switchesForTesting: switches)
        store.mediaBudgetForTesting = 10
        let event = try syncedEvent(in: store, secondsAgo: 0)
        let measured = TestFlag()
        let hold = TestFlag(true)
        holdAfterMeasuring(store, measured: measured, hold: hold)
        defer { hold.value = false; store.mediaMeasuredForTesting = nil; store.drainIOForTesting() }
        store.add(event)
        let entered = await waitUntil(timeout: 3) { measured.value }
        XCTAssertTrue(entered)
        let rear = try attachLateRear(to: event.id, in: store)
        XCTAssertEqual(store.events.first?.cloudSyncState, .pending)
        hold.value = false
        let cleaned = await waitUntil(timeout: 3) { media(of: event.id, in: store).isEmpty }
        XCTAssertTrue(cleaned, "the limit takes the event's media")
        store.drainIOForTesting()
        XCTAssertFalse(fileExists(rear, in: store))
        // Since item 166's codex-24 (the owner's option (b)) the loss is on the record as a check owed, and marked once
        // iCloud, asked at the engine's sweep (no engine here), holds none of the capture's files.
        XCTAssertEqual(store.events.first?.mediaDiscardUnchecked, true,
                       "never-uploaded rear evidence must not disappear without the loss on the record")
        store.resolveDiscardCheck(event.id, landed: [], epoch: nil)
        XCTAssertEqual(store.events.first?.mediaDiscarded, true, "marked once iCloud holds none of it")
    }

    /// The same race where the limit has room: the oldest of three synced events, chosen while the files were
    /// measured, gains a late rear capture. It is judged again as it is now, a pending event, so the next pass
    /// frees the two newer synced events instead, and the changed event keeps both its files.
    func testALateCaptureOnAnEventChosenForCleanupIsKept() async throws {
        let store = EventStore(switchesForTesting: switches)
        store.mediaBudgetForTesting = 250
        let oldest = try syncedEvent(in: store, secondsAgo: 30)
        let middle = try syncedEvent(in: store, secondsAgo: 20)
        let newest = try syncedEvent(in: store, secondsAgo: 10)
        let measured = TestFlag()
        let hold = TestFlag(true)
        holdAfterMeasuring(store, measured: measured, hold: hold)
        defer { hold.value = false; store.mediaMeasuredForTesting = nil; store.drainIOForTesting() }
        store.add(oldest)
        store.add(middle)
        store.add(newest)
        let entered = await waitUntil(timeout: 3) { measured.value }
        XCTAssertTrue(entered)
        let rear = try attachLateRear(to: oldest.id, in: store)
        hold.value = false
        let settled = await waitUntil(timeout: 3) {
            media(of: middle.id, in: store).isEmpty && media(of: newest.id, in: store).isEmpty
        }
        XCTAssertTrue(settled, "the next pass frees the two newer synced events")
        store.drainIOForTesting()
        XCTAssertEqual(media(of: oldest.id, in: store), [try XCTUnwrap(oldest.mediaFilename), rear],
                       "the event that changed while its files were measured keeps both files")
        XCTAssertTrue(fileExists(rear, in: store))
        XCTAssertTrue(fileExists(try XCTUnwrap(oldest.mediaFilename), in: store))
        XCTAssertNil(store.events.first { $0.id == oldest.id }?.mediaDiscarded)
    }

    /// An event that did not change while the files were measured is freed by the same pass, as before: the check
    /// defers only what changed.
    func testAnUnchangedEventIsFreedByTheSamePass() async throws {
        let store = EventStore(switchesForTesting: switches)
        store.mediaBudgetForTesting = 150
        let oldest = try syncedEvent(in: store, secondsAgo: 20)
        let newest = try syncedEvent(in: store, secondsAgo: 10)
        var passes = 0
        store.mediaMeasuredForTesting = { passes += 1 }
        defer { store.mediaMeasuredForTesting = nil; store.drainIOForTesting() }
        store.add(oldest)
        store.add(newest)
        let freed = await waitUntil(timeout: 3) { media(of: oldest.id, in: store).isEmpty }
        XCTAssertTrue(freed)
        XCTAssertEqual(passes, 1, "one pass measured and freed it")
        XCTAssertEqual(media(of: newest.id, in: store).count, 1)
        XCTAssertNil(store.events.first { $0.id == oldest.id }?.mediaDiscarded, "synced media is a cache, not a loss")
    }

    // MARK: - BACKLOG 290: an upload beside the storage limit, and what changes while the photos are measured

    /// A photo that is being uploaded stays until its upload has ended, and until then no other photo goes in its place: an older
    /// one that never reached iCloud exists nowhere else (BACKLOG 290, the audit's 207). The same for an upload that begins while
    /// the limit measures the files: its photo would be neither in iCloud nor on the iPhone (208).
    func testAnUploadsPhotoStaysAndNoOtherGoesInItsPlace() async throws {
        let store = EventStore(switchesForTesting: switches)
        store.mediaBudgetForTesting = 150
        let older = try pendingEvent(in: store, secondsAgo: 20)
        let newer = try pendingEvent(in: store, secondsAgo: 10)
        let measured = TestFlag()
        let hold = TestFlag()
        defer { hold.value = false; store.mediaMeasuredForTesting = nil; store.drainIOForTesting() }
        store.beginUpload(newer.id)
        store.add(older)
        store.add(newer)
        let looked = await waitUntil(timeout: 3) { store.byteCapPruneIdleForTesting }
        XCTAssertTrue(looked, "the limit has looked - a control")
        XCTAssertTrue(hasItsPhoto(older, in: store), "over the limit only by the upload: the older photo exists nowhere else")
        XCTAssertTrue(hasItsPhoto(newer, in: store), "the photo being uploaded")
        store.setSyncState(.synced, for: newer.id)
        store.endUpload(newer.id)
        let freed = await waitUntil(timeout: 3) { media(of: newer.id, in: store).isEmpty }
        XCTAssertTrue(freed, "its upload ended, the photo iCloud has is the one that goes")
        XCTAssertTrue(hasItsPhoto(older, in: store), "and the older one stays")

        store.mediaBudgetForTesting = 10
        hold.value = true
        holdAfterMeasuring(store, measured: measured, hold: hold)
        store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))   // the limit looks again
        let entered = await waitUntil(timeout: 3) { measured.value }
        XCTAssertTrue(entered, "the files are measured - a control")
        store.beginUpload(older.id)
        hold.value = false
        let decided = await waitUntil(timeout: 3) { store.byteCapPruneIdleForTesting }
        XCTAssertTrue(decided, "the limit has decided - a control")
        XCTAssertTrue(hasItsPhoto(older, in: store), "its upload began while the files were measured")
        store.endUpload(older.id)
        let gone = await waitUntil(timeout: 3) { media(of: older.id, in: store).isEmpty }
        XCTAssertTrue(gone, "with no upload the limit takes it - a control")
    }

    /// Two photos that are nowhere else, room for one, and the newer one's upload begins while the limit measures the files, as it does after each photo: nothing goes until
    /// that upload ends, and then the photo that iCloud has by now. The same where it began and ended meanwhile. Red: the older one went at once, the only copy of it.
    func testAnUploadThatBeginsWhileTheFilesAreMeasuredCostsNoOtherPhoto() async throws {
        for endsMeanwhile in [false, true] {
            let store = EventStore(switchesForTesting: switches), measured = TestFlag(), hold = TestFlag(true)
            store.mediaBudgetForTesting = 150
            let older = try pendingEvent(in: store, secondsAgo: 20), newer = try pendingEvent(in: store, secondsAgo: 10)
            holdAfterMeasuring(store, measured: measured, hold: hold)
            defer { hold.value = false; store.mediaMeasuredForTesting = nil; store.drainIOForTesting() }
            store.add(older)
            store.add(newer)
            let entered = await waitUntil(timeout: 3) { measured.value }
            XCTAssertTrue(entered, "the files are measured - a control")
            store.beginUpload(newer.id)
            func itEnds() {
                store.setSyncState(.synced, for: newer.id)
                store.endUpload(newer.id)
            }
            if endsMeanwhile { itEnds() }
            hold.value = false
            let decided = await waitUntil(timeout: 3) { store.byteCapPruneIdleForTesting }
            XCTAssertTrue(decided, "the limit has decided - a control")
            XCTAssertTrue(hasItsPhoto(older, in: store), "it exists nowhere else, ended meanwhile: \(endsMeanwhile)")
            if !endsMeanwhile {
                XCTAssertTrue(hasItsPhoto(newer, in: store), "its upload runs")
                itEnds()
            }
            let freed = await waitUntil(timeout: 3) { media(of: newer.id, in: store).isEmpty }
            XCTAssertTrue(freed, "the one that iCloud has goes")
            XCTAssertTrue(hasItsPhoto(older, in: store))
        }
    }

    /// iCloud's copies are found gone (its encrypted data was reset) while the limit measures the files: the photo on the iPhone
    /// is the only one left, so if the limit still takes it, the record says that its loss is to be checked (BACKLOG 290, the
    /// audit's 209). And the photo goes only once a saved log no longer names it: the save fails here, as on a full iPhone, and a
    /// start after it would read a log that names a deleted photo (210).
    func testAPhotoICloudNoLongerHasIsMarkedAndGoesOnlyOnceTheLogIsSaved() async throws {
        let store = EventStore(switchesForTesting: switches)
        store.mediaBudgetForTesting = 10
        let event = try syncedEvent(in: store, secondsAgo: 0)
        let name = try XCTUnwrap(event.mediaFilename)
        let measured = TestFlag()
        let hold = TestFlag(true)
        store.mediaMeasuredForTesting = { [switches] in
            measured.value = true
            while hold.value { try? await Task.sleep(nanoseconds: 10_000_000) }
            store.drainIOForTesting()   // what was saved until now is: only the limit's own save fails
            switches.logSaveFails = true
        }
        defer {
            hold.value = false
            store.mediaMeasuredForTesting = nil
            switches.logSaveFails = false
            store.drainIOForTesting()
        }
        store.add(event)
        let entered = await waitUntil(timeout: 3) { measured.value }
        XCTAssertTrue(entered, "the files are measured - a control")
        store.requeueAllForReupload()
        hold.value = false
        let decided = await waitUntil(timeout: 3) { store.byteCapPruneIdleForTesting }
        XCTAssertTrue(decided, "the limit has decided - a control")
        XCTAssertEqual(media(of: event.id, in: store), [], "the limit takes the photo - a control")
        XCTAssertEqual(store.events.first?.mediaDiscardUnchecked, true, "the record says that its loss is to be checked")
        store.drainIOForTesting()
        XCTAssertTrue(fileExists(name, in: store), "the log on the iPhone still names it, so the photo is there")
        switches.logSaveFails = false
        store.flush()
        store.drainIOForTesting()
        XCTAssertFalse(fileExists(name, in: store), "it goes with the save that lands - a control")
    }

    // MARK: - Item 155's T1: the checkpoint observer hook across threads (BACKLOG 163, step 12)

    /// Tests set and clear `switches.checkpointObserver` on the main thread, and every snapshot write
    /// calls it on the store's I/O queue. Read there, it was a data race: 1.8.2's step 1 gate caught it twice
    /// (`tsan-79-8e2810f.log`), when a tearDown cleared the hook while a store was still writing; the store now reads it
    /// on the main actor, when it queues the write. Since 1.15 every switch is also read under its value's own lock (ADR
    /// 0108), so a read on the queue would no longer be a race ThreadSanitizer reports (gpt6.2-astra-8 on aca31bf). This
    /// drives the real path, snapshot writes in flight while the hook changes; the counts at its end check the timing:
    /// each observer sees exactly the writes queued while it was set.
    func testTheCheckpointObserverCanChangeWhileTheStoreWrites() {
        let store = EventStore(switchesForTesting: switches)
        let observer: @Sendable (URL, [Event], Data) -> Void = { _, _, _ in }
        for i in 0..<200 {
            store.flush()
            switches.checkpointObserver = i.isMultiple(of: 2) ? observer : nil
        }
        store.drainIOForTesting()
        switches.checkpointObserver = nil
        XCTAssertNil(switches.checkpointObserver)
    }

    /// A write calls the observer that was set when the write was queued, never one set while it waited:
    /// Item152IdentityFailureTests sets its observer after a sweep whose writes may still be queued, and must see
    /// only its own. The first observer holds the I/O queue inside the first write while a second write is queued
    /// under it, then the second observer is set and a third write queued.
    func testTheCheckpointObserverSeesOnlyWritesQueuedAfterItWasSet() {
        let store = EventStore(switchesForTesting: switches)
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let first = CallCount()
        let second = CallCount()
        switches.checkpointObserver = { _, _, _ in
            if first.record() == 1 { entered.signal(); release.wait() }
        }
        store.flush()
        XCTAssertEqual(entered.wait(timeout: .now() + 3), .success, "the first write reached its observer")
        store.flush()
        switches.checkpointObserver = { _, _, _ in second.record() }
        store.flush()
        release.signal()
        store.drainIOForTesting()
        switches.checkpointObserver = nil
        XCTAssertEqual(first.count, 2, "the first observer saw the two writes queued while it was set")
        XCTAssertEqual(second.count, 1, "the second saw only the write queued after it was set")
    }
}

/// Counts a hook's calls, which come on the store's I/O queue, behind a lock.
private final class CallCount: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    var count: Int { lock.withLock { calls } }

    @discardableResult
    func record() -> Int {
        lock.withLock {
            calls += 1
            return calls
        }
    }
}
