// Arming progression owned by MonitoringArmingFlow.
import Foundation
import AVFoundation
import LocalAuthentication

extension MonitoringArmingFlow {

    /// The Guided Access step's Start countdown. Before a new install's first arm, before its first arm
    /// under Guided Access, before any install's first arm on 1.8.1 or later (the Voice Control part),
    /// before any install's first arm under Guided Access on 1.11 or later (the Side Button part) and on 1.17 or
    /// later (the "Emergency calls and alarms" part), and before
    /// a new install's first arm on 1.13 or later (the "No one can delete an entry" part), the
    /// one-time screen comes first (`firstArmBriefing`) and its button starts the countdown; otherwise the
    /// countdown starts at once, as before. The automatic re-arm after a crash calls the
    /// countdown directly and never comes here, so it never waits for a tap.
    func startCountdownTapped() {
        guard state == .guidedAccessCheck, !armAnywayIsOwed else { return }   // the question that is owed answers this tap
        startCountdown(isAnAnswer: false)
    }

    private func startCountdown(isAnAnswer: Bool) {
        // ADR 0101: while the event log can't be saved, or no PIN is taken after wrong ones, Start countdown asks once more, "Arm
        // anyway"; the answer comes back through `armAnyway`. The automatic re-arm never comes here.
        let new = risks(waitingAtMost: Self.armSaveWait).beyond(risksAccepted)
        guard new.isEmpty else {
            if isAnAnswer { askOnceTheQuestionHasGone() } else { host?.armingAskArmAnyway(about: new) }
            return
        }
        let parts = briefingPartsDueNow()
        guard !parts.isEmpty else { confirmGuidedAccessAndStartGrace(); return }
        host?.armingBriefingComesUp()
        firstArmBriefing = parts
    }

    /// The first arming screen had no touch for five minutes (ADR 0050): back to Home, disarmed, where the iPhone may sleep. No entry, as after its Cancel: nothing had begun
    /// yet. Not an automatic re-arm, which the PIN alone ends.
    func firstArmingScreenLeftUntouched() {
        guard state == .guidedAccessCheck, firstArmBriefing == nil, !armWasAutoRecovered else { return }
        cancelArming()
        host?.consumeEventLogOpenRequest()   // nobody is there: a tapped alert's log would come up by itself, with its question for a face
    }

    /// What "Arm anyway" has to be asked about, all of it at one moment: no PIN is taken for a time, so that nobody could disarm; the event log can't be read; its last
    /// save failed, the ARM tap's own try or a later one, waited for a moment where it has not ended yet.
    private func risks(waitingAtMost seconds: TimeInterval) -> ArmCheck.Risks {
        .init(minutesWithoutAPIN: ArmCheck.minutes(ofAWait: KeychainService.lockoutRemaining()), logUnreadable: eventStore.loadFailed,
              logNotSaving: eventStore.lastSaveFailed(waitingAtMost: seconds))
    }

    /// iOS loses a question that is asked in the same moment as the one before it goes (iOS 18.0 and 27.3).
    private func askOnceTheQuestionHasGone() {
        armAnywayIsOwed = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.5))
            self?.askWhatIsOwed()
        }
    }

    /// About what is there by now. Where nothing is left, nothing is asked, and nothing starts: that takes the owner's next tap.
    private func askWhatIsOwed() {
        guard armAnywayIsOwed else { return }
        armAnywayIsOwed = false
        guard state == .guidedAccessCheck, firstArmBriefing == nil else { return }
        let now = risks(waitingAtMost: Self.armSaveWait).beyond(risksAccepted)
        guard !now.isEmpty else { return }
        host?.armingAskArmAnyway(about: now)
    }

    /// The second tap, "Arm anyway" (ADR 0101): the owner arms knowing what the question said, and that alone is
    /// accepted. Start countdown's path goes on from where it asked, the one-time screen first when it is due, and what was
    /// answered is not asked again in this arm; what has come since is.
    func armAnyway() {
        armAnywayAsked = false
        guard state == .guidedAccessCheck, let host else { return }
        risksAccepted = risksAccepted.and(host.armingArmAnywayRisks)
        startCountdown(isAnAnswer: true)
    }

    /// Each second while the first arming screen is up. iOS never changes an open question's words, so one whose reasons are other ones by now goes, and is asked anew
    /// where any is left. Nothing starts by itself: that takes the owner's next tap.
    func lookAtTheArmAnywayQuestionAgain() {
        guard armAnywayAsked, state == .guidedAccessCheck, let shown = host?.armingArmAnywayRisks else { return }
        let now = risks(waitingAtMost: 0.05).beyond(risksAccepted)
        guard !now.hasTheReasons(of: shown) else { return }
        armAnywayAsked = false
        if !now.isEmpty { askOnceTheQuestionHasGone() }
    }

    /// The parts of "Before you arm" that are due, by Guided Access as it is at this moment.
    private func briefingPartsDueNow() -> FirstArmBriefing.Parts {
        refreshGuidedAccess()
        return FirstArmBriefing.partsDue(ownerStarted: !armWasAutoRecovered, guidedAccessOn: guidedAccessEnabled,
                                         disarmAcknowledged: OnboardingState.acknowledgedDisarmBriefing,
                                         guidedAccessAcknowledged: OnboardingState.acknowledgedGuidedAccessBriefing,
                                         voiceControlAcknowledged: OnboardingState.acknowledgedVoiceControlBriefing,
                                         sideButtonAcknowledged: OnboardingState.acknowledgedSideButtonBriefing,
                                         noDeleteAcknowledged: OnboardingState.acknowledgedNoDeleteBriefing,
                                         emergencyCallsAcknowledged: OnboardingState.acknowledgedEmergencyCallsBriefing)
    }

    /// The screen's "I understand": what it showed is acknowledged for good, and the countdown starts through the
    /// same gate as Start countdown, so "Require Guided Access" still holds if Guided Access ended meanwhile. Where Guided
    /// Access began while the screen was up, what is due under it, the emergency calls above all, comes first, in the same place.
    /// `shown`: the parts on the page that was tapped. A second tap on a page that is going doesn't answer the one that follows it.
    func acknowledgeFirstArmBriefing(shown: FirstArmBriefing.Parts? = nil) {
        guard let parts = firstArmBriefing, shown == nil || shown == parts else { return }
        if parts.disarm { OnboardingState.acknowledgedDisarmBriefing = true }
        if parts.guidedAccess { OnboardingState.acknowledgedGuidedAccessBriefing = true }
        if parts.voiceControl { OnboardingState.acknowledgedVoiceControlBriefing = true }
        if parts.sideButton { OnboardingState.acknowledgedSideButtonBriefing = true }
        if parts.noDelete { OnboardingState.acknowledgedNoDeleteBriefing = true }
        if parts.emergencyCalls { OnboardingState.acknowledgedEmergencyCallsBriefing = true }
        guard state == .guidedAccessCheck else { firstArmBriefing = nil; return }
        let more = briefingPartsDueNow()
        firstArmBriefing = more.isEmpty ? nil : more
        guard more.isEmpty else { return }
        // What came while the screen was up, a log failure above all, asks "Arm anyway" first, as Start countdown does,
        // once the screen has gone (`firstArmBriefingDismissed`); its answer
        // comes back through `armAnyway`, which finds the screen acknowledged.
        guard risks(waitingAtMost: Self.armSaveWait).beyond(risksAccepted).isEmpty else {
            armAnywayIsOwed = true
            return
        }
        confirmGuidedAccessAndStartGrace()
    }

    /// The first-arm screen has gone: "Arm anyway", owed by its "I understand", is asked now.
    func firstArmBriefingDismissed() { askWhatIsOwed() }

    /// The screen appeared or went away: the arming flow's hold on auto-lock follows it (`keepsDeviceAwake`), and its
    /// minute without a touch starts afresh or ends.
    func firstArmBriefingDidChange() {
        refreshIdleTimer()
        firstArmBriefingTimer?.invalidate()
        firstArmBriefingTimer = nil
        guard firstArmBriefing != nil else { return }
        noteFirstArmBriefingActivity()
        waitForFirstArmBriefingTouch(timing.firstArmBriefingTimeout)
    }

    /// A touch on the screen, a scroll or a tap: the minute starts afresh. Only a time moves, so a scroll's stream of
    /// touches costs nothing; the wait reads it when it ends. On the clock that no setting moves.
    func noteFirstArmBriefingActivity() {
        firstArmBriefingLastTouch = host?.armingLapseNow ?? ContinuousClock.now
    }

    /// Waits `interval`, then cancels the arm if the minute has passed without a touch, or waits what is left of it.
    /// A phone asleep meanwhile fires it late, and the idle time still counts from the last touch.
    private func waitForFirstArmBriefingTouch(_ interval: TimeInterval) {
        firstArmBriefingTimer = Timer.commonMode(interval: max(interval, 0.05), repeats: false) { [weak self] in
            guard let self, let host = self.host else { return }
            let lifetime = FiniteWorkLifetime(owner: host)
            defer { lifetime.keepAlive() }
            self.firstArmBriefingWaitEnded()
        }
    }

    /// The minute without a touch ran out: an entry says so, dated to the minute's end, and the arm is cancelled back to
    /// Home, disarmed, with the parts still due (nothing was acknowledged). A screen gone meanwhile, or a touch
    /// inside the minute, ends or extends the wait instead.
    private func firstArmBriefingWaitEnded() {
        guard firstArmBriefing != nil, state == .guidedAccessCheck, let host else { return }
        let over = host.armingLapseNow - firstArmBriefingLastTouch - .seconds(timing.firstArmBriefingTimeout)
        guard over >= .zero else {
            waitForFirstArmBriefingTouch(over / .seconds(-1))
            return
        }
        host.armingRecordThatItWasLeftUntouched(over)   // before the arm ends: a stop between the two is told twice, never not at all
        firstArmBriefing = nil
        cancelArming()
        host.consumeEventLogOpenRequest()   // nobody is there: a tapped alert's log would come up by itself, with its question for a face
    }
}
