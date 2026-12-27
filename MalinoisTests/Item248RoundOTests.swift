//
//  Item248RoundOTests.swift
//  MalinoisTests
//
//  BACKLOG item 248, round o (the owner, 2026-11-22: "a, wording approved"), the answer to the look at rounds m10 and n
//  (gpt6.2-astra's GPT-6-n findings; ADR 0106's first amendment): Home pulls when it appears and when the app comes
//  forward, so another device's arm record, which no push announces, reaches Home's list (n.1); an automatic re-arm
//  stopped with the PIN or skipped ends a device's row as a disarm does (n.4); the budget of other devices' status
//  entries never removes the arm record of a device listed as armed (n.2, ADR 0088's first amendment); Home leaves out
//  the copies another iCloud account supplied (n.3); a new name for this device reaches Home when Settings closes (n.5);
//  the battery line says "plugged in", iOS's flag's meaning (n.6, the owner's words); the section reads nothing while
//  the app is in the background (n.7); a battery level that is not a number is none (n.12). Written before the change,
//  red at that commit; the guard (the budget still takes a disarmed device's arm) passes on both sides; one more guard,
//  written with the change (no Home pull while the device is offline). Round r (the look at round q, GPT-6-q.3): the
//  pull counters count only Home's requests and pause in each attempt.
//

import XCTest
import CloudKit
import Combine
import SwiftUI
@testable import Malinois

@MainActor
final class Item248RoundOTests: XCTestCase {

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248O")
    }

    override func tearDown() {
        Heartbeat.otherDevicesReadIntervalForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Home pulls (GPT-6-n.1)

    /// Home pulls when it appears: another device's arm record is silent, and before, records came in only at a launch,
    /// at Verify iCloud access, at an alert's push or when the Event Log opened. Red: Home pulled nothing.
    func testHomePullsWhenItAppears() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            return ([], true)
        }
        // In the foreground, as Home is when it appears in the app (round p: none in the background, GPT-6-o.10).
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let pulled = await waitUntil(timeout: 3) { pulls >= 1 }
        XCTAssertTrue(pulled, "Home pulls when it appears")
    }

    /// A device that arms while this device's Malinois is in the background is listed when the app comes forward: the
    /// pull brings its arm record; a glance at Control Center or a notification is not coming forward and pulls
    /// nothing (that check added with the change). Red: coming forward pulled nothing, and the device was not listed.
    func testADeviceArmedMeanwhileIsListedWhenTheAppComesForward() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        let arm = mirrored("armed", from: "Office iPad", at: 100)
        var inICloud: [Event] = []
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            return (inICloud, true)
        }
        rig.engine.latestBeatFetchForTesting = { _ in .at(Date()) }
        let phase = Phase()
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        _ = await waitUntil(timeout: 2) { pulls >= 1 }   // the pull when Home appears, which finds nothing yet
        XCTAssertFalse(screen.recorder.shown.contains("Office iPad"), "not armed yet")
        inICloud = [arm]   // the iPad arms; its record reaches iCloud, and nothing tells this device
        let before = pulls
        phase.value = .background
        try await Task.sleep(nanoseconds: 100_000_000)
        phase.value = .active
        let pulled = await waitUntil(timeout: 3) { pulls > before }
        XCTAssertTrue(pulled, "Home pulls when the app comes forward")
        let listed = await waitUntil(timeout: 3) { screen.recorder.shown.contains("Office iPad") }
        XCTAssertTrue(listed, "the device armed meanwhile is listed: \(screen.recorder.shown)")
        let settled = pulls
        phase.value = .inactive   // Control Center, a notification: not coming forward from the background
        try await Task.sleep(nanoseconds: 100_000_000)
        phase.value = .active
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(pulls, settled, "a glance at Control Center or a notification pulls nothing")
    }

    /// One Home pull at a time: coming forward again while one runs starts no second. Red: Home pulled nothing at all.
    func testHomeStartsNoSecondPullWhileOneRuns() async throws {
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
        let phase = Phase()
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        let started = await waitUntil(timeout: 3) { pulls >= 1 }
        XCTAssertTrue(started, "the pull when Home appears")
        for _ in 0..<3 {
            phase.value = .background
            try await Task.sleep(nanoseconds: 50_000_000)
            phase.value = .active
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(pulls, 1, "no second pull while the first runs")
    }

    /// Guard, written with the change: while the device is offline Home starts no pull, which could only fail and leave
    /// Home saying the event log could not be read; online again, coming forward pulls.
    func testHomePullsNothingWhileTheDeviceIsOffline() async throws {
        let rig = makeRig(.trial)
        await settle(rig)
        rig.engine.connectivity.simulateForTesting(online: false)
        var pulls = 0
        rig.engine.cloudFetchForTesting = { limit in
            guard await isHomePull(limit) else { return ([], true) }
            pulls += 1
            return ([], true)
        }
        let phase = Phase()
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(pulls, 0, "none when Home appears offline")
        rig.engine.connectivity.simulateForTesting(online: true)
        phase.value = .background
        try await Task.sleep(nanoseconds: 100_000_000)
        phase.value = .active
        let pulled = await waitUntil(timeout: 3) { pulls >= 1 }
        XCTAssertTrue(pulled, "online again, coming forward pulls")
    }

    // MARK: - A stopped or skipped re-arm ends a row (GPT-6-n.4)

    /// An automatic re-arm stopped with the PIN before it went live ("armingCancelled") and one the crash-loop guard
    /// skipped ("reArmSkipped") are followed by no disarm, so each ends the device's row as a disarm does; an arm after
    /// either lists it again. Red: the device stayed listed as armed.
    func testAStoppedOrSkippedReArmEndsADevicesRow() {
        let arm = mirrored("armed", from: "Office iPad", at: 100)
        for kind in ["armingCancelled", "reArmSkipped"] {
            let stop = mirrored(kind, from: "Office iPad", at: 200)
            XCTAssertEqual(Heartbeat.armedOtherDevices([arm, stop]), [], "\(kind) after the arm: not armed")
            let again = mirrored("armed", from: "Office iPad", at: 300)
            XCTAssertEqual(Heartbeat.armedOtherDevices([stop, again, arm]).map(\.session), [again.id],
                           "armed again after \(kind)")
        }
    }

    // MARK: - The status budget (GPT-6-n.2; ADR 0088's first amendment)

    /// Other devices' status entries share one budget, the oldest going first; the arm record of a device listed as
    /// armed is not taken, and the next oldest goes in its place. Red: a device armed for weeks lost its arm record and
    /// its row.
    func testTheStatusBudgetKeepsTheArmOfADeviceListedAsArmed() {
        let store = EventStore()
        let arm = mirrored("armed", from: "Hall iPhone", at: 0)
        store.merge([arm])
        store.merge(statusEntries(EventStore.maxMirroredAuditEvents, from: 1))
        XCTAssertTrue(store.events.contains { $0.id == arm.id }, "the armed device's arm record stays")
        XCTAssertEqual(store.events.filter(\.isMirrored).count, EventStore.maxMirroredAuditEvents,
                       "the budget holds: another entry went in its place")
        XCTAssertEqual(Heartbeat.armedOtherDevices(store.events).map(\.name), ["Hall iPhone"], "still listed")
    }

    /// Guard: the arm record of a device disarmed since is the budget's like any other entry, the oldest going first.
    func testTheStatusBudgetStillTakesTheArmOfADeviceDisarmedSince() {
        let store = EventStore()
        let arm = mirrored("armed", from: "Hall iPhone", at: 0)
        let disarm = mirrored("disarmed", from: "Hall iPhone", at: 1)
        store.merge([arm, disarm])
        store.merge(statusEntries(EventStore.maxMirroredAuditEvents - 1, from: 2))
        XCTAssertFalse(store.events.contains { $0.id == arm.id }, "the oldest entry goes, as before")
        XCTAssertTrue(store.events.contains { $0.id == disarm.id })
    }

    /// BACKLOG 267's P4, ruled into 1.15 (ADR 0113): 111 made-up devices armed through the real merge, nothing in
    /// flight: Home lists the devices of the ten newest arms, the budget for other devices' status entries stays at 100,
    /// and the older unlisted arms are taken. Red: all 111 listed, and the pool over 100.
    func testMoreArmedDevicesThanTheBudgetDoNotKeepTheMirroredPoolOverIt() {
        let store = EventStore()
        let arms = (0..<111).map { n -> Event in
            var arm = mirrored("armed", from: "Made-up \(n)", at: TimeInterval(n))
            arm.sourceDeviceID = UUID()
            return arm
        }
        store.merge(arms)
        XCTAssertEqual(Set(Heartbeat.armedOtherDevices(store.events).map(\.session)), Set(arms.suffix(10).map(\.id)),
                       "the ten newest arms")
        XCTAssertEqual(store.events.filter(\.isMirrored).count, EventStore.maxMirroredAuditEvents, "the pool stays at 100")
        XCTAssertFalse(store.events.contains { $0.id == arms[0].id }, "an older unlisted arm is taken")
    }

    // MARK: - Another iCloud account's devices (GPT-6-n.3)

    /// After this device verifies another iCloud account, the devices of the account verified before are not listed:
    /// each copy stays bound to the account that supplied it, and Home lists only the verified account's. Red: the old
    /// account's armed device was listed, reading "Could not check iCloud".
    func testHomeLeavesOutTheDevicesOfAnotherICloudAccount() async throws {
        let enrollment = try await verifiedEnrollment()
        CloudEnrollment.sharedForTesting = enrollment
        let before = mirrored("armed", from: "Office iPad", at: 100)
        let ownersLease = try XCTUnwrap(enrollment.authorize(account: "owner"), "the first account's lease")
        XCTAssertTrue(enrollment.registerRemoteEvents([before], lease: ownersLease), "the fetch notes whose copy it is")
        let switched = await enrollment.enroll(account: "other", resolve: { "other" })
        try XCTSkipUnless(switched, "the second account could not be verified")
        let now = mirrored("armed", from: "Hall iPhone", at: 200)
        let othersLease = try XCTUnwrap(enrollment.authorize(account: "other"), "the verified account's lease")
        XCTAssertTrue(enrollment.registerRemoteEvents([now], lease: othersLease))
        let rig = makeRig(.trial)
        rig.store.merge([before, now])
        rig.engine.latestBeatFetchForTesting = { _ in .at(Date()) }
        let shown = try await shownOnScreen(home(rig), until: { $0.contains("Hall iPhone") }).shown
        XCTAssertFalse(shown.contains("Office iPad"), "the account verified before's device: \(shown)")
    }

    // MARK: - This device's name (GPT-6-n.5)

    /// Closing Settings reads this device's name again, so a label just given reaches Home's comparison, not only at
    /// the next relaunch or arm. Red: Settings' close did not read it.
    func testClosingSettingsReadsThisDevicesNameAgain() throws {
        let home = try source("Malinois/Views/HomeView.swift")
        let sheet = try XCTUnwrap(home.range(of: ".sheet(isPresented: $showSettings"), "Home's Settings sheet")
        XCTAssertTrue(home[sheet.upperBound...].prefix(320).contains("engine.refreshDeviceName()"),
                      "read again when Settings closes")
    }

    /// A new name tells the screens that read it, so Home draws its list again with it. Red: the name changed and
    /// nothing was told.
    func testANewNameForThisDeviceTellsTheScreensThatReadIt() {
        let rig = makeRig(.trial)
        let saved = DeviceInfo.name
        defer { DeviceInfo.name = saved }
        rig.settings.deviceLabel = "Hall iPad"
        rig.engine.refreshDeviceName()
        rig.settings.deviceLabel = "Kitchen iPad"
        var told = 0
        let watching = rig.engine.objectWillChange.sink { _ in told += 1 }
        defer { watching.cancel() }
        rig.engine.refreshDeviceName()
        XCTAssertEqual(DeviceInfo.name, "Kitchen iPad")
        XCTAssertGreaterThanOrEqual(told, 1, "the screens that read the name are told")
    }

    // MARK: - The battery line (GPT-6-n.6, the owner's words; GPT-6-n.12)

    /// iOS's flag means on a charger, charging or full, so the line says "plugged in" (the owner, 2026-11-22: "a,
    /// wording approved"; the word the app already uses for it). Red: "charging", for a full phone on a charger too.
    func testTheBatteryLineSaysPluggedIn() {
        let heard = date(100)
        XCTAssertEqual(Heartbeat.batteryLine(.at(heard, battery: BeatBattery(level: 0.64, charging: true))),
                       "Battery 64%, plugged in")
        XCTAssertEqual(Heartbeat.batteryLine(.at(heard, battery: BeatBattery(level: 1, charging: true))),
                       "Battery 100%, plugged in", "full, on a charger")
        XCTAssertEqual(Heartbeat.batteryLine(.at(heard, battery: BeatBattery(level: 0.64, charging: false))), "Battery 64%")
    }

    /// A beat whose level is not a finite number carries no battery: the row's line would turn it into a whole number,
    /// which a level that is not a number stops the app at. Red: the reader passed it on.
    func testABatteryLevelThatIsNotANumberIsNone() {
        for level in [Double.nan, .infinity, -.infinity] {
            let record = CKRecord(recordType: CloudExfiltrator.beatRecordTypeV2)
            record.encryptedValues["batteryLevel"] = level
            record.encryptedValues["charging"] = true
            XCTAssertNil(CloudExfiltrator.beatBattery(of: record), "\(level): none")
        }
        let record = CKRecord(recordType: CloudExfiltrator.beatRecordTypeV2)
        record.encryptedValues["batteryLevel"] = 0.64
        XCTAssertEqual(CloudExfiltrator.beatBattery(of: record), BeatBattery(level: 0.64, charging: false), "a number is read")
    }

    // MARK: - No reads in the background (GPT-6-n.7)

    /// The section reads nothing while the app is in the background, and again when it comes forward. Red: its reads
    /// went on at each interval.
    func testTheSectionReadsNothingInTheBackground() async throws {
        Heartbeat.otherDevicesReadIntervalForTesting = 0.1
        let rig = makeRig(.trial)
        rig.store.merge([mirrored("armed", from: "Office iPad", at: 100)])
        var asked = 0
        rig.engine.latestBeatFetchForTesting = { _ in asked += 1; return .at(Date()) }
        let phase = Phase()
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        let read = await waitUntil(timeout: 3) { asked >= 1 }
        XCTAssertTrue(read, "read when it appears")
        phase.value = .background
        try await Task.sleep(nanoseconds: 150_000_000)   // a read under way ends
        let before = asked
        try await Task.sleep(nanoseconds: 600_000_000)   // six intervals
        XCTAssertEqual(asked, before, "no reads in the background")
        phase.value = .active
        let again = await waitUntil(timeout: 3) { asked > before }
        XCTAssertTrue(again, "read again when the app comes forward")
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

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// Holds a fetch until the test lets it go.
    private final class Hold {
        var open = false
    }

    /// The app's scene phase, set by the test.
    private final class Phase: ObservableObject {
        @Published var value: ScenePhase = .active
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
