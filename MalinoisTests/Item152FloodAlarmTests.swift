//
//  Item152FloodAlarmTests.swift
//  MalinoisTests
//
//  BACKLOG 152's lead 5 (1.8.2's step 23; the owner's ruling (a)). With "Alarm on suspected attack" off, a sensor flood's
//  coalesced trips did not extend the running alert or siren: it went quiet one window (8 s, or 28 s for a ramped siren)
//  into the flood while the tampering went on. Coalesced trips now keep a running alarm up, as a trip during a capture
//  does; they never start one that is not running, and Stealth stays silent. With the setting on, the flood's escalation
//  already kept it up (unchanged). Written before the change, red at that commit.
//

import XCTest
@testable import Malinois

@MainActor
final class Item152FloodAlarmTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem152FloodAlarm")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Helpers

    /// The alarm's window in these tests (`alertDuration`, no siren ramp): long enough that no trip of `keepTripping` comes after it on a slow Mac.
    private let window: TimeInterval = 1

    private func waitFor(_ condition: () -> Bool, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        return condition()
    }

    private func pause(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// A watch armed with the given response, "Alarm on suspected attack" as given, a photo per capture, and a flood
    /// that outlasts the test; the flood threshold's trips taken and the onset tripped, its record the anchor.
    private func floodUnderWay(alarmOnSuspectedAttack: Bool, response: ResponseMode) async -> MonitoringEngine {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sustainedIdleClear = 30
        timing.alertDuration = window
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.jammingResponse = alarmOnSuspectedAttack
        settings.responseMode = response
        settings.sirenRampUp = false
        settings.captureMode = .photo
        settings.cameraPosition = .front
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(),
                                                          cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: timing))
        engine.beginArming()
        engine.confirmGuidedAccessAndStartGrace()
        let armed = await waitFor({ engine.state == .armed }, timeout: 5)
        XCTAssertTrue(armed, "armed")
        for _ in 0..<MonitoringEngine.floodTripThreshold {
            engine.handleTrip(.motion)
            let settled = await waitFor({ engine.state == .armed }, timeout: 3)
            XCTAssertTrue(settled)
        }
        engine.handleTrip(.motion)   // the onset
        let anchored = await waitFor({ engine.state == .armed && engine.liveFloodAnchorID != nil }, timeout: 3)
        XCTAssertTrue(anchored, "the flood's anchor")
        return engine
    }

    /// Coalesced trips, one every quarter window, for `seconds`.
    private func keepTripping(_ engine: MonitoringEngine, for seconds: TimeInterval) async {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            engine.handleTrip(.motion)
            await pause(window / 4)
        }
    }

    // MARK: - Lead 5

    /// The setting off: the alarm the onset raised stays up while the flood goes on, and fades once the trips stop. The same one, by its number: since a faded one
    /// comes back with the next trip, one that is up says nothing of whether it stayed.
    func testCoalescedFloodTripsKeepARunningAlarmUp() async throws {
        let engine = await floodUnderWay(alarmOnSuspectedAttack: false, response: .alert)
        engine.handleTrip(.motion)   // coalesced
        let first = try XCTUnwrap(engine.alarm.up?.number, "the alarm is up")
        await keepTripping(engine, for: window * 2.5)
        XCTAssertEqual(engine.alarm.up?.number, first, "still up while the flood goes on")
        let faded = await waitFor({ !engine.alertActive }, timeout: window * 4)
        XCTAssertTrue(faded, "it fades once the trips stop")
        engine.disarm()
    }

    /// An alarm that has faded comes back with the next coalesced trip: the phone was put down for a moment, and is handled again (BACKLOG 290, the response page's
    /// change 7; from 1.8.2 to 1.16 it stayed off). Red: it did.
    func testACoalescedTripBringsAFadedAlarmBack() async {
        let engine = await floodUnderWay(alarmOnSuspectedAttack: false, response: .alert)
        let faded = await waitFor({ !engine.alertActive }, timeout: window * 4)
        XCTAssertTrue(faded, "faded with no trip")
        engine.handleTrip(.motion)   // coalesced
        XCTAssertTrue(engine.alertActive, "back")
        engine.disarm()
    }

    /// Control: Stealth raises no alarm, and coalesced trips start none.
    func testStealthStaysSilentThroughAFlood() async {
        let engine = await floodUnderWay(alarmOnSuspectedAttack: false, response: .stealth)
        await keepTripping(engine, for: window * 2)
        XCTAssertFalse(engine.alertActive, "Stealth: no alarm")
        engine.disarm()
    }

    /// With "Alarm on suspected attack" on, the flood's escalation keeps the warning up, the same one, in Alert and in Stealth, where only an attack shows one.
    func testWithTheSettingOnTheEscalationKeepsItUp() async throws {
        for response in [ResponseMode.alert, .stealth] {
            let engine = await floodUnderWay(alarmOnSuspectedAttack: true, response: response)
            engine.handleTrip(.motion)   // coalesced
            XCTAssertEqual(engine.escalation, .flood, "\(response): a flood's - a control")
            let first = try XCTUnwrap(engine.alarm.up?.number)
            await keepTripping(engine, for: window * 2.5)
            XCTAssertEqual(engine.alarm.up?.number, first, "\(response): kept up by the flood's escalation")
            engine.disarm()
        }
    }
}
