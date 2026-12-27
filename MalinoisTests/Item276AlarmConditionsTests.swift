//
//  Item276AlarmConditionsTests.swift
//  MalinoisTests
//
//  BACKLOG 276, feature 4's mythos-8, its end look's round (gpt6.3-astra at 2db5c67, "What the tests protect": "Add
//  checks for Camera off, a continuing clip and the two distinct sends"; the coordinating session's call, 2026-12-15):
//  guards of the exact conditions SECURITY.md states for "Alarm on suspected attack". Nothing in the code changes for
//  them, so they pass on both sides of the round; each pins a fact the documents now state, so a change to the behavior
//  shows as a failing test before it makes a sentence untrue.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item276AlarmConditionsTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276AlarmConditions")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The phone alone (the free tier: nothing uploads, so only the network rules can sound the siren)

    private struct Rig {
        let engine: MonitoringEngine
        let camera: FakeCamera
        let store: EventStore
    }

    /// A free-tier phone in Stealth with the switch on, armed at once, as `configure` then sets it.
    private func makeRig(timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                         _ configure: (AppSettings) -> Void = { _ in }) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.jammingResponse = true
        settings.responseMode = .stealth
        settings.cloudBackup = false
        configure(settings)
        let camera = FakeCamera()
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: camera, entitlements: ProEntitlements(resolvedAs: .free),
                                                          timing: timing, protectedDataAvailable: { true }))
        return Rig(engine: engine, camera: camera, store: store)
    }

    /// Spins the main run loop until `condition` holds or `timeout` passes.
    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return condition()
    }

    /// Spins the main run loop for `seconds`: the wait a test needs when what it checks is that nothing happens.
    private func settle(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// Online, then armed through grace (0 s), calibration and its card: a network seen while armed.
    private func armOnline(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.simulateConnectivityForTesting(online: true)
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 5), "armed", file: file, line: line)
    }

    // MARK: - A trip handled with the network gone

    /// With Camera off, a trip handled with the network gone for 2 seconds or more sounds the alarm, in Stealth, with its
    /// warning on screen and nothing captured (gpt6.3-astra-f4w3; SECURITY.md: "It applies with Camera off"). The 30-second
    /// check is far off, so the trip's end is what sounds it.
    func testWithCameraOffATripHandledWithTheNetworkGoneSoundsTheAlarm() {
        let rig = makeRig { $0.enabledSensors = [.touch] }
        armOnline(rig)
        defer { rig.engine.disarm() }
        rig.engine.simulateConnectivityForTesting(online: false)
        settle(2.2)   // past the 2 seconds
        XCTAssertNil(rig.engine.escalation, "no alarm before the trip: the 30-second check is far off")
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 3), "the trip's end sounds the alarm")
        XCTAssertTrue(rig.engine.alertActive, "its warning on screen, in Stealth")
        XCTAssertEqual(rig.camera.stills.count + rig.camera.clips.count, 0, "Camera off: nothing captured")
    }

    /// The 2 seconds are measured when the trip's handling ends, not when the sensor fired: a trip that fired with the
    /// network up, whose photo the network was lost during, sounds the alarm as its handling ends (SECURITY.md: "The 2
    /// seconds are measured at that moment, not when the sensor fired").
    func testTheTwoSecondsAreMeasuredWhenTheTripsHandlingEnds() {
        let rig = makeRig { $0.enabledSensors = [.touch, .camera]; $0.captureMode = .photo; $0.cameraPosition = .front }
        armOnline(rig)
        defer { rig.engine.disarm() }
        rig.camera.holdStills = true
        rig.engine.handleTrip(.touch)   // the sensor fires with the network up
        XCTAssertTrue(pump(until: { rig.engine.state == .triggered && !rig.camera.stills.isEmpty }, timeout: 3))
        rig.engine.simulateConnectivityForTesting(online: false)
        settle(2.2)
        XCTAssertNil(rig.engine.escalation, "nothing while the photo is taken")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 3),
                      "the handling's end, the network gone 2 seconds by then, sounds the alarm")
    }

    // MARK: - The 30-second check and a trip being handled

    /// The check on a lost network waits while a trip is being handled: a clip still recording past the check's time
    /// sounds nothing, and the check is made again as the handling ends (gpt6.3-astra-f4w2; SECURITY.md: "The check is
    /// made only while the phone is armed with no trip being handled").
    func testTheChecksWaitForATripBeingHandledThenAlarmsAtItsEnd() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 0.3
        let rig = makeRig(timing: timing) {
            $0.enabledSensors = [.touch, .camera]; $0.captureMode = .clip3; $0.cameraPosition = .front
        }
        armOnline(rig)
        defer { rig.engine.disarm() }
        let gate = Item265Gate()
        rig.camera.endClipProbeForTesting = { await gate.wait() }
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(pump(until: { !rig.camera.clips.isEmpty }, timeout: 3), "the trip's clip records")
        rig.engine.simulateConnectivityForTesting(online: false)
        settle(1.0)   // past the check's 0.3 s
        XCTAssertEqual(rig.engine.state, .triggered, "the trip is still being handled")
        XCTAssertNotEqual(rig.engine.escalation, .blackout, "the check waits for the trip")
        gate.open()
        XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 8), "the alarm as the handling ends")
    }

    /// The check made again as a trip's handling ends, with no help from the 2-second rule (gpt6.3-astra-f4x7): the
    /// check's time passes while a photo is not yet answered, and the photo is answered before 2 seconds of loss, so the
    /// trip's end decides nothing; the alarm comes from the check made again. It fails with that recheck removed
    /// (astra's mutation 4); the clip test above can pass on the 2-second rule.
    func testTheCheckMadeAgainAsATripsHandlingEndsSoundsTheAlarmBeforeTwoSecondsOfLoss() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 0.3
        let rig = makeRig(timing: timing) {
            $0.enabledSensors = [.touch, .camera]; $0.captureMode = .photo; $0.cameraPosition = .front
        }
        armOnline(rig)
        defer { rig.engine.disarm() }
        rig.camera.holdStills = true
        rig.engine.handleTrip(.touch)
        XCTAssertTrue(pump(until: { rig.engine.state == .triggered && !rig.camera.stills.isEmpty }, timeout: 3))
        rig.engine.simulateConnectivityForTesting(online: false)
        let lost = Date()
        settle(0.8)   // past the check's 0.3 s, well under 2 seconds of loss
        XCTAssertNotEqual(rig.engine.escalation, .blackout, "the check waits for the trip")
        rig.camera.releaseStills()
        XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 1), "the check made again sounds it")
        XCTAssertLessThan(Date().timeIntervalSince(lost), MonitoringEngine.offlineBlipFilter,
                          "before 2 seconds of loss: the trip's end decided nothing")
    }

    // MARK: - Siren mode's line: a trip "can" set the attack alarm off (gpt6.3-astra-f4x1)

    /// In Siren mode a trip whose network loss is under 2 seconds when its handling ends gets the mode's ordinary alarm,
    /// not the attack alarm: Siren mode's line says losing the network "can" sound the attack alarm, not that every trip
    /// does. A guard: nothing in the code changes.
    func testInSirenModeATripUnderTwoSecondsOfLossGetsTheOrdinaryAlarm() {
        let rig = makeRig { $0.responseMode = .siren; $0.enabledSensors = [.touch] }
        armOnline(rig)
        defer { rig.engine.disarm() }
        rig.engine.simulateConnectivityForTesting(online: false)
        rig.engine.handleTrip(.touch)   // at once: under 2 seconds of loss as its handling ends
        XCTAssertTrue(pump(until: { rig.engine.alertActive }, timeout: 3), "Siren mode's ordinary alarm")
        XCTAssertNil(rig.engine.escalation, "not the attack alarm: the 30-second check is far off")
    }

    // MARK: - A send to iCloud that fails on the network (the group's Pro phone, backup on)

    /// Armed in Stealth, a connection seen while armed, the launch's and the check's sweeps over.
    private func armedPhone(enrollment: CloudEnrollment? = nil, file: StaticString = #filePath,
                            line: UInt = #line) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone(enrollment: enrollment) {
            $0.gracePeriodSeconds = 0; $0.responseMode = .stealth
        }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed", file: file, line: line)
        phone.engine.runArmedCheck()
        try? await Task.sleep(nanoseconds: 100_000_000)
        await Item265Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        phone.saves.reset()
        return phone
    }

    /// An interruption's record gets only the first quick send when it is written: that send failing on the network
    /// sounds nothing, and nor does the full retry as Malinois comes back to the screen, failing the same way: only a trip's own first full send
    /// starts the alarm (BACKLOG 290, the response page's change 3; until 1.17 the retry did, gpt6.3-astra-f4w5). Red: it does.
    func testAnInterruptionsSendsFailingAreSilentTheFirstAndTheRetry() async throws {
        let phone = try await armedPhone()
        defer { phone.engine.disarm() }
        phone.saves.answer = { $0.recordID.recordName.hasPrefix("meta-v2-") ? CKError(.networkFailure) : nil }
        phone.engine.handleEnteredBackground()   // Malinois leaves the screen while armed: the interruption's record
        let written = await Item265Rig.waitUntil(timeout: 3) { phone.store.events.contains { $0.interrupted == true } }
        XCTAssertTrue(written, "the interruption's record")
        let record = try XCTUnwrap(phone.store.events.first { $0.interrupted == true })
        let name = "meta-v2-" + record.id.uuidString
        let firstSend = await Item265Rig.waitUntil(timeout: 15) { phone.saves.attempted(name).count >= 3 }
        XCTAssertTrue(firstSend, "the first send tried and failed: \(phone.saves.attempted(name))")
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(phone.saves.attempted(name).count, 3, "the first send's three tries, and nothing more")
        XCTAssertNil(phone.engine.escalation, "the first send's failure is silent")
        phone.engine.handleScenePhase(true)   // back on the screen: the retry, a full upload
        let triedAgain = await Item265Rig.waitUntil(timeout: 15) { phone.saves.attempted(name).count >= 6 }
        XCTAssertTrue(triedAgain, "the retry tried the record again, three times - a control: \(phone.saves.attempted(name).count)")
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertNil(phone.engine.escalation, "and its failure is silent")
    }

    /// Malinois checks the iCloud account before it decides whether a record may leave the iPhone, so that check failing
    /// on the network sounds the alarm with nothing sent, even for a record that stays on this iPhone: here an iPhone whose
    /// iCloud access was never verified (gpt6.3-astra-f4w4; SECURITY.md: "that check alone can start the alarm with
    /// nothing sent").
    func testTheAccountCheckAloneSoundsTheAlarmWithNothingSentForARecordThatStaysHere() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let neverVerified = CloudEnrollment(file: file, authenticate: { _ in true })
        let phone = try await armedPhone(enrollment: neverVerified)
        defer { phone.engine.disarm() }
        XCTAssertFalse(neverVerified.verified, "an iPhone whose iCloud access was never verified")
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        phone.engine.handleTrip(.touch)
        let loud = await Item265Rig.waitUntil(timeout: 15) { phone.engine.escalation == .blackout }
        XCTAssertTrue(loud, "the account check's failure sounds the alarm")
        XCTAssertEqual(phone.saves.attempts, [], "nothing sent")
        XCTAssertTrue(phone.store.events.contains { $0.triggeredSensors.contains(.touch) }, "the trip's record, on this iPhone")
    }
}
