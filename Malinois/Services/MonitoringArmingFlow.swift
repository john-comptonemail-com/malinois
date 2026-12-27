import Foundation

@MainActor
protocol MonitoringArmingHost: AnyObject {
    // All queried on demand, including after permission or queued timer callbacks.
    /// The armed session as it is now (ADR 0122). The flow changes it by the moves below, and never keeps a copy.
    var armingSession: ArmedSession { get }
    var armingEntitlementResolved: Bool { get }
    /// Pro as it answers now: the ARM tap reads it once for both its questions (BACKLOG 265's group 6, part 1).
    var armingProActive: Bool { get }
    var armingGuidedAccessEnabled: Bool { get }
    var armingDryRunActive: Bool { get }
    var armingFirstArmBriefing: FirstArmBriefing.Parts? { get }
    var armingDevicePasscodeMissingNow: Bool { get }
    var armingArmAnywayAsked: Bool { get }

    func armingStopDryRun()
    func armingSetFirstArmBriefing(_ parts: FirstArmBriefing.Parts?)
    func armingRefreshGuidedAccess()
    func armingRefreshSirenVolumeWarning()
    func armingRefreshIdleTimer()
    func armingSetDevicePasscodeMissing(_ missing: Bool)
    func armingSetArmAnywayAsked(_ asked: Bool)

    // beginArming's two parts, around the flow's GA-lift choice: what is asked of a disarmed phone, with the attempt's beginning at its
    // end, then the first arming screen's.
    func armingPrepareWatch(origin: ArmOrigin)
    /// `origin`: only the owner's ARM tap checks iCloud (BACKLOG 265's group 3, part 3).
    func armingPresentGuidedAccessCheck(origin: ArmOrigin)
    func armingSetGuidedAccessLift(_ lifted: Bool)
    /// The countdown to `deadline`, then its saved mark, in one step; false, and neither, when it was refused.
    func armingStartCountdown(endsAt deadline: Date) -> Bool
    /// The number of the calibration run that begins; nil when the countdown to `deadline` is not the one running, or not over.
    func armingStartCalibrating(after deadline: Date, now: Date) -> Int?
    /// Malinois has left the screen at `now`; false when nothing counts down or calibrates, or it had left before.
    func armingLeave(at now: Date) -> Bool
    /// What its return at `now` finds; nil when it had not left.
    func armingComeBack(at now: Date) -> ArmedSession.Return?
    /// The entry of a return that leaves the phone disarmed.
    func armingRecordThatItStaysDisarmed()
    // Root owns monitor iteration and the calibration summary, which dry run also writes.
    func armingBeginMonitorCalibration()
    /// A calibration that will not be completed: its sensors stop, and what they read counts for nothing.
    func armingAbandonMonitorCalibration()
    func armingFinishMonitorCalibration()
    func armingStartWatching(run: Int)
    /// The card goes and the screen turns covert; nothing when no card is up.
    func armingGoCovert()
    func armingDisarm()
    /// A move of the arming's is complete (BACKLOG 290, stage 2).
    func armingMoveCompleted(_ move: ArmedMove)
    @discardableResult func armingLogStateChange(_ kind: String) -> Event
}

/// Owns arming progression and timers. The engine remains its weak physical/recovery and publication host.
@MainActor
final class MonitoringArmingFlow {
    weak var host: (any MonitoringArmingHost)?
    let settings: AppSettings
    let eventStore: EventStore
    let camera: any EvidenceCamera
    let timing: EngineTiming

    init(settings: AppSettings, eventStore: EventStore, camera: any EvidenceCamera, timing: EngineTiming) {
        self.settings = settings
        self.eventStore = eventStore
        self.camera = camera
        self.timing = timing
    }

    var onGraceRemainingChange: ((Int) -> Void)?
    var onCalibrationProgressChange: ((Double) -> Void)?
    var graceRemaining = 0 { willSet { onGraceRemainingChange?(newValue) } }
    var calibrationProgress = 0.0 { willSet { onCalibrationProgressChange?(newValue) } }

    var graceTimer: Timer?

    var calibrationTimer: Timer?
    /// The end of the "Calibrated" card.
    var cardTimer: Timer?

    /// The screen's minute without a touch (MonitoringArmingFlow+Briefing.swift): its timer, and the last touch.
    var firstArmBriefingTimer: Timer?

    var firstArmBriefingLastTouch = Date()

    /// R3-8: leave-and-return re-arms the lift button, and every unauthenticated tap used
    /// to mint a fresh pushed audit record — repeatable without consequence. One record
    /// per unconsumed spree: this latches on the first logged lift and releases only when
    /// a watch goes LIVE (consuming the spree), so the "someone poked at it" signal survives
    /// while the repetition is deduplicated. It used to release when an arm merely BEGAN, so
    /// ARM → lift → Cancel minted a record per cycle — five hundred cycles filled the count
    /// cap and evicted genuine evidence first (item 73, review 3 R3.4). Going live is out of
    /// a snoop's reach: the countdown has to complete.
    var unconsumedLiftLogged = false

    /// The owner answered "Arm anyway" in this arm (ADR 0101): Start countdown does not ask again until the next arm.
    var logRiskAcceptedThisArm = false
    /// "Arm anyway" is owed once the first-arm screen has gone: asked while it is still closing, the system refuses the
    /// alert (gemini-4-neon-m2.7).
    var armAnywayOwedAfterBriefing = false

    var armAnywayAsked: Bool {
        get { host?.armingArmAnywayAsked ?? false }
        set { host?.armingSetArmAnywayAsked(newValue) }
    }

    var calibrationDuration: TimeInterval { timing.calibrationDuration }

    var session: ArmedSession { host?.armingSession ?? ArmedSession() }
    var sessionPhase: SessionPhase { session.phase }
    var state: MonitoringState { sessionPhase.state }
    var graceEndsAt: Date? { session.countdownEndsAt }
    var showingCalibrationReview: Bool { sessionPhase == .card }
    var guidedAccessLiftedThisArm: Bool { session.currentTerms?.guidedAccessLifted ?? false }
    var guidedAccessEnabled: Bool { host?.armingGuidedAccessEnabled ?? false }
    var armWasAutoRecovered: Bool { session.currentTerms?.origin == .automaticReArm }
    var dryRunActive: Bool { host?.armingDryRunActive ?? false }
    var firstArmBriefing: FirstArmBriefing.Parts? {
        get { host?.armingFirstArmBriefing }
        set { host?.armingSetFirstArmBriefing(newValue) }
    }
    var armingBlockedByGuidedAccess: Bool {
        Self.armingBlocked(requireGuidedAccess: settings.requireGuidedAccess,
                           guidedAccessOn: guidedAccessEnabled,
                           liftedThisArm: guidedAccessLiftedThisArm)
    }
    var armingBlockedByEntitlementCheck: Bool {
        Self.armingBlockedByEntitlementCheck(entitlementResolved: host?.armingEntitlementResolved ?? false)
    }
    var armPINCheckIsDue: Bool {
        Self.armPINCheckDue(lastEntry: KeychainService.lastCorrectEntry, now: Date())
    }
    nonisolated static let armPINCheckInterval = MonitoringEngine.armPINCheckInterval
    nonisolated static let cancelRunKey = MonitoringEngine.cancelRunKey
    nonisolated static let unfinishedRunKey = MonitoringEngine.unfinishedRunKey
    nonisolated static let cancelRunGap = MonitoringEngine.cancelRunGap
    nonisolated static let cancelToldGap = MonitoringEngine.cancelToldGap
    nonisolated static let cancelsToldEach = MonitoringEngine.cancelsToldEach
    nonisolated static let cancelWriteWait = MonitoringEngine.cancelWriteWait
    nonisolated static let armSaveWait = MonitoringEngine.armSaveWait
    func stopDryRun() { host?.armingStopDryRun() }
    func refreshGuidedAccess() { host?.armingRefreshGuidedAccess() }
    func refreshSirenVolumeWarning() { host?.armingRefreshSirenVolumeWarning() }
    func refreshIdleTimer() { host?.armingRefreshIdleTimer() }
    func disarm() { host?.armingDisarm() }

    /// Strong before finite permission work is scheduled; weak timer admission takes its token only inside the callback.
    struct FiniteWorkLifetime {
        private let owner: (any MonitoringArmingHost)?
        init(owner: (any MonitoringArmingHost)?) { self.owner = owner }
        func keepAlive() { withExtendedLifetime(owner) {} }
    }
    func retainHostForFiniteWork() -> FiniteWorkLifetime { FiniteWorkLifetime(owner: host) }
    func consumeLiftSpree() { unconsumedLiftLogged = false }
    /// The disarm's stop of the three timers.
    func stopCountdownAndCalibration() {
        graceTimer?.invalidate(); graceTimer = nil
        calibrationTimer?.invalidate(); calibrationTimer = nil
        cardTimer?.invalidate(); cardTimer = nil
    }
    /// Shared by review completion and the trip responder's early transition.
    func goCovert() { host?.armingGoCovert() }
}
