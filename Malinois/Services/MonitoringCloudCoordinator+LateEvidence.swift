//
//  MonitoringCloudCoordinator+LateEvidence.swift
//  Malinois
//
//  Camera evidence that finishes after the
//  capture deadline is stored on its event by the capture pipeline, which reopens the event for
//  upload. Nothing started that upload: the evidence waited for the next launch, foreground or
//  reconnect, which for a phone left armed could be hours.
//

import Foundation

extension MonitoringCloudCoordinator {
    /// Uploads camera evidence the pipeline stored after the response's own upload had run
    /// (`CapturePipelineHost`).
    func captureEvidenceStoredLate() { sweepAfterTheRunningOne() }

    /// Asks for a pending sweep that must not be lost. With none running, one starts now. With one
    /// running, which chose its records before the caller's became pending and may end without
    /// another pass, another is owed, and `endPendingSweep` starts it when that sweep ends, however
    /// long it runs and whatever the clock does (a ten-minute wait used to give up and
    /// ask anyway, and the single-flight guard turned it away); a plain request is owed the same, and an
    /// owed sweep runs only when something is still waiting to go up. Used for late evidence
    /// and a waiting clip attached late (`mediaAttachedLate`), for iCloud backup turned back
    /// on, for the re-uploads an iCloud encrypted-data reset asks and the iCloud-copies check
    /// asks, and through `sweepIfSomethingWaits` for what is waiting once the event log's wait for the unlock
    /// has ended, once the settings are read after a wait and once a launch's recovery has
    /// written its record at the unlock.
    func sweepAfterTheRunningOne() {
        if pendingSweepActive {
            sweepRerunOwed = true
        } else {
            let lifetime = retainHostForFiniteWork()
            Task { defer { lifetime.keepAlive() }; await retryPendingSync() }   // a sweep that starts first reads what is pending afresh
        }
    }
}
