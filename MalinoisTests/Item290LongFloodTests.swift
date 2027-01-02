//
//  Item290LongFloodTests.swift
//  MalinoisTests
//
//  BACKLOG 290: a long handling, two small cures ruled for 1.17. On a full log its photos are thinned out over its whole time, where the oldest went
//  first and a visit in the middle of the night was gone by the morning. And its count goes to iCloud at most every 20 seconds while it lasts,
//  and at its end, where it went with every tenth trip, once a second in an unbroken noise. Each is red at its commit.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290LongFloodTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Flood")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - A full log

    private static let night = Date(timeIntervalSince1970: 1_800_000_000)

    /// The photo that a flood takes every 20 seconds, `n` of them after its beginning.
    private func photo(_ n: Int, of start: Date = night) -> Event {
        let at = start.addingTimeInterval(TimeInterval(n) * 20)
        return Event(startDate: at, endDate: at, triggeredSensors: [.audio], cloudSyncState: .synced, sustainedCount: 1)
    }

    private func incident(_ at: Date) -> Event { Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .synced) }

    /// The log an earlier start left, `oldestFirst`, read by a new store.
    private func store(oldestFirst rows: [Event]) throws -> EventStore {
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(rows.reversed())).write(to: folder.appendingPathComponent("events.json"))
        let store = EventStore()
        XCTAssertEqual(store.events.count, rows.count, "read whole - a control")
        return store
    }

    /// Four hours of noise on a log with 200 older incidents, and in the middle of it somebody for two minutes: six photos show them. The log is full after 300 of
    /// the noise's 720. In the morning at least one of the six is there, and the noise's first photo and its last. Nothing else has gone. Red: none of the six.
    func testAVisitInTheMiddleOfALongNoiseIsStillThereInTheMorning() throws {
        let older = (0..<200).map { incident(Self.night.addingTimeInterval(TimeInterval($0 - 1_000))) }
        let photos = (0..<720).map { photo($0) }
        let store = try store(oldestFirst: older + photos.prefix(300))
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "a full log - a control")
        for photo in photos.dropFirst(300) { store.add(photo) }
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "full, and no more - a control")
        let kept = Set(store.events.map(\.id))
        XCTAssertGreaterThanOrEqual(photos[200..<206].filter { kept.contains($0.id) }.count, 1, "of the visit")
        XCTAssertTrue(kept.contains(photos[0].id), "its first photo")
        XCTAssertTrue(kept.contains(photos[719].id), "its last")
        XCTAssertEqual(older.filter { kept.contains($0.id) }.count, 200, "and every other incident")
        let left = photos.indices.filter { kept.contains(photos[$0].id) }
        let gaps = zip(left, left.dropFirst()).map { $1 - $0 }
        XCTAssertLessThanOrEqual(gaps.max() ?? 0, 4, "spread over the whole night: no more than 80 seconds without one")
    }

    /// The same where the log is trimmed at once, at a start of Malinois, before any new record.
    func testAStartThinsThemOutTheSameWay() throws {
        let photos = (0..<700).map { photo($0) }
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(photos.reversed())).write(to: folder.appendingPathComponent("events.json"))
        let store = EventStore()
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "trimmed by the start itself")
        let kept = Set(store.events.map(\.id))
        XCTAssertGreaterThanOrEqual(photos[20..<26].filter { kept.contains($0.id) }.count, 1, "of a visit in its first minutes")
        XCTAssertTrue(kept.contains(photos[0].id), "its first photo")
        XCTAssertTrue(kept.contains(photos[699].id), "its last")
    }

    /// Rows, oldest first, each at so many seconds, with IDs that rise with their places: of several alike the older goes, so that a test can say which. `records`: a
    /// handling's own; `sessions`: where another armed session begins.
    private func rows(_ times: [TimeInterval], records: Set<Int> = [], sessions: Set<Int> = []) throws -> [EventStore.EvictionRow] {
        var session = 0
        return try times.enumerated().map { place, time in
            if sessions.contains(place) { session += 1 }
            let id = try XCTUnwrap(UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", place)))
            return EventStore.EvictionRow(id: id, at: Self.night.addingTimeInterval(time), isFlood: true, isAFloodsRecord: records.contains(place), session: "\(session)")
        }
    }

    /// The rule by itself, `held` being those that may not go: the places of those that go, in their order.
    private func thinned(_ rows: [EventStore.EvictionRow], by count: Int, held: Set<Int> = []) -> [Int] {
        let may = Set(rows.indices.filter { !held.contains($0) }.map { rows[$0].id })
        return EventStore.thinned(rows.reversed(), by: count) { may.contains($0.id) }.compactMap { id in rows.firstIndex { $0.id == id } }
    }

    /// The one with the closest neighbours goes, and never the first nor the last.
    func testTheOneWithTheClosestNeighboursGoes() throws {
        XCTAssertEqual(thinned(try rows([0, 20, 40, 60, 80]), by: 1), [1], "all alike: the lowest ID")
        XCTAssertEqual(thinned(try rows([0, 20, 40, 60, 80]), by: 2), [1, 3], "then not the one beside the gap")
        XCTAssertEqual(thinned(try rows([0, 60, 70, 80, 200]), by: 1), [2])
        XCTAssertEqual(thinned(try rows([0, 20, 40]), by: 3), [1], "the ends stay")
        XCTAssertEqual(thinned(try rows([0, 20, 40, 60]), by: 9), [1, 2], "never more than there are")
        XCTAssertEqual(thinned([], by: 1), [])
        XCTAssertEqual(thinned(try rows([0, 20, 40, 60, 80]), by: 0), [])
    }

    /// Two handlings in one log, a minute between them, and two in two armed sessions: each keeps its first and its last, and no photo of the one is a
    /// neighbour of the other's.
    func testEachHandlingKeepsItsEnds() throws {
        let times = (0..<10).map { TimeInterval($0) * 20 } + (0..<10).map { 240 + TimeInterval($0) * 20 }
        for two in [try rows(times, records: [0, 10]), try rows(times, sessions: [10])] {
            let gone = thinned(two, by: 99)
            XCTAssertEqual(Set(gone), Set(1..<9).union(11..<19), "all between the ends")
            XCTAssertEqual(Set(thinned(two, by: 8)).intersection(0..<10).count, 4, "and evenly from both")
        }
    }

    /// Photos of alike distance go by chance, so that what is left covers the whole of it alike, at any time of the night. Taken always from the earliest on, the
    /// evening had half as many as the morning.
    func testWhatIsLeftIsSpreadEvenly() {
        var left: [EventStore.EvictionRow] = []   // newest first
        for n in 0..<720 {
            left.insert(EventStore.EvictionRow(id: UUID(), at: Self.night.addingTimeInterval(TimeInterval(n) * 20), isFlood: true), at: 0)
            guard left.count > 450 else { continue }
            let gone = EventStore.countEvictionOrder(events: left, incidentCap: 450, auditCap: 0)
            left.removeAll { gone.contains($0.id) }
        }
        let quarters = (0..<4).map { quarter in
            left.filter { row in row.at.map { Int($0.timeIntervalSince(Self.night) / 3_600) == quarter } ?? false }.count
        }
        XCTAssertEqual(quarters.reduce(0, +), 450, "a control")
        XCTAssertGreaterThan(quarters.min() ?? 0, 90, "of about 112 in each hour: \(quarters)")
    }

    /// Those that may not go stay, and count as neighbours.
    func testOneThatMayNotGoIsANeighbour() throws {
        XCTAssertEqual(thinned(try rows([0, 20, 40, 60, 80]), by: 2, held: [1]), [2, 3])
        XCTAssertEqual(thinned(try rows([0, 20, 40]), by: 3, held: [0, 1, 2]), [])
    }

    /// Equal times, and a clock that was set back between two: the order in the log decides who is whose neighbour, and nothing is taken for close that is not.
    func testEqualTimesAndAClockSetBack() throws {
        XCTAssertEqual(thinned(try rows([0, 20, 20, 20, 40]), by: 1), [2], "between two at the same time as itself")
        XCTAssertEqual(thinned(try rows([7_200, 7_220, 7_240, 0, 20, 40]), by: 1), [1], "not one at the jump, which looks two hours apart")
        XCTAssertEqual(Set(thinned(try rows([7_200, 7_220, 7_240, 0, 20, 40]), by: 2)), [1, 4])
    }

    /// The ends go only once no photo between any may, a handling's own record with its count among them; the oldest first, as before.
    func testTheEndsGoLast() throws {
        let two = try rows([0, 20, 40, 60, 80, 100], records: [0, 3])
        func gone(cap: Int) -> [Int] {
            EventStore.countEvictionOrder(events: two.reversed(), incidentCap: cap, auditCap: 0).compactMap { id in two.firstIndex { $0.id == id } }
        }
        XCTAssertEqual(gone(cap: 4), [1, 4])
        XCTAssertEqual(gone(cap: 2), [1, 4, 0, 2])
        XCTAssertEqual(gone(cap: 0), [1, 4, 0, 2, 3], "the newest of this phone's own stays")
    }

    /// A full log, and in it the record of a flood that goes on, the only one of a flood, at whatever count: the cable's own record takes the oldest incident's
    /// place and not the flood's, and what is counted after that is in the log, for the next start too. Once the flood is over its record goes before the
    /// others, as ever. Red: it went at once, and the rest was nowhere.
    func testTheRecordOfAFloodThatGoesOnStays() throws {
        for count in [1, 12] {
            try? FileManager.default.removeItem(at: XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder"))
            var record = attempt(0, count: count, photo: "flood.jpg")
            let older = others(beside: [record])
            let store = try store(oldestFirst: older + [record])
            let phone = Item290ArmedRig.phone(store: store)
            phone.engine.tripResponder.sustainedEvent = record
            store.add(incident(Self.night.addingTimeInterval(30)))
            XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "one went - a control")
            XCTAssertFalse(store.events.contains { $0.id == older[0].id }, "the oldest, at a count of \(count)")
            record.sustainedCount = count + 5
            store.update(record)
            store.drainIOForTesting()
            XCTAssertEqual(EventStore().events.first { $0.id == record.id }?.sustainedCount, count + 5, "it counts on")
            phone.engine.tripResponder.sustainedEvent = nil
            store.add(incident(Self.night.addingTimeInterval(60)))
            XCTAssertFalse(store.events.contains { $0.id == record.id }, "over: before the other incidents, at a count of \(count)")
            store.drainIOForTesting()   // or this log is written over the next one's
        }
    }

    /// The limit leaves a record alone only while its own photo is being taken: none is kept for good, however that ends.
    func testNoRecordIsKeptOnceItsPhotoIsOver() {
        let cases: [(String, (AppSettings) -> Void, (Item290ArmedPhone) -> Void)] = [
            ("a photo", { _ in }, { _ in }),
            ("both cameras", { $0.cameraPosition = .both }, { _ in }),
            ("the photo fails", { _ in }, { $0.camera.stillError = CameraController.CameraError.captureFailed }),
            ("a disarm", { _ in }, { $0.engine.disarm() }),
            ("a disarm and the next armed session", { _ in }, { $0.engine.disarm(); Item290ArmedRig.arm($0) }),
            ("its time runs out", { _ in }, { phone in
                XCTAssertTrue(Item290ArmedRig.pump(until: { Item290ArmedRig.incidents(phone.store).first?.captureFailure != nil }, timeout: 6), "a control")
            }),
        ]
        for (what, configure, happens) in cases {
            var timing = EngineCharacterizationTests.fastTiming
            if what == "its time runs out" { (timing.warmUpDeadline, timing.captureFinalizationDeadline) = (0.5, 0.5) }
            let phone = Item290ArmedRig.phone(timing: timing) {
                $0.enabledSensors.insert(.camera)
                $0.captureMode = .photo
                $0.cameraPosition = .front
                configure($0)
            }
            phone.camera.supportsMultiCam = true
            phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
            Item290ArmedRig.arm(phone)
            phone.camera.holdStills = true
            phone.engine.handleTrip(.motion)
            XCTAssertEqual(phone.store.capturesUnderWay.count, 1, "its record, \(what)")
            happens(phone)
            phone.camera.releaseStills()
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.store.capturesUnderWay.isEmpty }, timeout: 4), what)
            phone.engine.disarm()
        }
    }

    /// The two photos that come without a trip of their own hold their record as well: the one of "Signal loss", and a late one.
    func testSignalLossesPhotoAndALateOneHoldTheirRecordToo() throws {
        for late in [false, true] {
            var timing = EngineCharacterizationTests.fastTiming
            timing.blackoutDebounce = 0.2
            let phone = Item290ArmedRig.phone(timing: timing) {
                $0.enabledSensors.insert(.camera)
                $0.captureMode = .photo
                $0.cameraPosition = .front
                $0.jammingResponse = true
            }
            phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
            Item290ArmedRig.arm(phone)
            if late {
                phone.camera.onSessionEvent?(.interrupted(.anotherApp))
                phone.camera.stillError = CameraController.CameraError.captureFailed
                phone.camera.interruptionReasonValue = .anotherApp
                phone.engine.handleTrip(.motion)
                XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching && phone.store.capturesUnderWay.isEmpty }, timeout: 3), "a control")
                (phone.camera.stillError, phone.camera.interruptionReasonValue) = (nil, nil)
            }
            phone.camera.holdStills = true
            if late { phone.camera.onSessionEvent?(.interruptionEnded) } else { phone.engine.simulateConnectivityForTesting(online: false) }
            XCTAssertTrue(Item290ArmedRig.pump(until: { !phone.store.capturesUnderWay.isEmpty }, timeout: 3), "held, late: \(late)")
            let record = try XCTUnwrap(Item290ArmedRig.incidents(phone.store).first)
            XCTAssertEqual(record.isSignalLoss, !late, "a control")
            XCTAssertEqual(phone.store.capturesUnderWay, [record.id: 1], "its own record, late: \(late)")
            phone.camera.releaseStills()
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.store.capturesUnderWay.isEmpty }, timeout: 3), "over, late: \(late)")
            XCTAssertNotNil(phone.store.events.first { $0.id == record.id }?.mediaFilename, "with its photo, late: \(late)")
            phone.engine.disarm()
        }
    }

    /// The network is gone for the last ten minutes of a long noise on a full log: the photos of that time are on no other device and in no iCloud, so
    /// those that iCloud has go in their place, as long as some are as close. Not one of the thirty is missing.
    func testPhotosThatICloudDoesNotHaveStay() throws {
        let photos = (0..<700).map { n -> Event in
            var photo = photo(n)
            if n >= 670 { photo.cloudSyncState = .pending }
            return photo
        }
        let store = try store(oldestFirst: Array(photos.prefix(EventStore.maxIncidentEvents)))
        for photo in photos.dropFirst(EventStore.maxIncidentEvents) { store.add(photo) }
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "full, and no more - a control")
        let kept = Set(store.events.map(\.id))
        XCTAssertEqual(photos[670...].filter { kept.contains($0.id) }.count, 30, "those that wait for iCloud")
        XCTAssertGreaterThanOrEqual(photos[200..<206].filter { kept.contains($0.id) }.count, 1, "and the others are still spread")
    }

    /// Twenty minutes of a noise are in iCloud, a visit among them; then the network is cut, and the noise goes on for more than two hours. The log has room for 200 of
    /// the 460 photos. They are thinned out in one order: those iCloud has go before others that are as close, but none of the night is emptied for them, and
    /// the visit still has photos. Red: all that iCloud had went first, and twenty minutes, the visit among them, were gone from this iPhone.
    func testAVisitThatICloudHasStaysThroughAnOutage() {
        var left: [(row: EventStore.EvictionRow, place: Int)] = [], gone: [Int] = []   // newest first
        for n in 0..<460 {
            let at = Self.night.addingTimeInterval(TimeInterval(n) * 20 + TimeInterval(n * n * 31 % 97) / 200)   // a photo comes with a trip, never to the second
            left.insert((EventStore.EvictionRow(id: UUID(), at: at, isFlood: true, isSynced: n < 60), n), at: 0)
            let taken = EventStore.countEvictionOrder(events: left.map(\.row), incidentCap: 200, auditCap: 0)
            for id in taken { gone += left.filter { $0.row.id == id }.map(\.place) }
            left.removeAll { taken.contains($0.row.id) }
        }
        let kept = left.map(\.place).sorted()
        XCTAssertEqual(kept.count, 200, "a control")
        XCTAssertGreaterThanOrEqual(kept.filter { (25..<31).contains($0) }.count, 1, "of the visit")
        XCTAssertLessThanOrEqual(zip(kept, kept.dropFirst()).map { $1 - $0 }.max() ?? 0, 4, "no more than 80 seconds without one")
        XCTAssertTrue(gone.prefix(19).allSatisfy { $0 < 60 }, "of photos alike close, those iCloud has go first: \(gone.prefix(19))")
    }

    /// With no iCloud at all every photo waits, and they are thinned out among themselves (a guard).
    func testWithoutICloudTheyAreThinnedOutAllTheSame() throws {
        let six = try rows((0..<6).map { TimeInterval($0) * 20 })
        let gone = EventStore.countEvictionOrder(events: six.reversed(), incidentCap: 4, auditCap: 0).compactMap { id in six.firstIndex { $0.id == id } }
        XCTAssertEqual(gone, [1, 3])
    }

    /// The other classes keep their order: another device's copies beyond those that have places go before any of these, and they go before an incident (a
    /// guard).
    func testTheOrderOfTheClassesStays() {
        func row(_ at: TimeInterval, flood: Bool = false, mirrored: Bool = false) -> EventStore.EvictionRow {
            EventStore.EvictionRow(id: UUID(), at: Self.night.addingTimeInterval(at), isFlood: flood, isMirrored: mirrored)
        }
        let oldestFirst = [row(0), row(10, mirrored: true), row(20, flood: true), row(40, flood: true), row(60, flood: true), row(70, flood: true, mirrored: true), row(80)]
        func gone(cap: Int) -> [Int] {
            EventStore.countEvictionOrder(events: oldestFirst.reversed(), incidentCap: cap, auditCap: 0, mirroredIncidentCap: 0)
                .compactMap { id in oldestFirst.firstIndex { $0.id == id } }
        }
        XCTAssertEqual(gone(cap: 1), [5, 1, 3, 2, 4, 0], "the newest of this phone's own stays")
        XCTAssertEqual(gone(cap: 4), [5, 1, 3])
    }

    // MARK: - An attempt that has no photo

    /// One record of a handling, `seconds` after its beginning, with iCloud backup off: its photo's name, or why it has none.
    private func attempt(_ seconds: TimeInterval, count: Int = 1, photo: String? = nil, failed: CaptureFailureReason? = nil) -> Event {
        let at = Self.night.addingTimeInterval(seconds)
        return Event(startDate: at, endDate: at, triggeredSensors: [.audio], mediaFilename: photo, cloudSyncState: .localOnly, sustainedCount: count,
                     captureFailure: failed?.rawValue)
    }

    /// The other incidents of a log that `handling` fills up, older than it.
    private func others(beside handling: [Event]) -> [Event] {
        (0..<EventStore.maxIncidentEvents - handling.count).map { incident(Self.night.addingTimeInterval(TimeInterval($0 - 1_000))) }
    }

    /// A full log with a handling of four records: its own, with the count, a photo after 20 seconds, and failures at 0, 40 and 75. One place is needed. The failure
    /// between two others goes, and the only photo stays, with its file, for the next start too. Red: the photo went, since its neighbours are the closest.
    func testAFailedAttemptGoesBeforeTheOnlyPhoto() throws {
        let name = UUID().uuidString + ".jpg"
        let handling = [attempt(0, count: 4, failed: .captureFailed), attempt(20, photo: name), attempt(40, failed: .captureFailed), attempt(75, failed: .captureFailed)]
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder").appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: file)
        let store = try store(oldestFirst: others(beside: handling) + handling)
        XCTAssertEqual(store.mediaDirectory.path, folder.path, "where the log's photos are - a control")
        store.add(incident(Self.night.addingTimeInterval(100)))
        XCTAssertEqual(store.events.count, EventStore.maxIncidentEvents, "one went - a control")
        store.drainIOForTesting()
        for (when, log) in [("at once", store), ("at the next start", EventStore())] {
            let kept = Set(log.events.map(\.id))
            XCTAssertEqual(handling.map { kept.contains($0.id) }, [true, true, false, true], when)
            log.drainIOForTesting()
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the photo's file, \(when)")
        }
    }

    /// Only a record that is known to have no picture goes first: a failure, and nothing else. A failure whose photo came late has one; one whose file has gone to make
    /// room has its thumbnail or its upload's receipt; and one with neither a photo nor a failure is being taken, or was when Malinois stopped. All these go as before,
    /// the one with the closest neighbours. Red: the failure alone goes no sooner.
    func testOnlyARecordKnownToHaveNoPictureGoesFirst() throws {
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder")
        /// Of a photo with close neighbours, the second, and `other`, the third, whose are farther apart: the place of the one that goes.
        func goes(_ other: Event) throws -> Int? {
            try? FileManager.default.removeItem(at: folder)
            let handling = [attempt(0, count: 4, photo: "a.jpg"), attempt(20, photo: "b.jpg"), other, attempt(160, photo: "c.jpg")]
            let store = try store(oldestFirst: others(beside: handling) + handling)
            store.add(incident(Self.night.addingTimeInterval(200)))
            store.drainIOForTesting()
            let kept = Set(store.events.map(\.id))
            return handling.firstIndex { !kept.contains($0.id) }
        }
        XCTAssertEqual(try goes(attempt(80, failed: .captureTimedOut)), 2, "a failure, and nothing else")
        XCTAssertEqual(try goes(attempt(80, photo: "late.jpg", failed: .captureTimedOut)), 1, "a photo that came late")
        var other = attempt(80, failed: .captureFailed)
        other.thumbnailData = Data([0xFF, 0xD8, 0xFF, 0xD9])
        XCTAssertEqual(try goes(other), 1, "its thumbnail is left")
        other = attempt(80, failed: .captureFailed)
        other.uploadedMedia = ["front"]
        XCTAssertEqual(try goes(other), 1, "iCloud has its photo")
        XCTAssertEqual(try goes(attempt(80)), 1, "no photo and no failure: not finished")
    }

    /// The rule by itself, `none` being the records without a picture: all of those that may go do so first, the closest together before the others, and never the ends;
    /// then the photos, as without them.
    func testThoseWithoutAPictureGoFirstTheClosestBefore() throws {
        func gone(_ times: [TimeInterval], none: Set<Int>, by count: Int, held: Set<Int> = []) throws -> [Int] {
            var rows = try rows(times)
            for place in none { rows[place].hasNoPicture = true }
            return thinned(rows, by: count, held: held)
        }
        let times: [TimeInterval] = [0, 20, 40, 100, 200, 220, 300]
        XCTAssertEqual(try gone(times, none: [], by: 5), [1, 2, 5, 3, 4], "photos alone - a control")
        XCTAssertEqual(try gone(times, none: [3], by: 1), [3], "before the closest photo")
        XCTAssertEqual(try gone(times, none: [3, 5], by: 2), [5, 3], "the closest of them first")
        XCTAssertEqual(try gone(times, none: [0, 3, 6], by: 2), [3, 1], "not the ends, and then the photos")
        XCTAssertEqual(try gone(times, none: [3, 5], by: 1, held: [5]), [3], "not one that may not go")
    }

    // MARK: - What goes to iCloud

    /// The counts of the flood that went out, each as it was asked for.
    @MainActor private final class Counts {
        var sent: [Int] = []
        init(_ phone: Item290ArmedPhone) {
            phone.engine.cloudCoordinator.factPushedForTesting = { [weak self] event in
                if let count = event.sustainedCount, !event.isStateChange { self?.sent.append(count) }
            }
        }
    }

    /// An armed phone in a flood of Motion: its eleventh trip's record is there, and no photo comes in between.
    private func inAFlood(_ configure: (inout EngineTiming) -> Void = { _ in }) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sustainedIdleClear = 30
        timing.floodCaptureInterval = 60
        configure(&timing)
        let phone = Item290ArmedRig.phone(timing: timing)
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        Item290ArmedRig.arm(phone)
        for number in 1...11 {
            phone.engine.handleTrip(.motion)
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3), "trip \(number) is answered - a control")
        }
        XCTAssertNotNil(phone.engine.liveFloodAnchorID, "a flood - a control")
        return phone
    }

    private func count(_ phone: Item290ArmedPhone) -> Int? {
        phone.store.events.first { $0.id == phone.engine.liveFloodAnchorID }?.sustainedCount
    }

    /// Fifty trips within a few seconds: the count stays here meanwhile, and the disarm sends it as it is then. Red: it went out five times.
    func testAQuickFloodSendsItsCountAtItsEnd() {
        let phone = inAFlood()
        let counts = Counts(phone)
        for _ in 0..<50 { phone.engine.handleTrip(.motion) }
        XCTAssertEqual(count(phone), 51, "counted here - a control")
        XCTAssertEqual(counts.sent, [], "within 20 seconds")
        phone.engine.disarm()
        XCTAssertEqual(counts.sent, [51], "at its end")
    }

    /// While it lasts, the count goes out once the interval is over; and a slow flood's with every tenth trip and no more, as before.
    func testALongFloodSendsItsCountNowAndThen() {
        for (interval, sent) in [(3.0, [51]), (0, [10, 20, 30, 40, 50])] {
            let phone = inAFlood { $0.floodSendInterval = interval }
            let counts = Counts(phone)
            for _ in 0..<49 { phone.engine.handleTrip(.motion) }   // fifty with its first
            if interval > 0 {
                XCTAssertEqual(counts.sent, [], "within the interval")
                Item290ArmedRig.pump(until: { false }, timeout: 3.1)
                phone.engine.handleTrip(.motion)
            }
            XCTAssertEqual(counts.sent, sent, "every \(interval) s at most")
            phone.engine.disarm()
        }
    }

    /// Another tripwire joins, as when somebody picks the phone up in a long noise: its first trip has a record of its own, which goes out by itself (the page's
    /// change 2), and with its second it joins. Its name goes out at once, and once; the repeats after it wait as before. Red before the rule had it: its name
    /// waited for the next send, up to 20 seconds.
    func testATripwireThatJoinsGoesOutAtOnce() throws {
        let phone = inAFlood()
        for _ in 0..<5 {   // past fifteen trips in all, so that another tripwire joins
            phone.engine.handleTrip(.motion)
        }
        let counts = Counts(phone)
        phone.engine.handleTrip(.touch)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3), "its own record - a control")
        XCTAssertEqual(counts.sent, [], "nothing of the flood's")
        phone.engine.handleTrip(.touch)
        XCTAssertEqual(phone.store.events.first { $0.id == phone.engine.liveFloodAnchorID }?.triggeredSensors, [.motion, .touch], "it joined - a control")
        XCTAssertEqual(counts.sent, [7], "at once")
        for _ in 0..<30 { phone.engine.handleTrip(.touch) }
        XCTAssertEqual(counts.sent, [7], "and once")
        phone.engine.disarm()
        XCTAssertEqual(counts.sent, [7, 37], "the rest at the end")
    }

    /// The rule by itself: ten trips, and the interval.
    func testWhenAFloodsCountIsDue() {
        let now = ContinuousClock.now, ago = { (seconds: Double) in now.advanced(by: .seconds(-seconds)) }
        for (count, last, isDue) in [(10, (0, 20.0), true), (9, (0, 60), false), (10, (0, 19.9), false), (29, (10, 21), true), (19, (10, 3_600), false)] {
            XCTAssertEqual(MonitoringTripResponder.isFloodSendDue(count: count, last: (last.0, ago(last.1)), now: now, interval: 20), isDue,
                           "\(count) trips, \(last.0) of them sent \(last.1) s ago")
        }
        XCTAssertTrue(MonitoringTripResponder.isFloodSendDue(count: 10, last: nil, now: now, interval: 20))
    }

    /// Malinois leaves the screen, where nothing may run any more: what was counted since the last time goes out then, once. The disarm sends it again, since
    /// nobody knows whether iOS let the first one go through. Red: the tenth trip's count was the last that iCloud had.
    func testLeavingTheScreenSendsTheCount() {
        let phone = inAFlood()
        let counts = Counts(phone)
        for _ in 0..<13 { phone.engine.handleTrip(.motion) }
        phone.engine.handleEnteredBackground()
        XCTAssertEqual(counts.sent, [14], "as it leaves")
        phone.engine.handleScenePhase(true)
        phone.engine.handleEnteredBackground()   // away again, and nothing was counted meanwhile
        XCTAssertEqual(counts.sent, [14], "once")
        phone.engine.handleScenePhase(true)
        phone.engine.disarm()
        XCTAssertEqual(counts.sent, [14, 14], "the end sends it too")
    }
}
