//
//  Item290LeftBeforeArmingTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 7 (docs/design/1.17/armed-session.md, decision 2 and Appendix F; ADR 0122, decision 12):
//  Malinois leaves the screen, as when the phone is locked, before it is armed. It does not go live there, where nothing would be
//  watched: it waits. When it is back, an arm the owner started stays disarmed, and an automatic re-arm calibrates and says since when
//  nothing was monitored. The value by itself is in Item290ArmedValueTests, a close while it waits in Item290ArmedStopsTests and
//  Item276CountdownLapseCapTests. Written before the change, red at that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290LeftBeforeArmingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Left")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let staysDisarmed = "stayedDisarmed"

    /// A phone whose countdown of `grace` seconds has begun: the owner's, or an automatic re-arm's.
    private func countingDown(grace: Int, calibration: TimeInterval = 0.1, card: TimeInterval = 0.1, reArm: Bool = false) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = calibration
        timing.calibrationReview = card
        let phone = Item290ArmedRig.phone(timing: timing) { $0.gracePeriodSeconds = grace }
        if reArm {
            UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
            phone.engine.performRecoveryReArm()
        } else {
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
        }
        XCTAssertEqual(phone.engine.sessionPhase, .countdown, "it counts down - a control")
        XCTAssertEqual(phone.engine.armWasAutoRecovered, reArm, "begun by whom - a control")
        return phone
    }

    private func come(to stage: SessionPhase, _ phone: Item290ArmedPhone, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == stage }, timeout: 5), "at \(stage) - a control",
                      file: file, line: line)
    }

    private func entries(_ phone: Item290ArmedPhone, _ kind: String) -> Int { phone.store.events.filter { $0.stateChange == kind }.count }

    // MARK: - It waits

    /// Locked during the countdown, or while it calibrated, and left so: nothing says that the phone is armed. Whoever opens Malinois then finds it
    /// disarmed, and it stays so; a quiet entry says that and when. It is no cancel, and the next arm is as any. Red: it calibrated at once and
    /// was armed, in their hand, with no Cancel.
    func testAnArmTheOwnerStartedStaysDisarmedAfterAWait() {
        for whileCalibrating in [false, true] {
            let left = "left while it calibrated: \(whileCalibrating)"
            let phone = countingDown(grace: whileCalibrating ? 0 : 1, calibration: 1)
            let before = [Self.staysDisarmed, "armed", "armingCancelled"].map { entries(phone, $0) }
            if whileCalibrating { come(to: .calibrating, phone) }
            phone.engine.handleEnteredBackground()
            Item290ArmedRig.pump(until: { false }, timeout: 2.5)
            XCTAssertEqual(entries(phone, "armed"), before[1], "\(left): not armed off the screen")
            XCTAssertEqual(entries(phone, Self.staysDisarmed), before[0], "\(left): nothing said before the return")
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(phone.engine.sessionPhase, .disarmed, "\(left): at once")
            XCTAssertEqual(entries(phone, Self.staysDisarmed), before[0] + 1, "\(left): its entry")
            XCTAssertEqual(phone.store.events.first?.armedSession, Event.noArmedSession, "\(left): it names no armed session")
            XCTAssertEqual(entries(phone, "armingCancelled"), before[2], "\(left): nobody cancelled")
            XCTAssertEqual(Set(Item290Mark.saved().keys), [], "\(left): no mark is left")
            phone.engine.handleScenePhase(true)
            Item290ArmedRig.pump(until: { false }, timeout: 1.5)
            XCTAssertEqual(phone.engine.sessionPhase, .disarmed, "\(left): and it stays so")
            XCTAssertEqual(entries(phone, Self.staysDisarmed), before[0] + 1, "\(left): said once")
            phone.settings.gracePeriodSeconds = 0
            Item290ArmedRig.arm(phone)
            phone.engine.disarm()
        }
    }

    /// Back within the countdown nothing stopped, and past the fifth departure in a row, which has no record of its own, neither has its return.
    func testTheReturnHasAnEntryWhereItsDepartureHas() {
        let phone = countingDown(grace: 1)
        for _ in 0..<4 {
            phone.engine.handleEnteredBackground()
            phone.engine.handleScenePhase(true)
        }
        XCTAssertEqual(entries(phone, Self.staysDisarmed), 0, "back in time")
        for (departure, count) in [(5, 1), (6, 1), (7, 1)] {
            if departure > 5 {
                phone.engine.beginArming()
                phone.engine.confirmGuidedAccessAndStartGrace()
            }
            phone.engine.handleEnteredBackground()
            Item290ArmedRig.pump(until: { false }, timeout: 1.3)
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(phone.engine.sessionPhase, .disarmed, "departure \(departure): disarmed all the same")
            XCTAssertEqual(entries(phone, Self.staysDisarmed), count, "departure \(departure)")
        }
        XCTAssertEqual(entries(phone, Event.countdownLapsesCappedKind), 1, "the entry that says so - a control")
    }

    /// Its words, its icon, and that the owner's other devices read it, with no alert. Red: another device dropped it.
    func testItsEntryReachesTheOtherDevicesQuietly() throws {
        var entry = Event(startDate: Date(), endDate: Date(), triggeredSensors: [])
        entry.stateChange = Self.staysDisarmed
        XCTAssertEqual(entry.sensorSummary, "Malinois was opened again and stays disarmed: it had left the screen before it was armed.")
        let icon = EventRow.placeholderIcon(for: Self.staysDisarmed)
        XCTAssertEqual(icon, EventRow.placeholderIcon(for: "armingInterrupted"))
        XCTAssertNotNil(UIImage(systemName: icon), "an SF Symbol this iOS has")
        XCTAssertTrue(Event.isWrittenOnlyWhileDisarmed(Self.staysDisarmed))
        let record = CloudExfiltrator.makeStateRecord(entry, kind: Self.staysDisarmed, deviceName: "iPhone Air")
        XCTAssertEqual(CloudExfiltrator.stateEvent(from: record)?.stateChange, Self.staysDisarmed)
        XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: Self.staysDisarmed), "no alert through iCloud")
        XCTAssertTrue(WatchAlertRelay.alerts(for: [entry], alertsOn: true).isEmpty, "nor to the watch")
    }

    /// An automatic re-arm waits, and goes on at the return: it calibrates and is armed, and both arming screens say since when nothing was
    /// monitored. Red, before stage 7: it was armed off the screen, with nothing watching.
    func testAReArmThatRanOutOffTheScreenGoesOnAtTheReturn() throws {
        let phone = countingDown(grace: 1, calibration: 0.5, card: 0.5, reArm: true)
        let left = Date()
        phone.engine.handleEnteredBackground()
        Item290ArmedRig.pump(until: { false }, timeout: 2.5)
        XCTAssertEqual(entries(phone, "armed"), 0, "not armed off the screen")
        XCTAssertFalse(phone.engine.isLive)
        XCTAssertNil(phone.engine.liveArmedSession)
        XCTAssertNil(phone.engine.notMonitoredSince, "said at the return")
        phone.engine.handleScenePhase(true)
        come(to: .calibrating, phone)
        let since = try XCTUnwrap(phone.engine.notMonitoredSince, "said while it calibrates")
        XCTAssertEqual(since.timeIntervalSince(left), 0, accuracy: 0.5, "from when it left the screen")
        come(to: .card, phone)
        XCTAssertEqual(phone.engine.notMonitoredSince, since, "and on the Calibrated card")
        come(to: .watching, phone)
        XCTAssertEqual(entries(phone, "armed"), 1, "armed now")
        XCTAssertEqual(entries(phone, Self.staysDisarmed), 0)
        XCTAssertEqual(phone.store.events.filter { $0.interrupted == true }.count, 1, "one departure, one record")
        phone.engine.disarm()
        XCTAssertNil(phone.engine.notMonitoredSince, "over with the session")
    }

    /// Back with time left, the countdown goes on to the end it had, and nothing was missed (a guard).
    func testBackWithinTheCountdownItGoesOn() throws {
        let phone = countingDown(grace: 60)
        let end = try XCTUnwrap(phone.engine.armingFlow.graceEndsAt)
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.sessionPhase, .countdown)
        XCTAssertEqual(phone.engine.armingFlow.graceEndsAt, end)
        XCTAssertNil(phone.engine.notMonitoredSince)
        phone.engine.cancelArming()
    }

    /// An automatic re-arm, locked while it calibrates: that calibration is over, its sensors stop, and at the return another begins from its beginning, for its whole
    /// time. Red: it went on, and armed the phone off the screen.
    func testLeftWhileItCalibratesItCalibratesAnew() {
        let phone = countingDown(grace: 0, calibration: 2, card: 1, reArm: true)
        let motion = FakeCalibratingMonitor(type: .motion)
        phone.engine.replaceMonitorForTesting(motion)
        come(to: .calibrating, phone)
        XCTAssertEqual(motion.beginCalibrations, 1, "a control")
        Item290ArmedRig.pump(until: { false }, timeout: 0.6)
        let stops = motion.stops
        phone.engine.handleEnteredBackground()
        XCTAssertEqual(motion.stops, stops + 1, "its sensors stop")
        Item290ArmedRig.pump(until: { false }, timeout: 2.5)
        XCTAssertFalse(phone.engine.isLive, "not armed off the screen")
        XCTAssertEqual(motion.endCalibrations, 0, "and what it had is not taken for a calibration")
        let back = Date()
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.sessionPhase, .calibrating, "at once")
        XCTAssertEqual(motion.beginCalibrations, 2, "from its beginning")
        XCTAssertLessThan(phone.engine.calibrationProgress, 0.3)
        XCTAssertNotNil(phone.engine.notMonitoredSince)
        come(to: .card, phone)
        XCTAssertGreaterThan(Date().timeIntervalSince(back), 1.9, "for its whole time")
        XCTAssertEqual(motion.endCalibrations, 1)
        phone.engine.disarm()
    }

    /// A cancel, which needs no PIN, ends the owner's wait whenever it comes, and is counted in the log; no return brings the arm back.
    func testACancelEndsTheWait() {
        let phone = countingDown(grace: 1, calibration: 5)
        phone.engine.handleEnteredBackground()
        Item290ArmedRig.pump(until: { false }, timeout: 1.5)
        phone.engine.cancelArming()
        XCTAssertEqual(phone.engine.sessionPhase, .disarmed)
        phone.engine.handleScenePhase(true)
        Item290ArmedRig.pump(until: { false }, timeout: 0.5)
        XCTAssertEqual(phone.engine.sessionPhase, .disarmed, "nothing brings it back")
        XCTAssertEqual(entries(phone, "armed"), 0)
        XCTAssertEqual(entries(phone, "armingCancelled"), 1, "its entry")
        XCTAssertEqual(entries(phone, Self.staysDisarmed), 0, "and no other")
        XCTAssertNil(Item290Mark.saved()[.countdown], "and no mark")
    }

    /// An automatic re-arm waits in the same way, is armed after the return, and only the PIN stops it meanwhile.
    func testAnAutomaticReArmWaitsToo() {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 1 }
        UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
        phone.engine.performRecoveryReArm()
        XCTAssertEqual(phone.engine.sessionPhase, .countdown, "it counts down - a control")
        phone.engine.handleEnteredBackground()
        Item290ArmedRig.pump(until: { false }, timeout: 2)
        XCTAssertEqual(entries(phone, "armed"), 0, "not armed off the screen")
        XCTAssertNotNil(Item290Mark.saved()[.reArming], "a close now is a stopped re-arm, tried again")
        phone.engine.cancelArming()
        XCTAssertTrue(phone.engine.isUnderWay, "Cancel does not end it")
        phone.engine.handleScenePhase(true)
        come(to: .watching, phone)
        XCTAssertEqual(entries(phone, "armed"), 1)
        phone.engine.disarm()
    }

    /// Under the Calibrated card the sensors run: a departure from there is the armed session's own, as before (a guard).
    func testUnderTheCardADepartureIsTheArmedSessionsOwn() {
        let phone = Item290ArmedRig.phone(at: .card)
        phone.engine.handleEnteredBackground()
        XCTAssertTrue(phone.engine.isLive)
        phone.engine.handleScenePhase(true)
        XCTAssertNil(phone.engine.notMonitoredSince)
        XCTAssertTrue(phone.store.events.contains { $0.stateChange?.hasPrefix("resumed.") == true }, "its time away is said by its own entry")
        phone.engine.disarm()
    }

    // MARK: - Its words

    /// The time alone where it is today's, and with its day where it is not. Red: nothing was said.
    func testTheTimeHasItsDayWhenThatIsNotToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let night = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 23, minute: 42)))
        let time = night.formatted(.dateTime.hour().minute())
        XCTAssertEqual(night.clockWithItsDay(asOf: night.addingTimeInterval(300), calendar: calendar), time, "the same day")
        let morning = night.clockWithItsDay(asOf: night.addingTimeInterval(8 * 3_600), calendar: calendar)
        XCTAssertEqual(morning, night.formatted(.dateTime.weekday(.abbreviated)) + " " + time, "the next morning")
        XCTAssertEqual(ArmingView.notMonitoredLine(since: night, now: night.addingTimeInterval(8 * 3_600), calendar: calendar),
                       "Nothing was monitored from \(morning) until now: Malinois left the screen before it was armed.")
    }

    /// The weekday stands for the five days before today alone. From six days before on the date stands in its place, so that no weekday names two days: a stretch
    /// of ten days read as one of three, and the last as before the first (1.18's second look, mythos-118K-3). By calendar days, not by hours: just after midnight
    /// and just before it alike, and where a day begins at 1:00, as in São Paulo on November 4, 2018. A time after today has its date too. Red: the weekday.
    func testFromSixDaysBeforeOnATimeHasItsDate() throws {
        for zone in [TimeZone.current, try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            func time(_ day: Int, _ hour: Int) throws -> Date {
                try XCTUnwrap(calendar.date(from: DateComponents(year: 2018, month: 11, day: day, hour: hour, minute: 30)))
            }
            for (today, hour) in [(5, 0), (5, 23), (9, 0), (9, 23)] {
                let now = try time(today, hour)
                for before in -9...14 {
                    for then in [try time(today - before, 0), try time(today - before, 23)] {
                        let clock = then.formatted(.dateTime.hour().minute())
                        let expected = switch before {
                        case 0: clock
                        case 1...5: then.formatted(.dateTime.weekday(.abbreviated)) + " " + clock
                        default: then.formatted(.dateTime.month(.abbreviated).day()) + ", " + clock
                        }
                        XCTAssertEqual(then.clockWithItsDay(asOf: now, calendar: calendar), expected, "\(zone.identifier): \(then), read at \(now)")
                    }
                }
            }
        }
    }

    private static let line = "Nothing was monitored from "

    /// The countdown says not to lock the phone. After a re-arm's wait, "Calibrating sensors…" and the Calibrated card each have the line; an arm
    /// that never left has it on neither. Red, before stage 7: none was there.
    func testTheScreensSayIt() throws {
        for left in [true, false] {
            UserDefaults.standard.removeObject(forKey: Item290Mark.lastReArm.rawValue)
            let phone = countingDown(grace: 4, calibration: 1, card: 1, reArm: left)
            let screen = try Shown(phone)
            defer { screen.close() }
            XCTAssertTrue(Item290ArmedRig.pump(until: { screen.has("Set the device down. Don't lock it: the screen goes dark by itself.") },
                                               timeout: 3), "the countdown")
            if left {
                phone.engine.handleEnteredBackground()
                Item290ArmedRig.pump(until: { false }, timeout: 4.2)
                phone.engine.handleScenePhase(true)
            }
            for stage in [SessionPhase.calibrating, .card] {
                come(to: stage, phone)
                // On the card, once the screen before it is gone: that one has the same line.
                let isDrawn = Item290ArmedRig.pump(until: {
                    stage != .card || ((screen.has(ArmingView.calibrated) || screen.has(ArmingView.notFullyCalibrated)) && screen.count(from: Self.line) <= 1)
                }, timeout: 0.7)
                XCTAssertTrue(isDrawn, "at \(stage) - a control")
                let isSaid = Item290ArmedRig.pump(until: { screen.has(from: Self.line) }, timeout: 0.3)
                XCTAssertEqual(isSaid, left, "at \(stage), left before: \(left)")
            }
            phone.engine.disarm()
        }
    }

    /// The arming screens as they are laid out, and the lines on them.
    @MainActor private final class Shown {
        private let recorder = OnScreenRecorder()
        private let window: UIWindow

        init(_ phone: Item290ArmedPhone) throws {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "the test host's window")
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 402, height: 2_000)
            window.rootViewController = UIHostingController(rootView: ArmingView()
                .environmentObject(phone.engine).environmentObject(phone.settings)
                .environment(\.onScreenRecorder, recorder))
            window.isHidden = false
        }

        func has(_ text: String) -> Bool { recorder.shown.contains(text) }
        func has(from start: String) -> Bool { count(from: start) > 0 }
        func count(from start: String) -> Int { recorder.shown.filter { $0.hasPrefix(start) }.count }
        func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }
}
