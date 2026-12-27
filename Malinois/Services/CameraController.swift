//
//  CameraController.swift
//  Malinois
//
//  Owns the capture pipeline. Two session types share the physical cameras (only
//  one runs at a time):
//    • `session`   – a normal AVCaptureSession for a single camera (front / rear
//                    / auto).
//    • `mcSession` – an AVCaptureMultiCamSession for the "Both" option, capturing
//                    front AND rear simultaneously on supported devices. When the
//                    device doesn't support multi-cam, the engine falls back to
//                    the front camera only.
//
//  iOS constraint: capture can't run in the true background. Malinois stays
//  foregrounded with a forced-black screen (see ArmedView / MonitoringEngine).
//
//  Threading: all pipeline work is confined to `sessionQueue`; the pipeline
//  objects are `nonisolated(unsafe)` and the methods are `nonisolated`.
//

import Foundation
import Combine
@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import Synchronization
import UIKit

/// A camera setup's state after a warm-up's start (BACKLOG 265's group 2, B's rule 5): Apple reports a start that failed
/// with a runtime-error notification, not a throw (`AVCaptureSession.h`, `startRunning`), so a warm-up answers what it
/// left.
enum CameraWarmState: Equatable, Sendable {
    case running
    /// Started, but iOS has taken the camera for now (a call, another app); it resumes when the interruption ends.
    case interrupted
    case notRunning
}

/// What the two-camera setup's warm-up left (BACKLOG 265's group 2): whether to let exposure settle (it was rebuilt, or
/// started cold), and its state after the start.
struct CameraWarmUp: Equatable, Sendable {
    let settle: Bool
    let state: CameraWarmState
}

/// The guard before each photo and clip start (BACKLOG 265's group 2, item 259; ADR 0111): Apple's photo call and a
/// clip's start raise an exception, which ends the app, when asked for something the output cannot do at that moment
/// (`AVCapturePhotoOutput.h`, the photo rules). The controller gathers these facts on the camera's queue, for each
/// output, before anything else is done for the request; an output refused gets nothing.
enum CaptureGuard {
    /// Why an output was refused, the first failed check in this order.
    enum Refusal: String, Equatable, Sendable, CaseIterable {
        case notRunning, interrupted, outputNotInSession, noConnection, connectionDisabled, connectionInactive,
             jpegUnavailable, qualityAboveMaximum, flashModeUnsupported
    }

    /// The facts about one output at the moment of its request.
    struct Facts: Equatable, Sendable {
        var running: Bool
        var interrupted: Bool
        var outputInSession: Bool
        var connectionPresent: Bool
        var connectionEnabled: Bool
        var connectionActive: Bool
        /// A photo output's: JPEG among its available codecs, its quality maximum and its supported flash modes. A clip's
        /// start reads none of them.
        var jpegAvailable = true
        var maximumQuality: AVCapturePhotoOutput.QualityPrioritization = .quality
        var supportedFlashModes: Set<AVCaptureDevice.FlashMode> = [.off, .on, .auto]
        /// Whether a photo may ask this output to leave iOS's shutter sound out: not in the countries where iOS always plays it.
        var shutterSoundSuppressible = false
    }

    /// What a photo request asks of its output.
    struct PhotoRequest: Equatable, Sendable {
        let quality: AVCapturePhotoOutput.QualityPrioritization
        let flash: AVCaptureDevice.FlashMode
        /// Asks iOS to leave its shutter sound out of this photo.
        var withoutShutterSound = false
    }

    /// The request for a photo from an output with `facts`: balanced quality where the output's maximum allows it, else
    /// that maximum (speed, by default, on the two-camera setup: `AVCapturePhotoOutput.h`); the LED when `wantFlash`
    /// asks for it and the output supports it, else off; without iOS's shutter sound wherever the output can leave it out (full-32;
    /// the owner, 2026-12-22): on one that can't, Apple's photo call raises on such a request.
    static func photoRequest(wantFlash: Bool, facts: Facts) -> PhotoRequest {
        let quality = min(AVCapturePhotoOutput.QualityPrioritization.balanced.rawValue, facts.maximumQuality.rawValue)
        return PhotoRequest(quality: AVCapturePhotoOutput.QualityPrioritization(rawValue: quality) ?? .speed,
                            flash: wantFlash && facts.supportedFlashModes.contains(.on) ? .on : .off,
                            withoutShutterSound: facts.shutterSoundSuppressible)
    }

    /// Why an output with `facts` is refused for a clip's start (`photo` nil) or for the photo request `photo`, or nil:
    /// the first failed check, in `Refusal`'s order.
    static func refusal(_ facts: Facts, photo: PhotoRequest?) -> Refusal? {
        if !facts.running { return .notRunning }
        if facts.interrupted { return .interrupted }
        if !facts.outputInSession { return .outputNotInSession }
        if !facts.connectionPresent { return .noConnection }
        if !facts.connectionEnabled { return .connectionDisabled }
        if !facts.connectionActive { return .connectionInactive }
        guard let photo else { return nil }
        if !facts.jpegAvailable { return .jpegUnavailable }
        if photo.quality.rawValue > facts.maximumQuality.rawValue { return .qualityAboveMaximum }
        if !facts.supportedFlashModes.contains(photo.flash) { return .flashModeUnsupported }
        return nil
    }
}

/// The engine's view of the camera — everything `MonitoringEngine` asks of the capture
/// pipeline, and nothing else (1.3 consolidation, step 3: the first seam). `CameraController`
/// is the only production conformer; tests stand in a fake so the trigger response, the
/// until-clear loop, and the both-camera path can be driven on a simulator that has no
/// camera at all. Behavior-neutral by construction: the engine calls the same methods with
/// the same signatures, through a protocol instead of the concrete class.
///
/// `Sendable` because the engine hands the camera to unstructured tasks racing a deadline
/// (`withDeadline`); the controller is `@unchecked Sendable` (session-queue confinement), and
/// a fake must promise the same.
protocol EvidenceCamera: AnyObject, Sendable {
    /// Whether this device can capture both cameras at once.
    var supportsMultiCam: Bool { get }
    /// The camera permission as iOS reports it. The engine reads it here rather than from
    /// AVFoundation, so a test's fake camera answers for itself whatever the simulator has been
    /// granted (item 129, T1: on a fresh simulator, never asked, the engine skipped the warm-up
    /// and seven tests failed).
    var videoPermission: AVAuthorizationStatus { get }
    /// The camera question of the first ARM tap (item 69, ADR 0011): asks iOS when it has never been asked, and answers
    /// whether the camera is granted afterwards. Here for the same reason as `videoPermission`: a test's fake answers
    /// for itself, and no real alert stops a test (item 162's G1).
    func requestVideoAccess() async -> Bool
    /// The microphone permission as iOS reports it, here for the same reason as `videoPermission` (BACKLOG 265's group 6,
    /// part 1 (f)).
    var microphonePermission: CameraController.MicrophonePermission { get }
    /// The ARM tap's microphone question: asks iOS when it has never been asked, and answers whether the microphone is
    /// granted afterwards (part 1 (b)).
    func requestMicrophoneAccess() async -> Bool
    /// Whether a clip session attaches the microphone. The engine sets it at arm from the
    /// owner's "Record audio in clips" setting AND the microphone permission; the controller
    /// never attaches an unauthorized mic, so iOS never raises the permission prompt on its own.
    var clipAudio: Bool { get set }
    /// True while any capture session is live — the REC badge's source of truth.
    var isRecordingActive: Bool { get }
    /// `isRecordingActive` as a stream, so the engine can lift the covert screen on change.
    var isRecordingActivePublisher: AnyPublisher<Bool, Never> { get }
    /// Whether the vision tap is delivering after a warm-up: nil = cold, false = asked for
    /// and not up, true = live.
    var visionTapActive: Bool? { get }
    /// A clip session asked for the microphone and could not attach it (item 73, review 1 R7):
    /// clips will be silent although the owner asked for sound. False whenever no mic was asked for.
    var micUnavailableForClips: Bool { get }
    /// Frames from the vision tap, delivered on the main actor, each with the still asked for of it, if one was
    /// (item 239): the frame's grid and its still in one step.
    var onVisionFrame: (@MainActor (VisionFrame, VisionStill?) -> Void)? { get set }
    func setVisionTapEnabled(_ enabled: Bool)
    /// Asks the vision tap for a still of its next frame, for Vision's reference of `generation` (item 239): one
    /// still, the newest number asked for.
    func requestVisionStill(generation: Int)
    func warmUp(forClips: Bool, camera: CameraChoice) async throws -> Bool
    /// A capture's warm-up of the two-camera setup: whether to let exposure settle, and the setup's state after its start
    /// (BACKLOG 265's group 2, B's rule 5).
    func warmUpMultiCam(forClips: Bool) async throws -> CameraWarmUp
    /// Moves the count of the engine's camera decisions and answers its new value (BACKLOG 265's group 2, B's rule 2): at
    /// each engine warm-up decision, each stop, a capture's claim on the camera and the siren taking the microphone.
    func moveAdmissionCount() -> Int
    /// Whether `admission` is still the count's value: nothing has moved it since.
    func admissionIsCurrent(_ admission: Int) -> Bool
    /// An engine warm-up of `camera` (`.front`, `.rear`, or `.both` for the two-camera setup), admitted on the camera's
    /// queue only while `admission` is still the count's value; an outdated one throws `CameraError.superseded` and does
    /// nothing (BACKLOG 265's group 2, B's rule 2). Answers the setup's state after its start. A capture's own warm-ups
    /// carry no count.
    func warmUpForEngine(forClips: Bool, camera: CameraChoice, admission: Int) async throws -> CameraWarmState
    /// The lens the camera last ran, for Vision's pause across a change of lens (BACKLOG 265's group 2, part 3): the
    /// single camera's lens, or `.front` for the two-camera setup, whose Vision tap is on the front lens; nil before the
    /// camera has run.
    var visionLens: CameraChoice? { get }
    /// Whether the store that holds clips until the log takes them has room for `outputs` new
    /// clips (item 112): the same budget a clip reserves from when it starts. Counted off the main thread, where the
    /// trigger's response runs: up to 1,200 files are read (glm-5.3-35).
    func hasRoomForClips(outputs: Int) async -> Bool
    func shutDown()
    /// Restart and warm on the camera queue after Sound yields its microphone. The deadline
    /// prevents delayed queued work from starting a capture after the caller has given up.
    func warmUpForAudioHandoff(camera: CameraChoice, deadline: Date) async throws -> Bool
    func dropMicAndWait() async
    func isLowLight() async -> Bool
    func isLowLightFront() async -> Bool
    func isLowLightRear() async -> Bool
    /// A photo from the single camera, with the lens bound to its request when it was submitted (BACKLOG 265's group 2).
    func captureStill(hardwareFlash: Bool) async throws -> (data: Data, lens: CameraChoice)
    /// Begins a clip on the single camera. Answers the lens of the file Apple's start was made for, or nil when no start
    /// was made (BACKLOG 265's group 2): the capture then fails at once instead of waiting out the clip's length.
    func beginClip(torch: Bool) async -> CameraChoice?
    func endClip() async throws -> URL
    func captureBothStills(rearHardwareFlash: Bool) async throws -> (front: Data?, rear: Data?)
    /// Deliver each photo independently while the other camera may still be waiting.
    func captureBothStills(rearHardwareFlash: Bool,
                           onFinalized: @escaping @Sendable (Data, CameraChoice) async -> Void) async -> (front: Data?, rear: Data?)
    /// Begins a clip on both cameras. Answers the lenses whose start Apple's call was made for (BACKLOG 265's group 2):
    /// none fails the capture at once; one of the two records the other as missing.
    func beginBothClips(rearTorch: Bool) async -> Set<CameraChoice>
    func endBothClips() async throws -> (front: URL?, rear: URL?)
    /// Deliver each lens independently so one stalled delegate cannot hide the other movie.
    func endBothClips(onFinalized: @escaping @Sendable (URL, CameraChoice) async -> Void) async -> (front: URL?, rear: URL?)
    func clipWasInterrupted() async -> Bool
    /// Whether a recording of the current clip has finished on its own since the clip began: iOS ended it at the clip's
    /// size limit, on a full disk or on a session error, before the clip was ended (BACKLOG 180's A1).
    func clipRecordingEndedOnItsOwn() async -> Bool
    /// The session's life as the engine sees it — interruptions with the system's reason,
    /// their end, and runtime errors (item 54). Delivered on the main actor.
    var onSessionEvent: (@MainActor (CameraSessionEvent) -> Void)? { get set }
    /// The name of the armed session live right now, or `Event.noArmedSession`; the engine supplies it. Read where a
    /// session event arrives, for the engine, which hears the event a step later (ADR 0095's decision 3).
    var sessionAtReport: (@Sendable () -> String)? { get set }
    /// Why the session is interrupted right now — or, while a clip is in progress, why it
    /// was interrupted since it began; nil when neither.
    func interruptionReason() async -> CaptureInterruptionReason?
    /// A new capture attempt begins (item 65, finding 5): clear the interruption latch a
    /// previous clip left behind, so this attempt's failure is classified by what happens to
    /// IT — never by an interruption from an earlier capture.
    func beginCaptureAttempt()
    /// Immediately prevents queued/new starts after expiry; does not claim hardware stopped.
    func quarantineCapture()
    /// Clears quarantine only after the worker drained and a queued shutdown actually ran.
    func finishCaptureQuarantine() async
    /// Delegate completion evidence for one exact file; nil means not established.
    func recordingFinishedSuccessfully(at url: URL) -> Bool?
    /// Receives completed bytes independently of the session queue, bound to the handler
    /// captured when that exact movie began. Clearing does not change an existing file owner.
    func setFinalizedClipHandler(_ handler: (@Sendable (URL, CameraChoice) -> Void)?)
}

extension EvidenceCamera {
    func setFinalizedClipHandler(_ handler: (@Sendable (URL, CameraChoice) -> Void)?) {}
    func endBothClips(onFinalized: @escaping @Sendable (URL, CameraChoice) async -> Void) async -> (front: URL?, rear: URL?) {
        guard let urls = try? await endBothClips() else { return (nil, nil) }
        if let front = urls.front { await onFinalized(front, .front) }
        if let rear = urls.rear { await onFinalized(rear, .rear) }
        return urls
    }
}

extension CameraController: EvidenceCamera {
    var supportsMultiCam: Bool { Self.supportsMultiCam }
    var videoPermission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }
    func requestVideoAccess() async -> Bool { await Self.requestCameraAccessIfUndetermined() }
    var microphonePermission: MicrophonePermission { Self.microphonePermission }
    func requestMicrophoneAccess() async -> Bool { await Self.requestMicrophoneAccessIfUndetermined() }
    /// The mic is attached only when the owner asked for clip audio AND iOS has granted it.
    private var wantsMic: Bool { clipAudio && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    var isRecordingActivePublisher: AnyPublisher<Bool, Never> { $isRecordingActive.eraseToAnyPublisher() }
}

// @unchecked Sendable: session state is confined to `sessionQueue`; clipAudio uses its own lock.
// Published state and callbacks retain their documented delivery rules.
final class CameraController: NSObject, ObservableObject, @unchecked Sendable {

    /// `superseded`: an engine warm-up whose count had moved, dropped on the camera's queue (BACKLOG 265's group 2, B's
    /// rule 2); `refused`: the guard refused the output, for the reason given (item 259).
    enum CameraError: Error, Equatable {
        case unauthorized, unavailable, captureFailed, timedOut, sessionNotRunning, superseded
        case refused(CaptureGuard.Refusal)
    }
    private enum Lens { case front, rear }

    /// Whether this device can capture both cameras at once.
    static var supportsMultiCam: Bool { AVCaptureMultiCamSession.isMultiCamSupported }

    private let sessionQueue = DispatchQueue(label: "com.malinois.camera.session")
    private let ownershipLock = NSLock()
    // These fields are protected by ownershipLock, not the potentially blocked session queue.
    nonisolated(unsafe) private var quarantined = false
    nonisolated(unsafe) private var ownershipEpoch = 0
    nonisolated(unsafe) private var recordingCompletions: [URL: Bool] = [:]
    nonisolated(unsafe) private var finalizedClipHandler: (@Sendable (URL, CameraChoice) -> Void)?
    nonisolated(unsafe) private var fileHandlers: [URL: (@Sendable (URL, CameraChoice) -> Void)] = [:]
    nonisolated(unsafe) private var fileCameras: [URL: CameraChoice] = [:]
    /// The count of the engine's camera decisions (BACKLOG 265's group 2, B's rule 2).
    nonisolated(unsafe) private var admissionCount = 0
    /// The lens the camera last ran (`EvidenceCamera.visionLens`).
    nonisolated(unsafe) private var lastRunLens: CameraChoice?
    /// `micUnavailableForClips` and `visionTapActive`: written on `sessionQueue` as a setup commits, read by the engine on
    /// the main actor (BACKLOG 276's neon-1).
    nonisolated(unsafe) private var micUnavailableValue = false
    nonisolated(unsafe) private var visionTapValue: Bool?

    nonisolated func moveAdmissionCount() -> Int {
        ownershipLock.withLock { admissionCount &+= 1; return admissionCount }
    }

    nonisolated func admissionIsCurrent(_ admission: Int) -> Bool {
        ownershipLock.withLock { admissionCount == admission }
    }

    nonisolated var visionLens: CameraChoice? { ownershipLock.withLock { lastRunLens } }

    #if DEBUG
    /// Test-only switches (BACKLOG 265's group 2), behind one lock: `cameraRuns` has the controller count its camera as
    /// running and allowed, so that on a simulator, which has no camera, the requests reach the output and Apple's calls;
    /// `facts` sets the guard's facts at the call; `submitPhoto` and `startRecording` stand in for Apple's photo call and
    /// a clip's start (the valid requests of the guard's tests), each with what it was asked; `torchLit` notes the torch
    /// lit for a clip's start. `refusals` records each output the guard refused, with its reason. `multiCamSupported` has
    /// the controller count the device as able to run both cameras, so that an engine warm-up of Both reaches the camera's
    /// queue; `beforeQueueCountCheck` runs on the camera's queue before each of an engine warm-up's checks of the count, as
    /// a stop or a newer decision landing while the request waits there would (the end look's -13). `multiCamRebuilt`
    /// stands in for the two-camera setup's configuration, which the Simulator cannot make: it answers whether the setup
    /// was rebuilt, and nothing of Apple's is touched (BACKLOG 276's neon-9).
    struct TestHooks {
        var cameraRuns = false
        var facts: (@Sendable (Slot, CaptureGuard.Facts) -> CaptureGuard.Facts)?
        var submitPhoto: (@Sendable (Slot, CaptureGuard.PhotoRequest, Int64) -> Void)?
        var startRecording: (@Sendable (Slot, URL) -> Void)?
        var torchLit: (@Sendable (Slot) -> Void)?
        var refusals: [(Slot, CaptureGuard.Refusal)] = []
        var multiCamSupported = false
        var beforeQueueCountCheck: (@Sendable () -> Void)?
        var multiCamRebuilt: Bool?
    }
    let testHooks = Mutex<TestHooks>(TestHooks())
    #endif

    /// Whether `owner` runs, or a test has the camera count as running (`TestHooks.cameraRuns`).
    nonisolated private func runs(_ owner: AVCaptureSession) -> Bool {
        #if DEBUG
        if testHooks.withLock({ $0.cameraRuns }) { return true }
        #endif
        return owner.isRunning
    }

    /// Whether iOS allows the camera, or a test has it count as allowed (`TestHooks.cameraRuns`).
    nonisolated private var videoAllowed: Bool {
        #if DEBUG
        if testHooks.withLock({ $0.cameraRuns }) { return true }
        #endif
        return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    /// Whether the device runs both cameras at once, or a test has it count as able (`TestHooks.multiCamSupported`).
    nonisolated private var multiCamAllowed: Bool {
        #if DEBUG
        if testHooks.withLock({ $0.multiCamSupported }) { return true }
        #endif
        return Self.supportsMultiCam
    }

    nonisolated func setFinalizedClipHandler(_ handler: (@Sendable (URL, CameraChoice) -> Void)?) {
        ownershipLock.withLock {
            finalizedClipHandler = handler
            if handler != nil { recordingCompletions.removeAll() }
        }
    }

    private func registerFile(_ url: URL, camera: CameraChoice) {
        ownershipLock.withLock {
            fileHandlers[url] = finalizedClipHandler
            fileCameras[url] = camera
        }
    }

    nonisolated func recordingFinishedSuccessfully(at url: URL) -> Bool? {
        ownershipLock.withLock { recordingCompletions[url] }
    }

    /// Apple's delegate can report an error for a recording which nevertheless finished.
    nonisolated static func recordingSucceeded(error: Error?) -> Bool {
        guard let error else { return true }
        return (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
    }

    nonisolated func quarantineCapture() {
        ownershipLock.withLock { quarantined = true; ownershipEpoch &+= 1 }
        shutDown()
    }

    nonisolated func finishCaptureQuarantine() async {
        await shutDownAndWait()
        ownershipLock.withLock { quarantined = false }
    }

    nonisolated private func admittedEpoch() -> Int? {
        ownershipLock.withLock { quarantined ? nil : ownershipEpoch }
    }

    nonisolated private func owns(_ epoch: Int) -> Bool {
        ownershipLock.withLock { !quarantined && ownershipEpoch == epoch }
    }

    // MARK: Single-camera session
    nonisolated(unsafe) private let session = AVCaptureSession()
    nonisolated(unsafe) private let photoOutput = AVCapturePhotoOutput()
    nonisolated(unsafe) private let movieOutput = AVCaptureMovieFileOutput()
    nonisolated(unsafe) private var isConfigured = false
    nonisolated(unsafe) private var videoDevice: AVCaptureDevice?
    nonisolated(unsafe) private var configuredPosition: AVCaptureDevice.Position = .front
    nonisolated(unsafe) private var configuredForClips = false
    /// Whether the configured session carries the mic input (a clip session may not, item 69).
    nonisolated(unsafe) private var configuredWithMic = false
    /// See `EvidenceCamera.micUnavailableForClips`. Under `ownershipLock`, as `visionLens` is (BACKLOG 276's neon-1).
    nonisolated private(set) var micUnavailableForClips: Bool {
        get { ownershipLock.withLock { micUnavailableValue } }
        set { ownershipLock.withLock { micUnavailableValue = newValue } }
    }
    /// Shared by the engine and the session queue. Lock both reads and writes so an arm or
    /// readiness change cannot race camera configuration; the engine also reads it to pause audio.
    private let clipAudioLock = NSLock()
    nonisolated(unsafe) private var clipAudioValue = false   // protected by clipAudioLock
    var clipAudio: Bool {
        get { clipAudioLock.withLock { clipAudioValue } }
        set { clipAudioLock.withLock { clipAudioValue = newValue } }
    }
    nonisolated(unsafe) private var configuredVision = false

    // MARK: Vision tripwire tap (BACKLOG 16)
    /// Attached to the single-camera session only when the engine asks for it. Delivers
    /// ~2 fps of 32×24 luminance to `onVisionFrame`, with a colour still of a frame when Vision
    /// asks for one at a new reference (item 239), in memory; nothing is written here.
    nonisolated(unsafe) private let visionOutput = AVCaptureVideoDataOutput()
    private let visionQueue = DispatchQueue(label: "com.malinois.camera.vision", qos: .utility)
    nonisolated(unsafe) private var visionFrameCounter = 0
    /// Whether the vision tap's connection actually came up on the last configuration.
    /// `nil` = no tap was requested (or the camera is cold).
    ///
    /// Checked because the documented failure mode of running an `AVCaptureVideoDataOutput`
    /// alongside the movie file output is **not** a refused `addOutput` — it is an output that
    /// attaches and then delivers nothing, because the movie output won the connection. That
    /// looks identical from the app's side to "the camera is cold", which is the wrong thing
    /// to tell the owner about a tripwire they enabled. Under `ownershipLock`, as `visionLens` is (BACKLOG 276's neon-1).
    nonisolated private(set) var visionTapActive: Bool? {
        get { ownershipLock.withLock { visionTapValue } }
        set { ownershipLock.withLock { visionTapValue = newValue } }
    }
    /// True once the microphone input has been surgically removed for a sounding siren
    /// (BACKLOG 17). The next clip configuration must rebuild rather than conclude the
    /// session is already correct — otherwise every clip for the rest of the session records
    /// silently, and nothing anywhere would report it.
    nonisolated(unsafe) private(set) var micDropped = false
    /// First-frame timestamp and processed-frame count, for the rate line in the log. The
    /// verification question for this feature is literally "do frames arrive, and how fast",
    /// and nothing in the UI can answer it.
    nonisolated(unsafe) private var visionFirstFrameAt: Date?
    nonisolated(unsafe) private var visionWindowStart: Date?
    nonisolated(unsafe) private var visionProcessed = 0
    /// There is no per-output frame-rate throttle on iOS (the device setting would slow
    /// clip recording too), so decimate in the delegate: every Nth frame of a 30 fps stream.
    nonisolated static let visionDecimation = 15
    /// ⚠️ **Do not ask this output for a scaled buffer size.** Tried and reverted on device
    /// (2026-08-26). Setting `kCVPixelBufferWidthKey`/`HeightKey` to 320×180 delivered exactly
    /// the frames requested — and then still capture started failing: `Still capture failed or
    /// timed out (front)` on both builds that carried it (8 and 9), on a path that had captured
    /// cleanly on build 7 without the keys.
    ///
    /// The trade isn't close. The saving was speculative — full-size frames cost ~2 MP of reads
    /// per processed frame at 2 fps, which was never a measured problem — and the cost is a
    /// tamper capture that doesn't happen. Evidence beats CPU. The session delivers 1920×1080
    /// and `VisionDetector.downsample` reduces it, which is what shipped and what works.
    /// Set by the engine BEFORE a warm-up. A change reconfigures the session.
    /// Confined to `sessionQueue` for real as of seventh-review #4: it was written on the
    /// main actor (`syncVisionTap`) and read here during configure — an actual data race
    /// under this class's "confined to sessionQueue" promise. External writers go through
    /// `setVisionTapEnabled`, which hands the value across on the serial queue, ordering it
    /// before any warm-up dispatched after it.
    nonisolated(unsafe) private var visionTapEnabled = false

    /// The one sanctioned external write (seventh review, #4).
    func setVisionTapEnabled(_ enabled: Bool) {
        sessionQueue.async { self.visionTapEnabled = enabled }
    }
    func requestVisionStill(generation: Int) {
        visionQueue.async { self.visionStillWanted = generation }
    }
    /// The still Vision asked for, by its number, until the tap's next frame makes it (item 239). Confined to
    /// `visionQueue`, as the frame counters are.
    nonisolated(unsafe) private var visionStillWanted: Int?
    /// How the tap's stills are turned to show the view as this session's photos do, set at each configuration
    /// (item 239). Confined to `visionQueue`.
    nonisolated(unsafe) private var visionStillOrientation: CGImagePropertyOrientation = .up
    /// Receives downsampled frames on the main actor, each with its still when one was asked for (item 239).
    nonisolated(unsafe) var onVisionFrame: (@MainActor (VisionFrame, VisionStill?) -> Void)?
    /// Item 54: the session's interruptions, their end, and runtime errors, for the engine.
    nonisolated var onSessionEvent: (@MainActor (CameraSessionEvent) -> Void)? {
        get { sessionHandlers.withLock { $0.onEvent } }
        set { sessionHandlers.withLock { $0.onEvent = newValue } }
    }
    /// The armed session live right now, by its name; the engine supplies it (`EvidenceCamera.sessionAtReport`).
    nonisolated var sessionAtReport: (@Sendable () -> String)? {
        get { sessionHandlers.withLock { $0.sessionAtReport } }
        set { sessionHandlers.withLock { $0.sessionAtReport = newValue } }
    }
    /// Both, behind one lock: the engine sets them once the camera's observers already run on the notifications' threads,
    /// and a session event reads them together where it arrives (gpt6.2-astra-h.8: two plain properties were written on
    /// the main actor while a notification could read them).
    private let sessionHandlers = Mutex<SessionHandlers>(SessionHandlers())
    private struct SessionHandlers {
        var onEvent: (@MainActor (CameraSessionEvent) -> Void)?
        var sessionAtReport: (@Sendable () -> String)?
    }
    /// Photo continuations keyed by the capture's settings uniqueID, so a delegate
    /// callback always resumes exactly its own capture — even if an earlier still
    /// timed out and a new one started (no cross-wiring, no leaked continuation).
    nonisolated(unsafe) private var photoConts: [Int64: PhotoWaiter] = [:]
    /// A photo's waiter, with the lens bound to its request when it was submitted (BACKLOG 265's group 2).
    private struct PhotoWaiter {
        let cont: CheckedContinuation<(data: Data, lens: CameraChoice), Error>
        let lens: CameraChoice
    }
    /// Movie waiters keep their exact file association through deadline expiry.
    /// Quarantine prevents slot reuse until the prior waiter and shutdown drain.
    nonisolated(unsafe) private var movieConts: [Slot: CheckedContinuation<URL, Error>] = [:]
    /// The file each slot is currently recording to.
    ///
    /// The delegate callback is keyed only by slot, and a slot is reused by the next recording.
    /// So a callback arriving late — after its own recording timed out and a new one started —
    /// would resume the **new** recording's continuation with the **old** clip's URL, attaching
    /// one event's footage to a different event. In an evidence app that is worse than losing
    /// the clip. Matching on the URL is what makes a callback provably its own.
    nonisolated(unsafe) private var movieExpectedURLs: [Slot: URL] = [:]
    /// Partial clips finalized by an interruption (e.g. the app was backgrounded)
    /// before `endRecording` was called — stashed so the pending stop can still
    /// return the salvaged file instead of failing.
    nonisolated(unsafe) private var movieFinalizedURLs: [Slot: URL] = [:]
    /// Set when the active clip's session is interrupted, so the until-clear loop
    /// stops waiting on a dead session and finalizes the partial now.
    nonisolated(unsafe) private var clipInterrupted = false
    /// Set when a recording of the active clip finished before the clip was ended (iOS ended it at its size limit, on a
    /// full disk or a session error), so the until-clear loop stops waiting on a recording that has stopped (BACKLOG
    /// 180's A1). Read and written only on `sessionQueue`, as `clipInterrupted`.
    nonisolated(unsafe) private var clipRecordingEnded = false
    /// The outputs whose recording the current clip attempt started (BACKLOG 265's group 2, finding 3): the clip's end
    /// stops and collects only these, so a refused output's slot never hands over a file left there earlier. Read and
    /// written only on `sessionQueue`.
    nonisolated(unsafe) private var startedClipSlots: Set<Slot> = []
    /// Why the clip in progress was interrupted (item 54); reset with `clipInterrupted`.
    nonisolated(unsafe) private var clipInterruptionReasonValue: CaptureInterruptionReason?
    /// Why the session is interrupted right now — set on the interruption, cleared when it ends.
    nonisolated(unsafe) private var currentInterruption: CaptureInterruptionReason?

    // MARK: Multi-cam session
    nonisolated(unsafe) private let mcSession = AVCaptureMultiCamSession()
    nonisolated(unsafe) private let frontPhotoOutput = AVCapturePhotoOutput()
    nonisolated(unsafe) private let rearPhotoOutput = AVCapturePhotoOutput()
    nonisolated(unsafe) private let frontMovieOutput = AVCaptureMovieFileOutput()
    nonisolated(unsafe) private let rearMovieOutput = AVCaptureMovieFileOutput()
    nonisolated(unsafe) private var mcConfigured = false
    nonisolated(unsafe) private var mcForClips = false
    /// Whether the live multi-cam configuration includes the vision tap. Part of the reuse
    /// decision for the same reason `configuredVision` is on the single-camera side: without
    /// it, turning the tripwire on without also changing capture mode reuses a session that
    /// has no tap, and the tripwire is silently dead.
    nonisolated(unsafe) private var mcConfiguredVision = false
    nonisolated(unsafe) private var frontDevice: AVCaptureDevice?
    nonisolated(unsafe) private var rearDevice: AVCaptureDevice?

    // MARK: - Recording indicator state

    /// True while ANY capture session is live. Drives the on-screen recording indicator
    /// (App Review Guideline 2.5.14: a clear, non-disableable visual indication whenever the
    /// app is recording — the armed screen must not be blank while the camera is running).
    ///
    /// Derived from the sessions' own lifecycle notifications, NOT from warm-up/shut-down
    /// call sites — so no future code path can start the camera without lighting the
    /// indicator. There is deliberately no setting that gates it.
    @Published private(set) var isRecordingActive = false

    /// Recompute from the sessions' actual state (on the session queue, where it's owned)
    /// and publish on the main actor for SwiftUI.
    private func refreshRecordingActive() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let running = self.session.isRunning || self.mcSession.isRunning
            Task { @MainActor in
                if self.isRecordingActive != running { self.isRecordingActive = running }
            }
        }
    }

    // MARK: - Init / interruption observation

    override init() {
        super.init()
        // A capture session is interrupted when the app is backgrounded, a call
        // arrives, or another app takes the camera. Note it (per session) so an
        // in-progress clip stops waiting and keeps whatever it recorded.
        let nc = NotificationCenter.default
        for s in [session, mcSession] as [AVCaptureSession] {
            nc.addObserver(forName: AVCaptureSession.wasInterruptedNotification,
                           object: s, queue: nil) { [weak self] note in
                // Read the reason here, on the notification's thread — `Notification` does
                // not cross into the session queue or the main actor.
                let reason = Self.interruptionReason(fromUserInfo: note.userInfo)
                self?.sessionQueue.async { [weak self] in
                    self?.clipInterrupted = true
                    self?.clipInterruptionReasonValue = reason
                    self?.currentInterruption = reason
                }
                self?.deliverSessionEvent(.interrupted(reason))
            }
            // Item 54: the end of an interruption is the engine's cue to re-warm and to take
            // its one bounded retry; a runtime error (32.R9) is its cue to say so and re-warm.
            nc.addObserver(forName: AVCaptureSession.interruptionEndedNotification,
                           object: s, queue: nil) { [weak self] _ in
                self?.sessionQueue.async { [weak self] in self?.currentInterruption = nil }
                self?.deliverSessionEvent(.interruptionEnded)
            }
            nc.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                           object: s, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
                self?.deliverSessionEvent(.runtimeError(error?.localizedDescription ?? "unknown error"))
            }
        }
        // Track live-ness for the recording indicator through every lifecycle edge the
        // session can take — including interruptions, which stop capture without a
        // stopRunning() call from us.
        for name in [AVCaptureSession.didStartRunningNotification,
                     AVCaptureSession.didStopRunningNotification,
                     AVCaptureSession.wasInterruptedNotification,
                     AVCaptureSession.interruptionEndedNotification] {
            for s in [session, mcSession] as [AVCaptureSession] {
                nc.addObserver(forName: name, object: s, queue: nil) { [weak self] _ in
                    self?.refreshRecordingActive()
                }
            }
        }
    }

    /// Whether the current clip's session has been interrupted since it began.
    nonisolated func clipWasInterrupted() async -> Bool {
        await withCheckedContinuation { cont in
            sessionQueue.async { cont.resume(returning: self.clipInterrupted) }
        }
    }

    /// Whether a recording of the current clip finished on its own since the clip began (BACKLOG 180's A1).
    nonisolated func clipRecordingEndedOnItsOwn() async -> Bool {
        await withCheckedContinuation { cont in
            sessionQueue.async { cont.resume(returning: self.clipRecordingEnded) }
        }
    }

    /// Item 54: the current interruption's reason, else the reason that hit the clip in
    /// progress, else nil.
    nonisolated func interruptionReason() async -> CaptureInterruptionReason? {
        await withCheckedContinuation { cont in
            sessionQueue.async {
                cont.resume(returning: self.currentInterruption
                            ?? (self.clipInterrupted ? self.clipInterruptionReasonValue : nil))
            }
        }
    }

    /// Item 65, finding 5: the clip latch belongs to the clip that set it. A still attempted
    /// later in a session that once saw an interruption used to inherit that reason — and park
    /// a retry — for a failure that had nothing to do with it.
    nonisolated func beginCaptureAttempt() {
        sessionQueue.async {
            self.clipInterrupted = false
            self.clipRecordingEnded = false
            self.clipInterruptionReasonValue = nil
        }
    }

    #if DEBUG
    /// Test-only: plant the latch a clip interruption leaves, so `beginCaptureAttempt` can be
    /// shown to clear it. Debug-only, like the other seams.
    nonisolated func latchClipInterruptionForTesting(_ reason: CaptureInterruptionReason) {
        sessionQueue.sync {
            self.clipInterrupted = true
            self.clipInterruptionReasonValue = reason
        }
    }
    #endif

    #if DEBUG
    /// Test-only: a runtime error as the session's notification reports it, through the same hand-over to the engine.
    nonisolated func reportRuntimeErrorForTesting(_ description: String) { deliverSessionEvent(.runtimeError(description)) }
    #endif

    /// Hands a session event to the engine on the main actor.
    nonisolated private func deliverSessionEvent(_ event: CameraSessionEvent) {
        let handlers = sessionHandlers.withLock { $0 }
        guard let handler = handlers.onEvent else { return }
        // The engine hears the event a step later: an entry it writes for it is named by the session that was live when
        // the camera reported it, read here, and by no time (ADR 0095's decision 3; item 252's gpt6.2-astra-g.8: two
        // times of the phone's clock were compared, and the clock can be set back).
        let reportedIn = handlers.sessionAtReport?()
        Task { @MainActor in LateReport.$cameraReportedIn.withValue(reportedIn) { handler(event) } }
    }

    /// Pure (unit-tested). The system's interruption reason, as this app names it: another client using the video device
    /// is another app; several foreground apps sharing an iPad's screen is a reason of its own (BACKLOG 265's group 6,
    /// part 9).
    nonisolated static func interruptionReason(fromUserInfo userInfo: [AnyHashable: Any]?) -> CaptureInterruptionReason {
        guard let raw = userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int,
              let reason = AVCaptureSession.InterruptionReason(rawValue: raw) else { return .unknown }
        switch reason {
        case .videoDeviceNotAvailableInBackground:               return .background
        case .audioDeviceInUseByAnotherClient:                   return .audioClient
        case .videoDeviceInUseByAnotherClient:                   return .anotherApp
        case .videoDeviceNotAvailableWithMultipleForegroundApps: return .sharedScreen
        case .videoDeviceNotAvailableDueToSystemPressure:        return .systemPressure
        // iOS 26: raised only by Apple's sensitive-content analyzer, which the app never uses
        // (the 1.4 audit); named so the switch is complete, read as `.unknown` as before.
        case .sensitiveContentMitigationActivated:               return .unknown
        @unknown default:                                        return .unknown
        }
    }

    // MARK: - Permissions

    /// The camera prompt, asked on the first ARM tap (item 69) rather than at launch — before
    /// the arming screen, so it never has to appear under Guided Access. Returns whether the
    /// camera is granted afterwards.
    static func requestCameraAccessIfUndetermined() async -> Bool {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined else {
            return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        }
        return await AVCaptureDevice.requestAccess(for: .video)
    }

    /// Pure (unit-tested): the ARM tap asks for the camera only when something needs it, iOS
    /// has never been asked, and Guided Access is OFF. Under Guided Access iOS cannot show the
    /// alert and records the blocked request as a refusal (1.3 (42), item 69 leg 7: Home read
    /// "Camera access is denied" afterwards) — so the ask is skipped and the arming screen says
    /// how to get it instead.
    static func cameraPromptIsDue(cameraNeeded: Bool, undetermined: Bool, guidedAccessOn: Bool) -> Bool {
        cameraNeeded && undetermined && !guidedAccessOn
    }

    enum MicrophonePermission { case undetermined, granted, denied }

    /// The microphone permission as the Settings captions read it.
    static var microphonePermission: MicrophonePermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied:  return .denied
        default:       return .undetermined
        }
    }

    /// The microphone prompt, asked when the Sound tripwire or clip audio is switched on
    /// (item 69), never at launch. Returns whether the mic is granted afterwards.
    static func requestMicrophoneAccessIfUndetermined() async -> Bool {
        guard AVAudioApplication.shared.recordPermission == .undetermined else {
            return AVAudioApplication.shared.recordPermission == .granted
        }
        return await AVAudioApplication.requestRecordPermission()
    }

    // MARK: - Single-camera warm-up

    /// Configures and starts the single-camera session. Returns true if the caller
    /// should let exposure settle — either it reconfigured, or it started a *cold*
    /// session (battery-saver / Auto-on-battery), whose first frames are still
    /// ramping. Switching cameras is a clean stop → reconfigure → start, which
    /// avoids blank/stale frames that come from mutating a live session.
    @discardableResult
    nonisolated func warmUp(forClips: Bool, camera: CameraChoice) async throws -> Bool {
        try await warmUp(forClips: forClips, camera: camera, audioHandoffDeadline: nil, admission: nil).settle
    }

    /// Stop/configure/start is one queue operation, so disarm's shutdown cannot run between
    /// the stop and restart. Recheck the deadline after blocking stop/configuration work.
    nonisolated func warmUpForAudioHandoff(camera: CameraChoice, deadline: Date) async throws -> Bool {
        try await warmUp(forClips: true, camera: camera, audioHandoffDeadline: deadline, admission: nil).settle
    }

    /// An engine warm-up (`EvidenceCamera.warmUpForEngine`): dropped with `superseded`, at its submission and again on the
    /// camera's queue before each step that touches the camera, once `admission` is no longer the count (BACKLOG 265's
    /// group 2, B's rule 2); else the setup's state after its start.
    nonisolated func warmUpForEngine(forClips: Bool, camera: CameraChoice, admission: Int) async throws -> CameraWarmState {
        guard admissionIsCurrent(admission) else { throw CameraError.superseded }
        if camera == .both { return try await warmUpMultiCam(forClips: forClips, admission: admission).state }
        return try await warmUp(forClips: forClips, camera: camera, audioHandoffDeadline: nil, admission: admission).state
    }

    /// On the camera's queue: whether an engine warm-up's count is still the count (a capture's warm-up carries none).
    nonisolated private func checkAdmission(_ admission: Int?) throws {
        #if DEBUG
        if admission != nil, let landing = testHooks.withLock({ $0.beforeQueueCountCheck }) { landing() }
        #endif
        if let admission, !admissionIsCurrent(admission) { throw CameraError.superseded }
    }

    /// The state `owner` is in after its start: Apple reports a failed start with a runtime-error notification, not a
    /// throw (BACKLOG 265's group 2, B's rule 5). A start that runs, or that iOS has interrupted for now, puts Vision's
    /// frames on `lens` (`visionLens`).
    nonisolated private func stateAfterStart(of owner: AVCaptureSession, lens: CameraChoice) -> CameraWarmState {
        let state: CameraWarmState = runs(owner) ? .running : owner.isInterrupted ? .interrupted : .notRunning
        if state != .notRunning { ownershipLock.withLock { lastRunLens = lens } }
        return state
    }

    nonisolated private func warmUp(forClips: Bool, camera: CameraChoice,
                                    audioHandoffDeadline: Date?, admission: Int?) async throws -> CameraWarmUp {
        guard let epoch = admittedEpoch() else { throw CameraError.timedOut }
        guard videoAllowed else { throw CameraError.unauthorized }
        let position: AVCaptureDevice.Position = camera == .rear ? .back : .front
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CameraWarmUp, Error>) in
            sessionQueue.async {
                do {
                    guard self.owns(epoch) else { throw CameraError.timedOut }
                    try self.checkAdmission(admission)
                    if let deadline = audioHandoffDeadline, Date() >= deadline { throw CameraError.timedOut }
                    if self.mcSession.isRunning { self.mcSession.stopRunning() }
                    if audioHandoffDeadline != nil, self.session.isRunning { self.session.stopRunning() }
                    guard self.owns(epoch) else { throw CameraError.timedOut }
                    try self.checkAdmission(admission)
                    if let deadline = audioHandoffDeadline, Date() >= deadline { throw CameraError.timedOut }
                    let wasRunning = self.session.isRunning
                    // The SAME rule `configure` applies — deliberately not a second copy of
                    // it. This was an inline duplicate, and when `micDropped` was added to the
                    // rule only one copy learned about it, so a session that had lost its mic
                    // would be rebuilt without being stopped first.
                    let needsReconfig = Self.needsReconfiguration(
                        isConfigured: self.isConfigured,
                        configuredPosition: self.configuredPosition, wantPosition: position,
                        configuredForClips: self.configuredForClips, wantClips: forClips,
                        configuredVision: self.configuredVision, wantVision: self.visionTapEnabled,
                        micDropped: self.micDropped,
                        configuredWithMic: self.configuredWithMic, wantMic: forClips && self.wantsMic)
                    if needsReconfig && wasRunning { self.session.stopRunning() }
                    let didReconfigure = try self.configure(forClips: forClips, position: position)
                    guard self.owns(epoch) else { throw CameraError.timedOut }
                    try self.checkAdmission(admission)
                    if let deadline = audioHandoffDeadline, Date() >= deadline { throw CameraError.timedOut }
                    if !self.session.isRunning { self.session.startRunning() }
                    // Settle on a reconfigure OR a cold start — a session that wasn't
                    // running needs the same exposure ramp as a freshly-configured one.
                    cont.resume(returning: CameraWarmUp(settle: didReconfigure || !wasRunning,
                                                        state: self.stateAfterStart(of: self.session, lens: camera == .rear ? .rear : .front)))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Multi-cam warm-up

    /// Configures and starts the multi-cam session (front + rear). Answers whether to let exposure settle: it rebuilt
    /// the setup or started it cold. Throws if the device can't support the requested multi-cam configuration.
    @discardableResult
    nonisolated func warmUpMultiCam(forClips: Bool) async throws -> CameraWarmUp {
        try await warmUpMultiCam(forClips: forClips, admission: nil)
    }

    /// `warmUpMultiCam`, dropped as `warmUpForEngine` says once an engine warm-up's `admission` is no longer the count.
    nonisolated private func warmUpMultiCam(forClips: Bool, admission: Int?) async throws -> CameraWarmUp {
        guard let epoch = admittedEpoch() else { throw CameraError.timedOut }
        guard multiCamAllowed else { throw CameraError.unavailable }
        guard videoAllowed else { throw CameraError.unauthorized }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<CameraWarmUp, Error>) in
            sessionQueue.async {
                do {
                    guard self.owns(epoch) else { throw CameraError.timedOut }
                    try self.checkAdmission(admission)
                    if self.session.isRunning { self.session.stopRunning() }
                    let wasRunning = self.runs(self.mcSession)
                    let rebuilt = try self.configureMultiCam(forClips: forClips)
                    guard self.owns(epoch) else { throw CameraError.timedOut }
                    try self.checkAdmission(admission)
                    if !self.runs(self.mcSession) { self.mcSession.startRunning() }
                    // Settle on a rebuild OR a cold start, as the single camera's warm-up does: a setup rebuilt while it
                    // ran starts its exposure again too (BACKLOG 276's neon-9). Vision's tap sits on the front lens of the
                    // two-camera setup (`attachVisionTapToMultiCam`).
                    cont.resume(returning: CameraWarmUp(settle: rebuilt || !wasRunning,
                                                        state: self.stateAfterStart(of: self.mcSession, lens: .front)))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    nonisolated func shutDown() {
        sessionQueue.async {
            self.setTorch(false, device: self.videoDevice)
            self.setTorch(false, device: self.rearDevice)
            if self.session.isRunning { self.session.stopRunning() }
            if self.mcSession.isRunning { self.mcSession.stopRunning() }
        }
    }

    /// `shutDown`, but waits until the sessions have actually stopped.
    ///
    /// Needed before sounding the siren. A clip-configured session holds the microphone and
    /// *manages the app's audio session*, so it deactivates that session when it stops —
    /// which silences an alarm already playing. `stopRunning` on a warm session can take a
    /// second or two, so fire-and-forget shutdown races the siren and the alarm dies shortly
    /// after starting. Await this, then start the siren.
    /// Releases the microphone — and only the microphone — from the running session, then
    /// waits (BACKLOG 17).
    ///
    /// The siren's conflict was never with the camera; it is with the **mic**. A
    /// clip-configured session holds a mic input and with it the app's audio session, so the
    /// siren's `.playback` activation fails with `insufficientPriority` (`'!pri'`). Shutting
    /// the whole camera down fixes that and costs more than the conflict requires: the vision
    /// tripwire goes blind for the entire alarm — exactly when someone is most likely to be
    /// moving in front of the lens — and the next trigger cold-starts the camera.
    ///
    /// Dropping just the audio input leaves the video pipeline running, so the tripwire keeps
    /// watching through the alarm. Nothing is lost on the capture side: `ResponseTable`
    /// already collapses clips to stills whenever an alarm is sounding or about to (F4), so
    /// the movie output is idle during an alarm regardless.
    ///
    /// Awaited for the same reason `shutDownAndWait` is — the audio session has to be released
    /// before the siren tries to take it, or the alarm starts and dies moments later.
    nonisolated func dropMicAndWait() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                let mics = self.session.inputs
                    .compactMap { $0 as? AVCaptureDeviceInput }
                    .filter { $0.device.hasMediaType(.audio) }
                guard !mics.isEmpty else { cont.resume(); return }
                self.session.beginConfiguration()
                mics.forEach { self.session.removeInput($0) }
                self.session.commitConfiguration()
                self.micDropped = true
                Log.camera.info("Mic released for the siren; video session still running")
                cont.resume()
            }
        }
    }

    nonisolated func shutDownAndWait() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                self.setTorch(false, device: self.videoDevice)
                self.setTorch(false, device: self.rearDevice)
                if self.session.isRunning { self.session.stopRunning() }
                if self.mcSession.isRunning { self.mcSession.stopRunning() }
                cont.resume()
            }
        }
    }

    // MARK: - Low-light checks (for illumination "Auto")

    nonisolated func isLowLight() async -> Bool { await lowLight(.active) }
    nonisolated func isLowLightFront() async -> Bool { await lowLight(.front) }
    nonisolated func isLowLightRear() async -> Bool { await lowLight(.rear) }

    private enum LightMeter { case active, front, rear }

    /// Reads the device's exposure on the sessionQueue — which owns the device
    /// references and reconfigures them — so neither the reference nor its ISO can
    /// race a concurrent reconfiguration.
    private func lowLight(_ which: LightMeter) async -> Bool {
        await withCheckedContinuation { cont in
            sessionQueue.async {
                let device: AVCaptureDevice?
                switch which {
                case .active: device = self.videoDevice
                case .front:  device = self.frontDevice
                case .rear:   device = self.rearDevice
                }
                guard let device else { cont.resume(returning: false); return }
                let maxISO = device.activeFormat.maxISO
                cont.resume(returning: maxISO > 0 && device.iso / maxISO > 0.5)
            }
        }
    }

    // MARK: - Single-camera configuration

    /// Whether the single-camera session has to be rebuilt to satisfy the requested shape.
    ///
    /// Pure and `static` so the one condition that silently degrades evidence can be tested:
    /// **a session whose mic was dropped for a siren looks identical to a correct
    /// clip-configured session** on every other field. Miss `micDropped` here and every clip
    /// after the first alarm records silently for the rest of the armed session, with nothing
    /// in the UI or the log to say so.
    nonisolated static func needsReconfiguration(isConfigured: Bool,
                                                 configuredPosition: AVCaptureDevice.Position,
                                                 wantPosition: AVCaptureDevice.Position,
                                                 configuredForClips: Bool, wantClips: Bool,
                                                 configuredVision: Bool, wantVision: Bool,
                                                 micDropped: Bool,
                                                 configuredWithMic: Bool? = nil, wantMic: Bool? = nil) -> Bool {
        // Before item 69 a clip session always carried the mic, so the mic dimension defaults
        // to the clip dimension; now the two can differ (clip audio off, or the mic not granted).
        let configuredWithMic = configuredWithMic ?? configuredForClips
        let wantMic = wantMic ?? wantClips
        guard isConfigured else { return true }
        if configuredPosition != wantPosition { return true }
        if configuredForClips != wantClips { return true }
        if configuredWithMic != wantMic { return true }
        if configuredVision != wantVision { return true }
        // Only a session that wants the mic needs it back; a stills session never had one.
        if micDropped && wantMic { return true }
        return false
    }

    /// Returns true if it actually (re)configured the session. Assumes the caller
    /// stopped the session first when switching.
    /// What a capture session is built from. Pure (unit-tested) because 1.3 (41) crashed on
    /// exactly this: a restructuring left the movie output inside the "clip without a mic"
    /// branch, so a clip session WITH the mic had no capture output at all and the first
    /// `startRecording` threw. A clip session always carries the movie output; the mic is an
    /// addition to it, never a substitute; a stills session carries the photo output only.
    struct SessionShape: Equatable {
        let movieOutput: Bool
        let micInput: Bool
        let photoOutput: Bool
    }

    nonisolated static func sessionShape(forClips: Bool, wantsMic: Bool) -> SessionShape {
        SessionShape(movieOutput: forClips, micInput: forClips && wantsMic, photoOutput: !forClips)
    }

    @discardableResult
    private func configure(forClips: Bool, position: AVCaptureDevice.Position) throws -> Bool {
        let shape = Self.sessionShape(forClips: forClips, wantsMic: wantsMic)
        let attachMic = shape.micInput
        guard Self.needsReconfiguration(isConfigured: isConfigured,
                                        configuredPosition: configuredPosition, wantPosition: position,
                                        configuredForClips: configuredForClips, wantClips: forClips,
                                        configuredVision: configuredVision, wantVision: visionTapEnabled,
                                        micDropped: micDropped,
                                        configuredWithMic: configuredWithMic, wantMic: attachMic) else {
            // Used as it is: the Vision tap's state is this setup's own, not the answer the other setup left (the end
            // look's -1).
            visionTapActive = Self.tapStateOnReuse(wanted: visionTapEnabled, outputInSetup: session.outputs.contains(visionOutput),
                                                   connectionActive: visionOutput.connection(with: .video)?.isActive ?? false)
            return false
        }

        // Take the tap back from the multi-cam session before trying to add it here.
        if visionTapEnabled { releaseVisionOutput(from: mcSession) }

        session.beginConfiguration()
        // The session is stripped bare below, so from here "configured" is only true again
        // once a rebuild COMPLETES. Left standing across a throw, these flags described the
        // previous working setup — and the next warm-up that happened to match them reused a
        // gutted session, timing out every capture for the rest of the armed session (42.H1).
        isConfigured = false
        visionTapActive = nil
        micUnavailableForClips = false   // set again below only when a clip's microphone cannot attach (BACKLOG 276's f3e9)
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        session.sessionPreset = .high

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera,
                                                   for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input)
        else {
            session.commitConfiguration()
            throw CameraError.unavailable
        }
        session.addInput(input)
        videoDevice = device

        if shape.movieOutput {
            if shape.micInput {
                if let mic = AVCaptureDevice.default(for: .audio),
                   let micInput = try? AVCaptureDeviceInput(device: mic),
                   session.canAddInput(micInput) {
                    session.addInput(micInput)
                    micUnavailableForClips = false
                    // Logged because the failure it guards is otherwise invisible: after a siren
                    // drops the mic, a clip session that is never rebuilt records silently, and
                    // nothing surfaces it until someone plays the evidence back (BACKLOG 17).
                    Log.camera.info("Mic attached for clip capture")
                } else {
                    // The request stands (`configuredWithMic` records what was asked, so the next
                    // warm-up does not rebuild the session over it); the OUTCOME is what the owner
                    // needs to hear, at arm, not on playback (item 73, review 1 R7).
                    micUnavailableForClips = true
                    Log.camera.error("Clip session configured WITHOUT a mic — clips will be silent")
                }
            } else {
                micUnavailableForClips = false
                // By choice, not by accident: clip audio is off, or the mic was never granted —
                // an unauthorized mic is never attached, so iOS never prompts from here (item 69).
                Log.camera.info("Clip session built without a mic (clip audio off or not allowed)")
            }
            // A refused PRIMARY output must fail the configuration, not be shrugged off
            // (34.H12): accepting it marked the session configured while every capture on it
            // was doomed to time out — "configured" must mean "can capture". The movie output
            // is added for EVERY clip session, mic or not (the 41 crash, item 69).
            guard session.canAddOutput(movieOutput) else {
                session.commitConfiguration()
                Log.camera.error("Movie output refused — clip capture cannot run on this session")
                throw CameraError.unavailable
            }
            session.addOutput(movieOutput)
        } else {
            guard session.canAddOutput(photoOutput) else {
                session.commitConfiguration()
                Log.camera.error("Photo output refused — still capture cannot run on this session")
                throw CameraError.unavailable
            }
            session.addOutput(photoOutput)
        }
        // Vision tap: allowed alongside the movie output for apps linked on iOS 16+ (we're
        // 17+); native biplanar format so the Y plane is read directly, no conversion.
        var visionAttached = false
        if visionTapEnabled {
            if session.canAddOutput(visionOutput) {
                visionOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ]
                visionOutput.alwaysDiscardsLateVideoFrames = true
                visionOutput.setSampleBufferDelegate(self, queue: visionQueue)
                session.addOutput(visionOutput)
                visionAttached = true
            } else {
                // A refusal here is not an error anywhere in AVFoundation — it is a `false`
                // that reads exactly like "nothing to do". Say it out loud instead.
                Log.camera.error("Vision tap: the session REFUSED the output — the tripwire will not run")
            }
        }

        session.commitConfiguration()
        // The connection only exists after the configuration is committed, and an INACTIVE one
        // is the whole risk of sharing a session with the movie output — so check it here and
        // record it, rather than letting the tripwire go quiet with no explanation.
        //
        // Gated on `visionAttached` because `visionOutput.connection(with:)` answers for
        // whatever session currently owns the output. Asking it after a refused add reported
        // the *other* session's connection as active — which is how a tap that never attached
        // came out as "No frames" (attached, none arriving) instead of "Not running", and sent
        // an evening's debugging at the rear camera.
        if visionAttached {
            noteVisionStillOrientation(capture: Self.stillTurnSource(forClips: forClips, movie: movieOutput.connection(with: .video),
                                                                     photo: photoOutput.connection(with: .video)),
                                       tap: visionOutput.connection(with: .video),
                                       session: (position == .front ? "front camera" : "rear camera") + (forClips ? ", clips" : ", photos"))
        }
        if visionTapEnabled {
            let active = visionAttached && (visionOutput.connection(with: .video)?.isActive ?? false)
            visionTapActive = active
            if active {
                Log.camera.info("Vision tap active (decimation 1/\(Self.visionDecimation, privacy: .public))")
            } else if visionAttached {
                Log.camera.error("Vision tap attached but its connection is INACTIVE — no frames will arrive")
            }
        } else {
            visionTapActive = nil
        }
        resetVisionCounters()
        micDropped = false
        isConfigured = true
        configuredPosition = position
        configuredForClips = forClips
        configuredWithMic = attachMic
        configuredVision = visionTapEnabled
        return true
    }

    // MARK: - Multi-cam configuration

    /// Answers whether it rebuilt the setup; false when the setup was used as it is.
    private func configureMultiCam(forClips: Bool) throws -> Bool {
        #if DEBUG
        if let rebuilt = testHooks.withLock({ $0.multiCamRebuilt }) { return rebuilt }
        #endif
        guard AVCaptureMultiCamSession.isMultiCamSupported else { throw CameraError.unavailable }
        guard Self.multiCamNeedsReconfiguration(isConfigured: mcConfigured,
                                                configuredForClips: mcForClips, wantClips: forClips,
                                                configuredVision: mcConfiguredVision,
                                                wantVision: visionTapEnabled) else {
            // Used as it is: the Vision tap's state is this setup's own. A two-camera setup that shed its tap over its
            // hardware budget, used again after a single camera's photo had the tap working, read that camera's true and
            // cleared the owner's Vision warning (the end look's -1).
            visionTapActive = Self.tapStateOnReuse(wanted: visionTapEnabled, outputInSetup: mcSession.outputs.contains(visionOutput),
                                                   connectionActive: visionOutput.connection(with: .video)?.isActive ?? false)
            return false
        }

        // …and the same in the other direction, or the multi-cam attach is refused instead.
        if visionTapEnabled { releaseVisionOutput(from: session) }

        mcSession.beginConfiguration()
        // Same rule as `configure` (42.H1): stripped means unconfigured until the rebuild
        // completes, so a throw below can never leave the flags claiming a working session.
        mcConfigured = false
        visionTapActive = nil

        mcSession.connections.forEach { mcSession.removeConnection($0) }
        mcSession.inputs.forEach { mcSession.removeInput($0) }
        mcSession.outputs.forEach { mcSession.removeOutput($0) }

        guard let fDev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let fIn = try? AVCaptureDeviceInput(device: fDev), mcSession.canAddInput(fIn),
              let rDev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let rIn = try? AVCaptureDeviceInput(device: rDev), mcSession.canAddInput(rIn)
        else {
            mcSession.commitConfiguration()
            throw CameraError.unavailable
        }
        mcSession.addInputWithNoConnections(fIn)
        mcSession.addInputWithNoConnections(rIn)
        frontDevice = fDev
        rearDevice = rDev

        guard let fPort = fIn.ports(for: .video, sourceDeviceType: fDev.deviceType,
                                    sourceDevicePosition: .front).first,
              let rPort = rIn.ports(for: .video, sourceDeviceType: rDev.deviceType,
                                    sourceDevicePosition: .back).first
        else {
            mcSession.commitConfiguration()
            throw CameraError.unavailable
        }

        do {
            if forClips {
                try connect(frontMovieOutput, to: fPort)
                try connect(rearMovieOutput, to: rPort)
            } else {
                try connect(frontPhotoOutput, to: fPort)
                try connect(rearPhotoOutput, to: rPort)
            }
        } catch {
            mcSession.commitConfiguration()
            throw error
        }

        // The vision tripwire in Both mode (BACKLOG 16 follow-up). A multi-cam session has a
        // hardware cost budget and this is a *third* output, so it may not fit — and an
        // over-budget session drops connections or refuses to run, which would take the Both
        // capture down with it. Trading a shipped capture feature for a tripwire is not the
        // deal, so this attaches, measures, and backs out if it doesn't fit.
        if visionTapEnabled { attachVisionTapToMultiCam(frontPort: fPort) } else { visionTapActive = nil }

        mcSession.commitConfiguration()

        // `isActive` is only meaningful once the configuration is committed — and an attached
        // output whose connection is inactive is the failure mode that looks exactly like a
        // working one from the app's side.
        if visionTapEnabled, visionTapActive == true {
            noteVisionStillOrientation(capture: Self.stillTurnSource(forClips: forClips, movie: frontMovieOutput.connection(with: .video),
                                                                     photo: frontPhotoOutput.connection(with: .video)),
                                       tap: visionOutput.connection(with: .video),
                                       session: forClips ? "both cameras, the front's tap, clips" : "both cameras, the front's tap, photos")
            let live = visionOutput.connection(with: .video)?.isActive ?? false
            visionTapActive = live
            if live {
                Log.camera.info("Vision tap active on the front camera (multi-cam)")
            } else {
                Log.camera.error("Vision tap attached to multi-cam but its connection is INACTIVE")
            }
        }
        resetVisionCounters()
        mcConfigured = true
        mcForClips = forClips
        mcConfiguredVision = visionTapEnabled
        return true
    }

    /// Clears the frame counters **on the queue that owns them**.
    ///
    /// They are written by the sample-buffer delegate on `visionQueue` and were being zeroed
    /// here on `sessionQueue` — two serial queues touching the same memory with nothing ordering
    /// them, under a `nonisolated(unsafe)` that says the synchronisation is handled. It wasn't.
    /// The stakes are low (these drive frame decimation and the fps log line, not any evidence
    /// path), but "low stakes" is not the same as "defined", and under Swift 6 it stops
    /// compiling. Dispatching the reset puts every access on one queue, which is what the
    /// annotation was claiming all along.
    private func resetVisionCounters() {
        visionQueue.async {
            self.visionFirstFrameAt = nil
            self.visionWindowStart = nil
            self.visionProcessed = 0
        }
    }

    /// Whose turn and mirroring the Vision still takes (item 239; item 242's round q, item 241's A5): the event's capture
    /// output's, so that the still shows the view as the event's photo or clip does. A clip session (a new install's
    /// default) has the movie output and no photo output, whose connection was then nil and gave the still no turn.
    nonisolated static func stillTurnSource<Connection>(forClips: Bool, movie: Connection?, photo: Connection?) -> Connection? {
        forClips ? movie : photo
    }

    /// How the tap's stills are turned for the session just configured (item 239): as the event's capture is, from the
    /// capture output's connection (`stillTurnSource`: the photo output's, or in a clip session the movie output's) and
    /// its turn and mirroring, with the tap's own undone; handed to the tap's queue, which reads it. The values and the
    /// turn chosen go to the camera log, under `session` (item 242's round r).
    private func noteVisionStillOrientation(capture: AVCaptureConnection?, tap: AVCaptureConnection?, session: String) {
        let captureAngle = capture?.videoRotationAngle ?? 0, captureMirrored = capture?.isVideoMirrored ?? false
        let tapAngle = tap?.videoRotationAngle ?? 0, tapMirrored = tap?.isVideoMirrored ?? false
        let orientation = Self.stillOrientation(photoAngle: captureAngle, photoMirrored: captureMirrored,
                                                tapAngle: tapAngle, tapMirrored: tapMirrored)
        let note = Self.stillOrientationNote(session: session, captureAngle: captureAngle, captureMirrored: captureMirrored,
                                             tapAngle: tapAngle, tapMirrored: tapMirrored, orientation: orientation)
        Log.camera.info("\(note, privacy: .public)")
        visionQueue.async { self.visionStillOrientation = orientation }
    }

    /// Hands the shared vision output back from whichever session isn't about to use it.
    ///
    /// An `AVCaptureVideoDataOutput` belongs to exactly one session at a time, and
    /// `canAddOutput` just returns **false** while another session still owns it — no error, no
    /// exception, the tap simply never attaches. Each path clears its *own* outputs when it
    /// reconfigures, which is exactly why neither noticed it was still holding the other's:
    /// after a Both-mode session, every single-camera configuration skipped the tap and the
    /// tripwire went quiet with nothing logged. (Found on device 2026-08-26, as "No frames"
    /// on Rear — and it was never rear-specific.)
    private func releaseVisionOutput(from other: AVCaptureSession) {
        guard other.outputs.contains(visionOutput) else { return }
        other.beginConfiguration()
        other.removeOutput(visionOutput)
        other.commitConfiguration()
        // The session that lost the tap is no longer configured WITH it. Left claiming it
        // was, the next warm-up whose shape otherwise matched reused that session unchanged —
        // running with no tap while `visionTapActive` still read true from the other one, and
        // the Vision tripwire was silently dead in Both mode after any single-camera cadence
        // still (item 65, finding 9).
        let flags = Self.configuredVisionAfterRelease(fromMultiCam: other === mcSession,
                                                      single: configuredVision, multiCam: mcConfiguredVision)
        configuredVision = flags.single
        mcConfiguredVision = flags.multiCam
        Log.camera.info("Vision tap released from the previous session")
    }

    /// Pure (unit-tested): the configured-vision bookkeeping after the tap leaves one session
    /// for the other — the side that lost it is cleared, the other side keeps its answer.
    nonisolated static func configuredVisionAfterRelease(fromMultiCam: Bool, single: Bool,
                                                         multiCam: Bool) -> (single: Bool, multiCam: Bool) {
        fromMultiCam ? (single, false) : (false, multiCam)
    }

    /// Pure (unit-tested; BACKLOG 265's group 2, the end look's -1): the Vision tap's state for a setup used as it is,
    /// without a rebuild. nil with the tap off; else whether the tap's output is in this setup and its connection active.
    /// The output belongs to one setup at a time, and its connection answers for whichever setup holds it, so the setup's
    /// own outputs decide: a two-camera setup that shed its tap over its hardware budget reads false even while the
    /// single camera's setup holds the tap and its connection answers active.
    nonisolated static func tapStateOnReuse(wanted: Bool, outputInSetup: Bool, connectionActive: Bool) -> Bool? {
        guard wanted else { return nil }
        return outputInSetup && connectionActive
    }

    /// Whether the multi-cam session has to be rebuilt to satisfy the requested shape.
    ///
    /// The mirror of `needsReconfiguration` for the other session, separate only because
    /// multi-cam has no camera position to match. It exists as its own named rule because the
    /// inline version of it forgot about Vision: a session configured with the tripwire off was
    /// reused when the tripwire was later turned on, as long as capture mode had not changed,
    /// and the tap never attached. Found by external review the same day the tap was added.
    nonisolated static func multiCamNeedsReconfiguration(isConfigured: Bool,
                                                         configuredForClips: Bool, wantClips: Bool,
                                                         configuredVision: Bool, wantVision: Bool) -> Bool {
        guard isConfigured else { return true }
        if configuredForClips != wantClips { return true }
        if configuredVision != wantVision { return true }
        return false
    }

    /// Ceiling for `AVCaptureMultiCamSession.hardwareCost`. Apple's contract: above 1.0 the
    /// session cannot run the requested configuration.
    nonisolated static let multiCamHardwareCostCeiling: Float = 1.0

    /// Whether a measured multi-cam hardware cost leaves room for the vision tap.
    ///
    /// Pure so the *direction* of the decision is pinned by a test: over budget means drop the
    /// tripwire and keep the capture, never the reverse. Capture is the product; the tripwire
    /// is one of several ways to start one.
    nonisolated static func visionTapFitsMultiCam(hardwareCost: Float) -> Bool {
        hardwareCost <= multiCamHardwareCostCeiling
    }

    /// Attaches the frame tap to the **front** camera of the multi-cam session — one camera is
    /// enough for a tripwire, and the front is the one this app already treats as primary
    /// (it's the capture the screen flash lights). Must be called inside a configuration block.
    private func attachVisionTapToMultiCam(frontPort: AVCaptureInput.Port) {
        visionTapActive = false
        visionOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        visionOutput.alwaysDiscardsLateVideoFrames = true
        visionOutput.setSampleBufferDelegate(self, queue: visionQueue)

        guard mcSession.canAddOutput(visionOutput) else {
            Log.camera.error("Vision tap: multi-cam refused the output")
            return
        }
        mcSession.addOutputWithNoConnections(visionOutput)
        let conn = AVCaptureConnection(inputPorts: [frontPort], output: visionOutput)
        guard mcSession.canAddConnection(conn) else {
            mcSession.removeOutput(visionOutput)
            Log.camera.error("Vision tap: multi-cam refused the connection")
            return
        }
        mcSession.addConnection(conn)

        let cost = mcSession.hardwareCost
        guard Self.visionTapFitsMultiCam(hardwareCost: cost) else {
            mcSession.removeConnection(conn)
            mcSession.removeOutput(visionOutput)
            Log.camera.error("Vision tap removed: multi-cam hardware cost \(cost, privacy: .public) exceeds budget — keeping the Both capture")
            return
        }
        Log.camera.info("Vision tap fits multi-cam (hardware cost \(cost, privacy: .public))")
        visionTapActive = true
    }

    private func connect(_ output: AVCaptureOutput, to port: AVCaptureInput.Port) throws {
        guard mcSession.canAddOutput(output) else { throw CameraError.unavailable }
        mcSession.addOutputWithNoConnections(output)
        let conn = AVCaptureConnection(inputPorts: [port], output: output)
        guard mcSession.canAddConnection(conn) else { throw CameraError.unavailable }
        mcSession.addConnection(conn)
    }

    // MARK: - Single-camera capture

    /// A still from the active single camera. `hardwareFlash` fires the LED
    /// (rear only; front is lit by the app's screen flash).
    nonisolated func captureStill(hardwareFlash: Bool) async throws -> (data: Data, lens: CameraChoice) {
        try await capturePhoto(slot: .single, flash: hardwareFlash)
    }

    /// Begins a clip on the single-camera movie output, and answers the lens of its file once Apple's start was made for
    /// it, or nil when none was (`EvidenceCamera.beginClip`).
    nonisolated func beginClip(torch: Bool) async -> CameraChoice? {
        guard let epoch = admittedEpoch() else { return nil }
        return await withCheckedContinuation { (cont: CheckedContinuation<CameraChoice?, Never>) in
            sessionQueue.async {
                self.startedClipSlots = []
                guard self.owns(epoch), !self.movieOutput.isRecording else {
                    cont.resume(returning: nil)
                    return
                }
                self.clipInterrupted = false
                self.clipRecordingEnded = false
                self.clipInterruptionReasonValue = nil
                self.discardParkedClip(.single)
                // The guard (BACKLOG 265's group 2, item 259; ADR 0111), before the torch, the file and the start: a clip's
                // start raises, ending the app, on an output that cannot record now. Nothing starts on a stopped session
                // either (R3.1); the pipeline then fails the clip at once.
                if let refusal = CaptureGuard.refusal(self.guardFacts(slot: .single, photo: false), photo: nil) {
                    self.refuse(refusal, slot: .single)
                    cont.resume(returning: nil)
                    return
                }
                guard let destination = Self.pendingMovieDestinations(outputs: 1)?.first else {
                    cont.resume(returning: nil)
                    return
                }
                // Lit only once there is somewhere to record (item 108, F8): lit before, a refused
                // clip left the torch on, recording nothing, until the clip's end turned it off.
                if torch { self.setTorch(true, device: self.videoDevice); self.noteTorchLit(.single) }
                let url = destination.url
                let lens = self.lens(of: .single)
                self.movieOutput.maxRecordedFileSize = destination.limit
                self.registerFile(url, camera: lens)
                self.movieExpectedURLs[.single] = url
                self.startRecording(slot: .single, to: url)
                self.startedClipSlots = [.single]
                cont.resume(returning: lens)
            }
        }
    }

    /// The pending store's admission budget, read without reserving anything (item 112), so the
    /// pipeline can refuse a clip before the camera starts or any light comes on.
    nonisolated func hasRoomForClips(outputs: Int) async -> Bool {
        Self.pendingMovieDestinations(outputs: outputs) != nil
    }

    /// Stops the single-camera clip and returns its file URL.
    nonisolated func endClip() async throws -> URL {
        defer { sessionQueue.async { self.setTorch(false, device: self.videoDevice) } }
        return try await endRecording(slot: .single)
    }

    // MARK: - Multi-cam capture (both cameras at once)

    /// Captures a still from front AND rear simultaneously.
    nonisolated func captureBothStills(rearHardwareFlash: Bool) async throws -> (front: Data?, rear: Data?) {
        async let front = capturePhoto(slot: .front, flash: false)
        async let rear = capturePhoto(slot: .rear, flash: rearHardwareFlash)
        let f = try? await front
        let r = try? await rear
        return (f?.data, r?.data)
    }

    /// Each completed photo leaves its sibling's wait immediately, with its physical lens.
    nonisolated func captureBothStills(rearHardwareFlash: Bool,
                                       onFinalized: @escaping @Sendable (Data, CameraChoice) async -> Void) async -> (front: Data?, rear: Data?) {
        async let front = finalizePhoto(slot: .front, flash: false, onFinalized: onFinalized)
        async let rear = finalizePhoto(slot: .rear, flash: rearHardwareFlash, onFinalized: onFinalized)
        return await (front, rear)
    }

    nonisolated private func finalizePhoto(slot: Slot, flash: Bool,
                                           onFinalized: @escaping @Sendable (Data, CameraChoice) async -> Void) async -> Data? {
        guard let shot = try? await capturePhoto(slot: slot, flash: flash) else { return nil }
        await onFinalized(shot.data, shot.lens)
        return shot.data
    }

    /// Begins a clip on BOTH cameras at once, and answers the lenses whose start Apple's call was made for
    /// (`EvidenceCamera.beginBothClips`).
    nonisolated func beginBothClips(rearTorch: Bool) async -> Set<CameraChoice> {
        guard let epoch = admittedEpoch() else { return [] }
        return await withCheckedContinuation { (cont: CheckedContinuation<Set<CameraChoice>, Never>) in
            sessionQueue.async {
                self.startedClipSlots = []
                guard self.owns(epoch) else { cont.resume(returning: []); return }
                self.clipInterrupted = false
                self.clipRecordingEnded = false
                self.clipInterruptionReasonValue = nil
                self.discardParkedClip(.front)
                self.discardParkedClip(.rear)
                guard !self.frontMovieOutput.isRecording, !self.rearMovieOutput.isRecording,
                      let destinations = Self.pendingMovieDestinations(outputs: 2) else { cont.resume(returning: []); return }
                // The guard for each output, as beginClip's (item 259): a refused output starts nothing, its sibling still
                // starts, and the rear's torch is lit only for a rear clip that will start (item 108, F8).
                let able = [Slot.front, .rear].filter { slot in
                    guard let refusal = CaptureGuard.refusal(self.guardFacts(slot: slot, photo: false), photo: nil) else { return true }
                    self.refuse(refusal, slot: slot)
                    return false
                }
                if rearTorch, able.contains(.rear) { self.setTorch(true, device: self.rearDevice); self.noteTorchLit(.rear) }
                var started: Set<CameraChoice> = []
                for (index, slot) in [Slot.front, .rear].enumerated() where able.contains(slot) {
                    let lens = self.lens(of: slot)
                    self.movieOutput(for: slot).maxRecordedFileSize = destinations[index].limit
                    self.registerFile(destinations[index].url, camera: lens)
                    self.movieExpectedURLs[slot] = destinations[index].url
                    self.startRecording(slot: slot, to: destinations[index].url)
                    self.startedClipSlots.insert(slot)
                    started.insert(lens)
                }
                cont.resume(returning: started)
            }
        }
    }

    /// Stops both clips and returns their URLs.
    nonisolated func endBothClips() async throws -> (front: URL?, rear: URL?) {
        async let front = endRecording(slot: .front)
        async let rear = endRecording(slot: .rear)
        let f = try? await front
        let r = try? await rear
        sessionQueue.async { self.setTorch(false, device: self.rearDevice) }
        return (f, r)
    }

    /// Stop both outputs concurrently, publishing each exact file as soon as its delegate
    /// answers. The other lens may still be stalled; the pipeline can already preserve this one.
    nonisolated func endBothClips(onFinalized: @escaping @Sendable (URL, CameraChoice) async -> Void) async -> (front: URL?, rear: URL?) {
        async let front = finalize(slot: .front, camera: .front, onFinalized: onFinalized)
        async let rear = finalize(slot: .rear, camera: .rear, onFinalized: onFinalized)
        let result = await (front, rear)
        sessionQueue.async { self.setTorch(false, device: self.rearDevice) }
        return result
    }

    nonisolated private func finalize(slot: Slot, camera: CameraChoice,
                                      onFinalized: @escaping @Sendable (URL, CameraChoice) async -> Void) async -> URL? {
        guard let url = try? await endRecording(slot: slot) else { return nil }
        await onFinalized(url, camera)
        return url
    }

    // MARK: - Capture primitives

    /// The capture outputs: the single camera's, and the two-camera setup's front and rear.
    enum Slot: Hashable, Sendable { case single, front, rear }

    /// The lens of a slot's output: the single camera's as it was last configured, or the slot's own.
    private func lens(of slot: Slot) -> CameraChoice {
        switch slot {
        case .single: return configuredPosition == .back ? .rear : .front
        case .front:  return .front
        case .rear:   return .rear
        }
    }

    /// Apple's photo call for `slot`, or a test's stand-in for it (`TestHooks.submitPhoto`).
    private func submit(_ settings: AVCapturePhotoSettings, slot: Slot) {
        #if DEBUG
        if let standIn = testHooks.withLock({ $0.submitPhoto }) {
            standIn(slot, CaptureGuard.PhotoRequest(quality: settings.photoQualityPrioritization, flash: settings.flashMode,
                                                    withoutShutterSound: settings.isShutterSoundSuppressionEnabled),
                    settings.uniqueID)
            return
        }
        #endif
        photoOutput(for: slot).capturePhoto(with: settings, delegate: self)
    }

    /// Apple's start of a recording on `slot`'s output, or a test's stand-in for it (`TestHooks.startRecording`).
    private func startRecording(slot: Slot, to url: URL) {
        #if DEBUG
        if let standIn = testHooks.withLock({ $0.startRecording }) { standIn(slot, url); return }
        #endif
        movieOutput(for: slot).startRecording(to: url, recordingDelegate: self)
    }

    /// The guard's facts about `slot`'s photo output (`photo`) or movie output, gathered on the camera's queue (BACKLOG
    /// 265's group 2, item 259), or a test's, set at the call (`TestHooks.facts`).
    private func guardFacts(slot: Slot, photo: Bool) -> CaptureGuard.Facts {
        let owner: AVCaptureSession = slot == .single ? session : mcSession
        let output: AVCaptureOutput = photo ? photoOutput(for: slot) : movieOutput(for: slot)
        let connection = output.connection(with: .video)
        var facts = CaptureGuard.Facts(running: runs(owner), interrupted: owner.isInterrupted,
                                       outputInSession: owner.outputs.contains(output),
                                       connectionPresent: connection != nil,
                                       connectionEnabled: connection?.isEnabled == true,
                                       connectionActive: connection?.isActive == true)
        if photo {
            let photoOutput = photoOutput(for: slot)
            facts.jpegAvailable = photoOutput.availablePhotoCodecTypes.contains(.jpeg)
            facts.maximumQuality = photoOutput.maxPhotoQualityPrioritization
            facts.supportedFlashModes = Set(photoOutput.supportedFlashModes)
            facts.shutterSoundSuppressible = photoOutput.isShutterSoundSuppressionSupported
        }
        #if DEBUG
        if let rewrite = testHooks.withLock({ $0.facts }) { facts = rewrite(slot, facts) }
        #endif
        return facts
    }

    /// An output the guard refused: its reason goes to the log, and to a test (`TestHooks.refusals`).
    private func refuse(_ refusal: CaptureGuard.Refusal, slot: Slot) {
        Log.camera.error("Capture refused on the \(String(describing: slot), privacy: .public) output: \(refusal.rawValue, privacy: .public)")
        #if DEBUG
        testHooks.withLock { $0.refusals.append((slot, refusal)) }
        #endif
    }

    /// Tells a test the torch was lit for `slot`'s clip (`TestHooks.torchLit`).
    private func noteTorchLit(_ slot: Slot) {
        #if DEBUG
        testHooks.withLock { $0.torchLit }?(slot)
        #endif
    }

    private func photoOutput(for slot: Slot) -> AVCapturePhotoOutput {
        switch slot {
        case .single: return photoOutput
        case .front:  return frontPhotoOutput
        case .rear:   return rearPhotoOutput
        }
    }

    private func movieOutput(for slot: Slot) -> AVCaptureMovieFileOutput {
        switch slot {
        case .single: return movieOutput
        case .front:  return frontMovieOutput
        case .rear:   return rearMovieOutput
        }
    }

    private func capturePhoto(slot: Slot, flash: Bool) async throws -> (data: Data, lens: CameraChoice) {
        guard let epoch = admittedEpoch() else { throw CameraError.timedOut }
        return try await withCheckedThrowingContinuation { cont in
            sessionQueue.async {
                guard self.owns(epoch) else { cont.resume(throwing: CameraError.timedOut); return }
                // The guard (BACKLOG 265's group 2, item 259; ADR 0111), before anything else is done for the request:
                // Apple's photo call raises, ending the app, when the output cannot take the request at this moment. A
                // stopped session is refused here too (review 3, R3.1), on the queue where the disarm's stop and this
                // request are ordered.
                let facts = self.guardFacts(slot: slot, photo: true)
                let request = CaptureGuard.photoRequest(wantFlash: flash, facts: facts)
                if let refusal = CaptureGuard.refusal(facts, photo: request) {
                    self.refuse(refusal, slot: slot)
                    cont.resume(throwing: CameraError.refused(refusal))
                    return
                }
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                settings.photoQualityPrioritization = request.quality
                settings.flashMode = request.flash
                if request.withoutShutterSound { settings.isShutterSoundSuppressionEnabled = true }
                // The lens is bound to the request here, as it is submitted (BACKLOG 265's group 2).
                self.photoConts[settings.uniqueID] = PhotoWaiter(cont: cont, lens: self.lens(of: slot))
                self.submit(settings, slot: slot)
                // The pipeline's independent clock bounds its caller. Retain this unique-ID
                // waiter for late evidence; quarantine prevents new work until it drains.

            }
        }
    }

    /// Stops this exact recording and preserves its callback/file ownership. The pipeline
    /// independently bounds the waiting response. A stalled delegate quarantines the camera;
    /// retaining at most the active slots prevents late footage being handed to another event.
    private func endRecording(slot: Slot) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            sessionQueue.async {
                // Only an output this attempt started has anything to stop or collect (BACKLOG 265's group 2, finding 3).
                guard self.startedClipSlots.remove(slot) != nil else {
                    cont.resume(throwing: CameraError.captureFailed)
                    return
                }
                // An interruption may have already finalized this clip before we
                // asked it to stop — return that salvaged partial rather than failing.
                if let finalized = self.movieFinalizedURLs.removeValue(forKey: slot) {
                    cont.resume(returning: finalized)
                    return
                }
                let output = self.movieOutput(for: slot)
                // A recording the session stop already ended — a disarm's `shutDown()` racing
                // the pipeline's stop — reads `isRecording == false` with its delegate callback
                // still on the way. Failing it here lost the usable partial clip: the callback
                // then parked the file for the next clip to discard, and the record said the
                // camera failed (item 65, finding 12). Keep its callback; the pipeline bounds the caller.
                guard Self.shouldAwaitRecording(isRecording: output.isRecording,
                                                callbackPending: self.movieExpectedURLs[slot] != nil) else {
                    cont.resume(throwing: CameraError.captureFailed)
                    return
                }
                // One stop per recording (34.H10): a second concurrent wait on this slot
                // would OVERWRITE the first continuation — the first
                // caller then never resumes, and the trigger pipeline that awaits it wedges
                // with `isHandlingTrigger` stuck, detection dead until disarm. Refuse the
                // newcomer instead; the recording still belongs to whoever is stopping it.
                guard self.movieConts[slot] == nil else {
                    cont.resume(throwing: CameraError.captureFailed)
                    return
                }
                self.movieConts[slot] = cont
                if output.isRecording { output.stopRecording() }   // else the session stop did; the delegate is on its way
                // The pipeline owns the independent deadline. Keep this file's waiter after
                // expiry: quarantine refuses another recording until the delegate drains.
                // A callback that never arrives leaves one bounded waiter, not a live trigger.

            }
        }
    }

    /// A stopped recording may still owe its final delegate callback. Wait for that exact
    /// file; only fail immediately when nothing was started. The pipeline bounds the caller.
    nonisolated static func shouldAwaitRecording(isRecording: Bool, callbackPending: Bool) -> Bool {
        isRecording || callbackPending
    }

    /// Retire an unclaimed slot association without destroying the bytes. New recordings
    /// have unique URLs; an unclaimed file can never be mistaken for their output.
    private func discardParkedClip(_ slot: Slot) {
        if let parked = movieFinalizedURLs.removeValue(forKey: slot) {
            // Preserve unclaimed bytes; never delete footage merely to reuse a capture slot.
            Log.camera.error("Retained unclaimed clip: \(parked.lastPathComponent, privacy: .private)")
        }
    }

    // MARK: - Torch

    private func setTorch(_ on: Bool, device: AVCaptureDevice?) {
        guard let device, device.hasTorch,
              (try? device.lockForConfiguration()) != nil else { return }
        device.torchMode = on ? .on : .off
        device.unlockForConfiguration()
    }

    /// Admission budget for retained, not-yet-attached movies. Refuse unreadable or linked
    /// entries instead of deleting evidence to make room. Separate from the event-log budget.
    nonisolated static func pendingMovieAllowance(in root: URL, outputs: Int = 1) -> Int64? {
        let fm = FileManager.default
        guard outputs > 0, outputs <= 2,
              let rootAttributes = try? fm.attributesOfItem(atPath: root.path),
              rootAttributes[.type] as? FileAttributeType == .typeDirectory,
              let files = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil),
              files.count + outputs <= 1_200 else { return nil }
        var remaining = EventStore.maxMediaBytes
        for file in files {
            guard let attrs = try? fm.attributesOfItem(atPath: file.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  (attrs[.referenceCount] as? NSNumber)?.intValue == 1,
                  let size = (attrs[.size] as? NSNumber)?.int64Value,
                  size >= 0, size < remaining else { return nil }
            remaining -= size
        }
        let limit = remaining / Int64(outputs)
        return limit > 0 ? limit : nil
    }

    /// Reserve all requested output slots from one snapshot before either recording starts.
    nonisolated static func pendingMovieDestinations(in root: URL, outputs: Int) -> [(url: URL, limit: Int64)]? {
        guard let limit = pendingMovieAllowance(in: root, outputs: outputs) else { return nil }
        return (0..<outputs).map { _ in (root.appendingPathComponent(UUID().uuidString + ".mov"), limit) }
    }

    /// Where recordings wait until the event log takes them: the log moves each clip out as it
    /// attaches it.
    nonisolated static var pendingClipsFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PendingCameraEvidence", isDirectory: true)
    }

    private static func pendingMovieDestinations(outputs: Int) -> [(url: URL, limit: Int64)]? {
        let root = pendingClipsFolder
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        } catch { return nil }
        guard let destinations = pendingMovieDestinations(in: root, outputs: outputs) else {
            Log.camera.error("Pending camera evidence storage is full or unreadable; retaining existing files")
            return nil
        }
        return destinations
    }

    /// Removes recordings no event took from `pendingClipsFolder` once they are `age` old (item
    /// 108, F8), except the clips named in `keeping`. The event log moves every clip it attaches
    /// out of that folder at once; the one other path that reads it is a save iOS refused (1.8.2's
    /// step 63), whose clip waits there, named by its attachment intent, for the next launch.
    /// Any other clip still there after a month is one no path will ever attach: a recording whose
    /// response ended without it, or whose app was ended mid-recording. Kept, they counted against
    /// the folder's admission budget (`pendingMovieAllowance`), and enough of them refused every
    /// new clip. Only this class's own `<UUID>.mov` files are touched. `root` and `now` are for tests.
    nonisolated static func sweepOrphanedPendingClips(in root: URL? = nil, olderThan age: TimeInterval = 30 * 86_400,
                                                      now: Date = Date(), keeping: Set<String> = []) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: root ?? pendingClipsFolder,
                                                                      includingPropertiesForKeys: keys,
                                                                      options: [.skipsHiddenFiles]) else { return }
        let cutoff = now.addingTimeInterval(-age)
        for url in urls where url.pathExtension == "mov"
            && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
            && !keeping.contains(url.lastPathComponent) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true, let modified = values?.contentModificationDate,
                  modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// The launch's sweep of `pendingClipsFolder`, run off the main thread (BACKLOG 180's A3). It keeps every clip an
    /// attachment intent names: a save iOS refused leaves its clip waiting there for the next unlocked launch, and a
    /// month without one used to cost the incident its recording. While the intents cannot all be read (they are sealed
    /// while the phone is locked, as in a launch in the background), it cannot tell which clips are waiting, and removes
    /// nothing; a later launch with the phone unlocked sweeps.
    /// `storeFolder` is the event store's folder, whose attachment notes name the clips to keep, handed in by the launch,
    /// which reads it on the main thread (BACKLOG 265); `root` is where the clips wait, the camera's own folder unless a
    /// test names another. The two are different folders, and the mix-up that loses evidence is the camera's folder
    /// handed in as `storeFolder`: no notes are there, so the sweep would keep no clip and remove every month-old one
    /// waiting, those a refused save left included.
    nonisolated static func sweepPendingClipsAtLaunch(storeFolder: URL, in root: URL? = nil, now: Date = Date()) {
        guard let waiting = EventStore.waitingClipNamesClaimedByIntents(in: storeFolder) else { return }
        sweepOrphanedPendingClips(in: root, now: now, keeping: waiting)
    }

    /// Sweeps legacy temporary movies created before protected pending evidence storage.
    /// Current recordings live in PendingCameraEvidence and are never swept by age here.
    ///
    /// iOS does purge `tmp/` under storage pressure, but that is exactly the moment it is least
    /// able to help, so sweep at launch too. Only our own `<UUID>.mov` files are touched, and
    /// only once they're old enough that no in-flight recording can own them.
    nonisolated static func sweepOrphanedClips(olderThan age: TimeInterval = 86_400) {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        guard let names = try? fm.contentsOfDirectory(at: tmp,
                                                      includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles]) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for url in names where url.pathExtension.lowercased() == "mov" {
            // Only files this class named — a UUID basename. The doc comment always claimed
            // this; the code deleted every old .mov in tmp (34 review P3).
            guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil else { continue }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let modified, modified < cutoff else { continue }
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - Thumbnails

    /// A JPEG thumbnail at most `maxDimension` pixels on its longer side, orientation applied.
    /// Decoded through `BoundedImageDecoder` (item 105, F-10): an image over its pixel cap gets
    /// no thumbnail and is never decoded at full size.
    static func thumbnail(from imageData: Data, maxDimension: CGFloat = 200) -> Data? {
        guard let image = BoundedImageDecoder.image(from: imageData, maxPixelSize: Int(maxDimension)) else { return nil }
        return image.jpegData(compressionQuality: 0.4)
    }

    /// A clip's thumbnail: its frame most likely to show something, chosen by what changed in it, or else its frame
    /// about 1 s in, where exposure and the light have settled (BACKLOG 154, 1.8.2's step 35;
    /// `CameraController+ClipThumbnail.swift`); none once AVFoundation runs out of time (codex-14). `duration` is the
    /// clip's measured length when the caller has it, which spares a read of it.
    static func videoThumbnail(from url: URL, duration: Double? = nil, maxDimension: CGFloat = 200) -> Data? {
        clipThumbnailImage(of: url, duration: duration, maxDimension: maxDimension)
            .flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.5) }
    }
}

// MARK: - AVCapturePhotoCaptureDelegate

extension CameraController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput,
                                 didFinishProcessingPhoto photo: AVCapturePhoto,
                                 error: Error?) {
        photoProcessed(id: photo.resolvedSettings.uniqueID, data: photo.fileDataRepresentation(), error: error)
    }

    /// Apple's processing callback for the photo `id`, as the delegate hands it over: on the camera's queue, the photo's
    /// waiter, if it still waits, gets the photo or the error.
    nonisolated func photoProcessed(id: Int64, data: Data?, error: Error?) {
        sessionQueue.async {
            guard let waiter = self.photoConts.removeValue(forKey: id) else { return }
            if let error { waiter.cont.resume(throwing: error) }
            else if let data { waiter.cont.resume(returning: (data, waiter.lens)) }
            else { waiter.cont.resume(throwing: CameraError.captureFailed) }
        }
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput,
                                 didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                                 error: Error?) {
        photoCaptureFinished(id: resolvedSettings.uniqueID, error: error)
    }

    /// Apple's last callback for the photo `id` (BACKLOG 265's group 2, glm-5.3-1): it comes after the processing
    /// callback, and both reach the camera's queue in that order, so a photo still waiting here got no processing: it
    /// fails, as a failed capture, instead of waiting for an answer that will not come.
    nonisolated func photoCaptureFinished(id: Int64, error: Error?) {
        sessionQueue.async {
            guard let waiter = self.photoConts.removeValue(forKey: id) else { return }
            waiter.cont.resume(throwing: CameraError.captureFailed)
        }
    }
}

// MARK: - AVCaptureFileOutputRecordingDelegate

extension CameraController: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(_ output: AVCaptureFileOutput,
                                didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection],
                                error: Error?) {
        let slot: Slot = output === frontMovieOutput ? .front
                       : output === rearMovieOutput  ? .rear : .single
        recordingDidFinish(slot: slot, at: outputFileURL, error: error)
    }

    /// Apple's movie finish callback for `slot`'s recording to `outputFileURL`, as the delegate hands it over.
    nonisolated func recordingDidFinish(slot: Slot, at outputFileURL: URL, error: Error?) {
        let failure = error
        let delivery = ownershipLock.withLock { () -> ((@Sendable (URL, CameraChoice) -> Void)?, CameraChoice?) in
            recordingCompletions[outputFileURL] = Self.recordingSucceeded(error: error)
            return (fileHandlers.removeValue(forKey: outputFileURL), fileCameras.removeValue(forKey: outputFileURL))
        }
        // Publish only to the owner captured before startRecording, even if stopRunning or
        // another camera call has wedged the session queue. The finished file is immutable.
        if let handler = delivery.0, let lens = delivery.1, FileManager.default.fileExists(atPath: outputFileURL.path) {
            handler(outputFileURL, lens)
        }
        sessionQueue.async { self.recordingFinished(slot: slot, at: outputFileURL, failure: failure) }
    }

    /// The delegate's part on `sessionQueue`, once a recording has finished.
    nonisolated private func recordingFinished(slot: Slot, at outputFileURL: URL, failure: Error?) {
        // Only this slot's CURRENT recording may resume anything. A callback for a file the
        // slot is no longer recording to is a straggler from a recording that already timed
        // out; its own capture has been failed already, and letting it through would hand
        // its footage to whatever event is waiting now.
        guard movieExpectedURLs[slot] == outputFileURL else {
            Log.camera.error("Retained an unmatched clip callback; it cannot join another event")
            return
        }
        movieExpectedURLs[slot] = nil
        // Return existing bytes for inspection, not as a claim that recording succeeded.
        // The pipeline measures playability/duration and consults this URL's delegate outcome.
        let usableURL = FileManager.default.fileExists(atPath: outputFileURL.path) ? outputFileURL : nil
        if let cont = movieConts.removeValue(forKey: slot) {
            if let usableURL { cont.resume(returning: usableURL) }
            else if let failure { cont.resume(throwing: failure) }
            else { cont.resume(throwing: CameraError.captureFailed) }
        } else {
            // No one is waiting yet: an interruption, or iOS itself (the clip's size limit, a full
            // disk, a session error), finished this recording before endRecording ran. Stash a file it
            // left so the pending stop returns it, and say the recording has stopped, file or none
            // (BACKLOG 180's A1 and codex-3).
            if let usableURL { movieFinalizedURLs[slot] = usableURL }
            clipRecordingEnded = true
        }
    }

    #if DEBUG
    /// Test-only (BACKLOG 180's codex-3): the single slot's recording, expected at `url`, finishes before its stop, as
    /// the delegate reports it, with or without a file there.
    nonisolated func finishRecordingBeforeItsStopForTesting(at url: URL, failure: Error?) {
        sessionQueue.sync {
            movieExpectedURLs[.single] = url
            recordingFinished(slot: .single, at: url, failure: failure)
        }
    }

    /// Test-only (BACKLOG 276's neon-1): the two flags the engine reads, written on the camera's queue as a setup's
    /// commit writes them.
    nonisolated func writeFlagsOnTheQueueForTesting(visionTapActive tap: Bool?, micUnavailableForClips mic: Bool) {
        sessionQueue.sync {
            visionTapActive = tap
            micUnavailableForClips = mic
        }
    }

    /// Test-only (BACKLOG 265's group 2): a finished file left waiting on `slot` for its stop, as an interruption leaves
    /// one.
    nonisolated func parkClipForTesting(_ url: URL, slot: Slot) {
        sessionQueue.sync { movieFinalizedURLs[slot] = url }
    }

    /// Test-only (BACKLOG 265's group 2): the photos waiting for Apple's answer, the slots waiting for a recording's
    /// finish, the files registered for a finished-clip handler, and the slots whose clip's end waits for its recording's
    /// finish (the end look's -16).
    nonisolated func waitersForTesting() -> (photos: Int, movies: Set<Slot>, files: Int, stops: Set<Slot>) {
        let queued = sessionQueue.sync { (photoConts.count, Set(movieExpectedURLs.keys), Set(movieConts.keys)) }
        return (queued.0, queued.1, ownershipLock.withLock { fileCameras.count }, queued.2)
    }
    #endif
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate (vision tripwire tap)

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                                   from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        processVisionFrame(pb)
    }

    #if DEBUG
    /// Test-only (item 239): one frame of the tap, on the tap's own queue, as the camera hands it over.
    nonisolated func processVisionFrameForTesting(_ pixelBuffer: CVPixelBuffer) {
        visionQueue.sync { processVisionFrame(pixelBuffer) }
    }
    #endif

    /// A colour JPEG of `pixelBuffer`, turned by `orientation`, at most `maxDimension` pixels on its long side (item
    /// 239): the still of Vision's reference. nil when it cannot be made.
    nonisolated static func referenceStillJPEG(from pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation,
                                               maxDimension: CGFloat = 640) -> Data? {
        let turned = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
        let longSide = max(turned.extent.width, turned.extent.height)
        guard longSide > 0 else { return nil }
        let scale = min(1, maxDimension / longSide)
        let scaled = turned.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let placed = scaled.transformed(by: CGAffineTransform(translationX: -scaled.extent.origin.x, y: -scaled.extent.origin.y))
        let colours = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        return stillContext.jpegRepresentation(of: placed, colorSpace: colours, options: [quality: 0.7])
    }

    /// The context the stills are drawn in, made once: CoreImage's contexts are safe to share between threads.
    private static let stillContext = CIContext(options: [.cacheIntermediates: false])

    /// The orientation that shows a frame of the tap as the event's capture shows its view (item 239): the capture
    /// connection's turn and mirroring, with the tap's own undone. A connection mirrors after it turns, so a mirrored tap
    /// reverses the turn that undoes it (item 242's round r, gpt6-astra-q1: with the tap mirrored and a quarter turn from
    /// the capture, the still came out upside down). `photoAngle` and `photoMirrored` are the capture connection's: the
    /// photo output's, or in a clip session the movie output's (`stillTurnSource`).
    nonisolated static func stillOrientation(photoAngle: CGFloat, photoMirrored: Bool,
                                             tapAngle: CGFloat, tapMirrored: Bool) -> CGImagePropertyOrientation {
        let difference = Int((photoAngle - tapAngle).rounded())
        let turn = (((tapMirrored ? -difference : difference) % 360) + 360) % 360
        switch (turn, photoMirrored != tapMirrored) {
        case (90, false): return .right
        case (180, false): return .down
        case (270, false): return .left
        case (90, true): return .leftMirrored
        case (180, true): return .downMirrored
        case (270, true): return .rightMirrored
        case (_, true): return .upMirrored
        default: return .up
        }
    }

    /// The camera log's line for a still's turn (item 242's round r, gpt6-astra-q1): the session, both connections' turn
    /// and mirroring, and the orientation chosen (its EXIF number), so that a phone's Console shows which case it is in.
    /// The app sets no connection's turn or mirroring: iOS's defaults decide them.
    nonisolated static func stillOrientationNote(session: String, captureAngle: CGFloat, captureMirrored: Bool,
                                                 tapAngle: CGFloat, tapMirrored: Bool,
                                                 orientation: CGImagePropertyOrientation) -> String {
        func connection(_ angle: CGFloat, _ mirrored: Bool) -> String { "\(Int(angle.rounded()))°" + (mirrored ? " mirrored" : "") }
        return "Vision still (\(session)): the capture's connection \(connection(captureAngle, captureMirrored)), "
            + "the tap's \(connection(tapAngle, tapMirrored)); the still turned by orientation \(orientation.rawValue)"
    }

    /// One frame of the tap, on `visionQueue`: every `visionDecimation`th is reduced to the detector's grid and handed
    /// to the main actor.
    nonisolated private func processVisionFrame(_ pb: CVPixelBuffer) {
        visionFrameCounter &+= 1
        guard visionFrameCounter % Self.visionDecimation == 0 else { return }
        let handedOver = ProcessInfo.processInfo.systemUptime   // the clock Vision's outages are timed on (full-191)
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) else { return }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0)
        let h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var frame = VisionDetector.downsample(plane: UnsafeBufferPointer(start: ptr, count: bpr * h),
                                              width: w, height: h, bytesPerRow: bpr)
        frame.takenAt = handedOver
        let now = Date()
        if visionFirstFrameAt == nil {
            visionFirstFrameAt = now
            visionWindowStart = now
            Log.camera.info("Vision tap: first frame, source \(w, privacy: .public)x\(h, privacy: .public)")
        }
        visionProcessed &+= 1
        // A rate line every ~30s, measured over **that window** rather than since the first
        // frame. A cumulative average is permanently dragged down by the session's ramp-up —
        // on 2026-08-25 it read 1.27 fps while the tap was in fact delivering exactly 2.00,
        // which is the kind of number that gets a healthy feature investigated.
        if visionProcessed % 60 == 0, let windowStart = visionWindowStart {
            let fps = 60 / max(now.timeIntervalSince(windowStart), 0.001)
            visionWindowStart = now
            Log.camera.info("Vision tap: \(self.visionProcessed, privacy: .public) frames, \(fps, format: .fixed(precision: 2), privacy: .public) fps")
        }
        // The still Vision asked for, of this frame, handed over with it in one step (item 239): made only when asked
        // for, once for each time.
        let wanted = visionStillWanted
        visionStillWanted = nil
        let still = wanted.flatMap { number in
            Self.referenceStillJPEG(from: pb, orientation: visionStillOrientation).map {
                VisionStill(generation: number, jpeg: $0, takenAt: now)
            }
        }
        if wanted != nil, still == nil { Log.camera.error("Vision tap: the still of the reference could not be made") }
        Task { @MainActor [frame] in self.onVisionFrame?(frame, still) }
    }
}
