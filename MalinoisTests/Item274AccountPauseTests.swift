//
//  Item274AccountPauseTests.swift
//  MalinoisTests
//
//  BACKLOG item 274, in 1.16's feature 1 (docs/design/home-icloud-pulls.md, part 1; the owner's rulings of 2026-12-12:
//  "as you recommend, wording approved"). Apple's headers ask an app to send no CloudKit operation while iOS says the
//  account is "temporarily unavailable" (status 4) or an operation answers error 36, and to retry once the status is
//  "available". This file's first part is the Apple Watch's rule: the watch app, each time it opens, read the account
//  status and then listed the alert subscriptions whatever the answer; now, on that answer or on error 36, it skips the
//  listing and its screen says the approved words, "iCloud needs attention - check iCloud in iOS Settings", in its
//  headline and detail. Written before the change, red at that commit (against compile-only stubs).
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item274AccountPauseTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem274")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The Apple Watch

    /// iOS's "temporarily unavailable" reads as an account that needs attention; the other answers as before.
    func testTheWatchReadsTemporarilyUnavailableAsNeedingAttention() {
        XCTAssertEqual(WatchCloudCheck.account(fromStatus: .temporarilyUnavailable), .needsAttention)
        XCTAssertEqual(WatchCloudCheck.account(fromStatus: .available), .available, "a control")
        XCTAssertEqual(WatchCloudCheck.account(fromStatus: .noAccount), .unavailable, "a control")
        XCTAssertEqual(WatchCloudCheck.account(fromStatus: .restricted), .unavailable, "a control")
        XCTAssertEqual(WatchCloudCheck.account(fromStatus: .couldNotDetermine), .unknown, "a control")
        XCTAssertEqual(WatchCloudCheck.account(fromStatus: nil), .unknown, "no answer: a control")
    }

    /// While the account needs attention the watch lists no subscription: it sends iCloud nothing more.
    func testTheWatchSkipsTheListingWhileTheAccountNeedsAttention() async {
        let listed = TestFlag()
        let checked = await WatchCloudCheck.run(account: { .needsAttention }, subscriptions: {
            listed.value = true
            return .found
        })
        XCTAssertFalse(listed.value, "no listing sent")
        XCTAssertEqual(checked.account, .needsAttention)
        XCTAssertEqual(checked.subscriptions, .paused)
    }

    /// The listing answered with error 36, nested in a partial failure too: the same state.
    func testErrorThirtySixOnTheListingShowsTheSameState() async {
        XCTAssertEqual(WatchCloudCheck.subscriptions(failedWith: CKError(.accountTemporarilyUnavailable)), .paused)
        let nested = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey:
            ["malinois-tamper-meta-v2-sub": CKError(.accountTemporarilyUnavailable)]])
        XCTAssertEqual(WatchCloudCheck.subscriptions(failedWith: nested), .paused)
        let network = CKError(.networkFailure)
        XCTAssertEqual(WatchCloudCheck.subscriptions(failedWith: network), .unreadable(network.localizedDescription),
                       "another failure: a control")
        let checked = await WatchCloudCheck.run(account: { .available }, subscriptions: { .paused })
        XCTAssertEqual(checked.account, .needsAttention, "the listing's error 36 shows the account's state")
        XCTAssertEqual(checked.subscriptions, .paused)
    }

    /// An ordinary account lists the subscriptions, as before: a control.
    func testAnAvailableAccountListsTheSubscriptions() async {
        let listed = TestFlag()
        let checked = await WatchCloudCheck.run(account: { .available }, subscriptions: {
            listed.value = true
            return .found
        })
        XCTAssertTrue(listed.value)
        XCTAssertEqual(checked.account, .available)
        XCTAssertEqual(checked.subscriptions, .found)
    }

    /// The watch's screen says the approved words, in its headline and its detail, and its lines say so.
    func testTheWatchScreenSaysTheApprovedWords() {
        let status = WatchAlertStatus.describe(.init(registration: .registered, account: .needsAttention,
                                                     notifications: .allowed, subscriptions: .paused))
        XCTAssertEqual(status.headline, "iCloud needs attention")
        XCTAssertEqual(status.detail, "Check iCloud in iOS Settings.")
        XCTAssertTrue(status.lines.contains("iCloud: needs attention"), "\(status.lines)")
        XCTAssertTrue(status.lines.contains("Alert subscription: couldn't check"), "\(status.lines)")
    }
}
