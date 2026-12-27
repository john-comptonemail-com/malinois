//
//  Item278ReviewTests.swift
//  MalinoisTests
//
//  BACKLOG 278, what 1.17's full review found in Settings (2026-12-22), but for the unlock (`Item278UnlockTests`): Cross-device
//  alerts that could not be turned off with no verified account (full-81), Verify gone after another account signed in
//  (full-82), and the small ones: the network and a held camera on their rows (full-112), an alert setup owed (full-113), the
//  warning triangle spoken (full-115), a clean-up that fails (full-116), one reading of the notifications (full-118), a result that
//  comes under the privacy cover (full-213), Verify's late line (full-214), and Vision with Both cameras (full-1). Written before
//  the change, red at that commit; the tests named as guards pass on both sides. An iPad's Proximity (full-114) went with that
//  tripwire in 1.16.2.
//

import AVFoundation
import CloudKit
import SwiftUI
import UserNotifications
import XCTest
@testable import Malinois

@MainActor
final class Item278ReviewTests: XCTestCase {

    private static let onlyHere = "Without verified iCloud access, this switch changes only this iPhone's own alerts to its Apple "
        + "Watch. iCloud alerts that any device has set up stay on."
    private static let stillOn = "Cross-device alerts are still on: turning them off needs Face ID, Touch ID or your passcode, with "
        + "Guided Access ended."
    private static let notConfirmed = "iCloud could not confirm the change. Your local preference is unchanged; retry after "
        + "verifying iCloud access and ending Guided Access. Turning alerts off requires device authentication. A failed cloud "
        + "request may have changed some subscriptions."
    private static let offHere = "Turn off Cross-device alerts on this iPhone"
    private static let owed = "Alerts to your other devices through iCloud aren't set up yet. Malinois tries again each time you open "
        + "this page; a test alert tries again too."
    nonisolated private static let cleanUpKeys = ["lastRun", "lastAttempt", "lastFailure"].map { "com.malinois.cloudRetention." + $0 }
    private static let bothAndVision = "Vision watches through the front camera only. For a phone lying face down, choose Rear."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278Review")
        NotificationPermission.statusForTesting = { .authorized }
        NotificationPermission.requestForTesting = {}
    }

    override func tearDown() {
        NotificationPermission.statusForTesting = nil
        NotificationPermission.requestForTesting = nil
        for key in Self.cleanUpKeys { UserDefaults.standard.removeObject(forKey: key) }
        if let folder { EventStore.rootOverrideForTesting = folder }
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Cross-device alerts with no verified account (full-81)

    /// Never verified, signed in to iCloud or not, and signed out or in to another account after a verification: the alerts go off after
    /// the device check, for this iPhone alone, so that with backup off too nothing is in amber any more, but for that other account,
    /// which the row and the page go on saying as Home does (1.17's review by Mythos, finding 3); it goes on again
    /// without one; and iCloud is asked to change nothing. Red: the switch went back to on, and the row stayed amber.
    func testWithNoVerifiedAccountTheAlertsAreThisIPhonesToTurnOff() async throws {
        for (state, granted, account) in [("signed in, never verified", false, "account-a"), ("no account, never verified", false, nil),
                                          ("signed out since", true, nil), ("another account since", true, "account-b")]
        as [(String, Bool, String?)] {
            let check = Check()
            let phone = try await phone(granted: granted, signedInTo: account, check)
            let settings = try SettingsVisits(phone)
            let open = try await settings.open()
            await expect(open, shows: [Self.onlyHere], state)
            await press(SettingsView.backupSwitchAction, in: open)
            await press(SettingsView.alertsSwitchAction, in: open)
            let off = await Item265Rig.waitUntil(timeout: 5) { !phone.settings.notifyOtherDevices && !phone.settings.cloudBackup }
            XCTAssertTrue(off, "\(state): off")
            XCTAssertEqual(check.reasons.last, Self.offHere, "\(state): after the device check")
            try await goBack(in: open)
            let another = account == "account-b"
            await expect(open, shows: [another ? row("iCloud", "Another account", warns: true) : row("iCloud", "Backup off")], state)
            try await openSettingsPage(.iCloud, in: open)
            await settle()
            XCTAssertEqual(open.shown.contains(SettingsView.warningReport(true)), another, "\(state): in amber: \(open.shown)")
            let asked = check.reasons.count
            await press(SettingsView.alertsSwitchAction, in: open)
            let on = await Item265Rig.waitUntil(timeout: 5) { phone.settings.notifyOtherDevices }
            XCTAssertTrue(on, "\(state): on again")
            XCTAssertEqual(check.reasons.count, asked, "\(state): with no check")
            XCTAssertEqual(check.changes, 0, "\(state): nothing asked of iCloud")
            settings.end()
        }
    }

    /// The device check declined: the alerts stay on, and Settings says why in words that are true of it. Red: "iCloud could
    /// not confirm the change", and no check.
    func testWithTheDeviceCheckDeclinedTheAlertsStayOn() async throws {
        let check = Check()
        let phone = try await phone(granted: false, signedInTo: "account-a", check)
        check.answer = false
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await press(SettingsView.alertsSwitchAction, in: open)
        await expect(open, shows: [Self.stillOn])
        XCTAssertFalse(open.shown.contains(Self.notConfirmed), "\(open.shown)")
        XCTAssertTrue(phone.settings.notifyOtherDevices)
    }

    /// A verified iPhone's switch is the account's, as before: with iCloud not answering it stays on and says so; and once
    /// iCloud names the verified account again, though iOS last said there was none, turning it off removes the account's
    /// alerts. A guard: only the caption is new.
    func testAVerifiedIPhonesSwitchIsStillTheAccounts() async throws {
        let check = Check()
        let phone = try await phone(granted: true, signedInTo: "account-a", check)
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        phone.cloud.noteAccountChanged()
        await phone.cloud.refreshAccountState()
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await press(SettingsView.alertsSwitchAction, in: open)
        await expect(open, shows: [Self.notConfirmed])
        XCTAssertFalse(open.shown.contains(Self.onlyHere), "\(open.shown)")
        XCTAssertTrue(phone.settings.notifyOtherDevices, "still on: iCloud did not answer")

        phone.cloud.accountStatusForTesting = .noAccount
        await phone.cloud.refreshAccountState()
        phone.cloud.accountIdentityForTesting = { "account-a" }   // back, and iOS not asked since
        phone.cloud.accountStatusForTesting = .available
        await press(SettingsView.alertsSwitchAction, in: open)
        let off = await Item265Rig.waitUntil(timeout: 5) { !phone.settings.notifyOtherDevices }
        XCTAssertTrue(off, "off")
        XCTAssertEqual(check.changes, 1, "for the account")
        XCTAssertNotEqual(check.reasons.last, Self.offHere)
    }

    /// Whose the switch is, in every state: this iPhone's own where no account is verified, none ever or another one seen since,
    /// or where iOS says that there is none; the account's otherwise, also while a verified iPhone only waits. A guard.
    func testWhoseTheAlertsSwitchIs() {
        for (account, absent) in [(CloudExfiltrator.AccountState.available, false), (.unknown, false), (.temporarilyUnavailable, false),
                                  (.error("x"), false), (.noAccount, true), (.restricted, true)] {
            for grantStands in [true, false] {
                XCTAssertFalse(MonitoringEngine.alertsAreLocal(verified: true, grantStands: grantStands, account: account), "\(account)")
                XCTAssertEqual(MonitoringEngine.alertsAreLocal(verified: false, grantStands: grantStands, account: account),
                               !grantStands || absent, "\(account), \(grantStands)")
            }
        }
    }

    /// Alerts turned on where no account is verified are asked of no iCloud, so once the account is back they are still to be set
    /// up: Settings says so, and opening its iCloud page does it. Red: "Access verified", with no alert set up in the account.
    func testAlertsTurnedOnHereAreSetUpOnceTheAccountIsBack() async throws {
        let check = Check()
        let phone = try await phone(granted: true, signedInTo: nil, check)
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        for on in [false, true] {
            await press(SettingsView.alertsSwitchAction, in: open)
            let moved = await Item265Rig.waitUntil(timeout: 5) {
                phone.settings.notifyOtherDevices == on && !phone.engine.settingsChanges.isRunning(.alerts)
            }
            XCTAssertTrue(moved, "\(on)")
        }
        try await goBack(in: open)
        phone.cloud.accountIdentityForTesting = { "account-a" }
        phone.cloud.accountStatusForTesting = .available
        await phone.cloud.refreshAccountState()
        _ = await phone.cloud.acquireCloudLease()
        XCTAssertTrue(phone.enrollment.verified, "a control: the account is back")
        await expect(open, shows: [row("iCloud", "Alerts not set up", warns: true)])
        XCTAssertEqual(check.changes, 0, "a control: nothing asked of iCloud yet")
        try await openSettingsPage(.iCloud, in: open)
        let done = await Item265Rig.waitUntil(timeout: 5) { check.changes > 0 && !phone.engine.alertSetupOwed }
        XCTAssertTrue(done, "set up: \(check.changes)")
    }

    /// The verified account back while the device check is up: the switch is the account's by then, so "off" does not land here
    /// alone, and Settings says that it was not confirmed. Red: off, with every alert still set up in the account.
    func testAnOffWhoseAccountComesBackMeanwhileDoesNotLandHereAlone() async throws {
        let check = Check()
        let phone = try await phone(granted: true, signedInTo: nil, check)
        check.during = {
            phone.cloud.accountIdentityForTesting = { "account-a" }
            phone.cloud.accountStatusForTesting = .available
            await phone.cloud.refreshAccountState()
            _ = await phone.cloud.acquireCloudLease()
        }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await press(SettingsView.alertsSwitchAction, in: open)
        await expect(open, shows: [Self.notConfirmed])
        XCTAssertTrue(phone.enrollment.verified, "the device check was asked, and the account is back")
        XCTAssertTrue(phone.settings.notifyOtherDevices, "still on")
    }

    // MARK: - iOS's notice that the account changed (full-82)

    /// After iOS's notice, iCloud is asked once for the account's name: another account's brings Verify back, on a Settings
    /// that is open; the same account's says verified again. Red: "This iPhone is verified", waiting, and no button.
    func testAfterTheAccountNoticeSettingsKnowsWhoseAccountItIs() async throws {
        for (name, heading) in [("account-b", "Cloud access paused"), ("account-a", "Cloud access verified")] {
            let phone = try await phone(granted: true, signedInTo: "account-a", Check())
            let settings = try SettingsVisits(phone)
            let open = try await settings.open()
            await expect(open, shows: ["Cloud access verified"])
            var asked = 0
            phone.cloud.accountIdentityForTesting = {
                asked += 1
                return name
            }
            phone.cloud.noteAccountChanged()
            await expect(open, shows: [heading], name)
            XCTAssertEqual(asked, 1, "\(name): asked once")
            XCTAssertEqual(open.actions[SettingsView.verifyAction] != nil, name == "account-b", "\(name): Verify")
            settings.end()
        }
    }

    /// Where the notice's own lookup came to nothing, or its moment was missed, Settings asks as it opens: another account's name
    /// brings Verify back then. Red: the same words as before, until Home's next pull.
    func testOpeningSettingsAsksWhoseAccountItIs() async throws {
        let phone = try await phone(granted: true, signedInTo: "account-a", Check())
        var failed = 0
        phone.cloud.accountIdentityForTesting = {
            failed += 1
            throw CKError(.networkFailure)
        }
        phone.cloud.clearTransientFailure()
        phone.cloud.noteAccountChanged()
        let asked = await Item265Rig.waitUntil(timeout: 5) { failed > 0 }
        XCTAssertTrue(asked, "the notice's own lookup, which fails")
        await settle()
        XCTAssertNil(phone.cloud.lastTransientFailure, "and is nothing to the sweep")
        phone.cloud.accountIdentityForTesting = { "account-b" }   // iCloud answers now
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await expect(open, shows: ["Cloud access paused"])
        XCTAssertNotNil(open.actions[SettingsView.verifyAction], "Verify: \(open.actions.keys.sorted())")
    }

    /// The notice asks iCloud nothing where nothing could follow: an iPhone never verified, whose Verify button is there
    /// already; one iOS says is signed out; and one without Pro, where nothing else looks the account up either, so that
    /// another account seen for a moment can't hold what is recorded from then on. Red for the last.
    func testTheAccountNoticeAsksNothingWhereNothingCouldFollow() async throws {
        for (granted, account, pro) in [(false, "account-a", true), (true, nil, true), (true, "account-a", false)] as [(Bool, String?, Bool)] {
            let phone = try await phone(granted: granted, signedInTo: account, Check(), pro: pro)
            var asked = 0
            phone.cloud.accountIdentityForTesting = {
                asked += 1
                return account
            }
            phone.cloud.noteAccountChanged()
            await settle()
            XCTAssertEqual(asked, 0, "verified before: \(granted), signed in: \(account ?? "no"), Pro: \(pro)")
        }
    }

    // MARK: - The network, and a held camera (full-112)

    /// With the network gone after iCloud named the account, the row says so, plainly, and the page says what waits; back
    /// online, all is well again. With backup off nothing waits for a network. Red: "Access verified".
    func testTheNetworkGoneIsOnTheICloudRowAndPage() async throws {
        let phone = try await phone(granted: true, signedInTo: "account-a", Check())
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.overview)
        await expect(open, shows: [row("iCloud", "Access verified")])
        phone.engine.simulateConnectivityForTesting(online: false)
        await expect(open, shows: [row("iCloud", "No network")])
        try await openSettingsPage(.iCloud, in: open)
        await expect(open, shows: [ArmCheck.noNetworkUploadsLine])
        XCTAssertEqual(open.shown.filter { $0 == ArmCheck.noNetworkUploadsLine }.count, 2,
                       "at the top, and as the reason under the greyed test alert: \(open.shown)")
        phone.settings.notifyOtherDevices = false
        await expect(open, shows: [ArmCheck.noNetworkUploadsOnlyLine])
        XCTAssertFalse(open.shown.contains(SettingsView.warningReport(true)), "it needs only a moment: \(open.shown)")
        phone.settings.cloudBackup = false
        let gone = await Item265Rig.waitUntil(timeout: 5) { !open.shown.contains(ArmCheck.noNetworkUploadsOnlyLine) }
        XCTAssertTrue(gone, "backup off: \(open.shown)")
        phone.settings.cloudBackup = true
        phone.settings.notifyOtherDevices = true
        phone.engine.simulateConnectivityForTesting(online: true)
        try await goBack(in: open)
        await expect(open, shows: [row("iCloud", "Access verified")])
    }

    /// While a photo that never came back still holds the camera, after the disarm, Capture's row and page say that nothing
    /// can be captured; once it is back, neither does. Red: "Front · photo".
    func testAHeldCameraIsOnTheCaptureRowAndPage() async throws {
        let phone = try await Item265Rig.phone(timing: Item265CameraOwnershipTests.shortTiming) {
            $0.enabledSensors = [.touch, .motion, .camera]
            $0.captureMode = .photo
            $0.cameraReadiness = .instant
            $0.responseMode = .stealth
            $0.gracePeriodSeconds = 0
        }
        CloudEnrollment.sharedForTesting = phone.enrollment
        defer { phone.camera.releaseStills() }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        phone.camera.holdStills = true
        phone.engine.handleTrip(.motion)
        let held = await Item265Rig.waitUntil(timeout: 6) { phone.engine.capturePipeline.holdsExpiredCapture }
        XCTAssertTrue(held, "a control: the photo's time ran out, the camera still held")
        phone.engine.disarm()
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.overview)
        await expect(open, shows: [row("Capture", "Camera unavailable", warns: true)])
        try await openSettingsPage(.capture, in: open)
        await expect(open, shows: [SettingsView.fixReport("Camera unavailable"), MonitoringEngine.stuckCameraLine])
        phone.camera.releaseStills()
        let gone = await Item265Rig.waitUntil(timeout: 5) { !open.shown.contains(MonitoringEngine.stuckCameraLine) }
        XCTAssertTrue(gone, "the camera is back: \(open.shown)")
        try await goBack(in: open)
        await expect(open, shows: [row("Capture", "Front · photo")])
    }

    /// A photo that gets stuck while Settings is open is on Capture's row when it does, on an iPhone where nothing else would
    /// draw the row again. Red: the good value stood.
    func testACameraThatGetsStuckWhileSettingsIsOpenIsOnItsRow() async throws {
        var timing = Item265CameraOwnershipTests.shortTiming
        timing.captureFinalizationDeadline = 4
        let phone = try await Item265Rig.phone(pro: false, timing: timing) {
            $0.enabledSensors = [.touch, .motion, .camera]
            $0.captureMode = .photo
            $0.cameraReadiness = .instant
            $0.responseMode = .stealth
            $0.gracePeriodSeconds = 0
        }
        CloudEnrollment.sharedForTesting = phone.enrollment
        defer { phone.camera.releaseStills() }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        phone.camera.holdStills = true
        phone.engine.handleTrip(.motion)
        let taken = await Item265Rig.waitUntil(timeout: 5) { !phone.camera.stills.isEmpty }
        XCTAssertTrue(taken, "a control: the photo is being taken")
        phone.engine.disarm()
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.overview)
        await expect(open, shows: [row("Capture", "Front · photo")])
        XCTAssertFalse(phone.engine.capturePipeline.holdsExpiredCapture, "a control: not stuck yet")
        let stuck = await Item265Rig.waitUntil(timeout: 12) { phone.engine.capturePipeline.holdsExpiredCapture }
        XCTAssertTrue(stuck, "a control: stuck now")
        await expect(open, shows: [row("Capture", "Camera unavailable", warns: true)])
    }

    // MARK: - An alert setup owed (full-113)

    /// An alert setup that got no answer, still owed after the disarm: Settings says so without the arming screen's promise
    /// for while armed, and opening its iCloud page tries again, so that it clears once iCloud answers. Red: the arming
    /// screen's words, and nothing tried.
    func testOpeningTheICloudPageTriesAnOwedAlertSetupAgain() async throws {
        let phone = try await phone(granted: true, signedInTo: "account-a", Check())
        let saves = Count()
        phone.cloud.subscriptionSaveForTesting = { _ in
            saves.count += 1
            return saves.lands
        }
        phone.engine.alertSetupOwed = true
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.overview)
        await expect(open, shows: [row("iCloud", "Alerts not set up", warns: true)])
        XCTAssertEqual(saves.count, 0, "the overview tries nothing")
        try await openSettingsPage(.iCloud, in: open)
        await expect(open, shows: [SettingsView.fixReport("Alerts not set up"), Self.owed])
        let tried = await Item265Rig.waitUntil(timeout: 5) { saves.count > 0 }
        XCTAssertTrue(tried, "tried again")
        XCTAssertFalse(open.shown.contains(ArmCheck.alertSetupOwedLine), "\(open.shown)")
        saves.lands = true
        try await goBack(in: open)
        try await openSettingsPage(.iCloud, in: open)
        let done = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.alertSetupOwed && !open.shown.contains(Self.owed) }
        XCTAssertTrue(done, "set up: \(open.shown)")
    }

    // MARK: - The triangle, spoken (full-115)

    /// Every triangle that marks a warning on the overview and on a page says "Warning" to VoiceOver, as the words beside it
    /// can be a plain value elsewhere; with nothing to warn of there is none. Red: VoiceOver skipped them.
    func testTheWarningTriangleIsSpoken() async throws {
        let phone = try await phone(granted: true, signedInTo: "account-a", Check())
        phone.engine.setNotificationFactsForTesting(.init(authDenied: true))
        NotificationPermission.statusForTesting = { .denied }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        func spoken(_ open: OnScreenRecorder) -> Int { open.shown.filter { $0 == "Spoken: Warning" }.count }
        var open = try await settings.open(.overview)
        await expect(open, shows: [row("iCloud", "Notifications off")])
        XCTAssertEqual(spoken(open), 0, "one iPhone: a plain value")
        await settings.close()
        let at = Date().addingTimeInterval(-60)
        phone.store.add(Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced, sourceDevice: "iPad mini"))
        open = try await settings.open(.overview)
        await expect(open, shows: [row("iCloud", "Notifications off", warns: true)])
        XCTAssertEqual(spoken(open), 1, "the row's: \(open.shown)")
        try await openSettingsPage(.iCloud, in: open)
        await expect(open, shows: [SettingsView.fixReport("Notifications off")])
        XCTAssertEqual(spoken(open), 2, "the group's at the top, and the notifications row's beside Off: \(open.shown)")
    }

    // MARK: - A clean-up that fails (full-116)

    /// An automatic clean-up that failed is said under its picker, plainly, until one goes through; not with a period that
    /// deletes nothing. Red: nobody was told.
    func testAnAutomaticCleanUpThatFailedIsSaid() async throws {
        let phone = try await phone(granted: true, signedInTo: "account-a", Check()) { $0.cloudRetention = .months6 }
        let line = "The last automatic clean-up, on \(Date().formatted(date: .abbreviated, time: .omitted)), didn't finish. "
            + "Malinois tries again by itself."
        for works in [false, true] {
            for key in Self.cleanUpKeys where !key.hasSuffix("lastFailure") { UserDefaults.standard.removeObject(forKey: key) }
            phone.cloud.retentionAccessForTesting = access(works: works)
            await phone.engine.enforceCloudRetentionIfDue()
            for retention in [CloudRetention.months6, .manual] {
                phone.settings.cloudRetention = retention
                let settings = try SettingsVisits(phone)
                let open = try await settings.open()
                await expect(open, shows: [SettingsView.retentionCaption])
                XCTAssertEqual(open.shown.contains(line), !works && retention == .months6, "\(works) \(retention): \(open.shown)")
                XCTAssertFalse(open.shown.contains(SettingsView.warningReport(true)), "plainly: \(open.shown)")
                settings.end()
            }
            phone.settings.cloudRetention = .months6
        }
    }

    /// A clean-up started here that fails is in amber beside its button, as the other changes that fail are; one that goes
    /// through is not. Red: in grey.
    func testACleanUpStartedHereThatFailsIsInAmber() async throws {
        let failed = "Some records couldn't be deleted - check iCloud and try again."
        for (works, line) in [(false, failed), (true, "Deleted full media from 0 event(s).")] {
            let phone = try await phone(granted: true, signedInTo: "account-a", Check()) { $0.cloudRetention = .manual }
            phone.cloud.retentionAccessForTesting = access(works: works)
            let settings = try SettingsVisits(phone)
            let open = try await settings.open()
            await press("Free up iCloud space…", in: open)
            await press("Older than 6 months: Delete full-resolution photos and clips from iCloud?", in: open)
            await expect(open, shows: [line])
            XCTAssertEqual(open.shown.contains(SettingsView.warningReport(true)), !works, "\(line): \(open.shown)")
            settings.end()
        }
    }

    // MARK: - One reading of the notifications, and of another device (full-118)

    /// The notifications row follows what the engine reads of iOS while Settings is open, as the row on the overview and the
    /// line at the page's top do. Red: it kept "Allowed".
    func testTheNotificationsRowFollowsTheEnginesReading() async throws {
        let phone = try await phone(granted: true, signedInTo: "account-a", Check())
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await expect(open, shows: [SettingsView.notificationsAllowed])
        phone.engine.setNotificationFactsForTesting(.init(authDenied: true))
        let followed = await Item265Rig.waitUntil(timeout: 5) { !open.shown.contains(SettingsView.notificationsAllowed) }
        XCTAssertTrue(followed, "\(open.shown)")
        phone.engine.setNotificationFactsForTesting(.init(authUndetermined: true))
        let offered = await Item265Rig.waitUntil(timeout: 5) { open.actions[SettingsView.notificationsAllow] != nil }
        XCTAssertTrue(offered, "\(open.shown)")
    }

    /// Another device's first record, which arrives while Settings is open, counts once the pull that brought it ends, the
    /// launch's or any other (Home's, or the one an alert starts), or once Malinois is active again. Red: only at the next
    /// opening, and then for any other pull.
    func testAnotherDevicesFirstRecordCountsWhileSettingsIsOpen() async throws {
        for way in ["the launch's pull", "in front again", "any other pull"] {
            let phone = try await phone(granted: true, signedInTo: "account-a", Check())
            NotificationPermission.statusForTesting = { .denied }
            phone.engine.setNotificationFactsForTesting(.init(authDenied: true))
            let settings = try SettingsVisits(phone)
            let open = try await settings.open(.overview)
            await expect(open, shows: [row("iCloud", "Notifications off")])
            if way == "the launch's pull" { phone.engine.cloudCoordinator.cloudRestoreInProgress = true }
            if way == "in front again" { settings.phase = .inactive }
            await settle()   // the pull begun, or Malinois behind its cover, before the record comes
            let at = Date().addingTimeInterval(-60)
            phone.store.add(Event(startDate: at, endDate: at, triggeredSensors: [.motion], cloudSyncState: .synced,
                                  sourceDevice: "iPad mini"))
            await settle()
            if way == "the launch's pull" { phone.engine.cloudCoordinator.cloudRestoreInProgress = false }
            if way == "in front again" { settings.phase = .active }
            if way == "any other pull" { phone.engine.eventCount = phone.store.events.count }   // as each pull does at its end
            await expect(open, shows: [row("iCloud", "Notifications off", warns: true)], way)
            settings.end()
            NotificationPermission.statusForTesting = { .authorized }
        }
    }

    // MARK: - A result under the privacy cover (full-213)

    /// A change's result that comes while Malinois is behind its privacy cover has not been seen: Settings closing then, as it
    /// does when Malinois leaves the screen, keeps it for the next time; back in front it has been. Red: lost unread.
    func testAResultThatCameUnderThePrivacyCoverWaits() async throws {
        for cameBack in [false, true] {
            let phone = try await phone(granted: true, signedInTo: "account-a", Check()) { $0.cloudRetention = .manual }
            let answer = Item265Gate()
            defer { answer.open() }
            phone.cloud.retentionAccessForTesting = access(works: true, answer)
            let settings = try SettingsVisits(phone)
            var open = try await settings.open()
            await press("Free up iCloud space…", in: open)
            await press("Older than 6 months: Delete full-resolution photos and clips from iCloud?", in: open)
            let underWay = await Item265Rig.waitUntil(timeout: 5) { answer.waiting }
            XCTAssertTrue(underWay, "under way")
            settings.phase = .inactive
            await settle()
            answer.open()
            let line = "Deleted full media from 0 event(s)."
            await expect(open, shows: [line])
            if cameBack {
                settings.phase = .active
                await settle()
            }
            await settings.close()
            settings.phase = .active
            open = try await settings.open()
            await expect(open, shows: [SettingsView.retentionCaption])
            XCTAssertEqual(open.shown.contains(line), !cameBack, "came back: \(cameBack): \(open.shown)")
            settings.end()
        }
    }

    // MARK: - Verify's late line (full-214)

    /// Verify's "iCloud isn't available" is not said once iOS has an account again, though the attempt began while there was
    /// none and ends after. Red: it stood under an account that is there.
    func testVerifysNoAccountLineIsNotSaidOnceTheAccountIsBack() async throws {
        let phone = try await phone(granted: false, signedInTo: nil, Check())
        let lookup = Item265Gate()
        defer { lookup.open() }
        phone.cloud.accountIdentityForTesting = {
            await lookup.wait()
            return nil
        }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await press(SettingsView.verifyAction, in: open)
        let underWay = await Item265Rig.waitUntil(timeout: 5) { lookup.waiting }
        XCTAssertTrue(underWay, "Verify is under way")
        phone.cloud.accountStatusForTesting = .available
        await phone.cloud.refreshAccountState()
        lookup.open()
        let ended = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.settingsChanges.isRunning(.verify) }
        XCTAssertTrue(ended, "Verify has ended")
        await settle()
        XCTAssertFalse(open.shown.contains(FirstRunVerification.noAccountLine), "\(open.shown)")
    }

    /// It is said, as before, where iOS had only not answered yet and the lookup then failed: the attempt came to nothing, and
    /// no other line says so. Red: the button came back with no word.
    func testVerifysNoAccountLineIsSaidWhereNoAccountCameBack() async throws {
        let phone = try await phone(granted: false, signedInTo: "account-a", Check())
        phone.cloud.accountStatusForTesting = .error("x")
        await phone.cloud.refreshAccountState()
        let lookup = Item265Gate()
        defer { lookup.open() }
        phone.cloud.accountIdentityForTesting = {
            await lookup.wait()
            throw CKError(.networkFailure)
        }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open()
        await press(SettingsView.verifyAction, in: open)
        let underWay = await Item265Rig.waitUntil(timeout: 5) { lookup.waiting }
        XCTAssertTrue(underWay, "Verify is under way")
        phone.cloud.accountStatusForTesting = .available
        await phone.cloud.refreshAccountState()
        lookup.open()
        await expect(open, shows: [FirstRunVerification.noAccountLine])
    }

    // MARK: - Vision with Both cameras (full-1)

    /// Settings no longer sends a phone that lies face down to Both, whose Vision then sees the table, and says so under Both
    /// while Vision is on. Red: the hint named Both, and Both's caption said nothing of Vision.
    func testBothIsNotForVisionOnAPhoneLyingFaceDown() throws {
        XCTAssertEqual(CameraChoice.faceDownVisionHint, "For a phone lying face down, set Capture → Which camera to Rear, so that Vision "
            + "watches the room. With Both, Vision watches through the front camera, which then faces the table.")
        for (position, vision, twoCameras, status, said) in [
            (CameraChoice.both, true, true, ProEntitlements.Status.trial, true), (.both, true, false, .trial, true),
            (.both, false, true, .trial, false), (.rear, true, true, .trial, false), (.both, true, true, .free, false),
        ] {
            let camera = FakeCamera()
            camera.supportsMultiCam = twoCameras
            let shown = try settingsShownOnScreen(.capture, status: status, camera: camera) {
                $0.enabledSensors = vision ? [.touch, .camera, .vision] : [.touch, .camera]
                $0.cameraPosition = position
            }
            XCTAssertEqual(shown.contains(Self.bothAndVision), said, "\(position), Vision \(vision), \(status): \(shown)")
        }
    }

    /// Both says nothing of what Vision sees where Vision does not watch at all: Camera off, refused, or on Battery saver, of which
    /// the Tripwires page warns. Red: "Vision watches through the front camera only".
    func testBothSaysNothingOfAVisionThatDoesNotWatch() throws {
        for (state, permission, configure) in [
            ("Camera off", .authorized, { $0.enabledSensors = [.touch, .vision] }), ("refused", .denied, { _ in }),
            ("Battery saver", .authorized, { $0.cameraReadiness = .batterySaver }),
        ] as [(String, AVAuthorizationStatus, (AppSettings) -> Void)] {
            let camera = FakeCamera()
            camera.supportsMultiCam = true
            camera.videoPermission = permission
            let shown = try settingsShownOnScreen(.capture, camera: camera) {
                $0.enabledSensors = [.touch, .camera, .vision]
                $0.cameraPosition = .both
                configure($0)
            }
            XCTAssertFalse(shown.contains(Self.bothAndVision), "\(state): \(shown)")
        }
    }

    // MARK: - Helpers

    @MainActor private final class Count {
        var count = 0
        var lands = false
    }

    /// The device check of one phone: its answer, each reason it was asked for, and how often iCloud's alerts were changed.
    @MainActor private final class Check {
        var answer = true
        var reasons: [String] = []
        var changes = 0
        /// What happens while the check is up.
        var during: (@MainActor () async -> Void)?
    }

    /// The test's folder, in which each phone has a log of its own.
    nonisolated(unsafe) private var folder: URL?   // set and read on the main thread

    private func aLogOfItsOwn() throws {
        let folder = try XCTUnwrap(folder ?? EventStore.rootOverrideForTesting)
        self.folder = folder
        EventStore.rootOverrideForTesting = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    /// A Pro phone, verified for "account-a" when `granted`, whose iCloud account is `signedInTo` now, none for nil.
    private func phone(granted: Bool, signedInTo account: String?, _ check: Check, pro: Bool = true,
                       _ configure: (AppSettings) -> Void = { _ in }) async throws -> Item265Phone {
        try aLogOfItsOwn()
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { reason in
            check.reasons.append(reason)
            if let during = check.during { await during() }
            return check.answer
        })
        if granted {
            let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
            XCTAssertTrue(verified, "a verified installation")
        }
        let phone = try await Item265Rig.phone(enrollment: enrollment, pro: pro, configure: configure)
        CloudEnrollment.sharedForTesting = enrollment
        phone.cloud.accountIdentityForTesting = { account }
        phone.cloud.accountStatusForTesting = account == nil ? .noAccount : .available
        phone.cloud.subscriptionRemovalForTesting = { _ in
            check.changes += 1
            return true
        }
        phone.cloud.subscriptionSaveForTesting = { _ in
            check.changes += 1
            return true
        }
        await phone.cloud.refreshAccountState()
        _ = await phone.cloud.acquireCloudLease()
        await Item265Rig.launchReadIsOver(phone)
        XCTAssertEqual(enrollment.verified, granted && account == "account-a", "a control")
        check.changes = 0
        return phone
    }

    /// iCloud's part of a clean-up: nothing old enough to delete, or no answer at all; waiting at `answer` first.
    private func access(works: Bool, _ answer: Item265Gate? = nil) -> CloudExfiltrator.RetentionAccess {
        CloudExfiltrator.RetentionAccess(
            serverDate: { type in
                if let answer { await answer.wait() }
                return works && type == CloudExfiltrator.stateRecordTypeV2 ? Date() : nil
            },
            mediaEvents: { _, _ in ([], true) }, beatRecords: { _, _ in [:] }, delete: { .deletedAll($0) })
    }

    private func row(_ name: String, _ words: String, warns: Bool = false) -> String {
        SettingsView.rowReport(name, .init(words: words, warns: warns))
    }

    /// Time for something that should not happen to happen.
    private func settle() async { try? await Task.sleep(for: .milliseconds(300)) }

    private func press(_ action: String, in open: OnScreenRecorder, file: StaticString = #filePath, line: UInt = #line) async {
        let offered = await Item265Rig.waitUntil(timeout: 5) { open.actions[action] != nil }
        XCTAssertTrue(offered, "\(action): \(open.actions.keys.sorted())", file: file, line: line)
        open.actions[action]?()
    }

    private func goBack(in open: OnScreenRecorder, file: StaticString = #filePath, line: UInt = #line) async throws {
        await press(SettingsPage.backAction, in: open, file: file, line: line)
        let back = await Item265Rig.waitUntil(timeout: 5) {
            open.shown.contains(SettingsPage.overview.mark)
                && !SettingsPage.allCases.contains { $0 != .overview && open.shown.contains($0.mark) }
        }
        XCTAssertTrue(back, "back on the overview: \(open.shown)", file: file, line: line)
    }

    /// Waits until `open` shows `shows`, and a moment more.
    private func expect(_ open: OnScreenRecorder, shows: [String], _ state: String = "",
                        file: StaticString = #filePath, line: UInt = #line) async {
        _ = await Item265Rig.waitUntil(timeout: 5) { shows.allSatisfy(open.shown.contains) }
        await settle()
        for text in shows { XCTAssertTrue(open.shown.contains(text), "\(state) \(text): \(open.shown)", file: file, line: line) }
    }
}
