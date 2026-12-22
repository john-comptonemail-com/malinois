//
//  Item57WatchAlertsTests.swift
//  MalinoisTests
//
//  BACKLOG 57, resumed for 1.6 as alerts only (owner, 2026-10-12; ADR 0042). An Apple Watch app,
//  embedded in the iPhone app, registers for the existing cross-device alert pushes so a tamper
//  alert reaches the wrist even when the armed iPhone is the watch's own (an armed phone never
//  forwards its notifications to its watch). It reads no iCloud records: 1.5.1's enrollment
//  boundary (ADR 0039). These tests read the watch's own files from the source tree, as built.
//  Since 1.15 the checks of the project file and the entitlements (one version, the embedding,
//  the container, no CloudKit record call) are the release gate's static rules
//  (`tools/release/lib/static_rules.py`; BACKLOG item 265). Written before the watch target, red at that commit (against a
//  compile-only stub for the screen's wording).
//

import XCTest
@testable import Malinois

final class Item57WatchAlertsTests: XCTestCase {

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func text(_ relativePath: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let url = Self.root.appendingPathComponent(relativePath)
        return try XCTUnwrap(try? String(contentsOf: url, encoding: .utf8), "missing \(relativePath)", file: file, line: line)
    }

    private func count(_ needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }

    private typealias Checks = WatchAlertStatus.Checks

    /// Everything known good, the tamper subscription included.
    private static let ready = Checks(registration: .registered, account: .available, notifications: .allowed,
                                      subscriptions: .found)

    /// The watch screen says whether alerts will arrive, and why not. Ready needs the account's tamper
    /// subscription to be visible to the watch, not only its own sign-up (TestFlight 1.6 (59): the screen
    /// said ready and no alert arrived).
    func testTheWatchScreenSaysWhetherAlertsWillArrive() {
        func headline(_ change: (inout Checks) -> Void) -> String {
            var checks = Self.ready
            change(&checks)
            return WatchAlertStatus.describe(checks).headline
        }
        XCTAssertEqual(headline { _ in }, "Ready for alerts")
        XCTAssertEqual(headline { $0.subscriptions = .unknown }, "Checking…", "not ready before the subscription is seen")
        XCTAssertEqual(headline { $0.registration = .pending }, "Checking…")
        XCTAssertEqual(headline { $0.registration = .failed }, "Can't receive alerts")
        XCTAssertEqual(headline { $0.account = .unavailable }, "iCloud unavailable")
    }

    /// The ready headline's detail names the two routes an alert takes, the link to this watch's iPhone and iCloud, and
    /// promises no more than that (W24, BACKLOG 265's group 6, part 10). Red at its red commit: "the alert arrives here".
    func testTheReadyDetailNamesTheTwoRoutes() {
        XCTAssertEqual(WatchAlertStatus.describe(Self.ready).detail,
                       "When Malinois detects tampering on one of your devices, the alert can come here. Alerts from "
                       + "this watch's iPhone can come over the link between them; any device's can come through iCloud, "
                       + "sent when that device can reach iCloud and received when this watch has a connection, through "
                       + "its iPhone's internet or its own Wi-Fi or cellular. watchOS decides when it shows.")
    }

    /// With iCloud unavailable, the detail bounds iCloud to the other devices' alerts and names the link (W31, part
    /// 10). Red at its red commit: "Alerts come through iCloud."
    func testTheICloudUnavailableDetailNamesTheLink() {
        var checks = Self.ready
        checks.account = .unavailable
        XCTAssertEqual(WatchAlertStatus.describe(checks).detail,
                       "Alerts from your other devices come through iCloud; this watch's iPhone can also send its own "
                       + "over the link between them. Sign in to iCloud on the iPhone this watch is paired with.")
    }

    /// The watch asks for permission to show alerts itself: a one-iPhone owner's armed iPhone never
    /// receives an alert, so the iPhone app may never have asked. Off, the screen says so.
    func testTheWatchSaysWhenNotificationsAreOff() {
        var checks = Self.ready
        checks.notifications = .denied
        XCTAssertEqual(WatchAlertStatus.describe(checks).headline, "Notifications are off")
        XCTAssertEqual(WatchAlertStatus.describe(checks).detail, "Turn on notifications for Malinois in the Watch app on your iPhone.")
        checks.registration = .failed
        XCTAssertEqual(WatchAlertStatus.describe(checks).headline, "Can't receive alerts", "a failed registration comes first")
    }

    /// No tamper subscription for this account means no alert can come: Cross-device alerts are off
    /// (or the watch sees a different account or environment). A failed lookup says why.
    func testTheWatchSaysWhenThisAccountHasNoAlertSubscription() {
        var checks = Self.ready
        checks.subscriptions = .missing
        XCTAssertEqual(WatchAlertStatus.describe(checks).headline, "Alerts are off for this account")
        XCTAssertEqual(WatchAlertStatus.describe(checks).detail,
                       "Turn on Cross-device alerts in Malinois on your iPhone (Settings → iCloud).")
        checks.subscriptions = .unreadable("The network connection was lost.")
        XCTAssertEqual(WatchAlertStatus.describe(checks).headline, "Can't check alerts")
        XCTAssertTrue(WatchAlertStatus.describe(checks).detail.contains("The network connection was lost."))
    }

    /// Each check has its own line, so a stuck screen says what it is waiting for, and the last alert
    /// the watch app saw is shown.
    func testTheWatchScreenShowsEachCheckAndTheLastAlert() {
        let waiting = Checks(registration: .registered, account: .available, notifications: .unknown,
                             subscriptions: .found, link: .ready)
        XCTAssertEqual(WatchAlertStatus.describe(waiting).lines,
                       ["Sign-up: done", "iCloud: signed in", "Notifications: waiting for your answer",
                        "Alert subscription: found", "iPhone link: ready", "Last alert: none yet"])
        var starting = waiting
        starting.link = .starting
        XCTAssertTrue(WatchAlertStatus.describe(starting).lines.contains("iPhone link: starting"))
        starting.link = .unavailable
        XCTAssertTrue(WatchAlertStatus.describe(starting).lines.contains("iPhone link: unavailable"))
        var seen = Self.ready
        seen.lastAlert = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let last = WatchAlertStatus.describe(seen).lines.last ?? ""
        XCTAssertTrue(last.hasPrefix("Last alert: ") && last != "Last alert: none yet", last)
    }

    /// iCloud sent the watch no change made by its own iPhone (TestFlight 1.6 (59)), so the armed
    /// iPhone also sends its alerts straight to the watch (ADR 0043); since TestFlight 1.8 (74) iCloud
    /// does as well, and the watch pairs the two copies (ADR 0052). The watch activates its end of the
    /// link at launch, handles messages that wake it in the background, and shows each as a local
    /// alert (since 1.8 (73) through `WatchRelayInbox`, ADR 0051).
    func testTheWatchReceivesAlertsStraightFromItsIPhone() throws {
        let delegate = try text("MalinoisWatch/WatchAppDelegate.swift")
        XCTAssertTrue(delegate.contains("WCSession.default.activate()"))
        XCTAssertTrue(delegate.contains("WKWatchConnectivityRefreshBackgroundTask"))
        XCTAssertTrue(delegate.contains("didReceiveUserInfo"))
        XCTAssertTrue(delegate.contains("relayInbox.receive(message)"))
        XCTAssertTrue(try text("MalinoisWatch/WatchRelayInbox.swift").contains("UNNotificationRequest("))
        let project = try text("Malinois.xcodeproj/project.pbxproj")
        XCTAssertEqual(count("/* WatchAlertMessage.swift in Sources */", in: project), 6,
                       "the iPhone app, the watch app and its alert extension")
    }

    /// The watch looks for the iPhone app's own tamper subscription.
    func testTheWatchLooksForThePhonesTamperSubscription() {
        XCTAssertEqual(WatchAlertStatus.tamperSubscriptionID, CloudExfiltrator.makeTamperSubscription().subscriptionID)
    }

    /// When it opens, the watch signs up again, lists the account's subscriptions on the iCloud server
    /// (the September build that delivered alerts contacted the server; 1.6 (59) did not), and records
    /// each alert it sees.
    func testTheWatchListsSubscriptionsAndRecordsTheLastAlert() throws {
        let delegate = try text("MalinoisWatch/WatchAppDelegate.swift")
        XCTAssertTrue(delegate.contains("privateCloudDatabase.allSubscriptions()"))
        XCTAssertTrue(delegate.contains("func didReceiveRemoteNotification"))
        XCTAssertTrue(delegate.contains("lastAlertReceived"))
    }

    /// The watch requests the permission when it opens; an answer already given returns at once.
    func testTheWatchAsksForNotificationPermission() throws {
        let delegate = try text("MalinoisWatch/WatchAppDelegate.swift")
        XCTAssertTrue(delegate.contains("requestAuthorization(options: [.alert, .sound])"))
    }

    /// The watch's two iCloud status reads each end at their deadline (item 180's codex-5): a stalled read leaves the
    /// screen saying it could not check, not its last answer, and neither waits for it. An answer in time is the answer.
    func testTheWatchsCloudReadsEndAtTheirDeadline() async throws {
        let start = ContinuousClock.now
        let account = await WatchCloudCheck.account(within: 0.2) { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            return .available
        }
        XCTAssertEqual(account, .unknown)
        let subscriptions = await WatchCloudCheck.subscriptions(within: 0.2) { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            return .found
        }
        XCTAssertEqual(subscriptions, .unreadable(WatchCloudCheck.pastDeadline))
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(3), "neither waited for its stalled read")
        let inTime = await WatchCloudCheck.account(within: 2) { @MainActor in .available }
        XCTAssertEqual(inTime, .available)
        XCTAssertEqual(WatchAlertStatus.describe(.init(subscriptions: .unreadable(WatchCloudCheck.pastDeadline))).detail,
                       "iCloud didn't answer: The check took longer than 20 seconds. Open Malinois on the watch again later.")
    }

    /// The watch's app delegate reads both through the deadline (codex-5), by `WatchCloudCheck.run`, which skips the
    /// listing while the account needs attention, and reads iOS's answer and the listing's error through the rule
    /// `Item274AccountPauseTests` checks (1.16's feature 1).
    func testTheWatchReadsItsCloudStatusThroughTheDeadline() throws {
        let delegate = try text("MalinoisWatch/WatchAppDelegate.swift")
        XCTAssertTrue(delegate.contains("WatchCloudCheck.run(account:"))
        XCTAssertTrue(delegate.contains("WatchCloudCheck.account(fromStatus:"))
        XCTAssertTrue(delegate.contains("WatchCloudCheck.subscriptions(failedWith:"))
        // A thrown status error read through the rule (end-look finding -15), and only the newest check's answer shown
        // (the cut-back's end look, c6): the watch app has no test target of its own.
        XCTAssertTrue(delegate.contains("WatchCloudCheck.account(statusError: error)"))
        XCTAssertTrue(delegate.contains("guard generation == cloudRefreshGeneration else { return }"))
        // In this order (the cut-back's follow-up look, g5's M3): the count advances and is taken before the check
        // starts, and both writes follow the guard.
        let order = ["cloudRefreshGeneration += 1", "let generation = cloudRefreshGeneration", "WatchCloudCheck.run(account:",
                     "guard generation == cloudRefreshGeneration else { return }", "state.account = checked.account",
                     "state.subscriptions = checked.subscriptions"]
        let places = order.map { delegate.range(of: $0)?.lowerBound }
        XCTAssertFalse(places.contains(nil), "each step is there: \(zip(order, places).filter { $0.1 == nil }.map(\.0))")
        let found = places.compactMap { $0 }
        XCTAssertEqual(found, found.sorted(), "the count before the check, both writes after the guard")
    }
}
