//
//  Item290OtherDevicesPlacesTests.swift
//  MalinoisTests
//
//  What a full log keeps of this iPhone's other devices, and in which order its own events go (ADR 0133): 100 events of other devices have places
//  beside this iPhone's 500, copies of its own events come back only into places that those leave free, one that has been read counts as one that
//  iCloud has, and the header says so once where unread entries of other devices dropped out. Through a real store at the real limits, and the
//  real reader of iCloud's records. Red at the commit before; the tests named as guards pass on both.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290OtherDevicesPlacesTests: XCTestCase {
    private struct Device { let name: String; let id: UUID? }

    nonisolated private static let thisID = UUID()
    private static let this = Device(name: "iPhone Air", id: thisID)
    private static let iPad = Device(name: "iPad", id: UUID())
    /// Noon of a day long past, so that no test's own "now" stands between its rows.
    private static let day = Date(timeIntervalSince1970: 1_780_000_000)
    private var lastStore: EventStore?

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Places")
        DeviceIdentity.overrideForTesting = Self.thisID
    }

    override func tearDown() {
        DeviceIdentity.overrideForTesting = nil
        DeviceIdentity.cannotBeReadForTesting = false
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Rows

    /// An event, or an entry of `kind`, `n` seconds into that day; `from` a device: the copy of it that iCloud brings.
    private func row(_ n: Int, _ kind: String? = nil, from device: Device? = nil, flood: Bool = false, marked: Bool = false, synced: Bool = true) -> Event {
        let at = Self.day.addingTimeInterval(TimeInterval(n))
        var event = Event(startDate: at, endDate: at, triggeredSensors: kind == nil ? [.touch] : [], cloudSyncState: synced ? .synced : .pending,
                          sustainedCount: flood ? 1 : nil, ownerAttributed: marked ? true : nil, stateChange: kind, sourceDevice: device?.name)
        event.sourceDeviceID = device?.id
        return event
    }

    private func rows(_ range: Range<Int>, _ kind: String? = nil, from device: Device? = nil, flood: Bool = false, synced: Bool = true) -> [Event] {
        range.map { row($0, kind, from: device, flood: flood, synced: synced) }
    }

    /// The log an earlier start left, `oldestFirst`, read by a new store, and `read` by its owner. No restore is owed: what iCloud brings is news.
    private func store(oldestFirst rows: [Event], read: Bool = false) throws -> EventStore {
        lastStore?.drainIOForTesting()   // or its log is written over this one
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(rows.reversed())).write(to: folder.appendingPathComponent("events.json"))
        try JSONEncoder().encode(read ? rows.map(\.id) : []).write(to: folder.appendingPathComponent(EventStore.seenFileName))
        let store = EventStore()
        lastStore = store
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        XCTAssertEqual(store.events.count, rows.count, "read whole - a control")
        return store
    }

    /// Those of `rows` that the log still has, by their places among them.
    private func places(of rows: [Event], in store: EventStore) -> [Int] {
        let there = Set(store.events.map(\.id))
        return rows.indices.filter { there.contains(rows[$0].id) }
    }

    /// Another iPhone or iPad's event as the real reader takes it from its record in iCloud.
    private func read(_ event: Event, sentBy device: Device) throws -> Event {
        DeviceIdentity.overrideForTesting = device.id
        defer { DeviceIdentity.overrideForTesting = Self.thisID }
        let record = CloudExfiltrator.makeMetaRecord(event, deviceName: device.name, thumbnailURL: nil)
        return try XCTUnwrap(CloudExfiltrator.event(from: record), "read - a control")
    }

    // MARK: - 100 places for other devices

    /// The alert came, and the log showed nothing: on a log full of this iPhone's own events another device's went in the step that brought it. It stays,
    /// it counts as new, and no event of this iPhone's went for it.
    func testAnotherDevicesEventStaysOnAFullLog() throws {
        let own = rows(0..<500)
        let store = try store(oldestFirst: own, read: true)
        let theirs = try read(row(1_000), sentBy: Self.iPad)
        XCTAssertEqual(theirs.sourceDeviceID, Self.iPad.id, "a control")
        XCTAssertEqual(store.mergeFromCloud([theirs]), 1)
        XCTAssertEqual(places(of: [theirs], in: store), [0], "it is there")
        XCTAssertEqual(store.newRecordCount, 1, "and new")
        XCTAssertEqual(places(of: own, in: store).count, 500, "and nothing went for it")
        store.drainIOForTesting()
        XCTAssertEqual(places(of: own + [theirs], in: EventStore()).count, 501, "nor at the next start")
    }

    /// 150 copies beside 500 own events: the newest of all, whatever it is, then ordinary ones, the newest first, and sustained activity only where places are
    /// left. The same copies read again change nothing.
    func testWhichHundredStay() throws {
        let own = rows(0..<500)
        let ordinary = rows(1_000..<1_110, from: Self.iPad), floods = rows(2_000..<2_040, from: Self.iPad, flood: true)
        let store = try store(oldestFirst: own)
        store.mergeFromCloud(ordinary + floods)
        XCTAssertEqual(places(of: own, in: store).count, 500)
        XCTAssertEqual(places(of: floods, in: store), [39], "the newest of all, though it is sustained activity")
        XCTAssertEqual(places(of: ordinary, in: store), Array(11..<110), "then the newest 99 ordinary ones")
        let after = store.events
        XCTAssertEqual(store.mergeFromCloud(ordinary + floods), 0, "read again: nothing is written")
        XCTAssertEqual(store.events, after)
    }

    /// The places are kept, and no ceiling: where this iPhone has few events of its own the others may have the rest of the 500 as before.
    func testTheHundredAreNoCeiling() throws {
        var store = try store(oldestFirst: rows(0..<200))
        store.mergeFromCloud(rows(1_000..<1_600, from: Self.iPad))
        XCTAssertEqual(store.events.filter(\.isMirrored).count, 400, "100, and the 300 that this iPhone leaves of the 500")
        XCTAssertEqual(store.events.count, 600)
        store.drainIOForTesting()
        store = try self.store(oldestFirst: [])
        store.mergeFromCloud(rows(0..<700, from: Self.iPad))
        XCTAssertEqual(store.events.count, 600, "an empty log: all that one read brings")
    }

    /// Steady tapping on another device: each capture is there as it comes, the last one stays, and it takes the place of one ordinary event, not of ten.
    func testSustainedActivityTakesOnePlaceOfTheHundred() throws {
        let own = rows(0..<500), ordinary = rows(1_000..<1_100, from: Self.iPad), floods = rows(2_000..<2_010, from: Self.iPad, flood: true)
        let store = try store(oldestFirst: own)
        store.mergeFromCloud(ordinary)
        XCTAssertEqual(places(of: ordinary, in: store).count, 100, "a control")
        for (n, copy) in floods.enumerated() {
            store.mergeFromCloud([copy])
            XCTAssertEqual(places(of: floods, in: store), [n], "there as it comes, alone")
        }
        XCTAssertEqual(places(of: ordinary, in: store).count, 99)
        XCTAssertEqual(places(of: own, in: store).count, 500)
    }

    /// An event that comes weeks late is placed by its time. Below 100 newer ones on a full log it goes at once: a limit, stated. A guard.
    func testAnEventThatComesLateMayGoAtOnce() throws {
        let store = try store(oldestFirst: rows(0..<500))
        store.mergeFromCloud(rows(1_000..<1_100, from: Self.iPad))
        let late = row(-1_000, from: Self.iPad)
        XCTAssertEqual(store.mergeFromCloud([late]), 0)
        XCTAssertEqual(places(of: [late], in: store), [])
    }

    /// Made-up records in the iCloud account, 600 of them and dated later than everything: none of this iPhone's own events goes, whatever they claim to
    /// come from. A guard.
    func testMadeUpCopiesTakeNoneOfThisIPhonesOwn() throws {
        for device in [Self.iPad, Self.this, Device(name: Self.this.name, id: nil)] {
            let own = rows(0..<500, synced: false), entries = rows(500..<600, "motionStalled")
            let store = try store(oldestFirst: own + entries, read: true)
            store.mergeFromCloud(rows(90_000..<90_600, from: device) + rows(91_000..<91_600, "armed", from: device))
            XCTAssertEqual(places(of: own, in: store).count, 500, "\(device)")
            XCTAssertEqual(places(of: entries, in: store).count, 100, "\(device)")
        }
    }

    // MARK: - This iPhone's own events, back from iCloud

    /// A full log, 60 events in it that were marked at disarms and read, and a read of iCloud that brings older events of this iPhone's own, which its
    /// limit had once removed. The 60 are still the originals, with their photos. Red: each copy that came back took one of them, and the next read brought
    /// it back without its photo.
    func testOlderEventsOfItsOwnTakeNoneOfTheOriginals() throws {
        let photos = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("Media", isDirectory: true)
        let originals = (0..<500).map { n -> Event in
            var original = row(10_000 + n, marked: n % 8 == 0 && n < 480)
            if original.ownerAttributed == true { original.mediaFilename = original.id.uuidString + ".jpg" }
            return original
        }
        let marked = originals.filter { $0.ownerAttributed == true }
        XCTAssertEqual(marked.count, 60, "a control")
        let store = try store(oldestFirst: originals, read: true)
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        for original in marked { try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: photos.appendingPathComponent(try XCTUnwrap(original.mediaFilename))) }
        let older = try rows(0..<60).map { try read($0, sentBy: Self.this) }
        store.mergeFromCloud(older)
        store.drainIOForTesting()
        XCTAssertEqual(store.events.filter { !$0.isMirrored }.map(\.id), originals.reversed().map(\.id), "every original")
        XCTAssertEqual(marked.filter { FileManager.default.fileExists(atPath: photos.appendingPathComponent($0.mediaFilename ?? "none").path) }.count, 60)
        XCTAssertEqual(places(of: older, in: store).count, 60, "and what came back has places that no other device needs")
    }

    /// 100 copies of this iPhone's own events, newer than an iPad's: the iPad's stays. Only the 99 newest of them have a place beside it.
    func testCopiesOfItsOwnTakeNoPlaceOfAnotherDevices() throws {
        let store = try store(oldestFirst: rows(0..<500))
        let theirs = row(1_000, from: Self.iPad), own = rows(2_000..<2_100, from: Self.this)
        store.mergeFromCloud([theirs])
        store.mergeFromCloud(own)
        XCTAssertEqual(places(of: [theirs], in: store), [0], "the iPad's")
        XCTAssertEqual(places(of: own, in: store), Array(1..<100), "the oldest of its own copies went")
    }

    /// Its own copies among themselves: the newest have the places, sustained activity last.
    func testWhichOfItsOwnCopiesHaveThePlaces() throws {
        let store = try store(oldestFirst: rows(0..<500))
        let floods = rows(3_000..<3_030, from: Self.this, flood: true), ordinary = rows(1_000..<1_080, from: Self.this)
        store.mergeFromCloud(floods + ordinary)
        XCTAssertEqual(places(of: ordinary, in: store).count, 80)
        XCTAssertEqual(places(of: floods, in: store), Array(10..<30), "in what is left, the newest")
    }

    /// The same with status entries: 100 of its own, 100 older ones of an iPad, and 100 copies of its own between them by age. All of the iPad's stay.
    func testCopiesOfItsOwnEntriesTakeNoPlaceOfAnotherDevices() throws {
        let entries = rows(3_000..<3_100, "motionStalled"), theirs = rows(1_000..<1_100, "disarmed", from: Self.iPad)
        let store = try store(oldestFirst: entries)
        store.mergeFromCloud(theirs)
        let copies = rows(2_000..<2_100, "disarmed", from: Self.this)
        store.mergeFromCloud(copies)
        XCTAssertEqual(places(of: theirs, in: store).count, 100, "the iPad's")
        XCTAssertEqual(places(of: entries, in: store).count, 100, "its own")
        XCTAssertEqual(places(of: copies, in: store), [])
    }

    /// 20 entries of the iPad's leave 80 places. Its 21st takes one back: the oldest copy of its own goes, and nothing of the iPad's.
    func testTheyGiveWayAsAnotherDeviceNeedsThePlaces() throws {
        let store = try store(oldestFirst: rows(3_000..<3_100, "motionStalled"))
        let copies = rows(2_000..<2_100, "disarmed", from: Self.this)
        store.mergeFromCloud(copies)
        XCTAssertEqual(places(of: copies, in: store).count, 100, "a control: nobody else needs them")
        let theirs = rows(1_000..<1_020, "disarmed", from: Self.iPad)
        store.mergeFromCloud(theirs)
        XCTAssertEqual(places(of: copies, in: store), Array(20..<100), "the 80 newest")
        XCTAssertEqual(places(of: theirs, in: store).count, 20)
        let next = row(1_030, "disarmed", from: Self.iPad)
        store.mergeFromCloud([next])
        XCTAssertEqual(places(of: copies, in: store), Array(21..<100))
        XCTAssertEqual(places(of: theirs + [next], in: store).count, 21)
    }

    /// While this iPhone has few entries of its own the copies have their places too, and each new entry of its own takes one of those back.
    func testTheyStandAmongItsOwnEntriesWhileThereIsRoom() throws {
        let store = try store(oldestFirst: rows(3_000..<3_030, "motionStalled"))
        store.mergeFromCloud(rows(1_000..<1_100, "disarmed", from: Self.iPad))
        let copies = rows(2_000..<2_100, "disarmed", from: Self.this)
        store.mergeFromCloud(copies)
        XCTAssertEqual(places(of: copies, in: store), Array(30..<100), "70 beside its own 30")
        store.add(row(4_000, "motionStalled"))
        XCTAssertEqual(places(of: copies, in: store), Array(31..<100))
        XCTAssertEqual(store.events.filter { $0.isStateChange && !$0.isMirrored }.count, 31)
    }

    /// A new install on an account with everything in it: 600 of its own and 100 of an iPad's, of each kind and all in one read. The iPad's are all there.
    func testANewInstallHasTheOtherDevicesWhole() throws {
        let store = try store(oldestFirst: [])
        let theirs = rows(0..<100, from: Self.iPad), entries = rows(0..<100, "disarmed", from: Self.iPad)
        let own = rows(1_000..<1_600, from: Self.this), ownEntries = rows(1_000..<1_600, "disarmed", from: Self.this)
        store.mergeFromCloud(own + theirs + ownEntries + entries)
        XCTAssertEqual(places(of: theirs, in: store).count, 100, "the iPad's events")
        XCTAssertEqual(places(of: entries, in: store).count, 100, "and its entries")
        XCTAssertEqual(places(of: own, in: store), Array(100..<600), "500 events of its own")
        XCTAssertEqual(places(of: ownEntries, in: store), Array(500..<600), "and 100 entries")
    }

    /// Which copy is this iPhone's own is known by the identifier alone: two iPhones can have one name. Without one, on either side, it counts as another
    /// device's.
    func testWhatAnOwnCopyIs() {
        let named = Device(name: Self.this.name, id: UUID()), nameless = Device(name: Self.this.name, id: nil)
        XCTAssertTrue(EventStore.isACopyOfItsOwn(row(0, from: Self.this), thisDevice: Self.thisID))
        XCTAssertTrue(EventStore.isACopyOfItsOwn(row(0, from: Device(name: "My old name", id: Self.thisID)), thisDevice: Self.thisID), "renamed since")
        XCTAssertFalse(EventStore.isACopyOfItsOwn(row(0, from: named), thisDevice: Self.thisID), "another iPhone of that name")
        XCTAssertFalse(EventStore.isACopyOfItsOwn(row(0, from: nameless), thisDevice: Self.thisID), "sent before there were identifiers")
        XCTAssertFalse(EventStore.isACopyOfItsOwn(row(0, from: nameless), thisDevice: nil), "neither has one")
        XCTAssertFalse(EventStore.isACopyOfItsOwn(row(0, from: Self.this), thisDevice: nil), "this iPhone's can't be read")
        XCTAssertFalse(EventStore.isACopyOfItsOwn(row(0), thisDevice: Self.thisID), "no copy at all")
    }

    // MARK: - What has been read

    /// 500 events from the time before iCloud backup, all of them read, and then a night of 60 that iCloud has and nobody has read. All 60 stay. Red: each
    /// new one took the one before it, since iCloud had that.
    func testTheNightsEventsStayBesideOldOnesThatWereRead() throws {
        let old = rows(0..<500, synced: false)
        let store = try store(oldestFirst: old, read: true)
        let night = rows(10_000..<10_060)
        for event in night { store.add(event) }
        XCTAssertEqual(places(of: night, in: store).count, 60)
        XCTAssertEqual(places(of: old, in: store), Array(60..<500), "the oldest went")
    }

    /// What was read and what iCloud has are one group, in which the oldest go first. Red: what was read went last, with what nobody has read.
    func testWhatWasReadAndWhatICloudHasGoByTheirAge() {
        typealias Row = EventStore.EvictionRow
        let waiting = Row(id: UUID()), newest = Row(id: UUID())
        let oldestFirst = [Row(id: UUID(), isSynced: true), Row(id: UUID(), isRead: true), waiting, Row(id: UUID(), isSynced: true), Row(id: UUID(), isRead: true), newest]
        XCTAssertEqual(EventStore.countEvictionOrder(events: oldestFirst.reversed(), incidentCap: 1, auditCap: 100), [0, 1, 3, 4, 2].map { oldestFirst[$0].id })
    }

    /// What nobody has read and iCloud has not goes last, as before. A guard.
    func testWhatNobodyHasReadAndICloudHasNotGoesLast() throws {
        let waiting = rows(0..<250, synced: false), sent = rows(1_000..<1_250)
        let store = try store(oldestFirst: waiting + sent)
        for event in rows(2_000..<2_010) { store.add(event) }
        XCTAssertEqual(places(of: waiting, in: store).count, 250)
        XCTAssertEqual(places(of: sent, in: store), Array(10..<250))
    }

    /// Past its armed session's 1 GB allowance a photo is on this iPhone alone, and goes with those that wait for iCloud. Read, it still outlasts what was read and is in
    /// iCloud too, though it is the oldest.
    func testAPhotoPastTheAllowanceOutlastsWhatICloudHas() throws {
        for read in [false, true] {
            var onlyHere = row(0)
            (onlyHere.filesStayOnThisPhone, onlyHere.mediaFilename) = (true, "only-here.jpg")
            let sent = rows(1..<500)
            let store = try store(oldestFirst: [onlyHere] + sent, read: read)
            store.add(row(2_000))
            XCTAssertEqual(places(of: [onlyHere], in: store), [0], "read: \(read)")
            XCTAssertEqual(places(of: sent, in: store).count, 498, "read: \(read)")
            store.drainIOForTesting()
        }
    }

    /// The photos of this iPhone's own long handling are thinned out by what iCloud has alone: that one was read makes it go no sooner. A guard.
    func testReadingChangesNothingInALongHandling() {
        typealias Row = EventStore.EvictionRow
        let photos = (0..<9).map { Row(id: UUID(), at: Self.day.addingTimeInterval(TimeInterval($0) * 20), isFlood: true, isSynced: $0 == 4, isRead: $0 != 4) }
        XCTAssertEqual(EventStore.countEvictionOrder(events: photos.reversed(), incidentCap: 8, auditCap: 0), [photos[4].id])
    }

    // MARK: - The whole rule, on made-up logs

    /// The order as 1.17 had it, but for the events marked at a disarm, which counted apart: the copies first, sustained activity before the others.
    private static func orderOf117(_ rows: [EventStore.EvictionRow], cap: Int) -> Set<UUID> {
        var gone = Set<UUID>()
        let newestOwn = rows.first { !$0.isMirrored }?.id
        for matches: (EventStore.EvictionRow) -> Bool in [{ $0.isMirrored && $0.isFlood }, { $0.isMirrored }, { $0.isFlood }, { $0.isSynced }, { _ in true }] {
            for row in rows.reversed() where rows.count - gone.count > cap && row.id != newestOwn && !gone.contains(row.id) && matches(row) { gone.insert(row.id) }
        }
        return gone
    }

    /// 2,000 made-up logs, by a fixed rule so that each run has the same: of other devices' events nothing is kept less than 1.17 kept, and never fewer than
    /// 10 of them, or all; which of this iPhone's own stay does not depend on any copy; and asked again of what is left, the rule takes nothing more. In
    /// small numbers: 10 places beside 50, and 10 beside 10 entries.
    func testMadeUpLogsLoseNothingToTheRule() {
        typealias Row = EventStore.EvictionRow
        var state: UInt64 = 290
        func next(_ limit: Int) -> Int {   // a fixed sequence (SplitMix64)
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(limit))
        }
        func gone(_ rows: [Row]) -> Set<UUID> {
            Set(EventStore.countEvictionOrder(events: rows, incidentCap: 50, auditCap: 10, mirroredIncidentCap: 10, mirroredAuditCap: 10))
        }
        for log in 0..<2_000 {
            let copies = next(100), itsOwn = next(2) == 0 ? copies / 3 : 0, read = next(3) == 0
            let rows = (0..<next(160)).map { n -> Row in
                let kind = next(100)
                return Row(id: UUID(), at: Self.day.addingTimeInterval(TimeInterval(-n * 20)), isFlood: next(4) == 0, isSynced: next(2) == 0, isAudit: next(4) == 0,
                           isMirrored: kind < copies, isOwnCopy: kind < itsOwn, isRead: read && next(2) == 0)
            }
            let lost = gone(rows), left = rows.filter { !lost.contains($0.id) }
            let own = rows.filter { !$0.isMirrored }
            XCTAssertEqual(lost.intersection(own.map(\.id)), gone(own), "log \(log): this iPhone's own don't depend on copies")
            XCTAssertEqual(gone(left), [], "log \(log): asked again")
            XCTAssertFalse(EventStore.isOverABudget(left, incidentCap: 50, auditCap: 10, mirroredIncidentCap: 10, mirroredAuditCap: 10), "log \(log)")
            for entries in [false, true] {
                let others = rows.filter { $0.isMirrored && !$0.isOwnCopy && $0.isAudit == entries }
                XCTAssertGreaterThanOrEqual(others.filter { !lost.contains($0.id) }.count, min(10, others.count), "log \(log), entries: \(entries)")
            }
            guard !read, !rows.contains(where: \.isOwnCopy) else { continue }
            let events = rows.filter { !$0.isAudit && !($0.isFlood && !$0.isMirrored) }   // its own long handlings are thinned out, no matter of copies
            XCTAssertTrue(gone(events).isSubset(of: Self.orderOf117(events, cap: 50)), "log \(log): nothing less than 1.17 kept")
        }
    }

    /// A full log, its 100 places in use, is not over its limit: it would otherwise be looked at again after every upload, for good. One more of any kind is.
    func testAFullLogIsNotOverItsLimit() {
        typealias Row = EventStore.EvictionRow
        func some(_ count: Int, entries: Bool = false, copies: Bool = false, own: Bool = false) -> [Row] {
            (0..<count).map { _ in Row(id: UUID(), isAudit: entries, isMirrored: copies, isOwnCopy: own) }
        }
        let full = some(500) + some(60, copies: true) + some(40, copies: true, own: true)
            + some(100, entries: true) + some(30, entries: true, copies: true) + some(70, entries: true, copies: true, own: true)
        XCTAssertFalse(EventStore.isOverABudget(full))
        XCTAssertEqual(EventStore.countEvictionOrder(events: full, incidentCap: 500, auditCap: 100), [], "a control")
        for one in [some(1), some(1, copies: true), some(1, entries: true), some(1, entries: true, copies: true), some(1, entries: true, copies: true, own: true)] {
            XCTAssertTrue(EventStore.isOverABudget(one + full))
        }
    }

    // MARK: - What the header says of it

    private func visit(_ store: EventStore) -> [Bool] {
        store.markAllSeen(opening: true)
        defer { store.markAllSeen() }
        return [store.openings.visit?.unreadDropped == true, store.openings.visit?.unreadCopiesDropped == true]
    }

    /// An event of the iPad's that stood in the log, unread, and that the limit took: the next visit says so, across a start too, until the header has said
    /// it. What this iPhone's own row says stays as it is. Red: no word of it.
    func testAnUnreadEntryOfAnotherDeviceThatDropsOutIsToldOf() throws {
        var store = try store(oldestFirst: rows(0..<500), read: true)
        store.mergeFromCloud(rows(1_000..<1_100, from: Self.iPad))
        store.mergeFromCloud([row(2_000, from: Self.iPad)])   // one more than there are places
        store.drainIOForTesting()
        store = EventStore()
        XCTAssertFalse(store.openings.anUnreadEntryIsGone, "none of this iPhone's own, which is what Home goes by")
        XCTAssertEqual(visit(store), [false, true])
        XCTAssertEqual(visit(store), [false, true], "a visit that was cut short before it was shown does not end it")
        store.openings.theDropWasShown()
        XCTAssertEqual(visit(store), [false, false])
        store.drainIOForTesting()
        XCTAssertEqual(visit(EventStore()), [false, false], "nor after another start")
        store.mergeFromCloud([row(2_010, from: Self.iPad)])
        XCTAssertEqual(visit(store), [false, false], "one that was read is no news")
    }

    /// `event` as iCloud brings it a second time, something having joined it: a tripwire, or wrong PINs up to `tries`.
    private func later(_ event: Event, _ sensors: [SensorType] = [], tries: Int? = nil) -> Event {
        var now = Event(id: event.id, startDate: event.startDate, endDate: event.endDate, triggeredSensors: event.triggeredSensors + sensors, cloudSyncState: .synced,
                        sustainedCount: event.sustainedCount, sourceDevice: event.sourceDevice)
        now.sourceDeviceID = event.sourceDeviceID
        now.wrongPINCount = tries
        now.cloudRevision = (event.cloudRevision ?? 0) + 1
        return now
    }

    /// The owner has read the iPad's event. One read of iCloud brings its first wrong PIN together with a hundred newer events, and the limit takes it in that same step.
    /// It was news again, so the header says that something unread is gone. Red: judged by the old list of what was read, and not a word. With sustained activity
    /// one newer event is enough. A second wrong PIN is no news, and stays quiet.
    func testAReadEventThatIsNewsAndDropsOutInOneReadIsToldOf() throws {
        let theirs = row(600, from: Self.iPad), newer = rows(1_000..<1_100, from: Self.iPad)
        var store = try store(oldestFirst: rows(0..<500) + [theirs], read: true)
        store.mergeFromCloud([later(theirs, tries: 1)] + newer)
        XCTAssertEqual(places(of: [theirs], in: store), [], "it is gone - a control")
        XCTAssertEqual(visit(store), [false, true], "its first wrong PIN")

        let ordinary = rows(1_000..<1_099, from: Self.iPad), flood = row(2_000, from: Self.iPad, flood: true)
        store = try self.store(oldestFirst: rows(0..<500) + ordinary + [flood], read: true)
        store.mergeFromCloud([later(flood, [.motion]), row(3_000, from: Self.iPad)])
        XCTAssertEqual(places(of: [flood], in: store), [], "it is gone - a control")
        XCTAssertEqual(visit(store), [false, true], "a tripwire more, in sustained activity")

        var tried = theirs
        tried.wrongPINCount = 1
        store = try self.store(oldestFirst: rows(0..<500) + [tried], read: true)
        store.mergeFromCloud([later(tried, tries: 2)] + newer)
        XCTAssertEqual(places(of: [tried], in: store), [], "it is gone - a control")
        XCTAssertEqual(visit(store), [false, false], "from one to two")
    }

    /// The same of its status entries.
    func testAnUnreadStatusEntryOfAnotherDeviceThatDropsOutIsToldOf() throws {
        let store = try store(oldestFirst: [])
        store.mergeFromCloud(rows(0..<100, "disarmed", from: Self.iPad))
        store.mergeFromCloud([row(200, "disarmed", from: Self.iPad)])
        XCTAssertEqual(visit(store), [false, true])
    }

    /// What a read of iCloud brings and the limit takes in the same step never stood in the log: an opening of the Event Log reads up to 600, so the row would
    /// stand there at each visit. Nor is a copy of its own ever told of. Red, the second half: no row at all.
    func testWhatComesAndGoesInOneReadIsNotToldOf() throws {
        let store = try store(oldestFirst: rows(0..<500), read: true)
        let brought = rows(1_000..<1_600, from: Self.iPad) + rows(1_000..<1_600, "disarmed", from: Self.iPad)
        store.mergeFromCloud(brought)
        XCTAssertEqual(store.events.filter(\.isMirrored).count, 200, "a control")
        XCTAssertEqual(visit(store), [false, false])
        store.mergeFromCloud(brought)
        XCTAssertEqual(visit(store), [false, false], "the next visit's read")

        let own = try self.store(oldestFirst: rows(0..<500), read: true)
        own.mergeFromCloud(rows(1_000..<1_100, from: Self.this) + rows(1_000..<1_200, "disarmed", from: Self.this))
        own.mergeFromCloud(rows(2_000..<2_100, from: Self.iPad) + rows(2_000..<2_100, "disarmed", from: Self.iPad))
        XCTAssertEqual(own.events.filter { EventStore.isACopyOfItsOwn($0, thisDevice: Self.thisID) && !$0.isStateChange }.count, 0, "a control: its own copies went")
        XCTAssertEqual(visit(own), [false, false])
        own.mergeFromCloud([row(3_000, from: Self.iPad), row(3_000, "disarmed", from: Self.iPad)])
        XCTAssertEqual(visit(own), [false, false], "read before they went")
        own.mergeFromCloud(rows(4_000..<4_100, from: Self.iPad))
        own.mergeFromCloud([row(5_000, from: Self.iPad)])
        XCTAssertEqual(visit(own), [false, true], "an unread one that stood there")
    }

    /// The same where an event of this iPhone's own is being uploaded as the read comes: its place is not given to a copy for as long as that lasts, or the end of the
    /// upload would take it and tell of it. An unread one that had stood in the log is told of all the same.
    func testWhatComesDuringAnUploadIsNotToldOf() throws {
        let own = rows(0..<500), store = try store(oldestFirst: own, read: true)
        store.beginUpload(own[0].id)
        store.mergeFromCloud(rows(1_000..<1_105, from: Self.iPad))
        XCTAssertEqual(store.events.filter(\.isMirrored).count, 100, "none more than there are places")
        store.endUpload(own[0].id)
        XCTAssertEqual(places(of: own, in: store).count, 500, "and none of its own went")
        XCTAssertEqual(visit(store), [false, false])
        store.mergeFromCloud(rows(2_000..<2_100, from: Self.iPad))
        store.beginUpload(own[0].id)
        store.mergeFromCloud([row(3_000, from: Self.iPad)])
        store.endUpload(own[0].id)
        XCTAssertEqual(visit(store), [false, true])
    }

    /// And where Malinois is started before the log can be read, by an alert on a locked iPhone: what two reads bring until the unlock never stood in the log. What the
    /// log had, unread, and gives up at the unlock is told of.
    func testWhatComesBeforeTheUnlockIsNotToldOf() throws {
        for hadUnread in [false, true] {
            let its = rows(-200..<(-100), from: Self.iPad)
            try store(oldestFirst: (hadUnread ? its : []) + rows(0..<500)).drainIOForTesting()
            let log = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.json"), lock = LockState()
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)
            let sealed = EventStore(protectedDataAvailable: { lock.unlocked })
            XCTAssertTrue(sealed.isWaitingForUnlock, "a control")
            sealed.mergeFromCloud(rows(1_000..<1_700, from: Self.iPad))
            sealed.mergeFromCloud(rows(2_000..<2_050, from: Self.iPad))
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
            lock.unlocked = true
            NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
            XCTAssertTrue(Item290ArmedRig.pump(until: { sealed.acceptsWrites }, timeout: 3), "read at the unlock")
            XCTAssertEqual(sealed.events.filter(\.isMirrored).count, 100, "a control: the others went")
            XCTAssertEqual(visit(sealed), [false, hadUnread], "had unread ones: \(hadUnread)")
            sealed.drainIOForTesting()
        }
    }

    /// The iPad's oldest event stood in the log and was read, in a place beyond the hundred. While the log waits for the unlock its first wrong PIN comes, and this iPhone
    /// made one more event of its own, whose line alone was saved. At the unlock the iPad's event has no place any more, and it was news. Red: it counted as brought in just
    /// then, and the header said nothing. A copy that nothing joined stays quiet.
    func testNewsThatComesBeforeTheUnlockAndDropsOutThereIsToldOf() throws {
        for isNews in [true, false] {
            let theirs = row(-1_000, from: Self.iPad), lock = LockState()
            try store(oldestFirst: [theirs] + rows(-200..<(-100), from: Self.iPad) + rows(0..<499), read: true).drainIOForTesting()
            let folder = try XCTUnwrap(EventStore.rootOverrideForTesting), log = folder.appendingPathComponent("events.json")
            try XCTUnwrap(EventStore.journalLine(for: row(5_000))).write(to: folder.appendingPathComponent("events.journal"))
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)
            let sealed = EventStore(protectedDataAvailable: { lock.unlocked })
            XCTAssertTrue(sealed.isWaitingForUnlock, "a control")
            sealed.mergeFromCloud([later(theirs, tries: isNews ? 1 : nil)])
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
            lock.unlocked = true
            NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
            XCTAssertTrue(Item290ArmedRig.pump(until: { sealed.acceptsWrites }, timeout: 3), "read at the unlock")
            XCTAssertEqual(places(of: [theirs], in: sealed), [], "it is gone - a control")
            XCTAssertEqual(sealed.events.count, 600, "a control")
            XCTAssertEqual(visit(sealed)[1], isNews, "news: \(isNews)")
            sealed.drainIOForTesting()
        }
    }

    /// The Keychain can't give this iPhone's identifier, by which it knows its own copies. If it gave it before, they go on being known: they give way to another
    /// device's, and nothing is told of them. If it never did, one of its own that goes is not told of as another device's either. Red: the iPad's event went, and
    /// the header said that unread entries from other devices had dropped out.
    func testWithNoIdentifierItsOwnCopiesAreNotAnotherDevices() throws {
        let store = try store(oldestFirst: rows(0..<500), read: true)
        let theirs = row(1_000, from: Self.iPad), own = rows(2_000..<2_099, from: Self.this)
        store.mergeFromCloud([theirs] + own)
        XCTAssertEqual(store.events.filter(\.isMirrored).count, 100, "every place is taken - a control")
        DeviceIdentity.cannotBeReadForTesting = true
        let newer = row(3_000, from: Self.iPad)
        store.mergeFromCloud([newer])
        XCTAssertEqual(places(of: [theirs, newer], in: store), [0, 1], "both of the iPad's")
        XCTAssertEqual(places(of: own, in: store), Array(1..<99), "the oldest of its own copies went")
        XCTAssertEqual(visit(store), [false, false], "which is told of nobody's")

        DeviceIdentity.cannotBeReadForTesting = false
        var other = try self.store(oldestFirst: rows(0..<500), read: true)
        other.mergeFromCloud(rows(1_000..<1_100, from: Self.this))
        other.drainIOForTesting()
        DeviceIdentity.cannotBeReadForTesting = true
        other = EventStore()
        other.mergeFromCloud([newer])
        XCTAssertEqual(places(of: [newer], in: other), [0])
        XCTAssertEqual(other.events.filter(\.isMirrored).count, 100, "one of its own went - a control")
        XCTAssertEqual(visit(other), [false, false], "not known whose")
        other.drainIOForTesting()
    }

    /// Home's list of armed devices goes by the name where the Keychain gives no identifier, and an own "armed" from under an earlier name then looks like another
    /// device's. The limit knows this iPhone's identifier from before: that copy keeps no place, and costs none of this iPhone's own entries theirs. A real second phone's
    /// "armed" stays. Red: the oldest of its own entries went for it.
    func testWithNoIdentifierAnOldArmOfItsOwnCostsNoOriginal() throws {
        let second = Device(name: "iPhone 13", id: UUID()), own = rows(0..<100, "pinChanged")
        let arm = row(150, "armed", from: second), theirs = rows(200..<299, "disarmed", from: Self.iPad)
        let store = try store(oldestFirst: own + [arm] + theirs, read: true)
        store.mergeFromCloud([row(5_000, from: Self.iPad)])   // the identifier is read, and remembered
        XCTAssertEqual(places(of: own + [arm] + theirs, in: store).count, 200, "both groups are full - a control")
        DeviceIdentity.cannotBeReadForTesting = true
        let old = row(300, "armed", from: Device(name: "Its earlier name", id: Self.thisID))
        store.mergeFromCloud([old])
        XCTAssertEqual(places(of: own, in: store).count, 100, "all of its own")
        XCTAssertEqual(places(of: [arm], in: store), [0], "the second phone's")
        XCTAssertEqual(places(of: [old], in: store), [])
    }

    /// One that drops out while the log is open belongs to the next visit's row, though the header comes on screen again, as it does when somebody scrolls down
    /// and back.
    func testOneThatDropsOutWhileTheLogIsOpenIsToldAtTheNextVisit() throws {
        let store = try store(oldestFirst: rows(0..<500), read: true)
        store.mergeFromCloud(rows(1_000..<1_100, from: Self.iPad))
        store.mergeFromCloud([row(2_000, from: Self.iPad)])
        store.markAllSeen(opening: true)
        store.openings.theDropWasShown()
        store.mergeFromCloud(rows(3_000..<3_100, from: Self.iPad))
        store.mergeFromCloud([row(4_000, from: Self.iPad)])
        store.openings.theDropWasShown()   // the header, back on screen
        store.markAllSeen()
        XCTAssertEqual(visit(store), [false, true])
    }

    /// How a visit of the log can end, and whether somebody read it.
    private static let ends: [(way: EventStore.LogClosing, isRead: Bool)] = [(.byItself(untouched: true), false), (.byItself(untouched: false), true), (.byHand, true),
                                                                             (.withMalinois, true)]

    /// Both groups full, and nobody has read any of it: a hundred entries of this iPhone's own and a hundred of the iPad's.
    private func fullAndUnread() throws -> EventStore { try store(oldestFirst: rows(0..<100, "pinChanged") + rows(200..<300, "disarmed", from: Self.iPad)) }

    /// One more of each, for which the limit takes the oldest of each.
    private func oneMoreOfEach(_ store: EventStore, _ n: Int) {
        store.add(row(n, "pinChanged"))
        store.mergeFromCloud([row(n + 1, "disarmed", from: Self.iPad)])
    }

    /// Entries that nobody had read dropped out, and the header says so in a visit that nobody touches: Home still knows that something is missing, and the next
    /// visit's header says it, after a restart too. In a visit that somebody read it is said once, as before (astra-118R-1). Red: the header's appearance alone took
    /// both marks away, and Home could call the night a quiet one.
    func testWhatTheHeaderSaidIsOwedAgainWhereNobodyReadTheVisit() throws {
        for (way, isRead) in Self.ends {
            let store = try fullAndUnread()
            oneMoreOfEach(store, 1_000)
            XCTAssertEqual(store.stateForHome, .lacksSome, "a control")
            store.markAllSeen(opening: true)
            store.openings.theDropWasShown()
            XCTAssertEqual(store.stateForHome, .whole, "a control: said")
            store.theLogCloses(way)
            XCTAssertEqual(store.stateForHome, isRead ? .whole : .lacksSome, "\(way)")
            store.drainIOForTesting()
            XCTAssertEqual(visit(EventStore()), [!isRead, !isRead], "\(way), after a restart")
        }
    }

    /// The opening reads entries, and the limit takes them during the visit. Where nobody read the visit, an unread entry of each kind is gone, and the next header
    /// says so; where somebody did, none is (astra-118R-2). Red: they had gone as read.
    func testWhatTheLimitTookInAVisitThatNobodyReadIsToldOf() throws {
        for (way, isRead) in Self.ends {
            let store = try fullAndUnread()
            store.markAllSeen(opening: true)
            oneMoreOfEach(store, 1_000)
            XCTAssertEqual(store.events.count, 200, "a control: one of each went")
            XCTAssertFalse(store.openings.anUnreadEntryIsGone, "a control: read, for as long as the log is open")
            store.theLogCloses(way)
            XCTAssertEqual(store.stateForHome, isRead ? .whole : .lacksSome, "\(way)")
            store.drainIOForTesting()
            XCTAssertEqual(visit(EventStore()), [!isRead, !isRead], "\(way), after a restart")
        }
    }

    /// The same of what the finger on Back had read, should the limit take it before the log has closed. What an earlier finger read is read. Red: it had gone as read.
    func testWhatTheFingerOnBackReadAndTheLimitTookIsToldOf() throws {
        for fingersBefore in [0, 1] {
            let store = try store(oldestFirst: rows(200..<300, "disarmed", from: Self.iPad), read: true), came = row(1_000, "disarmed", from: Self.iPad)
            store.markAllSeen(opening: true)
            store.mergeFromCloud([came])
            for _ in 0...fingersBefore { store.markSeenByATouch() }
            store.mergeFromCloud(rows(2_000..<2_100, "disarmed", from: Self.iPad))
            XCTAssertEqual(places(of: [came], in: store), [], "a control: it went")
            store.theLogCloses(.byHand)
            XCTAssertEqual(visit(store), [false, fingersBefore == 0], "fingers on the list before: \(fingersBefore)")
        }
    }

    /// The words, once each kind and once both. This iPhone's own row stands where both went.
    func testTheRowSaysWhoseEntriesDroppedOut() {
        let log = [row(0)]
        func dropped(own: Bool, copies: Bool) -> EventLogHeader.Row? {
            let visit = LogOpenings.Visit(last: .notKnown, unseen: [], unreadDropped: own, unreadCopiesDropped: copies)
            return EventLogHeader.Words(visit: visit, events: log, seen: [], iCloud: .finished)?.dropped
        }
        XCTAssertNil(dropped(own: false, copies: false))
        XCTAssertEqual(dropped(own: true, copies: false)?.value, "Unread entries dropped out")
        XCTAssertEqual(dropped(own: false, copies: true)?.label, "Log full")
        XCTAssertEqual(dropped(own: false, copies: true)?.value, "Unread entries from other devices dropped out")
        XCTAssertEqual(dropped(own: false, copies: true)?.warns, true)
        XCTAssertEqual(dropped(own: true, copies: true)?.value, "Unread entries dropped out")
    }

    /// The empty file that keeps it is no evidence of an earlier install: with it alone in the folder Malinois sets a first PIN as on any new iPhone.
    func testItsMarkIsNoEvidenceOfAnEarlierInstall() throws {
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        LogOpenings(folder: { folder }, options: []).anUnreadCopyDroppedOut()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [LogOpenings.droppedCopiesFileName], "a control")
        XCTAssertFalse(KeychainService.hasPriorLocalEvidence(in: folder))
    }
}
