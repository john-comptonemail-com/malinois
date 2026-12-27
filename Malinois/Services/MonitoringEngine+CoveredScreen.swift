//
//  MonitoringEngine+CoveredScreen.swift
//  Malinois
//
//  BACKLOG 290: another screen over Malinois while the sensors run (Control Center, Notification Center, a system alert)
//  is one quiet entry, written while that screen is there; its length is added when Malinois is in front again or leaves
//  for the background. The first five of an armed session have an entry each. From the sixth on only one that stays a minute
//  has, from the minute on, and the entry written at the sixth counts the shorter ones.
//

import UIKit

/// The other screen over Malinois now, and how many this armed session has had.
struct CoveredScreen {
    /// When it came, or when the sensors began to run under it: by the phone's clock, for the entry's start, and by the clock
    /// no setting moves (`lapseNow`), for its length; nil with none.
    var since: (date: Date, instant: ContinuousClock.Instant)?
    /// Runs until it has its own entry.
    var timer: Timer?
    /// It is among those counted here (`count`).
    var noted = false
    /// Its own entry, whose length is still to come.
    var entry: UUID?
    /// How many this armed session has had: the first five have an entry each (`MonitoringEngine.maxLapseRecords`).
    var count = 0
    /// The entry that counts the shorter ones, written at the sixth.
    var shorterOnes: UUID?
    /// Malinois is in the background, or on its way back from there.
    var away = false
}

extension MonitoringEngine {
    /// How long the other screen is there before it is written: leaving for the background begins the same way, and is a
    /// lapse, with a record of its own.
    nonisolated static let coveredScreenSettle: TimeInterval = 2
    /// From the sixth on, how long it stays before it has an entry of its own.
    nonisolated static let coveredScreenOwnEntry: Duration = .seconds(60)

    /// Malinois is no longer in front. The way back from the background passes here too, and is no other screen.
    func screenCovered() {
        guard countdownHasBegun, coveredScreen.since == nil, !coveredScreen.away else { return }
        coveredScreen.since = (Date(), lapseNow)
        coveredScreen.timer = Timer.commonMode(interval: Self.coveredScreenSettle, repeats: true) { [weak self] in self?.recordCoveredScreen() }
    }

    /// The sensors begin to run: one that is there already counts from now. One that was there before the countdown was told to nobody then, as over an
    /// automatic re-arm that began under it, and is noted here.
    func coveredScreenAtGoLive() {
        if coveredScreen.since != nil { coveredScreen.since = (Date(), lapseNow) } else if !isInFront { screenCovered() }
    }

    /// Whether Malinois is in front now, with no other screen over it.
    var isInFront: Bool {
        if let sceneIsActive { return sceneIsActive }
        #if DEBUG
        if Self.isTestRun { return true }   // a test's phone has no scene: it says where it is not in front
        #endif
        return UIApplication.shared.applicationState == .active
    }

    #if DEBUG
    private static let isTestRun = TestHost.isTestRunnerLaunch(
        xcTestLoaded: NSClassFromString("XCTestCase") != nil, environment: ProcessInfo.processInfo.environment)
    #endif

    /// Writes its entry: at once for the first five, at its minute from the sixth on. Until then the sixth has the entry that counts
    /// the shorter ones, and a later one is counted there, so a stop during it, once the log is written, loses its length alone.
    /// Before the sensors run, waits.
    private func recordCoveredScreen() {
        guard let since = coveredScreen.since, coveredScreen.entry == nil, isLive else { return }
        if !coveredScreen.noted {
            coveredScreen.noted = true
            coveredScreen.count += 1
            if coveredScreen.count == Self.maxLapseRecords + 1 {
                coveredScreen.shorterOnes = logStateChange(Event.coversCappedKind, at: since.date, armedSession: armedSessionName).id
            } else if coveredScreen.count > Self.maxLapseRecords {
                countAShorterOne(1)
            }
        }
        guard coveredScreen.count <= Self.maxLapseRecords || lapseNow - since.instant >= Self.coveredScreenOwnEntry else { return }
        stopCoveredScreenTimer()
        coveredScreen.entry = logStateChange(Event.coveredKind, at: since.date, armedSession: armedSessionName).id
        if coveredScreen.count > Self.maxLapseRecords + 1 { countAShorterOne(-1) }   // no shorter one after all
    }

    /// Counts one more on the entry of the shorter ones, or takes one back.
    private func countAShorterOne(_ change: Int) {
        guard let id = coveredScreen.shorterOnes, var entry = eventStore.events.first(where: { $0.id == id }) else { return }
        let count = min(max(entry.coverCount ?? 0, 0), Int.max - 1) + change
        entry.coverCount = count > 0 ? count : nil
        eventStore.update(entry)
    }

    /// The other screen is gone: Malinois is in front again, or has left for the background, where one not yet written is
    /// that departure and no more.
    func screenUncovered(toTheBackground: Bool = false) {
        coveredScreen.away = toTheBackground
        if !toTheBackground { recordCoveredScreen() }
        endCoveredScreen()
    }

    /// Adds the length to its entry; the sixth, gone without one, is counted now. The disarm ends it too.
    func endCoveredScreen() {
        guard let since = coveredScreen.since else { return }
        if coveredScreen.noted { recordCoveredScreen() }   // its minute may have passed since the timer last looked
        stopCoveredScreenTimer()
        if let id = coveredScreen.entry, var entry = eventStore.events.first(where: { $0.id == id }) {
            // The length goes in the entry's end, by the lapse's clock: its start and kind, which the signer knows it by, stay.
            let length: TimeInterval = (lapseNow - since.instant) / .seconds(1)
            entry.endDate = entry.startDate.addingTimeInterval(max(0.001, length))   // never none: the signer counts in milliseconds
            eventStore.update(entry)
        } else if coveredScreen.noted, coveredScreen.count == Self.maxLapseRecords + 1 {
            countAShorterOne(1)
        }
        coveredScreen.since = nil
        coveredScreen.entry = nil
        coveredScreen.noted = false
    }

    private func stopCoveredScreenTimer() {
        coveredScreen.timer?.invalidate()
        coveredScreen.timer = nil
    }
}
