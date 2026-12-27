//
//  Item278ArmingDelayTests.swift
//  MalinoisTests
//
//  BACKLOG 278, step 5: the arming delay is a row that opens a menu in place (docs/design/1.17/settings/design.md, "Arming: no
//  page of its own"; the row and its nine values RULED by the owner, 2026-12-21: "Both look right"). Before, a line with –
//  and + under Arming, where one stray tap changed it. A saved value that is not among the nine stays, is shown and is used
//  until another is chosen: an update changes nothing by itself. Written before the change, red at that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item278ArmingDelayTests: XCTestCase {

    private static let nine = [5, 10, 15, 20, 30, 45, 60, 90, 120]

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278Delay")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The nine, and a saved value that is not among them in its place. Red: none offered.
    func testTheMenuOffersNineValuesAndASavedOneInItsPlace() {
        XCTAssertEqual(SettingsView.armingDelays(saved: 15), Self.nine)
        XCTAssertEqual(SettingsView.armingDelays(saved: 25), [5, 10, 15, 20, 25, 30, 45, 60, 90, 120])
        XCTAssertEqual(SettingsView.armingDelays(saved: 0), [0] + Self.nine)
        XCTAssertEqual(SettingsView.armingDelaySpoken(25), "25 seconds", "VoiceOver's, for \"25 sec\"")
    }

    /// A saved 25 is shown and offered; opening and closing Settings leaves it, and nothing is on the record. Choosing 30
    /// shows it, takes 25 off the menu, and is on the record once, when Settings closes. Red: no menu.
    func testASavedValueIsKeptUntilAnotherIsChosen() async throws {
        let phone = try await Item265Rig.phone()
        phone.settings.gracePeriodSeconds = 25
        phone.engine.recordProtectionChanges()   // as it was saved, before this visit
        let before = delayRecords(phone).count
        let settings = try SettingsVisits(phone)
        defer { settings.end() }

        var open = try await settings.open(.overview)
        let shown = await Item265Rig.waitUntil(timeout: 5) { open.shown.contains("25 sec") }
        XCTAssertTrue(shown, "\(open.shown)")
        XCTAssertEqual(offered(open), SettingsView.armingDelays(saved: 25).map { "\($0) sec" })
        await settings.close()
        phone.engine.recordProtectionChanges()   // as Home does when its Settings sheet closes
        XCTAssertEqual(phone.settings.gracePeriodSeconds, 25, "kept")
        XCTAssertEqual(delayRecords(phone).count, before, "and nothing on the record")

        open = try await settings.open(.overview)
        let choice = await Item265Rig.waitUntil(timeout: 5) { open.actions["Arming delay: 30 sec"] != nil }
        XCTAssertTrue(choice, "\(open.actions.keys.sorted())")
        open.actions["Arming delay: 30 sec"]?()
        let changed = await Item265Rig.waitUntil(timeout: 5) {
            open.shown.contains("30 sec") && !open.shown.contains("25 sec") && self.offered(open) == Self.nine.map { "\($0) sec" }
        }
        XCTAssertTrue(changed, "\(open.shown), offered \(offered(open))")
        XCTAssertEqual(phone.settings.gracePeriodSeconds, 30)
        XCTAssertEqual(delayRecords(phone).count, before, "not while Settings is open")
        await settings.close()
        phone.engine.recordProtectionChanges()
        XCTAssertEqual(delayRecords(phone).count, before + 1, "once, at its closing")
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == "settingSet.gracePeriod.30" }.count, 1)
    }

    /// A delay chosen in Settings is on the record once Done has closed it, by Home's own call. A guard: the test above records
    /// in Home's place, and would pass if Home no longer did (mythos-117-15).
    func testHomeRecordsTheDelay() async throws {
        let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 15 }
        phone.engine.recordProtectionChanges()   // as it was before this visit
        let before = delayRecords(phone).count
        let home = try SettingsFromHome(phone)
        addTeardownBlock { @MainActor in await home.end() }
        try await home.open(.overview)
        await home.press("Arming delay: 30 sec")
        let chosen = await Item265Rig.waitUntil(timeout: 5) { phone.settings.gracePeriodSeconds == 30 }
        XCTAssertTrue(chosen, "\(phone.settings.gracePeriodSeconds)")
        XCTAssertEqual(delayRecords(phone).count, before, "not while Settings is open")
        await home.done(on: .overview)
        let recorded = await Item265Rig.waitUntil(timeout: 5) { self.delayRecords(phone).count > before }
        XCTAssertTrue(recorded, "on the record: \(phone.store.events.compactMap(\.stateChange))")
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(delayRecords(phone).count, before + 1, "once")
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == "settingSet.gracePeriod.30" }.count, 1)
    }

    /// The menu, opened as a tap opens it, says what the delay is for, whole, with its nine values (F1). Red: its heading was
    /// not drawn at all.
    func testTheOpenMenuSaysWhatTheDelayIsFor() async throws {
        let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 15 }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        _ = try await settings.open(.overview, height: 874)
        let drawn = await Item265Rig.waitUntil(timeout: 5) { settings.menuButton != nil }
        XCTAssertTrue(drawn, "the delay's row")
        let button = try XCTUnwrap(settings.menuButton)
        button.performPrimaryAction()
        defer { button.contextMenuInteraction?.dismissMenu() }
        let values = Self.nine.map { "\($0) sec" }
        let opened = await Item265Rig.waitUntil(timeout: 5) { Set(values).isSubset(of: settings.labels.compactMap(\.text)) }
        XCTAssertTrue(opened, "a control, the menu is open: \(settings.labels.compactMap(\.text))")
        try? await Task.sleep(for: .milliseconds(500))
        let heading = try XCTUnwrap(settings.labels.first { $0.text == SettingsView.armingDelayCaption },
                                    "its heading: \(settings.labels.compactMap(\.text))")
        let needed = heading.sizeThatFits(CGSize(width: heading.bounds.width, height: .greatestFiniteMagnitude)).height
        XCTAssertGreaterThanOrEqual(heading.bounds.height + 1, needed, "not cut short")
    }

    /// iOS's own menu marks the delay in use and no other; its "45 sec" sets 45, which is marked when the menu opens again. A
    /// guard: the tests above choose through what the row tells them, not through the menu, which iOS makes as it opens.
    func testAValueChosenInTheMenuItselfIsTheDelay() async throws {
        let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 15 }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        _ = try await settings.open(.overview, height: 874)
        func values() -> [UIAction] { settings.menuButton?.menu.map(Self.actions) ?? [] }
        func marked() -> [String] { values().filter { $0.state == .on }.map(\.title) }
        func isOpen() -> Bool { settings.labels.contains { $0.text == "120 sec" } }
        func openMenu() async {
            _ = await Item265Rig.waitUntil(timeout: 5) { settings.menuButton != nil }
            settings.menuButton?.performPrimaryAction()
            let opened = await Item265Rig.waitUntil(timeout: 5, isOpen)
            XCTAssertTrue(opened, "the menu: \(settings.labels.compactMap(\.text))")
        }
        await openMenu()
        XCTAssertEqual(values().map(\.title), Self.nine.map { "\($0) sec" })
        XCTAssertEqual(marked(), ["15 sec"])
        try XCTUnwrap(values().first { $0.title == "45 sec" }).performWithSender(nil, target: nil)
        let saved = await Item265Rig.waitUntil(timeout: 5) { phone.settings.gracePeriodSeconds == 45 }
        XCTAssertTrue(saved, "\(phone.settings.gracePeriodSeconds)")
        settings.menuButton?.contextMenuInteraction?.dismissMenu()
        let closed = await Item265Rig.waitUntil(timeout: 5) { !isOpen() }
        XCTAssertTrue(closed, "closed")
        await openMenu()
        XCTAssertEqual(marked(), ["45 sec"])
        settings.menuButton?.contextMenuInteraction?.dismissMenu()
    }

    /// Every action of `menu`, its groups' included.
    private static func actions(_ menu: UIMenu) -> [UIAction] {
        menu.children.flatMap { ($0 as? UIAction).map { [$0] } ?? ($0 as? UIMenu).map(actions) ?? [] }
    }

    /// The values the menu offers, in their order.
    private func offered(_ recorder: OnScreenRecorder) -> [String] {
        let name = "Arming delay: "
        return recorder.actions.keys.filter { $0.hasPrefix(name) }.map { String($0.dropFirst(name.count)) }
            .sorted { (Int($0.prefix { $0.isNumber }) ?? 0) < (Int($1.prefix { $0.isNumber }) ?? 0) }
    }

    private func delayRecords(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.stateChange?.hasPrefix("settingSet.gracePeriod.") == true }
    }
}
