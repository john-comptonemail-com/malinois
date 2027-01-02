//
//  Item278SettingsToFixTests.swift
//  MalinoisTests
//
//  BACKLOG 278, step 5: a page of Settings says everything its row warns of (docs/design/1.17/settings/design.md, "What a row
//  may say", RULED): iCloud and Security in a group at their top, the others beside the control; and a page is amber exactly
//  when its row is, with the one exception the owner approved, Siren mode's note on the clip settings. Written before the
//  change, red at that commit. The last test, on the pictures in a switch's row, came with 1.16.2's merge, before its fix too.
//

import AVFoundation
import CloudKit
import SwiftUI
import UserNotifications
import XCTest
@testable import Malinois

@MainActor
final class Item278SettingsToFixTests: XCTestCase {

    private static let howToChange = " You can change this under iOS Settings → Apps → Malinois."
    private static let alertsNotConfirmed = "iCloud could not confirm the change. Your local preference is unchanged; retry "
        + "after verifying iCloud access and ending Guided Access. Turning alerts off requires device authentication. A "
        + "failed cloud request may have changed some subscriptions."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278ToFix")
    }

    override func tearDown() {
        NotificationPermission.statusForTesting = nil
        NotificationPermission.requestForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - iCloud's group

    /// With another device seen, the iCloud page says at its top, above "Cloud access verified", each thing that is wrong,
    /// worst first, with what to do; never asked, with a button that asks iOS. Red: Settings said nothing of it.
    func testTheICloudPageSaysAtItsTopWhatIsWrong() async throws {
        var asked = 0
        NotificationPermission.statusForTesting = { .notDetermined }
        NotificationPermission.requestForTesting = { asked += 1 }
        let phone = try await verifiedPhone(anotherDevice: true)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await settle()

        phone.engine.setNotificationFactsForTesting(.init(authUndetermined: true))
        await expect(open, toFix: ["Notifications off"],
                     says: ["Alerts from your other devices can't be shown here until you allow notifications."])
        let button = try XCTUnwrap(open.actions[SettingsView.fixAllowAction], "its button")
        button()
        let asks = await Item265Rig.waitUntil(timeout: 5) { asked == 1 }
        XCTAssertTrue(asks, "iOS is asked")
        await settle()

        phone.engine.setNotificationFactsForTesting(.init(soundsOff: true))
        phone.engine.cloudCoordinator.noteRefusal(quota: true)
        await expect(open, toFix: ["iCloud full", "Alerts may be missed"],
                     says: [ArmCheck.iCloudFullLine, MonitoringEngine.soundsOffLine + Self.howToChange])
        let heading = try XCTUnwrap(open.frames["Cloud access verified"]), first = try XCTUnwrap(open.frames[ArmCheck.iCloudFullLine])
        let second = try XCTUnwrap(open.frames[MonitoringEngine.soundsOffLine + Self.howToChange])
        XCTAssertLessThan(first.maxY, second.minY + 1, "worst first")
        XCTAssertLessThan(second.maxY, heading.minY + 1, "at the top")
        XCTAssertNil(open.actions[SettingsView.fixAllowAction], "no button where iOS can't be asked again")
    }

    /// Under Guided Access iOS shows no question, and it could take the request for a refusal: neither the page's top nor the notifications row has Allow then, and the
    /// sentence says what to do. Once Guided Access has ended both are back (1.18's large review, G3-4). Red: both buttons were there.
    func testUnderGuidedAccessThePageHasNoAllow() async throws { try await noAllowUnderGuidedAccess(anotherDevice: true) }

    /// With this iPhone alone the page has no sentence at its top: the same one stands in grey under the row, while that has no Allow. Red: the button was there.
    func testUnderGuidedAccessTheRowSaysWhyWithOneIPhone() async throws { try await noAllowUnderGuidedAccess(anotherDevice: false) }

    private func noAllowUnderGuidedAccess(anotherDevice: Bool) async throws {
        let plain = "Alerts from your other devices can't be shown here until you allow notifications."
        let held = "Alerts from your other devices can't be shown here until you allow notifications. To allow them, end Guided Access first."
        NotificationPermission.statusForTesting = { .notDetermined }
        let phone = try await verifiedPhone(anotherDevice: anotherDevice)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await settle()
        phone.engine.setNotificationFactsForTesting(.init(authUndetermined: true))
        phone.engine.simulateGuidedAccessForTesting(on: true)
        await expect(open, toFix: anotherDevice ? ["Notifications off"] : [], says: [held])
        for action in [SettingsView.fixAllowAction, SettingsView.notificationsAllow] { XCTAssertNil(open.actions[action], action) }
        phone.engine.simulateGuidedAccessForTesting(on: false)
        let back = await Item265Rig.waitUntil(timeout: 5) { open.actions[SettingsView.notificationsAllow] != nil && !open.shown.contains(held) }
        XCTAssertTrue(back, "it has ended: \(open.shown)")
        XCTAssertEqual(open.actions[SettingsView.fixAllowAction] != nil, anotherDevice, "the button at the top")
        XCTAssertEqual(open.shown.contains(plain), anotherDevice, "\(open.shown)")
    }

    /// With this iPhone alone nothing is lost, so nothing is at the top: the sentence stands in grey under the
    /// notifications row. Red: not said.
    func testWithOneIPhoneItIsSaidPlainly() async throws {
        NotificationPermission.statusForTesting = { .authorized }
        let phone = try await verifiedPhone(anotherDevice: false)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await settle()
        phone.engine.setNotificationFactsForTesting(.init(timeSensitiveOff: true))
        let sentence = MonitoringEngine.timeSensitiveOffLine + Self.howToChange
        await expect(open, toFix: [], says: [sentence])
        let heading = try XCTUnwrap(open.frames["Cloud access verified"]), said = try XCTUnwrap(open.frames[sentence])
        XCTAssertGreaterThan(said.minY, heading.maxY, "beside its row, not at the top")
        XCTAssertFalse(open.shown.contains(SettingsView.warningReport(true)), "nothing in amber: \(open.shown)")
    }

    /// A change that failed after Settings closed is said once, at the top, by the next Settings, and by none after that.
    /// Red: it stood beside its control, below the screen.
    func testAChangeThatFailedMeanwhileIsSaidOnceAtTheTop() async throws {
        NotificationPermission.statusForTesting = { .authorized }
        NotificationPermission.requestForTesting = {}
        let phone = try await verifiedPhone(anotherDevice: false) { $0.notifyOtherDevices = false }
        let answer = Item265Gate()
        defer { answer.open() }
        phone.cloud.accountIdentityForTesting = {
            await answer.wait()
            throw CKError(.networkFailure)
        }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let first = try await settings.open()
        let offered = await Item265Rig.waitUntil(timeout: 5) { first.actions[SettingsView.alertsSwitchAction] != nil }
        XCTAssertTrue(offered, "\(first.actions.keys.sorted())")
        first.actions[SettingsView.alertsSwitchAction]?()
        let underWay = await Item265Rig.waitUntil(timeout: 5) { answer.waiting }
        XCTAssertTrue(underWay, "the change is under way")
        await settings.close()
        answer.open()
        await settle()

        let next = try await settings.open()
        await expect(next, toFix: ["Last change failed"], says: [Self.alertsNotConfirmed])
        XCTAssertEqual(next.shown.filter { $0 == Self.alertsNotConfirmed }.count, 1, "not beside its switch too: \(next.shown)")
        await settings.close()

        let after = try await settings.open()
        await settle()
        XCTAssertFalse(after.shown.contains(Self.alertsNotConfirmed), "seen, it has gone: \(after.shown)")
    }

    /// One that fails while the iCloud page is open is said beside its control, where the owner is looking, and not at the
    /// top as well. A guard: it was so before the group.
    func testAChangeThatFailsWhileItsPageIsOpenIsSaidInPlace() async throws {
        NotificationPermission.statusForTesting = { .authorized }
        NotificationPermission.requestForTesting = {}
        let phone = try await verifiedPhone(anotherDevice: false) { $0.notifyOtherDevices = false }
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        let offered = await Item265Rig.waitUntil(timeout: 5) { open.actions[SettingsView.alertsSwitchAction] != nil }
        XCTAssertTrue(offered, "\(open.actions.keys.sorted())")
        open.actions[SettingsView.alertsSwitchAction]?()
        await expect(open, toFix: [], says: [Self.alertsNotConfirmed])
    }

    /// A failure that came while the page was open but was never scrolled to waits at its top for the next time; one that
    /// was on screen does not. A guard of the rule alone.
    func testAFailureNeverScrolledToWaitsAtTheTop() {
        for seen in [false, true] {
            var changes = SettingsChanges()
            changes.settingsOpened()
            changes.iCloudPageOpened()
            XCTAssertTrue(changes.begin(.cleanUp))
            changes.finish(.cleanUp, line: "It failed.", failed: true)
            XCTAssertEqual(changes.failuresAtTheTop, [], "said in place first")
            XCTAssertEqual(changes.lineBesideItsControl(.cleanUp), "It failed.")
            if seen { changes.saw(.cleanUp) }
            changes.iCloudPageClosed()
            XCTAssertEqual(changes.failuresAtTheTop, seen ? [] : [.cleanUp], "seen \(seen)")
            XCTAssertEqual(changes.unseenFailures, seen ? [] : ["It failed."], "seen \(seen): the row's warning")
        }
    }

    // MARK: - Security's group

    /// No passcode is said at the top of Security, above Change PIN's page of switches; with one, nothing. Red: only the
    /// arming screen said so.
    func testSecuritySaysAtItsTopThatThePhoneHasNoPasscode() async throws {
        for missing in [true, false] {
            let phone = try await verifiedPhone(anotherDevice: false)
            phone.engine.devicePasscodeMissingForTesting = missing
            let settings = try SettingsVisits(phone)
            let open = try await settings.open(.security)
            await expect(open, toFix: missing ? ["No iPhone passcode"] : [],
                         says: missing ? [BiometricKind.current.noPasscodeInSettings] : [])
            settings.end()
        }
    }

    // MARK: - A page is amber exactly when its row is

    /// Tripwires, Capture and Security, each laid out alone in the states where a page and its row could differ. Red: Capture
    /// warned of a sound no photo has; Security had no passcode line.
    func testAPageIsAmberExactlyWhenItsRowIs() async throws {
        struct State {
            var camera = AVAuthorizationStatus.authorized, twoCameras = true
            var mic = CameraController.MicrophonePermission.granted, passcodeMissing = false, unlockUnusable = false
            var standing = BiometricBinding.Verdict.bound
            var set: (AppSettings) -> Void
        }
        let tripwires: [State] = [
            State { $0.enabledSensors = [.motion, .audio, .camera] }, State(mic: .denied) { $0.enabledSensors = [.audio] },
            State(mic: .undetermined) { $0.enabledSensors = [.audio] }, State(mic: .denied) { $0.enabledSensors = [.motion] },
            State { $0.enabledSensors = [.vision] }, State { $0.enabledSensors = [.vision, .camera]; $0.cameraReadiness = .auto },
            State { $0.enabledSensors = [.vision, .camera]; $0.cameraReadiness = .batterySaver },
            State(camera: .denied) { $0.enabledSensors = [.vision, .camera] },
            State { $0.enabledSensors = [.motion] },
        ]
        let sound: (AppSettings) -> Void = { $0.enabledSensors = [.camera]; $0.captureMode = .clip3; $0.clipAudio = true }
        let capture: [State] = [
            State(set: sound), State(mic: .denied, set: sound), State(mic: .denied) { sound($0); $0.responseMode = .siren },
            State(mic: .denied) { sound($0); $0.enabledSensors = [.motion] }, State(mic: .denied) { sound($0); $0.captureMode = .photo },
            State(mic: .denied) { sound($0); $0.cameraPosition = .both },
            State(camera: .denied) { $0.enabledSensors = [.camera] }, State(camera: .denied) { $0.enabledSensors = [.motion] },
            State(twoCameras: false) { $0.enabledSensors = [.camera]; $0.cameraPosition = .both },
            State(twoCameras: false) { $0.enabledSensors = [.motion]; $0.cameraPosition = .both },
            State { $0.enabledSensors = [.camera]; $0.cameraPosition = .both },
            State { $0.enabledSensors = [.camera]; $0.captureMode = .clip5 },
            State { $0.enabledSensors = [.camera]; $0.captureMode = .clip5; $0.responseMode = .siren },
            State { $0.enabledSensors = [.camera] },
        ]
        let security: [State] = [
            State { _ in }, State(passcodeMissing: true) { _ in }, State(unlockUnusable: true) { $0.biometricUnlock = true },
            State(unlockUnusable: true) { _ in }, State(standing: .changed) { $0.biometricUnlock = true }, State(standing: .changed) { _ in },
            State(standing: .unbound) { $0.biometricUnlock = true }, State(standing: .bound) { $0.biometricUnlock = true },
        ]
        for (page, states) in [(SettingsPage.tripwires, tripwires), (.capture, capture), (.security, security)] {
            var warned = 0
            for (index, state) in states.enumerated() {
                let phone = try await Item265Rig.phone {
                    $0.cameraReadiness = .instant
                    state.set($0)
                }
                phone.camera.videoPermission = state.camera
                phone.camera.supportsMultiCam = state.twoCameras
                let readings = SettingsReadings()
                readings.microphone = state.mic
                readings.passcodeMissing = state.passcodeMissing
                readings.unlockUnusable = state.unlockUnusable
                readings.unlockStanding = state.standing
                let (row, amber, shown) = try await lay(page, of: phone, readings)
                XCTAssertEqual(amber, row.warns, "\(page) \(index): the row says \(row), the page \(shown)")
                if row.warns { warned += 1 }
            }
            XCTAssertGreaterThan(warned, 0, "\(page), a control: some warn")
            XCTAssertLessThan(warned, states.count, "\(page), a control: some don't")
        }
    }

    /// iCloud, the same: signed out with backup and alerts on, and with both off, when nothing needs the account; another
    /// account; a refused upload; and what keeps other devices' alerts back, with and without another device. Red: an
    /// account nothing needs was in amber.
    func testTheICloudPageIsAmberExactlyWhenItsRowIs() async throws {
        let phone = try await verifiedPhone(anotherDevice: false)
        let readings = SettingsReadings()
        func check(_ state: String, warns: Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
            let (row, amber, shown) = try await lay(.iCloud, of: phone, readings)
            XCTAssertEqual(row.warns, warns, "\(state): the row says \(row)", file: file, line: line)
            XCTAssertEqual(amber, row.warns, "\(state): the row says \(row), the page \(shown)", file: file, line: line)
        }
        try await check("all works", warns: false)
        phone.engine.setNotificationFactsForTesting(.init(authDenied: true))
        try await check("notifications refused, one iPhone", warns: false)
        readings.otherDeviceSeen = true
        try await check("notifications refused, another device", warns: true)
        phone.engine.setNotificationFactsForTesting(.init())
        phone.engine.cloudCoordinator.noteRefusal(quota: false)
        try await check("an upload refused", warns: true)
        phone.settings.cloudBackup = false
        try await check("the same, backup off", warns: false)
        phone.cloud.accountStatusForTesting = .noAccount
        await phone.cloud.refreshAccountState()
        try await check("signed out, alerts on", warns: true)
        phone.settings.notifyOtherDevices = false
        try await check("signed out, nothing needs it", warns: false)
        phone.cloud.accountStatusForTesting = .available
        await phone.cloud.refreshAccountState()
        phone.cloud.accountIdentityForTesting = { "account-b" }
        _ = await phone.cloud.acquireCloudLease()
        try await check("another account, whatever is on: Home warns too", warns: true)   // 1.17's review by Mythos, finding 3
        phone.settings.notifyOtherDevices = true
        try await check("another account, alerts on", warns: true)
    }

    // MARK: - A picture beside its words

    /// In a switch's row a picture stands beside the words it belongs to, as on every other row: the Camera row's beside its
    /// name, as the tripwires' stand, and a warning's beside the warning. iOS puts a label's picture above its title there,
    /// unless the label stands in a row of its own. Red: above, in all five places.
    func testAPictureInASwitchsRowStandsBesideItsWords() async throws {
        struct Place {
            var page = SettingsPage.tripwires, words: String
            /// What stands at the leading edge of the page's switches.
            var edge = "Tripwire: Sound"
            var mic = CameraController.MicrophonePermission.granted
        }
        let face = BiometricKind.current.name
        let places = [
            Place(words: "Microphone access is off for Malinois in iOS Settings, so the Sound tripwire can't listen. Allow Microphone "
                + "under iOS Settings → Apps → Malinois.", mic: .denied),
            Place(words: "Microphone access hasn't been allowed yet, so the Sound tripwire can't listen. Malinois asks for it at an "
                + "ARM tap that needs it, with Guided Access off.", mic: .undetermined),
            Place(words: "Camera is off, so Vision won't monitor. Turn Camera on in Capture."),
            Place(page: .security, words: "\(face) can't be used right now, so the Event Log and Test Sensors ask for your PIN. Check "
                + "\(face) in iOS Settings.", edge: SettingsView.requireGuidedAccessCaption),
        ]
        for place in places {
            let phone = try await Item265Rig.phone {
                $0.enabledSensors = [.motion, .audio, .vision]
                $0.biometricUnlock = true
            }
            let readings = SettingsReadings()
            readings.microphone = place.mic
            readings.unlockUnusable = true
            let frames = try await laid(place.page, of: phone, readings).frames
            let edge = try XCTUnwrap(frames[place.edge], "\(place.page): \(frames.keys.sorted())")
            let words = try XCTUnwrap(frames[place.words], "\(place.words): \(frames.keys.sorted())")
            XCTAssertGreaterThan(words.minX, edge.minX + 8, "its picture stands first on its line: \(place.words) \(words), \(edge)")
        }
        let phone = try await Item265Rig.phone()
        let tripwire = try await laid(.tripwires, of: phone, SettingsReadings()).frames["Tripwire: Power / Cable"]
        let camera = try await laid(.capture, of: phone, SettingsReadings()).frames["Switch: Camera"]
        XCTAssertLessThan(try XCTUnwrap(camera).height, try XCTUnwrap(tripwire).height * 1.5, "one line, as a tripwire's name")
    }

    // MARK: - Helpers

    private func settle() async { try? await Task.sleep(for: .milliseconds(300)) }

    /// A phone verified for its account, Settings reading its verification, with another device's tamper in its log
    /// when asked.
    private func verifiedPhone(anotherDevice: Bool, _ configure: (AppSettings) -> Void = { _ in }) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone(configure: configure)
        CloudEnrollment.sharedForTesting = phone.enrollment
        await phone.cloud.refreshAccountState()
        _ = await phone.cloud.acquireCloudLease()
        await Item265Rig.launchReadIsOver(phone)
        XCTAssertTrue(phone.enrollment.verified, "a control")
        if anotherDevice {
            let at = Date().addingTimeInterval(-60)
            phone.store.add(Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced,
                                  sourceDevice: "iPad mini"))
        }
        XCTAssertEqual(phone.engine.anotherDeviceSeen, anotherDevice, "a control")
        return phone
    }

    /// Waits until `open`'s group at the top holds `toFix`, in that order, and `says` are all shown.
    private func expect(_ open: OnScreenRecorder, toFix: [String], says: [String],
                        file: StaticString = #filePath, line: UInt = #line) async {
        func group() -> [String] {
            open.shown.filter { $0.hasPrefix(SettingsView.fixReport("")) }
                .sorted { (open.frames[$0]?.minY ?? 0) < (open.frames[$1]?.minY ?? 0) }
        }
        let expected = toFix.map(SettingsView.fixReport)
        _ = await Item265Rig.waitUntil(timeout: 5) { group() == expected && says.allSatisfy(open.shown.contains) }
        await settle()
        XCTAssertEqual(group(), expected, "\(open.shown)", file: file, line: line)
        for text in says { XCTAssertTrue(open.shown.contains(text), "\(text): \(open.shown)", file: file, line: line) }
    }

    /// `page`'s part alone, as `phone` and `readings` have it: its row, whether anything on it is in amber, and its texts.
    private func lay(_ page: SettingsPage, of phone: Item265Phone, _ readings: SettingsReadings) async throws
        -> (row: SettingsFacts.Row, amber: Bool, shown: [String]) {
        CloudEnrollment.sharedForTesting = phone.enrollment
        let facts = SettingsFacts(settings: phone.settings, engine: phone.engine, readings: readings, cloud: phone.cloud, enrollment: phone.enrollment)
        let row = switch page {
        case .tripwires: facts.tripwiresRow
        case .capture: facts.captureRow
        case .security: facts.securityRow
        case .iCloud: facts.iCloudRow
        case .overview, .response, .help: SettingsFacts.Row(words: "")
        }
        let shown = try await laid(page, of: phone, readings).shown
        return (row, shown.contains(SettingsView.warningReport(true)), shown)
    }

    /// What `page`, laid out alone, reports, and where each of it stands.
    private func laid(_ page: SettingsPage, of phone: Item265Phone, _ readings: SettingsReadings) async throws
        -> (shown: [String], frames: [String: CGRect]) {
        let view = SettingsPartAlone(page: page)
            .environmentObject(phone.settings).environmentObject(phone.cloud)
            .environmentObject(phone.engine)
            .environmentObject(phone.store).environmentObject(readings)
        let last = Date().addingTimeInterval(0.4)   // the page's rows come on in the same moment as its mark, or just after
        return try await shownOnScreen(view, in: CGSize(width: 402, height: 12_000),
                                       until: { $0.contains(page.mark) && Date() > last })
    }
}
