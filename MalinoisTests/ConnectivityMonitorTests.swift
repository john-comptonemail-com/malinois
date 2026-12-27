//
//  ConnectivityMonitorTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the audit of the tests' 96: what iOS reports of the network reaches the engine. Every other test of a lost network
//  tells the connectivity monitor of it through a stand-in, which is a second copy of what follows iOS's report, so none ran the
//  app's own lines. Here the monitor's own handler gets real paths of iOS's, one with a network and one with none, whether this Mac
//  is on the network or not: iOS's own reports are stopped first. That iOS sends one as a phone loses its network takes a phone.
//

import Network
import XCTest
@testable import Malinois

@MainActor
final class ConnectivityMonitorTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Connectivity")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The network goes and comes back: whoever listens is told once of each, however often iOS says the same. Untold, a phone cut off
    /// while armed sounds no alarm, and photos that waited don't go up as the network returns (BACKLOG 290, the audit's 96).
    func testEachChangeInIOSsReportsIsPassedOnOnce() throws {
        let usable = try usablePath()
        let unusable = try unusablePath()
        let monitor = ConnectivityMonitor()
        var told: [Bool] = []
        monitor.onChange = { told.append($0) }
        monitor.start()
        let report = try takeOverFromIOS(monitor)
        report(usable)
        XCTAssertTrue(pump(until: { monitor.observedOnline }, timeout: 3), "a network, by iOS's report - a control")
        told = []   // off the network, this Mac's own first report may have come before
        report(unusable)
        report(unusable)
        XCTAssertTrue(pump(until: { !monitor.isOnline }, timeout: 3), "none, by iOS's report - a control")
        pump(until: { false }, timeout: 0.2)
        XCTAssertEqual(told, [false], "it went: told once")
        report(usable)
        report(usable)
        XCTAssertTrue(pump(until: { monitor.isOnline }, timeout: 3), "and one again - a control")
        pump(until: { false }, timeout: 0.2)
        XCTAssertEqual(told, [false, true], "it is back: told once")
    }

    /// The armed phone is cut off, by iOS's own report: the alarm sounds and "Signal loss" is in the log; and the alarm ends as the
    /// network is back (BACKLOG 290, the audit's 96).
    func testAnArmedPhoneThatIOSSaysIsCutOffSoundsTheAlarm() throws {
        let usable = try usablePath()
        let unusable = try unusablePath()
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 0.2
        // This rig, unlike others, never uses the stand-in, after which the monitor would no longer hear iOS.
        let phone = Item265ArmingRig.phone(pro: false, timing: timing) {
            $0.enabledSensors = [.touch, .motion]
            $0.responseMode = .stealth
            $0.jammingResponse = true
            $0.cloudBackup = false
        }
        let report = try takeOverFromIOS(phone.engine.connectivity)
        report(usable)
        XCTAssertTrue(pump(until: { phone.engine.connectivity.observedOnline }, timeout: 3), "a network - a control")
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        XCTAssertTrue(phone.engine.connectionSeenWhileArmed, "seen while armed - a control")
        XCTAssertNil(phone.engine.escalation, "no alarm yet - a control")
        report(unusable)
        XCTAssertTrue(pump(until: { phone.engine.escalation == .blackout }, timeout: 3), "the alarm")
        XCTAssertEqual(phone.store.events.filter(\.isSignalLoss).count, 1, "and its entry")
        report(usable)
        XCTAssertTrue(pump(until: { phone.engine.escalation == nil }, timeout: 3), "over as the network is back")
    }

    // MARK: - iOS's reports

    /// What `monitor` gave iOS to call with each path, once iOS calls it no more: its own monitor is stopped, and a report already on
    /// its way has landed, so that from here on the test's paths are the only ones.
    private func takeOverFromIOS(_ monitor: ConnectivityMonitor) throws -> @Sendable (NWPath) -> Void {
        let iOSs = try XCTUnwrap(Mirror(reflecting: monitor).children.first { $0.label == "monitor" }?.value as? NWPathMonitor,
                                 "its NWPathMonitor")
        let report = try XCTUnwrap(iOSs.pathUpdateHandler, "it listens to iOS")
        iOSs.cancel()
        pump(until: { false }, timeout: 0.3)
        return report
    }

    /// A path with no network: that of a monitor that was never started, which iOS has told nothing.
    private func unusablePath() throws -> NWPath {
        try XCTUnwrap([NWPathMonitor(), NWPathMonitor(requiredInterfaceType: .cellular)].map { $0.currentPath }
            .first { $0.status != .satisfied }, "a path with no network - a control")
    }

    @MainActor
    private final class Found {
        var path: NWPath?
    }

    /// A path with a network: this Mac's own, or, off the network, that of a connection to this Mac itself, on which nothing is sent.
    private func usablePath() throws -> NWPath {
        let found = Found()
        let take: @Sendable (NWPath) -> Void = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in found.path = path }
        }
        let own = NWPathMonitor()
        own.pathUpdateHandler = take
        own.start(queue: .main)
        defer { own.cancel() }
        if !pump(until: { found.path != nil }, timeout: 2) {
            let itself = NWConnection(host: "127.0.0.1", port: 9, using: .udp)
            itself.pathUpdateHandler = take
            itself.start(queue: .main)
            pump(until: { found.path != nil }, timeout: 3)
            itself.cancel()
        }
        return try XCTUnwrap(found.path, "a path with a network - a control")
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }
}
