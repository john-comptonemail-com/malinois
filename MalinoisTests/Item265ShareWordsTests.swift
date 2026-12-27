//
//  Item265ShareWordsTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6, part 3 (docs/design/arming-share-settings.md, section 3; ADR 0115): Share's sentence for a
//  record the log marks "You (disarm)" and for a signal loss is a log entry, never "detected tampering" (W10, W11), and
//  the event's screen shows the mark (W12). The Mac verifier's half is Item265VerifierRecordTests. Written before the
//  change, red at that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item265ShareWordsTests: XCTestCase {
    private static let at = "Dec 5, 2026 at 2:15 PM"
    private static let mark = "while the phone was being disarmed, and the correct PIN followed, so the log marks it You (disarm)."
    static let screenMark = "You (disarm): recorded while the phone was being disarmed, and the correct PIN followed"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265ShareWords")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func record(_ sensors: [SensorType], marked: Bool = true, wrongPINs: Int? = nil, flood: Int? = nil,
                        seconds: Double? = nil) -> Event {
        let start = Date(timeIntervalSince1970: 1_793_000_000)
        var event = Event(startDate: start, endDate: start, triggeredSensors: sensors)
        event.ownerAttributed = marked ? true : nil
        event.wrongPINCount = wrongPINs
        event.sustainedCount = flood
        if let seconds {
            event.primaryCamera = "front"
            event.primaryDuration = seconds
            event.mediaFilename = "clip.mov"
        }
        return event
    }

    /// The hold's own Touch record captured before the pad opened, a record made with the pad open, and a wrong PIN the
    /// correct one followed: a log entry naming the disarm, its clause and recording as today (W10, -1; the Motion
    /// tripwire's clause is today's "Device motion triggered"). Red: "Malinois detected tampering".
    func testAMarkedRecordIsALogEntryOfTheDisarm() {
        XCTAssertEqual(record([.touch]).shareSentence(timestamp: Self.at),
                       "Malinois log entry on \(Self.at): Touch triggered \(Self.mark)")
        XCTAssertEqual(record([.motion], seconds: 3).shareSentence(timestamp: Self.at),
                       "Malinois log entry on \(Self.at): Device motion triggered \(Self.mark) Recording: Front 3.0 s.")
        let typo = record([.touch], wrongPINs: 1)
        XCTAssertEqual(typo.shareSentence(timestamp: Self.at),
                       "Malinois log entry on \(Self.at): \(typo.shareClause) \(Self.mark)")
    }

    /// A signal loss, as the escalation writes it with and without its frame: what every such record shows (W11, -6).
    /// Red: "Malinois detected tampering on … - Signal loss triggered."
    func testASignalLossIsALogEntryOfASuspectedCut() throws {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion]; $0.jammingResponse = true }
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.escalate(.blackout, captureBlackoutFrame: true)
        phone.engine.simulateConnectivityForTesting(online: false)
        phone.engine.simulateConnectivityForTesting(online: true)
        phone.engine.escalate(.blackout)
        let losses = phone.store.events.filter(\.isSignalLoss)
        XCTAssertEqual(losses.count, 2)
        for loss in losses {
            XCTAssertEqual(loss.shareSentence(timestamp: Self.at),
                           "Malinois log entry on \(Self.at): Signal loss: while armed, Malinois suspected its connection had been cut.")
        }
    }

    /// A flood with tripwires, a wrong PIN, a tamper record, a status entry and an interruption read as before (controls).
    func testOtherRecordsReadAsBefore() {
        let flood = record([.motion, .touch], marked: false, flood: 4)
        XCTAssertTrue(flood.shareSentence(timestamp: Self.at).hasPrefix("Malinois tamper event on \(Self.at) - "))
        XCTAssertEqual(record([.motion], marked: false).shareSentence(timestamp: Self.at),
                       "Malinois tamper event on \(Self.at) - Device motion triggered.")
        let typo = record([.touch], marked: false, wrongPINs: 2)
        XCTAssertEqual(typo.shareSentence(timestamp: Self.at), "Malinois tamper event on \(Self.at) - \(typo.shareClause).")
        let start = Date(timeIntervalSince1970: 1_793_000_000)
        let armed = Event(startDate: start, endDate: start, triggeredSensors: [], stateChange: "armed")
        XCTAssertEqual(armed.shareSentence(timestamp: Self.at), "Malinois log entry on \(Self.at): Monitoring armed.")
        let lapse = Event(startDate: start, endDate: start, triggeredSensors: [], interrupted: true,
                          interruptionCause: "backgrounded")
        XCTAssertTrue(lapse.shareSentence(timestamp: Self.at).hasPrefix("Malinois log entry on \(Self.at): "))
    }

    /// The event's screen shows the mark under "Triggered by" (W12, -1); an unmarked record, none. Red: no line.
    func testTheEventsScreenShowsTheMark() throws {
        let phone = Item265ArmingRig.phone()
        func shown(_ event: Event) throws -> [String] {
            try shownOnScreen(NavigationStack { EventDetailView(event: event) }
                .environmentObject(phone.store)
                .environmentObject(phone.engine)
                .environmentObject(phone.entitlements)).shown
        }
        XCTAssertTrue(try shown(record([.touch])).contains(Self.screenMark), "the mark")
        XCTAssertFalse(try shown(record([.touch], marked: false)).contains(Self.screenMark), "a control: unmarked")
    }

    /// In the Event Log only an entry that the owner's own disarm accounts for has the mark "You (disarm)". One nobody accounted for
    /// has none, whether its mark is missing, as on almost every entry, or says no. Otherwise a stranger's trip stands in the log
    /// as the owner's own, and the owner passes over it (BACKLOG 290, the audit's 169).
    func testTheLogsRowHasTheMarkOnlyWhereItIsSet() throws {
        let entitlements = ProEntitlements(resolvedAs: .free)
        var denied = record([.touch], marked: false)
        denied.ownerAttributed = false
        for (what, event, mark) in [("the owner's own", record([.touch]), true), ("no mark", record([.touch], marked: false), false),
                                    ("a mark that says no", denied, false)] {
            let row = try shownOnScreen(EventRow(event: event).environmentObject(entitlements)).shown
            XCTAssertEqual(row.contains(EventRow.ownerWord), mark, "\(what): \(row)")
        }
    }
}
