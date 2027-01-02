//
//  Item247RoundCTests.swift
//  MalinoisTests
//
//  BACKLOG items 247 and 248, round c (ADR 0090; the owner, 2026-11-16: "ADR 0090 approved, wording approved"): the
//  event log's reading as one named state, with item 242's A11 and item 224's points 11 and 12.
//  - Pinning tests, which pass either side of the fix: in each of the reading's five states, what the store lets itself
//    do (whether a write lands, the launch's media sweep runs, the signer hears the log read, the seen mark is set) and
//    Home's flags.
//  - Item 242's A11, wider than recorded: a launch while the phone is locked, with no log, took the store's other files,
//    sealed as the log would be, for damaged: the Deletes' notes removed, the reports owed and the limit's removals set
//    aside, the seen mark written again and a restore noted, the journal passed over until the next launch. Now the
//    launch waits for the unlock when any file it reads is sealed.
//  - Item 224's point 11: a link in the log's place whose file could not be reached was taken for no log, and the next
//    save wrote a new log in its place; one that could be reached was read through; a folder there waited on a launch
//    that read locked; the two sweeps took a link at the attachments folder that could not be reached for no folder.
//    Now no link is followed there, and a folder or a link is set aside at once.
//  - Item 224's point 12: a journal that could not be read, or a line before the last that did not decode, was passed
//    over without a word. Now Home says so, in the owner's words.
//  - The second inventory's S1: a file read with the log, sealed in the moment after the log was read (the keys going
//    mid-launch), was taken for damaged too. Now the reading waits for it.
//  - The settings' canary is read the same way: a link in its place is not followed.
//  A plain file with its read permission removed stands in for a sealed one, with UIKit's answer given (the Simulator
//  has no Data Protection). Written before the fix; the tests marked red fail at that commit, where the journal's flag
//  is a stub that is never set.
//

import CryptoKit
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item247RoundCTests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem247C")
    }

    override func tearDown() {
        Self.unsealTheStoresFiles()
        AppSettings.canaryURLOverrideForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Pinning: the five states and what each lets the store do (green either side)

    /// No log yet (a first launch): the store writes, has read no log, the signer hears an empty log read, the seen mark
    /// is set, and the launch's sweep removes nothing.
    func testWithNoLogTheStoreWritesAndSweepsNothing() throws {
        let orphan = try oldPhotoNothingNames()
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertTrue(store.acceptsWrites)
        XCTAssertFalse(store.hasReadTheLog, "no log was read")
        XCTAssertEqual(store.logReadAtLaunch, [], "the signer hears an empty log read")
        XCTAssertNotNil(store.seenIDs, "the seen mark is set")
        XCTAssertFalse(store.loadFailed)
        XCTAssertFalse(store.logWasQuarantined)
        XCTAssertFalse(store.setAsideNotListed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: orphan.path), "no log read: the sweep removes nothing")
        let recorded = motionEvent()
        store.add(recorded)
        XCTAssertTrue(pump(until: { self.idsOnDisk()?.contains(recorded.id) == true }, timeout: 3), "the write lands")
    }

    /// A log read: the store writes, has read it, the signer hears it, the seen mark is set, and the sweep runs.
    func testWithALogReadTheStoreWritesAndSweeps() throws {
        let earlier = motionEvent(secondsAgo: 60)
        try plantLog([earlier])
        let orphan = try oldPhotoNothingNames()
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertTrue(store.acceptsWrites)
        XCTAssertTrue(store.hasReadTheLog)
        XCTAssertEqual(store.logReadAtLaunch, [earlier.id])
        XCTAssertNotNil(store.seenIDs)
        XCTAssertFalse(store.logWasQuarantined)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path), "the log read: the sweep removes the old photo")
        let recorded = motionEvent()
        store.add(recorded)
        XCTAssertTrue(pump(until: { self.idsOnDisk()?.contains(recorded.id) == true }, timeout: 3), "the write lands")
    }

    /// The log sealed (a launch while the phone is locked): the store waits, has read nothing, the signer hears nothing,
    /// the seen mark waits for the history, the sweep removes nothing, and a record made meanwhile is not written over
    /// the sealed log.
    func testWhileTheLogIsSealedTheStoreWaitsAndWritesNothing() throws {
        try plantLog([motionEvent(secondsAgo: 60)])
        let log = try file("events.json")
        let sizeBefore = try size(of: log)
        try seal(log)
        let orphan = try oldPhotoNothingNames()
        let store = EventStore(protectedDataAvailable: { false }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertFalse(store.acceptsWrites)
        XCTAssertFalse(store.hasReadTheLog)
        XCTAssertNil(store.logReadAtLaunch)
        XCTAssertNil(store.seenIDs, "the seen mark waits for the history")
        store.markSeenByATouch()
        XCTAssertNil(store.seenIDs, "and a touch of the list makes none")
        XCTAssertFalse(store.loadFailed)
        XCTAssertFalse(store.logWasQuarantined)
        XCTAssertTrue(FileManager.default.fileExists(atPath: orphan.path), "the sweep removes nothing")
        store.add(motionEvent())
        store.drainIOForTesting()
        settle(0.2)
        XCTAssertEqual(permissions(of: log), 0, "the sealed log is not written over")
        XCTAssertEqual(try size(of: log), sizeBefore)
    }

    /// A log that does not decode, set aside whatever the lock state: the store writes a fresh log, has read none, lists
    /// the one set aside, and the seen mark is set.
    func testADamagedLogSetAsideLetsTheStoreWriteAFreshLog() throws {
        try Data("not json".utf8).write(to: file("events.json"))
        let store = EventStore(protectedDataAvailable: { false }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertTrue(store.acceptsWrites)
        XCTAssertFalse(store.hasReadTheLog)
        XCTAssertTrue(store.logWasQuarantined)
        XCTAssertFalse(store.setAsideNotListed, "a plain file: listed")
        XCTAssertEqual(store.setAsideLogs.count, 1)
        XCTAssertFalse(store.loadFailed)
        XCTAssertEqual(store.logReadAtLaunch, [])
        XCTAssertNotNil(store.seenIDs)
        let recorded = motionEvent()
        store.add(recorded)
        XCTAssertTrue(pump(until: { self.idsOnDisk()?.contains(recorded.id) == true }, timeout: 3), "the fresh log")
    }

    /// A log that could be neither read nor set aside (a folder in its place, the store's folder refusing the move): the
    /// store writes nothing and has read nothing; the seen mark is set all the same, as before, since nothing more of the
    /// log will be read in this run.
    func testALogNeitherReadNorSetAsideFreezesTheStore() throws {
        let root = try root()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("events.json"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertTrue(store.loadFailed)
        XCTAssertFalse(store.acceptsWrites)
        XCTAssertFalse(store.hasReadTheLog)
        XCTAssertNil(store.logReadAtLaunch)
        XCTAssertNotNil(store.seenIDs, "set on a frozen log, as before")
        XCTAssertFalse(store.logWasQuarantined)
    }

    // MARK: - Item 242's A11: a locked launch with no log waits for every file it reads (red at the red commit)

    /// A Delete's note sealed beside no log: the launch leaves it as it is, and at the unlock the Delete's entry is
    /// written under the note's ID. It was taken for damaged and removed, so the entry was never written.
    func testALockedLaunchWithNoLogLeavesTheDeletesNoteAndWritesItsEntryAtTheUnlock() throws {
        let note = EventStore.SetAsideDeleteOwed(id: UUID(), log: "events.corrupt-1762520000.json",
                                                 setAsideAt: Date(timeIntervalSince1970: 1_762_520_000),
                                                 at: Date(timeIntervalSinceNow: -60))
        let url = try file(EventStore.setAsideDeletesOwedFileName)
        try JSONEncoder().encode([note]).write(to: url)
        try seal(url)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        _ = engine(on: store)
        store.drainIOForTesting()
        settle(0.2)
        XCTAssertNil(store.logReadAtLaunch, "the signer hears no log read before the unlock")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the sealed note is not taken for damaged")
        XCTAssertEqual(permissions(of: url), 0, "nor written over")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.events.contains { $0.id == note.id } }, timeout: 5),
                      "the Delete's entry, written at the unlock under the note's ID")
    }

    /// The reports owed sealed beside no log: left as they are while the launch waits, and read at the unlock, not set
    /// aside. They were set aside as unreadable, and the reports still owed dropped.
    func testALockedLaunchWithNoLogLeavesTheReportsOwedAndReadsThemAtTheUnlock() throws {
        let url = try file(EventStore.reportsOwedFileName)
        let owed = OwedReportAsWritten(id: UUID(), events: [motionEvent(secondsAgo: 600)], watch: nil)
        try JSONEncoder().encode([owed]).write(to: url)
        try seal(url)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(permissions(of: url), 0, "left as it is")
        XCTAssertEqual(try setAside(named: "reports-owed"), [], "not set aside while the phone is locked")
        XCTAssertNil(store.logReadAtLaunch, "the signer hears no log read before the unlock")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        XCTAssertEqual(try setAside(named: "reports-owed"), [], "read at the unlock, not set aside")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "still owed")
    }

    /// The limit's removals sealed beside no log: left as they are while the launch waits, and read at the unlock with
    /// this phone's key, not set aside. They were set aside as unreadable, and the signer then named those records gone.
    func testALockedLaunchWithNoLogLeavesTheLimitsRemovalsAndReadsThemAtTheUnlock() throws {
        let key = SymmetricKey(size: .bits256)
        switches.limitRemovalsKey = { _ in key }
        let url = try file(EventStore.limitRemovalsFileName)
        try EventStore.limitRemovalsData([UUID(): RecordIdentity(start: nil, kind: nil)], key: key).write(to: url)
        try seal(url)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(permissions(of: url), 0, "left as it is")
        XCTAssertEqual(try setAside(named: "limit-removals"), [], "not set aside while the phone is locked")
        XCTAssertNil(store.logReadAtLaunch, "the signer hears no log read before the unlock")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        XCTAssertEqual(try setAside(named: "limit-removals"), [], "read at the unlock, not set aside")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    /// The seen mark sealed beside no log: not written over while the launch waits, and no restore noted; at the unlock
    /// it is read as it was. It was written again as at a first launch, and a restore noted as owed, so the next launch
    /// pull's records counted as seen.
    func testALockedLaunchWithNoLogLeavesTheSeenMarkAndNotesNoRestore() throws {
        let seenID = UUID()
        let seen = try file(EventStore.seenFileName)
        try JSONEncoder().encode([seenID]).write(to: seen)
        try seal(seen)
        let restore = try file(EventStore.restoreOwedFileName)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(permissions(of: seen), 0, "the sealed seen mark is not written over")
        XCTAssertFalse(FileManager.default.fileExists(atPath: restore.path), "no restore noted on a mark not read")
        XCTAssertNil(store.logReadAtLaunch, "the signer hears no log read before the unlock")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        XCTAssertEqual(store.seenIDs, [seenID], "the mark as it was")
        XCTAssertFalse(FileManager.default.fileExists(atPath: restore.path))
    }

    /// The journal sealed beside no log: the launch waits, and at the unlock the record only the journal names is
    /// brought back. It was passed over, and read again only at the next launch.
    func testALockedLaunchWithNoLogRecoversTheJournalAtTheUnlock() throws {
        let journaled = motionEvent(secondsAgo: 30)
        let journal = try file("events.journal")
        try XCTUnwrap(EventStore.journalLine(for: journaled)).write(to: journal)
        try seal(journal)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertFalse(store.events.contains { $0.id == journaled.id }, "sealed: not read yet")
        XCTAssertNil(store.logReadAtLaunch, "the signer hears no log read before the unlock")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.events.contains { $0.id == journaled.id } }, timeout: 3),
                      "brought back at the unlock")
    }

    /// A guard, green either side: a first launch with nothing on disk does not wait, even when it reads locked. Nothing
    /// is sealed, so a record made then is written at once.
    func testAFirstLaunchWithNothingOnDiskWritesAtOnceEvenWhenItReadsLocked() throws {
        let store = EventStore(protectedDataAvailable: { false }, switchesForTesting: switches)
        XCTAssertTrue(store.acceptsWrites)
        let recorded = motionEvent()
        store.add(recorded)
        XCTAssertTrue(pump(until: { self.idsOnDisk()?.contains(recorded.id) == true }, timeout: 3), "written at once")
    }

    /// A guard, green either side: a launch while the phone is locked, with no log and the journal sealed beside it, and a
    /// record made meanwhile. At the unlock the signer hears an empty log read, so the record is not taken for one the
    /// log held, and the record is written.
    func testALockedLaunchWithNoLogTellsTheSignerAnEmptyLogAndWritesWhatWasRecordedMeanwhile() throws {
        let journal = try file("events.journal")
        try XCTUnwrap(EventStore.journalLine(for: motionEvent(secondsAgo: 30))).write(to: journal)
        try seal(journal)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        let recorded = motionEvent()
        store.add(recorded)
        unlock(phone)
        XCTAssertTrue(pump(until: { self.idsOnDisk()?.contains(recorded.id) == true }, timeout: 3), "written")
        XCTAssertEqual(store.logReadAtLaunch, [], "an empty log read: the record made meanwhile is not one the log held")
    }

    /// A guard, green either side: with no log, a file of the store's that cannot be read while UIKit says the phone is
    /// unlocked is broken, not sealed, and is set aside as before; the store goes on.
    func testWithNoLogAFileUnreadableOnAnUnlockedPhoneIsSetAsideAsBefore() throws {
        let url = try file(EventStore.reportsOwedFileName)
        try Data("[]".utf8).write(to: url)
        try seal(url)
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(try setAside(named: "reports-owed").count, 1, "broken, not sealed: set aside")
        XCTAssertTrue(store.acceptsWrites, "and the store goes on")
    }

    // MARK: - The second inventory's S1: a file read with the log, sealed once the log was read (red at the red commit)

    /// The keys go in the moment after the log is read (a launch just after a lock), and the reports owed, sealed, are not
    /// taken for damaged: the reading waits, and reads them at the unlock. They were set aside.
    func testReportsOwedSealedAfterTheLogWasReadWaitForTheUnlock() throws {
        try plantLog([motionEvent(secondsAgo: 60)])
        let url = try file(EventStore.reportsOwedFileName)
        let owed = OwedReportAsWritten(id: UUID(), events: [motionEvent(secondsAgo: 600)], watch: nil)
        try JSONEncoder().encode([owed]).write(to: url)
        try seal(url)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        XCTAssertEqual(try setAside(named: "reports-owed"), [], "not set aside")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        XCTAssertEqual(try setAside(named: "reports-owed"), [], "read at the unlock")
    }

    /// The limit's removals sealed once the log was read: not set aside; the reading waits, and reads them at the unlock.
    func testTheLimitsRemovalsSealedAfterTheLogWasReadWaitForTheUnlock() throws {
        let key = SymmetricKey(size: .bits256)
        switches.limitRemovalsKey = { _ in key }
        try plantLog([motionEvent(secondsAgo: 60)])
        let url = try file(EventStore.limitRemovalsFileName)
        try EventStore.limitRemovalsData([UUID(): RecordIdentity(start: nil, kind: nil)], key: key).write(to: url)
        try seal(url)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        XCTAssertEqual(try setAside(named: "limit-removals"), [], "not set aside")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        XCTAssertEqual(try setAside(named: "limit-removals"), [], "read at the unlock")
    }

    /// A Delete's note sealed once the log was read: not removed; at the unlock the Delete's entry is written.
    func testADeletesNoteSealedAfterTheLogWasReadWaitsForTheUnlock() throws {
        try plantLog([motionEvent(secondsAgo: 60)])
        let note = EventStore.SetAsideDeleteOwed(id: UUID(), log: "events.corrupt-1762520000.json",
                                                 setAsideAt: Date(timeIntervalSince1970: 1_762_520_000),
                                                 at: Date(timeIntervalSinceNow: -60))
        let url = try file(EventStore.setAsideDeletesOwedFileName)
        try JSONEncoder().encode([note]).write(to: url)
        try seal(url)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        _ = engine(on: store)
        store.drainIOForTesting()
        settle(0.2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "not removed")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.events.contains { $0.id == note.id } }, timeout: 5), "the entry, at the unlock")
    }

    /// The seen mark sealed once the log was read: not written over; at the unlock it is read as it was.
    func testTheSeenMarkSealedAfterTheLogWasReadWaitsForTheUnlock() throws {
        try plantLog([motionEvent(secondsAgo: 60)])
        let seenID = UUID()
        let seen = try file(EventStore.seenFileName)
        try JSONEncoder().encode([seenID]).write(to: seen)
        try seal(seen)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(permissions(of: seen), 0, "not written over")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.seenIDs != nil }, timeout: 3))
        XCTAssertEqual(store.seenIDs, [seenID], "the mark as it was")
    }

    /// The journal sealed once the log was read: the reading waits, and the record only the journal names is brought back
    /// at the unlock. It was passed over until the next launch.
    func testTheJournalSealedAfterTheLogWasReadIsReadAtTheUnlock() throws {
        try plantLog([motionEvent(secondsAgo: 60)])
        let journaled = motionEvent(secondsAgo: 30)
        let journal = try file("events.journal")
        try XCTUnwrap(EventStore.journalLine(for: journaled)).write(to: journal)
        try seal(journal)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.drainIOForTesting()
        unlock(phone)
        XCTAssertTrue(pump(until: { store.events.contains { $0.id == journaled.id } }, timeout: 3),
                      "brought back at the unlock")
    }

    /// A guard, green either side: a log neither read nor set aside stays frozen beside a file read with it that is sealed in
    /// the moment after. Nothing of it is read again in this run, Home's red line stays, and the sealed file is left as it is.
    /// (Sealed before that, the reading waits first: `Item290TakenBackTests`.)
    func testAFrozenLogStaysFrozenBesideASealedFile() throws {
        let root = try root()
        try Data("not json".utf8).write(to: root.appendingPathComponent("events.json"))
        let url = try file(EventStore.reportsOwedFileName)
        try Data("[]".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        switches.afterTheLogIsRead = { try? self.seal(url) }
        let store = EventStore(protectedDataAvailable: { false }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(permissions(of: url), 0, "sealed - a control")
        XCTAssertTrue(store.loadFailed, "frozen, and Home says so")
        XCTAssertFalse(store.acceptsWrites)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the sealed file left as it is")
    }

    // MARK: - Item 224's point 11: no link followed at the log's place (red at the red commit)

    /// A link in the log's place whose file cannot be reached: set aside (the link itself), Home says so, and the next
    /// save writes a fresh log beside it. It was taken for no log, and the first save put a new log in the link's place.
    func testALinkInTheLogsPlaceThatCannotBeReachedIsSetAsideAndSaidOnHome() throws {
        let fm = FileManager.default
        let nowhere = try scratch().appendingPathComponent("events.json")   // never made: the link leads nowhere
        try fm.createSymbolicLink(at: file("events.json"), withDestinationURL: nowhere)
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        XCTAssertTrue(store.logWasQuarantined, "set aside")
        XCTAssertTrue(store.setAsideNotListed, "and not listed: Home says so")
        let shown = try home(store)
        XCTAssertTrue(shown.contains(HomeView.setAsideNotListedNotice), "\(shown)")
        let recorded = motionEvent()
        store.add(recorded)
        XCTAssertTrue(pump(until: { self.idsOnDisk()?.contains(recorded.id) == true }, timeout: 3), "a fresh log")
        let moved = try setAside(named: "events")
        XCTAssertEqual(moved.count, 1)
        XCTAssertTrue(isLink(try file(XCTUnwrap(moved.first))), "the link itself, moved aside")
    }

    /// A link in the log's place whose file can be reached is not read through: it is set aside as one that cannot be,
    /// and the linked file is as it was. It was read through as the log.
    func testALinkInTheLogsPlaceThatCanBeReachedIsSetAsideNotReadThrough() throws {
        let elsewhere = try scratch().appendingPathComponent("events.json")
        let other = motionEvent(secondsAgo: 60)
        let bytes = try JSONEncoder().encode([other])
        try bytes.write(to: elsewhere)
        try FileManager.default.createSymbolicLink(at: file("events.json"), withDestinationURL: elsewhere)
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        XCTAssertFalse(store.events.contains { $0.id == other.id }, "not read through the link")
        XCTAssertTrue(store.setAsideNotListed, "set aside, not listed")
        XCTAssertEqual(try Data(contentsOf: elsewhere), bytes, "the linked file as it was")
    }

    /// A folder in the log's place is set aside at once, even on a launch that reads locked: nothing sealed is a folder.
    /// It waited for the unlock.
    func testAFolderInTheLogsPlaceIsSetAsideAtOnceEvenWhenTheLaunchReadsLocked() throws {
        try FileManager.default.createDirectory(at: file("events.json"), withIntermediateDirectories: true)
        let store = EventStore(protectedDataAvailable: { false }, switchesForTesting: switches)
        XCTAssertTrue(store.setAsideNotListed, "set aside at once, and Home says so")
        XCTAssertTrue(store.acceptsWrites, "a fresh log is written")
    }

    /// A guard, green either side: a folder in the log's place on a launch that reads locked, with the seen mark sealed
    /// beside it. The reading waits for the sealed file, and at the unlock the folder is set aside and Home says so.
    func testAFolderInTheLogsPlaceBesideASealedFileIsSetAsideAtTheUnlockAndSaidOnHome() throws {
        try FileManager.default.createDirectory(at: file("events.json"), withIntermediateDirectories: true)
        let seen = try file(EventStore.seenFileName)
        try JSONEncoder().encode([UUID()]).write(to: seen)
        try seal(seen)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "a sealed file beside it: the reading waits")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        XCTAssertTrue(store.setAsideNotListed, "set aside at the unlock, and Home says so")
        let shown = try home(store)
        XCTAssertTrue(shown.contains(HomeView.setAsideNotListedNotice), "\(shown)")
    }

    /// The launch's sweep, with a link at the folder of captures still being saved that cannot be reached: one of them may
    /// name a photo, so the sweep removes nothing. The link was taken for no folder, and an old photo nothing named went.
    func testALinkAtTheAttachmentsFolderThatCannotBeReachedHoldsTheLaunchSweepBack() throws {
        try plantLog([motionEvent(secondsAgo: 60)])   // a log that reads, so the launch sweeps
        let orphan = try oldPhotoNothingNames()
        try FileManager.default.createSymbolicLink(at: file("MediaAttachments"),
                                                   withDestinationURL: scratch().appendingPathComponent("MediaAttachments"))
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertTrue(FileManager.default.fileExists(atPath: orphan.path), "held back: nothing removed")
    }

    /// The camera's launch sweep asks the same: behind a link at that folder that cannot be reached, which clips the
    /// intents name is not known, so the sweep removes no clip. It answered that none was waiting.
    func testALinkAtTheAttachmentsFolderThatCannotBeReachedIsNotKnownToTheCameraSweep() throws {
        try FileManager.default.createSymbolicLink(at: file("MediaAttachments"),
                                                   withDestinationURL: scratch().appendingPathComponent("MediaAttachments"))
        XCTAssertNil(EventStore.waitingClipNamesClaimedByIntents(in: try root()), "not known: the sweep removes no clip")
    }

    // MARK: - Item 224's point 12: a journal that cannot be read in full is said on Home (red at the red commit)

    /// A journal that cannot be read while UIKit says the phone is unlocked: Home says so at that launch, in the owner's
    /// words, and the journal is not written over. It was passed over without a word.
    func testAJournalThatCannotBeReadIsSaidOnHome() throws {
        try plantLog([motionEvent(secondsAgo: 60)])
        let journal = try file("events.journal")
        try XCTUnwrap(EventStore.journalLine(for: motionEvent(secondsAgo: 30))).write(to: journal)
        try seal(journal)   // unreadable, and UIKit says unlocked: broken, not sealed
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        XCTAssertTrue(store.journalNotReadInFull)
        let shown = try home(store)
        XCTAssertTrue(shown.contains(HomeView.journalNotReadInFullNotice), "\(shown)")
        store.drainIOForTesting()
        XCTAssertEqual(permissions(of: journal), 0, "the journal is not written over")
    }

    /// A line before the last that does not decode: Home says so; the lines that decode are brought back as before.
    func testAJournalLineBeforeTheLastThatDoesNotDecodeIsSaidOnHome() throws {
        try plantLog([])
        let first = motionEvent(secondsAgo: 40), last = motionEvent(secondsAgo: 20)
        var data = try XCTUnwrap(EventStore.journalLine(for: first))
        data.append(Data("not an event\n".utf8))
        data.append(try XCTUnwrap(EventStore.journalLine(for: last)))
        try data.write(to: file("events.journal"))
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        XCTAssertTrue(store.journalNotReadInFull)
        XCTAssertTrue(store.events.contains { $0.id == first.id }, "brought back")
        XCTAssertTrue(store.events.contains { $0.id == last.id }, "brought back")
        let shown = try home(store)
        XCTAssertTrue(shown.contains(HomeView.journalNotReadInFullNotice), "\(shown)")
    }

    /// A guard, green either side: a torn last line, left by an append a power cut interrupted, says nothing.
    func testATornLastJournalLineSaysNothing() throws {
        try plantLog([])
        let first = motionEvent(secondsAgo: 40)
        var data = try XCTUnwrap(EventStore.journalLine(for: first))
        let next = try XCTUnwrap(EventStore.journalLine(for: motionEvent(secondsAgo: 20)))
        data.append(next.prefix(next.count / 2))
        try data.write(to: file("events.journal"))
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        XCTAssertFalse(store.journalNotReadInFull)
        XCTAssertTrue(store.events.contains { $0.id == first.id }, "the whole line brought back")
        let shown = try home(store)
        XCTAssertFalse(shown.contains(HomeView.journalNotReadInFullNotice), "\(shown)")
    }

    /// The owner's words, word for word (2026-11-16: "wording approved").
    func testTheJournalLinesWordsAreTheApprovedOnes() {
        XCTAssertEqual(HomeView.journalNotReadInFullNotice,
                       "The event journal couldn't be read in full - an event recorded just before Malinois last closed "
                       + "may be missing from the log.")
    }

    // MARK: - The settings' canary, read the same way

    /// A link in the canary's place is not followed, even to a file that reads: the settings take it for a canary that
    /// cannot be read, and wait (red at the red commit: it was followed, and its file taken for the canary).
    func testALinkInTheCanarysPlaceIsNotFollowed() throws {
        let readable = try scratch().appendingPathComponent("elsewhere")
        try Data("1".utf8).write(to: readable)
        let canary = try scratch().appendingPathComponent("canary")
        try FileManager.default.createSymbolicLink(at: canary, withDestinationURL: readable)
        AppSettings.canaryURLOverrideForTesting = canary
        XCTAssertEqual(AppSettings.canaryState(), .unreadable)
    }

    /// A guard, green either side: a folder in the canary's place is a canary that cannot be read.
    func testAFolderInTheCanarysPlaceCannotBeRead() throws {
        let canary = try scratch().appendingPathComponent("canary")
        try FileManager.default.createDirectory(at: canary, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canary
        XCTAssertEqual(AppSettings.canaryState(), .unreadable)
    }

    // MARK: - The probe: a reload that finds the log still sealed (green either side)

    /// The app becomes active in the instant before the keys arrive: the reload finds the log still sealed and changes
    /// nothing. The store still waits, its records are only what was recorded meanwhile, nothing is set aside or written
    /// over, the seen mark and the signer still wait; at the unlock the log loads with the record. Each step after the
    /// reading was stopped by its own guard; now the reload stops after the reading.
    func testAReloadThatFindsTheLogStillSealedChangesNothing() throws {
        let earlier = motionEvent(secondsAgo: 60)
        try plantLog([earlier])
        let log = try file("events.json")
        try seal(log)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        let recorded = motionEvent()
        store.add(recorded)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        settle(0.3)
        store.drainIOForTesting()
        XCTAssertFalse(store.acceptsWrites, "still waiting")
        XCTAssertEqual(store.events.map(\.id), [recorded.id], "what was recorded meanwhile, and only that")
        XCTAssertNil(store.seenIDs)
        XCTAssertNil(store.logReadAtLaunch)
        XCTAssertEqual(permissions(of: log), 0, "the sealed log as it was")
        XCTAssertEqual(try setAside(named: "events"), [])
        unlock(phone)
        XCTAssertTrue(pump(until: { Set(store.events.map(\.id)) == [earlier.id, recorded.id] }, timeout: 3),
                      "at the unlock, the log with the record")
    }

    // MARK: - The reader's five answers (pure; added with the fix, where the reader exists)

    /// What the reader takes each kind of thing at a path for, UIKit's answer given (ADR 0090's decision 3): a plain file
    /// reads whatever UIKit says; one whose bytes cannot be read is sealed while UIKit says locked and unreadable once it
    /// says unlocked; a folder, a link to a file that reads and a link that leads nowhere are not plain files, whatever
    /// UIKit says; nothing is nothing.
    func testTheReadersFiveAnswers() throws {
        let plain = try scratch().appendingPathComponent("plain")
        try Data("x".utf8).write(to: plain)
        XCTAssertEqual(ProtectedFile.read(plain, protectedDataAvailable: { false }), .bytes(Data("x".utf8)))
        let sealed = try scratch().appendingPathComponent("sealed")
        try Data("x".utf8).write(to: sealed)
        try seal(sealed)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: sealed.path) }
        XCTAssertEqual(ProtectedFile.read(sealed, protectedDataAvailable: { false }), .sealed)
        XCTAssertEqual(ProtectedFile.read(sealed, protectedDataAvailable: { true }), .unreadable)
        let folder = try scratch().appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(ProtectedFile.read(folder, protectedDataAvailable: { false }), .notAPlainFile)
        let link = try scratch().appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: plain)
        XCTAssertEqual(ProtectedFile.read(link, protectedDataAvailable: { true }), .notAPlainFile, "not followed")
        let missing = try scratch().appendingPathComponent("missing")
        let nowhere = try scratch().appendingPathComponent("nowhere")
        try FileManager.default.createSymbolicLink(at: nowhere, withDestinationURL: missing)
        XCTAssertEqual(ProtectedFile.read(nowhere, protectedDataAvailable: { true }), .notAPlainFile, "not nothing")
        XCTAssertEqual(ProtectedFile.read(missing, protectedDataAvailable: { false }), .nothing)
        // One that can't even be looked at, its folder being closed: not nothing (BACKLOG 290, the audit's 23).
        let closed = try scratch().appendingPathComponent("closed", isDirectory: true)
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        let inside = closed.appendingPathComponent("inside")
        try Data("x".utf8).write(to: inside)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }
        XCTAssertEqual(ProtectedFile.read(inside, protectedDataAvailable: { false }), .sealed, "locked: it waits")
        XCTAssertEqual(ProtectedFile.read(inside, protectedDataAvailable: { true }), .unreadable, "unlocked: broken, not absent")
    }

    /// A storage fault keeps Malinois from even looking at its log: that is not a first launch. While the phone is locked it waits;
    /// unlocked, it says that the log can't be read and writes no new one over it (BACKLOG 290, the audit's 23).
    func testALogThatCannotBeLookedAtIsNotTakenForNoLog() throws {
        try plantLog([motionEvent(secondsAgo: 60)])
        let folder = try root()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)   // open again in tearDown
        let locked = EventStore(protectedDataAvailable: { false }, switchesForTesting: switches)
        XCTAssertFalse(locked.acceptsWrites, "locked: it waits for the unlock")
        XCTAssertFalse(locked.loadFailed, "and says nothing of it yet")
        let unlocked = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        XCTAssertTrue(unlocked.loadFailed, "unlocked: Home says that the log can't be read")
        XCTAssertFalse(unlocked.acceptsWrites, "and nothing is written over it")
    }

    // MARK: - Helpers

    /// The store's own files under the test's folder: made readable and writable again, and the folder too, so that it
    /// can be removed. A folder in a file's place is made searchable again; a link is left as it is.
    nonisolated private static func unsealTheStoresFiles() {
        guard let root = EventStore.rootOverrideForTesting else { return }
        let fm = FileManager.default
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        let names = ["events.json", "events.journal", "reports-owed.json", "limit-removals.json",
                     EventStore.setAsideDeletesOwedFileName, "seen.json", "restore-owed.json"]
        for name in names {
            let path = root.appendingPathComponent(name).path
            switch (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType {
            case .typeRegular?: try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
            case .typeDirectory?: try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            default: break
            }
        }
    }

    /// The reports owed as the store writes them: the same keys as its own private record.
    private struct OwedReportAsWritten: Codable {
        let id: UUID
        let events: [Event]
        let watch: Date?
    }

    private func root() throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func file(_ name: String) throws -> URL { try root().appendingPathComponent(name) }

    /// A folder outside the store's own files, under its folder so that it goes with it.
    private func scratch() throws -> URL {
        let folder = try root().appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A readable log on disk with `events` in it.
    private func plantLog(_ events: [Event]) throws {
        try JSONEncoder().encode(events).write(to: file("events.json"))
    }

    /// Stands in for Data Protection: the file's contents can no longer be read.
    private func seal(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
    }

    /// The keys arrive and UIKit says so: every sealed file can be read again, and the unlock notice is posted.
    private func unlock(_ phone: LockState) {
        Self.unsealTheStoresFiles()
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
    }

    /// A photo nothing names in the store's media folder, two days old: what the launch's sweep removes when it runs.
    private func oldPhotoNothingNames() throws -> URL {
        let media = try root().appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let photo = media.appendingPathComponent(UUID().uuidString + ".jpg")
        try Data([0xFF, 0xD8, 0x01]).write(to: photo)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -2 * 86_400)],
                                              ofItemAtPath: photo.path)
        return photo
    }

    /// The names in the store's folder of what was set aside from the file whose name starts `base`.
    private func setAside(named base: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root().path).filter { $0.hasPrefix(base + ".corrupt-") }
    }

    private func permissions(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
    }

    private func size(of url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
    }

    private func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeSymbolicLink
    }

    /// The ids in the log on disk, or nil while it cannot be read.
    private func idsOnDisk() -> Set<UUID>? {
        guard let url = EventStore.rootOverrideForTesting?.appendingPathComponent("events.json"),
              let data = try? Data(contentsOf: url),
              let events = try? JSONDecoder().decode([Event].self, from: data) else { return nil }
        return Set(events.map(\.id))
    }

    private func motionEvent(secondsAgo: TimeInterval = 0) -> Event {
        let at = Date().addingTimeInterval(-secondsAgo)
        return Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .localOnly)
    }

    /// An engine on `store`, as the screens' rigs make one.
    private func engine(on store: EventStore) -> MonitoringEngine {
        TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store, cloud: CloudExfiltrator(),
                                             camera: FakeCamera(),
                                             timing: EngineCharacterizationTests.fastTiming))
    }

    /// What the real Home shows over `store`.
    private func home(_ store: EventStore) throws -> [String] {
        let settings = AppSettings(alarm: true)
        let cloud = CloudExfiltrator()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        return try shownOnScreen(HomeView()
            .environmentObject(engine).environmentObject(settings).environmentObject(cloud)
            .environmentObject(store)).shown
    }

    /// Spins the main run loop until `condition` is true or `timeout` passes.
    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    /// Spins the main run loop for `seconds`: the wait a test needs when what it checks is that nothing more happens.
    private func settle(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}
