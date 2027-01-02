//
//  ResponseTable.swift
//  Malinois
//
//  What Malinois does when something trips, in one place. ADR 0126 shows it as a table, whose rows the comments here and in
//  the tests name: 1 to 8 what is kept, A to G what shows and sounds. It answers, and never acts: the code that records,
//  photographs, sends, shows and sounds asks it at a named moment, with the facts as they are then, and carries the answer out in
//  its own order. It has no clock, camera, setting or screen; the facts come from `MonitoringEngine.situation()`.
//

import Foundation

/// The facts an answer rests on, as they are when the table is asked. Plain facts: none is itself a decision.
struct Situation: Equatable, Sendable {
    /// The countdown has begun, and the phone is not disarmed since.
    var isPastTheFirstScreen = false
    /// Armed with no trip being answered, the "Calibrated" card included.
    var isWatching = false
    /// Armed and past the "Calibrated" card, a trip being answered or not.
    var isPastTheCard = false
    /// A trip's or a wrong PIN's photo or clip is being taken, or its answer has not ended.
    var isAnswering = false

    /// What the owner chose, as the plan at arming allows: the mode, a photo or a clip, the lens; and whether Camera is on.
    var mode = ResponseMode.stealth
    var cameraIsOn = false
    var photoOrClip = CaptureMode.photo
    var lens = CameraChoice.front
    /// The iPhone can run both cameras at once.
    var hasTwoCamerasAtOnce = false
    /// The phone lies on its screen.
    var liesFaceDown = false
    /// A photo of a flood, of a "Signal loss" or a late one is being taken.
    var isTakingAnExtraPhoto = false

    /// "Alarm on suspected attack" is on; and in Siren mode a trip's siren starts quietly.
    var switchIsOn = false
    var startsQuietly = true
    /// The siren sounds now.
    var isSounding = false
    /// The alarm that is up.
    var up: AlarmKind?
    /// Somebody is typing on the armed screen's PIN pad (`DisarmEntryCoordinator.warningSuppressed`): until 20 seconds after the last key, and at
    /// most 30 from the pad's opening. That the pad is open is not enough: it stays up for minutes, and whoever can hold a finger on the
    /// screen for five seconds would have that much silence. Nor is a finger on the screen.
    var isTyping = false

    /// A network shows now; one was seen since arming; and none has shown for `MonitoringEngine.offlineBlipFilter`, two seconds, or more.
    var aNetworkShows = true
    var aNetworkWasSeen = false
    var noneHasShownForTwoSeconds = false
    /// The network's alarm has started for the loss that is on now, or a failed send's has stood for it.
    var theLossHasHadItsAlarm = false
    /// How many of the network's alarms have run out their two minutes (`Alarm.haveRunOut`).
    var alarmsRunOut = 0
    /// Motion tripped within the last ten seconds (`EngineTiming.stationaryWindow`).
    var hasJustMoved = false
}

/// What can be up on the armed screen.
enum AlarmKind: Equatable, Sendable {
    /// The owner's message, after a trip in Alert or Siren mode.
    case yourMessage
    /// "SUSTAINED TAMPERING DETECTED".
    case aFlood
    /// "POSSIBLE SIGNAL INTERFERENCE": the network is lost, or a trip's record can't be sent though one shows.
    case theNetwork
}

/// Who asks the camera for what a record gets, or for being ready for it.
enum CameraAsker: Equatable, Sendable {
    /// `touched`: a touch is among what started the record.
    case aTrip(touched: Bool)
    case aWrongPIN
    /// The camera is warmed for the next trip. `bothFailed`: the two cameras failed to start together since arming, or in this visit of Test
    /// Sensors. A trip still tries both each time.
    case theWarmUp(bothFailed: Bool)
}

/// A photo beside those of trips and wrong PINs.
enum ExtraPhoto: Equatable, Sendable {
    /// `touched`: the trip that brings it is a touch.
    case ofAFlood(touched: Bool)
    case ofASignalLoss
    /// For a record whose own photo or clip found the camera busy or interrupted, from the lens it was to have.
    case late(from: CameraChoice)
}

/// The records that are sent as they come about.
enum SentRecord: Equatable, Sendable {
    /// Of a trip, of the one that begins a flood, or of a wrong PIN. `after`: how many of the network's alarms had run out when it came, or the last
    /// that joined it.
    case ofATrip(after: Int)
    /// Of a noise that persists, where nothing else joined it.
    case ofANoise
    case ofAFloodsPhoto
    case ofASignalLoss
    /// The record a late photo joined.
    case withALatePhoto
}

/// Whose a full send is. It has no default where it is made, so a new kind of send has to say what it is. The first full send of a trip's own record
/// alone can start the network's alarm.
enum FullSend: Equatable, Sendable {
    case ofATrip(after: Int)
    case ofANoise
    case ofAFloodsPhoto
    case ofASignalLoss
    case withALatePhoto
    /// One that did not go through before, a departure's record among them.
    case again
    case ofAStatusEntry
}

/// The moments at which it is asked what is kept.
enum KeptMoment: Equatable, Sendable {
    case aTripArrives
    case aWrongPINArrives
    /// Sound hears a noise that persists (`PersistentNoise`; ADR 0127). It is no trip.
    case aNoisePersists
    /// A trip that joined nothing has been counted, itself among them: the trips of its tripwire in the last minute (of the one with
    /// most, where it stands for several), and the trips of all. `inAFlood`: a flood's record is open. `hadItsOwn`: its tripwire had a record of
    /// its own in that minute, one that a trip of it began and not one that it joined.
    case aTripIsCounted(ofItsTripwire: Int, ofAll: Int, inAFlood: Bool, hadItsOwn: Bool)
    /// The camera is asked: for a record's photo or clip, or to be ready for the next.
    case theCameraIsAsked(by: CameraAsker)
    /// A trip has joined a flood. `itsPhotoIsDue`: the flood's last photo is long enough ago (`EngineTiming.floodCaptureInterval`).
    case aTripJoinedAFlood(itsPhotoIsDue: Bool)
    /// An extra photo is about to be taken.
    case anExtraPhotoIsTaken(ExtraPhoto)
    /// A record is in the log, its photo or clip not taken yet.
    case aRecordIsWritten(SentRecord)
    /// Its photo or clip has been taken, or none will be.
    case aRecordIsComplete(SentRecord)
    /// The alarm of a lost network or of a failed send starts, itself counted among this armed session's.
    /// `afterALongLoss`: no trip led to it, so no record has a photo of the moment. `again`: one has started for the loss that is on before.
    case theNetworksAlarmStarts(alarms: Int, afterALongLoss: Bool, again: Bool)
    /// The network has been gone for as long as an alarm waits for (`EngineTiming.blackoutDebounce`), and none has started for this loss: the
    /// losses of this armed session that have a quiet entry, this one counted. And it is back: what the log says of the loss.
    case aNetworkLossHasLasted(losses: Int)
    case aLostNetworkIsBack(theLogSays: NetworkLoss.Said)
    /// Malinois leaves the screen while armed, and is back on it: the departures of this armed session, the last counted.
    case malinoisLeavesTheScreen(departures: Int)
    case malinoisIsBack(departures: Int)
}

/// What is kept: the first half of the table, rows 1 to 8.
struct Kept: Equatable, Sendable {
    enum Record: Equatable, Sendable {
        case none
        /// Row 1; in a flood too, for a tripwire that had none in the last minute and is not over its own limit.
        case itsOwn
        /// Row 2: it joins the record whose photo or clip is being taken, and is saved and sent with it at once. It is not counted toward a flood.
        case joinsTheCapture
        /// Row 3a: its own, which becomes the flood's.
        case beginsAFlood
        /// Row 3b: it joins the flood's.
        case joinsTheFlood
        /// Row 4, while a photo or clip is being taken too: whoever stops Malinois before that ends takes no wrong PIN along. It is not counted toward a flood.
        case ofAWrongPIN
        /// Not known yet: the trip is counted first, and then asked about again.
        case onceItIsCounted
        /// Row 5: "Signal loss".
        case aSignalLoss
        /// Row 7.
        case aDeparture
    }

    enum Picture: Equatable, Sendable {
        case none
        /// `insteadOfBoth`: both cameras were chosen, and this iPhone can't run them at once.
        case taken(CaptureMode, from: CameraChoice, insteadOfBoth: Bool = false)
        /// An extra photo is due: it is asked about again at the camera.
        case anExtraOne
    }

    enum Send: Equatable, Sendable {
        case nothing
        /// The record alone, at once: before the camera, and whatever the network does.
        case quick
        /// With its photo or clip.
        case full(FullSend)
    }

    /// A quiet entry: in the log, with no alert.
    enum Entry: Equatable, Sendable {
        case laterSignalLossesHaveNoRecord
        case laterDeparturesHaveNoRecord
        case howLongItWasAway
        /// Row 6: the network is gone; it is gone, with its return and later losses not recorded; and how long it was gone.
        case theNetworkIsGone
        case laterNetworkLossesHaveNoRecord
        case howLongTheNetworkWasGone
    }

    var record = Record.none
    var picture = Picture.none
    var send = Send.nothing
    var entry: Entry?
}

/// A full send whose record failed on the network: iCloud gave no answer, or the connection broke.
struct FailedSend: Equatable, Sendable {
    let whose: FullSend
    /// The log has it as sent by now: another send of it went through.
    let isSentByNow: Bool
    /// It names the armed session live now, or none.
    let isOfThisArmedSession: Bool
}

/// The moments at which it is asked what shows and sounds.
enum ShownMoment: Equatable, Sendable {
    /// The record of the trip that begins a flood is written, or a trip has joined one.
    case aFloodBegins
    case aFloodGoesOn
    /// A trip has joined a record whose photo or clip is being taken, or the typing of a wrong PIN has.
    case somethingJoinsTheCapture
    /// An "Until clear" clip has run for as long as the default clip (`EngineTiming.untilClearWarningAfter`), and goes on.
    case aLongClipHasShownEnough
    /// A trip or a wrong PIN has been answered: its record is complete, and its full send on its way. `after`: as `SentRecord.ofATrip` has it.
    case theAnswerEnds(after: Int)
    /// The record of a noise that persists is complete, and nothing joined it.
    case aNoisesAnswerEnds
    /// The pad has closed, or its quiet time is over. `somethingWaits`: a trip's warning that came meanwhile.
    case theTypingEnds(somethingWaits: Bool)
    /// The time of what is up is over.
    case itsTimeIsOver
    /// No network shows any more; and none does still, as the phone has a trip answered.
    case theNetworkIsLost
    case theNetworkIsStillLost
    /// It has been gone for long enough (`EngineTiming.blackoutDebounce`).
    case theNetworkHasBeenGoneForLong
    case theNetworkIsBack
    case aSendFailed(FailedSend)
    /// An attack is suspected.
    case anAttackIsSuspected(AlarmKind)
}

/// What shows and sounds: the second half of the table, rows A to G.
struct Shown: Equatable, Sendable {
    enum Change: Equatable, Sendable {
        case nothing
        case starts(AlarmKind)
        /// What is up stays, for its whole time from now.
        case goesOn
        /// What was to start is up already: its time begins again, but for the network's alarm, whose end nothing moves.
        case isUp
        /// It starts once the typing ends.
        case waits
        case ends
        /// The loss is looked at again once it has lasted long enough.
        case isLookedAtAgain
    }

    enum Siren: Equatable, Sendable {
        case none
        /// Quiet for ten seconds, rising for ten, then full; or full at once, where the owner switched the quiet start off.
        case ofATrip(startsQuietly: Bool)
        /// Full at once.
        case ofAnAttack
    }

    enum Lasts: Equatable, Sendable {
        /// `EngineTiming.alertDuration`.
        case aMessagesTime
        /// The quiet start and the rise, and a message's time after them: otherwise it would stop before it was ever loud.
        case aMessagesTimeAfterTheRise
        /// `EngineTiming.networkAlarmDuration` from its start, which nothing moves; the network's return or the PIN ends it sooner.
        case untilItsOwnEnd
    }

    var change = Change.nothing
    var siren = Siren.none
    var lasts = Lasts.aMessagesTime
    /// A siren that should sound and doesn't is tried again, at once: tampering goes on, and its tries may have been used up while something
    /// else had the sound.
    var keepsSounding = false
}

enum ResponseTable {
    /// More trips of one tripwire than this within a minute are a flood: somebody or something at the sensor, and no longer single
    /// handlings. Well above what a person makes of it, about six a minute.
    static let tripsOfOneTripwire = 10
    /// More trips in all than this within a minute are one too: two sources that take turns could each stay below the other limit. One
    /// handling that several tripwires answer is one trip.
    static let tripsInAll = 15
    /// The "Signal loss" records of an armed session, and its departures'.
    static let signalLosses = 3
    static let departures = 5
    static let networkLosses = 3

    /// Whether an armed session with so many departures ends with a summary of them all, their number and their length (ADR 0134): some had no entry of their
    /// own.
    static func wantsASummary(departures number: Int) -> Bool { number > departures }

    static func kept(_ moment: KeptMoment, _ now: Situation) -> Kept {
        switch moment {
        case .aTripArrives:
            if now.isAnswering { return Kept(record: .joinsTheCapture, send: .quick) }
            return Kept(record: now.isWatching ? .onceItIsCounted : .none)
        case .aWrongPINArrives:
            return Kept(record: now.isWatching || now.isAnswering ? .ofAWrongPIN : .none)
        case .aNoisePersists:
            // Row 1, and not counted toward a flood. A photo or clip being taken comes first, an extra photo too: the noise persists, and is asked about again.
            return Kept(record: now.isWatching && !now.isAnswering && !now.isTakingAnExtraPhoto ? .itsOwn : .none)
        case .aTripIsCounted(let ofItsTripwire, let ofAll, let inAFlood, let hadItsOwn):
            guard ofItsTripwire > tripsOfOneTripwire || ofAll > tripsInAll else { return Kept(record: .itsOwn) }
            guard inAFlood else { return Kept(record: .beginsAFlood) }
            // Another tripwire than the flood's is something new, such as the cable pulled while the phone is shaken. Its records
            // count and not its trips, or trips that join would keep the next one from having its own.
            return Kept(record: ofItsTripwire > tripsOfOneTripwire || hadItsOwn ? .joinsTheFlood : .itsOwn)
        case .theCameraIsAsked(let asker):
            return Kept(picture: now.cameraIsOn ? picture(for: asker, now) : .none)
        case .aTripJoinedAFlood(let itsPhotoIsDue):
            return Kept(picture: itsPhotoIsDue ? .anExtraOne : .none)
        case .anExtraPhotoIsTaken(let photo):
            // The camera is a trip's or a wrong PIN's first, and one extra photo's at a time: this one is given up.
            guard now.cameraIsOn, !now.isAnswering, !now.isTakingAnExtraPhoto else { return Kept() }
            // One photo is enough here: the front one where both were chosen.
            switch photo {
            case .late(let lens):        return Kept(picture: .taken(.photo, from: lens))
            case .ofAFlood(let touched): return Kept(picture: .taken(.photo, from: oneLens(now, touched: touched)))
            case .ofASignalLoss:         return Kept(picture: .taken(.photo, from: oneLens(now, touched: false)))
            }
        case .aRecordIsWritten(let what):
            return Kept(send: what == .withALatePhoto ? .nothing : .quick)
        case .aRecordIsComplete(let what):
            switch what {
            case .ofATrip(let after): return Kept(send: .full(.ofATrip(after: after)))
            case .ofANoise:       return Kept(send: .full(.ofANoise))
            case .ofAFloodsPhoto: return Kept(send: .full(.ofAFloodsPhoto))
            case .ofASignalLoss:  return Kept(send: .full(.ofASignalLoss))
            case .withALatePhoto: return Kept(send: .full(.withALatePhoto))
            }
        case .theNetworksAlarmStarts, .aNetworkLossHasLasted, .aLostNetworkIsBack, .malinoisLeavesTheScreen, .malinoisIsBack:
            return keptWithinItsLimit(moment, now)
        }
    }

    /// Rows 5 to 7, of which an armed session records so many and no more.
    private static func keptWithinItsLimit(_ moment: KeptMoment, _ now: Situation) -> Kept {
        switch moment {
        case .theNetworksAlarmStarts(let alarms, let afterALongLoss, let again):
            // One "Signal loss" for each loss, however often its alarm starts, and one place among the three.
            if again { return Kept() }
            // The first three have their record. The fourth says that later ones have none, and those say nothing: the alarm sounds for each.
            if alarms <= signalLosses { return Kept(record: .aSignalLoss, picture: afterALongLoss ? .anExtraOne : .none) }
            return Kept(entry: alarms == signalLosses + 1 ? .laterSignalLossesHaveNoRecord : nil)
        case .aNetworkLossHasLasted(let number):
            guard now.aNetworkWasSeen, number <= networkLosses else { return Kept() }
            return Kept(entry: number < networkLosses ? .theNetworkIsGone : .laterNetworkLossesHaveNoRecord)
        case .aLostNetworkIsBack(let said):
            return Kept(entry: said == .gone ? .howLongTheNetworkWasGone : nil)
        case .malinoisLeavesTheScreen(let number):
            if number <= departures { return Kept(record: .aDeparture) }
            return Kept(entry: number == departures + 1 ? .laterDeparturesHaveNoRecord : nil)
        case .malinoisIsBack(let number):
            return Kept(entry: number <= departures ? .howLongItWasAway : nil)
        default:
            return Kept()
        }
    }

    static func shown(_ moment: ShownMoment, _ now: Situation) -> Shown {
        switch moment {
        case .aFloodBegins:
            return now.switchIsOn ? attack(.aFlood, now) : Shown()
        case .aFloodGoesOn:
            if now.switchIsOn, now.up == nil || now.up == .yourMessage {
                var shown = attack(.aFlood, now)
                shown.keepsSounding = now.mode.showsMessage
                return shown
            }
            // What is up stays up while the flood goes on. With the switch off, one that has faded comes back as any trip's
            // does: the phone was put down for a moment, and is handled again.
            if now.mode.showsMessage, now.up != nil { return goesOn(now) }
            return now.switchIsOn ? attack(.aFlood, now) : aWarning(now)
        case .somethingJoinsTheCapture:
            return now.up != nil ? goesOn(now) : Shown()
        case .aLongClipHasShownEnough:
            // Siren mode takes no clip. What is up goes on by what joins the clip, not by its running.
            guard now.mode != .siren, now.up == nil else { return Shown() }
            return aWarning(now)
        case .theAnswerEnds(let after):
            // Row E for a trip: what was recorded can't go out, since a network this phone had is gone. Not within two seconds of losing it, as
            // between Wi-Fi and cellular, and not where none was seen: a cellar is no attack.
            let isCutOff = now.switchIsOn && !now.aNetworkShows && now.aNetworkWasSeen && now.noneHasShownForTwoSeconds
            return isCutOff && cameAfterTheLastEnd(after, now) ? attack(.theNetwork, now) : aWarning(now)
        case .aNoisesAnswerEnds:
            // The message in Alert, as a trip's, and nothing else, whatever the switch: a fan or an air conditioner would sound a siren at night. In Siren mode not
            // the message either: with one up, the next trip's siren would not start.
            return now.mode == .alert && now.up == nil ? aWarning(now) : Shown()
        case .theNetworkIsLost:
            return Shown(change: now.isPastTheFirstScreen && now.aNetworkWasSeen && now.switchIsOn ? .isLookedAtAgain : .nothing)
        case .theNetworkIsStillLost:
            return Shown(change: isAnAlarmDue(now) ? .isLookedAtAgain : .nothing)
        case .theNetworkHasBeenGoneForLong:
            // A failed send's alarm sounds already, and stands for the loss: no second one, now or after its end.
            if now.up == .theNetwork, now.switchIsOn, !now.aNetworkShows, now.aNetworkWasSeen, !now.theLossHasHadItsAlarm { return attack(.theNetwork, now) }
            // Row E for a phone at rest. One that has just been moved is not: it may have been carried out of reach.
            return isAnAlarmDue(now) && !now.hasJustMoved ? attack(.theNetwork, now) : Shown()
        case .theNetworkIsBack:
            // Its alarm ends, and what it took over with it: the next loss has one again, or a short jam would use it up.
            return Shown(change: now.up == .theNetwork ? .ends : .nothing)
        case .aSendFailed(let send):
            // Row F: a network shows and iCloud can't be reached (ADR 0001). Only a trip's own first full send says so while somebody may be there: a
            // retry, a departure's record or a flood's photo comes at any time after. And not for a record of an earlier armed session.
            guard case .ofATrip(let after) = send.whose, cameAfterTheLastEnd(after, now), now.switchIsOn, now.aNetworkWasSeen, now.aNetworkShows,
                  now.isPastTheCard, send.isOfThisArmedSession, !send.isSentByNow else { return Shown() }
            return attack(.theNetwork, now)
        case .theTypingEnds(let somethingWaits):
            return somethingWaits && !now.isTyping ? aWarning(now) : Shown()
        case .itsTimeIsOver:
            // One of the network's that is up still has some of its two minutes: whoever asks came early.
            return now.up == .theNetwork ? attack(.theNetwork, now) : Shown(change: .ends)
        case .anAttackIsSuspected(let kind):
            return attack(kind, now)
        }
    }

    /// Whether the loss that is on now can have an alarm by its own check: on the armed screen with no trip being answered, whose own end asks
    /// otherwise; and one alarm for a loss.
    private static func isAnAlarmDue(_ now: Situation) -> Bool {
        now.isWatching && now.isPastTheCard && now.switchIsOn && !now.aNetworkShows && now.aNetworkWasSeen && now.up != .theNetwork
            && !now.theLossHasHadItsAlarm
    }

    /// Whether a trip came after the network's last alarm had run out its two minutes, or none has. One that came before starts none: its photo or its
    /// send can end minutes later, when nobody is there any more, and what shook the phone may have been the siren.
    private static func cameAfterTheLastEnd(_ after: Int, _ now: Situation) -> Bool { after == now.alarmsRunOut }

    /// Rows A to C: the owner's message. One that is up stays, whoever touches what: only the PIN stops a siren. A new one waits while
    /// somebody types, so that the owner's own disarm is not met with it; it is late then, never left out.
    private static func aWarning(_ now: Situation) -> Shown {
        guard now.mode.showsMessage else { return Shown() }
        if now.up != nil { return goesOn(now) }
        if now.isTyping { return Shown(change: .waits) }
        let siren = now.mode == .siren ? Shown.Siren.ofATrip(startsQuietly: now.startsQuietly) : .none
        return Shown(change: .starts(.yourMessage), siren: siren, lasts: aTripsTime(now))
    }

    /// Rows D to F: Malinois no longer hides, whatever the mode, and typing holds none of it back. The network's is the strongest: nothing takes
    /// its place, and its siren sounds in every mode.
    private static func attack(_ kind: AlarmKind, _ now: Situation) -> Shown {
        if now.up == .theNetwork { return Shown(change: .isUp, lasts: .untilItsOwnEnd) }
        if now.up == kind { return Shown(change: .isUp, lasts: aTripsTime(now)) }
        let isLoud = kind == .theNetwork || now.mode == .siren
        return Shown(change: .starts(kind), siren: isLoud ? .ofAnAttack : .none, lasts: kind == .theNetwork ? .untilItsOwnEnd : aTripsTime(now))
    }

    private static func goesOn(_ now: Situation) -> Shown {
        Shown(change: .goesOn, lasts: now.up == .theNetwork ? .untilItsOwnEnd : aTripsTime(now), keepsSounding: true)
    }

    private static func aTripsTime(_ now: Situation) -> Shown.Lasts {
        now.mode == .siren && now.startsQuietly ? .aMessagesTimeAfterTheRise : .aMessagesTime
    }

    /// Siren mode takes no clip, whatever sounds: what Settings and the arming screen say of clips, and whether the microphone is asked for, rest on it.
    static func takesClips(in mode: ResponseMode) -> Bool { mode != .siren }

    /// Whether an alarm that sounds can come at all in an armed session, for what is said and noted of a volume that is too low.
    static func aSirenCanSound(in mode: ResponseMode, switchIsOn: Bool) -> Bool {
        let now = Situation(mode: mode, switchIsOn: switchIsOn)
        return aWarning(now).siren != .none || (switchIsOn && attack(.theNetwork, now).siren != .none)
    }

    /// In Siren mode every alarm plays from this iPhone's speaker, whatever is connected. Alert's and Stealth's, which only a suspected attack has,
    /// plays wherever the iPhone's sound goes (ADR 0062).
    static func sirenIsFromTheSpeaker(_ now: Situation) -> Bool { now.mode == .siren }

    private static func picture(for asker: CameraAsker, _ now: Situation) -> Kept.Picture {
        // No clip in Siren mode, while a siren sounds or while the network's alarm is up: a clip can take the sound away from the siren,
        // and goes on for as long as the tampering does. A photo is there at once.
        let isLoud = !takesClips(in: now.mode) || now.isSounding || now.up == .theNetwork
        let photoOrClip = now.photoOrClip.isClip && isLoud ? .photo : now.photoOrClip
        switch asker {
        case .aWrongPIN:
            // Whoever types looks at the screen, and a photo is taken while they still do.
            return .taken(.photo, from: .front)
        case .aTrip(let touched):
            guard now.lens == .both else { return .taken(photoOrClip, from: oneLens(now, touched: touched)) }
            return now.hasTwoCamerasAtOnce ? .taken(photoOrClip, from: .both) : .taken(photoOrClip, from: .front, insteadOfBoth: true)
        case .theWarmUp(let bothFailed):
            guard now.lens == .both else { return .taken(photoOrClip, from: oneLens(now, touched: false)) }
            return .taken(photoOrClip, from: now.hasTwoCamerasAtOnce && !bothFailed ? .both : .front)
        }
    }

    /// The lens where one was chosen. Rear changes to front when a touch started the record: a screen being touched faces whoever touches it,
    /// and the rear lens then sees the floor or a palm. Auto takes the rear only while the phone lies on its screen.
    private static func oneLens(_ now: Situation, touched: Bool) -> CameraChoice {
        switch now.lens {
        case .front, .both: return .front
        case .rear:         return touched ? .front : .rear
        case .auto:         return now.liesFaceDown ? .rear : .front
        }
    }
}
