//
//  Item290TakenBackTests.swift
//  MalinoisTests
//
//  A damaged event log is set aside whole, and what can be read of it goes back into the event log in the same start (ADR 0078). Until 1.18 one damaged entry took all
//  others out of the log: those that waited for iCloud never went, and every later evidence ZIP named them all as gone. What the signer says of it is in Item90SignerTests,
//  and what a start says of a session whose "disarmed" is in such a log in Item290PowerCutTests. Written before the change, red at that commit unless marked a guard.
//

import XCTest
import SwiftUI
@testable import Malinois

/// A log as it is saved, with a quotation mark gone in some of its records: it doesn't decode as a whole, and the others do.
enum Item290Damage {
    static func log(_ log: [Event], at places: Set<Int>) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys   // a record's text is the same each time
        let texts = try log.enumerated().map { place, event -> String in
            let text = try XCTUnwrap(String(bytes: try encoder.encode(event), encoding: .utf8))
            return places.contains(place) ? text.replacing("\"startDate\":", with: "startDate\":", maxReplacements: 1) : text
        }
        let data = Data(("[" + texts.joined(separator: ",") + "]").utf8)
        if !places.isEmpty { XCTAssertThrowsError(try StoredJSON.decode([Event].self, from: data), "a control: such a log is set aside") }
        return data
    }
}

@MainActor
final class Item290TakenBackTests: XCTestCase {
    private let switches = EventStore.SwitchesForTesting()
    // Set in setUp and emptied in tearDown, on the main thread as every test.
    nonisolated(unsafe) private var root: URL!, waiting: URL!
    nonisolated(unsafe) private var stores: [EventStore] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290TakenBack")
        root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        waiting = root.appendingPathComponent("Waiting", isDirectory: true)
        try FileManager.default.createDirectory(at: waiting, withIntermediateDirectories: true)
        switches.pendingClipsFolder = waiting
    }

    override func tearDown() {
        // What a finished save tells its store comes on the main thread: here, and not in the next test. A log that is set aside there in the same second has the same name.
        let stores = stores
        MainActor.assumeIsolated {
            stores.forEach { $0.drainIOForTesting() }
            // On a Mac with much else to do it isn't ready yet as the save is over. A store whose saves are refused waits in vain, and not for long.
            _ = Item290ArmedRig.pump(until: { !stores.contains { $0.whatWasTakenBackIsUnsaved } }, timeout: 1)
            Item290ArmedRig.letRunWhatIsReady()
        }
        TestIsolation.tearDown(draining: stores)
        self.stores = []
        super.tearDown()
    }

    /// Five entries, the second damaged. The four others are in the log and in its file, in their order and as they were: one still waits for iCloud, one stays on this
    /// iPhone, one is another device's. The damaged file is kept whole, and Home says how many parts couldn't be read. Red: an empty log.
    func testOneDamagedEntryCostsItselfAlone() async throws {
        var log = log(5)
        log[2].cloudSyncState = .pending
        log[3].keptLocal = true
        log[4].sourceDevice = "Desk iPhone"
        let bytes = try Item290Damage.log(log, at: [1])
        let store = try opened(bytes)
        let kept = [log[0], log[2], log[3], log[4]]
        XCTAssertEqual(store.events, kept)
        XCTAssertTrue(store.logWasQuarantined)
        XCTAssertEqual(try store.setAsideLogs.map { try Data(contentsOf: $0.url) }, [bytes], "the file as it was")
        store.drainIOForTesting()
        XCTAssertEqual(try saved(), kept)
        await eventually { !store.logsReadInPart.isEmpty }
        XCTAssertEqual(home(store), ["Malinois couldn't read 1 part of the event log, and entries may be missing there. What it could read is kept. "
                                     + "The log as it was is at the top of the Event Log."])

        let next = self.store()
        XCTAssertEqual(next.events, kept, "and at the next start")
        XCTAssertFalse(next.logWasQuarantined)
        XCTAssertEqual(home(next), home(store))
    }

    /// Three parts; and Home's older words where more than one log is kept, and once the log is deleted none. Its screen says what became of the entries. Red: the older
    /// words for one log alone.
    func testHomeAndTheScreenSayWhatWasTakenBack() async throws {
        let store = try opened(try Item290Damage.log(log(7), at: [0, 2, 5]))
        store.drainIOForTesting()
        await eventually { !store.logsReadInPart.isEmpty }
        XCTAssertEqual(home(store), ["Malinois couldn't read 3 parts of the event log, and entries may be missing there. What it could read is kept. "
                                     + "The log as it was is at the top of the Event Log."])
        let first = try XCTUnwrap(store.setAsideLogs.first)
        XCTAssertTrue(try screen(of: first, store).contains(SetAsideLogWords.explanationWhereItsRecordsAreBack))

        // An older version's, set aside before this one.
        let older = root.appendingPathComponent("events.corrupt-1700000000.json")
        try Item290Damage.log(log(3), at: [1]).write(to: older)
        store.refreshSetAsideLogs()
        XCTAssertEqual(home(store), [SetAsideLogWords.home(of: 2)])
        XCTAssertTrue(try screen(of: SetAsideLog(url: older), store).contains(SetAsideLogWords.explanation), "nothing of that one was put back")

        let outcome = await store.deleteSetAsideLog(first)
        XCTAssertEqual(outcome, .deleted)
        XCTAssertEqual(home(store), [SetAsideLogWords.home])
        XCTAssertEqual(store.logsReadInPart, [:], "the note goes with its log")
        XCTAssertEqual(self.store().logsReadInPart, [:], "and stays away")
    }

    /// Nothing in it can be read: the older words, which are true of it, and nothing is saved in its place. A guard.
    func testALogWithNothingToReadSaysWhatItSaid() throws {
        let store = try opened(Data("damaged".utf8))
        store.drainIOForTesting()
        XCTAssertEqual(store.events, [])
        XCTAssertEqual(home(store), [SetAsideLogWords.home])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("events.json").path))
    }

    /// An entry that stands twice in the damaged log is taken back once. Red: not at all.
    func testAnEntryThatStandsTwiceIsTakenBackOnce() throws {
        let log = log(3)
        XCTAssertEqual(try opened(try Item290Damage.log([log[0], log[1], log[0], log[2]], at: [1])).events.map(\.id), [log[0].id, log[2].id])
    }

    /// Stopped after the log was set aside and before the new one was saved: what an earlier version left, a set-aside log and none beside it. Nothing is lost, and
    /// Home claims nothing more. Red: no save at all.
    func testAStopBeforeTheSaveLeavesTheSetAsideLog() async throws {
        let folder = try XCTUnwrap(root), log = log(3), bytes = try Item290Damage.log(log, at: [1])
        let copy = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + "-stopped", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: copy) }
        switches.saveStep = { file, step in
            guard file == "events.json", step == .create, !FileManager.default.fileExists(atPath: copy.path) else { return }
            // One by one: the start goes on saving small files there, and a copy of the whole folder ends at the first that has gone meanwhile.
            try? FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
                try? FileManager.default.copyItem(at: folder.appendingPathComponent(name), to: copy.appendingPathComponent(name))
            }
        }
        let store = try opened(bytes)
        XCTAssertEqual(store.logsReadInPart, [:], "nothing is noted before the save")
        store.drainIOForTesting()
        switches.saveStep = nil
        await eventually { !store.logsReadInPart.isEmpty }
        XCTAssertEqual(Array(store.logsReadInPart.values), [1], "nothing stopped this one - a control")

        UserDefaults.standard.removeObject(forKey: "com.malinois.recovery.logsReadInPart")   // as it was at the stop
        EventStore.rootOverrideForTesting = copy
        let next = EventStore()
        stores.append(next)
        EventStore.rootOverrideForTesting = folder   // which the end of the test clears
        XCTAssertEqual(next.events, [])
        XCTAssertEqual(try next.setAsideLogs.map { try Data(contentsOf: $0.url) }, [bytes])
        XCTAssertEqual(home(next), [SetAsideLogWords.home])
        next.drainIOForTesting()
    }

    /// On a full iPhone the entries are in memory and Home says that nothing is saved; of what was put back it says nothing before it is. Red: none in memory.
    func testOnAFullIPhoneTheyAreInMemoryUntilASaveGetsThrough() async throws {
        struct Refused: Error {}
        let log = log(3)
        switches.saveStep = { file, step in if file == "events.json", step == .write { throw Refused() } }
        let store = try opened(try Item290Damage.log(log, at: [1]))
        store.drainIOForTesting()
        await eventually { store.persistDegraded }
        XCTAssertTrue(store.persistDegraded)
        XCTAssertEqual(store.events.map(\.id), [log[0].id, log[2].id])
        XCTAssertEqual(home(store), [SetAsideLogWords.home])
        switches.saveStep = nil
        store.tryAFailedSaveAgain()
        await eventually { !store.logsReadInPart.isEmpty }
        XCTAssertEqual(try saved().map(\.id), [log[0].id, log[2].id])
        XCTAssertEqual(Array(store.logsReadInPart.values), [1])
    }

    /// Until a save has them the set-aside log is the only file with these entries, so it can't be deleted: the screen says when it can, in the words it has for a log that
    /// takes no writes, and the engine refuses. Once a save has them it goes. Red: it went, and with it every entry, had Malinois been stopped then.
    func testTheSetAsideLogStaysUntilASaveHasItsEntries() async throws {
        struct Refused: Error {}
        switches.saveStep = { file, step in if file == "events.json", step == .write { throw Refused() } }
        let store = try opened(try Item290Damage.log(log(3), at: [1])), phone = Item290ArmedRig.phone(store: store)
        store.drainIOForTesting()
        let aside = try XCTUnwrap(store.setAsideLogs.first)
        XCTAssertFalse(phone.engine.setAsideLogsCanBeDeleted)
        let shown = try screen(of: aside, store, phone)
        XCTAssertTrue(shown.contains(SetAsideLogWords.deleteUnavailable), "\(shown)")
        let refused = await phone.engine.deleteSetAsideLog(aside)
        XCTAssertEqual(refused, .notDeleted)
        XCTAssertTrue(FileManager.default.fileExists(atPath: aside.url.path))

        switches.saveStep = nil
        store.tryAFailedSaveAgain()
        await eventually { phone.engine.setAsideLogsCanBeDeleted }
        let deleted = await phone.engine.deleteSetAsideLog(aside)
        XCTAssertEqual(deleted, .deleted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: aside.url.path))
    }

    /// The new log is saved, and can't be pushed through to the storage: a power cut could take it back, and the set-aside log would be the only file with these entries
    /// again. So that one can't be deleted until a save could be pushed through. Red: the save alone let it go.
    func testTheSetAsideLogStaysUntilTheNewOneIsPushedThrough() async throws {
        switches.fullSyncFails = true
        let log = log(3), store = try opened(try Item290Damage.log(log, at: [1])), phone = Item290ArmedRig.phone(store: store)
        await eventually { store.savesNotThroughForTesting > 0 }
        XCTAssertGreaterThan(store.savesNotThroughForTesting, 0, "what follows the save has run, and found it not pushed through")
        XCTAssertEqual(try saved().map(\.id), [log[0].id, log[2].id], "saved - a control")
        XCTAssertFalse(phone.engine.setAsideLogsCanBeDeleted)
        switches.fullSyncFails = false
        store.flush()
        await eventually { phone.engine.setAsideLogsCanBeDeleted }
        XCTAssertTrue(phone.engine.setAsideLogsCanBeDeleted)
    }

    /// Another of the files that the start reads is still sealed: the damaged log stays where it is until the unlock, and then all of it comes back, below what was made
    /// meanwhile. Red: it was moved away at once, and nothing came back.
    func testWhileAnotherFileIsSealedTheDamagedLogStaysInItsPlace() async throws {
        let lock = LockState(), log = log(3), seen = root.appendingPathComponent("seen.json"), file = root.appendingPathComponent("events.json")
        try Data("[]".utf8).write(to: seen)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: seen.path)
        let store = try opened(try Item290Damage.log(log, at: [1]), unlocked: { lock.unlocked })
        XCTAssertTrue(store.isWaitingForUnlock)
        XCTAssertEqual(store.setAsideLogs, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "it stays")
        let meanwhile = event(-1)
        store.add(meanwhile)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: seen.path)
        lock.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await eventually { !store.isWaitingForUnlock }
        XCTAssertEqual(store.events.map(\.id), [meanwhile.id, log[0].id, log[2].id])
        store.drainIOForTesting()
        XCTAssertEqual(try saved().map(\.id), [meanwhile.id, log[0].id, log[2].id])
        await eventually { !store.logsReadInPart.isEmpty }
        XCTAssertEqual(Array(store.logsReadInPart.values), [1])
    }

    /// The log itself is sealed until the unlock, and damaged: the same, each entry once. Red: what was made meanwhile alone.
    func testADamagedLogThatIsReadAtTheUnlockComesBackToo() async throws {
        let lock = LockState(), log = log(3), file = root.appendingPathComponent("events.json")
        try Item290Damage.log(log, at: [1]).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        let store = store(unlocked: { lock.unlocked })
        let meanwhile = event(-1)
        store.add(meanwhile)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        lock.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await eventually { !store.isWaitingForUnlock }
        store.drainIOForTesting()
        XCTAssertEqual(store.events.map(\.id), [meanwhile.id, log[0].id, log[2].id])
        XCTAssertEqual(try saved().map(\.id), store.events.map(\.id))
    }

    /// The iPhone is locked in the moment after the log was read and set aside: the wait drops what the start had read, so the entries are in the set-aside log alone, and
    /// Home claims nothing else after the unlock. Added with the change.
    func testAWaitThatComesAfterItClaimsNothing() async throws {
        let lock = LockState(), owed = root.appendingPathComponent(EventStore.reportsOwedFileName)
        lock.unlocked = true
        try Data("[]".utf8).write(to: owed)
        switches.afterTheLogIsRead = {
            try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: owed.path)
            lock.unlocked = false
        }
        let store = try opened(try Item290Damage.log(log(3), at: [1]), unlocked: { lock.unlocked })
        XCTAssertTrue(store.isWaitingForUnlock, "a control")
        switches.afterTheLogIsRead = nil
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: owed.path)
        lock.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await eventually { !store.isWaitingForUnlock }
        let new = event(-1)
        store.add(new)
        store.drainIOForTesting()
        await eventually { store.idsOnDisk.contains(new.id) }
        XCTAssertEqual(try saved().map(\.id), [new.id])
        XCTAssertEqual(store.logsReadInPart, [:])
        XCTAssertEqual(home(store), [SetAsideLogWords.home])
    }

    /// A note that a start before the first unlock could not read is read again at the unlock: Home then says what it said. Red: no note.
    func testTheNoteIsReadAgainAtTheUnlock() async throws {
        let first = try opened(try Item290Damage.log(log(3), at: [1]))
        first.drainIOForTesting()
        await eventually { !first.logsReadInPart.isEmpty }
        let key = "com.malinois.recovery.logsReadInPart", note = UserDefaults.standard.dictionary(forKey: key), file = root.appendingPathComponent("events.json")
        UserDefaults.standard.removeObject(forKey: key)   // as such a start finds the settings
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        let lock = LockState(), store = store(unlocked: { lock.unlocked })
        XCTAssertEqual(store.logsReadInPart, [:], "a control")
        UserDefaults.standard.set(note, forKey: key)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        lock.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await eventually { !store.isWaitingForUnlock }
        XCTAssertEqual(home(store), home(first))
        XCTAssertEqual(Array(store.logsReadInPart.values), [1])
    }

    /// A clip that waits, with its note, for an entry of the damaged log is attached in the same start: the entries are back before the notes are looked at. Red: its
    /// event was gone, and the clip lay in the media folder without one.
    func testAClipThatWaitsIsAttachedInTheSameStart() async throws {
        let before = store(), log = log(3)
        for event in log.reversed() { before.add(event) }
        let clip = waiting.appendingPathComponent(UUID().uuidString + ".mov")
        try Data(count: 4_096).write(to: clip)
        switches.killBeforeReplacing = true   // the save stops at the clip's second note
        _ = await before.store(.clip(clip), ext: "mov", attachingTo: log[0], camera: "rear", duration: 1)
        switches.killBeforeReplacing = false
        before.drainIOForTesting()
        try? FileManager.default.removeItem(at: root.appendingPathComponent("events.journal"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.path), "it waits - a control")

        let store = try opened(try Item290Damage.log(log, at: [1]))
        await eventually { store.events.first?.mediaFilename != nil }
        XCTAssertEqual(store.events.map(\.id), [log[0].id, log[2].id])
        XCTAssertEqual(store.events.first?.primaryCamera, "rear")
        let name = try XCTUnwrap(store.events.first?.mediaFilename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.mediaDirectory.appendingPathComponent(name).path))
    }

    /// A log that is whole goes none of these ways: it isn't read entry by entry, nothing is set aside and nothing noted. A guard.
    func testAWholeLogIsReadAsBefore() throws {
        let log = log(4)
        SetAsideLog.bytesLookedAtForTesting = 0
        let store = try opened(try Item290Damage.log(log, at: []))
        store.drainIOForTesting()
        XCTAssertEqual(store.events, log)
        XCTAssertEqual(SetAsideLog.bytesLookedAtForTesting, 0)
        XCTAssertTrue(store.hasReadTheLog)
        XCTAssertEqual(home(store), [])
        XCTAssertEqual(store.logsReadInPart, [:])
    }

    // MARK: - Helpers

    private func store(unlocked: @escaping @MainActor () -> Bool = { true }) -> EventStore {
        let store = EventStore(protectedDataAvailable: unlocked, switchesForTesting: switches)
        stores.append(store)
        return store
    }

    /// A start that finds `log` in the event log's place.
    private func opened(_ log: Data, unlocked: @escaping @MainActor () -> Bool = { true }) throws -> EventStore {
        try log.write(to: root.appendingPathComponent("events.json"))
        return store(unlocked: unlocked)
    }

    /// `count` events, the newest first.
    private func log(_ count: Int) -> [Event] { (0..<count).map { event($0) } }

    private func event(_ place: Int) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000 - Double(place) * 60)
        return Event(startDate: at, endDate: at.addingTimeInterval(1), triggeredSensors: [.motion], cloudSyncState: .localOnly)
    }

    private func saved() throws -> [Event] { try StoredJSON.decode([Event].self, from: Data(contentsOf: root.appendingPathComponent("events.json"))) }

    /// What Home says of set-aside logs.
    private func home(_ store: EventStore) -> [String] {
        HomeNotice.now(log: [], seen: nil, logsSetAside: store.setAsideLogs.count, partsNotRead: store.partsNotReadOfTheSetAsideLog).map(\.words)
    }

    private func screen(of log: SetAsideLog, _ store: EventStore, _ given: Item290ArmedPhone? = nil) throws -> [String] {
        let phone = given ?? Item290ArmedRig.phone { $0.gracePeriodSeconds = 0 }
        return try shownOnScreen(NavigationStack { SetAsideLogView(log: log) }.environmentObject(store).environmentObject(phone.engine)
            .environmentObject(phone.engine.cloud).environmentObject(phone.settings)).shown
    }

    /// Waits until `condition` holds, for at most five seconds.
    private func eventually(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }
}
