//
//  Item290FullPhoneUploadsTests.swift
//  MalinoisTests
//
//  1.18, row 34: a full iPhone. The note of which iCloud account an event belongs to can't be saved there. Malinois knows the account all the
//  same, so the event and its alert go out while it runs (ADR 0076, as amended). An event never goes to an account that was verified later
//  (Item250RoundDTests), and another account that can't be noted still stops every upload (Item277IdentityAnswerTests).
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290FullPhoneUploadsTests: XCTestCase {

    private typealias Rig = Item265Rig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290FullPhone")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The storage of the iPhone, as the file with the account notes meets it.
    @MainActor private final class Storage { var isFull = false }

    private func newFile() throws -> URL {
        try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
    }

    /// An installation verified for "account-a" whose saves fail while `storage` is full.
    private func verified(_ file: URL, _ storage: Storage) async -> CloudEnrollment {
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, persist: { data, url in
            if MainActor.assumeIsolated({ storage.isFull }) { throw CocoaError(.fileWriteOutOfSpace) }
            try CloudEnrollment.write(data, to: url)
        })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation - a control")
        return enrollment
    }

    /// The file as Malinois reads it when it is opened again.
    private func openedAgain(_ file: URL) -> CloudEnrollment { CloudEnrollment(file: file, authenticate: { _ in true }) }

    private func event() -> Event { Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .pending) }

    private func synced(_ event: Event, on phone: Item265Phone) -> Bool { Rig.logged(phone, event)?.cloudSyncState == .synced }

    // MARK: - What a full iPhone sends

    /// Armed on a full iPhone, touched, and disarmed with the PIN. The owner's other devices hear of it: the touch's record, which their alert hangs
    /// on, the signs of life, the disarm and its own alert. Red: none of it left the iPhone, while its signs of life from before said that all is well.
    func testAFullIPhoneSendsItsEventsItsSignsOfLifeAndItsDisarm() async throws {
        let file = try newFile(), storage = Storage()
        let phone = try await Rig.phone(enrollment: await verified(file, storage)) { $0.gracePeriodSeconds = 0 }
        await Rig.launchReadIsOver(phone)
        var beats: [String] = []
        phone.cloud.beatSaveForTesting = { records in
            beats += records.map(\.recordID.recordName)
            return Dictionary(uniqueKeysWithValues: records.map { ($0.recordID.recordName, .success(())) })
        }
        storage.isFull = true
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        phone.engine.handleTrip(.motion)
        let trip = await Rig.waitUntil(timeout: 5) { !phone.saves.landed("meta-v2-").isEmpty }
        XCTAssertTrue(trip, "the movement's record is in iCloud: \(phone.saves.attempts)")
        let alive = await Rig.waitUntil(timeout: 5) { !beats.isEmpty }
        XCTAssertTrue(alive, "so is a sign of life of the session armed on the full iPhone")
        phone.engine.disarm()
        let disarm = await Rig.waitUntil(timeout: 5) { !phone.saves.landed("disarm-v2-").isEmpty }
        XCTAssertTrue(disarm, "the disarm's alert is out: \(phone.saves.attempts)")
        let reread = openedAgain(file)
        XCTAssertTrue(phone.store.events.allSatisfy { !reread.isBound($0, to: "account-a") }, "no note was saved - a control")
    }

    /// An upload is under way as the iPhone fills up and the next event's note can't be saved. The upload goes on, and iCloud's answer counts. Red:
    /// the failed note ended every upload under way.
    func testAnEventWhoseNoteCannotBeSavedBreaksOffNoOtherUpload() async throws {
        let storage = Storage()
        let phone = try await Rig.phone(enrollment: await verified(try newFile(), storage))
        await Rig.launchReadIsOver(phone)
        let first = try Rig.evidence(phone, cameras: [])
        let gate = Item265Gate()
        defer { gate.open() }
        phone.saves.reset()
        phone.saves.gate = { _ in gate }
        let upload = Task { await phone.engine.exfiltrate(first, as: .again) }
        let underWay = await Rig.waitUntil(timeout: 5) { gate.waiting }
        XCTAssertTrue(underWay, "the first event's upload is under way - a control")
        storage.isFull = true
        phone.enrollment.registerLocalEvent(event())
        gate.open()
        _ = await upload.value
        XCTAssertTrue(synced(first, on: phone), "it counts as sent")
        XCTAssertEqual(phone.saves.attempts.count, 1, "sent once")
    }

    /// Every save of the file but the ones that decide whose iCloud is used: one that fails ends no upload. Red: each ended all of them.
    func testNoFailedNoteOfARecordEndsTheUploads() async throws {
        let copy = { () -> Event in var one = self.event(); one.sourceDevice = "Other iPhone"; return one }
        let saves: [(String, (CloudEnrollment, CloudEnrollment.Lease) -> Void)] = [
            ("an event's", { gate, _ in gate.registerLocalEvent(self.event()) }),
            ("an armed session's", { gate, _ in gate.registerSession(UUID()) }),
            ("an entry's, written again", { gate, _ in gate.registerWrittenAgain(UUID(), to: "account-a") }),
            ("a copy's from iCloud", { gate, lease in _ = gate.registerRemoteEvents([copy()], lease: lease) }),
            ("the records of a restore", { gate, _ in gate.holdRestoredEvents([self.event()]) }),
            ("the clean-up at a return to the screen", { gate, _ in gate.pruneBindings(keeping: []) }),
        ]
        for (whose, save) in saves {
            let storage = Storage()
            let gate = await verified(try newFile(), storage)
            gate.registerLocalEvent(event())   // something for the clean-up to take
            let lease = try XCTUnwrap(gate.authorize(account: "account-a"))
            storage.isFull = true
            save(gate, lease)
            XCTAssertTrue(gate.isCurrent(lease), "\(whose): the uploads go on")
            XCTAssertEqual(gate.notice, CloudEnrollment.verifiedNotice, "\(whose): iCloud access is verified, and Settings says so")
        }
    }

    // MARK: - What is kept, and what a stop leaves

    /// An event is made on a full iPhone without a network. Then there is room again and no new event comes: the return to the screen, and while armed
    /// the five-minute check, save the note, and the event goes. Opened again, Malinois still knows whose it is. Red: only the next event brought it.
    func testOnceThereIsRoomTheNoteIsSavedAndTheEventGoes() async throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        defer { EventStore.rootOverrideForTesting = root }
        for armed in [false, true] {
            EventStore.rootOverrideForTesting = root.appendingPathComponent("armed-\(armed)", isDirectory: true)   // a log of its own
            let file = try newFile(), storage = Storage()
            let phone = try await Rig.phone(enrollment: await verified(file, storage)) { $0.gracePeriodSeconds = 0 }
            await Rig.launchReadIsOver(phone)
            if armed {
                let live = await Rig.arm(phone)
                XCTAssertTrue(live, "armed - a control")
            }
            let quiet = await Rig.waitUntil(timeout: 10) { !phone.engine.cloudCoordinator.somethingWaitsForASweep && !phone.engine.pendingSweepActive }
            XCTAssertTrue(quiet, "armed \(armed): nothing waits - a control")
            phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
            storage.isFull = true
            let made = try Rig.evidence(phone, cameras: [])
            XCTAssertFalse(openedAgain(file).isBound(made, to: "account-a"), "armed \(armed): its note is not saved - a control")
            phone.cloud.accountIdentityForTesting = { "account-a" }
            storage.isFull = false
            if armed { phone.engine.runArmedCheck() } else { phone.engine.handleScenePhase(true) }
            XCTAssertTrue(openedAgain(file).isBound(made, to: "account-a"), "armed \(armed): now it is")
            let gone = await Rig.waitUntil(timeout: 5) { self.synced(made, on: phone) }
            XCTAssertTrue(gone, "armed \(armed): and the event is in iCloud")
            if armed { phone.engine.disarm() }
        }
    }

    /// Malinois is closed before the note could be saved. Opened again it doesn't guess: the event goes nowhere, not to the account it was
    /// made under and not to one verified since. It holds before and after.
    func testAnEventWhoseNoteWasNeverSavedStaysOnThisIPhoneAfterAClose() async throws {
        let file = try newFile(), storage = Storage()
        let gate = await verified(file, storage)
        storage.isFull = true
        let made = event()
        gate.registerLocalEvent(made)
        for account in ["account-a", "account-b"] {
            let next = openedAgain(file)
            if account == "account-b" {
                let verified = await next.enroll(account: account, resolve: { account })
                XCTAssertTrue(verified, "verified for another account - a control")
            }
            let lease = try XCTUnwrap(next.authorize(account: account))
            XCTAssertFalse(next.authorizeUpload(event: made, lease: lease), account)
            XCTAssertEqual(next.uploadHoldReason(for: made), .unknownAccount, "\(account): and the Event Log says so")
        }
    }

    // MARK: - What the screens say

    /// The Event Log says of an event that waits only for its upload nothing else. Red: "Malinois won't upload them, and Retry can't", of an event that
    /// it went on to upload.
    func testAnEventWhoseNoteCannotBeSavedIsAnOrdinaryWaitingOne() async throws {
        let storage = Storage()
        let gate = await verified(try newFile(), storage)
        _ = gate.authorize(account: "account-a")
        storage.isFull = true
        let made = event()
        gate.registerLocalEvent(made)
        XCTAssertNil(gate.uploadHoldReason(for: made), "it only waits")
        XCTAssertFalse(gate.uploadHistoryUnknown(for: made), "and Malinois knows where it has been")
        XCTAssertTrue(gate.isBound(made, to: "account-a"), "and whose it is")
    }

    /// Settings' iCloud page: whether it says that this iPhone only waits for iCloud, and what it says of a fault.
    private func page(_ phone: Item265Phone) -> (waits: Bool, faults: [String]) {
        let facts = SettingsFacts(settings: phone.settings, engine: phone.engine, readings: SettingsReadings(), cloud: phone.cloud,
                                  enrollment: phone.enrollment)
        return (facts.waitsForICloud, facts.accessCaptions)
    }

    /// A phone whose iCloud can't be reached, so that nobody has named its account since it was started.
    private func offline(_ enrollment: CloudEnrollment) async throws -> Item265Phone {
        let phone = try await Rig.phone(enrollment: enrollment)
        await Rig.launchReadIsOver(phone)
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        enrollment.invalidateAccount()
        XCTAssertTrue(!enrollment.verified && enrollment.grantStands, "verified once, and iCloud hasn't said so again - a control")
        return phone
    }

    /// Opened without a network on a full iPhone, long after it was verified. An event's note can't be saved, nor can the clean-up of old notes at a return to the
    /// screen: Settings goes on saying that it waits for iCloud. Red: "Cloud verification could not be saved", under "Cloud access paused", with Verify.
    func testAFullIPhoneWithoutANetworkStillOnlyWaitsForICloud() async throws {
        let storage = Storage()
        let enrollment = await verified(try newFile(), storage)
        let phone = try await offline(enrollment)
        XCTAssertTrue(page(phone).waits, "it waits for iCloud - a control")
        enrollment.registerLocalEvent(event())   // of no row: something for the clean-up to take
        storage.isFull = true
        XCTAssertEqual(enrollment.pruneBindings(keeping: []), 0, "the clean-up can't be saved - a control")
        XCTAssertTrue(page(phone).waits, "after the clean-up it waits for iCloud")
        try Rig.evidence(phone, cameras: [])
        XCTAssertTrue(page(phone).waits, "an event's note can't be saved: it waits for iCloud")
        XCTAssertEqual(page(phone).faults, [], "and nothing is said of a verification")
    }

    /// Another account was signed in for a while, and what is noted of that can't be saved: that is said, since a new start would not know it. Once a save works
    /// it is said no more. Red: it stayed until iCloud named an account again.
    func testAnotherAccountsHoldThatCannotBeSavedIsSaidUntilItIs() async throws {
        for back in [false, true] {
            let storage = Storage()
            let enrollment = await verified(try newFile(), storage)
            let phone = try await offline(enrollment)
            storage.isFull = !back
            _ = enrollment.authorize(account: "account-b")
            if back {
                storage.isFull = true
                _ = enrollment.authorize(account: "account-a")
            }
            XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice, "back \(back): it can't be saved")
            XCTAssertFalse(page(phone).waits, "back \(back): and Settings says that")
            storage.isFull = false
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(enrollment.notice, back ? "" : CloudEnrollment.otherAccountNotice, "back \(back): saved")
            XCTAssertEqual(page(phone).waits, back, "back \(back): the verified account again: it waits for iCloud")
        }
    }

    /// Another device's events reach a full iPhone. It shows them, though it can't note whose they are. Red: it threw all of them away.
    func testAFullIPhoneShowsWhatAnotherDeviceSent() async throws {
        let icloud = ICloudStandIn(), storage = Storage()
        let phone = try await Rig.phone(enrollment: await verified(try newFile(), storage))
        await Rig.launchReadIsOver(phone)
        icloud.serve(phone.cloud)
        let theirs = event()
        icloud.keep(CloudExfiltrator.makeMetaRecord(theirs, deviceName: "Kitchen iPhone", thumbnailURL: nil))
        storage.isFull = true
        await phone.engine.pullForHome()
        XCTAssertEqual(Rig.logged(phone, theirs)?.isMirrored, true, "the other device's event is in the log")
        XCTAssertEqual(phone.engine.lastCloudPull?.complete, true, "and Home doesn't say that part couldn't be read")
        let lease = try XCTUnwrap(phone.enrollment.authorize(account: "account-a"))
        XCTAssertTrue(phone.enrollment.authorizeRecord(theirs.id, lease: lease), "its photo can be fetched")
    }

    /// The account changed while they were on their way: they are still dropped, on a full iPhone too. It holds before and after.
    func testWhatCameUnderAnotherAccountIsStillDropped() async throws {
        let storage = Storage()
        let gate = await verified(try newFile(), storage)
        let lease = try XCTUnwrap(gate.authorize(account: "account-a"))
        storage.isFull = true
        _ = gate.authorize(account: "account-b")
        var theirs = event()
        theirs.sourceDevice = "Kitchen iPhone"
        XCTAssertFalse(gate.registerRemoteEvents([theirs], lease: lease), "not taken")
        XCTAssertFalse(gate.authorizeRecord(theirs.id, lease: lease), "and not shown")
    }
}
