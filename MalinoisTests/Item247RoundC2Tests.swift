//
//  Item247RoundC2Tests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round c2 (the owner, 2026-11-16: "do as you recommend", on gpt6-astra's look at round c; ADR 0090,
//  amended). Round c's wait when a file read with the log is sealed once the log was read left the log's records in
//  memory while the reading waited, which no earlier path did; a sealed log waited with only what was recorded meanwhile,
//  and two older paths rely on that. GPT-6-c1: the limits (the byte limit's pass, the count limit's trim at an add)
//  cleared those records' media names in memory, wrote nothing while the reading waited, and deleted the files, the log
//  on disk still naming them. GPT-6-c2: the unlock's reconciliation, the cloud merge, prefers the disk's row of a record
//  of this phone's, so a change made to a loaded record while waiting was undone. Now the reading never waits with the
//  log's records in memory: the files read with the log are looked at before its records are used, and a file found
//  sealed later in the reading drops what was read. Guards: the restore note sealed alone (gpt6-astra's note), the reset
//  of `isReadingHistory` when a reload finds the log still sealed (GLM 5.3's note), and a copy of one of the log's
//  records that arrives while the reading waits. A plain file with its read permission removed stands in for a sealed
//  one, with UIKit's answer given; `switches.afterTheLogIsRead`, which changes no behaviour, seals a file in
//  the moment after the log is read, as the keys going then would, one test for each file read after it. Written before
//  the fix; the first nine fail at that commit.
//
//  The second part (the owner, 2026-11-16: "1a", after the owner's chain c3 stopped on the first of its tests, written
//  as a guard): a record made while the reading waits goes into the journal as it is added, and what changes it
//  afterwards (an upload's completion, an update) waits for a write of the log. The unlock's reload read the journal
//  back, and its merge, which prefers the disk's copy of a record of this phone's, put the record back as it was added.
//  Older than 1.14. Its two tests fail at the second red commit; the guard beside them, a copy of one of the log's
//  records arriving meanwhile, passes on both sides. With the fix, a pure test of the journal's lines it brings back.
//

import CryptoKit
import XCTest
@testable import Malinois

@MainActor
final class Item247RoundC2Tests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem247C2")
    }

    override func tearDown() {
        switches.afterTheLogIsRead = nil
        Self.unsealTheStoresFiles()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - GPT-6-c1: no limit deletes what the log on disk names while the reading waits (red at the red commit)

    /// The byte limit's pass, with the log read and the reports owed sealed beside it: none of the log's records is in
    /// memory while the reading waits, so the pass removes none of their photos. It cleared the photo's name in memory,
    /// wrote nothing, and deleted the photo, the log on disk still naming it.
    func testTheByteLimitDeletesNoPhotoTheLogNamesWhileTheReadingWaits() throws {
        let old = try incidentWithAPhoto(secondsAgo: 3_600)
        try plantLog([old.event])
        try sealReportsOwed()
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        store.mediaBudgetForTesting = 8   // the photo is 16 bytes, over it
        store.add(motionEvent())
        settle(1)
        store.drainIOForTesting()
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.photo.path), "the photo the log on disk names stays")
        XCTAssertTrue(try logOnDiskNames(old.photo.lastPathComponent), "and the log on disk still names it")
    }

    /// The count limit's trim at an add, with a full log read and the reports owed sealed beside it: the oldest record's
    /// photo stays. The trim took the oldest record out of memory, wrote nothing, and deleted its photo.
    func testTheCountLimitDeletesNoPhotoTheLogNamesWhileTheReadingWaits() throws {
        let oldest = try incidentWithAPhoto(secondsAgo: 86_400)
        let newer = (0..<(EventStore.maxIncidentEvents - 1)).map { incident(secondsAgo: Double($0 + 1)) }
        try plantLog(newer + [oldest.event])   // newest first, the oldest last
        try sealReportsOwed()
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        store.add(motionEvent())
        store.drainIOForTesting()
        settle(0.3)
        store.drainIOForTesting()
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldest.photo.path), "the oldest record's photo stays")
    }

    // MARK: - GPT-6-c2: no record read from the log is in memory while the reading waits (red at the red commit)

    /// The log read and the reports owed sealed beside it: while the reading waits, none of the log's records is in
    /// memory, so nothing can change one only for the unlock's merge to undo the change, and the signer hears no log read
    /// before the reading settles; at the unlock they are read.
    func testWhileTheReadingWaitsNoRecordOfTheLogIsInMemory() throws {
        let earlier = incident(secondsAgo: 60)
        try plantLog([earlier])
        try sealReportsOwed()
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        XCTAssertFalse(store.events.contains { $0.id == earlier.id }, "with none of the log's records in memory")
        XCTAssertNil(store.logReadAtLaunch, "and the signer hears no log read before the unlock")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.events.contains { $0.id == earlier.id } }, timeout: 3), "read at the unlock")
    }

    /// The reports owed sealed in the moment after the log is read at the launch (the keys going then): the reading waits
    /// and drops what it read; at the unlock everything is read again.
    func testAFileSealedJustAfterTheLogIsReadDropsWhatWasRead() throws {
        let earlier = incident(secondsAgo: 60)
        try plantLog([earlier])
        let owed = try file("reports-owed.json")
        try Data("[]".utf8).write(to: owed)
        let phone = LockState()
        switches.afterTheLogIsRead = { Self.seal(owed) }
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        switches.afterTheLogIsRead = nil
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        XCTAssertFalse(store.events.contains { $0.id == earlier.id }, "and has dropped what it read")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.events.contains { $0.id == earlier.id } }, timeout: 3), "read again at the unlock")
    }

    /// The limit's removals sealed in the moment after the log is read: the reading waits, drops what it read, and leaves
    /// the file as it is; at the unlock it is read, not set aside.
    func testTheLimitsRemovalsSealedJustAfterTheLogIsReadDropWhatWasRead() throws {
        let key = SymmetricKey(size: .bits256)
        switches.limitRemovalsKey = { _ in key }
        let earlier = incident(secondsAgo: 60)
        try plantLog([earlier])
        let removals = try file(EventStore.limitRemovalsFileName)
        try EventStore.limitRemovalsData([UUID(): RecordIdentity(start: nil, kind: nil)], key: key).write(to: removals)
        let launched = try launchSealingJustAfterTheLogIsRead(removals)
        XCTAssertFalse(launched.events.contains { $0.id == earlier.id }, "what was read dropped")
        XCTAssertTrue(try setAside(named: "limit-removals").isEmpty, "the file not set aside")
        unlock(launched.phone)
        XCTAssertTrue(pump(until: { launched.store.events.contains { $0.id == earlier.id } }, timeout: 3))
        launched.store.drainIOForTesting()
        XCTAssertTrue(try setAside(named: "limit-removals").isEmpty, "read at the unlock")
    }

    /// A Delete's note sealed in the moment after the log is read: the reading waits, drops what it read, and leaves the
    /// note; at the unlock the Delete's entry is written.
    func testADeletesNoteSealedJustAfterTheLogIsReadDropsWhatWasRead() throws {
        let earlier = incident(secondsAgo: 60)
        try plantLog([earlier])
        let note = EventStore.SetAsideDeleteOwed(id: UUID(), log: "events.corrupt-1762520000.json",
                                                 setAsideAt: Date(timeIntervalSince1970: 1_762_520_000),
                                                 at: Date(timeIntervalSinceNow: -60))
        let notes = try file(EventStore.setAsideDeletesOwedFileName)
        try JSONEncoder().encode([note]).write(to: notes)
        let launched = try launchSealingJustAfterTheLogIsRead(notes)
        _ = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: launched.store, cloud: CloudExfiltrator(),
                                                 camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .free),
                                                 timing: EngineCharacterizationTests.fastTiming))
        XCTAssertFalse(launched.events.contains { $0.id == earlier.id }, "what was read dropped")
        XCTAssertTrue(FileManager.default.fileExists(atPath: notes.path), "the note left as it is")
        unlock(launched.phone)
        XCTAssertTrue(pump(until: { launched.store.events.contains { $0.id == note.id } }, timeout: 5),
                      "the Delete's entry, at the unlock")
    }

    /// The seen mark sealed in the moment after the log is read: the reading waits, drops what it read, and does not
    /// write over the mark; at the unlock it is read as it was.
    func testTheSeenMarkSealedJustAfterTheLogIsReadDropsWhatWasRead() throws {
        let earlier = incident(secondsAgo: 60)
        try plantLog([earlier])
        let seenID = UUID()
        let seen = try file(EventStore.seenFileName)
        try JSONEncoder().encode([seenID]).write(to: seen)
        let launched = try launchSealingJustAfterTheLogIsRead(seen)
        XCTAssertFalse(launched.events.contains { $0.id == earlier.id }, "what was read dropped")
        XCTAssertEqual(permissions(of: seen), 0, "the mark not written over")
        unlock(launched.phone)
        XCTAssertTrue(pump(until: { launched.store.seenIDs != nil }, timeout: 3))
        XCTAssertEqual(launched.store.seenIDs, [seenID], "read as it was at the unlock")
    }

    /// The journal sealed in the moment after the log is read: the reading waits and drops what it read; at the unlock
    /// the record only the journal names is brought back.
    func testTheJournalSealedJustAfterTheLogIsReadDropsWhatWasRead() throws {
        let earlier = incident(secondsAgo: 60)
        try plantLog([earlier])
        let journaled = motionEvent()
        let journal = try file("events.journal")
        try XCTUnwrap(EventStore.journalLine(for: journaled)).write(to: journal)
        let launched = try launchSealingJustAfterTheLogIsRead(journal)
        XCTAssertFalse(launched.events.contains { $0.id == earlier.id }, "what was read dropped")
        unlock(launched.phone)
        XCTAssertTrue(pump(until: { launched.store.events.contains { $0.id == journaled.id } }, timeout: 3),
                      "brought back at the unlock")
        XCTAssertTrue(launched.store.events.contains { $0.id == earlier.id })
    }

    /// The same at the unlock's reload: the log sealed at the launch and a record made meanwhile; at the unlock, the
    /// reports owed sealed again in the moment after the log is read. The reading waits again, with what was read dropped
    /// and the record made meanwhile still in memory; at the next unlock both are there.
    func testAFileSealedJustAfterTheReloadReadsTheLogDropsWhatWasReadAndNotWhatWasRecorded() throws {
        let earlier = incident(secondsAgo: 60)
        try plantLog([earlier])
        Self.seal(try file("events.json"))
        let owed = try file("reports-owed.json")
        try Data("[]".utf8).write(to: owed)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        let recorded = motionEvent()
        store.add(recorded)
        switches.afterTheLogIsRead = {
            Self.seal(owed)
            phone.unlocked = false   // the keys go again
        }
        unlock(phone)
        XCTAssertTrue(pump(until: { !phone.unlocked }, timeout: 3), "the reload read the log, and the keys went")
        switches.afterTheLogIsRead = nil
        settle(0.3)
        XCTAssertFalse(store.acceptsWrites, "the reading waits again")
        XCTAssertEqual(store.events.map(\.id), [recorded.id], "what was read dropped, what was recorded meanwhile still there")
        unlock(phone)
        XCTAssertTrue(pump(until: { Set(store.events.map(\.id)) == [earlier.id, recorded.id] }, timeout: 3),
                      "at the next unlock, both")
    }

    // MARK: - A record made while the reading waits has its later changes after the unlock (red at the second red commit)

    /// A record made while the reading waits, then changed (its upload completed), has the change after the unlock, in
    /// memory and in the log on disk. The change waited for a write of the log; the unlock read the journal's line back,
    /// the record as it was added, and the merge preferred it (the owner's "1a").
    func testARecordMadeWhileWaitingHasItsChangeAfterTheUnlock() throws {
        try plantLog([incident(secondsAgo: 60)])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        let recorded = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending)
        store.add(recorded)
        store.setSyncState(.synced, for: recorded.id)
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        XCTAssertEqual(store.events.first { $0.id == recorded.id }?.cloudSyncState, .synced, "in memory")
        let onDisk = try JSONDecoder().decode([Event].self, from: Data(contentsOf: file("events.json")))
        XCTAssertEqual(onDisk.first { $0.id == recorded.id }?.cloudSyncState, .synced, "and on disk")
    }

    /// A record made while the reading waits, then updated (a later end time, as when its incident ends), has the update
    /// after the unlock, in memory and in the log on disk.
    func testAnUpdateMadeWhileWaitingIsThereAfterTheUnlock() throws {
        try plantLog([incident(secondsAgo: 60)])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        let start = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        var recorded = Event(startDate: start, endDate: start, triggeredSensors: [.motion], cloudSyncState: .pending)
        store.add(recorded)
        recorded.endDate = start.addingTimeInterval(42)
        store.update(recorded)
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        XCTAssertEqual(store.events.first { $0.id == recorded.id }?.endDate, recorded.endDate, "in memory")
        let onDisk = try JSONDecoder().decode([Event].self, from: Data(contentsOf: file("events.json")))
        XCTAssertEqual(onDisk.first { $0.id == recorded.id }?.endDate, recorded.endDate, "and on disk")
    }

    /// Pure, with the fix: the journal's lines to bring back, a line of a record made while the reading waited taken as
    /// that record is in memory, the others as they are, in the lines' order, and nothing added for a record with no line.
    func testTheJournalsLinesTakeTheCopiesMadeWhileWaiting() {
        let first = motionEvent(), second = motionEvent(), noLine = motionEvent()
        var secondNow = second
        secondNow.cloudSyncState = .synced
        let out = EventStore.rows([first, second], takingTheCopiesMadeWhileWaiting: [secondNow, noLine])
        XCTAssertEqual(out.map(\.id), [first.id, second.id], "the lines' records, in their order, none added")
        XCTAssertEqual(out.map(\.cloudSyncState), [.localOnly, .synced], "the second as it is in memory")
        XCTAssertEqual(EventStore.rows([first], takingTheCopiesMadeWhileWaiting: []).map(\.id), [first.id],
                       "with nothing made while waiting, the lines as they are")
    }

    // MARK: - Guards (green either side)

    /// With no log, the restore note sealed alone makes the reading wait before the signer hears a log read; at the unlock
    /// the note is read as it was (gpt6-astra's note on round c: no test sealed it alone).
    func testTheRestoreNoteSealedAloneMakesALaunchWithNoLogWait() throws {
        let since = Date(timeIntervalSince1970: 1_762_000_000)
        let note = try file(EventStore.restoreOwedFileName)
        try JSONEncoder().encode(RestoreOwedAsWritten(since: since)).write(to: note)
        Self.seal(note)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        XCTAssertNil(store.logReadAtLaunch, "before the signer hears a log read")
        XCTAssertEqual(permissions(of: note), 0, "the note left as it is")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        XCTAssertEqual(store.restoreOwedSince, since, "read as it was at the unlock")
    }

    /// A reload that finds the log still sealed ends the reading of history, so the watch relay does not stay silent
    /// (GLM 5.3's note on round c: no mutation reached the early return's reset).
    func testAReloadThatFindsTheLogStillSealedEndsTheHistoryReading() throws {
        try plantLog([incident(secondsAgo: 60)])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        settle(0.3)
        XCTAssertFalse(store.acceptsWrites, "still waiting")
        XCTAssertFalse(store.isReadingHistory, "the reading of history ended with the reload")
    }

    /// A copy of one of the log's records that arrives while the reading waits (a pull from iCloud: none of the log's
    /// records is in memory then) does not replace the log's record at the unlock. Only a record the log does not have,
    /// made while the reading waited, is taken as it is in memory.
    func testACopyOfALogRecordThatArrivesWhileWaitingDoesNotReplaceItAtTheUnlock() throws {
        let at = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) - 60)
        let logged = Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced)
        try plantLog([logged])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        var copy = logged
        copy.endDate = at.addingTimeInterval(42)
        store.merge([copy])
        XCTAssertTrue(store.events.contains { $0.id == logged.id }, "the copy in memory while the reading waits")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        XCTAssertEqual(store.events.first { $0.id == logged.id }?.endDate, at, "the log's record, in memory")
        let onDisk = try JSONDecoder().decode([Event].self, from: Data(contentsOf: file("events.json")))
        XCTAssertEqual(onDisk.first { $0.id == logged.id }?.endDate, at, "and on disk")
    }

    /// Another of the owner's devices raises an alarm while this phone is locked and its log still waits for the unlock. After the
    /// unlock the alarm is in the log, beside the log's own record, in memory and on disk (BACKLOG 290, the audit's 22).
    func testAnotherDevicesRecordThatArrivesWhileWaitingIsInTheLogAfterTheUnlock() throws {
        let logged = incident(secondsAgo: 60)
        try plantLog([logged])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "the reading waits - a control")
        let at = Date().addingTimeInterval(-30)
        let theirs = Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced, sourceDevice: "iPad mini")
        store.mergeFromCloud([theirs])
        XCTAssertTrue(store.events.contains { $0.id == theirs.id }, "in memory while the reading waits - a control")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3), "read at the unlock - a control")
        store.drainIOForTesting()
        XCTAssertEqual(Set(store.events.map(\.id)), [theirs.id, logged.id], "in the log, beside its own record")
        let onDisk = try JSONDecoder().decode([Event].self, from: Data(contentsOf: file("events.json")))
        XCTAssertEqual(Set(onDisk.map(\.id)), [theirs.id, logged.id], "and on disk")
    }

    // MARK: - Helpers

    /// A store launched while the phone reads as locked, and the phone's answer.
    @MainActor
    private struct Launched {
        let store: EventStore
        let phone: LockState
        var events: [Event] { store.events }
    }

    /// A launch while the phone reads as locked, the log readable, with `url` sealed in the moment after the log is read
    /// (the hook stands in for the keys going then); the reading then waits.
    private func launchSealingJustAfterTheLogIsRead(_ url: URL) throws -> Launched {
        let phone = LockState()
        switches.afterTheLogIsRead = { Self.seal(url) }
        defer { switches.afterTheLogIsRead = nil }
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        return Launched(store: store, phone: phone)
    }

    /// The names in the store's folder of what was set aside from the file whose name starts `base`.
    private func setAside(named base: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root().path).filter { $0.hasPrefix(base + ".corrupt-") }
    }

    /// The restore note as the store writes it: the same key as its own private record.
    private struct RestoreOwedAsWritten: Codable {
        let since: Date
    }

    /// The store's own files under the test's folder made readable again, and the folder too, so that it can be removed.
    nonisolated private static func unsealTheStoresFiles() {
        guard let root = EventStore.rootOverrideForTesting else { return }
        let fm = FileManager.default
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        for name in ["events.json", "events.journal", "reports-owed.json", "limit-removals.json",
                     EventStore.setAsideDeletesOwedFileName, "seen.json", "restore-owed.json"] {
            let path = root.appendingPathComponent(name).path
            if (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeRegular {
                try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
            }
        }
    }

    /// Stands in for Data Protection: the file's contents can no longer be read.
    nonisolated private static func seal(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
    }

    /// The keys arrive and UIKit says so: every sealed file can be read again, and the unlock notice is posted.
    private func unlock(_ phone: LockState) {
        Self.unsealTheStoresFiles()
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
    }

    private func root() throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func file(_ name: String) throws -> URL { try root().appendingPathComponent(name) }

    private func plantLog(_ events: [Event]) throws {
        try JSONEncoder().encode(events).write(to: file("events.json"))
    }

    /// Reports owed of none, sealed beside the log.
    private func sealReportsOwed() throws {
        let owed = try file("reports-owed.json")
        try Data("[]".utf8).write(to: owed)
        Self.seal(owed)
    }

    /// An incident of this phone's, uploaded, `secondsAgo` old.
    private func incident(secondsAgo: TimeInterval) -> Event {
        let at = Date().addingTimeInterval(-secondsAgo)
        return Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced)
    }

    /// An uploaded incident with a 16-byte photo in the store's media folder, under a name the store gives.
    private func incidentWithAPhoto(secondsAgo: TimeInterval) throws -> (event: Event, photo: URL) {
        var event = incident(secondsAgo: secondsAgo)
        let name = UUID().uuidString + ".jpg"
        event.mediaFilename = name
        let media = try root().appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let photo = media.appendingPathComponent(name)
        try Data(count: 16).write(to: photo)
        return (event, photo)
    }

    private func logOnDiskNames(_ name: String) throws -> Bool {
        let onDisk = try JSONDecoder().decode([Event].self, from: Data(contentsOf: file("events.json")))
        return onDisk.contains { $0.storedMediaNames.contains(name) }
    }

    private func permissions(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
    }

    private func motionEvent() -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .localOnly)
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
