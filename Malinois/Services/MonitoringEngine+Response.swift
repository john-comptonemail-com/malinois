//
//  MonitoringEngine+Response.swift
//  Malinois
//
//  The facts `ResponseTable` is asked with (BACKLOG 290; ADR 0126): gathered here and nowhere else, so that what Malinois does when
//  something trips is decided in one place from one reading.
//

import Foundation

extension MonitoringEngine {
    /// As they are now. Reading them changes nothing.
    func situation() -> Situation {
        var now = Situation()
        now.isPastTheFirstScreen = countdownHasBegun
        now.isWatching = sessionPhase.runningAndIdle
        now.isPastTheCard = sessionPhase.covert
        now.isAnswering = sessionPhase == .responding || capturePipeline.isCapturingUntilClear
        now.mode = settings.responseMode
        now.cameraIsOn = settings.isEnabled(.camera)
        now.photoOrClip = effectiveCaptureMode
        now.lens = effectiveCameraPosition
        now.hasTwoCamerasAtOnce = camera.supportsMultiCam
        now.liesFaceDown = liesFaceDown
        now.isTakingAnExtraPhoto = cadenceCaptureBusy
        now.isSounding = siren.isPlaying
        now.switchIsOn = settings.jammingResponse
        now.startsQuietly = settings.sirenRampUp
        now.up = alarm.current(at: lapseNow)?.kind
        now.alarmsRunOut = alarm.haveRunOut(at: lapseNow)
        now.isTyping = disarmEntry.warningSuppressed
        now.aNetworkShows = connectivity.isOnline
        now.aNetworkWasSeen = connectionSeenWhileArmed
        now.noneHasShownForTwoSeconds = networkLoss?.hasLasted(Self.offlineBlipFilter) ?? false
        now.theLossHasHadItsAlarm = networkLoss.map { $0.hasHadItsAlarm || $0.isCovered } ?? false
        now.hasJustMoved = tally.lastMotionTrip.map { Date().timeIntervalSince($0) <= stationaryWindow } ?? false
        return now
    }

    var aSirenCanSound: Bool { ResponseTable.aSirenCanSound(in: settings.responseMode, switchIsOn: settings.jammingResponse) }

    func shown(_ moment: ShownMoment) -> Shown { ResponseTable.shown(moment, situation()) }

    /// Shows and sounds what the table answered. `capture`: what the photo or clip of the trip that led here came to, for the record of the
    /// alarm it belongs to (BACKLOG 276's f5v4). `afterALongLoss`: the network was found gone by its own check.
    func carryOut(_ shown: Shown, capture: AlertCaptures = AlertCaptures(), afterALongLoss: Bool = false) {
        endAnAlarmThatIsOver()   // the table was asked with it gone
        switch shown.change {
        case .nothing, .isLookedAtAgain:
            return
        case .starts(.theNetwork):
            startTheNetworksAlarm(shown, afterALongLoss: afterALongLoss)
        case .starts(let kind):
            start(kind, shown)
            if shown.keepsSounding { siren.ensureSounding() }
        case .goesOn, .isUp:
            if shown.keepsSounding { siren.ensureSounding() }
            scheduleItsEnd(shown.lasts)
        case .waits:
            alarm.wait(capture)
            return
        case .ends:
            if alarm.up != nil { endWhatIsUp() }
            return
        }
        alarm.note(capture)
    }

    /// Ends the network's alarm once its two minutes are over, and answers whether it did. Its timer can come late, after a call or a sleep, so this is
    /// asked before any start of the siren, its own restarts among them (`SirenPlayer.isOver`), and at Malinois's return to the screen.
    @discardableResult
    func endAnAlarmThatIsOver() -> Bool {
        guard alarm.up?.isOver(at: lapseNow) == true else { return false }
        endWhatIsUp()
        return true
    }

    private func start(_ kind: AlarmKind, _ shown: Shown) {
        alarm.start(kind, until: shown.lasts == .untilItsOwnEnd ? lapseNow + .seconds(timing.networkAlarmDuration) : nil)
        endCaptureLightBehindThePad()
        refreshBrightness()
        // A trip's siren (opt-out) is quiet for 10s, then rises to full over 10s: the owner's disarm
        // (a 5s hold plus a PIN) fits inside the quiet phase, so handling your own device
        // isn't punished — while anyone who doesn't disarm gets the full alarm.
        // No ramp on an attack: suspected jamming means the evidence may never
        // escape, and a flood is an active attack — both need to be loud NOW.
        // goFullVolume() handles every prior state (not started, mid-ramp, or
        // interrupted by a call), so it overtakes a ramping siren or (re)starts a
        // stopped one at full volume.
        if shown.siren != .none { sound(shown.siren, lasts: shown.lasts) }
        scheduleItsEnd(shown.lasts)
    }

    /// Each new one writes its "Signal loss" before the warning and the siren, whether a trip's end, a failed send or the network's own check
    /// led to it: one for each loss, though its alarm can start again. Asked for again while it is up, it is no new one.
    private func startTheNetworksAlarm(_ shown: Shown, afterALongLoss: Bool) {
        // Within the armed session's limit: past three, no record and no frame (BACKLOG 265's group 3, part 6), and nothing for the paired
        // watch and the other devices; the siren and the warning have none.
        let again = networkLoss?.hasHadItsAlarm ?? false
        if !again { tally.signalLosses += 1 }
        let kept = ResponseTable.kept(.theNetworksAlarmStarts(alarms: tally.signalLosses, afterALongLoss: afterALongLoss, again: again), situation())
        if kept.entry == .laterSignalLossesHaveNoRecord { logStateChange(Event.signalLossCappedKind) }
        let record = kept.record == .aSignalLoss ? logBlackoutRecord() : nil
        if record != nil { networkLoss?.isInTheLog() }   // so its return is written too
        let sessionAllowed = cloudAllowed   // with the record, before any asynchronous work
        start(.theNetwork, shown)
        let itsAlarm = alarm.up?.number, session = armSession
        networkLoss?.hasHadItsAlarm = true
        guard let record else { return }
        beginBindingUse(record.id)   // through the frame grab, until the upload has it (codex-6 on 0ed887f)
        Task {
            defer { endBindingUse(record.id) }
            if kept.picture == .anExtraOne {   // a trip's or an upload's path already has an event, and starts no other capture
                await captureBlackoutEvidence(for: record, of: itsAlarm, in: session, cloudAllowed: sessionAllowed)
            } else {
                await exfiltrate(record, as: .ofASignalLoss, cloudAllowedOverride: sessionAllowed)
            }
        }
    }
}

extension AlarmKind {
    /// Its name for the screens; none for the owner's own message.
    var escalation: Escalation? {
        switch self {
        case .yourMessage: return nil
        case .aFlood:      return .flood
        case .theNetwork:  return .blackout
        }
    }
}

extension MonitoringEngine {

    /// The photo or clip and the lens the camera is made ready for: those of the next trip that no touch starts.
    var nextPicture: (photoOrClip: CaptureMode, lens: CameraChoice) {
        let bothFailed = testSensorsVisit?.bothCamerasFailed ?? tally.bothCamerasFailed
        guard case .taken(let photoOrClip, let lens, _) = ResponseTable.kept(.theCameraIsAsked(by: .theWarmUp(bothFailed: bothFailed)), situation()).picture
        else { return (.photo, .front) }   // Camera off: it is not made ready
        return (photoOrClip, lens)
    }
}
