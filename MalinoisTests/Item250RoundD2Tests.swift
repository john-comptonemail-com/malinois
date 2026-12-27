//
//  Item250RoundD2Tests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round d2 (the owner, 2026-11-17: "a"): what gpt6-astra's look at round d found, each checked in the
//  code at e6ee08b7 first. A reset found while the reading waits re-queues this phone's record whose own copy came back
//  from iCloud meanwhile (GPT-6-d.1); what the store re-queues once it reads the log, and what the reset re-queues during
//  a sweep, is sent once that sweep ends (GPT-6-d.2); the journal's rewrite makes its staging file new, never through a
//  link at its name, and leaves a folder there as it is (GPT-6-d.3); a disarm while a clip's room is being counted
//  leaves Sound, the camera and Home's notice alone (GPT-6-d.4); and the restore's one-time rebuild of the bindings
//  leaves a binding owed since a full disk to its account (GPT-6-d.5). Written before the fix: the first eight fail at
//  that commit; the two guards pass on both sides. A plain file with its read permission removed stands in for a sealed
//  one, with UIKit's answer given; a held room check stands in for a count that takes time.
//

import XCTest
@testable import Malinois

@MainActor
final class Item250RoundD2Tests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem250D2")
    }

    override func tearDown() {
        switches.logSaveFails = false
        Self.unsealTheStoresFiles()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - GPT-6-d.1: a record whose own copy came back while the reading waited (red at the red commit)

    /// A record of this phone's in the log, uploaded; while the reading waits a pull brings its own copy back from iCloud,
    /// and then iCloud's protected data is reset (the coordinator asks the store to re-upload everything). At the unlock
    /// the record, this phone's as the log has it, is waiting to go up again, its receipts voided in a new generation, and
    /// the store counts it. At the red commit the copy's ID was noted as reached: the record stayed marked uploaded.
    func testAResetWhileWaitingRequeuesARecordWhoseOwnCopyCameBackFromICloud() throws {
        var uploaded = incident(secondsAgo: 60)
        uploaded.uploadedMedia = ["primary"]
        try plantLog([uploaded])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let store = EventStore(protectedDataAvailable: { phone.unlocked }, switchesForTesting: switches)
        XCTAssertFalse(store.acceptsWrites, "the reading waits")
        var copy = uploaded
        copy.sourceDevice = "Owner's iPhone"   // as the pull names it: this phone's own upload
        store.mergeFromCloud([copy])
        XCTAssertTrue(store.events.contains { $0.id == uploaded.id && $0.isMirrored }, "its copy in memory while waiting")
        var heard: [Int] = []
        store.onRequeuedAfterTheReading = { heard.append($0) }
        store.requeueAllForReupload()
        unlock(phone)
        XCTAssertTrue(pump(until: { store.acceptsWrites }, timeout: 3))
        store.drainIOForTesting()
        let held = try XCTUnwrap(store.events.first { $0.id == uploaded.id })
        XCTAssertFalse(held.isMirrored, "this phone's record, as the log has it")
        XCTAssertEqual(held.cloudSyncState, .pending, "waiting to go up again")
        XCTAssertNil(held.uploadedMedia, "its receipts voided")
        XCTAssertEqual(held.receiptEpoch, 1, "in a new generation")
        XCTAssertEqual(heard, [1], "and counted")
    }

    // MARK: - GPT-6-d.2: a request for a sync while a sweep runs (red at the red commit)

    /// The store re-queues the log's records once its reading has read them (a reset found while it waited) while a sweep
    /// is sending what was made meanwhile; that sweep chose its records before, and ends with no failure. The records
    /// re-queued are sent once it ends, with no other trigger. At the red commit the request was turned away by the
    /// running sweep, and they waited for the next foreground, reconnection or retry.
    func testRecordsRequeuedOnceTheLogIsReadAreSentAfterARunningSweep() async {
        let rig = makeRig()
        try? await Task.sleep(nanoseconds: 200_000_000)   // the launch sweep finds no iCloud and ends
        let history = incident(secondsAgo: 60)              // uploaded: not the running sweep's
        rig.store.add(history)
        let meanwhile = motionEvent()
        rig.store.add(meanwhile)
        var release = false
        var offered: [UUID] = []
        rig.engine.sweepUploadForTesting = { event in
            offered.append(event.id)
            while !release { try? await Task.sleep(nanoseconds: 10_000_000) }
            return (.synced, nil)
        }
        defer { rig.engine.sweepUploadForTesting = nil }
        let sweep = Task { await rig.engine.retryPendingSync() }
        let running = await waitUntil(timeout: 2) { offered.contains(meanwhile.id) }
        XCTAssertTrue(running, "a sweep is running, its records chosen")   // round d3: its start asserted
        rig.store.requeueForReupload { $0.id == history.id }   // as the end of the reading re-queues the log's records,
        rig.store.onRequeuedAfterTheReading?(1)                // says how many,
        rig.store.onTheWaitEnded?()                            // and that the wait is over (round d3: the sweep's ask)
        try? await Task.sleep(nanoseconds: 100_000_000)        // the request meets the running sweep
        release = true
        await sweep.value
        let sent = await waitUntil(timeout: 4) { offered.contains(history.id) }
        XCTAssertTrue(sent, "sent once the running sweep ended")
    }

    /// The reset found during a sweep, as the upload path finds it after a record's upload (found while checking
    /// GPT-6-d.2; older than 1.14): what it re-queues is sent once that sweep ends, with no other trigger. At the red
    /// commit its request was turned away by the sweep it was found in.
    func testRecordsTheResetRequeuesDuringASweepAreSentWithoutAnotherTrigger() async {
        let rig = makeRig()
        try? await Task.sleep(nanoseconds: 200_000_000)
        let uploaded = incident(secondsAgo: 60)
        rig.store.add(uploaded)
        let meanwhile = motionEvent()
        rig.store.add(meanwhile)
        var release = false
        var offered: [UUID] = []
        rig.engine.sweepUploadForTesting = { event in
            offered.append(event.id)
            while !release { try? await Task.sleep(nanoseconds: 10_000_000) }
            return (.synced, nil)
        }
        defer { rig.engine.sweepUploadForTesting = nil }
        let sweep = Task { await rig.engine.retryPendingSync() }
        let running = await waitUntil(timeout: 2) { offered.contains(meanwhile.id) }
        XCTAssertTrue(running, "a sweep is running, its records chosen")   // round d3: its start asserted
        rig.cloud.noteEncryptedDataResetForTesting()   // iCloud says its protected data was reset
        rig.engine.handleEncryptedDataResetIfNeeded()   // as the upload path asks after each record's upload
        try? await Task.sleep(nanoseconds: 100_000_000)
        release = true
        await sweep.value
        let sent = await waitUntil(timeout: 4) { offered.contains(uploaded.id) }
        XCTAssertTrue(sent, "sent once the sweep it was found in ended")
    }

    // MARK: - GPT-6-d.3: the journal's staging file (red at the red commit)

    /// A link at the rewrite's staging name, pointing at another file (as an edited backup could leave it): the checkpoint
    /// writes the journal again without touching that file, and the journal is a plain file with the line still needed.
    /// At the red commit the staging file was written through the link: the file it points at was overwritten with the
    /// journal's line, and the link took the journal's place.
    func testTheJournalsRewriteNeverWritesThroughALinkAtItsStagingName() throws {
        let target = try file("elsewhere.txt")
        try Data("untouched".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: try file(".events.journal.rewrite"), withDestinationURL: target)
        let store = EventStore(switchesForTesting: switches)
        let unsaved = try rewriteTheJournalWithOneLineLeft(store)
        XCTAssertEqual(try Data(contentsOf: target), Data("untouched".utf8), "the file the link points at is untouched")
        let kind = try FileManager.default.attributesOfItem(atPath: try file("events.journal").path)[.type]
        XCTAssertEqual(kind as? FileAttributeType, .typeRegular, "the journal is a plain file")
        XCTAssertEqual(try journalIDs(), [unsaved.id], "with the line still needed")
    }

    /// A folder at the rewrite's staging name, with a file in it: the checkpoint leaves both as they are, and the journal
    /// as it was, its retirement still owed. At the red commit the rewrite's cleanup removed the folder with what was in
    /// it.
    func testTheJournalsRewriteLeavesAFolderAtItsStagingNameAsItIs() throws {
        let folder = try file(".events.journal.rewrite")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let inside = folder.appendingPathComponent("inside.txt")
        try Data("inside".utf8).write(to: inside)
        let store = EventStore(switchesForTesting: switches)
        let saved = motionEvent(), unsaved = motionEvent()
        store.add(saved)
        store.drainIOForTesting()
        switches.logSaveFails = true
        store.add(unsaved)
        store.drainIOForTesting()
        XCTAssertTrue(pump(until: { store.journalRewritesTriedForTesting > 0 }, timeout: 3), "the checkpoint tried")
        XCTAssertEqual(try Data(contentsOf: inside), Data("inside".utf8), "the folder and what is in it as they were")
        XCTAssertEqual(Set(try journalIDs()), [saved.id, unsaved.id], "the journal as it was")
    }

    // MARK: - BACKLOG 290: a rewrite that does not succeed leaves the journal as it was

    /// The iPhone is full, so the log's save failed and the journal alone has the newest record; the journal is then to be written
    /// again, and the full iPhone refuses that too. A new copy that could not be written never takes the old one's place, or the
    /// record is lost once Malinois ends (BACKLOG 290, the audit's 212).
    func testARewriteThatCannotBeWrittenLeavesTheJournalAsItWas() throws {
        switches.journalRewriteFails = true
        let store = EventStore(switchesForTesting: switches)
        let both = try tryToRewriteTheJournal(store)
        XCTAssertEqual(Set(try journalIDs()), both, "the journal as it was, the unsaved record in it")
        XCTAssertFalse(FileManager.default.fileExists(atPath: try file(".events.journal.rewrite").path), "no half copy is left")
    }

    /// The new copy reaches the storage before it is put in the old journal's place: in the other order a power cut between the
    /// two leaves an empty or torn journal, and the record that only the journal had is lost (BACKLOG 290, the audit's 213). The
    /// journal is locked here, so the move is refused, and what was done before it can be told.
    func testTheJournalsRewriteIsFlushedBeforeItsMoveIsTried() throws {
        let journal = try file("events.journal")
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: journal.path) }
        let store = EventStore(switchesForTesting: switches)
        let both = try tryToRewriteTheJournal(store) {
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: journal.path)
        }
        XCTAssertEqual(store.journalRewriteFullSyncsForTesting, 1, "the new copy reached the storage before its move was tried")
        XCTAssertEqual(Set(try journalIDs()), both, "the move was refused, and the journal is as it was - a control")
    }

    // MARK: - GPT-6-d.4: a disarm while a clip's room is being counted (red at the red commit)

    /// A disarm while a clip's room is being counted, and an armed session started before the count ends: the attempt
    /// that was cancelled pauses no Sound, starts no camera and posts no notice once the count answers. At the red commit
    /// it paused Sound for a capture that was over, and nothing resumed it: the new armed session's Sound tripwire was
    /// left paused.
    func testADisarmDuringAClipsRoomCheckLeavesSoundAndTheCameraAlone() async {
        let camera = FakeCamera()
        camera.holdRoomChecks = true
        let host = FakeCaptureHost()   // its session not over: the armed session started meanwhile
        let pipeline = EvidenceCapturePipeline(camera: camera, timing: Self.heldTiming)
        pipeline.host = host
        let capture = Task { await pipeline.capture(from: .rear, mode: .clip5, illumination: .off) }
        let counting = await waitUntil(timeout: 2) { camera.roomChecks == [1] }
        XCTAssertTrue(counting, "the room is being counted")
        pipeline.cancelUntilClear()   // the disarm
        camera.releaseRoomChecks()    // room enough
        _ = await capture.value
        XCTAssertEqual(host.audioPauses, 0, "Sound left to the armed session")
        XCTAssertEqual(camera.warmUps, [], "no camera started")
        XCTAssertEqual(host.notices, [], "no notice")
    }

    /// The same for both cameras' clips, the store full: the cancelled attempt posts no notice that clips cannot be
    /// recorded. At the red commit the notice came after the disarm.
    func testADisarmDuringBothCamerasRoomCheckPostsNoNotice() async {
        let camera = FakeCamera()
        camera.holdRoomChecks = true
        camera.clipStorageFull = true
        let host = FakeCaptureHost()
        let pipeline = EvidenceCapturePipeline(camera: camera, timing: Self.heldTiming)
        pipeline.host = host
        let capture = Task { await pipeline.captureBoth(mode: .clip5, illumination: .off) }
        let counting = await waitUntil(timeout: 2) { camera.roomChecks == [2] }
        XCTAssertTrue(counting, "both cameras' room is being counted")
        pipeline.cancelUntilClear()
        camera.releaseRoomChecks()    // no room
        _ = await capture.value
        XCTAssertEqual(host.notices, [], "no notice after the disarm")
    }

    // MARK: - GPT-6-d.5: the restore's rebuild and an owed binding (red at the red commit)

    /// A record made while the disk is full owes its binding to the account in force then. When the next write is the
    /// one-time rebuild of the bindings after a restore, the record is bound to that account, not held as a restored
    /// record. At the red commit the rebuild gave it an empty owner first, and the owed binding was dropped.
    func testTheRestoresRebuildLeavesAnOwedBindingToItsAccount() async throws {
        var full = false
        let gate = CloudEnrollment(file: try enrollmentFile(), authenticate: { _ in true }, persist: { data, url in
            if full { throw CocoaError(.fileWriteOutOfSpace) }
            try CloudEnrollment.write(data, to: url)
        })
        _ = await gate.enroll(account: "account-a", resolve: { "account-a" })
        full = true
        let captured = event()
        gate.registerLocalEvent(captured)   // the disk is full: the binding is owed
        full = false
        gate.holdRestoredEvents([captured])   // the restore's rebuild is the next write
        _ = await gate.enroll(account: "account-a", resolve: { "account-a" })   // verified again once there is room
        let lease = try XCTUnwrap(gate.authorize(account: "account-a"))
        XCTAssertTrue(gate.authorizeUpload(event: captured, lease: lease), "bound to the account in force at capture")
        XCTAssertFalse(gate.uploadHistoryUnknown(for: captured), "not taken for a restored record")
    }

    // MARK: - Guards (green either side)

    /// A file a kill left at the rewrite's staging name: the checkpoint writes the journal again over it, with the line
    /// still needed, and nothing is left at the staging name.
    func testTheJournalsRewriteReplacesAFileAKillLeftAtItsStagingName() throws {
        try Data("left by a kill".utf8).write(to: try file(".events.journal.rewrite"))
        let store = EventStore(switchesForTesting: switches)
        let unsaved = try rewriteTheJournalWithOneLineLeft(store)
        XCTAssertEqual(try journalIDs(), [unsaved.id], "the journal written again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: try file(".events.journal.rewrite").path),
                       "nothing left at the staging name")
    }

    /// The restore's rebuild still holds a record that has no binding and owes none: its upload history is unknown, and
    /// it does not upload.
    func testTheRestoresRebuildStillHoldsARecordWithNoBinding() async throws {
        let gate = CloudEnrollment(file: try enrollmentFile(), authenticate: { _ in true })
        _ = await gate.enroll(account: "account-a", resolve: { "account-a" })
        let restored = event()   // from the backup: never registered here
        gate.holdRestoredEvents([restored])
        let lease = try XCTUnwrap(gate.authorize(account: "account-a"))
        XCTAssertFalse(gate.authorizeUpload(event: restored, lease: lease), "held")
        XCTAssertTrue(gate.uploadHistoryUnknown(for: restored), "its upload history unknown")
    }

    // MARK: - Helpers

    /// A long warm-up deadline: a held room check outlasts no deadline of the pipeline's.
    private static let heldTiming: EngineTiming = {
        var t = EngineCharacterizationTests.fastTiming
        t.warmUpDeadline = 5
        return t
    }()

    private static let sweepTiming: EngineTiming = {
        var t = EngineCharacterizationTests.fastTiming
        t.sweepWaitFloor = 0.05
        t.sweepWaitCeiling = 0.2
        return t
    }()

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let cloud: CloudExfiltrator
    }

    /// An engine with iCloud backup on, online, whose sweeps send through `sweepUploadForTesting` (as item 116's tests do).
    private func makeRig() -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.responseMode = .alert
        let store = EventStore(switchesForTesting: switches)
        let cloud = CloudExfiltrator(enrollment: CloudEnrollment(file: Self.rigEnrollmentFile(), authenticate: { _ in true }))
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming, thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        return Rig(engine: engine, store: store, cloud: cloud)
    }

    /// A checkpoint that retires one record's line while another's is still needed (its log write failed), so the journal
    /// is written again; returns the record whose line is left, once the checkpoint has tried.
    private func rewriteTheJournalWithOneLineLeft(_ store: EventStore) throws -> Event {
        let saved = motionEvent(), unsaved = motionEvent()
        store.add(saved)
        store.drainIOForTesting()   // its write landed; the checkpoint that retires its line comes later
        switches.logSaveFails = true
        store.add(unsaved)          // its line is in the journal, and its write fails
        store.drainIOForTesting()
        XCTAssertTrue(pump(until: { store.journalRewritesTriedForTesting > 0 }, timeout: 3), "the checkpoint wrote the journal again")
        return unsaved
    }

    /// The same, for a rewrite that is not to succeed: `prepare` runs once both lines are in the journal, before the checkpoint.
    /// Answers the two records.
    private func tryToRewriteTheJournal(_ store: EventStore, after prepare: () throws -> Void = {}) throws -> Set<UUID> {
        let saved = motionEvent(), unsaved = motionEvent()
        store.add(saved)
        store.drainIOForTesting()
        switches.logSaveFails = true
        store.add(unsaved)
        store.drainIOForTesting()
        try prepare()
        XCTAssertTrue(pump(until: { store.journalRewritesTriedForTesting > 0 }, timeout: 3), "the rewrite was tried - a control")
        return [saved.id, unsaved.id]
    }

    private static func rigEnrollmentFile() -> URL {
        (EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
    }

    private func event() -> Event { Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]) }

    private func enrollmentFile() throws -> URL {
        try root().appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("state.json")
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

    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
