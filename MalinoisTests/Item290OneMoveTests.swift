//
//  Item290OneMoveTests.swift
//  MalinoisTests
//
//  A finished clip stays where the camera left it until its note is complete, and one move puts it into the media folder (ADR 0037). Until 1.18 it was moved
//  twice, and a stop between the two left it where no start looked: its event had no clip, and the clip was deleted after 30 days. Now a stop leaves it
//  waiting, as a save that iOS refused does, or in its place, and a start finishes either. The stand-in for the stop is the store's switch that stops the
//  writer before it replaces a file, here the clip's note, and a copy of the whole folder in the middle of a save. Written before the change, red at
//  that commit unless marked a guard.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290OneMoveTests: XCTestCase {
    private let switches = EventStore.SwitchesForTesting()
    private var root: URL!, waiting: URL!
    private var stores: [EventStore] = []

    override func setUp() async throws {
        try await super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290OneMove")
        root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        waiting = root.appendingPathComponent("Waiting", isDirectory: true)
        try FileManager.default.createDirectory(at: waiting, withIntermediateDirectories: true)
        switches.pendingClipsFolder = waiting
    }

    override func tearDown() async throws {
        for store in stores { store.drainIOForTesting() }
        stores = []
        TestIsolation.tearDown()
        try await super.tearDown()
    }

    /// The save is cut off as it completes the clip's note. The next start has the clip in its event, with its camera, its length and its small picture, and asks for
    /// an upload. Red: the clip stood between its two moves, and nothing looked there.
    func testAClipWhoseNoteWasCutOffIsInItsEventAtTheNextStart() async throws {
        let store = store(), event = event(in: store, .synced)
        let film = try await Item154ClipThumbnailTests.clip(seconds: 0.4, blocks: { _ in [Item154ClipThumbnailTests.subject] })
        let clip = waiting.appendingPathComponent(UUID().uuidString + ".mov")
        try FileManager.default.moveItem(at: film, to: clip)
        let saved = await cutOff { await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "rear", duration: 0.4) }
        XCTAssertNil(saved, "not saved - a control")
        XCTAssertEqual(try inBetween(), [], "nothing between two moves")

        let next = self.store()
        var asked = false
        next.mediaAttachedLate = { asked = true }
        await eventually { logged(event, in: next)?.mediaFilename != nil }
        let found = try XCTUnwrap(logged(event, in: next))
        XCTAssertNotNil(found.mediaFilename.flatMap { size($0, in: next) }, "the clip is in its event")
        XCTAssertEqual(found.primaryCamera, "rear")
        XCTAssertEqual(found.primaryDuration, 0.4)
        XCTAssertNotNil(found.thumbnailData, "with its small picture")
        XCTAssertEqual(found.cloudSyncState, .pending, "it waits for iCloud again")
        XCTAssertTrue(asked, "and its upload is asked for")
    }

    /// Malinois is stopped just before the clip is put into its place: a store on the folder as it was then has the clip in its event, and nothing stood between two
    /// moves. Red: something did, and it was lost.
    func testAStopInTheMiddleOfASaveLosesNoClip() async throws {
        let store = store(), event = event(in: store), clip = try clip()
        let copy = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent + "-stopped", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: copy) }
        let folder = try XCTUnwrap(root)
        switches.stagedCopy = { _ in try? FileManager.default.copyItem(at: folder, to: copy) }
        let saved = await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: 1)
        XCTAssertNotNil(saved, "saved where nothing stopped it - a control")
        switches.stagedCopy = nil

        XCTAssertEqual(try inBetween(copy), [], "nothing between two moves")
        EventStore.rootOverrideForTesting = copy
        let stopped = EventStore.SwitchesForTesting()
        stopped.pendingClipsFolder = copy.appendingPathComponent("Waiting", isDirectory: true)
        let next = EventStore(switchesForTesting: stopped)
        EventStore.rootOverrideForTesting = folder   // which the end of the test clears
        await eventually { logged(event, in: next)?.mediaFilename != nil }
        XCTAssertNotNil(logged(event, in: next)?.mediaFilename.flatMap { size($0, in: next) }, "the clip is in its event")
        next.drainIOForTesting()
    }

    /// Two cameras, the front's clip through and the rear's cut off: at the next start each is in its own place, and none is there twice. Red: the front's alone.
    func testOfTwoCamerasTheOneThatWasCutOffIsAddedAtTheNextStart() async throws {
        let store = store(), front = try clip(), rear = try clip()
        var event = event(in: store)
        let through = await store.store(.clip(front), ext: "mov", attachingTo: event, camera: "front", duration: 1)
        (event.mediaFilename, event.primaryCamera) = (try XCTUnwrap(through).filename, "front")
        store.update(event)
        let cut = await cutOff { await store.store(.clip(rear), ext: "mov", attachingTo: event, secondary: true, camera: "rear", duration: 1) }
        XCTAssertNil(cut, "a control")

        let next = self.store()
        await eventually { logged(event, in: next)?.secondaryMediaFilename != nil }
        let found = try XCTUnwrap(logged(event, in: next))
        XCTAssertEqual(found.mediaFilename, event.mediaFilename, "the front's stays")
        XCTAssertEqual(found.secondaryCamera, "rear")
        XCTAssertNotNil(found.secondaryMediaFilename.flatMap { size($0, in: next) })
        XCTAssertNotEqual(found.mediaFilename, found.secondaryMediaFilename)
        XCTAssertEqual(try media(), 2, "two clips, each once")
    }

    /// The next start is cut off at the same place: the clip still waits, whole, and the start after that puts it away. Red: it was gone from where it waited.
    func testASecondStopLosesNothing() async throws {
        let store = store(), event = event(in: store), clip = try clip()
        _ = await cutOff { await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: 1) }
        let switches = switches
        switches.stagedCopy = { _ in switches.killBeforeReplacing = true }   // behind this start's first note
        let second = self.store()
        second.drainIOForTesting()
        XCTAssertTrue(switches.killBeforeReplacing, "it came as far as the second note - a control")
        (switches.stagedCopy, switches.killBeforeReplacing) = (nil, false)
        XCTAssertNil(logged(event, in: second)?.mediaFilename, "not yet - a control")
        XCTAssertEqual(try? Data(contentsOf: clip).count, 4_096, "it waits, whole")

        let third = self.store()
        await eventually { logged(event, in: third)?.mediaFilename != nil }
        XCTAssertNotNil(logged(event, in: third)?.mediaFilename.flatMap { size($0, in: third) })
    }

    /// The same after a month without a start, the event in the journal alone: neither the camera's clean-up nor the store's own takes the clip before it is put away.
    /// Red: both dates were a month old, and the clean-up took note and clip.
    func testAClipThatWaitedAMonthIsNotCleanedAway() async throws {
        let store = store(), event = event(in: store), clip = try clip()
        _ = await cutOff { await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: 1) }
        try await Task.sleep(for: .milliseconds(200))   // the first store is done with its journal
        store.drainIOForTesting()
        try Data("[]".utf8).write(to: root.appendingPathComponent("events.json"))
        try XCTUnwrap(EventStore.journalLine(for: event)).write(to: root.appendingPathComponent("events.journal"))
        let monthAgo = Date().addingTimeInterval(-31 * 86_400)
        for folder in [try XCTUnwrap(waiting), root.appendingPathComponent("MediaAttachments")] {
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                try FileManager.default.setAttributes([.modificationDate: monthAgo], ofItemAtPath: folder.appendingPathComponent(name).path)
            }
        }
        CameraController.sweepPendingClipsAtLaunch(storeFolder: root, in: waiting)

        let next = self.store()
        await eventually { logged(event, in: next)?.mediaFilename != nil }
        XCTAssertNotNil(logged(event, in: next)?.mediaFilename.flatMap { size($0, in: next) })
    }

    /// A clip that isn't as long as its note says, in the moment before it is put away, isn't: the note and the clip stay where they are. Red: the clip had left
    /// where it waited; the older test has a photo alone.
    func testAClipThatIsCutShortIsNotPutAway() async throws {
        let store = store(), event = event(in: store), clip = try clip()
        switches.stagedCopy = { ready in try? Data(count: 100).write(to: ready) }
        let saved = await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: 1)
        XCTAssertNil(saved)
        XCTAssertEqual(try media(), 0, "nothing is in the media folder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.path), "the clip waits")
        let notes = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("MediaAttachments").path)
        XCTAssertEqual(notes.map { ($0 as NSString).pathExtension }, ["json"], "with its note")
    }

    /// The next start takes what is left of such a clip, since some of it is better than none, and its event says that the recording is partial, at the start after that too.
    /// One that is as long as its note says has no such words. Red: it stood there as a whole one.
    func testAClipThatLostItsEndSaysSo() async throws {
        for isShort in [true, false] {
            let store = store(), event = event(in: store), clip = try clip()
            if isShort {
                switches.stagedCopy = { ready in try? Data(count: 100).write(to: ready) }
                _ = await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: 1)
                switches.stagedCopy = nil
            } else { _ = await cutOff { await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: 1) } }
            for start in 1...2 {
                let next = self.store()
                await eventually { logged(event, in: next)?.mediaFilename != nil }
                let found = try XCTUnwrap(logged(event, in: next))
                XCTAssertEqual(found.mediaFilename.flatMap { size($0, in: next) }, isShort ? 100 : 4_096, "start \(start)")
                XCTAssertEqual(found.captureFailuresByCamera, isShort ? ["front": CaptureFailureReason.clipPartial.rawValue] : nil, "start \(start)")
                next.drainIOForTesting()
            }
        }
    }

    /// An event that is gone, one whose place is filled, and one whose files the size limit took: no clip is added at the next start, no event is made for one, and no
    /// upload is asked for. A guard.
    func testAClipWhoseEventTakesNoneIsAttachedNowhere() async throws {
        for what in ["gone", "filled", "taken by the limit"] {
            let store = store(), event = event(in: store), clip = try clip()
            _ = await cutOff { await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: 1) }
            store.drainIOForTesting()
            var changed = event
            if what == "filled" { (changed.mediaFilename, changed.primaryCamera) = ("another.jpg", "front") }
            if what == "taken by the limit" { changed.mediaDiscarded = true }
            try JSONEncoder().encode(what == "gone" ? [] : [changed]).write(to: root.appendingPathComponent("events.json"))
            try? FileManager.default.removeItem(at: root.appendingPathComponent("events.journal"))

            let next = self.store()
            var asked = false
            next.mediaAttachedLate = { asked = true }
            await eventually { !FileManager.default.fileExists(atPath: clip.path) }   // the retry has saved it
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(next.events, what == "gone" ? [] : [changed], what)
            XCTAssertFalse(asked, what)
            next.drainIOForTesting()
        }
    }

    /// The log is damaged at that start, with nothing in it that can be read: the clip is attached nowhere, and it isn't deleted. Red: it stood between its two moves.
    func testADamagedLogCostsNoClip() async throws {
        let store = store(), event = event(in: store), clip = try clip()
        _ = await cutOff { await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: 1) }
        store.drainIOForTesting()
        try Data("damaged".utf8).write(to: root.appendingPathComponent("events.json"))
        try? FileManager.default.removeItem(at: root.appendingPathComponent("events.journal"))
        let next = self.store()
        await eventually { !FileManager.default.fileExists(atPath: clip.path) }
        next.drainIOForTesting()
        XCTAssertTrue(next.logWasQuarantined, "a control")
        XCTAssertEqual(next.events, [])
        XCTAssertEqual(try media(), 1, "the clip is kept")
    }

    // MARK: - Helpers

    private func store() -> EventStore {
        let store = EventStore(switchesForTesting: switches)
        stores.append(store)
        return store
    }

    private func event(in store: EventStore, _ state: CloudSyncState = .localOnly) -> Event {
        let at = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded() - 60)
        let event = Event(startDate: at, endDate: at.addingTimeInterval(1), triggeredSensors: [.motion], cloudSyncState: state)
        store.add(event)
        store.drainIOForTesting()
        return event
    }

    /// A clip waiting where the camera leaves its recordings.
    private func clip() throws -> URL {
        let url = waiting.appendingPathComponent(UUID().uuidString + ".mov")
        try Data(count: 4_096).write(to: url)
        return url
    }

    /// `save` with the writer stopped before it replaces a file: the first note of a save is new, and its second replaces it.
    private func cutOff(_ save: () async -> EventStore.StoredMedia?) async -> EventStore.StoredMedia? {
        switches.killBeforeReplacing = true
        defer { switches.killBeforeReplacing = false }
        return await save()
    }

    private func logged(_ event: Event, in store: EventStore) -> Event? { store.events.first { $0.id == event.id } }

    private func size(_ name: String, in store: EventStore) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: store.mediaDirectory.appendingPathComponent(name).path)[.size] as? NSNumber)?.intValue
    }

    private func media() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Media").path).count }

    /// What stands between two moves, in the notes' folder.
    private func inBetween(_ folder: URL? = nil) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: (folder ?? root).appendingPathComponent("MediaAttachments").path).filter { $0.hasSuffix(".pending") }
    }

    /// Waits until `condition` holds, for at most five seconds.
    private func eventually(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }
}
