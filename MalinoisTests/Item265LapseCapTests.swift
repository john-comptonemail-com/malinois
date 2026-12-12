//
//  Item265LapseCapTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6, part 7 (docs/design/arming-share-settings.md, section 7; ADR 0115): the first five times a
//  live armed session leaves the screen are recorded and alerted as before; at the sixth one quiet entry (W18) says
//  later ones are not, and later ones write and send nothing. A lapse counts only when one opens; every return still
//  ends its lapse for the tripwires; a kill during an unwritten lapse is recorded at the next launch. Written before the
//  change, red at that commit.
//

import CloudKit
import XCTest
@testable import Malinois

/// A tripwire that counts the returns it is told of.
@MainActor
final class Item265ReturnCountingMonitor: SensorMonitor {
    let type: SensorType
    var isEnabled = true
    var sensitivity: Sensitivity = .medium
    var onTrip: ((SensorType) -> Void)?
    private(set) var resumes = 0

    init(type: SensorType) { self.type = type }

    func start() {}
    func stop() {}
    func rearm() {}
    func resumeAfterSuspension() { resumes += 1 }
}

@MainActor
final class Item265LapseCapTests: XCTestCase {
    /// W18, as approved (the owner, 2026-12-05).
    static let capWords = "Malinois left the screen again while armed: later times in this armed session are not recorded or "
        + "sent to your other devices or this iPhone's paired Apple Watch, unless Malinois is closed or the iPhone restarts "
        + "during one"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265LapseCap")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The group's Pro phone (Cross-device alerts and backup on, iCloud's saves noted), armed at once, Guided Access off.
    private func armedPhone(timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                            file: StaticString = #filePath, line: UInt = #line) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone(timing: timing) { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch, .motion]
        }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed", file: file, line: line)
        return phone
    }

    private func lapses(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.interrupted == true && !$0.isMirrored }
    }

    private func resumed(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.stateChange.flatMap(Event.resumedSeconds(kind:)) != nil }
    }

    private func capEntries(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.stateChange == Event.lapsesCappedKind }
    }

    /// How many of `events` went up to iCloud: each lapse's record is the other devices' alert.
    private func alerts(_ phone: Item265Phone, for events: [Event]) -> Int {
        events.filter { event in phone.saves.attempted("meta-v2-").contains("meta-v2-" + event.id.uuidString) }.count
    }

    /// Malinois leaves the screen and comes back.
    private func leaveAndReturn(_ phone: Item265Phone) async {
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        try? await Task.sleep(nanoseconds: 5_000_000)
    }

    /// Five lapses: five records, five alerts, five "resumed" entries, as before (a control).
    func testTheFirstFiveLapsesAreRecordedAndAlertedAsBefore() async throws {
        let phone = try await armedPhone()
        defer { phone.engine.disarm() }
        for _ in 0..<5 { await leaveAndReturn(phone) }
        let records = lapses(phone)
        XCTAssertEqual(records.count, 5)
        XCTAssertEqual(resumed(phone).count, 5)
        let sent = await Item265Rig.waitUntil(timeout: 3) { self.alerts(phone, for: records) == 5 }
        XCTAssertTrue(sent, "five alerts: \(alerts(phone, for: records))")
        XCTAssertTrue(capEntries(phone).isEmpty, "no entry yet")
    }

    /// The sixth lapse writes W18 and no record, alert or "resumed"; ten more write and send nothing. Red: a record,
    /// an alert and a "resumed" entry for each.
    func testTheSixthLapseWritesTheEntryAndLaterOnesNothing() async throws {
        let phone = try await armedPhone()
        defer { phone.engine.disarm() }
        for _ in 0..<5 { await leaveAndReturn(phone) }
        let firstFive = lapses(phone)
        await leaveAndReturn(phone)
        XCTAssertEqual(lapses(phone).count, 5, "the sixth writes no record")
        XCTAssertEqual(resumed(phone).count, 5, "and no \"resumed\" entry")
        XCTAssertEqual(capEntries(phone).count, 1, "the entry, once")
        XCTAssertEqual(capEntries(phone).first?.sensorSummary, Self.capWords, "W18")
        for _ in 0..<10 { await leaveAndReturn(phone) }
        XCTAssertEqual(lapses(phone).count, 5, "ten more: no record")
        XCTAssertEqual(resumed(phone).count, 5)
        XCTAssertEqual(capEntries(phone).count, 1, "and no second entry")
        try await Task.sleep(nanoseconds: 500_000_000)
        let sent = phone.saves.attempted("meta-v2-")
        XCTAssertEqual(sent.filter { name in !firstFive.contains { name == "meta-v2-" + $0.id.uuidString } }, [],
                       "no alert past the fifth")
        XCTAssertEqual(WatchAlertRelay.alerts(for: capEntries(phone), alertsOn: true, proActive: true), [],
                       "the entry alerts no watch")
    }

    /// A second notice of leaving before the return opens no lapse: nothing counted or written. Red: a second record.
    func testASecondNoticeOfLeavingBeforeTheReturnCountsNothing() async throws {
        let phone = try await armedPhone()
        defer { phone.engine.disarm() }
        phone.engine.handleEnteredBackground()
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(lapses(phone).count, 1, "one lapse, one record")
        XCTAssertEqual(resumed(phone).count, 1)
        for _ in 0..<4 { await leaveAndReturn(phone) }
        XCTAssertEqual(lapses(phone).count, 5, "the repeat consumed no place: five lapses, five records")
        XCTAssertTrue(capEntries(phone).isEmpty)
    }

    /// W18 stays in the log while the armed session is live, after enough status entries to push it out. Red: no entry.
    func testTheEntryStaysWhileTheArmedSessionIsLive() async throws {
        let phone = try await armedPhone()
        defer { phone.engine.disarm() }
        for _ in 0..<6 { await leaveAndReturn(phone) }
        XCTAssertEqual(capEntries(phone).count, 1, "the entry")
        // Its upload over first: the limit never takes a row while it uploads, which would spare it without its pin.
        let uploaded = await Item265Rig.waitUntil(timeout: 5) {
            capEntries(phone).first.map { $0.cloudSyncState == .synced && !phone.store.isUploading($0.id) } ?? false
        }
        XCTAssertTrue(uploaded, "the entry went up")
        for _ in 0..<110 { _ = phone.engine.logStateChange("motionStalled") }
        XCTAssertEqual(capEntries(phone).count, 1, "still in the log, past its first ten status entries")
    }

    /// Each return past the fifth still ends its lapse for the tripwires (a guard: red if a capped return were left out).
    func testEachReturnPastTheFifthStillTellsTheTripwires() async throws {
        let phone = try await armedPhone()
        defer { phone.engine.disarm() }
        let motion = Item265ReturnCountingMonitor(type: .motion)
        phone.engine.replaceMonitorForTesting(motion)
        for _ in 0..<7 { await leaveAndReturn(phone) }
        XCTAssertEqual(motion.resumes, 7, "every return, the sixth and seventh included")
    }

    /// The Calibrated card's lapse is a lapse of the armed session, and the countdown's is the countdown's (controls).
    func testTheCardsLapseIsTheArmedSessionsAndTheCountdownsIsNot() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationReview = 30
        let phone = try await Item265Rig.phone(timing: timing) { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch, .motion]
        }
        defer { phone.engine.disarm() }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        let card = await Item265Rig.waitUntil(timeout: 5) { phone.engine.sessionPhase == .card }
        XCTAssertTrue(card, "the Calibrated card")
        await leaveAndReturn(phone)
        XCTAssertEqual(lapses(phone).first?.interruptionCause, "backgrounded", "a lapse of the armed session")
        XCTAssertEqual(resumed(phone).count, 1, "with its \"resumed\" entry")
        let countdown = try await Item265Rig.phone { settings in
            settings.gracePeriodSeconds = 5
            settings.enabledSensors = [.touch, .motion]
        }
        countdown.engine.beginArming()
        countdown.engine.confirmGuidedAccessAndStartGrace()
        countdown.engine.handleEnteredBackground()
        // The two phones' logs share this test's folder, newest first: the countdown's lapse is its log's newest.
        XCTAssertEqual(lapses(countdown).first?.interruptionCause, "backgroundedDuringCountdown", "the countdown's own")
        countdown.engine.cancelArming()
    }

    /// The next armed session counts from none (a control).
    func testTheNextArmedSessionCountsFromNone() async throws {
        let phone = try await armedPhone()
        for _ in 0..<6 { await leaveAndReturn(phone) }
        phone.engine.disarm()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        defer { phone.engine.disarm() }
        await leaveAndReturn(phone)
        let session = phone.engine.armedSessionName
        XCTAssertEqual(lapses(phone).filter { $0.armedSession == session }.count, 1, "its first lapse is recorded")
    }

    /// A kill during a lapse past the fifth is recorded once, at the next launch. Red: the sixth lapse was recorded as it
    /// happened.
    func testAKillDuringALapsePastTheFifthIsRecordedAtTheNextLaunch() async throws {
        let phone = try await armedPhone()
        let session = phone.engine.armedSessionName
        for _ in 0..<5 { await leaveAndReturn(phone) }
        phone.engine.handleEnteredBackground()   // the sixth, then the kill
        XCTAssertEqual(lapses(phone).count, 5, "the sixth is not recorded as it happens")
        let relaunched = TestIsolation.track(MonitoringEngine(settings: phone.settings, eventStore: phone.store,
                                                              cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                              entitlements: ProEntitlements(resolvedAs: .trial),
                                                              timing: EngineCharacterizationTests.fastTiming))
        let recorded = await Item265Rig.waitUntil(timeout: 3) { self.lapses(phone).count == 6 }
        XCTAssertTrue(recorded, "the next launch records it")
        XCTAssertEqual(lapses(phone).filter { $0.armedSession == session }.count, 6, "once")
        relaunched.disarm()
        phone.engine.disarm()
    }

    /// A kill during a written lapse is not recorded twice (a control).
    func testAKillDuringAWrittenLapseIsNotRecordedTwice() async throws {
        let phone = try await armedPhone()
        phone.engine.handleEnteredBackground()   // the first lapse, written, then the kill
        XCTAssertEqual(lapses(phone).count, 1)
        let relaunched = TestIsolation.track(MonitoringEngine(settings: phone.settings, eventStore: phone.store,
                                                              cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                              entitlements: ProEntitlements(resolvedAs: .trial),
                                                              timing: EngineCharacterizationTests.fastTiming))
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(lapses(phone).count, 1, "its record stands for the kill")
        relaunched.disarm()
        phone.engine.disarm()
    }

    /// W18's copy reaches the other devices through the real decoder, and alerts no watch. Red: dropped.
    func testTheEntryReachesTheOtherDevicesThroughTheDecoder() throws {
        let record = CKRecordMaker.state(kind: Event.lapsesCappedKind)
        let copy = try XCTUnwrap(CloudExfiltrator.stateEvent(from: record), "the copy")
        XCTAssertEqual(copy.stateChange, Event.lapsesCappedKind)
        XCTAssertEqual(copy.sensorSummary, Self.capWords)
        XCTAssertEqual(WatchAlertRelay.alerts(for: [copy], alertsOn: true, proActive: true), [], "no watch alert")
    }
}

/// A status record as iCloud returns it.
enum CKRecordMaker {
    static func state(kind: String) -> CKRecord {
        let record = CKRecord(recordType: CloudExfiltrator.stateRecordTypeV2, recordID: CKRecord.ID(recordName: "state-x"))
        record["eventID"] = UUID().uuidString as CKRecordValue
        record["kind"] = kind as CKRecordValue
        record["startDate"] = Date(timeIntervalSince1970: 1_780_000_000) as CKRecordValue
        record["deviceName"] = "iPhone Air" as CKRecordValue
        return record
    }
}
