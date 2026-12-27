//
//  Item278SettingsRowsTests.swift
//  MalinoisTests
//
//  BACKLOG 278, step 5: what each row of Settings' overview says (docs/design/1.17/settings/design.md, "What a row may
//  say", RULED; the owner, 2026-12-21: "only show the "good state" indicator on the main screen if everything in the submenu
//  is set up properly"). One list of what is wrong serves a page and its row (`SettingsFacts`). The rule is written here a
//  second time, from the design, and the two are held to each other over every combination of states, as the approved
//  model's checks do. Written before the code, red at that commit.
//

import AVFoundation
import XCTest
@testable import Malinois

@MainActor
final class Item278SettingsRowsTests: XCTestCase {

    /// Fails once, with how many combinations broke and the first few, not once for each.
    private func report(_ broken: [String], of count: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(count, 0, "a control: some combinations", file: file, line: line)
        XCTAssertTrue(broken.isEmpty, "\(broken.count) of \(count) broken: \(broken.prefix(6).joined(separator: "; "))",
                      file: file, line: line)
    }

    private static let notificationStates: [(name: String, facts: MonitoringEngine.NotificationFacts)] = [
        ("fine", .init()), ("never asked", .init(authUndetermined: true)), ("refused", .init(authDenied: true)),
        ("no push", .init(registrationFailed: true)), ("Time Sensitive off", .init(timeSensitiveOff: true)),
        ("Summary", .init(scheduledSummary: true)), ("silent", .init(soundsOff: true)),
    ]

    // MARK: - iCloud

    /// "Access verified" only when everything that is turned on works; amber exactly when something that is turned on
    /// can't, or another iCloud account than the verified one is signed in, whatever is turned on (1.17's review by Mythos, finding 3),
    /// and then the page has it too. That account is named wherever Home says it alone: with backup on, Home's row says first what iOS
    /// says is wrong with the account. Backup that a settings reset switched off is in amber too, as on Home (finding 6), and before that
    /// account. Red: no rule; then "Verification needed" for another account, or a plain "Backup off"; and that for a reset.
    func testTheICloudRowOverEveryCombination() {
        enum Access: CaseIterable { case verified, waits, paused, another }
        let accounts: [CloudExfiltrator.AccountState] = [.available, .unknown, .noAccount, .restricted, .temporarilyUnavailable,
                                                         .error("x")]
        var broken: [String] = [], count = 0
        for pro in [true, false] { for account in accounts { for access in Access.allCases { for backup in [true, false] {
        for alerts in [true, false] { for (heard, notifications) in Self.notificationStates { for other in [true, false] {
        for refusal in [nil, SettingsFacts.Refusal.full, .refused] { for owed in [false, true] { for online in [true, false] {
        for reset in backup ? [false] : [false, true] {
            // A wait is of a ready account or one not read yet; "verified" is lost with the account.
            if access == .waits, account != .available, account != .unknown { continue }
            if access == .verified || access == .another, account == .noAccount || account == .restricted { continue }
            count += 1
            var facts = SettingsFacts()
            facts.pro = pro
            facts.account = account
            facts.verified = access == .verified
            facts.waitsForICloud = access == .waits
            facts.anotherAccount = access == .another
            facts.backupOn = backup
            facts.backupOffByReset = reset
            facts.alertsOn = alerts
            facts.notifications = notifications
            facts.otherDeviceSeen = other
            facts.refusal = refusal
            facts.alertSetupOwed = owed
            facts.online = online
            let row = facts.iCloudRow, faults = facts.iCloudFaults
            let accountFaulty = account != .available && account != .unknown, heardFine = heard == "fine"
            let works = pro && access == .verified && !accountFaulty && account == .available && backup && alerts
                && refusal == nil && !owed && heardFine && online
            let setupMatters = backup && alerts && owed && refusal != .full && access == .verified && account == .available
            let whateverIsOn = access == .another || reset
            let due = pro && (((backup || alerts) && (accountFaulty || access == .paused)) || (backup && refusal != nil)
                || setupMatters || (alerts && other && !heardFine) || whateverIsOn)
            let state = "Pro \(pro), \(account), \(access), backup \(backup), alerts \(alerts), \(heard), another \(other), "
                + "\(String(describing: refusal)), owed \(owed), online \(online), reset \(reset) says \(row)"
            let known = pro && access == .verified && account == .unknown   // read again a moment later
            if !known, (row.words == "Access verified") != works { broken.append("good value: " + state) }
            if row.warns != due { broken.append("amber \(due ? "due, not shown" : "shown, not due"): " + state) }
            if faults.isEmpty == row.warns { broken.append("row and page differ: " + state) }
            let named = pro && access == .another && !(backup && accountFaulty) && !reset
            if pro, reset, row.words != "Backup off" { broken.append("a reset's backup off: " + state) }
            if (row.words == "Another account") != named { broken.append("another account \(named ? "not named" : "named"): " + state) }
            if row.words == "Backup off", backup { broken.append("off while on: " + state) }
            if row.words == "Alerts off", alerts { broken.append("off while on: " + state) }
            if row.words == "No network", online || !backup || access != .verified { broken.append("no network: " + state) }
            if row.words.isEmpty { broken.append("says nothing: " + state) }
        } } } } } } } } } } }
        report(broken, of: count)
    }

    /// The first that applies, worst first, in the approved words (D10 to D12, D16 to D18). Red: no words.
    func testTheICloudRowsWordsInTheirOrder() {
        var facts = SettingsFacts()
        XCTAssertEqual(facts.iCloudRow, .init(words: "Access verified"))
        // Each line is added to those before it, from the last of the order to the first.
        facts.otherDeviceSeen = true
        facts.notifications = .init(soundsOff: true)
        XCTAssertEqual(facts.iCloudRow, .init(words: "Alerts may be missed", warns: true))
        facts.notifications = .init(registrationFailed: true, soundsOff: true)
        XCTAssertEqual(facts.iCloudRow, .init(words: "Can't get alerts", warns: true))
        facts.notifications = .init(authDenied: true, registrationFailed: true, soundsOff: true)
        XCTAssertEqual(facts.iCloudRow, .init(words: "Notifications off", warns: true))
        facts.notifications = .init(authUndetermined: true)
        XCTAssertEqual(facts.iCloudRow, .init(words: "Notifications off", warns: true))
        facts.alertSetupOwed = true
        XCTAssertEqual(facts.iCloudRow, .init(words: "Alerts not set up", warns: true))
        facts.refusal = .refused
        XCTAssertEqual(facts.iCloudRow, .init(words: "Upload refused", warns: true))
        facts.refusal = .full
        XCTAssertEqual(facts.iCloudRow, .init(words: "iCloud full", warns: true))
        facts.verified = false
        XCTAssertEqual(facts.iCloudRow, .init(words: "Verification needed", warns: true))
        facts.anotherAccount = true   // in its place: verifying would send everything to that account
        XCTAssertEqual(facts.iCloudRow, .init(words: "Another account", warns: true))
        for (account, words) in [(CloudExfiltrator.AccountState.noAccount, "iCloud off or signed out"), (.restricted, "iCloud restricted"),
                                 (.temporarilyUnavailable, "iCloud needs attention"), (.error("x"), "iCloud error")] {
            facts.account = account
            XCTAssertEqual(facts.iCloudRow, .init(words: words, warns: true))
        }
        facts.failedChanges = ["It failed."]
        XCTAssertEqual(facts.iCloudRow, .init(words: "Last change failed", warns: true))

        // With backup off Home says the other account alone, whatever iOS says of it and whether the alerts are on or off.
        var off = SettingsFacts()
        (off.verified, off.anotherAccount, off.backupOn) = (false, true, false)
        off.account = .temporarilyUnavailable
        XCTAssertEqual(off.iCloudRow, .init(words: "Another account", warns: true))
        off.alertsOn = false
        XCTAssertEqual(off.iCloudRow, .init(words: "Another account", warns: true))
        off.backupOffByReset = true   // above that account on Home too
        XCTAssertEqual(off.iCloudRow, .init(words: "Backup off", warns: true))

        // What the owner switched off, or what only needs a moment: plain.
        var plain = SettingsFacts()
        plain.notifications = .init(authDenied: true)   // no other device seen
        XCTAssertEqual(plain.iCloudRow, .init(words: "Notifications off"))
        plain.alertsOn = false
        XCTAssertEqual(plain.iCloudRow, .init(words: "Alerts off"))
        plain.online = false   // full-112
        XCTAssertEqual(plain.iCloudRow, .init(words: "No network"))
        plain.verified = false
        plain.waitsForICloud = true
        XCTAssertEqual(plain.iCloudRow, .init(words: "Waiting for iCloud"))
        plain.account = .unknown
        XCTAssertEqual(plain.iCloudRow, .init(words: "Checking iCloud…"))
        plain.backupOn = false
        XCTAssertEqual(plain.iCloudRow, .init(words: "Backup off"))
        plain.pro = false
        XCTAssertEqual(plain.iCloudRow, .init(words: "Backup is Pro"))
        plain.pro = nil
        XCTAssertEqual(plain.iCloudRow, .init(words: ""), "nothing until the Pro check has answered")
    }

    /// The page's full sentences, one for each fault that has no words of its own beside a control: today's approved ones,
    /// with what to do after those that lacked it (A11, A12); and Allow where iOS can still be asked. Red: none.
    func testTheICloudPagesSentences() {
        func sentences(_ change: (inout SettingsFacts) -> Void) -> [String?] {
            var facts = SettingsFacts()
            facts.otherDeviceSeen = true
            change(&facts)
            return facts.iCloudFaults.map(\.sentence)
        }
        let change = " You can change this under iOS Settings → Apps → Malinois."
        XCTAssertEqual(sentences { $0.notifications = .init(authUndetermined: true) },
                       ["Alerts from your other devices can't be shown here until you allow notifications."])
        XCTAssertEqual(sentences { $0.notifications = .init(authDenied: true) },
                       ["Alerts from your other devices can't be shown here until you allow Notifications for Malinois under iOS "
                        + "Settings → Apps → Malinois."])
        XCTAssertEqual(sentences { $0.notifications = .init(registrationFailed: true) },
                       ["This device can't receive alerts from your other devices right now. Close Malinois and open it again to "
                        + "retry."])
        XCTAssertEqual(sentences { $0.notifications = .init(timeSensitiveOff: true, soundsOff: true) },
                       [MonitoringEngine.timeSensitiveOffLine + " " + MonitoringEngine.soundsOffLine + change])
        XCTAssertEqual(sentences { $0.refusal = .full }, [ArmCheck.iCloudFullLine])
        XCTAssertEqual(sentences { $0.refusal = .refused; $0.alertSetupOwed = true },
                       [HomeView.uploadRefusedNotice, "Alerts to your other devices through iCloud aren't set up yet. Malinois tries "
                        + "again each time you open this page; a test alert tries again too."], "both said, worst first")
        XCTAssertEqual(sentences { $0.failedChanges = ["One.", "Two."] }, ["One. Two."])
        XCTAssertEqual(sentences { $0.verified = false }, [nil], "the page's own heading says it, with its button")
        var asked = SettingsFacts()
        asked.otherDeviceSeen = true
        asked.notifications = .init(authUndetermined: true)
        XCTAssertEqual(asked.iCloudFaults.map(\.offersNotifications), [true])
        asked.notifications = .init(authDenied: true)
        XCTAssertEqual(asked.iCloudFaults.map(\.offersNotifications), [false], "refused: iOS asks once")
    }

    // MARK: - Tripwires

    /// The count only when every tripwire that is on can work; the approved words in their order (D1 to D4). Red: no rule.
    func testTheTripwiresRowOverEveryCombination() {
        var broken: [String] = [], count = 0
        for pro in [true, false] { for sound in [true, false] { for vision in [true, false] { for camera in [true, false] {
        for video in [AVAuthorizationStatus.authorized, .denied, .notDetermined] {
        for mic in [CameraController.MicrophonePermission.granted, .undetermined, .denied] {
        for readiness in [CameraReadiness.auto, .instant, .batterySaver] {
            count += 1
            var facts = SettingsFacts()
            facts.pro = pro
            facts.sensors = Set([.touch, .motion, .power] + (sound ? [.audio] : []) + (vision ? [.vision] : [])
                + (camera ? [SensorType.camera] : []))
            facts.camera = video
            facts.microphone = mic
            facts.readiness = readiness
            let row = facts.tripwiresRow
            let soundWorks = !sound || (pro && mic == .granted)
            let visionWorks = !vision || (pro && camera && video == .authorized && readiness != .batterySaver)
            let expected: SettingsFacts.Row = !pro && sound && vision ? .init(words: "Sound and Vision need Pro", warns: true)
                : !pro && sound ? .init(words: "Sound needs Pro", warns: true)
                : !pro && vision ? .init(words: "Vision needs Pro", warns: true)
                : !soundWorks ? .init(words: "Microphone access needed", warns: true)
                : !visionWorks ? .init(words: "Vision won't monitor", warns: true)
                : .init(words: "\(3 + (sound ? 1 : 0) + (vision ? 1 : 0)) of 5 on")
            let state = "Pro \(pro), sound \(sound), vision \(vision), Camera \(camera), \(video.rawValue), \(mic), \(readiness)"
            if row != expected { broken.append("\(state) says \(row), not \(expected)") }
            if facts.tripwiresFaults.isEmpty == row.warns { broken.append("row and page differ: " + state) }
        } } } } } } }
        report(broken, of: count)
        var facts = SettingsFacts()
        facts.sensors = [.motion, .power]
        XCTAssertEqual(facts.tripwiresRow.words, "3 of 5 on", "Touch always counts")
    }

    // MARK: - Capture

    /// What would really be captured, only when it can be; the approved words in their order (D2, D7, D8, D14). Red: no rule.
    func testTheCaptureRowOverEveryCombination() {
        var broken: [String] = [], count = 0
        for pro in [true, false] { for camera in [true, false] { for video in [AVAuthorizationStatus.authorized, .denied, .notDetermined] {
        for mic in [CameraController.MicrophonePermission.granted, .denied] { for audio in [true, false] { for vision in [true, false] {
        for position in CameraChoice.allCases { for multi in [true, false] { for mode in CaptureMode.allCases {
        for response in ResponseMode.allCases { for held in [false, true] {
            if position.needsVision, !vision { continue }   // switching Vision off returns the camera to Front (ADR 0012)
            count += 1
            var facts = SettingsFacts()
            facts.pro = pro
            facts.sensors = Set([.touch] + (camera ? [SensorType.camera] : []) + (vision && pro ? [.vision] : []))
            facts.camera = video
            facts.microphone = mic
            facts.clipAudio = audio
            facts.cameraPosition = position
            facts.multiCam = multi
            facts.captureMode = mode
            facts.responseMode = response
            facts.cameraHeld = held
            let row = facts.captureRow
            let clip = mode != .photo && response != .siren, long = mode == .clip5 || mode == .untilClear
            let bothRuns = position == .both && pro && multi
            let expected: SettingsFacts.Row
            if !camera { expected = .init(words: "Camera off")
            } else if video != .authorized { expected = .init(words: "Camera access needed", warns: true)
            } else if held { expected = .init(words: "Camera unavailable", warns: true)   // full-112
            } else if clip, audio, mic != .granted, !bothRuns { expected = .init(words: "Microphone access needed", warns: true)
            } else if !pro, position == .both { expected = .init(words: "Both needs Pro", warns: true)
            } else if !pro, clip, long { expected = .init(words: "Long clips need Pro", warns: true)
            } else if position == .both, !multi { expected = .init(words: "Can't use Both", warns: true)
            } else {
                let which = [CameraChoice.front: "Front", .rear: "Rear", .auto: "Auto", .both: "Both"][position] ?? "?"
                let what = !clip ? "photo" : [CaptureMode.clip3: "3 sec clip", .clip5: "5 sec clip",
                                              .untilClear: "until clear"][mode] ?? "?"
                expected = .init(words: which + " · " + what)
            }
            // Without Pro Vision does not run, so a saved Rear or Auto is not used either: the front camera is.
            let unused = !pro && position.needsVision && !row.warns && camera
            let state = "Pro \(pro), Camera \(camera), \(video.rawValue), \(mic), sound \(audio), \(position), two \(multi), "
                + "\(mode), \(response), held \(held)"
            if unused { if !row.words.hasPrefix("Front · ") { broken.append("\(state) says \(row): not what is used") }
            } else if row != expected { broken.append("\(state) says \(row), not \(expected)") }
            if facts.captureFaults.isEmpty == row.warns { broken.append("row and page differ: " + state) }
        } } } } } } } } } } }
        report(broken, of: count)
        var held = SettingsFacts()
        held.cameraHeld = true
        XCTAssertEqual(held.captureFaults.map(\.sentence), [MonitoringEngine.stuckCameraLine], "the arming screen's line, at the top")
    }

    // MARK: - Tripwire Response and Security

    /// D5. Red: no words.
    func testTheResponseRow() {
        for (mode, words) in [(ResponseMode.alert, "Silent alert"), (.stealth, "Stealth"), (.siren, "Siren")] {
            var facts = SettingsFacts()
            facts.responseMode = mode
            XCTAssertEqual(facts.responseRow, .init(words: words))
        }
    }

    /// The setting only when nothing is wrong (A8), then the passcode before the unlock (D15). Red: no rule.
    func testTheSecurityRowOverEveryCombination() {
        var broken: [String] = [], count = 0
        for missing in [true, false] { for on in [true, false] { for unusable in [true, false] { for required in [true, false] {
        for kind in [BiometricKind.faceID, .touchID] {
        for standing in [nil, BiometricBinding.Verdict.bound, .unbound, .changed, .sealed, .lasting] {
            count += 1
            var facts = SettingsFacts()
            facts.passcodeMissing = missing
            facts.unlockOn = on
            facts.unlockUnusable = unusable
            facts.requiresGuidedAccess = required
            facts.biometric = kind
            facts.unlockStanding = standing
            let name = kind == .faceID ? "Face ID" : "Touch ID"
            let expected: SettingsFacts.Row = missing ? .init(words: "No iPhone passcode", warns: true)
                : on && unusable ? .init(words: name + " not working", warns: true)
                : on && standing == .changed ? .init(words: name + " changed", warns: true)   // full-18
                : on && (standing == .unbound || standing == .lasting) ? .init(words: name + " not working", warns: true)
                : .init(words: required ? "Guided Access required" : "Guided Access not required")
            if facts.securityRow != expected {
                broken.append("\(missing) \(on) \(unusable) \(required) \(String(describing: standing)): \(facts.securityRow)")
            }
            if facts.securityFaults.isEmpty == facts.securityRow.warns { broken.append("row and page differ") }
        } } } } } }
        report(broken, of: count)
    }

    /// The page says the passcode's fault in the arming screen's approved words, with "iOS Settings" (A14). Red: none.
    func testTheSecurityPagesSentence() {
        var facts = SettingsFacts()
        facts.passcodeMissing = true
        facts.biometric = .faceID
        XCTAssertEqual(facts.securityFaults.map(\.sentence), ["This iPhone has no passcode, so a forced restart opens it and ends "
            + "Guided Access. Set one in iOS Settings → Face ID & Passcode."])
        facts.passcodeMissing = false
        facts.unlockOn = true
        facts.unlockUnusable = true
        XCTAssertEqual(facts.securityFaults.map(\.sentence), [nil], "said under its switch")
    }
}
