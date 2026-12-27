//
//  Item265CameraOwnershipTests.swift
//  MalinoisTests
//
//  BACKLOG item 265's group 2 (the design docs/design/camera-capture.md; ADR 0111), through the engine and the capture
//  pipeline with the fake camera: one user of the camera at a time (B's rules 1 to 5: the gates, the count checked at the
//  camera's queue, one decision at the release, the response's order and the siren, the Both fallback), a clip's start
//  answer, each lens label from the camera, the arm's line for a camera held by an expired capture (item 247's D6), and
//  Vision's pause across the release's return to the armed lens (item 252's mythos-B2), and the end look's fixes of
//  2026-12-03 (an interrupted start, one warm-up clock across Both and its fallback, the rear's notice after a Both that
//  works, every stop moving the count first). Each entry point is driven as the app drives it. Written before the change,
//  red at its commit against compile-only stubs (the end look's tests before their fixes, the same way).
//

import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item265CameraOwnershipTests: XCTestCase {
    typealias WarmUp = FakeCamera.WarmUp

    private struct Rig {
        let engine: MonitoringEngine
        let camera: FakeCamera
        let store: EventStore
        let settings: AppSettings
    }

    /// The engine tests' compressed clocks, the canary kept out.
    static let timing: EngineTiming = {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 60
        return timing
    }()

    /// Shorter clocks: an engine warm-up's wait 0.3 s, a photo's whole attempt under a second.
    static let shortTiming: EngineTiming = {
        var timing = Item265CameraOwnershipTests.timing
        timing.warmUpDeadline = 0.3
        timing.captureFinalizationDeadline = 0.5
        return timing
    }()

    /// The retry window for a retry that expires during a flood.
    static let retryTiming: EngineTiming = {
        var timing = Item265CameraOwnershipTests.timing
        timing.captureRetryWindow = 0.5
        return timing
    }()

    /// The pipeline's own tests' clocks: short settles and a short Until clear clip, a fixed clip's three seconds kept.
    static let pipelineTiming: EngineTiming = {
        var timing = EngineTiming.production
        timing.reconfigureSettle = 0.01
        timing.autoExposureSettle = 0.01
        timing.flashSettle = 0.01
        timing.untilClearIdle = 0.02
        timing.untilClearMax = 0.04
        timing.untilClearPoll = 0.02
        timing.warmUpDeadline = 2
        timing.captureFinalizationDeadline = 2
        return timing
    }()

    /// The test's cameras and the pipelines' hosts (a pipeline holds its host weakly): a held photo or warm-up is let go
    /// at the test's end. Read by XCTest's tearDown, which is not main-actor isolated but runs on the main thread
    /// (TestIsolation.tearDown, item 97).
    nonisolated(unsafe) private var cameras: [FakeCamera] = []
    nonisolated(unsafe) private var hosts: [FakeCaptureHost] = []

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Camera")
    }

    override func tearDown() {
        for camera in cameras {
            camera.holdNextWarmUp = false
            camera.releaseHeldWarmUp()
            camera.releaseStills()
        }
        cameras = []
        hosts = []
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - One user at a time: each entry point while a capture has the camera (B's rules 1 and 3)

    /// Battery mode "Auto": a charger plugged in while a flood's photo has the camera warms nothing then; the release
    /// warms the camera once, on the armed lens and use. Red at its red commit: the warm-up reached the camera during the
    /// capture.
    func testAChargerPluggedInDuringACaptureWaitsForItsRelease() {
        let rig = makeRig(charging: false) { $0.cameraReadiness = .auto }
        arm(rig)
        holdAFloodPhoto(rig)
        let held = rig.camera.warmUps.count
        plugIn(rig)
        settle(0.3)
        XCTAssertEqual(rig.camera.warmUps.count, held, "no warm-up reached the camera while the capture held it")
        releaseTheFlood(rig)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(held)), [WarmUp(forClips: false, camera: .front)],
                       "the release warms it once, on the armed lens and use")
        disarmControl(charging: false, configure: { $0.cameraReadiness = .auto }, scenario: { rig in
            self.arm(rig)
            self.holdAFloodPhoto(rig)
            self.plugIn(rig)
        })
    }

    /// Battery mode "Auto": unplugged while a flood's photo has the camera, the stand-down timer stops nothing then; the
    /// release stands the camera down once. Red at its red commit: the timer stopped the camera under the capture, and the
    /// flood's end stood it down again.
    func testTheUnplugTimerDuringACaptureWaitsForItsRelease() {
        let rig = makeRig(charging: true) { $0.cameraReadiness = .auto }
        arm(rig)
        holdAFloodPhoto(rig)
        let held = rig.camera.shutDowns
        unplug(rig)
        settle(0.4)   // past the stand-down timer's 0.1 s
        XCTAssertEqual(rig.camera.shutDowns, held, "no stand-down while the capture held the camera")
        releaseTheFlood(rig)
        XCTAssertEqual(rig.camera.shutDowns - held, 1, "the release stands it down once")
        disarmControl(charging: true, configure: { $0.cameraReadiness = .auto }, scenario: { rig in
            self.arm(rig)
            self.holdAFloodPhoto(rig)
            self.unplug(rig)
        })
    }

    /// A camera runtime error while a flood's photo has the camera warms nothing then; the release restores the camera
    /// once. Red at its red commit: the release decided nothing.
    func testARuntimeErrorDuringACaptureLeavesTheCameraToItsRelease() {
        let rig = makeRig()
        arm(rig)
        holdAFloodPhoto(rig)
        let held = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.runtimeError("a test's error"))
        settle(0.3)
        XCTAssertEqual(rig.camera.warmUps.count, held, "no warm-up while the capture held the camera")
        releaseTheFlood(rig)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(held)), [WarmUp(forClips: false, camera: .front)],
                       "the release restores it once")
        disarmControl { rig in
            self.arm(rig)
            self.holdAFloodPhoto(rig)
            rig.camera.onSessionEvent?(.runtimeError("a test's error"))
        }
    }

    /// The siren's end while a flood's photo has the camera warms nothing then; the release restores it once. Red at its
    /// red commit: the siren's end warmed the camera under the capture.
    func testTheSirensEndDuringACaptureLeavesTheCameraToItsRelease() {
        let rig = makeRig()
        arm(rig)
        holdAFloodPhoto(rig)
        let held = rig.camera.warmUps.count
        sirenStartsAndEnds(rig)
        settle(0.3)
        XCTAssertEqual(rig.camera.warmUps.count, held, "no warm-up while the capture held the camera")
        releaseTheFlood(rig)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(held)), [WarmUp(forClips: false, camera: .front)],
                       "the release restores it once")
        disarmControl { rig in
            self.arm(rig)
            self.holdAFloodPhoto(rig)
            self.sirenStartsAndEnds(rig)
        }
    }

    /// The interruption's end with no retry due, while a flood's photo has the camera: nothing then; the release restores
    /// it once. Red at its red commit: the release decided nothing.
    func testTheInterruptionsEndWithNoRetryDuringACaptureLeavesTheCameraToItsRelease() {
        let rig = makeRig()
        arm(rig)
        holdAFloodPhoto(rig)
        let held = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        rig.camera.onSessionEvent?(.interruptionEnded)
        settle(0.3)
        XCTAssertEqual(rig.camera.warmUps.count, held, "no warm-up while the capture held the camera")
        releaseTheFlood(rig)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(held)), [WarmUp(forClips: false, camera: .front)],
                       "the release restores it once")
        disarmControl { rig in
            self.arm(rig)
            self.holdAFloodPhoto(rig)
            rig.camera.onSessionEvent?(.interrupted(.anotherApp))
            rig.camera.onSessionEvent?(.interruptionEnded)
        }
    }

    /// The interruption's end with a retry due: the retry's own capture warms the camera; the engine asks for no warm-up
    /// of its own then, not even one the retry's capture outdates before it starts (the end look's -11), and the retry's
    /// release restores the camera once. Red at its red commit: the engine's warm-up went alongside the retry's capture.
    func testTheInterruptionsEndWithARetryDueLeavesTheWarmUpToTheRetry() {
        let rig = makeRig()
        arm(rig)
        spoilAPhotoWithAnInterruption(rig)
        let before = rig.camera.warmUps.count
        let decided = rig.camera.engineWarmUpCalls
        holdTheRetrysPhoto(rig)
        settle(0.2)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(before)), [WarmUp(forClips: false, camera: .front)],
                       "the retry's own warm-up, and no other")
        XCTAssertEqual(rig.camera.engineWarmUpCalls, decided, "the engine asked the camera for no warm-up of its own")
        releaseTheFlood(rig)
        XCTAssertEqual(rig.camera.warmUps.count - before, 2, "and the retry's release restores it once")
        disarmControl { rig in
            self.arm(rig)
            self.spoilAPhotoWithAnInterruption(rig)
            self.holdTheRetrysPhoto(rig)
        }
    }

    /// A retry due while a flood has the camera, whose slot runs out before the flood ends: at the flood's release the
    /// retry goes first, takes no capture, and the release's decision is made again: one restoration. Red at its red
    /// commit: nothing restored the camera.
    func testARetryThatTakesNoCaptureMakesTheDecisionAgain() {
        let rig = makeRig(timing: Self.retryTiming)
        floodOverAnExpiringRetry(rig)
        let held = rig.camera.warmUps.count
        let stills = rig.camera.stills.count
        releaseTheFlood(rig)
        XCTAssertNil(rig.engine.tripResponder.captureRetry, "the retry ended")
        XCTAssertEqual(rig.camera.stills.count, stills, "without a photo")
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(held)), [WarmUp(forClips: false, camera: .front)],
                       "the decision made again: one restoration")
        disarmControl(timing: Self.retryTiming) { self.floodOverAnExpiringRetry($0) }
    }

    /// An engine warm-up decided (a charger plugged in), held before the camera's queue, then a capture takes the camera
    /// and warms it: the held warm-up, released, is dropped there and never reaches the camera. Red at its red commit: it
    /// reached the camera under the capture.
    func testAWarmUpHeldBeforeSubmissionIsDroppedOnceACaptureHasTheCamera() {
        let rig = makeRig(charging: false) { $0.cameraReadiness = .auto }
        arm(rig)
        holdAChargersWarmUp(rig)
        holdAFloodPhoto(rig)
        let held = rig.camera.warmUps.count
        rig.camera.releaseHeldWarmUp()
        settle(0.3)
        XCTAssertEqual(rig.camera.warmUps.count, held, "the older warm-up never reached the camera")
        XCTAssertEqual(rig.camera.droppedWarmUps, 1, "dropped at the camera's queue")
        releaseTheFlood(rig)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(held)), [WarmUp(forClips: false, camera: .front)],
                       "the release's one restoration")
        disarmControl(charging: false, configure: { $0.cameraReadiness = .auto }, scenario: { rig in
            self.arm(rig)
            self.holdAChargersWarmUp(rig)
            self.holdAFloodPhoto(rig)
            rig.camera.releaseHeldWarmUp()
        })
    }

    /// The go-live's warm-up, held before the camera's queue, released while a trip's capture has the camera: dropped.
    /// Red at its red commit: it overtook the capture.
    func testTheGoLivesWarmUpCannotOvertakeALaterCapture() {
        let rig = makeRig()
        armHoldingTheGoLivesWarmUp(rig)
        holdATripsPhoto(rig)
        let held = rig.camera.warmUps.count
        rig.camera.releaseHeldWarmUp()
        settle(0.3)
        XCTAssertEqual(rig.camera.warmUps.count, held, "the go-live's warm-up never reached the camera")
        XCTAssertEqual(rig.camera.droppedWarmUps, 1, "dropped at the camera's queue")
        releaseTheTrip(rig)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(held)), [WarmUp(forClips: false, camera: .front)],
                       "the response's end restores it once")
        disarmControl { rig in
            self.armHoldingTheGoLivesWarmUp(rig)
            self.holdATripsPhoto(rig)
            rig.camera.releaseHeldWarmUp()
        }
    }

    /// Battery saver: an arm whose go-live comes while an earlier armed session's capture still has the camera stops
    /// nothing then. Red at its red commit: the go-live stood the camera down under that capture.
    func testTheGoLiveStandsNothingDownWhileAnEarlierCaptureHasTheCamera() {
        let rig = makeRig { $0.cameraReadiness = .batterySaver }
        arm(rig)
        holdATripsPhoto(rig)
        rig.engine.disarm()
        let stopped = rig.camera.shutDowns
        arm(rig)
        XCTAssertEqual(rig.camera.shutDowns, stopped, "no stand-down while the earlier capture held the camera")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy }, timeout: 3))
        settle(0.3)
        XCTAssertFalse(rig.camera.running, "the release leaves the camera down, as Battery saver keeps it")
        disarmControl(configure: { $0.cameraReadiness = .batterySaver }, scenario: { self.armOverAnEarlierCapture($0) })
    }

    /// An arm under Guided Access while an earlier armed session's capture still has the camera, within its time: the arm
    /// warms nothing then; that capture's release warms the camera for the new armed session, once. Red at its red commit:
    /// the arm's warm-ups reached the camera under the earlier capture, and its release decided nothing.
    func testTheArmUnderGuidedAccessWaitsForAnEarlierCapturesRelease() {
        let rig = makeRig()
        let before = armOverAnEarlierCapture(rig, underGuidedAccess: true)
        XCTAssertEqual(rig.camera.warmUps.count, before, "no warm-up while the earlier capture held the camera")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy }, timeout: 3))
        settle(0.3)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(before)), [WarmUp(forClips: false, camera: .front)],
                       "the release warms it for the new armed session, once")
        disarmControl { self.armOverAnEarlierCapture($0, underGuidedAccess: true) }
    }

    /// Test Sensors opened while a disarmed session's capture still has the camera: its warm-up waits for that capture's
    /// release, which warms the camera for Test Sensors once. Closed during the capture instead, the release leaves the
    /// camera down on Home. Red at its red commit: Test Sensors' warm-up reached the camera under the capture, and the
    /// release decided nothing.
    func testTestSensorsWaitsForAnEarlierCapturesRelease() {
        let rig = makeRig { $0.enabledSensors.insert(.vision) }
        arm(rig)
        holdATripsPhoto(rig)
        rig.engine.disarm()
        let before = rig.camera.warmUps.count
        rig.engine.startDryRun()
        settle(0.3)
        XCTAssertEqual(rig.camera.warmUps.count, before, "no warm-up while the capture held the camera")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy }, timeout: 3))
        settle(0.3)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(before)), [WarmUp(forClips: false, camera: .front)],
                       "the release warms it for Test Sensors, once")
        rig.engine.stopDryRun()
        // Closed while the capture holds the camera: the release's decision is Home's.
        let closed = makeRig { $0.enabledSensors.insert(.vision) }
        arm(closed)
        holdATripsPhoto(closed)
        closed.engine.disarm()
        closed.engine.startDryRun()
        settle(0.2)
        closed.engine.stopDryRun()
        let warmed = closed.camera.warmUps.count
        closed.camera.releaseStills()
        XCTAssertTrue(pump(until: { !closed.engine.capturePipeline.isBusy }, timeout: 3))
        settle(0.3)
        XCTAssertEqual(closed.camera.warmUps.count, warmed, "nothing warms the camera on Home")
        XCTAssertFalse(closed.camera.running, "the camera stays down")
    }

    // MARK: - Stops outdate warm-ups (B's rule 2, F1)

    /// Test Sensors' warm-up, held before the camera's queue, then Test Sensors closed: the held request's timeout writes
    /// no notice, and released, the warm-up never starts the camera, with one camera and with Both. Red at its red commit:
    /// the held warm-up started the camera after the close.
    func testTestSensorsCloseOutdatesAHeldWarmUp() {
        for both in [false, true] {
            let rig = makeRig(timing: Self.shortTiming) {
                $0.enabledSensors.insert(.vision)
                if both { $0.cameraPosition = .both }
            }
            rig.camera.supportsMultiCam = both
            rig.camera.holdNextWarmUp = true
            rig.engine.startDryRun()
            XCTAssertTrue(pump(until: { rig.camera.heldWarmUps == 1 }, timeout: 2), "Test Sensors' warm-up, held")
            rig.engine.stopDryRun()
            settle(0.5)   // past the held request's 0.3 s wait
            rig.camera.releaseHeldWarmUp()
            settle(0.3)
            XCTAssertFalse(rig.camera.running, "\(both ? "Both" : "one camera"): the camera stays stopped")
            XCTAssertNil(rig.engine.cameraNotice, "\(both ? "Both" : "one camera"): no notice from the held request")
        }
    }

    /// An engine warm-up held before the camera's queue, then the disarm: its timeout writes no notice, and released, it
    /// never starts the camera on Home, with one camera and with Both. Red at its red commit: it started the camera after
    /// the disarm.
    func testTheDisarmsStopOutdatesAHeldWarmUp() {
        for both in [false, true] {
            let rig = makeRig(timing: Self.shortTiming, charging: false) {
                $0.cameraReadiness = .auto
                if both { $0.cameraPosition = .both }
            }
            rig.camera.supportsMultiCam = both
            arm(rig)
            holdAChargersWarmUp(rig)
            rig.engine.disarm()
            settle(0.5)
            rig.camera.releaseHeldWarmUp()
            settle(0.3)
            XCTAssertFalse(rig.camera.running, "\(both ? "Both" : "one camera"): the camera stays stopped on Home")
            XCTAssertNil(rig.engine.cameraNotice, "\(both ? "Both" : "one camera"): no notice from the held request")
        }
    }

    /// A newer warm-up decision moves the count: an older warm-up held before the queue, then a newer one that lands, then
    /// the older released: dropped, so the newer decision is the camera's last. Red at its red commit: both reached the
    /// camera, the older last.
    func testANewerWarmUpDecisionOutdatesAnOlderOne() {
        let rig = makeRig()
        arm(rig)
        rig.camera.holdNextWarmUp = true
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        rig.camera.onSessionEvent?(.interruptionEnded)   // the older decision, held
        XCTAssertTrue(pump(until: { rig.camera.heldWarmUps == 1 }, timeout: 2), "the older warm-up, held")
        let before = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.runtimeError("a test's error"))   // the newer decision
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > before }, timeout: 2), "the newer warm-up lands")
        rig.camera.releaseHeldWarmUp()
        settle(0.3)
        XCTAssertEqual(rig.camera.warmUps.count - before, 1, "the older one never reached the camera")
        XCTAssertEqual(rig.camera.droppedWarmUps, 1, "dropped at the camera's queue")
    }

    /// Every stop moves the count before it reaches the camera, so a warm-up decided earlier cannot be admitted behind the
    /// stop and start the camera after it (the end look's -8): the disarm's stop, which every stand-down shares, and a
    /// capture's quarantine when its time runs out. Red at its red commit: each stop reached the camera before the count
    /// moved.
    func testEveryStopMovesTheCountBeforeItReachesTheCamera() {
        let rig = makeRig()
        arm(rig)
        let armed = rig.camera.admissionCount
        let stops = rig.camera.countsAtShutDown.count
        rig.engine.disarm()
        XCTAssertGreaterThan(rig.camera.countsAtShutDown.dropFirst(stops).first ?? armed, armed,
                             "the disarm's stop: the count moved before it reached the camera")
        let expiring = makeRig(timing: Self.shortTiming)
        arm(expiring)
        holdATripsPhoto(expiring)
        let held = expiring.camera.admissionCount
        let before = expiring.camera.countsAtShutDown.count
        XCTAssertTrue(pump(until: { expiring.camera.countsAtShutDown.count > before }, timeout: 4),
                      "past the attempt's clock, the quarantine stops the camera")
        XCTAssertGreaterThan(expiring.camera.countsAtShutDown.dropFirst(before).first ?? held, held,
                             "the quarantine's stop: the count moved before it reached the camera")
        expiring.camera.releaseStills()
        XCTAssertTrue(pump(until: { !expiring.engine.capturePipeline.isBusy }, timeout: 3), "the capture's work ends")
        expiring.engine.disarm()
    }

    // MARK: - The response's order, and the siren (B's rule 4, F12)

    /// A Stealth trip recording an Until clear clip, whose response escalates to the siren (suspected jamming): the
    /// response's end decides the camera after the escalation, so the one warm-up that reaches the camera then is a
    /// photo's, and none that wants the microphone does. Red at its red commit: the response's end warmed nothing.
    func testTheResponsesCameraIsDecidedAfterItsEscalation() {
        let rig = makeRig {
            $0.captureMode = .untilClear
            $0.jammingResponse = true
        }
        rig.engine.evidencePushForTesting = { _ in .init(syncState: .localOnly, metaFailureWasInterference: nil) }
        rig.engine.simulateConnectivityForTesting(online: true)
        arm(rig)
        rig.engine.simulateConnectivityForTesting(online: false)
        settle(MonitoringEngine.offlineBlipFilter + 0.1)   // past the hand-off filter: a trip now goes loud
        let before = rig.camera.warmUps.count
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout && !rig.engine.tripResponder.isHandlingTrigger
                                    && !rig.engine.capturePipeline.isBusy }, timeout: 8), "the response ended, escalated")
        settle(0.5)
        let after = Array(rig.camera.warmUps.dropFirst(before))
        XCTAssertEqual(after.first, WarmUp(forClips: true, camera: .front), "the clip's own warm-up")
        XCTAssertEqual(Array(after.dropFirst()), [WarmUp(forClips: false, camera: .front)],
                       "after the escalation, a photo's warm-up, and none that wants the microphone")
        rig.engine.disarm()
    }

    /// The siren taking the microphone moves the count: an engine warm-up for clips, held before the camera's queue across
    /// the siren's start, is dropped there. Red at its red commit: it reached the camera, with the microphone, under the
    /// siren.
    func testTheSirenTakingTheMicrophoneDropsAnOlderWarmUp() {
        let rig = makeRig(charging: false) {
            $0.cameraReadiness = .auto
            $0.captureMode = .untilClear
        }
        arm(rig)
        holdAChargersWarmUp(rig)
        rig.engine.escalate(.blackout)   // the siren sounds, taking the microphone
        rig.camera.releaseHeldWarmUp()
        settle(0.5)
        XCTAssertFalse(rig.camera.warmUps.contains { $0.forClips }, "no warm-up for clips reached the camera")
        XCTAssertEqual(rig.camera.droppedWarmUps, 1, "dropped at the camera's queue")
        rig.engine.disarm()
    }

    // MARK: - The Both fallback (B's rule 5, F3)

    /// Both, at the arm, with the two-camera setup left stopped after its start (Apple's failed start): the engine falls
    /// back to the front camera alone, says the rear is unavailable, asks for the front alone from then on (a runtime
    /// error's warm-up too), and the next arm tries Both again. Red at its red commit: the stopped setup counted as working.
    func testABothWarmUpThatLeavesTheSetupStoppedFallsBackToTheFrontAlone() {
        let rig = makeRig { $0.cameraPosition = .both }
        rig.camera.supportsMultiCam = true
        rig.camera.notRunningAfterStart = [.both]
        arm(rig)
        XCTAssertTrue(rig.camera.running, "the front runs")
        XCTAssertEqual(rig.camera.warmUps.last, WarmUp(forClips: false, camera: .front), "the front alone, warmed")
        XCTAssertEqual(rig.engine.cameraNotice, MonitoringEngine.bothFallbackNotice, "the rear's notice")
        XCTAssertEqual(rig.camera.multiCamWarmUps, 1, "Both tried once: the go-live asked for the front alone")
        rig.camera.onSessionEvent?(.runtimeError("a test's error"))
        settle(0.3)
        XCTAssertEqual(rig.camera.multiCamWarmUps, 1, "the runtime error's warm-up did not try Both again")
        XCTAssertEqual(rig.camera.engineWarmUpAsks.last, .front, "it asked for the front alone")
        rig.engine.disarm()
        rig.camera.notRunningAfterStart = []
        let asked = rig.camera.engineWarmUpAsks.count
        arm(rig)
        XCTAssertEqual(rig.camera.engineWarmUpAsks.dropFirst(asked).first, .both, "the next arm tries Both again")
    }

    /// The engine's fallback says, in the owner's words (b) of 2026-12-03, that photos and clips may come from the front
    /// camera only: the one place the tests write them. Red at its red commit: the engine's fallback wrote the capture's
    /// words, which point at an event the engine's warm-up never made.
    func testTheEnginesFallbackSaysPhotosAndClipsMayComeFromTheFrontCameraOnly() {
        let rig = makeRig { $0.cameraPosition = .both }
        rig.camera.supportsMultiCam = true
        rig.camera.notRunningAfterStart = [.both]
        arm(rig)
        XCTAssertEqual(rig.engine.cameraNotice, "Rear camera unavailable - photos and clips may come from the front camera only.",
                       "the engine's fallback, in the owner's words")
        rig.engine.disarm()
    }

    /// A capture's Both warm-up that leaves the setup stopped takes the capture's front fallback: a front photo, the rear's
    /// failure on the record, and Both's photo call never made; its notice keeps the capture's own words, which point at
    /// that event (the owner's choice of 2026-12-03 changed only the engine's). Red at its red commit: Both's photos were
    /// asked of the stopped setup.
    func testACapturesBothWarmUpThatLeavesTheSetupStoppedTakesTheFrontFallback() throws {
        let rig = makeRig {
            $0.cameraPosition = .both
            $0.cameraReadiness = .batterySaver
        }
        rig.camera.supportsMultiCam = true
        rig.camera.notRunningAfterStart = [.both]
        arm(rig)
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { self.incident(rig)?.mediaFilename != nil && !rig.engine.tripResponder.isHandlingTrigger },
                           timeout: 3), "the trip's response ended with a photo")
        let event = try XCTUnwrap(incident(rig))
        XCTAssertEqual(event.primaryCamera, "front", "the front's photo")
        XCTAssertNil(event.secondaryMediaFilename, "no rear photo")
        XCTAssertNotNil(event.captureFailuresByCamera?["rear"], "the rear's failure on the record")
        XCTAssertEqual(rig.camera.bothStills, 0, "Both's photo call was never made")
        XCTAssertEqual(rig.engine.cameraNotice, "Rear camera unavailable - see the event for capture details.",
                       "a capture's own fallback keeps its words")
    }

    /// A capture's failed Both counts for the armed session: the engine's next warm-up asks for the front alone. Red at
    /// its red commit: the engine asked nothing of the kind.
    func testACapturesFailedBothHasTheEngineAskForTheFrontAlone() {
        let rig = makeRig(charging: false) {
            $0.cameraPosition = .both
            $0.cameraReadiness = .auto
        }
        rig.camera.supportsMultiCam = true
        rig.camera.notRunningAfterStart = [.both]
        arm(rig)
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { self.incident(rig)?.mediaFilename != nil && !rig.engine.tripResponder.isHandlingTrigger
                                    && !rig.engine.capturePipeline.isBusy }, timeout: 3), "the capture fell back")
        plugIn(rig)
        settle(0.3)
        XCTAssertEqual(rig.camera.engineWarmUpAsks, [.front], "the front alone")
    }

    /// A capture's Both start left stopped hands over to the front camera under the attempt's one warm-up clock: a front
    /// start that would end past it ends the capture at the clock as a warm-up timeout, rather than waiting for the
    /// front's slow start (the end look's -2). Red at its red commit: the clock stopped when Both answered, and the capture
    /// waited for the front.
    func testTheFrontFallbackKeepsTheCapturesWarmUpClock() async {
        let camera = FakeCamera()
        camera.supportsMultiCam = true
        camera.notRunningAfterStart = [.both]
        camera.warmUpDelay = 0.5   // Both's start, then the front's: a second together, past the 0.6 s clock
        var timing = Self.pipelineTiming
        timing.warmUpDeadline = 0.6
        let pipeline = makePipeline(camera, timing: timing)
        let outcome = await pipeline.captureBoth(mode: .photo, illumination: .off)
        XCTAssertEqual(outcome.failure, .warmUpTimedOut, "the warm-up clock ended the capture")
        XCTAssertNil(outcome.front, "no photo from a front camera that started past the clock")
    }

    /// A capture's Both start that iOS has interrupted (another app, a call, the system) takes no photos and tries no front
    /// fallback, since an interruption holds the front camera too: the capture fails with the interruption's reason for
    /// both lenses, though iOS has not yet said why, so the response's retry takes the photo when the interruption ends. No
    /// notice is cleared as though both cameras worked, the screen is not lit, and both cameras are not counted as failed
    /// (the end look's -3). Red at its red commit: the interrupted start counted as working.
    func testACapturesInterruptedBothStartFailsWithTheInterruptionsReason() async throws {
        let cases: [(said: CaptureInterruptionReason?, reason: CaptureFailureReason)] = [
            (nil, .interrupted),
            (.anotherApp, .interruptedByAnotherApp),
        ]
        for item in cases {
            let camera = FakeCamera()
            camera.supportsMultiCam = true
            camera.interruptedAfterStart = [.both]
            camera.omittedBothCameras = ["front", "rear"]   // the guard refuses both outputs while iOS has them
            camera.interruptionReasonValue = item.said
            let pipeline = makePipeline(camera)
            let host = try XCTUnwrap(hosts.last)
            let outcome = await pipeline.captureBoth(mode: .photo, illumination: .on)
            let name = item.said.map { "iOS said \($0.rawValue)" } ?? "iOS had not yet said why"
            XCTAssertEqual(outcome.failure, item.reason, "\(name): the interruption's reason")
            XCTAssertEqual(outcome.failuresByCamera, ["front": item.reason, "rear": item.reason], "\(name): for both lenses")
            XCTAssertEqual(camera.bothStills, 0, "\(name): no photo asked of an interrupted setup")
            XCTAssertTrue(camera.warmUps.isEmpty, "\(name): no front fallback")
            XCTAssertEqual(host.bothCameraFailures, 0, "\(name): both cameras not counted as failed")
            XCTAssertFalse(host.notices.contains { $0 == nil }, "\(name): no notice cleared as though both cameras worked")
            XCTAssertTrue(host.flashStates.isEmpty, "\(name): the screen not lit")
        }
    }

    /// A Both start iPadOS interrupted because other apps share the screen fails, for both lenses, with the shared
    /// screen's own value (BACKLOG 265's group 6, part 9). Red at its red commit: "interruptedByAnotherApp".
    func testABothStartInterruptedByASharedScreenNamesItForBothLenses() async throws {
        let camera = FakeCamera()
        camera.supportsMultiCam = true
        camera.interruptedAfterStart = [.both]
        camera.omittedBothCameras = ["front", "rear"]
        camera.interruptionReasonValue = .sharedScreen
        let pipeline = makePipeline(camera)
        let outcome = await pipeline.captureBoth(mode: .photo, illumination: .on)
        XCTAssertEqual(outcome.failure?.rawValue, "interruptedBySharedScreen", "the shared screen's value")
        XCTAssertEqual(outcome.failuresByCamera.mapValues(\.rawValue),
                       ["front": "interruptedBySharedScreen", "rear": "interruptedBySharedScreen"], "for both lenses")
    }

    /// A count that moves as Both's start ends (a stop landing then): the fallback is not tried under a newer count and
    /// starts nothing, and the next decision still asks for Both. Red at its red commit: there was no count, and no
    /// fallback.
    func testTheFallbackUnderAnOutdatedCountDoesNothing() {
        let rig = makeRig(charging: false) {
            $0.cameraPosition = .both
            $0.cameraReadiness = .auto
        }
        rig.camera.supportsMultiCam = true
        arm(rig)
        rig.camera.notRunningAfterStart = [.both]
        rig.camera.afterEngineWarmUpStartForTesting = { [camera = rig.camera] lens in
            if lens == .both { _ = camera.moveAdmissionCount() }
        }
        plugIn(rig)
        settle(0.3)
        XCTAssertEqual(rig.camera.engineWarmUpAsks, [.both], "the front's fallback never reached the camera")
        XCTAssertFalse(rig.camera.running, "nothing runs")
        XCTAssertNil(rig.engine.cameraNotice, "no notice")
        rig.camera.notRunningAfterStart = []
        rig.camera.afterEngineWarmUpStartForTesting = nil
        rig.engine.warmActiveCamera()   // the next decision
        settle(0.3)
        XCTAssertEqual(rig.camera.engineWarmUpAsks.last, .both,
                       "the next decision still asks for Both: the outdated answer set no mark (the end look's -14)")
    }

    /// The fallback writes the rear's notice only when no notice shows: a runtime error's notice showing stays. Red at its
    /// red commit: there was no fallback.
    func testTheRearNoticeIsWrittenOnlyWhenNoNoticeShows() throws {
        let rig = makeRig(charging: false) {
            $0.cameraPosition = .both
            $0.cameraReadiness = .auto
        }
        rig.camera.supportsMultiCam = true
        rig.camera.notRunningAfterStart = [.both]
        arm(rig)
        rig.camera.onSessionEvent?(.runtimeError("a test's error"))
        let shown = try XCTUnwrap(rig.engine.cameraNotice, "the runtime error's notice shows")
        plugIn(rig)
        settle(0.3)
        XCTAssertEqual(rig.camera.engineWarmUpAsks, [.both, .front], "Both, then the front alone")
        XCTAssertTrue(rig.camera.running, "the front runs")
        XCTAssertEqual(rig.engine.cameraNotice, shown, "the notice showing stays")
    }

    /// The front failing too after a failed Both gives the engine's warm-up failure notice, as for any failed warm-up. Red
    /// at its red commit: no fallback, and the stopped setup counted as working.
    func testAFailedFrontAfterAFailedBothGivesTheWarmUpFailureNotice() {
        let rig = makeRig { $0.cameraPosition = .both }
        rig.camera.supportsMultiCam = true
        rig.camera.notRunningAfterStart = [.both, .front]
        arm(rig)
        XCTAssertEqual(Array(rig.camera.engineWarmUpAsks.prefix(2)), [.both, .front], "Both, then the front alone")
        XCTAssertEqual(rig.engine.cameraNotice?.hasPrefix("Camera unavailable - evidence capture may fail."), true,
                       "the warm-up failure notice")
    }

    /// The engine's front fallback that iOS interrupts is no success: in Test Sensors with Both, Both's start left stopped
    /// and the front's interrupted write no rear notice, which would say the front works while neither setup runs (in Test
    /// Sensors the interruption's own handler writes no notice) (the end look's -3). Red at its red commit: the
    /// interrupted front wrote the rear's notice.
    func testAnInterruptedFrontAfterAFailedBothWritesNoRearNotice() {
        let rig = makeRig {
            $0.cameraPosition = .both
            $0.enabledSensors.insert(.vision)
        }
        rig.camera.supportsMultiCam = true
        rig.camera.notRunningAfterStart = [.both]
        rig.camera.interruptedAfterStart = [.front]
        rig.engine.startDryRun()
        XCTAssertTrue(pump(until: { rig.camera.engineWarmUpAsks.count >= 2 }, timeout: 2), "Test Sensors warms the camera")
        settle(0.2)
        XCTAssertEqual(rig.camera.engineWarmUpAsks, [.both, .front], "Both, then the front alone")
        XCTAssertNil(rig.engine.cameraNotice, "no rear notice: neither setup runs")
        rig.engine.stopDryRun()
    }

    /// A failed warm-up, as any current one that answers, sets the microphone's notice and the Vision tap's state from the
    /// setup: one camera whose start throws, and after a failed Both, the front left stopped or throwing. Red at its red
    /// commit: the fix at 57665ca3 set them only after a warm-up that ran, where 1.14 set them after any (the arm-time
    /// notices of `Item120ScreensTests` failed in the whole suite at 0ca26f7d).
    func testAFailedWarmUpStillGivesTheMicrophonesNoticeAndTheTapsState() {
        let failure = NSError(domain: "Item265", code: 1, userInfo: [NSLocalizedDescriptionKey: "The camera could not start."])
        let cases: [(name: String, both: Bool, stopped: Set<CameraChoice>, error: Error?)] = [
            ("one camera, its start throwing", false, [], failure),
            ("Both, then the front left stopped", true, [.both, .front], nil),
            ("Both, then the front's start throwing", true, [], failure),
        ]
        for item in cases {
            let rig = makeRig(charging: false) {
                $0.cameraReadiness = .auto
                if item.both { $0.cameraPosition = .both }
            }
            rig.camera.supportsMultiCam = item.both
            rig.camera.micUnavailableForClips = true
            rig.camera.visionTapActive = false
            arm(rig)
            rig.camera.notRunningAfterStart = item.stopped
            rig.camera.warmUpError = item.error
            plugIn(rig)
            XCTAssertTrue(pump(until: { rig.engine.cameraNotice != nil }, timeout: 2), "\(item.name): the warm-up failure notice")
            XCTAssertEqual(rig.camera.engineWarmUpAsks, item.both ? [.both, .front] : [.front], "\(item.name): the asks")
            XCTAssertTrue(pump(until: { rig.engine.audioNotice != nil }, timeout: 1), "\(item.name): the microphone's notice")
            XCTAssertTrue(rig.engine.visionTapUnavailable, "\(item.name): the Vision tap's state")
            rig.engine.disarm()
        }
    }

    /// A count that moves during the fallback's front start (a stop landing then): the front's failure writes nothing,
    /// neither the warm-up failure notice nor the microphone's notice and the tap's state. A control: the fix at 57665ca3
    /// checked the count there already, and the follow-up's fix puts the microphone's notice and the tap's state behind
    /// that check too.
    func testTheFallbacksFailureUnderAnOutdatedCountWritesNothing() {
        let rig = makeRig(charging: false) {
            $0.cameraPosition = .both
            $0.cameraReadiness = .auto
        }
        rig.camera.supportsMultiCam = true
        rig.camera.micUnavailableForClips = true
        rig.camera.visionTapActive = false
        arm(rig)
        rig.camera.notRunningAfterStart = [.both]
        rig.camera.onWarmUpForTesting = { [camera = rig.camera] in _ = camera.moveAdmissionCount() }
        plugIn(rig)
        settle(0.3)
        XCTAssertEqual(rig.camera.engineWarmUpAsks, [.both, .front], "Both, then the front alone")
        XCTAssertEqual(rig.camera.droppedWarmUps, 1, "the front's start dropped at the camera's queue")
        XCTAssertNil(rig.engine.cameraNotice, "no notice")
        XCTAssertNil(rig.engine.audioNotice, "nor the microphone's notice")
        XCTAssertFalse(rig.engine.visionTapUnavailable, "nor the tap's state")
    }

    /// Test Sensors' opening tries both cameras again, as an arm does, after an armed session whose Both start failed; once
    /// both cameras work, that armed session's rear notice goes, so Home does not show it after Test Sensors closes (the
    /// end look's -5). Red at its red commit: the engine asked nothing of the kind; at the end look's red, the notice
    /// stayed.
    func testTestSensorsTriesBothCamerasAgainAfterAFailedBoth() {
        let rig = makeRig {
            $0.cameraPosition = .both
            $0.enabledSensors.insert(.vision)
        }
        rig.camera.supportsMultiCam = true
        rig.camera.notRunningAfterStart = [.both]
        arm(rig)
        XCTAssertEqual(rig.engine.cameraNotice, MonitoringEngine.bothFallbackNotice, "the armed session's rear notice")
        rig.engine.disarm()
        rig.camera.notRunningAfterStart = []
        let asked = rig.camera.engineWarmUpAsks.count
        rig.engine.startDryRun()
        XCTAssertTrue(pump(until: { rig.camera.engineWarmUpAsks.count > asked }, timeout: 2), "Test Sensors warms the camera")
        XCTAssertEqual(rig.camera.engineWarmUpAsks.dropFirst(asked).first, .both, "both cameras again")
        XCTAssertTrue(pump(until: { rig.engine.cameraNotice == nil }, timeout: 1), "both cameras worked: the rear's notice goes")
        rig.engine.stopDryRun()
        XCTAssertNil(rig.engine.cameraNotice, "Home shows no rear notice")
    }

    // MARK: - A clip's start answer (part 1, finding 3)

    /// A single clip whose start was refused fails at once, not after the clip's length, and no clip's end is asked. Red
    /// at its red commit: it waited out the three seconds.
    func testASingleClipThatDidNotStartFailsAtOnce() async {
        let camera = FakeCamera()
        camera.clipStartRefused = true
        let pipeline = makePipeline(camera)
        let started = ContinuousClock.now
        let outcome = await pipeline.capture(from: .front, mode: .clip3, illumination: .off)
        XCTAssertNil(outcome.capture, "no clip")
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(1.5), "at once, not after the clip's three seconds")
        XCTAssertEqual(camera.clipEnds, 0, "no end asked of a clip that never started")
    }

    /// Both clips with neither started: the capture fails at once, and no clips' end is asked. Red at its red commit: it
    /// waited out the three seconds.
    func testBothClipsWithNoneStartedFailAtOnce() async {
        let camera = FakeCamera()
        camera.supportsMultiCam = true
        camera.refusedBothClipLenses = [.front, .rear]
        let pipeline = makePipeline(camera)
        let started = ContinuousClock.now
        let outcome = await pipeline.captureBoth(mode: .clip3, illumination: .off)
        XCTAssertNil(outcome.front, "no front clip")
        XCTAssertNil(outcome.rear, "no rear clip")
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(1.5), "at once, not after the clip's three seconds")
        XCTAssertEqual(camera.bothClipEnds, 0, "no end asked of clips that never started")
    }

    /// The control: one of Both started saves its clip and records the other lens as missing. Passes at the red commit too.
    func testOneOfBothClipsStartedSavesItsClipAndRecordsTheOther() async {
        let camera = FakeCamera()
        camera.supportsMultiCam = true
        camera.refusedBothClipLenses = [.rear]
        let pipeline = makePipeline(camera)
        let outcome = await pipeline.captureBoth(mode: .untilClear, illumination: .off)
        XCTAssertEqual(outcome.front?.camera, .front, "the front's clip saved")
        XCTAssertNil(outcome.rear, "no rear clip")
        XCTAssertNotNil(outcome.failuresByCamera["rear"], "the rear recorded as missing")
    }

    // MARK: - Each lens label from the camera (part 1, finding 4)

    /// A flood's photo taken on another lens than the one asked for is saved with the lens it was taken on. Red at its red
    /// commit: it was labelled with the lens asked for.
    func testTheFloodsPhotoCarriesTheLensItWasTakenOn() {
        let rig = makeRig()
        arm(rig)
        rig.camera.lensOverride = .rear
        Task { await rig.engine.captureCadenceForTesting(blackout: false) }
        XCTAssertTrue(pump(until: { self.withMedia(rig) != nil && !rig.engine.tripResponder.cadenceCaptureBusy }, timeout: 3),
                      "saved")
        XCTAssertEqual(withMedia(rig)?.primaryCamera, "rear", "the lens it was taken on")
    }

    /// The same for a blackout's photo. Red at its red commit: the lens asked for.
    func testTheBlackoutsPhotoCarriesTheLensItWasTakenOn() {
        let rig = makeRig()
        arm(rig)
        rig.camera.lensOverride = .rear
        Task { await rig.engine.captureCadenceForTesting(blackout: true) }
        XCTAssertTrue(pump(until: { self.withMedia(rig) != nil && !rig.engine.tripResponder.cadenceCaptureBusy }, timeout: 3),
                      "saved")
        XCTAssertEqual(withMedia(rig)?.primaryCamera, "rear", "the lens it was taken on")
    }

    /// A single clip carries the lens its file was recorded on. Red at its red commit: the lens asked for.
    func testASingleClipCarriesTheLensItsFileWasRecordedOn() async {
        let camera = FakeCamera()
        camera.lensOverride = .rear
        let pipeline = makePipeline(camera)
        let outcome = await pipeline.capture(from: .front, mode: .untilClear, illumination: .off)
        XCTAssertEqual(outcome.capture?.camera, .rear, "the lens of its file")
    }

    /// The phone lies face down and the owner chose the rear camera. The photos that no trip asks for by itself, a flood's every
    /// twenty seconds, a signal loss's and one taken again after an interruption, come from that camera too: the front one sees
    /// the table. A flood's or a signal loss's photo that the camera hands over only after its time is saved all the same. With
    /// Camera switched off, neither takes one (BACKLOG 290, the audit's 238, 239, 246, 247, 252 and 364).
    func testAFloodsASignalLosssAndARetriedPhotoKeepTheirCameraAndALateOneIsSaved() throws {
        let rig = makeRig(timing: Self.shortTiming) {
            $0.cameraPosition = .rear
            $0.enabledSensors.insert(.vision)   // without it Rear is the front camera (ADR 0012)
        }
        arm(rig)
        defer { rig.engine.disarm() }
        for blackout in [false, true] {
            let whose = blackout ? "a signal loss's" : "a flood's"
            let before = Set(rig.store.events.map(\.id)), stills = rig.camera.stills.count
            func record() -> Event? { rig.store.events.first { !before.contains($0.id) && !$0.isStateChange } }
            rig.camera.holdStills = true
            Task { await rig.engine.captureCadenceForTesting(blackout: blackout) }
            XCTAssertTrue(pump(until: { rig.camera.stills.count > stills }, timeout: 3), "\(whose) photo is being taken - a control")
            XCTAssertEqual(rig.camera.warmUps.last?.camera, .rear, "\(whose) photo is asked of the rear camera")
            XCTAssertTrue(pump(until: { !rig.engine.tripResponder.cadenceCaptureBusy }, timeout: 4), "its time ran out - a control")
            XCTAssertNotNil(record(), "\(whose) record - a control")
            XCTAssertNil(record()?.mediaFilename, "without its photo so far - a control")
            releaseTheFlood(rig)
            XCTAssertNotNil(record()?.mediaFilename, "\(whose) late photo is saved")
        }

        spoilAPhotoWithAnInterruption(rig)
        let spoiled = try XCTUnwrap(rig.engine.tripResponder.captureRetry?.eventID, "one is to be taken again - a control")
        func retried() -> Event? { rig.store.events.first { $0.id == spoiled } }
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { retried()?.mediaFilename != nil && !rig.engine.tripResponder.cadenceCaptureBusy }, timeout: 3),
                      "it was taken again - a control")
        XCTAssertEqual(retried()?.primaryCamera, "rear", "with the rear camera")

        rig.settings.enabledSensors.remove(.camera)
        func incidents() -> Int { rig.store.events.filter { !$0.isStateChange }.count }
        let stills = rig.camera.stills.count, before = incidents()
        Task { await rig.engine.captureCadenceForTesting(blackout: false) }
        settle(0.2)   // each photo above was asked of the camera within a few hundredths of a second
        XCTAssertEqual(rig.camera.stills.count, stills, "with Camera off a flood takes no photo")
        XCTAssertEqual(incidents(), before, "and makes no record of one")
        Task { await rig.engine.captureCadenceForTesting(blackout: true) }
        settle(0.2)
        XCTAssertEqual(incidents(), before + 1, "a signal loss has its record all the same - a control")
        XCTAssertEqual(rig.camera.stills.count, stills, "but no photo either")
    }

    /// A photo that comes after its attempt's clock ran out is saved late to its event, with the lens it was taken on. Red
    /// at its red commit: the lens asked for. A trip answered while that photo still has the camera gets its own once the camera is
    /// free, though iOS never reported an interruption: it would stay without one for good (BACKLOG 290, the audit's 253).
    func testALatePhotoIsSavedWithTheLensItWasTakenOn() {
        let rig = makeRig(timing: Self.shortTiming)
        arm(rig)
        rig.camera.lensOverride = .rear
        holdATripsPhoto(rig)
        XCTAssertTrue(pump(until: { !rig.engine.tripResponder.isHandlingTrigger }, timeout: 4), "the attempt's clock ran out")
        XCTAssertNil(incident(rig)?.mediaFilename, "the response ended without the photo")
        func record(_ id: UUID?) -> Event? { rig.store.events.first { $0.id == id } }
        let first = incident(rig)?.id
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { self.incident(rig)?.id != first && !rig.engine.tripResponder.isHandlingTrigger }, timeout: 3),
                      "a second trip is answered meanwhile - a control")
        let second = incident(rig)?.id
        XCTAssertEqual(record(second)?.captureFailure, CaptureFailureReason.cameraBusy.rawValue, "without the camera - a control")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { record(first)?.mediaFilename != nil }, timeout: 3), "the late photo is saved")
        XCTAssertEqual(record(first)?.primaryCamera, "rear", "with the lens it was taken on")
        XCTAssertTrue(pump(until: { record(second)?.mediaFilename != nil }, timeout: 3), "and the second trip gets its own")
    }

    /// The control: a single capture on the rear lens fills the event's main slot (Vision on: without it, Rear captures
    /// from the front, ADR 0012). Passes at the red commit too.
    func testASingleRearCaptureFillsTheEventsMainSlot() throws {
        let rig = makeRig {
            $0.cameraPosition = .rear
            $0.enabledSensors.insert(.vision)
        }
        arm(rig)
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { self.incident(rig)?.mediaFilename != nil && !rig.engine.tripResponder.isHandlingTrigger },
                           timeout: 3), "saved")
        let event = try XCTUnwrap(incident(rig))
        XCTAssertEqual(event.primaryCamera, "rear", "the rear, in the main slot")
        XCTAssertNil(event.secondaryMediaFilename, "nothing in the second")
    }

    // MARK: - A camera held by an expired capture, said at the arm (part 2, D6)

    /// D6's probe: a photo that never returns, Battery saver, an arm, a trip, past the attempt's clock, a disarm, an arm
    /// again: the arm says the camera is held; the late end clears the line. Red at its red commit: the arm said nothing.
    func testAnArmThatFindsTheCameraHeldByAnExpiredCaptureSaysSo() {
        let rig = makeRig(timing: Self.shortTiming) { $0.cameraReadiness = .batterySaver }
        armOverAnExpiredCapture(rig)
        XCTAssertEqual(rig.engine.cameraNotice, MonitoringEngine.stuckCameraLine, "the arm says the camera is held")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy }, timeout: 3), "the earlier capture's work ends")
        XCTAssertNil(rig.engine.cameraNotice, "the line goes with it")
        rig.engine.disarm()
    }

    /// A notice that replaced the line stays at the late end. Red at its red commit: the arm said nothing.
    func testANoticeThatReplacedTheLineStaysAtTheLateEnd() {
        let rig = makeRig(timing: Self.shortTiming) { $0.cameraReadiness = .batterySaver }
        armOverAnExpiredCapture(rig)
        XCTAssertEqual(rig.engine.cameraNotice, MonitoringEngine.stuckCameraLine, "the arm says the camera is held")
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        let replaced = rig.engine.cameraNotice
        XCTAssertNotEqual(replaced, MonitoringEngine.stuckCameraLine, "an interruption's notice replaced it")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy }, timeout: 3), "the earlier capture's work ends")
        XCTAssertEqual(rig.engine.cameraNotice, replaced, "the notice that replaced the line stays")
        rig.engine.disarm()
    }

    /// The control (the limit, finding 9): a capture still within its time at the arm, whose time runs out just after
    /// it, brings no line at that arm. Passes at the red commit too.
    func testACaptureExpiringJustAfterTheArmBringsNoLineAtThatArm() {
        var timing = Self.timing
        timing.warmUpDeadline = 0.5
        timing.captureFinalizationDeadline = 1.5
        let rig = makeRig(timing: timing) { $0.cameraReadiness = .batterySaver }
        armOverAnEarlierCapture(rig)
        XCTAssertNil(rig.engine.cameraNotice, "within its time at the arm: no line")
        settle(2.5)   // its time runs out after the arm
        XCTAssertNil(rig.engine.cameraNotice, "nor once it runs out")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy }, timeout: 3))
        rig.engine.disarm()
    }

    /// A capture within its time at a disarm and an arm: no line, and its release warms the camera for the new armed
    /// session, once. Red at its red commit: the arm's warm-ups went to the camera under the capture, and the release
    /// decided nothing.
    func testACaptureWithinItsTimeAtTheArmBringsNoLineAndItsReleaseWarmsTheCamera() {
        let rig = makeRig()
        let before = armOverAnEarlierCapture(rig)
        XCTAssertNil(rig.engine.cameraNotice, "no line")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy }, timeout: 3))
        settle(0.3)
        XCTAssertEqual(Array(rig.camera.warmUps.dropFirst(before)), [WarmUp(forClips: false, camera: .front)],
                       "the release warms the camera for the new armed session, once")
        rig.engine.disarm()
    }

    // MARK: - Vision on the armed lens again, with its pause (part 3, mythos-B2)

    /// Camera "Rear (face-down)", Instant, Vision on: after a touch's front photo the camera is put back on the rear lens.
    /// The capture's 4 s pause lapses while the front lens's frames still arrive, and the switch back lands under 5 s
    /// later: Vision counts none of those frames, re-anchors on the rear lens, and does not trip on two views of a still
    /// room; a movement afterwards trips. Red at its red commit: the camera stayed on the front lens.
    func testAfterATouchsFrontPhotoVisionWatchesTheRearLensAgain() throws {
        try assertVisionReturnsToTheRearLens { $0.engine.reportTouch() }
    }

    /// The same after a wrong PIN's front photo. Red at its red commit: the camera stayed on the front lens.
    func testAfterAWrongPINsFrontPhotoVisionWatchesTheRearLensAgain() throws {
        try assertVisionReturnsToTheRearLens { $0.engine.noteWrongDisarmPIN() }
    }

    /// The same when the front photo was refused after the front lens was warmed. Red at its red commit: the camera
    /// stayed on the front lens.
    func testAfterARefusedFrontPhotoVisionWatchesTheRearLensAgain() throws {
        try assertVisionReturnsToTheRearLens(failingWith: CameraController.CameraError.refused(.connectionInactive)) {
            $0.engine.reportTouch()
        }
    }

    /// A restore whose completion is outdated (the count moved as it started) does not end Vision's pause: a movement then
    /// counts for nothing; a current warm-up's completion ends it, and a movement trips. Red at its red commit: there was
    /// no restore and no pause.
    func testAnOutdatedRestoreCompletionDoesNotEndVisionsPause() throws {
        let (rig, clock) = try visionRig()
        rig.camera.afterEngineWarmUpStartForTesting = { [camera = rig.camera] lens in
            guard lens == .rear else { return }
            _ = camera.moveAdmissionCount()   // a newer decision lands as the restore starts
            camera.afterEngineWarmUpStartForTesting = nil
        }
        frontPhoto(rig) { $0.engine.reportTouch() }
        XCTAssertTrue(pump(until: { rig.camera.visionLens == .rear }, timeout: 2), "the camera is back on the rear lens")
        clock.now += 4.5   // past the capture's pause
        assertNoTripOnAMovement(rig, clock, "the outdated completion left the pause")
        assertACurrentWarmUpEndsThePause(rig, clock)
    }

    /// A restore dropped at the camera's queue (the count moved before it was admitted) leaves Vision's pause: a movement
    /// counts for nothing until a current warm-up completes. Red at its red commit: there was no restore and no pause.
    func testADroppedRestoreLeavesVisionsPause() throws {
        let (rig, clock) = try visionRig()
        frontPhoto(rig, holdingTheRestore: true) { $0.engine.reportTouch() }
        _ = rig.camera.moveAdmissionCount()   // a newer decision, before the restore is admitted
        rig.camera.releaseHeldWarmUp()
        settle(0.2)
        XCTAssertEqual(rig.camera.droppedWarmUps, 1, "the restore was dropped")
        clock.now += 4.5
        assertNoTripOnAMovement(rig, clock, "the dropped restore left the pause")
        assertACurrentWarmUpEndsThePause(rig, clock)
    }

    /// A restore that fails leaves Vision's pause: a movement counts for nothing until a current warm-up completes. Red at
    /// its red commit: there was no restore and no pause.
    func testAFailedRestoreLeavesVisionsPause() throws {
        let (rig, clock) = try visionRig()
        frontPhoto(rig, holdingTheRestore: true) { $0.engine.reportTouch() }
        rig.camera.warmUpError = CameraController.CameraError.unavailable
        rig.camera.releaseHeldWarmUp()
        settle(0.2)
        clock.now += 4.5
        assertNoTripOnAMovement(rig, clock, "the failed restore left the pause")
        rig.camera.warmUpError = nil
        assertACurrentWarmUpEndsThePause(rig, clock)
    }

    /// A stand-down leaves Vision's pause across a lens change: after a capture's own pause (which counts the camera up
    /// again), frames still count for nothing until the restore's end; then a movement trips. Red at its red commit: the
    /// pause did nothing.
    func testAStandDownLeavesVisionsLensPause() {
        let vision = VisionMonitor()
        let clock = SteadyClock()
        vision.uptimeForTesting = { clock.now }
        var trips = 0
        vision.onTrip = { _ in trips += 1 }
        vision.beginCalibration()
        vision.endCalibration()
        vision.start()
        let movement = Array(repeating: Self.rearRoom, count: 4) + Array(repeating: Self.handAcross, count: 3)
        for _ in 0..<5 { clock.now += 0.1; vision.ingest(Self.rearRoom) }
        vision.pauseForLensChange()
        vision.cameraStoodDown()
        vision.suppress(for: 1)   // a capture's own pause, which counts the camera up again
        clock.now += 1.5
        for frame in movement { clock.now += 0.1; vision.ingest(frame) }
        XCTAssertEqual(trips, 0, "the stand-down left the pause: no frame counted")
        vision.endLensPause()
        for frame in movement { clock.now += 0.1; vision.ingest(frame) }
        XCTAssertEqual(trips, 1, "the restore's end ended it: a movement trips")
    }

    /// A lens change with no capture's pause around it (a runtime error's warm-up onto the armed lens, say): frames during
    /// the change count for nothing, and the first ones after its end only re-anchor, so the new lens's still view brings no
    /// trip; a movement after it does. Red at its red commit: the pause did nothing, and the new lens's view tripped.
    func testTheLensPauseEndsByReAnchoringOnTheNewLens() {
        let vision = VisionMonitor()
        let clock = SteadyClock()
        vision.uptimeForTesting = { clock.now }
        var trips = 0
        vision.onTrip = { _ in trips += 1 }
        vision.beginCalibration()
        vision.endCalibration()
        vision.start()
        for _ in 0..<5 { clock.now += 0.1; vision.ingest(Self.frontCeiling) }
        vision.pauseForLensChange()
        for _ in 0..<3 { clock.now += 0.1; vision.ingest(Self.frontCeiling) }
        vision.endLensPause()
        for _ in 0..<4 { clock.now += 0.1; vision.ingest(Self.rearRoom) }
        XCTAssertEqual(trips, 0, "the new lens's still view only re-anchors")
        for _ in 0..<3 { clock.now += 0.1; vision.ingest(Self.handAcross) }
        XCTAssertEqual(trips, 1, "a movement on the new lens trips")
    }

    /// The restore's end never shortens a capture's longer pause: the restore lands at once, and a movement within the
    /// capture's 4 s still counts for nothing; one after it trips. Red at its red commit: no restore.
    func testTheRestoreDoesNotShortenTheCapturesLongerPause() throws {
        let (rig, clock) = try visionRig()
        frontPhoto(rig) { $0.engine.reportTouch() }
        XCTAssertTrue(pump(until: { rig.camera.visionLens == .rear }, timeout: 2), "the camera is back on the rear lens")
        settle(0.2)
        clock.now += 1
        assertNoTripOnAMovement(rig, clock, "the capture's pause still runs")
        clock.now += 3
        for _ in 0..<4 { frame(rig, clock, Self.rearRoom) }
        for _ in 0..<3 { frame(rig, clock, Self.handAcross) }
        XCTAssertTrue(visionTripped(rig), "after the capture's pause, a movement trips")
    }

    /// The control: in Battery saver the camera stands down after the front photo, as today. Passes at the red commit too.
    func testInBatterySaverTheCameraStandsDownAfterAFrontPhoto() {
        let rig = makeRig {
            $0.cameraPosition = .rear
            $0.cameraReadiness = .batterySaver
            $0.enabledSensors.insert(.vision)
        }
        arm(rig)
        let stopped = rig.camera.shutDowns
        let warmed = rig.camera.warmUps.count
        rig.engine.reportTouch()
        XCTAssertTrue(pump(until: { rig.camera.stills.count == 1 && !rig.engine.tripResponder.isHandlingTrigger
                                    && !rig.engine.capturePipeline.isBusy }, timeout: 3))
        settle(0.3)
        XCTAssertEqual(rig.camera.shutDowns - stopped, 1, "stood down once")
        XCTAssertEqual(rig.camera.warmUps.count - warmed, 1, "only the capture's own warm-up")
    }

    // MARK: - Helpers

    private func makeRig(timing: EngineTiming = Item265CameraOwnershipTests.timing, charging: Bool? = nil,
                         _ configure: (AppSettings) -> Void = { _ in }) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.captureMode = .photo
        settings.cameraPosition = .front
        settings.cameraReadiness = .instant
        settings.responseMode = .stealth
        configure(settings)
        let camera = FakeCamera()
        cameras.append(camera)
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: camera, entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: timing))
        engine.chargingForTesting = charging
        return Rig(engine: engine, camera: camera, store: store, settings: settings)
    }

    private func makePipeline(_ camera: FakeCamera,
                              timing: EngineTiming = Item265CameraOwnershipTests.pipelineTiming) -> EvidenceCapturePipeline {
        cameras.append(camera)
        let host = FakeCaptureHost()
        hosts.append(host)
        let pipeline = EvidenceCapturePipeline(camera: camera, timing: timing)
        pipeline.host = host
        return pipeline
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return condition()
    }

    private func settle(_ seconds: TimeInterval) { pump(until: { false }, timeout: seconds) }

    /// Arms through grace, calibration and the review, and lets the go-live's warm-up land.
    private func arm(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 5), "armed", file: file, line: line)
        settle(0.2)
    }

    /// Arms with the go-live's warm-up held before the camera's queue.
    private func armHoldingTheGoLivesWarmUp(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count >= 1 }, timeout: 2), "the arm's first warm-up",
                      file: file, line: line)
        rig.camera.holdNextWarmUp = true
        XCTAssertTrue(pump(until: { rig.camera.heldWarmUps == 1 }, timeout: 3), "the go-live's warm-up, held",
                      file: file, line: line)
        XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 3), "armed", file: file, line: line)
    }

    /// An earlier armed session's trip photo held through a disarm, then an arm (under Guided Access when asked): the
    /// number of warm-ups before that arm.
    @discardableResult
    private func armOverAnEarlierCapture(_ rig: Rig, underGuidedAccess: Bool = false,
                                         file: StaticString = #filePath, line: UInt = #line) -> Int {
        arm(rig, file: file, line: line)
        holdATripsPhoto(rig, file: file, line: line)
        rig.engine.disarm()
        if underGuidedAccess {
            rig.settings.requireGuidedAccess = true
            rig.engine.simulateGuidedAccessForTesting(on: true)
        }
        let before = rig.camera.warmUps.count
        arm(rig, file: file, line: line)
        return before
    }

    private func plugIn(_ rig: Rig) {
        rig.engine.chargingForTesting = true
        rig.engine.handleBatteryStateChange(charging: true)
    }

    private func unplug(_ rig: Rig) {
        rig.engine.chargingForTesting = false
        rig.engine.handleBatteryStateChange(charging: false)
    }

    /// A charger plugged in, its warm-up held before the camera's queue.
    private func holdAChargersWarmUp(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.holdNextWarmUp = true
        plugIn(rig)
        XCTAssertTrue(pump(until: { rig.camera.heldWarmUps == 1 }, timeout: 2), "the charger's warm-up, held",
                      file: file, line: line)
    }

    /// The siren takes the audio (no warning shows, so nothing sounds) and ends.
    private func sirenStartsAndEnds(_ rig: Rig) {
        rig.engine.soundSiren(fullVolume: false)
        rig.engine.resumeAudioAfterSiren()
    }

    /// A flood's photo, held: the capture has the camera until it is released.
    private func holdAFloodPhoto(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.holdStills = true
        let before = rig.camera.stills.count
        Task { await rig.engine.captureCadenceForTesting(blackout: false) }
        XCTAssertTrue(pump(until: { rig.camera.stills.count > before }, timeout: 3), "the flood's photo holds the camera",
                      file: file, line: line)
    }

    /// A trip's photo, held: the capture has the camera until the stills are released.
    private func holdATripsPhoto(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.holdStills = true
        let before = rig.camera.stills.count
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.camera.stills.count > before }, timeout: 3), "the trip's photo holds the camera",
                      file: file, line: line)
    }

    /// The held photo of a flood or a retry answers; the capture lets the camera go, and what its release decided has
    /// reached the camera.
    private func releaseTheFlood(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy && !rig.engine.tripResponder.cadenceCaptureBusy },
                           timeout: 3), "the capture let the camera go", file: file, line: line)
        settle(0.3)
    }

    /// The held trip photo answers; the response ends, and what it decided has reached the camera.
    private func releaseTheTrip(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.tripResponder.isHandlingTrigger && !rig.engine.capturePipeline.isBusy },
                           timeout: 3), "the response ended", file: file, line: line)
        settle(0.3)
    }

    /// The disarm control for an entry point: a fresh rig brought by `scenario` to a capture holding the camera after the
    /// entry; the disarm's own stop runs beside the capture's quarantine, and after the release the camera stays stopped
    /// on Home.
    private func disarmControl(timing: EngineTiming = Item265CameraOwnershipTests.timing, charging: Bool? = nil,
                               configure: (AppSettings) -> Void = { _ in }, scenario: (Rig) -> Void,
                               file: StaticString = #filePath, line: UInt = #line) {
        let rig = makeRig(timing: timing, charging: charging, configure)
        scenario(rig)
        settle(0.2)
        let before = rig.camera.shutDowns
        rig.engine.disarm()
        XCTAssertEqual(rig.camera.shutDowns - before, 2, "the disarm's own stop, beside the quarantine's", file: file, line: line)
        let warmUps = rig.camera.warmUps.count
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { !rig.engine.capturePipeline.isBusy }, timeout: 3), "released", file: file, line: line)
        settle(0.3)
        XCTAssertEqual(rig.camera.warmUps.count, warmUps, "nothing warms the camera on Home", file: file, line: line)
        XCTAssertFalse(rig.camera.running, "the camera stays stopped", file: file, line: line)
    }

    /// An interruption spoils a trip's photo: its retry waits for the interruption's end.
    private func spoilAPhotoWithAnInterruption(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        rig.camera.stillError = CameraController.CameraError.captureFailed
        rig.camera.interruptionReasonValue = .anotherApp
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.engine.tripResponder.captureRetry != nil && !rig.engine.tripResponder.isHandlingTrigger
                                    && !rig.engine.capturePipeline.isBusy }, timeout: 3),
                      "the spoiled photo's retry waits", file: file, line: line)
        settle(0.3)
        rig.camera.stillError = nil
        rig.camera.interruptionReasonValue = nil
    }

    /// The interruption ends: the retry's photo, held, has the camera.
    private func holdTheRetrysPhoto(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.holdStills = true
        let stills = rig.camera.stills.count
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { rig.camera.stills.count > stills }, timeout: 3), "the retry's photo holds the camera",
                      file: file, line: line)
    }

    /// Armed (with `retryTiming`): a spoiled photo's retry, due while a flood's photo has the camera, past its slot.
    private func floodOverAnExpiringRetry(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        arm(rig, file: file, line: line)
        spoilAPhotoWithAnInterruption(rig, file: file, line: line)
        holdAFloodPhoto(rig, file: file, line: line)
        rig.camera.onSessionEvent?(.interruptionEnded)   // the retry is due, but the flood has the camera
        settle(0.7)   // past the retry's slot
    }

    /// Past an earlier capture's clock, then a disarm and an arm again, the capture still holding the camera.
    private func armOverAnExpiredCapture(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        arm(rig, file: file, line: line)
        holdATripsPhoto(rig, file: file, line: line)
        XCTAssertTrue(pump(until: { rig.engine.cameraNotice?.hasPrefix("Camera unavailable - response timed out") == true },
                           timeout: 4), "past the attempt's clock", file: file, line: line)
        rig.engine.disarm()
        arm(rig, file: file, line: line)
    }

    private func incident(_ rig: Rig) -> Event? {
        rig.store.events.first { !$0.isStateChange && !$0.triggeredSensors.isEmpty }
    }

    private func withMedia(_ rig: Rig) -> Event? {
        rig.store.events.first { $0.mediaFilename != nil }
    }

    // MARK: Vision

    final class SteadyClock { var now: TimeInterval = 1_000 }

    private static let size = VisionFrame.width * VisionFrame.height
    /// What the rear lens sees: the room, still.
    static let rearRoom = VisionFrame(luma: [UInt8](repeating: 100, count: size))
    /// What the front lens sees: the ceiling's bands, still.
    static let frontCeiling = VisionFrame(luma: (0..<size).map { ($0 / VisionFrame.width) % 8 < 4 ? UInt8(40) : UInt8(200) })
    /// The room with a hand across half of it.
    static let handAcross = VisionFrame(luma: (0..<size).map { $0 % VisionFrame.width < VisionFrame.width / 2 ? UInt8(20) : UInt8(220) })

    /// Camera "Rear (face-down)", Instant, Vision on, armed, with Vision's reference set on the rear lens's room.
    private func visionRig() throws -> (Rig, SteadyClock) {
        let rig = makeRig {
            $0.cameraPosition = .rear
            $0.enabledSensors.insert(.vision)
        }
        let clock = SteadyClock()
        arm(rig)
        let vision = try XCTUnwrap(rig.engine.monitors[.vision] as? VisionMonitor, "Vision runs")
        vision.uptimeForTesting = { clock.now }
        for _ in 0..<5 { frame(rig, clock, Self.rearRoom) }
        return (rig, clock)
    }

    private func frame(_ rig: Rig, _ clock: SteadyClock, _ frame: VisionFrame) {
        clock.now += 0.1
        rig.camera.onVisionFrame?(frame, nil)
    }

    private func visionTripped(_ rig: Rig) -> Bool {
        settle(0.1)
        return rig.store.events.contains { $0.triggeredSensors.contains(.vision) && !$0.isStateChange }
            || rig.engine.state == .triggered
    }

    /// A front photo (`trip`), refused with `failure` when one is given, its response's end, and the release's return to
    /// the rear lens, held before the camera's queue when `holdingTheRestore`.
    private func frontPhoto(_ rig: Rig, holdingTheRestore: Bool = false, failingWith failure: Error? = nil,
                            trip: (Rig) -> Void, file: StaticString = #filePath, line: UInt = #line) {
        rig.camera.holdStills = true
        let before = rig.camera.stills.count
        trip(rig)
        XCTAssertTrue(pump(until: { rig.camera.stills.count > before }, timeout: 3), "the front photo", file: file, line: line)
        rig.camera.stillError = failure   // refused at the lens, after the front lens was warmed
        rig.camera.holdNextWarmUp = holdingTheRestore
        rig.camera.releaseStills()
        if holdingTheRestore {
            XCTAssertTrue(pump(until: { rig.camera.heldWarmUps == 1 }, timeout: 2),
                          "the release puts the camera back on the rear lens", file: file, line: line)
        } else {
            XCTAssertTrue(pump(until: { !rig.engine.tripResponder.isHandlingTrigger && !rig.engine.capturePipeline.isBusy },
                               timeout: 3), "the response ended", file: file, line: line)
        }
        rig.camera.stillError = nil
    }

    private func assertVisionReturnsToTheRearLens(failingWith failure: Error? = nil, trip: (Rig) -> Void,
                                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let (rig, clock) = try visionRig()
        frontPhoto(rig, holdingTheRestore: true, failingWith: failure, trip: trip, file: file, line: line)
        clock.now += 4.5   // the capture's 4 s pause lapses while the front lens's frames still arrive
        for _ in 0..<6 { frame(rig, clock, Self.frontCeiling) }
        clock.now += 1.5   // the switch back lands under 5 s later
        rig.camera.releaseHeldWarmUp()
        XCTAssertTrue(pump(until: { rig.camera.visionLens == .rear }, timeout: 2), "the camera is back on the rear lens",
                      file: file, line: line)
        settle(0.1)
        for _ in 0..<6 { frame(rig, clock, Self.rearRoom) }
        XCTAssertFalse(visionTripped(rig), "no trip on two views of a still room", file: file, line: line)
        for _ in 0..<3 { frame(rig, clock, Self.handAcross) }
        XCTAssertTrue(visionTripped(rig), "a movement the rear lens sees trips", file: file, line: line)
    }

    private func assertNoTripOnAMovement(_ rig: Rig, _ clock: SteadyClock, _ why: String,
                                         file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<4 { frame(rig, clock, Self.rearRoom) }
        for _ in 0..<3 { frame(rig, clock, Self.handAcross) }
        XCTAssertFalse(visionTripped(rig), "no trip: \(why)", file: file, line: line)
    }

    private func assertACurrentWarmUpEndsThePause(_ rig: Rig, _ clock: SteadyClock,
                                                  file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.warmActiveCamera()
        settle(0.3)
        for _ in 0..<5 { frame(rig, clock, Self.rearRoom) }
        for _ in 0..<3 { frame(rig, clock, Self.handAcross) }
        XCTAssertTrue(visionTripped(rig), "a current warm-up ended the pause: a movement trips", file: file, line: line)
    }
}
