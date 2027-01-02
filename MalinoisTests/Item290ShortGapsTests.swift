//
//  Item290ShortGapsTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.18's row 15: something takes the microphone, or the camera, for less than 30 seconds, again and again. Each time was too short for an entry,
//  so the log said nothing of a night in which Sound or Vision was out for minutes. Now they are added up, and once in an armed session an entry says so
//  (words.html, 8 and 9; approved by the developer, 2026-12-24). The other half of the row is what must not count: a doubt every morning, for the moments that
//  Malinois itself makes, would be as bad. Vision's half on the engine is in Item265TripwireOutageTests. Written before the rule, red at that commit unless
//  marked a guard.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290ShortGapsTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290ShortGaps")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The rule

    /// Sound's recorder as the rule sees it, asked ten times a second, as the app asks.
    private struct Recorder {
        var tracker = SoundHealthTracker()
        var now: TimeInterval = 1_000
        private(set) var reports: [SoundHealthTracker.Report] = []

        mutating func hears(_ seconds: Double = 5) { ask(true, seconds) }
        mutating func hearsNothing(_ seconds: Double) { ask(false, seconds) }
        private mutating func ask(_ hears: Bool, _ seconds: Double) {
            for _ in 0..<Int((seconds * 10).rounded()) {
                if let report = tracker.observe(recording: hears, at: now) { reports.append(report) }
                now += 0.1
            }
        }
    }

    private func recorder(after gaps: [Double]) -> Recorder {
        var recorder = Recorder()
        recorder.hears()
        for gap in gaps {
            recorder.hearsNothing(gap)
            recorder.hears()
        }
        return recorder
    }

    /// The last silent reading comes just before the thirty seconds are over, and the next one hears: too long for a short gap, and no reading was there at which the
    /// outage could be told. It is told as it ends, with its end, and counts as one of the three. Red: nothing, however often.
    func testASilenceThatEndsAtThirtySecondsIsAnOutageThatIsOver() throws {
        var tracker = SoundHealthTracker(), reports: [[SoundHealthTracker.Report]] = []
        for outage in 0..<4 {
            let start = 1_000 + 100 * TimeInterval(outage)
            let its = [(true, 0.0), (false, 1), (false, 30.9), (true, 31), (true, 31.1)].compactMap { hears, at in tracker.observe(recording: hears, at: start + at) }
            reports.append(its)
        }
        XCTAssertEqual(reports, [[.outageThatIsOver], [.outageThatIsOver], [.unavailable], []], "the third's end is not written, and there is no fourth")
        var silent = SoundHealthTracker()
        let still = [(true, 0.0), (false, 1), (false, 31), (true, 31.1)].compactMap { hears, at in silent.observe(recording: hears, at: at) }
        XCTAssertEqual(still, [.unavailable, .restored], "still silent at thirty seconds - a control")
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        phone.engine.handleSoundHealthReport(.outageThatIsOver)
        XCTAssertEqual(phone.store.events.reversed().compactMap(\.stateChange).filter { $0.hasPrefix("sound") }, ["soundUnavailable", "soundRestored"])
        phone.engine.disarm()
    }

    /// Two gaps or more, and 30 seconds in all: told once, as the one ends that fills them. One alone is not, however near it comes, nor many that stay under
    /// 30 seconds. Red: never.
    func testShortGapsAreToldOnceTheyAddUpToThirtySeconds() {
        XCTAssertEqual(recorder(after: [20, 15]).reports, [.unavailableRepeatedly])
        XCTAssertEqual(recorder(after: [20]).reports, [], "one alone")
        XCTAssertEqual(recorder(after: [29.5]).reports, [], "one alone, just under an outage")
        XCTAssertEqual(recorder(after: [10, 10]).reports, [], "20 s in all")
        XCTAssertEqual(recorder(after: [10, 10, 10.5]).reports, [.unavailableRepeatedly])
        XCTAssertEqual(recorder(after: [20, 15, 20, 15, 25]).reports, [.unavailableRepeatedly], "once in an armed session")
        XCTAssertEqual(recorder(after: Array(repeating: 3, count: 9)).reports, [], "27 s in all")
        XCTAssertEqual(recorder(after: Array(repeating: 3, count: 11)).reports, [.unavailableRepeatedly])
        var again = recorder(after: [20, 15])
        again.tracker.reset()
        again.hears()
        again.hearsNothing(20)
        again.hears()
        XCTAssertEqual(again.reports, [.unavailableRepeatedly], "the next armed session counts from nought")
        again.hearsNothing(15)
        again.hears()
        XCTAssertEqual(again.reports, [.unavailableRepeatedly, .unavailableRepeatedly])
    }

    /// The rule by itself: one gap is not "more than once", however long.
    func testOneGapAloneIsNeverTold() {
        var gaps = ShortGaps()
        XCTAssertFalse(gaps.end(after: 31))
        XCTAssertTrue(gaps.end(after: 1))
        XCTAssertFalse(gaps.end(after: 31), "once")
        XCTAssertEqual(gaps.number, 3)
    }

    /// A gap of 30 seconds or more has entries of its own, and is not added. Nor does the limit of three such entries end the counting of the short ones. Red for
    /// the last.
    func testAnOutageThatIsToldIsNotAddedToTheShortGaps() {
        XCTAssertEqual(recorder(after: [40, 20]).reports, [.unavailable, .restored], "one short one")
        XCTAssertEqual(recorder(after: [40, 20, 15]).reports, [.unavailable, .restored, .unavailableRepeatedly])
        XCTAssertEqual(recorder(after: [40, 40, 40]).reports, [.unavailable, .restored, .unavailable, .restored, .unavailable], "a control")
        XCTAssertEqual(recorder(after: [40, 40, 40, 20, 15]).reports.last, .unavailableRepeatedly, "past the three")
        XCTAssertEqual(recorder(after: [40, 40, 40, 35, 20]).reports.count, 5, "nor is a fourth long one, which has no entry")
    }

    /// Malinois stops the recorder itself, for a clip with sound or the siren, and a recorder that was just started gives no level for a moment. A photo or a clip
    /// without sound can disturb it as briefly, with no word to Sound. A hundred of either would add up to a doubt that nobody caused, so no silence of less than
    /// two seconds counts. From there on it is a microphone that doesn't come back. A gap that a pause, or time off the screen, cuts short is dropped. Red for the
    /// slow starts alone; a guard for the others.
    func testTheMomentsThatMalinoisMakesDoNotCount() {
        func starts(_ number: Int, silentFor seconds: Double) -> [SoundHealthTracker.Report] {
            var recorder = recorder(after: [])
            for _ in 0..<number {
                recorder.tracker.pause()
                recorder.hearsNothing(seconds)
                recorder.hears()
            }
            return recorder.reports
        }
        XCTAssertEqual(starts(100, silentFor: 1), [])
        XCTAssertEqual(starts(100, silentFor: 1.9), [])
        XCTAssertEqual(recorder(after: Array(repeating: 1.9, count: 100)).reports, [], "with no pause, as at a photo")
        XCTAssertEqual(starts(15, silentFor: 2.5), [.unavailableRepeatedly], "a microphone that comes back late, again and again")
        var cut = recorder(after: [])
        for _ in 0..<5 {
            cut.hearsNothing(20)
            cut.tracker.pause()
            cut.hears()
        }
        XCTAssertEqual(cut.reports, [], "cut short by a pause")
        var first = Recorder()
        first.tracker.noteCalibrationSample()
        first.hearsNothing(1.5)
        first.hears()
        for gap in [15, 14.5] {
            first.hearsNothing(gap)
            first.hears()
        }
        XCTAssertEqual(first.reports, [], "nor the start of an armed session: 29.5 s in all without it")
    }

    // MARK: - An armed phone

    @MainActor private final class Room {
        var level = -60.0
        var now: TimeInterval = 1_000
        var hears = true
    }

    /// An armed phone with Sound on, its microphone, and one look at the level.
    private func armed(_ room: Room) throws -> (phone: Item290ArmedPhone, audio: AudioMonitor, look: () -> Void) {
        let phone = Item290ArmedRig.phone { $0.enabledSensors = [.touch, .audio] }
        let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        audio.recordingForTesting = { room.hears }
        audio.currentLevelForTesting = { room.level }
        audio.uptimeForTesting = { room.now }
        audio.recorderStartForTesting = { (true, true) }
        audio.deactivateAudioSessionForTesting = {}
        Item290ArmedRig.arm(phone)
        return (phone, audio, audio.queuedMeterTickForTesting(calibration: false))
    }

    private func soundsEntries(_ phone: Item290ArmedPhone) -> [String] {
        phone.store.events.reversed().compactMap(\.stateChange).filter { $0.hasPrefix("sound") }
    }

    /// Something takes the microphone for 20 seconds, then for 15, then for 25. The log says it once, in the approved words, and Home that monitoring was
    /// interrupted. The next armed session counts anew. Red: nothing.
    func testAMicrophoneTakenAgainAndAgainLeavesOneEntry() throws {
        let room = Room()
        let (phone, _, look) = try armed(room)
        func taken(for seconds: TimeInterval) {
            look()
            room.hears = false
            look()
            room.now += seconds
            room.hears = true
            look()
            room.now += 60
        }
        taken(for: 20)
        XCTAssertEqual(soundsEntries(phone), [], "20 s")
        taken(for: 15)
        XCTAssertEqual(soundsEntries(phone), ["soundUnavailableRepeatedly"], "and 15 s")
        taken(for: 25)
        XCTAssertEqual(soundsEntries(phone), ["soundUnavailableRepeatedly"], "once")
        let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == "soundUnavailableRepeatedly" })
        XCTAssertEqual(entry.sensorSummary, "Sound tripwire unavailable more than once while armed, for 30 s or more in all")
        phone.engine.disarm()
        XCTAssertTrue(HomeAfterDisarm(of: phone.store, reArmNotice: false).lines.contains(.interrupted))
        Item290ArmedRig.arm(phone)
        taken(for: 20)
        XCTAssertEqual(soundsEntries(phone).count, 1, "a new armed session: 20 s")
        taken(for: 15)
        XCTAssertEqual(soundsEntries(phone).count, 2, "and 15 s")
        phone.engine.disarm()
    }

    /// Forty clips with sound in a night, and after each a second in which the recorder, just started, says that it records and gives only its floor. No entry. A
    /// guard: the first try of this rule would have written one. Two real gaps after them, with a planned pause between, are told: the sum still counts.
    func testFortyClipsWithSoundLeaveNone() throws {
        let room = Room()
        let (phone, audio, look) = try armed(room)
        for _ in 0..<40 {
            audio.pauseForCapture()
            room.now += 5
            audio.start()
            room.level = -160
            look()
            room.now += 1
            look()
            room.level = -60
            look()
            room.now += 60
        }
        XCTAssertEqual(soundsEntries(phone), [])
        for _ in 0..<2 {
            look()
            room.hears = false
            look()
            room.now += 16
            room.hears = true
            look()
            audio.pauseForCapture()
            room.now += 5
            audio.start()
        }
        XCTAssertEqual(soundsEntries(phone), ["soundUnavailableRepeatedly"], "two of sixteen seconds")
        phone.engine.disarm()
    }
}
