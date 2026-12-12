//
//  Item250RoundDTests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round d (the owner, 2026-11-16: "go", and "a" on item 123's remainder): the small defects item 250
//  deferred to 1.14, with the encrypted-data reset found while the reading waits ("2a") and Home's mark-all-seen ("251
//  a"). Each was checked in the code at b609ebc8 first. The proximity sensor is judged at a resume as the power sensor is
//  (glm-5.3-16); the journal's rewrite reaches the medium before it takes the journal's place (item 234's A3); a clip's
//  room is counted off the main thread (glm-5.3-35); a pull cut short by an account change does not leave the earlier
//  pull's outcome on Home (glm-5.3-14); Share and Delete of a set-aside log search it once, not once for each file
//  (item 232's DS-5); a re-upload asked while the reading waits reaches the log's records at the unlock; Home's
//  mark-all-seen does not write the seen mark while the reading waits; and a binding to the iCloud account that could
//  not be written or read when its record was made is written later, to the account in force then (item 123). Written
//  before the fix: the first eleven fail at that commit; the guards beside them pass on both sides. With the fix: the
//  one search's pure test, and the count the store and the reset's notice give. A plain file with its read permission
//  removed stands in for a sealed one, with UIKit's answer given.
//

import XCTest
@testable import Malinois

@MainActor
final class Item250RoundDTests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem250D")
    }

    override func tearDown() {
        switches.logSaveFails = false
        Self.unsealTheStoresFiles()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - glm-5.3-16: proximity after a suspension (red at the red commit)

    /// A cover that came while the armed session was suspended (an answered call, a Guided Access lock) is judged at the
    /// resume, as the power sensor's change is: a state that changed while nobody could look is the event.
    func testACoverDuringASuspensionTripsAtTheResume() {
        let monitor = ProximityMonitor()
        var near = false
        monitor.proximityStateProvider = { near }
        var trips: [SensorType] = []
        monitor.onTrip = { trips.append($0) }
        monitor.start()
        settle(ProximityMonitor.restingStateSettle + 0.2)   // the resting state, clear, is seeded
        near = true   // covered while suspended: no notice reached the sensor
        monitor.resumeAfterSuspension()
        XCTAssertEqual(trips, [.proximity])
        monitor.stop()
    }

    /// The resting state moves with what happened during the suspension: a phone face down before it and picked up during
    /// it is clear at the resume, so the next cover trips. The sensor stayed "near" and took that cover for no change.
    func testTheFirstCoverAfterASuspensionTrips() {
        let monitor = ProximityMonitor()
        var near = true
        monitor.proximityStateProvider = { near }
        var trips: [SensorType] = []
        monitor.onTrip = { trips.append($0) }
        monitor.start()
        settle(ProximityMonitor.restingStateSettle + 0.2)   // seeded: face down, at rest
        near = false   // uncovered while suspended
        monitor.resumeAfterSuspension()
        XCTAssertEqual(trips, [], "a clear phone is no trip")
        near = true
        NotificationCenter.default.post(name: UIDevice.proximityStateDidChangeNotification, object: nil)
        settle(0.2)
        XCTAssertEqual(trips, [.proximity], "the first cover after the resume trips")
        monitor.stop()
    }

    // MARK: - Item 234's A3: the journal's rewrite fully synced (red at the red commit)

    /// A checkpoint retires the line of a record whose write landed while another record's line is still needed (its
    /// write failed): the journal is written again with that line, and the rewrite reaches the medium before it takes the
    /// journal's place, as each append does.
    func testTheJournalsRewriteIsFullySyncedBeforeItTakesTheJournalsPlace() throws {
        let store = EventStore(switchesForTesting: switches)
        let saved = motionEvent(), unsaved = motionEvent()
        store.add(saved)
        store.drainIOForTesting()   // its write landed; the checkpoint that retires its line comes later
        switches.logSaveFails = true
        store.add(unsaved)          // its line is in the journal, and its write fails
        store.drainIOForTesting()
        XCTAssertTrue(pump(until: { (try? self.journalIDs()) == [unsaved.id] }, timeout: 3),
                      "the checkpoint retired the saved record's line; the other is still needed")
        XCTAssertEqual(store.journalRewriteFullSyncsForTesting, 1, "the rewrite reached the medium before it took the place")
    }

    // MARK: - glm-5.3-35: a clip's room counted off the main thread (red at the red commit)

    /// The clip store's room is counted (up to 1,200 files read) when a clip is to start; not on the main thread, where the
    /// trigger's response runs.
    func testAClipsRoomIsCountedOffTheMainThread() async {
        let camera = FakeCamera()
        camera.clipStorageFull = true   // refused at the count: nothing waits for a clip
        let host = FakeCaptureHost()
        let pipeline = EvidenceCapturePipeline(camera: camera, timing: EngineCharacterizationTests.fastTiming)
        pipeline.host = host
        _ = await pipeline.capture(from: .rear, mode: .clip5, illumination: .off)
        XCTAssertEqual(camera.roomChecksOnTheMainThread, [false])
    }

    // MARK: - glm-5.3-14: a pull cut short by an account change (red at the red commit)

    /// A pull whose account changed while it ran (its lease went stale) does not leave the earlier pull's outcome on Home:
    /// with the account no longer verified, the account's own lines say why, and no pull's outcome is shown.
    func testAPullCutShortByAnAccountChangeDoesNotShowTheEarlierPullsOutcome() async throws {
        let policy = CloudEnrollment(file: try enrollmentFile(), authenticate: { _ in true })
        let cloud = CloudExfiltrator(enrollment: policy)
        cloud.accountIdentityForTesting = { "account-A" }
        let enrolled = await cloud.enrollCloudAccess().granted
        try XCTSkipUnless(enrolled, "the enrollment could not be written")
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(), eventStore: EventStore(switchesForTesting: switches), cloud: cloud,
                                                          camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming))
        engine.requiresCloudLeaseForTesting = true
        engine.cloudUnreadableForTesting = 3
        engine.cloudFetchForTesting = { _ in ([], true) }
        _ = await engine.syncFromCloud(limit: EventStore.maxEvents)
        XCTAssertEqual(engine.lastCloudPull, CloudPullOutcome(complete: true, unreadable: 3), "the earlier pull's outcome")
        engine.cloudFetchForTesting = { _ in
            await MainActor.run { policy.invalidateAccount() }   // the account changed while the pull ran
            return ([], true)
        }
        _ = await engine.syncFromCloud(limit: EventStore.maxEvents)
        XCTAssertNil(engine.lastCloudPull, "not the earlier pull's outcome")
    }

    // MARK: - Item 232's DS-5: a set-aside log searched once (red at the red commit)

    /// Share of a set-aside log finds the photos it names with one search of its bytes, not one for each file in the
    /// media folder.
    func testShareSearchesASetAsideLogOnce() throws {
        let planted = try plantASetAsideLogNamingThreePhotos()
        SetAsideLog.searchesForTesting = 0
        let destination = try root().appendingPathComponent("Share", isDirectory: true)
        let folder = try XCTUnwrap(try SetAsideLogShare.folder(of: SetAsideLog(url: planted.log), mediaDirectory: planted.media,
                                                          in: destination))
        let shared = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Media").path)
        XCTAssertEqual(Set(shared), Set(planted.names), "the three photos it names")
        XCTAssertEqual(SetAsideLog.searchesForTesting, 1, "one search of the log")
    }

    /// Delete of a set-aside log finds the photos only it names with one search of its bytes.
    func testDeleteSearchesASetAsideLogOnce() async throws {
        let planted = try plantASetAsideLogNamingThreePhotos()
        let store = EventStore(switchesForTesting: switches)
        SetAsideLog.searchesForTesting = 0
        _ = await store.deleteSetAsideLog(SetAsideLog(url: planted.log))
        for name in planted.names {
            XCTAssertFalse(FileManager.default.fileExists(atPath: planted.media.appendingPathComponent(name).path), name)
        }
        XCTAssertEqual(SetAsideLog.searchesForTesting, 1, "one search of the log")
    }

    // MARK: - The encrypted-data reset found while the reading waits (red at the red commit)

    /// A re-upload asked while the reading waits (iCloud's protected data was reset; the coordinator asks the store) reaches
    /// the log's records once the unlock has read them: an uploaded record is waiting to go up again, its receipts voided
    /// in a new generation, in memory and on disk. It stayed marked uploaded though iCloud's copies were gone.
    func testAReuploadAskedWhileTheReadingWaitsReachesTheLogsRecordsAtTheUnlock() throws {
        var uploaded = incident(secondsAgo: 60)
        uploaded.uploadedMedia = ["primary"]
        try plantLog([uploaded])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.add(motionEvent())
        store.requeueAllForReupload()
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        let held = try XCTUnwrap(store.events.first { $0.id == uploaded.id })
        XCTAssertEqual(held.cloudSyncState, .pending, "waiting to go up again")
        XCTAssertNil(held.uploadedMedia, "its receipts voided")
        XCTAssertEqual(held.receiptEpoch, 1, "in a new generation")
        let onDisk = try XCTUnwrap(try logOnDisk().first { $0.id == uploaded.id })
        XCTAssertEqual(onDisk.cloudSyncState, .pending, "and on disk")
        XCTAssertEqual(onDisk.receiptEpoch, 1)
    }

    // MARK: - Home's mark-all-seen while the reading waits (red at the red commit)

    /// Home's mark-all-seen while the reading waits writes no seen mark: the records in memory are only those made
    /// meanwhile, and a mark of them alone made the whole history read as new after the unlock. At the unlock the mark is
    /// read as it was.
    func testMarkAllSeenWhileTheReadingWaitsLeavesTheSeenMark() throws {
        let history = incident(secondsAgo: 60)
        try plantLog([history])
        try JSONEncoder().encode([history.id]).write(to: file(EventStore.seenFileName))
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.add(motionEvent())
        store.markAllSeen()
        let mark = try JSONDecoder().decode([UUID].self, from: Data(contentsOf: file(EventStore.seenFileName)))
        XCTAssertEqual(mark, [history.id], "the mark on disk left as it was")
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        XCTAssertEqual(store.seenIDs, [history.id], "read at the unlock: the history seen")
    }

    // MARK: - Item 123: a binding owed and written later (red at the red commit)

    /// A record made while the disk is full: its binding to the account could not be written, and the record was held as
    /// of no verified account for good. It is written with the next write once there is room, to the account in force
    /// when the record was made, so the record uploads.
    func testABindingThatCouldNotBeWrittenAtCaptureIsWrittenLater() async throws {
        var full = false
        let gate = CloudEnrollment(file: try enrollmentFile(), authenticate: { _ in true }, persist: { data, url in
            if full { throw CocoaError(.fileWriteOutOfSpace) }
            try CloudEnrollment.write(data, to: url)
        })
        _ = await gate.enroll(account: "account-a", resolve: { "account-a" })
        full = true
        let captured = event()
        gate.registerLocalEvent(captured)   // the disk is full: the binding is not written
        full = false
        _ = await gate.enroll(account: "account-a", resolve: { "account-a" })   // verified again once there is room
        let lease = try XCTUnwrap(gate.authorize(account: "account-a"))
        XCTAssertTrue(gate.authorizeUpload(event: captured, lease: lease), "bound to the account in force at capture")
    }

    /// A record made while the binding file cannot be read (a launch before the first unlock): its binding was skipped.
    /// It is written at the file's first read, before any verification could change the account, to the account in the
    /// file, so the record uploads.
    func testABindingThatCouldNotBeReadAtCaptureIsWrittenAtTheFirstRead() async throws {
        let file = try enrollmentFile()
        let earlier = CloudEnrollment(file: file, authenticate: { _ in true })
        _ = await earlier.enroll(account: "account-a", resolve: { "account-a" })
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)   // before the first unlock
        let launched = CloudEnrollment(file: file, authenticate: { _ in true })
        let captured = event()
        launched.registerLocalEvent(captured)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)   // the first unlock
        let lease = try XCTUnwrap(launched.authorize(account: "account-a"))
        XCTAssertTrue(launched.authorizeUpload(event: captured, lease: lease), "bound to the account in the file")
    }

    // MARK: - With the fix

    /// Pure: the names the store gives that a set-aside log has, in one pass over its forms: as written, a clip's, one
    /// inside a longer string, one with a letter written as its escape; not one in small letters, with another ending, or
    /// a character short. The escape is inside the name: at a name's first character it leaves, in the form as written,
    /// its last digit and the rest of the name, a string of the store's shape that the search one file at a time found
    /// too (chain d stopped on this test's first expectation).
    func testOneSearchFindsTheStoredNamesALogHas() {
        let plain = UUID().uuidString + ".jpg", clip = UUID().uuidString + ".mov", inside = UUID().uuidString + ".jpg"
        let escaped = "12345678-ABCD-4000-8000-000000000001.jpg"
        let spelled = "12345678-\\u0041BCD-4000-8000-000000000001.jpg"
        let small = "abcdef12-0000-4000-8000-000000000002.jpg", other = UUID().uuidString + ".png"
        let short = String(UUID().uuidString.dropFirst()) + ".jpg"
        let bytes = Data("[\"\(plain)\",\"\(clip)\",\"x\(inside)y\",\"\(spelled)\",\"\(small)\",\"\(other)\",\"\(short)\"]".utf8)
        XCTAssertEqual(SetAsideLog.storedMediaNames(in: SetAsideLog.searchForms(of: bytes)), [plain, clip, inside, escaped])
    }

    /// Once the reading has read the log, the store says how many records the re-upload asked while it waited re-queued
    /// then: the log's, not the one made meanwhile, which it had reached already.
    func testTheStoreSaysHowManyItRequeuedOnceItReadTheLog() throws {
        try plantLog([incident(secondsAgo: 60), incident(secondsAgo: 30)])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        store.add(motionEvent())
        var heard: [Int] = []
        store.onRequeuedAfterTheReading = { heard.append($0) }
        store.requeueAllForReupload()
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        XCTAssertEqual(heard, [2], "the log's two uploaded records")
    }

    /// The reset's notice counts what the store re-queued once its reading had read the log, in its own words.
    func testTheResetsNoticeCountsWhatTheStoreRequeuedOnceItReadTheLog() {
        let store = EventStore(switchesForTesting: switches)
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(), eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .free),
                                                          timing: EngineCharacterizationTests.fastTiming))
        store.onRequeuedAfterTheReading?(2)
        XCTAssertEqual(engine.cloudResetNotice, MonitoringCloudCoordinator.resetNotice(2))
    }

    // MARK: - Guards (green either side)

    /// An owed binding is the account in force when its record was made, never one verified after it: verified on another
    /// account once there is room, the record does not upload there.
    func testAnOwedBindingIsTheAccountInForceAtCapture() async throws {
        var full = false
        let gate = CloudEnrollment(file: try enrollmentFile(), authenticate: { _ in true }, persist: { data, url in
            if full { throw CocoaError(.fileWriteOutOfSpace) }
            try CloudEnrollment.write(data, to: url)
        })
        _ = await gate.enroll(account: "account-a", resolve: { "account-a" })
        full = true
        let captured = event()
        gate.registerLocalEvent(captured)
        full = false
        _ = await gate.enroll(account: "account-b", resolve: { "account-b" })
        let lease = try XCTUnwrap(gate.authorize(account: "account-b"))
        XCTAssertFalse(gate.authorizeUpload(event: captured, lease: lease), "never the account verified after it")
    }

    /// A record made while the reading waits, then asked to go up again with the rest (the reset), is re-queued once: its
    /// receipts' generation moves one step, not a second time at the unlock.
    func testAReuploadAskedWhileWaitingRequeuesARecordMadeMeanwhileOnce() throws {
        try plantLog([incident(secondsAgo: 60)])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        let meanwhile = motionEvent()
        store.add(meanwhile)
        store.requeueAllForReupload()
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        XCTAssertEqual(store.events.first { $0.id == meanwhile.id }?.receiptEpoch, 1, "one generation")
    }

    /// Share and Delete find the same photos however the log spells their names: one with a letter written as its JSON
    /// escape (as an edited backup writes it), one inside a longer string.
    func testShareAndDeleteFindNamesHoweverTheLogSpellsThem() async throws {
        let media = try root().appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let escaped = try namedPhotoWithALetter(in: media), embedded = UUID().uuidString + ".jpg"
        try Data(count: 16).write(to: media.appendingPathComponent(embedded))
        let spelled = escaped.name.replacingOccurrences(of: String(escaped.letter),
                                                        with: String(format: "\\u%04X", escaped.letter.asciiValue ?? 0),
                                                        options: [], range: escaped.name.range(of: String(escaped.letter)))
        let log = try root().appendingPathComponent("events.corrupt-1762520000.json")
        try Data("[{\"mediaFilename\":\"\(spelled)\"},{\"note\":\"xx\(embedded)yy\"} broken".utf8).write(to: log)
        let destination = try root().appendingPathComponent("Share", isDirectory: true)
        let folder = try XCTUnwrap(try SetAsideLogShare.folder(of: SetAsideLog(url: log), mediaDirectory: media, in: destination))
        let shared = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Media").path)
        XCTAssertEqual(Set(shared), [escaped.name, embedded], "Share finds both")
        _ = await EventStore(switchesForTesting: switches).deleteSetAsideLog(SetAsideLog(url: log))
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.appendingPathComponent(escaped.name).path), "deleted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: media.appendingPathComponent(embedded).path), "deleted")
    }

    // MARK: - Helpers

    private func event() -> Event { Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]) }

    private func enrollmentFile() throws -> URL {
        try root().appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("state.json")
    }

    /// A set-aside log naming three photos, each in the media folder under a name the store gives.
    private func plantASetAsideLogNamingThreePhotos() throws -> (log: URL, media: URL, names: [String]) {
        let media = try root().appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        var records: [Event] = []
        for seconds in [30.0, 20.0, 10.0] {
            var record = incident(secondsAgo: seconds)
            record.mediaFilename = UUID().uuidString + ".jpg"
            try Data(count: 16).write(to: media.appendingPathComponent(try XCTUnwrap(record.mediaFilename)))
            records.append(record)
        }
        let log = try root().appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode(records).write(to: log)
        return (log, media, records.compactMap(\.mediaFilename))
    }

    /// A photo under a name the store gives that has a letter in it, and that letter.
    private func namedPhotoWithALetter(in media: URL) throws -> (name: String, letter: Character) {
        var name = UUID().uuidString + ".jpg"
        while name.dropLast(4).first(where: { $0.isLetter }) == nil { name = UUID().uuidString + ".jpg" }
        try Data(count: 16).write(to: media.appendingPathComponent(name))
        return (name, try XCTUnwrap(name.dropLast(4).first(where: { $0.isLetter })))
    }

    private func journalIDs() throws -> [UUID] {
        EventStore.journaledEvents(in: try Data(contentsOf: file("events.journal"))).map(\.id)
    }

    /// The store's own files under the test's folder made readable again, and the folder too, so that it can be removed.
    nonisolated private static func unsealTheStoresFiles() {
        guard let root = EventStore.rootOverrideForTesting else { return }
        let fm = FileManager.default
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        for name in ["events.json", "events.journal", "seen.json", "restore-owed.json"] {
            let path = root.appendingPathComponent(name).path
            if (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeRegular {
                try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
            }
        }
    }

    /// Stands in for Data Protection: the file's contents can no longer be read.
    nonisolated private static func seal(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
    }

    /// The keys arrive and UIKit says so: every sealed file can be read again, and the unlock notice is posted.
    private func unlock(_ phone: LockState) {
        Self.unsealTheStoresFiles()
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
    }

    private func root() throws -> URL {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func file(_ name: String) throws -> URL { try root().appendingPathComponent(name) }

    private func plantLog(_ events: [Event]) throws {
        try JSONEncoder().encode(events).write(to: file("events.json"))
    }

    private func logOnDisk() throws -> [Event] {
        try JSONDecoder().decode([Event].self, from: Data(contentsOf: file("events.json")))
    }

    /// An incident of this phone's, uploaded, `secondsAgo` old.
    private func incident(secondsAgo: TimeInterval) -> Event {
        let at = Date().addingTimeInterval(-secondsAgo)
        return Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced)
    }

    private func motionEvent() -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending)
    }

    /// Spins the main run loop until `condition` is true or `timeout` passes.
    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    /// Spins the main run loop for `seconds`: the wait a test needs when what it checks is that nothing more happens.
    private func settle(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}
