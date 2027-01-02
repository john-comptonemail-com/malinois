//
//  Item290CameraOrderTests.swift
//  MalinoisTests
//
//  In which order the camera class does its work, and on which queue: what a photo, a clip and the disarm's stop depend on (ADR 0111).
//  All on the real class, with iOS's cameras stood in (`CamerasStandIn`). Written before the class's state gets other owners, so
//  that the same tests hold before and after.
//

import AVFoundation
import Synchronization
import UIKit
import XCTest
@testable import Malinois

final class Item290CameraOrderTests: XCTestCase {
    typealias Slot = CameraController.Slot
    typealias Asked = Item265CameraGuardTests.Asked
    typealias HandedOver = Item265CameraGuardTests.HandedOver

    private static let camerasQueue = "com.malinois.camera.session"

    private var cameras: [CameraController] = []
    private var files: [URL] = []

    override func setUp() {
        super.setUp()
        try? FileManager.default.createDirectory(at: CameraController.pendingClipsFolder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for camera in cameras {
            camera.testHooks.withLock { $0 = CameraController.TestHooks() }
            _ = camera.waitersForTesting()   // what still waits on its queue is done before iOS's own methods are back
        }
        MainActor.assumeIsolated { IOSMethods.putBack() }
        cameras = []
        for file in files { try? FileManager.default.removeItem(at: file) }
        files = []
        super.tearDown()
    }

    // MARK: - The stop

    /// The three ways in which the camera is started.
    private enum Way: CaseIterable { case oneCamera, bothCameras, afterSoundsMicrophone }

    /// You disarm while the camera is just starting. The stop is asked for later than the start, so it comes later, and the camera is off
    /// afterwards. Otherwise it would go on filming a phone that nobody armed.
    func testAStopAskedForWhileTheCameraStartsComesAfterIt() async throws {
        let phone = try await CamerasStandIn()
        for way in Way.allCases {
            phone.startOver()
            let camera = makeCamera()
            let setup = way == .bothCameras ? "both" : "one"
            if way == .afterSoundsMicrophone {
                camera.clipAudio = true
                _ = try await camera.warmUp(forClips: true, camera: .front)
            }
            let held = HeldUp()
            phone.whenCalled { if $0 == "\(setup): start" { held.wait() } }
            let start = Task {
                switch way {
                case .oneCamera: _ = try await camera.warmUp(forClips: false, camera: .front)
                case .bothCameras: _ = try await camera.warmUpMultiCam(forClips: false)
                case .afterSoundsMicrophone: _ = try await camera.warmUpForAudioHandoff(camera: .front, deadline: Date().addingTimeInterval(60))
                }
            }
            let starts = await eventually { held.isThere }
            XCTAssertTrue(starts, "\(way): the camera starts - a control")
            camera.shutDown()
            held.letGo()
            _ = try? await start.value
            _ = camera.waitersForTesting()   // the camera's queue has done all that was asked before
            XCTAssertEqual(phone.startsAndStops.suffix(2), ["\(setup): start", "\(setup): stop"], "\(way)")
            XCTAssertFalse(phone.anythingRuns, "\(way): off afterwards")
            assertAppleIsAskedAsItWants(phone)
        }
    }

    /// Three things the engine hands to the camera without waiting for an answer: the stop, Vision's switch, and the clearing of an earlier
    /// clip's notes. Each stands on the camera's queue as soon as the call returns, before anything asked for afterwards.
    func testWhatIsHandedOverDirectlyIsThereAtOnce() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        _ = try await camera.warmUp(forClips: false, camera: .front)
        for round in 0..<200 {
            phone.run(.one, true)
            camera.shutDown()
            _ = camera.waitersForTesting()
            XCTAssertFalse(phone.anythingRuns, "the stop, round \(round)")
        }
        for round in 0..<20 {
            let on = round.isMultiple(of: 2)
            for turn in 0..<20 { camera.setVisionTapEnabled(turn.isMultiple(of: 2) == on) }
            camera.setVisionTapEnabled(on)
            _ = camera.waitersForTesting()
            _ = try await camera.warmUp(forClips: false, camera: .front)
            XCTAssertEqual(phone.outputs(of: .one).contains("Vision"), on, "Vision's last switch, round \(round)")
        }
        for round in 0..<200 {
            camera.latchClipInterruptionForTesting(.anotherApp)   // an earlier clip's
            camera.beginCaptureAttempt()
            let left = await camera.interruptionReason()
            XCTAssertNil(left, "an earlier clip's notes are gone, round \(round)")
            camera.beginCaptureAttempt()
            camera.latchClipInterruptionForTesting(.anotherApp)   // on the queue at once, so after the clearing
            let reason = await camera.interruptionReason()
            XCTAssertEqual(reason, .anotherApp, "the notes are cleared before what is noted next, round \(round)")
        }
        assertAppleIsAskedAsItWants(phone)
    }

    // MARK: - Warming

    /// A start that the engine decided is dropped once anything newer has been decided, whenever that happens: before it touches the camera,
    /// after an earlier setup has been stopped, and after its own has been built. Each time nothing starts; and one that was outdated from the
    /// beginning leaves alone what runs, which may be recording.
    func testTheCountIsAskedBeforeEachStepOfAWarmUp() async throws {
        let phone = try await CamerasStandIn()
        for (lens, questions) in [(CameraChoice.front, 3), (.both, 2)] {
            for moved in 1...questions {
                phone.startOver()
                let camera = makeCamera()
                if lens == .both { _ = try await camera.warmUp(forClips: false, camera: .rear) } else { _ = try await camera.warmUpMultiCam(forClips: false) }
                phone.forgetCalls()
                let asked = Counter(0)
                camera.testHooks.withLock {
                    $0.beforeQueueCountCheck = { [unowned camera] in
                        if asked.add() == moved { _ = camera.moveAdmissionCount() }
                    }
                }
                let admission = camera.moveAdmissionCount()
                do {
                    _ = try await camera.warmUpForEngine(forClips: false, camera: lens, admission: admission)
                    XCTFail("\(lens), question \(moved): an outdated start went through")
                } catch {
                    XCTAssertEqual(error as? CameraController.CameraError, .superseded, "\(lens), question \(moved)")
                }
                XCTAssertEqual(asked.value, moved, "\(lens): and is not asked again")
                let other = lens == .both ? "one: stop" : "both: stop"
                XCTAssertEqual(phone.startsAndStops, moved == 1 ? [] : [other], "\(lens), question \(moved): nothing starts")
                if moved == 1 { XCTAssertEqual(phone.calls, [], "\(lens): nothing is touched") }
                XCTAssertEqual(phone.calls.contains { $0.hasSuffix("+ photos") }, moved == questions, "\(lens): the last question comes after its building")
            }
        }
    }

    /// A photo ran out of time, or the disarm cut it short, while its camera was still being built. The camera doesn't start any more, and
    /// the next photo gets one.
    func testACaptureGivenUpWhileItsCameraStartsLeavesItStopped() async throws {
        let phone = try await CamerasStandIn()
        for both in [false, true] {
            phone.startOver()
            let camera = makeCamera()
            let held = HeldUp()
            phone.whenCalled { if $0 == (both ? "both: + photos" : "one: + photos") { held.wait() } }
            let start = Task {
                if both { _ = try await camera.warmUpMultiCam(forClips: false) } else { _ = try await camera.warmUp(forClips: false, camera: .front) }
            }
            let builds = await eventually { held.isThere }
            XCTAssertTrue(builds, "it is being built - a control")
            camera.quarantineCapture()
            held.letGo()
            do {
                try await start.value
                XCTFail("both \(both): a capture given up has its camera")
            } catch {
                XCTAssertEqual(error as? CameraController.CameraError, .timedOut, "both \(both)")
            }
            await camera.finishCaptureQuarantine()
            XCTAssertEqual(phone.startsAndStops, [], "both \(both): nothing started")
            phone.whenCalled(nil)
            if both { _ = try await camera.warmUpMultiCam(forClips: false) } else { _ = try await camera.warmUp(forClips: false, camera: .front) }
            XCTAssertTrue(phone.anythingRuns, "both \(both): the next one has it")
            assertAppleIsAskedAsItWants(phone)
        }
    }

    /// The first pictures of a camera that was off, or built anew, are too dark or too bright, so a photo waits for it to settle; one that
    /// runs already is asked at once. And the lens that Vision watches through is the one the camera last ran, not one that never came up.
    func testOneCameraSettlesAfterAColdStartOrARebuildAndNotesTheLensThatRan() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        phone.leave(.notRunning)
        _ = try await camera.warmUp(forClips: false, camera: .front)
        XCTAssertNil(camera.visionLens, "it never came up")
        phone.leave(.running)
        let cold = try await camera.warmUp(forClips: false, camera: .front)
        XCTAssertTrue(cold, "started cold")
        XCTAssertEqual(camera.visionLens, .front)
        let warm = try await camera.warmUp(forClips: false, camera: .front)
        XCTAssertFalse(warm, "it runs already")
        phone.forgetCalls()
        let turned = try await camera.warmUp(forClips: false, camera: .rear)
        XCTAssertTrue(turned, "built anew for the other lens")
        XCTAssertEqual(phone.startsAndStops, ["one: stop", "one: start"])
        XCTAssertEqual([phone.calls.first, phone.calls.last], ["one: stop", "one: start"], "stopped before it is changed, and started after")
        XCTAssertEqual(camera.visionLens, .rear)
        camera.shutDown()
        let again = try await camera.warmUp(forClips: false, camera: .rear)
        XCTAssertTrue(again, "off in between")
        phone.leave(.notRunning)
        _ = try await camera.warmUp(forClips: false, camera: .front)
        XCTAssertEqual(camera.visionLens, .rear, "the front never came up")
        phone.leave(.interrupted)
        _ = try await camera.warmUp(forClips: false, camera: .front)
        XCTAssertEqual(camera.visionLens, .front, "iOS has taken it for now, and its pictures come once iOS gives it back")
        assertAppleIsAskedAsItWants(phone)
    }

    /// Sound gives its microphone up for a clip, and the camera starts again to take it. If the time for that is over, while the camera
    /// stops or while it is built, it doesn't start: the clip has been given up by then.
    func testAHandOverOfSoundsMicrophonePastItsTimeStartsNothing() async throws {
        let phone = try await CamerasStandIn()
        for place in ["one: stop", "one: + clips"] {
            phone.startOver()
            let camera = makeCamera()
            camera.clipAudio = true
            _ = try await camera.warmUp(forClips: true, camera: .front)
            phone.forgetCalls()
            let held = HeldUp()
            phone.whenCalled { if $0 == place { held.wait() } }
            let deadline = Date().addingTimeInterval(2)
            let handOver = Task { _ = try await camera.warmUpForAudioHandoff(camera: .rear, deadline: deadline) }
            let isThere = await eventually { held.isThere }
            XCTAssertTrue(isThere, "\(place) - a control")
            while Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
            held.letGo()
            do {
                try await handOver.value
                XCTFail("\(place): a hand-over past its time went through")
            } catch {
                XCTAssertEqual(error as? CameraController.CameraError, .timedOut, place)
            }
            XCTAssertEqual(phone.startsAndStops, ["one: stop"], "\(place): nothing starts")
            if place == "one: stop" { XCTAssertEqual(phone.calls, ["one: stop"], "nor is anything built") }
            assertAppleIsAskedAsItWants(phone)
        }
    }

    /// Vision's switch is set right before the camera is asked to start, and holds for that start. Late, the camera would be built without
    /// Vision, which would see nothing until the next start.
    func testVisionsSwitchHoldsForTheStartAskedForRightAfterIt() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        for round in 0..<50 {
            camera.setVisionTapEnabled(true)
            _ = try await camera.warmUp(forClips: round.isMultiple(of: 2), camera: .front)
            XCTAssertTrue(phone.outputs(of: .one).contains("Vision"), "on, round \(round)")
            XCTAssertEqual(camera.visionTapActive, true, "on, round \(round): and the engine reads that it works")
            camera.setVisionTapEnabled(false)
            _ = try await camera.warmUp(forClips: round.isMultiple(of: 2), camera: .front)
            XCTAssertFalse(phone.outputs(of: .one).contains("Vision"), "off, round \(round)")
            XCTAssertNil(camera.visionTapActive, "off, round \(round): nothing to say")
        }
        assertAppleIsAskedAsItWants(phone)
    }

    /// A setup that couldn't be finished counts as not built, for one camera and for both: the next start builds it anew, though it asks for
    /// what the last good one was. Used as it is, it would have nothing to take a photo with, and every photo of that armed session would fail.
    func testASetupThatCouldNotBeFinishedIsBuiltAnew() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        for both in [false, true] {
            let setup = both ? CamerasStandIn.Setup.both : .one
            func start(forClips: Bool) async throws {
                if both { _ = try await camera.warmUpMultiCam(forClips: forClips) } else { _ = try await camera.warmUp(forClips: forClips, camera: .front) }
            }
            let photos = both ? ["photos", "photos"] : ["photos"]
            try await start(forClips: false)
            XCTAssertEqual(phone.outputs(of: setup), photos, "built - a control")
            phone.refuseOutputs(true)
            do {
                try await start(forClips: true)
                XCTFail("both \(both): a setup with nothing to record with counts as built")
            } catch {
                XCTAssertEqual(error as? CameraController.CameraError, .unavailable, "both \(both)")
            }
            phone.refuseOutputs(false)
            try await start(forClips: false)
            XCTAssertEqual(phone.outputs(of: setup), photos, "both \(both): built anew")
        }
        assertAppleIsAskedAsItWants(phone)
    }

    // MARK: - A clip's notes

    /// iOS takes the camera during a clip: that is noted for this clip, with the reason, and a new capture begins without it. What counts is
    /// the order in which the two happened.
    func testTheClipsNotesKeepTheOrderInWhichThingsHappened() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        _ = try await camera.warmUp(forClips: true, camera: .front)
        let session = try XCTUnwrap(phone.session(.one), "the setup - a control")
        func takeAndGiveBack() {
            let center = NotificationCenter.default
            center.post(name: AVCaptureSession.wasInterruptedNotification, object: session.it, userInfo: [
                AVCaptureSessionInterruptionReasonKey: AVCaptureSession.InterruptionReason.videoDeviceInUseByAnotherClient.rawValue])
            center.post(name: AVCaptureSession.interruptionEndedNotification, object: session.it)
        }
        for round in 0..<100 {
            camera.beginCaptureAttempt()
            takeAndGiveBack()
            let interrupted = await camera.clipWasInterrupted(), reason = await camera.interruptionReason()
            XCTAssertTrue(interrupted, "round \(round): during this clip")
            XCTAssertEqual(reason, .anotherApp, "round \(round): and why")
            takeAndGiveBack()
            camera.beginCaptureAttempt()
            let still = await camera.clipWasInterrupted(), left = await camera.interruptionReason()
            XCTAssertFalse(still, "round \(round): before this capture")
            XCTAssertNil(left, "round \(round): so it is no reason of this one's")
        }
    }

    // MARK: - Photos

    /// iOS says of each photo first "here it is" and then "that was all", one right after the other. In that order they reach the photo that
    /// waits, whatever else goes on. Swapped, a photo that was taken would be lost, and its event would say that the camera failed.
    func testEachOf500PhotosKeepsItsPictureWhenBothAnswersComeAtOnce() async throws {
        let camera = makeCamera()
        camera.testHooks.withLock {
            $0.cameraRuns = true
            $0.facts = { _, _ in Item265CameraGuardTests.valid }
            $0.submitPhoto = { [unowned camera] _, _, id in
                DispatchQueue.global().async {
                    camera.photoProcessed(id: id, data: Data("\(id)".utf8), error: nil)
                    camera.photoCaptureFinished(id: id, error: nil)
                }
            }
        }
        let pictures = await withTaskGroup(of: Data?.self) { group in
            for _ in 0..<500 { group.addTask { try? await camera.captureStill(hardwareFlash: false).data } }
            var all: [Data] = []
            for await picture in group { if let picture { all.append(picture) } }
            return all
        }
        XCTAssertEqual(pictures.count, 500, "each has a picture")
        XCTAssertEqual(Set(pictures).count, 500, "none twice")
        XCTAssertEqual(camera.waitersForTesting().photos, 0, "none waits any more")
    }

    // MARK: - Clips

    /// The place where clips wait for their event is full. No clip starts, no lamp burns and no file is noted, with one camera and with both.
    func testNoLampNoFileAndNoStartWhereThereIsNoRoomForAClip() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked)
        let full = CameraController.pendingClipsFolder.appendingPathComponent("full-\(UUID().uuidString).mov")
        files.append(full)
        try Data().write(to: full)
        let handle = try FileHandle(forWritingTo: full)
        try handle.truncate(atOffset: UInt64(EventStore.maxMediaBytes))   // it says that it has 2 GB, and takes none
        try handle.close()
        let lens = await camera.beginClip(torch: true)
        XCTAssertNil(lens, "one camera")
        let lenses = await camera.beginBothClips(rearTorch: true)
        XCTAssertEqual(lenses, [], "both cameras")
        XCTAssertEqual(asked.torches, [], "no lamp")
        XCTAssertTrue(asked.recordings.isEmpty, "no start")
        let waiters = camera.waitersForTesting()
        XCTAssertEqual(waiters.files, 0, "no file")
        XCTAssertEqual(waiters.movies, [], "nothing to wait for")
        try FileManager.default.removeItem(at: full)
        let next = await camera.beginClip(torch: true)
        XCTAssertEqual(next, .front, "with room it starts - a control")
        XCTAssertEqual(asked.torches, [.single], "lit - a control")
        finishRecordings(camera, asked)
    }

    /// iOS reports the end of an earlier clip only after the next one has started. Each clip goes to its own event, and the later one's end
    /// goes on waiting for its own file.
    func testALateFinishOfAnEarlierClipDoesNotEndThisOne() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked)
        let first = HandedOver(), second = HandedOver()
        camera.setFinalizedClipHandler { file, lens in first.add(file, lens) }
        _ = await camera.beginClip(torch: false)
        let earlier = try recordedClip(asked)
        camera.setFinalizedClipHandler { file, lens in second.add(file, lens) }
        _ = await camera.beginClip(torch: false)
        let own = try recordedClip(asked)
        XCTAssertNotEqual(earlier, own, "two files - a control")
        let end = Task { try await camera.endClip() }
        let waits = await eventually { camera.waitersForTesting().stops == [.single] }
        XCTAssertTrue(waits, "its end waits for iOS - a control")
        camera.recordingDidFinish(slot: .single, at: earlier, error: nil)
        XCTAssertEqual(camera.waitersForTesting().stops, [.single], "the earlier clip's end is not this one's")
        camera.recordingDidFinish(slot: .single, at: own, error: nil)
        let ended = try await end.value
        XCTAssertEqual(ended, own)
        XCTAssertEqual(first.all, [earlier: .front], "the earlier one to its own event")
        XCTAssertEqual(second.all, [own: .front], "this one to its own")
    }

    /// The camera hangs, and iOS reports a finished clip. It goes to its event there and then, not once the camera answers again: a clip of
    /// either camera, and each of the two when both record.
    func testAFinishedClipIsHandedOverWhileTheCameraHangs() async throws {
        let phone = try await CamerasStandIn()
        for choice in [CameraChoice.front, .rear, .both] {
            phone.startOver()
            let camera = makeCamera()
            let asked = Asked(), handed = HandedOver(), held = HeldUp()
            standIn(camera, asked, on: phone)
            camera.setFinalizedClipHandler { file, lens in handed.add(file, lens) }
            let clips: [(slot: Slot, file: URL, lens: CameraChoice)]
            if choice == .both {
                _ = try await camera.warmUpMultiCam(forClips: true)
                _ = await camera.beginBothClips(rearTorch: false)
                clips = [(.rear, try recordedClip(asked, slot: .rear), .rear), (.front, try recordedClip(asked, slot: .front), .front)]
            } else {
                _ = try await camera.warmUp(forClips: true, camera: choice)
                _ = await camera.beginClip(torch: false)
                clips = [(.single, try recordedClip(asked), choice)]
            }
            camera.testHooks.withLock { $0.beforeQueueCountCheck = { held.wait() } }
            let admission = camera.moveAdmissionCount()
            let hangs = Task { _ = try await camera.warmUpForEngine(forClips: false, camera: .front, admission: admission) }
            let isThere = await eventually { held.isThere }
            XCTAssertTrue(isThere, "\(choice): the camera hangs - a control")
            for clip in clips { camera.recordingDidFinish(slot: clip.slot, at: clip.file, error: nil) }
            XCTAssertEqual(handed.all, Dictionary(uniqueKeysWithValues: clips.map { ($0.file, $0.lens) }), "\(choice): handed over while it hangs")
            _ = camera.moveAdmissionCount()   // the start that hung is outdated, and drops itself
            held.letGo()
            _ = try? await hangs.value
        }
    }

    /// iOS can end a clip in the moment of its start, as on a full iPhone. Whose clip it is, is known by then, with one camera and with both.
    func testAClipThatEndsInTheMomentOfItsStartGoesToItsEvent() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked)
        camera.testHooks.withLock {
            $0.startRecording = { [unowned camera] slot, url in
                asked.recording(.init(slot: slot, url: url))
                try? Data("clip".utf8).write(to: url)
                camera.recordingDidFinish(slot: slot, at: url, error: nil)
            }
        }
        for both in [false, true] {
            let handed = HandedOver(), before = asked.recordings.count
            camera.setFinalizedClipHandler { file, lens in handed.add(file, lens) }
            if both { _ = await camera.beginBothClips(rearTorch: false) } else { _ = await camera.beginClip(torch: false) }
            let started = asked.recordings.dropFirst(before)
            files += started.map(\.url)
            XCTAssertEqual(started.map(\.slot), both ? [.front, .rear] : [.single], "both \(both): started - a control")
            XCTAssertEqual(handed.all, Dictionary(uniqueKeysWithValues: started.map { ($0.url, $0.slot == .rear ? CameraChoice.rear : .front) }), "both \(both)")
        }
    }

    /// iOS says of each clip whether it went well, and its event reads that as the clip reaches it. Not known by then, every good clip would be
    /// marked as one that couldn't be fully verified; and one that iOS cut short, as on a full iPhone, would lose the mark that says so.
    func testWhetherAClipWentWellIsKnownAsItReachesItsEvent() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked)
        let said = Noted<Bool?>()
        camera.setFinalizedClipHandler { [unowned camera] file, _ in said.add(camera.recordingFinishedSuccessfully(at: file)) }
        func ended(_ info: [String: Any]) -> NSError { NSError(domain: AVFoundationErrorDomain, code: AVError.Code.diskFull.rawValue, userInfo: info) }
        let ends: [(error: NSError?, well: Bool)] = [(nil, true), (ended([:]), false), (ended([AVErrorRecordingSuccessfullyFinishedKey: true]), true),
                                                     (ended([AVErrorRecordingSuccessfullyFinishedKey: false]), false)]
        var last: URL?
        for end in ends {
            _ = await camera.beginClip(torch: false)
            let clip = try recordedClip(asked)
            camera.recordingDidFinish(slot: .single, at: clip, error: end.error)
            last = clip
        }
        XCTAssertEqual(said.all, ends.map { Optional($0.well) }, "each clip's own, as it is handed over")
        let clip = try XCTUnwrap(last)
        camera.setFinalizedClipHandler(nil)
        XCTAssertEqual(camera.recordingFinishedSuccessfully(at: clip), false, "still known once its capture is over")
        camera.setFinalizedClipHandler { _, _ in }
        XCTAssertNil(camera.recordingFinishedSuccessfully(at: clip), "and forgotten with the next capture")
    }

    /// A clip has sound only where you switched that on. Otherwise the camera doesn't take the microphone at all, also where it had it before;
    /// and a clip of both cameras never has sound.
    func testAClipsSetupHasTheMicrophoneOnlyWhereSoundIsOn() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        for (isOn, both) in [(false, false), (true, false), (false, false), (true, true)] {
            camera.clipAudio = isOn
            if both { _ = try await camera.warmUpMultiCam(forClips: true) } else { _ = try await camera.warmUp(forClips: true, camera: .front) }
            XCTAssertEqual(phone.inputs(of: both ? .both : .one), both ? ["front camera", "rear camera"] : isOn ? ["front camera", "microphone"] : ["front camera"],
                           "sound \(isOn), both \(both)")
        }
        assertAppleIsAskedAsItWants(phone)
    }

    // MARK: - Both cameras, and Vision's one output

    /// With both cameras each has its own output, for photos and for clips, and Vision looks through the front one. And what the front camera
    /// recorded is saved as the front camera's.
    func testTheSetupForBothCamerasHasEveryPart() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        let asked = Asked(), seen = Counter(0)
        await MainActor.run { camera.onVisionFrame = { _, _ in _ = seen.add() } }
        camera.setVisionTapEnabled(true)
        let photos = try await camera.warmUpMultiCam(forClips: false)
        XCTAssertEqual(photos.state, .running)
        XCTAssertEqual(phone.links(), ["front photos", "rear photos", "front Vision"])
        XCTAssertEqual(camera.visionTapActive, true)
        try await assertVisionsPicturesReach(seen, through: camera, from: .both, of: phone)
        let clips = try await camera.warmUpMultiCam(forClips: true)
        XCTAssertEqual(clips.state, .running)
        XCTAssertEqual(phone.links(), ["front clips", "rear clips", "front Vision"])
        XCTAssertEqual(camera.visionTapActive, true)
        try await assertVisionsPicturesReach(seen, through: camera, from: .both, of: phone)

        standIn(camera, asked, on: phone)
        _ = await camera.beginBothClips(rearTorch: false)
        let front = try recordedClip(asked, slot: .front), rear = try recordedClip(asked, slot: .rear)
        let end = Task { await camera.endBothClips { _, _ in } }
        let wait = await eventually { camera.waitersForTesting().stops == [.front, .rear] }
        XCTAssertTrue(wait, "both ends wait for iOS - a control")
        for (lens, file) in [("rear", rear), ("front", front)] {
            let output = try XCTUnwrap(phone.clipOutput(of: lens)?.it as? AVCaptureFileOutput, "\(lens): its output - a control")
            camera.fileOutput(output, didFinishRecordingTo: file, from: [], error: nil)
        }
        let ended = await end.value
        XCTAssertEqual(ended.front, front, "the front camera's clip")
        XCTAssertEqual(ended.rear, rear, "the rear camera's clip")
        assertAppleIsAskedAsItWants(phone)
    }

    /// Vision has one output, and the camera two setups. Each time the other setup starts, the output leaves the one before it joins the
    /// other, or iOS refuses it; and the setup that lost it is built anew when its turn comes again. Vision sees through each of them.
    func testVisionsOneOutputMovesBetweenTheTwoSetups() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        let seen = Counter(0)
        await MainActor.run { camera.onVisionFrame = { _, _ in _ = seen.add() } }
        camera.setVisionTapEnabled(true)
        for round in 0..<3 {
            _ = try await camera.warmUp(forClips: false, camera: .front)
            XCTAssertEqual(phone.outputs(of: .one), ["photos", "Vision"], "one camera, round \(round)")
            XCTAssertFalse(phone.outputs(of: .both).contains("Vision"), "round \(round): not in both setups")
            XCTAssertEqual(camera.visionTapActive, true, "one camera, round \(round)")
            try await assertVisionsPicturesReach(seen, through: camera, from: .one, of: phone)
            _ = try await camera.warmUpMultiCam(forClips: false)
            XCTAssertEqual(phone.links(), ["front photos", "rear photos", "front Vision"], "both cameras, round \(round)")
            XCTAssertFalse(phone.outputs(of: .one).contains("Vision"), "round \(round): not in both setups")
            XCTAssertEqual(camera.visionTapActive, true, "both cameras, round \(round)")
            try await assertVisionsPicturesReach(seen, through: camera, from: .both, of: phone)
        }
        assertAppleIsAskedAsItWants(phone)
    }

    /// Both cameras and Vision together are too much for this iPhone. The cameras stay and Vision goes, and the engine reads that Vision
    /// doesn't work, also when the same setup is used again after a single camera with a working Vision.
    func testWhereVisionDoesNotFitBothCamerasStay() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        phone.use(1.2)
        camera.setVisionTapEnabled(true)
        let both = try await camera.warmUpMultiCam(forClips: false)
        XCTAssertEqual(both.state, .running, "the cameras run")
        XCTAssertEqual(phone.links(), ["front photos", "rear photos"], "both of them, without Vision")
        XCTAssertEqual(phone.outputs(of: .both), ["photos", "photos"])
        XCTAssertEqual(camera.visionTapActive, false, "and the engine reads it")
        _ = try await camera.warmUp(forClips: false, camera: .front)
        XCTAssertEqual(camera.visionTapActive, true, "with one camera it works")
        phone.forgetCalls()
        _ = try await camera.warmUpMultiCam(forClips: false)
        XCTAssertEqual(phone.calls, ["one: stop", "both: start"], "used as it is - a control")
        XCTAssertEqual(camera.visionTapActive, false, "and still without Vision")
        assertAppleIsAskedAsItWants(phone)
    }

    /// iOS can take Vision's output in and never hand it a picture. The engine reads that Vision doesn't work, with one camera and with both,
    /// also when the setup is used again, so that the arming screen says so instead of leaving you with a Vision that sees nothing.
    func testAVisionThatGetsNoPicturesCountsAsNotWorking() async throws {
        let phone = try await CamerasStandIn()
        for both in [false, true] {
            phone.startOver()
            phone.breakVisionsConnection()
            let camera = makeCamera()
            camera.setVisionTapEnabled(true)
            for time in ["built", "used again"] {
                if both { _ = try await camera.warmUpMultiCam(forClips: false) } else { _ = try await camera.warmUp(forClips: false, camera: .front) }
                XCTAssertTrue(phone.outputs(of: both ? .both : .one).contains("Vision"), "both \(both), \(time): taken in - a control")
                XCTAssertEqual(camera.visionTapActive, false, "both \(both), \(time)")
            }
        }
    }

    /// Each time Vision takes a view as its own to compare with, it asks the camera for a picture of it, in the moment in which it gets the
    /// view. The next one that it gets comes with that picture, turned as the event's photo is, which is worked out for each setup: an event of
    /// a slow change shows it as the view from before. Not handed on, that view would lie on its side.
    func testTheViewFromBeforeComesWhenAskedForAndIsTurnedAsItsSetupSays() async throws {
        let phone = try await CamerasStandIn()
        let picture = try grey()
        for both in [false, true] {
            phone.startOver()
            phone.turnVisionsPictures(by: 90)
            let camera = makeCamera()
            let seen = Counter(0), views = Noted<VisionStill>()
            await MainActor.run {
                camera.onVisionFrame = { [unowned camera] _, view in
                    // Counted last: the test waits for the count, then looks at the views and shows the next picture at once.
                    if let view { views.add(view) }
                    if seen.value == 0 { camera.requestVisionStill(generation: 7) }
                    _ = seen.add()
                }
            }
            camera.setVisionTapEnabled(true)
            if both { _ = try await camera.warmUpMultiCam(forClips: false) } else { _ = try await camera.warmUp(forClips: true, camera: .front) }
            for turn in 1...2 {
                for _ in 0..<CameraController.visionDecimation { camera.processVisionFrameForTesting(picture) }
                let came = await eventually { seen.value == turn }
                XCTAssertTrue(came, "both \(both): picture \(turn) - a control")
            }
            XCTAssertEqual(views.all.map(\.generation), [7], "both \(both): with the one after it was asked for")
            let view = try XCTUnwrap(views.all.first.flatMap { UIImage(data: $0.jpeg) }, "both \(both): a picture")
            XCTAssertEqual(view.size, CGSize(width: 240, height: 320), "both \(both): turned by a quarter, as the photo is")
        }
    }

    // MARK: - The REC sign and the lamp

    /// The sign that a camera records follows what iOS says of either setup: on with its start, off with its stop or when iOS takes the
    /// camera. After a quick row of changes it says what is so at the end.
    func testTheRECSignFollowsTheSetupsStartAndStop() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        _ = try await camera.warmUp(forClips: false, camera: .front)
        _ = try await camera.warmUpMultiCam(forClips: false)
        camera.shutDown()
        _ = camera.waitersForTesting()
        for setup in CamerasStandIn.Setup.allCases {
            let session = try XCTUnwrap(phone.session(setup), "\(setup) - a control")
            func says(_ name: Notification.Name, running: Bool) {
                phone.run(setup, running)
                NotificationCenter.default.post(name: name, object: session.it)
            }
            says(AVCaptureSession.didStartRunningNotification, running: true)
            let on = await eventuallyOnMain { camera.isRecordingActive }
            XCTAssertTrue(on, "\(setup): on with its start")
            says(AVCaptureSession.didStopRunningNotification, running: false)
            let off = await eventuallyOnMain { !camera.isRecordingActive }
            XCTAssertTrue(off, "\(setup): off with its stop")
            says(AVCaptureSession.didStartRunningNotification, running: true)
            let again = await eventuallyOnMain { camera.isRecordingActive }
            XCTAssertTrue(again, "\(setup): on with the next start")
            says(AVCaptureSession.wasInterruptedNotification, running: false)
            let taken = await eventuallyOnMain { !camera.isRecordingActive }
            XCTAssertTrue(taken, "\(setup): off when iOS takes the camera")
            says(AVCaptureSession.interruptionEndedNotification, running: true)
            let back = await eventuallyOnMain { camera.isRecordingActive }
            XCTAssertTrue(back, "\(setup): on when iOS gives it back")
            says(AVCaptureSession.didStopRunningNotification, running: false)
            _ = await eventuallyOnMain { !camera.isRecordingActive }
            for change in 1...11 {
                let runs = !change.isMultiple(of: 2)
                says(runs ? AVCaptureSession.didStartRunningNotification : AVCaptureSession.didStopRunningNotification, running: runs)
            }
            _ = camera.waitersForTesting()
            try await Task.sleep(for: .milliseconds(200))
            let last = await MainActor.run { camera.isRecordingActive }
            XCTAssertTrue(last, "\(setup): as it is at the end")
            says(AVCaptureSession.didStopRunningNotification, running: false)
            let gone = await eventuallyOnMain { !camera.isRecordingActive }
            XCTAssertTrue(gone, "\(setup): and off with the last stop")
        }
    }

    /// The rear camera's lamp burns for a clip, and goes out at its end. When the camera is stopped in the middle it goes out too, before the
    /// camera stops. One that burned on would empty the battery and show everyone where the phone lies.
    func testTheLampGoesOutAtTheClipsEndAndAtAStop() async throws {
        let phone = try await CamerasStandIn()
        for both in [false, true] {
            phone.startOver()
            let camera = makeCamera()
            let asked = Asked()
            standIn(camera, asked, on: phone)
            if both { _ = try await camera.warmUpMultiCam(forClips: true) } else { _ = try await camera.warmUp(forClips: true, camera: .rear) }
            func begin() async { if both { _ = await camera.beginBothClips(rearTorch: true) } else { _ = await camera.beginClip(torch: true) } }

            await begin()
            XCTAssertTrue(phone.isLit, "both \(both): lit for the clip")
            let end = Task { if both { _ = await camera.endBothClips { _, _ in } } else { _ = try? await camera.endClip() } }
            let waits = await eventually { camera.waitersForTesting().stops == (both ? [.front, .rear] : [.single]) }
            XCTAssertTrue(waits, "both \(both): its end waits for iOS - a control")
            finishRecordings(camera, asked)
            await end.value
            _ = camera.waitersForTesting()
            XCTAssertFalse(phone.isLit, "both \(both): out at its end")

            let before = asked.recordings.count
            await begin()
            XCTAssertTrue(phone.isLit, "both \(both): lit again - a control")
            phone.forgetCalls()
            camera.shutDown()
            _ = camera.waitersForTesting()
            XCTAssertFalse(phone.isLit, "both \(both): out at a stop")
            let calls = phone.calls
            let out = try XCTUnwrap(calls.firstIndex(of: "lamp off"), "both \(both)")
            let stop = try XCTUnwrap(calls.firstIndex(of: both ? "both: stop" : "one: stop"), "both \(both): the camera stops - a control")
            XCTAssertLessThan(out, stop, "both \(both): before the camera stops")
            finishRecordings(camera, asked, from: before)
            assertAppleIsAskedAsItWants(phone)
        }
    }

    // MARK: - Everything on one queue, and everything at once

    /// All that starts, stops or changes the camera comes on the camera's one queue, whatever it is asked for, so no two of them meet; and
    /// none starts or stops a setup in the middle of a change, where iOS would end the app.
    func testEveryCallOnTheCameraComesOnItsOwnQueue() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked, on: phone)
        camera.clipAudio = true
        camera.setVisionTapEnabled(true)
        _ = try await camera.warmUp(forClips: true, camera: .rear)
        _ = await camera.beginClip(torch: true)
        let end = Task { try? await camera.endClip() }
        _ = await eventually { camera.waitersForTesting().stops == [.single] }
        finishRecordings(camera, asked)
        _ = await end.value
        await camera.dropMicAndWait()
        _ = try await camera.warmUpForAudioHandoff(camera: .front, deadline: Date().addingTimeInterval(60))
        _ = try await camera.warmUp(forClips: false, camera: .front)
        _ = try await camera.captureStill(hardwareFlash: true)
        _ = try await camera.warmUpMultiCam(forClips: false)
        _ = await camera.captureBothStills(rearHardwareFlash: true) { _, _ in }
        _ = try await camera.warmUpForEngine(forClips: true, camera: .both, admission: camera.moveAdmissionCount())
        camera.shutDown()
        _ = try await camera.warmUpForEngine(forClips: false, camera: .rear, admission: camera.moveAdmissionCount())
        camera.quarantineCapture()
        await camera.finishCaptureQuarantine()
        let kinds = Set(phone.calls.map { $0.replacingOccurrences(of: "one: ", with: "").replacingOccurrences(of: "both: ", with: "") })
        XCTAssertEqual(kinds, ["start", "stop", "+ front camera", "+ rear camera", "- front camera", "- rear camera", "+ microphone", "- microphone",
                               "+ photos", "+ clips", "+ Vision", "- photos", "- clips", "- Vision", "lamp on", "lamp off"], "each kind of call - a control")
        XCTAssertEqual(Set(phone.startsAndStops), ["one: start", "one: stop", "both: start", "both: stop"], "of either setup - a control")
        assertAppleIsAskedAsItWants(phone)
    }

    /// What the engine and iOS ask of the camera, from eight sides at once for two seconds. For Xcode's Thread Sanitizer, which reports
    /// two threads that touch one value with nothing between them; a plain run can't see that. The camera still takes a photo afterwards.
    func testEverythingAtOnceForTheThreadSanitizer() async throws {
        let phone = try await CamerasStandIn()
        let camera = makeCamera()
        camera.testHooks.withLock {
            $0.facts = { _, _ in Item265CameraGuardTests.valid }
            $0.submitPhoto = { [unowned camera] _, _, id in
                DispatchQueue.global().async {
                    camera.photoProcessed(id: id, data: Item265CameraGuardTests.photoBytes, error: nil)
                    camera.photoCaptureFinished(id: id, error: nil)
                }
            }
            $0.startRecording = { [unowned camera] slot, url in
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(1)) { camera.recordingDidFinish(slot: slot, at: url, error: nil) }
            }
        }
        _ = try await camera.warmUp(forClips: false, camera: .front)
        _ = try await camera.warmUpMultiCam(forClips: false)
        let sessions = CamerasStandIn.Setup.allCases.compactMap { phone.session($0) }
        let picture = CamerasStandIn.Kept(try grey())
        let seen = Counter(0)
        await MainActor.run { camera.onVisionFrame = { _, _ in _ = seen.add() } }
        camera.sessionAtReport = { "session" }
        let sides: [@Sendable (Int) async -> Void] = [
            { turn in   // the one capture at a time
                if turn.isMultiple(of: 2) {
                    _ = try? await camera.warmUp(forClips: true, camera: .rear)
                    _ = await camera.beginClip(torch: true)
                    _ = try? await camera.endClip()
                    _ = try? await camera.captureStill(hardwareFlash: true)
                } else {
                    _ = try? await camera.warmUpMultiCam(forClips: true)
                    _ = await camera.beginBothClips(rearTorch: true)
                    _ = await camera.endBothClips { _, _ in }
                    _ = await camera.captureBothStills(rearHardwareFlash: true) { _, _ in }
                }
            },
            { turn in   // the engine's starts
                let lens: CameraChoice = [.front, .rear, .both][turn % 3]
                _ = try? await camera.warmUpForEngine(forClips: turn.isMultiple(of: 2), camera: lens, admission: camera.moveAdmissionCount())
            },
            { turn in   // the engine's stops, and what it hands over without waiting
                camera.setVisionTapEnabled(!turn.isMultiple(of: 5))
                camera.beginCaptureAttempt()
                if turn.isMultiple(of: 3) { camera.shutDown() }
                await camera.dropMicAndWait()
            },
            { _ in   // a capture given up
                camera.quarantineCapture()
                await camera.finishCaptureQuarantine()
                try? await Task.sleep(for: .milliseconds(5))
            },
            { turn in   // what the engine reads at any time
                _ = (camera.visionLens, camera.visionTapActive, camera.micUnavailableForClips, camera.admissionIsCurrent(turn))
                camera.clipAudio = turn.isMultiple(of: 2)
                _ = (camera.clipAudio, camera.recordingFinishedSuccessfully(at: CameraController.pendingClipsFolder))
                await Task.yield()
            },
            { turn in   // iOS takes the camera and gives it back
                let session = sessions[turn % sessions.count]
                for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.interruptionEndedNotification,
                             AVCaptureSession.didStartRunningNotification, AVCaptureSession.didStopRunningNotification] {
                    NotificationCenter.default.post(name: name, object: session.it)
                }
                _ = (await camera.interruptionReason(), await camera.clipWasInterrupted(), await camera.clipRecordingEndedOnItsOwn())
            },
            { turn in   // Vision's pictures
                camera.requestVisionStill(generation: turn)
                for _ in 0..<CameraController.visionDecimation { camera.processVisionFrameForTesting(picture.it) }
                await Task.yield()
            },
            { turn in   // who hears of what
                if turn.isMultiple(of: 2) {
                    camera.setFinalizedClipHandler { _, _ in }
                    camera.onSessionEvent = { _ in }
                } else {
                    camera.setFinalizedClipHandler(nil)
                    camera.onSessionEvent = nil
                }
                await Task.yield()
            }
        ]
        let until = ContinuousClock.now.advanced(by: .seconds(2))
        let turns = await withTaskGroup(of: Int.self) { group in
            for side in sides {
                group.addTask {
                    var turn = 0
                    while ContinuousClock.now < until || turn < 4 {
                        await side(turn)
                        turn += 1
                    }
                    return turn
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(turns.count, sides.count, "every side came to its end")
        XCTAssertTrue(turns.allSatisfy { $0 > 3 }, "and had its turns: \(turns) - a control")
        let came = await eventually { seen.value > 3 }
        XCTAssertTrue(came, "Vision's pictures came - a control")
        await camera.finishCaptureQuarantine()
        _ = try await camera.warmUp(forClips: false, camera: .front)
        let after = try await camera.captureStill(hardwareFlash: false)
        XCTAssertEqual(after.data, Item265CameraGuardTests.photoBytes, "it still takes a photo")
        assertAppleIsAskedAsItWants(phone)
    }

    // MARK: - Helpers

    private func makeCamera() -> CameraController {
        let camera = CameraController()
        cameras.append(camera)
        return camera
    }

    /// The camera counts as running, each output as able, and Apple's last calls are stood in for: a photo is answered at once, the start of a
    /// recording and the lamp are noted in `asked`.
    /// On a `phone` the camera itself says whether it runs and whether the output is in its setup; the rest the Simulator can't.
    private func standIn(_ camera: CameraController, _ asked: Asked, on phone: CamerasStandIn? = nil) {
        let isOnAPhone = phone != nil
        camera.testHooks.withLock {
            $0.cameraRuns = !isOnAPhone
            $0.facts = { _, itsOwn in
                var facts = Item265CameraGuardTests.valid
                guard isOnAPhone else { return facts }
                (facts.running, facts.interrupted, facts.outputInSession) = (itsOwn.running, itsOwn.interrupted, itsOwn.outputInSession)
                return facts
            }
            $0.submitPhoto = { [unowned camera] slot, request, id in
                asked.photo(.init(slot: slot, request: request, id: id))
                camera.photoProcessed(id: id, data: Item265CameraGuardTests.photoBytes, error: nil)
            }
            $0.startRecording = { slot, url in asked.recording(.init(slot: slot, url: url)) }
            $0.torchLit = { slot in asked.torch(slot) }
        }
    }

    /// The file of the last clip started on `slot`, written as iOS leaves one.
    private func recordedClip(_ asked: Asked, slot: Slot = .single) throws -> URL {
        let url = try XCTUnwrap(asked.recordings.last { $0.slot == slot }?.url, "no clip was started on \(slot) - a control")
        try Data("clip-\(slot)".utf8).write(to: url)
        files.append(url)
        return url
    }

    /// iOS reports the end of each recording started after the first `from`, with no file left.
    private func finishRecordings(_ camera: CameraController, _ asked: Asked, from: Int = 0) {
        for recording in asked.recordings.dropFirst(from) { camera.recordingDidFinish(slot: recording.slot, at: recording.url, error: nil) }
        _ = camera.waitersForTesting()
    }

    /// Every start, stop and change came on the camera's queue, and no start or stop in the middle of a change.
    private func assertAppleIsAskedAsItWants(_ phone: CamerasStandIn, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(phone.queues, [Self.camerasQueue], "the queues", file: file, line: line)
        XCTAssertEqual(phone.misplaced, [], "in the middle of a change", file: file, line: line)
    }

    /// iOS hands each picture of `setup` to whom Vision's output names, on the queue it names, which is Vision's alone; and one of fifteen
    /// reaches whoever counts in `seen`.
    private func assertVisionsPicturesReach(_ seen: Counter, through camera: CameraController, from setup: CamerasStandIn.Setup,
                                            of phone: CamerasStandIn, file: StaticString = #filePath, line: UInt = #line) async throws {
        let output = try XCTUnwrap(phone.visionsOutput(in: setup)?.it, "\(setup): Vision's output", file: file, line: line)
        XCTAssertTrue(output.sampleBufferDelegate === camera, "\(setup): who gets the pictures", file: file, line: line)
        let queue = try XCTUnwrap(output.sampleBufferCallbackQueue, "\(setup): and where", file: file, line: line)
        XCTAssertEqual(queue.label, "com.malinois.camera.vision", "\(setup): and where", file: file, line: line)
        let picture = try grey(), format = try CMVideoFormatDescription(imageBuffer: picture)
        let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        let handedOver = try CMSampleBuffer(imageBuffer: picture, formatDescription: format, sampleTiming: timing)
        let before = seen.value
        queue.sync {
            for _ in 0..<CameraController.visionDecimation {
                output.sampleBufferDelegate?.captureOutput?(output, didOutput: handedOver, from: phone.visionsConnection.it)
            }
        }
        let reached = await eventually { seen.value == before + 1 }
        XCTAssertTrue(reached, "\(setup): Vision has its picture", file: file, line: line)
    }

    /// A grey picture as the camera's video has it.
    private func grey() throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        return try XCTUnwrap(made, "a picture - a control")
    }

    private func eventually(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        return condition()
    }

    private func eventuallyOnMain(_ condition: @MainActor @Sendable () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while await !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        return await condition()
    }

    /// What several threads note, in the order in which it came.
    private final class Noted<Thing: Sendable>: Sendable {
        private let things = Mutex<[Thing]>([])
        var all: [Thing] { things.withLock { $0 } }
        func add(_ thing: Thing) { things.withLock { $0.append(thing) } }
    }

    /// A number that several threads count up.
    private final class Counter: Sendable {
        private let number: Mutex<Int>
        init(_ start: Int) { number = Mutex(start) }
        var value: Int { number.withLock { $0 } }
        func add() -> Int {
            number.withLock { number in
                number += 1
                return number
            }
        }
    }
}
