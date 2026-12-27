//
//  Item252RoundETests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round e (the owner, 2026-11-17: "b", then "go"), from the full review of 1.14 (92) by three
//  agents. Four fixes, each red first. The journal: a damaged line that ended, its newline written, is said on Home
//  even when it is the last; only a last line with no newline after it, the torn one a power cut leaves, says nothing
//  (gpt6.2-astra-2). The settings first: the launch's recovery reads the stored settings before it writes, so the
//  record of an interruption recovered while backup is off stays on the phone for good (gpt6.2-astra-3). A shared
//  record's ZIP shows its own armed session's status entries and no others: one made after its session ended is shown
//  alone, and a session ends at its disarm, before the next arm, or before an entry the phone writes only while
//  disarmed (gpt6.2-astra-1, with item 243's fable-2). And a share's folder and ZIP take the evidence's own file
//  protection (mythos5.2's D). Written before the fixes: the named red tests fail at that commit; the guards pass on
//  both sides. A plain file with its read permission removed stands in for the sealed settings' canary, with UIKit's
//  answers given; a stand-in records the protection a share applies, which the Simulator does not keep.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item252RoundETests: XCTestCase {
    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated(unsafe) private var canaryFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated private var canary: URL { canaryFolder.appendingPathComponent("canary") }
    nonisolated private let scratch = FileManager.default.temporaryDirectory
        .appendingPathComponent("MalinoisItem252E-\(UUID().uuidString)", isDirectory: true)
    nonisolated private var media: URL { scratch.appendingPathComponent("Media", isDirectory: true) }
    nonisolated private var out: URL { scratch.appendingPathComponent("Out", isDirectory: true) }
    private let signedAt = TestApp.date(2026, 11, 17, 2, 0)

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem252E")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        canaryFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem252ECanary-" + UUID().uuidString, isDirectory: true)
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

    // MARK: - gpt6.2-astra-2: a damaged journal line that ended (red at the red commit)

    /// The app ended before the log's write, so the journal has the only copy of two motion records, and the second's
    /// line is damaged, its first byte changed and its newline written. The first comes back, the second cannot, and
    /// Home says the journal could not be read in full. At the red commit the last line was passed over whether or not
    /// it ended, and Home said nothing (gpt6.2-astra's probe).
    func testADamagedJournalLineThatEndedIsSaidOnHomeThoughItIsTheLast() throws {
        try plantLog([])
        let first = motionEvent(secondsAgo: 40), last = motionEvent(secondsAgo: 20)
        var data = try XCTUnwrap(EventStore.journalLine(for: first))
        var damaged = try XCTUnwrap(EventStore.journalLine(for: last))
        XCTAssertEqual(damaged.last, 0x0A, "a journal line ends with its newline")
        damaged[damaged.startIndex] = UInt8(ascii: "#")   // no longer JSON
        data.append(damaged)
        try data.write(to: file("events.journal"))
        let store = EventStore(protectedDataAvailable: { true })
        XCTAssertTrue(store.events.contains { $0.id == first.id }, "the line that reads is brought back")
        XCTAssertFalse(store.events.contains { $0.id == last.id }, "the damaged one cannot be")
        XCTAssertTrue(store.journalNotReadInFull, "a line that ended and does not decode is damage, the last one too")
        let shown = try home(store)
        XCTAssertTrue(shown.contains(HomeView.journalNotReadInFullNotice), "\(shown)")
    }

    /// A guard, green either side: a torn last line, with no newline after it, still says nothing.
    func testATornLastJournalLineStillSaysNothing() throws {
        try plantLog([])
        let first = motionEvent(secondsAgo: 40)
        var data = try XCTUnwrap(EventStore.journalLine(for: first))
        let next = try XCTUnwrap(EventStore.journalLine(for: motionEvent(secondsAgo: 20)))
        data.append(next.prefix(next.count / 2))
        try data.write(to: file("events.journal"))
        let store = EventStore(protectedDataAvailable: { true })
        XCTAssertTrue(store.events.contains { $0.id == first.id }, "the whole line brought back")
        XCTAssertFalse(store.journalNotReadInFull)
    }

    // MARK: - gpt6.2-astra-3: the settings read before the recovery writes (red at the red commit)

    /// The owner's settings say iCloud backup is off, and the installation is verified for its iCloud account. An arming
    /// countdown was interrupted, and a launch before the first unlock leaves the settings and the recovery both waiting.
    /// The app comes on screen, and its pass runs the recovery before the settings' own wait has ended. The record of
    /// the interrupted countdown stays on this phone for good, and when the owner later turns backup on, no sweep offers
    /// it. At the red commit the record was written while the settings still read as unknown: neither marked to stay on
    /// the phone nor held from the account, it went up once backup was on (gpt6.2-astra's probe).
    func testAnInterruptedCountdownRecoveredOnScreenBeforeTheSettingsAreReadStaysOnThePhone() async throws {
        let enrollment = try await verifiedEnrollment()
        UserDefaults.standard.set(true, forKey: MonitoringEngine.armingInProgressKey)   // a countdown the process died in
        let rig = try sealedLaunch(backup: false, enrollment: enrollment)
        let offered = Offered()
        rig.engine.sweepUploadForTesting = { event in offered.add(event.id); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        try theKeysArrive(rig)
        rig.engine.handleScenePhase(true)   // on screen, before the settings' own wait has ended
        let record = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armingInterrupted" },
                                   "the recovery wrote its record")
        XCTAssertEqual(record.keptLocal, true, "recorded while backup is off: it stays on this phone")
        XCTAssertTrue(enrollment.holdsForGood(record), "held from any account, for good")
        try await turnBackupOnLater(rig)
        XCTAssertFalse(offered.contains(record.id), "never sent, even once backup is on")
    }

    /// The same order through the recovery's own notice: an armed session the process died out of, the recovery run
    /// before the settings' wait has ended. The record of the interruption stays on this phone for good. At the red
    /// commit it was tied to the verified account and went up once backup was on.
    func testAnInterruptedSessionRecoveredBeforeTheSettingsAreReadStaysOnThePhone() async throws {
        let enrollment = try await verifiedEnrollment()
        UserDefaults.standard.set(0.5, forKey: MonitoringEngine.armedMarkerKey)   // an armed session the process died out of
        let rig = try sealedLaunch(backup: false, enrollment: enrollment)
        let offered = Offered()
        rig.engine.sweepUploadForTesting = { event in offered.add(event.id); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        try theKeysArrive(rig)
        rig.engine.runDeferredRecovery(appIsActive: false)   // the recovery's notice, before the settings' own
        let record = try XCTUnwrap(rig.store.events.first { $0.interrupted == true }, "the recovery wrote its record")
        XCTAssertEqual(record.keptLocal, true, "recorded while backup is off: it stays on this phone")
        XCTAssertTrue(enrollment.holdsForGood(record), "held from any account, for good")
        try await turnBackupOnLater(rig)
        XCTAssertFalse(offered.contains(record.id), "never sent, even once backup is on")
    }

    /// A guard, green either side: with the owner's backup on, the same order leaves the record tied to the verified
    /// account, and it goes up.
    func testWithBackupOnTheRecoveredRecordStillGoesUp() async throws {
        let enrollment = try await verifiedEnrollment()
        UserDefaults.standard.set(true, forKey: MonitoringEngine.armingInProgressKey)
        let rig = try sealedLaunch(backup: true, enrollment: enrollment)
        let offered = Offered()
        rig.engine.sweepUploadForTesting = { event in offered.add(event.id); return (.synced, nil) }
        defer { rig.engine.sweepUploadForTesting = nil }
        try theKeysArrive(rig)
        rig.engine.handleScenePhase(true)
        let record = try XCTUnwrap(rig.store.events.first { $0.stateChange == "armingInterrupted" },
                                   "the recovery wrote its record")
        rig.settings.resolveIfReadable()   // the settings' own wait ends, if it had not
        XCTAssertNotEqual(record.keptLocal, true, "recorded with backup on")
        XCTAssertNil(enrollment.uploadHoldReason(for: record), "tied to the verified account")
        let sent = await waitUntil(timeout: 4) { offered.contains(record.id) }
        XCTAssertTrue(sent, "it goes up")
    }

    // MARK: - gpt6.2-astra-1 and fable-2: the ZIP's window (red at the red commit)

    /// gpt6.2-astra's case: entries made after a clean disarm, a clock change, a PIN change, then backup turned off.
    /// Sharing any of them shows it alone; the clock change, of a kind written at any time, is alone because the disarm
    /// comes between it and the arm. At the red commit the window reached back across the disarm to the earlier
    /// session's arm, and on to the log's end.
    func testAnEntryMadeAfterACleanDisarmIsSharedAlone() {
        let arm = status(10, "armed"), stall = status(12, "motionStalled"), disarm = status(14, "disarmed")
        let clock = status(18, Event.clockChangeKind(seconds: -600))
        let pinChanged = status(20, "pinChanged"), backupOff = status(22, Event.backupOffKind)
        let log = [backupOff, pinChanged, clock, disarm, stall, arm]   // newest first, as the store orders them
        XCTAssertEqual(EvidenceExporter.watch(around: pinChanged, in: log), [], "the PIN change alone")
        XCTAssertEqual(EvidenceExporter.watch(around: backupOff, in: log), [], "backup turned off alone")
        XCTAssertEqual(EvidenceExporter.watch(around: clock, in: log), [], "a clock change made while disarmed alone")
        XCTAssertEqual(EvidenceExporter.watch(around: stall, in: log), [arm.id, disarm.id], "the session's own, as before")
    }

    /// Item 243's fable-2: a forced restart ended the session, so no disarm follows it, only the next launch's record of
    /// the interruption; then a PIN change and other entries made while disarmed. The trip's window ends with the
    /// interruption; the PIN change, and an entry made after it, are shown alone. At the red commit the trip's window ran
    /// on to the log's end, and the PIN change's reached back to the arm.
    func testAForcedRestartsSessionEndsBeforeTheEntriesWrittenOnlyWhileDisarmed() {
        let arm = status(10, "armed"), trip = trip(12), restarted = interruption(13, .rebooted)
        let pinChanged = status(20, "pinChanged"), setting = status(21, Event.protectionChangeKind("motion", on: false))
        let clock = status(22, Event.clockChangeKind(seconds: 300)), backupOff = status(23, Event.backupOffKind)
        let log = [backupOff, clock, setting, pinChanged, restarted, trip, arm]
        XCTAssertEqual(EvidenceExporter.watch(around: trip, in: log), [arm.id, restarted.id])
        XCTAssertEqual(EvidenceExporter.watch(around: pinChanged, in: log), [], "the PIN change alone")
        XCTAssertEqual(EvidenceExporter.watch(around: clock, in: log), [], "made after an entry written only while disarmed")
    }

    /// Every kind of entry the phone writes only while disarmed ends a session that had no disarm. At the red commit
    /// the window ran past each to the log's end.
    func testEachKindWrittenOnlyWhileDisarmedEndsTheSession() {
        let kinds = ["pinChanged", "settingsReset", "reinstalled", Event.backupOffKind, Event.backupOnKind, "reArmSkipped",
                     "armingCancelled", "armingInterrupted", Event.protectionChangeKind("motion", on: false),
                     Event.setAsideDeletedKind(Event.SetAsideDeleted(setAsideAt: signedAt, records: 2, mediaRemoved: 1,
                                                                     mediaLeft: false)),
                     Event.iCloudMediaPurgedKind(Event.ICloudMediaPurged(months: 6, events: 3, failed: false))]
        for kind in kinds {
            let arm = status(10, "armed"), trip = trip(12), restarted = interruption(13, .terminated)
            let after = status(20, kind)
            XCTAssertEqual(EvidenceExporter.watch(around: trip, in: [after, restarted, trip, arm]), [arm.id, restarted.id],
                           "\(kind) ends the session")
        }
    }

    /// An older record whose session's arm the limit retired: its window runs from the record itself, and ends before an
    /// entry written only while disarmed. At the red commit it ran on to the log's end.
    func testARecordWhoseArmWasRetiredStopsBeforeAnEntryWrittenOnlyWhileDisarmed() {
        let trip = trip(12), stall = status(13, "motionStalled"), pinChanged = status(20, "pinChanged")
        XCTAssertEqual(EvidenceExporter.watch(around: trip, in: [pinChanged, stall, trip]), [stall.id])
    }

    /// A guard, green either side: a lapse inside a session (the app sent to the background, then back) does not end
    /// it; a shared disarm ends its own session, and a shared arm starts its own, after an earlier session's disarm;
    /// another device's disarm is no boundary.
    func testALapseInsideASessionAndADisarmKeepTheirWindows() {
        let earlierDisarm = status(5, "disarmed")
        let arm = status(10, "armed"), lapse = interruption(11, .backgrounded)
        let resumed = status(12, Event.resumedKind(seconds: 40)), trip = trip(13), disarm = status(14, "disarmed")
        let pinChanged = status(20, "pinChanged")
        var mirroredDisarm = status(12, "disarmed")
        mirroredDisarm.sourceDevice = "Owner's iPad"
        let log = [pinChanged, disarm, trip, mirroredDisarm, resumed, lapse, arm, earlierDisarm]
        XCTAssertEqual(EvidenceExporter.watch(around: trip, in: log), [arm.id, lapse.id, resumed.id, disarm.id])
        XCTAssertEqual(EvidenceExporter.watch(around: disarm, in: log), [arm.id, lapse.id, resumed.id])
        XCTAssertEqual(EvidenceExporter.watch(around: arm, in: log), [lapse.id, resumed.id, disarm.id], "the arm itself")
    }

    /// gpt6.2-astra's probe, through a real export and the bundle's own check: the bundle of a PIN change made after a
    /// clean disarm shows the PIN change in full and every other record only as its hash. At the red commit all five
    /// records were shown in full.
    func testTheBundleOfAnEntryMadeAfterACleanDisarmShowsItAlone() async throws {
        let (signer, chain) = try makeSigner()
        let arm = status(10, "armed"), stall = status(12, "motionStalled"), disarm = status(14, "disarmed")
        let pinChanged = status(20, "pinChanged"), backupOff = status(22, Event.backupOffKind)
        let log = [backupOff, pinChanged, disarm, stall, arm]
        await signer.certifyIfNeeded(records: [])
        await signer.logWritten(generation: 1, events: log)
        let made = try await exporter(signer).folder(of: pinChanged, log: log, in: out)
        let bundle = try XCTUnwrap(made, "a bundle")
        let report = try EvidenceBundle.check(bundle, appID: TestApp.id, roots: [chain.rootDER])
        XCTAssertEqual(report.problems, [])
        let shown = Set(report.signatures.compactMap { line -> UUID? in
            if case .record(let revision)? = line.entry?.statement { return revision.id }
            return nil
        })
        XCTAssertEqual(shown, [pinChanged.id], "the PIN change alone, in full")
    }

    // MARK: - mythos5.2's D: a share's folder and ZIP take the evidence's protection (red at the red commit)

    /// Share of a signed record: its folder in the temporary folder, and the ZIP in it, are given the evidence's own
    /// protection, "complete unless open", the folder before anything is written in it. At the red commit they had the
    /// temporary folder's default, and nothing was applied.
    func testAnEvidenceZipAndItsFolderTakeTheEvidencesProtection() async throws {
        let applied = Offered()
        EvidenceExporter.shareProtectionForTesting = { applied.add(path: $0) }
        let (signer, _) = try makeSigner()
        let arm = status(10, "armed"), trip = trip(12), disarm = status(14, "disarmed")
        let log = [disarm, trip, arm]
        await signer.certifyIfNeeded(records: [])
        await signer.logWritten(generation: 1, events: log)
        let made = try await exporter(signer).bundle(of: trip, log: log)
        let zip = try XCTUnwrap(made, "a ZIP")
        XCTAssertEqual(applied.paths, [zip.deletingLastPathComponent().path, zip.path], "its folder, then its ZIP")
    }

    /// Share of a set-aside log: the same. At the red commit nothing was applied.
    func testASetAsideLogsZipAndItsFolderTakeTheEvidencesProtection() throws {
        let applied = Offered()
        EvidenceExporter.shareProtectionForTesting = { applied.add(path: $0) }
        let file = scratch.appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode([trip(1)]).write(to: file)
        let zip = try XCTUnwrap(SetAsideLogShare.zip(of: SetAsideLog(url: file), mediaDirectory: media,
                                                     temporaryDirectory: out))
        defer { SetAsideLogShare.remove(zip) }
        XCTAssertEqual(applied.paths, [zip.deletingLastPathComponent().path, zip.path], "its folder, then its ZIP")
    }

    /// A protection that cannot be applied makes no ZIP, and leaves no folder behind: the share goes on without it, as
    /// for a ZIP that could not be made. At the red commit the ZIP was made.
    func testAShareWhoseProtectionCannotBeAppliedMakesNoZip() async throws {
        EvidenceExporter.shareProtectionForTesting = { _ in throw CocoaError(.fileWriteNoPermission) }
        let (signer, _) = try makeSigner()
        let arm = status(10, "armed"), trip = trip(12), disarm = status(14, "disarmed")
        let log = [disarm, trip, arm]
        await signer.certifyIfNeeded(records: [])
        await signer.logWritten(generation: 1, events: log)
        var made: URL?
        do { made = try await exporter(signer).bundle(of: trip, log: log) } catch {}
        XCTAssertNil(made, "no ZIP")
        XCTAssertEqual(EvidenceExporter.leftoverFolders(in: out), [], "no folder left behind")
    }

    // MARK: - Helpers

    /// What a stand-in heard, across the tasks that call it.
    private final class Offered: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [UUID] = []
        private var heardPaths: [String] = []
        func add(_ id: UUID) { lock.lock(); ids.append(id); lock.unlock() }
        func add(path url: URL) { lock.lock(); heardPaths.append(url.path); lock.unlock() }
        func contains(_ id: UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return ids.contains(id) }
        var paths: [String] { lock.lock(); defer { lock.unlock() }; return heardPaths }
    }

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let phone: LockState
    }

    /// An installation verified for the account "owner".
    private func verifiedEnrollment() async throws -> CloudEnrollment {
        let enrollment = CloudEnrollment(file: Self.enrollmentFile(), authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        return enrollment
    }

    /// A launch before the first unlock: the owner's settings (backup as given) cannot be read yet, so they wait, and
    /// UIKit says locked, so the launch's recovery waits too. The event log can be read, so the recovery's record lands.
    private func sealedLaunch(backup: Bool, enrollment: CloudEnrollment) throws -> Rig {
        let owner = AppSettings(alarm: true)
        owner.cloudBackup = backup
        owner.gracePeriodSeconds = 0
        owner.requireGuidedAccess = false
        owner.responseMode = .alert
        owner.save()
        try Data("1".utf8).write(to: canary)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: canary.path)
        let settings = AppSettings.load()
        XCTAssertTrue(settings.awaitingUnlock, "the settings wait")
        settings.useProtectedDataAnswerForTesting { false }   // UIKit: locked
        let phone = LockState()
        let store = EventStore()
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "owner" }   // iCloud names the verified account
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: Self.sweepTiming,
                                                          protectedDataAvailable: { phone.unlocked }))
        engine.simulateConnectivityForTesting(online: true)
        engine.requiresCloudLeaseForTesting = true   // the sweep takes the real lease, and its check of each binding
        XCTAssertTrue(engine.launchRecoveryWaiting, "the recovery waits for the unlock")
        return Rig(engine: engine, store: store, settings: settings, phone: phone)
    }

    /// The phone is unlocked: the canary can be read and UIKit says so, but no notice has been delivered yet.
    private func theKeysArrive(_ rig: Rig) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
        rig.settings.useProtectedDataAnswerForTesting { true }
        rig.phone.unlocked = true
    }

    /// The settings' own wait ends (it had not, at the red commit), then the owner turns backup on, and a sweep runs.
    private func turnBackupOnLater(_ rig: Rig) async throws {
        rig.settings.resolveIfReadable()
        XCTAssertFalse(rig.settings.awaitingUnlock, "the settings read")
        XCTAssertFalse(rig.settings.cloudBackup, "the owner's backup is off")
        let quiet = await waitUntil(timeout: 4) { !rig.engine.pendingSweepActive }
        XCTAssertTrue(quiet, "no sweep running")
        rig.settings.cloudBackup = true
        await rig.engine.retryPendingSync()
        let over = await waitUntil(timeout: 4) { !rig.engine.pendingSweepActive }
        XCTAssertTrue(over, "the sweep ended")
    }

    /// Sweeps that wait a moment between passes, as round d4's tests' do.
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

    private func status(_ minute: Int, _ kind: String) -> Event {
        let start = TestApp.date(2026, 11, 17, 1, minute)
        return Event(startDate: start, endDate: start, triggeredSensors: [], stateChange: kind)
    }

    private func interruption(_ minute: Int, _ cause: InterruptionCause) -> Event {
        let start = TestApp.date(2026, 11, 17, 1, minute)
        return Event(startDate: start, endDate: start, triggeredSensors: [], interrupted: true,
                     interruptionCause: cause.rawValue)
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

    private func motionEvent(secondsAgo: TimeInterval) -> Event {
        let at = Date().addingTimeInterval(-secondsAgo)
        return Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .localOnly)
    }

    /// Home as shown over `store`.
    private func home(_ store: EventStore) throws -> [String] {
        let settings = AppSettings(alarm: true)
        let entitlements = ProEntitlements(resolvedAs: .free)
        let cloud = CloudExfiltrator()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return try shownOnScreen(HomeView()
            .environmentObject(engine).environmentObject(settings).environmentObject(cloud)
            .environmentObject(store).environmentObject(entitlements)).shown
    }

    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
