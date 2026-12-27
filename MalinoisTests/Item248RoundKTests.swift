//
//  Item248RoundKTests.swift
//  MalinoisTests
//
//  BACKLOG item 248's first everyday item, round k (ADR 0100; the owner, 2026-11-20: "a, a, wording approved"): every
//  five minutes while armed, on every tier, Malinois tries again what failed (a waiting upload, and an alert setup that
//  failed, only one that failed), counts a connection seen at any time in the armed session for the jamming response,
//  and notes when it last ran, so the next launch's record of a restart or a kill takes that time as its start and the
//  start-up time, or its writing, as its end, and says both. Written before the change, red at that commit; the tests
//  named as guards pass on both sides.
//

import XCTest
import CloudKit
@testable import Malinois

@MainActor
final class Item248RoundKTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248K")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The characterization timing with a check (the heartbeat's tick) every fifth of a second and a short canary.
    private static let checkTiming: EngineTiming = {
        var t = EngineCharacterizationTests.fastTiming
        t.heartbeatInterval = 0.2
        t.blackoutDebounce = 0.2
        return t
    }()

    /// The same with no check inside a test: a tick a minute.
    private static let noCheckTiming: EngineTiming = {
        var t = checkTiming
        t.heartbeatInterval = 60
        return t
    }()

    /// Where the check saves when monitoring last ran, beside the armed marker (ADR 0100's decision 5).
    private static let lastRanKey = "com.malinois.armedSession.lastRan"

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
    }

    /// `online`: what the connection reports before the arm; nil leaves it unreported.
    private func makeRig(pro: Bool = true, timing: EngineTiming = Item248RoundKTests.checkTiming,
                         cloud: CloudExfiltrator = CloudExfiltrator(), online: Bool? = true,
                         configure: (AppSettings) -> Void = { _ in }) -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        settings.responseMode = .alert
        settings.jammingResponse = true
        configure(settings)
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud, camera: FakeCamera(),
                                                          entitlements: ProEntitlements(resolvedAs: pro ? .trial : .free),
                                                          timing: timing, thermalState: { .nominal }))
        if let online { engine.simulateConnectivityForTesting(online: online) }
        return Rig(engine: engine, store: store)
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    /// Spins the main run loop for `seconds`: the wait a test needs when what it checks is that nothing happens.
    private func settle(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// Async tests wait by suspending: a run-loop wait inside one lets no main-actor work run (Item116ReviewTests'
    /// rule). The alert setup's tests, async for the enrollment, broke it at first, and chain k's red run stopped on
    /// them: the engine never armed.
    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }

    /// `settle`, suspending.
    private func pause(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// `arm`, suspending, for the async tests.
    private func armBySuspending(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) async {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        let armed = await waitUntil(timeout: 5) { rig.engine.state == .armed }
        XCTAssertTrue(armed, "should reach .armed", file: file, line: line)
    }

    private func arm(_ rig: Rig, file: StaticString = #filePath, line: UInt = #line) {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { rig.engine.state == .armed }, timeout: 5), "should reach .armed", file: file, line: line)
    }

    // MARK: - Decision 1: one check on every tier, and decision 5's saved time

    /// The check runs on the free tier too: after go-live, a check saves when monitoring last ran on the phone, beside the
    /// armed marker, and the disarm clears it with the marker (ADR 0100's decisions 1 and 5). Red: nothing saves it.
    func testOnTheFreeTierTheCheckSavesWhenMonitoringLastRan() {
        let rig = makeRig(pro: false)
        arm(rig)
        let afterGoLive = Date().timeIntervalSince1970
        let saved = pump(until: {
            (UserDefaults.standard.object(forKey: Self.lastRanKey) as? Double).map { $0 >= afterGoLive } ?? false
        }, timeout: 3)
        XCTAssertTrue(saved, "a check after go-live saved the time")
        rig.engine.disarm()
        XCTAssertNil(UserDefaults.standard.object(forKey: Self.lastRanKey), "the disarm clears it with the marker")
    }

    // MARK: - Decision 2: a waiting upload

    /// A record waiting to go up is sent at the next check while there is a connection (ADR 0100's decision 2; item 242's
    /// A3): while the app stays on screen nothing else asks for a sweep. Red: it waits.
    func testAWaitingUploadGoesUpAtTheNextCheck() {
        let rig = makeRig()
        arm(rig)
        var sent: [UUID] = []
        rig.engine.sweepUploadForTesting = { event in sent.append(event.id); return (.synced, nil) }
        let waiting = rig.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending))
        XCTAssertTrue(pump(until: { sent.contains(waiting.id) }, timeout: 3), "a check sent it")
        rig.engine.disarm()
    }

    /// Guard: with no connection the check asks for no sweep; the returning connection does (ADR 0100's decision 2).
    func testWithNoConnectionTheCheckAsksForNoSweep() {
        let rig = makeRig { $0.jammingResponse = false }
        arm(rig)
        rig.engine.simulateConnectivityForTesting(online: false)
        var sent: [UUID] = []
        rig.engine.sweepUploadForTesting = { event in sent.append(event.id); return (.synced, nil) }
        _ = rig.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending))
        settle(1.0)   // five checks
        XCTAssertTrue(sent.isEmpty, "no sweep while offline")
        rig.engine.disarm()
    }

    // MARK: - Decision 3: the alert setup, only when it failed

    private final class AlertCalls {
        var listings = 0
        var saves = 0
        var savesFail = false
        var lookupFails = false
        var setupsFinished = 0
    }

    /// An enrolled installation with the account's subscription calls stood in for: the account lookup fails as a
    /// network does while `lookupFails`, the listing finds none, a save succeeds unless `savesFail`, and each automatic
    /// setup's end is counted.
    private func makeAlertsRig() async throws -> (Rig, AlertCalls) {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let calls = AlertCalls()
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = {
            if calls.lookupFails { throw CKError(.networkFailure) }
            return "account-a"
        }
        cloud.existingSubscriptionsForTesting = {
            calls.listings += 1
            return []
        }
        cloud.subscriptionSaveForTesting = { _ in
            calls.saves += 1
            return !calls.savesFail
        }
        cloud.automaticSetupFinishedForTesting = { calls.setupsFinished += 1 }
        // The arm's warm-up ends with a no-op query of its own, which waits up to the save's 20 s for an answer the
        // Simulator may never give: a short deadline lets the setup end, and be counted, at once (Item152SettingsGuardTests).
        cloud.readDeadlineForTesting = 0.2
        let rig = makeRig(cloud: cloud) { $0.notifyOtherDevices = true; $0.jammingResponse = false }
        return (rig, calls)
    }

    /// An alert setup that failed at the arm is tried again at a check with a connection (ADR 0100's decision 3).
    /// Red: nothing tries it again until a returning connection or the next arm.
    func testAnAlertSetupThatFailedAtTheArmIsTriedAgainAtACheck() async throws {
        let (rig, calls) = try await makeAlertsRig()
        calls.savesFail = true
        await armBySuspending(rig)
        let armsSetupRan = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(armsSetupRan, "the arm's setup ran")
        let listedAtTheArm = calls.listings
        calls.savesFail = false
        let triedAgain = await waitUntil(timeout: 3) { calls.listings > listedAtTheArm }
        XCTAssertTrue(triedAgain, "a check tried the setup again")
        rig.engine.disarm()
    }

    /// Guard: an alert setup that succeeded is not run again by the checks, so a switch turned off on another device stays
    /// off until a device arms or regains its connection (ADR 0100's decision 3; item 255's M2, the owner's (a)).
    func testAnAlertSetupThatSucceededIsNotRunAgainByTheChecks() async throws {
        let (rig, calls) = try await makeAlertsRig()
        await armBySuspending(rig)
        let armsSetupRan = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(armsSetupRan, "the arm's setup ran")
        let listedAtTheArm = calls.listings
        await pause(1.0)   // five checks
        XCTAssertEqual(calls.listings, listedAtTheArm, "no check ran the setup again")
        rig.engine.disarm()
    }

    /// Once a check has set up a setup that failed at the arm, later checks leave it alone: the check's own setup's answer
    /// is noted too (ADR 0100's decision 3). The arm's setup fails on the account lookup, so the checks' tries list
    /// nothing until one succeeds, and the first listing is the setup that worked. Red: nothing tries it again at all.
    func testOnceAFailedSetupIsDoneTheChecksStopRunningIt() async throws {
        let (rig, calls) = try await makeAlertsRig()
        calls.lookupFails = true
        await armBySuspending(rig)
        let armsSetupRan = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(armsSetupRan, "the arm's setup ran")
        calls.lookupFails = false
        let setUp = await waitUntil(timeout: 3) { calls.listings >= 1 }
        XCTAssertTrue(setUp, "a check set it up")
        await pause(0.1)   // its answer noted
        let listed = calls.listings
        await pause(1.0)   // five more checks
        XCTAssertEqual(calls.listings, listed, "no later check ran it again")
        rig.engine.disarm()
    }

    /// A setup that found no account at the arm (a lookup that failed as a network does) is owed too, and a check sets
    /// the alerts up (ADR 0100's decision 3). Red: nothing tries it again.
    func testAnAlertSetupThatFoundNoAccountAtTheArmIsTriedAgainAtACheck() async throws {
        let (rig, calls) = try await makeAlertsRig()
        calls.lookupFails = true
        await armBySuspending(rig)
        let armsSetupRan = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(armsSetupRan, "the arm's setup ran")
        XCTAssertEqual(calls.listings, 0, "it found no account, so it listed nothing")
        calls.lookupFails = false
        let alertsSetUp = await waitUntil(timeout: 3) { calls.listings >= 1 }
        XCTAssertTrue(alertsSetUp, "a check set the alerts up")
        rig.engine.disarm()
    }

    /// The connection comes back while the phone is armed, and iCloud can't say at that moment whose account it is. The alerts are still
    /// to be set up, and a later check does it. Counted as done, nothing would try again until the next arm, and the owner's other devices
    /// would get no alert (BACKLOG 290, the audit's 2).
    func testASetupThatFindsNoAccountWhenTheConnectionReturnsStaysOwed() async throws {
        let (rig, calls) = try await makeAlertsRig()
        calls.lookupFails = true
        await armBySuspending(rig)
        let armsSetupRan = await waitUntil(timeout: 3) { calls.setupsFinished >= 1 }
        XCTAssertTrue(armsSetupRan, "a control: the arm's setup ran")
        rig.engine.simulateConnectivityForTesting(online: false)
        rig.engine.simulateConnectivityForTesting(online: true)
        let returnsSetupRan = await waitUntil(timeout: 3) { calls.setupsFinished >= 2 }
        XCTAssertTrue(returnsSetupRan, "a control: another ran after it")
        await pause(0.1)   // its answer noted
        XCTAssertTrue(rig.engine.alertSetupOwed, "the alerts are still to be set up")
        calls.lookupFails = false
        let setUp = await waitUntil(timeout: 3) { calls.saves >= 2 }
        XCTAssertTrue(setUp, "a later check set both up")
        rig.engine.disarm()
    }

    /// A setup that fails again at a check stays owed, and a later check tries again (ADR 0100's decision 3). Red:
    /// nothing tries it again.
    func testAnAlertSetupThatFailsAgainAtACheckIsTriedAgainAtTheNext() async throws {
        let (rig, calls) = try await makeAlertsRig()
        calls.savesFail = true
        await armBySuspending(rig)
        let bothFailed = await waitUntil(timeout: 3) { calls.setupsFinished >= 2 }
        XCTAssertTrue(bothFailed, "the arm's setup and a check's both failed")
        calls.savesFail = false
        let finished = calls.setupsFinished
        let laterTried = await waitUntil(timeout: 3) { calls.setupsFinished > finished }
        XCTAssertTrue(laterTried, "a later check tried again")
        rig.engine.disarm()
    }

    // MARK: - Decision 4: a connection seen at any time in the armed session

    /// Armed with no connection, a connection that returns while armed counts for the jamming response: a later loss
    /// sounds the canary as on a phone armed online (ADR 0100's decision 4; item 253's D2). No check runs here: the
    /// returning connection alone counts. Red: the response stays off for the armed session.
    func testAConnectionThatReturnsWhileArmedTurnsTheSignalLossResponseOn() {
        let rig = makeRig(timing: Self.noCheckTiming, online: false)
        arm(rig)
        rig.engine.simulateConnectivityForTesting(online: true)
        rig.engine.simulateConnectivityForTesting(online: false)
        XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 3), "the canary fires")
        rig.engine.disarm()
    }

    /// A connection first seen at a check counts too: on a launch's re-arm the armed session can go live before the
    /// connection's first report, and a first report that matches its default reports no change, so only a check sees
    /// it (ADR 0100's decision 4). The test puts the engine in that state by hand. Red: the response stays off.
    func testAConnectionFirstSeenAtACheckTurnsTheSignalLossResponseOn() {
        let rig = makeRig()
        arm(rig)
        rig.engine.tally.connectionSeen = false   // gone live before the first report, which then changed nothing
        XCTAssertTrue(pump(until: { rig.engine.connectionSeenWhileArmed }, timeout: 3), "a check saw the connection")
        rig.engine.simulateConnectivityForTesting(online: false)
        XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 3), "the canary fires")
        rig.engine.disarm()
    }

    /// Guard: a phone that has seen no connection since it was armed never escalates on "no signal" (SECURITY.md's
    /// "Canary baseline", as ADR 0100 words it).
    func testAPhoneThatHasSeenNoConnectionSinceItWasArmedNeverEscalates() {
        let rig = makeRig(online: false)
        arm(rig)
        settle(1.0)   // five checks, all offline
        XCTAssertFalse(rig.engine.connectionSeenWhileArmed, "none seen")
        XCTAssertNotEqual(rig.engine.escalation, .blackout, "and no canary")
        rig.engine.disarm()
    }

    // MARK: - Decision 5: the record of a restart or a kill

    private let session = UUID().uuidString

    /// Relaunches against an armed session's marker left by a "previous" run: `armedStamp` planted beside it, the session
    /// named, `lastRan` saved by its last check (nil: none, as from an earlier build) and `earlier` already in its log.
    /// Returns the launch's interruption record and the log as the launch leaves it.
    private func relaunch(armedStamp: BootStamp, lastRan: Date?, earlier: [Event] = [],
                          file: StaticString = #filePath, line: UInt = #line) throws -> (record: Event, log: [Event]) {
        if !earlier.isEmpty {
            let first = EventStore()
            for event in earlier { first.add(event) }
            first.drainIOForTesting()
        }
        let defaults = UserDefaults.standard
        defaults.set(0.5, forKey: MonitoringEngine.armedMarkerKey)
        defaults.set(session, forKey: MonitoringEngine.armedSessionKey)
        defaults.set(armedStamp.bootTime, forKey: MonitoringEngine.armedBootTimeKey)
        defaults.set(armedStamp.takenAt, forKey: MonitoringEngine.armedBootStampAtKey)
        if let lastRan { defaults.set(lastRan.timeIntervalSince1970, forKey: Self.lastRanKey) }
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(), entitlements: ProEntitlements.unresolvedForTesting()))
        XCTAssertEqual(engine.state, .disarmed, "the owed re-arm waits for the entitlement", file: file, line: line)
        let record = try XCTUnwrap(store.events.first { $0.interrupted == true }, "the launch wrote its record",
                                   file: file, line: line)
        XCTAssertNil(defaults.object(forKey: Self.lastRanKey), "the saved time goes with the marker", file: file, line: line)
        return (record, store.events)
    }

    /// This boot's stamp, read now.
    private func thisBoot() throws -> BootStamp { try XCTUnwrap(BootStamp.current()) }

    /// A stamp planted by a session armed an hour before this boot, on a boot a day before that: a restart.
    private func aRestart() throws -> (armed: BootStamp, now: BootStamp) {
        let now = try thisBoot()
        return (BootStamp(bootTime: now.bootTime - 100_000, takenAt: now.bootTime - 3_600), now)
    }

    /// A stamp planted on this boot two hours ago: the app alone was ended.
    private func aKill() throws -> BootStamp {
        let now = try thisBoot()
        return BootStamp(bootTime: now.bootTime, takenAt: now.takenAt - 7_200)
    }

    /// After a restart the record's start is when monitoring last ran, and its end the phone's start-up time (ADR 0100's
    /// decision 5; item 253's A1). Red: both are the moment it is written.
    func testARestartsRecordRunsFromWhenMonitoringLastRanToTheStartUp() throws {
        let (armed, now) = try aRestart()
        let lastRan = Date(timeIntervalSince1970: now.bootTime - 3_000)
        let (record, _) = try relaunch(armedStamp: armed, lastRan: lastRan)
        XCTAssertEqual(record.interruptionCause, InterruptionCause.rebooted.rawValue)
        XCTAssertEqual(record.startDate.timeIntervalSince1970, lastRan.timeIntervalSince1970, accuracy: 0.001,
                       "from when monitoring last ran")
        XCTAssertEqual(record.endDate.timeIntervalSince1970, now.bootTime, accuracy: 1, "to the start-up")
    }

    /// After a kill the record's start is when monitoring last ran, and its end when it is written (ADR 0100's decision
    /// 5). Red: both are the moment it is written.
    func testAKillsRecordRunsFromWhenMonitoringLastRanToItsWriting() throws {
        let lastRan = Date().addingTimeInterval(-3_600)
        let before = Date()
        let (record, _) = try relaunch(armedStamp: try aKill(), lastRan: lastRan)
        XCTAssertEqual(record.interruptionCause, InterruptionCause.terminated.rawValue)
        XCTAssertEqual(record.startDate.timeIntervalSince1970, lastRan.timeIntervalSince1970, accuracy: 0.001,
                       "from when monitoring last ran")
        XCTAssertGreaterThanOrEqual(record.endDate, before, "to its writing")
    }

    /// Monitoring ran at least until the armed session's newest record: when that is later than the last check, it is
    /// the record's start (ADR 0100's decision 5). Red: the start is the record's writing.
    func testTheArmedSessionsNewestRecordWinsOverAnEarlierCheck() throws {
        let lastRan = Date().addingTimeInterval(-3_600)
        var trip = Event(startDate: lastRan.addingTimeInterval(120), endDate: lastRan.addingTimeInterval(130),
                         triggeredSensors: [.motion], cloudSyncState: .pending)
        trip.armedSession = session
        let (record, _) = try relaunch(armedStamp: try aKill(), lastRan: lastRan, earlier: [trip])
        XCTAssertEqual(record.startDate.timeIntervalSince1970, trip.endDate.timeIntervalSince1970, accuracy: 0.001,
                       "monitoring was still running when the trip's capture ended")
    }

    /// The record is listed where monitoring stopped: below a record newer than its start (ADR 0100's consequences).
    /// Red: it goes to the top of the log.
    func testTheRecordIsPlacedInTheLogAtItsStart() throws {
        let lastRan = Date().addingTimeInterval(-3_600)
        var newer = Event(startDate: lastRan.addingTimeInterval(1_800), endDate: lastRan.addingTimeInterval(1_800),
                          triggeredSensors: [], cloudSyncState: .pending, stateChange: "armed")
        newer.armedSession = UUID().uuidString   // another armed session's entry
        let (record, log) = try relaunch(armedStamp: try aKill(), lastRan: lastRan, earlier: [newer])
        let recordAt = try XCTUnwrap(log.firstIndex { $0.id == record.id })
        let newerAt = try XCTUnwrap(log.firstIndex { $0.id == newer.id })
        XCTAssertGreaterThan(recordAt, newerAt, "below the newer entry: the log is newest first")
    }

    /// A "removed to make room" entry names the armed session its removal was made in but can be written at the
    /// relaunch (ADR 0099's decision 2): it says nothing of when monitoring ran, and the start stays the last check's
    /// (the path inventory). Red: the start is the record's writing.
    func testARemovalReportedAtTheRelaunchDoesNotMoveTheStart() throws {
        let lastRan = Date().addingTimeInterval(-3_600)
        let reportedAt = Date().addingTimeInterval(-5)
        var report = Event(startDate: reportedAt, endDate: reportedAt, triggeredSensors: [], cloudSyncState: .pending,
                           stateChange: "unsyncedRemoved")
        report.armedSession = session
        let (record, _) = try relaunch(armedStamp: try aKill(), lastRan: lastRan, earlier: [report])
        XCTAssertEqual(record.startDate.timeIntervalSince1970, lastRan.timeIntervalSince1970, accuracy: 0.001)
    }

    /// A stop's record merged into the log, from the journal or at the unlock's reload, takes its place by its start,
    /// as the signer's lines do (the path inventory). Red: it goes to the top.
    func testAStopsRecordMergedIntoTheLogIsPlacedAtItsStart() {
        let now = Date()
        let older = Event(startDate: now.addingTimeInterval(-86_400), endDate: now.addingTimeInterval(-86_400),
                          triggeredSensors: [.motion], cloudSyncState: .pending)
        let newer = Event(startDate: now.addingTimeInterval(-600), endDate: now.addingTimeInterval(-600),
                          triggeredSensors: [], cloudSyncState: .pending, stateChange: "armed")
        let stop = Event(startDate: now.addingTimeInterval(-3_600), endDate: now, triggeredSensors: [], cloudSyncState: .pending,
                         interrupted: true, interruptionCause: InterruptionCause.terminated.rawValue)
        XCTAssertEqual(EventStore.merged(local: [newer, older], incoming: [stop]).map(\.id), [newer.id, stop.id, older.id])
    }

    /// Guard: an interruption written as it happened, start and end the same, still goes to the top in a merge.
    func testAnInterruptionWrittenAsItHappenedStillGoesFirstInAMerge() {
        let now = Date()
        let older = Event(startDate: now.addingTimeInterval(-86_400), endDate: now.addingTimeInterval(-86_400),
                          triggeredSensors: [.motion], cloudSyncState: .pending)
        let lapse = Event(startDate: now.addingTimeInterval(-3_600), endDate: now.addingTimeInterval(-3_600),
                          triggeredSensors: [], cloudSyncState: .pending, interrupted: true,
                          interruptionCause: InterruptionCause.backgrounded.rawValue)
        let newer = Event(startDate: now.addingTimeInterval(-600), endDate: now.addingTimeInterval(-600),
                          triggeredSensors: [], cloudSyncState: .pending, stateChange: "armed")
        XCTAssertEqual(EventStore.merged(local: [newer, older], incoming: [lapse]).map(\.id), [lapse.id, newer.id, older.id])
    }

    /// Guard: a marker with no saved time and no records of its armed session (an earlier build's) gives the record
    /// today's times, start and end both its writing.
    func testAMarkerWithNoSavedTimeGivesTheRecordTodaysTimes() throws {
        let before = Date()
        let (record, _) = try relaunch(armedStamp: try aKill(), lastRan: nil)
        XCTAssertGreaterThanOrEqual(record.startDate, before)
        XCTAssertEqual(record.startDate, record.endDate)
    }

    // MARK: - Decision 5's words (W6)

    /// The log's own way of giving a time: the time alone on the day it is read, the date too on another day.
    private func clock(_ date: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: Date()) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }

    /// A restart's record says when monitoring last ran and when the device started again (W6). Red: today's sentence.
    func testARestartsRecordSaysWhenMonitoringLastRanAndWhenTheDeviceStartedAgain() {
        let start = Date().addingTimeInterval(-7_200)
        let end = start.addingTimeInterval(61)
        let record = Event(startDate: start, endDate: end, triggeredSensors: [], cloudSyncState: .pending,
                           interrupted: true, interruptionCause: InterruptionCause.rebooted.rawValue)
        XCTAssertEqual(record.sensorSummary, "Monitoring interrupted: the device restarted while armed. Monitoring last ran at "
                       + "\(clock(start)), and the device started again at \(clock(end)). After a restart, nothing is watched until "
                       + "Malinois is opened again.")   // the last sentence since 1.17 (field-8; BACKLOG 290, the second round)
    }

    /// A kill's record says when monitoring last ran and when it was recorded (W6). Red: today's sentence.
    func testAKillsRecordSaysWhenMonitoringLastRanAndWhenItWasRecorded() {
        let start = Date().addingTimeInterval(-90_000)   // yesterday or before: the date is given
        let end = Date()
        let record = Event(startDate: start, endDate: end, triggeredSensors: [], cloudSyncState: .pending,
                           interrupted: true, interruptionCause: InterruptionCause.terminated.rawValue)
        XCTAssertEqual(record.sensorSummary, "Monitoring interrupted: the app was closed or crashed while armed. Monitoring last "
                       + "ran at \(clock(start)); recorded when Malinois next started, at \(clock(end)).")
    }

    /// Guard: a record from an earlier build, start and end the same, says what it said before (W6), but for "while armed" since 1.17: an automatic re-arm
    /// that was closed during its countdown has this sentence too, and was not armed then.
    func testAnEarlierRecordSaysWhatItSaidBefore() {
        let at = Date()
        let restart = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending,
                            interrupted: true, interruptionCause: InterruptionCause.rebooted.rawValue)
        XCTAssertEqual(restart.sensorSummary, "Monitoring interrupted: the device restarted")
        let kill = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending,
                         interrupted: true, interruptionCause: InterruptionCause.terminated.rawValue)
        XCTAssertEqual(kill.sensorSummary, "Monitoring interrupted: the app was closed or crashed")
    }

    /// A stop's sentence ends with its times, so the log does not cut it to one line (the path inventory; item 234's
    /// rule for a sentence that ends with its numbers). An interruption written as it happened keeps one line. Red: one
    /// line for both.
    func testAStopsSentenceIsNotCutToOneLineInTheLog() {
        let now = Date()
        let stop = Event(startDate: now.addingTimeInterval(-3_600), endDate: now, triggeredSensors: [], cloudSyncState: .pending,
                         interrupted: true, interruptionCause: InterruptionCause.terminated.rawValue)
        XCTAssertNil(EventRow.summaryLineLimit(for: stop))
        let lapse = Event(startDate: now, endDate: now, triggeredSensors: [], cloudSyncState: .pending, interrupted: true,
                          interruptionCause: InterruptionCause.backgrounded.rawValue)
        XCTAssertEqual(EventRow.summaryLineLimit(for: lapse), 1)
    }

    // MARK: - The other devices and the detail screen (the path inventory)

    /// Another device believes an interruption record's end up to a day past its upload, not a day past its start: a
    /// kill found days later keeps its end (the decoder's clamp; ADR 0100's decision 5). Red: cut to a day after the
    /// start.
    func testAnotherDeviceBelievesAnInterruptionsEndUpToADayPastItsUpload() throws {
        let start = Date().addingTimeInterval(-3 * 86_400)
        let end = Date().addingTimeInterval(-60)
        let record = Event(startDate: start, endDate: end, triggeredSensors: [], cloudSyncState: .pending,
                           interrupted: true, interruptionCause: InterruptionCause.terminated.rawValue)
        let copy = try XCTUnwrap(CloudExfiltrator.event(from:
            CloudExfiltrator.makeMetaRecord(record, deviceName: "Desk phone", thumbnailURL: nil)))
        XCTAssertEqual(copy.endDate.timeIntervalSince1970, end.timeIntervalSince1970, accuracy: 0.001)
    }

    /// Guard: a trip's end is still believed only within a day of its start (the clamp's first purpose).
    func testAnotherDeviceStillBelievesATripsEndOnlyWithinADayOfItsStart() throws {
        let start = Date().addingTimeInterval(-3 * 86_400)
        let record = Event(startDate: start, endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending)
        let copy = try XCTUnwrap(CloudExfiltrator.event(from:
            CloudExfiltrator.makeMetaRecord(record, deviceName: "Desk phone", thumbnailURL: nil)))
        XCTAssertEqual(copy.endDate.timeIntervalSince1970, start.addingTimeInterval(86_400).timeIntervalSince1970,
                       accuracy: 0.001)
    }

    /// The paired watch is told of a stop's record as news, timed as it is sent, not when monitoring last ran: dated hours
    /// back it would be summed up as an alert heard while the watch was away, in place of iCloud's copy (ADR 0051; the
    /// path inventory). Red: timed at its start.
    func testTheWatchIsToldOfAStopsRecordAsItIsSent() throws {
        let now = Date()
        let stop = Event(startDate: now.addingTimeInterval(-7_200), endDate: now, triggeredSensors: [], cloudSyncState: .pending,
                         interrupted: true, interruptionCause: InterruptionCause.rebooted.rawValue)
        let message = try XCTUnwrap(WatchAlertRelay.alerts(for: [stop], alertsOn: true, proActive: true, now: now).first)
        XCTAssertEqual(message.at, now)
        XCTAssertFalse(message.isSummarized(handledAt: now.addingTimeInterval(5)), "shown on its own")
    }

    /// Guard: a trip is still told to the watch at its start.
    func testTheWatchIsStillToldOfATripAtItsStart() throws {
        let start = Date().addingTimeInterval(-30)
        let trip = Event(startDate: start, endDate: start.addingTimeInterval(2), triggeredSensors: [.motion],
                         cloudSyncState: .pending)
        let message = try XCTUnwrap(WatchAlertRelay.alerts(for: [trip], alertsOn: true, proActive: true, now: Date()).first)
        XCTAssertEqual(message.at, start)
    }

    /// Guard: the Debug alert preview gives a stop's record its sentence and one full stop (W6's sentences end with
    /// their own).
    func testTheAlertPreviewEndsAStopsSentenceWithOneFullStop() {
        let record = Event(startDate: Date().addingTimeInterval(-3_600), endDate: Date(), triggeredSensors: [],
                           cloudSyncState: .pending, interrupted: true,
                           interruptionCause: InterruptionCause.terminated.rawValue)
        let body = AlertRewrite.forTamper(record, deviceName: "Desk phone").body
        XCTAssertTrue(body.hasSuffix("."))
        XCTAssertFalse(body.hasSuffix(".."))
    }

    /// Guard: Share's sentence for a stop's record ends with one full stop (W6's sentences end with their own).
    func testShareEndsAStopsSentenceWithOneFullStop() {
        let record = Event(startDate: Date().addingTimeInterval(-3_600), endDate: Date(), triggeredSensors: [],
                           cloudSyncState: .pending, interrupted: true,
                           interruptionCause: InterruptionCause.terminated.rawValue)
        let sentence = record.shareSentence(timestamp: "Nov 20, 2026 at 2:00 AM")
        XCTAssertTrue(sentence.hasSuffix("."))
        XCTAssertFalse(sentence.hasSuffix(".."))
    }

    /// The detail screen shows no "Duration" for an interruption, whose start and end are now when monitoring last ran and
    /// when it was found (it read "0.00 s" before), and still shows one for a trip. Red: shown for both.
    func testTheDetailScreenShowsNoDurationForAnInterruption() {
        let at = Date()
        let interruption = Event(startDate: at.addingTimeInterval(-3_600), endDate: at, triggeredSensors: [],
                                 cloudSyncState: .pending, interrupted: true,
                                 interruptionCause: InterruptionCause.terminated.rawValue)
        XCTAssertFalse(EventDetailView.showsDuration(for: interruption))
        let trip = Event(startDate: at, endDate: at.addingTimeInterval(2), triggeredSensors: [.motion], cloudSyncState: .pending)
        XCTAssertTrue(EventDetailView.showsDuration(for: trip))
    }
}
