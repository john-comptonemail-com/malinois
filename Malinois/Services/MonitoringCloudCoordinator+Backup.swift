//
//  MonitoringCloudCoordinator+Backup.swift
//  Malinois
//
//  The cloud coordinator's backup policy and settings hooks. ADR 0047.
//

import Foundation

extension MonitoringCloudCoordinator {
    /// Said on Home and on the arming and countdown screens while iCloud backup is off on Pro
    /// (item 120, F1): Home's row said "iCloud ready" and the arming screens said nothing. It says
    /// what Malinois does: it said new events "stay on this iPhone", whose own backups (iCloud
    /// Backup, a computer's) can copy them (item 168's deepseek-2).
    static let backupOffNotice = "iCloud backup is off: Malinois won't upload new events."

    /// Home's notice when the check of iCloud's copies finds this phone's records gone and queues `requeued` of them again
    /// (item 87), in the owner's approved words (item 273's (1), 2026-12-11), singular for one. With iCloud backup off
    /// they upload only once it is turned back on (claude-1 on 75). Pure; never asked for none (`checkCloudCopies`).
    nonisolated static func cloudReuploadNotice(requeued: Int, backupOn: Bool) -> String {
        let one = requeued == 1
        let found = "\(requeued) of this iPhone's events \(one ? "was" : "were") missing from iCloud, for example because "
            + "Malinois's iCloud data was deleted in iOS Settings. "
        return found + (backupOn ? "Malinois is uploading \(one ? "it" : "them") again."
            : "\(one ? "It" : "They") will upload again when you turn iCloud backup back on.")
    }

    /// Whether iCloud backup lets this record upload. While backup is off nothing does, except the entry recording
    /// that it was turned off, so the cloud log shows it even when its first upload fails. An event marked to stay on
    /// this phone never uploads, even once backup is on (the owner's rulings): one recorded while backup was off, or
    /// while the switch could not be read (ADR 0097); the store marks it when it is added. While the settings wait
    /// for the unlock (ADR 0055) nothing uploads either: the switch is not known yet, and the pending sweep reads the
    /// answer again once it is. The saved record is asked as well as the caller's copy, which an incident's or an
    /// interruption's writer sends without the store's mark; once the record's row has left the log, its binding, to
    /// no account, refuses the copy at every step of an upload (`CloudExfiltrator.mayUpload`).
    func backupAllows(_ event: Event) -> Bool {
        guard !settings.awaitingUnlock else { return false }   // the upload waits with the settings
        guard settings.cloudBackup else { return event.stateChange == Event.backupOffKind }
        if event.keptLocal == true { return false }
        return eventStore.events.first { $0.id == event.id }?.keptLocal != true
    }

    /// Turns iCloud backup on or off, only while disarmed and only once the settings are the owner's
    /// (ADR 0055): false when it refused for one of those two, true otherwise, also when the switch already stood as
    /// asked. Nothing else stops a change (ADR 0097's decision 4). The Settings switch asks
    /// for device authentication before turning it off; this records the change. Off is recorded before uploads stop, in
    /// the one entry that still uploads; on is recorded after, and a pending sweep then carries up what
    /// waited while backup was off (events recorded before it was turned off), once any sweep
    /// already running has ended (item 116, R4).
    @discardableResult
    func setCloudBackup(_ on: Bool) -> Bool {
        guard !sessionPhase.isUnderWay, !settings.awaitingUnlock else { return false }   // the screen's rule, kept here too (item 116)
        guard on != settings.cloudBackup else { return true }
        if !on { logStateChange(Event.backupOffKind) }
        settings.cloudBackup = on
        settings.save()
        refreshCloudReuploadNotice()   // the launch check's notice, in the words for the switch now (codex-1 on 76)
        guard on else { return true }
        logStateChange(Event.backupOnKind)
        sweepAfterTheRunningOne()
        return true
    }

    /// Wires the switch into the three places that apply it (first at init, before the settings' resolution can write a
    /// record; codex-12 on 1.8.2): the store marks an event that is to stay on this phone; the enrollment registers it
    /// to no account, which older versions honour too (item 116, R3); and the uploader reads the rule before every step
    /// (R2). A record is to stay unless backup is known to be on (`cloudBackupKnownOn`): recorded while backup is off,
    /// or while the settings wait for the unlock and the switch cannot be read (ADR 0097). While they wait nothing is
    /// sent either (ADR 0055).
    func watchBackupSetting() {
        eventStore.keepsNewEventsLocal = { [weak self] in self?.settings.cloudBackupKnownOn != true }
        cloud.enrollment.holdsNewEventsLocal = { [weak self] in self?.settings.cloudBackupKnownOn != true }
        cloud.backupPermits = { [weak self] event in self?.backupAllows(event) ?? false }
        cloud.backupOn = { [weak self] in self?.settings.cloudBackupKnownOn ?? false }
        cloud.proActive = { [weak self] in self?.entitlements.proActive ?? false }
    }
}
