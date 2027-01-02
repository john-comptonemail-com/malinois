//
//  Item290PINWaitLineTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.18's row 88 (words-later.md, 65; approved by the developer, 2026-12-26): from the fifth wrong PIN in a row on Malinois takes no PIN for a
//  time, and ARM works all the same. Whoever arms then can't disarm or stop a siren until the wait is over, and no screen said so. Written before the line, red
//  at that commit unless marked a guard.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290PINWaitLineTests: XCTestCase {
    private static let eightMinutes = "Too many wrong PINs. You can't disarm for the next 8 minutes."
    private static let theNextMinute = "Too many wrong PINs. You can't disarm for the next minute."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290PINWaitLine")
    }

    override func tearDown() {
        MainActor.assumeIsolated {   // a wait left behind would stand in every other test's arming list
            KeychainService.clocksForTesting = nil
            KeychainService.wipeStalePINData()
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The words

    /// The minutes are rounded up, so that the line never says less than the wait, and it changes once a minute, which keeps it quiet for VoiceOver. Red: no line.
    func testTheLineSaysForHowLong() {
        let said = [(3_600.0, "for the next 60 minutes."), (480, "for the next 8 minutes."), (479.2, "for the next 8 minutes."), (61, "for the next 2 minutes."),
                    (60, "for the next minute."), (30, "for the next minute."), (0.4, "for the next minute.")]
        for (seconds, end) in said {
            let line = ArmCheck.lines(.init(minutesWithoutAPIN: ArmCheck.minutes(ofAWait: seconds))).first
            XCTAssertEqual(line?.text, "Too many wrong PINs. You can't disarm " + end, "\(seconds)")
            XCTAssertEqual(line?.level, .orange)
            XCTAssertNotNil(line.flatMap { UIImage(systemName: $0.systemImage) }, "an SF Symbol this iOS has")
        }
        for seconds in [0, -5] as [TimeInterval] {
            XCTAssertFalse(ArmCheck.lines(.init(minutesWithoutAPIN: ArmCheck.minutes(ofAWait: seconds))).contains { $0.text.contains("wrong PINs") }, "no wait")
        }
    }

    /// It is a problem, so no "Nothing to fix." stands beside it. It comes after what is wrong with the log and the settings, and before iCloud's lines.
    func testItStandsAfterTheLogsLinesAndTakesNothingToFixAway() {
        XCTAssertTrue(ArmCheck.showsNothingToFix(ArmCheck.lines(.init())), "a control")
        XCTAssertFalse(ArmCheck.showsNothingToFix(ArmCheck.lines(.init(minutesWithoutAPIN: 8))))
        let all = ArmCheck.lines(.init(logNotSaving: true, settingsWereReset: true, minutesWithoutAPIN: 8, backupOn: false)).map(\.text)
        XCTAssertEqual(Array(all.prefix(4)), [HomeView.logNotice, HomeView.settingsResetNotice, Self.eightMinutes, MonitoringEngine.backupOffNotice])
    }

    // MARK: - The screens

    /// Nine wrong PINs, and the owner taps ARM: the first screen says it at once, counts down with the wait, and lets it go when the wait is over, while the screen
    /// stays up. ARM is not held back. Red: nothing.
    func testTheFirstScreenSaysItUntilTheWaitIsOver() async throws {
        try lockOut(9)
        let phone = try await quietPhone()
        let screen = try layOut(ArmingView().environmentObject(phone.engine).environmentObject(phone.settings))
        defer { screen.close() }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let said = await Item265Rig.waitUntil(timeout: 5) { screen.recorder.shown.contains(Self.eightMinutes) }
        XCTAssertTrue(said, "\(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix))
        KeychainService.clocksForTesting = (awake: 10_000 + 450, asleep: 0)
        let last = await Item265Rig.waitUntil(timeout: 5) {
            screen.recorder.shown.contains(Self.theNextMinute) && !screen.recorder.shown.contains(Self.eightMinutes)
        }
        XCTAssertTrue(last, "in the last minute: \(screen.recorder.shown)")
        KeychainService.clocksForTesting = (awake: 10_000 + 481, asleep: 0)
        let over = await Item265Rig.waitUntil(timeout: 5) {
            !screen.recorder.shown.contains { $0.contains("wrong PINs") } && screen.recorder.shown.contains(ArmCheck.nothingToFix)
        }
        XCTAssertTrue(over, "the wait is over: \(screen.recorder.shown)")
    }

    /// It stands on the countdown too, the only screen that an automatic re-arm shows, and stops nothing: the phone arms.
    func testTheCountdownSaysItToo() async throws {
        try lockOut(9)
        let phone = try await quietPhone()
        let screen = try layOut(ArmingView().environmentObject(phone.engine).environmentObject(phone.settings))
        defer { screen.close() }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        defer { phone.engine.disarm() }
        XCTAssertEqual(phone.engine.state, .arming, "the countdown, which nothing holds back - a control")
        let said = await Item265Rig.waitUntil(timeout: 5) {
            screen.recorder.shown.contains(Self.eightMinutes) && !screen.recorder.shown.contains(ArmCheck.heading)
        }
        XCTAssertTrue(said, "\(screen.recorder.shown)")
    }

    /// The engine's own answers don't read the wait: the row of the test alert asks for them once a second, and the countdown several times, and each question would
    /// go to the Keychain. The screen reads it, once a second. A guard.
    func testTheEnginesAnswersDoNotReadTheWait() throws {
        try lockOut(9)
        let phone = Item265ArmingRig.phone()
        XCTAssertEqual(KeychainService.lockoutRemaining(), 480, accuracy: 1, "a control")
        XCTAssertEqual(phone.engine.armCheckInput.minutesWithoutAPIN, 0)
    }

    // MARK: - Helpers

    /// A PIN, and so many wrong ones in a row, at a clock that stands: nine give eight minutes.
    private func lockOut(_ wrong: Int) throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN("4821"))
        KeychainService.resetAttempts()
        KeychainService.clocksForTesting = (awake: 10_000, asleep: 0)
        for _ in 0..<wrong { _ = KeychainService.recordFailure() }
    }

    /// A phone with nothing else to fix.
    private func quietPhone() async throws -> Item265Phone {
        let phone = try await Item265Rig.phone()
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.freeStorageForTesting = { 50_000_000_000 }
        phone.engine.batteryForTesting = { (1.0, .unplugged) }
        return phone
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
}
