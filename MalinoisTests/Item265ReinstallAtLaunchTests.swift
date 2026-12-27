//
//  Item265ReinstallAtLaunchTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 5, part 1 (d) (docs/design/event-log-retention.md; ADR 0114): the reinstall entry's question,
//  whether an earlier log survived. When the Keychain has a PIN while the setup flag is gone and the settings can be
//  read, the launch asks it of the log's folder first, before it builds the services that write there; the resume
//  screen asks only when no answer is stored. Through the launch's own services (`MalinoisApp.makeServices`), the
//  Keychain's answer given. Written before the change, red at that commit (against a compile-only parameter); the
//  controls pass on both sides.
//

import XCTest
@testable import Malinois

@MainActor
final class Item265ReinstallAtLaunchTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Reinstall")
        Item265SealedStore.begin()
    }

    override func tearDown() {
        Item265SealedStore.end()
        TestIsolation.tearDown()   // the reinstall flags go with the recovery flags
        super.tearDown()
    }

    /// A reinstall whose PIN survived, its folder empty at launch; then a launch service writes a file there before the
    /// resume screen shows: the recovery's end still owes the "reinstalled" entry. Red: the screen's question found the
    /// file and took it for an earlier log.
    func testTheQuestionIsAskedAtLaunchBeforeTheServicesWrite() throws {
        let services = launch(reinstallSuspected: true)
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try Data("{}".utf8).write(to: root.appendingPathComponent("written-at-launch.json"))
        services.engine.noteRecoveryShown()   // the resume screen appears
        services.engine.noteRecoveryFinished(.lostSetupFlag)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: MonitoringEngine.reinstallRecordOwedKey), "the entry owed")
    }

    /// A control: an answer already stored, by an earlier launch or screen, stands.
    func testAnAnswerAlreadyStoredIsKept() {
        UserDefaults.standard.set(true, forKey: MonitoringEngine.earlierEvidenceAtRecoveryKey)
        _ = launch(reinstallSuspected: true)
        XCTAssertEqual(UserDefaults.standard.object(forKey: MonitoringEngine.earlierEvidenceAtRecoveryKey) as? Bool, true)
    }

    /// A control: with the settings sealed (a launch before the first unlock), the launch asks nothing; the resume screen
    /// asks, as before.
    func testWithTheSettingsSealedTheResumeScreenAsks() throws {
        try Data("1".utf8).write(to: AppSettings.canaryURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: AppSettings.canaryURL.path)
        let services = launch(reinstallSuspected: true)
        XCTAssertNil(UserDefaults.standard.object(forKey: MonitoringEngine.earlierEvidenceAtRecoveryKey), "not at launch")
        services.engine.noteRecoveryShown()
        XCTAssertNotNil(UserDefaults.standard.object(forKey: MonitoringEngine.earlierEvidenceAtRecoveryKey), "at the screen")
    }

    /// A control: a new install with no PIN, or a Keychain that cannot be read: nothing is asked at launch.
    func testWithNoReinstallsPINNothingIsAskedAtLaunch() {
        _ = launch(reinstallSuspected: false)
        XCTAssertNil(UserDefaults.standard.object(forKey: MonitoringEngine.earlierEvidenceAtRecoveryKey))
    }

    /// The launch's services, as `MalinoisApp` builds them, on the test's folder, with the Keychain's answer given.
    private func launch(reinstallSuspected: Bool) -> MalinoisApp.Services {
        let services = MalinoisApp.makeServices(settings: AppSettings(alarm: true), entitlements: ProEntitlements(resolvedAs: .free),
                                                relaySend: { _ in }, reinstallSuspected: reinstallSuspected)
        TestIsolation.track(services.engine)
        return services
    }
}
