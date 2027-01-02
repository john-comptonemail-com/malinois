//
//  Item278SettingsChangesTests.swift
//  MalinoisTests
//
//  BACKLOG 278, step 2 (docs/design/1.17/settings/design.md, Appendix B): Settings makes four changes that iCloud or iOS
//  answers later: Verify iCloud access, iCloud backup off, Cross-device alerts, and "Free up iCloud space". Each was
//  known only to the Settings that began it, so closing Settings lost its result and let it be started again, and a
//  clean-up could be started twice without closing anything. The engine keeps them now: each goes on, once, and its
//  result waits until it has been on screen. A change of the alerts that lands after Settings has closed is on the
//  record at once, where it waited for the next arm or the next closing. Written before the change, red at that commit;
//  the tests named as guards pass on both sides.
//

import CloudKit
import SwiftUI
import UserNotifications
import XCTest
@testable import Malinois

/// Settings opened and closed as Home's sheet does it, each opening a new Settings with a recorder of its own, in one
/// window tall enough for every row.
@MainActor
final class SettingsVisits {

    /// The Settings now open, by its recorder; nil while Settings is closed.
    @MainActor
    final class Visit: ObservableObject {
        @Published var recorder: OnScreenRecorder?
        /// How tall the open Settings is: a short one leaves the parts further down off the screen.
        var height: CGFloat = 12_000
        var width: CGFloat = 402
        var textSize = DynamicTypeSize.large
        /// Malinois in front, or behind its privacy cover (`.inactive`).
        @Published var phase = ScenePhase.active
    }

    private struct Screen: View {
        @ObservedObject var visit: Visit

        var body: some View {
            VStack(spacing: 0) {
                if let recorder = visit.recorder {
                    SettingsView()
                        .environment(\.onScreenRecorder, recorder)
                        .dynamicTypeSize(visit.textSize)
                        .environment(\.scenePhase, visit.phase)
                        .frame(width: visit.width, height: visit.height)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private let visit = Visit()
    private let engine: MonitoringEngine
    private let window: UIWindow

    /// `exporter`: what the signing key's row reads; none, as in the app of an iPhone that signs nothing.
    init(_ phone: Item265Phone, exporter: EvidenceExporter? = nil) throws {
        engine = phone.engine
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 12_000)
        let host = UIHostingController(rootView: Screen(visit: visit)
            .environmentObject(phone.settings).environmentObject(phone.cloud)
            .environmentObject(phone.engine)
            .environmentObject(phone.store).environmentObject(CameraController())
            .environment(\.evidenceExporter, exporter))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
    }

    /// Opens Settings on `page`, and answers what it reports.
    func open(_ page: SettingsPage = .iCloud) async throws -> OnScreenRecorder {
        try await open(page, height: 12_000)
    }

    /// Opens Settings on the overview, its iCloud page closed.
    func openWithICloudOffScreen() async throws -> OnScreenRecorder { try await open(.overview) }

    /// Opens Settings on `page`, `height` tall and `width` wide, at `textSize`, and answers what it reports.
    func open(_ page: SettingsPage, height: CGFloat, width: CGFloat = 402,
              textSize: DynamicTypeSize = .large) async throws -> OnScreenRecorder {
        let recorder = OnScreenRecorder()
        visit.height = height
        visit.width = width
        visit.textSize = textSize
        visit.recorder = recorder
        try await openSettingsPage(page, in: recorder)
        // Settings reads iOS's notifications where nothing has yet: over by now, so it doesn't write over what a test sets.
        _ = await Item265Rig.waitUntil(timeout: 5) { self.engine.notificationsRead }
        return recorder
    }

    /// Whether Malinois is in front, as Settings reads it.
    var phase: ScenePhase {
        get { visit.phase }
        set { visit.phase = newValue }
    }

    /// Closes Settings, and waits until it has gone.
    func close(file: StaticString = #filePath, line: UInt = #line) async {
        guard let closing = visit.recorder else { return }
        visit.recorder = nil
        let gone = await Item265Rig.waitUntil(timeout: 5) {
            SettingsPage.allCases.allSatisfy { !closing.shown.contains($0.mark) }
        }
        XCTAssertTrue(gone, "Settings closed", file: file, line: line)
    }

    /// The button of the open screen that opens a menu: the arming delay's, the overview's only one.
    var menuButton: UIButton? {
        views(window).lazy.compactMap { $0 as? UIButton }.first { $0.menu != nil || $0.showsMenuAsPrimaryAction }
    }

    /// iOS's own question over the open screen, once it stands.
    var question: UIAlertController? {
        var over = window.rootViewController?.presentedViewController
        while let next = over?.presentedViewController { over = next }
        return (over as? UIAlertController).flatMap { $0.isBeingDismissed || $0.isBeingPresented ? nil : $0 }
    }

    /// Answers the question with its button `title`, as a finger does: the question goes, and then what the button does.
    func choose(_ title: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let question = try XCTUnwrap(question, "no question", file: file, line: line)
        let button = try XCTUnwrap(question.actions.first { $0.title == title }, "no \(title)", file: file, line: line)
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let does = try XCTUnwrap(button.value(forKey: "handler"), "it does nothing", file: file, line: line)
        question.dismiss(animated: false) { unsafeBitCast(does as AnyObject, to: Handler.self)(button) }
    }

    /// Every text that UIKit draws in this app now, an open menu's included.
    var labels: [UILabel] {
        (window.windowScene?.windows ?? []).flatMap(views).compactMap { $0 as? UILabel }.filter { $0.text?.isEmpty == false }
    }

    private func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }

    /// Takes the window down at the test's end.
    func end() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

/// Settings as the owner has it: opened from Home through the PIN, over Home, and closed by Done or by Malinois leaving the
/// screen. What Home does when it closes, Home does here, and no test in its place (mythos-117-15 and -16).
@MainActor
final class SettingsFromHome {
    private final class Phase: ObservableObject { @Published var value = ScenePhase.active { didSet { IOSNotices.send(value, after: oldValue) } } }

    private struct Screen<Content: View>: View {
        @ObservedObject var phase: Phase
        let content: Content

        var body: some View { content.environment(\.scenePhase, phase.value) }
    }

    private static let pin = "4821"

    /// What Home reports, and Settings over it.
    let recorder = OnScreenRecorder()
    private let current = Phase()
    private let engine: MonitoringEngine
    private let window: UIWindow
    private let host: UIViewController

    /// Home on `phone`, in a window tall enough for a page of Settings. It skips where the test's app has no Keychain, since
    /// Settings asks for a PIN.
    init(_ phone: Item265Phone) throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN(Self.pin))
        phone.engine.cloudFetchForTesting = { _ in ([], true) }   // Home's pulls read nothing
        engine = phone.engine
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 2_000)
        host = UIHostingController(rootView: Screen(phase: current, content: HomeView()
            .environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.cloud)
            .environmentObject(phone.store).environmentObject(CameraController())
            .environment(\.onScreenRecorder, recorder)))
        window.rootViewController = host
        window.isHidden = false
    }

    /// Opens Settings on `page`: Home's button, then the PIN. It waits until Settings has finished sliding up, since one told to
    /// close before that begins to close only afterwards.
    func open(_ page: SettingsPage) async throws {
        await press(HomeView.settingsAction)
        for digit in Self.pin.map(String.init) { await press("PIN key " + digit) }
        if recorder.actions["PIN key ✓"] != nil { await press("PIN key ✓") }
        try await openSettingsPage(page, in: recorder)
        let up = await Item265Rig.waitUntil(timeout: 5) { self.host.presentedViewController?.isBeingPresented == false }
        XCTAssertTrue(up, "Settings has slid up")
    }

    /// Done on `page`, and Settings gone.
    func done(on page: SettingsPage, file: StaticString = #filePath, line: UInt = #line) async {
        await press(page.doneAction, file: file, line: line)
        await hasClosed(file: file, line: line)
    }

    /// Malinois in front, behind its privacy cover, or off the screen, as Home reads it. The test's app itself stays in front.
    var phase: ScenePhase {
        get { current.value }
        set { current.value = newValue }
    }

    /// Whether Settings is on its way out: told to close, and not gone.
    var isClosing: Bool { host.presentedViewController?.isBeingDismissed == true }

    /// Slows what slides in this window to a tenth, so that a test can do something while Settings closes.
    var slidesSlowly: Bool {
        get { window.layer.speed < 1 }
        set { window.layer.speed = newValue ? 0.1 : 1 }
    }

    /// Whether Settings has gone, page and all.
    private var isGone: Bool {
        host.presentedViewController == nil && SettingsPage.allCases.allSatisfy { !recorder.shown.contains($0.mark) }
    }

    /// Waits until Settings has gone, page and all.
    func hasClosed(file: StaticString = #filePath, line: UInt = #line) async {
        let gone = await Item265Rig.waitUntil(timeout: 5) { self.isGone }
        XCTAssertTrue(gone, "Settings has closed: \(recorder.shown)", file: file, line: line)
    }

    /// Presses `label` once it is offered.
    func press(_ label: String, file: StaticString = #filePath, line: UInt = #line) async {
        let offered = await Item265Rig.waitUntil(timeout: 5) { self.recorder.actions[label] != nil }
        XCTAssertTrue(offered, "no \"\(label)\" to press: \(recorder.actions.keys.sorted())", file: file, line: line)
        recorder.actions[label]?()
        try? await Task.sleep(for: .milliseconds(50))
    }

    /// Takes Home down at the test's end, and the PIN with it: from a teardown block, since it waits. Settings that a test left
    /// open is closed first, and Home's record of it written, which comes a moment later and would otherwise land in the next
    /// test: "alerts off" was then no change there, and that test failed.
    func end() async {
        slidesSlowly = false
        if host.presentedViewController != nil {
            host.dismiss(animated: false)
            await Item265Rig.waitUntil(timeout: 5) { self.isGone && !self.engine.settingsChanges.settingsOpen }
            try? await Task.sleep(for: .milliseconds(100))
        }
        window.isHidden = true
        window.rootViewController = nil
        KeychainService.wipeStalePINData()
    }
}

@MainActor
final class Item278SettingsChangesTests: XCTestCase {

    private static let freeUp = "Free up iCloud space…"
    private static let sixMonths = "Older than 6 months: Delete full-resolution photos and clips from iCloud?"
    private static let deleting = "Deleting…"
    private static let deletedThree = "Deleted full media from 3 event(s)."
    private static let verifying = "Verifying…"
    private static let backupStillOn = "iCloud backup is still on: turning it off needs Face ID, Touch ID or your passcode, "
        + "with Guided Access ended."
    private static let alertsNotConfirmed = "iCloud could not confirm the change. Your local preference is unchanged; retry "
        + "after verifying iCloud access and ending Guided Access. Turning alerts off requires device authentication. A "
        + "failed cloud request may have changed some subscriptions."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278Changes")
    }

    override func tearDown() {
        NotificationPermission.statusForTesting = nil
        NotificationPermission.requestForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - "Free up iCloud space"

    /// A clean-up under way can't be started again, in the same Settings or in one opened later: the button is greyed,
    /// "Deleting…" stands beside it, and iCloud is asked once. Its result then shows, and the button is ready again.
    /// Red: a second clean-up began beside the first.
    func testACleanUpUnderWayCannotBeStartedAgain() async throws {
        let answer = Item265Gate()
        defer { answer.open() }
        let (phone, asked) = try await cleanUpPhone(answer)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let first = try await settings.open()
        await startACleanUp(in: first)
        let underWay = await Item265Rig.waitUntil(timeout: 5) {
            answer.waiting && first.shown.contains(Self.deleting)
                && first.shown.contains(SettingsView.freeUpReport(available: false))
        }
        XCTAssertTrue(underWay, "under way, Settings says so, and its button is greyed: \(first.shown)")
        let greyed = await Item265Rig.waitUntil(timeout: 5) { first.actions[Self.freeUp] == nil }
        XCTAssertTrue(greyed, "greyed, the button does nothing")
        phone.engine.startCleanUp(monthsOld: 6)   // nor would a choice, were the question still up
        await settle()
        XCTAssertEqual(asked.count, 1, "not started again in the same Settings")

        await settings.close()
        let second = try await settings.open()
        let stillSaid = await Item265Rig.waitUntil(timeout: 5) {
            second.shown.contains(Self.deleting) && second.shown.contains(SettingsView.freeUpReport(available: false))
        }
        XCTAssertTrue(stillSaid, "a Settings opened later says it is still under way: \(second.shown)")
        XCTAssertNil(second.actions[Self.freeUp], "greyed there too")
        phone.engine.startCleanUp(monthsOld: 6)
        await settle()
        XCTAssertEqual(asked.count, 1, "nor in one opened later")

        answer.open()
        let ended = await Item265Rig.waitUntil(timeout: 5) {
            second.shown.contains(Self.deletedThree) && !second.shown.contains(Self.deleting)
                && second.shown.contains(SettingsView.freeUpReport(available: true))
        }
        XCTAssertTrue(ended, "its result in place of \"Deleting…\", and the button ready again: \(second.shown)")
    }

    /// iOS's own question has four choices, and each deletes from the age that it names. What is deleted there is gone for good. The other tests choose through what the
    /// screen tells them, which knows two of the four and is no button. A guard (BACKLOG 289, what no test held).
    func testEachChoiceInTheQuestionItselfDeletesFromTheAgeItNames() async throws {
        let phone = try await Item265Rig.phone { $0.cloudRetention = .manual }
        CloudEnrollment.sharedForTesting = phone.enrollment
        let today = Date(), id = UUID()
        var from: [Date] = [], deletions = 0
        phone.cloud.retentionAccessForTesting = CloudExfiltrator.RetentionAccess(
            serverDate: { type in type == CloudExfiltrator.stateRecordTypeV2 ? today : nil },
            mediaEvents: { date, type in
                guard type == CloudExfiltrator.metaRecordTypeV2 else { return ([], true) }
                from.append(date)
                return ([id], true)
            },
            beatRecords: { _, _ in [:] },
            delete: { records in
                deletions += 1
                return .deletedAll(records)
            })
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        for (number, months) in [1, 3, 6, 12].enumerated() {
            await press(Self.freeUp, in: open)
            let asked = await Item265Rig.waitUntil(timeout: 5) { settings.question?.actions.count == 5 }
            XCTAssertTrue(asked, "the question: \(settings.question?.actions.compactMap(\.title) ?? [])")
            XCTAssertEqual(settings.question?.actions.compactMap(\.title).filter { $0 != "Cancel" },
                           ["Older than 1 month", "Older than 3 months", "Older than 6 months", "Older than 12 months"])
            XCTAssertEqual(deletions, number, "nothing is deleted before a choice")
            try settings.choose("Older than \(months) month\(months == 1 ? "" : "s")")
            func entries() -> [Int] { phone.store.events.reversed().compactMap { $0.stateChange.flatMap(Event.iCloudMediaPurged(kind:))?.months } }
            let written = await Item265Rig.waitUntil(timeout: 5) { entries().count == number + 1 && !phone.engine.settingsChanges.isRunning(.cleanUp) }
            XCTAssertTrue(written, "its entry: \(entries())")
            XCTAssertEqual(entries().last, months, "the entry names the age chosen")
            let days = try XCTUnwrap(from.last, "iCloud was asked").distance(to: today) / 86_400
            XCTAssertEqual(days / 30.44, Double(months), accuracy: 0.15, "and so old is what goes")
            let gone = await Item265Rig.waitUntil(timeout: 5) { settings.question == nil }
            XCTAssertTrue(gone, "the question is answered")
        }
    }

    /// A clean-up that ends after Settings has closed has its result in the next Settings, once: the one after has none.
    /// Red: the result was lost with the Settings that began it.
    func testACleanUpsResultWaitsForTheNextSettings() async throws {
        let answer = Item265Gate()
        defer { answer.open() }
        let (phone, _) = try await cleanUpPhone(answer)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        try await startACleanUpAndClose(settings, answer)
        await end(answer, theCleanUpOf: phone)

        let next = try await settings.open()
        let said = await Item265Rig.waitUntil(timeout: 5) { next.shown.contains(Self.deletedThree) }
        XCTAssertTrue(said, "the result waited: \(next.shown)")
        await settings.close()

        let after = try await settings.open()
        await settle()
        XCTAssertFalse(after.shown.contains(Self.deletedThree), "seen once, it has gone: \(after.shown)")
    }

    /// A result that a Settings had, but never showed, waits for the next: here its iCloud page stayed closed.
    /// Red: lost with the Settings that began the clean-up.
    func testAResultThatWasNeverOnScreenWaits() async throws {
        let answer = Item265Gate()
        defer { answer.open() }
        let (phone, _) = try await cleanUpPhone(answer)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        try await startACleanUpAndClose(settings, answer)

        let short = try await settings.openWithICloudOffScreen()
        await end(answer, theCleanUpOf: phone)
        XCTAssertFalse(short.shown.contains(SettingsPage.iCloud.mark), "a control, the iCloud page closed: \(short.shown)")
        await settings.close()

        let next = try await settings.open()
        let said = await Item265Rig.waitUntil(timeout: 5) { next.shown.contains(Self.deletedThree) }
        XCTAssertTrue(said, "the result still waits: \(next.shown)")
    }

    // MARK: - Verify iCloud access

    /// A Verify left running goes on: a Settings opened later says so, and has its answer. Red: it offered Verify again,
    /// and the answer was lost.
    func testAVerifyLeftRunningIsStillKnownAndAnswered() async throws {
        let lookup = Item265Gate()
        defer { lookup.open() }
        let phone = try await phoneWithNoAccount(lookup)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        try await startAVerifyAndClose(settings, lookup)

        let next = try await settings.open()
        await settle()
        XCTAssertTrue(next.shown.contains(Self.verifying), "still under way: \(next.shown)")
        XCTAssertFalse(next.shown.contains(SettingsView.verifyAction), "not offered again: \(next.shown)")
        lookup.open()
        let said = await Item265Rig.waitUntil(timeout: 5) {
            next.shown.contains(FirstRunVerification.noAccountLine) && next.shown.contains(SettingsView.verifyAction)
        }
        XCTAssertTrue(said, "its answer, and Verify offered again: \(next.shown)")
    }

    /// The no-account line is said of the account as it was: one that waits while Settings is closed goes once iCloud has
    /// an account again. A guard: passes at red, where nothing waited.
    func testAWaitingNoAccountLineGoesOnceTheAccountIsBack() async throws {
        let lookup = Item265Gate()
        defer { lookup.open() }
        let phone = try await phoneWithNoAccount(lookup)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        try await startAVerifyAndClose(settings, lookup)
        lookup.open()
        await settle()   // the answer waits, Settings closed
        phone.cloud.accountIdentityForTesting = { "account-a" }
        phone.cloud.accountStatusForTesting = .available
        await phone.cloud.refreshAccountState()

        let next = try await settings.open()
        await settle()
        XCTAssertFalse(next.shown.contains(FirstRunVerification.noAccountLine), "\(next.shown)")
        XCTAssertTrue(next.shown.contains(SettingsView.verifyAction), "a control, the button's part shown: \(next.shown)")
    }

    // MARK: - iCloud backup off

    /// Turning backup off, left at the device check, can't be started again by a Settings opened later, which has its
    /// result. Red: the check was asked for twice.
    func testBackupOffLeftRunningIsAskedOnceAndAnswered() async throws {
        let check = Item265Gate()
        defer { check.open() }
        let asked = Count()
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let phone = try await Item265Rig.phone(enrollment: CloudEnrollment(file: file, authenticate: { _ in
            asked.count += 1
            await check.wait()
            return false   // declined
        }))
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let first = try await settings.open()
        await press(SettingsView.backupSwitchAction, in: first)
        let asking = await Item265Rig.waitUntil(timeout: 5) { check.waiting }
        XCTAssertTrue(asking, "the device check is up")
        await settings.close()

        let next = try await settings.open()
        await press(SettingsView.backupSwitchAction, in: next)
        await settle()
        XCTAssertEqual(asked.count, 1, "not asked for again")
        check.open()
        let said = await Item265Rig.waitUntil(timeout: 5) { next.shown.contains(Self.backupStillOn) }
        XCTAssertTrue(said, "its result: \(next.shown)")
        XCTAssertTrue(phone.settings.cloudBackup, "backup is still on")
    }

    // MARK: - Cross-device alerts

    /// A change of the alerts left running can't be started again by a Settings opened later, which has its result; the
    /// same change begun again takes that result away. Red: the owner was asked for notifications twice.
    func testAnAlertsChangeLeftRunningIsMadeOnceAndAnswered() async throws {
        let asked = Count()
        NotificationPermission.statusForTesting = { .notDetermined }
        NotificationPermission.requestForTesting = { asked.count += 1 }
        let phone = try await Item265Rig.phone { $0.notifyOtherDevices = false }
        let lookup = Item265Gate(), again = Item265Gate()
        defer {
            lookup.open()
            again.open()
        }
        phone.cloud.accountIdentityForTesting = {
            await lookup.wait()
            return nil   // the change can't be confirmed
        }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let first = try await settings.open()
        await press(SettingsView.alertsSwitchAction, in: first)
        let underWay = await Item265Rig.waitUntil(timeout: 5) { asked.count == 1 && lookup.waiting }
        XCTAssertTrue(underWay, "the change is under way")
        await settings.close()

        let next = try await settings.open()
        await press(SettingsView.alertsSwitchAction, in: next)
        await settle()
        XCTAssertEqual(asked.count, 1, "not begun again")
        lookup.open()
        let said = await Item265Rig.waitUntil(timeout: 5) { next.shown.contains(Self.alertsNotConfirmed) }
        XCTAssertTrue(said, "its result: \(next.shown)")
        XCTAssertFalse(phone.settings.notifyOtherDevices, "the switch as it was")

        phone.cloud.accountIdentityForTesting = {
            await again.wait()
            return nil
        }
        await press(SettingsView.alertsSwitchAction, in: next)
        let gone = await Item265Rig.waitUntil(timeout: 5) { again.waiting && !next.shown.contains(Self.alertsNotConfirmed) }
        XCTAssertTrue(gone, "begun again, the earlier result has gone: \(next.shown)")
    }

    /// Alerts turned off by a change that lands after Settings has closed are on the record at once: the log would
    /// otherwise not say so until the next arm, or the next time Settings closed. Red: nothing on the record.
    func testAlertsOffThatLandAfterSettingsClosedAreOnTheRecordAtOnce() async throws {
        let removal = Item265Gate()
        defer { removal.open() }
        let phone = try await phoneTurningTheAlertsOff(removal)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        try await turnTheAlertsOff(in: settings.open(), removal)
        await settings.close()
        removal.open()
        let landed = await Item265Rig.waitUntil(timeout: 5) { !phone.settings.notifyOtherDevices }
        XCTAssertTrue(landed, "the alerts are off")
        let recorded = await Item265Rig.waitUntil(timeout: 2) { self.alertsOffRecords(phone) == 1 }
        XCTAssertTrue(recorded, "on the record: \(phone.store.events.compactMap(\.stateChange))")
    }

    /// The same change landing in an armed session begun meanwhile is on the record then, and is none of that session's
    /// entries: it was begun while disarmed (ADR 0095). Red: nothing on the record.
    func testAlertsOffThatLandInALaterArmedSessionAreOnTheRecordOutsideIt() async throws {
        let removal = Item265Gate()
        defer { removal.open() }
        let phone = try await phoneTurningTheAlertsOff(removal)
        phone.settings.gracePeriodSeconds = 0
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        try await turnTheAlertsOff(in: settings.open(), removal)
        await settings.close()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed meanwhile")
        XCTAssertEqual(alertsOffRecords(phone), 0, "a control: not landed when the session began")
        removal.open()
        let recorded = await Item265Rig.waitUntil(timeout: 5) { self.alertsOffRecords(phone) == 1 }
        XCTAssertTrue(recorded, "on the record: \(phone.store.events.compactMap(\.stateChange))")
        XCTAssertEqual(phone.engine.state, .armed, "a control: the session is still live")
        let entry = phone.store.events.first { $0.stateChange == "settingOff.otherDeviceAlerts" }
        XCTAssertEqual(entry?.armedSession, Event.noArmedSession, "it names no armed session")
        phone.engine.disarm()
    }

    /// While Settings is open the record waits for its closing, as every protection setting's does (ADR 0019): a switch
    /// put back before then leaves none. A guard: passes at red.
    func testAlertsOffThatLandWhileSettingsIsOpenWaitForItsClosing() async throws {
        let removal = Item265Gate()
        defer { removal.open() }
        let phone = try await phoneTurningTheAlertsOff(removal)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        try await turnTheAlertsOff(in: settings.open(), removal)
        removal.open()
        let landed = await Item265Rig.waitUntil(timeout: 5) { !phone.settings.notifyOtherDevices }
        XCTAssertTrue(landed, "the alerts are off")
        await settle()
        XCTAssertEqual(alertsOffRecords(phone), 0, "not while Settings is open")
        await settings.close()
        phone.engine.recordProtectionChanges()   // as Home does when its Settings sheet closes
        XCTAssertEqual(alertsOffRecords(phone), 1, "once, at its closing")
    }

    // MARK: - Closed by Home (mythos-117-15 and -16)

    /// The same, with Settings opened from Home: Home itself puts it on the record, once, when Done has closed Settings. A
    /// guard: the test above records in Home's place, and would pass if Home no longer did.
    func testHomeRecordsAlertsOffThatLandedWhileSettingsWasOpen() async throws {
        let removal = Item265Gate()
        defer { removal.open() }
        let phone = try await phoneTurningTheAlertsOff(removal)
        let home = try SettingsFromHome(phone)
        addTeardownBlock { @MainActor in await home.end() }
        try await home.open(.iCloud)
        try await turnTheAlertsOff(in: home.recorder, removal)
        removal.open()
        let landed = await Item265Rig.waitUntil(timeout: 5) { !phone.settings.notifyOtherDevices }
        XCTAssertTrue(landed, "the alerts are off")
        await settle()
        XCTAssertEqual(alertsOffRecords(phone), 0, "not while Settings is open")
        await home.done(on: .iCloud)
        let recorded = await Item265Rig.waitUntil(timeout: 5) { self.alertsOffRecords(phone) > 0 }
        XCTAssertTrue(recorded, "on the record: \(phone.store.events.compactMap(\.stateChange))")
        await settle()
        XCTAssertEqual(alertsOffRecords(phone), 1, "once")
    }

    /// Malinois leaves the screen with Settings open: Home closes it, and what was changed is on the record before Malinois
    /// is back, once. Back in front, Settings is shut, and its button asks for the PIN. A guard, as far as a test goes: the
    /// test's app stays in front, so only a phone shows that iOS lets Home do this once Malinois is off the screen.
    func testLeavingTheScreenClosesSettingsAndHomeRecordsOnce() async throws {
        let phone = try await Item265Rig.phone { $0.enabledSensors = [.motion, .audio]; $0.gracePeriodSeconds = 15 }
        phone.engine.recordProtectionChanges()   // as they were before this visit
        let before = Set(phone.store.events.map(\.id))
        func recorded() -> [String] {
            phone.store.events.filter { !before.contains($0.id) }.compactMap(\.stateChange).filter { $0.hasPrefix("setting") }.sorted()
        }
        let home = try SettingsFromHome(phone)
        addTeardownBlock { @MainActor in await home.end() }
        try await home.open(.tripwires)
        phone.settings.enabledSensors.remove(.audio)   // as its switch does
        phone.settings.gracePeriodSeconds = 30
        await settle()
        XCTAssertEqual(recorded(), [], "not while Settings is open")
        home.phase = .background
        await home.hasClosed()
        let both = [Event.protectionChangeKind(SensorType.audio.rawValue, on: false), "settingSet.gracePeriod.30"].sorted()
        _ = await Item265Rig.waitUntil(timeout: 5) { recorded().count == both.count }
        XCTAssertEqual(recorded(), both, "on the record, Malinois not back yet")

        home.phase = .inactive   // as iOS brings it back
        await settle()
        home.phase = .active
        await settle()
        XCTAssertEqual(recorded(), both, "once")
        await home.press(HomeView.settingsAction)
        let asks = await Item265Rig.waitUntil(timeout: 5) { home.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(asks, "Settings asks for the PIN again: \(home.recorder.actions.keys.sorted())")
    }

    // MARK: - A failure while Settings closes (mythos-117-4)

    /// Malinois leaves the screen with a change under way, and Home closes Settings; the change fails, and Malinois is back in
    /// front, before Settings has gone. Nobody has read the line in it: the next Settings says so, at the iCloud page's top.
    /// Red: the closing Settings counted its line as seen, and it was lost.
    func testAFailureWhileHomeClosesSettingsWaits() async throws {
        let phone = try await phoneWithTheAlertsOff()
        let home = try SettingsFromHome(phone)
        addTeardownBlock { @MainActor in await home.end() }
        try await home.open(.iCloud)
        let answer = try await beginAnAlertsChangeThatFails(phone, in: home.recorder)
        defer { answer.open() }
        home.slidesSlowly = true
        home.phase = .background
        let closing = await Item265Rig.waitUntil(timeout: 5) { home.isClosing }
        guard closing else { return XCTFail("Home closes Settings") }
        home.phase = .inactive   // on its way back
        answer.open()
        let failed = await Item265Rig.waitUntil(timeout: 3) { home.recorder.shown.contains(Self.alertsNotConfirmed) }
        XCTAssertTrue(failed, "a control: the closing Settings has the line: \(home.recorder.shown)")
        home.phase = .active
        await settle()
        XCTAssertTrue(home.isClosing, "a control: in front again before Settings has gone")
        home.slidesSlowly = false
        await home.hasClosed()
        XCTAssertEqual(phone.engine.settingsChanges.unseenFailures, [Self.alertsNotConfirmed], "nobody has read it")

        try await home.open(.iCloud)
        let said = await Item265Rig.waitUntil(timeout: 5) {
            home.recorder.shown.contains(SettingsView.fixReport("Last change failed")) && home.recorder.shown.contains(Self.alertsNotConfirmed)
        }
        XCTAssertTrue(said, "the next Settings says so: \(home.recorder.shown)")
    }

    /// The same after Done, while Settings slides away; and in the next Settings the line counts as seen as ever, so the one
    /// after has it no more. Here Settings stays laid out after its Done, as nothing presented it, until the test takes it
    /// away. Red: the line that came after Done was lost.
    func testAFailureAfterDoneWaits() async throws {
        let phone = try await phoneWithTheAlertsOff()
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let first = try await settings.open()
        let answer = try await beginAnAlertsChangeThatFails(phone, in: first)
        defer { answer.open() }
        await press(SettingsPage.iCloud.doneAction, in: first)
        answer.open()
        let failed = await Item265Rig.waitUntil(timeout: 5) { first.shown.contains(Self.alertsNotConfirmed) }
        XCTAssertTrue(failed, "a control: the closing Settings has the line: \(first.shown)")
        await settle()
        await settings.close()
        XCTAssertEqual(phone.engine.settingsChanges.unseenFailures, [Self.alertsNotConfirmed], "nobody has read it")

        let next = try await settings.open()
        let said = await Item265Rig.waitUntil(timeout: 5) {
            next.shown.contains(SettingsView.fixReport("Last change failed")) && next.shown.contains(Self.alertsNotConfirmed)
        }
        XCTAssertTrue(said, "the next Settings says so: \(next.shown)")
        await settle()
        await settings.close()
        let after = try await settings.open()
        await settle()
        XCTAssertFalse(after.shown.contains(Self.alertsNotConfirmed), "read there, it has gone: \(after.shown)")
    }

    // MARK: - The notifications, read again after an answer (GPT-6-m2.13; gemini-4-neon-m2.4)

    /// After the alerts switch's change, and after the notifications row's Allow, Home's notifications line is read again.
    /// A guard: passes at red. It replaces the part of `Item248RoundM3Tests` that read Settings' source.
    func testSettingsReadsTheNotificationsAgainAfterEachAnswer() async throws {
        NotificationPermission.statusForTesting = { .notDetermined }
        NotificationPermission.requestForTesting = {}
        let phone = try await Item265Rig.phone { $0.notifyOtherDevices = false }
        await Item265Rig.launchReadIsOver(phone)   // the launch's own reading, which could land on what is set below
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        // Sounds off and never asked at once, which iOS can't say: only a new reading ends it.
        let unread = MonitoringEngine.NotificationFacts(soundsOff: true, authUndetermined: true)
        for action in [SettingsView.alertsSwitchAction, SettingsView.notificationsAllow] {
            await settle()
            phone.engine.setNotificationFactsForTesting(unread)
            await settle()
            XCTAssertEqual(phone.engine.notificationFacts, unread, "a control: nothing else reads them (\(action))")
            await press(action, in: open)
            let read = await Item265Rig.waitUntil(timeout: 5) { phone.engine.notificationFacts != unread }
            XCTAssertTrue(read, "read again after \(action)")
        }
    }

    // MARK: - Helpers

    @MainActor
    private final class Count { var count = 0 }

    /// Time for something that should not happen to happen.
    private func settle() async { try? await Task.sleep(for: .milliseconds(300)) }

    /// Presses `action` once `recorder`'s Settings offers it.
    private func press(_ action: String, in recorder: OnScreenRecorder,
                       file: StaticString = #filePath, line: UInt = #line) async {
        let offered = await Item265Rig.waitUntil(timeout: 5) { recorder.actions[action] != nil }
        XCTAssertTrue(offered, "\(action) offered: \(recorder.actions.keys.sorted())", file: file, line: line)
        recorder.actions[action]?()
    }

    /// A Pro phone that keeps iCloud's photos until told, with three old events there, whose deletion waits at `answer`;
    /// and how often iCloud was asked to delete.
    private func cleanUpPhone(_ answer: Item265Gate) async throws -> (Item265Phone, Count) {
        let phone = try await Item265Rig.phone { $0.cloudRetention = .manual }
        CloudEnrollment.sharedForTesting = phone.enrollment   // Settings reads the shared one: its button is greyed without verified access
        let ids = (0..<3).map { _ in UUID() }
        let asked = Count()
        phone.cloud.retentionAccessForTesting = CloudExfiltrator.RetentionAccess(
            serverDate: { type in type == CloudExfiltrator.stateRecordTypeV2 ? Date() : nil },
            mediaEvents: { _, type in (type == CloudExfiltrator.metaRecordTypeV2 ? ids : [], true) },
            beatRecords: { _, _ in [:] },
            delete: { records in
                asked.count += 1
                await answer.wait()
                return .deletedAll(records)
            })
        return (phone, asked)
    }

    /// The button and its question's "Older than 6 months".
    private func startACleanUp(in recorder: OnScreenRecorder) async {
        await press(Self.freeUp, in: recorder)
        await press(Self.sixMonths, in: recorder)
    }

    private func startACleanUpAndClose(_ settings: SettingsVisits, _ answer: Item265Gate) async throws {
        let first = try await settings.open()
        await startACleanUp(in: first)
        let underWay = await Item265Rig.waitUntil(timeout: 5) { answer.waiting }
        XCTAssertTrue(underWay, "the clean-up is under way")
        await settings.close()
    }

    /// iCloud answers: the clean-up ends, which its entry in the log shows.
    private func end(_ answer: Item265Gate, theCleanUpOf phone: Item265Phone) async {
        answer.open()
        let ended = await Item265Rig.waitUntil(timeout: 5) {
            phone.store.events.contains { $0.stateChange.flatMap(Event.iCloudMediaPurged(kind:)) != nil }
        }
        XCTAssertTrue(ended, "the clean-up ended")
        await settle()
    }

    /// A Pro phone never verified, signed out of iCloud, whose account lookups from now on wait at `lookup`.
    private func phoneWithNoAccount(_ lookup: Item265Gate) async throws -> Item265Phone {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let phone = try await Item265Rig.phone(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        phone.cloud.accountStatusForTesting = .noAccount
        await phone.cloud.refreshAccountState()
        phone.cloud.accountIdentityForTesting = {
            await lookup.wait()
            return nil
        }
        return phone
    }

    private func startAVerifyAndClose(_ settings: SettingsVisits, _ lookup: Item265Gate) async throws {
        let first = try await settings.open()
        await press(SettingsView.verifyAction, in: first)
        let underWay = await Item265Rig.waitUntil(timeout: 5) { lookup.waiting && first.shown.contains(Self.verifying) }
        XCTAssertTrue(underWay, "Verify is under way: \(first.shown)")
        await settings.close()
    }

    /// A verified Pro phone with the alerts on, whose removal of them waits at `removal`, then lands.
    private func phoneTurningTheAlertsOff(_ removal: Item265Gate) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone()
        phone.cloud.subscriptionRemovalForTesting = { _ in
            await removal.wait()
            return true
        }
        XCTAssertEqual(alertsOffRecords(phone), 0, "a control: none on the record yet")
        return phone
    }

    private func turnTheAlertsOff(in recorder: OnScreenRecorder, _ removal: Item265Gate) async throws {
        await press(SettingsView.alertsSwitchAction, in: recorder)
        let underWay = await Item265Rig.waitUntil(timeout: 5) { removal.waiting }
        XCTAssertTrue(underWay, "the alerts are being turned off")
    }

    /// A verified Pro phone with the alerts off, and iOS's leave to notify.
    private func phoneWithTheAlertsOff() async throws -> Item265Phone {
        NotificationPermission.statusForTesting = { .authorized }
        NotificationPermission.requestForTesting = {}
        return try await Item265Rig.phone { $0.notifyOtherDevices = false }
    }

    /// Turns the alerts on in `recorder`'s Settings, and answers with the gate at which iCloud's refusal waits.
    private func beginAnAlertsChangeThatFails(_ phone: Item265Phone, in recorder: OnScreenRecorder) async throws -> Item265Gate {
        await settle()   // Settings' own questions to iCloud are over, so the change's is the one that waits
        let answer = Item265Gate()
        phone.cloud.accountIdentityForTesting = {
            await answer.wait()
            throw CKError(.networkFailure)
        }
        await press(SettingsView.alertsSwitchAction, in: recorder)
        let underWay = await Item265Rig.waitUntil(timeout: 5) { answer.waiting && phone.engine.settingsChanges.isRunning(.alerts) }
        XCTAssertTrue(underWay, "a control: the change is under way")
        return answer
    }

    private func alertsOffRecords(_ phone: Item265Phone) -> Int {
        phone.store.events.filter { $0.stateChange == "settingOff.otherDeviceAlerts" }.count
    }
}
