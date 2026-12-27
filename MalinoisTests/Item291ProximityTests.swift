//
//  Item291ProximityTests.swift
//  MalinoisTests
//
//  BACKLOG item 291, 1.16.2: the Proximity tripwire is taken out (ADR 0121). Written before the change, each group red at its own commit.
//

import CloudKit
import ObjectiveC
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

/// Stands in for iOS's switch of the proximity sensor while a test runs: it notes what the app asks for, and switches nothing. The
/// Simulator has no such sensor, so reading the switch back would say nothing.
@MainActor
private final class ProximitySwitch {
    private(set) var asks: [Bool] = []
    private let method: Method
    private let original: IMP
    private var standIn: IMP?

    init() throws {
        let setter = #selector(setter: UIDevice.isProximityMonitoringEnabled)
        method = try XCTUnwrap(class_getInstanceMethod(type(of: UIDevice.current), setter))
        original = method_getImplementation(method)
        let note: @convention(block) (UIDevice, Bool) -> Void = { [weak self] _, on in self?.asks.append(on) }
        let standIn = imp_implementationWithBlock(note)
        self.standIn = standIn
        method_setImplementation(method, standIn)
    }

    func forget() { asks = [] }
    /// iOS's own switch back in its place, and the stand-in released.
    func end() {
        method_setImplementation(method, original)
        if let standIn { imp_removeBlock(standIn) }
        standIn = nil
    }
}

@MainActor
final class Item291ProximityTests: XCTestCase {

    nonisolated private static let settingsKey = "com.malinois.settings"
    nonisolated private static let baselineKey = "com.malinois.protection.recorded"   // cleared by TestIsolation
    /// The simulator's own settings, put back after each test. Unsafe by the promise that XCTest calls `setUp`, the test and `tearDown`
    /// one after another on the main thread.
    nonisolated(unsafe) private var savedSettings: Data?
    nonisolated private var canary: URL { FileManager.default.temporaryDirectory.appendingPathComponent("MalinoisItem291Canary/canary") }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem291")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        AppSettings.canaryURLOverrideForTesting = canary
    }

    override func tearDown() {
        TestIsolation.tearDown()
        if let savedSettings { UserDefaults.standard.set(savedSettings, forKey: Self.settingsKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.settingsKey) }
        try? FileManager.default.removeItem(at: canary.deletingLastPathComponent())
        AppSettings.canaryURLOverrideForTesting = nil
        super.tearDown()
    }

    // MARK: - iOS's switch

    /// Malinois never asks iOS for proximity monitoring, on a phone whose settings 1.16 left with Proximity on: not as they load and the
    /// app starts, in Test Sensors, as the arming list is built, at go-live, around a capture, as the PIN screen opens and closes, as the
    /// app leaves the screen and returns, or at the disarm. Red: in Test Sensors, at go-live and as the PIN screen closed.
    ///
    /// It hears what the Simulator runs. Code compiled for a real phone alone, as the arming list's question whether the device has the
    /// sensor was in 1.16, it can't hear: the static rule `no-proximity-monitoring` and a step on a phone stand for that (ADR 0121).
    func testMalinoisNeverSwitchesTheProximitySensorOn() throws {
        let proximity = try ProximitySwitch()
        defer { proximity.end() }
        func neverOn(_ when: String, line: UInt = #line) {
            XCTAssertFalse(proximity.asks.contains(true), when, line: line)
            proximity.forget()
        }
        _ = try store116(tripwires: ["motion", "power", "proximity", "camera", "touch"]) {
            $0.gracePeriodSeconds = 0   // no countdown
            $0.captureMode = .photo
            $0.responseMode = .stealth
        }
        let settings = AppSettings.load()
        XCTAssertEqual(settings.deviceLabel, "Study iPhone", "a control: the stored settings were read")
        let phone = phoneAfterTheUpdate(settings)
        neverOn("as the settings load and the app starts")
        phone.engine.startDryRun()
        XCTAssertTrue(Item265ArmingRig.pump(until: { !phone.engine.dryRunReadings.isEmpty }, timeout: 15),
                      "a control: the tripwires run in Test Sensors")
        neverOn("in Test Sensors")
        phone.engine.stopDryRun()
        neverOn("as Test Sensors closes")
        phone.engine.beginArming()
        let list = try armingScreen(phone)
        XCTAssertTrue(list.contains(ArmCheck.heading), "a control: the arming list is on the screen: \(list)")
        neverOn("as the arming list is built")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.engine.state == .armed }, timeout: 5), "a control: it armed")
        neverOn("at go-live")
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item265ArmingRig.pump(until: { phone.camera.stills.count == 1 && phone.engine.state == .armed }, timeout: 5),
                      "a control: a capture was made and has ended")
        neverOn("around a capture")
        phone.engine.beginDisarmEntry()
        neverOn("as the PIN screen opens")
        phone.engine.endDisarmEntry()
        neverOn("as the PIN screen closes")
        phone.engine.handleScenePhase(false)
        phone.engine.handleEnteredBackground()
        XCTAssertEqual(phone.store.events.filter { $0.interrupted == true }.count, 1, "a control: the departure is in the log")
        neverOn("as the app leaves the screen")
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.store.events.compactMap { $0.stateChange.flatMap(Event.resumedSeconds(kind:)) }.count, 1,
                       "a control: and the return")
        neverOn("at a return to the screen")
        phone.engine.disarm()
        neverOn("at the disarm")
        UIDevice.current.isProximityMonitoringEnabled = true
        XCTAssertEqual(proximity.asks, [true], "a control: the test hears the switch")
    }

    // MARK: - What the app offers

    /// Proximity is no tripwire any more: not in the app's own list, which the engine arms, calibrates and tests from, nor in a new
    /// install's settings. Red: in both.
    func testProximityIsNoTripwire() {
        XCTAssertEqual(SensorType.tripwires, [.motion, .power, .audio, .vision, .touch])
        XCTAssertEqual(AppSettings(alarm: true).enabledSensors, [.motion, .power, .camera, .touch])
        XCTAssertNil(Item265ArmingRig.phone().engine.monitorForTesting(.proximity), "nothing watches for it")
    }

    /// Settings has no switch for it and Test Sensors no row, on a phone whose settings 1.16 left with it on. A test reads off a screen only
    /// the rows and texts that report themselves to it: the captions under the rows don't, and have a test of their own, the next. Red: a
    /// switch, and a row.
    func testNeitherSettingsNorTestSensorsNamesIt() async throws {
        _ = try store116(tripwires: ["motion", "power", "proximity", "camera", "touch"])
        let stored = AppSettings.load()
        let settings = try SettingsPage.allCases.flatMap { page in try settingsShownOnScreen(page) { $0.enabledSensors = stored.enabledSensors } }
        XCTAssertTrue(settings.contains("Tripwire: Power / Cable"), "a control: the switches are read")
        XCTAssertFalse(settings.contains("Tripwire: Proximity"), "its switch")
        XCTAssertEqual(settings.filter { $0.contains("Proximity") }, [], "nor in any other row or text that Settings reports to a test")
        let phone = phoneAfterTheUpdate(stored)
        let shown = try await shownOnScreen(DryRunView().environmentObject(phone.engine).environmentObject(phone.settings)
            .environmentObject(phone.entitlements).environmentObject(CameraController()),
                                            until: { $0.contains("Test Sensors: Power / Cable") }).shown
        XCTAssertFalse(shown.contains("Test Sensors: Proximity"), "its row: \(shown)")
        XCTAssertEqual(shown.filter { $0.contains("Proximity") || $0 == "Not available on this device" }, [],
                       "nor in any other row or text that Test Sensors reports to a test, 1.16's on an iPad among them")
    }

    /// The captions under the tripwires in Settings and in Test Sensors, and every line of the arming list, on a phone whose settings 1.16
    /// left with it on: none names it, the line 1.16 had for an iPad among them. Red: its name among the tripwires'.
    func testNoCaptionAndNoLineOfTheArmingListNamesIt() throws {
        for tripwire in SensorType.tripwires {
            for text in [tripwire.displayName, tripwire.summary, tripwire.testHint] {
                XCTAssertFalse(text.isEmpty, "a control: \(tripwire) has its texts")
                XCTAssertFalse(text.localizedCaseInsensitiveContains("proximity"), text)
            }
        }
        _ = try store116(tripwires: ["motion", "power", "proximity", "camera", "touch"])
        let phone = phoneAfterTheUpdate(AppSettings.load())
        phone.engine.beginArming()
        let lines = ArmCheck.lines(phone.engine.armCheckInput)
        XCTAssertFalse(lines.isEmpty, "a control: the list has lines")
        XCTAssertFalse(lines.contains { $0.text == "Proximity isn't available on this device, so it can't trip." }, "1.16's line")
        XCTAssertEqual(lines.filter { ($0.text + ($0.title ?? "")).localizedCaseInsensitiveContains("proximity") }, [])
        let shown = try armingScreen(phone)
        XCTAssertTrue(shown.contains(ArmCheck.heading), "a control: the list is on the screen: \(shown)")
        XCTAssertEqual(shown.filter { $0.localizedCaseInsensitiveContains("proximity") }, [])
        phone.engine.cancelArming()
    }

    /// The two sentences that named it beside others name the others alone. Red: both named it.
    func testTheTwoSentencesThatNamedItNameTheOthersAlone() throws {
        XCTAssertEqual(SettingsView.sensitivityCaption, "Power and Touch have no sensitivity: a cable change or any touch trips them.")
        let welcome = try shownOnScreen(TrialWelcomeView(onDismiss: {}).environmentObject(ProEntitlements(resolvedAs: .trial)),
                                        in: CGSize(width: 402, height: 2_000)).shown
        XCTAssertTrue(welcome.contains("Motion, touch and power tripwires, with photo and video evidence."), "\(welcome)")
    }

    // MARK: - What 1.16 left on the phone

    /// The phone after the update: the engine on the settings as they loaded.
    private func phoneAfterTheUpdate(_ settings: AppSettings) -> Item265ArmingPhone {
        let store = EventStore(), camera = FakeCamera(), entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: camera, entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Item265ArmingPhone(engine: engine, camera: camera, store: store, settings: settings, entitlements: entitlements)
    }

    /// The rows and texts that the arming screen reports to a test, the arming list's among them.
    private func armingScreen(_ phone: Item265ArmingPhone) throws -> [String] {
        try shownOnScreen(ArmingView().environmentObject(phone.engine).environmentObject(phone.entitlements)
            .environmentObject(phone.settings)).shown
    }

    /// The settings entries in the phone's log, in the order of their names.
    private func settingsEntries(_ phone: Item265ArmingPhone) -> [String] {
        phone.store.events.compactMap(\.stateChange).filter { $0.hasPrefix("setting") }.sorted()
    }

    /// The owner's settings as 1.16 stored them, `tripwires` on and most other values away from their defaults (`change`: a test's own on top),
    /// with the protection settings as the log last recorded them: the same, or with `recorded` on in place of `tripwires`, as when the
    /// owner switched one and the app ended before Settings closed. Returns the owner's settings, to compare the rest with.
    private func store116(tripwires: [String], recorded: [String]? = nil, _ change: (AppSettings) -> Void = { _ in }) throws -> AppSettings {
        let owner = AppSettings(alarm: true)
        owner.sensitivities[.motion] = .high
        owner.gracePeriodSeconds = 42
        owner.captureMode = .clip5
        owner.clipAudio = true
        owner.cameraReadiness = .batterySaver
        owner.deviceLabel = "Study iPhone"
        owner.illumination = .off
        owner.notifyOtherDevices = false
        owner.cloudBackup = false
        owner.cloudRetention = .months1
        owner.jammingResponse = false
        owner.responseMode = .siren
        owner.alertMessage = "Hands off"
        owner.scramblePINPad = true
        owner.requireGuidedAccess = false
        owner.sirenRampUp = false
        change(owner)
        func stored<Value: Encodable>(_ value: Value, _ key: String, _ names: [String]) throws -> Data {
            var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
            fields[key] = names
            return try JSONSerialization.data(withJSONObject: fields)
        }
        UserDefaults.standard.set(try stored(owner, "enabledSensors", tripwires), forKey: Self.settingsKey)
        UserDefaults.standard.set(try stored(ProtectionSettings(owner), "tripwires", (recorded ?? tripwires).filter { $0 != "touch" }),
                                  forKey: Self.baselineKey)
        return owner
    }

    /// The first start after the update, on settings 1.16 stored with Proximity on, off, or as the only one besides Touch: the rest is as
    /// the owner left it, nothing was reset, and neither the start nor the first comparison (Settings closing, or an arm) writes that the
    /// owner switched it off. The last comparison made before the update is read, Proximity in it or not: Power, which the owner switched
    /// after it, is written at the first comparison, once. A change made since is still recorded. Red: it stayed among the settings.
    func testSettingsFromBeforeKeepEverythingElseAndRecordNothing() throws {
        struct Case {
            let name: String, stored: [String], recorded: [String], now: Set<SensorType>, owed: [String]
        }
        let cases = [
            Case(name: "on, and Power switched off after the last comparison", stored: ["motion", "proximity", "camera", "touch"],
                 recorded: ["motion", "power", "proximity", "camera"], now: [.motion, .camera, .touch], owed: ["settingOff.power"]),
            Case(name: "off, and Power switched on after it", stored: ["motion", "power", "camera", "touch"],
                 recorded: ["motion", "camera"], now: [.motion, .power, .camera, .touch], owed: ["settingOn.power"]),
            Case(name: "the only one besides Touch", stored: ["proximity", "touch"], recorded: ["proximity"], now: [.touch], owed: []),
        ]
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        defer { EventStore.rootOverrideForTesting = root }
        for (number, one) in cases.enumerated() {
            EventStore.rootOverrideForTesting = root.appendingPathComponent("case-\(number)", isDirectory: true)   // a log of its own
            let owner = try store116(tripwires: one.stored, recorded: one.recorded)
            let settings = AppSettings.load()
            XCTAssertFalse(settings.wasResetAtLoad, one.name)
            XCTAssertEqual(settings.enabledSensors, one.now, one.name)
            owner.enabledSensors = settings.enabledSensors
            XCTAssertEqual(ProtectionSettings(settings), ProtectionSettings(owner), "the rest of the protection settings: \(one.name)")
            XCTAssertEqual([settings.deviceLabel, settings.alertMessage, settings.captureMode.rawValue], ["Study iPhone", "Hands off", "clip5"],
                           one.name)
            XCTAssertEqual([settings.clipAudio, settings.cloudBackup, settings.scramblePINPad, settings.sirenRampUp],
                           [true, false, true, false], one.name)

            let phone = phoneAfterTheUpdate(settings)
            XCTAssertEqual(settingsEntries(phone), [], "at the start: \(one.name)")
            phone.engine.recordProtectionChanges()   // Settings closes, or the first arm
            XCTAssertEqual(settingsEntries(phone), one.owed, "what the owner switched, and nothing of Proximity: \(one.name)")
            phone.engine.recordProtectionChanges()
            XCTAssertEqual(settingsEntries(phone), one.owed, "once: \(one.name)")
            settings.jammingResponse = true
            phone.engine.recordProtectionChanges()
            XCTAssertEqual(settingsEntries(phone), (one.owed + ["settingOn.jammingResponse"]).sorted(), "and a change made since: \(one.name)")
        }
    }

    /// The same where iOS starts Malinois before the first unlock after a restart, and the stored settings are read only at the unlock: they
    /// load without it, and Power, switched off after the last comparison, is written at the first one after the unlock, once. Red: it stayed.
    func testSettingsReadAtTheUnlockLoadWithoutItToo() throws {
        _ = try store116(tripwires: ["motion", "proximity", "touch"], recorded: ["motion", "power", "proximity"])
        try FileManager.default.createDirectory(at: canary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("1".utf8).write(to: canary)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: canary.path)   // as before the unlock
        let settings = AppSettings.load()
        XCTAssertTrue(settings.awaitingUnlock, "a control: the settings wait")
        let phone = phoneAfterTheUpdate(settings)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: canary.path)
        settings.resolveIfReadable()
        XCTAssertFalse(settings.awaitingUnlock, "a control: read at the unlock")
        XCTAssertEqual(settings.deviceLabel, "Study iPhone", "a control: the owner's")
        XCTAssertEqual(settings.enabledSensors, [.motion, .touch])
        XCTAssertEqual(settingsEntries(phone), [], "at the unlock")
        phone.engine.recordProtectionChanges()
        XCTAssertEqual(settingsEntries(phone), ["settingOff.power"], "what the owner switched, and nothing of Proximity")
        phone.engine.recordProtectionChanges()
        XCTAssertEqual(settingsEntries(phone), ["settingOff.power"], "once")
    }

    /// Whatever puts it among the settings again, it doesn't stay, as Touch can't be missing; nor does an arm run it, on Pro or on the free
    /// tier. Red: it stayed.
    func testItCannotBeAmongTheSettingsAgain() {
        let settings = AppSettings(alarm: true)
        settings.enabledSensors.insert(.proximity)
        XCTAssertEqual(settings.enabledSensors, [.motion, .power, .camera, .touch])
        settings.enabledSensors = [.proximity]
        XCTAssertEqual(settings.enabledSensors, [.touch])
        XCTAssertEqual(AppSettings.effectiveSensors([.proximity, .motion, .audio], pro: true), [.motion, .audio, .touch], "nor at an arm")
        XCTAssertEqual(AppSettings.effectiveSensors([.proximity, .motion, .audio], pro: false), [.motion, .touch], "nor on the free tier")
    }

    // MARK: - Events from before (guards: they pass on both sides)

    /// Two events in a log as 1.16 stored them: Proximity beside Device motion, and Proximity alone. They are read once each, named, counted
    /// by Home until the owner has seen them, shared, and signed: each fact is the one 1.16 signed, so an event signed then still makes the
    /// ZIP that Share sends (`Item90ExportTests` has that part).
    func testAnEventFromBeforeStillNamesProximity() throws {
        let beside = try XCTUnwrap(UUID(uuidString: "0B1F6A52-3C7D-4E8F-9A10-2B3C4D5E6F70"))
        let alone = try XCTUnwrap(UUID(uuidString: "7C2E9D14-5A6B-4C3D-8E9F-A0B1C2D3E4F5"))
        func row(_ id: UUID, _ sensors: String) -> String {   // 814692800: 1,793,000,000 seconds since 1970, as the log counts them
            #"{"id":"\#(id.uuidString)","startDate":814692800,"endDate":814692803,"triggeredSensors":[\#(sensors)],"#
                + #""motionTrace":[],"audioTrace":[],"cloudSyncState":"localOnly","ownerAttributed":false}"#
        }
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("[\(row(beside, #""motion","proximity""#)),\(row(alone, #""proximity""#))]".utf8)
            .write(to: root.appendingPathComponent("events.json"))
        try JSONEncoder().encode([beside]).write(to: root.appendingPathComponent(EventStore.seenFileName))   // the owner has seen that one

        let store = EventStore()
        XCTAssertEqual(store.events.map(\.id.uuidString).sorted(), [beside, alone].map(\.uuidString).sorted(), "in the log, once each")
        XCTAssertEqual(store.newRecordCount, 1, "Home counts the one the owner has not seen")
        store.markAllSeen()
        XCTAssertEqual(store.newRecordCount, 0, "and none once the owner has looked")
        XCTAssertEqual(EventStore().newRecordCount, 0, "nor at the next start")

        for (id, summary, signed) in [(beside, "Device motion, Proximity", #""motion","proximity""#), (alone, "Proximity", #""proximity""#)] {
            let event = try XCTUnwrap(store.events.first { $0.id == id })
            XCTAssertEqual(event.sensorSummary, summary)
            XCTAssertTrue(event.shareSentence(timestamp: "Dec 5").contains(summary + " triggered"), event.shareSentence(timestamp: "Dec 5"))
            XCTAssertEqual(TestApp.text(EvidenceJSON.object(event.evidenceFacts).bytes),
                           #"{"startDate":1793000000000,"endDate":1793000003000,"triggeredSensors":[\#(signed)],"#
                               + #""stateChange":null,"interrupted":false,"interruptionCause":null,"sustainedCount":null,"wrongPINCount":null,"#
                               + #""cancelCount":null,"ownerAttributed":false,"capturedOffline":false,"thermalState":null,"captureFailure":null,"#
                               + #""captureFailuresByCamera":null,"primaryCamera":null,"primaryDuration":null,"secondaryCamera":null,"#
                               + #""secondaryDuration":null,"mediaDiscarded":false}"#, "every fact as 1.16 signed it")
        }
        XCTAssertFalse(SensorType.proximity.iconName.isEmpty)
    }

    /// Another of the owner's devices, still on 1.16: its events say so here too, read from either form a copy in iCloud has had, the plain one
    /// of the first versions and the encrypted one that 1.16 writes, and brought into this phone's log. So do its entries that the tripwire
    /// was switched on or off. (An alert is no part of this: none names a tripwire.)
    func testAnotherDevicesEventStillNamesProximity() throws {
        let start = Date(timeIntervalSince1970: 1_793_000_000)
        let old = UUID(), new = UUID()
        let plain = CKRecord(recordType: CloudExfiltrator.metaRecordType, recordID: CKRecord.ID(recordName: "meta-" + old.uuidString))
        plain["eventID"] = old.uuidString as CKRecordValue
        plain["startDate"] = start as CKRecordValue
        plain["endDate"] = start as CKRecordValue
        plain["triggeredSensors"] = "proximity" as CKRecordValue
        plain["deviceName"] = "Study iPad" as CKRecordValue
        let encrypted = CKRecord(recordType: CloudExfiltrator.metaRecordTypeV2, recordID: CKRecord.ID(recordName: "meta-v2-" + new.uuidString))
        encrypted.encryptedValues["eventID"] = new.uuidString as CKRecordValue
        encrypted.encryptedValues["startDate"] = start as CKRecordValue
        encrypted.encryptedValues["endDate"] = start.addingTimeInterval(3) as CKRecordValue
        encrypted.encryptedValues["duration"] = 3.0 as CKRecordValue
        encrypted.encryptedValues["triggeredSensors"] = "motion,proximity" as CKRecordValue
        encrypted.encryptedValues["deviceName"] = "Hall iPhone" as CKRecordValue
        encrypted.encryptedValues["revision"] = 1 as CKRecordValue
        encrypted.encryptedValues["ownerAttributed"] = 0 as CKRecordValue
        XCTAssertNil(encrypted["triggeredSensors"], "a control: only the encrypted form holds it")

        let store = EventStore()
        store.mergeFromCloud(try [plain, encrypted].map { try XCTUnwrap(CloudExfiltrator.event(from: $0)) })
        XCTAssertEqual(store.events.count, 2, "both in this phone's log")
        for (id, sensors, summary, device) in [(old, [SensorType.proximity], "Proximity", "Study iPad"),
                                               (new, [.motion, .proximity], "Device motion, Proximity", "Hall iPhone")] {
            let copy = try XCTUnwrap(store.events.first { $0.id == id })
            XCTAssertTrue(copy.isMirrored)
            XCTAssertEqual(copy.triggeredSensors, sensors)
            XCTAssertEqual(copy.sensorSummary, summary)
            XCTAssertEqual(copy.sourceDevice, device)
        }
        for (kind, words) in [("settingOff.proximity", "Proximity tripwire switched off in Settings"),
                              ("settingOn.proximity", "Proximity tripwire switched on in Settings")] {
            let entry = CKRecord(recordType: CloudExfiltrator.stateRecordTypeV2, recordID: CKRecord.ID(recordName: "state-v2-" + kind))
            entry.encryptedValues["eventID"] = UUID().uuidString as CKRecordValue
            entry.encryptedValues["kind"] = kind as CKRecordValue
            entry.encryptedValues["startDate"] = start as CKRecordValue
            entry.encryptedValues["deviceName"] = "Hall iPhone" as CKRecordValue
            XCTAssertEqual(try XCTUnwrap(CloudExfiltrator.stateEvent(from: entry), kind).sensorSummary, words)
        }
    }
}
