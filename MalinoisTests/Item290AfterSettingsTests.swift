//
//  Item290AfterSettingsTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, the second round's part 2 (the owner, 2026-12-22: "Approve the round", its words "Approve all"): the faults
//  whose cure stands on 1.17's new Settings (docs/verification/1.17-findings.md; the words,
//  docs/verification/1.17-second-round-words.md). Here: what happened to iCloud and to this log, as entries that Home counts as
//  new; what Home says of iCloud while the backup is off; settings that were reset; and storage running out while armed. Each
//  written before its fix, red at that commit; the guards pass on both sides, and say so.
//

import CloudKit
import SwiftUI
import UserNotifications
import XCTest
@testable import Malinois

@MainActor
final class Item290AfterSettingsTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290After")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func entries(_ phone: Item265Phone, _ prefix: String) -> [Event] {
        phone.store.events.filter { $0.stateChange?.hasPrefix(prefix) == true }
    }

    /// An entry of `kind`, in the five places a new kind has: its words, an icon of its own, every word shown in its row, read by
    /// other devices from iCloud, and counted as new by Home or not.
    private func checkTheKind(_ kind: String, says words: String, isNews: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let entry = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .pending, stateChange: kind)
        XCTAssertEqual(entry.sensorSummary, words, file: file, line: line)
        XCTAssertNotEqual(EventRow.placeholderIcon(for: kind), EventRow.placeholderIcon(for: "aKindNoBuildKnows"), kind, file: file, line: line)
        XCTAssertNil(EventRow.summaryLineLimit(for: entry), kind, file: file, line: line)
        XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: kind), kind, file: file, line: line)
        XCTAssertEqual(EventStore.newRecordCount(in: [entry], seen: []), isNews ? 1 : 0, kind, file: file, line: line)
        let record = CloudExfiltrator.makeStateRecord(entry, kind: kind, deviceName: "iPhone Air")
        XCTAssertEqual(CloudExfiltrator.stateEvent(from: record)?.stateChange, kind, file: file, line: line)
    }

    // MARK: - Another iCloud account (number 24)

    private static let otherAccountOnHome = "iCloud is paused: this iPhone is signed in to another iCloud account than the one you verified. "
        + "Sign in to your own again, or verify this one in Settings."
    private static let otherAccountInTheList = "This iPhone is signed in to another iCloud account than the one you verified, so nothing "
        + "from this armed session will upload or alert your other devices through iCloud."

    /// With iCloud backup off, the two entries say what is so then: nothing goes to the other account, and what is missing goes up only
    /// once backup is on (W12 and W11; the owner, 2026-12-22: "Approve all 4"). Red: "new events and alerts go there", and "will upload
    /// again".
    func testWithBackupOffTheTwoEntriesPromiseNoUpload() async throws {
        checkTheKind("iCloudAccountChangedBackupOff", says: "iCloud access verified for another iCloud account than before")
        checkTheKind("iCloudCopiesMissing.12.backupOff", says: "12 of this iPhone's events were missing from iCloud. They will upload once "
                     + "iCloud backup is on.")
        checkTheKind("iCloudCopiesMissing.1.backupOff", says: "1 of this iPhone's events was missing from iCloud. It will upload once "
                     + "iCloud backup is on.")
        for damaged in ["iCloudCopiesMissing.backupOff", "iCloudCopiesMissing..backupOff", "iCloudCopiesMissing.012.backupOff",
                        "iCloudCopiesMissing.12.backupOff.backupOff"] {
            XCTAssertNil(Event.LogNews(kind: damaged), "a control: \(damaged)")
        }
        let phone = try await phoneWhoseCopiesAreGone(12)
        phone.settings.cloudBackup = false
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(entries(phone, "iCloudCopiesMissing").map(\.stateChange), ["iCloudCopiesMissing.12.backupOff"])
        phone.cloud.accountIdentityForTesting = { "account-b" }
        _ = await phone.engine.verifyCloudAccess()
        XCTAssertEqual(entries(phone, "iCloudAccountChanged").map(\.stateChange), ["iCloudAccountChangedBackupOff"])
    }

    /// Whoever has the PIN can verify another account, and from then on the evidence goes there: an entry says so, Home counts it as
    /// new, and it goes to the account verified now. The first verification leaves none, nor does verifying the same account again.
    /// Red: no trace.
    func testVerifyingAnotherAccountLeavesAnEntryThatHomeCounts() async throws {
        checkTheKind("iCloudAccountChanged",
                     says: "iCloud access verified for another iCloud account than before: new events and alerts go there")
        let phone = try await Item265Rig.phone()
        XCTAssertEqual(entries(phone, "iCloudAccountChanged").count, 0, "a control: the first verification")
        _ = await phone.engine.verifyCloudAccess()
        XCTAssertEqual(entries(phone, "iCloudAccountChanged").count, 0, "a control: the same account again")
        let before = phone.store.newRecordCount
        phone.cloud.accountIdentityForTesting = { "account-b" }
        _ = await phone.engine.verifyCloudAccess()
        XCTAssertEqual(phone.enrollment.enrolledAccount, "account-b", "a control: verified")
        let entry = try XCTUnwrap(entries(phone, "iCloudAccountChanged").first)
        XCTAssertEqual(entries(phone, "iCloudAccountChanged").count, 1)
        XCTAssertEqual(phone.store.newRecordCount, before + 1, "Home counts it")
        XCTAssertTrue(phone.enrollment.isBound(entry, to: "account-b"), "it goes where the events go now")
    }

    /// Settings' iCloud page says the same as Home while another account is signed in, where its button is (W9; the owner, 2026-12-22:
    /// "Approve both"); on an iPhone never verified, whose account iCloud names too, it goes on saying what verifying is for (A16). Red:
    /// "Verify this installation and account in Settings" on both, which leads the owner to verify the other account; then, after a new
    /// start and until iCloud names the account again, "Verify iCloud access before anything can upload", with the row on the overview
    /// saying "Another account" (found with finding 3 of 1.17's review by Mythos).
    func testTheICloudPageSaysThatAnotherAccountIsSignedIn() async throws {
        let other = "iCloud is paused: this iPhone is signed in to another iCloud account than the one you verified. Sign in to your own "
            + "again, or verify this one."
        let first = "Verify iCloud access before anything can upload. Monitoring works without it."
        func page(_ enrollment: CloudEnrollment) throws -> [String] {
            CloudEnrollment.sharedForTesting = enrollment
            return try settingsShownOnScreen(.iCloud)
        }
        let phone = try await Item265Rig.phone()
        phone.cloud.accountIdentityForTesting = { "account-b" }
        let lease = await phone.cloud.acquireCloudLease()
        XCTAssertNil(lease, "a control: another account")
        let shown = try page(phone.enrollment)
        XCTAssertTrue(shown.contains(other), "\(shown)")
        let kept = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("another-account/state.json")
        let before = CloudEnrollment(file: kept, authenticate: { _ in true })
        let verified = await before.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a control: verified")
        XCTAssertNil(before.authorize(account: "account-b"), "a control: iCloud names another account")
        let restarted = CloudEnrollment(file: kept, authenticate: { _ in true })
        XCTAssertTrue(restarted.anotherAccountSeen, "a control: known after a new start")
        let after = try page(restarted)
        XCTAssertTrue(after.contains(other) && !after.contains(first), "after a new start: \(after)")
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("never-verified-2/state.json")
        let never = CloudEnrollment(file: file, authenticate: { _ in false })
        XCTAssertNil(never.authorize(account: "account-b"), "a control: iCloud names the account")
        let new = try page(never)
        XCTAssertTrue(new.contains(first) && !new.contains(other), "\(new)")
    }

    /// The page's sentence on another account goes by the same fact as its row, its heading and Home: while iOS has no account for
    /// Malinois, or a restricted one, it is not said over the Account row that says so; and a verification that did not go through is
    /// said after it, not in its place (the outside looks at the rest of 1.17, astra-117b-7; the developer, 2026-12-23). Red: it stood
    /// above "iCloud off or signed out", and a cancelled Verify took it away while that account was still signed in.
    func testTheICloudPagesSentenceOnAnotherAccountGoesByOneFact() async throws {
        let other = "iCloud is paused: this iPhone is signed in to another iCloud account than the one you verified. Sign in to your own "
            + "again, or verify this one."
        let cancelled = "Verification did not complete. Local monitoring remains available; retry while disarmed."
        final class Answer { var value = true }
        let answer = Answer()
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("one-fact/state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in answer.value })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a control: verified")
        let phone = try await Item265Rig.phone(enrollment: enrollment)
        CloudEnrollment.sharedForTesting = enrollment   // the one Settings observes
        phone.cloud.accountIdentityForTesting = { "account-b" }
        _ = await phone.cloud.acquireCloudLease()
        func page() throws -> [String] {
            try shownOnSettingsPage(.iCloud, on: SettingsView().environmentObject(phone.settings).environmentObject(phone.cloud)
                .environmentObject(phone.engine).environmentObject(phone.store)
                .environmentObject(CameraController()))
        }
        for (state, said) in [(CloudExfiltrator.AccountState.available, true), (.temporarilyUnavailable, true), (.error("x"), true),
                              (.restricted, false), (.noAccount, false)] {
            phone.cloud.accountStatusForTesting = state
            await phone.cloud.refreshAccountState()
            XCTAssertEqual(phone.engine.anotherAccountSignedIn, said, "a control: \(state)")
            let shown = try page()
            XCTAssertTrue(shown.contains("Cloud access paused"), "a control: \(state): \(shown)")
            XCTAssertEqual(shown.contains(other), said, "\(state): \(shown)")
        }
        phone.cloud.accountStatusForTesting = .available
        await phone.cloud.refreshAccountState()
        _ = await phone.cloud.acquireCloudLease()
        answer.value = false   // the device check declined
        _ = await phone.engine.verifyCloudAccess()
        let shown = try page()
        XCTAssertTrue(shown.contains(cancelled), "a control: \(shown)")
        XCTAssertTrue(shown.contains(other), "still said: \(shown)")
    }

    /// The same by the facts alone: the sentence is there exactly while that account is signed in, whatever the enrollment last had to say,
    /// once, and before anything else; and with it nothing asks for a first verification. Red: whatever the enrollment last said, alone.
    func testThePagesSentencesByTheFacts() {
        let other = CloudEnrollment.otherAccountNotice, first = CloudEnrollment.notVerifiedYetNotice
        let failed = CloudEnrollment.storageNotice, verified = CloudEnrollment.verifiedNotice
        for (anotherAccount, notice, said) in [(true, other, [other]), (true, first, [other]), (true, "", [other]), (true, failed, [other, failed]),
                                               (false, other, []), (false, first, [first]), (false, "", []), (false, failed, [failed]),
                                               (false, verified, [verified])] {
            var facts = SettingsFacts()
            facts.anotherAccount = anotherAccount
            facts.enrollmentNotice = notice
            XCTAssertEqual(facts.accessCaptions, said, "another account \(anotherAccount), \(notice)")
        }
    }

    /// With iCloud backup off, Home says that another account is signed in, too (W10; the owner, 2026-12-22: "Approve all 4"), in place of
    /// the row "iCloud verification needed", which leads the owner to verify it. Red: that row, or nothing at all.
    func testWithBackupOffHomeSaysThatAnotherAccountIsSignedIn() async throws {
        let line = "This iPhone is signed in to another iCloud account than the one you verified."
        let phone = try await Item265Rig.phone { $0.cloudBackup = false }
        CloudEnrollment.sharedForTesting = phone.enrollment   // the one Home observes
        await Item265Rig.launchReadIsOver(phone)
        phone.store.mergeFromCloud([Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .synced,
                                          sourceDevice: "iPad")])
        await phone.engine.refreshNotificationHealth()
        func home() throws -> [String] {
            try shownOnScreen(HomeView().environmentObject(phone.engine).environmentObject(phone.settings)
                .environmentObject(phone.cloud).environmentObject(phone.store)
                .environmentObject(CameraController())).shown
        }
        // By the rule, for a build with its iCloud container, which the test host is not.
        func orangeLine() -> String? {
            HomeView.iCloudPauseLine(backupOn: phone.settings.cloudBackup, verified: phone.enrollment.verified,
                                     newEventsBound: phone.enrollment.newEventsBindToVerifiedAccount, cloudUnavailable: false,
                                     anotherAccount: phone.engine.anotherAccountSignedIn)
        }
        await phone.cloud.refreshAccountState()
        XCTAssertNil(orangeLine(), "a control: the verified account")
        phone.cloud.accountIdentityForTesting = { "account-b" }
        _ = await phone.cloud.acquireCloudLease()
        XCTAssertTrue(phone.engine.anotherAccountSignedIn, "a control: another account")
        XCTAssertEqual(orangeLine(), line)
        let shown = try home()
        XCTAssertTrue(shown.contains(MonitoringEngine.backupOffNotice), "a control: \(shown)")
        XCTAssertFalse(shown.contains("iCloud verification needed"), "the row: \(shown)")
    }

    /// The entry is on the record as soon as the other account is verified, before iCloud is asked once more for the account's name, which
    /// can take ten seconds without a network: closed in that time, Malinois would send everything there with nothing said (the look at
    /// part 2, 4). Red: no entry before that answer.
    func testTheEntryOnAnotherAccountWaitsForNoFurtherAnswerOfICloud() async throws {
        let phone = try await Item265Rig.phone()
        let answers = TestFlag()
        var asked = 0
        phone.cloud.accountIdentityForTesting = {
            if phone.enrollment.enrolledAccount == "account-b" {   // the lookup after the verification, and any later one
                asked += 1
                while !answers.value { try await Task.sleep(for: .milliseconds(10)) }
            }
            return "account-b"
        }
        let verifying = Task { await phone.engine.verifyCloudAccess() }
        let askedAgain = await Item265Rig.waitUntil(timeout: 5) { asked > 0 }
        XCTAssertTrue(askedAgain, "a control: verified, and iCloud asked once more, with no answer yet")
        XCTAssertEqual(entries(phone, "iCloudAccountChanged").count, 1)
        answers.value = true
        _ = await verifying.value
        XCTAssertEqual(entries(phone, "iCloudAccountChanged").count, 1, "and only once")
    }

    /// While another account than the verified one is signed in, Home and the arming list say that, and not "Verify iCloud access",
    /// which would send everything to that account; signed out again, or never verified, today's words. Red: today's words in every case;
    /// then on Home while iOS calls the account temporarily unavailable, or can't say (1.17's review by Mythos, finding 2). The arming
    /// list has a line of its own on that, which stands in the place of the other account's: nothing uploads either way.
    func testHomeAndTheArmingListSayThatAnotherAccountIsSignedIn() async throws {
        let phone = try await Item265Rig.phone()
        func home(backupOn: Bool = true) -> String? {
            HomeView.iCloudPauseLine(backupOn: backupOn, verified: phone.enrollment.verified,
                                     newEventsBound: phone.enrollment.newEventsBindToVerifiedAccount, cloudUnavailable: false,
                                     anotherAccount: phone.engine.anotherAccountSignedIn)
        }
        await phone.cloud.refreshAccountState()
        XCTAssertNil(home(), "a control: the verified account")
        phone.cloud.accountIdentityForTesting = { "account-b" }
        let lease = await phone.cloud.acquireCloudLease()
        XCTAssertNil(lease, "a control: another account")
        XCTAssertEqual(home(), Self.otherAccountOnHome)
        XCTAssertTrue(Item265Rig.armCheck(phone).contains(Self.otherAccountInTheList), "\(Item265Rig.armCheck(phone))")
        XCTAssertFalse(Item265Rig.armCheck(phone).contains(ArmCheck.iCloudNotVerifiedLine), "one line for the two")
        for (what, state) in [("needs attention", CloudExfiltrator.AccountState.temporarilyUnavailable), ("can't be told", .error("x"))] {
            phone.cloud.accountStatusForTesting = state
            await phone.cloud.refreshAccountState()
            XCTAssertFalse(phone.cloud.accountState.isReady || phone.cloud.accountState.isDefinitiveAbsence, "a control: \(what)")
            XCTAssertEqual(home(), Self.otherAccountOnHome, what)
            XCTAssertEqual(home(backupOn: false), HomeView.iCloudOtherAccountBackupOffNotice, "\(what), backup off")
            let list = Item265Rig.armCheck(phone)
            XCTAssertTrue(list.contains(ArmCheck.iCloudUnavailableUnverifiedLine), "a guard, \(what): \(list)")
            XCTAssertFalse(list.contains(Self.otherAccountInTheList), "a guard, \(what): one line for the two")
        }
        phone.cloud.accountStatusForTesting = .noAccount
        await phone.cloud.refreshAccountState()
        XCTAssertEqual(home(), HomeView.iCloudPausedNotice, "a control: signed out since")
        XCTAssertNil(home(backupOn: false), "a control: signed out since, backup off")
        var never = ArmCheck.Input()
        (never.verified, never.newEventsBound) = (false, false)
        XCTAssertEqual(ArmCheck.lines(never).map(\.text).filter { $0 == ArmCheck.iCloudNotVerifiedLine }.count, 1,
                       "a control: never verified")
    }

    /// Where iCloud access was never verified, the arming list says so, and the greyed "Send a test alert" under it says the step alone (the first look at 1.18's
    /// pictures, 06). Settings has no list, and there the button says all of it, as before. With another account signed in nothing on that screen says "Verify", which
    /// would send every new event to that account: a guard. Red: the list's sentence twice in one box.
    func testUnderTheArmingListTheGreyedTestAlertSaysTheStepAlone() async throws {
        func firstArmingScreen(_ phone: Item265Phone) throws -> [String] {
            phone.engine.beginArming()
            defer { phone.engine.cancelArming() }
            return try shownOnScreen(ArmingView().environmentObject(phone.engine).environmentObject(phone.settings), in: CGSize(width: 402, height: 2_000)).shown
        }
        let step = "Verify iCloud access in Settings first."
        let never = try await Item265Rig.phone(enrollment: CloudEnrollment(file: FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem290-\(UUID().uuidString)/enrollment.json")))
        XCTAssertEqual(never.engine.testAlertAvailability, .greyed(ArmCheck.iCloudNotVerifiedLine), "a control: greyed, and why")
        let shown = try firstArmingScreen(never)
        XCTAssertEqual(shown.filter { $0 == ArmCheck.iCloudNotVerifiedLine }.count, 1, "the list's sentence, once: \(shown)")
        XCTAssertEqual(shown.filter { $0 == step }.count, 1, "the step, under the button: \(shown)")
        let inSettings = try shownOnScreen(TestAlertRow(engine: never.engine, showsCaption: true)).shown
        XCTAssertTrue(inSettings.contains(ArmCheck.iCloudNotVerifiedLine), "in Settings as before: \(inSettings)")
        XCTAssertFalse(inSettings.contains(step), "\(inSettings)")

        let other = try await Item265Rig.phone()
        other.cloud.accountIdentityForTesting = { "account-b" }
        let lease = await other.cloud.acquireCloudLease()
        XCTAssertNil(lease, "a control: another account")
        XCTAssertEqual(other.engine.testAlertAvailability, .greyed(Self.otherAccountInTheList), "a control: greyed, and why")
        let withAnother = try firstArmingScreen(other)
        XCTAssertTrue(withAnother.contains(Self.otherAccountInTheList), "a control: \(withAnother)")
        XCTAssertEqual(withAnother.filter { $0.localizedCaseInsensitiveContains("verify") }, [], "nobody is sent to verify the other account")
    }

    /// A test alert whose own lookup is the first to find another iCloud account says so in the list's words (number 24), as its button
    /// does once that is known. Never verified, the line that tells the owner to verify. Red: "Verify it in Settings", which sends
    /// everything to that other account.
    func testATestAlertThatFindsAnotherAccountSaysSo() async throws {
        let phone = try await Item265Rig.phone()
        XCTAssertFalse(phone.engine.anotherAccountSignedIn, "a control: not known before the test")
        phone.cloud.accountIdentityForTesting = { "account-b" }
        let found = await phone.cloud.sendTestAlert(id: UUID(), alertsWanted: { true }).outcome
        XCTAssertEqual(found, .notTried(Self.otherAccountInTheList))
        XCTAssertTrue(phone.engine.anotherAccountSignedIn, "a control: known since")
        let never = try await Item265Rig.phone(enrollment: CloudEnrollment(file: FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem290-\(UUID().uuidString)/enrollment.json")))
        let first = await never.cloud.sendTestAlert(id: UUID(), alertsWanted: { true }).outcome
        XCTAssertEqual(first, .notTried(ArmCheck.iCloudNotVerifiedLine), "a control: never verified")
    }

    /// What is new as the Event Log opens is reckoned from what the owner has seen, not from the visit before: a visit whose end was missed
    /// leaves no row that says "New" a second time (number 19; the look at part 2). Red: it did.
    func testAVisitWhoseEndWasMissedLeavesNothingNew() async throws {
        let phone = try await Item265Rig.phone()
        phone.store.markAllSeen()
        let at = Date()
        let event = Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .pending)
        phone.store.add(event)
        phone.store.markAllSeen(opening: true)
        XCTAssertTrue(phone.store.isNew(event), "a control: new in this visit")
        phone.store.markAllSeen(opening: true)   // the log opens again, its close never heard
        XCTAssertFalse(phone.store.isNew(event))
    }

    // MARK: - iCloud emptied (number 25)

    /// A phone with `count` records in iCloud, its launch over, and iCloud answering that it has none of them.
    private func phoneWhoseCopiesAreGone(_ count: Int) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone()
        await Item265Rig.launchReadIsOver(phone)
        for minute in 0..<count {
            let at = Date().addingTimeInterval(-60 * Double(minute + 1))
            let event = Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .synced)
            phone.enrollment.registerLocalEvent(event)
            phone.store.add(event)
        }
        phone.saves.answer = { _ in CKError(.networkFailure) }   // what goes up again is still on its way
        phone.engine.cloudAccountForTesting = "account-a"
        phone.engine.cloudPresenceForTesting = { _ in [] }
        return phone
    }

    /// iCloud's copies deleted, which can be the tampering itself: an entry says how many go up again, and stays when the next arm
    /// takes Home's line away; once for each time something is sent again. Red: one line on Home, gone at the next ARM.
    func testCopiesGoneFromICloudLeaveAnEntryThatOutlastsTheNextArm() async throws {
        checkTheKind("iCloudCopiesMissing.12", says: "12 of this iPhone's events were missing from iCloud and will upload again")
        checkTheKind("iCloudCopiesMissing.1", says: "1 of this iPhone's events was missing from iCloud and will upload again")
        for damaged in ["iCloudCopiesMissing.", "iCloudCopiesMissing.0", "iCloudCopiesMissing.-3", "iCloudCopiesMissing.012",
                        "iCloudCopiesMissing.1000001", "iCloudCopiesMissing"] {
            let record = CloudExfiltrator.makeStateRecord(
                Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .pending, stateChange: damaged),
                kind: damaged, deviceName: "iPhone Air")
            XCTAssertNil(CloudExfiltrator.stateEvent(from: record), "a control: \(damaged)")
        }
        let phone = try await phoneWhoseCopiesAreGone(12)
        let before = phone.store.newRecordCount
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(entries(phone, "iCloudCopiesMissing").map(\.stateChange), ["iCloudCopiesMissing.12"])
        XCTAssertEqual(phone.store.newRecordCount, before + 1, "Home counts it")
        XCTAssertNotNil(phone.engine.cloudResetNotice, "a control: Home's line")
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(entries(phone, "iCloudCopiesMissing").count, 1, "nothing sent again: none")
        phone.engine.beginArming()
        XCTAssertNil(phone.engine.cloudResetNotice, "a control: ARM takes Home's line")
        XCTAssertEqual(entries(phone, "iCloudCopiesMissing").count, 1)
        phone.engine.cancelArming()
    }

    /// iCloud's protected data reset, which cleared the copies: the same, with no number, since it grows as a log that waited for the
    /// unlock is read; none where nothing goes up again. Red: Home's line alone.
    func testAResetOfICloudsProtectedDataLeavesAnEntry() async throws {
        checkTheKind("iCloudDataReset", says: "iCloud's protected data was reset, which cleared the cloud copies. This iPhone's events "
                     + "will upload again.")
        for (count, expected) in [(0, 0), (3, 1)] {
            let phone = try await phoneWhoseCopiesAreGone(count)
            phone.cloud.noteEncryptedDataResetForTesting()
            phone.engine.handleEncryptedDataResetIfNeeded()
            XCTAssertEqual(entries(phone, "iCloudDataReset").count, expected, "\(count) records")
            phone.cloud.noteEncryptedDataResetForTesting()
            phone.engine.handleEncryptedDataResetIfNeeded()
            XCTAssertEqual(entries(phone, "iCloudDataReset").count, expected, "once")
        }
    }

    // MARK: - Alerts that iOS may show nowhere (number 30)

    /// Notifications allowed, and Lock Screen, Notification Center and Banners all off: iOS shows no alert of another device here, so
    /// Home and Settings' iCloud page say it, alone, for what else would hold an alert back no longer matters; with one of the three on,
    /// nothing. What iOS answers with all three off is owed a look on a phone. Red: "Allowed".
    func testAlertsThatIOSMayShowNowhereAreSaid() async throws {
        let line = "Lock Screen, Notification Center and Banners are all off for Malinois's notifications, so you may not see alerts from "
            + "your other devices here."
        typealias Setting = UNNotificationSetting
        let cases: [(lock: Setting, center: Setting, banner: Setting, nowhere: Bool)] = [
            (.disabled, .disabled, .disabled, true), (.enabled, .disabled, .disabled, false), (.disabled, .enabled, .disabled, false),
            (.disabled, .disabled, .enabled, false), (.notSupported, .disabled, .disabled, true),
            (.notSupported, .notSupported, .notSupported, false),
        ]
        for one in cases {
            XCTAssertEqual(MonitoringEngine.shownNowhere(lockScreen: one.lock, notificationCenter: one.center, banner: one.banner),
                           one.nowhere, "\(one)")
        }
        var facts = MonitoringEngine.NotificationFacts(timeSensitiveOff: true, soundsOff: true)
        facts.shownNowhere = true
        let phone = try await Item265Rig.phone()
        await Item265Rig.launchReadIsOver(phone)
        phone.engine.setNotificationFactsForTesting(facts)
        XCTAssertEqual(phone.engine.notificationNotice, line, "Home's line")
        var settings = SettingsFacts()
        settings.notifications = facts
        settings.otherDeviceSeen = true
        XCTAssertEqual(settings.iCloudFaults.map(\.sentence), [line + " You can change this under iOS Settings → Apps → Malinois."])
        XCTAssertEqual(settings.iCloudRow, SettingsFacts.Row(words: "Alerts may be missed", warns: true), "in amber")
        facts.authDenied = true
        phone.engine.setNotificationFactsForTesting(facts)
        XCTAssertNotEqual(phone.engine.notificationNotice, line, "a control: refused, which says it already")
    }

    /// Beside a sentence saying that an alert may be missed, "Allowed" is not green: it warns where another device has been seen, and is
    /// plain where there is only this iPhone, as the sentence is (the owner's rule: a row looks good only where all behind it works; the
    /// look at part 2). Red: green in each case.
    func testAllowedIsGreenOnlyWhereTheAlertsCanBeSeen() async throws {
        let good = SettingsView.notificationsAllowedInGreen
        var nowhere = MonitoringEngine.NotificationFacts()
        nowhere.shownNowhere = true
        let soundsOff = MonitoringEngine.NotificationFacts(soundsOff: true)
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        defer { EventStore.rootOverrideForTesting = root }
        let cases = [(MonitoringEngine.NotificationFacts(), true, true, false), (nowhere, true, false, true), (nowhere, false, false, false),
                     (soundsOff, true, false, true)]
        for (number, (facts, other, green, warns)) in cases.enumerated() {
            EventStore.rootOverrideForTesting = root.appendingPathComponent("case-\(number)", isDirectory: true)   // a log of its own
            let phone = try await Item265Rig.phone()
            await Item265Rig.launchReadIsOver(phone)
            if other {
                phone.store.mergeFromCloud([Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .synced,
                                                  sourceDevice: "iPad")])
            }
            await phone.engine.refreshNotificationHealth()
            CloudEnrollment.sharedForTesting = phone.enrollment   // Settings reads the shared one: verified, or the page warns of that
            let settings = try SettingsVisits(phone)
            let open = try await settings.open()
            phone.engine.setNotificationFactsForTesting(facts)
            let shown = await Item265Rig.waitUntil(timeout: 5) {
                open.shown.contains(SettingsView.notificationsAllowed) && open.shown.contains(good) == green
            }
            XCTAssertTrue(shown, "nowhere \(facts.shownNowhere), another device \(other): \(open.shown)")
            XCTAssertEqual(open.shown.contains(SettingsView.warningReport(true)), warns, "in amber: \(open.shown)")
            settings.end()
        }
    }

    // MARK: - Sentences in Settings (numbers 10 and 35; W2, W3, W5 and W6)

    /// The Tripwires page says that Vision needs light, while Vision is on, and the Capture page that photos make no sound, except where
    /// iOS always plays it. Red: neither was said.
    func testSettingsSaysThatVisionNeedsLightAndThatPhotosMakeNoSound() throws {
        let light = "Vision needs light. In the dark, or with the lens covered, it may not see anyone."
        let silent = "Photos are taken without iOS's shutter sound. In some countries iOS always plays it."
        let on = try settingsShownOnScreen(.tripwires) { $0.enabledSensors = [.touch, .motion, .camera, .vision] }
        XCTAssertTrue(on.contains(light), "\(on)")
        let off = try settingsShownOnScreen(.tripwires) { $0.enabledSensors = [.touch, .motion, .camera] }
        XCTAssertFalse(off.contains(light), "a control: Vision is off")
        let capture = try settingsShownOnScreen(.capture)
        XCTAssertTrue(capture.contains(silent), "\(capture)")
    }

    /// Until this iPhone is verified for iCloud, Settings' iCloud page says what verifying is for, right above its button (A16, full-46; the
    /// owner, 2026-12-22). Red: it sent someone who is in Settings to Settings.
    func testTheICloudPageSaysWhatVerifyingIsFor() throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("never-verified/state.json")
        CloudEnrollment.sharedForTesting = CloudEnrollment(file: file, authenticate: { _ in false })
        let shown = try settingsShownOnScreen(.iCloud)
        XCTAssertTrue(shown.contains("Verify iCloud access before anything can upload. Monitoring works without it."), "\(shown)")
        XCTAssertTrue(shown.contains(SettingsView.verifyAction), "a control: the button \(shown)")
        XCTAssertFalse(shown.contains { $0.hasPrefix("Verify this installation in Settings") }, "\(shown)")
    }

    /// Four captions say what they left out (the owner, 2026-12-22: "8 approved"): that uploads go over mobile data too, and how much
    /// (W2, full-94); that a clean-up can take the last copy (W3, full-98); that Stealth's photo can light up (W5, full-33); and that a
    /// lifted phone's clip goes on with its camera (W6, look-2). The rest of each stands. Red: none said so.
    func testFourCaptionsSayWhatTheyLeftOut() {
        XCTAssertTrue(SettingsView.backupCaption.hasPrefix("Uploads this iPhone's events, photos and clips to your private iCloud, over "
            + "mobile data and roaming too: up to about 1 GB for each armed session. Off: nothing new uploads"), SettingsView.backupCaption)
        XCTAssertEqual(SettingsView.purgeMessage, "Event facts, thumbnails, and arm/disarm records are kept. This covers the photos and "
            + "clips of all your devices. Events newer than 30 days are protected. A photo or clip that is no longer on the iPhone that "
            + "recorded it will be gone for good. This cannot be undone.")
        XCTAssertEqual(CameraChoice.auto.pickerCaption, "Rear while the phone lies face down, front in every other position, decided at "
            + "each event. If the phone is lifted during a clip, the clip goes on with the same camera, so it can show the floor. Both "
            + "uses the front and rear cameras at once, so the screen side is photographed too.")
    }

    // MARK: - Storage while armed (number 33)

    /// Storage that runs under 1 GB during an armed session leaves one entry, for clips of Malinois's own can fill the phone and then
    /// nothing more is saved; not where the arming list said it at the ARM tap. It stays on this iPhone, as our privacy file says of
    /// free storage: never uploaded, counted nowhere as waiting for iCloud, "Local only" in grey, and not explained with an iCloud
    /// backup that was off. Red: storage was read once, at the ARM tap.
    func testStorageRunningOutWhileArmedLeavesOneEntryThatStaysHere() async throws {
        let kind = "storageLow", gigabyte: Int64 = 1_000_000_000
        let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 0 }
        var free = 3 * gigabyte
        phone.engine.freeStorageForTesting = { free }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed")
        phone.engine.runArmedCheck()
        XCTAssertEqual(entries(phone, kind).count, 0, "a control: 3 GB")
        free = gigabyte - 1
        phone.engine.runArmedCheck()
        phone.engine.runArmedCheck()
        let entry = try XCTUnwrap(entries(phone, kind).first)
        XCTAssertEqual(entries(phone, kind).count, 1, "once an armed session")
        XCTAssertEqual(entry.sensorSummary, "Less than 1 GB of storage left while armed: if it fills up, new events, photos and clips "
                       + "can't be saved")
        XCTAssertNil(EventRow.summaryLineLimit(for: entry))
        XCTAssertNotEqual(EventRow.placeholderIcon(for: kind), EventRow.placeholderIcon(for: "aKindNoBuildKnows"))
        try? await Task.sleep(for: .milliseconds(300))
        phone.engine.disarm()
        await Item265Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive }
        XCTAssertFalse(phone.saves.attempts.joined().contains { $0.hasSuffix(entry.id.uuidString) }, "never uploaded")
        let kept = try XCTUnwrap(Item265Rig.logged(phone, entry))
        XCTAssertNotEqual(kept.cloudSyncState, .synced)
        XCTAssertEqual(EventStore.unsyncedCount(in: [kept]), 0, "nor waiting")
        let summary = EventLogView.syncSummary(events: [kept], enrollment: phone.enrollment)
        XCTAssertEqual([summary.heldCount, summary.retryableCount], [0, 0])
        let row = try shownOnScreen(EventRow(event: kept)).shown
        XCTAssertTrue(row.contains("Local only") && row.contains(CloudSyncState.BadgeTint.grey.reported), "\(row)")
        let screen = try shownOnScreen(NavigationStack { EventDetailView(event: kept) }
            .environmentObject(phone.store).environmentObject(phone.engine).environmentObject(phone.cloud)
            .environmentObject(phone.settings)).shown
        XCTAssertTrue(screen.contains("Local only"), "\(screen)")
        XCTAssertNil(phone.enrollment.uploadHoldReason(for: kept), "no other reason is given")

        let again = await Item265Rig.arm(phone)
        XCTAssertTrue(again, "armed again")
        phone.engine.runArmedCheck()
        XCTAssertEqual(entries(phone, kind).count, 1, "a control: the arming list said it at this ARM tap")
        phone.engine.disarm()
    }

    /// Nor does the entry's own screen offer to share it, where any other's does (the look at part 2, 2). Red: Share.
    func testTheStorageEntrysOwnScreenOffersNoShare() async throws {
        let phone = try await Item265Rig.phone()
        for (kind, offered) in [("motionStalled", true), (Event.storageLowKind, false)] {
            let at = Date()
            let entry = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .localOnly, stateChange: kind)
            phone.store.add(entry)
            let recorder = OnScreenRecorder()
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
            window.rootViewController = UIHostingController(rootView: NavigationStack { EventDetailView(event: entry) }
                .environmentObject(phone.store).environmentObject(phone.engine).environmentObject(phone.cloud)
                .environmentObject(phone.settings)
                .environment(\.onScreenRecorder, recorder))
            window.isHidden = false
            let laidOut = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains("iCloud copy") }
            XCTAssertTrue(laidOut, "a control: the screen")
            let share = await Item265Rig.waitUntil(timeout: 2) { recorder.actions["Share evidence"] != nil }
            XCTAssertEqual(share, offered, kind)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    // MARK: - Settings that were reset (number 32)

    /// Settings that could not be read are reset, and Home and the arming list say so until the owner has been in Settings, which is
    /// behind the PIN: not for one start only, which can be one nobody saw, a silent push's. Red: the next start said nothing, and
    /// this one went on saying it after the owner had looked.
    func testASettingsResetIsSaidUntilTheOwnerHasBeenInSettings() async throws {
        let key = "com.malinois.settings", unseen = "com.malinois.recovery.settingsResetUnseen"
        let saved = UserDefaults.standard.data(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix(key + ".corrupt-") }
                .forEach { UserDefaults.standard.removeObject(forKey: $0) }
            UserDefaults.standard.removeObject(forKey: AppSettings.backupOffByResetKey)
        }
        UserDefaults.standard.set(Data("damaged".utf8), forKey: key)
        let settings = AppSettings.load()
        XCTAssertTrue(AppSettings.loadWasReset, "a control: reset")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: unseen), "saved: the next start says it too")
        _ = AppSettings.load()
        XCTAssertTrue(AppSettings.loadWasReset, "the next start, whose settings read well")

        let phone = try await Item265Rig.phone(settings: settings)
        phone.engine.settingsWereResetForTesting = nil
        XCTAssertTrue(Item265Rig.armCheck(phone).contains(HomeView.settingsResetNotice), "\(Item265Rig.armCheck(phone))")
        func home() throws -> [String] {
            try shownOnScreen(HomeView().environmentObject(phone.engine).environmentObject(phone.settings)
                .environmentObject(phone.cloud).environmentObject(phone.store)
                .environmentObject(CameraController())).shown
        }
        XCTAssertTrue(try home().contains(HomeView.settingsResetNotice), "a control: Home says it")
        phone.engine.settingsOpened()
        XCTAssertTrue(AppSettings.loadWasReset, "a control: Settings is open")
        phone.engine.settingsClosed()
        XCTAssertFalse(AppSettings.loadWasReset, "the owner has been there")
        XCTAssertFalse(Item265Rig.armCheck(phone).contains(HomeView.settingsResetNotice))
        XCTAssertFalse(try home().contains(HomeView.settingsResetNotice), "Home no longer does")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: unseen), "nor at the next start")
    }

    /// Backup that a settings reset switched off, not the owner, is in amber in Settings as on Home, with no new words: the row says
    /// "Backup off", and the page has the triangle beside its switch (1.17's review by Mythos, finding 6; full-215). Backup that the owner
    /// switched off is plain on both. Red: plain either way.
    func testBackupThatAResetSwitchedOffWarnsInSettings() async throws {
        defer { UserDefaults.standard.removeObject(forKey: AppSettings.backupOffByResetKey) }
        // An earlier test's Settings may only now be closing, which saves its own settings, backup on, and so takes the note away.
        try await Task.sleep(for: .milliseconds(300))
        _ = try shownOnScreen(Text("another screen"))
        for reset in [true, false] {
            func off(_ settings: AppSettings) {
                settings.notifyOtherDevices = false   // so that nothing else is in amber
                settings.cloudBackup = false
                UserDefaults.standard.set(reset, forKey: AppSettings.backupOffByResetKey)
            }
            let page = try settingsShownOnScreen(.iCloud, off)
            XCTAssertEqual(AppSettings.backupOffByReset, reset, "a control")
            XCTAssertEqual(page.contains(SettingsView.warningReport(true)), reset, "the page, a reset \(reset): \(page)")
            let phone = try await Item265Rig.phone(configure: off)
            let overview = try shownOnScreen(SettingsView().environmentObject(phone.settings).environmentObject(phone.cloud)
                .environmentObject(phone.engine).environmentObject(phone.store)
                .environmentObject(CameraController()), in: CGSize(width: 402, height: 12_000)).shown
            XCTAssertTrue(overview.contains(SettingsView.rowReport("iCloud", .init(words: "Backup off", warns: reset))),
                          "the row, a reset \(reset): \(overview)")
        }
    }

    // MARK: - A log from a backup (number 31)

    /// A restore from a backup puts an earlier log in place of the one that was there, which can hide what happened since: one entry
    /// says so, with the time of the newest record, and Home counts it. Known by the account bindings' file, which the iPhone's backup
    /// leaves out, gone where an earlier start had kept one. Not at the next start; not on a new install; and not after an update from a
    /// version that did not note it. Red: Malinois knew, and kept quiet.
    func testALogFromABackupSaysWhatMayBeMissing() async throws {
        checkTheKind("restoredFromBackup.1000000000", says: "This event log may come from a backup: events recorded after "
                     + Date(timeIntervalSince1970: 1_000_000_000).formatted(date: .abbreviated, time: .shortened) + " may be missing")
        let kept = "com.malinois.recovery.bindingsFileKept"
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        func start(_ file: String) async throws -> Item265Phone {
            let enrollment = CloudEnrollment(file: folder.appendingPathComponent(file).appendingPathComponent("state.json"),
                                             authenticate: { _ in true })
            return try await Item265Rig.phone(enrollment: enrollment, store: EventStore())
        }
        UserDefaults.standard.set(true, forKey: kept)
        let first = try await start("first")
        XCTAssertEqual(entries(first, "restoredFromBackup").count, 0, "a control: nothing in the log")
        let newest = Date().addingTimeInterval(-7_200)
        for at in [newest.addingTimeInterval(-3_600), newest] {
            first.store.add(Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .pending))
        }
        first.store.drainIOForTesting()

        UserDefaults.standard.removeObject(forKey: kept)
        let updated = try await start("updated")
        XCTAssertEqual(entries(updated, "restoredFromBackup").count, 0, "a control: a version before 1.17 noted nothing")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: kept), "noted from now on, in what the backup keeps")
        updated.store.drainIOForTesting()

        let before = updated.store.newRecordCount
        let restored = try await start("restored")
        XCTAssertEqual(entries(restored, "restoredFromBackup").map(\.stateChange),
                       ["restoredFromBackup.\(Int(newest.timeIntervalSince1970.rounded(.down)))"])
        XCTAssertEqual(restored.store.newRecordCount, before + 1, "Home counts it")
        restored.store.drainIOForTesting()
        let next = try await start("restored")
        XCTAssertEqual(entries(next, "restoredFromBackup").count, 1, "a control: once")
    }

    // MARK: - Backup off, and iCloud not working (number 26)

    /// With iCloud backup off this iPhone still gets the other devices' alerts through its account, so Home says when that account
    /// can't be used, in the row's own words: only with the alerts on and another device seen, and not while a verified iPhone only
    /// waits for iCloud. Red: "Backup is off" was all it said, and no alert would come.
    func testWithBackupOffHomeSaysWhatKeepsTheOtherDevicesAlertsAway() async throws {
        typealias State = CloudExfiltrator.AccountState
        func row(_ account: State, verified: Bool = false, stands: Bool = true, alertsOn: Bool = true, other: Bool = true) -> String? {
            HomeView.iCloudRowWithBackupOff(account, verified: verified, grantStands: stands, alertsOn: alertsOn, otherDeviceSeen: other)
        }
        XCTAssertEqual(row(.noAccount), "iCloud off or signed out")
        XCTAssertEqual(row(.restricted), "iCloud restricted")
        XCTAssertEqual(row(.temporarilyUnavailable), "iCloud needs attention - check iCloud in iOS Settings")
        XCTAssertEqual(row(.error("")), "iCloud error - check iCloud in iOS Settings")
        XCTAssertEqual(row(.available, stands: false), "iCloud verification needed", "never verified, or another account")
        XCTAssertNil(row(.available, verified: true, stands: true), "a control: nothing is wrong")
        XCTAssertNil(row(.available), "a control: verified before, and offline")
        XCTAssertNil(row(.unknown), "a control: still asking")
        XCTAssertNil(row(.noAccount, alertsOn: false), "a control: the alerts are off")
        XCTAssertNil(row(.noAccount, other: false), "a control: no other device to hear from")

        let phone = try await Item265Rig.phone { $0.cloudBackup = false }
        await Item265Rig.launchReadIsOver(phone)
        phone.cloud.accountStatusForTesting = .noAccount
        await phone.cloud.refreshAccountState()
        phone.store.mergeFromCloud([Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .synced,
                                          sourceDevice: "iPad")])
        await phone.engine.refreshNotificationHealth()
        XCTAssertTrue(phone.engine.otherDeviceKnown, "a control: another device seen")
        let home = try shownOnScreen(HomeView().environmentObject(phone.engine).environmentObject(phone.settings)
            .environmentObject(phone.cloud).environmentObject(phone.store)
            .environmentObject(CameraController())).shown
        XCTAssertTrue(home.contains(MonitoringEngine.backupOffNotice), "a control: \(home)")
        XCTAssertTrue(home.contains("iCloud off or signed out"), "\(home)")
    }
}
