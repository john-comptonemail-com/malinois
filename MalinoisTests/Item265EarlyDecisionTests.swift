//
//  Item265EarlyDecisionTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3, part 5(a) (docs/design/owner-told.md, sections 5 and 9; mythos-7; the looks' -3, -4, -41, -45;
//  P-1): the full upload's record's network-class failure is judged as it happens, on the main actor and before the
//  first photo's save, by today's rule and guards (the coordinator's own copy, never a Signal loss record's failure, and
//  new, never a row already synced); a go-loud sets a flag on the upload, and its end never judges that failure again.
//  The end alone still judges a lookup that failed, a record's failure the early decision did not take as go-loud, and
//  refusals. Escalations started are counted by the Signal loss records they write, not only by the siren's last state.
//  Written before the change, red at that commit unless marked a control.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265EarlyDecisionTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Early")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The rig

    /// The group's phone, armed at once, its photos taken on the front camera, Alert mode.
    private func phone() async throws -> Item265Phone {
        try await Item265Rig.phone { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch, .motion, .camera]
            settings.captureMode = .photo
            settings.cameraPosition = .front
            settings.responseMode = .alert
        }
    }

    /// Armed, and a connection seen while armed (ADR 0100's decision 4), the launch's and the check's sweeps over.
    private func armWithAConnection(_ phone: Item265Phone, file: StaticString = #filePath, line: UInt = #line) async {
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed", file: file, line: line)
        phone.engine.runArmedCheck()
        try? await Task.sleep(nanoseconds: 100_000_000)
        await Item265Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        phone.saves.reset()
    }

    private static func isRecord(_ record: CKRecord) -> Bool { record.recordID.recordName.hasPrefix("meta-v2-") }
    private static func isPhoto(_ record: CKRecord) -> Bool { record.recordID.recordName.hasPrefix("photo-") }
    /// The full upload's record, which carries the capture (revision 2), not the bare record pushed before it (1).
    private static func isFullRecord(_ record: CKRecord) -> Bool {
        isRecord(record) && (record.encryptedValues["revision"] as? Int ?? 1) >= 2
    }

    /// The Signal loss records in the log: one per escalation started.
    private func signalLosses(_ phone: Item265Phone) -> Int { phone.store.events.filter(\.isSignalLoss).count }

    /// The trip's event in the log.
    private func tripEvent(_ phone: Item265Phone) -> Event? {
        phone.store.events.first { $0.triggeredSensors.contains(.touch) }
    }

    /// Waits until the trip's upload has ended (its row no longer pending).
    private func tripUploadEnded(_ phone: Item265Phone, file: StaticString = #filePath, line: UInt = #line) async {
        let ended = await Item265Rig.waitUntil(timeout: 10) {
            guard let trip = self.tripEvent(phone) else { return false }
            return trip.cloudSyncState != .pending
        }
        XCTAssertTrue(ended, "the trip's upload ended", file: file, line: line)
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    /// A gate on the third attempt of the full upload's record, the last before it gives up.
    private func gateTheRecordsLastAttempt(_ phone: Item265Phone, photo: Item265Gate? = nil) -> Item265Gate {
        let last = Item265Gate()
        var tries = 0
        phone.saves.gate = { record in
            if Self.isPhoto(record) { return photo }
            guard Self.isFullRecord(record) else { return nil }
            tries += 1
            return tries == 3 ? last : nil
        }
        return last
    }

    // MARK: - The early decision

    /// The full upload's photo held open: the record's network-class failure goes loud before the photo's save is
    /// submitted, once. Before, only the upload's end judged it, after every photo.
    func testTheEarlyDecisionGoesLoudBeforeThePhotosSaveOnce() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let photo = Item265Gate()
        phone.saves.answer = { Self.isRecord($0) ? CKError(.networkFailure) : nil }
        phone.saves.gate = { Self.isPhoto($0) ? photo : nil }
        phone.engine.handleTrip(.touch)
        let held = await Item265Rig.waitUntil(timeout: 15) { photo.waiting }
        XCTAssertTrue(held, "the photo's save submitted and held")
        XCTAssertEqual(phone.engine.escalation, .blackout, "loud before the photo's save")
        XCTAssertEqual(signalLosses(phone), 1, "one escalation started")
        photo.open()
        await tripUploadEnded(phone)
        XCTAssertEqual(signalLosses(phone), 1, "once")
    }

    /// Somebody lets the armed phone show a network and lets nothing through: iCloud never answers the trip's record. That is a blocked
    /// connection and not a busy iCloud, so the alarm sounds and the log says "Signal loss". Taken for a busy one, there would be neither:
    /// the evidence would not have left the phone, and nothing would say so (BACKLOG 290, the audit's 9).
    func testARecordICloudNeverAnswersSoundsTheAlarm() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let icloud = ICloudStandIn()
        icloud.answer = { _ in .silent }
        icloud.serve(phone.cloud)
        phone.cloud.saveDeadlinesForTesting = (stall: 0.2, assetCap: 5)
        phone.engine.handleTrip(.touch)
        let loud = await Item265Rig.waitUntil(timeout: 15) { phone.engine.escalation == .blackout }   // three tries, twice: about 5 s
        XCTAssertTrue(loud, "the alarm sounds")
        XCTAssertEqual(signalLosses(phone), 1, "and its entry is in the log")
        XCTAssertEqual(icloud.asked.first?.isCancelled, true, "a control: the first try was given up, unanswered")
    }

    /// Loud early, then stood down at the network's return, then the photo released: the end does not sound again (-4).
    func testAStandDownThenThePhotoReleasedTheEndDoesNotSoundAgain() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let photo = Item265Gate()
        phone.saves.answer = { Self.isRecord($0) ? CKError(.networkFailure) : nil }
        phone.saves.gate = { Self.isPhoto($0) ? photo : nil }
        phone.engine.handleTrip(.touch)
        let held = await Item265Rig.waitUntil(timeout: 15) { photo.waiting }
        XCTAssertTrue(held, "the photo's save submitted and held")
        XCTAssertEqual(phone.engine.escalation, .blackout, "loud early")
        phone.saves.answer = { _ in nil }   // iCloud reached again: later saves land
        phone.engine.simulateConnectivityForTesting(online: false)
        phone.engine.simulateConnectivityForTesting(online: true)
        XCTAssertNil(phone.engine.escalation, "stood down at the network's return")
        photo.open()
        await tripUploadEnded(phone)
        XCTAssertNil(phone.engine.escalation, "the end does not sound again")
        XCTAssertEqual(signalLosses(phone), 1, "one escalation started")
    }

    /// The early decision says go loud while a blackout is already up (`escalate` returns at once), then the alarm stands
    /// down: the end stays silent (-45).
    func testAGoLoudWhileABlackoutIsUpThenAStandDownLeavesTheEndSilent() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let photo = Item265Gate()
        let last = gateTheRecordsLastAttempt(phone, photo: photo)
        phone.saves.answer = { Self.isRecord($0) ? CKError(.networkFailure) : nil }
        phone.engine.handleTrip(.touch)
        let atLast = await Item265Rig.waitUntil(timeout: 15) { last.waiting }
        XCTAssertTrue(atLast, "the record's last attempt held")
        phone.engine.escalate(.blackout)   // a blackout already up when the record fails
        XCTAssertEqual(signalLosses(phone), 1)
        last.open()
        let held = await Item265Rig.waitUntil(timeout: 10) { photo.waiting }
        XCTAssertTrue(held, "the photo's save submitted and held")
        phone.saves.answer = { _ in nil }
        phone.engine.simulateConnectivityForTesting(online: false)
        phone.engine.simulateConnectivityForTesting(online: true)
        XCTAssertNil(phone.engine.escalation, "stood down")
        photo.open()
        await tripUploadEnded(phone)
        XCTAssertNil(phone.engine.escalation, "the end stays silent: the early decision took that failure")
        XCTAssertEqual(signalLosses(phone), 1, "no second escalation")
    }

    /// P-1: a duplicate upload of a row already synced whose record fails on the network raises no alarm, at the early
    /// decision (its record's failure) or at the end alone (a lookup that failed on the network). Before, the end went
    /// loud though the store kept the row synced.
    func testADuplicateOfARowAlreadySyncedRaisesNoAlarmAtEitherDecision() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let event = try Item265Rig.evidence(phone)
        phone.store.setSyncState(.synced, for: event.id)
        phone.saves.answer = { Self.isRecord($0) ? CKError(.networkFailure) : nil }
        await phone.engine.exfiltrate(try XCTUnwrap(Item265Rig.logged(phone, event)))
        XCTAssertNil(phone.engine.escalation, "the record's failure: no alarm")
        XCTAssertEqual(Item265Rig.logged(phone, event)?.cloudSyncState, .synced, "the row stays synced")
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkUnavailable) }
        await phone.engine.exfiltrate(try XCTUnwrap(Item265Rig.logged(phone, event)))
        XCTAssertNil(phone.engine.escalation, "the lookup's failure, judged at the end: no alarm")
        XCTAssertEqual(signalLosses(phone), 0)
    }

    // MARK: - Controls

    /// Control: the early decision declines (offline when the record fails); the end, online, goes loud, as today.
    func testControlTheEarlyDecisionDeclinedOfflineThenTheEndOnlineGoesLoud() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let photo = Item265Gate()
        let last = gateTheRecordsLastAttempt(phone, photo: photo)
        phone.saves.answer = { Self.isRecord($0) ? CKError(.networkFailure) : nil }
        phone.engine.handleTrip(.touch)
        let atLast = await Item265Rig.waitUntil(timeout: 15) { last.waiting }
        XCTAssertTrue(atLast, "the record's last attempt held")
        phone.engine.simulateConnectivityForTesting(online: false)
        last.open()
        let held = await Item265Rig.waitUntil(timeout: 10) { photo.waiting }
        XCTAssertTrue(held, "the photo's save submitted and held")
        XCTAssertNil(phone.engine.escalation, "offline at the record's failure: no early alarm")
        phone.engine.simulateConnectivityForTesting(online: true)
        photo.open()
        await tripUploadEnded(phone)
        XCTAssertEqual(phone.engine.escalation, .blackout, "the end, online, goes loud")
    }

    /// Control: the lease lost before the decision (the account changed during the record's last attempt): no alarm,
    /// early or at the end (-41).
    func testControlTheLeaseLostBeforeTheDecisionRaisesNoAlarm() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let last = gateTheRecordsLastAttempt(phone)
        phone.saves.answer = { Self.isRecord($0) ? CKError(.networkFailure) : nil }
        phone.engine.handleTrip(.touch)
        let atLast = await Item265Rig.waitUntil(timeout: 15) { last.waiting }
        XCTAssertTrue(atLast, "the record's last attempt held")
        phone.enrollment.invalidateAccount()
        last.open()
        await tripUploadEnded(phone)
        XCTAssertNil(phone.engine.escalation)
        XCTAssertEqual(signalLosses(phone), 0)
    }

    /// Control: the coordinator's own copy decides, not the newer one the uploader read from the log at its turn: an
    /// upload handed a copy the log has since replaced raises no alarm, early or at the end.
    func testControlTheUploadersNewerCopyRaisesNoAlarm() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let event = try Item265Rig.evidence(phone)
        let first = Item265Gate()
        var records = 0
        phone.saves.gate = { record in
            guard Self.isRecord(record) else { return nil }
            records += 1
            return records == 1 ? first : nil
        }
        phone.saves.answer = { record in Self.isRecord(record) && records > 1 ? CKError(.networkFailure) : nil }
        let handed = try XCTUnwrap(Item265Rig.logged(phone, event))
        let one = Task { await phone.engine.exfiltrate(handed) }   // held at its record, holding the event's queue
        let atFirst = await Item265Rig.waitUntil(timeout: 5) { first.waiting }
        XCTAssertTrue(atFirst, "the first upload held")
        let two = Task { await phone.engine.exfiltrate(handed) }   // queued behind it, handed the same copy
        try await Task.sleep(nanoseconds: 100_000_000)
        var newer = handed
        newer.ownerAttributed = true   // the log's copy replaced before the second upload's turn
        phone.store.update(newer)
        first.open()
        _ = await one.value
        _ = await two.value
        XCTAssertNil(phone.engine.escalation)
        XCTAssertEqual(signalLosses(phone), 0)
    }

    /// Control: a Signal loss record's own failure never raises an alarm, sent for the first time or again.
    func testControlASignalLossRecordsOwnFailureRaisesNoAlarm() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let record = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .pending)
        phone.enrollment.registerLocalEvent(record)
        phone.store.add(record)
        phone.saves.answer = { Self.isRecord($0) ? CKError(.networkFailure) : nil }
        for whose in [FullSend.ofASignalLoss, .again] {
            await phone.engine.exfiltrate(try XCTUnwrap(Item265Rig.logged(phone, record)), as: whose)
            XCTAssertNil(phone.engine.escalation, "\(whose)")
        }
        XCTAssertEqual(signalLosses(phone), 1, "the record alone")
    }

    /// Control: a record of an earlier armed session stays quiet (item 258's mythos-7).
    func testControlARecordOfAnEarlierArmedSessionRaisesNoAlarm() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        event.armedSession = UUID().uuidString
        phone.enrollment.registerLocalEvent(event)
        phone.store.add(event)
        phone.saves.answer = { Self.isRecord($0) ? CKError(.networkFailure) : nil }
        await phone.engine.exfiltrate(try XCTUnwrap(Item265Rig.logged(phone, event)))
        XCTAssertNil(phone.engine.escalation)
        XCTAssertEqual(signalLosses(phone), 0)
    }

    /// Control: a disarm before the record fails: no alarm.
    func testControlADisarmBeforeTheRecordFailsRaisesNoAlarm() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        let last = gateTheRecordsLastAttempt(phone)
        phone.saves.answer = { Self.isRecord($0) ? CKError(.networkFailure) : nil }
        phone.engine.handleTrip(.touch)
        let atLast = await Item265Rig.waitUntil(timeout: 15) { last.waiting }
        XCTAssertTrue(atLast, "the record's last attempt held")
        phone.engine.disarm()
        last.open()
        await tripUploadEnded(phone)
        XCTAssertNil(phone.engine.escalation)
        XCTAssertEqual(signalLosses(phone), 0)
    }

    /// Control: the bare record's failure stays quiet (RULED 2 A) when the full upload's record lands.
    func testControlTheBareRecordsFailureStaysQuiet() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        phone.saves.answer = { Self.isRecord($0) && !Self.isFullRecord($0) ? CKError(.networkFailure) : nil }
        phone.engine.handleTrip(.touch)
        await tripUploadEnded(phone)
        XCTAssertNil(phone.engine.escalation)
        XCTAssertEqual(signalLosses(phone), 0)
    }

    /// Control: a lookup's network failure is judged at the end, loud as today; a throttled lookup raises no alarm.
    func testControlALookupsFailureIsJudgedAtTheEnd() async throws {
        let phone = try await phone()
        await armWithAConnection(phone)
        defer { phone.engine.disarm() }
        let throttled = try Item265Rig.evidence(phone)
        phone.cloud.accountIdentityForTesting = { throw CKError(.requestRateLimited) }
        await phone.engine.exfiltrate(try XCTUnwrap(Item265Rig.logged(phone, throttled)))
        XCTAssertNil(phone.engine.escalation, "a throttled lookup is a refusal: no alarm")
        let unanswered = try Item265Rig.evidence(phone)
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkUnavailable) }
        await phone.engine.exfiltrate(try XCTUnwrap(Item265Rig.logged(phone, unanswered)))
        XCTAssertEqual(phone.engine.escalation, .blackout, "a lookup's network failure: the end goes loud")
    }
}
