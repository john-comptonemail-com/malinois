// Arming progression owned by MonitoringArmingFlow.
import Foundation
import AVFoundation
import LocalAuthentication

extension MonitoringArmingFlow {

    /// The Guided Access step's Start countdown (item 131). Before a new install's first arm, before its first arm
    /// under Guided Access, before any install's first arm on 1.8.1 or later (the Voice Control part, item 144 (e)),
    /// before any install's first arm under Guided Access on 1.11 or later (the Side Button part, item 153) and on 1.17 or
    /// later (the "Emergency calls and alarms" part, BACKLOG 290's W1), and before
    /// a new install's first arm on 1.13 or later (the "No one can delete an entry" part, item 240), the
    /// one-time screen comes first (`firstArmBriefing`) and its button starts the countdown; otherwise the
    /// countdown starts at once, as before. The automatic re-arm after a crash calls the
    /// countdown directly and never comes here, so it never waits for a tap.
    func startCountdownTapped() {
        guard state == .guidedAccessCheck else { return }
        // ADR 0101 (the owner, 2026-11-17): while the event log can't be saved, Start countdown asks once more, "Arm
        // anyway"; the answer comes back through `armAnyway`. The automatic re-arm never comes here.
        if asksArmAnyway() {
            armAnywayAsked = true
            return
        }
        refreshGuidedAccess()
        let parts = FirstArmBriefing.partsDue(ownerStarted: !armWasAutoRecovered, guidedAccessOn: guidedAccessEnabled,
                                              disarmAcknowledged: OnboardingState.acknowledgedDisarmBriefing,
                                              guidedAccessAcknowledged: OnboardingState.acknowledgedGuidedAccessBriefing,
                                              voiceControlAcknowledged: OnboardingState.acknowledgedVoiceControlBriefing,
                                              sideButtonAcknowledged: OnboardingState.acknowledgedSideButtonBriefing,
                                              noDeleteAcknowledged: OnboardingState.acknowledgedNoDeleteBriefing,
                                              emergencyCallsAcknowledged: OnboardingState.acknowledgedEmergencyCallsBriefing)
        guard !parts.isEmpty else { confirmGuidedAccessAndStartGrace(); return }
        firstArmBriefing = parts
    }

    /// Whether this arm asks "Arm anyway" now: the event log can't be read, or its last save failed, the ARM tap's own try
    /// (full-15) or a later one, waited for a moment where it has not ended yet; never again once answered in this arm.
    private func asksArmAnyway() -> Bool {
        guard !logRiskAcceptedThisArm else { return false }
        return ArmCheck.asksArmAnyway(logUnreadable: eventStore.loadFailed,
                                      logNotSaving: eventStore.lastSaveFailed(waitingAtMost: Self.armSaveWait))
    }

    /// The second tap, "Arm anyway" (ADR 0101; the owner, 2026-11-17): the owner arms knowing the event log can't be
    /// saved. Start countdown's path goes on from where it asked, the one-time screen first when it is due, and the
    /// question is not asked again in this arm.
    func armAnyway() {
        armAnywayAsked = false
        guard state == .guidedAccessCheck else { return }
        logRiskAcceptedThisArm = true
        startCountdownTapped()
    }

    /// The screen's "I understand": what it showed is acknowledged for good, and the countdown starts through the
    /// same gate as Start countdown, so "Require Guided Access" still holds if Guided Access ended meanwhile.
    func acknowledgeFirstArmBriefing() {
        guard let parts = firstArmBriefing else { return }
        if parts.disarm { OnboardingState.acknowledgedDisarmBriefing = true }
        if parts.guidedAccess { OnboardingState.acknowledgedGuidedAccessBriefing = true }
        if parts.voiceControl { OnboardingState.acknowledgedVoiceControlBriefing = true }
        if parts.sideButton { OnboardingState.acknowledgedSideButtonBriefing = true }
        if parts.noDelete { OnboardingState.acknowledgedNoDeleteBriefing = true }
        if parts.emergencyCalls { OnboardingState.acknowledgedEmergencyCallsBriefing = true }
        firstArmBriefing = nil
        guard state == .guidedAccessCheck else { return }
        // A log failure that began while the screen was up asks "Arm anyway" first, as Start countdown does
        // (gpt-6.2-astra-m.8), once the screen has gone (`firstArmBriefingDismissed`: gemini-4-neon-m2.7); its answer
        // comes back through `armAnyway`, which finds the screen acknowledged.
        if asksArmAnyway() {
            armAnywayOwedAfterBriefing = true
            return
        }
        confirmGuidedAccessAndStartGrace()
    }

    /// The first-arm screen has gone: "Arm anyway", owed by its "I understand", is asked now (gemini-4-neon-m2.7).
    func firstArmBriefingDismissed() {
        guard armAnywayOwedAfterBriefing else { return }
        armAnywayOwedAfterBriefing = false
        guard state == .guidedAccessCheck else { return }
        armAnywayAsked = true
    }

    /// The screen appeared or went away: the arming flow's hold on auto-lock follows it (`keepsDeviceAwake`), and its
    /// minute without a touch starts afresh or ends.
    func firstArmBriefingDidChange() {
        refreshIdleTimer()
        firstArmBriefingTimer?.invalidate()
        firstArmBriefingTimer = nil
        guard firstArmBriefing != nil else { return }
        firstArmBriefingLastTouch = Date()
        waitForFirstArmBriefingTouch(timing.firstArmBriefingTimeout)
    }

    /// A touch on the screen, a scroll or a tap: the minute starts afresh. Only a date moves, so a scroll's stream of
    /// touches costs nothing; the wait reads it when it ends.
    func noteFirstArmBriefingActivity() {
        firstArmBriefingLastTouch = Date()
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

    /// The minute without a touch ran out: the arm is cancelled back to Home, disarmed, with the parts still due
    /// (nothing was acknowledged) and no record (the countdown never started). A screen gone meanwhile, or a touch
    /// inside the minute, ends or extends the wait instead.
    private func firstArmBriefingWaitEnded() {
        guard firstArmBriefing != nil, state == .guidedAccessCheck else { return }
        let idle = Date().timeIntervalSince(firstArmBriefingLastTouch)
        guard idle >= timing.firstArmBriefingTimeout else {
            waitForFirstArmBriefingTouch(timing.firstArmBriefingTimeout - idle)
            return
        }
        firstArmBriefing = nil
        cancelArming()
    }
}
