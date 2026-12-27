//
//  Item248RoundQTests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round q (the owner, 2026-11-22: "a"), the answer to the look at round p (gpt6.2-astra's GPT-6-p
//  findings): a listed device's row with no answer says "Could not check iCloud" while the device is offline, not
//  "Checking iCloud" (p.3); a merge reports what the log kept (p.5); a reconnect while one of Home's pulls runs makes one
//  more attempt when it ends incomplete (p.1); a read that fails as the connection drops keeps the row's last answer
//  (p.2). Written before the change, red at that commit; each test goes through the screen or the store. Round p's
//  tests that p.7 found weak are made firmer in their own class. Then the subagent's look at round q, before the outside
//  one: a reconnect during a pull that ran to the end owes nothing (Q.2) and nothing is read offline once a read sees the
//  drop, red first; a read failing online says "Could not check iCloud" and an incomplete pull is not asked again at once
//  (Q.3), guards. Then round r (the owner, 2026-11-23: "a"), the answer to the look at round q (GPT-6-q findings),
//  tests only: the online failure's guard pinned online and counting its read (q.2); a guard with the attempt after a
//  reconnect failing too (q.4); the pull counters count only Home's requests, each attempt's answer decided as it
//  starts (q.3).
//

import XCTest
import SwiftUI
@testable import Malinois

@MainActor
final class Item248RoundQTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248Q")
    }

    override func tearDown() {
        Heartbeat.otherDevicesReadIntervalForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The row while offline (GPT-6-p.3)

    /// Offline from Home's appearance, a listed device's row with no answer yet says "Could not check iCloud" (ADR 0020's
    /// words), not "Checking iCloud", which claims a read that is not happening; online again, it reads. Red: it said
    /// "Checking iCloud" for the whole outage.
    func testAnOfflineRowWithNoAnswerSaysICloudCouldNotBeChecked() async throws {
        let rig = makeRig(.trial)
        // Home's pulls answered whole after a pause: on the simulator's own route a pull asked again and again would
        // never suspend, and this test would hang where it should fail (round r).
        await settle(rig)
        rig.engine.cloudFetchForTesting = { _ in await fakeFetchPause(); return ([], true) }
        rig.engine.connectivity.simulateForTesting(online: false)
        rig.store.merge([mirrored("armed", from: "Office iPad", at: 100)])
        var asked = 0
        rig.engine.latestBeatFetchForTesting = { _ in
            asked += 1
            return .at(Date(), battery: BeatBattery(level: 0.64, charging: false))
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let listed = await waitUntil(timeout: 3) { screen.recorder.shown.contains("Office iPad") }
        XCTAssertTrue(listed, "listed: \(screen.recorder.shown)")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(screen.recorder.shown.contains("Could not check iCloud"), "\(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains("Checking iCloud"), "no read is under way")
        XCTAssertEqual(asked, 0, "nothing read offline")
        rig.engine.connectivity.simulateForTesting(online: true)
        let read = await waitUntil(timeout: 3) { screen.recorder.shown.contains("Battery 64%") }
        XCTAssertTrue(read, "read once the connection is back: \(screen.recorder.shown)")
    }

    // MARK: - The merge's count (GPT-6-p.5)

    /// A page the limit keeps only part of reports what the log kept: with a full budget and a listed device's arm kept,
    /// a recent new copy stays and an old one goes, and the merge reports one. Red: it reported two.
    func testAPartlyKeptPageReportsWhatTheLogKept() {
        let saved = DeviceInfo.name
        DeviceInfo.name = "This test's device"   // not the arm's device, so its arm is listed and kept
        defer { DeviceInfo.name = saved }
        let store = EventStore()
        store.merge([mirrored("armed", from: "Hall iPhone", at: 0)])
        store.merge(statusEntries(EventStore.maxMirroredAuditEvents, from: 10))   // full: the arm kept, 99 of these
        let recent = mirrored("pinChanged", from: "Office iPad", at: 1_000)
        let old = mirrored("pinChanged", from: "Office iPad", at: 5)
        XCTAssertEqual(store.merge([recent, old]), 1, "the recent one kept, the old one removed by the limit")
        XCTAssertTrue(store.events.contains { $0.id == recent.id })
        XCTAssertFalse(store.events.contains { $0.id == old.id })
    }

    // MARK: - A reconnect while a pull runs (GPT-6-p.1)

    /// A reconnect while one of Home's pulls runs makes one more attempt once that pull ends incomplete, rather than
    /// waiting for Home's next request; one more and no more. Red: the second attempt waited.
    func testAReconnectWhileAPullRunsMakesOneMoreAttemptWhenItEndsIncomplete() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        let hold = Hold()
        defer { hold.open = true }
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            let attempt = pulls   // its answer decided as it starts (round r, GPT-6-q.3)
            if attempt == 1 { while !hold.open { try? await Task.sleep(nanoseconds: 10_000_000) } }
            return ([], attempt > 1)   // the first ends incomplete
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let started = await waitUntil(timeout: 3) { pulls == 1 }
        XCTAssertTrue(started, "the pull when Home appears, held")
        rig.engine.connectivity.simulateForTesting(online: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        rig.engine.connectivity.simulateForTesting(online: true)   // back while it runs
        try await Task.sleep(nanoseconds: 100_000_000)
        hold.open = true   // it ends incomplete
        let again = await waitUntil(timeout: 3) { pulls == 2 }
        XCTAssertTrue(again, "one more attempt: \(pulls) pulls")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 2, "and no more")
    }

    /// A connection that comes back while a Home pull runs owes nothing when that pull ran to the end (the subagent's look
    /// at round q, Q.2: a needless full pull). Red: one more pull followed.
    func testAReconnectDuringAPullThatRanToTheEndMakesNoOtherAttempt() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        let hold = Hold()
        defer { hold.open = true }
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            if pulls == 1 { while !hold.open { try? await Task.sleep(nanoseconds: 10_000_000) } }
            return ([], true)   // it runs to the end
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let started = await waitUntil(timeout: 3) { pulls == 1 }
        XCTAssertTrue(started, "the pull when Home appears, held")
        rig.engine.connectivity.simulateForTesting(online: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        rig.engine.connectivity.simulateForTesting(online: true)   // back while it runs
        try await Task.sleep(nanoseconds: 100_000_000)
        hold.open = true
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(pulls, 1, "no other attempt after a pull that ran to the end")
    }

    /// Guard (round r, GPT-6-q.4): when the attempt a reconnect added fails too, as under a lasting iCloud error, no
    /// third follows at once: the pull is owed, and the connection's next return makes it, once.
    func testARetryAfterAReconnectThatFailsTooIsTheLastUntilTheNextReturn() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        let hold = Hold()
        let mended = Hold()   // open: iCloud's error is over, and a pull runs to the end
        defer { hold.open = true; mended.open = true }   // a pull asked again and again ends with the test
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            let whole = mended.open   // decided as the attempt starts
            if pulls == 1 { while !hold.open { try? await Task.sleep(nanoseconds: 10_000_000) } }
            return ([], whole)
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let started = await waitUntil(timeout: 3) { pulls == 1 }
        XCTAssertTrue(started, "the pull when Home appears, held")
        rig.engine.connectivity.simulateForTesting(online: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        rig.engine.connectivity.simulateForTesting(online: true)   // back while it runs
        try await Task.sleep(nanoseconds: 100_000_000)
        hold.open = true   // it ends incomplete, and so does the attempt after it
        let again = await waitUntil(timeout: 3) { pulls == 2 }
        XCTAssertTrue(again, "one more attempt: \(pulls) pulls")
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(pulls, 2, "no third while the error lasts")
        mended.open = true
        rig.engine.connectivity.simulateForTesting(online: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        rig.engine.connectivity.simulateForTesting(online: true)   // the next return makes the owed pull
        let made = await waitUntil(timeout: 3) { pulls == 3 }
        XCTAssertTrue(made, "the owed pull, at the next return: \(pulls) pulls")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, 3, "once")
    }

    // MARK: - A read that fails as the connection drops (GPT-6-p.2)

    /// A read that fails as the connection drops, answered before its task is replaced, says nothing new: the row keeps
    /// its last answer, its time and battery. Red: the row lost them for "Could not check iCloud".
    func testAReadThatFailsAsTheConnectionDropsKeepsTheLastAnswer() async throws {
        Heartbeat.otherDevicesReadIntervalForTesting = 0.2
        let rig = makeRig(.trial)
        rig.store.merge([mirrored("armed", from: "Office iPad", at: 100)])
        var asked = 0
        let connectivity = rig.engine.connectivity
        rig.engine.latestBeatFetchForTesting = { _ in
            asked += 1
            if asked == 1 { return .at(Date(), battery: BeatBattery(level: 0.64, charging: false)) }
            connectivity.simulateForTesting(online: false)   // the connection drops while this read is out
            return .unknown
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let first = await waitUntil(timeout: 3) { screen.recorder.shown.contains("Battery 64%") }
        XCTAssertTrue(first, "the first answer shown: \(screen.recorder.shown)")
        let dropped = await waitUntil(timeout: 3) { asked >= 2 }
        XCTAssertTrue(dropped, "the second read, failing as the connection drops")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(screen.recorder.shown.contains("Battery 64%"), "the last answer kept: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains("Could not check iCloud"))
    }

    /// Once a read sees the connection gone, the round reads no other device until the connection returns (ADR 0107's
    /// decision 4; the subagent's look at round q). Red: the next device was read offline.
    func testNothingIsReadOfflineOnceAReadSeesTheDrop() async throws {
        let rig = makeRig(.trial)
        rig.store.merge([mirrored("armed", from: "Office iPad", at: 100), mirrored("armed", from: "Hall iPhone", at: 200)])
        var asked = 0
        let connectivity = rig.engine.connectivity
        rig.engine.latestBeatFetchForTesting = { _ in
            asked += 1
            connectivity.simulateForTesting(online: false)   // the first read sees the connection drop
            return .unknown
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let first = await waitUntil(timeout: 3) { asked >= 1 }
        XCTAssertTrue(first, "the first read")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(asked, 1, "the other device not read offline")
    }

    /// Guard (the subagent's look at round q, Q.3): a read that fails while the device is online says "Could not check
    /// iCloud", ADR 0020's words; only an answer that fails offline is skipped. Made firm in round r (GPT-6-q.2 and the
    /// subagent's R.1): a row with no answer says the same words offline, so the connection is pinned online, the read
    /// is counted, and while it is held the row says "Checking iCloud", so the words come from its answer.
    func testAReadThatFailsWhileOnlineSaysICloudCouldNotBeChecked() async throws {
        let rig = makeRig(.trial)
        rig.engine.connectivity.simulateForTesting(online: true)
        let arm = mirrored("armed", from: "Office iPad", at: 100)
        rig.store.merge([arm])
        let hold = Hold()
        defer { hold.open = true }
        var asked: [UUID] = []
        rig.engine.latestBeatFetchForTesting = { session in
            asked.append(session)
            while !hold.open { try? await Task.sleep(nanoseconds: 10_000_000) }
            return .unknown
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let reading = await waitUntil(timeout: 3) { !asked.isEmpty && screen.recorder.shown.contains("Office iPad") }
        XCTAssertTrue(reading, "the read under way: \(screen.recorder.shown)")
        XCTAssertTrue(screen.recorder.shown.contains("Checking iCloud"), "no answer yet: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains("Could not check iCloud"), "not before the answer")
        hold.open = true   // the read fails
        let failed = await waitUntil(timeout: 3) { screen.recorder.shown.contains("Could not check iCloud") }
        XCTAssertTrue(failed, "\(screen.recorder.shown)")
        XCTAssertEqual(Set(asked), [arm.id], "the listed device's session read: \(asked)")
    }

    // MARK: - Rigs and helpers

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let cloud: CloudExfiltrator
        let entitlements: ProEntitlements
    }

    private func makeRig(_ status: ProEntitlements.Status) -> Rig {
        let settings = AppSettings(alarm: true)
        let entitlements = ProEntitlements(resolvedAs: status)
        let cloud = CloudExfiltrator()
        let store = EventStore()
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
    /// the foreground says so (`.environment(\.scenePhase, .active)`).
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

    /// Holds a fetch until the test lets it go; or, as `mended`, says when iCloud's error is over.
    private final class Hold {
        var open = false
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
