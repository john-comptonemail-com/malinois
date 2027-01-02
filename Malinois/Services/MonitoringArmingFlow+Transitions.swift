// Arming progression owned by MonitoringArmingFlow.
import Foundation
import AVFoundation
import LocalAuthentication

extension MonitoringArmingFlow {

    func beginArming(origin: ArmOrigin = .ownerTap) {
        // An arm writes over what an earlier run left, so the start reads that first. It may owe a re-arm, which then goes first.
        guard host?.armingStartHasLooked() != false else { return }
        // Asked before anything below is stopped or cleared: an arm that is under way goes on as it is.
        guard session.refusalToBegin == nil else { return }
        // Defensive: `handleTrip` checks `dryRunActive` BEFORE the armed guard, so a dry run
        // that somehow outlived its sheet would silently swallow every tamper. The sheet's
        // `onDisappear` is what normally ends it — this makes the engine's own invariant
        // ("never armed while dry-running") hold without relying on UI modality.
        if dryRunActive { stopDryRun() }
        firstArmBriefing = nil   // a screen left from an earlier arm never shows on this one
        risksAccepted = .init()   // "Arm anyway" answers for one arm (ADR 0101)
        armAnywayIsOwed = false
        armAnywayAsked = false
        host?.armingPrepareWatch(origin: origin)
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

    func liftGuidedAccessRequirementForThisArm() {
        guard armingBlockedByGuidedAccess else { return }
        host?.armingSetGuidedAccessLift(true)
        if !unconsumedLiftLogged {
            unconsumedLiftLogged = true
            host?.armingLogStateChange(.fixed(.gaLifted))
        }
    }

    /// Expires an unused lift — called when the arming screen goes away. A disarm ends it with the attempt it was for.
    func clearGuidedAccessLift() {
        host?.armingSetGuidedAccessLift(false)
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
    /// leave the device silently **unprotected** — the failure the automatic re-arm exists to prevent.
    /// Re-protecting on a weaker footing beats not re-protecting at all; the arming screen
    /// still shows that Guided Access is off.
    func beginGraceCountdown() {
        // Re-sample the siren volume here, entering the grace step — this is the screen
        // that actually renders the low-volume warning, and it comes right after the
        // coaching that tells the user to turn the volume up, so the warning reflects the
        // volume as of *now* rather than back at beginArming.
        guard session.refusalToStartCountdown == nil else { return }
        refreshSirenVolumeWarning()
        startGraceCountdown()
    }

    func startGraceCountdown() {
        guard let host else { return }
        let total = max(0, settings.gracePeriodSeconds)
        let deadline = host.armingLapseNow + .seconds(total)
        guard host.armingStartCountdown(endsAt: deadline) else { return }
        graceRemaining = total
        countDown(to: deadline)
        host.armingMoveCompleted(.startCountdown)
    }

    /// The countdown's timer, to `deadline`, on the clock that no setting moves. It goes on while Malinois is off the screen, refused until the return.
    private func countDown(to deadline: ContinuousClock.Instant) {
        graceTimer?.invalidate()
        // Driven by a clock, and scheduled in `.common` run-loop modes. The old version
        // decremented once per tick in `.default` mode — so a single missed tick (a
        // first-run main-thread hitch, or the run loop entering an animation/tracking mode
        // where `.default` timers pause) FROZE the number, the "stalls at N for ~10s" bug.
        // Deriving the number from real elapsed time makes a delayed tick self-correct, and
        // `.common` mode keeps it firing through UI animation. Ticks faster (0.2s) so it
        // recovers promptly.
        graceTimer = Timer.commonMode(interval: 0.2, repeats: true) { [weak self] in
            guard let self, let host = self.host, self.graceEndsAt == deadline else { return }   // this countdown's tick
            let lifetime = FiniteWorkLifetime(owner: host)
            defer { lifetime.keepAlive() }
            let remaining = (deadline - host.armingLapseNow) / .seconds(1)
            let shown = max(0, Int(remaining.rounded(.up)))
            // Each second the countdown shows, the siren's low-volume warning follows the volume, turned up or
            // down meanwhile; it was sampled once, at the countdown's start.
            if shown != self.graceRemaining { self.refreshSirenVolumeWarning() }
            self.graceRemaining = shown
            if remaining <= 0 { self.startCalibration(after: deadline) }
        }
    }

    /// Malinois has left the screen (iOS's background; Control Centre or a banner is none). Before the sensors run it neither calibrates nor goes
    /// live there: iOS stops it within seconds, and the phone would count as armed with nothing watching.
    /// A countdown's timer goes on, refused until the return. Answers whether this is a departure: iOS can say it twice before Malinois was in front
    /// again, as where the phone is woken and locked, and that is one time away.
    func leaveTheScreen() -> Bool {
        guard host?.armingLeave() == true else { return false }
        if let calibrationTimer {
            calibrationTimer.invalidate()
            self.calibrationTimer = nil
            host?.armingAbandonMonitorCalibration()
        }
        host?.armingMoveCompleted(.leave)
        return true
    }

    /// Back on the screen: a countdown with time left goes on, to the end it had. After one that is over, or a calibration that was left, an
    /// automatic re-arm calibrates now, from the beginning, and an arm the owner started ends as at a Cancel, with an entry of its own.
    func comeBackToTheScreen() {
        guard let found = host?.armingComeBack() else { return }
        host?.armingMoveCompleted(.comeBack)
        switch found {
        case .countsDown:
            break   // its timer never stopped
        case .calibrates(let deadline):
            startCalibration(after: deadline)
        case .stops:
            host?.armingRecordThatItStaysDisarmed()   // before its mark goes: a stop between the two is said twice, never not at all
            disarm()
        }
    }

    /// The countdown to `deadline` is over. Refused, nothing changes, its timer included.
    func startCalibration(after deadline: ContinuousClock.Instant) {
        guard let run = host?.armingStartCalibrating(after: deadline) else { return }
        graceTimer?.invalidate(); graceTimer = nil
        // Guided Access read again as calibration starts: a change whose notice never came shows on "Calibrating
        // sensors…".
        refreshGuidedAccess()
        calibrationProgress = 0
        host?.armingBeginMonitorCalibration()
        let clock = ContinuousClock(), start = clock.now   // real seconds: a clock set forward cuts no calibration short
        calibrationTimer?.invalidate()
        calibrationTimer = Timer.commonMode(interval: 0.1, repeats: true) { [weak self] in
            // Each tick acts for its own run, still calibrating, and one finishes it.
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
        // And again just before the sensors start, which is before the card appears.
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
    /// PIN ends it (ADR 0089, amended; the card was let through, though
    /// no screen offers Cancel there).
    func cancelArming() {
        guard sessionPhase == .guidedAccessCheck || sessionPhase == .countdown || sessionPhase == .calibrating else { return }
        // A crash-recovery re-arm is NOT user-initiated: cancelling it must require the
        // PIN, or a thief who caused the crash just taps "Cancel" to undo the auto
        // re-protection. The UI routes the cancel through PINEntryView → disarm().
        guard !armWasAutoRecovered else { return }
        // A countdown the owner started and someone cancelled: on the record.
        // Cancelling needs no PIN — unlike a disarm — and used to leave nothing; the owner who
        // watched the countdown start and walked away believed the phone was armed. Pushed to
        // the owner's other devices through the disarm alert (`disarmSignalWanted`).
        if state == .arming || state == .calibrating { recordCancelledCountdown() }
        disarm()
    }

    /// A cancelled countdown on the record, since 1.17 the first five of a run each on their own (`cancelsToldEach`), then one
    /// record per run: ARM then Cancel needs no PIN, and
    /// each cancel used to add a status record and raise an alert, so a hundred cancels pushed the oldest status records
    /// out of the log, those not yet uploaded with them. A cancel within `cancelRunGap` of the run's last, with no watch
    /// live since, counts on the run's record instead: no new record, no new alert. The run is kept on disk
    /// (`cancelRunKey`), so a relaunch continues it; a watch going live ends it. A cancel that counts on the run's record
    /// has no journal line of its own, so it waits up to `cancelWriteWait` for the log's write: on
    /// disk when the cancel returns if the queue is through by then; if not (a clip being stored ahead of it), the write
    /// lands after, and a kill before it loses this cancel's count. The count stays on this phone,
    /// iCloud and the other devices keeping the run's first cancel, and since 1.14
    /// any cancel a minute or more after the last they were told of, which is a record of its own
    /// (a bystander's cancel after the owner's own new countdown). So is the first after the run's record has been read: counted on
    /// that one it would be told nowhere, not on Home either (ADR 0125).
    private func recordCancelledCountdown(now: Date = Date()) {
        recordInARun(.armingCancelled, key: Self.cancelRunKey, toldAgainAfter: Self.cancelToldGap, now: now)
    }

    /// "Arming did not complete": Malinois was closed during the owner's countdown, or on "Before you arm" before it, and has started again. None of it needs the
    /// PIN, so these make a run as cancelled countdowns do, and of their own: the first five each have an entry, and later ones count on the last of those until
    /// it has been read. No other device is told of any, so none has to be an entry again after a minute. One that ends a departure with a record
    /// is an entry too, right after that record, where Home looks for the departure's end (ADR 0125); of those there are five in a run at most.
    func recordUnfinishedCountdown(now: Date = Date()) {
        recordInARun(.armingInterrupted, key: Self.unfinishedRunKey, toldAgainAfter: nil, now: now) { [eventStore] last in
            !eventStore.events.prefix { $0.id != last }.contains {
                $0.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue && !$0.isMirrored
            }
        }
    }

    /// One more of a run of `kind`, kept under `key`: an entry, or one more on the run's last (`recordCancelledCountdown`), where that `mayCount` it.
    private func recordInARun(_ kind: StatusKind.Fixed, key: String, toldAgainAfter: TimeInterval?, now: Date, mayCount: (UUID) -> Bool = { _ in true }) {
        guard let host else { return }
        let defaults = UserDefaults.standard
        let run = defaults.dictionary(forKey: key)
        // One dated before the run's last (the clock moved back) starts a run of its own, as one long after it does.
        let goesOn = (run?["last"] as? TimeInterval).map { last in
            now.timeIntervalSince1970 >= last && now.timeIntervalSince1970 - last < Self.cancelRunGap
        } ?? false
        // How many of the run have had a record of their own: a run that 1.16 kept says nothing of it, and had one.
        let ownRecords = goesOn ? min(max(run?["count"] as? Int ?? 1, 1), Self.cancelsToldEach) : 0
        if let run, ownRecords == Self.cancelsToldEach,
           let id = (run["record"] as? String).flatMap(UUID.init(uuidString:)),
           var record = eventStore.events.first(where: { $0.id == id && !$0.isMirrored }), !eventStore.hasBeenSeen(id), mayCount(id) {
            // The last cancel the other devices were told of: the run's own, or its record's time before 1.14 kept it;
            // a minute or more after it, this cancel is told of too, as a record of its own.
            let told = (run["told"] as? TimeInterval) ?? record.startDate.timeIntervalSince1970
            if now.timeIntervalSince1970 - told < toldAgainAfter ?? .infinity {
                record.cancelCount = min(record.cancelCount ?? 1, Int.max - 1) + 1   // a damaged count stays at the largest
                record.endDate = now
                eventStore.update(record)
                eventStore.waitForQueuedWrites(atMost: Self.cancelWriteWait)   // no journal line of its own
                defaults.set(["record": id.uuidString, "last": now.timeIntervalSince1970, "told": told, "count": ownRecords], forKey: key)
                return
            }
        }
        let record = host.armingLogStateChange(.fixed(kind))
        defaults.set(["record": record.id.uuidString, "last": now.timeIntervalSince1970, "told": now.timeIntervalSince1970,
                      "count": min(ownRecords + 1, Self.cancelsToldEach)], forKey: key)
    }
}
