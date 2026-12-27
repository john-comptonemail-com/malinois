//
//  Item252RoundHTests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round h (the owner, 2026-11-18: "go on your recommendation of b", then "ADR 0097 approved, wording
//  approved"): gpt6.2-astra's look at round g, answered by taking the later decision out. A record written while the
//  backup switch cannot be read stays on this iPhone, as one written with backup off does: marked to stay and registered
//  to no account at its writing, also where the enrollment file cannot be read then; the switch waits for nothing but a
//  disarmed Malinois and the settings read; a row saved with the old mark is read as one that stays; nothing is asked of
//  iCloud about a record marked to stay (ADR 0097; g.1 to g.7, g.10, g.11). The camera's report carries the session live
//  when it arrived, and no time (g.8). The records made while the event log's reading waited take their places in the
//  order they were made (g.9). Two guards the look found weak (g.13). Written before the change: the named red tests
//  fail at that commit; the guards pass on both sides. A plain file with its read permission removed stands in for a
//  sealed file, with UIKit's answers given.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item252RoundHTests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated private var canary: URL { canaryFolder.appendingPathComponent("canary") }
    nonisolated private let scratch = FileManager.default.temporaryDirectory
        .appendingPathComponent("MalinoisItem252H-\(UUID().uuidString)", isDirectory: true)

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem252H")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem252HCanary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canary
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        switches.logSaveFails = false
        switches.journalOpenFails = false
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) }
        else { defaults.removeObject(forKey: Self.settingsKey) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
        try? FileManager.default.removeItem(at: canaryFolder)
        AppSettings.canaryURLOverrideForTesting = nil
        try? FileManager.default.removeItem(at: scratch)
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - ADR 0097: a record written while the backup switch cannot be read stays (red at the red commit)

    /// The armed app was killed, Malinois was started before the first unlock, and it comes on screen with the settings
    /// still unread, so the recovery writes its record with the switch not known. The record is marked to stay and
    /// registered to no account at its writing, and it is never sent, though the settings then read backup on; a record
    /// made after that, the control, is sent by the same sweep. At the red commit it was marked as waiting, tied to the
    /// account, and sent once the settings read on.
    func testARecordWrittenBeforeTheSettingsAreReadStaysOnThePhoneThoughBackupReadsOn() async throws {
        let enrollment = try await verifiedEnrollment()
        UserDefaults.standard.set(0.5, forKey: MonitoringEngine.armedMarkerKey)   // an armed session the process died out of
        let rig = try sealedLaunch(backup: true, enrollment: enrollment)
        let offered = Offered()
        rig.engine.sweepUploadForTesting = { event in offered.add(event.id); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.handleScenePhase(true)   // on screen, the settings still unread
        XCTAssertTrue(rig.settings.awaitingUnlock, "the settings still wait")
        let written = try XCTUnwrap(rig.store.events.first { $0.interrupted == true }, "the recovery wrote its record at once")
        XCTAssertEqual(written.keptLocal, true, "marked to stay at its writing: nothing said backup was on")
        XCTAssertNil(written.backupUndecided, "and nothing is left to decide")
        XCTAssertTrue(enrollment.holdsForGood(written), "registered to no account at its writing")
        try theKeysArrive(rig)
        rig.settings.resolveIfReadable()   // the settings are read: backup on, as the owner left it
        XCTAssertFalse(rig.settings.awaitingUnlock, "the settings read")
        XCTAssertTrue(rig.settings.cloudBackup, "backup is on")
        let later = status(30, "pinChanged")   // the control: a record made once the settings read backup on
        enrollment.registerLocalEvent(later)
        rig.store.add(later)
        await sweep(rig.engine)
        let after = try XCTUnwrap(rig.store.events.first { $0.id == written.id })
        XCTAssertEqual(after.keptLocal, true, "it still stays")
        XCTAssertTrue(enrollment.holdsForGood(after), "still registered to no account")
        XCTAssertTrue(offered.contains(later.id), "the control: the same sweep sends a record made once backup read on")
        XCTAssertFalse(offered.contains(written.id), "never sent, though backup reads on")
    }

    /// The same with backup saved off: marked to stay and registered to no account at its writing, before the settings
    /// are read, and never sent once the owner turns backup on. At the red commit neither held until the settings were
    /// read.
    func testTheSameRecordWithBackupSavedOffIsMarkedToStayBeforeTheSettingsAreRead() async throws {
        let enrollment = try await verifiedEnrollment()
        UserDefaults.standard.set(0.5, forKey: MonitoringEngine.armedMarkerKey)
        let rig = try sealedLaunch(backup: false, enrollment: enrollment)
        let offered = Offered()
        rig.engine.sweepUploadForTesting = { event in offered.add(event.id); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.handleScenePhase(true)
        XCTAssertTrue(rig.settings.awaitingUnlock, "the settings still wait")
        let written = try XCTUnwrap(rig.store.events.first { $0.interrupted == true }, "the recovery wrote its record at once")
        XCTAssertEqual(written.keptLocal, true, "marked to stay at its writing")
        XCTAssertTrue(enrollment.holdsForGood(written), "registered to no account at its writing")
        try theKeysArrive(rig)
        rig.settings.resolveIfReadable()
        XCTAssertFalse(rig.settings.cloudBackup, "the owner's backup is off")
        rig.settings.cloudBackup = true   // the owner turns it on
        await sweep(rig.engine)
        XCTAssertFalse(offered.contains(written.id), "never sent, even once backup is on")
    }

    /// The launch's own recovery, running at once while the settings wait (a canary that cannot be read on a phone
    /// UIKit calls unlocked): its record is marked to stay and registered to no account at its writing. At the red
    /// commit it waited for a decision.
    func testTheLaunchsOwnRecoveryWritingBeforeTheSettingsAreReadIsMarkedToStayAtOnce() async throws {
        let enrollment = try await verifiedEnrollment()
        UserDefaults.standard.set(0.5, forKey: MonitoringEngine.armedMarkerKey)
        let rig = try sealedLaunch(backup: true, enrollment: enrollment, enginesPhoneUnlocked: true)
        XCTAssertTrue(rig.settings.awaitingUnlock, "the settings wait")
        let written = try XCTUnwrap(rig.store.events.first { $0.interrupted == true }, "the launch's recovery ran at once")
        XCTAssertEqual(written.keptLocal, true, "marked to stay at its writing")
        XCTAssertNil(written.backupUndecided, "nothing is left to decide")
        XCTAssertTrue(enrollment.holdsForGood(written), "registered to no account at its writing")
    }

    /// A writer's own copy of such a record has the store's mark since round i: the store hands back the record as it
    /// took it (gpt6.2-astra-h.2). Once the settings read backup on, the copy is refused by its own mark and its record's
    /// row; and once the limit has taken the row out of the log, by its binding, to no account, which the upload asks too.
    /// At round h's red commit the row's mark was cleared when the settings read on, and the record was tied to the
    /// account; at round i's the copy had no mark.
    func testAWritersOwnCopyIsRefusedWithItsRowInTheLogAndWithItsRowGone() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = try sealedLaunch(backup: true, enrollment: enrollment)
        let copy = rig.engine.logStateChange("pinChanged")   // written while the settings wait; the writer's own copy
        XCTAssertEqual(copy.keptLocal, true, "the writer's copy has the store's mark")
        try theKeysArrive(rig)
        rig.settings.resolveIfReadable()
        XCTAssertTrue(rig.settings.cloudBackup, "backup reads on")
        XCTAssertFalse(rig.engine.cloudCoordinator.backupAllows(copy), "refused by its own mark and its row")
        var bare = copy
        bare.keptLocal = nil   // a copy without the mark, as an incident's writer still has one
        XCTAssertFalse(rig.engine.cloudCoordinator.backupAllows(bare), "a copy without the mark: refused by its row")
        try dropFromTheLog(copy.id, rig.store)
        let lease = await rig.cloud.acquireCloudLease()
        let current = try XCTUnwrap(lease, "a lease for the verified account")
        XCTAssertFalse(enrollment.authorizeUpload(event: copy, lease: current),
                       "and, its row gone, by its binding: to no account")
    }

    /// Guard: with the settings read and backup on, a record is not marked to stay, and is tied to the account.
    func testWithBackupKnownOnARecordIsNotMarkedToStay() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        let copy = rig.engine.logStateChange("pinChanged")
        let row = try XCTUnwrap(rig.store.events.first { $0.id == copy.id })
        XCTAssertNil(row.keptLocal, "backup is known to be on")
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "tied to the verified account")
    }

    // MARK: - ADR 0097's decision 3: the hold is fixed at the writing, the enrollment file unread

    /// A record is made while the switch is not known and the enrollment file cannot be read; the settings then read
    /// backup on before that file is first read. The record's binding is written as it was decided at its writing: to no
    /// account. At the red commit the choice was made at the file's first read, by the switch as it was by then: the
    /// account.
    func testAHoldDecidedAtTheWritingStandsWhenTheEnrollmentFileIsReadLater() async throws {
        let file = try await aVerifiedEnrollmentsFile()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)   // cannot be read
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let toStay = TestFlag(true)
        enrollment.holdsNewEventsLocal = { toStay.value }   // the switch is not known: a record made now is to stay
        let record = status(1, "pinChanged")
        enrollment.registerLocalEvent(record)
        toStay.value = false   // the settings are read, backup on, before the enrollment file is
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertEqual(enrollment.enrolledAccount, "owner", "the file is read now")
        XCTAssertTrue(enrollment.holdsForGood(record), "registered to no account, as decided at its writing")
        XCTAssertFalse(enrollment.isBound(record, to: "owner"), "never tied to the account")
    }

    /// The other way round: made with backup known on while the enrollment file cannot be read, the owner turning backup
    /// off before that file is first read. The record is tied to the account the file names, as one made with backup on
    /// is; backup being off then stops its upload, not its binding. At the red commit it was held for good, by the
    /// switch as it was at the first read.
    func testABindingDecidedAtTheWritingStandsWhenTheSwitchIsTurnedOffBeforeTheFileIsRead() async throws {
        let file = try await aVerifiedEnrollmentsFile()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let toStay = TestFlag(false)
        enrollment.holdsNewEventsLocal = { toStay.value }   // backup is known to be on
        let record = status(1, "pinChanged")
        enrollment.registerLocalEvent(record)
        toStay.value = true   // backup turned off before the enrollment file is read
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertEqual(enrollment.enrolledAccount, "owner", "the file is read now")
        XCTAssertTrue(enrollment.isBound(record, to: "owner"), "tied to the account, as decided at its writing")
    }

    // MARK: - ADR 0097's decision 4: the switch waits for nothing but a disarmed Malinois and the settings read

    /// The settings are read while the event log is still sealed. The switch can be changed. At the red commit it was
    /// refused until the log was read.
    func testTheSwitchChangesWhileTheEventLogIsStillBeingRead() async throws {
        try plantLog([status(10, "pinChanged")])
        let log = try root().appendingPathComponent("events.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path) }
        let settings = AppSettings(alarm: true)
        settings.cloudBackup = false
        settings.requireGuidedAccess = false
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the log waits")
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming,
                                                          protectedDataAvailable: { phone.unlocked }))
        XCTAssertTrue(engine.setCloudBackup(true), "nothing waits for the log's reading")
        XCTAssertTrue(settings.cloudBackup, "the switch is on")
        // Off again: records would go on to iCloud although the owner wants none there (BACKLOG 290, the audit's 367).
        XCTAssertTrue(engine.setCloudBackup(false), "nor does turning it off")
        XCTAssertFalse(settings.cloudBackup, "the switch is off")
    }

    /// A record was written while the settings waited; they have since been read, backup off. With the storage full, so
    /// that the log cannot be saved, the owner can still change the switch: nothing was decided later, so nothing is
    /// unsaved. At the red commit the change was refused until a write of the log landed. A save has failed by then, as on such a phone,
    /// and the switch can be turned off too (BACKLOG 290, the audit's 366).
    func testTheSwitchChangesThoughTheLogCannotBeSaved() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = try sealedLaunch(backup: false, enrollment: enrollment)
        _ = rig.engine.logStateChange("pinChanged")   // written while the settings wait
        try theKeysArrive(rig)
        rig.settings.resolveIfReadable()
        XCTAssertFalse(rig.settings.awaitingUnlock, "the settings read")
        rig.store.drainIOForTesting()
        switches.logSaveFails = true   // the storage is full
        rig.store.flush()
        let known = await waitUntil(timeout: 5) { rig.store.persistDegraded }
        XCTAssertTrue(known, "a control: a save has failed, and Malinois knows it")
        XCTAssertTrue(rig.engine.setCloudBackup(true), "a log that cannot be saved does not stop a change")
        XCTAssertTrue(rig.settings.cloudBackup, "the switch is on")
        XCTAssertTrue(rig.engine.setCloudBackup(false), "nor turning it off")
        XCTAssertFalse(rig.settings.cloudBackup, "the switch is off")
    }

    /// A log that takes no writes (damaged, and not set aside), with a record its journal brought back that an earlier
    /// build had saved with the old mark. The switch can be changed. At the red commit the launch decided that record,
    /// could not save the decision, and refused the change for the rest of the run.
    func testTheSwitchChangesWithALogThatTakesNoWrites() async throws {
        let enrollment = try await verifiedEnrollment()   // its file is under the store's folder: made before the seal
        var left = status(10, "unsyncedRemoved")
        left.backupUndecided = true
        enrollment.registerLocalEvent(left)
        let root = try root()
        try XCTUnwrap(EventStore.journalLine(for: left)).write(to: root.appendingPathComponent("events.journal"))
        try Data("not json".utf8).write(to: root.appendingPathComponent("events.json"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)   // no set-aside
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        let settings = AppSettings(alarm: true)
        settings.requireGuidedAccess = false
        settings.cloudBackup = false
        let store = EventStore(protectedDataAvailable: { true }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "frozen: the log takes no writes")
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "owner" }
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming, protectedDataAvailable: { true }))
        let read = try XCTUnwrap(store.events.first { $0.id == left.id }, "brought back by the journal")
        XCTAssertEqual(read.keptLocal, true, "read as a record that stays")
        XCTAssertTrue(engine.setCloudBackup(true), "a log that takes no writes does not stop a change")
        XCTAssertTrue(settings.cloudBackup, "the switch is on")
        XCTAssertTrue(engine.setCloudBackup(false), "nor turning it off (BACKLOG 290, the audit's 367)")
        XCTAssertFalse(settings.cloudBackup, "the switch is off")
    }

    // MARK: - ADR 0097's decision 5: a row saved with the old mark is read as one that stays

    /// A row a 1.14 development build saved as waiting for the switch, tied to the account as it was then. Read from the
    /// log with backup on, it is a record marked to stay: saved again without the old mark by the launch's own write,
    /// read from the disk before the engine exists or a sweep runs, and never sent; a plain row beside it, the control,
    /// is sent by the same sweep. At the red commit the launch decided it by the switch, on, and sent it. (Read after the
    /// sweep, the disk had been written by the control's upload anyway: gpt6.2-astra-h.10.)
    func testARowSavedWithTheOldMarkIsReadFromTheLogAsOneThatStays() async throws {
        let enrollment = try await verifiedEnrollment()
        var old = status(10, "pinChanged")
        old.backupUndecided = true
        enrollment.registerLocalEvent(old)   // tied to the verified account, as it was when it was written
        let plain = status(11, "pinChanged")   // the control: a plain row beside it, tied to the same account
        enrollment.registerLocalEvent(plain)
        try plantLog([plain, old])
        let store = EventStore(switchesForTesting: switches)
        store.drainIOForTesting()   // the launch's own write, and nothing else has written the log
        let saved = try StoredJSON.decode([Event].self,
                                          from: Data(contentsOf: try root().appendingPathComponent("events.json")))
        let onDisk = try XCTUnwrap(saved.first { $0.id == old.id })
        XCTAssertEqual(onDisk.keptLocal, true, "saved again as a record that stays, by the launch's own write")
        XCTAssertNil(onDisk.backupUndecided, "and without the old mark")
        let rig = proRig(backup: true, enrollment: enrollment, store: store)
        defer { rig.engine.sweepUploadForTesting = nil }
        let row = try XCTUnwrap(rig.store.events.first { $0.id == old.id })
        XCTAssertEqual(row.keptLocal, true, "read as a record that stays")
        XCTAssertNil(row.backupUndecided, "without the old mark")
        await sweep(rig.engine)
        XCTAssertTrue(rig.offered.contains(plain.id), "the control: the same sweep sends the plain row beside it")
        XCTAssertFalse(rig.offered.contains(old.id), "never sent, though backup is on")
    }

    /// The same for a journal's line. At the red commit the line came back with the old mark, to be decided.
    func testAJournalLineWithTheOldMarkIsReadAsOneThatStays() throws {
        var old = status(10, "pinChanged")
        old.backupUndecided = true
        let line = try XCTUnwrap(EventStore.journalLine(for: old))
        let read = try XCTUnwrap(EventStore.journaledEvents(in: line).first)
        XCTAssertEqual(read.keptLocal, true, "read as a record that stays")
        XCTAssertNil(read.backupUndecided, "without the old mark")
    }

    /// And for the copy of a removed record in a report the limit still owes: read as one that stays, it is no upload
    /// missed, and the launch writes no "removed to make room" entry for it. At the red commit the entry was written.
    func testAReportOwedForARecordWithTheOldMarkCountsNoMissedUpload() async throws {
        let enrollment = try await verifiedEnrollment()
        var old = status(10, "pinChanged")
        old.backupUndecided = true
        enrollment.registerLocalEvent(old)   // tied to the verified account: the limit's rule would count it
        let owed = [OwedReportOnDisk(id: UUID(), events: [old], watch: nil)]
        try JSONEncoder().encode(owed).write(to: try root().appendingPathComponent(EventStore.reportsOwedFileName))
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        rig.engine.lastUnsyncedRemovalMarker = nil   // an entry would be due
        XCTAssertTrue(rig.store.removalsAwaitingReport.contains(old.id), "the report is owed")
        let reported = await waitUntil(timeout: 5) { rig.store.removalsAwaitingReport.isEmpty }
        XCTAssertTrue(reported, "the report ran")
        XCTAssertNil(rig.store.events.first { $0.stateChange == "unsyncedRemoved" },
                     "a record that stays is no upload missed")
    }

    // MARK: - ADR 0097's decision 6: nothing is asked of iCloud about a record marked to stay

    /// A capture marked to stay whose check of a discarded file is flagged as owed, and which is tied to the account (as
    /// a row with the old mark can be). The sweep's check passes over it: iCloud is asked for none of its names, and no
    /// check counts as owed. At the red commit its photo records' names, made from its ID, were asked of iCloud.
    func testTheDiscardCheckAsksNothingAboutARecordMarkedToStay() async throws {
        let enrollment = try await verifiedEnrollment()
        var row = trip(1)
        row.primaryCamera = "front"
        row.keptLocal = true
        row.mediaDiscardUnchecked = true
        enrollment.registerLocalEvent(row)   // tied to the verified account
        try plantLog([row])
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil; rig.engine.cloudPresenceForTesting = nil }
        let asked = Names()
        rig.engine.cloudPresenceForTesting = { names in asked.add(names); return [] }
        rig.engine.requiresCloudLeaseForTesting = true   // the pass takes its lease, under which the check asks
        XCTAssertTrue(enrollment.isBound(row, to: "owner"), "tied to the account")
        XCTAssertEqual(rig.engine.cloudCoordinator.discardChecksOwed, 0, "no check is owed for a record that stays")
        await sweep(rig.engine)
        XCTAssertFalse(asked.all.contains { $0.contains(row.id.uuidString) }, "iCloud is asked for none of its names")
    }

    /// Pure: when iCloud's copies are found gone, a record with a camera and no file owes a check of its capture; one
    /// marked to stay owes none. At the red commit it was flagged like the other.
    func testALossOfICloudsCopiesOwesNoCheckForARecordMarkedToStay() {
        var stays = trip(1)
        stays.primaryCamera = "front"
        stays.keptLocal = true
        var goes = trip(2)
        goes.primaryCamera = "front"
        let requeued = EventStore.requeuedForReupload([stays, goes]).events
        XCTAssertNil(requeued.first { $0.id == stays.id }?.mediaDiscardUnchecked, "nothing of it was ever sent")
        XCTAssertEqual(requeued.first { $0.id == goes.id }?.mediaDiscardUnchecked, true, "the other owes its check")
    }

    /// Pure: the event's screen offers no download for a record marked to stay, whatever is flagged on it. At the red
    /// commit a flagged check offered one, whose fetch names the record.
    func testNoDownloadIsOfferedForARecordMarkedToStay() {
        var stays = trip(1)
        stays.primaryCamera = "front"
        stays.keptLocal = true
        stays.mediaDiscardUnchecked = true
        XCTAssertFalse(stays.fullCaptureMayBeInICloud, "nothing of it was ever sent")
        var goes = trip(2)
        goes.primaryCamera = "front"
        goes.mediaDiscardUnchecked = true
        XCTAssertTrue(goes.fullCaptureMayBeInICloud, "one that could have gone up still offers it")
    }

    // MARK: - g.8: the camera's report carries the session live when it arrived, and no time

    /// The camera hands its report to the engine a step later, with the name of the session that was live when the
    /// report arrived, as the engine told it. Through the camera's own hand-over. The next session goes live before the
    /// main actor hears the report, so a name read a step late would be the wrong one (gpt6.2-astra-h.9: with one name
    /// that never changed, a late read passed). At the red commit the report carried a time of the phone's clock, and no
    /// session. The handler listens for this test's own report only: the Simulator's capture session reports an error of
    /// its own for every camera a test makes.
    func testTheCamerasReportCarriesTheSessionLiveWhenItArrived() async {
        let camera = CameraController()
        let live = LiveName("session-A")
        camera.sessionAtReport = { live.value }
        let heard = Names()
        let mine = "a runtime error reported by the test \(UUID().uuidString)"
        camera.onSessionEvent = { event in
            if case .runtimeError(let description) = event, description == mine {
                heard.add([LateReport.cameraReportedIn ?? "no session came with it"])
            }
        }
        camera.reportRuntimeErrorForTesting(mine)
        live.value = "session-B"   // the next session goes live before the main actor hears the report
        await waitUntil(timeout: 2) { heard.all.count >= 1 }
        XCTAssertEqual(heard.all, ["session-A"], "the session live where the report arrived, not where it was heard")
    }

    /// The engine tells the camera which session is live: none before the arm, the session's name once it is live, none
    /// again after the disarm. At the red commit the camera was told nothing.
    func testTheEngineTellsTheCameraWhichSessionIsLive() async throws {
        let rig = plainRig()
        XCTAssertEqual(rig.camera.sessionAtReport?(), Event.noArmedSession, "none before the arm")
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        XCTAssertEqual(rig.camera.sessionAtReport?(), armed.id.uuidString, "the live session's name")
        rig.engine.disarm()
        XCTAssertEqual(rig.camera.sessionAtReport?(), Event.noArmedSession, "none after the disarm")
    }

    /// A camera error reported before the session went live and heard after: its entry names none, by the session the
    /// report carries. At the red commit the entry was named by comparing two times of the phone's clock, and with no
    /// time handed in it named the session live at its writing.
    func testACameraErrorReportedWithNoSessionLiveNamesNone() async throws {
        let rig = plainRig()
        await arm(rig.engine)
        LateReport.$cameraReportedIn.withValue(Event.noArmedSession) {
            rig.engine.handleCameraSessionEvent(.runtimeError("reported during the countdown"))
        }
        let entry = try XCTUnwrap(rig.store.events.first { $0.stateChange == "cameraError" }, "the error's entry")
        XCTAssertEqual(entry.armedSession, Event.noArmedSession, "reported with no session live")
        rig.engine.disarm()
    }

    /// A camera error reported in an earlier session and heard in a later one is not the later one's: no entry, and the
    /// later session's own error, reported a moment after, is recorded and named for it. At the red commit the earlier
    /// report was recorded as the later session's, and the later session's own error passed over as a repeat.
    func testACameraErrorReportedInAnEarlierSessionIsNotTakenForALaterOnes() async throws {
        let rig = plainRig()
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        LateReport.$cameraReportedIn.withValue(UUID().uuidString) {
            rig.engine.handleCameraSessionEvent(.runtimeError("reported in the session before"))
        }
        XCTAssertNil(rig.store.events.first { $0.stateChange == "cameraError" }, "not this session's error")
        LateReport.$cameraReportedIn.withValue(armed.id.uuidString) {
            rig.engine.handleCameraSessionEvent(.runtimeError("reported in this session"))
        }
        let entries = rig.store.events.filter { $0.stateChange == "cameraError" }
        XCTAssertEqual(entries.map(\.armedSession), [armed.id.uuidString], "this session's own error, named for it")
        rig.engine.disarm()
    }

    /// Guard: an error the camera reports during the session names it.
    func testACameraErrorReportedInTheLiveSessionNamesIt() async throws {
        let rig = plainRig()
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        LateReport.$cameraReportedIn.withValue(armed.id.uuidString) {
            rig.engine.handleCameraSessionEvent(.runtimeError("reported while armed"))
        }
        let entry = try XCTUnwrap(rig.store.events.first { $0.stateChange == "cameraError" }, "the error's entry")
        XCTAssertEqual(entry.armedSession, armed.id.uuidString, "it names the live session")
        rig.engine.disarm()
    }

    // MARK: - g.9: the records made while the reading waited take their places in the order they were made

    /// Two records are made while the event log's reading waits. The older has no journal line (the journal could not
    /// be opened), the newer has one. At the unlock both go to the top of the log in the order they were made, the newer
    /// first. At the red commit the one with a line came back through the journal's merge, and the one without was put
    /// above it.
    func testRecordsMadeWhileTheReadingWaitedKeepTheirOrderWhateverTheJournalHas() async throws {
        let onDisk = status(0, "pinChanged")
        try plantLog([onDisk])
        let root = try root()
        let log = root.appendingPathComponent("events.json")
        let journal = root.appendingPathComponent("events.journal")
        try Data().write(to: journal)   // a journal that is there, and empty
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path) }
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertTrue(store.isWaitingForUnlock, "the log waits")
        let older = status(1, "pinChanged")
        let newer = status(2, "pinChanged")
        switches.journalOpenFails = true   // the journal cannot be opened: no line for this one
        store.add(older)
        switches.journalOpenFails = false
        store.add(newer)
        XCTAssertEqual(EventStore.journaledEvents(in: try Data(contentsOf: journal)).map(\.id), [newer.id],
                       "only the newer has a line")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)   // the keys arrive
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let read = await waitUntil(timeout: 5) { !store.isWaitingForUnlock }
        XCTAssertTrue(read, "the log is read")
        XCTAssertEqual(store.events.map(\.id), [newer.id, older.id, onDisk.id],
                       "in the order they were made, the newest first, above what the log had")
    }

    // MARK: - g.13: two guards

    /// Guard: something that opens and is not a plain file, a named pipe here, is refused by the journal's opener before
    /// anything is done to its tail. (A folder is refused at the open itself, so the folder's test does not reach the
    /// check of what was opened.)
    func testTheJournalsOpenerRefusesWhatOpensAndIsNotAPlainFile() throws {
        let pipe = scratch.appendingPathComponent("events.journal")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0, "a named pipe in the journal's place")
        switch EventStore.openJournalForAppending(at: pipe) {
        case .notAPlainFile: break
        case .opened: XCTFail("a named pipe opens, and is not a plain file: it must be refused")
        case .nothing: XCTFail("something is there")
        }
    }

    /// Guard: the ZIP's copy copies every byte, across several of its pieces: the copy is compared with what was copied.
    func testTheZipsCopyCopiesEveryByte() throws {
        var noise = Data(count: (3 << 20) + 123)   // three pieces and a little more
        let filled = noise.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        XCTAssertEqual(filled, errSecSuccess)
        let source = scratch.appendingPathComponent("source.bin")
        let destination = scratch.appendingPathComponent("copy.bin")
        try noise.write(to: source)
        XCTAssertTrue(FileManager.default.createFile(atPath: destination.path, contents: nil))
        try EvidenceExporter.copyBytes(of: source, into: destination)
        XCTAssertEqual(try Data(contentsOf: destination), noise, "byte for byte")
    }

    // MARK: - Helpers

    /// What a stand-in heard, across the tasks that call it.
    private final class Offered: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [UUID] = []
        func add(_ id: UUID) { lock.lock(); ids.append(id); lock.unlock() }
        func contains(_ id: UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return ids.contains(id) }
    }

    /// A name a closure reads on another thread while the test changes it, behind a lock.
    private final class LiveName: @unchecked Sendable {
        private let lock = NSLock()
        private var name: String
        init(_ name: String) { self.name = name }
        var value: String {
            get { lock.lock(); defer { lock.unlock() }; return name }
            set { lock.lock(); name = newValue; lock.unlock() }
        }
    }

    /// The names a stand-in was given, in order, across the tasks that call it.
    private final class Names: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        func add(_ more: [String]) { lock.lock(); names.append(contentsOf: more); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return names }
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
        let cloud: CloudExfiltrator
        let phone: LockState
    }

    /// An installation verified for the account "owner".
    private func verifiedEnrollment() async throws -> CloudEnrollment {
        let enrollment = CloudEnrollment(file: Self.enrollmentFile(), authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        return enrollment
    }

    /// The file of an installation verified for the account "owner", for a later launch to read, or not.
    private func aVerifiedEnrollmentsFile() async throws -> URL {
        let file = Self.enrollmentFile()
        let first = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await first.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        return file
    }

    /// A launch whose settings (backup as given) cannot be read yet, so they wait; the event log can be read. UIKit
    /// says locked to the settings. To the engine it says locked too, so the launch's recovery waits, unless
    /// `enginesPhoneUnlocked`: then the launch's own recovery runs at once.
    private func sealedLaunch(backup: Bool, enrollment: CloudEnrollment, enginesPhoneUnlocked: Bool = false) throws -> Rig {
        let owner = AppSettings(alarm: true)
        owner.cloudBackup = backup
        owner.gracePeriodSeconds = 0
        owner.requireGuidedAccess = false
        owner.responseMode = .alert
        owner.save()
        try Data("1".utf8).write(to: canary)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: canary.path)
        let settings = AppSettings.load()
        XCTAssertTrue(settings.awaitingUnlock, "the settings wait")
        settings.useProtectedDataAnswerForTesting { false }   // UIKit: locked
        let phone = LockState()
        phone.unlocked = enginesPhoneUnlocked
        let store = EventStore(switchesForTesting: switches)
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "owner" }   // iCloud names the verified account
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming,
                                                          protectedDataAvailable: { phone.unlocked }))
        engine.simulateConnectivityForTesting(online: true)
        engine.requiresCloudLeaseForTesting = true   // the sweep takes the real lease, and its check of each binding
        XCTAssertEqual(engine.launchRecoveryWaiting, !enginesPhoneUnlocked, "the launch's recovery waits, or ran")
        return Rig(engine: engine, store: store, settings: settings, cloud: cloud, phone: phone)
    }

    /// The phone is unlocked: the canary can be read and UIKit says so, but no notice has been delivered yet.
    private func theKeysArrive(_ rig: Rig) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
        rig.settings.useProtectedDataAnswerForTesting { true }
        rig.phone.unlocked = true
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

    /// An engine of its own on the free tier, its settings read, the phone unlocked, and its camera.
    private func plainRig() -> (engine: MonitoringEngine, store: EventStore, camera: FakeCamera) {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.triggerMode = .any
        settings.captureMode = .photo
        settings.cameraPosition = .front
        let store = EventStore(switchesForTesting: switches)
        let camera = FakeCamera()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: camera,
                                                          entitlements: ProEntitlements(resolvedAs: .free),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          protectedDataAvailable: { true }))
        engine.simulateGuidedAccessForTesting(on: false)
        return (engine, store, camera)
    }

    /// Arms through the countdown (0 s), the calibration and its review, to a live session.
    private func arm(_ engine: MonitoringEngine, file: StaticString = #filePath, line: UInt = #line) async {
        engine.beginArming()
        engine.liftGuidedAccessRequirementForThisArm()
        engine.confirmGuidedAccessAndStartGrace()
        let live = await waitUntil(timeout: 5) { engine.state == .armed }
        XCTAssertTrue(live, "armed", file: file, line: line)
    }

    /// One sweep, begun once none is running, and waited for.
    private func sweep(_ engine: MonitoringEngine, file: StaticString = #filePath, line: UInt = #line) async {
        let quiet = await waitUntil(timeout: 4) { !engine.pendingSweepActive }
        XCTAssertTrue(quiet, "no sweep running", file: file, line: line)
        await engine.retryPendingSync()
        let over = await waitUntil(timeout: 4) { !engine.pendingSweepActive }
        XCTAssertTrue(over, "the sweep ended", file: file, line: line)
    }

    /// The limit takes a status entry out of the log: newer ones are added until it has gone, the oldest going first.
    private func dropFromTheLog(_ id: UUID, _ store: EventStore) throws {
        var added = 0
        while store.events.contains(where: { $0.id == id }), added < EventStore.maxAuditEvents + 20 {
            store.add(status(added % 50, "pinChanged"))
            added += 1
        }
        XCTAssertNil(store.events.first { $0.id == id }, "its row has left the log")
    }

    /// Sweeps that wait a moment between passes, as round d4's tests' do.
    private static let sweepTiming: EngineTiming = {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sweepWaitFloor = 0.05
        timing.sweepWaitCeiling = 0.2
        return timing
    }()

    private static func enrollmentFile() -> URL {
        (EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
    }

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
