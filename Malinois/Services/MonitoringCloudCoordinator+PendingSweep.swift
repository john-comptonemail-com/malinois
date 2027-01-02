//
//  MonitoringCloudCoordinator+PendingSweep.swift
//  Malinois
//
//  The cloud coordinator's pending-upload sweep. Single-flight, waiting and rerun state live in its core.
//

import Foundation
import OSLog
import Combine
import UIKit
import AVFoundation
import UserNotifications

extension MonitoringCloudCoordinator {

    /// The most passes one sweep may make, and how many in a row may land nothing.
    nonisolated static let sweepMaxPasses = 20

    nonisolated static let sweepMaxIdlePasses = 3

    /// How many records in a row may fail, with no wait named by the server, before a pass
    /// takes it for an outage and stops handing out more (see `sweepDoorClosed`).
    nonisolated static let sweepMaxFailuresInARow = 3

    /// Pure (unit-tested): after a pass, how long to wait before the next — or nil to
    /// stop. Another pass is earned only by a TRANSIENT failure (a throttle, an outage, a lost
    /// response) with a network path up: a refusal is an answer the next trigger can re-ask,
    /// and an offline device has the reconnect trigger. The wait is the server's own
    /// Retry-After when it sent one, else a doubling fallback, clamped to the timing's floor
    /// and ceiling; the pass and idle-pass caps bound a sweep that is getting nowhere.
    nonisolated static func sweepFollowUpDelay(remaining: Int,
                                               transient: CloudExfiltrator.TransientFailure?,
                                               online: Bool, pass: Int, idlePasses: Int,
                                               floor: TimeInterval, ceiling: TimeInterval) -> TimeInterval? {
        guard remaining > 0, let transient, online,
              pass < sweepMaxPasses, idlePasses < sweepMaxIdlePasses else { return nil }
        let wanted = transient.retryAfter ?? floor * pow(2, Double(idlePasses))
        guard !wanted.isNaN else { return floor }   // never a number the sleep cannot take
        return min(max(wanted, floor), ceiling)
    }

    /// The transient failure this pass has met, if any: the cloud sender's own report — or,
    /// under the test seam, the closure's.
    var sweepTransient: CloudExfiltrator.TransientFailure? {
        #if DEBUG
        if sweepUploadForTesting != nil { return sweepTransientForTesting }
        #endif
        return cloud.lastTransientFailure
    }

    private func clearSweepTransient() {
        #if DEBUG
        sweepTransientForTesting = nil
        #endif
        cloud.clearTransientFailure()
    }

    /// What a pass learns from one record's upload: whether it landed, and the
    /// transient failure standing in the pass so far, whichever record's save reported it.
    struct SweepUploadOutcome: Sendable {
        let id: UUID
        /// The row is synced: the upload's copy was still the row's when it landed.
        let landed: Bool
        /// The upload's record reached iCloud, whether or not its copy could mark the row (a later cancel of a run
        /// changed it meanwhile): what carries a pass's "disarmed" alert.
        let uploaded: Bool
        /// Its "disarmed" alert went out behind its record: what the stand-in rule reads.
        let alerted: Bool
        /// A save of it was tried and did not go through, a file still owed included; false for one never sent.
        let tried: Bool
        /// It did not land because iCloud turned it down: an answer, which is no sign of an outage.
        let refused: Bool
        let transient: CloudExfiltrator.TransientFailure?
    }

    /// Pure (unit-tested): whether a pass stops handing out records. The server
    /// naming a wait closes the door at once: that answer is about this device, not about one
    /// record, and everything handed out after it would spend its attempts for nothing. A
    /// transient failure WITHOUT a named wait (a lost path, a lost response, a stalled save)
    /// closes it only when several records in a row have failed with none landing in between,
    /// which is what an outage looks like — one record that cannot get through, a large clip
    /// on a slow link, must not hold the others back. Refusals never close it: each record
    /// gets its one attempt, as before. Nor do they count among the failures in a row, though an earlier transient
    /// failure stands in the pass; they do not end the row either, so they cannot draw a pass out.
    nonisolated static func sweepDoorClosed(transient: CloudExfiltrator.TransientFailure?,
                                            failuresInARow: Int) -> Bool {
        guard let transient else { return false }
        return transient.retryAfter != nil || failuresInARow >= sweepMaxFailuresInARow
    }

    /// The owed "disarmed" alerts' list in the settings store: event IDs, oldest first.
    nonisolated static let owedDisarmAlertsKey = "com.malinois.cloud.owedDisarmAlerts"
    /// At most this many alerts are owed; the oldest goes first.
    nonisolated static let owedDisarmAlertsLimit = 20

    /// Pure (unit-tested): the owed list with `id` added, once, at its end, the oldest
    /// dropped past `owedDisarmAlertsLimit`.
    nonisolated static func addingOwedDisarmAlert(_ id: UUID, to list: [UUID]) -> [UUID] {
        guard !list.contains(id) else { return list }
        return Array((list + [id]).suffix(owedDisarmAlertsLimit))
    }

    /// A disarm record sent later than this after it happened is "late".
    nonisolated static let lateDisarmSignalAge: TimeInterval = 600

    /// Pure (unit-tested): the late disarm records in one
    /// sweep pass whose "disarmed" alert is skipped. A backlog of old disarms used to raise one
    /// alert per record on the owner's other devices. A disarm (or cancelled countdown, which
    /// writes the same signal) sent within `lateAfter` of happening always alerts; among the
    /// late ones only the newest does, so the owner still learns once that protection stopped.
    nonisolated static func mutedLateDisarmSignals(in pending: [Event], now: Date,
                                                   lateAfter: TimeInterval) -> Set<UUID> {
        let late = lateDisarms(in: pending, now: now, lateAfter: lateAfter)
        guard let newest = late.max(by: { $0.startDate < $1.startDate }) else { return [] }
        return Set(late.map(\.id)).subtracting([newest.id])
    }

    /// Pure: the late disarm records in a pass, disarms and cancelled countdowns sent more than `lateAfter` after they
    /// happened.
    nonisolated static func lateDisarms(in pending: [Event], now: Date, lateAfter: TimeInterval) -> [Event] {
        pending.filter { event in
            guard let kind = event.stateChange, CloudExfiltrator.disarmSignalWanted(kind: kind) else { return false }
            return now.timeIntervalSince(event.startDate) > lateAfter
        }
    }

    /// Pure (unit-tested): the late disarm that carries a pass's one
    /// "disarmed" alert when the newest, which was to carry it, sent none: the newest of the pass's late disarms whose
    /// record reached iCloud (`uploaded`: in the pass, or before it for an owed alert), the
    /// newest itself when its record landed and only its alert failed. Nil when
    /// the newest's alert went out (`alerted`), or no late disarm's record landed. Before, that pass sent no alert when
    /// the newest did not land, and later (until 1.11) none when its record landed and its alert did not.
    nonisolated static func lateDisarmAlertStandIn(late: [Event], uploaded: Set<UUID>, alerted: Set<UUID>) -> Event? {
        guard let carrier = late.max(by: { $0.startDate < $1.startDate }), !alerted.contains(carrier.id) else { return nil }
        return late.filter { uploaded.contains($0.id) }.max(by: { $0.startDate < $1.startDate })
    }

    /// The late disarms' one alert, sent for `event`, a late disarm whose record landed, in this pass or before it (an
    /// owed alert's), when the newest did not send one (`lateDisarmAlertStandIn`). Answers as the alert sender does; the
    /// sweep's seam counts it as sent.
    private func sendLateDisarmAlert(for event: Event, lease: CloudEnrollment.Lease?) async -> CloudExfiltrator.AlertAnswer {
        #if DEBUG
        sweepStandInAlertsForTesting.append(event.id)
        if sweepUploadForTesting != nil { return .sent }
        #endif
        return await cloud.pushDisarmSignal(event, under: lease)
    }

    /// A piece of a pass's work done, and marked if it failed: `muted` names the late disarms whose alert the pass
    /// skips, `lease` is the pass's own.
    func sweepWork(_ work: UploadRules.Work, muted: Set<UUID>, lease: CloudEnrollment.Lease?) async -> SweepUploadOutcome {
        let outcome: SweepUploadOutcome
        switch work {
        case .upload(let event): outcome = await sweepUpload(event, disarmSignal: !muted.contains(event.id))
        case .alert(let event): outcome = await sweepOwedAlert(event)
        }
        noteHowItEnded(work, outcome, lease: lease)
        return outcome
    }

    /// One record's upload inside the sweep.
    /// `disarmSignal`: false for a late disarm this pass does not alert for.
    func sweepUpload(_ event: Event, disarmSignal: Bool) async -> SweepUploadOutcome {
        #if DEBUG
        sweepDisarmSignalsForTesting[event.id] = disarmSignal
        if let upload = sweepUploadForTesting {
            let outcome = await upload(event)
            let current = applyUploadCompletion(outcome.state, snapshot: event)
            if current, let transient = outcome.transient { sweepTransientForTesting = transient }
            let landed = eventStore.events.first { $0.id == event.id }?.cloudSyncState == .synced
            let wanted = event.stateChange.map { CloudExfiltrator.disarmSignalWanted(kind: $0) } ?? false
            return SweepUploadOutcome(id: event.id, landed: landed, uploaded: outcome.state == .synced,
                                      alerted: outcome.state == .synced && disarmSignal && wanted,
                                      tried: outcome.state != .synced,
                                      refused: outcome.state != .synced && outcome.transient == nil, transient: sweepTransient)
        }
        #endif
        let (uploaded, alerted, tried, refused) = await exfiltrateReportingAlert(event, as: .again, disarmSignal: disarmSignal)
        let landed = eventStore.events.first { $0.id == event.id }?.cloudSyncState == .synced
        return SweepUploadOutcome(id: event.id, landed: landed, uploaded: uploaded, alerted: alerted, tried: tried,
                                  refused: refused, transient: sweepTransient)
    }

    /// Uploads whatever has not reached iCloud yet: the pending sweep. Started by the launch,
    /// every foreground, a reconnect, an encrypted-data reset's requeue, the iCloud-copies check's re-upload, the end
    /// of the event log's wait for the unlock with anything waiting to go up, and the Event Log
    /// (opening it, pull-to-refresh, Retry). One at a time (`retryingSync`): a request while one runs is owed one more
    /// sweep after it, which runs only when something is still waiting to go up (`sweepRerunOwed`, `endPendingSweep`;
    /// no request lost, none run for nothing).
    ///
    /// Returns when the FIRST pass is done, as it always has: the Event Log and the launch
    /// both follow it with a pull, which must not sit behind a throttle's waits. When a pass
    /// ends on a transient failure with records left, the sweep carries on by itself:
    /// follow-up passes, each after the wait `sweepFollowUpDelay` names, until nothing is
    /// left or that rule says stop. Every pass, the first included, is on the engine's own task:
    /// a caller that is cancelled, as the Event Log's is when it closes, stops none (1.17).
    /// `pendingSweepActive` covers the whole of it, `pendingSweepWaiting` the waits.
    func retryPendingSync() async {
        guard !retryingSync else {
            sweepRerunOwed = true   // the running sweep chose its records before this request: one more after it
            return
        }
        retryingSync = true
        pendingSweepActive = true
        // The first pass makes the sweep's first identity lookup itself: a
        // preflight lookup here used to record a throttle's wait, which the pass then cleared before looking up
        // again at once. Now the pass's own lookup is the first: a throttle on it hands nothing out and its wait
        // reaches the follow-up, as a lookup that failed for want of a network has; no
        // account ends the sweep at once, as before.
        // On the engine's own task, as its later passes are: a screen that closes cancels its own task, never an upload.
        let lifetime = retainHostForFiniteWork()
        let firstPass = Task { defer { lifetime.keepAlive() }; await runSweepPass(1, idlePasses: 0) }
        await firstPass.value
    }

    /// Whether a sweep would have anything to do: a record of this phone's not yet sent that the backup rules allow and
    /// that is not held on this phone for good, a capture owing iCloud's answer before it is marked lost,
    /// or an owed "disarmed" alert that may go alone (`owedAlertRows`). What the end of a
    /// wait, the settings read after one, a launch's recovery and the armed check ask by, and what an owed sweep runs
    /// only with: no identity lookup for nothing.
    var somethingWaitsForASweep: Bool {
        eventStore.events.contains { $0.cloudSyncState != .synced && backupAllows($0) && !cloud.enrollment.holdsForGood($0) }
            || discardChecksOwed > 0 || !owedAlertRows().isEmpty
    }

    /// Asks for a sweep that must not be lost when something waits for one (`somethingWaitsForASweep`), and for none
    /// otherwise: once the event log's wait for the unlock has ended, once the settings are read after a wait, whichever
    /// comes last, and once a launch's recovery has written its record at the unlock.
    func sweepIfSomethingWaits() {
        guard somethingWaitsForASweep else { return }
        sweepAfterTheRunningOne()
    }

    /// The event log's reading waited for the unlock and a reload has ended the wait (`EventStore.onTheWaitEnded`), after
    /// any re-queue a reset found meanwhile owed. The launch's sweep ran while the log could not be read and saw none of
    /// its records, and the unlock brings no trigger of its own, so what is waiting to go up is sent now, reset or not,
    /// with a sweep that must not be lost. And the launch's check of iCloud's copies, which had none of the
    /// log's records to look for, is made now. The bindings are pruned now too, where the evidence signer named
    /// its lines while the log could not be read.
    func theReadingsWaitEnded() {
        sweepIfSomethingWaits()
        pruneCloudBindingsIfReadable()
        guard cloudCopiesCheckOwedAfterTheReading else { return }
        cloudCopiesCheckOwedAfterTheReading = false
        // After a check running now, not dropped as a second check would be (ADR 0114).
        if cloudCopiesCheckRunning { cloudCopiesCheckOwedAfterTheRunningOne = true; return }
        let lifetime = retainHostForFiniteWork()
        Task { defer { lifetime.keepAlive() }; await checkCloudCopies() }
    }

    private func endPendingSweep() {
        retryingSync = false
        pendingSweepActive = false
        alertsTimeLeft = Self.alertsFirstLimit
        keepTryingTheDisarm()   // where one still waits
        guard sweepRerunOwed else { return }   // asked for while this one ran
        sweepRerunOwed = false
        guard somethingWaitsForASweep else { return }   // this one sent it all: no lookup for nothing
        let lifetime = retainHostForFiniteWork()
        Task { defer { lifetime.keepAlive() }; await retryPendingSync() }
    }

    /// One pass over what is pending right now; then the sweep either ends or schedules its
    /// next pass. `idlePasses` counts the passes before this one that landed nothing, in a row.
    private func runSweepPass(_ pass: Int, idlePasses: Int) async {
        clearSweepTransient()
        #if DEBUG
        let needsLease = sweepUploadForTesting == nil || requiresCloudLeaseForTesting
        #else
        let needsLease = true
        #endif
        var granted: CloudEnrollment.Lease?
        if needsLease { granted = await cloud.acquireCloudLease() }
        let lease = granted   // a constant, for the uploads that run beside this pass
        if needsLease, lease == nil, sweepTransient == nil {
            endPendingSweep()   // no account, or another one
            return
        }
        // Captures discarded unchecked are asked of iCloud first, under this pass's lease (no lookup of their own), so a
        // mark this sets goes up with this pass. A wait iCloud names to that question closes the
        // pass's door before any upload, as a save's does.
        if let lease { await checkDiscardedCaptures(lease: lease) }
        let doorClosedBeforeUploads = Self.sweepDoorClosed(transient: sweepTransient, failuresInARow: 0)
        // In each pass that has an account and something to alert of, while something is left of the run's time for it. Inside the run, so it holds
        // whatever started it.
        var alertsHold: BackgroundAssertion?
        if let lease, !doorClosedBeforeUploads, somethingThatAlertsWaits {
            (alertsHold, alertsTimeLeft) = await setTheAlertsUpFirst(under: lease, within: alertsTimeLeft)
        }
        defer { alertsHold?.end() }
        // Bounded concurrency: a day's worth of offline events, each doing up to a
        // few retries, would take tens of seconds run strictly serially (and hang
        // pull-to-refresh). Run a few at a time so badges clear quickly without
        // flooding CloudKit.
        var pending = eventStore.events.filter { $0.cloudSyncState != .synced && backupAllows($0) }
        // The owed "disarmed" alerts whose rows are synced go alone, one entry per event,
        // through a row's filters and before the late rule is taken, so an ineligible one mutes none.
        var owed = owedAlertRows()
        if needsLease {
            if let lease, !doorClosedBeforeUploads {
                pending = pending.filter { cloud.enrollment.authorizeUpload(event: $0, lease: lease) }
                owed = owed.filter { cloud.enrollment.authorizeUpload(event: $0, lease: lease) }
            } else {
                // The lookup failed for want of a network or met a throttle, or the
                // check met a named wait: nothing handed out; the follow-up below keeps its wait.
                pending = []
                owed = []
            }
        }
        #if DEBUG
        if sweepUploadForTesting != nil { owed = [] }   // the sweep's seam sends no alert alone
        #endif
        // One "disarmed" alert for a backlog of late disarms, not one per record, owed ones included.
        let passStart = Date()
        let muted = Self.mutedLateDisarmSignals(in: pending + owed, now: passStart, lateAfter: Self.lateDisarmSignalAge)
        let late = Self.lateDisarms(in: pending + owed, now: passStart, lateAfter: Self.lateDisarmSignalAge)
        let waiting = pending.map(UploadRules.Work.upload) + owed.filter { !muted.contains($0.id) }.map(UploadRules.Work.alert)
        let work = UploadRules.order(waiting, marks: uploadMarks)   // a disarm first, and what failed last
        let maxConcurrent = 3
        // What each upload did, for the late disarms' alert; an owed alert's record landed before it.
        var uploadedIDs = Set(owed.map(\.id))
        var alertedIDs = Set<UUID>()    // whose "disarmed" alert went out, behind its record or alone
        // The pass's own work, what its progress counts: a row it handed out synced by that upload, an owed alert
        // that went. A row already synced, an owed one's, is none.
        var progressed = 0
        // An owed alert is tried once in a pass, and none once the pass has stopped handing out.
        let alone = Set(owed.map(\.id))
        var noMoreAlerts = Set<UUID>(), stopped = false
        var refusals: [Bool] = []   // of each piece handed out that didn't get through: whether iCloud turned it down
        await withTaskGroup(of: SweepUploadOutcome.self) { group in
            var next = work.makeIterator()
            for _ in 0..<maxConcurrent {
                if let item = next.next() { group.addTask { await self.sweepWork(item, muted: muted, lease: lease) } }
            }
            // A throttle or an outage closes the door for this pass (the rule is
            // `sweepDoorClosed`): what is in flight finishes, and the rest waits for the
            // follow-up pass. It used to be handed out regardless, each record spending its
            // three attempts against a server that had just said "not now", and failing until
            // the next trigger.
            var failuresInARow = 0
            var doorClosed = false
            while let outcome = await group.next() {
                if outcome.uploaded { uploadedIDs.insert(outcome.id) }
                if outcome.alerted { alertedIDs.insert(outcome.id) }
                if outcome.uploaded && outcome.landed { progressed += 1 }
                if !outcome.landed && outcome.tried { refusals.append(outcome.refused) }
                if alone.contains(outcome.id) { noMoreAlerts.insert(outcome.id) }
                if outcome.landed { failuresInARow = 0 } else if !outcome.refused { failuresInARow += 1 }
                doorClosed = doorClosed || Self.sweepDoorClosed(transient: outcome.transient,
                                                                failuresInARow: failuresInARow)
                if !doorClosed, let item = next.next() { group.addTask { await self.sweepWork(item, muted: muted, lease: lease) } }
            }
            stopped = doorClosed
        }
        // A backstop: a sweep whose only traffic was state records (their branch consumes
        // now, but belt-and-braces) — and any flag raised between checks — is acted on at
        // the tail of every pass, so no process ends holding a detected-but-ignored reset.
        handleEncryptedDataResetIfNeeded()

        let landed = progressed
        checkWait.note(UploadRules.passEnd(landed: landed > 0, refused: refusals, namedAWait: sweepTransient?.retryAfter != nil))
        // The late disarms' alert, if the newest, which was to carry it, sent none: by what
        // each upload did, not by the rows, which a later cancel of a run can leave unsynced, and by
        // its alert, not its record, which can land with the alert failing behind it. After a
        // wait iCloud named in this pass none is sent: it is owed instead, for a later pass, and one that fails is owed
        // too. Nor after an outage has closed the pass's door, nor one that this pass has tried alone already.
        var lateAlertWent = late.max(by: { $0.startDate < $1.startDate }).map { alertedIDs.contains($0.id) } ?? false
        if let standIn = Self.lateDisarmAlertStandIn(late: late, uploaded: uploadedIDs, alerted: alertedIDs) {
            if sweepTransient?.retryAfter != nil || stopped || noMoreAlerts.contains(standIn.id) {
                noteOwedDisarmAlert(standIn.id)
            } else {
                let refusalsBefore = refusalsNoted
                let answer = await sendLateDisarmAlert(for: standIn, lease: lease)
                noteAlertAnswer(answer, refusalsBefore: refusalsBefore)
                switch answer {
                case .sent:
                    lateAlertWent = true
                    alertedIDs.insert(standIn.id)
                case .failed:
                    noteOwedDisarmAlert(standIn.id)
                case .notAsked:
                    break
                }
                handleEncryptedDataResetIfNeeded()   // a reset the stand-in met, acted on before a later pass
            }
        }
        settleOwedDisarmAlerts(sent: alertedIDs, muted: muted, lateAlertWent: lateAlertWent, lease: lease)
        // An owed check comes back too, and an owed alert that may go alone.
        let remaining = EventStore.unsyncedCount(in: eventStore.events) + discardChecksOwed + owedAlertRows().count
        let idle = landed > 0 ? 0 : idlePasses + 1
        guard let wait = Self.sweepFollowUpDelay(remaining: remaining, transient: sweepTransient,
                                                 online: connectivity.isOnline, pass: pass, idlePasses: idle,
                                                 floor: timing.sweepWaitFloor,
                                                 ceiling: timing.sweepWaitCeiling) else {
            if pass > 1 || remaining > 0 {
                // Each part of what is left named: its sum, triggers and waits unchanged.
                let unsynced = eventStore.events.filter { $0.cloudSyncState != .synced }
                let toUpload = unsynced.filter { backupAllows($0) && !cloud.enrollment.holdsForGood($0) }.count
                let line = Self.sweepEndLine(pass: pass, landed: landed, toUpload: toUpload, staying: unsynced.count - toUpload,
                                             checks: discardChecksOwed, alerts: owedAlertRows().count)
                Log.engine.info("\(line, privacy: .public)")
            }
            endPendingSweep()
            return
        }
        let asked = sweepTransient?.retryAfter.map { String(format: "%.0f s", $0) } ?? "no wait"
        Log.engine.info("Pending sweep pass \(pass, privacy: .public): \(landed, privacy: .public) landed, \(remaining, privacy: .public) left; iCloud named \(asked, privacy: .public), next pass in \(wait, privacy: .public) s")
        pendingSweepWaiting = true
        // The follow-up pass belongs to the engine, not to whoever asked for the sweep: a
        // screen's task is cancelled when the screen closes, and a cancelled wait is no wait.
        let lifetime = retainHostForFiniteWork()
        Task {
            defer { lifetime.keepAlive() }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            self.pendingSweepWaiting = false
            await self.runSweepPass(pass + 1, idlePasses: idle)
        }
    }
}
