//
//  MonitoringEngine+SettingsGuard.swift
//  Malinois
//
//  ADR 0055: the launch work that reads the settings runs once they
//  are resolved, which on a launch before the first unlock after a restart is at the unlock, not at init. The
//  protection-settings baseline lives here with it: adopted from the owner's settings, never from the
//  defaults a sealed store stands in for. Kept apart from MonitoringEngine.swift, which sat at the lint size limits.
//

import Foundation

extension MonitoringEngine {
    /// Runs the launch work that reads the settings once they are resolved (ADR 0055): at once on an unlocked launch,
    /// at the unlock on a launch before it. Called from init.
    func runLaunchWorkWhenSettingsResolve() {
        settings.whenResolved { [weak self] waited in self?.settingsDidResolve(afterWaiting: waited) }
    }

    /// The launch work itself: the first-use protection baseline and the device name. After a wait, what the launch's
    /// uploads held back for the switch's answer goes now: whatever the switch says, when anything waits that its
    /// answer allows, the "backup turned off" entry with backup off among it, by the condition the end of
    /// the event log's wait asks with, so that whichever of the two comes last asks.
    func settingsDidResolve(afterWaiting waited: Bool) {
        if settings.wasResetAtLoad {
            recordSettingsReset()
        } else if !settings.wereLost {   // at a later start after a loss there is nothing to adopt either
            takeTheBaselinesPeriodIfNoneStored()
            adoptProtectionSettingsIfNeeded()
        }
        refreshDeviceName()
        // What the settings store keeps for the owner is read once it holds the owner's values:
        // the owed "disarmed" alerts, before the sweep below asks whether anything waits, and Home's notice
        // of a skipped re-arm.
        cloudCoordinator.loadOwedDisarmAlerts()
        showSavedReArmSkippedNotice()
        showSavedInterruptedSessionNotice()   // and Home's line that an armed session was interrupted
        if waited { sweepIfSomethingWaits() }
    }

    // MARK: - The protection-settings baseline

    /// The protection settings as the log last recorded them, kept on this device.
    nonisolated private static let recordedProtectionKey = "com.malinois.protection.recorded"

    /// The protection settings as the log last recorded them; nil when none can be read. The automatic clean-up acts on
    /// their period, never on the picker's live value (ADR 0114).
    nonisolated static func recordedProtection() -> ProtectionSettings? {
        UserDefaults.standard.data(forKey: recordedProtectionKey).flatMap { try? StoredJSON.decode(ProtectionSettings.self, from: $0) }
    }

    /// An install that never had its settings stored, with a baseline the log recorded, is an update from an earlier
    /// version, not a new install (ADR 0114): it goes on with the baseline's period, or 12 months, every earlier version's
    /// default, where the baseline has none. No change entry; the settings are stored with it.
    private func takeTheBaselinesPeriodIfNoneStored() {
        guard settings.noneStoredAtLoad, let recorded = Self.recordedProtection() else { return }
        settings.cloudRetention = recorded.cloudRetention ?? .months12
        settings.save()
    }

    /// Adopts the settings present at launch only when there is no readable recorded baseline.
    /// Writes no audit row: existing configuration is history, not an edit. A valid baseline
    /// must survive relaunch unchanged so an edit made before the app ended is not forgotten; one
    /// recorded before 1.8.2, or before 1.18, only gains the settings it lacks, as they are now.
    private func adoptProtectionSettingsIfNeeded() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.recordedProtectionKey),
           let recorded = try? StoredJSON.decode(ProtectionSettings.self, from: data) {
            let filled = recorded.fillingMissing(from: ProtectionSettings(settings))
            if filled != recorded, let data = try? JSONEncoder().encode(filled) {
                defaults.set(data, forKey: Self.recordedProtectionKey)
            }
            return
        }
        if let data = try? JSONEncoder().encode(ProtectionSettings(settings)) {
            defaults.set(data, forKey: Self.recordedProtectionKey)
        }
    }

    /// The stored settings could not be decoded and were reset to their defaults (ADR 0049), which no one chose in
    /// Settings: one record says so, and the reset settings become the
    /// baseline, so the next comparison writes no edit "in Settings" for them and those after it are real edits.
    /// Once, across the app ending first: the reset is noted until its record and baseline are
    /// written, and its record takes the note's identity, so only that record stands for it, never another device's
    /// copy or an earlier reset; a note that holds none is given one before the record is written. The record
    /// is written once the event log's reading has settled, against the log as read, so one already there is not written
    /// again over its saved row (ADR 0098's decision 6), and the note goes once the record is on disk (ADR 0099). A reset
    /// made by this load has its record's binding registered at once, before that wait, so a stop in the wait
    /// leaves the account as it was at the reset.
    private func recordSettingsReset() {
        let id = settings.notedResetID()
        // Made in this run: its record's binding now, before the record waits for the reading, as a Delete's goes with its
        // note.
        if settings.resetInThisRun { cloud.enrollment.registerSettingsResetRecord(id) }
        eventStore.whenTheReadingHasSettled { [weak self] in self?.writeSettingsResetRecord(id) }
        // After a loss they are nobody's yet, and iOS may have the owner's again at the next start: compared with these, each of the owner's would be told as
        // switched in Settings (`theSettingsAreTheOwners`).
        guard !settings.wereLost else { return }
        if let data = try? JSONEncoder().encode(ProtectionSettings(settings)) {
            UserDefaults.standard.set(data, forKey: Self.recordedProtectionKey)
        }
    }

    /// The reset's record, the reading settled: none where this phone's own row of it is in the log. In the run of the
    /// reset it is its first writing, by the backup rule; from the note of a reset an earlier launch made, it is written
    /// again, going only where its first writing went, and held where nothing names an account (ADR 0098).
    /// Written again, it waits while the enrollment file is sealed, the
    /// note owing it at the next launch.
    private func writeSettingsResetRecord(_ id: UUID) {
        if !eventStore.events.contains(where: { $0.id == id && !$0.isMirrored }) {
            if settings.resetInThisRun {
                logStateChange(.fixed(.settingsReset), id: id)
            } else if !logWrittenAgain(.fixed(.settingsReset), id: id, at: nil, noteSays: nil) {
                return
            }
        }
        eventStore.whenOnDisk(id) { [weak self] in self?.settings.noteResetRecorded() }
    }

    /// Compares the protection settings with the
    /// ones last recorded, writes one audit record per change, and remembers them. Called when
    /// Settings closes and at every arm, so a change is on the record before the next session
    /// whatever path it took, the app ended with Settings open included; and since 1.17 when a change of the alerts
    /// lands after Settings has closed, where `armedSession` says that it names none. Launch establishes a
    /// missing baseline before Settings can edit it; an unreadable baseline here is adopted
    /// without inventing history. Never while the settings wait for the unlock: the defaults are not the owner's
    /// settings, so a comparison would report changes nobody made (ADR 0055). Nor after a loss, until they are the owner's (ADR 0141).
    ///
    /// They are remembered once their entries are on the storage: at once where the journal took each, as nearly always, otherwise with
    /// the first save of the log that has them. Malinois closed before that compares them again, and records the change after all.
    /// In this run they count as recorded meanwhile, so that none is written twice.
    func recordProtectionChanges(armedSession: String? = nil) {
        guard !settings.awaitingUnlock, !settings.wereLost else { return }
        let current = ProtectionSettings(settings)
        guard let recorded = protectionAwaitingTheLog ?? Self.recordedProtection() else { return remember(current) }
        var last: Event?, isOnDisk = protectionAwaitingTheLog == nil
        let compared = frontWasChosen ? current : current.withTheCameraThatVisionTookAlong(from: recorded)
        for kind in ProtectionSettings.changeKinds(from: recorded, to: compared) {
            last = logStateChange(.settingChanged(kind), armedSession: armedSession)
            if eventStore.journalDegraded { isOnDisk = false }
        }
        if isOnDisk { return remember(compared) }
        guard let last else { return }   // nothing new, and an earlier change still waits for its entry
        remember(compared, onceOnDisk: last.id)
    }

    /// The owner is in Settings, behind the PIN, or their own arm has gone live: after a loss the settings are theirs from here (ADR 0141), and what a later change
    /// is compared with. The entry on the loss stands for them. A re-arm that is still owed from before is given up: the owner is there, and its countdown would come
    /// by surprise.
    func theSettingsAreTheOwners() {
        guard settings.wereLost else { return }
        saved.reArmDeclined()
        settings.areTheOwnersChoice()
        remember(ProtectionSettings(settings))
    }

    private func remember(_ recorded: ProtectionSettings) {
        if let data = try? JSONEncoder().encode(recorded) { UserDefaults.standard.set(data, forKey: Self.recordedProtectionKey) }
    }

    /// Until `entry` is on the storage they count as recorded in this run alone; a later change waits for its own.
    private func remember(_ recorded: ProtectionSettings, onceOnDisk entry: UUID) {
        protectionAwaitingTheLog = recorded
        eventStore.whenOnDisk(entry) { [weak self] in
            guard let self, protectionAwaitingTheLog == recorded else { return }
            protectionAwaitingTheLog = nil
            remember(recorded)
        }
    }

    /// The Face ID or Touch ID unlock has gone off, on a PIN screen (ADR 0056) or in Settings, as `verdict` found it: an entry
    /// at once, not at the next arm, since whoever stands there may close the screen and say nothing. For
    /// changed faces or fingers it gives the reason; otherwise it is the setting's own, where the log last had the unlock on.
    /// The settings last recorded have it off from then on: Settings' closing writes no second entry, and an unlock turned on
    /// again first is a change, not what was there before. They are stored once the entry is on the storage, as with every other change
    /// (`recordProtectionChanges`). Nothing else that waits for Settings' closing is recorded with it.
    func noteUnlockTurnedOff(_ verdict: BiometricBinding.Verdict) {
        guard !settings.awaitingUnlock else { return }
        settings.save()
        var recorded = protectionAwaitingTheLog ?? Self.recordedProtection(), entry: Event?
        if verdict == .changed {
            entry = logStateChange(.fixed(.unlockEnrollmentChanged))
        } else if recorded?.biometricUnlock == true {
            entry = logStateChange(.settingChanged(Event.protectionChangeKind("biometricUnlock", on: false)))
        }
        recorded?.biometricUnlock = false
        guard let recorded else { return }
        // An earlier change that still waits for its entry waits on with this one, the unlock off in it too: saved as it was, it would
        // put the unlock back to on. With no entry of its own, it was off there already.
        if protectionAwaitingTheLog != nil || (entry != nil && eventStore.journalDegraded) {
            if let entry { remember(recorded, onceOnDisk: entry.id) }
        } else {
            remember(recorded)
        }
    }
}
