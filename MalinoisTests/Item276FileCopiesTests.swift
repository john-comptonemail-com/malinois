//
//  Item276FileCopiesTests.swift
//  MalinoisTests
//
//  BACKLOG item 276, 1.16's feature 2, as the owner ruled it (route (b), 2026-12-14: "yes to both, as you recommend";
//  docs/design/files-no-other-copy.md): the parts that need no "has another copy" order. On a full log another device's
//  sustained-activity copies go before its other copies (mythos-10), and this phone's own record past its armed
//  session's allowance that still has a photo goes with the records waiting to upload, not with the synced ones
//  (Q4 (a)). Such a record reads "Record synced" in grey on both screens and both devices, and the allowance's entry is
//  written only while new events go to the verified account (mythos-23). "Free up iCloud space" counts the events of
//  which iCloud deleted a file, in its entry and in Settings, with the approved words when part failed (mythos-25,
//  f2d12). The size limit counts a slow Vision trip's still and never removes it (Q1 (a)). A removal whose iCloud check
//  is owed says so, in the approved words (Q4 (b)), until a download brings the capture back (f2d14, f2f7). Written
//  before the fix, red at that commit (against compile-only stubs that do as before); the tests named as guards pass on
//  both sides. The end look's round (gpt6.3-astra at d380c16) added, red first: a clean-up batch whose time ran out
//  counts what iCloud answered deleted (f2e1), and the line's end at a download; and a test for each of gpt6.3-astra's
//  four mutations that survived. Its follow-up look's round (348c9d4; the owner's "a") added guards for that look's
//  four mutations (f2g3, f2g4) and for the allowance entry across an account's switch and return. Build 96 (BACKLOG
//  286's neon-1) added, red first: a capture a download brought back is not marked lost when iCloud's check then finds
//  none of its files.
//

import CloudKit
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item276FileCopiesTests: XCTestCase {
    private static let recordSynced = "Record synced"
    private static let copyNotKnown = "The storage cap removed the local full capture. It isn't known whether iCloud has a copy."
    private static let lossLine = "The storage cap removed the local full capture. No copy is available in iCloud."
    private static let download = "Download full evidence from iCloud"
    private static let partialPurge =
        "Deleted full media from 1 event(s). Some records couldn't be deleted - check iCloud and try again."
    private static let failedPurge = "Some records couldn't be deleted - check iCloud and try again."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276FileCopies")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - mythos-10: another device's sustained-activity copies first

    /// Mythos's case: a receiving phone with 100 records of its own, the first 15 copies of another phone's handling and
    /// then 400 sustained-activity copies of it, a 500-incident budget: 15 must go. The 15 oldest sustained-activity
    /// copies go, and the handling's first copies stay. Red: the first copies, the oldest, went.
    func testAnotherDevicesSustainedActivityCopiesGoBeforeItsOtherCopies() {
        let first = (0..<15).map { _ in UUID() }      // oldest
        let floods = (0..<400).map { _ in UUID() }    // in time order
        let own = (0..<100).map { _ in UUID() }       // newest
        let rows: [EventStore.EvictionRow] = own.reversed().map { .init(id: $0, isSynced: true) }
            + floods.reversed().map { .init(id: $0, isFlood: true, isSynced: true, isMirrored: true) }
            + first.reversed().map { .init(id: $0, isSynced: true, isMirrored: true) }
        let taken = EventStore.countEvictionOrder(events: rows, incidentCap: 500, auditCap: 100)
        XCTAssertEqual(Set(taken), Set(floods.prefix(15)), "the 15 oldest sustained-activity copies")
        XCTAssertTrue(Set(taken).isDisjoint(with: first), "the handling's first copies stay")
    }

    /// The owner's own disarm records still go first, then another device's sustained-activity copy, before its older
    /// ordinary copy; another device's status entry keeps to its own budget. Red: the older ordinary copy went second.
    func testTheOwnersDisarmRecordsGoFirstThenTheSustainedActivityCopies() {
        let disarm = UUID(), floodCopy = UUID(), copy = UUID(), mine = UUID(), status = UUID()
        let rows: [EventStore.EvictionRow] = [   // newest first
            .init(id: mine),
            .init(id: status, isAudit: true, isMirrored: true),
            .init(id: floodCopy, isFlood: true, isSynced: true, isMirrored: true),
            .init(id: copy, isSynced: true, isMirrored: true),
            .init(id: disarm, isOwnerDisarm: true),
        ]
        XCTAssertEqual(EventStore.countEvictionOrder(events: rows, incidentCap: 2, auditCap: 100, mirroredAuditCap: 100),
                       [disarm, floodCopy])
    }

    /// Through the store, as another device's copies arrive from iCloud: that phone's sustained-activity capture, which
    /// its engine marks with a count of one, goes before its older ordinary copy on a full log (gpt6.3-astra's mutation 1
    /// on d380c16: the two tests above give the rule rows already sorted into kinds).
    func testAnotherDevicesSustainedActivityCopyWithACountOfOneGoesFirstInTheStore() throws {
        let store = EventStore()
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        let base = Date().addingTimeInterval(-86_400)
        fill(store, after: base.addingTimeInterval(600), count: EventStore.maxIncidentEvents - 1)
        let copy = try mirrored(Event(startDate: base, endDate: base, triggeredSensors: [.motion]))
        let sustained = try mirrored(Event(startDate: base.addingTimeInterval(60), endDate: base.addingTimeInterval(60),
                                           triggeredSensors: [.motion], sustainedCount: 1))
        XCTAssertEqual(sustained.sustainedCount, 1, "the count as the record carries it")
        store.merge([copy, sustained])
        XCTAssertTrue(store.events.contains { $0.id == copy.id }, "the older ordinary copy stayed")
        XCTAssertFalse(store.events.contains { $0.id == sustained.id }, "the sustained-activity copy went")
    }

    // MARK: - Q4 (a): a record past its allowance, still with its photo, on a full log

    /// This phone's own record past its armed session's allowance that still has its photo goes with the records waiting
    /// to upload, by age, not with the synced ones: its photo exists nowhere else. One record over a full log: the older
    /// waiting record goes and the newer marked one stays. Red: the marked one, counted as synced, went first.
    func testAMarkedRecordWithItsPhotoGoesWithTheWaitingRecordsOnAFullLog() throws {
        let store = EventStore()
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        let base = Date().addingTimeInterval(-86_400)
        let waiting = Event(startDate: base, endDate: base, triggeredSensors: [.touch])
        store.add(waiting)
        var marked = try photoEvent(store, at: base.addingTimeInterval(60), bytes: 10)
        marked.filesStayOnThisPhone = true
        marked.cloudSyncState = .synced
        store.add(marked)
        fill(store, after: base.addingTimeInterval(120), count: EventStore.maxIncidentEvents - 1)
        store.drainIOForTesting()
        XCTAssertFalse(store.events.contains { $0.id == waiting.id }, "the older waiting record went")
        XCTAssertTrue(store.events.contains { $0.id == marked.id }, "the marked record with its photo stayed")
    }

    /// A marked record whose only photo is the second camera's goes with the waiting records too (gpt6.3-astra's
    /// mutation 2 on d380c16: the tests here had a first camera's photo or none).
    func testAMarkedRecordWithOnlyItsSecondCamerasPhotoGoesWithTheWaitingRecords() throws {
        let store = EventStore()
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        let base = Date().addingTimeInterval(-86_400)
        let waiting = Event(startDate: base, endDate: base, triggeredSensors: [.touch])
        store.add(waiting)
        var marked = try photoEvent(store, at: base.addingTimeInterval(60), bytes: 10)
        marked.secondaryMediaFilename = marked.mediaFilename
        marked.secondaryCamera = "rear"
        marked.mediaFilename = nil
        marked.filesStayOnThisPhone = true
        marked.cloudSyncState = .synced
        store.add(marked)
        fill(store, after: base.addingTimeInterval(120), count: EventStore.maxIncidentEvents - 1)
        store.drainIOForTesting()
        XCTAssertFalse(store.events.contains { $0.id == waiting.id }, "the older waiting record went")
        XCTAssertTrue(store.events.contains { $0.id == marked.id }, "the marked record with its rear photo stayed")
    }

    /// A guard, the other age order: a marked record with its photo, older than a waiting one, goes first: by age with
    /// the waiting records, not after them (gpt6.3-astra on d380c16: the tests here checked one order).
    func testAnOlderMarkedRecordWithItsPhotoGoesBeforeANewerWaitingOne() throws {
        let store = EventStore()
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        let base = Date().addingTimeInterval(-86_400)
        var marked = try photoEvent(store, at: base, bytes: 10)
        marked.filesStayOnThisPhone = true
        marked.cloudSyncState = .synced
        store.add(marked)
        let waiting = Event(startDate: base.addingTimeInterval(60), endDate: base.addingTimeInterval(60),
                            triggeredSensors: [.touch])
        store.add(waiting)
        fill(store, after: base.addingTimeInterval(120), count: EventStore.maxIncidentEvents - 1)
        store.drainIOForTesting()
        XCTAssertFalse(store.events.contains { $0.id == marked.id }, "the older marked record went")
        XCTAssertTrue(store.events.contains { $0.id == waiting.id }, "the newer waiting record stayed")
    }

    /// A guard: a marked record whose photo is already gone still goes with the synced records, before an older waiting
    /// one.
    func testAMarkedRecordWithoutItsPhotoStillGoesWithTheSyncedOnes() {
        let store = EventStore()
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        let base = Date().addingTimeInterval(-86_400)
        let waiting = Event(startDate: base, endDate: base, triggeredSensors: [.touch])
        store.add(waiting)
        var marked = Event(startDate: base.addingTimeInterval(60), endDate: base.addingTimeInterval(60),
                           triggeredSensors: [.touch], primaryCamera: "front", cloudSyncState: .synced)
        marked.filesStayOnThisPhone = true
        store.add(marked)
        fill(store, after: base.addingTimeInterval(120), count: EventStore.maxIncidentEvents - 1)
        store.drainIOForTesting()
        XCTAssertTrue(store.events.contains { $0.id == waiting.id }, "the waiting record stayed")
        XCTAssertFalse(store.events.contains { $0.id == marked.id }, "the marked record with no photo went")
    }

    /// A guard: an ordinary synced record with its photo still goes with the synced records, before an older waiting one:
    /// only a record past its allowance moves.
    func testAnOrdinarySyncedRecordWithItsPhotoStillGoesWithTheSyncedOnes() throws {
        let store = EventStore()
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        let base = Date().addingTimeInterval(-86_400)
        let waiting = Event(startDate: base, endDate: base, triggeredSensors: [.touch])
        store.add(waiting)
        var synced = try photoEvent(store, at: base.addingTimeInterval(60), bytes: 10)
        synced.cloudSyncState = .synced
        store.add(synced)
        fill(store, after: base.addingTimeInterval(120), count: EventStore.maxIncidentEvents - 1)
        store.drainIOForTesting()
        XCTAssertTrue(store.events.contains { $0.id == waiting.id }, "the waiting record stayed")
        XCTAssertFalse(store.events.contains { $0.id == synced.id }, "the synced record went")
    }

    // MARK: - mythos-23: the badge past the allowance

    /// Q3 (wording approved): a record past its allowance, once in iCloud, reads "Record synced" in grey. Red: "iCloud
    /// synced", in green.
    func testARecordPastItsAllowanceReadsRecordSyncedInGrey() {
        XCTAssertEqual(CloudSyncState.synced.badge(held: false, setAside: false, recordOnly: true), Self.recordSynced)
        XCTAssertEqual(CloudSyncState.synced.tint(held: false, setAside: false, recordOnly: true), .grey)
    }

    /// A guard: every other badge reads as before: an ordinary synced record in green; a record past its allowance that
    /// is waiting, failed, held or set aside as any such record.
    func testEveryOtherBadgeReadsAsBefore() {
        struct Case {
            let state: CloudSyncState, held: Bool, setAside: Bool, recordOnly: Bool
            let words: String, tint: CloudSyncState.BadgeTint
        }
        let cases = [
            Case(state: .synced, held: false, setAside: false, recordOnly: false, words: "iCloud synced", tint: .green),
            Case(state: .pending, held: false, setAside: false, recordOnly: true, words: "Syncing…", tint: .orange),
            Case(state: .localOnly, held: false, setAside: false, recordOnly: true, words: "Local only", tint: .red),
            Case(state: .pending, held: true, setAside: false, recordOnly: true, words: "Local only", tint: .grey),
            Case(state: .synced, held: false, setAside: true, recordOnly: true, words: "Synced when set aside", tint: .grey),
            Case(state: .pending, held: false, setAside: true, recordOnly: true, words: "Local only", tint: .grey),
        ]
        for item in cases {
            XCTAssertEqual(item.state.badge(held: item.held, setAside: item.setAside, recordOnly: item.recordOnly),
                           item.words, "\(item)")
            XCTAssertEqual(item.state.tint(held: item.held, setAside: item.setAside, recordOnly: item.recordOnly),
                           item.tint, "\(item)")
        }
    }

    /// Q3 on both screens and both devices: the Event Log's row and the event's screen of a record past its allowance,
    /// this phone's and another device's copy, read "Record synced". Red: "iCloud synced".
    func testBothScreensReadRecordSyncedOnBothDevices() throws {
        let rig = screenRig()
        var own = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], primaryCamera: "front",
                        cloudSyncState: .synced)
        own.filesStayOnThisPhone = true
        rig.store.add(own)
        var copy = Event(startDate: Date().addingTimeInterval(-60), endDate: Date().addingTimeInterval(-60),
                         triggeredSensors: [.motion], primaryCamera: "rear", cloudSyncState: .synced,
                         sourceDevice: "iPhone Air", cloudRevision: 2)
        copy.filesStayOnThisPhone = true
        rig.store.merge([copy])
        for event in [own, copy] {
            let row = try shownOnScreen(EventRow(event: event).environmentObject(rig.entitlements)).shown
            XCTAssertTrue(row.contains(Self.recordSynced), "the row: \(row)")
            XCTAssertFalse(row.contains("iCloud synced"), "the row: \(row)")
            let screen = try shownOnScreen(detail(event, rig)).shown
            XCTAssertTrue(screen.contains(Self.recordSynced), "the screen: \(screen)")
            XCTAssertFalse(screen.contains("iCloud synced"), "the screen: \(screen)")
        }
    }

    /// The colour each screen draws the badge in, not only the rule (gpt6.3-astra's mutation 3 on d380c16): grey for a
    /// record past its allowance and for a set-aside record, green for an ordinary synced record, in the Event Log's row
    /// and on the event's screen.
    func testBothScreensDrawTheBadgeInTheRulesColour() throws {
        let rig = screenRig()
        var marked = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], primaryCamera: "front",
                           cloudSyncState: .synced)
        marked.filesStayOnThisPhone = true
        let ordinary = Event(startDate: Date().addingTimeInterval(-60), endDate: Date().addingTimeInterval(-60),
                             triggeredSensors: [.touch], primaryCamera: "front", cloudSyncState: .synced)
        let setAside = Event(startDate: Date().addingTimeInterval(-120), endDate: Date().addingTimeInterval(-120),
                             triggeredSensors: [.touch], primaryCamera: "front", cloudSyncState: .synced)
        rig.store.add(marked)
        rig.store.add(ordinary)
        for (event, aside, tint) in [(marked, false, "Badge tint: grey"), (ordinary, false, "Badge tint: green"),
                                     (setAside, true, "Badge tint: grey")] {
            let row = try shownOnScreen(EventRow(event: event, setAside: aside).environmentObject(rig.entitlements)).shown
            XCTAssertTrue(row.contains(tint), "the row: \(row)")
            let screen = try shownOnScreen(detail(event, rig, setAside: aside)).shown
            XCTAssertTrue(screen.contains(tint), "the screen: \(screen)")
        }
    }

    // MARK: - mythos-23: the allowance's entry

    /// On an install never verified, a Pro session past its allowance writes no entry while its new events go to no
    /// account; verified during the session, its next marked event writes the one entry. Red: the entry was written at
    /// the first marked event, on an install that uploads nothing.
    func testTheAllowanceEntryWaitsForNewEventsToGoToTheVerifiedAccount() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let unverified = CloudEnrollment(file: file, authenticate: { _ in true })
        let phone = try await allowancePhone(enrollment: unverified)
        XCTAssertFalse(phone.enrollment.newEventsBindToVerifiedAccount, "never verified")
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        _ = try await trip(phone)
        _ = try await trip(phone)
        let third = try await trip(phone)
        XCTAssertEqual(third.filesStayOnThisPhone, true, "marked")
        XCTAssertEqual(allowanceEntries(phone), [], "no entry while new events go to no account")
        let verified = await phone.enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "verified during the session")
        let fourth = try await trip(phone)
        XCTAssertEqual(fourth.filesStayOnThisPhone, true, "marked")
        XCTAssertEqual(allowanceEntries(phone).count, 1, "the one entry, once new events go to the verified account")
    }

    /// A guard: a verified phone offline past its allowance writes the entry: its new events go to the verified account
    /// and upload when it is back.
    func testAVerifiedPhoneOfflineWritesTheAllowanceEntry() async throws {
        let phone = try await allowancePhone()
        phone.settings.jammingResponse = false   // going offline is no trip of its own here
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        phone.engine.simulateConnectivityForTesting(online: false)
        _ = try await trip(phone)
        _ = try await trip(phone)
        let third = try await trip(phone)
        XCTAssertEqual(third.filesStayOnThisPhone, true, "marked")
        XCTAssertEqual(allowanceEntries(phone).count, 1, "the entry")
    }

    /// A guard (gpt6.3-astra's probe for f2d25 and f2f18): a verified phone past its allowance sees another account, so
    /// its new events go to none and it writes no entry; back on its own account, a later marked event writes the one
    /// entry.
    func testTheAllowanceEntryWaitsWhileAnotherAccountIsSignedInAndFollowsItsReturn() async throws {
        let phone = try await allowancePhone()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        _ = try await trip(phone)
        _ = try await trip(phone)
        phone.cloud.accountIdentityForTesting = { "account-b" }
        let other = await phone.cloud.acquireCloudLease()
        XCTAssertNil(other, "no lease for another account")
        let whileAway = try await trip(phone)
        XCTAssertEqual(whileAway.filesStayOnThisPhone, true, "marked")
        XCTAssertEqual(allowanceEntries(phone), [], "no entry while new events go to no account")
        phone.cloud.accountIdentityForTesting = { "account-a" }
        let back = await phone.cloud.acquireCloudLease()
        XCTAssertNotNil(back, "the account's return")
        _ = try await trip(phone)
        _ = try await trip(phone)
        XCTAssertEqual(allowanceEntries(phone).count, 1, "the one entry, once the account is back")
    }

    // MARK: - mythos-25 and f2d12: the clean-up's counts

    /// A purge whose files iCloud had already deleted (every name answered absent, none deleted now) writes no entry, and
    /// Settings says it deleted the full media of 0 events. Red: an entry counting the 2 events looked at.
    func testAPurgeThatDeletedNothingWritesNoEntryAndCountsNone() async throws {
        let rig = purgeRig(ids: [UUID(), UUID()]) { names in .init(absent: names.count, failed: false, deleted: []) }
        let result = await rig.engine.freeUpICloudSpace(monthsOld: 6)
        XCTAssertEqual(result.eventsDeleted, 0, "nothing deleted now")
        XCTAssertEqual(purgeEntries(rig.store), [], "no entry")
        XCTAssertEqual(SettingsChanges.purgeNote(result), "Deleted full media from 0 event(s).")
    }

    /// Two events looked at, two files of one deleted and the other's already gone: the entry and Settings count 1.
    /// Red: 2.
    func testThePurgeCountsTheEventsOfWhichICloudDeletedAFile() async throws {
        let first = UUID(), second = UUID()
        let gone: Set<CKRecord.ID> = [CKRecord.ID(recordName: "photo-front-v2-" + first.uuidString),
                                      CKRecord.ID(recordName: "photo-rear-v2-" + first.uuidString)]
        let rig = purgeRig(ids: [first, second]) { names in
            .init(absent: names.count, failed: false, deleted: gone.intersection(names))
        }
        let result = await rig.engine.freeUpICloudSpace(monthsOld: 6)
        XCTAssertEqual(result.eventsExamined, 2)
        let entry = try XCTUnwrap(purgeEntries(rig.store).first, "an entry")
        XCTAssertEqual(entry.stateChange.flatMap(Event.iCloudMediaPurged(kind:)),
                       Event.ICloudMediaPurged(months: 6, events: 1, failed: false))
        XCTAssertEqual(SettingsChanges.purgeNote(result), "Deleted full media from 1 event(s).")
    }

    /// f2d12 (wording approved): part of the purge failed after iCloud deleted the files of 1 event: Settings says so
    /// with the count, and the entry counts 1 with "some couldn't be deleted". Red: Settings named no count, and the
    /// entry counted the 2 events looked at.
    func testAPartlyFailedPurgeSaysHowManyEventsItDeletedFrom() async throws {
        let first = UUID(), second = UUID()
        let rig = purgeRig(ids: [first, second]) { names in
            let firsts = Set(names.filter { $0.recordName.hasSuffix(first.uuidString) })
            return .init(absent: firsts.count, failed: true, deleted: firsts)
        }
        let result = await rig.engine.freeUpICloudSpace(monthsOld: 6)
        XCTAssertTrue(result.failed)
        let entry = try XCTUnwrap(purgeEntries(rig.store).first, "an entry")
        XCTAssertEqual(entry.stateChange.flatMap(Event.iCloudMediaPurged(kind:)),
                       Event.ICloudMediaPurged(months: 6, events: 1, failed: true))
        XCTAssertEqual(SettingsChanges.purgeNote(result), Self.partialPurge)
    }

    /// A guard: a purge that failed and confirmed no deletion writes no entry, and Settings says today's words.
    func testAFailedPurgeThatDeletedNothingSaysTodaysWords() async throws {
        let rig = purgeRig(ids: [UUID()]) { _ in .init(absent: 0, failed: true, deleted: []) }
        let result = await rig.engine.freeUpICloudSpace(monthsOld: 6)
        XCTAssertTrue(result.failed)
        XCTAssertEqual(purgeEntries(rig.store), [], "no entry")
        XCTAssertEqual(SettingsChanges.purgeNote(result), Self.failedPurge)
    }

    // MARK: - gpt6.3-astra's f2e1: a batch whose time ran out

    /// gpt6.3-astra's f2e1 on d380c16, at the deletion itself: iCloud answered one name deleted, and the batch's own answer
    /// never came. When the time runs out under the same account, that deletion counts and the batch failed; the name
    /// with no answer counts for nothing. Red: nothing counted.
    func testADeletionICloudAnsweredBeforeTheTimeRanOutCounts() async throws {
        let (cloud, lease) = try await deletingCloud()
        let answered = CKRecord.ID(recordName: "photo-front-v2-" + UUID().uuidString)
        let unanswered = CKRecord.ID(recordName: "photo-front-v2-" + UUID().uuidString)
        cloud.submitForTesting = { operation in operation.perRecordDeleteBlock?(answered, .success(())) }
        let answer = await cloud.delete([answered, unanswered], from: nil, lease: lease)
        XCTAssertTrue(answer.failed, "the batch failed")
        XCTAssertEqual(answer.deleted, 1, "the answered name")
        XCTAssertEqual(answer.deletedNow, [answered], "the answered name, not the other")
    }

    /// The same through "Free up iCloud space": iCloud answered the files of one event deleted, then the batch's answer
    /// never came. Settings and the entry count that event once, with the approved words for a purge that partly failed;
    /// the other event's files, unanswered, count for nothing. Red: no entry, and Settings said only that some records
    /// couldn't be deleted.
    func testAPurgeWhoseTimeRanOutCountsTheEventICloudAnsweredFor() async throws {
        let first = UUID(), second = UUID()
        let (cloud, lease) = try await deletingCloud()
        cloud.submitForTesting = { operation in
            for name in operation.recordIDsToDelete ?? [] where name.recordName.hasSuffix("v2-" + first.uuidString) {
                operation.perRecordDeleteBlock?(name, .success(()))
            }
        }
        let rig = purgeRig(ids: [first, second], cloud: cloud) { names in
            .init(await cloud.delete(names, from: nil, lease: lease))
        }
        let result = await rig.engine.freeUpICloudSpace(monthsOld: 6)
        XCTAssertTrue(result.failed)
        XCTAssertEqual(result.recordsDeleted, 4, "the first event's four names of this generation")
        XCTAssertEqual(result.eventsDeleted, 1, "that event, once")
        let entry = try XCTUnwrap(purgeEntries(rig.store).first, "an entry")
        XCTAssertEqual(entry.stateChange.flatMap(Event.iCloudMediaPurged(kind:)),
                       Event.ICloudMediaPurged(months: 6, events: 1, failed: true))
        XCTAssertEqual(SettingsChanges.purgeNote(result), Self.partialPurge)
    }

    /// A guard (gpt6.3-astra's f2g3 on 348c9d4): a mixed answer when the time ran out. Of the first event's names iCloud
    /// deleted one and failed one; it answered every name of the second already gone; the rest got no answer. Settings
    /// and the entry count the one event iCloud deleted from, not the one whose files were already gone (astra's
    /// mutation 1, every absent name counted as deleted).
    func testAMixedAnswerWhenTheTimeRanOutCountsOnlyTheEventICloudDeletedFrom() async throws {
        let first = UUID(), second = UUID()
        let (cloud, lease) = try await deletingCloud()
        let deleted = CKRecord.ID(recordName: "photo-front-v2-" + first.uuidString)
        let failed = CKRecord.ID(recordName: "photo-rear-v2-" + first.uuidString)
        cloud.submitForTesting = { operation in
            operation.perRecordDeleteBlock?(deleted, .success(()))
            operation.perRecordDeleteBlock?(failed, .failure(CKError(.networkFailure)))
            for name in operation.recordIDsToDelete ?? [] where name.recordName.hasSuffix(second.uuidString) {
                operation.perRecordDeleteBlock?(name, .failure(CKError(.unknownItem)))
            }
        }
        let rig = purgeRig(ids: [first, second], cloud: cloud) { names in
            .init(await cloud.delete(names, from: nil, lease: lease))
        }
        let result = await rig.engine.freeUpICloudSpace(monthsOld: 6)
        XCTAssertTrue(result.failed)
        XCTAssertEqual(result.recordsDeleted, 9, "absent: the one deleted and the second event's eight already gone")
        XCTAssertEqual(result.eventsDeleted, 1, "the first event only")
        let entry = try XCTUnwrap(purgeEntries(rig.store).first, "an entry")
        XCTAssertEqual(entry.stateChange.flatMap(Event.iCloudMediaPurged(kind:)),
                       Event.ICloudMediaPurged(months: 6, events: 1, failed: true))
        XCTAssertEqual(SettingsChanges.purgeNote(result), Self.partialPurge)
    }

    /// A guard (f2g3): the task was cancelled just after iCloud answered the batch in full. Under the same account what
    /// iCloud deleted still counts, and the batch fails (astra's mutation 2 counted nothing).
    func testATaskCancelledAfterTheBatchsAnswerCountsWhatICloudDeleted() async throws {
        let (cloud, lease) = try await deletingCloud()
        let deleted = CKRecord.ID(recordName: "photo-front-v2-" + UUID().uuidString)
        cloud.submitForTesting = { operation in
            operation.perRecordDeleteBlock?(deleted, .success(()))
            operation.modifyRecordsResultBlock?(.success(()))
            withUnsafeCurrentTask { $0?.cancel() }   // the deletion's own task, below
        }
        let answer = await Task { @MainActor in await cloud.delete([deleted], from: nil, lease: lease) }.value
        XCTAssertTrue(answer.failed, "cancelled: the batch failed")
        XCTAssertEqual(answer.deleted, 1)
        XCTAssertEqual(answer.deletedNow, [deleted])
    }

    /// A guard: the account changed after iCloud answered a name deleted and before the time ran out: nothing counts.
    func testADeletionAnsweredBeforeTheAccountChangedCountsNothing() async throws {
        let (cloud, lease) = try await deletingCloud()
        let answered = CKRecord.ID(recordName: "photo-front-v2-" + UUID().uuidString)
        let enrollment = cloud.enrollment
        cloud.submitForTesting = { operation in
            operation.perRecordDeleteBlock?(answered, .success(()))
            enrollment.invalidateAccount()
        }
        let answer = await cloud.delete([answered], from: nil, lease: lease)
        XCTAssertTrue(answer.failed)
        XCTAssertEqual(answer.deleted, 0)
        XCTAssertEqual(answer.deletedNow, [])
    }

    /// A guard: a batch iCloud answered in full, one name deleted and one already gone, counts as before.
    func testABatchICloudAnsweredInFullCountsAsBefore() async throws {
        let (cloud, lease) = try await deletingCloud()
        let deleted = CKRecord.ID(recordName: "photo-front-v2-" + UUID().uuidString)
        let gone = CKRecord.ID(recordName: "photo-rear-v2-" + UUID().uuidString)
        cloud.submitForTesting = { operation in
            operation.perRecordDeleteBlock?(deleted, .success(()))
            operation.perRecordDeleteBlock?(gone, .failure(CKError(.unknownItem)))
            operation.modifyRecordsResultBlock?(.success(()))
        }
        let answer = await cloud.delete([deleted, gone], from: nil, lease: lease)
        XCTAssertFalse(answer.failed)
        XCTAssertEqual(answer.deleted, 2, "both names are absent")
        XCTAssertEqual(answer.deletedNow, [deleted], "deleted now: the one iCloud deleted")
    }

    // MARK: - Q1 (a): the still stays as long as its record

    /// gpt6.3-astra's case: a slow Vision trip's photo and still and another record's photo, 100 bytes each, both
    /// records synced, a 100-byte budget: the two photos go, and the still stays with its record, which is not marked
    /// lost. Red: the still went with its photo, and the other photo stayed.
    func testTheSizeLimitCountsTheStillButRemovesOnlyThePhotos() async throws {
        let store = EventStore()
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        store.mediaBudgetForTesting = 100
        var slow = try slowTrip(store, minutesAgo: 10, photoBytes: 100, stillBytes: 100)
        slow.cloudSyncState = .synced
        store.add(slow)
        await settle(store)
        let other = try photoEvent(store, at: Date().addingTimeInterval(-300), bytes: 100, synced: true)
        store.add(other)
        await settle(store)
        let now = try XCTUnwrap(logged(store, slow))
        XCTAssertNil(now.mediaFilename, "the slow trip's photo went")
        XCTAssertEqual(now.visionReferenceFilename, slow.visionReferenceFilename, "its record still names the still")
        XCTAssertTrue(onDisk(store, slow.visionReferenceFilename), "and the still is on the phone")
        XCTAssertNil(logged(store, other)?.mediaFilename, "the other photo went too")
        XCTAssertNotEqual(now.mediaDiscarded, true, "no loss: iCloud has the photo")
    }

    /// A record left with only its still is no candidate: over the budget with nothing else to remove, the limit removes
    /// nothing, marks nothing and stops. Red: the still went.
    func testARecordWithOnlyItsStillIsLeftAloneOverTheBudget() async throws {
        let store = EventStore()
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        store.mediaBudgetForTesting = 50
        let slow = try slowTrip(store, minutesAgo: 10, photoBytes: nil, stillBytes: 100)
        store.add(slow)
        await settle(store)
        XCTAssertTrue(store.byteCapPruneIdleForTesting, "the limit stopped")
        let left = try XCTUnwrap(logged(store, slow))
        XCTAssertEqual(left.visionReferenceFilename, slow.visionReferenceFilename, "still named")
        XCTAssertTrue(onDisk(store, slow.visionReferenceFilename), "still on the phone")
        XCTAssertNil(left.mediaDiscardUnchecked, "no check owed: no camera file was removed")
        XCTAssertNotEqual(left.mediaDiscarded, true, "no loss: no camera file was removed")
    }

    /// A guard: the download's room counts the still: a 12-byte photo, with an 8-byte still in a 16-byte budget, is not
    /// added, though it would fit without the still (gpt6.3-astra's f2f21).
    func testADownloadThatFitsOnlyWithoutTheStillIsNotAdded() async throws {
        let rig = screenRig()
        rig.store.mediaBudgetForTesting = 16
        let slow = try slowTrip(rig.store, minutesAgo: 10, photoBytes: nil, stillBytes: 8)
        rig.store.add(slow)
        await settle(rig.store)
        let mirror = Event(startDate: Date().addingTimeInterval(-600), endDate: Date().addingTimeInterval(-600),
                           triggeredSensors: [.motion], primaryCamera: "front", cloudSyncState: .synced,
                           sourceDevice: "iPhone Air", cloudRevision: 2)
        rig.store.merge([mirror])
        let photo = FileManager.default.temporaryDirectory.appendingPathComponent("Item276-\(UUID().uuidString).jpg")
        try Self.photo(bytes: 12).write(to: photo)
        addTeardownBlock { try? FileManager.default.removeItem(at: photo) }
        rig.engine.fullMediaFetchForTesting = { _, _ in
            CloudExfiltrator.FullMediaFetch(media: [CloudExfiltrator.FetchedMedia(slot: "front", camera: "front",
                                                                                   fileURL: photo)], complete: true)
        }
        let result = await rig.engine.downloadFullEvidence(for: mirror.id)
        XCTAssertTrue(result.noRoom, "8 + 12 bytes would pass 16")
        XCTAssertNil(logged(rig.store, mirror)?.mediaFilename, "not added")
        XCTAssertTrue(onDisk(rig.store, slow.visionReferenceFilename), "the still stays")
    }

    // MARK: - Q4 (b): a removal whose iCloud check is owed

    /// The approved line: a removal whose iCloud check is owed says that iCloud's copy is not known, with a thumbnail
    /// whose picture shows and without one, on Pro and off it; on Pro the download stays offered. Red: nothing said.
    /// (gpt6.3-astra's mutation 4 on d380c16: the line was checked with a thumbnail that drew nothing, on Pro alone.)
    func testARemovalWhoseCheckIsOwedSaysICloudsCopyIsNotKnown() throws {
        for status in [ProEntitlements.Status.trial, .free] {
            let rig = screenRig(status: status)
            for thumbnail in [try Self.picture(), nil] {
                var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], thumbnailData: thumbnail,
                                  primaryCamera: "front", cloudSyncState: .synced)
                event.mediaDiscardUnchecked = true
                rig.store.add(event)
                let shown = try shownOnScreen(detail(event, rig)).shown
                let pro = status == .trial
                XCTAssertTrue(shown.contains(Self.copyNotKnown), "Pro \(pro), thumbnail \(thumbnail != nil): \(shown)")
                XCTAssertEqual(shown.contains(Self.download), pro, "the download offered on Pro only: \(shown)")
                XCTAssertFalse(shown.contains(Self.lossLine), "no loss is claimed: \(shown)")
            }
        }
    }

    /// f2d14 and f2f7 (the owner's "a", 2026-12-14): the size limit removed a photo with its check owed, then a download
    /// brought it back from iCloud. The screen no longer says the full capture was removed, nor offers the download. Red:
    /// the line stayed (gpt6.3-astra's probe on d380c16).
    func testARemovalADownloadBroughtBackNoLongerSaysTheCaptureWasRemoved() async throws {
        let rig = screenRig()
        rig.store.mediaBudgetForTesting = 8
        rig.store.discardNeedsCheck = { _ in true }
        let event = try photoEvent(rig.store, at: Date(), bytes: 20)
        rig.store.add(event)
        await settle(rig.store)
        let trimmed = try XCTUnwrap(logged(rig.store, event))
        XCTAssertEqual(trimmed.mediaDiscardUnchecked, true, "removed with its check owed")
        XCTAssertTrue(try shownOnScreen(detail(trimmed, rig)).shown.contains(Self.copyNotKnown), "said while removed")
        rig.store.mediaBudgetForTesting = 20_000
        let photo = FileManager.default.temporaryDirectory.appendingPathComponent("Item276-\(UUID().uuidString).jpg")
        try Self.picture().write(to: photo)
        addTeardownBlock { try? FileManager.default.removeItem(at: photo) }
        rig.engine.fullMediaFetchForTesting = { _, _ in
            CloudExfiltrator.FullMediaFetch(media: [CloudExfiltrator.FetchedMedia(slot: "front", camera: "front",
                                                                                   fileURL: photo)], complete: true)
        }
        let result = await rig.engine.downloadFullEvidence(for: event.id)
        XCTAssertTrue(result.landed && result.complete, "the download landed whole")
        let back = try XCTUnwrap(logged(rig.store, event))
        XCTAssertTrue(onDisk(rig.store, back.mediaFilename), "the photo is on the phone again")
        XCTAssertEqual(back.mediaDiscardUnchecked, true, "the check stays owed, as in 1.15 (f2g4)")
        let shown = try shownOnScreen(detail(back, rig)).shown
        XCTAssertFalse(shown.contains(Self.copyNotKnown), "\(shown)")
        XCTAssertFalse(shown.contains(Self.download), "\(shown)")
    }

    /// A guard (gpt6.3-astra's f2g4 on 348c9d4): of a capture from both cameras that the size limit removed with its
    /// check owed, a download brought back only the rear photo. The line ends, the download stays offered for the front,
    /// and the check stays owed (astra's mutation 3 looked at the front's file only).
    func testARemovalADownloadBroughtBackOnlyTheRearOfNoLongerSaysTheCaptureWasRemoved() async throws {
        let rig = screenRig()
        rig.store.mediaBudgetForTesting = 8
        rig.store.discardNeedsCheck = { _ in true }
        var event = try photoEvent(rig.store, at: Date(), bytes: 20)
        let rearName = UUID().uuidString + ".jpg"
        try Self.photo(bytes: 20).write(to: rig.store.mediaDirectory.appendingPathComponent(rearName))
        event.secondaryMediaFilename = rearName
        event.secondaryCamera = "rear"
        rig.store.add(event)
        await settle(rig.store)
        let trimmed = try XCTUnwrap(logged(rig.store, event))
        XCTAssertEqual(trimmed.mediaDiscardUnchecked, true, "removed with its check owed")
        XCTAssertTrue(trimmed.storedCameraNames.isEmpty, "both files went")
        rig.store.mediaBudgetForTesting = 20_000
        let photo = FileManager.default.temporaryDirectory.appendingPathComponent("Item276-\(UUID().uuidString).jpg")
        try Self.picture().write(to: photo)
        addTeardownBlock { try? FileManager.default.removeItem(at: photo) }
        rig.engine.fullMediaFetchForTesting = { _, _ in
            CloudExfiltrator.FullMediaFetch(media: [CloudExfiltrator.FetchedMedia(slot: "rear", camera: "rear",
                                                                                   fileURL: photo)], complete: true)
        }
        let result = await rig.engine.downloadFullEvidence(for: event.id)
        XCTAssertTrue(result.landed, "the rear photo landed")
        let back = try XCTUnwrap(logged(rig.store, event))
        XCTAssertNil(back.mediaFilename, "the front is still not here")
        XCTAssertTrue(onDisk(rig.store, back.secondaryMediaFilename), "the rear photo is on the phone again")
        XCTAssertEqual(back.mediaDiscardUnchecked, true, "the check stays owed")
        let shown = try shownOnScreen(detail(back, rig)).shown
        XCTAssertFalse(shown.contains(Self.copyNotKnown), "\(shown)")
        XCTAssertTrue(shown.contains(Self.download), "the front can still be downloaded: \(shown)")
    }

    /// A guard (f2g4): the size limit removed a slow Vision trip's photo with its check owed, and its still stays. The
    /// line still shows: the still is no photo or clip of the capture (astra's mutation 4 counted it as one).
    func testARemovalThatLeftItsStillStillSaysICloudsCopyIsNotKnown() async throws {
        let rig = screenRig()
        rig.store.mediaBudgetForTesting = 8
        rig.store.discardNeedsCheck = { _ in true }
        let slow = try slowTrip(rig.store, minutesAgo: 10, photoBytes: 20, stillBytes: 4)
        rig.store.add(slow)
        await settle(rig.store)
        let trimmed = try XCTUnwrap(logged(rig.store, slow))
        XCTAssertNil(trimmed.mediaFilename, "the photo went")
        XCTAssertTrue(onDisk(rig.store, trimmed.visionReferenceFilename), "the still stays")
        XCTAssertEqual(trimmed.mediaDiscardUnchecked, true, "removed with its check owed")
        let shown = try shownOnScreen(detail(trimmed, rig)).shown
        XCTAssertTrue(shown.contains(Self.copyNotKnown), "\(shown)")
    }

    /// A guard: a removal marked lost says so as before, and not that iCloud's copy is not known.
    func testARemovalMarkedLostSaysSoAsBefore() throws {
        let rig = screenRig()
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], primaryCamera: "front",
                          cloudSyncState: .synced, mediaDiscarded: true)
        rig.store.add(event)
        let shown = try shownOnScreen(detail(event, rig)).shown
        XCTAssertTrue(shown.contains(Self.lossLine), "\(shown)")
        XCTAssertFalse(shown.contains(Self.copyNotKnown), "\(shown)")
    }

    // MARK: - neon-1: iCloud's answer for a capture a download brought back

    /// Neon's case (BACKLOG 286): the size limit removed a photo with its iCloud check owed, a download brought it back,
    /// the record went up again, and a clean-up then deleted iCloud's copy before the check. iCloud's answer, none of its
    /// files, marks nothing: the photo is on the phone. The check ends, the record stays synced, the screen says no loss,
    /// and the record iCloud carries to the other devices names none. Red: marked lost, reopened, and the loss line shown
    /// under the photo.
    func testACaptureADownloadBroughtBackIsNotMarkedLostWhenICloudNoLongerHasIt() async throws {
        let rig = screenRig()
        let event = try photoEvent(rig.store, at: Date(), bytes: 20)
        let back = try await removedThenDownloaded(event, rig, slot: "front", camera: "front")
        XCTAssertTrue(onDisk(rig.store, back.mediaFilename), "the photo is on the phone again")
        rig.store.setSyncState(.synced, for: event.id)   // its record went up since
        iCloudHoldsNone(of: event, rig)
        let after = try XCTUnwrap(logged(rig.store, event))
        XCTAssertNotEqual(after.mediaDiscarded, true, "no loss is marked: the photo is on the phone")
        XCTAssertNil(after.mediaDiscardUnchecked, "the check ended")
        XCTAssertEqual(after.cloudSyncState, .synced, "the record is not reopened")
        XCTAssertTrue(onDisk(rig.store, after.mediaFilename), "the photo stays")
        let shown = try shownOnScreen(detail(after, rig)).shown
        XCTAssertFalse(shown.contains(Self.lossLine), "\(shown)")
        XCTAssertFalse(shown.contains(Self.copyNotKnown), "\(shown)")
        XCTAssertNotEqual(try mirrored(after).mediaDiscarded, true, "the other devices learn no loss")
    }

    /// Of a capture from both cameras that the size limit removed with its check owed, a download brought back only the
    /// rear photo; iCloud then holds neither. Nothing is marked: the rear photo is on the phone (a check that looked at
    /// the front's file alone would mark it). Red: marked lost.
    func testACaptureADownloadBroughtBackOnlyTheRearOfIsNotMarkedLostWhenICloudHasNone() async throws {
        let rig = screenRig()
        var event = try photoEvent(rig.store, at: Date(), bytes: 20)
        let rearName = UUID().uuidString + ".jpg"
        try Self.photo(bytes: 20).write(to: rig.store.mediaDirectory.appendingPathComponent(rearName))
        event.secondaryMediaFilename = rearName
        event.secondaryCamera = "rear"
        let back = try await removedThenDownloaded(event, rig, slot: "rear", camera: "rear")
        XCTAssertNil(back.mediaFilename, "the front is still not here")
        XCTAssertTrue(onDisk(rig.store, back.secondaryMediaFilename), "the rear photo is on the phone again")
        iCloudHoldsNone(of: event, rig)
        let after = try XCTUnwrap(logged(rig.store, event))
        XCTAssertNotEqual(after.mediaDiscarded, true, "no loss is marked: the rear photo is on the phone")
        XCTAssertNil(after.mediaDiscardUnchecked, "the check ended")
        let shown = try shownOnScreen(detail(after, rig)).shown
        XCTAssertFalse(shown.contains(Self.lossLine), "\(shown)")
    }

    /// A guard: a slow Vision trip's photo removed with its check owed, its still left on the phone (never the size
    /// limit's), and iCloud holds none of the photo. The capture is marked lost as before: the still is no photo or clip
    /// of the capture.
    func testARemovalThatLeftOnlyItsStillIsMarkedLostWhenICloudHasNone() async throws {
        let rig = screenRig()
        rig.store.mediaBudgetForTesting = 8
        rig.store.discardNeedsCheck = { _ in true }
        let slow = try slowTrip(rig.store, minutesAgo: 10, photoBytes: 20, stillBytes: 4)
        rig.store.add(slow)
        await settle(rig.store)
        let trimmed = try XCTUnwrap(logged(rig.store, slow))
        XCTAssertEqual(trimmed.mediaDiscardUnchecked, true, "removed with its check owed")
        XCTAssertTrue(onDisk(rig.store, trimmed.visionReferenceFilename), "the still stays")
        iCloudHoldsNone(of: slow, rig)
        let after = try XCTUnwrap(logged(rig.store, slow))
        XCTAssertEqual(after.mediaDiscarded, true, "marked lost, as before")
        XCTAssertTrue(try shownOnScreen(detail(after, rig)).shown.contains(Self.lossLine))
    }

    /// The check looks for the photo itself, not its name alone (a copy written back from before the removal still names
    /// the files the size limit deleted: `Item166ReviewTests.testAStaleWriteKeepsTheCheckOwed`). When that look fails
    /// (the media folder cannot be searched), it decides nothing: no mark, and the check stays owed for the next pass.
    /// Once the folder can be looked in again, the photo is found and the check ends with no mark. Red: the name alone
    /// ended the check.
    func testALookAtThePhotoThatFailsLeavesTheCheckOwed() async throws {
        let rig = screenRig()
        let event = try photoEvent(rig.store, at: Date(), bytes: 20)
        let back = try await removedThenDownloaded(event, rig, slot: "front", camera: "front")
        XCTAssertTrue(onDisk(rig.store, back.mediaFilename), "the photo is on the phone again")
        let folder = rig.store.mediaDirectory.path
        let opened = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions])
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: opened], ofItemAtPath: folder) }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder)   // cannot be searched
        iCloudHoldsNone(of: event, rig)
        let unanswered = try XCTUnwrap(logged(rig.store, event))
        XCTAssertNotEqual(unanswered.mediaDiscarded, true, "no loss claimed on a look that failed")
        XCTAssertEqual(unanswered.mediaDiscardUnchecked, true, "the check stays owed")
        try FileManager.default.setAttributes([.posixPermissions: opened], ofItemAtPath: folder)
        iCloudHoldsNone(of: event, rig)
        let after = try XCTUnwrap(logged(rig.store, event))
        XCTAssertNotEqual(after.mediaDiscarded, true, "the photo is here: no loss")
        XCTAssertNil(after.mediaDiscardUnchecked, "the check ended")
    }

    // MARK: - The words

    /// The owner's approved words (2026-12-14), each as written.
    func testTheWordsAreTheApprovedOnes() {
        XCTAssertEqual(CloudSyncState.recordSynced, Self.recordSynced)
        XCTAssertEqual(EventDetailView.copyNotKnownLine, Self.copyNotKnown)
        let partial = CloudExfiltrator.CloudPurgeResult(eventsExamined: 2, recordsDeleted: 8, failed: true, eventsDeleted: 1)
        XCTAssertEqual(SettingsChanges.purgeNote(partial), Self.partialPurge)
    }

    // MARK: - Helpers

    private struct Rig {
        let store: EventStore
        let engine: MonitoringEngine
        let entitlements: ProEntitlements
    }

    /// A store and an engine for the screens and the download, on Pro unless given another status.
    private func screenRig(status: ProEntitlements.Status = .trial) -> Rig {
        let store = EventStore()
        let entitlements = ProEntitlements(resolvedAs: status)
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store,
                                                          cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                          entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        return Rig(store: store, engine: engine, entitlements: entitlements)
    }

    private func detail(_ event: Event, _ rig: Rig, setAside: Bool = false) -> some View {
        NavigationStack { EventDetailView(event: event, setAside: setAside) }
            .environmentObject(rig.store).environmentObject(rig.engine).environmentObject(rig.entitlements)
    }

    /// The engine on Pro with Manual retention, iCloud's side stood in for: `ids` events older than any period, each
    /// batch of deletions answered by `answer`; `cloud` the uploader, a new one unless given.
    private func purgeRig(ids: [UUID], cloud: CloudExfiltrator = CloudExfiltrator(),
                          answer: @escaping @MainActor @Sendable ([CKRecord.ID]) async
                              -> CloudExfiltrator.RetentionAccess.DeleteAnswer) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.cloudRetention = .manual
        let store = EventStore()
        cloud.retentionAccessForTesting = CloudExfiltrator.RetentionAccess(
            serverDate: { type in type == CloudExfiltrator.stateRecordTypeV2 ? Date() : nil },
            mediaEvents: { _, type in (type == CloudExfiltrator.metaRecordTypeV2 ? ids : [], true) },
            beatRecords: { _, _ in [:] },
            delete: { records in await answer(records) })
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        return Rig(store: store, engine: engine, entitlements: entitlements)
    }

    /// The log's "Free up iCloud space" entries: every status entry whose kind begins as that entry's kind does, whatever
    /// numbers follow, so one the kind's reader refuses (a count of 0 events) is counted too (chain 1.16a's
    /// `undo_276f2.py` 18).
    private func purgeEntries(_ store: EventStore) -> [Event] {
        let kind = Event.iCloudMediaPurgedKind(Event.ICloudMediaPurged(months: 1, events: 1, failed: false))
        let prefix = (kind.split(separator: ".").first.map(String.init) ?? kind) + "."
        return store.events.filter { $0.stateChange?.hasPrefix(prefix) == true }
    }

    /// The uploader of an installation verified for "account-a" and its lease, each deletion's time 0.3 s, iCloud's side
    /// stood in by each test's `submitForTesting`.
    private func deletingCloud() async throws -> (CloudExfiltrator, CloudEnrollment.Lease) {
        let cloud = Item265Rig.cloud(enrollment: try await Item265Rig.verifiedEnrollment(), saves: Item265Saves(),
                                     checks: Item265Checks())
        cloud.saveDeadlinesForTesting = (stall: 0.3, assetCap: 0.3)
        let lease = await cloud.acquireCloudLease()
        return (cloud, try XCTUnwrap(lease, "a lease"))
    }

    /// Another device's copy of `event`, as its iCloud record reads on this phone.
    private func mirrored(_ event: Event) throws -> Event {
        try XCTUnwrap(CloudExfiltrator.event(from: CloudExfiltrator.makeMetaRecord(event, deviceName: "iPhone Air",
                                                                                  thumbnailURL: nil)))
    }

    /// A Pro phone with backup on, armed with Touch and the camera at once, each trip a front photo of 1,000 bytes, the
    /// allowance 2,000 bytes: verified for "account-a" unless given another enrollment.
    private func allowancePhone(enrollment: CloudEnrollment? = nil) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone(enrollment: enrollment, configure: { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch, .camera]
            settings.captureMode = .photo
            settings.cameraPosition = .front
            settings.cameraReadiness = .instant
            settings.responseMode = .stealth
        })
        phone.camera.stillData = Data(repeating: 0xD8, count: 1_000)
        phone.engine.uploadAllowanceBytes = 2_000
        return phone
    }

    /// A touch trip: its event, once its photo is stored.
    private func trip(_ phone: Item265Phone) async throws -> Event {
        let before = Set(phone.store.events.map(\.id))
        phone.engine.reportTouch()
        var found: Event?
        let stored = await Item265Rig.waitUntil(timeout: 5) {
            found = phone.store.events.first { !before.contains($0.id) && $0.triggeredSensors.contains(.touch) }
            return found?.mediaFilename != nil && phone.engine.state == .armed
        }
        XCTAssertTrue(stored, "the trip's photo stored")
        try await Task.sleep(nanoseconds: 50_000_000)
        return try XCTUnwrap(Item265Rig.logged(phone, try XCTUnwrap(found)))
    }

    private func allowanceEntries(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.stateChange == Event.uploadAllowanceReachedKind }
    }

    /// A record with a front photo of `bytes` bytes in the store's media folder, not yet in the log.
    private func photoEvent(_ store: EventStore, at date: Date, bytes: Int, synced: Bool = false) throws -> Event {
        let name = UUID().uuidString + ".jpg"
        try FileManager.default.createDirectory(at: store.mediaDirectory, withIntermediateDirectories: true)
        try Self.photo(bytes: bytes).write(to: store.mediaDirectory.appendingPathComponent(name))
        return Event(startDate: date, endDate: date, triggeredSensors: [.touch], mediaFilename: name,
                     primaryCamera: "front", cloudSyncState: synced ? .synced : .pending)
    }

    /// A slow Vision trip's record `minutesAgo` old, its still of `stillBytes` bytes and, given `photoBytes`, a photo,
    /// each in the store's media folder; not yet in the log.
    private func slowTrip(_ store: EventStore, minutesAgo: Double, photoBytes: Int?, stillBytes: Int) throws -> Event {
        let at = Date().addingTimeInterval(-minutesAgo * 60)
        var record = Event(startDate: at, endDate: at, triggeredSensors: [.vision], visionTrace: [0.02, 0.03])
        try FileManager.default.createDirectory(at: store.mediaDirectory, withIntermediateDirectories: true)
        let still = UUID().uuidString + ".jpg"
        try Self.photo(bytes: stillBytes).write(to: store.mediaDirectory.appendingPathComponent(still))
        record.visionReferenceFilename = still
        record.visionReferenceTakenAt = at.addingTimeInterval(-1_800)
        if let photoBytes {
            let name = UUID().uuidString + ".jpg"
            try Self.photo(bytes: photoBytes).write(to: store.mediaDirectory.appendingPathComponent(name))
            record.mediaFilename = name
            record.primaryCamera = "front"
        }
        return record
    }

    /// `count` records waiting to upload, a second apart after `start`, added one by one.
    private func fill(_ store: EventStore, after start: Date, count: Int) {
        for i in 0..<count {
            let at = start.addingTimeInterval(Double(i))
            store.add(Event(startDate: at, endDate: at, triggeredSensors: [.motion]))
        }
    }

    private func logged(_ store: EventStore, _ event: Event) -> Event? {
        store.events.first { $0.id == event.id }
    }

    /// `event` added to the log, its files removed by the size limit with iCloud's check owed, then `slot`'s photo
    /// brought back by a download from iCloud: the log's copy once it landed.
    private func removedThenDownloaded(_ event: Event, _ rig: Rig, slot: String, camera: String) async throws -> Event {
        rig.store.mediaBudgetForTesting = 8
        rig.store.discardNeedsCheck = { _ in true }
        rig.store.add(event)
        await settle(rig.store)
        let trimmed = try XCTUnwrap(logged(rig.store, event))
        XCTAssertEqual(trimmed.mediaDiscardUnchecked, true, "removed with its check owed")
        XCTAssertTrue(trimmed.storedCameraNames.isEmpty, "its files went")
        rig.store.mediaBudgetForTesting = 20_000
        let photo = FileManager.default.temporaryDirectory.appendingPathComponent("Item276-\(UUID().uuidString).jpg")
        try Self.picture().write(to: photo)
        addTeardownBlock { try? FileManager.default.removeItem(at: photo) }
        rig.engine.fullMediaFetchForTesting = { _, _ in
            CloudExfiltrator.FullMediaFetch(media: [CloudExfiltrator.FetchedMedia(slot: slot, camera: camera,
                                                                                   fileURL: photo)], complete: true)
        }
        let result = await rig.engine.downloadFullEvidence(for: event.id)
        XCTAssertTrue(result.landed, "the download landed")
        let back = try XCTUnwrap(logged(rig.store, event))
        XCTAssertEqual(back.mediaDiscardUnchecked, true, "the check still owed after the download")
        return back
    }

    /// iCloud's answer to the sweep's check of a removal (`checkDiscardedCaptures`): none of `event`'s files.
    private func iCloudHoldsNone(of event: Event, _ rig: Rig) {
        rig.store.resolveDiscardCheck(event.id, landed: [], epoch: logged(rig.store, event)?.receiptEpoch)
        rig.store.drainIOForTesting()
    }

    private func onDisk(_ store: EventStore, _ name: String?) -> Bool {
        guard let name else { return false }
        return FileManager.default.fileExists(atPath: store.mediaDirectory.appendingPathComponent(name).path)
    }

    /// Waits until no pass of the size limit runs or is owed, and the store's files are written and removed.
    private func settle(_ store: EventStore) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        try? await Task.sleep(for: .milliseconds(100))
        while !store.byteCapPruneIdleForTesting, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        store.drainIOForTesting()
    }

    /// A thumbnail whose picture decodes and shows: a 16-point square of one colour.
    private static func picture() throws -> Data {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.8))
    }

    /// A photo's bytes, `bytes` long: a JPEG's first bytes and its last two.
    private static func photo(bytes: Int) -> Data {
        Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 0x5A, count: max(0, bytes - 6)) + Data([0xFF, 0xD9])
    }
}
