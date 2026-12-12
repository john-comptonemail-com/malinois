//
//  Item265CameraGuardTests.swift
//  MalinoisTests
//
//  BACKLOG item 265's group 2 (the design docs/design/camera-capture.md; ADR 0111), on the real camera controller: the
//  guard before each photo and clip start (item 259's crash), a clip's start answering what started and its end visiting
//  only those outputs, Apple's last photo callback as a backstop (item 243's glm-5.3-1), the camera's queue dropping
//  an engine warm-up whose count has moved (B's rule 2), and the Vision tap's state on a setup used as it is (the end
//  look's -1, 2026-12-03). The simulator has no camera: a DEBUG switch has the controller count its camera as running,
//  the guard's facts are set at the call, and Apple's calls are stood in for where a request is valid. Written before
//  the change, red at its commit against compile-only stubs (the end look's tests before their fixes, the same way);
//  the two crash tests end their runs at red, each in a run of its own.
//

import AVFoundation
import Synchronization
import XCTest
@testable import Malinois

final class Item265CameraGuardTests: XCTestCase {
    typealias Slot = CameraController.Slot
    typealias Facts = CaptureGuard.Facts
    typealias Refusal = CaptureGuard.Refusal

    /// The cameras a test made: their switches are reset at its end.
    private var cameras: [CameraController] = []
    /// Files a test made, removed at its end.
    private var files: [URL] = []

    override func tearDown() {
        for camera in cameras { camera.testHooks.withLock { $0 = CameraController.TestHooks() } }
        cameras = []
        for file in files { try? FileManager.default.removeItem(at: file) }
        files = []
        super.tearDown()
    }

    // MARK: - The crash, in the simulator (item 259)

    /// With the camera counted as running and its photo output in no setup, the unfixed code reaches Apple's photo call,
    /// which raises: the app ends. Red at its red commit: the run ends in Apple's exception (run alone). Fixed, the guard
    /// refuses the output, with its reason, and leaves no waiter for a callback Apple does not owe.
    func testAPhotoFromAnOutputWithNoCameraIsRefusedInsteadOfEndingTheApp() async {
        let camera = makeCamera()
        camera.testHooks.withLock { $0.cameraRuns = true }
        do {
            _ = try await camera.captureStill(hardwareFlash: false)
            XCTFail("a photo from an output with no camera was answered")
        } catch {
            XCTAssertEqual(error as? CameraController.CameraError, .refused(.outputNotInSession), "refused, with its reason")
        }
        XCTAssertEqual(camera.waitersForTesting().photos, 0, "no waiter for a callback Apple does not owe")
    }

    /// The same for a clip's start, which raises at Apple's start of the recording. Red at its red commit: the run ends in
    /// Apple's exception (run alone). Fixed, nothing starts: no lens is answered, and no file or waiter is left.
    func testAClipOnAnOutputWithNoCameraIsRefusedInsteadOfEndingTheApp() async {
        let camera = makeCamera()
        camera.testHooks.withLock { $0.cameraRuns = true }
        let lens = await camera.beginClip(torch: false)
        XCTAssertNil(lens, "no start was made")
        XCTAssertEqual(refusals(camera), [.outputNotInSession], "refused, with its reason")
        let waiters = camera.waitersForTesting()
        XCTAssertTrue(waiters.movies.isEmpty, "no recording waits for a finish")
        XCTAssertEqual(waiters.files, 0, "no file registered")
    }

    // MARK: - The guard at the call: photos

    /// Each fact a photo needs, made wrong alone at the call, refuses the single camera's photo with that fact's reason;
    /// Apple's photo call is never made and no photo waits. Red at its red commit: no guard, so each photo was asked.
    func testEachWrongFactAloneRefusesASinglePhoto() async {
        let camera = makeCamera()
        let asked = Asked()
        for fault in Self.photoFaults {
            standIn(camera, asked, facts: Self.facts(fault, on: .single))
            do {
                _ = try await camera.captureStill(hardwareFlash: false)
                XCTFail("\(fault.refusal): the photo was asked and answered")
            } catch {
                XCTAssertEqual(error as? CameraController.CameraError, .refused(fault.refusal), "\(fault.refusal)")
            }
        }
        XCTAssertTrue(asked.photos.isEmpty, "Apple's photo call was never made")
        XCTAssertEqual(camera.waitersForTesting().photos, 0, "no photo waits")
        XCTAssertEqual(refusals(camera), Self.photoFaults.map(\.refusal), "each refusal recorded, with its reason")
    }

    /// The control: every fact right, the photo is asked once and answered with the lens of its request. Passes at the red
    /// commit too.
    func testAValidSinglePhotoIsAskedAndAnsweredWithItsLens() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked)
        let shot = try await camera.captureStill(hardwareFlash: false)
        XCTAssertEqual(shot.data, Self.photoBytes, "answered")
        XCTAssertEqual(shot.lens, .front, "the single camera's lens as last configured: the front, before any setup")
        XCTAssertEqual(asked.photos.map(\.slot), [.single], "asked once")
        XCTAssertTrue(refusals(camera).isEmpty, "nothing refused")
    }

    /// Each fact made wrong alone for one of Both's photos refuses that photo only: its sibling is still asked and
    /// answered, with its own lens. Red at its red commit: both were asked and answered.
    func testEachWrongFactAloneRefusesOneOfBothPhotosAndItsSiblingIsAnswered() async {
        let camera = makeCamera()
        let asked = Asked()
        for target in [Slot.front, .rear] {
            for fault in Self.photoFaults {
                standIn(camera, asked, facts: Self.facts(fault, on: target))
                let lenses = Lenses()
                let result = await camera.captureBothStills(rearHardwareFlash: false) { _, lens in lenses.add(lens) }
                let refused = target == .front ? result.front : result.rear
                let sibling = target == .front ? result.rear : result.front
                XCTAssertNil(refused, "\(target) \(fault.refusal): refused")
                XCTAssertEqual(sibling, Self.photoBytes, "\(target) \(fault.refusal): its sibling answered")
                XCTAssertEqual(lenses.all, [target == .front ? .rear : .front], "\(target) \(fault.refusal): the sibling's lens")
            }
        }
        let recorded = camera.testHooks.withLock { $0.refusals }
        XCTAssertEqual(recorded.map { $0.0 }, Array(repeating: Slot.front, count: Self.photoFaults.count)
                        + Array(repeating: Slot.rear, count: Self.photoFaults.count), "each refusal names its output")
        XCTAssertEqual(recorded.map { $0.1 }, Self.photoFaults.map(\.refusal) + Self.photoFaults.map(\.refusal))
    }

    /// Each photo asks for balanced quality where its output's maximum allows, else that maximum: the two-camera setup's
    /// outputs default to speed (`AVCapturePhotoOutput.h`), and a request above the maximum raises. Red at its red commit:
    /// every request asked for balanced, Both's above their maximum.
    func testEachPhotoAsksForBalancedWhereAllowedElseTheOutputsMaximum() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked) { slot, _ in
            var facts = Self.valid
            facts.maximumQuality = slot == .single ? .balanced : .speed
            return facts
        }
        _ = try await camera.captureStill(hardwareFlash: false)
        _ = await camera.captureBothStills(rearHardwareFlash: false) { _, _ in }
        let quality = Dictionary(asked.photos.map { ($0.slot, $0.request.quality) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(quality[.single], .balanced, "one camera: balanced, as today")
        XCTAssertEqual(quality[.front], .speed, "Both's front: its maximum")
        XCTAssertEqual(quality[.rear], .speed, "Both's rear: its maximum")
    }

    /// The rule itself refuses a request above the output's maximum: the one check no fact at the call can reach, since
    /// each request is made within the maximum. Red at its red commit: the rule refused nothing.
    func testTheRuleRefusesAQualityAboveTheOutputsMaximum() {
        var facts = Self.valid
        facts.maximumQuality = .speed
        XCTAssertEqual(CaptureGuard.refusal(facts, photo: .init(quality: .balanced, flash: .off)), .qualityAboveMaximum)
        XCTAssertNil(CaptureGuard.refusal(facts, photo: .init(quality: .speed, flash: .off)), "at the maximum: allowed")
        XCTAssertEqual(CaptureGuard.photoRequest(wantFlash: false, facts: facts).quality, .speed, "made within it")
    }

    /// The flash mode submitted is always one the output supports: on when asked and supported, else off. Red at its red
    /// commit: the mode came from the output's own list, read apart from the facts the guard checks.
    func testTheFlashModeSubmittedIsOneTheOutputSupports() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked) { _, _ in
            var facts = Self.valid
            facts.supportedFlashModes = [.off, .on]
            return facts
        }
        _ = try await camera.captureStill(hardwareFlash: true)
        standIn(camera, asked) { _, _ in
            var facts = Self.valid
            facts.supportedFlashModes = [.off]
            return facts
        }
        _ = try await camera.captureStill(hardwareFlash: true)
        XCTAssertEqual(asked.photos.map(\.request.flash), [.on, .off], "on where supported; off where only off is")
    }

    // MARK: - The guard at the call: clips

    /// Each fact a clip's start needs, made wrong alone, refuses the single camera's clip: no lens answered, no recording
    /// started, no torch, no file registered, no waiter. Red at its red commit: each clip started.
    func testEachWrongFactAloneRefusesASingleClipAndLeavesNoTorchFileOrWaiter() async {
        let camera = makeCamera()
        let asked = Asked()
        for fault in Self.clipFaults {
            standIn(camera, asked, facts: Self.facts(fault, on: .single))
            let lens = await camera.beginClip(torch: true)
            XCTAssertNil(lens, "\(fault.refusal): no start")
        }
        XCTAssertTrue(asked.recordings.isEmpty, "no recording was started")
        XCTAssertTrue(asked.torches.isEmpty, "the torch was never lit")
        let waiters = camera.waitersForTesting()
        XCTAssertTrue(waiters.movies.isEmpty, "no recording waits for a finish")
        XCTAssertEqual(waiters.files, 0, "no file registered")
        XCTAssertEqual(refusals(camera), Self.clipFaults.map(\.refusal), "each refusal recorded, with its reason")
    }

    /// The control: every fact right, the clip starts, lit, with its file registered and waiting, and answers its lens.
    /// Passes at the red commit too.
    func testAValidSingleClipStartsAndAnswersItsLens() async {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked)
        let lens = await camera.beginClip(torch: true)
        XCTAssertEqual(lens, .front, "the lens of its file")
        XCTAssertEqual(asked.recordings.map(\.slot), [.single], "started once")
        XCTAssertEqual(asked.torches, [.single], "lit, once there is somewhere to record")
        XCTAssertEqual(camera.waitersForTesting().movies, [.single], "its recording waits for its finish")
        finishRecordings(camera, asked)
    }

    /// Each fact made wrong alone for one of Both's clips refuses that clip only: the sibling starts, the answer names
    /// it alone, and the rear's torch is lit only for a rear clip that starts. Red at its red commit: both started.
    func testEachWrongFactAloneRefusesOneOfBothClipsAndItsSiblingStarts() async {
        let camera = makeCamera()
        let asked = Asked()
        for target in [Slot.front, .rear] {
            for fault in Self.clipFaults {
                standIn(camera, asked, facts: Self.facts(fault, on: target))
                let recordingsBefore = asked.recordings.count
                let torchesBefore = asked.torches.count
                let started = await camera.beginBothClips(rearTorch: true)
                let sibling: CameraChoice = target == .front ? .rear : .front
                XCTAssertEqual(started, [sibling], "\(target) \(fault.refusal): only the sibling started")
                XCTAssertEqual(asked.recordings.dropFirst(recordingsBefore).map(\.slot), [target == .front ? .rear : .front],
                               "\(target) \(fault.refusal): one start, the sibling's")
                XCTAssertEqual(asked.torches.count - torchesBefore, target == .rear ? 0 : 1,
                               "\(target) \(fault.refusal): the rear's torch only for a rear clip that starts")
                finishRecordings(camera, asked, from: recordingsBefore)
            }
        }
        XCTAssertEqual(camera.waitersForTesting().files, 0, "no file registered for a refused output")
    }

    /// Neither of Both's outputs able: none starts, no torch, and the answer is empty, so the capture fails at once.
    /// Red at its red commit: both started.
    func testBothClipsWithNeitherOutputAbleStartNone() async {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked) { _, _ in
            var facts = Self.valid
            facts.connectionActive = false
            return facts
        }
        let started = await camera.beginBothClips(rearTorch: true)
        XCTAssertEqual(started, [], "none started")
        XCTAssertTrue(asked.recordings.isEmpty, "no recording was started")
        XCTAssertTrue(asked.torches.isEmpty, "no torch")
    }

    // MARK: - The clip's end

    /// One of Both refused: the clips' end stops and collects only the output this attempt started, and that one's own
    /// file. A finished file left on the refused output's slot afterwards, as an earlier recording's late finish leaves
    /// one, is not collected as this attempt's. Red at its red commit: both started, and the end collected that file for
    /// the rear.
    func testTheClipsEndCollectsOnlyTheOutputsThisAttemptStarted() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked, facts: Self.facts(Self.clipFaults[5], on: .rear))
        let started = await camera.beginBothClips(rearTorch: false)
        XCTAssertEqual(started, [.front], "the front alone started")
        camera.parkClipForTesting(try placeholderFile(), slot: .rear)
        let front = try XCTUnwrap(asked.recordings.first { $0.slot == .front }, "the front's recording")
        try Data("item-265-front".utf8).write(to: front.url)   // the front's file, as Apple leaves one
        files.append(front.url)
        let lenses = Lenses()
        let end = Task { await camera.endBothClips { _, lens in lenses.add(lens) } }
        camera.recordingDidFinish(slot: .front, at: front.url, error: nil)   // the front's finish, as Apple reports it
        let result = await end.value
        XCTAssertEqual(result.front, front.url, "the front's clip is collected")
        XCTAssertNil(result.rear, "nothing is collected for an output that started nothing")
        XCTAssertFalse(lenses.all.contains(.rear), "and nothing handed over for it")
    }

    /// The control: an older file parked on the single slot is still discarded when a clip starts, so the clip's end
    /// waits for its own recording and collects its file, whichever of the end and the finish the camera's queue runs
    /// first. Passes at the red commit too.
    func testAnOlderParkedClipIsStillDiscardedWhenAClipStarts() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked)
        let parked = try placeholderFile()
        camera.parkClipForTesting(parked, slot: .single)
        _ = await camera.beginClip(torch: false)
        let started = try XCTUnwrap(asked.recordings.first, "the clip started")
        try Data("item-265-clip".utf8).write(to: started.url)   // its file, as Apple leaves one
        files.append(started.url)
        let end = Task { try await camera.endClip() }
        // The finish comes only once the clip's end waits for it: a finish handled first would replace the parked file
        // and hide a start that did not discard it (the end look's -16).
        let waits = await eventually { camera.waitersForTesting().stops.contains(.single) }
        XCTAssertTrue(waits, "the clip's end waits for its own recording, not the older file")
        camera.recordingDidFinish(slot: .single, at: started.url, error: nil)   // finished, as Apple reports it
        let collected = try? await end.value
        XCTAssertNotEqual(collected, parked, "the older file is not this clip's")
        XCTAssertEqual(collected, started.url, "the clip's own file is collected")
    }

    // MARK: - The backstop (glm-5.3-1)

    /// Apple's last callback for a photo, alone, ends that photo's wait as a failed capture. Red at its red commit: the
    /// photo waited on (released by the test afterwards).
    func testThePhotosLastCallbackAloneEndsItsWait() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked, answerPhotos: false)
        let answer = Answer()
        let task = Task { await answer.take { try await camera.captureStill(hardwareFlash: false).data } }
        let id = try await askedPhoto(asked, slot: .single)
        camera.photoCaptureFinished(id: id, error: nil)
        let ended = await eventually { answer.count > 0 }
        camera.photoProcessed(id: id, data: nil, error: CameraController.CameraError.timedOut)   // releases a photo still waiting
        await task.value
        XCTAssertTrue(ended, "the last callback ended the wait")
        XCTAssertEqual(answer.error as? CameraController.CameraError, .captureFailed, "as a failed capture")
        XCTAssertEqual(answer.count, 1, "answered once")
        XCTAssertEqual(camera.waitersForTesting().photos, 0, "no photo waits")
    }

    /// Both photos in flight, the callbacks interleaved: the front processed, the rear's last callback alone, then the
    /// front's last callback. The front keeps its photo, the rear fails, each answered once. Red at its red commit: the rear
    /// waited on (released by the test afterwards).
    func testInterleavedCallbacksAnswerEachOfBothPhotosOnce() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked, answerPhotos: false)
        let lenses = Lenses()
        let both = BothAnswer()
        let task = Task {
            let result = await camera.captureBothStills(rearHardwareFlash: false) { _, lens in lenses.add(lens) }
            both.take(result)
        }
        let front = try await askedPhoto(asked, slot: .front)
        let rear = try await askedPhoto(asked, slot: .rear)
        camera.photoProcessed(id: front, data: Self.photoBytes, error: nil)
        camera.photoCaptureFinished(id: rear, error: nil)
        camera.photoCaptureFinished(id: front, error: nil)
        let ended = await eventually { both.result != nil }
        camera.photoProcessed(id: rear, data: nil, error: CameraController.CameraError.timedOut)   // releases a photo still waiting
        await task.value
        XCTAssertTrue(ended, "both waits ended without the test's release")
        XCTAssertEqual(both.result?.front, Self.photoBytes, "the front keeps its photo")
        XCTAssertNil(both.result?.rear, "the rear failed")
        XCTAssertEqual(lenses.all, [.front], "the front's photo handed over once")
    }

    /// The controls: processing with a photo, or with an error, then the last callback: each photo answered once, by its
    /// processing. Pass at the red commit too.
    func testProcessingWinsWhenItCameFirst() async throws {
        let camera = makeCamera()
        let asked = Asked()
        standIn(camera, asked, answerPhotos: false)
        for error in [nil, CameraController.CameraError.timedOut] as [CameraController.CameraError?] {
            let answer = Answer()
            let earlier = asked.photos.count   // read before the photo is asked, which may come at once (the end look's -15)
            let task = Task { await answer.take { try await camera.captureStill(hardwareFlash: false).data } }
            let id = try await askedPhoto(asked, slot: .single, after: earlier)
            camera.photoProcessed(id: id, data: error == nil ? Self.photoBytes : nil, error: error)
            camera.photoCaptureFinished(id: id, error: nil)
            await task.value
            XCTAssertEqual(answer.count, 1, "answered once")
            if let error {
                XCTAssertEqual(answer.error as? CameraController.CameraError, error, "with its processing's error")
            } else {
                XCTAssertEqual(answer.data, Self.photoBytes, "with its photo")
            }
        }
    }

    // MARK: - The camera's queue drops an outdated engine warm-up (B's rule 2)

    /// An engine warm-up whose count has moved since the engine decided it is dropped on the camera's queue, with its own
    /// error, before it touches the camera. Red at its red commit: it went on, and failed only for the missing camera.
    func testAnEngineWarmUpWhoseCountMovedIsDropped() async {
        let camera = makeCamera()
        camera.testHooks.withLock { $0.cameraRuns = true }
        let admission = camera.moveAdmissionCount()
        _ = camera.moveAdmissionCount()   // a newer decision, a stop, or a capture's claim
        do {
            _ = try await camera.warmUpForEngine(forClips: false, camera: .front, admission: admission)
            XCTFail("an outdated warm-up ran")
        } catch {
            XCTAssertEqual(error as? CameraController.CameraError, .superseded, "dropped, as outdated")
        }
        XCTAssertFalse(camera.admissionIsCurrent(admission), "the count stays moved")
    }

    /// The control: a warm-up with the current count goes on to the camera (here it fails for the simulator's missing
    /// camera, not as outdated). Passes at the red commit too.
    func testAnEngineWarmUpWithTheCurrentCountGoesOn() async {
        let camera = makeCamera()
        camera.testHooks.withLock { $0.cameraRuns = true }
        let admission = camera.moveAdmissionCount()
        do {
            _ = try await camera.warmUpForEngine(forClips: false, camera: .front, admission: admission)
        } catch {
            XCTAssertNotEqual(error as? CameraController.CameraError, .superseded, "not dropped")
        }
        XCTAssertTrue(camera.admissionIsCurrent(admission), "the count is unmoved")
    }

    /// An engine warm-up admitted at its submission, whose count moves while it waits on the camera's queue (a stop or a
    /// newer decision landing then), is dropped there by the queue's own check, before it touches the camera: one camera
    /// and Both (the end look's -13: the test above moves the count before the submission, which the submission's check
    /// drops alone). Passes at the red commit too: a control for the queue's checks.
    func testAnEngineWarmUpWhoseCountMovesOnTheQueueIsDroppedThere() async {
        for lens in [CameraChoice.front, .both] {
            let camera = makeCamera()
            camera.testHooks.withLock {
                $0.cameraRuns = true
                $0.multiCamSupported = true
                $0.beforeQueueCountCheck = { [unowned camera] in _ = camera.moveAdmissionCount() }
            }
            let admission = camera.moveAdmissionCount()
            do {
                _ = try await camera.warmUpForEngine(forClips: false, camera: lens, admission: admission)
                XCTFail("\(lens): an outdated warm-up ran")
            } catch {
                XCTAssertEqual(error as? CameraController.CameraError, .superseded, "\(lens): dropped on the queue, as outdated")
            }
        }
    }

    // MARK: - A setup used as it is (the end look's -1)

    /// The Vision tap's state for a setup used as it is, without a rebuild, is that setup's own. A single camera's working
    /// tap reads true; then a two-camera setup that shed its tap over its hardware budget, used as it is, reads false,
    /// though the tap's connection, which answers for the single camera's setup that holds it, is active. A setup that
    /// holds its tap reads its connection; with the tap off, nothing. Red at its red commit: the stub counted the tap as
    /// working whenever it was wanted, as the reuse left the single camera's answer standing.
    func testTheTapsStateOnASetupUsedAsItIsIsThatSetupsOwn() {
        XCTAssertEqual(CameraController.tapStateOnReuse(wanted: true, outputInSetup: true, connectionActive: true), true,
                       "the single camera's setup, holding a working tap")
        XCTAssertEqual(CameraController.tapStateOnReuse(wanted: true, outputInSetup: false, connectionActive: true), false,
                       "the two-camera setup that shed its tap: no tap, whatever the single camera's connection says")
        XCTAssertEqual(CameraController.tapStateOnReuse(wanted: true, outputInSetup: true, connectionActive: false), false,
                       "a setup holding a tap whose connection is inactive")
        XCTAssertNil(CameraController.tapStateOnReuse(wanted: false, outputInSetup: true, connectionActive: true),
                     "the tap off: nothing")
    }

    // MARK: - Helpers

    /// A fact made wrong, with the refusal it brings.
    struct Fault: Sendable {
        let refusal: Refusal
        let wrong: @Sendable (inout Facts) -> Void
    }

    /// The facts a clip's start reads, each made wrong alone, in the guard's order.
    static let clipFaults: [Fault] = [
        Fault(refusal: .notRunning) { $0.running = false },
        Fault(refusal: .interrupted) { $0.interrupted = true },
        Fault(refusal: .outputNotInSession) { $0.outputInSession = false },
        Fault(refusal: .noConnection) { $0.connectionPresent = false },
        Fault(refusal: .connectionDisabled) { $0.connectionEnabled = false },
        Fault(refusal: .connectionInactive) { $0.connectionActive = false }
    ]

    /// The facts a photo reads, each made wrong alone: a clip's, then JPEG and the flash modes (none supported, so even off
    /// is refused). The quality maximum is checked by the rule's own test: every request is made within it.
    static let photoFaults: [Fault] = clipFaults + [
        Fault(refusal: .jpegUnavailable) { $0.jpegAvailable = false },
        Fault(refusal: .flashModeUnsupported) { $0.supportedFlashModes = [] }
    ]

    static let valid = Facts(running: true, interrupted: false, outputInSession: true, connectionPresent: true,
                             connectionEnabled: true, connectionActive: true)
    static let photoBytes = Data([0xFF, 0xD8, 0xFF, 0xD9])

    /// Every output's facts right, but `fault` made wrong on `target`.
    static func facts(_ fault: Fault, on target: Slot) -> @Sendable (Slot, Facts) -> Facts {
        { slot, _ in
            var facts = valid
            if slot == target { fault.wrong(&facts) }
            return facts
        }
    }

    private func makeCamera() -> CameraController {
        let camera = CameraController()
        cameras.append(camera)
        return camera
    }

    /// The camera counts as running, the guard's facts are `facts` at each call, and Apple's calls are stood in for: a
    /// photo is answered at once with `photoBytes` unless `answerPhotos` is false; a recording's start and the torch are
    /// noted in `asked`.
    private func standIn(_ camera: CameraController, _ asked: Asked, answerPhotos: Bool = true,
                         facts: @escaping @Sendable (Slot, Facts) -> Facts = { _, _ in Item265CameraGuardTests.valid }) {
        camera.testHooks.withLock {
            $0.cameraRuns = true
            $0.facts = facts
            $0.submitPhoto = { [unowned camera] slot, request, id in
                asked.photo(.init(slot: slot, request: request, id: id))
                if answerPhotos { camera.photoProcessed(id: id, data: Item265CameraGuardTests.photoBytes, error: nil) }
            }
            $0.startRecording = { slot, url in asked.recording(.init(slot: slot, url: url)) }
            $0.torchLit = { slot in asked.torch(slot) }
        }
    }

    private func refusals(_ camera: CameraController) -> [Refusal] {
        camera.testHooks.withLock { $0.refusals.map { $0.1 } }
    }

    /// Each recording started after the first `from` finishes, with no file left, as Apple's callback reports it: nothing
    /// is left waiting.
    private func finishRecordings(_ camera: CameraController, _ asked: Asked, from: Int = 0) {
        for recording in asked.recordings.dropFirst(from) {
            camera.recordingDidFinish(slot: recording.slot, at: recording.url, error: nil)
        }
        _ = camera.waitersForTesting()   // the camera's queue has run the finishes
    }

    /// The number of the photo asked of `slot`, the first after `after` photos, once Apple's call has been made for it.
    private func askedPhoto(_ asked: Asked, slot: Slot, after: Int = 0) async throws -> Int64 {
        let found = await eventually { asked.photos.dropFirst(after).contains { $0.slot == slot } }
        XCTAssertTrue(found, "Apple's photo call was made for \(slot)")
        return try XCTUnwrap(asked.photos.dropFirst(after).first { $0.slot == slot }?.id)
    }

    private func placeholderFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try Data("item-265-placeholder".utf8).write(to: url)
        files.append(url)
        return url
    }

    private func eventually(_ seconds: Double = 2, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// What the stand-ins for Apple's calls were asked, on the camera's queue.
    final class Asked: Sendable {
        private let state = Mutex(AskedState())
        func photo(_ photo: AskedPhoto) { state.withLock { $0.photos.append(photo) } }
        func recording(_ recording: AskedRecording) { state.withLock { $0.recordings.append(recording) } }
        func torch(_ slot: Slot) { state.withLock { $0.torches.append(slot) } }
        var photos: [AskedPhoto] { state.withLock { $0.photos } }
        var recordings: [AskedRecording] { state.withLock { $0.recordings } }
        var torches: [Slot] { state.withLock { $0.torches } }
    }

    /// The lenses handed over, in order.
    final class Lenses: Sendable {
        private let state = Mutex<[CameraChoice]>([])
        func add(_ lens: CameraChoice) { state.withLock { $0.append(lens) } }
        var all: [CameraChoice] { state.withLock { $0 } }
    }

    /// A photo's answers: how many came, and the last.
    final class Answer: Sendable {
        private let state = Mutex<(count: Int, result: Result<Data, Error>?)>((0, nil))
        func take(_ work: () async throws -> Data) async {
            let result: Result<Data, Error>
            do { result = .success(try await work()) } catch { result = .failure(error) }
            state.withLock { $0 = ($0.count + 1, result) }
        }
        var count: Int { state.withLock { $0.count } }
        var data: Data? { state.withLock { try? $0.result?.get() } }
        var error: Error? {
            state.withLock {
                guard case .failure(let error) = $0.result else { return nil }
                return error
            }
        }
    }

    /// Both photos' answer, once it came.
    final class BothAnswer: Sendable {
        private let state = Mutex<(front: Data?, rear: Data?)?>(nil)
        func take(_ value: (front: Data?, rear: Data?)) { state.withLock { $0 = value } }
        var result: (front: Data?, rear: Data?)? { state.withLock { $0 } }
    }
}

/// A photo asked of the stand-in for Apple's photo call.
struct AskedPhoto: Equatable, Sendable {
    let slot: CameraController.Slot
    let request: CaptureGuard.PhotoRequest
    let id: Int64
}

/// A recording asked of the stand-in for Apple's recording start.
struct AskedRecording: Equatable, Sendable {
    let slot: CameraController.Slot
    let url: URL
}

/// What the stand-ins were asked, in order.
struct AskedState: Sendable {
    var photos: [AskedPhoto] = []
    var recordings: [AskedRecording] = []
    var torches: [CameraController.Slot] = []
}
