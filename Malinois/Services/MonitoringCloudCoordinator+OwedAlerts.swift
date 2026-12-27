//
//  MonitoringCloudCoordinator+OwedAlerts.swift
//  Malinois
//
//  The owed "disarmed" alerts (BACKLOG 265's group 3, part 2; docs/design/owner-told.md, part 2): a disarm's or a
//  cancelled countdown's alert that failed after its record landed is owed, and the pending sweep sends it again.
//

import Foundation

extension MonitoringCloudCoordinator {

    /// Reads the settings store's owed list once the settings have loaded (the engine's `settingsDidResolve`), joins at
    /// its end any alert owed before then, and saves the two. Never before: until the settings load, the store may stand
    /// its defaults in for the owner's values, and a write then would replace the owner's list (-18).
    func loadOwedDisarmAlerts() {
        guard !owedDisarmAlertsLoaded else { return }
        owedDisarmAlertsLoaded = true
        let stored = (UserDefaults.standard.stringArray(forKey: Self.owedDisarmAlertsKey) ?? []).compactMap(UUID.init(uuidString:))
        let joined = owedDisarmAlerts.reduce(stored) { Self.addingOwedDisarmAlert($1, to: $0) }
        owedDisarmAlerts = joined
        if joined != stored { saveOwedDisarmAlerts() }
    }

    /// A disarm's alert failed after its record landed: its event joins the owed list, once, at its end, the oldest
    /// dropped past `owedDisarmAlertsLimit`. The upload notes it before its row is marked synced (-20).
    func noteOwedDisarmAlert(_ id: UUID) {
        let next = Self.addingOwedDisarmAlert(id, to: owedDisarmAlerts)
        guard next != owedDisarmAlerts else { return }
        owedDisarmAlerts = next
        saveOwedDisarmAlerts()
    }

    /// The list saved, once it has been read: before that, what is owed waits in memory for the read to join it.
    private func saveOwedDisarmAlerts() {
        guard owedDisarmAlertsLoaded else { return }
        UserDefaults.standard.set(owedDisarmAlerts.map(\.uuidString), forKey: Self.owedDisarmAlertsKey)
    }

    /// The owed alerts that may go alone in a sweep pass now, oldest first: the event in the log, its row synced (a row
    /// pending again, after an encrypted-data reset say, goes as an ordinary upload, its alert behind its record), a
    /// disarm or a cancelled countdown, allowed by the backup rules and not held on this phone for good. What asks for a
    /// sweep and the follow-up's count read these; a pass also asks `authorizeUpload` under its lease (-6, -18, -35).
    func owedAlertRows() -> [Event] {
        guard !owedDisarmAlerts.isEmpty else { return [] }
        let owed = Set(owedDisarmAlerts)
        let rows = Dictionary(eventStore.events.lazy.filter { owed.contains($0.id) }.map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        return owedDisarmAlerts.compactMap { rows[$0] }.filter { event in
            guard event.cloudSyncState == .synced, let kind = event.stateChange,
                  CloudExfiltrator.disarmSignalWanted(kind: kind) else { return false }
            return backupAllows(event) && !cloud.enrollment.holdsForGood(event)
        }
    }

    /// An owed alert sent alone in a sweep pass, by its record name: what the pass reads of it, as of an upload. It went:
    /// the pass's own progress, as a row landing is, and it leaves the list at the pass's end. It failed: a failure in a
    /// row for the closed door, and it stays owed (-35), with a mark of its own in the run's order (`UploadRules`). Its
    /// record landed before, so it counts as landed for the late disarms' stand-in rule (-6).
    func sweepOwedAlert(_ event: Event) async -> SweepUploadOutcome {
        let refusalsBefore = refusalsNoted
        let answer = await cloud.pushDisarmSignal(event)
        noteAlertAnswer(answer, refusalsBefore: refusalsBefore)
        let sent = answer == .sent
        var refused = false
        if case .failed(let failure) = answer { refused = failure.answered }
        // Neither sent nor failed: no save was tried (`notAsked`).
        return SweepUploadOutcome(id: event.id, landed: sent, uploaded: true, alerted: sent, tried: !sent && answer != .notAsked,
                                  refused: refused, transient: sweepTransient)
    }

    /// A "disarmed" alert's answer as the refusals read it (part 3(b); -34): refused for a full iCloud, it notes one,
    /// unless a newer refusal was noted since its save began. A reset it met was flagged by the sender; the caller acts on
    /// it.
    func noteAlertAnswer(_ answer: CloudExfiltrator.AlertAnswer, refusalsBefore: Int) {
        guard case .failed(let failure) = answer, failure.quota, refusalsNoted == refusalsBefore else { return }
        noteRefusal(quota: true)
    }

    /// The owed list at a sweep pass's end (-6, -18, -29): an alert that went in the pass leaves it, behind its record or
    /// alone or as the stand-in (`sent`); one the pass muted leaves once the pass's late alert went; one whose event is
    /// gone from the log leaves once the log has been read; one held on this phone for good, or bound to an account other
    /// than the pass's, leaves unsent. One that failed, one the backup rules hold back and one the pass did not reach stay.
    func settleOwedDisarmAlerts(sent: Set<UUID>, muted: Set<UUID>, lateAlertWent: Bool, lease: CloudEnrollment.Lease?) {
        guard !owedDisarmAlerts.isEmpty else { return }
        let owed = Set(owedDisarmAlerts)
        let rows = Dictionary(eventStore.events.lazy.filter { owed.contains($0.id) }.map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        let leaving = owedDisarmAlerts.filter { id in
            if sent.contains(id) || (lateAlertWent && muted.contains(id)) { return true }
            guard let event = rows[id] else { return eventStore.hasReadTheLog }
            if cloud.enrollment.holdsForGood(event) { return true }
            guard let lease, cloud.enrollment.isCurrent(lease),
                  case .account(let owner) = cloud.enrollment.firstWriting(of: id) else { return false }
            return owner != lease.account
        }
        guard !leaving.isEmpty else { return }
        owedDisarmAlerts.removeAll { leaving.contains($0) }
        saveOwedDisarmAlerts()
    }
}
