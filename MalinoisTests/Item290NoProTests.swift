//
//  Item290NoProTests.swift
//  MalinoisTests
//
//  BACKLOG item 290: Malinois shows nothing of Pro (the developer, 2026-12-24; ADR 0128). Every install has all of Malinois, so
//  no screen names Pro, offers to buy it or says what it costs, on an install as every one is and on one that bought it. People
//  did buy it: they lose nothing, and nothing waits for the App Store. The check for Pro stays in the code for now, with the
//  texts that only an install without Pro could show (`leftWithTheCheck`). Written before the change, red at that commit, but
//  for the tests named as guards.
//

import Combine
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290NoProTests: XCTestCase {

    /// The two states there are while every install has Pro: as each is made, and as one that bought it is.
    private static let states: [ProEntitlements.Status] = [.earlyAccess, .pro]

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
        for status in Self.states {
            let phone = makePhone(ProEntitlements(resolvedAs: status))
            let screen = try layOut(home(phone))
            defer { screen.close() }
            let up = await settles { screen.recorder.shown.contains("Settings") && screen.recorder.actions[HomeView.armAction] != nil }
            XCTAssertTrue(up, "\(status): a control: Home is there: \(screen.recorder.shown)")
            try await Task.sleep(for: .milliseconds(300))
            assertNothingOfPro(screen, "Home, \(status)")
        }
    }

    /// In the moment before the check for Pro has answered, Home shows the iCloud line it shows afterwards. Red: "Checking Pro
    /// status…" in its place.
    func testBeforeTheCheckHasAnsweredHomeShowsWhatItShowsAfterwards() async throws {
        for backupOn in [true, false] {
            let entitlements = ProEntitlements.unresolvedForTesting()
            let phone = makePhone(entitlements) { $0.cloudBackup = backupOn }
            let screen = try layOut(home(phone))
            defer { screen.close() }
            func line() -> String {
                backupOn ? HomeView.iCloudRow(phone.cloud.accountState, verified: false, newEventsBound: false)
                    : MonitoringEngine.backupOffNotice
            }
            let before = await settles { screen.recorder.shown.contains(line()) }
            XCTAssertTrue(before, "backup on \(backupOn), before: \(line()) in \(screen.recorder.shown)")
            XCTAssertFalse(entitlements.hasResolved, "a control: not answered yet")
            assertNothingOfPro(screen, "backup on \(backupOn), before")
            entitlements.resolveForTesting(as: .earlyAccess)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(screen.recorder.shown.contains(line()), "backup on \(backupOn), after: \(screen.recorder.shown)")
            assertNothingOfPro(screen, "backup on \(backupOn), after")
        }
    }

    /// Settings' overview and its pages, with every control that was Pro's in use and with the settings of a new install, in each
    /// response. Red: the row "Malinois Pro", the collar beside five controls, which VoiceOver read as "Pro", and two captions
    /// on Tripwire Response.
    func testSettingsShowsNothingOfPro() throws {
        for status in Self.states {
            for page in SettingsPage.allCases {
                for mode in page == .response ? ResponseMode.allCases : [.alert] {
                    for allOn in [true, false] {
                        let shown = try settingsShownOnScreen(page, status: status) {
                            if allOn { Self.everythingOn($0) }
                            $0.responseMode = mode
                        }
                        XCTAssertTrue(shown.contains(page.mark), "a control: \(page) is on screen")
                        XCTAssertEqual(shown.filter(Self.speaksOfPro), [], "\(page), \(mode), \(status), all on \(allOn)")
                    }
                }
            }
        }
    }

    /// The first run, from Welcome over a new PIN to Home: the iCloud step comes with backup on, in the same words without "With
    /// Pro,", and nothing else comes before Home, with backup on or off. Red: the step's first words. The order is a guard.
    func testTheFirstRunGoesOnAsBeforeAndSaysNothingOfPro() async throws {
        try KeychainTestEntitlement.require()
        let seen = OnboardingState.hasSeenTrialWelcome
        defer {
            OnboardingState.hasSeenTrialWelcome = seen
            KeychainService.wipeStalePINData()
        }
        for status in Self.states {
            for backupOn in [true, false] {
                let what = "\(status), backup on \(backupOn)"
                KeychainService.wipeStalePINData()
                UserDefaults.standard.removeObject(forKey: "com.malinois.setupCompleted")   // KeychainService's setup flag
                OnboardingState.hasSeenTrialWelcome = false
                let phone = makePhone(ProEntitlements(resolvedAs: status), enrollment: try Self.neverVerified()) {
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
    }

    /// The arming screen, Test Sensors and the Event Log, with every tripwire on: none of the texts that only an install without Pro
    /// could show. A guard: it was so before.
    func testTheArmingScreenTestSensorsAndTheLogShowNothingOfPro() async throws {
        for status in Self.states {
            let phone = makePhone(ProEntitlements(resolvedAs: status))
            let at = Date()
            phone.store.add(Event(startDate: at, endDate: at, triggeredSensors: [.motion]))
            let log = try layOut(NavigationStack { EventLogView() }.modifier(Objects(phone: phone)))
            let listed = await settles { !log.recorder.shown.isEmpty }
            XCTAssertTrue(listed, "\(status): a control: the log says something")
            try await Task.sleep(for: .milliseconds(300))
            assertNothingOfPro(log, "the log, \(status)")
            log.close()

            let test = try layOut(DryRunView().modifier(Objects(phone: phone)))
            let testing = await settles { phone.engine.dryRunActive }
            XCTAssertTrue(testing, "\(status): a control: the test runs")
            try await Task.sleep(for: .milliseconds(300))
            assertNothingOfPro(test, "Test Sensors, \(status)")
            test.close()
            let ended = await settles { !phone.engine.dryRunActive }
            XCTAssertTrue(ended, "\(status): a control: the test has ended")

            phone.engine.beginArming()
            let arming = try layOut(ArmingView().modifier(Objects(phone: phone)))
            let armed = await settles { arming.recorder.shown.contains(ArmCheck.heading) }
            XCTAssertTrue(armed, "\(status): a control: the arming list: \(arming.recorder.shown)")
            assertNothingOfPro(arming, "arming, \(status)")
            arming.close()
            phone.engine.cancelArming()
        }
    }

    // MARK: - Somebody who bought Pro, through the check itself

    /// The App Store's answer on a purchase, given when the test says; until then it says nothing, as offline or on a slow start.
    private struct AppStore: Sendable {
        let answers = TestFlag()
        let knowsAPurchase = TestFlag()

        @Sendable func answer() async -> Bool {
            while !answers.value { try? await Task.sleep(for: .milliseconds(5)) }
            return knowsAPurchase.value
        }
    }

    /// The check as a start of Malinois makes it on the phone of somebody who bought Pro, the App Store silent so far.
    private func aBuyersStart() async -> (ProEntitlements, AppStore, Task<Void, Never>) {
        let entitlements = ProEntitlements.unresolvedForTesting(), store = AppStore()
        store.knowsAPurchase.value = true
        entitlements.purchaseCheckForTesting = { await store.answer() }
        let check = Task { await entitlements.refresh() }
        let answered = await settles { entitlements.hasResolved }
        XCTAssertTrue(answered, "the check waits for the App Store")
        return (entitlements, store, check)
    }

    /// What Pro stands for, on this phone with everything on.
    private func assertHasAllOfMalinois(_ phone: Phone, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let pro = phone.entitlements.proActive, settings = phone.settings
        XCTAssertTrue(pro, what, file: file, line: line)
        XCTAssertEqual(settings.effectiveEnabledSensors(pro: pro), settings.enabledSensors, "\(what): the tripwires", file: file, line: line)
        XCTAssertEqual(settings.effectiveCameraPosition(pro: pro), .both, "\(what): both cameras", file: file, line: line)
        XCTAssertEqual(settings.effectiveCaptureMode(pro: pro), .untilClear, "\(what): the longest clip", file: file, line: line)
        XCTAssertTrue(settings.notifyOtherDevicesEffective(pro: pro), "\(what): the other devices' alerts", file: file, line: line)
        XCTAssertTrue(phone.engine.cloudAllowed, "\(what): uploads", file: file, line: line)
        XCTAssertFalse(phone.engine.armingBlockedByEntitlementCheck, "\(what): ARM waits", file: file, line: line)
    }

    /// A buyer's start: all of Malinois is there and ARM works before the App Store has said a word, and its answer, whenever it
    /// comes, changes nothing on Home and leaves nothing in the log. A guard, but for Home's badge.
    func testABuyersStartWaitsForNothingAndTheAnswerChangesNothing() async throws {
        defer { KeychainService.clearEarlyAccessMemberForTesting() }
        let (entitlements, store, check) = await aBuyersStart()
        let phone = makePhone(entitlements)
        let screen = try layOut(home(phone))
        defer { screen.close() }
        let up = await settles { screen.recorder.actions[HomeView.armAction] != nil && screen.recorder.shown.contains("Settings") }
        XCTAssertTrue(up, "a control: Home is there: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(500))
        assertHasAllOfMalinois(phone, "before the App Store has answered")
        assertNothingOfPro(screen, "before the App Store has answered")
        let shown = screen.recorder.shown.sorted(), log = phone.store.events.count

        store.answers.value = true
        await check.value
        XCTAssertEqual(entitlements.status, .pro, "a control: the purchase counts")
        try await Task.sleep(for: .milliseconds(500))
        assertHasAllOfMalinois(phone, "once it has")
        assertNothingOfPro(screen, "once it has")
        XCTAssertEqual(screen.recorder.shown.sorted(), shown, "Home is as it was")
        XCTAssertEqual(phone.store.events.count, log, "nothing in the log")
    }

    /// A buyer arms before the App Store has answered: the armed session has all of Malinois, and goes on as it is when the
    /// answer comes during its countdown. A guard.
    func testABuyerCanArmBeforeTheAppStoreAnswers() async {
        defer { KeychainService.clearEarlyAccessMemberForTesting() }
        let (entitlements, store, check) = await aBuyersStart()
        let phone = makePhone(entitlements)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "ARM works before the App Store has answered")
        XCTAssertTrue(phone.engine.armedPro, "with all of Malinois")
        store.answers.value = true
        await check.value
        XCTAssertEqual(entitlements.status, .pro, "a control: the purchase counts")
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(phone.engine.state, .arming, "it goes on")
        XCTAssertTrue(phone.engine.armedPro, "with all of Malinois still")
        phone.engine.cancelArming()
    }

    /// The App Store no longer knows the purchase: money given back, another Apple Account, or a product it can't find. At no
    /// moment, from the first start on, is anything taken away. A guard.
    func testAPurchaseTheAppStoreNoLongerKnowsTakesNothingAway() async {
        defer { KeychainService.clearEarlyAccessMemberForTesting() }
        let (entitlements, store, check) = await aBuyersStart()
        let phone = makePhone(entitlements)
        var states: [ProEntitlements.Status] = []
        let watch = entitlements.$status.sink { states.append($0) }
        defer { watch.cancel() }
        store.answers.value = true
        await check.value
        XCTAssertEqual(entitlements.status, .pro, "a control: the purchase counts")
        store.knowsAPurchase.value = false
        await entitlements.refresh()
        XCTAssertEqual(entitlements.status, .earlyAccess, "as every install")
        assertHasAllOfMalinois(phone, "without the purchase")
        XCTAssertTrue(states.allSatisfy { $0 == .pro || $0 == .earlyAccess }, "at every moment: \(states)")
    }

    // MARK: - The states, and what is left in the code

    /// While every install has Pro there is no other state, whatever an iPhone has stored, and Pro is on in both, so nobody loses
    /// anything, somebody who bought it included. A guard.
    func testEveryInstallHasAllOfMalinois() {
        XCTAssertTrue(ProEntitlements.earlyAccessProgramOpen)
        let now = Date()
        for member in [true, false] {
            for start in [nil, now, now.addingTimeInterval(-400 * 86_400)] {
                for purchased in [true, false] {
                    let status = ProEntitlements.resolvedStatus(purchased: purchased, member: member,
                                                                programOpen: ProEntitlements.earlyAccessProgramOpen,
                                                                trialStart: start, now: now)
                    XCTAssertEqual(status, purchased ? .pro : .earlyAccess, "member \(member), start \(String(describing: start))")
                    XCTAssertTrue(ProEntitlements(resolvedAs: status).proActive)
                }
            }
        }
    }

    /// The texts left in the code that name Pro, by file and beginning: each is shown only by an install without Pro, or in a trial,
    /// and there is neither. They go with the check itself, in a later release.
    private static let leftWithTheCheck: [String: [String]] = [
        "ProEntitlements.swift": ["Malinois Pro trial ended", "Your device is still protected. Local detection"],
        "SettingsFacts.swift": ["Sound and Vision need Pro", "Sound needs Pro", "Vision needs Pro", "Both needs Pro",
                                "Long clips need Pro", "Backup is Pro"],
        "DryRunView.swift": ["PRO", "The \\(sensor.displayName.lowercased()) tripwire is a Pro feature."],
        "EventLogView.swift": ["iCloud backup is Pro - "],
        "HomeView.swift": ["iCloud backup is Pro - Malinois uploads no evidence", "Your only enabled tripwire is audio, which is Pro"],
        "OnboardingViews.swift": ["the trial welcome", "Malinois Pro is active", "Malinois Pro is free for Early-Access installs",
                                  "Your \\(ProEntitlements.trialDays)-day Pro trial has started", "You own Pro",
                                  "This device has already used its Pro trial.", "Included during the trial", "Included with Pro",
                                  "Nothing expires and there's nothing to renew. If Pro", "When the trial ends",
                                  "Your device is still fully protected:"],
        "SettingsCapture.swift": ["“Both” cameras and 5-second / until-clear clips are Pro."],
        "SettingsICloud.swift": ["iCloud backup and cross-device alerts are Pro.", "Freeing up iCloud space is Pro."],
        "SettingsShared.swift": ["PRO"],
        "SettingsTripwires.swift": ["On, but not running - "]
    ]

    /// No other text in the apps' code names Pro, a trial or a purchase, so what a screen does not tell a test is asked too. Red:
    /// Home's badge, Settings' row and marks, the purchase screen, the first run's step and Settings' two captions.
    func testOnlyTheTextsLeftWithTheCheckNamePro() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var files = 0
        var found: [String: [String]] = [:]
        for folder in ["Malinois", "MalinoisNotificationService", "MalinoisWatch", "MalinoisWatchNotificationService"] {
            let there = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in there where file.pathExtension == "swift" {
                files += 1
                let texts = Self.texts(in: try String(contentsOf: file, encoding: .utf8)).filter(Self.namesPro)
                if !texts.isEmpty { found[file.lastPathComponent, default: []] += texts }
            }
        }
        XCTAssertGreaterThan(files, 100, "a control: the apps' code was found")
        for (file, texts) in found.sorted(by: { $0.key < $1.key }) {
            let left = Self.leftWithTheCheck[file] ?? []
            for text in texts { XCTAssertTrue(left.contains(where: text.hasPrefix), "\(file): \(text)") }
        }
        for (file, starts) in Self.leftWithTheCheck {   // a text gone from the code goes from the list too
            for start in starts { XCTAssertTrue(found[file]?.contains { $0.hasPrefix(start) } == true, "no longer in \(file): \(start)") }
        }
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
        let entitlements: ProEntitlements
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

    private func makePhone(_ entitlements: ProEntitlements, enrollment: CloudEnrollment = .shared,
                           _ configure: (AppSettings) -> Void = { _ in }) -> Phone {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        Self.everythingOn(settings)
        configure(settings)
        let store = EventStore(), cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountStatusForTesting = .noAccount
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Phone(engine: engine, store: store, settings: settings, cloud: cloud, entitlements: entitlements)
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
                .environmentObject(phone.store).environmentObject(phone.entitlements).environmentObject(CameraController())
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
