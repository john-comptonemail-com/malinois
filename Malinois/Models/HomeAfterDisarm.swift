//
//  HomeAfterDisarm.swift
//  Malinois
//
//  What Home says under DISARMED of the time before, read from the event log (ADR 0125), until the Event Log has been
//  opened with the PIN: whether anything was recorded, since when, and when nothing was monitored. Anybody can read Home, so no line
//  names a tripwire, a photo or a wrong PIN. A line that sounds calm stands only where the log shows that nothing speaks against it;
//  where that cannot be told, the log is to be read. ARM, Cancel, a lock and a close need no PIN: none of them takes a line away
//  or moves its time.
//
//  Every kind of entry has its place in the one list of kinds (`StatusKind`). One that is not in it is not quiet.
//

import Foundation

struct HomeAfterDisarm: Equatable {

    enum Line: Hashable, Sendable {
        /// The last armed session had no event but what came with its disarm, the first so many seconds before it.
        case noEventsUntil(seconds: Int)
        /// It had none at all.
        case noEvents
        /// The first event that nobody has read and that did not come with the last disarm, of whichever armed session; and the last of them, where it came later
        /// than one handling lasts.
        case firstEvent(Date, last: Date? = nil)
        /// The same where the log lacks something, or new entries were never saved: the first and the last that the log has, and nobody can say that they were
        /// the first and the last.
        case event(Date, last: Date? = nil)
        /// Malinois was off the screen while armed, or a tripwire was out.
        case interrupted
        /// A cancelled countdown, the first that nobody has read; `armedSince`: the phone has been armed since.
        case cancelled(Date, armedSince: Bool)
        /// An arm that stopped by itself before its countdown, told as a cancelled countdown is; one line for the first of the two.
        case armingStopped(Date, armedSince: Bool)
        /// Malinois left the screen before it was armed, and the phone stayed disarmed.
        case leftBeforeArming(Date)
        case readTheLog
    }

    /// Where an entry stands.
    enum Place: Equatable, Sendable, CaseIterable {
        /// Beside it "No events recorded…" stays true and useful.
        case quiet
        /// Written while disarmed, behind the PIN or at a start: it says nothing of an armed session.
        case neverAsked
        /// Nothing was monitored for a time, or a tripwire was out.
        case interrupted
        case cancelled
        /// The arm stopped by itself before its countdown: nobody touched the screen.
        case armingStopped
        case leftBeforeArming
        /// The end of an arm that stayed disarmed: said by the departure right before it, where there is one.
        case endedBeforeArming
        /// Home has a notice of its own for it, until the next arm.
        case homesOwnNotice
        /// New entries were never saved: the log is to be read, and the last armed session in it may not be the last one.
        case entriesMissing
        case readTheLog
    }

    /// What the store can say of its log.
    enum LogState: Equatable, Sendable {
        case whole
        /// Entries that nobody had read are gone from it, or the last ones before a stop may never have reached it.
        case lacksSome
        /// It could not be read, or not yet.
        case notRead
    }

    /// The events of a disarm: from up to this long before it. They cover a pick-up, the hold and the PIN, and none is the disarm's own with one among them
    /// that is no part of any (`isNoPartOfADisarm`).
    static let ownDisarm: TimeInterval = 30

    /// One handling of the phone can leave several events: what comes up to this long after the first has no time of its own on Home.
    static let oneHandling: TimeInterval = 60

    /// A wrong PIN on the armed screen, which somebody else may have typed, a signal loss, and a noise that persists, which was there before a hand on the
    /// phone could join it. Not a flood: one's own handling can be one.
    private static func isNoPartOfADisarm(_ event: Event) -> Bool { (event.wrongPINCount ?? 0) > 0 || event.isSignalLoss || event.beganAsANoise }

    /// The last armed session as the log has it, for Home's first line where Malinois has been closed since; nil once the log was opened.
    private(set) var lastArmed: DateInterval?
    private(set) var lines: [Line] = []
    /// How often the phone was disarmed since the Event Log was last opened, from twice on, where Home says so: before the line on the first event, and before the
    /// one that asks for the log where that is its only reason. Whoever disarmed once knows then that somebody else has the PIN. Nil beside an interruption,
    /// which is a reason of its own, and where the log may lack a disarm, so that no number is certain.
    private(set) var disarms: Int?

    /// - Parameters:
    ///   - log: the event log, the newest first.
    ///   - seen: the records somebody with the PIN has seen; nil while that is not known.
    ///   - reArmNotice: Home's own notice on a re-arm that was left out is up.
    ///   - openedSince: whether the Event Log may have been opened since a time.
    init(log: [Event], seen: Set<UUID>?, state: LogState, reArmNotice: Bool, openedSince: (Date) -> Bool = { _ in false }) {
        guard let seen else { return }
        let own = log.filter { !$0.isMirrored }   // another device's entries, and what came back from iCloud, tell of another night
        let unread = own.filter { !seen.contains($0.id) }
        guard !unread.isEmpty else {
            if state == .lacksSome { lines = [.readTheLog] }   // as after a set-aside, with nothing recorded since
            return
        }
        let night = Night(own, seen: seen)
        lastArmed = night?.interval

        // An event is the disarm's own only for the last disarm, while nobody has read it.
        let events = unread.filter { Self.place(of: $0) == nil }
        let others = events.filter { night?.cameWithTheDisarm($0) != true }.map(\.startDate), first = others.min()
        // The first can be the owner's own hand, just after the arm or at an earlier disarm: the last says whether anything came after it.
        // Anybody can move the last by touching the phone again, never the first.
        let last = others.filter { $0.timeIntervalSince(first ?? $0) > Self.oneHandling }.max()
        let interrupted = unread.contains { Self.place(of: $0) == .interrupted }
        let attempts = Attempts(own, seen: seen)

        // What the log lost, or what was never saved, may have been earlier than the first that it has.
        let someAreMissing = state != .whole || unread.contains { Self.place(of: $0) == .entriesMissing }
        if let first { lines.append(someAreMissing ? .event(first, last: last) : .firstEvent(first, last: last)) }
        if interrupted { lines.append(.interrupted) }
        if let line = attempts.stoppedLine { lines.append(line) }
        if let left = attempts.left { lines.append(.leftBeforeArming(left.startDate)) }

        let unsaid = unread.contains { entry in
            switch Self.place(of: entry) {
            case nil, .quiet, .neverAsked, .interrupted: false
            case .cancelled, .armingStopped, .leftBeforeArming, .endedBeforeArming: !attempts.said.contains(entry.id)
            case .homesOwnNotice: !reArmNotice
            case .readTheLog, .entriesMissing: true
            }
        }
        // Somebody disarmed and armed again. Their own disarm leaves an event, and so the line above, but with VoiceOver on it may not.
        let disarmed = unread.filter { $0.stateChange == "disarmed" }, times = disarmed.count, severalDisarms = times > 1
        let anotherReason = unsaid || state == .lacksSome || Self.hasASessionWithNoEnd(own, seen: seen)
        // Not beside a sentence that asks for it already.
        let asks = first != nil || interrupted || attempts.stoppedBeforeArming
        if anotherReason || severalDisarms, !asks { lines.append(.readTheLog) }
        let theNumberBelongs = first != nil ? !interrupted : !asks && !anotherReason
        // One from before the log was last opened was read, whatever the list of what was read says: so that list was lost, and no number is certain.
        if severalDisarms, theNumberBelongs, state == .whole, !someAreMissing, !disarmed.contains(where: { openedSince($0.startDate) }) { disarms = times }

        // Home's own notice on a re-arm says enough, but nothing calm stands under it.
        let speaksAgainst = unread.contains { entry in
            switch Self.place(of: entry) {
            case nil, .quiet, .neverAsked: false
            default: true
            }
        }
        if lines.isEmpty, state == .whole, !speaksAgainst, let night { lines = [night.calmLine] }
    }

    /// An armed session that nobody has read of, with no disarm in the log before the next one or the end: nobody can say how it ended. Where it was a
    /// stop, that has its own line.
    private static func hasASessionWithNoEnd(_ own: [Event], seen: Set<UUID>) -> Bool {
        var disarmed = false
        for entry in own {   // the newest first
            if entry.stateChange == "disarmed" { disarmed = true }
            guard entry.stateChange == "armed" else { continue }
            if !disarmed, !seen.contains(entry.id) { return true }
            disarmed = false
        }
        return false
    }

    /// From an arm to its disarm, for Home's first line. None where the disarm is dated before the arm, as with the clock set back meanwhile, or where the
    /// dates of a damaged log give a length that no clock shows.
    static func interval(from armed: Date, to disarmed: Date) -> DateInterval? {
        guard (0...century).contains(disarmed.timeIntervalSince(armed)) else { return nil }
        return DateInterval(start: armed, end: disarmed)   // it stops the app at an end before its start
    }
    private static let century: TimeInterval = 100 * 365 * 86_400
}

// MARK: - The last armed session, and the arms that came to nothing

private extension HomeAfterDisarm {
    /// The armed session that the last disarm ended, while nobody has read that.
    struct Night {
        private let disarmed: Event
        private let armed: Event?
        /// Every entry and event since its "armed", read or not. One written a step after what it records can stand above the "disarmed", and before 1.14
        /// it names no armed session.
        private let entries: [Event]
        private let isTheLast: Bool
        /// Something else is among the events of the disarm's last seconds, so that none of them counts as its own: Home then names the first of all.
        private var hadSomethingElse = false

        init?(_ own: [Event], seen: Set<UUID>) {
            guard let end = own.firstIndex(where: { $0.stateChange == "disarmed" }), !seen.contains(own[end].id) else { return nil }
            disarmed = own[end]
            let start = own[end...].firstIndex { $0.stateChange == "armed" }
            // An entry names the armed session by the ID of its "armed" (ADR 0095); before 1.14 it named none.
            if let start, disarmed.armedSession == nil || disarmed.armedSession == own[start].id.uuidString {
                armed = own[start]
                entries = Array(own[...start])
            } else {
                armed = nil
                entries = []
            }
            // Nor is it known to be the last where new entries were never saved since: they may be a later one's.
            isTheLast = !own[..<end].contains { $0.stateChange == "armed" || HomeAfterDisarm.place(of: $0) == .entriesMissing }
            hadSomethingElse = own.contains { HomeAfterDisarm.isNoPartOfADisarm($0) && cameWithTheDisarm($0) }
        }

        /// None where a later armed session had another end, or may be missing.
        var interval: DateInterval? {
            guard isTheLast, let armed else { return nil }
            return HomeAfterDisarm.interval(from: armed.startDate, to: disarmed.startDate)
        }

        /// One dated after it did not: the clock was changed, or it is a later armed session's.
        func cameWithTheDisarm(_ event: Event) -> Bool {
            if hadSomethingElse { return false }
            if let its = event.armedSession, let session = disarmed.armedSession, its != session { return false }
            return (0...HomeAfterDisarm.ownDisarm).contains(disarmed.startDate.timeIntervalSince(event.startDate))
        }

        /// The armed session's events, where every one came with the disarm; nil where one did not, or where the session's start is not in
        /// the log, so that nobody can say.
        var eventsWithTheDisarm: [Event]? {
            guard armed != nil else { return nil }
            let events = entries.filter { HomeAfterDisarm.place(of: $0) == nil }
            return events.allSatisfy(cameWithTheDisarm) ? events : nil
        }

        /// Where no entry speaks against it. The number is rounded up, so that it is never less than it was, and one at least.
        var calmLine: Line {
            guard let events = eventsWithTheDisarm else { return .readTheLog }
            guard let first = events.map(\.startDate).min() else { return .noEvents }
            return .noEventsUntil(seconds: max(1, Int(disarmed.startDate.timeIntervalSince(first).rounded(.up))))
        }
    }

    /// The arms that came to nothing. Anybody can start one and end it, so of each kind the first that nobody has read is told, not the last,
    /// until the phone has been armed again.
    struct Attempts {
        /// A cancelled countdown, or an arm that stopped by itself before one: of the two together the first.
        private(set) var stopped: Event?
        private(set) var stoppedBeforeArming = false
        private(set) var left: Event?
        /// The entries that these two lines tell of.
        private(set) var said: Set<UUID> = []

        var stoppedLine: Line? {
            guard let stopped else { return nil }
            return HomeAfterDisarm.place(of: stopped) == .armingStopped ? .armingStopped(stopped.startDate, armedSince: stoppedBeforeArming)
                : .cancelled(stopped.startDate, armedSince: stoppedBeforeArming)
        }

        init(_ own: [Event], seen: Set<UUID>) {
            // The last "armed", or "disarmed" where that one's "armed" is no longer in the log: either shows that the phone was monitored. Where new
            // entries were never saved, nobody can say that it was not: what came to nothing before then no longer says so either.
            let last = own.firstIndex { $0.stateChange == "armed" || $0.stateChange == "disarmed" } ?? own.endIndex
            let monitored = own[..<last].firstIndex { HomeAfterDisarm.place(of: $0) == .entriesMissing } ?? last
            func attempts(_ entries: ArraySlice<Event>) -> [(place: Place, entry: Event)] {   // the oldest first
                entries.reversed().compactMap { entry in
                    guard let its = HomeAfterDisarm.place(of: entry),
                          [.cancelled, .armingStopped, .leftBeforeArming, .endedBeforeArming, .homesOwnNotice].contains(its) else { return nil }
                    return (its, entry)
                }
            }
            func firstStopped(_ entries: ArraySlice<Event>) -> Event? {
                attempts(entries).first { [.cancelled, .armingStopped].contains($0.place) && !seen.contains($0.entry.id) }?.entry
            }
            let since = attempts(own[..<monitored])
            stopped = firstStopped(own[..<monitored])
            if stopped == nil {
                stopped = firstStopped(own[monitored...])
                stoppedBeforeArming = stopped != nil
            }
            // After a stop, with no disarm, the automatic re-arm comes first. It goes on by itself, so its departure is not told here; it is the only one
            // with nothing after it for long, while the next start waits to re-arm. Once it was stopped with the PIN or left out, the next arm
            // is the owner's. What ended an arm is found by its place in the log, not by its time, which a clock set back changes.
            let isAReArms = last != own.endIndex && own[last].stateChange == "armed"
            let reArmsEnd = isAReArms ? since.firstIndex { $0.place != .leftBeforeArming } ?? since.endIndex : 0
            // A departure whose arm went on, to its end or to a cancel, did not stay disarmed.
            for (index, attempt) in since.enumerated() where attempt.place == .leftBeforeArming && !seen.contains(attempt.entry.id) {
                let next = since[(index + 1)...].first
                guard next?.place == .endedBeforeArming || (next == nil && index >= reArmsEnd) else { continue }
                left = attempt.entry
                said = Set([attempt.entry.id, next?.entry.id].compactMap { $0 })
                break
            }
            if let stopped { said.insert(stopped.id) }
        }
    }
}

// MARK: - An entry's place

extension HomeAfterDisarm {
    /// An entry's place; nil for an event: a trip, a wrong PIN on the armed screen, a signal loss, a long handling.
    static func place(of entry: Event) -> Place? {
        guard let kind = entry.stateChange else {
            guard entry.interrupted == true else { return nil }
            return entry.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue ? .leftBeforeArming : .interrupted
        }
        // Motion got too few readings, or a gentle lift could go unnoticed that night; or Sound got none at all. Vision without a camera, and Motion or Sound that
        // iOS doesn't allow, only where Malinois armed the phone again by itself: at the owner's own arm the arming list said so, and a line that comes every
        // morning is soon not read any more.
        let nobodySaidIt = entry.armedByItself == true
        if entry.motionBarRaised || (entry.motionWasUnread && (entry.motionWasNotAllowed != true || nobodySaidIt))
            || (entry.soundWasUnread && (entry.soundWasNotAllowed != true || nobodySaidIt)) || (entry.visionWasWithoutACamera && nobodySaidIt) {
            return .readTheLog
        }
        // Somebody turned it down, or nobody can say, or nobody was told. One that was low from the start, as the arming list had said, stays quiet.
        if entry.volumeWentDown || (kind == StatusKind.Fixed.volumeLow.rawValue && !entry.isMirrored && entry.volumeWentBelowHalf != nil) { return .readTheLog }
        let listed = place(ofKind: kind) ?? .readTheLog
        if listed == .neverAsked, let session = entry.armedSession, session != Event.noArmedSession { return .readTheLog }
        return listed
    }

    /// The place that the one list gives a kind (`StatusKind`). Nil for one that is not in it, such as a later version's from iCloud: Home asks
    /// for the log to be read. A test build stops where this version would write one (`MonitoringEngine.checkThatItReadsBack`).
    static func place(ofKind kind: String) -> Place? { StatusKind(kind)?.line.home }
}

// MARK: - The words

extension HomeAfterDisarm {
    /// One of the lines as Home says it, in one notice with the number of disarms, where that is said.
    @MainActor func words(of line: Line, asOf now: Date, calendar: Calendar = .current) -> String {
        let words = line.words(asOf: now, calendar: calendar)
        guard let disarms else { return words }
        return switch line {
        case .firstEvent, .readTheLog: "Disarmed \(disarms == 2 ? "twice" : "\(disarms) times") since the Event Log was last opened. " + words
        default: words
        }
    }
}

extension HomeAfterDisarm.Line {
    /// A time has its day when that isn't today.
    @MainActor func words(asOf now: Date, calendar: Calendar = .current) -> String {
        func at(_ time: Date) -> String { time.clockWithItsDay(asOf: now, calendar: calendar) }
        func at(_ time: Date, last: Date?) -> String { at(time) + (last.map { ", last at " + at($0) } ?? "") + ". " }
        return switch self {
        case .noEventsUntil(let seconds): "No events recorded until \(seconds) second\(seconds == 1 ? "" : "s") before the disarm."
        case .noEvents: "No events recorded while armed."
        case .firstEvent(let time, let last): "First event at " + at(time, last: last) + Self.read
        case .event(let time, last: nil): "Event at \(at(time)). " + Self.read
        case .event(let time, let last?): "Events at \(at(time)) and \(at(last)). " + Self.read
        case .interrupted: "Monitoring was interrupted while armed. " + Self.read
        case .cancelled(let time, armedSince: false): "Countdown cancelled at \(at(time)). Nothing has been monitored since."
        case .cancelled(let time, armedSince: true): "Countdown cancelled at \(at(time)). " + Self.read
        case .armingStopped(let time, armedSince: false): "Arming stopped at \(at(time)). Nothing has been monitored since."
        case .armingStopped(let time, armedSince: true): "Arming stopped at \(at(time)). " + Self.read
        case .leftBeforeArming(let time): ArmingView.notMonitoredLine(since: time, now: now, calendar: calendar)
        case .readTheLog: Self.read
        }
    }

    private static let read = "Read every entry in the Event Log."

    /// A line of its own under the words, in the same notice.
    var advice: String? { advice(onIOS: EndingGuidedAccess.thisIOS) }
    func advice(onIOS major: Int) -> String? {
        guard case .leftBeforeArming = self else { return nil }
        return "To prevent this, arm under Guided Access with Side Button off in its \(EndingGuidedAccess.settingsButton(onIOS: major))."
    }

    /// Orange: something was not monitored.
    var warns: Bool {
        switch self {
        case .interrupted, .cancelled, .armingStopped, .leftBeforeArming: true
        case .noEventsUntil, .noEvents, .firstEvent, .event, .readTheLog: false
        }
    }

    var icon: String {
        switch self {
        case .noEventsUntil, .noEvents, .firstEvent, .event, .readTheLog: "list.bullet.rectangle"
        case .interrupted: "exclamationmark.triangle"
        case .cancelled, .armingStopped: "xmark.shield"
        case .leftBeforeArming: "eye.slash"
        }
    }
}
