//
//  Item290OffScreenTests.swift
//  MalinoisTests
//
//  BACKLOG 290 (the audit of the tests, 2026-12-22, its findings 163 to 165): someone sends an armed Malinois off the screen, and it
//  comes back. Driven by the scene's phase through the app's first screen, as iOS does it (`Item290AppOnScreen`).
//

import XCTest
@testable import Malinois

@MainActor
final class Item290OffScreenTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290OffScreen")
        MainActor.assumeIsolated { KeychainService.wipeStalePINData() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { KeychainService.wipeStalePINData() }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The app on screen, its armed screen up.
    private func armedApp(_ configure: (AppSettings) -> Void = { _ in }) async throws
        -> (phone: Item265Phone, app: Item290AppOnScreen) {
        try Item290AppOnScreen.setPIN()
        let phone = try await Item265Rig.phone {
            $0.gracePeriodSeconds = 0
            configure($0)
        }
        let app = try Item290AppOnScreen(phone)
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed - a control")
        // Drawn, and with its touch layer in place: a touch before that reaches nobody (iOS 18.0, 2026-12-25).
        let up = await Item265Rig.waitUntil(timeout: 5) {
            app.draw()
            return app.recorder.shown.contains("Touch tripwire") && app.recorder.actions[ArmedView.touchPress + ": down"] != nil
        }
        XCTAssertTrue(up, "the armed screen is up - a control: \(app.recorder.shown)")
        return (phone, app)
    }

    private func departures(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.interrupted == true && !$0.isMirrored }
    }

    private func returns(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.stateChange.flatMap(Event.resumedSeconds(kind:)) != nil && !$0.isMirrored }
    }

    /// Someone sends Malinois to the background while it is armed: the log says so at once and the other devices are told; the
    /// return says how long nothing was watched, and the next departure has an entry of its own.
    func testLeavingTheScreenWhileArmedIsRecordedAlertedAndEndedByTheReturn() async throws {
        let (phone, app) = try await armedApp()
        defer { app.close(); phone.engine.disarm() }
        await app.leave()
        XCTAssertEqual(departures(phone).map(\.interruptionCause), [InterruptionCause.backgrounded.rawValue],
                       "one entry, that Malinois was sent to the background")
        let left = try XCTUnwrap(departures(phone).first)
        let record = "meta-v2-" + left.id.uuidString
        let alerted = await Item265Rig.waitUntil(timeout: 5) { phone.saves.landed("meta-v2-").contains(record) }
        XCTAssertTrue(alerted, "the other devices' alert is its record in iCloud")
        XCTAssertEqual(returns(phone).count, 0, "still away")
        await app.comeBack()
        XCTAssertEqual(returns(phone).count, 1, "the return says how long nothing was watched")
        await app.leave()
        XCTAssertEqual(departures(phone).count, 2, "the second departure is recorded too")
        await app.comeBack()
        XCTAssertEqual(returns(phone).count, 2)
    }

    /// Away and back three times while nothing is drawn, as with a busy main thread: each departure and each return is written. Red: none was, since the
    /// scene's phase stood at the end where it had stood at the beginning.
    func testAwayAndBackWithNothingDrawnIsRecorded() async throws {
        let (phone, app) = try await armedApp()
        defer { app.close(); phone.engine.disarm() }
        for time in 1...3 {
            app.draw()
            try await Task.sleep(for: .milliseconds(100))
            app.awayAndBackUndrawn()
            app.draw()
            try await Task.sleep(for: .milliseconds(300))
            app.draw()
            XCTAssertEqual(departures(phone).count, time, "departure \(time) is written")
            XCTAssertEqual(returns(phone).count, time, "return \(time) is written")
        }
    }

    /// iOS's notice that Malinois is in the background says by itself that it is not in front, should the one before it have reached nobody. A guard.
    func testTheBackgroundAloneSaysThatMalinoisIsNotInFront() async throws {
        let (phone, app) = try await armedApp()
        defer { app.close(); phone.engine.disarm() }
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(phone.engine.sceneIsActive, true, "a control: in front")
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(phone.engine.sceneIsActive, false)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    /// Malinois leaves the screen, and before anything is drawn its calibration ends. It has heard of the departure by then, so it doesn't go live there, where iOS would
    /// stop it within seconds and the iPhone would count as armed; and as it is back, the log says that arming did not complete. Red: it heard of a departure as its
    /// first screen was drawn, and went live.
    func testACalibrationThatEndsOffTheScreenArmsNothing() async throws {
        try Item290AppOnScreen.setPIN()
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 60   // the test ends it
        let phone = try await Item265Rig.phone(timing: timing) { $0.gracePeriodSeconds = 0 }
        let app = try Item290AppOnScreen(phone)
        defer { app.close(); phone.engine.disarm() }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        let calibrates = await Item265Rig.waitUntil(timeout: 5) { phone.engine.sessionPhase == .calibrating }
        XCTAssertTrue(calibrates, "a control")
        guard case .arming(_, .calibrating(let run)) = phone.engine.armedSession.stage else { return XCTFail("its run - a control") }
        app.draw()

        app.awayAndBackUndrawn(only: [.inactive, .background])
        phone.engine.armingFlow.finishCalibrationAndArm(run: run)
        XCTAssertFalse(phone.engine.isLive, "nothing goes live off the screen")
        XCTAssertEqual(departures(phone).map(\.interruptionCause), [InterruptionCause.backgroundedDuringCountdown.rawValue], "the departure is written")
        await app.comeBack()
        XCTAssertEqual(phone.engine.sessionPhase, .disarmed)
        let kinds = phone.store.events.compactMap(\.stateChange)
        XCTAssertEqual(kinds.filter { $0 == Event.stayedDisarmedKind }.count, 1, "the log says that arming did not complete: \(kinds)")
        XCTAssertFalse(kinds.contains("armed"), "and never that it was armed")
    }

    /// Control Center over the armed screen stops no tripwire, so it is no departure and uses up none of the five; leaving
    /// right after it is one. Nor does a touch take the armed screen away while its photo is being taken: otherwise further touches in
    /// that time leave no trace, the PIN pad can't be opened, and in the light appearance a white page gives Malinois away (BACKLOG 290,
    /// the audit's 351).
    func testControlCenterOverTheArmedScreenIsNoDeparture() async throws {
        let (phone, app) = try await armedApp {
            $0.enabledSensors.insert(.camera)
            $0.captureMode = .photo
            $0.cameraPosition = .front
        }
        defer { app.close(); phone.engine.disarm() }
        phone.camera.holdStills = true
        app.recorder.actions[ArmedView.touchPress + ": down"]?()
        let answering = await Item265Rig.waitUntil(timeout: 5) { phone.engine.state == .triggered && !phone.camera.stills.isEmpty }
        XCTAssertTrue(answering, "a touch, its photo being taken - a control")
        let left = await Item265Rig.waitUntil(timeout: 0.6) { !app.recorder.shown.contains("Touch tripwire") }   // longer than a change of screens
        XCTAssertFalse(left, "the armed screen stays up while Malinois answers")
        XCTAssertNotNil(app.recorder.actions[ArmedView.touchPress + ": down"], "and hears the next touch")
        app.recorder.actions[ArmedView.touchPress + ": up"]?()
        phone.camera.releaseStills()
        let answered = await Item265Rig.waitUntil(timeout: 5) { phone.engine.state == .armed }
        XCTAssertTrue(answered, "answered, and armed as before - a control")
        await app.cover()
        XCTAssertEqual(departures(phone).count, 0, "covered, not left")
        await app.uncover()
        XCTAssertEqual(departures(phone).count, 0, "nor once it is gone")
        XCTAssertEqual(returns(phone).count, 0, "and no return from anywhere")
        await app.leave()
        XCTAssertEqual(departures(phone).count, 1, "leaving is one")
    }
}
