//
//  MonitoringCloudCoordinator+ICloudOutage.swift
//  Malinois
//
//  Beats that miss iCloud while a network shows.
//  The second counted beat in a row writes a quiet entry, and the first beat to reach iCloud after it the end, with the
//  length from the first counted beat, by the tripwires' outage rules (`OutageTracker`). Never a siren (ADR 0020).
//

import Foundation

/// iCloud's outage as the beats tell it in one armed session, bundled in one stored property of the
/// coordinator.
struct BeatOutage {
    /// The armed session the beats count for: its go-live starts them afresh.
    var session: UUID?
    /// The run of counted beats in a row, when its first was sent, and the tracker's away clock then.
    var missedInARow = 0
    var firstMissedAt: TimeInterval?
    var firstMissedAway: TimeInterval = 0
    var tracker = OutageTracker()
}

extension MonitoringCloudCoordinator {
    /// The counted beats in a row that open an outage, about five minutes (two,
    /// not three).
    nonisolated static let missedBeatsForAnICloudOutage = 2

    /// The uptime clock outages are timed on, which no setting moves and which stops while the phone sleeps.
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
    /// A full iCloud's refusal is noted, unless a newer refusal was; a landed beat clears nothing. For the
    /// outage the beat counts only in the live armed session, with a network showing at its send and at its result: two
    /// missed in a row open it, timed from the first; iCloud's own answer, a record confirmed, a refusal or a throttle,
    /// ends a run and an open outage; a beat that counts for nothing ends nothing. At most three outages an armed
    /// session, the third's end not written; the app's time away from the first counted beat's send to the landed one's
    /// is left out of a length.
    func noteBeatResult(_ result: CloudExfiltrator.BeatResult, session: UUID, sentAt: TimeInterval, sentOnline: Bool,
                        refusalsBefore: Int, awayAtSend: TimeInterval) {
        if case .answered(quota: true) = result, refusalsNoted == refusalsBefore { noteRefusal(quota: true) }
        noteThatICloudTakesAgain(result)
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
            logStateChange(.fixed(.iCloudUnreachable))
        case .landed, .answered:
            beatOutage.missedInARow = 0
            beatOutage.firstMissedAt = nil
            guard let length = beatOutage.tracker.end(at: sentAt, awayAtEnd: awayAtSend) else { return }
            logStateChange(.outageEnded(.iCloud, seconds: Int(length.rounded())))
        case .nothing:
            break
        }
    }

    /// A sign of life goes out every five minutes whatever waits. One that gets through after one that iCloud turned down, full or for any other reason, says
    /// that it takes records again: what waits is sent at once, and the check's wait is over. The other devices read this iPhone as "just heard from" then,
    /// so nothing that was turned down may go on waiting. After a mere throttle too: that costs one run, and only where something waits.
    private func noteThatICloudTakesAgain(_ result: CloudExfiltrator.BeatResult) {
        switch result {
        case .answered: aBeatWasTurnedDown = true
        case .landed where aBeatWasTurnedDown:
            aBeatWasTurnedDown = false
            checkWait = .init()
            sweepIfSomethingWaits()
        case .landed, .missed, .nothing: break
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
