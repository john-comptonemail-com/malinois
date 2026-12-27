//
//  Item248RoundM2Tests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round m2 (the owner, 2026-11-20: "a, wording approved"): the look at round j4 and rounds k, l
//  and m by gpt-6.2-astra, answered by the owner's rule: what everyday and uncommon users encounter on a real path is
//  fixed. The privacy manifest's disk-space reason (m.1); an interruption record from before round k keeps its
//  sentence (m.2); a stop record dated once the event log has been read (m.3); the arm check's lines with no account or
//  no verification (m.4, with the owner's new line); the test alert's switch asked after its last wait, and a test
//  stopped once a countdown starts (m.5); "Arm anyway" asked again after the first-arm screen (m.8); the arming
//  screens follow the volume buttons (m.10); the owner's new Time Sensitive line (m.13); Home's notification line
//  follows the switch (m.14); an older alert setup never writes over a newer one's answer (m.15); the watch's part
//  decided when it is sent (m.16), before the old test record's removal, which a failure leaves owed (m.17); a lookup
//  that times out says iCloud didn't answer (m.18); a test's full-iCloud refusal kept across a launch (m.19); the
//  setup-owed line left out beside the full-iCloud line (ADR 0101's decision 2). Written before the change, red at
//  that commit; the tests named as guards pass on both sides.
//

import XCTest
import CloudKit
import SwiftUI
@testable import Malinois

@MainActor
final class Item248RoundM2Tests: XCTestCase {

    /// The one-time screen before an arm, acknowledged for these tests and put back after, as round l's tests do (the
    /// onboarding flags are not among those `TestIsolation` clears). Unsafe by the promise that XCTest calls `setUp`, the
    /// test and `tearDown` one after another on the main thread, and nothing else touches it.
    nonisolated(unsafe) private var briefingFlags: [Bool] = []
    /// The folder whose permissions a test took away, put back by `tearDown`. Unsafe by the same promise.
    nonisolated(unsafe) private var lockedFolder: (url: URL, permissions: Any)?

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248M2")
        briefingFlags = [OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedGuidedAccessBriefing,
                         OnboardingState.acknowledgedVoiceControlBriefing, OnboardingState.acknowledgedSideButtonBriefing,
                         OnboardingState.acknowledgedNoDeleteBriefing]
        OnboardingState.acknowledgedDisarmBriefing = true
        OnboardingState.acknowledgedGuidedAccessBriefing = true
        OnboardingState.acknowledgedVoiceControlBriefing = true
        OnboardingState.acknowledgedSideButtonBriefing = true
        OnboardingState.acknowledgedNoDeleteBriefing = true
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
        super.tearDown()
    }

    nonisolated private func clearTheTestsKeys() {
        let defaults = UserDefaults.standard
        for key in [TestAlert.lastStartKey, CloudExfiltrator.lastTestRecordKey, CloudExfiltrator.testRecordsToRemoveKey,
                    MonitoringEngine.retiredFullICloudRefusalKey] {
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: - The words (the owner's, 2026-11-20)

    /// Guard: the new line for no account and no verification is the owner's, as approved.
    func testTheNewArmCheckLineIsTheOwners() {
        // Since 1.15 it says "through iCloud": the paired watch is alerted without it (the owner, 2026-12-04; ADR 0113).
        XCTAssertEqual(ArmCheck.iCloudUnavailableUnverifiedLine, "iCloud isn't available on this iPhone and its access "
                       + "isn't verified, so nothing from this armed session will upload or alert your other devices "
                       + "through iCloud.")
    }

    /// The Time Sensitive line says what it keeps back, as the owner approved (gpt-6.2-astra-m.13): a Focus can allow
    /// Malinois whatever Time Sensitive says. Red: "won't break through a Focus.".
    func testTheTimeSensitiveLineIsTheOwnersNewWords() {
        XCTAssertEqual(MonitoringEngine.timeSensitiveOffLine, "Time Sensitive is off for Malinois, so alerts from your "
                       + "other devices won't break through a Focus that doesn't allow Malinois.")
    }

    // MARK: - m.1: the privacy manifest

    /// The free-storage check reads a disk-space API, so the app's privacy manifest, as built, declares it with the reason
    /// for showing it to the person using the device (85F4.1); App Store Connect refuses an upload without it
    /// (gpt-6.2-astra-m.1). Red: no disk-space entry.
    func testTheAppsPrivacyManifestDeclaresItsDiskSpaceUse() throws {
        let data = try Data(contentsOf: Bundle.main.bundleURL.appendingPathComponent("PrivacyInfo.xcprivacy"))
        let manifest = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let apis = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let disk = try XCTUnwrap(apis.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryDiskSpace" },
                                 "the app's manifest declares its disk-space use")
        XCTAssertEqual(disk["NSPrivacyAccessedAPITypeReasons"] as? [String], ["85F4.1"])
    }

    // MARK: - m.2: a record from before round k

    /// An interruption record from before round k was written with two clock reads, so its end can be a microsecond after
    /// its start; through a save and a read it keeps its own sentence and place, not round k's with false times
    /// (gpt-6.2-astra-m.2). Red: any later end gave it round k's sentence.
    func testARecordFromBeforeRoundKKeepsItsSentenceThroughASaveAndARead() throws {
        let start = Date(timeIntervalSinceReferenceDate: 785_000_000.25)
        let old = Event(startDate: start, endDate: start.addingTimeInterval(0.000_003), triggeredSensors: [],
                        cloudSyncState: .pending, interrupted: true, interruptionCause: InterruptionCause.rebooted.rawValue)
        let store = EventStore()
        store.add(old)
        store.drainIOForTesting()
        let read = try XCTUnwrap(EventStore().events.first { $0.id == old.id }, "read back")
        XCTAssertGreaterThan(read.endDate, read.startDate, "the old writer's two reads, kept through the save")
        XCTAssertEqual(read.sensorSummary, "Monitoring interrupted: the device restarted")
        XCTAssertFalse(Event.isStopRecordWithItsTimes(read), "not one of round k's records")
    }

    /// Guard: a record with its times, as round k writes them, still says them.
    func testARecordWithItsTimesStillSaysThem() {
        let start = Date(timeIntervalSinceReferenceDate: 785_000_000)
        let record = Event(startDate: start, endDate: start.addingTimeInterval(65), triggeredSensors: [],
                           cloudSyncState: .pending, interrupted: true,
                           interruptionCause: InterruptionCause.rebooted.rawValue)
        XCTAssertTrue(record.sensorSummary.hasPrefix("Monitoring interrupted: the device restarted while armed. Monitoring last ran at "),
                      record.sensorSummary)
        XCTAssertTrue(Event.isStopRecordWithItsTimes(record))
    }

    // MARK: - m.3: the stop record, once the event log has been read

    /// After a restart, when the app is active before the event log's reading has settled, the stop record is dated once
    /// the log has been read: its start is the armed session's newest record there, and its end the start-up
    /// (gpt-6.2-astra-m.3). Red: dated from memory before the reading, so with no check yet both were the moment it was
    /// written, and the start-up time was lost.
    func testTheStopRecordIsDatedOnceTheEventLogHasBeenRead() async throws {
        let now = try XCTUnwrap(BootStamp.current())
        let armedStamp = BootStamp(bootTime: now.bootTime - 100_000, takenAt: now.bootTime - 3_600)
        let session = UUID().uuidString
        var armed = Event(startDate: Date(timeIntervalSince1970: now.bootTime - 3_000),
                          endDate: Date(timeIntervalSince1970: now.bootTime - 3_000), triggeredSensors: [],
                          stateChange: "armed")
        armed.armedSession = session
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let log = root.appendingPathComponent("events.json")
        try JSONEncoder().encode([armed]).write(to: log)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path) }
        let defaults = UserDefaults.standard
        defaults.set(0.5, forKey: MonitoringEngine.armedMarkerKey)
        defaults.set(session, forKey: MonitoringEngine.armedSessionKey)
        defaults.set(armedStamp.bootTime, forKey: MonitoringEngine.armedBootTimeKey)
        defaults.set(armedStamp.takenAt, forKey: MonitoringEngine.armedBootStampAtKey)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked })
        XCTAssertTrue(store.isWaitingForUnlock, "the event log's reading waits")
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(), entitlements: ProEntitlements.unresolvedForTesting(),
                                                          protectedDataAvailable: { true }))
        XCTAssertEqual(engine.state, .disarmed)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let read = await waitUntil(timeout: 5) { !store.isWaitingForUnlock }
        XCTAssertTrue(read, "the log is read")
        store.drainIOForTesting()
        let record = try XCTUnwrap(store.events.first { $0.interrupted == true }, "the stop record")
        XCTAssertEqual(record.startDate, armed.startDate, "dated from the session's newest record in the log")
        XCTAssertEqual(record.endDate, Date(timeIntervalSince1970: now.bootTime), "to the start-up")
    }

    // MARK: - m.4: the arm check with no account or no verification

    /// With no iCloud account on an installation never verified, the list says nothing from the armed session will
    /// upload, in the owner's new line, not N6's "until it is" (gpt-6.2-astra-m.4). Red: N6 alone.
    func testWithNoAccountAndNoVerificationTheListSaysNothingWillUpload() {
        let lines = texts(input { $0.accountUnavailable = true; $0.verified = false; $0.newEventsBound = false })
        XCTAssertTrue(lines.contains(ArmCheck.iCloudUnavailableUnverifiedLine), "\(lines)")
        XCTAssertFalse(lines.contains(ArmCheck.iCloudUnavailableLine), "no wait that ends")
        XCTAssertFalse(lines.contains(ArmCheck.iCloudNotVerifiedLine), "one line for the two")
    }

    /// Guard: a verified installation with no account now keeps N6: its records wait for the verified account.
    func testWithNoAccountOnAVerifiedPhoneTheListSaysEvidenceWaits() {
        let lines = texts(input { $0.accountUnavailable = true })
        XCTAssertTrue(lines.contains(ArmCheck.iCloudUnavailableLine), "\(lines)")
        XCTAssertFalse(lines.contains(ArmCheck.iCloudUnavailableUnverifiedLine))
    }

    /// Offline and not verified, the list does not say uploads wait for a network: nothing will upload (N4). Red: N4
    /// beside N10.
    func testOfflineAndUnverifiedTheListDoesNotSayUploadsWait() {
        let lines = texts(input { $0.online = false; $0.verified = false; $0.newEventsBound = false })
        XCTAssertTrue(lines.contains(ArmCheck.iCloudNotVerifiedLine), "\(lines)")
        XCTAssertFalse(lines.contains(ArmCheck.noNetworkUploadsLine), "nothing waits for a network")
    }

    /// Guard: offline on a verified phone, uploads and alerts wait (N10).
    func testOfflineOnAVerifiedPhoneUploadsWait() {
        XCTAssertTrue(texts(input { $0.online = false }).contains(ArmCheck.noNetworkUploadsLine))
    }

    /// The test alert's greyed button gives the same reason: no account and no verification is the owner's new line.
    /// Red: N6.
    func testTheTestsReasonWithNoAccountAndNoVerificationIsTheNewLine() {
        let reason = TestAlert.iCloudReason(input { $0.accountUnavailable = true; $0.verified = false; $0.newEventsBound = false })
        XCTAssertEqual(reason, ArmCheck.iCloudUnavailableUnverifiedLine)
    }

    // MARK: - The setup-owed line beside the full-iCloud line (ADR 0101's decision 2)

    /// The full-iCloud line already says the other devices aren't alerted, so the setup-owed line is left out beside it
    /// (ADR 0101's decision 2; the look's note on round l's tests). Red: both.
    func testTheSetupOwedLineIsLeftOutBesideTheFullICloudLine() {
        let lines = texts(input { $0.uploadRefused = true; $0.refusedForQuota = true; $0.alertSetupOwed = true })
        XCTAssertTrue(lines.contains(ArmCheck.iCloudFullLine), "\(lines)")
        XCTAssertFalse(lines.contains(ArmCheck.alertSetupOwedLine), "the full-iCloud line says why")
    }

    /// Guard: beside a refusal for another reason, which says nothing of the alerts, the setup-owed line stays.
    func testTheSetupOwedLineStaysBesideAnotherRefusal() {
        let lines = texts(input { $0.uploadRefused = true; $0.refusedForQuota = false; $0.alertSetupOwed = true })
        XCTAssertTrue(lines.contains(HomeView.uploadRefusedNotice), "\(lines)")
        XCTAssertTrue(lines.contains(ArmCheck.alertSetupOwedLine))
    }

    // MARK: - m.5: the switch and the countdown during a test

    /// The switch turned off while the test's own subscription is saved: no record follows, and the line says alerts are
    /// off (gpt-6.2-astra-m.5). Red: the record was saved after the off.
    func testTurningAlertsOffDuringTheTestsOwnSubscriptionSendsNoRecord() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        cloud.subscriptionSaveForTesting = { subscription in
            calls.order.append("sub:" + subscription.subscriptionID)
            calls.subscriptionsSaved.append(subscription.subscriptionID)
            if subscription.subscriptionID == CloudExfiltrator.testSubscriptionID { rig.settings.notifyOtherDevices = false }
            return true
        }
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.recordsSaved, [], "no record once the switch is off")
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.notSentLine + " " + ArmCheck.alertsOffLine)
    }

    /// A test still under way when the countdown starts goes no further: no record, and no watch part, in the armed
    /// session (gpt-6.2-astra-m.5). Red: both went once the test's subscription answered.
    func testATestStillUnderWayWhenTheCountdownStartsGoesNoFurther() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: true)
        let gate = Gate()
        cloud.subscriptionSaveForTesting = { subscription in
            calls.order.append("sub:" + subscription.subscriptionID)
            if subscription.subscriptionID == CloudExfiltrator.testSubscriptionID { await gate.wait() }
            calls.subscriptionsSaved.append(subscription.subscriptionID)
            return true
        }
        rig.engine.beginArming()
        XCTAssertEqual(rig.engine.state, .guidedAccessCheck, "the first arming screen")
        let sending = Task { await rig.engine.sendTestAlert() }
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the test waits on its subscription")
        rig.engine.startCountdownTapped()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown started")
        gate.open()
        await sending.value
        XCTAssertEqual(calls.recordsSaved, [], "no record once the countdown started")
        XCTAssertEqual(calls.watchSent, [], "nor the watch's part")
        rig.engine.cancelArming()
    }

    // MARK: - m.8: "Arm anyway" after the first-arm screen

    /// A log failure that begins while the first-arm screen is up still asks "Arm anyway" at its "I understand"
    /// (gpt-6.2-astra-m.8). Red: the countdown started.
    func testALogFailureThatBeginsWhileTheFirstArmScreenIsUpStillAsksArmAnyway() async throws {
        OnboardingState.acknowledgedDisarmBriefing = false
        let rig = makeArmRig()
        rig.engine.beginArming()
        rig.engine.startCountdownTapped()
        XCTAssertNotNil(rig.engine.firstArmBriefing, "the first-arm screen is up")
        try await makeTheLogFail(rig.store)
        rig.engine.acknowledgeFirstArmBriefing()
        rig.engine.firstArmBriefingDismissed()   // asked once the screen has gone (round m3, gemini-4-neon-m2.7)
        XCTAssertTrue(rig.engine.armAnywayAsked, "asked again")
        XCTAssertEqual(rig.engine.state, .guidedAccessCheck, "no countdown before the answer")
        rig.engine.cancelArming()
    }

    // MARK: - m.10: the volume buttons on the arming screens

    /// The first arming screen follows the volume buttons: turned up, the low-volume line goes (gpt-6.2-astra-m.10).
    /// Red: read at the ARM tap only, until Start countdown.
    func testTheFirstArmingScreenFollowsTheVolumeButtons() async throws {
        let rig = makeArmRig { $0.responseMode = .siren }
        let volume = Volume(0.1)
        rig.engine.outputVolumeForTesting = { volume.level }
        rig.engine.beginArming()
        XCTAssertTrue(rig.engine.sirenVolumeLow, "low at the ARM tap")
        let screen = try layOut(ArmingView().environmentObject(rig.engine).environmentObject(rig.entitlements)
            .environmentObject(rig.settings))
        defer { screen.close() }
        volume.level = 0.9
        let followed = await waitUntil(timeout: 4) { !rig.engine.sirenVolumeLow }
        XCTAssertTrue(followed, "turned up on the screen, the line goes")
        rig.engine.cancelArming()
    }

    // MARK: - m.14: Home's notification line and the switch

    /// Home's notification line follows the alerts switch as it is now: turned on in Settings, a Time Sensitive line iOS
    /// gave shows at once (gpt-6.2-astra-m.14). Red: the line kept the switch as it was at the last refresh.
    func testHomesNotificationLineFollowsTheSwitch() {
        let rig = makeArmRig { $0.notifyOtherDevices = false }
        rig.engine.setNotificationFactsForTesting(MonitoringEngine.NotificationFacts(timeSensitiveOff: true))
        XCTAssertNil(rig.engine.notificationNotice, "alerts off: no line")
        rig.settings.notifyOtherDevices = true
        XCTAssertEqual(rig.engine.notificationNotice, MonitoringEngine.timeSensitiveOffLine, "alerts on: the line")
    }

    // MARK: - m.15: an older alert setup and a newer one

    /// The arm's setup waits at its first save and then fails; a returning connection's setup, begun after it, finishes
    /// first and sets everything up. The older answer is not written over the newer one (gpt-6.2-astra-m.15). Red: the
    /// arm's late failure put "not set up yet" back.
    func testAnOlderAlertSetupNeverWritesOverANewerOnesAnswer() async throws {
        let (rig, calls, gate) = try await makeSetupRaceRig()
        rig.engine.beginArming()   // the arm's setup begins at the ARM tap
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the arm's setup waits at its first save")
        rig.engine.refreshAlertSetup()   // a returning connection's
        let newerDone = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(newerDone, "the newer setup finished")
        XCTAssertFalse(rig.engine.alertSetupOwed, "nothing owed")
        gate.open()
        let olderDone = await waitUntil(timeout: 5) { calls.setupsFinished >= 2 }
        XCTAssertTrue(olderDone, "the older setup finished, failing")
        XCTAssertFalse(rig.engine.alertSetupOwed, "the older failure is not written over the newer answer")
        rig.engine.cancelArming()
    }

    // MARK: - m.16 and m.17: the watch's part, and the old test record's removal

    /// The watch's part is decided when it is sent: a watch link gone while iCloud's part was under way gets nothing, and
    /// the line leaves the watch out (gpt-6.2-astra-m.16). Red: decided at the tap.
    func testTheWatchsPartIsDecidedWhenItIsSent() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: true)
        cloud.testRecordSaveForTesting = { record in
            calls.order.append("record:" + record.recordID.recordName)
            calls.recordsSaved.append(record.recordID.recordName)
            rig.engine.testAlertWatchReadyForTesting = false   // the watch's link goes meanwhile
        }
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.watchSent, [], "the link was gone when the part would go")
        let line = try XCTUnwrap(rig.engine.testAlertLine)
        XCTAssertTrue(line.contains("on your other devices, but not on this iPhone itself"), line)
        XCTAssertFalse(line.contains("Apple Watch"), line)
    }

    /// The watch is told on iCloud's answer, before this iPhone's last test record is removed (gpt-6.2-astra-m.17). Red:
    /// after the removal.
    func testTheWatchIsToldBeforeTheOldRecordIsRemoved() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: true)
        await rig.engine.sendTestAlert()
        let first = try XCTUnwrap(calls.recordsSaved.first)
        allowAnotherTest(rig)
        calls.order = []
        await rig.engine.sendTestAlert()
        let second = try XCTUnwrap(calls.recordsSaved.last)
        XCTAssertEqual(calls.order.filter { !$0.hasPrefix("sub:") }, ["record:" + second, "watch", "delete:" + first])
    }

    /// A removal that fails stays owed and is tried again at the next test, so each test record goes in the end
    /// (gpt-6.2-astra-m.17). Red: a failed removal was never tried again.
    func testARemovalThatFailsIsTriedAgainAtTheNextTest() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        await rig.engine.sendTestAlert()
        let first = try XCTUnwrap(calls.recordsSaved.first)
        calls.failingDeletes = [first]
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()
        let second = try XCTUnwrap(calls.recordsSaved.last)
        XCTAssertEqual(calls.recordsDeleted, [first], "tried, and failed")
        calls.failingDeletes = []
        allowAnotherTest(rig)
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.recordsDeleted.filter { $0 == first }.count, 2, "tried again")
        XCTAssertTrue(calls.recordsDeleted.contains(second), "and the one after it")
    }

    // MARK: - m.18: an account lookup that times out

    /// An account lookup that times out says iCloud didn't answer (T7b), not that iCloud isn't available
    /// (gpt-6.2-astra-m.18). Red: N6.
    func testAnAccountLookupThatTimesOutSaysICloudDidNotAnswer() async throws {
        let (rig, cloud, calls) = try await makeTestRig(watch: false)
        cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        await rig.engine.sendTestAlert()
        XCTAssertEqual(calls.recordsSaved, [])
        XCTAssertEqual(rig.engine.testAlertLine, TestAlert.noAnswerLine)   // no claim of iCloud's part (GPT-6-m4.3)
    }

    // MARK: - m.19: a test's full-iCloud refusal across a launch, retired by 1.15

    /// A test refused for a full iCloud names it for this run of the app only: since 1.15 a launch forgets it, and the
    /// next ARM tap's check of iCloud finds a full iCloud again (BACKLOG 265's group 3, part 3(c); RULED: removed). It
    /// was kept across a launch from gpt-6.2-astra-m.19 until then. A test that goes through still clears it.
    func testATestsFullICloudRefusalIsNotKeptAcrossALaunch() async throws {
        let (rig, _, calls) = try await makeTestRig(watch: false)
        calls.recordError = CKError(.quotaExceeded)
        await rig.engine.sendTestAlert()
        XCTAssertTrue(rig.engine.cloudPushRefusedForQuota, "full")
        XCTAssertFalse(relaunch().cloudPushRefusedForQuota, "not kept across a launch (part 3(c))")
        allowAnotherTest(rig)
        calls.recordError = nil
        await rig.engine.sendTestAlert()
        XCTAssertFalse(rig.engine.cloudPushRefusedForQuota, "a test went through")
    }

    // MARK: - Rigs and waits

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let entitlements: ProEntitlements
    }

    /// What the test's iCloud and watch stand-ins were asked, in order: "sub:" and an ID for a subscription saved,
    /// "record:" and a name for a record saved, "delete:" and a name for a record removed, "watch" for the watch's part.
    private final class Calls {
        var existing: [CKSubscription] = []
        var subscriptionsSaved: [String] = []
        var recordError: Error?
        var recordsSaved: [String] = []
        var recordsDeleted: [String] = []
        var failingDeletes: Set<String> = []
        var watchSent: [WatchAlertMessage] = []
        var order: [String] = []
    }

    /// Round m's rig: an installation verified for "account-a", Pro, alerts and backup on, online, with iCloud's and the
    /// watch's answers stood in.
    /// The arm's setup fails and answers first; a returning connection's setup, begun after that answer, goes through. Each
    /// answer is noted: the arm's failure owes the setup, and the newer success settles it (gpt-6.2-astra-m.15: each setup
    /// begins a generation of its own, the reconnect's included). Item 248's test gaps 248m2-21 and -22, written with
    /// BACKLOG 265's group 4.
    func testANewerAlertSetupsAnswerIsNotedOverAnOlderOnesFailure() async throws {
        let (rig, _, gate) = try await makeSetupRaceRig()
        rig.engine.beginArming()   // the arm's setup: its first save is held, then fails
        let held = await waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the arm's setup waits at its first save")
        gate.open()
        let owed = await waitUntil(timeout: 5) { rig.engine.alertSetupOwed }
        XCTAssertTrue(owed, "the arm's failure is noted: a setup is owed")
        rig.engine.refreshAlertSetup()   // a returning connection's, begun after the arm's answer
        let settled = await waitUntil(timeout: 5) { !rig.engine.alertSetupOwed }
        XCTAssertTrue(settled, "the newer setup's answer is noted")
        rig.engine.cancelArming()
    }

    private func makeTestRig(watch: Bool) async throws -> (Rig, CloudExfiltrator, Calls) {
        let enrollment = try await verifiedEnrollment()
        let calls = Calls()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { calls.existing }
        cloud.subscriptionSaveForTesting = { subscription in
            calls.order.append("sub:" + subscription.subscriptionID)
            calls.subscriptionsSaved.append(subscription.subscriptionID)
            return true
        }
        cloud.readSubmitForTesting = { _ in }
        cloud.readDeadlineForTesting = 0.2
        cloud.testRecordSaveForTesting = { record in
            calls.order.append("record:" + record.recordID.recordName)
            if let error = calls.recordError { throw error }
            calls.recordsSaved.append(record.recordID.recordName)
        }
        cloud.testRecordDeleteForTesting = { name in
            calls.order.append("delete:" + name)
            calls.recordsDeleted.append(name)
            return !calls.failingDeletes.contains(name)
        }
        let rig = makeArmRig(cloud: cloud) {
            $0.responseMode = .siren
            $0.notifyOtherDevices = true
            $0.cloudBackup = true
        }
        rig.engine.testAlertWatchReadyForTesting = watch
        rig.engine.testAlertWatchSendForTesting = { message in
            calls.order.append("watch")
            calls.watchSent.append(message)
        }
        return (rig, cloud, calls)
    }

    /// Round l's rig: no camera or microphone tripwire, the volume and passcode stood in, a minute's countdown.
    private func makeArmRig(cloud: CloudExfiltrator = CloudExfiltrator(), configure: (AppSettings) -> Void = { _ in }) -> Rig {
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
        return Rig(engine: engine, store: store, settings: settings, entitlements: entitlements)
    }

    /// The alert setup's calls (round k's), with the first subscription save held by a gate and then failing, every
    /// later one succeeding.
    private final class SetupCalls {
        var saves = 0
        var setupsFinished = 0
    }

    private func makeSetupRaceRig() async throws -> (Rig, SetupCalls, Gate) {
        let calls = SetupCalls()
        let gate = Gate()
        let cloud = CloudExfiltrator(enrollment: try await verifiedEnrollment())
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = { [] }
        cloud.subscriptionSaveForTesting = { _ in
            calls.saves += 1
            if calls.saves == 1 {
                await gate.wait()
                return false
            }
            return true
        }
        cloud.automaticSetupFinishedForTesting = { calls.setupsFinished += 1 }
        cloud.readSubmitForTesting = { _ in }
        cloud.readDeadlineForTesting = 0.2
        let rig = makeArmRig(cloud: cloud) {
            $0.notifyOtherDevices = true
            $0.cloudBackup = true
            $0.jammingResponse = false
        }
        return (rig, calls, gate)
    }

    private func verifiedEnrollment() async throws -> CloudEnrollment {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        return enrollment
    }

    /// The minute between tests, taken back as a new launch an hour later would have it.
    private func allowAnotherTest(_ rig: Rig) {
        rig.engine.testAlertLastStart = nil
        UserDefaults.standard.set(Date().addingTimeInterval(-3600), forKey: TestAlert.lastStartKey)
    }

    /// A new launch's engine, on the same phone's stored state.
    private func relaunch() -> MonitoringEngine {
        TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: EventStore(), cloud: CloudExfiltrator(),
                                             camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
                                             timing: EngineCharacterizationTests.fastTiming, thermalState: { .nominal }))
    }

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

    private func texts(_ input: ArmCheck.Input) -> [String] { ArmCheck.lines(input).map(\.text) }

    private func input(_ change: (inout ArmCheck.Input) -> Void) -> ArmCheck.Input {
        var input = ArmCheck.Input()
        change(&input)
        return input
    }

    /// Holds a stand-in's answer until the test opens it.
    private final class Gate: @unchecked Sendable {
        private var continuation: CheckedContinuation<Void, Never>?
        private(set) var waiting = false
        private var opened = false

        @MainActor func wait() async {
            guard !opened else { return }
            waiting = true
            await withCheckedContinuation { self.continuation = $0 }
        }

        @MainActor func open() {
            opened = true
            continuation?.resume()
            continuation = nil
        }
    }

    /// UIKit's answer on whether the phone is unlocked, as the test sets it.
    private final class LockState: @unchecked Sendable {
        var unlocked = false
    }

    /// The output volume, as the test sets it.
    private final class Volume {
        var level: Float
        init(_ level: Float) { self.level = level }
    }

    /// A screen laid out in a window that stays up until `close()` (item 122's pattern).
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
