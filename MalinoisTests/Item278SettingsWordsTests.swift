//
//  Item278SettingsWordsTests.swift
//  MalinoisTests
//
//  BACKLOG 278, step 3: 1.17's new sentences in Settings, on today's form, and the wording filed in 1.16's reviews
//  (docs/design/1.17/settings/wording-list.md, whose numbers the comments give; all approved by the owner, 2026-12-21).
//  Settings now says why nothing can be captured with the camera refused, why Vision won't monitor, that a verified iPhone
//  only waits for iCloud, that freeing up iCloud space is Pro, and that Face ID unlock can't be used. The words are written
//  out here: a test that read the app's own constants would pass a typo in them. Written before the change, red at that
//  commit.
//

import AVFoundation
import CloudKit
import LocalAuthentication
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item278SettingsWordsTests: XCTestCase {

    /// A1.
    private static let cameraRefused = "Camera access is off for Malinois in iOS Settings, so no photo or clip can be captured. "
        + "Allow Camera under iOS Settings → Apps → Malinois."
    /// Under Camera while iOS was never asked, as before (W25 of 1.15).
    private static let cameraNeverAsked = "Camera access hasn't been allowed yet, so no photo or clip can be captured. Malinois "
        + "asks for it at an ARM tap that needs it, with Guided Access off."
    /// A2, one at a time.
    private static let visionCameraOff = "Camera is off, so Vision won't monitor. Turn Camera on in Capture."
    private static let visionCameraRefused = "Malinois isn't allowed to use the camera, so Vision won't monitor."
    /// Since 1.18 (the full review, G): iOS was never asked, as before the first arm. Nobody refused anything then.
    private static let visionCameraNeverAsked = "Camera access hasn't been allowed yet, so Vision won't monitor. Malinois asks for "
        + "it at an ARM tap that needs it, with Guided Access off."
    private static let visionBatterySaver = "Battery mode is Battery saver, so Vision won't monitor. Choose Auto or Instant in "
        + "Capture."
    private static let visionLines = [visionCameraOff, visionCameraRefused, visionCameraNeverAsked, visionBatterySaver]
    /// A5.
    private static let waiting = "Waiting for iCloud"
    private static let waitingWithBackup = "This iPhone is verified. What it records uploads once iCloud answers."
    private static let waitingWithoutBackup = "This iPhone is verified."
    private static let paused = "Cloud access paused"
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278Words")
    }

    override func tearDown() {
        BiometricBinding.unusableForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func camera(_ permission: AVAuthorizationStatus) -> FakeCamera {
        let camera = FakeCamera()
        camera.videoPermission = permission
        return camera
    }

    // MARK: - Capture

    /// A1: with Camera on and the camera refused, or not allowed by Screen Time, Settings says that nothing can be
    /// captured and where to allow it; never asked, the words it had; allowed, or with Camera off, nothing. Red: silent
    /// when refused.
    func testARefusedCameraIsExplained() throws {
        let cases: [(AVAuthorizationStatus, Bool, String?)] = [
            (.denied, true, Self.cameraRefused), (.restricted, true, Self.cameraRefused),
            (.notDetermined, true, Self.cameraNeverAsked), (.authorized, true, nil), (.denied, false, nil),
        ]
        for (permission, on, expected) in cases {
            let shown = try settingsShownOnScreen(.capture, camera: camera(permission)) {
                $0.enabledSensors = on ? [.touch, .motion, .camera] : [.touch, .motion]
            }
            for line in [Self.cameraRefused, Self.cameraNeverAsked] {
                XCTAssertEqual(shown.contains(line), line == expected, "\(permission.rawValue), Camera \(on): \(shown)")
            }
        }
    }

    // MARK: - Tripwires

    /// A2: with Vision on, Settings gives the one reason that it won't monitor, in the arming list's order: Camera off,
    /// the camera not allowed, Battery saver. None while it can, waiting for a charger included, which its caption says;
    /// none with Vision off. Red: nothing in Settings said so.
    func testVisionSaysWhyItWontMonitor() throws {
        struct Case {
            var vision = true, cameraOn = true, permission = AVAuthorizationStatus.authorized
            var readiness = CameraReadiness.instant
            var expected: String?
        }
        let cases = [
            Case(cameraOn: false, permission: .denied, readiness: .batterySaver, expected: Self.visionCameraOff),
            Case(permission: .denied, readiness: .batterySaver, expected: Self.visionCameraRefused),
            Case(permission: .notDetermined, expected: Self.visionCameraNeverAsked),
            Case(readiness: .batterySaver, expected: Self.visionBatterySaver),
            Case(), Case(readiness: .auto),
            Case(vision: false, cameraOn: false),
        ]
        for one in cases {
            let shown = try settingsShownOnScreen(.tripwires, camera: camera(one.permission)) {
                $0.enabledSensors = Set([.touch, .motion] + (one.vision ? [.vision] : []) + (one.cameraOn ? [.camera] : []))
                $0.cameraReadiness = one.readiness
            }
            // Which sentence, not how often: iOS 18 builds a switch's label twice and draws it once (`settingsShownOnScreen`).
            XCTAssertEqual(Set(shown).intersection(Self.visionLines), Set([one.expected].compactMap { $0 }), "\(one)")
        }
    }

    /// Vision's switch takes the camera back to Front from Rear and Auto (ADR 0012), which nothing on the page said: it does while one of the two is
    /// chosen and Vision is on, and never else (1.18's full review, M2-3). Red: no such line.
    func testVisionsSwitchSaysThatItTakesTheCameraBackToFront() throws {
        let says = "If you switch Vision off, Which camera goes back to Front."
        for (camera, vision, told) in [(CameraChoice.rear, true, true), (.auto, true, true), (.front, true, false), (.both, true, false), (.front, false, false)] {
            let shown = try settingsShownOnScreen(.tripwires) {
                $0.enabledSensors = Set([.touch, .motion, .camera] + (vision ? [.vision] : []))
                $0.cameraPosition = camera
            }
            XCTAssertEqual(shown.contains(says), told, "\(camera), Vision \(vision): \(shown)")
        }
    }

    /// Under the tripwires: on Instant the camera is warm on battery too, and Vision runs there. Red: "on battery the other tripwires still cover you".
    func testTheTripwiresFooterDoesNotSayThatVisionIsOffOnBattery() throws {
        let shown = try settingsShownOnScreen(.tripwires)
        XCTAssertTrue(shown.contains("Any enabled tripwire fires on its own. Vision runs only while the camera is warm; while it isn't, the other tripwires "
                                     + "still cover you."), "\(shown)")
    }

    /// The switch scrambles every keypad that asks for the PIN, not the disarm keypad alone (1.18's full review, G), and not the one on which a new PIN is chosen
    /// (astra-118S-16). Red: "the PIN keypad each time".
    func testScrambleSpeaksOfEveryKeypadThatAsksForThePIN() throws {
        let shown = try settingsShownOnScreen(.security)
        XCTAssertTrue(shown.contains("Randomizes the keypad each time Malinois asks for your PIN, so someone watching can't learn it from finger positions. Slower to enter - "
                                     + "leave off if you rely on muscle memory."), "\(shown)")
    }

    /// Why nothing is recorded or heard names the place in iOS's Settings where Malinois's permissions are, as Settings' own captions do
    /// (1.18's full review, A). Red: "iOS Settings → Privacy", which has no such page.
    func testARefusedPermissionNamesItsPlace() {
        XCTAssertEqual(MonitoringEngine.cameraRefusedNotice, "Camera access is denied - no photo or video evidence can be captured. Allow Camera under iOS Settings "
                       + "→ Apps → Malinois.")
        XCTAssertEqual(MonitoringEngine.microphoneRefusedNotice, "Microphone access is denied - the Sound tripwire won't run and video clips will have no audio. "
                       + "Allow Microphone under iOS Settings → Apps → Malinois.")
    }

    /// What iOS shows as it asks for the microphone: the Sound tripwire hears a noise that goes on too, since 1.17. Red: sudden sounds alone.
    func testTheMicrophonesQuestionNamesWhatSoundHears() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String,
                       "Malinois listens for sudden sounds and lasting noise nearby as a tamper tripwire, and records sound in evidence clips if you turn that on.")
    }

    // MARK: - Tripwire Response

    /// Stealth's caption, without the light for a photo or clip, which has a note of its own since 1.18; and its second sentence: on Auto, and on Instant.
    private static let stealth = "Covert: no warning appears and the screen stays dark, apart from the REC badge and the iOS "
        + "recording indicator while the camera or the microphone is on. Evidence is still captured, and uploaded if iCloud is "
        + "verified and backup is on."
    private static let cameraStaysOn = "On a charger, Malinois keeps the camera on the whole time (Capture → Battery mode)."
    private static let cameraAlwaysOn = "Malinois keeps the camera on the whole time (Capture → Battery mode)."

    private struct Response {
        var mode = ResponseMode.stealth, alarmOn = false
        var cameraOn = true, permission = AVAuthorizationStatus.authorized, readiness = CameraReadiness.auto
    }

    private func responsePage(_ one: Response) throws -> [String] {
        try settingsShownOnScreen(.response, camera: camera(one.permission)) {
            $0.responseMode = one.mode
            $0.jammingResponse = one.alarmOn
            $0.enabledSensors = one.cameraOn ? [.touch, .motion, .camera] : [.touch, .motion]
            $0.cameraReadiness = one.readiness
        }
    }

    /// A15: with Camera on and allowed, and Battery mode on Auto, Stealth's caption goes on to say that on a charger the camera
    /// is on the whole time, so the REC badge is too; the alarm's note comes after it. Red: "while the camera records", and not
    /// a word of the charger.
    func testStealthSaysThatOnAChargerTheCameraStaysOn() throws {
        for (alarmOn, note) in [(false, ""), (true, " " + Item276AlarmWordsTests.stealthNote)] {
            let shown = try responsePage(Response(alarmOn: alarmOn))
            XCTAssertEqual(shown.filter { $0.hasPrefix("Covert:") }, [Self.stealth + " " + Self.cameraStaysOn + note],
                           "the alarm \(alarmOn)")
        }
    }

    /// A15: on Instant the camera is on the whole time on the battery too, so the sentence does not speak of a charger. Red: "On
    /// a charger", as on Auto.
    func testOnInstantStealthSaysThatTheCameraIsAlwaysOn() throws {
        for (alarmOn, note) in [(false, ""), (true, " " + Item276AlarmWordsTests.stealthNote)] {
            let shown = try responsePage(Response(alarmOn: alarmOn, readiness: .instant))
            XCTAssertEqual(shown.filter { $0.hasPrefix("Covert:") }, [Self.stealth + " " + Self.cameraAlwaysOn + note],
                           "the alarm \(alarmOn)")
        }
    }

    /// A15: where the camera does not stay on, on a charger either, the caption stands alone: with Camera off, with the camera
    /// refused, not allowed by Screen Time or never asked for, and on Battery saver. Red: "while the camera records".
    func testStealthSaysNothingOfAChargerWhereTheCameraDoesNotStayOn() throws {
        let cases = [
            Response(cameraOn: false), Response(permission: .denied), Response(permission: .restricted),
            Response(permission: .notDetermined), Response(readiness: .batterySaver),
            Response(cameraOn: false, readiness: .instant), Response(permission: .denied, readiness: .instant),
        ]
        for one in cases {
            let shown = try responsePage(one)
            XCTAssertEqual(shown.filter { $0.hasPrefix("Covert:") }, [Self.stealth], "\(one)")
        }
    }

    /// The other two modes promise no dark screen, and their captions stand as they were. A guard: passes at red.
    func testTheOtherModesSayNothingOfACharger() throws {
        for (mode, hint) in [(ResponseMode.alert, Item276AlarmWordsTests.alertHint), (.siren, Item276AlarmWordsTests.sirenHint)] {
            let shown = try responsePage(Response(mode: mode))
            XCTAssertTrue(shown.contains(hint), "\(mode): \(shown)")
        }
    }

    // MARK: - iCloud

    /// A5 (mythos-23): an iPhone that was verified and has only lost iCloud, offline or just opened, says that it waits,
    /// and does not ask to be verified again; with backup off it promises no upload. Another account, or none, still
    /// says "Cloud access paused" and offers Verify. Red: a verified iPhone that was offline was told to verify again.
    func testAVerifiedIPhoneThatOnlyWaitsIsNotToldToVerify() async throws {
        let phone = try await Item265Rig.phone()
        CloudEnrollment.sharedForTesting = phone.enrollment   // Settings reads the shared one: the engine's, here
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        phone.cloud.noteAccountChanged()
        await phone.cloud.refreshAccountState()
        XCTAssertFalse(phone.enrollment.verified, "a control: iCloud has not named the account again")
        let settings = try SettingsVisits(phone)
        defer { settings.end() }

        var open = try await settings.open()
        await expect(open, shows: [Self.waiting, Self.waitingWithBackup], not: [Self.paused, SettingsView.verifyAction])
        await settings.close()

        phone.settings.cloudBackup = false
        open = try await settings.open()
        await expect(open, shows: [Self.waiting, Self.waitingWithoutBackup],
                     not: [Self.waitingWithBackup, Self.paused, SettingsView.verifyAction])
        await settings.close()
        phone.settings.cloudBackup = true

        phone.cloud.accountStatusForTesting = .noAccount
        await phone.cloud.refreshAccountState()
        open = try await settings.open()
        await expect(open, shows: [Self.paused, SettingsView.verifyAction], not: [Self.waiting])
        await settings.close()

        phone.cloud.accountStatusForTesting = .available
        phone.cloud.accountIdentityForTesting = { "account-b" }
        await phone.cloud.refreshAccountState()
        _ = await phone.cloud.acquireCloudLease()
        open = try await settings.open()
        await expect(open, shows: [Self.paused, SettingsView.verifyAction], not: [Self.waiting])
    }

    /// A verified iPhone that waits, but could not save its verification's record on a full disk, keeps the message that says
    /// what to do. A guard: passes at red.
    func testAWaitingIPhoneWhoseRecordWasNotSavedSaysThat() async throws {
        let saves = SaveSwitch()
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true }, persist: { data, url in
            if saves.failing { throw CocoaError(.fileWriteOutOfSpace) }
            try CloudEnrollment.write(data, to: url)
        })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        let phone = try await Item265Rig.phone(enrollment: enrollment)
        CloudEnrollment.sharedForTesting = enrollment
        // Another account was signed in for a while, and that the verified one is back can't be saved. (An entry whose tie to the account
        // can't be saved is sent all the same, and says nothing here: row 34 of 1.18.)
        phone.cloud.accountIdentityForTesting = { "account-b" }
        _ = await phone.cloud.acquireCloudLease()
        saves.failing = true
        phone.cloud.accountIdentityForTesting = { "account-a" }
        _ = await phone.cloud.acquireCloudLease()
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        XCTAssertEqual(enrollment.notice, CloudEnrollment.storageNotice, "a control")
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await expect(open, shows: [Self.paused, CloudEnrollment.storageNotice, SettingsView.verifyAction], not: [Self.waiting])
    }

    /// The rule behind it, in every state iOS gives of the account: only a ready account, or one not yet read, is a wait.
    /// A record of the verification that could not be saved is not: its own words, which say what to do, stay. Red: no rule.
    func testWhatCountsAsOnlyWaiting() {
        let waits: [CloudExfiltrator.AccountState] = [.available, .unknown]
        let not: [CloudExfiltrator.AccountState] = [.noAccount, .restricted, .temporarilyUnavailable, .error("x")]
        for account in waits + not {
            func rule(verified: Bool = false, grantStands: Bool = true, saveFailed: Bool = false) -> Bool {
                SettingsView.waitsForICloud(account, verified: verified, grantStands: grantStands, saveFailed: saveFailed)
            }
            XCTAssertEqual(rule(), waits.contains(account), "\(account)")
            XCTAssertFalse(rule(verified: true), "\(account), verified now")
            XCTAssertFalse(rule(grantStands: false), "\(account), never verified, or another account seen")
            XCTAssertFalse(rule(saveFailed: true), "\(account), the record not saved")
        }
    }

    // MARK: - Security

    /// A13: with the unlock on, and no face or finger that can be used, Settings says that the PIN is asked for and where
    /// to look; not while it can be used, nor with the unlock off. Red: nothing said so.
    func testAnUnlockThatCannotBeUsedIsExplained() async throws {
        let name = BiometricKind.current.name
        let line = "\(name) can't be used right now, so the Event Log and Test Sensors ask for your PIN. Check \(name) in iOS "
            + "Settings."
        for (unusable, on) in [(true, true), (false, true), (true, false)] {
            BiometricBinding.unusableForTesting = unusable
            let phone = try await Item265Rig.phone { $0.biometricUnlock = on }
            let settings = try SettingsVisits(phone)
            let open = try await settings.open(.security)
            await expect(open, shows: unusable && on ? [line] : [], not: unusable && on ? [] : [line])
            settings.end()
        }
    }

    /// A lock after failed tries ends by itself, so it is not one of them; no face enrolled, no permission and no passcode
    /// are. Red: every reason counted.
    func testALockAfterFailedTriesIsNotAnUnlockThatCannotBeUsed() {
        func error(_ code: LAError.Code) -> NSError { NSError(domain: LAError.errorDomain, code: code.rawValue) }
        XCTAssertFalse(BiometricBinding.lasts(error(.biometryLockout)))
        for code in [LAError.Code.biometryNotEnrolled, .biometryNotAvailable, .passcodeNotSet] {
            XCTAssertTrue(BiometricBinding.lasts(error(code)), "\(code.rawValue)")
        }
    }

    // MARK: - Words alone

    /// The sentences that only changed their words: A4's first sentence with the one after it, F5 and S9. (A3, A9, E2
    /// and E3 are held by the tests that had them: `Item258RoundTTests`, `Item276AlarmWordsTests`, `Item248RoundMTests` and
    /// `Item91SettingsRecordTests`.) Red: the words before.
    func testTheReworded() {
        XCTAssertTrue(SettingsView.alertsCaption.hasPrefix("When any device on this iCloud account is triggered or disarmed, "
            + "alert every device on the account that can be reached. Turning this off needs fresh device authentication"),
            SettingsView.alertsCaption)
        XCTAssertEqual(AppLinks.footer(guidedAccessActive: false),
                       "Links open in Safari, which closes Settings. Long-press a row to copy its address.")
        XCTAssertEqual(SettingsView.purgeMessage, "Event facts, thumbnails, and arm/disarm records are kept. This covers the "
                       + "photos and clips of all your devices. Events newer than 30 days are protected. A photo or clip that is no longer on the "
                       + "iPhone that recorded it will be gone for good. This cannot be undone.")   // the last sentence but one is BACKLOG 290's W3
    }

    // MARK: - Helpers

    /// Whether the verification's file can be written, as a test sets it.
    private final class SaveSwitch: @unchecked Sendable { var failing = false }

    /// Waits until `open` shows all of `shows`, lets what follows an opening settle, and checks that it shows them still,
    /// and none of `not`.
    private func expect(_ open: OnScreenRecorder, shows: [String], not: [String],
                        file: StaticString = #filePath, line: UInt = #line) async {
        _ = await Item265Rig.waitUntil(timeout: 5) { shows.allSatisfy(open.shown.contains) }
        try? await Task.sleep(for: .milliseconds(300))
        for text in shows { XCTAssertTrue(open.shown.contains(text), "\(text): \(open.shown)", file: file, line: line) }
        for text in not { XCTAssertFalse(open.shown.contains(text), "\(text): \(open.shown)", file: file, line: line) }
    }
}
