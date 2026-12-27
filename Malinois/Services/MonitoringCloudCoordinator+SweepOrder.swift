//
//  MonitoringCloudCoordinator+SweepOrder.swift
//  Malinois
//
//  What failed in this launch's upload runs, kept for their order. The order itself, and what counts as a failure, are
//  `UploadRules`' (docs/design/1.17/icloud.md, step 1); the cloud coordinator owns the sweep and holds the marks.
//

import Foundation

extension MonitoringCloudCoordinator {
    /// A piece of work that a pass handed out has ended: one that failed is marked, so the next pass hands it out behind
    /// what was not yet tried. No mark for what Malinois stopped itself, the pass's `lease` no longer standing (iOS's
    /// account notice) or backup turned off, nor for a record that landed or changed meanwhile.
    func noteHowItEnded(_ work: UploadRules.Work, _ outcome: SweepUploadOutcome, lease: CloudEnrollment.Lease?) {
        let stillAllowed = backupAllows(work.event) && (lease.map { cloud.enrollment.isCurrent($0) } ?? true)
        guard UploadRules.end(landed: outcome.landed, tried: outcome.tried, stillAllowed: stillAllowed) == .failed,
              stillWaits(work.piece, sent: work.event, row: eventStore.events.first { $0.id == work.event.id }) else { return }
        uploadMarks.noteFailure(work)
    }

    /// A mark goes once its record is synced, by any way, once the record is no longer the one that was sent, or once it
    /// has left the log; an owed alert's, at the log's first change after the alert is owed no more (a mark for work that
    /// waits no more changes no order). Reads the log as it is about to be (`events`), as `pruneRefusedFiles` does.
    func pruneUploadMarks(in events: [Event]) {
        guard !uploadMarks.isEmpty else { return }
        let rows = Dictionary(events.lazy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        uploadMarks.keep { stillWaits($0, sent: $1, row: rows[$0.id]) }
    }

    /// Whether a marked piece of work still waits as it was sent; `row` is its record in the log.
    private func stillWaits(_ piece: UploadRules.Piece, sent: Event, row: Event?) -> Bool {
        guard let row else { return false }
        if piece.alert { return owedDisarmAlerts.contains(piece.id) }
        return row.cloudSyncState != .synced && Self.isAsSent(row, sent)
    }
}
