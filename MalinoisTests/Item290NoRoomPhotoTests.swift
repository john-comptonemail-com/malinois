//
//  Item290NoRoomPhotoTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the response page's change 10 (docs/design/1.17/response-table.md, "Change 10: inside the attempt"; ADR 0126): where the store that
//  holds new clips is full, a trip gets a photo in place of its clip, and the record says why it is none. Before, it got nothing. Asked of an
//  armed phone, with one camera and with both; the pipeline alone is in Item112ClipStorageFullTests.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290NoRoomPhotoTests: XCTestCase {
    /// The approved words (2026-12-21), and the reason as the event's screen has it since 1.4.
    private static let notice = "Clip storage is full - photos are taken instead of clips. See the event for details."
    private static let noRoom = "there was no room left to record the clip (clip storage is full)"
    private static let notSaved = "A capture could not be saved - see the event for details."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290NoRoom")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The phone

    /// Armed in Stealth with a 3-second clip chosen, of the front camera or of both, and no room for one unless `configure` says otherwise.
    private func armed(both: Bool = false, _ configure: (FakeCamera) -> Void = { _ in }) -> Item290ArmedPhone {
        let phone = Item290ArmedRig.phone {
            $0.enabledSensors = [.touch, .motion, .camera, .vision]
            $0.captureMode = .clip3
            $0.cameraPosition = both ? .both : .front
        }
        phone.camera.supportsMultiCam = true
        phone.camera.clipStorageFull = true
        configure(phone.camera)
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        Item290ArmedRig.arm(phone)
        return phone
    }

    /// The record of a movement, once it is answered.
    private func trip(_ phone: Item290ArmedPhone, file: StaticString = #filePath, line: UInt = #line) throws -> Event {
        let earlier = Set(phone.store.events.map(\.id))
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 8), "answered - a control", file: file, line: line)
        return try XCTUnwrap(phone.store.events.first { !earlier.contains($0.id) && !$0.isStateChange }, "its record", file: file, line: line)
    }

    // MARK: - A photo in place of the clip

    /// One camera: its photo, at once, with the reason beside it, and Home says so. Red: no photo, and "new clips can't be recorded".
    func testATripWithNoRoomForItsClipHasAPhoto() throws {
        let phone = armed()
        let record = try trip(phone)
        XCTAssertEqual(record.mediaFilename.map { ($0 as NSString).pathExtension }, "jpg", "a photo")
        XCTAssertNil(record.primaryDuration)
        XCTAssertEqual(record.captureFailureMessages, ["Front camera, original capture: \(Self.noRoom)."], "why it is no clip")
        XCTAssertTrue(phone.camera.clips.isEmpty, "no clip was begun")
        XCTAssertEqual(phone.engine.cameraNotice, Self.notice)
        phone.engine.disarm()
    }

    /// Both cameras: two photos, each with the reason; and Home's line outlasts the capture, which starts both cameras well. Red: no photo.
    func testBothCamerasTakeAPhotoEach() throws {
        let phone = armed(both: true)
        let record = try trip(phone)
        XCTAssertNotNil(record.mediaFilename, "the front's")
        XCTAssertNotNil(record.secondaryMediaFilename, "the rear's")
        XCTAssertEqual(record.captureFailureMessages, ["Front", "Rear"].map { "\($0) camera, original capture: \(Self.noRoom)." })
        XCTAssertEqual(phone.camera.bothClips, 0, "no clip was begun")
        XCTAssertEqual(phone.engine.cameraNotice, Self.notice, "still there")
        phone.engine.disarm()
    }

    /// Both cameras, and the rear one gives no photo: the front's photo has the reason why it is no clip, and the rear its own. Red: neither photo.
    func testOneOfTwoThatFailsKeepsItsOwnReason() throws {
        let phone = armed(both: true) { $0.omittedBothCameras = ["rear"] }
        let record = try trip(phone)
        XCTAssertNotNil(record.mediaFilename)
        XCTAssertNil(record.secondaryMediaFilename)
        XCTAssertEqual(record.captureFailureMessages, ["Front camera, original capture: \(Self.noRoom).",
                                                       "Rear camera, original capture: \(CaptureFailureReason.captureFailed.summary)."])
        phone.engine.disarm()
    }

    /// Both cameras are asked for with room for one clip, and they do not start: the front one alone takes a photo, not the clip that would fit, and the
    /// rear one keeps its own reason. Home says that the rear camera is unavailable, the newer of the two. Red: neither.
    func testTheFrontCameraAloneTakesAPhotoToo() throws {
        let phone = armed(both: true) {
            $0.clipStorageFull = false
            $0.clipsThatFit = 1
            $0.multiCamWarmUpError = CameraController.CameraError.unavailable
        }
        let record = try trip(phone)
        XCTAssertEqual(phone.camera.roomChecks, [2], "counted once")
        XCTAssertTrue(phone.camera.clips.isEmpty, "no clip was begun")
        XCTAssertNotNil(record.mediaFilename, "the front's photo")
        XCTAssertEqual(record.captureFailureMessages, ["Front camera, original capture: \(Self.noRoom).",
                                                       "Rear camera, original capture: \(CaptureFailureReason.cameraUnavailable.summary)."])
        XCTAssertEqual(phone.engine.cameraNotice, EvidenceCapturePipeline.rearUnavailableNotice)
        phone.engine.disarm()
    }

    /// No photo either, with one camera and with both: the record has both reasons. Red: only that there was no room.
    func testWhereThePhotoFailsTooTheRecordHasBothReasons() throws {
        for both in [false, true] {
            let phone = armed(both: both) {
                $0.stillError = CameraController.CameraError.captureFailed
                $0.omittedBothCameras = ["front", "rear"]
            }
            let messages = try trip(phone).captureFailureMessages
            XCTAssertTrue(messages.contains("Front camera, original capture: \(Self.noRoom)."), "why it is no clip, both: \(both): \(messages)")
            XCTAssertTrue(messages.contains("No photo or clip - \(CaptureFailureReason.captureFailed.summary)."), "why no photo, both: \(both): \(messages)")
            phone.engine.disarm()
        }
    }

    /// The photo is taken and cannot be saved: both reasons again. Red: only that there was no room.
    func testAPhotoThatCannotBeSavedLeavesBothReasons() throws {
        let phone = armed(), folder = phone.store.mediaDirectory.path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        let record = try trip(phone)
        XCTAssertEqual(phone.camera.stills.count, 1, "it was taken")
        XCTAssertNil(record.mediaFilename, "and not kept - a control")
        XCTAssertEqual(record.captureFailureMessages, ["Front camera, original capture: \(Self.noRoom).", "No photo or clip - \(CaptureFailureReason.storageFailed.summary)."])
        phone.engine.disarm()
    }

    /// The disarm comes while the room is counted: no photo of whoever disarms, and no line on Home. A guard.
    func testADisarmDuringTheCountTakesNoPhoto() {
        let phone = armed { $0.holdRoomChecks = true }
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.camera.roomChecks == [1] }, timeout: 3), "being counted - a control")
        phone.engine.disarm()
        phone.camera.releaseRoomChecks()
        Item290ArmedRig.pump(until: { false }, timeout: 0.4)
        XCTAssertEqual(phone.camera.stills.count, 0)
        XCTAssertNotEqual(phone.engine.cameraNotice, Self.notice)
        XCTAssertEqual(phone.store.events.first { !$0.isStateChange }?.captureFailure, CaptureFailureReason.disarmed.rawValue)
    }

    /// Room again: the next trip has its clip, and Home's line goes.
    func testOnceThereIsRoomTheNextTripHasItsClip() throws {
        let phone = armed()
        _ = try trip(phone)
        XCTAssertEqual(phone.engine.cameraNotice, Self.notice, "a control")
        phone.camera.clipStorageFull = false
        let record = try trip(phone)
        XCTAssertEqual(phone.camera.clips.count, 1, "a clip was begun")
        XCTAssertFalse(record.captureFailureMessages.contains { $0.contains(Self.noRoom) })
        XCTAssertNil(phone.engine.cameraNotice)
        phone.engine.disarm()
    }

    // MARK: - What a good start of both cameras takes from Home

    /// It takes only what it disproves. An earlier capture that could not be saved is still said after it; the lines that say that the rear camera is
    /// unavailable go. Red: every line went, that one too.
    func testAGoodCaptureWithBothTakesOnlyTheRearCamerasLines() throws {
        for (line, stays) in [(Self.notSaved, true), (EvidenceCapturePipeline.rearUnavailableNotice, false), (MonitoringEngine.bothFallbackNotice, false)] {
            let phone = armed(both: true) { $0.clipStorageFull = false }
            phone.engine.report(cameraNotice: line)
            _ = try trip(phone)
            XCTAssertEqual(phone.engine.cameraNotice, stays ? line : nil, line)
            phone.engine.disarm()
        }
    }
}
