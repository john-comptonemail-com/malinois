//
//  MonitoringCloudCoordinator+CloudRetention.swift
//  Malinois
//
//  The cloud coordinator's retention, beat-trail trimming and account-binding upkeep.
//  Stored coordination state lives in the coordinator core.
//

import Foundation
import OSLog
import Combine
import UIKit
import AVFoundation
import UserNotifications

extension MonitoringCloudCoordinator {

    /// Stamped only on an honestly-clean purge (the single stamp of earlier versions lives on as the
    /// success key, so existing devices carry their cadence over without a re-purge storm).
    private static let cloudRetentionLastRunKey = "com.malinois.cloudRetention.lastRun"

    /// Stamped before every attempt — the short-backoff half of the purge's cadence.
    private static let cloudRetentionLastAttemptKey = "com.malinois.cloudRetention.lastAttempt"

    /// When the last automatic clean-up failed, until one goes through.
    private static let cloudRetentionLastFailureKey = "com.malinois.cloudRetention.lastFailure"
    static var automaticCleanUpFailedAt: Date? { UserDefaults.standard.object(forKey: cloudRetentionLastFailureKey) as? Date }

    /// Pure (unit-tested): the automatic purge runs at most about daily on SUCCESS, and a
    /// failed attempt retries after a short backoff instead of waiting the full day
    /// — but never a hot loop: every attempt, failed included, backs off at least an hour. A saved time later than now
    /// (the clock moved back, or a damaged or edited store) is no recent run, as in the test alert's rule: the purge is
    /// due, and its stamps replace it.
    nonisolated static func autoPurgeDue(lastSuccess: Date?, lastAttempt: Date?, now: Date) -> Bool {
        if let elapsed = lastSuccess.map({ now.timeIntervalSince($0) }), elapsed >= 0 && elapsed < 20 * 3600 { return false }
        if let elapsed = lastAttempt.map({ now.timeIntervalSince($0) }), elapsed >= 0 && elapsed < 3600 { return false }
        return true
    }

    /// When a pass last found no photo or clip to delete, and for which period.
    nonisolated static let nothingWasThereKey = "com.malinois.retention.nothingWasThere"

    /// Whether a pass for `months` found nothing to delete within the last week, less the hours by which a daily pass may come early. A time later than now,
    /// after a clock set back, is no look.
    nonisolated static func nothingWasThere(for months: Int, now: Date) -> Bool {
        guard let last = UserDefaults.standard.dictionary(forKey: nothingWasThereKey), last["months"] as? Int == months,
              let at = last["at"] as? Date else { return false }
        let since = now.timeIntervalSince(at)
        return since >= 0 && since < (7 * 24 - 4) * 3600
    }

    private static func noteWhetherAnythingWasThere(_ result: CloudExfiltrator.CloudPurgeResult, for months: Int) {
        guard !result.failed, !result.stopped, result.eventsDeleted == 0 else { return UserDefaults.standard.removeObject(forKey: nothingWasThereKey) }
        UserDefaults.standard.set(["months": months, "at": Date()] as [String: Any], forKey: nothingWasThereKey)
    }

    /// The most watches one retention pass hands over for trimming: a year of nightly watches is
    /// hundreds, and each is a fetch and a delete, so a first pass works through them over a few
    /// days.
    nonisolated static let beatTrimSessionsPerPass = 50

    /// The watches waiting for their trails to be trimmed, shared with log migration.
    static func beatSessions() -> [BeatSession] { BeatSessionRegistry.read() }

    private static func saveBeatSessions(_ sessions: [BeatSession]) {
        BeatSessionRegistry.save(sessions)
    }

    /// A watch going live joins the list, after
    /// the log's own arm records if they were never added.
    func registerBeatSession(_ session: BeatSession) {
        seedBeatSessionsIfNeeded()
        var sessions = Self.beatSessions()
        guard !sessions.contains(where: { $0.id == session.id }) else { return }
        sessions.append(session)
        Self.saveBeatSessions(sessions)
    }

    /// Pure (unit-tested): the watches waiting, with the log's own arm records added that are
    /// not there yet (once, for watches from before the list existed). Another phone's arm
    /// record is not this phone's watch.
    nonisolated static func seededBeatSessions(_ sessions: [BeatSession], from events: [Event]) -> [BeatSession] {
        BeatSessionRegistry.addingLegacyWatches(sessions, from: events)
    }

    /// Seeds legacy watches from a complete, readable log. EventStore normally does
    /// this before count migration; the engine remains a fallback for a later readable
    /// store. A sealed or fresh log cannot complete one-time seeding.
    private func seedBeatSessionsIfNeeded() {
        guard eventStore.hasReadTheLog else { return }
        BeatSessionRegistry.seedIfNeeded(from: eventStore.events)
    }

    /// Rebuilds the account bindings, once the complete log is readable, when their file is missing (a restore from a
    /// device backup, which leaves it out, or an update from before 1.5.1): every restored first-hand record held, its
    /// upload history noted as unknown, and other devices' copies left for the next fetch to bind
    /// (`CloudEnrollment.holdRestoredEvents`: hold rather than guess).
    /// Then the bindings no record needs any longer go. Moved here from MonitoringEngine.swift, which
    /// sat at the lint size limit.
    /// Where an earlier start had kept that file (`bindingsFileKeptKey`), a restore put this log back, and an entry says what may be
    /// missing from it: only once the rebuild is saved, or it came again at every return.
    func seedCloudOwnershipIfReadable() {
        guard eventStore.hasReadTheLog else { return }
        let newestRestored = cloud.enrollment.holdRestoredEvents(eventStore.events)
        let keptBefore = UserDefaults.standard.bool(forKey: Self.bindingsFileKeptKey)
        if keptBefore, let newestRestored, let news = Event.LogNews.fromABackup(newest: newestRestored) { logStateChange(.news(news)) }
        if !keptBefore { UserDefaults.standard.set(true, forKey: Self.bindingsFileKeptKey) }
        pruneCloudBindingsIfReadable()
    }

    /// That a start of 1.17 or later has kept the bindings' file. So a restore isn't always told from an update (ADR 0076).
    private static let bindingsFileKeptKey = "com.malinois.recovery.bindingsFileKept"

    /// Prunes the account bindings no record needs any longer, once the complete log is read: a log
    /// not read from disk reads as empty, and pruning from it would drop every binding. Kept: the log's records,
    /// uploads under way, the bindings work still uses (`bindingsInUse`: fact pushes waiting their turn, and a response
    /// or capture from its record's registration until its upload ends, since a record can leave a full log during its
    /// capture), the live flood's record (the engine still pushes it after its row has left a
    /// full log), the event limit's removals whose unsynced-removal marker has not read them yet, or whose report is
    /// still owed (the marker's rule reads their bindings), the armed sessions whose heartbeat
    /// trails iCloud may still have, the live armed session, and the records still owed a writing, whose next writing
    /// goes only where their binding says the first went (ADR 0098: a Delete's note, a signer's line owed, a settings
    /// reset's record owed). None is pruned before the evidence signer has named the lines it owes. Asked at the launch
    /// and at each foreground (`seedCloudOwnershipIfReadable`), when the signer first names its lines
    /// (`EventStore.onSignerNamedItsLines`), and at the end of the unlock's wait (`theReadingsWaitEnded`), so it runs once
    /// the log is read and the lines named, whichever comes second, with no foreground needed.
    func pruneCloudBindingsIfReadable() {
        // Not before the evidence signer has named the lines it owes, whose bindings their next writing reads (ADR 0098's
        // decision 5): it names them once it has read its own file and the Keychain's list of its keys, and dealt with the
        // keys its file lost, at the launch, or later where any of that had to wait.
        guard eventStore.hasReadTheLog, eventStore.signerHasNamedItsLines else { return }
        seedBeatSessionsIfNeeded()   // a legacy watch's arm record joins the list before anything is pruned
        var keeping = Set(eventStore.events.map(\.id)).union(eventStore.uploadsUnderWay)
        keeping.formUnion(eventStore.idsOwedAWriting)
        if let reset = settings.pendingResetID { keeping.insert(reset) }   // a settings reset's record still owed
        if let cleanUp = CleanUpOwed.noted { keeping.insert(cleanUp.id) }   // and a clean-up's entry
        keeping.formUnion(bindingsInUse.keys)
        if let liveFloodAnchorID { keeping.insert(liveFloodAnchorID) }
        keeping.formUnion(eventStore.removalsAwaitingReport)
        keeping.formUnion(eventStore.recordsNamedByReportsOwed)   // their report owed's next run reads them
        keeping.formUnion(Self.beatSessions().map(\.id))
        if let heartbeatSession { keeping.insert(heartbeatSession) }
        let pruned = cloud.enrollment.pruneBindings(keeping: keeping)
        if pruned > 0 { Log.engine.info("Pruned \(pruned, privacy: .public) account bindings of records gone from the log") }
    }

    /// Pure (unit-tested): the watches due for a trim, oldest first: begun before `cutoff`, and
    /// not the watch that is live. Whether a due watch's trail goes is the cloud's call, on the
    /// server time of its last beat (`CloudExfiltrator.trimBeatTrails`).
    nonisolated static func sessionsDueForBeatTrim(sessions: [BeatSession], cutoff: Date, live: UUID?) -> [BeatSession] {
        sessions.filter { $0.start < cutoff && $0.id != live }.sorted { $0.start < $1.start }
    }

    /// Hands the due watches, oldest first and at most `beatTrimSessionsPerPass`, to the cloud,
    /// and drops from the list those it trimmed. A watch whose last beat is still inside the
    /// window, or whose trim failed, stays for a later pass; the pass's cadence is the media
    /// purge's alone, so a trim's leftovers never make the pass run sooner.
    private func trimOldBeatTrails(olderThan cutoff: Date, monthsOld months: Int,
                                   stillWanted: @escaping @MainActor () -> Bool) async {
        seedBeatSessionsIfNeeded()
        var candidates = Self.sessionsDueForBeatTrim(sessions: Self.beatSessions(), cutoff: cutoff, live: heartbeatSession)
        #if DEBUG
        let needsLease = beatTrailsTrimForTesting == nil || requiresCloudLeaseForTesting
        #else
        let needsLease = true
        #endif
        if needsLease {
            guard let lease = await cloud.acquireCloudLease() else { return }
            candidates = candidates.filter { cloud.enrollment.authorizeSession(session: $0.id, lease: lease) }
        }
        let due = Array(candidates.prefix(Self.beatTrimSessionsPerPass))
        guard !due.isEmpty else { return }
        let outcomes = await trimBeatTrails(due, monthsOld: months, stillWanted: stillWanted)
        let trimmed = Set(outcomes.filter { $0.value == .trimmed }.map(\.key))
        // Read again: a watch may have gone live and joined the list while the trims ran.
        Self.saveBeatSessions(Self.beatSessions().filter { !trimmed.contains($0.id) })
    }

    /// The batch's trims: iCloud's, or the test's stand-in.
    private func trimBeatTrails(_ sessions: [BeatSession], monthsOld months: Int,
                                stillWanted: @escaping @MainActor () -> Bool) async -> [UUID: BeatTrimOutcome] {
        #if DEBUG
        if let trim = beatTrailsTrimForTesting { return await trim(sessions) }
        #endif
        return await cloud.trimBeatTrails(sessions, monthsOld: months, stillWanted: stillWanted)
    }

    /// Enforces the automatic cloud-retention policy, quietly and at most daily, on the period the log last recorded
    /// (ADR 0114): Settings' close or an arm records a period picked, and with no readable record it deletes nothing.
    /// Only a period deletes anything here; the owner's own "Free up iCloud space…" is another action. Never run while the settings wait
    /// for the unlock, the defaults not being the owner's policy; device dates schedule attempts and shortlist sessions,
    /// but each deleting call derives the policy and 30-day floor from CloudKit system timestamps. What it deletes:
    /// full-resolution media past the setting, and the per-beat trails of this phone's armed sessions whose last beat is
    /// past it, each keeping its latest beat. Its first deletion of a full file under a period on this iPhone writes one
    /// entry (`noteAutomaticDeletion`).
    func enforceCloudRetentionIfDue() async {
        guard !settings.awaitingUnlock,   // the defaults are not the owner's policy (ADR 0055)
              let months = MonitoringEngine.recordedProtection()?.cloudRetention?.autoMonths else { return }
        let defaults = UserDefaults.standard
        let lastSuccess = defaults.object(forKey: Self.cloudRetentionLastRunKey) as? Date
        let lastAttempt = defaults.object(forKey: Self.cloudRetentionLastAttemptKey) as? Date
        guard Self.autoPurgeDue(lastSuccess: lastSuccess, lastAttempt: lastAttempt,
                                now: Date()) else { return }
        // The attempt is stamped BEFORE the purge — a crash mid-purge must not hot-loop —
        // and success only on an honestly-clean result (`failed` can be trusted:
        // a walk that couldn't read every record now reports failure, so the retry it
        // earns actually happens on the shorter cadence).
        defaults.set(Date(), forKey: Self.cloudRetentionLastAttemptKey)
        let cutoff = CloudExfiltrator.purgeCutoff(monthsOld: months, now: Date())
        // Asked again before every batch of deletions: a period changed while the pass waits on
        // iCloud stops what it has not sent, and the next pass follows the one recorded.
        let wanted: @MainActor () -> Bool = { [weak self] in self?.automaticRetentionWants(months: months) ?? false }
        // Nothing was there to delete at the last look: the next through all old events' photos comes after a week, or at once with another period.
        // Old signs of life go daily all the same.
        var result = CloudExfiltrator.CloudPurgeResult(eventsExamined: 0, recordsDeleted: 0, failed: false)
        if !Self.nothingWasThere(for: months, now: Date()) {
            result = await cloud.purgeFullMedia(monthsOld: months, stillWanted: wanted)
            Self.noteWhetherAnythingWasThere(result, for: months)
        }
        if !result.failed, !result.stopped {   // a stopped pass is tried again as soon as a failed one
            defaults.set(Date(), forKey: Self.cloudRetentionLastRunKey)
            defaults.removeObject(forKey: Self.cloudRetentionLastFailureKey)
        }
        if result.failed { defaults.set(Date(), forKey: Self.cloudRetentionLastFailureKey) }   // Settings says so
        noteAutomaticDeletion(months: months, result)
        guard wanted() else { return }
        await trimOldBeatTrails(olderThan: cutoff, monthsOld: months, stillWanted: wanted)   // its progress is per watch
    }

    /// Whether the automatic clean-up may still delete for `months`: both the period the log recorded and the owner's
    /// setting ask for it, so a period being picked in Settings stops it (ADR 0114).
    func automaticRetentionWants(months: Int) -> Bool {
        settings.cloudRetention.autoMonths == months && MonitoringEngine.recordedProtection()?.cloudRetention?.autoMonths == months
    }
}
