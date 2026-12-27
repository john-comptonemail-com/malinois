//
//  Item290WordsAgainstTheTableTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the response page's step 5 (docs/design/1.17/response-table.md): the texts that say when a siren sounds, what shows and when a clip is a photo,
//  against the table that decides it. Beside each text stands what it says, in code. Asked here: is each of these true, and does a text that a mode shows
//  say every case in which a siren can sound in it? Whether the English is good, or says more than its list, no test can tell: a text that changes
//  fails here until somebody has read its list again.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290WordsAgainstTheTableTests: XCTestCase {
    /// What can lead to a warning or a siren.
    private enum Cause: CaseIterable { case aTrip, aFlood, theNetworkStaysGone, aTripWithTheNetworkGone, aFailedSend }
    private static let network: [Cause] = [.theNetworkStaysGone, .aTripWithTheNetworkGone, .aFailedSend]

    private enum Siren { case none, quietThenLoud, loudAtOnce }

    /// Something a text says: after `causes`, in `modes`, with the switch as `switchIsOn` has it (nil: either way).
    private struct Says {
        var causes: [Cause]
        var modes: [ResponseMode]
        var switchIsOn: Bool?
        var startsQuietly = true
        var warning: Bool?
        var siren: Siren?
    }

    private enum Place { case settings, theArmingList }

    private struct Words {
        let place: Place
        /// Where it shows: the modes, and the switch (nil: either way).
        let modes: [ResponseMode], switchIsOn: Bool?
        let text: String
        /// The words that say it, so that a change of the text is a change here.
        let claims: [(String, Says)]
    }

    private static let every = ResponseMode.allCases
    private static let quiet: [ResponseMode] = [.alert, .stealth]

    private static var all: [Words] {
        let gone: [Cause] = [.theNetworkStaysGone, .aTripWithTheNetworkGone]
        return [
            Words(place: .settings, modes: [.alert], switchIsOn: nil, text: SettingsView.responseHint(for: .alert), claims: [
                ("then a warning appears on screen", Says(causes: [.aTrip], modes: [.alert], warning: true, siren: Siren.none))]),
            Words(place: .settings, modes: [.stealth], switchIsOn: nil, text: SettingsView.responseHint(for: .stealth), claims: [
                ("no warning appears", Says(causes: [.aTrip], modes: [.stealth], warning: false, siren: Siren.none)),
                ("no warning appears", Says(causes: [.aFlood], modes: [.stealth], switchIsOn: false, warning: false, siren: Siren.none))]),
            Words(place: .settings, modes: [.siren], switchIsOn: nil, text: SettingsView.responseHint(for: .siren), claims: [
                ("shows the warning, and sounds a loud alarm", Says(causes: [.aTrip, .aFlood], modes: [.siren], switchIsOn: false, warning: true, siren: .quietThenLoud)),
                ("shows the warning, and sounds a loud alarm", Says(causes: [.aTrip], modes: [.siren], warning: true, siren: .quietThenLoud))]),
            Words(place: .settings, modes: [.alert], switchIsOn: true, text: SettingsView.alarmNote(for: .alert), claims: [
                ("a suspected attack also sounds the siren", Says(causes: network, modes: [.alert], switchIsOn: true, warning: true, siren: .loudAtOnce))]),
            Words(place: .settings, modes: [.stealth], switchIsOn: true, text: SettingsView.alarmNote(for: .stealth), claims: [
                ("still lights the screen with a warning and sounds the siren", Says(causes: network, modes: [.stealth], switchIsOn: true, warning: true, siren: .loudAtOnce)),
                ("a flood of triggers shows a warning", Says(causes: [.aFlood], modes: [.stealth], switchIsOn: true, warning: true, siren: Siren.none))]),
            Words(place: .settings, modes: [.siren], switchIsOn: true, text: SettingsView.alarmNote(for: .siren), claims: [
                ("sounds it at full volume for up to two minutes", Says(causes: network, modes: [.siren], switchIsOn: true, warning: true, siren: .loudAtOnce))]),
            Words(place: .settings, modes: [.siren], switchIsOn: nil, text: SettingsView.rampCaption, claims: [
                ("opens quietly and rises to full over about 20 seconds", Says(causes: [.aTrip], modes: [.siren], siren: .quietThenLoud)),
                ("Turn off for maximum volume immediately", Says(causes: [.aTrip], modes: [.siren], startsQuietly: false, siren: .loudAtOnce))]),
            Words(place: .settings, modes: [.siren], switchIsOn: true, text: SettingsView.rampAlarmNote, claims: [
                ("a suspected attack or a flood of triggers sounds it at full volume at once",
                 Says(causes: network + [.aFlood], modes: [.siren], switchIsOn: true, siren: .loudAtOnce))]),
            Words(place: .settings, modes: every, switchIsOn: nil, text: SettingsView.alarmCaption, claims: [
                ("Off: losing the network won't sound the siren", Says(causes: [.theNetworkStaysGone, .aFailedSend], modes: every, switchIsOn: false, warning: false, siren: Siren.none)),
                ("even in Stealth, when the network stays gone or when a trip is handled with the network gone",
                 Says(causes: gone, modes: every, switchIsOn: true, warning: true, siren: .loudAtOnce)),
                ("a network failure while sending a trip to iCloud can sound it too", Says(causes: [.aFailedSend], modes: every, switchIsOn: true, warning: true, siren: .loudAtOnce)),
                ("A sensor flood shows the on-screen warning", Says(causes: [.aFlood], modes: every, switchIsOn: true, warning: true)),
                ("it sirens only if your response is Siren", Says(causes: [.aFlood], modes: quiet, switchIsOn: true, siren: Siren.none)),
                ("it sirens only if your response is Siren", Says(causes: [.aFlood], modes: [.siren], switchIsOn: true, siren: .loudAtOnce))]),
            Words(place: .theArmingList, modes: quiet, switchIsOn: true, text: ArmCheck.sirenInEveryModeLine, claims: [
                ("when the network stays gone, or when a trip is handled with the network gone", Says(causes: gone, modes: quiet, switchIsOn: true, warning: true, siren: .loudAtOnce))]),
            Words(place: .theArmingList, modes: [.siren], switchIsOn: true, text: ArmCheck.sirenModeLine, claims: [
                ("losing the network can also sound the siren, with or without a trip", Says(causes: gone, modes: [.siren], switchIsOn: true, warning: true, siren: .loudAtOnce)),
                ("That alarm starts at full volume", Says(causes: gone, modes: [.siren], switchIsOn: true, siren: .loudAtOnce))]),
            Words(place: .theArmingList, modes: every, switchIsOn: true, text: ArmCheck.sirenOnAFailedSendSentence, claims: [
                ("A network failure while sending a trip to iCloud can sound it too", Says(causes: [.aFailedSend], modes: every, switchIsOn: true, warning: true, siren: .loudAtOnce))])
        ]
    }

    /// The facts on an armed phone that has had a network, and the table's answer to `cause`.
    private func answer(_ cause: Cause, _ mode: ResponseMode, switchIsOn: Bool, startsQuietly: Bool = true) -> Shown {
        var now = Situation()
        (now.isPastTheFirstScreen, now.isWatching, now.isPastTheCard, now.aNetworkWasSeen) = (true, true, true, true)
        (now.mode, now.switchIsOn, now.startsQuietly) = (mode, switchIsOn, startsQuietly)
        if cause == .theNetworkStaysGone || cause == .aTripWithTheNetworkGone { (now.aNetworkShows, now.noneHasShownForTwoSeconds) = (false, true) }
        switch cause {
        case .aTrip, .aTripWithTheNetworkGone:
            return ResponseTable.shown(.theAnswerEnds(after: 0), now)
        case .aFlood:   // as its record is written; where that shows nothing, its photo's end does what any trip's does
            let first = ResponseTable.shown(.aFloodBegins, now)
            return first.change == .nothing ? ResponseTable.shown(.theAnswerEnds(after: 0), now) : first
        case .theNetworkStaysGone:
            return ResponseTable.shown(.theNetworkHasBeenGoneForLong, now)
        case .aFailedSend:
            return ResponseTable.shown(.aSendFailed(FailedSend(whose: .ofATrip(after: 0), isSentByNow: false, isOfThisArmedSession: true)), now)
        }
    }

    private func shows(_ shown: Shown) -> Bool { if case .starts = shown.change { return true } else { return false } }

    private func siren(_ shown: Shown) -> Siren {
        switch shown.siren {
        case .none:                           return Siren.none
        case .ofATrip(let startsQuietly):     return startsQuietly ? .quietThenLoud : .loudAtOnce
        case .ofAnAttack:                     return .loudAtOnce
        }
    }

    /// Each statement of each text is what the table answers.
    func testWhatTheTextsSayIsTrue() {
        var asked = 0
        for words in Self.all {
            for (phrase, says) in words.claims {
                XCTAssertTrue(words.text.contains(phrase), "\"\(phrase)\" is not in the text any more: read what stands beside it here")
                for mode in says.modes {
                    for switchIsOn in [false, true] where says.switchIsOn ?? switchIsOn == switchIsOn {
                        for cause in says.causes {
                            asked += 1
                            let shown = answer(cause, mode, switchIsOn: switchIsOn, startsQuietly: says.startsQuietly)
                            let what = "\"\(phrase)\": \(cause), \(mode), the switch: \(switchIsOn)"
                            if let warning = says.warning { XCTAssertEqual(shows(shown), warning, what) }
                            if let loud = says.siren { XCTAssertEqual(siren(shown), loud, what) }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(asked, 50, "a control")
    }

    /// Each case in which a siren can sound in a mode is said by a text which that mode shows: in Settings, and, of what the switch adds, in the arming list.
    func testEverySirenIsSaidWhereItsModeIsChosenAndArmed() {
        var sirens = 0
        for mode in Self.every {
            for switchIsOn in [false, true] {
                for asked in Cause.allCases where siren(answer(asked, mode, switchIsOn: switchIsOn)) != Siren.none {
                    sirens += 1
                    // With the switch off, a trip handled with the network gone is a trip like any other.
                    let cause = asked == .aTripWithTheNetworkGone && !switchIsOn ? .aTrip : asked
                    let places: [Place] = Self.network.contains(cause) ? [.settings, .theArmingList] : [.settings]
                    for place in places {
                        let isSaid = Self.all.contains { words in
                            words.place == place && words.modes.contains(mode) && words.switchIsOn ?? switchIsOn == switchIsOn && words.claims.contains { _, says in
                                says.causes.contains(cause) && says.modes.contains(mode) && says.switchIsOn ?? switchIsOn == switchIsOn
                                    && says.siren != nil && says.siren != Siren.none
                            }
                        }
                        XCTAssertTrue(isSaid, "\(cause) sounds the siren in \(mode), the switch: \(switchIsOn), and \(place) does not say so")
                    }
                }
            }
        }
        XCTAssertEqual(sirens, 14, "Siren mode's trip, flood and trip with no network, twice, and the network's other two; its three in each other mode - a control")
    }

    /// The list and the captions show those texts where this test takes them to be shown.
    func testTheTextsStandWhereTheyAreTakenToStand() {
        for mode in Self.every {
            for switchIsOn in [false, true] {
                var input = ArmCheck.Input()
                (input.mode, input.alarmOn) = (mode, switchIsOn)
                let list = ArmCheck.lines(input).map(\.text).joined(separator: "\n")
                let settings = [SettingsView.responseCaption(for: mode, alarmOn: switchIsOn, cameraNote: nil), SettingsView.alarmCaptionShown(cloudUnavailable: false),
                                mode == .siren ? SettingsView.rampCaptionShown(alarmOn: switchIsOn) : ""].joined(separator: "\n")
                for words in Self.all {
                    let isShown = words.modes.contains(mode) && words.switchIsOn ?? switchIsOn == switchIsOn
                    XCTAssertEqual((words.place == .settings ? settings : list).contains(words.text), isShown, "\(mode), the switch: \(switchIsOn): \(words.text)")
                }
            }
        }
    }

    /// How long the network's alarm lasts, what ends it and what starts it again, as four texts say it in one sentence each.
    func testTheTwoMinutesAreTheTables() {
        let sentence = "It stops after two minutes, at your PIN, or when a lost network returns; another trip can start it again."
        for text in [ArmCheck.sirenInEveryModeLine, ArmCheck.sirenModeLine, SettingsView.alarmCaption, SettingsView.alarmCaptionWithoutICloud] {
            XCTAssertTrue(text.contains(sentence), text)
        }
        XCTAssertEqual(EngineTiming.production.networkAlarmDuration, 120)
        for mode in Self.every {
            for cause in Self.network { XCTAssertEqual(answer(cause, mode, switchIsOn: true).lasts, .untilItsOwnEnd, "\(cause), \(mode)") }
            var now = Situation(mode: mode, switchIsOn: true, up: .theNetwork)
            XCTAssertEqual(ResponseTable.shown(.theNetworkIsBack, now).change, .ends)
            (now.up, now.alarmsRunOut) = (nil, 1)
            (now.aNetworkShows, now.aNetworkWasSeen, now.noneHasShownForTwoSeconds) = (false, true, true)
            XCTAssertEqual(ResponseTable.shown(.theAnswerEnds(after: 1), now).change, .starts(.theNetwork), "another trip")
        }
        XCTAssertEqual(SirenPlayer.rampHoldSeconds + SirenPlayer.rampFadeSeconds, 20, "\"over about 20 seconds\"")
    }

    /// "Siren mode takes photos instead of clips", and no other mode does so by itself.
    func testWhereAClipIsAPhoto() {
        XCTAssertTrue(SettingsView.sirenClipNote.hasPrefix("Siren mode takes photos instead of clips, so"))
        for mode in Self.every {
            var now = Situation(mode: mode, cameraIsOn: true, photoOrClip: .clip3)
            now.isPastTheCard = true
            XCTAssertEqual(ResponseTable.takesClips(in: mode), mode != .siren)
            XCTAssertEqual(ResponseTable.kept(.theCameraIsAsked(by: .aTrip(touched: false)), now).picture, .taken(mode == .siren ? .photo : .clip3, from: .front), "\(mode)")
        }
    }
}
