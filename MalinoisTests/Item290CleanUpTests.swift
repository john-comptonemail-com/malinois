//
//  Item290CleanUpTests.swift
//  MalinoisTests
//
//  1.18, row 11: "Free up iCloud space…" deletes full photos and clips for good, and its entry came only when all of it was done. Whoever has the PIN could
//  start it, close Malinois, and leave nothing in the Event Log. It is noted before the first deletion now, and a start writes the entry that is owed (ADR
//  0136). And the button is always there, the count counts only what was in iCloud, and the daily clean-up looks through old photos once a week
//  where nothing was there.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290CleanUpTests: XCTestCase {

    private typealias Rig = Item265Rig
    nonisolated private static let runKeys = ["lastRun", "lastAttempt", "lastFailure"].map { "com.malinois.cloudRetention." + $0 }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290CleanUp")
        Self.runKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() {
        Self.runKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// iCloud's side of a clean-up.
    @MainActor private final class ICloud {
        /// The old events, two photos of each in iCloud unless `has` says otherwise.
        var old: [UUID] = (0..<30).map { _ in UUID() }   // two portions
        var looks = 0
        var batches: [[CKRecord.ID]] = []
        var note: Any?
        var lookGate: Item265Gate?, batchGate: Item265Gate?
        var answer: ([CKRecord.ID]) -> CloudExfiltrator.RetentionAccess.DeleteAnswer = { .deletedAll($0) }

        var access: CloudExfiltrator.RetentionAccess {
            CloudExfiltrator.RetentionAccess(
                serverDate: { type in type == CloudExfiltrator.stateRecordTypeV2 ? Date() : nil },
                mediaEvents: { _, type in
                    guard type == CloudExfiltrator.metaRecordTypeV2 else { return ([], true) }
                    self.looks += 1
                    await self.lookGate?.wait()
                    return (self.old, true)
                },
                beatRecords: { _, _ in [:] },
                delete: { ids in
                    self.batches.append(ids)
                    self.note = UserDefaults.standard.dictionary(forKey: "com.malinois.retention.cleanUpOwed")
                    await self.batchGate?.wait()
                    return self.answer(ids)
                })
        }
    }

    private func phone(_ icloud: ICloud, store: EventStore? = nil, enrollment: CloudEnrollment? = nil,
                       _ configure: (AppSettings) -> Void = { _ in }) async throws -> Item265Phone {
        let phone = try await Rig.phone(enrollment: enrollment, store: store, configure: configure)
        phone.cloud.retentionAccessForTesting = icloud.access
        await Rig.launchReadIsOver(phone)
        return phone
    }

    /// Malinois opened again on what `phone` left on the storage.
    private func openedAgain(_ phone: Item265Phone, enrollment: CloudEnrollment? = nil) async throws -> Item265Phone {
        phone.store.drainIOForTesting()
        return try await self.phone(ICloud(), store: EventStore(), enrollment: enrollment ?? phone.enrollment)
    }

    private func entries(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.stateChange?.hasPrefix("iCloudMediaPurge") == true }
    }

    // MARK: - Cut off

    /// Somebody with the PIN starts the clean-up and closes Malinois after the first photos have gone. The next start says so, once, at the time of the
    /// clean-up. Red: nothing did.
    func testACleanUpThatWasCutOffIsToldAtTheNextStart() async throws {
        let icloud = ICloud(), gate = Item265Gate()
        icloud.batchGate = gate
        defer { gate.open() }
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("[]".utf8).write(to: folder.appendingPathComponent("events.json"))
        let first = try await phone(icloud)
        XCTAssertTrue(first.store.hasReadTheLog, "a log that was read, as on any start but the first - a control")
        let before = Date()
        let cleaning = Task { await first.engine.freeUpICloudSpace(monthsOld: 6) }
        defer { cleaning.cancel() }
        let underWay = await Rig.waitUntil(timeout: 5) { gate.waiting }
        XCTAssertTrue(underWay, "photos are going - a control")
        let sentBy = Date()
        // Meanwhile they look at Control Centre: the return tidies the notes of whose iCloud each record belongs to, and this entry has no record yet.
        first.store.holdLinesForTheSigner([])
        first.engine.handleScenePhase(true)
        try await Task.sleep(for: .seconds(1))

        let second = try await openedAgain(first)
        let entry = try XCTUnwrap(entries(second).first, "the next start writes it")
        XCTAssertEqual(entry.stateChange, "iCloudMediaPurgeStopped.6")
        XCTAssertEqual(entry.sensorSummary, "Malinois was stopped while deleting full photos and clips older than 6 months from iCloud: some may be gone")
        XCTAssertTrue(entry.startDate >= before && entry.startDate <= sentBy, "at the time of the clean-up: \(entry.startDate)")
        XCTAssertEqual(entry.armedSession, Event.noArmedSession, "of no armed session")
        XCTAssertTrue(second.enrollment.isBound(entry, to: "account-a"), "it goes to the account of that time")

        let third = try await openedAgain(second)
        XCTAssertEqual(entries(third).map(\.id), [entry.id], "once")
    }

    /// Meanwhile somebody has verified another iCloud account: the entry stays on this iPhone and doesn't go there. Red: there was none.
    func testTheEntryDoesNotGoToAnAccountVerifiedSince() async throws {
        let icloud = ICloud(), gate = Item265Gate()
        icloud.batchGate = gate
        defer { gate.open() }
        let first = try await phone(icloud)
        let cleaning = Task { await first.engine.freeUpICloudSpace(monthsOld: 1) }
        defer { cleaning.cancel() }
        let underWay = await Rig.waitUntil(timeout: 5) { gate.waiting }
        XCTAssertTrue(underWay, "photos are going - a control")
        let verified = await first.enrollment.enroll(account: "account-b", resolve: { "account-b" })
        XCTAssertTrue(verified, "another account is verified - a control")
        let second = try await openedAgain(first)
        let entry = try XCTUnwrap(entries(second).first, "the next start writes it")
        XCTAssertFalse(second.enrollment.isBound(entry, to: "account-b"), "not to the new account")
        XCTAssertTrue(second.enrollment.isBound(entry, to: "account-a"), "to the one of that time alone")
    }

    /// Closed while Malinois still looked for old events: nothing was deleted, and nothing is said. It holds before and after.
    func testStoppedBeforeTheFirstDeletionNothingIsSaid() async throws {
        let icloud = ICloud(), gate = Item265Gate()
        icloud.lookGate = gate
        defer { gate.open() }
        let first = try await phone(icloud)
        let cleaning = Task { await first.engine.freeUpICloudSpace(monthsOld: 6) }
        defer { cleaning.cancel() }
        let looking = await Rig.waitUntil(timeout: 5) { gate.waiting }
        XCTAssertTrue(looking, "it looks for old events - a control")
        let second = try await openedAgain(first)
        XCTAssertEqual(entries(second), [])
        XCTAssertEqual(icloud.batches, [], "nothing was deleted - a control")
        gate.open()
        _ = await cleaning.value   // or its note comes in the next test's time
    }

    /// Closed after the entry was written and before the note had gone: the next start finds the entry, writes no second one, and the note goes.
    func testStoppedAfterTheEntryItIsNotWrittenTwice() async throws {
        let icloud = ICloud()
        let first = try await phone(icloud)
        let result = await first.engine.freeUpICloudSpace(monthsOld: 6)
        XCTAssertEqual(result.eventsDeleted, 30, "a control")
        let there = await Rig.waitUntil(timeout: 5) { CleanUpOwed.noted == nil }
        XCTAssertTrue(there, "the note goes once the entry is on the storage")
        let sent = await Rig.waitUntil(timeout: 5) { self.entries(first).first?.cloudSyncState == .synced }
        XCTAssertTrue(sent, "and the entry is in iCloud - a control")
        UserDefaults.standard.set(try XCTUnwrap(icloud.note, "it was noted before the first deletion"), forKey: CleanUpOwed.key)
        let second = try await openedAgain(first)
        XCTAssertEqual(entries(second).map(\.stateChange), ["iCloudMediaPurged.6.30.0"], "the finished entry, alone")
        let gone = await Rig.waitUntil(timeout: 5) { CleanUpOwed.noted == nil }
        XCTAssertTrue(gone, "and the note goes")
        XCTAssertEqual(second.saves.attempted("state-v2-"), [], "and nothing is sent again for it")
    }

    /// The note came with a backup onto another iPhone: nothing is said there of what the first one did.
    func testANoteFromAnotherIPhoneIsNotThisOnes() async throws {
        CleanUpOwed(id: UUID(), months: 3, at: Date(), device: UUID(), staysOnThisPhone: false).note()
        let phone = try await phone(ICloud())
        XCTAssertEqual(entries(phone), [])
        XCTAssertNil(CleanUpOwed.noted, "and it goes")
    }

    /// At the next start the Keychain can't say which iPhone this is. The note waits, and the start after that writes the entry. Red: it was taken for
    /// another iPhone's and thrown away, and nothing ever told of the clean-up.
    func testANoteWaitsWhileThisIPhoneCannotBeTold() async throws {
        let icloud = ICloud(), gate = Item265Gate()
        icloud.batchGate = gate
        defer { gate.open() }
        let mine = UUID()
        DeviceIdentity.overrideForTesting = mine
        defer { DeviceIdentity.overrideForTesting = nil; DeviceIdentity.cannotBeReadForTesting = false }
        let first = try await phone(icloud)
        let cleaning = Task { await first.engine.freeUpICloudSpace(monthsOld: 6) }
        defer { cleaning.cancel() }
        let underWay = await Rig.waitUntil(timeout: 5) { gate.waiting }
        XCTAssertTrue(underWay, "photos are going - a control")
        DeviceIdentity.cannotBeReadForTesting = true
        let second = try await openedAgain(first)
        XCTAssertEqual(entries(second), [], "nothing yet")
        XCTAssertNotNil(CleanUpOwed.noted, "the note waits")
        DeviceIdentity.cannotBeReadForTesting = false
        let third = try await openedAgain(second)
        XCTAssertEqual(entries(third).map(\.stateChange), ["iCloudMediaPurgeStopped.6"], "the start after it writes the entry")
    }

    // MARK: - Not confirmed, and nothing there

    /// The connection breaks after photos were sent for deletion, and iCloud confirms none: some may be gone, and the Event Log says so. Where it confirmed a
    /// part, the entry with the count stands alone. Red: no entry of the first.
    func testACleanUpThatICloudNeverConfirmedHasAnEntry() async throws {
        let icloud = ICloud()
        icloud.answer = { _ in .init(absent: 0, failed: true, deleted: []) }
        let phone = try await phone(icloud)
        _ = await phone.engine.freeUpICloudSpace(monthsOld: 1)
        XCTAssertEqual(entries(phone).map(\.stateChange), ["iCloudMediaPurgeUnconfirmed.1"])
        XCTAssertEqual(entries(phone).first?.sensorSummary,
                       "iCloud didn't confirm deleting full photos and clips older than 1 month: some may be gone")
        icloud.answer = { [first = icloud.old[0]] ids in
            let mine = Set(ids.filter { $0.recordName.contains(first.uuidString) })
            return .init(absent: mine.count, failed: true, deleted: mine)
        }
        _ = await phone.engine.freeUpICloudSpace(monthsOld: 1)
        XCTAssertEqual(entries(phone).compactMap(\.stateChange).sorted(), ["iCloudMediaPurgeUnconfirmed.1", "iCloudMediaPurged.1.1.1"])
    }

    /// Only files that iCloud has are asked to go, so one that never was there counts for none. With none there, nothing is deleted, noted or written, and
    /// Settings says that nothing was. Where iCloud can't say what it has, nothing is deleted, and Settings says that part of it failed.
    func testOnlyWhatIsInICloudIsDeletedAndCounted() async throws {
        let icloud = ICloud()
        let phone = try await phone(icloud)
        let there = Set(icloud.old.prefix(4).map { CKRecord.ID(recordName: "photo-rear-v2-" + $0.uuidString) })
        func clean(_ present: @escaping @MainActor @Sendable ([CKRecord.ID]) async -> Set<CKRecord.ID>?) async -> CloudExfiltrator.CloudPurgeResult {
            var access = icloud.access
            access.present = present
            phone.cloud.retentionAccessForTesting = access
            return await phone.engine.freeUpICloudSpace(monthsOld: 6)
        }
        let some = await clean { there.intersection($0) }
        XCTAssertEqual(Set(icloud.batches.flatMap { $0 }), there, "the four that are there")
        XCTAssertEqual(some.eventsDeleted, 4)
        icloud.batches = []
        let none = await clean { _ in [] }
        XCTAssertEqual(icloud.batches, [], "none is there: nothing is sent")
        XCTAssertEqual(SettingsChanges.purgeNote(none), SettingsChanges.nothingDeleted)
        let unknown = await clean { _ in nil }
        XCTAssertEqual(icloud.batches, [], "iCloud can't say: nothing is sent")
        XCTAssertTrue(unknown.failed)
        XCTAssertEqual(entries(phone).map(\.stateChange), ["iCloudMediaPurged.6.4.0"], "one entry, of the four")
        let nothingOwed = await Rig.waitUntil(timeout: 5) { CleanUpOwed.noted == nil }   // it goes once the entry is on the storage
        XCTAssertTrue(nothingOwed, "and nothing is owed")
    }

    /// The clean-up's own question to iCloud, as the app makes it: which of the files are there. One that iCloud doesn't have is left out, and an answer
    /// that is lacking for one of them is none.
    func testTheCleanUpAsksICloudWhichFilesAreThere() async throws {
        let phone = try await phone(ICloud())
        let ids = ["photo-rear-v2-1", "photo-rear-v2-2", "video-rear-v2-3"].map { CKRecord.ID(recordName: $0) }
        var asked: [[String]] = []
        func there(_ third: Result<Void, any Error>) async throws -> Set<CKRecord.ID>? {
            phone.cloud.presenceFetchForTesting = { names in
                asked.append(names)
                return [(names[0], .success(())), (names[1], .failure(CKError(.unknownItem))), (names[2], third)]
            }
            let taken = await phone.cloud.acquireCloudLease()
            return await phone.cloud.recordsThere(ids, lease: try XCTUnwrap(taken))
        }
        let whole = try await there(.success(()))
        XCTAssertEqual(whole, [ids[0], ids[2]], "the two that are there")
        let lacking = try await there(.failure(CKError(.networkFailure)))
        XCTAssertNil(lacking, "one without an answer: nothing is known")
        XCTAssertEqual(asked, [ids.map(\.recordName), ids.map(\.recordName)], "all three, each time")
    }

    /// And the app's clean-up asks that question. It has to name one (`RetentionAccess.present` has no default), and no test can run it with iCloud's own
    /// side: the Simulator has no container. So its line is read.
    func testTheAppsCleanUpMakesThatQuestion() throws {
        try skipWithoutTheRepository()
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Malinois/Services/CloudExfiltrator.swift")
        XCTAssertTrue(try String(contentsOf: app, encoding: .utf8).contains("present: { await self.recordsThere($0, lease: lease) })"))
    }

    // MARK: - In Settings

    /// The button is there whatever the picker says, and greyed without verified iCloud access. Red: only with "Manual only", and not greyed.
    func testTheButtonIsAlwaysThereAndGreyedWithoutAccess() async throws {
        for retention in CloudRetention.allCases {
            let phone = try await phone(ICloud()) { $0.cloudRetention = retention }
            CloudEnrollment.sharedForTesting = phone.enrollment   // Settings reads the shared one
            let settings = try SettingsVisits(phone)
            defer { settings.end() }
            let open = try await settings.open()
            let ready = await Rig.waitUntil(timeout: 5) { open.shown.contains(SettingsView.freeUpReport(available: true)) }
            XCTAssertTrue(ready, "\(retention): \(open.shown)")
        }
        let unverified = CloudEnrollment(file: try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("none/state.json"),
                                         authenticate: { _ in true })
        let phone = try await phone(ICloud(), enrollment: unverified) { $0.cloudRetention = .manual }
        CloudEnrollment.sharedForTesting = unverified
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        let greyed = await Rig.waitUntil(timeout: 5) { open.shown.contains(SettingsView.freeUpReport(available: false)) }
        XCTAssertTrue(greyed, "no verified access: \(open.shown)")
    }

    /// What the question before the clean-up says. Red: that it covers the other devices' photos too was not said.
    func testTheQuestionSaysWhatItCovers() {
        XCTAssertTrue(SettingsView.purgeMessage.hasPrefix("Event facts, thumbnails, and arm/disarm records are kept. "
            + "This covers the photos and clips of all your devices. Events newer than 30 days are protected."), SettingsView.purgeMessage)
    }

    // MARK: - The daily look

    /// The automatic clean-up found nothing to delete: the next day it doesn't go through all old events again. Another period looks at once. Red: every day.
    func testWhereNothingWasThereTheNextLookIsNotTheNextDay() async throws {
        let icloud = ICloud()
        icloud.old = []
        let phone = try await phone(icloud) { $0.cloudRetention = .months6 }
        phone.engine.recordProtectionChanges()
        func nextDay() async {
            Self.runKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
            await phone.engine.enforceCloudRetentionIfDue()
        }
        icloud.looks = 0
        await nextDay()
        XCTAssertEqual(icloud.looks, 1, "a control: the first look")
        await nextDay()
        XCTAssertEqual(icloud.looks, 1, "nothing was there: not again")
        phone.settings.cloudRetention = .months3
        phone.engine.recordProtectionChanges()
        await nextDay()
        XCTAssertEqual(icloud.looks, 2, "another period: at once")
    }

    /// How long that holds: a week less the hours by which a daily pass may come early, for the same period, and not where the clock was set back. After a
    /// pass that deleted something, or failed, the next one looks again.
    func testHowLongNothingWasThereHolds() async throws {
        let key = MonitoringCloudCoordinator.nothingWasThereKey, now = Date()
        func holds(_ hours: Double, for months: Int = 6) -> Bool {
            UserDefaults.standard.set(["months": 6, "at": now.addingTimeInterval(-hours * 3600)] as [String: Any], forKey: key)
            return MonitoringCloudCoordinator.nothingWasThere(for: months, now: now)
        }
        XCTAssertEqual([holds(1), holds(163), holds(165), holds(-1), holds(1, for: 3)], [true, true, false, false, false])
        for failed in [false, true] {
            let icloud = ICloud()
            icloud.answer = { failed ? .init(absent: 0, failed: true, deleted: []) : .deletedAll($0) }
            let phone = try await phone(icloud) { $0.cloudRetention = .months6 }
            phone.engine.recordProtectionChanges()
            _ = holds(200)
            Self.runKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
            await phone.engine.enforceCloudRetentionIfDue()
            XCTAssertFalse(icloud.batches.isEmpty, "failed \(failed): it looked and sent - a control")
            XCTAssertNil(UserDefaults.standard.object(forKey: key), "failed \(failed): the next one looks again")
        }
    }
}
