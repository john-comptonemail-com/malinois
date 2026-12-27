//
//  Item248RoundM4Tests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round m4 (the owner, 2026-11-21: "a, wording approved"): the look at round m3 by gpt6.2-astra
//  (GPT-6), answered by the owner's rule. A test clears the last test's line as it begins, and "Sent at" names the
//  send's minute (GPT-6-m3.1, m3.3); the alerts switch reads the notifications again right after iOS's prompt, whatever
//  iCloud answers (m3.2); a test that repairs the alert setup says so once the setup is done (m3.12); a full iCloud's
//  refusal belongs to the account this iPhone is verified for: iCloud naming another clears it, the first lookup after
//  a launch included, and a lookup that fails or iOS's account notice alone clears nothing (m3.4, m3.5); a save clears
//  only a refusal noted before it began (m3.6); offline beside a full iCloud the test's reason is the full-iCloud line
//  (m3.7); the earlier records' removal reads the backup switch and the list again before each record (m3.8, m3.9); a
//  countdown ends a test's sending at once, and a late answer leaves a newer test alone (m3.10); Home's invitation
//  reads the enrollment's file only when the cheap conditions hold, and a damaged file is not announced again at each
//  read (m3.17); no test begins while the alerts switch's change is under way (m3.11); "Arm anyway" on the mounted
//  screen once the first-arm screen has gone (m3.14, a guard). Written before the change, red at that commit; the
//  tests named as guards pass on both sides.
//

import XCTest
import CloudKit
import Combine
import SwiftUI
@testable import Malinois

@MainActor
final class Item248RoundM4Tests: XCTestCase {

    nonisolated private static let settingsKey = "com.malinois.settings"
    /// Round l's flags of the one-time screen, round j2's stored settings and canary, Home's Hide, and the folder a test
    /// made read-only, each put back by `tearDown`. Unsafe by the promise that XCTest calls `setUp`, the test and
    /// `tearDown` one after another on the main thread, and nothing else touches them.
    nonisolated(unsafe) private var briefingFlags: [Bool] = []
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated(unsafe) private var lockedFolder: (url: URL, permissions: Any)?
    nonisolated(unsafe) private var wasHidden = false

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248M4")
        briefingFlags = [OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedGuidedAccessBriefing,
                         OnboardingState.acknowledgedVoiceControlBriefing, OnboardingState.acknowledgedSideButtonBriefing,
                         OnboardingState.acknowledgedNoDeleteBriefing]
        OnboardingState.acknowledgedDisarmBriefing = true
        OnboardingState.acknowledgedGuidedAccessBriefing = true
        OnboardingState.acknowledgedVoiceControlBriefing = true
        OnboardingState.acknowledgedSideButtonBriefing = true
        OnboardingState.acknowledgedNoDeleteBriefing = true
        wasHidden = OnboardingState.notificationAskHidden
        OnboardingState.notificationAskHidden = false
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem248M4Canary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canaryFolder.appendingPathComponent("canary")
        clearTheTestsKeys()
    }

    override func tearDown() {
        restoreFolderPermissions()
        clearTheTestsKeys()
        TestIsolation.tearDown()
        if briefingFlags.count == 5 {
            OnboardingState.acknowledgedDisarmBriefing = briefingFlags[0]
            OnboardingState.acknowledgedGuidedAccessBriefing = briefingFlags[1]
            OnboardingState.acknowledgedVoiceControlBriefing = briefingFlags[2]
            OnboardingState.acknowledgedSideButtonBriefing = briefingFlags[3]
            OnboardingState.acknowledgedNoDeleteBriefing = briefingFlags[4]
        }
        OnboardingState.notificationAskHidden = wasHidden
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) } else { defaults.removeObject(forKey: Self.settingsKey) }
        AppSettings.canaryURLOverrideForTesting = nil
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: canaryFolder.path)
        try? FileManager.default.removeItem(at: canaryFolder)
        super.tearDown()
    }

    nonisolated private func clearTheTestsKeys() {
        let defaults = UserDefaults.standard
        for key in [TestAlert.lastStartKey, CloudExfiltrator.lastTestRecordKey, CloudExfiltrator.testRecordsToRemoveKey,
                    MonitoringEngine.retiredFullICloudRefusalKey] {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: - The line under the button (GPT-6-m3.1, m3.3)

    /// A second test clears the first one's line as it begins: while it sends, the button says so alone. Red: the first
    /// test's "Sent at …" beside "Sending the test…".
    func testASecondTestClearsTheFirstOnesLineAsItBegins() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.testAlertLine?.hasPrefix("Sent at ") ?? false, "the first test's line")
        allowAnotherTest(rig)
        let gate = Gate()
        cloud.testRecordSaveForTesting = { record in
            await gate.wait()
            calls.recordsSaved.append(record.recordID.recordName)
        }
        let sending = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the second test's record waits")
        XCTAssertTrue(rig.engine.testAlertSending, "the second test is sending")
        XCTAssertNil(rig.engine.testAlertLine, "the first test's line went as the second began")
        gate.open()
        await sending.value
    }

    /// "Sent at" names the minute the test went, not the minute of the tap; the minute between tests still counts from
    /// the tap. Red: the tap's minute, and the watch's part stamped with the clock's own time. The clock answers the
    /// tap's time until iCloud has taken the test's record, so a time read before the send ends names the tap's minute
    /// (GPT-6-m4.8: a clock that answered the send's time at its second read passed a read taken at the tap).
    func testSentAtNamesTheMinuteOfTheSendNotOfTheTap() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: true)
        let tap = Date(timeIntervalSince1970: 1_800_000_059)   // a minute's 59th second
        let sent = tap.addingTimeInterval(31)                  // the next minute
        let saved = Counter()
        cloud.testRecordSaveForTesting = { record in
            saved.count += 1
            calls.recordsSaved.append(record.recordID.recordName)
        }
        rig.engine.testAlertNowForTesting = { saved.count == 0 ? tap : sent }
        await rig.engine.sendTestAlert()
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.sentLine(at: sent, watch: true), "the send's minute")
        XCTAssertEqual(calls.watchSent.first?.at, sent, "the watch's part says the same time")
        XCTAssertEqual(UserDefaults.standard.object(forKey: TestAlert.lastStartKey) as? Date, tap,
                       "the minute between tests counts from the tap")
    }

    // MARK: - The alerts switch and the notifications (GPT-6-m3.2)

    /// Turning the alerts on asks iOS for notifications when it never was, then reads them again at once, before
    /// iCloud's answer and whatever it is, so Settings' row and Home no longer offer "Allow" after the owner's answer.
    /// Red: read only once iCloud's change landed.
    func testTheSwitchReadsTheNotificationsRightAfterThePromptWhateverICloudAnswers() async {
        let steps = Steps()
        let landed = await MonitoringEngine.changeCrossDeviceAlerts(
            to: true, ask: { steps.list.append("ask") }, readAgain: { steps.list.append("read") },
            change: { _ in
                steps.list.append("change")
                return false   // iCloud could not confirm it
            })
        XCTAssertFalse(landed)
        XCTAssertEqual(steps.list, ["ask", "read", "change"], "read right after the prompt, though the change failed")
    }

    // MARK: - The alert setup's answer (GPT-6-m3.12)

    /// A test that repairs the alert setup says so once the setup is done, while its own subscription and record are
    /// still under way. Red: "aren't set up yet" stayed until the test's record returned.
    func testATestThatRepairsTheSetupAnswersBeforeItsOwnRecord() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let generation = rig.engine.beginAlertSetup()
        rig.engine.noteAlertSetup(generation, nothingOwed: false)
        XCTAssertTrue(rig.engine.alertSetupOwed, "an arm's setup did not finish")
        let gate = Gate()
        cloud.testRecordSaveForTesting = { record in
            await gate.wait()
            calls.recordsSaved.append(record.recordID.recordName)
        }
        let sending = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the test's record waits, the setup done")
        XCTAssertFalse(rig.engine.alertSetupOwed, "the setup's answer is given once the setup is done")
        gate.open()
        await sending.value
        XCTAssertFalse(rig.engine.alertSetupOwed)
    }

    // MARK: - The full-iCloud refusal and its account (GPT-6-m3.4, m3.5)

    /// A lookup that fails with an error iCloud does not classify forgets nothing: the same account named again still
    /// has its full iCloud. Red: the failed lookup deleted the saved refusal. Since 1.15 none is saved, and a launch names
    /// no full iCloud until the next ARM tap's check (BACKLOG 265's group 3, part 3(c)).
    func testALookupThatFailsKeepsTheSavedRefusal() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertNil(savedRefusal(), "none saved")
        cloud.accountIdentityForTesting = { throw CKError(.internalError) }
        _ = await cloud.userRecordName()
        cloud.accountIdentityForTesting = { "account-a" }
        _ = await cloud.userRecordName()
        XCTAssertNil(savedRefusal(), "the same account: none saved")
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "and shown")
        XCTAssertFalse(relaunch().cloudPushRefusedForQuota, "a launch names none")
    }

    /// iOS's notice that the account changed forgets nothing by itself: iCloud then naming the same account keeps the
    /// refusal. Red: the notice deleted it. Since 1.15 none is saved (BACKLOG 265's group 3, part 3(c)).
    func testTheAccountNoticeAloneKeepsTheSavedRefusal() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.enrollment.verified, "verified, before the notice")
        NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
        let noticed = await waitUntil(timeout: 3) { !rig.enrollment.verified }
        XCTAssertTrue(noticed, "the notice was taken")
        _ = await cloud.userRecordName()
        XCTAssertNil(savedRefusal(), "the same account: none saved")
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "and shown")
    }

    /// Another account named in the same run clears the full-iCloud lines with the saved refusal: they are the verified
    /// account's, not this one's. Red: the lines stayed, warning of another account's storage.
    func testAnotherAccountInTheSameRunClearsTheLines() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "full")
        cloud.accountIdentityForTesting = { "account-b" }
        NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
        _ = await waitUntil(timeout: 3) { !rig.enrollment.verified }
        _ = await cloud.userRecordName()
        XCTAssertFalse(rig.engine.cloudPushRefusedForQuota, "another account: no full iCloud named")
        XCTAssertFalse(rig.engine.cloudPushRefused)
        XCTAssertNil(savedRefusal(), "and nothing saved")
    }

    /// After a launch, the first lookup that names an account other than the verified one clears the refusal the launch
    /// restored. Red: the first lookup after a launch was never taken for a change. Since 1.15 a launch restores none, and
    /// removes the key a 1.14 install left (BACKLOG 265's group 3, part 3(c)).
    func testTheFirstLookupAfterALaunchNamingAnotherAccountClearsTheRefusal() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertNil(savedRefusal(), "none saved")
        UserDefaults.standard.set(true, forKey: MonitoringEngine.retiredFullICloudRefusalKey)   // as 1.14 left it
        let next = CloudExfiltrator(enrollment: CloudEnrollment(file: rig.enrollmentFile, authenticate: { _ in true }))
        next.accountIdentityForTesting = { "account-b" }
        let engine = relaunch(cloud: next)
        XCTAssertFalse(engine.cloudPushRefusedForQuota, "the launch shows no saved refusal")
        XCTAssertNil(savedRefusal(), "and removes the one 1.14 left")
        _ = await next.userRecordName()
        XCTAssertFalse(engine.cloudPushRefusedForQuota, "another account than the one that met it")
        XCTAssertNil(savedRefusal(), "forgotten")
    }

    /// Guard: after a launch, iCloud naming the verified account keeps the restored refusal until a save goes through.
    /// Since 1.15 a launch restores none: the same account names no full iCloud until the next check (BACKLOG 265's group
    /// 3, part 3(c)).
    func testTheSameAccountAfterALaunchKeepsTheRefusal() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        let next = CloudExfiltrator(enrollment: CloudEnrollment(file: rig.enrollmentFile, authenticate: { _ in true }))
        next.accountIdentityForTesting = { "account-a" }
        let engine = relaunch(cloud: next)
        _ = await next.userRecordName()
        XCTAssertFalse(engine.cloudPushRefusedForQuota, "the same account: nothing named until the next check")
        XCTAssertNil(savedRefusal(), "none saved")
    }

    // MARK: - A save clears only an older refusal (GPT-6-m3.6)

    /// A disarm record that began before a test met a full iCloud does not clear that refusal when it returns, after its
    /// disarm signal. Red: both warnings went, though nothing had gone through since the test.
    func testADisarmRecordBegunBeforeATestsRefusalDoesNotClearIt() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let gate = Gate()
        cloud.saveAttemptForTesting = { records in
            if records.first?.recordType == CloudExfiltrator.disarmSignalRecordTypeV2 { await gate.wait() }
        }
        var disarmed = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: "disarmed")
        disarmed.armedSession = UUID().uuidString
        rig.enrollment.registerLocalEvent(disarmed)
        rig.store.add(disarmed)
        let pushing = Task { await rig.engine.exfiltrate(disarmed) }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the disarm record landed; its signal is under way")
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "a test met a full iCloud")
        gate.open()
        _ = await pushing.value
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "the disarm record began before it: the refusal stays")
        XCTAssertNil(savedRefusal(), "none saved (since 1.15)")
    }

    /// An evidence upload that began before a test met a full iCloud does not clear that refusal when it goes through.
    /// Red: the upload's success cleared it.
    func testAnUploadBegunBeforeATestsRefusalDoesNotClearIt() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let gate = Gate()
        cloud.saveAttemptForTesting = { _ in await gate.wait() }
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        rig.enrollment.registerLocalEvent(event)
        rig.store.add(event)
        let pushing = Task { await rig.engine.exfiltrate(event) }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the upload is under way")
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "a test met a full iCloud")
        gate.open()
        let uploaded = await pushing.value
        XCTAssertTrue(uploaded, "the upload went through")
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "it began before the refusal: the refusal stays")
    }

    // MARK: - The test's reason beside a full iCloud (GPT-6-m3.7)

    /// Offline beside a full iCloud, the test's reason is the full-iCloud line, as the list says; online, the test is
    /// still tried. Red: "No network right now: uploads and alerts wait until there is one."
    func testOfflineBesideAFullICloudTheTestsReasonIsTheFullICloudLine() {
        XCTAssertEqual(TestAlert.iCloudReason(input { $0.online = false; $0.uploadRefused = true; $0.refusedForQuota = true }),
                       ArmCheck.iCloudFullLine)
        XCTAssertNil(TestAlert.iCloudReason(input { $0.uploadRefused = true; $0.refusedForQuota = true }),
                     "online, a test is tried")
        XCTAssertEqual(TestAlert.iCloudReason(input { $0.online = false }), ArmCheck.noNetworkUploadsLine,
                       "offline alone, as before")
    }

    // MARK: - The earlier records' removal (GPT-6-m3.8, m3.9)

    /// Backup turned off while a removal is under way: the next record is not removed, and stays listed. Red: the next
    /// removal went with backup off.
    func testTurningBackupOffStopsTheNextRemoval() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let older = CloudExfiltrator.testRecordPrefix + UUID().uuidString
        let last = CloudExfiltrator.testRecordPrefix + UUID().uuidString
        UserDefaults.standard.set([older], forKey: CloudExfiltrator.testRecordsToRemoveKey)
        UserDefaults.standard.set(last, forKey: CloudExfiltrator.lastTestRecordKey)
        let gate = Gate()
        cloud.testRecordDeleteForTesting = { name in
            calls.recordsDeleted.append(name)
            if calls.recordsDeleted.count == 1 { await gate.wait() }
            return true
        }
        let sending = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the first removal is under way")
        cloud.backupOn = { false }
        gate.open()
        await sending.value
        XCTAssertEqual(calls.recordsDeleted, [older], "no removal once backup is off")
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: CloudExfiltrator.testRecordsToRemoveKey), [last],
                       "the rest stays listed")
    }

    /// A removal under way when a later test lists another record removes that one too: no record is left listed with
    /// no removal under way. Red: the later record stayed until the next test.
    func testRemovalsThatOverlapLeaveNoRecordListed() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        await rig.engine.sendTestAlert()
        let first = try XCTUnwrap(calls.recordsSaved.first)
        allowAnotherTest(rig)
        let gate = Gate()
        cloud.testRecordDeleteForTesting = { name in
            calls.recordsDeleted.append(name)
            if calls.recordsDeleted.count == 1 { await gate.wait() }
            return true
        }
        let second = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the second test's removal of the first record is under way")
        let secondRecord = try XCTUnwrap(calls.recordsSaved.last)
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()   // its own removal finds one under way
        gate.open()
        await second.value
        XCTAssertEqual(calls.recordsDeleted, [first, secondRecord], "the removal under way took the later one too")
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: CloudExfiltrator.testRecordsToRemoveKey) ?? [], [],
                       "none left listed")
    }

    // MARK: - A countdown and the sending (GPT-6-m3.10)

    /// A countdown ends the test's sending at once: back on the first screen the button no longer says "Sending the
    /// test…", and the minute since the tap still counts. Red: "Sending" until the old test's call returned.
    func testACountdownEndsTheSendingAtOnce() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let gate = Gate()
        cloud.testRecordSaveForTesting = { record in
            await gate.wait()
            calls.recordsSaved.append(record.recordID.recordName)
        }
        rig.engine.beginArming()
        let sending = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the test's record waits")
        rig.engine.startCountdownTapped()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown")
        XCTAssertFalse(rig.engine.testAlertSending, "the countdown ended the sending")
        rig.engine.cancelArming()
        XCTAssertEqual(rig.engine.testAlertAvailability, .greyed(TestAlert.againLine), "the minute still counts")
        gate.open()
        await sending.value
    }

    /// A test that a countdown ended, answering late, leaves a newer test's sending and line alone. Red: the old answer
    /// ended the newer test's "Sending".
    func testALateAnswerLeavesANewerTestAlone() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        let gates = Gates()
        cloud.testRecordSaveForTesting = { record in
            await gates.next().wait()
            calls.recordsSaved.append(record.recordID.recordName)
        }
        rig.engine.beginArming()
        let first = Task { await rig.engine.sendTestAlert() }
        let firstHeld = await waitUntil(timeout: 3) { gates.waiting(0) }
        XCTAssertTrue(firstHeld, "the first test's record waits")
        rig.engine.startCountdownTapped()
        rig.engine.cancelArming()
        allowAnotherTest(rig)
        let second = Task { await rig.engine.sendTestAlert() }
        let secondHeld = await waitUntil(timeout: 3) { gates.waiting(1) }
        XCTAssertTrue(secondHeld, "a newer test is under way")
        gates.open(0)
        await first.value
        XCTAssertTrue(rig.engine.testAlertSending, "the newer test is still sending")
        gates.openAll()
        await second.value
        XCTAssertTrue(rig.engine.testAlertLine?.hasPrefix("Sent at ") ?? false, "and its line is its own")
    }

    // MARK: - Home's invitation and the enrollment's file (GPT-6-m3.17)

    /// With the alerts off, Home's invitation reads no file: drawing Home again announces nothing. The damaged file is
    /// taken away after the launch's read, so a read now would find none and start a new grant, which announces itself:
    /// the test sees the read, whatever the notice does. Red: each read retried the enrollment's file.
    func testHomesInvitationReadsNoFileWhenItCannotShow() async throws {
        let (engine, enrollment, settings, file) = try await makeDamagedEnrollmentRig()
        settings.notifyOtherDevices = false
        try FileManager.default.removeItem(at: file)
        let published = Counter()
        let watching = enrollment.objectWillChange.sink { _ in published.count += 1 }
        defer { watching.cancel() }
        for _ in 0..<3 { XCTAssertFalse(engine.notificationAskDue) }
        XCTAssertEqual(published.count, 0, "no file read, nothing announced")
    }

    /// Where the invitation's cheap conditions hold, a damaged enrollment file is read, but its notice, unchanged, is not
    /// announced again. Red: announced at each read.
    func testADamagedEnrollmentFileIsNotAnnouncedAgainAtEachRead() async throws {
        let (engine, enrollment, _, _) = try await makeDamagedEnrollmentRig()
        let published = Counter()
        let watching = enrollment.objectWillChange.sink { _ in published.count += 1 }
        defer { watching.cancel() }
        for _ in 0..<3 { XCTAssertFalse(engine.notificationAskDue, "no verified installation, no other device") }
        XCTAssertEqual(published.count, 0, "the same notice, not announced again")
    }

    // MARK: - The switch's change and a test (GPT-6-m3.11)

    /// No test begins while the alerts switch's change is under way: nothing is sent, no line says alerts are off, and
    /// the minute is not used. Red: the watch's part went, the line said Cross-device alerts were off, the minute was used.
    func testNoTestBeginsWhileTheSwitchIsChanging() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: true)
        let gate = Gate()
        cloud.accountIdentityForTesting = {
            await gate.wait()
            return "account-a"
        }
        let changing = Task { await cloud.setCrossDeviceAlerts(false) }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the switch's change is under way")
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.watchSent, [], "no watch part")
        XCTAssertNil(rig.engine.testAlertLine, "no line")
        XCTAssertNil(UserDefaults.standard.object(forKey: TestAlert.lastStartKey), "the minute not used")
        gate.open()
        _ = await changing.value
    }

    // MARK: - "Arm anyway" on the mounted screen (GPT-6-m3.14)

    /// Guard: on the mounted arming screen, the first-arm screen is presented, and once "I understand" has closed it the
    /// "Arm anyway" alert is up, with its button: the screen's own dismissal asks it, not the test.
    func testArmAnywayAppearsOnTheMountedScreenOnceTheBriefingHasGone() async throws {
        OnboardingState.acknowledgedDisarmBriefing = false
        let rig = makeArmRig()
        rig.engine.beginArming()
        let screen = try layOut(ArmingView().environmentObject(rig.engine).environmentObject(rig.entitlements)
            .environmentObject(rig.settings))
        defer { screen.close() }
        rig.engine.startCountdownTapped()
        let briefing = await waitUntil(timeout: 5) { screen.host.presentedViewController != nil }
        XCTAssertTrue(briefing, "the first-arm screen is presented")
        try await makeTheLogFail(rig.store)
        rig.engine.acknowledgeFirstArmBriefing()
        let asked = await waitUntil(timeout: 8) { Self.armAnywayAlert(over: screen.host) != nil }
        XCTAssertTrue(asked, "once it has gone, the alert is up")
        let buttons = Self.armAnywayAlert(over: screen.host)?.actions.map(\.title) ?? []
        XCTAssertTrue(buttons.contains(ArmCheck.armAnywayButton), "\(buttons)")
        rig.engine.armAnywayAsked = false
        _ = await waitUntil(timeout: 5) { screen.host.presentedViewController == nil }
        rig.engine.cancelArming()
    }

    // MARK: - Rigs and waits

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let entitlements: ProEntitlements
        let enrollment: CloudEnrollment
        let enrollmentFile: URL
    }

    private final class Calls {
        var recordError: Error?
        var recordsSaved: [String] = []
        var recordsDeleted: [String] = []
        var watchSent: [WatchAlertMessage] = []
    }

    private final class Counter { var count = 0 }
    private final class Steps { var list: [String] = [] }

    /// Round m3's rig: an installation verified for "account-a", Pro, alerts and backup on, online, with iCloud's and the
    /// watch's answers stood in.
    private func makeTestRig(watch: Bool) async throws -> (Rig, CloudExfiltrator, Calls) {
        let (enrollment, file) = try await verifiedEnrollment()
        let calls = Calls()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { [] }
        cloud.subscriptionSaveForTesting = { _ in true }
        cloud.readSubmitForTesting = { _ in }
        // The ARM tap's check of iCloud (BACKLOG 265's group 3, part 3), answered here as the rig answers the arm's other
        // iCloud calls: its real save would mark iCloud unavailable on the simulator, and the test alert with it.
        cloud.armCheckSaveForTesting = { _, _ in }
        cloud.armCheckDeleteForTesting = { _ in true }
        cloud.readDeadlineForTesting = 0.2
        cloud.testRecordSaveForTesting = { record in
            if let error = calls.recordError { throw error }
            calls.recordsSaved.append(record.recordID.recordName)
        }
        cloud.testRecordDeleteForTesting = { name in
            calls.recordsDeleted.append(name)
            return true
        }
        let arm = makeArmRig(cloud: cloud) {
            $0.responseMode = .siren
            $0.notifyOtherDevices = true
            $0.cloudBackup = true
        }
        arm.engine.testAlertWatchReadyForTesting = watch
        arm.engine.testAlertWatchSendForTesting = { message in calls.watchSent.append(message) }
        let rig = Rig(engine: arm.engine, store: arm.store, settings: arm.settings, entitlements: arm.entitlements,
                      enrollment: enrollment, enrollmentFile: file)
        return (rig, cloud, calls)
    }

    /// Round l's rig: no camera or microphone tripwire, the volume and passcode stood in, a minute's countdown.
    private func makeArmRig(cloud: CloudExfiltrator = CloudExfiltrator(), configure: (AppSettings) -> Void = { _ in })
        -> (engine: MonitoringEngine, store: EventStore, settings: AppSettings, entitlements: ProEntitlements) {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        settings.responseMode = .alert
        settings.jammingResponse = true
        settings.enabledSensors = [.touch, .motion]
        configure(settings)
        let store = EventStore()
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        return (engine, store, settings, entitlements)
    }

    /// An installation whose enrollment file holds bytes that do not decode, Pro, alerts on, iCloud's account ready and
    /// iOS never asked for notifications: every condition of Home's invitation but a verification. Returns the file too.
    private func makeDamagedEnrollmentRig() async throws -> (MonitoringEngine, CloudEnrollment, AppSettings, URL) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a grant".utf8).write(to: file)
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .available
        cloud.accountIdentityForTesting = { "account-a" }
        let arm = makeArmRig(cloud: cloud) { $0.notifyOtherDevices = true }
        await cloud.refreshAccountState()
        arm.engine.setNotificationFactsForTesting(MonitoringEngine.NotificationFacts(authUndetermined: true))
        return (arm.engine, enrollment, arm.settings, file)
    }

    private func verifiedEnrollment() async throws -> (CloudEnrollment, URL) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        return (enrollment, file)
    }

    /// The minute between tests, taken back as a new launch an hour later would have it.
    private func allowAnotherTest(_ rig: Rig) {
        rig.engine.testAlertLastStart = nil
        UserDefaults.standard.set(Date().addingTimeInterval(-3600), forKey: TestAlert.lastStartKey)
    }

    /// A new launch's engine, on the same phone's stored state.
    private func relaunch(cloud: CloudExfiltrator = CloudExfiltrator()) -> MonitoringEngine {
        TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: EventStore(), cloud: cloud,
                                             camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
                                             timing: EngineCharacterizationTests.fastTiming, thermalState: { .nominal }))
    }

    private func savedRefusal() -> Any? { UserDefaults.standard.object(forKey: MonitoringEngine.retiredFullICloudRefusalKey) }

    nonisolated private func restoreFolderPermissions() {
        guard let locked = lockedFolder else { return }
        try? FileManager.default.setAttributes([.posixPermissions: locked.permissions], ofItemAtPath: locked.url.path)
        lockedFolder = nil
    }

    /// The event log's writes fail, as on a full disk (round l's way).
    private func makeTheLogFail(_ store: EventStore) async throws {
        let first = Date()
        store.add(Event(startDate: first, endDate: first, triggeredSensors: [.touch], cloudSyncState: .pending))
        store.drainIOForTesting()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let permissions = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions])
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        lockedFolder = (root, permissions)
        let second = Date()
        store.add(Event(startDate: second, endDate: second, triggeredSensors: [.touch], cloudSyncState: .pending))
        store.drainIOForTesting()
        let failed = await waitUntil(timeout: 5) { store.persistDegraded }
        XCTAssertTrue(failed, "the log's write must actually fail")
    }

    private func input(_ change: (inout ArmCheck.Input) -> Void) -> ArmCheck.Input {
        var input = ArmCheck.Input()
        change(&input)
        return input
    }

    /// The "Arm anyway" alert, wherever it is presented over `host`.
    private static func armAnywayAlert(over host: UIViewController) -> UIAlertController? {
        var shown = host.presentedViewController
        while let controller = shown {
            if let alert = controller as? UIAlertController, alert.title == ArmCheck.armAnywayTitle { return alert }
            shown = controller.presentedViewController
        }
        return nil
    }

    /// Holds a stand-in's answers until the test opens it: every caller's, since the rig's own launch work asks the same
    /// stand-ins (the checklist's "a test's gate holds every waiter").
    private final class Gate: @unchecked Sendable {
        private var continuations: [CheckedContinuation<Void, Never>] = []
        private(set) var waiting = false
        private var opened = false

        @MainActor func wait() async {
            guard !opened else { return }
            waiting = true
            await withCheckedContinuation { self.continuations.append($0) }
        }

        @MainActor func open() {
            opened = true
            let held = continuations
            continuations.removeAll()
            held.forEach { $0.resume() }
        }
    }

    /// One gate per call, in the order the calls come.
    @MainActor
    private final class Gates {
        private var gates: [Gate] = []

        func next() -> Gate {
            let gate = Gate()
            gates.append(gate)
            return gate
        }

        func waiting(_ index: Int) -> Bool { gates.indices.contains(index) && gates[index].waiting }
        func open(_ index: Int) { if gates.indices.contains(index) { gates[index].open() } }
        func openAll() { gates.forEach { $0.open() } }
    }

    private struct Screen {
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V) throws -> Screen {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 2_400)
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.isHidden = false
        return Screen(host: host, window: window)
    }

    /// Async tests wait by suspending (round k's rule): a run-loop wait inside one lets no main-actor work run.
    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
