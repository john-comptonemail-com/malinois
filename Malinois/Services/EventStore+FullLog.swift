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
    /// their times, its entries of removed records and of its allowance (ADR 0114), of its lapses' cap (ADR 0115)
    /// and the one that counts its other screens from the sixth on (BACKLOG 290). A persistent noise that nothing joined takes none of the 50 places: a
    /// machine near the phone would have them all in a few days, and somebody's visit none. None with no live session.
    nonisolated static func liveSessionPins(_ events: [Event], liveSession: String?) -> Set<UUID> {
        guard let liveSession, liveSession != Event.noArmedSession else { return [] }
        let own = events.filter { !$0.isMirrored && $0.armedSession == liveSession }
        let status = own.filter { $0.isStateChange || $0.interrupted == true }
        var pins = Set(own.filter { !($0.isStateChange || $0.interrupted == true || $0.isANoiseAlone) }.suffix(liveSessionFirstIncidents).map(\.id))
        pins.formUnion(status.suffix(liveSessionFirstStatusEntries).map(\.id))
        pins.formUnion(status.filter {
            $0.stateChange == Event.sessionRecordsRemovedKind || $0.stateChange == Event.uploadAllowanceReachedKind
                || $0.stateChange == Event.lapsesCappedKind   // BACKLOG 265's group 6, part 7
                || $0.stateChange == Event.coversCappedKind   // BACKLOG 290
        }.map(\.id))
        return pins
    }

    /// A photo or clip is being taken for the record `id`: the limit passes over it (`capturesUnderWay`).
    func captureBegins(for id: UUID) { capturesUnderWay[id, default: 0] += 1 }

    /// It is over, whatever came of it, and what it brought is in the record. Once none is left the record goes with the others.
    func captureEnds(for id: UUID) {
        guard let running = capturesUnderWay[id] else { return }
        capturesUnderWay[id] = running > 1 ? running - 1 : nil
    }

    /// How many entries nobody has seen the limit passes over: a tenth of the budget.
    nonisolated static let unseenEntriesKept = 10

    /// Pure (unit-tested): this phone's own entries that the limit passes over until the Event Log has been opened after them, from
    /// `events` newest first: wrong PINs on any pad but the armed screen's, which has records of its own (full-183, BACKLOG 290).
    /// Whoever tried them could otherwise push them out with entries that need no PIN. The first ten alone, so that others like them
    /// push none out, and most of the budget stays free. A mark that can't be read yet (`seen` nil) counts none as seen.
    nonisolated static func unseenPins(_ events: [Event], seen: Set<UUID>?) -> Set<UUID> {
        let unseen = events.filter { event in
            !event.isMirrored && event.stateChange.flatMap(WrongPINPad.init(kind:)) != nil && seen?.contains(event.id) != true
        }
        return Set(unseen.suffix(unseenEntriesKept).map(\.id))
    }

    /// The count-retention facts for one row. Status includes arm/disarm, settings changes
    /// and interruption records; all other rows use the incident budget.
    struct EvictionRow {
        let id: UUID
        /// When it began, by the phone's clock: how close a long handling's photos are to one another (`thinned`).
        var at: Date?
        var isFlood = false
        /// A flood's own record, which counts its trips, and no photo of it.
        var isAFloodsRecord = false
        /// It is known to have no picture (`Event.isKnownToHaveNoPicture`): of a long handling's records it goes before any other.
        var hasNoPicture = false
        /// The armed session it names: no handling goes on from one to the next.
        var session: String?
        var isSynced = false
        var isAudit = false
        var isMirrored = false
        /// Its upload is running (item 114; status entries too, item 116): never taken, and
        /// counted as already going.
        var inFlight = false
        /// The arm record of another device Home lists as armed (ADR 0088, as amended; rounds o and p): never taken,
        /// the next oldest entry going in its place, so a device armed for weeks keeps its row on Home.
        var armsAListedDevice = false
        /// This phone's own incident the correct PIN marked the owner's ("You (disarm)"), once the Event Log has been opened after it: the
        /// first to go (ADR 0114, amended in 1.17).
        var isOwnerDisarm = false
        /// One of the live armed session's first rows, or its notice of removals or of its allowance, never taken while
        /// the session is live (ADR 0114); or one of the first entries nobody has seen (`unseenPins`); or the record of a flood that goes on
        /// (`EventStore.openFloodRecord`), or one whose photo or clip is being taken (`capturesUnderWay`). Not counted as going.
        var pinned = false
    }

    /// Pure retention policy, with newest-first input, in three pools: incidents, this phone's own status entries, and
    /// other devices' status entries. The incident pool discards, oldest first within each class, the owner's own
    /// disarm records that have been seen ("You (disarm)"), then mirrored copies, their sustained-activity copies first (ADR 0117), including
    /// its newest mirror, then floods, synced evidence and finally pending evidence (ADR 0114). This phone's own floods are not taken from the
    /// oldest on but thinned out, so that what is left shows the whole of a long handling (`thinned`; BACKLOG 290).
    /// The record of a flood that still goes on is a pinned one, and so is one whose photo or clip is still being taken.
    /// Each status pool discards its oldest entries: other devices' have a pool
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
            func mayGo(_ row: EvictionRow) -> Bool {
                row.id != protected && !row.inFlight && !row.armsAListedDevice && !row.pinned && !taken.contains(row.id)
            }
            func take(_ id: UUID) {
                result.append(id)
                taken.insert(id)
                overflow -= 1
            }
            func pass(_ matches: (EvictionRow) -> Bool) {
                for row in rows.reversed() {
                    guard overflow > 0 else { return }
                    if mayGo(row), matches(row) { take(row.id) }
                }
            }
            if incidents { pass { $0.isOwnerDisarm && !$0.isMirrored } }
            // Another device's sustained-activity copies before its other copies: a long handling's first copies stay
            // longest (ADR 0117).
            if incidents { pass { $0.isMirrored && $0.isFlood } }
            pass { $0.isMirrored }
            if incidents {
                if overflow > 0 {
                    let floods = rows.filter { $0.isFlood && !$0.isMirrored && !taken.contains($0.id) }
                    thinned(floods, by: overflow, mayGo: mayGo).forEach(take)
                }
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

    /// A flood has a photo every 20 seconds at most (`EngineTiming.floodCaptureInterval`).
    private nonisolated static let photosInterval: TimeInterval = 20

    /// Pure (unit-tested): which of a long handling's photos go, `count` at most, from `floods` newest first. The records that have no picture go before any
    /// photo (astra-117d-1; BACKLOG 290). Among those, and then among the photos, it is each time the one whose neighbours, before and after it in that
    /// handling, are closest together in time. So those that are left lie spread over the whole of it, and a visit in the middle of a long noise is not gone by
    /// the morning. The distance counts in steps of `photosInterval`, since no two are the same to the second. Of several alike one that iCloud has goes first,
    /// so that what is on this iPhone alone stands better, though no stretch is emptied for it; then the one with the lowest ID, which is a chance one: always
    /// the earliest would leave one part of the night half as covered as another. Never one at an end: a handling's first, which is its own record with its
    /// count, nor its last; those go after these, the oldest first. One that may not go counts as a neighbour. The place in the log is what makes neighbours,
    /// so a clock that was set back takes none apart; between two, it makes a distance as any other. Where no times are given none goes here.
    nonisolated static func thinned(_ floods: [EvictionRow], by count: Int, mayGo: (EvictionRow) -> Bool) -> [UUID] {
        var left = Array(floods.reversed())   // oldest first
        /// A handling begins with its own record, and none goes on in another armed session.
        func begins(_ index: Int) -> Bool {
            index == 0 || left[index].isAFloodsRecord || left[index].session != left[index - 1].session
        }
        func distance(around index: Int) -> TimeInterval? {
            guard left[index].at != nil, !begins(index), index < left.count - 1, !begins(index + 1),
                  let before = left[index - 1].at, let after = left[index + 1].at else { return nil }
            return (abs(after.timeIntervalSince(before)) / photosInterval).rounded()
        }
        var gone: [UUID] = []
        while gone.count < count {
            var closest: (index: Int, distance: TimeInterval)?
            for index in left.indices where mayGo(left[index]) {
                guard let own = distance(around: index) else { continue }
                if let found = closest {
                    let row = left[index], other = left[found.index]
                    if row.hasNoPicture != other.hasNoPicture {
                        if row.hasNoPicture { closest = (index, own) }
                        continue
                    }
                    if own > found.distance { continue }
                    if own == found.distance, row.isSynced == other.isSynced ? row.id.uuidString > other.id.uuidString : other.isSynced { continue }
                }
                closest = (index, own)
            }
            guard let closest else { break }
            gone.append(left.remove(at: closest.index).id)
        }
        return gone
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
