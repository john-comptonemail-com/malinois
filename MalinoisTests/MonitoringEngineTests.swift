//
//  MonitoringEngineTests.swift
//  MalinoisTests
//
//  Synchronous state-machine coverage for the central coordinator. These run
//  against the real object graph (no hardware needed) and assert the immediate
//  state after each entry point — the transitions that don't depend on sensors,
//  camera, or the network.
//

import XCTest
import AVFoundation
@testable import Malinois

@MainActor
final class MonitoringEngineTests: XCTestCase {

    // A store folder of the test's own, its engines disarmed afterwards and the recovery flags
    // cleared around it (item 84) — these engines used to write into the test host's real log.
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisEngine")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func makeEngine(_ configure: (AppSettings) -> Void = { _ in }) -> MonitoringEngine {
        let settings = AppSettings(alarm: true)
        configure(settings)
        return TestIsolation.track(MonitoringEngine(settings: settings,
                                                    eventStore: EventStore(),
                                                    cloud: CloudExfiltrator(),
                                                    camera: CameraController(),
                                                    // Pre-resolved: arming waits for the entitlement check, and
                                                    // these tests are not testing StoreKit.
                                                    entitlements: ProEntitlements(resolvedAs: .trial)))
    }

    /// Runs `body` on an install that has armed before, so no arm in it is the first one and the first-arm Guided
    /// Access auto-lift (BACKLOG 68) stays out of its way; the flag's earlier value comes back afterwards. BACKLOG 191:
    /// the two tests that use it passed only when an earlier test in the run had armed, and failed when run alone on a
    /// wiped simulator, where the first arm lifts the requirement and the grace starts.
    private func onAnInstallThatHasArmedBefore(_ body: () -> Void) {
        let key = "com.malinois.onboarding.hasArmedOnce"
        let saved = UserDefaults.standard.object(forKey: key)
        OnboardingState.hasArmedOnce = true
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        body()
    }

    /// Run under Thread Sanitizer: arm/warm-up writes may overlap camera-queue reads.
    /// The real controller's property must support both directions without a data race.
    nonisolated func testClipAudioConcurrentAccessIsSynchronized() {
        let controller = CameraController()
        DispatchQueue.concurrentPerform(iterations: 8) { worker in
            for iteration in 0..<2_000 {
                controller.clipAudio = (worker + iteration).isMultiple(of: 2)
                _ = controller.clipAudio
            }
        }
        controller.clipAudio = true
        XCTAssertTrue(controller.clipAudio, "the engine must immediately observe its final setting")
        controller.clipAudio = false
        XCTAssertFalse(controller.clipAudio)
    }

    /// Run under Thread Sanitizer (Gemini 4 Neon's neon-1, BACKLOG 276): the camera's two flags the engine reads on the
    /// main thread, whether the Vision tap came up and whether clips lack the microphone, are written on the camera's
    /// queue as a setup commits. Read and written under the controller's lock, they race with nothing. Red only under
    /// ThreadSanitizer, in the gate's pass, which runs this class: a plain run cannot see a race.
    nonisolated func testTheCamerasTwoFlagsAreReadUnderItsLock() {
        let controller = CameraController()
        DispatchQueue.concurrentPerform(iterations: 4) { worker in
            for iteration in 0..<2_000 {
                if worker == 0 {
                    controller.writeFlagsOnTheQueueForTesting(visionTapActive: iteration.isMultiple(of: 2),
                                                              micUnavailableForClips: iteration.isMultiple(of: 3))
                } else {
                    _ = controller.visionTapActive
                    _ = controller.micUnavailableForClips
                }
            }
        }
        controller.writeFlagsOnTheQueueForTesting(visionTapActive: true, micUnavailableForClips: true)
        XCTAssertEqual(controller.visionTapActive, true, "the engine reads the last value written")
        XCTAssertTrue(controller.micUnavailableForClips)
        controller.writeFlagsOnTheQueueForTesting(visionTapActive: nil, micUnavailableForClips: false)
        XCTAssertNil(controller.visionTapActive)
        XCTAssertFalse(controller.micUnavailableForClips)
    }

    func testStaleTriggerResponseDoesNotShutDownReplacementCapture() async {
        await assertStaleCapturePreservesReplacement(path: "trigger")
    }

    func testStaleBlackoutResponseDoesNotStandDownReplacementCapture() async {
        await assertStaleCapturePreservesReplacement(path: "blackout")
    }

    func testStaleFloodResponseDoesNotStandDownReplacementCapture() async {
        await assertStaleCapturePreservesReplacement(path: "flood")
    }

    func testSameWatchBlackoutCleanupDoesNotStopNewTriggerCapture() async {
        await assertStaleCapturePreservesReplacement(path: "blackout", replaceWatch: false)
    }

    func testSameWatchFloodCleanupDoesNotStopNewTriggerCapture() async {
        await assertStaleCapturePreservesReplacement(path: "flood", replaceWatch: false)
    }

    private func assertStaleCapturePreservesReplacement(path: String, replaceWatch: Bool = true,
                                                        file: StaticString = #filePath, line: UInt = #line) async {
        let settings = AppSettings(alarm: true)
        settings.enabledSensors = [.touch, .camera]
        settings.captureMode = .photo
        settings.cameraPosition = .front
        settings.cameraReadiness = .batterySaver
        settings.responseMode = .stealth
        settings.illumination = .off
        settings.jammingResponse = false
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        let camera = FakeCamera()
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store,
            cloud: CloudExfiltrator(), camera: camera, entitlements: ProEntitlements(resolvedAs: .trial),
            timing: EngineCharacterizationTests.fastTiming))
        let stored = expectation(description: "old capture saved before camera cleanup")
        let uploaded = expectation(description: "old response completed and handed off its evidence")
        var release: CheckedContinuation<Void, Never>?
        var oldID: UUID?
        engine.captureStoredForTesting = { id in
            oldID = id
            await withCheckedContinuation { release = $0; stored.fulfill() }
        }
        engine.evidencePushForTesting = { event in
            if event.id == oldID { uploaded.fulfill() }
            return .init(syncState: .synced, metaFailureWasInterference: nil)
        }
        defer {
            release?.resume()
            camera.releaseStills()
            engine.captureStoredForTesting = nil
            engine.evidencePushForTesting = nil
            engine.disarm()
        }
        engine.beginArming()
        engine.confirmGuidedAccessAndStartGrace()
        let armed = await waitForCameraOwnershipCondition { engine.state == .armed }
        guard armed else { return XCTFail("initial watch did not arm", file: file, line: line) }
        if path == "trigger" {
            engine.handleTrip(.touch)
        } else {
            Task { await engine.captureCadenceForTesting(blackout: path == "blackout") }
        }
        await fulfillment(of: [stored], timeout: 5)
        guard release != nil else { return }
        engine.captureStoredForTesting = nil
        if replaceWatch {
            engine.disarm()
            engine.beginArming()
            engine.confirmGuidedAccessAndStartGrace()
            let replacementArmed = await waitForCameraOwnershipCondition { engine.state == .armed }
            guard replacementArmed else { return XCTFail("replacement watch did not arm", file: file, line: line) }
        } else {
            XCTAssertEqual(engine.state, .armed, "The new trigger must belong to the same watch.", file: file, line: line)
            XCTAssertEqual(store.events.filter { $0.stateChange == "armed" }.count, 1, file: file, line: line)
        }
        camera.holdStills = true
        let stillsBefore = camera.stills.count
        engine.handleTrip(.touch)
        let capturing = await waitForCameraOwnershipCondition { camera.stills.count > stillsBefore }
        guard capturing else { return XCTFail("replacement capture did not start", file: file, line: line) }
        let shutdownsBefore = camera.shutDowns
        release?.resume()
        release = nil
        await fulfillment(of: [uploaded], timeout: 3)
        XCTAssertEqual(camera.shutDowns, shutdownsBefore,
                       "An earlier response must not shut down the newer active capture.", file: file, line: line)
        XCTAssertEqual(engine.state, .triggered, file: file, line: line)
        XCTAssertNotNil(store.events.first { $0.id == oldID }?.mediaFilename,
                        "The old watch's evidence must still be preserved.", file: file, line: line)
        camera.releaseStills()
        let replacementCompleted = await waitForCameraOwnershipCondition { engine.state == .armed }
        XCTAssertTrue(replacementCompleted, "Drain the replacement response before teardown.", file: file, line: line)
    }

    private func waitForCameraOwnershipCondition(_ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(4)
        while !condition(), Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    func testOldDirectUploadSuccessDoesNotHideLateClipFromNextUpload() async throws {
        try await assertOldUploadDoesNotHideLateClip(throughSweep: false)
    }

    func testOldSweepUploadSuccessDoesNotHideLateClipFromNextUpload() async throws {
        try await assertOldUploadDoesNotHideLateClip(throughSweep: true)
    }

    func testOlderUploadFailureLeavesNewerSyncedClipAndFailureUIUnchanged() async throws {
        try await assertOldUploadDoesNotHideLateClip(throughSweep: false, completeNewerFirst: true)
    }

    private func assertOldUploadDoesNotHideLateClip(throughSweep: Bool, completeNewerFirst: Bool = false) async throws {
        let store = EventStore()
        let settings = AppSettings(alarm: true)
        settings.jammingResponse = false
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store,
            cloud: CloudExfiltrator(), camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
            timing: EngineCharacterizationTests.fastTiming))
        // Let the entitlement callback's empty launch sync finish before installing the upload seam.
        try? await Task.sleep(nanoseconds: 200_000_000)
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        store.add(event)
        let started = expectation(description: "media-free upload suspended")
        var release: CheckedContinuation<Void, Never>?
        var uploads: [Event] = []
        func upload(_ snapshot: Event) async -> CloudSyncState {
            uploads.append(snapshot)
            if uploads.count == 1 {
                await withCheckedContinuation { release = $0; started.fulfill() }
            }
            return completeNewerFirst && snapshot.mediaFilename == nil ? .localOnly : .synced
        }
        engine.evidencePushForTesting = { snapshot in
            let state = await upload(snapshot)
            return .init(syncState: state, metaFailureWasInterference: state == .localOnly ? false : nil)
        }
        engine.sweepUploadForTesting = { snapshot in (await upload(snapshot), nil) }
        defer {
            release?.resume()
            engine.evidencePushForTesting = nil
            engine.sweepUploadForTesting = nil
        }
        let oldUpload = Task { await engine.uploadSnapshotForTesting(event, throughSweep: throughSweep) }
        await fulfillment(of: [started], timeout: 3)
        guard release != nil else { return }
        XCTAssertNil(uploads.first?.mediaFilename)
        // Another metadata-only completion may already have synced the bare fact.
        store.setSyncState(.synced, for: event.id)
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: movie) }
        try await EventTests.playableClip(at: movie, frames: 12)
        let bytes = try Data(contentsOf: movie)
        let result = await store.store(.clip(movie), ext: "mov", attachingTo: event,
                                       camera: "front", duration: 0.4, captureIssue: "captureTimedOut")
        let saved = try XCTUnwrap(result)
        var attached = try XCTUnwrap(store.events.first { $0.id == event.id })
        attached.mediaFilename = saved.filename
        attached.primaryCamera = "front"
        attached.primaryDuration = 0.4
        attached.thumbnailData = saved.thumbnail
        attached.captureFailuresByCamera = ["front": "captureTimedOut"]
        store.updateAndReopenForReupload(attached)   // as the late-evidence path does, in one write (item 155's S1)
        XCTAssertEqual(store.events.first { $0.id == event.id }?.cloudSyncState, .pending)
        if completeNewerFirst {
            let newer = try XCTUnwrap(store.events.first { $0.id == event.id })
            await engine.uploadSnapshotForTesting(newer, throughSweep: throughSweep)
            XCTAssertEqual(store.events.first { $0.id == event.id }?.cloudSyncState, .synced)
        }
        release?.resume()
        release = nil
        await oldUpload.value
        let latest = try XCTUnwrap(store.events.first { $0.id == event.id })
        if completeNewerFirst {
            XCTAssertEqual(latest.cloudSyncState, .synced, "An old completion must leave the newer successful upload intact.")
            XCTAssertFalse(engine.cloudPushRefused, "An old refusal must not replace the newer upload's successful verdict.")
        } else {
            XCTAssertEqual(latest.cloudSyncState, .pending, "Old success must not hide the late clip from the pending sweep.")
            guard latest.cloudSyncState == .pending else { return }
            await engine.uploadSnapshotForTesting(latest, throughSweep: throughSweep)
        }
        XCTAssertEqual(uploads.count, 2)
        XCTAssertEqual(uploads.last?.mediaFilename, saved.filename, "The next upload must include the actual late clip.")
        XCTAssertEqual(try Data(contentsOf: store.mediaDirectory.appendingPathComponent(saved.filename)), bytes)
        XCTAssertEqual(store.events.first { $0.id == event.id }?.cloudSyncState, .synced)
    }

    func testStartsDisarmed() {
        XCTAssertEqual(makeEngine().state, .disarmed)
    }

    func testBeginArmingEntersGuidedAccessCheck() {
        let engine = makeEngine()
        engine.beginArming()
        XCTAssertEqual(engine.state, .guidedAccessCheck)
        engine.disarm()
    }

    /// A tap on ARM is ignored unless the watch is off. The second tap comes during the
    /// countdown, where a restart would show: a second tap at the check lands in the same
    /// state either way (test-suite audit, ME60).
    func testBeginArmingIgnoredUnlessDisarmed() {
        let engine = makeEngine { $0.requireGuidedAccess = false }
        engine.beginArming()
        engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(engine.state, .arming, "the countdown is running")
        engine.beginArming()   // no-op — already past .disarmed
        XCTAssertEqual(engine.state, .arming, "a tap during the countdown must not send it back to the check")
        engine.disarm()
    }

    func testCancelArmingReturnsToDisarmed() {
        let engine = makeEngine()
        engine.beginArming()
        engine.cancelArming()
        XCTAssertEqual(engine.state, .disarmed)
    }

    /// With the requirement turned off, confirming always starts the grace countdown — even
    /// with Guided Access off, as it is in the test host. With the requirement on — the
    /// default since 1.3 (owner ruling 2026-09-02) — the same confirm is refused: the state
    /// stays at the check, where the arming screen offers the steps and the one-arm lift.
    func testConfirmingStartsGraceOnlyWhenGuidedAccessIsNotRequired() {
        onAnInstallThatHasArmedBefore {
            let relaxed = makeEngine { $0.requireGuidedAccess = false }
            relaxed.beginArming()
            relaxed.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(relaxed.state, .arming, "grace countdown begins")
            relaxed.disarm()   // cancels the grace timer

            let strict = makeEngine()   // default settings: Guided Access required
            strict.beginArming()
            strict.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(strict.state, .guidedAccessCheck, "refused without Guided Access — the default holds at the engine")
            strict.cancelArming()
        }
    }

    func testDisarmReturnsToDisarmed() {
        let engine = makeEngine()
        engine.beginArming()
        engine.disarm()
        XCTAssertEqual(engine.state, .disarmed)
    }

    // MARK: - Refractory re-arm (motionCorroborated deafness fix)

    /// A latched sensor stays "in play" during the correlation window, then becomes
    /// due for re-arm once its trip ages out without firing — so a stray early trip
    /// can't latch a one-shot monitor forever (which made motionCorroborated deaf): a
    /// stray bump latches Motion, and by the time the phone is really picked up, well
    /// after the window, the refractory pass has freed Motion to trip again.
    func testRefractoryFreesLatchedSensorOnlyAfterWindow() {
        let t0 = Date()
        let latched: Set<SensorType> = [.motion]
        let trips: [SensorType: Date] = [.motion: t0]

        // Within the window: motion can still corroborate a later trip → not due.
        XCTAssertTrue(MonitoringEngine.refractoryDueSensors(
            latched: latched, trips: trips, now: t0.addingTimeInterval(1), window: 2).isEmpty)

        // Past the window with no corroboration: free it so it can trip again.
        XCTAssertEqual(MonitoringEngine.refractoryDueSensors(
            latched: latched, trips: trips, now: t0.addingTimeInterval(2.1), window: 2), [.motion])
    }

    /// F-02: the flood threshold must sit well above a plausible human tamper rate
    /// (~6/min) so ordinary sustained handling isn't misread as a synthetic attack.
    func testFloodThresholdIsAboveHumanTamperRate() {
        XCTAssertGreaterThan(MonitoringEngine.floodTripThreshold, 6,
                             "6 trips/min is a normal tamper rate, not an attack rate")
        XCTAssertFalse(MonitoringEngine.isFloodCount(MonitoringEngine.floodTripThreshold),
                       "exactly at the threshold is not yet a flood")
        XCTAssertTrue(MonitoringEngine.isFloodCount(MonitoringEngine.floodTripThreshold + 1))
    }

    /// N-01: a running alert/siren must never be silenced by a screen touch. A trigger
    /// while it's active always extends it (even in the disarm flow); only STARTING a
    /// fresh alert is gated on not being in the owner's disarm. F1: that gate is the PIN
    /// pad genuinely open (a deliberate 5-second hold), never a bare touch. The disarm-
    /// candidate window opens on any touch-down (for owner attribution), so gating on it
    /// would let a snoop tapping and swiping the screen keep the siren from ever starting.
    func testAlertActionNeverLetsAScreenTouchStarveARunningSiren() {
        // Start fresh unless the PIN pad is actually open.
        XCTAssertEqual(MonitoringEngine.alertAction(showsMessage: true, alertActive: false, activeEntry: false), .present,
                       "a touch alone must never hold off the first alert")
        XCTAssertEqual(MonitoringEngine.alertAction(showsMessage: true, alertActive: false, activeEntry: true), .deferred,
                       "held back while the owner types, owed until the typing stops or the pad closes (item 167's A1)")
        // A running alarm is kept alive regardless of a screen touch — the N-01 fix.
        XCTAssertEqual(MonitoringEngine.alertAction(showsMessage: true, alertActive: true, activeEntry: true), .extend,
                       "holding the screen can't starve a running siren")
        XCTAssertEqual(MonitoringEngine.alertAction(showsMessage: true, alertActive: true, activeEntry: false), .extend)
        // Stealth / no-message mode does nothing either way.
        XCTAssertEqual(MonitoringEngine.alertAction(showsMessage: false, alertActive: true, activeEntry: false), .none)
    }

    /// 2.5.14: while any capture session is live, the covert screen must never be fully
    /// dark — the REC indicator has to be legible ("the app cannot go blank during
    /// recording"). True black is reserved for the genuinely-not-recording armed idle.
    func testBrightnessNeverFullyDarkWhileRecording() {
        // The ladder, top to bottom: flash > pad > alert > recording > covert black.
        XCTAssertEqual(MonitoringEngine.brightnessLevel(captureFlash: true, padOpen: true,
                                                        alertActive: true, recording: true,
                                                        previous: 0.2), 1.0)
        XCTAssertEqual(MonitoringEngine.brightnessLevel(captureFlash: false, padOpen: true,
                                                        alertActive: true, recording: true,
                                                        previous: 0.2), 0.6,
                       "pad brightness floors at 0.6 even from a dim previous level")
        XCTAssertEqual(MonitoringEngine.brightnessLevel(captureFlash: false, padOpen: true,
                                                        alertActive: false, recording: false,
                                                        previous: 0.9), 0.9,
                       "a brighter previous level is preserved for the pad")
        XCTAssertEqual(MonitoringEngine.brightnessLevel(captureFlash: false, padOpen: false,
                                                        alertActive: true, recording: true,
                                                        previous: 0.2),
                       MonitoringEngine.alertScreenBrightness)

        // The 2.5.14 rung: recording alone lifts the screen out of black…
        let recording = MonitoringEngine.brightnessLevel(captureFlash: false, padOpen: false,
                                                         alertActive: false, recording: true,
                                                         previous: 0.2)
        XCTAssertEqual(recording, MonitoringEngine.recordingScreenBrightness)
        XCTAssertGreaterThan(recording, 0, "screen must never be blank while the camera is live")
        XCTAssertLessThan(recording, MonitoringEngine.alertScreenBrightness,
                          "the alert remains the visually louder state")

        // …and only with the camera off does covert reach true black.
        XCTAssertEqual(MonitoringEngine.brightnessLevel(captureFlash: false, padOpen: false,
                                                        alertActive: false, recording: false,
                                                        previous: 0.2), 0)
    }

    /// A-02: opening the disarm pad is not the same as using it.
    ///
    /// The pad stays up for 30 s of inactivity (to a 120 s ceiling), so suppressing the alert
    /// and the capture flash on mere openness handed anyone willing to do the 5-second hold
    /// 30–150 s of guaranteed silence, renewable by re-holding. Suppression now requires a
    /// recent keypress, so an idle open pad alerts normally while an owner mid-entry doesn't
    /// get an alert fighting the raised pad brightness.
    func testSuppressionRequiresActiveEntryNotMerelyAnOpenPad() {
        let now = Date()
        let grace: TimeInterval = 20

        // Never typed → not entry in progress, even though the pad is open.
        XCTAssertFalse(DisarmEntryCoordinator.entryIsActive(lastKeypress: nil, now: now, grace: grace),
                       "an open pad with no keypress must not suppress the response")
        // Typing right now → the owner is mid-entry.
        XCTAssertTrue(DisarmEntryCoordinator.entryIsActive(lastKeypress: now, now: now, grace: grace))
        // Still within the grace: slow owner reading a dim screen between digits.
        XCTAssertTrue(DisarmEntryCoordinator.entryIsActive(lastKeypress: now.addingTimeInterval(-19),
                                                     now: now, grace: grace))
        // Idle past the grace: the pad is open but nobody is entering a PIN.
        XCTAssertFalse(DisarmEntryCoordinator.entryIsActive(lastKeypress: now.addingTimeInterval(-21),
                                                      now: now, grace: grace),
                       "an abandoned open pad must stop suppressing once the grace lapses")
        // The pad's own 150 s worst-case lifetime far outlives the suppression grace — that
        // gap is the point of the fix.
        XCTAssertFalse(DisarmEntryCoordinator.entryIsActive(lastKeypress: now.addingTimeInterval(-150),
                                                      now: now, grace: grace))
    }

    /// Regression: a ramped siren must not be dismissed before it has ever been loud.
    ///
    /// The ramp holds the alarm quiet for 10s and then rises over 10s, but the alert window
    /// was a flat 8s — so the siren was stopped two seconds *before* it began to rise, played
    /// inaudibly for its whole life, and Siren mode appeared completely broken.
    func testRampedSirenOutlivesItsRampBeforeDismissing() {
        let base: TimeInterval = 8, hold: TimeInterval = 10, fade: TimeInterval = 10

        let ramped = MonitoringEngine.alertDismissInterval(base: base, sirenRamping: true,
                                                           rampHold: hold, rampFade: fade)
        XCTAssertGreaterThan(ramped, hold + fade,
                             "the alarm must still be sounding after it reaches full volume")
        XCTAssertEqual(ramped, 28, "full ramp plus the base window at full volume")

        // Un-ramped siren and the silent alert modes keep the plain window.
        XCTAssertEqual(MonitoringEngine.alertDismissInterval(base: base, sirenRamping: false,
                                                             rampHold: hold, rampFade: fade), base)
    }

    /// "Require Guided Access" blocks a user-initiated arm only when the owner asked for it
    /// *and* Guided Access is actually off. Default-off means the out-of-the-box flow — and
    /// App Review — can always arm.
    func testGuidedAccessRequirementBlocksOnlyWhenAskedForAndAbsent() {
        XCTAssertTrue(MonitoringEngine.armingBlocked(requireGuidedAccess: true, guidedAccessOn: false))
        XCTAssertFalse(MonitoringEngine.armingBlocked(requireGuidedAccess: true, guidedAccessOn: true))
        XCTAssertFalse(MonitoringEngine.armingBlocked(requireGuidedAccess: false, guidedAccessOn: false),
                       "the default configuration must never refuse to arm")
        XCTAssertFalse(MonitoringEngine.armingBlocked(requireGuidedAccess: false, guidedAccessOn: true))
    }

    /// Eighth review M2 (option A): the arming screen's escape is a ONE-ARM lift, not a
    /// setting change — it unblocks exactly the lifted arm, and the stored requirement
    /// stands for every future one.
    func testGuidedAccessLiftUnblocksOneArmWithoutTouchingTheRequirement() {
        XCTAssertFalse(MonitoringEngine.armingBlocked(requireGuidedAccess: true,
                                                      guidedAccessOn: false, liftedThisArm: true),
                       "the lifted arm proceeds")
        XCTAssertTrue(MonitoringEngine.armingBlocked(requireGuidedAccess: true,
                                                     guidedAccessOn: false, liftedThisArm: false),
                      "with the lift expired, the same configuration blocks again")
    }

    /// BACKLOG 68: the first arm on a fresh install auto-lifts the requirement, but only when it
    /// would otherwise block. A user who already turned Guided Access on gets no lift and no
    /// record; a second arm never auto-lifts.
    func testFirstArmAutoLiftDecision() {
        XCTAssertTrue(MonitoringEngine.shouldAutoLiftGuidedAccessOnFirstArm(
            hasArmedOnce: false, requireGuidedAccess: true, guidedAccessOn: false),
            "first arm, requirement on, Guided Access off: lift so the first run has no friction")
        XCTAssertFalse(MonitoringEngine.shouldAutoLiftGuidedAccessOnFirstArm(
            hasArmedOnce: false, requireGuidedAccess: true, guidedAccessOn: true),
            "Guided Access already on: nothing to lift, no spurious record")
        XCTAssertFalse(MonitoringEngine.shouldAutoLiftGuidedAccessOnFirstArm(
            hasArmedOnce: true, requireGuidedAccess: true, guidedAccessOn: false),
            "only the first arm")
        XCTAssertFalse(MonitoringEngine.shouldAutoLiftGuidedAccessOnFirstArm(
            hasArmedOnce: false, requireGuidedAccess: false, guidedAccessOn: false),
            "no requirement, nothing to lift")
    }

    /// Eighth review M1 (option A): Settings is a WRITE surface — it must never open by
    /// Face ID, whatever the owner's opt-in says. The two read surfaces may.
    func testSettingsGateNeverAllowsBiometrics() {
        XCTAssertFalse(HomeView.Gate.settings.allowsBiometrics,
                       "a presented face must not be able to reconfigure the protection posture")
        XCTAssertTrue(HomeView.Gate.log.allowsBiometrics)
        XCTAssertTrue(HomeView.Gate.test.allowsBiometrics)
    }

    /// BACKLOG 44: iOS defers the biometric sheet under Guided Access without erroring —
    /// pre-fix the queued request left the privacy cover stuck over the pad (owner-reported
    /// on device, build 31). The offer rule: all four gates must agree, and an active GA
    /// session vetoes the offer so the pad simply stands.
    func testBiometricOfferVetoedUnderGuidedAccess() {
        XCTAssertTrue(PINEntryView.shouldOfferBiometrics(allow: true, optedIn: true,
                                                         locked: false, guidedAccess: false))
        XCTAssertFalse(PINEntryView.shouldOfferBiometrics(allow: true, optedIn: true,
                                                          locked: false, guidedAccess: true),
                       "under GA the sheet would queue, not present — never fire the request (44)")
        XCTAssertFalse(PINEntryView.shouldOfferBiometrics(allow: false, optedIn: true,
                                                          locked: false, guidedAccess: false),
                       "write surfaces never offer, whatever the toggle says")
        XCTAssertFalse(PINEntryView.shouldOfferBiometrics(allow: true, optedIn: false,
                                                          locked: false, guidedAccess: false),
                       "no opt-in, no offer")
        XCTAssertFalse(PINEntryView.shouldOfferBiometrics(allow: true, optedIn: true,
                                                          locked: true, guidedAccess: false),
                       "a face must not open a locked gate — the lockout is not decorative")
    }

    /// The lift is auditable: its state record renders as itself, never as "Signal loss"
    /// (the unknown-kind fallback that asserts an attack).
    func testGuidedAccessLiftRecordRendersHonestly() {
        let e = Event(startDate: Date(), endDate: Date(), triggeredSensors: [],
                      stateChange: "gaLifted")
        XCTAssertTrue(e.isStateChange)
        XCTAssertEqual(e.sensorSummary, "Guided Access requirement lifted for one arm")
    }

    /// An ordinary arm is refused while Guided Access is required and off: the gated entry point
    /// stays at the check. (Crash recovery re-arms in that state all the same — a crash can end
    /// Guided Access, and refusing there would leave the device unprotected, F-12 — which
    /// testAnOwedReArmFiresOnceTheEntitlementCheckResolves runs; this test's old name claimed it.)
    @MainActor
    func testAnOrdinaryArmIsRefusedWhileGuidedAccessIsRequiredAndOff() {
        onAnInstallThatHasArmedBefore {
            let engine = makeEngine { $0.requireGuidedAccess = true }
            XCTAssertTrue(engine.armingBlockedByGuidedAccess,
                          "a user-initiated arm would be refused in this state")

            // The recovery path drives the grace countdown directly rather than through the
            // gated entry point, so it still reaches the armed flow.
            engine.beginArming()
            engine.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(engine.state, .guidedAccessCheck,
                           "the gated path refuses while blocked")
            engine.disarm()
        }
    }

    /// The crash-recovery re-arm is timed against actual attempts: two within the window
    /// mean arming is crash-looping, so it stops. A first-ever attempt (no prior timestamp,
    /// stored as 0) and a spaced-out attempt both proceed.
    func testCrashLoopGuardOnlyTripsOnRapidRepeatAttempts() {
        XCTAssertFalse(MonitoringEngine.isCrashLoop(lastAttempt: 0, now: 1000),
                       "first attempt ever (no prior timestamp) is not a loop")
        XCTAssertTrue(MonitoringEngine.isCrashLoop(lastAttempt: 1000, now: 1030),
                      "a second attempt 30s later is a crash loop")
        XCTAssertFalse(MonitoringEngine.isCrashLoop(lastAttempt: 1000, now: 1200),
                       "200s later is a fresh, legitimate recovery")
        XCTAssertFalse(MonitoringEngine.isCrashLoop(lastAttempt: 1000, now: 1090),
                       "exactly at the 90s window is not yet a loop")
    }

    /// A phone call posts an audio interruption that stops the siren's player. When the
    /// interruption ENDS, the alarm must come back iff it should still be sounding — a
    /// siren the owner disarmed meanwhile must stay silent, one merely interrupted must
    /// resume. (Deliberately independent of the system's `.shouldResume` hint.)
    func testSirenResumesAfterInterruptionOnlyIfStillSounding() {
        XCTAssertTrue(SirenPlayer.shouldResumeAfterInterruption(shouldBeSounding: true),
                      "a call must not permanently silence a running siren")
        XCTAssertFalse(SirenPlayer.shouldResumeAfterInterruption(shouldBeSounding: false),
                       "a siren stopped by disarm must not resurrect when the call ends")
    }

    /// Eighth-review M5: activation exhaustion must not outlast the contention that caused
    /// it. Every alert-window extension re-asks "should the alarm be sounding but isn't?" —
    /// true re-arms the attempt budget; a sounding or stopped siren is left alone.
    func testSirenReattemptOwedExactlyWhenOwedAndSilent() {
        XCTAssertTrue(SirenPlayer.reattemptNeeded(shouldBeSounding: true, isPlaying: false),
                      "owed and silent — the exhausted budget re-arms on fresh tampering")
        XCTAssertFalse(SirenPlayer.reattemptNeeded(shouldBeSounding: true, isPlaying: true),
                       "already sounding — never restart a running alarm")
        XCTAssertFalse(SirenPlayer.reattemptNeeded(shouldBeSounding: false, isPlaying: false),
                       "not owed (stopped/disarmed) — extensions must not resurrect it")
    }

    /// BACKLOG 276's f5w2 to f5w5: an alert's outcome. Silent only when the siren was asked for, never played and a start
    /// failed, however few the tries; the cause only when every failed start was the audio taken and the microphone was
    /// released in time. (Fourth-pass SR-1's take-once rule is `takeAlertOutcome`'s, which forgets the record it takes.)
    func testTheSirensOutcomeRule() {
        typealias Siren = SirenPlayer
        XCTAssertEqual(Siren.alertOutcome(asked: true, played: false, failedStarts: 1, everyFailureWasTheAudioTaken: true,
                                          ownMicrophoneLate: false), .didNotSound(causeKnown: true))
        XCTAssertEqual(Siren.alertOutcome(asked: true, played: false, failedStarts: 2, everyFailureWasTheAudioTaken: false,
                                          ownMicrophoneLate: false), .didNotSound(causeKnown: false), "another cause")
        XCTAssertEqual(Siren.alertOutcome(asked: true, played: false, failedStarts: 2, everyFailureWasTheAudioTaken: true,
                                          ownMicrophoneLate: true), .didNotSound(causeKnown: false), "maybe Malinois's camera")
        XCTAssertEqual(Siren.alertOutcome(asked: true, played: true, failedStarts: 6, everyFailureWasTheAudioTaken: true,
                                          ownMicrophoneLate: false), .sounded, "it played in this alert (BACKLOG 276's f5v3)")
        XCTAssertEqual(Siren.alertOutcome(asked: true, played: true, failedStarts: 0, everyFailureWasTheAudioTaken: true,
                                          ownMicrophoneLate: false), .sounded, "it played at once")
        XCTAssertEqual(Siren.alertOutcome(asked: true, played: false, failedStarts: 0, everyFailureWasTheAudioTaken: true,
                                          ownMicrophoneLate: false), .nothing, "no failed start")
        XCTAssertEqual(Siren.alertOutcome(asked: false, played: false, failedStarts: 0, everyFailureWasTheAudioTaken: true,
                                          ownMicrophoneLate: false), .nothing, "never asked for")
        XCTAssertTrue(Siren.isAudioTaken(NSError(domain: NSOSStatusErrorDomain, code: 561_017_449)), "'!pri'")
        XCTAssertFalse(Siren.isAudioTaken(CocoaError(.featureUnsupported)), "another error")
    }

    /// Home's siren notice for each cause and each capture (BACKLOG 276's f5v4): its second sentence only when the alert's
    /// capture ran normally, each whole notice its first sentence and that one; and the alert's record of its captures:
    /// normal only once one saved and none failed.
    func testTheSirenNoticeSaysTheCaptureRanNormallyOnlyWhenItDid() {
        typealias Engine = MonitoringEngine
        let second = " The alert and evidence capture ran normally."
        XCTAssertEqual(Engine.sirenNotice(causeKnown: true, captureRanNormally: true), Engine.sirenNoticeWithCause)
        XCTAssertEqual(Engine.sirenNotice(causeKnown: true, captureRanNormally: false), Engine.sirenNoticeWithCauseAlone)
        XCTAssertEqual(Engine.sirenNotice(causeKnown: false, captureRanNormally: true), Engine.sirenNoticeNoCause)
        XCTAssertEqual(Engine.sirenNotice(causeKnown: false, captureRanNormally: false), Engine.sirenNoticeNoCauseAlone)
        XCTAssertEqual(Engine.sirenNoticeWithCauseAlone + second, Engine.sirenNoticeWithCause)
        XCTAssertEqual(Engine.sirenNoticeNoCauseAlone + second, Engine.sirenNoticeNoCause)
        var captures = AlertCaptures()
        XCTAssertFalse(captures.ranNormally, "none made")
        captures.note(.none)
        XCTAssertFalse(captures.ranNormally, "the camera off")
        captures.note(.saved)
        XCTAssertTrue(captures.ranNormally, "one saved")
        captures.note(.failed)
        XCTAssertFalse(captures.ranNormally, "one failed")
        var owed = AlertCaptures()
        owed.note(.saved)
        var fresh = AlertCaptures()
        fresh.merge(owed)
        XCTAssertTrue(fresh.ranNormally, "a put-off warning's capture joins its alert")
        typealias Responder = MonitoringTripResponder
        XCTAssertEqual(Responder.captureOutcome(cameraOn: false, failure: nil, missingCameras: [], frontOnlyFallback: false,
                                                hasMedia: false), .none, "the camera off")
        XCTAssertEqual(Responder.captureOutcome(cameraOn: true, failure: nil, missingCameras: [], frontOnlyFallback: false,
                                                hasMedia: true), .saved)
        XCTAssertEqual(Responder.captureOutcome(cameraOn: true, failure: .captureFailed, missingCameras: [],
                                                frontOnlyFallback: false, hasMedia: false), .failed)
        XCTAssertEqual(Responder.captureOutcome(cameraOn: true, failure: nil, missingCameras: [], frontOnlyFallback: false,
                                                hasMedia: false), .failed, "no photo or clip")
        XCTAssertEqual(Responder.captureOutcome(cameraOn: true, failure: nil, missingCameras: ["rear"],
                                                frontOnlyFallback: false, hasMedia: true), .failed, "a camera missing")
        XCTAssertEqual(Responder.captureOutcome(cameraOn: true, failure: nil, missingCameras: ["rear"],
                                                frontOnlyFallback: true, hasMedia: true), .saved,
                       "the front alone where \"Both\" has no multi-cam, as the arm says")
    }

    /// The suite reaches the real siren: suspected jamming sounds it at full volume whatever the
    /// response mode, and the Simulator played it through the Mac's speakers during test runs
    /// (owner, 2026-10-13). Under the test runner it plays at zero volume, its state unchanged.
    func testTheSirenPlaysSilentlyUnderTheTestRunner() {
        let loud = SirenPlayer()
        loud.goFullVolume()
        defer { loud.stop() }
        XCTAssertTrue(loud.isPlaying, "still playing, so everything that reads its state sees a phone's")
        XCTAssertEqual(loud.volumeForTesting, 0)
        let ramped = SirenPlayer()
        ramped.start(rampUp: true)
        defer { ramped.stop() }
        XCTAssertEqual(ramped.volumeForTesting, 0)
    }

    /// A sensor still latched but already pruned from the trip window is due at once.
    func testLatchedSensorWithNoRecordedTripIsDue() {
        XCTAssertEqual(MonitoringEngine.refractoryDueSensors(
            latched: [.audio], trips: [:], now: Date(), window: 2), [.audio])
    }

    // MARK: - Jamming blackout escalation decision

    /// Ext-review #2 (2026-08-31): downloaded captures were assigned to the first empty
    /// positional slot in dictionary-arrival order while keeping existing camera labels —
    /// rear bytes could sit under a "Front" label, and a retry after a partial download
    /// (reachable since R3-3 kept the button up) could duplicate the already-held camera
    /// into the missing slot. Placement is by identity, never order.
    func testDownloadedMediaLandsBySlotIdentityNeverArrivalOrder() {
        XCTAssertEqual(MonitoringEngine.mediaPlacement(itemCamera: "rear", itemSlot: "rear",
                                                       primaryFilled: false, secondaryFilled: false,
                                                       primaryCamera: "front", secondaryCamera: "rear"),
                       .secondary(setLabel: false),
                       "rear bytes must never sit under the Front label just because they arrived first")
        XCTAssertEqual(MonitoringEngine.mediaPlacement(itemCamera: "front", itemSlot: "front",
                                                       primaryFilled: true, secondaryFilled: false,
                                                       primaryCamera: "front", secondaryCamera: nil),
                       .skip,
                       "retry with front already held: no duplicate — the slot stays open for the real rear")
        XCTAssertEqual(MonitoringEngine.mediaPlacement(itemCamera: "rear", itemSlot: "rear",
                                                       primaryFilled: true, secondaryFilled: false,
                                                       primaryCamera: "front", secondaryCamera: nil),
                       .secondary(setLabel: true),
                       "the missing rear fills the open slot on that same retry, labeled")
        XCTAssertEqual(MonitoringEngine.mediaPlacement(itemCamera: "front", itemSlot: "front",
                                                       primaryFilled: false, secondaryFilled: false,
                                                       primaryCamera: nil, secondaryCamera: nil),
                       .primary(setLabel: true),
                       "an unlabeled event takes the first capture as primary and labels it")
        XCTAssertEqual(MonitoringEngine.mediaPlacement(itemCamera: nil, itemSlot: "secondary",
                                                       primaryFilled: false, secondaryFilled: false,
                                                       primaryCamera: nil, secondaryCamera: nil),
                       .secondary(setLabel: false),
                       "a legacy 'secondary' record carries a position — it must not squat in primary")
    }

    /// R1-L4: the tamper warning is owner-authored free text rendered full-screen at
    /// trigger time — bounded at the render like the device label ("store intent, clamp
    /// at use"), and blank falls back to the default so a cleared field can't blank the
    /// tamper screen.
    func testAlertMessageIsBoundedAndNeverBlankAtRender() {
        let fallback = "default warning"
        XCTAssertEqual(MonitoringEngine.sanitizedAlertMessage("  Back off.  ", fallback: fallback),
                       "Back off.", "trimmed, kept")
        XCTAssertEqual(MonitoringEngine.sanitizedAlertMessage("   \n ", fallback: fallback),
                       fallback, "blank falls back — the tamper screen never renders empty")
        let long = String(repeating: "x", count: 5_000)
        XCTAssertEqual(MonitoringEngine.sanitizedAlertMessage(long, fallback: fallback).count, 300,
                       "bounded at the render, whatever decode admitted")
    }

    /// R3-8: the lift button re-arms on leave-and-return, and every unauthenticated tap
    /// minted a fresh pushed audit record — repeatable without consequence. Coalesced:
    /// one `gaLifted` record per unconsumed spree; a watch going LIVE consumes the spree, so
    /// the next lift is a new fact worth a new record. The "someone poked at it" signal
    /// survives — only the repetition is deduplicated. Narrowed by item 73 (review 3, R3.4):
    /// an arm that merely BEGAN used to consume the spree too, so ARM → lift → Cancel minted a
    /// record per cycle and five hundred cycles evicted genuine evidence. The go-live release
    /// is pinned in Item73RegressionTests, where the engine runs on fast timing.
    func testRepeatedUnconsumedGALiftsCoalesceToOneRecord() {
        let engine = makeEngine { $0.requireGuidedAccess = true }
        // Deltas, not absolutes: the test host's store persists across runs (house rule).
        func gaLiftCount() -> Int {
            engine.eventStore.events.filter { $0.stateChange == "gaLifted" }.count
        }
        let baseline = gaLiftCount()
        engine.liftGuidedAccessRequirementForThisArm()
        XCTAssertEqual(gaLiftCount(), baseline + 1, "the first lift is the signal — logged")
        engine.clearGuidedAccessLift()                     // leave the arming screen…
        engine.liftGuidedAccessRequirementForThisArm()     // …return and poke again
        engine.clearGuidedAccessLift()
        engine.liftGuidedAccessRequirementForThisArm()
        XCTAssertEqual(gaLiftCount(), baseline + 1,
                       "an unconsumed spree coalesces to one record (R3-8)")
        engine.beginArming()                               // an arm that never goes live…
        engine.disarm()                                    // …releases nothing (item 73, R3.4)
        engine.liftGuidedAccessRequirementForThisArm()
        XCTAssertEqual(gaLiftCount(), baseline + 1,
                       "ARM → Cancel consumes no spree: only a watch going live does")
    }

    /// R1-L2: `isOnline` deliberately defaults optimistic, but an arm snapshot taken before
    /// NWPath's first report (the crash-recovery re-arm at launch) must NOT record "had a
    /// path" — that false snapshot later turns an offline trigger into a false jamming
    /// escalation, force-sirening in Stealth. `observedOnline` is the snapshot-safe reading:
    /// false until connectivity has actually been observed.
    func testFreshMonitorNeverClaimsObservedConnectivity() {
        let monitor = ConnectivityMonitor()
        XCTAssertTrue(monitor.isOnline, "the optimistic live default stands — quiet is its safe direction")
        XCTAssertFalse(monitor.observedOnline,
                       "no path report yet: an arm snapshot must read offline (R1-L2)")
    }

    func testBlackoutEscalatesOnlyWhenEveryConditionHolds() {
        // Happy path: armed, on, offline now, had a path at arm, stationary, fresh.
        XCTAssertTrue(MonitoringEngine.shouldEscalateBlackout(
            armed: true, enabled: true, online: false,
            connectionSeenWhileArmed: true, stationary: true, alreadyEscalated: false))

        // Each missing gate suppresses it.
        XCTAssertFalse(MonitoringEngine.shouldEscalateBlackout(
            armed: false, enabled: true, online: false, connectionSeenWhileArmed: true, stationary: true, alreadyEscalated: false), "not armed")
        XCTAssertFalse(MonitoringEngine.shouldEscalateBlackout(
            armed: true, enabled: false, online: false, connectionSeenWhileArmed: true, stationary: true, alreadyEscalated: false), "feature off")
        XCTAssertFalse(MonitoringEngine.shouldEscalateBlackout(
            armed: true, enabled: true, online: true, connectionSeenWhileArmed: true, stationary: true, alreadyEscalated: false), "still online")
        XCTAssertFalse(MonitoringEngine.shouldEscalateBlackout(
            armed: true, enabled: true, online: false, connectionSeenWhileArmed: false, stationary: true, alreadyEscalated: false), "never had a path — probably a dead zone")
        XCTAssertFalse(MonitoringEngine.shouldEscalateBlackout(
            armed: true, enabled: true, online: false, connectionSeenWhileArmed: true, stationary: false, alreadyEscalated: false), "moved — that's the tamper-carried-away path, not pre-emptive jamming")
        XCTAssertFalse(MonitoringEngine.shouldEscalateBlackout(
            armed: true, enabled: true, online: false, connectionSeenWhileArmed: true, stationary: true, alreadyEscalated: true), "already escalated once this session")
    }

    /// F3: an attacker can stay under the per-sensor flood bar by alternating sources, so
    /// the aggregate *trigger* rate is also checked. The threshold must sit clear of a real
    /// tamperer's rate (~6/min) — a genuine burglary must never be coalesced — while still
    /// catching sustained synthetic noise.
    func testAggregateFloodThresholdSpansHumanAndSyntheticRates() {
        XCTAssertGreaterThan(MonitoringEngine.aggregateFloodThreshold, 6,
                             "a human tamper rate must never be treated as a flood")
        XCTAssertFalse(MonitoringEngine.isAggregateFlood(6), "frantic but human — still real evidence")
        XCTAssertFalse(MonitoringEngine.isAggregateFlood(MonitoringEngine.aggregateFloodThreshold),
                       "exactly at the threshold is not yet a flood")
        XCTAssertTrue(MonitoringEngine.isAggregateFlood(MonitoringEngine.aggregateFloodThreshold + 1))
        // The attack this exists for: two sources at ~8/min each stay under the per-sensor
        // bar of 10 but total 16 triggers/min.
        XCTAssertFalse(MonitoringEngine.isFloodCount(8), "8/min on one sensor is under the per-sensor bar")
        XCTAssertTrue(MonitoringEngine.isAggregateFlood(16), "but 16/min in aggregate is a flood")
    }

    /// V-03: the trigger-time "can't exfiltrate → go loud" decision must apply the same
    /// `connectionSeenWhileArmed` gate as the canary path — so a Stealth device armed in a
    /// dead zone doesn't force-siren on an ordinary tamper, while a device that HAD a path
    /// and lost it still escalates.
    func testGoLoudOnFailedExfilNeedsConnectivityAtArm() {
        // Had a path at arm, now offline well past the blip filter → suspected jamming → go loud.
        XCTAssertTrue(MonitoringEngine.shouldGoLoudOnFailedExfil(
            jammingResponse: true, online: false, connectionSeenWhileArmed: true, offlineFor: 60))
        // Armed offline to begin with → benign dead zone → stay covert (Stealth honored).
        XCTAssertFalse(MonitoringEngine.shouldGoLoudOnFailedExfil(
            jammingResponse: true, online: false, connectionSeenWhileArmed: false, offlineFor: 60),
            "a dead-zone arm is not jamming — don't break Stealth")
        // Still online → the evidence escapes → no need to go loud.
        XCTAssertFalse(MonitoringEngine.shouldGoLoudOnFailedExfil(
            jammingResponse: true, online: true, connectionSeenWhileArmed: true, offlineFor: 60))
        // Feature off → never force it.
        XCTAssertFalse(MonitoringEngine.shouldGoLoudOnFailedExfil(
            jammingResponse: false, online: false, connectionSeenWhileArmed: true, offlineFor: 60))
    }

    /// 39.R2.2: `connectivity.isOnline` is an instantaneous sample, and a WiFi↔cellular
    /// handoff can leave the path unsatisfied for well under a second — so a trigger landing
    /// inside that instant read as "jammed" and sounded the persistent blackout siren on a
    /// coincidence (`jammingResponse` defaults ON, so the opt-in is soft). A genuine
    /// jam-then-grab timeline runs seconds to minutes; the 2 s floor filters the flap while
    /// barely delaying the deterrent, and the 30 s canary plus the observed-failure path
    /// stand behind it for the corner the floor gives up.
    func testGoLoudIgnoresSubSecondHandoffBlips() {
        XCTAssertFalse(MonitoringEngine.shouldGoLoudOnFailedExfil(
            jammingResponse: true, online: false, connectionSeenWhileArmed: true, offlineFor: 0.5),
            "a handoff blip plus a coincidental trigger is not jamming")
        XCTAssertTrue(MonitoringEngine.shouldGoLoudOnFailedExfil(
            jammingResponse: true, online: false, connectionSeenWhileArmed: true,
            offlineFor: MonitoringEngine.offlineBlipFilter),
            "exactly at the floor counts — the filter is for blips, not a second debounce")
        XCTAssertTrue(MonitoringEngine.shouldGoLoudOnFailedExfil(
            jammingResponse: true, online: false, connectionSeenWhileArmed: true, offlineFor: 5))
    }

    /// F4: in Siren mode the FIRST capture must already be a still — the old gate collapsed
    /// clips only once the alarm was sounding, so the first trigger of a Siren + until-clear
    /// session recorded up to 120 s of clip (extended by the tampering itself) before the
    /// alarm ever started, and the quiet ramp began only after that. It is also why the mic can
    /// go without losing evidence: an alarm that is sounding, or that this trigger is about to
    /// sound, already forces stills, so the movie output is idle. If that ever stopped being
    /// true, dropping the mic would start producing silent clips.
    func testSirenModeCapturesStillsFromTheFirstTrigger() {
        XCTAssertEqual(MonitoringEngine.captureModeForNow(configured: .untilClear, sirenResponse: true,
                                                          sirenSounding: false, escalationForcesSiren: false),
                       .photo, "the very first siren-mode capture is a still — alarm within ~2 s")
        XCTAssertEqual(MonitoringEngine.captureModeForNow(configured: .clip3, sirenResponse: true,
                                                          sirenSounding: false, escalationForcesSiren: false),
                       .photo)
        XCTAssertEqual(MonitoringEngine.captureModeForNow(configured: .untilClear, sirenResponse: false,
                                                          sirenSounding: false, escalationForcesSiren: false),
                       .untilClear, "Alert/Stealth keep the configured clip — no alarm is waiting on it")
        XCTAssertEqual(MonitoringEngine.captureModeForNow(configured: .clip5, sirenResponse: false,
                                                          sirenSounding: true, escalationForcesSiren: false),
                       .photo, "a sounding alarm always collapses clips (the mic would silence it)")
        XCTAssertEqual(MonitoringEngine.captureModeForNow(configured: .untilClear, sirenResponse: false,
                                                          sirenSounding: false, escalationForcesSiren: true),
                       .photo, "a forced-siren escalation collapses clips too")
        XCTAssertEqual(MonitoringEngine.captureModeForNow(configured: .photo, sirenResponse: true,
                                                          sirenSounding: true, escalationForcesSiren: true),
                       .photo, "photo passes through untouched")
    }

    // MARK: - Guided Access across a disarm (BACKLOG 24b)

    // MARK: - Mic-less warm session during the siren (BACKLOG 17)

    private func needsReconfig(clips: Bool = true, wantClips: Bool = true,
                               micDropped: Bool = false, vision: Bool = true,
                               wantVision: Bool = true) -> Bool {
        CameraController.needsReconfiguration(isConfigured: true,
                                              configuredPosition: .front, wantPosition: .front,
                                              configuredForClips: clips, wantClips: wantClips,
                                              configuredVision: vision, wantVision: wantVision,
                                              micDropped: micDropped)
    }

    /// The failure this guards is silent and durable: a session whose mic was dropped for a
    /// siren matches a correct clip session on every other field, so without the `micDropped`
    /// check the reconfiguration is skipped and **every clip for the rest of the armed session
    /// records silently** — no error, no badge, nothing in the log. The evidence looks fine
    /// until someone plays it back.
    func testASessionThatLostItsMicMustRebuildBeforeRecordingClipsAgain() {
        XCTAssertFalse(needsReconfig(), "an untouched clip session is already correct")
        XCTAssertTrue(needsReconfig(micDropped: true),
                      "the mic has to come back before the next clip")
    }

    /// A stills session never held a mic, so a dropped mic is not a reason to tear it down —
    /// that would mean an extra reconfiguration on every still capture after an alarm.
    func testStillsDoNotRebuildJustBecauseTheMicWasDropped() {
        XCTAssertFalse(needsReconfig(clips: false, wantClips: false, micDropped: true))
    }

    /// The pre-existing reasons to rebuild must keep working alongside the new one.
    func testPositionModeAndVisionChangesStillForceAReconfiguration() {
        XCTAssertTrue(CameraController.needsReconfiguration(isConfigured: false,
                                                            configuredPosition: .front, wantPosition: .front,
                                                            configuredForClips: true, wantClips: true,
                                                            configuredVision: true, wantVision: true,
                                                            micDropped: false),
                      "an unconfigured session always needs building")
        XCTAssertTrue(CameraController.needsReconfiguration(isConfigured: true,
                                                            configuredPosition: .front, wantPosition: .back,
                                                            configuredForClips: true, wantClips: true,
                                                            configuredVision: true, wantVision: true,
                                                            micDropped: false),
                      "camera position")
        XCTAssertTrue(needsReconfig(clips: false, wantClips: true), "stills -> clips")
        XCTAssertTrue(needsReconfig(vision: false, wantVision: true), "vision tap toggled on")
    }

    // MARK: - Bounded camera warm-up (34's warmUp hardening)

    /// `AVCaptureSession.startRunning()` can block with no bound, and the trigger path
    /// awaits warm-up — so an unbounded wait is the H10 wedge shape: `isHandlingTrigger`
    /// stuck, detection dead until disarm. The deadline helper is deliberately not a task
    /// group (a group awaits every child, so it would hang exactly as long as the stuck
    /// operation it exists to cut); the second assertion is the test that matters — the
    /// timeout must return promptly even though the operation never does.
    func testWithDeadlineReturnsFastResultsAndCutsHungOperations() async {
        let value = try? await EvidenceCapturePipeline.withDeadline(1.0) { 42 }
        XCTAssertEqual(value, 42, "a prompt operation passes through untouched")

        let started = Date()
        do {
            _ = try await EvidenceCapturePipeline.withDeadline(0.05) { () -> Int in
                try? await Task.sleep(nanoseconds: 5_000_000_000)   // a warm-up that hangs
                return 0
            }
            XCTFail("a hung operation must not return a value")
        } catch {
            XCTAssertLessThan(Date().timeIntervalSince(started), 2,
                              "the deadline cuts the wait — the pipeline never wedges on it")
        }
    }

    /// An unmatched late callback retains the original bytes without assigning them to
    /// a replacement recording. Confirm the controller queue drained before inspecting it.
    func testALateClipCallbackRetainsUnclaimedEvidence() async throws {
        let controller = CameraController()
        let stray = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: stray) }
        let original = Data("stale clip".utf8)
        try original.write(to: stray)
        controller.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: stray,
                              from: [], error: nil)
        await controller.shutDownAndWait()
        XCTAssertEqual(try Data(contentsOf: stray), original,
                       "an unknown destination is not permission to destroy evidence")
    }

    /// The device failure of 2026-08-26, pinned as the invariant it broke: the shape the
    /// session is *warmed* to and the shape a capture *uses* must agree, or every trigger
    /// rebuilds the session twice. That rebuild attaches a mic, attaching a mic seizes the
    /// app's audio session, and seizing it interrupts the siren — heard as an alarm dying
    /// every few seconds and restarting itself. No single function was wrong; the two
    /// decisions simply disagreed, which is why nothing local could have caught it.
    func testTheWarmedShapeMatchesTheShapeACaptureWillUseDuringAnAlarm() {
        let configured = CaptureMode.clip5
        let duringAlarm = MonitoringEngine.captureModeForNow(configured: configured,
                                                             sirenResponse: true, sirenSounding: true,
                                                             escalationForcesSiren: false)
        XCTAssertEqual(duringAlarm, .photo, "an alarm always captures stills")

        func rebuildNeeded(warmedForClips: Bool) -> Bool {
            CameraController.needsReconfiguration(isConfigured: true,
                                                  configuredPosition: .front, wantPosition: .front,
                                                  configuredForClips: warmedForClips,
                                                  wantClips: duringAlarm.isClip,
                                                  configuredVision: true, wantVision: true,
                                                  micDropped: false)
        }
        XCTAssertTrue(rebuildNeeded(warmedForClips: configured.isClip),
                      "warming for the configured mode means a rebuild on every single trigger")
        XCTAssertFalse(rebuildNeeded(warmedForClips: duringAlarm.isClip),
                       "warming for the mode the capture will use means no rebuild at all")
    }

    /// Reported on device 2026-08-26: a phone set face down during the 15 s grace countdown
    /// locked itself, suspended the app, and left calibration half-finished — it resumed only
    /// when picked up again. Auto-lock was only disabled once the watch went live, and the
    /// arming flow is precisely when the owner is told to put the phone down and walk away.
    /// The countdown is wall-clock driven and self-corrects, but calibration samples
    /// continuously and needs the process alive, so the watch simply never started while the
    /// owner believed it had. Guided Access doesn't help — it pins the app to the foreground,
    /// not the display on.
    func testEveryStateBeforeArmedAlsoKeepsTheDeviceAwake() {
        XCTAssertTrue(MonitoringEngine.keepsDeviceAwake(.arming),
                      "the grace countdown is exactly when the phone is set down untouched")
        XCTAssertTrue(MonitoringEngine.keepsDeviceAwake(.calibrating),
                      "calibration cannot survive the app being suspended")
        XCTAssertTrue(MonitoringEngine.keepsDeviceAwake(.guidedAccessCheck))
        XCTAssertTrue(MonitoringEngine.keepsDeviceAwake(.armed))
        XCTAssertTrue(MonitoringEngine.keepsDeviceAwake(.triggered))
    }

    /// And the other half: disarmed must hand auto-lock back, or the app quietly holds the
    /// display awake for the rest of the day.
    func testDisarmedReleasesTheDevice() {
        XCTAssertFalse(MonitoringEngine.keepsDeviceAwake(.disarmed))
    }

    // MARK: - Arming must not snapshot an unresolved entitlement (review finding 2)

    /// `beginArming` snapshots `armedPro` for the whole session, and `ProEntitlements.status`
    /// starts `.free` while StoreKit resolves. Arming inside that window produced a session with
    /// no Sound, no Vision, no multi-cam and short clips — for its entire duration, even though
    /// entitlement resolved milliseconds later, and with nothing on screen to say so. The owner
    /// had paid for features that simply did not run that night.
    func testArmingWaitsForTheEntitlementCheck() {
        XCTAssertTrue(MonitoringEngine.armingBlockedByEntitlementCheck(entitlementResolved: false),
                      "a session must never be snapshotted from a half-known entitlement")
        XCTAssertFalse(MonitoringEngine.armingBlockedByEntitlementCheck(entitlementResolved: true))
    }

    /// The same rule on the real path: a tap on ARM before the Pro check answers is refused, and
    /// once it answers the same tap arms. The rule was tested; no test tapped ARM with the check
    /// unanswered (test-suite audit, ME61).
    func testATapOnArmBeforeTheProCheckAnswersIsRefused() {
        let entitlements = ProEntitlements.unresolvedForTesting()
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: EventStore(),
                                                          cloud: CloudExfiltrator(), camera: CameraController(),
                                                          entitlements: entitlements))
        engine.beginArming()
        XCTAssertEqual(engine.state, .disarmed, "refused while the check is unanswered")
        entitlements.resolveForTesting(as: .free)
        engine.beginArming()
        XCTAssertEqual(engine.state, .guidedAccessCheck, "the same tap arms once it answers")
        engine.disarm()
    }

    // MARK: - Background push reports what actually happened (review finding 6)

    /// The AppDelegate used to post a notification and call the completion handler with
    /// `.newData` in the same breath, before the fetch had started. Two problems: it claimed
    /// success for work that might fail, and it told iOS the background work was finished while
    /// it was still running — leaving the system free to suspend the app mid-copy, which is the
    /// one thing this push exists to prevent.
    func testPushReportsFailureOnlyForAQueryThatActuallyFailed() {
        XCTAssertEqual(MonitoringEngine.pushResult(pro: true, fetchFailed: true, added: 0), .failed,
                       "a query that could not run is not 'no data'")
        XCTAssertEqual(MonitoringEngine.pushResult(pro: true, fetchFailed: false, added: 2), .newData)
        XCTAssertEqual(MonitoringEngine.pushResult(pro: true, fetchFailed: false, added: 0), .noData,
                       "a successful pull that found nothing new is not a failure")
    }

    /// A free-tier device never pulls, so there is nothing to report as failed — reporting
    /// `.failed` there would train iOS to back off a push that is working exactly as intended.
    func testFreeTierPushIsNoDataRatherThanAFailure() {
        XCTAssertEqual(MonitoringEngine.pushResult(pro: false, fetchFailed: true, added: 0), .noData)
        XCTAssertEqual(MonitoringEngine.pushResult(pro: false, fetchFailed: false, added: 0), .noData)
    }

    // MARK: - Notification-tap routing (owner ask, 2026-08-30)

    /// Only tamper alerts deep-link to the Event Log. Every CloudKit push carries the "ck"
    /// payload; the trial-end local notification does not, and routing it to a PIN gate
    /// over the log would be a confusing answer to "your trial ended".
    func testOnlyCloudKitPushesRouteToTheEventLog() {
        XCTAssertTrue(AppDelegate.isTamperAlert(userInfo: ["ck": ["ce": 2]]),
                      "a CloudKit push is a tamper alert")
        XCTAssertFalse(AppDelegate.isTamperAlert(userInfo: [:]),
                       "the trial-end local notification opens the app normally")
        XCTAssertFalse(AppDelegate.isTamperAlert(userInfo: ["aps": ["alert": "x"]]))
    }

    // MARK: - Push-failure response (32.R1 / ADR 0001)

    /// Go loud only on evidence of interference; a refusal (iCloud answered: quota, auth,
    /// schema, key reset) is surfaced, never sirened — a full iCloud used to sound the
    /// permanent blackout siren in the owner's absence.
    func testPushFailureGoesLoudOnlyForNetworkClassFailures() {
        XCTAssertEqual(MonitoringEngine.pushFailureResponse(
            syncState: .localOnly, isStateChange: false, interference: true,
            jammingResponse: true, connectionSeenWhileArmed: true, online: true, watching: true),
            .goLoud)
        XCTAssertEqual(MonitoringEngine.pushFailureResponse(
            syncState: .localOnly, isStateChange: false, interference: false,
            jammingResponse: true, connectionSeenWhileArmed: true, online: true, watching: true),
            .surfaceRefusal, "a refusal reached the server — nothing is jammed")
        XCTAssertEqual(MonitoringEngine.pushFailureResponse(
            syncState: .localOnly, isStateChange: false, interference: false,
            jammingResponse: false, connectionSeenWhileArmed: false, online: true, watching: false),
            .surfaceRefusal, "a disarmed retry that finds a full iCloud still tells the owner")
        XCTAssertEqual(MonitoringEngine.pushFailureResponse(
            syncState: .localOnly, isStateChange: false, interference: true,
            jammingResponse: true, connectionSeenWhileArmed: false, online: true, watching: true),
            .stayQuiet, "the canary conditions still gate the network class")
        XCTAssertEqual(MonitoringEngine.pushFailureResponse(
            syncState: .pending, isStateChange: false, interference: nil,
            jammingResponse: true, connectionSeenWhileArmed: true, online: true, watching: true),
            .stayQuiet, "anything short of a terminal local-only failure is not observed failure")
        XCTAssertEqual(MonitoringEngine.pushFailureResponse(
            syncState: .localOnly, isStateChange: true, interference: true,
            jammingResponse: true, connectionSeenWhileArmed: true, online: true, watching: true),
            .stayQuiet, "state-change records never drive the tamper response")
        XCTAssertEqual(MonitoringEngine.pushFailureResponse(
            syncState: .localOnly, isStateChange: false, interference: nil,
            jammingResponse: true, connectionSeenWhileArmed: true, online: true, watching: true),
            .stayQuiet, "no classification, no escalation — only evidence may go loud")
    }

    // MARK: - One not-yet-synced lifecycle for evidence and audit rows (BACKLOG 37)

    /// Owner's decision, 2026-08-29: offline, a media event walks Syncing… → Local only →
    /// synced on reconnect, while an arm/disarm row parked on Syncing… forever — the same
    /// underlying truth, two renderings. Audit records adopt the media lifecycle: a failed
    /// push lands `.localOnly`; `.pending` stays the birth/in-flight state. The Event Log's
    /// "not yet synced" banner is the aggregate reassurance and keys on `!= .synced`, which
    /// spans both states — and the go-loud exclusion for state records is pinned separately
    /// (see "state-change records never drive the tamper response" above).
    func testAFailedStatePushLandsLocalOnlyLikeEvidenceDoes() {
        XCTAssertEqual(MonitoringEngine.stateChangeSyncState(pushed: true), .synced)
        XCTAssertEqual(MonitoringEngine.stateChangeSyncState(pushed: false), .localOnly,
                       "an offline audit row goes red like the media row beside it — never parked on Syncing… forever")
    }

    // MARK: - The camera ask under Guided Access (item 69, leg 11 on 40)

    func testTheCameraAskIsReportedBlockedOnlyUnderGuidedAccessWhenNeededAndNeverAsked() {
        typealias Engine = MonitoringEngine
        XCTAssertTrue(Engine.cameraAskBlocked(guidedAccessOn: true, cameraNeeded: true, undetermined: true))
        XCTAssertFalse(Engine.cameraAskBlocked(guidedAccessOn: false, cameraNeeded: true, undetermined: true), "the ARM tap asked")
        XCTAssertFalse(Engine.cameraAskBlocked(guidedAccessOn: true, cameraNeeded: false, undetermined: true), "nothing needs the camera")
        XCTAssertFalse(Engine.cameraAskBlocked(guidedAccessOn: true, cameraNeeded: true, undetermined: false), "already answered")
    }

    // MARK: - Brightness after a watch (item 69, leg 3 on 40)

    func testARestoreNeverLeavesTheScreenBelowTheFloor() {
        XCTAssertEqual(MonitoringEngine.restoredBrightness(previous: 0.1), 0.4, "a dim pre-arm level is floored")
        XCTAssertEqual(MonitoringEngine.restoredBrightness(previous: 0.4), 0.4)
        XCTAssertEqual(MonitoringEngine.restoredBrightness(previous: 0.85), 0.85, "a bright level is kept")
    }

    // MARK: - The camera prompt on the ARM tap (item 69)

    func testTheCameraPromptIsDueOnlyWhenNeededNeverAskedAndNotUnderGuidedAccess() {
        XCTAssertTrue(CameraController.cameraPromptIsDue(cameraNeeded: true, undetermined: true, guidedAccessOn: false))
        XCTAssertFalse(CameraController.cameraPromptIsDue(cameraNeeded: true, undetermined: false, guidedAccessOn: false), "already answered")
        XCTAssertFalse(CameraController.cameraPromptIsDue(cameraNeeded: false, undetermined: true, guidedAccessOn: false), "capture and Vision both off")
        XCTAssertFalse(CameraController.cameraPromptIsDue(cameraNeeded: true, undetermined: true, guidedAccessOn: true),
                       "under Guided Access iOS cannot show the alert and counts the request as a refusal (42, leg 7)")
    }

    // MARK: - The lens a trigger uses (item 69)

    /// Auto follows orientation, Rear switches to the front lens on a screen touch, Front and
    /// Both are as set.
    func testResolvedCaptureCameraFollowsOrientationForAutoAndTouchForRear() {
        typealias Engine = MonitoringEngine
        XCTAssertEqual(Engine.resolvedCaptureCamera(choice: .auto, faceDown: true, touched: false), .rear)
        XCTAssertEqual(Engine.resolvedCaptureCamera(choice: .auto, faceDown: false, touched: false), .front)
        XCTAssertEqual(Engine.resolvedCaptureCamera(choice: .auto, faceDown: true, touched: true), .rear,
                       "a face-down phone cannot be touched; orientation decides for Auto")
        XCTAssertEqual(Engine.resolvedCaptureCamera(choice: .rear, faceDown: false, touched: false), .rear)
        XCTAssertEqual(Engine.resolvedCaptureCamera(choice: .rear, faceDown: true, touched: false), .rear)
        XCTAssertEqual(Engine.resolvedCaptureCamera(choice: .rear, faceDown: false, touched: true), .front,
                       "a touched screen faces the toucher")
        XCTAssertEqual(Engine.resolvedCaptureCamera(choice: .front, faceDown: true, touched: false), .front)
        XCTAssertEqual(Engine.resolvedCaptureCamera(choice: .both, faceDown: true, touched: true), .both)
    }

    // MARK: - Microphone-warning scope (34-review H12)

    /// The mic-denied warning must fire for clip capture too, not only for the Sound
    /// tripwire — with Sound off and clips on, a denied mic used to mean silent clips with
    /// no warning anywhere.
    func testMicWarningCoversClipCaptureNotOnlyTheSoundTripwire() {
        XCTAssertTrue(MonitoringEngine.micPermissionMatters(audioSensorOn: true,
                                                            cameraOn: false, captureIsClip: false))
        XCTAssertTrue(MonitoringEngine.micPermissionMatters(audioSensorOn: false,
                                                            cameraOn: true, captureIsClip: true),
                      "clips record audio; a denied mic makes them silent")
        XCTAssertFalse(MonitoringEngine.micPermissionMatters(audioSensorOn: false,
                                                             cameraOn: true, captureIsClip: false),
                       "photo capture never needs the microphone")
        XCTAssertFalse(MonitoringEngine.micPermissionMatters(audioSensorOn: false, cameraOn: true,
                                                             captureIsClip: true, multiCam: true),
                       "Both-mode clips carry no audio by design (31.F10) — a denied mic is not why, and the warning would mislead (eighth review, L9)")
        XCTAssertTrue(MonitoringEngine.micPermissionMatters(audioSensorOn: true, cameraOn: true,
                                                            captureIsClip: true, multiCam: true),
                      "the Sound tripwire's claim on the mic stands in every camera mode")
        XCTAssertFalse(MonitoringEngine.micPermissionMatters(audioSensorOn: false,
                                                             cameraOn: false, captureIsClip: true),
                       "no camera, no clip — nothing to warn about")
        XCTAssertFalse(MonitoringEngine.micPermissionMatters(audioSensorOn: false, cameraOn: true,
                                                             captureIsClip: true, clipAudioOn: false),
                       "clips without audio never need the microphone (item 69)")
        XCTAssertTrue(MonitoringEngine.clipAudioAllowed(setting: true, micGranted: true))
        XCTAssertFalse(MonitoringEngine.clipAudioAllowed(setting: true, micGranted: false),
                       "the setting alone never attaches an unauthorized mic")
        XCTAssertFalse(MonitoringEngine.clipAudioAllowed(setting: false, micGranted: true))
    }

    /// The 1.3 (41) crash: a clip session with the mic had no capture output at all, so the
    /// first `startRecording` threw. The shape is pure now: every clip session carries the movie
    /// output, the mic only rides along, and a stills session carries the photo output only.
    func testAClipSessionAlwaysCarriesTheMovieOutputWithOrWithoutTheMic() {
        let withMic = CameraController.sessionShape(forClips: true, wantsMic: true)
        XCTAssertEqual(withMic, .init(movieOutput: true, micInput: true, photoOutput: false))
        let silent = CameraController.sessionShape(forClips: true, wantsMic: false)
        XCTAssertEqual(silent, .init(movieOutput: true, micInput: false, photoOutput: false),
                       "no mic is never no output")
        let stills = CameraController.sessionShape(forClips: false, wantsMic: true)
        XCTAssertEqual(stills, .init(movieOutput: false, micInput: false, photoOutput: true),
                       "a stills session never carries the mic")
    }

    /// Item 69: a clip session may exist without the mic now, so the mic dimension of the
    /// reconfiguration decision is its own; the legacy callers (mic follows clips) still agree.
    func testReconfigurationFollowsTheMicDimensionSeparatelyFromClips() {
        XCTAssertTrue(CameraController.needsReconfiguration(isConfigured: true,
                                                            configuredPosition: .front, wantPosition: .front,
                                                            configuredForClips: true, wantClips: true,
                                                            configuredVision: false, wantVision: false,
                                                            micDropped: false,
                                                            configuredWithMic: false, wantMic: true),
                      "clip audio switched on since the session was built → rebuild with the mic")
        XCTAssertFalse(CameraController.needsReconfiguration(isConfigured: true,
                                                             configuredPosition: .front, wantPosition: .front,
                                                             configuredForClips: true, wantClips: true,
                                                             configuredVision: false, wantVision: false,
                                                             micDropped: true,
                                                             configuredWithMic: false, wantMic: false),
                       "a dropped mic that nobody wants back is no reason to rebuild")
    }

    // MARK: - Cadence-capture ownership (34-review H10)

    /// Blackout and flood-cadence captures are the expendable side of the pipeline: they
    /// yield to a running trigger capture — and to each other — never the reverse.
    func testCadenceCapturesYieldToTriggerCapturesAndToEachOther() {
        XCTAssertTrue(MonitoringEngine.mayRunCadenceCapture(handlingTrigger: false,
                                                            capturingUntilClear: false,
                                                            cadenceBusy: false))
        XCTAssertFalse(MonitoringEngine.mayRunCadenceCapture(handlingTrigger: true,
                                                             capturingUntilClear: false,
                                                             cadenceBusy: false))
        XCTAssertFalse(MonitoringEngine.mayRunCadenceCapture(handlingTrigger: false,
                                                             capturingUntilClear: true,
                                                             cadenceBusy: false))
        XCTAssertFalse(MonitoringEngine.mayRunCadenceCapture(handlingTrigger: false,
                                                             capturingUntilClear: false,
                                                             cadenceBusy: true),
                       "a blackout escalating mid-flood must not fire alongside the flood's still")
    }

    // MARK: - Capture-window trips (34-review M1)

    /// A tripwire firing while a photo/fixed-clip capture is running joins the in-flight
    /// event's record instead of being dropped — a grab-then-unplug must show the unplug.
    func testCaptureWindowTripsFoldInSortedAndDeduplicated() {
        XCTAssertEqual(MonitoringEngine.foldedSensors([.motion], adding: [.power, .motion]),
                       [.motion, .power], "new sensors join; duplicates don't")
        XCTAssertEqual(MonitoringEngine.foldedSensors([.motion], adding: []), [.motion])
        XCTAssertEqual(MonitoringEngine.foldedSensors([], adding: [.touch]), [.touch])
        XCTAssertEqual(MonitoringEngine.foldedSensors([.power, .motion], adding: [.audio]),
                       [.audio, .motion, .power], "result keeps the canonical sorted order")
    }

    // MARK: - Device-label bounds (34 review, 1.2)

    /// The label rides in every cloud record and alert, so it is bounded at the source.
    func testDeviceLabelIsTrimmedBoundedAndFallsBack() {
        XCTAssertEqual(MonitoringEngine.sanitizedDeviceLabel("  Desk iPhone  ", fallback: "iPhone"),
                       "Desk iPhone")
        XCTAssertEqual(MonitoringEngine.sanitizedDeviceLabel("", fallback: "iPhone"), "iPhone")
        XCTAssertEqual(MonitoringEngine.sanitizedDeviceLabel(String(repeating: "x", count: 200),
                                                             fallback: "iPhone").count, 40)
    }

    // MARK: - Notification health (34.H7)

    /// A device that cannot SHOW the cross-device alert must say so — but only when the
    /// feature is in play: the sending side needs no notification permission at all.
    /// Item 69: the prompt is offered only on a device that would show the alert, and only
    /// while iOS has never been asked.
    func testTheNotificationsPromptIsOfferedOnlyToAReceivingDeviceNeverAsked() {
        typealias Engine = MonitoringEngine
        func due(auth: Bool = true, alerts: Bool = true, pro: Bool = true, cloud: Bool = true,
                 other: Bool = true, hidden: Bool = false) -> Bool {
            Engine.notificationAskIsDue(authUndetermined: auth, notifyOtherDevices: alerts, pro: pro,
                                        cloudReady: cloud, otherDeviceSeen: other, hidden: hidden)
        }
        XCTAssertTrue(due())
        XCTAssertFalse(due(auth: false), "already answered")
        XCTAssertFalse(due(alerts: false), "alerts off")
        XCTAssertFalse(due(pro: false), "no Pro, no alerts")
        XCTAssertFalse(due(cloud: false), "no iCloud, nothing to receive")
        XCTAssertFalse(due(other: false), "no other device's evidence has arrived — the single-device majority never sees the ask")
        XCTAssertFalse(due(hidden: true), "the owner tapped Hide; Settings → iCloud keeps the ask")
    }

    func testNotificationNoticeFiresOnlyWhenAlertsAreInPlayAndBroken() {
        XCTAssertNotNil(MonitoringEngine.notificationNotice(
            authDenied: true, registrationFailed: false, notifyOtherDevices: true, pro: true))
        XCTAssertNotNil(MonitoringEngine.notificationNotice(
            authDenied: false, registrationFailed: true, notifyOtherDevices: true, pro: true))
        XCTAssertNil(MonitoringEngine.notificationNotice(
            authDenied: false, registrationFailed: false, notifyOtherDevices: true, pro: true),
            "healthy is silent")
        XCTAssertNil(MonitoringEngine.notificationNotice(
            authDenied: true, registrationFailed: true, notifyOtherDevices: false, pro: true),
            "feature off — there is no alert to miss")
        XCTAssertNil(MonitoringEngine.notificationNotice(
            authDenied: true, registrationFailed: true, notifyOtherDevices: true, pro: false),
            "free tier has no cross-device push")
        XCTAssertTrue(MonitoringEngine.notificationNotice(
            authDenied: true, registrationFailed: true, notifyOtherDevices: true, pro: true)!
            .contains("Notifications are off"),
            "denied permission outranks a registration failure — it is the one the owner can fix")
    }

    // MARK: - Cloud-retention cadence (32.R2)

    /// R3-9: success keeps the ~daily cadence, but a FAILED attempt retries after a short
    /// backoff instead of waiting the full day — the old single stamp was written before
    /// the purge and discarded the result, so one transient failure suppressed retries
    /// ~20 h against the owner's policy intent. Never a hot loop: every attempt backs off.
    func testAutoPurgeCadenceSeparatesSuccessFromAttempt() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(MonitoringEngine.autoPurgeDue(lastSuccess: nil, lastAttempt: nil, now: now),
                      "first run is due")
        XCTAssertFalse(MonitoringEngine.autoPurgeDue(lastSuccess: now.addingTimeInterval(-3600),
                                                     lastAttempt: now.addingTimeInterval(-3600), now: now),
                       "succeeded an hour ago — the daily cadence holds")
        XCTAssertTrue(MonitoringEngine.autoPurgeDue(lastSuccess: now.addingTimeInterval(-21 * 3600),
                                                    lastAttempt: now.addingTimeInterval(-21 * 3600), now: now),
                      "a day since success — due")
        XCTAssertFalse(MonitoringEngine.autoPurgeDue(lastSuccess: now.addingTimeInterval(-21 * 3600),
                                                     lastAttempt: now.addingTimeInterval(-300), now: now),
                       "failed five minutes ago — backed off, never a hot loop")
        XCTAssertTrue(MonitoringEngine.autoPurgeDue(lastSuccess: now.addingTimeInterval(-21 * 3600),
                                                    lastAttempt: now.addingTimeInterval(-2 * 3600), now: now),
                      "failed two hours ago — retry due; a failure must not cost the full day")
        XCTAssertFalse(MonitoringEngine.autoPurgeDue(lastSuccess: nil,
                                                     lastAttempt: now.addingTimeInterval(-300), now: now),
                       "even with no success ever, a fresh attempt backs off")
    }

    // MARK: - Dry-run entitlement snapshot (32.R3)

    /// `startDryRun` snapshots Pro (so an in-trial user's Pro rows work in Test Sensors), but
    /// nothing cleared it — and a dry run requires being disarmed, so no `disarm()` follows to
    /// clear it either. The stale snapshot kept `cloudAllowed` true after a trial lapsed,
    /// letting a connectivity flap re-establish the push subscription for a now-free user —
    /// the same class of leak the disarm path already closed (P-01). Since BACKLOG 290 the answer
    /// is the visit's own, and not even lent while it is open (`Item290ArmedMovesTests`).
    func testTestSensorsReleasesItsProSnapshotWhenItEnds() {
        let engine = makeEngine()
        engine.startDryRun()
        XCTAssertEqual(engine.testSensorsVisit?.pro, true, "the dry run runs with the owner's real entitlement")
        engine.stopDryRun()
        XCTAssertNil(engine.testSensorsVisit, "the Pro snapshot must not outlive the dry run")
        XCTAssertFalse(engine.armedPro)
    }

    // MARK: - Interruption cause (BACKLOG 53)

    private static let armedMarkerKey = "com.malinois.armedSession.brightness"
    private static let armedBootTimeKey = "com.malinois.armedSession.bootTime"
    private static let armedBootStampAtKey = "com.malinois.armedSession.bootStampAt"

    private static let backgroundLapseLoggedKey = "com.malinois.armed.backgroundLapseLogged"

    /// Launches a fresh engine against an armed marker left by a "previous" session and
    /// returns the interruption record it logs. `stamp` is what that session planted beside
    /// the marker; nil is a marker from a build before the stamp existed. `lapseLogged` is
    /// the session having already logged a background lapse before it ended.
    private func relaunchAfterInterruption(stamp: BootStamp?, lapseLogged: Bool = false) -> Event? {
        clearRecoveryDefaults()
        let defaults = UserDefaults.standard
        defaults.set(0.5, forKey: Self.armedMarkerKey)
        if lapseLogged { defaults.set(true, forKey: Self.backgroundLapseLoggedKey) }
        if let stamp {
            defaults.set(stamp.bootTime, forKey: Self.armedBootTimeKey)
            defaults.set(stamp.takenAt, forKey: Self.armedBootStampAtKey)
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisInterruption-" + UUID().uuidString, isDirectory: true)
        let classFolder = EventStore.rootOverrideForTesting
        EventStore.rootOverrideForTesting = root
        defer {
            EventStore.rootOverrideForTesting = classFolder   // the class tearDown removes that one (item 84)
            try? FileManager.default.removeItem(at: root)
            defaults.removeObject(forKey: Self.armedMarkerKey)
            defaults.removeObject(forKey: Self.backgroundLapseLoggedKey)
            clearRecoveryDefaults()
        }
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(), entitlements: ProEntitlements.unresolvedForTesting()))
        XCTAssertEqual(engine.state, .disarmed, "the owed re-arm defers behind the entitlement gate")
        XCTAssertNil(defaults.object(forKey: Self.armedBootTimeKey), "the stamp is consumed with the marker")
        XCTAssertNil(defaults.object(forKey: Self.armedBootStampAtKey))
        return store.events.first { $0.interrupted == true }
    }

    /// A marker whose stamp belongs to another boot — here one that had already been up for
    /// 399 days, so neither its boot time nor its uptime can be this boot's — reads as the
    /// device having restarted while armed.
    func testCrashRecoveryNamesARestartWhenTheStampIsFromAnotherBoot() throws {
        let now = Date().timeIntervalSince1970
        let anotherBoot = BootStamp(bootTime: now - 400 * 86_400, takenAt: now - 86_400)
        let record = try XCTUnwrap(relaunchAfterInterruption(stamp: anotherBoot))
        XCTAssertEqual(record.interruptionCause, InterruptionCause.rebooted.rawValue)
    }

    /// A marker stamped on THIS boot means the app alone was ended.
    func testCrashRecoveryNamesAnAppEndingWhenTheStampIsFromThisBoot() throws {
        let record = try XCTUnwrap(relaunchAfterInterruption(stamp: BootStamp.current()))
        XCTAssertEqual(record.interruptionCause, InterruptionCause.terminated.rawValue)
    }

    /// Found on the Air (item 53, leg 1, 2026-09-02): without Guided Access, the force-restart's
    /// side-button press backgrounds the session first, so a lapse record is written — and the
    /// launch-time rule that suppresses "the same lapse's tail" swallowed the restart with it.
    /// A restart is new information the lapse record cannot carry; it is recorded regardless.
    func testARestartIsRecordedEvenAfterABackgroundLapse() throws {
        let now = Date().timeIntervalSince1970
        let anotherBoot = BootStamp(bootTime: now - 400 * 86_400, takenAt: now - 86_400)
        let record = try XCTUnwrap(relaunchAfterInterruption(stamp: anotherBoot, lapseLogged: true),
                                   "the restart must be recorded even though the lapse already was")
        XCTAssertEqual(record.interruptionCause, InterruptionCause.rebooted.rawValue)
    }

    /// The suppression itself stays: a lapse followed by the app simply being ended is one
    /// interruption, one record (32.R6) — the launch writes nothing.
    func testAnAppEndingAfterABackgroundLapseStaysOneRecord() {
        XCTAssertNil(relaunchAfterInterruption(stamp: BootStamp.current(), lapseLogged: true),
                     "the same lapse's tail is not a second record")
        XCTAssertNil(relaunchAfterInterruption(stamp: nil, lapseLogged: true),
                     "nor is an unclassified ending")
    }

    /// The rule behind both, in the start's table (`SavedSession.Found.outcome`), as a truth table.
    func testRelaunchInterruptionRule() {
        func isRecorded(_ cause: InterruptionCause?, lapseAlreadyLogged: Bool) -> Bool {
            SavedSession.Found(armed: 0.5, leftScreen: lapseAlreadyLogged, cause: cause).outcome.record == .stop
        }
        XCTAssertTrue(isRecorded(nil, lapseAlreadyLogged: false))
        XCTAssertTrue(isRecorded(.terminated, lapseAlreadyLogged: false))
        XCTAssertTrue(isRecorded(.rebooted, lapseAlreadyLogged: true))
        XCTAssertFalse(isRecorded(.terminated, lapseAlreadyLogged: true))
        XCTAssertFalse(isRecorded(nil, lapseAlreadyLogged: true))
    }

    /// A marker with no stamp — left by a build before 53 — stays a bare interruption.
    func testCrashRecoveryLeavesAPreStampMarkerUnclassified() throws {
        let record = try XCTUnwrap(relaunchAfterInterruption(stamp: nil))
        XCTAssertEqual(record.interrupted, true)
        XCTAssertNil(record.interruptionCause)
    }

    // MARK: - The entitlement-resolution hook (fifth review, round 3)

    // The persisted recovery contract, spelled out deliberately: renaming a key on disk would
    // strand real users' owed re-arms, so a test that breaks on a rename is a feature.
    private static let pendingReArmKey = "com.malinois.recovery.pendingReArm"
    private static let recoveryTimeKey = "com.malinois.recovery.lastAt"
    private static let recoveryInProgressKey = "com.malinois.recovery.inProgress"

    private func clearRecoveryDefaults() {
        for key in [Self.pendingReArmKey, Self.recoveryTimeKey, Self.recoveryInProgressKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Round 3 of the fifth review: the engine is built inside the app's synchronous
    /// construction chain, so the entitlement check has NEVER resolved when the crash-recovery
    /// re-arm first runs — the 31.F2 gate defers it, and nothing deterministic re-ran it (the
    /// scene-activation pass merely races StoreKit; the sure path was an app switch). The hook
    /// releases the owed re-arm the moment the check resolves, so SECURITY.md's promise —
    /// "re-protects itself with a visible, cancellable grace countdown" — holds on the launch
    /// that matters, with the app simply left foregrounded.
    func testAnOwedReArmFiresOnceTheEntitlementCheckResolves() {
        clearRecoveryDefaults()
        defer { clearRecoveryDefaults() }
        UserDefaults.standard.set(true, forKey: Self.pendingReArmKey)

        let entitlements = ProEntitlements.unresolvedForTesting()
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: EventStore(),
                                                          cloud: CloudExfiltrator(), camera: CameraController(),
                                                          entitlements: entitlements))
        XCTAssertEqual(engine.state, .disarmed,
                       "unresolved check — the launch-time attempt defers behind the 31.F2 gate")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: Self.pendingReArmKey),
                      "a deferred attempt must not consume the owed flag")

        entitlements.resolveForTesting(as: .free)   // recovery is not Pro-gated

        let deadline = Date().addingTimeInterval(2)
        while engine.state == .disarmed && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(engine.state, .arming,
                       "the countdown starts the moment the gate opens — no app switch needed")
        XCTAssertTrue(engine.armWasAutoRecovered,
                      "it is the crash-recovery arm, so cancelling it requires the PIN (R-04)")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: Self.pendingReArmKey),
                       "the attempt consumes the owed flag")
        engine.disarm()   // cancelArming() correctly refuses an auto-recovered arm (R-04)
    }

    /// The hook's guard, pinned: resolution with nothing owed must change nothing — it can
    /// never become "arm on every launch". (Its other job, the pending-evidence retry, is
    /// deliberately kicked either way and no-ops off Pro.)
    func testResolutionWithNoReArmOwedDoesNotArm() {
        clearRecoveryDefaults()
        defer { clearRecoveryDefaults() }
        let entitlements = ProEntitlements.unresolvedForTesting()
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: EventStore(),
                                                          cloud: CloudExfiltrator(), camera: CameraController(),
                                                          entitlements: entitlements))
        entitlements.resolveForTesting(as: .free)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(engine.state, .disarmed, "no owed re-arm — resolution alone must not arm")
        // Every attempt stamps its time before the crash-loop guard reads the last one, so the
        // stamp also shows an attempt the guard held back, which leaves the state alone. (With the
        // owed check removed, an engine an earlier test left behind once re-armed first, and its
        // stamp held this engine's attempt back: the state check alone passed. Test-suite audit,
        // ME206; the shared tearDown now lets such an answer land in its own test.)
        XCTAssertEqual(UserDefaults.standard.double(forKey: Self.recoveryTimeKey), 0, "no re-arm was even attempted")
    }

    /// An engine whose Pro check resolves at once, with a re-arm owed.
    private func engineWithOwedReArm(lastAttemptSecondsAgo: TimeInterval? = nil) -> MonitoringEngine {
        UserDefaults.standard.set(true, forKey: Self.pendingReArmKey)
        if let ago = lastAttemptSecondsAgo {
            UserDefaults.standard.set(Date().timeIntervalSince1970 - ago, forKey: Self.recoveryTimeKey)
        }
        let entitlements = ProEntitlements.unresolvedForTesting()
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: EventStore(),
                                                          cloud: CloudExfiltrator(), camera: CameraController(),
                                                          entitlements: entitlements))
        entitlements.resolveForTesting(as: .free)
        let deadline = Date().addingTimeInterval(1)
        while engine.state == .disarmed && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return engine
    }

    /// R-04 on the real path: a crash-recovery arm is not the owner's, so Cancel must not end it
    /// (a thief who crashed the app would just tap it); only a disarm, behind the PIN, does. No
    /// test cancelled an automatic re-arm before (test-suite audit, ME64).
    func testAnAutomaticReArmCannotBeCancelledWithoutThePIN() {
        clearRecoveryDefaults()
        defer { clearRecoveryDefaults() }
        let engine = engineWithOwedReArm()
        XCTAssertEqual(engine.state, .arming, "the owed re-arm runs")
        XCTAssertTrue(engine.armWasAutoRecovered)
        engine.cancelArming()
        XCTAssertEqual(engine.state, .arming, "Cancel does not end an automatic re-arm")
        XCTAssertFalse(engine.eventStore.events.contains { $0.stateChange == "armingCancelled" }, "and records no cancel")
        engine.disarm()
        XCTAssertEqual(engine.state, .disarmed)
    }

    /// The crash-loop guard on the real path: a re-arm owed ten seconds after the last attempt
    /// is held back (the armed state itself is crashing the app), and the owed flag is spent,
    /// so it does not loop. The rule is testCrashLoopGuardOnlyTripsOnRapidRepeatAttempts's; this
    /// is the re-arm's use of it (test-suite audit, ME77).
    func testAReArmMomentsAfterTheLastOneIsHeldBackAsACrashLoop() {
        clearRecoveryDefaults()
        defer { clearRecoveryDefaults() }
        let engine = engineWithOwedReArm(lastAttemptSecondsAgo: 10)
        XCTAssertEqual(engine.state, .disarmed, "a second re-arm inside the window stays put")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: Self.pendingReArmKey), "and the owed flag is spent")
        engine.disarm()
    }

    // MARK: - Covert black must not reach the arming countdown (device pass, 2026-08-29)

    /// Found on device the first time the entitlement-resolution hook made the recovery
    /// countdown actually appear at cold launch: the scene-activation refresh landed
    /// mid-countdown and applied the covert ladder's black — `refreshBrightness` gated on
    /// `state.isActive`, which includes `.arming` — so the "visible, cancellable" cancel
    /// window (V-04) rendered at minimum backlight. Latent on the app-switch recovery path
    /// all along; a manual arm never hits it only because nothing happens to trigger the
    /// refresh mid-countdown (a slow camera warm-up finishing after the Guided Access
    /// confirmation could). Covert enforcement belongs to the covert screen.
    ///
    /// Pinned as a pure rule, deliberately narrower than `isActive` (which drives the
    /// app-switcher cover and answers a different question) — conflating the two is exactly
    /// what dimmed the countdown. An end-to-end simulator test is not constructible:
    /// `UIScreen.main.brightness` is inert there (the setter no-ops and the getter reads a
    /// constant 0.5), so the device observation above is the failing case of record, per the
    /// house rule for surfaces the OS owns.
    func testCovertBrightnessEnforcementAppliesOnlyToTheCovertScreen() {
        XCTAssertTrue(MonitoringEngine.enforcesCovertBrightness(.armed))
        XCTAssertTrue(MonitoringEngine.enforcesCovertBrightness(.triggered))
        XCTAssertFalse(MonitoringEngine.enforcesCovertBrightness(.disarmed))
        XCTAssertFalse(MonitoringEngine.enforcesCovertBrightness(.guidedAccessCheck))
        XCTAssertFalse(MonitoringEngine.enforcesCovertBrightness(.arming),
                       "the grace countdown is the owner's cancel window (V-04)")
        XCTAssertFalse(MonitoringEngine.enforcesCovertBrightness(.calibrating))
    }

    /// The launch pull (owner, 2026-09-04): a fresh install asks iCloud for everything the local
    /// cap allows; a log with anything in it asks for one page.
    func testLaunchSyncLimitRestoresAnEmptyLogAndPagesOtherwise() {
        XCTAssertEqual(MonitoringEngine.launchSyncLimit(localEventCount: 0, cap: 500, page: 100), 500,
                       "empty: the records are in iCloud, not missing — fetch them all")
        XCTAssertEqual(MonitoringEngine.launchSyncLimit(localEventCount: 1, cap: 500, page: 100), 100)
        XCTAssertEqual(MonitoringEngine.launchSyncLimit(localEventCount: 499, cap: 500, page: 100), 100)
    }

    /// Owner follow-up (2026-10-11): Home said "Restoring your event log from iCloud…" during every
    /// launch pull. Only an empty log or an owed restore is a restore; any other launch pull is a
    /// routine check, and Home says so.
    func testLaunchPullIsARestoreOnlyForAnEmptyLogOrAnOwedRestore() {
        XCTAssertEqual(MonitoringEngine.launchPullKind(localEventCount: 0, restoreOwed: false), .restoring)
        XCTAssertEqual(MonitoringEngine.launchPullKind(localEventCount: 12, restoreOwed: true), .restoring)
        XCTAssertEqual(MonitoringEngine.launchPullKind(localEventCount: 12, restoreOwed: false), .checking,
                       "a routine launch pull is not a restore")
        XCTAssertEqual(MonitoringEngine.LaunchPullKind.restoring.homeLabel, "Restoring your event log from iCloud…")
        XCTAssertEqual(MonitoringEngine.LaunchPullKind.checking.homeLabel, "Checking iCloud for new events…")
    }

    /// The times the installed app runs on, each as README.md or SECURITY.md states it. Every test puts its own in their place, so
    /// none but this one would notice another number (BACKLOG 290, the audit's 37 to 39).
    func testTheShippedTimesAreTheOnesTheDocumentsState() {
        let shipped = EngineTiming.production
        XCTAssertEqual(shipped.blackoutDebounce, 30, "a lost network, on a phone lying still, before the alarm")
        XCTAssertEqual(shipped.stationaryWindow, 10, "no movement in the seconds before that alarm")
        XCTAssertEqual(shipped.tripwireOutageThreshold, 30, "Vision without its camera, before its entry")
        XCTAssertEqual(shipped.heartbeatInterval, 300, "an armed phone's heartbeat, and its check")
        XCTAssertEqual(shipped.warmUpDeadline, 8, "a camera started cold, which takes up to 2 s, before its photo is given up")
    }
}
