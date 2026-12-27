//
//  Item278UnlockTests.swift
//  MalinoisTests
//
//  BACKLOG 278, 1.17's full review, full-18: the Face ID or Touch ID unlock is tied to the faces or fingers enrolled when it
//  was turned on (ADR 0056). When they changed, Settings went on showing it as working; the next PIN screen turned it off,
//  told whoever stood there, once, and wrote nothing; and turned on again first, it accepted a stranger's face with nothing
//  in the log. Settings compares now, changing nothing, and says it on the row and under the switch; and the unlock's going
//  off for that reason is an entry at once, with the reason. Written before the change, red at that commit; the tests named
//  as guards pass on both sides. iOS's state is stood in: the simulator enrolls nothing.
//

import Security
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item278UnlockTests: XCTestCase {

    private static let then = Data("enrolled-then".utf8), now = Data("enrolled-now".utf8)
    private static let changedKind = "settingOff.biometricUnlock.changed"
    private static let onAgainKind = "settingOn.biometricUnlock"
    private static let offKind = "settingOff.biometricUnlock"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278Unlock")
        clearSeams()
    }

    override func tearDown() {
        clearSeams()
        if let folder { EventStore.rootOverrideForTesting = folder }
        TestIsolation.tearDown()
        super.tearDown()
    }

    nonisolated private func clearSeams() {
        MainActor.assumeIsolated {
            KeychainService.wipeStalePINData()
            KeychainService.clearEnrolledBiometricState()
            BiometricBinding.stateForTesting = nil
            BiometricBinding.canEvaluateForTesting = nil
            BiometricBinding.unusableForTesting = nil
            BiometricBinding.bindingReadForTesting = nil
            UserDefaults.standard.removeObject(forKey: "com.malinois.unlock.endedByNewFaces")
        }
    }

    // MARK: - Settings says it

    /// The faces changed: amber on the overview's row and under the switch, with what it means and what to do, and nothing
    /// is changed by looking. Red: the row and the page said that all was well.
    func testSettingsSaysThatTheFacesChangedAndChangesNothing() async throws {
        try requireKeychain()
        let phone = try await phone(boundTo: Self.then, enrolled: Self.now)
        let before = phone.store.events.count
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.overview)
        let row = SettingsView.rowReport("Security", .init(words: BiometricKind.current.name + " changed", warns: true))
        await expect(open, shows: [row])
        try await openSettingsPage(.security, in: open)
        await expect(open, shows: [Self.changed(BiometricKind.current), SettingsView.warningReport(true)])
        XCTAssertTrue(phone.settings.biometricUnlock, "the unlock as it was")
        XCTAssertEqual(KeychainService.enrolledBiometricState, Self.then, "and what it is tied to")
        XCTAssertEqual(phone.store.events.count, before, "nothing in the log")
    }

    /// On, and never tied to this iPhone's faces, as after a move to a new iPhone, or what it is tied to can't be read: it
    /// does not work, and Settings says so and how to set it up. Red: all was well.
    func testSettingsSaysThatTheUnlockWasNeverSetUpHere() async throws {
        try requireKeychain()
        for unreadable in [false, true] {
            let phone = try await phone(boundTo: nil, enrolled: Self.now)
            if unreadable { BiometricBinding.bindingReadForTesting = { (errSecParam, nil) } }
            let settings = try SettingsVisits(phone)
            let open = try await settings.open(.overview)
            let name = BiometricKind.current.name
            await expect(open, shows: [SettingsView.rowReport("Security", .init(words: name + " not working", warns: true))])
            try await openSettingsPage(.security, in: open)
            await expect(open, shows: ["\(name) unlock isn't set up on this iPhone, so the Event Log and Test Sensors ask for your "
                                       + "PIN. Turn it off and on to set it up."])
            settings.end()
        }
    }

    /// The same faces, a lock after failed tries (nothing can be compared then), and the unlock off: nothing in amber. A
    /// guard: the first look at a locked Face ID must not be taken for a stranger's face.
    func testNothingIsSaidWhereNothingChangedOrNothingCanBeCompared() async throws {
        try requireKeychain()
        for (state, enrolled, canEvaluate, on) in [("the same", Self.then, true, true), ("locked", Self.now, false, true),
                                                   ("off", Self.now, true, false)] {
            let phone = try await phone(boundTo: Self.then, enrolled: enrolled, on: on)
            BiometricBinding.canEvaluateForTesting = canEvaluate
            let settings = try SettingsVisits(phone)
            let open = try await settings.open(.overview)
            await expect(open, shows: [SettingsView.rowReport("Security", .init(words: "Guided Access required"))], state)
            try await openSettingsPage(.security, in: open)
            await expect(open, shows: [], state)
            XCTAssertFalse(open.shown.contains(SettingsView.warningReport(true)), "\(state): \(open.shown)")
            settings.end()
        }
    }

    /// Turned off and on again on that page, the warning has gone: the unlock is tied to the faces enrolled now. Red: there
    /// was none.
    func testTheWarningGoesOnceTheUnlockIsSetUpAgain() async throws {
        try requireKeychain()
        let phone = try await phone(boundTo: Self.then, enrolled: Self.now)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.security)
        await expect(open, shows: [Self.changed(BiometricKind.current)])
        try await pressTheSwitchTwice(in: open)
        let gone = await Item265Rig.waitUntil(timeout: 5) { !open.shown.contains(SettingsView.warningReport(true)) }
        XCTAssertTrue(gone, "\(open.shown)")
        XCTAssertEqual(KeychainService.enrolledBiometricState, Self.now)
    }

    /// Once a PIN screen has turned the unlock off for changed faces, Settings goes on saying so, plainly, until it is turned on
    /// again: whoever added the face can bring that about with one look at the PIN screen, and turned on again without a word
    /// the unlock takes their face too (W17). Turned off by the owner after that, it says nothing; nor of an unlock that was
    /// only never set up here. Red: the switch was off, with nothing under it.
    func testSettingsGoesOnSayingItOnceAPINScreenHasTurnedItOff() async throws {
        try requireKeychain()
        let kind = BiometricKind.current
        let line = "\(kind.name) unlock turned off: a face or finger was added or removed on this iPhone since you turned it on. If that "
            + "wasn't you, someone else knows this iPhone's passcode. Check iOS Settings → \(kind.settingsScreen) before you turn it on again."
        for changed in [true, false] {
            let phone = try await phone(boundTo: changed ? Self.then : nil, enrolled: Self.now)
            let home = try home(phone)
            await press(HomeView.eventLogAction, in: home.recorder)
            let off = await Item265Rig.waitUntil(timeout: 5) { !phone.settings.biometricUnlock }
            XCTAssertTrue(off, "a control: the PIN screen turned it off")
            home.close()
            let settings = try SettingsVisits(phone)
            let open = try await settings.open(.overview)
            await expect(open, shows: [SettingsView.rowReport("Security", .init(words: "Guided Access required"))])
            try await openSettingsPage(.security, in: open)
            await expect(open, shows: changed ? [line] : [])
            XCTAssertEqual(open.shown.contains(line), changed, "\(open.shown)")
            XCTAssertFalse(open.shown.contains(SettingsView.warningReport(true)), "nothing that is on fails: \(open.shown)")
            for on in [true, false] {
                await press(kind.unlockToggleTitle, in: open)
                try? await Task.sleep(for: .milliseconds(300))
                XCTAssertEqual(phone.settings.biometricUnlock, on, "a control")
                XCTAssertFalse(open.shown.contains(line), "turned \(on ? "on" : "off") by the owner: \(open.shown)")
            }
            settings.end()
        }
    }

    // MARK: - The log has it

    /// The PIN screen that turns the unlock off for changed faces puts it on the record at once, with the reason, while it is
    /// still up: whoever stands there may close it and say nothing. Settings' closing, or the next arm, adds nothing; and the
    /// unlock is stored off, so that a restart does not lose why. Red: nothing in the log.
    func testThePINScreenThatTurnsItOffIsOnTheRecordAtOnce() async throws {
        try requireKeychain()
        for action in [HomeView.eventLogAction, HomeView.testSensorsAction] {
            let phone = try await phone(boundTo: Self.then, enrolled: Self.now)
            phone.settings.save()
            let home = try home(phone)
            await press(action, in: home.recorder)
            let caption = BiometricKind.current.bindingCaption(for: .changed)
            let up = await Item265Rig.waitUntil(timeout: 5) { home.recorder.shown.contains(caption) }
            XCTAssertTrue(up, "a control: the PIN screen says why: \(home.recorder.shown)")
            _ = await Item265Rig.waitUntil(timeout: 3) { !self.unlockEntries(phone).isEmpty }
            XCTAssertEqual(unlockEntries(phone), [Self.changedKind], action)
            phone.engine.recordProtectionChanges()   // as Settings' closing and the next arm do
            XCTAssertEqual(unlockEntries(phone), [Self.changedKind], "\(action): once")
            XCTAssertFalse(AppSettings.load().biometricUnlock, "\(action): stored off")
            home.close()
        }
    }

    /// A PIN screen that turns off an unlock never tied to this iPhone's faces says so at once too, in the words it has:
    /// nobody added a face. Red: at the next arm only.
    func testAnUnlockNeverSetUpHereIsOnTheRecordAtOnceWithoutThatReason() async throws {
        try requireKeychain()
        let phone = try await phone(boundTo: nil, enrolled: Self.now)
        let home = try home(phone)
        defer { home.close() }
        await press(HomeView.eventLogAction, in: home.recorder)
        _ = await Item265Rig.waitUntil(timeout: 5) { !self.unlockEntries(phone).isEmpty }
        XCTAssertEqual(unlockEntries(phone), [Self.offKind])
    }

    /// Turned on again in Settings after that, before anything else is recorded: the log has both. Red: neither, since "on
    /// again" was what the log had last recorded.
    func testTurnedOnAgainFirstBothAreOnTheRecord() async throws {
        try requireKeychain()
        let phone = try await phone(boundTo: Self.then, enrolled: Self.now)
        let home = try home(phone)
        await press(HomeView.eventLogAction, in: home.recorder)
        let off = await Item265Rig.waitUntil(timeout: 5) { !phone.settings.biometricUnlock }
        XCTAssertTrue(off, "a control: the PIN screen turned it off")
        home.close()
        BiometricBinding.setUnlock(true, settings: phone.settings)   // as Settings' switch does
        phone.engine.recordProtectionChanges()   // as Settings' closing does
        XCTAssertEqual(unlockEntries(phone), [Self.changedKind, Self.onAgainKind])
    }

    /// Turned off and on in Settings itself, no PIN screen having come first: the same two entries, the first at once. With
    /// the faces unchanged, off and on leave none, as before. Red: none either way.
    func testOffAndOnInSettingsLeavesTheReasonOnTheRecord() async throws {
        try requireKeychain()
        for (enrolled, expected) in [(Self.now, [Self.changedKind, Self.onAgainKind]), (Self.then, [])] {
            let phone = try await phone(boundTo: Self.then, enrolled: enrolled)
            let settings = try SettingsVisits(phone)
            let open = try await settings.open(.security)
            try await pressTheSwitchTwice(in: open)
            XCTAssertEqual(unlockEntries(phone), Array(expected.prefix(1)), "at once, with Settings still open")
            await settings.close()
            phone.engine.recordProtectionChanges()   // as Home does when its Settings sheet closes
            XCTAssertEqual(unlockEntries(phone), expected)
            settings.end()
        }
    }

    /// The unlock turned off in Settings with the faces unchanged, and turned on again after they had changed, are on the record
    /// once Done has closed Settings, by Home's own call. A guard: the tests beside it record in Home's place, and would pass if
    /// Home no longer did (mythos-117-15).
    func testHomeRecordsTheUnlock() async throws {
        try requireKeychain()
        let cases: [(enrolled: Data, presses: Int, atOnce: [String], closed: [String])] = [
            (Self.then, 1, [], [Self.offKind]), (Self.now, 2, [Self.changedKind], [Self.changedKind, Self.onAgainKind]),
        ]
        for (enrolled, presses, atOnce, closed) in cases {
            let phone = try await phone(boundTo: Self.then, enrolled: enrolled)
            let home = try SettingsFromHome(phone)
            try await home.open(.security)
            for _ in 0..<presses { await home.press(BiometricKind.current.unlockToggleTitle) }
            XCTAssertEqual(phone.settings.biometricUnlock, presses == 2, "a control")
            XCTAssertEqual(unlockEntries(phone), atOnce, "with Settings still open")
            await home.done(on: .security)
            _ = await Item265Rig.waitUntil(timeout: 5) { self.unlockEntries(phone).count == closed.count }
            try? await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(unlockEntries(phone), closed, "once Settings has closed")
            await home.end()
        }
    }

    /// The same where nothing vouches for the faces enrolled: Face ID locked after failed tries, when they can't be compared;
    /// what the unlock is tied to not readable; or never set up here. The log has both, the first at once, with no reason it
    /// can't know. Red: neither, since the setting ended as it began, and the unlock took whatever was enrolled by then.
    func testOffAndOnInSettingsIsOnTheRecordWhereNothingVouchesForTheFaces() async throws {
        try requireKeychain()
        for state in ["locked", "not readable", "never set up"] {
            let phone = try await phone(boundTo: state == "never set up" ? nil : Self.then, enrolled: Self.now)
            if state == "locked" { BiometricBinding.canEvaluateForTesting = false }
            if state == "not readable" { BiometricBinding.bindingReadForTesting = { (errSecParam, nil) } }
            let settings = try SettingsVisits(phone)
            let open = try await settings.open(.security)
            await press(BiometricKind.current.unlockToggleTitle, in: open)
            XCTAssertEqual(unlockEntries(phone), [Self.offKind], "\(state): at once")
            BiometricBinding.canEvaluateForTesting = true   // the lock over
            await press(BiometricKind.current.unlockToggleTitle, in: open)
            await settings.close()
            phone.engine.recordProtectionChanges()   // as Home does when its Settings sheet closes
            XCTAssertEqual(unlockEntries(phone), [Self.offKind, Self.onAgainKind], state)
            settings.end()
        }
    }

    /// The unlock's going off is stored before anything else can happen, not by the settings' own save a moment later. A guard.
    func testTheUnlocksGoingOffIsStoredAtOnce() async throws {
        let phone = try await phone(boundTo: Self.then, enrolled: Self.now)
        phone.settings.save()
        XCTAssertTrue(AppSettings.load().biometricUnlock, "a control")
        phone.settings.biometricUnlock = false   // as the PIN screen does
        phone.engine.noteUnlockTurnedOff(.changed)
        XCTAssertFalse(AppSettings.load().biometricUnlock)
    }

    // MARK: - The words

    /// In the Event Log's list the entry shows every word: its reason is at its sentence's end, and cut to one line it reads as
    /// any "switched off". And Home counts it as new, as it does a wrong PIN: the PIN screen's one word of it may have been read
    /// only by whoever added the face. Red: cut, and not counted.
    func testTheEntryIsWholeInTheLogAndNewOnHome() {
        let at = Date(timeIntervalSince1970: 1_790_000_000)
        func entry(_ kind: String) -> Event { Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: kind) }
        XCTAssertNil(EventRow.summaryLineLimit(for: entry(Self.changedKind)), "every word")
        XCTAssertEqual(EventRow.summaryLineLimit(for: entry(Self.offKind)), 1, "a control: another change of the unlock")
        XCTAssertEqual(EventStore.newRecordCount(in: [entry(Self.changedKind)], seen: []), 1, "new on Home")
        XCTAssertEqual(EventStore.newRecordCount(in: [entry(Self.offKind), entry(Self.onAgainKind)], seen: []), 0, "a control")
    }

    /// The entry's sentence, and what every entry of a settings change has: the owner's other devices read it from iCloud, it
    /// has the settings' symbol, no armed session holds it, and it is no alert. Red: a kind this version does not know.
    func testTheEntrysWordsAndKind() {
        let at = Date(timeIntervalSince1970: 1_790_000_000)
        let entry = Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: Self.changedKind)
        XCTAssertEqual(entry.sensorSummary,
                       "Face ID or Touch ID unlock switched off: a face or finger was added or removed on this iPhone")
        let record = CloudExfiltrator.makeStateRecord(entry, kind: Self.changedKind, deviceName: "iPhone Air")
        XCTAssertEqual(CloudExfiltrator.stateEvent(from: record)?.stateChange, Self.changedKind)
        XCTAssertEqual(EventRow.placeholderIcon(for: Self.changedKind), EventRow.placeholderIcon(for: Self.offKind))
        XCTAssertTrue(Event.isWrittenOnlyWhileDisarmed(Self.changedKind))
        XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: Self.changedKind))
        let known = CloudExfiltrator.makeStateRecord(entry, kind: "settingOff.camera.changed", deviceName: "iPhone Air")
        XCTAssertNil(CloudExfiltrator.stateEvent(from: known), "a guard: no other setting has such a kind")
    }

    // MARK: - Helpers

    private static func changed(_ kind: BiometricKind) -> String {
        "A face or finger was added or removed on this iPhone since you turned this on, so the Event Log and Test Sensors ask for "
            + "your PIN. If that wasn't you, someone else knows this iPhone's passcode. Check iOS Settings → \(kind.settingsScreen) "
            + "first, then turn this off and on to use \(kind.name) again."
    }

    /// The Keychain tests skip on an unsigned build, as the suite's others do (a run script counts a skip as a failure).
    private func requireKeychain() throws {
        try XCTSkipUnless(KeychainService.recordEnrolledBiometricState(Data("probe".utf8)), "Keychain unavailable")
        KeychainService.clearEnrolledBiometricState()
    }

    /// The test's folder, in which each phone has a log of its own.
    nonisolated(unsafe) private var folder: URL?   // set and read on the main thread

    private func aLogOfItsOwn() throws {
        let folder = try XCTUnwrap(folder ?? EventStore.rootOverrideForTesting)
        self.folder = folder
        EventStore.rootOverrideForTesting = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    /// A Pro phone with a PIN and the unlock on, as the log last recorded it, tied to `boundTo`, with `enrolled` there now.
    private func phone(boundTo: Data?, enrolled: Data, on: Bool = true) async throws -> Item265Phone {
        try aLogOfItsOwn()
        BiometricBinding.unusableForTesting = false
        BiometricBinding.canEvaluateForTesting = true
        BiometricBinding.stateForTesting = { enrolled }
        BiometricBinding.bindingReadForTesting = nil
        KeychainService.clearEnrolledBiometricState()
        if let boundTo { KeychainService.recordEnrolledBiometricState(boundTo) }
        UserDefaults.standard.removeObject(forKey: "com.malinois.protection.recorded")
        XCTAssertTrue(KeychainService.setPIN("2468"), "a PIN")
        let phone = try await Item265Rig.phone {
            $0.biometricUnlock = on
            $0.requireGuidedAccess = true
        }
        phone.engine.recordProtectionChanges()   // what the log has recorded: the unlock as it is
        XCTAssertEqual(unlockEntries(phone), [], "a control: none yet")
        return phone
    }

    private func unlockEntries(_ phone: Item265Phone) -> [String] {
        phone.store.events.sorted { $0.startDate < $1.startDate }.compactMap(\.stateChange)
            .filter { $0.contains("biometricUnlock") }
    }

    private struct Home {
        let recorder: OnScreenRecorder
        let window: UIWindow

        @MainActor func close() {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func home(_ phone: Item265Phone) throws -> Home {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        CloudEnrollment.sharedForTesting = phone.enrollment
        window.rootViewController = UIHostingController(rootView: HomeView()
            .environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.cloud)
            .environmentObject(phone.store).environmentObject(phone.entitlements)
            .environment(\.scenePhase, .active).environment(\.onScreenRecorder, recorder))
        window.isHidden = false
        return Home(recorder: recorder, window: window)
    }

    private func press(_ action: String, in recorder: OnScreenRecorder,
                       file: StaticString = #filePath, line: UInt = #line) async {
        let offered = await Item265Rig.waitUntil(timeout: 5) { recorder.actions[action] != nil }
        XCTAssertTrue(offered, "\(action): \(recorder.actions.keys.sorted())", file: file, line: line)
        recorder.actions[action]?()
    }

    private func pressTheSwitchTwice(in open: OnScreenRecorder) async throws {
        let toggle = BiometricKind.current.unlockToggleTitle
        await press(toggle, in: open)
        await press(toggle, in: open)
    }

    private func expect(_ open: OnScreenRecorder, shows: [String], _ state: String = "",
                        file: StaticString = #filePath, line: UInt = #line) async {
        _ = await Item265Rig.waitUntil(timeout: 5) { shows.allSatisfy(open.shown.contains) }
        try? await Task.sleep(for: .milliseconds(300))
        for text in shows { XCTAssertTrue(open.shown.contains(text), "\(state) \(text): \(open.shown)", file: file, line: line) }
    }
}
