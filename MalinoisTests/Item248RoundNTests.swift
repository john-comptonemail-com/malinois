//
//  Item248RoundNTests.swift
//  MalinoisTests
//
//  BACKLOG item 248's (1b), round n (the owner, 2026-11-21: "b, wording approved"; ADR 0106): Home shows, in plain
//  view, each other device armed now, when it was last heard from and its battery, read from the beat record the
//  reader already fetches whole; nothing alerts (ADR 0020's decision 5). Written before the change, red at that commit
//  over compile-only stubs; the guards (no section on the free tier, none with no device armed) pass on both sides.
//

import XCTest
import CloudKit
import SwiftUI
@testable import Malinois

@MainActor
final class Item248RoundNTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248N")
    }

    override func tearDown() {
        Heartbeat.otherDevicesReadIntervalForTesting = nil
        Heartbeat.otherDevicesLinePeriodForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Which devices are armed

    /// A device is armed, as this device knows it, while the newest of its arm and disarm records here says armed; the
    /// session read is that arm record's.
    func testADeviceIsArmedFromItsArmUntilItsDisarm() {
        let arm = mirrored("armed", from: "iPad mini", at: 100)
        XCTAssertEqual(Heartbeat.armedOtherDevices([arm]),
                       [Heartbeat.ArmedDevice(name: "iPad mini", session: arm.id, armedAt: arm.startDate)])
        let disarm = mirrored("disarmed", from: "iPad mini", at: 200)
        XCTAssertEqual(Heartbeat.armedOtherDevices([arm, disarm]), [], "disarmed since")
        let again = mirrored("armed", from: "iPad mini", at: 300)
        XCTAssertEqual(Heartbeat.armedOtherDevices([disarm, again, arm]).map(\.session), [again.id],
                       "the newer arm's session, whatever the log's order")
    }

    /// This device's own records are not another device's, and records of other kinds change nothing.
    func testOnlyAnotherDevicesArmAndDisarmCount() {
        let own = Event(startDate: date(100), endDate: date(100), triggeredSensors: [], cloudSyncState: .synced,
                        stateChange: "armed")
        let trip = Event(startDate: date(150), endDate: date(150), triggeredSensors: [.motion], cloudSyncState: .synced,
                         sourceDevice: "iPad mini")
        let arm = mirrored("armed", from: "iPad mini", at: 100)
        let pin = mirrored("pinChanged", from: "iPad mini", at: 200)
        XCTAssertEqual(Heartbeat.armedOtherDevices([own, trip, arm, pin]).map(\.session), [arm.id])
        XCTAssertEqual(Heartbeat.armedOtherDevices([own]), [], "this device's own arm")
    }

    /// Two devices armed are listed by name; two with the same name (no label set in Settings) show as one, the newer
    /// arm: a record names its device, nothing more (a stated limit).
    func testDevicesAreListedByNameAndOneNameIsOneRow() {
        let air = mirrored("armed", from: "iPhone Air", at: 100)
        let mini = mirrored("armed", from: "iPad mini", at: 200)
        XCTAssertEqual(Heartbeat.armedOtherDevices([air, mini]).map(\.name), ["iPad mini", "iPhone Air"])
        let secondAir = mirrored("armed", from: "iPhone Air", at: 300)
        XCTAssertEqual(Heartbeat.armedOtherDevices([air, mini, secondAir]).map(\.session), [mini.id, secondAir.id])
    }

    /// Guard, written with the change: a record with this device's own name is this device's, come back after a
    /// reinstall (as Home's notifications line has it), so it is not another device armed.
    func testARecordWithThisDevicesNameIsNotAnotherDevice() {
        let own = mirrored("armed", from: "iPhone 17 Pro", at: 100)
        let mini = mirrored("armed", from: "iPad mini", at: 200)
        XCTAssertEqual(Heartbeat.armedOtherDevices([own, mini], thisDevice: "iPhone 17 Pro").map(\.name), ["iPad mini"])
    }

    // MARK: - What a row says

    /// The battery line, in the owner's words: the level as of the last beat, and that it is plugged in when it is (the
    /// words since round o: GPT-6-n.6).
    func testTheBatteryLine() {
        let heard = date(100)
        XCTAssertEqual(Heartbeat.batteryLine(.at(heard, battery: BeatBattery(level: 0.64, charging: true))),
                       "Battery 64%, plugged in")
        XCTAssertEqual(Heartbeat.batteryLine(.at(heard, battery: BeatBattery(level: 0.64, charging: false))), "Battery 64%")
        XCTAssertEqual(Heartbeat.batteryLine(.at(heard, battery: BeatBattery(level: 1, charging: false))), "Battery 100%")
        XCTAssertNil(Heartbeat.batteryLine(.at(heard)), "a beat with no level")
        XCTAssertNil(Heartbeat.batteryLine(.never))
        XCTAssertNil(Heartbeat.batteryLine(.unknown))
        XCTAssertNil(Heartbeat.batteryLine(nil))
    }

    /// When it was last heard from: iOS's words for the time gone by, then the time, with the date when it is not
    /// today; or, in ADR 0020's words, why not. On fixed times, with a case across midnight (round o, GPT-6-n.10: it
    /// took the clock's time, and failed when run between 00:00 and 00:04).
    func testTheLastHeardLine() throws {
        let now = try XCTUnwrap(Calendar.current.date(bySettingHour: 14, minute: 5, second: 0, of: date(0)))
        let heard = now.addingTimeInterval(-240)
        XCTAssertEqual(Heartbeat.lastHeardLine(.at(heard), now: now),
                       "Last heard \(ago(heard, now)), at \(heard.formatted(date: .omitted, time: .shortened))")
        let older = now.addingTimeInterval(-3 * 86_400)
        XCTAssertEqual(Heartbeat.lastHeardLine(.at(older), now: now),
                       "Last heard \(ago(older, now)), at \(older.formatted(.dateTime.month(.abbreviated).day().hour().minute()))",
                       "an earlier day: the day, then the time, with no second \"at\" (corrected with the fix)")
        let afterMidnight = try XCTUnwrap(Calendar.current.date(bySettingHour: 0, minute: 2, second: 0, of: date(0)))
        let beforeMidnight = afterMidnight.addingTimeInterval(-240)
        XCTAssertEqual(Heartbeat.lastHeardLine(.at(beforeMidnight), now: afterMidnight),
                       "Last heard \(ago(beforeMidnight, afterMidnight)), at "
                           + beforeMidnight.formatted(.dateTime.month(.abbreviated).day().hour().minute()),
                       "four minutes before midnight, seen just after it: the day before, with its date")
        XCTAssertEqual(Heartbeat.lastHeardLine(nil, now: now), "Checking iCloud")
        XCTAssertEqual(Heartbeat.lastHeardLine(.never, now: now), "No heartbeat on record")
        XCTAssertEqual(Heartbeat.lastHeardLine(.unknown, now: now), "Could not check iCloud")
    }

    /// The reader takes the battery from the record it already fetches whole, as the beat wrote it; a beat with no level
    /// carries none.
    func testTheReaderTakesTheBatteryTheBeatWrote() throws {
        let session = UUID()
        let beat = HeartbeatBeat(session: session, sequence: 3, deviceName: "iPad mini", batteryLevel: 0.64, charging: true)
        let latest = try XCTUnwrap(CloudExfiltrator.makeBeatRecords(beat).last, "the session's latest record")
        XCTAssertEqual(CloudExfiltrator.beatBattery(of: latest), BeatBattery(level: 0.64, charging: true))
        let unknown = HeartbeatBeat(session: session, sequence: 4, deviceName: "iPad mini", batteryLevel: nil, charging: false)
        XCTAssertNil(CloudExfiltrator.beatBattery(of: try XCTUnwrap(CloudExfiltrator.makeBeatRecords(unknown).last)))
    }

    // MARK: - Home

    /// A device whose last sign of life was over 15 minutes old as it was read is said to be silent, with the time, and the day where
    /// it is not today's: one is due every five (field-15; BACKLOG 290, the second round; the owner, 2026-12-22: "Approve all"). Only
    /// a real answer counts, by when it was read, never by the time now. Red: "Last heard 3 hr. ago", as of any other.
    func testASilentDevicesLineAndWhenItIsOne() throws {
        let now = try XCTUnwrap(Calendar.current.date(bySettingHour: 14, minute: 5, second: 0, of: date(0)))
        let since = now.addingTimeInterval(-3_600)
        XCTAssertEqual(Heartbeat.silentLine(since: since, now: now),
                       "Not heard from since \(since.formatted(date: .omitted, time: .shortened)). It may no longer be watching.")
        let older = now.addingTimeInterval(-3 * 86_400)
        XCTAssertEqual(Heartbeat.silentLine(since: older, now: now),
                       "Not heard from since \(older.formatted(.dateTime.month(.abbreviated).day().hour().minute())). It may no longer be "
                           + "watching.", "an earlier day: its date, as \"Last heard\" has it")
        XCTAssertTrue(Heartbeat.isSilent(.at(now.addingTimeInterval(-901)), readAt: now))
        XCTAssertFalse(Heartbeat.isSilent(.at(now.addingTimeInterval(-900)), readAt: now), "a control: three beats late, not more")
        XCTAssertFalse(Heartbeat.isSilent(.at(now.addingTimeInterval(60)), readAt: now), "a control: iCloud's clock ahead of this one's")
        XCTAssertFalse(Heartbeat.isSilent(.never, readAt: now), "a control: a device that sends none")
        XCTAssertFalse(Heartbeat.isSilent(.unknown, readAt: now), "a control: iCloud could not be asked")
    }

    /// On Home, in orange, read aloud as a warning; a device heard from lately stays as it was, beside it. Red: both grey, both "Last
    /// heard".
    func testHomeWarnsOfAnArmedDeviceNotHeardFrom() async throws {
        let rig = makeRig(.trial)
        let silent = mirrored("armed", from: "iPad mini", at: 100), lively = mirrored("armed", from: "iPhone Air", at: 90)
        rig.store.merge([silent, lively])
        let long = Date().addingTimeInterval(-3 * 3_600), lately = Date().addingTimeInterval(-240)
        rig.engine.latestBeatFetchForTesting = { session in .at(session == silent.id ? long : lately) }
        let shown = try await shownOnScreen(home(rig).environment(\.scenePhase, .active), until: { shown in
            shown.contains { $0.hasPrefix("Not heard from since ") } && shown.contains { $0.hasPrefix("Last heard ") }
        }).shown
        let line = Heartbeat.silentLine(since: long, now: Date())
        XCTAssertTrue(shown.contains("Spoken: Warning: " + line), "\(shown)")
        XCTAssertTrue(shown.contains(HomeView.tintReport(line, warns: true)), "\(shown)")
        XCTAssertEqual(shown.filter { $0.hasPrefix("Last heard ") }.count, 1, "a control: the other one: \(shown)")
    }

    /// On Pro, Home shows the section: its title, the armed device's name, when it was last heard from, its battery,
    /// and the line under it. Red: Home showed none of it.
    func testHomeShowsEachArmedDeviceOnPro() async throws {
        let rig = makeRig(.trial)
        let arm = mirrored("armed", from: "iPad mini", at: 100)
        rig.store.merge([arm])
        let heard = Date().addingTimeInterval(-240)
        var asked: [UUID] = []
        rig.engine.latestBeatFetchForTesting = { session in
            asked.append(session)
            return .at(heard, battery: BeatBattery(level: 0.64, charging: true))
        }
        let shown = try await shownOnScreen(home(rig).environment(\.scenePhase, .active),
                                            until: { $0.contains("Battery 64%, plugged in") }).shown
        XCTAssertTrue(shown.contains(Heartbeat.otherDevicesTitle), "the title: \(shown)")
        XCTAssertTrue(shown.contains("iPad mini"), "the device's name: \(shown)")
        XCTAssertTrue(shown.contains { $0.hasPrefix("Last heard ") }, "when it was last heard from: \(shown)")
        XCTAssertTrue(shown.contains(Heartbeat.otherDevicesFooter), "the line under it: \(shown)")
        XCTAssertEqual(asked.first, arm.id, "the arm record's session read")
    }

    /// Guard: on the free tier, no section: the reader needs the verified account's iCloud, and beats are Pro's.
    func testHomeShowsNoSectionOnTheFreeTier() async throws {
        let rig = makeRig(.free)
        rig.store.merge([mirrored("armed", from: "iPad mini", at: 100)])
        rig.engine.latestBeatFetchForTesting = { _ in .at(Date(), battery: BeatBattery(level: 0.64, charging: true)) }
        let shown = try await shownOnScreen(home(rig), until: { $0.contains("Settings") }).shown
        XCTAssertFalse(shown.contains(Heartbeat.otherDevicesTitle), "no section: \(shown)")
        XCTAssertFalse(shown.contains("iPad mini"))
    }

    /// Guard: with no other device armed (its disarm has arrived), no section.
    func testHomeShowsNoSectionWhenNoOtherDeviceIsArmed() async throws {
        let rig = makeRig(.trial)
        rig.store.merge([mirrored("armed", from: "iPad mini", at: 100), mirrored("disarmed", from: "iPad mini", at: 200)])
        var asked = 0
        rig.engine.latestBeatFetchForTesting = { _ in asked += 1; return .never }
        let shown = try await shownOnScreen(home(rig).environment(\.scenePhase, .active),
                                            until: { $0.contains("Settings") }).shown
        XCTAssertFalse(shown.contains(Heartbeat.otherDevicesTitle), "no section: \(shown)")
        XCTAssertEqual(asked, 0, "nothing asked of iCloud")
    }

    /// The section reads again when the app comes forward. Red: no section, no read.
    func testTheSectionReadsAgainWhenTheAppComesForward() async throws {
        let rig = makeRig(.trial)
        rig.store.merge([mirrored("armed", from: "iPad mini", at: 100)])
        var asked = 0
        rig.engine.latestBeatFetchForTesting = { _ in asked += 1; return .at(Date()) }
        let phase = Phase()
        let screen = try layOut(PhaseHost(phase: phase, content: home(rig)))
        defer { screen.close() }
        let first = await waitUntil(timeout: 3) { asked >= 1 }
        XCTAssertTrue(first, "read when it appears")
        let before = asked
        phase.value = .background
        try await Task.sleep(nanoseconds: 100_000_000)
        phase.value = .active
        let again = await waitUntil(timeout: 3) { asked > before }
        XCTAssertTrue(again, "read again when the app comes forward: \(asked) reads")
    }

    /// The section reads again every interval while it is on screen (a beat's five minutes; shortened here). Red: no
    /// read.
    func testTheSectionReadsAgainWhileOnScreen() async throws {
        Heartbeat.otherDevicesReadIntervalForTesting = 0.2
        let rig = makeRig(.trial)
        rig.store.merge([mirrored("armed", from: "iPad mini", at: 100)])
        var asked = 0
        rig.engine.latestBeatFetchForTesting = { _ in asked += 1; return .at(Date()) }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        let read = await waitUntil(timeout: 5) { asked >= 3 }
        XCTAssertTrue(read, "read again at each interval: \(asked) reads")
    }

    /// The time gone by counts on while the row is on screen, with no further answer from iCloud, as offline: otherwise a device that
    /// has been silent for hours still reads as heard from a minute ago (BACKLOG 290, the audit's 162). Counted faster here, and in
    /// seconds, as iOS words a time under a minute. Three different lines, not two: Home drawn anew for a reason of its own would
    /// change the line once.
    func testTheTimeGoneByCountsOnWithNoFurtherAnswer() async throws {
        Heartbeat.otherDevicesReadIntervalForTesting = 300
        Heartbeat.otherDevicesLinePeriodForTesting = 0.2
        let rig = makeRig(.trial)
        rig.store.merge([mirrored("armed", from: "iPad mini", at: 100)])
        let heard = Date().addingTimeInterval(-20)
        var asked = 0
        rig.engine.latestBeatFetchForTesting = { _ in asked += 1; return .at(heard) }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active))
        defer { screen.close() }
        func line() -> String? { screen.recorder.shown.first { $0.hasPrefix("Last heard ") } }
        let first = await waitUntil(timeout: 5) { line() != nil }
        XCTAssertTrue(first, "the row's line - a control: \(screen.recorder.shown)")
        try await Task.sleep(for: .seconds(1))   // Home's own first drawings are over
        let reads = asked
        var lines: Set<String> = []
        _ = await waitUntil(timeout: 8) {
            if let now = line() { lines.insert(now) }
            return lines.count >= 3
        }
        XCTAssertGreaterThanOrEqual(lines.count, 3, "the line counts on: \(lines.sorted())")
        XCTAssertEqual(asked, reads, "with no further answer - a control")
    }

    // MARK: - The detail screen

    /// The arm record's detail screen shows the battery too, in the same words. Red: it showed when only.
    func testTheDetailScreenShowsTheBattery() async throws {
        let rig = makeRig(.trial)
        let arm = mirrored("armed", from: "iPad mini", at: 100)
        rig.store.merge([arm])
        rig.engine.latestBeatFetchForTesting = { _ in .at(Date(), battery: BeatBattery(level: 0.64, charging: true)) }
        let detail = NavigationStack { EventDetailView(event: arm) }
            .environmentObject(rig.store).environmentObject(rig.engine).environmentObject(rig.entitlements)
        let shown = try await shownOnScreen(detail, until: { $0.contains("Battery 64%, plugged in") }, timeout: .seconds(3)).shown
        XCTAssertTrue(shown.contains("Battery 64%, plugged in"), "the battery beside when: \(shown)")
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

    /// Home as a test hosts it, outside the app's scene, where its scene phase reads as the background (round o's run at
    /// its fix showed it): a test of the section's reads gives it the foreground the app's scene gives Home, since
    /// round o reads nothing in the background (GPT-6-n.7).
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

    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_790_000_000 + seconds)
    }

    /// iOS's words for the time gone by, as the row asks for them.
    private func ago(_ date: Date, _ now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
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
