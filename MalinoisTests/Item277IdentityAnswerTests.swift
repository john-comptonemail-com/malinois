//
//  Item277IdentityAnswerTests.swift
//  MalinoisTests
//
//  BACKLOG 277 (docs/design/identity-answers.md): each iCloud account answer is applied once, where it arrives, whoever
//  asked, Verify iCloud access's own lookups included; Verify's grant is decided apart. Account answers, device checks
//  and saves are stood in. A is the account the phone is verified for, B another.
//

import CloudKit
import XCTest
@testable import Malinois

/// The device check a Verify waits at: held until the test opens it, then answered as the test says. `onAsk` runs as it
/// is asked, before it waits: a change on the phone during the check (the account, the network).
@MainActor
private final class DeviceCheck {
    let gate = Item265Gate()
    var answer = true
    var onAsk: (() -> Void)?

    func ask() async -> Bool {
        onAsk?()
        await gate.wait()
        return answer
    }
}

/// A number the stand-ins share.
@MainActor
private final class Count {
    var value = 0
}

/// The account the stand-in lookup names when it is called.
@MainActor
private final class SignedIn {
    var name: String
    init(_ name: String) { self.name = name }
}

/// Whether the stand-in lookup fails for the network when it is called.
@MainActor
private final class Offline {
    var now = false
}

/// A save the grant's file fails while asked to.
private final class FailingSaves: @unchecked Sendable {
    var failNext = false
}

@MainActor
final class Item277IdentityAnswerTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem277")
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.reinstallRecordOwedKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.reinstallRecordOwedKey)
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The rig

    /// A grant's file for account-a, made by a first verification.
    private func grantedFile() async throws -> URL {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let first = CloudEnrollment(file: file, authenticate: { _ in true })
        let granted = await first.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(granted, "a control: verified for account-a")
        return file
    }

    /// A phone verified for account-a whose Verify waits at `check` for its device check.
    private func phone(_ check: DeviceCheck) async throws -> (Item265Phone, URL) {
        addTeardownBlock { check.gate.open() }   // opened at the test's end: a Verify a failing test left waiting goes on
        let file = try await grantedFile()
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in await check.ask() })
        let p = try await Item265Rig.phone(enrollment: enrollment)
        return (p, file)
    }

    /// The uploader alone, over a grant for account-a in `file`, its saves to that file failing while `saves` says.
    private func uploader(file: URL, saves: FailingSaves = FailingSaves()) -> (CloudExfiltrator, CloudEnrollment) {
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, persist: { data, url in
            if saves.failNext {
                saves.failNext = false
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try CloudEnrollment.write(data, to: url)
        })
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .available
        return (cloud, enrollment)
    }

    /// The grant's file as a relaunch reads it.
    private func reopened(_ file: URL) -> CloudEnrollment {
        CloudEnrollment(file: file, authenticate: { _ in false })
    }

    /// A setting's change recorded, as Settings' Done records it.
    @discardableResult
    private func settingChanged(_ p: Item265Phone, on: Bool = true) -> Event {
        p.engine.logStateChange(Event.protectionChangeKind("requireGuidedAccess", on: on))
    }

    /// The record name `event` goes up under.
    private func name(_ event: Event) -> String { "state-v2-" + event.id.uuidString }

    /// Whether `event` reached the save stand-in.
    private func sent(_ p: Item265Phone, _ event: Event) -> Bool { !p.saves.attempted(name(event)).isEmpty }

    /// Account-a named again, then a sweep: what was tied to it goes up.
    private func accountAReturns(_ p: Item265Phone) async {
        p.cloud.accountIdentityForTesting = { "account-a" }
        _ = await p.cloud.acquireCloudLease()
        p.engine.sweepAfterTheRunningOne()
        _ = await Item265Rig.waitUntil(timeout: 5) { !p.engine.pendingSweepActive }
    }

    // MARK: - Verify's own lookups

    /// Verify's first lookup names B: it is applied as it arrives, in the grant's file before any record, so a setting
    /// changed during the device check is tied to no account, and stays so after a declined check, a relaunch and A's
    /// return (i1). Red: tied to account-a, and sent to it when it returns.
    func testAVerifyThatFirstNamesAnotherAccountTiesARecordMadeDuringItsWaitToNoAccount() async throws {
        let check = DeviceCheck()
        let (p, file) = try await phone(check)
        p.cloud.accountIdentityForTesting = { "account-b" }
        let verifying = Task { await p.engine.verifyCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "in the grant's file before any record (d12)")
        let record = settingChanged(p)
        XCTAssertTrue(p.enrollment.holdsForGood(record), "tied to no account: made after another account was named")
        check.answer = false
        check.gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertEqual(p.enrollment.enrolledAccount, "account-a", "nothing granted")
        XCTAssertTrue(reopened(file).holdsForGood(record), "in the file, after a relaunch")
        await accountAReturns(p)
        let after = settingChanged(p, on: false)
        _ = await Item265Rig.waitUntil(timeout: 5) { self.sent(p, after) }
        XCTAssertTrue(sent(p, after), "a control: a record made after account-a's return goes up")
        XCTAssertFalse(sent(p, record), "never sent to account-a")
    }

    /// As above, the device check passing after the record's own upload has looked up B: Verify grants B, as that
    /// lookup changes nothing it checks, and the record goes to neither account. Red: that lookup cancels the Verify,
    /// and the record is tied to account-a.
    func testAVerifyForAnotherAccountIsNotCancelledByARecordsOwnLookupAndThatRecordGoesNowhere() async throws {
        let check = DeviceCheck()
        let (p, _) = try await phone(check)
        let lookups = Count()
        p.cloud.accountIdentityForTesting = {
            lookups.value += 1
            return "account-b"
        }
        let verifying = Task { await p.engine.verifyCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        let before = lookups.value
        let record = settingChanged(p)
        let looked = await Item265Rig.waitUntil(timeout: 5) { lookups.value > before }
        XCTAssertTrue(looked, "the record's own upload looked up the account")
        try? await Task.sleep(nanoseconds: 100_000_000)   // that upload's answer applied
        check.gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .verified(followUp: true))
        XCTAssertEqual(p.enrollment.enrolledAccount, "account-b")
        XCTAssertTrue(p.enrollment.holdsForGood(record), "tied to no account: nothing tied so is adopted")
        _ = await Item265Rig.waitUntil(timeout: 5) { !p.engine.pendingSweepActive }
        XCTAssertFalse(sent(p, record), "not sent to account-b")
        await accountAReturns(p)
        XCTAssertFalse(sent(p, record), "nor to account-a")
    }

    /// Verify's first lookup names A, its recheck B: the recheck's answer is applied as it arrives, so a record made as
    /// Verify returns, before any other lookup, is tied to no account (i1's other order). Red: tied to account-a, and
    /// sent to it when it returns.
    func testARecheckNamingAnotherAccountTiesTheNextRecordToNoAccount() async throws {
        let check = DeviceCheck()
        let (p, file) = try await phone(check)
        let signedIn = SignedIn("account-a")
        p.cloud.accountIdentityForTesting = { signedIn.name }
        let verifying = Task { await p.engine.verifyCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        signedIn.name = "account-b"
        check.gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .notVerified)
        let record = settingChanged(p)
        XCTAssertTrue(p.enrollment.holdsForGood(record), "tied to no account")
        XCTAssertTrue(reopened(file).holdsForGood(record), "in the file")
        await accountAReturns(p)
        let after = settingChanged(p, on: false)
        _ = await Item265Rig.waitUntil(timeout: 5) { self.sent(p, after) }
        XCTAssertTrue(sent(p, after), "a control: a record made after account-a's return goes up")
        XCTAssertFalse(sent(p, record), "never sent to account-a")
    }

    /// Verify's first lookup names B; a lease's lookup names A during the device check: Verify stops at its generation
    /// check, before its recheck, and applies nothing of its own, so that newer lease stays current and the next record
    /// is tied to A and goes up (i3). Red: the failed Verify replays B, voiding the lease and tying the record to none.
    func testAFailedVerifyLeavesANewerAnswerForTheVerifiedAccountStanding() async throws {
        let check = DeviceCheck()
        let (p, _) = try await phone(check)
        let signedIn = SignedIn("account-b")
        let lookups = Count()
        p.cloud.accountIdentityForTesting = {
            lookups.value += 1
            return signedIn.name
        }
        let verifying = Task { await p.engine.verifyCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        signedIn.name = "account-a"
        let lease = await p.cloud.acquireCloudLease()
        XCTAssertNotNil(lease, "a control: account-a named again, a lease given")
        let before = lookups.value
        check.gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertEqual(lookups.value, before, "Verify stopped at its generation check, before its recheck (d9)")
        if let lease { XCTAssertTrue(p.enrollment.isCurrent(lease), "the newer lease for account-a stays current") }
        let record = settingChanged(p)
        XCTAssertTrue(p.enrollment.isBound(record, to: "account-a"))
        _ = await Item265Rig.waitUntil(timeout: 5) { self.sent(p, record) }
        XCTAssertTrue(sent(p, record), "it goes up to account-a")
    }

    /// With B noted, Verify's first lookup alone names A: applied as it arrives, it lifts the note in the grant's file,
    /// even when the device check is then declined (d9). Red: the note stands, and a new record is tied to no account.
    func testVerifysOwnLookupNamingTheVerifiedAccountLiftsTheNote() async throws {
        let check = DeviceCheck()
        let (p, file) = try await phone(check)
        p.cloud.accountIdentityForTesting = { "account-b" }
        _ = await p.cloud.acquireCloudLease()
        XCTAssertFalse(p.enrollment.newEventsBindToVerifiedAccount, "a control: account-b noted")
        p.cloud.accountIdentityForTesting = { "account-a" }
        check.answer = false
        let verifying = Task { await p.engine.verifyCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        check.gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .notVerified)
        let relaunched = reopened(file)
        XCTAssertTrue(relaunched.newEventsBindToVerifiedAccount, "the note lifted, in the file")
        let probe = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        relaunched.registerLocalEvent(probe)
        XCTAssertTrue(relaunched.isBound(probe, to: "account-a"))
    }

    /// First lookup A, nothing noted, and the recheck fails for the network: a lookup that names nobody applies
    /// nothing, so the grant stands and the next record is tied to account-a and goes up when it answers (d10). Today's
    /// behaviour: passes before the fix.
    func testARecheckThatFailsForTheNetworkAppliesNothing() async throws {
        let check = DeviceCheck()
        let (p, _) = try await phone(check)
        let offline = Offline()
        p.cloud.accountIdentityForTesting = {
            if offline.now { throw CKError(.networkFailure) }
            return "account-a"
        }
        check.onAsk = { offline.now = true }   // the network goes during the device check: the recheck fails
        check.gate.open()
        let outcome = await p.engine.verifyCloudAccess()
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertEqual(p.enrollment.enrolledAccount, "account-a", "the grant stands")
        XCTAssertTrue(p.enrollment.newEventsBindToVerifiedAccount, "nothing noted")
        offline.now = false
        let record = settingChanged(p)
        XCTAssertTrue(p.enrollment.isBound(record, to: "account-a"))
        _ = await Item265Rig.waitUntil(timeout: 5) { self.sent(p, record) }
        XCTAssertTrue(sent(p, record), "it goes up when account-a answers")
    }

    // MARK: - The other checks that name an account without asking for a lease

    /// Cross-device alerts turned off, the recheck after its device check naming B: nothing is removed, and that answer
    /// is applied, so the next record is tied to no account. Red: tied to account-a.
    func testTheAlertsOffRecheckNamingAnotherAccountTiesTheNextRecordToNoAccount() async throws {
        let check = DeviceCheck()
        check.gate.open()
        let (p, _) = try await phone(check)
        let signedIn = SignedIn("account-a")
        let namedB = Count()
        p.cloud.accountIdentityForTesting = {
            if signedIn.name == "account-b" { namedB.value += 1 }
            return signedIn.name
        }
        check.onAsk = { signedIn.name = "account-b" }   // the account changes during the device check
        let removals = Count()
        p.cloud.subscriptionRemovalForTesting = { _ in
            removals.value += 1
            return true
        }
        let off = await p.cloud.setCrossDeviceAlerts(false)
        XCTAssertFalse(off)
        XCTAssertGreaterThan(namedB.value, 0, "a control: the recheck named account-b")
        XCTAssertEqual(removals.value, 0, "nothing removed")
        let record = settingChanged(p)
        XCTAssertTrue(p.enrollment.holdsForGood(record), "tied to no account")
    }

    /// The iCloud-copies check, its own presence read stood in at the uploader (not the coordinator's shortcut): the
    /// read under account-a's lease finds the records gone, and its name check names B, which is applied, so the next
    /// record is tied to no account (d11). Red: tied to account-a.
    func testTheCopiesChecksNameCheckNamingAnotherAccountTiesTheNextRecordToNoAccount() async throws {
        let check = DeviceCheck()
        let (p, _) = try await phone(check)
        for minutes in 1...3 {
            let date = Date().addingTimeInterval(TimeInterval(-60 * minutes))
            let event = Event(startDate: date, endDate: date, triggeredSensors: [], cloudSyncState: .synced,
                              stateChange: Event.protectionChangeKind("jammingResponse", on: minutes.isMultiple(of: 2)))
            p.enrollment.registerLocalEvent(event)
            _ = p.store.add(event)
        }
        let signedIn = SignedIn("account-a")
        let namedB = Count()
        p.cloud.accountIdentityForTesting = {
            if signedIn.name == "account-b" { namedB.value += 1 }
            return signedIn.name
        }
        p.engine.cloudPresenceForTesting = nil
        p.cloud.presenceFetchForTesting = { names in
            signedIn.name = "account-b"   // the account changes while iCloud is asked
            return names.map { ($0, Result<Void, any Error>.failure(CKError(.unknownItem))) }
        }
        await p.engine.checkCloudCopies()
        XCTAssertGreaterThan(namedB.value, 0, "a control: the read under account-a, then a name check naming account-b")
        let record = settingChanged(p)
        XCTAssertTrue(p.enrollment.holdsForGood(record), "tied to no account")
    }

    // MARK: - Answers that apply nothing, or apply once

    /// A lookup made stale by iOS's account notice applies nothing, even the name it brings: the next record is tied to
    /// account-a, as an offline one is (ADR 0039). Passes before the fix: a guard on where the answer is applied.
    func testALookupMadeStaleByTheNoticeAppliesNothing() async throws {
        let check = DeviceCheck()
        let (p, _) = try await phone(check)
        let gate = Item265Gate()
        var asked = 0
        p.cloud.accountIdentityForTesting = {
            asked += 1
            guard asked == 1 else { throw CKError(.networkFailure) }   // the notice's own lookup (full-82) gets no answer
            await gate.wait()
            return "account-b"
        }
        let leasing = Task { await p.cloud.acquireCloudLease() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { gate.waiting }
        XCTAssertTrue(waiting, "the lookup under way")
        p.cloud.noteAccountChanged()
        gate.open()
        let lease = await leasing.value
        XCTAssertNil(lease)
        let record = settingChanged(p)
        XCTAssertTrue(p.enrollment.isBound(record, to: "account-a"), "nothing applied from the stale answer")
    }

    /// Two namings of B, the first save of the note failing: the second saves it, so the grant's file has it before any
    /// record is written (d5). Red: the second naming skips the save, and a relaunch loses the note.
    func testANoteWhoseSaveFailedIsSavedAgainAtTheNextNaming() async throws {
        let file = try await grantedFile()
        let saves = FailingSaves()
        let (cloud, enrollment) = uploader(file: file, saves: saves)
        cloud.accountIdentityForTesting = { "account-b" }
        saves.failNext = true
        _ = await cloud.acquireCloudLease()
        XCTAssertFalse(enrollment.newEventsBindToVerifiedAccount, "a control: noted in memory")
        XCTAssertTrue(reopened(file).newEventsBindToVerifiedAccount, "a control: not in the file yet")
        _ = await cloud.acquireCloudLease()
        XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "saved at the next naming")
    }

    /// A name given while the grant's file cannot be read (sealed, as the tests stand in for Data Protection) is
    /// applied at the file's first read, so a record made after it is tied to no account (d6). Red: tied to account-a.
    func testANameGivenWhileTheFileIsSealedIsAppliedAtItsFirstRead() async throws {
        let file = try await grantedFile()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        let (cloud, enrollment) = uploader(file: file)
        cloud.accountIdentityForTesting = { "account-b" }
        let lease = await cloud.acquireCloudLease()
        XCTAssertNil(lease, "a control: nothing given while the file is sealed")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        let record = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        enrollment.registerLocalEvent(record)
        XCTAssertTrue(enrollment.holdsForGood(record), "tied to no account")
        XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "the note in the file")
    }

    /// With B noted, a lookup names A and the save that lifts the note fails once: that lookup gives no lease, as it is
    /// applied once, and the next one gives one (d2). Passes before the fix: a guard against applying an answer twice.
    func testAFailedSaveDeclinesItsOwnLookupsLease() async throws {
        let file = try await grantedFile()
        let saves = FailingSaves()
        let (cloud, enrollment) = uploader(file: file, saves: saves)
        cloud.accountIdentityForTesting = { "account-b" }
        _ = await cloud.acquireCloudLease()
        XCTAssertFalse(enrollment.newEventsBindToVerifiedAccount, "a control: account-b noted")
        cloud.accountIdentityForTesting = { "account-a" }
        saves.failNext = true
        let declined = await cloud.acquireCloudLease()
        XCTAssertNil(declined, "the save failed: no lease from that lookup")
        let given = await cloud.acquireCloudLease()
        XCTAssertNotNil(given, "the next lookup gives one")
    }

    /// The alerts-off control checks the lease it is given: after another account is named, an older lease for A is
    /// refused and lifts nothing (d2). Red: its account is applied as a new answer, lifting B's note.
    func testTheAlertsOffControlChecksItsLeaseAndAppliesNoName() async throws {
        let file = try await grantedFile()
        let (cloud, enrollment) = uploader(file: file)
        cloud.accountIdentityForTesting = { "account-a" }
        let olderLease = await cloud.acquireCloudLease()
        let older = try XCTUnwrap(olderLease)
        cloud.accountIdentityForTesting = { "account-b" }
        _ = await cloud.acquireCloudLease()
        XCTAssertFalse(enrollment.newEventsBindToVerifiedAccount, "a control: account-b noted")
        let control = await enrollment.authorizeAccountControl(lease: older)
        XCTAssertNil(control, "the older lease is not current")
        XCTAssertFalse(enrollment.newEventsBindToVerifiedAccount, "the note stands")
    }

    // MARK: - After a Verify

    /// Another account noted between a grant and its follow-up: the owed reinstall record waits, rather than being
    /// written tied to no account for good (d8). Red: written, tied to no account.
    func testTheOwedReinstallRecordWaitsWhileAnotherAccountIsNoted() async throws {
        let check = DeviceCheck()
        let (p, _) = try await phone(check)
        UserDefaults.standard.set(true, forKey: MonitoringEngine.reinstallRecordOwedKey)
        p.cloud.accountIdentityForTesting = { "account-b" }
        _ = await p.cloud.acquireCloudLease()
        await p.engine.cloudAccessVerified()
        XCTAssertTrue(UserDefaults.standard.bool(forKey: MonitoringEngine.reinstallRecordOwedKey), "still owed")
        XCTAssertFalse(p.store.events.contains { $0.stateChange == "reinstalled" }, "not written")
    }

    /// After iOS's notice, a Verify whose first lookup names the verified account and whose device check is declined:
    /// that answer restores the live verification, so Settings shows "Cloud access verified" with its caption, not the
    /// failed Verify's words (d3). Red: "Cloud access paused", with the failed words.
    func testAVerifyThatNamesTheVerifiedAccountLeavesItVerifiedWhenDeclined() async throws {
        let check = DeviceCheck()
        let (p, _) = try await phone(check)
        var noticed = false
        p.cloud.accountIdentityForTesting = {
            noticed = true
            throw CKError(.networkFailure)
        }
        p.cloud.noteAccountChanged()
        let asked = await Item265Rig.waitUntil(timeout: 5) { noticed }
        XCTAssertTrue(asked, "the notice's own lookup (full-82) over, so that Verify's is the one that answers")
        await p.cloud.refreshAccountState()
        XCTAssertFalse(p.enrollment.verified, "a control: waiting for account-a")
        p.cloud.accountIdentityForTesting = { "account-a" }
        check.answer = false
        let verifying = Task { await p.engine.verifyCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        check.gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertTrue(p.enrollment.verified, "Settings' heading: Cloud access verified")
        XCTAssertEqual(p.enrollment.notice, CloudEnrollment.verifiedNotice, "Settings' caption")
    }
}

// MARK: - The end look (gpt6.3-astra on fcc5961f): e4, the three mutations its probes caught (e9), and the follow-up
// look's binding probe (on c39edf20)

extension Item277IdentityAnswerTests {
    /// A setting's change, as a record the grant registers.
    private func entry() -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .pending,
              stateChange: Event.protectionChangeKind("requireGuidedAccess", on: true))
    }

    /// The grant's file made unreadable or readable again, as the tests stand in for Data Protection.
    private func seal(_ file: URL, _ sealed: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: sealed ? 0o000 : 0o644], ofItemAtPath: file.path)
    }

    /// With B's hold in the file, a lookup names A and the save that lifts it fails once: that lookup gives no lease
    /// (d2), but the hold is lifted for records made from then on, so the next record is tied to A, and its write
    /// carries the lift to the file (e4). Red: that record is tied to no account, for good.
    func testAFailedSaveOfTheVerifiedAccountsReturnStillTiesTheNextRecordToIt() async throws {
        let file = try await grantedFile()
        let saves = FailingSaves()
        let (cloud, enrollment) = uploader(file: file, saves: saves)
        cloud.accountIdentityForTesting = { "account-b" }
        _ = await cloud.acquireCloudLease()
        XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "a control: account-b's hold in the file")
        cloud.accountIdentityForTesting = { "account-a" }
        saves.failNext = true
        let declined = await cloud.acquireCloudLease()
        XCTAssertNil(declined, "no lease while the lift is not saved")
        let record = entry()
        enrollment.registerLocalEvent(record)
        XCTAssertTrue(enrollment.isBound(record, to: "account-a"), "tied to the account named last")
        let relaunched = reopened(file)
        XCTAssertTrue(relaunched.isBound(record, to: "account-a"), "in the file")
        XCTAssertTrue(relaunched.newEventsBindToVerifiedAccount, "the record's write carried the lift")
        let lease = await cloud.acquireCloudLease()
        XCTAssertNotNil(lease, "the next lookup gives one")
    }

    /// With B's hold in the file, A named twice while every save fails: no lease either time, the older lease for A not
    /// current, the hold lifted in memory only (the file still has it); once a save succeeds, A's next naming saves the
    /// lifting and gives a lease. A lifting not in the file is saved again at each naming (the follow-up look's mutation
    /// 1, gpt6.3-astra's probe). Passes before this commit: a guard on the binding's retry.
    func testTheVerifiedAccountsReturnIsSavedBeforeAnyLease() async throws {
        let file = try await grantedFile()
        let saves = FailingSaves()
        let (cloud, enrollment) = uploader(file: file, saves: saves)
        cloud.accountIdentityForTesting = { "account-a" }
        let initial = await cloud.acquireCloudLease()
        let older = try XCTUnwrap(initial)
        cloud.accountIdentityForTesting = { "account-b" }
        _ = await cloud.userRecordName()
        cloud.accountIdentityForTesting = { "account-a" }
        for attempt in 1...2 {
            saves.failNext = true
            let declined = await cloud.acquireCloudLease()
            XCTAssertNil(declined, "no lease while the lifting is not saved (attempt \(attempt))")
            XCTAssertFalse(enrollment.isCurrent(older), "the older lease stays void (attempt \(attempt))")
            XCTAssertTrue(enrollment.newEventsBindToVerifiedAccount, "lifted in memory (attempt \(attempt))")
            XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "not in the file yet (attempt \(attempt))")
        }
        let recovered = await cloud.acquireCloudLease()
        XCTAssertNotNil(recovered, "the next naming saves the lifting and gives a lease")
        XCTAssertTrue(reopened(file).newEventsBindToVerifiedAccount, "the lifting in the file")
    }

    /// While the file is sealed a lookup names B, and records are made, one with backup on and one with its switch not
    /// known; then the file reads. The owed records keep their rule (ADR 0097: the file's account, or none), and the
    /// name applies after them, to a record made after the first read (e9's first mutation, gpt6.3-astra's probe).
    /// Passes before the round: a guard on the first read's order.
    func testRecordsOwedWhileSealedKeepTheirRuleAndTheNameAppliesAfterThem() async throws {
        let file = try await grantedFile()
        try seal(file, true)
        defer { try? seal(file, false) }
        let (cloud, enrollment) = uploader(file: file)
        cloud.accountIdentityForTesting = { "account-b" }
        let sealed = await cloud.acquireCloudLease()
        XCTAssertNil(sealed, "a control: nothing given while sealed")
        let before = entry(), unknownBackup = entry(), after = entry()
        enrollment.registerLocalEvent(before)
        enrollment.holdsNewEventsLocal = { true }
        enrollment.registerLocalEvent(unknownBackup)
        enrollment.holdsNewEventsLocal = { false }
        try seal(file, false)
        enrollment.registerLocalEvent(after)
        let relaunched = reopened(file)
        XCTAssertTrue(relaunched.isBound(before, to: "account-a"), "owed with backup on: the file's account")
        XCTAssertTrue(relaunched.holdsForGood(unknownBackup), "owed with the switch not known: no account")
        XCTAssertTrue(relaunched.holdsForGood(after), "made after the first read: account-b's hold")
    }

    /// Two names given while the file is sealed, A then B: the newest is the one applied at the first read (e9's
    /// second mutation, gpt6.3-astra's probe). Passes before the round: a guard on which name is kept.
    func testTheNewestNameGivenWhileSealedIsTheOneApplied() async throws {
        let file = try await grantedFile()
        try seal(file, true)
        defer { try? seal(file, false) }
        let (cloud, enrollment) = uploader(file: file)
        let signedIn = SignedIn("account-a")
        cloud.accountIdentityForTesting = { signedIn.name }
        let first = await cloud.userRecordName()
        signedIn.name = "account-b"
        let second = await cloud.userRecordName()
        XCTAssertEqual([first, second], ["account-a", "account-b"], "a control: both lookups answered")
        try seal(file, false)
        let after = entry()
        enrollment.registerLocalEvent(after)
        XCTAssertTrue(reopened(file).holdsForGood(after), "the newest name decides the first record after the read")
    }

    /// A pull whose lookup names A while B's hold is noted, the save that lifts it failing once: that pull gets no
    /// lease, and the next one does, the name applied once per answer (e9's third mutation, gpt6.3-astra's probe).
    /// Passes before the round: a guard on the pull's own use of the lookup's decision.
    func testAPullsFailedSaveDeclinesItsLease() async throws {
        let file = try await grantedFile()
        let saves = FailingSaves()
        let (cloud, _) = uploader(file: file, saves: saves)
        cloud.accountIdentityForTesting = { "account-b" }
        _ = await cloud.userRecordName()
        cloud.accountIdentityForTesting = { "account-a" }
        saves.failNext = true
        let failed = await cloud.leaseForPull()
        XCTAssertNil(failed.lease, "this pull does not apply the same answer twice")
        XCTAssertFalse(failed.stopped)
        let next = await cloud.leaseForPull()
        XCTAssertNotNil(next.lease)
    }
}

// MARK: - Task 2 (docs/design/identity-messages.md, route (c)): the storage message in a failed Verify

extension Item277IdentityAnswerTests {
    /// A grant whose saves fail while `saves` says, its device check declined unless `check` is given.
    private func failingGrant(_ file: URL, saves: FailingSaves, once: Bool, check: DeviceCheck? = nil,
                              guided: Offline? = nil) -> (CloudExfiltrator, CloudEnrollment) {
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in
            guard let check else { return false }
            return await check.ask()
        }, persist: { data, url in
            if saves.failNext {
                if once { saves.failNext = false }
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try CloudEnrollment.write(data, to: url)
        }, guidedAccess: { guided?.now ?? false })
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .available
        return (cloud, enrollment)
    }

    /// A grant's file not written yet: an installation never verified.
    private func newFile() throws -> URL {
        try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
    }

    /// A saved, no hold for B: Verify names B, the save of B's hold fails, the device check is declined. The storage
    /// message, not the failed Verify's words: the save is still outstanding (task 2, e3; the design look's m13 setup).
    /// Red: "Verification did not complete…". Every save fails through the decline: with space back, Verify's retry
    /// would save the hold and say its own words (the end look's n1).
    func testAFailedVerifyAfterTheHoldsSaveFailedSaysTheStorageMessage() async throws {
        let file = try await grantedFile()
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: false)
        cloud.accountIdentityForTesting = { "account-b" }
        saves.failNext = true
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertTrue(reopened(file).newEventsBindToVerifiedAccount, "a control: B's hold not in the file")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice)
    }

    /// B's hold in the file; A's return lifted in memory while every save fails, then Verify declined: the storage
    /// message (task 2; the follow-up look's mutation 3). Red: Verify's words.
    func testAFailedVerifyWhileTheReturnIsUnsavedSaysTheStorageMessage() async throws {
        let file = try await grantedFile()
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: false)
        cloud.accountIdentityForTesting = { "account-b" }
        _ = await cloud.userRecordName()
        XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "a control: B's hold in the file")
        cloud.accountIdentityForTesting = { "account-a" }
        saves.failNext = true
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "a control: the lifting not in the file")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice)
    }

    /// A first verification: a record's binding fails to save during the device check, which is then declined: the
    /// storage message, the binding still owed (task 2). Red: Verify's words. Every save fails through the decline, as
    /// Verify's retry would otherwise write the binding (the end look's n1).
    func testAFailedVerifyAfterARecordsBindingFailedSaysTheStorageMessage() async throws {
        let file = try newFile()
        let check = DeviceCheck()
        addTeardownBlock { check.gate.open() }   // opened at the test's end, as `phone(_:)`'s are
        check.answer = false
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: false, check: check)
        cloud.accountIdentityForTesting = { "account-a" }
        let verifying = Task { await cloud.enrollCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        saves.failNext = true
        enrollment.registerLocalEvent(entry())
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice, "a control: the binding's save failed")
        check.gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice)
    }

    /// Verify names B and the save of B's hold fails; during the device check a record's save succeeds, writing the hold
    /// too; Guided Access is on at the decline: Guided Access's words, as storage works again (task 2; the follow-up
    /// look's f3). A guard: passes before the fix.
    func testAFailedVerifyAfterStorageRecoveredSaysGuidedAccesssWords() async throws {
        let file = try await grantedFile()
        let check = DeviceCheck()
        addTeardownBlock { check.gate.open() }   // opened at the test's end, as `phone(_:)`'s are
        check.answer = false
        let guided = Offline()
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: true, check: check, guided: guided)
        cloud.accountIdentityForTesting = { "account-b" }
        saves.failNext = true
        let verifying = Task { await cloud.enrollCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice, "a control: the hold's save failed")
        let record = entry()
        enrollment.registerLocalEvent(record)
        XCTAssertTrue(reopened(file).holdsForGood(record), "a control: the record's save succeeded")
        XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "a control: it wrote B's hold too")
        guided.now = true
        check.gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertEqual(enrollment.notice, CloudEnrollment.guidedAccessNotice)
    }

    /// A first verification: during the device check one record's save fails and the next one's succeeds, writing both;
    /// then the decline: the failed Verify's words, not the storage message (task 2; f3). A guard: passes before the fix.
    func testAFailedVerifyAfterAnUnrelatedSaveRecoveredSaysItsOwnWords() async throws {
        let file = try newFile()
        let check = DeviceCheck()
        addTeardownBlock { check.gate.open() }   // opened at the test's end, as `phone(_:)`'s are
        check.answer = false
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: true, check: check)
        cloud.accountIdentityForTesting = { "account-a" }
        let verifying = Task { await cloud.enrollCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        let first = entry(), second = entry()
        saves.failNext = true
        enrollment.registerLocalEvent(first)
        enrollment.registerLocalEvent(second)
        let saved = reopened(file)
        XCTAssertTrue(saved.holdsForGood(first), "a control: the second save wrote the first's binding")
        XCTAssertTrue(saved.holdsForGood(second))
        check.gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertEqual(enrollment.notice,
                       "Verification did not complete. Local monitoring remains available; retry while disarmed.")
    }
}

// MARK: - Task 2's end look (gpt6.3-astra on 871b68ac): the four cases its mutations needed (n8)

extension Item277IdentityAnswerTests {
    /// Never verified: a record's binding fails to save; a lookup then names A, and its words ("Verify iCloud access…")
    /// replace the storage message while that binding is still unsaved. A Verify declined, every save still failing,
    /// says the storage message again; once space is back and a save succeeds, writing that binding, the next one
    /// declined says its own words (the end look's n8; its mutation 1, the storage message only while the caption still
    /// says it). A guard: passes at the fix.
    func testAFailedVerifySaysTheStorageMessageAfterANameReplacedIt() async throws {
        let file = try newFile()
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: false)
        cloud.accountIdentityForTesting = { "account-a" }
        let record = entry()
        saves.failNext = true
        enrollment.registerLocalEvent(record)
        XCTAssertTrue(enrollment.holdsForGood(record), "a control: its binding in memory")
        XCTAssertFalse(reopened(file).holdsForGood(record), "a control: not in the file")
        _ = await cloud.userRecordName()
        XCTAssertFalse(enrollment.verified)
        XCTAssertTrue(enrollment.notice.hasPrefix("Verify iCloud access"), "a control: the name's words: \(enrollment.notice)")
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertFalse(reopened(file).holdsForGood(record), "a control: still not in the file")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice)
        saves.failNext = false   // space back
        enrollment.registerLocalEvent(entry())
        XCTAssertTrue(reopened(file).holdsForGood(record), "a control: the next save wrote the owed binding")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice, "a control: the caption as it was, as in 1.15")
        let again = await cloud.enrollCloudAccess()
        XCTAssertEqual(again, .notVerified)
        XCTAssertEqual(enrollment.notice,
                       "Verification did not complete. Local monitoring remains available; retry while disarmed.")
    }

    /// A verified for A; Verify names B with every save failing, so B's hold is not saved; Guided Access starts during the
    /// device check, which is declined: the storage message, not Guided Access's words, as the save comes first (the end
    /// look's n8; its mutation 2, Guided Access's words first again). A guard: passes at the fix.
    func testAFailedVerifyWithAFailedSaveAndGuidedAccessSaysTheStorageMessage() async throws {
        let file = try await grantedFile()
        let saves = FailingSaves()
        let guided = Offline()
        let check = DeviceCheck()
        addTeardownBlock { check.gate.open() }   // opened at the test's end, as `phone(_:)`'s are
        check.answer = false
        check.onAsk = { guided.now = true }
        check.gate.open()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: false, check: check, guided: guided)
        cloud.accountIdentityForTesting = { "account-b" }
        saves.failNext = true
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertTrue(guided.now, "a control: Guided Access on at the decline")
        XCTAssertTrue(reopened(file).newEventsBindToVerifiedAccount, "a control: B's hold not in the file")
        XCTAssertFalse(enrollment.newEventsBindToVerifiedAccount, "a control: B's hold in memory")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice)
    }

    /// A verified for A; a record's binding to A fails to save; Verify's first lookup names A with no hold to change, so
    /// access is verified again without a save, the binding still unsaved; the device check declined: the verified
    /// caption stays, as a failed Verify says nothing while access is verified; the next save that succeeds writes the
    /// binding (the end look's n8; its mutation 3, the storage message past the verified guard; the page's m3 case). A
    /// guard: passes at the fix.
    func testAFailedVerifyWhileVerifiedWithABindingUnsavedLeavesTheVerifiedCaption() async throws {
        let file = try await grantedFile()
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: true)
        cloud.accountIdentityForTesting = { "account-a" }
        let record = entry()
        saves.failNext = true
        enrollment.registerLocalEvent(record)
        XCTAssertEqual(enrollment.firstWriting(of: record.id), .account("account-a"), "a control: bound to A in memory")
        XCTAssertFalse(reopened(file).isBound(record, to: "account-a"), "a control: not in the file")
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertTrue(enrollment.verified, "a control: the lookup verified A again, without a save")
        XCTAssertFalse(reopened(file).isBound(record, to: "account-a"), "a control: still not in the file")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.verifiedNotice)
        enrollment.registerLocalEvent(entry())
        XCTAssertTrue(reopened(file).isBound(record, to: "account-a"), "the next save wrote the owed binding")
    }

    /// A verified for A; Verify's first lookup names A and the device check passes, but its recheck names B, whose hold
    /// fails to save, every save failing from then on: the storage message, whichever step stopped the attempt (the end
    /// look's n8; its mutation 4, the storage message only after a declined device check). A guard: passes at the fix.
    func testAFailedRecheckWhoseHoldCannotBeSavedSaysTheStorageMessage() async throws {
        let file = try await grantedFile()
        let check = DeviceCheck()
        addTeardownBlock { check.gate.open() }   // opened at the test's end, as `phone(_:)`'s are
        check.answer = true
        check.gate.open()
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: false, check: check)
        let count = Count()
        cloud.accountIdentityForTesting = {
            count.value += 1
            if count.value == 1 { return "account-a" }
            saves.failNext = true
            return "account-b"
        }
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(count.value, 2, "a control: the first lookup and the recheck")
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertFalse(enrollment.verified)
        XCTAssertTrue(reopened(file).newEventsBindToVerifiedAccount, "a control: B's hold not in the file")
        XCTAssertFalse(enrollment.newEventsBindToVerifiedAccount, "a control: B's hold in memory")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice)
    }
}

// MARK: - Task 2's end look, n1 (RULED fixed, 2026-12-14): Verify tries a waiting save once before choosing its words

extension Item277IdentityAnswerTests {
    /// Never verified: a record's binding fails to save; then space is freed, and nothing saves until Verify, whose device
    /// check is declined. Verify tries the waiting save once, which now succeeds: the binding in the file, and the failed
    /// Verify's own words, not "free device storage" again (the end look's n1). Red: the storage message, the binding
    /// still unsaved.
    func testAFailedVerifyAfterSpaceWasFreedSavesTheBindingAndSaysItsOwnWords() async throws {
        let file = try newFile()
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: false)
        cloud.accountIdentityForTesting = { "account-a" }
        let record = entry()
        saves.failNext = true
        enrollment.registerLocalEvent(record)
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice, "a control: the binding's save failed")
        XCTAssertFalse(reopened(file).holdsForGood(record), "a control: not in the file")
        saves.failNext = false   // space freed; nothing saves before Verify
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertTrue(reopened(file).holdsForGood(record), "Verify's retry saved the binding")
        XCTAssertEqual(enrollment.notice,
                       "Verification did not complete. Local monitoring remains available; retry while disarmed.")
    }

    /// The same with the device check passed and the recheck failing for the network, n1's other way to stop before any
    /// save: Verify's retry saves the binding, and the failed Verify's own words (the end look's n1). Red: the storage
    /// message.
    func testAVerifyWhoseRecheckFailsAfterSpaceWasFreedSavesTheBindingAndSaysItsOwnWords() async throws {
        let file = try newFile()
        let check = DeviceCheck()
        addTeardownBlock { check.gate.open() }   // opened at the test's end, as `phone(_:)`'s are
        check.answer = true
        check.gate.open()
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: false, check: check)
        let count = Count()
        cloud.accountIdentityForTesting = {
            count.value += 1
            if count.value == 1 { return "account-a" }
            throw CKError(.networkFailure)
        }
        let record = entry()
        saves.failNext = true
        enrollment.registerLocalEvent(record)
        XCTAssertFalse(reopened(file).holdsForGood(record), "a control: not in the file")
        saves.failNext = false
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(count.value, 2, "a control: the first lookup and the recheck")
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertTrue(reopened(file).holdsForGood(record), "Verify's retry saved the binding")
        XCTAssertEqual(enrollment.notice,
                       "Verification did not complete. Local monitoring remains available; retry while disarmed.")
    }

    /// The same with Guided Access started during the device check, which it refuses: Verify's retry saves the binding,
    /// and Guided Access's words, not the storage message (the end look's n4, which n1's retry settles). Red: the storage
    /// message.
    func testAFailedVerifyUnderGuidedAccessAfterSpaceWasFreedSaysGuidedAccesssWords() async throws {
        let file = try newFile()
        let guided = Offline()
        let check = DeviceCheck()
        addTeardownBlock { check.gate.open() }   // opened at the test's end, as `phone(_:)`'s are
        check.answer = false
        check.onAsk = { guided.now = true }
        check.gate.open()
        let saves = FailingSaves()
        let (cloud, enrollment) = failingGrant(file, saves: saves, once: false, check: check, guided: guided)
        cloud.accountIdentityForTesting = { "account-a" }
        let record = entry()
        saves.failNext = true
        enrollment.registerLocalEvent(record)
        saves.failNext = false
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertTrue(guided.now, "a control: Guided Access on at the refusal")
        XCTAssertTrue(reopened(file).holdsForGood(record), "Verify's retry saved the binding")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.guidedAccessNotice)
    }
}

// MARK: - Task 2's follow-up look (gpt6.3-astra on e809f9ed): what the retry writes, and how often (p5, p6)

/// The grant's saves, each attempt counted, those numbered in `failing` failing as a full disk does.
private final class CountedSaves: @unchecked Sendable {
    var count = 0
    var failing: Set<Int> = []

    func persist(_ data: Data, _ url: URL) throws {
        count += 1
        if failing.contains(count) { throw CocoaError(.fileWriteOutOfSpace) }
        try CloudEnrollment.write(data, to: url)
    }
}

extension Item277IdentityAnswerTests {
    /// The uploader over the grant in `file`, its saves counted by `saves`, its device check `check` (declined when
    /// none), Guided Access as `guided` says.
    private func countingGrant(_ file: URL, _ saves: CountedSaves, check: DeviceCheck? = nil,
                               guided: Bool = false) -> (CloudExfiltrator, CloudEnrollment) {
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in
            guard let check else { return false }
            return await check.ask()
        }, persist: saves.persist, guidedAccess: { guided })
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .available
        cloud.accountIdentityForTesting = { "account-a" }
        return (cloud, enrollment)
    }

    private var declinedWords: String {
        "Verification did not complete. Local monitoring remains available; retry while disarmed."
    }

    /// A verified for A. Verify names B, B's hold fails to save, and with space back only the retry saves it: two
    /// attempts, the hold in the file, the failed Verify's own words. Then Verify names A, the lifting fails to save, and
    /// only the retry saves that: four attempts, no hold in the file; a later lookup naming A gives a lease without a
    /// save (the follow-up look's p5; its mutation 1, the retry of record bindings alone). A guard: passes at the fix.
    func testTheRetrySavesAHoldAndItsLiftingThatNothingElseSaved() async throws {
        let file = try await grantedFile()
        let saves = CountedSaves()
        saves.failing = [1, 3]
        let (cloud, enrollment) = countingGrant(file, saves)
        cloud.accountIdentityForTesting = { "account-b" }
        let first = await cloud.enrollCloudAccess()
        XCTAssertEqual(first, .notVerified)
        XCTAssertFalse(enrollment.verified)
        XCTAssertEqual(saves.count, 2, "B's hold failed, then the retry")
        XCTAssertEqual(enrollment.notice, declinedWords)
        XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "B's hold in the file")
        XCTAssertEqual(reopened(file).enrolledAccount, "account-a", "a control: the grant unchanged")
        cloud.accountIdentityForTesting = { "account-a" }
        let second = await cloud.enrollCloudAccess()
        XCTAssertEqual(second, .notVerified)
        XCTAssertFalse(enrollment.verified)
        XCTAssertEqual(saves.count, 4, "the lifting failed, then the retry")
        XCTAssertEqual(enrollment.notice, declinedWords)
        XCTAssertTrue(reopened(file).newEventsBindToVerifiedAccount, "the lifting in the file")
        let later = await cloud.acquireCloudLease()
        XCTAssertNotNil(later, "a control: A's next naming gives a lease")
        XCTAssertEqual(saves.count, 4, "with nothing left to save")
    }

    /// A verified for A; Verify's first lookup names A. While its device check waits: a lease for A, a record bound to
    /// it, the restore's rebuild, a remote batch and a pruning, each saved (five attempts). The check passes, the recheck
    /// names B, B's hold fails to save, and the retry saves the state as it stands now: B's hold and every one of those
    /// changes in the file, the pruned binding gone (the follow-up look's p5; its mutation 2, the state from before the
    /// device check written). A guard: passes at the fix.
    func testTheRetryWritesTheStateAsItStandsAfterTheWaits() async throws {
        let file = try await grantedFile()
        let saves = CountedSaves()
        let check = DeviceCheck()
        addTeardownBlock { check.gate.open() }   // opened at the test's end, as `phone(_:)`'s are
        let (cloud, enrollment) = countingGrant(file, saves, check: check)
        let earlier = entry(), local = entry(), remote = entry(), restored = entry()
        enrollment.registerLocalEvent(earlier)
        let count = Count()
        cloud.accountIdentityForTesting = {
            count.value += 1
            return count.value == 1 ? "account-a" : "account-b"
        }
        let attempt = Task { await cloud.enrollCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        let lease = try XCTUnwrap(enrollment.authorize(account: "account-a"))
        enrollment.registerLocalEvent(local)
        enrollment.holdRestoredEvents([local, restored])
        XCTAssertTrue(enrollment.registerRemoteEvents([remote], lease: lease))
        XCTAssertEqual(enrollment.pruneBindings(keeping: [local.id, restored.id, remote.id]), 1, "a control: earlier pruned")
        XCTAssertEqual(saves.count, 5, "a control: each change saved")
        saves.failing = [6]
        check.gate.open()
        let result = await attempt.value
        XCTAssertEqual(result, .notVerified)
        XCTAssertEqual(count.value, 2, "a control: the first lookup and the recheck")
        XCTAssertEqual(saves.count, 7, "B's hold failed, then the retry")
        XCTAssertFalse(enrollment.isCurrent(lease))
        XCTAssertFalse(enrollment.verified)
        XCTAssertEqual(enrollment.notice, declinedWords)
        let disk = reopened(file)
        XCTAssertFalse(disk.newEventsBindToVerifiedAccount, "B's hold in the file")
        XCTAssertEqual(disk.enrolledAccount, "account-a")
        XCTAssertTrue(disk.isBound(local, to: "account-a"), "the record made during the wait")
        XCTAssertEqual(disk.firstWriting(of: remote.id), .copyFrom("account-a"), "the remote batch")
        XCTAssertTrue(disk.holdsForGood(restored), "the restore's rebuild")
        XCTAssertTrue(disk.uploadHistoryUnknown(for: restored))
        XCTAssertEqual(disk.firstWriting(of: earlier.id), .unknown, "the pruned binding stays gone")
    }

    /// Never verified: a record's binding fails to save; during Verify's device check another record's save succeeds,
    /// writing both; the check declined: nothing outstanding, so no retry: two attempts, the failed Verify's own words (the
    /// follow-up look's p6; its mutation 3, a write at every failed Verify). A guard: passes at the fix.
    func testAFailedVerifyWithNothingOutstandingMakesNoSave() async throws {
        let file = try newFile()
        let saves = CountedSaves()
        saves.failing = [1, 3]
        let check = DeviceCheck()
        addTeardownBlock { check.gate.open() }   // opened at the test's end, as `phone(_:)`'s are
        check.answer = false
        let (cloud, enrollment) = countingGrant(file, saves, check: check)
        let one = entry(), two = entry()
        enrollment.registerLocalEvent(one)
        let attempt = Task { await cloud.enrollCloudAccess() }
        let waiting = await Item265Rig.waitUntil(timeout: 5) { check.gate.waiting }
        XCTAssertTrue(waiting, "the device check is up")
        enrollment.registerLocalEvent(two)
        XCTAssertTrue(reopened(file).holdsForGood(one), "a control: the second save wrote the first's binding")
        check.gate.open()
        let result = await attempt.value
        XCTAssertEqual(result, .notVerified)
        XCTAssertEqual(saves.count, 2, "no save at the decline")
        XCTAssertEqual(enrollment.notice, declinedWords)
        XCTAssertTrue(reopened(file).holdsForGood(two))
    }

    /// Never verified, Guided Access on: a record's binding fails to save; a first Verify, declined, retries once, which
    /// fails too: two attempts, the storage message, the binding still unsaved. A second Verify retries once more, which
    /// succeeds: three attempts, Guided Access's words, the binding in the file, no grant (the follow-up look's p6; its
    /// mutation 4, a second retry when the first fails). A guard: passes at the fix.
    func testTheRetryIsMadeOncePerFailedVerify() async throws {
        let file = try newFile()
        let saves = CountedSaves()
        saves.failing = [1, 2]
        let (cloud, enrollment) = countingGrant(file, saves, guided: true)
        let record = entry()
        enrollment.registerLocalEvent(record)
        let first = await cloud.enrollCloudAccess()
        XCTAssertEqual(first, .notVerified)
        XCTAssertEqual(saves.count, 2, "the binding's save, then one retry")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice)
        XCTAssertTrue(enrollment.holdsForGood(record), "a control: its binding in memory")
        XCTAssertFalse(reopened(file).holdsForGood(record), "still not in the file")
        let second = await cloud.enrollCloudAccess()
        XCTAssertEqual(second, .notVerified)
        XCTAssertEqual(saves.count, 3, "one retry more")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.guidedAccessNotice)
        XCTAssertTrue(reopened(file).holdsForGood(record), "the binding in the file")
        XCTAssertNil(reopened(file).enrolledAccount, "a control: no grant from a failed Verify")
    }
}

// MARK: - A Verify for another account whose saves fail (BACKLOG 284)

/// The grant file's saves for a Verify of account-b: each save that names account-b as the verified account is tried and
/// fails, as on a disk that fills just then; every other save is written. At each grant it tries, it reads the file as
/// the saves before it left it: the verified account, and the other account noted.
private final class GrantSaves: @unchecked Sendable {
    var grantsTried = 0
    var fileAtGrant: (account: String?, noted: String?)?

    func persist(_ data: Data, _ url: URL) throws {
        if Self.fields(data)?["account"] as? String == "account-b" {
            grantsTried += 1
            let saved = (try? Data(contentsOf: url)).flatMap(Self.fields)
            fileAtGrant = (saved?["account"] as? String, saved?["observedDifferentAccount"] as? String)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try CloudEnrollment.write(data, to: url)
    }

    private static func fields(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

extension Item277IdentityAnswerTests {
    /// A phone verified for account-a; a Verify for account-b passes its device check on a full disk, every save of the
    /// grant's file failing: it grants nothing. Account-a stays the verified account, in memory and in the file, the
    /// Verify reports not verified, no lease is given for account-b, and Settings says the storage message, the remedy
    /// for the failed save. A guard. The first save that fails is the note that account-b was named, which ends the
    /// attempt before the grant's own save is tried; the test below fails that save alone.
    func testAVerifyForAnotherAccountWhoseSavesFailGrantsNothing() async throws {
        let file = try await grantedFile()
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, persist: { _, _ in
            throw CocoaError(.fileWriteOutOfSpace)
        })
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .available
        cloud.accountIdentityForTesting = { "account-b" }
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertFalse(enrollment.verified, "nothing granted")
        XCTAssertEqual(enrollment.enrolledAccount, "account-a", "account-a stays the verified account")
        XCTAssertEqual(reopened(file).enrolledAccount, "account-a", "and so in the file")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice, "the remedy for the failed save")
        let lease = await cloud.acquireCloudLease()
        XCTAssertNil(lease, "no lease for account-b")
    }

    /// A phone verified for account-a; a Verify for account-b passes its device check, the note that account-b was named
    /// is saved (the file names account-b when the grant is tried), and the grant's own save, the write naming account-b
    /// as the verified account, is tried and fails. It grants nothing: the Verify reports not verified, account-a stays
    /// the verified account in memory and in the file, no lease is given for account-b, and Settings says the storage
    /// message. A guard: it fails if `CloudEnrollment.enroll` counts a grant whose save failed, or if the note names
    /// another account than the one iCloud gave.
    func testAVerifyForAnotherAccountWhoseGrantSaveFailsGrantsNothing() async throws {
        let file = try await grantedFile()
        let saves = GrantSaves()
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, persist: saves.persist)
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .available
        cloud.accountIdentityForTesting = { "account-b" }
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(saves.grantsTried, 1, "the grant's save for account-b was tried, once")
        XCTAssertEqual(saves.fileAtGrant?.account, "account-a", "a control: account-a verified in the file at the grant")
        XCTAssertEqual(saves.fileAtGrant?.noted, "account-b", "a control: the note in the file at the grant names account-b")
        XCTAssertFalse(reopened(file).newEventsBindToVerifiedAccount, "a control: the note of account-b saved")
        XCTAssertEqual(outcome, .notVerified)
        XCTAssertFalse(enrollment.verified, "nothing granted")
        XCTAssertEqual(enrollment.enrolledAccount, "account-a", "account-a stays the verified account")
        XCTAssertEqual(reopened(file).enrolledAccount, "account-a", "and so in the file")
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice, "the remedy for the failed save")
        let lease = await cloud.acquireCloudLease()
        XCTAssertNil(lease, "no lease for account-b")
        XCTAssertEqual(saves.grantsTried, 1, "and no other grant tried")
    }
}
