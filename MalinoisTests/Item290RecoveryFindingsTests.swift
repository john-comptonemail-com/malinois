//
//  Item290RecoveryFindingsTests.swift
//  MalinoisTests
//
//  BACKLOG 290, stage 5: findings of 1.17's reviews that lie in what an armed session saves for the next start, by their numbers
//  there. Each is red at its commit. full-190, a stop just after the return to the screen, is in Item290ArmedStopsTests, in the
//  list of what each write leaves.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290RecoveryFindingsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Findings")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - full-203 and full-166: off the screen nothing is monitored, and nothing says that it is

    /// A message from another device wakes Malinois for a moment while the armed phone lies locked, and the five-minute check comes due.
    /// Were Malinois then closed, the next start would say that monitoring last ran at that moment. Red: the check noted it.
    func testOffTheScreenTheCheckDoesNotNoteThatMonitoringRan() {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        phone.engine.runArmedCheck()
        XCTAssertNotNil(Item290Mark.saved()[.lastRan], "on the screen it does - a control")
        let anHourAgo = NSNumber(value: Date().timeIntervalSince1970 - 3_600)
        UserDefaults.standard.set(anHourAgo, forKey: Item290Mark.lastRan.rawValue)
        phone.engine.handleEnteredBackground()
        phone.engine.runArmedCheck()
        XCTAssertEqual(Item290Mark.saved()[.lastRan], anHourAgo, "off the screen: as it was")
        phone.engine.handleScenePhase(true)
        phone.engine.runArmedCheck()
        XCTAssertNotEqual(Item290Mark.saved()[.lastRan], anHourAgo, "back on the screen it does again")
        phone.engine.disarm()
    }

    /// The numbers of the heartbeats sent.
    @MainActor private final class Beats { var numbers: [Int] = [] }

    /// Nor does a heartbeat go out then: the owner's other devices would show the phone as heard from, though nothing is monitored. Red:
    /// one went out with each check. The numbers go on where they were, as after a time in which iOS had suspended Malinois.
    func testOffTheScreenNoHeartbeatGoesOut() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.heartbeatInterval = 0.1
        let phone = Item290ArmedRig.phone(timing: timing)
        let beats = Beats()
        phone.engine.beatSendForTesting = { beat in
            beats.numbers.append(beat.sequence)
            return true
        }
        Item290ArmedRig.arm(phone)
        XCTAssertTrue(Item290ArmedRig.pump(until: { beats.numbers.count >= 3 }, timeout: 3), "on the screen they go out - a control")
        phone.engine.handleEnteredBackground()
        Item290ArmedRig.pump(until: { false }, timeout: 0.15)   // one may have been on its way
        let sent = beats.numbers.count
        Item290ArmedRig.pump(until: { false }, timeout: 0.5)
        XCTAssertEqual(beats.numbers.count, sent, "none off the screen")
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(Item290ArmedRig.pump(until: { beats.numbers.count >= sent + 2 }, timeout: 3), "back on the screen they go out again")
        XCTAssertEqual(beats.numbers, Array(1...beats.numbers.count), "none is missing among them")
        phone.engine.disarm()
    }

    // MARK: - full-221: the guard against endless re-arming, with a long arming delay

    /// Malinois is closed or crashes as soon as it has re-armed, again and again. A re-arm that comes less than 90 seconds after the last
    /// one had armed the phone is declined, however long the arming delay before that. Red: with a delay of two minutes each try came more
    /// than 90 seconds after the one before, so none was ever declined.
    func testTheArmingDelayDoesNotCountTowardsTheNinetySeconds() throws {
        for (delay, ago, isDeclined) in [(120, 200.0, true), (120, 215.0, false), (15, 100.0, true), (15, 110.0, false)] {
            let owed = Item290Stop(after: "a stop", marks: [.reArmOwed: NSNumber(value: true),
                                                           .lastReArm: NSNumber(value: Date().timeIntervalSince1970 - ago)],
                                   journal: nil, log: nil)
            let (phone, _) = try Item290ArmedRig.launch(after: owed, held: false, grace: delay)
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .arming || phone.engine.reArmSkipped }, timeout: 3), "tried - a control")
            XCTAssertEqual(phone.engine.reArmSkipped, isDeclined, "a delay of \(delay) s, the last try \(ago) s ago")
            phone.engine.disarm()
        }
    }

    // MARK: - full-196: a settings change whose entry can't be saved

    /// Somebody with the PIN switches Motion off, on a full disk, and Malinois is closed. The next time the settings are compared, the
    /// change is recorded after all. Red: it counted as recorded with the entry that was never saved. Once its entry is on disk it counts, and
    /// no second one is written.
    func testASettingsChangeCountsAsRecordedOnceItsEntryIsOnDisk() throws {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches))
        phone.engine.recordProtectionChanges()   // the settings as they are
        phone.store.drainIOForTesting()
        func recorded(_ store: EventStore) -> Int { store.events.filter { $0.stateChange == "settingOff.motion" }.count }
        XCTAssertEqual(recorded(phone.store), 0, "nothing changed - a control")
        try Item290ArmedRig.fillTheDisk(switches, in: try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder"))
        phone.settings.enabledSensors.remove(.motion)
        phone.engine.recordProtectionChanges()
        phone.engine.recordProtectionChanges()   // Settings closes, then an arm
        XCTAssertEqual(recorded(phone.store), 1, "in memory, once")
        phone.store.drainIOForTesting()

        let next = Item290ArmedRig.phone(settings: phone.settings)   // closed, and opened again: the disk has room
        XCTAssertEqual(recorded(next.store), 0, "the entry was never saved - a control")
        next.engine.recordProtectionChanges()
        XCTAssertEqual(recorded(next.store), 1, "recorded after all")
        next.store.drainIOForTesting()
        let third = Item290ArmedRig.phone(settings: phone.settings)
        third.engine.recordProtectionChanges()
        XCTAssertEqual(recorded(third.store), 1, "and not again")
    }

    /// The log could not be saved for a while and then can: the change counts from then on, in the same run. Red: it counted at once.
    func testASettingsChangeCountsOnceTheLogCanBeSavedAgain() throws {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches))
        phone.engine.recordProtectionChanges()
        phone.store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder"))
        phone.settings.enabledSensors.remove(.motion)
        phone.engine.recordProtectionChanges()
        phone.store.drainIOForTesting()
        XCTAssertEqual(MonitoringEngine.recordedProtection()?.tripwires.contains(.motion), true, "it waits for its entry")
        Item290ArmedRig.makeRoomForTheLog(switches)
        phone.engine.logStateChange("pinChanged")   // the next save takes both
        phone.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { MonitoringEngine.recordedProtection()?.tripwires.contains(.motion) == false }, timeout: 3))
    }

    /// While Motion's change waits for its entry, the Face ID unlock goes off too, which has an entry of its own at once. Both then wait together, and count
    /// once the log can be saved: each has one entry, and the unlock is not put back to on. Written after the change, where the armed session's branch
    /// meets joined's (coverage): with the unlock's change apart, the wait never ended.
    func testAnUnlockThatGoesOffWhileAnotherChangeWaitsIsRecordedWithIt() throws {
        let switches = EventStore.SwitchesForTesting()
        let phone = Item290ArmedRig.phone(store: EventStore(switchesForTesting: switches)) { $0.biometricUnlock = true }
        phone.engine.recordProtectionChanges()
        phone.store.drainIOForTesting()
        XCTAssertEqual(MonitoringEngine.recordedProtection()?.biometricUnlock, true, "a control")
        try Item290ArmedRig.fillTheDisk(switches, in: try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder"))
        phone.settings.enabledSensors.remove(.motion)
        phone.engine.recordProtectionChanges()
        phone.settings.biometricUnlock = false
        phone.engine.noteUnlockTurnedOff(.unbound)
        phone.store.drainIOForTesting()
        XCTAssertEqual(MonitoringEngine.recordedProtection()?.tripwires.contains(.motion), true, "Motion's change waits for its entry")
        Item290ArmedRig.makeRoomForTheLog(switches)
        phone.engine.logStateChange("pinChanged")   // the next save takes them all
        phone.store.drainIOForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { MonitoringEngine.recordedProtection()?.tripwires.contains(.motion) == false }, timeout: 3), "it counts")
        XCTAssertEqual(MonitoringEngine.recordedProtection()?.biometricUnlock, false, "and the unlock is off in it")
        phone.engine.recordProtectionChanges()
        for kind in ["settingOff.motion", "settingOff.biometricUnlock"] {
            XCTAssertEqual(phone.store.events.filter { $0.stateChange == kind }.count, 1, kind)
        }
    }

    // MARK: - full-197: a sensitivity that was never saved

    /// Malinois was installed before it had the Vision tripwire, so no sensitivity was ever saved for it, and it runs on Medium. The first time
    /// somebody sets it to Low is an entry as any other. Red: with nothing saved there was nothing to compare, and no entry.
    func testTheFirstChangeOfASensitivityThatWasNeverSavedIsRecorded() {
        let phone = Item290ArmedRig.phone { $0.sensitivities[.vision] = nil }
        phone.engine.recordProtectionChanges()   // the settings as they are
        XCTAssertEqual(phone.settings.sensitivity(for: .vision), .medium, "what it runs on - a control")
        func entries() -> [String] { phone.store.events.compactMap(\.stateChange).filter { $0.hasPrefix("settingSet.sensitivity.") } }
        phone.settings.sensitivities[.vision] = .medium   // chosen, and the same
        phone.engine.recordProtectionChanges()
        XCTAssertEqual(entries(), [], "no change")
        phone.settings.sensitivities[.vision] = nil
        phone.engine.recordProtectionChanges()
        phone.settings.sensitivities[.vision] = .low
        phone.engine.recordProtectionChanges()
        XCTAssertEqual(entries(), ["settingSet.sensitivity.vision.low"])
    }

    /// Settings recorded before 1.8.2 have no sensitivities at all: what they were is not known, and none is taken for a change (a guard).
    func testSensitivitiesThatWereNeverRecordedAreNoChange() {
        func recorded(_ sensitivities: [SensorType: Sensitivity]?) -> ProtectionSettings {
            ProtectionSettings(tripwires: [.motion], requireGuidedAccess: true, otherDeviceAlerts: true, jammingResponse: true, sensitivities: sensitivities)
        }
        XCTAssertEqual(ProtectionSettings.changeKinds(from: recorded(nil), to: recorded([.motion: .low, .vision: .high])), [])
        XCTAssertEqual(ProtectionSettings.changeKinds(from: recorded([:]), to: recorded(nil)), [])
    }

    // MARK: - full-267: a re-arm still owed, and the owner's own arm

    /// A re-arm that could not start yet is still owed when the owner arms the phone and disarms it, with the PIN. Nobody expects the
    /// phone to arm itself after that. Red: it did, at the next return to the screen.
    func testADisarmWithThePINEndsAReArmStillOwed() {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 60 }
        phone.settings.gracePeriodSeconds = 0
        Item290ArmedRig.arm(phone)
        UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
        phone.settings.gracePeriodSeconds = 60
        phone.engine.disarm()
        XCTAssertNil(Item290Mark.saved()[.reArmOwed], "owed no more")
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.state, .disarmed, "and the phone stays disarmed")
    }

    /// The owner stops a re-arm with the PIN, arms the phone, and somebody closes Malinois once. The re-arm that is due then is the first of that
    /// armed session, not a loop's second: the guard against endless re-arming does not count from before the PIN. Red: it was declined.
    func testADisarmWithThePINEndsTheCountOfTries() {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 20, forKey: Item290Mark.lastReArm.rawValue)
        phone.engine.disarm()
        phone.settings.gracePeriodSeconds = 60
        UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)   // as a stop of the next armed session leaves it
        phone.engine.performRecoveryReArm()
        XCTAssertFalse(phone.engine.reArmSkipped)
        XCTAssertEqual(phone.engine.state, .arming, "re-arming")
        phone.engine.disarm()
    }

    /// That disarm cut off as soon as the armed mark had gone, then an arm by hand and one stop: its re-arm comes too. Red: the time of the last try was still
    /// there, and the re-arm was declined, "closed again too soon".
    func testADisarmThatWasCutOffEndsTheCountOfTriesToo() throws {
        let phone = Item290ArmedRig.phone(), folder = try XCTUnwrap(EventStore.rootOverrideForTesting)
        Item290ArmedRig.arm(phone)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 20, forKey: Item290Mark.lastReArm.rawValue)
        let writes = Item290Writes(of: phone.store, in: folder, file: phone.engine.saved.file)
        phone.engine.disarm()
        writes.finish()
        let cut = try XCTUnwrap(writes.stops.first { $0.marks[.armed] == nil }, "a control")
        let (again, own) = try Item290ArmedRig.launch(after: cut, grace: 0)
        Item290ArmedRig.arm(again)
        again.store.drainIOForTesting()
        let armed = Item290Stop.now(after: "armed by hand", in: own)
        again.engine.disarm()
        let (third, _) = try Item290ArmedRig.launch(after: armed, held: false)
        XCTAssertTrue(Item290ArmedRig.pump(until: { third.engine.state == .arming }, timeout: 3), "re-arming")
        XCTAssertFalse(third.engine.reArmSkipped)
        third.engine.disarm()
    }

    /// A start was stopped between "owed" and the end of an old departure's mark. The next one's automatic countdown is stopped in its turn: that departure doesn't stand
    /// for it. Red: no word of the second stop.
    func testAnOldDepartureStandsForNoStopOfTheNextCountdown() throws {
        let owed = Item290Stop(after: "a start cut off", marks: [.reArmOwed: NSNumber(value: true), .leftScreen: NSNumber(value: true)], journal: nil, log: nil)
        let (phone, folder) = try Item290ArmedRig.launch(after: owed)
        XCTAssertNotNil(Item290Mark.saved()[.leftScreen], "still there after the look - a control")
        let writes = Item290Writes(of: phone.store, in: folder)
        phone.engine.letTheStartsStepGoForTesting()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .arming }, timeout: 3), "the countdown - a control")
        writes.finish()
        phone.engine.disarm()
        let during = writes.stops.filter { $0.marks[.reArming] != nil }
        XCTAssertFalse(during.isEmpty, "a control")
        for stop in during {
            let found = try Item290ArmedRig.openedAgain(after: stop)
            XCTAssertEqual(found.written.map(\.armedSession), [Event.noArmedSession], stop.after)
            XCTAssertNotNil(found.marks[.reArmOwed], stop.after)
        }
    }

    /// A cancel needs no PIN, so it takes nothing away: anyone could end the re-arm with ARM and Cancel (a guard; the design's f4).
    func testACancelLeavesAReArmOwed() {
        for stage in [SessionPhase.guidedAccessCheck, .countdown, .calibrating] {
            let phone = Item290ArmedRig.phone(at: stage)
            UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
            UserDefaults.standard.set(2_000.0, forKey: Item290Mark.lastReArm.rawValue)
            phone.engine.cancelArming()
            XCTAssertEqual(phone.engine.state, .disarmed, "cancelled at \(stage) - a control")
            XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "cancelled at \(stage): still owed")
            XCTAssertNotNil(Item290Mark.saved()[.lastReArm], "cancelled at \(stage): and the last try still counts")
            UserDefaults.standard.removeObject(forKey: Item290Mark.reArmOwed.rawValue)
        }
    }
}
