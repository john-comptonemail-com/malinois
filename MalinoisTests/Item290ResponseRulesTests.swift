//
//  Item290ResponseRulesTests.swift
//  MalinoisTests
//
//  BACKLOG 290, what Malinois does when something trips, in one place (docs/design/1.17/response-table.md, Appendix E's steps 2 and 3; ADR
//  0126): the table and the rules it took the place of, asked about every combination of the facts each looks at. `Before` holds those
//  rules, copied from the app's code before they left it, with their names there. They agree but where one of the page's changes has
//  come since: the test names it, and what it changes. What the app does with an answer is held by Item290ResponseTodayTests and, for the
//  changes, by Item290ResponseVisibleTests, which go in by a trip and not by a rule.
//

import XCTest
@testable import Malinois

final class Item290ResponseRulesTests: XCTestCase {

    // MARK: - Which record: rows 1 to 4

    /// `handleTrip`, `fireTrigger`, `isFlooding` with `isFloodCount` and `isAggregateFlood`, `handleFloodTrigger`; `noteWrongDisarmPIN`.
    private enum Before {
        static func isFloodCount(_ count: Int) -> Bool { count > 10 }
        static func isAggregateFlood(_ triggerCount: Int) -> Bool { triggerCount > 15 }

        static func trip(capturingUntilClear: Bool, phase: SessionPhase, ofItsTripwire: Int, ofAll: Int, inAFlood: Bool) -> Kept.Record {
            if capturingUntilClear { return .joinsTheCapture }
            if phase.state == .triggered { return .joinsTheCapture }
            guard phase.runningAndIdle else { return .none }
            guard isFloodCount(ofItsTripwire) || isAggregateFlood(ofAll) else { return .itsOwn }
            return inAFlood ? .joinsTheFlood : .beginsAFlood
        }

        static func wrongPIN(capturingUntilClear: Bool, phase: SessionPhase) -> Kept.Record {
            if phase.state == .triggered || capturingUntilClear { return .joinsTheCapture }
            guard phase.runningAndIdle else { return .none }
            return .ofAWrongPIN
        }
    }

    /// `captureModeForNow`, `resolvedCaptureCamera`, `engineWarmUpTarget`, `mayRunCadenceCapture`, `respond`'s choice, and the lens of
    /// `captureFloodEvidence` and `captureBlackoutEvidence`, which each wrote it out.
    private enum PictureBefore {
        static func captureModeForNow(configured: CaptureMode, sirenResponse: Bool, sirenSounding: Bool, escalationForcesSiren: Bool) -> CaptureMode {
            guard configured.isClip else { return configured }
            return (sirenResponse || sirenSounding || escalationForcesSiren) ? .photo : configured
        }

        static func resolvedCaptureCamera(choice: CameraChoice, faceDown: Bool, touched: Bool) -> CameraChoice {
            switch choice {
            case .front, .both: return choice
            case .rear:         return touched ? .front : .rear
            case .auto:         return faceDown ? .rear : .front
            }
        }

        static func modeNow(_ now: Situation) -> CaptureMode {
            captureModeForNow(configured: now.photoOrClip, sirenResponse: now.mode == .siren, sirenSounding: now.isSounding,
                              escalationForcesSiren: now.up == .theNetwork)
        }

        static func picture(for asker: CameraAsker, _ now: Situation) -> Kept.Picture {
            guard now.cameraIsOn else { return .none }
            switch asker {
            case .aWrongPIN, .aTrip:
                let wrongPIN = asker == .aWrongPIN
                let mode: CaptureMode = wrongPIN ? .photo : modeNow(now)
                let position: CameraChoice = wrongPIN ? .front : now.lens
                switch position {
                case .front, .rear, .auto:
                    return .taken(mode, from: resolvedCaptureCamera(choice: position, faceDown: now.liesFaceDown, touched: asker == .aTrip(touched: true)))
                case .both:
                    return now.hasTwoCamerasAtOnce ? .taken(mode, from: .both) : .taken(mode, from: .front, insteadOfBoth: true)
                }
            case .theWarmUp(let bothFailed):
                switch now.lens {
                case .both: return .taken(modeNow(now), from: now.hasTwoCamerasAtOnce && !bothFailed ? .both : .front)
                case .rear: return .taken(modeNow(now), from: .rear)
                case .auto: return .taken(modeNow(now), from: now.liesFaceDown ? .rear : .front)
                default:    return .taken(modeNow(now), from: .front)
                }
            }
        }

        static func extra(_ photo: ExtraPhoto, _ now: Situation) -> Kept.Picture {
            let mayRunCadenceCapture = !now.isAnswering && !now.isTakingAnExtraPhoto
            guard now.cameraIsOn, mayRunCadenceCapture else { return .none }
            if case .late(let lens) = photo { return .taken(.photo, from: lens) }
            switch now.lens {
            case .rear: return .taken(.photo, from: .rear)
            case .auto: return .taken(.photo, from: now.liesFaceDown ? .rear : .front)
            default:    return .taken(.photo, from: .front)
            }
        }
    }

    private static let phases: [SessionPhase] = [.disarmed, .guidedAccessCheck, .countdown, .calibrating, .card, .watching, .responding]

    /// The facts of `phase` as `MonitoringEngine.situation()` gathers them.
    private func facts(_ phase: SessionPhase, capturingUntilClear: Bool) -> Situation {
        var now = Situation()
        now.isWatching = phase.runningAndIdle
        now.isAnswering = phase == .responding || capturingUntilClear
        return now
    }

    /// 7 phases, a long clip or none, 4 counts of each kind on both sides of each limit, a flood's record open or not, a record of the tripwire's own in the last
    /// minute or none: 896 trips and 14 wrong PINs. Each gets the record it got before, but for change 2: a trip that would join a flood has its own where its
    /// tripwire had none in the last minute and is not over its own limit. Red: those joined. And since 1.18 a wrong PIN during a photo or clip has its own.
    /// Red: it joined.
    func testEachTripAndWrongPINGetsItsRecord() {
        var seen: [String: Int] = [:], ofChange2 = 0, ofItsOwnNow = 0
        for phase in Self.phases {
            for untilClear in [false, true] {
                let now = facts(phase, capturingUntilClear: untilClear)
                let wrongPIN = ResponseTable.kept(.aWrongPINArrives, now).record
                let before = Before.wrongPIN(capturingUntilClear: untilClear, phase: phase)
                if before == .joinsTheCapture { ofItsOwnNow += 1 }
                XCTAssertEqual(wrongPIN, before == .joinsTheCapture ? .ofAWrongPIN : before, "a wrong PIN at \(phase), a long clip: \(untilClear)")
                seen["PIN \(wrongPIN)", default: 0] += 1
                for facts in 0..<64 {
                    let ofItsTripwire = [1, 10, 11, 40][facts & 3], ofAll = [1, 15, 16, 40][facts >> 2 & 3], inAFlood = facts & 16 != 0, hadItsOwn = facts & 32 != 0
                    var record = ResponseTable.kept(.aTripArrives, now).record
                    if record == .onceItIsCounted {
                        record = ResponseTable.kept(.aTripIsCounted(ofItsTripwire: ofItsTripwire, ofAll: ofAll, inAFlood: inAFlood, hadItsOwn: hadItsOwn), now).record
                    }
                    var expected = Before.trip(capturingUntilClear: untilClear, phase: phase, ofItsTripwire: ofItsTripwire, ofAll: ofAll, inAFlood: inAFlood)
                    if expected == .joinsTheFlood, ofItsTripwire <= 10, !hadItsOwn {
                        expected = .itsOwn
                        ofChange2 += 1
                    }
                    XCTAssertEqual(record, expected, "a trip at \(phase), a long clip: \(untilClear), \(ofItsTripwire) of its own, \(ofAll) of all, a flood: \(inAFlood), "
                                   + "a record of its own: \(hadItsOwn)")
                    seen["trip \(record)", default: 0] += 1
                }
            }
        }
        XCTAssertEqual(seen.values.reduce(0, +), 896 + 14, "every combination - a control")
        XCTAssertEqual(ofChange2, 8, "change 2's: on the armed screen and under the card, 1 and 10 of its own, 16 and 40 in all - a control")
        XCTAssertEqual(ofItsOwnNow, 8, "1.18's: while a trip is answered, and in every phase with a long clip - a control")
        XCTAssertEqual(Set(seen.keys), ["PIN none", "PIN ofAWrongPIN", "trip none", "trip joinsTheCapture", "trip itsOwn",
                                        "trip beginsAFlood", "trip joinsTheFlood"], "every answer is met - a control")
    }

    // MARK: - Photo or clip, and the lens

    /// Every setting of the camera and the mode, with each of the facts a picture rests on, for each who asks. As before, but for change 2: a flood's
    /// photo that a touch brings is the front camera's where Rear is chosen, as any photo that a touch starts.
    func testEachPictureIsTheOneTakenBefore() {
        var asked = 0
        var different: [String] = []
        let askers: [CameraAsker] = [.aTrip(touched: false), .aTrip(touched: true), .aWrongPIN, .theWarmUp(bothFailed: false), .theWarmUp(bothFailed: true)]
        let extras: [ExtraPhoto] = [.ofAFlood(touched: false), .ofAFlood(touched: true), .ofASignalLoss, .late(from: .front), .late(from: .rear)]
        for lens in CameraChoice.allCases {
            for facts in 0..<128 {
                var now = Situation()
                now.lens = lens
                now.cameraIsOn = facts & 1 != 0
                now.hasTwoCamerasAtOnce = facts & 2 != 0
                now.liesFaceDown = facts & 4 != 0
                now.isTakingAnExtraPhoto = facts & 8 != 0
                now.isAnswering = facts & 16 != 0
                now.isSounding = facts & 32 != 0
                now.up = facts & 64 != 0 ? .theNetwork : nil
                for mode in ResponseMode.allCases {
                    now.mode = mode
                    for photoOrClip in CaptureMode.allCases {
                        now.photoOrClip = photoOrClip
                        for asker in askers {
                            asked += 1
                            let picture = ResponseTable.kept(.theCameraIsAsked(by: asker), now).picture
                            if picture != PictureBefore.picture(for: asker, now) { different.append("\(asker), \(now): \(picture)") }
                        }
                        for extra in extras {
                            asked += 1
                            let picture = ResponseTable.kept(.anExtraPhotoIsTaken(extra), now).picture
                            var expected = PictureBefore.extra(extra, now)
                            if extra == .ofAFlood(touched: true), expected == .taken(.photo, from: .rear), lens == .rear { expected = .taken(.photo, from: .front) }
                            if picture != expected { different.append("\(extra), \(now): \(picture)") }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(asked, CameraChoice.allCases.count * 128 * ResponseMode.allCases.count * CaptureMode.allCases.count * 10, "every combination - a control")
        XCTAssertEqual(different.count, 0, different.prefix(5).joined(separator: "\n"))
        XCTAssertEqual(ResponseTable.kept(.aTripJoinedAFlood(itsPhotoIsDue: true), Situation()).picture, .anExtraOne)
        XCTAssertEqual(ResponseTable.kept(.aTripJoinedAFlood(itsPhotoIsDue: false), Situation()).picture, .none)
    }

    // MARK: - What shows and sounds: a trip's warning, the one that waits, a flood's

    private enum AlertAction { case none, present, extend, deferred }

    /// The alarm as it was before: what was up, and what each step did to it. The functions are the app's, their names and their order kept.
    private struct AlarmBefore: Equatable {
        var mode: ResponseMode, jammingResponse: Bool, sirenRampUp: Bool
        var alertActive: Bool, escalation: Escalation?, isTyping: Bool
        var alertOwedAfterEntry = false
        /// What was done: the siren asked for, one that should sound kept sounding, and the time to the end asked for last.
        var siren = "", isKeptSounding = false, end: TimeInterval?

        func alertAction(activeEntry: Bool) -> AlertAction {
            guard mode.showsMessage else { return .none }
            if alertActive { return .extend }
            return activeEntry ? .deferred : .present
        }
        mutating func presentAlert() {
            alertActive = true
            if mode == .siren { siren = sirenRampUp ? "quiet, then loud" : "loud" }
            scheduleAlertDismiss()
        }
        mutating func extendAlertWindow() {
            guard alertActive else { return }
            isKeptSounding = true
            scheduleAlertDismiss()
        }
        mutating func warn() {
            switch alertAction(activeEntry: isTyping) {
            case .present: presentAlert()
            case .extend: extendAlertWindow()
            case .deferred: alertOwedAfterEntry = true
            case .none: break
            }
        }
        mutating func scheduleAlertDismiss() { end = mode == .siren && sirenRampUp ? 10 + 10 + 8 : 8 }
        mutating func escalate(_ reason: Escalation) {
            if escalation == .blackout { return }
            if escalation == reason {
                if reason != .blackout { scheduleAlertDismiss() }
                return
            }
            escalation = reason
            alertActive = true
            if reason == .blackout || mode == .siren { siren = "an attack's" }
            if reason != .blackout { scheduleAlertDismiss() }
        }
        mutating func dismissAlert() {
            guard escalation != .blackout else { return }
            escalation = nil
            alertActive = false
        }

        mutating func standDownBlackout() {
            guard escalation == .blackout else { return }
            escalation = nil
            alertActive = false
        }

        mutating func now(_ moment: ShownMoment) {
            switch moment {
            case .aFloodBegins:   // respond
                if jammingResponse { escalate(.flood) }
            case .aFloodGoesOn:   // handleFloodTrigger, tripExtendConfiguredFloodAlert
                if jammingResponse { escalate(.flood) }
                warn()   // the page's change 7: one that faded comes back, or waits for the typing. Before, it was only extended
            case .somethingJoinsTheCapture:   // handleTrip, noteWrongDisarmPIN
                extendAlertWindow()
            case .aLongClipHasShownEnough:   // untilClearClipReachedWarningTime
                guard mode != .siren else { return }
                switch alertAction(activeEntry: isTyping) {
                case .present: presentAlert()
                case .deferred: alertOwedAfterEntry = true
                case .extend, .none: break
                }
            case .theAnswerEnds:   // tripFinishCapturedResponse
                warn()
            case .theTypingEnds(let somethingWaits):   // presentOwedAlertIfDue
                guard somethingWaits, !isTyping else { return }
                switch alertAction(activeEntry: false) {
                case .present: presentAlert()
                case .extend: extendAlertWindow()
                case .none, .deferred: break
                }
            case .itsTimeIsOver:
                dismissAlert()
            case .anAttackIsSuspected(let kind):
                escalate(kind == .theNetwork ? .blackout : .flood)
            case .theNetworkIsBack:
                standDownBlackout()
            default:
                XCTFail("not one of these: \(moment)")
            }
        }

        /// What `MonitoringEngine.carryOut` does with an answer.
        mutating func carryOut(_ shown: Shown) {
            if shown.keepsSounding { isKeptSounding = true }
            func end(_ lasts: Shown.Lasts) -> TimeInterval? { MonitoringEngine.length(of: lasts, message: 8, hold: 10, rise: 10) ?? self.end }
            switch shown.change {
            case .nothing, .isLookedAtAgain:
                break
            case .isUp:
                self.end = end(shown.lasts)
            case .starts(let kind):
                alertActive = true
                escalation = kind == .theNetwork ? .blackout : kind == .aFlood ? .flood : escalation
                switch shown.siren {
                case .none: break
                case .ofATrip(let startsQuietly): siren = startsQuietly ? "quiet, then loud" : "loud"
                case .ofAnAttack: siren = "an attack's"
                }
                self.end = end(shown.lasts)
            case .goesOn:
                self.end = end(shown.lasts)
            case .waits:
                alertOwedAfterEntry = true
            case .ends:
                escalation = nil
                alertActive = false
            }
        }

        /// The same for anybody who looks: an end asked for while the network's alarm is up ended nothing.
        func seen() -> AlarmBefore {
            var seen = self
            if escalation == .blackout { seen.end = nil }
            return seen
        }
    }

    /// Three modes, the switch, the quiet start, nothing or each alarm up, typing or not: 96 situations at ten moments.
    func testWhatShowsAndSoundsIsWhatDidBefore() {
        let moments: [ShownMoment] = [.aFloodBegins, .aFloodGoesOn, .somethingJoinsTheCapture, .aLongClipHasShownEnough, .theAnswerEnds(after: 0),
                                      .theTypingEnds(somethingWaits: false), .theTypingEnds(somethingWaits: true), .itsTimeIsOver, .theNetworkIsBack,
                                      .anAttackIsSuspected(.aFlood), .anAttackIsSuspected(.theNetwork)]
        var asked = 0
        for mode in ResponseMode.allCases {
            for facts in 0..<8 {
                for up in [nil, AlarmKind.yourMessage, .aFlood, .theNetwork] {
                    var now = Situation()
                    now.mode = mode
                    now.switchIsOn = facts & 1 != 0
                    now.startsQuietly = facts & 2 != 0
                    now.isTyping = facts & 4 != 0
                    now.up = up
                    let start = AlarmBefore(mode: mode, jammingResponse: now.switchIsOn, sirenRampUp: now.startsQuietly, alertActive: up != nil,
                                            escalation: up == .theNetwork ? .blackout : up == .aFlood ? .flood : nil, isTyping: now.isTyping)
                    for moment in moments {
                        asked += 1
                        var before = start, after = start
                        before.now(moment)
                        after.carryOut(ResponseTable.shown(moment, now))
                        XCTAssertEqual(after.seen(), before.seen(), "\(moment), \(now)")
                    }
                }
            }
        }
        XCTAssertEqual(asked, 1_056, "every combination - a control")
    }

    // MARK: - Step 4: the alarm and the network's loss as two values

    /// What can happen to the alarm, one after the other.
    private enum Happens: CaseIterable {
        case aTripIsAnswered, somethingJoins, aFloodBegins, aFloodGoesOn, theNetworkGoes, twoSecondsPass, itIsGoneForLong, theNetworkReturns, aSendFails,
             somebodyTypes, theTypingEnds, itsTimeIsOver
    }

    /// The engine's flags as they were, with the rules that moved them: `escalation`, `alertActive`, `alertOwedAfterEntry`, `offlineSince`.
    private struct FlagsBefore {
        var alarm: AlarmBefore
        var isOffline = false, isOfflineForTwoSeconds = false

        mutating func step(_ happens: Happens) {
            let jammingResponse = alarm.jammingResponse
            switch happens {
            case .aTripIsAnswered:
                if NetworkBefore.shouldGoLoudOnFailedExfil(jammingResponse: jammingResponse, online: !isOffline, connectionSeenWhileArmed: true,
                                                           offlineFor: isOfflineForTwoSeconds ? 2 : 0) {
                    alarm.escalate(.blackout)
                } else { alarm.now(.theAnswerEnds(after: 0)) }
            case .somethingJoins: alarm.now(.somethingJoinsTheCapture)
            case .aFloodBegins: alarm.now(.aFloodBegins)
            case .aFloodGoesOn: alarm.now(.aFloodGoesOn)
            case .theNetworkGoes: isOffline = true
            case .twoSecondsPass: isOfflineForTwoSeconds = isOffline
            case .itIsGoneForLong:
                if NetworkBefore.shouldEscalateBlackout(armed: true, enabled: jammingResponse, online: !isOffline, connectionSeenWhileArmed: true,
                                                        stationary: true, alreadyEscalated: alarm.escalation == .blackout) { alarm.escalate(.blackout) }
            case .theNetworkReturns:
                (isOffline, isOfflineForTwoSeconds) = (false, false)
                alarm.standDownBlackout()
            case .aSendFails:
                if jammingResponse && !isOffline { alarm.escalate(.blackout) }
            case .somebodyTypes: alarm.isTyping = true
            case .theTypingEnds:
                alarm.isTyping = false
                let isOwed = alarm.alertOwedAfterEntry
                alarm.alertOwedAfterEntry = false
                alarm.now(.theTypingEnds(somethingWaits: isOwed))
            case .itsTimeIsOver: alarm.dismissAlert()
            }
        }
    }

    /// The two values, moved as `MonitoringEngine` moves them, by the table's answers.
    private struct Values {
        var now: Situation
        var alarm = Alarm()
        var loss: NetworkLoss?
        private static let now = ContinuousClock.now

        mutating func ask(_ moment: ShownMoment) {
            now.up = alarm.up?.kind
            now.aNetworkShows = loss == nil
            now.theLossHasHadItsAlarm = loss.map { $0.hasHadItsAlarm || $0.isCovered } ?? false
            switch ResponseTable.shown(moment, now).change {
            case .starts(let kind):
                alarm.start(kind)
                if kind == .theNetwork { loss?.hasHadItsAlarm = true }
            case .waits: alarm.wait(AlertCaptures())
            case .ends: _ = alarm.end(at: Self.now)
            case .isUp: if moment == .theNetworkHasBeenGoneForLong { loss?.isCovered = true }
            case .nothing, .goesOn, .isLookedAtAgain: break
            }
        }

        mutating func step(_ happens: Happens) {
            switch happens {
            case .aTripIsAnswered: ask(.theAnswerEnds(after: 0))
            case .somethingJoins: ask(.somethingJoinsTheCapture)
            case .aFloodBegins: ask(.aFloodBegins)
            case .aFloodGoesOn: ask(.aFloodGoesOn)
            case .theNetworkGoes: if loss == nil { loss = NetworkLoss(began: Self.now) }
            case .twoSecondsPass: now.noneHasShownForTwoSeconds = loss?.hasLasted(2, at: Self.now + .seconds(2)) ?? false
            case .itIsGoneForLong: ask(.theNetworkHasBeenGoneForLong)
            case .theNetworkReturns:
                loss = nil
                now.noneHasShownForTwoSeconds = false
                ask(.theNetworkIsBack)
            case .aSendFails:
                ask(.aSendFailed(FailedSend(whose: .ofATrip(after: 0), isSentByNow: false, isOfThisArmedSession: true)))
            case .somebodyTypes: now.isTyping = true
            case .theTypingEnds:
                now.isTyping = false
                if alarm.stopWaiting() != nil { ask(.theTypingEnds(somethingWaits: true)) }
            case .itsTimeIsOver: ask(.itsTimeIsOver)
            }
        }
    }

    /// Everything that can happen, in every order of up to four, in each mode and with the switch on and off: 135,720 steps. What is up and what
    /// waits show what the flags did after each.
    func testInEveryOrderTheTwoValuesShowWhatTheFlagsDid() {
        var steps = 0, different: [String] = []
        func go(_ flags: FlagsBefore, _ values: Values, _ path: [Happens]) {
            guard path.count < 4 else { return }
            for happens in Happens.allCases {
                steps += 1
                var flags = flags, values = values
                flags.step(happens)
                values.step(happens)
                let isTheSame = flags.alarm.alertActive == (values.alarm.up != nil) && flags.alarm.escalation == values.alarm.up?.kind.escalation
                    && flags.alarm.alertOwedAfterEntry == (values.alarm.waiting != nil) && flags.isOffline == (values.loss != nil)
                if !isTheSame { different.append("\(values.now.mode), \(path + [happens])") }
                go(flags, values, path + [happens])
            }
        }
        for mode in ResponseMode.allCases {
            for switchIsOn in [false, true] {
                var now = Situation()
                now.mode = mode
                now.switchIsOn = switchIsOn
                now.isWatching = true
                now.isPastTheCard = true
                now.aNetworkWasSeen = true
                go(FlagsBefore(alarm: AlarmBefore(mode: mode, jammingResponse: switchIsOn, sirenRampUp: true, alertActive: false, escalation: nil, isTyping: false)),
                   Values(now: now), [])
            }
        }
        XCTAssertEqual(steps, 6 * (12 + 144 + 1_728 + 20_736), "every order - a control")
        XCTAssertEqual(different.count, 0, different.prefix(5).joined(separator: "\n"))
    }

    /// Each start has a number of its own; what takes over keeps the captures; what waits outlasts what is up, and is one however often it comes.
    func testTheAlarmByItself() {
        func captures(saved: Bool) -> AlertCaptures {
            var captures = AlertCaptures()
            captures.note(saved ? .saved : .failed)
            return captures
        }
        var alarm = Alarm()
        alarm.note(captures(saved: true))
        XCTAssertNil(alarm.up, "nothing is up: nothing is noted")
        alarm.start(.yourMessage)
        alarm.note(captures(saved: false))
        XCTAssertEqual(alarm.up?.number, 1)
        alarm.start(.theNetwork)
        XCTAssertEqual(alarm.up?.number, 2)
        XCTAssertEqual(alarm.up?.captures, captures(saved: false), "for whoever looks it is one alert")
        alarm.wait(captures(saved: true))
        alarm.wait(captures(saved: false))
        XCTAssertEqual(alarm.end(at: .now)?.kind, .theNetwork)
        XCTAssertNil(alarm.up)
        var both = captures(saved: true)
        both.merge(captures(saved: false))
        XCTAssertEqual(alarm.stopWaiting(), both, "what waited comes once, with both")
        XCTAssertNil(alarm.stopWaiting())
        XCTAssertNil(alarm.end(at: .now))
        alarm.start(.aFlood)
        XCTAssertEqual(alarm.up?.number, 3, "never a number again")
        XCTAssertEqual(alarm.up?.captures, AlertCaptures(), "and with captures of its own")
        alarm.note(captures(saved: false))
        alarm.wait(captures(saved: true))
        alarm.forgetItsCaptures()
        XCTAssertEqual(alarm.up, Alarm.Current(number: 3, kind: .aFlood), "an arm forgets the captures, and ends nothing")
        XCTAssertEqual(alarm.stopWaiting(), AlertCaptures(), "nor what waits")
    }

    /// The end it is given is told by the clock alone: up to it the alarm is up, from it on it is not, ended yet or not. One that is ended sooner, by the
    /// PIN or the network's return, has not run out.
    func testTheAlarmsOwnEnd() {
        let start = ContinuousClock.now
        func after(_ seconds: Double) -> ContinuousClock.Instant { start + .seconds(seconds) }
        var alarm = Alarm()
        alarm.start(.theNetwork, until: after(120))
        XCTAssertEqual(alarm.current(at: after(119))?.kind, .theNetwork)
        XCTAssertNil(alarm.current(at: after(120)))
        XCTAssertEqual([119, 120, 121].map { alarm.haveRunOut(at: after($0)) }, [0, 1, 1])
        XCTAssertEqual(alarm.end(at: after(119))?.kind, .theNetwork)
        XCTAssertEqual(alarm.haveRunOut(at: after(500)), 0, "ended sooner")
        alarm.start(.theNetwork, until: after(120))
        _ = alarm.end(at: after(121))
        XCTAssertEqual(alarm.haveRunOut(at: after(122)), 1, "counted once")
        alarm.start(.aFlood)
        XCTAssertEqual(alarm.current(at: after(9_999))?.kind, .aFlood, "no other has such an end")
        XCTAssertEqual(alarm.haveRunOut(at: after(9_999)), 1)
        XCTAssertEqual(ResponseTable.shown(.itsTimeIsOver, Situation(up: .theNetwork)), Shown(change: .isUp, lasts: .untilItsOwnEnd),
                       "a timer that comes early sets it again")
    }

    /// A phone is armed while the network is gone: what an earlier armed session did about the loss is not this one's.
    func testAnArmForgetsWhatWasDoneAboutALoss() {
        var loss = NetworkLoss(began: .now)
        loss.hasHadItsAlarm = true
        loss.isCovered = true
        loss.wasLookedAt = true
        loss.isInTheLog()
        loss.isAnEarlierSessions()
        XCTAssertFalse(loss.hasHadItsAlarm)
        XCTAssertFalse(loss.isCovered)
        XCTAssertFalse(loss.wasLookedAt)
        XCTAssertEqual(loss.said, .nothing)
    }

    /// A trip that came before the network's last alarm ran out starts none, by its answer's end or by a failed send; one that came after it does.
    func testATripFromBeforeTheLastEndStartsNoNetworksAlarm() {
        for runOut in 0...3 {
            for after in 0...runOut {
                var now = Situation()
                (now.switchIsOn, now.aNetworkWasSeen, now.isPastTheCard, now.noneHasShownForTwoSeconds) = (true, true, true, true)
                now.alarmsRunOut = runOut
                now.aNetworkShows = false
                XCTAssertEqual(ResponseTable.shown(.theAnswerEnds(after: after), now).change == .starts(.theNetwork), after == runOut, "\(after) of \(runOut)")
                now.aNetworkShows = true
                let send = FailedSend(whose: .ofATrip(after: after), isSentByNow: false, isOfThisArmedSession: true)
                XCTAssertEqual(ResponseTable.shown(.aSendFailed(send), now).change == .starts(.theNetwork), after == runOut, "a send, \(after) of \(runOut)")
            }
        }
    }

    // MARK: - The network's alarm: a loss, a trip's end, a failed send

    /// `shouldEscalateBlackout`, `shouldGoLoudOnFailedExfil`, `pushFailureResponse` with the cases it was read with, and the two questions
    /// before the check on a lost network. Each says whether the network's alarm was asked for.
    private enum NetworkBefore {
        static func shouldEscalateBlackout(armed: Bool, enabled: Bool, online: Bool, connectionSeenWhileArmed: Bool, stationary: Bool,
                                           alreadyEscalated: Bool) -> Bool {
            armed && enabled && !online && connectionSeenWhileArmed && stationary && !alreadyEscalated
        }
        static func shouldGoLoudOnFailedExfil(jammingResponse: Bool, online: Bool, connectionSeenWhileArmed: Bool, offlineFor: TimeInterval) -> Bool {
            jammingResponse && !online && connectionSeenWhileArmed && offlineFor >= 2
        }
        /// With the page's change 3: a trip's own full send alone. Before, any but that of a "Signal loss".
        static func goesLoud(_ send: FailedSend, jammingResponse: Bool, connectionSeenWhileArmed: Bool, online: Bool, watching: Bool) -> Bool {
            guard jammingResponse, connectionSeenWhileArmed, online, watching, send.isOfThisArmedSession else { return false }
            return send.whose == .ofATrip(after: 0) && !send.isSentByNow
        }
        static func isScheduled(countdownHasBegun: Bool, connectionSeenWhileArmed: Bool, jammingResponse: Bool) -> Bool {
            countdownHasBegun && connectionSeenWhileArmed && jammingResponse
        }
        static func isRescheduled(phase: SessionPhase, online: Bool, blackoutEscalated: Bool, connectionSeenWhileArmed: Bool, jammingResponse: Bool) -> Bool {
            phase == .watching && !online && !blackoutEscalated && connectionSeenWhileArmed && jammingResponse
        }
    }

    /// Every stage, what is up, the switch, the mode, typing or not, and the four facts of the network and of Motion.
    func testTheNetworksAlarmStartsWhereItDidBefore() {
        func isTheNetworks(_ shown: Shown) -> Bool {   // started, or up already: the same alarm was asked for
            shown.change == .starts(.theNetwork) || (shown.change == .isUp && shown.lasts == .untilItsOwnEnd)
        }
        var asked = 0
        for phase in Self.phases {
            for up in [nil, AlarmKind.yourMessage, .aFlood, .theNetwork] {
                for mode in ResponseMode.allCases {
                    for facts in 0..<64 {
                        asked += 1
                        var now = self.facts(phase, capturingUntilClear: false)
                        now.isPastTheFirstScreen = phase.countdownHasBegun
                        now.isPastTheCard = phase.covert
                        now.up = up
                        now.mode = mode
                        now.switchIsOn = facts & 1 != 0
                        now.aNetworkShows = facts & 2 != 0
                        now.aNetworkWasSeen = facts & 4 != 0
                        now.noneHasShownForTwoSeconds = facts & 8 != 0
                        now.hasJustMoved = facts & 16 != 0
                        now.isTyping = facts & 32 != 0
                        let what = "\(phase), \(now)"
                        XCTAssertEqual(ResponseTable.shown(.theNetworkHasBeenGoneForLong, now).change == .starts(.theNetwork),
                                       NetworkBefore.shouldEscalateBlackout(armed: phase == .watching, enabled: now.switchIsOn, online: now.aNetworkShows,
                                                                            connectionSeenWhileArmed: now.aNetworkWasSeen, stationary: !now.hasJustMoved,
                                                                            alreadyEscalated: up == .theNetwork), what)
                        XCTAssertEqual(isTheNetworks(ResponseTable.shown(.theAnswerEnds(after: 0), now)),
                                       NetworkBefore.shouldGoLoudOnFailedExfil(jammingResponse: now.switchIsOn, online: now.aNetworkShows,
                                                                               connectionSeenWhileArmed: now.aNetworkWasSeen,
                                                                               offlineFor: now.noneHasShownForTwoSeconds ? 2 : 1.9), what)
                        XCTAssertEqual(ResponseTable.shown(.theNetworkIsLost, now).change == .isLookedAtAgain,
                                       NetworkBefore.isScheduled(countdownHasBegun: phase.countdownHasBegun, connectionSeenWhileArmed: now.aNetworkWasSeen,
                                                                 jammingResponse: now.switchIsOn), what)
                        XCTAssertEqual(ResponseTable.shown(.theNetworkIsStillLost, now).change == .isLookedAtAgain,
                                       NetworkBefore.isRescheduled(phase: phase, online: now.aNetworkShows, blackoutEscalated: up == .theNetwork,
                                                                   connectionSeenWhileArmed: now.aNetworkWasSeen, jammingResponse: now.switchIsOn), what)
                        for its in 0..<4 {
                            for whose in [FullSend.ofATrip(after: 0), .ofAFloodsPhoto, .withALatePhoto, .again, .ofASignalLoss] {
                                let send = FailedSend(whose: whose, isSentByNow: its & 1 != 0, isOfThisArmedSession: its & 2 != 0)
                                XCTAssertEqual(isTheNetworks(ResponseTable.shown(.aSendFailed(send), now)),
                                               NetworkBefore.goesLoud(send, jammingResponse: now.switchIsOn, connectionSeenWhileArmed: now.aNetworkWasSeen,
                                                                      online: now.aNetworkShows, watching: phase.covert), "\(send), \(what)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(asked, 5_376, "every combination - a control")
    }

    /// Of an upload's end only two are not quiet: iCloud's refusal, which Home shows, and a failure on the network, which the table judges.
    func testAnUploadsEndIsReadAsBefore() {
        for state in [CloudSyncState.pending, .synced, .localOnly] {
            for isStateChange in [false, true] {
                for interference in [nil, false, true] {
                    let before: MonitoringCloudCoordinator.PushFailureResponse
                    if state != .localOnly || isStateChange { before = .stayQuiet } else if interference == false { before = .surfaceRefusal } else {
                        before = interference == true ? .failedOnTheNetwork : .stayQuiet
                    }
                    XCTAssertEqual(MonitoringCloudCoordinator.pushFailureResponse(syncState: state, isStateChange: isStateChange, interference: interference),
                                   before, "\(state), \(isStateChange), \(String(describing: interference))")
                }
            }
        }
    }

    // MARK: - What is sent, and the limits of rows 5 and 7

    /// `signalLossRecordWithinTheCap`, `handleEnteredBackground` and the return in `handleScenePhase`: what each wrote.
    private enum LimitBefore {
        static func signalLoss(_ count: Int) -> [String] {
            if count <= 3 { return ["record"] }
            if count == 3 + 1 { return ["entry"] }
            return []
        }
        static func departure(_ count: Int) -> [String] {
            if count <= 5 { return ["record"] } else if count == 5 + 1 { return ["entry"] }
            return []
        }
        static func isReturnWritten(_ count: Int) -> Bool { count <= 5 }
    }

    func testEachLimitIsTheOneBefore() {
        func words(_ kept: Kept, _ record: Kept.Record, _ entry: Kept.Entry) -> [String] {
            XCTAssertTrue([record, .none].contains(kept.record) && [entry, nil].contains(kept.entry), "nothing else")
            return (kept.record == record ? ["record"] : []) + (kept.entry == entry ? ["entry"] : [])
        }
        for count in 1...12 {
            for afterALongLoss in [false, true] {
                let kept = ResponseTable.kept(.theNetworksAlarmStarts(alarms: count, afterALongLoss: afterALongLoss, again: false), Situation())
                XCTAssertEqual(words(kept, .aSignalLoss, .laterSignalLossesHaveNoRecord), LimitBefore.signalLoss(count), "alarm \(count)")
                XCTAssertEqual(kept.picture == .anExtraOne, afterALongLoss && count <= 3, "a photo with the record of a long loss alone, alarm \(count)")
                XCTAssertEqual(ResponseTable.kept(.theNetworksAlarmStarts(alarms: count, afterALongLoss: afterALongLoss, again: true), Situation()), Kept(),
                               "one record for a loss, whatever starts its alarm again: alarm \(count)")   // the page's change 3
            }
            XCTAssertEqual(words(ResponseTable.kept(.malinoisLeavesTheScreen(departures: count), Situation()), .aDeparture, .laterDeparturesHaveNoRecord),
                           LimitBefore.departure(count), "departure \(count)")
            XCTAssertEqual(ResponseTable.kept(.malinoisIsBack(departures: count), Situation()).entry == .howLongItWasAway, LimitBefore.isReturnWritten(count),
                           "return \(count)")
        }
    }

    /// A trip's record, a flood's photo's and a "Signal loss" go out at once and again in full; the record a late photo joined has gone out before.
    /// Each full send says whose it is.
    func testWhatIsSentAndWhoseItIs() {
        let expected: [(SentRecord, Kept.Send, FullSend)] = [(.ofATrip(after: 2), .quick, .ofATrip(after: 2)), (.ofAFloodsPhoto, .quick, .ofAFloodsPhoto),
                                                             (.ofASignalLoss, .quick, .ofASignalLoss), (.withALatePhoto, .nothing, .withALatePhoto)]
        for (what, atOnce, whose) in expected {
            XCTAssertEqual(ResponseTable.kept(.aRecordIsWritten(what), Situation()).send, atOnce, "\(what)")
            XCTAssertEqual(ResponseTable.kept(.aRecordIsComplete(what), Situation()).send, .full(whose), "\(what)")
        }
    }
}
