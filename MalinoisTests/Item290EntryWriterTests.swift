//
//  Item290EntryWriterTests.swift
//  MalinoisTests
//
//  The one writer of status entries (`logStateChange`, ADR 0132): it takes a kind of the one list, so that the kind's text can be read back as that
//  kind, here and on the owner's other devices; and it goes by the list's own word on whether a kind stays on this iPhone.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290EntryWriterTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Writer")
    }

    override func tearDown() {
        MainActor.assumeIsolated { MonitoringEngine.kindNotReadBackForTesting = nil }
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - A text that can be read back

    /// A new setting without its words, or a value that no kind can carry, would leave an entry that this iPhone calls one it doesn't know and
    /// that the owner's other devices refuse. A test build says so as it is written, and would stop; the entry is written all the same, as it is
    /// in the App Store's. Red: nothing was said.
    func testAnEntryThatCouldNotBeReadBackIsNamedInATestBuild() {
        let phone = Item290ArmedRig.phone()
        var named: [String] = []
        MonitoringEngine.kindNotReadBackForTesting = { named.append($0) }
        let wrong: [StatusKind] = [.settingChanged("settingOn.aSettingWithoutWords"), .settingChanged("no kind at all"), .clockChanged(seconds: 0),
                                   .news(.copiesMissing(0, backupOn: true))]
        for kind in wrong {
            let entry = phone.engine.logStateChange(kind)
            XCTAssertEqual(phone.store.events.first { $0.id == entry.id }?.stateChange, kind.text, "written all the same: \(kind.text)")
        }
        XCTAssertEqual(named, wrong.map(\.text), "each named")
        named = []
        for text in (TableRecords.fixedKinds + TableRecords.families).compactMap(\.event.stateChange) {
            StatusKind(text).map { _ = phone.engine.logStateChange($0) }
        }
        XCTAssertEqual(named, [], "none of the list's own is")
    }

    /// Every setting whose change is recorded, changed at once: each change can be read back as itself. One added to the comparison without its
    /// words would not. A guard.
    func testEveryRecordedChangeOfASettingCanBeReadBack() {
        let before = AppSettings(alarm: true), after = AppSettings(alarm: true)
        before.enabledSensors = [.touch]
        after.enabledSensors = Set(SensorType.allCases)
        (before.requireGuidedAccess, after.requireGuidedAccess) = (true, false)
        (before.notifyOtherDevices, after.notifyOtherDevices) = (true, false)
        (before.jammingResponse, after.jammingResponse) = (true, false)
        (before.responseMode, after.responseMode) = (.siren, .stealth)
        for tripwire in SensorType.sensitivityTripwires { (before.sensitivities[tripwire], after.sensitivities[tripwire]) = (.low, .high) }
        (before.gracePeriodSeconds, after.gracePeriodSeconds) = (0, 60)
        (before.cameraReadiness, after.cameraReadiness) = (.auto, .instant)
        (before.illumination, after.illumination) = (.auto, .off)
        (before.biometricUnlock, after.biometricUnlock) = (false, true)
        (before.cloudRetention, after.cloudRetention) = (.forever, .months3)
        (before.captureMode, after.captureMode) = (.clip3, .photo)
        (before.clipAudio, after.clipAudio) = (true, false)
        (before.cameraPosition, after.cameraPosition) = (.front, .rear)
        let kinds = ProtectionSettings.changeKinds(from: ProtectionSettings(before), to: ProtectionSettings(after))
        XCTAssertEqual(kinds.count, ProtectionSettings.switchableTripwires.count + 3 + 9 + SensorType.sensitivityTripwires.count, "all of them: \(kinds)")
        for kind in kinds { XCTAssertEqual(StatusKind(kind)?.text, kind) }
    }

    // MARK: - One that stays on this iPhone

    /// The list says of a kind that it stays on this iPhone, and the entry stays though its writer says nothing of it: marked so in the log, and
    /// never sent, with iCloud backup on and the account verified. Another kind goes. What a writer decides stands before the list's word, and
    /// an entry written again keeps the decision of its first writing. Red: it went to iCloud.
    func testAKindThatStaysOnThisIPhoneStaysWithoutItsWritersWord() async throws {
        let phone = try await Item265Rig.phone()
        await Item265Rig.launchReadIsOver(phone)
        phone.saves.reset()
        let stays = phone.engine.logStateChange(.fixed(.storageLow)), goes = phone.engine.logStateChange(.fixed(.batteryLow20))
        let sent = await Item265Rig.waitUntil(timeout: 5) { Item265Rig.logged(phone, goes)?.cloudSyncState == .synced }
        XCTAssertTrue(sent, "another kind goes to iCloud - a control")
        await Item265Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive }
        XCTAssertEqual(Item265Rig.logged(phone, stays)?.keptLocal, true, "marked in the log")
        XCTAssertFalse(phone.saves.attempts.joined().contains { $0.hasSuffix(stays.id.uuidString) }, "never sent")
        let decided = phone.engine.logStateChange(.fixed(.storageLow), staysOnThisPhone: false)
        XCTAssertNotEqual(Item265Rig.logged(phone, decided)?.keptLocal, true, "a writer's own decision")
        let again = phone.engine.logStateChange(.fixed(.storageLow), writtenAgain: .init(account: "account-a", marked: false))
        XCTAssertNotEqual(Item265Rig.logged(phone, again)?.keptLocal, true, "its first writing's decision")
    }
}
