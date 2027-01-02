//
//  MonitoringCloudCoordinator+DisarmAgain.swift
//  Malinois
//
//  A disarm, or a cancelled countdown, that didn't reach iCloud, as on a weak connection. The five-minute check ended with the disarm, and until it is
//  there the owner's other devices go on listing this iPhone as armed, and no alert tells them that a PIN was used. So it is sent again while Malinois
//  runs: at once, and then every five minutes (ADR 0092).
//

import Foundation

/// The tries, while a disarm waits: what keeps them coming, and iOS's extra seconds for the first of them.
@MainActor
struct DisarmTries {
    var timer: Timer?
    var hold: BackgroundAssertion?
}

extension MonitoringCloudCoordinator {
    /// Whether a disarm or a cancelled countdown of this iPhone's waits to go up, its record or its alert.
    var aDisarmWaits: Bool {
        eventStore.events.contains { event in
            guard event.cloudSyncState != .synced, let kind = event.stateChange, CloudExfiltrator.disarmSignalWanted(kind: kind) else { return false }
            return backupAllows(event) && isForTheVerifiedAccount(event)
        } || owedAlertRows().contains(where: isForTheVerifiedAccount)
    }

    /// A disarm's or a cancelled countdown's own sending has just failed: a run at once, which sends the newest disarm first and comes again by itself while a
    /// network shows, and iOS's extra seconds for it from now, before those of the failed sending are given back. Locked now, the iPhone still makes a try or two.
    func aDisarmDidNotGetThrough() {
        guard aDisarmWaits else { return }
        disarmTries.hold?.end()
        disarmTries.hold = BackgroundAssertion.begin("malinois-disarm-again")
        keepTryingTheDisarm()
        tryTheDisarmAgain()
    }

    /// Asked as a run ends, whatever began it, a start's and a return's too: while a disarm still waits it is tried every five minutes, and once it is in
    /// iCloud, once an armed session's own check has taken over, or with backup off, no more.
    func keepTryingTheDisarm() {
        guard aDisarmWaits, !sessionPhase.isLive else {
            disarmTries.timer?.invalidate()
            disarmTries.hold?.end()
            disarmTries = DisarmTries()
            return
        }
        guard disarmTries.timer == nil else { return }
        disarmTries.timer = Timer.commonMode(interval: timing.heartbeatInterval, repeats: true) { [weak self] in self?.tryTheDisarmAgain() }
    }

    /// Without a network this only looks: its return starts a run by itself.
    private func tryTheDisarmAgain() {
        guard aDisarmWaits, !sessionPhase.isLive else { return keepTryingTheDisarm() }
        guard connectivity.observedOnline else { return }
        sweepAfterTheRunningOne()
    }
}
