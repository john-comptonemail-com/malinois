//
//  Item247RoundC3Tests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round c3 (the owner, 2026-11-16: "a", on gpt6-astra's look at round c2). Round c2's second part
//  let the copy in memory of any record take its journal line's place at the unlock. Two gaps, both found by that look.
//  GPT-6-c2.1: a pull from iCloud while the reading waits brings this phone's own uploads back as copies from a device
//  (`sourceDevice` set), so a record only the journal has was replaced at the unlock by its own copy from iCloud, where
//  before the line came back first-hand and the merge refused the copy. GPT-6-c2.2: the unlock's reload writes the log
//  with the journal's recovery before it reads the seen mark; if the keys go in between, the reading waits again, and a
//  change made in that second wait to a record made while waiting lost, at the next unlock, to the copy the first reload
//  wrote. Now the store notes which records it made itself while the reading waited, until a reload ends with the
//  reading settled: only their copies in memory take the place of their saved rows, in the journal and in the log, and a
//  wait that begins part-way through a reload leaves them in memory as they are. Guards beside the two red tests: what
//  the reload's own recovery added to such a record before a second wait stays (it would go if the wait dropped the
//  record and the copy from before the reload then took the log's place); and the two deletion safeguards of round c2,
//  reached through a frozen log whose journal is read (the record had said no test could reach them). A plain file with
//  its read permission removed stands in for a sealed one, with UIKit's answer given; `afterTheLogIsReadForTesting`
//  seals the seen mark in the moment after the reload reads the log. Written before the fix; the first two fail at
//  that commit. With the fix, a pure test of which copies in memory are taken for their saved rows.
//

import XCTest
@testable import Malinois

@MainActor
final class Item247RoundC3Tests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem247C3")
    }

    override func tearDown() {
        switches.afterTheLogIsRead = nil
        Self.unsealTheStoresFiles()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - GPT-6-c2.1: a copy from iCloud never takes a journal line's place (red at the red commit)

    /// A record of this phone's that only the journal has (its log write never landed), the log and the journal sealed
    /// at the launch as on a locked phone; while the reading waits, a pull brings the record's own copy back from iCloud.
    /// At the unlock the record is this phone's, first-hand, as the journal has it, in memory and in the log on disk. At
    /// the red commit the copy took the line's place.
    func testACopyFromICloudOfARecordOnlyTheJournalHasDoesNotTakeItsPlace() throws {
        try plantLog([incident(secondsAgo: 120)])
        let start = wholeSecond(secondsAgo: 60)
        let journaled = Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion],
                              cloudSyncState: .synced)
        let journal = try file("events.journal")
        try XCTUnwrap(EventStore.journalLine(for: journaled)).write(to: journal)
        Self.seal(try file("events.json"))
        Self.seal(journal)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        var copy = journaled
        copy.sourceDevice = "Owner's iPhone"   // as the pull names it: this phone's own upload
        copy.endDate = start.addingTimeInterval(9)
        store.mergeFromCloud([copy])
        XCTAssertTrue(store.events.contains { $0.id == journaled.id }, "the copy in memory while the reading waits")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        let held = try XCTUnwrap(store.events.first { $0.id == journaled.id })
        XCTAssertFalse(held.isMirrored, "this phone's record, in memory")
        XCTAssertEqual(held.endDate, journaled.endDate, "as the journal has it")
        let onDisk = try XCTUnwrap(try logOnDisk().first { $0.id == journaled.id })
        XCTAssertFalse(onDisk.isMirrored, "and in the log on disk")
        XCTAssertEqual(onDisk.endDate, journaled.endDate)
    }

    // MARK: - GPT-6-c2.2: a change in a second wait after the reload wrote the record (red at the red commit)

    /// The log sealed at the launch and a record made meanwhile. At the unlock the reload reads the log, the journal's
    /// recovery writes the record into the log, and the keys go before the seen mark is read: the reading waits again.
    /// The record is updated in that second wait (a later end time). At the next unlock the update is there, in memory and
    /// in the log on disk. At the red commit the copy the first reload wrote won.
    func testAChangeInASecondWaitAfterTheReloadWroteTheRecordIsThereAfterTheUnlock() throws {
        let launched = try launchWaitingWithASeenMark()
        let start = wholeSecond(secondsAgo: 0)
        var recorded = Event(startDate: start, endDate: start, triggeredSensors: [.motion], cloudSyncState: .pending)
        launched.store.add(recorded)
        try unlockAndLoseTheKeysBeforeTheSeenMarkIsRead(launched)
        XCTAssertTrue(try logOnDisk().contains { $0.id == recorded.id }, "the first reload wrote the record")
        recorded.endDate = start.addingTimeInterval(42)
        launched.store.update(recorded)
        unlock(launched.phone)
        XCTAssertTrue(pump(until: { launched.store.acceptsWrites }, timeout: 3))
        launched.store.drainIOForTesting()
        XCTAssertEqual(launched.store.events.first { $0.id == recorded.id }?.endDate, recorded.endDate, "in memory")
        XCTAssertEqual(try logOnDisk().first { $0.id == recorded.id }?.endDate, recorded.endDate, "and on disk")
    }

    /// Pure, with the fix: of what was in memory when the reading began again, only the records this phone made itself
    /// while it waited, and never a copy from iCloud under one's ID.
    func testOnlyWhatThisPhoneMadeWhileWaitingIsTakenForItsSavedRows() {
        let made = motionEvent(), other = motionEvent()
        var copy = motionEvent()
        copy.sourceDevice = "Owner's iPhone"
        let out = EventStore.copiesMadeWhileWaiting([made, other, copy], made: [made.id, copy.id])
        XCTAssertEqual(out.map(\.id), [made.id], "the record made here; not one made elsewhere, nor a copy from iCloud")
    }

    // MARK: - Guards (green either side)

    /// What the reload's own recovery added to a record made while waiting (a photo whose save the record had not taken
    /// yet, attached from its attachment file, which the write that names it then retires) stays through a second wait:
    /// at the next unlock the record still names the photo, in memory and on disk. It would go if that wait dropped the
    /// record and its copy from before the reload then took the log's row's place.
    func testWhatTheReloadAddedToARecordMadeWhileWaitingStaysThroughASecondWait() throws {
        let launched = try launchWaitingWithASeenMark()
        let start = wholeSecond(secondsAgo: 0)
        let recorded = Event(startDate: start, endDate: start, triggeredSensors: [.motion], cloudSyncState: .pending)
        launched.store.add(recorded)
        let photo = try plantAnAttachment(for: recorded)
        try unlockAndLoseTheKeysBeforeTheSeenMarkIsRead(launched)
        XCTAssertEqual(try logOnDisk().first { $0.id == recorded.id }?.mediaFilename, photo.name,
                       "the reload attached the photo and wrote it")
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.intent.path), "and the write retired its attachment file")
        unlock(launched.phone)
        XCTAssertTrue(pump(until: { launched.store.acceptsWrites }, timeout: 3))
        launched.store.drainIOForTesting()
        XCTAssertEqual(launched.store.events.first { $0.id == recorded.id }?.mediaFilename, photo.name, "in memory")
        XCTAssertEqual(try logOnDisk().first { $0.id == recorded.id }?.mediaFilename, photo.name, "and on disk")
    }

    /// A log that can be neither read nor set aside (frozen), and a journal that can be read, with more records than the
    /// count limit: the recovery brings them into memory and the limit takes the oldest, whose photo stays, since no write
    /// dropped its name (round c2's deletion owed when no write was made; the record had said no test could reach it).
    func testAFrozenLogsJournalRecoveryDeletesNoPhotoTheCountLimitTakes() throws {
        let root = try root()
        let oldest = try incidentWithAPhoto(secondsAgo: 86_400)
        let newer = (0..<EventStore.maxIncidentEvents).map { incident(secondsAgo: Double(EventStore.maxIncidentEvents - $0)) }
        let lines = try ([oldest.event] + newer).reduce(into: Data()) { $0.append(try XCTUnwrap(EventStore.journalLine(for: $1))) }
        try lines.write(to: file("events.journal"))
        try freezeTheLog(in: root)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertTrue(store.loadFailed, "frozen")
        XCTAssertFalse(store.events.contains { $0.id == oldest.event.id }, "the limit took the oldest out of memory")
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldest.photo.path), "its photo stays: no write dropped its name")
    }

    /// A frozen store whose journal brought back a record with a photo over the media budget: an add schedules the byte
    /// limit's pass, which waits for a reading that has settled, so the record still names its photo (round c2's wait of
    /// the byte pass; the record had said no test could reach it).
    func testAFrozenStoresByteLimitPassClearsNoPhotosName() throws {
        let root = try root()
        let held = try incidentWithAPhoto(secondsAgo: 3_600)
        try XCTUnwrap(EventStore.journalLine(for: held.event)).write(to: file("events.journal"))
        try freezeTheLog(in: root)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        XCTAssertTrue(store.loadFailed, "frozen")
        XCTAssertTrue(store.events.contains { $0.id == held.event.id }, "the journal brought it back")
        store.mediaBudgetForTesting = 8   // the photo is 16 bytes, over it
        store.add(motionEvent())
        settle(1)
        store.drainIOForTesting()
        XCTAssertEqual(store.events.first { $0.id == held.event.id }?.mediaFilename, held.photo.lastPathComponent,
                       "the record still names its photo")
        XCTAssertTrue(FileManager.default.fileExists(atPath: held.photo.path), "and the photo stays")
    }

    // MARK: - Helpers

    /// A store launched while the phone reads as locked, and the phone's answer.
    @MainActor
    private struct Launched {
        let store: EventStore
        let phone: LockState
    }

    /// The log (one earlier record) sealed at the launch, a seen mark beside it, so that the reading waits; at the unlock
    /// the reload reads the seen mark last of the files it reads.
    private func launchWaitingWithASeenMark() throws -> Launched {
        try plantLog([incident(secondsAgo: 120)])
        try JSONEncoder().encode([UUID()]).write(to: file(EventStore.seenFileName))
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        return Launched(store: store, phone: phone)
    }

    /// The unlock, with the seen mark sealed and the keys gone again in the moment after the reload reads the log: the
    /// reload's journal recovery writes the log, then its read of the seen mark finds it sealed, and the reading waits
    /// again. Returns once it waits, every queued write done.
    private func unlockAndLoseTheKeysBeforeTheSeenMarkIsRead(_ launched: Launched) throws {
        let seen = try file(EventStore.seenFileName)
        let phone = launched.phone
        switches.afterTheLogIsRead = {
            Self.seal(seen)
            phone.unlocked = false   // the keys go again
        }
        unlock(phone)
        XCTAssertTrue(pump(until: { !phone.unlocked }, timeout: 3), "the reload read the log, and the keys went")
        switches.afterTheLogIsRead = nil
        settle(0.3)
        launched.store.drainIOForTesting()
        XCTAssertFalse(launched.store.acceptsWrites, "the reading waits again")
    }

    /// A photo of `event`'s saved under a name the store gives, with the attachment file a save leaves before the record
    /// takes it: what the attachments' recovery attaches to a record that does not name it yet.
    private func plantAnAttachment(for event: Event) throws -> (name: String, intent: URL) {
        let stem = UUID().uuidString
        let name = stem + ".jpg"
        let media = try root().appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data(count: 64).write(to: media.appendingPathComponent(name))
        let folder = try root().appendingPathComponent("MediaAttachments", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let intent = folder.appendingPathComponent(stem + ".json")
        try JSONEncoder().encode(AttachmentAsWritten(eventID: event.id, startDate: event.startDate, secondary: false,
                                                     camera: "front", duration: nil, filename: name, byteCount: 64))
            .write(to: intent)
        return (name, intent)
    }

    /// The attachment file as the store writes it: the same keys as its own private record.
    private struct AttachmentAsWritten: Codable {
        var version = 1
        let eventID: UUID
        let startDate: Date
        let secondary: Bool
        let camera: String
        let duration: Double?
        let filename: String
        let byteCount: Int64
    }

    /// A log that does not decode, and the store's folder refusing the move that would set it aside: the log is frozen.
    /// The media folder is made first, and stays writable.
    private func freezeTheLog(in root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Media", isDirectory: true),
                                                withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: root.appendingPathComponent("events.json"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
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

    private func logOnDisk() throws -> [Event] {
        try JSONDecoder().decode([Event].self, from: Data(contentsOf: file("events.json")))
    }

    /// A date on a whole second, `secondsAgo` before now: it reads back from JSON exactly.
    private func wholeSecond(secondsAgo: TimeInterval) -> Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - secondsAgo).rounded(.down))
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
