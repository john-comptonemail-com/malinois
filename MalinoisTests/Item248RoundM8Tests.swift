//
//  Item248RoundM8Tests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round m8 (the owner, 2026-11-21: "a"): the look at round m7 by gpt6.2-astra (its report names
//  itself GPT-6), answered by the owner's rule. A status check begun before a lookup named another account stays set
//  aside though a later lookup's "no account" has cleared that name (GPT-6-m7.7, round m7's own); and an older "no
//  account" that comes while the newer check still waits changes nothing, the lease staying good (a guard, m7.3).
//  Written before the change: the first is red at that commit; the guard passes on both sides. iOS's answers come
//  through the status seam, which takes the same ordering as iOS's own. Round m10 (the look at round m9): both record
//  every state the account takes, so a set-aside answer shown and put back at once still fails them (GPT-6-m9.1).
//

import XCTest
import CloudKit
import Combine
@testable import Malinois

@MainActor
final class Item248RoundM8Tests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248M8")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Another account named, then a lookup that fails (GPT-6-m7.7)

    /// A status check for account-a waits; a lookup names account-b, and a later one fails with an error iCloud does not
    /// classify, read as no account, which clears the name. Account-a's late answer is still set aside: it is older than
    /// account-b's naming. Red: with no account named any more, round m7's rule applied it, and iCloud read as an error.
    func testAStatusAnswerBegunBeforeAnotherAccountWasNamedStaysSetAsideThoughALookupThenFails() async throws {
        let cloud = try await makeCloud()
        _ = await cloud.userRecordName()   // account-a named
        let status = Gate()
        let checks = Counter()
        cloud.accountStatusAnswerForTesting = {
            checks.count += 1
            guard checks.count == 1 else { return .available }   // since 1.16, the fresh check after it is set aside
            await status.wait()
            return .temporarilyUnavailable   // account-a's answer, late
        }
        let checking = Task { await cloud.refreshAccountState() }
        let asked = await waitUntil(timeout: 3) { status.waiting }
        XCTAssertTrue(asked, "the status check waits on iOS")
        cloud.accountIdentityForTesting = { "account-b" }
        _ = await cloud.userRecordName()   // another account named meanwhile
        cloud.accountIdentityForTesting = { throw CKError(.internalError) }   // not classified: read as no account
        _ = await cloud.userRecordName()
        let shown = record(cloud)
        status.open()
        await checking.value
        let fresh = await waitUntil(timeout: 3) { checks.count >= 2 }   // since 1.16 (ADR 0116; astra-d10)
        XCTAssertTrue(fresh, "an answer set aside is followed by a fresh check")
        XCTAssertTrue(cloud.accountState.isReady, "account-a's late answer is set aside: \(cloud.accountState)")
        XCTAssertTrue(shown.states.allSatisfy(\.isReady), "account-a's late answer never shown: \(shown.states)")
    }

    // MARK: - An older answer while the newer check waits (guard, GPT-6-m7.3)

    /// Guard: two status checks overlap, and the older one's "no account" comes while the newer one still waits on iOS.
    /// It changes nothing: the account stays available and a lease taken before stays good. Then the newer answer is
    /// applied. A rule that took the newest answered check would apply the older one here and void the lease.
    func testAnOlderNoAccountThatComesWhileTheNewerCheckWaitsChangesNothing() async throws {
        let cloud = try await makeCloud()
        let taken = await cloud.acquireCloudLease()
        let lease = try XCTUnwrap(taken, "a lease for the verified account")
        let older = Gate()
        let newer = Gate()
        let asked = Counter()
        cloud.accountStatusAnswerForTesting = {
            asked.count += 1
            if asked.count == 1 {
                await older.wait()
                return .noAccount
            }
            await newer.wait()
            return .restricted
        }
        let first = Task { await cloud.refreshAccountState() }
        let olderAsked = await waitUntil(timeout: 3) { older.waiting }
        XCTAssertTrue(olderAsked, "the older check waits on iOS")
        let second = Task { await cloud.refreshAccountState() }
        let newerAsked = await waitUntil(timeout: 3) { newer.waiting }
        XCTAssertTrue(newerAsked, "the newer check waits on iOS")
        let shown = record(cloud)
        older.open()
        await first.value
        XCTAssertTrue(cloud.accountState.isReady, "the older no account changes nothing: \(cloud.accountState)")
        XCTAssertFalse(shown.states.contains(.noAccount), "the older no account never shown: \(shown.states)")
        XCTAssertTrue(cloud.enrollment.isCurrent(lease), "the lease taken before stays good")
        newer.open()
        await second.value
        XCTAssertEqual(cloud.accountState, .restricted, "the newer answer, when it comes")
    }

    // MARK: - Rigs and waits

    private final class Counter { var count = 0 }

    /// Every state the account takes after `record` is called, not only the last one a test reads: a state set and then
    /// put back before the read is still seen (GPT-6-m8.2, m9.1). The subscription ends with the recorder.
    private final class Shown {
        var states: [CloudExfiltrator.AccountState] = []
        var subscription: AnyCancellable?
    }

    private func record(_ cloud: CloudExfiltrator) -> Shown {
        let shown = Shown()
        shown.subscription = cloud.$accountState.dropFirst().sink { [weak shown] in shown?.states.append($0) }
        return shown
    }

    /// An installation verified for "account-a", with iCloud's identity answered at once and iOS's status left to each
    /// test's seam.
    private func makeCloud() async throws -> CloudExfiltrator {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        let verified = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
        XCTAssertTrue(verified, "a verified installation")
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        // Available from iOS's answer first: since 1.16 a lookup no longer sets it (ADR 0116).
        cloud.accountStatusForTesting = .available
        await cloud.refreshAccountState()
        cloud.accountStatusForTesting = nil
        cloud.readSubmitForTesting = { _ in }
        cloud.readDeadlineForTesting = 0.2
        return cloud
    }

    /// Holds a stand-in's answers until the test opens it: every caller's (the checklist's "a test's gate holds every
    /// waiter").
    private final class Gate: @unchecked Sendable {
        private var continuations: [CheckedContinuation<Void, Never>] = []
        private(set) var waiting = false
        private var opened = false

        @MainActor func wait() async {
            guard !opened else { return }
            waiting = true
            await withCheckedContinuation { self.continuations.append($0) }
        }

        @MainActor func open() {
            opened = true
            let held = continuations
            continuations.removeAll()
            held.forEach { $0.resume() }
        }
    }

    /// Async tests wait by suspending (round k's rule): a run-loop wait inside one lets no main-actor work run.
    @discardableResult
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
}
