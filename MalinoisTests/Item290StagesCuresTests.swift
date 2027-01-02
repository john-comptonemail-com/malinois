//
//  Item290StagesCuresTests.swift
//  MalinoisTests
//
//  BACKLOG 290: what the outside look at the armed session's last stages found (117c), and what was ruled for 1.17. Leaving the screen before
//  the phone is armed and coming back to it, a setting whose entry can't be saved, another screen that was there before the countdown, a re-arm
//  that was declined, "Arming did not complete" many times in a row, and what is noted off the screen. Each is red at its commit.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290StagesCuresTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Cures")
        UserDefaults.standard.removeObject(forKey: Self.unfinishedRunKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: Self.unfinishedRunKey)
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// Spelled out: a name that changed would begin a phone's count anew at its update.
    nonisolated private static let unfinishedRunKey = "com.malinois.arming.unfinishedRun"
    private static let staysDisarmed = "stayedDisarmed"
    private static let unfinished = "armingInterrupted"

    /// The clock no setting moves, as far ahead as a test says.
    @MainActor private final class SteadyClock {
        var ahead = Duration.zero
        func use(on phone: Item290ArmedPhone) { phone.engine.lapseClockForTesting = { [self] in ContinuousClock.now + ahead } }
    }

    private func pump(_ seconds: TimeInterval) { Item290ArmedRig.pump(until: { false }, timeout: seconds) }

    private func wait(_ what: String, file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool) {
        XCTAssertTrue(Item290ArmedRig.pump(until: condition, timeout: 5), what, file: file, line: line)
    }

    /// A phone whose countdown of `grace` seconds has begun: the owner's, or an automatic re-arm's.
    private func countingDown(grace: Int = 60, calibration: TimeInterval = 0.1, reArm: Bool = false,
                              _ configure: (AppSettings) -> Void = { _ in }) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = calibration
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.gracePeriodSeconds = grace
            configure($0)
        }
        begin(phone, reArm: reArm)
        XCTAssertEqual(phone.engine.sessionPhase, .countdown, "it counts down - a control")
        XCTAssertEqual(phone.engine.armWasAutoRecovered, reArm, "begun by whom - a control")
        return phone
    }

    private func begin(_ phone: Item290ArmedPhone, reArm: Bool) {
        if reArm {
            UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
            phone.engine.performRecoveryReArm()
        } else {
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
        }
    }

    private func entries(_ store: EventStore, _ kind: String) -> [Event] { store.events.filter { $0.stateChange == kind && !$0.isMirrored } }

    private func departures(_ store: EventStore) -> [Event] {
        store.events.filter { $0.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue && !$0.isMirrored }
    }

    // MARK: - 1. How long it was away

    /// Malinois was off the screen past the end of a minute's countdown, just so, for ten minutes or for an hour, and by the phone's clock for a moment: the countdown is
    /// over. An arm the owner started stays disarmed, with its entry; an automatic re-arm calibrates, and says since when nothing was monitored. Red: the countdown went on.
    func testTheWaitIsMeasuredOnTheClockNoSettingMoves() throws {
        for (reArm, away) in [(false, 61), (false, 600), (false, 3_600), (true, 61), (true, 600), (true, 3_600)] {
            UserDefaults.standard.removeObject(forKey: Item290Mark.lastReArm.rawValue)
            let clock = SteadyClock(), phone = countingDown(calibration: 1, reArm: reArm)
            clock.use(on: phone)
            let said = entries(phone.store, Self.staysDisarmed).count
            phone.engine.handleEnteredBackground()
            clock.ahead = .seconds(away)
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(phone.engine.sessionPhase, reArm ? .calibrating : .disarmed, "an automatic re-arm: \(reArm), away for \(away) s")
            XCTAssertEqual(entries(phone.store, Self.staysDisarmed).count, said + (reArm ? 0 : 1), "an automatic re-arm: \(reArm), away for \(away) s")
            XCTAssertEqual(phone.engine.notMonitoredSince != nil, reArm, "since when: \(reArm), away for \(away) s")
            phone.engine.disarm()
        }
    }

    /// Back in time, the countdown goes on for as long as was left of it: its end is a moment on the clock that no setting moves, and doesn't move either (row 98 of
    /// 1.18; until then it was a time of day, put right at the return).
    func testBackInTimeTheCountdownGoesOnForWhatWasLeft() throws {
        for reArm in [false, true] {
            for away in [3, 40] {
                let clock = SteadyClock(), phone = countingDown(reArm: reArm), what = "away for \(away) s, an automatic re-arm: \(reArm)"
                clock.use(on: phone)
                let end = try XCTUnwrap(phone.engine.armingFlow.graceEndsAt, what)
                phone.engine.handleEnteredBackground()
                clock.ahead = .seconds(away)
                phone.engine.handleScenePhase(true)
                XCTAssertEqual(phone.engine.sessionPhase, .countdown, what)
                XCTAssertEqual(phone.engine.armingFlow.graceEndsAt, end, what)
                Item290ArmedRig.pump(until: { phone.engine.graceRemaining <= 60 - away }, timeout: 1)
                XCTAssertEqual(Double(phone.engine.graceRemaining), 59.5 - Double(away), accuracy: 1.5, "what the screen shows: \(what)")
                XCTAssertNil(phone.engine.notMonitoredSince, "nothing was missed: \(what)")
                XCTAssertEqual(entries(phone.store, Self.staysDisarmed).count, 0, what)
                phone.engine.disarm()
            }
        }
    }

    /// Such a countdown ends as any other, and the phone is armed: once, and not before the time that was left is over, the owner's arm and an automatic
    /// re-arm.
    func testACountdownThatWasLeftEndsAtItsEnd() throws {
        for reArm in [false, true] {
            UserDefaults.standard.removeObject(forKey: Item290Mark.lastReArm.rawValue)
            let phone = countingDown(grace: 1, reArm: reArm)
            let armed = entries(phone.store, "armed").count
            let end = try XCTUnwrap(phone.engine.armingFlow.graceEndsAt)
            phone.engine.handleEnteredBackground()
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(phone.engine.armingFlow.graceEndsAt, end, "an automatic re-arm: \(reArm)")
            wait("armed, an automatic re-arm: \(reArm)") { phone.engine.isLive }
            XCTAssertGreaterThan(ContinuousClock.now, end, "not before its end, an automatic re-arm: \(reArm)")
            pump(0.3)
            XCTAssertEqual(entries(phone.store, "armed").count, armed + 1, "once")
            phone.engine.disarm()
        }
    }

    // MARK: - 2. One departure

    /// Off the screen, and off it again before Malinois was in front: one time away, one record, with the time of the first. Red: two, and Home named the
    /// later time.
    func testAwayTwiceWithoutAReturnIsOneDeparture() throws {
        for reArm in [false, true] {
            let phone = countingDown(reArm: reArm)
            let before = departures(phone.store).count
            phone.engine.handleScenePhase(false)
            phone.engine.handleEnteredBackground()
            let first = try XCTUnwrap(departures(phone.store).first, "its record - a control")
            pump(0.2)
            for _ in 0..<6 {
                phone.engine.handleScenePhase(false)
                phone.engine.handleEnteredBackground()
            }
            XCTAssertEqual(departures(phone.store).count, before + 1, "an automatic re-arm: \(reArm)")
            XCTAssertEqual(departures(phone.store).first?.startDate, first.startDate, "the time of the first")
            XCTAssertEqual(entries(phone.store, Event.countdownLapsesCappedKind).count, 0, "and none is counted")
            phone.engine.handleScenePhase(true)
            phone.engine.handleEnteredBackground()
            XCTAssertEqual(departures(phone.store).count, before + 2, "after a return the next is one of its own")
            phone.engine.disarm()
        }
    }

    /// An automatic re-arm's countdown, left for the sixth time in a row, which has no record, and closed then: the next start says that monitoring was
    /// interrupted. The owner's own countdown is said there in any case (a guard: it fails where that departure is marked as recorded).
    func testAReArmClosedDuringADeparturePastTheFifthIsTold() {
        let phone = countingDown(reArm: true)
        for _ in 0..<5 {
            phone.engine.handleEnteredBackground()
            phone.engine.handleScenePhase(true)
        }
        XCTAssertEqual(departures(phone.store).count, 5, "a control")
        phone.engine.handleEnteredBackground()
        XCTAssertEqual(departures(phone.store).count, 5, "the sixth has none - a control")
        phone.store.drainIOForTesting()
        func stops(_ store: EventStore) -> Int {
            store.events.filter { $0.interrupted == true && $0.interruptionCause != InterruptionCause.backgroundedDuringCountdown.rawValue }.count
        }
        let before = stops(phone.store)
        let next = TestIsolation.holdingTheStart(Item290ArmedRig.phone(store: EventStore()))
        XCTAssertEqual(stops(next.store), before + 1, "said by the next start")
        XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "and it is owed again")
    }

    // MARK: - 3. The Face ID or Touch ID unlock goes off, on a full iPhone

    /// Its entry can't be saved, and Malinois is closed: the next time the settings are compared, the change is recorded after all. In the same run it has
    /// its one entry. Red: it counted as recorded with the entry that was never saved.
    func testAnUnlockThatGoesOffOnAFullPhoneIsRecordedOnceThereIsRoom() throws {
        for verdict in [BiometricBinding.Verdict.changed, .unbound] {
            let switches = EventStore.SwitchesForTesting()
            let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches)) { $0.biometricUnlock = true }
            phone.engine.recordProtectionChanges()
            phone.store.drainIOForTesting()
            XCTAssertEqual(MonitoringEngine.recordedProtection()?.biometricUnlock, true, "a control")
            func off(_ store: EventStore) -> Int { store.events.filter { $0.stateChange?.hasPrefix("settingOff.biometricUnlock") == true }.count }
            let before = off(phone.store)
            try Item290ArmedRig.fillTheDisk(switches, in: try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder"))
            phone.settings.biometricUnlock = false
            phone.engine.noteUnlockTurnedOff(verdict)
            phone.engine.recordProtectionChanges()   // Settings closes, then an arm
            XCTAssertEqual(off(phone.store), before + 1, "in memory, once: \(verdict)")
            XCTAssertEqual(MonitoringEngine.recordedProtection()?.biometricUnlock, true, "it waits for its entry: \(verdict)")
            phone.store.drainIOForTesting()

            let next = Item290ArmedRig.phone(settings: phone.settings)   // closed, and opened again: the disk has room
            XCTAssertEqual(off(next.store), before, "the entry was never saved - a control")
            next.engine.recordProtectionChanges()
            next.engine.recordProtectionChanges()
            XCTAssertEqual(off(next.store), before + 1, "recorded after all, once: \(verdict)")
            next.store.drainIOForTesting()
            XCTAssertEqual(MonitoringEngine.recordedProtection()?.biometricUnlock, false, "\(verdict)")
        }
    }

    // MARK: - 4. Another screen that was there before the countdown

    /// An automatic re-arm begins under another screen, which stays: it has its entry from going live on, with its length once it is gone. The display is
    /// not turned dark under it, and is once Malinois is in front. Red: no entry, and the other screen went black.
    func testAScreenThatWasThereBeforeTheCountdownHasItsEntryAndStaysLit() throws {
        for covered in [false, true] {
            let phone = Item290ArmedRig.phone()
            phone.engine.handleScenePhase(!covered)
            begin(phone, reArm: true)
            wait("on the armed screen - a control") { phone.engine.sessionPhase == .watching }
            XCTAssertEqual(phone.display.brightness, covered ? 0.8 : 0, accuracy: 0.001, "another screen over it: \(covered)")
            phone.engine.setCaptureFlash(true)
            XCTAssertEqual(phone.display.brightness, 1, accuracy: 0.001, "a photo's light: \(covered)")
            phone.engine.setCaptureFlash(false)
            XCTAssertEqual(phone.display.brightness, covered ? 0.8 : 0, accuracy: 0.001, "and after it: \(covered)")
            pump(MonitoringEngine.coveredScreenSettle + 0.5)
            let entry = entries(phone.store, Event.coveredKind).first
            XCTAssertEqual(entry != nil, covered, "its entry: \(covered)")
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(phone.display.brightness, 0, accuracy: 0.001, "in front it goes dark: \(covered)")
            if let entry {
                let after = try XCTUnwrap(phone.store.events.first { $0.id == entry.id })
                XCTAssertGreaterThan(after.endDate.timeIntervalSince(after.startDate), 2, "from going live to its end")
                XCTAssertEqual(entry.armedSession, phone.engine.liveArmedSession?.uuidString, "of this armed session")
            }
            phone.engine.disarm()
        }
    }

    // MARK: - 5. A re-arm that was declined

    /// "Not re-armed automatically", and the owner arms again: one close within the next minutes is that armed session's first, and the phone arms itself
    /// again. Red: it was declined as a second try of the loop before.
    func testADeclinedReArmDoesNotCountAgainstTheNextArm() throws {
        let owed = Item290Stop(after: "a stop", marks: [.reArmOwed: NSNumber(value: true),
                                                       .lastReArm: NSNumber(value: Date().timeIntervalSince1970 - 20)], journal: nil, log: nil)
        let (phone, _) = try Item290ArmedRig.launch(after: owed, held: false)
        wait("declined - a control") { phone.engine.reArmSkipped }
        XCTAssertNil(Item290Mark.saved()[.reArmOwed], "a control")
        XCTAssertNil(Item290Mark.saved()[.lastReArm], "the time of the last try goes with it")
        phone.settings.gracePeriodSeconds = 0
        Item290ArmedRig.arm(phone)
        let again = Item290ArmedRig.phone(store: EventStore()) { $0.gracePeriodSeconds = 60 }   // closed while armed, and opened again
        wait("tried - a control") { again.engine.isUnderWay || again.engine.reArmSkipped }
        XCTAssertFalse(again.engine.reArmSkipped, "not declined")
        XCTAssertTrue(again.engine.armWasAutoRecovered, "it arms itself again")
        again.engine.disarm()
        phone.engine.disarm()
    }

    // MARK: - 6. "Arming did not complete", many times in a row

    /// Malinois as it starts after it was closed during an arming countdown.
    private func openedAfterAClosedCountdown() -> Item290ArmedPhone {
        UserDefaults.standard.set(true, forKey: Item290Mark.countdown.rawValue)
        let phone = Item290ArmedRig.phone()
        phone.store.drainIOForTesting()
        return phone
    }

    /// None of it needs the PIN, so from the sixth in a row on they count on one entry, across starts of Malinois. Red: an entry for each, which pushed older
    /// ones out of the log.
    func testFromTheSixthInARowArmingThatDidNotCompleteIsCounted() throws {
        for number in 1...7 {
            let phone = openedAfterAClosedCountdown()
            let all = entries(phone.store, Self.unfinished)
            XCTAssertEqual(all.count, min(number, 5), "the \(number)th")
            XCTAssertEqual(all.first?.sensorSummary, number <= 5 ? "Arming did not complete: Malinois ended before the phone was armed"
                               : "Arming did not complete, \(number - 4) times in a row: Malinois ended before the phone was armed", "the \(number)th")
            XCTAssertNil(Item290Mark.saved()[.countdown], "its mark is gone")
        }
        let kept = EventStore()
        XCTAssertEqual(entries(kept, Self.unfinished).first?.sensorSummary, "Arming did not complete, 3 times in a row: Malinois ended before the phone was armed",
                       "on the storage")
    }

    /// The count begins anew once that entry has been read, after ten minutes with none, where the clock was set back, and once an armed session was
    /// live. Red: there was none.
    func testTheCountBeginsAnewOnceItWasRead() throws {
        for reason in ["read", "ten minutes", "the clock set back", "an armed session"] {
            UserDefaults.standard.removeObject(forKey: Self.unfinishedRunKey)
            let before = entries(EventStore(), Self.unfinished).count
            for _ in 0..<6 { _ = openedAfterAClosedCountdown() }
            XCTAssertEqual(entries(EventStore(), Self.unfinished).count, before + 5, "five and a count - a control: \(reason)")
            switch reason {
            case "read":
                let store = EventStore()
                store.markAllSeen(opening: true)
                store.drainIOForTesting()
            case "an armed session":
                let phone = Item290ArmedRig.phone()
                Item290ArmedRig.arm(phone)
                phone.engine.disarm()
                phone.store.drainIOForTesting()
            default:
                var run = try XCTUnwrap(UserDefaults.standard.dictionary(forKey: Self.unfinishedRunKey), reason)
                run["last"] = Date().timeIntervalSince1970 + (reason == "ten minutes" ? -601 : 60)
                UserDefaults.standard.set(run, forKey: Self.unfinishedRunKey)
            }
            let phone = openedAfterAClosedCountdown()
            XCTAssertEqual(entries(phone.store, Self.unfinished).count, before + 6, reason)
            XCTAssertEqual(entries(phone.store, Self.unfinished).first?.sensorSummary, "Arming did not complete: Malinois ended before the phone was armed", reason)
        }
    }

    /// The entry that the later ones count on is lost here, and iCloud's copy of it is back under the same number. The next one is this iPhone's own again, an entry of
    /// its own, since Home passes a copy over. Red: it was counted on the copy, and Home said nothing.
    func testNoneIsCountedOnACopyFromICloud() throws {
        for _ in 0..<5 { _ = openedAfterAClosedCountdown() }
        let log = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent(Item290Stop.logName)
        var rows = try JSONDecoder().decode([Event].self, from: Data(contentsOf: log))
        let last = try XCTUnwrap(rows.firstIndex { $0.stateChange == Self.unfinished })
        rows[last].sourceDevice = "This iPhone, by iCloud"
        try JSONEncoder().encode(rows).write(to: log)
        try? FileManager.default.removeItem(at: log.deletingLastPathComponent().appendingPathComponent(Item290Stop.journalName))
        let phone = openedAfterAClosedCountdown()
        XCTAssertTrue(phone.store.events.contains { $0.id == rows[last].id && $0.isMirrored }, "the copy is there - a control")
        XCTAssertEqual(entries(phone.store, Self.unfinished).count, 5, "four of the first five, and the new one")
        XCTAssertEqual(phone.store.events.first { $0.id == rows[last].id }?.cancelCount, rows[last].cancelCount, "nothing is counted on the copy")
    }

    /// Closed while it was off the screen, past the fifth: the departure has a record, and its end is an entry right after it, by which Home tells the two together.
    /// Counted on an older entry, the departure had no end, and Home passed over it to a later one. The next without a departure is counted again.
    func testTheEndOfADepartureIsAnEntryOfItsOwn() throws {
        for _ in 0..<5 { _ = openedAfterAClosedCountdown() }
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 60 }
        begin(phone, reArm: false)
        phone.engine.handleEnteredBackground()
        phone.store.drainIOForTesting()
        XCTAssertEqual(entries(phone.store, Self.unfinished).count, 5, "a control")
        let next = Item290ArmedRig.phone()
        next.store.drainIOForTesting()
        XCTAssertEqual(entries(next.store, Self.unfinished).count, 6, "its end")
        XCTAssertEqual(next.store.events.first?.stateChange, Self.unfinished, "the newest")
        XCTAssertEqual(next.store.events.dropFirst().first?.interruptionCause, InterruptionCause.backgroundedDuringCountdown.rawValue, "right after the departure")
        let last = openedAfterAClosedCountdown()
        XCTAssertEqual(entries(last.store, Self.unfinished).count, 6, "counted again")
        XCTAssertEqual(entries(last.store, Self.unfinished).first?.cancelCount, 2)
    }

    /// Cancelled countdowns and those that did not complete are counted apart (a guard).
    func testACancelAndAnUnfinishedCountdownAreCountedApart() {
        let phone = countingDown()
        for number in 1...6 {
            if number > 1 { begin(phone, reArm: false) }
            phone.engine.cancelArming()
        }
        phone.store.drainIOForTesting()
        XCTAssertEqual(entries(phone.store, "armingCancelled").count, 5, "a control")
        let next = openedAfterAClosedCountdown()
        XCTAssertEqual(entries(next.store, Self.unfinished).count, 1)
        XCTAssertEqual(entries(next.store, Self.unfinished).first?.cancelCount, nil)
        XCTAssertEqual(entries(next.store, "armingCancelled").first?.cancelCount, 2, "as it was")
    }

    // MARK: - 8. Off the screen nothing is noted

    /// Storage, volume and battery run low while the armed phone is off the screen: an entry would say that it was monitored until then. Each has its one entry
    /// at the return. Red: they were written off the screen.
    func testStorageVolumeAndBatteryAreNotedAtTheReturn() {
        let phone = Item290ArmedRig.phone { $0.responseMode = .siren }
        phone.engine.freeStorageForTesting = { 50_000_000_000 }
        Item290ArmedRig.arm(phone)
        let kinds = [Event.storageLowKind, Event.volumeLowKind, Event.batteryLow20Kind]
        XCTAssertEqual(kinds.map { entries(phone.store, $0).count }, [0, 0, 0], "a control")
        phone.engine.handleEnteredBackground()
        phone.engine.freeStorageForTesting = { 500_000_000 }
        phone.engine.outputVolumeForTesting = { 0.2 }
        phone.engine.batteryForTesting = { (level: 0.15, state: .unplugged) }
        phone.engine.runArmedCheck()
        phone.engine.handleBatteryLevelChange()
        XCTAssertEqual(kinds.map { entries(phone.store, $0).count }, [0, 0, 0], "off the screen")
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(kinds.map { entries(phone.store, $0).count }, [1, 1, 1], "at the return")
        phone.engine.runArmedCheck()
        phone.engine.handleBatteryLevelChange()
        XCTAssertEqual(kinds.map { entries(phone.store, $0).count }, [1, 1, 1], "once each")
        phone.engine.disarm()
    }

    // MARK: - 9. The charger, as the countdown begins

    /// Plugged in on the arming screen, with no notice from iOS, as after a time off the screen: Vision is to watch as the countdown begins. That is what its entry hangs
    /// on, where it doesn't after all (`TripwireOutages`; its own tests are number 9's). Red: Malinois still had the charger as it was at the ARM tap.
    func testTheChargerIsReadAsTheCountdownBegins() {
        for pluggedIn in [false, true] {
            let phone = Item290ArmedRig.phone {
                $0.enabledSensors = [.touch, .motion, .camera, .vision]
                $0.cameraReadiness = .auto
                $0.gracePeriodSeconds = 60
            }
            phone.engine.chargingForTesting = false
            phone.engine.beginArming()
            phone.engine.chargingForTesting = pluggedIn
            phone.engine.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(phone.engine.sessionPhase, .countdown, "a control")
            XCTAssertEqual(phone.engine.visionToWatchAtTheCountdown, pluggedIn, "Vision is to watch, plugged in: \(pluggedIn)")
            phone.engine.disarm()
        }
    }

    // MARK: - M6. A departure's mark, only with its record

    /// Malinois leaves the screen on a full iPhone, so that its record can't be saved, and is closed: the next start says that monitoring stopped. Red: the mark
    /// said that this departure had its record, and the start said nothing.
    func testADepartureWhoseRecordWasNotSavedIsNotMarked() throws {
        for live in [false, true] {
            let switches = EventStore.SwitchesForTesting()
            let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches)) { $0.gracePeriodSeconds = live ? 0 : 60 }
            if live { Item290ArmedRig.arm(phone) } else { begin(phone, reArm: false) }
            phone.engine.handleEnteredBackground()
            XCTAssertNotNil(Item290Mark.saved()[.leftScreen], "with room it is marked - a control: live \(live)")
            phone.engine.handleScenePhase(true)
            XCTAssertNil(Item290Mark.saved()[.leftScreen], "a control: live \(live)")
            try Item290ArmedRig.fillTheDisk(switches, in: try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder"))
            phone.engine.handleEnteredBackground()
            XCTAssertNil(Item290Mark.saved()[.leftScreen], "live \(live)")
            phone.store.drainIOForTesting()
            guard live else { phone.engine.handleScenePhase(true); phone.engine.disarm(); continue }
            let stops = EventStore().events.filter { $0.interruptionCause == InterruptionCause.terminated.rawValue }.count
            let next = TestIsolation.holdingTheStart(Item290ArmedRig.phone(store: EventStore()))
            XCTAssertEqual(next.store.events.filter { $0.interruptionCause == InterruptionCause.terminated.rawValue }.count, stops + 1,
                           "the next start says that it stopped")
        }
    }
}
