//
//  MonitoringEngine+ArmedSession.swift
//  Malinois
//
//  The names by which the app asks about the armed session, each a read-only view of the one value the engine keeps
//  (`armedSession`; BACKLOG 290, ADR 0122), and the comparison of the live session's ID with its two copies when a move is
//  complete. Kept apart from MonitoringEngine.swift, which sits near the lint size limits.
//

import Foundation

extension MonitoringEngine {
    // MARK: - Is it armed?

    /// Everything but disarmed (`SessionPhase.isUnderWay`).
    var isUnderWay: Bool { sessionPhase.isUnderWay }

    /// From the countdown to the disarm (`SessionPhase.countdownHasBegun`).
    var countdownHasBegun: Bool { sessionPhase.countdownHasBegun }

    /// From go-live to the disarm, the card included (`SessionPhase.isLive`).
    var isLive: Bool { sessionPhase.isLive }

    // MARK: - Which part of it

    /// Which part of an armed session the app is in, for the questions of ADR 0089.
    var sessionPhase: SessionPhase { armedSession.phase }

    var state: MonitoringState { sessionPhase.state }

    /// The "Calibrated" card is up, after the calibration and before the screen goes covert.
    var showingCalibrationReview: Bool { sessionPhase == .card }

    // MARK: - What belongs to it

    /// When the live armed session began (nil unless one is live). It survives re-arms after a trigger, so it measures the
    /// whole continuous watch.
    var armedSince: Date? { armedSession.watch?.since }

    /// The number of the current attempt. An answer to a trip takes it along and compares it before it brings anything back, so
    /// one that is still under way at a disarm never brings back a later session. From the disarm it is the next attempt's.
    var armSession: Int { armedSession.number }

    /// Pro as it answered at the arm, held for the whole armed session, so that an entitlement change mid-watch never
    /// *downgrades* a live session (paywall spec §5): to the disarm's last step, so that whatever the disarm writes goes where the
    /// session's other entries went. False with none under way; Test Sensors has an answer of its own (`TestSensorsVisit`), which is
    /// lent to nothing that goes to iCloud.
    var armedPro: Bool { armedSession.terms?.pro ?? false }

    /// Since when nothing was monitored though the owner had started the countdown: what the arming screens say after a return.
    var notMonitoredSince: Date? { armedSession.terms?.notMonitoredSince }

    /// True while the CURRENT arming flow was started automatically after a crash/force-quit recovery (not by the owner).
    /// Cancelling it requires the PIN (R-04).
    var armWasAutoRecovered: Bool { armedSession.currentTerms?.origin == .automaticReArm }

    /// One-shot lift of the Guided Access requirement (eighth review, M2 — option A). The
    /// arming screen's escape button used to flip the STORED setting: an unauthenticated,
    /// unlogged, PERMANENT downgrade available to anyone holding the unlocked phone (arming
    /// is deliberately ungated; disarming is the guarded door). Now the stored setting never
    /// changes from the arming screen: the lift covers the current arming flow only, is
    /// logged and pushed as an audit record (`gaLifted`), and expires when the arming screen
    /// closes or the session ends — the owner's future arms re-assert the requirement.
    var guidedAccessLiftedThisArm: Bool { armedSession.currentTerms?.guidedAccessLifted ?? false }

    /// The display's level as the owner armed with it, to give back; nil while disarmed.
    var previousBrightness: CGFloat? { armedSession.terms?.brightness }

    /// Whether a usable network path has been seen in this armed session (`SessionTally.connectionSeen`).
    var connectionSeenWhileArmed: Bool { tally.connectionSeen }

    // MARK: - The last completed one

    /// Duration of the most recent armed session, shown on Home after disarming.
    var lastArmedDuration: TimeInterval? { armedSession.lastCompleted.map { $0.end.timeIntervalSince($0.start) } }

    /// The wall-clock window of the most recent armed session (start, end), so Home can
    /// show *when* the device was protected — the end is the forensically useful half
    /// (when protection stopped), not just how long it lasted.
    var lastArmedInterval: (start: Date, end: Date)? { armedSession.lastCompleted.map { (start: $0.start, end: $0.end) } }

    // MARK: - The comparison

    /// `move` is complete: the ID that the log and the camera's queue read, and the heartbeats' at their beginning and end, are
    /// compared with the live session's own. A difference is a fault in the code, not something a person did, so it stops a
    /// Debug build, or is told to the test that listens. A Release build compares nothing. Never called midway: at go-live and at
    /// the disarm the copies change a step after or before the value.
    func moveCompleted(_ move: ArmedMove) {
        #if DEBUG
        let found = ArmedSessionCopies(name: liveArmedSession, heartbeats: heartbeatSession).disagreements(with: armedSession, after: move)
        if let listener = moveComparedForTesting ?? Self.moveComparedInEveryTest { return listener(move, found) }
        assert(found.isEmpty, "The armed session's copies disagree after \(move.rawValue): \(found.joined(separator: "; "))")
        #endif
    }

    #if DEBUG
    /// Test-only: hears the comparisons of an engine whose test does not listen itself, from the engine's first move: one that re-arms
    /// at its launch moves before a test can reach it.
    static var moveComparedInEveryTest: ((ArmedMove, [String]) -> Void)?
    #endif
}
