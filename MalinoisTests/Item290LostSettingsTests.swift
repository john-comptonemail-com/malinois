//
//  Item290LostSettingsTests.swift
//  MalinoisTests
//
//  Settings that iOS has lost (ADR 0141). Malinois had stored settings, and iOS answers that there are none. Until 1.18 that was taken for a new
//  install: Sound and Vision off, iCloud backup on, and no word of it. Now the small file that tells a locked iPhone from a new install says also
//  that settings were stored here. Malinois asks iOS once more on the screen; if there are still none, the log, Home and the arming list say it,
//  backup is off, and nothing is stored over what iOS may still have. Here the settings by themselves; what becomes of an armed session is in
//  Item290LostWhileArmedTests.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290LostSettingsTests: XCTestCase {
    nonisolated private static let settingsKey = "com.malinois.settings", armedOnceKey = "com.malinois.onboarding.hasArmedOnce"
    nonisolated private static let lossKey = "com.malinois.settings.lossNoted"
    nonisolated private static let resetKind = "settingsReset"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Lost")
        AppSettings.canaryURLOverrideForTesting = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem290LostCanary-" + UUID().uuidString, isDirectory: true).appendingPathComponent("canary")
        iOSLosesEverything()
    }

    override func tearDown() {
        iOSLosesEverything()
        try? FileManager.default.removeItem(at: AppSettings.canaryURL.deletingLastPathComponent())
        AppSettings.canaryURLOverrideForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The one file in which iOS keeps every setting of Malinois's is gone. Malinois's own files stay.
    nonisolated private func iOSLosesEverything() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("com.malinois.") { defaults.removeObject(forKey: key) }
    }

    /// The owner's settings, away from the standard ones, stored as Malinois stores them.
    @discardableResult
    private func storeTheOwners() throws -> Data {
        let owner = AppSettings()
        owner.enabledSensors = [.motion, .audio, .vision, .touch]
        owner.gracePeriodSeconds = 42
        owner.cloudBackup = true
        owner.jammingResponse = true
        let data = try JSONEncoder().encode(owner)
        UserDefaults.standard.set(data, forKey: Self.settingsKey)
        return data
    }

    private var stored: Data? { UserDefaults.standard.data(forKey: Self.settingsKey) }

    /// One start of Malinois: on the screen, or by a push alone.
    private func start(onScreen: Bool = true) -> Item290ArmedPhone {
        let settings = AppSettings.load()
        settings.useOnScreenAnswerForTesting { onScreen }
        let phone = Item290ArmedRig.phone(settings: settings)
        NotificationCenter.default.post(name: onScreen ? UIApplication.didBecomeActiveNotification : UIApplication.protectedDataDidBecomeAvailableNotification,
                                        object: nil)
        if onScreen { XCTAssertTrue(Item290ArmedRig.pump(until: { !settings.awaitingUnlock }, timeout: 3), "on the screen it is decided") }
        else { Item290ArmedRig.pump(until: { false }, timeout: 0.3) }
        return phone
    }

    /// A phone whose settings one start has read, and iOS has none of them any more.
    private func lose() throws {
        try storeTheOwners()
        XCTAssertFalse(AppSettings.load().awaitingUnlock, "read - a control")
        iOSLosesEverything()
    }

    private func entries(_ phone: Item290ArmedPhone) -> Int { phone.store.events.filter { $0.stateChange == Self.resetKind }.count }

    /// The entries that say somebody switched something in Settings.
    private func changes(_ phone: Item290ArmedPhone) -> [String] { phone.store.events.compactMap(\.stateChange).filter { $0.hasPrefix("settingO") } }

    // MARK: - The rule

    /// Only a readable file that says "stored" makes an empty answer a loss.
    func testTheRuleTellsLostFromNew() {
        let data = Data("{}".utf8)
        let cases: [(AppSettings.CanaryState, Bool, Data?, AppSettings.StoreReading)] = [
            (.missing, false, nil, .fresh), (.missing, true, nil, .fresh), (.readable, false, nil, .fresh), (.readable, true, nil, .lost),
            (.readable, true, data, .stored(data)), (.readable, false, data, .stored(data)), (.missing, false, data, .stored(data)),
            (.unreadable, true, nil, .sealed), (.unreadable, false, nil, .sealed), (.unreadable, true, data, .sealed),
        ]
        for (canary, wereStored, stored, expected) in cases {
            XCTAssertEqual(AppSettings.storeReading(canary: canary, settingsWereStored: wereStored, stored: stored), expected, "\(canary), \(wereStored)")
        }
    }

    // MARK: - A loss

    /// It is said once in the log, on Home and in the arming list, iCloud backup is off, and the tripwires are the standard ones. Red: taken for a new
    /// install, backup on and not a word.
    func testLostSettingsAreSaidAndBackupIsOff() throws {
        try lose()
        let phone = start()
        XCTAssertEqual(entries(phone), 1, "the Event Log")
        XCTAssertTrue(AppSettings.loadWasReset, "Home and the arming list")
        XCTAssertFalse(phone.settings.cloudBackup)
        XCTAssertTrue(AppSettings.backupOffByReset, "Home says that nobody switched it off")
        XCTAssertFalse(phone.settings.jammingResponse, "as on a new install")
        XCTAssertEqual(phone.settings.enabledSensors, AppSettings().enabledSensors)
        XCTAssertFalse(phone.store.events.contains { ($0.stateChange ?? "").hasPrefix("settingO") }, "nobody changed a setting in Settings")
    }

    /// Home and the first arming screen's list say it, both read off the screen, until Settings closes (a guard).
    func testHomeAndTheArmingListSayItUntilSettingsCloses() throws {
        try lose()
        let phone = start()
        phone.engine.settingsWereResetForTesting = nil   // the rig answers "no", whatever there is
        func say() throws -> [Bool] {
            let home = try shownOnScreen(HomeView().environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(CloudExfiltrator())
                .environmentObject(phone.store)).shown
            phone.engine.beginArming()
            XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "the first arming screen - a control")
            let screen = ArmingView().environmentObject(phone.engine).environmentObject(phone.settings)
            let others = [ArmCheck.heading, MonitoringEngine.backupOffNotice]   // with them on the screen, a line that is not there is not on its way
            var list: [String] = []
            for _ in 1...5 where !others.allSatisfy(list.contains) { list = try shownOnScreen(screen, in: CGSize(width: 402, height: 3_000)).shown }
            XCTAssertTrue(others.allSatisfy(list.contains), "the list - a control: \(list)")
            phone.engine.cancelArming()   // before the countdown: nothing goes live, so the standard settings don't become the owner's
            return [home, list].map { $0.contains(HomeView.settingsResetNotice) }
        }
        XCTAssertEqual(try say(), [true, true])
        phone.engine.settingsOpened()
        phone.engine.settingsClosed()
        XCTAssertEqual(try say(), [false, false])
        Item290ArmedRig.pump(until: { false }, timeout: 0.6)   // past the settings' own save, which would land in the next test
    }

    /// Two more starts, and nobody in Settings: no second entry, Home's line still there, and nothing stored. Then iOS has the old ones again, and they are
    /// used. The file has to go on saying "stored" for that. Red with it back at its first content: the second start takes Malinois for new.
    func testTheStartsAfterALossSayItOnceAndStoreNothing() throws {
        try lose()
        XCTAssertEqual(entries(start()), 1)
        for number in 2...3 {
            Item290ArmedRig.pump(until: { false }, timeout: 0.6)   // past the settings' own save, 0.4 s after a change
            XCTAssertNil(stored, "not stored, start \(number)")
            let next = start()
            XCTAssertEqual(entries(next), 1, "one loss, one entry, start \(number)")
            XCTAssertTrue(AppSettings.loadWasReset, "Home's line, start \(number)")
            XCTAssertFalse(next.settings.cloudBackup, "backup stays off, start \(number)")
            XCTAssertTrue(next.settings.wereLost)
        }
        let old = try storeTheOwners()
        let back = start()
        XCTAssertEqual(back.settings.gracePeriodSeconds, 42)
        XCTAssertFalse(back.settings.wereLost)
        XCTAssertEqual(stored, old)
    }

    /// The entry could not be written before Malinois was stopped: the next start owes it, under the same number.
    func testAStopBeforeTheEntryLeavesItOwed() throws {
        try lose()
        let settings = AppSettings.load()
        settings.resolveIfReadable(onScreen: true)   // and stopped here, with no engine built
        let owed = try XCTUnwrap(settings.pendingResetID)
        let phone = start()
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == Self.resetKind }.map(\.id), [owed])
    }

    /// iOS answers late: empty as Malinois starts, there once it is on the screen. The owner's settings are used, nothing is said, and nothing was stored
    /// meanwhile.
    func testSettingsThatComeLateAreTheOwnersAndNothingIsSaid() throws {
        try lose()
        let settings = AppSettings.load()
        settings.useOnScreenAnswerForTesting { true }
        XCTAssertTrue(settings.awaitingUnlock, "it waits")
        let phone = Item290ArmedRig.phone(settings: settings)
        settings.save()
        XCTAssertNil(stored)
        let old = try storeTheOwners()
        phone.engine.handleScenePhase(true)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(Item290ArmedRig.pump(until: { !settings.awaitingUnlock }, timeout: 3))
        XCTAssertEqual(settings.gracePeriodSeconds, 42)
        XCTAssertTrue(settings.cloudBackup)
        XCTAssertFalse(settings.wereLost)
        XCTAssertEqual(entries(phone), 0)
        XCTAssertFalse(AppSettings.loadWasReset)
        XCTAssertFalse(AppSettings.backupOffByReset)
        XCTAssertEqual(stored, old)
    }

    /// Started by a push alone, it waits: nobody could read what it says, and iOS may still have the settings. Told once, on the screen.
    func testWithNoScreenItWaitsAndSaysNothing() throws {
        try lose()
        let pushed = start(onScreen: false)
        XCTAssertTrue(pushed.settings.awaitingUnlock)
        XCTAssertFalse(pushed.settings.cloudBackupKnownOn, "nothing goes out on a standard setting")
        XCTAssertEqual(entries(pushed), 0)
        XCTAssertFalse(AppSettings.loadWasReset)
        pushed.settings.useOnScreenAnswerForTesting { true }
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(Item290ArmedRig.pump(until: { self.entries(pushed) == 1 }, timeout: 3), "on the screen it says so")
        XCTAssertTrue(AppSettings.loadWasReset)
    }

    /// A phone that armed before the loss is none that arms for the first time, and its requirement of Guided Access is on.
    func testItIsNoNewPhone() throws {
        try lose()
        XCTAssertFalse(UserDefaults.standard.bool(forKey: Self.armedOnceKey), "gone with the rest - a control")
        let phone = start()
        XCTAssertTrue(phone.settings.requireGuidedAccess)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: Self.armedOnceKey))
    }

    /// iOS has the owner's settings again after one start without them, or after two, at each of which an arm was begun. Nobody switched anything in Settings, and no
    /// entry says so. Red: the standard ones counted as the last recorded, so that "Sound tripwire switched on in Settings" and more stood in the log.
    func testSettingsThatComeBackAreNoChangesInSettings() throws {
        for lostStarts in 1...2 {
            try lose()
            for _ in 1...lostStarts {
                let phone = start()
                XCTAssertTrue(phone.settings.wereLost, "a control")
                phone.engine.recordProtectionChanges()   // as each arm asks
                XCTAssertNil(MonitoringEngine.recordedProtection(), "nobody's choice is no last record")
            }
            try storeTheOwners()
            let back = start()
            XCTAssertFalse(back.settings.wereLost, "a control")
            back.engine.recordProtectionChanges()
            XCTAssertEqual(changes(back), [], "\(lostStarts) starts without them")
            iOSLosesEverything()
            try? FileManager.default.removeItem(at: AppSettings.canaryURL)
        }
    }

    /// Once the owner is in Settings after a loss, the standard ones are what a change is compared with: the entry on the loss stands for them, and a switch
    /// from there on has its own (a guard).
    func testAfterALossWhatTheOwnerSwitchesIsRecordedAndNothingElse() throws {
        try lose()
        let phone = start()
        phone.engine.settingsOpened()
        phone.settings.jammingResponse = true
        phone.engine.recordProtectionChanges()
        XCTAssertEqual(changes(phone).count, 1, "\(changes(phone))")
        Item290ArmedRig.pump(until: { false }, timeout: 0.6)   // past the settings' own save, which would land in the next test
    }

    // MARK: - The file that says settings were stored

    /// It is written where its content changes, and then whole and pushed through to the storage. Red: every start wrote it again without a push, and a power cut in that
    /// moment could make a later loss pass for a new install.
    func testTheFileIsWrittenOnlyWhereItsContentChanges() throws {
        func number() throws -> Int { try XCTUnwrap(FileManager.default.attributesOfItem(atPath: AppSettings.canaryURL.path)[.systemFileNumber] as? Int) }
        try storeTheOwners()
        XCTAssertFalse(AppSettings.load().awaitingUnlock)
        let written = try number(), content = try Data(contentsOf: AppSettings.canaryURL)
        XCTAssertFalse(AppSettings.load().awaitingUnlock)
        XCTAssertEqual(try number(), written, "the same file still")
        AppSettings.writeCanary(settingsWereStored: false)
        XCTAssertNotEqual(try Data(contentsOf: AppSettings.canaryURL), content)
        AppSettings.writeCanary(settingsWereStored: true)
        XCTAssertEqual(try Data(contentsOf: AppSettings.canaryURL), content)
    }

    /// In Settings, behind the PIN, the settings are the owner's again: stored, and a second loss is told anew.
    func testOnceTheOwnerWasInSettingsTheyAreStoredAndTheNextLossIsToldAnew() throws {
        try lose()
        let phone = start()
        phone.settings.areTheOwnersChoice()
        XCTAssertFalse(phone.settings.wereLost)
        XCTAssertNotNil(stored)
        phone.settings.gracePeriodSeconds = 30
        phone.settings.save()
        XCTAssertEqual(AppSettings.load().gracePeriodSeconds, 30)
        XCTAssertNil(UserDefaults.standard.object(forKey: Self.lossKey))
        iOSLosesEverything()
        XCTAssertEqual(entries(start()), 2, "one for each loss")
        Item290ArmedRig.pump(until: { false }, timeout: 0.6)   // past the settings' own save, which would land in the next test
    }

    // MARK: - No false alarm

    /// A new install, three starts and nothing changed, then a reinstall: Malinois's file is gone with the rest. And the first start after 1.17, whose file says
    /// nothing of settings.
    func testANewInstallAReinstallAndAnUpdateLoseNothing() throws {
        for number in 1...3 {
            let phone = start()
            XCTAssertEqual(entries(phone), 0, "a new install, start \(number)")
            XCTAssertFalse(phone.settings.wereLost)
            XCTAssertTrue(phone.settings.cloudBackup)
            Item290ArmedRig.pump(until: { false }, timeout: 0.6)
        }
        try storeTheOwners()
        XCTAssertFalse(start().settings.wereLost)
        iOSLosesEverything()
        try FileManager.default.removeItem(at: AppSettings.canaryURL)
        XCTAssertEqual(entries(start()), 0, "a reinstall")

        iOSLosesEverything()
        try Data("1".utf8).write(to: AppSettings.canaryURL)   // as 1.17 left it
        XCTAssertEqual(entries(start()), 0, "a loss before the first start of 1.18 is not known")
        try storeTheOwners()
        XCTAssertEqual(start().settings.gracePeriodSeconds, 42)
        iOSLosesEverything()
        XCTAssertEqual(entries(start()), 1, "and the next one is")
    }

    /// Damaged settings are told as before, and backup's switch is kept where it can be read: they are no loss.
    func testDamagedSettingsAreNoLoss() throws {
        try storeTheOwners()
        _ = AppSettings.load()
        UserDefaults.standard.set(Data("{\"cloudBackup\": true, \"gracePeriodSeconds\": \"soon\"}".utf8), forKey: Self.settingsKey)
        let phone = start()
        XCTAssertEqual(entries(phone), 1)
        XCTAssertFalse(phone.settings.wereLost)
        XCTAssertTrue(phone.settings.cloudBackup)
        XCTAssertNotNil(stored, "stored at once, over the damaged ones")
    }

    /// The file can't be written, is damaged or is a folder: no loss is told that nobody can know of, and nothing stops the start.
    func testAFileThatSaysNothingMakesNoLoss() throws {
        for (what, content) in [("damaged", Data([0xFF, 0x00])), ("empty", Data())] {
            iOSLosesEverything()
            try FileManager.default.createDirectory(at: AppSettings.canaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: AppSettings.canaryURL)
            XCTAssertEqual(entries(start()), 0, what)
        }
        try FileManager.default.removeItem(at: AppSettings.canaryURL)
        try FileManager.default.createDirectory(at: AppSettings.canaryURL, withIntermediateDirectories: true)
        let settings = AppSettings.load()
        settings.useProtectedDataAnswerForTesting { true }
        settings.resolveIfReadable(onScreen: true)
        XCTAssertFalse(settings.awaitingUnlock, "a folder in its place on an unlocked phone")
        XCTAssertFalse(settings.wereLost)
    }
}
