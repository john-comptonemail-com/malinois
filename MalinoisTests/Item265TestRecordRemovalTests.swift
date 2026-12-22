//
//  Item265TestRecordRemovalTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 4, part 1 (docs/design/icloud-devices.md): this iPhone's earlier test records are removed also
//  when a countdown ends the test, and a test record's removal counts only when iCloud answers for that record, under a
//  lease still current after the wait. The removal's operation is driven through its real callbacks.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265TestRecordRemovalTests: XCTestCase {
    nonisolated private static let keys = [TestAlert.lastStartKey, CloudExfiltrator.lastTestRecordKey,
                               CloudExfiltrator.testRecordsToRemoveKey]

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisTestRecordRemoval")
        Self.keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() {
        Self.keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        TestIsolation.tearDown()
        super.tearDown()
    }

    private var listed: [String] {
        UserDefaults.standard.stringArray(forKey: CloudExfiltrator.testRecordsToRemoveKey) ?? []
    }

    private static func earlierName() -> String { CloudExfiltrator.testRecordPrefix + UUID().uuidString }

    // MARK: - carbon-2: a countdown that ends the test

    /// A countdown started after the test record went up ends the test early: this iPhone's earlier test record is
    /// removed all the same, as the ordinary end removes it. Red: still listed, left for the next test.
    func testACountdownThatEndsTheTestStillRemovesTheEarlierRecord() async throws {
        let phone = try await Item265Rig.phone()
        let earlier = Self.earlierName()
        UserDefaults.standard.set(earlier, forKey: CloudExfiltrator.lastTestRecordKey)
        var deleted: [String] = []
        phone.cloud.testRecordDeleteForTesting = { name in deleted.append(name); return true }
        phone.cloud.testRecordSaveForTesting = { _ in phone.engine.confirmGuidedAccessAndStartGrace() }
        phone.engine.beginArming()
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "the first arming screen")
        await phone.engine.sendTestAlert()
        XCTAssertEqual(phone.engine.state, .arming, "the countdown started during the test")
        XCTAssertNil(phone.engine.testAlertLine, "the test ended with no line")
        XCTAssertEqual(deleted, [earlier], "the earlier record removed")
        XCTAssertFalse(listed.contains(earlier), "and no longer listed")
        phone.engine.cancelArming()
    }

    /// Control: a test that ends as usual removes the earlier record.
    func testATestThatEndsAsUsualRemovesTheEarlierRecord() async throws {
        let phone = try await Item265Rig.phone()
        let earlier = Self.earlierName()
        UserDefaults.standard.set(earlier, forKey: CloudExfiltrator.lastTestRecordKey)
        var deleted: [String] = []
        phone.cloud.testRecordDeleteForTesting = { name in deleted.append(name); return true }
        await phone.engine.sendTestAlert()
        XCTAssertEqual(deleted, [earlier])
        XCTAssertEqual(listed, [])
    }

    /// Control: a test whose iCloud part did not run (backup off, the paired watch's part only) removes nothing.
    func testATestWhoseICloudPartDidNotRunRemovesNothing() async throws {
        let phone = try await Item265Rig.phone { $0.cloudBackup = false }
        phone.engine.testAlertWatchReadyForTesting = true
        phone.engine.testAlertWatchSendForTesting = { _ in }
        let earlier = Self.earlierName()
        UserDefaults.standard.set([earlier], forKey: CloudExfiltrator.testRecordsToRemoveKey)
        var deleted: [String] = []
        phone.cloud.testRecordDeleteForTesting = { name in deleted.append(name); return true }
        await phone.engine.sendTestAlert()
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(listed, [earlier])
    }

    /// Control (-61): iCloud refuses the test's own subscription while the paired watch's part goes: the line says the
    /// test went to the watch only, and why iCloud's part did not.
    func testAWatchOnlyTestSaysSoWhenICloudsPartWasNotSent() async throws {
        let phone = try await Item265Rig.phone()
        phone.cloud.subscriptionSaveForTesting = { $0.subscriptionID != CloudExfiltrator.testSubscriptionID }
        phone.engine.testAlertWatchReadyForTesting = true
        var watch: [WatchAlertMessage] = []
        phone.engine.testAlertWatchSendForTesting = { watch.append($0) }
        await phone.engine.sendTestAlert()
        XCTAssertEqual(watch.count, 1, "the watch's part went")
        XCTAssertEqual(phone.engine.testAlertLine, TestAlert.watchOnlyLine + " " + TestAlert.ownAlertFailedLine)
    }

    // MARK: - carbon-3: the record's own answer, under a current lease

    /// A verified uploader with the earlier record listed, its removal's operation answered by `answer`: what is still
    /// listed after a test's removal, and the names the removal asked for.
    private func removal(_ answer: @escaping @MainActor (CKModifyRecordsOperation, CKRecord.ID) -> Void) async throws
        -> (listed: [String], asked: [String]) {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let cloud = Item265Rig.cloud(enrollment: enrollment, saves: Item265Saves(), checks: Item265Checks())
        cloud.existingSubscriptionsForTesting = {
            [CloudExfiltrator.makeTamperSubscription(), CloudExfiltrator.makeDisarmSubscription(),
             CloudExfiltrator.makeTestSubscription()]
        }
        cloud.testRecordDeleteForTesting = nil
        var asked: [String] = []
        cloud.testRecordDeleteSubmitForTesting = { operation in
            let ids = operation.recordIDsToDelete ?? []
            asked += ids.map(\.recordName)
            if let id = ids.first { answer(operation, id) }
        }
        let earlier = Self.earlierName()
        UserDefaults.standard.set([earlier], forKey: CloudExfiltrator.testRecordsToRemoveKey)
        let id = UUID()
        let sent = await cloud.sendTestAlert(id: id, alertsWanted: { true })
        XCTAssertEqual(sent.outcome, .sent, "the test went")
        await cloud.removeEarlierTestRecords(forTest: id)
        XCTAssertEqual(asked, [earlier], "one removal, of the earlier record")
        return (listed, asked)
    }

    private static func partial(_ entries: [CKRecord.ID: Error]) -> CKError {
        CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: entries])
    }

    /// The operation answers success while refusing the record itself: the name stays listed. Red: removed.
    func testARecordRefusedBehindTheOperationsSuccessStaysListed() async throws {
        let result = try await removal { operation, id in
            operation.perRecordDeleteBlock?(id, .failure(CKError(.serverRejectedRequest)))
            operation.modifyRecordsResultBlock?(.success(()))
        }
        XCTAssertEqual(result.listed, result.asked)
    }

    /// iCloud changes accounts during the removal's wait: the name stays listed, whatever the answer. Red: removed.
    func testARemovalAnsweredAfterTheAccountChangedStaysListed() async throws {
        let result = try await removal { operation, id in
            operation.perRecordDeleteBlock?(id, .success(()))
            NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
            operation.modifyRecordsResultBlock?(.success(()))
        }
        XCTAssertEqual(result.listed, result.asked)
    }

    /// An absence answered under a lapsed lease proves nothing either. Red: removed.
    func testAnAbsenceAnsweredAfterTheAccountChangedStaysListed() async throws {
        let result = try await removal { operation, id in
            operation.perRecordDeleteBlock?(id, .failure(CKError(.unknownItem)))
            NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
            operation.modifyRecordsResultBlock?(.failure(Self.partial([id: CKError(.unknownItem)])))
        }
        XCTAssertEqual(result.listed, result.asked)
    }

    /// Control: a record confirmed removed leaves the list.
    func testARecordConfirmedRemovedLeavesTheList() async throws {
        let result = try await removal { operation, id in
            operation.perRecordDeleteBlock?(id, .success(()))
            operation.modifyRecordsResultBlock?(.success(()))
        }
        XCTAssertEqual(result.listed, [])
    }

    /// Control: a record iCloud no longer has leaves the list.
    func testARecordAlreadyAbsentLeavesTheList() async throws {
        let result = try await removal { operation, id in
            operation.perRecordDeleteBlock?(id, .failure(CKError(.unknownItem)))
            operation.modifyRecordsResultBlock?(.failure(Self.partial([id: CKError(.unknownItem)])))
        }
        XCTAssertEqual(result.listed, [])
    }

    /// No answer of its own and the operation's success: silence is not a removal (-23). Red: removed.
    func testNoAnswerOfItsOwnBesideTheOperationsSuccessStaysListed() async throws {
        let result = try await removal { operation, _ in
            operation.modifyRecordsResultBlock?(.success(()))
        }
        XCTAssertEqual(result.listed, result.asked)
    }

    /// Control: no answer of its own and an operation-level "no such record": gone, as before.
    func testNoAnswerOfItsOwnBesideAnOperationLevelAbsenceIsGone() async throws {
        let result = try await removal { operation, _ in
            operation.modifyRecordsResultBlock?(.failure(CKError(.unknownItem)))
        }
        XCTAssertEqual(result.listed, [])
    }

    /// Its own failure beside an operation-level "no such record": its own answer decides, and it stays (-23). Red: gone.
    func testItsOwnFailureBesideAnOperationLevelAbsenceStaysListed() async throws {
        let result = try await removal { operation, id in
            operation.perRecordDeleteBlock?(id, .failure(CKError(.permissionFailure)))
            operation.modifyRecordsResultBlock?(.failure(CKError(.unknownItem)))
        }
        XCTAssertEqual(result.listed, result.asked)
    }

    // The operation's own partial error, by the rule itself: CloudKit's Swift layer turns a partial failure that a test
    // hands the operation's result block into success, so these are read from `testRecordRemoved` directly.

    private static let requested = CKRecord.ID(recordName: CloudExfiltrator.testRecordPrefix + UUID().uuidString)

    /// Control: no callback, and the requested record's entry in the partial error says it is not there: gone (-44).
    func testThePartialErrorsEntryForTheRecordAnswersForItWithNoCallback() {
        XCTAssertTrue(CloudExfiltrator.testRecordRemoved(Self.requested, absent: [], failures: [:],
                                                         operationError: Self.partial([Self.requested: CKError(.unknownItem)])))
    }

    /// Control: no callback, and the requested record's entry is another failure: it stays (-44).
    func testThePartialErrorsFailureEntryForTheRecordKeepsItListed() {
        XCTAssertFalse(CloudExfiltrator.testRecordRemoved(Self.requested, absent: [], failures: [:],
                                                          operationError: Self.partial([Self.requested: CKError(.permissionFailure)])))
    }

    /// Another record's entry alone proves nothing for this one (-44). Red: gone, every entry being an absence.
    func testAnotherRecordsEntryAloneIsNoAnswer() {
        let other = CKRecord.ID(recordName: CloudExfiltrator.testRecordPrefix + UUID().uuidString)
        XCTAssertFalse(CloudExfiltrator.testRecordRemoved(Self.requested, absent: [], failures: [:],
                                                          operationError: Self.partial([other: CKError(.unknownItem)])))
    }
}
