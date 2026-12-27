//
//  Item280PurgeIdentityTests.swift
//  MalinoisTests
//
//  BACKLOG 280 (a security scan's finding 4; the owner, 2026-12-16: "Let's fix 4 now"): the iCloud clean-up knows each
//  old event by its meta record's name alone. A record whose eventID field named another event turned the clean-up onto
//  that event's full photos and clips, whatever that event's age, and the automatic clean-up then wrote its entry as for
//  its own deletions. Through the engine's automatic pass and the cloud's purge, iCloud's side stood in
//  (`retentionAccessForTesting`), its records read by the walk's own rule (`CloudExfiltrator.purgeWalkEvents`). Written
//  before the change, red at that commit against a compile-only stub that keeps the walk's rule as it stood; the tests
//  named as guards pass on both sides.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item280PurgeIdentityTests: XCTestCase {

    nonisolated private static let runKeys = ["com.malinois.cloudRetention.lastRun", "com.malinois.cloudRetention.lastAttempt"]
    nonisolated private static let settingsKey = "com.malinois.settings"

    private let thisPhone = UUID()

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem280Purge")
        Item265SealedStore.begin()   // the stored settings put back at the end
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.settingsKey)
        Self.runKeys.forEach { defaults.removeObject(forKey: $0) }
        DeviceIdentity.overrideForTesting = thisPhone   // no period reported on this iPhone yet
    }

    override func tearDown() {
        Self.runKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        DeviceIdentity.overrideForTesting = nil
        Item265SealedStore.end()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The automatic clean-up

    /// An old record `meta-v2-A` whose eventID field names B: nothing of B's or of A's is asked deleted, and the clean-up
    /// writes no entry. Red: B's full photos and clips asked deleted, and the entry written for them.
    func testARecordWhoseFieldNamesAnotherEventDeletesNothingAndWritesNoEntry() async throws {
        let (a, b) = (UUID(), UUID())
        let rig = makeRig(.months12)
        rig.icloud.v2 = [rig.icloud.old(a, field: b.uuidString)]
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertFalse(rig.icloud.cutoffs.isEmpty, "the pass walked the records")
        let asked = Set(rig.icloud.batches.joined().map(\.recordName))
        XCTAssertTrue(asked.isDisjoint(with: CloudExfiltrator.fullMediaRecordNames(for: b)), "nothing of B's: \(asked.count) asked")
        XCTAssertTrue(asked.isDisjoint(with: CloudExfiltrator.fullMediaRecordNames(for: a)), "nothing of A's")
        XCTAssertEqual(autoEntries(rig).count, 0, "no entry")
    }

    /// A record whose eventID field names its own event purges that event's old full photos and clips, and the entry
    /// counts it. A guard.
    func testARecordWhoseFieldMatchesItsNamePurgesItsOwnMedia() async throws {
        let a = UUID()
        let rig = makeRig(.months12)
        rig.icloud.v2 = [rig.icloud.old(a, field: a.uuidString)]
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(Set(rig.icloud.batches.joined().map(\.recordName)), Set(CloudExfiltrator.fullMediaRecordNames(for: a)))
        XCTAssertEqual(autoEntries(rig).first?.stateChange.flatMap(Event.iCloudMediaAutoPurged(kind:)),
                       Event.ICloudMediaPurged(months: 12, events: 1, failed: false))
    }

    /// A record with no eventID field is known by its name, as before. A guard.
    func testARecordWithNoFieldPurgesByItsName() async throws {
        let a = UUID()
        let rig = makeRig(.months12)
        rig.icloud.v2 = [rig.icloud.old(a, field: nil)]
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(Set(rig.icloud.batches.joined().map(\.recordName)), Set(CloudExfiltrator.fullMediaRecordNames(for: a)))
        XCTAssertEqual(autoEntries(rig).first?.stateChange.flatMap(Event.iCloudMediaAutoPurged(kind:))?.events, 1)
    }

    /// A changed record among honest ones, in both record types: theirs go as before, and the changed one is skipped,
    /// counted nowhere, the pass not failed. Red: B's asked deleted too, and four events counted.
    func testAChangedRecordAmongHonestOnesLeavesTheirPurgeAsItWas() async throws {
        let (a, b, c, d, e) = (UUID(), UUID(), UUID(), UUID(), UUID())
        let rig = makeRig(.months12)
        rig.icloud.v2 = [rig.icloud.old(a, field: a.uuidString), rig.icloud.old(c, field: b.uuidString),
                         rig.icloud.old(d, field: nil)]
        rig.icloud.v1 = [rig.icloud.old(e, field: e.uuidString, prefix: "meta-")]
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(Set(rig.icloud.batches.joined().map(\.recordName)),
                       Set([a, d, e].flatMap { CloudExfiltrator.fullMediaRecordNames(for: $0) }))
        XCTAssertEqual(autoEntries(rig).first?.stateChange.flatMap(Event.iCloudMediaAutoPurged(kind:)),
                       Event.ICloudMediaPurged(months: 12, events: 3, failed: false))
    }

    // MARK: - The owner's own clean-up (Free up iCloud space)

    /// The owner's purge with only the changed record past the period: nothing asked deleted, no event examined, and no
    /// failure. Red: B's asked deleted and one event examined.
    func testTheOwnersCleanUpSkipsAChangedRecord() async throws {
        let (a, b) = (UUID(), UUID())
        let rig = makeRig(.manual)
        rig.icloud.v2 = [rig.icloud.old(a, field: b.uuidString)]
        let result = await rig.cloud.purgeFullMedia(monthsOld: 1)
        XCTAssertTrue(rig.icloud.batches.isEmpty, "nothing asked deleted")
        XCTAssertEqual(result.eventsExamined, 0, "not counted")
        XCTAssertEqual(result.recordsDeleted, 0)
        XCTAssertEqual(result.eventsDeleted, 0)
        XCTAssertFalse(result.failed, "skipping it is no failure")
    }

    /// Free up iCloud space through the engine, as Settings calls it, with only a changed record past the period: both
    /// record types are walked, nothing is asked deleted, and the Event Log has no entry for it; an honest record the
    /// same way is deleted and gets the entry. gpt6.3-astra-p5.
    func testFreeUpICloudSpaceWalksBothTypesAndWritesNoEntryForAChangedRecord() async throws {
        let (a, b, c) = (UUID(), UUID(), UUID())
        let rig = makeRig(.manual)
        rig.icloud.v2 = [rig.icloud.old(a, field: b.uuidString)]
        let skipped = await rig.engine.freeUpICloudSpace(monthsOld: 1)
        XCTAssertEqual(rig.icloud.typesAsked, [CloudExfiltrator.metaRecordTypeV2, CloudExfiltrator.metaRecordType],
                       "both record types walked")
        XCTAssertTrue(rig.icloud.batches.isEmpty, "nothing asked deleted")
        XCTAssertEqual(skipped, CloudExfiltrator.CloudPurgeResult(eventsExamined: 0, recordsDeleted: 0, failed: false))
        XCTAssertTrue(manualEntries(rig).isEmpty, "no entry")
        rig.icloud.v2 = [rig.icloud.old(c, field: c.uuidString)]
        let honest = await rig.engine.freeUpICloudSpace(monthsOld: 1)
        XCTAssertEqual(honest.eventsDeleted, 1)
        XCTAssertEqual(manualEntries(rig).compactMap { $0.stateChange.flatMap(Event.iCloudMediaPurged(kind:)) },
                       [Event.ICloudMediaPurged(months: 1, events: 1, failed: false)], "the honest record's entry")
    }

    // MARK: - The walk's rule

    /// The walk knows each record's event by its name alone (`meta-v2-<uuid>`, `meta-<uuid>`): a field naming the same
    /// event, none, or text that names no event changes nothing; a field naming another event, or a name that is not a
    /// meta record's event, leaves the record out. Red: the field decided.
    func testTheWalkKnowsAnEventByItsRecordsNameAlone() {
        let (a, b) = (UUID(), UUID())
        let created = Date(timeIntervalSince1970: 1_000), cutoff = Date(timeIntervalSince1970: 2_000)
        let cases: [(name: String, field: String?, expected: [UUID], what: String)] = [
            ("meta-v2-" + a.uuidString, a.uuidString, [a], "v2, its own event"),
            ("meta-" + a.uuidString, a.uuidString, [a], "v1, its own event"),
            ("meta-v2-" + a.uuidString, a.uuidString.lowercased(), [a], "its own event, in lower case"),
            ("meta-v2-" + a.uuidString, nil, [a], "no field"),
            ("meta-v2-" + a.uuidString, "not an event", [a], "a field that names no event"),
            ("meta-v2-" + a.uuidString, b.uuidString, [], "v2, another event"),
            ("meta-" + a.uuidString, b.uuidString, [], "v1, another event"),
            ("photo-front-v2-" + a.uuidString, a.uuidString, [], "not a meta record's name"),
            ("meta-v2-not-an-event", b.uuidString, [], "a meta name that names no event")
        ]
        for item in cases {
            let walked = CloudExfiltrator.purgeWalkEvents(
                [.init(name: item.name, created: created, eventIDField: item.field)], cutoff: cutoff)
            XCTAssertEqual(walked.ids, item.expected, item.what)
            XCTAssertFalse(walked.reachedCutoff, item.what)
        }
    }

    /// The page's order and stops as before: a record with no creation time is skipped and the walk goes on; the first
    /// at or after the cutoff ends it, what follows unread. A guard.
    func testTheWalkSkipsARecordWithNoTimeAndStopsAtTheCutoff() {
        let (a, b, c) = (UUID(), UUID(), UUID())
        let cutoff = Date(timeIntervalSince1970: 2_000)
        let page: [CloudExfiltrator.PurgeWalkRecord] = [
            .init(name: "meta-v2-" + a.uuidString, created: nil, eventIDField: a.uuidString),
            .init(name: "meta-v2-" + b.uuidString, created: Date(timeIntervalSince1970: 1_000), eventIDField: nil),
            .init(name: "meta-v2-" + c.uuidString, created: cutoff, eventIDField: nil),
            .init(name: "meta-v2-" + a.uuidString, created: Date(timeIntervalSince1970: 1_500), eventIDField: nil)
        ]
        let walked = CloudExfiltrator.purgeWalkEvents(page, cutoff: cutoff)
        XCTAssertEqual(walked.ids, [b])
        XCTAssertTrue(walked.reachedCutoff)
    }

    /// A record the walk skips, for a name that names no event or a field naming another, between two valid records:
    /// both valid events come through, the walk going on past it. gpt6.3-astra-p3.
    func testARecordTheWalkSkipsLeavesTheRecordsOnEitherSideThrough() {
        let (a, b, c, d) = (UUID(), UUID(), UUID(), UUID())
        let created = Date(timeIntervalSince1970: 1_000), cutoff = Date(timeIntervalSince1970: 2_000)
        for (skipped, what) in [(CloudExfiltrator.PurgeWalkRecord(name: "not-a-meta-record", created: created, eventIDField: nil),
                                 "a name that names no event"),
                                (CloudExfiltrator.PurgeWalkRecord(name: "meta-v2-" + c.uuidString, created: created,
                                                                  eventIDField: d.uuidString), "a field naming another event")] {
            let page: [CloudExfiltrator.PurgeWalkRecord] = [
                .init(name: "meta-v2-" + a.uuidString, created: created, eventIDField: nil), skipped,
                .init(name: "meta-v2-" + b.uuidString, created: created, eventIDField: b.uuidString)
            ]
            let walked = CloudExfiltrator.purgeWalkEvents(page, cutoff: cutoff)
            XCTAssertEqual(walked.ids, [a, b], what)
            XCTAssertFalse(walked.reachedCutoff, what)
        }
    }

    /// A record changed after it was made, its creation before the cutoff and its last change after: the walk takes
    /// its age from its creation, so its event goes. gpt6.3-astra-p2.
    func testTheWalkTakesARecordsAgeFromItsCreationNotItsLastChange() {
        let a = UUID()
        let made = Date(timeIntervalSince1970: 1_000), cutoff = Date(timeIntervalSince1970: 2_000)
        let edited = DatedRecord(name: "meta-v2-" + a.uuidString, created: made, modified: Date(timeIntervalSince1970: 3_000))
        let read = CloudExfiltrator.purgeWalkRecord(of: edited)
        XCTAssertEqual(read.created, made, "its creation, not its last change")
        XCTAssertEqual(CloudExfiltrator.purgeWalkEvents([read], cutoff: cutoff).ids, [a])
    }

    /// The walk reads a record's name from its ID and its eventID from the encrypted field, or a plain one, as the
    /// decoders do; a field that is not text reads as none. A guard.
    func testTheWalkReadsARecordsNameAndItsEventField() {
        let a = UUID()
        let encrypted = CKRecord(recordType: CloudExfiltrator.metaRecordTypeV2,
                                 recordID: CKRecord.ID(recordName: "meta-v2-" + a.uuidString))
        encrypted.encryptedValues["eventID"] = a.uuidString as CKRecordValue
        XCTAssertEqual(CloudExfiltrator.purgeWalkRecord(of: encrypted),
                       CloudExfiltrator.PurgeWalkRecord(name: "meta-v2-" + a.uuidString, created: nil,
                                                        eventIDField: a.uuidString))
        let plain = CKRecord(recordType: CloudExfiltrator.metaRecordType, recordID: CKRecord.ID(recordName: "meta-" + a.uuidString))
        plain["eventID"] = "plain" as CKRecordValue
        XCTAssertEqual(CloudExfiltrator.purgeWalkRecord(of: plain).eventIDField, "plain")
        let number = CKRecord(recordType: CloudExfiltrator.metaRecordTypeV2,
                              recordID: CKRecord.ID(recordName: "meta-v2-" + a.uuidString))
        number.encryptedValues["eventID"] = 7 as CKRecordValue
        XCTAssertNil(CloudExfiltrator.purgeWalkRecord(of: number).eventIDField)
    }

    // MARK: - The walk itself, over iCloud's answers (BACKLOG 284)

    /// The owner's purge through the real walk, iCloud's query pages answered as CloudKit answers them, in each record
    /// type: an old record `meta-v2-A` whose eventID field names B is skipped, nothing of A's or B's asked deleted and A
    /// not counted, and an honest old record beside it, C, is purged; the same in the legacy type, `meta-D` naming E
    /// skipped and `meta-F` purged. A guard: the tests above stand iCloud in with the walk's rule applied by the
    /// stand-in, so they cannot fail if the walk stops applying `purgeWalkEvents`; this test does, and it fails too if
    /// either type's results are dropped. G is honest and of yesterday: whatever period the owner chose, its photos and clips stay
    /// (BACKLOG 290, the audit's 189).
    func testTheRealWalkSkipsARecordWhoseFieldNamesAnotherEvent() async throws {
        let (a, b, c) = (UUID(), UUID(), UUID())
        let (d, e, f) = (UUID(), UUID(), UUID())
        let g = UUID()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let enrollment = CloudEnrollment(file: root.appendingPathComponent("grant-284/state.json"), authenticate: { _ in true })
        let granted = await enrollment.enroll(account: "owner", resolve: { "owner" })
        XCTAssertTrue(granted, "a control: verified for the account")
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .available
        cloud.accountIdentityForTesting = { "owner" }
        let leased = await cloud.acquireCloudLease()
        let lease = try XCTUnwrap(leased, "a control: a lease for the account")
        let icloud = ICloud()
        let made = icloud.server.addingTimeInterval(-800 * 86_400)
        func old(_ event: UUID, field: UUID) -> CKRecord {
            let record = DatedRecord(name: "meta-v2-" + event.uuidString, created: made, modified: made)
            record.encryptedValues["eventID"] = field.uuidString as CKRecordValue
            return record
        }
        func legacy(_ event: UUID, field: UUID) -> CKRecord {   // a 1.x record: its fields in the clear
            let record = DatedRecord(name: "meta-" + event.uuidString, created: made, modified: made,
                                     type: CloudExfiltrator.metaRecordType)
            record["eventID"] = field.uuidString as CKRecordValue
            return record
        }
        let yesterday = icloud.server.addingTimeInterval(-86_400)
        let recent = DatedRecord(name: "meta-v2-" + g.uuidString, created: yesterday, modified: yesterday)
        recent.encryptedValues["eventID"] = g.uuidString as CKRecordValue
        let pages: [String: [CKRecord]] = [CloudExfiltrator.metaRecordTypeV2: [old(a, field: b), old(c, field: c), recent],
                                           CloudExfiltrator.metaRecordType: [legacy(d, field: e), legacy(f, field: f)]]
        cloud.readSubmitForTesting = { operation in
            guard let query = operation as? CKQueryOperation else { return }
            let type = query.query?.recordType ?? "a later page"
            icloud.typesAsked.append(type)
            for record in pages[type] ?? [] {
                query.recordMatchedBlock?(record.recordID, .success(record))
            }
            query.queryResultBlock?(.success(nil))
        }
        cloud.retentionAccessForTesting = CloudExfiltrator.RetentionAccess(
            serverDate: { _ in icloud.server },
            mediaEvents: { [weak cloud] cutoff, type in
                guard let cloud else { return ([], false) }
                return await cloud.eventIDsOfMetaRecordsForTesting(olderThan: cutoff, type: type, lease: lease)
            },
            beatRecords: { _, _ in [:] },
            delete: { ids in
                icloud.batches.append(ids)
                return .deletedAll(ids)
            })
        let result = await cloud.purgeFullMedia(monthsOld: 1)
        XCTAssertEqual(icloud.typesAsked, [CloudExfiltrator.metaRecordTypeV2, CloudExfiltrator.metaRecordType],
                       "a control: both record types walked by query")
        XCTAssertEqual(Set(icloud.batches.joined().map(\.recordName)),
                       Set([c, f].flatMap { CloudExfiltrator.fullMediaRecordNames(for: $0) }),
                       "C's and F's alone: nothing of A's, B's, D's or E's, nor of yesterday's G's")
        XCTAssertEqual(result.eventsExamined, 2, "A's, D's and G's records not counted")
        XCTAssertFalse(result.failed, "skipping it is no failure")
    }

    /// The clean-up goes by iCloud's own clock, which it reads from the newest record there. iCloud gives no date, and nothing is deleted:
    /// by the iPhone's clock, set ahead by whoever holds the PIN, every photo and clip in iCloud would be old enough. Then iCloud gives
    /// one, and the old event's go (BACKLOG 290, the audit's 188).
    func testACleanUpWithNoDateFromICloudDeletesNothing() async throws {
        let cloud = CloudExfiltrator(enrollment: try await Item265Rig.verifiedEnrollment())
        cloud.accountStatusForTesting = .available
        cloud.accountIdentityForTesting = { "account-a" }
        let leased = await cloud.acquireCloudLease()
        let lease = try XCTUnwrap(leased, "a control: a lease for the account")
        let icloud = ICloud(), event = UUID()
        let made = icloud.server.addingTimeInterval(-800 * 86_400)
        let old = DatedRecord(name: "meta-v2-" + event.uuidString, created: made, modified: made)
        let newest = DatedRecord(name: "state-v2-" + UUID().uuidString, created: icloud.server, modified: icloud.server,
                                 type: CloudExfiltrator.stateRecordTypeV2)
        let records = [CloudExfiltrator.metaRecordTypeV2: old, CloudExfiltrator.stateRecordTypeV2: newest]
        let givesADate = TestFlag()
        cloud.readSubmitForTesting = { operation in
            guard let query = operation as? CKQueryOperation else { return }
            if query.resultsLimit == 1, !givesADate.value {   // the newest record alone: the question for the date
                query.queryResultBlock?(.failure(CKError(.networkFailure)))
                return
            }
            if let record = query.query.flatMap({ records[$0.recordType] }) { query.recordMatchedBlock?(record.recordID, .success(record)) }
            query.queryResultBlock?(.success(nil))
        }
        cloud.retentionAccessForTesting = CloudExfiltrator.RetentionAccess(
            serverDate: { [weak cloud] type in await cloud?.newestServerCreationDateForTesting(type: type, lease: lease) },
            mediaEvents: { [weak cloud] cutoff, type in
                guard let cloud else { return ([], false) }
                return await cloud.eventIDsOfMetaRecordsForTesting(olderThan: cutoff, type: type, lease: lease)
            },
            beatRecords: { _, _ in [:] },
            delete: { ids in
                icloud.batches.append(ids)
                return .deletedAll(ids)
            })
        let undated = await cloud.purgeFullMedia(monthsOld: 1)
        XCTAssertTrue(icloud.batches.isEmpty, "nothing is asked deleted without iCloud's date")
        XCTAssertTrue(undated.failed, "and the clean-up says that it failed")
        givesADate.value = true
        let dated = await cloud.purgeFullMedia(monthsOld: 1)
        XCTAssertFalse(dated.failed)
        XCTAssertEqual(Set(icloud.batches.joined().map(\.recordName)), Set(CloudExfiltrator.fullMediaRecordNames(for: event)),
                       "by iCloud's date the old event's go")
    }

    // MARK: - A date far ahead

    /// A record made a month ago on a phone whose clock was wrong says that it is from ten days later. It counts as a day after iCloud got
    /// it, at every read. Held to a day from now instead, it would keep its false date or stand above today's events each time, and in a
    /// full log push this iPhone's own out (BACKLOG 290, the audit's 181).
    func testARecordDatedFarAheadIsHeldToADayAfterItReachedICloud() {
        let made = Date().addingTimeInterval(-30 * 86_400), claimed = made.addingTimeInterval(10 * 86_400)
        let incident = DatedRecord(name: "meta-v2-" + UUID().uuidString, created: made, modified: made)
        let entry = DatedRecord(name: "state-v2-" + UUID().uuidString, created: made, modified: made, type: CloudExfiltrator.stateRecordTypeV2)
        entry.encryptedValues["kind"] = "armed" as CKRecordValue
        for record in [incident, entry] {
            record.encryptedValues["eventID"] = UUID().uuidString as CKRecordValue
            record.encryptedValues["startDate"] = claimed as CKRecordValue
        }
        let held = made.addingTimeInterval(86_400)
        XCTAssertEqual(CloudExfiltrator.event(from: incident)?.startDate, held, "an incident")
        XCTAssertEqual(CloudExfiltrator.stateEvent(from: entry)?.startDate, held, "a status entry")
    }

    // MARK: - Helpers

    /// iCloud's side: each meta type's records, oldest first, read by the walk's own rule; each cutoff asked for; each
    /// batch sent, all answered deleted.
    @MainActor
    private final class ICloud {
        let server = Date()
        var v2: [CloudExfiltrator.PurgeWalkRecord] = []
        var v1: [CloudExfiltrator.PurgeWalkRecord] = []
        var cutoffs: [Date] = []
        /// The record types each pass walked, in order.
        var typesAsked: [String] = []
        var batches: [[CKRecord.ID]] = []

        /// A meta record of `event`, made long before any period's cutoff.
        func old(_ event: UUID, field: String?, prefix: String = "meta-v2-") -> CloudExfiltrator.PurgeWalkRecord {
            CloudExfiltrator.PurgeWalkRecord(name: prefix + event.uuidString, created: server.addingTimeInterval(-800 * 86_400),
                                             eventIDField: field)
        }
    }

    private struct Rig {
        let cloud: CloudExfiltrator
        let store: EventStore
        let engine: MonitoringEngine
        let icloud: ICloud
    }

    /// An engine on Pro, its settings at `retention` as the owner left them (the launch records them as its baseline),
    /// iCloud's side stood in.
    private func makeRig(_ retention: CloudRetention) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.cloudRetention = retention
        let cloud = CloudExfiltrator()
        cloud.accountIdentityForTesting = { nil }   // no account: the trail's trim finds no lease at once
        let icloud = ICloud()
        cloud.retentionAccessForTesting = CloudExfiltrator.RetentionAccess(
            serverDate: { _ in icloud.server },
            mediaEvents: { cutoff, type in
                icloud.cutoffs.append(cutoff)
                icloud.typesAsked.append(type)
                let records = type == CloudExfiltrator.metaRecordTypeV2 ? icloud.v2 : icloud.v1
                return (CloudExfiltrator.purgeWalkEvents(records, cutoff: cutoff).ids, true)
            },
            beatRecords: { _, _ in [:] },
            delete: { ids in
                icloud.batches.append(ids)
                return .deletedAll(ids)
            })
        let log = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: log, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming))
        addTeardownBlock { @MainActor in log.drainIOForTesting() }
        return Rig(cloud: cloud, store: log, engine: engine, icloud: icloud)
    }

    /// The automatic clean-up's entries.
    private func autoEntries(_ rig: Rig) -> [Event] {
        rig.store.events.filter { $0.stateChange?.hasPrefix("iCloudMediaAutoPurged.") == true }
    }

    /// Free up iCloud space's entries.
    private func manualEntries(_ rig: Rig) -> [Event] {
        rig.store.events.filter { $0.stateChange?.hasPrefix("iCloudMediaPurged.") == true }
    }

    /// A meta record whose server times the test sets: CloudKit sets them only on a record it has saved. As
    /// gpt6.3-astra did in its look; iOS's runtime warns that CKRecord is not meant to be subclassed.
    private final class DatedRecord: CKRecord, @unchecked Sendable {
        private var made: Date?
        private var changed: Date?

        convenience init(name: String, created: Date?, modified: Date?, type: String = CloudExfiltrator.metaRecordTypeV2) {
            self.init(recordType: type, recordID: CKRecord.ID(recordName: name))
            made = created
            changed = modified
        }

        override var creationDate: Date? { made }
        override var modificationDate: Date? { changed }
    }
}
