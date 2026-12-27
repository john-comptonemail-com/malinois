//
//  Item290ResponseNames.swift
//  MalinoisTests
//
//  BACKLOG 290 (docs/design/1.17/response-table.md, Appendix E; ADR 0126): the older tests of the rules that are now answers of
//  `ResponseTable` ask by the names those rules had, and expect what they expected. Each name asks the table here. No code of the app has them.
//

import Foundation
@testable import Malinois

extension MonitoringEngine {
    nonisolated static var floodTripThreshold: Int { ResponseTable.tripsOfOneTripwire }
    nonisolated static var aggregateFloodThreshold: Int { ResponseTable.tripsInAll }

    nonisolated static func isFloodCount(_ count: Int) -> Bool { beginsAFlood(ofItsTripwire: count, ofAll: 1) }
    nonisolated static func isAggregateFlood(_ triggerCount: Int) -> Bool { beginsAFlood(ofItsTripwire: 1, ofAll: triggerCount) }

    private nonisolated static func beginsAFlood(ofItsTripwire: Int, ofAll: Int) -> Bool {
        let moment = KeptMoment.aTripIsCounted(ofItsTripwire: ofItsTripwire, ofAll: ofAll, inAFlood: false, hadItsOwn: false)
        return ResponseTable.kept(moment, Situation(isWatching: true)).record == .beginsAFlood
    }

    nonisolated static func captureModeForNow(configured: CaptureMode, sirenResponse: Bool, sirenSounding: Bool,
                                              escalationForcesSiren: Bool) -> CaptureMode {
        var now = Situation()
        now.cameraIsOn = true
        now.photoOrClip = configured
        now.mode = sirenResponse ? .siren : .alert
        now.isSounding = sirenSounding
        now.up = escalationForcesSiren ? .theNetwork : nil
        guard case .taken(let photoOrClip, _, _) = ResponseTable.kept(.theCameraIsAsked(by: .aTrip(touched: false)), now).picture
        else { preconditionFailure("the camera is on: it takes something") }
        return photoOrClip
    }

    nonisolated static func resolvedCaptureCamera(choice: CameraChoice, faceDown: Bool, touched: Bool) -> CameraChoice {
        var now = Situation()
        now.cameraIsOn = true
        now.lens = choice
        now.hasTwoCamerasAtOnce = true
        now.liesFaceDown = faceDown
        guard case .taken(_, let lens, _) = ResponseTable.kept(.theCameraIsAsked(by: .aTrip(touched: touched)), now).picture
        else { preconditionFailure("the camera is on: it takes something") }
        return lens
    }

    nonisolated static func mayRunCadenceCapture(handlingTrigger: Bool, capturingUntilClear: Bool, cadenceBusy: Bool) -> Bool {
        var now = Situation()
        now.cameraIsOn = true
        now.isAnswering = handlingTrigger || capturingUntilClear
        now.isTakingAnExtraPhoto = cadenceBusy
        return ResponseTable.kept(.anExtraPhotoIsTaken(.ofAFlood(touched: false)), now).picture != .none
    }

    /// A full send by a test, as a trip's own, no alarm having run out.
    @discardableResult
    func exfiltrate(_ event: Event, cloudAllowedOverride: Bool? = nil, disarmSignal: Bool = true) async -> Bool {
        await exfiltrate(event, as: .ofATrip(after: 0), cloudAllowedOverride: cloudAllowedOverride, disarmSignal: disarmSignal)
    }
    func exfiltrateInBackground(_ event: Event, cloudAllowedOverride: Bool? = nil) {
        exfiltrateInBackground(event, as: .ofATrip(after: 0), cloudAllowedOverride: cloudAllowedOverride)
    }

    /// What a trip's end does with the warning, as the tests know it.
    enum AlertAction { case none, present, extend, deferred }
    nonisolated static func alertAction(showsMessage: Bool, alertActive: Bool, activeEntry: Bool) -> AlertAction {
        var now = Situation()
        now.mode = showsMessage ? .alert : .stealth
        now.up = alertActive ? .yourMessage : nil
        now.isTyping = activeEntry
        switch ResponseTable.shown(.theAnswerEnds(after: 0), now).change {
        case .starts:                return .present
        case .goesOn:                return .extend
        case .waits:                 return .deferred
        default:                     return .none
        }
    }

    nonisolated static func alertDismissInterval(base: TimeInterval, sirenRamping: Bool, rampHold: TimeInterval, rampFade: TimeInterval) -> TimeInterval {
        var now = Situation()
        now.mode = .siren
        now.startsQuietly = sirenRamping
        guard let length = length(of: ResponseTable.shown(.theAnswerEnds(after: 0), now).lasts, message: base, hold: rampHold, rise: rampFade)
        else { preconditionFailure("a trip's siren has an end") }
        return length
    }

    /// An attack is suspected, and what the table says of it is done.
    func escalate(_ reason: Escalation, captureBlackoutFrame: Bool = false) {
        carryOut(shown(.anAttackIsSuspected(reason == .blackout ? .theNetwork : .aFlood)), afterALongLoss: captureBlackoutFrame)
    }

    nonisolated static func shouldEscalateBlackout(armed: Bool, enabled: Bool, online: Bool, connectionSeenWhileArmed: Bool, stationary: Bool,
                                                   alreadyEscalated: Bool) -> Bool {
        var now = Situation()
        now.isWatching = armed
        now.isPastTheCard = armed
        now.switchIsOn = enabled
        now.aNetworkShows = online
        now.aNetworkWasSeen = connectionSeenWhileArmed
        now.hasJustMoved = !stationary
        now.up = alreadyEscalated ? .theNetwork : nil
        return ResponseTable.shown(.theNetworkHasBeenGoneForLong, now).change == .starts(.theNetwork)
    }

    nonisolated static func shouldGoLoudOnFailedExfil(jammingResponse: Bool, online: Bool, connectionSeenWhileArmed: Bool, offlineFor: TimeInterval) -> Bool {
        var now = Situation()
        now.switchIsOn = jammingResponse
        now.aNetworkShows = online
        now.aNetworkWasSeen = connectionSeenWhileArmed
        now.noneHasShownForTwoSeconds = offlineFor >= offlineBlipFilter
        return ResponseTable.shown(.theAnswerEnds(after: 0), now).change == .starts(.theNetwork)
    }

    /// What a full send's end comes to: the network's alarm, Home's line, or nothing.
    enum SendsEnd { case goLoud, surfaceRefusal, stayQuiet }
    nonisolated static func pushFailureResponse(syncState: CloudSyncState, isStateChange: Bool, interference: Bool?, jammingResponse: Bool,
                                                connectionSeenWhileArmed: Bool, online: Bool, watching: Bool, ofTheLiveSession: Bool = true) -> SendsEnd {
        switch MonitoringCloudCoordinator.pushFailureResponse(syncState: syncState, isStateChange: isStateChange, interference: interference) {
        case .stayQuiet:       return .stayQuiet
        case .surfaceRefusal:  return .surfaceRefusal
        case .failedOnTheNetwork:
            var now = Situation()
            now.switchIsOn = jammingResponse
            now.aNetworkWasSeen = connectionSeenWhileArmed
            now.aNetworkShows = online
            now.isPastTheCard = watching
            let send = FailedSend(whose: .ofATrip(after: 0), isSentByNow: false, isOfThisArmedSession: ofTheLiveSession)
            return ResponseTable.shown(.aSendFailed(send), now).change == .starts(.theNetwork) ? .goLoud : .stayQuiet
        }
    }

    /// The siren as an attack's, or as a trip's by the settings.
    func soundSiren(fullVolume: Bool) {
        sound(fullVolume ? .ofAnAttack : .ofATrip(startsQuietly: settings.sirenRampUp), lasts: shown(.theAnswerEnds(after: alarm.haveRunOut(at: lapseNow))).lasts)
    }

    /// Auto's lens, by how the phone lies now.
    func resolveAutoCamera() -> CameraChoice { liesFaceDown ? .rear : .front }
}

extension MonitoringCloudCoordinator {
    @discardableResult
    func exfiltrate(_ event: Event, cloudAllowedOverride: Bool? = nil, disarmSignal: Bool = true) async -> Bool {
        await exfiltrate(event, as: .ofATrip(after: 0), cloudAllowedOverride: cloudAllowedOverride, disarmSignal: disarmSignal)
    }
}

extension Alarm {
    /// As the engine names it for the screens.
    var escalation: Escalation? { up?.kind.escalation }
}

extension MonitoringTripResponder {
    /// The extra photos as a test asks for them: of the armed session that is live now, and of no alarm.
    func captureBlackoutEvidence(for logged: Event, cloudAllowed: Bool) async {
        await captureBlackoutEvidence(for: logged, of: nil, in: armSession, cloudAllowed: cloudAllowed)
    }

    func captureFloodEvidence(_ sensors: [SensorType], armedSession: String?) async {
        await captureFloodEvidence(sensors, in: armSession, armedSession: armedSession)
    }
}
