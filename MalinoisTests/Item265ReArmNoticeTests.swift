//
//  Item265ReArmNoticeTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3, part 7 (docs/design/owner-told.md, sections 7 and 9; S6; the looks' -18, -20; RULED B): Home's
//  notice that the automatic re-arm was skipped is saved until the next arm. One saved flag, set beside the memory flag
//  and cleared at the arm where the memory flag is cleared, even if that countdown is then cancelled; Home reads it once
//  the settings have loaded. Before, the notice lived in memory, and any later launch dropped it while SECURITY.md said
//  it lasted until the owner's next arm. Written before the change, red at that commit. The end look's -17 (the notice
//  saved before the owed re-arm's marker retires) passes on both sides.
//

import XCTest
@testable import Malinois

@MainActor
final class Item265ReArmNoticeTests: XCTestCase {
    nonisolated private static let lastReArmAttemptKey = "com.malinois.recovery.lastAt"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265ReArm")
        Item265SealedStore.begin()
    }

    override func tearDown() {
        Item265SealedStore.end()
        TestIsolation.tearDown()   // the recovery flags go with it
        super.tearDown()
    }

    /// An engine launched on `settings` (fresh ones when nil), the Pro check resolved as on the phone.
    private func launch(settings given: AppSettings? = nil) -> MonitoringEngine {
        let entitlements = ProEntitlements.unresolvedForTesting()
        let settings = given ?? AppSettings(alarm: true)
        if given == nil {
            settings.gracePeriodSeconds = 60
            settings.requireGuidedAccess = false   // the countdown starts with Guided Access off
        }
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(),
                                                          cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                          entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        entitlements.resolveForTesting(as: .trial)
        return engine
    }

    /// A launch owed a re-arm 10 s after the last attempt: the guard declines it, and the notice shows.
    private func skippedReArm(file: StaticString = #filePath, line: UInt = #line) -> MonitoringEngine {
        UserDefaults.standard.set(true, forKey: MonitoringEngine.pendingReArmKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 10, forKey: Self.lastReArmAttemptKey)
        let engine = launch()
        XCTAssertTrue(Item265Rig.pump(until: { engine.reArmSkipped }, timeout: 3), "skipped", file: file, line: line)
        return engine
    }

    /// The notice is shown by a new engine on the same settings, once they load: sealed, it waits; unsealed, it shows.
    func testANewEngineShowsTheNoticeOnceTheSettingsLoad() throws {
        _ = skippedReArm()
        let settings = try Item265SealedStore.sealedSettings()
        let relaunched = launch(settings: settings)
        Item265Rig.pump(until: { false }, timeout: 0.3)
        XCTAssertFalse(relaunched.reArmSkipped, "not before the settings load")
        Item265SealedStore.unseal(settings)
        XCTAssertTrue(Item265Rig.pump(until: { relaunched.reArmSkipped }, timeout: 3), "shown once they load")
    }

    /// The notice is saved before the owed re-arm's marker retires (-20; the end look's -17): a kill between the two can
    /// lose the marker, never the notice. Watched at the marker's removal, the guard declining a launch's owed re-arm.
    func testTheNoticeIsSavedBeforeTheOwedReArmsMarkerRetires() {
        UserDefaults.standard.set(true, forKey: MonitoringEngine.pendingReArmKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 10, forKey: Self.lastReArmAttemptKey)
        let entitlements = ProEntitlements.unresolvedForTesting()   // the re-arm waits for the Pro check: the hook first
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(),
                                                          cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                          entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        var savedAtTheRetirement: [Bool] = []
        engine.recoveryMarkerRetiredForTesting = { key in
            guard key == MonitoringEngine.pendingReArmKey else { return }
            savedAtTheRetirement.append(UserDefaults.standard.bool(forKey: MonitoringEngine.reArmSkippedNoticeKey))
        }
        entitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item265Rig.pump(until: { engine.reArmSkipped }, timeout: 3), "skipped")
        XCTAssertEqual(savedAtTheRetirement, [true], "saved when the marker retired")
    }

    /// The next arm clears it, its countdown cancelled included: a launch after it shows nothing.
    func testTheNextArmClearsItACancelledCountdownIncluded() {
        _ = skippedReArm()
        let relaunched = launch()
        XCTAssertTrue(Item265Rig.pump(until: { relaunched.reArmSkipped }, timeout: 3), "still shown after a relaunch")
        relaunched.beginArming()
        relaunched.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(relaunched.state, .arming, "the countdown runs")
        relaunched.cancelArming()
        XCTAssertFalse(relaunched.reArmSkipped, "gone at the arm")
        let again = launch()
        Item265Rig.pump(until: { false }, timeout: 0.5)
        XCTAssertFalse(again.reArmSkipped, "the cancelled countdown's arm cleared the saved notice")
    }
}
