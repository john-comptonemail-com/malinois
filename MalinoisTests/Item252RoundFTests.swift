//
//  Item252RoundFTests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round f (the owner, 2026-11-17: "a", then "ADRs 0094 and 0095 approved, wording approved"):
//  gpt6.2-astra's look at round e, answered at the record. A record written while the settings wait was marked and
//  decided when they were read (ADR 0094; e.1, e.2): since round h it stays on the phone from its writing (ADR 0097,
//  `Item252RoundHTests`), and what is left here of that part is the store's own marks. Every record names the armed session that was live
//  when what it records happened, or none, and a shared record's ZIP shows the status entries that name the same
//  session (ADR 0095; e.3, e.4, e.9). An append cuts away a torn last line, the checkpoint says a damaged line before
//  it drops it, and an empty line that ended counts (e.5, e.6). A share's ZIP is copied into a place that already has
//  the evidence's protection (e.7), and a refusal for the ZIP alone, or the folder alone, makes no ZIP (e.8). Written
//  before the fixes: the named red tests fail at that commit; the guards pass on both sides. A plain file with its
//  read permission removed stands in for the sealed settings' canary, with UIKit's answers given; a stand-in records
//  the protection a share applies, which the Simulator does not keep.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item252RoundFTests: XCTestCase {
    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated private var canary: URL { canaryFolder.appendingPathComponent("canary") }
    nonisolated private let scratch = FileManager.default.temporaryDirectory
        .appendingPathComponent("MalinoisItem252F-\(UUID().uuidString)", isDirectory: true)
    nonisolated private var media: URL { scratch.appendingPathComponent("Media", isDirectory: true) }
    nonisolated private var out: URL { scratch.appendingPathComponent("Out", isDirectory: true) }
    private let signedAt = TestApp.date(2026, 11, 17, 2, 0)

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem252F")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem252FCanary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canary
        try? FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    override func tearDown() {
        EvidenceExporter.shareProtectionForTesting = nil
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

    // MARK: - The store's own marks on a record: to stay (ADR 0097, in ADR 0094's place) and its session's name (ADR 0095)

    /// The store's mark to stay and the session's name are the store's own: the writer's copy of a record, made before
    /// the add, changes neither when it is written back, by an update or by a capture's late write-back.
    func testAWritersOwnCopyWrittenBackChangesNeitherTheMarkToStayNorTheName() throws {
        let store = EventStore()
        store.keepsNewEventsLocal = { true }   // as with backup off, or while the switch cannot be read (ADR 0097)
        store.armedSessionForNewEvents = { "SESSION" }
        let made = trip(1)   // the writer's copy, as it was before the add
        store.add(made)
        let saved = try XCTUnwrap(store.events.first { $0.id == made.id })
        XCTAssertEqual(saved.keptLocal, true, "the store marks the record it adds")
        XCTAssertEqual(saved.armedSession, "SESSION", "and names its armed session")
        var later = made
        later.endDate = made.endDate.addingTimeInterval(3)   // the writer goes on with its own copy
        store.update(later)
        let updated = try XCTUnwrap(store.events.first { $0.id == made.id })
        XCTAssertEqual(updated.endDate, later.endDate, "the writer's change is taken")
        XCTAssertEqual(updated.keptLocal, true, "the mark stands")
        XCTAssertEqual(updated.armedSession, "SESSION", "the name stands")
        store.updateAndReopenForReupload(later)   // a capture's late write-back
        let reopened = try XCTUnwrap(store.events.first { $0.id == made.id })
        XCTAssertEqual(reopened.keptLocal, true, "the mark stands")
        XCTAssertEqual(reopened.armedSession, "SESSION", "the name stands")
    }

    /// Guard: with the switch known, backup off marks a record to stay on the phone when it is added, as before, and
    /// backup on does not.
    func testWithTheSwitchKnownOnlyBackupOffMarksARecordToStay() throws {
        let off = plainRig()
        off.settings.cloudBackup = false
        let kept = off.engine.logStateChange("pinChanged")
        XCTAssertEqual(off.store.events.first { $0.id == kept.id }?.keptLocal, true, "recorded while backup is off")
        let on = plainRig()
        on.settings.cloudBackup = true
        let free = on.engine.logStateChange("pinChanged")
        let freeRow = try XCTUnwrap(on.store.events.first { $0.id == free.id })
        XCTAssertNil(freeRow.keptLocal, "recorded with backup on")
    }

    /// The check that an upload's copy is still the saved record passes over the name the store set: the writer's
    /// copy, made before the add, does not have it, and its upload's completion still marks the record sent. At the red
    /// commit a saved record with a name its upload's copy lacked dropped the completion.
    func testAnUploadsCompletionStillMarksARecordTheStoreNamed() throws {
        let rig = plainRig()
        var saved = status(1, "pinChanged")
        saved.armedSession = Event.noArmedSession   // as the store saves it
        rig.store.add(saved)
        var uploaded = saved   // the writer's own copy, made before the add
        uploaded.armedSession = nil
        XCTAssertTrue(rig.engine.cloudCoordinator.applyUploadCompletion(.synced, snapshot: uploaded),
                      "the upload's copy is still the saved record")
        XCTAssertEqual(rig.store.events.first { $0.id == saved.id }?.cloudSyncState, .synced, "marked sent")
    }

    // MARK: - ADR 0095: every record names its armed session, or none (e.3, e.4, e.9; red at the red commit)

    /// Each writer, through the engine: the waiver before the arm names none; the "armed" entry names itself, and its
    /// ID is saved beside the armed marker; a lapse inside the session, an entry written in the same step and the
    /// "disarmed" entry name the session; an entry written under a time of its own names none even while the session
    /// is live; after the disarm the saved ID is gone and an entry names none. At the red commit no record named
    /// anything.
    func testEveryWriterNamesItsArmedSessionOrNone() async throws {
        let rig = plainRig(requireGuidedAccess: true)
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" }, "the arm's entry")
        let session = armed.id.uuidString
        XCTAssertEqual(armed.armedSession, session, "the arm names itself")
        XCTAssertEqual(UserDefaults.standard.string(forKey: MonitoringEngine.armedSessionKey), session,
                       "saved beside the armed marker")
        let waiver = try XCTUnwrap(rig.store.events.first { $0.stateChange == "gaLifted" }, "the waiver's entry")
        XCTAssertEqual(waiver.armedSession, Event.noArmedSession, "the waiver is written before the session exists")
        rig.engine.handleEnteredBackground()   // a lapse inside the session
        let lapse = try XCTUnwrap(rig.store.events.first { $0.interrupted == true }, "the lapse's record")
        XCTAssertEqual(lapse.armedSession, session, "a lapse inside the session")
        let sameStep = rig.engine.logStateChange("cameraError")
        XCTAssertEqual(rig.store.events.first { $0.id == sameStep.id }?.armedSession, session, "written in the same step")
        let ownTime = UUID()
        rig.engine.logSignerLine(Event.signaturesMissingKind, id: ownTime, at: Date(timeIntervalSinceNow: -3600))
        XCTAssertEqual(rig.store.events.first { $0.id == ownTime }?.armedSession, Event.noArmedSession,
                       "an entry under a time of its own names none")
        rig.engine.disarm()
        let disarmed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "disarmed" }, "the disarm's entry")
        XCTAssertEqual(disarmed.armedSession, session, "the disarm names the session it ends")
        XCTAssertNil(UserDefaults.standard.string(forKey: MonitoringEngine.armedSessionKey), "cleared with the marker")
        let afterwards = rig.engine.logStateChange("pinChanged")
        XCTAssertEqual(rig.store.events.first { $0.id == afterwards.id }?.armedSession, Event.noArmedSession,
                       "written while disarmed")
    }

    /// e.3's first sequence, through the engine: an arm whose Guided Access requirement was waived, its countdown sent
    /// to the background. The waiver and the countdown's lapse each come alone. At the red commit the shared waiver
    /// showed the lapse.
    func testAWaiverAndItsCountdownsLapseEachComeAlone() throws {
        let rig = plainRig(requireGuidedAccess: true, grace: 30)
        rig.engine.beginArming()
        rig.engine.liftGuidedAccessRequirementForThisArm()
        rig.engine.confirmGuidedAccessAndStartGrace()   // the countdown runs
        rig.engine.handleEnteredBackground()            // and is sent to the background
        let waiver = try XCTUnwrap(rig.store.events.first { $0.stateChange == "gaLifted" }, "the waiver's entry")
        let lapse = try XCTUnwrap(rig.store.events.first { $0.interrupted == true }, "the countdown's lapse")
        XCTAssertEqual(lapse.interruptionCause, InterruptionCause.backgroundedDuringCountdown.rawValue)
        XCTAssertEqual(EvidenceExporter.watch(around: waiver, in: rig.store.events), [], "the waiver is shown alone")
        XCTAssertEqual(EvidenceExporter.watch(around: lapse, in: rig.store.events), [], "and so is the countdown's lapse")
        rig.engine.cancelArming()
    }

    /// A forced restart (e.3's second sequence and e.9): a session that went live a launch before, with a trip, and was
    /// never disarmed; its ID was saved beside the armed marker. The next launch's record of the interruption names that
    /// session, and the saved ID goes with the marker. An entry written afterwards while no session is live names none:
    /// it comes alone, and the old trip's ZIP shows the arm and the interruption's record, and not it. At the red commit
    /// the record named nothing and the trip's ZIP showed the later entry.
    func testAForcedRestartsRecordNamesTheSessionItEnded() throws {
        let session = UUID()
        var arm = status(10, "armed", id: session)
        arm.armedSession = session.uuidString
        var tripped = trip(12)
        tripped.armedSession = session.uuidString
        try plantLog([tripped, arm])
        UserDefaults.standard.set(0.5, forKey: MonitoringEngine.armedMarkerKey)
        UserDefaults.standard.set(session.uuidString, forKey: MonitoringEngine.armedSessionKey)
        let rig = plainRig(grace: 30)   // the next launch, the phone unlocked: the recovery runs at once
        let record = try XCTUnwrap(rig.store.events.first { $0.interrupted == true }, "the interruption's record")
        XCTAssertEqual(record.armedSession, session.uuidString, "it names the session it ended")
        XCTAssertNil(UserDefaults.standard.string(forKey: MonitoringEngine.armedSessionKey), "read once, gone with the marker")
        let later = rig.engine.logStateChange("unsyncedRemoved")   // afterwards, no session live
        let laterRow = try XCTUnwrap(rig.store.events.first { $0.id == later.id })
        XCTAssertEqual(laterRow.armedSession, Event.noArmedSession, "written while no session is live")
        XCTAssertEqual(EvidenceExporter.watch(around: laterRow, in: rig.store.events), [], "it comes alone")
        XCTAssertEqual(EvidenceExporter.watch(around: tripped, in: rig.store.events), [arm.id, record.id],
                       "the old session: its arm and the record of its interruption")
    }

    /// e.4, through the engine: a set-aside log's Delete whose file work ends while a session is live. Its entry names
    /// none: it comes alone and it ends no session, so the session's entries still show its arm and its disarm. At the
    /// red commit the entry, a kind read as written only while disarmed, cut the session short.
    func testADeleteFinishingDuringASessionNamesNoneAndCutsNothing() async throws {
        let rig = plainRig()
        let log = try setAsideLog(named: "events.corrupt-1762520000.json")
        rig.store.refreshSetAsideLogs()
        await arm(rig.engine)
        let outcome = await rig.engine.deleteSetAsideLog(SetAsideLog(url: log))   // its file work ends in the session
        XCTAssertEqual(outcome, .deleted)
        rig.engine.disarm()
        let entry = try XCTUnwrap(rig.store.events.first { $0.stateChange.flatMap(Event.setAsideDeleted(kind:)) != nil },
                                  "the Delete's entry")
        XCTAssertEqual(entry.armedSession, Event.noArmedSession, "work begun while disarmed names no session")
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        let disarmed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "disarmed" })
        XCTAssertEqual(EvidenceExporter.watch(around: entry, in: rig.store.events), [], "the Delete's entry comes alone")
        XCTAssertEqual(EvidenceExporter.watch(around: armed, in: rig.store.events), [disarmed.id],
                       "the session's entries: its disarm, and not the Delete's")
    }

    /// An incident's record is written a step after its trip. A disarm that lands in that step comes first in the log,
    /// and the incident still names the session that was live at its trip, so its ZIP shows that session's arm and
    /// disarm. At the red commit it named nothing.
    func testAnIncidentWrittenAfterADisarmInTheSameStepNamesTheSessionOfItsTrip() async throws {
        let rig = plainRig()
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        rig.engine.handleTrip(.motion)   // the trip fires; its record is written a step later
        rig.engine.disarm()              // the owner's disarm lands first
        let written = await waitUntil(timeout: 5) { rig.store.events.contains { $0.triggeredSensors == [.motion] } }
        XCTAssertTrue(written, "the incident's record")
        let incident = try XCTUnwrap(rig.store.events.first { $0.triggeredSensors == [.motion] })
        let disarmed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "disarmed" })
        let order = rig.store.events.map(\.id)
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: incident.id)), try XCTUnwrap(order.firstIndex(of: disarmed.id)),
                          "the incident's record was written after the disarm's entry")
        XCTAssertEqual(incident.armedSession, armed.id.uuidString, "it names the session live at its trip")
        XCTAssertEqual(EvidenceExporter.watch(around: incident, in: rig.store.events), [armed.id, disarmed.id],
                       "its session's arm and disarm")
    }

    /// The same for a wrong PIN on the disarm pad, whose record is written a step later too: a disarm in that step comes
    /// first, and the record names the session the PIN was tried in. At the red commit it named nothing.
    func testAWrongPINsRecordWrittenAfterADisarmNamesTheSessionItWasTriedIn() async throws {
        let rig = plainRig()
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        rig.engine.noteWrongDisarmPIN()   // its record is written a step later
        rig.engine.disarm()               // the right PIN lands first
        let written = await waitUntil(timeout: 5) { rig.store.events.contains { $0.wrongPINCount == 1 } }
        XCTAssertTrue(written, "the wrong PIN's record")
        let record = try XCTUnwrap(rig.store.events.first { $0.wrongPINCount == 1 })
        XCTAssertEqual(record.armedSession, armed.id.uuidString, "it names the session the PIN was tried in")
    }

    /// A flood's onset is written a step after its trip too, from the same helper at a site of its own: a disarm in
    /// that step comes first, and the onset's record names the session live at its trip. At the red commit it named
    /// nothing. (A flood is made as item 153's tests make one: the threshold's trips, each settled, then one more.)
    func testAFloodsOnsetWrittenAfterADisarmNamesTheSessionOfItsTrip() async throws {
        let rig = plainRig(flood: true)
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        await tripToTheFloodsThreshold(rig.engine)
        rig.engine.handleTrip(.motion)   // the flood's onset; its record is written a step later
        rig.engine.disarm()              // the owner's disarm lands first
        let written = await waitUntil(timeout: 5) { rig.store.events.contains { $0.sustainedCount != nil } }
        XCTAssertTrue(written, "the onset's record")
        let onset = try XCTUnwrap(rig.store.events.first { $0.sustainedCount != nil })
        let disarmed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "disarmed" })
        let order = rig.store.events.map(\.id)
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: onset.id)), try XCTUnwrap(order.firstIndex(of: disarmed.id)),
                          "the onset's record was written after the disarm's entry")
        XCTAssertEqual(onset.armedSession, armed.id.uuidString, "it names the session live at its trip")
    }

    /// And a flood's still, taken on the flood's cadence and written a step after the trip that asks for it: a disarm
    /// in that step comes first, and the still's record names the session live at that trip. At the red commit it
    /// named nothing.
    func testAFloodsStillWrittenAfterADisarmNamesTheSessionOfItsTrip() async throws {
        let rig = plainRig(flood: true)
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        await tripToTheFloodsThreshold(rig.engine)
        rig.engine.handleTrip(.motion)   // the onset, captured at once: the flood's anchor
        let anchored = await waitUntil(timeout: 5) {
            rig.engine.state == .armed && rig.store.events.contains { $0.sustainedCount != nil }
        }
        XCTAssertTrue(anchored, "the anchor")
        let anchor = try XCTUnwrap(rig.store.events.first { $0.sustainedCount != nil })
        try? await Task.sleep(nanoseconds: 400_000_000)   // past the cadence's interval
        rig.engine.handleTrip(.motion)   // coalesced into the anchor, with a cadence still: its record a step later
        rig.engine.disarm()              // the owner's disarm lands first
        let isTheStill: (Event) -> Bool = { $0.sustainedCount != nil && $0.id != anchor.id }
        let written = await waitUntil(timeout: 5) { rig.store.events.contains(where: isTheStill) }
        XCTAssertTrue(written, "the still's record")
        let still = try XCTUnwrap(rig.store.events.first(where: isTheStill))
        let disarmed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "disarmed" })
        let order = rig.store.events.map(\.id)
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: still.id)), try XCTUnwrap(order.firstIndex(of: disarmed.id)),
                          "the still's record was written after the disarm's entry")
        XCTAssertEqual(still.armedSession, armed.id.uuidString, "it names the session live at its trip")
    }

    /// The window by name (pure): the entries that name the shared record's session, wherever they are in the log. An
    /// entry of work finished late (iCloud space freed) between the arm and the trip, and one placed by its time
    /// before the disarm, name none: each comes alone and neither moves the session's bounds. Another session's
    /// entries are not shown. At the red commit the late entry cut the window.
    func testTheWindowIsTheEntriesThatNameTheSameSession() {
        let one = UUID(), two = UUID()
        let arm = named(status(1, "armed", id: one), one.uuidString)
        let purge = named(status(2, Event.iCloudMediaPurgedKind(Event.ICloudMediaPurged(months: 6, events: 3, failed: false))),
                          Event.noArmedSession)
        let tripped = named(trip(3), one.uuidString)
        let lapse = named(interruption(4, .locked), one.uuidString)
        let placed = named(status(0, Event.setAsideDeletedKind(Event.SetAsideDeleted(setAsideAt: nil, records: nil,
                                                                                    mediaRemoved: nil, mediaLeft: nil))),
                           Event.noArmedSession)
        let disarm = named(status(5, "disarmed"), one.uuidString)
        let nextArm = named(status(6, "armed", id: two), two.uuidString)
        let nextDisarm = named(status(7, "disarmed"), two.uuidString)
        let log = [nextDisarm, nextArm, disarm, placed, lapse, tripped, purge, arm]
        XCTAssertEqual(EvidenceExporter.watch(around: tripped, in: log), [arm.id, lapse.id, disarm.id], "its own session's")
        XCTAssertEqual(EvidenceExporter.watch(around: arm, in: log), [lapse.id, disarm.id], "a shared arm: the rest of its session")
        XCTAssertEqual(EvidenceExporter.watch(around: purge, in: log), [], "the late entry comes alone")
        XCTAssertEqual(EvidenceExporter.watch(around: placed, in: log), [], "the entry placed by its time comes alone")
        XCTAssertEqual(EvidenceExporter.watch(around: nextArm, in: log), [nextDisarm.id], "the next session's own")
    }

    /// Records made before 1.14 name nothing, and the order's rule decides for them (ADR 0093), with the two kinds the
    /// look found missing: the Guided Access waiver and the countdown's lapse are read as written while no session was
    /// live, so each comes alone and each ends a session that had no disarm. A record made since, which names none,
    /// placed among the older ones by its time, is not one of them and cuts nothing. At the red commit the waiver
    /// showed the lapse, the old trip showed both, and the record placed among them cut the old session.
    func testRecordsFromBefore114FollowTheOrdersRuleWithTheWaiverAndTheCountdownsLapse() {
        let waiver = status(1, "gaLifted"), lapse = interruption(2, .backgroundedDuringCountdown)
        let arm = status(3, "armed"), tripped = trip(4), disarm = status(5, "disarmed")
        let first = [disarm, tripped, arm, lapse, waiver]
        XCTAssertEqual(EvidenceExporter.watch(around: waiver, in: first), [], "the waiver alone")
        XCTAssertEqual(EvidenceExporter.watch(around: lapse, in: first), [], "the countdown's lapse alone")
        XCTAssertEqual(EvidenceExporter.watch(around: tripped, in: first), [arm.id, disarm.id], "the session as before")
        let oldArm = status(10, "armed"), oldTrip = trip(11), cut = interruption(12, .rebooted)
        let nextWaiver = status(13, "gaLifted"), nextLapse = interruption(14, .backgroundedDuringCountdown)
        let nextArm = status(15, "armed")
        let second = [nextArm, nextLapse, nextWaiver, cut, oldTrip, oldArm]
        XCTAssertEqual(EvidenceExporter.watch(around: oldTrip, in: second), [oldArm.id, cut.id],
                       "a forced restart's session ends before the next arm's waiver")
        let soloLapse = interruption(16, .backgroundedDuringCountdown)   // a recovery countdown's, no waiver before it
        let again = [nextArm, soloLapse, cut, oldTrip, oldArm]
        XCTAssertEqual(EvidenceExporter.watch(around: oldTrip, in: again), [oldArm.id, cut.id],
                       "and before a countdown's lapse")
        XCTAssertEqual(EvidenceExporter.watch(around: soloLapse, in: again), [], "which comes alone")
        let placed = named(status(20, "pinChanged"), Event.noArmedSession)   // made since, placed by its time
        let third = [disarm, tripped, placed, arm]
        XCTAssertEqual(EvidenceExporter.watch(around: tripped, in: third), [arm.id, disarm.id],
                       "a record that names none is not one of the older ones, and cuts nothing")
    }

    // MARK: - The journal (e.5, e.6)

    /// e.5: a torn last line says nothing at launch, and the next append cuts it away, so that it never becomes a line
    /// that ended: the journal is the new record's line alone, and a launch that reads it then says nothing. At the red
    /// commit the append ended the fragment with a newline, and that launch said the journal could not be read in full.
    func testAnAppendAfterATornLastLineCutsItAway() throws {
        let journal = try root().appendingPathComponent("events.journal")
        try Data(#"{"id":"torn"#.utf8).write(to: journal)   // an append a power cut interrupted: no newline
        let store = EventStore()
        XCTAssertFalse(store.journalNotReadInFull, "a torn last line says nothing")
        let event = trip(1)
        store.add(event)
        // Read at once: the append is done, and the log's write, which retires the journal, has not come back. Read
        // back as lines, never compared with a second encoding of the record: two encodings of one value can order
        // their keys differently, the same length and other bytes (chain f, 2026-11-17).
        let after = try Data(contentsOf: journal)
        XCTAssertEqual(after.filter { $0 == 0x0A }.count, 1, "one line")
        XCTAssertEqual(after.last, 0x0A, "which ended")
        XCTAssertEqual(EventStore.journaledEvents(in: after).map(\.id), [event.id], "the new record's line alone")
        let next = EventStore()
        XCTAssertFalse(next.journalNotReadInFull, "the torn line never became a line that ended")
    }

    /// Guard: a whole last line that lacks only its newline is not a torn one. The next append ends it and both lines
    /// are read.
    func testAWholeLastLineLackingOnlyItsNewlineIsEndedAndRead() throws {
        let journal = try root().appendingPathComponent("events.journal")
        let whole = trip(1), event = trip(2)
        var line = try XCTUnwrap(EventStore.journalLine(for: whole))
        line.removeLast()   // the newline never landed
        try line.write(to: journal)
        let store = EventStore()
        XCTAssertFalse(store.journalNotReadInFull)
        store.add(event)
        let read = EventStore.journaledEvents(in: try Data(contentsOf: journal)).map(\.id)
        XCTAssertEqual(read, [whole.id, event.id], "both lines, each on a line of its own")
    }

    /// The rule the append cuts by (pure): where a torn last line starts, or nil when the last line ended, when it is
    /// a whole record lacking only its newline, or when there is nothing. At the red commit nothing was cut.
    func testWhereATornLastLineStarts() throws {
        let line = try XCTUnwrap(EventStore.journalLine(for: trip(1)))
        var whole = line
        whole.removeLast()
        XCTAssertEqual(EventStore.journalTornTailStart(Data("#".utf8)), 0, "a fragment alone")
        XCTAssertEqual(EventStore.journalTornTailStart(line + Data(#"{"id":"#.utf8)), line.count, "a fragment after a record")
        XCTAssertNil(EventStore.journalTornTailStart(line), "the last line ended")
        XCTAssertNil(EventStore.journalTornTailStart(whole), "a whole record lacking only its newline")
        XCTAssertNil(EventStore.journalTornTailStart(line + whole), "the same, after a record")
        XCTAssertNil(EventStore.journalTornTailStart(Data()), "nothing")
    }

    /// e.5's other half: a line damaged after the launch read the journal is said before the checkpoint drops it. At
    /// the red commit the checkpoint dropped it with no word.
    func testTheCheckpointSaysADamagedLineBeforeItDropsIt() async throws {
        let store = EventStore()
        store.drainIOForTesting()
        let journal = try root().appendingPathComponent("events.journal")
        try Data("damaged\n".utf8).write(to: journal)   // damage that arose after the launch's read
        XCTAssertFalse(store.journalNotReadInFull, "the launch read no journal")
        store.add(trip(1))   // the next record; its log write retires the journal
        let said = await waitUntil(timeout: 5) { store.journalNotReadInFull }
        XCTAssertTrue(said, "said before the line is dropped")
    }

    /// e.6: a line that ended and is empty is a line that ended and is not a record. A lone newline, and a second
    /// newline after a record, are said; nothing, a record with its one newline and a torn fragment are not. At the
    /// red commit empty lines were passed over.
    func testAnEmptyLineThatEndedIsDamage() throws {
        let line = try XCTUnwrap(EventStore.journalLine(for: trip(1)))
        XCTAssertTrue(EventStore.journalSkipsALineThatEnded(Data("\n".utf8)), "a lone newline")
        XCTAssertTrue(EventStore.journalSkipsALineThatEnded(line + Data("\n".utf8)), "a second newline after a record")
        XCTAssertTrue(EventStore.journalSkipsALineThatEnded(Data("\n".utf8) + line), "an empty line before a record")
        XCTAssertFalse(EventStore.journalSkipsALineThatEnded(Data()), "nothing")
        XCTAssertFalse(EventStore.journalSkipsALineThatEnded(line), "a record with its one newline")
        XCTAssertFalse(EventStore.journalSkipsALineThatEnded(line + Data("#".utf8)), "a torn fragment after a record")
    }

    // MARK: - A share's protection (e.7, e.8)

    /// e.7: the folder is given the evidence's protection while it is empty, and so is the ZIP's place, before a byte
    /// is copied into it; then the ZIP has its bytes. Both Share routes. At the red commit the ZIP was protected after
    /// its copy.
    func testAShareProtectsItsFolderAndItsZipsPlaceWhileEachIsEmpty() async throws {
        let seen = Protected()
        EvidenceExporter.shareProtectionForTesting = { seen.note($0) }
        let (signer, _) = try makeSigner()
        let arm = status(10, "armed"), tripped = trip(12), disarm = status(14, "disarmed")
        let log = [disarm, tripped, arm]
        await signer.certifyIfNeeded(records: [])
        await signer.logWritten(generation: 1, events: log)
        let made = try await exporter(signer).bundle(of: tripped, log: log)
        let zip = try XCTUnwrap(made, "a ZIP")
        XCTAssertEqual(seen.entries.map(\.path), [zip.deletingLastPathComponent().path, zip.path], "its folder, then its ZIP")
        XCTAssertEqual(seen.entries.map(\.size), [0, 0], "each protected while empty")
        XCTAssertGreaterThan(Self.size(of: zip), 0, "then the ZIP's bytes are copied in")
        seen.clear()
        let file = scratch.appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode([trip(1)]).write(to: file)
        let other = try XCTUnwrap(SetAsideLogShare.zip(of: SetAsideLog(url: file), mediaDirectory: media,
                                                       temporaryDirectory: out))
        defer { SetAsideLogShare.remove(other) }
        XCTAssertEqual(seen.entries.map(\.path), [other.deletingLastPathComponent().path, other.path], "the set-aside log's")
        XCTAssertEqual(seen.entries.map(\.size), [0, 0], "each protected while empty")
        XCTAssertGreaterThan(Self.size(of: other), 0, "then the ZIP's bytes are copied in")
    }

    /// e.8, a guard the round adds: a protection refused for the ZIP alone, its folder's given, makes no ZIP and leaves
    /// no folder behind, on both Share routes. (Round e's test refused the folder's, which comes first.)
    func testAProtectionRefusedForTheZipAloneMakesNoZip() async throws {
        EvidenceExporter.shareProtectionForTesting = { url in
            if url.pathExtension == "zip" { throw CocoaError(.fileWriteNoPermission) }
        }
        let (signer, _) = try makeSigner()
        let arm = status(10, "armed"), tripped = trip(12), disarm = status(14, "disarmed")
        let log = [disarm, tripped, arm]
        await signer.certifyIfNeeded(records: [])
        await signer.logWritten(generation: 1, events: log)
        var made: URL?
        do { made = try await exporter(signer).bundle(of: tripped, log: log) } catch {}
        XCTAssertNil(made, "no ZIP")
        XCTAssertEqual(EvidenceExporter.leftoverFolders(in: out), [], "no folder left behind")
        let file = scratch.appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode([trip(1)]).write(to: file)
        XCTAssertThrowsError(try SetAsideLogShare.zip(of: SetAsideLog(url: file), mediaDirectory: media,
                                                      temporaryDirectory: out), "the set-aside log's Share makes none")
        XCTAssertEqual(EvidenceExporter.leftoverFolders(in: out), [], "no folder left behind")
    }

    /// The other half, a guard too: a protection refused for the folder alone, the ZIP's given, makes no ZIP and leaves
    /// no folder behind, on both Share routes.
    func testAProtectionRefusedForTheFolderAloneMakesNoZip() async throws {
        EvidenceExporter.shareProtectionForTesting = { url in
            if url.pathExtension != "zip" { throw CocoaError(.fileWriteNoPermission) }
        }
        let (signer, _) = try makeSigner()
        let arm = status(10, "armed"), tripped = trip(12), disarm = status(14, "disarmed")
        let log = [disarm, tripped, arm]
        await signer.certifyIfNeeded(records: [])
        await signer.logWritten(generation: 1, events: log)
        var made: URL?
        do { made = try await exporter(signer).bundle(of: tripped, log: log) } catch {}
        XCTAssertNil(made, "no ZIP")
        XCTAssertEqual(EvidenceExporter.leftoverFolders(in: out), [], "no folder left behind")
        let file = scratch.appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode([trip(1)]).write(to: file)
        XCTAssertThrowsError(try SetAsideLogShare.zip(of: SetAsideLog(url: file), mediaDirectory: media,
                                                      temporaryDirectory: out), "the set-aside log's Share makes none")
        XCTAssertEqual(EvidenceExporter.leftoverFolders(in: out), [], "no folder left behind")
    }

    // MARK: - Helpers

    /// What a share gave its protection to, and how much was there at that moment: a folder's entries, a file's bytes.
    private final class Protected: @unchecked Sendable {
        private let lock = NSLock()
        private var heard: [(path: String, size: Int)] = []
        func note(_ url: URL) {
            let entry = (path: url.path, size: Item252RoundFTests.size(of: url))
            lock.lock(); heard.append(entry); lock.unlock()
        }
        func clear() { lock.lock(); heard = []; lock.unlock() }
        var entries: [(path: String, size: Int)] { lock.lock(); defer { lock.unlock() }; return heard }
    }

    /// A folder's number of entries, or a file's bytes; -1 when nothing is there.
    nonisolated private static func size(of url: URL) -> Int {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: url.path, isDirectory: &isFolder) else { return -1 }
        if isFolder.boolValue { return (try? files.contentsOfDirectory(atPath: url.path).count) ?? -1 }
        return ((try? files.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? -1
    }

    /// An engine of its own on the free tier, its settings read, the phone unlocked: for the session's tests. `flood`:
    /// for a flood's tests, as item 153's rig has it: no alarm on a suspected attack, and a flood that outlasts the
    /// test.
    private func plainRig(requireGuidedAccess: Bool = false, grace: Int = 0, flood: Bool = false)
        -> (engine: MonitoringEngine, settings: AppSettings, store: EventStore) {
        let settings = AppSettings()
        settings.gracePeriodSeconds = grace
        settings.requireGuidedAccess = requireGuidedAccess
        settings.triggerMode = .any
        settings.captureMode = .photo
        settings.cameraPosition = .front
        var timing = EngineCharacterizationTests.fastTiming
        if flood {
            settings.jammingResponse = false
            timing.sustainedIdleClear = 30
        }
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .free),
                                                          timing: timing,
                                                          protectedDataAvailable: { true }))
        engine.simulateGuidedAccessForTesting(on: false)
        return (engine, settings, store)
    }

    /// Arms through the countdown (0 s), the calibration and its review, to a live session; a Guided Access requirement
    /// that would block the arm is waived for it first.
    private func arm(_ engine: MonitoringEngine, file: StaticString = #filePath, line: UInt = #line) async {
        engine.beginArming()
        engine.liftGuidedAccessRequirementForThisArm()
        engine.confirmGuidedAccessAndStartGrace()
        let live = await waitUntil(timeout: 5) { engine.state == .armed }
        XCTAssertTrue(live, "armed", file: file, line: line)
    }

    /// The flood threshold's trips, each settled before the next: the trip after them is a flood's onset.
    private func tripToTheFloodsThreshold(_ engine: MonitoringEngine, file: StaticString = #filePath,
                                          line: UInt = #line) async {
        for _ in 0..<MonitoringEngine.floodTripThreshold {
            engine.handleTrip(.motion)
            let settled = await waitUntil(timeout: 5) { engine.state == .armed }
            XCTAssertTrue(settled, "a trip before the flood settled", file: file, line: line)
        }
    }

    /// Sweeps that wait a moment between passes, as round d4's tests' do.
    private static let sweepTiming: EngineTiming = {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sweepWaitFloor = 0.05
        timing.sweepWaitCeiling = 0.2
        return timing
    }()

    private func makeSigner() throws -> (EvidenceSigner, TestAttestationChain) {
        let chain = try TestAttestationChain()
        let keys = FakeKeyService(chain: chain)
        let time = TestClock(signedAt)
        let file = EvidenceSignatureFile(url: scratch.appendingPathComponent(EvidenceSignatureFile.name))
        let signer = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.14 (92)", now: { time.now },
                                    retryAfter: 0)
        return (signer, chain)
    }

    private func exporter(_ signer: EvidenceSigner) -> EvidenceExporter {
        EvidenceExporter(signer: signer, mediaDirectory: media, temporaryDirectory: out)
    }

    private func trip(_ minute: Int) -> Event {
        let start = TestApp.date(2026, 11, 17, 1, minute)
        return Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion], motionTrace: [0.5, 1.5])
    }

    private func status(_ minute: Int, _ kind: String, id: UUID = UUID()) -> Event {
        let start = TestApp.date(2026, 11, 17, 1, minute)
        return Event(id: id, startDate: start, endDate: start, triggeredSensors: [], stateChange: kind)
    }

    private func interruption(_ minute: Int, _ cause: InterruptionCause) -> Event {
        let start = TestApp.date(2026, 11, 17, 1, minute)
        return Event(startDate: start, endDate: start, triggeredSensors: [], interrupted: true,
                     interruptionCause: cause.rawValue)
    }

    /// `event`, naming `session` as its armed session.
    private func named(_ event: Event, _ session: String) -> Event {
        var copy = event
        copy.armedSession = session
        return copy
    }

    private func root() throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func plantLog(_ events: [Event]) throws {
        try JSONEncoder().encode(events).write(to: try root().appendingPathComponent("events.json"))
    }

    /// A set-aside log of one record in the store's folder.
    private func setAsideLog(named name: String) throws -> URL {
        let url = try root().appendingPathComponent(name)
        let start = Date(timeIntervalSince1970: 1_762_510_000)
        let record = Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion])
        try JSONEncoder().encode([record]).write(to: url)
        return url
    }

    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
