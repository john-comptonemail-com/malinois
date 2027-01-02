//
//  Item290LockedLaunchReadTests.swift
//  MalinoisTests
//
//  1.18, row 39: an alert starts Malinois on a locked iPhone. It can't open its event log then, and took it for an empty one: it read everything that
//  iCloud has, at every such alert, and Home said that the event log was being restored. Now it reads the newest hundred of each kind, as any start.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290LockedLaunchReadTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290LockedRead")
    }

    override func tearDown() {
        for name in ["events.json"] {
            guard let file = EventStore.rootOverrideForTesting?.appendingPathComponent(name) else { continue }
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// What a start asked iCloud for, and what Home said meanwhile.
    @MainActor private final class Read {
        var limits: [Int] = []
        var line: String?
    }

    /// A start with `events` in the log, which can't be read while `locked`.
    private func start(with events: [Event], locked: Bool) async throws -> Read {
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("events.json")
        try? FileManager.default.removeItem(at: file)
        if !events.isEmpty { try JSONEncoder().encode(events).write(to: file) }
        if locked { try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path) }
        let store = EventStore(protectedDataAvailable: { !locked })
        XCTAssertEqual(store.isWaitingForUnlock, locked, "whether the log waits for the unlock - a control")
        let read = Read()
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(), timing: EngineCharacterizationTests.fastTiming))
        engine.cloudFetchForTesting = { [weak engine] limit in
            read.limits.append(limit)
            read.line = engine?.currentLaunchPull.homeLabel
            return ([], true)
        }
        let over = await Item265Rig.waitUntil(timeout: 5) { engine.launchPullsEndedForTesting > 0 }
        XCTAssertTrue(over, "the start's read is over - a control")
        return read
    }

    private func past(_ minutes: Double) -> Event {
        let at = Date().addingTimeInterval(-60 * minutes)
        return Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .synced)
    }

    /// Red: 600 of each kind, and "Restoring your event log from iCloud…" of a log that is whole.
    func testAStartOnALockedIPhoneReadsTheNewestAlone() async throws {
        let read = try await start(with: [past(5), past(9)], locked: true)
        XCTAssertEqual(read.limits, [CloudExfiltrator.fetchPageSize], "the newest hundred of each kind")
        XCTAssertEqual(read.line, "Checking iCloud for new events…", "and Home says so")
    }

    /// A new install, unlocked: everything, as before.
    func testAnEmptyLogThatWasReadStillAsksForEverything() async throws {
        let read = try await start(with: [], locked: false)
        XCTAssertEqual(read.limits, [EventStore.maxEvents], "all that the log can hold")
        XCTAssertEqual(read.line, "Restoring your event log from iCloud…")
    }
}
