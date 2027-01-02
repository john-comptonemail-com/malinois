//
//  MonitoringCloudCoordinator+PushAssertion.swift
//  Malinois
//
//  Changed in 1.8.1 (ADR 0003, as amended). The engine spawned its fact pushes on bare tasks, so the lapse record
//  written as the scene left the foreground, and a trip's fact pushed just before a lock or a kill, had no
//  background-task assertion until the uploader took one after its identity lookup and its queue wait. Now the spawn
//  holds one from before the task exists (the status records' spawn, `logStateChange`, does the same in the main
//  file), and the uploader's own assertion covers the push itself from its first step on. The cloud coordinator
//  owns these spawns and their binding-use counts. The uploader reads the log's copy of
//  an event when a push's turn comes, through the hook wired here.
//

import Foundation

extension MonitoringCloudCoordinator {
    /// Pushes the bare fact of an event to iCloud at once (iCloud backup permitting), on a task that holds
    /// a background-task assertion from before it is spawned: a lock or a kill right now finds it held.
    /// The uploader takes its own from its first step on; UIKit allows both. The record's account binding is
    /// kept from before the task starts until the push ends (`beginBindingUse`). A failed
    /// fact, including a thumbnail still owed, reopens its matching synced row through the uploader's queued hook.
    /// `tries` and `atItsTurn` as `CloudExfiltrator.pushFact` has them.
    func pushFactIfCloud(_ event: Event, tries: Int = 3, atItsTurn: @escaping @MainActor () -> Bool = { true }) {
        guard backupAllows(event) else { return }
        #if DEBUG
        factPushedForTesting?(event)
        #endif
        let hold = BackgroundAssertion.begin("malinois-fact-task")
        beginBindingUse(event.id)
        let lifetime = retainHostForFiniteWork()
        Task {
            defer { lifetime.keepAlive() }
            defer { hold.end(); endBindingUse(event.id) }
            await cloud.pushFact(event, tries: tries, atItsTurn: atItsTurn)   // enqueue awaits the chained work, so this returns post-attempt
            handleEncryptedDataResetIfNeeded()   // Fact pushes consume the reset flag too
        }
    }

    /// A tripwire's name has joined `event`, whose photo or clip is still being taken: the record alone goes at once. It is tried once, since the photo's or clip's own
    /// sending waits behind it, and on a network that never answers three tries take a minute. One at most waits for its turn, with every name the log has then; and it
    /// stands back once the answer's own full sending has been asked for (`exfiltrateInBackground`). An upload run's is no reason to: it may be from before the name.
    func pushAJoinedName(_ event: Event) {
        guard backupAllows(event), joinedNamesThatWait.insert(event.id).inserted else { return }
        pushFactIfCloud(event, tries: 1) { [weak self] in
            guard let self else { return false }
            joinedNamesThatWait.remove(event.id)
            return !fullSendsAskedFor.contains(event.id)
        }
    }

    /// Work that will still upload under `id`'s binding begins (`bindingsInUse`): counted, so overlapping uses of one
    /// record keep its binding until the last ends.
    func beginBindingUse(_ id: UUID) { bindingsInUse[id, default: 0] += 1 }

    /// That work has ended.
    func endBindingUse(_ id: UUID) {
        guard let running = bindingsInUse[id] else { return }
        bindingsInUse[id] = running > 1 ? running - 1 : nil
    }

    /// Hands `event` to a full upload on a task, its binding in use from now until the upload ends: the upload's own
    /// pin (`EventStore.beginUpload`) starts only when the task runs, and the prune can run first.
    /// The event limit's choices are unchanged: this keeps the binding, not the row.
    func exfiltrateInBackground(_ event: Event, as whose: FullSend) {
        beginBindingUse(event.id)
        fullSendsAskedFor.insert(event.id)
        let lifetime = retainHostForFiniteWork()
        Task {
            defer { lifetime.keepAlive() }
            defer { endBindingUse(event.id) }
            await exfiltrate(event, as: whose)
            fullSendsAskedFor.remove(event.id)
        }
    }

    /// Hands the uploader the log's copy of each event, at init: a push reads it when its turn comes in
    /// the event's queue, so every write carries the event as the log holds it then, never an older copy. And the store
    /// what it asks of the engine: whether a discard needs iCloud asked, and an upload pass for a clip its retry attached.
    func handTheUploaderTheLog() {
        cloud.storedEvent = { [weak self] id in self?.eventStore.events.first { $0.id == id } }
        cloud.mediaLanded = { [weak self] id, token, epoch in self?.eventStore.noteMediaUploaded(token, for: id, epoch: epoch) }
        cloud.factFailed = { [weak self] snapshot, answered in
            if !answered { self?.checkWait = .init() }   // lost on the way, as any other sending: its next try is due in five minutes
            self?.reopenAfterFailedFact(snapshot)
        }
        cloud.factLanded = { [weak self] snapshot in self?.aFactLanded(snapshot) }
        cloud.accountNoticeAnswered = { [weak self] in self?.theAccountNoticeIsAnswered() }
        cloud.accountHeardOf = { [weak self] in self?.noteWhetherICloudIsThere() }
        eventStore.discardNeedsCheck = { [weak self] event in self?.discardNeedsACheck(event) ?? true }
        eventStore.mediaAttachedLate = { [weak self] in self?.captureEvidenceStoredLate() }
    }
}
