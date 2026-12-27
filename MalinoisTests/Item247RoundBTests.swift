//
//  Item247RoundBTests.swift
//  MalinoisTests
//
//  BACKLOG item 247's M1 with D1, 1.14's round b (item 248's step A2; ADR 0089). The sensors start when calibration
//  ends, before the 6-second "Calibrated" card, but the charger handler and the camera's standby check waited for the
//  armed state, and nothing applied the camera-readiness setting when the card ended: in Auto, a plug-in under the card
//  left the camera cold for the whole armed session (the Vision tripwire saw nothing), and an unplug there left it warm
//  on battery. Written before the fix, red at its commit against a compile-only seam (`chargingForTesting`, the charging
//  state the engine reads); the guards pass either side.
//

import XCTest
@testable import Malinois

@MainActor
final class Item247RoundBTests: XCTestCase {
    // The MainActor tests and XCTest's synchronous main-thread tearDown are the only accesses.
    nonisolated(unsafe) private var storesForTeardown: [EventStore] = []

    private struct Rig {
        let engine: MonitoringEngine
        let camera: FakeCamera
        let store: EventStore
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem247RoundB")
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

    // MARK: - D1: the charger under the "Calibrated" card

    /// On battery at go-live the camera stands down (Auto); plugged in under the card, it warms, as charging keeps it
    /// ready, with the Power tripwire off (on, the plug-in trips and the response sets the camera right). The three tests of a
    /// charger that is heard tell it by iOS's own notice: a Malinois that no longer listened left Vision without its camera on a
    /// charger, and the camera running on battery (BACKLOG 290, the audit's 26).
    func testAPlugInUnderTheCalibratedCardWarmsTheCamera() {
        let rig = makeRig(charging: false, card: 30)
        underTheCard(rig)
        let warmed = rig.camera.warmUps.count
        IOSNotice.charger(true, rig.engine)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed for the armed session")
    }

    /// On a charger at go-live the camera is warm; unplugged under the card, it stands down after the standby delay, as
    /// on battery it should.
    func testAnUnplugUnderTheCalibratedCardStandsTheCameraDown() {
        let rig = makeRig(charging: true, card: 30)
        underTheCard(rig)
        let stoodDown = rig.camera.shutDowns
        IOSNotice.charger(false, rig.engine)
        XCTAssertTrue(pump(until: { rig.camera.shutDowns > stoodDown }, timeout: 2), "stood down on battery")
    }

    /// The guard: once the screen is covert, a plug-in warms the camera, as it did.
    func testAPlugInWhileWatchingWarmsTheCamera() {
        let rig = makeRig(charging: false, card: 0.1)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 5), "armed")
        pump(until: { false }, timeout: 0.3)   // what going live owed has come
        let warmed = rig.camera.warmUps.count
        IOSNotice.charger(true, rig.engine)
        XCTAssertTrue(pump(until: { rig.camera.warmUps.count > warmed }, timeout: 2), "warmed while watching")
    }

    /// The guard: before the sensors run (calibrating), a charger change warms nothing. Going live then applies it:
    /// `Item247RoundB2Tests.testGoingLiveAppliesAChargerChangeMadeWhileCalibrating` (fable-b5).
    func testAChargerChangeBeforeTheSensorsRunWaitsForGoingLive() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 30      // calibration still under way through the test
        let rig = makeRig(charging: false, timing: timing)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .calibrating }, timeout: 5), "calibrating")
        XCTAssertNil(rig.engine.armedSince, "the sensors are not running yet")
        pump(until: { false }, timeout: 0.3)
        let warmed = rig.camera.warmUps.count
        rig.engine.handleBatteryStateChange(charging: true)
        pump(until: { rig.camera.warmUps.count > warmed }, timeout: 1)
        XCTAssertEqual(rig.camera.warmUps.count, warmed, "nothing warmed before the sensors run")
    }

    /// The guard: a trip under the card is answered, as before (the screen goes covert first, ADR 0063).
    func testATripUnderTheCalibratedCardIsAnswered() {
        let rig = makeRig(charging: false, card: 30)
        underTheCard(rig)
        rig.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { rig.store.events.contains { !$0.isStateChange } }, timeout: 3), "the trip's event")
    }

    // MARK: - The phase (ADR 0089)

    /// Every state, the sensors started or not: the phase, and its three questions.
    func testThePhaseAndItsThreeQuestionsForEveryState() {
        // The answers: whether the sensors run, whether the screen is covert, whether they run with no trip answered.
        typealias Row = (state: MonitoringState, started: Bool, phase: SessionPhase, answers: (Bool, Bool, Bool))
        let rows: [Row] = [
            (.disarmed, false, .disarmed, (false, false, false)), (.disarmed, true, .disarmed, (false, false, false)),
            (.guidedAccessCheck, false, .guidedAccessCheck, (false, false, false)),
            (.guidedAccessCheck, true, .guidedAccessCheck, (false, false, false)),
            (.arming, false, .countdown, (false, false, false)), (.arming, true, .countdown, (false, false, false)),
            (.calibrating, false, .calibrating, (false, false, false)), (.calibrating, true, .card, (true, false, true)),
            (.armed, false, .watching, (true, true, true)), (.armed, true, .watching, (true, true, true)),
            (.triggered, false, .responding, (true, true, false)), (.triggered, true, .responding, (true, true, false)),
        ]
        for row in rows {
            let phase = SessionPhase(state: row.state, sensorsStarted: row.started)
            let label = "\(row.state), started \(row.started)"
            XCTAssertEqual(phase, row.phase, label)
            XCTAssertEqual(phase.sensorsRunning, row.answers.0, "running: \(label)")
            XCTAssertEqual(phase.covert, row.answers.1, "covert: \(label)")
            XCTAssertEqual(phase.runningAndIdle, row.answers.2, "running and idle: \(label)")
        }
    }

    /// The engine's phase through a real arm: calibrating, the card with the sensors running, then watching.
    func testTheEnginesPhaseFollowsAnArm() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 0.5
        let rig = makeRig(charging: false, card: 0.5, timing: timing)
        XCTAssertEqual(rig.engine.sessionPhase, .disarmed)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .calibrating }, timeout: 5), "calibrating")
        XCTAssertNil(rig.engine.armedSince)
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .card }, timeout: 5), "the card")
        XCTAssertNotNil(rig.engine.armedSince, "the sensors run under the card")
        XCTAssertTrue(pump(until: { rig.engine.sessionPhase == .watching }, timeout: 5), "watching")
        rig.engine.disarm()
        XCTAssertEqual(rig.engine.sessionPhase, .disarmed)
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
        XCTAssertTrue(pump(until: { rig.engine.showingCalibrationReview && rig.engine.armedSince != nil }, timeout: 5),
                      "live under the card", file: file, line: line)
        XCTAssertEqual(rig.engine.state, .calibrating, "the card is part of calibrating", file: file, line: line)
        XCTAssertEqual(rig.engine.sessionPhase, .card, file: file, line: line)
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
