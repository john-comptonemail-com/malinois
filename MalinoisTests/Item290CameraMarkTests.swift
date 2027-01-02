//
//  Item290CameraMarkTests.swift
//  MalinoisTests
//
//  Of a capture of two cameras the size limit takes both files, and one of them may not have reached iCloud (ADR 0117, and ADR 0132's fact `camerasLost`). iCloud is asked
//  about each of the two, and the one that it doesn't have is noted on the event for good. Until 1.18 one file there was enough: nothing was asked of the other
//  and nothing said of it. The lines on the event's screen are in Item290LostCameraTests. Written before the change, red at that commit unless marked a guard.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290CameraMarkTests: XCTestCase {
    nonisolated(unsafe) private var root: URL!   // set in setUp alone, on the main thread as every test

    override func setUpWithError() throws {
        try super.setUpWithError()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290CameraMark")
        root = try XCTUnwrap(EventStore.rootOverrideForTesting)
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The front's file is known to be in iCloud, the rear's isn't: iCloud is asked, and has the front's alone. The rear's is lost, in the saved log too, and the badge
    /// speaks of the record alone, also once the event is sent. Red: nothing was asked, nothing said, and the event turned green.
    func testOneCamerasLostFileIsNamed() async throws {
        let store = EventStore(), event = try twoCameras(landed: ["front"])
        await takenByTheLimit(event, in: store)
        XCTAssertEqual(now(event, store)?.mediaDiscardUnchecked, true, "to be asked")
        XCTAssertEqual(store.capturesAwaitingDiscardCheck.map(\.id), [event.id])
        XCTAssertNil(now(event, store)?.camerasLost, "nothing is called lost before the answer")

        store.resolveDiscardCheck(event.id, landed: ["front"], epoch: nil)
        XCTAssertEqual(now(event, store)?.camerasLost, ["rear"])
        XCTAssertNil(now(event, store)?.mediaDiscardUnchecked)
        XCTAssertNotEqual(now(event, store)?.mediaDiscarded, true, "the front's is there")
        XCTAssertEqual(now(event, store)?.cloudSyncState, .pending, "no send for this alone, and none less")
        store.setSyncState(.synced, for: event.id)
        XCTAssertEqual(now(event, store)?.onlyItsRecordIsKnownSynced, true, "Record synced, for good")
        store.drainIOForTesting()
        XCTAssertEqual(now(event, EventStore())?.camerasLost, ["rear"])
    }

    /// iCloud has both after all: its receipt was lost on the way. Nothing is marked, and the event reads as before. Red: iCloud was not asked.
    func testOneCamerasFileThatICloudHasIsNotCalledLost() async throws {
        let store = EventStore(), event = try twoCameras(landed: ["front"])
        await takenByTheLimit(event, in: store)
        store.resolveDiscardCheck(event.id, landed: ["front", "rear"], epoch: nil)
        let after = try XCTUnwrap(now(event, store))
        XCTAssertEqual(after.uploadedMedia, ["front", "rear"])
        XCTAssertNil(after.camerasLost)
        XCTAssertNil(after.mediaDiscardUnchecked)
        XCTAssertFalse(after.onlyItsRecordIsKnownSynced)
    }

    /// Of neither anything was known, which was asked before too: iCloud has the rear's, so the front's is lost; and with neither there the whole capture is, by the
    /// older mark alone. Red: nothing was said of the front's.
    func testOfTwoThatNothingIsKnownOfTheMissingOneIsNamed() async throws {
        for (landed, lost) in [(["rear"], ["front"]), ([], nil)] as [(Set<String>, [String]?)] {
            let store = EventStore(), event = try twoCameras(landed: nil)
            await takenByTheLimit(event, in: store)
            store.resolveDiscardCheck(event.id, landed: landed, epoch: nil)
            XCTAssertEqual(now(event, store)?.camerasLost, lost, "\(landed)")
            XCTAssertEqual(now(event, store)?.mediaDiscarded == true, landed.isEmpty, "\(landed)")
            store.drainIOForTesting()
        }
    }

    /// What can never have gone up is lost at once, with nothing to ask: the one camera's file, or the whole capture. Red: nothing for the one camera.
    func testWhatNeverWentUpIsLostAtOnce() async throws {
        for (landed, lost) in [(["front"], ["rear"]), (nil, nil)] as [([String]?, [String]?)] {
            let store = EventStore(), event = try twoCameras(landed: landed)
            store.discardNeedsCheck = { _ in false }
            await takenByTheLimit(event, in: store)
            XCTAssertEqual(now(event, store)?.camerasLost, lost)
            XCTAssertEqual(now(event, store)?.mediaDiscarded == true, landed == nil)
            XCTAssertNil(now(event, store)?.mediaDiscardUnchecked)
            store.drainIOForTesting()
        }
    }

    /// A download has brought the rear's back before iCloud's answer: it is here, so it isn't lost. And where the media folder can't be looked into, nothing is claimed
    /// and the question stays. Red: nothing was asked.
    func testAFileThatIsHereAgainIsNotLost() async throws {
        let store = EventStore(), event = try twoCameras(landed: ["front"])
        await takenByTheLimit(event, in: store)
        store.mediaBudgetForTesting = nil
        var back = try XCTUnwrap(now(event, store))
        back.secondaryMediaFilename = try file()
        store.update(back)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: store.mediaDirectory.path)
        store.resolveDiscardCheck(event.id, landed: ["front"], epoch: nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.mediaDirectory.path)
        XCTAssertEqual(now(event, store)?.mediaDiscardUnchecked, true, "a look that failed says nothing")
        XCTAssertNil(now(event, store)?.camerasLost)
        store.resolveDiscardCheck(event.id, landed: ["front"], epoch: nil)
        XCTAssertNil(now(event, store)?.mediaDiscardUnchecked)
        XCTAssertNil(now(event, store)?.camerasLost, "it is here")
    }

    /// One camera's file is back by a download, and iCloud has neither any more: the other one's is lost, whichever it is. Where iCloud's copies are found gone only after the
    /// download, it is asked about the one that isn't here. A camera that captured nothing has no name on the event, and no loss. Red: with one file here nothing was asked,
    /// or the question ended without a word.
    func testWithOneFileBackTheOthersLossIsNamed() async throws {
        for (here, gone) in [("front", "rear"), ("rear", "front")] {
            for isAskedOnlyLater in [false, true] {
                let store = EventStore(), event = try twoCameras(landed: isAskedOnlyLater ? ["front", "rear"] : nil)
                await takenByTheLimit(event, in: store)
                XCTAssertEqual(now(event, store)?.mediaDiscardUnchecked == true, !isAskedOnlyLater, "a control")
                store.mediaBudgetForTesting = nil
                var back = try XCTUnwrap(now(event, store))
                if here == "front" { back.mediaFilename = try file() } else { back.secondaryMediaFilename = try file() }
                store.update(back)
                if isAskedOnlyLater {
                    store.requeueAllForReupload()
                    XCTAssertEqual(now(event, store)?.mediaDiscardUnchecked, true, "iCloud is asked about the \(gone) one")
                }
                store.resolveDiscardCheck(event.id, landed: [], epoch: now(event, store)?.receiptEpoch)
                XCTAssertEqual(now(event, store)?.camerasLost, [gone], "asked only later: \(isAskedOnlyLater)")
                XCTAssertNil(now(event, store)?.mediaDiscardUnchecked)
                XCTAssertNotEqual(now(event, store)?.mediaDiscarded, true, "the \(here) one's is here")
                store.drainIOForTesting()
            }
        }
        let store = EventStore(), one = try twoCameras(landed: nil) {
            ($0.secondaryCamera, $0.secondaryMediaFilename) = (nil, nil); $0.captureFailuresByCamera = ["rear": "cameraUnavailable"]
        }
        store.add(one)
        store.requeueAllForReupload()
        XCTAssertNil(now(one, store)?.mediaDiscardUnchecked, "the rear camera failed: nothing of it was ever here")
        store.drainIOForTesting()
    }

    /// A capture of one camera, whose file iCloud has or hasn't, goes by the older mark alone. A guard.
    func testACaptureOfOneCameraHasNoSuchMark() async throws {
        for landed in [["front"], nil] as [[String]?] {
            let store = EventStore(), event = try twoCameras(landed: landed) { ($0.secondaryCamera, $0.secondaryMediaFilename) = (nil, nil) }
            await takenByTheLimit(event, in: store)
            XCTAssertEqual(now(event, store)?.mediaDiscardUnchecked == true, landed == nil)
            store.resolveDiscardCheck(event.id, landed: [], epoch: nil)
            XCTAssertNil(now(event, store)?.camerasLost)
            XCTAssertEqual(now(event, store)?.mediaDiscarded == true, landed == nil)
            store.drainIOForTesting()
        }
    }

    /// A clip that comes late, for the camera whose file is lost, is not attached: the event has said for good that it is gone. The other camera's still is. Red: attached.
    func testALateClipOfALostCameraIsNotAttached() async throws {
        let store = EventStore(), waiting = root.appendingPathComponent("Late", isDirectory: true)
        try FileManager.default.createDirectory(at: waiting, withIntermediateDirectories: true)
        for (camera, isTaken) in [("rear", false), ("front", true)] {
            let event = try twoCameras(landed: nil) { ($0.mediaFilename, $0.secondaryMediaFilename, $0.camerasLost) = (nil, nil, ["rear"]) }
            store.add(event)
            let clip = waiting.appendingPathComponent(UUID().uuidString + ".mov")
            try Data(count: 4_096).write(to: clip)
            let saved = await store.store(.clip(clip), ext: "mov", attachingTo: event, secondary: camera == "rear", camera: camera, duration: 1)
            XCTAssertEqual(saved != nil, isTaken, camera)
        }
        store.drainIOForTesting()
    }

    /// The mark comes while the record goes up: the record is still the one that was sent, so one that lands closes the event, and one that fails opens it again. No iCloud
    /// record carries the mark, and a further send for its sake would bring nothing. Red: another record.
    func testTheMarkAsksForNoFurtherSend() throws {
        let sent = try twoCameras(landed: ["front"])
        var row = sent
        row.camerasLost = ["rear"]
        for isFact in [false, true] { XCTAssertTrue(MonitoringCloudCoordinator.isAsSent(row, sent, forFailedFact: isFact), "\(isFact)") }
        row.captureFailure = CaptureFailureReason.cameraUnavailable.rawValue
        XCTAssertFalse(MonitoringCloudCoordinator.isAsSent(row, sent), "anything else is compared - a control")
    }

    /// The whole way, with iCloud's answers stood in: the front's file lands and the rear's is refused, the limit takes both, and the next run asks and sends. Red: the event
    /// turned green, with the rear's file nowhere.
    func testTheNextRunAsksICloudAndNamesTheCamera() async throws {
        let phone = try await Item265Rig.phone()
        phone.saves.answer = { $0.recordID.recordName.contains("photo-rear") ? CKError(.quotaExceeded) : nil }
        let event = try twoCameras(landed: nil)
        phone.enrollment.registerLocalEvent(event)
        phone.store.add(event)
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(now(event, phone.store)?.uploadedMedia, ["front"], "a control")
        await takenByTheLimit(nil, in: phone.store)
        XCTAssertNil(now(event, phone.store)?.mediaFilename, "the limit took it - a control")

        phone.saves.answer = { _ in nil }
        phone.engine.cloudPresenceForTesting = { names in Set(names.filter { $0.contains("front") }) }
        await phone.engine.retryPendingSync()
        let isSent = await Item265Rig.waitUntil(timeout: 5) { self.now(event, phone.store)?.cloudSyncState == .synced && self.now(event, phone.store)?.camerasLost != nil }
        XCTAssertTrue(isSent, "\(String(describing: now(event, phone.store)?.cloudSyncState))")
        XCTAssertEqual(now(event, phone.store)?.camerasLost, ["rear"])
        XCTAssertEqual(now(event, phone.store)?.onlyItsRecordIsKnownSynced, true)
    }

    // MARK: - Helpers

    /// A file of ten bytes in the media folder.
    private func file() throws -> String {
        let folder = root.appendingPathComponent("Media", isDirectory: true), name = UUID().uuidString + ".jpg"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 10).write(to: folder.appendingPathComponent(name))
        return name
    }

    /// An event of both cameras that waits for iCloud, with a file of each; `landed`: the cameras whose file is known to be there.
    private func twoCameras(landed: [String]?, _ change: (inout Event) -> Void = { _ in }) throws -> Event {
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], mediaFilename: try file(), primaryCamera: "front", cloudSyncState: .pending)
        (event.secondaryMediaFilename, event.secondaryCamera, event.uploadedMedia) = (try file(), "rear", landed)
        change(&event)
        return event
    }

    /// `event`, and the limit's look with room for no photo at all.
    private func takenByTheLimit(_ event: Event?, in store: EventStore) async {
        store.mediaBudgetForTesting = 0
        store.add(event ?? Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !store.byteCapPruneIdleForTesting, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(store.byteCapPruneIdleForTesting, "the limit has looked")
        if let event { XCTAssertNil(now(event, store)?.mediaFilename, "and has taken its files - a control") }
    }

    private func now(_ event: Event, _ store: EventStore) -> Event? { store.events.first { $0.id == event.id } }
}
