//
//  Item252RoundITests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round i (the owner, 2026-11-18: "a", then "ADR amendments approved, wording approved, N2 limit"):
//  gpt6.2-astra's look at round h, its fixes whole, with the five paths the second path inventory added (N1 to N5).
//  A record written again takes the decision of its first writing (ADR 0097's decision 7: h.1, h.2, N1); the store's
//  copy, mark included, is what a status entry's writer sends (h.2); nothing is asked of iCloud about a record marked
//  to stay, in every place (decision 6: h.6, h.7); the records made while the event log's reading waited take their
//  places on every outcome of the journal's reading, before the attachments and the Deletes' notes, and stay new; a
//  log set aside at the unlock is read as no log; the removals' reports wait for the reading to settle (ADR 0091: h.3
//  to h.5, N3 to N5). Written before the change: the named red tests fail at that commit; the guards pass on both
//  sides. A plain file with its read permission removed stands in for a sealed file, with UIKit's answers given.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item252RoundITests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated private static let defaultsKeys = ["com.malinois.cloudRetention.lastRun",
                                                   "com.malinois.cloudRetention.lastAttempt",
                                                   "com.malinois.beats.sessions", "com.malinois.beats.sessionsSeeded"]
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated private var canary: URL { canaryFolder.appendingPathComponent("canary") }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem252I")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        for key in Self.defaultsKeys { UserDefaults.standard.removeObject(forKey: key) }
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem252ICanary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canary
    }

    override func tearDown() {
        switches.logSaveFails = false
        switches.journalOpenFails = false
        switches.afterTheLogIsRead = nil
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) }
        else { defaults.removeObject(forKey: Self.settingsKey) }
        for key in Self.defaultsKeys { defaults.removeObject(forKey: key) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
        try? FileManager.default.removeItem(at: canaryFolder)
        AppSettings.canaryURLOverrideForTesting = nil
        Self.unsealTheStoresFiles()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - h.1: an owed Delete's entry, written again, takes the decision its note recorded (red)

    /// A Delete's entry was first written while the backup switch could not be read: to stay, bound to no account. No
    /// saved log took it, so its note owes it, and the next launch, with backup known on, writes it again. It takes the
    /// note's decision: marked to stay, its binding to no account still there after the launch's pruning, never sent.
    /// At the red commit the pruning took the binding, the entry was bound to the account and sent.
    func testAnOwedDeletesEntryWrittenAgainTakesTheDecisionItsNoteRecorded() async throws {
        let enrollment = try await verifiedEnrollment()
        let id = UUID()
        enrollment.holdsNewEventsLocal = { true }   // its first writing, the switch not known
        enrollment.registerLocalEvent(status(5, "deleted", id: id))
        enrollment.holdsNewEventsLocal = { false }
        XCTAssertTrue(enrollment.holdsForGood(status(5, "deleted", id: id)), "bound to no account at its first writing")
        try plantLog([status(1, "pinChanged")])   // a log that reads, so the launch prunes the bindings
        try plantNote(id: id, stays: true)
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.store.holdLinesForTheSigner([])   // the signer names its lines, none, and a pruning runs (ADR 0098's decision 5)
        rig.engine.pruneCloudBindingsIfReadable()
        let written = await waitUntil(timeout: 5) { rig.store.events.contains { $0.id == id } }
        XCTAssertTrue(written, "the owed entry, written again under its note's ID")
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id })
        XCTAssertEqual(row.keptLocal, true, "marked to stay, as its note recorded")
        XCTAssertTrue(enrollment.holdsForGood(row), "bound to no account")
        await sweep(rig.engine)
        XCTAssertFalse(rig.offered.contains(id), "never sent, though backup is on")
    }

    /// The same where no binding was ever written (the enrollment file could not be written or read at the first
    /// writing, and Malinois stopped): the note's decision decides the registration too, to no account. At the red
    /// commit the entry was bound to the account and not marked.
    func testAnOwedDeletesEntryWithNoBindingLeftTakesItsNotesDecisionForItsBindingToo() async throws {
        let enrollment = try await verifiedEnrollment()
        let id = UUID()
        try plantLog([status(1, "pinChanged")])
        try plantNote(id: id, stays: true)
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let written = await waitUntil(timeout: 5) { rig.store.events.contains { $0.id == id } }
        XCTAssertTrue(written, "the owed entry, written again")
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id })
        XCTAssertEqual(row.keptLocal, true, "marked to stay, as its note recorded")
        XCTAssertTrue(enrollment.holdsForGood(row), "registered to no account, as its note recorded")
    }

    /// Guard: a note that recorded the entry was to go, backup known on, and the binding a Delete registers with its note
    /// (ADR 0098's decision 3): the entry written again is not marked, and is bound to the account.
    func testAnOwedDeletesEntryWhoseNoteSaysItGoesIsNotMarked() async throws {
        let enrollment = try await verifiedEnrollment()
        let id = UUID()
        enrollment.registerLocalEvent(status(5, "deleted", id: id))   // registered with the note, to the account
        try plantLog([status(1, "pinChanged")])
        try plantNote(id: id, stays: false)
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let written = await waitUntil(timeout: 5) { rig.store.events.contains { $0.id == id } }
        XCTAssertTrue(written, "the owed entry, written again")
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id })
        XCTAssertNil(row.keptLocal, "not marked")
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "bound to the account")
    }

    /// The note records the decision when it is written, before the Delete: with the switch not known, the entry stays.
    /// The log's saves are refused, so the note is still on disk to be read. At the red commit it recorded none.
    func testADeletesNoteRecordsThatItsEntryStaysWhenTheSwitchCannotBeRead() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = try sealedLaunch(backup: true, enrollment: enrollment)
        let log = try plantSetAsideLog(rig.store)
        switches.logSaveFails = true
        _ = await rig.engine.deleteSetAsideLog(SetAsideLog(url: log))
        rig.store.drainIOForTesting()
        let note = try XCTUnwrap(notes()?.first, "the note, still owed")
        XCTAssertEqual(note.staysOnThisPhone, true, "the switch could not be read: the entry stays")
        let entry = try XCTUnwrap(rig.store.events.first { $0.id == note.id }, "its entry")
        XCTAssertEqual(entry.keptLocal, true, "marked to stay")
        XCTAssertTrue(enrollment.holdsForGood(entry), "bound to no account")
    }

    /// The entry's first writing takes the note's decision, not the switch's answer a moment later: the note says stays
    /// (the backup rule answers "stays" as it is written), and by the entry's writing the rule answers "goes". The entry
    /// is marked to stay and bound to no account. At the red commit the note recorded nothing, and the entry was bound to
    /// the account by the rule's later answer.
    func testADeletesEntryTakesItsNotesDecisionThoughTheSwitchAnswersOtherwiseAMomentLater() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let log = try plantSetAsideLog(rig.store)
        let asked = TestFlag(false)
        rig.store.keepsNewEventsLocal = {   // "stays" for the note, the first question; "goes" from then on
            defer { asked.value = true }
            return !asked.value
        }
        _ = await rig.engine.deleteSetAsideLog(SetAsideLog(url: log))
        let entry = try XCTUnwrap(rig.store.events.first { $0.stateChange.flatMap(Event.setAsideDeleted(kind:)) != nil },
                                  "the Delete's entry")
        XCTAssertEqual(entry.keptLocal, true, "marked to stay, as its note decided")
        XCTAssertTrue(enrollment.holdsForGood(entry), "bound to no account, as its note decided")
    }

    /// With backup known on, the note records that the entry goes. At the red commit it recorded none.
    func testADeletesNoteRecordsThatItsEntryGoesWithBackupKnownOn() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let log = try plantSetAsideLog(rig.store)
        switches.logSaveFails = true
        _ = await rig.engine.deleteSetAsideLog(SetAsideLog(url: log))
        rig.store.drainIOForTesting()
        let note = try XCTUnwrap(notes()?.first, "the note, still owed")
        XCTAssertEqual(note.staysOnThisPhone, false, "backup known on: the entry goes")
    }

    // MARK: - h.2 and ADR 0097's decision 7: a second writing follows the first (red)

    /// A note from before notes recorded the decision: its entry was first written with backup known on, bound to the
    /// account. Written again while the settings wait, it follows that binding: not marked, still the account's. At the
    /// red commit the pruning took the binding, and the entry was marked and bound to no account by the switch then.
    func testAnOwedEntryWrittenAgainUnderAnAccountBindingFollowsItsFirstWriting() async throws {
        let enrollment = try await verifiedEnrollment()
        let id = UUID()
        enrollment.registerLocalEvent(status(5, "deleted", id: id))   // its first writing, backup known on
        try plantLog([status(1, "pinChanged")])
        try plantNote(id: id, stays: nil)
        let rig = try sealedLaunch(backup: true, enrollment: enrollment)
        XCTAssertTrue(rig.settings.awaitingUnlock, "the settings wait")
        rig.store.holdLinesForTheSigner([])   // the signer names its lines, none, and a pruning runs (ADR 0098's decision 5)
        rig.engine.pruneCloudBindingsIfReadable()
        let written = await waitUntil(timeout: 5) { rig.store.events.contains { $0.id == id } }
        XCTAssertTrue(written, "the owed entry, written again while the settings wait")
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id })
        XCTAssertNil(row.keptLocal, "not marked: its first writing was to go")
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "still bound to the account")
    }

    /// The evidence signer's line, lost here and back from iCloud as a copy, written again while the settings wait: it
    /// went up, so it is not marked to stay, it is bound to the account, and the Event Log does not say it never uploads.
    /// At the red commit it was marked to stay and bound to no account.
    func testASignerLineWrittenAgainWhereItsICloudCopyCameBackIsNotMarkedToStay() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = try sealedLaunch(backup: true, enrollment: enrollment)
        XCTAssertTrue(rig.settings.awaitingUnlock, "the settings wait")
        let id = UUID()
        let kind = Event.signedRecordsGoneKind(count: 1, first: nil, last: nil)
        var copy = status(20, kind, id: id)
        copy.sourceDevice = "iPhone Air"   // this phone's own line, lost here, back from iCloud as a copy
        let lease = try XCTUnwrap(enrollment.authorize(account: "owner"), "the account's lease")
        XCTAssertTrue(enrollment.registerRemoteEvents([copy], lease: lease), "the fetch notes whose copy it is")
        rig.store.mergeFromCloud([copy])
        rig.engine.logSignerLine(kind, id: id, at: TestApp.date(2026, 11, 18, 3, 20))
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id && !$0.isMirrored }, "this phone's own line")
        XCTAssertNil(row.keptLocal, "it went up: not marked to stay")
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "bound to the account")
        XCTAssertNotEqual(enrollment.uploadHoldReason(for: row), .backupOff, "the Event Log does not say it never uploads")
    }

        /// The evidence signer's line, first written while the switch could not be read (bound to no account), written again
    /// at a launch whose log is set aside, as the signer's lines are after a log is lost, with backup known on: no pruning
    /// runs at that launch, so it takes its binding's decision and stays, its binding still to no account. At the red
    /// commit it followed the switch: not marked.
    func testASignerLineWrittenAgainWhoseFirstWritingWasHeldStays() async throws {
        let enrollment = try await verifiedEnrollment()
        let id = UUID()
        enrollment.holdsNewEventsLocal = { true }   // its first writing, the switch not known
        enrollment.registerLocalEvent(status(5, "line", id: id))
        enrollment.holdsNewEventsLocal = { false }
                try Data("not json".utf8).write(to: try root().appendingPathComponent("events.json"))   // the log is lost
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        XCTAssertTrue(rig.store.logWasQuarantined, "set aside at the launch")
        rig.engine.logSignerLine(Event.signaturesMissingKind, id: id, at: TestApp.date(2026, 11, 18, 3, 5))
        let row = try XCTUnwrap(rig.store.events.first { $0.id == id }, "the line, written again")
        XCTAssertNil(row.keptLocal, "not marked: its row and its mark have gone (ADR 0098's decision 2)")
        XCTAssertTrue(enrollment.holdsForGood(row), "still bound to no account, so never sent")
        XCTAssertEqual(enrollment.uploadHoldReason(for: row), .unknownAccount, "the Event Log gives the account's reason")
    }

    /// A record written again while the enrollment file cannot be read: the binding owed is written at the file's first
    /// read with the decision given, not the backup rule's answer then. At the red commit the rule answered.
    func testARegistrationWhileTheEnrollmentFileCannotBeReadTakesTheDecisionGiven() async throws {
        let file = try await aVerifiedEnrollmentsFile()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)   // cannot be read
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        enrollment.holdsNewEventsLocal = { false }   // the backup rule says it goes
        let record = status(1, "deleted")
        enrollment.registerLocalEvent(record, staysOnThisPhone: true)   // its first writing's decision: it stays
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertEqual(enrollment.enrolledAccount, "owner", "the file is read now")
        XCTAssertTrue(enrollment.holdsForGood(record), "bound to no account, as decided at its first writing")
    }

    /// A pruning after the signer has named a line it still owes leaves the line's binding, its row gone. (Since round j
    /// no pruning runs before the signer has named its lines: ADR 0098's decision 5.) At the red commit it went.
    func testThePruningLeavesTheBindingOfASignerLineStillOwed() async throws {
        let enrollment = try await verifiedEnrollment()
        let id = UUID()
        enrollment.registerLocalEvent(status(5, "line", id: id))   // its first writing, bound to the account
        try plantLog([status(1, "pinChanged")])
        let store = EventStore(switchesForTesting: switches)
        store.holdLinesForTheSigner([id])   // the signer still owes its note: it may write the line again
        let rig = proRig(backup: true, enrollment: enrollment, store: store)   // a pruning with the line already named
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.pruneCloudBindingsIfReadable()   // and at a later foreground
        XCTAssertTrue(enrollment.isBound(status(5, "line", id: id), to: "owner"), "its binding is left for its next writing")
    }

    /// N1: a writing under an ID this phone's own row in the log already has adds nothing: one row, as it was. At the red
    /// commit a second row went in beside the first.
    func testAWritingThatFindsThisPhonesOwnRowUnderItsIDAddsNothing() {
        let store = EventStore(switchesForTesting: switches)
        let first = status(1, "first")
        store.add(first)
        store.add(status(2, "second", id: first.id))
        let rows = store.events.filter { $0.id == first.id }
        XCTAssertEqual(rows.count, 1, "one row under the ID")
        XCTAssertEqual(rows.first?.stateChange, "first", "the row as it was")
    }

    // MARK: - ADR 0091: the records made while the reading waited (red)

    /// h.3 and N3: the log, damaged and sealed, is set aside at the unlock; the journal has an older incident; two
    /// incidents were made while the reading waited, the journal sealed too, as on a locked phone. They take their places above the journal's older one, the newest
    /// first, and they are new, the older one history, as the note of what was read says. At the red commit the older one went above them, and with no
    /// readable record of what is new all three counted as seen.
    func testWithTheLogSetAsideAtTheUnlockTheRecordsOfTheWaitGoAboveTheJournalsOlderRow() async throws {
        let root = try root()
        let older = trip(0)
        try XCTUnwrap(EventStore.journalLine(for: older)).write(to: root.appendingPathComponent("events.journal"))
        try JSONEncoder().encode([older.id]).write(to: root.appendingPathComponent(EventStore.seenFileName))   // read before; without it nothing counts as read
        let log = root.appendingPathComponent("events.json")
        try Data("not json".utf8).write(to: log)
        let journal = root.appendingPathComponent("events.journal")
        for file in [log, journal] {   // both sealed, as on a locked phone
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        }
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the log waits")
        let first = trip(1), second = trip(2)
        store.add(first)
        store.add(second)
        for file in [log, journal] {   // the keys arrive: the log reads, and is damaged
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
        await unlock(phone, store)
        XCTAssertTrue(store.logWasQuarantined, "set aside")
        XCTAssertEqual(store.events.map(\.id), [second.id, first.id, older.id],
                       "the records of the wait at the top, the newest first, above the journal's older one")
        XCTAssertEqual(store.newRecordCount, 2, "the two of the wait are new; the journal's older one is history")
    }

    /// h.4: a folder in the journal's place; an incident made while the reading waited, whose photo was saved with its
    /// attachment file. At the unlock the incident is in the log before the attachments are recovered, so its photo is
    /// attached then. At the red commit the journal's recovery returned before placing it, and the photo waited.
    func testWithAFolderAtTheJournalsPathARecordOfTheWaitHasItsPhotoAttachedAtTheUnlock() async throws {
        try plantLog([status(0, "pinChanged")])
        let root = try root()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("events.journal"),
                                                withIntermediateDirectories: true)
        let log = root.appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the log waits")
        let incident = trip(1)
        store.add(incident)
        let photo = try plantAnAttachment(for: incident)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        await unlock(phone, store)
        XCTAssertEqual(store.events.first { $0.id == incident.id }?.mediaFilename, photo,
                       "its photo, attached at the unlock")
    }

    /// h.5: no readable record of what is new, a readable journal, and an incident made while the reading waited whose
    /// journal line could not be written. At the unlock it is new, and so is the log's older one: nobody can say what was read (ADR 0140). At the red
    /// commit it was placed before the record of what is new was taken, and counted as seen.
    func testARecordOfTheWaitStaysNewWhenNoSeenMarkCanBeRead() async throws {
        let history = trip(0)
        try plantLog([history])
        let root = try root()
        try Data().write(to: root.appendingPathComponent("events.journal"))   // there, and empty
        let log = root.appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the log waits")
        let made = trip(1)
        switches.journalOpenFails = true   // no line for it
        store.add(made)
        switches.journalOpenFails = false
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        await unlock(phone, store)
        XCTAssertEqual(store.events.map(\.id), [made.id, history.id], "both, the new one first")
        XCTAssertFalse(store.hasBeenSeen(made.id), "the record of the wait is new")
        XCTAssertEqual(store.newRecordCount, 2, "and so is the log's older one: nothing says what was read")
    }

    /// N5: no log, so the older history is empty; another file sealed made the launch wait; an incident was made while
    /// it waited. At the unlock a restore from iCloud is owed, as for any empty log. At the red commit the record of the
    /// wait, placed first, made the log look not empty, and no restore was owed.
    func testAnEmptyOlderLogOwesARestoreThoughARecordWasMadeWhileTheReadingWaited() async throws {
        let root = try root()
        try Data().write(to: root.appendingPathComponent("events.journal"))
        let reports = root.appendingPathComponent(EventStore.reportsOwedFileName)
        try Data("[]".utf8).write(to: reports)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: reports.path)   // sealed
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "a sealed file makes the reading wait")
        switches.journalOpenFails = true
        store.add(trip(1))
        switches.journalOpenFails = false
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: reports.path)
        await unlock(phone, store)
        XCTAssertNotNil(store.restoreOwedSince, "the older log was empty: a restore is owed")
    }

    /// N4: a report of a removal is owed; at the unlock the log is read and the keys go before the journal is: the
    /// reading waits again, and the report is not handed on, the journal not yet read. At the red commit it was handed on.
    func testTheRemovalsReportsWaitWhenTheReadingWaitsAgainAtTheJournal() async throws {
        try plantLog([status(0, "pinChanged")])
        let root = try root()
        let removed = trip(1)
        let owed = [OwedReportOnDisk(id: UUID(), events: [removed], watch: nil)]
        try JSONEncoder().encode(owed).write(to: root.appendingPathComponent(EventStore.reportsOwedFileName))
        let journal = root.appendingPathComponent("events.journal")
        try Data().write(to: journal)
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
        XCTAssertTrue(store.isWaitingForUnlock, "the reading waits again")
        let handedOn = await waitUntil(timeout: 1) { !heard.all.isEmpty }
        XCTAssertFalse(handedOn, "the report waits for the journal")
    }

    // MARK: - h.6: an arm read with the old mark is named to no retention work (red)

    /// An arm a development build saved with the old mark, and an ordinary one, both old enough for their heartbeat
    /// trails to be trimmed. Retention hands over only the ordinary one. At the red commit both.
    func testAnArmReadWithTheOldMarkIsHandedToNoTrim() async throws {
        let start = Date().addingTimeInterval(-400 * 86_400)
        var marked = Event(startDate: start, endDate: start, triggeredSensors: [], stateChange: "armed")
        marked.backupUndecided = true
        let plain = Event(startDate: start, endDate: start, triggeredSensors: [], stateChange: "armed")
        try plantLog([plain, marked])
        try keepWatches([marked.id, plain.id], start: start)
        let (engine, handed) = retentionRig()
        await engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(handed.all, [plain.id.uuidString], "only the ordinary arm's trail is asked of iCloud")
    }

    /// The same arm leaves the list of armed sessions whose trails retention trims, wherever it is read with the old
    /// mark (the log, the journal, a report owed), so its name is not asked of iCloud once its row has gone either; an
    /// ordinary arm stays on the list. At the red commit all four stayed.
    func testArmsReadWithTheOldMarkLeaveTheTrimList() throws {
        let start = Date().addingTimeInterval(-400 * 86_400)
        func arm(marked: Bool) -> Event {
            var event = Event(startDate: start, endDate: start, triggeredSensors: [], stateChange: "armed")
            if marked { event.backupUndecided = true }
            return event
        }
        let inLog = arm(marked: true), inJournal = arm(marked: true), inReport = arm(marked: true)
        let plain = arm(marked: false)
        try plantLog([plain, inLog])
        let root = try root()
        try XCTUnwrap(EventStore.journalLine(for: inJournal)).write(to: root.appendingPathComponent("events.journal"))
        let owed = [OwedReportOnDisk(id: UUID(), events: [inReport], watch: nil)]
        try JSONEncoder().encode(owed).write(to: root.appendingPathComponent(EventStore.reportsOwedFileName))
        try keepWatches([inLog.id, inJournal.id, inReport.id, plain.id], start: start)
        let store = EventStore(switchesForTesting: switches)
        store.drainIOForTesting()
        XCTAssertEqual(MonitoringCloudCoordinator.beatSessions().map(\.id), [plain.id], "only the ordinary arm is left")
    }

    // MARK: - h.7: the mark decides the cloud's reads and a reset's count (red)

    /// Pure: the launch's check of iCloud's copies samples no record marked to stay, synced or not. At the red commit it
    /// sampled a synced one.
    func testTheCopiesCheckSamplesNoRecordMarkedToStay() {
        var stays = trip(1)
        stays.cloudSyncState = .synced
        stays.keptLocal = true
        var goes = trip(2)
        goes.cloudSyncState = .synced
        XCTAssertEqual(MonitoringCloudCoordinator.cloudCheckSample([stays, goes], limit: 20).map(\.id), [goes.id],
                       "only the record that may be in iCloud")
    }

    /// Pure: the event's screen offers no download for a record marked to stay, synced or with a landed file noted. At
    /// the red commit the synced flag and the receipt offered one.
    func testNoDownloadIsOfferedForASyncedRecordMarkedToStay() {
        var synced = trip(1)
        synced.primaryCamera = "front"
        synced.cloudSyncState = .synced
        synced.keptLocal = true
        XCTAssertFalse(synced.fullCaptureMayBeInICloud, "synced, but marked to stay")
        var landed = trip(2)
        landed.primaryCamera = "front"
        landed.uploadedMedia = ["front"]
        landed.keptLocal = true
        XCTAssertFalse(landed.fullCaptureMayBeInICloud, "a landed file noted, but marked to stay")
    }

    /// A download is asked for a record marked to stay, synced: iCloud is not asked. At the red commit the fetch ran,
    /// naming the record.
    func testADownloadNamesNoRecordMarkedToStay() async throws {
        let enrollment = try await verifiedEnrollment()
        var stays = trip(1)
        stays.primaryCamera = "front"
        stays.cloudSyncState = .synced
        stays.keptLocal = true
        enrollment.registerLocalEvent(stays)   // bound to the account, as a row with the old mark can be
        try plantLog([stays])
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil; rig.engine.fullMediaFetchForTesting = nil }
        let asked = Names()
        rig.engine.fullMediaFetchForTesting = { id, _ in asked.add([id.uuidString]); return nil }
        _ = await rig.engine.downloadFullEvidence(for: stays.id)
        XCTAssertEqual(asked.all, [], "iCloud is not asked about it")
    }

    /// Pure: a reset counts no record marked to stay among those to upload again. At the red commit a synced one counted.
    func testAResetCountsNoRecordMarkedToStay() {
        var stays = trip(1)
        stays.cloudSyncState = .synced
        stays.keptLocal = true
        var goes = trip(2)
        goes.cloudSyncState = .synced
        XCTAssertEqual(EventStore.requeuedForReupload([stays, goes]).changed, 1, "only the one that can go up again")
    }

    // MARK: - Helpers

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

    /// A report the limit owes, as the store saves it beside the log.
    private struct OwedReportOnDisk: Encodable {
        let id: UUID
        let events: [Event]
        let watch: Date?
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
        XCTAssertTrue(verified, "the enrollment could not be written")
        return enrollment
    }

    /// The file of an installation verified for the account "owner", for an enrollment to read, or not.
    private func aVerifiedEnrollmentsFile() async throws -> URL {
        let file = (EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
        let first = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await first.enroll(account: "owner", resolve: { "owner" })
        XCTAssertTrue(verified, "the enrollment could not be written")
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
                                                          timing: Self.sweepTiming, protectedDataAvailable: { true }))
        engine.simulateConnectivityForTesting(online: true)
        engine.simulateGuidedAccessForTesting(on: false)
        let offered = Offered()
        engine.sweepUploadForTesting = { event in offered.add(event.id); return (.synced, nil) }
        return (engine, settings, store, offered)
    }

    /// A Pro engine whose retention runs monthly against a stand-in iCloud with no media; what the heartbeat trim is
    /// handed is recorded.
    private func retentionRig() -> (MonitoringEngine, Names) {
        let settings = AppSettings(alarm: true)
        settings.cloudRetention = .months1
        let cloud = CloudExfiltrator()
        let now = Date()
        cloud.retentionAccessForTesting = .init(serverDate: { _ in now }, mediaEvents: { _, _ in ([], true) },
                                                beatRecords: { _, _ in [:] }, delete: { ids in .deletedAll(ids) })
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(switchesForTesting: switches), cloud: cloud,
                                                          camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        let handed = Names()
        engine.beatTrailsTrimForTesting = { sessions in
            handed.add(sessions.map(\.id.uuidString))
            return [:]
        }
        return (engine, handed)
    }

    /// The armed sessions waiting for their heartbeat trim, as the engine keeps the list, already seeded.
    private func keepWatches(_ ids: [UUID], start: Date) throws {
        let sessions = ids.map { BeatSession(id: $0, start: start) }
        UserDefaults.standard.set(try JSONEncoder().encode(sessions), forKey: "com.malinois.beats.sessions")
        UserDefaults.standard.set(true, forKey: "com.malinois.beats.sessionsSeeded")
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

    /// The Deletes' notes beside the log, decoded; nil when there is none.
    private func notes() throws -> [EventStore.SetAsideDeleteOwed]? {
        let url = try root().appendingPathComponent(EventStore.setAsideDeletesOwedFileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([EventStore.SetAsideDeleteOwed].self, from: data)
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

    /// A photo of `event`'s saved under a name the store gives, with the attachment file a save leaves before the record
    /// takes it. Returns the photo's name.
    private func plantAnAttachment(for event: Event) throws -> String {
        let stem = UUID().uuidString
        let name = stem + ".jpg"
        let media = try root().appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data(count: 64).write(to: media.appendingPathComponent(name))
        let folder = try root().appendingPathComponent("MediaAttachments", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(AttachmentAsWritten(eventID: event.id, startDate: event.startDate, secondary: false,
                                                     camera: "front", duration: nil, filename: name, byteCount: 64))
            .write(to: folder.appendingPathComponent(stem + ".json"))
        return name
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
