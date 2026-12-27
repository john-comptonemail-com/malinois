//
//  Item247RoundB2Tests.swift
//  MalinoisTests
//
//  BACKLOG item 247's M1, 1.14's round b2 (item 248; the owner's "a" of 2026-11-16; ADR 0089, amended): three places
//  Fable's look at round b found. The sensors run under the "Calibrated" card, yet a camera runtime error or an
//  interruption's end there warmed nothing again, so the camera stayed down for the armed session (fable-b1); a plug-in
//  or unplug the app slept through (a Guided Access lock suspends it, and iOS replays no battery notification: R3.3)
//  never reached the camera-readiness setting (fable-b2); and the arming flow's cancel, which needs no PIN, accepted the
//  card and ended a live armed session (fable-b3, item 140's A4). Written before the fix, red at its commit; the guards
//  pass either side, one of them showing what round b's guard named: going live applies a charger change made while
//  calibrating (fable-b5).
//

import XCTest
@testable import Malinois

@MainActor
final class Item247RoundB2Tests: XCTestCase {
    // The MainActor tests and XCTest's synchronous main-thread tearDown are the only accesses.
    nonisolated(unsafe) private var storesForTeardown: [EventStore] = []

    private struct Rig {
        let engine: MonitoringEngine
        let camera: FakeCamera
        let store: EventStore
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem247RoundB2")
    }

    override func tearDown() {
        let stores = storesForTeardown
        MainActor.assumeIsolated {
            TestIsolation.letQueuedWorkLand()
            TestIsolation.disarmTrackedEngines()
            stores.forEach { $0.drainIOForTesting() }
        }
        storesForTeardown.removeAll()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - fable-b1: a camera failure under the "Calibrated" card

    /// Kept warm (Auto on a charger), the camera fails under the card: it is on the record and warmed again, as the same
    /// failure a second after the card is.
    func testACameraRuntimeErrorUnderTheCalibratedCardRewarmsTheCamera() {
        let rig = makeRig(charging: true, card: 30)
        underTheCard(rig)
        let warmed = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.runtimeError("media services were reset"))
        XCTAssertTrue(pump(until: { rig.store.events.contains { $0.stateChange == "cameraError" } }, timeout: 3),
                      "the failure is on the record")
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed again under the card")
    }

    /// An interruption that ends under the card: the camera is warmed again, as it is once the screen is covert.
    func testAnInterruptionEndingUnderTheCalibratedCardRewarmsTheCamera() {
        let rig = makeRig(charging: true, card: 30)
        underTheCard(rig)
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertTrue(pump(until: { rig.engine.cameraNotice != nil }, timeout: 2), "the interruption shows")
        let warmed = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed again under the card")
    }

    /// The guard: before the sensors run (calibrating), neither warms the camera again; going live does that.
    func testBeforeTheSensorsRunACameraFailureWarmsNothing() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 30      // calibration still under way through the test
        let rig = makeRig(charging: true, timing: timing)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .calibrating }, timeout: 5), "calibrating")
        pump(until: { false }, timeout: 0.3)   // the arm's own warm-up has come
        let warmed = rig.camera.warmUps.count
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        rig.camera.onSessionEvent?(.interruptionEnded)
        rig.camera.onSessionEvent?(.runtimeError("media services were reset"))
        pump(until: { rig.camera.warmUps.count > warmed }, timeout: 0.5)
        XCTAssertEqual(rig.camera.warmUps.count, warmed, "nothing warmed before the sensors run")
    }

    // MARK: - fable-b2: a charger change the app slept through

    /// Armed on battery in Auto, the camera cold; plugged in while a lock had the app suspended, then woken: the camera
    /// is warmed, as charging keeps it ready.
    func testAPlugInTheAppSleptThroughWarmsTheCameraOnItsReturn() {
        let rig = makeRig(charging: false)
        watching(rig)
        let warmed = rig.camera.warmUps.count
        rig.engine.handleEnteredBackground()
        rig.engine.chargingForTesting = true   // plugged in during the lock: no notification, then or after
        rig.engine.handleScenePhase(true)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed on the charger")
    }

    /// The same under the "Calibrated" card, where the sensors run too: locked there, plugged in, and woken.
    func testAPlugInTheAppSleptThroughUnderTheCardWarmsTheCameraOnItsReturn() {
        let rig = makeRig(charging: false, card: 30)
        underTheCard(rig)
        let warmed = rig.camera.warmUps.count
        rig.engine.handleEnteredBackground()
        rig.engine.chargingForTesting = true
        rig.engine.handleScenePhase(true)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed on the charger")
    }

    /// Armed on a charger, the camera warm; unplugged during a lock: on its return the camera stands down after the
    /// standby delay, as on battery it should.
    func testAnUnplugTheAppSleptThroughStandsTheCameraDownOnItsReturn() {
        let rig = makeRig(charging: true)
        watching(rig)
        let stoodDown = rig.camera.shutDowns
        rig.engine.handleEnteredBackground()
        rig.engine.chargingForTesting = false   // unplugged during the lock
        rig.engine.handleScenePhase(true)
        XCTAssertTrue(pump(until: { rig.camera.shutDowns > stoodDown }, timeout: 2), "stood down on battery")
    }

    /// Test Sensors keeps the camera as an armed session does (item 190's codex-2): back from a lock, its Vision row's
    /// camera follows a plug-in made meanwhile too.
    func testTestSensorsBackFromALockFollowsAPlugInMadeMeanwhile() {
        let rig = makeRig(charging: false)
        rig.engine.startDryRun()
        XCTAssertTrue(rig.engine.dryRunActive, "Test Sensors running")
        pump(until: { false }, timeout: 0.3)
        let warmed = rig.camera.warmUps.count
        rig.engine.chargingForTesting = true
        rig.engine.handleScenePhase(true)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed for the Vision row")
        rig.engine.stopDryRun()
    }

    /// The guard: a return with the charger as it was leaves the camera alone.
    func testAReturnWithTheChargerAsItWasLeavesTheCameraAlone() {
        let rig = makeRig(charging: true)
        watching(rig)
        let warmed = rig.camera.warmUps.count
        let stoodDown = rig.camera.shutDowns
        rig.engine.handleEnteredBackground()
        rig.engine.handleScenePhase(true)
        pump(until: { rig.camera.warmUps.count > warmed || rig.camera.shutDowns > stoodDown }, timeout: 0.5)
        XCTAssertEqual(rig.camera.warmUps.count, warmed, "no warm-up")
        XCTAssertEqual(rig.camera.shutDowns, stoodDown, "no stand-down")
    }

    // MARK: - fable-b3: the cancel that needs no PIN, and the card (item 140's A4)

    /// Under the card the sensors run and the armed session is live ("armed" is on the record, its heartbeat begun): the
    /// arming flow's cancel, which needs no PIN, refuses it, as it refuses the armed screen.
    func testACancelUnderTheCalibratedCardLeavesTheArmedSessionLive() {
        let rig = makeRig(charging: false, card: 30)
        underTheCard(rig)
        rig.engine.cancelArming()
        XCTAssertEqual(rig.engine.sessionPhase, .card, "still live under the card")
        XCTAssertNotNil(rig.engine.armedSince)
        pump(until: { false }, timeout: 0.3)
        XCTAssertFalse(rig.store.events.contains { $0.stateChange == "armingCancelled" || $0.stateChange == "disarmed" },
                       "no cancelled countdown and no disarm on the record")
    }

    /// The guard: while it calibrates, before the sensors run, the cancel still ends the arm, on the record as a
    /// cancelled countdown.
    func testACancelWhileCalibratingStillEndsTheArm() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 30
        let rig = makeRig(charging: false, timing: timing)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .calibrating }, timeout: 5), "calibrating")
        rig.engine.cancelArming()
        XCTAssertEqual(rig.engine.state, .disarmed, "the arm ended")
        XCTAssertTrue(pump(until: { rig.store.events.contains { $0.stateChange == "armingCancelled" } }, timeout: 2),
                      "on the record as a cancelled countdown")
    }

    // MARK: - fable-b5: what round b's guard named

    /// A charger change while it calibrates warms nothing then (round b's guard), and going live applies it: the camera
    /// is warmed as the sensors start.
    func testGoingLiveAppliesAChargerChangeMadeWhileCalibrating() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 1.5
        let rig = makeRig(charging: false, card: 30, timing: timing)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .calibrating }, timeout: 5), "calibrating")
        let warmed = rig.camera.warmUps.count
        rig.engine.chargingForTesting = true                  // plugged in: what going live reads
        rig.engine.handleBatteryStateChange(charging: true)   // the system's report, with nothing running yet
        pump(until: { rig.camera.warmUps.count > warmed }, timeout: 0.3)
        XCTAssertEqual(rig.camera.warmUps.count, warmed, "nothing warmed while calibrating")
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .card }, timeout: 5), "live under the card")
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "going live applied the setting")
    }

    // MARK: - Helpers

    /// Auto readiness; the Vision tripwire on (it wants the camera), the Power tripwire off (a plug-in trips nothing);
    /// the charging state the engine reads set by the test; `card` the "Calibrated" card's seconds.
    private func makeRig(charging: Bool, card: TimeInterval = 0.1,
                         timing base: EngineTiming = EngineCharacterizationTests.fastTiming) -> Rig {
        var timing = base
        timing.calibrationReview = card
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.captureMode = .photo
        settings.cameraPosition = .front
        settings.cameraReadiness = .auto
        settings.enabledSensors.insert(.camera)
        settings.enabledSensors.insert(.vision)
        settings.enabledSensors.remove(.power)
        let camera = FakeCamera()
        let store = EventStore()
        storesForTeardown.append(store)
        let cloud = CloudExfiltrator()
        cloud.accountIdentityForTesting = { nil }
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: timing))
        engine.chargingForTesting = charging
        return Rig(engine: engine, camera: camera, store: store)
    }

    /// Arms and waits until the sensors run under the "Calibrated" card, and what going live owed has come.
    private func underTheCard(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .card }, timeout: 5), "live under the card",
                      file: file, line: line)
        pump(until: { false }, timeout: 0.3)
    }

    /// Arms with a short card and waits until the screen is covert, and what going live owed has come.
    private func watching(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .watching }, timeout: 5), "watching", file: file, line: line)
        pump(until: { false }, timeout: 0.3)
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }
}
