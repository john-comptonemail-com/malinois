//
//  MonitoringEngine+Screen.swift
//  Malinois
//
//  Screen brightness, the idle timer, the covert screen, the boot stamp and the disarm entry's forwarding: moved
//  unchanged from MonitoringEngine.swift, which sat at the lint size
//  limit. Members the class needs elsewhere are internal; the stored state stays in the class.
//

import Foundation
import OSLog
import Combine
import UIKit
import AVFoundation
import UserNotifications

extension MonitoringEngine {
    /// The most lapses an armed session records, each with its alert and its "resumed" entry; the next writes one
    /// entry saying later ones are not.
    nonisolated static let maxLapseRecords = ResponseTable.departures   // of a run of countdowns; an armed session's are the table's to count

    /// Where the countdown's lapses are counted across countdowns: the run's count and when its last
    /// lapse came, saved as a cancelled countdown's run is (`cancelRunKey`), so a relaunch goes on with it; an armed
    /// session going live removes it.
    nonisolated static let countdownLapseRunKey = "com.malinois.arming.countdownLapseRun"

    /// A lapse before the sensors run (the countdown, or calibration before its card), under the cap of five that an armed
    /// session's lapses have (ADR 0115, decision 7 and its amendment of 2026-12-15): a run's first
    /// five are recorded, each with its alert, as before; the sixth writes one quiet entry saying later ones are not; later
    /// ones write and send nothing. The run goes on across countdowns, through a Cancel and an ARM tap and a relaunch, until
    /// an armed session goes live or a lapse comes ten minutes or more after the run's last, as a cancelled countdown's run
    /// does (`cancelRunGap`). Once that quiet entry has been read, the next lapse writes one again, so that Home and the log don't say nothing of
    /// a phone that stayed disarmed after its owner looked (ADR 0125). The lapse's number is saved before its record is written; the flag a relaunch reads is set
    /// only for a written record, so a kill during a lapse past the cap is recorded at the next launch
    /// ("armingInterrupted").
    func recordCountdownLapse(now: Date = Date()) {
        let defaults = UserDefaults.standard
        let number = Self.countdownLapseNumber(run: defaults.dictionary(forKey: Self.countdownLapseRunKey), now: now)
        defaults.set(["count": number, "last": now.timeIntervalSince1970], forKey: Self.countdownLapseRunKey)
        if number <= Self.maxLapseRecords {
            logInterruptedSession(cause: Self.backgroundInterruptionCause(guidedAccessOn: guidedAccessEnabled,
                                                                          duringCountdown: true))
            markTheDepartureRecorded()
        } else if number == Self.maxLapseRecords + 1 || lastCountdownCapWasSeen {
            logStateChange(.fixed(.countdownLapsesCapped))
        }
    }

    /// The departure's record speaks for a stop during it: marked so only where the record is on the storage. On a full iPhone it may not be, and the next
    /// start then says that monitoring stopped.
    func markTheDepartureRecorded() {
        if !eventStore.journalDegraded { saved.departureRecorded() }
    }

    /// Or it isn't in the log, as after a stop between the count and its entry: then the next one is due too.
    private var lastCountdownCapWasSeen: Bool {
        eventStore.events.first { $0.stateChange == Event.countdownLapsesCappedKind && !$0.isMirrored }.map { eventStore.hasBeenSeen($0.id) } ?? true
    }

    /// Malinois is back on the screen after such a lapse, and the arm it had begun goes no further: a quiet entry says that,
    /// and when. Where the lapse has no record, past the fifth of a run, its return has none either.
    func recordThatItStaysDisarmed() {
        let number = UserDefaults.standard.dictionary(forKey: Self.countdownLapseRunKey)?["count"] as? Int
        if (number ?? 1) <= Self.maxLapseRecords { logStateChange(.fixed(.stayedDisarmed)) }
    }

    /// Pure: a countdown lapse's number in its run, from the run saved before it: one more than the run's count when this
    /// lapse comes less than ten minutes after the run's last and not before it (a clock moved back starts a run of its
    /// own, as a cancel does), otherwise 1. A count past the cap goes no higher than one past the entry,
    /// so a run's saved number stays small however long it goes on.
    nonisolated static func countdownLapseNumber(run: [String: Any]?, now: Date) -> Int {
        guard let run, let count = run["count"] as? Int, let last = run["last"] as? TimeInterval,
              now.timeIntervalSince1970 >= last, now.timeIntervalSince1970 - last < cancelRunGap else { return 1 }
        return min(max(count, 0), maxLapseRecords + 1) + 1
    }

    /// The display's brightness, as the engine reads and sets it: the
    /// phone's, or in a Debug build a test's stand-in, since the Simulator's is inert (setting it does nothing, and it always
    /// reads 0.5).
    var displayBrightness: CGFloat {
        get {
            #if DEBUG
            if let displayForTesting { return displayForTesting.brightness }
            #endif
            return UIScreen.main.brightness
        }
        set {
            #if DEBUG
            if let displayForTesting { displayForTesting.brightness = newValue; return }
            #endif
            UIScreen.main.brightness = newValue
        }
    }

    /// Sets the display brightness from the current state — highest priority first:
    /// capture flash → disarm PIN entry → tamper alert → recording → covert black.
    func refreshBrightness() {
        // Covert enforcement belongs to the covert screen only. While disarmed, never force
        // brightness (don't black out Home) — and during grace/calibration the normal arming
        // UI is on screen: the countdown is the owner's cancel window, and blacking it
        // out defeats it. Found on device 2026-08-29, the first time the recovery countdown
        // appeared at cold launch: this used to gate on `state.isActive`, which includes
        // `.arming`, so the scene-activation refresh landed mid-countdown and applied the
        // ladder's black to the one screen the owner is supposed to read and cancel.
        guard Self.enforcesCovertBrightness(state), let previousBrightness else { return }
        let level = Self.brightnessLevel(captureFlash: captureFlash,
                                         padOpen: disarmEntryActive,
                                         alertActive: alertActive,
                                         recording: camera.isRecordingActive,
                                         previous: previousBrightness)
        // Another screen over Malinois, a call's too, is not turned dark: it has the owner's own level, as when it came (`handleScenePhase`), or an
        // alarm's where that is brighter. In front again Malinois's own is set.
        displayBrightness = isInFront ? level : max(level, Self.restoredBrightness(previous: previousBrightness))
    }

    /// Pure (unit-tested): which states the covert brightness ladder applies to — exactly the
    /// ones that render the covert screen. Everything else (Home, the arming flow) shows the
    /// normal UI at the owner's own brightness. Deliberately narrower than `isActive`, which
    /// exists for the app-switcher cover and answers a different question.
    nonisolated static func enforcesCovertBrightness(_ state: MonitoringState) -> Bool {
        SessionPhase(state: state, sensorsStarted: false).covert   // ADR 0089
    }

    /// Pure (unit-tested). The covert screen's brightness ladder. The `recording` rung is
    /// the 2.5.14 requirement: while any capture session is live the screen must never be
    /// fully dark, or the REC indicator would be invisible and the app "blank during
    /// recording". Only with the camera genuinely off does covert drop to true black.
    nonisolated static func brightnessLevel(captureFlash: Bool, padOpen: Bool,
                                            alertActive: Bool, recording: Bool,
                                            previous: CGFloat) -> CGFloat {
        if captureFlash { return 1.0 }
        if padOpen { return max(previous, 0.6) }
        if alertActive { return alertScreenBrightness }
        if recording { return recordingScreenBrightness }
        return 0
    }

    /// Whether Malinois is on screen, or about to be: iOS doesn't call it in the background.
    var isOnScreen: Bool {
        #if DEBUG
        if let said = Self.onScreenForTesting { return said }
        #endif
        return UIApplication.shared.applicationState != .background
    }

    #if DEBUG
    /// Test-only: the answer in place of iOS's, since the tests' own app is always on screen; nil asks iOS.
    static var onScreenForTesting: Bool?
    #endif

    /// Restores/re-applies covert brightness across app backgrounding, so a
    /// backgrounded-while-armed device isn't left globally dimmed (or, on return,
    /// bright). Called from RootView at iOS's notices that Malinois left the front and that it is back.
    func handleScenePhase(_ active: Bool) {
        sceneIsActive = active
        if !active { screenCovered() }   // unless it goes on to the background
        if active {
            // What this iPhone failed to keep, the event log's save, is tried again, armed or not, before any entry of this return's own
            // (ADR 0100's decision 6).
            tryAgain(TryAgain.onThisPhone)
            KeychainService.deleteAFinishedLockout()   // an old wait for wrong PINs, before the clock comes to it again
            seedCloudOwnershipIfReadable()
            // The start's own step, should its turn of the main loop not have come: a re-arm that is owed waits for that step, and
            // no screen would say that it does. Before the recovery, whose own sending would otherwise begin first, and the step would
            // read iCloud beside it instead of after it.
            doTheStartsStep()
            // A launch recovery still waiting runs before the passes below, which act on the
            // flags it reads (the owed re-arm, the lapse-logged flag), and were written when it
            // always ran inside `init`, before them. Cleared first, the lapse flag made the
            // recovery record the same lapse twice. The app on screen ends its wait, as the
            // notice would a moment later; the notice then finds nothing to do.
            if launchRecoveryWaiting { runDeferredRecovery(appIsActive: true) }
            // Run an owed crash-recovery re-arm now that the owner is actually looking, so
            // the grace countdown's cancel window is visible. Reads the persisted flag
            // so a re-arm deferred on a background launch — even across a terminate — is
            // honored on the first foreground. It is asked again each time, so this is idempotent if the phase fires
            // more than once.
            tryTheOwedReArm(onScreen: true)
            // Flush anything still pending. A background-task expiration mid-upload leaves an
            // event `.pending`, and the other retry paths are reconnect, crash recovery, and
            // opening the Event Log — so a benign expiration on the owner's own device sat
            // unsynced until they happened to browse the log. Cheap when nothing is pending.
            // A failed alert setup is left to the five-minute check and the network's return.
            tryAgain([.uploadRound])
            // The account state the screens read, which otherwise waits for Home or Settings to appear: iOS's notice of a
            // sign-out made while the app was away may not reach it, so Home and the arm check read it again here, as
            // Guided Access is below.
            Task { [cloud] in await cloud.refreshAccountState() }
            // Re-sample Guided Access. `guidedAccessStatusDidChangeNotification`
            // is only delivered to a running process, so a toggle made while the app was
            // suspended is missed entirely and never replayed on resume. Without this, Home's
            // "Guided Access ready / off" row kept showing the pre-background value until the
            // owner happened to enter the arming flow, which is the one place that re-sampled.
            // A security app showing a stale security indicator is the wrong kind of wrong.
            refreshGuidedAccess()
            // An answer given in iOS Settings, or a setting switched off, while away: Home's unanswered lines.
            refreshUnansweredPermissions()
            // Back on the arming screen from Settings: a passcode set there takes its line away.
            if state == .guidedAccessCheck { refreshDevicePasscode() }
            // Back on screen disarmed under Guided Access (woken after a sleep, or launched into a
            // session): the screen hold starts afresh.
            if !isUnderWay, guidedAccessEnabled { resetGuidedAccessScreenHold() }
            // Whether this return ends a recorded lapse: the app sent to the background with the sensors running. Control
            // Centre, the notification shade and a call banner make the app inactive, never background: no lapse.
            let endsALapse = backgroundLapseStartedAt != nil
            screenUncovered()   // another screen over a live watch: its entry's length
            // A live watch back from a lapse says how long nothing was watched, before the
            // tripwires' own checks below, so the log reads in order: interrupted, resumed, and any trip.
            if let away = theTimeOffScreenEnds() {
                // The departure's record speaks for stops during it, and it is over: its mark goes before the entry that says so, so
                // that a stop just after either is recorded, at worst twice.
                saved.backOnScreen()
                // Past the fifth lapse the return writes nothing; the tripwires below still hear of it.
                if isLive, ResponseTable.kept(.malinoisIsBack(departures: tally.lapses), situation()).entry == .howLongItWasAway {
                    logStateChange(.resumed(seconds: Int(away / .seconds(1))))
                }
                // Whoever opened the PIN pad before the departure need not be who comes back: it is closed, and what it had noted with it, so that the right PIN on the next
                // one marks nothing from before. Before the charger's and the tripwires' looks, which find what was done to the phone meanwhile. A message that waited for
                // the typing shows now, and not off the screen.
                if disarmEntryActive { disarmEntry.end() }
            }
            endAnAlarmThatIsOver()   // a network's alarm whose two minutes passed while the app was away
            // How the phone lies is read afresh, before the charger is read below, which may choose Auto's lens:
            // by iOS's orientation then, no reading having come yet, and again three seconds after the first.
            phonePosition.restart()
            // Open outages run again, and a threshold not yet run starts again from now,
            // before the charger is read below, which may stand the camera down.
            noteOutagesAppReturned()
            // A plug-in or unplug made while the process was suspended reaches the camera-readiness setting too: iOS
            // replays no battery notification (see below), so the charger is read now, as the notification would have
            // reported it, before the tripwires' own checks. Test Sensors follows it as
            // an armed session does. Battery monitoring is switched on first, as the arm and Test
            // Sensors read it: a Test Sensors recalibration stops every monitor, and the Power tripwire's stop switches
            // it off, which would read as "not charging".
            if isLive || dryRunActive {
                UIDevice.current.isBatteryMonitoringEnabled = true
                handleBatteryStateChange(charging: chargingNow)
            }
            if isLive {   // the volume and the battery at each return, and storage
                noteVolumeWhileArmed()
                noteBatteryWhileArmed()
                noteStorageWhileArmed()
            }
            // The tripwires missed whatever happened while the process was suspended — a
            // Guided Access lock, an answered call — and iOS replays none of it. Let each
            // running monitor compare the live state with its baseline: the
            // power monitor trips on a plug or unplug that spanned the lapse; the motion monitor's
            // next sample is compared with its calibrated pose, and its stall clock restarts. Sound's only step, the 30 s
            // of an outage not yet reported starting again, follows a recorded lapse alone: after
            // Control Centre it would put an unreported outage off by up to 30 s at every look.
            if countdownHasBegun {
                for (type, m) in monitors where m.isEnabled && (type != .audio || endsALapse) { m.resumeAfterSuspension() }
            }
            // Enforce the automatic cloud-retention policy, at most daily.
            Task { await enforceCloudRetentionIfDue() }
            // Whether iCloud still has this phone's copies, at most hourly (ADR 0114).
            Task { await checkCloudCopiesAtAReturn() }
            // Notification permission may have changed in iOS Settings while suspended.
            Task { await refreshNotificationHealth() }
            // Back in the foreground: a countdown's logged lapse has ended too (a live session's went above), so a kill from here
            // is a separate interruption and must be recorded as one. Not a mark that the start has still to read.
            if startHasLooked { saved.backOnScreen() }
            armingFlow.comeBackToTheScreen()   // an arm that waited for this goes on or stops
            // A deadline of the open disarm pad's that passed while another screen was over Malinois is acted on once now, before a key
            // can move it: a warning owed shows. It repaints the screen as below. A time away has closed the pad, above.
            if disarmEntryActive { disarmPresentationChanged() }
            refreshBrightness()                       // re-apply covert/alert
        } else if countdownHasBegun, let previousBrightness {
            displayBrightness = Self.restoredBrightness(previous: previousBrightness)   // don't leave system dimmed
        }
    }

    /// The clock a lapse is timed on: `ContinuousClock`, which no setting moves and which keeps
    /// running while the device sleeps, so a lock's whole length counts.
    var lapseNow: ContinuousClock.Instant {
        #if DEBUG
        if let lapseClockForTesting { return lapseClockForTesting() }
        #endif
        return ContinuousClock.now
    }

    /// Auto-lock is disabled for every state except `.disarmed`, and disarmed while the Guided
    /// Access screen hold runs — see `keepsDeviceAwake`. Centralised so the flag can't be set in
    /// one path and forgotten in another.
    func refreshIdleTimer() {   // internal for MonitoringEngine+FirstArmBriefing.swift
        UIApplication.shared.isIdleTimerDisabled = Self.keepsDeviceAwake(
            state, guidedAccessOn: guidedAccessEnabled, holdRunning: guidedAccessScreenHoldTimer != nil,
            briefingShowing: firstArmBriefing != nil)
    }

    /// Pure (unit-tested). Whether the display must be kept from sleeping.
    ///
    /// Every state but `.disarmed` keeps it awake. `.arming` and `.calibrating` are the ones worth
    /// stating outright: they were missing, and their absence meant a phone set face down could
    /// lock and suspend the app before the watch ever started. Disarmed hands auto-lock back,
    /// except while the Guided Access screen hold runs; with Guided Access off,
    /// whatever the hold says, it is handed back. While "Before you arm" shows, the arming flow
    /// holds nothing either (ADR 0050's decision 8): the phone may sleep as on Home, and under
    /// Guided Access the same hold applies as on Home.
    nonisolated static func keepsDeviceAwake(_ state: MonitoringState, guidedAccessOn: Bool = false,
                                             holdRunning: Bool = false, briefingShowing: Bool = false) -> Bool {
        (state != .disarmed && !briefingShowing) || (guidedAccessOn && holdRunning)
    }

    /// Disarmed under Guided Access, keeps the screen on for
    /// `timing.guidedAccessScreenHold` from now, replacing any hold already running; in any other
    /// case, ends the hold. iOS can wake a phone that slept under Guided Access into a stuck
    /// notification screen that only ending Guided Access clears (README, Known iOS quirks).
    /// Called when Guided Access comes on or goes off, at the end of every disarm (a cancelled
    /// countdown included), and when the app comes back on screen disarmed under Guided Access.
    func resetGuidedAccessScreenHold() {
        guidedAccessScreenHoldTimer?.invalidate()
        guidedAccessScreenHoldTimer = nil
        if !isUnderWay, guidedAccessEnabled {
            guidedAccessScreenHoldNumber += 1
            let number = guidedAccessScreenHoldNumber
            guidedAccessScreenHoldTimer = Timer.commonMode(interval: timing.guidedAccessScreenHold,
                                                           repeats: false) { [weak self] in self?.endGuidedAccessScreenHold(number) }
        }
        refreshIdleTimer()
    }

    /// The hold numbered `number` has run its time, and the phone may sleep again, unless a
    /// newer hold replaced it or Guided Access ended it first.
    private func endGuidedAccessScreenHold(_ number: Int) {
        guard number == guidedAccessScreenHoldNumber, guidedAccessScreenHoldTimer != nil else { return }
        guidedAccessScreenHoldTimer = nil
        refreshIdleTimer()
    }

    /// The persistent side of going live: the armed marker — storing the
    /// pre-arm brightness the next launch restores — and the boot stamp beside it, so a
    /// force-quit, a Voice Control close, or a crash is detected and classified at the next
    /// launch. Planted the moment the watch is live, under the calibration card, not when the
    /// screen goes black six seconds later: the sensors are live and "armed" is on the record
    /// from the earlier moment, and a kill inside that window used to leave nothing behind.
    /// `previousBrightness` was captured at `beginArming` — deliberately not re-sampled here,
    /// where the display may already have been dimmed by the ambient sensor. (An armed session always has one.)
    func markWatchLive() {
        saved.wentLive(brightness: Double(previousBrightness ?? displayBrightness), startUp: BootStamp.current())
    }

    /// The display side of going covert: keep the device awake and take the screen to black.
    /// Nothing persistent happens here any more — see `markWatchLive`.
    func engageCovertScreen() {
        refreshIdleTimer()
        refreshBrightness()
    }

    /// The display side of the disarm. Auto-lock is not touched here: the disarm hands it back
    /// once the state is `.disarmed`, or holds it a while under Guided Access. With nothing armed there is no
    /// level to give back, and the display is left alone.
    func releaseCovertScreen() {
        if let previousBrightness {
            displayBrightness = Self.restoredBrightness(previous: previousBrightness)   // the user's level, floored
        }
        // The PIN alone ends a live session, and an automatic re-arm from its first step on; anything else that ends here is a cancel. What the start has
        // still to read stays.
        if startHasLooked { saved.ended(withThePIN: armedSession.watch != nil || armedSession.terms?.origin == .automaticReArm) }
        // The file last, as it is what outlives a power cut. Where records could not be saved, "disarmed" perhaps, it goes on saying that (ADR 0140).
        if let session = liveArmedSession { saved.fileEnds(session, entriesMissing: !eventStore.unsaved.ofThisRun.isEmpty) }
        liveArmedSession = nil   // the session ended with its "disarmed" entry, written before this (ADR 0095)
    }

    /// Raise the screen so the hidden disarm PIN pad is actually visible.
    /// NOTE: this does NOT stop the siren — only a verified PIN (disarm) does,
    /// otherwise anyone could silence the alarm just by holding the screen.
    /// The alert *message* moves to a row above the pad during PIN entry (ArmedView's `padWarning`).
    /// Called on the disarm HOLD press-down (before the pad opens). Opens the owner-
    /// attribution candidate window so the touch that starts the hold — and anything
    /// captured during the 5 s hold — is attributed to the owner if a correct PIN follows.
    /// Called on the disarm HOLD press-down (before the pad opens). Opens the owner-
    /// attribution candidate window. Delegates to `DisarmEntryCoordinator`.
    func noteDisarmCandidate() { disarmEntry.noteCandidate() }

    /// The hold was released before the pad opened (a tap, not a disarm). No-op once open.
    func cancelDisarmCandidate() { disarmEntry.cancelCandidate() }

    /// The pad opened: raise brightness, start the inactivity timer.
    func beginDisarmEntry() { disarmEntry.begin() }

    /// The PIN pad on each digit: keep the pad alive, bounded by the ceiling.
    func noteDisarmActivity() { disarmEntry.noteActivity() }

    /// PIN entry dismissed without a disarm (cancel or inactivity timeout): back to covert.
    func endDisarmEntry() { disarmEntry.end() }

}

#if DEBUG
/// A test's stand-in for the phone's display (`displayBrightness`).
@MainActor
final class DisplayForTesting {
    var brightness: CGFloat

    init(brightness: CGFloat) { self.brightness = brightness }
}
#endif
