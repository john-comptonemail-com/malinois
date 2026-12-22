//
//  EventStore+FullLog.swift
//  Malinois
//
//  The limits' orders of removal: the event limit's three budgets, with the live armed session's first rows it passes
//  over (ADR 0114), and the storage cap's. Apart from EventStore.swift, which sits at the lint size limit.
//

import Foundation

extension EventStore {
    /// How many of the live armed session's first incidents the limit passes over: a tenth of the budget.
    nonisolated static let liveSessionFirstIncidents = 50
    /// How many of the live armed session's first status entries the limit passes over: a tenth of the budget.
    nonisolated static let liveSessionFirstStatusEntries = 10

    /// Pure (unit-tested): the rows the limit passes over while `liveSession` is live, from `events` newest first: the
    /// session's first 50 incidents and first 10 status entries of this phone's, by their place in the log, never by
    /// their times, its entries of removed records and of its allowance (ADR 0114), and of its lapses' cap (ADR 0115).
    /// None with no live session.
    nonisolated static func liveSessionPins(_ events: [Event], liveSession: String?) -> Set<UUID> {
        guard let liveSession, liveSession != Event.noArmedSession else { return [] }
        let own = events.filter { !$0.isMirrored && $0.armedSession == liveSession }
        let status = own.filter { $0.isStateChange || $0.interrupted == true }
        var pins = Set(own.filter { !($0.isStateChange || $0.interrupted == true) }.suffix(liveSessionFirstIncidents).map(\.id))
        pins.formUnion(status.suffix(liveSessionFirstStatusEntries).map(\.id))
        pins.formUnion(status.filter {
            $0.stateChange == Event.sessionRecordsRemovedKind || $0.stateChange == Event.uploadAllowanceReachedKind
                || $0.stateChange == Event.lapsesCappedKind   // BACKLOG 265's group 6, part 7
        }.map(\.id))
        return pins
    }

    /// The count-retention facts for one row. Status includes arm/disarm, settings changes
    /// and interruption records; all other rows use the incident budget.
    struct EvictionRow {
        let id: UUID
        var isFlood = false
        var isSynced = false
        var isAudit = false
        var isMirrored = false
        /// Its upload is running (item 114; status entries too, item 116): never taken, and
        /// counted as already going.
        var inFlight = false
        /// The arm record of another device Home lists as armed (ADR 0088, as amended; rounds o and p): never taken,
        /// the next oldest entry going in its place, so a device armed for weeks keeps its row on Home.
        var armsAListedDevice = false
        /// This phone's own incident the correct PIN marked the owner's ("You (disarm)"): the first to go (ADR 0114).
        var isOwnerDisarm = false
        /// One of the live armed session's first rows, or its notice of removals or of its allowance: never taken while
        /// the session is live, and not counted as going (ADR 0114).
        var pinned = false
    }

    /// Pure retention policy, with newest-first input, in three pools: incidents, this phone's own status entries, and
    /// other devices' status entries. The incident pool discards, oldest first within each class, the owner's own
    /// disarm records ("You (disarm)"), then mirrored copies, their sustained-activity copies first (ADR 0117), including
    /// its newest mirror, then floods, synced evidence and finally pending evidence (ADR 0114). Each status pool discards its oldest entries: other devices' have a pool
    /// of their own, so they never displace this phone's own. The arm record of a device Home lists as armed is never
    /// taken. The newest first-hand row in each pool is protected, an in-flight flood anchor included, so a first-hand
    /// pool retains at least one row even with a zero cap. A row whose upload is running is never taken and counts as
    /// already going: no newer row is taken in its place, and the store applies the limit again when the upload ends. A
    /// pinned row, one of the live armed session's first, is never taken either and does not count as going, its upload
    /// running or not: the budget is met by taking other rows.
    nonisolated static func countEvictionOrder(events: [EvictionRow], incidentCap: Int, auditCap: Int,
                                               mirroredAuditCap: Int = maxMirroredAuditEvents) -> [UUID] {
        func evict(_ rows: [EvictionRow], cap: Int, incidents: Bool) -> [UUID] {
            let protected = rows.first { !$0.isMirrored }?.id
            var overflow = rows.count - max(0, cap) - rows.filter { $0.inFlight && !$0.pinned && $0.id != protected }.count
            guard overflow > 0 else { return [] }
            var result: [UUID] = []
            var taken = Set<UUID>()
            func pass(_ matches: (EvictionRow) -> Bool) {
                for row in rows.reversed() {
                    guard overflow > 0 else { return }
                    guard row.id != protected, !row.inFlight, !row.armsAListedDevice, !row.pinned, !taken.contains(row.id),
                          matches(row) else { continue }
                    result.append(row.id)
                    taken.insert(row.id)
                    overflow -= 1
                }
            }
            if incidents { pass { $0.isOwnerDisarm && !$0.isMirrored } }
            // Another device's sustained-activity copies before its other copies: a long handling's first copies stay
            // longest (ADR 0117).
            if incidents { pass { $0.isMirrored && $0.isFlood } }
            pass { $0.isMirrored }
            if incidents {
                pass { $0.isFlood }
                pass { $0.isSynced }
            }
            pass { _ in true }
            return result
        }
        return evict(events.filter { !$0.isAudit }, cap: incidentCap, incidents: true)
            + evict(events.filter { $0.isAudit && !$0.isMirrored }, cap: auditCap, incidents: false)
            + evict(events.filter { $0.isAudit && $0.isMirrored }, cap: mirroredAuditCap, incidents: false)
    }

    /// Pure (unit-tested): given events newest-first with their on-disk media sizes, which
    /// events' media to free to get under `budget` — and, separately, which evicted genuine captures are not
    /// currently synced. The caller reconciles receipts and cloud presence before deciding whether the capture
    /// was lost, so a metadata-only retry cannot imply that missing evidence is backed up.
    ///
    /// Order of loss: coalesced flood media first (synthetic noise), then synced media
    /// oldest-first (locally it is a cache — the cloud holds it and it can be re-downloaded),
    /// and only in a genuine storage emergency the oldest still-pending media.
    /// Media whose upload is running is neither counted nor taken, so no newer pending media goes
    /// in its place; the store prunes again when the upload ends.
    /// `neverUploaded`: events whose files Malinois never uploads, past their armed session's allowance (ADR 0114): never
    /// synced media, and their discard always a loss, flood media's too. `discardedBeforeUpload`: every file it takes that
    /// is not synced, a flood record's too, so its event says the limit removed it (BACKLOG 281's fable-1).
    /// `stillBytes`: the slow Vision trips' stills of the events not uploading now, counted toward `budget` and never
    /// removed: a still goes only with its record (ADR 0117). Each entry's `bytes` are its photos and clips alone, so an
    /// event left with only its still is no candidate, and when only stills are over the budget nothing more goes.
    nonisolated static func mediaEvictionOrder(
        sizes allSizes: [(id: UUID, isFlood: Bool, isSynced: Bool, bytes: Int64)],
        budget: Int64, inFlight: Set<UUID> = [], neverUploaded: Set<UUID> = [], stillBytes: Int64 = 0
    ) -> (evict: Set<UUID>, discardedBeforeUpload: Set<UUID>) {
        let sizes = allSizes.filter { !inFlight.contains($0.id) }
        var total = sizes.reduce(Int64(0)) { $0 + $1.bytes } + max(0, stillBytes)
        guard total > budget else { return ([], []) }
        var evict: Set<UUID> = []
        func pass(_ matches: ((id: UUID, isFlood: Bool, isSynced: Bool, bytes: Int64)) -> Bool) {
            for entry in sizes.reversed() {   // newest-first input → oldest-first here
                guard total > budget else { return }
                if matches(entry), entry.bytes > 0, !evict.contains(entry.id) {
                    evict.insert(entry.id)
                    total -= entry.bytes
                }
            }
        }
        pass { $0.isFlood }
        pass { $0.isSynced && !neverUploaded.contains($0.id) }
        pass { _ in true }     // storage emergency: pending media, oldest first
        // Synced media is treated as a cloud-backed cache. An unsynced file, flood media's too, needs the caller's
        // receipt/presence decision before its loss is recorded on its event.
        let discarded = Set(sizes.filter {
            evict.contains($0.id) && (!$0.isSynced || neverUploaded.contains($0.id))
        }.map { $0.id })
        return (evict, discarded)
    }

    /// Whether the event limit counts `event` with the synced records: one marked synced, except a record past its armed
    /// session's allowance that still has a photo or clip here, which exists nowhere else and goes with the records
    /// waiting to upload, by age (ADR 0117). Its upload state and the missed-upload entry do not change.
    nonisolated static func countsAsSyncedAtTheEventLimit(_ event: Event) -> Bool {
        event.cloudSyncState == .synced && !(event.filesStayOnThisPhone == true && !event.storedCameraNames.isEmpty)
    }
}
