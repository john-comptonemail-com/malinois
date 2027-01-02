//
//  MonitoringEngine+AlertsLook.swift
//  Malinois
//
//  Malinois asks iCloud now and then whether the alerts to the owner's other devices are still there, and says it where they aren't: on Home, in
//  Settings and, once in each armed session and once between two, in the Event Log (ADR 0135). It doesn't turn them on again by itself.
//

import Foundation

/// What Malinois knows of the account's alerts from asking iCloud for them, in memory: after a start the next look says it again. That it is in the
/// Event Log already is asked of the log itself.
struct AlertsLook {
    /// Two whole answers in a row found alerts off, for this account; `some`: one of the two.
    struct Off: Equatable {
        let some: Bool
        let account: String
    }

    var off: Off?
    /// When iCloud was last asked by a look, on the clock that no setting moves.
    var lastAsked: ContinuousClock.Instant?
    /// When an alert setup, a test alert or a change of the switch last began or ended.
    var lastChange: ContinuousClock.Instant?
    /// When a setup, a test alert or a change of the switch here last did its work.
    var lastDone: ContinuousClock.Instant?
    var isRunning = false
}

extension MonitoringEngine {
    /// Who wants to know. Home as it comes up and the five-minute check ask at most every 15 minutes, somebody who pulls Home down or opens Settings'
    /// iCloud page at most once a minute.
    enum AlertsLookAsker {
        case homeCameUp, armedCheck, pulledDown, settingsPage

        var spacing: Duration {
            switch self {
            case .homeCameUp, .armedCheck: .seconds(15 * 60)
            case .pulledDown, .settingsPage: .seconds(60)
            }
        }
    }

    /// Whether iCloud's alerts were found off, though Cross-device alerts is on here: nil where nothing says so, true where one of the two was.
    /// Turned off here, with iCloud backup off, or under another account it is not said.
    var alertsFoundOff: Bool? {
        guard let off = cloudCoordinator.alertsLook.off, alertsAreLookedAfter, cloud.enrollment.enrolledAccount == off.account else { return nil }
        return off.some
    }

    /// The owner wants the alerts, and this installation is verified, with no other account seen since.
    private var alertsAreLookedAfter: Bool { alertSubscriptionWanted && settings.cloudBackup && cloud.enrollment.grantStands }

    /// Looks whether the account's alerts are there, if `asker` may ask now. Off counts only after two whole answers, ten seconds apart, with no setup, test
    /// or change of the switch begun since: any other answer changes nothing. Where they were never all set up since iCloud access was verified, nobody took
    /// anything away: the setup that is still to be done is done. So is one that failed and is still owed, which says first what it finds off.
    func lookAtTheAlerts(_ asker: AlertsLookAsker) {
        guard mayLookAtTheAlerts(asker) else { return }
        cloudCoordinator.alertsLook.lastAsked = lapseNow
        guard cloud.enrollment.alertsWereSetUp, !alertSetupOwed else { refreshAlertSetup(); return }
        cloudCoordinator.alertsLook.isRunning = true
        let generation = alertSetupGeneration
        let stillCounts = cloud.automaticSetupWanted { [weak self] in
            guard let self else { return false }
            return alertsAreLookedAfter && alertSetupGeneration == generation
        }
        let pause = cloudCoordinator.alertsLookAgainAfter
        Task { [cloud, weak self] in
            defer { self?.cloudCoordinator.alertsLook.isRunning = false }
            guard let first = await cloud.lookAtTheAlerts(stillCounts: stillCounts) else { return }
            guard first.found != .on else { self?.cloudCoordinator.alertsLook.off = nil; return }
            try? await Task.sleep(for: pause)
            guard let second = await cloud.lookAtTheAlerts(stillCounts: stillCounts), second.lease == first.lease, let self else { return }
            guard second.found != .on else { cloudCoordinator.alertsLook.off = nil; return }
            cloudCoordinator.alertsLook.off = .init(some: second.found == .someOff, account: second.lease.account)
            noteAlertsFoundOff(second.found)
        }
    }

    private func mayLookAtTheAlerts(_ asker: AlertsLookAsker) -> Bool {
        let look = cloudCoordinator.alertsLook
        guard !look.isRunning, alertsAreLookedAfter, cloudCoordinator.connectivity.observedOnline else { return false }
        // iOS says what the account is, and Home and Settings with it; not read yet, the look's own question to iCloud finds out.
        switch cloud.accountState {
        case .available, .unknown: break
        case .noAccount, .restricted, .temporarilyUnavailable, .error: return false
        }
        let now = lapseNow
        if let asked = look.lastAsked, now - asked < asker.spacing { return false }
        // iCloud's list may lag behind a change made here.
        if let changed = look.lastChange, now - changed < .seconds(60) { return false }
        return true
    }

    /// A setup has found alerts off, and is about to put them back (ADR 0135, decision 4). iCloud's list may lag behind this iPhone's own last setup or change,
    /// and the Event Log would accuse another device of what nobody did.
    func aSetupFoundAlertsOff(_ found: CloudExfiltrator.AlertsFound) {
        if let done = cloudCoordinator.alertsLook.lastDone, lapseNow - done < .seconds(60) { return }
        noteAlertsFoundOff(found)
    }

    /// The Event Log says it once in an armed session, and once between two (ADR 0135, decision 3). Written as it is found, before a setup puts the alerts back.
    func noteAlertsFoundOff(_ found: CloudExfiltrator.AlertsFound) {
        eventStore.whenTheReadingHasSettled { [weak self] in
            guard let self, !logSaysAlertsWereOff else { return }
            logStateChange(.fixed(found == .off ? .iCloudAlertsOff : .iCloudAlertsPartlyOff))
        }
    }

    /// Whether the log has such an entry of this armed session, or, with none live, one made since the last arm. Asked of the log, so there is nothing to
    /// save beside it: no stop comes between the entry and a note of it, and a full iPhone has neither or both.
    private var logSaysAlertsWereOff: Bool { !cloudCoordinator.entriesOfThisTime([.iCloudAlertsOff, .iCloudAlertsPartlyOff]).isEmpty }
}
