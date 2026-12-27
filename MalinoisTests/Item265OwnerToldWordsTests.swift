//
//  Item265OwnerToldWordsTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3, the new status entries (docs/design/owner-told.md, sections 4, 5, 6, 9 and 12): the cloud
//  decoder reads each new kind, a length rides in the kind and round-trips through a status record, and each entry
//  reads in the approved words, with an icon of its own in the Event Log. Pure. Written before the change, red at that
//  commit.
//

import CloudKit
import XCTest
@testable import Malinois

final class Item265OwnerToldWordsTests: XCTestCase {

    private static let newKinds = ["motionRestored.125", Event.visionStoodDownKind, Event.visionInterruptedKind,
                                   "visionRestored.720", Event.iCloudUnreachableKind, "iCloudReachable.1500",
                                   Event.signalLossCappedKind, "visionNotStarted", "motionNotBack",
                                   "visionCaptureStuck"]

    private static func entry(_ kind: String) -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .pending, stateChange: kind)
    }

    /// Each entry reads in the words approved (section 12), its length in `lapseWords`' terms.
    func testEachEntryReadsInTheApprovedWords() {
        let words: [(String, String)] = [
            ("motionRestored.125", "Motion tripwire working again after 2 min 5 s without readings"),
            (Event.visionStoodDownKind,
             "Vision tripwire unavailable while armed: this iPhone went on battery, and Battery mode Auto turns the camera off"),
            (Event.visionInterruptedKind, "Vision tripwire unavailable while armed: iOS interrupted the camera"),
            // 1.17 (BACKLOG 290; the owner, 2026-12-21: "Add the entry").
            ("visionNotStarted", "Vision tripwire unavailable while armed: the camera didn't start"),
            ("visionRestored.720", "Vision tripwire working again after 12 min"),
            (Event.iCloudUnreachableKind,
             "iCloud unreachable while armed: this iPhone showed a network but couldn't reach iCloud, so uploads and alerts may not have gone out"),
            ("iCloudReachable.1500", "iCloud reachable again after 25 min"),
            (Event.signalLossCappedKind,
             "Signal lost again while armed: later signal losses in this armed session sound the siren but are not recorded or sent to your other devices or this iPhone's paired Apple Watch"),
            ("motionStalled", "Motion tripwire stalled and was restarted"),
            // 1.17 (BACKLOG 290, the second round; the owner, 2026-12-22).
            ("motionNotBack",
             "Motion tripwire unavailable while armed: its readings stopped, and restarting it didn't bring them back"),
            ("visionCaptureStuck",
             "Vision tripwire unavailable while armed: a photo or clip that didn't finish still has the camera"),
        ]
        for (kind, sentence) in words {
            XCTAssertEqual(Self.entry(kind).sensorSummary, sentence, kind)
        }
    }

    /// A length rides in the kind, bounded as a resume's: written, then read back; a malformed one, none or one beyond a
    /// century is not an outage's end.
    func testALengthRidesInTheKind() {
        for end in Event.OutageEnd.allCases {
            let kind = Event.outageEndKind(end, seconds: 720)
            XCTAssertEqual(Event.outageEnd(kind: kind)?.end, end, kind)
            XCTAssertEqual(Event.outageEnd(kind: kind)?.seconds, 720, kind)
        }
        XCTAssertEqual(Event.outageEndKind(.motion, seconds: 0), "motionRestored.1", "never less than a second")
        for malformed in ["visionRestored.", "visionRestored.x", "visionRestored.0", "visionRestored.-5", "visionRestored.+5",
                          "visionRestored.0720", "visionRestored.3153600001", "visionRestored", "soundRestored.12",
                          Event.visionStoodDownKind] {
            XCTAssertNil(Event.outageEnd(kind: malformed), malformed)
        }
    }

    /// The cloud decoder reads each new kind, and a length round-trips through a status record; a malformed length is
    /// dropped, as any kind the decoder does not know.
    func testTheCloudDecoderReadsEachNewKindAndItsLength() {
        for kind in Self.newKinds {
            let record = CloudExfiltrator.makeStateRecord(Self.entry(kind), kind: kind, deviceName: "iPhone Air")
            XCTAssertEqual(CloudExfiltrator.stateEvent(from: record)?.stateChange, kind, kind)
        }
        let record = CloudExfiltrator.makeStateRecord(Self.entry("visionRestored.720"), kind: "visionRestored.720",
                                                      deviceName: "iPhone Air")
        let read = CloudExfiltrator.stateEvent(from: record)?.stateChange ?? ""
        XCTAssertEqual(Event.outageEnd(kind: read)?.seconds, 720, "the length read back is the one written")
        for malformed in ["visionRestored.x", "iCloudReachable.0", "motionRestored.-3"] {
            let bad = CloudExfiltrator.makeStateRecord(Self.entry(malformed), kind: malformed, deviceName: "iPhone Air")
            XCTAssertNil(CloudExfiltrator.stateEvent(from: bad), malformed)
        }
    }

    /// Vision's outages and Motion's second entry show their whole sentence in the Event Log, the cause being at its end (1.17,
    /// BACKLOG 290).
    @MainActor
    func testVisionsOutagesShowTheirWholeSentence() {
        for kind in [Event.visionStoodDownKind, Event.visionInterruptedKind, "visionNotStarted", "visionCaptureStuck", "motionNotBack"] {
            XCTAssertNil(EventRow.summaryLineLimit(for: Self.entry(kind)), kind)
        }
        XCTAssertEqual(EventRow.summaryLineLimit(for: Self.entry("disarmed")), 1, "a control: another entry as before")
    }

    /// Each new entry has an icon of its own in the Event Log, not the placeholder of a kind the build does not know,
    /// and none alerts through iCloud.
    @MainActor
    func testEachNewEntryHasAnIconAndRaisesNoAlert() {
        let unknown = EventRow.placeholderIcon(for: "aKindNoBuildKnows")
        for kind in Self.newKinds {
            XCTAssertNotEqual(EventRow.placeholderIcon(for: kind), unknown, kind)
            XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: kind), kind)
        }
    }
}
