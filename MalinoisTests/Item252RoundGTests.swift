//
//  Item252RoundGTests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round g (the owner, 2026-11-18: "a", then "ADR amendments approved, wording approved"):
//  gpt6.2-astra's look at round f, answered in one round. Its tests of the backup switch waiting for decisions (ADR
//  0094's decisions 6 to 9; f.1 to f.4) went with that decision in round h (ADR 0097; `Item252RoundHTests`), and so
//  did the camera's error named by a time (f.7; round h names it by the session its report carries). What is here: a
//  session's entries end with its "disarmed" entry, and the limit's entry names the session of the removal (ADR 0095 as
//  amended; f.6). The journal is opened only as a plain file, and an append that cannot look at its last byte starts a
//  line of its own (ADR 0096; f.5, f.8). And the three guards the look found without a test (f.12). Written before
//  the fixes: the red tests fail at that commit; the guards pass on both sides.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item252RoundGTests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated private let scratch = FileManager.default.temporaryDirectory
        .appendingPathComponent("MalinoisItem252G-\(UUID().uuidString)", isDirectory: true)

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem252G")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        EvidenceExporter.shareProtectionForTesting = nil
        switches.logSaveFails = false
        switches.journalTailLookFails = false
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) }
        else { defaults.removeObject(forKey: Self.settingsKey) }
        try? FileManager.default.removeItem(at: scratch)
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - ADR 0095 as amended (f.6, the limit's entry)

    /// f.6 (pure): a session's entries end with its "disarmed" entry. An interruption that names the session and was
    /// written after it is not among them, and shared it comes alone; an event tripped in the session and written after
    /// the disarm still shows the session to its disarm. At the red commit the later interruption was shown.
    func testASessionsEntriesEndWithItsDisarmedEntry() {
        let one = UUID()
        let arm = named(status(1, "armed", id: one), one.uuidString)
        let tripped = named(trip(2), one.uuidString)
        let disarm = named(status(3, "disarmed"), one.uuidString)
        let late = named(interruption(4, .terminated), one.uuidString)   // the next launch's, the marker left behind
        let log = [late, disarm, tripped, arm]
        XCTAssertEqual(EvidenceExporter.watch(around: tripped, in: log), [arm.id, disarm.id],
                       "the session ends with its disarm")
        XCTAssertEqual(EvidenceExporter.watch(around: late, in: log), [], "written after the disarm: it comes alone")
        XCTAssertEqual(EvidenceExporter.watch(around: disarm, in: log), [arm.id], "the disarm itself: its session")
        let after = named(trip(5), one.uuidString)   // tripped in the session, written after its disarm
        XCTAssertEqual(EvidenceExporter.watch(around: after, in: [after] + log), [arm.id, disarm.id],
                       "an event of the session: its arm and its disarm")
    }

    /// f.6, through the launch: the app stopped between the disarm's entry and the removal of the armed marker. The next
    /// launch records an interruption under the saved name; the old trip's ZIP still ends at the disarm.
    func testAnInterruptionRecordedForASessionAlreadyDisarmedIsNotInItsZip() throws {
        let session = UUID()
        let arm = named(status(10, "armed", id: session), session.uuidString)
        let tripped = named(trip(12), session.uuidString)
        let disarm = named(status(14, "disarmed"), session.uuidString)
        try plantLog([disarm, tripped, arm])
        UserDefaults.standard.set(0.5, forKey: MonitoringEngine.armedMarkerKey)   // left behind by the stop
        UserDefaults.standard.set(session.uuidString, forKey: MonitoringEngine.armedSessionKey)
        let rig = plainRig(grace: 30)   // the next launch, the phone unlocked: the recovery runs at once
        let record = try XCTUnwrap(rig.store.events.first { $0.interrupted == true }, "the interruption's record")
        XCTAssertEqual(record.armedSession, session.uuidString, "written under the saved name")
        XCTAssertEqual(EvidenceExporter.watch(around: tripped, in: rig.store.events), [arm.id, disarm.id],
                       "the session's ZIP ends at its disarm")
        XCTAssertEqual(EvidenceExporter.watch(around: record, in: rig.store.events), [], "and that record comes alone")
    }

    /// The limit's "removed to make room" entry is written a step after the removal. A removal made during a session
    /// and reported after its disarm names that session. At the red commit it named the session live at its writing:
    /// none.
    func testTheLimitsEntryNamesTheSessionLiveAtTheRemoval() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        let since = rig.engine.armedSince
        rig.engine.disarm()
        let lost = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending)
        enrollment.registerLocalEvent(lost)
        LateReport.$removalSession.withValue(armed.id.uuidString) {
            rig.engine.noteCountEviction([lost], inWatch: since)   // the report, a step after the removal
        }
        let entry = try XCTUnwrap(rig.store.events.first { $0.stateChange == "unsyncedRemoved" }, "the limit's entry")
        XCTAssertEqual(entry.armedSession, armed.id.uuidString, "the session live at the removal")
    }

    /// The whole path, through the store and the engine: with the incidents' budget full, one more record while a
    /// session is live makes the limit take the oldest, one this phone was meant to upload, and the disarm lands before
    /// the removal's report runs. The entry names that session. Written after the session's "disarmed" entry, it is not
    /// among the session's entries, and shared it comes alone. At the red commit it named the session live at its
    /// writing: none.
    func testALimitsRemovalInASessionReportedAfterItsDisarmNamesThatSessionAndComesAlone() async throws {
        let enrollment = try await verifiedEnrollment()
        let rig = proRig(backup: true, enrollment: enrollment)
        defer { rig.engine.sweepUploadForTesting = nil }
        await arm(rig.engine)
        let armed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armed" })
        // From here to the disarm nothing waits, so no upload runs in between.
        let full = incidents(EventStore.maxIncidentEvents, from: 0)   // the incidents' budget, full
        let oldest = try XCTUnwrap(full.last)
        enrollment.registerLocalEvent(oldest)   // tied to the verified account: one this phone was meant to upload
        rig.store.merge(full)
        XCTAssertTrue(rig.store.events.contains { $0.id == oldest.id }, "at the limit: nothing removed yet")
        rig.store.add(trip(1))   // one more incident while the session is live
        XCTAssertFalse(rig.store.events.contains { $0.id == oldest.id }, "the limit took the oldest incident")
        rig.engine.disarm()      // before the removal's report runs
        let written = await waitUntil(timeout: 5) { rig.store.events.contains { $0.stateChange == "unsyncedRemoved" } }
        XCTAssertTrue(written, "the limit's entry")
        let entry = try XCTUnwrap(rig.store.events.first { $0.stateChange == "unsyncedRemoved" })
        let disarmed = try XCTUnwrap(rig.store.events.first { $0.stateChange == "disarmed" })
        XCTAssertEqual(entry.armedSession, armed.id.uuidString, "the session live at the removal")
        let order = rig.store.events.map(\.id)
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: entry.id)), try XCTUnwrap(order.firstIndex(of: disarmed.id)),
                          "written after the disarm's entry")
        XCTAssertEqual(EvidenceExporter.watch(around: entry, in: rig.store.events), [],
                       "after its session's disarm: it comes alone")
        XCTAssertFalse(EvidenceExporter.watch(around: armed, in: rig.store.events).contains(entry.id),
                       "and it is not among the session's entries")
        rig.store.drainIOForTesting()   // its save lands before the test ends, and with it the marker's allowance
    }

    /// The store hands each removal's report the session that was live at the removal, and "none" for the removals it
    /// had before anyone listened (a launch's trims, an earlier launch's reports).
    func testARemovalsReportCarriesTheSessionLiveAtTheRemoval() async {
        let store = EventStore(switchesForTesting: switches)
        store.armedSessionForNewEvents = { "session-1" }
        let seen = Seen()
        store.onCountEviction = { _, _ in seen.add(LateReport.removalSession) }
        store.merge(incidents(EventStore.maxIncidentEvents + 3, from: 0))   // a removal while session-1 is live
        store.armedSessionForNewEvents = { Event.noArmedSession }   // the session ends before the report runs
        await waitUntil(timeout: 2) { seen.count == 1 }
        XCTAssertEqual(seen.values, ["session-1"], "the session live at the removal")
        // The second store reads the same folder. The first one's report has run, so the report it owed is retired, on
        // its file queue; a second store built before that write lands takes the report for one an earlier launch still
        // owed, and hands over two (chain h's stop: one run in fifteen).
        await waitUntil(timeout: 2) { store.removalsAwaitingReport.isEmpty }
        store.drainIOForTesting()
        let early = EventStore(switchesForTesting: switches)
        early.armedSessionForNewEvents = { "session-2" }
        early.merge(incidents(EventStore.maxIncidentEvents + 3, from: 0))   // before anyone listens
        let late = Seen()
        early.onCountEviction = { _, _ in late.add(LateReport.removalSession) }
        await waitUntil(timeout: 2) { late.count == 1 }
        XCTAssertEqual(late.values, ["session-2"],
                       "held until someone listened, it names the armed session live at its removal, saved with it (ADR 0099)")
    }

    // MARK: - ADR 0096: the journal (f.5, f.8)

    /// f.5: a link stands in the journal's place, pointing at another file. The next record's append writes nothing
    /// through it: the link is removed, itself and never its file, and the journal begins again with the record's line.
    /// At the red commit the append emptied the other file and wrote its line into it.
    func testAnAppendWritesNothingThroughALinkInTheJournalsPlace() throws {
        let journal = try root().appendingPathComponent("events.journal")
        let other = try root().appendingPathComponent("another.json")
        let contents = Data(#"["a file of the store's own, with no newline"]"#.utf8)
        try contents.write(to: other)
        try FileManager.default.createSymbolicLink(at: journal, withDestinationURL: other)
        let store = EventStore(switchesForTesting: switches)
        XCTAssertTrue(store.journalNotReadInFull, "a link is not read, and Home says so")
        let event = trip(1)
        store.add(event)
        // Read at once: the append is done, and the log's write, which retires the journal, has not come back.
        XCTAssertEqual(try Data(contentsOf: other), contents, "the file the link pointed to: not read, cut or written")
        XCTAssertEqual(kind(of: journal), .typeRegular, "the link is gone, and a journal of its own is there")
        XCTAssertEqual(EventStore.journaledEvents(in: try Data(contentsOf: journal)).map(\.id), [event.id],
                       "with the record's line")
    }

    /// Guard: a folder in the journal's place is left as it is, and the append fails, said on Home.
    func testAFolderInTheJournalsPlaceIsLeftAndTheAppendFails() throws {
        let journal = try root().appendingPathComponent("events.journal")
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: true)
        let store = EventStore(switchesForTesting: switches)
        store.add(trip(1))
        XCTAssertEqual(kind(of: journal), .typeDirectory, "left as it is")
        XCTAssertTrue(store.journalDegraded, "the append failed, and Home says the journal could not be written")
    }

    /// f.8: the append cannot look at the journal's last byte. It puts a newline first, so the record's line stands by
    /// itself and whatever was there has ended. At the red commit it took neither the cut nor the newline, and the
    /// fragment swallowed the line.
    func testAnAppendThatCannotLookAtTheLastByteStartsALineOfItsOwn() throws {
        let journal = try root().appendingPathComponent("events.journal")
        let fragment = Data(#"{"id":"torn"#.utf8)
        try fragment.write(to: journal)   // an append a power cut interrupted: no newline
        let store = EventStore(switchesForTesting: switches)
        switches.journalTailLookFails = true
        let event = trip(1)
        store.add(event)
        switches.journalTailLookFails = false
        let written = try Data(contentsOf: journal)
        XCTAssertEqual(written.prefix(fragment.count + 1), fragment + Data([0x0A]), "what was there has ended")
        XCTAssertEqual(EventStore.journaledEvents(in: written).map(\.id), [event.id], "the record's line, by itself")
    }

    /// Guard: an append to a journal that is there and empty writes its line alone, with no empty line before it (a
    /// later read would say an empty line).
    func testAnAppendToAnEmptyJournalWritesItsLineAlone() throws {
        let journal = try root().appendingPathComponent("events.journal")
        try Data().write(to: journal)
        let store = EventStore(switchesForTesting: switches)
        let event = trip(1)
        store.add(event)
        let written = try Data(contentsOf: journal)
        XCTAssertEqual(written.first, UInt8(ascii: "{"), "the record's line first")
        XCTAssertEqual(written.filter { $0 == 0x0A }.count, 1, "one line")
        XCTAssertFalse(EventStore.journalSkipsALineThatEnded(written), "and nothing a later read would say")
    }

    /// The checkpoint reads no link either. With one put in the journal's place after a record was journaled, the
    /// checkpoint leaves it, and nothing in the file it points to becomes a record of this phone's at the next launch.
    /// At the red commit the checkpoint read through the link and rewrote the journal from that file's lines.
    func testTheCheckpointReadsNoLinkPutInTheJournalsPlace() async throws {
        let journal = try root().appendingPathComponent("events.journal")
        let store = EventStore(switchesForTesting: switches)
        let mine = trip(1)
        store.add(mine)   // a line of this phone's: the journal has entries
        let foreign = trip(2)
        let planted = try root().appendingPathComponent("planted.journal")
        try XCTUnwrap(EventStore.journalLine(for: foreign)).write(to: planted)
        try FileManager.default.removeItem(at: journal)
        try FileManager.default.createSymbolicLink(at: journal, withDestinationURL: planted)
        // The log's write lands, and its checkpoint runs: the first one, the link being there since the add's own step.
        let ran = await waitUntil(timeout: 5) { store.logFullSyncsForTesting >= 1 }
        XCTAssertTrue(ran, "the checkpoint ran")
        store.drainIOForTesting()
        XCTAssertEqual(kind(of: journal), .typeSymbolicLink, "the link is left: never read, never replaced")
        let next = EventStore(switchesForTesting: switches)
        XCTAssertFalse(next.events.contains { $0.id == foreign.id }, "nothing it points to became a record of this phone's")
        XCTAssertTrue(next.events.contains { $0.id == mine.id }, "this phone's own record is in the log")
    }

    // MARK: - The guards the look found without a test (f.12)

    /// Guard (f.12a): the journal's line is written from the store's own copy, with the mark to stay and the session's
    /// name, and a launch that has only that line gets both back.
    func testTheJournalsLineCarriesTheMarkToStayAndTheName() throws {
        let journal = try root().appendingPathComponent("events.journal")
        let store = EventStore(switchesForTesting: switches)
        store.keepsNewEventsLocal = { true }   // as with backup off, or while the switch cannot be read (ADR 0097)
        store.armedSessionForNewEvents = { "session-1" }
        let event = trip(1)   // the writer's copy: neither
        store.add(event)
        let line = try Data(contentsOf: journal)
        let journaled = try XCTUnwrap(EventStore.journaledEvents(in: line).first)
        XCTAssertEqual(journaled.keptLocal, true, "the line carries the mark to stay")
        XCTAssertEqual(journaled.armedSession, "session-1", "and the session's name")
        store.drainIOForTesting()
        try Data("[]".utf8).write(to: try root().appendingPathComponent("events.json"))   // the log's write was lost
        try line.write(to: journal)
        let next = EventStore(switchesForTesting: switches)
        let recovered = try XCTUnwrap(next.events.first { $0.id == event.id }, "recovered from its line")
        XCTAssertEqual(recovered.keptLocal, true)
        XCTAssertEqual(recovered.armedSession, "session-1")
    }

    /// Guard (f.12b): the window is chosen by the record as the log has it. A writer's copy from before the add names
    /// nothing; the row names its session.
    func testTheWindowTakesTheRecordAsTheLogHasIt() {
        let one = UUID()
        let arm = named(status(1, "armed", id: one), one.uuidString)
        let row = named(trip(2), one.uuidString)
        var copy = row
        copy.armedSession = nil   // the writer's own copy
        XCTAssertEqual(EvidenceExporter.watch(around: copy, in: [row, arm]), [arm.id], "by the saved row's name")
    }

    /// Guard (f.12c): a ZIP larger than one piece of the copy is copied whole: its size, and its closing record. One that iOS
    /// can't make, or whose bytes can't all be written, as on a full iPhone, is an error, never an empty or cut-off file sent as
    /// evidence with nothing said (BACKLOG 290, the audit's 313 and 314).
    func testAZipLargerThanOnePieceOfTheCopyIsCopiedWhole() throws {
        EvidenceExporter.shareProtectionForTesting = { _ in }
        let folder = scratch.appendingPathComponent("Bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var noise = Data(count: 3 << 20)   // three pieces' worth, and nothing a ZIP can shrink
        let filled = noise.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        XCTAssertEqual(filled, errSecSuccess)
        try noise.write(to: folder.appendingPathComponent("clip.bin"))
        let destination = scratch.appendingPathComponent("Bundle.zip")
        try EvidenceExporter.zip(folder, to: destination)
        let zipped = try Data(contentsOf: destination)
        XCTAssertGreaterThan(zipped.count, 3 << 20, "all of it")
        XCTAssertNotNil(zipped.suffix(66_000).range(of: Data([0x50, 0x4B, 0x05, 0x06])), "with the ZIP's closing record")
        let missing = scratch.appendingPathComponent("No such folder", isDirectory: true)
        XCTAssertThrowsError(try EvidenceExporter.zip(missing, to: scratch.appendingPathComponent("None.zip")),
                             "iOS could make no ZIP, and nothing said so")
        // The ZIP's place can't be written once it is there, so the copy into it fails.
        EvidenceExporter.shareProtectionForTesting = { place in
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: place.path)
        }
        let small = scratch.appendingPathComponent("Small", isDirectory: true)
        try FileManager.default.createDirectory(at: small, withIntermediateDirectories: true)
        try Data("a photo".utf8).write(to: small.appendingPathComponent("photo.jpg"))
        XCTAssertThrowsError(try EvidenceExporter.zip(small, to: scratch.appendingPathComponent("Refused.zip")),
                             "the ZIP's bytes weren't written, and nothing said so")
    }

    // MARK: - Helpers

    private final class Offered: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: Set<UUID> = []
        func add(_ id: UUID) { lock.lock(); ids.insert(id); lock.unlock() }
        func contains(_ id: UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return ids.contains(id) }
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String?] = []
        func add(_ value: String?) { lock.lock(); seen.append(value); lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return seen.count }
        var values: [String?] { lock.lock(); defer { lock.unlock() }; return seen }
    }

    /// An installation verified for the account "owner".
    private func verifiedEnrollment() async throws -> CloudEnrollment {
        let enrollment = CloudEnrollment(file: Self.enrollmentFile(), authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        return enrollment
    }

    /// A Pro engine, disarmed, its settings read (backup as given), the phone unlocked; what a sweep offers is recorded.
    private func proRig(backup: Bool, enrollment: CloudEnrollment)
        -> (engine: MonitoringEngine, settings: AppSettings, store: EventStore, offered: Offered) {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.cloudBackup = backup
        let store = EventStore(switchesForTesting: switches)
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

    /// An engine of its own on the free tier, its settings read, the phone unlocked.
    private func plainRig(grace: Int = 0) -> (engine: MonitoringEngine, settings: AppSettings, store: EventStore) {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = grace
        settings.requireGuidedAccess = false
        settings.triggerMode = .any
        settings.captureMode = .photo
        settings.cameraPosition = .front
        let store = EventStore(switchesForTesting: switches)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .free),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          protectedDataAvailable: { true }))
        engine.simulateGuidedAccessForTesting(on: false)
        return (engine, settings, store)
    }

    /// Arms through the countdown (0 s), the calibration and its review, to a live session.
    private func arm(_ engine: MonitoringEngine, file: StaticString = #filePath, line: UInt = #line) async {
        engine.beginArming()
        engine.liftGuidedAccessRequirementForThisArm()
        engine.confirmGuidedAccessAndStartGrace()
        let live = await waitUntil(timeout: 5) { engine.state == .armed }
        XCTAssertTrue(live, "armed", file: file, line: line)
    }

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

    private func kind(of url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private func incidents(_ count: Int, from offset: Int) -> [Event] {
        let day = Date().addingTimeInterval(-86_400)
        return (0..<count).map { index in
            Event(startDate: day.addingTimeInterval(Double(offset + index)), endDate: day, triggeredSensors: [.motion],
                  cloudSyncState: .pending)
        }
    }

    private func trip(_ minute: Int) -> Event {
        let start = TestApp.date(2026, 11, 18, 1, minute)
        return Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion], motionTrace: [0.5, 1.5])
    }

    private func status(_ minute: Int, _ kind: String, id: UUID = UUID()) -> Event {
        let start = TestApp.date(2026, 11, 18, 1, minute)
        return Event(id: id, startDate: start, endDate: start, triggeredSensors: [], stateChange: kind)
    }

    private func interruption(_ minute: Int, _ cause: InterruptionCause) -> Event {
        let start = TestApp.date(2026, 11, 18, 1, minute)
        return Event(startDate: start, endDate: start, triggeredSensors: [], interrupted: true,
                     interruptionCause: cause.rawValue)
    }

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

    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
