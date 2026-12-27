//
//  Item290ReviewTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, what the full review and the test audit of 1.17's code so far (2026-12-22, at c3d9d83e) found that goes
//  into the small fixes: the priority of what is sent to and read from iCloud (full-90), the order in which a launch reads the
//  settings and their canary, and a camera that fails twice within a minute. What they found on Home is in Item290HomeTests,
//  Vision's entry in Item265TripwireOutageTests, and the two faults of 1.16.1 in Item290ArmedEdgesTests and
//  Item290AutoLensTests. Each written before its fix, red at that commit; the guards pass on both sides, and say so.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290ReviewTests: XCTestCase {

    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated private var canary: URL { canaryFolder.appendingPathComponent("canary") }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Review")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem290Canary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canary
    }

    override func tearDown() {
        AppSettings.beforeCanaryReadForTesting = nil
        unseal()
        try? FileManager.default.removeItem(at: canaryFolder)
        AppSettings.canaryURLOverrideForTesting = nil
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) }
        else { defaults.removeObject(forKey: Self.settingsKey) }
        defaults.removeObject(forKey: CloudExfiltrator.testRecordsToRemoveKey)
        TestIsolation.tearDown()
        super.tearDown()
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    // MARK: - The priority of what goes to iCloud and comes from it (full-90)

    /// Apple: work of the ordinary priority pauses while an iPhone is in Low Power Mode; the evidence goes at this one.
    private static let raised = QualityOfService.userInitiated

    private func verifiedCloud(session: UUID? = nil) async throws -> CloudExfiltrator {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        if let session { enrollment.registerSession(session) }
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.readDeadlineForTesting = 0.2
        return cloud
    }

    /// Answers a save or a delete as CloudKit does when all of it goes through.
    private func land(_ operation: CKModifyRecordsOperation) {
        for record in operation.recordsToSave ?? [] { operation.perRecordSaveBlock?(record.recordID, .success(record)) }
        for id in operation.recordIDsToDelete ?? [] { operation.perRecordDeleteBlock?(id, .success(())) }
        operation.modifyRecordsResultBlock?(.success(()))
    }

    private func land(_ operation: CKModifySubscriptionsOperation) {
        for saved in operation.subscriptionsToSave ?? [] { operation.perSubscriptionSaveBlock?(saved.subscriptionID, .success(saved)) }
        for id in operation.subscriptionIDsToDelete ?? [] { operation.perSubscriptionDeleteBlock?(id, .success(())) }
        operation.modifySubscriptionsResultBlock?(.success(()))
    }

    /// An armed iPhone's heartbeat: its two records in one operation at the evidence's priority, the rest of it as it was. Red:
    /// the ordinary priority.
    func testAHeartbeatGoesAtTheEvidencesPriority() async throws {
        let session = UUID()
        let cloud = try await verifiedCloud(session: session)
        var beats: [CKModifyRecordsOperation] = []
        cloud.beatSubmitForTesting = { operation in
            beats.append(operation)
            self.land(operation)
        }
        let met = await cloud.pushBeatReporting(HeartbeatBeat(session: session, sequence: 1, deviceName: "Item 290",
                                                              batteryLevel: 0.5, charging: true))
        XCTAssertEqual(met, .landed, "a control: the beat went")
        let beat = try XCTUnwrap(beats.first)
        XCTAssertEqual(beats.count, 1, "one operation")
        XCTAssertEqual(beat.qualityOfService, Self.raised)
        XCTAssertEqual(beat.recordsToSave?.count, 2, "a control: its two records")
        XCTAssertEqual(beat.savePolicy, .allKeys)
        XCTAssertFalse(beat.isAtomic, "each record read on its own")
    }

    /// The ARM tap's check: its save and the delete after it. Red: the ordinary priority for both.
    func testTheArmTapsCheckGoesAtTheEvidencesPriority() async throws {
        let phone = try await Item265Rig.phone()
        phone.cloud.armCheckSaveForTesting = nil
        phone.cloud.armCheckDeleteForTesting = nil
        var operations: [CKModifyRecordsOperation] = []
        phone.cloud.armCheckSubmitForTesting = { operation in
            operations.append(operation)
            self.land(operation)
        }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let both = await Item265Rig.waitUntil(timeout: 3) { operations.count == 2 }
        XCTAssertTrue(both, "a control: a save, then its delete (\(operations.count))")
        XCTAssertEqual(operations.map(\.qualityOfService), [Self.raised, Self.raised])
    }

    /// A test alert, start to end: the alerts it sets up, its own alert, its record and the removal of the last test's record;
    /// then turning the alerts off. Red: the setup at the lowest of the three, the records at the ordinary priority.
    func testATestAlertAndTheAlertsSetupGoAtTheEvidencesPriority() async throws {
        let cloud = try await verifiedCloud()
        cloud.existingSubscriptionsForTesting = { [] }
        var asked: [(what: String, priority: QualityOfService)] = []
        cloud.subscriptionSaveSubmitForTesting = { operation in
            asked.append(("the setup of " + (operation.subscriptionsToSave?.first?.subscriptionID ?? "nothing"),
                          operation.qualityOfService))
            self.land(operation)
        }
        cloud.testRecordSubmitForTesting = { operation in
            asked.append(("the test's record", operation.qualityOfService))
            self.land(operation)
        }
        cloud.testRecordDeleteSubmitForTesting = { operation in
            asked.append(("the last test's removal", operation.qualityOfService))
            self.land(operation)
        }
        cloud.subscriptionDeleteSubmitForTesting = { operation in
            asked.append(("the alerts' removal", operation.qualityOfService))
            self.land(operation)
        }
        UserDefaults.standard.set([CloudExfiltrator.testRecordPrefix + UUID().uuidString],
                                  forKey: CloudExfiltrator.testRecordsToRemoveKey)
        let id = UUID()
        let sent = await cloud.sendTestAlert(id: id, alertsWanted: { true })
        XCTAssertEqual(sent.outcome, .sent, "a control: the test went")
        await cloud.removeEarlierTestRecords(forTest: id)
        let off = await cloud.setCrossDeviceAlerts(false)
        XCTAssertTrue(off, "a control: the alerts are off")
        XCTAssertEqual(asked.map(\.what).sorted(),
                       (["the setup of " + CloudExfiltrator.makeTamperSubscription().subscriptionID,
                         "the setup of " + CloudExfiltrator.makeDisarmSubscription().subscriptionID,
                         "the setup of " + CloudExfiltrator.testSubscriptionID,
                         "the test's record", "the last test's removal", "the alerts' removal"]).sorted(), "a control: each step")
        for (what, priority) in asked { XCTAssertEqual(priority, Self.raised, what) }
    }

    /// Everything the owner or an armed session waits for from iCloud: the alerts listed and the connection made ready at an arm,
    /// another device's last heartbeat, a pull of its events, a full photo or clip, and whether iCloud still has a record. Red:
    /// the ordinary priority for each.
    func testWhatIsReadFromICloudIsAskedForAtTheEvidencesPriority() async throws {
        let session = UUID()
        let cloud = try await verifiedCloud(session: session)
        var asked: [CKDatabaseOperation] = []
        cloud.readSubmitForTesting = { asked.append($0) }   // never answered: each ends at its deadline
        let reads: [(what: String, read: @MainActor () async -> Void)] = [
            ("an arm's warm-up", { _ = await cloud.warmUp(alertsWanted: { true }) }),
            ("a device's last heartbeat", { _ = await cloud.latestBeat(session: session) }),
            ("a pull", { _ = await cloud.fetchRecentEventsReporting() }),
            ("a full photo or clip", { _ = await cloud.fetchFullMedia(for: session) }),
            ("whether a record is there", { _ = await cloud.presentRecordNames(["meta-v2-" + session.uuidString]) }),
        ]
        for (what, read) in reads {
            asked.removeAll()
            await read()
            let submitted = await Item265Rig.waitUntil(timeout: 2) { !asked.isEmpty }
            XCTAssertTrue(submitted, "a control: \(what) asked iCloud")
            if what == "an arm's warm-up" {   // the listing, and then the query that makes the connection ready
                let ready = await Item265Rig.waitUntil(timeout: 2) { asked.contains { $0 is CKQueryOperation } }
                XCTAssertTrue(ready, "a control: \(what)'s query")
                XCTAssertTrue(asked.contains { $0 is CKFetchSubscriptionsOperation }, "a control: \(what)'s listing")
            }
            for operation in asked { XCTAssertEqual(operation.qualityOfService, Self.raised, "\(what): \(type(of: operation))") }
        }
    }

    /// Guards: the evidence keeps the priority it had, and iCloud's clean-up of old photos and clips stays below it, where a
    /// phone low on battery may put it off: its search for old records, and its deletes.
    func testTheEvidenceStaysRaisedAndTheCleanUpDoesNot() async throws {
        let phone = try await Item265Rig.phone()
        phone.cloud.saveAttemptForTesting = nil
        var saves: [CKModifyRecordsOperation] = []
        phone.cloud.submitForTesting = { operation in
            saves.append(operation)
            self.land(operation)
        }
        await phone.engine.exfiltrate(try Item265Rig.evidence(phone, cameras: []))
        XCTAssertFalse(saves.isEmpty, "a control: the event went up")
        for save in saves {
            XCTAssertEqual(save.qualityOfService, Self.raised, "the evidence")
            // Over the record's earlier copy: iCloud would refuse the later ones, with the thumbnail, the end and the owner's mark
            // (the tests' audit's 197).
            XCTAssertEqual(save.savePolicy, .allKeys)
        }

        let cloud = try await verifiedCloud()
        let granted = await cloud.acquireCloudLease()
        let lease = try XCTUnwrap(granted)
        var searches: [CKDatabaseOperation] = [], deletes: [CKModifyRecordsOperation] = []
        cloud.readSubmitForTesting = { searches.append($0) }
        cloud.submitForTesting = { operation in
            deletes.append(operation)
            self.land(operation)
        }
        _ = await cloud.eventIDsOfMetaRecordsForTesting(olderThan: Date(), type: CloudExfiltrator.metaRecordTypeV2, lease: lease)
        _ = await cloud.delete([CKRecord.ID(recordName: "photo-front-v2-" + UUID().uuidString)], from: nil, lease: lease)
        XCTAssertEqual(searches.count, 1, "a control: one search")
        XCTAssertEqual(deletes.count, 1, "a control: one delete")
        XCTAssertNotEqual(searches.first?.qualityOfService, Self.raised, "the clean-up's search")
        XCTAssertNotEqual(deletes.first?.qualityOfService, Self.raised, "the clean-up's deletes")
    }

    // MARK: - The settings at a launch the unlock falls into (the test audit)

    /// A canary the process cannot read: what a file with first-unlock protection is before the unlock.
    private func seal() throws {
        try Data("1".utf8).write(to: canary)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: canary.path)
    }

    nonisolated private func unseal() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
    }

    /// The owner unlocks the phone while a launch reads the settings: the store answers nothing before the unlock, and both the
    /// store and the canary answer after it. The launch has the owner's settings. Red: it read the store first and the canary
    /// after, so nothing stored and a readable canary made it a new install, on the defaults, which it could then save over the
    /// owner's.
    func testAnUnlockWhileTheSettingsAreReadIsNotTakenForANewInstall() throws {
        let owner = AppSettings(alarm: true)
        owner.enabledSensors = [.motion, .audio, .touch]
        owner.deviceLabel = "Study iPhone"
        owner.cloudBackup = false
        let stored = try JSONEncoder().encode(owner)
        UserDefaults.standard.removeObject(forKey: Self.settingsKey)   // sealed: the store answers nothing
        try seal()
        AppSettings.beforeCanaryReadForTesting = {   // the unlock
            AppSettings.beforeCanaryReadForTesting = nil
            UserDefaults.standard.set(stored, forKey: Self.settingsKey)
            self.unseal()
        }
        let settings = AppSettings.load()
        XCTAssertFalse(settings.awaitingUnlock, "a control: both could be read")
        XCTAssertFalse(settings.noneStoredAtLoad, "not a new install")
        XCTAssertEqual(settings.deviceLabel, "Study iPhone")
        XCTAssertEqual(settings.enabledSensors, [.motion, .audio, .touch])
        XCTAssertFalse(settings.cloudBackup, "backup as the owner left it")
    }

    // MARK: - A camera that fails twice within a minute (the test audit)

    /// A phone armed on its charger with its camera kept warm, whose minute between two camera failures lasts `wait`.
    private func cameraPhone(wait: TimeInterval, _ readiness: CameraReadiness = .instant) -> Item265ArmingPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.cameraErrorDebounce = wait
        let phone = Item265ArmingRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
            $0.cameraReadiness = readiness
            $0.responseMode = .stealth
        }
        phone.engine.chargingForTesting = true
        arm(phone)
        return phone
    }

    private func arm(_ phone: Item265ArmingPhone) {
        Item265ArmingRig.arm(phone)
        pump(until: { false }, timeout: 0.3)   // what going live asked of the camera has landed
    }

    /// The camera's session killed: it runs no more, and says so.
    private func fail(_ phone: Item265ArmingPhone) {
        phone.camera.setRecordingActive(false)
        phone.camera.onSessionEvent?(.runtimeError("a test's error"))
    }

    private func cameraEntries(_ phone: Item265ArmingPhone) -> Int {
        phone.store.events.filter { $0.stateChange == "cameraError" }.count
    }

    /// The camera fails, is started again at once, and fails again within the minute: it is started once more when the minute
    /// is over, with no second entry. Red: the second failure was passed over for good, and the camera stayed down until the
    /// next photo, with Vision blind.
    func testACameraThatFailsTwiceWithinTheMinuteIsStartedAgainWhenItIsOver() {
        let phone = cameraPhone(wait: 1)
        defer { phone.engine.disarm() }
        let asked = phone.camera.engineWarmUpCalls
        fail(phone)
        XCTAssertTrue(pump(until: { phone.camera.engineWarmUpCalls == asked + 1 }, timeout: 0.5), "a control: the first, at once")
        fail(phone)
        fail(phone)   // a camera tells of one failure more than once
        XCTAssertFalse(pump(until: { phone.camera.engineWarmUpCalls > asked + 1 }, timeout: 0.4), "not within the minute")
        XCTAssertTrue(pump(until: { phone.camera.engineWarmUpCalls > asked + 1 }, timeout: 2), "once it is over")
        XCTAssertFalse(pump(until: { phone.camera.engineWarmUpCalls > asked + 2 }, timeout: 1.5), "and once only: it runs")
        XCTAssertEqual(cameraEntries(phone), 1, "one entry")
    }

    /// A camera that fails after every start is started once a minute, and writes no entry after its first: the status entries
    /// the log keeps are few, and a night of failures must not push the others out.
    func testACameraThatGoesOnFailingIsStartedOnceAMinuteWithOneEntry() {
        let phone = cameraPhone(wait: 0.5)
        defer { phone.engine.disarm() }
        let asked = phone.camera.engineWarmUpCalls
        var failed = asked
        fail(phone)
        pump(until: {
            if phone.camera.engineWarmUpCalls > failed {
                failed = phone.camera.engineWarmUpCalls
                fail(phone)
            }
            return false
        }, timeout: 3)
        let starts = phone.camera.engineWarmUpCalls - asked
        XCTAssertGreaterThanOrEqual(starts, 3, "it goes on trying")
        XCTAssertLessThanOrEqual(starts, 8, "no more than once a minute after the first")
        XCTAssertEqual(cameraEntries(phone), 1, "one entry")
    }

    /// A guard: a camera that runs by the end of the minute, as after a trip's photo, is left alone, and so is one that is to
    /// stay down on battery by then, and one whose armed session has ended.
    func testACameraThatRunsByThenOrWhoseArmedSessionEndedIsLeftAlone() {
        let running = cameraPhone(wait: 0.6)
        fail(running)
        fail(running)
        pump(until: { false }, timeout: 0.2)
        running.camera.setRecordingActive(true)
        var asked = running.camera.engineWarmUpCalls
        XCTAssertFalse(pump(until: { running.camera.engineWarmUpCalls > asked }, timeout: 1.2), "it runs")
        running.engine.disarm()

        let onBattery = cameraPhone(wait: 0.6, .auto)
        fail(onBattery)
        fail(onBattery)
        pump(until: { false }, timeout: 0.2)
        onBattery.engine.chargingForTesting = false
        onBattery.engine.handleBatteryStateChange(charging: false)
        asked = onBattery.camera.engineWarmUpCalls
        XCTAssertFalse(pump(until: { onBattery.camera.engineWarmUpCalls > asked }, timeout: 1.2), "on battery, in Auto")
        onBattery.engine.disarm()

        let ended = cameraPhone(wait: 0.6)
        fail(ended)
        fail(ended)
        pump(until: { false }, timeout: 0.2)
        ended.engine.disarm()
        asked = ended.camera.engineWarmUpCalls
        XCTAssertFalse(pump(until: { ended.camera.engineWarmUpCalls > asked }, timeout: 1.2), "disarmed")
    }

    /// The minute belongs to its armed session: a camera that fails in the next one, seconds later, has its own entry and is
    /// started again at once, and its second failure there is not passed over either. Red: the first failure of the new armed
    /// session was passed over.
    func testANewArmedSessionsFirstCameraFailureIsNotPassedOver() {
        let phone = cameraPhone(wait: 4)
        fail(phone)
        fail(phone)
        phone.engine.disarm()
        pump(until: { false }, timeout: 0.3)
        arm(phone)
        defer { phone.engine.disarm() }
        XCTAssertEqual(cameraEntries(phone), 1, "a control: the first armed session's")
        let asked = phone.camera.engineWarmUpCalls
        fail(phone)
        XCTAssertTrue(pump(until: { phone.camera.engineWarmUpCalls == asked + 1 }, timeout: 0.5), "started again at once")
        XCTAssertEqual(cameraEntries(phone), 2, "an entry of its own")
        fail(phone)
        XCTAssertTrue(pump(until: { phone.camera.engineWarmUpCalls == asked + 2 }, timeout: 6), "and when its minute is over")
    }

    /// The camera fails, is started again, and fails anew once the minute is over: a failure of its own, with its own entry, and the
    /// camera is started again at once. Taken for one more of the first failure's, it would leave no trace, an hour later as well
    /// (BACKLOG 290, the audit's 55).
    func testACameraThatFailsAgainAfterTheMinuteHasItsOwnEntry() {
        let phone = cameraPhone(wait: 0.5)
        defer { phone.engine.disarm() }
        let asked = phone.camera.engineWarmUpCalls
        fail(phone)
        XCTAssertTrue(pump(until: { phone.camera.engineWarmUpCalls == asked + 1 }, timeout: 2), "started again - a control")
        XCTAssertEqual(cameraEntries(phone), 1, "the first failure's entry - a control")
        pump(until: { false }, timeout: 0.8)   // past the minute
        fail(phone)
        XCTAssertEqual(cameraEntries(phone), 2, "the second's own")
        XCTAssertTrue(pump(until: { phone.camera.engineWarmUpCalls == asked + 2 }, timeout: 2), "started again - a control")
    }
}
