//
//  Item290SwitchDefaultTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the response page's step 6 (docs/design/1.17/response-table.md, "The switch"; ADR 0126): "Alarm on suspected attack" starts off on a
//  new install, and a phone that has Malinois already keeps its setting, also one that never had a setting stored. Asked once, as the settings
//  are first read: the stored switch; else the protection settings the log last recorded; else whether the phone has ever armed.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290SwitchDefaultTests: XCTestCase {
    nonisolated private static let settingsKey = "com.malinois.settings", baselineKey = "com.malinois.protection.recorded"
    nonisolated private static let armedOnceKey = "com.malinois.onboarding.hasArmedOnce"
    private static let damaged = Data("not settings".utf8)

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Switch")
        AppSettings.canaryURLOverrideForTesting = FileManager.default.temporaryDirectory.appendingPathComponent("switch-canary-\(UUID().uuidString)")
        forget()
    }

    override func tearDown() {
        forget()
        AppSettings.canaryURLOverrideForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// As a phone that has never had Malinois.
    nonisolated private func forget() {
        let defaults = UserDefaults.standard
        [Self.settingsKey, Self.baselineKey, Self.armedOnceKey, AppSettings.resetPendingKey, AppSettings.backupOffByResetKey].forEach(defaults.removeObject)
        defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(Self.settingsKey + ".corrupt-") }.forEach(defaults.removeObject)
        try? FileManager.default.removeItem(at: AppSettings.canaryURL)   // which says that settings were stored
    }

    // MARK: - What the phone has

    private struct Phone {
        let what: String, settings: Data?, baseline: Bool?, hasArmed: Bool, isOn: Bool
        init(_ what: String, _ settings: Data?, _ baseline: Bool?, _ hasArmed: Bool, _ isOn: Bool) {
            (self.what, self.settings, self.baseline, self.hasArmed, self.isOn) = (what, settings, baseline, hasArmed, isOn)
        }
    }

    /// Settings as 1.16 stores them, the switch as given; nil leaves it out, as a version before it did. `broken` makes one other field unreadable.
    private func stored(_ alarm: Bool?, broken: Bool = false) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings(alarm: alarm ?? true))) as? [String: Any])
        if alarm == nil { object["jammingResponse"] = nil }
        if broken { object["gracePeriodSeconds"] = "soon" }
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func store(_ settings: Data?, baseline: Bool? = nil, hasArmed: Bool = false) throws {
        forget()
        if let settings { UserDefaults.standard.set(settings, forKey: Self.settingsKey) }
        if let baseline { UserDefaults.standard.set(try JSONEncoder().encode(ProtectionSettings(AppSettings(alarm: baseline))), forKey: Self.baselineKey) }
        UserDefaults.standard.set(hasArmed, forKey: Self.armedOnceKey)
    }

    /// One start of Malinois on what is stored now.
    private func start() -> Item290ArmedPhone { Item290ArmedRig.phone(settings: AppSettings.load()) }

    private func switched(_ phone: Item290ArmedPhone) -> [String] {
        phone.store.events.compactMap(\.stateChange).filter { $0.contains("jammingResponse") }
    }

    // MARK: - The rule

    /// Nothing at all: a new install, off. It stays off at the second start, and nothing says that anybody switched it. Red: on.
    func testANewInstallStartsWithItOff() throws {
        try store(nil)
        let first = start()
        XCTAssertFalse(first.settings.jammingResponse, "a new install")
        first.engine.recordProtectionChanges()
        let second = start()
        XCTAssertFalse(second.settings.jammingResponse, "its second start")
        second.engine.recordProtectionChanges()
        XCTAssertEqual(switched(first) + switched(second), [], "nobody switched it")
    }

    /// Every phone that has had Malinois, line by line: as it was. The two with nothing stored and nothing recorded are told by whether they ever armed. Red: the
    /// damaged settings, which came back on whatever they had been, and the new installs among the rest.
    func testAPhoneThatHadItKeepsIt() throws {
        let cases: [Phone] = [
            Phone("stored on", try stored(true), nil, true, true),
            Phone("stored off", try stored(false), nil, true, false),
            Phone("stored off, recorded on: changed in Settings and not yet recorded", try stored(false), true, true, false),
            Phone("stored by a version before the switch", try stored(nil), nil, true, true),
            Phone("damaged, the switch still read as off", try stored(false, broken: true), true, true, false),
            Phone("damaged, the switch still read as on", try stored(true, broken: true), false, true, true),
            Phone("damaged beyond reading, recorded on", Self.damaged, true, true, true),
            Phone("damaged beyond reading, recorded off", Self.damaged, false, true, false),
            Phone("damaged beyond reading, nothing recorded, armed before", Self.damaged, nil, true, true),
            Phone("damaged beyond reading and nothing else", Self.damaged, nil, false, false),
            Phone("never stored, recorded on", nil, true, true, true),
            Phone("never stored, recorded off", nil, false, true, false),
            Phone("never stored, nothing recorded, armed before", nil, nil, true, true)
        ]
        for one in cases {
            try store(one.settings, baseline: one.baseline, hasArmed: one.hasArmed)
            XCTAssertEqual(AppSettings.load().jammingResponse, one.isOn, one.what)
        }
    }

    /// A phone on 1.16 on which Settings was never opened, updated: on at the first start and the second, and an arm after each writes no "switched off". A guard, for the
    /// one phone that would otherwise lose its siren without a word.
    func testAnUpdateOfAPhoneWhoseSettingsWereNeverOpened() throws {
        try store(nil, baseline: true, hasArmed: true)
        for number in 1...2 {
            let phone = start()
            XCTAssertTrue(phone.settings.jammingResponse, "start \(number)")
            phone.settings.gracePeriodSeconds = 0
            phone.settings.requireGuidedAccess = false
            Item290ArmedRig.arm(phone)
            XCTAssertEqual(switched(phone), [], "start \(number)")
            phone.engine.disarm()
        }
    }

    /// The same phone, first started by iOS before its first unlock: the switch is decided at the unlock, not before. Until then the recorded settings can't be
    /// read either. A guard.
    func testAtTheUnlock() async throws {
        for (baseline, isOn) in [(true, true), (nil, false)] as [(Bool?, Bool)] {
            try store(nil, baseline: baseline)
            AppSettings.writeCanary()
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: AppSettings.canaryURL.path)
            let recorded = UserDefaults.standard.data(forKey: Self.baselineKey)
            UserDefaults.standard.removeObject(forKey: Self.baselineKey)
            let settings = AppSettings.load()
            settings.useProtectedDataAnswerForTesting { false }
            XCTAssertTrue(settings.awaitingUnlock, "sealed - a control")
            if let recorded { UserDefaults.standard.set(recorded, forKey: Self.baselineKey) }
            Item265SealedStore.unseal(settings)
            let isLoaded = await Item265Rig.waitUntil(timeout: 3) { !settings.awaitingUnlock }
            XCTAssertTrue(isLoaded, "loaded at the unlock - a control")
            XCTAssertEqual(settings.jammingResponse, isOn, "recorded: \(String(describing: baseline))")
        }
    }

    // MARK: - The arming list

    /// With the switch off the list says nothing of it: the ordinary case has "Nothing to fix.". Red: an orange line at every arm.
    func testTheArmingListSaysNothingOfASwitchThatIsOff() async throws {
        for mode in ResponseMode.allCases {
            let phone = try await Item265Rig.phone { $0.responseMode = mode; $0.jammingResponse = false }
            let lines = ArmCheck.lines(phone.engine.armCheckInput).map(\.text)
            XCTAssertFalse(lines.contains { $0.contains("Alarm on suspected attack") }, "\(mode): \(lines)")
        }
    }
}
