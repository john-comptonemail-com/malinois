//
//  Item153SettingsRecordsTests.swift
//  MalinoisTests
//
//  BACKLOG 153's MAL-09 and item 155's A15 (1.8.2's step 22; the owner's scope, all seven: "agree all"). Item 91's
//  records (ADR 0019) covered the tripwires, the Guided Access requirement, the other devices' alerts and the jamming
//  response; seven settings that can make the next session less sensitive or silent changed with no record: the
//  response mode, sensitivity, the grace period, the camera's battery mode, illumination, Face ID unlock and iCloud
//  storage's retention. Each change now leaves one record the same way (when Settings closes and at every arm): "set
//  to" a value, or switched on or off, in the order of the Settings screen. A baseline recorded before 1.8.2 lacks them:
//  launch adopts them without a record, so the first visit's change is still caught. The log's words are drafts for the
//  owner. Written before the change, red at that commit (against compile-only stubs).
//

import XCTest
import CloudKit
import SwiftUI
import UIKit
@testable import Malinois

@MainActor
final class Item153SettingsRecordsTests: XCTestCase {

    nonisolated private static let baselineKey = "com.malinois.protection.recorded"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem153Settings")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Helpers

    /// A snapshot with all seven at a value: the defaults, unless a test says otherwise.
    private func snapshot(response: ResponseMode = .alert, motion: Sensitivity = .medium, grace: Int = 15,
                          readiness: CameraReadiness = .auto, illumination: IlluminationMode = .auto,
                          biometric: Bool = true, retention: CloudRetention = .months12) -> ProtectionSettings {
        var levels = Dictionary(uniqueKeysWithValues: SensorType.allCases.map { ($0, Sensitivity.medium) })
        levels[.motion] = motion
        return ProtectionSettings(tripwires: [.motion, .camera], requireGuidedAccess: true, otherDeviceAlerts: true,
                                  jammingResponse: true, sensitivities: levels, gracePeriodSeconds: grace,
                                  responseMode: response, cameraReadiness: readiness, illumination: illumination,
                                  biometricUnlock: biometric, cloudRetention: retention)
    }

    private struct Rig {
        let engine: MonitoringEngine
        let settings: AppSettings
        let store: EventStore
    }

    /// A trial install with no grace period and Guided Access not required, launched on `settings`.
    private func makeRig(_ settings: AppSettings = AppSettings(alarm: true), configure: (AppSettings) -> Void = { _ in }) -> Rig {
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        configure(settings)
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Rig(engine: engine, settings: settings, store: store)
    }

    private func settingsRecords(_ rig: Rig) -> [String] {
        rig.store.events.compactMap(\.stateChange).filter { $0.hasPrefix("setting") }
    }

    private func stateEvent(_ kind: String) -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced, stateChange: kind)
    }

    private func words(_ kind: String) -> String { stateEvent(kind).sensorSummary }

    /// One of each, in the order of the Settings screen.
    private let everyKind = [
        "settingSet.responseMode.stealth", "settingSet.sensitivity.motion.low", "settingSet.gracePeriod.60",
        "settingSet.cameraReadiness.battery", "settingSet.illumination.off", "settingOff.biometricUnlock",
        "settingSet.cloudRetention.months1",
    ]

    // MARK: - The rule

    /// Each of the seven is named once when it changes, in the order of the Settings screen; restoring is named too,
    /// and nothing changed names nothing.
    func testEachOfTheSevenIsNamedOnceInTheScreensOrder() {
        let before = snapshot()
        let after = snapshot(response: .stealth, motion: .low, grace: 60, readiness: .batterySaver, illumination: .off,
                             biometric: false, retention: .months1)
        XCTAssertEqual(ProtectionSettings.changeKinds(from: before, to: after), everyKind)
        XCTAssertEqual(ProtectionSettings.changeKinds(from: after, to: before), [
            "settingSet.responseMode.alert", "settingSet.sensitivity.motion.medium", "settingSet.gracePeriod.15",
            "settingSet.cameraReadiness.auto", "settingSet.illumination.auto", "settingOn.biometricUnlock",
            "settingSet.cloudRetention.months12",
        ])
        XCTAssertEqual(ProtectionSettings.changeKinds(from: before, to: before), [])
    }

    /// Sensitivity is named only for the tripwires Settings offers it for: Power is binary, and Proximity is of earlier versions.
    func testSensitivityIsNamedOnlyWhereSettingsOffersIt() {
        var levels = snapshot().sensitivities ?? [:]
        levels[.power] = .high
        levels[.proximity] = .low
        levels[.audio] = .high
        var after = snapshot()
        after.sensitivities = levels
        XCTAssertEqual(ProtectionSettings.changeKinds(from: snapshot(), to: after), ["settingSet.sensitivity.audio.high"])
    }

    /// A baseline recorded before 1.8.2 lacks the seven: none of them is compared with it, so nothing is invented.
    func testABaselineWithoutTheSevenNamesNoneOfThem() {
        let old = ProtectionSettings(tripwires: [.motion, .camera], requireGuidedAccess: true, otherDeviceAlerts: true,
                                     jammingResponse: true)
        XCTAssertEqual(ProtectionSettings.changeKinds(from: old, to: snapshot(response: .stealth)), [])
    }

    // MARK: - The words (drafts for the owner)

    func testTheLogSaysWhatChanged() {
        XCTAssertEqual(words("settingSet.responseMode.stealth"), "Response mode set to Stealth (covert) in Settings")
        XCTAssertEqual(words("settingSet.sensitivity.motion.low"), "Device motion sensitivity set to Low in Settings")
        XCTAssertEqual(words("settingSet.sensitivity.audio.high"), "Sound sensitivity set to High in Settings")
        XCTAssertEqual(words("settingSet.gracePeriod.60"), "Arming delay set to 60 s in Settings")
        XCTAssertEqual(words("settingSet.cameraReadiness.battery"), "Camera battery mode set to Battery saver in Settings")
        XCTAssertEqual(words("settingSet.illumination.off"), "Illumination set to Off in Settings")
        XCTAssertEqual(words("settingOn.biometricUnlock"), "Face ID or Touch ID unlock switched on in Settings")
        XCTAssertEqual(words("settingOff.biometricUnlock"), "Face ID or Touch ID unlock switched off",
                       "not \"in Settings\": it also switches off by itself when the enrolled faces or fingers change")
        XCTAssertEqual(words("settingSet.cloudRetention.months1"),
                       "iCloud photo and video storage set to Auto-delete after 1 month in Settings")
        for kind in everyKind { XCTAssertFalse(words(kind).contains("—"), "no em-dash on screen: \(kind)") }
    }

    // MARK: - iCloud, alerts and the log

    /// The records come back from iCloud like item 91's; a malformed or unknown value is dropped, not shown.
    func testTheRecordsComeBackFromICloudAndAMalformedOneIsDropped() {
        for kind in everyKind + ["settingSet.gracePeriod.120", "settingSet.sensitivity.vision.high"] {
            let record = CloudExfiltrator.makeStateRecord(stateEvent(kind), kind: kind, deviceName: "iPhone Air")
            XCTAssertEqual(CloudExfiltrator.stateEvent(from: record)?.stateChange, kind, "read back: \(kind)")
        }
        for kind in ["settingSet.responseMode.loud", "settingSet.gracePeriod.+5", "settingSet.gracePeriod.-5",
                     "settingSet.gracePeriod.ten", "settingSet.sensitivity.power.low", "settingSet.sensitivity.motion",
                     "settingSet.sensitivity.motion.low.extra", "settingSet.illumination", "settingSet.flux.on",
                     "settingOn.flux"] {
            let record = CloudExfiltrator.makeStateRecord(stateEvent(kind), kind: kind, deviceName: "iPhone Air")
            XCTAssertNil(CloudExfiltrator.stateEvent(from: record), "dropped: \(kind)")
        }
    }

    /// Like the other audit records: no alert on another device or the watch, and the settings icon in the log.
    func testTheRecordsNeverAlertAndShowTheSettingsIcon() {
        for kind in everyKind {
            XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: kind), "no alert: \(kind)")
            XCTAssertEqual(EventRow.placeholderIcon(for: kind), "slider.horizontal.3", "the settings icon: \(kind)")
        }
        XCTAssertTrue(WatchAlertRelay.alerts(for: everyKind.map(stateEvent), alertsOn: true).isEmpty,
                      "nothing relayed to the watch")
    }

    // MARK: - The engine

    /// The response mode set to Stealth is on the record when Settings closes, once.
    func testAResponseModeChangeIsRecordedWhenSettingsCloses() {
        let rig = makeRig()
        rig.engine.recordProtectionChanges()   // the first look adopts the settings as they are
        rig.settings.responseMode = .stealth
        rig.engine.recordProtectionChanges()   // Settings closes
        XCTAssertEqual(settingsRecords(rig), ["settingSet.responseMode.stealth"])
        rig.engine.recordProtectionChanges()
        XCTAssertEqual(settingsRecords(rig), ["settingSet.responseMode.stealth"], "nothing new")
    }

    /// All seven changed in one visit leave seven records.
    func testAllSevenChangedInOneVisitLeaveSevenRecords() {
        let rig = makeRig { $0.biometricUnlock = true }
        rig.engine.recordProtectionChanges()
        rig.settings.responseMode = .stealth
        rig.settings.sensitivities[.motion] = .low
        rig.settings.gracePeriodSeconds = 60
        rig.settings.cameraReadiness = .batterySaver
        rig.settings.illumination = .off
        rig.settings.biometricUnlock = false
        rig.settings.cloudRetention = .months1
        rig.engine.recordProtectionChanges()
        XCTAssertEqual(Set(settingsRecords(rig)), Set(everyKind))
        XCTAssertEqual(settingsRecords(rig).count, 7)
    }

    /// A change Settings never reported (the app ended with Settings open) is on the record at the next arm.
    func testAnArmRecordsAGracePeriodChange() {
        let rig = makeRig()
        rig.engine.recordProtectionChanges()
        rig.settings.gracePeriodSeconds = 60
        rig.engine.beginArming()
        XCTAssertEqual(settingsRecords(rig), ["settingSet.gracePeriod.60"])
        rig.engine.disarm()
    }

    /// The update's first launch: the baseline 1.8.1 recorded lacks the seven, and launch adopts them without a record,
    /// before Settings can edit them, so the first visit's change is caught (ADR 0019's first look). Each of the seven: one that the
    /// launch did not take over, say a tripwire's sensitivity, could be lowered at that visit with nothing in the log (BACKLOG 290,
    /// the audit's 103).
    func testABaselineFrom181AdoptsTheSevenAtLaunch() throws {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.biometricUnlock = true
        let recorded181 = ProtectionSettings(tripwires: settings.enabledSensors,
                                             requireGuidedAccess: settings.requireGuidedAccess,
                                             otherDeviceAlerts: settings.notifyOtherDevices,
                                             jammingResponse: settings.jammingResponse)
        UserDefaults.standard.set(try JSONEncoder().encode(recorded181), forKey: Self.baselineKey)
        let rig = makeRig(settings)   // the update's first launch
        XCTAssertEqual(settingsRecords(rig), [], "launch adds no row")
        rig.settings.responseMode = .stealth
        rig.settings.sensitivities[.motion] = .low
        rig.settings.gracePeriodSeconds = 60
        rig.settings.cameraReadiness = .batterySaver
        rig.settings.illumination = .off
        rig.settings.biometricUnlock = false
        rig.settings.cloudRetention = .months1
        rig.engine.recordProtectionChanges()   // the first Settings visit closes
        XCTAssertEqual(settingsRecords(rig).sorted(), everyKind.sorted(), "the first visit's changes are caught, each once")
    }

    // MARK: - The three since 1.18: the camera, the capture mode, the clips' sound

    /// What a Settings visit leaves in the log, in the order written.
    private func visit(_ rig: Rig, _ change: (AppSettings) -> Void) -> [String] {
        let earlier = Set(rig.store.events.map(\.id))
        change(rig.settings)
        rig.engine.recordProtectionChanges()
        return rig.store.events.filter { !earlier.contains($0.id) }.reversed().compactMap(\.stateChange)
    }

    private func switchVision(_ on: Bool, in settings: AppSettings) {
        SettingsView.switchBinding(for: .vision, settings: settings, readings: SettingsReadings()).wrappedValue = on
    }

    /// Somebody chooses Front, and then switches Vision off in the same visit, which now changes no camera. As Settings closes both have their entries, and not before; a
    /// later visit that only switches Vision on has none for the camera. What was put back leaves nothing, and nor does Front where Malinois itself went back to it, in
    /// this visit or an earlier one. Red: the choice, and with it all else that was changed so far, counted as Vision was switched off.
    func testAChoiceOfFrontCountsAsSettingsClosesThoughVisionWasSwitchedOff() throws {
        func phone() -> Rig {
            UserDefaults.standard.removeObject(forKey: Self.baselineKey)
            return makeRig { $0.enabledSensors.insert(.vision); $0.cameraPosition = .rear }
        }
        /// What a visit leaves, and that it leaves it only as it closes.
        func leaves(_ rig: Rig, _ steps: [(Rig) throws -> Void], _ what: String, line: UInt = #line) throws -> [String] {
            let earlier = settingsRecords(rig)
            for step in steps { try step(rig) }
            XCTAssertEqual(settingsRecords(rig), earlier, "nothing before Settings closes, \(what)", line: line)
            return visit(rig) { _ in }
        }
        func choose(_ choice: CameraChoice) -> (Rig) -> Void { { SettingsView.whichCamera($0.settings, $0.engine).wrappedValue = choice } }
        func pick(_ choice: CameraChoice) -> (Rig) throws -> Void { { try CamerasPicker.pick(choice, $0.engine) } }
        func vision(_ on: Bool) -> (Rig) throws -> Void { { try VisionsSwitch.flip(on, $0.engine) } }
        func mode(_ mode: CaptureMode) -> (Rig) -> Void { { $0.settings.captureMode = mode } }
        let chosen = ["settingOff.vision", "settingSet.cameraPosition.front"], was = CaptureMode.clip3
        let rig = phone()
        XCTAssertEqual(rig.settings.captureMode, was, "a control")
        XCTAssertEqual(try leaves(rig, [pick(.front), vision(false)], "chosen in the page's own menu"), chosen)
        XCTAssertEqual(try leaves(phone(), [choose(.front), vision(false)], "chosen"), chosen)
        XCTAssertEqual(try leaves(rig, [vision(true)], "a later visit"), ["settingOn.vision"])
        XCTAssertEqual(try leaves(phone(), [choose(.front), mode(.photo), vision(false), mode(was)], "the mode put back"), chosen)
        XCTAssertEqual(try leaves(phone(), [choose(.front), vision(false), vision(true), choose(.rear)], "all put back"), [])
        XCTAssertEqual(try leaves(phone(), [choose(.front), choose(.rear), vision(false)], "chosen, and put back before"), ["settingOff.vision"])
        let along = phone()
        XCTAssertEqual(try leaves(along, [vision(false)], "Malinois's own change"), ["settingOff.vision"])
        XCTAssertEqual(along.settings.cameraPosition, .front, "a control")
        XCTAssertEqual(try leaves(along, [vision(true), vision(false)], "on and off in a later visit"), [])
    }

    /// Whoever knows the PIN can point the camera at the table, take a photo in place of a clip, or switch the clips' sound off: each has its entry, in the
    /// approved words, once, in the order of the Settings screen, before the battery mode. Red: none left a trace.
    func testWhichCameraTheCaptureModeAndTheClipsSoundAreNamed() {
        let rig = makeRig { $0.enabledSensors.insert(.vision); $0.clipAudio = true }
        XCTAssertEqual(rig.settings.captureMode, .clip3, "a control")
        let kinds = visit(rig) { ($0.cameraPosition, $0.captureMode, $0.clipAudio, $0.cameraReadiness) = (.rear, .photo, false, .batterySaver) }
        XCTAssertEqual(kinds, ["settingSet.captureMode.photo", "settingOff.clipAudio", "settingSet.cameraPosition.rear", "settingSet.cameraReadiness.battery"])
        XCTAssertEqual(kinds.dropLast().map(words), ["Capture mode set to Single photo (low data) in Settings", "Record audio in clips switched off in Settings",
                                                     "“Which camera” set to Rear (face-down) in Settings"])
        XCTAssertEqual(visit(rig) { _ in }, [], "once")
        XCTAssertEqual(visit(rig) { ($0.cameraPosition, $0.captureMode, $0.clipAudio) = (.both, .clip5, true) },
                       ["settingSet.captureMode.clip5", "settingOn.clipAudio", "settingSet.cameraPosition.both"], "and back")
    }

    /// Switching Vision off takes the camera from Rear or Auto back to Front by itself: Vision's entry says it, and none says that somebody chose Front, as long as
    /// Vision is off. With Vision on again the camera stays at Front, and that has its entry then, in the same visit or in a later one: without it somebody could
    /// turn a phone that lies face down blind, and the log would read as if all had been put back. A choice of somebody's own beside Vision has its entry too.
    /// Red but for the first case.
    func testACameraThatWentBackToFrontWithVisionHasNoEntryOfItsOwn() {
        /// A phone of its own: the settings last recorded are the installation's, and the phone before it would have left its own.
        func phone(_ choice: CameraChoice) -> Rig {
            UserDefaults.standard.removeObject(forKey: Self.baselineKey)
            return makeRig { $0.enabledSensors.insert(.vision); $0.cameraPosition = choice }
        }
        for choice in [CameraChoice.rear, .auto] {
            let rig = phone(choice)
            XCTAssertEqual(visit(rig) { self.switchVision(false, in: $0) }, ["settingOff.vision"], "\(choice)")
            XCTAssertEqual(rig.settings.cameraPosition, .front, "a control: Malinois changed it")
            XCTAssertEqual(visit(rig) { _ in }, [], "nor at the next visit")
            XCTAssertEqual(visit(rig) { self.switchVision(true, in: $0) }, ["settingOn.vision", "settingSet.cameraPosition.front"], "but once Vision is on again, \(choice)")
            XCTAssertEqual(visit(rig) { _ in }, [], "once")
        }
        let putBack = phone(.rear)
        XCTAssertEqual(visit(putBack) { self.switchVision(false, in: $0) }, ["settingOff.vision"])
        XCTAssertEqual(visit(putBack) { self.switchVision(true, in: $0); $0.cameraPosition = .rear }, ["settingOn.vision"], "put back as it was")
        let again = phone(.rear)
        XCTAssertEqual(visit(again) { self.switchVision(false, in: $0); self.switchVision(true, in: $0) }, ["settingSet.cameraPosition.front"],
                       "off and on again in one visit")
        let both = phone(.rear)
        XCTAssertEqual(visit(both) { self.switchVision(false, in: $0); $0.cameraPosition = .both }, ["settingOff.vision", "settingSet.cameraPosition.both"])
        let front = phone(.both)
        XCTAssertEqual(visit(front) { self.switchVision(false, in: $0); $0.cameraPosition = .front }, ["settingOff.vision", "settingSet.cameraPosition.front"],
                       "Both needs no Vision, so somebody chose this")
    }

    /// The update from 1.17: what that recorded lacks the three, and the first start takes them over without an entry, so that a change at the first visit is
    /// caught. Until then none is compared with nothing. Red: the first visit's change left no entry.
    func testTheUpdateFrom117WritesNothingAndCatchesTheFirstChange() throws {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        (settings.captureMode, settings.clipAudio, settings.cameraPosition) = (.untilClear, true, .both)
        var recorded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ProtectionSettings(settings))) as? [String: Any])
        for name in ["captureMode", "clipAudio", "cameraPosition"] { recorded[name] = nil }
        UserDefaults.standard.set(try JSONSerialization.data(withJSONObject: recorded), forKey: Self.baselineKey)
        let rig = makeRig(settings)   // the update's first launch
        XCTAssertEqual(settingsRecords(rig), [], "launch adds no row")
        XCTAssertEqual(visit(rig) { ($0.captureMode, $0.clipAudio, $0.cameraPosition) = (.photo, false, .front) },
                       ["settingSet.captureMode.photo", "settingOff.clipAudio", "settingSet.cameraPosition.front"], "the first visit: one before it would have taken them over too")
        XCTAssertEqual(visit(rig) { _ in }, [], "nor does a visit that changes nothing")
    }
}

/// A part of the Settings page in a window of its own, high enough for every row at once.
@MainActor
private func onScreen(_ part: some View, _ engine: MonitoringEngine, line: UInt, _ use: @MainActor (UIWindow) throws -> Void) throws {
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, line: line)
    let window = UIWindow(windowScene: scene)
    window.frame = CGRect(x: 0, y: 0, width: 402, height: 3_000)
    let page = Form { part }.environmentObject(engine.settings).environmentObject(engine).environmentObject(SettingsReadings()).environmentObject(CloudExfiltrator())
    window.rootViewController = UIHostingController(rootView: page)
    window.isHidden = false
    defer {
        window.isHidden = true
        window.rootViewController = nil
    }
    try use(window)
}

/// The menu "Which camera" on the Settings page itself, as somebody uses it.
@MainActor
enum CamerasPicker {
    static func pick(_ choice: CameraChoice, _ engine: MonitoringEngine, line: UInt = #line) throws {
        func buttons(_ view: UIView) -> [UIButton] { ((view as? UIButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
        func actions(_ menu: UIMenu) -> [UIAction] { menu.children.flatMap { ($0 as? UIAction).map { [$0] } ?? ($0 as? UIMenu).map(actions) ?? [] } }
        try onScreen(SettingsCapturePart(), engine, line: line) { window in
            @MainActor func menus() -> [UIButton] { buttons(window).filter { $0.menu != nil || $0.showsMenuAsPrimaryAction } }
            XCTAssertTrue(Item265ArmingRig.pump(until: { menus().count > 1 }, timeout: 5), "the page's menus - a control", line: line)
            for button in menus() {
                button.performPrimaryAction()
                defer { button.contextMenuInteraction?.dismissMenu() }
                Item265ArmingRig.pump(until: { !(button.menu.map(actions) ?? []).isEmpty }, timeout: 3)
                let offered = button.menu.map(actions) ?? []
                guard offered.map(\.title) == CameraChoice.allCases.map(\.displayName) else { continue }
                try XCTUnwrap(offered.first { $0.title == choice.displayName }, line: line).performWithSender(nil, target: nil)
                XCTAssertTrue(Item265ArmingRig.pump(until: { engine.settings.cameraPosition == choice }, timeout: 3), "it is chosen - a control", line: line)
                return
            }
            XCTFail("no menu of the page offers the cameras", line: line)
        }
    }
}

/// Vision's switch on the Settings page itself, as somebody uses it.
@MainActor
enum VisionsSwitch {
    static func flip(_ on: Bool, _ engine: MonitoringEngine, line: UInt = #line) throws {
        try onScreen(SettingsTripwiresPart(), engine, line: line) { window in flip(on, engine, in: window, line: line) }
    }

    private static func flip(_ on: Bool, _ engine: MonitoringEngine, in window: UIWindow, line: UInt) {
        func switches(_ view: UIView) -> [UISwitch] { (view as? UISwitch).map { [$0] } ?? view.subviews.flatMap(switches) }
        let rows = SensorType.tripwires.filter { $0 != .touch }
        var all: [UISwitch] = []
        XCTAssertTrue(Item265ArmingRig.pump(until: {
            all = switches(window).sorted { $0.convert($0.bounds, to: window).minY < $1.convert($1.bounds, to: window).minY }
            return all.count == rows.count
        }, timeout: 5), "a switch for each tripwire - a control: \(all.count)", line: line)
        guard all.count == rows.count, let row = rows.firstIndex(of: .vision) else { return }
        XCTAssertEqual(all.map(\.isOn), rows.map(engine.settings.isEnabled), "in the order of the page - a control", line: line)
        all[row].setOn(on, animated: false)
        all[row].sendActions(for: .valueChanged)
        XCTAssertEqual(engine.settings.isEnabled(.vision), on, "it is switched - a control", line: line)
    }
}
