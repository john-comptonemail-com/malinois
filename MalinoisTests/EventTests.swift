//
//  EventTests.swift
//  MalinoisTests
//

import XCTest
import UIKit
import AVFoundation
@testable import Malinois

final class EventTests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()

    // Every store these tests build keeps a folder of its own (item 84) — they used to build
    // theirs in the test host's real log, seeding it with hundreds of test records.
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisEventTests")
    }

    override func tearDown() {
        TestIsolation.tearDownFolderAndFlags()
        super.tearDown()
    }

    // MARK: - Crash-consistent media attachment recovery

    /// A real movie: storage-only byte stubs cannot catch AVFoundation
    /// refusing a temporary filename or loss of playable duration during publication.
    /// Shared with the pipeline investigation so duration assertions use actual media.
    nonisolated static func playableClip(at url: URL, frames: Int) async throws {
        try await Task.detached(priority: .utility) { try await writePlayableClip(at: url, frames: frames) }.value
    }

    nonisolated private static func writePlayableClip(at url: URL, frames: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                                          kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            let deadline = Date().addingTimeInterval(5)
            while !input.isReadyForMoreMediaData, writer.status == .writing, Date() < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            guard input.isReadyForMoreMediaData else { throw CocoaError(.fileWriteUnknown) }
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32ARGB, nil, &buffer), kCVReturnSuccess)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels))
            memset(base, Int32(80 + frame), CVPixelBufferGetBytesPerRow(pixels) * 64)
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(frame), timescale: 10)))
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 10))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    @MainActor
    func testRecoverablePlayableClipKeepsThumbnailBytesAndDuration() async throws {
        try await assertPlayableRecovery(frames: 30)
    }

    @MainActor
    func testRecoverableShortClipKeepsThumbnailBytesAndDuration() async throws {
        try await assertPlayableRecovery(frames: 4)
    }

    @MainActor
    func testPartialMovieIssueSurvivesRecoveryBeforeEngineAttachment() async throws {
        try await assertPlayableRecovery(frames: 4, issue: .clipPartial)
    }

    @MainActor
    func testPublicationCannotUndoDiscardOrReplaceAnotherAttachment() async throws {
        let events = [logEntry(10), logEntry(20)]
        let store = try recoveryFixture(events)
        defer { store.attachmentPublishedForTesting = nil; store.drainIOForTesting() }
        for (event, discard) in zip(events, [true, false]) {
            var published = false
            store.attachmentPublishedForTesting = { _, _ in
                published = true
                var changed = event
                if discard { changed.mediaDiscarded = true }
                else { changed.mediaFilename = "newer.jpg" }
                store.update(changed)
            }
            let saved = await store.store(.still(Data([1, 2, 3])), ext: "jpg", attachingTo: event, camera: "front")
            XCTAssertTrue(published, "exercise the suspended publication, not an earlier refusal")
            XCTAssertNil(saved, "the returned file cannot overwrite a decision made during publication")
            let current = try XCTUnwrap(store.events.first { $0.id == event.id })
            XCTAssertEqual(current.mediaDiscarded == true, discard)
            XCTAssertEqual(current.mediaFilename, discard ? nil : "newer.jpg")
            store.attachmentPublishedForTesting = nil
        }
    }

    @MainActor
    private func assertPlayableRecovery(frames: Int, issue: CaptureFailureReason? = nil) async throws {
        let event = logEntry(10)
        let store = try recoveryFixture([event])
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let source = root.appendingPathComponent("playable.mov")
        try await Self.playableClip(at: source, frames: frames)
        let original = try Data(contentsOf: source)
        let sourceThumbnail = await Task.detached { CameraController.videoThumbnail(from: source) }.value
        XCTAssertNotNil(sourceThumbnail, "the source itself must be decodable")
        let originalDuration = try await AVURLAsset(url: source).load(.duration).seconds
        XCTAssertEqual(originalDuration, Double(frames) / 10, accuracy: 0.05)
        let result = await store.store(.clip(source), ext: "mov", attachingTo: event, camera: "front",
                                       duration: originalDuration, captureIssue: issue?.rawValue)
        let saved = try XCTUnwrap(result)
        XCTAssertNotNil(saved.thumbnail, "the recoverable save must preserve a playable clip's preview")
        let destination = root.appendingPathComponent("Media").appendingPathComponent(saved.filename)
        XCTAssertEqual(try Data(contentsOf: destination), original, "publication must not truncate or rewrite the movie")
        let savedDuration = try await AVURLAsset(url: destination).load(.duration).seconds
        XCTAssertEqual(savedDuration, originalDuration, accuracy: 0.001)
        let reopened = EventStore(switchesForTesting: switches)
        let recovered = try XCTUnwrap(reopened.events.first { $0.id == event.id })
        XCTAssertNotNil(recovered.thumbnailData, "recovery must retain the preview before any engine attachment")
        XCTAssertEqual(recovered.thumbnailData, saved.thumbnail)
        XCTAssertEqual(recovered.primaryDuration, originalDuration)
        XCTAssertEqual(recovered.captureFailuresByCamera?["front"], issue?.rawValue)
        store.drainIOForTesting()
        reopened.drainIOForTesting()
    }

    @MainActor
    private func recoveryFixture(_ events: [Event]) throws -> EventStore {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(events).write(to: root.appendingPathComponent("events.json"))
        return EventStore(switchesForTesting: switches)
    }

    @MainActor
    func testRecoveryAttachesSavedPrimaryWithoutEngineUpdate() async throws {
        var event = logEntry(10)
        event.cloudSyncState = .localOnly
        event.wrongPINCount = 3
        event.captureFailure = "interrupted"
        let unrelated = logEntry(20)
        let store = try recoveryFixture([event, unrelated])
        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).jpegData(withCompressionQuality: 0.7) {
            $0.cgContext.setFillColor(UIColor.red.cgColor)
            $0.cgContext.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let saved = await store.store(.still(bytes), ext: "jpg", attachingTo: event, camera: "rear")
        let media = try XCTUnwrap(saved)
        let reloaded = EventStore(switchesForTesting: switches)
        let recovered = try XCTUnwrap(reloaded.events.first { $0.id == event.id })
        XCTAssertEqual(recovered.mediaFilename, media.filename)
        XCTAssertEqual(recovered.primaryCamera, "rear")
        XCTAssertEqual(recovered.thumbnailData, media.thumbnail)
        XCTAssertNotNil(recovered.thumbnailData)
        XCTAssertEqual(recovered.cloudSyncState, .localOnly)
        XCTAssertEqual(recovered.wrongPINCount, 3)
        XCTAssertEqual(recovered.captureFailure, "interrupted")
        XCTAssertNil(reloaded.events.first { $0.id == unrelated.id }?.mediaFilename)
    }

    @MainActor
    func testRecoveryKeepsBothCamerasAndClipDurations() async throws {
        let event = logEntry(10)
        let store = try recoveryFixture([event])
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        func clip(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try Data([1, 2, 3]).write(to: url)
            return url
        }
        let front = await store.store(.clip(try clip("front.mov")), ext: "mov", attachingTo: event,
                                      camera: "front", duration: 2.5)
        let rear = await store.store(.clip(try clip("rear.mov")), ext: "mov", attachingTo: event,
                                     secondary: true, camera: "rear", duration: 3.5)
        let recovered = try XCTUnwrap(EventStore(switchesForTesting: switches).events.first)
        XCTAssertEqual(recovered.mediaFilename, try XCTUnwrap(front).filename)
        XCTAssertEqual(recovered.secondaryMediaFilename, try XCTUnwrap(rear).filename)
        XCTAssertEqual(recovered.primaryCamera, "front")
        XCTAssertEqual(recovered.secondaryCamera, "rear")
        XCTAssertEqual(recovered.primaryDuration, 2.5)
        XCTAssertEqual(recovered.secondaryDuration, 3.5)
    }

    @MainActor
    func testRecoveryReopensSyncedEvidenceAndDoesNotRepeatAfterCheckpoint() async throws {
        var event = logEntry(10)
        event.cloudSyncState = .synced
        let store = try recoveryFixture([event])
        let saved = await store.store(.still(Data([1])), ext: "jpg", attachingTo: event, camera: "front")
        let recovered = EventStore(switchesForTesting: switches)
        XCTAssertEqual(recovered.events.first?.mediaFilename, try XCTUnwrap(saved).filename)
        XCTAssertEqual(recovered.events.first?.cloudSyncState, .pending)
        // A queue barrier without adding a new production test hook.
        _ = await recovered.store(.still(Data([2])), ext: "jpg")
        let next = EventStore(switchesForTesting: switches)
        XCTAssertEqual(next.events.first?.mediaFilename, saved?.filename)
        XCTAssertEqual(next.events.count, 1)
    }

    @MainActor
    func testRecoveryRefusesUnknownMirroredOccupiedAndWrongCameraTargets() async throws {
        var occupied = logEntry(10)
        occupied.mediaFilename = "existing.jpg"
        var mirrored = logEntry(20)
        mirrored.sourceDevice = "Other phone"
        var labelled = logEntry(30)
        labelled.primaryCamera = "rear"
        let store = try recoveryFixture([occupied, mirrored, labelled])
        for event in [logEntry(40), occupied, mirrored, labelled] {
            let saved = await store.store(.still(Data([1])), ext: "jpg", attachingTo: event, camera: "front")
            XCTAssertNil(saved, "no guessed, overwritten, mirrored, or wrong-camera attachment")
        }
    }

    @MainActor
    func testRecoveryDoesNotGuessLegacyOrUnrelatedFiles() async throws {
        let event = logEntry(10)
        let store = try recoveryFixture([event])
        _ = await store.store(.still(Data([1])), ext: "jpg")
        XCTAssertNil(EventStore(switchesForTesting: switches).events.first?.mediaFilename)
    }

    @MainActor
    func testRecoveryRejectsInvalidExtensionAndDurationBeforeMovingClip() async throws {
        let event = logEntry(10)
        let store = try recoveryFixture([event])
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let clip = root.appendingPathComponent("capture.mov")
        try Data([1]).write(to: clip)
        let saved = await store.store(.clip(clip), ext: "mov", attachingTo: event,
                                      camera: "front", duration: -.infinity)
        XCTAssertNil(saved)
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.path))
        let invalid = await store.store(.still(Data([1])), ext: "../jpg", attachingTo: event, camera: "front")
        XCTAssertNil(invalid)
        // The cases above also fail later on (an infinite length cannot be written as JSON; "../jpg"
        // has no folder to move into), so each check gets a case only it refuses (test-suite audit,
        // EV84 and EV85): a finite negative length, and a plain wrong extension.
        let negative = await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: -3)
        XCTAssertNil(negative, "a negative length is refused")
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.path), "before the clip is moved")
        let png = await store.store(.still(Data([1])), ext: "png", attachingTo: event, camera: "front")
        XCTAssertNil(png, "a still is a .jpg")
    }

    @MainActor
    private func pendingRecovery() async throws -> (EventStore, Event, EventStore.StoredMedia, URL) {
        let event = logEntry(10)
        let store = try recoveryFixture([event])
        let saved = await store.store(.still(Data([1, 2, 3])), ext: "jpg", attachingTo: event, camera: "front")
        let media = try XCTUnwrap(saved)
        let manifest = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("MediaAttachments")
            .appendingPathComponent(String(media.filename.dropLast(4)) + ".json")
        return (store, event, media, manifest)
    }

    @MainActor
    func testRecoveryUsesBirthJournalIdentityWhenLogWriteWasLost() async throws {
        let (_, event, media, _) = try await pendingRecovery()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try JSONEncoder().encode([Event]()).write(to: root.appendingPathComponent("events.json"))
        try XCTUnwrap(EventStore.journalLine(for: event)).write(to: root.appendingPathComponent("events.journal"))
        let recovered = EventStore(switchesForTesting: switches)
        XCTAssertEqual(recovered.events.first?.id, event.id)
        XCTAssertEqual(recovered.events.first?.mediaFilename, media.filename)
        _ = await recovered.store(.still(Data([1])), ext: "jpg")
    }

    @MainActor
    func testRecoveryNeverAttachesUncommittedStagingFile() async throws {
        let (store, _, media, manifest) = try await pendingRecovery()
        let staged = manifest.deletingPathExtension().appendingPathExtension("pending")
        try FileManager.default.moveItem(at: store.mediaDirectory.appendingPathComponent(media.filename), to: staged)
        let reloaded = EventStore(switchesForTesting: switches)
        XCTAssertNil(reloaded.events.first?.mediaFilename)
        _ = await reloaded.store(.still(Data([1])), ext: "jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
    }

    @MainActor
    func testRecoveryRejectsCorruptOversizedTraversalAndWrongIdentityIntents() async throws {
        let (_, _, _, manifest) = try await pendingRecovery()
        let original = try Data(contentsOf: manifest)
        var changed = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        var cases = [Data("{torn".utf8), Data(repeating: 0x20, count: 512_001)]
        changed["filename"] = "../outside.jpg"
        cases.append(try JSONSerialization.data(withJSONObject: changed))
        changed = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        changed["eventID"] = UUID().uuidString
        cases.append(try JSONSerialization.data(withJSONObject: changed))
        changed = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        changed["version"] = 99
        cases.append(try JSONSerialization.data(withJSONObject: changed))
        // Oversized but otherwise valid: the spaces above are not JSON either, so only a valid
        // record over the limit shows the size check working (test-suite audit, EV90).
        changed = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        changed["padding"] = String(repeating: "a", count: 512_001)
        cases.append(try JSONSerialization.data(withJSONObject: changed))
        for data in cases {
            try data.write(to: manifest, options: .atomic)
            XCTAssertNil(EventStore(switchesForTesting: switches).events.first?.mediaFilename)
        }
    }

    /// A media file with a second name (a hard link) is refused at recovery: it could be another
    /// file under this name. EventStore's own check had no test; the camera's copy of the rule did
    /// (test-suite audit, EV87).
    @MainActor
    func testRecoveryRejectsHardLinkedMedia() async throws {
        let (store, _, media, _) = try await pendingRecovery()
        let file = store.mediaDirectory.appendingPathComponent(media.filename)
        let secondName = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("second-name.jpg")
        try FileManager.default.linkItem(at: file, to: secondName)
        XCTAssertNil(EventStore(switchesForTesting: switches).events.first?.mediaFilename)
    }

    /// One camera cannot fill both slots of a capture: a second file from the camera that holds
    /// the first slot is refused, and the other camera's is taken. No test attached two files from
    /// one camera (test-suite audit, EV83).
    @MainActor
    func testTheSecondSlotRefusesTheFirstSlotsCamera() async throws {
        let event = logEntry(10)
        let store = try recoveryFixture([event])
        let first = await store.store(.still(Data([1, 2, 3])), ext: "jpg", attachingTo: event, camera: "front")
        var attached = try XCTUnwrap(store.events.first { $0.id == event.id })
        attached.mediaFilename = try XCTUnwrap(first).filename
        attached.primaryCamera = "front"
        store.update(attached)
        let sameCamera = await store.store(.still(Data([4, 5, 6])), ext: "jpg", attachingTo: attached,
                                           secondary: true, camera: "front")
        XCTAssertNil(sameCamera, "the front camera already holds the first slot")
        let rear = await store.store(.still(Data([4, 5, 6])), ext: "jpg", attachingTo: attached,
                                     secondary: true, camera: "rear")
        XCTAssertNotNil(rear, "the other camera fills the second")
    }

    /// A staged copy shorter than its record says is not published: the record would name a file
    /// that is not the capture. No test shortened the staged copy (test-suite audit, EV94).
    @MainActor
    func testAShortStagedCopyIsNotPublished() async throws {
        let event = logEntry(10)
        let store = try recoveryFixture([event])
        switches.stagedCopy = { staged in
            guard let handle = try? FileHandle(forWritingTo: staged) else { return }
            try? handle.truncate(atOffset: 1)
            try? handle.close()
        }
        defer { switches.stagedCopy = nil }
        let saved = await store.store(.still(Data([1, 2, 3])), ext: "jpg", attachingTo: event, camera: "front")
        XCTAssertNil(saved, "refused")
        let published = (try? FileManager.default.contentsOfDirectory(atPath: store.mediaDirectory.path)) ?? []
        XCTAssertTrue(published.isEmpty, "nothing published: \(published)")
    }

    @MainActor
    func testRecoveryRejectsSymlinkedMediaWithoutTouchingTarget() async throws {
        let (store, _, media, _) = try await pendingRecovery()
        let destination = store.mediaDirectory.appendingPathComponent(media.filename)
        let target = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("outside.jpg")
        try Data([1, 2, 3]).write(to: target)
        try FileManager.default.removeItem(at: destination)
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: target)
        let recovered = EventStore(switchesForTesting: switches)
        XCTAssertNil(recovered.events.first?.mediaFilename)
        _ = await recovered.store(.still(Data([1])), ext: "jpg")
        XCTAssertEqual(try Data(contentsOf: target), Data([1, 2, 3]))
    }

    @MainActor
    func testRecoveryRejectsSymlinkedManifestAndTruncatedMedia() async throws {
        let (store, _, media, manifest) = try await pendingRecovery()
        let target = manifest.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("outside.json")
        let original = try Data(contentsOf: manifest)
        try original.write(to: target)
        try FileManager.default.removeItem(at: manifest)
        try FileManager.default.createSymbolicLink(at: manifest, withDestinationURL: target)
        XCTAssertNil(EventStore(switchesForTesting: switches).events.first?.mediaFilename)
        try FileManager.default.removeItem(at: manifest)
        try original.write(to: manifest)
        try Data([1]).write(to: store.mediaDirectory.appendingPathComponent(media.filename))
        XCTAssertNil(EventStore(switchesForTesting: switches).events.first?.mediaFilename)
        XCTAssertEqual(try Data(contentsOf: target), original)
    }

    @MainActor
    func testRecoveryKeepsIntentAcrossMetadataWriteFailure() async throws {
        let (store, event, media, manifest) = try await pendingRecovery()
        let log = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.json")
        try FileManager.default.removeItem(at: log)
        try FileManager.default.createDirectory(at: log, withIntermediateDirectories: false)
        var attached = event
        attached.mediaFilename = media.filename
        attached.primaryCamera = "front"
        store.update(attached)
        _ = await store.store(.still(Data([1])), ext: "jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.path), "a failed checkpoint cannot retire the intent")
        try FileManager.default.removeItem(at: log)
        try JSONEncoder().encode([event]).write(to: log)
        let recovered = EventStore(switchesForTesting: switches)
        XCTAssertEqual(recovered.events.first?.mediaFilename, media.filename)
        _ = await recovered.store(.still(Data([1])), ext: "jpg")
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifest.path), "retire only after a synced attachment checkpoint")
    }

    @MainActor
    func testRecoveryRefusesManifestWriteFailureBeforeConsumingSource() async throws {
        let event = logEntry(10)
        let store = try recoveryFixture([event])
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try Data([1]).write(to: root.appendingPathComponent("MediaAttachments"))
        let clip = root.appendingPathComponent("source.mov")
        try Data([1, 2, 3]).write(to: clip)
        let saved = await store.store(.clip(clip), ext: "mov", attachingTo: event, camera: "front", duration: 1)
        XCTAssertNil(saved)
        XCTAssertEqual(try Data(contentsOf: clip), Data([1, 2, 3]))
    }

    @MainActor
    func testRecoveryRejectsConflictingSlotAndPreservesExistingMetadata() async throws {
        let (_, event, _, _) = try await pendingRecovery()
        var current = event
        current.mediaFilename = "already-attached.jpg"
        current.primaryCamera = "rear"
        current.primaryDuration = 7
        current.thumbnailData = Data([9])
        current.wrongPINCount = 5
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try JSONEncoder().encode([current]).write(to: root.appendingPathComponent("events.json"))
        let recovered = try XCTUnwrap(EventStore(switchesForTesting: switches).events.first)
        XCTAssertEqual(recovered, current)
    }

    @MainActor
    func testRecoveryDoesNotDeleteOldSavedEvidenceBeforeAttachmentCheckpoint() async throws {
        let (store, _, media, _) = try await pendingRecovery()
        let destination = store.mediaDirectory.appendingPathComponent(media.filename)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3 * 86_400)],
                                              ofItemAtPath: destination.path)
        let recovered = EventStore(switchesForTesting: switches)
        _ = await recovered.store(.still(Data([1])), ext: "jpg")
        XCTAssertEqual(recovered.events.first?.mediaFilename, media.filename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

    /// A photo's note that nothing came of goes after 30 days, and not before: without it the photo it names is deleted at a start
    /// once it is a day old (BACKLOG 290, the audit's 219). One that can't be read now stays, whatever its age: what it names is
    /// not known (220).
    @MainActor
    func testRecoveryAgesOutAbandonedIntentAndStagingWithBoundedCleanup() async throws {
        let (store, _, media, manifest) = try await pendingRecovery()
        let destination = store.mediaDirectory.appendingPathComponent(media.filename)
        let staged = manifest.deletingPathExtension().appendingPathExtension("pending")
        try FileManager.default.moveItem(at: destination, to: staged)
        let old = Date(timeIntervalSinceNow: -31 * 86_400)
        for url in [manifest, staged] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path)
        }
        let young = try noteOfAnUnknownEvent(like: manifest, daysOld: 29)
        let unreadable = try noteOfAnUnknownEvent(like: manifest, daysOld: 31)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path) }
        let reloaded = EventStore(switchesForTesting: switches)
        _ = await reloaded.store(.still(Data([1])), ext: "jpg")
        XCTAssertNil(reloaded.events.first?.mediaFilename)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifest.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: young.path), "29 days old: its event may still come back")
        XCTAssertTrue(FileManager.default.fileExists(atPath: unreadable.path), "past 30 days, but what it names can't be read now")
    }

    /// A note as `manifest`, in its folder, for an event the log does not have, `daysOld` days old.
    @MainActor
    private func noteOfAnUnknownEvent(like manifest: URL, daysOld: Double) throws -> URL {
        var note = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        let stem = UUID().uuidString
        note["eventID"] = UUID().uuidString
        note["filename"] = stem + ".jpg"
        let url = manifest.deletingLastPathComponent().appendingPathComponent(stem + ".json")
        try JSONSerialization.data(withJSONObject: note).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -daysOld * 86_400)],
                                              ofItemAtPath: url.path)
        return url
    }

    @MainActor
    func testRecoveryAllowsRetryAfterUncommittedSave() async throws {
        let (store, event, media, manifest) = try await pendingRecovery()
        try FileManager.default.moveItem(at: store.mediaDirectory.appendingPathComponent(media.filename),
                                        to: manifest.deletingPathExtension().appendingPathExtension("pending"))
        let retry = await store.store(.still(Data([9])), ext: "jpg", attachingTo: event, camera: "front")
        let recovered = EventStore(switchesForTesting: switches)
        XCTAssertEqual(recovered.events.first?.mediaFilename, try XCTUnwrap(retry).filename)
        _ = await recovered.store(.still(Data([1])), ext: "jpg")
    }

    @MainActor
    func testRecoveryWaitsForProtectedLogThenRecoversAfterUnlock() async throws {
        let (_, event, media, manifest) = try await pendingRecovery()
        let log = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.json")
        try JSONEncoder().encode([event]).write(to: log)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed, as at a locked launch
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path) }
        let locked = EventStore(protectedDataAvailable: { false }, switchesForTesting: switches)
        XCTAssertTrue(locked.events.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)   // the keys arrive
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        for _ in 0..<100 where locked.events.first?.mediaFilename == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(locked.events.first?.mediaFilename, media.filename)
        _ = await locked.store(.still(Data([1])), ext: "jpg")
    }

    @MainActor
    func testRecoveryRefusesSymlinkedStorageDirectory() async throws {
        let event = logEntry(10)
        let store = try recoveryFixture([event])
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("MediaAttachments"),
                                                  withDestinationURL: outside)
        let saved = await store.store(.still(Data([1])), ext: "jpg", attachingTo: event, camera: "front")
        XCTAssertNil(saved)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
    }

    @MainActor
    func testRecoveryRejectsAmbiguousCommittedIntentsForOneSlot() async throws {
        let (store, _, media, manifest) = try await pendingRecovery()
        var second = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        let next = UUID().uuidString
        second["filename"] = next + ".jpg"
        // The other camera: two records on one camera are refused by the one-per-camera rule as
        // well, so only a second camera leaves the slot rule to decide (test-suite audit, EV95).
        second["camera"] = "rear"
        try JSONSerialization.data(withJSONObject: second)
            .write(to: manifest.deletingLastPathComponent().appendingPathComponent(next + ".json"))
        try FileManager.default.copyItem(at: store.mediaDirectory.appendingPathComponent(media.filename),
                                        to: store.mediaDirectory.appendingPathComponent(next + ".jpg"))
        XCTAssertNil(EventStore(switchesForTesting: switches).events.first?.mediaFilename, "directory order cannot choose a capture")
    }

    /// Denying replacement of events.json must not prevent opening/syncing the old file.
    /// That is the crash window the former directory-at-events.json test did not exercise.
    @MainActor
    func testRecoveryCheckpointKeepsIntentWhenAtomicReplacementFailsButOldLogSyncs() async throws {
        let (original, event, media, manifest) = try await pendingRecovery()
        original.drainIOForTesting()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let log = root.appendingPathComponent("events.json")
        let oldData = try Data(contentsOf: log)
        let permissions = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions])
        defer { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: root.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        XCTAssertThrowsError(try oldData.write(to: log, options: .atomic), "replacement must actually fail")
        let oldHandle = try FileHandle(forWritingTo: log)
        XCTAssertNotEqual(fcntl(oldHandle.fileDescriptor, F_FULLFSYNC), -1, "the old file must remain syncable")
        try oldHandle.close()

        let interrupted = EventStore(switchesForTesting: switches)
        interrupted.drainIOForTesting()
        XCTAssertEqual(interrupted.events.first?.mediaFilename, media.filename, "recovery occurred only in memory")
        XCTAssertEqual(try Data(contentsOf: log), oldData, "the failed replacement left the prior log intact")
        XCTAssertNil(try JSONDecoder().decode([Event].self, from: Data(contentsOf: log)).first?.mediaFilename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.path), "syncing an old log cannot retire a new attachment")

        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: root.path)
        let retry = EventStore(switchesForTesting: switches)
        retry.drainIOForTesting()
        XCTAssertEqual(retry.events.first?.id, event.id)
        XCTAssertEqual(retry.events.first?.mediaFilename, media.filename, "another launch must still recover the saved capture")
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifest.path), "successful durable attachment can retire it")
    }

    @MainActor
    func testAgedJournalOnlyAttachmentSurvivesFailedRecoveryCheckpoint() async throws {
        let (original, event, media, manifest) = try await pendingRecovery()
        original.drainIOForTesting()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let log = root.appendingPathComponent("events.json")
        let oldData = Data("[]".utf8)
        try oldData.write(to: log, options: .atomic)
        try XCTUnwrap(EventStore.journalLine(for: event)).write(to: root.appendingPathComponent("events.journal"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -31 * 86_400)],
                                              ofItemAtPath: manifest.path)
        let permissions = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions])
        defer { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: root.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        XCTAssertThrowsError(try oldData.write(to: log, options: .atomic))
        let oldHandle = try FileHandle(forWritingTo: log)
        XCTAssertNotEqual(fcntl(oldHandle.fileDescriptor, F_FULLFSYNC), -1)
        try oldHandle.close()
        let interrupted = EventStore(switchesForTesting: switches)
        interrupted.drainIOForTesting()
        XCTAssertEqual(interrupted.events.first?.mediaFilename, media.filename)
        XCTAssertEqual(try Data(contentsOf: log), oldData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.path),
                      "memory may veto aging even when only the birth journal knows the event")
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: root.path)
        let relaunched = EventStore(switchesForTesting: switches)
        relaunched.drainIOForTesting()
        XCTAssertEqual(relaunched.events.first?.id, event.id)
        XCTAssertEqual(relaunched.events.first?.mediaFilename, media.filename)
    }

    // MARK: - codex-18: the load's write-back and a journal-only incident's photo

    /// An incident only the birth journal knows (its log write was lost), its photo saved and committed, beside another
    /// device's status copy in the old log.
    private struct JournalOnlyIncident {
        let event: Event
        let media: EventStore.StoredMedia
        let manifest: URL
        let log: URL
        let copy: Event
    }

    /// The fixture of Codex's codex-18 on ab40872: the old log holds only the other device's copy, with the status kind
    /// `copyKind` (by default one an older version saved with its number padded, which the load writes back in its
    /// canonical form); the journal holds the incident; its photo's attachment intent is `intentAge` old and the photo
    /// two days old.
    @MainActor
    private func oldLogWithAJournalOnlyIncident(copyKind: String = "clockChanged." + String(repeating: "0", count: 1_000) + "60",
                                                intentAge: TimeInterval = 31 * 86_400) async throws -> JournalOnlyIncident {
        let (original, event, media, manifest) = try await pendingRecovery()
        original.drainIOForTesting()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let log = root.appendingPathComponent("events.json")
        let at = event.startDate.addingTimeInterval(-60)
        let copy = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .synced,
                         stateChange: copyKind, sourceDevice: "iPad")
        try JSONEncoder().encode([copy]).write(to: log, options: .atomic)
        try XCTUnwrap(EventStore.journalLine(for: event)).write(to: root.appendingPathComponent("events.journal"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -intentAge)],
                                              ofItemAtPath: manifest.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -2 * 86_400)],
                                              ofItemAtPath: original.mediaDirectory.appendingPathComponent(media.filename).path)
        return JournalOnlyIncident(event: event, media: media, manifest: manifest, log: log, copy: copy)
    }

    /// The incident keeps its photo, in memory, on disk and in the log on disk, and the copy is on disk in its
    /// canonical form.
    @MainActor
    private func assertKeepsItsPhoto(_ store: EventStore, _ fixture: JournalOnlyIncident,
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(store.events.first { $0.id == fixture.event.id }?.mediaFilename, fixture.media.filename,
                       "the incident keeps its photo", file: file, line: line)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.mediaDirectory.appendingPathComponent(fixture.media.filename).path),
                      "the photo is kept", file: file, line: line)
        let onDisk = try JSONDecoder().decode([Event].self, from: Data(contentsOf: fixture.log))
        XCTAssertEqual(onDisk.first { $0.id == fixture.event.id }?.mediaFilename, fixture.media.filename,
                       "the log on disk holds the attachment", file: file, line: line)
        XCTAssertEqual(onDisk.first { $0.id == fixture.copy.id }?.stateChange, "clockChanged.60",
                       "and the copy, in its canonical form", file: file, line: line)
    }

    /// codex-18 on ab40872: the load wrote the held copy back before journal and attachment recovery, and that write's
    /// checkpoint aged out the photo's attachment intent (the incident was not in what it wrote), so the photo left the
    /// record and the launch's sweep deleted it. Now the incident keeps its photo.
    @MainActor
    func testANormalizedOldLogKeepsAJournalOnlyIncidentsPhoto() async throws {
        let fixture = try await oldLogWithAJournalOnlyIncident()
        let relaunched = EventStore(switchesForTesting: switches)
        relaunched.drainIOForTesting()
        try assertKeepsItsPhoto(relaunched, fixture)
    }

    /// codex-18, the launch before the first unlock: the log sealed and the journal not yet there, the load waits, and
    /// at the unlock, with the journal back, the incident keeps its photo too.
    @MainActor
    func testANormalizedOldLogKeepsAJournalOnlyIncidentsPhotoAfterTheUnlock() async throws {
        let fixture = try await oldLogWithAJournalOnlyIncident()
        let journal = fixture.log.deletingLastPathComponent().appendingPathComponent("events.journal")
        let oldJournal = try Data(contentsOf: journal)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fixture.log.path)   // sealed, as at a locked launch
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fixture.log.path) }
        try FileManager.default.removeItem(at: journal)
        let locked = EventStore(protectedDataAvailable: { false }, switchesForTesting: switches)
        XCTAssertFalse(locked.hasReadTheLog, "the load waits for the unlock")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fixture.log.path)   // the keys arrive
        try oldJournal.write(to: journal)
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        for _ in 0..<100 where !locked.hasReadTheLog {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(locked.hasReadTheLog, "the unlock runs the load")
        locked.drainIOForTesting()
        try assertKeepsItsPhoto(locked, fixture)
    }

    /// codex-18 at the unlock with a record queued while locked (Codex's coverage note on b4d59c5): the record, held only
    /// in memory because the journal could not be written either, is in the log the unlock writes, and the journal-only
    /// incident keeps its photo; the held copy's write-back comes before the write that adds the queued record.
    @MainActor
    func testANormalizedOldLogKeepsAJournalOnlyIncidentsPhotoAfterTheUnlockWithARecordQueued() async throws {
        let fixture = try await oldLogWithAJournalOnlyIncident()
        let journal = fixture.log.deletingLastPathComponent().appendingPathComponent("events.journal")
        for url in [fixture.log, journal] {   // the log cannot be read, nor the journal written: both sealed, as when locked
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        }
        defer { for url in [fixture.log, journal] { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) } }
        let locked = EventStore(protectedDataAvailable: { false }, switchesForTesting: switches)
        let queued = logEntry(1, stateChange: "interrupted")
        locked.add(queued)   // as a launch before the first unlock records an interrupted session
        XCTAssertFalse(locked.hasReadTheLog, "the load waits for the unlock")
        for url in [fixture.log, journal] { try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }   // the keys arrive
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        for _ in 0..<100 where !locked.hasReadTheLog {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(locked.hasReadTheLog, "the unlock runs the load")
        locked.drainIOForTesting()
        try assertKeepsItsPhoto(locked, fixture)
        let onDisk = try JSONDecoder().decode([Event].self, from: Data(contentsOf: fixture.log))
        XCTAssertTrue(onDisk.contains { $0.id == queued.id }, "the record queued while locked is in the log on disk")
    }

    /// codex-18 across a failed write: while the log cannot be replaced no write's checkpoint runs, so the launch keeps
    /// the photo in memory and its attachment intent, as before the fix; once the folder is writable again, the next
    /// launch keeps it too, and writes both back.
    @MainActor
    func testANormalizedOldLogKeepsAJournalOnlyIncidentsPhotoAcrossAFailedWrite() async throws {
        let fixture = try await oldLogWithAJournalOnlyIncident()
        let root = fixture.log.deletingLastPathComponent()
        let oldLog = try Data(contentsOf: fixture.log)
        let permissions = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions])
        defer { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: root.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        XCTAssertThrowsError(try oldLog.write(to: fixture.log, options: .atomic), "replacement must actually fail")
        let interrupted = EventStore(switchesForTesting: switches)
        interrupted.drainIOForTesting()
        XCTAssertEqual(interrupted.events.first { $0.id == fixture.event.id }?.mediaFilename, fixture.media.filename,
                       "the photo attached in memory")
        XCTAssertEqual(try Data(contentsOf: fixture.log), oldLog, "the log as it was")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.manifest.path), "the attachment intent kept")
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: root.path)
        let relaunched = EventStore(switchesForTesting: switches)
        relaunched.drainIOForTesting()
        try assertKeepsItsPhoto(relaunched, fixture)
    }

    /// The control: a copy the load leaves as it is (its kind already canonical) is not written back; the incident
    /// keeps its photo, before codex-18's fix as after.
    @MainActor
    func testAnUnchangedOldLogKeepsAJournalOnlyIncidentsPhoto() async throws {
        let fixture = try await oldLogWithAJournalOnlyIncident(copyKind: "clockChanged.60")
        let relaunched = EventStore(switchesForTesting: switches)
        relaunched.drainIOForTesting()
        try assertKeepsItsPhoto(relaunched, fixture)
    }

    /// The control: an attachment intent under 30 days old is not aged out by any write; the incident keeps its photo,
    /// before codex-18's fix as after.
    @MainActor
    func testANormalizedOldLogKeepsAYoungIntentsPhoto() async throws {
        let fixture = try await oldLogWithAJournalOnlyIncident(intentAge: 86_400)
        let relaunched = EventStore(switchesForTesting: switches)
        relaunched.drainIOForTesting()
        try assertKeepsItsPhoto(relaunched, fixture)
    }

    private func sparseRecoveryFile(at url: URL, bytes: UInt64) throws {
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: bytes)
    }

    @MainActor
    private func assertStagingBudgetRefuses(pendingSizes: [UInt64], incomingBytes: UInt64) async throws {
        let (store, event, media, manifest) = try await pendingRecovery()
        let directory = manifest.deletingLastPathComponent()
        for size in pendingSizes {
            try sparseRecoveryFile(at: directory.appendingPathComponent(UUID().uuidString + ".pending"), bytes: size)
        }
        let source = directory.deletingLastPathComponent().appendingPathComponent("next-capture.mov")
        try sparseRecoveryFile(at: source, bytes: incomingBytes)
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        let stored = await store.store(.clip(source), ext: "mov", attachingTo: event,
                                       secondary: true, camera: "rear", duration: 3)
        store.drainIOForTesting()
        XCTAssertNil(stored, "pending bytes plus incoming bytes must fit the aggregate cap")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "admission failure must not consume the next source")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.path), "keep the already committed recovery intent")
        XCTAssertEqual(try Data(contentsOf: store.mediaDirectory.appendingPathComponent(media.filename)), Data([1, 2, 3]))
    }

    @MainActor
    func testRecoveryStagingBudgetIncludesIncomingSparseClip() async throws {
        try await assertStagingBudgetRefuses(pendingSizes: [750_000_000, 750_000_000], incomingBytes: 600_000_000)
    }

    @MainActor
    func testRecoveryStagingBudgetRefusesAlreadyOverfullSparseFiles() async throws {
        try await assertStagingBudgetRefuses(pendingSizes: [1_100_000_000, 1_100_000_000], incomingBytes: 3)
    }

    /// A leftover staging file that cannot be read is counted by its size, not opened (1.8.2's step 63, the owner's option
    /// 1: a phone locked past its grace period cannot open one, and refusing every save then lost the new evidence). The
    /// budget still refuses an overfull staging area and a link (the tests beside this one).
    @MainActor
    func testRecoveryStagingBudgetCountsAnUnreadablePendingFileBySize() async throws {
        let (store, event, _, manifest) = try await pendingRecovery()
        let pending = manifest.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pending")
        try Data([1]).write(to: pending)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pending.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: pending.path)
        let source = manifest.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("next.mov")
        try Data([1, 2, 3]).write(to: source)
        let stored = await store.store(.clip(source), ext: "mov", attachingTo: event, secondary: true, camera: "rear")
        XCTAssertNotNil(stored, "its one byte fits the budget")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path), "the unreadable file is left as it was")
    }

    @MainActor
    func testRecoveryStagingBudgetRefusesSymlinkedPendingFile() async throws {
        let (store, event, _, manifest) = try await pendingRecovery()
        let directory = manifest.deletingLastPathComponent()
        let source = directory.deletingLastPathComponent().appendingPathComponent("next.mov")
        try Data([1, 2, 3]).write(to: source)
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent(UUID().uuidString + ".pending"),
                                                  withDestinationURL: source)
        let stored = await store.store(.clip(source), ext: "mov", attachingTo: event, secondary: true, camera: "rear")
        XCTAssertNil(stored)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    @MainActor
    func testRecoveryStagingBudgetAdmitsExactlyRemainingBytes() async throws {
        let (store, event, _, manifest) = try await pendingRecovery()
        let pending = manifest.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".pending")
        try sparseRecoveryFile(at: pending, bytes: UInt64(EventStore.maxMediaBytes - 3))
        let source = manifest.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("next.mov")
        try Data([1, 2, 3]).write(to: source)
        let stored = await store.store(.clip(source), ext: "mov", attachingTo: event, secondary: true, camera: "rear")
        XCTAssertNotNil(stored)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: pending.path)[.size] as? NSNumber)?.int64Value,
                       EventStore.maxMediaBytes - 3, "admission must not delete existing staged evidence")
    }

    func testDuration() {
        let start = Date()
        let e = Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion])
        XCTAssertEqual(e.duration, 5, accuracy: 0.001)
    }

    func testSignalLossIdentityExcludesOtherSensorlessRecords() throws {
        let signal = Event(startDate: Date(), endDate: Date(), triggeredSensors: [])
        XCTAssertTrue(signal.isSignalLoss)
        let restored = try JSONDecoder().decode(Event.self, from: JSONEncoder().encode(signal))
        XCTAssertTrue(restored.isSignalLoss, "legacy-shaped records retain their diagnostic identity")
        var incident = signal
        incident.triggeredSensors = [.touch]
        XCTAssertFalse(incident.isSignalLoss)
        var status = signal
        status.stateChange = "armed"
        XCTAssertFalse(status.isSignalLoss)
        var interruption = signal
        interruption.interrupted = true
        XCTAssertFalse(interruption.isSignalLoss)
        var wrongPIN = signal
        wrongPIN.wrongPINCount = 1
        XCTAssertFalse(wrongPIN.isSignalLoss)
    }

    func testSensorSummary() {
        let e = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion, .audio])
        XCTAssertTrue(e.sensorSummary.contains("Device motion"), "the user-facing label names the phone itself moving")
        XCTAssertTrue(e.sensorSummary.contains("Sound"), "the sensor is named Sound everywhere the owner sees it")
    }

    /// Arm/disarm audit records read as monitoring state changes (not sensor events),
    /// report `isStateChange`, and decode on builds that predate the field.
    func testStateChangeEventSummaryAndBackwardCompatibleDecode() throws {
        let disarmed = Event(startDate: Date(), endDate: Date(), triggeredSensors: [],
                             cloudSyncState: .localOnly, stateChange: "disarmed")
        XCTAssertTrue(disarmed.isStateChange)
        XCTAssertEqual(disarmed.sensorSummary, "Monitoring disarmed")
        let armed = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: "armed")
        XCTAssertEqual(armed.sensorSummary, "Monitoring armed")

        // A normal event isn't a state change.
        XCTAssertFalse(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]).isStateChange)

        // Round-trip, and an older payload (no `stateChange` key) decodes as nil.
        let roundTrip = try JSONDecoder().decode(Event.self, from: JSONEncoder().encode(disarmed))
        XCTAssertEqual(roundTrip.stateChange, "disarmed")
        let legacy = try JSONEncoder().encode(Event(startDate: Date(), endDate: Date(), triggeredSensors: []))
        XCTAssertNil(try JSONDecoder().decode(Event.self, from: legacy).stateChange)
    }

    /// An interruption record ("the app closed before a clean disarm" — which also covers a
    /// kill during the grace countdown or calibration, 32.R6) reads as an interruption, not a sensorless
    /// "Signal loss" (which is the jamming-blackout case) — and it decodes on builds that
    /// predate the field (nil → false).
    func testInterruptedEventSummaryAndBackwardCompatibleDecode() throws {
        let e = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], interrupted: true)
        XCTAssertTrue(e.sensorSummary.contains("interrupted"))
        XCTAssertFalse(e.sensorSummary.contains("Signal loss"))

        // Round-trip preserves it.
        let roundTrip = try JSONDecoder().decode(Event.self, from: JSONEncoder().encode(e))
        XCTAssertEqual(roundTrip.interrupted, true)
        // An older payload has no `interrupted` key at all — synthesized encoding omits nil
        // optionals, so encoding an event without it reproduces exactly that shape. It must
        // decode as nil, not crash.
        let legacyData = try JSONEncoder().encode(Event(startDate: Date(), endDate: Date(), triggeredSensors: []))
        let decoded = try JSONDecoder().decode(Event.self, from: legacyData)
        XCTAssertNil(decoded.interrupted)
    }

    /// BACKLOG 53: the record says WHY protection stopped when the launch can tell — the
    /// device restarted, the app alone was ended, or it was sent to the background — and an
    /// unclassified record (older builds, a marker with no stamp, a cause this build does not
    /// know) keeps the bare sentence rather than guessing.
    func testInterruptionCauseWording() {
        func summary(_ cause: String?) -> String {
            Event(startDate: Date(), endDate: Date(), triggeredSensors: [],
                  interrupted: true, interruptionCause: cause).sensorSummary
        }
        XCTAssertTrue(summary("rebooted").contains("device restarted"), summary("rebooted"))
        XCTAssertTrue(summary("terminated").contains("closed or crashed"), summary("terminated"))
        XCTAssertTrue(summary("backgrounded").contains("sent to the background"), summary("backgrounded"))
        XCTAssertEqual(summary(nil), "Monitoring interrupted: the app closed before a clean disarm")
        XCTAssertEqual(summary("something-newer"), summary(nil), "an unknown cause reads as unclassified")
        for cause in InterruptionCause.allCases {
            // Before it was armed there was no monitoring to interrupt (BACKLOG 290, stage 7).
            let start = cause == .backgroundedDuringCountdown ? "Malinois left the screen before it was armed." : "Monitoring interrupted"
            XCTAssertTrue(summary(cause.rawValue).hasPrefix(start), cause.rawValue)
            XCTAssertNotEqual(summary(cause.rawValue), summary(nil), "\(cause.rawValue) must say more than the bare record")
        }
    }

    /// The cause rides the encrypted metadata blob only when set — a 1.2.1 mirror reads such
    /// a record as the bare "interrupted" it already understands — and survives the local
    /// round trip, while a pre-53 payload decodes with it absent.
    func testInterruptionCauseRidesTheMetadataBlobOnlyWhenSet() throws {
        let with = Event(startDate: Date(), endDate: Date(), triggeredSensors: [],
                         interrupted: true, interruptionCause: "rebooted")
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(with.metadataJSON)) as? [String: Any])
        XCTAssertEqual(obj["interruptionCause"] as? String, "rebooted")
        XCTAssertEqual(obj["interrupted"] as? Bool, true)

        let without = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], interrupted: true)
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(without.metadataJSON)) as? [String: Any])
        XCTAssertNil(plain["interruptionCause"], "absent when unclassified, so the payload shape is unchanged")

        XCTAssertEqual(try JSONDecoder().decode(Event.self, from: JSONEncoder().encode(with)).interruptionCause, "rebooted")
        XCTAssertNil(try JSONDecoder().decode(Event.self, from: JSONEncoder().encode(without)).interruptionCause)
    }

    /// Item 54: the record says why it has no capture — in the owner's words — and the raw
    /// value rides the payload only when set; a value this build does not know reads as nothing.
    func testCaptureFailureWordingAndPayload() throws {
        let failed = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion],
                           captureFailure: CaptureFailureReason.storageFailed.rawValue)
        XCTAssertEqual(failed.captureFailureSummary, CaptureFailureReason.storageFailed.summary)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(failed.metadataJSON)) as? [String: Any])
        XCTAssertEqual(obj["captureFailure"] as? String, "storageFailed")
        XCTAssertEqual(try JSONDecoder().decode(Event.self, from: JSONEncoder().encode(failed)).captureFailure, "storageFailed")

        let fine = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        XCTAssertNil(fine.captureFailureSummary)
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(fine.metadataJSON)) as? [String: Any])
        XCTAssertNil(plain["captureFailure"])

        var unknown = fine
        unknown.captureFailure = "lensCapOn"
        XCTAssertNil(unknown.captureFailureSummary, "an unknown reason is not rendered")
        XCTAssertEqual(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: "cameraError").sensorSummary,
                       "Camera session failed", "during the countdown too, since 1.17")
    }

    func testDurationSummaryLabelsFrontAndBack() {
        var e = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        e.primaryCamera = "front"; e.primaryDuration = 5
        e.secondaryCamera = "rear"; e.secondaryDuration = 5
        XCTAssertEqual(e.durationSummary, "Front 5.0 s · Rear 5.0 s")   // A11 (BACKLOG 290; the owner, 2026-12-22: "3 - 7 approved")
    }

    func testDurationSummaryEmptyForStills() {
        let e = Event(startDate: Date(), endDate: Date(),
                      triggeredSensors: [.motion], primaryCamera: "front")
        XCTAssertTrue(e.durationSummary.isEmpty, "stills have no clip length")
    }

    func testMetadataJSONContainsCoreFields() throws {
        let e = Event(startDate: Date(), endDate: Date().addingTimeInterval(2),
                      triggeredSensors: [.motion, .power])
        let data = try XCTUnwrap(e.metadataJSON)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["id"] as? String, e.id.uuidString)
        // ISO8601 string round-trips to a date.
        let iso = try XCTUnwrap(obj["startDate"] as? String)
        XCTAssertNotNil(ISO8601DateFormatter().date(from: iso))
        XCTAssertEqual(Set(obj["triggeredSensors"] as? [String] ?? []), ["motion", "power"])
    }

    /// Retention: the store never exceeds the cap — it keeps the newest events and
    /// drops the oldest. Written to be robust to whatever the host already persisted.
    @MainActor
    func testEventStorePrunesToCapKeepingNewest() {
        let store = EventStore(switchesForTesting: switches)
        let base = Date()
        let overflow = EventStore.maxIncidentEvents + 25
        var firstID: UUID?
        var lastID: UUID?
        for i in 0..<overflow {
            let e = Event(startDate: base.addingTimeInterval(Double(i)),
                          endDate: base.addingTimeInterval(Double(i)),
                          triggeredSensors: [.motion])
            if i == 0 { firstID = e.id }
            if i == overflow - 1 { lastID = e.id }
            store.add(e)
        }
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "capped at the retention limit")
        XCTAssertEqual(store.events.first?.id, lastID, "newest event stays at the top")
        XCTAssertFalse(store.events.contains { $0.id == firstID }, "oldest overflow event is pruned")
    }

    /// Flood protection: a genuine tamper event must survive a flooding attack that
    /// would otherwise push it past the retention cap. Coalesced "sustained activity"
    /// (flood) events are pruned before genuine ones, so synthetic noise can't evict
    /// real evidence. The genuine event here is the OLDEST of the batch, so under naive
    /// oldest-first pruning it would be dropped — flood-first pruning must keep it.
    @MainActor
    func testFloodEventsArePrunedBeforeGenuineEvidence() {
        let store = EventStore(switchesForTesting: switches)
        let base = Date()
        let genuine = Event(startDate: base, endDate: base, triggeredSensors: [.motion])
        store.add(genuine)   // oldest of this batch
        for i in 1...EventStore.maxIncidentEvents {
            let flood = Event(startDate: base.addingTimeInterval(Double(i)),
                              endDate: base.addingTimeInterval(Double(i)),
                              triggeredSensors: [.audio],
                              sustainedCount: 7)   // coalesced-flood marker
            store.add(flood)   // all newer than `genuine`
        }
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "capped at the retention limit")
        XCTAssertTrue(store.events.contains { $0.id == genuine.id },
                      "the genuine event survives — flood events are pruned first")
    }

    /// Regression: the per-cadence stills taken *during* a flood must also count as flood
    /// records. They previously carried no `sustainedCount` at all, so both prune passes
    /// classified them as genuine, and one still per `floodCaptureInterval` filled
    /// `maxEvents` in under three hours and then evicted real events oldest-first — the very
    /// eviction the coalescing exists to prevent.
    ///
    /// The marker `captureFloodEvidence` sets is `sustainedCount: 1`, and **1 is the case
    /// that matters**: the detail label only renders "sustained ×n" for n > 1, so it is
    /// tempting to treat 1 as "not really a flood". The prune must not. The sibling test
    /// above uses 7, which is why it could not catch this.
    @MainActor
    func testFloodCadenceStillsWithCountOfOneStillPruneBeforeGenuineEvidence() {
        let store = EventStore(switchesForTesting: switches)
        let base = Date()
        let genuine = Event(startDate: base, endDate: base, triggeredSensors: [.motion])
        store.add(genuine)   // oldest of the batch — naive oldest-first pruning would drop it
        for i in 1...EventStore.maxIncidentEvents {
            let floodStill = Event(startDate: base.addingTimeInterval(Double(i)),
                                   endDate: base.addingTimeInterval(Double(i)),
                                   triggeredSensors: [.motion],
                                   mediaFilename: "flood-\(i).jpg",   // these carry evidence
                                   sustainedCount: 1)                 // exactly what the engine sets
            store.add(floodStill)
        }
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "capped at the retention limit")
        XCTAssertTrue(store.events.contains { $0.id == genuine.id },
                      "a flood still marked sustainedCount: 1 must not evict genuine evidence")
    }

    /// The half that actually catches the original defect: the engine's own flood-still
    /// factory must emit the marker. The two tests around this one pin the *prune* side —
    /// they construct the Event by hand and so would have passed throughout the bug.
    func testEngineFloodStillFactoryMarksTheRecordAsFlood() {
        let event = MonitoringEngine.makeFloodEvidenceEvent(
            sensors: [.motion, .touch], motionTrace: [], audioTrace: [],
            visionTrace: nil, offline: false)
        XCTAssertNotNil(event.sustainedCount,
                        "flood-cadence stills must carry the flood marker, or they are pruned as genuine evidence and evict real events")
        XCTAssertEqual(event.triggeredSensors, [.motion, .touch].sorted { $0.rawValue < $1.rawValue },
                       "sensors stay sorted by raw value, as every other event path does")
    }

    /// The same boundary for the media byte cap, which classifies on the identical
    /// predicate (`sustainedCount != nil` → `isFlood`) in a separate code path.
    func testMediaEvictionTreatsFloodStillsAsFloodAtCountOfOne() {
        let floodID = UUID(), genuineID = UUID()
        // Newest-first input, so the genuine event is the OLDEST and would go first
        // under a naive pass. Flood-first ordering must take the flood media instead.
        let sizes: [(id: UUID, isFlood: Bool, isSynced: Bool, bytes: Int64)] = [
            (floodID, true, false, 100),   // as produced by an Event with sustainedCount: 1
            (genuineID, false, false, 100),
        ]
        let evict = EventStore.mediaEvictionOrder(sizes: sizes, budget: 100).evict
        XCTAssertTrue(evict.contains(floodID), "flood media is evicted first")
        XCTAssertFalse(evict.contains(genuineID), "genuine media survives while flood media remains")
    }

    /// F-01: events captured while the disarm pad was open are marked owner-attributed
    /// (not deleted) once a correct PIN confirms it — the log stays append-only.
    @MainActor
    func testMarkOwnerAttributed() {
        let store = EventStore(switchesForTesting: switches)
        let mine = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        let theirs = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        store.add(mine)
        store.add(theirs)

        store.markOwnerAttributed([mine.id])

        XCTAssertEqual(store.events.first(where: { $0.id == mine.id })?.ownerAttributed, true)
        XCTAssertNil(store.events.first(where: { $0.id == theirs.id })?.ownerAttributed,
                     "an unrelated event is untouched")
        XCTAssertTrue(store.events.contains { $0.id == theirs.id }, "marking never removes the record")
    }

    /// F-17: the byte-cap eviction drops coalesced flood media before genuine media, so
    /// a burst of synthetic clips can't evict a real event's photo to stay under budget.
    /// The flood file is the newest: "oldest first" alone would pick the other two, so only
    /// the flood rule takes it (test-suite audit, EV37).
    func testByteCapEvictsFloodMediaBeforeGenuine() {
        let genuineOld = UUID(), genuineNewer = UUID(), floodNewest = UUID()
        // Newest-first, each 100 bytes; budget 150 forces freeing ~2 files.
        let sizes: [(id: UUID, isFlood: Bool, isSynced: Bool, bytes: Int64)] = [
            (floodNewest,  true,  false, 100),
            (genuineNewer, false, false, 100),
            (genuineOld,   false, false, 100),
        ]
        let evict = EventStore.mediaEvictionOrder(sizes: sizes, budget: 150).evict
        XCTAssertTrue(evict.contains(floodNewest), "flood media goes first, even the newest")
        XCTAssertTrue(evict.contains(genuineOld), "then the oldest genuine, to get under budget")
        XCTAssertFalse(evict.contains(genuineNewer),
                       "the newer genuine event's media is preserved although it is older than the flood media")
    }

    func testByteCapNoEvictionWhenUnderBudget() {
        let sizes: [(id: UUID, isFlood: Bool, isSynced: Bool, bytes: Int64)] =
            [(UUID(), true, false, 50), (UUID(), false, true, 50)]
        XCTAssertTrue(EventStore.mediaEvictionOrder(sizes: sizes, budget: 200).evict.isEmpty)
    }

    // MARK: - Encrypted-data reset requeue (34.H13)

    /// After a reset, "synced" is true of nothing — the sanctioned exception to sync-state
    /// monotonicity flips synced FIRST-HAND events back to pending so the retry machinery
    /// re-uploads. Mirrors stay put (eighth-review M4, overturning this test's original
    /// expectation): re-publishing a mirror stamps THIS device's name on another device's
    /// evidence and can race the capturing device's own richer re-upload under `.allKeys`.
    /// The capturing device owns re-upload; a mirror is a copy, not custody.
    func testRequeueFlipsSyncedFirstHandEventsButNeverMirrors() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let synced = Event(startDate: start, endDate: start, triggeredSensors: [.motion],
                           cloudSyncState: .synced)
        let mirror = Event(startDate: start, endDate: start, triggeredSensors: [.touch],
                           cloudSyncState: .synced, sourceDevice: "Desk iPhone")
        let localOnly = Event(startDate: start, endDate: start, triggeredSensors: [.touch],
                              cloudSyncState: .localOnly)
        let result = EventStore.requeuedForReupload([synced, mirror, localOnly])
        XCTAssertEqual(result.changed, 1)
        XCTAssertEqual(result.events.first { $0.id == synced.id }?.cloudSyncState, .pending,
                       "the purged cloud copy means synced is no longer true")
        XCTAssertEqual(result.events.first { $0.id == mirror.id }?.cloudSyncState, .synced,
                       "a mirror is never re-published by this device — wrong provenance, clobber risk")
        XCTAssertEqual(result.events.first { $0.id == localOnly.id }?.cloudSyncState, .localOnly,
                       "an event that never made it up is already in the retry set")
    }

    // MARK: - Retention protects what matters most (34.H5 / 1.2)

    /// The byte cap treats synced media as a local cache (the cloud holds it; B1 can bring
    /// it back) and pending media as evidence: synced goes first, pending only in a genuine
    /// storage emergency — and every unsynced discard, a flood file's too (BACKLOG 281's fable-1),
    /// is reported so the event can record
    /// that its capture was lost BEFORE upload, not silently read as synced later. The synced
    /// file is the newest: "oldest first" alone would take the pending one, so only the
    /// synced-first rule spares it (test-suite audit, EV38).
    func testByteCapEvictsSyncedMediaBeforePendingAndReportsDiscards() {
        let syncedNewest = UUID(), pendingMid = UUID(), floodOld = UUID()
        let sizes: [(id: UUID, isFlood: Bool, isSynced: Bool, bytes: Int64)] = [
            (syncedNewest, false, true,  100),
            (pendingMid,   false, false, 100),
            (floodOld,     true,  false, 100),
        ]
        // Budget 100: flood + synced free enough — the pending capture survives.
        let mild = EventStore.mediaEvictionOrder(sizes: sizes, budget: 100)
        XCTAssertEqual(mild.evict, [floodOld, syncedNewest], "the cloud holds the synced media; the pending capture stays")
        XCTAssertEqual(mild.discardedBeforeUpload, [floodOld],
                       "the unsynced flood file is reported for its event's mark; the synced one is a cache")
        // Budget 0: storage emergency — pending goes too, and IS reported.
        let emergency = EventStore.mediaEvictionOrder(sizes: sizes, budget: 0)
        XCTAssertEqual(emergency.evict, [floodOld, syncedNewest, pendingMid])
        XCTAssertEqual(emergency.discardedBeforeUpload, [floodOld, pendingMid],
                       "every unsynced file taken is reported, the flood file's and the pending capture's")
    }

    /// Within the incident pool: flood first, then synced, then pending. The separate
    /// status pool cannot take incident capacity, and incidents cannot take status capacity.
    func testCountEvictionKeepsStatusSeparateFromIncidentPriority() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID(), f = UUID()
        // Newest-first: A pending, B audit, C synced, D flood, E pending, F synced.
        let events: [EventStore.EvictionRow] = [
            .init(id: a),
            .init(id: b, isAudit: true),
            .init(id: c, isSynced: true),
            .init(id: d, isFlood: true),
            .init(id: e),
            .init(id: f, isSynced: true),
        ]
        XCTAssertEqual(EventStore.countEvictionOrder(events: events, incidentCap: 2, auditCap: 100), [d, f, c],
                       "flood, then synced oldest-first, then pending oldest-first; audit survives")
        XCTAssertEqual(EventStore.countEvictionOrder(events: events, incidentCap: 1, auditCap: 100), [d, f, c, e],
                       "the newest incident and the status row survive in their independent pools")
        XCTAssertTrue(EventStore.countEvictionOrder(events: events, incidentCap: 6, auditCap: 100).isEmpty)
    }

    /// B21 device regression: routine arm/disarm history must not consume the whole log
    /// and make each newly recorded incident evict the previous incident within one watch.
    @MainActor
    func testAnAuditHeavyLogRetainsFiveRecentIncidents() {
        var rows: [EventStore.EvictionRow] = (0..<EventStore.maxIncidentEvents).map { _ in
            .init(id: UUID(), isSynced: true, isAudit: true)
        }
        let incidents = (0..<5).map { _ in UUID() }
        for id in incidents {
            rows.insert(.init(id: id, isSynced: true), at: 0)
            let evicted = Set(EventStore.countEvictionOrder(events: rows, incidentCap: EventStore.maxIncidentEvents, auditCap: 100))
            rows.removeAll { evicted.contains($0.id) }
        }
        let retainedIncidents = Set(rows.filter { !$0.isAudit }.map(\.id))
        XCTAssertEqual(retainedIncidents, Set(incidents),
                       "older routine audit entries must not crowd out four of five new incidents")
        rows.insert(.init(id: UUID(), isSynced: true, isAudit: true), at: 0)
        let afterDisarm = Set(EventStore.countEvictionOrder(events: rows, incidentCap: EventStore.maxIncidentEvents, auditCap: 100))
        rows.removeAll { afterDisarm.contains($0.id) }
        XCTAssertEqual(Set(rows.filter { !$0.isAudit }.map(\.id)), Set(incidents),
                       "the disarm audit must not erase this watch's incident history")
        // More routine entries after the incidents than both limits together: a pool the two
        // kinds shared would now take the incidents as its oldest rows; the separate pools keep
        // them, and the routine entries keep to their own limit (test-suite audit, EV35).
        for _ in 0...(EventStore.maxIncidentEvents + 100) {
            rows.insert(.init(id: UUID(), isSynced: true, isAudit: true), at: 0)
            let evicted = Set(EventStore.countEvictionOrder(events: rows, incidentCap: EventStore.maxIncidentEvents, auditCap: 100))
            rows.removeAll { evicted.contains($0.id) }
        }
        XCTAssertEqual(Set(rows.filter { !$0.isAudit }.map(\.id)), Set(incidents),
                       "a long run of routine entries never takes incident capacity")
        XCTAssertEqual(rows.filter(\.isAudit).count, 100, "routine entries keep to their own limit")
    }

    /// 39.R1.6: the count cap must never evict the event being added. At cap with no older
    /// flood rows retained — the steady state, since flood rows always evict first — the
    /// flood pass walked all the way to the newest element and evicted the just-added
    /// coalesced record AT BIRTH: the onset vanished from the log, every later count update
    /// silently no-oped against a missing id, and each cadence still wrote a Media file
    /// nothing referenced. Retention exists to shed the OLDEST; the newest event is the
    /// record of what is happening right now, and is exempt from every pass.
    func testCountEvictionNeverTakesTheNewestEvent() {
        let newFlood = UUID()
        var rows: [EventStore.EvictionRow] = [.init(id: newFlood, isFlood: true)]
        rows += (0..<3).map { _ in .init(id: UUID(), isSynced: true) }   // older synced genuine
        let evicted = EventStore.countEvictionOrder(events: rows, incidentCap: 3, auditCap: 100)
        XCTAssertFalse(evicted.contains(newFlood),
                       "the just-added flood record must not self-evict at cap (39.R1.6)")
        XCTAssertEqual(evicted, [rows.last!.id],
                       "the oldest synced row — a cloud-recoverable cache copy — goes instead")
    }

    /// Ext-review #1 (2026-08-31): the newest-row exemption is a FIRST-HAND rationale
    /// (the just-added record of an incident in progress, 39.R1.6) — it must not shield a
    /// mirror. At cap, one merged mirror sorting newest with no older mirrors retained
    /// (the steady state, since mirrors evict first) slipped past the mirror pass, and a
    /// later pass deleted first-hand evidence and its media instead: one fabricated
    /// record per sync eroded the log, bypassing R3-4 at exactly this boundary.
    func testTheNewestRowBeingTheOnlyMirrorStillEvictsTheMirror() {
        let mirror = UUID()
        var rows: [EventStore.EvictionRow] = [.init(id: mirror, isSynced: true, isMirrored: true)]
        rows += (0..<3).map { _ in .init(id: UUID(), isSynced: true) }   // first-hand, cloud-backed
        XCTAssertEqual(EventStore.countEvictionOrder(events: rows, incidentCap: 3, auditCap: 100), [mirror],
                       "the mirror itself goes — a copy the cloud still holds — never first-hand evidence")
    }

    /// Fourth-pass R3-4, the eviction half: mirrors are copies — the capturing device and
    /// the cloud still hold them, and a re-fetch brings them back — so they evict before
    /// ANY first-hand class. Without this, bulk-inserted future-dated mirrors at cap pushed
    /// out genuine evidence and its local media: iCloud credentials reaching on-device
    /// evidence, exactly what tier-2 promises they cannot do.
    func testCountEvictionTakesMirrorsBeforeAnyFirstHandClass() {
        let newest = UUID(), mirror1 = UUID(), flood = UUID(), synced = UUID(), mirror2 = UUID()
        // Newest-first: a genuine pending capture, then a "fresh" mirror, a flood row,
        // a synced genuine, and an old mirror.
        let rows: [EventStore.EvictionRow] = [
            .init(id: newest),
            .init(id: mirror1, isSynced: true, isMirrored: true),
            .init(id: flood, isFlood: true),
            .init(id: synced, isSynced: true),
            .init(id: mirror2, isSynced: true, isMirrored: true),
        ]
        XCTAssertEqual(EventStore.countEvictionOrder(events: rows, incidentCap: 3, auditCap: 100), [mirror2, mirror1],
                       "both mirrors go — oldest first — before flood or synced first-hand rows")
        XCTAssertEqual(EventStore.countEvictionOrder(events: rows, incidentCap: 2, auditCap: 100), [mirror2, mirror1, flood],
                       "only once the mirrors are exhausted does the first-hand order resume")
        // A wall of future-dated mirrors above genuine evidence: the genuine rows survive.
        let genuine = UUID()
        var wall: [EventStore.EvictionRow] =
            (0..<4).map { _ in .init(id: UUID(), isSynced: true, isMirrored: true) }   // "newest" fabricated mirrors
        wall.append(.init(id: genuine, isSynced: true))               // the oldest row: real evidence
        XCTAssertFalse(EventStore.countEvictionOrder(events: wall, incidentCap: 2, auditCap: 100).contains(genuine),
                       "fabricated mirrors sorted above real evidence must evict themselves, not it")
    }

    /// An existing audit-heavy installation is trimmed without resetting its log or
    /// removing the retained incident's media. Further trips and disarm survive a reload.
    @MainActor
    func testLegacyStatusHeavyLogMigratesAndKeepsClipsAcrossDisarmAndReload() async throws {
        try await checkLegacyMigration(journalOnlyIncident: false)
    }

    @MainActor
    func testLegacyMigrationDuringJournalRecoveryRetiresEveryPrunedRow() async throws {
        try await checkLegacyMigration(journalOnlyIncident: true)
    }

    @MainActor
    private func checkLegacyMigration(journalOnlyIncident: Bool) async throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let media = root.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let clip = media.appendingPathComponent("retained.mov")
        let bytes = Data([1, 2, 3, 4])
        try bytes.write(to: clip)
        let now = Date()
        let status = (0..<499).map { i in
            Event(startDate: now.addingTimeInterval(-Double(i + 1)), endDate: now,
                  triggeredSensors: [], cloudSyncState: .synced, stateChange: "armed")
        }
        let incident = Event(startDate: now, endDate: now, triggeredSensors: [.motion],
                             mediaFilename: clip.lastPathComponent, cloudSyncState: .pending)
        let log = root.appendingPathComponent("events.json")
        try JSONEncoder().encode([incident] + status).write(to: log)
        let journal = root.appendingPathComponent("events.journal")
        let recovered = journalOnlyIncident
            ? [Event(startDate: now, endDate: now, triggeredSensors: [.audio])] : []
        let lines = ([incident] + status + recovered).reduce(into: Data()) { data, event in
            data.append(EventStore.journalLine(for: event)!)
        }
        try lines.write(to: journal)
        let store = EventStore(switchesForTesting: switches)
        XCTAssertEqual(store.events.count, 101 + recovered.count)
        XCTAssertEqual(Set(MonitoringEngine.beatSessions().map(\.id)), Set(status.map(\.id)),
                       "all legacy watch IDs must be registered before the status cap removes their arm rows")
        XCTAssertEqual(Set(store.events.filter(\.isStateChange).map(\.id)), Set(status.prefix(100).map(\.id)))
        XCTAssertEqual(try Data(contentsOf: clip), bytes)
        var incidents = Set([incident.id] + recovered.map(\.id))
        for _ in 0..<4 {
            let event = Event(startDate: now, endDate: now, triggeredSensors: [.touch])
            incidents.insert(event.id)
            store.add(event)
        }
        store.add(Event(startDate: now, endDate: now, triggeredSensors: [], stateChange: "disarmed"))
        let expected = Set(store.events.map(\.id))
        for _ in 0..<100 {
            if let data = try? Data(contentsOf: log),
               let disk = try? JSONDecoder().decode([Event].self, from: data),
               Set(disk.map(\.id)) == expected { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let disk = try JSONDecoder().decode([Event].self, from: Data(contentsOf: log))
        XCTAssertEqual(Set(disk.map(\.id)), expected, "the new limits must be durably saved")
        for _ in 0..<100 where FileManager.default.fileExists(atPath: journal.path) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path),
                       "status rows retired by migration must not replay from the journal next launch")
        let reopened = EventStore(switchesForTesting: switches)
        XCTAssertEqual(reopened.events.count, 105 + recovered.count)
        XCTAssertEqual(Set(reopened.events.filter { !$0.isStateChange }.map(\.id)), incidents)
        XCTAssertEqual(try Data(contentsOf: clip), bytes, "status trimming cannot delete an incident's clip")
    }

    /// Both budgets stay independent at capacity, including interrupted status rows;
    /// cloud copies in either pool cannot evict owned history or pending captures. Another device's status entries have
    /// a budget of their own (ADR 0088; item 242's round q): they stay beside a full status history, where they went
    /// first before; another device's incidents still go first.
    @MainActor
    func testFullPoolsRejectMirrorPressureAndKeepPendingIncidentOnNextCapture() throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let now = Date()
        let incidents = (0..<500).map { i in
            Event(startDate: now.addingTimeInterval(-Double(i)), endDate: now,
                  triggeredSensors: [.motion], cloudSyncState: i == 499 ? .pending : .synced)
        }
        let status = (0..<100).map { i in
            Event(startDate: now.addingTimeInterval(-Double(i)), endDate: now,
                  triggeredSensors: [], interrupted: true)
        }
        try JSONEncoder().encode(incidents + status).write(to: root.appendingPathComponent("events.json"))
        let store = EventStore(switchesForTesting: switches)
        let future = now.addingTimeInterval(86_400)
        let mirrors = (0..<20).map { i in
            Event(startDate: future, endDate: future, triggeredSensors: i < 10 ? [.motion] : [],
                  cloudSyncState: .synced, stateChange: i < 10 ? nil : "armed", sourceDevice: "Other phone")
        }
        _ = store.merge(mirrors)
        let statusCopies = Set(mirrors[10...].map(\.id))
        XCTAssertEqual(Set(store.events.map(\.id)), Set((incidents + status).map(\.id)).union(statusCopies),
                       "the incident copies go; the status copies stay, in a budget of their own")
        let capture = Event(startDate: future, endDate: future, triggeredSensors: [.touch])
        store.add(capture)
        let disarm = Event(startDate: future, endDate: future, triggeredSensors: [], stateChange: "disarmed")
        store.add(disarm)
        XCTAssertEqual(store.events.count, 610)
        XCTAssertTrue(statusCopies.isSubset(of: Set(store.events.map(\.id))), "another device's status entries stay")
        XCTAssertTrue(store.events.contains { $0.id == incidents.last?.id }, "pending evidence outlives synced evidence")
        XCTAssertFalse(store.events.contains { $0.id == incidents[498].id }, "oldest synced incident makes room")
        XCTAssertFalse(store.events.contains { $0.id == status.last?.id }, "only the oldest status makes room for disarm")
        XCTAssertTrue(store.events.contains { $0.id == capture.id })
        XCTAssertTrue(store.events.contains { $0.id == disarm.id })
    }

    /// 39.R1.6 + 31.F14: the launch sweep reclaims Media files nothing references — but
    /// deleting evidence by mistake is unforgivable, so the rule refuses wholesale while a
    /// corrupt-log backup exists (unreferenced media may be real evidence whose metadata was
    /// lost — F-11's backup is the tombstone), and leaves young files alone (a capture is
    /// stored moments before its event update lands; the sweep must never race that window).
    func testOrphanSweepTakesOnlyOldUnreferencedFilesAndRefusesAfterCorruption() {
        let now = Date()
        let old = now.addingTimeInterval(-172_800)     // two days
        let young = now.addingTimeInterval(-60)
        let onDisk = [(name: "a.jpg", modified: old),
                      (name: "b.jpg", modified: old),
                      (name: "c.mov", modified: young),
                      (name: "d.mov", modified: now.addingTimeInterval(3600))]   // future-dated
        XCTAssertEqual(EventStore.orphanedMediaNames(onDisk: onDisk, referenced: ["b.jpg"],
                                                     corruptBackupPresent: false, now: now),
                       ["a.jpg"],
                       "old + unreferenced is swept; referenced, young, and future-dated are not")
        XCTAssertTrue(EventStore.orphanedMediaNames(onDisk: onDisk, referenced: [],
                                                    corruptBackupPresent: true, now: now).isEmpty,
                      "a corrupt-log backup on disk means orphans may be evidence — refuse wholesale")
        XCTAssertTrue(EventStore.orphanedMediaNames(onDisk: [], referenced: [],
                                                    corruptBackupPresent: false, now: now).isEmpty)
    }

    // MARK: - Device-label fallback is the model name (owner's call, 2026-08-30)

    /// iOS reports a generic "iPhone" to apps, so an unlabeled device's mirrors were
    /// anonymous. The fallback is now the marketing name via a table generated from the
    /// SDK's own device-type registry; unknown identifiers pass through unchanged — honest
    /// beats guessed — and an empty identifier degrades to plain "iPhone".
    func testMarketingNameMapsKnownModelsAndPassesUnknownsThrough() {
        XCTAssertEqual(DeviceInfo.marketingName(forIdentifier: "iPhone18,4"), "iPhone Air")
        XCTAssertEqual(DeviceInfo.marketingName(forIdentifier: "iPhone18,1"), "iPhone 17 Pro")
        XCTAssertEqual(DeviceInfo.marketingName(forIdentifier: "iPhone12,8"),
                       "iPhone SE (2nd generation)")
        XCTAssertEqual(DeviceInfo.marketingName(forIdentifier: "iPhone19,9"), "iPhone19,9",
                       "an unknown identifier passes through — honest beats guessed")
        XCTAssertEqual(DeviceInfo.marketingName(forIdentifier: ""), "iPhone")
    }

    // MARK: - Media manifest (34's metadataJSON item + B1's robustness note)

    /// The manifest and the exfiltrator's record names share one token rule
    /// (`primaryMediaToken`/`secondaryMediaToken`), so the payload can never claim records
    /// the uploader didn't create — the one-value-two-readers class this codebase keeps
    /// re-learning, pinned here instead.
    func testMediaManifestMatchesTheUploadTokenRule() {
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        XCTAssertTrue(event.mediaManifest.isEmpty, "no media, no manifest")

        event.mediaFilename = "a.jpg"
        XCTAssertEqual(event.mediaManifest, ["primary"],
                       "no camera recorded — the uploader's fallback token, exactly")

        event.primaryCamera = "front"
        event.secondaryMediaFilename = "b.jpg"
        event.secondaryCamera = "rear"
        XCTAssertEqual(event.mediaManifest, ["front", "rear"])
        XCTAssertEqual(event.primaryMediaToken, "front")
        XCTAssertEqual(event.secondaryMediaToken, "rear")
    }

    // MARK: - Write-ahead journal (H4 / 31.F3; ADR 0005)

    /// The journal's contract in two pure functions: an event encodes to exactly one line
    /// (compact JSON never emits a raw newline — the invariant line-splitting rests on),
    /// and lines decode back losslessly by id.
    /// Ext-review #3 (2026-08-31): checkpoint coalescing REPLACED the pending id set, so
    /// an event persisted in snapshot A then evicted before snapshot B landed (inside the
    /// 50 ms debounce) kept its journal birth line forever — and every relaunch "recovered"
    /// the intentionally evicted event, evicting another row to make room. The union keeps
    /// every id that any successful persist of the burst contained, so the line retires.
    func testCheckpointCoalescingUnionsTheBurstsPersistedIDs() {
        let kept = UUID(), evicted = UUID(), added = UUID()
        XCTAssertEqual(EventStore.coalescedCheckpointIDs(pending: nil, newlyPersisted: [kept]),
                       [kept], "first schedule of the burst")
        XCTAssertEqual(EventStore.coalescedCheckpointIDs(pending: [kept, evicted],
                                                         newlyPersisted: [kept, added]),
                       [kept, evicted, added],
                       "an id persisted earlier in the burst then evicted STAYS retirable — replacing it orphaned its journal line and resurrected the event every launch")
    }

    /// Ext-review #3's second path, as it reads since item 182 (the recovered event comes in last and stays first; the cap
    /// takes the log's oldest arrival; gpt6.2-astra-i.14 named the old name's mismatch): a journal line whose event the cap
    /// immediately re-evicted at recovery survived EVERY checkpoint — each launch resurrected it,
    /// evicted it again, and left the line standing: churn forever and an ever-growing
    /// journal. (The suite's own shared container demonstrated it live: orphaned lines
    /// accumulated across runs until every store init paid a visible recover-and-prune
    /// tax.) The persist that durably records the eviction now retires the line too.
    @MainActor
    func testRecoveryKeepsItsEventFirstAndRetiresItsLineOnceThePersistLands() async throws {
        // Fill the log to cap with fresh events so anything older is evicted on sight.
        let filler = EventStore(switchesForTesting: switches)
        let base = Date()
        for i in 0..<(EventStore.maxIncidentEvents + 1) {
            filler.add(Event(startDate: base.addingTimeInterval(Double(i)),
                             endDate: base.addingTimeInterval(Double(i)),
                             triggeredSensors: [.motion]))
        }
        // The burst's writes land before the next store opens the folder: a drain of the store's queue, a turn for the
        // journal's checkpoint, and a drain again (gpt6.2-astra-h.11). Whether that checkpoint has ended changes nothing
        // this test asserts (gpt6.2-astra-i.14).
        filler.drainIOForTesting()
        try await Task.sleep(nanoseconds: 300_000_000)
        filler.drainIOForTesting()
        try await Task.sleep(nanoseconds: 100_000_000)
        // Seed an orphan line: an OLD event whose metadata write "never landed".
        let old = Event(startDate: base.addingTimeInterval(-86_400),
                        endDate: base.addingTimeInterval(-86_400), triggeredSensors: [.motion])
        // The stores keep this test's own folder (item 84), so the orphan goes there — this used
        // to plant it in the test host's real journal.
        let journal = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.journal")
        var seeded = (try? Data(contentsOf: journal)) ?? Data()
        seeded.append(try XCTUnwrap(EventStore.journalLine(for: old)))
        try seeded.write(to: journal)

        // A relaunch: recovery brings back the event whose write never landed, the last thing that came in, so it stays
        // first whatever its time and the cap takes the log's oldest arrival instead (item 182, codex-1 on 995f7d98: never a
        // sort by time, which a clock set back would steer)…
        let store = EventStore(switchesForTesting: switches)
        XCTAssertEqual(store.events.first?.id, old.id, "the recovered event came in last: kept, first")
        // …and the line must RETIRE once the persist lands (poll past the async tail), never resurrecting at every launch.
        var lineGone = false
        for _ in 0..<20 {
            try await Task.sleep(nanoseconds: 100_000_000)
            let data = (try? Data(contentsOf: journal)) ?? Data()
            if !EventStore.journaledEvents(in: data).contains(where: { $0.id == old.id }) {
                lineGone = true
                break
            }
        }
        XCTAssertTrue(lineGone,
                      "the recovered event's journal line retires — it must not resurrect at every launch")
    }

    /// BACKLOG 53: every birth-line append is full-synced before `add` returns — the barrier
    /// that turns "survives a kill" into "survives a power cut" — and the lines retire only
    /// behind a full sync of the log that supersedes them, so the guarantee cannot leak
    /// through the retirement itself.
    @MainActor
    func testEveryJournalAppendIsFullySyncedBeforeAddReturns() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisJournalSync-" + UUID().uuidString, isDirectory: true)
        let classFolder = EventStore.rootOverrideForTesting
        EventStore.rootOverrideForTesting = root
        defer {
            EventStore.rootOverrideForTesting = classFolder   // the class tearDown removes that one (item 84)
            try? FileManager.default.removeItem(at: root)
        }
        let store = EventStore(switchesForTesting: switches)
        for i in 1...3 {
            store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
            XCTAssertEqual(store.journalFullSyncsForTesting, i, "append \(i) was synced before add returned")
        }
        let journal = root.appendingPathComponent("events.journal")
        for _ in 0..<100 where FileManager.default.fileExists(atPath: journal.path) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path), "every line retired once the log persisted")
        XCTAssertGreaterThanOrEqual(store.logFullSyncsForTesting, 1, "and the log was synced before they went")
    }

    func testJournalLinesRoundTripOneEventPerLine() throws {
        let birth = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion, .power])
        let audit = Event(startDate: Date(), endDate: Date(), triggeredSensors: [],
                          cloudSyncState: .pending, stateChange: "armed")
        let lines = [try XCTUnwrap(EventStore.journalLine(for: birth)),
                     try XCTUnwrap(EventStore.journalLine(for: audit))]
        for line in lines {
            XCTAssertEqual(line.last, 0x0A, "every line ends in exactly one newline")
            XCTAssertFalse(line.dropLast().contains(0x0A), "no interior newline — one event, one line")
        }
        let recovered = EventStore.journaledEvents(in: lines[0] + lines[1])
        XCTAssertEqual(recovered.map(\.id), [birth.id, audit.id])
    }

    /// An append the kill cut mid-write — the file's whole reason to exist — leaves a torn
    /// final line; neither it nor a garbage line may void the intact entries around them.
    func testJournalParseSkipsGarbageAndTornLines() throws {
        let good = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.audio])
        let goodLine = try XCTUnwrap(EventStore.journalLine(for: good))
        var data = Data("not json at all\n".utf8)
        data.append(goodLine)
        data.append(goodLine.dropLast(12))   // torn: cut mid-write, no trailing newline
        XCTAssertEqual(EventStore.journaledEvents(in: data).map(\.id), [good.id],
                       "the intact line survives; garbage and the torn tail are skipped")
    }

    /// The discard marker round-trips and decodes as nil on events saved before it existed.
    func testMediaDiscardedBackwardCompatibleDecode() throws {
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        XCTAssertNil(try JSONDecoder().decode(Event.self,
                     from: JSONEncoder().encode(event)).mediaDiscarded)
        event.mediaDiscarded = true
        XCTAssertEqual(try JSONDecoder().decode(Event.self,
                       from: JSONEncoder().encode(event)).mediaDiscarded, true)
    }

    /// New optional field decodes fine on events saved before it existed (nil → false).
    func testOwnerAttributedBackwardCompatibleDecode() throws {
        let legacy = Data("""
        {"id":"\(UUID().uuidString)","startDate":0,"endDate":0,"triggeredSensors":["motion"],\
        "motionTrace":[],"audioTrace":[],"cloudSyncState":"pending"}
        """.utf8)
        let e = try JSONDecoder().decode(Event.self, from: legacy)
        XCTAssertNil(e.ownerAttributed)
    }

    // MARK: - Merging mirrored evidence from iCloud (BACKLOG 9b)

    private func event(_ id: UUID, at seconds: TimeInterval, from device: String? = nil) -> Event {
        let t = Date(timeIntervalSince1970: seconds)
        return Event(id: id, startDate: t, endDate: t, triggeredSensors: [.motion],
                     sourceDevice: device)
    }

    /// **The safety property the whole feature rests on.** A fetch may only ever ADD. If an
    /// incoming copy shares an id with an event already in the log, the local one is kept
    /// untouched — first-hand evidence captured on this device outranks a claim arriving over
    /// the network, and an update path is precisely where a merge bug could damage real
    /// evidence. This is also what stops a device re-fetching its own uploads and duplicating
    /// its entire log every refresh.
    func testMergeNeverOverwritesOrDuplicatesAnExistingEvent() {
        let sharedID = UUID()
        let local = [event(sharedID, at: 100)]                      // captured here, media on disk
        let incoming = [event(sharedID, at: 100, from: "iPad")]     // the same event, mirrored back

        let merged = EventStore.merged(local: local, incoming: incoming)
        XCTAssertEqual(merged.count, 1, "the same event must not appear twice")
        XCTAssertNil(merged.first?.sourceDevice,
                     "the LOCAL copy wins — a mirror must never overwrite first-hand evidence")
    }

    // MARK: - Monotonic updates and mirror enrichment survival (reviews 6/8: F2 + M3)

    /// Sixth-review F2: `respond()` holds a pre-capture value copy across the whole capture;
    /// a disarm meanwhile attributes the STORED copy. The write-back of the stale copy must
    /// not erase that — attribution is monotonic at true.
    @MainActor
    func testUpdatePreservesOwnerAttributionSetMidCapture() {
        let store = EventStore(switchesForTesting: switches)
        let e = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        store.add(e)
        store.markOwnerAttributed([e.id])

        var stale = e                      // the pre-capture copy: no attribution
        stale.mediaFilename = "clip.mov"   // capture completed, media attached
        store.update(stale)

        let stored = store.events.first { $0.id == e.id }
        XCTAssertEqual(stored?.ownerAttributed, true,
                       "the disarm's attribution must survive the capture's whole-value write-back")
        XCTAssertEqual(stored?.mediaFilename, "clip.mov", "the capture's own fields still land")
    }

    /// The `.synced` half of the same rule: a whole-value update used to bypass the
    /// `setSyncState` monotonic guard entirely.
    @MainActor
    func testUpdatePreservesSyncedStateAgainstStaleCopy() {
        let store = EventStore(switchesForTesting: switches)
        let e = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion])
        store.add(e)
        store.setSyncState(.synced, for: e.id)

        let stale = e                      // still .pending from creation
        store.update(stale)

        XCTAssertEqual(store.events.first { $0.id == e.id }?.cloudSyncState, .synced,
                       "a stale copy's write-back must not walk a synced event back to pending")
    }

    /// Eighth-review M3: a mirror the owner downloaded full evidence onto is later superseded
    /// by a higher-revision cloud copy — whose `mediaFilename` is nil by construction. The
    /// downloaded file's reference must survive the supersede, or the orphan sweep deletes it.
    func testSupersedingMirrorKeepsDownloadedMedia() {
        let id = UUID()
        var enriched = event(id, at: 100, from: "iPhone Air")
        enriched.cloudRevision = 2
        enriched.mediaFilename = "downloaded.jpg"

        var incoming = event(id, at: 100, from: "iPhone Air")
        incoming.cloudRevision = 3        // later revision, no media by construction

        let merged = EventStore.merged(local: [enriched], incoming: [incoming])
        XCTAssertEqual(merged.first?.cloudRevision, 3, "the later revision must still supersede")
        XCTAssertEqual(merged.first?.mediaFilename, "downloaded.jpg",
                       "locally-downloaded evidence must survive the supersede")
    }

    func testMergeAddsUnseenEventsNewestFirst() {
        let older = UUID(), newer = UUID(), local = UUID()
        let merged = EventStore.merged(
            local: [event(local, at: 200)],
            incoming: [event(older, at: 100, from: "iPad"), event(newer, at: 300, from: "iPad")])

        XCTAssertEqual(merged.map(\.id), [newer, local, older],
                       "merged log stays newest-first regardless of fetch order")
        XCTAssertEqual(merged.filter(\.isMirrored).count, 2)
    }

    /// A server returning the same record twice in one page must not produce two log entries.
    func testMergeDedupesWithinTheIncomingBatch() {
        let id = UUID()
        let merged = EventStore.merged(
            local: [], incoming: [event(id, at: 100, from: "iPad"), event(id, at: 100, from: "iPad")])
        XCTAssertEqual(merged.count, 1)
    }

    /// The restore case: a reinstall starts with an empty log, so everything mirrored comes
    /// back — and every one of them is marked as a copy, because the media did not come with it.
    func testMergeIntoAnEmptyLogRestoresEverythingAsMirrored() {
        let merged = EventStore.merged(
            local: [], incoming: [event(UUID(), at: 100, from: "iPhone"), event(UUID(), at: 200, from: "iPhone")])
        XCTAssertEqual(merged.count, 2)
        XCTAssertTrue(merged.allSatisfy(\.isMirrored))
    }

    /// A mirror copy of the same revision replaces the one held only when neither count goes
    /// down: a copy that counts more flood trips but fewer wrong PINs is refused, and so is the
    /// reverse, so a stale duplicate can never walk either count back (the 1.4 review's test
    /// gap, item 89). Growth in one count with the other unchanged is still taken.
    func testAnEqualRevisionCopyWhoseCountsDisagreeIsRefused() {
        let start = Date(timeIntervalSince1970: 1_000)
        let id = UUID()
        func copy(floods: Int?, attempts: Int?) -> Event {
            Event(id: id, startDate: start, endDate: start, triggeredSensors: [.motion, .touch],
                  sustainedCount: floods, sourceDevice: "iPhone Air", cloudRevision: 2, wrongPINCount: attempts)
        }
        XCTAssertFalse(EventStore.supersedes(incoming: copy(floods: 5, attempts: 1), existing: copy(floods: 3, attempts: 2)),
                       "more floods, fewer attempts: refused")
        XCTAssertFalse(EventStore.supersedes(incoming: copy(floods: 2, attempts: 3), existing: copy(floods: 3, attempts: 2)),
                       "more attempts, fewer floods: refused")
        XCTAssertTrue(EventStore.supersedes(incoming: copy(floods: 5, attempts: 2), existing: copy(floods: 3, attempts: 2)),
                      "more floods, the same attempts: taken")
        XCTAssertTrue(EventStore.supersedes(incoming: copy(floods: 3, attempts: 3), existing: copy(floods: 3, attempts: nil)),
                      "an attempt count where there was none: taken")
    }

    func testMergeWithNothingNewLeavesTheLogIdentical() {
        let id = UUID()
        let local = [event(id, at: 100)]
        XCTAssertEqual(EventStore.merged(local: local, incoming: [event(id, at: 100, from: "iPad")]).map(\.id),
                       local.map(\.id))
        XCTAssertEqual(EventStore.merged(local: local, incoming: []).map(\.id), local.map(\.id))
    }

    // MARK: - The Event Log's "not yet synced" count (BACKLOG 8 follow-up)

    private func ev(_ state: CloudSyncState, stateChange: String? = nil) -> Event {
        Event(id: UUID(),
              startDate: Date(timeIntervalSince1970: 1_700_000_000),
              endDate: Date(timeIntervalSince1970: 1_700_000_003),
              triggeredSensors: stateChange == nil ? [.motion] : [],
              cloudSyncState: state,
              stateChange: stateChange)
    }

    /// Regression for a claim that went stale rather than a bug that was written: arm/disarm
    /// records were excluded from this count because they "never sync", which was true until
    /// BACKLOG 8 began pushing the audit trail. While the exclusion stood, a disarm record
    /// that failed to upload produced no warning anywhere — and that is the upload failure
    /// that matters most, since the cloud copy is the only reason a disarm entry survives an
    /// attacker who deletes the app.
    func testArmDisarmRecordsCountTowardTheUnsyncedBanner() {
        let events = [ev(.synced), ev(.pending, stateChange: "disarmed"), ev(.localOnly, stateChange: "armed")]
        XCTAssertEqual(EventStore.unsyncedCount(in: events), 2,
                       "a state change that never reached iCloud has to be visible as such")
    }

    func testFullySyncedLogReportsNothingOutstanding() {
        let events = [ev(.synced), ev(.synced, stateChange: "armed"), ev(.synced, stateChange: "disarmed")]
        XCTAssertEqual(EventStore.unsyncedCount(in: events), 0,
                       "synced arm/disarm rows must not keep the banner up forever")
    }

    /// The badge text is user-facing copy, and "Cloud" was ambiguous about *whose* cloud — the
    /// one thing this app is at pains to be clear about, since there is no developer server.
    func testSyncBadgeNamesTheDestinationExplicitly() {
        XCTAssertEqual(CloudSyncState.synced.displayName, "iCloud synced")
        XCTAssertEqual(CloudSyncState.pending.displayName, "Syncing…")
        XCTAssertEqual(CloudSyncState.localOnly.displayName, "Local only")
    }

    // MARK: - Unlock reconciliation (external review 2026-08-26, finding 1)

    private func logEntry(_ minutesAgo: Int, stateChange: String? = nil) -> Event {
        let t = Date(timeIntervalSince1970: 1_700_000_000 - Double(minutesAgo) * 60)
        return Event(startDate: t, endDate: t, triggeredSensors: stateChange == nil ? [.motion] : [],
                     stateChange: stateChange)
    }

    /// The data-loss path this replaces: a force-quit followed by a background launch before
    /// first unlock. The engine is constructed, logs an interrupted-session event, and the log
    /// on disk is still encrypted and unread — so the in-memory array is non-empty when the
    /// device unlocks. The old reconciliation kept ONLY those in-memory entries and let the next
    /// write put them over the entire historical log.
    func testUnlockKeepsBothTheDiskLogAndWhatWasQueuedWhileLocked() {
        let disk = [logEntry(10), logEntry(20), logEntry(30)]
        let queued = [logEntry(1, stateChange: "interrupted")]

        let out = EventStore.reconciledAfterUnlock(disk: disk, queued: queued)

        XCTAssertEqual(Set(out.map(\.id)), Set((disk + queued).map(\.id)),
                       "no first-hand record may be dropped from either side")
        XCTAssertEqual(out.count, 4)
        XCTAssertEqual(out.first?.id, queued[0].id, "newest first, like the rest of the log")
    }

    /// A queued entry that already reached disk must not double up.
    func testUnlockReconciliationDoesNotDuplicateAnEntryPresentOnBothSides() {
        let shared = logEntry(5)
        let out = EventStore.reconciledAfterUnlock(disk: [shared, logEntry(60)], queued: [shared])
        XCTAssertEqual(out.count, 2)
    }

    /// The ordinary case — nothing was added while locked — still yields exactly the disk log.
    func testUnlockWithNothingQueuedYieldsTheDiskLogUnchanged() {
        let disk = [logEntry(10), logEntry(20)]
        XCTAssertEqual(EventStore.reconciledAfterUnlock(disk: disk, queued: []).map(\.id),
                       disk.map(\.id))
    }

    // MARK: - Clip protection transaction (34-review B3)

    private struct StubProtectionError: Error {}

    /// If the protection attribute cannot be applied to a just-moved clip, the file must be
    /// removed before the error propagates — otherwise the store reports "not stored" while
    /// an untracked clip sits on disk at the temp file's weaker protection, invisible to the
    /// byte cap and the sweeper.
    func testAClipWhoseProtectionFailsIsRemovedNotAbandoned() throws {
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("b3-\(UUID().uuidString).mov")
        try Data([0x01]).write(to: dest)
        XCTAssertThrowsError(try EventStore.applyClipProtectionOrRemove(at: dest) { _ in
            throw StubProtectionError()
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path),
                       "the failed clip must not be left behind")
    }

    func testAClipWhoseProtectionSucceedsIsKept() throws {
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("b3-\(UUID().uuidString).mov")
        try Data([0x01]).write(to: dest)
        defer { try? FileManager.default.removeItem(at: dest) }
        try EventStore.applyClipProtectionOrRemove(at: dest) { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.path))
    }

    // MARK: - Orphaned-clip sweeper scope (34-review P3)

    /// The sweeper's comment always said "only our own UUID-named clips"; the code deleted
    /// every sufficiently old .mov in tmp. The UUID check is now enforced.
    func testSweeperOnlyTouchesUUIDNamedClips() throws {
        let tmp = FileManager.default.temporaryDirectory
        let ours = tmp.appendingPathComponent(UUID().uuidString + ".mov")
        let foreign = tmp.appendingPathComponent("not-a-uuid-\(Int.random(in: 0..<1_000_000)).mov")
        try Data([0x01]).write(to: ours)
        try Data([0x01]).write(to: foreign)
        defer { try? FileManager.default.removeItem(at: foreign) }
        CameraController.sweepOrphanedClips(olderThan: -1)   // negative age: everything is old enough
        XCTAssertFalse(FileManager.default.fileExists(atPath: ours.path), "our orphan is swept")
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path),
                      "a file the app didn't name is never deleted")
    }

    // MARK: - Sync-state monotonicity (34-review H9)

    /// Several retry paths can race one event; a late duplicate's failure must not walk an
    /// already-synced event back to pending/local-only — the record is on the server.
    func testSyncStateNeverLeavesSyncedImplicitly() {
        XCTAssertFalse(EventStore.mayTransitionSyncState(from: .synced, to: .pending))
        XCTAssertFalse(EventStore.mayTransitionSyncState(from: .synced, to: .localOnly))
        XCTAssertTrue(EventStore.mayTransitionSyncState(from: .synced, to: .synced))
        XCTAssertTrue(EventStore.mayTransitionSyncState(from: .pending, to: .synced))
        XCTAssertTrue(EventStore.mayTransitionSyncState(from: .pending, to: .localOnly))
        XCTAssertTrue(EventStore.mayTransitionSyncState(from: .localOnly, to: .pending),
                      "a retry may reopen a local-only event on reconnect")
    }

    // MARK: - Merge persistence (34-review H8)

    /// A mirror superseded by a later revision of itself keeps the event COUNT identical —
    /// and the old count-keyed persist guard skipped the write, so the F5 enrichment repair
    /// lived only in memory and evaporated at the next launch. What a merge CHANGED decides.
    func testAnEnrichmentOnlyMergeReportsAnUpdate() {
        let id = UUID()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let sparse = Event(id: id, startDate: start, endDate: start, triggeredSensors: [.motion],
                           cloudSyncState: .synced, sourceDevice: "Desk iPhone", cloudRevision: 1)
        let rich = Event(id: id, startDate: start, endDate: start.addingTimeInterval(4),
                         triggeredSensors: [.motion], thumbnailData: Data([0xAB]),
                         cloudSyncState: .synced, sourceDevice: "Desk iPhone", cloudRevision: 2)
        let after = EventStore.merged(local: [sparse], incoming: [rich])
        let changes = EventStore.mergeChanges(from: [sparse], to: after)
        XCTAssertEqual(changes.inserted, 0)
        XCTAssertEqual(changes.updated, 1, "the enrichment is a change and must persist")
        // A merge that changes nothing reports nothing — no spurious disk writes.
        let again = EventStore.mergeChanges(from: after,
                                            to: EventStore.merged(local: after, incoming: [rich]))
        XCTAssertEqual(again.inserted, 0)
        XCTAssertEqual(again.updated, 0)
    }

    // MARK: - Corruption tombstones age out (seventh-review #6)

    /// The settings stashes' rule (seventh review, #6): newest three kept within a month,
    /// everything else reaped - and a future-dated stamp reads as young (the sweep's own
    /// clock-weirdness rule). Set-aside event logs used it too until item 120 (F5): they are kept.
    func testReapableCorruptArtifactsKeepsNewestThreeForAMonth() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let day = 86_400.0
        let stamps: [(name: String, date: Date)] = [
            ("old", now.addingTimeInterval(-45 * day)),      // past the month: reaped
            ("d3", now.addingTimeInterval(-3 * day)),
            ("d2", now.addingTimeInterval(-2 * day)),
            ("d1", now.addingTimeInterval(-1 * day)),
            ("d4", now.addingTimeInterval(-4 * day)),        // young but 4th-newest: reaped
            ("future", now.addingTimeInterval(5 * day))      // clock weirdness: young, and newest
        ]
        let reaped = Set(EventStore.reapableCorruptArtifacts(stamps: stamps, now: now))
        XCTAssertEqual(reaped, ["old", "d4", "d3"],
                       "45d-old ages out; the 4th/5th-newest go; newest three (future, d1, d2) survive")

        XCTAssertTrue(EventStore.reapableCorruptArtifacts(
            stamps: [("lone", now.addingTimeInterval(-31 * day))], now: now).contains("lone"),
            "even a lone tombstone ages out after the month - the sweep must resume eventually")
        XCTAssertTrue(EventStore.reapableCorruptArtifacts(stamps: [], now: now).isEmpty)
    }

    func testCorruptArtifactDateParsesEmbeddedStamp() {
        XCTAssertEqual(EventStore.corruptArtifactDate("events.corrupt-1700000000.json"),
                       Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(EventStore.corruptArtifactDate("com.malinois.settings.corrupt-42"),
                       Date(timeIntervalSince1970: 42))
        XCTAssertNil(EventStore.corruptArtifactDate("events.corrupt-.json"), "no digits, no date")
        XCTAssertNil(EventStore.corruptArtifactDate("events.json"), "not a tombstone at all")
    }

    func testBothCaptureFailureHistoryIsOptionalInSavedEvents() throws {
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        let legacy = try JSONEncoder().encode(event)
        XCTAssertNil(try JSONDecoder().decode(Event.self, from: legacy).captureFailuresByCamera)
        event.captureFailuresByCamera = ["rear": "storageFailed"]
        let saved = try JSONDecoder().decode(Event.self, from: JSONEncoder().encode(event))
        XCTAssertEqual(saved.captureFailuresByCamera, ["rear": "storageFailed"])
    }

    func testBothCaptureFailureMessagesDescribeOriginalCoverageInCameraOrder() {
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch],
                          mediaFilename: "front.jpg")
        event.captureFailuresByCamera = ["rear": "storageFailed", "front": "cameraUnavailable"]
        XCTAssertEqual(event.captureFailureMessages, [
            "Front camera, original capture: the camera could not be started.",
            "Rear camera, original capture: the capture could not be written to storage."
        ])
        event.captureFailuresByCamera = ["rear": "storageFailed"]
        XCTAssertFalse(event.captureFailureMessages.contains { $0.contains("came back") })
        XCTAssertEqual(event.captureFailureMessages.count, 1)
    }

    func testLegacyRearOnlyStorageFailureIsNotDescribedAsARetry() {
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch],
                          secondaryMediaFilename: "rear.mov", captureFailure: "storageFailed")
        XCTAssertEqual(event.captureFailureMessages,
                       ["Capture issue - the capture could not be written to storage. Saved evidence is available."])
    }

    func testLegacyManifestOnlyStorageFailureIsNotDescribedAsARetry() {
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch],
                          captureFailure: "storageFailed", cloudMediaManifest: ["rear"])
        XCTAssertEqual(event.captureFailureMessages,
                       ["Capture issue - the capture could not be written to storage. Saved evidence is available."])
    }

    // MARK: - Item 220's defect 2: what the store keeps for its file queue is held there by its type
    //
    // An outside reading of 1.11's public source (the owner, 2026-11-09: into 1.12, "a for defect 2"): five fields of the
    // store were `nonisolated(unsafe)`, confined to its file queue only by their comments, so a new use from another
    // thread would compile and race. Each now has one way in, `QueueConfined`, which in Debug builds, the tests'
    // builds, checks every use is on that queue. Written before the change, red at that commit against a stub that does
    // not check.

    /// A value confined to a queue is read and changed on that queue without a word, and a use from anywhere else is
    /// reported: to a test's hook here, by a stop otherwise.
    func testAQueueConfinedValueReportsAUseOffItsQueue() {
        let queue = DispatchQueue(label: "com.malinois.tests.confined")
        let value = QueueConfined(1, onQueueLabelled: "com.malinois.tests.confined")
        let reports = TestCount()
        QueueConfinement.violationForTesting = { reports.add() }
        defer { QueueConfinement.violationForTesting = nil }
        queue.sync {
            XCTAssertEqual(value.get(), 1)
            value.set(2)
            XCTAssertEqual(value.update { $0 += 1; return $0 }, 3)
        }
        XCTAssertEqual(reports.count, 0, "on its queue: nothing to report")
        XCTAssertEqual(value.get(), 3, "the value is still given")
        XCTAssertEqual(reports.count, 1, "a read off its queue is reported")
        value.set(5)
        XCTAssertEqual(reports.count, 2, "and a write")
        value.update { $0 += 1 }
        XCTAssertEqual(reports.count, 3, "and a change in place")
        DispatchQueue(label: "com.malinois.tests.another").sync { _ = value.get() }
        XCTAssertEqual(reports.count, 4, "another queue is not its queue")
    }
}

/// Counts from any thread.
private final class TestCount: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
}
