// Arming progression owned by MonitoringArmingFlow.
import Foundation
import AVFoundation
import LocalAuthentication

extension MonitoringArmingFlow {

    func beginArming(origin: ArmOrigin = .ownerTap) {
        // Asked before anything below is stopped or cleared. Never with an unresolved entitlement — the session takes its Pro
        // answer once, and would be permanently degraded for no reason the owner can see. The UI disables the control
        // while this is true; the guard is here so no other caller can route around it.
        guard session.refusalToBegin(proKnown: !armingBlockedByEntitlementCheck) == nil else { return }
        // Defensive: `handleTrip` checks `dryRunActive` BEFORE the armed guard, so a dry run
        // that somehow outlived its sheet would silently swallow every tamper. The sheet's
        // `onDisappear` is what normally ends it — this makes the engine's own invariant
        // ("never armed while dry-running") hold without relying on UI modality.
        if dryRunActive { stopDryRun() }
        firstArmBriefing = nil   // a screen left from an earlier arm never shows on this one (item 131)
        logRiskAcceptedThisArm = false   // "Arm anyway" answers for one arm (ADR 0101)
        armAnywayOwedAfterBriefing = false
        armAnywayAsked = false
        host?.armingPrepareWatch(origin: origin)
        // First arm only (BACKLOG 68): waive the Guided Access requirement for a brand-new
        // user's very first arm, automatically and logged, so nothing stands between install and
        // seeing the app work. `liftGuidedAccessRequirementForThisArm` no-ops if Guided Access is
        // already on (not blocked), so this never fires a spurious lift.
        if Self.shouldAutoLiftGuidedAccessOnFirstArm(hasArmedOnce: OnboardingState.hasArmedOnce,
                                                     requireGuidedAccess: settings.requireGuidedAccess,
                                                     guidedAccessOn: guidedAccessEnabled) {
            liftGuidedAccessRequirementForThisArm()
        }
        host?.armingPresentGuidedAccessCheck(origin: origin)
        host?.armingMoveCompleted(.begin)
    }

    /// Pure (unit-tested). Arming is blocked only when the owner asked for the requirement
    /// *and* Guided Access is off *and* the requirement wasn't lifted for this one arm.
    /// Deliberately not consulted by crash recovery — see `reArmAfterRecovery`.
    nonisolated static func armingBlocked(requireGuidedAccess: Bool, guidedAccessOn: Bool,
                                          liftedThisArm: Bool = false) -> Bool {
        requireGuidedAccess && !liftedThisArm && !guidedAccessOn
    }

    /// Pure (unit-tested; BACKLOG 68, owner ruling 2026-09-04). The FIRST arm on a fresh install
    /// auto-applies the one-arm Guided Access lift, so a brand-new user reaches the grace
    /// countdown with no extra tap and no accessibility setup. Only the first arm, and only when
    /// the requirement would actually block (it is on and Guided Access is off) — so a user who
    /// has already turned Guided Access on gets no spurious lift and no `gaLifted` record. Every
    /// later arm enforces the requirement; the post-session nudge teaches Guided Access with
    /// context. The lift is logged like a manual one, so the first session's log is honest about
    /// having run without the requirement.
    nonisolated static func shouldAutoLiftGuidedAccessOnFirstArm(hasArmedOnce: Bool,
                                                                 requireGuidedAccess: Bool,
                                                                 guidedAccessOn: Bool) -> Bool {
        !hasArmedOnce && armingBlocked(requireGuidedAccess: requireGuidedAccess, guidedAccessOn: guidedAccessOn)
    }

    func liftGuidedAccessRequirementForThisArm() {
        guard armingBlockedByGuidedAccess else { return }
        host?.armingSetGuidedAccessLift(true)
        if !unconsumedLiftLogged {
            unconsumedLiftLogged = true
            host?.armingLogStateChange("gaLifted")
        }
    }

    /// Expires an unused lift — called when the arming screen goes away. A disarm ends it with the attempt it was for.
    func clearGuidedAccessLift() {
        host?.armingSetGuidedAccessLift(false)
    }

    /// Whether arming must wait for the entitlement check to finish.
    ///
    /// `beginArming` snapshots `armedPro` for the whole session, and `status` starts `.free`
    /// while StoreKit resolves. Arming inside that window silently produced a session with no
    /// Sound, no Vision, no multi-cam and short clips — for its entire duration, even though
    /// entitlement resolved milliseconds later. Nothing said so; the owner had paid for
    /// features that simply did not run.
    ///
    /// Pure so the rule is pinned rather than implied by a view modifier. The wait is short: while
    /// every install has Pro the check does not wait for StoreKit (see `ProEntitlements.refresh`), and
    /// ARM is greyed until it has answered. Home names no Pro meanwhile (ADR 0128).
    nonisolated static func armingBlockedByEntitlementCheck(entitlementResolved: Bool) -> Bool {
        !entitlementResolved
    }

    /// Step 2: the user confirmed the Guided Access coaching and wants to proceed to the
    /// grace countdown. Guided Access is recommended by default; if the owner has turned on
    /// "Require Guided Access", arming refuses while it's off.
    func confirmGuidedAccessAndStartGrace() {
        guard session.refusalToStartCountdown == nil else { return }   // a second tap, or a late one
        refreshGuidedAccess()
        guard !armingBlockedByGuidedAccess else { return }
        beginGraceCountdown()
    }

    /// The grace countdown itself, with no Guided Access gate. Crash recovery uses this
    /// directly: if the app died and Guided Access ended with it, refusing to re-arm would
    /// leave the device silently **unprotected** — the exact failure F-12 exists to prevent.
    /// Re-protecting on a weaker footing beats not re-protecting at all; the arming screen
    /// still shows that Guided Access is off.
    func beginGraceCountdown() {
        // Re-sample the siren volume here, entering the grace step — this is the screen
        // that actually renders the low-volume warning, and it comes right after the
        // coaching that tells the user to turn the volume up, so the warning reflects the
        // volume as of *now* rather than back at beginArming (V-06).
        guard session.refusalToStartCountdown == nil else { return }
        refreshSirenVolumeWarning()
        startGraceCountdown()
    }

    func startGraceCountdown() {
        let total = max(0, settings.gracePeriodSeconds)
        let deadline = Date().addingTimeInterval(Double(total))
        guard host?.armingStartCountdown(endsAt: deadline) == true else { return }
        graceRemaining = total
        countDown(to: deadline)
        host?.armingMoveCompleted(.startCountdown)
    }

    /// The countdown's timer, to `deadline`; in place of one to another end, where a return has moved it.
    private func countDown(to deadline: Date) {
        graceTimer?.invalidate()
        // Wall-clock driven, and scheduled in `.common` run-loop modes. The old version
        // decremented once per tick in `.default` mode — so a single missed tick (a
        // first-run main-thread hitch, or the run loop entering an animation/tracking mode
        // where `.default` timers pause) FROZE the number, the "stalls at N for ~10s" bug.
        // Deriving the number from real elapsed time makes a delayed tick self-correct, and
        // `.common` mode keeps it firing through UI animation. Ticks faster (0.2s) so it
        // recovers promptly. (Calibration was already wall-clock based, so it never stalled.)
        graceTimer = Timer.commonMode(interval: 0.2, repeats: true) { [weak self] in
            guard let self, let host = self.host, self.graceEndsAt == deadline else { return }   // this countdown's tick
            let lifetime = FiniteWorkLifetime(owner: host)
            defer { lifetime.keepAlive() }
            let now = Date()
            let remaining = deadline.timeIntervalSince(now)
            let shown = max(0, Int(remaining.rounded(.up)))
            // Each second the countdown shows, the siren's low-volume warning follows the volume, turned up or
            // down meanwhile (BACKLOG item 247's D5); it was sampled once, at the countdown's start.
            if shown != self.graceRemaining { self.refreshSirenVolumeWarning() }
            self.graceRemaining = shown
            if remaining <= 0 { self.startCalibration(after: deadline, now: now) }
        }
    }

    /// Malinois has left the screen (iOS's background; Control Centre or a banner is none). Before the sensors run it neither calibrates nor goes
    /// live there: iOS stops it within seconds, and the phone would count as armed with nothing watching (BACKLOG 290, stage 7).
    /// A countdown's timer goes on, refused until the return. Answers whether this is a departure: iOS can say it twice before Malinois was in front
    /// again, as where the phone is woken and locked, and that is one time away.
    func leaveTheScreen(at now: Date = Date()) -> Bool {
        guard host?.armingLeave(at: now) == true else { return false }
        if let calibrationTimer {
            calibrationTimer.invalidate()
            self.calibrationTimer = nil
            host?.armingAbandonMonitorCalibration()
        }
        host?.armingMoveCompleted(.leave)
        return true
    }

    /// Back on the screen: a countdown with time left goes on, to the end it had or to where that was moved. After one that is over, or a calibration that was left, an
    /// automatic re-arm calibrates now, from the beginning, and an arm the owner started ends as at a Cancel, with an entry of its own.
    func comeBackToTheScreen(at now: Date = Date()) {
        let end = graceEndsAt
        guard let found = host?.armingComeBack(at: now) else { return }
        host?.armingMoveCompleted(.comeBack)
        switch found {
        case .countsDown:
            if let moved = graceEndsAt, moved != end { countDown(to: moved) }
        case .calibrates(let deadline):
            startCalibration(after: deadline, now: now)
        case .stops:
            host?.armingRecordThatItStaysDisarmed()   // before its mark goes: a stop between the two is said twice, never not at all
            disarm()
        }
    }

    /// The countdown to `deadline` is over at `now`. Refused, nothing changes, its timer included.
    func startCalibration(after deadline: Date, now: Date) {
        guard let run = host?.armingStartCalibrating(after: deadline, now: now) else { return }
        graceTimer?.invalidate(); graceTimer = nil
        // Guided Access read again as calibration starts: a change whose notice never came shows on "Calibrating
        // sensors…" (BACKLOG 276's feature 5, the design's 4.4; f5d13).
        refreshGuidedAccess()
        calibrationProgress = 0
        host?.armingBeginMonitorCalibration()
        let clock = ContinuousClock(), start = clock.now   // real seconds: a clock set forward cuts no calibration short
        calibrationTimer?.invalidate()
        calibrationTimer = Timer.commonMode(interval: 0.1, repeats: true) { [weak self] in
            // Each tick acts for its own run, still calibrating, and one finishes it (item 129, F2).
            guard let self, let host = self.host, self.session.isCalibrating(run: run) else { return }
            let lifetime = FiniteWorkLifetime(owner: host)
            defer { lifetime.keepAlive() }
            let elapsed = (clock.now - start) / .seconds(1)
            self.calibrationProgress = min(1, elapsed / self.calibrationDuration)
            if elapsed >= self.calibrationDuration { self.finishCalibrationAndArm(run: run) }
        }
        host?.armingMoveCompleted(.startCalibrating)
    }

    /// The calibration `run` is over: its last readings, then live. Asked before the readings end; what follows is one step.
    func finishCalibrationAndArm(run: Int) {
        guard session.refusalToGoLive(run: run) == nil else { return }
        calibrationTimer?.invalidate(); calibrationTimer = nil
        host?.armingFinishMonitorCalibration()
        // And again just before the sensors start, which is before the card appears (the design's 4.4; f5d13).
        refreshGuidedAccess()
        // Start watching NOW, before the review — the "calibration complete" screen
        // is for the owner's benefit and must not be an unprotected gap. The sensors
        // run during the review; a tamper is handled (handleTrip allows it, and
        // its answer goes covert first — `startAnswer`). With no tamper, the screen goes
        // covert after the card's dwell (`timing.calibrationReview`, 6 s). The review card
        // shows no Cancel button, so the covert step
        // isn't user-cancellable — but `goCovert` asks for the card, which makes it a
        // no-op if a disarm arrives from any path meanwhile.
        host?.armingStartWatching(run: run)
        host?.armingMoveCompleted(.goLive)
        // The disarm stops it, and no second card comes before one.
        cardTimer = Timer.commonMode(interval: timing.calibrationReview, repeats: false) { [weak self] in
            guard let self, let host = self.host else { return }
            let lifetime = FiniteWorkLifetime(owner: host)
            defer { lifetime.keepAlive() }
            self.goCovert()
        }
    }

    /// Abort the arming flow before the sensors run, without needing the PIN: the Guided Access check, the countdown or
    /// calibrating. Once they run (the "Calibrated" card, then the armed screen) the armed session is live and only the
    /// PIN ends it (ADR 0089, amended; BACKLOG item 247's fable-b3 and item 140's A4: the card was let through, though
    /// no screen offers Cancel there).
    func cancelArming() {
        guard sessionPhase == .guidedAccessCheck || sessionPhase == .countdown || sessionPhase == .calibrating else { return }
        // A crash-recovery re-arm is NOT user-initiated: cancelling it must require the
        // PIN, or a thief who caused the crash just taps "Cancel" to undo the auto
        // re-protection (R-04). The UI routes the cancel through PINEntryView → disarm().
        guard !armWasAutoRecovered else { return }
        // A countdown the owner started and someone cancelled: on the record (review 3, R3.2).
        // Cancelling needs no PIN — unlike a disarm — and used to leave nothing; the owner who
        // watched the countdown start and walked away believed the phone was armed. Pushed to
        // the owner's other devices on Pro through the disarm alert (`disarmSignalWanted`).
        if state == .arming || state == .calibrating { recordCancelledCountdown() }
        disarm()
    }

    /// A cancelled countdown on the record, since 1.17 the first five of a run each on their own (`cancelsToldEach`), then one
    /// record per run (item 169's codex-1): ARM then Cancel needs no PIN, and
    /// each cancel used to add a status record and raise an alert, so a hundred cancels pushed the oldest status records
    /// out of the log, those not yet uploaded with them. A cancel within `cancelRunGap` of the run's last, with no watch
    /// live since, counts on the run's record instead: no new record, no new alert. The run is kept on disk
    /// (`cancelRunKey`), so a relaunch continues it; a watch going live ends it. A cancel that counts on the run's record
    /// has no journal line of its own, so it waits up to `cancelWriteWait` for the log's write (item 170's codex-2): on
    /// disk when the cancel returns if the queue is through by then; if not (a clip being stored ahead of it), the write
    /// lands after, and a kill before it loses this cancel's count (item 172's codex-1). The count stays on this phone,
    /// iCloud and the other devices keeping the run's first cancel (item 170's codex-1, the owner's (c)), and since 1.14
    /// any cancel a minute or more after the last they were told of, which is a record of its own (item 258's mythos-6:
    /// a bystander's cancel after the owner's own new countdown). So is the first after the run's record has been read: counted on that
    /// one it would be told nowhere, not on Home either (ADR 0125).
    private func recordCancelledCountdown(now: Date = Date()) {
        recordInARun("armingCancelled", key: Self.cancelRunKey, toldAgainAfter: Self.cancelToldGap, now: now)
    }

    /// "Arming did not complete": Malinois was closed during the owner's countdown, and has started again. None of it needs the PIN, so these make a run as
    /// cancelled countdowns do, and of their own: the first five each have an entry, and later ones count on the last of those until it has been
    /// read (BACKLOG 290). No other device is told of any, so none has to be an entry again after a minute. One that ends a departure with a record
    /// is an entry too, right after that record, where Home looks for the departure's end (ADR 0125); of those there are five in a run at most.
    func recordUnfinishedCountdown(now: Date = Date()) {
        recordInARun("armingInterrupted", key: Self.unfinishedRunKey, toldAgainAfter: nil, now: now) { [eventStore] last in
            !eventStore.events.prefix { $0.id != last }.contains {
                $0.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue && !$0.isMirrored
            }
        }
    }

    /// One more of a run of `kind`, kept under `key`: an entry, or one more on the run's last (`recordCancelledCountdown`), where that `mayCount` it.
    private func recordInARun(_ kind: String, key: String, toldAgainAfter: TimeInterval?, now: Date, mayCount: (UUID) -> Bool = { _ in true }) {
        guard let host else { return }
        let defaults = UserDefaults.standard
        let run = defaults.dictionary(forKey: key)
        // One dated before the run's last (the clock moved back) starts a run of its own (codex-6), as one long after it does.
        let goesOn = (run?["last"] as? TimeInterval).map { last in
            now.timeIntervalSince1970 >= last && now.timeIntervalSince1970 - last < Self.cancelRunGap
        } ?? false
        // How many of the run have had a record of their own: a run that 1.16 kept says nothing of it, and had one.
        let ownRecords = goesOn ? min(max(run?["count"] as? Int ?? 1, 1), Self.cancelsToldEach) : 0
        if let run, ownRecords == Self.cancelsToldEach,
           let id = (run["record"] as? String).flatMap(UUID.init(uuidString:)),
           var record = eventStore.events.first(where: { $0.id == id }), !eventStore.hasBeenSeen(id), mayCount(id) {
            // The last cancel the other devices were told of: the run's own, or its record's time before 1.14 kept it;
            // a minute or more after it, this cancel is told of too, as a record of its own (item 258's mythos-6).
            let told = (run["told"] as? TimeInterval) ?? record.startDate.timeIntervalSince1970
            if now.timeIntervalSince1970 - told < toldAgainAfter ?? .infinity {
                record.cancelCount = min(record.cancelCount ?? 1, Int.max - 1) + 1   // a damaged count stays at the largest
                record.endDate = now
                eventStore.update(record)
                eventStore.waitForQueuedWrites(atMost: Self.cancelWriteWait)   // no journal line of its own (codex-2)
                defaults.set(["record": id.uuidString, "last": now.timeIntervalSince1970, "told": told, "count": ownRecords], forKey: key)
                return
            }
        }
        let record = host.armingLogStateChange(kind)
        defaults.set(["record": record.id.uuidString, "last": now.timeIntervalSince1970, "told": now.timeIntervalSince1970,
                      "count": min(ownRecords + 1, Self.cancelsToldEach)], forKey: key)
    }
}
