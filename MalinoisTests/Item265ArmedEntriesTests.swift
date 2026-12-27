//
//  Item265ArmedEntriesTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6, part 8 (docs/design/arming-share-settings.md, section 8; ADR 0115): three silent status
//  entries while an armed session's sensors run, best effort, each once per armed session: the media volume iOS reports
//  below half in a session where a siren can sound (W19), the first new audio output iOS reports (W20, named as iOS
//  names it, new by its port's identifier), and the battery at or below 20% and 10% while unplugged (W21, W22). Never
//  before the sensors run, while disarmed or in Test sensors; never a siren, an alert or a watch message; each kind in
//  the other devices' decoder. Written before the change, red at that commit.
//

import AVFoundation
import CloudKit
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item265ArmedEntriesTests: XCTestCase {
    static let volumeWords = "Media volume below half while armed: the siren may be hard to hear"
    static let battery20Words = "Battery at or below 20% while armed"
    static let battery10Words = "Battery at or below 10% while armed: the iPhone may shut down soon"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265ArmedEntries")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private typealias Rig = Item265ArmingRig

    /// A phone in Siren mode, the volume and the battery as the test gives them.
    private func phone(volume: Float = 1, battery: (Float, UIDevice.BatteryState) = (0.8, .unplugged),
                       _ configure: (AppSettings) -> Void = { _ in }) -> Item265ArmingPhone {
        let phone = Rig.phone {
            $0.responseMode = .siren
            $0.enabledSensors = [.touch, .motion]
            configure($0)
        }
        phone.engine.outputVolumeForTesting = { volume }
        phone.engine.batteryForTesting = { battery }
        return phone
    }

    private func entries(_ phone: Item265ArmingPhone, _ kind: String) -> [Event] {
        phone.store.events.filter { $0.stateChange == kind }
    }

    private func outputEntries(_ phone: Item265ArmingPhone) -> [Event] {
        phone.store.events.filter { $0.stateChange.flatMap(Event.outputConnectedName(kind:)) != nil }
    }

    private func port(_ uid: String, _ name: String, _ type: AVAudioSession.Port = .headphones) -> AudioOutputPort {
        AudioOutputPort(type: type.rawValue, uid: uid, name: name)
    }

    private static let speaker = AudioOutputPort(type: AVAudioSession.Port.builtInSpeaker.rawValue, uid: "Speaker",
                                                 name: "Speaker")

    // MARK: - (a) The volume

    /// Below half at the five-minute check while offline: read before the check's test for a network. Red: none. So is the time
    /// monitoring last ran: without it, the record of a restart in a night with no network says that monitoring stopped hours
    /// before it did (BACKLOG 290, the audit's 230).
    func testTheVolumeAtTheFiveMinuteCheckWhileOffline() {
        let phone = phone(volume: 0.3)
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.simulateConnectivityForTesting(online: false)
        func lastRan() -> Any? { UserDefaults.standard.object(forKey: MonitoringEngine.armedLastRanKey) }
        XCTAssertNil(lastRan(), "no check has run yet - a control")
        phone.engine.runArmedCheck()
        XCTAssertNotNil(lastRan(), "the check saves when monitoring last ran")
        XCTAssertEqual(entries(phone, Event.volumeLowKind).count, 1, "W19 at the check")
        XCTAssertEqual(entries(phone, Event.volumeLowKind).first?.sensorSummary, Self.volumeWords)
    }

    /// At a return with no alarm and no five-minute tick. Red: none.
    func testTheVolumeAtAReturn() {
        let phone = phone(volume: 0.3)
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone, Event.volumeLowKind).count, 1, "W19 at the return")
    }

    /// As an ordinary alarm and as an escalated one is about to sound; once per armed session. Red: none.
    func testTheVolumeAsAnAlarmSoundsOncePerArmedSession() {
        let ordinary = phone(volume: 0.3)
        Rig.arm(ordinary)
        ordinary.engine.handleTrip(.motion)
        XCTAssertTrue(Rig.pump(until: { !self.entries(ordinary, Event.volumeLowKind).isEmpty }, timeout: 3),
                      "W19 as the ordinary alarm sounds")
        ordinary.engine.runArmedCheck()
        XCTAssertEqual(entries(ordinary, Event.volumeLowKind).count, 1, "once per armed session")
        ordinary.engine.disarm()
        let escalated = phone(volume: 0.3) { $0.responseMode = .alert; $0.jammingResponse = true }
        Rig.arm(escalated)
        // The two phones' logs share this test's folder: the escalated phone's own armed session's entries (the end
        // look's astra-17).
        let own = { self.entries(escalated, Event.volumeLowKind).filter { $0.armedSession == escalated.engine.armedSessionName } }
        XCTAssertTrue(own().isEmpty, "none before the escalation")
        escalated.engine.escalate(.blackout)   // the one escalation that sounds the siren outside Siren mode
        XCTAssertTrue(Rig.pump(until: { own().count == 1 }, timeout: 3), "W19 as the escalated alarm sounds")
        escalated.engine.disarm()
    }

    /// None from the arming screens, Test sensors or while disarmed; none in Stealth with the alarm off (controls).
    func testNoVolumeEntryBeforeTheSensorsRunOrWhereNoSirenCanSound() {
        let phone = phone(volume: 0.3)
        phone.engine.beginArming()
        phone.engine.runArmedCheck()
        phone.engine.cancelArming()
        phone.engine.startDryRun()
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        phone.engine.stopDryRun()
        phone.engine.runArmedCheck()
        XCTAssertTrue(entries(phone, Event.volumeLowKind).isEmpty, "none before the sensors run, in Test sensors or disarmed")
        let stealth = self.phone(volume: 0.3) { $0.responseMode = .stealth; $0.jammingResponse = false }
        Rig.arm(stealth)
        stealth.engine.runArmedCheck()
        XCTAssertTrue(entries(stealth, Event.volumeLowKind).isEmpty, "no siren can sound: none")
        stealth.engine.disarm()
    }

    /// Under the Calibrated card the sensors run: written there (-38). Red: none.
    func testTheVolumeUnderTheCalibratedCard() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationReview = 30
        let phone = Rig.phone(timing: timing) { $0.responseMode = .siren; $0.enabledSensors = [.touch, .motion] }
        phone.engine.outputVolumeForTesting = { 0.3 }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(Rig.pump(until: { phone.engine.sessionPhase == .card }, timeout: 5), "the card")
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(entries(phone, Event.volumeLowKind).count, 1, "written under the card")
        phone.engine.disarm()
    }

    // MARK: - (b) An output

    /// Two differently named outputs connect: one entry, naming the first. Red: none.
    func testTheFirstNewOutputOnly() {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let session = phone.engine.armedSessionName
        phone.engine.noteOutputRouteChange(reason: .newDeviceAvailable, previous: [Self.speaker],
                                           current: [port("A", "Owner's AirPods Pro")], noticeSession: session)
        phone.engine.noteOutputRouteChange(reason: .newDeviceAvailable, previous: [port("A", "Owner's AirPods Pro")],
                                           current: [port("B", "Car audio", .carAudio)], noticeSession: session)
        XCTAssertEqual(outputEntries(phone).count, 1, "one entry per armed session")
        XCTAssertEqual(outputEntries(phone).first?.sensorSummary, "Audio output connected while armed: Owner's AirPods Pro")
    }

    /// A change of category with the speaker unchanged, or of input alone, is no new output (-51). A guard: red if the
    /// route were read as new.
    func testACategoryChangeWithTheSameOutputsIsNone() {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let session = phone.engine.armedSessionName
        phone.engine.noteOutputRouteChange(reason: .categoryChange, previous: [Self.speaker], current: [Self.speaker],
                                           noticeSession: session)
        phone.engine.noteOutputRouteChange(reason: .newDeviceAvailable, previous: [Self.speaker], current: [Self.speaker],
                                           noticeSession: session)
        XCTAssertTrue(outputEntries(phone).isEmpty)
        phone.engine.noteOutputRouteChange(reason: .newDeviceAvailable, previous: [Self.speaker],
                                           current: [port("W", "")], noticeSession: session)
        XCTAssertEqual(outputEntries(phone).first?.sensorSummary,
                       "Audio output connected while armed: headphones or another device", "an empty name. Red: none")
    }

    /// Output A present at the arm, the allowance unused, replaced by B with the same name and type and another UID: an
    /// entry at that change; none for an unchanged UID (-51, -74). Red: none.
    func testAnOutputReplacedByOneOfTheSameNameIsNew() {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let session = phone.engine.armedSessionName
        let first = port("A", "AirPods")
        phone.engine.noteOutputRouteChange(reason: .newDeviceAvailable, previous: [first], current: [first],
                                           noticeSession: session)
        XCTAssertTrue(outputEntries(phone).isEmpty, "an unchanged UID: none")
        phone.engine.noteOutputRouteChange(reason: .newDeviceAvailable, previous: [first], current: [port("B", "AirPods")],
                                           noticeSession: session)
        XCTAssertEqual(outputEntries(phone).count, 1, "another UID of the same name and type: an entry")
    }

    /// A notice delivered after a disarm, and one of an earlier armed session delivered after the next arm: none.
    func testANoticeOfAnEarlierArmedSessionIsDropped() {
        let phone = phone()
        Rig.arm(phone)
        let first = phone.engine.armedSessionName
        phone.engine.disarm()
        phone.engine.noteOutputRouteChange(reason: .newDeviceAvailable, previous: [Self.speaker],
                                           current: [port("A", "AirPods")], noticeSession: first)
        XCTAssertTrue(outputEntries(phone).isEmpty, "after a disarm: none")
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.noteOutputRouteChange(reason: .newDeviceAvailable, previous: [Self.speaker],
                                           current: [port("A", "AirPods")], noticeSession: first)
        XCTAssertTrue(outputEntries(phone).isEmpty, "the earlier armed session's notice: none")
        phone.engine.noteOutputRouteChange(reason: .newDeviceAvailable, previous: [Self.speaker],
                                           current: [port("A", "AirPods")], noticeSession: phone.engine.armedSessionName)
        XCTAssertEqual(outputEntries(phone).count, 1, "this armed session's: one. Red: none")
    }

    // MARK: - (c) The battery

    /// An unknown level or state, and charging: none (controls).
    func testNoBatteryEntryFromAnUnknownLevelOrWhileCharging() {
        for battery: (Float, UIDevice.BatteryState) in [(-1, .unplugged), (0.05, .unknown), (0.05, .charging), (0.05, .full)] {
            let phone = phone(battery: battery)
            Rig.arm(phone)
            phone.engine.handleBatteryLevelChange()
            XCTAssertTrue(entries(phone, Event.batteryLow10Kind).isEmpty && entries(phone, Event.batteryLow20Kind).isEmpty,
                          "\(battery): none")
            phone.engine.disarm()
        }
    }

    /// Each threshold includes its edge: exactly 10% earns the 10% entry and exactly 20% the 20% entry; 21%, and 20% with
    /// the 20% entry written, none (controls); an arm unplugged at exactly 10% writes the 10% entry alone (a guard; the
    /// end look's astra-16 and Gemini 4 Neon's mutation 1: either comparison made strict).
    func testEachThresholdIncludesItsEdge() {
        XCTAssertEqual(MonitoringEngine.batteryEntryKind(level: 0.10, state: .unplugged, logged: []), Event.batteryLow10Kind)
        XCTAssertEqual(MonitoringEngine.batteryEntryKind(level: 0.20, state: .unplugged, logged: []), Event.batteryLow20Kind)
        XCTAssertNil(MonitoringEngine.batteryEntryKind(level: 0.21, state: .unplugged, logged: []), "21%")
        XCTAssertNil(MonitoringEngine.batteryEntryKind(level: 0.20, state: .unplugged, logged: [Event.batteryLow20Kind]),
                     "20%, its entry written")
        let phone = phone(battery: (0.10, .unplugged))
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let session = phone.engine.armedSessionName
        XCTAssertEqual(entries(phone, Event.batteryLow10Kind).filter { $0.armedSession == session }.count, 1, "the 10% entry")
        XCTAssertTrue(entries(phone, Event.batteryLow20Kind).filter { $0.armedSession == session }.isEmpty, "no 20% entry")
    }

    /// 8% at go-live writes the 10% entry only, and no 20% entry when it rises past 10%. Red: none.
    func testEightPercentAtGoLiveWritesTheTenPercentEntryOnly() {
        let phone = phone(battery: (0.08, .unplugged))
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        XCTAssertEqual(entries(phone, Event.batteryLow10Kind).count, 1, "the 10% entry at go-live")
        XCTAssertEqual(entries(phone, Event.batteryLow10Kind).first?.sensorSummary, Self.battery10Words)
        phone.engine.batteryForTesting = { (0.15, .unplugged) }
        phone.engine.handleBatteryLevelChange()
        XCTAssertTrue(entries(phone, Event.batteryLow20Kind).isEmpty, "no 20% entry after the 10% one")
    }

    /// 25%, 19%, 9%: two entries; an unplugging at 19% is read too. Red: none.
    func testTheTwoThresholdsAsTheLevelFalls() {
        let phone = phone(battery: (0.25, .unplugged))
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        XCTAssertTrue(entries(phone, Event.batteryLow20Kind).isEmpty, "25%: none")
        phone.engine.batteryForTesting = { (0.19, .unplugged) }
        phone.engine.handleBatteryLevelChange()
        XCTAssertEqual(entries(phone, Event.batteryLow20Kind).count, 1, "19%: the 20% entry")
        XCTAssertEqual(entries(phone, Event.batteryLow20Kind).first?.sensorSummary, Self.battery20Words)
        phone.engine.batteryForTesting = { (0.09, .unplugged) }
        phone.engine.handleBatteryLevelChange()
        XCTAssertEqual(entries(phone, Event.batteryLow10Kind).count, 1, "9%: the 10% entry")
        phone.engine.handleBatteryLevelChange()
        XCTAssertEqual(entries(phone, Event.batteryLow10Kind).count + entries(phone, Event.batteryLow20Kind).count, 2,
                       "two entries")
        let unplugged = self.phone(battery: (0.19, .charging))
        unplugged.engine.chargingForTesting = true
        Rig.arm(unplugged)
        unplugged.engine.batteryForTesting = { (0.19, .unplugged) }
        unplugged.engine.chargingForTesting = false
        unplugged.engine.handleBatteryStateChange(charging: false)
        // The two phones' logs share this test's folder: the second phone's own armed session's entries.
        XCTAssertEqual(entries(unplugged, Event.batteryLow20Kind).filter { $0.armedSession == unplugged.engine.armedSessionName }
                        .count, 1, "read at the unplugging")
        unplugged.engine.disarm()
    }

    /// With the Power tripwire off, a second arm reads the battery afresh (-58; red, as none is written), and asks iOS for its
    /// reports again, which the disarm ended: unasked, no 20% or 10% entry comes, and Auto takes a phone on its charger for one on
    /// battery, with Vision's camera off (BACKLOG 290, the audit's 40). The request is heard, not read back: the Simulator reports
    /// it off whatever is set.
    func testASecondArmReadsTheBatteryAfresh() throws {
        let reports = try ChargerReports()
        defer { reports.stop() }
        let phone = phone(battery: (0.08, .unplugged)) { $0.enabledSensors = [.touch, .motion] }
        Rig.arm(phone)
        phone.engine.disarm()
        XCTAssertEqual(reports.asked.last, false, "the disarm ends the reports - a control: \(reports.asked)")
        Rig.arm(phone)
        XCTAssertEqual(reports.asked.last, true, "asked for again: \(reports.asked)")
        XCTAssertEqual(entries(phone, Event.batteryLow10Kind).count, 2, "the second armed session's own entry")
        phone.engine.disarm()
    }

    // MARK: - iOS's own notices

    /// iOS says that headphones, a speaker or a car was connected, and that the battery fell: each armed session hears both by itself,
    /// the second since Malinois was opened like the first, and a disarmed phone neither. The other tests here call what a notice
    /// leads to, so none saw a Malinois that no longer listened, whose log then never mentions either (BACKLOG 290, the audit's 30,
    /// 41 and 42).
    func testEachArmedSessionHearsIOSsOwnNotices() throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playback)
        defer { try? audio.setActive(false, options: .notifyOthersOnDeactivation) }
        let phone = phone()
        defer { phone.engine.disarm() }
        for number in 1...2 {
            phone.engine.batteryForTesting = { (0.25, .unplugged) }
            Rig.arm(phone)
            try audio.setActive(true)   // the disarm lets go of it
            let own = try XCTUnwrap(audio.currentRoute.outputs.first, "the Simulator's own output - a control")
            let session = phone.engine.armedSessionName
            func written() -> [String] { phone.store.events.filter { $0.armedSession == session }.compactMap(\.stateChange) }
            let output = Event.outputConnectedKind(name: own.portName)
            XCTAssertFalse(written().contains(output) || written().contains(Event.batteryLow20Kind), "neither yet - a control")
            IOSNotice.newAudioOutput()
            IOSNotice.batteryLevel(0.19, phone.engine)
            XCTAssertTrue(Rig.pump(until: { written().contains(output) }, timeout: 2), "armed session \(number), an output: \(written())")
            XCTAssertTrue(Rig.pump(until: { written().contains(Event.batteryLow20Kind) }, timeout: 2),
                          "armed session \(number), the battery: \(written())")
            phone.engine.disarm()
            let before = phone.store.events.count
            IOSNotice.newAudioOutput()
            IOSNotice.batteryLevel(0.09, phone.engine)
            Rig.pump(until: { false }, timeout: 0.3)
            XCTAssertEqual(phone.store.events.count, before, "disarmed: neither - a control")
        }
    }

    // MARK: - What the other devices and the watch get

    /// Each new kind reaches the other devices through the real decoder; a malformed output name is dropped; none is a
    /// kind written only while disarmed, so each is in its armed session's ZIP window; none alerts a watch. Red: dropped.
    func testTheOtherDevicesReadTheNewKinds() throws {
        let kinds = [Event.volumeLowKind, Event.batteryLow20Kind, Event.batteryLow10Kind,
                     Event.outputConnectedKind(name: "Owner's AirPods Pro"), Event.outputConnectedKind(name: "")]
        for kind in kinds {
            let copy = try XCTUnwrap(CloudExfiltrator.stateEvent(from: CKRecordMaker.state(kind: kind)), kind)
            XCTAssertEqual(copy.stateChange, kind)
            XCTAssertFalse(Event.isWrittenOnlyWhileDisarmed(kind), "\(kind): in its armed session's ZIP window")
            XCTAssertEqual(WatchAlertRelay.alerts(for: [copy], alertsOn: true, proActive: true), [], "\(kind): no watch")
        }
        XCTAssertNil(CloudExfiltrator.stateEvent(from: CKRecordMaker.state(kind: "outputConnected." + String(repeating: "x", count: 80))),
                     "a name longer than the rule allows: dropped")
        XCTAssertNil(CloudExfiltrator.stateEvent(from: CKRecordMaker.state(kind: "outputConnected. padded ")),
                     "a name the rule would trim: dropped")
    }
}
