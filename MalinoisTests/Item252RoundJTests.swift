//
//  Item252RoundJTests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round j (the owner, 2026-11-19: "b, Mythos now", then "a", then "ADR 0098 and 0099 approved,
//  wording approved"): gpt6.2-astra's look at round i, answered as two rules, with the paths the second path inventory
//  added. ADR 0098: a record written again goes only where its first writing went, to the account its binding or its
//  copy from iCloud names, and is held where nothing names one; a Delete's binding is written with its note; a file not
//  yet readable defers the writing; the bindings' pruning waits for the evidence signer; a settings reset's entry waits
//  for the event log's reading. ADR 0099: nothing saved is retired, and no report runs, on the strength of what is only
//  in memory; the restore owed is decided on the log as first read; no Delete while its note cannot be saved. Written
//  before the change: the named red tests fail at that commit; the guards pass on both sides. A plain file with its read
//  permission removed stands in for a sealed file, with UIKit's answers given.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item252RoundJTests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated private static let defaultsKeys = ["com.malinois.cloudRetention.lastRun",
                                                   "com.malinois.cloudRetention.lastAttempt",
                                                   "com.malinois.beats.sessions", "com.malinois.beats.sessionsSeeded",
                                                   AppSettings.resetPendingKey]
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated private var canary: URL { canaryFolder.appendingPathComponent("canary") }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem252J")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        for key in Self.defaultsKeys { UserDefaults.standard.removeObject(forKey: key) }
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem252JCanary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canary
    }

    override func tearDown() {
        switches.logSaveFails = false
        switches.journalOpenFails = false
        switches.afterTheLogIsRead = nil
        MonitoringEngine.stopAfterTheDeletesNoteForTesting = false
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) }
        else { defaults.removeObject(forKey: Self.settingsKey) }
        for key in Self.defaultsKeys { defaults.removeObject(forKey: key) }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.settingsKey + ".corrupt-") {
            defaults.removeObject(forKey: key)
        }
        try? FileManager.default.removeItem(at: canaryFolder)
        AppSettings.canaryURLOverrideForTesting = nil
        Self.unsealTheStoresFiles()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - ADR 0098's decision 1: the first writing's account (i.1, the inventory's P1b and P1c) (red)

    /// The evidence signer's line went up to the account "owner", its row and binding have since gone, and its copy came
    /// back from that account (the fetch notes which account a copy came from). Another account, "other", is verified
    /// on this phone now. Written again, the line is bound to "owner", whose copy it is, and "other"'s lease does not
    /// let it upload. At the red commit it was bound to the account verified now.
    func testALineWrittenAgainGoesOnlyToTheAccountItsCopyCameFrom() async throws {
        let enrollment = try await verifiedEnrollment()
        let id = UUID()
        let kind = Event.signaturesMissingKind
        var copy = status(20, kind, id: id)
        copy.sourceDevice = "iPhone Air"   // this phone's own line, lost here, back from iCloud as a copy
        let owners = try XCTUnwrap(enrollment.authorize(account: "owner"), "the account's lease")
        XCTAssertTrue(enrollment.registerRemoteEvents([copy], lease: owners), "the fetch notes whose copy it is")
        let other = await enrollment.enroll(account: "other", resolve: { "other" })
        try XCTSkipUnless(other, "the second account could not be verified")
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.store.mergeFromCloud([copy])
        rig.engine.logSignerLine(kind, id: id, at: TestApp.date(2026, 11, 18, 3, 20))
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id && !$0.isMirrored }, "this phone's own line")
        XCTAssertNil(row.keptLocal, "it went up: not marked to stay")
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "bound to the account its copy came from")
        let othersLease = try XCTUnwrap(enrollment.authorize(account: "other"), "the verified account's lease")
        XCTAssertFalse(enrollment.authorizeUpload(event: row, lease: othersLease), "never to the account verified now")
    }

    /// The same with no copy at all, backup on: nothing names the account its first writing went to, so it is bound to no
    /// account and not marked, and the Event Log says it has no verified account. At the red commit it was bound to the
    /// account verified now (P1c).
    func testALineWrittenAgainThatNothingTiesToAnAccountIsHeldNotBoundToTheAccountVerifiedNow() async throws {
        let enrollment = try await verifiedEnrollment()
        let other = await enrollment.enroll(account: "other", resolve: { "other" })
        try XCTSkipUnless(other, "the second account could not be verified")
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let id = UUID()
        rig.engine.logSignerLine(Event.signaturesMissingKind, id: id, at: TestApp.date(2026, 11, 18, 3, 20))
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id }, "the line, written again")
        XCTAssertNil(row.keptLocal, "not marked")
        XCTAssertTrue(enrollment.holdsForGood(row), "bound to no account")
        XCTAssertEqual(enrollment.uploadHoldReason(for: row), .unknownAccount, "the Event Log says no account is known")
    }

    // MARK: - ADR 0098's decision 4: a file not yet readable defers the writing; a damaged one does not (i.3) (red)

    /// The line's first writing went, bound to "owner". Written again with backup off while the enrollment file cannot
    /// be read on an unlocked phone (damaged, for the moment): it is written, not marked, and once the file reads again
    /// its binding is the account's, as it was. At the red commit the switch decided it: marked to stay for good.
    func testALineWrittenAgainWhileTheEnrollmentFileCannotBeReadOnAnUnlockedPhoneIsNotMarked() async throws {
        let file = try await aVerifiedEnrollmentsFile()
        let id = UUID()
        CloudEnrollment(file: file, authenticate: { _ in true }).registerLocalEvent(status(5, "line", id: id))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)   // cannot be read
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, protectedDataAvailable: { true })
        let rig = proRig(backup: false, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.logSignerLine(Event.signaturesMissingKind, id: id, at: TestApp.date(2026, 11, 18, 3, 5))
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id }, "the line, written again")
        XCTAssertNil(row.keptLocal, "not marked: its first writing went")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "its binding, the account's, as it was")
    }

    /// The same while the enrollment file is sealed (before the first unlock): the line is not written yet, and its
    /// writer says so, so the signer writes it later. At the red commit it was written, and marked by the switch.
    func testALineWrittenAgainWhileTheEnrollmentFileIsSealedWaits() async throws {
        let file = try await aVerifiedEnrollmentsFile()
        let id = UUID()
        CloudEnrollment(file: file, authenticate: { _ in true }).registerLocalEvent(status(5, "line", id: id))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)   // sealed
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, protectedDataAvailable: { false })
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let wrote = rig.engine.logSignerLine(Event.signaturesMissingKind, id: id, at: TestApp.date(2026, 11, 18, 3, 5))
        XCTAssertFalse(wrote, "the writing waits for the file")
        XCTAssertFalse(rig.store.events.contains { $0.id == id }, "nothing written yet")
    }

    // MARK: - ADR 0098's decision 3: a Delete's binding goes with its note (i.4, the inventory's P2d) (red)

    /// Another account has been seen, so new records are held for good; backup is on, so the Delete's note says its entry
    /// goes. Malinois stops during the Delete, the log gone and its entry not yet written. At the next launch the original
    /// account is resolved again, which ends the hold for new records, and the note's entry is written: it is held, as the
    /// account's hold was at the Delete, and never sent. At the red commit no binding was written with the note, and the
    /// entry went to the account.
    func testADeletesBindingIsWrittenWithItsNoteSoTheHoldAtTheDeleteOutlivesAStop() async throws {
        let enrollment = try await verifiedEnrollment()
        XCTAssertNil(enrollment.authorize(account: "other"), "another account seen: new records are held")
        let rig = proRig(backup: true, enrollment: enrollment)
        let url = try plantSetAsideLog(rig.store)
        MonitoringEngine.stopAfterTheDeletesNoteForTesting = true
        _ = await rig.engine.deleteSetAsideLog(SetAsideLog(url: url))   // Malinois stops after the note
        MonitoringEngine.stopAfterTheDeletesNoteForTesting = false
        rig.engine.sweepUploadForTesting = nil
        rig.store.drainIOForTesting()
        try FileManager.default.removeItem(at: url)   // the store's delete had removed the log when Malinois stopped
        let note = try XCTUnwrap(notes()?.first, "the note")
        XCTAssertEqual(note.staysOnThisPhone, false, "backup on: the note says the entry goes")
        XCTAssertNotNil(enrollment.authorize(account: "owner"), "the original account, resolved again")
        let next = proRig(backup: true, enrollment: enrollment)   // the next launch hands the note's entry over
        defer { next.engine.sweepUploadForTesting = nil }
        // Every sweep of this launch takes the lease and checks each binding, as the app does: its first can run before
        // the entry is looked at below, and a sweep without the lease checks only what is marked to stay.
        next.engine.requiresCloudLeaseForTesting = true
        let written = await waitUntil(timeout: 5) { next.store.events.contains { $0.id == note.id } }
        XCTAssertTrue(written, "the owed entry, written")
        let row = try XCTUnwrap(next.store.events.first { $0.id == note.id })
        XCTAssertNil(row.keptLocal, "not marked: the note said it goes")
        XCTAssertTrue(enrollment.holdsForGood(row), "held, as the account's hold was at the Delete")
        await sweep(next.engine)
        XCTAssertFalse(next.offered.contains(note.id), "never sent")
    }

    /// A Delete's note says its entry goes, but no binding was ever written for it and no copy came back (a note from
    /// before round j, its Delete stopped): nothing names an account, so the entry written again is held, not marked,
    /// and never sent. At the red commit it went to the account verified then.
    func testAnOwedEntryThatNothingTiesToAnAccountIsHeldThoughItsNoteSaysItGoes() async throws {
        let enrollment = try await verifiedEnrollment()
        let id = UUID()
        try plantLog([status(1, "pinChanged")])
        try plantNote(id: id, stays: false)
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        // Every sweep of this launch takes the lease and checks each binding, as the app does: its first can run before
        // the entry is looked at below, and a sweep without the lease checks only what is marked to stay.
        rig.engine.requiresCloudLeaseForTesting = true
        let written = await waitUntil(timeout: 5) { rig.store.events.contains { $0.id == id } }
        XCTAssertTrue(written, "the owed entry, written")
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id })
        XCTAssertNil(row.keptLocal, "not marked: its note said it goes")
        XCTAssertTrue(enrollment.holdsForGood(row), "held: nothing names the account it went to")
        await sweep(rig.engine)
        XCTAssertFalse(rig.offered.contains(id), "never sent")
    }

    /// The opposite case (the documents sweep's U3): the account is verified and nothing is held at the Delete, so the
    /// binding written with the note names the account. Malinois stops during the Delete, the log gone. Another account is
    /// verified before the next launch: the note's entry, written then, is bound to the account of the Delete and waits
    /// for it, never going to the account verified now. At the red commit it was bound to the account verified then.
    func testADeletesEntryWrittenAfterAnotherAccountIsVerifiedGoesOnlyToTheAccountOfTheDelete() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = proRig(backup: true, enrollment: enrollment)
        let url = try plantSetAsideLog(rig.store)
        MonitoringEngine.stopAfterTheDeletesNoteForTesting = true
        _ = await rig.engine.deleteSetAsideLog(SetAsideLog(url: url))   // Malinois stops after the note
        MonitoringEngine.stopAfterTheDeletesNoteForTesting = false
        rig.engine.sweepUploadForTesting = nil
        rig.store.drainIOForTesting()
        try FileManager.default.removeItem(at: url)   // the store's delete had removed the log when Malinois stopped
        let note = try XCTUnwrap(notes()?.first, "the note")
        let other = await enrollment.enroll(account: "other", resolve: { "other" })
        try XCTSkipUnless(other, "the second account could not be verified")
        let next = proRig(backup: true, enrollment: enrollment)   // the next launch hands the note's entry over
        defer { next.engine.sweepUploadForTesting = nil }
        let written = await waitUntil(timeout: 5) { next.store.events.contains { $0.id == note.id } }
        XCTAssertTrue(written, "the owed entry, written")
        let row = try XCTUnwrap(next.store.events.first { $0.id == note.id })
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "bound to the account of the Delete")
        let othersLease = try XCTUnwrap(enrollment.authorize(account: "other"), "the verified account's lease")
        XCTAssertFalse(enrollment.authorizeUpload(event: row, lease: othersLease), "never to the account verified now")
    }

    // MARK: - ADR 0098's decision 5: the pruning waits for the signer (the limit D1; D11b) (red)

    /// A signer's line went up bound to the account and its row has since gone; the signer will write it again. The
    /// launch's pruning, before the signer has named the lines it owes, leaves its binding; once the signer names it,
    /// the binding stays for its writing; once no line is owed, a pruning takes it. At the red commit the launch's
    /// pruning took it at once.
    func testThePruningWaitsUntilTheSignerHasNamedTheLinesItOwes() async throws {
        let enrollment = try await verifiedEnrollment()
        let line = status(5, "line")
        enrollment.registerLocalEvent(line)   // its first writing, bound to the account
        try plantLog([status(1, "pinChanged")])
        let rig = proRig(backup: true, enrollment: enrollment)   // the launch's pruning runs in the engine's making
        defer { rig.engine.sweepUploadForTesting = nil }
        XCTAssertTrue(enrollment.isBound(line, to: "owner"), "left: the signer has not named its lines yet")
        rig.store.holdLinesForTheSigner([line.id])   // the signer names the line it owes
        rig.engine.pruneCloudBindingsIfReadable()   // a foreground's pruning
        XCTAssertTrue(enrollment.isBound(line, to: "owner"), "left for its next writing")
        rig.store.holdLinesForTheSigner([])   // written since
        rig.engine.pruneCloudBindingsIfReadable()
        XCTAssertFalse(enrollment.isBound(line, to: "owner"), "pruned once no line is owed")
    }

    /// A settings reset's record is still owed (its note pending) and its row is not in the log: a pruning leaves its
    /// binding for its next writing. At the red commit the pruning took it.
    func testThePruningLeavesTheBindingOfASettingsResetsRecordStillOwed() async throws {
        let enrollment = try await verifiedEnrollment()
        let reset = status(5, "settingsReset")
        enrollment.registerLocalEvent(reset)   // its first writing, bound to the account
        UserDefaults.standard.set(reset.id.uuidString, forKey: AppSettings.resetPendingKey)   // still owed
        try plantLog([status(1, "pinChanged")])
        let store = EventStore(switchesForTesting: switches)
        store.holdLinesForTheSigner([])   // the signer has named its lines: none
        let rig = proRig(backup: true, enrollment: enrollment, store: store)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.pruneCloudBindingsIfReadable()
        XCTAssertTrue(enrollment.isBound(reset, to: "owner"), "left for its next writing")
    }

    // MARK: - ADR 0098's decision 6: a settings reset's entry (i.10; the inventory's D4) (red)

    /// The stored settings do not decode, so they are reset, while the event log's reading waits. The reset's entry is
    /// not written until the reading has settled, and its note stays until a saved log has the entry. At the red
    /// commit the entry was written in the wait and the note cleared at once.
    func testASettingsResetsEntryWaitsForTheReadingAndItsNoteForASavedLog() async throws {
        UserDefaults.standard.set(Data(#"{"gracePeriodSeconds":"not a number","cloudBackup":true}"#.utf8),
                                  forKey: Self.settingsKey)
        let settings = AppSettings.load()
        XCTAssertTrue(settings.wasResetAtLoad, "reset to the defaults")
        try plantLog([status(0, "pinChanged")])
        let log = try root().appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the event log's reading waits")
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming))
        _ = engine
        XCTAssertFalse(store.events.contains { $0.stateChange == "settingsReset" }, "not written while the reading waits")
        XCTAssertNotNil(UserDefaults.standard.object(forKey: AppSettings.resetPendingKey), "its note, still owed")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        await unlock(phone, store)
        let written = await waitUntil(timeout: 3) { store.events.contains { $0.stateChange == "settingsReset" } }
        XCTAssertTrue(written, "written once the reading has settled")
        store.drainIOForTesting()
        let cleared = await waitUntil(timeout: 3) {
            UserDefaults.standard.object(forKey: AppSettings.resetPendingKey) == nil
        }
        XCTAssertTrue(cleared, "its note goes once a saved log has the entry")
    }

    /// A reset's entry is on disk from an earlier launch and its note was never cleared (Malinois stopped first). At a
    /// locked launch it is not written again: at the unlock the saved row is the reset's, with its own time. At the red
    /// commit it was written again in the wait, and its copy, with the later launch's time, took the saved row's place.
    func testASettingsResetsEntryAlreadyOnDiskKeepsItsTimeAtALockedLaunch() async throws {
        let owner = AppSettings(alarm: true)
        owner.requireGuidedAccess = false
        owner.save()
        let id = UUID()
        UserDefaults.standard.set(id.uuidString, forKey: AppSettings.resetPendingKey)
        let settings = AppSettings.load()
        XCTAssertTrue(settings.wasResetAtLoad, "the reset's entry still owed, as far as the settings know")
        let original = TestApp.date(2026, 11, 18, 3, 0)
        try plantLog([Event(id: id, startDate: original, endDate: original, triggeredSensors: [],
                            stateChange: "settingsReset")])
        let log = try root().appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming))
        _ = engine
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        await unlock(phone, store)
        store.drainIOForTesting()
        let rows = store.events.filter { $0.id == id }
        XCTAssertEqual(rows.count, 1, "one entry")
        XCTAssertEqual(rows.first?.startDate, original, "the reset's own time")
        let cleared = await waitUntil(timeout: 3) {
            UserDefaults.standard.object(forKey: AppSettings.resetPendingKey) == nil
        }
        XCTAssertTrue(cleared, "its note goes: the log as read has the record")
    }

    /// The reset's record is written, but the log's saves fail, so no saved log has it: its note stays owed. At the red
    /// commit it was cleared as soon as the record was handed to the store.
    func testASettingsResetsNoteStaysUntilASavedLogHasItsRecord() async throws {
        UserDefaults.standard.set(Data(#"{"gracePeriodSeconds":"not a number","cloudBackup":true}"#.utf8),
                                  forKey: Self.settingsKey)
        let settings = AppSettings.load()
        XCTAssertTrue(settings.wasResetAtLoad, "reset to the defaults")
        switches.logSaveFails = true
        let store = EventStore(switchesForTesting: switches)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming))
        _ = engine
        XCTAssertTrue(store.events.contains { $0.stateChange == "settingsReset" }, "the record, written")
        store.drainIOForTesting()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNotNil(UserDefaults.standard.object(forKey: AppSettings.resetPendingKey),
                        "its note, owed until a saved log has the record")
    }

    // MARK: - ADR 0099's decision 1: written means saved (i.2; the inventory's D1c) (red)

    /// A Delete's note is owed; its entry is written while the event log's reading waits, and the journal cannot take
    /// it: it is in memory only. At the unlock the log's write fails (a full disk). The note stays owed: no saved log
    /// has the entry. At the red commit the notes' reader took the entry in memory for written and removed the note.
    func testAtTheUnlockADeletesNoteIsNotRetiredByAnEntryOnlyInMemory() async throws {
        try plantLog([status(0, "pinChanged")])
        let root = try root()
        try Data().write(to: root.appendingPathComponent("events.journal"))   // a journal there, which takes nothing now
        let id = UUID()
        try plantNote(id: id, stays: false)
        let log = root.appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits")
        switches.journalOpenFails = true
        store.add(status(5, "deleted", id: id))   // the Delete's entry, in memory only
        switches.journalOpenFails = false
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        switches.logSaveFails = true   // the reload's write of the log fails
        await unlock(phone, store)
        XCTAssertEqual(try notes()?.map(\.id), [id], "the note stays owed")
    }

    /// Guard: a Delete's note whose entry the journal on disk has is done: the launch's reading retires it, though the
    /// log's saves fail (the journal's lines are on disk).
    func testADeletesNoteWhoseEntryTheJournalHasIsRetiredAtTheLaunch() throws {
        let id = UUID()
        try plantLog([status(0, "pinChanged")])
        try XCTUnwrap(EventStore.journalLine(for: status(5, "deleted", id: id)))
            .write(to: try root().appendingPathComponent("events.journal"))
        try plantNote(id: id, stays: false)
        switches.logSaveFails = true
        let store = EventStore(switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertNil(try notes(), "retired: the journal has its entry")
    }

    /// A Delete's note is owed, and the log has only a copy of its entry from iCloud. The note stays owed: a copy is not
    /// this phone's row. At the red commit any row under the ID retired it.
    func testADeletesNoteIsNotRetiredByAnICloudCopyOfItsEntry() throws {
        let id = UUID()
        var copy = status(5, "deleted", id: id)
        copy.sourceDevice = "iPhone Air"   // a copy from iCloud
        try plantLog([status(0, "pinChanged"), copy])
        try plantNote(id: id, stays: false)
        let store = EventStore(switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(try notes()?.map(\.id), [id], "the note stays owed")
    }

    // MARK: - ADR 0099's decision 2: one list, drained once the reading has settled (i.7; the inventory's D1b) (red)

    /// A report of a removal is owed. At the unlock the log and the journal are read and the report is handed over; then
    /// the keys go again before the Deletes' notes are read, so the reading waits again. The report does not run during
    /// that wait; it runs once the reading has settled, once. At the red commit it ran during the wait.
    func testAReportHandedOverAtTheReloadWaitsWhenTheReadingWaitsAgainAtTheNotes() async throws {
        try plantLog([status(0, "pinChanged")])
        let root = try root()
        let removed = trip(1)
        let owed = [OwedReportOnDisk(id: UUID(), events: [removed], watch: nil, session: nil)]
        try JSONEncoder().encode(owed).write(to: root.appendingPathComponent(EventStore.reportsOwedFileName))
        try plantNote(id: UUID(), stays: false)
        let notesFile = root.appendingPathComponent(EventStore.setAsideDeletesOwedFileName)
        let log = root.appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits")
        let heard = Names()
        store.onCountEviction = { events, _ in heard.add(events.map(\.id.uuidString)) }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        switches.afterTheLogIsRead = {
            try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: notesFile.path)
            phone.unlocked = false   // the keys go again, after the log was read
        }
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let reloaded = await waitUntil(timeout: 3) { !phone.unlocked }
        XCTAssertTrue(reloaded, "the reload read the log, and the keys went")
        switches.afterTheLogIsRead = nil
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits again, at the notes")
        let early = await waitUntil(timeout: 1) { !heard.all.isEmpty }
        XCTAssertFalse(early, "the report waits for the reading to settle")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: notesFile.path)
        await unlock(phone, store)
        let ran = await waitUntil(timeout: 3) { !heard.all.isEmpty }
        XCTAssertTrue(ran, "it runs once the reading has settled")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(heard.all, [removed.id.uuidString], "once")
    }

    /// Guard: a report is owed for a removed record whose line the journal still has. At the unlock the reading waits again
    /// at the journal, so the report is held, not taken; at the next unlock the journal brings the record back and the
    /// report goes with it, never run: the record was not lost (codex-26, round i's N4).
    func testAReportForARecordTheJournalBringsBackDoesNotRunAfterASecondWait() async throws {
        try plantLog([status(0, "pinChanged")])
        let root = try root()
        let removed = trip(1)
        let owed = [OwedReportOnDisk(id: UUID(), events: [removed], watch: nil, session: nil)]
        try JSONEncoder().encode(owed).write(to: root.appendingPathComponent(EventStore.reportsOwedFileName))
        let journal = root.appendingPathComponent("events.journal")
        try XCTUnwrap(EventStore.journalLine(for: removed)).write(to: journal)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: journal.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the journal is sealed: the reading waits")
        let heard = Names()
        store.onCountEviction = { events, _ in heard.add(events.map(\.id.uuidString)) }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
        switches.afterTheLogIsRead = {
            try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: journal.path)
            phone.unlocked = false   // the keys go again, after the log was read
        }
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let reloaded = await waitUntil(timeout: 3) { !phone.unlocked }
        XCTAssertTrue(reloaded, "the reload read the log, and the keys went")
        switches.afterTheLogIsRead = nil
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits again, at the journal")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
        await unlock(phone, store)
        XCTAssertTrue(store.events.contains { $0.id == removed.id }, "the journal brought the record back")
        let ran = await waitUntil(timeout: 1) { !heard.all.isEmpty }
        XCTAssertFalse(ran, "its report never ran")
    }

    /// The log has as many status entries as the limit allows; one more was made while the reading waited, so the
    /// unlock's recovery removes the oldest and the limit's own report is made. The keys go again before the Deletes'
    /// notes are read: the report does not run during that wait. At the red commit it ran.
    func testTheLimitsOwnReportAtTheReloadWaitsWhenTheReadingWaitsAgain() async throws {
        try plantLog((0..<100).map { status($0 % 50, "pinChanged") })
        let root = try root()
        try plantNote(id: UUID(), stays: false)
        let notesFile = root.appendingPathComponent(EventStore.setAsideDeletesOwedFileName)
        let log = root.appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits")
        store.add(status(59, "pinChanged"))   // one more, made while the reading waits
        let heard = Names()
        store.onCountEviction = { events, _ in heard.add(events.map(\.id.uuidString)) }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        switches.afterTheLogIsRead = {
            try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: notesFile.path)
            phone.unlocked = false
        }
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let reloaded = await waitUntil(timeout: 3) { !phone.unlocked }
        XCTAssertTrue(reloaded, "the reload read the log, and the keys went")
        switches.afterTheLogIsRead = nil
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits again")
        let early = await waitUntil(timeout: 1) { !heard.all.isEmpty }
        XCTAssertFalse(early, "the limit's report waits for the reading to settle")
    }

    /// A Delete's note is owed. At the unlock the log is read and the notes are handed over; then the keys go again before
    /// the record of what is new is read, so the reading waits again after the notes were read. The engine's hand-over of
    /// the entry waits too; at the next unlock the entry is written, once. At the red commit it was written during the
    /// wait.
    func testTheDeletesHandOverWaitsWhenTheReadingWaitsAfterTheNotes() async throws {
        let enrollment = try await verifiedEnrollment()
        try plantLog([status(0, "pinChanged")])
        let root = try root()
        let id = UUID()
        try plantNote(id: id, stays: false)
        let seen = root.appendingPathComponent("seen.json")
        try Data("[]".utf8).write(to: seen)
        let log = root.appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits")
        let rig = proRig(backup: true, enrollment: enrollment, store: store)
        defer { rig.engine.sweepUploadForTesting = nil }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        switches.afterTheLogIsRead = {
            try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: seen.path)
            phone.unlocked = false   // the keys go again, after the log was read
        }
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let reloaded = await waitUntil(timeout: 3) { !phone.unlocked }
        XCTAssertTrue(reloaded, "the reload read the log, and the keys went")
        switches.afterTheLogIsRead = nil
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits again, at the record of what is new")
        let early = await waitUntil(timeout: 1) { store.events.contains { $0.id == id } }
        XCTAssertFalse(early, "not written while the reading waits")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: seen.path)
        await unlock(phone, store)
        let written = await waitUntil(timeout: 3) { store.events.contains { $0.id == id } }
        XCTAssertTrue(written, "written once the reading has settled")
        XCTAssertEqual(store.events.filter { $0.id == id }.count, 1, "once")
    }

    /// A report owed from an earlier launch, saved with the armed session its removal was made in, names that session in
    /// its "removed to make room" entry. At the red commit it named none. It is a removal of that armed session, so its entry is
    /// written though one from outside it was written the same day; taken for a removal while disarmed, it would not be, and
    /// nothing would say that records never sent to iCloud are gone (BACKLOG 290, the audit's 206).
    func testAReportOwedFromAnEarlierLaunchNamesTheSessionItsRemovalWasMadeIn() async throws {
        let enrollment = try await verifiedEnrollment()
        let removed = trip(10)
        enrollment.registerLocalEvent(removed)   // tied to the account: an upload missed
        let session = UUID().uuidString
        let armed = Date().addingTimeInterval(-3_600)
        let owed = [OwedReportOnDisk(id: UUID(), events: [removed], watch: armed, session: session)]
        try JSONEncoder().encode(owed).write(to: try root().appendingPathComponent(EventStore.reportsOwedFileName))
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.lastUnsyncedRemovalMarker = (at: Date().addingTimeInterval(-3 * 3_600), watch: nil)   // while disarmed
        let reported = await waitUntil(timeout: 5) { rig.store.removalsAwaitingReport.isEmpty }
        XCTAssertTrue(reported, "the report ran")
        let entry = try XCTUnwrap(rig.store.events.first { $0.stateChange == "unsyncedRemoved" }, "its entry")
        XCTAssertEqual(entry.armedSession, session, "named for the armed session the removal was made in")
    }

    /// The limit removes a status entry during an armed session before anything listens for its report: the report owed
    /// on disk carries that armed session. At the red commit it carried none.
    func testAReportOwedSavedAtARemovalCarriesItsSession() throws {
        let store = EventStore(switchesForTesting: switches)
        store.keepsNewEventsLocal = { false }   // pending uploads: a removal of one may be an upload missed
        let session = UUID().uuidString
        store.armedSessionForNewEvents = { session }
        for minute in 0..<101 { store.add(status(minute % 50, "pinChanged")) }   // one over the limit
        store.drainIOForTesting()
        let data = try Data(contentsOf: try root().appendingPathComponent(EventStore.reportsOwedFileName))
        let owed = try JSONDecoder().decode([OwedReportRead].self, from: data)
        XCTAssertEqual(owed.first?.session, session, "the armed session live at the removal, saved with its report")
    }

    // MARK: - ADR 0099's decision 3: the restore owed, from the log as read (i.8) (red)

    /// An existing install: the log has an older status entry; the record of what is new is gone. While the reading
    /// waits, as many status entries are made as the limit allows, so at the unlock the recovery's limit removes the
    /// older one. No restore from iCloud is owed: the log, as read, had history. At the red commit one was owed.
    func testTheRestoreOwedIsDecidedOnTheLogAsRead() async throws {
        try plantLog([status(0, "pinChanged")])
        let root = try root()
        let reports = root.appendingPathComponent(EventStore.reportsOwedFileName)
        try Data("[]".utf8).write(to: reports)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: reports.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits")
        for minute in 0..<100 { store.add(status(minute % 50 + 1, "pinChanged")) }   // made while it waits
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: reports.path)
        await unlock(phone, store)
        XCTAssertNil(store.restoreOwedSince, "the log as read had history: no restore is owed")
    }

    // MARK: - ADR 0099's decision 4: no Delete without its note (the inventory's D1d) (red)

    /// While the event log takes no writes (its reading waits), a set-aside log's note could not be saved: Delete is not
    /// offered, and a Delete asked for is refused, the log left. At the red commit it was offered and went ahead.
    func testASetAsideLogIsNotDeletedWhileItsNoteCannotBeSaved() async throws {
        let enrollment = try await verifiedEnrollment()
        try plantLog([status(0, "pinChanged")])
        let log = try root().appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the event log takes no writes")
        let rig = proRig(backup: true, enrollment: enrollment, store: store)
        defer { rig.engine.sweepUploadForTesting = nil }
        let url = try plantSetAsideLog(store)
        XCTAssertFalse(rig.engine.setAsideLogsCanBeDeleted, "Delete is not offered")
        let outcome = await rig.engine.deleteSetAsideLog(SetAsideLog(url: url))
        XCTAssertEqual(outcome, .notDeleted, "refused")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the set-aside log is still there")
    }

    // MARK: - gpt6.2-astra-i.13: two guards of what a writer is handed

    /// Guard: a status entry's writer hands its upload the store's copy, mark included (round i's h.2).
    func testAStatusEntrysUploadIsHandedTheStoresCopy() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = try sealedLaunch(backup: true, enrollment: enrollment)   // the switch not known: the store marks it
        let handed = Handed()
        let id = UUID()
        rig.engine.statusUploadForTesting = { if $0.id == id { handed.event = $0 } }
        rig.engine.logStateChange("pinChanged", id: id)
        let seen = await waitUntil(timeout: 3) { handed.event != nil }
        XCTAssertTrue(seen, "the upload was handed a record")
        XCTAssertEqual(handed.event?.keptLocal, true, "the store's copy, its mark included")
    }

    /// Guard: a writing under an ID this phone's own row has hands back that row, as it is, mark included (N1).
    func testAWritingUnderAnIDThisPhonesRowHasHandsBackThatRow() {
        let store = EventStore(switchesForTesting: switches)
        let first = status(1, "first")
        store.add(first, staysOnThisPhone: true)
        let returned = store.add(status(2, "second", id: first.id))
        XCTAssertEqual(returned.stateChange, "first", "the row as it was")
        XCTAssertEqual(returned.keptLocal, true, "its mark included")
    }

    // MARK: - Helpers

    /// What a stand-in was handed.
    private final class Handed {
        var event: Event?
    }

    /// The names a stand-in was given, in order, across the tasks that call it.
    private final class Names: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        func add(_ more: [String]) { lock.lock(); names.append(contentsOf: more); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return names }
    }

    /// What a sweep's stand-in was offered.
    private final class Offered: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [UUID] = []
        func add(_ id: UUID) { lock.lock(); ids.append(id); lock.unlock() }
        func contains(_ id: UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return ids.contains(id) }
    }

    /// A report the limit owes, as the store saves it beside the log, with the armed session it was made in.
    private struct OwedReportOnDisk: Encodable {
        let id: UUID
        let events: [Event]
        let watch: Date?
        let session: String?
    }

    /// A report owed, read back from the store's file: only what these tests look at.
    private struct OwedReportRead: Decodable {
        let id: UUID
        let session: String?
    }

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
    }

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

    /// A launch whose settings (backup as given) cannot be read yet, so they wait; the event log can be read, and the
    /// launch's recovery waits (UIKit says locked to the engine).
    private func sealedLaunch(backup: Bool, enrollment: CloudEnrollment) throws -> Rig {
        let owner = AppSettings(alarm: true)
        owner.cloudBackup = backup
        owner.gracePeriodSeconds = 0
        owner.requireGuidedAccess = false
        owner.save()
        try Data("1".utf8).write(to: canary)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: canary.path)
        let settings = AppSettings.load()
        XCTAssertTrue(settings.awaitingUnlock, "the settings wait")
        settings.useProtectedDataAnswerForTesting { false }
        let store = EventStore(switchesForTesting: switches)
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "owner" }
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming, protectedDataAvailable: { false }))
        return Rig(engine: engine, store: store, settings: settings)
    }

    /// A Pro engine, disarmed, its settings read (backup as given), the phone unlocked; what a sweep offers is recorded.
    private func proRig(backup: Bool, enrollment: CloudEnrollment, store given: EventStore? = nil)
        -> (engine: MonitoringEngine, settings: AppSettings, store: EventStore, offered: Offered) {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.cloudBackup = backup
        let store = given ?? EventStore(switchesForTesting: switches)
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "owner" }
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming, protectedDataAvailable: { true }))
        engine.simulateConnectivityForTesting(online: true)
        engine.simulateGuidedAccessForTesting(on: false)
        let offered = Offered()
        engine.sweepUploadForTesting = { event in offered.add(event.id); return (.synced, nil) }
        return (engine, settings, store, offered)
    }

    /// One sweep, begun once none is running, and waited for.
    private func sweep(_ engine: MonitoringEngine, file: StaticString = #filePath, line: UInt = #line) async {
        let quiet = await waitUntil(timeout: 4) { !engine.pendingSweepActive }
        XCTAssertTrue(quiet, "no sweep running", file: file, line: line)
        await engine.retryPendingSync()
        let over = await waitUntil(timeout: 4) { !engine.pendingSweepActive }
        XCTAssertTrue(over, "the sweep ended", file: file, line: line)
    }

    /// The keys arrive: UIKit says unlocked and the notice is posted; returns once the reading has settled.
    private func unlock(_ phone: LockState, _ store: EventStore, file: StaticString = #filePath, line: UInt = #line) async {
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let read = await waitUntil(timeout: 5) { !store.isWaitingForUnlock }
        XCTAssertTrue(read, "the log is read", file: file, line: line)
        store.drainIOForTesting()
    }

    /// A Delete's note owed beside the log, for a set-aside log that is no longer there, with the decision given.
    private func plantNote(id: UUID, stays: Bool?) throws {
        let note = EventStore.SetAsideDeleteOwed(id: id, log: "events.corrupt-1762520000.json",
                                                 setAsideAt: Date(timeIntervalSince1970: 1_762_520_000),
                                                 at: TestApp.date(2026, 11, 18, 3, 5), staysOnThisPhone: stays)
        try JSONEncoder().encode([note]).write(to: try root().appendingPathComponent(EventStore.setAsideDeletesOwedFileName))
    }

    /// The Deletes' notes beside the log, decoded; nil when there is no file. A file that cannot be read or decoded fails
    /// the test and is never read as none, so no retirement passes on it (round j4: gpt6.2-astra-j.12).
    private func notes() throws -> [EventStore.SetAsideDeleteOwed]? {
        let url = try root().appendingPathComponent(EventStore.setAsideDeletesOwedFileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode([EventStore.SetAsideDeleteOwed].self, from: Data(contentsOf: url))
    }

    /// A set-aside log of one record in the store's folder, listed.
    private func plantSetAsideLog(_ store: EventStore) throws -> URL {
        let url = try root().appendingPathComponent("events.corrupt-1762520000.json")
        let start = Date(timeIntervalSince1970: 1_762_510_000)
        try JSONEncoder().encode([Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion])])
            .write(to: url)
        store.refreshSetAsideLogs()
        return url
    }

    /// The store's own files under the test's folder made readable again, so that the folder can be removed.
    nonisolated private static func unsealTheStoresFiles() {
        guard let root = EventStore.rootOverrideForTesting else { return }
        let fm = FileManager.default
        for name in ["events.json", "events.journal", "reports-owed.json", "limit-removals.json",
                     EventStore.setAsideDeletesOwedFileName, "seen.json", "restore-owed.json"] {
            let path = root.appendingPathComponent(name).path
            if (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeRegular {
                try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
            }
        }
    }

    /// Sweeps that wait a moment between passes, as round d4's tests' do.
    private static let sweepTiming: EngineTiming = {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sweepWaitFloor = 0.05
        timing.sweepWaitCeiling = 0.2
        return timing
    }()

    private func trip(_ minute: Int) -> Event {
        let start = TestApp.date(2026, 11, 18, 3, minute)
        return Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion], motionTrace: [0.5, 1.5])
    }

    private func status(_ minute: Int, _ kind: String, id: UUID = UUID()) -> Event {
        let start = TestApp.date(2026, 11, 18, 3, minute)
        return Event(id: id, startDate: start, endDate: start, triggeredSensors: [], stateChange: kind)
    }

    private func root() throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func plantLog(_ events: [Event]) throws {
        try JSONEncoder().encode(events).write(to: try root().appendingPathComponent("events.json"))
    }

    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
