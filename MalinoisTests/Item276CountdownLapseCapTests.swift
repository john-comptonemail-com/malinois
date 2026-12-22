//
//  Item276CountdownLapseCapTests.swift
//  MalinoisTests
//
//  BACKLOG 276, feature 4's neon-6 (Gemini 4 Neon's, item 275; rare compound, Medium; 1.16 RULED (a)): the times
//  Malinois leaves the screen during the countdown, or calibration before its card, under the cap of five an armed
//  session's lapses have (ADR 0115), counted across countdowns as a cancelled countdown's run is since 1.8.2. The run's
//  first five are recorded and alerted as before; the sixth writes one quiet entry saying later ones are not; later ones
//  write and send nothing, through Cancel and ARM again and a relaunch, until an armed session goes live or ten minutes
//  pass with none. Written before the change, red at that commit.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item276CountdownLapseCapTests: XCTestCase {
    /// The sixth lapse's entry, in the owner's approved words (2026-12-15: "yes, wording approved, as you recommend").
    static let capWords = "Malinois left the screen again while arming: later times are not recorded or sent to your "
        + "other devices or this iPhone's paired Apple Watch until a new count starts, unless Malinois is closed or the "
        + "iPhone restarts during one. A new count starts when Malinois arms, or when the iPhone dates a departure "
        + "earlier than the last one or at least ten minutes later."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276LapseCap")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Rig

    /// The group's Pro phone (a minute's countdown, Guided Access off, Cross-device alerts and backup on, iCloud's saves
    /// noted), its countdown started.
    private func countingDown(timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                              configure: (AppSettings) -> Void = { _ in },
                              file: StaticString = #filePath, line: UInt = #line) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone(timing: timing, configure: configure)
        startCountdown(phone.engine, file: file, line: line)
        return phone
    }

    private func startCountdown(_ engine: MonitoringEngine, file: StaticString = #filePath, line: UInt = #line) {
        engine.beginArming()
        engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(engine.state, .arming, "the countdown runs", file: file, line: line)
    }

    /// This phone's records of a lapse before the sensors ran.
    private func lapses(_ store: EventStore) -> [Event] {
        store.events.filter {
            !$0.isMirrored && $0.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue
        }
    }

    private func capEntries(_ store: EventStore) -> [Event] {
        store.events.filter { $0.stateChange == Event.countdownLapsesCappedKind }
    }

    /// The names of `events`' records that went up to iCloud, each once however often it was tried: each lapse's record
    /// is the other devices' alert.
    private func sent(_ phone: Item265Phone, _ events: [Event]) -> Set<String> {
        let names = Set(events.map { "meta-v2-" + $0.id.uuidString })
        return Set(phone.saves.attempted("meta-v2-")).intersection(names)
    }

    /// Malinois leaves the screen and comes back.
    private func leaveAndReturn(_ engine: MonitoringEngine) async {
        engine.handleEnteredBackground()
        engine.handleScenePhase(true)
        try? await Task.sleep(nanoseconds: 5_000_000)
    }

    // MARK: - The cap

    /// Five lapses in a countdown: five records and five alerts, as before (a control).
    func testTheFirstFiveLapsesAreRecordedAndAlertedAsBefore() async throws {
        let phone = try await countingDown()
        defer { phone.engine.cancelArming() }
        for _ in 0..<5 { await leaveAndReturn(phone.engine) }
        let records = lapses(phone.store)
        XCTAssertEqual(records.count, 5)
        let alerted = await Item265Rig.waitUntil(timeout: 3) { self.sent(phone, records).count == 5 }
        XCTAssertTrue(alerted, "five alerts: \(sent(phone, records))")
        XCTAssertTrue(capEntries(phone.store).isEmpty, "no entry yet")
    }

    /// The sixth lapse writes the entry and no record or alert; ten more write and send nothing. Red: a record and an
    /// alert for each.
    func testTheSixthLapseWritesTheEntryAndLaterOnesNothing() async throws {
        let phone = try await countingDown()
        defer { phone.engine.cancelArming() }
        for _ in 0..<5 { await leaveAndReturn(phone.engine) }
        let firstFive = lapses(phone.store)
        await leaveAndReturn(phone.engine)
        XCTAssertEqual(lapses(phone.store).count, 5, "the sixth writes no record")
        XCTAssertEqual(capEntries(phone.store).count, 1, "the entry, once")
        XCTAssertEqual(capEntries(phone.store).first?.sensorSummary, Self.capWords, "in its words")
        for _ in 0..<10 { await leaveAndReturn(phone.engine) }
        XCTAssertEqual(lapses(phone.store).count, 5, "ten more: no record")
        XCTAssertEqual(capEntries(phone.store).count, 1, "and no second entry")
        try await Task.sleep(nanoseconds: 500_000_000)
        let others = phone.saves.attempted("meta-v2-").filter { name in
            !firstFive.contains { name == "meta-v2-" + $0.id.uuidString }
        }
        XCTAssertEqual(others, [], "no alert past the fifth")
        XCTAssertEqual(WatchAlertRelay.alerts(for: capEntries(phone.store), alertsOn: true, proActive: true), [],
                       "the entry alerts no watch")
    }

    /// ARM, five lapses, Cancel, ARM again: the count goes on, so the next lapse is the sixth. Red: a new count at each
    /// countdown, a record for each.
    func testTheCountGoesOnThroughCancelAndARMAgain() async throws {
        let phone = try await countingDown()
        for _ in 0..<5 { await leaveAndReturn(phone.engine) }
        phone.engine.cancelArming()
        startCountdown(phone.engine)
        await leaveAndReturn(phone.engine)
        XCTAssertEqual(lapses(phone.store).count, 5, "the next countdown's first lapse is the run's sixth: no record")
        XCTAssertEqual(capEntries(phone.store).count, 1, "the entry")
        phone.engine.cancelArming()
        startCountdown(phone.engine)
        for _ in 0..<3 { await leaveAndReturn(phone.engine) }
        phone.engine.cancelArming()
        XCTAssertEqual(lapses(phone.store).count, 5, "a third countdown: still none")
        XCTAssertEqual(capEntries(phone.store).count, 1, "and no second entry")
    }

    /// A lapse during calibration before its card counts in the same run. Red: recorded.
    func testALapseDuringCalibrationCountsInTheRun() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 3
        let phone = try await countingDown(timing: timing) { $0.gracePeriodSeconds = 1 }
        defer { phone.engine.disarm() }
        for _ in 0..<5 { await leaveAndReturn(phone.engine) }
        let calibrating = await Item265Rig.waitUntil(timeout: 5) { phone.engine.sessionPhase == .calibrating }
        XCTAssertTrue(calibrating, "calibration, its card not yet up")
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(lapses(phone.store).count, 5, "the sixth, during calibration: no record")
        XCTAssertEqual(capEntries(phone.store).count, 1, "the entry")
    }

    /// Four lapses, then a fifth that closes Malinois from the app switcher during the countdown, and Malinois opened
    /// again: the relaunched app's first countdown lapse is the run's sixth. Red: the count starts again at the relaunch.
    func testARelaunchDoesNotStartTheCountAgain() async throws {
        let phone = try await countingDown()
        for _ in 0..<4 { await leaveAndReturn(phone.engine) }
        phone.engine.handleEnteredBackground()   // the fifth, recorded, then the app is closed
        XCTAssertEqual(lapses(phone.store).count, 5, "five recorded before the close")
        let relaunched = TestIsolation.track(MonitoringEngine(settings: phone.settings, eventStore: phone.store,
                                                              cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                              entitlements: ProEntitlements(resolvedAs: .trial),
                                                              timing: EngineCharacterizationTests.fastTiming))
        relaunched.simulateConnectivityForTesting(online: true)
        relaunched.outputVolumeForTesting = { 1.0 }
        relaunched.devicePasscodeMissingForTesting = false
        relaunched.settingsWereResetForTesting = false
        try await Task.sleep(nanoseconds: 200_000_000)
        startCountdown(relaunched)
        defer { relaunched.cancelArming() }
        await leaveAndReturn(relaunched)
        XCTAssertEqual(lapses(phone.store).count, 5, "the relaunched app's first lapse is the run's sixth: no record")
        XCTAssertEqual(capEntries(phone.store).count, 1, "the entry")
    }

    /// Past the cap a lapse writes nothing and leaves the flag a relaunch reads unset, so Malinois closed during that lapse
    /// is recorded at the next launch ("Arming did not complete"), as the entry says ("unless Malinois is closed or the
    /// iPhone restarts during one"). A guard written after the fix: it fails with the flag set for every lapse.
    func testMalinoisClosedDuringALapsePastTheCapIsRecordedAtTheNextLaunch() async throws {
        let phone = try await countingDown()
        for _ in 0..<6 { await leaveAndReturn(phone.engine) }   // five records, then the entry
        phone.engine.handleEnteredBackground()   // the seventh, not recorded, then the app is closed
        XCTAssertEqual(lapses(phone.store).count, 5, "the seventh is not recorded as it happens")
        XCTAssertFalse(phone.store.events.contains { $0.stateChange == "armingInterrupted" }, "nothing yet")
        let relaunched = TestIsolation.track(MonitoringEngine(settings: phone.settings, eventStore: phone.store,
                                                              cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                              entitlements: ProEntitlements(resolvedAs: .trial),
                                                              timing: EngineCharacterizationTests.fastTiming))
        let recorded = await Item265Rig.waitUntil(timeout: 3) {
            phone.store.events.contains { $0.stateChange == "armingInterrupted" }
        }
        XCTAssertTrue(recorded, "the next launch records it")
        relaunched.disarm()
    }

    // MARK: - What ends a run (guards: each passes before the change too)

    /// An armed session going live ends the run: the next countdown's lapses are recorded again.
    func testAnArmedSessionGoingLiveEndsTheRun() async throws {
        let phone = try await countingDown()
        for _ in 0..<6 { await leaveAndReturn(phone.engine) }
        phone.engine.cancelArming()
        phone.settings.gracePeriodSeconds = 0
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed: an armed session went live")
        phone.engine.disarm()
        phone.settings.gracePeriodSeconds = 60
        let before = lapses(phone.store).count
        startCountdown(phone.engine)
        defer { phone.engine.cancelArming() }
        await leaveAndReturn(phone.engine)
        XCTAssertEqual(lapses(phone.store).count, before + 1, "a new run: its first lapse recorded")
    }

    /// A lapse ten minutes or more after the run's last starts a new run, recorded.
    func testTenMinutesAfterTheRunsLastLapseANewRunStarts() async throws {
        let phone = try await countingDown()
        defer { phone.engine.cancelArming() }
        for _ in 0..<6 { await leaveAndReturn(phone.engine) }
        let before = lapses(phone.store).count
        age(by: MonitoringEngine.cancelRunGap + 1)
        await leaveAndReturn(phone.engine)
        XCTAssertEqual(lapses(phone.store).count, before + 1, "a new run: its first lapse recorded")
    }

    /// A lapse dated before the run's last (the clock moved back) starts a new run, recorded, as a cancel's does.
    func testAClockMovedBackStartsANewRun() async throws {
        let phone = try await countingDown()
        defer { phone.engine.cancelArming() }
        for _ in 0..<6 { await leaveAndReturn(phone.engine) }
        let before = lapses(phone.store).count
        age(by: -3_600)
        await leaveAndReturn(phone.engine)
        XCTAssertEqual(lapses(phone.store).count, before + 1, "a new run: its first lapse recorded")
    }

    /// The saved run's last lapse moved `seconds` into the past (negative: into the future), as the cancel's run is aged
    /// by its tests; nothing when no run is saved.
    private func age(by seconds: TimeInterval) {
        let defaults = UserDefaults.standard
        guard var run = defaults.dictionary(forKey: MonitoringEngine.countdownLapseRunKey),
              let last = run["last"] as? TimeInterval else { return }
        run["last"] = last - seconds
        defaults.set(run, forKey: MonitoringEngine.countdownLapseRunKey)
    }

    // MARK: - The end look's round: f4e1, a countdown departure and the armed session after it (gpt6.3-astra)

    /// Malinois opened again on the same log, as after a close or a crash: a fresh engine with the rig's stand-ins.
    private func relaunch(_ phone: Item265Phone) async throws -> MonitoringEngine {
        let engine = TestIsolation.track(MonitoringEngine(settings: phone.settings, eventStore: phone.store,
                                                          cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming))
        engine.simulateConnectivityForTesting(online: true)
        engine.outputVolumeForTesting = { 1.0 }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        return engine
    }

    /// This phone's interruption records that name `session`: what ends its row on the other devices' Home, from their
    /// arm on (`Heartbeat.armedOtherDevices`).
    private func stops(_ store: EventStore, naming session: String?) -> [Event] {
        store.events.filter { !$0.isMirrored && $0.interrupted == true && $0.armedSession == session }
    }

    /// The first ordering in astra's table (a guard): a departure before the card, still counting down at the close. The
    /// recorded departure covers the close: the next launch writes no record of its own.
    func testADepartureStillCountingDownAtTheCloseCoversIt() async throws {
        let phone = try await countingDown()
        phone.engine.handleEnteredBackground()   // the first departure, recorded, then the app is closed
        XCTAssertEqual(lapses(phone.store).count, 1)
        let relaunched = try await relaunch(phone)
        defer { relaunched.disarm() }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(lapses(phone.store).count, 1, "one record of the countdown's end")
        XCTAssertFalse(phone.store.events.contains { $0.stateChange == "armingInterrupted" }, "and no second")
    }

    /// The second ordering: a departure before the card, the armed session live while Malinois is still away, then a
    /// close with no return. The countdown's record stays, and the next launch writes the armed session's stop, which
    /// ends its row on the other devices. Red: the countdown's flag covered the armed session, and no stop was written.
    func testAnArmedSessionThatWentLiveWhileAwayGetsItsOwnStop() async throws {
        let phone = try await countingDown { $0.gracePeriodSeconds = 1 }
        phone.engine.handleEnteredBackground()   // the departure before the card, recorded; no return
        XCTAssertEqual(lapses(phone.store).count, 1)
        let live = await Item265Rig.waitUntil(timeout: 5) { phone.engine.state == .armed }
        XCTAssertTrue(live, "the armed session went live while Malinois was away")
        let armed = try XCTUnwrap(phone.store.events.last { $0.stateChange == "armed" && !$0.isMirrored }, "its arm")
        XCTAssertNotNil(armed.armedSession, "the arm names its session")
        let relaunched = try await relaunch(phone)   // closed before any return
        defer { relaunched.disarm() }
        let stopped = await Item265Rig.waitUntil(timeout: 3) { !self.stops(phone.store, naming: armed.armedSession).isEmpty }
        XCTAssertTrue(stopped, "the next launch writes the armed session's stop")
        try await Task.sleep(nanoseconds: 300_000_000)
        let stop = stops(phone.store, naming: armed.armedSession)
        XCTAssertEqual(stop.count, 1, "one stop")
        XCTAssertTrue(stop.allSatisfy { $0.startDate >= armed.startDate }, "from the arm on, so it ends the arm's row")
        XCTAssertEqual(lapses(phone.store).count, 1, "the countdown's record stays")
    }

    /// The third ordering (a guard): a departure after the card appears is the armed session's own lapse; a close during
    /// it is covered by that lapse's record, with no second stop at the next launch.
    func testADepartureUnderTheCardCoversTheCloseOnce() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationReview = 3
        let phone = try await countingDown(timing: timing) { $0.gracePeriodSeconds = 0 }
        let card = await Item265Rig.waitUntil(timeout: 5) { phone.engine.sessionPhase == .card }
        XCTAssertTrue(card, "the Calibrated card, the sensors running")
        let armed = try XCTUnwrap(phone.store.events.last { $0.stateChange == "armed" && !$0.isMirrored }, "its arm")
        phone.engine.handleEnteredBackground()   // the armed session's own lapse, recorded; then the app is closed
        XCTAssertEqual(stops(phone.store, naming: armed.armedSession).count, 1, "the lapse's record")
        let relaunched = try await relaunch(phone)
        defer { relaunched.disarm() }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(stops(phone.store, naming: armed.armedSession).count, 1, "no second stop at the next launch")
        XCTAssertEqual(lapses(phone.store).count, 0, "no countdown departure")
    }

    // MARK: - The end look's round: the tests astra's mutations showed missing (guards: each passes before the change)

    /// f4e11: each departure past the cap, silent too, moves the run's last time: a seventh 599 seconds after the sixth
    /// and an eighth 599 seconds after the seventh are both silent; a ninth 600 seconds after the eighth starts a new run,
    /// recorded. It fails with the last time saved only up to the sixth (astra's M1).
    func testEachSilentDepartureMovesTheRunsLastTime() async throws {
        let phone = try await countingDown()
        defer { phone.engine.cancelArming() }
        for _ in 0..<6 { await leaveAndReturn(phone.engine) }   // five records, then the entry
        age(by: 599)
        await leaveAndReturn(phone.engine)   // the seventh: the run goes on, silent
        XCTAssertEqual(lapses(phone.store).count, 5, "599 seconds after the sixth: silent")
        age(by: 599)
        await leaveAndReturn(phone.engine)   // the eighth, 599 seconds after the seventh
        XCTAssertEqual(lapses(phone.store).count, 5, "599 seconds after the seventh: silent")
        age(by: 600)
        await leaveAndReturn(phone.engine)   // the ninth, 600 seconds after the eighth: a new run
        XCTAssertEqual(lapses(phone.store).count, 6, "600 seconds after the eighth: recorded")
        XCTAssertEqual(capEntries(phone.store).count, 1, "one entry")
    }

    /// f4e12: Malinois closed during the sixth departure (the entry's, not recorded) is recorded at the next launch, once
    /// over two launches. It fails with the relaunch's flag set on the sixth (astra's M2).
    func testMalinoisClosedDuringTheSixthDepartureIsRecordedOnceOverTwoLaunches() async throws {
        let phone = try await countingDown()
        for _ in 0..<5 { await leaveAndReturn(phone.engine) }
        phone.engine.handleEnteredBackground()   // the sixth: the entry, no record; then the app is closed
        XCTAssertEqual(capEntries(phone.store).count, 1)
        let first = try await relaunch(phone)
        defer { first.disarm() }
        let closed = await Item265Rig.waitUntil(timeout: 3) {
            phone.store.events.contains { $0.stateChange == "armingInterrupted" }
        }
        XCTAssertTrue(closed, "the first launch records the close")
        let second = try await relaunch(phone)
        defer { second.disarm() }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == "armingInterrupted" }.count, 1, "exactly one")
    }

    /// f4e13: a run of four ended by an armed session going live gives the next countdown all five of its own. It fails
    /// with the run removed at go-live only past five (astra's M3).
    func testAGoLiveAfterFourGivesTheNextCountdownAllFive() async throws {
        let phone = try await countingDown()
        for _ in 0..<4 { await leaveAndReturn(phone.engine) }
        phone.engine.cancelArming()
        phone.settings.gracePeriodSeconds = 0
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "an armed session went live")
        phone.engine.disarm()
        phone.settings.gracePeriodSeconds = 60
        startCountdown(phone.engine)
        defer { phone.engine.cancelArming() }
        for _ in 0..<5 { await leaveAndReturn(phone.engine) }
        XCTAssertEqual(lapses(phone.store).count, 9, "four, then all five of the next countdown")
        XCTAssertTrue(capEntries(phone.store).isEmpty, "no entry")
    }

    // MARK: - The follow-up look's tests, f4f4 to f4f7 (gpt6.3-astra; guards: each passes at the tip, and fails under the
    // mutation astra used, on a throwaway commit)

    /// f4f4: a departure during calibration, before the card; the armed session goes live while Malinois is away, and
    /// Malinois is closed under the card, before the screen goes covert. The countdown's flag went as the armed session
    /// went live, so the next launch writes the armed session's stop. It fails with the flag's removal moved to the
    /// covert screen (astra's M1).
    func testADepartureBeforeTheCardThenACloseUnderTheCardGetsTheArmedSessionsStop() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 1
        timing.calibrationReview = 3
        let phone = try await countingDown(timing: timing) { $0.gracePeriodSeconds = 0 }
        let calibrating = await Item265Rig.waitUntil(timeout: 3) { phone.engine.sessionPhase == .calibrating }
        XCTAssertTrue(calibrating, "calibrating, before the card")
        phone.engine.handleEnteredBackground()   // the departure before the card, recorded; no return
        XCTAssertEqual(lapses(phone.store).count, 1)
        let card = await Item265Rig.waitUntil(timeout: 5) { phone.engine.sessionPhase == .card }
        XCTAssertTrue(card, "the armed session went live while Malinois was away: the card, not yet covert")
        let armed = try XCTUnwrap(phone.store.events.last { $0.stateChange == "armed" && !$0.isMirrored }, "its arm")
        let relaunched = try await relaunch(phone)   // closed under the card
        defer { relaunched.disarm() }
        let stopped = await Item265Rig.waitUntil(timeout: 3) { !self.stops(phone.store, naming: armed.armedSession).isEmpty }
        XCTAssertTrue(stopped, "the next launch writes the armed session's stop")
        XCTAssertEqual(lapses(phone.store).count, 1, "the countdown's record stays")
    }

    /// f4f5: the same across an automatic re-arm. An armed session ends in a crash; the next launch writes its stop and
    /// re-arms; Malinois leaves the screen during the recovery's countdown, the recovered armed session goes live while it
    /// is away, and Malinois is closed. The launch after writes the recovered session's stop too: two stops, one for each
    /// armed session. It fails with the flag's removal left out of automatic re-arms (astra's M2).
    func testAnAutomaticReArmThatWentLiveWhileAwayGetsItsOwnStop() async throws {
        let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 0 }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "the first armed session went live")
        let first = try XCTUnwrap(phone.store.events.last { $0.stateChange == "armed" && !$0.isMirrored }, "its arm")
        phone.settings.gracePeriodSeconds = 1
        let recovering = try await relaunch(phone)   // a crash: the next launch re-arms by itself
        defer { recovering.disarm() }
        let counting = await Item265Rig.waitUntil(timeout: 5) {
            recovering.state == .arming && recovering.armWasAutoRecovered
        }
        XCTAssertTrue(counting, "the recovery's countdown")
        XCTAssertEqual(stops(phone.store, naming: first.armedSession).count, 1, "the first armed session's stop")
        recovering.handleEnteredBackground()   // a departure during the recovery's countdown, recorded; no return
        let live = await Item265Rig.waitUntil(timeout: 5) { recovering.sessionPhase.sensorsRunning }
        XCTAssertTrue(live, "the recovered armed session went live while Malinois was away")
        let second = try XCTUnwrap(phone.store.events.first { $0.stateChange == "armed" && !$0.isMirrored },
                                   "its arm: the newest, the log being newest first")
        XCTAssertNotEqual(second.armedSession, first.armedSession, "a second armed session")
        let relaunched = try await relaunch(phone)   // closed before any return
        defer { relaunched.disarm() }
        let stopped = await Item265Rig.waitUntil(timeout: 3) {
            !self.stops(phone.store, naming: second.armedSession).isEmpty
        }
        XCTAssertTrue(stopped, "the launch after writes the recovered armed session's stop")
        XCTAssertEqual(stops(phone.store, naming: first.armedSession).count, 1, "one stop for the first")
        XCTAssertEqual(stops(phone.store, naming: second.armedSession).count, 1, "one stop for the second")
    }

    /// f4f6: a departure exactly ten minutes after the run's last starts a new run, recorded; one 599 seconds after goes
    /// on silent. The dates are given exactly, so the time the test takes moves nothing. It fails with the run kept at
    /// exactly ten minutes (astra's M3).
    func testADepartureExactlyTenMinutesAfterTheRunsLastStartsANewRun() async throws {
        let phone = try await countingDown()
        defer { phone.engine.cancelArming() }
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        for second in 0..<6 { phone.engine.recordCountdownLapse(now: start.addingTimeInterval(Double(second))) }
        XCTAssertEqual(lapses(phone.store).count, 5, "five records, then the entry")
        XCTAssertEqual(capEntries(phone.store).count, 1)
        let sixth = start.addingTimeInterval(5)
        phone.engine.recordCountdownLapse(now: sixth.addingTimeInterval(599))   // the seventh: the run goes on, silent
        XCTAssertEqual(lapses(phone.store).count, 5, "599 seconds after the run's last: silent")
        phone.engine.recordCountdownLapse(now: sixth.addingTimeInterval(599 + MonitoringEngine.cancelRunGap))
        XCTAssertEqual(lapses(phone.store).count, 6, "exactly ten minutes after the run's last: a new run, recorded")
        XCTAssertEqual(capEntries(phone.store).count, 1, "one entry")
    }

    /// f4f7: a run of five ended by an armed session going live, then a crash with no disarm: the next launch's recovery
    /// countdown has all five of its own. It fails with the run removed at a clean disarm in place of the go-live
    /// (astra's M4).
    func testAGoLiveThenACrashGivesTheRecoveryCountdownAllFive() async throws {
        let phone = try await countingDown()
        for _ in 0..<5 { await leaveAndReturn(phone.engine) }
        XCTAssertEqual(lapses(phone.store).count, 5, "a run of five")
        phone.engine.cancelArming()
        phone.settings.gracePeriodSeconds = 0
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "an armed session went live")
        phone.settings.gracePeriodSeconds = 60
        let recovering = try await relaunch(phone)   // a crash, no disarm: the next launch re-arms by itself
        defer { recovering.disarm() }
        let counting = await Item265Rig.waitUntil(timeout: 5) {
            recovering.state == .arming && recovering.armWasAutoRecovered
        }
        XCTAssertTrue(counting, "the recovery's countdown")
        for _ in 0..<4 { await leaveAndReturn(recovering) }
        XCTAssertEqual(lapses(phone.store).count, 9, "five, then four of the recovery's countdown")
        XCTAssertTrue(capEntries(phone.store).isEmpty, "no entry")
    }

    // MARK: - The entry on the other devices

    /// The entry's copy reaches the other devices through the real decoder, in its words, and alerts no watch. Red:
    /// dropped as an unknown kind.
    func testTheEntryReachesTheOtherDevicesThroughTheDecoder() throws {
        let record = CKRecordMaker.state(kind: Event.countdownLapsesCappedKind)
        let copy = try XCTUnwrap(CloudExfiltrator.stateEvent(from: record), "the copy")
        XCTAssertEqual(copy.stateChange, Event.countdownLapsesCappedKind)
        XCTAssertEqual(copy.sensorSummary, Self.capWords)
        XCTAssertEqual(WatchAlertRelay.alerts(for: [copy], alertsOn: true, proActive: true), [], "no watch alert")
    }
}
