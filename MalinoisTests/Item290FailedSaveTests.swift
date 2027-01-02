//
//  Item290FailedSaveTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.17's event log page, section 5 and Appendix E (ruled 2026-12-21): a save of the event log that
//  failed was tried again only when something else changed. It is now tried again at the five-minute check while armed, with
//  or without a network and with or without Pro, and when Malinois comes back to the screen: one try each time, by the
//  ordinary way of saving, with the log as it is then (ADR 0100's decision 6). Written before the change, red at that
//  commit; the tests named as guards pass on both sides. Four tests came after it, with an outside look (2026-12-23), and
//  say so.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290FailedSaveTests: XCTestCase {

    private typealias Rig = Item265ArmingRig

    /// Counts the saves of the log tried, on the store's file queue, whatever came of them.
    private final class Tries: @unchecked Sendable {
        private let lock = NSLock()
        private var tried = 0
        var count: Int { lock.withLock { tried } }
        func add() { lock.withLock { tried += 1 } }
    }
    private let tries = Tries()

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290FailedSave")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Tried again, and what it saves

    /// Armed, with no network: what a failed save left out is saved at the five-minute check, and Home's
    /// red line goes. A launch after Malinois was stopped then has it: the journal has a record's birth, never a later change.
    /// Red: nothing tries.
    func testAFailedSaveIsTriedAgainAtTheFiveMinuteCheckWithNoNetwork() throws {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let trip = try tripMarkedWhileSavesFail(phone)
        phone.store.switchesForTesting.logSaveFails = false   // room again
        phone.engine.runArmedCheck()
        XCTAssertTrue(Rig.pump(until: { self.savedAsMarked(trip, phone) }, timeout: 3), "saved at the check")
        XCTAssertTrue(Rig.pump(until: { !phone.store.persistDegraded }, timeout: 3), "and Home no longer says that nothing is saved")
        let relaunched = EventStore()
        XCTAssertEqual(relaunched.events.first { $0.id == trip.id }?.ownerAttributed, true, "the next launch has the change")
        relaunched.drainIOForTesting()
    }

    /// The same with a network. Red: nothing tries.
    func testAFailedSaveIsTriedAgainAtTheFiveMinuteCheckWithANetwork() throws {
        let phone = phone(online: true)
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let trip = try tripMarkedWhileSavesFail(phone)
        phone.store.switchesForTesting.logSaveFails = false
        phone.engine.runArmedCheck()
        XCTAssertTrue(Rig.pump(until: { self.savedAsMarked(trip, phone) }, timeout: 3), "saved at the check")
    }

    /// Not armed, where no check runs: saved as Malinois comes back to the screen, from Settings after making room, say. Red:
    /// nothing tries.
    func testAFailedSaveIsTriedAgainWhenMalinoisComesBackToTheScreen() throws {
        let phone = phone()
        let trip = try tripMarkedWhileSavesFail(phone)
        phone.store.switchesForTesting.logSaveFails = false
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(Rig.pump(until: { self.savedAsMarked(trip, phone) }, timeout: 3), "saved at the return")
        XCTAssertTrue(Rig.pump(until: { !phone.store.persistDegraded }, timeout: 3), "and Home no longer says that nothing is saved")
    }

    /// What is saved is the log as it is when the save is made, not as it was at the asking: a count that changed in the same moment, and
    /// that asks for no save of its own as a flood's does, is in it. (After the change; without it nothing tries.)
    func testTheSecondTrySavesTheLogAsItIsThen() throws {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let trip = try tripMarkedWhileSavesFail(phone)
        phone.store.switchesForTesting.logSaveFails = false
        phone.engine.runArmedCheck()
        var counted = try XCTUnwrap(phone.store.events.first { $0.id == trip.id })
        counted.sustainedCount = 7
        phone.store.update(counted, persistNow: false)   // in the same turn, before the file queue has answered
        XCTAssertTrue(Rig.pump(until: { self.savedAsMarked(trip, phone) }, timeout: 3), "saved at the check")
        XCTAssertEqual(saved(phone)?.first { $0.id == trip.id }?.sustainedCount, 7, "with what changed since the asking")
    }

    // MARK: - One try each time

    /// Saves that go on failing: each check tries once. The photo that a limit dropped meanwhile stays, since the log on disk
    /// still names it. Once a save works, the log no longer names it and the photo goes. Red: no check tries.
    func testWhileSavesGoOnFailingEachCheckTriesOnceAndNoPhotoGoes() throws {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let (photo, file) = try photoDroppedWhileSavesFail(phone)
        for check in 1...3 {
            let before = tries.count
            phone.engine.runArmedCheck()
            quiet(phone)
            XCTAssertEqual(tries.count, before + 1, "one try at check \(check)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "no save worked: the photo stays")
        XCTAssertEqual(saved(phone)?.first { $0.id == photo.id }?.mediaFilename, photo.mediaFilename, "the log on disk names it")
        phone.store.switchesForTesting.logSaveFails = false
        phone.engine.runArmedCheck()
        XCTAssertTrue(Rig.pump(until: { !FileManager.default.fileExists(atPath: file.path) }, timeout: 3),
                      "the photo goes once a save works")
        let row = try XCTUnwrap(saved(phone)?.first { $0.id == photo.id }, "its record stays")
        XCTAssertNil(row.mediaFilename, "and the log on disk no longer names it")
    }

    /// A check and a return at the same moment are one try. Red: none tries.
    func testACheckAndAReturnAtOnceAreOneTry() throws {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        _ = try tripMarkedWhileSavesFail(phone)
        let before = tries.count
        phone.engine.runArmedCheck()
        phone.engine.handleScenePhase(true)
        quiet(phone)
        XCTAssertEqual(tries.count, before + 1, "one try for both")
    }

    /// A save that still waits its turn as the check asks, and then fails, is tried again at that check: what counts is how the
    /// last save ended, which the screens hear of a moment later. Red: it is not.
    func testASaveThatFailsJustAfterTheCheckAsksIsTriedAgain() throws {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let trip = phone.store.add(Self.trip())
        quiet(phone)
        let before = tries.count
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.switchesForTesting.writeDelay = 0.2
        phone.store.markOwnerAttributed([trip.id])   // its save waits
        phone.store.switchesForTesting.writeDelay = 0
        XCTAssertFalse(phone.store.persistDegraded, "no save has failed yet")
        phone.engine.runArmedCheck()
        quiet(phone)
        XCTAssertEqual(tries.count, before + 2, "the save that failed, and one more")
    }

    /// Guard: a record made just after the check asked is saved by its own save, with everything else, and that is the try.
    func testARecordMadeAsTheCheckAsksIsTheTry() throws {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        _ = try tripMarkedWhileSavesFail(phone)
        let before = tries.count
        phone.engine.runArmedCheck()
        phone.store.add(Self.trip())
        quiet(phone)
        XCTAssertEqual(tries.count, before + 1, "the record's own save, and no other")
    }

    /// Guard: an entry that the check itself writes, the low volume's, is saved as often as on a phone whose saves work.
    func testAnEntryTheCheckWritesIsSavedNoMoreOftenAfterAFailedSave() throws {
        func savesOfTheCheck(failing: Bool) throws -> Int {
            let phone = phone(volume: 0.3)
            Rig.arm(phone)
            defer { phone.engine.disarm() }
            _ = try tripMarkedWhileSavesFail(phone)
            if !failing {
                phone.store.switchesForTesting.logSaveFails = false
                phone.store.flush()
            }
            quiet(phone)
            let session = phone.engine.armedSessionName
            let before = tries.count
            phone.engine.runArmedCheck()
            quiet(phone)
            XCTAssertEqual(phone.store.events.filter { $0.stateChange == Event.volumeLowKind && $0.armedSession == session }.count,
                           1, "the check wrote its entry")
            return tries.count - before
        }
        let working = try savesOfTheCheck(failing: false)
        XCTAssertGreaterThan(working, 0, "the entry is saved")
        XCTAssertEqual(try savesOfTheCheck(failing: true), working, "no try beside the entry's own")
    }

    /// Guard: with no failed save behind it, neither the check nor the return writes the log.
    func testNothingIsSavedAgainWhenNoSaveFailed() throws {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        phone.store.add(Self.trip())
        quiet(phone)
        let before = tries.count
        XCTAssertGreaterThan(before, 0, "the saves are counted")
        phone.engine.runArmedCheck()
        quiet(phone)
        XCTAssertEqual(tries.count, before, "none at the check")
        phone.engine.handleScenePhase(true)
        quiet(phone)
        XCTAssertEqual(tries.count, before, "none at the return")
    }

    // MARK: - What the second try must not cost

    /// A record whose save failed has its line in the journal. The second try saves the log, but the log's full sync fails, so the
    /// line stays: a power cut could still take the log's write. It goes after a full sync. Red: nothing tries.
    func testTheJournalKeepsTheRecordsLineUntilTheLogIsFullySynced() throws {
        let phone = phone()
        quiet(phone)
        phone.store.switchesForTesting.logSaveFails = true
        let record = phone.store.add(Self.trip())
        quiet(phone)
        XCTAssertTrue(inTheJournal(record, phone), "its line")
        phone.store.switchesForTesting.logSaveFails = false
        phone.store.switchesForTesting.fullSyncFails = true
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(Rig.pump(until: { self.saved(phone)?.contains { $0.id == record.id } == true }, timeout: 3), "saved at the return")
        quiet(phone)
        XCTAssertTrue(inTheJournal(record, phone), "no full sync: its line stays")
        phone.store.switchesForTesting.fullSyncFails = false
        phone.store.flush()
        XCTAssertTrue(Rig.pump(until: { !self.inTheJournal(record, phone) }, timeout: 3), "its line goes after a full sync")
    }

    /// Guard: the one state in which a second try could write over a healthy log. The phone is unlocked and the log read, a save fails,
    /// and the phone locks again before the last file is read: the reading waits again, with only what was recorded meanwhile in
    /// memory. The return's try is refused, the log on disk keeps its records, and the next unlock has all of them.
    func testNoSecondTryWhileTheReadingWaitsAgainForTheUnlock() throws {
        let files = FileManager.default
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let log = root.appendingPathComponent("events.json")
        let notes = root.appendingPathComponent(EventStore.setAsideDeletesOwedFileName)
        let history = Self.trip()
        try JSONEncoder().encode([history]).write(to: log)
        let note = EventStore.SetAsideDeleteOwed(id: UUID(), log: "events.corrupt-1762520000.json",
                                                 setAsideAt: Date(timeIntervalSince1970: 1_762_520_000), at: Date(),
                                                 staysOnThisPhone: true)
        try JSONEncoder().encode([note]).write(to: notes)
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        defer { for file in [log, notes] { try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) } }
        let lock = LockState()
        let switches = EventStore.SwitchesForTesting()
        switches.logSaveBegins = { [tries] in tries.add() }
        let store = EventStore(protectedDataAvailable: { lock.unlocked }, switchesForTesting: switches)
        let settings = AppSettings(alarm: true)
        settings.requireGuidedAccess = false
        settings.cloudBackup = false
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        XCTAssertTrue(store.isWaitingForUnlock, "the log waits for the unlock")
        let meanwhile = store.add(Self.trip())
        switches.logSaveFails = true
        switches.afterTheLogIsRead = {
            try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: notes.path)
            lock.unlocked = false   // locked again, after the log was read
        }
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        lock.unlocked = true
        let unlocked = UIApplication.protectedDataDidBecomeAvailableNotification
        NotificationCenter.default.post(name: unlocked, object: nil)
        XCTAssertTrue(Rig.pump(until: { !lock.unlocked }, timeout: 3), "the log was read, and the phone locked again")
        switches.afterTheLogIsRead = nil
        store.drainIOForTesting()
        XCTAssertTrue(Rig.pump(until: { store.persistDegraded }, timeout: 3), "the reload's save failed")
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits again")
        XCTAssertEqual(store.events.map(\.id), [meanwhile.id], "only what was recorded meanwhile is in memory")

        switches.logSaveFails = false
        let before = tries.count
        engine.handleScenePhase(true)
        Rig.pump(until: { false }, timeout: 0.3)
        store.drainIOForTesting()
        XCTAssertEqual(tries.count, before, "no save while the reading waits")
        XCTAssertEqual(try JSONDecoder().decode([Event].self, from: Data(contentsOf: log)).map(\.id), [history.id],
                       "the log on disk keeps its record")

        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: notes.path)
        lock.unlocked = true
        NotificationCenter.default.post(name: unlocked, object: nil)
        XCTAssertTrue(Rig.pump(until: { !store.isWaitingForUnlock }, timeout: 3), "the next unlock reads it")
        XCTAssertTrue(Set(store.events.map(\.id)).isSuperset(of: [history.id, meanwhile.id]), "with both records")
        store.drainIOForTesting()
    }

    /// A log with a damaged entry was set aside at the launch, and the others went into a fresh one, which has no place left: the next event pushes out the
    /// oldest, while no save works. The second try saves the fresh one without it; the one set aside keeps every byte, and the photo that it names stays.
    /// (After the change; without it nothing tries.)
    func testASecondTryLeavesALogSetAsideAndItsPhotosAsTheyAre() throws {
        var photo = Self.trip()
        let name = UUID().uuidString + ".jpg"
        photo.mediaFilename = name
        photo.primaryCamera = "front"
        let damaged = try Item290Damage.log((0..<EventStore.maxIncidentEvents).map { _ in Self.trip() } + [photo], at: [0])
        let root = try plantedLog(damaged)
        let file = root.appendingPathComponent("Media/" + name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 100).write(to: file)
        let phone = phone()
        XCTAssertTrue(phone.store.logWasQuarantined, "a control: set aside")
        let aside = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("events.corrupt-") })
        quiet(phone)
        XCTAssertEqual(saved(phone)?.last?.id, photo.id, "a control: the fresh log has it, the oldest")
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.add(Self.trip())
        quiet(phone)
        XCTAssertFalse(phone.store.events.contains { $0.id == photo.id }, "dropped in memory")
        XCTAssertTrue(phone.store.persistDegraded, "and not saved")

        phone.store.switchesForTesting.logSaveFails = false
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(Rig.pump(until: { self.saved(phone)?.contains { $0.id == photo.id } == false }, timeout: 3), "the fresh log is saved, without it")
        quiet(phone)
        XCTAssertEqual(try Data(contentsOf: aside), damaged, "the log set aside is as it was")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "and the photo it names stays")
    }

    /// Guard: a log that could be neither read nor set aside is frozen, since what is in it would be lost. Neither a record's own save nor a
    /// second try writes, not even once the folder can be written again. (After the change; it passes without it too.)
    func testAFrozenLogIsNeverWrittenOver() throws {
        let damaged = Data("not a log".utf8)
        let root = try plantedLog(damaged)
        let files = FileManager.default
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)   // nothing can be moved aside
        defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        let phone = phone()
        XCTAssertTrue(phone.store.loadFailed, "a control: frozen")
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        phone.store.add(Self.trip())
        phone.engine.handleScenePhase(true)
        quiet(phone)
        XCTAssertEqual(tries.count, 0, "no save is tried")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("events.json")), damaged, "the damaged log is as it was")
    }

    /// The log on disk is damaged after it was read, while no save works. What is in memory is the log, so the second try writes it over
    /// the damage, as any save does. (After the change; without it nothing tries.)
    func testASecondTryWritesOverALogDamagedSinceItWasRead() throws {
        let phone = phone()
        let trip = try tripMarkedWhileSavesFail(phone)
        let log = phone.store.mediaDirectory.deletingLastPathComponent().appendingPathComponent("events.json")
        try Data("damaged".utf8).write(to: log)
        phone.store.switchesForTesting.logSaveFails = false
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(Rig.pump(until: { self.savedAsMarked(trip, phone) }, timeout: 3), "the whole log is on disk again")
    }

    // MARK: - Helpers

    /// `bytes` as the event log of the test's store, before the store is built; answers its folder.
    private func plantedLog(_ bytes: Data) throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try bytes.write(to: root.appendingPathComponent("events.json"))
        return root
    }

    /// A phone whose saves of the log are counted: backup off, and no network unless said otherwise, so that no upload
    /// and no clean-up saves the log by itself. Its volume and its battery are in order.
    private func phone(online: Bool = false, volume: Float = 1) -> Item265ArmingPhone {
        let phone = Rig.phone {
            $0.responseMode = .siren
            $0.enabledSensors = [.touch, .motion]
            $0.cloudBackup = false
        }
        phone.engine.outputVolumeForTesting = { volume }
        phone.engine.batteryForTesting = { (0.8, .unplugged) }
        phone.engine.simulateConnectivityForTesting(online: online)
        phone.store.switchesForTesting.logSaveBegins = { [tries] in tries.add() }
        return phone
    }

    private static func trip() -> Event {
        let now = Date()
        return Event(startDate: now, endDate: now, triggeredSensors: [.touch], cloudSyncState: .pending)
    }

    /// A trip the log on disk has, marked as the owner's while no save works: a change that no journal line has.
    private func tripMarkedWhileSavesFail(_ phone: Item265ArmingPhone) throws -> Event {
        let trip = phone.store.add(Self.trip())
        quiet(phone)
        XCTAssertNotNil(saved(phone)?.first { $0.id == trip.id }, "the trip is saved")
        phone.store.switchesForTesting.logSaveFails = true   // the storage is full
        phone.store.markOwnerAttributed([trip.id])
        quiet(phone)
        XCTAssertTrue(phone.store.persistDegraded, "the save of its mark failed")
        XCTAssertFalse(savedAsMarked(trip, phone), "the log on disk has no mark")
        return trip
    }

    /// A record with a photo, on disk and in the log, whose photo the size limit then dropped while no save worked.
    private func photoDroppedWhileSavesFail(_ phone: Item265ArmingPhone) throws -> (Event, URL) {
        let name = UUID().uuidString + ".jpg"
        var photo = Self.trip()
        photo.mediaFilename = name
        photo.primaryCamera = "front"
        let file = phone.store.mediaDirectory.appendingPathComponent(name)
        try Data(count: 100).write(to: file)
        phone.store.add(photo)
        XCTAssertTrue(Rig.pump(until: { phone.store.byteCapPruneIdleForTesting }, timeout: 3))
        quiet(phone)
        XCTAssertEqual(saved(phone)?.first { $0.id == photo.id }?.mediaFilename, name, "the log on disk names the photo")
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.mediaBudgetForTesting = 10
        phone.store.add(Self.trip())   // the size limit's next pass
        XCTAssertTrue(Rig.pump(until: { phone.store.byteCapPruneIdleForTesting }, timeout: 3))
        quiet(phone)
        XCTAssertNil(phone.store.events.first { $0.id == photo.id }?.mediaFilename, "dropped in memory")
        XCTAssertTrue(phone.store.persistDegraded, "and not saved")
        return (photo, file)
    }

    /// The log as it is on disk; nil when there is none, or it cannot be read.
    private func saved(_ phone: Item265ArmingPhone) -> [Event]? {
        let log = phone.store.mediaDirectory.deletingLastPathComponent().appendingPathComponent("events.json")
        return (try? Data(contentsOf: log)).flatMap { try? JSONDecoder().decode([Event].self, from: $0) }
    }

    private func savedAsMarked(_ trip: Event, _ phone: Item265ArmingPhone) -> Bool {
        saved(phone)?.first { $0.id == trip.id }?.ownerAttributed == true
    }

    private func inTheJournal(_ record: Event, _ phone: Item265ArmingPhone) -> Bool {
        let journal = phone.store.mediaDirectory.deletingLastPathComponent().appendingPathComponent("events.journal")
        guard let data = try? Data(contentsOf: journal) else { return false }
        return EventStore.journaledEvents(in: data).contains { $0.id == record.id }
    }

    /// Lets the file queue and the main actor run what they have, until no more saves are tried.
    private func quiet(_ phone: Item265ArmingPhone) {
        let deadline = Date().addingTimeInterval(5)
        var before = -1
        while tries.count != before, Date() < deadline {
            before = tries.count
            for _ in 0..<2 {
                phone.store.drainIOForTesting()
                Rig.pump(until: { false }, timeout: 0.1)
            }
        }
    }
}
