//
//  MonitoringEngine+Jamming.swift
//  Malinois
//
//  The jamming response (connectivity blackout): moved unchanged from MonitoringEngine.swift (BACKLOG 158's first
//  stage, 1.8.2's step 1), which sits at the lint size limit. Members the class needs elsewhere are internal; the
//  stored state stays in the class.
//

import Foundation
import OSLog
import Combine
import UIKit
import AVFoundation
import UserNotifications

extension MonitoringEngine {

    func handleConnectivityChange(_ online: Bool) {
        isOnline = online
        if online {
            theLostNetworkIsBack()   // before this return counts as a network seen: a phone armed with none has lost none
            if isLive { tally.connectionSeen = true }   // a path seen while armed counts (ADR 0100)
            networkLoss = nil
            blackoutTimer?.invalidate(); blackoutTimer = nil
            carryOut(shown(.theNetworkIsBack))  // benign outage resolved / jam lifted: its alarm ends
            Task { await retryPendingSync() }   // auto-flush the instant a path returns
            // Recover the cross-device push subscription if it failed to set up at
            // arm (network briefly down then) — otherwise the owner's other devices
            // get no alert for the whole session. Idempotent; no-op if already set.
            // `cloudAllowed` so a mid-session upgrade also gets the subscription (P-01).
            // Never on the default switch a launch before the first unlock holds, and asked again
            // after each wait inside: the owner's choice can change meanwhile (item 165's A3,
            // Codex's codex-19).
            if alertSubscriptionWanted {
                #if DEBUG
                alertRefreshesAskedForTesting += 1
                #endif
                refreshAlertSetup()
            }
        } else {
            let isNew = networkLoss == nil   // the transition, not a re-report
            if isNew { networkLoss = NetworkLoss(since: Date(), began: lapseNow) }
            defer { if isNew { timeTheLoss() } }   // after the check for the alarm is set, which comes first
            // Debounce a total loss before treating it as suspected jamming — for any live
            // watch, not only while `.armed`: a loss that begins during a capture or the
            // calibration review is looked at again the moment the engine is armed
            // (`recheckBlackoutOnReturnToArmed`; item 65, finding 8). `evaluateBlackout`
            // keeps the armed gate, so nothing escalates from a state that can't.
            guard shown(.theNetworkIsLost).change == .isLookedAtAgain else { return }
            scheduleBlackoutCheck(after: blackoutDebounce)
        }
    }

    /// Whether the account's alert subscriptions are wanted now: Pro (the session's or the account's), the owner's
    /// cross-device alerts on, and the stored settings loaded, not the defaults a launch before the first unlock holds.
    /// The reconnect's refresh and the arm's warm-up ask it after each wait (codex-19, codex-21).
    var alertSubscriptionWanted: Bool {
        settings.notifyOtherDevicesEffective(pro: cloudAllowed) && !settings.awaitingUnlock
    }

    /// The time after which a loss has its quiet entry, whatever the phone is doing then: a clock of its own (row 6 of the response page; ADR 0126).
    private func timeTheLoss() {
        networkLossTimer?.invalidate()
        networkLossTimer = Timer.commonMode(interval: blackoutDebounce, repeats: false) { [weak self] in self?.theNetworkHasBeenGoneForLong() }
    }

    func theNetworkHasBeenGoneForLong() {
        networkLossTimer?.invalidate(); networkLossTimer = nil
        if blackoutTimer?.isValid == true {   // the alarm's own check is asked first
            blackoutTimer?.invalidate(); blackoutTimer = nil
            evaluateBlackout()
        }
        writeTheLoss()
    }

    /// The quiet entry of a loss that has lasted, where no alarm has started for it: for the armed session's first three. The third says that its return
    /// and later ones are not recorded.
    private func writeTheLoss() {
        guard isLive, let loss = networkLoss, !loss.hasHadItsAlarm, loss.said == .nothing else { return }
        switch ResponseTable.kept(.aNetworkLossHasLasted(losses: tally.networkLosses + 1), situation()).entry {
        case .theNetworkIsGone:
            logStateChange(Event.networkLostKind)
            networkLoss?.isInTheLog()
        case .laterNetworkLossesHaveNoRecord:
            logStateChange(Event.networkLossesCappedKind)
            networkLoss?.isInTheLog(withNoReturn: true)
        default:
            return
        }
        tally.networkLosses += 1
    }

    /// Before a loss is over, by the network's return or the disarm: one that has lasted is written now, where its timer has not come yet.
    func settleTheLoss() {
        networkLossTimer?.invalidate(); networkLossTimer = nil
        guard let loss = networkLoss, lapseNow - loss.began >= .seconds(blackoutDebounce) else { return }
        writeTheLoss()
    }

    /// The network's return, for a loss that the log names: how long it was gone.
    private func theLostNetworkIsBack() {
        settleTheLoss()
        guard isLive, let loss = networkLoss,
              ResponseTable.kept(.aLostNetworkIsBack(theLogSays: loss.said), situation()).entry == .howLongTheNetworkWasGone else { return }
        logStateChange(Event.outageEndKind(.network, seconds: Int((lapseNow - loss.began) / .seconds(1))))
    }

    private func scheduleBlackoutCheck(after delay: TimeInterval) {
        blackoutTimer?.invalidate()
        blackoutTimer = Timer.commonMode(interval: delay, repeats: false) { [weak self] in self?.evaluateBlackout() }
    }

    /// Item 65, finding 8: the canary's one-shot check fires on the debounce after the path
    /// dropped; if the engine was busy then — a capture in flight, the calibration review — the
    /// check declined and nothing looked again, so a loss in the last seconds of any capture
    /// was never treated as jamming for that blackout. Called on every return to `.armed`:
    /// with the path still down and nothing escalated, the check runs once the loss has
    /// lasted the debounce — now, if it already has. A check that is still to come is that one, and is left: put anew at each trip of a flood, it
    /// was put off for as long as they came (BACKLOG 290). `afterANoise`: a noise's event alone was answered, which is no trip: only a loss that was not
    /// looked at yet is asked about then.
    func recheckBlackoutOnReturnToArmed(afterANoise: Bool = false) {
        guard blackoutTimer?.isValid != true, let loss = networkLoss, !(afterANoise && loss.wasLookedAt),
              shown(.theNetworkIsStillLost).change == .isLookedAtAgain else { return }
        scheduleBlackoutCheck(after: Self.blackoutRecheckDelay(offlineFor: Date().timeIntervalSince(loss.since),
                                                               debounce: blackoutDebounce))
    }

    /// Pure (unit-tested): the part of the debounce a loss still owes, never less than a beat.
    nonisolated static func blackoutRecheckDelay(offlineFor: TimeInterval, debounce: TimeInterval) -> TimeInterval {
        max(debounce - offlineFor, 0.05)
    }

    /// This path has no triggering capture, so it asks for a best-effort frame. A failed send's alarm that is up then stands for the loss.
    private func evaluateBlackout() {
        networkLoss?.wasLookedAt = sessionPhase == .watching   // one that comes during an answer decides nothing, whatever an earlier one did
        let shown = shown(.theNetworkHasBeenGoneForLong)
        if shown.change == .isUp { networkLoss?.isCovered = true }
        carryOut(shown, afterALongLoss: true)
    }

    /// The path must have been down at least this long before the trigger-time go-loud
    /// trusts the instantaneous offline reading (39.R2.2): a WiFi↔cellular handoff can leave
    /// the path unsatisfied for well under a second, and a genuine jam-then-grab timeline
    /// runs seconds to minutes — a 2 s floor filters the coincidence while barely delaying
    /// the deterrent. The 30 s blackout canary and the observed-failure path stand behind it.
    nonisolated static let offlineBlipFilter: TimeInterval = 2

    /// Writes the sensorless "Signal loss" record synchronously before any interference
    /// warning, even with the camera off, and schedules the Pro fact upload. Connectivity
    /// reflects the observed path: a network-class upload failure can escalate while that
    /// path still looks online, so it must not be labelled captured offline.
    /// Sensor traces preserve context; this records suspected interference, not its cause.
    func logBlackoutRecord() -> Event {
        var event = Event(startDate: Date(), endDate: Date(),
                          triggeredSensors: [],
                          motionTrace: tripRecentTrace(for: .motion) ?? [],   // this armed session's (BACKLOG 276's astra-2)
                          audioTrace: tripRecentTrace(for: .audio) ?? [],
                          visionTrace: tripRecentTrace(for: .vision),
                          cloudSyncState: .pending,
                          capturedOffline: !connectivity.isOnline,
                          thermalState: Self.thermalStateName(thermalState()))   // item 38, choice 3
        event.filesStayOnThisPhone = filesStayOnThisPhone(session: armedSessionName)   // past the allowance (ADR 0114)
        cloud.enrollment.registerLocalEvent(event)
        let record = eventStore.add(event)
        noteMarkedEvent(record)
        eventCount = eventStore.events.count
        tripResponder.sendNow(event, .ofASignalLoss)   // get the fact out immediately (Pro only)
        return event
    }

}
