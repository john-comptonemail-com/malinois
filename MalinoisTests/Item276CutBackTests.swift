//
//  Item276CutBackTests.swift
//  MalinoisTests
//
//  BACKLOG item 276's feature 1, cut back (docs/design/home-icloud-pulls.md, the owner's ruling (b) of 2026-12-13):
//  Home's iCloud row follows iOS alone, "temporarily unavailable" a display state; error 36 names no refusal and asks
//  iOS again; a test alert that meets it says Q2's words (Q8 A); which pulls put up the orange line, stops, depth, the
//  verification lost, the Event Log's reads; the empty Event Log's words (Q7); the sweep's last line; the Apple Watch's
//  thrown error 36. No request is stopped here. Through the engine and the cloud object, iCloud's answers stood in.
//  Written before the change, red at that commit (against compile-only stubs that keep today's behavior), except the
//  coverage tests named in the red commit, which pass there and guard a rule the change must not break.
//

import CloudKit
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item276CutBackTests: XCTestCase {

    private static let attention = "iCloud needs attention - check iCloud in iOS Settings"
    private static let unreadWords = "Your event log in iCloud hasn't been read yet. Pull down to try again."
    private static let todaysEmptyWords = "No tamper events have been recorded."
    private static let checkingWords = "Checking iCloud for new events…"
    /// Where iCloud can't be read at all (1.17's full review, astra-117-2; the developer, 2026-12-24).
    private static let outOfReachWords = "Malinois can't read your event log in iCloud right now. Check iCloud in Settings."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276Cut")
    }

    override func tearDown() {
        CloudExfiltrator.deadlineScaleForTesting = 1
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Part 2: the row follows iOS alone

    /// A lookup that names the account no longer turns a row that is not "available" green. Red: it did.
    func testALookupNamingTheAccountNoLongerTurnsTheRowGreen() async throws {
        let p = try await settledPhone()
        p.cloud.accountStatusForTesting = .error("could not determine")
        await p.cloud.refreshAccountState()
        _ = await p.cloud.acquireCloudLease()
        XCTAssertEqual(p.cloud.accountState, .error("could not determine"))
    }

    /// The naming lookup asks iOS again, and that check notes nothing for the upload sweep. Red: no check.
    func testANamingLookupAsksIOSAgainAndNotesNothingForTheSweep() async throws {
        let p = try await settledPhone()
        let answers = StatusAnswers(at: .couldNotDetermine)
        use(answers, on: p)
        await p.cloud.refreshAccountState()
        p.cloud.clearTransientFailure()
        let asked = answers.asked
        _ = await p.cloud.acquireCloudLease()
        try await waitUntil("iOS asked again") { answers.asked > asked }
        XCTAssertNil(p.cloud.lastTransientFailure, "nothing noted for the sweep")
    }

    /// While the row is not ready, a naming lookup does not join a check whose answer can no longer apply: a fresh one
    /// starts while the first still waits (M3). Red: no fresh check.
    func testANamingLookupStartsAFreshCheckWhileAnInapplicableOneWaits() async throws {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        _ = await cloud.userRecordName()
        let answers = StatusAnswers(at: nil)
        cloud.accountStatusAnswerForTesting = { try await answers.answer() }
        let first = Task { await cloud.refreshAccountState() }
        try await waitUntil("the first check waits") { answers.holding == 1 }
        cloud.accountIdentityForTesting = { "account-b" }
        _ = await cloud.userRecordName()   // another account named: the first check's answer no longer applies
        try await waitUntil("a fresh check while the first waits") { answers.holding == 2 }
        answers.release(first: true, with: .available)
        answers.release(first: true, with: .available)
        await first.value
    }

    /// iOS's "temporarily unavailable" is a state of its own, shown in Q2's approved words. Red: an error.
    func testTemporarilyUnavailableIsAStateOfItsOwnInQ2sWords() async throws {
        let p = try await settledPhone()
        use(StatusAnswers(at: .temporarilyUnavailable), on: p)
        await p.cloud.refreshAccountState()
        XCTAssertEqual(p.cloud.accountState, .temporarilyUnavailable)
        XCTAssertEqual(p.cloud.accountState.displayName, Self.attention)
        XCTAssertFalse(p.cloud.accountState.isReady)
        XCTAssertTrue(p.cloud.accountState.canAttempt, "requests go on")
    }

    /// iOS's status check that throws error 36 shows the same state. Red: an error.
    func testAThrownStatusErrorThirtySixShowsAttention() async throws {
        let p = try await settledPhone()
        p.cloud.accountStatusForTesting = nil
        p.cloud.accountStatusAnswerForTesting = { throw CKError(.accountTemporarilyUnavailable) }
        await p.cloud.refreshAccountState()
        XCTAssertEqual(p.cloud.accountState, .temporarilyUnavailable)
    }

    /// Error 36 on an upload's record names no refusal and leaves an earlier full iCloud's reason as it was (s4). Red:
    /// "iCloud refused an evidence upload", the full iCloud's reason replaced.
    func testErrorThirtySixOnAnUploadsSaveNamesNoRefusal() async throws {
        for earlierFull in [false, true] {
            let p = try await settledPhone()
            if earlierFull { p.engine.cloudCoordinator.noteRefusal(quota: true) }
            p.saves.answer = { _ in CKError(.accountTemporarilyUnavailable) }
            let event = try Item265Rig.evidence(p)
            await p.engine.exfiltrate(event)
            XCTAssertEqual(p.engine.cloudPushRefused, earlierFull, "earlier full \(earlierFull)")
            XCTAssertEqual(p.engine.cloudCoordinator.cloudPushRefusedForQuota, earlierFull, "earlier full \(earlierFull)")
            XCTAssertNotEqual(Item265Rig.logged(p, event)?.cloudSyncState, .synced, "it waits for a later sweep")
        }
    }

    /// Error 36 on an upload's own lookup names no refusal either (s4). Red: Home said an upload was refused.
    func testErrorThirtySixOnAnUploadsLookupNamesNoRefusal() async throws {
        let p = try await settledPhone()
        p.cloud.accountIdentityForTesting = { throw CKError(.accountTemporarilyUnavailable) }
        await p.engine.exfiltrate(try Item265Rig.evidence(p))
        XCTAssertFalse(p.engine.cloudPushRefused)
    }

    /// A real refusal is still named (s4's control). Coverage.
    func testARealRefusalIsStillNamed() async throws {
        let p = try await settledPhone()
        p.saves.answer = { _ in CKError(.permissionFailure) }
        await p.engine.exfiltrate(try Item265Rig.evidence(p))
        XCTAssertTrue(p.engine.cloudPushRefused)
    }

    /// Error 36 on an upload asks iOS again, and that check notes nothing for the sweep (s5). Red: no check.
    func testErrorThirtySixAsksIOSAgainAndNotesNothingForTheSweep() async throws {
        let p = try await settledPhone()
        let answers = StatusAnswers(at: .temporarilyUnavailable)
        use(answers, on: p)
        p.saves.answer = { _ in CKError(.accountTemporarilyUnavailable) }
        await p.engine.exfiltrate(try Item265Rig.evidence(p))
        try await waitUntil("iOS asked") { answers.asked > 0 }
        try await waitUntil("the state applied") { p.cloud.accountState == .temporarilyUnavailable }
        XCTAssertNil(p.cloud.lastTransientFailure, "nothing noted for the sweep")
    }

    /// The new state shows the arming list's line but does not grey the test alert: its own lookup decides (s6).
    /// Coverage.
    func testTheNewStateDoesNotGreyTheTestAlert() async throws {
        let p = try await settledPhone()
        use(StatusAnswers(at: .temporarilyUnavailable), on: p)
        await p.cloud.refreshAccountState()
        let input = p.engine.armCheckInput
        XCTAssertTrue(input.accountUnavailable, "the arming list's line")
        XCTAssertNil(TestAlert.iCloudReason(input), "the test tries iCloud")
    }

    /// A test alert whose iCloud part meets error 36, at any of its steps, says Q2's words (Q8 A); a real refusal still
    /// says it was refused. Red: refused, or the setup failed, or its own alert failed.
    func testATestAlertMeetingErrorThirtySixSaysQ2sWords() async throws {
        let paused = CKError(.accountTemporarilyUnavailable)
        let steps: [(String, (Item265Phone) -> Void)] = [
            ("lookup", { $0.cloud.accountIdentityForTesting = { throw paused } }),
            ("listing", { $0.cloud.existingSubscriptionsForTesting = { throw paused } }),
            ("setup", { p in
                p.cloud.subscriptionSaveForTesting = nil
                p.cloud.subscriptionSaveSubmitForTesting = { $0.modifySubscriptionsResultBlock?(.failure(paused)) }
            }),
            ("own alert", { p in
                p.cloud.subscriptionSaveForTesting = nil
                p.cloud.subscriptionSaveSubmitForTesting = { operation in
                    guard let saving = operation.subscriptionsToSave?.first else { return }
                    if saving.subscriptionID == CloudExfiltrator.testSubscriptionID {
                        operation.modifySubscriptionsResultBlock?(.failure(paused))
                    } else {
                        operation.perSubscriptionSaveBlock?(saving.subscriptionID, .success(saving))
                        operation.modifySubscriptionsResultBlock?(.success(()))
                    }
                }
            }),
            ("record", { $0.cloud.testRecordSaveForTesting = { _ in throw paused } }),
        ]
        for (step, meet) in steps {
            let p = try await settledPhone()
            meet(p)
            let answer = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true })
            XCTAssertEqual(answer.outcome, .notTried(Self.attention), step)
        }
        let control = try await settledPhone()
        control.cloud.testRecordSaveForTesting = { _ in throw CKError(.permissionFailure) }
        let refused = await control.cloud.sendTestAlert(id: UUID(), alertsWanted: { true })
        XCTAssertEqual(refused.outcome, .refused, "a real refusal, a control")
    }

    /// The Event Log's banner asks the owner to sign in only with no account. Red: whenever iCloud was not ready.
    func testTheEventLogAsksToSignInOnlyWithNoAccount() {
        XCTAssertEqual(EventLogView.bannerCaption(account: .noAccount, sweepWaiting: false)?.contains("sign in to iCloud"),
                       true, "no account: a control")
        for state in [CloudExfiltrator.AccountState.restricted, .temporarilyUnavailable, .unknown, .error("x")] {
            XCTAssertNil(EventLogView.bannerCaption(account: state, sweepWaiting: false), "\(state)")
        }
    }

    /// The Apple Watch reads a status check that throws error 36 as an account that needs attention; any other error
    /// stays unknown (end-look finding -15). Red: unknown.
    func testTheWatchReadsAThrownStatusErrorThirtySixAsNeedingAttention() {
        XCTAssertEqual(WatchCloudCheck.account(statusError: CKError(.accountTemporarilyUnavailable)), .needsAttention)
        XCTAssertEqual(WatchCloudCheck.account(statusError: CKError(.networkFailure)), .unknown, "a control")
    }

    // MARK: - Part 3: the orange line

    /// The launch's and an alert's failures put up nothing. Red: the line.
    func testTheLaunchAndAnAlertsFailuresSayNothing() async throws {
        let rig = makeRig()
        rig.engine.cloudFetchForTesting = { _ in ([], false) }
        rig.engine.simulateConnectivityForTesting(online: true)
        rig.engine.letTheStartsStepGoForTesting()
        try await waitUntil("the launch's pull") { rig.engine.launchPullsEndedForTesting > 0 }
        _ = await rig.engine.handleRemotePush()
        XCTAssertNil(rig.engine.lastCloudPull)
        XCTAssertFalse(try home(rig).contains(CloudPullOutcome.homeIncomplete))
    }

    /// The Event Log's, Home's and Verify's failures put it up. Coverage.
    func testTheEventLogsHomesAndVerifysFailuresPutUpTheLine() async throws {
        for asker in ["log", "home", "verify"] {
            let rig = makeRig()
            try await launchFinished(rig)
            rig.engine.cloudFetchForTesting = { _ in ([], false) }
            switch asker {
            case "log": await rig.engine.eventLogPullDown()
            case "home": await rig.engine.pullForHome()
            default: await rig.engine.cloudAccessVerified()
            }
            XCTAssertEqual(rig.engine.lastCloudPull?.complete, false, asker)
        }
    }

    /// The Event Log's opening pull, cut short as it closes, shows nothing (the 17 Pro's case). Red: the line.
    func testTheEventLogsOpeningPullCutShortShowsNothing() async throws {
        let rig = makeRig()
        try await launchFinished(rig)
        let gate = PullGate()
        defer { gate.letGo() }
        rig.engine.cloudFetchForTesting = { _ in
            await gate.wait()
            return ([], false)
        }
        let opening = Task { await rig.engine.eventLogOpened() }
        try await waitUntil("the opening pull waits") { gate.waiting }
        opening.cancel()
        gate.letGo()
        await opening.value
        XCTAssertEqual(rig.engine.lastCloudPull, CloudPullOutcome(complete: true, unreadable: 0), "nothing changed")
    }

    /// A query that failed for real before the Event Log closed still says so. Coverage.
    func testARealFailureBeforeTheCloseIsStillSaid() async throws {
        let p = try await settledPhone()
        let seen = Asked()
        p.cloud.readSubmitForTesting = { operation in
            guard let query = operation as? CKQueryOperation else { return }
            seen.add(1)
            if seen.limits.count == 1 { query.queryResultBlock?(.failure(CKError(.networkFailure))) }
        }
        let opening = Task { await p.engine.eventLogOpened() }
        try await waitUntil("the second query") { seen.limits.count == 2 }
        opening.cancel()
        await opening.value
        try await waitUntil("the failure said") { p.engine.lastCloudPull?.complete == false }
    }

    /// The Event Log closing while its pull's lookup waits, the lookup then failing: a stop. Red: the line.
    func testACloseDuringThePullsLookupShowsNothing() async throws {
        let p = try await settledPhone()
        let gate = PullGate(), lookups = Asked()
        defer { gate.letGo() }
        p.cloud.accountIdentityForTesting = {
            lookups.add(1)
            if lookups.limits.count == 1 { return "account-a" }   // the sweep's
            await gate.wait()
            throw CKError(.networkFailure)
        }
        let opening = Task { await p.engine.eventLogOpened() }
        try await waitUntil("the pull's lookup waits") { gate.waiting }
        opening.cancel()
        gate.letGo()
        await opening.value
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNotEqual(p.engine.lastCloudPull?.complete, false, "nothing said")
    }

    /// One record's error 36 in a page that otherwise ends well is a stop: nothing shown. Red: the line.
    func testOneRecordsErrorThirtySixIsAStop() async throws {
        let p = try await settledPhone()
        p.cloud.readSubmitForTesting = { ($0 as? CKQueryOperation)?.queryResultBlock?(.success(nil)) }
        await p.engine.eventLogPullDown()   // a read that ran to the end first, so the stop has something to leave
        let before = p.engine.lastCloudPull
        XCTAssertEqual(before?.complete, true, "a control")
        p.cloud.readSubmitForTesting = { operation in
            guard let query = operation as? CKQueryOperation else { return }
            query.recordMatchedBlock?(CKRecord.ID(recordName: "one"), .failure(CKError(.accountTemporarilyUnavailable)))
            query.queryResultBlock?(.success(nil))
        }
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull, before)
    }

    /// An unfinished outcome is cleared only by a pull that asked as far. Red: a push's hundred cleared six hundred.
    func testADeepFailureIsClearedOnlyByAPullAsDeep() async throws {
        let rig = makeRig()
        try await launchFinished(rig)
        rig.engine.cloudFetchForTesting = { _ in ([], false) }
        await rig.engine.eventLogPullDown()
        rig.engine.cloudFetchForTesting = { _ in ([], true) }
        await rig.engine.pullForHome()
        _ = await rig.engine.handleRemotePush()
        XCTAssertEqual(rig.engine.lastCloudPull?.complete, false, "a hundred does not clear six hundred")
        await rig.engine.eventLogPullDown()
        XCTAssertEqual(rig.engine.lastCloudPull?.complete, true, "six hundred does")
    }

    /// Losing the verification clears the line and its count. Red: they stayed.
    func testLosingTheVerificationClearsTheLineAndTheCount() async throws {
        let p = try await settledPhone()
        p.engine.requiresCloudLeaseForTesting = true
        p.engine.cloudFetchForTesting = { _ in ([], false) }
        p.engine.cloudUnreadableForTesting = 2
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 2), "a control")
        p.cloud.accountStatusForTesting = .noAccount
        await p.cloud.refreshAccountState()
        XCTAssertFalse(p.enrollment.verified)
        XCTAssertNil(p.engine.lastCloudPull)
    }

    /// Offline, a pull-down reads nothing and says nothing (s7). Red: it read six hundred and put up the line.
    func testAnOfflinePullDownReadsNothingAndSaysNothing() async throws {
        let rig = makeRig()
        try await launchFinished(rig)
        rig.engine.simulateConnectivityForTesting(online: false)
        let asked = Asked()
        rig.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            return ([], false)
        }
        await rig.engine.eventLogPullDown()
        XCTAssertEqual(asked.limits, [])
        XCTAssertEqual(rig.engine.lastCloudPull, CloudPullOutcome(complete: true, unreadable: 0))
    }

    /// Offline, the opening read reads nothing (s7). Red: it read.
    func testTheOpeningReadOfflineReadsNothing() async throws {
        let rig = makeRig()
        try await launchFinished(rig)
        rig.engine.simulateConnectivityForTesting(online: false)
        let asked = Asked()
        rig.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            return ([], false)
        }
        await rig.engine.eventLogOpened()
        XCTAssertEqual(asked.limits, [])
    }

    /// A pull-down while the opening read runs runs its own read (s1). Red: it did nothing, one busy flag covering both.
    func testAPullDownDuringTheOpeningReadRunsItsOwn() async throws {
        let rig = makeRig()
        try await launchFinished(rig)
        let gate = PullGate(), asked = Asked()
        defer { gate.letGo() }
        rig.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            if asked.limits.count == 1 { await gate.wait() }
            return ([], true)
        }
        let opening = Task { await rig.engine.eventLogOpened() }
        try await waitUntil("the opening read waits") { gate.waiting }
        await rig.engine.eventLogPullDown()
        XCTAssertEqual(asked.limits, [EventStore.maxEvents, EventStore.maxEvents], "its own read")
        gate.letGo()
        await opening.value
    }

    /// An older read's failure does not undo a later read's success as deep; a later failure is still said (s10). Red:
    /// the last to end won.
    func testAnOlderReadsFailureDoesNotUndoALaterSuccess() async throws {
        let rig = makeRig()
        try await launchFinished(rig)
        let gate = PullGate(), asked = Asked()
        defer { gate.letGo() }
        rig.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            if asked.limits.count == 1 {
                await gate.wait()
                return ([], false)   // the older read, failing late
            }
            return ([], true)
        }
        let older = Task { await rig.engine.eventLogOpened() }
        try await waitUntil("the older read waits") { gate.waiting }
        await rig.engine.eventLogPullDown()
        gate.letGo()
        await older.value
        XCTAssertEqual(rig.engine.lastCloudPull?.complete, true, "the older failure is set aside")
        rig.engine.cloudFetchForTesting = { _ in ([], false) }
        await rig.engine.eventLogPullDown()
        XCTAssertEqual(rig.engine.lastCloudPull?.complete, false, "a later failure is said, a control")
    }

    // MARK: - Part 4: the empty Event Log (Q7)

    /// Verified, on Pro, a restore owed and no read run to the end: Q7's approved words. Red: today's words.
    func testTheEmptyEventLogSaysWhileARestoreIsOwed() async throws {
        let p = try await settledPhone()
        XCTAssertNotNil(p.store.restoreOwedSince, "a new install owes a restore")
        XCTAssertTrue(try eventLog(p).contains(Self.unreadWords))
    }

    /// On Pro and never verified, how to see iCloud's events here, in the owner's words (1.17's S1, 2026-12-21: "approve all
    /// ten"): a pull-down cannot read without a verification (s2), and such a device can show another's alert. Red: "No
    /// tamper events have been recorded.", a false all-clear after that alert (1.16's mythos-3). The stand-in fetch asks
    /// for the lease as a real one does, so the launch's pull cannot read to the end (chain 1.16a's `undo_276split.py`
    /// 34: without it, the pull read to the end and hid Q7 either way).
    func testTheEmptyEventLogNeverVerifiedSaysToVerify() async throws {
        let rig = makeRig()
        rig.engine.cloudFetchForTesting = { _ in ([], false) }
        rig.engine.requiresCloudLeaseForTesting = true
        rig.engine.simulateConnectivityForTesting(online: true)
        rig.engine.letTheStartsStepGoForTesting()
        try await waitUntil("the launch's pull") { rig.engine.launchPullsEndedForTesting > 0 }
        XCTAssertFalse(rig.cloud.enrollment.verified)
        XCTAssertNotNil(rig.store.restoreOwedSince, "a control: a restore owed")
        let shown = try eventLog(rig)
        XCTAssertTrue(shown.contains("No events on this device yet"), "\(shown)")
        XCTAssertTrue(shown.contains("To see events from your iCloud here, including your other devices', verify iCloud "
                                     + "access in Settings."), "\(shown)")
        XCTAssertFalse(shown.contains(Self.unreadWords), "\(shown)")
        XCTAssertFalse(shown.contains(Self.todaysEmptyWords), "\(shown)")
    }

    /// After a read that ran to the end and found nothing, today's words. Coverage.
    func testTheEmptyEventLogAfterAFinishedReadSaysTodaysWords() async throws {
        let p = try await settledPhone()
        p.cloud.readSubmitForTesting = { ($0 as? CKQueryOperation)?.queryResultBlock?(.success(nil)) }
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull?.complete, true)
        _ = try await eventLog(p) { $0.contains(Self.todaysEmptyWords) && !$0.contains(Self.unreadWords) }
    }

    /// While this visit's read of iCloud runs, the Event Log says so at its top, over a filled list too, and an empty one says
    /// that iCloud's log hasn't been read yet, whatever a read before this visit found, until this one has run to its end
    /// (full-22, field-26; BACKLOG 290, the second round; the owner, 2026-12-22). Red: "No tamper events have been recorded."
    /// while it looked, and over a filled list not a word.
    func testTheEventLogSaysItIsCheckingICloudWhileItReads() async throws {
        let p = try await settledPhone()
        p.engine.cloudFetchForTesting = { _ in ([], true) }
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull?.complete, true, "a control: read to the end before this visit")
        for filled in [false, true] {
            if filled { try Item265Rig.evidence(p, cameras: []) }
            let gate = PullGate()
            defer { gate.letGo() }
            p.engine.cloudFetchForTesting = { _ in
                await gate.wait()
                return ([], true)
            }
            let screen = try layOut(p)
            defer { screen.close() }
            try await waitUntil("the read runs, filled \(filled)") { gate.waiting }
            let reading = screen.recorder.shown
            XCTAssertTrue(reading.contains(Self.checkingWords), "filled \(filled): \(reading)")
            XCTAssertEqual(reading.contains(Self.unreadWords), !filled, "filled \(filled): \(reading)")
            XCTAssertFalse(reading.contains(Self.todaysEmptyWords), "filled \(filled): \(reading)")
            gate.letGo()
            try await waitUntil("its end, filled \(filled)") { !screen.recorder.shown.contains(Self.checkingWords) }
            XCTAssertFalse(screen.recorder.shown.contains(Self.unreadWords), "filled \(filled): \(screen.recorder.shown)")
            XCTAssertEqual(screen.recorder.shown.contains(Self.todaysEmptyWords), !filled, "\(screen.recorder.shown)")
        }
    }

    /// Offline no read runs, so an empty log goes on saying that iCloud's hasn't been read, and says nothing of checking. On free,
    /// and before any verification, nothing is read and nothing is said of it (`...OnFreeSaysTodaysWords`,
    /// `...NeverVerifiedSaysToVerify`). Red: "No tamper events have been recorded." for as long as there was no network.
    func testAnEmptyEventLogOfflineIsNoAllClear() async throws {
        let p = try await settledPhone()
        p.engine.cloudFetchForTesting = { _ in ([], true) }
        await p.engine.eventLogPullDown()
        p.engine.simulateConnectivityForTesting(online: false)
        let shown = try await eventLog(p) { $0.contains(Self.unreadWords) && !$0.contains(Self.checkingWords) }
        XCTAssertFalse(shown.contains(Self.todaysEmptyWords), "\(shown)")
        // Well past the end of the read that opening the log begins: offline it ends at once, and counts as no read.
        let offline = try layOut(p)
        defer { offline.close() }
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(offline.recorder.shown.contains(Self.unreadWords), "\(offline.recorder.shown)")
        XCTAssertFalse(offline.recorder.shown.contains(Self.todaysEmptyWords), "\(offline.recorder.shown)")
        offline.close()
        // Nor is a read that iCloud broke off: the orange line says so, in the place of the empty log's words.
        let gate = PullGate()
        defer { gate.letGo() }
        p.engine.cloudFetchForTesting = { _ in
            await gate.wait()
            return ([], false)
        }
        p.engine.simulateConnectivityForTesting(online: true)
        let broken = try layOut(p)
        defer { broken.close() }
        try await waitUntil("a read runs") { gate.waiting }
        gate.letGo()
        try await waitUntil("the line on a read broken off") { broken.recorder.shown.contains(CloudPullOutcome.logIncomplete) }
        XCTAssertFalse(broken.recorder.shown.contains(Self.checkingWords), "a control: its end: \(broken.recorder.shown)")
        XCTAssertFalse(broken.recorder.shown.contains(Self.todaysEmptyWords), "\(broken.recorder.shown)")
    }

    /// The empty log's picture claims nothing: a shield with a tick stood over "Your event log in iCloud hasn't been read yet"
    /// (the test audit's lead 25). The symbol is the one of Home's Event Log button. The title and the sentence drawn are the ones
    /// the other tests here read: with "No tamper events have been recorded." written there instead, they would still pass, over an
    /// all-clear nobody confirmed (BACKLOG 290, the audit's 167).
    func testTheEmptyEventLogsPictureIsNoAllClear() throws {
        try skipWithoutTheRepository()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let log = try String(contentsOf: root.appendingPathComponent("Malinois/Views/EventLogView.swift"), encoding: .utf8)
        XCTAssertFalse(log.contains("checkmark.shield"))
        XCTAssertTrue(log.contains("ContentUnavailableView(empty.title, systemImage: \"list.bullet.rectangle\", "
                                   + "description: Text(empty.detail))"))
    }

    /// A read run to the end, then a notice for the same account: still read (s14; the follow-up's f13). Coverage.
    func testACompletedReadThenASameAccountNoticeStaysRead() async throws {
        let p = try await settledPhone()
        p.cloud.readSubmitForTesting = { ($0 as? CKQueryOperation)?.queryResultBlock?(.success(nil)) }
        await p.engine.eventLogPullDown()
        p.cloud.noteAccountChanged()
        _ = await p.cloud.acquireCloudLease()
        try await waitUntil("verified again") { p.enrollment.verified }
        _ = try await eventLog(p) { $0.contains(Self.todaysEmptyWords) && !$0.contains(Self.unreadWords) }
    }

    // MARK: - Part 5: the sweep's last line

    /// The sweep's last line names each part of what is left (astra-d31). Red: the stub's empty line.
    func testTheSweepsEndLineNamesItsParts() {
        XCTAssertEqual(MonitoringCloudCoordinator.sweepEndLine(pass: 1, landed: 0, toUpload: 0, staying: 3, checks: 0,
                                                               alerts: 0),
                       "Pending sweep ended at pass 1: 0 landed, 3 left (0 to upload, 3 that stay on this iPhone, "
                       + "0 discard checks, 0 owed alerts)")
    }

    // MARK: - Rig

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let cloud: CloudExfiltrator
        let settings: AppSettings
    }

    /// A new install (an empty log, so a restore is owed), its start's own step held.
    private func makeRig(cloud: CloudExfiltrator = CloudExfiltrator()) -> Rig {
        let store = EventStore()
        let settings = AppSettings(alarm: true)
        let engine = TestIsolation.trackHeld(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                              camera: FakeCamera(),
                                                              timing: EngineCharacterizationTests.fastTiming))
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        return Rig(engine: engine, store: store, cloud: cloud, settings: settings)
    }

    /// The start's own step goes, and the launch's pull runs to the end.
    private func launchFinished(_ rig: Rig) async throws {
        rig.engine.cloudFetchForTesting = { _ in ([], true) }
        rig.engine.simulateConnectivityForTesting(online: true)
        rig.engine.letTheStartsStepGoForTesting()
        try await waitUntil("the launch's pull") { rig.engine.lastCloudPull != nil && !rig.engine.cloudRestoreInProgress }
    }

    /// A relaunch: account-a's grant saved, no lookup yet confirming it (each one fails on the network), a restore owed
    /// (a new log), on Pro, its launch pull ended.
    private func relaunchedWithAnUnconfirmedGrant() async throws -> (rig: Rig, enrollment: CloudEnrollment) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("saved-grant.json")
        let first = CloudEnrollment(file: file, authenticate: { _ in true })
        let saved = await first.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(saved)
        let relaunched = CloudEnrollment(file: file, authenticate: { _ in true })
        let cloud = Item265Rig.cloud(enrollment: relaunched, saves: Item265Saves(), checks: Item265Checks())
        cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        let rig = makeRig(cloud: cloud)
        rig.engine.simulateConnectivityForTesting(online: true)
        rig.engine.letTheStartsStepGoForTesting()
        try await waitUntil("the launch's pull") {
            rig.engine.launchPullsEndedForTesting > 0 && !rig.engine.cloudRestoreInProgress
        }
        return (rig, relaunched)
    }

    /// A verified Pro phone (group 265's rig) whose launch pull has ended, iOS answering "available", reads given two
    /// seconds.
    /// With `backup` off, signing out has no entry (1.18, row 21), and the log stays empty.
    private func settledPhone(backup: Bool = true) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone { $0.cloudBackup = backup }
        try await waitUntil("the launch's pull ended") {
            phone.engine.launchPullsEndedForTesting > 0 && !phone.engine.cloudRestoreInProgress
        }
        phone.cloud.accountStatusForTesting = .available
        await phone.cloud.refreshAccountState()
        phone.cloud.readDeadlineForTesting = 2
        return phone
    }

    /// iOS's status answers through the ordering the real ones take, in place of the rig's at-once answer.
    private func use(_ answers: StatusAnswers, on phone: Item265Phone) {
        phone.cloud.accountStatusForTesting = nil
        phone.cloud.accountStatusAnswerForTesting = { try await answers.answer() }
    }

    /// What the real Home shows.
    private func home(_ rig: Rig) throws -> [String] {
        try shownOnScreen(HomeView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(rig.cloud)
            .environmentObject(rig.store)).shown
    }

    /// What the real Event Log shows.
    private func eventLog(_ rig: Rig) throws -> [String] {
        try shownOnScreen(NavigationStack { EventLogView() }.environmentObject(rig.store)
            .environmentObject(rig.engine).environmentObject(rig.cloud)).shown
    }

    private func eventLog(_ phone: Item265Phone) throws -> [String] {
        try shownOnScreen(NavigationStack { EventLogView() }.environmentObject(phone.store)
            .environmentObject(phone.engine).environmentObject(phone.cloud)).shown
    }

    /// The same, once `settled` says of what it shows.
    private func eventLog(_ phone: Item265Phone, until settled: ([String]) -> Bool) async throws -> [String] {
        try await shownOnScreen(NavigationStack { EventLogView() }.environmentObject(phone.store)
            .environmentObject(phone.engine).environmentObject(phone.cloud), until: settled).shown
    }

    /// The Event Log in a window that stays up until `close()`.
    private struct LogScreen {
        let recorder: OnScreenRecorder
        let window: UIWindow

        @MainActor func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut(_ phone: Item265Phone) throws -> LogScreen {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let recorder = OnScreenRecorder()
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UIHostingController(rootView: NavigationStack { EventLogView() }
            .environmentObject(phone.store).environmentObject(phone.engine).environmentObject(phone.cloud)
            .environment(\.onScreenRecorder, recorder))
        window.isHidden = false
        return LogScreen(recorder: recorder, window: window)
    }

    /// Lets the main run loop turn until `condition` is true; after ten seconds, fails, naming what it waited for.
    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while !condition() {
            guard clock.now < deadline else { return XCTFail("waited ten seconds: \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Each stood-in read's limit, or each call, in order.
    @MainActor
    private final class Asked {
        private(set) var limits: [Int] = []
        func add(_ limit: Int) { limits.append(limit) }
    }

    /// Stops stood-in reads until the test lets them go; open, it lets every read through.
    @MainActor
    private final class PullGate {
        var open = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        var waiting: Bool { !waiters.isEmpty }

        func wait() async {
            guard !open else { return }
            await withCheckedContinuation { waiters.append($0) }
        }

        func letGo() {
            open = true
            let waiting = waiters
            waiters = []
            waiting.forEach { $0.resume() }
        }
    }
}

// MARK: - The end look's round (gpt6.3-astra on 05be949a, c1 to c13)

extension Item276CutBackTests {

    /// Another account named under this installation's grant: the empty log does not ask to pull down (c1). Red: Q7's
    /// words, a read that cannot work.
    func testAnotherAccountNamedGetsNoPullDownWords() async throws {
        let p = try await settledPhone()
        p.cloud.accountIdentityForTesting = { "account-b" }
        await p.engine.eventLogPullDown()
        XCTAssertFalse(p.enrollment.newEventsBindToVerifiedAccount)
        XCTAssertEqual(p.enrollment.enrolledAccount, "account-a")
        XCTAssertFalse(try eventLog(p).contains(Self.unreadWords), "account-b cannot read under account-a's grant")
    }

    /// After another account is named and the first one comes back, this account can be read again, and this visit's own read
    /// decides the words (c1; M4). Since the second round of BACKLOG 290 a read from before the visit does not: offline, the empty
    /// log says that iCloud's hasn't been read.
    func testAReadStaysReadThroughAnotherAccountNamedAndBack() async throws {
        let p = try await settledPhone()
        p.cloud.readSubmitForTesting = { ($0 as? CKQueryOperation)?.queryResultBlock?(.success(nil)) }
        await p.engine.pullForHome()
        p.cloud.accountIdentityForTesting = { "account-b" }
        _ = await p.cloud.acquireCloudLease()
        p.cloud.accountIdentityForTesting = { "account-a" }
        _ = await p.cloud.acquireCloudLease()
        XCTAssertTrue(p.enrollment.verified)
        _ = try await eventLog(p) { $0.contains(Self.todaysEmptyWords) && !$0.contains(Self.unreadWords) }
        p.engine.simulateConnectivityForTesting(online: false)
        _ = try await eventLog(p) { $0.contains(Self.unreadWords) }
    }

    /// One subscription's error 36 inside a listing that ends well: the real setup goes on, and the test's words say
    /// Q2 (c2). Red: the whole listing failed and the real setup was skipped.
    func testOneListedSubscriptionsErrorThirtySixLeavesTheRealSetup() async throws {
        let p = try await settledPhone()
        p.cloud.existingSubscriptionsForTesting = nil
        p.cloud.readSubmitForTesting = { operation in
            guard let listing = operation as? CKFetchSubscriptionsOperation else { return }
            for real in [CloudExfiltrator.makeTamperSubscription(), CloudExfiltrator.makeDisarmSubscription()] {
                listing.perSubscriptionResultBlock?(real.subscriptionID, .success(real))
            }
            listing.perSubscriptionResultBlock?(CloudExfiltrator.testSubscriptionID,
                                                .failure(CKError(.accountTemporarilyUnavailable)))
            listing.fetchSubscriptionsResultBlock?(.success(()))
        }
        p.cloud.testRecordSaveForTesting = { _ in throw CKError(.accountTemporarilyUnavailable) }
        let told = Asked()
        let test = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true }, setupAnswered: { told.add($0 ? 1 : 0) })
        XCTAssertEqual(told.limits, [1], "both real subscriptions were there")
        XCTAssertEqual(test.setupDone, true)
        XCTAssertEqual(test.outcome, .notTried(Self.attention))
    }

    /// The same listing with no real subscription: the setup still saves both, and so does the automatic refresh (c2).
    /// Red: neither saved.
    func testOneListedSubscriptionsErrorThirtySixStillSetsUpTheMissingOnes() async throws {
        let p = try await settledPhone()
        p.cloud.existingSubscriptionsForTesting = nil
        let saves = Asked()
        p.cloud.subscriptionSaveForTesting = { _ in
            saves.add(1)
            return true
        }
        p.cloud.readSubmitForTesting = { operation in
            guard let listing = operation as? CKFetchSubscriptionsOperation else { return }
            listing.perSubscriptionResultBlock?("one", .failure(CKError(.accountTemporarilyUnavailable)))
            listing.fetchSubscriptionsResultBlock?(.success(()))
        }
        let told = Asked()
        _ = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true }, setupAnswered: { told.add($0 ? 1 : 0) })
        XCTAssertEqual(told.limits, [1])
        let automatic = await p.cloud.refreshSubscription(stillWanted: { true })
        XCTAssertTrue(automatic)
        XCTAssertGreaterThanOrEqual(saves.limits.count, 4, "two real saves for each setup")
    }

    /// An individual listing 36 and then a stalled listing: Q2's words, not a plain setup failure (c12). Red: setup
    /// failed.
    func testAListingThirtySixBeforeAStallSaysQ2sWords() async throws {
        let p = try await settledPhone()
        p.cloud.existingSubscriptionsForTesting = nil
        p.cloud.readDeadlineForTesting = 0.15
        p.cloud.readSubmitForTesting = { operation in
            guard let listing = operation as? CKFetchSubscriptionsOperation else { return }
            listing.perSubscriptionResultBlock?("listed", .failure(CKError(.accountTemporarilyUnavailable)))
        }
        let answer = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true })
        XCTAssertEqual(answer.setupDone, false)
        XCTAssertEqual(answer.outcome, .notTried(Self.attention))
    }

    /// Error 36 nested only in a subscription save's final partial error: the save's rule answers with it (c13). The
    /// Swift CloudKit overlay hands a result block a partial failure as success, each item's answer coming through its
    /// own callback (read already), so the rule is checked directly. Red: the rule synthesized a missing confirmation.
    func testTheSubscriptionSavesRuleReadsANestedThirtySix() {
        let part = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: ["one": CKError(.accountTemporarilyUnavailable)]])
        XCTAssertTrue(CloudExfiltrator.iCloudAnswered36(part), "the reader, a control")
        let rule = CloudExfiltrator.SubscriptionSaveResults().error(operationError: part, expecting: ["one"])
        XCTAssertTrue(rule.map(CloudExfiltrator.iCloudAnswered36) ?? false, "the save's rule: \(String(describing: rule))")
    }

    /// An ordinary status check (not a recheck) that throws error 36 notes a transient failure, as one that answers
    /// "temporarily unavailable" does; a naming recheck notes none (c3). Red: the thrown one noted nothing.
    func testAThrownStatusErrorThirtySixNotesTheCallersTransient() async throws {
        let p = try await settledPhone()
        let answers = StatusAnswers(at: .temporarilyUnavailable)
        use(answers, on: p)
        p.cloud.clearTransientFailure()
        await p.cloud.refreshAccountState()
        XCTAssertNotNil(p.cloud.lastTransientFailure, "a control")
        p.cloud.clearTransientFailure()
        p.cloud.accountStatusAnswerForTesting = { throw CKError(.accountTemporarilyUnavailable) }
        await p.cloud.refreshAccountState()
        XCTAssertEqual(p.cloud.accountState, .temporarilyUnavailable)
        XCTAssertNotNil(p.cloud.lastTransientFailure, "an ordinary check, not a recheck")
        p.cloud.clearTransientFailure()
        _ = await p.cloud.acquireCloudLease()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(p.cloud.lastTransientFailure, "a naming recheck, a control")
    }

    /// The same during a pending sweep: the sweep goes on to its follow-up (c3). Red: it ended a pass early.
    func testAThrownStatusErrorThirtySixLeavesTheSweepsFollowUp() async throws {
        let p = try await settledPhone()
        let event = try Item265Rig.evidence(p, cameras: [])
        let gate = Item265Gate()
        defer { gate.open() }
        p.saves.gate = { _ in gate }
        p.saves.answer = { _ in CKError(.accountTemporarilyUnavailable) }
        let sweep = Task { await p.engine.retryPendingSync() }
        try await waitUntil("the sweep saving") { gate.waiting }
        p.cloud.accountStatusForTesting = nil
        p.cloud.accountStatusAnswerForTesting = { throw CKError(.accountTemporarilyUnavailable) }
        await p.cloud.refreshAccountState()
        gate.open()
        await sweep.value
        XCTAssertFalse(p.engine.cloudRefusalShown)
        XCTAssertNotEqual(Item265Rig.logged(p, event)?.cloudSyncState, .synced)
        XCTAssertTrue(p.engine.pendingSweepActive, "its follow-up is scheduled")
    }

    /// A status entry's save meeting error 36 asks iOS again (c4). Red: no check.
    func testAStatusEntrysErrorThirtySixAsksIOS() async throws {
        let p = try await settledPhone()
        let answers = StatusAnswers(at: .temporarilyUnavailable)
        use(answers, on: p)
        p.saves.answer = { _ in CKError(.accountTemporarilyUnavailable) }
        await p.engine.exfiltrate(Item265Rig.statusEntry(p, "armed"))
        XCTAssertFalse(p.engine.cloudRefusalShown)
        try await waitUntil("iOS asked") { answers.asked > 0 }
    }

    /// A photo's save, and then a fact's, meeting error 36 each ask iOS again (c4). Red: neither asked.
    func testAPhotosAndAFactsErrorThirtySixAskIOS() async throws {
        let p = try await settledPhone()
        let answers = StatusAnswers(at: .temporarilyUnavailable)
        use(answers, on: p)
        let event = try Item265Rig.evidence(p)
        p.saves.answer = { $0.recordID.recordName.hasPrefix("photo-") ? CKError(.accountTemporarilyUnavailable) : nil }
        await p.engine.exfiltrate(event)
        XCTAssertFalse(p.engine.cloudRefusalShown)
        try await waitUntil("iOS asked for the photo") { answers.asked > 0 }
        let before = answers.asked
        p.saves.answer = { _ in CKError(.accountTemporarilyUnavailable) }
        let landed = await p.cloud.pushFact(event)
        XCTAssertFalse(landed)
        try await waitUntil("iOS asked for the fact") { answers.asked > before }
    }

    /// The record's error 36 asks iOS at once, not after its photos finish (c4). Red: only after.
    func testARecordsErrorThirtySixAsksIOSBeforeItsPhotosFinish() async throws {
        let p = try await settledPhone()
        let answers = StatusAnswers(at: .temporarilyUnavailable)
        use(answers, on: p)
        let file = Item265Gate()
        defer { file.open() }
        p.saves.gate = { $0.recordID.recordName.hasPrefix("photo-") ? file : nil }
        p.saves.answer = { _ in CKError(.accountTemporarilyUnavailable) }
        let upload = Task { await p.engine.exfiltrate(try Item265Rig.evidence(p)) }
        try await waitUntil("the photo uploading") { file.waiting }
        try await waitUntil("iOS asked while the photo waits") { answers.asked > 0 }
        file.open()
        _ = try await upload.value
        XCTAssertNil(p.engine.uploadRefusalLine)
    }

    /// A test record's error 36 asks iOS again, beside Q2's words (c4). Red: no check.
    func testATestRecordsErrorThirtySixAsksIOS() async throws {
        let p = try await settledPhone()
        let answers = StatusAnswers(at: .temporarilyUnavailable)
        use(answers, on: p)
        p.cloud.testRecordSaveForTesting = { _ in throw CKError(.accountTemporarilyUnavailable) }
        let result = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true })
        XCTAssertEqual(result.outcome, .notTried(Self.attention))
        try await waitUntil("iOS asked") { answers.asked > 0 }
    }

    /// A pull begun after a notice, while the installation waits for its verified account, failing for real: nothing
    /// said, as in 1.15 (limit 8, the owner's ruling (b), simplify). Red: said (the end look's c5 fix).
    func testANewFailureWhileTheGrantWaitsSaysNothing() async throws {
        let p = try await settledPhone()
        p.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        p.cloud.noteAccountChanged()
        XCTAssertFalse(p.enrollment.verified)
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.enrollment.enrolledAccount, "account-a")
        XCTAssertNil(p.engine.lastCloudPull, "no line without a live verification")
    }

    /// The same at a relaunch, the saved grant not yet confirmed by a lookup (limit 8). Red: said.
    func testANewFailureBeforeTheFirstLookupSaysNothing() async throws {
        let (rig, enrollment) = try await relaunchedWithAnUnconfirmedGrant()
        XCTAssertFalse(enrollment.verified)
        await rig.engine.eventLogPullDown()
        XCTAssertNil(rig.engine.lastCloudPull, "no line without a live verification")
    }

    // Coverage the look's mutations found missing (c7): they pass before the fix.

    /// A real legacy subscription whose removal meets error 36: Q2's words and the setup failed (M1). Coverage.
    func testALegacyRemovalsErrorThirtySixSaysQ2sWords() async throws {
        let p = try await settledPhone()
        let legacy = "malinois-tamper-meta-sub"
        p.cloud.existingSubscriptionsForTesting = {
            [CKQuerySubscription(recordType: "Old", predicate: NSPredicate(value: true), subscriptionID: legacy,
                                 options: .firesOnRecordCreation)]
        }
        p.cloud.subscriptionDeleteSubmitForTesting = { operation in
            operation.perSubscriptionDeleteBlock?(legacy, .failure(CKError(.accountTemporarilyUnavailable)))
            operation.modifySubscriptionsResultBlock?(.failure(CKError(.internalError)))
        }
        let told = Asked()
        let answer = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true }, setupAnswered: { told.add($0 ? 1 : 0) })
        XCTAssertEqual(answer.outcome, .notTried(Self.attention))
        XCTAssertEqual(told.limits, [0])
    }

    /// An older shallow read failing late is set aside by a later deep success; an older deep failure stands after a
    /// later shallow success (M2). Coverage.
    func testOverlappingReadsAtTwoDepths() async throws {
        let rig = makeRig()
        try await launchFinished(rig)
        let gate = PullGate()
        defer { gate.letGo() }
        rig.engine.cloudFetchForTesting = { limit in
            if limit == CloudExfiltrator.fetchPageSize {
                await gate.wait()
                return ([], false)
            }
            return ([], true)
        }
        let olderShallow = Task { await rig.engine.pullForHome() }
        try await waitUntil("the older shallow read") { gate.waiting }
        await rig.engine.eventLogPullDown()
        gate.letGo()
        await olderShallow.value
        XCTAssertEqual(rig.engine.lastCloudPull?.complete, true, "a later deep success sets the older failure aside")
        let gate2 = PullGate()
        defer { gate2.letGo() }
        rig.engine.cloudFetchForTesting = { limit in
            if limit == EventStore.maxEvents {
                await gate2.wait()
                return ([], false)
            }
            return ([], true)
        }
        let olderDeep = Task { await rig.engine.eventLogOpened() }
        try await waitUntil("the older deep read") { gate2.waiting }
        await rig.engine.pullForHome()
        gate2.letGo()
        await olderDeep.value
        XCTAssertEqual(rig.engine.lastCloudPull?.complete, false, "a shallow success does not set a deep failure aside")
    }

    /// The real screen: a pull-down during the opening read runs its own read, and the close cancels only the opening
    /// read (M3). Coverage.
    func testTheScreensPullDownDuringTheOpeningReadRunsItsOwn() async throws {
        let p = try await settledPhone()
        let seen = Asked(), gate = PullGate(), cancelled = Asked()
        defer { gate.letGo() }
        p.engine.requiresCloudLeaseForTesting = true
        p.engine.cloudFetchForTesting = { limit in
            seen.add(limit)
            if seen.limits.count == 1 {
                await gate.wait()
                cancelled.add(Task.isCancelled ? 1 : 0)
                return ([], false)
            }
            return ([], true)
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIHostingController(rootView: NavigationStack { EventLogView() }.environmentObject(p.store)
            .environmentObject(p.engine).environmentObject(p.cloud))
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        controller.view.layoutIfNeeded()
        try await waitUntil("the opening read") { gate.waiting }
        try await Task.sleep(for: .milliseconds(200))
        let control = try XCTUnwrap(Self.refreshControl(in: controller.view))
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        try await waitUntil("the pull-down's own read") { seen.limits.count == 2 }
        window.isHidden = true
        window.rootViewController = nil
        try await Task.sleep(for: .milliseconds(200))
        gate.letGo()
        try await waitUntil("the opening read answered") { !cancelled.limits.isEmpty }
        XCTAssertEqual(cancelled.limits, [1], "the close cancelled the opening read")
        XCTAssertEqual(p.engine.lastCloudPull?.complete, true)
    }

    /// What `screen` says of the read of iCloud, as an all-clear or not; its log is empty, or filled with one entry that was read before.
    private func saysNothingHappened(_ screen: LogScreen, filled: Bool) -> Bool {
        let shown = screen.recorder.shown
        XCTAssertNotEqual(shown.contains(filled ? "Nothing" : Self.todaysEmptyWords), shown.contains(filled ? "Nothing on this device" : Self.unreadWords),
                          "one or the other: \(shown)")
        return shown.contains(filled ? "Nothing" : Self.todaysEmptyWords)
    }

    private func pullDown(_ screen: LogScreen) throws {
        let control = try XCTUnwrap(Self.refreshControl(in: XCTUnwrap(screen.window.rootViewController?.view)))
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
    }

    /// A phone whose log is empty, or has one entry that was read at an earlier visit, with nothing new since.
    private func phoneReadBefore(filled: Bool) async throws -> Item265Phone {
        let p = try await settledPhone()
        guard filled else { return p }
        p.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced, stateChange: "disarmed"))
        p.store.markAllSeen(opening: true)
        p.store.markAllSeen()
        p.store.markAllSeen(opening: true)
        return p
    }

    /// The Event Log has read iCloud, and stays open. Then there is no network, or iCloud breaks the next read off: a pull-down learns nothing, and the log
    /// no longer says that nothing happened anywhere, but only what this device knows. The next read that gets through says it again. Red: it went on saying it.
    func testAPullDownThatLearnsNothingTakesTheAllClearBack() async throws {
        for filled in [false, true] {
            for offline in [true, false] {
                let what = "filled \(filled), offline \(offline)", p = try await phoneReadBefore(filled: filled), asked = Asked()
                p.engine.cloudFetchForTesting = { limit in
                    asked.add(limit)
                    return ([], offline || asked.limits.count != 2)
                }
                let screen = try layOut(p)
                defer { screen.close() }
                try await waitUntil("the opening read's end, \(what)") { screen.recorder.shown.contains(filled ? "Nothing" : Self.todaysEmptyWords) }
                p.engine.simulateConnectivityForTesting(online: !offline)
                try pullDown(screen)
                try await waitUntil("the pull-down's end, \(what)") { offline || asked.limits.count == 2 }
                try await Task.sleep(for: .milliseconds(700))
                XCTAssertFalse(screen.recorder.shown.contains(Self.todaysEmptyWords) || screen.recorder.shown.contains("Nothing"), "\(what): \(screen.recorder.shown)")
                XCTAssertEqual(screen.recorder.shown.contains(CloudPullOutcome.logIncomplete), !offline, "\(what): the orange line as before: \(screen.recorder.shown)")
                p.engine.simulateConnectivityForTesting(online: true)
                try pullDown(screen)
                try await waitUntil("read again, \(what)") { screen.recorder.shown.contains(filled ? "Nothing" : Self.todaysEmptyWords) }
            }
        }
    }

    /// Two reads run side by side, the opening one and a pull-down's. The one that began last decides, whichever ends first, so an older one that breaks off
    /// later takes nothing back, and an older one that gets through later gives nothing back. Red: any that got through decided for the whole visit.
    func testOfTwoReadsSideBySideTheLaterOneDecides() async throws {
        for laterGetsThrough in [true, false] {
            let p = try await phoneReadBefore(filled: true), asked = Asked(), opening = PullGate(), later = PullGate()
            defer { [opening, later].forEach { $0.letGo() } }
            p.engine.cloudFetchForTesting = { limit in
                asked.add(limit)
                let isTheOpening = asked.limits.count == 1
                await (isTheOpening ? opening : later).wait()
                return ([], isTheOpening != laterGetsThrough)
            }
            let screen = try layOut(p)
            defer { screen.close() }
            try await waitUntil("the opening read") { opening.waiting }
            try pullDown(screen)
            try await waitUntil("the pull-down's own read") { later.waiting }
            XCTAssertFalse(saysNothingHappened(screen, filled: true), "neither has ended")
            later.letGo()
            try await Task.sleep(for: .milliseconds(700))
            XCTAssertEqual(saysNothingHappened(screen, filled: true), laterGetsThrough, "the later one has ended")
            opening.letGo()
            try await waitUntil("both have ended") { !screen.recorder.shown.contains(Self.checkingWords) }
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(saysNothingHappened(screen, filled: true), laterGetsThrough, "and then the older one")
        }
    }

    /// A pull-down reads to its end and finds a record that this version can't read, as from a newer one on another device. So the log knows of nothing new on this device,
    /// and no more. The opening read, begun before it, ends after it and has seen no such record: it takes neither that nor the line back. The next read that finds none does.
    /// Red: "Nothing", and the line was gone with the older read.
    func testARecordThatCannotBeReadIsNotNothing() async throws {
        let p = try await phoneReadBefore(filled: true), asked = Asked(), opening = PullGate(), later = PullGate()
        defer { [opening, later].forEach { $0.letGo() } }
        p.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            if asked.limits.count < 3 { await (asked.limits.count == 1 ? opening : later).wait() }
            return ([], true)
        }
        let screen = try layOut(p), line = CloudPullOutcome.unreadableLine(1)
        defer { screen.close() }
        try await waitUntil("the opening read") { opening.waiting }
        try pullDown(screen)
        try await waitUntil("the pull-down's own read") { later.waiting }
        p.engine.cloudUnreadableForTesting = 1
        later.letGo()
        try await waitUntil("the line") { screen.recorder.shown.contains(line) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(saysNothingHappened(screen, filled: true), "\(screen.recorder.shown)")
        p.engine.cloudUnreadableForTesting = 0
        opening.letGo()
        try await waitUntil("both have ended") { !screen.recorder.shown.contains(Self.checkingWords) }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(saysNothingHappened(screen, filled: true), "after the older one: \(screen.recorder.shown)")
        XCTAssertTrue(screen.recorder.shown.contains(line), "the line stands: \(screen.recorder.shown)")
        try pullDown(screen)
        try await waitUntil("a read that finds none") { screen.recorder.shown.contains("Nothing") }
        XCTAssertFalse(screen.recorder.shown.contains(line), "\(screen.recorder.shown)")
    }

    /// The open log's own read found a record that this version can't read. Then iOS says that something about the account has changed, and what the read had found goes
    /// with the verification: nothing is known, so no all-clear stands there, not once the account is verified again, nor after an alert's shorter read, which looks at
    /// the newest records alone. The log's next own read says it (1.18's full review, astra-118R-28). Red: the all-clear, or "Nothing", from the notice on.
    func testAnAccountNoticeTakesWhatTheVisitHadReadBack() async throws {
        for filled in [false, true] {
            let p = try await phoneReadBefore(filled: filled), line = CloudPullOutcome.unreadableLine(1), what = "filled \(filled)"
            p.engine.cloudFetchForTesting = { _ in ([], true) }
            p.engine.cloudUnreadableForTesting = 1
            let screen = try layOut(p)
            defer { screen.close() }
            try await waitUntil("the line, \(what)") { screen.recorder.shown.contains(line) }
            p.cloud.noteAccountChanged()
            try await waitUntil("the line goes, \(what)") { !screen.recorder.shown.contains(line) }
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertFalse(saysNothingHappened(screen, filled: filled), "after iOS's notice, \(what): \(screen.recorder.shown)")
            _ = await p.cloud.acquireCloudLease()
            try await waitUntil("verified again, \(what)") { p.enrollment.verified }
            p.engine.cloudUnreadableForTesting = 0
            _ = await p.engine.handleRemotePush()
            XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: true, unreadable: 0), "a control, \(what): the alert's read found none")
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertFalse(saysNothingHappened(screen, filled: filled), "after an alert's read, \(what): \(screen.recorder.shown)")
            try pullDown(screen)
            try await waitUntil("its own read again, \(what)") { screen.recorder.shown.contains(filled ? "Nothing" : Self.todaysEmptyWords) }
        }
    }

    /// The open log's read of iCloud goes 600 records back, a push's or Home's 100. A record that can't be read lies further back than those: a shorter read that finds none
    /// says nothing of it. It can add to the count, and only one that goes as far takes it back. Red: the next push took the line and the "on this device" away.
    func testAShorterReadLowersNoDeeperCount() async throws {
        let p = try await settledPhone()
        p.engine.cloudFetchForTesting = { _ in ([], true) }
        func read(_ unreadable: Int, deep: Bool) async -> CloudPullOutcome? {
            p.engine.cloudUnreadableForTesting = unreadable
            if deep { await p.engine.eventLogPullDown() } else { _ = await p.engine.handleRemotePush() }
            return p.engine.lastCloudPull
        }
        var outcome = await read(1, deep: true)
        XCTAssertEqual(outcome, CloudPullOutcome(complete: true, unreadable: 1), "a control")
        outcome = await read(0, deep: false)
        XCTAssertEqual(outcome, CloudPullOutcome(complete: true, unreadable: 1), "a push finds none among the newest")
        outcome = await read(2, deep: false)
        XCTAssertEqual(outcome, CloudPullOutcome(complete: true, unreadable: 2), "another finds two")
        outcome = await read(0, deep: true)
        XCTAssertEqual(outcome, CloudPullOutcome(complete: true, unreadable: 0), "one that goes as far finds none")
        _ = await read(1, deep: false)
        outcome = await read(0, deep: false)
        XCTAssertEqual(outcome, CloudPullOutcome(complete: true, unreadable: 0), "and one as short takes back what a short one found")
    }

    /// A deep read finds a record that can't be read. One of Home's is cut off after it, and a push's then finds none among the newest. The record is where it was, further
    /// back than either looked, and the count stands until a read that goes as far finds none. Red: the read that was cut off took it away, and the next one the last trace.
    func testAReadThatIsCutOffLowersNoDeeperCount() async throws {
        let p = try await settledPhone()
        var getsThrough = true
        p.engine.cloudFetchForTesting = { _ in ([], getsThrough) }
        p.engine.cloudUnreadableForTesting = 1
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: true, unreadable: 1), "a control")
        (getsThrough, p.engine.cloudUnreadableForTesting) = (false, 0)
        await p.engine.pullForHome()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 1), "Home's is cut off")
        getsThrough = true
        _ = await p.engine.handleRemotePush()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: true, unreadable: 1), "a push's finds none among the newest")
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: true, unreadable: 0), "one that goes as far finds none")
    }

    /// The hundred places of other devices' entries are taken. The spare iPhone was offline for weeks, and what somebody tried there comes only now: older than all of them,
    /// it has no place here. The read got to its end, and yet not all that came is here. An entry that was seen before and comes again is no news. Red: "Nothing".
    func testAnEntryThatCameAndHadNoPlaceIsNotNothing() async throws {
        let p = try await settledPhone()
        p.store.completeRestore()
        func entry(_ minutesAgo: Double, _ kind: String) -> Event {
            let at = Date().addingTimeInterval(-60 * minutesAgo)
            return Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .synced, stateChange: kind, sourceDevice: "Spare iPhone")
        }
        let first = entry(5_000, "settingsReset"), late = entry(6_000, WrongPINPad.log.kind)
        p.store.mergeFromCloud([first])
        for _ in 0..<2 { p.store.markAllSeen(opening: true); p.store.markAllSeen() }
        p.store.mergeFromCloud((0..<EventStore.maxMirroredAuditEvents).map { entry(Double($0 + 1), "settingsReset") })
        XCTAssertFalse(p.store.events.contains { $0.id == first.id }, "pushed out - a control")
        p.store.markAllSeen(opening: true)
        p.store.markAllSeen()
        for (brought, says) in [(first, "Nothing"), (late, "Nothing on this device")] {
            p.store.markAllSeen(opening: true)
            p.engine.cloudFetchForTesting = { _ in ([brought], true) }
            let screen = try layOut(p)
            defer { screen.close() }
            try await waitUntil("the read's end") { screen.recorder.shown.contains(EventLogView.readEnded) && !screen.recorder.shown.contains(Self.checkingWords) }
            try await Task.sleep(for: .milliseconds(400))
            XCTAssertFalse(p.store.events.contains { $0.id == brought.id }, "it has no place - a control")
            XCTAssertEqual(saysNothingHappened(screen, filled: true), says == "Nothing", "\(says): \(screen.recorder.shown)")
            p.store.markAllSeen()
        }
    }

    /// The journal of the log could not be read in full at the start. Home says so until the log is opened; the log then says it itself for that visit, and "Since then" is
    /// "Unknown". The next visit is an ordinary one. Red: the opening took the line away, and the log said "Nothing".
    func testALogOfWhichAPartIsMissingSaysSoAndNotNothing() async throws {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let earlier = EventStore()
        earlier.completeRestore()
        earlier.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced, stateChange: "disarmed"))
        earlier.markAllSeen(opening: true)
        earlier.markAllSeen()
        earlier.drainIOForTesting()
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try Data("no line of a journal\n".utf8).write(to: folder.appendingPathComponent(Item290Stop.journalName))
        let p = try await Item265Rig.phone(enrollment: enrollment, store: EventStore())
        await Item265Rig.launchReadIsOver(p)
        XCTAssertTrue(p.store.journalNotReadInFull, "a control: Home says it")
        p.store.homeCouldBeRead()
        p.engine.cloudFetchForTesting = { _ in ([], true) }
        for visit in 1...2 {
            p.store.markAllSeen(opening: true)
            XCTAssertFalse(p.store.journalNotReadInFull, "a control: Home no longer does")
            let screen = try layOut(p)
            defer { screen.close() }
            try await waitUntil("the read's end") { screen.recorder.shown.contains(EventLogView.readEnded) && !screen.recorder.shown.contains(Self.checkingWords) }
            try await Task.sleep(for: .milliseconds(400))
            let shown = screen.recorder.shown
            XCTAssertEqual(shown.contains(HomeView.journalNotReadInFullNotice), visit == 1, "visit \(visit): \(shown)")
            XCTAssertEqual(shown.contains { $0.hasPrefix("Spoken: ") && $0.contains("Since then: Unknown") }, visit == 1, "visit \(visit): \(shown)")
            XCTAssertEqual(shown.contains("Nothing"), visit == 2, "visit \(visit): \(shown)")
            p.store.markAllSeen()
        }
    }

    /// An empty log that fills while a pull-down reads has another list from then on, and that ends the pull-down's task: a read that was only cancelled
    /// takes nothing back. A guard.
    func testAReadThatWasOnlyCancelledTakesNothingBack() async throws {
        let p = try await phoneReadBefore(filled: false), asked = Asked(), gate = PullGate(), wasCancelled = Asked()
        defer { gate.letGo() }
        p.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            guard asked.limits.count > 1 else { return ([], true) }
            await gate.wait()
            wasCancelled.add(Task.isCancelled ? 1 : 0)
            return ([], !Task.isCancelled)
        }
        let screen = try layOut(p)
        defer { screen.close() }
        try await waitUntil("the opening read's end") { screen.recorder.shown.contains(Self.todaysEmptyWords) }
        try pullDown(screen)
        try await waitUntil("the pull-down's read") { gate.waiting }
        p.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced, stateChange: "disarmed"))
        p.store.markAllSeen(opening: true)
        p.store.markAllSeen()
        p.store.markAllSeen(opening: true)
        try await Task.sleep(for: .milliseconds(300))
        gate.letGo()
        try await waitUntil("its end") { !wasCancelled.limits.isEmpty }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(wasCancelled.limits, [1], "the list that was pulled down is gone, and its task with it - a control")
        XCTAssertTrue(saysNothingHappened(screen, filled: true), "\(screen.recorder.shown)")
    }

    private static func refreshControl(in view: UIView) -> UIRefreshControl? {
        if let control = (view as? UIScrollView)?.refreshControl { return control }
        if let control = view as? UIRefreshControl { return control }
        for subview in view.subviews {
            if let control = refreshControl(in: subview) { return control }
        }
        return nil
    }
}

// MARK: - Ruling (b), simplify (the follow-up look's g1 to g8, gpt6.3-astra on 476b9949)

extension Item276CutBackTests {

    private static let retryWords = "Pull down to try again"

    /// A relaunch before the first lookup confirms the saved grant, which offline never comes: the empty log says that iCloud's has
    /// not been read. Until the second round of BACKLOG 290 it said today's words (the design's limit 8); the owner's number 15,
    /// "whenever this visit's read hasn't finished", takes its place (2026-12-22; the look at a8ee401e, finding 2). Signed out, where
    /// a pull-down can't read, it says that instead (g3: the two tests below). Red: "No tamper events have been recorded."
    func testARelaunchBeforeTheFirstLookupIsNoAllClear() async throws {
        let (rig, enrollment) = try await relaunchedWithAnUnconfirmedGrant()
        XCTAssertEqual(enrollment.enrolledAccount, "account-a")
        for online in [true, false] {
            rig.engine.simulateConnectivityForTesting(online: online)
            XCTAssertFalse(enrollment.verified, "a control: iCloud has not named the account")
            let shown = try eventLog(rig)
            XCTAssertTrue(shown.contains(Self.unreadWords), "online \(online): \(shown)")
            XCTAssertFalse(shown.contains(Self.todaysEmptyWords), "online \(online): \(shown)")
        }
    }

    /// Signed out: the lookup fails to authenticate, then iOS says no account. A pull-down puts up no line, and the
    /// empty log asks for no pull-down (g3). Red: the retry line.
    func testSignedOutAtTheLookupFirstPutsUpNoLineAndNoQ7() async throws {
        let p = try await settledPhone(backup: false)
        p.cloud.accountIdentityForTesting = { throw CKError(.notAuthenticated) }
        await p.engine.eventLogPullDown()
        XCTAssertFalse(p.enrollment.verified)
        XCTAssertNil(p.engine.lastCloudPull, "a pull-down cannot read for a signed-out phone")
        p.cloud.accountStatusForTesting = .noAccount
        await p.cloud.refreshAccountState()
        XCTAssertNil(p.engine.lastCloudPull)
        let shown = try eventLog(p)
        XCTAssertFalse(shown.contains { $0.contains(Self.retryWords) }, "\(shown)")
        XCTAssertTrue(shown.contains(Self.outOfReachWords), "verified before, it isn't told to verify: \(shown)")
        XCTAssertFalse(shown.contains(Self.todaysEmptyWords), "no all-clear: \(shown)")
    }

    /// Everywhere iCloud can't be read at all, once verified: signed out, restricted, another account named, and a verification record that is
    /// damaged. No all-clear, no pull-down that could not read, and nothing on verifying. A read that ran to its end in this visit has its own words.
    /// Red: "No tamper events have been recorded." in all four (astra-117-2).
    func testAnEmptyEventLogThatCannotReadICloudIsNoAllClear() async throws {
        func isOutOfReach(_ what: String, _ p: Item265Phone) throws {
            let shown = try eventLog(p)
            XCTAssertTrue(shown.contains("No events on this device yet") && shown.contains(Self.outOfReachWords), "\(what): \(shown)")
            XCTAssertFalse(shown.contains("No events") || shown.contains(Self.todaysEmptyWords), "\(what): \(shown)")
            XCTAssertFalse(shown.contains { $0.contains(Self.retryWords) || $0.contains("verify iCloud access") }, "\(what): \(shown)")
        }
        for status in [CloudExfiltrator.AccountState.noAccount, .restricted] {
            let p = try await settledPhone(backup: status != .noAccount)
            p.cloud.accountStatusForTesting = status
            await p.cloud.refreshAccountState()
            XCTAssertTrue(p.enrollment.grantStands, "a control: the account alone is away")
            try isOutOfReach("\(status)", p)
        }
        let other = try await settledPhone()
        other.cloud.accountIdentityForTesting = { "account-b" }
        _ = await other.cloud.acquireCloudLease()
        XCTAssertTrue(other.enrollment.anotherAccountSeen, "a control")
        try isOutOfReach("another account", other)

        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("damaged-grant.json")
        try Data("not a grant".utf8).write(to: file)
        let damaged = CloudEnrollment(file: file, authenticate: { _ in true }, protectedDataAvailable: { true })
        let p = try await Item265Rig.phone(enrollment: damaged)
        XCTAssertFalse(damaged.noAccountEverGranted || damaged.grantStands, "a control")
        XCTAssertTrue(damaged.isDamaged, "a control")
        try isOutOfReach("a damaged record", p)
    }

    /// The other order: iOS says no account, then a pull-down's lookup fails to authenticate (g3). Red: the retry line.
    func testSignedOutAtIOSFirstPutsUpNoLineAndNoQ7() async throws {
        let p = try await settledPhone(backup: false)
        p.cloud.accountStatusForTesting = .noAccount
        await p.cloud.refreshAccountState()
        p.cloud.accountIdentityForTesting = { throw CKError(.notAuthenticated) }
        await p.engine.eventLogPullDown()
        XCTAssertFalse(p.enrollment.verified)
        XCTAssertNil(p.engine.lastCloudPull)
        let shown = try eventLog(p)
        XCTAssertFalse(shown.contains { $0.contains(Self.retryWords) }, "\(shown)")
        XCTAssertTrue(shown.contains(Self.outOfReachWords), "\(shown)")
    }

    /// No line goes up while unverified (Home's pull after a notice, failing on the network), and a later lookup that
    /// names another account leaves none (g1). Red: the line, which outlasted another account named.
    func testNoLineWhileUnverifiedAndNoneAfterAnotherAccountNamed() async throws {
        let p = try await settledPhone()
        p.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        p.cloud.noteAccountChanged()
        await p.engine.pullForHome()
        XCTAssertNil(p.engine.lastCloudPull, "unverified: nothing said (limit 8)")
        p.cloud.accountIdentityForTesting = { "account-b" }
        _ = await p.cloud.acquireCloudLease()
        XCTAssertFalse(p.enrollment.verified)
        XCTAssertNil(p.engine.lastCloudPull)
        let shown = try eventLog(p)
        XCTAssertFalse(shown.contains { $0.contains(Self.retryWords) }, "\(shown)")
        XCTAssertTrue(shown.contains(Self.outOfReachWords), "\(shown)")
    }

    /// Verify names another account and the device authentication is declined: the verification is gone, so the empty
    /// log does not ask for a pull-down that cannot read, even before the next lookup answers (g1). Red: Q7.
    func testAVerifyThatNamesAnotherAccountAndIsDeclinedShowsNoQ7() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("declined-grant.json")
        let first = CloudEnrollment(file: file, authenticate: { _ in true })
        let saved = await first.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(saved)
        let declining = CloudEnrollment(file: file, authenticate: { _ in false })
        let p = try await Item265Rig.phone(enrollment: declining)
        try await waitUntil("the launch's pull") {
            p.engine.launchPullsEndedForTesting > 0 && !p.engine.cloudRestoreInProgress
        }
        XCTAssertTrue(declining.verified, "a control: the launch's lookup named account-a")
        XCTAssertTrue(try eventLog(p).contains(Self.unreadWords), "a control: Q7 while verified")
        p.cloud.accountIdentityForTesting = { "account-b" }
        let result = await p.engine.verifyCloudAccess()
        XCTAssertEqual(result, .notVerified)
        XCTAssertFalse(declining.verified)
        let gate = Item265Gate()
        defer { gate.open() }
        p.cloud.accountIdentityForTesting = {
            await gate.wait()
            return "account-b"
        }
        let shown = try eventLog(p)
        XCTAssertFalse(shown.contains(Self.unreadWords), "\(shown)")
        XCTAssertTrue(shown.contains(Self.outOfReachWords), "\(shown)")
    }

    /// Backup off on a verified phone: a pull's real failure is still said; the backup switch is an upload rule (g2).
    /// Coverage.
    func testBackupOffOnAVerifiedPhoneSaysAFailure() async throws {
        let p = try await settledPhone()
        XCTAssertTrue(p.engine.setCloudBackup(false))
        XCTAssertFalse(p.enrollment.newEventsBindToVerifiedAccount, "a control: new events stay on this phone")
        p.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        await p.engine.pullForHome()
        XCTAssertTrue(p.enrollment.verified)
        XCTAssertEqual(p.engine.lastCloudPull?.complete, false)
    }

    /// Both real subscriptions listed, the test subscription's answer error 36, the listing itself well: the test then
    /// meets `record`'s answer.
    private func listingWithAThirtySix(_ p: Item265Phone, record: @escaping @MainActor (CKRecord) async throws -> Void) {
        p.cloud.existingSubscriptionsForTesting = nil
        p.cloud.readSubmitForTesting = { operation in
            guard let listing = operation as? CKFetchSubscriptionsOperation else { return }
            for real in [CloudExfiltrator.makeTamperSubscription(), CloudExfiltrator.makeDisarmSubscription()] {
                listing.perSubscriptionResultBlock?(real.subscriptionID, .success(real))
            }
            listing.perSubscriptionResultBlock?(CloudExfiltrator.testSubscriptionID,
                                                .failure(CKError(.accountTemporarilyUnavailable)))
            listing.fetchSubscriptionsResultBlock?(.success(()))
        }
        p.cloud.testRecordSaveForTesting = record
    }

    /// A listing's error 36, then the test record refused: Q2's words, not "refused" (g4, Q8 A's priority). Red:
    /// "refused".
    func testAListingThirtySixThenARefusedRecordSaysQ2sWords() async throws {
        let p = try await settledPhone()
        listingWithAThirtySix(p) { _ in throw CKError(.permissionFailure) }
        let answer = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true })
        XCTAssertEqual(answer.setupDone, true)
        XCTAssertEqual(answer.outcome, .notTried(Self.attention))
    }

    /// A listing's error 36, then the test record sent: sent; then refused as full: those words (g4). Coverage.
    func testAListingThirtySixThenASentOrFullRecordSaysItsOwnWords() async throws {
        let p = try await settledPhone()
        listingWithAThirtySix(p) { _ in }
        let sent = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true })
        XCTAssertEqual(sent.outcome, .sent, "a confirmed send is never called unsent")
        listingWithAThirtySix(p) { _ in throw CKError(.quotaExceeded) }
        let full = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true })
        XCTAssertEqual(full.outcome, .full)
    }

    /// The ARM tap's own check answering error 36, iOS first saying "available": iOS is asked when the answer comes
    /// (g5's M4); another refusal asks nothing then, a control. Coverage.
    func testTheArmTapsOwnErrorThirtySixAsksIOS() async throws {
        for (code, asks) in [(CKError.Code.accountTemporarilyUnavailable, true), (.serverRejectedRequest, false)] {
            let p = try await settledPhone()
            let answers = StatusAnswers(at: .available)
            use(answers, on: p)
            let gate = Item265Gate()
            defer { gate.open() }
            p.checks.saveGate = gate
            p.checks.answer = CKError(code)
            p.engine.beginArming()
            try await waitUntil("the check's save") { gate.waiting }
            try await Task.sleep(for: .milliseconds(300))
            let before = answers.asked
            gate.open()
            if asks {
                try await waitUntil("iOS asked after the check's error 36") { answers.asked > before }
            } else {
                try await Task.sleep(for: .milliseconds(500))
                XCTAssertEqual(answers.asked, before, "\(code.rawValue): another refusal asks nothing")
            }
            p.engine.cancelArming()
        }
    }
}

// MARK: - The end look of ruling (b) (gpt6.3-astra on d97ebfe8, h1 to h7)

extension Item276CutBackTests {

    private static let verifiedCaption =
        "This installation is verified for iCloud. Evidence from an unknown or different account stays local."

    /// What the real Home shows on a phone of group 265's rig.
    private func home(_ phone: Item265Phone) throws -> [String] {
        try shownOnScreen(HomeView()
            .environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.cloud)
            .environmentObject(phone.store)).shown
    }

    /// After a notice, Verify names another account and the device check is declined: Home asks for a verification,
    /// not a wait; nothing is granted, and Q7 stays quiet (h1). Red: "Waiting for iCloud".
    func testAVerifyDeclinedForAnotherAccountAsksForAVerificationOnHome() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("declined-after-notice.json")
        let first = CloudEnrollment(file: file, authenticate: { _ in true })
        let saved = await first.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(saved)
        let declining = CloudEnrollment(file: file, authenticate: { _ in false })
        CloudEnrollment.sharedForTesting = declining   // the one Home observes
        let p = try await Item265Rig.phone(enrollment: declining)
        try await waitUntil("the launch's pull") {
            p.engine.launchPullsEndedForTesting > 0 && !p.engine.cloudRestoreInProgress
        }
        p.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        p.cloud.noteAccountChanged()
        await p.cloud.refreshAccountState()
        XCTAssertFalse(declining.verified)
        XCTAssertTrue(try home(p).contains(HomeView.iCloudWaitingRow), "a control: waiting for account-a")
        p.cloud.accountIdentityForTesting = { "account-b" }
        let result = await p.engine.verifyCloudAccess()
        XCTAssertEqual(result, .notVerified)
        XCTAssertFalse(declining.verified)
        XCTAssertEqual(declining.enrolledAccount, "account-a", "nothing granted")
        p.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        let shown = try home(p)
        XCTAssertFalse(shown.contains(HomeView.iCloudWaitingRow), "\(shown)")
        XCTAssertTrue(shown.contains("iCloud verification needed"), "\(shown)")
        XCTAssertFalse(try eventLog(p).contains(Self.unreadWords))
    }

    /// A deep read failing, then Home's shorter read finishing with two records it cannot read: the deeper retry stays
    /// up, and the count is the finished read's (h2). Red: no count.
    func testAShorterFinishedPullUpdatesTheCount() async throws {
        let p = try await settledPhone()
        p.engine.requiresCloudLeaseForTesting = true
        p.engine.cloudUnreadableForTesting = 0
        p.engine.cloudFetchForTesting = { _ in ([], false) }
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 0))
        p.engine.cloudUnreadableForTesting = 2
        p.engine.cloudFetchForTesting = { _ in ([], true) }
        await p.engine.pullForHome()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 2))
    }

    /// The same for an alert's pull: a failed deep read counted three, the alert's finished read counts one (h2). Red:
    /// three.
    func testAnAlertsFinishedPullUpdatesTheCount() async throws {
        let p = try await settledPhone()
        p.engine.requiresCloudLeaseForTesting = true
        p.engine.cloudUnreadableForTesting = 3
        p.engine.cloudFetchForTesting = { _ in ([], false) }
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 3))
        p.engine.cloudUnreadableForTesting = 1
        p.engine.cloudFetchForTesting = { _ in ([], true) }
        _ = await p.engine.handleRemotePush()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 1))
    }

    /// Signed out after a verification: the enrollment's notice, which Settings shows under "Cloud access paused", no
    /// longer says the installation is verified (h3). Red: the verified caption stayed.
    func testSignOutDropsTheVerifiedCaption() async throws {
        let p = try await settledPhone()
        XCTAssertEqual(p.enrollment.notice, Self.verifiedCaption, "a control")
        p.cloud.accountIdentityForTesting = { throw CKError(.notAuthenticated) }
        p.cloud.accountStatusForTesting = .noAccount
        await p.cloud.refreshAccountState()
        await p.engine.eventLogPullDown()
        XCTAssertFalse(p.enrollment.verified)
        XCTAssertNotEqual(p.enrollment.notice, Self.verifiedCaption)
        p.cloud.accountIdentityForTesting = { "account-a" }
        p.cloud.accountStatusForTesting = .available
        _ = await p.cloud.acquireCloudLease()
        XCTAssertTrue(p.enrollment.verified)
        XCTAssertEqual(p.enrollment.notice, Self.verifiedCaption, "verified again, said again")
    }

    // gpt6.3-astra's four checks (h5): they pass before the fix, and each fails under the mutation it names.

    /// A deep failure, the verification lost, then two shorter reads: the second, finishing, clears the line, as the
    /// lost verification forgot the deep one's depth (h5's M1). Coverage.
    func testLosingTheVerificationForgetsTheDepth() async throws {
        let p = try await settledPhone()
        p.engine.requiresCloudLeaseForTesting = true
        let asked = Asked()
        p.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            return ([], false)
        }
        await p.engine.eventLogPullDown()
        p.cloud.noteAccountChanged()
        XCTAssertNil(p.engine.lastCloudPull)
        await p.engine.pullForHome()
        XCTAssertTrue(p.enrollment.verified)
        XCTAssertEqual(p.engine.lastCloudPull?.complete, false)
        p.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            return ([], true)
        }
        await p.engine.pullForHome()
        XCTAssertEqual(asked.limits, [EventStore.maxEvents, CloudExfiltrator.fetchPageSize, CloudExfiltrator.fetchPageSize])
        XCTAssertEqual(p.engine.lastCloudPull?.complete, true)
    }

    /// Backup already off, verified, the log empty with a restore owed: Q7, as the backup switch decides nothing for
    /// a read (h5's M2). Coverage.
    func testQ7WithBackupAlreadyOff() async throws {
        let p = try await Item265Rig.phone { $0.cloudBackup = false }
        try await waitUntil("the launch's pull") {
            p.engine.launchPullsEndedForTesting > 0 && !p.engine.cloudRestoreInProgress
        }
        XCTAssertTrue(p.enrollment.verified)
        XCTAssertFalse(p.enrollment.newEventsBindToVerifiedAccount, "a control: new events stay on this phone")
        XCTAssertTrue(p.store.events.isEmpty)
        XCTAssertNotNil(p.store.restoreOwedSince)
        XCTAssertTrue(try eventLog(p).contains(Self.unreadWords))
    }

    /// A listing's error 36, then the test record's reply lost: no answer, not Q2's words (h5's M3). Coverage.
    func testAListingThirtySixThenNoAnswerSaysNoAnswer() async throws {
        let p = try await settledPhone()
        listingWithAThirtySix(p) { _ in throw CKError(.serverResponseLost) }
        let answer = await p.cloud.sendTestAlert(id: UUID(), alertsWanted: { true })
        XCTAssertEqual(answer.setupDone, true)
        XCTAssertEqual(answer.outcome, .noAnswer)
    }

    /// Verify's own read, its lookup failing on the network after the three of the verification: the line (h5's M4).
    /// Coverage.
    func testVerifysOwnLookupFailingPutsUpTheLine() async throws {
        let p = try await settledPhone()
        let noticed = Asked()
        p.cloud.accountIdentityForTesting = {
            noticed.add(1)
            throw CKError(.networkFailure)
        }
        p.cloud.noteAccountChanged()
        try await waitUntil("the notice's own lookup (full-82), before the ones counted here") { !noticed.limits.isEmpty }
        let before = p.engine.launchPullsEndedForTesting
        let lookups = Asked()
        p.cloud.accountIdentityForTesting = {
            lookups.add(1)
            if lookups.limits.count <= 3 { return "account-a" }
            throw CKError(.networkFailure)
        }
        let verified = await p.engine.verifyCloudAccess()
        XCTAssertEqual(verified, .verified(followUp: true))
        try await waitUntil("Verify's own read") {
            p.engine.launchPullsEndedForTesting > before && !p.engine.cloudRestoreInProgress
        }
        XCTAssertTrue(p.enrollment.verified)
        XCTAssertGreaterThanOrEqual(lookups.limits.count, 4)
        XCTAssertEqual(p.engine.lastCloudPull?.complete, false)
    }

    // gpt6.3-astra's three checks from the follow-up look (i2): they pass, and each fails under the mutation it names.

    /// A declined Verify for another account: the hold its lookup notes is in the grant's file, so it survives an offline
    /// relaunch before any lookup (i2's M1; through the uploader, whose lookup notes it since item 277). Coverage.
    func testADeclinedVerifysHoldSurvivesARelaunch() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("declined-relaunch.json")
        let first = CloudEnrollment(file: file, authenticate: { _ in true })
        let saved = await first.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(saved)
        let declining = CloudEnrollment(file: file, authenticate: { _ in false })
        let cloud = CloudExfiltrator(enrollment: declining)
        cloud.accountStatusForTesting = .available
        cloud.accountIdentityForTesting = { "account-b" }
        let declined = await cloud.enrollCloudAccess()
        XCTAssertEqual(declined, .notVerified)
        XCTAssertFalse(declining.newEventsBindToVerifiedAccount, "held at once")
        let relaunched = CloudEnrollment(file: file, authenticate: { _ in true })
        XCTAssertEqual(relaunched.enrolledAccount, "account-a", "nothing granted")
        XCTAssertFalse(relaunched.verified)
        XCTAssertFalse(relaunched.newEventsBindToVerifiedAccount, "the hold survives the relaunch")
    }

    /// A deep read failing with three records it cannot read, then Home's shorter read finishing with none: no count,
    /// the deeper retry still up (i2's M2). Coverage.
    func testAShorterFinishedPullWithNoneClearsTheCount() async throws {
        let p = try await settledPhone()
        p.engine.requiresCloudLeaseForTesting = true
        p.engine.cloudUnreadableForTesting = 3
        p.engine.cloudFetchForTesting = { _ in ([], false) }
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 3))
        p.engine.cloudUnreadableForTesting = 0
        p.engine.cloudFetchForTesting = { _ in ([], true) }
        await p.engine.pullForHome()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 0))
    }

    /// Two shorter finished reads after a deep failure, each with its own count: each count shown, the deeper retry up
    /// until a read as deep finishes (i2's M4). Coverage.
    func testTwoShorterFinishedPullsLeaveTheDeeperRetry() async throws {
        let p = try await settledPhone()
        p.engine.requiresCloudLeaseForTesting = true
        p.engine.cloudUnreadableForTesting = 3
        p.engine.cloudFetchForTesting = { _ in ([], false) }
        await p.engine.eventLogPullDown()
        p.engine.cloudUnreadableForTesting = 1
        p.engine.cloudFetchForTesting = { _ in ([], true) }
        _ = await p.engine.handleRemotePush()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 1))
        p.engine.cloudUnreadableForTesting = 2
        await p.engine.pullForHome()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: false, unreadable: 2), "the deeper retry stays up")
        p.engine.cloudUnreadableForTesting = 0
        await p.engine.eventLogPullDown()
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: true, unreadable: 0))
    }

    /// Home asks iOS about the iCloud account as it appears, and iOS doesn't answer. After its ten seconds, here half a second, Home says
    /// that iCloud has an error. With a longer limit it would go on saying "iCloud ready", its last answer, all that time (BACKLOG 290, the
    /// audit's 18).
    func testHomeShowsAnErrorOnceIOSHasNotAnsweredInTenSeconds() async throws {
        let p = try await settledPhone()
        CloudEnrollment.sharedForTesting = p.enrollment   // the one Home observes
        let before = try home(p)
        XCTAssertTrue(before.contains("iCloud ready"), "a control: iOS's last answer: \(before)")
        CloudExfiltrator.deadlineScaleForTesting = 0.05
        var asked = 0
        p.cloud.accountStatusForTesting = nil
        p.cloud.accountStatusAskForTesting = { _ in asked += 1 }   // and no answer
        let screen = HomeView()
            .environmentObject(p.engine).environmentObject(p.settings).environmentObject(p.cloud)
            .environmentObject(p.store)
        _ = try await shownOnScreen(screen, until: { $0.contains("iCloud error - check iCloud in iOS Settings") }, timeout: .seconds(10))
        XCTAssertGreaterThan(asked, 0, "a control: Home asked iOS")
    }
}

/// iOS's account-status answers as a test gives them: at once (`at`, or `next` once), or waiting until released. Shared
/// with the round m7 tests (1.16's feature 1).
@MainActor
final class StatusAnswers {
    private(set) var asked = 0
    private var waiters: [CheckedContinuation<CKAccountStatus, Error>] = []
    private var steady: CKAccountStatus?
    /// The next answer, and every one after it.
    var next: CKAccountStatus?

    init(at steady: CKAccountStatus?) { self.steady = steady }

    var holding: Int { waiters.count }

    func answer() async throws -> CKAccountStatus {
        asked += 1
        if let next {
            self.next = nil
            steady = next
            return next
        }
        if let steady { return steady }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    /// Answers the first (or the last) waiting check with `status`.
    func release(first: Bool, with status: CKAccountStatus) {
        guard !waiters.isEmpty else { return }
        let waiting = first ? waiters.removeFirst() : waiters.removeLast()
        waiting.resume(returning: status)
    }
}
