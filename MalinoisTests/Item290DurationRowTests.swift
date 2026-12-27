//
//  Item290DurationRowTests.swift
//  MalinoisTests
//
//  BACKLOG item 290 (full-106, and the outside look at 1.17's phone steps): an event's screen has "Duration" only where the time between the
//  record's start and its end says something of what it records. It read "Duration 0.00 s" under "Network back after 4 min 10 s", and two
//  seconds, the time its photo took, under "Signal loss". "Recording", a clip's own length, stays, and beside it a flood has its "Duration"
//  (mythos-117f-2): a handling of twenty minutes read as its clip's three seconds. The copies are made by the app's own writer and reader.
//  Written before the changes, red at those commits unless marked a guard.
//

import CloudKit
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290DurationRowTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Duration")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func shows(_ event: Event) -> Bool { EventDetailView.showsDuration(for: event) }

    private func entry(_ kind: String, lasting: TimeInterval = 0) -> Event { TableRecords.made(lasting: lasting, kind: kind) }

    /// "Signal loss" with its photo, which took two seconds.
    private var loss: Event {
        TableRecords.made(lasting: 2) {
            ($0.mediaFilename, $0.primaryCamera, $0.capturedOffline) = ("frame.jpg", "front", true)
        }
    }

    /// A noise that persists with its photo.
    private func noise(_ sensors: [SensorType] = [.audio], _ change: (inout Event) -> Void = { _ in }) -> Event {
        TableRecords.made(sensors, lasting: 1.9) {
            ($0.persistentNoise, $0.mediaFilename, $0.primaryCamera) = (true, "still.jpg", "front")
            change(&$0)
        }
    }

    private func withAClip(_ event: Event) -> Event {
        var event = event
        (event.mediaFilename, event.primaryCamera, event.primaryDuration) = ("clip.mov", "front", 5)
        return event
    }

    /// What another device's reader makes of `event`.
    private func copy(_ event: Event) throws -> Event {
        try XCTUnwrap(RecordTable.held { try RecordTable.copy(of: event, .today) }, "the copy is read - a control")
    }

    // MARK: - The rule

    /// A status entry is of one moment, and most have no other time. Red: "Duration 0.00 s" under each.
    func testAnEntryOfOneMomentHasNoDuration() {
        for kind in ["networkBack.250", "networkLost", "armed", "disarmed", "guidedAccessEnded", "visionStoodDown", "aKindOfALaterVersion"] {
            XCTAssertFalse(shows(entry(kind)), kind)
        }
        XCTAssertFalse(shows(entry("clockChanged.3600", lasting: -3_600)), "an end before its start")
    }

    /// The time in "Signal loss" is that of its photo, whatever the loss was. Red: "Duration 2.00 s".
    func testASignalLossHasNoDuration() {
        XCTAssertEqual(loss.sensorSummary, "Signal loss", "a control")
        XCTAssertFalse(shows(loss), "with its photo")
        XCTAssertFalse(shows(TableRecords.made(lasting: 0)), "without one")
    }

    /// A noise that persists is there before and after its event: the time is that of the answer. Red: "Duration 1.90 s".
    func testANoiseThatPersistsHasNoDuration() {
        XCTAssertFalse(shows(noise()), "with a photo")
        XCTAssertFalse(shows(noise([.motion, .audio])), "joined by a jolt")
        XCTAssertTrue(shows(noise { $0.persistentNoise = nil }), "a sound like any other - a control")
    }

    /// Guard: what has a length keeps its row: a covered screen, a run of cancelled countdowns, a trip, a flood and a wrong PIN.
    func testWhatHasALengthKeepsItsRow() {
        XCTAssertTrue(shows(entry("covered", lasting: 12)), "a covered screen of 12 s")
        XCTAssertTrue(shows(entry("armingCancelled", lasting: 40)), "from the first of a run to its last")
        XCTAssertTrue(shows(TableRecords.made([.touch], lasting: 2)), "a trip")
        XCTAssertTrue(shows(TableRecords.made([.motion], lasting: 1_200) { $0.sustainedCount = 400 }), "a flood")
        XCTAssertTrue(shows(TableRecords.made(lasting: 2) { $0.wrongPINCount = 1 }), "a wrong PIN, which has no tripwire of its own")
        XCTAssertTrue(shows(TableRecords.made([.motion], lasting: 3 * 86_400) { $0.sustainedCount = 9_000 }), "this phone's own, however long")
    }

    /// Nor has any other record a row that would read "0.00 s" or less: a trip whose photo is still being taken, or one with an end before
    /// its start, after the clock was set back. Red: "Duration 0.00 s" and "Duration -5.00 s".
    func testATripWhoseEndIsNotAfterItsStartHasNoDuration() {
        for seconds in [0, 0.004, -5] {
            XCTAssertFalse(shows(TableRecords.made([.touch], lasting: seconds)), "\(seconds) s")
        }
        XCTAssertTrue(shows(TableRecords.made([.touch], lasting: 0.02)), "the shortest that reads as more - a control")
    }

    /// Another device's reader believes an end up to a day after the start, and puts any other at the start or at that day: neither is the
    /// record's own. Red: "Duration 0.00 s" and "Duration 86400.00 s".
    func testACopyHasADurationOnlyWhereItsEndCameWithIt() throws {
        XCTAssertTrue(shows(try copy(TableRecords.made([.touch], lasting: 2))), "its end came with it - a control")
        XCTAssertFalse(shows(try copy(TableRecords.made([.touch], lasting: -5))), "cut to its start")
        XCTAssertFalse(shows(try copy(TableRecords.made([.touch], lasting: 3 * 86_400))), "cut to a day")
        XCTAssertFalse(shows(try copy(entry("networkBack.250"))), "an entry")
        XCTAssertFalse(shows(try copy(entry("armingCancelled", lasting: 40))), "an entry's end is not sent")
        XCTAssertFalse(shows(try copy(loss)), "Signal loss")
        XCTAssertFalse(shows(try copy(noise())), "a noise that persists")
    }

    /// A clip's length stands for its record's, but not for a flood's, which goes on long after the clip: with a count above one the flood's own time is
    /// shown too, within the limits of any other. Red: "Duration" for every clip or for none, as the one row of both.
    func testAClipLeavesTheDurationToAFloodAlone() throws {
        func flood(_ sensors: [SensorType] = [.motion], lasting: TimeInterval = 1_200, _ change: (inout Event) -> Void = { _ in }) -> Event {
            withAClip(TableRecords.made(sensors, lasting: lasting) { $0.sustainedCount = 400; change(&$0) })
        }
        XCTAssertTrue(shows(flood()), "twenty minutes")
        XCTAssertTrue(shows(flood { $0.sustainedCount = 2 }), "the fewest that count")
        XCTAssertTrue(shows(try copy(flood())), "another device's copy")
        for count in [nil, 0, 1] {
            XCTAssertFalse(shows(flood { $0.sustainedCount = count }), "a trip with a clip, count \(count.map(String.init) ?? "none")")
        }
        XCTAssertFalse(shows(flood(lasting: 0)), "no time between its start and its end")
        XCTAssertFalse(shows(try copy(flood(lasting: 3 * 86_400))), "a copy cut to a day")
        XCTAssertFalse(shows(flood([.audio]) { $0.persistentNoise = true }), "a noise that persists")
        XCTAssertFalse(shows(flood([])), "Signal loss")
        XCTAssertFalse(shows(flood { $0.interrupted = true }), "an interruption")
    }

    // MARK: - The screen

    /// The rows of the real screen that say how long, each with its value, from the top.
    private func rows(_ event: Event, on phone: Item290ArmedPhone) throws -> [String] {
        let screen = try shownOnScreen(NavigationStack { EventDetailView(event: event) }
            .environmentObject(phone.store).environmentObject(phone.engine).environmentObject(phone.engine.cloud)
            .environmentObject(phone.settings).environmentObject(phone.entitlements))
        XCTAssertTrue(screen.shown.contains(event.isStateChange ? "Entry" : "Triggered by"), "the screen's facts are laid out - a control: \(screen.shown)")
        return screen.shown.filter { $0.hasPrefix("Duration") || $0.hasPrefix("Recording") }
            .sorted { (screen.frames[$0]?.minY ?? 0) < (screen.frames[$1]?.minY ?? 0) }
    }

    /// The real screen, its values with it (astra-117f-22). Red: "Duration" for the first three.
    func testTheEventsScreenHasTheRowOnlyWhereItSaysSomething() throws {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 0 }
        XCTAssertEqual(try rows(entry("networkBack.250"), on: phone), [], "Network back after 4 min 10 s")
        XCTAssertEqual(try rows(loss, on: phone), [], "Signal loss")
        XCTAssertEqual(try rows(noise(), on: phone), [], "a noise that persists")
        XCTAssertEqual(try rows(entry("covered", lasting: 12), on: phone), ["Duration 12.00 s"], "a covered screen of 12 s")
        XCTAssertEqual(try rows(withAClip(noise()), on: phone), ["Recording Front 5.0 s"], "a noise's clip")
        XCTAssertEqual(try rows(withAClip(TableRecords.made([.touch], lasting: 0)), on: phone), ["Recording Front 5.0 s"],
                       "a clip's length does not come from the record's end")
    }

    /// Twenty minutes of handling with a clip of its first five seconds: both times, the flood's above the clip's. A trip with a clip has the clip's
    /// alone, as before, and so has a flood of one. Red: the clip's alone for all.
    func testAFloodWithAClipShowsHowLongItLasted() throws {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 0 }
        func handling(_ count: Int?) -> Event { withAClip(TableRecords.made([.motion], lasting: 1_200) { $0.sustainedCount = count }) }
        XCTAssertEqual(try rows(handling(400), on: phone), ["Duration 1200.00 s", "Recording Front 5.0 s"])
        for count in [nil, 1] { XCTAssertEqual(try rows(handling(count), on: phone), ["Recording Front 5.0 s"], "count \(count.map(String.init) ?? "none")") }
        var both = handling(400)
        (both.secondaryMediaFilename, both.secondaryCamera, both.secondaryDuration) = ("rear.mov", "rear", 4)
        XCTAssertEqual(try rows(both, on: phone), ["Duration 1200.00 s", "Recording Front 5.0 s · Rear 4.0 s"], "clips of both cameras")
    }
}
