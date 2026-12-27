//
//  SettingsICloud.swift
//  Malinois
//
//  Settings' iCloud: the account and its verification, backup, the alerts to and from other devices, and the photos kept
//  (BACKLOG 278, step 4: a file of its own for each part of the form, with its words).
//

import SwiftUI

/// iCloud, whole: what is wrong with it, what goes there, who is told, and how long it is kept.
struct SettingsICloudPart: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var cloud: CloudExfiltrator
    @EnvironmentObject private var entitlements: ProEntitlements
    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var readings: SettingsReadings
    @ObservedObject private var enrollment = CloudEnrollment.shared
    @State private var showPurgeDialog = false

    private var facts: SettingsFacts {
        SettingsFacts(settings: settings, entitlements: entitlements, engine: engine, readings: readings, cloud: cloud,
                      enrollment: enrollment)
    }

    var body: some View {
        let facts = facts
        SettingsToFix(faults: facts.iCloudFaults, changes: engine.settingsChanges.failuresAtTheTop,
                      askForNotifications: allowNotifications)
        Section {
            if entitlements.proActive {
                VStack(alignment: .leading, spacing: 8) {
                    let waiting = facts.waitsForICloud
                    let heading = enrollment.verified ? "Cloud access verified"
                        : waiting ? SettingsView.waitingHeading : "Cloud access paused"
                    let captions = !waiting ? facts.accessCaptions   // none once the verification is lost (h3)
                        : [settings.cloudBackup ? SettingsView.waitingCaption : SettingsView.waitingCaptionBackupOff]
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if facts.headingWarns { SettingsWarningMark().settingsWarning() }
                        Text(heading)
                    }
                    .font(.headline)
                    .reportedOnScreen(heading)
                    MainActorForEach(captions, id: \.self) { caption in ReportedCaption(text: caption) }
                    if let caption = facts.networkCaption { ReportedCaption(text: caption) }   // full-112
                    if !enrollment.verified, !waiting {   // nothing to verify again while it only waits (A5)
                        let verifying = engine.settingsChanges.isRunning(.verify)
                        let label = verifying ? "Verifying…" : SettingsView.verifyAction
                        Button(label) { engine.startVerifyInSettings() }
                        .reportedTap(SettingsView.verifyAction)
                        .reportedOnScreen(label)
                        .disabled(!SettingsView.verifyAvailable(guidedAccess: readings.guidedAccess, busy: verifying,
                                                                disarmed: !engine.isUnderWay,
                                                                enrollmentDamaged: enrollment.isDamaged))
                        Text(SettingsView.verifyCaption(guidedAccess: readings.guidedAccess))
                            .font(.caption).foregroundStyle(.secondary)
                        if let line = engine.settingsChanges.line(.verify) {   // no account before the device check (ADR 0113)
                            SettingsChangeLine(change: .verify, line: line)
                        }
                    }
                }
            }
            HStack {
                Text("Account")
                Spacer()
                Text(cloud.accountState.displayName)
                    .modifier(AccountLook(ready: cloud.accountState.isReady, warns: facts.accountWarns))
            }
        }
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Device label").font(.caption).foregroundStyle(.secondary)
                // The placeholder IS the effective default (owner's ask, 2026-08-30): an
                // empty field shows exactly what the device will be called, in placeholder
                // grey — the standard type-to-override idiom — instead of a hypothetical
                // example beside a caption explaining the real fallback.
                TextField(DeviceInfo.marketingName(forIdentifier: DeviceInfo.modelIdentifier),
                          text: Binding(
                    get: { settings.deviceLabel },
                    set: { settings.deviceLabel = $0 }))
                Text(SettingsView.deviceLabelCaption)
                    .font(.caption).foregroundStyle(.secondary)
                    .reportedOnScreen(SettingsView.deviceLabelCaption)
            }
        }
        if entitlements.proActive {   // item 115
            Section {
                Toggle(isOn: Binding(
                    get: { settings.cloudBackup },
                    set: { engine.startCloudBackupChange($0) })) {
                    VStack(alignment: .leading) {
                        HStack {
                            if facts.backupOffByReset { SettingsWarningMark().settingsWarning() }   // not the owner's choice
                            Text("iCloud backup")
                        }
                        ReportedCaption(text: SettingsView.backupCaption)
                    }
                }
                .reportedSwitch(SettingsView.backupSwitchAction)
                .disabled(engine.settingsChanges.isRunning(.backup) || engine.isUnderWay)
                if let line = engine.settingsChanges.lineBesideItsControl(.backup) {
                    SettingsChangeLine(change: .backup, line: line)
                }
            }
        }
        Section {
            Toggle(isOn: Binding(
                get: { settings.notifyOtherDevices },
                set: { engine.startAlertsChange($0) })) {
                VStack(alignment: .leading) {
                    Text(SettingsView.alertsSwitchAction)
                    Text(SettingsView.alertsCaption)
                        .font(.caption).foregroundStyle(.secondary)
                        .reportedOnScreen(SettingsView.alertsCaption)
                    if facts.alertsAreLocal { ReportedCaption(text: SettingsView.alertsLocalCaption) }   // full-81
                }
            }
            .reportedSwitch(SettingsView.alertsSwitchAction)
            .disabled(engine.settingsChanges.isRunning(.alerts))
            if let line = engine.settingsChanges.lineBesideItsControl(.alerts) {
                SettingsChangeLine(change: .alerts, line: line)
            }
            if entitlements.proActive {
                TestAlertRow(engine: engine, showsCaption: true)   // ADR 0102
                    .disabled(engine.settingsChanges.isRunning(.alerts))   // not while the switch's change runs (GPT-6-m3.11)
            }
            // The notifications ask lives here too (owner, 2026-09-05): Home shows it only once
            // another device's evidence has arrived, and its Hide button points here.
            if entitlements.proActive, engine.notificationsRead {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Notifications on this device")
                        Spacer()
                        if facts.notifications.authDenied {   // the engine's reading, as the page's top has it (full-118)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                if facts.notificationsCount { SettingsWarningMark().font(.footnote) }
                                Text("Off")
                            }
                            .settingsWarning(facts.notificationsCount)
                        } else if !facts.notifications.authUndetermined {
                            // Green only where the alerts can be seen: a sentence here or at the top says otherwise (BACKLOG 290).
                            if facts.notificationsWork {
                                Text(SettingsView.notificationsAllowed).foregroundStyle(.green)
                                    .reportedOnScreen(SettingsView.notificationsAllowed)
                                    .reportedFact(SettingsView.notificationsAllowedInGreen)
                            } else {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    if facts.notificationsCount { SettingsWarningMark().font(.footnote) }
                                    Text(SettingsView.notificationsAllowed)
                                        .reportedOnScreen(SettingsView.notificationsAllowed)
                                }
                                .settingsWarning(facts.notificationsCount)
                            }
                        } else {
                            Button(SettingsView.notificationsAllow) { allowNotifications() }
                                .font(.caption.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
                                .reportedAction(SettingsView.notificationsAllow) { allowNotifications() }
                        }
                    }
                    Text(facts.notifications.authDenied
                         ? SettingsView.notificationsRefusedCaption
                         : "Needed only to show alerts from your other devices on this one; arming never needs it.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let sentence = facts.notificationsAside { ReportedCaption(text: sentence) }   // one iPhone: no warning
                }
            }
        }
        Section {
            Picker(selection: Binding(
                get: { settings.cloudRetention },
                set: { settings.cloudRetention = $0 })) {
                ForEach(CloudRetention.allCases) { @Sendable in Text($0.displayName).tag($0) }
            } label: {
                Text("iCloud Photo & Video Storage")
            }
            ReportedCaption(text: SettingsView.retentionCaption)
            if let caption = facts.cleanUpCaption { ReportedCaption(text: caption) }   // full-116
            let cleaning = engine.settingsChanges.isRunning(.cleanUp)
            if settings.cloudRetention == .manual {
                Button("Free up iCloud space…") { showPurgeDialog = true }
                    .reportedTap("Free up iCloud space…")
                    .disabled(cleaning || !entitlements.proActive)   // one at a time, and Pro's (item 278)
                    .reportedFact(SettingsView.freeUpReport(available: !cleaning && entitlements.proActive))
                    .confirmationDialog("Delete full-resolution photos and clips from iCloud?",
                                        isPresented: $showPurgeDialog, titleVisibility: .visible) {
                        purgeChoice(1)
                        purgeChoice(3)
                        purgeChoice(6)
                        purgeChoice(12)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(SettingsView.purgeMessage)
                    }
                    // A test that lays Settings out presses the choices of six and of twelve months (item 235's A10; BACKLOG 290),
                    // through the function the question's own buttons call.
                    .reportedDialog("Delete full-resolution photos and clips from iCloud?", isPresented: $showPurgeDialog,
                                    button: "Older than 6 months: Delete full-resolution photos and clips from iCloud?") { cleanUp(6) }
                    .reportedDialog("Delete full-resolution photos and clips from iCloud?", isPresented: $showPurgeDialog,
                                    button: "Older than 12 months: Delete full-resolution photos and clips from iCloud?") { cleanUp(12) }
                if entitlements.hasResolved, !entitlements.proActive {   // not before the Pro check has answered (A7)
                    Text(SettingsView.freeUpIsPro).font(.caption).foregroundStyle(.secondary)
                        .reportedOnScreen(SettingsView.freeUpIsPro)
                }
            }
            if cleaning {
                Text(SettingsChanges.deletingLine).font(.caption).foregroundStyle(.secondary)
                    .reportedOnScreen(SettingsChanges.deletingLine)
            } else if let line = engine.settingsChanges.lineBesideItsControl(.cleanUp) {
                SettingsChangeLine(change: .cleanUp, line: line, warns: engine.settingsChanges.failed(.cleanUp))
            }
        } footer: {
            if !entitlements.proActive {
                ReportedText(text: SettingsView.freeTierNote)
            }
        }
    }

    /// The notifications row's Allow: iOS's prompt, then its answer in the row and Home's line.
    private func allowNotifications() {
        Task {
            await NotificationPermission.requestIfUndetermined()
            await engine.refreshNotificationHealth()   // the row, and Home's line (gemini-4-neon-m2.4)
        }
    }

    /// The purge dialog's choice for photos and clips older than `months` (item 246: four buttons rather than a loop, as
    /// a fixed list needs none).
    private func purgeChoice(_ months: Int) -> some View {
        Button("Older than \(months) month\(months == 1 ? "" : "s")", role: .destructive) { cleanUp(months) }
    }

    /// What each of the question's four choices does: iCloud's full photos and clips older than `months` months are deleted. The
    /// age is the choice's own: one that is too short deletes for good what the owner meant to keep.
    private func cleanUp(_ months: Int) { engine.startCleanUp(monthsOld: months) }
}

/// The Account row's value: green when ready, amber when it warns, else grey.
private struct AccountLook: ViewModifier {
    let ready: Bool
    let warns: Bool

    func body(content: Content) -> some View {
        if ready { content.foregroundStyle(.green) } else {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if warns { SettingsWarningMark().font(.footnote) }
                content
            }
            .settingsWarning(warns)
        }
    }
}

extension SettingsView {
    /// The iCloud backup switch's caption (item 115). It also names the iPhone's own backups, which it does not
    /// control (Fable's fable-1 on 1.8 (75)).
    static let backupCaption = "Uploads this iPhone's events, photos and clips to your private iCloud, over mobile data and roaming too: up to about 1 GB for each armed session. Off: nothing new uploads (a file already being sent finishes), and events recorded while it is off are never uploaded, even after you turn it back on. Turning it off needs Face ID, Touch ID or your passcode and leaves an entry in your log, also sent to iCloud. While it is off, your other devices get no alerts from this iPhone through iCloud; your paired Apple Watch still gets them directly. This switch does not change your iPhone's own backups (iCloud Backup, or a backup made with a computer), which include Malinois's evidence when they are on."

    /// The iCloud backup switch, under which a test that lays out Settings presses it (item 278).
    static let backupSwitchAction = "iCloud backup"

    /// The alerts switch's name, which a test that lays out Settings presses it by (GPT-6-m4.9).
    static let alertsSwitchAction = "Cross-device alerts"

    /// The Cross-device alerts switch's caption, reported on screen for the tests that read Settings as shown. It names both
    /// paths (item 166's B2, Codex's codex-4): the account's iCloud alerts, which the switch removes for every device, and
    /// each iPhone's own alerts to its watch, which follow that iPhone's switch (ADR 0043). Another iPhone or iPad needs a
    /// PIN and iCloud access verified there, as only then does Malinois ask it for notifications (BACKLOG 286's mythos-2).
    static let alertsCaption = "When any device on this iCloud account is triggered or disarmed, alert every device on the account that can be reached. Turning this off needs fresh device authentication and removes the account's iCloud alerts for every device; turning it on restores them. Another device with alerts on may restore them, and each iPhone keeps sending its own alerts to its own Apple Watch until its own switch is off. Another iPhone or iPad gets these alerts once Malinois on it has a PIN, verified iCloud access and notifications allowed. An Apple Watch gets these alerts after Malinois has been opened on it once."

    /// The same switch where no account is verified (`MonitoringEngine.alertsAreLocal`; full-81).
    static let alertsLocalCaption = "Without verified iCloud access, this switch changes only this iPhone's own alerts to its Apple Watch. iCloud alerts that any device has set up stay on."

    /// The page's sentence on an alert setup still owed, for the iPhone in the owner's hand: the arming list's is for while
    /// armed. Opening the page tries again, and a test alert sets them up too (full-113).
    static let alertSetupOwedCaption = "Alerts to your other devices through iCloud aren't set up yet. Malinois tries again each time you open this page; a test alert tries again too."

    /// Under iCloud Photo & Video Storage, while the last automatic clean-up failed (full-116).
    static func cleanUpFailedCaption(_ at: Date) -> String {
        "The last automatic clean-up, on \(at.formatted(date: .abbreviated, time: .omitted)), didn't finish. Malinois tries again by itself."
    }

    /// The Verify iCloud access button's label, under which a test that hosts the screen presses it.
    static let verifyAction = "Verify iCloud access"

    /// The iCloud part's heading and caption while this verified iPhone only waits for iCloud (item 278's A5, mythos-23):
    /// Home's row's words, and what becomes of what it records, which with backup off is not uploaded.
    static let waitingHeading = HomeView.iCloudWaitingRow

    static let waitingCaption = "This iPhone is verified. What it records uploads once iCloud answers."

    static let waitingCaptionBackupOff = "This iPhone is verified."

    /// The notifications row's button and its answer, as a test that lays out Settings reads them (GPT-6-m4.9).
    static let notificationsAllow = "Allow"

    static let notificationsAllowed = "Allowed"

    /// That it is drawn in green, for a test. Never drawn.
    static let notificationsAllowedInGreen = "Notifications: allowed, in green"

    /// The notifications row's caption once iOS was refused, and the sentence at the page's top (item 278).
    static let notificationsRefusedCaption = "Alerts from your other devices can't be shown here until you allow Notifications for Malinois under iOS Settings → Apps → Malinois."

    /// Under the Device label: Home's list of the other armed devices goes by name (item 258's W8, Codex-2).
    static let deviceLabelCaption = "Names this device in evidence and on your other devices' Home. Leave blank to use "
        + "the model name shown; give two devices of the same model different labels."

    /// The iCloud page's footer on the free tier: Malinois uploads no evidence, but the iPhone's own backups can hold the
    /// evidence (fable-1; it said the evidence was "on this device only").
    static let freeTierNote = "iCloud backup and cross-device alerts are Pro. On the free tier, Malinois uploads no evidence; your iPhone's own backups (iCloud Backup, or a computer) can still include it."

    /// The iCloud Photo & Video Storage caption: the setting acts on every device's photos and clips, so the shortest
    /// one wins (fable-4).
    static let retentionCaption = "Applies to full-resolution photos and clips in iCloud, from all your devices: if they are set differently, the shortest setting wins. Event facts, thumbnails, and arm/disarm records are always kept. Events newer than 30 days are protected. Cleanup may wait until iCloud provides a sufficiently recent timestamp."

    /// Under "Free up iCloud space…", greyed without Pro (item 278's A7).
    static let freeUpIsPro = "Freeing up iCloud space is Pro."

    /// The question before a clean-up, under its title.
    static let purgeMessage = "Event facts, thumbnails, and arm/disarm records are kept. Events newer than 30 days are protected. A photo or clip that is no longer on the iPhone that recorded it will be gone for good. This cannot be undone."

    /// What the button "Free up iCloud space…" tells a test of whether it can be pressed (item 278). Never drawn.
    static func freeUpReport(available: Bool) -> String { "Free up iCloud space: " + (available ? "ready" : "greyed") }

    /// Pure (unit-tested; item 278's A5, mythos-23): whether this iPhone, verified before (`CloudEnrollment.grantStands`),
    /// only waits for iCloud: it is offline, or was just opened. Verifying again would do nothing for it. Not while iOS
    /// says what is wrong with the account, nor while the verification's record could not be saved (`saveFailed`), whose
    /// own words say what to do.
    static func waitsForICloud(_ account: CloudExfiltrator.AccountState, verified: Bool, grantStands: Bool,
                               saveFailed: Bool) -> Bool {
        guard !verified, grantStands, !saveFailed else { return false }
        // Not `account == .available || account == .unknown`: Swift 6.4.4 stops on that here in a Release build, in its
        // optimizer, so no archive could be made (item 278).
        switch account {
        case .available, .unknown: return true
        case .noAccount, .restricted, .temporarilyUnavailable, .error: return false
        }
    }

    /// Whether Verify iCloud access can be tapped (item 135): only while disarmed, not already verifying, and with
    /// Guided Access off. Under Guided Access iOS holds the Face ID / passcode sheet until it ends (BACKLOG 44) and
    /// `CloudEnrollment.deviceAuthentication` refuses at once, so a tap would do nothing visible.
    nonisolated static func verifyAvailable(guidedAccess: Bool, busy: Bool, disarmed: Bool,
                                            enrollmentDamaged: Bool = false) -> Bool {
        !busy && disarmed && !guidedAccess && !enrollmentDamaged   // a damaged record: it cannot succeed (ADR 0113)
    }

    /// The line under Verify iCloud access (item 135): while Guided Access is on, why the button is greyed out.
    nonisolated static func verifyCaption(guidedAccess: Bool) -> String {
        guidedAccess
            ? "End Guided Access to verify: iOS holds Face ID and passcode prompts until it ends."
            : "Uses Face ID, Touch ID, or your device passcode. End Guided Access before verifying. Evidence already tied to another or unknown account stays local."
    }
}
