//
//  EventStore+FullLog.swift
//  Malinois
//
//  The event limit's order of removal: its budgets, with the live armed session's first rows it passes over (ADR 0114) and the
//  places that other devices' events have beside this phone's (ADR 0133). The storage cap's is in EventStore+MediaLimit.swift. Apart from
//  EventStore.swift, which sits at the lint size limit.
//

import Foundation

extension EventStore {
    /// How many of the live armed session's first incidents the limit passes over: a tenth of the budget.
    nonisolated static let liveSessionFirstIncidents = 50
    /// How many of the live armed session's first status entries the limit passes over: a tenth of the budget.
    nonisolated static let liveSessionFirstStatusEntries = 10

    /// Pure (unit-tested): the rows the limit passes over while `liveSession` is live, from `events` newest first: the
    /// session's first 50 incidents and first 10 status entries of this phone's, by their place in the log, never by
    /// their times, and its entries of the kinds that the list keeps while armed (`StatusKind`): of removed records and of
    /// its allowance (ADR 0114), of its lapses' cap (ADR 0115), the one that counts its other screens from the sixth on, and
    /// those on a tripwire that failed again and again.
    /// A persistent noise that nothing joined takes none of the 50 places: a machine near the phone would have them all in a
    /// few days, and somebody's visit none. None with no live session.
    nonisolated static func liveSessionPins(_ events: [Event], liveSession: String?) -> Set<UUID> {
        guard let liveSession, liveSession != Event.noArmedSession else { return [] }
        let own = events.filter { !$0.isMirrored && $0.armedSession == liveSession }
        let status = own.filter(RecordRules.isAnEntry)
        var pins = Set(own.filter(RecordRules.isAmongTheFirstIncidents).suffix(liveSessionFirstIncidents).map(\.id))
        pins.formUnion(status.suffix(liveSessionFirstStatusEntries).map(\.id))
        pins.formUnion(status.filter { $0.statusLine?.marks.contains(.keptWhileArmed) == true }.map(\.id))
        return pins
    }

    /// A photo or clip is being taken for the record `id`: the limit passes over it (`capturesUnderWay`).
    func captureBegins(for id: UUID) { capturesUnderWay[id, default: 0] += 1 }

    /// It is over, whatever came of it, and what it brought is in the record. Once none is left the record goes with the others.
    func captureEnds(for id: UUID) {
        guard let running = capturesUnderWay[id] else { return }
        capturesUnderWay[id] = running > 1 ? running - 1 : nil
    }

    /// How many entries nobody has seen the limit passes over, of each of two sorts: a tenth of the budget. And how many wrong PINs on the armed screen.
    nonisolated static let unseenEntriesKept = 10

    /// Pure (unit-tested): this phone's own entries that the limit passes over until the Event Log has been opened after them, from
    /// `events` newest first, in two sorts that the list of kinds marks (`StatusKind`; ADR 0132): somebody tried to get in, as with a wrong PIN on
    /// any pad but the armed screen's, which has events of its own (`unseenWrongPINs`); and evidence is gone or may not have got out, or a time was not watched.
    /// Whoever caused one could otherwise push it out with entries that need no PIN. The first ten of each sort alone, so that others like them
    /// push none out, neither sort takes the other's places, and most of the budget stays free. Of those that say the very same only the first
    /// where the list says so (`onlyTheFirstIsKept`), or refused faces would have the places of the wrong PINs after them. A mark that can't be read
    /// yet (`seen` nil) counts none as seen.
    nonisolated static func unseenPins(_ events: [Event], seen: Set<UUID>?) -> Set<UUID> {
        let unseen = events.reversed().filter { !$0.isMirrored && $0.isStateChange && seen?.contains($0.id) != true }
        func first(_ sort: StatusKind.Marks) -> [UUID] {
            var had: Set<String?> = []
            return Array(unseen.filter { event in
                guard let marks = event.statusLine?.marks, marks.contains(sort) else { return false }
                // Clean-ups that were cut off share one place, whatever age was chosen, or the four ages would have most of the ten.
                if event.stateChange.flatMap(Event.iCloudMediaPurgeNotFinishedSummary(kind:)) != nil { return had.insert("a clean-up").inserted }
                return had.insert(event.stateChange).inserted || !marks.contains(.onlyTheFirstIsKept)
            }.map(\.id).prefix(unseenEntriesKept))
        }
        return Set(first(.keptAsATry) + first(.keptAsALoss))
    }

    /// Pure (unit-tested): the same for the wrong PINs on the armed screen, each an event: the first ten of this phone's that nobody has seen, from `events` newest
    /// first. Past the armed session's first incidents they would go as any other, though each of the other pads' stays.
    nonisolated static func unseenWrongPINs(_ events: [Event], seen: Set<UUID>?) -> Set<UUID> {
        Set(events.reversed().filter { !$0.isMirrored && ($0.wrongPINCount ?? 0) > 0 && seen?.contains($0.id) != true }.prefix(unseenEntriesKept).map(\.id))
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
        /// A copy, back from iCloud, of a record that this phone made itself (`isACopyOfItsOwn`): it has only the places that other devices leave free.
        var isOwnCopy = false
        /// Somebody with the PIN has had it in the open Event Log: from then on it counts like one that iCloud has.
        var isRead = false
        /// Its upload is running (status entries too): never taken, and
        /// counted as already going.
        var inFlight = false
        /// The arm record of another device Home lists as armed (ADR 0088, as amended): never taken,
        /// the next oldest entry going in its place, so a device armed for weeks keeps its row on Home.
        var armsAListedDevice = false
        /// One of the live armed session's first rows, or its notice of removals or of its allowance, never taken while
        /// the session is live (ADR 0114); one of the latest session's first incidents, until the next arming; or one of the first
        /// entries and wrong PINs nobody has seen (`unseenPins`, `unseenWrongPINs`); or the record of a flood that goes on
        /// (`EventStore.openFloodRecord`), or one whose photo or clip is being taken (`capturesUnderWay`). Not counted as going.
        var pinned = false
    }

    /// Whether `event` is a copy, back from iCloud, of a record that this phone made itself: by the identifier alone (ADR 0113), since two iPhones can have the
    /// same name. Without one on either side it counts as another device's.
    nonisolated static func isACopyOfItsOwn(_ event: Event, thisDevice: UUID?) -> Bool {
        guard let thisDevice, event.isMirrored else { return false }
        return event.sourceDeviceID == thisDevice
    }

    /// One budget of the limit: rows newest first, and how many of them may stay.
    private struct Pool {
        let rows: [EvictionRow]
        let cap: Int
        let areIncidents: Bool
    }

    /// The three budgets, each by itself: incidents, this phone's own status entries, and other devices' status entries. Copies that have a place of their
    /// own (ADR 0133) are left out, so they are neither counted nor taken:
    /// - Beside the incidents `mirroredIncidentCap` copies: the newest of another device's, whatever it is, so that what an alert told of is there; then other
    ///   devices' ordinary ones, the newest first; then their sustained activity, which would otherwise fill all places in half an hour of steady tapping.
    ///   Copies of this phone's own come after them all, in the same order: an iPhone that is tripped again and again pushes no other device's event out.
    /// - Beside this phone's status entries the newest copies of its own, as many as other devices leave free of theirs. The rest of them count with its
    ///   own entries, and go before those.
    private nonisolated static func pools(_ events: [EvictionRow], incidentCap: Int, auditCap: Int, mirroredIncidentCap: Int, mirroredAuditCap: Int) -> [Pool] {
        let incidents = events.filter { !$0.isAudit }, entries = events.filter(\.isAudit)
        let others = incidents.filter { $0.isMirrored && !$0.isOwnCopy }, own = incidents.filter { $0.isMirrored && $0.isOwnCopy }
        let older = Array(others.dropFirst())
        var inOrder: [EvictionRow] = Array(others.prefix(1))
        inOrder += older.filter { !$0.isFlood }
        inOrder += older.filter(\.isFlood)
        inOrder += own.filter { !$0.isFlood }
        inOrder += own.filter(\.isFlood)
        let othersEntries = entries.filter { $0.isMirrored && !$0.isOwnCopy }
        let ownCopies = entries.filter { $0.isMirrored && $0.isOwnCopy }.prefix(max(0, mirroredAuditCap - othersEntries.count))
        let placed = Set(inOrder.prefix(max(0, mirroredIncidentCap)).map(\.id)).union(ownCopies.map(\.id))
        return [Pool(rows: incidents.filter { !placed.contains($0.id) }, cap: incidentCap, areIncidents: true),
                Pool(rows: entries.filter { (!$0.isMirrored || $0.isOwnCopy) && !placed.contains($0.id) }, cap: auditCap, areIncidents: false),
                Pool(rows: othersEntries, cap: mirroredAuditCap, areIncidents: false)]
    }

    /// Pure (unit-tested): whether a budget is over, by the budgets of the order itself, so that a full log with every place in use is not.
    nonisolated static func isOverABudget(_ events: [EvictionRow], incidentCap: Int = maxIncidentEvents, auditCap: Int = maxAuditEvents,
                                          mirroredIncidentCap: Int = maxMirroredIncidentEvents, mirroredAuditCap: Int = maxMirroredAuditEvents) -> Bool {
        pools(events, incidentCap: incidentCap, auditCap: auditCap, mirroredIncidentCap: mirroredIncidentCap, mirroredAuditCap: mirroredAuditCap)
            .contains { $0.rows.count > $0.cap }
    }

    /// Pure retention policy, with newest-first input, in three pools, beside which some copies have places of their own (`pools`). The incident pool
    /// discards, oldest first within each class, mirrored copies, their sustained-activity copies first (ADR 0117), including
    /// its newest mirror, then floods, then evidence that is both synced and read, then what is one of the two, as one class, and finally pending evidence that nobody has
    /// read (ADR 0114, ADR 0133). This phone's own floods are not taken from the
    /// oldest on but thinned out, so that what is left shows the whole of a long handling (`thinned`).
    /// The record of a flood that still goes on is a pinned one, and so is one whose photo or clip is still being taken.
    /// Each status pool discards its oldest entries, copies of this phone's own before its originals: other devices' have a pool
    /// of their own, so they never displace this phone's own. The arm record of a device Home lists as armed is never
    /// taken. The newest first-hand row in each pool is protected, an in-flight flood anchor included, so a first-hand
    /// pool retains at least one row even with a zero cap. A row whose upload is running is never taken and, once no copy is left to take, counts as
    /// already going: no newer row of this phone's is taken in its place, and the store applies the limit again when the upload ends. A
    /// pinned row, one of the live armed session's first, is never taken either and does not count as going, its upload
    /// running or not: the budget is met by taking other rows.
    nonisolated static func countEvictionOrder(events: [EvictionRow], incidentCap: Int, auditCap: Int,
                                               mirroredIncidentCap: Int = maxMirroredIncidentEvents,
                                               mirroredAuditCap: Int = maxMirroredAuditEvents) -> [UUID] {
        func evict(_ pool: Pool) -> [UUID] {
            let rows = pool.rows, incidents = pool.areIncidents
            let protected = rows.first { !$0.isMirrored }?.id
            var overflow = rows.count - max(0, pool.cap)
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
            // Another device's sustained-activity copies before its other copies: a long handling's first copies stay
            // longest (ADR 0117).
            if incidents { pass { $0.isMirrored && $0.isFlood } }
            pass { $0.isMirrored }
            // From here a row whose upload runs counts as already going. Not for the copies, which go before every row of this phone's: one spared for an
            // upload would only go as that ends, and be told of as if it had had a place.
            overflow -= rows.filter { $0.inFlight && !$0.pinned && $0.id != protected }.count
            if incidents {
                if overflow > 0 {
                    let floods = rows.filter { $0.isFlood && !$0.isMirrored && !taken.contains($0.id) }
                    thinned(floods, by: overflow, mayGo: mayGo).forEach(take)
                }
                pass { $0.isFlood }
                pass { $0.isSynced && $0.isRead }
                pass { $0.isSynced || $0.isRead }
            }
            pass { _ in true }
            return result
        }
        return pools(events, incidentCap: incidentCap, auditCap: auditCap, mirroredIncidentCap: mirroredIncidentCap, mirroredAuditCap: mirroredAuditCap)
            .flatMap(evict)
    }

    /// A flood has a photo every 20 seconds at most (`EngineTiming.floodCaptureInterval`).
    private nonisolated static let photosInterval: TimeInterval = 20

    /// Pure (unit-tested): which of a long handling's photos go, `count` at most, from `floods` newest first. The records that have no picture go before any
    /// photo. Among those, and then among the photos, it is each time the one whose neighbours, before and after it in that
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

    /// Whether the event limit counts `event` with the synced records: one marked synced, except a record past its armed
    /// session's allowance that still has a photo or clip here, which exists nowhere else and goes with the records
    /// waiting to upload, by age (ADR 0117). Its upload state and the missed-upload entry do not change.
    nonisolated static func countsAsSyncedAtTheEventLimit(_ event: Event) -> Bool {
        event.cloudSyncState == .synced && !(event.filesStayOnThisPhone == true && !event.storedCameraNames.isEmpty)
    }
}
