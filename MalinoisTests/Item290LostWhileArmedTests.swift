//
//  Item290LostWhileArmedTests.swift
//  MalinoisTests
//
//  iOS has lost Malinois's settings while the phone was armed (ADR 0141). The marks of the armed session lay among them; the session's file is
//  Malinois's own, and still there. So the stop is told, and the phone doesn't arm itself again with settings that nobody chose, until the owner has been
//  in Settings or has armed by hand. The settings by themselves are in Item290LostSettingsTests.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290LostWhileArmedTests: XCTestCase {
    nonisolated private static let settingsKey = "com.malinois.settings", lossKey = "com.malinois.settings.lossNoted"
    nonisolated(unsafe) private var savedSettings: Data?

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290LostArmed")
        savedSettings = UserDefaults.standard.data(forKey: Self.settingsKey)
        AppSettings.canaryURLOverrideForTesting = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem290LostArmedCanary-" + UUID().uuidString, isDirectory: true).appendingPathComponent("canary")
    }

    override func tearDown() {
        let defaults = UserDefaults.standard
        if let savedSettings { defaults.set(savedSettings, forKey: Self.settingsKey) } else { defaults.removeObject(forKey: Self.settingsKey) }
        defaults.removeObject(forKey: AppSettings.backupOffByResetKey)
        try? FileManager.default.removeItem(at: AppSettings.canaryURL.deletingLastPathComponent())
        AppSettings.canaryURLOverrideForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// An armed session, stopped, and none of the settings any more, the session's marks among them. The canary says that settings were stored.
    private func anArmedPhoneThatLostItsSettings() throws -> Item290Stop {
        let owner = AppSettings()
        owner.gracePeriodSeconds = 60
        owner.requireGuidedAccess = false
        owner.enabledSensors = [.touch, .motion, .audio]
        UserDefaults.standard.set(try JSONEncoder().encode(owner), forKey: Self.settingsKey)
        let phone = Item290ArmedRig.phone(settings: AppSettings.load(), { $0.gracePeriodSeconds = 0 })
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        let armed = Item290Stop.now(after: "armed", in: try XCTUnwrap(EventStore.rootOverrideForTesting))
        phone.engine.disarm()
        UserDefaults.standard.removeObject(forKey: Self.settingsKey)
        return armed.afterAPowerCut()
    }

    /// Malinois opened on `stop`, with the settings as a start loads them, on the screen.
    private func opened(_ stop: Item290Stop, held: Bool = false) throws -> (phone: Item290ArmedPhone, folder: URL) {
        let settings = AppSettings.load()
        settings.useOnScreenAnswerForTesting { true }
        let noted = UserDefaults.standard.object(forKey: Self.lossKey)   // which the rig's clean-up between two starts takes away
        let (phone, folder) = try Item290ArmedRig.launch(after: stop, held: held, settings: settings, unlocked: false)
        UserDefaults.standard.set(noted, forKey: Self.lossKey)
        phone.engine.handleScenePhase(true)
        return (phone, folder)
    }

    private func found(_ stop: Item290Stop, _ phone: Item290ArmedPhone) -> Item290Found {
        Item290Found(before: stop.records, events: phone.store.events, marks: Item290Mark.saved(), homeSaysInterrupted: phone.engine.recoveredInterruptedSession)
    }

    /// The stop and the loss each have their entry, the phone stays disarmed, now, after the PIN on the screen that comes first, and at the next start, and the
    /// file is gone. Red, on the code with the file alone: a countdown begins as the PIN is entered, with Sound off.
    func testTheStopIsToldAndThePhoneDoesNotArmItself() throws {
        let stop = try anArmedPhoneThatLostItsSettings()
        MonitoringEngine.recoveryPendingForTesting = true   // the PIN's screen stands in front
        let (phone, folder) = try opened(stop)
        XCTAssertEqual(Set(found(stop, phone).says.components(separatedBy: " and ")), ["a stop of its session (closed)", "settingsReset"])
        XCTAssertTrue(phone.settings.wereLost)
        MonitoringEngine.recoveryPendingForTesting = false
        phone.engine.noteRecoveryFinished(.lostSetupFlag, priorLocalEvidence: true)
        Item290ArmedRig.pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(phone.engine.state, .disarmed)
        XCTAssertEqual(Item290Stop.files(in: folder), [:])
        phone.store.drainIOForTesting()
        let next = Item290Stop.now(after: "the start after a loss", in: folder)
        let (again, _) = try opened(next)
        XCTAssertEqual(found(next, again).says, "no record")
        XCTAssertEqual(again.engine.state, .disarmed)
    }

    /// iOS has lost the settings, but not that a re-arm was still owed from before. The phone doesn't arm itself with settings that nobody chose, after the PIN or at a
    /// return to the screen, and stores none. It stays owed, since the next start can find the owner's settings again. Once the owner was in Settings it is given up: a
    /// countdown would come by surprise. Red: the countdown began, with Sound off, and the standard settings were stored over the owner's.
    func testAReArmStillOwedWaitsForTheOwnersSettingsAndIsGivenUpInSettings() throws {
        let stop = try anArmedPhoneThatLostItsSettings().afterAPowerCut(marks: [.reArmOwed: NSNumber(value: true)])
        MonitoringEngine.recoveryPendingForTesting = true   // the PIN's screen stands in front
        let (phone, _) = try opened(stop)
        XCTAssertTrue(phone.settings.wereLost, "a control")
        MonitoringEngine.recoveryPendingForTesting = false
        phone.engine.noteRecoveryFinished(.lostSetupFlag, priorLocalEvidence: true)
        phone.engine.handleScenePhase(true)
        Item290ArmedRig.pump(until: { false }, timeout: 0.6)   // past the settings' own save too
        XCTAssertEqual(phone.engine.state, .disarmed)
        XCTAssertNil(UserDefaults.standard.data(forKey: Self.settingsKey))
        XCTAssertNotNil(Item290Mark.saved()[.reArmOwed])
        phone.engine.settingsOpened()
        phone.engine.settingsClosed()
        XCTAssertNil(Item290Mark.saved()[.reArmOwed])
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.state, .disarmed)
        Item290ArmedRig.pump(until: { false }, timeout: 0.6)   // the settings' own save, which would land in the next test
    }

    /// The settings are there once Malinois is on the screen: the stop, its re-arm and the owner's own settings, Sound among them.
    func testSettingsThatComeLateReArmThePhoneWithTheOwners() throws {
        for unlocked in [false, true] {   // an unlocked iPhone whose iOS has none of them yet is no other case
            let stop = try anArmedPhoneThatLostItsSettings()
            let settings = AppSettings.load()
            settings.useOnScreenAnswerForTesting { true }
            let (phone, _) = try Item290ArmedRig.launch(after: stop, held: false, settings: settings, unlocked: unlocked)
            XCTAssertTrue(settings.awaitingUnlock)
            XCTAssertFalse(phone.engine.startHasLooked, "the look waits for the settings, unlocked: \(unlocked)")
            let owner = AppSettings()
            owner.gracePeriodSeconds = 60
            owner.enabledSensors = [.touch, .motion, .audio]
            UserDefaults.standard.set(try JSONEncoder().encode(owner), forKey: Self.settingsKey)
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(found(stop, phone).written.map { $0.interrupted == true }, [true], "the stop, and nothing on a loss")
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .arming }, timeout: 3), "the re-arm")
            XCTAssertTrue(phone.engine.armWasAutoRecovered)
            XCTAssertTrue(settings.enabledSensors.contains(.audio))
            phone.engine.disarm()
            phone.store.drainIOForTesting()
        }
    }

    /// Armed by hand with the standard settings: from there they are the owner's, stored as the session goes live, and its stop leads to a re-arm as ever. ARM and
    /// Cancel alone, which need no PIN, change nothing.
    func testAfterTheOwnersOwnArmAStopReArms() throws {
        let (phone, folder) = try opened(try anArmedPhoneThatLostItsSettings())
        phone.settings.requireGuidedAccess = false
        phone.settings.enabledSensors = [.touch, .motion]
        phone.settings.gracePeriodSeconds = 60
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        phone.engine.cancelArming()
        Item290ArmedRig.pump(until: { false }, timeout: 0.6)
        XCTAssertTrue(phone.settings.wereLost, "ARM and Cancel")
        XCTAssertNil(UserDefaults.standard.data(forKey: Self.settingsKey))
        phone.settings.gracePeriodSeconds = 0
        Item290ArmedRig.arm(phone)
        XCTAssertFalse(phone.settings.wereLost)
        XCTAssertNotNil(UserDefaults.standard.data(forKey: Self.settingsKey))
        phone.store.drainIOForTesting()
        let live = Item290Stop.now(after: "armed by hand", in: folder)
        phone.engine.disarm()
        let (next, _) = try opened(live, held: true)
        XCTAssertEqual(found(live, next).says, "a stop of its session (closed), re-arm owed")
    }

    /// Settings, opened behind the PIN, makes them the owner's too.
    func testSettingsOpenedMakesThemTheOwners() throws {
        let (phone, _) = try opened(try anArmedPhoneThatLostItsSettings())
        phone.engine.settingsOpened()
        XCTAssertFalse(phone.settings.wereLost)
        XCTAssertNotNil(UserDefaults.standard.data(forKey: Self.settingsKey))
        XCTAssertTrue(AppSettings.loadWasReset, "Home's line stays until Settings closes")
        phone.engine.settingsClosed()
        XCTAssertFalse(AppSettings.loadWasReset)
    }

    /// Damaged settings are no loss: whoever opens Malinois may be a stranger, so the phone arms itself again, as before (a guard).
    func testDamagedSettingsStillReArm() throws {
        let stop = try anArmedPhoneThatLostItsSettings()
        UserDefaults.standard.set(Data("not settings".utf8), forKey: Self.settingsKey)
        let (phone, _) = try opened(stop, held: true)
        XCTAssertFalse(phone.settings.wereLost)
        XCTAssertNotNil(Item290Mark.saved()[.reArmOwed])
    }
}
