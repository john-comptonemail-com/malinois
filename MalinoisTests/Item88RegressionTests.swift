//
//  Item88RegressionTests.swift
//  MalinoisTests
//
//  The launch recovery can wait, for the unlock or for the app becoming active. Two other paths act on
//  the same persisted flags, the re-arm owed at the start's own step and the foreground pass, and
//  either can come before it:
//   - were the step to re-arm an owed session first, the recovery would then read that
//     countdown's own marker as a killed countdown and record a false interruption;
//   - were the foreground pass to clear the "lapse already logged" flag first, the recovery would
//     then record the same lapse a second time.
//  So a waiting launch recovery runs at the start of the foreground pass, and the start's own step
//  leaves an owed re-arm to it while it waits.
//

import XCTest
@testable import Malinois

@MainActor
final class Item88RegressionTests: XCTestCase {

    // The persisted keys these tests plant, spelled out (the item 73 precedent): a renamed key on
    // disk is a behavior change the tests must catch. TestIsolation clears every recovery flag.
    private static let armedMarkerKey = "com.malinois.armedSession.brightness"
    private static let pendingReArmKey = "com.malinois.recovery.pendingReArm"
    private static let backgroundLapseLoggedKey = "com.malinois.armed.backgroundLapseLogged"

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem88")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// An engine built the way the app builds one at launch, reading the phone as locked (UIKit's
    /// answer inside `MalinoisApp.init`), so its recovery waits. Its start's own step
    /// runs on the next turn of the run loop. A grace period keeps the
    /// recovery's countdown open.
    private func makeRig() -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 5
        settings.requireGuidedAccess = false
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          protectedDataAvailable: { false }))
        return Rig(engine: engine, store: store)
    }

    private func interruptionRecords(_ rig: Rig) -> Int {
        rig.store.events.filter { $0.interrupted ?? false }.count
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

    /// Spins the main run loop for `seconds`.
    private func settle(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    // MARK: - The start's own step first

    /// A re-arm owed by an earlier launch, with the start's own step coming before the app is
    /// active: the re-arm runs once, and no interruption is recorded, because none happened in
    /// this launch.
    func testAnOwedReArmIsNotRecordedAsAnInterruptionWhenTheEntitlementResolvesFirst() {
        UserDefaults.standard.set(true, forKey: Self.pendingReArmKey)
        let rig = makeRig()
        settle(0.3)   // the start's own step, before the app is active
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(pump(until: { rig.engine.state == .arming }, timeout: 3), "the owed re-arm's countdown")
        settle(0.3)
        XCTAssertEqual(interruptionRecords(rig), 0, "nothing was interrupted in this launch")
        rig.engine.disarm()
    }

    // MARK: - The foreground pass first

    /// Guided Access on, a side-button lock logged the lapse, and iOS ended the suspended app
    /// overnight. When the owner opens it, the foreground pass runs before the waiting recovery:
    /// the lapse is not recorded a second time.
    func testALapseAlreadyLoggedIsNotRecordedAgainWhenTheForegroundPassRunsFirst() {
        UserDefaults.standard.set(0.5, forKey: Self.armedMarkerKey)
        UserDefaults.standard.set(true, forKey: Self.backgroundLapseLoggedKey)
        let rig = makeRig()
        rig.engine.handleScenePhase(true)   // SwiftUI's scene activation, ahead of the notice's hop
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(pump(until: { UserDefaults.standard.object(forKey: Self.armedMarkerKey) == nil }, timeout: 3),
                      "the recovery ran: the marker is consumed")
        settle(0.3)
        XCTAssertEqual(interruptionRecords(rig), 0, "the lapse's own record already says it")
        rig.engine.disarm()
    }

    /// The same launch in the other order (the notice's hop first) records nothing more either:
    /// the order no longer matters.
    func testALapseAlreadyLoggedIsNotRecordedAgainWhenTheNoticeRunsFirst() {
        UserDefaults.standard.set(0.5, forKey: Self.armedMarkerKey)
        UserDefaults.standard.set(true, forKey: Self.backgroundLapseLoggedKey)
        let rig = makeRig()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(pump(until: { UserDefaults.standard.object(forKey: Self.armedMarkerKey) == nil }, timeout: 3))
        rig.engine.handleScenePhase(true)
        settle(0.3)
        XCTAssertEqual(interruptionRecords(rig), 0)
        rig.engine.disarm()
    }
}
