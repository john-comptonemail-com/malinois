//
//  UploadRules.swift
//  Malinois
//
//  What decides an upload run's order: plain functions over plain values, with no
//  CloudKit, no settings store and no clock. The cloud coordinator holds the marks, asks these rules, and acts. And how
//  soon the five-minute check begins the next run while iCloud turns everything down.
//

import Foundation

enum UploadRules {

    // MARK: - The work

    /// One piece of a run's work: a record's upload, with the alert behind it when it carries one, or an owed "disarmed"
    /// alert sent alone.
    enum Work: Sendable {
        case upload(Event)
        case alert(Event)

        var event: Event {
            switch self { case .upload(let event), .alert(let event): return event }
        }

        var piece: Piece {
            switch self {
            case .upload(let event): return Piece(id: event.id, alert: false)
            case .alert(let event): return Piece(id: event.id, alert: true)
            }
        }
    }

    /// What a mark is kept by: an owed alert has one of its own, apart from its record's.
    struct Piece: Hashable, Sendable {
        let id: UUID
        let alert: Bool
    }

    /// What a record says, as far as its place in a run goes.
    enum Kind: Equatable, Sendable {
        /// Someone disarmed the phone, or cancelled a countdown: what the "disarmed" alert is sent for.
        case disarm
        /// An armed session was interrupted.
        case interruption
        /// Any other status entry that ends one: an automatic re-arm skipped, Malinois reinstalled.
        case otherEnd
        /// Any other incident.
        case incident
        /// Any other status entry, an arm among them.
        case status

        /// It ends an armed session, by the rule another phone lists this one as armed by (`Heartbeat.armedOtherDevices`).
        var endsASession: Bool { self == .disarm || self == .interruption || self == .otherEnd }
        var isIncident: Bool { self == .incident || self == .interruption }
    }

    static func kind(of event: Event) -> Kind {
        guard let entry = event.stateChange else { return event.interrupted == true ? .interruption : .incident }
        if CloudExfiltrator.disarmSignalWanted(kind: entry) { return .disarm }
        return Heartbeat.monitoringEnds.contains(entry) || entry == "reinstalled" ? .otherEnd : .status
    }

    // MARK: - The order

    /// Of the disarms and cancelled countdowns that wait, how many of the newest may go in front of the evidence. Without
    /// a limit, whoever knows the PIN could arm and disarm many times without a network and push the evidence behind all
    /// of it.
    static let disarmsInFront = 5

    /// Pure (unit-tested): the order a pass hands its work out in, each piece once. `work` comes with the newest records
    /// first. A pass that lands nothing hands out five pieces and ends, so what waits must not stand behind five that
    /// cannot get through: once everything new has been tried, the first five are one each of 2, 4, 5, 6 and 7, and 5, 6
    /// and 7 begin with another piece in each pass.
    /// 1. The disarms and cancelled countdowns not yet tried, their records and then owed alerts, as far as they are among
    ///    the `disarmsInFront` newest that wait, tried or not: a phone that never comes back tells it no other way, and
    ///    older ones do not take the places of those that failed.
    /// 2. Of those five, the newest that failed. No more of them: a pass ends after three failures in a row, so several
    ///    that cannot get through would stop the evidence behind them. An older one that failed is among 7, so that never
    ///    more than five go before a trip.
    /// 3. Incidents not yet tried.
    /// 4. Of the incidents that failed, the newest in the log, and only that one: it shows who has the phone, and after a
    ///    long outage the connection may be short. With the disarm of 2 it can take two of a pass's three failures in a row,
    ///    so the two alone never keep a pass from what stands behind them.
    /// 5. A turn for what failed and ends no armed session, an older trip above all: the one that failed longest ago.
    /// 6. A turn for what was never tried: the oldest status entry, so that newer ones keep none waiting.
    /// 7. The other disarms and cancelled countdowns not yet tried, then what failed and ends an armed session. They go
    ///    before every arm that an end still waiting may belong to, which has no turn in 5 or 6: another phone that reads
    ///    an arm without its end lists this one as armed.
    /// 8. The other status entries not yet tried, arms among them.
    /// 9. Everything else that failed, the one that failed longest ago first.
    static func order(_ work: [Work], marks: Marks) -> [Work] {
        let items = work.map { Item(work: $0, kind: kind(of: $0.event), failed: marks.number($0.piece)) }
        let untried = items.filter { $0.failed == nil }
        let failed = items.filter { $0.failed != nil }.sorted { ($0.failed ?? 0) < ($1.failed ?? 0) }

        let newest = items.filter { $0.kind == .disarm }.sorted { $0.work.event.startDate > $1.work.event.startDate }
            .prefix(disarmsInFront)
        let mayLead = Set(newest.map(\.work.piece))
        let again = newest.filter { $0.failed != nil }.prefix(1)
        let latest = items.filter { $0.failed != nil && $0.kind.isIncident }.prefix(1)

        // By their times, as another phone compares them (`Heartbeat.armedOtherDevices`). An owed alert's record has landed.
        let newestEnd = items.filter { $0.kind.endsASession && !$0.work.piece.alert }.map(\.work.event.startDate).max()
        func mayWaitForItsEnd(_ item: Item) -> Bool {
            guard item.work.event.stateChange == "armed", let newestEnd else { return false }
            return item.work.event.startDate <= newestEnd
        }
        let entries = untried.filter { $0.kind == .status || $0.kind == .otherEnd }
        let failedLongestAgo = failed.filter { item in
            !item.kind.endsASession && !mayWaitForItsEnd(item) && !latest.contains { $0.work.piece == item.work.piece }
        }.prefix(1)
        let neverTried = entries.filter { !mayWaitForItsEnd($0) }.suffix(1)
        let placed = Set((again + latest + failedLongestAgo + neverTried).map(\.work.piece))

        var handedOut = untried.filter { mayLead.contains($0.work.piece) }
        handedOut += again
        handedOut += untried.filter { $0.kind.isIncident }
        handedOut += latest
        handedOut += failedLongestAgo
        handedOut += neverTried
        handedOut += untried.filter { $0.kind == .disarm && !mayLead.contains($0.work.piece) }
        handedOut += failed.filter { $0.kind.endsASession && !placed.contains($0.work.piece) }
        handedOut += entries.filter { !placed.contains($0.work.piece) }
        handedOut += failed.filter { !$0.kind.endsASession && !placed.contains($0.work.piece) }
        return handedOut.map(\.work)
    }

    /// A piece of work as its place is decided: when it failed, nil for one not yet tried.
    private struct Item {
        let work: Work
        let kind: Kind
        let failed: Int?
    }

    // MARK: - What failed

    /// How a piece of work that a pass handed out ended.
    enum End: Equatable, Sendable { case landed, failed, stopped }

    /// Pure (unit-tested): it failed only if a save of it was tried and did not go through while Malinois still allowed
    /// it. A piece that Malinois itself stopped (iOS's account notice, backup turned off), or that was never sent (its
    /// account lookup failed), says nothing about its record: no failure.
    static func end(landed: Bool, tried: Bool, stillAllowed: Bool) -> End {
        if landed { return .landed }
        return tried && stillAllowed ? .failed : .stopped
    }

    /// What failed in this launch's runs, in the order it failed. A number, not a time: a clock set back changes nothing,
    /// and no two are equal. A mark belongs to the version of the record that was sent, so evidence that arrives meanwhile
    /// makes one that has not failed. In memory, across runs: a run ends after three passes that land nothing, and the
    /// next would begin with the same records again.
    struct Marks {
        private var marks: [Piece: (number: Int, sent: Event)] = [:]
        private var last = 0

        var isEmpty: Bool { marks.isEmpty }

        /// When `piece` last failed, as a number that grows with each failure; nil for one not yet tried.
        func number(_ piece: Piece) -> Int? { marks[piece]?.number }

        /// `work` failed: it goes behind everything that failed before it.
        mutating func noteFailure(_ work: Work) {
            last += 1
            marks[work.piece] = (last, work.event)
        }

        /// Keeps the marks of what `stillWaits` as it was sent, and drops the rest: a record that landed by any way, that
        /// changed, or that left the log.
        mutating func keep(where stillWaits: (Piece, Event) -> Bool) {
            marks = marks.filter { stillWaits($0.key, $0.value.sent) }
        }
    }

    // MARK: - How soon the five-minute check asks again

    /// How a pass went, as far as the wait below goes.
    enum PassEnd: Equatable, Sendable {
        /// iCloud answered, and turned down something of each record handed out: a full iCloud, usually.
        case allTurnedDown
        /// Something got through whole, or failed without an answer, which needs its next try soon.
        case other
        /// Nothing was handed out, or iCloud named a wait of its own, which the run keeps: it says nothing here.
        case saysNothing
    }

    static func passEnd(landed: Bool, refused: [Bool], namedAWait: Bool) -> PassEnd {
        if landed { return .other }
        if refused.isEmpty || namedAWait { return .saysNothing }
        return refused.allSatisfy { $0 } ? .allTurnedDown : .other
    }

    /// While iCloud turns down everything that waits, the five-minute check begins the next run after 10 minutes, then 20, 40, and then every 60: each run
    /// sends every record and clip again, which warms the iPhone and drains it. Counted in checks, not by a clock. In memory: a start sends at once.
    /// Only the check asks it. A tamper's own sending, a disarm, and every other trigger of a run go without.
    struct CheckWait: Equatable, Sendable {
        /// After so many runs in a row that were turned down, every so many checks.
        static let checks = [1, 2, 4, 8, 12]
        private var turnedDown = 0
        private var checksSince = 0

        /// The check runs: whether it may begin a run now.
        mutating func mayBegin() -> Bool {
            checksSince += 1
            return checksSince >= Self.checks[min(turnedDown, Self.checks.count - 1)]
        }

        mutating func note(_ end: PassEnd) {
            switch end {
            case .allTurnedDown:
                turnedDown = min(turnedDown + 1, Self.checks.count - 1)
                checksSince = 0
            case .other:
                self = CheckWait()
            case .saysNothing:
                break
            }
        }
    }
}
