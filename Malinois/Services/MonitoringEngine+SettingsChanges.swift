//
//  MonitoringEngine+SettingsChanges.swift
//  Malinois
//
//  The four changes Settings makes that iCloud or iOS answers later (BACKLOG 278; `SettingsChanges`): Verify iCloud
//  access, iCloud backup, Cross-device alerts and "Free up iCloud space". Each is begun here and goes on whether Settings
//  stays open or not; one under way is not begun again, whichever Settings asks. Settings shows what is kept here.
//

import Foundation

extension MonitoringEngine {
    // MARK: - The four changes

    /// Settings' Verify iCloud access: the engine's verification, as the first run's step runs it, and the no-account line
    /// when iCloud named no account before the device check (ADR 0113); not where iOS had none and has one again by the end,
    /// of which the line would be untrue (full-214).
    func startVerifyInSettings() {
        guard beginSettingsChange(.verify) else { return }
        let wasAbsent = cloud.accountState.isDefinitiveAbsence
        Task {
            let outcome = await verifyCloudAccess()
            let isBack = wasAbsent && cloud.accountState.isReady
            finishSettingsChange(.verify, line: outcome == .unavailable && !isBack ? FirstRunVerification.noAccountLine : nil)
        }
    }

    /// Settings' iCloud backup switch (item 115): off needs fresh device authentication, then the engine records it
    /// before uploads stop; on needs nothing. The engine changes it only while disarmed, checked again after Face ID
    /// (item 116).
    func startCloudBackupChange(_ on: Bool) {
        guard on != settings.cloudBackup, beginSettingsChange(.backup) else { return }
        guard !on else {
            finishSettingsChange(.backup, line: setCloudBackup(true) ? nil : SettingsChanges.backupStillOffLine)
            return
        }
        Task {
            guard await cloud.enrollment.ownerConfirms("Turn off iCloud backup for Malinois") else {
                finishSettingsChange(.backup, line: SettingsChanges.backupNotConfirmedLine)
                return
            }
            finishSettingsChange(.backup, line: setCloudBackup(false) ? nil : SettingsChanges.backupStillOnLine)
        }
    }

    /// Settings' Cross-device alerts switch, which controls the account's subscriptions. Off requires fresh device
    /// authentication; the local preference is saved only after the server confirms, so cancellation changes nothing.
    /// Without Pro only the preference changes, and where no account is verified (`alertsAreLocal`), off after the same
    /// authentication.
    func startAlertsChange(_ on: Bool) {
        guard beginSettingsChange(.alerts) else { return }
        guard entitlements.proActive else {
            settings.notifyOtherDevices = on
            settings.save()
            finishSettingsChange(.alerts, line: nil)
            return
        }
        Task {
            var local = false
            let landed = await Self.changeCrossDeviceAlerts(
                to: on, ask: { await NotificationPermission.requestIfUndetermined() },
                readAgain: { await self.refreshNotificationHealth() },   // the row and Home's line (gemini-4-neon-m2.4, GPT-6-m3.2)
                change: { on in
                    local = await self.alertsAreLocalNow()
                    guard local else { return await self.changeCrossDeviceAlerts(on) }   // it answers for the alert setup (GPT-6-m5.6)
                    if !on {
                        guard await self.cloud.enrollment.ownerConfirms(SettingsChanges.alertsOffHereReason) else { return false }
                        local = self.alertsAreLocal   // the account back meanwhile: "off" would be the account's
                        guard local else { return false }
                    }
                    self.noteAlertSetup(self.beginAlertSetup(), nothingOwed: !on)   // on: owed, for the account's return
                    return true
                })
            if landed {
                settings.notifyOtherDevices = on
                settings.save()
                // Settings' closing puts it on the record (ADR 0019). Closed already, that would be at the next arm, and
                // the log would say nothing of it until then. Begun while disarmed, whenever it ends (ADR 0095).
                if !settingsChanges.settingsOpen { recordProtectionChanges(armedSession: Event.noArmedSession) }
            }
            finishSettingsChange(.alerts, line: landed ? nil
                                    : local ? SettingsChanges.alertsStillOnLine : SettingsChanges.alertsNotConfirmedLine)
        }
    }

    /// Pure (unit-tested; full-81): whether the alerts switch is this iPhone's own: no account is verified here, none ever or
    /// another one seen since, or iOS says that there is none. Then no change of the account's alerts can be made, and a
    /// switch that waited for one could never go off, nor the watch's alerts, which follow it (ADR 0043). A verified
    /// iPhone that only waits for iCloud is not one: its change waits with it.
    nonisolated static func alertsAreLocal(verified: Bool, grantStands: Bool, account: CloudExfiltrator.AccountState) -> Bool {
        !verified && (!grantStands || account.isDefinitiveAbsence)
    }

    /// The same, as it is known now.
    private var alertsAreLocal: Bool {
        Self.alertsAreLocal(verified: cloud.enrollment.verified, grantStands: cloud.enrollment.grantStands, account: cloud.accountState)
    }

    /// The same, asked of iCloud first: where the verified account is back, the change is the account's.
    private func alertsAreLocalNow() async -> Bool {
        guard alertsAreLocal else { return false }
        _ = await cloud.acquireCloudLease()
        return alertsAreLocal
    }

    /// The switch's change, in its order: turned on, iOS's notification permission asked first if it never was, and the
    /// notifications read again at once (`readAgain`), whatever iCloud then answers, so the row below and Home no longer
    /// offer "Allow" after the owner's answer (GPT-6-m3.2); then the change in iCloud (`change`). Answers whether it
    /// landed.
    static func changeCrossDeviceAlerts(to enabled: Bool, ask: () async -> Void, readAgain: () async -> Void,
                                        change: (Bool) async -> Bool) async -> Bool {
        if enabled {
            await ask()
            await readAgain()
        }
        return await change(enabled)
    }

    /// The Manual retention mode's explicit purge (32.R2), Pro only. The 30-day protection floor is enforced by the cloud
    /// entry point using server dates, independent of the phone clock. Through `freeUpICloudSpace`, which writes its entry
    /// in the Event Log (item 235's A10).
    func startCleanUp(monthsOld months: Int) {
        guard entitlements.proActive, beginSettingsChange(.cleanUp) else { return }
        Task {
            let result = await freeUpICloudSpace(monthsOld: months)
            finishSettingsChange(.cleanUp, line: SettingsChanges.purgeNote(result), failed: result.failed)
        }
    }

    // MARK: - What is kept of them

    /// The iCloud page is open. An alert setup still owed is tried again: disarmed, nothing else would (full-113).
    func iCloudPageOpened() {
        editSettingsChanges { $0.iCloudPageOpened() }
        if alertSetupOwed { refreshAlertSetup() }
    }

    func iCloudPageClosed() { editSettingsChanges { $0.iCloudPageClosed() } }

    /// Settings is told to close, and may take a moment to go: what comes in it from here on has not been seen (mythos-117-4).
    func settingsToldToClose() { editSettingsChanges { $0.settingsToldToClose() } }

    /// The result of `change` is on screen: it goes when Settings next closes.
    func sawSettingsChange(_ change: SettingsChanges.Change) { editSettingsChanges { $0.saw(change) } }

    func settingsOpened() { editSettingsChanges { $0.settingsOpened() } }

    /// Settings has closed, by Done, a swipe, or Malinois leaving the screen.
    func settingsClosed() {
        AppSettings.noteResetSeen()
        editSettingsChanges { $0.settingsClosed() }
    }

    /// iOS answers another state of the iCloud account: Verify's no-account line was said of the account as it was.
    func accountStateChanged() { editSettingsChanges { $0.forget(.verify) } }

    private func beginSettingsChange(_ change: SettingsChanges.Change) -> Bool {
        editSettingsChanges { $0.begin(change) }
    }

    /// `failed`: whether `line`, when there is one, says that the change did not go through whole.
    private func finishSettingsChange(_ change: SettingsChanges.Change, line: String?, failed: Bool = true) {
        editSettingsChanges { $0.finish(change, line: line, failed: failed) }
    }

    /// Announced only when something changed: every screen that follows the engine draws again.
    @discardableResult
    private func editSettingsChanges<Answer>(_ edit: (inout SettingsChanges) -> Answer) -> Answer {
        var next = settingsChanges
        let answer = edit(&next)
        if next != settingsChanges { settingsChanges = next }
        return answer
    }
}
