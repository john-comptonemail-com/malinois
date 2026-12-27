//
//  Item247RoundATests.swift
//  MalinoisTests
//
//  BACKLOG item 247, 1.14's round a (item 248's step A1): the small defects the inventory of the app's implicit state
//  machines found (docs/design/implicit-states.md). D2: a disarm inside a flood's quiet window dropped the flood's
//  final push, so iCloud kept the tenth trip's count. D3: a recovery countdown sent to the background logged its lapse,
//  and the relaunch recorded the same interruption again. Item 74's line 6: a background before the sensors are live was
//  named as one while armed. D4: an interruption's end cleared a warning that had replaced its own. D5: the low-volume
//  warning was sampled at the countdown's start only. D8: an entry the PIN pad could not check was shown as a wrong PIN.
//  And the guard `stopDryRun` lacked (items 242 (c) and 243's fable-6): closing Test Sensors after arming began took
//  the session's Pro snapshot away. Written before the fixes, red at their commit against compile-only seams; the
//  guards pass either side.
//

import XCTest
@testable import Malinois

@MainActor
final class Item247RoundATests: XCTestCase {
    private let defaults = UserDefaults.standard
    // The MainActor tests and XCTest's synchronous main-thread tearDown are the only accesses.
    nonisolated(unsafe) private var storesForTeardown: [EventStore] = []

    private struct Rig {
        let engine: MonitoringEngine
        let camera: FakeCamera
        let store: EventStore
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem247RoundA")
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

    // MARK: - D2: the flood's final count at a disarm

    /// A disarm inside a flood's quiet window sends the flood's final count to iCloud, as the window's own end does
    /// (`scheduleSustainedClear`). Before, the timer was stopped and the anchor cleared unsent: iCloud and the other
    /// devices kept the tenth trip's count while this phone's log had the true one.
    func testADisarmInsideAFloodsQuietWindowSendsItsFinalCount() {
        let rig = makeRig(timing: Self.floodTiming)
        var pushed: [Event] = []
        rig.engine.cloudCoordinator.factPushedForTesting = { pushed.append($0) }
        defer { rig.engine.cloudCoordinator.factPushedForTesting = nil }
        arm(rig)
        guard let anchor = openFlood(rig, count: 13) else { return }
        let lastPushed = { pushed.last { $0.id == anchor }?.sustainedCount }
        XCTAssertEqual(lastPushed(), 10, "the tenth count went up as it came")
        rig.engine.disarm()
        XCTAssertEqual(lastPushed(), 13, "the disarm sends the flood's final count")
    }

    /// The seal goes with the armed session's Pro, as the disarm's own record does: a trial that ran out during the
    /// session still sends the flood's final count. Sealed after the disarm released the session's snapshot, the push
    /// was refused.
    func testADisarmSendsTheFinalCountWhenTheTrialRanOutDuringTheSession() {
        let pro = ProEntitlements(resolvedAs: .trial)
        let rig = makeRig(timing: Self.floodTiming, entitlements: pro)
        var pushed: [Event] = []
        rig.engine.cloudCoordinator.factPushedForTesting = { pushed.append($0) }
        defer { rig.engine.cloudCoordinator.factPushedForTesting = nil }
        arm(rig)
        guard let anchor = openFlood(rig, count: 4) else { return }
        pro.resolveForTesting(as: .free)   // the trial runs out
        rig.engine.disarm()
        XCTAssertEqual(pushed.last { $0.id == anchor }?.sustainedCount, 4, "sent under the session's Pro")
    }

    // MARK: - D3 and item 74's line 6: the records of a lapse

    /// A recovery countdown sent to the background logged its lapse then; iOS ended the app; the relaunch does not
    /// record the same interruption again, as the armed marker's branch already did not.
    func testALapseLoggedDuringARecoveryCountdownIsNotRecordedAgainAtTheRelaunch() {
        let store = EventStore()
        let lapse = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], interrupted: true)
        store.add(lapse)
        defaults.set(true, forKey: MonitoringEngine.recoveryInProgressKey)
        defaults.set(true, forKey: MonitoringEngine.armingInProgressKey)
        defaults.set(true, forKey: MonitoringEngine.backgroundLapseLoggedKey)
        let rig = launch(store: store)
        // Read as the recovery hands over (it retires its own marker then): the foreground that runs it clears the
        // lapse's marker itself afterwards, so a look after `handleScenePhase` would not tell (chain a's undo check,
        // mutation 5).
        var markerAtHandoff: Bool?
        rig.engine.recoveryMarkerRetiredForTesting = { key in
            guard key == MonitoringEngine.recoveryInProgressKey else { return }
            markerAtHandoff = self.defaults.bool(forKey: MonitoringEngine.backgroundLapseLoggedKey)
        }
        defer { rig.engine.recoveryMarkerRetiredForTesting = nil }
        rig.engine.handleScenePhase(true)
        XCTAssertEqual(store.events.filter { $0.interrupted == true }.map(\.id), [lapse.id], "one record of one interruption")
        XCTAssertEqual(markerAtHandoff, false, "the recovery retired the lapse's marker it took as its record")
        XCTAssertTrue(defaults.bool(forKey: MonitoringEngine.pendingReArmKey), "the re-arm is still owed")
    }

    /// The guard: a restart during the recovery countdown is recorded at the relaunch, the lapse logged or not, as a
    /// restart is in the armed marker's branch (item 53).
    func testARestartDuringARecoveryCountdownIsStillRecorded() {
        let store = EventStore()
        store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], interrupted: true))
        defaults.set(true, forKey: MonitoringEngine.recoveryInProgressKey)
        defaults.set(true, forKey: MonitoringEngine.armingInProgressKey)
        defaults.set(true, forKey: MonitoringEngine.backgroundLapseLoggedKey)
        defaults.set(1_000.0, forKey: MonitoringEngine.armedBootTimeKey)      // a boot long before this one
        defaults.set(5_000.0, forKey: MonitoringEngine.armedBootStampAtKey)
        let rig = launch(store: store)
        rig.engine.handleScenePhase(true)
        XCTAssertTrue(store.events.contains { $0.interruptionCause == InterruptionCause.rebooted.rawValue },
                      "the restart's own record")
    }

    /// A background while calibrating, before the sensors are live, is named as one during the countdown (item 74's
    /// line 6), not as one while armed.
    func testABackgroundBeforeTheSensorsAreLiveIsNamedAsDuringTheCountdown() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 30      // calibration still under way through the test
        let rig = makeRig(timing: timing)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .calibrating }, timeout: 5), "calibrating")
        XCTAssertNil(rig.engine.armedSince, "the sensors are not live yet")
        rig.engine.handleEnteredBackground()
        XCTAssertEqual(rig.store.events.last { $0.interrupted == true }?.interruptionCause,
                       InterruptionCause.backgroundedDuringCountdown.rawValue)
    }

    /// The guard: under the "Calibrated" card the sensors are live, so a background there is one while armed.
    func testABackgroundUnderTheCalibratedCardIsNamedAsWhileArmed() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationReview = 30        // the card stays up through the test
        let rig = makeRig(timing: timing)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.showingCalibrationReview && rig.engine.armedSince != nil }, timeout: 5),
                      "live under the card")
        rig.engine.handleEnteredBackground()
        XCTAssertEqual(rig.store.events.last { $0.interrupted == true }?.interruptionCause,
                       InterruptionCause.backgrounded.rawValue)
    }

    // MARK: - D4: an interruption's end and another warning

    /// The camera fails while an interruption's warning shows; the interruption's end clears only its own warning, so
    /// Home goes on saying the camera failed.
    func testAnInterruptionsEndLeavesAWarningThatReplacedItsOwn() {
        let rig = makeRig()
        arm(rig)
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertTrue(pump(until: { rig.engine.cameraNotice != nil }, timeout: 2), "the interruption's warning")
        let interruption = rig.engine.cameraNotice
        rig.camera.onSessionEvent?(.runtimeError("test"))
        XCTAssertTrue(pump(until: { rig.engine.cameraNotice != interruption }, timeout: 2), "the failure's warning")
        let failure = rig.engine.cameraNotice
        rig.camera.onSessionEvent?(.interruptionEnded)
        pump(until: { rig.engine.cameraNotice != failure }, timeout: 1)
        XCTAssertEqual(rig.engine.cameraNotice, failure, "the failure's warning stays")
    }

    /// The guard: with no other warning in between, the interruption's end clears its own.
    func testAnInterruptionsEndClearsItsOwnWarning() {
        let rig = makeRig()
        arm(rig)
        rig.camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertTrue(pump(until: { rig.engine.cameraNotice != nil }, timeout: 2), "the interruption's warning")
        rig.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { rig.engine.cameraNotice == nil }, timeout: 2), "cleared at the end")
    }

    // MARK: - D5: the low-volume warning during the countdown

    /// The warning follows the volume while the countdown shows it: turned up, it goes.
    func testTheLowVolumeWarningGoesWhenTheVolumeIsTurnedUpDuringTheCountdown() {
        let rig = makeRig { settings in
            settings.responseMode = .siren
            settings.gracePeriodSeconds = 10
        }
        var volume: Float = 0.2
        rig.engine.outputVolumeForTesting = { volume }
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .arming }, timeout: 3), "the countdown")
        XCTAssertTrue(rig.engine.sirenVolumeLow, "low at the countdown's start")
        volume = 0.9
        XCTAssertTrue(pump(until: { !rig.engine.sirenVolumeLow }, timeout: 3), "the warning goes")
    }

    /// The guard: a volume left low keeps the warning through the countdown.
    func testTheLowVolumeWarningStaysWhileTheVolumeStaysLow() {
        let rig = makeRig { settings in
            settings.responseMode = .siren
            settings.gracePeriodSeconds = 10
        }
        rig.engine.outputVolumeForTesting = { 0.2 }
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .arming }, timeout: 3), "the countdown")
        pump(until: { !rig.engine.sirenVolumeLow }, timeout: 1.5)
        XCTAssertTrue(rig.engine.sirenVolumeLow)
    }

    // MARK: - D8: an entry the PIN pad could not check

    /// A refusal that compared no PIN (a lockout the pad had not shown yet, a sealed Keychain) is not shown as a wrong
    /// PIN: no red caption, no shake, as it is not recorded as an attempt (`recordsAttempt`).
    func testAnEntryThePadCouldNotCheckIsNotShownAsAWrongPIN() {
        XCTAssertFalse(PINEntryView.showsIncorrect(.notChecked))
        XCTAssertTrue(PINEntryView.showsIncorrect(.wrong), "a real wrong guess still shows")
        XCTAssertFalse(PINEntryView.showsIncorrect(.correct))
    }

    // MARK: - The guard on stopDryRun (items 242 (c) and 243's fable-6)

    /// Arming ends Test Sensors itself; the sheet's own close, after arming began, leaves the session alone: its Pro
    /// snapshot stays, so Sound and Vision stay on for it.
    func testClosingTestSensorsAfterArmingBeganLeavesTheSessionsProSnapshot() {
        let rig = makeRig { $0.gracePeriodSeconds = 10 }
        rig.engine.startDryRun()
        XCTAssertTrue(rig.engine.dryRunActive, "Test Sensors running")
        rig.engine.beginArming()
        XCTAssertFalse(rig.engine.dryRunActive, "arming ended it")
        XCTAssertTrue(rig.engine.armedPro, "the session's Pro snapshot")
        rig.engine.stopDryRun()   // the sheet's onDisappear, as the screen changes
        XCTAssertTrue(rig.engine.armedPro, "closing Test Sensors left the session alone")
    }

    // MARK: - Helpers

    /// A flood stays open through a test, and takes no cadence still.
    private static let floodTiming: EngineTiming = {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sustainedIdleClear = 10
        timing.floodCaptureInterval = 60
        timing.floodSendInterval = 0   // every tenth trip, not once in 20 seconds (since 1.17)
        return timing
    }()

    /// Ordinary trips up to the flood threshold, the flood's onset (a full capture, then its anchor), and coalesced
    /// trips until the anchor's count is `count`. Returns the anchor's id.
    private func openFlood(_ rig: Rig, count target: Int, file: StaticString = #filePath, line: UInt = #line) -> UUID? {
        for _ in 0..<MonitoringEngine.floodTripThreshold {
            rig.engine.handleTrip(.motion)
            XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 3), "an ordinary trip's response",
                          file: file, line: line)
        }
        rig.engine.handleTrip(.motion)
        let anchorID = { rig.store.events.first { !$0.isStateChange && $0.sustainedCount != nil }?.id }
        XCTAssertTrue(pump(until: { rig.engine.state == .armed && anchorID() != nil }, timeout: 5), "the flood's anchor",
                      file: file, line: line)
        guard let anchor = anchorID() else { return nil }
        let count = { rig.store.events.first { $0.id == anchor }?.sustainedCount ?? 0 }
        while count() < target {
            let before = count()
            rig.engine.handleTrip(.motion)
            guard pump(until: { count() > before }, timeout: 3) else {
                XCTFail("a trip not coalesced at \(before)", file: file, line: line)
                return nil
            }
        }
        return anchor
    }

    private func makeRig(timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                         entitlements: ProEntitlements = ProEntitlements(resolvedAs: .trial),
                         configure: (AppSettings) -> Void = { _ in }) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.captureMode = .photo
        settings.cameraPosition = .front
        settings.cameraReadiness = .auto
        settings.cloudBackup = true
        configure(settings)
        let camera = FakeCamera()
        let store = EventStore()
        storesForTeardown.append(store)
        let cloud = CloudExfiltrator()
        cloud.accountIdentityForTesting = { nil }
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera, entitlements: entitlements, timing: timing))
        return Rig(engine: engine, camera: camera, store: store)
    }

    private func arm(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 5), "armed", file: file, line: line)
    }

    /// A launch while the phone is locked, so the recovery waits for the foreground (as Item175RecoveryMarkerTests).
    private func launch(store: EventStore) -> Rig {
        storesForTeardown.append(store)
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        let cloud = CloudExfiltrator()
        cloud.accountIdentityForTesting = { nil }
        let camera = FakeCamera()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera,
                                                          entitlements: ProEntitlements.unresolvedForTesting(),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          protectedDataAvailable: { false }))
        return Rig(engine: engine, camera: camera, store: store)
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
