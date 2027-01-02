//
//  Item290OwnConditionsTests.swift
//  MalinoisTests
//
//  Three conditions of their own that nothing else in the app stands in for: a disarmed phone runs no tripwire, camera or microphone,
//  whatever is switched on; Cross-device alerts go off only after the device check; and the automatic clean-up of iCloud deletes nothing
//  before the owner's settings can be read.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290OwnConditionsTests: XCTestCase {
    nonisolated private static let runKeys = ["com.malinois.cloudRetention.lastRun", "com.malinois.cloudRetention.lastAttempt"]
    nonisolated private static let baselineKey = "com.malinois.protection.recorded"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290OwnConditions")
        Item265SealedStore.begin()
        Self.runKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() {
        Self.runKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        Item265SealedStore.end()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - A disarmed phone

    /// A tripwire that says whether it runs, and how often it was started.
    @MainActor private final class Tripwire: SensorMonitor {
        let type: SensorType
        var isEnabled = true
        var sensitivity: Sensitivity = .medium
        var onTrip: ((SensorType) -> Void)?
        private(set) var runs = false
        private(set) var starts = 0
        init(_ type: SensorType) { self.type = type }
        func start() { runs = true; starts += 1 }
        func stop() { runs = false }
        func rearm() {}
    }

    private static let tripwires: [SensorType] = [.motion, .audio, .vision, .power]

    /// A phone with every tripwire on, both cameras unless `camera` says otherwise, clips until clear with sound, and the camera kept ready.
    private func phoneWithEverythingOn(_ camera: CameraChoice = .both) -> (phone: Item290ArmedPhone, tripwires: [Tripwire]) {
        var timing = EngineCharacterizationTests.fastTiming
        timing.untilClearIdle = 0.05
        timing.untilClearMax = 0.1
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion, .audio, .vision, .power, .camera]
            $0.cameraPosition = camera
            $0.captureMode = .untilClear
            $0.clipAudio = true
            $0.cameraReadiness = .instant
            $0.illumination = .off
        }
        phone.camera.supportsMultiCam = true
        let tripwires = Self.tripwires.map { Tripwire($0) }
        for tripwire in tripwires { phone.engine.replaceMonitorForTesting(tripwire) }
        return (phone, tripwires)
    }

    /// What of `phone` watches, in words: nothing on a disarmed one. `asked`: how often the camera had been told of Vision's pictures before.
    private func watching(_ phone: Item290ArmedPhone, _ tripwires: [Tripwire], since asked: Int = 0) -> [String] {
        tripwires.filter(\.runs).map(\.type.rawValue)
            + (phone.camera.running ? ["the camera"] : [])
            + (phone.camera.visionTapRequests.dropFirst(asked).contains(true) ? ["Vision's pictures"] : [])
            + (phone.engine.visionTapWanted ? ["Vision wants pictures"] : [])
            + (phone.engine.effectiveCameraPosition == .front ? [] : ["a camera chosen: \(phone.engine.effectiveCameraPosition)"])
    }

    /// Sound, Vision and Both switched on arm nothing by themselves: a disarmed phone that comes on screen, gets a charger and is laid down
    /// starts no tripwire, no camera and no microphone.
    func testADisarmedPhoneWithEverythingOnRunsNothing() {
        let (phone, tripwires) = phoneWithEverythingOn()
        phone.engine.handleScenePhase(true)
        phone.engine.batteryForTesting = { (level: 0.9, state: .charging) }
        NotificationCenter.default.post(name: UIDevice.batteryStateDidChangeNotification, object: nil)
        phone.engine.phonePosition.onSettled?()
        Item290ArmedRig.pump(until: { false }, timeout: 0.5)
        XCTAssertEqual(phone.engine.state, .disarmed, "- a control")
        XCTAssertEqual(watching(phone, tripwires), [], "nothing watches")
        XCTAssertEqual(tripwires.map(\.starts), [0, 0, 0, 0], "nor did anything for a moment")
        XCTAssertEqual(phone.camera.engineWarmUpCalls, 0, "the camera was never asked for")
        XCTAssertFalse(phone.engine.phonePosition.isRunning, "how the phone lies is not read")
    }

    /// The same after a disarm in the middle of a clip of both cameras, when the clip ends and its files come: nothing of the armed
    /// session starts again.
    func testADisarmDuringAClipLeavesNothingRunning() async throws {
        let (phone, tripwires) = phoneWithEverythingOn()
        let end = Item265Gate()
        defer { end.open() }
        phone.camera.rearFinalizeProbeForTesting = { await end.wait() }   // the front camera's file is there, the rear's not yet
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        let ready = await Item265Rig.waitUntil(timeout: 5) { phone.engine.state == .armed && phone.camera.running }
        XCTAssertTrue(ready, "armed - a control")
        XCTAssertEqual(tripwires.map(\.runs), [true, true, true, true], "each tripwire runs while armed - a control")
        XCTAssertEqual(phone.camera.visionTapRequests.last, true, "Vision gets its pictures - a control")
        XCTAssertEqual(phone.engine.effectiveCameraPosition, .both, "both cameras are in use - a control")
        phone.engine.handleTrip(.motion)
        let recording = await Item265Rig.waitUntil(timeout: 5) { phone.camera.bothClips == 1 && end.waiting }
        XCTAssertTrue(recording, "the clip has not ended - a control")
        let starts = tripwires.map(\.starts), warmUps = phone.camera.engineWarmUpCalls
        phone.engine.disarm()
        let asked = phone.camera.visionTapRequests.count
        end.open()
        let kept = await Item265Rig.waitUntil(timeout: 5) {
            phone.store.events.contains { $0.triggeredSensors.contains(.motion) && $0.mediaFilename != nil && $0.secondaryMediaFilename != nil }
        }
        XCTAssertTrue(kept, "both clips are kept - a control")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(watching(phone, tripwires, since: asked), [], "nothing watches")
        XCTAssertEqual(tripwires.map(\.starts), starts, "nothing started after the disarm")
        XCTAssertEqual(phone.camera.engineWarmUpCalls, warmUps, "the camera was not asked for again")
    }

    /// A clip of one camera with sound borrows Sound's microphone, which a clip of both never does. Sound has it back as the clip ends, or it
    /// would hear nothing for the rest of the armed session. After a disarm in the middle of the clip it stays off, though the clip is kept.
    func testTheMicrophoneThatAClipBorrowedComesBackOnlyWhileArmed() async throws {
        for disarmed in [false, true] {
            let what = disarmed ? "disarmed in the middle" : "still armed"
            let (phone, tripwires) = phoneWithEverythingOn(.front)
            let sound = try XCTUnwrap(tripwires.first { $0.type == .audio })
            let end = Item265Gate()
            defer { end.open() }
            phone.camera.endClipProbeForTesting = { await end.wait() }
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            let ready = await Item265Rig.waitUntil(timeout: 5) { phone.engine.state == .armed && phone.camera.running }
            XCTAssertTrue(ready && sound.runs, "\(what): armed, and Sound listens - a control")
            let before = Set(phone.store.events.map(\.id))   // the log has the pass before
            phone.engine.handleTrip(.motion)
            let recording = await Item265Rig.waitUntil(timeout: 5) { end.waiting }
            XCTAssertTrue(recording, "\(what): the clip has not ended - a control")
            XCTAssertFalse(sound.runs, "\(what): the clip has Sound's microphone - a control")
            let starts = sound.starts, warmUps = phone.camera.engineWarmUpCalls
            if disarmed { phone.engine.disarm() }
            let asked = phone.camera.visionTapRequests.count
            end.open()
            let kept = await Item265Rig.waitUntil(timeout: 5) {
                phone.store.events.contains { !before.contains($0.id) && $0.triggeredSensors.contains(.motion) && $0.mediaFilename != nil }
            }
            XCTAssertTrue(kept, "\(what): this trip's clip is kept - a control")
            if disarmed {
                try await Task.sleep(for: .milliseconds(300))
                XCTAssertEqual(watching(phone, tripwires, since: asked), [], "\(what): nothing watches")
                XCTAssertEqual(sound.starts, starts, "\(what): Sound was not started again")
                XCTAssertEqual(phone.camera.engineWarmUpCalls, warmUps, "\(what): nor the camera asked for")
            } else {
                let back = await Item265Rig.waitUntil(timeout: 5) { sound.runs }
                XCTAssertTrue(back, "\(what): Sound listens again")
                XCTAssertEqual(sound.starts, starts + 1, "\(what): started once")
                phone.engine.disarm()
            }
        }
    }

    // MARK: - Cross-device alerts off

    /// The device check's questions, and its answer.
    @MainActor private final class DeviceCheck {
        var answer = true
        var asked = 0
        /// How often the account's alerts were asked to go.
        var removals = 0
    }

    /// Cross-device alerts are never switched off without Face ID, Touch ID or the passcode, whether iCloud access is verified here or
    /// never was: anybody inside Settings could otherwise keep the other devices from hearing. Declined, they stay on, and iCloud is not
    /// asked to remove them; confirmed, they go off, after one question.
    func testAlertsGoOffOnlyAfterTheDeviceCheck() async throws {
        for verified in [true, false] {
            let what = verified ? "iCloud access verified" : "never verified"
            let check = DeviceCheck()
            let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
                .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
            let enrollment = CloudEnrollment(file: file, authenticate: { _ in
                check.asked += 1
                return check.answer
            })
            if verified {
                let granted = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
                XCTAssertTrue(granted, "verified - a control")
            }
            let phone = try await Item265Rig.phone(enrollment: enrollment)
            phone.cloud.subscriptionRemovalForTesting = { _ in
                check.removals += 1
                return true
            }
            check.asked = 0
            check.answer = false
            phone.engine.startAlertsChange(false)
            let declined = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.settingsChanges.isRunning(.alerts) }
            XCTAssertTrue(declined, "\(what): answered - a control")
            XCTAssertEqual(check.asked, 1, "\(what): the device check is asked")
            XCTAssertTrue(phone.settings.notifyOtherDevices, "\(what): declined, the alerts stay on")
            XCTAssertEqual(check.removals, 0, "\(what): and iCloud is not asked to remove them")
            check.answer = true
            phone.engine.startAlertsChange(false)
            let off = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.settingsChanges.isRunning(.alerts) }
            XCTAssertTrue(off, "\(what): answered - a control")
            XCTAssertEqual(check.asked, 2, "\(what): the device check is asked again")
            XCTAssertFalse(phone.settings.notifyOtherDevices, "\(what): confirmed, they are off")
            XCTAssertEqual(check.removals, verified ? 1 : 0, "\(what): the account's alerts go only where the account is verified")
        }
    }

    // MARK: - The automatic clean-up

    /// Before the owner's settings can be read, the clean-up asks iCloud for nothing, though the log's record of a period can be read
    /// already and names the one the defaults have too. Once they are read, it goes by the owner's own.
    func testTheCleanUpWaitsForTheOwnersSettings() async throws {
        let recorded = AppSettings(alarm: true)
        recorded.cloudRetention = .months12
        let period = try JSONEncoder().encode(ProtectionSettings(recorded))
        UserDefaults.standard.set(period, forKey: Self.baselineKey)
        let settings = try Item265SealedStore.sealedSettings()
        settings.cloudRetention = .months12   // what a phone that can't read the owner's goes by meanwhile
        let cloud = CloudExfiltrator()
        cloud.accountIdentityForTesting = { nil }
        var asked = 0, deleted = 0
        cloud.retentionAccessForTesting = CloudExfiltrator.RetentionAccess(
            serverDate: { _ in Date() },
            mediaEvents: { _, type in
                guard type == CloudExfiltrator.metaRecordTypeV2 else { return ([], true) }
                asked += 1
                return ([UUID()], true)
            },
            beatRecords: { _, _ in [:] },
            delete: { ids in
                deleted += 1
                return .deletedAll(ids)
            })
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(), cloud: cloud, camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        XCTAssertEqual(MonitoringEngine.recordedProtection()?.cloudRetention, .months12, "the log's period can be read - a control")
        await engine.enforceCloudRetentionIfDue()
        XCTAssertEqual(asked, 0, "iCloud is not asked")
        XCTAssertEqual(deleted, 0, "and nothing is deleted")
        XCTAssertNil(UserDefaults.standard.object(forKey: Self.runKeys[1]), "nor does it count as a try, which would put off the next")
    }
}
