//
//  MonitoringCloudCoordinator+ICloudOutage.swift
//  Malinois
//
//  BACKLOG 265's group 3, part 5(b) (docs/design/owner-told.md, section 5): beats that miss iCloud while a network shows.
//  The second counted beat in a row writes a quiet entry, and the first beat to reach iCloud after it the end, with the
//  length from the first counted beat, by part 4's rules (`OutageTracker`). Never a siren (ADR 0020).
//

import Foundation

/// iCloud's outage as the beats tell it in one armed session (part 5(b)), bundled in one stored property of the
/// coordinator.
struct BeatOutage {
    /// The armed session the beats count for: its go-live starts them afresh.
    var session: UUID?
    /// The run of counted beats in a row, when its first was sent, and the tracker's away clock then (the end look's -4).
    var missedInARow = 0
    var firstMissedAt: TimeInterval?
    var firstMissedAway: TimeInterval = 0
    var tracker = OutageTracker()
}

extension MonitoringCloudCoordinator {
    /// The counted beats in a row that open an outage, about five minutes (picked here, accepted with the ruling: two,
    /// not three).
    nonisolated static let missedBeatsForAnICloudOutage = 2

    /// The uptime clock outages are timed on (part 4's), which no setting moves and which stops while the phone sleeps.
    func outageNow() -> TimeInterval {
        #if DEBUG
        if let outageClockForTesting { return outageClockForTesting() }
        #endif
        return ProcessInfo.processInfo.systemUptime
    }

    /// The beats' outage starts afresh at an armed session's go-live, the app's time away carried in.
    func startBeatOutage(session: UUID) {
        beatOutage = BeatOutage(session: session)
        if beatOutageAppAway { beatOutage.tracker.appLeft(at: outageNow()) }
    }

    /// What a beat met (`CloudExfiltrator.pushBeatReporting`), sent at `sentAt` with the outage's away clock at
    /// `awayAtSend`, with a network showing or not (`sentOnline`), when refusals had been noted `refusalsBefore` times.
    /// A full iCloud's refusal is noted, unless a newer refusal was (part 3(b)); a landed beat clears nothing. For the
    /// outage the beat counts only in the live armed session, with a network showing at its send and at its result: two
    /// missed in a row open it, timed from the first; iCloud's own answer, a record confirmed, a refusal or a throttle,
    /// ends a run and an open outage; a beat that counts for nothing ends nothing (-30). At most three outages an armed
    /// session, the third's end not written; the app's time away from the first counted beat's send to the landed one's
    /// is left out of a length (the end look's -4).
    func noteBeatResult(_ result: CloudExfiltrator.BeatResult, session: UUID, sentAt: TimeInterval, sentOnline: Bool,
                        refusalsBefore: Int, awayAtSend: TimeInterval) {
        if case .answered(quota: true) = result, refusalsNoted == refusalsBefore { noteRefusal(quota: true) }
        guard heartbeatSession == session, beatOutage.session == session, sentOnline, connectivity.isOnline else { return }
        switch result {
        case .missed:
            beatOutage.missedInARow += 1
            if beatOutage.firstMissedAt == nil {
                beatOutage.firstMissedAt = sentAt
                beatOutage.firstMissedAway = awayAtSend
            }
            guard beatOutage.missedInARow >= Self.missedBeatsForAnICloudOutage, let since = beatOutage.firstMissedAt,
                  beatOutage.tracker.open(since: since, awayAtSince: beatOutage.firstMissedAway) else { return }
            Log.engine.warning("Two beats in a row missed iCloud with a network showing")
            logStateChange(Event.iCloudUnreachableKind)
        case .landed, .answered:
            beatOutage.missedInARow = 0
            beatOutage.firstMissedAt = nil
            guard let length = beatOutage.tracker.end(at: sentAt, awayAtEnd: awayAtSend) else { return }
            logStateChange(Event.outageEndKind(.iCloud, seconds: Int(length.rounded())))
        case .nothing:
            break
        }
    }

    /// The app left the screen at `now` (the engine's `noteOutagesAppLeft`): the outage's away clock runs.
    func noteAppLeft(at now: TimeInterval) {
        beatOutageAppAway = true
        beatOutage.tracker.appLeft(at: now)
    }

    /// The app is back at `now`: the away clock stops. The return ends nothing.
    func noteAppReturned(at now: TimeInterval) {
        beatOutageAppAway = false
        beatOutage.tracker.appReturned(at: now)
    }
}
