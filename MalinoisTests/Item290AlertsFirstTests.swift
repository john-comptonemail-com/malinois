//
//  Item290AlertsFirstTests.swift
//  MalinoisTests
//
//  1.18, row 38: the alerts to the owner's other devices before what waits. iCloud alerts them of an event only if the alert was there as the event
//  came. So Verify iCloud access sets the alerts up, and until that has worked once, each run of waiting uploads tries it first, for five seconds
//  at most. A tamper's own upload waits for nothing (ADR 0100, as amended). The account and what it does with each operation: `ICloudStandIn`.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290AlertsFirstTests: XCTestCase {

    private typealias Rig = Item265Rig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290AlertsFirst")
    }

    override func tearDown() {
        CloudExfiltrator.deadlineScaleForTesting = 1
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let both = Set([CloudExfiltrator.makeTamperSubscription(), CloudExfiltrator.makeDisarmSubscription()].map(\.subscriptionID))

    /// What a test changes while a phone works.
    @MainActor private final class Facts {
        var setups = 0
        var storageIsFull = false
        var tries = 0
        var note: Bool?
    }

    private func newFile() throws -> URL {
        try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
    }

    /// A phone whose iCloud is `icloud`, its launch over: verified, unless told otherwise, and its alerts never set up since. No setup is under
    /// way, and nothing waits.
    private func phone(_ icloud: ICloudStandIn, _ facts: Facts, enrollment: CloudEnrollment? = nil, alertsOn: Bool = true,
                       timing: EngineTiming = EngineCharacterizationTests.fastTiming) async throws -> Item265Phone {
        let phone = try await Rig.phone(enrollment: enrollment, timing: timing) {
            $0.gracePeriodSeconds = 0
            $0.notifyOtherDevices = alertsOn
        }
        icloud.serve(phone.cloud)
        phone.cloud.readDeadlineForTesting = nil   // as iCloud's own: a listing without an answer is waited for
        phone.cloud.automaticSetupBeganForTesting = { facts.setups += 1 }
        await Rig.launchReadIsOver(phone)
        XCTAssertEqual(ids(icloud), [], "the account has no alert - a control")
        return phone
    }

    private func ids(_ icloud: ICloudStandIn) -> Set<String> { Set(icloud.alerts.map(\.subscriptionID)) }

    /// An event made without a network, which waits.
    private func waitingEvent(on phone: Item265Phone) throws -> Event {
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        defer { phone.cloud.accountIdentityForTesting = { "account-a" } }
        return try Rig.evidence(phone, cameras: [])
    }

    /// `event`'s record is in iCloud.
    private func arrives(_ event: Event, in icloud: ICloudStandIn, within limit: TimeInterval = 5) async -> Bool {
        await Rig.waitUntil(timeout: limit) { icloud.records.contains { $0.recordID.recordName == "meta-v2-" + event.id.uuidString } }
    }

    /// Whether `operation` saves `event`'s record.
    private func has(_ event: Event, _ operation: CKDatabaseOperation) -> Bool {
        (operation as? CKModifyRecordsOperation)?.recordsToSave?.contains { $0.recordID.recordName == "meta-v2-" + event.id.uuidString } == true
    }

    /// Whether both alerts were saved before the record of `event` was handed over, by what iCloud was asked once it had been asked `earlier` things.
    private func alertsCameFirst(_ event: Event, _ icloud: ICloudStandIn, after earlier: Int = 0) -> Bool {
        let asked = Array(icloud.asked.dropFirst(earlier))
        let record = asked.firstIndex { has(event, $0) }
        let saved = asked.prefix(record ?? 0).compactMap { ($0 as? CKModifySubscriptionsOperation)?.subscriptionsToSave }
        return record != nil && Set(saved.flatMap { $0 }.map(\.subscriptionID)) == Self.both
    }

    // MARK: - Verify

    /// Somebody new verifies iCloud access. From that tap on events can go to iCloud, and both alerts are there. Red: none was, until the first arm
    /// with a network.
    func testVerifySetsTheAlertsUp() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        let phone = try await phone(icloud, facts, enrollment: CloudEnrollment(file: try newFile(), authenticate: { _ in true }))
        let outcome = await phone.engine.verifyCloudAccess()
        XCTAssertEqual(outcome, .verified(followUp: true), "a control")
        let done = await Rig.waitUntil(timeout: 5) { self.ids(icloud) == Self.both }
        XCTAssertTrue(done, "both alerts are set up: \(ids(icloud))")
    }

    /// An iPhone that is verified again, with an event waiting and its alerts turned off elsewhere meanwhile: the alerts are back before the event
    /// goes. Red: the event went, and nothing set them up.
    func testVerifyingAgainSetsThemUpAgainBeforeAnythingIsSent() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        let enrollment = CloudEnrollment(file: try newFile(), authenticate: { _ in true })
        _ = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        let phone = try await phone(icloud, facts, enrollment: enrollment)
        let first = try waitingEvent(on: phone)
        await phone.engine.retryPendingSync()
        let there = await arrives(first, in: icloud)
        XCTAssertTrue(there, "a first event is sent - a control")
        icloud.alerts = []
        let earlier = icloud.asked.count
        let second = try waitingEvent(on: phone)
        _ = await phone.engine.verifyCloudAccess()
        let gone = await arrives(second, in: icloud)
        XCTAssertTrue(gone, "the second is sent")
        XCTAssertEqual(ids(icloud), Self.both, "the alerts are back")
        XCTAssertTrue(alertsCameFirst(second, icloud, after: earlier), "and were before it was sent")
    }

    /// With Cross-device alerts off here, Verify leaves the account's alerts alone. With a setup that iCloud refuses, what waits is sent all the
    /// same, Settings says that the alerts aren't set up, and the next run tries again.
    func testVerifyWithTheSwitchOffOrARefusedSetup() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        let off = try await phone(icloud, facts, enrollment: CloudEnrollment(file: try newFile(), authenticate: { _ in true }), alertsOn: false)
        let outcome = await off.engine.verifyCloudAccess()
        XCTAssertEqual(outcome, .verified(followUp: true), "a control")
        await Rig.waitUntil(timeout: 1) { !icloud.alertChanges.isEmpty }
        XCTAssertEqual(ids(icloud), [], "the switch is off: none")

        CloudExfiltrator.deadlineScaleForTesting = 0.1   // Verify tries for five seconds, and then the run
        let refusing = ICloudStandIn()
        let enrollment = CloudEnrollment(file: try newFile(), authenticate: { _ in true })
        _ = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        let phone = try await phone(refusing, facts, enrollment: enrollment)
        let first = try waitingEvent(on: phone)
        refusing.answer = { $0 is CKModifySubscriptionsOperation ? .fails(.serverRejectedRequest) : .does }
        _ = await phone.engine.verifyCloudAccess()
        let gone = await arrives(first, in: refusing)
        XCTAssertTrue(gone, "refused: the event is sent without")
        let owed = await Rig.waitUntil(timeout: 2) { phone.engine.alertSetupOwed }
        XCTAssertTrue(owed, "and the setup is still to be done, which Settings says")
        await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive && !phone.engine.cloudRestoreInProgress }
        refusing.answer = { _ in .does }
        let earlier = refusing.asked.count
        let second = try waitingEvent(on: phone)
        await phone.engine.retryPendingSync()
        let later = await arrives(second, in: refusing)
        XCTAssertTrue(later, "the next event is sent")
        XCTAssertEqual(ids(refusing), Self.both, "and the alerts are there")
        XCTAssertTrue(alertsCameFirst(second, refusing, after: earlier), "after the alerts, which the run set up first")
    }

    // MARK: - What waits

    /// The first arm is made without a network, and there is a trip. Whatever starts the run that sends it, both alerts are there before its record.
    /// Red: the event went first, and no other device was ever told of it.
    func testWhateverStartsTheRunTheAlertsComeFirst() async throws {
        let starts: [(String, Bool, (Item265Phone) async -> Void)] = [
            ("the network's return", true, { phone in
                phone.engine.simulateConnectivityForTesting(online: false)
                phone.engine.simulateConnectivityForTesting(online: true)
            }),
            ("the return to the screen", true, { $0.engine.handleScenePhase(true) }),
            ("the five-minute check", true, { $0.engine.runArmedCheck() }),
            ("iOS's notice about the account", true, { _ in NotificationCenter.default.post(name: .CKAccountChanged, object: nil) }),
            ("the Event Log", false, { await $0.engine.eventLogOpened() }),
        ]
        for (start, armed, go) in starts {
            let icloud = ICloudStandIn(), facts = Facts()
            let phone = try await phone(icloud, facts)
            phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
            var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [])
            if armed {
                let live = await Rig.arm(phone)
                XCTAssertTrue(live, "armed - a control")
                phone.engine.handleTrip(.motion)
                let answered = await Rig.waitUntil(timeout: 5) { phone.engine.state == .armed && phone.store.events.contains { !$0.isStateChange } }
                XCTAssertTrue(answered, "a trip - a control")
                event = try XCTUnwrap(phone.store.events.first { !$0.isStateChange })
                // Its own sending is over, or it would go by itself once there is a network.
                await Rig.waitUntil(timeout: 5) { Rig.logged(phone, event)?.cloudSyncState == .localOnly && !phone.engine.pendingSweepActive }
                try await Task.sleep(for: .milliseconds(200))
            } else {
                event = try waitingEvent(on: phone)
            }
            XCTAssertEqual(icloud.asked.filter { !($0 is CKQueryOperation) }.count, 0, "\(start): nothing was sent or set up yet - a control")
            phone.cloud.accountIdentityForTesting = { "account-a" }
            await go(phone)
            let gone = await arrives(event, in: icloud)
            XCTAssertTrue(gone, "\(start): the event is sent")
            XCTAssertTrue(alertsCameFirst(event, icloud), "\(start): after both alerts")
            phone.engine.disarm()
        }
    }

    /// The same at a launch: Malinois was closed before the network came back.
    func testAtALaunchTheAlertsComeFirst() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        let closed = try await phone(icloud, facts)
        let event = try waitingEvent(on: closed)
        let cloud = Rig.cloud(enrollment: closed.enrollment, saves: Item265Saves(), checks: Item265Checks())
        icloud.serve(cloud)
        let engine = TestIsolation.track(MonitoringEngine(settings: closed.settings, eventStore: closed.store, cloud: cloud, camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming, thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        let gone = await arrives(event, in: icloud)
        XCTAssertTrue(gone, "the launch sends it")
        XCTAssertTrue(alertsCameFirst(event, icloud), "after both alerts")
    }

    // MARK: - How long, and how often

    /// iCloud never answers the question for the alerts. The event goes after the limit, here a tenth of its five seconds, and not after the
    /// question's own twenty. A run that has to come again for a lost connection doesn't wait a second time.
    func testARunWaitsFiveSecondsAtMostAndOnce() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        var timing = EngineCharacterizationTests.fastTiming
        timing.sweepWaitFloor = 0.05
        let phone = try await phone(icloud, facts, timing: timing)
        icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .silent : .does }
        let event = try waitingEvent(on: phone)
        CloudExfiltrator.deadlineScaleForTesting = 0.1
        phone.engine.requiresCloudLeaseForTesting = true
        var sent: [Date] = []
        phone.engine.sweepUploadForTesting = { _ in
            sent.append(Date())
            return sent.count == 1 ? (.localOnly, .init(retryAfter: nil)) : (.synced, nil)
        }
        let began = Date()
        await phone.engine.retryPendingSync()
        let over = await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        XCTAssertTrue(over, "the run is over - a control")
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .synced, "the event is sent - a control")
        let first = try XCTUnwrap(sent.first).timeIntervalSince(began)
        XCTAssertGreaterThanOrEqual(first, 0.45, "the alerts had their time")
        XCTAssertLessThan(first, 1.5, "and no more")
        XCTAssertEqual(sent.count, 2, "a second pass - a control")
        XCTAssertLessThan(sent[1].timeIntervalSince(sent[0]), 0.4, "it waits for nothing")
        XCTAssertEqual(facts.setups, 1, "one setup for the run")
    }

    /// The first question for the account's alerts loses its connection, as on a network that has only just come back; the next one gets through. Both
    /// alerts are there before the event's record is, also where that gets through only in the run's second pass. Red: the event went a moment after the
    /// failed setup, and no other device was ever told of it.
    func testASetupThatFailsOnceIsTriedAgainBeforeTheEventGoes() async throws {
        for late in [false, true] {
            let icloud = ICloudStandIn(), facts = Facts()
            var timing = EngineCharacterizationTests.fastTiming
            timing.sweepWaitFloor = 0.05
            let phone = try await phone(icloud, facts, timing: timing)
            let event = try waitingEvent(on: phone)
            var questions = 0, tries = 0
            icloud.answer = { operation in
                if operation is CKFetchSubscriptionsOperation {
                    questions += 1
                    return questions == 1 ? .fails(.networkFailure) : .does
                }
                guard late, self.has(event, operation) else { return .does }
                tries += 1
                return tries <= 3 ? .fails(.networkFailure) : .does   // a pass tries a record three times
            }
            await phone.engine.retryPendingSync()
            let gone = await arrives(event, in: icloud, within: 8)
            XCTAssertTrue(gone, "late \(late): the event is sent")
            XCTAssertTrue(alertsCameFirst(event, icloud), "late \(late): after both alerts")
            XCTAssertEqual(facts.setups, 2, "late \(late): the setup that failed, and one more")
        }
    }

    /// iCloud turns the setup down and names a wait of its own. It is kept: the event isn't held for it, and the run's next pass, by when it is over, sets the
    /// alerts up before the event's record gets through.
    func testAWaitThatICloudNamesIsKept() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        var timing = EngineCharacterizationTests.fastTiming
        timing.sweepWaitFloor = 0.05
        let phone = try await phone(icloud, facts, timing: timing)
        let event = try waitingEvent(on: phone)
        var questions: [Date] = [], tries: [Date] = [], alertsAtTheLast: Set<String> = []
        icloud.answer = { operation in
            if operation is CKFetchSubscriptionsOperation {
                questions.append(Date())
                return questions.count == 1 ? .asksToWait(1) : .does
            }
            guard self.has(event, operation) else { return .does }
            tries.append(Date())
            alertsAtTheLast = self.ids(icloud)
            return tries.count <= 3 ? .fails(.networkFailure) : .does
        }
        await phone.engine.retryPendingSync()
        let gone = await arrives(event, in: icloud, within: 8)
        XCTAssertTrue(gone, "the event is sent")
        XCTAssertEqual(questions.count, 2, "asked twice in all")
        let asked = try XCTUnwrap(questions.first, "iCloud is asked")
        XCTAssertLessThan(try XCTUnwrap(tries.first).timeIntervalSince(asked), 0.4, "the event isn't held for iCloud's wait")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(questions.last).timeIntervalSince(asked), 1, "and iCloud isn't asked before it is over")
        XCTAssertEqual(alertsAtTheLast, Self.both, "both alerts are there as the record gets through")
    }

    /// Every setup fails, at once. The run tries it again for its five seconds, here half of one, with longer and longer pauses, and then sends the event.
    /// Its next pass waits for nothing more.
    func testASetupThatKeepsFailingHoldsARunForFiveSecondsAtMost() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        var timing = EngineCharacterizationTests.fastTiming
        timing.sweepWaitFloor = 0.05
        let phone = try await phone(icloud, facts, timing: timing)
        icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .fails(.networkFailure) : .does }
        let event = try waitingEvent(on: phone)
        CloudExfiltrator.deadlineScaleForTesting = 0.1
        phone.engine.requiresCloudLeaseForTesting = true
        var sent: [Date] = []
        phone.engine.sweepUploadForTesting = { _ in
            sent.append(Date())
            return sent.count == 1 ? (.localOnly, .init(retryAfter: nil)) : (.synced, nil)
        }
        let began = Date()
        await phone.engine.retryPendingSync()
        let over = await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        XCTAssertTrue(over, "the run is over - a control")
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .synced, "the event is sent - a control")
        let first = try XCTUnwrap(sent.first).timeIntervalSince(began)
        XCTAssertGreaterThanOrEqual(first, 0.45, "the alerts had their time")
        XCTAssertLessThan(first, 1.5, "and no more")
        XCTAssertEqual(sent.count, 2, "a second pass - a control")
        XCTAssertLessThan(sent[1].timeIntervalSince(sent[0]), 0.4, "it waits for nothing")
        XCTAssertTrue((3...4).contains(facts.setups), "a few tries, not one after another: \(facts.setups)")
    }

    /// An event's record is in iCloud, sent as it happened, and its photo alone still waits. No alert hangs on that any more: the run doesn't wait for
    /// one. Red: the photo waited five seconds.
    func testAPhotoThatIsLateWaitsForNoAlert() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        let phone = try await phone(icloud, facts)
        func isItsPhoto(_ operation: CKDatabaseOperation) -> Bool {
            (operation as? CKModifyRecordsOperation)?.recordsToSave?.contains { $0.recordID.recordName.hasPrefix("photo-") } == true
        }
        icloud.answer = { isItsPhoto($0) ? .fails(.permissionFailure) : $0 is CKFetchSubscriptionsOperation ? .silent : .does }
        let event = try Rig.evidence(phone)
        await phone.engine.exfiltrate(event)
        let there = await arrives(event, in: icloud)
        XCTAssertTrue(there, "its record is in iCloud - a control")
        XCTAssertNotEqual(Rig.logged(phone, event)?.cloudSyncState, .synced, "its photo isn't - a control")
        icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .silent : .does }
        let began = Date()
        await phone.engine.retryPendingSync()
        let gone = await Rig.waitUntil(timeout: 7) { Rig.logged(phone, event)?.cloudSyncState == .synced }
        XCTAssertTrue(gone, "the photo is sent - a control")
        XCTAssertLessThan(Date().timeIntervalSince(began), 2.5, "at once")
        XCTAssertEqual(facts.setups, 0, "and nothing is set up for it")
    }

    /// The run's first try finds no account, as just after a network's return. Its next try, a moment later, sets the alerts up before the event goes.
    func testARunWhoseFirstTryHadNoAccountStillSetsThemUpFirst() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        var timing = EngineCharacterizationTests.fastTiming
        timing.sweepWaitFloor = 0.05
        let phone = try await phone(icloud, facts, timing: timing)
        let event = try waitingEvent(on: phone)
        phone.cloud.accountIdentityForTesting = {
            facts.tries += 1
            if facts.tries == 1 { throw CKError(.networkFailure) }
            return "account-a"
        }
        await phone.engine.retryPendingSync()
        let gone = await arrives(event, in: icloud)
        XCTAssertTrue(gone, "the event is sent by the run's second try")
        XCTAssertGreaterThan(facts.tries, 1, "a control")
        XCTAssertTrue(alertsCameFirst(event, icloud), "after both alerts")
    }

    /// Once the alerts have been set up nothing waits for them again, whatever the account has: turned off on another device, they stay off. A full
    /// iPhone that can't save that they were set up remembers it all the same. Red: nothing was set up at all.
    func testAfterTheFirstTimeNothingWaitsAndNothingIsSetUp() async throws {
        for full in [false, true] {
            let icloud = ICloudStandIn(), facts = Facts()
            let enrollment = CloudEnrollment(file: try newFile(), authenticate: { _ in true }, persist: { data, url in
                if MainActor.assumeIsolated({ facts.storageIsFull }) { throw CocoaError(.fileWriteOutOfSpace) }
                try CloudEnrollment.write(data, to: url)
            })
            _ = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
            let phone = try await phone(icloud, facts, enrollment: enrollment)
            facts.storageIsFull = full
            let first = try waitingEvent(on: phone)
            await phone.engine.retryPendingSync()
            let there = await arrives(first, in: icloud)
            XCTAssertTrue(there && alertsCameFirst(first, icloud), "full \(full): the first event, after the alerts")
            icloud.alerts = []
            let second = try waitingEvent(on: phone)
            await phone.engine.retryPendingSync()
            let gone = await arrives(second, in: icloud)
            XCTAssertTrue(gone, "full \(full): the second is sent")
            XCTAssertEqual(ids(icloud), [], "full \(full): the alerts stay off")
            XCTAssertEqual(facts.setups, 1, "full \(full): one setup")
        }
    }

    /// Only a run that has something to alert of waits: with the entry of an arm alone, which alerts nobody, none does. It holds before and after.
    func testAnEntryThatAlertsNobodyWaitsForNothing() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        let phone = try await phone(icloud, facts)
        icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .silent : .does }
        let entry = Rig.statusEntry(phone, "pinChanged")
        await phone.engine.retryPendingSync()
        let gone = await Rig.waitUntil(timeout: 2) { Rig.logged(phone, entry)?.cloudSyncState == .synced }
        XCTAssertTrue(gone, "it goes at once")
        XCTAssertEqual(facts.setups, 0, "and sets up nothing")
    }

    /// Armed, the network there, and the alerts still being asked for: a trip's own record goes at once. Evidence before alerts. It holds before and
    /// after.
    func testATripWaitsForNothing() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        let phone = try await phone(icloud, facts)
        icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .silent : .does }
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        phone.engine.handleTrip(.motion)
        let gone = await Rig.waitUntil(timeout: 2.5) { icloud.records.contains { $0.recordType == CloudExfiltrator.metaRecordTypeV2 } }
        XCTAssertTrue(gone, "its record is in iCloud, within half of what a run waits")
        XCTAssertEqual(ids(icloud), [], "and no alert is set up yet - a control")
    }

    /// An arm's own setup is under way as a run begins that would need one: the run waits for that one, and doesn't ask iCloud a second time.
    func testARunJoinsASetupThatIsUnderWay() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        let phone = try await phone(icloud, facts)
        CloudExfiltrator.deadlineScaleForTesting = 0.1
        icloud.answer = { $0 is CKFetchSubscriptionsOperation ? .silent : .does }
        let event = try waitingEvent(on: phone)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let asked = await Rig.waitUntil(timeout: 3) { icloud.asked.contains { $0 is CKFetchSubscriptionsOperation } }
        XCTAssertTrue(asked, "the arm asks for the account's alerts - a control")
        await phone.engine.retryPendingSync()
        let gone = await arrives(event, in: icloud)
        XCTAssertTrue(gone, "the event is sent")
        XCTAssertEqual(icloud.asked.filter { $0 is CKFetchSubscriptionsOperation }.count, 1, "asked once")
    }

    // MARK: - What the note on the alerts holds for

    /// The alerts were set up once. A verification for another account ends that, and so does the next one for the first account: each account's alerts
    /// are its own, and may be gone. It holds before and after.
    func testAVerificationForAnotherAccountEndsTheNoteOnTheAlerts() async throws {
        let file = try newFile()
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        func verify(_ account: String) async {
            let verified = await enrollment.enroll(account: account, resolve: { account })
            XCTAssertTrue(verified, "\(account) is verified - a control")
            XCTAssertFalse(enrollment.alertsWereSetUp, "\(account): not set up yet")
        }
        func theNextStartKnows() async -> Bool {
            let next = CloudEnrollment(file: file, authenticate: { _ in true })
            _ = next.authorize(account: "account-a")
            return next.alertsWereSetUp
        }
        await verify("account-a")
        enrollment.noteAlertsSetUp(for: "account-a")
        let known = await theNextStartKnows()
        XCTAssertTrue(enrollment.alertsWereSetUp && known, "set up, and the next start knows it - a control")
        await verify("account-b")
        enrollment.noteAlertsSetUp(for: "account-a")   // a setup of the time before that only ends now
        XCTAssertFalse(enrollment.alertsWereSetUp, "another account's alerts say nothing here")
        await verify("account-a")
        let still = await theNextStartKnows()
        XCTAssertFalse(still, "nor does the next start take them for set up")
    }

    /// While a run sets the alerts up, somebody turns Cross-device alerts off here. Both saves still get through, and yet nothing is noted: whoever turns
    /// the switch on again has them set up before the next event. It holds before and after.
    func testASetupThatTheSwitchOvertakesIsNoSuccess() async throws {
        let icloud = ICloudStandIn(), facts = Facts()
        let phone = try await phone(icloud, facts)
        let event = try waitingEvent(on: phone)
        icloud.answer = { operation in
            if operation is CKModifySubscriptionsOperation, icloud.alertChanges.count == 2 { phone.settings.notifyOtherDevices = false }   // with the last one
            return .does
        }
        await phone.engine.retryPendingSync()
        let gone = await arrives(event, in: icloud)
        XCTAssertTrue(gone, "the event is sent - a control")
        XCTAssertEqual(ids(icloud), Self.both, "both saves got through - a control")
        XCTAssertFalse(phone.enrollment.alertsWereSetUp, "and it is no success")
    }

    // MARK: - The switch in Settings

    /// Cross-device alerts is turned off here on a full iPhone, so that it can't be saved that they aren't set up any more, and Malinois is closed. Turned
    /// on again later, they are set up, and nobody is accused of having turned them off. Red: the log named another device.
    func testTurnedOffHereOnAFullIPhoneAndOnAgainLaterAccusesNobody() async throws {
        let icloud = ICloudStandIn(), facts = Facts(), file = try newFile()
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, persist: { data, url in
            if MainActor.assumeIsolated({ facts.storageIsFull }) { throw CocoaError(.fileWriteOutOfSpace) }
            try CloudEnrollment.write(data, to: url)
        })
        _ = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        let phone = try await phone(icloud, facts, enrollment: enrollment)
        await phone.engine.refreshAlertSetup()?.value
        XCTAssertTrue(enrollment.alertsWereSetUp, "set up - a control")
        facts.storageIsFull = true
        let off = await phone.engine.changeCrossDeviceAlerts(false)
        XCTAssertTrue(off && icloud.alerts.isEmpty, "off for the whole account - a control")
        let reopened = CloudEnrollment(file: file, authenticate: { _ in true })
        let next = try await self.phone(icloud, facts, enrollment: reopened, alertsOn: false)
        XCTAssertTrue(reopened.alertsWereSetUp, "the storage still says that they are set up - a control")
        let on = await next.engine.changeCrossDeviceAlerts(true)
        XCTAssertTrue(on && ids(icloud) == Self.both, "on again - a control")
        XCTAssertEqual(next.store.events.compactMap(\.stateChange).filter { $0.hasPrefix("iCloudAlerts") }, [], "nobody is accused")
        XCTAssertTrue(reopened.alertsWereSetUp, "and they are noted as set up")
    }

    /// Cross-device alerts is turned off here, for the whole account, and iCloud's answer is lost: the switch still says on. That they were set up is
    /// forgotten before they go, so the next run sets them up again, and nothing here takes their absence for another device's doing.
    func testTurningTheAlertsOffForgetsThatTheyWereSetUpBeforeTheyGo() async throws {
        let icloud = ICloudStandIn(), facts = Facts(), file = try newFile()
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        _ = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        let phone = try await phone(icloud, facts, enrollment: enrollment)
        let first = try waitingEvent(on: phone)
        await phone.engine.retryPendingSync()
        let there = await arrives(first, in: icloud)
        XCTAssertTrue(there, "a first event is sent - a control")
        func noted() -> Bool { (try? String(contentsOf: file, encoding: .utf8))?.contains("alertsSetUpFor") == true }
        XCTAssertTrue(noted(), "that they were set up is saved")
        phone.cloud.subscriptionDeleteSubmitForTesting = { operation in
            facts.note = noted()
            icloud.alerts = []
            operation.modifySubscriptionsResultBlock?(.failure(CKError(.networkFailure)))   // they are gone, and nobody hears of it
        }
        let landed = await phone.engine.changeCrossDeviceAlerts(false)
        XCTAssertFalse(landed, "the switch stays on - a control")
        XCTAssertEqual(facts.note, false, "forgotten before iCloud is asked to take them away")
        let second = try waitingEvent(on: phone)
        await phone.engine.retryPendingSync()
        let gone = await arrives(second, in: icloud)
        XCTAssertTrue(gone, "the next event is sent")
        XCTAssertEqual(ids(icloud), Self.both, "with the alerts set up again, as the switch says")
    }
}
