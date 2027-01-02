//
//  LogOpenings.swift
//  Malinois
//
//  When the Event Log was last opened, and whether entries nobody had read dropped out of it since: what the log's header
//  says (ADR 0124). Only the PIN, or the unlock the owner turned on, opens the log, so an opening its owner does
//  not recognize can be somebody else's. Kept beside the seen mark, with its protection; Malinois puts it into no record, no
//  share and not into iCloud. The rule for every failure: a time that could not be kept is "Unknown", never an older one.
//

import Combine
import UIKit

/// The openings of one store's log. The store tells it of each (`EventStore.markAllSeen`) and of what the count limit takes.
@MainActor
final class LogOpenings: ObservableObject {

    /// What is known of the opening before this one.
    enum LastOpening: Equatable {
        /// None since the log has a header.
        case never
        /// Its time, and for how long the log was open; nil where that is not known, as after a forced restart with the log open.
        case at(Date, openFor: TimeInterval? = nil)
        /// There was one, and its time could not be kept or read, or the clock was changed around it.
        case notKnown
    }

    /// One visit of the Event Log, as it began.
    struct Visit: Equatable {
        let last: LastOpening
        /// The records nobody had seen as it began, and those that came while it was open and were seen in it.
        var unseen: Set<UUID>
        /// Entries of this phone's own that nobody had read dropped out since the last visit that said so.
        let unreadDropped: Bool
        /// The same of other devices' entries.
        var unreadCopiesDropped = false
        /// A part of the log could not be read as it opened: of the journal, the log itself, or one that was set aside. So "Nothing" isn't known.
        var partIsMissing = false
        /// Of the journal: the log says so for this visit, since the opening has taken Home's line away.
        var journalIsDamaged = false
        /// A read of iCloud brought another device's entry that nobody has seen, and a full log could not keep it.
        var copiesDidNotStay = false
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
        /// For how long the log was open. None in a file of 1.17, or while it is open in front.
        var openFor: TimeInterval?

        var boot: BootStamp? { bootTime.map { BootStamp(bootTime: $0, takenAt: at.timeIntervalSince1970) } }
    }

    nonisolated static let fileName = "log-opened.json"
    /// An empty file that is there from when an entry nobody had read dropped out until a visit has said so: for this phone's own, and for other devices'.
    nonisolated static let droppedFileName = "log-unread-dropped"
    nonisolated static let droppedCopiesFileName = "log-unread-copies-dropped"
    /// How many times the log was opened: a number alone, in the defaults, so that it does not fail together with the file.
    nonisolated static let countKey = "com.malinois.recovery.eventLogOpenings"

    @Published private(set) var visit: Visit?

    private let folder: () -> URL
    private let options: Data.WritingOptions
    /// The clocks; a test's own in a test.
    var clock: @MainActor () -> Moment = Moment.now
    /// The last opening of this run: right whatever became of the file, and of the clock.
    private var opened: Moment?
    /// The last one of an earlier run, as this one's start found it, where its time is known: Home asks at each of its changes.
    private var openedBefore: Date?
    private let own: UnreadDrop
    private let copies: UnreadDrop
    /// For how long this run's last opening lasted, as in the file.
    private var openFor: TimeInterval?
    private var isOpen = false
    private var notices: Set<AnyCancellable> = []

    init(folder: @escaping () -> URL, options: Data.WritingOptions) {
        self.folder = folder
        self.options = options
        own = UnreadDrop(file: { folder().appendingPathComponent(Self.droppedFileName) }, options: options)
        copies = UnreadDrop(file: { folder().appendingPathComponent(Self.droppedCopiesFileName) }, options: options)
        // Whoever closes Malinois in the app switcher leaves the front first: from there no later moment is sure to come. Back in front, the visit goes on.
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.keepTheLength(whileInFront: false) } }.store(in: &notices)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.keepTheLength(whileInFront: true) } }.store(in: &notices)
    }

    private var file: URL { folder().appendingPathComponent(Self.fileName) }

    // MARK: - An opening

    /// The Event Log opens, `unseen` being what nobody had seen until now. Its time is kept at once, before anything is shown, and also
    /// where the log itself cannot be read or written: somebody was in it all the same.
    func begin(unseen: Set<UUID>, partIsMissing: Bool = false, journalIsDamaged: Bool = false) {
        let now = clock()
        let kept = ProtectedFile.find(file)
        visit = Visit(last: last(kept, asOf: now), unseen: unseen, unreadDropped: own.asAVisitBegins(), unreadCopiesDropped: copies.asAVisitBegins(),
                      partIsMissing: partIsMissing, journalIsDamaged: journalIsDamaged)
        (opened, openFor, isOpen) = (now, nil, true)
        keep(now, after: kept)
    }

    /// What came while the log is open, and was seen, belongs to this visit.
    func sawInThisVisit(_ came: Set<UUID>) { visit?.unseen.formUnion(came) }

    /// A read of iCloud brought an entry of another device's that nobody has seen, and the log had no place for it.
    func aCopyDidNotStay() { visit?.copiesDidNotStay = true }

    /// The Event Log closes: for how long it was open is kept.
    func end() {
        keepTheLength(whileInFront: false)
        isOpen = false
    }

    /// The length is the time from the opening by the clock that nobody can set. While Malinois is in front with the log open there is none, or a restart would
    /// leave one that is too short. The opening's own time stays as it was kept, and a write that fails changes nothing: this is no opening, so nothing is
    /// counted and no file goes (`keep`).
    private func keepTheLength(whileInFront: Bool) {
        guard isOpen, let opened else { return }
        openFor = whileInFront ? nil : (clock().steady - opened.steady) / .seconds(1)
        guard var kept = Self.decoded(ProtectedFile.find(file)), kept.number == UserDefaults.standard.integer(forKey: Self.countKey),
              kept.openFor != openFor else { return }
        kept.openFor = openFor
        try? JSONEncoder().encode(kept).write(to: file, options: options)
    }

    private func last(_ kept: ProtectedFile.Found, asOf now: Moment) -> LastOpening {
        if let opened {
            let elapsed = (now.steady - opened.steady).components
            return .at(now.wall.addingTimeInterval(-Double(elapsed.seconds) - Double(elapsed.attoseconds) / 1e18), openFor: openFor)
        }
        let count = UserDefaults.standard.integer(forKey: Self.countKey)
        if kept == .nothing, count == 0 { return .never }
        guard let kept = Self.decoded(kept), kept.number >= count, !kept.inDoubt else { return .notKnown }
        return Self.opening(kept, asOf: now)
    }

    private static func opening(_ kept: Kept, asOf now: Moment) -> LastOpening {
        opening(at: kept.at, openFor: kept.openFor, boot: kept.boot, restarted: kept.restarted, asOf: now)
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
    static func opening(at: Date, openFor: TimeInterval? = nil, boot: BootStamp?, restarted: Bool = false, asOf now: Moment) -> LastOpening {
        [.agree, .restarted].contains(between(at: at, boot: boot, restarted: restarted, asOf: now)) ? .at(at, openFor: openFor) : .notKnown
    }

    /// Malinois starts: where the iPhone was restarted since the last opening, that is noted, since once it has run for as long as then nothing shows it
    /// any more. Not where the file cannot be read yet.
    func noteAStart() {
        let last = Self.decoded(ProtectedFile.find(file))
        if let last, last.number >= UserDefaults.standard.integer(forKey: Self.countKey), !last.inDoubt,
           case .at(let time, _) = Self.opening(last, asOf: clock()) { openedBefore = time }
        guard let boot = clock().boot, var kept = last, !kept.restarted, let before = kept.boot,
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

    /// Whether the log may have been opened since `time`. Where there was an opening whose time is not known, it may.
    func mayHaveBeenOpened(since time: Date) -> Bool {
        if let last = opened?.wall ?? openedBefore { return time <= last }
        return UserDefaults.standard.integer(forKey: Self.countKey) > 0
    }

    // MARK: - Entries that dropped out unread

    /// The count limit took an entry of this phone's own that nobody had seen. Kept across a restart; where it cannot be, the next one tries
    /// again.
    func anUnreadEntryDroppedOut() { own.note() }

    /// The same of an entry of another device's.
    func anUnreadCopyDroppedOut() { copies.note() }

    /// Whether an entry of this phone's own that nobody had read is gone from the log, and no visit has said so yet: Home then calls no
    /// night a quiet one (ADR 0125). Another device's says nothing of this phone's night.
    var anUnreadEntryIsGone: Bool { own.isOwed }

    /// The header has said so. Not at the opening, which a stop can cut short.
    func theDropWasShown() {
        if visit?.unreadDropped == true { own.wasShown() }
        if visit?.unreadCopiesDropped == true { copies.wasShown() }
    }

    /// Nobody read this visit: what its header said is owed again.
    func nobodyReadThisVisit() {
        if visit?.unreadDropped == true { own.note() }
        if visit?.unreadCopiesDropped == true { copies.note() }
    }
}

/// That entries dropped out of the log which nobody had read, from then until a visit has said so, across a restart by an empty file.
@MainActor
private final class UnreadDrop {
    private let file: () -> URL
    private let options: Data.WritingOptions
    private var inThisRun = false
    private var isKept = false
    /// What an earlier run left: looked up once, since Home asks at each of its changes.
    private lazy var before = ProtectedFile.look(at: file()) != .nothing
    /// One more since the visit began, which its header doesn't speak of: it is the next visit's to tell.
    private var sinceTheVisitBegan = false

    init(file: @escaping () -> URL, options: Data.WritingOptions) {
        (self.file, self.options) = (file, options)
    }

    var isOwed: Bool { inThisRun || before }

    func note() {
        (inThisRun, sinceTheVisitBegan) = (true, true)
        if !isKept { isKept = (try? Data().write(to: file(), options: options)) != nil }
    }

    /// Whether this visit is to say it.
    func asAVisitBegins() -> Bool {
        sinceTheVisitBegan = false
        return inThisRun || ProtectedFile.look(at: file()) == .plainFile
    }

    func wasShown() {
        guard !sinceTheVisitBegan else { return }
        (inThisRun, isKept, before) = (false, false, false)
        try? FileManager.default.removeItem(at: file())
    }
}
