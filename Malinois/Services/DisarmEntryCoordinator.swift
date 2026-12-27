//
//  DisarmEntryCoordinator.swift
//  Malinois
//
//  The disarm-entry state machine, extracted from MonitoringEngine (1.3 consolidation,
//  step 7): the owner-attribution candidate window, the "actively entering a PIN" grace, the
//  pad's inactivity timeout and absolute ceiling, and the set of events captured while the
//  pad was open. Two questions this unit answers, kept deliberately separate (F1 / A-02):
//  whether owner-disarm handling MIGHT be in progress (attribution — wide, opens on any
//  touch-down) and whether the owner is ACTIVELY typing right now (presentation suppression —
//  narrow, needs a recent keypress on an open pad). The engine hosts it for the few side
//  effects it cannot do itself (refreshing the screen), mirrors `isActive` into its own
//  @Published property so the PIN pad view is unchanged, and owns what happens to the
//  attributed events (mark + re-exfiltrate) on a successful PIN.
//

import Foundation

/// What the disarm-entry machine needs from the session around it (1.3 step 7).
@MainActor
protocol DisarmEntryHost: AnyObject {
    /// Whether monitoring is still active (armed / triggered) — a timeout that fires after a
    /// disarm must not touch anything.
    var isSessionActive: Bool { get }
    /// The pad opened or closed, or a fresh warning's wait ended (its quiet window; the flash waits on the pad alone since
    /// BACKLOG 276's neon-2) — repaint the screen, and show a warning the quiet window postponed (item 167's A1).
    func disarmPresentationChanged()
}

@MainActor
final class DisarmEntryCoordinator {
    private let timing: EngineTiming
    weak var host: (any DisarmEntryHost)?

    /// True while the disarm PIN pad is open. The engine mirrors this into its own @Published
    /// property (the view binding is unchanged), so a change is announced through `onActiveChange`.
    private(set) var isActive = false
    var onActiveChange: ((Bool) -> Void)?
    private func setActive(_ value: Bool) {
        guard isActive != value else { return }
        isActive = value
        onActiveChange?(value)
    }

    private var timer: Timer?
    /// Marks the warning's deadline, which has no event of its own (item 167's A1; BACKLOG 265's group 6, part 6).
    private var quietTimer: Timer?
    /// When the pad opened, on the uptime clock no setting moves (part 6 (c)).
    private var openedAt: ContinuousClock.Instant?
    /// When the owner's disarm HOLD began (press-down), before the pad opens 5 s later. The
    /// attribution window opens HERE, not at `begin()` — otherwise the very touch that starts a
    /// legitimate disarm is logged as an un-attributed tamper and pushed to the owner's other
    /// devices (R-02).
    private var candidateSince: Date?
    /// Last keypress on the open pad — evidence that someone is actually entering a PIN rather
    /// than merely holding the pad open (A-02).
    /// On the uptime clock (BACKLOG 265's group 6, part 6 (c)).
    private var lastKeyAt: ContinuousClock.Instant?
    /// Events captured while the pad was open (or during the hold that opened it), since the last wrong PIN on it (BACKLOG 290).
    /// If a correct PIN then lands the engine marks them owner-attributed; otherwise they stand as evidence.
    private var candidateEventIDs: Set<UUID> = []

    init(timing: EngineTiming) { self.timing = timing }

    /// Each pad's own number (BACKLOG 265's group 6, part 6).
    private(set) var padNumber = 0

    /// The phone's adjustable clock, or a test's.
    private func wallNow() -> Date {
        #if DEBUG
        if let wallClockForTesting { return wallClockForTesting() }
        #endif
        return Date()
    }

    /// The uptime clock now, or a test's.
    private func uptimeNow() -> ContinuousClock.Instant {
        #if DEBUG
        if let uptimeForTesting { return uptimeForTesting() }
        #endif
        return ContinuousClock.now
    }

    /// Seconds on the uptime clock since `instant`; nil without one.
    private func seconds(since instant: ContinuousClock.Instant?) -> TimeInterval? {
        guard let instant else { return nil }
        let elapsed = (uptimeNow() - instant).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    #if DEBUG
    /// A test's uptime clock (part 6).
    var uptimeForTesting: (() -> ContinuousClock.Instant)?
    /// A test's adjustable clock, the phone's date (part 6).
    var wallClockForTesting: (() -> Date)?
    /// The warning's timer, as it fires, set by the pad numbered `pad`.
    func quietWindowEndedForTesting(pad: Int) { quietWindowEnded(pad: pad) }
    #endif

    /// Whether a fresh warning waits (BACKLOG 265's group 6, part 6 (a)): the pad open, a key pressed in the last 20
    /// seconds, and the pad opened less than 30 seconds ago; whichever ends first ends the wait.
    var warningSuppressed: Bool {
        guard lightSuppressed, let sinceOpening = seconds(since: openedAt) else { return false }
        return sinceOpening < timing.disarmWarningCap
    }

    /// Whether the owner is typing (part 6 (a)): the pad open and a key pressed in the last 20 seconds, with no 30-second
    /// end. A fresh warning waits on it (`warningSuppressed`); the front camera's white light is not asked for at all
    /// while the pad is up (BACKLOG 276's neon-2), and one not given then is not made up later.
    var lightSuppressed: Bool {
        guard isActive, let sinceKey = seconds(since: lastKeyAt) else { return false }
        return sinceKey < timing.disarmActivityGrace
    }

    // MARK: - The two windows

    /// Whether the owner-attribution candidate window is open (the hold just began, or the pad
    /// is open).
    private var isCandidateActive: Bool {
        candidateSince.map { wallNow().timeIntervalSince($0) < timing.disarmCandidateWindow } ?? false
    }

    /// Whether owner-disarm handling *might* be in progress — the pad is open, or a hold that
    /// might open it just began. Used ONLY to mark captured events as owner-attribution
    /// candidates (R-02). Deliberately NOT used to gate the alert or the capture flash:
    /// `noteCandidate()` runs on any touch-down, so gating presentation on this let a mere
    /// touch — the defining act of a snoop — hold the response off for the whole window.
    var inFlow: Bool { isActive || isCandidateActive }

    /// Whether the owner appears to be *actively* entering their PIN right now — the pad is
    /// open AND a key was pressed within the grace (A-02): `lightSuppressed`, the typing window. A fresh warning waits on
    /// it, and also ends 30 seconds after the pad opened (`warningSuppressed`; BACKLOG 265's group 6, part 6); the white
    /// light is asked for at no time while the pad is up (BACKLOG 276's neon-2).
    var presentationSuppressed: Bool { lightSuppressed }

    /// Pure (unit-tested). Opening the pad is not the same as using it: the pad stays up for
    /// 30 s of inactivity (up to a 120 s ceiling), so gating on mere openness handed anyone
    /// willing to do the 5-second hold 30–150 s of guaranteed silence, renewable indefinitely
    /// by re-holding. Requiring a *recent keypress* keeps F1's actual purpose — don't fight the
    /// owner while they're typing — while an idle open pad alerts normally (A-02).
    nonisolated static func entryIsActive(lastKeypress: Date?, now: Date,
                                          grace: TimeInterval) -> Bool {
        guard let lastKeypress else { return false }
        return now.timeIntervalSince(lastKeypress) < grace
    }

    // MARK: - Transitions (each mirrors an engine method)

    /// The disarm HOLD began (press-down), before the pad opens 5 s later. Opens the
    /// attribution window so the touch that starts the hold — and anything captured during the
    /// 5 s hold — is attributed to the owner if a correct PIN follows.
    func noteCandidate() { candidateSince = wallNow() }

    /// The hold was released before the pad opened (a tap, not a disarm): close the candidate
    /// window; those events stand as evidence. No-op once the pad is open.
    func cancelCandidate() {
        guard !isActive else { return }
        candidateSince = nil
        candidateEventIDs.removeAll()
    }

    /// The pad opened. Seed the activity clock so the owner gets the same grace reaching for
    /// the first key as between keys — the pad opening is itself a deliberate 5-second act.
    /// (External review 2026-08-23: a deliberate, BOUNDED re-widening of A-02, not the
    /// pad-openness gating A-02 removed — one 20 s window, a logged 5 s hold to enter, not
    /// renewable without another hold, suppressing only the flash and a fresh alert start, which
    /// shows once the window ends or the pad closes (item 167's A1); evidence capture and push
    /// are never suppressed. Since 1.16 the flash is not asked for at all while the pad is up, window
    /// or not (BACKLOG 276's neon-2).)
    func begin() {
        padNumber += 1
        setActive(true)
        let now = uptimeNow()
        lastKeyAt = now
        openedAt = now
        host?.disarmPresentationChanged()
        scheduleTimeout()
        scheduleQuietEnd()
    }

    /// The PIN pad on each digit: reset the inactivity timer so a slow owner (dim screen,
    /// mistype) isn't dropped mid-entry (R-09) — but never past the absolute ceiling, so the
    /// pad still can't be held open forever.
    func noteActivity() {
        guard isActive else { return }
        // Reflects "a key was just pressed": what a fresh warning waits on (A-02). The flash waits on the pad being up, not
        // on keys (BACKLOG 276's neon-2 and f3f10).
        // Updated even past the ceiling: the ceiling governs the pad's lifetime, not typing.
        lastKeyAt = uptimeNow()
        scheduleQuietEnd()
        if let sinceOpening = seconds(since: openedAt), sinceOpening > timing.disarmEntryCeiling { return }
        scheduleTimeout()
    }

    /// PIN entry dismissed without a disarm (cancel, or the inactivity timeout): return to
    /// covert/alert. Whatever was captured while the pad was open stands as evidence.
    func end() {
        timer?.invalidate(); timer = nil
        quietTimer?.invalidate(); quietTimer = nil
        openedAt = nil
        setActive(false)
        lastKeyAt = nil
        candidateSince = nil
        candidateEventIDs.removeAll()
        guard host?.isSessionActive == true else { return }
        host?.disarmPresentationChanged()
    }

    /// A capture landed: remember it for attribution if handling might be in progress (R-02).
    func noteCandidateEvent(_ id: UUID) {
        if inFlow { candidateEventIDs.insert(id) }
    }

    /// A wrong PIN on the pad: nothing recorded up to it is marked by a correct one after it, since nothing tells who typed it (BACKLOG 290, the response
    /// page's change 9). Its own record is not noted at all, so a record that holds a wrong PIN is never marked. A trip's record is noted in the
    /// step that takes the trip in (ADR 0122), so none from before the wrong PIN can come after it.
    func noteWrongPIN() { candidateEventIDs.removeAll() }

    /// A correct PIN: the owner. Tear the entry state down and hand back the events captured
    /// while the pad was open, since the last wrong PIN on it, for the engine to mark owner-attributed. Does NOT
    /// repaint: the session is transitioning to `.disarmed`, which the engine
    /// handles. Returns an empty set when there is nothing to attribute.
    func takeOwnerEventsOnDisarm() -> Set<UUID> {
        timer?.invalidate(); timer = nil
        quietTimer?.invalidate(); quietTimer = nil
        openedAt = nil
        setActive(false)
        lastKeyAt = nil
        candidateSince = nil
        defer { candidateEventIDs.removeAll() }
        return candidateEventIDs
    }

    private func scheduleTimeout() {
        timer?.invalidate()
        timer = Timer.commonMode(interval: timing.disarmEntryTimeout, repeats: false) { [weak self] in self?.end() }
    }

    /// The warning's deadline, the sooner of `disarmActivityGrace` after the last key (or the opening) and
    /// `disarmWarningCap` after the opening, has no event of its own: this timer marks it, so the screen can show what
    /// the wait held back (item 167's A1; BACKLOG 265's group 6, part 6). Once that deadline has passed there is no
    /// timer, and the screen is told at once: a key just past the 30 seconds takes away the timer that would have told it
    /// (the end look's astra-7).
    private func scheduleQuietEnd() {
        quietTimer?.invalidate(); quietTimer = nil
        guard isActive, let sinceKey = seconds(since: lastKeyAt), let sinceOpening = seconds(since: openedAt) else { return }
        let remaining = min(timing.disarmActivityGrace - sinceKey, timing.disarmWarningCap - sinceOpening)
        guard remaining > 0 else { host?.disarmPresentationChanged(); return }
        let pad = padNumber
        quietTimer = Timer.commonMode(interval: remaining, repeats: false) { [weak self] in self?.quietWindowEnded(pad: pad) }
    }

    /// The warning's timer fired for the pad numbered `pad`. An earlier pad's is refused; the deadlines are read again,
    /// so a key pressed after the 20 seconds ran out and before this ran moves the wait to its new deadline (-49, -73);
    /// otherwise the host decides what that shows. As with the pad's timeout, nothing is touched after a disarm.
    private func quietWindowEnded(pad: Int) {
        guard pad == padNumber, isActive, host?.isSessionActive == true else { return }
        if warningSuppressed { scheduleQuietEnd(); return }
        host?.disarmPresentationChanged()
    }
}
