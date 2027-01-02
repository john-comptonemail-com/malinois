//
//  Item265ArmTapCheckTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3, part 3 (mythos-3; the design's -1, -9 to -12, -24, -34, -39, -43, -44): a full iCloud at the
//  arm. The arm check named a full iCloud only after an evidence upload or a test alert was refused for it, so an owner
//  whose iCloud filled since armed to "Nothing to fix." Now (a) the owner's ARM tap, never the automatic re-arm, saves
//  one new empty record of the beat type, create-only, in one attempt on an operation of its own, as soon as the
//  warm-up's account lookup answers, whatever the alerts switch says; its answer is applied by the lookup's lease: a full
//  iCloud noted, a confirmed save clearing an older full iCloud's refusal, a reset flagged; then it deletes its own
//  record once, after a confirmed save or a save with no answer. (b) A full iCloud's refusal of an "armed" record, a
//  status entry, a disarm alert or a beat is noted as an upload's is. (c) The test's saved refusal is removed. Written
//  before the change, red at that commit (against compile-only stubs); the tests named as controls pass on both sides.
//  The end look's -14 (the check's real operations, the stand-in handed their save policy) passes on both sides.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265ArmTapCheckTests: XCTestCase {

    nonisolated private static let lastReArmAttemptKey = "com.malinois.recovery.lastAt"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Check")
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.retiredFullICloudRefusalKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.retiredFullICloudRefusalKey)
        TestIsolation.tearDown()
        super.tearDown()
    }

    private typealias Rig = Item265Rig

    // MARK: - Helpers

    /// A full iCloud's refusal noted in the slot: a camera-less record refused for it.
    private func noteAFullICloud(_ phone: Item265Phone) async throws {
        let event = try Rig.evidence(phone, cameras: [])
        let previous = phone.saves.answer
        let suffix = event.id.uuidString
        phone.saves.answer = { $0.recordID.recordName.hasSuffix(suffix) ? CKError(.quotaExceeded) : previous($0) }
        await phone.engine.exfiltrate(event)
        phone.saves.answer = previous
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "a full iCloud is noted")
    }

    /// Lets the warm-up and anything it started settle (a test of what does not happen waits this long).
    private func settle() async { try? await Task.sleep(nanoseconds: 800_000_000) }

    // MARK: - Who checks

    /// The owner's ARM tap checks once: one empty record of the beat type, named for the check, on its own operation and
    /// create-only, never through the shared save; confirmed, it deletes exactly that record. Red: no check.
    func testTheOwnersArmTapChecksOnceCreateOnly() async throws {
        let phone = try await Rig.phone()
        phone.engine.beginArming()
        let checked = await Rig.waitUntil(timeout: 3) { !phone.checks.deleted.isEmpty }
        XCTAssertTrue(checked, "the check saved, then deleted its record")
        XCTAssertEqual(phone.checks.saved.count, 1, "one attempt")
        let name = phone.checks.saved.first?.name ?? ""
        XCTAssertTrue(name.hasPrefix(CloudExfiltrator.armCheckRecordPrefix), name)
        XCTAssertEqual(phone.checks.saved.first?.policy, .ifServerRecordUnchanged, "create-only")
        XCTAssertEqual(phone.checks.deleted, [name], "exactly its own record")
        XCTAssertEqual(phone.saves.attempted(CloudExfiltrator.armCheckRecordPrefix), [], "not through the shared save")
        phone.engine.cancelArming()
    }

    /// The check's real operations as they ship, the stand-ins removed and the operations taken in place of the
    /// database (the end look's -14): the save is create-only, one empty record of the beat type named for the check;
    /// once it is confirmed, the delete removes exactly that record and nothing else, and with no answer by its deadline
    /// it is cancelled. The stand-in's save policy is this operation's, so the test above reads the shipping policy too.
    func testTheChecksRealOperationsCreateOnlyThenTheDeleteOfExactlyItsRecordWithinItsDeadline() async throws {
        let phone = try await Rig.phone()
        phone.cloud.armCheckSaveForTesting = nil
        phone.cloud.armCheckDeleteForTesting = nil
        phone.cloud.armCheckDeadlineForTesting = 0.3
        var operations: [CKModifyRecordsOperation] = []
        phone.cloud.armCheckSubmitForTesting = { operations.append($0) }
        phone.engine.beginArming()
        let submitted = await Rig.waitUntil(timeout: 3) { !operations.isEmpty }
        XCTAssertTrue(submitted, "the check's save submitted")
        let save = try XCTUnwrap(operations.first)
        XCTAssertEqual(save.savePolicy, .ifServerRecordUnchanged, "create-only, as it ships")
        XCTAssertEqual(save.recordsToSave?.count, 1, "one record")
        XCTAssertNil(save.recordIDsToDelete, "the save deletes nothing")
        let record = try XCTUnwrap(save.recordsToSave?.first)
        XCTAssertEqual(record.recordType, CloudExfiltrator.beatRecordTypeV2)
        XCTAssertTrue(record.recordID.recordName.hasPrefix(CloudExfiltrator.armCheckRecordPrefix), record.recordID.recordName)
        XCTAssertTrue(record.allKeys().isEmpty, "an empty record")
        save.perRecordSaveBlock?(record.recordID, .success(record))
        save.modifyRecordsResultBlock?(.success(()))
        let deleting = await Rig.waitUntil(timeout: 3) { operations.count == 2 }
        XCTAssertTrue(deleting, "the delete submitted once the save was confirmed")
        let delete = try XCTUnwrap(operations.last)
        XCTAssertEqual(delete.recordIDsToDelete, [record.recordID], "exactly its own record")
        XCTAssertTrue(delete.recordsToSave?.isEmpty ?? true, "the delete saves nothing")
        let cancelled = await Rig.waitUntil(timeout: 3) { delete.isCancelled }
        XCTAssertTrue(cancelled, "no answer by its deadline: cancelled")
        XCTAssertEqual(operations.count, 2, "not tried again")
        phone.engine.cancelArming()
    }

    /// iCloud is full, and says so of the check's record alone: the operation itself ends as a success. The arming list still names the full
    /// iCloud. And where it ends without a word on the record, nothing is known: a full iCloud named before stays named. Taken for a save
    /// that went through, the list could say "Nothing to fix" with nothing of the armed session able to leave the phone (BACKLOG 290, the
    /// audit's 14).
    func testTheRecordsOwnAnswerDecidesTheRealCheck() async throws {
        let full = try await Rig.phone(), icloud = ICloudStandIn()
        icloud.serve(full.cloud)
        icloud.answer = { $0 is CKModifyRecordsOperation ? .refusesEach(.quotaExceeded) : .does }
        full.engine.beginArming()
        let named = await Rig.waitUntil(timeout: 3) { Rig.armCheck(full).contains(ArmCheck.iCloudFullLine) }
        XCTAssertTrue(named, "the arming list names the full iCloud: \(Rig.armCheck(full))")
        await settle()
        XCTAssertEqual(icloud.recordChanges.count, 1, "the save alone: a refused record has nothing to delete")
        full.engine.cancelArming()

        let unsure = try await Rig.phone(), silent = ICloudStandIn()
        try await noteAFullICloud(unsure)
        silent.serve(unsure.cloud)
        silent.answer = { $0 is CKModifyRecordsOperation ? .endsWithoutAWord : .does }
        unsure.engine.beginArming()
        let deleting = await Rig.waitUntil(timeout: 3) { silent.recordChanges.count == 2 }
        XCTAssertTrue(deleting, "a control: the check is over, with the delete of a record that may be there")
        await settle()
        XCTAssertEqual(unsure.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "the full iCloud named before stays named")
        unsure.engine.cancelArming()
    }

    /// Control: the automatic re-arm after a relaunch, through the real recovery, checks nothing.
    func testControlTheAutomaticReArmChecksNothing() async throws {
        UserDefaults.standard.set(true, forKey: MonitoringEngine.pendingReArmKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: Self.lastReArmAttemptKey)
        let phone = try await Rig.phone()
        let reArmed = await Rig.waitUntil(timeout: 5) { phone.engine.state == .arming }
        XCTAssertTrue(reArmed, "the owed re-arm starts its countdown")
        await settle()
        XCTAssertTrue(phone.checks.saved.isEmpty, "the automatic re-arm checks nothing")
        phone.engine.disarm()
    }

    /// Control: no check with backup off, or with no verified account.
    func testControlNoCheckWithBackupOffOrUnverified() async throws {
        let backupOff = try await Rig.phone { $0.cloudBackup = false }
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let unverifiedGrant = CloudEnrollment(file: root.appendingPathComponent("unverified/state.json"),
                                              authenticate: { _ in true })
        let unverified = try await Rig.phone(enrollment: unverifiedGrant)
        for (name, phone) in [("backup off", backupOff), ("not verified", unverified)] {
            phone.engine.beginArming()
            await settle()
            XCTAssertTrue(phone.checks.saved.isEmpty, name)
            phone.engine.cancelArming()
        }
    }

    /// The check runs with Cross-device alerts off: it is about where evidence goes. Red: no check.
    func testTheCheckRunsWithAlertsOff() async throws {
        let phone = try await Rig.phone { $0.notifyOtherDevices = false }
        phone.engine.beginArming()
        let checked = await Rig.waitUntil(timeout: 3) { phone.checks.saved.count == 1 }
        XCTAssertTrue(checked)
        phone.engine.cancelArming()
    }

    // MARK: - Each step held on its own

    /// The lookup, the save and the delete each held on their own: nothing after a held step is sent, and the arming
    /// flow waits for none of them. Red: no check.
    func testTheLookupTheSaveAndTheDeleteEachHeldOnTheirOwn() async throws {
        let phone = try await Rig.phone()
        let lookup = Item265Gate()
        phone.cloud.accountIdentityForTesting = { await lookup.wait(); return "account-a" }
        phone.checks.saveGate = Item265Gate()
        phone.checks.deleteGate = Item265Gate()
        phone.engine.beginArming()
        await Rig.waitUntil(timeout: 3) { lookup.waiting }
        XCTAssertTrue(phone.checks.saved.isEmpty, "nothing before the lookup answers")
        phone.engine.confirmGuidedAccessAndStartGrace()   // Start countdown, past the first-arm screen
        XCTAssertEqual(phone.engine.state, .arming, "the countdown does not wait for the check")
        lookup.open()
        let saved = await Rig.waitUntil(timeout: 3) { phone.checks.saveGate?.waiting == true }
        XCTAssertTrue(saved, "the save is submitted once the lookup answers")
        XCTAssertTrue(phone.checks.deleted.isEmpty, "no delete while the save is held")
        phone.checks.saveGate?.open()
        let deleting = await Rig.waitUntil(timeout: 3) { phone.checks.deleteGate?.waiting == true }
        XCTAssertTrue(deleting, "the delete follows the answer")
        phone.engine.cancelArming()
        phone.checks.deleteGate?.open()
    }

    // MARK: - Backup and the account (-12, -39, -44)

    /// Control: backup turned off before the save (during the lookup): no save is submitted.
    func testControlBackupTurnedOffBeforeTheSaveSubmitsNoSave() async throws {
        let phone = try await Rig.phone()
        let lookup = Item265Gate()
        phone.cloud.accountIdentityForTesting = { await lookup.wait(); return "account-a" }
        phone.engine.beginArming()
        await Rig.waitUntil(timeout: 3) { lookup.waiting }
        phone.settings.cloudBackup = false
        lookup.open()
        await settle()
        XCTAssertTrue(phone.checks.saved.isEmpty, "read again after the lookup: nothing submitted")
        phone.engine.cancelArming()
    }

    /// Backup turned off while the save is held: its answer is applied by the lease (a full iCloud noted, its line hidden
    /// while backup is off), and nothing is deleted. Red: no check.
    func testBackupTurnedOffWhileTheSaveIsHeld() async throws {
        let phone = try await Rig.phone()
        let gate = Item265Gate()
        phone.checks.saveGate = gate
        phone.checks.answer = CKError(.quotaExceeded)
        phone.engine.beginArming()
        let held = await Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the check's save is held")
        phone.settings.cloudBackup = false
        gate.open()
        let noted = await Rig.waitUntil(timeout: 3) { phone.engine.cloudPushRefusedForQuota }
        XCTAssertTrue(noted, "applied by the lease, whatever the switch says")
        XCTAssertFalse(Rig.armCheck(phone).contains(ArmCheck.iCloudFullLine), "its line hidden while backup is off")
        XCTAssertTrue(phone.checks.deleted.isEmpty, "a refused save needs no delete")
        phone.settings.cloudBackup = true
        XCTAssertTrue(Rig.armCheck(phone).contains(ArmCheck.iCloudFullLine), "shown again with backup on")
        phone.engine.cancelArming()
    }

    /// Backup turned off after a confirmed answer: no delete, the record left. Red: no check.
    func testBackupTurnedOffAfterTheAnswerDeletesNothing() async throws {
        let phone = try await Rig.phone()
        phone.checks.onAnswered = { phone.settings.cloudBackup = false }
        phone.engine.beginArming()
        await Rig.waitUntil(timeout: 3) { !phone.checks.saved.isEmpty }
        await settle()
        XCTAssertEqual(phone.checks.saved.count, 1)
        XCTAssertTrue(phone.checks.deleted.isEmpty, "the delete goes only with backup on")
        phone.engine.cancelArming()
    }

    /// The account changed while the save is held: nothing noted, no delete. Red: no check.
    func testAnAccountChangedWhileTheSaveIsHeldNotesNothing() async throws {
        let phone = try await Rig.phone()
        let gate = Item265Gate()
        phone.checks.saveGate = gate
        phone.checks.answer = CKError(.quotaExceeded)
        phone.engine.beginArming()
        let held = await Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the check's save is held")
        phone.enrollment.invalidateAccount()   // the lookup's lease lapses
        gate.open()
        await settle()
        XCTAssertFalse(phone.engine.cloudPushRefusedForQuota, "no answer once the lease lapsed")
        XCTAssertTrue(phone.checks.deleted.isEmpty)
        phone.engine.cancelArming()
    }

    // MARK: - The answers

    /// A quota refusal names a full iCloud on the first arming screen, before Start countdown. Red: no check.
    func testAQuotaRefusalNamesAFullICloudBeforeStartCountdown() async throws {
        let phone = try await Rig.phone()
        phone.checks.answer = CKError(.quotaExceeded)
        phone.engine.beginArming()
        let named = await Rig.waitUntil(timeout: 3) { Rig.armCheck(phone).contains(ArmCheck.iCloudFullLine) }
        XCTAssertTrue(named, "the arm check names it")
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "on the first arming screen")
        XCTAssertTrue(phone.checks.deleted.isEmpty, "a refused save deletes nothing")
        phone.engine.cancelArming()
    }

    /// A landed check clears an older full-iCloud refusal, then deletes exactly its own record, a real beat's records
    /// surviving. Red: no check, and the older refusal stayed.
    func testALandedCheckClearsAnOlderFullICloudRefusal() async throws {
        let phone = try await Rig.phone()
        try await noteAFullICloud(phone)
        phone.engine.beginArming()
        let cleared = await Rig.waitUntil(timeout: 3) { phone.engine.uploadRefusalLine == nil }
        XCTAssertTrue(cleared, "a confirmed save clears an older full iCloud")
        await Rig.waitUntil(timeout: 3) { !phone.checks.deleted.isEmpty }
        let name = phone.checks.saved.first?.name ?? ""
        XCTAssertEqual(phone.checks.deleted, [name], "exactly its own record")
        XCTAssertFalse(phone.checks.deleted.contains { $0.hasPrefix("beat-v2-") || $0.hasPrefix("beat-latest-v2-") },
                       "a real beat's records survive")
        phone.engine.cancelArming()
    }

    /// A save with no answer (its deadline, a network failure, a result CloudKit never confirmed) is submitted once and
    /// deletes once, since the record may exist. Red: no check.
    func testASaveWithNoAnswerIsSubmittedOnceAndDeletesOnce() async throws {
        let cases: [(String, Error?)] = [("its deadline", nil), ("a network failure", CKError(.networkFailure)),
                                         ("an unconfirmed result", CKError(.internalError))]
        for (label, error) in cases {
            let phone = try await Rig.phone()
            phone.cloud.armCheckDeadlineForTesting = 0.3
            let gate = Item265Gate()
            if let error { phone.checks.answer = error } else { phone.checks.saveGate = gate }
            phone.engine.beginArming()
            let deleted = await Rig.waitUntil(timeout: 3) { !phone.checks.deleted.isEmpty }
            XCTAssertTrue(deleted, "\(label): deletes once")
            XCTAssertEqual(phone.checks.saved.count, 1, "\(label): submitted once")
            XCTAssertEqual(phone.checks.deleted, phone.checks.saved.map(\.name), label)
            XCTAssertFalse(phone.engine.cloudRefusalShown, "\(label): notes nothing")
            phone.engine.cancelArming()
            gate.open()
        }
    }

    /// iCloud gave the check no answer: the list says so, where it would have said "Nothing to fix.", which reads as "your evidence will get out" (118U-15). It goes with the
    /// next arm, whose check lands, and any other line on iCloud says enough by itself. Red: "Nothing to fix.".
    func testACheckWithNoAnswerIsSaidOnTheList() async throws {
        let line = "The iCloud check failed. Uploads and alerts may have to wait."
        let phone = try await Rig.phone()
        phone.cloud.armCheckDeadlineForTesting = 0.3
        let gate = Item265Gate()
        phone.checks.saveGate = gate
        defer { gate.open() }
        func says() -> Bool { ArmCheck.lines(phone.engine.armCheckInput).map(\.text).contains(line) }
        phone.engine.beginArming()
        XCTAssertFalse(says(), "not while it is out")
        let said = await Rig.waitUntil(timeout: 5) { !phone.engine.iCloudCheckingAtArm && says() }
        XCTAssertTrue(said, "\(ArmCheck.lines(phone.engine.armCheckInput).map(\.text))")
        XCTAssertFalse(ArmCheck.showsNothingToFix(ArmCheck.lines(phone.engine.armCheckInput)))
        for change: (inout ArmCheck.Input) -> Void in [{ $0.uploadRefused = true }, { $0.online = false }, { $0.backupOn = false }, { $0.accountUnavailable = true }] {
            var input = phone.engine.armCheckInput
            change(&input)
            XCTAssertFalse(ArmCheck.lines(input).map(\.text).contains(line), "another line says why: \(ArmCheck.lines(input).map(\.text))")
        }
        for change: (inout ArmCheck.Input) -> Void in [{ $0.alertsOn = false }, { $0.alertSetupOwed = true }] {   // no alert waits: uploads alone (astra-118-15)
            var input = phone.engine.armCheckInput
            change(&input)
            let shown = ArmCheck.lines(input).map(\.text)
            XCTAssertTrue(shown.contains("The iCloud check failed. Uploads may have to wait.") && !shown.contains(line), "\(shown)")
        }
        phone.engine.cancelArming()
        phone.checks.saveGate = nil   // the next arm's check lands
        phone.engine.beginArming()
        let answered = await Rig.waitUntil(timeout: 5) { !phone.engine.iCloudCheckingAtArm }
        XCTAssertTrue(answered, "a control")
        XCTAssertFalse(says(), "an earlier arm's check says nothing of this one's")
        phone.engine.cancelArming()
    }

    /// A record already in iCloud under the same name (`.serverRecordChanged`): nothing noted, no delete. A rejected
    /// request: the same. Red: no check. The arming list says that the check failed (astra-118-10). Red: "Nothing to fix.".
    func testASameNameRecordOrAnotherRefusalNotesNothingAndDeletesNothing() async throws {
        for code: CKError.Code in [.serverRecordChanged, .serverRejectedRequest] {
            let phone = try await Rig.phone()
            phone.checks.answer = CKError(code)
            phone.engine.beginArming()
            await Rig.waitUntil(timeout: 3) { !phone.checks.saved.isEmpty }
            await settle()
            XCTAssertEqual(phone.checks.saved.count, 1, "\(code.rawValue)")
            XCTAssertTrue(phone.checks.deleted.isEmpty, "\(code.rawValue): no delete")
            XCTAssertFalse(phone.engine.cloudRefusalShown, "\(code.rawValue): nothing noted")
            let answered = await Rig.waitUntil(timeout: 5) { !phone.engine.iCloudCheckingAtArm }
            XCTAssertTrue(answered, "a control")
            let list = ArmCheck.lines(phone.engine.armCheckInput)
            XCTAssertTrue(list.map(\.text).contains("The iCloud check failed. Uploads and alerts may have to wait."), "\(code.rawValue): \(list.map(\.text))")
            XCTAssertFalse(ArmCheck.showsNothingToFix(list), "\(code.rawValue)")
            phone.engine.cancelArming()
        }
    }

    /// The encrypted-data reset is flagged for today's recovery. Red: no check.
    func testAResetIsFlaggedForTheRecovery() async throws {
        let phone = try await Rig.phone()
        phone.checks.answer = CKError(.zoneNotFound)
        phone.engine.beginArming()
        let recovered = await Rig.waitUntil(timeout: 3) { phone.engine.cloudResetNotice != nil }
        XCTAssertTrue(recovered, "the recovery ran")
        phone.engine.cancelArming()
    }

    /// An answer begun before a newer refusal clears nothing. Red: no check.
    func testAnAnswerBegunBeforeANewerRefusalClearsNothing() async throws {
        let phone = try await Rig.phone()
        let gate = Item265Gate()
        phone.checks.saveGate = gate
        phone.engine.beginArming()
        let held = await Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the check's save is held")
        try await noteAFullICloud(phone)   // newer than the check
        gate.open()
        await Rig.waitUntil(timeout: 3) { !phone.checks.deleted.isEmpty }
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "the newer refusal stands")
        phone.engine.cancelArming()
    }

    // MARK: - (b) The refusals already met

    /// The "armed" record's quota refusal notes a full iCloud; then a disarm whose record lands and whose alert is refused
    /// for one: the record's answer first (it clears the older one), then its alert's (it notes one again), in that
    /// order. Red: a status entry's refusal noted nothing.
    func testTheArmedRecordsAndADisarmAlertsQuotaRefusalsNoteAFullICloudInThatOrder() async throws {
        let phone = try await Rig.phone()
        let armed = Rig.statusEntry(phone, "armed")
        let armedRecord = "state-v2-" + armed.id.uuidString
        phone.saves.answer = { $0.recordID.recordName == armedRecord ? CKError(.quotaExceeded) : nil }
        await phone.engine.exfiltrate(armed)
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "the armed record's refusal")
        let disarm = Rig.statusEntry(phone, "disarmed")
        let alert = "disarm-v2-" + disarm.id.uuidString
        phone.saves.answer = { $0.recordID.recordName == alert ? CKError(.quotaExceeded) : nil }
        await phone.engine.exfiltrate(disarm)
        XCTAssertEqual(Rig.logged(phone, disarm)?.cloudSyncState, .synced, "its record landed")
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "the alert's refusal, applied after")
    }

    /// A beat's quota refusal notes a full iCloud; a landed beat clears nothing. Red: a beat's answer was dropped.
    func testABeatsQuotaRefusalNotesOneAndALandedBeatClearsNothing() async throws {
        let phone = try await Rig.phone { $0.gracePeriodSeconds = 0 }
        var answer = CloudExfiltrator.BeatResult.landed
        phone.engine.beatResultForTesting = { _ in answer }
        let armed = await Rig.arm(phone)
        XCTAssertTrue(armed)
        answer = .answered(quota: true)
        phone.engine.beatNowForTesting()
        let noted = await Rig.waitUntil(timeout: 3) { phone.engine.uploadRefusalLine == ArmCheck.iCloudFullLine }
        XCTAssertTrue(noted, "a beat's quota refusal notes a full iCloud")
        answer = .landed
        phone.engine.beatNowForTesting()
        await settle()
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "a landed beat clears nothing")
        phone.engine.disarm()
    }

    // MARK: - (c) The test's saved refusal, removed

    /// After a relaunch that followed a test's refusal for a full iCloud, no full iCloud is named until the next check
    /// finds one. Red: the test's refusal was saved and named again at the launch.
    func testAfterARelaunchNoFullICloudUntilTheNextCheck() async throws {
        let phone = try await Rig.phone()
        phone.cloud.testRecordSaveForTesting = { _ in throw CKError(.quotaExceeded) }
        await phone.engine.sendTestAlert()
        XCTAssertTrue(phone.engine.cloudPushRefusedForQuota, "the test found iCloud full")
        let relaunched = try await Rig.phone(enrollment: phone.enrollment)
        XCTAssertFalse(relaunched.engine.cloudPushRefusedForQuota, "nothing saved across the launch")
        relaunched.checks.answer = CKError(.quotaExceeded)
        relaunched.engine.beginArming()
        let named = await Rig.waitUntil(timeout: 3) { relaunched.engine.cloudPushRefusedForQuota }
        XCTAssertTrue(named, "the next check names it")
        relaunched.engine.cancelArming()
    }

    /// The key a 1.14 install left is removed at launch, without being read. Red: it was read and kept.
    func testTheOldKeyIsRemovedAtLaunchUnread() async throws {
        UserDefaults.standard.set(true, forKey: MonitoringEngine.retiredFullICloudRefusalKey)
        let phone = try await Rig.phone()
        XCTAssertNil(UserDefaults.standard.object(forKey: MonitoringEngine.retiredFullICloudRefusalKey), "removed")
        XCTAssertFalse(phone.engine.cloudPushRefusedForQuota, "not read")
    }

    /// Control: iCloud naming another account clears the full-iCloud line from memory.
    func testControlICloudNamingAnotherAccountClearsTheLine() async throws {
        let phone = try await Rig.phone()
        try await noteAFullICloud(phone)
        phone.cloud.accountIdentityForTesting = { "account-b" }
        _ = await phone.cloud.userRecordName()
        XCTAssertNil(phone.engine.uploadRefusalLine, "another account: the line goes")
    }
}
