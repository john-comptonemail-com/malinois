//
//  Item290GuidedAccessWhileArmingTests.swift
//  MalinoisTests
//
//  BACKLOG 290, stage 5 (full-199 of 1.17's reviews; ADR 0057, amended): Guided Access was on during the countdown or calibration and
//  is off as the sensors begin to run: one quiet entry then, after "armed". The armed session runs without it, and the log said nothing.
//  None for a countdown that was cancelled, or where it is on again by then. Written before the change, red at that commit.
//

import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290GuidedAccessWhileArmingTests: XCTestCase {
    private static let kind = "guidedAccessEndedWhileArming"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290GuidedAccess")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A phone on the first arming screen, with a countdown of a second and a second's calibration.
    private func armingPhone(guidedAccess: Bool) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 1
        let phone = Item290ArmedRig.phone(timing: timing) { $0.gracePeriodSeconds = 1 }
        phone.engine.simulateGuidedAccessForTesting(on: guidedAccess)
        phone.engine.beginArming()
        XCTAssertEqual(phone.engine.sessionPhase, .guidedAccessCheck, "the first arming screen - a control")
        return phone
    }

    private func come(to stage: SessionPhase, _ phone: Item290ArmedPhone, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == stage }, timeout: 5), "at \(stage) - a control",
                      file: file, line: line)
    }

    /// This phone's status entries, oldest first.
    private func entries(_ phone: Item290ArmedPhone) -> [String] { phone.store.events.reversed().compactMap(\.stateChange) }

    /// Ended during the countdown: one entry as the armed session begins, after "armed" and naming it. Red: none.
    func testItsEndDuringTheCountdownIsOneEntryAtGoLive() throws {
        let phone = armingPhone(guidedAccess: true)
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.sessionPhase, .countdown, "a control")
        phone.engine.simulateGuidedAccessForTesting(on: false)
        XCTAssertEqual(entries(phone), [], "nothing before the armed session begins")
        come(to: .watching, phone)
        XCTAssertEqual(entries(phone), ["armed", Self.kind])
        let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == Self.kind })
        XCTAssertEqual(entry.armedSession, phone.store.events.first { $0.stateChange == "armed" }?.id.uuidString, "it names the armed session")
        phone.engine.disarm()
    }

    /// Ended during calibration, and started during the countdown and ended again: the same. Red: none.
    func testItsEndDuringCalibrationIsOneEntryToo() {
        for startedDuringTheCountdown in [false, true] {
            let phone = armingPhone(guidedAccess: !startedDuringTheCountdown)
            let before = entries(phone).count
            phone.engine.confirmGuidedAccessAndStartGrace()
            if startedDuringTheCountdown { phone.engine.simulateGuidedAccessForTesting(on: true) }
            come(to: .calibrating, phone)
            phone.engine.simulateGuidedAccessForTesting(on: false)
            come(to: .watching, phone)
            XCTAssertEqual(Array(entries(phone).dropFirst(before)), ["armed", Self.kind], "started meanwhile: \(startedDuringTheCountdown)")
            phone.engine.disarm()
        }
    }

    /// None where it is on as the armed session begins, was never on, or ended on the first arming screen, where the screen says so; and
    /// the end after go-live keeps its own entry - a control.
    func testNoneWhereTheArmedSessionBeganAsTheCountdownDid() {
        let on = armingPhone(guidedAccess: true)
        on.engine.confirmGuidedAccessAndStartGrace()
        on.engine.simulateGuidedAccessForTesting(on: false)
        on.engine.simulateGuidedAccessForTesting(on: true)
        come(to: .watching, on)
        XCTAssertEqual(entries(on), ["armed"], "on again by then")
        on.engine.simulateGuidedAccessForTesting(on: false)
        XCTAssertEqual(entries(on), ["armed", "guidedAccessEnded"], "ended while armed")
        on.engine.disarm()

        for endedBefore in [false, true] {
            let off = armingPhone(guidedAccess: false)
            let before = entries(off).count
            if endedBefore { off.engine.simulateGuidedAccessForTesting(on: true) }
            off.engine.simulateGuidedAccessForTesting(on: false)
            off.engine.confirmGuidedAccessAndStartGrace()
            come(to: .watching, off)
            XCTAssertEqual(Array(entries(off).dropFirst(before)), ["armed"], "ended on the first screen: \(endedBefore)")
            off.engine.disarm()
        }
    }

    /// A cancelled countdown writes none, and the next arm begins without it - a control.
    func testACancelledCountdownWritesNone() {
        let phone = armingPhone(guidedAccess: true)
        phone.engine.confirmGuidedAccessAndStartGrace()
        phone.engine.simulateGuidedAccessForTesting(on: false)
        phone.engine.cancelArming()
        XCTAssertFalse(entries(phone).contains(Self.kind), "cancelled")
        let before = entries(phone).count
        Item290ArmedRig.arm(phone)
        XCTAssertEqual(Array(entries(phone).dropFirst(before)), ["armed"], "the next armed session")
        phone.engine.disarm()
    }

    /// Its words, its icon, and that the owner's other devices read it, with no alert. Red: another device dropped it.
    func testItReachesTheOtherDevicesQuietly() throws {
        var entry = Event(startDate: Date(), endDate: Date(), triggeredSensors: [])
        entry.stateChange = Self.kind
        XCTAssertEqual(entry.sensorSummary, "Guided Access ended during the countdown; Malinois armed without it")
        let icon = EventRow.placeholderIcon(for: Self.kind)
        XCTAssertEqual(icon, EventRow.placeholderIcon(for: "guidedAccessEnded"))
        XCTAssertNotNil(UIImage(systemName: icon), "an SF Symbol this iOS has")
        let record = CloudExfiltrator.makeStateRecord(entry, kind: Self.kind, deviceName: "iPhone Air")
        XCTAssertEqual(CloudExfiltrator.stateEvent(from: record)?.stateChange, Self.kind)
        XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: Self.kind), "no alert through iCloud")
        XCTAssertTrue(WatchAlertRelay.alerts(for: [entry], alertsOn: true, proActive: true).isEmpty, "nor to the watch")
    }
}
