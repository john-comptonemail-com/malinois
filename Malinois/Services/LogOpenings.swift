//
//  LogOpenings.swift
//  Malinois
//
//  When the Event Log was last opened, and whether entries nobody had read dropped out of it since: what the log's header
//  says (BACKLOG 290; ADR 0124). Only the PIN, or the unlock the owner turned on, opens the log, so an opening its owner does
//  not recognize can be somebody else's. Kept beside the seen mark, with its protection; Malinois puts it into no record, no
//  share and not into iCloud. The rule for every failure: a time that could not be kept is "Unknown", never an older one.
//

import Foundation

/// The openings of one store's log. The store tells it of each (`EventStore.markAllSeen`) and of what the count limit takes.
@MainActor
final class LogOpenings: ObservableObject {

    /// What is known of the opening before this one.
    enum LastOpening: Equatable {
        /// None since the log has a header.
        case never
        case at(Date)
        /// There was one, and its time could not be kept or read, or the clock was changed around it.
        case notKnown
    }

    /// One visit of the Event Log, as it began.
    struct Visit: Equatable {
        let last: LastOpening
        /// The records nobody had seen as it began, and those that came while it was open once it has closed.
        var unseen: Set<UUID>
        /// Entries of this phone's own that nobody had read dropped out since the last visit that said so.
        let unreadDropped: Bool
    }

    /// A moment by the clock its owner sees, by iOS's record of its last start, and by the clock nobody can set.
    struct Moment {
        let wall: Date
        let boot: BootStamp?
        let steady: ContinuousClock.Instant

        #if DEBUG
        /// A test's clocks, for a store that asks as it starts.
        @MainActor static var nowForTesting: (() -> Moment)?
        #endif

        @MainActor static func now() -> Moment {
            #if DEBUG
            if let nowForTesting { return nowForTesting() }
            #endif
            let wall = Date()
            return Moment(wall: wall, boot: BootStamp.current(now: wall), steady: .now)
        }
    }

    /// An opening as it is kept. `number` counts the openings: one lower than the count in the defaults is not the last.
    private struct Kept: Codable {
        let number: Int
        let at: Date
        let bootTime: TimeInterval?
        /// The clocks contradicted the opening before, or that one was in doubt and the iPhone has not been restarted since: later openings under the
        /// same false clock agree with each other, and after a restart nothing else would show that `at` can be wrong.
        let inDoubt: Bool
        /// Malinois has started since on an iPhone that had been running for less long than at the opening: it was restarted in between.
        var restarted = false

        var boot: BootStamp? { bootTime.map { BootStamp(bootTime: $0, takenAt: at.timeIntervalSince1970) } }
    }

    nonisolated static let fileName = "log-opened.json"
    /// An empty file that is there from when an entry nobody had read dropped out until a visit has said so.
    nonisolated static let droppedFileName = "log-unread-dropped"
    /// How many times the log was opened: a number alone, in the defaults, so that it does not fail together with the file.
    nonisolated static let countKey = "com.malinois.recovery.eventLogOpenings"

    @Published private(set) var visit: Visit?

    private let folder: () -> URL
    private let options: Data.WritingOptions
    /// The clocks; a test's own in a test.
    var clock: @MainActor () -> Moment = Moment.now
    /// The last opening of this run: right whatever became of the file, and of the clock.
    private var opened: Moment?
    private var dropped = false
    private var droppedIsKept = false
    /// What an earlier run left: looked up once, since Home asks at each of its changes.
    private lazy var droppedBefore = ProtectedFile.look(at: droppedFile) != .nothing

    init(folder: @escaping () -> URL, options: Data.WritingOptions) {
        self.folder = folder
        self.options = options
    }

    private var file: URL { folder().appendingPathComponent(Self.fileName) }
    private var droppedFile: URL { folder().appendingPathComponent(Self.droppedFileName) }

    // MARK: - An opening

    /// The Event Log opens, `unseen` being what nobody had seen until now. Its time is kept at once, before anything is shown, and also
    /// where the log itself cannot be read or written: somebody was in it all the same.
    func begin(unseen: Set<UUID>) {
        let now = clock()
        let kept = ProtectedFile.find(file)
        visit = Visit(last: last(kept, asOf: now), unseen: unseen,
                      unreadDropped: dropped || ProtectedFile.look(at: droppedFile) == .plainFile)
        opened = now
        keep(now, after: kept)
    }

    /// The Event Log closes: what came while it was open belongs to this visit.
    func end(unseen: Set<UUID>) { visit?.unseen.formUnion(unseen) }

    private func last(_ kept: ProtectedFile.Found, asOf now: Moment) -> LastOpening {
        if let opened {
            let elapsed = (now.steady - opened.steady).components
            return .at(now.wall.addingTimeInterval(-Double(elapsed.seconds) - Double(elapsed.attoseconds) / 1e18))
        }
        let count = UserDefaults.standard.integer(forKey: Self.countKey)
        if kept == .nothing, count == 0 { return .never }
        guard let kept = Self.decoded(kept), kept.number >= count, !kept.inDoubt else { return .notKnown }
        return Self.opening(kept, asOf: now)
    }

    private static func opening(_ kept: Kept, asOf now: Moment) -> LastOpening {
        opening(at: kept.at, boot: kept.boot, restarted: kept.restarted, asOf: now)
    }

    /// Whether an opening now is in doubt, by the one before it. A doubt stays until a restart since then: from there on the clock can be right.
    private static func isInDoubt(after before: Kept, asOf now: Moment) -> Bool {
        if before.inDoubt {
            let restarted = before.boot.flatMap { boot in now.boot.map { hasRestarted(since: boot, now: $0) } } ?? false
            return !(before.restarted || restarted)
        }
        return between(at: before.at, boot: before.boot, restarted: before.restarted, asOf: now) == .contradict
    }

    private static func decoded(_ found: ProtectedFile.Found) -> Kept? {
        guard case .bytes(let data) = found else { return nil }
        return try? StoredJSON.decode(Kept.self, from: data)
    }

    /// What the iPhone's clocks say of the time between an opening kept by an earlier run of Malinois and now.
    enum Between: Equatable {
        /// The iPhone has run since for as long as the clock says.
        case agree
        /// It was restarted since, and the opening was before that.
        case restarted
        /// It may have been restarted, or the clock was changed.
        case unclear
        /// The clock was changed: a time to come, or the iPhone was running at the opening already and for another time than the clock says.
        case contradict
    }

    /// Pure (unit-tested). That the opening lies before the iPhone's last start is no proof of a restart: that start moves with the clock.
    static func between(at: Date, boot: BootStamp?, restarted: Bool, asOf now: Moment) -> Between {
        let elapsed = now.wall.timeIntervalSince(at)
        guard elapsed >= -ClockWatch.threshold else { return .contradict }
        guard let boot, let nowBoot = now.boot else { return .agree }
        if abs(nowBoot.uptime - boot.uptime - elapsed) <= ClockWatch.threshold { return .agree }
        guard at.timeIntervalSince1970 <= nowBoot.bootTime else { return .contradict }
        return restarted || hasRestarted(since: boot, now: nowBoot) ? .restarted : .unclear
    }

    /// How long the iPhone has been running can only shrink by a restart, whatever is done to the clock (`BootStamp`).
    private static func hasRestarted(since boot: BootStamp, now: BootStamp) -> Bool { boot.uptime - now.uptime > BootStamp.driftTolerance }

    /// Pure (unit-tested): an opening kept as `at` as the header says it.
    static func opening(at: Date, boot: BootStamp?, restarted: Bool = false, asOf now: Moment) -> LastOpening {
        [.agree, .restarted].contains(between(at: at, boot: boot, restarted: restarted, asOf: now)) ? .at(at) : .notKnown
    }

    /// Malinois starts: where the iPhone was restarted since the last opening, that is noted, since once it has run for as long as then nothing shows it
    /// any more. Not where the file cannot be read yet.
    func noteAStart() {
        guard let boot = clock().boot, var kept = Self.decoded(ProtectedFile.find(file)), !kept.restarted, let before = kept.boot,
              Self.hasRestarted(since: before, now: boot) else { return }
        kept.restarted = true
        try? JSONEncoder().encode(kept).write(to: file, options: options)
    }

    /// Keeps this opening. The count goes up first, by itself, so an opening whose time is lost shows as one; and a file that cannot be
    /// written goes, since an older time would stand for this one.
    private func keep(_ now: Moment, after kept: ProtectedFile.Found) {
        let before = Self.decoded(kept)
        let number = max(UserDefaults.standard.integer(forKey: Self.countKey), before?.number ?? 0) + 1
        UserDefaults.standard.set(number, forKey: Self.countKey)
        do {
            let opening = Kept(number: number, at: now.wall, bootTime: now.boot?.bootTime,
                               inDoubt: before.map { Self.isInDoubt(after: $0, asOf: now) } ?? false)
            try JSONEncoder().encode(opening).write(to: file, options: options)
        } catch {
            Log.store.error("The time of the Event Log's opening could not be kept: \(Log.ref(error), privacy: .public)")
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - Entries that dropped out unread

    /// The count limit took an entry of this phone's own that nobody had seen. Kept across a restart; where it cannot be, the next one tries
    /// again.
    func anUnreadEntryDroppedOut() {
        dropped = true
        if !droppedIsKept { droppedIsKept = (try? Data().write(to: droppedFile, options: options)) != nil }
    }

    /// Whether an entry of this phone's own that nobody had read is gone from the log, and no visit has said so yet: Home then calls no
    /// night a quiet one (ADR 0125).
    var anUnreadEntryIsGone: Bool { dropped || droppedBefore }

    /// The header has said so: from here on only what drops out from now counts. Not at the opening, which a stop can cut short.
    func theDropWasShown() {
        guard visit?.unreadDropped == true else { return }
        dropped = false
        droppedIsKept = false
        droppedBefore = false
        try? FileManager.default.removeItem(at: droppedFile)
    }
}
