//
//  Item290EveryOrderAlarmTests.swift
//  MalinoisTests
//
//  Every order of what can happen to an armed phone, as far as the alarm goes (ADR 0126): the table that decides (`ResponseTable`) and the value
//  that holds what is up (`Alarm`), carried out as `MonitoringEngine.carryOut` does. Rules 12 to 17 of the armed phone:
//
//  12. While the tripwires run, a trip has an event of its own or joins one, and a wrong PIN has one of its own. "Nothing" is never the answer.
//  13. Every event of its own is sent before the camera is asked. With Camera on, a photo or a clip is asked for.
//  14. In Alert and Siren mode every trip shows its warning: after its photo or clip, or during a long clip; by keeping one up that is there; or
//      once the typing has ended.
//  15. In Stealth with "Alarm on suspected attack" off, nothing ever shows or sounds.
//  16. A trip's siren is ended before its time by the PIN alone, or together with the network's alarm where that has taken it over.
//  17. The network's alarm ends two minutes after its start at the latest, whatever comes meanwhile, and nothing replaces it while it is up.
//
//  That the engine sends before it asks the camera, and asks the table at these moments, is not shown here.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290EveryOrderAlarmTests: XCTestCase {

    /// Rules 14 to 17 in every order.
    func testEveryOrderOfTheAlarm() {
        var orders = EveryOrder<EveryOrderAlarmPhone>("the alarm")
        let night = EveryOrderLength.isNight
        orders.walk(from: EveryOrderAlarmPhone.starts, length: EveryOrderLength.of(7, night: 9), things: EveryOrderAlarmPhone.Thing.mostOfThem)
        orders.holds(atLeast: night ? 20_000_000 : 500_000)
    }

    /// The same rules in orders of any length, with four more things that can happen.
    func testEverySituationOfTheAlarm() {
        var orders = EveryOrder<EveryOrderAlarmPhone>("the alarm")
        orders.visitEachSituation(from: EveryOrderAlarmPhone.starts + EveryOrderAlarmPhone.startsUnderTheCard)
        orders.holds(atLeast: 40_000)
        XCTAssertNil(EveryOrder<EveryOrderAlarmPhone>.leavesSomethingOut(from: EveryOrderAlarmPhone.starts, length: 5), "what is remembered")
    }

    /// Rules 12 and 13 rest on no order: they are asked with every mix of the facts that the table looks at there.
    func testEveryTripAndWrongPINIsKeptAndPhotographed() {
        var broken: Set<String> = [], asked = 0
        func say(_ what: String, _ now: Situation) { if broken.count < 5 { broken.insert("\(what), with \(now)") } }
        for bits in 0..<(1 << 9) {
            func on(_ bit: Int) -> Bool { bits & (1 << bit) != 0 }
            for mode in ResponseMode.allCases { for lens in CameraChoice.allCases { for photoOrClip in CaptureMode.allCases {
                var now = Situation()
                now.isPastTheFirstScreen = true
                now.isAnswering = on(0)
                now.isWatching = !on(0)   // the tripwires run, and a trip is being answered or none
                now.isPastTheCard = on(1)
                now.cameraIsOn = on(2)
                now.hasTwoCamerasAtOnce = on(3)
                now.liesFaceDown = on(4)
                now.isTakingAnExtraPhoto = on(5)
                now.switchIsOn = on(6)
                now.isSounding = on(7)
                now.isTyping = on(8)
                (now.mode, now.lens, now.photoOrClip) = (mode, lens, photoOrClip)
                asked += 1
                keptByRule12(now, say)
                keptByRule13(now, say)
            } } }
        }
        XCTAssertEqual(asked, 512 * 3 * 4 * 4, "every mix - a control")
        XCTAssertEqual(broken.sorted(), [])
    }

    private func keptByRule12(_ now: Situation, _ say: (String, Situation) -> Void) {
        if ResponseTable.kept(.aTripArrives, now).record == .none { say("Rule 12: a trip leaves nothing", now) }
        if ResponseTable.kept(.aWrongPINArrives, now).record != .ofAWrongPIN { say("Rule 12: a wrong PIN has no event of its own", now) }
        for ofItsTripwire in [1, 11] { for ofAll in [1, 16] { for inAFlood in [false, true] { for hadItsOwn in [false, true] {
            let moment = KeptMoment.aTripIsCounted(ofItsTripwire: ofItsTripwire, ofAll: ofAll, inAFlood: inAFlood, hadItsOwn: hadItsOwn)
            switch ResponseTable.kept(moment, now).record {
            case .itsOwn, .beginsAFlood: break
            case .joinsTheFlood where inAFlood: break
            default: say("Rule 12: a trip that was counted has no event, and there is none to join", now)
            }
        } } } }
    }

    private func keptByRule13(_ now: Situation, _ say: (String, Situation) -> Void) {
        for what in [SentRecord.ofATrip(after: 0), .ofANoise, .ofAFloodsPhoto, .ofASignalLoss]
        where ResponseTable.kept(.aRecordIsWritten(what), now).send != .quick { say("Rule 13: an event is not sent at once", now) }
        for (who, asker) in [("a touch", CameraAsker.aTrip(touched: true)), ("a trip", .aTrip(touched: false)), ("a wrong PIN", .aWrongPIN)] {
            var isTaken = false
            if case .taken = ResponseTable.kept(.theCameraIsAsked(by: asker), now).picture { isTaken = true }
            if now.cameraIsOn, !isTaken { say("Rule 13: \(who) has no photo or clip though Camera is on", now) }
        }
    }
}

// MARK: - The phone

/// An armed phone, as far as the alarm goes.
struct EveryOrderAlarmPhone: EveryOrderPhone {
    enum Thing: String, CaseIterable {
        case aTripComes = "a trip comes"
        case somethingJoins = "another trip comes during its photo"
        case itsAnswerEnds = "the photo is done"
        case aFloodBegins = "a flood of trips begins"
        case aFloodGoesOn = "the flood goes on"
        case theNetworkGoes = "the network goes"
        case twoSecondsPass = "two seconds pass"
        case itIsGoneForLong = "the network has been gone for 30 seconds"
        case theNetworkReturns = "the network returns"
        case aSendFails = "the trip's upload fails"
        case somebodyTypes = "somebody types on the PIN pad"
        case theTypingEnds = "the typing ends"
        case itsTimeIsOver = "the time of what is up is over"
        case aLongClipGoesOn = "the clip goes on for longer"
        case aNoiseIsAnswered = "a noise that persists has its photo"
        case theCardGoes = "the Calibrated card goes"
        case theRightPIN = "the right PIN, and the phone is armed again"

        static let mostOfThem = allCases.filter { ![.aLongClipGoesOn, .aNoiseIsAnswered, .theCardGoes, .theRightPIN].contains($0) }
    }

    /// How an upload that is under way began.
    private struct Send: Hashable {
        /// As `SentRecord.ofATrip` has it.
        let after: Int
        var isOfThisArmedSession = true
    }

    let start: String
    private var now = Situation()
    private var alarm = Alarm()
    private var loss: NetworkLoss?
    private var siren = Shown.Siren.none
    /// How long what is up was told to last, where it has no end of its own.
    private var lasts = Shown.Lasts.aMessagesTime
    /// How many alarms had run out when the trip that is answered came, or the last that joined it.
    private var after = 0
    private var inAFlood = false, beginsAFlood = false
    private var send: Send?
    /// When the network's alarm that is up started, and the end it was given then.
    private var networksStart: ContinuousClock.Instant?
    /// The clock that no setting moves. The table asks no other.
    private var t = Self.began

    private static let began = ContinuousClock.now
    private static let networksTime = EngineTiming.production.networkAlarmDuration

    init(_ mode: ResponseMode, switchIsOn: Bool, startsQuietly: Bool = true, underTheCard: Bool = false) {
        start = "\(mode), the switch \(switchIsOn ? "on" : "off")" + (startsQuietly ? "" : ", loud at once") + (underTheCard ? ", the card up" : "")
        now.mode = mode
        now.switchIsOn = switchIsOn
        now.startsQuietly = startsQuietly
        now.isPastTheFirstScreen = true
        now.isPastTheCard = !underTheCard
        now.isWatching = true
        now.aNetworkWasSeen = true
    }

    static let starts = ResponseMode.allCases.flatMap { mode in [false, true].map { EveryOrderAlarmPhone(mode, switchIsOn: $0) } }
    static let startsUnderTheCard = ResponseMode.allCases.flatMap { mode in
        [false, true].map { EveryOrderAlarmPhone(mode, switchIsOn: $0, startsQuietly: false, underTheCard: true) }
    }

    // MARK: What can follow what

    func canHappen(_ thing: Thing) -> Bool {
        switch thing {
        case .aTripComes, .aNoiseIsAnswered: return !now.isAnswering
        case .somethingJoins, .itsAnswerEnds: return now.isAnswering
        case .aFloodBegins: return !now.isAnswering && !inAFlood
        case .aFloodGoesOn: return !now.isAnswering && inAFlood
        case .aLongClipGoesOn: return now.isAnswering && now.mode != .siren
        case .theNetworkGoes: return loss == nil
        case .twoSecondsPass: return loss.map { !$0.hasLasted(2, at: t) } ?? false
        case .itIsGoneForLong, .theNetworkReturns: return loss != nil
        case .aSendFails: return send != nil
        case .somebodyTypes: return !now.isTyping && now.isPastTheCard
        case .theTypingEnds: return now.isTyping
        case .itsTimeIsOver: return alarm.up != nil
        case .theCardGoes: return !now.isPastTheCard
        case .theRightPIN: return now.isPastTheCard
        }
    }

    // MARK: What it does

    private mutating func pass(_ passed: Double) { t += .seconds(passed) }

    /// The table is asked and its answer carried out, as `MonitoringEngine.carryOut` does.
    private mutating func ask(_ moment: ShownMoment) {
        now.up = alarm.current(at: t)?.kind
        now.alarmsRunOut = alarm.haveRunOut(at: t)
        now.isSounding = siren != .none
        now.aNetworkShows = loss == nil
        now.noneHasShownForTwoSeconds = loss?.hasLasted(2, at: t) ?? false
        now.theLossHasHadItsAlarm = loss.map { $0.hasHadItsAlarm || $0.isCovered } ?? false
        let shown = ResponseTable.shown(moment, now)
        endWhatIsOver()
        switch shown.change {
        case .nothing, .isLookedAtAgain:
            break
        case .starts(let kind):
            alarm.start(kind, until: shown.lasts == .untilItsOwnEnd ? t + .seconds(Self.networksTime) : nil)
            networksStart = kind == .theNetwork ? t : nil
            if kind == .theNetwork { loss?.hasHadItsAlarm = true }
            if shown.siren != .none { siren = shown.siren }
            lasts = shown.lasts
        case .goesOn, .isUp:
            if moment == .theNetworkHasBeenGoneForLong { loss?.isCovered = true }
            lasts = shown.lasts
        case .waits:
            alarm.wait(AlertCaptures())
        case .ends:
            endWhatIsUp()
        }
    }

    private mutating func endWhatIsUp() {
        _ = alarm.end(at: t)
        siren = .none
        networksStart = nil
    }

    private mutating func endWhatIsOver() {
        if alarm.up?.isOver(at: t) == true { endWhatIsUp() }
    }

    private mutating func answerBegins() {
        after = alarm.haveRunOut(at: t)
        now.isAnswering = true
        now.isWatching = false
        now.isPastTheCard = true
    }

    private mutating func answerEnds() {
        now.isAnswering = false
        now.isWatching = true
        if beginsAFlood { inAFlood = true }
        beginsAFlood = false
    }

    mutating func happens(_ thing: Thing) -> [String] {
        let was = self
        switch thing {
        case .aTripComes:
            answerBegins()
            if inAFlood { ask(.aFloodBegins) }   // another tripwire's own, in a flood
        case .somethingJoins:
            after = alarm.haveRunOut(at: t)
            ask(.somethingJoinsTheCapture)
        case .itsAnswerEnds:
            send = Send(after: after)   // its full send goes out first
            answerEnds()
            ask(.theAnswerEnds(after: after))
        case .aFloodBegins:
            answerBegins()
            beginsAFlood = true
            ask(.aFloodBegins)
        case .aFloodGoesOn:
            now.isPastTheCard = true
            ask(.aFloodGoesOn)
        case .aLongClipGoesOn:
            ask(.aLongClipHasShownEnough)
        case .aNoiseIsAnswered:
            now.isPastTheCard = true
            ask(.aNoisesAnswerEnds)
        case .theNetworkGoes:
            loss = NetworkLoss(began: t)
        case .twoSecondsPass:
            pass(2)
        case .itIsGoneForLong:
            pass(30)
            ask(.theNetworkHasBeenGoneForLong)
        case .theNetworkReturns:
            loss = nil
            ask(.theNetworkIsBack)
        case .aSendFails:
            guard let failed = send else { break }
            send = nil
            ask(.aSendFailed(FailedSend(whose: .ofATrip(after: failed.after), isSentByNow: false, isOfThisArmedSession: failed.isOfThisArmedSession)))
        case .somebodyTypes:
            now.isTyping = true
        case .theTypingEnds:
            now.isTyping = false
            if alarm.stopWaiting() != nil { ask(.theTypingEnds(somethingWaits: true)) }
        case .itsTimeIsOver:
            if let end = alarm.up?.end, end > t { pass((end - t) / .seconds(1)) }
            ask(.itsTimeIsOver)
            endWhatIsOver()
        case .theCardGoes:
            now.isPastTheCard = true
        case .theRightPIN:   // as `disarm` ends it, and `armingPrepareWatch` begins the next
            endWhatIsUp()
            _ = alarm.stopWaiting()
            send?.isOfThisArmedSession = false
            answerEnds()
            inAFlood = false
            now.isTyping = false
            alarm.forgetItsCaptures()
            loss?.isAnEarlierSessions()
        }
        return broken(was, thing)
    }

    // MARK: Rules 14 to 17

    private func broken(_ was: Self, _ thing: Thing) -> [String] {
        var broken: [String] = []
        let up = alarm.current(at: t), before = was.alarm.current(at: t)
        if now.mode == .stealth, !now.switchIsOn, alarm.up != nil || alarm.waiting != nil || siren != .none {
            broken.append("Rule 15: something shows or sounds in Stealth with the switch off")
        }
        if now.mode.showsMessage { rule14(was, thing, up, &broken) }
        if was.siren != .none, let before { rule16(was, thing, before, &broken) }
        if thing != .theRightPIN {
            if let before, before.kind == .theNetwork, thing != .theNetworkReturns, up?.number != before.number || up?.end != before.end {
                broken.append("Rule 17: something replaces the network's alarm, or moves its end")
            }
            if let up, up.kind == .theNetwork {
                let length = networksStart.flatMap { start in up.end.map { ($0 - start) / .seconds(1) } }
                if length.map({ $0 > 120 }) ?? true { broken.append("Rule 17: the network's alarm lasts for longer than two minutes") }
            }
        }
        return broken
    }

    private func rule14(_ was: Self, _ thing: Thing, _ up: Alarm.Current?, _ broken: inout [String]) {
        switch thing {
        case .itsAnswerEnds, .aFloodGoesOn, .aLongClipGoesOn:
            if up == nil, alarm.waiting == nil { broken.append("Rule 14: a trip was answered and no warning shows or waits") }
        case .theTypingEnds:
            if was.alarm.waiting != nil, up == nil { broken.append("Rule 14: a warning that waited for the typing never shows") }
        default:
            break
        }
        if alarm.waiting != nil, !now.isTyping { broken.append("Rule 14: a warning waits though nobody types") }
        if now.mode == .siren, up != nil, siren == .none { broken.append("Rule 14: in Siren mode a warning shows without its siren") }
    }

    private func rule16(_ was: Self, _ thing: Thing, _ before: Alarm.Current, _ broken: inout [String]) {
        if siren == .none {
            let mayEnd: Set<Thing> = before.kind == .theNetwork ? [.theNetworkReturns, .itsTimeIsOver, .theRightPIN] : [.itsTimeIsOver, .theRightPIN]
            if !mayEnd.contains(thing) { broken.append("Rule 16: a siren ends before its time") }
        } else if before.kind != .theNetwork, alarm.up?.number == before.number,
                  let its = Self.seconds(was.lasts), let now = Self.seconds(lasts), now < its {
            broken.append("Rule 16: a siren's time is cut short")
        }
    }

    private static func seconds(_ lasts: Shown.Lasts) -> TimeInterval? {
        MonitoringEngine.length(of: lasts, message: EngineTiming.production.alertDuration)
    }

    // MARK: What is remembered

    struct Remembered: Hashable {
        let start: String
        let up: AlarmKind?
        /// Seconds until the end of the network's alarm, nil for one with no end of its own.
        let left: Double?
        let waits: Bool
        let siren: Int
        let itsSeconds: TimeInterval?
        let lossHasLasted: Bool?
        let lossHadItsAlarm: Bool, lossIsCovered: Bool
        let answering: Bool, pastTheCard: Bool, typing: Bool, inAFlood: Bool, beginsAFlood: Bool
        /// Whether an alarm has run out since the trip came, and since the one whose upload is under way.
        let ranOutSinceTheTrip: Bool, ranOutSinceTheSend: Bool?, sendIsThisSessions: Bool?
    }

    var remembered: Remembered {
        let ranOut = alarm.haveRunOut(at: t)
        let kind = switch siren { case .none: 0; case .ofATrip(let quiet): quiet ? 1 : 2; case .ofAnAttack: 3 }
        return Remembered(start: start, up: alarm.up?.kind, left: alarm.up?.end.map { max(($0 - t) / .seconds(1), 0) }, waits: alarm.waiting != nil,
                          siren: kind, itsSeconds: alarm.up == nil ? nil : Self.seconds(lasts), lossHasLasted: loss?.hasLasted(2, at: t),
                          lossHadItsAlarm: loss?.hasHadItsAlarm ?? false, lossIsCovered: loss?.isCovered ?? false,
                          answering: now.isAnswering, pastTheCard: now.isPastTheCard, typing: now.isTyping, inAFlood: inAFlood, beginsAFlood: beginsAFlood,
                          ranOutSinceTheTrip: now.isAnswering && after != ranOut, ranOutSinceTheSend: send.map { $0.after != ranOut },
                          sendIsThisSessions: send?.isOfThisArmedSession)
    }
}
