//
//  Item265SubscriptionShapeTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 4, part 8 (docs/design/icloud-devices.md): a subscription under the tamper, disarm or test ID
//  that would fire on other records, or on none, is saved again under its own ID; one changed only in its words, sound
//  or wake-up is left as it is. The test subscription has its own rule: a later build's test sentence is left alone.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265SubscriptionShapeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisSubscriptionShape")
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: TestAlert.lastStartKey)
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let tamper = CloudExfiltrator.makeTamperSubscription()
    private static let disarm = CloudExfiltrator.makeDisarmSubscription()
    private static let test = CloudExfiltrator.makeTestSubscription()

    /// A copy of `model` changed by `change`, with its words, sound, wake-up and mutable flag as this build's.
    private static func variant(of model: CKQuerySubscription, recordType: String? = nil, predicate: NSPredicate? = nil,
                                options: CKQuerySubscription.Options? = nil,
                                zone: CKRecordZone.ID? = nil) -> CKQuerySubscription {
        let subscription = CKQuerySubscription(recordType: recordType ?? model.recordType ?? "",
                                               predicate: predicate ?? model.predicate,
                                               subscriptionID: model.subscriptionID,
                                               options: options ?? model.querySubscriptionOptions)
        if let zone { subscription.zoneID = zone }
        subscription.notificationInfo = model.notificationInfo
        return subscription
    }

    /// A database subscription under `model`'s ID, with its notification as this build's: another kind.
    private static func otherKind(of model: CKQuerySubscription) -> CKSubscription {
        let subscription = CKDatabaseSubscription(subscriptionID: model.subscriptionID)
        subscription.notificationInfo = model.notificationInfo
        return subscription
    }

    /// The four ways a subscription can differ in where it fires, each alone.
    private static func variants(of model: CKQuerySubscription) -> [(String, CKSubscription)] {
        [("the filter", variant(of: model, predicate: NSPredicate(format: "kind == %@", "nothing"))),
         ("the firing", variant(of: model, options: [.firesOnRecordCreation, .firesOnRecordUpdate])),
         ("the zone", variant(of: model, zone: CKRecordZone.ID(zoneName: "elsewhere", ownerName: CKCurrentUserDefaultName))),
         ("the kind", otherKind(of: model)),
         ("the record type", variant(of: model, recordType: CloudExfiltrator.beatRecordTypeV2))]
    }

    private static func toSave(_ subscriptions: [CKSubscription]) -> [String] {
        CloudExfiltrator.subscriptionsToSave(existing: CloudExfiltrator.storedSubscriptions(subscriptions))
            .map(\.subscriptionID)
    }

    /// Each difference in where the tamper or the disarm subscription fires, alone, has it saved again under its own ID;
    /// the other, as this build makes it, is not. Red: nothing saved, only the words and the mutable flag being read.
    func testEachDifferenceInWhereTheTamperOrDisarmSubscriptionFiresHasItSavedAgain() {
        for (model, other) in [(Self.tamper, Self.disarm), (Self.disarm, Self.tamper)] {
            for (what, changed) in Self.variants(of: model) {
                XCTAssertEqual(Self.toSave([changed, other]), [model.subscriptionID],
                               "\(model.subscriptionID) differing in \(what)")
            }
        }
    }

    /// Control: this build's own subscriptions are not saved again.
    func testThisBuildsOwnSubscriptionsAreNotSavedAgain() {
        XCTAssertEqual(Self.toSave([Self.tamper, Self.disarm]), [])
        XCTAssertFalse(CloudExfiltrator.testSubscriptionWanted(existing: CloudExfiltrator.storedSubscriptions([Self.test])))
    }

    /// Control (item 156): a later build's words on a subscription of this build's shape are left alone, so two builds
    /// never take turns; the words are not part of the shape.
    func testALaterBuildsWordsAreLeftAloneAsBefore() {
        let laterTamper = Self.variant(of: Self.tamper)
        let info = CKSubscription.NotificationInfo()
        info.title = "Malinois"
        info.alertBody = "A later build's tamper sentence."
        info.soundName = "default"
        info.shouldSendContentAvailable = true
        info.shouldSendMutableContent = true
        laterTamper.notificationInfo = info
        XCTAssertEqual(Self.toSave([laterTamper, Self.disarm]), [])
    }

    /// Each difference in where the test subscription fires, alone, has the test save it again. Red: left alone, the
    /// test reading only the words and the mutable flag.
    func testEachDifferenceInWhereTheTestSubscriptionFiresHasTheTestSaveItAgain() {
        for (what, changed) in Self.variants(of: Self.test) {
            XCTAssertTrue(CloudExfiltrator.testSubscriptionWanted(existing: CloudExfiltrator.storedSubscriptions([changed])),
                          "the test subscription differing in \(what)")
        }
    }

    /// The test subscription with a later build's test sentence is left alone, as the tamper's is (-11). Red: saved again,
    /// any sentence other than this build's being replaced.
    func testALaterBuildsTestSentenceIsLeftAlone() {
        let stored = CloudExfiltrator.StoredSubscription(mutable: true, body: "A later build's test sentence.",
                                                         shape: CloudExfiltrator.shape(of: Self.test))
        XCTAssertFalse(CloudExfiltrator.testSubscriptionWanted(existing: [Self.test.subscriptionID: stored]))
    }

    /// A test sentence this build knows to be retired is saved again (the list is the fixture's: none is retired yet).
    func testARetiredTestSentenceIsSavedAgain() {
        let stored = CloudExfiltrator.StoredSubscription(mutable: true, body: "An earlier build's test sentence.",
                                                         shape: CloudExfiltrator.shape(of: Self.test))
        XCTAssertTrue(CloudExfiltrator.testSubscriptionWanted(existing: [Self.test.subscriptionID: stored],
                                                              retired: ["An earlier build's test sentence."]))
    }

    /// One with no alert text and no localization key is saved again, as 1.14 saves it (-46, a control); one whose words
    /// come from a localization key is a later build's, and is left alone. Red: the second saved again.
    func testATestSubscriptionWithNoWordsIsSavedAgainAndOneWithAKeyIsNot() {
        let shape = CloudExfiltrator.shape(of: Self.test)
        let wordless = CloudExfiltrator.StoredSubscription(mutable: true, body: nil, shape: shape)
        XCTAssertTrue(CloudExfiltrator.testSubscriptionWanted(existing: [Self.test.subscriptionID: wordless]))
        let keyed = CloudExfiltrator.StoredSubscription(mutable: true, body: nil, localizationKey: "TEST_ALERT_BODY",
                                                        shape: shape)
        XCTAssertFalse(CloudExfiltrator.testSubscriptionWanted(existing: [Self.test.subscriptionID: keyed]))
    }

    /// Control (gpt6.2-astra's M2): a stored test subscription that alerts with a localization key in place of a sentence,
    /// read from the subscription as iCloud lists it, is left alone.
    func testAKeyedTestSubscriptionReadFromICloudsListingIsNotSavedAgain() {
        let keyed = CloudExfiltrator.makeTestSubscription()
        let info = keyed.notificationInfo ?? CKSubscription.NotificationInfo()
        info.alertBody = nil
        info.alertLocalizationKey = "TEST_ALERT_BODY"
        keyed.notificationInfo = info
        XCTAssertFalse(CloudExfiltrator.testSubscriptionWanted(existing: CloudExfiltrator.storedSubscriptions([keyed])))
    }

    /// Control: a missing test subscription, or one with no extension's turn, is saved by the test, as before.
    func testAMissingOrImmutableTestSubscriptionIsSavedAsBefore() {
        XCTAssertTrue(CloudExfiltrator.testSubscriptionWanted(existing: [:]))
        let immutable = CloudExfiltrator.StoredSubscription(mutable: false, body: TestAlert.alertBody,
                                                            shape: CloudExfiltrator.shape(of: Self.test))
        XCTAssertTrue(CloudExfiltrator.testSubscriptionWanted(existing: [Self.test.subscriptionID: immutable]))
    }

    // MARK: - The remedy (-16, -45)

    /// Control: a refusal of the test subscription alone owes no alert setup (no five-minute retry), and the test's line
    /// says the tamper and disarm alerts are set up; the disarm's refusal owes the setup.
    func testOnlyTheTamperOrDisarmRefusalOwesTheAlertSetup() async throws {
        let phone = try await Item265Rig.phone()
        phone.cloud.subscriptionSaveForTesting = { $0.subscriptionID != CloudExfiltrator.testSubscriptionID }
        await phone.engine.sendTestAlert()
        XCTAssertFalse(phone.engine.alertSetupOwed, "the test's own refusal owes nothing")
        XCTAssertEqual(phone.engine.testAlertLine, TestAlert.notSentLine + " " + TestAlert.ownAlertFailedLine)
        UserDefaults.standard.removeObject(forKey: TestAlert.lastStartKey)   // the first phone's test is not this one's
        let refusing = try await Item265Rig.phone()
        refusing.cloud.subscriptionSaveForTesting = { $0.subscriptionID != Self.disarm.subscriptionID }
        await refusing.engine.sendTestAlert()
        XCTAssertTrue(refusing.engine.alertSetupOwed, "the disarm's refusal owes the setup")
    }

    /// The limit, pinned (-45): turning the alerts off succeeds when only the test subscription's removal is refused,
    /// since that removal is not counted.
    func testOffSucceedsWhenOnlyTheTestSubscriptionsRemovalIsRefused() async throws {
        let enrollment = try await Item265Rig.verifiedEnrollment()
        let cloud = Item265Rig.cloud(enrollment: enrollment, saves: Item265Saves(), checks: Item265Checks())
        cloud.existingSubscriptionsForTesting = { [Self.tamper, Self.disarm, Self.test] }
        cloud.subscriptionRemovalForTesting = nil
        cloud.subscriptionDeleteSubmitForTesting = { operation in
            for id in operation.subscriptionIDsToDelete ?? [] {
                operation.perSubscriptionDeleteBlock?(id, id == CloudExfiltrator.testSubscriptionID
                    ? .failure(CKError(.permissionFailure)) : .success(()))
            }
            operation.modifySubscriptionsResultBlock?(.failure(CKError(.partialFailure, userInfo: [
                CKPartialErrorsByItemIDKey: [CloudExfiltrator.testSubscriptionID: CKError(.permissionFailure)]])))
        }
        let removed = await cloud.setCrossDeviceAlerts(false)
        XCTAssertTrue(removed, "the counted removals landed")
    }
}
