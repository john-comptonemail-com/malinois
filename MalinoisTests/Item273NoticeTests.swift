//
//  Item273NoticeTests.swift
//  MalinoisTests
//
//  BACKLOG item 273's (1), in 1.16's feature 1 (docs/design/home-icloud-pulls.md, part 3; the owner, 2026-12-11: "all
//  as you recommend, wording approved"): Home's notice when this iPhone's copies are found gone from iCloud, in the
//  approved words, singular and plural, backup on and off; and no notice when the check queued none again, where it
//  said "0 of them" (gpt6.3-astra's design look, astra-d21). Through a verified phone's copies check, iCloud's answers
//  stood in. Written before the change, red at that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item273NoticeTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem273")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Five events missing, backup on: the approved words, on Home, the only place that has them. Otherwise someone deletes
    /// Malinois's data from the owner's iCloud, Malinois finds the copies gone and sends them again, and the owner never hears of it
    /// (BACKLOG 290, the audit's 161).
    func testFiveMissingWithBackupOn() async throws {
        let words = "5 of this iPhone's events were missing from iCloud, for example because "
            + "Malinois's iCloud data was deleted in iOS Settings. Malinois is uploading them again."
        let (engine, store, _) = try await wipedEngine(count: 5, backupOn: true)
        engine.cloudFetchForTesting = { _ in ([], true) }   // Home's pulls read nothing
        await engine.checkCloudCopies()
        XCTAssertEqual(engine.cloudResetNotice, words)
        let shown = try await shownOnScreen(home(engine, store), until: { $0.contains(words) }).shown
        XCTAssertTrue(shown.contains(words), "on Home: \(shown)")
    }

    private func home(_ engine: MonitoringEngine, _ store: EventStore) -> some View {
        HomeView()
            .environmentObject(engine).environmentObject(engine.settings).environmentObject(engine.cloud)
            .environmentObject(store).environmentObject(engine.entitlements).environmentObject(CameraController())
    }

    /// Five events missing, backup off: they wait for the switch.
    func testFiveMissingWithBackupOff() async throws {
        let (engine, _, _) = try await wipedEngine(count: 5, backupOn: false)
        await engine.checkCloudCopies()
        XCTAssertEqual(engine.cloudResetNotice, "5 of this iPhone's events were missing from iCloud, for example because "
                       + "Malinois's iCloud data was deleted in iOS Settings. They will upload again when you turn iCloud "
                       + "backup back on.")
    }

    /// One event queued again: the singular, backup on, then off with the switch. Two records are found gone (one alone
    /// reads as missing for its own reasons, item 87), and another recovery has sent one of them again meanwhile.
    func testOneMissingIsSaidInTheSingular() async throws {
        let (engine, store, records) = try await wipedEngine(count: 2, backupOn: true)
        engine.cloudPresenceForTesting = { _ in
            store.requeueForReupload { $0.id == records[0].id }   // another recovery, meanwhile
            return []
        }
        await engine.checkCloudCopies()
        XCTAssertEqual(engine.cloudResetNotice, "1 of this iPhone's events was missing from iCloud, for example because "
                       + "Malinois's iCloud data was deleted in iOS Settings. Malinois is uploading it again.")
        XCTAssertTrue(engine.setCloudBackup(false))
        XCTAssertEqual(engine.cloudResetNotice, "1 of this iPhone's events was missing from iCloud, for example because "
                       + "Malinois's iCloud data was deleted in iOS Settings. It will upload again when you turn iCloud "
                       + "backup back on.")
    }

    /// The check finds this phone's copies gone, but another recovery sent each of them again meanwhile, so it queues
    /// none: no notice. Red: "… uploading 0 of them again."
    func testNoNoticeWhenTheCheckQueuedNoneAgain() async throws {
        let phone = try await Item265Rig.phone()
        let pulled = await Item265Rig.waitUntil(timeout: 5) {
            phone.engine.launchPullsEndedForTesting > 0 && !phone.engine.cloudRestoreInProgress
        }
        XCTAssertTrue(pulled, "the launch's pull ended")
        let records = (0..<20).map { minutes -> Event in
            let at = Date().addingTimeInterval(-Double(minutes + 1) * 60)
            return Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .synced,
                         stateChange: nil, sourceDevice: nil)
        }
        for event in records.reversed() {
            phone.enrollment.registerLocalEvent(event)
            phone.store.add(event)
        }
        phone.engine.cloudAccountForTesting = "account-a"
        phone.engine.cloudPresenceForTesting = { names in
            // Another recovery sends each asked-about record again meanwhile, at a new receipt generation.
            let asked = Set(records.map(\.id).filter { id in names.contains { $0.hasSuffix(id.uuidString) } })
            if !asked.isEmpty { phone.store.requeueForReupload { asked.contains($0.id) } }
            return []
        }
        await phone.engine.checkCloudCopies()
        XCTAssertNil(phone.engine.cloudResetNotice, "none queued again: nothing to say")
    }

    // MARK: - Rig

    /// `count` of this phone's records went up under its account, and iCloud now holds none of them; the installation
    /// is verified for the account (as `Item141WordingTests`' engine, with a count).
    private func wipedEngine(count: Int, backupOn: Bool) async throws -> (MonitoringEngine, EventStore, [Event]) {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let enrollment = CloudEnrollment(file: root.appendingPathComponent("grant-" + UUID().uuidString)
            .appendingPathComponent("enrollment.json"), authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        XCTAssertTrue(verified, "the enrollment was written")   // a file write, not the Keychain: never a skip (BACKLOG 284)
        let store = EventStore()
        var records: [Event] = []
        for minutes in (1...count).reversed() {
            let at = Date().addingTimeInterval(-Double(minutes) * 60)
            let event = Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .synced,
                              stateChange: nil, sourceDevice: nil)
            enrollment.registerLocalEvent(event)
            store.add(event)
            records.append(event)
        }
        let settings = AppSettings(alarm: true)
        settings.cloudBackup = backupOn
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store,
                                                          cloud: CloudExfiltrator(enrollment: enrollment),
                                                          camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming))
        engine.cloudAccountForTesting = "owner"
        engine.cloudPresenceForTesting = { _ in [] }
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        return (engine, store, records)
    }
}
