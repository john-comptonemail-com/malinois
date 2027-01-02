//
//  EngineHarness.swift
//  MalinoisTests
//
//  The characterization harness (1.3 consolidation, step 3): a camera the engine can drive on
//  a simulator that has none. It records every call and answers with canned data, so a test
//  observes the capture pipeline's BEHAVIOR — what the engine asked for, in what order, and
//  what it did with the answer — rather than AVFoundation's. Production conformer of the same
//  seam: `CameraController`.
//

import AVFoundation
import CloudKit
import Combine
import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

/// Calls arrive from the engine's deadline-racing tasks off the main actor, so every recorded
/// value sits behind a lock; the knobs are set before the engine runs.
final class FakeCamera: EvidenceCamera, @unchecked Sendable {
    struct WarmUp: Equatable {
        let forClips: Bool
        let camera: CameraChoice
    }

    // MARK: Knobs (set before driving the engine)

    var supportsMultiCam = false
    /// The camera permission the engine reads (item 129, T1): allowed unless a test says
    /// otherwise, whatever the simulator has been granted.
    var videoPermission: AVAuthorizationStatus = .authorized
    /// The answer to the camera question (item 162's G1): the permission once asked.
    var videoAccessAnswer: AVAuthorizationStatus = .authorized
    /// Run while the camera question is open, before its answer: a test reads the engine there.
    var duringVideoAccessRequest: (@MainActor () -> Void)?
    /// The microphone permission the engine reads (BACKLOG 265's group 6, part 1 (f)): granted unless a test says
    /// otherwise, so today's tests see what a granted microphone gives.
    var microphonePermission: CameraController.MicrophonePermission = .granted
    /// The answer to the microphone question: the permission once asked.
    var microphoneAccessAnswer: CameraController.MicrophonePermission = .granted
    /// Run while the microphone question is open, before its answer.
    var duringMicrophoneAccessRequest: (@MainActor () -> Void)?
    /// How many times the microphone question was asked.
    var microphoneAccessRequests: Int { lock.withLock { _microphoneAccessRequests } }
    private var _microphoneAccessRequests = 0
    var omittedBothCameras: Set<String> = []
    var invalidBothClipFiles: Set<String> = []
    var multiCamWarmUpError: Error?
    var onBothCaptureEnd: (@MainActor () -> Void)?
    var clipAudio = false
    var visionTapActive: Bool?
    var micUnavailableForClips = false
    /// Item 112: the store that holds clips until the log takes them has no room.
    var clipStorageFull = false
    /// How many clips it has room for, where it has room for some (BACKLOG 290).
    var clipsThatFit = Int.max
    /// What every low-light probe answers — front, rear, or the active camera alike.
    var lowLight = false
    /// Thrown by every warm-up while set: a camera that cannot come up.
    var warmUpError: Error?
    var onWarmUpForTesting: (@MainActor () -> Void)?
    var shutDownDelay: TimeInterval = 0
    /// Seconds a warm-up takes before answering — lets a test outlast the pipeline's deadline. Kept under the lock: a test
    /// may change it while an earlier warm-up, off the main actor, still reads it (item 190's round 190F, ThreadSanitizer).
    var warmUpDelay: TimeInterval {
        get { lock.withLock { _warmUpDelay } }
        set { lock.withLock { _warmUpDelay = newValue } }
    }
    /// The bytes every still returns. A JPEG start/end marker pair: enough to be "a still"
    /// for the store, which writes it as-is and tolerates a thumbnail it cannot decode.
    var stillData = Data([0xFF, 0xD8, 0xFF, 0xD9])
    var clipInterrupted = false
    /// Item 180's A1: a recording iOS ended on its own (its size limit, a full disk), set while the clip records.
    var recordingEndedOnItsOwn: Bool {
        get { lock.withLock { _recordingEndedOnItsOwn } }
        set { lock.withLock { _recordingEndedOnItsOwn = newValue } }
    }
    private var _recordingEndedOnItsOwn = false
    /// Investigation-only gates, configured before capture; absent in all ordinary tests.
    var lowLightProbeForTesting: (@Sendable () async -> Bool)?
    var interruptionProbeForTesting: (@Sendable () async -> Bool)?
    var finalizedClipForTesting: URL?
    var finalizedBothForTesting: (front: URL?, rear: URL?)?
    var quarantineFinishProbeForTesting: (@Sendable () async -> Void)?
    private var finalizedHandler: (@Sendable (URL, CameraChoice) -> Void)?
    var heldBothPhotoLensForTesting: CameraChoice = .rear
    var bothPhotoProbeForTesting: (@Sendable () async -> Void)?
    var onStillCapturedForTesting: (@MainActor () -> Void)?
    var rearFinalizeProbeForTesting: (@Sendable () async -> Void)?
    var endClipProbeForTesting: (@Sendable () async -> Void)?
    var recordingSuccessForTesting: Bool? = true
    /// Item 54 knobs: the session's interruption reason, and errors for the shot or clip.
    var interruptionReasonValue: CaptureInterruptionReason?
    var clipEndError: Error?
    var stillError: Error?
    /// Item 65: how many stills FAIL before the camera answers normally — the first attempt is
    /// the interruption's casualty, the retry lands.
    var stillFailuresRemaining = 0
    var onVisionFrame: (@MainActor (VisionFrame, VisionStill?) -> Void)?
    var onSessionEvent: (@MainActor (CameraSessionEvent) -> Void)?
    var sessionAtReport: (@Sendable () -> String)?
    /// The numbers Vision asked the tap for stills by, in order (item 239).
    var visionStillRequests: [Int] { lock.withLock { _visionStillRequests } }
    private var _visionStillRequests: [Int] = []

    // MARK: BACKLOG 265's group 2: the camera's owner, its lens, and its starts

    /// The lens a photo or a clip reports, where not the lens last warmed: a capture that ran on another lens than the
    /// one asked for.
    var lensOverride: CameraChoice?
    /// A single clip's start refused (the guard, a stopped camera): `beginClip` answers nil, and the clip's end then
    /// fails, as the camera's does with nothing started.
    var clipStartRefused = false
    /// Both's clip starts refused for these lenses; the clips' end returns none for them, as the camera's end visits only
    /// the outputs it started.
    var refusedBothClipLenses: Set<CameraChoice> = []
    /// The lenses whose warm-up leaves the camera not running (Apple's failed start, reported by a notification): `.both`
    /// for the two-camera setup.
    var notRunningAfterStart: Set<CameraChoice> {
        get { lock.withLock { _notRunningAfterStart } }
        set { lock.withLock { _notRunningAfterStart = newValue } }
    }
    private var _notRunningAfterStart: Set<CameraChoice> = []
    /// The lenses whose warm-up leaves the camera interrupted (iOS has it for now: another app, a call, the system), as
    /// the camera answers such a start: `.both` for the two-camera setup (the end look's -3).
    var interruptedAfterStart: Set<CameraChoice> {
        get { lock.withLock { _interruptedAfterStart } }
        set { lock.withLock { _interruptedAfterStart = newValue } }
    }
    private var _interruptedAfterStart: Set<CameraChoice> = []
    /// While true, the next warm-up of any kind waits, before the camera's queue would admit it, until
    /// `releaseHeldWarmUp()`: a warm-up decided, and not yet submitted.
    var holdNextWarmUp: Bool {
        get { lock.withLock { _holdNextWarmUp } }
        set { lock.withLock { _holdNextWarmUp = newValue } }
    }
    private var _holdNextWarmUp = false
    private var heldWarmUpWaiters: [CheckedContinuation<Void, Never>] = []
    /// How many warm-ups wait for `releaseHeldWarmUp()`.
    var heldWarmUps: Int { lock.withLock { heldWarmUpWaiters.count } }
    func releaseHeldWarmUp() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            let pending = heldWarmUpWaiters
            heldWarmUpWaiters = []
            return pending
        }
        waiting.forEach { $0.resume() }
    }
    private var _admissionCount = 0
    private var _droppedWarmUps = 0
    private var _running = false
    private var _lens: CameraChoice?
    private var _visionLens: CameraChoice?
    /// Whether the camera runs: a warm-up admitted and started it, and no stop has come since.
    var running: Bool { lock.withLock { _running } }
    /// The engine's warm-ups the camera's queue dropped, their count having moved.
    var droppedWarmUps: Int { lock.withLock { _droppedWarmUps } }
    /// Every engine warm-up asked of the camera, admitted or dropped: the engine's decisions that reached it (the end
    /// look's -11).
    var engineWarmUpCalls: Int { lock.withLock { _engineWarmUpCalls } }
    private var _engineWarmUpCalls = 0
    /// The count's value now.
    var admissionCount: Int { lock.withLock { _admissionCount } }
    /// The count's value as each stop reached the camera, in order (the end look's -8).
    var countsAtShutDown: [Int] { lock.withLock { _countsAtShutDown } }
    private var _countsAtShutDown: [Int] = []
    /// The lens each engine warm-up admitted at its submission asked for, in order (`.both` for the two-camera setup).
    var engineWarmUpAsks: [CameraChoice] { lock.withLock { _engineWarmUpAsks } }
    private var _engineWarmUpAsks: [CameraChoice] = []
    /// The engine's warm-ups past the camera's last check of the count, in their start (`startRunning`, as long as
    /// `warmUpDelay`): a stop or a newer decision from then on leaves a late start, not a drop.
    var engineWarmUpStarts: Int { lock.withLock { _engineWarmUpStarts } }
    private var _engineWarmUpStarts = 0
    /// Run once an engine warm-up has started the camera, before it answers: a test moves the count there, as a stop or a
    /// newer decision landing then would.
    var afterEngineWarmUpStartForTesting: (@MainActor (CameraChoice) -> Void)?

    // MARK: The recording indicator

    private let recording = CurrentValueSubject<Bool, Never>(false)
    var isRecordingActive: Bool { recording.value }
    var isRecordingActivePublisher: AnyPublisher<Bool, Never> { recording.eraseToAnyPublisher() }
    /// Tests flip this to observe what the engine does when a session goes live / ends.
    func setRecordingActive(_ on: Bool) { recording.send(on) }

    // MARK: Recorded calls

    private let lock = NSLock()
    private var _warmUpDelay: TimeInterval = 0
    private var _warmUps: [WarmUp] = []
    private var _multiCamWarmUps = 0
    private var _stills: [Bool] = []          // hardwareFlash per still
    private var _clips: [Bool] = []           // torch per clip
    private var _bothStills: [Bool] = []      // the rear's light per photo of both
    private var _bothClips: [Bool] = []       // the rear's torch per clip of both
    private var _clipEnds = 0
    private var _bothClipEnds = 0
    private var _shutDowns = 0
    private var _micDrops = 0
    private var _visionTapRequests: [Bool] = []
    private var _attemptBegins = 0
    private var _roomChecks: [Int] = []
    private var _roomChecksOnTheMainThread: [Bool] = []
    private var _holdRoomChecks = false
    private var roomCheckWaiters: [CheckedContinuation<Void, Never>] = []
    private var _videoAccessRequests = 0
    private var _holdVideoAccess = false
    private var videoAccessWaiters: [CheckedContinuation<Void, Never>] = []
    private var _holdStills = false
    private var stillWaiters: [CheckedContinuation<Void, Never>] = []

    var warmUps: [WarmUp] { lock.withLock { _warmUps } }
    var multiCamWarmUps: Int { lock.withLock { _multiCamWarmUps } }
    var stills: [Bool] { lock.withLock { _stills } }
    var clips: [Bool] { lock.withLock { _clips } }
    var bothStills: Int { lock.withLock { _bothStills.count } }
    var bothClips: Int { lock.withLock { _bothClips.count } }
    /// The light asked for the rear camera, for each photo and each clip of both (BACKLOG 290, the audit's 293 and 294).
    var bothStillLights: [Bool] { lock.withLock { _bothStills } }
    var bothClipLights: [Bool] { lock.withLock { _bothClips } }
    /// How many clips' room each storage check asked for (item 116).
    var roomChecks: [Int] { lock.withLock { _roomChecks } }
    /// For each room check, whether it ran on the main thread (item 243's 35).
    var roomChecksOnTheMainThread: [Bool] { lock.withLock { _roomChecksOnTheMainThread } }
    var clipEnds: Int { lock.withLock { _clipEnds } }
    /// Both cameras' clips ended: `clipEnds` counts the single camera's only (Codex's note on codex-1's test, 1.8.2).
    var bothClipEnds: Int { lock.withLock { _bothClipEnds } }
    /// Item 65, finding 5: how many attempts announced themselves before touching the lens.
    var attemptBegins: Int { lock.withLock { _attemptBegins } }
    /// How many times the camera question was asked (item 162's G1).
    var videoAccessRequests: Int { lock.withLock { _videoAccessRequests } }

    // MARK: Holding the camera permission answer

    /// A permission question held by the arming ownership tests. Set before the request;
    /// release is latched, so opening before continuation registration cannot strand it.
    var holdVideoAccess: Bool {
        get { lock.withLock { _holdVideoAccess } }
        set { lock.withLock { _holdVideoAccess = newValue } }
    }

    /// The test waits for actual suspension, not just a request that has begun to run.
    var videoAccessWaiterCount: Int { lock.withLock { videoAccessWaiters.count } }

    func releaseVideoAccess() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            _holdVideoAccess = false
            let pending = videoAccessWaiters
            videoAccessWaiters = []
            return pending
        }
        waiting.forEach { $0.resume() }
    }

    // MARK: Holding a capture open

    /// While true, every `captureStill` suspends until `releaseStills()` — the window in which a
    /// test observes what the engine did BEFORE the capture answered (the fact-first rule, and
    /// trips folding into an in-flight event).
    var holdStills: Bool {
        get { lock.withLock { _holdStills } }
        set { lock.withLock { _holdStills = newValue } }
    }

    /// Whether a photo is held so just now.
    var isTakingAStill: Bool { lock.withLock { !stillWaiters.isEmpty } }

    /// While true, every room check for clips suspends until `releaseRoomChecks()`: the window in which a test disarms
    /// inside a clip's attempt (GPT-6-d.4).
    var holdRoomChecks: Bool {
        get { lock.withLock { _holdRoomChecks } }
        set { lock.withLock { _holdRoomChecks = newValue } }
    }

    func releaseRoomChecks() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            _holdRoomChecks = false
            let w = roomCheckWaiters
            roomCheckWaiters = []
            return w
        }
        waiting.forEach { $0.resume() }
    }

    /// The photos that are held so just now go on, and the next one is held as they were. After `releaseStills()` the next is not: one that Malinois begins by itself as
    /// another ends would go through before a test can hold it again.
    func letTheHeldStillsGoOn() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            let w = stillWaiters
            stillWaiters = []
            return w
        }
        waiting.forEach { $0.resume() }
    }

    func releaseStills() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            _holdStills = false
            let w = stillWaiters
            stillWaiters = []
            return w
        }
        waiting.forEach { $0.resume() }
    }
    var shutDowns: Int { lock.withLock { _shutDowns } }
    var micDrops: Int { lock.withLock { _micDrops } }

    // MARK: Holding the microphone's release

    private var _holdMicDrop = false
    private var micDropWaiters: [CheckedContinuation<Void, Never>] = []

    /// While true, every `dropMicAndWait` suspends until `releaseMicDrop()`: a camera session queue that does not
    /// answer (item 152's lead 6).
    var holdMicDrop: Bool {
        get { lock.withLock { _holdMicDrop } }
        set { lock.withLock { _holdMicDrop = newValue } }
    }

    func releaseMicDrop() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            _holdMicDrop = false
            let w = micDropWaiters
            micDropWaiters = []
            return w
        }
        waiting.forEach { $0.resume() }
    }
    var visionTapRequests: [Bool] { lock.withLock { _visionTapRequests } }

    // MARK: EvidenceCamera

    func requestVideoAccess() async -> Bool {
        lock.withLock { _videoAccessRequests += 1 }
        await duringVideoAccessRequest?()
        if holdVideoAccess {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let held = lock.withLock { () -> Bool in
                    guard _holdVideoAccess else { return false }
                    videoAccessWaiters.append(continuation)
                    return true
                }
                if !held { continuation.resume() }
            }
        }
        videoPermission = videoAccessAnswer
        return videoAccessAnswer == .authorized
    }

    func requestMicrophoneAccess() async -> Bool {
        lock.withLock { _microphoneAccessRequests += 1 }
        await duringMicrophoneAccessRequest?()
        if microphonePermission == .undetermined { microphonePermission = microphoneAccessAnswer }
        return microphonePermission == .granted
    }

    func setVisionTapEnabled(_ enabled: Bool) { lock.withLock { _visionTapRequests.append(enabled) } }
    func requestVisionStill(generation: Int) { lock.withLock { _visionStillRequests.append(generation) } }

    func warmUp(forClips: Bool, camera: CameraChoice) async throws -> Bool {
        await waitIfHeld()
        await onWarmUpForTesting?()
        let delay = warmUpDelay
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        if let warmUpError { throw warmUpError }
        lock.withLock { _warmUps.append(WarmUp(forClips: forClips, camera: camera)) }
        _ = started(camera)
        return true   // "reconfigured" — a cold camera pointed at a lens, like the real one
    }

    func warmUpMultiCam(forClips: Bool) async throws -> CameraWarmUp {
        await waitIfHeld()
        if let multiCamWarmUpError { throw multiCamWarmUpError }
        let delay = warmUpDelay
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        if let warmUpError { throw warmUpError }
        lock.withLock { _multiCamWarmUps += 1 }
        return CameraWarmUp(settle: true, state: started(.both))
    }

    func moveAdmissionCount() -> Int { lock.withLock { _admissionCount += 1; return _admissionCount } }
    func admissionIsCurrent(_ admission: Int) -> Bool { lock.withLock { _admissionCount == admission } }
    var visionLens: CameraChoice? { lock.withLock { _visionLens } }

    /// As the camera's queue does: a warm-up whose count has moved is dropped, at its submission and again before its
    /// start, and counts as no warm-up; an admitted one is recorded as a capture's warm-up is.
    func warmUpForEngine(forClips: Bool, camera: CameraChoice, admission: Int) async throws -> CameraWarmState {
        lock.withLock { _engineWarmUpCalls += 1 }
        await waitIfHeld()
        try admit(admission)
        lock.withLock { _engineWarmUpAsks.append(camera) }
        if camera == .both, let multiCamWarmUpError { throw multiCamWarmUpError }
        if camera != .both { await onWarmUpForTesting?() }
        try admit(admission)
        lock.withLock { _engineWarmUpStarts += 1 }
        // The start itself, which can outlast the deadline: the camera's slow step (`startRunning`) comes after its last
        // check of the count, so a stop or a newer decision landing during it leaves a late start, which the engine
        // ignores, not a drop (the late warm-up tests in EngineCharacterizationTests).
        let delay = warmUpDelay
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        if let warmUpError { throw warmUpError }
        lock.withLock {
            if camera == .both { _multiCamWarmUps += 1 } else { _warmUps.append(WarmUp(forClips: forClips, camera: camera)) }
        }
        let state = started(camera)
        await afterEngineWarmUpStartForTesting?(camera)
        return state
    }

    private func admit(_ admission: Int) throws {
        guard !admissionIsCurrent(admission) else { return }
        lock.withLock { _droppedWarmUps += 1 }
        throw CameraController.CameraError.superseded
    }

    /// A warm-up's start on `lens`: the camera runs, on that lens, unless its start fails or iOS interrupts it (its lens
    /// noted, as the camera notes it, and not running).
    private func started(_ lens: CameraChoice) -> CameraWarmState {
        lock.withLock {
            guard !_notRunningAfterStart.contains(lens) else { _running = false; return .notRunning }
            _lens = lens == .both ? nil : lens
            _visionLens = lens == .both ? .front : lens
            guard !_interruptedAfterStart.contains(lens) else { _running = false; return .interrupted }
            _running = true
            return .running
        }
    }

    private func waitIfHeld() async {
        let held = lock.withLock { () -> Bool in
            guard _holdNextWarmUp else { return false }
            _holdNextWarmUp = false
            return true
        }
        guard held else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lock.withLock { heldWarmUpWaiters.append(cont) }
        }
    }

    func hasRoomForClips(outputs: Int) async -> Bool {
        let onTheMainThread = pthread_main_np() != 0
        lock.withLock {
            _roomChecks.append(outputs)
            _roomChecksOnTheMainThread.append(onTheMainThread)
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let held = lock.withLock { () -> Bool in
                guard _holdRoomChecks else { return false }
                roomCheckWaiters.append(cont)
                return true
            }
            if !held { cont.resume() }
        }
        return !clipStorageFull && outputs <= clipsThatFit
    }
    func shutDown() {
        lock.withLock {
            _shutDowns += 1
            _countsAtShutDown.append(_admissionCount)
            _running = false
        }
    }
    func warmUpForAudioHandoff(camera: CameraChoice, deadline: Date) async throws -> Bool {
        if shutDownDelay > 0 { try? await Task.sleep(nanoseconds: UInt64(shutDownDelay * 1_000_000_000)) }
        shutDown()
        guard Date() < deadline else { throw CameraController.CameraError.timedOut }
        return try await warmUp(forClips: true, camera: camera)
    }
    func dropMicAndWait() async {
        lock.withLock { _micDrops += 1 }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let resumeNow = lock.withLock { () -> Bool in
                if _holdMicDrop { micDropWaiters.append(cont); return false }
                return true
            }
            if resumeNow { cont.resume() }
        }
    }
    func isLowLight() async -> Bool {
        if let probe = lowLightProbeForTesting { return await probe() }
        return lowLight
    }
    func isLowLightFront() async -> Bool { lowLight }
    func isLowLightRear() async -> Bool { lowLight }

    func captureStill(hardwareFlash: Bool) async throws -> (data: Data, lens: CameraChoice) {
        lock.withLock { _stills.append(hardwareFlash) }
        if let stillError { throw stillError }
        if stillFailuresRemaining > 0 {
            stillFailuresRemaining -= 1
            throw CameraController.CameraError.captureFailed
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let held = lock.withLock { () -> Bool in
                guard _holdStills else { return false }
                stillWaiters.append(cont)
                return true
            }
            if !held { cont.resume() }
        }
        if let stillError { throw stillError }   // a failure injected while the still was held (a disarm stopping the camera)
        await onStillCapturedForTesting?()
        return (stillData, lensOverride ?? lock.withLock { _lens } ?? .front)
    }

    func beginClip(torch: Bool) async -> CameraChoice? {
        lock.withLock { _clips.append(torch) }
        return clipStartRefused ? nil : (lensOverride ?? lock.withLock { _lens } ?? .front)
    }
    func endClip() async throws -> URL {
        lock.withLock { _clipEnds += 1 }
        if let endClipProbeForTesting { await endClipProbeForTesting() }
        if clipStartRefused { throw CameraController.CameraError.captureFailed }   // nothing was started
        if let clipEndError { throw clipEndError }
        if let finalizedClipForTesting { return finalizedClipForTesting }
        return try Self.placeholderClipFile()
    }

    func captureBothStills(rearHardwareFlash: Bool) async throws -> (front: Data?, rear: Data?) {
        lock.withLock { _bothStills.append(rearHardwareFlash) }
        if let bothPhotoProbeForTesting { await bothPhotoProbeForTesting() }
        return (omittedBothCameras.contains("front") ? nil : stillData,
                omittedBothCameras.contains("rear") ? nil : stillData)
    }

    func captureBothStills(rearHardwareFlash: Bool,
                           onFinalized: @escaping @Sendable (Data, CameraChoice) async -> Void) async -> (front: Data?, rear: Data?) {
        lock.withLock { _bothStills.append(rearHardwareFlash) }
        let first: CameraChoice = heldBothPhotoLensForTesting == .rear ? .front : .rear
        if !omittedBothCameras.contains(first.rawValue) { await onFinalized(stillData, first) }
        if let bothPhotoProbeForTesting { await bothPhotoProbeForTesting() }
        if !omittedBothCameras.contains(heldBothPhotoLensForTesting.rawValue) {
            await onFinalized(stillData, heldBothPhotoLensForTesting)
        }
        return (omittedBothCameras.contains("front") ? nil : stillData,
                omittedBothCameras.contains("rear") ? nil : stillData)
    }

    func beginBothClips(rearTorch: Bool) async -> Set<CameraChoice> {
        lock.withLock { _bothClips.append(rearTorch) }
        return Set<CameraChoice>([.front, .rear]).subtracting(refusedBothClipLenses)
    }
    func endBothClips() async throws -> (front: URL?, rear: URL?) {
        lock.withLock { _bothClipEnds += 1 }
        await onBothCaptureEnd?()
        if let finalizedBothForTesting { return finalizedBothForTesting }
        func file(_ lens: String) throws -> URL? {
            guard !omittedBothCameras.contains(lens), !refusedBothClipLenses.contains(where: { $0.rawValue == lens }) else {
                return nil
            }
            if invalidBothClipFiles.contains(lens) {
                return FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            }
            return try Self.placeholderClipFile()
        }
        return (try file("front"), try file("rear"))
    }

    func endBothClips(onFinalized: @escaping @Sendable (URL, CameraChoice) async -> Void) async -> (front: URL?, rear: URL?) {
        guard let result = try? await endBothClips() else { return (nil, nil) }
        if let front = result.front { await onFinalized(front, .front) }
        if let rearFinalizeProbeForTesting { await rearFinalizeProbeForTesting() }
        if let rear = result.rear { await onFinalized(rear, .rear) }
        return result
    }

    func clipWasInterrupted() async -> Bool {
        if let probe = interruptionProbeForTesting { return await probe() }
        return clipInterrupted
    }
    func clipRecordingEndedOnItsOwn() async -> Bool { recordingEndedOnItsOwn }
    func interruptionReason() async -> CaptureInterruptionReason? { interruptionReasonValue }
    func beginCaptureAttempt() { lock.withLock { _attemptBegins += 1 } }
    func quarantineCapture() { shutDown() }
    func finishCaptureQuarantine() async {
        if let quarantineFinishProbeForTesting { await quarantineFinishProbeForTesting() }
        shutDown()
    }
    func setFinalizedClipHandler(_ handler: (@Sendable (URL, CameraChoice) -> Void)?) {
        lock.withLock { finalizedHandler = handler }
    }
    func emitFinalizedClipForTesting(_ url: URL, camera: CameraChoice) {
        let callback = lock.withLock { finalizedHandler }
        callback?(url, camera)
    }
    func recordingFinishedSuccessfully(at url: URL) -> Bool? { recordingSuccessForTesting }

    /// A nonempty opaque placeholder for storage/control-flow tests, not playable footage.
    /// Zero bytes represent an incomplete save and are deliberately rejected by recovery.
    private static func placeholderClipFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try Data("fake-clip-payload".utf8).write(to: url)
        return url
    }
}

// MARK: - Test isolation (item 84)

/// What one test leaves behind must not reach the next (item 84). Every test class that builds
/// an engine or a store calls `setUp(folderPrefix:)` and `tearDown()` (or, off the main actor,
/// `tearDownFolderAndFlags()`) from its own, and wraps each engine it builds in `track`: the
/// test gets a store folder of its own, its engines are disarmed and cut off from the network afterwards (once what
/// they queued for the main run loop has landed), and the flags engines keep in UserDefaults are
/// cleared on both sides — every engine in the process shares them, the test host's own
/// included, and a flag left behind changes the next test's recovery.
/// Apple's volume slider in every test that has none of its own: it stands where the test's number of iOS's says.
final class SliderForTesting: UISlider {
    private weak var engine: MonitoringEngine?

    init(of engine: MonitoringEngine) {
        self.engine = engine
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var value: Float {
        get { engine?.outputVolumeNow ?? 1 }
        set { _ = newValue }
    }
}

enum TestIsolation {
    /// Every key an engine keeps about a session and its recovery, matched by prefix so a flag
    /// added later is covered without editing a list: the armed marker and boot stamp, the
    /// lapse-logged flag, the countdown marker, the owed re-arm and the crash-loop timestamp; and
    /// the heartbeat's watches waiting for their trails to be trimmed (item 52's follow-up 2).
    nonisolated static let recoveryFlagPrefixes = ["com.malinois.armedSession.", "com.malinois.armed.",
                                                   "com.malinois.arming.", "com.malinois.recovery.",
                                                   "com.malinois.protection.",   // item 91's recorded settings
                                                   "com.malinois.beats.",
                                                   "com.malinois.retention.",   // item 116's marker limit
                                                   "com.malinois.rating.",   // item 137: the calm disarms
                                                   "com.malinois.testAlert.",   // ADR 0102's keys (GPT-6-m2.14)
                                                   "com.malinois.unlock.",   // the unlock a PIN screen turned off (item 278)
                                                   "com.malinois.cloud.owedDisarmAlerts",   // BACKLOG 265's group 3, part 2
                                                   "com.malinois.settings.resetPending",   // codex-10's residual: owed
                                                   "com.malinois.settings.lossNoted"]

    @MainActor private static var engines: [MonitoringEngine] = []

    /// A fresh store folder for the test, and no flags left by the one before.
    nonisolated static func setUp(folderPrefix: String) {
        EventStore.rootOverrideForTesting = FileManager.default.temporaryDirectory
            .appendingPathComponent(folderPrefix + "-" + UUID().uuidString, isDirectory: true)
        MainActor.assumeIsolated {
            if let root = EventStore.rootOverrideForTesting {
                CloudEnrollment.sharedForTesting = CloudEnrollment(file: root.appendingPathComponent("enrollment/state.json"),
                                                                   authenticate: { _ in false })
            }
            SirenVolumeSlider.controlForTesting = { SliderForTesting(of: $0) }
            // The live session's ID and its two copies agree after each move of every engine (BACKLOG 290), or the test fails, where a
            // Debug build would stop and end the whole run with it. A test that listens to its engine itself takes this one's place.
            MonitoringEngine.moveComparedInEveryTest = { move, disagreements in
                XCTAssertEqual(disagreements, [], "the live session's ID and its copies, after \(move)")
            }
        }
        clearRecoveryFlags()
        // No PIN recovery pending for this test's engines (item 152's lead 18): the Keychain and the test host's own
        // log are shared by every test in the process, so the real answer depends on what ran before.
        MonitoringEngine.recoveryPendingForTesting = false
        // The evidence signer's list of certified keys, the test's own: the Keychain's is shared by every test (item 190).
        EvidenceSigning.keyListForTesting = TestKeyList()
    }

    /// What the test's engines queued landed, the engines disarmed, what `stores` still write done, then the test's flags cleared
    /// and its folder removed. The one teardown for a test with engines, or its settings can be saved in the next one. Called from
    /// XCTest's `tearDown`, which is not main-actor isolated
    /// but runs on the main thread (item 97). Keep the callers' setUp and tearDown synchronous:
    /// XCTest runs the async forms on another thread, where `MainActor.assumeIsolated` would stop
    /// the test.
    nonisolated static func tearDown(draining stores: [EventStore] = []) {
        MainActor.assumeIsolated {
            dropThePendingSaves()   // before the loop turns once more
            letQueuedWorkLand()
            disarmTrackedEngines()
            stores.forEach { $0.drainIOForTesting() }
        }
        tearDownFolderAndFlags()
    }

    /// Settings save a change 0.4 s after it, if they are still there, and an engine keeps them until iOS has answered what it asked. On a busy Mac that save came in
    /// one of the next tests, which had stored settings of its own, or none. So it ends with the test. Taken by its name, since it is the settings' own.
    /// `EveryOrderEngine` and `EveryOrderStart` put their engines away themselves, and call it first.
    @MainActor static func dropThePendingSaves() {
        for engine in engines {
            guard let autosave = Mirror(reflecting: engine.settings).children.first(where: { $0.label == "autosave" })?.value as? AnyCancellable else {
                return XCTFail("AppSettings has no autosave by that name any more: a test's change could be saved in the next one")
            }
            autosave.cancel()
        }
    }

    /// Turns the main run loop briefly after a test that built engines, so what they queued for
    /// it lands in that test, before they are disarmed and its flags cleared. An engine does its
    /// start's own step through the loop (`scheduleTheStartsStep`), and many tests never turn it:
    /// the step would wait for the next test that does, where the engine would act on that test's
    /// flags and take the re-arm owed to that test's own engine.
    @MainActor static func letQueuedWorkLand() {
        guard !engines.isEmpty else { return }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    /// The flags cleared and the folder removed — for a class that builds stores but no engines.
    nonisolated static func tearDownFolderAndFlags() {
        clearRecoveryFlags()
        MonitoringEngine.recoveryPendingForTesting = nil
        if let dir = EventStore.rootOverrideForTesting { try? FileManager.default.removeItem(at: dir) }
        EventStore.rootOverrideForTesting = nil
        // The store's other test switches are each store's own (BACKLOG 265): nothing of them is left here to reset, which
        // a store's queued write could still be reading (1.14's ThreadSanitizer pass, Item90SignerTests).
        EvidenceSigning.keyListForTesting = nil   // item 190: the Keychain's list again
        MainActor.assumeIsolated {
            CloudEnrollment.sharedForTesting = nil
            BackgroundAssertion.providerForTesting = nil   // item 153's MAL-01: UIKit's assertions again
        }
    }

    /// Keeps `engine` for the tearDown's disarm, and returns it, so a rig can wrap its constructor.
    @MainActor @discardableResult
    static func track(_ engine: MonitoringEngine) -> MonitoringEngine {
        engines.append(engine)
        return engine
    }

    /// Runs the launch's construction, keeps its engine for the tearDown, and waits until the sweep that the launch leaves in the background is
    /// over. The sweep's last step removes the folders that shares left behind, so one made here before the launch is gone only after the clips were
    /// swept. For the tests of that sweep in `Item108ReviewTests` and for a test that runs the launch before them: a sweep that outlives its test
    /// finds that test's store folder gone, so no note, and takes a clip that a later test's note names. It has the lowest priority on purpose, and
    /// on a busy Mac it can wait longer than half a minute for its turn (2026-12-28 and 29).
    @MainActor static func launchAndLetItsSweepEnd(file: StaticString = #filePath, line: UInt = #line) async throws {
        let manager = FileManager.default
        let left = manager.temporaryDirectory.appendingPathComponent(EvidenceExporter.folderPrefix + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: left, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: left) }
        let services = MalinoisApp.makeServices(settings: AppSettings(alarm: true), relaySend: { _ in })   // no WatchConnectivity in a test
        track(services.engine)
        let limit = ContinuousClock.now.advanced(by: .seconds(120))
        while manager.fileExists(atPath: left.path), ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(manager.fileExists(atPath: left.path), "the launch's sweep is over within two minutes", file: file, line: line)
    }

    /// The same for an engine whose start's own step waits for the test (`letTheStartsStepGoForTesting`): until then it re-arms nothing
    /// by itself, sends nothing that waits, reads nothing from iCloud and hears of no removal.
    @MainActor @discardableResult
    static func trackHeld(_ engine: @autoclosure () throws -> MonitoringEngine) rethrows -> MonitoringEngine {
        track(try holdingTheStart(try engine()))
    }

    /// What `build` makes, every engine among it held as `trackHeld` holds one.
    @MainActor
    static func holdingTheStart<Built>(_ build: @autoclosure () throws -> Built) rethrows -> Built {
        MonitoringEngine.holdsTheStartsStepForTesting = true
        defer { MonitoringEngine.holdsTheStartsStepForTesting = false }
        return try build()
    }

    /// Disarms every tracked engine: one a failing test left armed stops here instead of
    /// running into the next test. Then cuts its connection, so a Home pull that a failing test left asking again and
    /// again ends at its next check instead of running into the next test (1.14's round r).
    @MainActor static func disarmTrackedEngines() {
        for engine in engines {
            engine.disarm()
            engine.connectivity.simulateForTesting(online: false)
        }
        engines.removeAll()
    }

    nonisolated static func clearRecoveryFlags() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys
        where recoveryFlagPrefixes.contains(where: { key.hasPrefix($0) }) {
            defaults.removeObject(forKey: key)
        }
        // The app's own file that says "settings were stored" outlives a test, and a later one that stores none would look like a loss. A test with a file of
        // its own sees to that one itself.
        if AppSettings.canaryURLOverrideForTesting == nil { try? FileManager.default.removeItem(at: AppSettings.canaryURL) }
        MainActor.assumeIsolated { try? FileManager.default.removeItem(at: LiveSessionFile.folderNow) }   // the other place that names an armed session
        resetOnboardingScreens()
    }

    /// Two screens 1.13 changes after the owner's first armed sessions (item 240): Home's card after the first disarm,
    /// and the arming screen's setup steps, folded after an armed session under Guided Access. An engine's disarm, or
    /// its armed session under a simulated Guided Access, sets their flags for every later test in the process, so each
    /// test starts with the card dismissed and the steps unfolded, as every screen test before 1.13 had them; a test of
    /// either screen sets its own.
    nonisolated static func resetOnboardingScreens() {
        UserDefaults.standard.set(true, forKey: "com.malinois.onboarding.firstSessionCardDismissed")
        UserDefaults.standard.removeObject(forKey: "com.malinois.onboarding.hasArmedUnderGuidedAccess")
    }
}

/// A phone's lock state that a test flips while the code under test reads it through a closure
/// (items 77, 85 and 86). A holder rather than a local `var`: Swift 6 warns when a `var` is changed
/// after a Sendable closure captured it (item 97).
@MainActor
final class LockState {
    var unlocked = false
}

/// A yes or no a test sets on one thread and reads on another, behind a lock. A test's stand-ins (an
/// upload held open, a step entered) run off the main actor, where a captured local `var` is "mutated
/// after capture by sendable closure" under Swift 6 (item 124's test housekeeping).
final class TestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag: Bool

    init(_ value: Bool = false) { flag = value }

    var value: Bool {
        get { lock.withLock { flag } }
        set { lock.withLock { flag = newValue } }
    }
}

/// What a real screen shows when laid out in a window of `size` (item 82's pattern: at the origin, safe
/// areas ignored): the texts its reporting views show (`OnScreenText.swift`, Debug only) and where each
/// is laid out, read before the window closes. For tests that check a screen, rather than its source. `then`: something to
/// press once it is laid out; when it answers that it did, the screen has as long again to follow.
@MainActor
func shownOnScreen<V: View>(_ view: V, in size: CGSize = CGSize(width: 402, height: 874),
                            then press: (OnScreenRecorder) -> Bool = { _ in false })
    throws -> (shown: [String], frames: [String: CGRect]) {
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                              "the test host has no window scene")
    let recorder = OnScreenRecorder()
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(origin: .zero, size: size)
    let controller = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
    controller.safeAreaRegions = []
    window.rootViewController = controller
    window.isHidden = false
    defer {
        window.isHidden = true
        window.rootViewController = nil
    }
    controller.view.layoutIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    controller.view.layoutIfNeeded()
    if press(recorder) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        controller.view.layoutIfNeeded()
    }
    return (recorder.shown, recorder.frames)
}

/// What a real screen shows after `condition` is visible, keeping its window alive and releasing the main
/// actor while SwiftUI tasks and observation updates run. A timeout fails with the last rendered texts.
@MainActor
func shownOnScreen<V: View>(_ view: V, in size: CGSize = CGSize(width: 402, height: 874),
                            until condition: ([String]) -> Bool, timeout: Duration = .seconds(3),
                            file: StaticString = #filePath, line: UInt = #line)
    async throws -> (shown: [String], frames: [String: CGRect]) {
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                              "the test host has no window scene", file: file, line: line)
    let recorder = OnScreenRecorder()
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(origin: .zero, size: size)
    let controller = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
    controller.safeAreaRegions = []
    window.rootViewController = controller
    window.isHidden = false
    defer {
        window.isHidden = true
        window.rootViewController = nil
    }
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    controller.view.layoutIfNeeded()
    while !condition(recorder.shown), clock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
        controller.view.layoutIfNeeded()
    }
    XCTAssertTrue(condition(recorder.shown), "Timed out waiting for screen state: \(recorder.shown)",
                  file: file, line: line)
    return (recorder.shown, recorder.frames)
}

/// Thrown when the page of Settings a test asked for is not on screen (item 278), with what was.
struct SettingsPageNotShown: Error, CustomStringConvertible {
    let page: SettingsPage
    let shown: [String]

    var description: String { "Settings' page \(page) is not on screen. Shown: \(shown)" }
}

/// What Settings shows on `page`, laid out with a test's own services in a window tall enough for every row (the
/// test-suite audit's P4: these checks read the screen's source before). Throws when that page is not on screen: a text
/// is always absent from another page (item 278). `configure` sets the settings first; the engine's camera is `camera`
/// (one camera, by default).
/// On iOS 18 a text under a switch stands here twice: iOS builds the switch's label twice there and draws it once (seen in
/// a Simulator, 2026-12-25; on iOS 27.3 it stands once). So a check asks which texts of a switch are shown, not how many.
@MainActor
func settingsShownOnScreen(_ page: SettingsPage, camera: FakeCamera = FakeCamera(),
                           _ configure: (AppSettings) -> Void = { _ in }) throws -> [String] {
    let settings = AppSettings(alarm: true)
    configure(settings)
    let cloud = CloudExfiltrator()
    let store = EventStore()
    let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                      camera: camera,
                                                      timing: EngineCharacterizationTests.fastTiming))
    let screen = SettingsView()
        .environmentObject(settings).environmentObject(cloud)
        .environmentObject(engine)
        .environmentObject(store).environmentObject(CameraController())   // the Debug rows read the log
    return try shownOnSettingsPage(page, on: screen)
}

/// What `screen`, laid out in that tall window, shows on `page` of Settings, opened from its row where it has one. Throws
/// when that page is not on it.
@MainActor
func shownOnSettingsPage<V: View>(_ page: SettingsPage, on screen: V) throws -> [String] {
    let shown = try shownOnScreen(screen, in: CGSize(width: 402, height: 12_000), then: { recorder in
        guard !recorder.shown.contains(page.mark), let open = recorder.actions[page.openAction] else { return false }
        open()
        return true
    }).shown
    guard shown.contains(page.mark) else { throw SettingsPageNotShown(page: page, shown: shown) }
    return shown
}

/// Opens `page` of a Settings that a test laid out itself, with `recorder`: presses its row on the overview once it has been
/// offered for ten looks in a row, waits for the page, and throws when it is not on screen within `timeout` (item 278). A row
/// pressed in the instant Settings comes up, sooner than any finger, is the supposed cause of a Settings found on its overview
/// again after the page had opened. It is pressed once only: a second press would hide a page that closes by itself.
@MainActor
func openSettingsPage(_ page: SettingsPage, in recorder: OnScreenRecorder, timeout: Duration = .seconds(5)) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    var pressed = false
    var looks = 0
    while !recorder.shown.contains(page.mark) {
        guard clock.now < deadline else { throw SettingsPageNotShown(page: page, shown: recorder.shown) }
        let open = recorder.actions[page.openAction]
        looks = open == nil ? 0 : looks + 1
        if !pressed, looks > 10 {
            pressed = true
            open?()
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

// MARK: - Fake fetches for Home's pulls (1.14's round r)

/// Whether a test's fake fetch answers one of Home's pulls, which ask for a hundred records of each type (1.14's round
/// r, gpt6.2-astra's GPT-6-q.3): a launch pull on a test's empty log asks for six hundred, so a test that counts Home's
/// attempts answers that one whole and leaves it out. It pauses first (`fakeFetchPause`).
@MainActor
func isHomePull(_ limit: Int) async -> Bool {
    await fakeFetchPause()
    return limit == CloudExfiltrator.fetchPageSize
}

/// A fake fetch's moment (round r): a fake that answers without suspending keeps the main actor inside a pull's loop,
/// so a pull asked again and again would hang the test; with this pause the test goes on, sees the count and fails.
@MainActor
func fakeFetchPause() async {
    try? await Task.sleep(nanoseconds: 10_000_000)
}

/// The tests name a status entry by its text, as the log, iCloud and the signatures have it. The app's own writer takes only a kind of the one
/// list (`StatusKind`), so a text that is in no list fails the test, and is written as it is.
extension MonitoringEngine {
    private static func listed<Answer>(_ text: String, file: StaticString, line: UInt, _ write: (StatusKind) -> Answer) -> Answer {
        if let kind = StatusKind(text) { return write(kind) }
        XCTFail("no kind of the list (StatusKind): \(text)", file: file, line: line)
        let before = kindNotReadBackForTesting
        defer { kindNotReadBackForTesting = before }
        kindNotReadBackForTesting = { _ in }   // the test has failed: the writer's own check would stop the whole run
        return write(.settingChanged(text))
    }

    @discardableResult
    func logStateChange(_ text: String, id: UUID = UUID(), file: StaticString = #filePath, line: UInt = #line) -> Event {
        Self.listed(text, file: file, line: line) { logStateChange($0, id: id) }
    }

    @discardableResult
    func logSignerLine(_ text: String, id: UUID, at: Date, firstWriting: Bool = false, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        Self.listed(text, file: file, line: line) { logSignerLine($0, id: id, at: at, firstWriting: firstWriting) }
    }
}

extension CloudExfiltrator.RetentionAccess {
    /// A stand-in for iCloud's side of a clean-up that has every file it is asked for. The app itself has to say what is there (`present` has no default).
    init(serverDate: @escaping @MainActor @Sendable (String) async -> Date?,
         mediaEvents: @escaping @MainActor @Sendable (Date, String) async -> (ids: [UUID], ok: Bool),
         beatRecords: @escaping @MainActor @Sendable ([String], Bool) async -> [String: Result<FetchedBeat, Error>]?,
         delete: @escaping @MainActor @Sendable ([CKRecord.ID]) async -> DeleteAnswer,
         isCurrent: @escaping @MainActor @Sendable () -> Bool = { true },
         permitsSession: @escaping @MainActor @Sendable (BeatSession) -> Bool = { _ in true }) {
        self.init(serverDate: serverDate, mediaEvents: mediaEvents, beatRecords: beatRecords, delete: delete, isCurrent: isCurrent,
                  permitsSession: permitsSession, present: { Set($0) })
    }
}

/// Vision's stop as the tests of 1.17 and 1.18 ask for it: what keeps the pictures away, and whether it is told; none while pictures come.
extension TripwireOutages {
    var visionStop: (kind: VisionWatch.Cause, opened: Bool)? {
        switch vision.state {
        case .paused: nil
        case .expected(let wait): wait.cause == .noPictures && wait.isAddedUp ? nil : (wait.cause, false)
        case .out(let wait): (wait.cause, true)
        }
    }

    var visionRan: Bool { vision.hasCompared }
}

extension [UIScrollView] {
    /// Goes on once these have come to rest on the screen of `host`: at twenty looks in a row, 20 ms apart, each has its place, its size, its content's height and where it is
    /// scrolled to as at the look before. A change that comes in steps is over then, however long a busy Mac takes for it; a fixed wait reads a step of it as the end.
    @MainActor
    func comeToRest(on host: UIViewController, within seconds: Int = 10) async -> Bool {
        let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(seconds))
        var last: [CGFloat] = [], looks = 0
        while looks < 20, clock.now < deadline {
            host.view.layoutIfNeeded()
            let now = flatMap { region -> [CGFloat] in
                let frame = region.convert(region.bounds, to: nil), inset = region.adjustedContentInset
                return [frame.minY, frame.height, region.contentSize.height, region.contentOffset.y, inset.top, inset.bottom]
            }
            (looks, last) = (now == last ? looks + 1 : 0, now)
            try? await Task.sleep(for: .milliseconds(20))
        }
        return looks >= 20
    }
}
