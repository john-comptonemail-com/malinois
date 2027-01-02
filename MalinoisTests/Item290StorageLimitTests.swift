//
//  Item290StorageLimitTests.swift
//  MalinoisTests
//
//  The size limit in the store (ADR 0117): the order that `Item290MediaLimitTests` asks of the rules alone, on logs with real files. A long handling's photos no longer go
//  first, the latest armed session's first files go last, also behind the clip that its disarm ends, and a file that a set-aside log names is left alone while
//  that log is kept. Written before the store asked the rules, red at that commit unless marked a guard.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290StorageLimitTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290StorageLimit")
        root = try XCTUnwrap(EventStore.rootOverrideForTesting)
    }

    override func tearDown() async throws {
        TestIsolation.tearDown()
        try await super.tearDown()
    }

    /// The 2 GB are full of older photos that are nowhere else, and somebody handles the phone for minutes: its opening clip and its photos stay, and as many of the
    /// older ones go. Red: the handling's own went first, the opening clip before its photos.
    func testALongHandlingOnAFullPhoneKeepsItsPhotos() async throws {
        let older = (0..<4).map { event(-1_000 - $0) }
        let handling = [event(-1) { $0.sustainedCount = 1 }, event(-2) { $0.sustainedCount = 1 }, event(-3) { $0.sustainedCount = 14 }]
        let store = try opened(handling + older)
        await limit(store, to: 40)
        XCTAssertEqual(withFiles(store), (handling + older.prefix(1)).map(\.id))
        XCTAssertEqual(store.events.filter { $0.mediaDiscardUnchecked == true }.map(\.id), older.dropFirst().map(\.id), "and each says that its file is gone")
    }

    /// The clip that a disarm ends is saved after the disarm. The session's first photo stays all the same, and a later one goes. Red: the first went, since it was the
    /// oldest.
    func testTheClipThatADisarmEndsTakesNoFirstFile() async throws {
        let armed = entry("armed", -100), session = (1...5).map { event(-100 + $0, in: armed) }
        let last = event(-90, in: armed) { ($0.mediaFilename, $0.primaryCamera) = (nil, nil) }
        let store = try opened([entry("disarmed", -89, in: armed), last] + session.reversed() + [armed])
        await limit(store, to: 50)
        XCTAssertEqual(withFiles(store).count, 5, "just full - a control")
        var saved = last
        (saved.mediaFilename, saved.primaryCamera) = (try file(), "front")
        store.update(saved)
        await settled(store)
        XCTAssertEqual(withFiles(store), [last.id] + session.reversed().map(\.id).filter { $0 != session[1].id })
    }

    /// Two files that a set-aside log names too, as after a damaged log whose entries went back: neither counted nor taken, and their events keep them. With that log deleted
    /// they are files like any other. Red: their names went from the events and "The storage cap removed ..." stood there, though not a byte was freed.
    func testAFileThatASetAsideLogNamesIsLeftAlone() async throws {
        let log = [event(-1), event(-2), event(-3)]
        try JSONEncoder().encode(Array(log.dropFirst())).write(to: root.appendingPathComponent("events.corrupt-1700000000.json"))
        let store = try opened(log)
        await limit(store, to: 10)
        XCTAssertEqual(withFiles(store), log.map(\.id), "ten bytes count, and ten are allowed")
        XCTAssertEqual(store.events.filter { $0.mediaDiscardUnchecked == true }, [])
        let measured = await store.measureStoredMedia()
        XCTAssertEqual(measured.bytes, 10, "and a download has the room that the limit sees")
        XCTAssertEqual(measured.what.count, 4, "three files, and the set-aside log")

        let aside = try XCTUnwrap(store.setAsideLogs.first)
        let outcome = await store.deleteSetAsideLog(aside)
        XCTAssertEqual(outcome, .deleted)
        await settled(store)
        XCTAssertEqual(withFiles(store), [log[0].id], "now all of them count, and the oldest go")
        store.drainIOForTesting()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.mediaDirectory.path).count, 1)
    }

    /// A set-aside log that can't be read may name every file: nothing is taken while it is there, and a download counts them all. Red: their names went from the events, and
    /// not a byte was freed.
    func testWhereASetAsideLogCannotBeReadNothingIsTaken() async throws {
        let log = [event(-1), event(-2)], aside = root.appendingPathComponent("events.corrupt-1700000000.json")
        try Data("damaged".utf8).write(to: aside)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: aside.path)
        let store = try opened(log)
        await limit(store, to: 10)
        XCTAssertEqual(withFiles(store), log.map(\.id))
        let measured = await store.measureStoredMedia()
        XCTAssertEqual(measured.bytes, 20)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: aside.path)
    }

    /// Armed again while the files are measured: other files are the first ones now, so nothing goes on what was measured, and the next look judges. Added with the change.
    func testAnArmingWhileTheFilesAreMeasuredIsJudgedAtTheNextLook() async throws {
        let armed = entry("armed", -100), session = (1...4).map { event(-100 + $0, in: armed) }
        let store = try opened(session.reversed() + [armed])
        var looks = 0
        store.mediaMeasuredForTesting = {
            looks += 1
            if looks == 1 { store.add(self.entry("armed", 0)) }
        }
        await limit(store, to: 30)
        XCTAssertGreaterThan(looks, 1, "it looked again")
        XCTAssertEqual(withFiles(store), session.dropFirst().reversed().map(\.id), "the earlier session's first goes by its age now")
    }

    /// A still that Vision compared leaves the log with its event while the files are measured: the limit no longer counts it, and a photo that is only here stays. Red: it
    /// was still counted, and the photo went for nothing.
    func testAStillWhoseEventHasGoneNoLongerCounts() async throws {
        let photo = event(-600), still = event(-601) { ($0.visionReferenceFilename, $0.mediaFilename, $0.cloudSyncState) = ($0.mediaFilename, nil, .synced) }
        let others = (1...(EventStore.maxIncidentEvents - 3)).map { event(-$0) { ($0.mediaFilename, $0.primaryCamera) = (nil, nil) } }
        let store = try opened(others + [photo, still])
        var looks = 0
        store.mediaMeasuredForTesting = {
            looks += 1
            if looks == 1 { store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])) }   // one too many for the log
        }
        await limit(store, to: 15)
        XCTAssertFalse(store.events.contains { $0.id == still.id }, "the oldest that iCloud has went - a control")
        XCTAssertEqual(withFiles(store), [photo.id], "ten bytes are left, and fifteen are allowed")
    }

    /// Malinois was stopped after a photo was saved and before the limit had looked: the next start looks, though nothing new is recorded. Red: the limit waited for the next
    /// event.
    func testAStartLooksOnce() async throws {
        let log = [event(-1), event(-2)], store = try opened(log)
        store.mediaBudgetForTesting = 10
        await settled(store)
        XCTAssertEqual(withFiles(store), [log[0].id])
    }

    /// A set-aside log couldn't be read, as on a locked iPhone, and the limit took nothing. Once it can be, the return to the screen has the limit look again. Red: it waited
    /// for the next event.
    func testOnceASetAsideLogCanBeReadTheLimitLooksAgain() async throws {
        let log = [event(-1), event(-2)], aside = root.appendingPathComponent("events.corrupt-1700000000.json")
        try Data("damaged".utf8).write(to: aside)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: aside.path)
        let store = try opened(log)
        await limit(store, to: 10)
        XCTAssertEqual(withFiles(store), log.map(\.id), "a control")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: aside.path)
        store.tryAFailedSaveAgain()
        await settled(store)
        XCTAssertEqual(withFiles(store), [log[0].id])
    }

    /// The limit takes a photo, and the saved log can't be pushed through to the storage: a power cut could bring back the log before it, which names
    /// that photo and has no mark that it was taken. So the file stays until a later save could be. Red: it went at once.
    func testAFileStaysUntilTheLogWithoutItIsPushedThrough() async throws {
        let switches = EventStore.SwitchesForTesting(), log = [event(-1), event(-2)], store = try opened(log, switches)
        switches.fullSyncFails = true
        await limit(store, to: 10)
        store.drainIOForTesting()
        XCTAssertEqual(withFiles(store), [log[0].id], "the limit took the older one's - a control")
        XCTAssertEqual(try StoredJSON.decode([Event].self, from: Data(contentsOf: root.appendingPathComponent("events.json"))).filter { $0.mediaFilename != nil }.count, 1,
                       "and the log is saved without it - a control")
        XCTAssertEqual(try filesThere(store), 2, "its file is still there")
        anotherSave(store)
        XCTAssertEqual(try filesThere(store), 2, "and after a second save that isn't pushed through")
        switches.fullSyncFails = false
        anotherSave(store)
        XCTAssertEqual(try filesThere(store), 1, "gone with the next one that is")
    }

    /// The iPhone is locked, and nobody can open the saved log again. What the limit takes is freed all the same, each time, so that the photos and clips stay near the limit
    /// for as long as somebody handles the phone. Red: nothing was freed before the unlock. The limit no longer counted what it had taken, took more, and all ten files lay
    /// there.
    func testOnALockedIPhoneTheLimitFreesWhatItTakes() async throws {
        let switches = EventStore.SwitchesForTesting(), store = try opened([], switches)
        switches.sealed = true
        store.mediaBudgetForTesting = 20
        for number in 1...10 {
            store.add(event(number))
            await settled(store)
        }
        store.drainIOForTesting()
        XCTAssertEqual(withFiles(store).count, 2, "the limit has taken the others - a control")
        XCTAssertEqual(try filesThere(store), 2)
    }

    /// An iPhone that never pushes a folder through: the limit still frees what it takes. A guard.
    func testAFileGoesThoughTheFolderIsNeverPushedThrough() async throws {
        let switches = EventStore.SwitchesForTesting(), log = [event(-1), event(-2)], store = try opened(log, switches)
        switches.saveStep = { _, step in if step == .flushTheFolder { throw CocoaError(.fileWriteUnknown) } }
        await limit(store, to: 10)
        store.drainIOForTesting()
        XCTAssertEqual(withFiles(store), [log[0].id])
        XCTAssertEqual(try filesThere(store), 1)
    }

    // MARK: - Helpers

    private func anotherSave(_ store: EventStore) {
        store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))
        store.drainIOForTesting()
    }

    private func filesThere(_ store: EventStore) throws -> Int { try FileManager.default.contentsOfDirectory(atPath: store.mediaDirectory.path).count }

    /// A file of ten bytes in the media folder.
    private func file() throws -> String {
        let folder = root.appendingPathComponent("Media", isDirectory: true), name = UUID().uuidString + ".jpg"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 10).write(to: folder.appendingPathComponent(name))
        return name
    }

    /// An event with a photo of ten bytes that is only here, `seconds` from a fixed moment.
    private func event(_ seconds: Int, in session: Event? = nil, _ change: (inout Event) -> Void = { _ in }) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000 + Double(seconds))
        var event = Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .localOnly)
        (event.mediaFilename, event.primaryCamera, event.armedSession) = (try? file(), "front", session?.id.uuidString)
        change(&event)
        return event
    }

    private func entry(_ kind: String, _ seconds: Int, in session: Event? = nil) -> Event {
        let at = Date(timeIntervalSince1970: 1_793_000_000 + Double(seconds))
        var entry = Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: kind)
        entry.armedSession = session?.id.uuidString
        return entry
    }

    /// A store that finds `log`, the newest first.
    private func opened(_ log: [Event], _ switches: EventStore.SwitchesForTesting = .init()) throws -> EventStore {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(log).write(to: root.appendingPathComponent("events.json"))
        let store = EventStore(switchesForTesting: switches)
        XCTAssertEqual(store.events.map(\.id), log.map(\.id), "a control")
        return store
    }

    /// Lets the limit look with so many bytes allowed: a new event without a photo asks for it.
    private func limit(_ store: EventStore, to bytes: Int64) async {
        store.mediaBudgetForTesting = bytes
        store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))
        await settled(store)
    }

    private func settled(_ store: EventStore) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !store.byteCapPruneIdleForTesting, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(store.byteCapPruneIdleForTesting, "the limit has looked")
    }

    private func withFiles(_ store: EventStore) -> [UUID] { store.events.filter { $0.mediaFilename != nil }.map(\.id) }
}
