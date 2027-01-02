//
//  Item290EveryOrderEngineTests.swift
//  MalinoisTests
//
//  Every order of events on a whole Malinois (1.18): from each of these situations every order of two of the sixteen things that can happen, and
//  after each thing the twelve promises (`Item290EveryOrderPromises`). In the night it is one, two and three of twenty-two things, the last of them with a
//  stop of Malinois after each single write that it makes. So in the end each thing in an order has been stopped at its writes. From the two situations
//  with more than four absences the orders of three have only what bears on absences.
//
//  What is known not to hold stands in a list. An order that breaks anything else fails the test, and so does a line of that list that no order runs
//  into any more.
//
//  What this can't show: whether iOS reports anything at all, and what the sensors, the camera and the siren do. They are stand-ins. A stop here
//  leaves what was written, in the order in which it was written; what a power cut leaves is the storage's to say.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290EveryOrderEngineTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try MainActor.assumeIsolated { try EveryOrderRig.answersForIOS() }
        if EveryOrderLength.isNight { executionTimeAllowance = 3_600 }   // the test tool allows five minutes
    }

    override func tearDown() {
        MainActor.assumeIsolated { IOSMethods.putBack() }
        super.tearDown()
    }

    /// Which situation shows each line of `EveryOrderKnown`: an order from there runs into it, in every run or in the night. A line that no order runs into any
    /// more fails one test, and goes from both lists.
    private static let shows: [EveryOrderEngine.Start: (always: [String], night: [String])] = [
        .answering: ([], [EveryOrderKnown.nameBeforeTheSave]),
        .flood: ([EveryOrderKnown.floodsNumber], []),
        .fullIPhone: ([EveryOrderKnown.fullIPhone], [EveryOrderKnown.toldAfterRoom]),
        .fullToTheLast: ([EveryOrderKnown.noNewName], []),
        .calibrating: ([], [EveryOrderKnown.noBeginning]),
        .watching: ([], [EveryOrderKnown.toldASecondWay])]

    /// `length`: how many things in every run of the suite. `inThrees`: what the night's orders of three are made of. `atLeast`: how many orders there must have
    /// been, in every run and in the night.
    private func holds(_ start: EveryOrderEngine.Start, length: Int = 2, inThrees: [EveryOrderThing] = EveryOrderThing.allCases, atLeast: Int, night: Int) throws {
        let isNight = EveryOrderLength.isNight, things = isNight ? EveryOrderThing.allCases : EveryOrderThing.plain, shows = Self.shows[start] ?? ([], [])
        var orders = EveryOrderOfWholePhones<EveryOrderEngine>()
        for length in isNight ? Array(1...3) : [length] {
            try orders.walk(from: start.rawValue, length: length, stoppedAtEachWrite: isNight) { try EveryOrderEngine(start, length == 3 ? inThrees : things) }
        }
        let isFull = [.fullIPhone, .fullToTheLast, .armedAnyway].contains(start)   // where nothing can be stopped at a write
        orders.holds(known: isNight ? EveryOrderKnown.inTheNight : EveryOrderKnown.always, shown: shows.always + (isNight ? shows.night : []),
                     atLeast: isNight ? night : atLeast, stopsAtLeast: isNight && !isFull ? night : 0)
    }

    /// In every run: one thing from four situations, and Malinois is stopped after each write of it.
    func testAStopAtEachWriteOfOneThing() throws {
        let starts: [EveryOrderEngine.Start] = [.countdown, .calibrating, .watching, .openedAgain], known = [EveryOrderKnown.noBeginning, EveryOrderKnown.toldASecondWay]
        var orders = EveryOrderOfWholePhones<EveryOrderEngine>()
        for start in starts { try orders.walk(from: start.rawValue, length: 1, stoppedAtEachWrite: true) { try EveryOrderEngine(start) } }
        orders.holds(known: known, shown: known, atLeast: 30, stopsAtLeast: 60)
    }

    func testFromDisarmed() throws { try holds(.disarmed, atLeast: 36, night: 950) }
    func testFromTheFirstScreen() throws { try holds(.firstScreen, atLeast: 44, night: 1_100) }
    func testFromTheCountdown() throws { try holds(.countdown, atLeast: 45, night: 1_150) }
    func testFromTheCountdownAway() throws { try holds(.countdownAway, atLeast: 37, night: 1_000) }
    func testFromCalibrating() throws { try holds(.calibrating, atLeast: 47, night: 1_200) }
    func testFromTheCard() throws { try holds(.card, atLeast: 80, night: 2_100) }
    func testFromWatching() throws { try holds(.watching, atLeast: 90, night: 2_200) }
    func testFromWatchingAway() throws { try holds(.watchingAway, atLeast: 45, night: 1_400) }
    func testFromAnswering() throws { try holds(.answering, atLeast: 105, night: 2_600) }
    func testFromThePad() throws { try holds(.atThePad, atLeast: 90, night: 2_200) }
    func testFromOpenedAgain() throws { try holds(.openedAgain, atLeast: 65, night: 1_600) }
    // These two are `watching` and `watchingAway` with five absences behind them, and from there the night has every order of three. What differs is what is said
    // of the absences, so here the orders of three have what bears on them, and those of one and two have everything. With all of them the night took over 90 minutes.
    func testFromAfterFiveAbsences() throws { try holds(.afterFiveAbsences, inThrees: EveryOrderThing.ofAbsences, atLeast: 90, night: 430) }
    func testFromAwayTheSixthTime() throws { try holds(.awayTheSixthTime, inThrees: EveryOrderThing.ofAbsences, atLeast: 45, night: 350) }
    func testFromAFlood() throws { try holds(.flood, atLeast: 90, night: 2_200) }
    func testFromAFullIPhone() throws { try holds(.fullIPhone, atLeast: 90, night: 2_200) }
    /// The same, but the armed session's file can't have its other name after the disarm either. In the night's orders of three there is what bears on that file.
    func testFromFullToTheLast() throws { try holds(.fullToTheLast, inThrees: EveryOrderThing.ofTheFile, atLeast: 90, night: 300) }
    /// Orders of two things show nothing here that the full iPhone doesn't show above, so in every run it is one.
    func testFromArmedAnyway() throws { try holds(.armedAnyway, length: 1, atLeast: 10, night: 2_200) }

    /// Each line that is known not to hold has a situation that shows it, and one only.
    func testEachKnownLineIsShownSomewhere() {
        let always = Self.shows.values.flatMap(\.always), night = Self.shows.values.flatMap(\.night)
        XCTAssertEqual(always.sorted(), EveryOrderKnown.always.sorted(), "in every run")
        XCTAssertEqual((always + night).sorted(), EveryOrderKnown.inTheNight.sorted(), "in the night")
    }
}

/// Orders of three that only the night asks, kept for every run.
@MainActor
final class Item290EveryOrderKeptTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try MainActor.assumeIsolated { try EveryOrderRig.answersForIOS() }
    }

    override func tearDown() {
        MainActor.assumeIsolated { IOSMethods.putBack() }
        super.tearDown()
    }

    /// The photo that answers the last trip is no answer's own. A flood's next one is due after the 45 seconds of an outage; and a wrong PIN's late one has the camera, so the
    /// trip's own comes after it. In the end each event has its photo. Red: "nothing answers it", since the rig knew of neither.
    func testATripWhoseAnswerIsAnExtraPhoto() throws {
        for (start, things) in [(.flood, [.aTripwireStops, .itWatchesAgain, .aTrip, .thePhotoEnds, .aTrip]), (.answering, [.aWrongPIN, .thePhotoEnds, .aTrip])]
            as [(EveryOrderEngine.Start, [EveryOrderThing])] {
            let phone = try EveryOrderEngine(start)
            defer { phone.putAway() }
            for (n, thing) in things.enumerated() {
                XCTAssertTrue(phone.canHappen.contains(thing), "\(start): \(thing.rawValue) can happen - a control")
                try phone.happens(thing) { XCTFail("\(start), \(n + 1), \(thing.rawValue): \($0)") }
            }
            // Then the camera takes them as an iPhone's does, and in the end every event has its photo: also the trip that found the camera taken.
            phone.phone.camera.releaseStills()
            func withoutAPhoto() -> [Event] { phone.moment.log.filter { EveryOrderPromises.isAnIncident($0) && $0.mediaFilename == nil } }
            _ = EveryOrderEngine.wait(10) { withoutAPhoto().isEmpty }
            XCTAssertEqual(withoutAPhoto().map(\.captureFailure), [], "\(start): an event has no photo in the end")
        }
    }

    /// Malinois leaves the screen as a countdown or a calibration ends, and iOS's report comes at the last moment. Nothing arms itself to the end there: an arm of the owner's
    /// comes to nothing, and an automatic re-arm calibrates once Malinois is back. Red: the iPhone went live off the screen, and the orders took that for a good arm.
    func testNothingArmsItselfToTheEndOffTheScreen() throws {
        for (start, before) in [(.countdown, []), (.calibrating, []), (.openedAgain, []), (.openedAgain, [.theNextStep])] as [(EveryOrderEngine.Start, [EveryOrderThing])] {
            let phone = try EveryOrderEngine(start, EveryOrderThing.allCases)
            defer { phone.putAway() }
            for (n, thing) in (before + [.leavesLate, .theNextStep, .malinoisIsBack]).enumerated() {
                XCTAssertTrue(phone.canHappen.contains(thing), "\(start): \(thing.rawValue) can happen - a control")
                try phone.happens(thing) { XCTFail("\(start), \(n + 1), \(thing.rawValue): \($0)") }
                XCTAssertFalse(phone.moment.phase.isLive, "\(start), \(n + 1): live")
            }
        }
    }

    /// Two armed sessions, each ended by the right PIN, and nobody has opened the log since: Home may not call the last one quiet, for the other disarm need not have been the
    /// owner's (ADR 0125, decision 2). It takes six things, more than any order of the night has.
    func testASecondDisarmThatNobodyHasReadLeavesNoCalm() throws {
        let phone = try EveryOrderEngine(.watching), things: [EveryOrderThing] = [.theRightPIN, .armAndStart, .theNextStep, .theNextStep, .theNextStep, .theRightPIN]
        defer { phone.putAway() }
        for (n, thing) in things.enumerated() {
            XCTAssertTrue(phone.canHappen.contains(thing), "\(thing.rawValue) can happen - a control")
            try phone.happens(thing) { XCTFail("\(n + 1), \(thing.rawValue): \($0)") }
            if n == 0 { XCTAssertTrue(phone.moment.homeIsCalm, "one quiet session - a control: \(phone.moment.home)") }
        }
        XCTAssertEqual(phone.truth.unread.disarms, 2, "a control")
        XCTAssertFalse(phone.moment.homeIsCalm, "\(phone.moment.home)")
    }

    /// The end of a night on a full iPhone, and then there is room before Malinois is closed: its next try saves what waited, so nothing is gone, and the next start neither
    /// says that something may be missing nor tells a stop.
    func testWithRoomAgainNothingIsGone() throws {
        for start in [EveryOrderEngine.Start.fullIPhone, .fullToTheLast, .armedAnyway] {
            let phone = try EveryOrderEngine(start)
            defer { phone.putAway() }
            for thing in [EveryOrderThing.theRightPIN, .thereIsRoom, .closedAndOpened] {
                XCTAssertTrue(phone.canHappen.contains(thing), "\(start): \(thing.rawValue) can happen - a control")
                try phone.happens(thing) { XCTFail("\(start), \(thing.rawValue): \($0)") }
            }
            XCTAssertEqual(phone.moment.log.first?.stateChange, "disarmed", "\(start): the last that the log has")
        }
    }
}
