//
//  Item65RegressionTests.swift
//  MalinoisTests
//
//  Regression tests for the 1.3 (36) respin (BACKLOG 65): each pins a finding of the 2026-09-04
//  code review as a behavior the engine must have. Written before the fixes — red at that
//  commit — and each fix turns its own test green. Driven through the characterization
//  harness (EngineHarness.swift): the real engine, the real store on a throwaway root, the
//  fake camera, and, new here, a fake tripwire, so the Sound monitor's start/stop can be
//  observed on a simulator that has no microphone to ask for.
//

import XCTest
@testable import Malinois

/// A tripwire that records what the engine does to it. `isWatching` is finding 1's question:
/// is the monitor running again after the engine paused it for a clip?
@MainActor
final class FakeSensorMonitor: SensorMonitor {
    let type: SensorType
    var isEnabled = true
    var sensitivity: Sensitivity = .high
    var onTrip: ((SensorType) -> Void)?
    private(set) var isWatching = false
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var capturePauses = 0

    init(type: SensorType) { self.type = type }

    func start() { isWatching = true; starts += 1 }
    func stop() { isWatching = false; stops += 1 }
    func pauseForCapture() { isWatching = false; capturePauses += 1 }
    func rearm() {}
}

@MainActor
final class Item65RegressionTests: XCTestCase {

    private struct Rig {
        let engine: MonitoringEngine
        let camera: FakeCamera
        let store: EventStore
        let settings: AppSettings
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem65")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func makeRig(timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                         _ configure: (AppSettings) -> Void = { _ in }) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        configure(settings)
        let camera = FakeCamera()
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: camera,
                                                          timing: timing))
        return Rig(engine: engine, camera: camera, store: store, settings: settings)
    }

    /// Spins the main run loop until `condition` holds or `timeout` passes.
    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    /// Arms through grace (0 s), calibration, and the calibration review, to `.armed`.
    private func arm(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 5),
                      "grace 0 + calibration + review should reach .armed", file: file, line: line)
    }

    // MARK: - Finding 1: the Sound tripwire after a clip capture

    /// Alert response + a clip + the Sound tripwire (Pro): the pipeline pauses the Sound monitor
    /// for the clip — the capture session needs the microphone — and resumes it the moment the
    /// clip ends, while the engine is still `.triggered`. The resume must restart the monitor.
    /// It used to check for `.armed`, restart nothing, and leave the tripwire silently dead from
    /// the first clip capture until disarm (shipped that way in 1.2).
    func testTheSoundTripwireWatchesAgainAfterAClipCapture() {
        let rig = makeRig {
            $0.captureMode = .untilClear
            $0.cameraPosition = .front
            $0.responseMode = .alert
            $0.enabledSensors = [.motion, .audio, .camera]
        }
        let audio = FakeSensorMonitor(type: .audio)
        rig.engine.replaceMonitorForTesting(audio)
        arm(rig)
        XCTAssertTrue(audio.isWatching, "the Sound tripwire runs from the moment the watch starts")
        // Item 73, review 1 R2 (a): only a clip that takes the microphone pauses the tripwire;
        // this test is about the resume, so give the clip a mic (the engine set it from the
        // settings at arm — off by default since item 69).
        rig.camera.clipAudio = true

        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.camera.clips.count == 1 }, timeout: 3), "the clip starts")
        XCTAssertFalse(audio.isWatching, "paused for the clip — the capture session needs the microphone")
        XCTAssertTrue(pump(until: { rig.camera.clipEnds == 1 && rig.engine.state == .armed }, timeout: 5),
                      "the clip ends on quiet and the engine re-arms")
        XCTAssertTrue(audio.isWatching,
                      "the Sound tripwire is watching again — it used to stay dead until disarm")
        rig.engine.disarm()
    }

    // MARK: - Finding 2: an interruption that ends during the attempt

    /// An interruption that begins during the attempt and ends before the doomed shot gives up:
    /// the record must carry the interruption's reason, and the one bounded retry must run —
    /// nothing else will fire it, because the end it waits for has already come.
    func testAnInterruptionThatEndsDuringTheAttemptStillGetsTheReasonAndTheRetry() {
        let rig = makeRig { $0.captureMode = .photo; $0.cameraPosition = .front }
        rig.camera.warmUpDelay = 0.4            // stretch the attempt so the interruption can come and go inside it
        rig.camera.stillFailuresRemaining = 1   // the first shot fails (the interruption's casualty); the retry lands
        arm(rig)

        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.engine.state == .triggered }, timeout: 2), "the response is in flight")
        pump(until: { false }, timeout: 0.1)
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        rig.camera.onSessionEvent?(.interruptionEnded)   // over before the attempt returns
        XCTAssertTrue(pump(until: { rig.engine.state == .armed && rig.camera.stills.count >= 1 }, timeout: 5),
                      "the failed attempt completes and the engine re-arms")
        guard let id = rig.store.events.first(where: { !$0.isStateChange })?.id else {
            return XCTFail("no event was minted for the trip")
        }
        XCTAssertTrue(pump(until: { rig.store.events.first { $0.id == id }?.mediaFilename != nil }, timeout: 4),
                      "the retry ran at once and attached a still — it used to wait for an end that had already come")
        let event = rig.store.events.first { $0.id == id }
        XCTAssertEqual(event?.captureFailure, CaptureFailureReason.interruptedByAnotherApp.rawValue,
                       "the record names the interruption, not 'the camera failed'")
        XCTAssertEqual(rig.camera.stills.count, 2, "one failed shot, one retry")
        rig.engine.disarm()
    }

    /// The interruption lasts longer than the two minutes in which its photo may be tried again: none is taken once it ends, whichever way the iPhone's clock was set
    /// meanwhile. Within them it is, the last second included. Red: a photo all the same, since the time was read on the clock that can be set.
    func testAPhotoIsNotTriedAgainAfterTwoMinutesOnTheSteadyClock() throws {
        for (seconds, tries) in [(121, 1), (120, 2), (119, 2)] {
            let rig = makeRig { $0.captureMode = .photo; $0.cameraPosition = .front }
            rig.camera.warmUpDelay = 0.4
            rig.camera.stillFailuresRemaining = 1
            let ahead = Duration.seconds(10_000)   // a clock of the test's own from the start: the photo's time is taken on it too
            rig.engine.lapseClockForTesting = { ContinuousClock.now + ahead }
            arm(rig)
            rig.engine.handleTrip(.motion)
            XCTAssertTrue(pump(until: { rig.engine.state == .triggered }, timeout: 2), "the response is in flight")
            pump(until: { false }, timeout: 0.1)
            rig.camera.onSessionEvent?(.interrupted(.anotherApp))
            XCTAssertTrue(pump(until: { rig.engine.state == .armed && rig.engine.tripResponder.captureRetry != nil }, timeout: 5), "one may be tried again - a control")
            let failedAt = try XCTUnwrap(rig.engine.tripResponder.captureRetry?.failedAt)
            XCTAssertLessThan(ContinuousClock.now + ahead - failedAt, .seconds(60), "on the test's clock")
            XCTAssertGreaterThanOrEqual(ContinuousClock.now + ahead - failedAt, .zero, "on the test's clock")
            rig.engine.lapseClockForTesting = { failedAt + .seconds(seconds) }   // it stands: no second of the test's own time counts
            rig.camera.onSessionEvent?(.interruptionEnded)
            pump(until: { rig.camera.stills.count == 2 }, timeout: 1.5)
            XCTAssertEqual(rig.camera.stills.count, tries, "\(seconds) seconds later")
            XCTAssertNil(rig.engine.tripResponder.captureRetry, "\(seconds) seconds later")
            rig.engine.disarm()
        }
    }

    // MARK: - BACKLOG 265's group 6, part 9: the iPad's shared screen

    /// iPadOS takes the camera while other apps share the screen: the capture fails as an interruption and is tried once
    /// more when the interruption ends, as another app's taking is today (a control).
    func testASharedScreensInterruptionIsTriedOnceMore() {
        let rig = makeRig { $0.captureMode = .photo; $0.cameraPosition = .front }
        rig.camera.warmUpDelay = 0.4
        rig.camera.stillFailuresRemaining = 1
        arm(rig)
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.engine.state == .triggered }, timeout: 2), "the response is in flight")
        pump(until: { false }, timeout: 0.1)
        rig.camera.onSessionEvent?(.interrupted(.sharedScreen))
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { rig.engine.state == .armed && rig.camera.stills.count >= 1 }, timeout: 5))
        guard let id = rig.store.events.first(where: { !$0.isStateChange })?.id else { return XCTFail("no event") }
        XCTAssertTrue(pump(until: { rig.store.events.first { $0.id == id }?.mediaFilename != nil }, timeout: 4),
                      "the retry ran and attached a still")
        XCTAssertEqual(rig.camera.stills.count, 2, "one failed shot, one retry")
        rig.engine.disarm()
    }

    /// The same capture's record names the shared screen, not another app. Red at its red commit:
    /// "interruptedByAnotherApp".
    func testASharedScreensInterruptionIsNamedInTheRecord() {
        let rig = makeRig { $0.captureMode = .photo; $0.cameraPosition = .front }
        rig.camera.warmUpDelay = 0.4
        rig.camera.stillFailuresRemaining = 1
        arm(rig)
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.engine.state == .triggered }, timeout: 2))
        pump(until: { false }, timeout: 0.1)
        rig.camera.onSessionEvent?(.interrupted(.sharedScreen))
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { rig.engine.state == .armed && rig.camera.stills.count >= 1 }, timeout: 5))
        let event = rig.store.events.first { !$0.isStateChange }
        XCTAssertEqual(event?.captureFailure, "interruptedBySharedScreen", "the record names what iPadOS did")
        rig.engine.disarm()
    }

    // MARK: - Finding 4: the capture-failure notice outlives the interruption

    /// A capture-failure notice raised while an interruption is showing must outlive the
    /// interruption's end — ADR 0008 §4 promises the interruption text never overwrites it.
    func testACaptureFailureNoticeOutlivesTheEndOfTheInterruption() {
        let rig = makeRig()
        arm(rig)
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertTrue(pump(until: {
            rig.engine.cameraNotice == MonitoringEngine.interruptionNotice(.anotherApp)
        }, timeout: 2), "the interruption is surfaced while it lasts")

        let failure = "A camera capture failed - an event may be missing its photo or clip."
        rig.engine.report(cameraNotice: failure)   // what the pipeline says when a shot fails meanwhile
        rig.camera.onSessionEvent?(.interruptionEnded)
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(rig.engine.cameraNotice, failure,
                       "the end of the interruption must not wipe the capture-failure notice")
        rig.engine.disarm()
    }

    // MARK: - Finding 1, the rule itself

    /// The Sound tripwire may resume while the watch is live — armed or mid-response — and never
    /// on the way to disarmed, where the monitors are being stopped.
    func testAudioMayResumeWhileArmedOrTriggeredOnly() {
        XCTAssertTrue(MonitoringEngine.audioMayResume(state: .armed))
        XCTAssertTrue(MonitoringEngine.audioMayResume(state: .triggered), "every capture runs in .triggered")
        for state in [MonitoringState.disarmed, .guidedAccessCheck, .arming, .calibrating] {
            XCTAssertFalse(MonitoringEngine.audioMayResume(state: state), "\(state)")
        }
    }

    // MARK: - Finding 5: every attempt starts with a clean interruption slate

    /// The pipeline tells the camera when an attempt begins, so the latch a previous clip's
    /// interruption left cannot label this attempt's failure.
    func testEveryCaptureAttemptBeginsWithACleanSlate() async {
        let camera = FakeCamera()
        camera.supportsMultiCam = true
        let pipeline = EvidenceCapturePipeline(camera: camera, timing: EngineCharacterizationTests.fastTiming)
        let host = FakeCaptureHost()
        pipeline.host = host
        _ = await pipeline.capture(from: .front, mode: .photo, illumination: .off)
        XCTAssertEqual(camera.attemptBegins, 1, "a single-camera attempt announces itself")
        _ = await pipeline.captureBoth(mode: .photo, illumination: .off)
        XCTAssertEqual(camera.attemptBegins, 2, "so does a both-cameras attempt")
    }

    /// The real controller clears the clip latch on a new attempt — the reason a clip's
    /// interruption planted no longer answers for a later still. The flag and the reason are
    /// cleared separately, so both are checked (test-suite audit, WB10).
    func testTheControllerForgetsAClipInterruptionWhenANewAttemptBegins() async {
        let controller = CameraController()
        controller.latchClipInterruptionForTesting(.background)
        let before = await controller.interruptionReason()
        XCTAssertEqual(before, .background, "the latch answers until a new attempt begins")
        let latched = await controller.clipWasInterrupted()
        XCTAssertTrue(latched)
        controller.beginCaptureAttempt()
        let after = await controller.interruptionReason()
        XCTAssertNil(after, "a new attempt starts with no inherited reason")
        let interrupted = await controller.clipWasInterrupted()
        XCTAssertFalse(interrupted, "nor with the last clip's interruption flag")
    }

    // MARK: - Finding 2, the rules themselves

    func testAFailureIsReclassifiedByAnInterruptionThatBeganDuringTheAttempt() {
        let start = Date()
        let during = start.addingTimeInterval(0.5)
        let before = start.addingTimeInterval(-0.5)
        XCTAssertEqual(MonitoringEngine.reclassifiedCaptureFailure(.captureFailed, attemptStartedAt: start,
                                                                    interruptedAt: during, reason: .anotherApp),
                       .interruptedByAnotherApp, "an interruption inside the attempt names the failure")
        XCTAssertEqual(MonitoringEngine.reclassifiedCaptureFailure(.captureFailed, attemptStartedAt: start,
                                                                    interruptedAt: before, reason: .anotherApp),
                       .captureFailed, "one from before the attempt does not")
        XCTAssertEqual(MonitoringEngine.reclassifiedCaptureFailure(.warmUpTimedOut, attemptStartedAt: start,
                                                                    interruptedAt: during, reason: .anotherApp),
                       .warmUpTimedOut, "only the unexplained failure is reclassified")
        XCTAssertNil(MonitoringEngine.reclassifiedCaptureFailure(nil, attemptStartedAt: start,
                                                                  interruptedAt: during, reason: .anotherApp),
                     "a capture that succeeded stays a success")
    }

    func testTheRetryIsDueNowOnlyWhenTheInterruptionAlreadyEnded() {
        let began = Date()
        XCTAssertFalse(MonitoringEngine.retryIsDueNow(interruptedAt: began, interruptionEndedAt: nil),
                       "still live: wait for the end")
        XCTAssertTrue(MonitoringEngine.retryIsDueNow(interruptedAt: began, interruptionEndedAt: began.addingTimeInterval(1)),
                      "over: nothing else will fire the retry")
        XCTAssertFalse(MonitoringEngine.retryIsDueNow(interruptedAt: began.addingTimeInterval(2),
                                                      interruptionEndedAt: began.addingTimeInterval(1)),
                       "a newer interruption is live: wait for its end")
        XCTAssertFalse(MonitoringEngine.retryIsDueNow(interruptedAt: nil, interruptionEndedAt: began),
                       "no interruption, nothing to retry for")
    }

    // MARK: - Finding 3: the retry's photo must be able to reach iCloud

    /// A record marked `.synced` without media is reopened when the retry attaches a photo, so
    /// a failed upload of that photo is retried by the sweep instead of being dropped forever.
    func testTheRetryReopensASyncedRecordForUpload() {
        let store = EventStore()
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending)
        store.add(event)
        store.setSyncState(.synced, for: event.id)
        XCTAssertEqual(store.events.first?.cloudSyncState, .synced)
        store.setSyncState(.pending, for: event.id)
        XCTAssertEqual(store.events.first?.cloudSyncState, .synced, "synced is terminal for an ordinary transition")
        store.reopenForReupload(event.id)
        XCTAssertEqual(store.events.first?.cloudSyncState, .pending, "the retry's reopening is the sanctioned exception")
        store.setSyncState(.localOnly, for: event.id)
        XCTAssertEqual(store.events.first?.cloudSyncState, .localOnly,
                       "a failed upload can now be recorded, so the sweep retries it")
    }

    // MARK: - The Sound tripwire and the siren

    /// In Siren mode Sound's recorder lets go of the phone's audio before the siren sounds, and listens again once the alarm has
    /// ended by itself. Not let go of, it can keep the siren silent or cut it off; not started again, no later noise sets anything
    /// off until the disarm, and nothing says so (BACKLOG 290, the audit's 34 and 33).
    func testSoundStopsForTheSirenAndListensAgainOnceTheAlarmHasFaded() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 2   // up long enough to be looked at
        let rig = makeRig(timing: timing) {
            $0.enabledSensors = [.motion, .audio]
            $0.responseMode = .siren
            $0.sirenRampUp = false
        }
        let audio = FakeSensorMonitor(type: .audio)
        rig.engine.replaceMonitorForTesting(audio)
        arm(rig)
        defer { rig.engine.disarm() }
        XCTAssertTrue(audio.isWatching, "armed, it listens - a control")
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.engine.siren.soundRequestsForTesting >= 1 }, timeout: 5), "the siren's turn - a control")
        XCTAssertFalse(audio.isWatching, "Sound has given way to it")
        XCTAssertTrue(pump(until: { !rig.engine.alertActive }, timeout: 10), "the alarm ends by itself - a control")
        XCTAssertTrue(audio.isWatching, "and Sound listens again")
    }

    /// The network of a phone that lies still is cut, comes back, and is cut again: each loss sounds the alarm and is in the log,
    /// and Sound listens again after each. Used up by a brief first cut, the check would leave the second one silent and unlogged
    /// (BACKLOG 290, the audit's 43); and Sound, stopped for the siren, would hear nothing for the rest of the armed session (44).
    func testASecondSignalLossSoundsTheAlarmAgainAndSoundListensAfterEach() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 0.2
        let rig = makeRig(timing: timing) {
            $0.enabledSensors = [.motion, .audio]
            $0.responseMode = .stealth
            $0.jammingResponse = true
        }
        let audio = FakeSensorMonitor(type: .audio)
        rig.engine.replaceMonitorForTesting(audio)
        rig.engine.simulateConnectivityForTesting(online: true)
        arm(rig)
        defer { rig.engine.disarm() }
        for loss in 1...2 {
            rig.engine.simulateConnectivityForTesting(online: false)
            XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 3), "loss \(loss): the alarm")
            XCTAssertEqual(rig.store.events.filter(\.isSignalLoss).count, loss, "loss \(loss): its entry")
            XCTAssertFalse(audio.isWatching, "loss \(loss): Sound gives way to the siren")
            rig.engine.simulateConnectivityForTesting(online: true)
            XCTAssertNil(rig.engine.escalation, "loss \(loss): over as the network is back - a control")
            XCTAssertTrue(audio.isWatching, "loss \(loss): Sound listens again")
        }
    }

    /// An upload fails on the network while the next trip's clip records with sound, and the attack alarm sounds: the clip's end
    /// leaves the phone's audio to it, and Sound listens again only once the alarm is over. Started at the clip's end, Sound's
    /// recorder can silence the alarm (BACKLOG 290, the audit's 35).
    func testAClipThatEndsUnderTheAttackAlarmDoesNotStartSoundAgain() {
        let rig = makeRig {
            $0.enabledSensors = [.motion, .audio, .camera]
            $0.captureMode = .untilClear
            $0.cameraPosition = .front
            $0.clipAudio = true
            $0.responseMode = .stealth   // no warning of a trip's own: the attack alarm is the only one
            $0.jammingResponse = true
        }
        let audio = FakeSensorMonitor(type: .audio)
        rig.engine.replaceMonitorForTesting(audio)
        var uploads = 0
        var letItFail = false
        rig.engine.evidencePushForTesting = { _ in
            uploads += 1
            guard uploads == 1 else { return .init(syncState: .synced, metaFailureWasInterference: nil) }
            while !letItFail { try? await Task.sleep(for: .milliseconds(10)) }
            return .init(syncState: .localOnly, metaFailureWasInterference: true)
        }
        let clipsEnd = Item265Gate()
        rig.engine.simulateConnectivityForTesting(online: true)
        arm(rig)
        defer {
            letItFail = true
            clipsEnd.open()
            rig.engine.disarm()
        }
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(pump(until: { uploads == 1 && rig.engine.state == .armed && audio.isWatching }, timeout: 5),
                      "the first trip's clip is over, its upload under way, and Sound listens - a control")
        rig.camera.endClipProbeForTesting = { await clipsEnd.wait() }
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.camera.clips.count == 2 }, timeout: 3), "the second trip's clip records - a control")
        XCTAssertFalse(audio.isWatching, "with sound, so Sound is paused - a control")
        letItFail = true
        XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 3), "the attack alarm - a control")
        XCTAssertEqual(rig.engine.state, .triggered, "while the clip records - a control")
        let starts = audio.starts
        clipsEnd.open()
        XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 5), "the clip is over - a control")
        XCTAssertEqual(rig.engine.escalation, .blackout, "and the alarm is not - a control")
        XCTAssertEqual(audio.starts, starts, "Sound leaves the audio to it")
        rig.engine.simulateConnectivityForTesting(online: false)
        rig.engine.simulateConnectivityForTesting(online: true)
        XCTAssertEqual(audio.starts, starts + 1, "and starts as the alarm ends")
    }
}
