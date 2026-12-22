//
//  Item276BoundaryTests.swift
//  MalinoisTests
//
//  BACKLOG 276's feature 6, task B (item 275: gpt6.3-astra's defensive review of 1.15 (94) and its eight tests): the
//  ones that catch an undo the suite misses join the suite. Each of the eight was run against undos of the rule it
//  asserts (`check_276f6b_astra.py` in 1.16's evidence folder); the suite caught every undo but that of the iCloud
//  verification record's folder, which ADR 0039 excludes from the phone's backups so that a restored phone verifies
//  iCloud again and no backup carries the grant. Astra's test, in the suite's names; no app code changed.
//

import Foundation
import XCTest
@testable import Malinois

@MainActor
final class Item276BoundaryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276Boundary")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The verification record's folder is out of the phone's backups at its first write, and still after a later write
    /// replaces the record and a new reader opens it (ADR 0039; gpt6.3-astra's test, which the suite had none of).
    func testTheVerificationRecordsFolderStaysOutOfBackupsAfterLaterWrites() async throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let file = root.appendingPathComponent("Enrollment", isDirectory: true).appendingPathComponent("state.json")
        let gate = CloudEnrollment(file: file, authenticate: { _ in true })
        let enrolled = await gate.enroll(account: "owner", resolve: { "owner" })
        XCTAssertTrue(enrolled, "verified")
        let lease = try XCTUnwrap(gate.authorize(account: "owner"))
        let folder = file.deletingLastPathComponent()
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true,
                       "out of backups at the first write")
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        gate.registerLocalEvent(event)   // a later write, which replaces the file
        let reopened = CloudEnrollment(file: file, authenticate: { _ in false })
        let current = try XCTUnwrap(reopened.authorize(account: "owner"), "read again by a new reader")
        XCTAssertTrue(reopened.authorizeUpload(event: event, lease: current), "the later write landed")
        XCTAssertTrue(gate.isCurrent(lease))
        let fresh = URL(fileURLWithPath: folder.path, isDirectory: true)   // no resource values cached
        XCTAssertEqual(try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true,
                       "still out of backups after the later write")
    }
}
