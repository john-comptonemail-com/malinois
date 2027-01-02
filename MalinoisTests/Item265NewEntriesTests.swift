//
//  Item265NewEntriesTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 5, section 7 (docs/design/event-log-retention.md; ADR 0114): the three new status entries, the
//  automatic clean-up's first deletion under a period, the live armed session's records removed, and the session's
//  allowance for iCloud reached. Another device reads each from iCloud through the cloud decoder's list of status kinds,
//  which drops a kind it does not know; the log shows the owner's approved words. Their armed sessions and ZIP windows
//  are tested with the engine that writes them (Item265RetentionCleanupTests, Item265FullLogTests,
//  Item265UploadAllowanceTests). Written before the change, red at that commit (the decoder dropped them).
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265NewEntriesTests: XCTestCase {

    /// Each new kind, with one and many events and the failure state, through the real decoder; a malformed clean-up kind
    /// is dropped. Red: every one dropped.
    func testAnotherDeviceReadsTheNewEntries() throws {
        for kind in ["iCloudMediaAutoPurged.12.37.0", "iCloudMediaAutoPurged.1.1.1", Event.sessionRecordsRemovedKind,
                     Event.uploadAllowanceReachedKind] {
            let copy = try XCTUnwrap(CloudExfiltrator.stateEvent(from: stateRecord(kind)), kind)
            XCTAssertEqual(copy.stateChange, kind)
            XCTAssertTrue(copy.isMirrored)
        }
        for malformed in ["iCloudMediaAutoPurged", "iCloudMediaAutoPurged.12.37", "iCloudMediaAutoPurged.0.37.0",
                          "iCloudMediaAutoPurged.12.0.0", "iCloudMediaAutoPurged.12.37.2", "iCloudMediaAutoPurged.012.37.0",
                          "sessionRecordsRemoved.1", "uploadAllowanceReached.2"] {
            XCTAssertNil(CloudExfiltrator.stateEvent(from: stateRecord(malformed)), malformed)
        }
    }

    /// The approved words (the owner, 2026-12-05: "all as you recommend, wording approved"), with their singulars and
    /// the failed part, whole on the row. Red: "Status entry this version of Malinois does not recognize".
    func testTheWordsAreTheApprovedOnes() {
        XCTAssertEqual(words("iCloudMediaAutoPurged.12.37.0"),
                       "Automatic clean-up deleted full photos and clips of 37 events older than 12 months from iCloud. "
                       + "Later daily clean-ups under this setting add no entry.")
        XCTAssertEqual(words("iCloudMediaAutoPurged.1.1.0"),
                       "Automatic clean-up deleted full photos and clips of 1 event older than 1 month from iCloud. "
                       + "Later daily clean-ups under this setting add no entry.")
        XCTAssertEqual(words("iCloudMediaAutoPurged.6.2.1"),
                       "Automatic clean-up deleted full photos and clips of 2 events older than 6 months from iCloud. "
                       + "Some couldn't be deleted. Later daily clean-ups under this setting add no entry.")
        XCTAssertEqual(words(Event.sessionRecordsRemovedKind),
                       "Some of this armed session's records were removed to make room (log full)")
        XCTAssertEqual(words(Event.uploadAllowanceReachedKind),
                       "This armed session reached its 1 GB allowance of photos and clips for iCloud: Malinois does not "
                       + "upload later ones, except, since version 1.18, a wrong PIN's photo, and their events and thumbnails still go to iCloud")
        for kind in ["iCloudMediaAutoPurged.12.37.0", Event.sessionRecordsRemovedKind, Event.uploadAllowanceReachedKind] {
            XCTAssertNil(EventRow.summaryLineLimit(for: entry(kind)), "\(kind): the row shows every word")
        }
        XCTAssertEqual(EventRow.placeholderIcon(for: Event.uploadAllowanceReachedKind), "exclamationmark.icloud")
    }

    /// A control: none of them is a kind written only while disarmed, the list older records' ZIP windows read; each new
    /// entry names its session, or none.
    func testNoneIsAKindWrittenOnlyWhileDisarmed() {
        for kind in ["iCloudMediaAutoPurged.12.37.0", Event.sessionRecordsRemovedKind, Event.uploadAllowanceReachedKind] {
            XCTAssertFalse(Event.isWrittenOnlyWhileDisarmed(kind), kind)
        }
    }

    private func stateRecord(_ kind: String) -> CKRecord {
        let record = CKRecord(recordType: CloudExfiltrator.stateRecordTypeV2, recordID: CKRecord.ID(recordName: "state-x"))
        record["eventID"] = UUID().uuidString as CKRecordValue
        record["kind"] = kind as CKRecordValue
        record["startDate"] = Date(timeIntervalSince1970: 1_780_000_000) as CKRecordValue
        record["deviceName"] = "iPhone Air" as CKRecordValue
        return record
    }

    private func entry(_ kind: String) -> Event {
        let at = Date(timeIntervalSince1970: 1_780_000_000)
        return Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: kind)
    }

    private func words(_ kind: String) -> String { entry(kind).sensorSummary }
}
