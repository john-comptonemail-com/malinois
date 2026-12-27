//
//  Item265FullLogTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 5, parts 2 and 3 (docs/design/event-log-retention.md; ADR 0114): a full log while an armed
//  session is live. The live session's first 50 incidents and first 10 status entries, and its newest row, are passed
//  over while it is live, and not counted as going; the owner's own disarm records ("You (disarm)") go first, before
//  other devices' copies; and when the limit takes any other record of the live session, the log says so once, on every
//  tier, and that entry stays while the session is live. Through a real store at the real budgets, with the exact
//  survivors and the exact total after each add, merge, unlock load and upload's end, and through the engine for its
//  entry. Written before the change, red at that commit (against compile-only stubs); the tests named as controls pass
//  on both sides.
//

import XCTest
@testable import Malinois

@MainActor
final class Item265FullLogTests: XCTestCase {

    private let live = UUID()
    private var session: String { live.uuidString }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265FullLog")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Part 2: a long handling (mythos-1, -19, -2)

    /// A log at 500 incidents with no older flood rows: a long flood's record and its 30 photos, the live session's, all
    /// remain, older rows going, 500 after each add. Red: the photos replaced one another, and the record went.
    func testAFloodsRecordAndItsPhotosAllRemainOnAFullLog() throws {
        let older = (0..<500).map { row($0) }
        let store = try makeStore(oldestFirst: older, live: session)
        var flood: [Event] = []
        for n in 0..<31 {
            flood.append(store.add(row(1_000 + n, session: session, flood: true)))
            XCTAssertEqual(incidents(store).count, 500, "500 after each add")
        }
        XCTAssertEqual(ids(store, of: flood), Set(flood.map(\.id)), "the record and every photo remain")
        XCTAssertEqual(ids(store, of: older), Set(older.dropFirst(31).map(\.id)), "the oldest rows went in their place")
    }

    /// -19: past its first 50 incidents, the session's first 50 remain and its newest, and its later flood photos replace
    /// one another; 51 older rows went for them, and no more. Red: its own photos went first.
    func testPastFiftyTheSessionsFirstFiftyAndItsNewestRemain() throws {
        let older = (0..<500).map { row($0) }
        let store = try makeStore(oldestFirst: older, live: session)
        var flood: [Event] = []
        for n in 0..<60 { flood.append(store.add(row(1_000 + n, session: session, flood: true))) }
        XCTAssertEqual(incidents(store).count, 500)
        XCTAssertEqual(ids(store, of: flood), Set((flood.prefix(50) + [flood[59]]).map(\.id)), "the first 50 and the newest")
        XCTAssertEqual(ids(store, of: older), Set(older.dropFirst(51).map(\.id)), "at most 51 older rows")
    }

    /// -2 and question 4: a long flood on a full log takes the owner's disarm records first, then other devices' copies,
    /// then flood rows, older ones and its own later photos; no other older row goes. Red: copies, then flood rows, then its
    /// own photos, the owner's records never. Since 1.17 the flood rows are thinned out together over their time, where the oldest went first
    /// (BACKLOG 290): each flood's first and last stay longest.
    func testALongFloodTakesTheOwnersRecordsThenCopiesThenFloodRows() throws {
        let owners = (0..<30).map { row($0, owner: true) }
        let copies = (30..<60).map { row($0, copyFrom: "iPad") }
        let floods = (60..<90).map { row($0, flood: true) }
        let others = (90..<500).map { row($0) }
        let store = try makeStore(oldestFirst: owners + copies + floods + others, live: session)
        var flood: [Event] = []
        for n in 0..<30 { flood.append(store.add(row(1_000 + n, session: session, flood: true))) }
        XCTAssertEqual(ids(store, of: owners), [], "the owner's disarm records went first")
        XCTAssertEqual(ids(store, of: copies), Set(copies.map(\.id)), "the copies still there")
        for n in 30..<120 { flood.append(store.add(row(1_000 + n, session: session, flood: true))) }
        XCTAssertEqual(ids(store, of: copies), [], "then the copies")
        XCTAssertEqual(ids(store, of: others), Set(others.map(\.id)), "no other older row")
        XCTAssertEqual(ids(store, of: floods).count + ids(store, of: flood).count, 90, "then flood rows alone, sixty of them")
        XCTAssertTrue(ids(store, of: flood).isSuperset(of: (flood.prefix(50) + flood.suffix(1)).map(\.id)), "its first 50 stay, and its newest")
        XCTAssertTrue(ids(store, of: floods).isSuperset(of: [floods[0].id, floods[29].id]), "and the older flood's ends")
        XCTAssertLessThan(ids(store, of: floods).count, 20, "thinned out")
        XCTAssertLessThan(ids(store, of: Array(flood.dropFirst(50))).count, 60, "and so are its own later photos")
        XCTAssertEqual(incidents(store).count, 500)
    }

    // MARK: - Part 2: other devices' copies (question 4)

    /// A control: a copy arriving at a full log whose only owner row is the newest, which the limit never takes: an older
    /// copy goes in its place.
    func testAnArrivingCopyTakesAnOlderCopyWhenTheOnlyOwnerRowIsTheNewest() throws {
        let olderCopies = (0..<10).map { row($0, copyFrom: "iPad") }
        let own = (10..<499).map { row($0) }
        let newestOwner = row(499, owner: true)
        let store = try makeStore(oldestFirst: olderCopies + own + [newestOwner])
        let arriving = row(2_000, copyFrom: "iPad")
        store.merge([arriving])
        XCTAssertEqual(incidents(store).count, 500)
        XCTAssertNotNil(store.events.first { $0.id == arriving.id }, "the arriving copy stays")
        XCTAssertNil(store.events.first { $0.id == olderCopies[0].id }, "the oldest copy went")
        XCTAssertNotNil(store.events.first { $0.id == newestOwner.id })
    }

    /// Question 4: 500 incidents of this phone's, 200 of them the owner's: an arriving copy stays and the oldest owner
    /// record goes. Red: the copy was taken as it arrived.
    func testAnArrivingCopyStaysWhileTheLogHasOwnerRecordsToGive() throws {
        let rows = (0..<500).map { row($0, owner: $0 % 5 < 2) }   // 200 owner rows among them
        let store = try makeStore(oldestFirst: rows)
        let arriving = row(2_000, copyFrom: "iPad")
        store.merge([arriving])
        XCTAssertEqual(incidents(store).count, 500)
        XCTAssertNotNil(store.events.first { $0.id == arriving.id }, "the copy stays")
        XCTAssertNil(store.events.first { $0.id == rows[0].id }, "the oldest owner record went")
    }

    /// A control: with no owner records, the arriving copy goes first, as before.
    func testWithNoOwnerRecordsTheArrivingCopyGoesFirst() throws {
        let rows = (0..<500).map { row($0) }
        let store = try makeStore(oldestFirst: rows)
        let arriving = row(2_000, copyFrom: "iPad")
        store.merge([arriving])
        XCTAssertNil(store.events.first { $0.id == arriving.id })
        XCTAssertEqual(ids(store, of: rows), Set(rows.map(\.id)))
    }

    /// "You (disarm)" records go before any other incident of this phone's, oldest first, whatever their upload state.
    /// Red: by their class, the synced rows first.
    func testTheOwnersDisarmRecordsGoFirst() throws {
        let synced = (0..<300).map { row($0) }
        let owners = (300..<500).map { row($0, owner: true, synced: false) }
        let store = try makeStore(oldestFirst: synced + owners)
        store.add(row(2_000))
        store.add(row(2_001))
        XCTAssertEqual(ids(store, of: synced), Set(synced.map(\.id)), "no synced row went")
        XCTAssertEqual(ids(store, of: owners), Set(owners.dropFirst(2).map(\.id)), "the two oldest owner records went")
    }

    // MARK: - Part 2: the rule at each path, and its controls

    /// The live session's first rows are passed over at a merge of this phone's own rows, at an upload's end and at the
    /// unlock's load, as at an add. Red: its first row went at each.
    func testTheSessionsFirstRowsArePassedOverAtEachPath() async throws {
        let first = (0..<50).map { row($0, session: session) }
        let others = (50..<500).map { row($0) }
        // An add.
        var store = try makeStore(oldestFirst: first + others, live: session)
        store.add(row(2_000, session: session))
        XCTAssertEqual(ids(store, of: first), Set(first.map(\.id)), "add: the first rows remain")
        XCTAssertNil(store.events.first { $0.id == others[0].id }, "add: the oldest other row went")
        // A merge of this phone's own row it did not hold.
        store.drainIOForTesting()
        store = try makeStore(oldestFirst: first + others, live: session)
        store.merge([row(2_001, session: session)])
        XCTAssertEqual(ids(store, of: first), Set(first.map(\.id)), "merge")
        XCTAssertEqual(incidents(store).count, 500)
        // The end of an upload the limit waited for.
        store.drainIOForTesting()
        store = try makeStore(oldestFirst: first + others, live: session)
        store.beginUpload(others[0].id)
        store.add(row(2_002, session: session))
        XCTAssertEqual(incidents(store).count, 501, "over while the upload runs")
        store.endUpload(others[0].id)
        XCTAssertEqual(incidents(store).count, 500)
        XCTAssertEqual(ids(store, of: first), Set(first.map(\.id)), "upload's end")
        // The load at the unlock, after a launch while the phone was locked.
        store.drainIOForTesting()
        try? FileManager.default.removeItem(at: try XCTUnwrap(EventStore.rootOverrideForTesting))
        let lock = LockState()
        let log = try writeLog(oldestFirst: first + others + [row(2_003)])
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)
        store = EventStore(protectedDataAvailable: { lock.unlocked })
        addTeardownBlock { @MainActor [store] in store.drainIOForTesting() }
        store.armedSessionForNewEvents = { [session] in session }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        lock.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let reached4 = await Item265Rig.waitUntil(timeout: 3) { [store] in store.acceptsWrites }
        XCTAssertTrue(reached4, "read at the unlock")
        XCTAssertEqual(incidents(store).count, 500)
        XCTAssertEqual(ids(store, of: first), Set(first.map(\.id)), "unlock's load")
    }

    /// One of the session's first rows whose upload runs is never taken and does not count as going: the log meets its
    /// budget by another row while that upload runs (the end look's gpt6.2-astra-8). Red: over until the upload ended.
    func testAFirstRowWhoseUploadRunsDoesNotHoldTheLogOverItsBudget() throws {
        let first = (0..<50).map { row($0, session: session) }
        let others = (50..<500).map { row($0) }
        let store = try makeStore(oldestFirst: first + others, live: session)
        store.beginUpload(first[10].id)
        store.add(row(2_000, session: session))
        XCTAssertEqual(incidents(store).count, 500, "within the budget while the upload runs")
        XCTAssertNil(store.events.first { $0.id == others[0].id }, "the oldest other row went")
        XCTAssertNotNil(store.events.first { $0.id == first[10].id }, "the first row stays")
        store.endUpload(first[10].id)
    }

    /// One of the session's first status entries whose upload runs is passed over as an incident is: the status budget is
    /// met by another entry while that upload runs. A guard (the follow-up look's gpt6.2-astra-7).
    func testAFirstStatusEntryWhoseUploadRunsDoesNotHoldItsBudgetOver() throws {
        let first = (0..<10).map { row($0, session: session, kind: "motionStalled") }
        let others = (10..<100).map { row($0, kind: "motionStalled") }
        let store = try makeStore(oldestFirst: first + others, live: session)
        store.beginUpload(first[3].id)
        store.add(row(2_000, session: session, kind: "motionStalled"))
        XCTAssertEqual(store.events.filter { $0.isStateChange && !$0.isMirrored }.count, 100, "within the budget")
        XCTAssertNil(store.events.first { $0.id == others[0].id }, "the oldest other entry went")
        XCTAssertNotNil(store.events.first { $0.id == first[3].id }, "the first entry stays")
        store.endUpload(first[3].id)
    }

    /// The session's first rows are its first by their place in the log, never by their times, which the phone's clock
    /// sets: a log full of the visit's records, its first one dated last (the clock set forward, then back), still has that
    /// first one. Red: the oldest row went.
    func testTheFirstRowsAreByPlaceNotByTime() throws {
        var visit = (0..<500).map { row($0, session: session) }
        let first = visit[0]
        visit[0] = Event(id: first.id, startDate: Date(timeIntervalSince1970: 1_790_000_000),
                         endDate: Date(timeIntervalSince1970: 1_790_000_000), triggeredSensors: [.touch], cloudSyncState: .synced)
        visit[0].armedSession = session
        let store = try makeStore(oldestFirst: visit, live: session)
        store.add(row(2_000, session: session))
        XCTAssertNotNil(store.events.first { $0.id == first.id }, "its first row, though dated last")
        XCTAssertNil(store.events.first { $0.id == visit[50].id }, "the first past the 50 went")
    }

    /// A control: a launch's load, before the engine is wired, knows no live session.
    func testALaunchsLoadKnowsNoLiveSession() throws {
        let first = (0..<50).map { row($0, session: session) }
        let store = try makeStore(oldestFirst: first + (50..<501).map { row($0) })
        XCTAssertEqual(incidents(store).count, 500)
        XCTAssertNil(store.events.first { $0.id == first[0].id }, "the oldest row went, as ever")
    }

    /// A control: a session a restart ended is history for the session the re-arm starts.
    func testASessionARestartEndedIsHistory() throws {
        let ended = (0..<500).map { row($0, session: UUID().uuidString) }
        let store = try makeStore(oldestFirst: ended, live: session)
        store.add(row(2_000, session: session))
        XCTAssertNil(store.events.first { $0.id == ended[0].id })
    }

    /// A control: disarmed, the order is today's but for owner records: flood rows first, since 1.17 one with the closest neighbours, and neither end.
    func testDisarmedTheOrderIsTodays() throws {
        let synced = (0..<400).map { row($0) }
        let floods = (400..<500).map { row($0, flood: true) }
        let store = try makeStore(oldestFirst: synced + floods)
        store.add(row(2_000))
        XCTAssertEqual(ids(store, of: floods).count, 99, "one flood row")
        XCTAssertTrue(ids(store, of: floods).isSuperset(of: [floods[0].id, floods[99].id]), "and no end")
        XCTAssertEqual(ids(store, of: synced), Set(synced.map(\.id)))
    }

    // MARK: - Part 2 (c): the entry (mythos-2, -8)

    /// Steady taps, under the flood bar, on the free tier: the visit's first 50 records remain to the end, and once its
    /// own later records go the log says so once, naming the session. Red: its first records went, and nothing was said.
    func testAVisitsFirstFiftyRemainAndTheLogSaysSoOnTheFreeTier() async throws {
        let rig = try await armedRig(pro: false)
        let visit = (0..<500).map { row($0, session: rig.session) }
        rig.store.merge(Array(visit.reversed()))   // the visit so far: its records, the newest first
        for n in 0..<10 { rig.store.add(row(2_000 + n, session: rig.session)) }
        XCTAssertEqual(ids(rig.store, of: visit), Set((visit.prefix(50) + visit.dropFirst(60)).map(\.id)),
                       "the first 50 remain; the next went")
        let entries = try await removalEntries(rig, count: 1)
        XCTAssertEqual(entries.first?.armedSession, rig.session, "it names the session")
        let kept = try XCTUnwrap(rig.store.events.first { $0.id == visit[0].id })
        XCTAssertTrue(EvidenceExporter.watch(around: kept, in: rig.store.events).contains(try XCTUnwrap(entries.first).id),
                      "a ZIP of the session's records shows it")
        XCTAssertEqual(entries.first?.sensorSummary, "Some of this armed session's records were removed to make room (log full)")
        XCTAssertEqual(EventRow.placeholderIcon(for: entries.first?.stateChange), "tray.full")
        for n in 10..<20 { rig.store.add(row(2_000 + n, session: rig.session)) }
        let entriesNow5 = try await removalEntries(rig, count: 1)
        XCTAssertEqual(entriesNow5.count, 1, "once a session")
    }

    /// The same on Pro, with records iCloud has: the entry, which Pro's own entry for records not uploaded is not. Red:
    /// none.
    func testTheEntryOnPro() async throws {
        let rig = try await armedRig(pro: true)
        let visit = (0..<500).map { row($0, session: rig.session) }
        rig.store.merge(Array(visit.reversed()))
        rig.store.add(row(2_000, session: rig.session))
        _ = try await removalEntries(rig, count: 1)
        XCTAssertFalse(rig.store.events.contains { $0.stateChange == "unsyncedRemoved" })
    }

    /// The entry is left out of the restart's estimate of when monitoring last ran: a report replayed later says nothing
    /// of that. Red: counted.
    func testTheEntryIsLeftOutOfTheRestartsEstimate() async throws {
        let rig = try await armedRig(pro: false)
        let later = Date().addingTimeInterval(600)   // a report replayed at a later launch
        var entry = Event(startDate: later, endDate: later, triggeredSensors: [], cloudSyncState: .pending,
                          stateChange: Event.sessionRecordsRemovedKind)
        entry.armedSession = rig.session
        rig.store.add(entry)
        let newest = try XCTUnwrap(rig.engine.armedSessionsNewestRecord(rig.session), "the armed entry's time")
        XCTAssertLessThan(newest, later, "not the entry's time")
    }

    // MARK: - Part 3: this phone's status entries (M13 with S1, ruling (4))

    /// Armed with Guided Access off, 60 trips to the background and back on a full status budget: the "armed" entry and
    /// the session's first lapses remain, older entries going first; the entry once its own later entries went, still
    /// there after 40 more trips. Red: "armed" gone, and no entry on the free tier.
    func testTripsToTheBackgroundKeepTheArmedEntryAndTheFirstLapses() async throws {
        let older = (0..<100).map { row($0, kind: "motionStalled") }
        let rig = try await armedRig(pro: false, oldestFirst: older)
        // The five lapses an armed session records (BACKLOG 265's group 6, part 7), then other status entries of the
        // session in place of later lapses, which write nothing past the fifth.
        for _ in 0..<5 { await tripToTheBackground(rig) }
        for _ in 0..<30 { _ = rig.engine.logStateChange("motionStalled") }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(rig.store.events.contains { $0.stateChange == Event.sessionRecordsRemovedKind },
                       "older entries going say nothing")
        for _ in 0..<80 { _ = rig.engine.logStateChange("motionStalled") }
        let own = rig.store.events.filter { !$0.isMirrored && ($0.isStateChange || $0.interrupted == true) }
        XCTAssertEqual(own.count, 100, "the budget")
        XCTAssertEqual(ids(rig.store, of: older), [], "older entries went first")
        XCTAssertTrue(own.contains { $0.stateChange == "armed" && $0.armedSession == rig.session }, "the armed entry")
        let firstLapses = own.filter { $0.armedSession == rig.session && $0.stateChange != Event.sessionRecordsRemovedKind }
            .suffix(10)
        XCTAssertEqual(firstLapses.last?.stateChange, "armed", "the session's first ten, the armed entry the first")
        XCTAssertEqual(firstLapses.filter { $0.interrupted == true }.count, 5, "and its first lapses")
        _ = try await removalEntries(rig, count: 1)
        for _ in 0..<80 { _ = rig.engine.logStateChange("motionStalled") }
        let entriesNow6 = try await removalEntries(rig, count: 1)
        XCTAssertEqual(entriesNow6.count, 1, "still there, and once")
        XCTAssertTrue(rig.store.events.contains { $0.stateChange == "armed" && $0.armedSession == rig.session })
    }

    /// A control (the stated limit): disarmed, 100 settings changes push the older entries out, oldest first. No entry
    /// of removed records follows: the removal's report names "none", now or handed over at a later launch.
    func testDisarmedSettingsChangesGoOldestFirst() async throws {
        let older = (0..<100).map { row($0, kind: "motionStalled") }
        let store = try makeStore(oldestFirst: older)
        let engine = makeEngine(store: store, pro: false)
        for n in 0..<100 {
            engine.settings.jammingResponse = n % 2 == 1
            engine.recordProtectionChanges()
        }
        XCTAssertEqual(ids(store, of: older), [], "every older entry went")
        XCTAssertEqual(store.events.filter { $0.isStateChange }.count, 100)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(store.events.contains { $0.stateChange == Event.sessionRecordsRemovedKind }, "no session: no entry")
        LateReport.$removalSession.withValue(Event.noArmedSession) { engine.noteSessionRecordsRemoved(older) }
        XCTAssertFalse(store.events.contains { $0.stateChange == Event.sessionRecordsRemovedKind }, "none: no entry")
    }

    // MARK: - The pure rule

    /// The order, one fixture a pass: the live session's pinned rows and the newest are passed over and not counted as
    /// going; the owner's disarm records go first, then copies, flood rows, synced rows and the rest. Red: pinned rows
    /// taken as any other, the owner's records by their class.
    func testThePureOrder() {
        typealias Row = EventStore.EvictionRow
        let newest = Row(id: UUID()), a = Row(id: UUID(), isSynced: true), b = Row(id: UUID(), isSynced: true)
        let pinned1 = Row(id: UUID(), isSynced: true, pinned: true), pinned2 = Row(id: UUID(), isSynced: true, pinned: true)
        XCTAssertEqual(EventStore.countEvictionOrder(events: [newest, a, b, pinned1, pinned2], incidentCap: 3, auditCap: 100),
                       [b.id, a.id], "the oldest unpinned rows, the pinned ones not counted as going")
        let copy = Row(id: UUID(), isSynced: true, isMirrored: true), owner = Row(id: UUID(), isOwnerDisarm: true)
        let floodRow = Row(id: UUID(), isFlood: true)
        XCTAssertEqual(EventStore.countEvictionOrder(events: [newest, owner, floodRow, copy, a], incidentCap: 4, auditCap: 100),
                       [owner.id], "the owner's record before an older copy")
        XCTAssertEqual(EventStore.countEvictionOrder(events: [newest, owner, floodRow, copy, a], incidentCap: 2, auditCap: 100),
                       [owner.id, copy.id, floodRow.id])
        let status = Row(id: UUID(), isAudit: true), pinnedStatus = Row(id: UUID(), isAudit: true, pinned: true)
        XCTAssertEqual(EventStore.countEvictionOrder(events: [Row(id: UUID(), isAudit: true), status, pinnedStatus],
                                                     incidentCap: 500, auditCap: 1), [status.id], "status entries too")
    }

    /// Which rows are pinned: the live session's first 50 incidents and first 10 status entries by their place, its
    /// notices of removals and of its allowance; never another device's copy, nor a row of another session, and none
    /// for "none", which rows name though it is no session. Red: none.
    func testThePinnedRows() {
        var rows: [Event] = []   // oldest first
        let incidentsOfIt = (0..<60).map { row($0, session: session) }
        let statusOfIt = (60..<75).map { row($0, session: session, kind: "motionStalled") }
        var notice = row(76, session: session, kind: Event.sessionRecordsRemovedKind)
        notice.armedSession = session
        let allowance = row(77, session: session, kind: Event.uploadAllowanceReachedKind)
        let copy = row(78, session: session, copyFrom: "iPad")
        let otherSession = row(79, session: UUID().uuidString)
        let namingNone = row(80)
        rows = incidentsOfIt + statusOfIt + [notice, allowance, copy, otherSession, namingNone]
        let pins = EventStore.liveSessionPins(Array(rows.reversed()), liveSession: session)
        XCTAssertEqual(pins, Set((incidentsOfIt.prefix(50) + statusOfIt.prefix(10) + [notice, allowance]).map(\.id)))
        XCTAssertEqual(EventStore.liveSessionPins(Array(rows.reversed()), liveSession: Event.noArmedSession), [],
                       "a row naming none is not pinned")
        XCTAssertEqual(EventStore.liveSessionPins(Array(rows.reversed()), liveSession: nil), [])
    }

    // MARK: - Helpers

    /// A row of this phone's, the `n`th oldest: an incident (a flood's when `flood`, the owner's when `owner`), or a status
    /// entry of `kind`, naming `session`; another device's copy when `copyFrom` names one.
    private func row(_ n: Int, session: String = Event.noArmedSession, kind: String? = nil, flood: Bool = false,
                     owner: Bool = false, synced: Bool = true, copyFrom device: String? = nil) -> Event {
        let at = Date(timeIntervalSince1970: 1_780_000_000 + Double(n))
        var event = Event(startDate: at, endDate: at, triggeredSensors: kind == nil ? [.touch] : [],
                          cloudSyncState: synced ? .synced : .pending, sustainedCount: flood ? 1 : nil,
                          ownerAttributed: owner ? true : nil, stateChange: kind, sourceDevice: device)
        event.armedSession = device == nil ? session : nil
        return event
    }

    @discardableResult
    private func writeLog(oldestFirst rows: [Event]) throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let log = root.appendingPathComponent("events.json")
        try JSONEncoder().encode(Array(rows.reversed())).write(to: log)
        return log
    }

    /// The log an earlier launch left, `oldestFirst`, read by a new store; `live` the session live from then on.
    private func makeStore(oldestFirst rows: [Event], live: String? = nil) throws -> EventStore {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try? FileManager.default.removeItem(at: root)
        try writeLog(oldestFirst: rows)
        let store = EventStore()
        if let live { store.armedSessionForNewEvents = { live } }
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        return store
    }

    private func incidents(_ store: EventStore) -> [Event] {
        store.events.filter { !$0.isStateChange && $0.interrupted != true }
    }

    /// Which of `rows` the log still has.
    private func ids(_ store: EventStore, of rows: [Event]) -> Set<UUID> {
        Set(rows.map(\.id)).intersection(store.events.map(\.id))
    }

    private func makeEngine(store: EventStore, pro: Bool) -> MonitoringEngine {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.enabledSensors = [.touch]
        settings.responseMode = .stealth
        let cloud = CloudExfiltrator()
        cloud.accountIdentityForTesting = { nil }
        return TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud, camera: FakeCamera(),
                                                    entitlements: ProEntitlements(resolvedAs: pro ? .trial : .free),
                                                    timing: EngineCharacterizationTests.fastTiming))
    }

    private struct ArmedRig {
        let engine: MonitoringEngine
        let store: EventStore
        let session: String
    }

    /// An engine armed as the owner arms it, Guided Access off, on a log of `oldestFirst`.
    private func armedRig(pro: Bool, oldestFirst rows: [Event] = []) async throws -> ArmedRig {
        let store = try makeStore(oldestFirst: rows)
        let engine = makeEngine(store: store, pro: pro)
        engine.simulateGuidedAccessForTesting(on: false)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        try await Task.sleep(nanoseconds: 100_000_000)   // the Pro check's answer: the engine hears the limit's removals
        engine.beginArming()
        engine.confirmGuidedAccessAndStartGrace()
        let reached7 = await Item265Rig.waitUntil(timeout: 5) { engine.state == .armed }
        XCTAssertTrue(reached7, "armed")
        let session = try XCTUnwrap(engine.liveArmedSession).uuidString
        return ArmedRig(engine: engine, store: store, session: session)
    }

    private func tripToTheBackground(_ rig: ArmedRig) async {
        rig.engine.handleEnteredBackground()
        rig.engine.handleScenePhase(true)
        try? await Task.sleep(nanoseconds: 2_000_000)
    }

    /// The log's entries of the live session's removed records, once `count` of them are there (the report runs a step
    /// after the removal).
    private func removalEntries(_ rig: ArmedRig, count: Int) async throws -> [Event] {
        let found = await Item265Rig.waitUntil(timeout: 3) {
            rig.store.events.filter { $0.stateChange == Event.sessionRecordsRemovedKind }.count >= count
        }
        XCTAssertTrue(found, "the entry")
        try await Task.sleep(nanoseconds: 100_000_000)   // and no second one after it
        return rig.store.events.filter { $0.stateChange == Event.sessionRecordsRemovedKind }
    }
}
