//
//  Item290NoProTests.swift
//  MalinoisTests
//
//  Malinois shows nothing of Pro (ADR 0128). Every install has all of Malinois, so no screen names Pro, offers to buy it or says what
//  it costs. People did buy it: they have what everybody has, and nothing asks the App Store. Of the time when Malinois sold it, two
//  items stay in the Keychain of an iPhone that had it then, neither read nor written.
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290NoProTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290NoPro")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The screens

    /// Home names no Pro, and has nothing to press that opens a purchase. Red: its badge, "Pro", and on an install that had
    /// not bought it the way to the purchase screen.
    func testHomeShowsNothingOfPro() async throws {
        let screen = try layOut(home(makePhone()))
        defer { screen.close() }
        let up = await settles { screen.recorder.shown.contains("Settings") && screen.recorder.actions[HomeView.armAction] != nil }
        XCTAssertTrue(up, "a control: Home is there: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        assertNothingOfPro(screen, "Home")
    }

    /// Settings' overview and its pages, with every control that was Pro's in use and with the settings of a new install, in each
    /// response. Red: the row "Malinois Pro", the collar beside five controls, which VoiceOver read as "Pro", and two captions
    /// on Tripwire Response.
    func testSettingsShowsNothingOfPro() throws {
        for page in SettingsPage.allCases {
            for mode in page == .response ? ResponseMode.allCases : [.alert] {
                for allOn in [true, false] {
                    let shown = try settingsShownOnScreen(page) {
                        if allOn { Self.everythingOn($0) }
                        $0.responseMode = mode
                    }
                    XCTAssertTrue(shown.contains(page.mark), "a control: \(page) is on screen")
                    XCTAssertEqual(shown.filter(Self.speaksOfPro), [], "\(page), \(mode), all on \(allOn)")
                }
            }
        }
    }

    /// The first run, from Welcome over a new PIN to Home: the iCloud step comes with backup on, in the same words without "With
    /// Pro,", and nothing else comes before Home, with backup on or off. Red: the step's first words. The order is a guard.
    func testTheFirstRunGoesOnAsBeforeAndSaysNothingOfPro() async throws {
        try KeychainTestEntitlement.require()
        defer { KeychainService.wipeStalePINData() }
        for backupOn in [true, false] {
            let what = "backup on \(backupOn)"
            KeychainService.wipeStalePINData()
            UserDefaults.standard.removeObject(forKey: "com.malinois.setupCompleted")   // KeychainService's setup flag
            let phone = makePhone(enrollment: try Self.neverVerified()) {
                $0.cloudBackup = backupOn
            }
            let screen = try layOut(root(phone))
            defer { screen.close() }
            await press(Welcome.setAPIN, on: screen)
            await submit("7394", on: screen)
            try await Task.sleep(for: .seconds(1))   // the move to "Confirm your PIN", and its animation
            await submit("7394", on: screen)
            if backupOn {
                let step = await settles { screen.recorder.shown.contains(FirstRunVerification.title) }
                XCTAssertTrue(step, "\(what): the iCloud step: \(screen.recorder.shown)")
                XCTAssertTrue(screen.recorder.shown.contains(FirstRunVerification.text), "\(what): \(screen.recorder.shown)")
                assertNothingOfPro(screen, "\(what): the step")
                await press(FirstRunVerification.notNowButton, on: screen)
            }
            let home = await settles {
                screen.recorder.actions[HomeView.armAction] != nil && !screen.recorder.shown.contains(FirstRunVerification.title)
            }
            XCTAssertTrue(home, "\(what): Home: \(screen.recorder.shown)")
            try await Task.sleep(for: .seconds(1))
            XCTAssertNil(screen.host.presentedViewController, "\(what): nothing else comes: \(screen.recorder.shown)")
            assertNothingOfPro(screen, "\(what): Home")
        }
    }

    /// The arming screen, Test Sensors and the Event Log, with every tripwire on: none of the texts that only an install without Pro
    /// could show. A guard: it was so before.
    func testTheArmingScreenTestSensorsAndTheLogShowNothingOfPro() async throws {
        let phone = makePhone()
        let at = Date()
        phone.store.add(Event(startDate: at, endDate: at, triggeredSensors: [.motion]))
        let log = try layOut(NavigationStack { EventLogView() }.modifier(Objects(phone: phone)))
        let listed = await settles { !log.recorder.shown.isEmpty }
        XCTAssertTrue(listed, "a control: the log says something")
        try await Task.sleep(for: .milliseconds(300))
        assertNothingOfPro(log, "the log")
        log.close()

        let test = try layOut(DryRunView().modifier(Objects(phone: phone)))
        let testing = await settles { phone.engine.dryRunActive }
        XCTAssertTrue(testing, "a control: the test runs")
        try await Task.sleep(for: .milliseconds(300))
        assertNothingOfPro(test, "Test Sensors")
        test.close()
        let ended = await settles { !phone.engine.dryRunActive }
        XCTAssertTrue(ended, "a control: the test has ended")

        phone.engine.beginArming()
        let arming = try layOut(ArmingView().modifier(Objects(phone: phone)))
        let armed = await settles { arming.recorder.shown.contains(ArmCheck.heading) }
        XCTAssertTrue(armed, "a control: the arming list: \(arming.recorder.shown)")
        assertNothingOfPro(arming, "arming")
        arming.close()
        phone.engine.cancelArming()
    }

    // MARK: - All of Malinois, for everybody

    /// What Pro stood for, on this phone with everything on, as an arm would use it.
    private func assertHasAllOfMalinois(_ phone: Phone, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let settings = phone.settings
        XCTAssertEqual(settings.effectiveEnabledSensors, settings.enabledSensors, "\(what): the tripwires", file: file, line: line)
        XCTAssertEqual(settings.effectiveCameraPosition, .both, "\(what): both cameras", file: file, line: line)
        XCTAssertEqual(phone.engine.situation().photoOrClip, .untilClear, "\(what): the longest clip", file: file, line: line)
        XCTAssertTrue(phone.engine.alertSubscriptionWanted, "\(what): the other devices' alerts", file: file, line: line)
    }

    /// A start as the app makes it: everybody has all of Malinois from the first moment, before the start's own step and after it, and ARM
    /// works at once.
    func testEveryInstallHasAllOfMalinois() async {
        let phone = makePhone()
        XCTAssertFalse(phone.engine.startStepHasRun, "as soon as it is built - a control")
        assertHasAllOfMalinois(phone, "at the first moment")
        phone.engine.beginArming()
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "ARM works at the first moment")
        phone.engine.cancelArming()
        let stepped = await settles { phone.engine.startStepHasRun }
        XCTAssertTrue(stepped, "the start's own step - a control")
        assertHasAllOfMalinois(phone, "after it")
    }

    /// The two items that versions before 1.18 wrote in the Keychain: the date of the first start on this iPhone, and the mark that iCloud
    /// Keychain carries to its owner's other devices, or that stayed on this iPhone where iCloud Keychain refused it. The names are spelled
    /// out: neither may ever be used for something else.
    private static let oldItems: [(account: String, synchronizable: Bool)] = [("com.malinois.trial.start", false),
                                                                              ("com.malinois.earlyAccess", true),
                                                                              ("com.malinois.earlyAccess", false)]

    private static func item(_ old: (account: String, synchronizable: Bool)) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: KeychainService.serviceName(testRunner: true),
         kSecAttrAccount as String: old.account, kSecAttrSynchronizable as String: old.synchronizable]
    }

    /// What this very item holds, nil only where iOS says that there is none: an item it can't read is a failure.
    private static func value(_ old: (account: String, synchronizable: Bool)) -> Data? {
        var query = item(old)
        query[kSecReturnData as String] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        XCTAssertTrue(status == errSecSuccess || status == errSecItemNotFound, "\(old): iOS answers \(status)")
        return status == errSecSuccess ? found as? Data : nil
    }

    /// A start, a whole armed session and a PIN's removal leave each of them as it is, whatever it holds, and make none where there is none.
    func testTheTwoOldKeychainItemsAreNeitherWrittenNorRemoved() async throws {
        try KeychainTestEntitlement.require()
        defer { Self.oldItems.forEach { SecItemDelete(Self.item($0) as CFDictionary) } }
        for there in [nil] + Self.oldItems.indices.map(Optional.some) {   // none, then each alone
            for (index, old) in Self.oldItems.enumerated() {
                SecItemDelete(Self.item(old) as CFDictionary)
                guard index == there else { continue }
                var adding = Self.item(old)
                adding[kSecValueData as String] = Data("not a value".utf8)
                XCTAssertEqual(SecItemAdd(adding as CFDictionary, nil), errSecSuccess, "\(old): put there - a control")
            }
            let phone = makePhone { $0.gracePeriodSeconds = 0 }
            let started = await settles { phone.engine.startStepHasRun }
            XCTAssertTrue(started, "started - a control")
            try await Task.sleep(for: .milliseconds(200))
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            let armed = await settles { phone.engine.state == .armed }
            XCTAssertTrue(armed, "armed - a control")
            phone.engine.disarm()
            KeychainService.wipeStalePINData()
            for (index, old) in Self.oldItems.enumerated() {
                XCTAssertEqual(Self.value(old), index == there ? Data("not a value".utf8) : nil, "\(old), there \(index == there)")
            }
        }
    }

    // MARK: - The texts in the code

    /// No text in the apps' code names Pro, a trial or a purchase, so what a screen does not tell a test is asked too; nor either of the
    /// two old Keychain items, which nothing may read, write or take for something else. Red:
    /// Home's badge, Settings' row and marks, the purchase screen, the first run's step and Settings' two captions.
    func testNoTextInTheCodeNamesPro() throws {
        try skipWithoutTheRepository()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var files = 0
        var found: [String] = []
        for folder in ["Malinois", "MalinoisNotificationService", "MalinoisWatch", "MalinoisWatchNotificationService"] {
            let there = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in there where file.pathExtension == "swift" {
                files += 1
                found += Self.texts(in: try String(contentsOf: file, encoding: .utf8)).filter { text in
                    Self.namesPro(text) || Self.oldItems.contains { text.contains($0.account) }
                }.map { file.lastPathComponent + ": " + $0 }
            }
        }
        XCTAssertGreaterThan(files, 100, "a control: the apps' code was found")
        XCTAssertEqual(found, [])
    }

    // MARK: - Reading texts

    /// Whether `text` names Pro, a trial, a purchase or an offer. An iPhone's own name, "iPhone 17 Pro", does not count, nor does
    /// an identifier, which nobody reads.
    private static func namesPro(_ text: String) -> Bool {
        guard !text.hasPrefix("com.") else { return false }
        return text.replacing(#/iPhone \d+ Pro( Max)?/#, with: "")
            .contains(#/\b(Pro|PRO|Early-Access|[Tt]rial|[Pp]urchase\w*|[Uu]pgrade\w*|[Ff]ree tier|[Bb]uy|[Bb]uying|One-time|Unlock Pro)\b/#)
    }

    /// The same for a text on a screen, where a price counts too.
    private static func speaksOfPro(_ text: String) -> Bool { namesPro(text) || text.contains("$") }

    /// The texts between quotation marks in Swift code, comments left out.
    private static func texts(in code: String) -> [String] {
        code.split(separator: "\n").flatMap { line -> [String] in
            var texts: [String] = []
            for match in line.matches(of: #/"((?:[^"\\]|\\.)*)"|\/\/.*/#) {
                guard let text = match.1 else { break }   // the rest of the line is a comment
                texts.append(String(text))
            }
            return texts
        }
    }

    private func assertNothingOfPro(_ screen: Screen, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(screen.recorder.shown.filter(Self.speaksOfPro), [], "\(what): shown", file: file, line: line)
        XCTAssertEqual(screen.recorder.offeredEver.filter(Self.speaksOfPro), [], "\(what): to press", file: file, line: line)
    }

    // MARK: - A phone

    private struct Phone {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let cloud: CloudExfiltrator
    }

    /// Every control that was Pro's in use: Sound and Vision, both cameras, the longest clip, and iCloud space freed by hand.
    private static func everythingOn(_ settings: AppSettings) {
        settings.enabledSensors = [.motion, .power, .audio, .vision, .camera, .touch]
        settings.cameraPosition = .both
        settings.captureMode = .untilClear
        settings.cloudRetention = .manual
        settings.cloudBackup = true
        settings.notifyOtherDevices = true
    }

    private func makePhone(enrollment: CloudEnrollment = .shared,
                           _ configure: (AppSettings) -> Void = { _ in }) -> Phone {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        Self.everythingOn(settings)
        configure(settings)
        let store = EventStore(), cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .noAccount
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Phone(engine: engine, store: store, settings: settings, cloud: cloud)
    }

    /// An installation never verified: its grant file not there yet, in the test's folder.
    private static func neverVerified() throws -> CloudEnrollment {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        return CloudEnrollment(file: file, authenticate: { _ in true })
    }

    /// What the app hands its screens.
    private struct Objects: ViewModifier {
        let phone: Phone

        func body(content: Content) -> some View {
            content
                .environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.cloud)
                .environmentObject(phone.store).environmentObject(CameraController())
                .environment(\.scenePhase, .active)
        }
    }

    private func home(_ phone: Phone) -> some View { HomeView().modifier(Objects(phone: phone)) }
    private func root(_ phone: Phone) -> some View { RootView().modifier(Objects(phone: phone)) }

    // MARK: - A screen that stays up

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
        host.view.layoutIfNeeded()
        return Screen(recorder: recorder, host: host, window: window)
    }

    private func settles(within seconds: Int = 5, _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(seconds))
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// Presses what `label` names, once it is offered.
    private func press(_ label: String, on screen: Screen, file: StaticString = #filePath, line: UInt = #line) async {
        let up = await settles { screen.recorder.actions[label] != nil }
        XCTAssertTrue(up, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())", file: file, line: line)
        screen.recorder.actions[label]?()
        try? await Task.sleep(for: .milliseconds(50))
    }

    private func submit(_ pin: String, on screen: Screen) async {
        for digit in pin.map(String.init) { await press("PIN key " + digit, on: screen) }
        if screen.recorder.actions["PIN key ✓"] != nil { await press("PIN key ✓", on: screen) }
    }
}
