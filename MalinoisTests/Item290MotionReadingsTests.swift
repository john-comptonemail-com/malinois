//
//  Item290MotionReadingsTests.swift
//  MalinoisTests
//
//  BACKLOG 290: Device motion on, and no readings: the arming list says so while the owner is still at the phone, with
//  iOS's reason where it gives one, and the "armed" entry says that the calibration got none. The Simulator has no motion
//  sensor: `MotionMonitor.sensorForTesting` stands for one, and `readingForTesting` for a reading of its. Written before
//  the change, red at that commit.
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290MotionReadingsTests: XCTestCase {
    // The owner's approved words (2026-12-22).
    static let noReadingsWords = "Device motion gets no readings, so it can't trip."
    static let notAllowedWords = "Malinois isn't allowed to read motion data, so Device motion can't trip."
    static let noSensorWords = "Device motion isn't available on this device, so it can't trip."
    static let armedWords = "Monitoring armed; Motion got no readings while it calibrated"
    static let tooFewWords = "Monitoring armed; Motion got too few readings while it calibrated"   // approved 2026-12-23

    private typealias Rig = Item265ArmingRig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290MotionReadings")
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            MotionMonitor.sensorForTesting = nil
            MotionMonitor.notAllowedForTesting = false
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A phone with the sensor, or without it.
    private func phone(sensor: Bool = true, countdown: Int = 0, sensors: Set<SensorType> = [.touch, .motion]) -> Item265ArmingPhone {
        MotionMonitor.sensorForTesting = sensor
        return Rig.phone {
            $0.enabledSensors = sensors
            $0.gracePeriodSeconds = countdown
        }
    }

    private func motion(_ phone: Item265ArmingPhone) throws -> MotionMonitor {
        try XCTUnwrap(phone.engine.motionMonitorForTesting, "the Motion tripwire - a control")
    }

    /// The arming list's lines about readings Device motion doesn't get.
    private func lines(_ phone: Item265ArmingPhone) -> [String] {
        ArmCheck.lines(phone.engine.armCheckInput).map(\.text)
            .filter { [Self.noReadingsWords, Self.notAllowedWords, Self.noSensorWords].contains($0) }
    }

    /// Turns the main run loop for `seconds`, `each` run about ten times a second.
    private func run(for seconds: TimeInterval, _ each: () -> Void = {}) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            each()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
    }

    private func armedEntry(_ phone: Item265ArmingPhone) -> Event? {
        phone.store.events.first { $0.stateChange == "armed" && $0.armedSession == phone.engine.armedSessionName }
    }

    // MARK: - The arming list

    /// No reading for three seconds: the line, in orange. Red: none.
    func testNoReadingsAreSaidOnTheArmingScreen() {
        let phone = phone()
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertEqual(lines(phone), [], "not yet at the ARM tap")
        XCTAssertTrue(Rig.pump(until: { !lines(phone).isEmpty }, timeout: 6), "said")
        XCTAssertEqual(lines(phone), [Self.noReadingsWords])
        XCTAssertEqual(ArmCheck.lines(phone.engine.armCheckInput).first { $0.text == Self.noReadingsWords }?.level, .orange)
    }

    /// The first reading takes the line away, and their end brings it back. Red: it is never there.
    func testReadingsTakeTheLineAway() throws {
        let phone = phone()
        let motion = try motion(phone)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertTrue(Rig.pump(until: { !lines(phone).isEmpty }, timeout: 6), "said")
        motion.readingForTesting()
        XCTAssertEqual(lines(phone), [], "gone at the first reading")
        XCTAssertTrue(Rig.pump(until: { !lines(phone).isEmpty }, timeout: 6), "said again once they stop")
    }

    /// With readings coming there is no line (a guard: green before the change).
    func testWithReadingsThereIsNoLine() throws {
        let phone = phone()
        let motion = try motion(phone)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        var shown = 0
        run(for: 5) {
            if !lines(phone).isEmpty { shown += 1 }
            motion.readingForTesting()
        }
        XCTAssertEqual(shown, 0, "not for a moment")
    }

    /// The countdown, as laid out, shows the line. A guard: `testTheLineStopsNoArm` reads the list, not the screen.
    func testTheCountdownShowsTheLine() async throws {
        let phone = phone(countdown: 60)
        let screen = try layOut(ArmingView().environmentObject(phone.engine).environmentObject(phone.entitlements)
            .environmentObject(phone.settings))
        defer { screen.close() }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        defer { phone.engine.cancelArming() }
        let shown = await Item265Rig.waitUntil(timeout: 8) {
            screen.recorder.shown.contains(Self.noReadingsWords) && !screen.recorder.shown.contains(ArmCheck.heading)
        }
        XCTAssertTrue(shown, "\(screen.recorder.shown)")
        XCTAssertEqual(phone.engine.state, .arming, "the countdown - a control")
    }

    /// The first arming screen, as laid out: no green line until the first reading, which may yet not come, though all else is
    /// well; the orange line once it is late; the green one at the reading. Red: green at once.
    func testNothingToFixWaitsForTheFirstReading() async throws {
        MotionMonitor.sensorForTesting = true
        let phone = try await Item265Rig.phone()
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.freeStorageForTesting = { 50_000_000_000 }
        phone.engine.batteryForTesting = { (1.0, .unplugged) }
        let motion = try XCTUnwrap(phone.engine.motionMonitorForTesting, "the Motion tripwire - a control")
        var uptime: TimeInterval = 1_000
        motion.uptimeForTesting = { uptime }
        let screen = try layOut(ArmingView().environmentObject(phone.engine).environmentObject(phone.entitlements)
            .environmentObject(phone.settings))
        defer { screen.close() }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let settled = await Item265Rig.waitUntil(timeout: 5) {
            screen.recorder.shown.contains(ArmCheck.heading) && !phone.checks.saved.isEmpty && !phone.engine.iCloudCheckingAtArm
                && !screen.recorder.shown.contains(ArmCheck.iCloudCheckingLine)
        }
        XCTAssertTrue(settled, "iCloud has answered: \(screen.recorder.shown) - a control")
        XCTAssertEqual(ArmCheck.lines(phone.engine.armCheckInput).filter { $0.level != .grey }.map(\.text), [], "nothing else to say - a control")
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "the first reading is awaited: \(screen.recorder.shown)")
        uptime += 4
        let late = await Item265Rig.waitUntil(timeout: 5) { screen.recorder.shown.contains(Self.noReadingsWords) }
        XCTAssertTrue(late, "late, it is said: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "nor beside its line")
        motion.readingForTesting()
        let green = await Item265Rig.waitUntil(timeout: 5) {
            screen.recorder.shown.contains(ArmCheck.nothingToFix) && !screen.recorder.shown.contains(Self.noReadingsWords)
        }
        XCTAssertTrue(green, "at the first reading: \(screen.recorder.shown)")
    }

    private struct Screen {
        let recorder: OnScreenRecorder
        let window: UIWindow

        @MainActor func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    /// A view on a screen that stays up, and the texts it shows.
    private func layOut<V: View>(_ view: V) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "a scene - a control")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 402, height: 874))
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, window: window)
    }

    /// The line is on the countdown too, and stops nothing: the phone arms. Red: no line.
    func testTheLineStopsNoArm() {
        let phone = phone(countdown: 8)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        defer { phone.engine.disarm() }
        XCTAssertEqual(phone.engine.state, .arming, "the countdown - a control")
        XCTAssertTrue(Rig.pump(until: { !lines(phone).isEmpty }, timeout: 6), "said on the countdown")
        XCTAssertTrue(Rig.pump(until: { phone.engine.state == .armed }, timeout: 12), "armed")
        XCTAssertEqual(lines(phone), [], "and not kept for the next arm")
    }

    /// iOS keeps motion data from Malinois: said at the ARM tap. Red: none.
    func testMotionDataNotAllowedIsSaid() {
        MotionMonitor.notAllowedForTesting = true
        let phone = phone()
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertEqual(lines(phone), [Self.notAllowedWords])
    }

    /// iOS says that there is no sensor: said at the ARM tap. Red: none.
    func testNoSensorIsSaid() {
        let phone = phone(sensor: false)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertEqual(lines(phone), [Self.noSensorWords])
    }

    /// Device motion off has its own line and none of these (a guard: green before the change).
    func testDeviceMotionOffHasItsOwnLineAlone() {
        let phone = phone(sensors: [.touch])
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        run(for: 4.5)
        XCTAssertEqual(lines(phone), [])
        XCTAssertTrue(ArmCheck.lines(phone.engine.armCheckInput).contains { $0.text == ArmCheck.motionOffLine }, "its own")
    }

    // MARK: - The "armed" entry

    /// A calibration that got no reading is said in the "armed" entry, its row shown whole and its sensitivity recorded
    /// without a bar. Red: "Monitoring armed", nothing recorded.
    func testTheArmedEntrySaysThatTheCalibrationGotNoReadings() throws {
        let phone = phone()
        try motion(phone).calibrationReadingsForTesting = []   // none, wherever the test runs
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let entry = try XCTUnwrap(armedEntry(phone), "the entry - a control")
        XCTAssertEqual(entry.sensorSummary, Self.armedWords)
        XCTAssertNil(entry.motionJoltBarMicroG, "no bar")
        XCTAssertEqual(entry.motionSensitivity, "medium")
        XCTAssertNil(EventRow.summaryLineLimit(for: entry), "the row whole")
    }

    /// With readings, or with Device motion off, the entry's words are as before; so are another device's copy's and an
    /// older record's (a guard: green before the change).
    func testTheArmedEntrysWordsAreAsBeforeOtherwise() throws {
        let whole = phone()
        try motion(whole).calibrationReadingsForTesting = [0.004, 0.005, 0.006]
        Rig.arm(whole)
        XCTAssertEqual(armedEntry(whole)?.sensorSummary, "Monitoring armed", "with readings")
        whole.engine.disarm()
        let off = phone(sensors: [.touch])
        Rig.arm(off)
        XCTAssertEqual(armedEntry(off)?.sensorSummary, "Monitoring armed", "Device motion off")
        off.engine.disarm()
        for (sensitivity, device) in [("medium", "iPhone Air"), (nil, nil), ("unknown", nil)] as [(String?, String?)] {
            var record = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .localOnly,
                               stateChange: "armed", sourceDevice: device)
            record.motionSensitivity = sensitivity
            XCTAssertEqual(record.sensorSummary, "Monitoring armed", "\(sensitivity ?? "none"), \(device ?? "this phone")")
        }
    }
}
