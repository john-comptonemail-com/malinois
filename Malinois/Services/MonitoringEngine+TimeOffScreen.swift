//
//  MonitoringEngine+TimeOffScreen.swift
//  Malinois
//
//  How often and how long Malinois was off the screen in a whole armed session (ADR 0134). The first five times have an entry each, with its
//  length, and the sixth says that later ones have none. So one more entry gives the number and the length of all of them: at the disarm, or
//  at the next start where Malinois was closed or the iPhone restarted first. What the next start would need is saved from the sixth time on,
//  before anything else is written of a departure, and as each ends.
//

import Foundation

extension MonitoringEngine {
    /// A time off the screen begins, in a live session: from here `backgroundLapseStartedAt` says since when.
    func aTimeOffScreenBegins() {
        backgroundLapseStartedAt = lapseNow
        tally.lapses += 1
        saveTheTimeOffScreen()
    }

    /// The one that goes on ends, with the return to the screen or with the disarm: how long it was. Nil where none does.
    @discardableResult
    func theTimeOffScreenEnds() -> Duration? {
        guard let started = backgroundLapseStartedAt else { return nil }
        backgroundLapseStartedAt = nil
        let length = max(lapseNow - started, .zero)
        tally.timeOffScreen += length
        saveTheTimeOffScreen()
        return length
    }

    /// For a start that finds the session stopped.
    private func saveTheTimeOffScreen() {
        if let soFar = timeOffScreenSoFar { saved.timeOffScreen(is: soFar) }
    }

    /// Nil before the sixth time: until then each has an entry of its own. So what is saved means that a summary is due.
    private var timeOffScreenSoFar: SavedSession.TimeOffScreen? {
        guard ResponseTable.wantsASummary(departures: tally.lapses), let session = armedSession.watch?.id else { return nil }
        return .init(session: session.uuidString, times: tally.lapses, seconds: tally.timeOffScreen / .seconds(1))
    }

    /// The disarm's summary, for a session that was live, just before its "disarmed".
    func summarizeTheTimeOffScreen() {
        theTimeOffScreenEnds()   // one still open, where iOS never said that Malinois was back
        if let all = timeOffScreenSoFar { logStateChange(.timeAway(times: all.times, seconds: all.wholeSeconds)) }
    }

    /// A start's summary of a session that was stopped, from what it left, once the log can be read. The log is asked for one first: the session may have
    /// been stopped just after its disarm had written it, or an earlier start just after this. What was saved goes only once the entry is on disk, so a
    /// stop in between, or a full iPhone, loses nothing.
    func summarizeTheTimeOffScreen(of left: SavedSession.TimeOffScreen) {
        eventStore.whenTheReadingHasSettled { [weak self] in
            guard let self else { return }
            let summary = eventStore.events.first { !$0.isMirrored && $0.armedSession == left.session && $0.isASummaryOfTheTimeOffScreen }
                ?? logStateChange(.timeAwayBeforeStop(times: left.times, seconds: left.wholeSeconds),
                                  id: UUID(uuidString: left.session)?.number(of: .timeOffScreen) ?? UUID(), armedSession: left.session)
            eventStore.whenOnDisk(summary.id) { [weak self] in self?.saved.timeOffScreenIsTold(of: left.session) }
        }
    }
}

private extension Event {
    /// The disarm's or a start's.
    var isASummaryOfTheTimeOffScreen: Bool {
        guard let stateChange else { return false }
        return Event.timeAway(kind: stateChange) != nil || Event.timeAwayBeforeStop(kind: stateChange) != nil
    }
}
