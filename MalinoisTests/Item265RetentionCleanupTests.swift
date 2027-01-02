//
//  Item265RetentionCleanupTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 5, part 1 (docs/design/event-log-retention.md; ADR 0114): the automatic clean-up of iCloud's
//  full photos and clips. A new install starts at Keep forever; an install that never had its settings stored goes on
//  with the period its protection baseline recorded, or 12 months where it recorded none; the clean-up acts only on the
//  period recorded when Settings last closed or at an arm, and sends a batch only while that and the live setting both
//  ask for it; and its first deletion of a full file under a period on this iPhone writes one entry, counting the
//  events of which iCloud deleted a file, the periods reported tied to this iPhone's identifier. Through the engine and
//  the settings' own load, iCloud's side stood in (`retentionAccessForTesting`). Written before the change, red at that
//  commit (against compile-only stubs); the tests named as controls pass on both sides.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265RetentionCleanupTests: XCTestCase {

    nonisolated private static let runKeys = ["com.malinois.cloudRetention.lastRun", "com.malinois.cloudRetention.lastAttempt"]
    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated private static let baselineKey = "com.malinois.protection.recorded"
    /// The periods this iPhone has reported, with its identifier (ADR 0114), spelled out: a renamed key is a change of
    /// behavior these tests must catch.
    nonisolated private static let reportedKey = "com.malinois.retention.autoPurgeReported"
    /// The entry noted before it is written (ADR 0083's order): its ID, its period and this iPhone's identifier.
    nonisolated private static let notedKey = "com.malinois.retention.autoPurgeEntry"

    private let thisPhone = UUID()

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Retention")
        Item265SealedStore.begin()   // the stored settings put back at the end, and a canary of the test's own
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.settingsKey)
        Self.runKeys.forEach { defaults.removeObject(forKey: $0) }
        DeviceIdentity.overrideForTesting = thisPhone
    }

    override func tearDown() {
        Self.runKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        DeviceIdentity.overrideForTesting = nil
        Item265SealedStore.end()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - (a) A new install, and an update (-1)

    /// A new install, its canary missing or readable with nothing stored: Keep forever, and a due pass on Pro sends no
    /// deletion. Red: 12 months, and the pass deleted on it.
    func testANewInstallStartsAtKeepForeverAndItsDuePassDeletesNothing() async throws {
        let settings = AppSettings.load()
        XCTAssertEqual(settings.cloudRetention, .forever, "a new install: nothing deleted until a period is chosen")
        let rig = makeRig(settings, oldEvents: 3)
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.monthsAsked, [], "no pass")
        XCTAssertEqual(rig.icloud.batches.count, 0, "nothing deleted")
        try writeReadableCanary()   // launched before, never saved: the same
        XCTAssertEqual(AppSettings.load().cloudRetention, .forever)
    }

    /// A control: settings an earlier version stored at 12 months read 12 months, and the pass asks for 12.
    func testSettingsStoredAt12MonthsStillRead12AndThePassAsksFor12() async throws {
        try storeSettings(retention: .months12)
        try writeReadableCanary()
        let settings = AppSettings.load()
        XCTAssertEqual(settings.cloudRetention, .months12)
        let rig = makeRig(settings, oldEvents: 2)
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.monthsAsked, [12])
        XCTAssertGreaterThan(rig.icloud.batches.count, 0)
    }

    /// Controls: a value this version cannot read, and damaged settings reset, read Keep forever.
    func testAResetAndAValueThisVersionCannotReadReadKeepForever() throws {
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings(alarm: true))) as? [String: Any])
        stored["cloudRetention"] = "months24"
        UserDefaults.standard.set(try JSONSerialization.data(withJSONObject: stored), forKey: Self.settingsKey)
        XCTAssertEqual(AppSettings.load().cloudRetention, .forever, "a later version's choice")
        UserDefaults.standard.set(Data("not settings".utf8), forKey: Self.settingsKey)
        XCTAssertEqual(AppSettings.load().cloudRetention, .forever, "a reset")
        UserDefaults.standard.dictionaryRepresentation().keys.filter { $0.hasPrefix(Self.settingsKey + ".corrupt-") }
            .forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    /// -1: an install updated from an earlier version that never had its settings stored, its baseline recording 12
    /// months: 12 months after the launch, no change entry, the pass asks for 12, and the next Settings close records
    /// nothing. Green on today's code (its default is 12 months), red against part (a) alone.
    func testAnUpdateWithNoSettingsStoredGoesOnAt12Months() async throws {
        try writeReadableCanary()
        try storeBaseline(.months12)
        let settings = AppSettings.load()
        let rig = makeRig(settings, oldEvents: 2)
        XCTAssertEqual(settings.cloudRetention, .months12, "the period it had")
        XCTAssertEqual(changeEntries(rig), [], "no change entry")
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.monthsAsked, [12])
        rig.engine.recordProtectionChanges()   // Settings closes; the arm records the same way
        rig.engine.recordProtectionChanges()
        XCTAssertEqual(changeEntries(rig), [], "nothing recorded at the next close or arm")
    }

    /// -1: the baseline's own period is taken, not the default, and the settings are stored with it. Red: the default,
    /// and the next Settings close records a change nobody made.
    func testAnUpdateWithNoSettingsStoredTakesItsBaselinesPeriod() async throws {
        try writeReadableCanary()
        try storeBaseline(.months6)
        let settings = AppSettings.load()
        let rig = makeRig(settings, oldEvents: 2)
        XCTAssertEqual(settings.cloudRetention, .months6, "the baseline's period")
        XCTAssertEqual(try storedSettings()?.cloudRetention, .months6, "stored")
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.monthsAsked, [6])
        rig.engine.recordProtectionChanges()
        XCTAssertEqual(changeEntries(rig), [], "no change recorded")
    }

    /// -1, at the unlock after a launch before it: the same. Red: the default, 12 months.
    func testAnUpdateWithNoSettingsStoredTakesItsBaselinesPeriodAtTheUnlock() async throws {
        try storeBaseline(.months3)
        try sealCanary()
        let settings = AppSettings.load()
        settings.useProtectedDataAnswerForTesting { false }
        XCTAssertTrue(settings.awaitingUnlock)
        let rig = makeRig(settings, oldEvents: 2)
        Item265SealedStore.unseal(settings)
        let reached1 = await Item265Rig.waitUntil(timeout: 3) { !settings.awaitingUnlock }
        XCTAssertTrue(reached1, "loaded at the unlock")
        XCTAssertEqual(settings.cloudRetention, .months3)
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.monthsAsked, [3])
        XCTAssertEqual(changeEntries(rig), [])
    }

    /// -1: a baseline recorded before it had the setting: 12 months, the default of every earlier version. Green on
    /// today's code, red against part (a) alone.
    func testABaselineWithNoPeriodReads12Months() async throws {
        try writeReadableCanary()
        var baseline = ProtectionSettings(AppSettings(alarm: true))
        baseline.cloudRetention = nil
        UserDefaults.standard.set(try JSONEncoder().encode(baseline), forKey: Self.baselineKey)
        let settings = AppSettings.load()
        let rig = makeRig(settings, oldEvents: 1)
        XCTAssertEqual(settings.cloudRetention, .months12)
        rig.engine.recordProtectionChanges()
        XCTAssertEqual(changeEntries(rig), [])
    }

    // MARK: - (b) The recorded period (A4, -20)

    /// A4: the picker set to 1 month while Settings is open, then a return to the screen (Notification Centre, a Face ID
    /// sheet): the pass runs on the recorded 12 months and sends nothing while the two differ. Red: it asked for 1 month
    /// and deleted.
    func testAPeriodPickedWhileSettingsIsOpenIsNotTheOneTheCleanUpUses() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 3)
        rig.settings.cloudRetention = .months1   // what the picker writes
        rig.engine.handleScenePhase(true)
        let reached2 = await Item265Rig.waitUntil(timeout: 3) { !rig.icloud.monthsAsked.isEmpty }
        XCTAssertTrue(reached2, "the return's pass")
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(rig.icloud.monthsAsked, [12], "the recorded period, never 1 month")
        XCTAssertEqual(rig.icloud.batches.count, 0, "nothing sent while the live setting asks for another period")
    }

    /// A control: Settings closed, the change is recorded, and the next due pass asks for it.
    func testOnceSettingsClosesThePeriodIsRecordedAndTheNextPassUsesIt() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 3)
        rig.settings.cloudRetention = .months1
        rig.engine.recordProtectionChanges()
        XCTAssertEqual(changeEntries(rig).map(\.sensorSummary), ["iCloud photo and video storage set to Auto-delete after 1 month in Settings"])
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.monthsAsked, [1])
        XCTAssertGreaterThan(rig.icloud.batches.count, 0)
    }

    /// A4: picked and set back in one visit: nothing deleted and nothing recorded. Red: deleted on 1 month.
    func testAPeriodPickedAndSetBackInOneVisitDeletesNothingAndRecordsNothing() async throws {
        let rig = makeRig(settings(.forever), oldEvents: 3)
        rig.settings.cloudRetention = .months1
        await rig.engine.enforceCloudRetentionIfDue()
        rig.settings.cloudRetention = .forever
        rig.engine.recordProtectionChanges()
        XCTAssertEqual(rig.icloud.monthsAsked, [], "no pass on a period never recorded")
        XCTAssertEqual(rig.icloud.batches.count, 0)
        XCTAssertEqual(changeEntries(rig), [])
    }

    /// A period only looked at, then Front chosen and Vision switched off, with Settings still open: none of it counts yet. Control Centre comes and goes, and the
    /// return's clean-up sends nothing. The period put back leaves no entry. Red: switching Vision off recorded the whole visit, and the clean-up deleted by it.
    func testSwitchingVisionOffWithSettingsOpenLetsNoPeriodCount() async throws {
        let settings = settings(.forever)
        settings.enabledSensors.insert(.vision)
        settings.cameraPosition = .rear
        let rig = makeRig(settings, oldEvents: 3)
        rig.settings.cloudRetention = .months1
        SettingsView.whichCamera(rig.settings, rig.engine).wrappedValue = .front
        try VisionsSwitch.flip(false, rig.engine)
        rig.engine.handleScenePhase(true)
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.batches.count, 0, "nothing deleted")
        rig.settings.cloudRetention = .forever
        rig.engine.recordProtectionChanges()
        XCTAssertEqual(rig.store.events.reversed().compactMap(\.stateChange).filter { $0.hasPrefix("setting") }, ["settingOff.vision", "settingSet.cameraPosition.front"])
    }

    /// A control (item 169's codex-2): a pass begun on the recorded period sends no further batch once the live setting
    /// turns to Keep forever.
    func testAPassStopsOnceTheLiveSettingTurnsToKeepForever() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 50)   // 400 names: two batches of 200
        rig.icloud.afterBatch = { rig.settings.cloudRetention = .forever }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.batches.count, 1)
    }

    /// Each batch asks the recorded period too: a 1-month pass; Settings closed at 12 months between its batches, then the
    /// picker set back to 1 month with Settings open: no further batch. A guard (the end look's gpt6.2-astra-16).
    func testAPassStopsOnceAnotherPeriodIsRecordedThoughThePickerComesBack() async throws {
        let rig = makeRig(settings(.months1), oldEvents: 50)   // 400 names: two batches of 200
        rig.icloud.afterBatch = {
            rig.settings.cloudRetention = .months12
            rig.engine.recordProtectionChanges()   // Settings closed
            rig.settings.cloudRetention = .months1   // picked again, Settings open
        }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.batches.count, 1)
    }

    /// -20: while the recorded and the live period differ no batch goes; once Settings closes, the next pass sends under
    /// the newly recorded one. Red: the pass sent on the live value at once.
    func testWhileTheRecordedAndTheLivePeriodDifferNoBatchGoesThenTheNewOneDoes() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 3)
        rig.settings.cloudRetention = .months3
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.batches.count, 0, "the two disagree")
        rig.engine.recordProtectionChanges()
        makeThePassDue()
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.monthsAsked.last, 3)
        XCTAssertGreaterThan(rig.icloud.batches.count, 0)
    }

    /// No readable baseline: no pass, failing closed. Red: a pass on the live value.
    func testNoReadableBaselineNoPass() async throws {
        let rig = makeRig(settings(.months6), oldEvents: 3)
        UserDefaults.standard.set(Data([0xFF]), forKey: Self.baselineKey)
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.monthsAsked, [])
        XCTAssertEqual(rig.icloud.batches.count, 0)
    }

    // MARK: - (c) The entry (-4, -12)

    /// The first pass under a period that had iCloud delete a file writes one entry: the period, the events whose files
    /// iCloud answered deleted, the approved words, no armed session. Red: none.
    func testTheFirstDeletingPassWritesOneEntry() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 3)
        rig.store.armedSessionForNewEvents = { "SESSION" }   // a session live as the pass ends names none on the entry
        await rig.engine.enforceCloudRetentionIfDue()
        let entry = try XCTUnwrap(autoEntries(rig).first, "an entry")
        XCTAssertEqual(autoEntries(rig).count, 1)
        XCTAssertEqual(entry.stateChange.flatMap(Event.iCloudMediaAutoPurged(kind:)),
                       Event.ICloudMediaPurged(months: 12, events: 3, failed: false))
        XCTAssertEqual(entry.sensorSummary, "Automatic clean-up deleted full photos and clips of 3 events older than 12 months "
                       + "from iCloud. Later daily clean-ups under this setting add no entry.")
        XCTAssertEqual(entry.armedSession, Event.noArmedSession, "a clean-up belongs to no armed session")
        XCTAssertEqual(EvidenceExporter.watch(around: entry, in: rig.store.events), [], "shared, it comes alone")
        XCTAssertFalse(entry.isMirrored)
        XCTAssertEqual(EventRow.placeholderIcon(for: entry.stateChange), "trash")
        XCTAssertNil(EventRow.summaryLineLimit(for: entry), "the row shows every word")
    }

    /// A pass part of which failed says so, after its first sentence; one event, one month, in the singular. Red: none.
    func testAPassPartOfWhichFailedSaysSo() async throws {
        let rig = makeRig(settings(.months1), oldEvents: 1)
        rig.icloud.answer = { ids in CloudExfiltrator.RetentionAccess.DeleteAnswer(absent: 1, failed: true, deleted: [ids[0]]) }
        await rig.engine.enforceCloudRetentionIfDue()
        let entry = try XCTUnwrap(autoEntries(rig).first)
        XCTAssertEqual(entry.sensorSummary, "Automatic clean-up deleted full photos and clips of 1 event older than 1 month "
                       + "from iCloud. Some couldn't be deleted. Later daily clean-ups under this setting add no entry.")
    }

    /// -4: a batch the period's change stopped before it was sent is not counted. Red: no entry (the count was of the
    /// events examined).
    func testABatchTheChangeStoppedIsNotCounted() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 50)   // 25 events a batch
        rig.icloud.afterBatch = { rig.settings.cloudRetention = .months6 }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.batches.count, 1)
        XCTAssertEqual(autoEntries(rig).first?.stateChange.flatMap(Event.iCloudMediaAutoPurged(kind:))?.events, 25)
    }

    /// A pass the owner's change of period stopped says nothing failed: its entry counts what was deleted, with no "Some
    /// couldn't be deleted." (the end look's gpt6.2-astra-7 and Gemini 4 Neon-3). Red: it said some couldn't be.
    func testAPassStoppedByAChangeOfPeriodSaysNothingFailed() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 50)   // 25 events a batch
        rig.icloud.afterBatch = { rig.settings.cloudRetention = .months6 }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.batches.count, 1)
        let entry = try XCTUnwrap(autoEntries(rig).first)
        XCTAssertEqual(entry.sensorSummary, "Automatic clean-up deleted full photos and clips of 25 events older than 12 "
                       + "months from iCloud. Later daily clean-ups under this setting add no entry.")
    }

    /// A pass part of which failed before the period's change stopped it still says so. A guard (the follow-up look's
    /// gpt6.2-astra-9 and Gemini 4 Neon mutation 2).
    func testAnEarlierFailureIsStillSaidWhenThePeriodThenChanges() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 50)   // 25 events a batch
        rig.icloud.answer = { ids in
            CloudExfiltrator.RetentionAccess.DeleteAnswer(absent: ids.count - 1, failed: true, deleted: Set(ids.dropFirst()))
        }
        rig.icloud.afterBatch = { rig.settings.cloudRetention = .months6 }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.batches.count, 1)
        XCTAssertTrue(try XCTUnwrap(autoEntries(rig).first).sensorSummary.contains("Some couldn't be deleted."))
    }

    /// A pass whose query of iCloud's records came back incomplete, then stopped by a change of period, still says part
    /// failed. A guard (the second follow-up look's gpt6.2-astra-4 and Gemini 4 Neon-2).
    func testAnEarlierQueryFailureIsStillSaidWhenThePeriodThenChanges() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 50)   // 25 events a batch
        rig.icloud.queryComplete = false
        rig.icloud.afterBatch = { rig.settings.cloudRetention = .months6 }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.batches.count, 1)
        XCTAssertTrue(try XCTUnwrap(autoEntries(rig).first).sensorSummary.contains("Some couldn't be deleted."))
    }

    /// A stopped pass records its attempt and no completed run, so it is tried again as soon as a failed one. A guard (the
    /// follow-up look's Gemini 4 Neon mutation 1).
    func testAStoppedPassIsTriedAgainAsSoonAsAFailedOne() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 50)
        rig.icloud.afterBatch = { rig.settings.cloudRetention = .months6 }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertNil(UserDefaults.standard.object(forKey: Self.runKeys[0]), "no completed run recorded")
        XCTAssertNotNil(UserDefaults.standard.object(forKey: Self.runKeys[1]), "its attempt recorded")
    }

    /// -4: names iCloud answered as already gone count nothing, and a pass made only of those writes no entry and reports
    /// no period: the next pass that deletes writes it.
    func testAlreadyGoneAnswersCountNothing() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 2)
        rig.icloud.answer = { ids in CloudExfiltrator.RetentionAccess.DeleteAnswer(absent: ids.count, failed: false, deleted: []) }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertGreaterThan(rig.icloud.batches.count, 0, "the pass ran")
        XCTAssertEqual(autoEntries(rig), [], "nothing deleted now: no entry")
        rig.icloud.answer = { .deletedAll($0) }
        makeThePassDue()
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(autoEntries(rig).count, 1, "the period was not reported")
    }

    /// -4: mixed answers count only the events with a file deleted. Red: none.
    func testMixedAnswersCountOnlyTheEventsWithADeletion() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 4)
        let deleted = Set(rig.icloud.events.prefix(2).map { CKRecord.ID(recordName: CloudExfiltrator.fullMediaRecordNames(for: $0)[0]) })
        rig.icloud.answer = { ids in
            CloudExfiltrator.RetentionAccess.DeleteAnswer(absent: ids.count, failed: false, deleted: deleted.intersection(ids))
        }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(autoEntries(rig).first?.stateChange.flatMap(Event.iCloudMediaAutoPurged(kind:))?.events, 2)
    }

    /// A control: a beat trail's trim alone writes no entry.
    func testABeatTrailsTrimAloneWritesNoEntry() async throws {
        let rig = makeRig(settings(.months1), oldEvents: 0)
        let old = BeatSession(id: UUID(), start: Date().addingTimeInterval(-400 * 86_400))
        UserDefaults.standard.set(try JSONEncoder().encode([old]), forKey: "com.malinois.beats.sessions")
        UserDefaults.standard.set(true, forKey: "com.malinois.beats.sessionsSeeded")
        var trimmed: [UUID] = []
        rig.engine.beatTrailsTrimForTesting = { sessions in
            trimmed += sessions.map(\.id)
            return Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, .trimmed) })
        }
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(trimmed, [old.id], "the trail was trimmed")
        XCTAssertEqual(autoEntries(rig), [])
    }

    /// A second deleting pass under the same period writes none. Red: none at all.
    func testASecondDeletingPassUnderTheSamePeriodWritesNone() async throws {
        let rig = makeRig(settings(.months12), oldEvents: 2)
        await rig.engine.enforceCloudRetentionIfDue()
        try await waitForTheEntrysSave(rig)
        makeThePassDue()
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(rig.icloud.monthsAsked, [12, 12], "two deleting passes")
        XCTAssertEqual(autoEntries(rig).count, 1)
    }

    /// The app stopped with the entry in the journal, before its period was marked reported (the log never saved): the
    /// next launch's pass finds the noted entry in the log and writes no second one. Red: none at all.
    func testAStopBeforeThePeriodWasMarkedWritesNoSecondEntry() async throws {
        let switches = EventStore.SwitchesForTesting()
        switches.logSaveFails = true
        let rig = makeRig(settings(.months12), oldEvents: 2, store: EventStore(switchesForTesting: switches))
        await rig.engine.enforceCloudRetentionIfDue()
        let first = try XCTUnwrap(autoEntries(rig).first, "the entry, in the journal")
        rig.store.drainIOForTesting()
        let relaunched = makeRig(settings(.months12), oldEvents: 2, store: EventStore())   // the journal's recovery
        XCTAssertTrue(relaunched.store.events.contains { $0.id == first.id }, "recovered from the journal")
        makeThePassDue()
        await relaunched.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(autoEntries(relaunched).map(\.id), [first.id], "no second entry")
        try await waitForTheEntrysSave(relaunched)
        makeThePassDue()
        await relaunched.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(autoEntries(relaunched).count, 1, "and the period counts as reported")
    }

    /// The app stopped after the entry was noted and before it was written: the next deleting pass writes it, under the
    /// noted ID. Red: none.
    func testAStopBeforeTheEntryWasWrittenWritesItUnderTheNotedID() async throws {
        let noted = UUID()
        UserDefaults.standard.set(["id": noted.uuidString, "months": 12, "device": thisPhone.uuidString] as [String: Any],
                                  forKey: Self.notedKey)
        let rig = makeRig(settings(.months12), oldEvents: 2)
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(autoEntries(rig).map(\.id), [noted])
    }

    /// -12: 1 month, then 3, then 1 again: an entry for each of the first two, none for 1 month chosen again. Red: none.
    func testAPeriodChosenAgainAfterAnotherWritesNone() async throws {
        let rig = makeRig(settings(.months1), oldEvents: 2)
        await rig.engine.enforceCloudRetentionIfDue()
        try await waitForTheEntrysSave(rig)
        for period in [CloudRetention.months3, .months1] {
            rig.settings.cloudRetention = period
            rig.engine.recordProtectionChanges()
            makeThePassDue()
            await rig.engine.enforceCloudRetentionIfDue()
            try await waitForTheEntrysSave(rig)
        }
        XCTAssertEqual(rig.icloud.monthsAsked, [1, 3, 1])
        XCTAssertEqual(autoEntries(rig).compactMap { $0.stateChange.flatMap(Event.iCloudMediaAutoPurged(kind:))?.months }.sorted(),
                       [1, 3])
    }

    /// -12: preferences restored onto an iPhone with another identifier, which reported 12 months: its own first deletion
    /// under 12 months writes one. Red: none.
    func testPreferencesRestoredOntoAnotherIPhoneReportItsOwnFirstDeletion() async throws {
        UserDefaults.standard.set(["device": UUID().uuidString, "months": [12]] as [String: Any], forKey: Self.reportedKey)
        let rig = makeRig(settings(.months12), oldEvents: 2)
        await rig.engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(autoEntries(rig).count, 1)
    }

    // MARK: - Helpers

    /// iCloud's side of the clean-up: the events older than any period, each query's cutoff, each batch sent, and its
    /// answer.
    @MainActor
    private final class ICloud {
        let server = Date()
        var events: [UUID] = []
        var cutoffs: [Date] = []
        var batches: [[CKRecord.ID]] = []
        var answer: ([CKRecord.ID]) -> CloudExfiltrator.RetentionAccess.DeleteAnswer = { .deletedAll($0) }
        var afterBatch: (() -> Void)?
        /// Whether the query of the records past the cutoff reads every record (false: an incomplete walk).
        var queryComplete = true

        /// The period each pass asked for, from its cutoff (one query a pass, for the newer record type).
        var monthsAsked: [Int] {
            cutoffs.compactMap { cutoff in
                [1, 3, 6, 12].first { CloudExfiltrator.serverAnchoredPurgeCutoff(monthsOld: $0, observedServerDate: server) == cutoff }
            }
        }
    }

    private struct Rig {
        let settings: AppSettings
        let store: EventStore
        let engine: MonitoringEngine
        let icloud: ICloud
    }

    private func makeRig(_ settings: AppSettings, oldEvents: Int, store: EventStore? = nil) -> Rig {
        let cloud = CloudExfiltrator()
        cloud.accountIdentityForTesting = { nil }   // no account: the trail's trim finds no lease at once
        let icloud = ICloud()
        icloud.events = (0..<oldEvents).map { _ in UUID() }
        cloud.retentionAccessForTesting = CloudExfiltrator.RetentionAccess(
            serverDate: { _ in icloud.server },
            mediaEvents: { cutoff, type in
                guard type == CloudExfiltrator.metaRecordTypeV2 else { return ([], true) }
                icloud.cutoffs.append(cutoff)
                return (icloud.events, icloud.queryComplete)
            },
            beatRecords: { _, _ in [:] },
            delete: { ids in
                icloud.batches.append(ids)
                let answer = icloud.answer(ids)
                icloud.afterBatch?()
                return answer
            })
        let log = store ?? EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: log, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        addTeardownBlock { @MainActor in log.drainIOForTesting() }
        return Rig(settings: settings, store: log, engine: engine, icloud: icloud)
    }

    /// Settings at `retention`, as the owner left them: the launch records them as its baseline.
    private func settings(_ retention: CloudRetention) -> AppSettings {
        let settings = AppSettings(alarm: true)
        settings.cloudRetention = retention
        return settings
    }

    /// A day has passed, and the week that a pass which found nothing waits (1.18).
    private func makeThePassDue() {
        (Self.runKeys + [MonitoringCloudCoordinator.nothingWasThereKey]).forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    /// The clean-up's entries, readable or not.
    private func autoEntries(_ rig: Rig) -> [Event] {
        rig.store.events.filter { $0.stateChange?.hasPrefix("iCloudMediaAutoPurged.") == true }
    }

    private func changeEntries(_ rig: Rig) -> [Event] {
        rig.store.events.filter { $0.stateChange?.hasPrefix("settingSet.cloudRetention") == true }
    }

    /// Waits until the log with the clean-up's entries is on disk, by which the period counts as reported.
    private func waitForTheEntrysSave(_ rig: Rig) async throws {
        let ids = autoEntries(rig).map(\.id)
        var saved = Set<UUID>()
        for id in ids { rig.store.whenOnDisk(id) { saved.insert(id) } }
        let reached3 = await Item265Rig.waitUntil(timeout: 3) { saved.count == ids.count }
        XCTAssertTrue(reached3, "the entries saved")
    }

    private func writeReadableCanary() throws {
        let url = AppSettings.canaryURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: url)
    }

    private func sealCanary() throws {
        try writeReadableCanary()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: AppSettings.canaryURL.path)
    }

    /// Settings stored as an earlier version stored them, at `retention`. The object is let go: its autosave must not
    /// write over what the test stores later.
    private func storeSettings(retention: CloudRetention) throws {
        let earlier = AppSettings(alarm: true)
        earlier.cloudRetention = retention
        UserDefaults.standard.set(try JSONEncoder().encode(earlier), forKey: Self.settingsKey)
    }

    private func storedSettings() throws -> AppSettings? {
        try UserDefaults.standard.data(forKey: Self.settingsKey).map { try JSONDecoder().decode(AppSettings.self, from: $0) }
    }

    /// The protection baseline an earlier version's launch recorded from its settings, its period `retention`.
    private func storeBaseline(_ retention: CloudRetention) throws {
        let earlier = AppSettings(alarm: true)
        earlier.cloudRetention = retention
        UserDefaults.standard.set(try JSONEncoder().encode(ProtectionSettings(earlier)), forKey: Self.baselineKey)
    }
}
