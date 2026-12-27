//
//  Item248RoundPTests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round p (the owner, 2026-11-22: "a, but let's try to avoid the next review finding a few things in
//  the new code"), the answer to the look at round o (gpt6.2-astra's GPT-6-o findings): Home pulls when the Event Log
//  closes (o.1), once the connection returns after a pull skipped offline, and once more after a pull that was running
//  when another was asked for (o.2); the section reads each device once a round, its reads outside the layout that keeps
//  Home's content twice (o.8); Home appearing in the background pulls nothing (o.10); a page the store gives back as it
//  was changes nothing and says so (o.11); the store keeps the arm record of each device Home lists, by Home's own list
//  (o.4). Each test goes through the screen or the store, as the app does. Written before the change, red at that
//  commit; the guard (a returning connection pulls nothing when nothing is owed) passes on both sides; three guards
//  written with the change (the log closed going to the background, an owed pull offline, this device's own name).
//  Then the subagent's look at the round, before the outside one: a pull that did not run to the end is owed too (P.1),
//  and the reads pause offline and read again when the connection returns (P.3), red first. Round r (the look at round
//  q, GPT-6-q.3 and q.4): the pull counters count only Home's requests and pause in each attempt, and the two tests of
//  a pull made at the connection's return check that it is made once.
//

import XCTest
import SwiftUI
@testable import Malinois

@MainActor
final class Item248RoundPTests: XCTestCase {
    /// This test's store switches, every store it builds given them (BACKLOG 265).
    private let switches = EventStore.SwitchesForTesting()

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248P")
    }

    override func tearDown() {
        Heartbeat.otherDevicesReadIntervalForTesting = nil
        TestIsolation.tearDown()   // the store's checkpoint observer too
        super.tearDown()
    }

    // MARK: - Home's pulls (GPT-6-o.1, o.2, o.10)

    /// Closing the Event Log pulls, so a device that armed while the owner read the log is listed back on Home; the log
    /// pulled when it opened. Opened as the owner does, by the first disarm's card and the PIN pad, and closed as Back
    /// does. Red: Home pulled nothing when the log closed.
    func testHomePullsWhenTheEventLogCloses() async throws {
        let putBack = try thePINAndTheFirstDisarmsCard()
        defer { putBack() }
        let rig = makeRig(.trial)
        await settle(rig)
        var limits: [Int] = []
        rig.engine.cloudFetchForTesting = { limit in await fakeFetchPause(); limits.append(limit); return ([], true) }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        _ = await waitUntil(timeout: 3) { !limits.isEmpty }   // the pull when Home appears
        let deepBefore = limits.filter { $0 == EventStore.maxEvents }.count   // not the log's (GPT-6-q.3)
        await openTheEventLog(on: screen)
        let opened = await waitUntil(timeout: 5) { limits.filter { $0 == EventStore.maxEvents }.count > deepBefore }
        XCTAssertTrue(opened, "the Event Log opened and pulled: \(limits)")
        let homePulls = limits.filter { $0 == CloudExfiltrator.fetchPageSize }.count
        await press(HomeView.eventLogBack, on: screen)
        let pulled = await waitUntil(timeout: 3) {
            limits.filter { $0 == CloudExfiltrator.fetchPageSize }.count > homePulls
        }
        XCTAssertTrue(pulled, "Home pulls when the log closes: \(limits)")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(limits.filter { $0 == CloudExfiltrator.fetchPageSize }.count, homePulls + 1, "once: \(limits)")
    }

    /// Guard, written with the change: the Event Log closed by Home's own hook as the app goes to the background pulls
    /// nothing there; coming forward then pulls once.
    func testTheEventLogClosedByGoingToTheBackgroundPullsNothingThere() async throws {
        let putBack = try thePINAndTheFirstDisarmsCard()
        defer { putBack() }
        let rig = makeRig(.trial)
        await settle(rig)
        var limits: [Int] = []
        rig.engine.cloudFetchForTesting = { limit in await fakeFetchPause(); limits.append(limit); return ([], true) }
        let phase = Phase(.active)
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        _ = await waitUntil(timeout: 3) { !limits.isEmpty }   // the pull when Home appears
        let deepBefore = limits.filter { $0 == EventStore.maxEvents }.count   // not the log's (GPT-6-q.3)
        await openTheEventLog(on: screen)
        let opened = await waitUntil(timeout: 5) { limits.filter { $0 == EventStore.maxEvents }.count > deepBefore }
        XCTAssertTrue(opened, "the Event Log opened and pulled: \(limits)")
        let homePulls = limits.filter { $0 == CloudExfiltrator.fetchPageSize }.count
        XCTAssertNotNil(screen.recorder.actions[HomeView.eventLogBack], "the log open")
        phase.value = .background   // Home's hook closes the log
        let closed = await waitUntil(timeout: 3) { screen.recorder.actions[HomeView.eventLogBack] == nil }
        XCTAssertTrue(closed, "the log closed (round q, GPT-6-p.7)")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(limits.filter { $0 == CloudExfiltrator.fetchPageSize }.count, homePulls, "none in the background")
        phase.value = .active
        let pulled = await waitUntil(timeout: 3) {
            limits.filter { $0 == CloudExfiltrator.fetchPageSize }.count == homePulls + 1
        }
        XCTAssertTrue(pulled, "coming forward pulls once: \(limits)")
    }

    /// A pull skipped because the device was offline is made once the connection returns while Home is shown, and only
    /// once (round r). Red: no pull came until the next coming forward.
    func testHomePullsOnceTheConnectionReturns() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        rig.engine.connectivity.simulateForTesting(online: false)
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            return ([], true)
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(pulls, 0, "none offline")
        rig.engine.connectivity.simulateForTesting(online: true)
        let pulled = await waitUntil(timeout: 3) { pulls >= 1 }
        XCTAssertTrue(pulled, "the pull owed since Home appeared offline, once the connection is back")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 1, "once")
    }

    /// A pull asked for while one of Home's runs (coming forward meanwhile) is made once it ends, one more and no more.
    /// Red: the request was dropped.
    func testARequestWhileAHomePullRunsIsServedAfterIt() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        let hold = Hold()
        defer { hold.open = true }
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            while !hold.open { try? await Task.sleep(nanoseconds: 10_000_000) }
            return ([], true)
        }
        let phase = Phase(.active)
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        let started = await waitUntil(timeout: 3) { pulls == 1 }
        XCTAssertTrue(started, "the pull when Home appears, held")
        phase.value = .background
        try await Task.sleep(nanoseconds: 100_000_000)
        phase.value = .active   // coming forward while it runs
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(pulls, 1, "none alongside it")
        hold.open = true
        let served = await waitUntil(timeout: 3) { pulls == 2 }
        XCTAssertTrue(served, "the request made meanwhile, once it ends: \(pulls) pulls")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 2, "one more, no more")
    }

    /// Guard, written with the change and made firmer in round q (GPT-6-p.7): a pull owed while another ran is not made
    /// when that one ends offline; the connection back while Home is shown makes it, once.
    func testAPullOwedWhileOneRanWaitsForTheConnection() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        let hold = Hold()
        defer { hold.open = true }
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            while !hold.open { try? await Task.sleep(nanoseconds: 10_000_000) }
            return ([], true)
        }
        let phase = Phase(.active)
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        let started = await waitUntil(timeout: 3) { pulls == 1 }
        XCTAssertTrue(started, "the pull when Home appears, held")
        phase.value = .background
        try await Task.sleep(nanoseconds: 100_000_000)
        phase.value = .active   // asked for while it runs: owed
        try await Task.sleep(nanoseconds: 100_000_000)
        rig.engine.connectivity.simulateForTesting(online: false)
        hold.open = true   // it ends while offline
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 1, "none offline")
        rig.engine.connectivity.simulateForTesting(online: true)   // back while Home is shown
        let pulled = await waitUntil(timeout: 3) { pulls == 2 }
        XCTAssertTrue(pulled, "the owed pull, once the connection is back")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 2, "once")
    }

    /// Guard, written in round q from the test above's background part (GPT-6-p.7): a pull owed offline is not made when
    /// the connection returns while the app is in the background; coming forward then pulls, once.
    func testAConnectionReturningWhileInTheBackgroundPullsNothing() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        rig.engine.connectivity.simulateForTesting(online: false)
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            return ([], true)
        }
        let phase = Phase(.active)
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 0, "none offline: it is owed")
        phase.value = .background
        try await Task.sleep(nanoseconds: 100_000_000)
        rig.engine.connectivity.simulateForTesting(online: true)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 0, "none in the background")
        phase.value = .active
        let pulled = await waitUntil(timeout: 3) { pulls == 1 }
        XCTAssertTrue(pulled, "coming forward pulls")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 1, "once")
    }

    /// Guard: a connection that drops and comes back pulls nothing when no pull is owed (Home pulled while online).
    func testAConnectionReturningPullsNothingWhenNothingIsOwed() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            return ([], true)
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let appeared = await waitUntil(timeout: 3) { pulls == 1 }
        XCTAssertTrue(appeared, "the pull when Home appears")
        rig.engine.connectivity.simulateForTesting(online: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        rig.engine.connectivity.simulateForTesting(online: true)
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(pulls, 1, "nothing was owed")
    }

    /// A Home pull that did not run to the end (the connection lost part-way, an iCloud error) is owed too: made once the
    /// connection returns (the subagent's look at round p, P.1), one more and no more (round r, GPT-6-q.4). Red:
    /// nothing pulled, and Home kept saying the event log could not be read.
    func testAPullThatDidNotRunToTheEndIsOwed() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            return ([], pulls > 1)   // the first one cut off
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let first = await waitUntil(timeout: 3) { pulls == 1 }
        XCTAssertTrue(first, "the pull when Home appears, cut off")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 1, "not asked again at once (round q, Q.3)")
        rig.engine.connectivity.simulateForTesting(online: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        rig.engine.connectivity.simulateForTesting(online: true)
        let again = await waitUntil(timeout: 3) { pulls == 2 }
        XCTAssertTrue(again, "made again once the connection is back: \(pulls) pulls")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 2, "and no more")
    }

    /// Home appearing while the app is in the background pulls nothing; coming forward then pulls. Red: it pulled at
    /// once.
    func testHomeInTheBackgroundPullsNothingUntilItComesForward() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            return ([], true)
        }
        let phase = Phase(.background)
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(pulls, 0, "none in the background")
        phase.value = .active
        let pulled = await waitUntil(timeout: 3) { pulls == 1 }
        XCTAssertTrue(pulled, "coming forward pulls")
    }

    // MARK: - The reads (GPT-6-o.8)

    /// The section reads each device once a round, not once for each copy of Home's content that its layout keeps for
    /// scrolling. Red: two devices were read four times.
    func testTheSectionReadsEachDeviceOnceARound() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        // Home's pulls answered and run to the end, so a pull asked again at once cannot hang the test (item 248's test
        // gap 248p-9, written with BACKLOG 265's group 4).
        rig.engine.cloudFetchForTesting = { _ in await fakeFetchPause(); return ([], true) }
        rig.store.merge([mirrored("armed", from: "Office iPad", at: 100), mirrored("armed", from: "Hall iPhone", at: 200)])
        var asked: [UUID] = []
        rig.engine.latestBeatFetchForTesting = { session in asked.append(session); return .at(Date()) }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let read = await waitUntil(timeout: 3) { asked.count >= 2 }
        XCTAssertTrue(read, "both read")
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(asked.count, 2, "once each, the interval being five minutes: \(asked)")
        XCTAssertEqual(Set(asked).count, 2, "each device")
    }

    /// The reads pause while the device is offline, so a row keeps its last answer (an offline read says "Could not check
    /// iCloud"), and read again as soon as the connection returns (the subagent's look at round p, P.3). Red: the reads
    /// went on offline, and after the connection returned the next one waited for the interval.
    func testTheReadsPauseOfflineAndReadAgainOnceTheConnectionReturns() async throws {
        Heartbeat.otherDevicesReadIntervalForTesting = 0.1
        let rig = makeRig(.trial)
        // Home's pulls answered whole after a pause: on the simulator's own route a pull asked again and again would
        // never suspend, and this test would hang where it should fail (round r).
        await settle(rig)
        rig.engine.cloudFetchForTesting = { _ in await fakeFetchPause(); return ([], true) }
        rig.store.merge([mirrored("armed", from: "Office iPad", at: 100)])
        var asked = 0
        rig.engine.latestBeatFetchForTesting = { _ in asked += 1; return .at(Date()) }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let read = await waitUntil(timeout: 3) { asked >= 1 }
        XCTAssertTrue(read, "read when Home appears")
        rig.engine.connectivity.simulateForTesting(online: false)
        try await Task.sleep(nanoseconds: 150_000_000)   // a read under way ends
        let offline = asked
        try await Task.sleep(nanoseconds: 500_000_000)   // five intervals
        XCTAssertEqual(asked, offline, "no reads offline")
        Heartbeat.otherDevicesReadIntervalForTesting = 300   // so only the connection's return can start the next read
        rig.engine.connectivity.simulateForTesting(online: true)
        let again = await waitUntil(timeout: 2) { asked > offline }
        XCTAssertTrue(again, "read again once the connection is back")
    }

    // MARK: - The list (one function for Home and the store)

    /// Guard, written with the change: Home's list leaves out a record with this device's own name (this device's own,
    /// come back after a reinstall), now that one function makes the list for Home and the store.
    func testHomeLeavesOutThisDevicesOwnName() async throws {
        let saved = DeviceInfo.name
        defer { DeviceInfo.name = saved }
        let rig = makeRig(.trial)
        rig.settings.deviceLabel = "Hall iPhone"
        rig.engine.refreshDeviceName()
        rig.store.merge([mirrored("armed", from: "Hall iPhone", at: 100), mirrored("armed", from: "Office iPad", at: 200)])
        rig.engine.latestBeatFetchForTesting = { _ in .at(Date()) }
        let shown = try await shownOnScreen(home(rig), until: { $0.contains("Office iPad") }).shown
        XCTAssertFalse(shown.contains("Hall iPhone"), "this device's own: \(shown)")
    }

    // MARK: - The store (GPT-6-o.11, o.4)

    /// A page the store gives back as it was changes nothing kept: with a listed device's arm kept and a full budget, the
    /// same page merged again reports no change, so a push answers "no data", and writes nothing. Red: it reported one
    /// and wrote the log again.
    func testAnIdenticalPageChangesNothingAndSaysSo() {
        let saved = DeviceInfo.name
        DeviceInfo.name = "This test's device"   // not the arm's device, so its arm is listed and kept
        defer { DeviceInfo.name = saved }
        let store = EventStore(switchesForTesting: switches)
        store.merge([mirrored("armed", from: "Hall iPhone", at: 0)])
        let page = statusEntries(EventStore.maxMirroredAuditEvents, from: 1)
        store.merge(page)
        store.waitForQueuedWrites(atMost: 5)
        let kept = store.events
        let writes = Count()
        switches.checkpointObserver = { _, _, _ in writes.add() }
        XCTAssertEqual(store.merge(page), 0, "nothing kept changed")
        store.waitForQueuedWrites(atMost: 5)
        XCTAssertEqual(store.events, kept)
        XCTAssertEqual(writes.value, 0, "nothing written")
    }

    /// The budget keeps the arm record of each device Home lists, by Home's own list: after an account change, a newer
    /// record of the account before under the same name does not leave the listed arm to the budget. Red: the store read
    /// the name across accounts and took the arm.
    func testTheBudgetKeepsTheArmHomeListsAfterAnAccountChange() async throws {
        let enrollment = try await verifiedEnrollment()
        CloudEnrollment.sharedForTesting = enrollment
        let before = mirrored("disarmed", from: "Shared iPad", at: 50)
        let ownersLease = try XCTUnwrap(enrollment.authorize(account: "owner"), "the first account's lease")
        XCTAssertTrue(enrollment.registerRemoteEvents([before], lease: ownersLease))
        let switched = await enrollment.enroll(account: "other", resolve: { "other" })
        try XCTSkipUnless(switched, "the second account could not be verified")
        let arm = mirrored("armed", from: "Shared iPad", at: 10)
        let entries = statusEntries(EventStore.maxMirroredAuditEvents - 1, from: 20)
        let othersLease = try XCTUnwrap(enrollment.authorize(account: "other"), "the verified account's lease")
        XCTAssertTrue(enrollment.registerRemoteEvents([arm] + entries, lease: othersLease))
        let store = EventStore(switchesForTesting: switches)
        store.merge([before, arm] + entries)
        XCTAssertTrue(store.events.contains { $0.id == arm.id }, "the arm Home lists stays")
        XCTAssertEqual(store.events.filter(\.isMirrored).count, EventStore.maxMirroredAuditEvents, "the budget holds")
        XCTAssertEqual(Heartbeat.armedOtherDevices(store.events, include: { enrollment.copyIsOfThisAccount($0.id) })
                        .map(\.name), ["Shared iPad"], "listed on Home")
    }

    // MARK: - Rigs and helpers

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let cloud: CloudExfiltrator
        let entitlements: ProEntitlements
    }

    /// The connection's return starts the reads at once, not at the end of the interval the reads were waiting out when it
    /// dropped (the subagent's look at round p, P.3). Item 248's test gap 248p-14, written with BACKLOG 265's group 4.
    func testTheConnectionsReturnReadsAtOnceNotAtTheNextInterval() async throws {
        Heartbeat.otherDevicesReadIntervalForTesting = 300   // the reads' wait outlasts the test
        defer { Heartbeat.otherDevicesReadIntervalForTesting = nil }
        let rig = makeRig(.trial)
        await settle(rig)
        rig.engine.cloudFetchForTesting = { _ in await fakeFetchPause(); return ([], true) }
        rig.store.merge([mirrored("armed", from: "Office iPad", at: 100)])
        var asked = 0
        rig.engine.latestBeatFetchForTesting = { _ in asked += 1; return .at(Date()) }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let read = await waitUntil(timeout: 3) { asked >= 1 }
        XCTAssertTrue(read, "read when Home appears")
        let before = asked
        rig.engine.connectivity.simulateForTesting(online: false)
        try await Task.sleep(nanoseconds: 300_000_000)
        rig.engine.connectivity.simulateForTesting(online: true)
        let again = await waitUntil(timeout: 2) { asked > before }
        XCTAssertTrue(again, "read again at the connection's return, not at the end of the interval")
    }

    private func makeRig(_ status: ProEntitlements.Status) -> Rig {
        let settings = AppSettings(alarm: true)
        let entitlements = ProEntitlements(resolvedAs: status)
        let cloud = CloudExfiltrator()
        let store = EventStore(switchesForTesting: switches)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Rig(engine: engine, store: store, settings: settings, cloud: cloud, entitlements: entitlements)
    }

    /// Gives the engine's own launch work, its launch pull among it, 300 ms to end before a test counts Home's pulls.
    /// The flag it checks first starts false, so the wait is in effect the sleep; the counters count only Home's
    /// requests (round r, GPT-6-q.3).
    private func settle(_ rig: Rig) async {
        _ = await waitUntil(timeout: 3) { !rig.engine.cloudRestoreInProgress }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    /// Home as a test hosts it. Outside the app's scene its scene phase reads as the background, so a test that needs
    /// the foreground says so (`.environment(\.scenePhase, .active)`, or `PhaseHost`).
    private func home(_ rig: Rig) -> some View {
        HomeView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(rig.cloud)
            .environmentObject(rig.store).environmentObject(rig.entitlements)
    }

    /// A record mirrored from another device, `seconds` into a fixed day.
    private func mirrored(_ kind: String, from device: String, at seconds: TimeInterval) -> Event {
        Event(startDate: date(seconds), endDate: date(seconds), triggeredSensors: [], cloudSyncState: .synced,
              stateChange: kind, sourceDevice: device)
    }

    /// Another device's status entries that do not arm or disarm, one a second from `start`.
    private func statusEntries(_ count: Int, from start: TimeInterval) -> [Event] {
        (0..<count).map { mirrored("pinChanged", from: "Office iPad", at: start + TimeInterval($0)) }
    }

    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_790_000_000 + seconds)
    }

    /// An installation verified for the account "owner", its file in the test's folder.
    private func verifiedEnrollment() async throws -> CloudEnrollment {
        let file = (EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "owner", resolve: { "owner" })
        try XCTSkipUnless(verified, "the enrollment could not be written")
        return enrollment
    }

    /// The PIN 4821 and the first disarm's card, as after the owner's first disarm; the closure puts both back.
    private func thePINAndTheFirstDisarmsCard() throws -> () -> Void {
        try XCTSkipUnless(KeychainService.setPIN("4821"), "Keychain unavailable in this build")
        let disarmedOnce = OnboardingState.hasDisarmedOnce
        let cardDismissed = OnboardingState.firstSessionCardDismissed
        OnboardingState.hasDisarmedOnce = true
        OnboardingState.firstSessionCardDismissed = false
        return {
            KeychainService.wipeStalePINData()
            OnboardingState.hasDisarmedOnce = disarmedOnce
            OnboardingState.firstSessionCardDismissed = cardDismissed
        }
    }

    /// Opens the Event Log as the owner does after the first disarm: the card's button, then the PIN pad.
    private func openTheEventLog(on screen: Screen) async {
        await press(FirstSessionCard.openLog, on: screen)
        await enter("4821", on: screen)
    }

    /// Presses the button `label` names on the laid-out screen, once it is offered, as a finger would.
    private func press(_ label: String, on screen: Screen) async {
        let up = await waitUntil(timeout: 5) { screen.recorder.actions[label] != nil }
        XCTAssertTrue(up, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())")
        screen.recorder.actions[label]?()
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    /// Types `pin` on the PIN pad, key by key.
    private func enter(_ pin: String, on screen: Screen) async {
        for digit in pin.map(String.init) { await press("PIN key " + digit, on: screen) }
    }

    /// Holds a fetch until the test lets it go.
    private final class Hold {
        var open = false
    }

    /// Counts the store's writes, which happen on its file queue.
    private final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    /// The app's scene phase, set by the test.
    private final class Phase: ObservableObject {
        @Published var value: ScenePhase
        init(_ value: ScenePhase) { self.value = value }
    }

    private struct PhaseHost<Content: View>: View {
        @ObservedObject var phase: Phase
        let content: Content
        var body: some View { content.environment(\.scenePhase, phase.value) }
    }

    /// A screen laid out in a window that stays up until `close()`.
    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }

    /// Async tests wait by suspending (round k's rule): a run-loop wait inside one lets no main-actor work run.
    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
