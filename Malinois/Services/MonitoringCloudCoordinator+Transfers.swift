// Cloud transfer and heartbeat coordination, owned by MonitoringCloudCoordinator.
import Foundation
import OSLog
import Combine
import UIKit
import AVFoundation
import UserNotifications
import CloudKit

extension MonitoringCloudCoordinator {

    /// The launch-time pull: the log used to fill from iCloud only on the
    /// Event Log's pull-to-refresh, so a fresh install showed "Event Log (0)" until the owner
    /// found the gesture — reading as evidence gone rather than not yet fetched. Runs in the start's own
    /// step (`MonitoringEngine.doTheStartsStep`), after the upload sweep, and says so on Home while
    /// it runs. Verify iCloud access runs it too, asking
    /// for at least `minimumLimit` (`cloudAccessVerified()`).
    /// Since 1.16: `verify` names Verify iCloud access's pull, whose real failure puts up Home's
    /// orange line; the launch's never does.
    func restoreFromCloudAtLaunch(minimumLimit: Int = 0, verify: Bool = false) async {
        #if DEBUG
        defer { launchPullsEndedForTesting += 1 }
        #endif
        guard !cloudRestoreInProgress else {
            // One at a time: a deeper pull asked for meanwhile is owed and runs after it, as Home's and the sweep's are.
            if minimumLimit > 0 { deeperRestoreOwed = max(deeperRestoreOwed ?? 0, minimumLimit) }
            return
        }
        // A restore owed since the install asks for everything, and only a pull
        // that reached iCloud and ran to the end settles it. What the pull brings from before the
        // install counts as history either way (`EventStore.mergeFromCloud`).
        let restoring = eventStore.restoreOwedSince != nil
        // Set before the flag, so Home's first frame already has the right wording.
        let waits = eventStore.isWaitingForUnlock
        currentLaunchPull = Self.launchPullKind(localEventCount: eventStore.events.count, restoreOwed: restoring, waitsForUnlock: waits)
        cloudRestoreInProgress = true
        defer {
            cloudRestoreInProgress = false
            // The restore is what brings another device's records in — the signal Home's
            // notifications line waits for.
            let lifetime = retainHostForFiniteWork()
            Task { defer { lifetime.keepAlive() }; await self.refreshNotificationHealth() }
        }
        let limit = max(minimumLimit, Self.launchSyncLimit(localEventCount: eventStore.events.count, restoreOwed: restoring, waitsForUnlock: waits,
                                                           cap: EventStore.maxEvents, page: CloudExfiltrator.fetchPageSize))
        let pull = await pullFromCloud(limit: limit, asker: verify ? .verify : .launch)
        if restoring, pull.complete { eventStore.completeRestore() }
        if pull.added > 0 { Log.engine.info("Launch restore pulled \(pull.added, privacy: .public) event(s) from iCloud") }
        await checkCloudCopies()   // Were this phone's copies deleted meanwhile?
        // The owed pull runs unless this one asked for as many and ran to the end (ADR 0113).
        if let owed = deeperRestoreOwed, owed > limit || !pull.complete {
            deeperRestoreOwed = nil
            cloudRestoreInProgress = false
            await restoreFromCloudAtLaunch(minimumLimit: owed, verify: true)   // a deeper one is Verify's
        } else {
            deeperRestoreOwed = nil
        }
    }

    /// Handles a subscription push end to end and reports **what actually happened**.
    ///
    /// The AppDelegate used to post a notification and call the completion handler with
    /// `.newData` in the same breath, while the fetch had not started. That reported success for
    /// work that might fail, and — worse — told iOS the background work was finished while it
    /// was still running, so the system was free to suspend the app mid-copy. The push exists
    /// precisely so the evidence reaches a second device; being suspended halfway defeats it.
    func handleRemotePush() async -> UIBackgroundFetchResult {
        // iOS gives a few seconds, and they serve a disarm of this iPhone's that waits too (ADR 0092). With none, nothing is asked of iCloud for it.
        let sending = aDisarmWaits ? Task { await retryPendingSync() } : nil
        // This pull's own result, not the shared fields another pull may have set meanwhile.
        let pull = await pullFromCloud(limit: CloudExfiltrator.fetchPageSize, asker: .alert)   // never the line (1.16)
        // Not for longer than that: the run may have clips to send as well, which goes on under assertions of its own.
        if let sending {
            try? await CloudExfiltrator.awaitWithDeadline(Self.wokenSendingLimit, onDeadline: {}, timeoutError: CKError(.networkFailure),
                                                          start: { (resume: @escaping @Sendable (Result<Void, Error>) -> Void) in
                Task { await sending.value; resume(.success(())) }
            })
        }
        return Self.pushResult(fetchFailed: !pull.complete, added: pull.added)
    }

    /// How long an alert's wake-up waits, once its read is over, for a disarm that is being sent.
    nonisolated static let wokenSendingLimit: TimeInterval = 10

    /// Pure (unit-tested). `.failed` is reported only for a query that genuinely failed; a pull that found nothing new
    /// is `.noData`.
    nonisolated static func pushResult(fetchFailed: Bool, added: Int) -> UIBackgroundFetchResult {
        if fetchFailed { return .failed }
        return added > 0 ? .newData : .noData
    }

    /// Starts at go-live: the first beat at once, so the session's latest record exists from the
    /// start, then one every `heartbeatInterval`. The watch joins the list the retention pass
    /// trims old trails from.
    func startHeartbeat(session: UUID) {
        stopHeartbeat()
        heartbeatSession = session
        startBeatOutage(session: session)   // the beats' outage counts from zero
        checkWait = .init()   // each armed session's checks begin anew
        cloud.enrollment.registerSession(session)
        registerBeatSession(BeatSession(id: session, start: armedSince ?? Date()))
        beat()
        heartbeatTimer = Timer.commonMode(interval: timing.heartbeatInterval, repeats: true) { [weak self] in
            self?.beat()
            self?.host?.cloudHostArmedCheck()   // the five-minute check, on every tier (ADR 0100)
        }
    }

    /// Stops at the disarm.
    func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        heartbeatSession = nil
        heartbeatSequence = 0
    }

    /// One beat. Numbered whether or not it goes out, so a beat dropped offline is a gap in the
    /// trail, not a backlog sent late. None off the screen, where nothing is monitored: a push can wake
    /// Malinois there, and the timer then comes due. Not numbered either, as while iOS has it suspended.
    private func beat() {
        guard let session = heartbeatSession, sessionPhase.isLive, settings.cloudBackup, !beatOutageAppAway else { return }
        heartbeatSequence += 1
        guard connectivity.observedOnline else { return }
        let beat = HeartbeatBeat(session: session, sequence: heartbeatSequence, deviceName: DeviceInfo.name,
                                 batteryLevel: Heartbeat.batteryLevel(fromIOS: UIDevice.current.batteryLevel),
                                 charging: isCharging,
                                 thermalState: MonitoringEngine.thermalStateName(thermalState()))
        // What the beat meets counts toward iCloud's outage and notes a full iCloud; the
        // away clock is read at the send, which dates the outage's time away.
        let sentAt = outageNow(), sentOnline = connectivity.isOnline, refusalsBefore = refusalsNoted
        let awayAtSend = beatOutage.tracker.awayClock(at: sentAt)
        let lifetime = retainHostForFiniteWork()
        Task {
            defer { lifetime.keepAlive() }
            let result = await sendBeat(beat)
            noteBeatResult(result, session: session, sentAt: sentAt, sentOnline: sentOnline, refusalsBefore: refusalsBefore,
                           awayAtSend: awayAtSend)
        }
    }

    #if DEBUG
    /// One beat now, as the heartbeat's timer sends it: a test counts beats without
    /// waiting an interval for each.
    func beatNowForTesting() { beat() }
    #endif

    private func sendBeat(_ beat: HeartbeatBeat) async -> CloudExfiltrator.BeatResult {
        #if DEBUG
        if let result = beatResultForTesting { return await result(beat) }
        if let send = beatSendForTesting { return await send(beat) ? .landed : .nothing }
        #endif
        return await cloud.pushBeatReporting(beat)
    }

    /// When another phone was last heard from, for the watch whose arm record is `session`.
    func lastHeard(session: UUID) async -> LastHeard {
        #if DEBUG
        if let fetch = latestBeatFetchForTesting { return await fetch(session) }
        #endif
        return await cloud.latestBeat(session: session)
    }

    /// Uploads evidence even after disarm. Only a still-matching event snapshot
    /// receives the completion's sync state and failure UI; newer evidence keeps its own state. Answers whether the
    /// upload's record reached iCloud, whether or not its copy could mark the row.
    @discardableResult
    func exfiltrate(_ event: Event, as whose: FullSend, disarmSignal: Bool = true) async -> Bool {
        await exfiltrateReportingAlert(event, as: whose, disarmSignal: disarmSignal).uploaded
    }

    /// `exfiltrate`, answering also whether a state change's "disarmed" alert went out behind its record,
    /// which the pending sweep's stand-in rule reads: false for evidence, and for a state change that sent
    /// none; and whether a save was `tried` and did not go through, a file still owed included, which the sweep's order
    /// reads (`UploadRules`): false for one that landed in full, and for one never sent; and whether iCloud `refused` what
    /// did not go through, an answer, which the sweep's count of failures in a row leaves out.
    func exfiltrateReportingAlert(_ event: Event, as whose: FullSend, disarmSignal: Bool = true) async
        -> (uploaded: Bool, alerted: Bool, tried: Bool, refused: Bool) {
        let end = await sendInFull(event, as: whose, disarmSignal: disarmSignal)
        // One that got through whole, or had no answer, its account's lookup included, ends the check's wait: it needs its next try in five minutes.
        // What iCloud turned down lengthens the wait as a pass's alone.
        if whose != .again, !end.refused { checkWait = .init() }
        if whose == .ofAStatusEntry, !end.alerted, event.stateChange.map({ CloudExfiltrator.disarmSignalWanted(kind: $0) }) == true {
            aDisarmDidNotGetThrough()
        }
        return end
    }

    private func sendInFull(_ event: Event, as whose: FullSend, disarmSignal: Bool) async
        -> (uploaded: Bool, alerted: Bool, tried: Bool, refused: Bool) {
        let refusalsBefore = refusalsNoted   // a success clears only a refusal noted before it began
        guard backupAllows(event) else {   // Backup is off, or was when this was recorded
            eventStore.setSyncState(.localOnly, for: event.id)
            return (false, false, false, false)
        }
        // State changes use their own record type: a routine arm must not raise a tamper alert.
        if RecordRules.goesUpAsAStatusEntry(event) {
            eventStore.beginUpload(event.id)   // the log limit leaves an uploading status entry alone too
            defer { eventStore.endUpload(event.id) }
            let push = await cloud.pushStateChangeReportingAlert(event, disarmSignal: disarmSignal)
            // A "disarmed" alert that failed behind its landed record is owed, noted before the row is marked synced, in
            // the same step: the sweep sends it again.
            if push.landed, case .failed = push.alert { noteOwedDisarmAlert(event.id) }
            let current = applyUploadCompletion(Self.stateChangeSyncState(pushed: push.landed), snapshot: event)
            // An arm or disarm record went through, applied as its disarm signal returns: only a refusal
            // noted before it began goes.
            if push.landed && current { clearFullICloudRefusal(ifNoneSince: refusalsBefore) }
            // A full iCloud's refusal of the record, or then of its alert, is noted as an upload's is: the
            // record's answer first, then its alert's, and none once a newer refusal was noted.
            if current, push.recordFailure?.quota == true, refusalsNoted == refusalsBefore { noteRefusal(quota: true) }
            if current { noteAlertAnswer(push.alert, refusalsBefore: refusalsBefore) }
            // A reset first seen on a STATE push must be acted on, not just detected —
            // this branch used to return before the handler, so an arm/disarm-only session
            // detected the reset and then ignored it: no requeue, cloud silently empty.
            handleEncryptedDataResetIfNeeded()
            return (push.landed, push.alerted, push.recordFailure != nil, push.recordFailure?.answered ?? false)
        }
        // Retention leaves this event and its media alone until the upload ends.
        eventStore.beginUpload(event.id)
        defer { eventStore.endUpload(event.id) }
        // The files the log's copy names once the pin holds, not those of the copy this upload was handed: the byte limit
        // may have discarded them in between, and a dropped file still on disk while its write fails must not land after
        // the discard. A row gone from the log keeps its copy's files, as before.
        // By the store's rule for a name from the log: one that is not a plain file name sends no file.
        let attached = eventStore.events.first { $0.id == event.id } ?? event
        let mediaURL = eventStore.mediaURL(for: attached)
        let secondaryURL = eventStore.secondaryMediaURL(for: attached)
        let outcome: CloudExfiltrator.ExfilOutcome
        // The record's network-class failure is judged as it happens, before the photos, against this copy, the one the
        // upload is handed.
        let earlyDecision: @MainActor (Error) -> Bool = { [weak self] _ in self?.goesLoudEarly(snapshot: event, as: whose) ?? false }
        #if DEBUG
        if let push = evidencePushForTesting {
            outcome = await push(event)
        } else {
            outcome = await cloud.exfiltrate(event, fullMediaURL: mediaURL, secondaryMediaURL: secondaryURL,
                                             earlyDecision: earlyDecision)
        }
        #else
        outcome = await cloud.exfiltrate(event, fullMediaURL: mediaURL, secondaryMediaURL: secondaryURL,
                                         earlyDecision: earlyDecision)
        #endif
        // A later retry of an event on the list of refused files that lands nothing new and meets no refusal (its file
        // failing on the network, a save past its deadline among them, or throttled) leaves the event "Local only": its
        // file is still owed, and the event shows "Local only" until its own upload goes through in full.
        // Only the row's state: the failure is judged below on the upload's own outcome. After a relaunch the list
        // is empty, and the row reads "Syncing…" again (a limit).
        let rowState: CloudSyncState = outcome.syncState == .pending && refusedFileEvents.contains(event.id)
            ? .localOnly : outcome.syncState
        let current = applyUploadCompletion(rowState, snapshot: event)
        landedMeanwhile[event.id] = !current && rowState == .synced ? attached : nil
        handleEncryptedDataResetIfNeeded()
        let uploaded = outcome.syncState == .synced
        let tried = !uploaded && !outcome.lookupFailed
        // A file of this upload refused after its record landed: the event joins the list of refused files, whatever was
        // noted while the upload ran, and the slot is left as it is.
        if outcome.fileRefused && current { refusedFileEvents.insert(event.id) }
        guard current else { return (uploaded, false, tried, outcome.refused) } // A stale verdict must not alter the newer response's failure UI.
        // An upload went through: the refusal and its reason go (ADR 0101), unless one was noted since this upload began
        // (ADR 0103).
        if outcome.syncState == .synced, refusalsNoted == refusalsBefore {
            cloudPushRefusedForQuota = false
            cloudPushRefused = false
        }
        // The early decision went loud on the record's failure: the end never decides that failure again.
        guard !outcome.wentLoudEarly else { return (uploaded, false, tried, outcome.refused) }
        // Only a network-class failure can suggest interference. Server refusals (quota,
        // authentication, schema or key reset) surface on Home without a siren. See ADR 0001.
        switch Self.pushFailureResponse(syncState: outcome.syncState, isStateChange: RecordRules.goesUpAsAStatusEntry(event),
                                        interference: outcome.metaFailureWasInterference) {
        case .failedOnTheNetwork:
            // The table says whether it starts the alarm: only a trip's own first full send does, and not a duplicate's, its row already synced
            // (EventStore's rule).
            _ = showsTheNetworksAlarm(event, as: whose, saying: "Evidence push failed while the network path looks up — going loud")
        case .surfaceRefusal:
            Log.engine.error("Evidence push was REFUSED by iCloud — keeping covert, surfacing it")
            // A lookup that failed tried no save: Home says an upload was refused, but it is no refusal of iCloud's, so
            // it is not counted and changes no full iCloud's, named or saved: it neither keeps an upload's newer answer
            // from being named nor a later save from clearing one.
            if outcome.lookupFailed {
                cloudPushRefused = true
                break
            }
            // A refusal noted since this upload began is the newer one: this one changes nothing.
            guard refusalsNoted == refusalsBefore else { break }
            noteRefusal(quota: outcome.metaFailureWasQuota)   // a full iCloud, named plainly
        case .stayQuiet:
            break
        }
        return (uploaded, false, tried, outcome.refused)
    }

    /// The full upload's record failed on the network: whether to go loud now, before the photos,
    /// by the rule of the upload's end, for the log's copy still the one the upload was
    /// handed, not the newer copy the uploader read at its turn.
    /// It sets no sync state and notes no refusal: the upload's end does. Answers
    /// whether it went loud, an alarm already up included, with a line of its own in the phone's log.
    func goesLoudEarly(snapshot: Event, as whose: FullSend) -> Bool {
        matchesUploadSnapshot(snapshot) && showsTheNetworksAlarm(
            snapshot, as: whose, saying: "Evidence record failed on the network while the path looks up — going loud before its photos")
    }

    /// A full send of `event` failed on the network: whether the alarm is up for it now. If it is, the phone's log has `line` before it.
    private func showsTheNetworksAlarm(_ event: Event, as whose: FullSend, saying line: String) -> Bool {
        let send = FailedSend(whose: whose, isSentByNow: rowIsSynced(event.id), isOfThisArmedSession: isOfTheLiveSession(event))
        guard let host, case let shown = host.cloudShown(send), shown.change != .nothing else { return false }
        Log.engine.error("\(line, privacy: .public)")
        host.cloudCarryOut(shown)
        return true
    }

    /// Whether the log's row of `id` is synced.
    private func rowIsSynced(_ id: UUID) -> Bool {
        eventStore.events.first { $0.id == id }?.cloudSyncState == .synced
    }

    /// What an observed push failure means (pure, unit-tested; ADR 0001).
    enum PushFailureResponse: Equatable { case failedOnTheNetwork, surfaceRefusal, stayQuiet }

    /// Whether `event` may be of the armed session live now, by the name the log's copy carries (ADR 0095): a record that
    /// names another session, or none live, is not, and its failure stays quiet; a sweep's retry of an earlier session's
    /// record raises no alarm. A record that names no session (one made before 1.14, or by a writer
    /// with no session to name) goes on as before.
    private func isOfTheLiveSession(_ event: Event) -> Bool {
        guard let named = (eventStore.events.first { $0.id == event.id } ?? event).armedSession else { return true }
        return named == host?.cloudHostLiveArmedSessionName
    }

    /// What an upload's end says, a pushed copy that failed on the network apart from one that iCloud refused. Only the first can suggest
    /// interference, which is `ResponseTable`'s to judge; a refusal is surfaced whatever the state (a
    /// disarmed retry that discovers a full iCloud is still worth telling the owner about).
    /// An unclassified failure stays quiet: only evidence may escalate.
    nonisolated static func pushFailureResponse(syncState: CloudSyncState, isStateChange: Bool, interference: Bool?) -> PushFailureResponse {
        guard syncState == .localOnly, !isStateChange, let interference else { return .stayQuiet }
        return interference ? .failedOnTheNetwork : .surfaceRefusal
    }

    /// Pure (unit-tested): the sync state an arm/disarm audit record lands in
    /// after its push attempt. One lifecycle for evidence and audit rows — a failed push is
    /// `.localOnly` ("safe on device; uploads when a path exists"), exactly like a media
    /// event whose classified attempt exhausted; `.pending` stays the birth/in-flight state.
    /// It used to map failure back to `.pending`, so an offline arm/disarm row parked on
    /// "Syncing…" forever while the media row beside it walked orange → red → green. Retry
    /// coverage is unaffected — every sweep keys on `!= .synced`, which spans both — and the
    /// go-loud gate never sees these rows at all (`pushFailureResponse` excludes state
    /// records; the state branch above also returns before the classifier runs).
    nonisolated static func stateChangeSyncState(pushed: Bool) -> CloudSyncState {
        pushed ? .synced : .localOnly
    }

    /// After marking events owner-attributed locally, re-push their (tiny) meta so the
    /// CloudKit copy and any cross-device alert reflect it too — otherwise the flag only
    /// ever exists on-device. Deterministic record IDs make it a cheap upsert.
    ///
    /// A re-push that does not complete, including a thumbnail still owed, reopens its still-matching record for the
    /// pending sweep inside the uploader's queue: the record was `.synced`, so a failed fact left
    /// the attribution on this device forever. Reopened, the sweep carries it up on the
    /// next chance (the media re-uploads with it: an upsert of bytes the cloud already
    /// holds, the price of a rare failure path staying simple).
    func reExfiltrateOwnerAttributed(_ ids: Set<UUID>) {
        // Not a flood still open: the disarm's seal, the next step, sends that record once more with its final count, this mark in it.
        let updated = eventStore.events.filter { ids.contains($0.id) && backupAllows($0) && $0.id != liveFloodAnchorID }
        for ev in updated {
            beginBindingUse(ev.id)   // its binding kept until the push ends
            let lifetime = retainHostForFiniteWork()
            Task {
                defer { lifetime.keepAlive() }
                defer { endBindingUse(ev.id) }
                await cloud.pushFact(ev)   // its queued failure hook reopens only the still-matching snapshot
                handleEncryptedDataResetIfNeeded()   // Fact pushes consume the reset flag too
            }
        }
    }

    /// Pulls mirrored evidence down from iCloud and folds it into the local log.
    ///
    /// This is the app's first-ever CloudKit **read**. Two deliberate constraints:
    /// the merge only ever *adds* (a local event with the
    /// same id always wins), and every merged copy is marked with `sourceDevice` so a mirror
    /// can never be mistaken for first-hand evidence captured here.
    @discardableResult
    /// `limit` is per record type, in records the pull can read. The default is a hundred, which is right for a push
    /// wake-up: it exists to pull down the event that just fired, not to reconcile the whole log. A
    /// **restore** — pull-to-refresh after a reinstall — asks for the local cap instead, because
    /// stopping early there means silently returning less evidence than iCloud actually holds.
    /// Which of the records count on Home as new is the store's call (`mergeFromCloud`).
    func syncFromCloud(limit: Int = CloudExfiltrator.fetchPageSize) async -> Int {
        await pullFromCloud(limit: limit, asker: .eventLog).added
    }

    /// Home's pull (ADR 0107): another device's arm and disarm records are silent, no subscription
    /// announcing them, so Home pulls the newest records of each record type, as a push's pull does, when Home asks
    /// (it appears, the app comes forward, the Event Log closes), not on a timer: each pull asks for pages of up to a
    /// hundred, thumbnails included, and stops between pages once a hundred readable records of a type are in (records
    /// it cannot read do not count). One of Home's at a time. A pull asked for while one runs, or while the device
    /// is offline (where it could only fail and leave Home saying the event log could not be read), is owed: made once
    /// the running one ends, while online, or, offline, once the connection returns (`pullForHomeIfOwed`, which Home asks
    /// for then). A pull that did not run to the end is owed the same way.
    func pullForHome() async {
        guard connectivity.isOnline, !homePullInProgress else {
            homePullOwed = true
            return
        }
        homePullInProgress = true
        defer { homePullInProgress = false }
        var ranToTheEnd = true
        repeat {
            homePullOwed = false
            homePullReconnected = false
            ranToTheEnd = await pullFromCloud(limit: CloudExfiltrator.fetchPageSize, asker: .home).complete
        } while (homePullOwed || (homePullReconnected && !ranToTheEnd)) && connectivity.isOnline
        // One that did not run to the end (the connection lost part-way, an iCloud error) is owed too: made when the
        // connection returns or at Home's next request, at once only when the connection came back while it ran, so a
        // lasting error is not asked again and again.
        if !ranToTheEnd { homePullOwed = true }
    }

    /// The pull Home is owed (`pullForHome`), if one is: Home asks when the connection returns. A
    /// return while one of Home's pulls runs is noted instead: if that pull ends incomplete, it tries once more, since
    /// the connection can come back before a failing pull's end; a pull that ran to the end needs nothing more.
    func pullForHomeIfOwed() async {
        if homePullInProgress {
            homePullReconnected = true
            return
        }
        guard homePullOwed else { return }
        await pullForHome()
    }

    /// The Event Log's opening read: its own screen task, cancelled when the Event Log
    /// closes, which makes its pull a stop; the upload run it asks for goes on (1.17).
    func eventLogOpened() async { _ = await eventLogRead() }

    /// The Event Log's pull-down and Retry: their own read, beside an opening read under way. The screen's busy flag
    /// covers these two only.
    func eventLogPullDown() async { _ = await eventLogRead() }

    /// Either of the two, for the screen: whether it ran to its end, so that the empty log can say when iCloud's has not been
    /// read in this visit (ADR 0116's decision 5, as amended).
    func readForTheOpenEventLog() async -> Bool { await eventLogRead() }

    /// The pending sweep, its rules unchanged, then the read as far as the log can hold, only on an observed connection
    /// (NWPath's first report, online), checked after the sweep, just before the read: offline nothing is read or said.
    private func eventLogRead() async -> Bool {
        await retryPendingSync()
        guard connectivity.observedOnline, !Task.isCancelled else { return false }
        return await pullFromCloud(limit: EventStore.maxEvents, asker: .eventLog).end == .finished
    }

    /// Pure (unit-tested): the pending sweep's last line, each part of what is left named: rows it may still
    /// upload, rows that stay on this iPhone (held for good, or kept by the backup switch), owed checks of discarded
    /// captures, and owed "disarmed" alerts.
    nonisolated static func sweepEndLine(pass: Int, landed: Int, toUpload: Int, staying: Int, checks: Int,
                                         alerts: Int) -> String {
        let left = toUpload + staying + checks + alerts
        return "Pending sweep ended at pass \(pass): \(landed) landed, \(left) left (\(toUpload) to upload, \(staying) that "
            + "stay on this iPhone, \(checks) discard checks, \(alerts) owed alerts)"
    }

    /// `syncFromCloud`, and whether the fetch reached iCloud and ran to the end: an owed restore
    /// is settled only then.
    private func pullFromCloud(limit: Int, asker: PullAsker) async -> (added: Int, complete: Bool, end: PullEnd) {
        pullSequence += 1
        let sequence = pullSequence
        var lease: CloudEnrollment.Lease?
        #if DEBUG
        let needsLease = cloudFetchForTesting == nil || requiresCloudLeaseForTesting
        #else
        let needsLease = true
        #endif
        if needsLease {
            let attempt = await cloud.leaseForPull()
            guard let granted = attempt.lease else {
                return pullCouldNotStart(asker, limit: limit, stopped: attempt.stopped, sequence: sequence)
            }
            lease = granted
        }
        let fetch = await fetchFromCloud(limit: limit, lease: lease)
        // The account changed meanwhile: a stop; a late result under a lease no longer current is set aside.
        if let lease, !cloud.enrollment.isCurrent(lease) {
            return pullCouldNotStart(asker, limit: limit, stopped: true, sequence: sequence)
        }
        let end: PullEnd = fetch.complete ? .finished : fetch.stopped ? .stopped : .unfinished
        noteOutcome(asker, limit: limit, end: end, unreadable: fetch.unreadable, sequence: sequence)
        // A stop merges nothing: its batch is partial, and a partial batch can
        // list a device whose interruption it did not read, with no line to say the read was incomplete. A stop's
        // records come again with the next pull.
        guard end != .stopped, !fetch.events.isEmpty else { return (0, fetch.complete, end) }
        let added = eventStore.mergeFromCloud(fetch.events)
        if added > 0 { eventCount = eventStore.events.count }
        return (added, fetch.complete, end)
    }

    /// Who asked for a pull: the pulls the owner is there for put up the
    /// orange line; the launch's and an alert's never do.
    enum PullAsker {
        case home, eventLog, verify, launch, alert

        var putsUpTheLine: Bool { self == .home || self == .eventLog || self == .verify }
    }

    /// How a pull ended: it ran to the end, a step failed, or Malinois stopped it (a screen closed, iOS's account notice,
    /// error 36), which changes nothing shown.
    enum PullEnd { case finished, unfinished, stopped }

    /// The outcome Home and the Event Log show, since 1.16: a finished pull clears an
    /// unfinished outcome only if it asked as far; any finished pull gives its count of records it cannot read, but a
    /// shorter one leaves the deeper retry up and never lowers a deeper one's count, whose records lie further back; an unfinished one is shown, with what
    /// it counted before it stopped or what the finished ones found where that is more, only when its asker puts up the line, and not over a read for the same account
    /// begun after it that finished as deep; a stop changes nothing.
    private func noteOutcome(_ asker: PullAsker, limit: Int, end: PullEnd, unreadable: Int, sequence: Int) {
        switch end {
        case .finished:
            // Not over the count of one begun after it that finished as deep.
            if finishedReads.contains(where: { $0.key >= limit && $0.value > sequence }) { return }
            finishedReads[limit] = sequence
            let deeper = unreadableFound.flatMap { limit < $0.depth ? $0 : nil }
            let count = max(unreadable, deeper?.count ?? 0)
            unreadableFound = count > 0 ? (count, deeper?.depth ?? limit) : nil
            if let depth = unfinishedDepth, limit < depth {
                if let shown = lastCloudPull, shown.unreadable != count {
                    lastCloudPull = CloudPullOutcome(complete: shown.complete, unreadable: count)
                }
                return
            }
            unfinishedDepth = nil
            lastCloudPull = CloudPullOutcome(complete: true, unreadable: count)
        case .unfinished:
            guard asker.putsUpTheLine else { return }
            if finishedReads.contains(where: { $0.key >= limit && $0.value > sequence }) { return }
            unfinishedDepth = max(unfinishedDepth ?? 0, limit)
            lastCloudPull = CloudPullOutcome(complete: false, unreadable: max(unreadable, unreadableFound?.count ?? 0))
        case .stopped:
            return
        }
    }

    /// A pull whose account check failed, or whose account changed while it ran, its lease
    /// gone stale: with the account verified this launch, a failure that passes is the pull's own, said if
    /// its asker puts up the line, and a stop changes nothing. Without a live verification (a relaunch before the first
    /// lookup, after iOS's notice, another account named, signed out) no pull's outcome is shown, not the one before's
    /// either: Home's row and Settings explain the account (while an installation waits for its verified account, a
    /// failed read says nothing, as in 1.15: a limit in ADR 0116).
    private func pullCouldNotStart(_ asker: PullAsker, limit: Int, stopped: Bool,
                                   sequence: Int) -> (added: Int, complete: Bool, end: PullEnd) {
        guard cloud.enrollment.verified else {
            verificationLost()
            return (0, false, .stopped)
        }
        let end: PullEnd = stopped ? .stopped : .unfinished
        noteOutcome(asker, limit: limit, end: end, unreadable: 0, sequence: sequence)
        return (0, false, end)
    }

    /// The verification lost (the coordinator's watch on it, or a pull finding it gone): the orange line, its count and
    /// its depth go at once, whatever an older pull later reports.
    func verificationLost() {
        if lastCloudPull != nil { lastCloudPull = nil }
        (unfinishedDepth, unreadableFound) = (nil, nil)
        finishedReads = [:]
    }

    /// iCloud's newest records, whether the fetch ran to the end, and how many records it found and could not read:
    /// this fetch's own, never another's that ran meanwhile; or, under the test seam, the
    /// closure's.
    private func fetchFromCloud(limit: Int, lease: CloudEnrollment.Lease?) async
        -> (events: [Event], complete: Bool, unreadable: Int, stopped: Bool) {
        #if DEBUG
        if let fetch = cloudFetchForTesting {
            let answer = await fetch(limit)
            // A stand-in's unfinished answer under a cancelled task is a stop, read at this step as the real fetch reads
            // its own.
            return (answer.events, answer.complete, cloudUnreadableForTesting, !answer.complete && Task.isCancelled)
        }
        #endif
        let fetch = await cloud.fetchRecentEventsReporting(limit: limit, lease: lease)
        return (fetch.events, fetch.complete, fetch.unreadable, fetch.stopped)
    }

    /// Where one downloaded capture belongs on the event — decided by IDENTITY (its
    /// camera label, or the legacy slot token), never by arrival order:
    /// dictionary ordering could store rear bytes under a "Front" label, and a retry
    /// could duplicate the already-held camera into the missing slot, mislabeled, burning
    /// the retry.
    enum MediaPlacement: Equatable {
        case primary(setLabel: Bool)
        case secondary(setLabel: Bool)
        case skip
    }

    /// Pure (unit-tested).
    nonisolated static func mediaPlacement(itemCamera: String?, itemSlot: String,
                                           primaryFilled: Bool, secondaryFilled: Bool,
                                           primaryCamera: String?,
                                           secondaryCamera: String?) -> MediaPlacement {
        if let cam = itemCamera {
            // A capture whose camera the event already names belongs in THAT slot — and
            // nowhere at all once the slot is filled (the no-duplicate rule).
            if primaryCamera == cam { return primaryFilled ? .skip : .primary(setLabel: false) }
            if secondaryCamera == cam { return secondaryFilled ? .skip : .secondary(setLabel: false) }
            // Unnamed slots adopt the capture and take its label.
            if primaryCamera == nil, !primaryFilled { return .primary(setLabel: true) }
            if secondaryCamera == nil, !secondaryFilled { return .secondary(setLabel: true) }
            return .skip
        }
        // Legacy primary/secondary record names carry a position, not a camera — honor it.
        if itemSlot == "primary" { return primaryFilled ? .skip : .primary(setLabel: false) }
        if itemSlot == "secondary" { return secondaryFilled ? .skip : .secondary(setLabel: false) }
        return .skip
    }

    /// Whether a downloaded capture whose bytes are `digest` may fill `slot` ("primary", "secondary") of a record whose
    /// photos and clips this phone signed as `signed` (`EvidenceSigner.whileSigningHeld`): when no revision of this
    /// phone's names that slot (a copy from another device, a record from before 1.10, or one signed without it), or when
    /// they are the bytes the latest revision naming it signed.
    /// Pure.
    nonisolated static func mayFill(_ slot: String, with digest: EvidenceForm.Digest, signed: [String: EvidenceForm.Digest]) -> Bool {
        signed[slot].map { $0 == digest } ?? true
    }

    /// How a full-evidence download went: whether anything landed, and whether every
    /// candidate slot in iCloud was actually checked. `complete == false` means captures
    /// may exist beyond what came back (a per-ID fetch failure, or the fetch not running
    /// at all), or a capture that came back could not be kept here — the UI
    /// must not present that as "iCloud holds nothing".
    struct EvidenceDownload: Equatable {
        let landed: Bool
        let complete: Bool
        /// A capture came back that is not the one this phone signed for its record, and was not added:
        /// the event's screen says so.
        var refused = false
        /// A capture came back that does not fit within the size limit with the photos and clips this phone has, and was
        /// not added: a download never removes others to make room. The event's screen says so.
        var noRoom = false
        /// A capture came back and could not be kept here: it failed to stage or to store, or what this phone signed, or the
        /// room there is, could not be told. The event's screen says so; `complete` is then false too.
        var notKept = false
    }

    /// iCloud's full-media fetch for one event, or the test's stand-in.
    private func fetchFullMedia(for id: UUID, manifest: [String]?) async -> CloudExfiltrator.FullMediaFetch? {
        #if DEBUG
        if let fetch = fullMediaFetchForTesting { return await fetch(id, manifest) }
        #endif
        return await cloud.fetchFullMedia(for: id, manifest: manifest)
    }

    /// Stage a downloaded asset off the main actor, preserving the existing size caps and file validation, with the
    /// digest of what was staged, which the download compares with what this phone signed.
    /// The returned source is consumed by EventStore; failed staging leaves the event unchanged.
    nonisolated static func stageDownloadedAsset(at url: URL) async -> (media: EventStore.MediaSource, ext: String, digest: EvidenceForm.Digest)? {
        await Task.detached(priority: .userInitiated) { () -> (EventStore.MediaSource, String, EvidenceForm.Digest)? in
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            let prefix = (try? handle.read(upToCount: 16)).flatMap { $0 } ?? Data()
            try? handle.close()
            switch CloudExfiltrator.mediaKind(ofPrefix: [UInt8](prefix)) {
            case .jpeg:
                // Size judged by metadata BEFORE the whole-file read.
                guard CloudExfiltrator.fileSizeAcceptable(url, limit: Self.maxDownloadedStillBytes),
                      let data = try? Data(contentsOf: url) else { return nil }
                return (.still(data), "jpg", EvidenceHash.digest(of: data))
            case .movie:
                guard CloudExfiltrator.fileSizeAcceptable(url, limit: Self.maxDownloadedMovieBytes) else { return nil }
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString + ".mov")
                guard (try? FileManager.default.copyItem(at: url, to: tmp)) != nil,
                      let digest = try? EvidenceHash.digest(ofFileAt: tmp) else { return nil }
                return (.clip(tmp), "mov", digest)
            case nil:
                return nil
            }
        }.value
    }

    /// The reset's notice, in its words, with how many events are re-uploading.
    nonisolated static func resetNotice(_ count: Int) -> String {
        "iCloud's protected data was reset, which cleared the cloud copies. This device is re-uploading \(count) event(s)."
    }

    /// The store re-queued more once its reading had read the log, after a reset found while it waited:
    /// the notice counts them with the rest. The count is only the notice's: the records it counts went from uploaded to
    /// waiting, and the re-queue also voided the receipts of records already waiting, uncounted. The sweep that sends
    /// all of them is the one the end of the wait asks next (`theReadingsWaitEnded`).
    func requeuedAfterTheReading(_ more: Int) {
        guard more > 0 else { return }
        if reuploadingAfterTheReset == 0 { logStateChange(.news(.dataReset)) }   // the first of them
        reuploadingAfterTheReset += more
        cloudReuploadCount = nil
        cloudResetNotice = Self.resetNotice(reuploadingAfterTheReset)
        Log.engine.warning("Requeued \(more, privacy: .public) more event(s) for re-upload once the log was read")
    }

    /// An iCloud encrypted-data reset purges every record in the zone. Apple's
    /// prescribed recovery is a local re-upload: mark everything this device holds as
    /// pending again — the one sanctioned exception to sync-state monotonicity — tell the
    /// owner, and let the existing retry machinery carry it back up, with a sweep that must not be lost: a reset is
    /// found during a sweep, after a record's upload, and that sweep chose its records before. Once per
    /// process: repeated failures while the reset settles must not re-run the requeue storm.
    /// Found while the store's reading waits, the log's records are re-queued once the reading has read them
    /// (`requeuedAfterTheReading`).
    func handleEncryptedDataResetIfNeeded() {
        guard cloud.encryptedDataResetDetected, !encryptedResetHandled else { return }
        encryptedResetHandled = true
        cloud.acknowledgeEncryptedDataReset()
        let requeued = eventStore.requeueAllForReupload()
        reuploadingAfterTheReset = requeued
        cloudReuploadCount = nil   // this notice is not the launch check's, and stays as it is
        cloudResetNotice = Self.resetNotice(requeued)
        if requeued > 0 { logStateChange(.news(.dataReset)) }   // for Home's line goes at the next ARM
        Log.engine.warning("Encrypted-data reset detected; requeued \(requeued, privacy: .public) event(s) for re-upload")
        sweepAfterTheRunningOne()   // found during a sweep, which chose its records before the re-queue
    }

    /// A completion describes only its submitted snapshot. Ignore a changed or deleted event,
    /// preserving pending late evidence or a newer successful upload. Ignore only sync state, the contents of
    /// uploaded-media receipts, which can advance during the upload, the armed session's name, which is the store's
    /// own (ADR 0095), and which camera's file is lost, which no record carries; the receipt generation and every other field must still match. This completion compares
    /// local cache filenames and the discard-check obligation strictly.
    @discardableResult
    func applyUploadCompletion(_ state: CloudSyncState, snapshot: Event) -> Bool {
        guard matchesUploadSnapshot(snapshot) else { return false }
        eventStore.setSyncState(state, for: snapshot.id)
        return true
    }

    /// A failed fact (including a thumbnail still owed) reopens only its still-matching row. The uploader calls this
    /// inside the event's write queue; a later queued success therefore cannot be demoted by this completion.
    /// Cache paths and discard-check bookkeeping may change during the save without a newer successful fact.
    /// Their current values are kept for the retry; changed capture content, the whole capture's loss, attribution and epoch stay strict.
    func reopenAfterFailedFact(_ snapshot: Event) {
        guard !snapshot.isMirrored, matchesUploadSnapshot(snapshot, forFailedFact: true) else { return }
        eventStore.reopenForReupload(snapshot.id)
    }

    /// The log is about to save something of the record `id` that iCloud's copy lacks: the right PIN's mark, or a long handling's count. Where all of it is in
    /// iCloud, its row waits again from before that save on. A stop of Malinois between the save and its sending would otherwise leave it showing as
    /// synced for good, and the owner's other devices with the older record. The sending closes the row again (`aFactLanded`); the receipts keep its
    /// photo from going twice.
    func reopenUntilItsFactLands(_ id: UUID) {
        guard let row = eventStore.events.first(where: { $0.id == id }), row.cloudSyncState == .synced, !row.isMirrored, backupAllows(row) else { return }
        landedMeanwhile[id] = row
        eventStore.reopenForReupload(id)
    }

    /// A fact landed whole. Where the event's full upload had landed just before it, and only what the fact carries had changed in the log meanwhile (the
    /// right PIN's mark, a flood's count), all of it is in iCloud now: the row is synced. Otherwise it stood at "Syncing…" until the next run sent the
    /// photo once more. A photo that has come since keeps it waiting, for its own upload. Nor is a long handling's record called synced while it goes on: a stop
    /// of Malinois would leave iCloud's count behind for good. Its last count settles it.
    func aFactLanded(_ snapshot: Event) {
        guard snapshot.id != liveFloodAnchorID, let whole = landedMeanwhile[snapshot.id], matchesUploadSnapshot(snapshot, forFailedFact: true),
              let row = eventStore.events.first(where: { $0.id == snapshot.id }),
              row.receiptEpoch == whole.receiptEpoch, row.primaryCamera == whole.primaryCamera, row.secondaryCamera == whole.secondaryCamera,
              [whole.mediaFilename, nil].contains(row.mediaFilename), [whole.secondaryMediaFilename, nil].contains(row.secondaryMediaFilename)
        else { return }
        landedMeanwhile[snapshot.id] = nil
        eventStore.setSyncState(.synced, for: snapshot.id)
    }

    /// Receipts may grow during an upload and sync state may advance; the session's name is the store's own, and a
    /// writer's copy may lack it (ADR 0095); a status entry's end is in no record. Full-upload completions compare
    /// every other field. Failed facts
    /// additionally ignore cache references and the local discard-check obligation: pruning, downloading and a presence
    /// answer can change them during a save, without a newer successful write winning.
    /// This only reopens the current row; its next queued upload reads the current paths, manifest and revision.
    /// Capture identity/content, the whole capture's loss, attribution, receipt generation and all other fields but those remain
    /// compared; one camera's loss isn't, since no record carries it.
    private func matchesUploadSnapshot(_ snapshot: Event, forFailedFact: Bool = false) -> Bool {
        guard let row = eventStore.events.first(where: { $0.id == snapshot.id }) else { return false }
        return Self.isAsSent(row, snapshot, forFailedFact: forFailedFact)
    }

    /// Pure: whether `row`, the log's record, is still the one that was sent as `snapshot` (`matchesUploadSnapshot`'s
    /// comparison, which the marks of what failed go by too).
    nonisolated static func isAsSent(_ row: Event, _ snapshot: Event, forFailedFact: Bool = false) -> Bool {
        var current = row
        var submitted = snapshot
        current.cloudSyncState = .pending
        submitted.cloudSyncState = .pending
        current.uploadedMedia = nil   // noted by this upload as its files landed
        submitted.uploadedMedia = nil
        // The session's name is the store's own, set at the add unless the writer stated it, so not every copy has it: not the
        // record's content, and no iCloud record carries it (ADR 0095).
        current.armedSession = nil
        submitted.armedSession = nil
        // Nor does one carry which camera's file is lost: noted while the record goes up, it asks for no further send. What another device goes by is the list of files.
        current.camerasLost = nil
        submitted.camerasLost = nil
        // A status entry's record carries no end (`CloudExfiltrator.makeStateRecord`), so one that gets its end while it goes up,
        // the length of what it tells, is the one that was sent. Once its record carries an end, it is compared again.
        if RecordRules.goesUpAsAStatusEntry(submitted) { current.endDate = submitted.endDate }
        if forFailedFact {
            current.mediaFilename = nil
            submitted.mediaFilename = nil
            current.secondaryMediaFilename = nil
            submitted.secondaryMediaFilename = nil
            current.mediaDiscardUnchecked = nil
            submitted.mediaDiscardUnchecked = nil
        }
        return current == submitted
    }

    /// Downloads an event's full-resolution capture(s) from iCloud into the local store
    /// — the retrieval half of the backup promise. The store takes ownership exactly as it does for a fresh capture: UUID
    /// filename, evidence-grade protection, derived thumbnail. Also recovers media the
    /// byte cap evicted locally, while iCloud still has it (a clean-up can have deleted it: ADR 0117). The
    /// files join the record as it is when they land: a fetch can replace a mirror while the
    /// download runs, and writing back the copy read before it undid that. Camera
    /// placement also uses that current record, after staging and storage have finished, so
    /// newly learned labels and captures from another download cannot be overwritten.
    /// What lands counts toward the media byte limit: it is added only if it fits within the limit with the
    /// files the log names, and a later pass can free it as a copy iCloud has, which can be downloaded
    /// again while iCloud still has it.
    /// A capture iCloud gave that cannot be kept here (it fails to stage or to store) leaves the download incomplete,
    /// as an unchecked slot does: the rest is still to get.
    /// A capture of a record this phone signed joins it only as signed:
    /// one whose bytes are not those the latest revision naming its slot signed is not added
    /// (`refused`), and iCloud's copy is left as it is; while the signer cannot tell, the capture waits for another
    /// try, as an unchecked slot does. The comparison and the attachment fall in one turn of the signer's; a file the
    /// download stored that does not join its record is removed at once, as is the private copy a clip was staged
    /// into.
    func downloadFullEvidence(for id: UUID) async -> EvidenceDownload {
        // Nothing is asked of iCloud about a record marked to stay, whatever its flags say (ADR 0097's decision 6).
        guard let event = eventStore.events.first(where: { $0.id == id }), event.keptLocal != true else {
            return EvidenceDownload(landed: false, complete: true)
        }
        let lease: CloudEnrollment.Lease?
        #if DEBUG
        if fullMediaFetchForTesting != nil, !requiresCloudLeaseForTesting { lease = nil } else {
            guard let granted = await cloud.acquireCloudLease() else { return EvidenceDownload(landed: false, complete: false) }
            lease = granted
        }
        #else
        guard let granted = await cloud.acquireCloudLease() else { return EvidenceDownload(landed: false, complete: false) }
        lease = granted
        #endif
        guard let fetch = await fetchFullMedia(for: id, manifest: event.downloadManifest) else {
            // The fetch never ran (account, network, thrown) — nothing was checked.
            return EvidenceDownload(landed: false, complete: false)
        }
        if let lease, !cloud.enrollment.isCurrent(lease) { return EvidenceDownload(landed: false, complete: false) }
        guard !fetch.media.isEmpty else {
            return EvidenceDownload(landed: false, complete: fetch.complete)
        }
        var landed = false
        var notKept = false   // a capture that came back is not on the record, nor one in its place already
        var refused = false   // a capture came back that is not the one this phone signed
        var noRoom = false    // a capture came back that does not fit within the size limit
        captures: for item in fetch.media {
            // Skip known duplicates before copying bytes, but decide again after every await:
            // a cloud merge or another download may fill or name a slot while storage runs.
            guard let before = eventStore.events.first(where: { $0.id == id }) else { break }
            guard Self.placement(camera: item.camera, slot: item.slot, in: before) != .skip else { continue }
            guard let staged = await Self.stageDownloadedAsset(at: item.fileURL) else { notKept = true; continue }
            // The private copy a clip was staged into goes with this capture's every way out: the store takes it when it
            // keeps the capture, and otherwise it is removed.
            defer { Self.discardStaged(staged.media) }
            if let lease, !cloud.enrollment.isCurrent(lease) {
                return EvidenceDownload(landed: landed, complete: false, refused: refused, noRoom: noRoom, notKept: notKept)
            }
            switch await join(staged, camera: item.camera, slot: item.slot, to: id, lease: lease) {
            case .landed: landed = true
            case .refused: refused = true
            case .noRoom: noRoom = true   // its slot was checked: not "try again for the rest"
            case .notKept: notKept = true
            case .skipped: continue
            case .gone: break captures
            case .stale:
                return EvidenceDownload(landed: landed, complete: false, refused: refused, noRoom: noRoom, notKept: notKept)
            }
        }
        return EvidenceDownload(landed: landed, complete: fetch.complete && !notKept, refused: refused, noRoom: noRoom,
                                notKept: notKept)
    }

    /// Removes the private copy a clip was staged into (`stageDownloadedAsset`) when the store did not take it: a photo is
    /// staged in memory, and a clip the store kept has already left that copy.
    nonisolated static func discardStaged(_ media: EventStore.MediaSource) {
        if case .clip(let copy) = media { try? FileManager.default.removeItem(at: copy) }
    }

    /// A capture a download staged: its source, its extension and its digest (`stageDownloadedAsset`).
    typealias StagedDownload = (media: EventStore.MediaSource, ext: String, digest: EvidenceForm.Digest)

    /// What became of one capture a download brought.
    enum DownloadJoin: Sendable {
        /// Added to its slot.
        case landed
        /// Not the capture this phone signed for its slot: not added.
        case refused
        /// Does not fit within the size limit with the photos and clips this phone has: not added.
        case noRoom
        /// Not kept here: the signer could not tell what it signed, or the store failed; the rest is still to get.
        case notKept
        /// Not needed: its slot was filled meanwhile.
        case skipped
        /// The record is gone.
        case gone
        /// The cloud account changed: the download stops.
        case stale
    }

    /// Where a capture saved under `camera`'s name (or the legacy `slot`) goes in `record` (`mediaPlacement`).
    nonisolated static func placement(camera: String?, slot: String, in record: Event) -> MediaPlacement {
        mediaPlacement(itemCamera: camera, itemSlot: slot, primaryFilled: record.mediaFilename != nil,
                       secondaryFilled: record.secondaryMediaFilename != nil, primaryCamera: record.primaryCamera,
                       secondaryCamera: record.secondaryCamera)
    }

    /// Stores `staged` and adds it to its slot of record `id` in one turn of the log's signer (`whileSigningHeld`): the
    /// capture compared with what this phone signed there, a signature in progress finished first and one the file holds
    /// counted, and no signature made between the comparison and the attachment.
    /// Without a signer (a test's engine), nothing is compared.
    private func join(_ staged: StagedDownload, camera: String?, slot: String, to id: UUID,
                      lease: CloudEnrollment.Lease?) async -> DownloadJoin {
        guard let downloadSigner else {
            return await place(staged, camera: camera, slot: slot, to: id, lease: lease, signed: [:])
        }
        return await downloadSigner.whileSigningHeld(mediaOf: id) { [weak self] signed in
            // The signer cannot tell now (its file unreadable): the capture waits, never added unchecked.
            guard let self, let signed else { return .notKept }
            return await self.place(staged, camera: camera, slot: slot, to: id, lease: lease, signed: signed)
        }
    }

    /// The store, then the placement and the attachment from one current snapshot with no suspension between them, so a
    /// newly learned rear label is never overwritten by a stale front-slot decision. A file this
    /// stored that does not join its record (refused, its slot filled meanwhile, the record gone or the account
    /// changed) is removed at once, as no record names it.
    private func place(_ staged: StagedDownload, camera: String?, slot: String, to id: UUID, lease: CloudEnrollment.Lease?,
                       signed: [String: EvidenceForm.Digest]) async -> DownloadJoin {
        guard let stored = await eventStore.store(staged.media, ext: staged.ext) else { return .notKept }
        var joined = DownloadJoin.skipped
        defer { if joined != .landed { eventStore.discardUnattached(stored.filename) } }
        // Room for it, measured last: the placement and the adding below follow in the same turn of the
        // main actor as the answer. Not known (captures kept being saved while the files were measured): it waits for
        // another try, as an unchecked slot does.
        let space = await room(for: stored.filename)
        guard space != .notKnown else {
            joined = .notKept
            return joined
        }
        if let lease, !cloud.enrollment.isCurrent(lease) {
            joined = .stale
            return joined
        }
        guard var current = eventStore.events.first(where: { $0.id == id }) else {
            joined = .gone
            return joined
        }
        switch Self.placement(camera: camera, slot: slot, in: current) {
        case .primary(let setLabel):
            // Not the capture this phone signed for the slot: not added.
            guard Self.mayFill("primary", with: staged.digest, signed: signed) else {
                joined = .refused
                return joined
            }
            // No room: not added, and nothing removed to make room.
            guard space == .fits else {
                joined = .noRoom
                return joined
            }
            current.mediaFilename = stored.filename
            if setLabel {
                // The place takes the file's camera; a thumbnail the record already had came with no camera named, so its
                // camera is not known, and the screen names none over it once the file is gone.
                if current.thumbnailData != nil { current.thumbnailCameraUnknown = true }
                current.primaryCamera = camera
            }
            if current.thumbnailData == nil { current.thumbnailData = stored.thumbnail }
        case .secondary(let setLabel):
            guard Self.mayFill("secondary", with: staged.digest, signed: signed) else {
                joined = .refused
                return joined
            }
            guard space == .fits else {
                joined = .noRoom
                return joined
            }
            current.secondaryMediaFilename = stored.filename
            if setLabel { current.secondaryCamera = camera }
        case .skip:
            return joined
        }
        eventStore.update(current)
        joined = .landed
        return joined
    }

    /// Whether a downloaded file fits within the size limit.
    enum DownloadRoom: Equatable {
        case fits
        case noRoom
        /// Captures kept being saved while the files were measured.
        case notKnown
    }

    /// Whether the file `name` a download stored fits within the size limit with the photos and clips the log names, so
    /// that a download never removes others to make room. Their sizes
    /// are measured off the main actor, and measured again while a capture was saved or a set-aside log deleted during the measuring, so that the
    /// answer holds for the turn of the main actor that adds the file; after three such changes in a row it is not known.
    private func room(for name: String) async -> DownloadRoom {
        let bytes = EventStore.mediaFileSize(named: name, in: eventStore.mediaDirectory)
        for _ in 0..<3 {
            let measured = await eventStore.measureStoredMedia()
            guard measured.what == eventStore.whatIsMeasured else { continue }   // a capture saved meanwhile, or a set-aside log deleted
            return bytes <= eventStore.mediaBudget - measured.bytes ? .fits : .noRoom
        }
        return .notKnown
    }
}

extension MonitoringCloudCoordinator {
    /// A refusal noted, an evidence upload's or a test's: Home's and the arm check's line (ADR 0101), and the count that
    /// keeps a save begun before it from clearing it (ADR 0103), and an upload's refusal begun before it from
    /// replacing it.
    func noteRefusal(quota: Bool) {
        refusalsNoted += 1
        cloudPushRefusedForQuota = quota
        cloudPushRefused = true
    }

    /// A save that went through, a test's or an arm or disarm record's, begun when `refusalsNoted` was `begun`: a full
    /// iCloud's refusal goes, with a test's saved one, unless a refusal was noted since it began (ADR 0103).
    /// A refusal for another reason stays for the upload it is about.
    func clearFullICloudRefusal(ifNoneSince begun: Int) {
        guard refusalsNoted == begun else { return }
        forgetFullICloudRefusal()
    }

    /// A full iCloud's refusal forgotten: a save went through, or iCloud named an account other than the one this iPhone
    /// is verified for, whose refusal it was (ADR 0103). Since 1.15 no test's refusal is saved across a launch.
    func forgetFullICloudRefusal() {
        guard cloudPushRefusedForQuota else { return }
        cloudPushRefused = false
        cloudPushRefusedForQuota = false
    }

    /// The owner's ARM tap's check of iCloud, started as the warm-up's account lookup
    /// answers, with its lease. Its answer is applied only while that lease is current, whatever the backup switch says by
    /// then: a full iCloud's refusal is noted at once, a confirmed save clears a full iCloud's refusal noted
    /// before the check began, an encrypted-data reset runs today's recovery, and anything else notes nothing. Then,
    /// after a confirmed save or a save with no answer, when the record may exist, its record is deleted once, by its exact
    /// name, under the same lease and with backup on. The arming flow waits for none of it.
    func checkICloudTakesASave(lease: CloudEnrollment.Lease, answered: @escaping @MainActor (CloudExfiltrator.ArmCheckAnswer) -> Void = { _ in }) {
        let begun = refusalsNoted
        let lifetime = retainHostForFiniteWork()
        Task {
            defer { lifetime.keepAlive() }
            let (answer, name) = await cloud.checkICloudTakesASave(lease: lease)
            answered(answer)   // for the arming list, whatever the answer
            guard cloud.enrollment.isCurrent(lease) else { return }   // an account changed meanwhile: no answer
            switch answer {
            case .landed:
                clearFullICloudRefusal(ifNoneSince: begun)
            case .refused(let failure):
                // A refusal noted since the check began is the newer one: this one changes nothing.
                if failure.quota, refusalsNoted == begun { noteRefusal(quota: true) }
                if failure.reset { handleEncryptedDataResetIfNeeded() }
            case .noAnswer, .nothing:
                break
            }
            guard answer == .landed || answer == .noAnswer else { return }
            await cloud.deleteArmCheckRecord(named: name, lease: lease)
        }
    }
}
