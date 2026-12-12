//
//  Item265SignalLossCapTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3, part 6 (docs/design/owner-told.md, sections 6 and 9; glm-5.3-5; the looks' -17, -25, -46;
//  RULED A and 17 a): three Signal loss records per armed session. Only a new loss counts, one `escalate` accepts after
//  its guard against repeats; the first three write their record as today, the timed canary's with its frame; later ones
//  sound the siren and show the warning with no record and no frame, and the fourth writes one quiet entry saying so,
//  once. With no record there is no alert: neither the paired watch nor the other devices hear of a loss past the cap.
//  Counted from zero at each armed session, the automatic re-arm's included; carried through a reconnect. Written before
//  the change, red at that commit. The end look's -15 (the siren past the cap) passes on both sides.
//

import XCTest
@testable import Malinois

@MainActor
final class Item265SignalLossCapTests: XCTestCase {
    nonisolated private static let lastReArmAttemptKey = "com.malinois.recovery.lastAt"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265SignalCap")
    }

    override func tearDown() {
        TestIsolation.tearDown()   // the recovery flags go with it
        super.tearDown()
    }

    /// The group's phone, armed at once, its frames taken on the front camera, Alert mode.
    private func armedPhone(file: StaticString = #filePath, line: UInt = #line) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch, .motion, .camera]
            settings.captureMode = .photo
            settings.cameraPosition = .front
            settings.responseMode = .alert
        }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed", file: file, line: line)
        return phone
    }

    private func signalLosses(_ phone: Item265Phone) -> Int { phone.store.events.filter(\.isSignalLoss).count }
    private func cappedEntries(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.stateChange == Event.signalLossCappedKind }
    }

    /// A new loss as the timed canary raises it, asking for its frame: the warning and the siren at every count; then the
    /// network's return stands it down.
    private func loss(_ phone: Item265Phone, file: StaticString = #filePath, line: UInt = #line) {
        phone.engine.escalate(.blackout, captureBlackoutFrame: true)
        XCTAssertEqual(phone.engine.escalation, .blackout, "the warning and the siren", file: file, line: line)
        XCTAssertTrue(phone.engine.alertActive, file: file, line: line)
        phone.engine.simulateConnectivityForTesting(online: false)
        phone.engine.simulateConnectivityForTesting(online: true)
        XCTAssertNil(phone.engine.escalation, "stood down at the network's return", file: file, line: line)
    }

    /// Four losses and a fifth in one armed session: three records, then the quiet entry once; the fourth and the fifth
    /// with no record, no frame and nothing for the paired watch, the fifth with no second entry.
    func testFourLossesWriteThreeRecordsThenTheQuietEntryOnce() async throws {
        let phone = try await armedPhone()
        defer { phone.engine.disarm() }
        for _ in 0..<3 { loss(phone) }
        XCTAssertEqual(signalLosses(phone), 3)
        XCTAssertTrue(cappedEntries(phone).isEmpty)
        try await Task.sleep(nanoseconds: 1_000_000_000)   // the three frames
        let frames = phone.camera.stills.count
        loss(phone)
        XCTAssertEqual(signalLosses(phone), 3, "the fourth writes no record")
        XCTAssertEqual(cappedEntries(phone).count, 1, "the quiet entry")
        loss(phone)
        XCTAssertEqual(signalLosses(phone), 3, "nor the fifth")
        XCTAssertEqual(cappedEntries(phone).count, 1, "once")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(phone.camera.stills.count, frames, "no frame past the cap")
        XCTAssertEqual(WatchAlertRelay.alerts(for: cappedEntries(phone), alertsOn: true, proActive: true), [],
                       "the entry alerts no watch")
    }

    /// The siren sounds for the fourth and the fifth losses, past the cap, as for the first three: only the record is
    /// capped (the end look's -15). Each of the five losses waits for its own siren to be asked to sound before the
    /// network's return stands it down, so no earlier loss's siren task is left to sound at a later one. (Through the
    /// helper above, which stands down before the siren's task runs, the first three's tasks sounded once the fourth
    /// raised the alarm again, and the fourth's check could not tell its own siren from theirs.)
    func testTheSirenSoundsForTheFourthAndFifthLossesPastTheCap() async throws {
        let phone = try await armedPhone()
        defer { phone.engine.disarm() }
        for count in 1...5 {
            let before = phone.engine.siren.soundRequestsForTesting
            phone.engine.escalate(.blackout, captureBlackoutFrame: true)
            XCTAssertEqual(phone.engine.escalation, .blackout, "loss \(count): the warning")
            let sounded = await Item265Rig.waitUntil(timeout: 3) { phone.engine.siren.soundRequestsForTesting > before }
            XCTAssertTrue(sounded, "the siren for loss \(count)")
            XCTAssertEqual(signalLosses(phone), min(count, 3), "loss \(count): a record for the first three only")
            phone.engine.simulateConnectivityForTesting(online: false)
            phone.engine.simulateConnectivityForTesting(online: true)
            XCTAssertNil(phone.engine.escalation, "loss \(count): stood down at the network's return")
        }
        XCTAssertEqual(cappedEntries(phone).count, 1, "the quiet entry once")
    }

    /// A repeat while the alarm is up counts nothing: two losses each asked for twice, then the third is still a record.
    func testARepeatWhileTheAlarmIsUpCountsNothing() async throws {
        let phone = try await armedPhone()
        defer { phone.engine.disarm() }
        for _ in 0..<2 {
            phone.engine.escalate(.blackout)
            phone.engine.escalate(.blackout)   // up already: a repeat
            phone.engine.simulateConnectivityForTesting(online: false)
            phone.engine.simulateConnectivityForTesting(online: true)
        }
        loss(phone)
        XCTAssertEqual(signalLosses(phone), 3)
        XCTAssertTrue(cappedEntries(phone).isEmpty, "the third loss is a record")
        loss(phone)
        XCTAssertEqual(signalLosses(phone), 3)
        XCTAssertEqual(cappedEntries(phone).count, 1, "the fourth loss writes the entry")
    }

    /// A new armed session counts from zero, the automatic re-arm's included.
    func testANewArmedSessionCountsFromZeroTheAutomaticReArmsIncluded() async throws {
        let phone = try await armedPhone()
        for _ in 0..<4 { loss(phone) }
        XCTAssertEqual(signalLosses(phone), 3, "the first armed session's three")
        XCTAssertEqual(cappedEntries(phone).count, 1)
        phone.engine.disarm()
        UserDefaults.standard.set(true, forKey: MonitoringEngine.pendingReArmKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: Self.lastReArmAttemptKey)
        phone.engine.handleScenePhase(true)   // the owed re-arm runs, as at a relaunch
        let reArmed = await Item265Rig.waitUntil(timeout: 5) { phone.engine.state == .armed }
        XCTAssertTrue(reArmed, "the automatic re-arm")
        for _ in 0..<4 { loss(phone) }
        XCTAssertEqual(signalLosses(phone), 6, "the automatic re-arm's armed session writes three of its own")
        XCTAssertEqual(cappedEntries(phone).count, 2)
        phone.engine.disarm()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "the owner's arm")
        loss(phone)
        XCTAssertEqual(signalLosses(phone), 7, "the owner's next arm counts from zero")
        phone.engine.disarm()
    }
}
