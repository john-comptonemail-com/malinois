//
//  Item290AssistiveEntriesTests.swift
//  MalinoisTests
//
//  BACKLOG 290: VoiceOver or AssistiveTouch switched on while the sensors run is one quiet entry each per armed session, and
//  so is each switched on between the ARM tap and then, written as the sensors begin to run. iOS answers for AssistiveTouch
//  only while Guided Access is on, so one that was on all along is not taken for one switched on when Guided Access comes
//  back. Written before the change, red at that commit.
//

import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290AssistiveEntriesTests: XCTestCase {
    static let voiceOver = "voiceOverOn"
    static let assistiveTouch = "assistiveTouchOn"
    static let voiceOverArming = "voiceOverOnWhileArming"
    static let assistiveTouchArming = "assistiveTouchOnWhileArming"
    static let words = [voiceOver: "VoiceOver was switched on while armed",
                        assistiveTouch: "AssistiveTouch was switched on while armed",
                        voiceOverArming: "VoiceOver was switched on while arming",
                        assistiveTouchArming: "AssistiveTouch was switched on while arming"]

    private typealias Rig = Item265ArmingRig
    private typealias Features = MonitoringEngine.AssistiveFeatures

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290AssistiveEntries")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A phone with the two as given, armed.
    private func armedPhone(_ features: Features = Features(), guidedAccess: Bool = true) -> Item265ArmingPhone {
        let phone = Rig.phone { $0.enabledSensors = [.touch, .motion] }
        phone.engine.assistiveFeaturesForTesting = features
        phone.engine.simulateGuidedAccessForTesting(on: guidedAccess)
        Rig.arm(phone)
        return phone
    }

    /// The two as given from now on, each that changed at its own notice alone (AssistiveTouch's only while Guided Access is on,
    /// as iOS posts it), and read; with neither changed, both notices.
    private func become(_ features: Features, _ phone: Item265ArmingPhone, file: StaticString = #filePath, line: UInt = #line) {
        let before = phone.engine.assistiveFeaturesForTesting ?? Features()
        phone.engine.assistiveFeaturesForTesting = features
        let same = before == features
        if same || before.voiceOver != features.voiceOver {
            NotificationCenter.default.post(name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        }
        if same || (before.assistiveTouch != features.assistiveTouch && phone.engine.guidedAccessEnabled) {
            NotificationCenter.default.post(name: UIAccessibility.assistiveTouchStatusDidChangeNotification, object: nil)
        }
        var read = features
        if !phone.engine.guidedAccessEnabled { read.assistiveTouch = false }
        if same { Rig.pump(until: { false }, timeout: 0.2) }
        XCTAssertTrue(Rig.pump(until: { phone.engine.assistiveFeatures == read }, timeout: 2), "read - a control", file: file, line: line)
    }

    /// A phone with the two as given, a second's calibration to change them in, on the first arming screen.
    private func armingPhone(_ features: Features = Features(), guidedAccess: Bool = true) -> Item265ArmingPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 1
        let phone = Rig.phone(timing: timing) { $0.enabledSensors = [.touch, .motion] }
        phone.engine.assistiveFeaturesForTesting = features
        phone.engine.simulateGuidedAccessForTesting(on: guidedAccess)
        phone.engine.beginArming()
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "the first arming screen - a control")
        return phone
    }

    /// Start countdown, `during` before the sensors run, and on to the armed screen.
    private func goOn(_ phone: Item265ArmingPhone, during: () -> Void = {}, file: StaticString = #filePath, line: UInt = #line) {
        phone.engine.confirmGuidedAccessAndStartGrace()
        during()
        XCTAssertFalse(phone.engine.sessionPhase.sensorsRunning, "before the sensors run - a control", file: file, line: line)
        XCTAssertEqual(entries(phone), [], "nothing yet", file: file, line: line)
        XCTAssertTrue(Rig.pump(until: { phone.engine.state == .armed }, timeout: 5), "armed - a control", file: file, line: line)
    }

    /// This armed session's entries of any of the kinds, oldest first.
    private func entries(_ phone: Item265ArmingPhone) -> [String] {
        phone.store.events.reversed()
            .filter { $0.armedSession == phone.engine.armedSessionName }
            .compactMap(\.stateChange).filter { Self.words[$0] != nil }
    }

    /// Each switched on while armed is an entry, once, however often. Red: none.
    func testEachSwitchedOnWhileArmedIsOneEntry() {
        let phone = armedPhone()
        defer { phone.engine.disarm() }
        become(Features(voiceOver: true), phone)
        XCTAssertEqual(entries(phone), [Self.voiceOver])
        become(Features(voiceOver: true, assistiveTouch: true), phone)
        XCTAssertEqual(entries(phone), [Self.voiceOver, Self.assistiveTouch])
        become(Features(), phone)
        become(Features(voiceOver: true, assistiveTouch: true), phone)
        XCTAssertEqual(entries(phone), [Self.voiceOver, Self.assistiveTouch], "once each")
        for event in phone.store.events {
            if let kind = event.stateChange, let words = Self.words[kind] { XCTAssertEqual(event.sensorSummary, words) }
        }
        XCTAssertEqual(phone.engine.state, .armed)
        XCTAssertFalse(phone.engine.alertActive, "quiet")
        XCTAssertEqual(phone.store.events.filter { !$0.isStateChange }.count, 0, "no trip, so no photo and no siren")
    }

    /// On at the arm, off and on again is switched on while armed, for each: once, however often. Red: AssistiveTouch leaves none.
    func testOnAtTheArmThenOffAndOnAgainIsOneEntryEach() {
        let phone = armedPhone(Features(voiceOver: true, assistiveTouch: true))
        defer { phone.engine.disarm() }
        for turn in ["the first time", "and once"] {
            become(Features(voiceOver: true), phone)
            become(Features(voiceOver: true, assistiveTouch: true), phone)
            XCTAssertEqual(entries(phone), [Self.assistiveTouch], turn)
        }
        become(Features(assistiveTouch: true), phone)
        become(Features(voiceOver: true, assistiveTouch: true), phone)
        XCTAssertEqual(entries(phone), [Self.assistiveTouch, Self.voiceOver])
    }

    /// One switched on while Guided Access was off for a moment is written as Guided Access is back, when iOS answers for it.
    /// Red: none.
    func testAssistiveTouchSwitchedOnWhileGuidedAccessWasOffIsWrittenAsItIsBack() {
        let phone = armedPhone()
        defer { phone.engine.disarm() }
        phone.engine.simulateGuidedAccessForTesting(on: false)
        become(Features(assistiveTouch: true), phone)
        XCTAssertEqual(entries(phone), [], "iOS has no answer yet - a control")
        phone.engine.simulateGuidedAccessForTesting(on: true)
        XCTAssertEqual(entries(phone), [Self.assistiveTouch])
    }

    /// On all along, neither is an entry, nor as Guided Access ends and is back, nor as it first starts while armed (a guard:
    /// green before the change).
    func testOnAllAlongIsNoEntry() {
        let both = Features(voiceOver: true, assistiveTouch: true)
        for guidedAccess in [true, false] {
            let phone = armedPhone(both, guidedAccess: guidedAccess)
            become(both, phone)
            phone.engine.simulateGuidedAccessForTesting(on: !guidedAccess)
            phone.engine.simulateGuidedAccessForTesting(on: true)
            become(both, phone)
            XCTAssertEqual(entries(phone), [], "Guided Access at the arm: \(guidedAccess)")
            phone.engine.disarm()
        }
    }

    /// On all along, with iOS answering "off" for a moment as Guided Access is back, or first starts: no entry (a guard: green
    /// before the change).
    func testALateAnswerAsGuidedAccessIsBackIsNoEntry() {
        let on = Features(assistiveTouch: true)
        for guidedAccess in [true, false] {
            let phone = armedPhone(on, guidedAccess: guidedAccess)
            phone.engine.simulateGuidedAccessForTesting(on: false)
            become(Features(), phone)
            phone.engine.simulateGuidedAccessForTesting(on: true)
            become(on, phone)
            XCTAssertEqual(entries(phone), [], "Guided Access at the arm: \(guidedAccess)")
            phone.engine.disarm()
        }
    }

    /// AssistiveTouch as an earlier armed session last knew it says nothing of this one: switched on while disarmed, then
    /// armed without Guided Access, which starts later (a guard: green before the change).
    func testAnEarlierArmedSessionsAnswerDoesNotCount() {
        let phone = armedPhone()
        phone.engine.disarm()
        phone.engine.simulateGuidedAccessForTesting(on: false)
        become(Features(assistiveTouch: true), phone)
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.simulateGuidedAccessForTesting(on: true)
        XCTAssertEqual(entries(phone), [])
    }

    /// Each switched on between the ARM tap and go-live is one entry, right after "Monitoring armed", also when it is off again
    /// by then; switched on again while armed it has that entry too. Red: none.
    func testEachSwitchedOnWhileArmingIsOneEntryAtGoLive() {
        let phone = armingPhone()
        defer { phone.engine.disarm() }
        for features in [Features(assistiveTouch: true), Features(), Features(voiceOver: true), Features(), Features(voiceOver: true), Features()] {
            become(features, phone)
        }
        goOn(phone)
        XCTAssertEqual(entries(phone), [Self.voiceOverArming, Self.assistiveTouchArming])
        let session = phone.store.events.reversed().filter { $0.armedSession == phone.engine.armedSessionName }.compactMap(\.stateChange)
        XCTAssertEqual(Array(session.prefix(3)), ["armed", Self.voiceOverArming, Self.assistiveTouchArming])
        become(Features(voiceOver: true), phone)
        become(Features(voiceOver: true, assistiveTouch: true), phone)
        XCTAssertEqual(entries(phone), [Self.voiceOverArming, Self.assistiveTouchArming, Self.voiceOver, Self.assistiveTouch])
        XCTAssertFalse(phone.engine.alertActive, "quiet")
        XCTAssertEqual(phone.store.events.filter { !$0.isStateChange }.count, 0, "no trip, so no photo and no siren")
    }

    /// On at the ARM tap, then off and on again before go-live, is switched on while arming. Red: none.
    func testOnAtTheArmTapThenOffAndOnAgainIsAnEntry() {
        let both = Features(voiceOver: true, assistiveTouch: true)
        let phone = armingPhone(both)
        defer { phone.engine.disarm() }
        become(Features(), phone)
        goOn(phone) { become(both, phone) }
        XCTAssertEqual(entries(phone), [Self.voiceOverArming, Self.assistiveTouchArming])
        become(both, phone)
        XCTAssertEqual(entries(phone), [Self.voiceOverArming, Self.assistiveTouchArming], "on since then, neither is one while armed")
    }

    /// Guided Access started on the first arming screen: iOS says at Start countdown that AssistiveTouch is off, so on after
    /// that is switched on while arming. Red: none.
    func testWithGuidedAccessStartedOnTheArmingScreenAssistiveTouchCountsFromStartCountdown() {
        let phone = armingPhone(guidedAccess: false)
        defer { phone.engine.disarm() }
        phone.engine.simulateGuidedAccessForTesting(on: true)
        goOn(phone) { become(Features(assistiveTouch: true), phone) }
        XCTAssertEqual(entries(phone), [Self.assistiveTouchArming])
    }

    /// On at the ARM tap and left on, neither is an entry, with Guided Access on then or started on the arming screen, iOS's first
    /// answer late or not (a guard: green before the change).
    func testOnAtTheArmTapAndLeftOnIsNoEntry() {
        let both = Features(voiceOver: true, assistiveTouch: true)
        for (guidedAccess, late) in [(true, false), (false, false), (false, true)] {
            let phone = armingPhone(both, guidedAccess: guidedAccess)
            if late { become(Features(voiceOver: true), phone) }
            phone.engine.simulateGuidedAccessForTesting(on: true)
            if late { become(both, phone) }
            goOn(phone)
            become(both, phone)
            XCTAssertEqual(entries(phone), [], "Guided Access at the ARM tap: \(guidedAccess), late: \(late)")
            phone.engine.disarm()
        }
    }

    /// A cancelled arm writes none, and the next counts afresh (a guard: green before the change).
    func testACancelledArmWritesNoneAndTheNextCountsAfresh() {
        let phone = armingPhone()
        become(Features(voiceOver: true, assistiveTouch: true), phone)
        phone.engine.cancelArming()
        phone.engine.beginArming()
        defer { phone.engine.disarm() }
        goOn(phone)
        XCTAssertFalse(phone.store.events.contains { $0.stateChange.map { Self.words[$0] != nil } ?? false })
    }

    /// AssistiveTouch's notice as Guided Access ends, before the engine hears of that end, is no switch-off: iOS says "off" then
    /// whatever it is (a guard: green before the change that reads its notice).
    func testItsNoticeAsGuidedAccessEndsIsNoSwitchOff() {
        let on = Features(assistiveTouch: true)
        let phone = armedPhone(on)
        defer { phone.engine.disarm() }
        phone.engine.setGuidedAccessAnswerForTesting(on: false)
        become(Features(), phone)
        phone.engine.simulateGuidedAccessForTesting(on: false)
        phone.engine.assistiveFeaturesForTesting = on
        phone.engine.simulateGuidedAccessForTesting(on: true)
        XCTAssertEqual(entries(phone), [])
    }

    /// Switched off while armed is no entry, nor switched on while disarmed, nor in a countdown that is cancelled (a guard: green
    /// before the change).
    func testSwitchedOffOrWhileDisarmedIsNoEntry() {
        let both = Features(voiceOver: true, assistiveTouch: true)
        let phone = armedPhone(both)
        become(Features(), phone)
        XCTAssertEqual(entries(phone), [], "off")
        phone.engine.disarm()
        phone.settings.gracePeriodSeconds = 60
        become(both, phone)
        become(Features(), phone)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        become(both, phone)
        phone.engine.cancelArming()
        XCTAssertFalse(phone.store.events.contains { $0.stateChange.map { Self.words[$0] != nil } ?? false })
    }

    /// The next armed session writes its own. Red: none.
    func testTheNextArmedSessionWritesItsOwn() {
        let phone = armedPhone()
        become(Features(voiceOver: true), phone)
        phone.engine.disarm()
        become(Features(), phone)
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        become(Features(voiceOver: true), phone)
        XCTAssertEqual(entries(phone), [Self.voiceOver])
    }

    /// Each reaches the owner's other devices through the decoder, alerts no watch, and has its icon. Red: dropped.
    func testEachReachesTheOtherDevicesQuietly() throws {
        for (kind, words) in Self.words {
            let copy = try XCTUnwrap(CloudExfiltrator.stateEvent(from: CKRecordMaker.state(kind: kind)), kind)
            XCTAssertEqual(copy.sensorSummary, words)
            let own = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .pending, stateChange: kind)
            XCTAssertEqual(WatchAlertRelay.alerts(for: [own], alertsOn: true, proActive: true), [], "no watch alert")
            XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: kind), "no alert through iCloud")
            XCTAssertEqual(EventRow.placeholderIcon(for: kind), "accessibility")
        }
    }
}
