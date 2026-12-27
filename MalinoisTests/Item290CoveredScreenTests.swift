//
//  Item290CoveredScreenTests.swift
//  MalinoisTests
//
//  BACKLOG 290: another screen over Malinois while its sensors run (Control Center, Notification Center, a system alert)
//  is one quiet entry, written while that screen is there, its length added when Malinois is in front again or leaves for
//  the background. The first five of an armed session each have their own. From the sixth on only one of a minute or more has,
//  from the minute on, and one entry counts the shorter ones. No alert, photo, siren or watch message. Written before the
//  change, red at that commit.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290CoveredScreenTests: XCTestCase {
    static let coveredWords = "Another screen covered Malinois while armed"
    /// The entry that counts, as it is written at the sixth, and on the other devices (approved 2026-12-23).
    static let capWords = "Another screen covered Malinois again while armed. From now on, only times of a minute or more get their own entry."
    static let oneShorter = "Another screen covered Malinois 1 more time while armed, for less than a minute"
    static func shorter(_ count: Int) -> String { "Another screen covered Malinois \(count) more times while armed, each for less than a minute" }
    /// The two kinds, as the log and iCloud hold them.
    static let covered = "covered"
    static let capped = "coversCapped"

    /// The clock a lapse is timed on, moved by the test.
    private final class Clock {
        private(set) var now = ContinuousClock.now
        func advance(_ seconds: Double) { now = now.advanced(by: .seconds(seconds)) }
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290CoveredScreen")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A Pro phone, armed at once, its lapses timed on `clock`.
    private func armedPhone(_ clock: Clock, file: StaticString = #filePath, line: UInt = #line) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch, .motion]
        }
        phone.engine.lapseClockForTesting = { clock.now }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed - a control", file: file, line: line)
        return phone
    }

    private func entries(_ phone: Item265Phone, _ kind: String = Item290CoveredScreenTests.covered) -> [Event] {
        phone.store.events.filter { $0.stateChange == kind && !$0.isMirrored }
    }

    private func lapses(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.interrupted == true && !$0.isMirrored }
    }

    /// Another screen covers Malinois for `seconds`, then goes.
    private func cover(_ phone: Item265Phone, _ clock: Clock, for seconds: Double) {
        phone.engine.handleScenePhase(false)
        clock.advance(seconds)
        phone.engine.handleScenePhase(true)
    }

    /// The entry is there while the other screen still is, with no return. Red: none.
    func testTheEntryIsWrittenWhileTheOtherScreenIsThere() async throws {
        let phone = try await armedPhone(Clock())
        defer { phone.engine.disarm() }
        phone.engine.handleScenePhase(false)
        let came = Date()
        _ = phone.engine.logStateChange("motionStalled")   // another entry before it is written
        let written = await Item265Rig.waitUntil(timeout: 5) { !self.entries(phone).isEmpty }
        XCTAssertTrue(written, "written while covered")
        XCTAssertEqual(entries(phone).first?.sensorSummary, Self.coveredWords)
        XCTAssertEqual(entries(phone).first?.armedSession, phone.engine.armedSessionName, "in this armed session")
        XCTAssertLessThanOrEqual(try XCTUnwrap(entries(phone).first).startDate, came, "from when it came, not from its writing")
        XCTAssertEqual(phone.store.events.first?.stateChange, Self.covered, "first in the log")
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertEqual(entries(phone).count, 1, "one, however long it stays")
    }

    /// The return adds its length to the entry already written, which stays the same record for the signer: same ID, same
    /// start, same kind. Red: no entry.
    func testTheReturnAddsItsLengthToTheSameEntry() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        defer { phone.engine.disarm() }
        phone.engine.handleScenePhase(false)
        await Item265Rig.waitUntil(timeout: 5) { !self.entries(phone).isEmpty }
        let before = try XCTUnwrap(entries(phone).first, "written while covered")
        clock.advance(12)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone).count, 1, "no second entry")
        let after = try XCTUnwrap(entries(phone).first)
        XCTAssertEqual(after.id, before.id)
        XCTAssertEqual(after.evidenceIdentity, before.evidenceIdentity, "the same record for the signer")
        XCTAssertEqual(after.sensorSummary, "Another screen covered Malinois for 12 s while armed")
    }

    /// One that goes at once is written at the return, as a second. Red: none.
    func testOneThatGoesAtOnceIsWrittenAtTheReturn() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        defer { phone.engine.disarm() }
        cover(phone, clock, for: 0.3)
        XCTAssertEqual(entries(phone).map(\.sensorSummary), ["Another screen covered Malinois for 1 s while armed"])
        XCTAssertEqual(try XCTUnwrap(entries(phone).first).duration, 0.3, accuracy: 0.05, "its own length, not the second it is told as")
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertEqual(entries(phone).count, 1, "and not again later")
    }

    /// Its end is when it went, never later: the next launch reads from this armed session's newest time when monitoring last
    /// ran. On the real clocks. Red: as much later as the entry was written after it came.
    func testItsEndIsNeverInTheFuture() async throws {
        let phone = try await armedPhone(Clock())
        defer { phone.engine.disarm() }
        phone.engine.lapseClockForTesting = nil
        phone.engine.handleScenePhase(false)
        let written = await Item265Rig.waitUntil(timeout: 5) { !self.entries(phone).isEmpty }
        XCTAssertTrue(written, "written while covered - a control")
        phone.engine.handleScenePhase(true)
        let gone = Date()
        let entry = try XCTUnwrap(entries(phone).first)
        XCTAssertGreaterThanOrEqual(entry.duration, 1.9, "it was there two seconds - a control")
        XCTAssertLessThanOrEqual(entry.endDate, gone.addingTimeInterval(0.05), "its end")
        let newest = try XCTUnwrap(phone.engine.armedSessionsNewestRecord(phone.engine.armedSessionName))
        XCTAssertLessThanOrEqual(newest, gone.addingTimeInterval(0.05), "when monitoring last ran")
    }

    /// Leaving for the background passes through the same moment, going and coming back: it is a lapse alone (a guard:
    /// green before the change).
    func testLeavingForTheBackgroundIsALapseAlone() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        defer { phone.engine.disarm() }
        phone.engine.handleScenePhase(false)
        phone.engine.handleScenePhase(false)
        phone.engine.handleEnteredBackground()
        try await Task.sleep(nanoseconds: 2_500_000_000)
        phone.engine.handleScenePhase(false)   // the way back
        try await Task.sleep(nanoseconds: 2_500_000_000)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(lapses(phone).count, 1, "the lapse - a control")
        XCTAssertEqual(entries(phone).count, 0, "and nothing beside it")
    }

    /// A phone whose countdown of a second, its owner's or an automatic re-arm's, ran out while Malinois was in the background, on its way back: iOS makes it
    /// inactive first, and then active.
    private func backAfterItsCountdown(reArm: Bool, file: StaticString = #filePath, line: UInt = #line) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone { settings in
            settings.gracePeriodSeconds = 1
            settings.enabledSensors = [.touch, .motion]
        }
        if reArm {
            UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
            phone.engine.performRecoveryReArm()
        } else {
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
        }
        XCTAssertEqual(phone.engine.sessionPhase, .countdown, "a control", file: file, line: line)
        XCTAssertEqual(phone.engine.armWasAutoRecovered, reArm, "begun by whom - a control", file: file, line: line)
        phone.engine.handleScenePhase(false)
        phone.engine.handleEnteredBackground()
        try await Task.sleep(for: .milliseconds(1_500))
        XCTAssertEqual(phone.engine.sessionPhase, .countdown, "it waits while it is away - a control", file: file, line: line)
        phone.engine.handleScenePhase(false)
        XCTAssertNil(phone.engine.coveredScreen.since, "the way back is timed as another screen", file: file, line: line)
        phone.engine.handleScenePhase(true)
        return phone
    }

    /// An automatic re-arm goes on once Malinois is back from a departure before the sensors ran: the way back is that departure's end, no other screen, also
    /// once the sensors run. (Until stage 7 they began to run while it was away; a guard, green before the change.)
    func testAReArmsWayBackFromADepartureBeforeTheSensorsRanIsNone() async throws {
        let phone = try await backAfterItsCountdown(reArm: true)
        defer { phone.engine.disarm() }
        let running = await Item265Rig.waitUntil(timeout: 5) { phone.engine.isLive }
        XCTAssertTrue(running, "they run once it is back - a control")
        try await Task.sleep(for: .seconds(MonitoringEngine.coveredScreenSettle + 0.5))
        XCTAssertEqual(entries(phone).count, 0)
        XCTAssertEqual(lapses(phone).map(\.interruptionCause), [InterruptionCause.backgroundedDuringCountdown.rawValue], "one departure")
    }

    /// The same way back of an arm the owner started: it stays disarmed, with its entry, and there was no other screen (a guard).
    func testTheWayBackOfAnArmThatStaysDisarmedIsNone() async throws {
        let phone = try await backAfterItsCountdown(reArm: false)
        XCTAssertEqual(phone.engine.sessionPhase, .disarmed)
        try await Task.sleep(for: .seconds(MonitoringEngine.coveredScreenSettle + 0.5))
        XCTAssertEqual(phone.engine.sessionPhase, .disarmed, "and it stays so")
        XCTAssertEqual(entries(phone, Event.stayedDisarmedKind).count, 1)
        XCTAssertEqual(entries(phone).count, 0)
        XCTAssertEqual(lapses(phone).map(\.interruptionCause), [InterruptionCause.backgroundedDuringCountdown.rawValue], "one departure")
    }

    /// A disarm ends it: its length goes no further, and one not yet written is not written later. Red: no entry.
    func testADisarmEndsIt() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        phone.engine.handleScenePhase(false)
        await Item265Rig.waitUntil(timeout: 5) { !self.entries(phone).isEmpty }
        clock.advance(5)
        phone.engine.disarm()
        clock.advance(100)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone).map(\.sensorSummary), ["Another screen covered Malinois for 5 s while armed"])
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed again - a control")
        phone.engine.handleScenePhase(false)
        phone.engine.disarm()
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone).count, 1, "one that the disarm came right after is not written")
    }

    /// One already written that ends in the background has its length up to there, and the lapse follows. Red: no entry.
    func testOneThatEndsInTheBackgroundHasItsLengthUpToThere() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        defer { phone.engine.disarm() }
        phone.engine.handleScenePhase(false)
        await Item265Rig.waitUntil(timeout: 5) { !self.entries(phone).isEmpty }
        clock.advance(30)
        phone.engine.handleEnteredBackground()
        clock.advance(500)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone).map(\.sensorSummary), ["Another screen covered Malinois for 30 s while armed"])
        XCTAssertEqual(lapses(phone).count, 1, "the lapse too - a control")
    }

    /// Five have an entry each. The sixth's says what has one from then on, and then counts it and every later one that goes within
    /// a minute, however short: one record for the signer. One of a minute has its own. Red: later ones were added up on it.
    func testFromTheSixthOnTheShorterOnesAreCounted() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        defer { phone.engine.disarm() }
        for _ in 0..<5 { cover(phone, clock, for: 3) }
        XCTAssertEqual(entries(phone).count, 5, "five")
        XCTAssertEqual(entries(phone, Self.capped).count, 0, "the sixth's not yet")
        phone.engine.handleScenePhase(false)
        await Item265Rig.waitUntil(timeout: 5) { !self.entries(phone, Self.capped).isEmpty }
        let sixth = try XCTUnwrap(entries(phone, Self.capped).first, "written while it is there")
        XCTAssertEqual(sixth.sensorSummary, Self.capWords, "as it is written")
        clock.advance(3)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone, Self.capped).map(\.sensorSummary), [Self.oneShorter], "once it is gone")
        for _ in 0..<10 { cover(phone, clock, for: 0.3) }
        XCTAssertEqual(entries(phone, Self.capped).map(\.sensorSummary), [Self.shorter(11)], "each, however short")
        cover(phone, clock, for: 59)
        XCTAssertEqual(entries(phone, Self.capped).map(\.sensorSummary), [Self.shorter(12)], "and one of 59 seconds")
        XCTAssertEqual(entries(phone).count, 5, "none of its own")
        cover(phone, clock, for: 60)
        XCTAssertEqual(entries(phone).map(\.sensorSummary).first, "Another screen covered Malinois for 1 min while armed", "one of a minute")
        XCTAssertEqual(entries(phone).count, 6)
        XCTAssertEqual(entries(phone, Self.capped).map(\.sensorSummary), [Self.shorter(12)], "and it is not counted")
        let after = try XCTUnwrap(entries(phone, Self.capped).first)
        XCTAssertEqual(after.evidenceIdentity, sixth.evidenceIdentity, "the same record for the signer")
        XCTAssertEqual(after.id, sixth.id)
    }

    /// The sixth that stays has its own entry at the minute, from when it came, while it is still there; its length as it goes. The
    /// entry beside it, which counts the shorter ones, has none to count. Red: no entry of its own.
    func testASixthThatStaysHasItsOwnEntryAtTheMinute() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        defer { phone.engine.disarm() }
        for _ in 0..<5 { cover(phone, clock, for: 3) }
        phone.engine.handleScenePhase(false)
        let came = Date()
        await Item265Rig.waitUntil(timeout: 5) { !self.entries(phone, Self.capped).isEmpty }
        clock.advance(60)
        let written = await Item265Rig.waitUntil(timeout: 5) { self.entries(phone).count == 6 }
        XCTAssertTrue(written, "written at the minute")
        XCTAssertEqual(entries(phone).first?.sensorSummary, Self.coveredWords, "its length not known yet")
        XCTAssertLessThanOrEqual(try XCTUnwrap(entries(phone).first).startDate, came, "from when it came")
        clock.advance(3_000)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone).first?.sensorSummary, "Another screen covered Malinois for 51 min while armed")
        XCTAssertEqual(entries(phone).count, 6, "one entry")
        XCTAssertEqual(entries(phone, Self.capped).map(\.sensorSummary), [Self.capWords], "nothing to count")
    }

    /// A later one is counted while it is there, so a stop then loses nothing but its length; at the minute it has its own entry in
    /// place of its count, without a length until it goes: what is on disk says so. Red: no entry of its own.
    func testAStopWhileALaterOneIsThereLosesItsLengthAlone() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        defer { phone.engine.disarm() }
        for _ in 0..<6 { cover(phone, clock, for: 3) }
        phone.engine.handleScenePhase(false)
        let counted = await Item265Rig.waitUntil(timeout: 5) { self.entries(phone, Self.capped).first?.sensorSummary == Self.shorter(2) }
        XCTAssertTrue(counted, "\(entries(phone, Self.capped).map(\.sensorSummary))")
        phone.store.drainIOForTesting()
        XCTAssertEqual(EventStore().events.first { $0.stateChange == Self.capped }?.sensorSummary, Self.shorter(2), "on disk, before the minute")
        clock.advance(60)
        let written = await Item265Rig.waitUntil(timeout: 5) { self.entries(phone).count == 6 }
        XCTAssertTrue(written, "its own entry at the minute")
        phone.store.drainIOForTesting()
        let onDisk = EventStore().events
        XCTAssertEqual(onDisk.first { $0.stateChange == Self.covered }?.sensorSummary, Self.coveredWords, "on disk, after it")
        XCTAssertEqual(onDisk.first { $0.stateChange == Self.capped }?.sensorSummary, Self.oneShorter, "and counted no more")
        clock.advance(240)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone).first?.sensorSummary, "Another screen covered Malinois for 5 min while armed")
        XCTAssertEqual(entries(phone, Self.capped).map(\.sensorSummary), [Self.oneShorter])
    }

    /// One that has lasted a minute by its end has its own entry whatever ends it, also where nothing looked at it since: the
    /// disarm, and leaving for the background. Red: no entry of its own.
    func testOneOfAMinuteHasItsOwnEntryWhateverEndsIt() async throws {
        for end in ["the disarm", "the background"] {
            let clock = Clock()
            let phone = try await armedPhone(clock)
            for _ in 0..<6 { cover(phone, clock, for: 3) }
            phone.engine.handleScenePhase(false)
            await Item265Rig.waitUntil(timeout: 5) { self.entries(phone, Self.capped).first?.coverCount == 2 }
            clock.advance(600)
            if end == "the disarm" { phone.engine.disarm() } else { phone.engine.handleEnteredBackground() }
            let session = entries(phone, Self.capped).first?.armedSession
            let own = entries(phone).filter { $0.armedSession == session }
            XCTAssertEqual(own.first?.sensorSummary, "Another screen covered Malinois for 10 min while armed", end)
            XCTAssertEqual(own.count, 6, end)
            XCTAssertEqual(entries(phone, Self.capped).first?.sensorSummary, Self.oneShorter, "\(end): not counted")
            if end != "the disarm" { phone.engine.disarm() }
        }
    }

    /// A damaged count leaves the entry's first words; its screen shows no "Duration": it has none. Red: other words.
    func testADamagedCountLeavesTheSixthsFirstWords() {
        var sixth = entry(Self.capped, lasting: 9_000)
        XCTAssertEqual(sixth.sensorSummary, Self.capWords, "none yet")
        for count in [0, -1, Int.min] {
            sixth.coverCount = count
            XCTAssertEqual(sixth.sensorSummary, Self.capWords, "\(count)")
        }
        sixth.coverCount = 1
        XCTAssertEqual(sixth.sensorSummary, Self.oneShorter)
        sixth.coverCount = 7
        XCTAssertEqual(sixth.sensorSummary, Self.shorter(7))
        XCTAssertFalse(EventDetailView.showsDuration(for: sixth), "no duration")
        XCTAssertTrue(EventDetailView.showsDuration(for: entry(Self.covered, lasting: 12)), "one of the first five has its own - a control")
    }

    /// The entry that counts on stays in the log while the armed session is live. Red: no entry.
    func testTheLastEntryStaysWhileTheArmedSessionIsLive() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        defer { phone.engine.disarm() }
        // The limit passes over an armed session's first ten status entries: these fill them first.
        for _ in 0..<10 { _ = phone.engine.logStateChange("motionStalled") }
        for _ in 0..<6 { cover(phone, clock, for: 3) }
        // Its upload over first: the limit never takes a row while it uploads, which would spare it without its pin. Its count was
        // added while it went up, so it is sent once more.
        await phone.engine.retryPendingSync()
        let uploaded = await Item265Rig.waitUntil(timeout: 5) {
            self.entries(phone, Self.capped).first.map { $0.cloudSyncState == .synced && !phone.store.isUploading($0.id) } ?? false
        }
        XCTAssertTrue(uploaded, "the entry went up")
        for _ in 0..<110 { _ = phone.engine.logStateChange("motionStalled") }
        XCTAssertEqual(entries(phone, Self.capped).count, 1, "still in the log")
    }

    /// The next armed session counts from none. Red: no entry.
    func testTheNextArmedSessionCountsFromNone() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        for _ in 0..<6 { cover(phone, clock, for: 3) }
        phone.engine.disarm()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed again - a control")
        defer { phone.engine.disarm() }
        cover(phone, clock, for: 3)
        let session = phone.engine.armedSessionName
        XCTAssertEqual(entries(phone).filter { $0.armedSession == session }.count, 1)
    }

    /// One that came during the countdown and is still there when the sensors run is written then. Red: none.
    func testOneThatCameDuringTheCountdownIsWrittenOnceTheSensorsRun() async throws {
        let phone = try await Item265Rig.phone { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch, .motion]
        }
        defer { phone.engine.disarm() }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertFalse(phone.engine.sessionPhase.sensorsRunning, "before the sensors run - a control")
        phone.engine.handleScenePhase(false)
        let written = await Item265Rig.waitUntil(timeout: 6) { !self.entries(phone).isEmpty }
        XCTAssertTrue(written, "written once armed")
        XCTAssertTrue(phone.engine.sessionPhase.sensorsRunning, "with the sensors running")
    }

    /// And counts from then: nothing was watched before. Red: from when it came.
    func testOneThatCameDuringTheCountdownCountsFromWhenTheSensorsRun() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 1
        let clock = Clock()
        let phone = try await Item265Rig.phone(timing: timing) { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch, .motion]
        }
        defer { phone.engine.disarm() }
        phone.engine.lapseClockForTesting = { clock.now }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        phone.engine.handleScenePhase(false)
        XCTAssertFalse(phone.engine.sessionPhase.sensorsRunning, "before the sensors run - a control")
        clock.advance(100)
        let written = await Item265Rig.waitUntil(timeout: 6) { !self.entries(phone).isEmpty }
        XCTAssertTrue(written, "written once armed - a control")
        clock.advance(4.6)   // told as 5 s, and less only if it counted from its writing
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone).map(\.sensorSummary), ["Another screen covered Malinois for 5 s while armed"])
        let armed = try XCTUnwrap(phone.store.events.first { $0.stateChange == "armed" && !$0.isMirrored }, "the armed entry - a control")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(entries(phone).first).startDate, armed.startDate, "after \"Monitoring armed\"")
    }

    /// Nothing is written while disarmed, or for one that came and went during the countdown (a guard: green before the
    /// change).
    func testNothingIsWrittenBeforeTheSensorsRun() async throws {
        let clock = Clock()
        let phone = try await Item265Rig.phone { settings in
            settings.gracePeriodSeconds = 60
            settings.enabledSensors = [.touch, .motion]
        }
        phone.engine.lapseClockForTesting = { clock.now }
        cover(phone, clock, for: 3)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        cover(phone, clock, for: 3)
        phone.engine.handleScenePhase(false)
        try await Task.sleep(nanoseconds: 2_500_000_000)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone).count, 0)
        phone.engine.cancelArming()
    }

    /// Quiet: no warning, photo or alert to the other devices or the watch, and Malinois stays armed. Red: no entry.
    func testItIsQuiet() async throws {
        let clock = Clock()
        let phone = try await armedPhone(clock)
        defer { phone.engine.disarm() }
        for _ in 0..<6 { cover(phone, clock, for: 3) }
        let written = entries(phone) + entries(phone, Self.capped)
        XCTAssertEqual(written.count, 6)
        let names = Set(written.map { "state-v2-" + $0.id.uuidString })
        XCTAssertEqual(names.count, 6, "six entries")
        let sent = await Item265Rig.waitUntil(timeout: 5) { names.isSubset(of: phone.saves.landed("state-v2-")) }
        XCTAssertTrue(sent, "each backed up, as the other status entries are: \(phone.saves.landed("state-v2-"))")
        await phone.engine.retryPendingSync()
        await Item265Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        XCTAssertEqual(phone.saves.attempted("meta-v2-") + phone.saves.attempted("disarm-v2-"), [], "no alert to the other devices")
        XCTAssertEqual(WatchAlertRelay.alerts(for: written, alertsOn: true, proActive: true), [], "none to the watch")
        XCTAssertFalse(phone.engine.alertActive, "no warning")
        XCTAssertEqual(phone.store.events.filter { !$0.isStateChange }.count, 0, "no trip, so no photo and no siren")
        XCTAssertEqual(phone.engine.state, .armed)
    }

    /// Both entries reach the owner's other devices through the decoder, in the same words. Red: dropped.
    func testBothEntriesReachTheOtherDevices() throws {
        for (kind, words) in [(Self.covered, Self.coveredWords), (Self.capped, Self.capWords)] {
            let copy = try XCTUnwrap(CloudExfiltrator.stateEvent(from: CKRecordMaker.state(kind: kind)), kind)
            XCTAssertEqual(copy.stateChange, kind)
            XCTAssertEqual(copy.sensorSummary, words)
        }
    }

    /// A row shows every word of both. Red: one line.
    func testARowShowsEveryWord() {
        for kind in [Self.covered, Self.capped] {
            XCTAssertNil(EventRow.summaryLineLimit(for: entry(kind, lasting: 12)), kind)
            XCTAssertEqual(EventRow.placeholderIcon(for: kind), "rectangle.on.rectangle", kind)
        }
    }

    /// Its screen shows a "Duration" only where its length is known: not on another device, nor after a stop during it. Red: "0.00 s".
    func testItsScreenShowsNoDurationWhereItsLengthIsNotKnown() throws {
        let copy = try XCTUnwrap(CloudExfiltrator.stateEvent(from: CKRecordMaker.state(kind: Self.covered)), "another device's copy - a control")
        XCTAssertFalse(EventDetailView.showsDuration(for: copy), "another device's copy")
        XCTAssertFalse(EventDetailView.showsDuration(for: entry(Self.covered, lasting: 0)), "after a stop during it")
        XCTAssertTrue(EventDetailView.showsDuration(for: entry(Self.covered, lasting: 0.4)), "known, however short - a control")
    }

    /// The length is read only where it can be one: a damaged entry's end, before its start or beyond a century, leaves the
    /// words without it. Red: other words.
    func testADamagedEndLeavesTheLengthOut() {
        for seconds in [0, -50, 4e9, .infinity] as [TimeInterval] {
            XCTAssertEqual(entry(Self.covered, lasting: seconds).sensorSummary, Self.coveredWords, "\(seconds)")
        }
        XCTAssertEqual(entry(Self.covered, lasting: 0.4).sensorSummary, "Another screen covered Malinois for 1 s while armed", "under a second")
        XCTAssertEqual(entry(Self.covered, lasting: 252).sensorSummary, "Another screen covered Malinois for 4 min 12 s while armed")
    }

    private func entry(_ kind: String, lasting seconds: TimeInterval) -> Event {
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        return Event(startDate: start, endDate: start.addingTimeInterval(seconds), triggeredSensors: [], cloudSyncState: .localOnly,
                     stateChange: kind)
    }
}
