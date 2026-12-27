//
//  Item278SettingsOverviewTests.swift
//  MalinoisTests
//
//  BACKLOG 278, step 5: Settings opens on an overview whose rows say what each page has, in three groups, and open it
//  (docs/design/1.17/settings/design.md; the overview approved by the owner, 2026-12-21: "Settings - looks good"). Done closes
//  Settings from any page; a page that closes changes and records nothing; a row warns until its page has been seen. The
//  last row, Rate Malinois, came with step 6 (`Item279RateRowTests`); the row Malinois Pro is gone (ADR 0128). Written
//  before the change, red at that commit.
//

import CloudKit
import SwiftUI
import UserNotifications
import XCTest
@testable import Malinois

@MainActor
final class Item278SettingsOverviewTests: XCTestCase {

    private static let pages = SettingsPage.allCases.filter { $0 != .overview }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278Overview")
    }

    override func tearDown() {
        NotificationPermission.statusForTesting = nil
        NotificationPermission.requestForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The rows in their order, under Monitoring, Device and Malinois, each with its value. Red: one long form.
    func testTheOverviewsRowsAndTheirValues() async throws {
        let phone = try await verifiedPhone { $0.gracePeriodSeconds = 15; $0.requireGuidedAccess = true }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.overview)
        let expected = ["Monitoring", row("Tripwires", "2 of 5 on"), row("Tripwire Response", "Silent alert"),
                        row("Arming delay", "15 sec"), row("Capture", "Camera off"), "Device",
                        row("Security", "Guided Access required"), row("iCloud", "Access verified"), "Malinois",
                        row("Help & feedback", ""), row("Rate Malinois", "")]
        let there = await Item265Rig.waitUntil(timeout: 5) { expected.allSatisfy(open.shown.contains) }
        XCTAssertTrue(there, "missing \(expected.filter { !open.shown.contains($0) }) of \(open.shown)")
        let tops = expected.map { open.frames[$0]?.minY ?? -1 }
        XCTAssertEqual(tops, tops.sorted(), "in this order from the top: \(zip(expected, tops).map { "\($0) \($1)" })")
        XCTAssertFalse(open.shown.contains(SettingsView.alertsCaption), "a page's sentences are on its page: \(open.shown)")
    }

    /// Each row opens its page, which shows itself and no other, with the row for the camera above it and Done on it; Back
    /// returns to the overview. Red: no row, every part on one form.
    func testEachRowOpensItsPageAndBackReturns() async throws {
        let phone = try await verifiedPhone()
        phone.camera.setRecordingActive(true)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.overview)
        for page in Self.pages {
            try await openSettingsPage(page, in: open)
            await settle()
            XCTAssertEqual(Self.pages.filter { open.shown.contains($0.mark) }, [page], "\(page) alone: \(open.shown)")
            XCTAssertTrue(open.shown.contains("REC: " + SettingsView.badgePlace), "\(page): the camera's row: \(open.shown)")
            XCTAssertNotNil(open.actions[page.doneAction], "\(page): Done")
            guard let back = open.actions[SettingsPage.backAction] else { return XCTFail("\(page): no way back") }
            back()
            let returned = await Item265Rig.waitUntil(timeout: 5) {
                open.shown.contains(SettingsPage.overview.mark) && !open.shown.contains(page.mark)
            }
            XCTAssertTrue(returned, "back from \(page): \(open.shown)")
        }
    }

    /// A setting changed on its page is on its row, and on every other row that depends on it, when the owner comes back;
    /// it is on the record once, when Settings closes, not when the page does. Red: no rows.
    func testARowFollowsItsPageAndAPageRecordsNothing() async throws {
        let phone = try await verifiedPhone { $0.enabledSensors = [.motion, .camera]; $0.captureMode = .clip3 }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.response)
        phone.settings.responseMode = .siren   // as its picker sets it
        guard let back = open.actions[SettingsPage.backAction] else { return XCTFail("no way back: \(open.shown)") }
        back()
        let followed = await Item265Rig.waitUntil(timeout: 5) {
            open.shown.contains(self.row("Tripwire Response", "Siren")) && open.shown.contains(self.row("Capture", "Front · photo"))
        }
        XCTAssertTrue(followed, "Siren takes photos, and Capture's row says so: \(open.shown)")
        func records() -> Int { phone.store.events.filter { $0.stateChange == "settingSet.responseMode.siren" }.count }
        XCTAssertEqual(records(), 0, "a page that closes records nothing")
        await settings.close()
        phone.engine.recordProtectionChanges()   // as Home does when its Settings sheet closes
        XCTAssertEqual(records(), 1, "once, at Settings' closing")
    }

    /// A change that fails after its page closed warns on the iCloud row until the page has been seen. Red: no row.
    func testTheICloudRowWarnsUntilItsPageHasBeenSeen() async throws {
        NotificationPermission.statusForTesting = { .authorized }
        NotificationPermission.requestForTesting = {}
        let phone = try await verifiedPhone { $0.notifyOtherDevices = false }
        let answer = Item265Gate()
        defer { answer.open() }
        phone.cloud.accountIdentityForTesting = {
            await answer.wait()
            throw CKError(.networkFailure)
        }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        // The page says that it is on screen before its rows are: a press of a switch not there yet would do nothing.
        let offered = await Item265Rig.waitUntil(timeout: 5) { open.actions[SettingsView.alertsSwitchAction] != nil }
        XCTAssertTrue(offered, "the switch: \(open.actions.keys.sorted())")
        open.actions[SettingsView.alertsSwitchAction]?()
        let underWay = await Item265Rig.waitUntil(timeout: 5) { answer.waiting }
        XCTAssertTrue(underWay, "the change is under way")
        open.actions[SettingsPage.backAction]?()
        let failed = row("iCloud", "Last change failed", warns: true)
        let away = await Item265Rig.waitUntil(timeout: 5) { !open.shown.contains(SettingsPage.iCloud.mark) }
        XCTAssertTrue(away, "back on the overview: \(open.shown)")
        XCTAssertFalse(open.shown.contains(failed), "nothing yet")
        answer.open()
        let warned = await Item265Rig.waitUntil(timeout: 5) { open.shown.contains(failed) }
        XCTAssertTrue(warned, "the row warns: \(open.shown)")

        try await openSettingsPage(.iCloud, in: open)
        let said = await Item265Rig.waitUntil(timeout: 5) { open.shown.contains(SettingsView.fixReport("Last change failed")) }
        XCTAssertTrue(said, "the page says it, at its top: \(open.shown)")
        open.actions[SettingsPage.backAction]?()
        let calm = await Item265Rig.waitUntil(timeout: 5) {
            open.shown.contains(self.row("iCloud", "Alerts off")) && !open.shown.contains(failed)
        }
        XCTAssertTrue(calm, "seen, the row says what else there is: \(open.shown)")
    }

    /// Done on a page closes Settings, opened from Home through its PIN, and Home then records what was changed, once.
    /// Red: a page has no Done.
    func testDoneOnAPageClosesSettingsAndHomeRecordsOnce() async throws {
        let pin = "4821"
        try XCTSkipUnless(KeychainService.setPIN(pin), "Keychain unavailable in this build")
        defer { KeychainService.wipeStalePINData() }
        let phone = try await verifiedPhone()
        phone.engine.cloudFetchForTesting = { _ in ([], true) }   // Home's pulls read nothing
        let home = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: HomeView()
            .environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.cloud)
            .environmentObject(phone.store).environmentObject(phone.entitlements).environmentObject(CameraController())
            .environment(\.onScreenRecorder, home))
        window.rootViewController = host
        window.isHidden = false
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        func press(_ label: String, file: StaticString = #filePath, line: UInt = #line) async {
            let up = await Item265Rig.waitUntil(timeout: 5) { home.actions[label] != nil }
            XCTAssertTrue(up, "no \"\(label)\" to press: \(home.actions.keys.sorted())", file: file, line: line)
            home.actions[label]?()
            try? await Task.sleep(for: .milliseconds(50))
        }
        await press(HomeView.settingsAction)
        for digit in pin.map(String.init) { await press("PIN key " + digit) }
        if home.actions["PIN key ✓"] != nil { await press("PIN key ✓") }
        try await openSettingsPage(.response, in: home)
        phone.settings.responseMode = .stealth   // as its picker sets it
        func records() -> Int { phone.store.events.filter { $0.stateChange == "settingSet.responseMode.stealth" }.count }
        await press(SettingsPage.response.doneAction)
        let recorded = await Item265Rig.waitUntil(timeout: 5) { records() == 1 }
        XCTAssertTrue(recorded, "on the record: \(phone.store.events.compactMap(\.stateChange))")
        await settle()
        XCTAssertEqual(records(), 1, "once")
        XCTAssertEqual(SettingsPage.allCases.filter { home.shown.contains($0.mark) }, [], "Settings has closed, page and all")
    }

    /// A tripwire switched off is on the record once Done has closed Settings, by Home's own call. A guard, as the one above:
    /// `testARowFollowsItsPageAndAPageRecordsNothing` records in Home's place, and would pass if Home no longer did
    /// (mythos-117-15). The delay, the alerts and the unlock have theirs beside their other tests.
    func testHomeRecordsATripwireSwitchedOff() async throws {
        let phone = try await verifiedPhone { $0.enabledSensors = [.motion, .audio] }
        phone.engine.recordProtectionChanges()   // as they were before this visit
        let kind = Event.protectionChangeKind(SensorType.audio.rawValue, on: false)
        func records() -> Int { phone.store.events.filter { $0.stateChange == kind }.count }
        let before = records()
        let home = try SettingsFromHome(phone)
        addTeardownBlock { @MainActor in await home.end() }
        try await home.open(.tripwires)
        phone.settings.enabledSensors.remove(.audio)   // as its switch does
        await settle()
        XCTAssertEqual(records(), before, "not while Settings is open")
        await home.done(on: .tripwires)
        let recorded = await Item265Rig.waitUntil(timeout: 5) { records() > before }
        XCTAssertTrue(recorded, "on the record: \(phone.store.events.compactMap(\.stateChange))")
        await settle()
        XCTAssertEqual(records(), before + 1, "once")
    }

    /// On a short screen, as a small phone's, the gaps between the groups give way and every row keeps its height, so the
    /// rows end higher. Red: no rows.
    func testOnAShortScreenTheGapsGiveWayNotTheRows() async throws {
        let phone = try await verifiedPhone()
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let last = row("Help & feedback", ""), first = row("Tripwire Response", "Silent alert")
        var ends: [CGFloat] = [], heights: [CGFloat] = []
        for height in [CGFloat(874), 660] {
            let open = try await settings.open(.overview, height: height)
            _ = await Item265Rig.waitUntil(timeout: 5) { open.shown.contains(last) }
            await settle()
            let frame = try XCTUnwrap(open.frames[last], "\(height): \(open.shown)")
            ends.append(frame.maxY)
            heights.append(try XCTUnwrap(open.frames[first], "\(height): \(open.shown)").height)
            await settings.close()
        }
        XCTAssertLessThan(ends[1], ends[0] - 10, "it ends higher")
        XCTAssertEqual(heights[1], heights[0], accuracy: 0.5, "a row keeps its height")
    }

    /// On the two narrowest widths, at the ordinary text size and at the largest ones, every row shows its name and its value
    /// whole: on one line each where the row has the room, and never broken inside a word. Red: a row took its name and value
    /// for one line where they did not fit, so "Guided Access required" stood on two, and larger names broke ("Trip-wires").
    /// The arming delay's row is left out: it is a menu's label, which iOS lays out apart, so where its words are is not told.
    func testEveryRowShowsItsNameAndItsValueWhole() async throws {
        let phone = try await verifiedPhone { $0.requireGuidedAccess = true; $0.enabledSensors = [.motion, .camera] }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let last = SettingsView.rowNameFrame("Rate Malinois")
        for width in [CGFloat(375), 390] {
            for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
                let open = try await settings.open(.overview, height: 4_000, width: width, textSize: size)
                _ = await Item265Rig.waitUntil(timeout: 5) { open.frames[last] != nil }
                await settle()
                let rows = open.shown.filter { $0.hasPrefix("Row: ") }.map { $0.dropFirst(5).components(separatedBy: ": ") }
                XCTAssertEqual(rows.count, 8, "\(width), \(size): \(open.shown)")
                for row in rows where row.count == 2 && row[0] != SettingsView.armingDelayName {
                    let whole = try XCTUnwrap(open.frames["Row: " + row.joined(separator: ": ")], "\(row)").width
                    for (text, key) in [(row[0], SettingsView.rowNameFrame(row[0])), (row[1], SettingsView.rowValueFrame(row[0]))]
                    where !text.isEmpty {
                        let frame = try XCTUnwrap(open.frames[key], "\(width), \(size): no \(key)")
                        expectInside(frame, width: width, "\(width), \(size): \"\(text)\"")
                        let drawn = text == row[0] ? size : sizeDrawn(text, in: frame)   // a value may be drawn smaller
                        let size = try XCTUnwrap(drawn, "\(width), \(size): \"\(text)\" is drawn at no size: \(frame)")
                        let line = drawnSize(text, size)
                        if line.width <= whole {
                            XCTAssertLessThan(frame.height, line.height * 1.5, "\(width), \(size): \"\(text)\" is not on one line")
                        }
                        let word = text.split { " -".contains($0) }.map { drawnSize(String($0), size).width }.max() ?? 0
                        XCTAssertGreaterThanOrEqual(frame.width + 1, word, "\(width), \(size): \"\(text)\" breaks inside a word")
                    }
                }
                await settings.close()
            }
        }
    }

    /// At the largest text, on the narrowest widths, no word of a warning is broken, its triangle beside it: the longest is
    /// "Notifications". 320 points is the small iPhone with Display Zoom at Larger Text. A value is drawn no larger than its longest
    /// word has room for, and still larger than at the ordinary size, and it stays inside its row. Red: it was drawn at the largest
    /// size whatever the room, its triangle over the row's edge and the arrow pushed aside. A guard for "iCloud off or signed out", the
    /// longest of the iCloud row's warnings (the developer's words, 2026-12-23).
    func testNoWarningsWordIsBrokenAtTheLargestText() async throws {
        let phone = try await verifiedPhone { $0.requireGuidedAccess = true; $0.enabledSensors = [.motion, .vision, .camera] }
        phone.camera.videoPermission = .denied
        phone.engine.devicePasscodeMissingForTesting = true
        let at = Date().addingTimeInterval(-60)
        phone.store.add(Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced, sourceDevice: "iPad mini"))
        phone.engine.setNotificationFactsForTesting(.init(authDenied: true))
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        for (account, iCloud) in [(CloudExfiltrator.AccountState.available, "Notifications off"), (.noAccount, "iCloud off or signed out")] {
            phone.cloud.accountStatusForTesting = account
            await phone.cloud.refreshAccountState()
            for width in [CGFloat(320), 375, 390] {
                let open = try await settings.open(.overview, height: 4_000, width: width, textSize: .accessibility5)
                let expected = [("Tripwires", "Vision won't monitor"), ("Capture", "Camera access needed"),
                                ("Security", "No iPhone passcode"), ("iCloud", iCloud)]
                let there = await Item265Rig.waitUntil(timeout: 5) {
                    expected.allSatisfy { open.shown.contains(self.row($0.0, $0.1, warns: true)) }
                }
                XCTAssertTrue(there, "\(width): \(open.shown)")
                await settle()
                for (name, words) in expected {
                    let frame = try XCTUnwrap(open.frames[SettingsView.rowValueFrame(name)], "\(width): \(name)")
                    expectInside(frame, width: width, "\(width): \"\(words)\"")
                    let size = try XCTUnwrap(sizeDrawn(words, in: frame), "\(width): \"\(words)\" is drawn at no size: \(frame)")
                    let longest = words.split(separator: " ").map { drawnSize(String($0), size).width }.max() ?? 0
                    XCTAssertGreaterThanOrEqual(frame.width + 1, longest, "\(width): \"\(words)\" breaks inside a word at \(size)")
                    XCTAssertGreaterThan(size, .large, "\(width): \"\(words)\" is still large")
                }
                await settings.close()
            }
        }
    }

    // MARK: - Helpers

    /// `frame` is inside the rows of a Settings `width` wide, which stands in the middle of the window: a list keeps 16 points beside its
    /// rows and 16 in them.
    private func expectInside(_ frame: CGRect, width: CGFloat, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let edge = (402 - width) / 2 + 32
        XCTAssertGreaterThanOrEqual(frame.minX, edge - 1, "\(what) goes over its row's edge: \(frame)", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxX, 402 - edge + 1, "\(what) goes over its row's edge: \(frame)", file: file, line: line)
    }

    /// The largest text size at which `text`, wrapped at `frame`'s width, takes `frame`'s size: the one it is drawn at.
    private func sizeDrawn(_ text: String, in frame: CGRect) -> DynamicTypeSize? {
        DynamicTypeSize.allCases.last { size in
            let drawn = UIHostingController(rootView: Text(text).dynamicTypeSize(size))
                .sizeThatFits(in: CGSize(width: frame.width + 0.5, height: 10_000))
            return abs(drawn.width - frame.width) <= 1 && abs(drawn.height - frame.height) <= 1
        }
    }

    /// `text` on one line at `size`.
    private func drawnSize(_ text: String, _ size: DynamicTypeSize) -> CGSize {
        UIHostingController(rootView: Text(text).dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(300)) }

    private func row(_ name: String, _ words: String, warns: Bool = false) -> String {
        SettingsView.rowReport(name, .init(words: words, warns: warns))
    }

    /// The group's phone, on Pro and verified for its account, Settings reading its verification.
    private func verifiedPhone(_ configure: (AppSettings) -> Void = { _ in }) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone(configure: configure)
        CloudEnrollment.sharedForTesting = phone.enrollment
        await phone.cloud.refreshAccountState()
        _ = await phone.cloud.acquireCloudLease()
        await Item265Rig.launchReadIsOver(phone)
        XCTAssertTrue(phone.enrollment.verified, "a control")
        phone.engine.setNotificationFactsForTesting(.init())
        return phone
    }
}
