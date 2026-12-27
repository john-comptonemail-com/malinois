//
//  Item250RoundD4Tests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round d4 (the owner, 2026-11-17: "a" on gpt6-astra's look at round d3): no request for a sweep is
//  lost, and none runs for nothing. A request that comes while a sweep runs is owed one more sweep after it, which runs
//  only when something is still waiting to go up (GPT-6-d3.2: Verify iCloud access while a sweep for the account
//  verified before runs; the same for any plain request, the foreground's among them). The settings read after a wait
//  ask with the same condition as the end of the event log's wait, so whichever comes last asks (GPT-6-d3.1: the
//  "backup turned off" entry when the log is read first). A record held for good, bound to no account, is not counted
//  as waiting (GPT-6-d3.3). And the two older paths the second inventory found: the record of an interrupted armed
//  session that a launch's recovery writes at the unlock is sent with no other trigger; a launch while the phone was
//  locked makes its iCloud-copies check once the log is read. Written before the fix: the six named red fail at that
//  commit; the two guards pass on both sides. Plain files with their read permission removed stand in for sealed ones
//  (the event log and the settings' canary), with UIKit's answers given; a sweep held in its upload stands in for one
//  that takes time.
//

import XCTest
import Combine
@testable import Malinois

@MainActor
final class Item250RoundD4Tests: XCTestCase {
    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated private var canary: URL { canaryFolder.appendingPathComponent("canary") }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem250D4")
        let defaults = UserDefaults.standard
        savedSettings = defaults.data(forKey: Self.settingsKey)
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem250D4Canary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: canaryFolder, withIntermediateDirectories: true)
        AppSettings.canaryURLOverrideForTesting = canary
    }

    override func tearDown() {
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) }
        else { defaults.removeObject(forKey: Self.settingsKey) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
        try? FileManager.default.removeItem(at: canaryFolder)
        AppSettings.canaryURLOverrideForTesting = nil
        Self.unsealTheStoresFiles()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - GPT-6-d3.1: the settings read after the log (red at the red commit)

    /// A launch before the first unlock: the event log and the settings both wait, and the settings say iCloud backup is
    /// off. The log, whose "backup turned off" entry had not gone up, is read first, while the settings still wait;
    /// then the settings are read. The entry, which goes up with backup off, is sent with no other trigger. At the red
    /// commit the end of the log's wait found every record refused (the settings unread) and the settings, read with
    /// backup off, asked for nothing.
    func testTheBackupOffEntryGoesUpWhenTheLogIsReadBeforeTheSettings() async throws {
        let entry = backupOffEntry()
        let rig = try sealedBackupOffLaunch(with: entry)
        try? await Task.sleep(nanoseconds: 200_000_000)   // the launch's sweep: nothing it may send
        var offered: [UUID] = []
        rig.engine.sweepUploadForTesting = { event in offered.append(event.id); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        Self.unsealTheStoresFiles()                        // the log first: the settings' canary still sealed
        rig.phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let read = await waitUntil(timeout: 3) { rig.store.acceptsWrites }
        XCTAssertTrue(read, "the log read")
        XCTAssertTrue(rig.settings.awaitingUnlock, "the settings still wait")
        try unsealTheCanary(rig)                            // then the settings, at the app's next signal
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        let resolved = await waitUntil(timeout: 3) { !rig.settings.awaitingUnlock }
        XCTAssertTrue(resolved, "the settings read")
        XCTAssertFalse(rig.settings.cloudBackup, "backup off, as the owner left it")
        let sent = await waitUntil(timeout: 3) { offered.contains(entry.id) }
        XCTAssertTrue(sent, "sent with no other trigger")
    }

    /// The other order, the settings read before the log: the end of the log's wait sees them read and sends the entry.
    /// Passes on both sides: round d3 handled this order.
    func testTheBackupOffEntryGoesUpWhenTheSettingsAreReadBeforeTheLog() async throws {
        let entry = backupOffEntry()
        let rig = try sealedBackupOffLaunch(with: entry)
        try? await Task.sleep(nanoseconds: 200_000_000)
        var offered: [UUID] = []
        rig.engine.sweepUploadForTesting = { event in offered.append(event.id); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        try unsealTheCanary(rig)                            // the settings first: the log still sealed
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        let resolved = await waitUntil(timeout: 3) { !rig.settings.awaitingUnlock }
        XCTAssertTrue(resolved, "the settings read")
        XCTAssertFalse(rig.store.acceptsWrites, "the log still waits")
        Self.unsealTheStoresFiles()
        rig.phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let read = await waitUntil(timeout: 3) { rig.store.acceptsWrites }
        XCTAssertTrue(read, "the log read")
        let sent = await waitUntil(timeout: 3) { offered.contains(entry.id) }
        XCTAssertTrue(sent, "sent with no other trigger")
    }

    // MARK: - GPT-6-d3.2: a request while a sweep runs (red at the red commit)

    /// Verify iCloud access while a sweep runs that chose its records before a record became sendable: the sweep ends
    /// with no failure, and the record is sent after it with no other trigger. At the red commit Verify's request was
    /// turned away by the running sweep.
    func testARecordVerifyMakesSendableGoesUpAfterASweepAlreadyRunning() async {
        let rig = makeRig()
        try? await Task.sleep(nanoseconds: 200_000_000)   // the launch's sweep finds no iCloud and ends
        let running = motionEvent()
        rig.store.add(running)
        let held = HeldSweep(rig.engine)
        let sweep = Task { await rig.engine.retryPendingSync() }
        let started = await waitUntil(timeout: 2) { held.offered.contains(running.id) }
        XCTAssertTrue(started, "a sweep is running, its records chosen")
        let later = motionEvent()
        rig.store.add(later)                               // sendable now, outside the running sweep's choice
        let verified = Task { await rig.engine.cloudAccessVerified() }
        try? await Task.sleep(nanoseconds: 100_000_000)   // Verify's request meets the running sweep
        held.release()
        await sweep.value
        let sent = await waitUntil(timeout: 4) { held.offered.contains(later.id) }
        XCTAssertTrue(sent, "sent after the running sweep, with no other trigger")
        verified.cancel()
    }

    /// Any plain request, as the foreground's, the reconnection's or the Event Log's: the same.
    func testAPlainRequestWhileASweepRunsIsOwedASweepAfterIt() async {
        let rig = makeRig()
        try? await Task.sleep(nanoseconds: 200_000_000)
        let running = motionEvent()
        rig.store.add(running)
        let held = HeldSweep(rig.engine)
        let sweep = Task { await rig.engine.retryPendingSync() }
        let started = await waitUntil(timeout: 2) { held.offered.contains(running.id) }
        XCTAssertTrue(started, "a sweep is running, its records chosen")
        let later = motionEvent()
        rig.store.add(later)
        await rig.engine.retryPendingSync()                // returns at once: a sweep runs
        held.release()
        await sweep.value
        let sent = await waitUntil(timeout: 4) { held.offered.contains(later.id) }
        XCTAssertTrue(sent, "sent after the running sweep, with no other trigger")
    }

    /// A request while a sweep runs whose records that sweep sends: nothing is still waiting when it ends, and no other
    /// sweep runs (no identity lookup for nothing). Passes on both sides: at the red commit the request was turned away.
    func testARequestWhileASweepRunsAddsNoSweepWhenNothingIsLeftWaiting() async {
        let rig = makeRig()
        try? await Task.sleep(nanoseconds: 200_000_000)
        let running = motionEvent()
        rig.store.add(running)
        let held = HeldSweep(rig.engine)
        var started = 0
        let heard = rig.engine.$pendingSweepActive.sink { if $0 { started += 1 } }
        defer { heard.cancel() }
        let sweep = Task { await rig.engine.retryPendingSync() }
        let chose = await waitUntil(timeout: 2) { held.offered.contains(running.id) }
        XCTAssertTrue(chose, "a sweep is running, its records chosen")
        await rig.engine.retryPendingSync()                // a trigger with nothing new
        held.release()
        await sweep.value
        try? await Task.sleep(nanoseconds: 300_000_000)   // room for any further sweep
        XCTAssertEqual(started, 1, "one sweep: nothing was left waiting")
    }

    // MARK: - GPT-6-d3.3: a record held for good (red at the red commit)

    /// The log's only record of this phone's was recorded before the installation was verified: it is bound to no
    /// account, for good, and never goes up. Once the unlock's reload has read the log, no sweep is asked for it. At
    /// the red commit the end of the wait counted it as waiting, and a sweep made an identity lookup for nothing.
    func testARecordHeldForGoodAsksForNoSweepOnceTheLogIsRead() async throws {
        let enrollment = CloudEnrollment(file: Self.rigEnrollmentFile(), authenticate: { _ in true })
        let held = motionEvent()
        enrollment.registerLocalEvent(held)                // before any verification: held, tied to no account
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        try plantLog([held])
        Self.seal(try file("events.json"))
        let phone = LockState()
        let rig = makeRig(store: EventStore(protectedDataAvailable: { phone.unlocked }), enrollment: enrollment)
        try? await Task.sleep(nanoseconds: 200_000_000)
        let ended = await waitUntil(timeout: 3) { !rig.engine.pendingSweepActive }
        XCTAssertTrue(ended, "no sweep running before the unlock")
        var started = 0
        let heard = rig.engine.$pendingSweepActive.sink { if $0 { started += 1 } }
        defer { heard.cancel() }
        unlock(phone)
        let read = await waitUntil(timeout: 3) { rig.store.acceptsWrites }
        XCTAssertTrue(read, "the log read")
        XCTAssertEqual(rig.store.events.first { $0.id == held.id }?.cloudSyncState, .pending, "never sent: it waits")
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(started, 0, "no sweep asked for a record that can never go up")
    }

    // MARK: - The inventory's older paths (red at the red commit)

    /// An armed session the process died out of, and a launch while the phone was locked: the recovery waits for the
    /// unlock, and then writes the record of the interruption. The installation is verified for its iCloud account, so
    /// the record is tied to it and is one to send: it is sent with no other trigger. At the red commit only its fact was
    /// pushed, which never marks it sent, and it waited for the next foreground. Corrected after chain d5: written as
    /// first, on an installation never verified, the record was held for good, tied to no account, and rightly asked for
    /// no sweep (`holdsForGood`), so the test's premise, not the fix, was wrong.
    func testTheRecordOfAnInterruptedSessionWrittenAtTheUnlockGoesUp() async throws {
        let defaults = UserDefaults.standard
        let marker = defaults.object(forKey: MonitoringEngine.armedMarkerKey)
        defer {
            if let marker { defaults.set(marker, forKey: MonitoringEngine.armedMarkerKey) }
            else { defaults.removeObject(forKey: MonitoringEngine.armedMarkerKey) }
        }
        let enrollment = CloudEnrollment(file: Self.rigEnrollmentFile(), authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        defaults.set(0.5, forKey: MonitoringEngine.armedMarkerKey)   // an armed session the process died out of
        let phone = LockState()
        let rig = makeRig(enrollment: enrollment, protectedDataAvailable: { phone.unlocked })
        try? await Task.sleep(nanoseconds: 200_000_000)
        let quiet = await waitUntil(timeout: 5) { !rig.engine.pendingSweepActive }
        XCTAssertTrue(quiet, "the launch's sweep is over")
        XCTAssertFalse(rig.store.events.contains { $0.interrupted == true }, "no record yet: the recovery waits")
        var offered: [Event] = []
        rig.engine.sweepUploadForTesting = { event in offered.append(event); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        phone.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let written = await waitUntil(timeout: 3) { rig.store.events.contains { $0.interrupted == true } }
        XCTAssertTrue(written, "the recovery wrote the record at the unlock")
        if let record = rig.store.events.first(where: { $0.interrupted == true }) {
            XCTAssertNil(enrollment.uploadHoldReason(for: record), "tied to the verified account: one to send")
        }
        let sent = await waitUntil(timeout: 3) { offered.contains { $0.interrupted == true } }
        XCTAssertTrue(sent, "sent with no other trigger")
    }

    /// A launch while the phone was locked: its iCloud-copies check had none of the log's records to look for. Once the
    /// unlock's reload has read the log, the check asks iCloud for them. At the red commit no check followed until the
    /// next launch.
    func testALaunchWhileLockedMakesItsCopiesCheckOnceTheLogIsRead() async throws {
        let enrollment = CloudEnrollment(file: Self.rigEnrollmentFile(), authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        let uploaded = (1...5).map { incident(secondsAgo: Double($0) * 60) }
        for record in uploaded { enrollment.registerLocalEvent(record) }
        try plantLog(uploaded)
        Self.seal(try file("events.json"))
        let phone = LockState()
        let rig = makeRig(store: EventStore(protectedDataAvailable: { phone.unlocked }), enrollment: enrollment)
        var pullStarted = false, pullEnded = false
        let pullHeard = rig.engine.$cloudRestoreInProgress.sink { if $0 { pullStarted = true } else if pullStarted { pullEnded = true } }
        defer { pullHeard.cancel() }
        let pulled = await waitUntil(timeout: 15) { pullEnded && !rig.engine.pendingSweepActive }
        XCTAssertTrue(pulled, "the launch's pull, whose own check ran while the log waited, is over")
        var asked: [[String]] = []
        rig.engine.cloudAccountForTesting = "owner"
        rig.engine.cloudPresenceForTesting = { names in asked.append(names); return [] }   // iCloud has none of them
        rig.engine.sweepUploadForTesting = { _ in (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        await rig.engine.checkCloudCopies()               // as the launch's pull does, while the log waits
        XCTAssertTrue(asked.isEmpty, "nothing of the log's to look for while it waits")
        unlock(phone)
        let read = await waitUntil(timeout: 3) { rig.store.acceptsWrites }
        XCTAssertTrue(read, "the log read")
        let checked = await waitUntil(timeout: 3) { !asked.isEmpty }
        XCTAssertTrue(checked, "iCloud asked for the log's records once the log was read")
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
        let settings: AppSettings
        let phone: LockState
    }

    /// The upload seam held until the test releases it, noting what it is offered.
    @MainActor private final class HeldSweep {
        var offered: [UUID] = []
        private var released = false
        init(_ engine: MonitoringEngine) {
            engine.sweepUploadForTesting = { [unowned self] event in
                offered.append(event.id)
                while !released { try? await Task.sleep(nanoseconds: 10_000_000) }
                return (.synced, nil)
            }
        }
        func release() { released = true }
    }

    /// An engine with iCloud backup on, online, whose sweeps send through `sweepUploadForTesting` (as item 116's tests do).
    private func makeRig(store: EventStore = EventStore(), enrollment: CloudEnrollment? = nil,
                         settings: AppSettings? = nil, phone: LockState = LockState(),
                         protectedDataAvailable: (@MainActor () -> Bool)? = nil) -> Rig {
        let settings = settings ?? {
            let fresh = AppSettings(alarm: true)
            fresh.gracePeriodSeconds = 0
            fresh.requireGuidedAccess = false
            fresh.responseMode = .alert
            return fresh
        }()
        let cloud = CloudExfiltrator(enrollment: enrollment
            ?? CloudEnrollment(file: Self.rigEnrollmentFile(), authenticate: { _ in true }))
        let engine: MonitoringEngine
        if let protectedDataAvailable {
            engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming,
                                                          protectedDataAvailable: protectedDataAvailable))
        } else {
            engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming, thermalState: { .nominal }))
        }
        engine.simulateConnectivityForTesting(online: true)
        return Rig(engine: engine, store: store, settings: settings, phone: phone)
    }

    /// A launch before the first unlock with the owner's settings saying backup is off: the settings' canary and the
    /// log are sealed, the log's "backup turned off" entry not yet sent, and UIKit says locked to both.
    private func sealedBackupOffLaunch(with entry: Event) throws -> Rig {
        let owner = AppSettings(alarm: true)
        owner.cloudBackup = false
        owner.gracePeriodSeconds = 0
        owner.requireGuidedAccess = false
        owner.save()
        try Data("1".utf8).write(to: canary)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: canary.path)
        try plantLog([entry])
        Self.seal(try file("events.json"))
        let settings = AppSettings.load()
        XCTAssertTrue(settings.awaitingUnlock, "the settings wait")
        settings.useProtectedDataAnswerForTesting { false }   // UIKit: locked
        let phone = LockState()
        let rig = makeRig(store: EventStore(protectedDataAvailable: { phone.unlocked }), settings: settings, phone: phone)
        XCTAssertFalse(rig.store.acceptsWrites, "the log waits")
        return rig
    }

    private func unsealTheCanary(_ rig: Rig) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
        rig.settings.useProtectedDataAnswerForTesting { true }   // UIKit: unlocked
    }

    /// The entry turning iCloud backup off writes, not yet sent: the one record that goes up with backup off.
    private func backupOffEntry() -> Event {
        let at = Date().addingTimeInterval(-60)
        return Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending,
                     stateChange: Event.backupOffKind)
    }

    private static func rigEnrollmentFile() -> URL {
        (EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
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

    /// The keys arrive and UIKit says so: every sealed file of the store's can be read again, and the notice is posted.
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
