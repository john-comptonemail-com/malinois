//
//  Item252RoundJ4Tests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round j4 (the owner, 2026-11-19: "a"): the look at rounds j to j3 by gpt6.2-astra and Gemini 4
//  Neon, answered by the owner's rule of the same day: what everyday and uncommon users encounter, and what is Medium on a
//  real path, is fixed; the rest are stated limits. The bindings' pruning runs once the evidence signer has named its
//  lines and the event log is read, whichever comes second, with no foreground needed (gemini-4-neon-j.1,
//  gpt6.2-astra-j.2); the app's own writer of the signer's lines passes on whether a line is its first writing
//  (gpt6.2-astra-j.4); the journal's line, this phone's own row, takes the place of an iCloud copy under its ID
//  (gpt6.2-astra-j.5, with round i's i.12); an enrollment file that opens and does not decode is damaged, whatever UIKit
//  says of the lock (gemini-4-neon-j.2, gpt6.2-astra-j.9). The signer's own part (it names its lines only once the keys
//  its file lost are dealt with; gemini-4-neon-j.4) is in `Item90SignerTests`. Written before the change: the named red
//  tests fail at that commit; the guards pass on both sides.
//

import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item252RoundJ4Tests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated private static let defaultsKeys = ["com.malinois.cloudRetention.lastRun",
                                                   "com.malinois.cloudRetention.lastAttempt",
                                                   "com.malinois.beats.sessions", "com.malinois.beats.sessionsSeeded",
                                                   AppSettings.resetPendingKey]
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem252J4")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        for key in Self.defaultsKeys { UserDefaults.standard.removeObject(forKey: key) }
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem252J4Canary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canaryFolder.appendingPathComponent("canary")
    }

    override func tearDown() {
        switches.logSaveFails = false
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) }
        else { defaults.removeObject(forKey: Self.settingsKey) }
        for key in Self.defaultsKeys { defaults.removeObject(forKey: key) }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.settingsKey + ".corrupt-") {
            defaults.removeObject(forKey: key)
        }
        try? FileManager.default.removeItem(at: canaryFolder)
        AppSettings.canaryURLOverrideForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The pruning runs once the signer has named its lines and the log is read (gemini-4-neon-j.1, astra-j.2) (red)

    /// A binding of a record gone from the log. The launch's pruning runs before the evidence signer has named the lines it
    /// owes, and so leaves it; once the signer names them (none owed), the pruning runs then, with no foreground to ask
    /// for it. At the red commit nothing pruned until the app next came forward, which an armed phone left on screen may
    /// not do for hours.
    func testThePruningRunsOnceTheSignerHasNamedTheLinesItOwes() async throws {
        let enrollment = try await verifiedEnrollment()
        let gone = status(5, "pinChanged")
        enrollment.registerLocalEvent(gone)   // bound to the account; its row has since left the log
        try plantLog([status(1, "pinChanged")])
        let rig = engine(backup: true, enrollment: enrollment)   // the launch's pruning waits for the signer
        defer { rig.engine.sweepUploadForTesting = nil }
        XCTAssertTrue(enrollment.isBound(gone, to: "owner"), "left: the signer has not named its lines yet")
        rig.store.holdLinesForTheSigner([])   // the signer names its lines: none owed
        XCTAssertFalse(enrollment.isBound(gone, to: "owner"), "pruned once the signer has named its lines")
    }

    /// The other order: at a launch while the iPhone is locked, the signer names its lines while the event log's reading
    /// waits, so the pruning waits for the log; at the unlock, once the reading has settled, it runs, with no foreground
    /// to ask for it. At the red commit it waited for the app's next foreground.
    func testThePruningRunsAtTheUnlockWhenTheSignerNamedItsLinesWhileTheLogWaited() async throws {
        let enrollment = try await verifiedEnrollment()
        let gone = status(5, "pinChanged")
        enrollment.registerLocalEvent(gone)
        try plantLog([status(1, "pinChanged")])
        let log = try root().appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path) }
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the event log's reading waits")
        let rig = engine(backup: true, enrollment: enrollment, store: store)
        defer { rig.engine.sweepUploadForTesting = nil }
        store.holdLinesForTheSigner([])   // the signer names its lines while the log waits: none owed
        XCTAssertTrue(enrollment.isBound(gone, to: "owner"), "left: the log is not read yet")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        await unlock(phone, store)
        XCTAssertFalse(enrollment.isBound(gone, to: "owner"), "pruned once the log is read")
    }

    // MARK: - The app's own writer of the signer's lines (gpt6.2-astra-j.4)

    /// Guard: through the writer the app hands the signer (`MalinoisApp.signerLineWriter`), on a verified phone with backup
    /// on, a line the signer made in this run is bound to the account verified now, as every record written once is; a
    /// line owed from an earlier launch, which nothing ties to an account, is held, as a record written again is (ADR
    /// 0098). The tests before took the engine's own call or a stand-in for the writer, so either flag could pass them.
    func testTheAppsWriterOfTheSignersLinesPassesOnWhetherALineIsItsFirstWriting() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = engine(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let write = MalinoisApp.signerLineWriter(for: rig.engine)
        let made = UUID(), owed = UUID()
        XCTAssertTrue(write(Event.signaturesMissingKind, made, TestApp.date(2026, 11, 19, 3, 0), true), "written")
        XCTAssertTrue(write(Event.signaturesMissingKind, owed, TestApp.date(2026, 11, 19, 3, 1), false), "written")
        let first = try XCTUnwrap(rig.store.events.first { $0.id == made }, "the line made in this run")
        let again = try XCTUnwrap(rig.store.events.first { $0.id == owed }, "the line owed from an earlier launch")
        XCTAssertTrue(enrollment.isBound(first, to: "owner"), "its first writing: bound to the account verified now")
        XCTAssertTrue(enrollment.holdsForGood(again), "written again, nothing naming an account: held")
    }

    // MARK: - This phone's own row over an iCloud copy at the journal's recovery (gpt6.2-astra-j.5, round i's i.12) (red)

    /// A Delete's entry owed is written on this phone where the log has a copy of it from iCloud: Malinois stops after the
    /// entry's journal line and before the log's save. At the next launch the journal's line, this phone's own row, takes
    /// the copy's place in the log, and the launch's save writes it to disk; the note is done. At the red commit the copy
    /// kept the ID, the line was passed over and the note retired, and the next save's checkpoint retired the line, which
    /// left only the copy.
    func testAJournalLineTakesThePlaceOfAnICloudCopyUnderItsIDAtTheLaunch() throws {
        let id = UUID()
        var copy = status(5, "deleted", id: id)
        copy.sourceDevice = "iPhone Air"   // a copy from iCloud
        try plantLog([status(0, "pinChanged"), copy])
        try XCTUnwrap(EventStore.journalLine(for: status(5, "deleted", id: id)))
            .write(to: try root().appendingPathComponent("events.journal"))   // this phone's own row; its log save lost
        try plantNote(id: id, stays: false)
        let store = EventStore(switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(store.events.filter { $0.id == id }.map(\.isMirrored), [false], "this phone's own row; the copy gone")
        let onDisk = try JSONDecoder().decode([Event].self,
                                              from: Data(contentsOf: try root().appendingPathComponent("events.json")))
        XCTAssertEqual(onDisk.filter { $0.id == id }.map(\.isMirrored), [false], "saved: the log on disk has it")
        XCTAssertNil(try notes(), "the note is done: its entry is on disk")
    }

    // MARK: - A damaged enrollment file is damaged, whatever UIKit says (gemini-4-neon-j.2, gpt6.2-astra-j.9) (red)

    /// An enrollment file that opens and does not decode, read while UIKit says the phone is locked, as it can while the
    /// app is made on an unlocked phone: it is damaged, never one that cannot be read yet. A file that cannot be opened is
    /// still read as sealed then (round j's guard). At the red commit the damaged file was read as not readable yet.
    func testAnEnrollmentFileThatDoesNotDecodeIsDamagedWhateverUIKitSaysOfTheLock() async throws {
        let file = try await aVerifiedEnrollmentsFile()
        try Data("{ not the enrollment".utf8).write(to: file)   // opens, and does not decode
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, protectedDataAvailable: { false })
        XCTAssertEqual(enrollment.firstWriting(of: UUID()), .unreadable, "damaged")
    }

    /// The same at a launch, on the real path: a settings reset's entry is owed from an earlier launch, and the enrollment
    /// file is damaged; UIKit says locked as the app is made. The entry is written at this launch, held on this phone
    /// (ADR 0098's decision 4). At the red commit its writing waited for a file that would never read, and nothing asked
    /// again, so the entry was never written.
    func testAResetsEntryOwedIsWrittenAtTheLaunchWhenTheEnrollmentFileIsDamagedWhateverUIKitSays() async throws {
        let file = try await aVerifiedEnrollmentsFile()
        try Data("{ not the enrollment".utf8).write(to: file)   // opens, and does not decode
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, protectedDataAvailable: { false })
        let owner = AppSettings(alarm: true)
        owner.cloudBackup = true
        owner.save()
        let id = UUID()
        UserDefaults.standard.set(id.uuidString, forKey: AppSettings.resetPendingKey)   // owed from an earlier launch
        let settings = AppSettings.load()
        XCTAssertTrue(settings.wasResetAtLoad, "the reset's entry, still owed")
        let rig = engine(settings: settings, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let written = await waitUntil(timeout: 3) { rig.store.events.contains { $0.id == id } }
        XCTAssertTrue(written, "the owed entry, written at this launch")
    }

    // MARK: - Helpers

    /// An installation verified for the account "owner".
    private func verifiedEnrollment() async throws -> CloudEnrollment {
        let file = (EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        return enrollment
    }

    /// The file of an installation verified for the account "owner", for an enrollment to read, or not.
    private func aVerifiedEnrollmentsFile() async throws -> URL {
        let file = (EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
        let first = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await first.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        return file
    }

    /// A Pro engine, disarmed, its settings read (backup as given), the phone unlocked.
    private func engine(backup: Bool, enrollment: CloudEnrollment, store given: EventStore? = nil)
        -> (engine: MonitoringEngine, store: EventStore) {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.cloudBackup = backup
        return engine(settings: settings, enrollment: enrollment, store: given)
    }

    /// A Pro engine with the settings given, the phone unlocked; nothing a sweep offers is sent.
    private func engine(settings: AppSettings, enrollment: CloudEnrollment, store given: EventStore? = nil)
        -> (engine: MonitoringEngine, store: EventStore) {
        let store = given ?? EventStore(switchesForTesting: switches)
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "owner" }
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          protectedDataAvailable: { true }))
        engine.sweepUploadForTesting = { _ in (.synced, nil) }   // each test clears it when it ends
        return (engine, store)
    }

    private func plantLog(_ events: [Event]) throws {
        try JSONEncoder().encode(events).write(to: try root().appendingPathComponent("events.json"))
    }

    /// A Delete's note owed beside the log, for a set-aside log that is no longer there, with the decision given.
    private func plantNote(id: UUID, stays: Bool?) throws {
        let note = EventStore.SetAsideDeleteOwed(id: id, log: "events.corrupt-1762520000.json",
                                                 setAsideAt: Date(timeIntervalSince1970: 1_762_520_000),
                                                 at: TestApp.date(2026, 11, 18, 3, 5), staysOnThisPhone: stays)
        try JSONEncoder().encode([note]).write(to: try root().appendingPathComponent(EventStore.setAsideDeletesOwedFileName))
    }

    /// The Deletes' notes beside the log, decoded; nil when there is no file. A file that cannot be read or decoded fails
    /// the test, never read as none (gpt6.2-astra-j.12).
    private func notes() throws -> [EventStore.SetAsideDeleteOwed]? {
        let url = try root().appendingPathComponent(EventStore.setAsideDeletesOwedFileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode([EventStore.SetAsideDeleteOwed].self, from: Data(contentsOf: url))
    }

    private func status(_ minute: Int, _ kind: String, id: UUID = UUID()) -> Event {
        let start = TestApp.date(2026, 11, 19, 3, minute)
        return Event(id: id, startDate: start, endDate: start, triggeredSensors: [], stateChange: kind)
    }

    private func root() throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// The keys arrive: UIKit says unlocked and the notice is posted; returns once the reading has settled.
    private func unlock(_ phone: LockState, _ store: EventStore, file: StaticString = #filePath, line: UInt = #line) async {
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let read = await waitUntil(timeout: 5) { !store.isWaitingForUnlock }
        XCTAssertTrue(read, "the log is read", file: file, line: line)
        store.drainIOForTesting()
    }

    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
