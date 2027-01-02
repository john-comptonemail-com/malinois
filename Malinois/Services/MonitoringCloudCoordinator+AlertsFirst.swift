//
//  MonitoringCloudCoordinator+AlertsFirst.swift
//  Malinois
//
//  The owner's other devices are told of an event only if their alert is set up in the iCloud account before the event's record is made there
//  (ADR 0116). So Verify iCloud access sets the alerts up, and until that has worked once since, each run of waiting uploads tries it first (ADR
//  0100). A tamper's own upload is no run, and waits for nothing.
//

import CloudKit
import Foundation

extension MonitoringCloudCoordinator {
    /// How long a run waits for the alerts, all its passes together. What takes longer goes on by itself, and the run goes on without: evidence
    /// before alerts.
    nonisolated static let alertsFirstLimit: TimeInterval = 5

    /// Whether the account's alert subscriptions are wanted now: the owner's Cross-device alerts on, and the stored settings loaded, not the
    /// defaults that a launch before the first unlock holds.
    var alertsAreWanted: Bool { settings.notifyOtherDevices && !settings.awaitingUnlock }

    /// Whether something waits to go up that alerts the owner's other devices: an event, a disarm or a cancelled countdown, or an owed "disarmed"
    /// alert. No other status entry alerts anybody, nor does an event whose record went up already and whose photo alone still waits.
    var somethingThatAlertsWaits: Bool {
        eventStore.events.contains { event in
            guard event.cloudSyncState != .synced, event.stateChange.map({ CloudExfiltrator.disarmSignalWanted(kind: $0) }) ?? true else { return false }
            return backupAllows(event) && isForTheVerifiedAccount(event) && (event.isStateChange || !cloud.recordWentUp(event))
        } || owedAlertRows().contains(where: isForTheVerifiedAccount)
    }

    /// Whether `event` is bound to the account that this installation is verified for. One made under another account can't go up here, and nothing waits for it.
    func isForTheVerifiedAccount(_ event: Event) -> Bool {
        cloud.enrollment.enrolledAccount.map { cloud.enrollment.isBound(event, to: $0) } ?? false
    }

    /// Where the alerts are wanted and have not been set up once since this installation was verified, sets them up and waits for that, `limit` at
    /// most (`tryTheAlerts`). Answers what is left of the time, for a later pass of the same run, and an assertion that the caller ends once its
    /// uploads are handed out: locked in these seconds, the iPhone could otherwise stop Malinois before the first of them. No assertion where
    /// nothing was to be done.
    func setTheAlertsUpFirst(under lease: CloudEnrollment.Lease?,
                             within limit: TimeInterval = alertsFirstLimit) async -> (hold: BackgroundAssertion?, left: TimeInterval) {
        guard limit > 0, alertsAreWanted, cloud.enrollment.enrolledAccount != nil, !cloud.enrollment.alertsWereSetUp else { return (nil, limit) }
        let hold = BackgroundAssertion.begin("malinois-alerts-first"), began = ContinuousClock.now
        let tries = Task { await tryTheAlerts(under: lease) }
        let inTime: Void? = try? await CloudExfiltrator.awaitWithDeadline(limit, onDeadline: { tries.cancel() }, timeoutError: CKError(.networkFailure),
                                                                          start: { (resume: @escaping @Sendable (Result<Void, Error>) -> Void) in
            Task { await tries.value; resume(.success(())) }
        })
        return (hold, inTime == nil ? 0 : limit - (ContinuousClock.now - began) / Duration.seconds(Self.alertsSecond))
    }

    /// Sets the alerts up, or waits for a setup that runs already. For a run, which has a `lease`, one that failed, as on a connection that has only
    /// just come back, is tried again after a pause, half a second at first: the other devices never hear of an event whose record comes before their
    /// alert. Until it has worked, until nobody waits for it any more (cancelled), or until iCloud has named a wait of its own, which is kept.
    /// Verify iCloud access has no lease and tries once: its own run comes next.
    private func tryTheAlerts(under lease: CloudEnrollment.Lease?) async {
        var pause = 0.5
        while !Task.isCancelled, alertsAreWanted, cloud.alertSetupMayBegin {
            if let running = cloud.alertSetupUnderWay, lease.map({ $0 == running.lease }) ?? cloud.enrollment.isCurrent(running.lease) {
                _ = await running.work.value
            } else if let setup = beginAlertSetup(lease) {
                await setup.value
            } else {
                return
            }
            guard let lease, !cloud.enrollment.alertsWereSetUp, cloud.alertSetupMayBegin, cloud.enrollment.isCurrent(lease) else { return }
            try? await Task.sleep(for: .seconds(pause * Self.alertsSecond))
            pause *= 2
        }
    }

    /// A second of these waits: a test's deadlines may be shorter.
    private static var alertsSecond: Double {
        #if DEBUG
        return CloudExfiltrator.deadlineScaleForTesting
        #else
        return 1
        #endif
    }
}
