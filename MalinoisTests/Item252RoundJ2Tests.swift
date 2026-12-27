//
//  Item252RoundJ2Tests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round j2: round j's documents sweep, ruled by the owner on 2026-11-19 ("a, a, wording approved").
//  A record written once goes by the backup rule, as every record written once does; only one written again goes
//  where its first writing went (ADR 0098). The evidence signer says which of its lines are new: a line whose statement
//  this run signed is its first writing (J1). A settings reset's entry is its first writing in the run of the reset,
//  and written again from its note at a later launch (J4, J5). A report owed is retired only by a saved log that has
//  the entry its report wrote, at once when it wrote none (ADR 0099's decision 1; J3). Written before the change: the
//  named red tests fail at that commit; the guards pass on both sides. The signer's own side of J1 is in
//  `Item90SignerTests`; round j's repaired tests are in `Item252RoundJTests`.
//

import XCTest
@testable import Malinois

@MainActor
final class Item252RoundJ2Tests: XCTestCase {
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
        TestIsolation.setUp(folderPrefix: "MalinoisItem252J2")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        for key in Self.defaultsKeys { UserDefaults.standard.removeObject(forKey: key) }
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem252J2Canary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canaryFolder.appendingPathComponent("canary")
    }

    override func tearDown() {
        switches.logSaveFails = false
        switches.journalOpenFails = false
        switches.reportsOwedSetAsideFails = false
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

    // MARK: - J1: a signer's line written once goes by the backup rule (red)

    /// The signer hands over a line whose statement this run signed, as its first writing, on a verified phone with
    /// backup on: it is bound to the account verified now, not marked, and nothing holds its upload, as every record
    /// written once. At the red commit it went through the rule for a record written again, nothing named an account,
    /// and it was held on the phone for good.
    func testASignerLinesFirstWritingIsBoundToTheAccountVerifiedNow() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = engine(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let id = UUID()
        XCTAssertTrue(rig.engine.logSignerLine(Event.signaturesMissingKind, id: id, at: TestApp.date(2026, 11, 19, 3, 0),
                                               firstWriting: true), "written")
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id }, "the line")
        XCTAssertNil(row.keptLocal, "backup on: not marked")
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "bound to the account verified now")
        XCTAssertNil(enrollment.uploadHoldReason(for: row), "nothing holds its upload")
    }

    /// The same with backup off: the line's first writing is marked to stay on this phone, as every record made with
    /// backup off is, and the Event Log gives the backup's reason. At the red commit it was not marked, and the Event
    /// Log gave the account's reason.
    func testASignerLinesFirstWritingWithBackupOffIsMarkedToStay() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = engine(backup: false, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let id = UUID()
        rig.engine.logSignerLine(Event.signaturesMissingKind, id: id, at: TestApp.date(2026, 11, 19, 3, 0),
                                 firstWriting: true)
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id }, "the line")
        XCTAssertEqual(row.keptLocal, true, "marked to stay: backup is off")
        XCTAssertEqual(enrollment.uploadHoldReason(for: row), .backupOff, "the backup's reason")
    }

    // MARK: - J4, J5: a settings reset's entry, written once in its own run, written again from its note (red)

    /// A settings reset's entry owed from an earlier launch (its note still there, Malinois stopped before the entry was
    /// written) that nothing ties to an account: written at this launch, it is held, not bound to the account verified
    /// now, as a record written again is (ADR 0098's decision 2). At the red commit the backup rule bound it to the
    /// account.
    func testAResetsEntryOwedFromAnEarlierLaunchThatNothingTiesToAnAccountIsHeld() async throws {
        let enrollment = try await verifiedEnrollment()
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
        XCTAssertTrue(written, "the owed entry, written")
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id })
        XCTAssertNil(row.keptLocal, "not marked")
        XCTAssertTrue(enrollment.holdsForGood(row), "held: nothing names the account its first writing went to")
        XCTAssertEqual(enrollment.uploadHoldReason(for: row), .unknownAccount, "the Event Log says no account is known")
    }

    /// A settings reset made in this run (the stored settings do not decode, and still show backup off) while the
    /// enrollment file cannot be read on an unlocked phone (damaged, for the moment): its entry is its first writing,
    /// marked to stay, as every record made with backup off is. At the red commit it went through the rule for a record
    /// written again and was not marked.
    func testAResetMadeInThisRunWhileTheEnrollmentFileCannotBeReadIsMarkedWithBackupOff() async throws {
        let file = try await aVerifiedEnrollmentsFile()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)   // cannot be read
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, protectedDataAvailable: { true })
        UserDefaults.standard.set(Data(#"{"gracePeriodSeconds":"not a number","cloudBackup":false}"#.utf8),
                                  forKey: Self.settingsKey)
        let settings = AppSettings.load()
        XCTAssertTrue(settings.wasResetAtLoad, "reset to the defaults in this run")
        XCTAssertFalse(settings.cloudBackup, "backup off, as the damaged settings show it")
        let rig = engine(settings: settings, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let written = await waitUntil(timeout: 3) { rig.store.events.contains { $0.stateChange == "settingsReset" } }
        XCTAssertTrue(written, "the reset's entry")
        let row = try XCTUnwrap(rig.store.events.first { $0.stateChange == "settingsReset" })
        XCTAssertEqual(row.keptLocal, true, "marked to stay: backup is off")
    }

    /// Guard: a settings reset made in this run, which nothing ties to an account yet, is its first writing: bound to the
    /// account verified now by the backup rule, as before round j.
    func testAResetMadeInThisRunIsBoundByTheBackupRule() async throws {
        let enrollment = try await verifiedEnrollment()
        UserDefaults.standard.set(Data(#"{"gracePeriodSeconds":"not a number","cloudBackup":true}"#.utf8),
                                  forKey: Self.settingsKey)
        let settings = AppSettings.load()
        XCTAssertTrue(settings.wasResetAtLoad, "reset to the defaults in this run")
        XCTAssertTrue(settings.cloudBackup, "backup on, as the damaged settings show it")
        let rig = engine(settings: settings, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let written = await waitUntil(timeout: 3) { rig.store.events.contains { $0.stateChange == "settingsReset" } }
        XCTAssertTrue(written, "the reset's entry")
        let row = try XCTUnwrap(rig.store.events.first { $0.stateChange == "settingsReset" })
        XCTAssertNil(row.keptLocal, "backup on: not marked")
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "bound to the account verified now")
    }

    /// Guard: a settings reset made by the load at the unlock (the settings waited at a locked launch, and do not decode
    /// once read) is this run's reset too: its entry is its first writing, bound to the account verified now by the
    /// backup rule.
    func testAResetMadeByTheLoadAtTheUnlockIsItsFirstWritingToo() async throws {
        let enrollment = try await verifiedEnrollment()
        UserDefaults.standard.set(Data(#"{"gracePeriodSeconds":"not a number","cloudBackup":true}"#.utf8),
                                  forKey: Self.settingsKey)
        let canary = canaryFolder.appendingPathComponent("canary")
        try Data("1".utf8).write(to: canary)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: canary.path)   // sealed
        let settings = AppSettings.load()
        XCTAssertTrue(settings.awaitingUnlock, "the settings wait for the unlock")
        settings.useProtectedDataAnswerForTesting { false }
        let rig = engine(settings: settings, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
        settings.resolveIfReadable()   // the unlock: the settings are read, and do not decode
        XCTAssertTrue(settings.wasResetAtLoad, "reset by the load at the unlock")
        let written = await waitUntil(timeout: 3) { rig.store.events.contains { $0.stateChange == "settingsReset" } }
        XCTAssertTrue(written, "the reset's entry")
        let row = try XCTUnwrap(rig.store.events.first { $0.stateChange == "settingsReset" })
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "its first writing: bound by the backup rule")
    }

    // MARK: - J3: a report owed is retired only by a saved log that has its entry (ADR 0099's decision 1) (red)

    /// A report owed from an earlier launch runs and writes its "removed to make room" entry, but the log's saves fail (a
    /// full disk), so no saved log has the entry: the report stays owed on disk, so a stop now loses neither. Once a save
    /// has the entry, the report owed is retired. At the red commit it was retired as soon as its report had run.
    func testAReportOwedStaysOwedUntilASavedLogHasItsEntry() async throws {
        let enrollment = try await verifiedEnrollment()
        let removed = trip(10)
        enrollment.registerLocalEvent(removed)   // tied to the account: an upload missed
        let owed = UUID()
        try plantReportOwed(owed, for: removed)
        switches.logSaveFails = true   // the log's saves fail; the reports owed are still written
        let rig = engine(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.lastUnsyncedRemovalMarker = nil   // an entry is due
        let reported = await waitUntil(timeout: 5) { rig.store.removalsAwaitingReport.isEmpty }
        XCTAssertTrue(reported, "the report ran")
        XCTAssertTrue(rig.store.events.contains { $0.stateChange == "unsyncedRemoved" }, "its entry, in memory only")
        rig.store.drainIOForTesting()
        try await Task.sleep(nanoseconds: 300_000_000)
        rig.store.drainIOForTesting()
        XCTAssertEqual(reportsOwedOnDisk(), [owed], "still owed on disk: no saved log has its entry")
        switches.logSaveFails = false
        rig.store.add(status(30, "pinChanged"))   // the next save lands, the entry with it
        let retired = await waitUntil(timeout: 3) {
            rig.store.drainIOForTesting()
            return reportsOwedOnDisk().isEmpty
        }
        XCTAssertTrue(retired, "retired once a saved log has its entry")
    }

    /// The count limit's own report, made now: a removal at the limit owes its report, whose run writes the "removed to
    /// make room" entry (the engine's marker, stood in for here), while the log's saves fail. The report stays owed on
    /// disk until a saved log has the entry. At the red commit it was retired as soon as its report had run.
    func testTheLimitsOwnReportStaysOwedUntilASavedLogHasItsEntry() async throws {
        switches.logSaveFails = true   // the log's saves fail; the reports owed are still written
        let store = EventStore(switchesForTesting: switches)
        store.keepsNewEventsLocal = { false }   // pending uploads: a removal of one may be an upload missed
        let entry = UUID()
        let marker = status(59, "unsyncedRemoved", id: entry)   // the entry the engine's marker would write
        store.onCountEviction = { [weak store] _, _ in store?.add(marker) }
        for minute in 0..<101 { store.add(status(minute % 50, "pinChanged")) }   // one over the limit
        let reported = await waitUntil(timeout: 5) { store.events.contains { $0.id == entry } }
        XCTAssertTrue(reported, "the report ran, and wrote its entry")
        store.drainIOForTesting()
        try await Task.sleep(nanoseconds: 300_000_000)
        store.drainIOForTesting()
        XCTAssertFalse(reportsOwedOnDisk().isEmpty, "still owed on disk: no saved log has its entry")
        switches.logSaveFails = false
        store.add(status(58, "pinChanged"))   // the next save lands, the entry with it
        let retired = await waitUntil(timeout: 3) {
            store.drainIOForTesting()
            return reportsOwedOnDisk().isEmpty
        }
        XCTAssertTrue(retired, "retired once a saved log has its entry")
    }

    /// Guard: a report owed whose report writes no entry (one was written today, so none is due) is retired once its
    /// report has run, the log's saves failing or not.
    func testAReportOwedWhoseReportWritesNoEntryIsRetiredOnceItHasRun() async throws {
        let enrollment = try await verifiedEnrollment()
        let removed = trip(10)
        enrollment.registerLocalEvent(removed)
        let owed = UUID()
        try plantReportOwed(owed, for: removed)
        switches.logSaveFails = true
        let rig = engine(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.lastUnsyncedRemovalMarker = (at: Date(), watch: nil)   // one written today: none is due
        let reported = await waitUntil(timeout: 5) { rig.store.removalsAwaitingReport.isEmpty }
        XCTAssertTrue(reported, "the report ran")
        XCTAssertFalse(rig.store.events.contains { $0.stateChange == "unsyncedRemoved" }, "no entry written")
        let retired = await waitUntil(timeout: 3) {
            rig.store.drainIOForTesting()
            return reportsOwedOnDisk().isEmpty
        }
        XCTAssertTrue(retired, "retired once its report has run")
    }

    // MARK: - The second documents sweep: K2, K3, K5 and the first's U10

    /// K2 (the owner's "a"): a report owed runs and writes its entry, but neither the log nor the journal can take it, and
    /// Malinois stops. The marker's allowance is spent only once a saved log has the entry, so at the next launch the report
    /// owed, handed over again, writes its entry, and goes once that is saved. At the red commit the allowance was spent
    /// with the entry in memory, so the next run wrote none, and the entry was lost.
    func testAReportsEntryNeverSavedBeforeAStopIsWrittenAtTheNextRun() async throws {
        let enrollment = try await verifiedEnrollment()
        let removed = trip(10)
        enrollment.registerLocalEvent(removed)   // tied to the account: an upload missed
        try plantReportOwed(UUID(), for: removed)
        let journal = try root().appendingPathComponent("events.journal")
        try Data().write(to: journal)   // a journal that is there: one that cannot be opened is then not made anew
        switches.logSaveFails = true   // a full disk: neither the log nor the journal takes the entry
        switches.journalOpenFails = true
        let first = engine(backup: true, enrollment: enrollment)
        defer { first.engine.sweepUploadForTesting = nil }
        first.engine.lastUnsyncedRemovalMarker = nil   // an entry is due
        let reported = await waitUntil(timeout: 5) { first.store.removalsAwaitingReport.isEmpty }
        XCTAssertTrue(reported, "the report ran")
        let entry = try XCTUnwrap(first.store.events.first { $0.stateChange == "unsyncedRemoved" }, "its entry, in memory")
        // What waits for a sweep goes now, while nothing can be saved: nothing of this run's changes later, so nothing of
        // it is saved once the disk takes writes again (this run's engine stays in memory; the app's would have ended).
        let quiet = await waitUntil(timeout: 4) { !first.engine.pendingSweepActive }
        XCTAssertTrue(quiet, "no sweep running")
        await first.engine.retryPendingSync()
        let over = await waitUntil(timeout: 4) { !first.engine.pendingSweepActive }
        XCTAssertTrue(over, "the sweep ended")
        first.store.drainIOForTesting()
        XCTAssertFalse(EventStore.journaledEvents(in: try Data(contentsOf: journal)).contains { $0.id == entry.id },
                       "no journal line for it")
        switches.logSaveFails = false   // Malinois stops; at the next launch the disk takes writes again
        switches.journalOpenFails = false
        let next = engine(backup: true, enrollment: enrollment)
        defer { next.engine.sweepUploadForTesting = nil }
        let written = await waitUntil(timeout: 5) { next.store.events.contains { $0.stateChange == "unsyncedRemoved" } }
        XCTAssertTrue(written, "the entry, written at the next run")
        XCTAssertFalse(next.store.events.contains { $0.id == entry.id }, "written by this run, not the first run's back")
        let retired = await waitUntil(timeout: 3) {
            next.store.drainIOForTesting()
            return reportsOwedOnDisk().isEmpty
        }
        XCTAssertTrue(retired, "the report owed goes once a saved log has its entry")
        XCTAssertNotNil(next.engine.lastUnsyncedRemovalMarker, "the allowance, spent once the entry is saved")
    }

    /// K2 (the owner's "a"): within one run the allowance is spent as its entry is written, saved or not, so a second
    /// removal's report before the first entry is saved writes no second entry; but it is spent for good only once a
    /// saved log has the entry. At the red commit it was spent for good with the entry in memory. The same for the entry that
    /// says that records of this armed session were removed: spent before it is saved, a stop loses it and no later start writes
    /// it (BACKLOG 290, the audit's 235).
    func testWithinARunTheAllowanceHoldsBeforeTheEntryIsSavedAndIsSpentForGoodOnlyOnceItIs() async throws {
        let enrollment = try await verifiedEnrollment()
        switches.logSaveFails = true   // no entry is saved
        let rig = engine(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.lastUnsyncedRemovalMarker = nil   // an entry is due
        let session = UUID().uuidString
        var one = trip(10)
        one.armedSession = session
        let two = trip(11)
        enrollment.registerLocalEvent(one)   // tied to the account: uploads missed
        enrollment.registerLocalEvent(two)
        LateReport.$removalSession.withValue(session) { rig.engine.noteCountEviction([one]) }
        rig.engine.noteCountEviction([two])
        XCTAssertEqual(rig.store.events.filter { $0.stateChange == "unsyncedRemoved" }.count, 1, "one entry in the run")
        XCTAssertNil(rig.engine.lastUnsyncedRemovalMarker, "not spent for good: its entry is not saved")
        XCTAssertTrue(rig.store.events.contains { $0.stateChange == Event.sessionRecordsRemovedKind }, "the session's - a control")
        XCTAssertNil(UserDefaults.standard.string(forKey: MonitoringEngine.sessionRemovalEntryKey), "nor is the session's")
        switches.logSaveFails = false
        rig.store.add(status(30, "pinChanged"))   // the next save lands, the entry with it
        let spent = await waitUntil(timeout: 3) {
            rig.store.drainIOForTesting()
            return rig.engine.lastUnsyncedRemovalMarker != nil
        }
        XCTAssertTrue(spent, "spent for good once a saved log has the entry")
        XCTAssertEqual(UserDefaults.standard.string(forKey: MonitoringEngine.sessionRemovalEntryKey), session,
                       "and so is the session's - a control")
    }

    /// K2 (the owner's "a"): the bindings' pruning keeps the account bindings of the records a report still owed names,
    /// which its next run reads; a record it could no longer tie to an account would count as no upload missed. At the
    /// red commit a pruning after the report had run took them, the report still owed.
    func testThePruningKeepsTheBindingsOfTheRecordsAReportStillOwedNames() async throws {
        let enrollment = try await verifiedEnrollment()
        let removed = trip(10)
        enrollment.registerLocalEvent(removed)
        try plantLog([status(0, "pinChanged")])
        try plantReportOwed(UUID(), for: removed)
        switches.logSaveFails = true   // its entry is never saved: the report stays owed
        let rig = engine(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.lastUnsyncedRemovalMarker = nil
        let reported = await waitUntil(timeout: 5) { rig.store.removalsAwaitingReport.isEmpty }
        XCTAssertTrue(reported, "the report ran")
        rig.store.holdLinesForTheSigner([])   // the signer has named its lines: a pruning may run
        rig.engine.pruneCloudBindingsIfReadable()
        XCTAssertTrue(enrollment.isBound(removed, to: "owner"), "kept while its report is owed")
    }

    /// K3: the file of reports owed can be neither read nor set aside, so it is frozen and never written, and a log write
    /// that drops an event a report owed names is refused while it is owed. A report owed made then is retired once its
    /// report has run, its entry written, and the refused write goes then, so the log's writes go on. At the log's limit
    /// every write drops a row and owes its report: at `ea9b330d` the refused write went only with a later one, so the last
    /// write of a run never reached the disk (chain j's suite). The test reads the log on disk, since the flag Home reads
    /// is set a turn after a write fails, and a check of it could come before.
    func testWithTheReportsFileFrozenAReportOwedIsRetiredOnceItHasRun() async throws {
        let reports = try root().appendingPathComponent(EventStore.reportsOwedFileName)
        try Data("[]".utf8).write(to: reports)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: reports.path)   // cannot be read
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: reports.path) }
        switches.reportsOwedSetAsideFails = true   // nor set aside: frozen
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        store.keepsNewEventsLocal = { false }   // pending uploads: a removal of one may be an upload missed
        let marker = status(59, "unsyncedRemoved")   // the entry the engine's marker would write
        store.onCountEviction = { [weak store] _, _ in store?.add(marker) }
        for minute in 0..<101 { store.add(status(minute % 50, "pinChanged")) }   // one over the limit
        let reported = await waitUntil(timeout: 5) { store.events.contains { $0.id == marker.id } }
        XCTAssertTrue(reported, "the report ran, and wrote its entry")
        let last = status(58, "pinChanged")
        store.add(last)   // at the limit: this write drops a row too, and is refused while that row's report is owed
        let log = try root().appendingPathComponent("events.json")
        let saved = await waitUntil(timeout: 5) {
            store.drainIOForTesting()
            let onDisk = (try? JSONDecoder().decode([Event].self, from: Data(contentsOf: log))) ?? []
            return onDisk.contains { $0.id == last.id } && onDisk.contains { $0.id == marker.id }
        }
        XCTAssertTrue(saved, "the log's writes go on: the last write, with the report's entry, reaches the disk")
    }

    /// K5 (the owner's "a"): at a launch while the iPhone is locked after its first unlock, the settings can be read and
    /// do not decode, so they are reset while the event log's reading waits, and the reset's record waits with it.
    /// Malinois is stopped before the unlock. The reset's binding was registered when the reset was recorded, so at the
    /// next launch its record, written again, goes to the account of the reset, not held. At the red commit of round j2's
    /// first fix no binding was registered before the wait, and the record was held for good.
    func testAResetsBindingIsRegisteredAtTheResetSoAStopInTheWaitKeepsItsAccount() async throws {
        let enrollment = try await verifiedEnrollment()
        UserDefaults.standard.set(Data(#"{"gracePeriodSeconds":"not a number","cloudBackup":true}"#.utf8),
                                  forKey: Self.settingsKey)
        let settings = AppSettings.load()
        XCTAssertTrue(settings.wasResetAtLoad, "reset to the defaults in this run")
        try plantLog([status(0, "pinChanged")])
        let log = try root().appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path) }
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the event log's reading waits")
        let rig = engine(settings: settings, enrollment: enrollment, store: store)
        XCTAssertFalse(store.events.contains { $0.stateChange == "settingsReset" }, "the record waits for the reading")
        rig.engine.sweepUploadForTesting = nil
        let id = try XCTUnwrap(settings.pendingResetID, "the reset's note")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)   // stopped; next launch
        let relaunched = AppSettings.load()
        XCTAssertTrue(relaunched.wasResetAtLoad, "its record still owed")
        let next = engine(settings: relaunched, enrollment: enrollment)
        defer { next.engine.sweepUploadForTesting = nil }
        let written = await waitUntil(timeout: 3) { next.store.events.contains { $0.id == id } }
        XCTAssertTrue(written, "the record, written at the next launch")
        let row = try XCTUnwrap(next.store.events.first { $0.id == id })
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "bound to the account of the reset, not held")
    }

    /// Guard (the first sweep's U10): a line written again whose binding write fails (a full disk) has the binding owed,
    /// as it is, and written by the next write that succeeds.
    func testALineWrittenAgainWhoseBindingWriteFailsHasItWrittenByTheNextWrite() async throws {
        let (enrollment, file) = try await verifiedEnrollmentAndItsFile()
        let id = UUID()
        var copy = status(20, Event.signaturesMissingKind, id: id)
        copy.sourceDevice = "iPhone Air"   // this phone's own line, back from iCloud as a copy
        let owners = try XCTUnwrap(enrollment.authorize(account: "owner"), "the account's lease")
        XCTAssertTrue(enrollment.registerRemoteEvents([copy], lease: owners), "the fetch notes whose copy it is")
        let rig = engine(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let folder = file.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)   // a full disk
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        rig.engine.logSignerLine(Event.signaturesMissingKind, id: id, at: TestApp.date(2026, 11, 19, 3, 20))
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id && !$0.isMirrored }, "the line, written again")
        XCTAssertFalse(enrollment.isBound(row, to: "owner"), "not on disk yet")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        enrollment.registerLocalEvent(status(21, "pinChanged"))   // the next write that succeeds
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "its binding, written by the next write")
    }

    /// Guard (the first sweep's U10): a line written again while the enrollment file cannot be read on an unlocked phone
    /// (damaged, for the moment) and that nothing ties to an account is owed a binding to no account, written at the
    /// file's next read. The enrollment is made while the file cannot be read, so it has never read it; and the file is
    /// read again before the hold is asked, which reads only what was read (round j4: gemini-4-neon-j.5 showed that,
    /// made before the file was closed, it had read it, and this test never reached the unread file's branch).
    func testALineWrittenAgainWhileTheFileCannotBeReadIsHeldOnceTheFileIsRead() async throws {
        let file = try await aVerifiedEnrollmentsFile()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)   // cannot be read
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let damaged = CloudEnrollment(file: file, authenticate: { _ in true }, protectedDataAvailable: { true })
        let rig = engine(backup: true, enrollment: damaged)
        defer { rig.engine.sweepUploadForTesting = nil }
        let id = UUID()
        rig.engine.logSignerLine(Event.signaturesMissingKind, id: id, at: TestApp.date(2026, 11, 19, 3, 20))
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id }, "the line, written again")
        XCTAssertNil(damaged.enrolledAccount, "the file not read yet")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertEqual(damaged.enrolledAccount, "owner", "the file's next read")
        XCTAssertTrue(damaged.holdsForGood(row), "at the file's next read: bound to no account")
    }

    // MARK: - Helpers

    private struct OwedReportOnDisk: Encodable {
        let id: UUID
        let events: [Event]
        let watch: Date?
        let session: String?
    }

    private struct OwedReportRead: Decodable {
        let id: UUID
    }

    /// An installation verified for the account "owner".
    private func verifiedEnrollment() async throws -> CloudEnrollment {
        try await verifiedEnrollmentAndItsFile().0
    }

    /// An installation verified for the account "owner", and its file.
    private func verifiedEnrollmentAndItsFile() async throws -> (CloudEnrollment, URL) {
        let file = (EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        return (enrollment, file)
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
    private func engine(backup: Bool, enrollment: CloudEnrollment) -> (engine: MonitoringEngine, store: EventStore) {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.cloudBackup = backup
        return engine(settings: settings, enrollment: enrollment)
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

    /// A report owed from an earlier launch, for one removed record, beside the log.
    private func plantReportOwed(_ id: UUID, for removed: Event) throws {
        let owed = [OwedReportOnDisk(id: id, events: [removed], watch: nil, session: nil)]
        try JSONEncoder().encode(owed).write(to: try root().appendingPathComponent(EventStore.reportsOwedFileName))
    }

    /// The reports owed on disk, by ID; none when the file is not there. A file that cannot be read or decoded fails the
    /// test and is never read as none, so no retirement passes on it (round j4: gpt6.2-astra-j.12).
    private func reportsOwedOnDisk(file: StaticString = #filePath, line: UInt = #line) -> [UUID] {
        guard let root = EventStore.rootOverrideForTesting else {
            XCTFail("no test folder", file: file, line: line)
            return [UUID()]
        }
        let url = root.appendingPathComponent(EventStore.reportsOwedFileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try JSONDecoder().decode([OwedReportRead].self, from: Data(contentsOf: url)).map(\.id)
        } catch {
            XCTFail("the reports owed could not be read: \(error)", file: file, line: line)
            return [UUID()]   // never none
        }
    }

    private func trip(_ minute: Int) -> Event {
        let start = TestApp.date(2026, 11, 19, 3, minute)
        return Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion], motionTrace: [0.5, 1.5])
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

    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
