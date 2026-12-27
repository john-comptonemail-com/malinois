//
//  Item250RoundD3Tests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round d3 (the owner, 2026-11-17: "a"): what gpt6-astra's look at round d2 found, checked in the code
//  at d2e799f9 first, with the two older paths of its shape found while checking it. Once a reload that waited for the
//  unlock has read the event log, what of this phone's is waiting to go up is sent with no other trigger: after a reset
//  found while the reading waited, when no record went from uploaded to waiting (GPT-6-d2.1), and with no reset at all
//  (the case behind it), and after a sweep already running; the iCloud-copies check's re-upload is sent after a
//  sweep that was running when it re-queued (found while checking GPT-6-d2.1, the shape of GPT-6-d.2); a capture owing
//  iCloud's answer before it is marked lost is asked for once the reload has read the log. Written before the fix: the
//  first five fail at that commit; the guard passes on both sides. A plain file with its read permission removed stands
//  in for a sealed one, with UIKit's answer given; a sweep held in its upload stands in for one that takes time.
//

import XCTest
import Combine
@testable import Malinois

@MainActor
final class Item250RoundD3Tests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem250D3")
    }

    override func tearDown() {
        Self.unsealTheStoresFiles()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - GPT-6-d2.1: a reset found while the reading waits, and a log whose records had not all gone up (red)

    /// A record of this phone's in the log that had not finished going up (a capture partly uploaded); the phone locked,
    /// so the launch's reading waits. iCloud's protected data is reset meanwhile, and the sweep the reset asks runs and
    /// ends with nothing of the log's in memory. At the unlock the reload re-queues the record in a new generation and,
    /// though no record went from uploaded to waiting, it goes up with no other trigger. At the red commit no sweep was
    /// asked: the count was 0.
    func testTheLogsWaitingRecordGoesUpAfterAResetFoundWhileTheReadingWaited() async throws {
        var waiting = motionEvent()
        waiting.uploadedMedia = ["primary"]   // partly uploaded: a receipt noted, the record not marked uploaded
        try plantLog([waiting])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let rig = makeRig(store: EventStore(protectedDataAvailable: { phone.unlocked }))
        XCTAssertFalse(rig.store.acceptsWrites, "the reading waits")
        try? await Task.sleep(nanoseconds: 200_000_000)   // the launch's sweep finds no iCloud and ends
        var offered: [Event] = []
        rig.engine.sweepUploadForTesting = { event in offered.append(event); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        var started = 0
        let heard = rig.engine.$pendingSweepActive.sink { if $0 { started += 1 } }
        defer { heard.cancel() }
        rig.cloud.noteEncryptedDataResetForTesting()   // iCloud says its protected data was reset
        rig.engine.handleEncryptedDataResetIfNeeded()  // its sweep runs over what is in memory: nothing of the log's
        let ended = await waitUntil(timeout: 2) { started == 1 && !rig.engine.pendingSweepActive }
        XCTAssertTrue(ended, "the reset's sweep ran and ended before the unlock")
        XCTAssertTrue(offered.isEmpty, "it had nothing to send")
        unlock(phone)
        let read = await waitUntil(timeout: 3) { rig.store.acceptsWrites }
        XCTAssertTrue(read, "the log read")
        let sent = await waitUntil(timeout: 3) { offered.contains { $0.id == waiting.id } }
        XCTAssertTrue(sent, "sent with no other trigger")
        if let copy = offered.first(where: { $0.id == waiting.id }) {
            XCTAssertEqual(copy.receiptEpoch, 1, "in the reset's new generation")
            XCTAssertNil(copy.uploadedMedia, "its old receipt voided")
        }
    }

    // MARK: - The case behind GPT-6-d2.1, with no reset (red)

    /// The same log and lock, with no reset: the launch's sweep saw none of the log's records, and the unlock brings no
    /// trigger of its own. Once the reload has read the log, its record that had not gone up goes up with no other
    /// trigger. At the red commit nothing asked for a sweep: it waited for the next foreground, reconnection or retry.
    func testTheLogsWaitingRecordGoesUpOnceTheUnlocksReloadHasReadIt() async throws {
        var waiting = motionEvent()
        waiting.uploadedMedia = ["primary"]
        try plantLog([waiting])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let rig = makeRig(store: EventStore(protectedDataAvailable: { phone.unlocked }))
        try? await Task.sleep(nanoseconds: 200_000_000)   // the launch's sweep finds no iCloud and ends
        var offered: [UUID] = []
        rig.engine.sweepUploadForTesting = { event in offered.append(event.id); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        unlock(phone)
        let read = await waitUntil(timeout: 3) { rig.store.acceptsWrites }
        XCTAssertTrue(read, "the log read")
        let sent = await waitUntil(timeout: 3) { offered.contains(waiting.id) }
        XCTAssertTrue(sent, "sent with no other trigger")
    }

    /// A sweep is sending what was made while the reading waited when the unlock's reload reads the log: that sweep chose
    /// its records before, and ends with no failure. The log's record that had not gone up is sent once it ends, with no
    /// other trigger. At the red commit nothing asked for a sweep at the unlock.
    func testTheLogsWaitingRecordGoesUpAfterASweepThatWasAlreadyRunning() async throws {
        let waiting = motionEvent()
        try plantLog([waiting])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let rig = makeRig(store: EventStore(protectedDataAvailable: { phone.unlocked }))
        try? await Task.sleep(nanoseconds: 200_000_000)   // the launch's sweep finds no iCloud and ends
        let meanwhile = motionEvent()
        rig.store.add(meanwhile)                          // made while the reading waits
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
        XCTAssertTrue(running, "a sweep is running, its records chosen")
        unlock(phone)
        let read = await waitUntil(timeout: 3) { rig.store.acceptsWrites }
        XCTAssertTrue(read, "the log read while the sweep runs")
        XCTAssertFalse(offered.contains(waiting.id), "not the running sweep's")
        try? await Task.sleep(nanoseconds: 100_000_000)   // the reload's request meets the running sweep
        release = true
        await sweep.value
        let sent = await waitUntil(timeout: 4) { offered.contains(waiting.id) }
        XCTAssertTrue(sent, "sent once the running sweep ended")
    }

    /// The log's record of this phone's is uploaded, but its capture was discarded by the byte limit with no note of its
    /// file landing, so the next sweep asks iCloud before marking it lost (item 166): after a launch while the phone is
    /// locked, once the reload has read the log, a sweep is asked for that answer with no other trigger. At the red commit
    /// nothing asked.
    func testACaptureOwingICloudsAnswerIsAskedForOnceTheUnlocksReloadHasReadIt() async throws {
        let enrollment = try await verifiedEnrollment("owner")
        var capture = incident(secondsAgo: 60)
        capture.mediaDiscardUnchecked = true
        enrollment.registerLocalEvent(capture)
        try plantLog([capture])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let rig = makeRig(store: EventStore(protectedDataAvailable: { phone.unlocked }), enrollment: enrollment)
        rig.engine.sweepUploadForTesting = { _ in (.synced, nil) }   // no lease: the sweep's start is what is looked for
        defer { rig.engine.sweepUploadForTesting = nil }
        try? await Task.sleep(nanoseconds: 200_000_000)   // the launch's sweep: nothing of the log's in memory
        let ended = await waitUntil(timeout: 3) { !rig.engine.pendingSweepActive }
        XCTAssertTrue(ended, "no sweep running before the unlock")
        var started = 0
        let heard = rig.engine.$pendingSweepActive.sink { if $0 { started += 1 } }
        defer { heard.cancel() }
        unlock(phone)
        let read = await waitUntil(timeout: 3) { rig.store.acceptsWrites }
        XCTAssertTrue(read, "the log read")
        XCTAssertEqual(rig.engine.discardChecksOwed, 1, "its check owed")
        let asked = await waitUntil(timeout: 3) { started >= 1 }
        XCTAssertTrue(asked, "a sweep asked, with no other trigger")
    }

    // MARK: - The iCloud-copies check's re-upload during a sweep (found while checking GPT-6-d2.1; red)

    /// The launch's sweep is sending a record when the iCloud-copies check finds this phone's copies deleted, in the
    /// account this installation is verified for, and re-queues the records bound to it: that sweep chose its records
    /// before, and ends with no failure. The records re-queued are sent once it ends, with no other trigger. At the red
    /// commit the check's request was turned away by the running sweep.
    func testRecordsTheCopiesCheckRequeuesDuringASweepAreSentWithoutAnotherTrigger() async throws {
        let enrollment = try await verifiedEnrollment("owner")
        let store = EventStore()
        let uploaded = (1...5).map { incident(secondsAgo: Double($0) * 60) }
        let meanwhile = motionEvent()
        add(Array(uploaded.reversed()) + [meanwhile], to: store, boundBy: enrollment)
        let rig = makeRig(store: store, enrollment: enrollment)
        var release = false
        var offered: [UUID] = []
        rig.engine.sweepUploadForTesting = { event in   // set before the launch's sweep runs: it is the one held
            offered.append(event.id)
            while !release { try? await Task.sleep(nanoseconds: 10_000_000) }
            return (.synced, nil)
        }
        defer { rig.engine.sweepUploadForTesting = nil }
        let running = await waitUntil(timeout: 2) { offered.contains(meanwhile.id) }
        XCTAssertTrue(running, "the launch's sweep is running, its records chosen")
        rig.engine.cloudAccountForTesting = "owner"
        rig.engine.cloudPresenceForTesting = { _ in [] }   // iCloud has none of this phone's copies
        await rig.engine.checkCloudCopies()
        rig.engine.cloudPresenceForTesting = { names in Set(names) }   // the launch's own check, after its pull: all there
        let requeued = uploaded.allSatisfy { record in
            rig.store.events.first { $0.id == record.id }?.cloudSyncState == .pending
        }
        XCTAssertTrue(requeued, "re-queued")
        XCTAssertFalse(uploaded.contains { offered.contains($0.id) }, "not the running sweep's")
        try? await Task.sleep(nanoseconds: 100_000_000)   // the check's request meets the running sweep
        release = true
        let sent = await waitUntil(timeout: 4) { uploaded.allSatisfy { offered.contains($0.id) } }
        XCTAssertTrue(sent, "sent once the running sweep ended")
    }

    // MARK: - Guard: a reload with nothing waiting asks for no sweep (passes on both sides)

    /// The unlock's reload reads a log whose only record of this phone's is uploaded: no sweep is asked, since a sweep's
    /// first pass makes an identity lookup, here for nothing. At the red commit nothing was asked at the unlock at all.
    func testAReloadWithNothingWaitingAsksForNoSweep() async throws {
        try plantLog([incident(secondsAgo: 60)])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let rig = makeRig(store: EventStore(protectedDataAvailable: { phone.unlocked }))
        try? await Task.sleep(nanoseconds: 200_000_000)   // the launch's sweep finds no iCloud and ends
        let ended = await waitUntil(timeout: 2) { !rig.engine.pendingSweepActive }
        XCTAssertTrue(ended, "no sweep running before the unlock")
        var started = 0
        let heard = rig.engine.$pendingSweepActive.sink { if $0 { started += 1 } }
        defer { heard.cancel() }
        unlock(phone)
        let read = await waitUntil(timeout: 3) { rig.store.acceptsWrites }
        XCTAssertTrue(read, "the log read")
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(started, 0, "no sweep asked")
    }

    // MARK: - Helpers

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

    /// An engine over `store` with iCloud backup on, online, whose sweeps send through `sweepUploadForTesting` (as item
    /// 116's tests do); `enrollment` when the test needs an installation verified for an account.
    private func makeRig(store: EventStore, enrollment: CloudEnrollment? = nil) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.responseMode = .alert
        let cloud = CloudExfiltrator(enrollment: enrollment
            ?? CloudEnrollment(file: Self.rigEnrollmentFile(), authenticate: { _ in true }))
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming, thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        return Rig(engine: engine, store: store, cloud: cloud)
    }

    private static func rigEnrollmentFile() -> URL {
        (EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
    }

    /// An installation verified for `account`, as Settings' verification leaves it (item 152's lead 13).
    private func verifiedEnrollment(_ account: String) async throws -> CloudEnrollment {
        let enrollment = CloudEnrollment(file: Self.rigEnrollmentFile(), authenticate: { _ in true })
        let verified = await enrollment.enroll(account: account, resolve: { account })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        return enrollment
    }

    /// Records the events as the engine does: bound to the installation's account as each is recorded, then logged.
    private func add(_ events: [Event], to store: EventStore, boundBy enrollment: CloudEnrollment) {
        for event in events {
            enrollment.registerLocalEvent(event)
            store.add(event)
        }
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

    /// A motion record of this phone's that has not gone up.
    private func motionEvent() -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending)
    }

    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
