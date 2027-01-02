// Existing engine arming entries; timing/progression belongs to MonitoringArmingFlow.
import Foundation

extension MonitoringEngine {
    typealias ArmTapOutcome = MonitoringArmingFlow.ArmTapOutcome
    var calibrationDuration: TimeInterval { armingFlow.calibrationDuration }

    /// `origin`: the owner's ARM tap (the default, as Home's tap and the PIN gate reach it), or the automatic re-arm after
    /// a relaunch.
    func beginArming(origin: ArmOrigin = .ownerTap) {
        armingFlow.beginArming(origin: origin)
    }

    /// Pure (unit-tested). Arming is blocked only when the owner asked for the requirement
    /// *and* Guided Access is off *and* the requirement wasn't lifted for this one arm.
    /// Deliberately not consulted by crash recovery — see `reArmAfterRecovery`.
    nonisolated static func armingBlocked(requireGuidedAccess: Bool, guidedAccessOn: Bool,
                                          liftedThisArm: Bool = false) -> Bool {
        MonitoringArmingFlow.armingBlocked(requireGuidedAccess: requireGuidedAccess, guidedAccessOn: guidedAccessOn, liftedThisArm: liftedThisArm)
    }

    func liftGuidedAccessRequirementForThisArm() {
        armingFlow.liftGuidedAccessRequirementForThisArm()
    }

    /// Expires an unused lift — called when the arming screen goes away. A disarm ends it with the attempt it was for.
    func clearGuidedAccessLift() {
        armingFlow.clearGuidedAccessLift()
    }

    /// Step 2: the user confirmed the Guided Access coaching and wants to proceed to the
    /// grace countdown. Guided Access is recommended by default; if the owner has turned on
    /// "Require Guided Access", arming refuses while it's off.
    func confirmGuidedAccessAndStartGrace() {
        armingFlow.confirmGuidedAccessAndStartGrace()
    }

    /// The grace countdown itself, with no Guided Access gate. Crash recovery uses this
    /// directly: if the app died and Guided Access ended with it, refusing to re-arm would
    /// leave the device silently **unprotected** — the failure the automatic re-arm exists to prevent.
    /// Re-protecting on a weaker footing beats not re-protecting at all; the arming screen
    /// still shows that Guided Access is off.
    func beginGraceCountdown() {
        armingFlow.beginGraceCountdown()
    }

    /// Abort the arming flow before the sensors run, without needing the PIN (the flow's rule).
    func cancelArming() {
        armingFlow.cancelArming()
    }

    /// Pure (unit-tested; ADR 0054's decision 4): whether the ARM tap asks for the PIN first. Due with no correct entry
    /// on record (an install updating to 1.8.1 is asked once), once the interval has passed since the last
    /// one, or when the stored time lies ahead of the clock (it went back: ask rather than trust). A clock moved
    /// forward only brings the ask sooner, and one moved back can only postpone it, which costs nothing: arming is the
    /// safe direction.
    nonisolated static func armPINCheckDue(lastEntry: Date?, now: Date, interval: TimeInterval = armPINCheckInterval) -> Bool {
        MonitoringArmingFlow.armPINCheckDue(lastEntry: lastEntry, now: now, interval: interval)
    }

    /// Home's ARM tap (ADR 0054): the PIN first when the check is due, and otherwise the arming at once, as after a
    /// correct PIN at the arm gate. Decided here rather than in HomeView, so its tests drive it.
    @discardableResult
    func armTapped() -> ArmTapOutcome {
        armingFlow.armTapped()
    }

    /// The ARM tap's work once the PIN check, when it was due, has passed: the camera question on the first tap that
    /// needs the camera (ADR 0011), then the arming screen (`beginArming`). Asked while still on Home, so
    /// never under Guided Access, where iOS records a blocked question as a refusal; a refusal still arms, with the
    /// existing "Camera access is denied" notice. Vision needs the camera as much as capture does.
    func armAfterPINCheck() {
        armingFlow.armAfterPINCheck()
    }

    /// Reads again whether this iPhone has no device passcode, for the arming screen's line: when the screen appears,
    /// and when the app is back on it (from Settings, where the owner may just have set one).
    func refreshDevicePasscode() {
        armingFlow.refreshDevicePasscode()
    }

    /// Pure (unit-tested): whether iOS's answer says no device passcode is set. Only that answer counts: a check that
    /// cannot run for another reason (the biometrics locked out, no screen to show it on) says nothing about it.
    nonisolated static func passcodeMissing(canEvaluate: Bool, error: NSError?) -> Bool {
        MonitoringArmingFlow.passcodeMissing(canEvaluate: canEvaluate, error: error)
    }

    /// The Guided Access step's Start countdown. Before a new install's first arm, before its first arm
    /// under Guided Access, and before any install's first arm on 1.8.1 or later (the Voice Control part),
    /// the one-time screen comes first (`firstArmBriefing`) and its button starts the countdown; otherwise the
    /// countdown starts at once, as before. The automatic re-arm after a crash calls the
    /// countdown directly and never comes here, so it never waits for a tap.
    func startCountdownTapped() {
        armingFlow.startCountdownTapped()
    }

    /// The first arming screen had no touch for five minutes.
    func firstArmingScreenLeftUntouched() {
        armingFlow.firstArmingScreenLeftUntouched()
    }

    /// The first-arm screen has gone (its cover's dismissal): "Arm anyway", when owed, is asked now.
    func firstArmBriefingDismissed() {
        armingFlow.firstArmBriefingDismissed()
    }

    /// The screen's "I understand": what it showed is acknowledged for good, and the countdown starts through the
    /// same gate as Start countdown, so "Require Guided Access" still holds if Guided Access ended meanwhile.
    /// `shown`: the parts on the page that was tapped.
    func acknowledgeFirstArmBriefing(shown: FirstArmBriefing.Parts? = nil) {
        armingFlow.acknowledgeFirstArmBriefing(shown: shown)
    }

    /// The second tap, "Arm anyway" (ADR 0101): the owner arms knowing the event log can't be saved.
    func armAnyway() {
        armingFlow.armAnyway()
    }

    /// Each second while the first arming screen is up: the question goes with its reasons.
    func lookAtTheArmAnywayQuestionAgain() {
        armingFlow.lookAtTheArmAnywayQuestionAgain()
    }

    /// The screen appeared or went away: the arming flow's hold on auto-lock follows it (`keepsDeviceAwake`), and its
    /// minute without a touch starts afresh or ends.
    func firstArmBriefingDidChange() {
        armingFlow.firstArmBriefingDidChange()
    }

    /// A touch on the screen, a scroll or a tap: the minute starts afresh. Only a time moves, so a scroll's stream of
    /// touches costs nothing; the wait reads it when it ends.
    func noteFirstArmBriefingActivity() {
        armingFlow.noteFirstArmBriefingActivity()
    }

    /// The flow's host: the clock of the minute without a touch.
    var armingLapseNow: ContinuousClock.Instant { lapseNow }

    /// The flow's host: a stop of Malinois from here on is told at the next start, as one in the countdown is.
    func armingBriefingComesUp() { saved.countdownBegan() }

    /// "Before you arm" had no touch for a minute, and the arm is about to end by itself: an entry says so. It has the time at which the minute was over, `ago`, and
    /// not that of the writing: without Guided Access the iPhone sleeps on that screen, and Home would name the time at which somebody woke it as the one since
    /// when nothing was monitored. While the log's last entry is one of these, not `untouchedArmGap` old, and nobody has read it, there is no other: Home tells
    /// of that one, and anybody can tap ARM and wait.
    func armingRecordThatItWasLeftUntouched(_ ago: Duration) {
        let kind = StatusKind.Fixed.armingLeftUntouched, ended = Date().addingTimeInterval(-(ago / .seconds(1)))
        if let last = eventStore.events.first(where: { !$0.isMirrored }), last.stateChange == kind.rawValue, eventStore.seenIDs?.contains(last.id) == false,
           (0..<Self.untouchedArmGap).contains(ended.timeIntervalSince(last.startDate)) { return }
        logStateChange(.fixed(kind), at: ended, armedSession: Event.noArmedSession)   // said, so that it goes first in the log whatever its time
    }
    private static let untouchedArmGap: TimeInterval = 600
}
