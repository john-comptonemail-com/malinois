//
//  Item265OwnerToldRig.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3 (what the owner is told; docs/design/owner-told.md): the phone its tests share. A Pro
//  installation verified for "account-a", Cross-device alerts and backup on, online, with iCloud's answers stood in:
//  each save attempt's records are noted and answered as the test says, and a save may be held until the test opens
//  it; the ARM tap's check's save and delete are noted and answered on their own.
//

import CloudKit
import UIKit
import XCTest
@testable import Malinois

/// Holds whoever waits at it until the test opens it: every waiter, since a phone's own work may ask the same stand-in.
final class Item265Gate: @unchecked Sendable {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private(set) var waiting = false
    private(set) var opened = false

    @MainActor func wait() async {
        guard !opened else { return }
        waiting = true
        await withCheckedContinuation { self.continuations.append($0) }
    }

    @MainActor func open() {
        opened = true
        let held = continuations
        continuations.removeAll()
        held.forEach { $0.resume() }
    }
}

/// Every save attempt the uploader made through its shared save, and the answer each got.
@MainActor
final class Item265Saves {
    /// Each attempt's record names, in order.
    private(set) var attempts: [[String]] = []
    /// The names whose save went through, in order.
    private(set) var landed: [String] = []
    /// The answer for a record: nil lands it.
    var answer: (CKRecord) -> Error? = { _ in nil }
    /// A gate a record's save waits at before it is answered; nil for none.
    var gate: (CKRecord) -> Item265Gate? = { _ in nil }

    func save(_ records: [CKRecord]) async throws {
        attempts.append(records.map(\.recordID.recordName))
        for record in records {
            if let gate = gate(record) { await gate.wait() }
            if let error = answer(record) { throw error }
        }
        landed += records.map(\.recordID.recordName)
    }

    /// The names attempted that begin with `prefix`, once per attempt.
    func attempted(_ prefix: String) -> [String] { attempts.flatMap { $0 }.filter { $0.hasPrefix(prefix) } }
    /// The names landed that begin with `prefix`.
    func landed(_ prefix: String) -> [String] { landed.filter { $0.hasPrefix(prefix) } }
    /// Forgets what was attempted and landed so far.
    func reset() {
        attempts = []
        landed = []
    }
}

/// The account's alerts, as they are saved: one that forgot them would have Malinois say that somebody turned them off.
@MainActor
final class Item265Alerts {
    private(set) var there: [CKSubscription] = []

    func keep(_ alert: CKSubscription) -> Bool {
        there.removeAll { $0.subscriptionID == alert.subscriptionID }
        there.append(alert)
        return true
    }
}

/// The ARM tap's check's saves and deletes (part 3), each noted, answered and held as the test says.
@MainActor
final class Item265Checks {
    /// Each save submitted: the record's name and the operation's save policy.
    private(set) var saved: [(name: String, policy: CKModifyRecordsOperation.RecordSavePolicy)] = []
    /// Each delete submitted, by name.
    private(set) var deleted: [String] = []
    /// The save's answer: nil lands it.
    var answer: Error?
    /// A gate the save waits at before it is answered.
    var saveGate: Item265Gate?
    /// A gate the delete waits at before it is answered.
    var deleteGate: Item265Gate?
    /// Called when a save is submitted, before its gate (a test changes the phone there).
    var onSave: (() -> Void)?
    /// Called as the save answers, after its gate.
    var onAnswered: (() -> Void)?

    func save(_ record: CKRecord, _ policy: CKModifyRecordsOperation.RecordSavePolicy) async throws {
        saved.append((record.recordID.recordName, policy))
        onSave?()
        if let saveGate { await saveGate.wait() }
        onAnswered?()
        if let answer { throw answer }
    }

    func delete(_ name: String) async -> Bool {
        deleted.append(name)
        if let deleteGate { await deleteGate.wait() }
        return true
    }
}

/// One phone of the group's tests.
@MainActor
struct Item265Phone {
    let engine: MonitoringEngine
    let store: EventStore
    let settings: AppSettings
    let cloud: CloudExfiltrator
    let enrollment: CloudEnrollment
    let saves: Item265Saves
    let checks: Item265Checks
    let camera: FakeCamera
}

@MainActor
enum Item265Rig {

    /// The alerts of each installation's account: a phone made of it again, as at a relaunch, finds those that the first one set up.
    private static let alertsOf = NSMapTable<CloudEnrollment, Item265Alerts>.weakToStrongObjects()

    /// An installation verified for `account`, its grant in the test's folder.
    static func verifiedEnrollment(account: String = "account-a") async throws -> CloudEnrollment {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: account, resolve: { account })
        XCTAssertTrue(verified, "a verified installation")
        return enrollment
    }

    /// The uploader of a verified installation, iCloud's answers stood in: the account "account-a", its subscriptions
    /// in place, reads answered by nothing, each save through `saves`, the check's through `checks`.
    static func cloud(enrollment: CloudEnrollment, saves: Item265Saves, checks: Item265Checks) -> CloudExfiltrator {
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        let alerts = alertsOf.object(forKey: enrollment) ?? Item265Alerts()
        alertsOf.setObject(alerts, forKey: enrollment)
        cloud.existingSubscriptionsForTesting = { alerts.there }
        cloud.subscriptionSaveForTesting = { alerts.keep($0) }
        cloud.readSubmitForTesting = { _ in }
        cloud.readDeadlineForTesting = 0.2
        cloud.saveAttemptForTesting = { records in try await saves.save(records) }
        cloud.testRecordSaveForTesting = { _ in }
        cloud.testRecordDeleteForTesting = { _ in true }
        cloud.armCheckSaveForTesting = { record, policy in try await checks.save(record, policy) }
        cloud.armCheckDeleteForTesting = { name in await checks.delete(name) }
        return cloud
    }

    /// A phone verified for "account-a", Cross-device alerts and backup on, online, the alarm on signal loss on, a
    /// minute's countdown, no camera or microphone tripwire, the volume and passcode stood in.
    /// The launch's own sweeps (the start step's, the connection's) have run before it returns, on the log as it was, with
    /// iCloud answering as `answering` sets the phone's saves before the engine exists (a relaunch's sweep included). It
    /// comes after `configure`, so a trailing closure still configures the settings.
    static func phone(enrollment: CloudEnrollment? = nil, store: EventStore? = nil, settings given: AppSettings? = nil,
                      timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                      configure: (AppSettings) -> Void = { _ in },
                      answering: (Item265Saves) -> Void = { _ in }) async throws -> Item265Phone {
        let grant: CloudEnrollment
        if let enrollment { grant = enrollment } else { grant = try await verifiedEnrollment() }
        let saves = Item265Saves(), checks = Item265Checks()
        answering(saves)
        let cloud = cloud(enrollment: grant, saves: saves, checks: checks)
        let settings = given ?? AppSettings(alarm: true)
        if given == nil {
            settings.gracePeriodSeconds = 60
            settings.requireGuidedAccess = false
            settings.responseMode = .alert
            settings.jammingResponse = true
            settings.enabledSensors = [.touch, .motion]
            settings.notifyOtherDevices = true
            settings.cloudBackup = true
        }
        configure(settings)
        let log = store ?? EventStore()
        let camera = FakeCamera()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: log, cloud: cloud,
                                                          camera: camera,
                                                          timing: timing, thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        try? await Task.sleep(nanoseconds: 100_000_000)
        await waitUntil(timeout: 3) { !engine.pendingSweepActive }
        return Item265Phone(engine: engine, store: log, settings: settings, cloud: cloud,
                            enrollment: grant, saves: saves, checks: checks, camera: camera)
    }

    /// Waits until the launch's own read of iCloud has ended, after which the engine reads iOS's notifications: the
    /// simulator's own answer, never asked, which would otherwise land on what a test sets. Then nothing is wrong with them.
    static func launchReadIsOver(_ phone: Item265Phone) async {
        await waitUntil(timeout: 5) { phone.engine.launchPullsEndedForTesting > 0 && !phone.engine.cloudRestoreInProgress }
        try? await Task.sleep(for: .milliseconds(100))
        phone.engine.setNotificationFactsForTesting(.init())
    }

    /// An evidence event with a photo for each camera in `cameras` (the first the primary), and `thumbnail` as its
    /// thumbnail when given, in the log and bound to the phone's account. No camera: a camera-less record.
    @discardableResult
    static func evidence(_ phone: Item265Phone, cameras: [String] = ["rear"], at date: Date = Date(),
                         thumbnail: Data? = nil) throws -> Event {
        let folder = phone.store.mediaDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var names: [String] = []
        for camera in cameras {
            let name = "item265-\(camera)-\(UUID().uuidString).jpg"
            try Data(repeating: 0xD8, count: 4_096).write(to: folder.appendingPathComponent(name))
            names.append(name)
        }
        let event = Event(startDate: date, endDate: date, triggeredSensors: [.touch],
                          mediaFilename: names.first, secondaryMediaFilename: names.count > 1 ? names[1] : nil,
                          thumbnailData: thumbnail, primaryCamera: cameras.first, secondaryCamera: cameras.count > 1 ? cameras[1] : nil,
                          cloudSyncState: .pending)
        phone.enrollment.registerLocalEvent(event)
        return phone.store.add(event)
    }

    /// A status entry of `kind`, in the log and bound to the phone's account.
    @discardableResult
    static func statusEntry(_ phone: Item265Phone, _ kind: String, at date: Date = Date()) -> Event {
        let event = Event(startDate: date, endDate: date, triggeredSensors: [], cloudSyncState: .pending, stateChange: kind)
        phone.enrollment.registerLocalEvent(event)
        return phone.store.add(event)
    }

    /// The log's copy of `event`.
    static func logged(_ phone: Item265Phone, _ event: Event) -> Event? {
        phone.store.events.first { $0.id == event.id }
    }

    /// The photo record name of `event`'s file for `camera`.
    static func photoName(_ event: Event, camera: String) -> String {
        "photo-\(camera)-v2-" + event.id.uuidString
    }

    /// The arm check's lines' words, as the first arming screen lists them.
    static func armCheck(_ phone: Item265Phone) -> [String] {
        ArmCheck.lines(phone.engine.armCheckInput).map(\.text)
    }

    /// Arms the phone as the owner does, the countdown at once (`gracePeriodSeconds` 0 in its settings): answers whether
    /// it reached `.armed`.
    @discardableResult
    static func arm(_ phone: Item265Phone) async -> Bool {
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        return await waitUntil(timeout: 5) { phone.engine.state == .armed }
    }

    /// Async tests wait by suspending: a run-loop wait inside one lets no main-actor work run.
    @discardableResult
    static func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    /// Synchronous tests turn the main run loop.
    @discardableResult
    static func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return condition()
    }
}

/// The settings store sealed until the unlock (item 152's way), for the tests of what is read once the settings load.
/// `begin()` from the test's setUp and `end()` from its tearDown, which put back the stored settings and the canary.
enum Item265SealedStore {
    nonisolated static let settingsKey = "com.malinois.settings"
    // Read and written by setUp and tearDown, which XCTest runs on the main thread, one test at a time (item 97).
    nonisolated(unsafe) private static var savedSettings: Data?
    nonisolated(unsafe) private static var folder: URL?
    /// What the settings store holds under other keys and doesn't answer until the unlock (`sealedSettings(hiding:)`).
    nonisolated(unsafe) private static var hidden: [String: Any] = [:]
    nonisolated private static var canary: URL? { folder?.appendingPathComponent("canary") }

    nonisolated static func begin() {
        savedSettings = UserDefaults.standard.data(forKey: settingsKey)
        let made = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem265Canary-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        folder = made
        AppSettings.canaryURLOverrideForTesting = made.appendingPathComponent("canary")
    }

    nonisolated static func end() {
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: settingsKey) } else { defaults.removeObject(forKey: settingsKey) }
        if let canary { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path) }
        if let folder { try? FileManager.default.removeItem(at: folder) }
        AppSettings.canaryURLOverrideForTesting = nil
        folder = nil
        savedSettings = nil
        hidden = [:]
    }

    /// The owner's settings stored (backup on, and Cross-device alerts unless `alertsOn` says no; a minute's countdown, no Guided Access required),
    /// then the store sealed: the settings returned wait for the unlock, on their defaults meanwhile. A sealed store answers nothing for
    /// any key: name those the test is about in `hiding`, and they are back at the unlock.
    @MainActor static func sealedSettings(hiding keys: [String] = [], alertsOn: Bool = true) throws -> AppSettings {
        let owner = AppSettings(alarm: true)
        owner.cloudBackup = true
        owner.notifyOtherDevices = alertsOn
        owner.gracePeriodSeconds = 60
        owner.requireGuidedAccess = false
        owner.enabledSensors = [.touch, .motion]
        UserDefaults.standard.set(try JSONEncoder().encode(owner), forKey: settingsKey)
        let file = try XCTUnwrap(canary, "begin() first")
        try Data("1".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        for key in keys {
            hidden[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        let settings = AppSettings.load()
        settings.useProtectedDataAnswerForTesting { false }
        XCTAssertTrue(settings.awaitingUnlock, "the settings wait for the unlock")
        return settings
    }

    /// The unlock: the canary readable, the protected data available, iOS's notice posted.
    @MainActor static func unseal(_ settings: AppSettings) {
        if let canary { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path) }
        for (key, value) in hidden { UserDefaults.standard.set(value, forKey: key) }
        hidden = [:]
        settings.useProtectedDataAnswerForTesting { true }
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
    }
}
