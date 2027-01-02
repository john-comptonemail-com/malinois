//
//  EventStore+Versions.swift
//  Malinois
//
//  What holds where two versions of one event meet: another device's copy, an older copy of this phone's own, the log read again
//  after the unlock. Every function here only looks at what it is given and answers. Apart from EventStore.swift, which sits at
//  the lint size limit.
//

import Foundation

extension EventStore {
    /// Folds events mirrored from iCloud into the log, newest-first: a new id is added, and a
    /// copy of one already held replaces it only as `supersedes` allows. The log keeps the order things happened on
    /// this phone, never a sort by time, which a clock set back would steer: the
    /// rows it holds stay where they are; this phone's own rows it did not hold (the journal's recovery, what was
    /// written while the phone was locked) go first, as given, the newest first; another device's copies, and this
    /// phone's signer lines (written at their statement's time, `add`'s `placedByItsTime`), take their place by their
    /// time, below every row newer than them.
    ///
    /// **First-hand evidence always wins.** An incoming copy never replaces an event captured
    /// on this device, whatever it claims; it is discarded outright, never merged field by
    /// field. This is the safety property the whole feature rests on: the log is the most
    /// critical structure in the app, first-hand evidence captured on this device outranks a
    /// claim arriving over the network, and an update path is exactly where a merge bug would
    /// be able to damage real evidence. A MIRROR (another device's event held here) may be
    /// replaced by a copy of itself that knows more, a later revision or an equal one with a
    /// grown count, a further tripwire, a new failure reason or a newly staged thumbnail, and keeps the media downloaded onto it
    /// (`inheritingLocalEnrichment`). From a copy of any revision it learns that its capture was
    /// lost after its local files were discarded (`learningTheLoss`).
    ///
    /// Pure so it can be tested without CloudKit, which cannot run in the Simulator at all.
    nonisolated static func merged(local: [Event], incoming: [Event]) -> [Event] {
        var byID = [UUID: Event](minimumCapacity: local.count + incoming.count)
        var order: [UUID] = []
        for e in local where byID.updateValue(e, forKey: e.id) == nil { order.append(e.id) }
        var arrived: [UUID] = [], byTime: [UUID] = []
        for e in incoming {
            if let existing = byID[e.id] {
                if supersedes(incoming: e, existing: existing) {
                    byID[e.id] = inheritingLocalEnrichment(existing: existing, incoming: e)
                } else if let learned = learningFromACopy(existing: existing, incoming: e) {
                    byID[e.id] = learned
                }
            } else {
                byID[e.id] = e
                if RecordRules.isPlacedByItsTime(e) {
                    byTime.append(e.id)
                } else {
                    arrived.append(e.id)
                }
            }
        }
        var result = (arrived + order).compactMap { byID[$0] }
        for id in byTime {
            guard let row = byID[id] else { continue }
            result.insert(row, at: place(of: row, in: result))
        }
        return result
    }

    /// Where a record goes that is placed by its time: below every row newer than it, so that it takes no newer row's place in the limit. A stop of this
    /// iPhone's goes above everything of its own session, and looks no further than the first row that is no newer. A clock that was ahead for a while
    /// leaves rows that seem newer than all that follows, and below one of them the stop would stand among the old entries, which go first on a full log.
    nonisolated static func place(of record: Event, in log: [Event]) -> Int {
        if RecordRules.isAStop(record), !record.isMirrored {
            let session = record.armedSession.flatMap { $0 == Event.noArmedSession ? nil : $0 }   // none before 1.14, and none of a re-arm's countdown
            return log.firstIndex { $0.startDate <= record.startDate || session != nil && $0.armedSession == session && !$0.isMirrored } ?? log.count
        }
        return log.lastIndex { $0.startDate > record.startDate }.map { $0 + 1 } ?? 0
    }

    /// Whether an incoming copy may replace one already held.
    ///
    /// **First-hand evidence is never replaced** — that is the rule the whole merge exists to
    /// protect, and it is unconditional. What used to be conflated with it is the case of a
    /// *mirror* meeting a later revision of itself: an id already present was rejected outright,
    /// so a copy fetched from another device was frozen at whatever arrived first. In practice
    /// that was always the sparse pre-capture "fact", because the subscription fires on record
    /// creation and the fast fact is what creates it — so the other device kept a thumbnail-less
    /// stub of every event, permanently, and no later fetch could repair it.
    ///
    /// A mirror may therefore be superseded by a strictly later revision of the same event, or
    /// by an equal revision that has learned more: a count that grew, a tripwire that joined, a capture's failure
    /// reason it did not have, or a thumbnail whose first staging failed. A mirror still never displaces
    /// first-hand evidence,
    /// whatever its revision.
    nonisolated static func supersedes(incoming: Event, existing: Event) -> Bool {
        guard existing.isMirrored, incoming.isMirrored else { return false }
        let incomingRev = incoming.cloudRevision ?? 0
        let existingRev = existing.cloudRevision ?? 0
        if incomingRev > existingRev { return true }
        // Equal revisions can still differ in the fields whose values grow WITHIN a revision:
        // the coalesced flood count, and the wrong-PIN count (a capture that failed
        // leaves the full push at the fact's revision, so the fact's count-less copy froze the
        // same way). Without this arm, a mirror that first fetched rev 2 at count 1 was FROZEN —
        // every later fetch carried the same revision, failed strictly-greater, and the
        // receiving device showed a plain row while the capturing device said "sustained ×14"
        // (found on two devices, 2026-08-30).
        // The capture's failure reason froze the same way
        // (a failed capture attaches no evidence, so its push keeps the fact's revision, and the
        // other phone never said why there was no photo). A staged thumbnail can newly arrive at the same revision too.
        // And so did a tripwire's name that joined during the capture, where no photo followed.
        // Monotonic on purpose: a count or the tripwires must grow, a reason newly appear or a thumbnail newly arrive; no count may
        // shrink, no tripwire be missing and the reason may not go away. Replays and stale duplicates still lose.
        guard incomingRev == existingRev else { return false }
        let floods = (incoming: incoming.sustainedCount ?? 0, existing: existing.sustainedCount ?? 0)
        let attempts = (incoming: incoming.wrongPINCount ?? 0, existing: existing.wrongPINCount ?? 0)
        let reason = (incoming: incoming.captureFailure != nil, existing: existing.captureFailure != nil)
        let sensors = (incoming: tripped(incoming), existing: tripped(existing))
        guard floods.incoming >= floods.existing, attempts.incoming >= attempts.existing, sensors.incoming.isSuperset(of: sensors.existing),
              reason.incoming || !reason.existing else { return false }
        return floods.incoming > floods.existing || attempts.incoming > attempts.existing
            || sensors.incoming != sensors.existing
            || (reason.incoming && !reason.existing)
            || (incoming.thumbnailData != nil && existing.thumbnailData == nil)
    }

    /// The tripwires that tripped for `event`. A noise that persists is no trip (ADR 0127), so Sound isn't among its own until it trips itself.
    nonisolated private static func tripped(_ event: Event) -> Set<SensorType> {
        Set(event.triggeredSensors).subtracting(event.persistentNoise == true ? [.audio] : [])
    }

    /// Pure (unit-tested): what a superseding mirror copy inherits from the copy it replaces.
    /// A cloud-decoded mirror carries `mediaFilename` nil BY CONSTRUCTION (the file is not on
    /// this device) — but the owner may have downloaded full evidence onto this mirror, and a
    /// wholesale replacement dropped that reference, stranding the file for the orphan sweep
    /// to delete. Locally-born enrichment survives, each downloaded file in
    /// the slot of its camera (`carryingFiles`); everything the cloud copy actually carries
    /// (counts, revision, metadata) wins as before.
    nonisolated static func inheritingLocalEnrichment(existing: Event, incoming: Event) -> Event {
        var out = carryingFiles(of: existing, into: incoming)
        if existing.mediaDiscarded == true { out.mediaDiscarded = true }   // never taken back
        if existing.isMirrored, let known = existing.sourceDeviceID { out.sourceDeviceID = known }   // never replaced (ADR 0113)
        // A thumbnail whose camera is not known stays so while the newer copy names no camera for the first place
        // either: the place's name is still the downloaded file's.
        if existing.thumbnailCameraUnknown == true, incoming.primaryCamera == nil { out.thumbnailCameraUnknown = true }
        // Never a thumbnail the decoder would refuse (one an older version saved).
        if out.thumbnailData == nil, let kept = existing.thumbnailData, kept.count <= CloudExfiltrator.maxThumbnailBytes {
            out.thumbnailData = kept
        }
        return out
    }

    /// Pure (unit-tested): `incoming` with the files downloaded onto `existing`, each in the slot of its camera.
    /// A file the download placed by its camera (`MonitoringCloudCoordinator.mediaPlacement`) goes to the
    /// slot the later record names for that camera; where it names none, the file keeps its own slot if the later
    /// record leaves that slot unnamed, or else takes the other, unnamed one, and gives the slot its camera. A file a
    /// legacy position placed, with no camera known, keeps its position. When the files would not land in empty
    /// slots of their own, they keep the slots they had, as before 1.12: no file is dropped.
    nonisolated static func carryingFiles(of existing: Event, into incoming: Event) -> Event {
        var out = incoming
        let held = [existing.mediaFilename.map { (file: $0, camera: existing.primaryCamera, primary: true) },
                    existing.secondaryMediaFilename.map { (file: $0, camera: existing.secondaryCamera, primary: false) }]
            .compactMap { $0 }
        func label(_ primary: Bool) -> String? { primary ? incoming.primaryCamera : incoming.secondaryCamera }
        func empty(_ primary: Bool) -> Bool { (primary ? incoming.mediaFilename : incoming.secondaryMediaFilename) == nil }
        /// The slot a file goes to: true for the first.
        func slot(file camera: String?, from primary: Bool) -> Bool {
            guard let camera else { return primary }   // a legacy position: kept
            if incoming.primaryCamera == camera { return true }
            if incoming.secondaryCamera == camera { return false }
            if label(primary) == nil { return primary }
            if label(!primary) == nil { return !primary }
            return primary
        }
        let slots = held.map { slot(file: $0.camera, from: $0.primary) }
        guard Set(slots).count == slots.count, slots.allSatisfy(empty) else {
            if out.mediaFilename == nil { out.mediaFilename = existing.mediaFilename }
            if out.secondaryMediaFilename == nil { out.secondaryMediaFilename = existing.secondaryMediaFilename }
            return out
        }
        for (item, primary) in zip(held, slots) {
            if primary {
                out.mediaFilename = item.file
                if out.primaryCamera == nil, let camera = item.camera {
                    out.primaryCamera = camera
                    // Named after the downloaded file while the copy has a thumbnail, which came with no camera named.
                    if out.thumbnailData != nil { out.thumbnailCameraUnknown = true }
                }
            } else {
                out.secondaryMediaFilename = item.file
                if out.secondaryCamera == nil { out.secondaryCamera = item.camera }
            }
        }
        return out
    }

    /// Pure (unit-tested): a mirror that learns its capture is gone locally and from iCloud.
    /// The capturing phone marks the loss (`mediaDiscarded`) on a copy that
    /// may carry the same revision as the one held (the thumbnail stays) or, from an older version,
    /// a lower one; neither may replace it (`supersedes`), so the flag alone is taken, and the copy
    /// held keeps everything else it had. First-hand evidence is never touched; nil when nothing is
    /// learned.
    nonisolated static func learningTheLoss(existing: Event, incoming: Event) -> Event? {
        guard existing.isMirrored, incoming.isMirrored, incoming.mediaDiscarded == true,
              existing.mediaDiscarded != true else { return nil }
        var learned = existing
        learned.mediaDiscarded = true
        return learned
    }

    /// Pure (unit-tested): what a held mirror learns from a copy of itself that does not replace it, in one pass: the loss
    /// flag (`learningTheLoss`), and the identifier of the device that made it, when it has none (ADR 0113). Never over an
    /// identifier already there, and never on first-hand evidence; nil when nothing is learned.
    nonisolated static func learningFromACopy(existing: Event, incoming: Event) -> Event? {
        var learned = learningTheLoss(existing: existing, incoming: incoming) ?? existing
        if existing.isMirrored, incoming.isMirrored, existing.sourceDeviceID == nil, let id = incoming.sourceDeviceID {
            learned.sourceDeviceID = id
        }
        return learned == existing ? nil : learned
    }

    /// Reconciles the on-disk log with entries queued while the log was unreadable.
    ///
    /// Both sides are first-hand records from this device, so both survive; ids dedupe them and
    /// the result is newest-first like everything else: what was written while the phone was locked (`queued`, the
    /// newest first) goes first, as it came, whatever its time. A record this phone made while the
    /// reading waited is on both sides as it is in memory: the reload took that copy for its saved rows, the journal's
    /// line and the log's row (`rows(_:takingTheCopiesMadeWhileWaiting:)`; ADR 0091), since the merge prefers the disk's
    /// copy of a first-hand record and a saved row is an older one. A copy from iCloud is never taken that way, so it meets
    /// the rule for copies here.
    ///
    /// **This replaces a real data-loss path**. The old code
    /// ended the wait (`awaitingUnlock`, before ADR 0090) *without reading the disk copy* whenever anything had been added
    /// while locked — its comment said it was keeping those entries "rather than clobber [them]
    /// with the disk copy", but the effect was the reverse: re-enabling persistence meant the
    /// next write put that small in-memory array over the entire historical log. Reachable in
    /// practice, and on the one path where it costs the most — a force-quit followed by a
    /// background launch before first unlock, which is exactly when the log matters.
    nonisolated static func reconciledAfterUnlock(disk: [Event], queued: [Event]) -> [Event] {
        merged(local: disk, incoming: queued)
    }

    /// Pure (unit-tested): which of another device's copies in `log` have a tripwire that the copy in `held` had not, or their first wrong PIN: news to who
    /// has read that one. No other change is, a late photo or an upload's progress among them, nor one that came with
    /// "Right PIN entered". A noise that persists is no trip (ADR 0127), so Sound's own trip in it is a tripwire more.
    nonisolated static func joinedSince(_ held: [Event], in log: [Event]) -> Set<UUID> {
        let before = Dictionary(held.lazy.filter(\.isMirrored).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Set(log.lazy.filter { now in
            guard let was = before[now.id], now.ownerAttributed != true else { return false }
            return !tripped(now).isSubset(of: tripped(was)) || (now.wrongPINCount ?? 0) > 0 && (was.wrongPINCount ?? 0) == 0
        }.map(\.id))
    }

    /// Pure (unit-tested): what a merge actually changed — events present now that weren't
    /// before, and events whose content differs from the copy previously held.
    nonisolated static func mergeChanges(from before: [Event],
                                         to after: [Event]) -> (inserted: Int, updated: Int) {
        let byID = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var inserted = 0, updated = 0
        for e in after {
            guard let old = byID[e.id] else { inserted += 1; continue }
            if old != e { updated += 1 }
        }
        return (inserted, updated)
    }

    /// Pure (unit-tested): saved rows read back at the unlock, each row of a record this phone made while the reading
    /// waited taken as that record is in memory, the others as they are, in their order (ADR 0091). The log's rows are
    /// read so: a row of such a record is one that a reload which waited again part-way through wrote, and what changed
    /// the record afterwards (an upload's completion, an update) waited for a write. Its journal line, the record as it
    /// was added, is passed over at the reload, which places the copy in memory (`recoverFromJournal`).
    nonisolated static func rows(_ rows: [Event], takingTheCopiesMadeWhileWaiting made: [Event]) -> [Event] {
        guard !made.isEmpty else { return rows }
        let inMemory = Dictionary(made.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.map { inMemory[$0.id] ?? $0 }
    }

    /// Pure (unit-tested): of what was in memory when the reading began again, the records this phone made itself while
    /// it waited (`made`), never a copy from iCloud under one's ID (ADR 0091).
    nonisolated static func copiesMadeWhileWaiting(_ queued: [Event], made: Set<UUID>) -> [Event] {
        queued.filter { made.contains($0.id) && !$0.isMirrored }
    }

    /// Pure: whether a write gives the event a media file it did not have.
    nonisolated static func attachesMedia(before: Event, after: Event) -> Bool {
        (after.mediaFilename != nil && after.mediaFilename != before.mediaFilename)
            || (after.secondaryMediaFilename != nil && after.secondaryMediaFilename != before.secondaryMediaFilename)
    }

    /// Pure (unit-tested): a whole-value update may never walk back fields that only move
    /// forward. Callers hold value copies of an event across async gaps — `respond()` holds
    /// one across the whole capture — and anything written to the STORED copy meanwhile
    /// (owner attribution at disarm, a sync state advanced by a completed push) was silently
    /// erased when the stale copy was written back. Attribution is
    /// monotonic at `true`; sync state reuses the exact `setSyncState` rule this write-back
    /// used to bypass. So is `keptLocal`: `add` marks the stored copy of an
    /// event recorded while iCloud backup is off, and the response's own copy, written back
    /// when its capture ends, never had the mark.
    nonisolated static func preservingMonotonicFields(current: Event, incoming: Event) -> Event {
        var out = incoming
        if current.ownerAttributed == true { out.ownerAttributed = true }
        if current.keptLocal == true { out.keptLocal = true }
        if current.filesStayOnThisPhone == true { out.filesStayOnThisPhone = true }   // set as it was built (ADR 0114)
        // The store's own, set at the add: a writer's copy, made before it, has no name unless it stated one (ADR 0095).
        out.armedSession = current.armedSession
        // A capture's loss, and a check of it still owed, are not taken back by a copy from before them.
        if current.mediaDiscarded == true { out.mediaDiscarded = true }
        if current.mediaDiscardUnchecked == true, out.mediaDiscarded != true { out.mediaDiscardUnchecked = true }
        // Nor is a fact that the record is signed with: signed with it once and without it later, it would say that it was taken back (ADR 0132).
        if current.soundHadNoReadings == true { out.soundHadNoReadings = true }
        if current.visionHadNoCamera == true { out.visionHadNoCamera = true }
        if current.armedByItself == true { out.armedByItself = true }
        if current.armedOnBattery == true { out.armedOnBattery = true }
        if current.volumeWentBelowHalf == true { out.volumeWentBelowHalf = true }
        if current.visionWatchedTheMove == true { out.visionWatchedTheMove = true }
        // Nor is the name of a tripwire that joined meanwhile, and a noise's event that became Sound's own is no noise's again.
        out.triggeredSensors = MonitoringTripResponder.foldedSensors(incoming.triggeredSensors, adding: Set(current.triggeredSensors))
        if current.persistentNoise != true { out.persistentNoise = current.persistentNoise }
        // Nor is one camera's loss.
        let lost = Event.camerasInOrder((current.camerasLost ?? []) + (incoming.camerasLost ?? []))
        out.camerasLost = lost.isEmpty ? nil : lost
        // The camera files that reached iCloud only grow, within one generation: a copy from before
        // iCloud's copies were found gone brings back none of the receipts that loss voided.
        let generation = max(current.receiptEpoch ?? 0, incoming.receiptEpoch ?? 0)
        func receipts(_ event: Event) -> [String] { (event.receiptEpoch ?? 0) == generation ? event.uploadedMedia ?? [] : [] }
        let landed = receipts(incoming) + receipts(current).filter { !receipts(incoming).contains($0) }
        out.uploadedMedia = landed.isEmpty ? nil : landed
        out.receiptEpoch = generation == 0 ? nil : generation
        if !mayTransitionSyncState(from: current.cloudSyncState, to: incoming.cloudSyncState) {
            out.cloudSyncState = current.cloudSyncState
        }
        // A Vision reference still the record no longer names is not named again by a copy from before: every
        // copy names it from the record's birth, so its going is the only change, and the trip response's own copy is
        // written back when its capture ends.
        if current.visionReferenceFilename == nil { out.visionReferenceFilename = nil }
        // A thumbnail's camera, once not known, is not known again by a copy from before the note.
        if current.thumbnailCameraUnknown == true { out.thumbnailCameraUnknown = true }
        // The device's identifier a mirror learned is not lost by a copy from before it (ADR 0113).
        if out.sourceDeviceID == nil, let known = current.sourceDeviceID { out.sourceDeviceID = known }
        return out
    }

    /// Pure (unit-tested): `.synced` is terminal except to itself.
    nonisolated static func mayTransitionSyncState(from: CloudSyncState, to: CloudSyncState) -> Bool {
        from != .synced || to == .synced
    }

    /// Pure (unit-tested): the log with every synced FIRST-HAND event returned to pending, and the
    /// upload receipts of every first-hand event it picks voided in a new generation, a partly
    /// uploaded capture's too. A capture already pruned locally owes a new-generation loss check.
    /// Local-only and already-pending events keep their
    /// sync state — they are in the retry set regardless. Mirrors are excluded: the capturing device owns its
    /// evidence's re-upload, and re-publishing a mirror stamped this device's name — under
    /// `.allKeys`, racing the capturing device's richer re-upload — falsified provenance
    /// and could regress the cloud copy. The accepted residue: if the capturing device is
    /// gone, its mirrored copies stay local after an encrypted-data reset. `only`, when given, limits it to those
    /// events.
    nonisolated static func requeuedForReupload(_ events: [Event], only: Set<UUID>? = nil) -> (events: [Event], changed: Int) {
        var changed = 0
        let out = events.map { e -> Event in
            guard !e.isMirrored, only?.contains(e.id) ?? true else { return e }
            var copy = e
            // iCloud's copies are gone, so what this phone noted as landed no longer says what iCloud holds, for a
            // partly uploaded capture as for a synced one: void, in a new generation that no older
            // copy and no earlier upload's report can bring back. A generation at the largest integer, which only a
            // damaged or edited log has, stays there.
            copy.uploadedMedia = nil
            copy.receiptEpoch = min(e.receiptEpoch ?? 0, Int.max - 1) + 1
            // A capture already pruned while synced no longer has its local files or a current cloud receipt, or not one camera's of the two.
            // Owe the existing account-bound check in this generation before deciding whether its capture, or that camera's file, is lost. A camera is named only once a file
            // of it was stored. Not for a record marked to stay: nothing of it was ever sent (ADR 0097's decision 6).
            let isGone = [(e.primaryCamera, e.mediaFilename), (e.secondaryCamera, e.secondaryMediaFilename)].contains { camera, file in
                file == nil && camera.map { !(e.camerasLost ?? []).contains($0) } ?? false
            }
            if isGone, e.mediaDiscarded != true, e.keptLocal != true {
                copy.mediaDiscardUnchecked = true
            }
            if e.cloudSyncState == .synced {
                copy.cloudSyncState = .pending   // iCloud's copy is gone
                if e.keptLocal != true { changed += 1 }   // one marked to stay never goes up again (ADR 0097's decision 6)
            }
            return copy
        }
        return (out, changed)
    }
}
