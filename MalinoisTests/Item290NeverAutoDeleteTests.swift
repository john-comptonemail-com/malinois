//
//  Item290NeverAutoDeleteTests.swift
//  MalinoisTests
//
//  The storage of photos and clips in iCloud has one choice that deletes nothing by itself, "Never auto-delete", where there were two, "Keep forever" and "Manual only"
//  (ADR 0136, decision 4). An iPhone on which "Manual only" was chosen shows the new name, and no entry says that anybody changed a setting. Written before the
//  change, red at that commit.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290NeverAutoDeleteTests: XCTestCase {

    private typealias Rig = Item265Rig
    private static let never = "Never auto-delete", name = "iCloud Photo & Video Storage"
    private static let menu = [never] + ["1 month", "3 months", "6 months", "12 months"].map { "Auto-delete after " + $0 }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290NeverAutoDelete")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The menu has the five choices, whatever is saved, and the caption the approved words. Red: "Keep forever", and "Manual only" for whoever has it.
    func testTheMenuHasOneChoiceThatDeletesNothing() async throws {
        for saved in CloudRetention.allCases {
            let phone = try await Rig.phone { $0.cloudRetention = saved }
            let settings = try SettingsVisits(phone)
            let open = try await settings.open()
            let there = await Rig.waitUntil(timeout: 5) { open.actions[Self.name + ": " + Self.never] != nil }
            XCTAssertTrue(there, "\(saved): \(open.actions.keys.sorted())")
            XCTAssertEqual(Set(open.actions.keys.filter { $0.hasPrefix(Self.name + ": ") }), Set(Self.menu.map { Self.name + ": " + $0 }), "\(saved)")
            let shown = saved == .manual || saved == .forever ? Self.never : saved.displayName
            XCTAssertTrue(open.shown.contains(Self.name + ": " + shown), "\(saved): \(open.shown)")
            XCTAssertTrue(open.shown.contains("With a period chosen, Malinois deletes full-size photos and clips from iCloud once they are older. This covers all your "
                + "devices, and the shortest period wins. Events and their small pictures always stay, and nothing from events of the last 30 days is deleted."), "\(open.shown)")
            settings.end()
        }
    }

    /// With "Manual only" saved by an earlier version, opening Settings changes nothing, and choosing in the menu what it shows already leaves no entry, as Settings closes
    /// or at the next arm. Red: no such choice, and an entry that the setting was changed.
    func testManualOnlyBecomesTheNewNameWithoutAnEntry() async throws {
        let phone = try await Rig.phone { $0.cloudRetention = .manual }
        phone.engine.recordProtectionChanges()   // what an earlier version left as last recorded
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        _ = try await settings.open()
        await leave(settings, phone)
        XCTAssertEqual(phone.settings.cloudRetention, .manual, "looking changes nothing")
        let open = try await settings.open()
        let there = await Rig.waitUntil(timeout: 5) { open.actions[Self.name + ": " + Self.never] != nil }
        XCTAssertTrue(there, "\(open.actions.keys.sorted())")
        open.actions[Self.name + ": " + Self.never]?()
        await leave(settings, phone)
        XCTAssertEqual(changes(phone), [])
    }

    /// iOS's own menu marks what is set and sets what is chosen in it, a period and back. A guard: the other tests choose through what the row tells them.
    func testWhatIsChosenInTheMenuItselfIsSet() async throws {
        let phone = try await Rig.phone { $0.cloudRetention = .manual }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        _ = try await settings.open()
        func choices() -> [UIAction] {
            func actions(_ menu: UIMenu) -> [UIAction] { menu.children.flatMap { ($0 as? UIAction).map { [$0] } ?? ($0 as? UIMenu).map(actions) ?? [] } }
            return settings.menuButton?.menu.map(actions) ?? []
        }
        for (marked, choice, saved) in [(Self.never, "Auto-delete after 3 months", CloudRetention.months3), ("Auto-delete after 3 months", Self.never, .forever)] {
            _ = await Rig.waitUntil(timeout: 5) { settings.menuButton != nil }
            settings.menuButton?.performPrimaryAction()
            let open = await Rig.waitUntil(timeout: 5) { choices().map(\.title) == Self.menu }
            XCTAssertTrue(open, "the menu: \(choices().map(\.title))")
            XCTAssertEqual(choices().filter { $0.state == .on }.map(\.title), [marked])
            try XCTUnwrap(choices().first { $0.title == choice }).performWithSender(nil, target: nil)
            let set = await Rig.waitUntil(timeout: 5) { phone.settings.cloudRetention == saved }
            XCTAssertTrue(set, "\(choice): \(phone.settings.cloudRetention)")
            settings.menuButton?.contextMenuInteraction?.dismissMenu()
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Every pair of what was recorded last and what is set now: an entry where the setting does something else, and none between the two names, whichever of them a
    /// device's backup or a reset brought. Red: an entry for the two names.
    func testAnEntryOnlyWhereTheSettingDoesSomethingElse() {
        for before in CloudRetention.allCases { for after in CloudRetention.allCases {
            let old = AppSettings(), new = AppSettings()
            (old.cloudRetention, new.cloudRetention) = (before, after)
            let expected = before.autoMonths == after.autoMonths ? [] : ["settingSet.cloudRetention." + (after == .manual ? "forever" : after.rawValue)]
            XCTAssertEqual(ProtectionSettings.changeKinds(from: ProtectionSettings(old), to: ProtectionSettings(new)), expected, "\(before) to \(after)")
        } }
    }

    /// A period chosen in the menu, and back: an entry each, in the new words. Red: the old name.
    func testAPeriodAndBackAreAnEntryEach() async throws {
        let phone = try await Rig.phone { $0.cloudRetention = .manual }
        phone.engine.recordProtectionChanges()
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        for choice in ["Auto-delete after 3 months", Self.never] {
            let open = try await settings.open()
            let there = await Rig.waitUntil(timeout: 5) { open.actions[Self.name + ": " + choice] != nil }
            XCTAssertTrue(there, "\(choice): \(open.actions.keys.sorted())")
            open.actions[Self.name + ": " + choice]?()
            await leave(settings, phone)
        }
        XCTAssertEqual(changes(phone).reversed(), ["settingSet.cloudRetention.months3", "settingSet.cloudRetention.forever"])
        XCTAssertEqual(phone.store.events.first?.sensorSummary, "iCloud photo and video storage set to Never auto-delete in Settings")
    }

    /// Old entries can be read: the one that names "Keep forever" has the choice's name of today, and "Manual only", which is gone, its own. Red: the old name.
    func testOldEntriesOfBothCanBeRead() {
        for (kind, words) in [("forever", Self.never), ("manual", "Manual only")] {
            let old = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], stateChange: "settingSet.cloudRetention." + kind)
            XCTAssertEqual(old.sensorSummary, "iCloud photo and video storage set to \(words) in Settings")
        }
    }

    /// Settings closes, and Home, or the next arm, puts on the record what changed in it.
    private func leave(_ settings: SettingsVisits, _ phone: Item265Phone) async {
        await settings.close()
        phone.engine.recordProtectionChanges()
    }

    /// The entries on a changed setting, the newest first.
    private func changes(_ phone: Item265Phone) -> [String] {
        phone.store.events.compactMap(\.stateChange).filter { $0.hasPrefix("setting") }
    }
}
