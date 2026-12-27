//
//  Item265FirstRunVerificationTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 4, part 9 (docs/design/icloud-devices.md; ADR 0113): a one-time step at the end of PIN setup and
//  of PIN recovery offers Verify iCloud access on Pro. The verification answers with an outcome, its follow-up runs only
//  when the last lookup names the granted account or fails, a deeper pull asked while one runs is owed, and the words
//  say "through iCloud" where the paired watch is alerted without it.
//
//  The end look's fixes (gpt6.2-astra's and Gemini 4 Neon's looks; the owner's ruling of 2026-12-04): no step unless the
//  engine is disarmed; the answer before the follow-up; an owed pull behind one that did not run to the end; the hold a
//  last lookup of another account sets, and no follow-up after a stale one; the enrollment file read once it can be;
//  the first arm after the step, verified or not; Settings' no-account line. Written before the fixes, red at that commit.
//

import CloudKit
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item265FirstRunVerificationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisFirstRunVerification")
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.reinstallRecordOwedKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.reinstallRecordOwedKey)
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - When the step shows

    /// On Pro, with backup on, an enrollment file that names no account ever granted, and Guided Access off: the step
    /// shows. Red: never offered.
    func testTheStepShowsOnProForAnInstallationNeverVerified() {
        XCTAssertTrue(FirstRunVerification.stepWanted(pro: true, backupOn: true, noAccountEverGranted: true, guidedAccess: false,
                                                       disarmed: true))
    }

    /// Controls: no step on the free tier, with backup off, under Guided Access, or for an installation verified, sealed or
    /// damaged; and none while the entitlement check has not answered (a pinned limit).
    func testNoStepOtherwise() {
        XCTAssertFalse(FirstRunVerification.stepWanted(pro: false, backupOn: true, noAccountEverGranted: true, guidedAccess: false,
                                                       disarmed: true))
        XCTAssertFalse(FirstRunVerification.stepWanted(pro: true, backupOn: false, noAccountEverGranted: true, guidedAccess: false,
                                                       disarmed: true))
        XCTAssertFalse(FirstRunVerification.stepWanted(pro: true, backupOn: true, noAccountEverGranted: true, guidedAccess: true,
                                                       disarmed: true))
        XCTAssertFalse(FirstRunVerification.stepWanted(pro: true, backupOn: true, noAccountEverGranted: false, guidedAccess: false,
                                                       disarmed: true))
        XCTAssertFalse(FirstRunVerification.stepWanted(pro: nil, backupOn: true, noAccountEverGranted: true, guidedAccess: false,
                                                       disarmed: true),
                       "Pro not answered when the PIN step ends: no step")
    }

    /// No step while the engine is not disarmed, so it never covers a countdown (a recovery's end can start the owed
    /// re-arm) or an armed session, after PIN setup as after a recovery (gpt6.2-astra-5). Red: offered over the countdown.
    func testNoStepWhileTheEngineIsNotDisarmed() async throws {
        XCTAssertFalse(FirstRunVerification.stepWanted(pro: true, backupOn: true, noAccountEverGranted: true, guidedAccess: false,
                                                       disarmed: false))
        let phone = try await Item265Rig.phone(enrollment: try Self.neverVerified())
        XCTAssertTrue(phone.engine.firstRunVerificationWanted, "disarmed: offered")
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "the countdown")
        XCTAssertFalse(phone.engine.firstRunVerificationWanted, "not over the countdown")
        phone.engine.cancelArming()
    }

    /// After PIN setup the step comes first, then the trial welcome where that is due; after a recovery the step shows,
    /// once only when the recovery goes on to Set a PIN (its end offers it). Red: never offered.
    func testTheStepComesBeforeTheTrialWelcomeAndOnceAfterARecovery() {
        let afterSetup = FirstRunVerification.afterPINSetup(stepWanted: true, trialWelcomeDue: true)
        XCTAssertTrue(afterSetup.step)
        XCTAssertTrue(afterSetup.trialWelcome, "the trial welcome follows the step")
        XCTAssertTrue(FirstRunVerification.afterRecovery(goesOnToPINSetup: false, stepWanted: true))
        XCTAssertFalse(FirstRunVerification.afterRecovery(goesOnToPINSetup: true, stepWanted: true),
                       "the setup that follows offers it, once")
        XCTAssertEqual(FirstRunVerification.afterPINSetup(stepWanted: false, trialWelcomeDue: true).step, false)
    }

    /// A never-verified installation, read from the enrollment file: a file not there yet counts; a granted one does not.
    /// Red: never read.
    func testTheEnrollmentFileSaysWhetherAnAccountWasEverGranted() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        XCTAssertTrue(enrollment.noAccountEverGranted, "no file yet")
        let granted = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(granted)
        XCTAssertFalse(enrollment.noAccountEverGranted)
    }

    /// The engine offers it on a Pro installation never verified, whatever preferences a restore brought (nothing is saved
    /// for the step), and not on a verified one. Red: never.
    func testTheEngineOffersItOnAnInstallationNeverVerified() async throws {
        OnboardingState.hasSeenTrialWelcome = true   // a restored preferences file
        defer { OnboardingState.hasSeenTrialWelcome = false }
        let fresh = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let unverified = try await Item265Rig.phone(enrollment: CloudEnrollment(file: fresh, authenticate: { _ in true }))
        XCTAssertTrue(unverified.engine.firstRunVerificationWanted)
        let verified = try await Item265Rig.phone()
        XCTAssertFalse(verified.engine.firstRunVerificationWanted)
    }

    /// The step's words, approved with the design (2026-12-04), and since 1.16 the other devices' setup (BACKLOG 276's
    /// mythos-1; the owner, 2026-12-15: "words approved"), in build 96's words (BACKLOG 286's mythos-2; the owner,
    /// 2026-12-20: "Approve as written"), and by now without "With Pro," at their beginning (ADR 0128).
    func testTheStepsWordsAreTheApprovedOnes() {
        XCTAssertEqual(FirstRunVerification.title, "Back up to iCloud and alert your other devices")
        XCTAssertEqual(FirstRunVerification.text, "Malinois uploads evidence to your private iCloud and alerts "
            + "your other Apple devices through iCloud only after you verify iCloud access on this iPhone. Malinois won't "
            + "upload anything recorded before you verify. For the alerts on your other devices: on an iPhone or iPad, "
            + "install Malinois, set a PIN, verify iCloud access there too and allow notifications; on an Apple Watch, "
            + "open it once.")
        XCTAssertEqual(FirstRunVerification.underTheButton, "Uses Face ID, Touch ID, or your device passcode.")
        XCTAssertEqual(FirstRunVerification.noAccountLine,
                       "iCloud isn't available on this iPhone right now. When it is, verify in Settings → iCloud.")
    }

    /// An installation never verified: its grant file not there yet, in the test's folder.
    private static func neverVerified() throws -> CloudEnrollment {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        return CloudEnrollment(file: file, authenticate: { _ in true })
    }

    // MARK: - The outcome (-7, -41)

    /// An unverified uploader whose account lookups answer in turn from `answers` (nil: no account; "throw": a
    /// failure), the last repeating.
    private func uploader(_ answers: [String?]) throws -> CloudExfiltrator {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let cloud = CloudExfiltrator(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        cloud.accountStatusForTesting = .available
        var next = 0
        cloud.accountIdentityForTesting = {
            let answer = answers[min(next, answers.count - 1)]
            next += 1
            if answer == "throw" { throw CKError(.networkFailure) }
            return answer
        }
        return cloud
    }

    /// No account named before the device check: unavailable. Red: not verified.
    func testNoAccountBeforeTheCheckIsUnavailable() async throws {
        let cloud = try uploader([nil])
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .unavailable)
    }

    /// The grant written and the last lookup failing: verified, and the follow-up may run. Red: not verified.
    func testAGrantWrittenIsVerifiedWhenTheLastLookupFails() async throws {
        let cloud = try uploader(["account-a", "account-a", "throw"])
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .verified(followUp: true))
    }

    /// The grant written and the last lookup naming another account: verified, with no follow-up. Red: not verified.
    func testALastLookupNamingAnotherAccountIsVerifiedWithNoFollowUp() async throws {
        let cloud = try uploader(["account-a", "account-a", "account-b"])
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .verified(followUp: false))
    }

    /// Control: the grant written and the last lookup naming the granted account: verified, with the follow-up.
    func testAGrantConfirmedByTheLastLookupIsVerifiedWithTheFollowUp() async throws {
        let cloud = try uploader(["account-a"])
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .verified(followUp: true))
    }

    /// Through the engine (Settings' button and the step): a last lookup naming another account leaves the reinstall
    /// record owed and unwritten; a transient last lookup lets the follow-up write it. Red: the transient one wrote nothing.
    func testTheFollowUpRunsOnlyForTheGrantedAccountOrAFailedLookup() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let phone = try await Item265Rig.phone(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        var answers: [String?] = ["account-a", "account-a", "account-b"]
        phone.cloud.accountIdentityForTesting = {
            let answer = answers.count > 1 ? answers.removeFirst() : answers[0]
            if answer == "throw" { throw CKError(.networkFailure) }
            return answer
        }
        UserDefaults.standard.set(true, forKey: MonitoringEngine.reinstallRecordOwedKey)
        let other = await phone.engine.verifyCloudAccess()
        XCTAssertEqual(other, .verified(followUp: false))
        // The follow-up runs after the answer: wait as long as one would take before saying none ran.
        let early = await Item265Rig.waitUntil(timeout: 2) {
            phone.store.events.contains { $0.stateChange == "reinstalled" }
        }
        XCTAssertFalse(early, "not written under another hold")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: MonitoringEngine.reinstallRecordOwedKey), "still owed")
        answers = ["account-a", "account-a", "throw"]
        let transient = await phone.engine.verifyCloudAccess()
        XCTAssertEqual(transient, .verified(followUp: true))
        let wrote = await Item265Rig.waitUntil(timeout: 5) { phone.store.events.contains { $0.stateChange == "reinstalled" } }
        XCTAssertTrue(wrote, "the follow-up wrote it")
    }

    /// The grant written and iCloud naming no account at the last lookup: verified, with no follow-up (Gemini 4 Neon's
    /// mutation 2).
    func testALastLookupWithNoAccountIsVerifiedWithNoFollowUp() async throws {
        let cloud = try uploader(["account-a", "account-a", nil])
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .verified(followUp: false))
    }

    /// The last lookup naming another account sets that account's hold, as a lease's lookup does, so a record made next
    /// is tied to no account and never goes up to the granted one (ADR 0039; gpt6.2-astra-8). Red: tied to the granted
    /// account.
    func testARecordMadeAfterTheLastLookupNamedAnotherAccountIsHeld() async throws {
        let cloud = try uploader(["account-a", "account-a", "account-b"])
        let outcome = await cloud.enrollCloudAccess()
        XCTAssertEqual(outcome, .verified(followUp: false))
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending)
        cloud.enrollment.registerLocalEvent(event)
        XCTAssertFalse(cloud.enrollment.isBound(event, to: "account-a"), "held: recorded once another account was named")
    }

    /// A last lookup that went stale while it ran (another lookup named another account meanwhile): verified, with no
    /// follow-up, so nothing is written under a hold it did not see (gpt6.2-astra-9). Red: the follow-up allowed.
    func testAStaleLastLookupRunsNoFollowUp() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let cloud = CloudExfiltrator(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        cloud.accountStatusForTesting = .available
        let gate = Item265Gate()
        let lookups = Item265Count()
        cloud.accountIdentityForTesting = {
            lookups.value += 1
            switch lookups.value {
            case 1, 2: return "account-a"
            case 3: await gate.wait(); return "account-a"
            default: return "account-b"
            }
        }
        let verifying = Task { await cloud.enrollCloudAccess() }
        let held = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the last lookup under way")
        _ = await cloud.acquireCloudLease()   // another lookup names another account meanwhile
        gate.open()
        let outcome = await verifying.value
        XCTAssertEqual(outcome, .verified(followUp: false))
    }

    /// The step's verification answers once the grant and the last lookup are known; its follow-up (the reinstall record,
    /// the upload pass, the pull, the copies' check) goes on after it, so a slow pull keeps no one on "Verifying…"
    /// (gpt6.2-astra-2). Red: no answer until the pull ended.
    func testTheVerificationAnswersWhileItsFollowUpsPullRuns() async throws {
        let phone = try await Item265Rig.phone(enrollment: try Self.neverVerified())
        _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress }   // the launch's own pull
        let gate = Item265Gate()
        phone.engine.cloudFetchForTesting = { _ in
            await gate.wait()
            return ([], true)
        }
        let answer = Item265Answer()
        let verifying = Task { answer.outcome = await phone.engine.verifyCloudAccess() }
        let pulling = await Item265Rig.waitUntil(timeout: 5) { gate.waiting }
        XCTAssertTrue(pulling, "the follow-up's pull is under way, held")
        let answered = await Item265Rig.waitUntil(timeout: 3) { answer.outcome != nil }
        XCTAssertTrue(answered, "the verification answered while its pull runs")
        XCTAssertEqual(answer.outcome, .verified(followUp: true))
        gate.open()
        await verifying.value
        _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress }
    }

    /// A launch before the first unlock reads no enrollment file; once it can be read, the step's rule reads it, as the
    /// grant's other readers do, so a PIN set after the unlock still gets the step (gemini-4-neon-2). Red: no step.
    func testTheStepsRuleReadsTheEnrollmentFileOnceItCanBeRead() throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let writer = CloudEnrollment(file: file, authenticate: { _ in true })
        writer.registerLocalEvent(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))   // written, no grant
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the file is there")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)   // before the first unlock
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        let launched = CloudEnrollment(file: file, authenticate: { _ in true })
        XCTAssertFalse(launched.noAccountEverGranted, "not known while it cannot be read")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)   // the unlock
        XCTAssertTrue(launched.noAccountEverGranted, "read once it can be")
    }

    // MARK: - The first arm after the step (design section 11, part 9; gpt6.2-astra-19)

    private static let alertSubscriptions: Set<String> = [CloudExfiltrator.makeTamperSubscription().subscriptionID,
                                                          CloudExfiltrator.makeDisarmSubscription().subscriptionID]

    /// Home's orange iCloud line for `phone`, as Home chooses it.
    private static func homeLine(_ phone: Item265Phone) -> String? {
        HomeView.iCloudPauseLine(proActive: phone.entitlements.proActive, backupOn: phone.settings.cloudBackup,
                                 verified: phone.enrollment.verified,
                                 newEventsBound: phone.enrollment.newEventsBindToVerifiedAccount, cloudUnavailable: false)
    }

    /// After Not now, unverified: Home's paused line and the arm check's unverified line say what they say today; the
    /// first arm's "armed" record is tied to no account and not uploaded, and no subscription save is tried.
    func testAfterNotNowTheFirstArmUploadsNothingAndSetsUpNoAlerts() async throws {
        let phone = try await Item265Rig.phone(enrollment: try Self.neverVerified()) { $0.gracePeriodSeconds = 0 }
        let subscriptions = Item265Names()
        phone.cloud.subscriptionSaveForTesting = { subscription in
            subscriptions.names.append(subscription.subscriptionID)
            return true
        }
        XCTAssertEqual(Self.homeLine(phone), HomeView.iCloudPausedNotice)
        XCTAssertTrue(Item265Rig.armCheck(phone).contains(ArmCheck.iCloudNotVerifiedLine), "\(Item265Rig.armCheck(phone))")
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed")
        let arm = try XCTUnwrap(phone.store.events.first { $0.stateChange == "armed" })
        XCTAssertFalse(phone.enrollment.isBound(arm, to: "account-a"), "tied to no account")
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(phone.saves.attempts.joined().contains("state-v2-" + arm.id.uuidString), "not uploaded")
        XCTAssertEqual(subscriptions.names, [], "no subscription save tried")
        phone.engine.disarm()
    }

    /// Verified through the step: Home shows no paused line; the first arm's "armed" record is tied to the account and
    /// goes up; the arm's alert setup saves the tamper and disarm subscriptions, and with iCloud confirming both the arm
    /// check has no setup line; an event recorded before the verification stays held.
    func testAfterVerifyingThroughTheStepTheFirstArmUploadsAndSetsUpTheAlerts() async throws {
        let phone = try await Item265Rig.phone(enrollment: try Self.neverVerified()) { $0.gracePeriodSeconds = 0 }
        let before = Item265Rig.statusEntry(phone, "pinChanged")
        let subscriptions = Item265Names()
        phone.cloud.subscriptionSaveForTesting = { subscription in
            subscriptions.names.append(subscription.subscriptionID)
            return true
        }
        let outcome = await phone.engine.verifyCloudAccess()
        XCTAssertEqual(outcome, .verified(followUp: true))
        _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress && !phone.engine.pendingSweepActive }
        XCTAssertNil(Self.homeLine(phone), "no paused line")
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed")
        let arm = try XCTUnwrap(phone.store.events.first { $0.stateChange == "armed" })
        XCTAssertTrue(phone.enrollment.isBound(arm, to: "account-a"), "tied to the account")
        let up = await Item265Rig.waitUntil(timeout: 5) { phone.saves.landed.contains("state-v2-" + arm.id.uuidString) }
        XCTAssertTrue(up, "the armed record went up: \(phone.saves.landed)")
        let setUp = await Item265Rig.waitUntil(timeout: 5) { Set(subscriptions.names).isSuperset(of: Self.alertSubscriptions) }
        XCTAssertTrue(setUp, "the tamper and disarm subscriptions saved: \(subscriptions.names)")
        XCTAssertFalse(Item265Rig.armCheck(phone).contains(ArmCheck.alertSetupOwedLine), "\(Item265Rig.armCheck(phone))")
        XCTAssertFalse(phone.enrollment.isBound(before, to: "account-a"), "the earlier event stays held")
        XCTAssertFalse(phone.saves.landed.contains("state-v2-" + before.id.uuidString), "and does not go up")
        phone.engine.disarm()
    }

    /// The same with iCloud refusing the disarm subscription: the arm check says the alerts aren't set up.
    func testAfterVerifyingARefusedSubscriptionShowsTheSetupLine() async throws {
        let phone = try await Item265Rig.phone(enrollment: try Self.neverVerified()) { $0.gracePeriodSeconds = 0 }
        let disarm = CloudExfiltrator.makeDisarmSubscription().subscriptionID
        phone.cloud.subscriptionSaveForTesting = { $0.subscriptionID != disarm }
        let outcome = await phone.engine.verifyCloudAccess()
        XCTAssertEqual(outcome, .verified(followUp: true))
        _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress && !phone.engine.pendingSweepActive }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed")
        let said = await Item265Rig.waitUntil(timeout: 5) { Item265Rig.armCheck(phone).contains(ArmCheck.alertSetupOwedLine) }
        XCTAssertTrue(said, "\(Item265Rig.armCheck(phone))")
        phone.engine.disarm()
    }

    // MARK: - Settings' no-account line (gpt6.2-astra's M3 and -6)

    private func settingsScreen(_ phone: Item265Phone) -> some View {
        SettingsView()
            .environmentObject(phone.settings).environmentObject(phone.cloud)
            .environmentObject(phone.entitlements).environmentObject(phone.engine)
            .environmentObject(phone.store).environmentObject(CameraController())
    }

    /// Lays `view` out in a window tall enough for every row of Settings, `recorder` reading it, while `body` runs.
    private func onScreen<V: View>(_ view: V, _ recorder: OnScreenRecorder, _ body: () async throws -> Void) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 12_000)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await body()
    }

    /// Settings' Verify iCloud access with no account before the device check shows the no-account line under the
    /// button, and the line goes once iCloud has an account again while Settings is still open. Red: the line stays.
    func testSettingsNoAccountLineShowsAndGoesOnceTheAccountIsBack() async throws {
        let phone = try await Item265Rig.phone(enrollment: try Self.neverVerified())
        phone.cloud.accountStatusForTesting = .noAccount
        phone.cloud.accountIdentityForTesting = { nil }
        await phone.cloud.refreshAccountState()
        let recorder = OnScreenRecorder()
        try await onScreen(settingsScreen(phone), recorder) {
            try await openSettingsPage(.iCloud, in: recorder)
            let offered = await Item265Rig.waitUntil(timeout: 10) { recorder.actions[SettingsView.verifyAction] != nil }
            XCTAssertTrue(offered, "the button: \(recorder.shown)")
            recorder.actions[SettingsView.verifyAction]?()
            let said = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(FirstRunVerification.noAccountLine) }
            XCTAssertTrue(said, "the no-account line under the button: \(recorder.shown)")
            phone.cloud.accountStatusForTesting = .available
            phone.cloud.accountIdentityForTesting = { "account-a" }
            await phone.cloud.refreshAccountState()
            let gone = await Item265Rig.waitUntil(timeout: 5) { !recorder.shown.contains(FirstRunVerification.noAccountLine) }
            XCTAssertTrue(gone, "the line goes once the account is back: \(recorder.shown)")
        }
    }

    // MARK: - The deeper pull (-37)

    /// A launch pull held mid-fetch, then a verification: the deeper pull it asks for runs after the running one,
    /// counted by the records it restores. Red: returned unrun, one page restored.
    func testADeeperPullAskedWhileOneRunsIsOwedAndRunAfterIt() async throws {
        let phone = try await Item265Rig.phone()
        _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress }   // the launch's own pull
        Item265Rig.statusEntry(phone, "pinChanged")   // a log already: the launch pull asks for one page
        phone.engine.cloudFetchForTesting = { _ in ([], true) }
        await phone.engine.restoreFromCloudAtLaunch()   // the restore owed since the install, settled
        let base = Date().addingTimeInterval(-86_400)
        let inICloud = (0..<300).map { n in
            Event(startDate: base.addingTimeInterval(TimeInterval(n)), endDate: base.addingTimeInterval(TimeInterval(n)),
                  triggeredSensors: [.motion], cloudSyncState: .synced, sourceDevice: "Hall iPhone")
        }
        let gate = Item265Gate()
        var asked: [Int] = []
        phone.engine.cloudFetchForTesting = { limit in
            asked.append(limit)
            if asked.count == 1 { await gate.wait() }
            return (Array(inICloud.prefix(limit)), true)
        }
        let launch = Task { await phone.engine.restoreFromCloudAtLaunch() }
        let held = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the launch pull is under way")
        let verifying = Task { await phone.engine.cloudAccessVerified() }
        try? await Task.sleep(nanoseconds: 100_000_000)
        gate.open()
        await launch.value
        await verifying.value
        let restored = await Item265Rig.waitUntil(timeout: 3) {
            phone.store.events.filter { $0.sourceDevice == "Hall iPhone" }.count == inICloud.count
        }
        XCTAssertTrue(restored, "the deeper pull ran: \(asked)")
        XCTAssertEqual(asked.last, EventStore.maxEvents)
    }

    /// An empty log's launch pull asks for everything the log can hold, as the verification's does; held, then a
    /// verification, then the launch pull ends without reaching iCloud: the verification's pull still runs
    /// (gpt6.2-astra-3, gemini-4-neon-1). Red: one pull asked, nothing restored.
    func testAPullOwedBehindAnUnfinishedPullOfTheSameDepthRuns() async throws {
        let phone = try await Item265Rig.phone()
        _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress }   // the launch's own pull
        XCTAssertTrue(phone.store.events.isEmpty, "an empty log: the launch pull asks for everything")
        let base = Date().addingTimeInterval(-86_400)
        let inICloud = (0..<20).map { n in
            Event(startDate: base.addingTimeInterval(TimeInterval(n)), endDate: base.addingTimeInterval(TimeInterval(n)),
                  triggeredSensors: [.motion], cloudSyncState: .synced, sourceDevice: "Hall iPhone")
        }
        let gate = Item265Gate()
        var asked: [Int] = []
        phone.engine.cloudFetchForTesting = { limit in
            asked.append(limit)
            if asked.count == 1 {
                await gate.wait()
                return ([], false)   // did not reach iCloud
            }
            return (Array(inICloud.prefix(limit)), true)
        }
        let launch = Task { await phone.engine.restoreFromCloudAtLaunch() }
        let held = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the launch pull is under way")
        let verifying = Task { await phone.engine.cloudAccessVerified() }
        try? await Task.sleep(nanoseconds: 100_000_000)
        gate.open()
        await launch.value
        await verifying.value
        let restored = await Item265Rig.waitUntil(timeout: 3) {
            phone.store.events.filter { $0.sourceDevice == "Hall iPhone" }.count == inICloud.count
        }
        XCTAssertTrue(restored, "the owed pull ran: \(asked)")
        XCTAssertEqual(asked, [EventStore.maxEvents, EventStore.maxEvents])
    }

    // MARK: - The words (-8, -35)

    /// The arm check's lines and the trial welcome's second row say "through iCloud", as approved (2026-12-04). Red:
    /// 1.14's words.
    func testTheWordsSayThroughICloud() {
        XCTAssertEqual(ArmCheck.iCloudNotVerifiedLine, "iCloud access isn't verified on this iPhone, so nothing from this "
            + "armed session will upload or alert your other devices through iCloud. Verify it in Settings before you leave.")
        XCTAssertEqual(ArmCheck.backupOffNoAlertsLine, "Your other devices aren't alerted through iCloud while backup is off.")
        XCTAssertEqual(ArmCheck.iCloudUnavailableLine, "iCloud isn't available on this iPhone right now, so evidence stays "
            + "here and your other devices aren't alerted through iCloud until it is.")
        XCTAssertEqual(ArmCheck.iCloudUnavailableUnverifiedLine, "iCloud isn't available on this iPhone and its access isn't "
            + "verified, so nothing from this armed session will upload or alert your other devices through iCloud.")
        XCTAssertEqual(ArmCheck.iCloudFullLine, "Your iCloud storage is full, so new evidence stays on this iPhone and your "
            + "other devices aren't alerted through iCloud. Free up iCloud storage before you leave.")
        XCTAssertEqual(ArmCheck.alertSetupOwedLine, "Alerts to your other devices through iCloud aren't set up yet. Malinois "
            + "tries again every five minutes while armed.")
        XCTAssertEqual(ArmCheck.noNetworkUploadsLine, "No network right now: uploads and alerts through iCloud wait until there "
            + "is one.")
        XCTAssertEqual(TrialWelcomeView.proRows[0].2, "Once you verify iCloud access, uploading starts as soon as a tamper "
            + "fires, so evidence can outlast the phone being switched off or lost.")
        XCTAssertEqual(TrialWelcomeView.proRows[1].2, "Once you verify iCloud access, your other devices get a tamper alert "
            + "through iCloud when they can be reached. On an iPhone or iPad, install Malinois, set a PIN, verify iCloud "
            + "access there too and allow notifications; on an Apple Watch, open it once.")
    }

    /// Control (-35): an installation never verified, signed out of iCloud, with a paired watch: the arm check shows the
    /// no-account line, and a test alert goes to the watch only and reaches it.
    func testSignedOutWithAPairedWatchTheWatchIsStillAlerted() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let phone = try await Item265Rig.phone(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        phone.cloud.accountStatusForTesting = .noAccount
        phone.cloud.accountIdentityForTesting = { nil }
        await phone.cloud.refreshAccountState()
        XCTAssertTrue(Item265Rig.armCheck(phone).contains(ArmCheck.iCloudUnavailableUnverifiedLine),
                      "\(Item265Rig.armCheck(phone))")
        phone.engine.testAlertWatchReadyForTesting = true
        var watch: [WatchAlertMessage] = []
        phone.engine.testAlertWatchSendForTesting = { watch.append($0) }
        await phone.engine.sendTestAlert()
        XCTAssertEqual(watch.count, 1, "the watch is alerted")
        XCTAssertEqual(phone.engine.testAlertLine?.hasPrefix(TestAlert.watchOnlyLine), true, phone.engine.testAlertLine ?? "")
    }
}

/// What a verification answered, written by the task that ran it.
@MainActor
private final class Item265Answer {
    var outcome: CloudExfiltrator.VerificationOutcome?
}

/// A count a stand-in's closure keeps.
@MainActor
private final class Item265Count {
    var value = 0
}

/// The names a stand-in's closure noted, in order.
@MainActor
private final class Item265Names {
    var names: [String] = []
}

// MARK: - Item 277's task 2 (route (c)): the storage message in a failed Verify, on the first run's step

/// Whether the grant's saves fail, for item 277's task 2.
private final class Item277SaveSwitch: @unchecked Sendable {
    var failing = false
}

extension Item265FirstRunVerificationTests {
    /// A verified for A; on the first run's step Verify names B, every save of the grant's file fails, and the device
    /// check is declined: the step shows the storage message, not the failed Verify's words (item 277's task 2, e3).
    /// Red: "Verification did not complete…". The step's own view, opened directly: its offer excludes a phone verified
    /// before (the end look's n7), which the step test of a phone never verified meets as a phone does.
    func testTheFirstRunStepShowsTheStorageMessageAfterAVerifyWhoseSaveFailed() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let first = CloudEnrollment(file: file, authenticate: { _ in true })
        let granted = await first.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(granted, "a control: verified for account-a")
        let saves = Item277SaveSwitch()
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in false }, persist: { data, url in
            if saves.failing { throw CocoaError(.fileWriteOutOfSpace) }
            try CloudEnrollment.write(data, to: url)
        }, guidedAccess: { false })
        let phone = try await Item265Rig.phone(enrollment: enrollment)
        let recorder = OnScreenRecorder()
        try await onScreen(FirstRunVerificationView {}.environmentObject(phone.engine), recorder) {
            let offered = await Item265Rig.waitUntil(timeout: 10) {
                recorder.actions[FirstRunVerification.verifyButton] != nil
            }
            XCTAssertTrue(offered, "the button: \(recorder.shown)")
            phone.cloud.accountIdentityForTesting = { "account-b" }
            saves.failing = true
            recorder.actions[FirstRunVerification.verifyButton]?()
            let said = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(CloudEnrollment.storageNotice) }
            XCTAssertTrue(said, "the storage message on the step: \(recorder.shown)")
            saves.failing = false
        }
    }
}

// MARK: - Item 277's task 2, its end look (gpt6.3-astra on 871b68ac): the step as a phone meets it (n7), Settings' caption (n9)

extension Item265FirstRunVerificationTests {
    /// A grant's file never written: an installation never verified, its saves failing while `saves` says, its device
    /// check declined.
    private func neverVerifiedFailing(_ saves: Item277SaveSwitch) throws -> (CloudEnrollment, URL) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in false }, persist: { data, url in
            if saves.failing { throw CocoaError(.fileWriteOutOfSpace) }
            try CloudEnrollment.write(data, to: url)
        }, guidedAccess: { false })
        return (enrollment, file)
    }

    /// The step as a phone meets it (the end look's n7): never verified, a wrong PIN on the recovery pad whose record's
    /// binding fails to save, then the step offered; Verify declined: the storage message on the step. Once a save
    /// succeeds, writing that binding, the next Verify declined shows the failed Verify's own words. A guard: passes at
    /// the fix (the test before grants A first, which the step's offer excludes).
    func testTheFirstRunStepOfAPhoneNeverVerifiedShowsTheStorageMessageWhileABindingIsUnsaved() async throws {
        let saves = Item277SaveSwitch()
        let (enrollment, file) = try neverVerifiedFailing(saves)
        let phone = try await Item265Rig.phone(enrollment: enrollment)
        saves.failing = true
        phone.engine.noteWrongPIN(on: .resume)   // the recovery pad's wrong PIN (RootView)
        let record = try XCTUnwrap(phone.store.events.first { $0.stateChange == WrongPINPad.resume.kind })
        XCTAssertTrue(enrollment.holdsForGood(record), "a control: its binding in memory")
        XCTAssertFalse(CloudEnrollment(file: file).holdsForGood(record), "a control: not in the file")
        XCTAssertTrue(phone.engine.firstRunVerificationWanted, "a control: the step is offered")
        let recorder = OnScreenRecorder()
        try await onScreen(FirstRunVerificationView {}.environmentObject(phone.engine), recorder) {
            let offered = await Item265Rig.waitUntil(timeout: 10) {
                recorder.actions[FirstRunVerification.verifyButton] != nil
            }
            XCTAssertTrue(offered, "the button: \(recorder.shown)")
            recorder.actions[FirstRunVerification.verifyButton]?()
            let said = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(CloudEnrollment.storageNotice) }
            XCTAssertTrue(said, "the storage message on the step: \(recorder.shown)")
            saves.failing = false
            phone.engine.noteWrongPIN(on: .resume)
            XCTAssertTrue(CloudEnrollment(file: file).holdsForGood(record), "a control: the next save wrote the binding")
            recorder.actions[FirstRunVerification.verifyButton]?()
            let own = "Verification did not complete. Local monitoring remains available; retry while disarmed."
            let then = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(own) }
            XCTAssertTrue(then, "the failed Verify's own words once nothing is unsaved: \(recorder.shown)")
        }
    }

    /// Settings' caption as the screen shows it, Settings reading the engine's own enrollment (the end look's n9): never
    /// verified, a wrong PIN on Settings' pad whose record's binding fails to save; a lookup then names A, its words
    /// replacing the storage message in the caption, so only the failed Verify can bring it back; Verify declined: the
    /// storage message under "Cloud access paused". Once a save succeeds, writing that binding, the next Verify declined
    /// shows the failed Verify's own words there. A guard: passes at the fix (the end look's mutation 1 made it fail only
    /// once the caption no longer said the storage message before the tap).
    func testSettingsCaptionShowsTheStorageMessageAfterAVerifyWhileABindingIsUnsaved() async throws {
        let saves = Item277SaveSwitch()
        let (enrollment, file) = try neverVerifiedFailing(saves)
        CloudEnrollment.sharedForTesting = enrollment   // Settings reads the shared one: the engine's, here
        let phone = try await Item265Rig.phone(enrollment: enrollment)
        XCTAssertTrue(CloudEnrollment.shared === phone.cloud.enrollment, "a control: one enrollment")
        saves.failing = true
        phone.engine.noteWrongPIN(on: .settings)
        let record = try XCTUnwrap(phone.store.events.first { $0.stateChange == WrongPINPad.settings.kind })
        XCTAssertFalse(CloudEnrollment(file: file).holdsForGood(record), "a control: its binding not in the file")
        _ = await phone.cloud.userRecordName()
        let paused = enrollment.notice
        XCTAssertTrue(paused.hasPrefix("Verify iCloud access"), "a control: the name's words replaced it: \(paused)")
        let recorder = OnScreenRecorder()
        try await onScreen(settingsScreen(phone), recorder) {
            try await openSettingsPage(.iCloud, in: recorder)
            let offered = await Item265Rig.waitUntil(timeout: 10) {
                recorder.actions[SettingsView.verifyAction] != nil && recorder.shown.contains(paused)
            }
            XCTAssertTrue(offered, "the button, the caption saying the name's words: \(recorder.shown)")
            XCTAssertFalse(recorder.shown.contains(CloudEnrollment.storageNotice), "a control: not the storage message yet")
            recorder.actions[SettingsView.verifyAction]?()
            let said = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(CloudEnrollment.storageNotice) }
            XCTAssertTrue(said, "the storage message in Settings' caption: \(recorder.shown)")
            saves.failing = false
            phone.engine.noteWrongPIN(on: .settings)
            XCTAssertTrue(CloudEnrollment(file: file).holdsForGood(record), "a control: the next save wrote the binding")
            let own = "Verification did not complete. Local monitoring remains available; retry while disarmed."
            let again = await Item265Rig.waitUntil(timeout: 5) { recorder.actions[SettingsView.verifyAction] != nil }
            XCTAssertTrue(again, "the button, no longer greyed")
            recorder.actions[SettingsView.verifyAction]?()
            let then = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(own) }
            XCTAssertTrue(then, "the failed Verify's own words in the caption once nothing is unsaved: \(recorder.shown)")
            XCTAssertFalse(recorder.shown.contains(CloudEnrollment.storageNotice), "the storage message gone from it")
        }
    }
}
