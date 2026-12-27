//
//  Item248RoundM7Tests.swift
//  MalinoisTests
//
//  BACKLOG item 252, round m7 (the owner, 2026-11-21: "a"): the look at round m6 by gpt6.2-astra (its report names
//  itself GPT-6), answered by the owner's rule. iOS's account status is applied by the order of the checks: only the
//  newest check's answer stands, so an older one answering late does not overwrite it (GPT-6-m6.3), and a lookup's own
//  "no account" no longer sets aside the status check's same answer (m6.1); an answer begun before a lookup named
//  another account is still set aside (a guard). Written before the change, red at that commit; the guard passes on both
//  sides. iOS's answers come through the status seam, which takes the same ordering as iOS's own. A second guard, written
//  with the change: iOS's notice that the account changed sets aside a check begun before it (ADR 0104). Round m8 (the
//  look at round m7): the sign-out test reads the exact state (GPT-6-m7.2), and the notice's guard fixes its own order
//  and waits for a newer answer of its own (m7.4). Round m9 (the look at round m8): the four tests that an answer is set
//  aside run with no engine, whose launch work could put the state back before they read it, and record every state
//  the account takes, so an older answer shown and then replaced still fails them (GPT-6-m8.2).
//

import XCTest
import CloudKit
import Combine
@testable import Malinois

@MainActor
final class Item248RoundM7Tests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem248M7")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - A lookup's "no account" first (GPT-6-m6.1)

    /// Coming back after a sign-out, the sweep's lookup may answer "no account" before iOS's status check does: the status
    /// check's own "no account" is applied, and the arm check says iCloud isn't available. Red: the lookup replaced the
    /// identity generation, and the status check dropped its answer, so the old state stayed.
    func testAStatusChecksNoAccountIsAppliedThoughALookupsCameFirst() async throws {
        let (engine, cloud) = try await makeRig()
        _ = await cloud.userRecordName()   // the account named: available
        XCTAssertTrue(cloud.accountState.isReady, "available before the sign-out")
        let status = Gate()
        cloud.accountStatusAnswerForTesting = {
            await status.wait()
            return .noAccount
        }
        let checking = Task { await cloud.refreshAccountState() }
        let asked = await waitUntil(timeout: 3) { status.waiting }
        XCTAssertTrue(asked, "the status check waits on iOS")
        cloud.accountIdentityForTesting = { nil }   // signed out
        _ = await cloud.userRecordName()             // the lookup's "no account" comes first
        status.open()
        await checking.value
        XCTAssertTrue(ArmCheck.accountUnavailable(cloud.accountState), "the status check's no account: \(cloud.accountState)")
        // Exactly "no account", not an error, which the arm check words alike: only a confirmed absence hides a saved full
        // iCloud and reads as no account in Settings (GPT-6-m7.2).
        XCTAssertEqual(cloud.accountState, .noAccount)
        let lines = ArmCheck.lines(engine.armCheckInput).map(\.text)
        XCTAssertTrue(lines.contains(ArmCheck.iCloudUnavailableLine) || lines.contains(ArmCheck.iCloudUnavailableUnverifiedLine),
                      "the arm check says iCloud isn't available: \(lines)")
    }

    // MARK: - Two status checks at once (GPT-6-m6.3)

    /// Two status checks for the same account overlap: the newer one's "available" stands, though the older one answers
    /// an error after it. Red: the older answer was applied last, and iCloud read as unavailable.
    func testAnOlderStatusAnswerDoesNotOverwriteANewerOne() async throws {
        let cloud = try await makeCloud()
        let older = Gate()
        let asked = Counter()
        cloud.accountStatusAnswerForTesting = {
            asked.count += 1
            if asked.count == 1 {
                await older.wait()
                return .temporarilyUnavailable
            }
            return .available
        }
        let first = Task { await cloud.refreshAccountState() }
        let held = await waitUntil(timeout: 3) { older.waiting }
        XCTAssertTrue(held, "the older check waits on iOS")
        await cloud.refreshAccountState()   // the newer check answers at once
        XCTAssertTrue(cloud.accountState.isReady, "the newer answer: available")
        let shown = record(cloud)
        older.open()
        await first.value
        XCTAssertTrue(cloud.accountState.isReady, "the newer answer stands: \(cloud.accountState)")
        XCTAssertTrue(shown.states.allSatisfy(\.isReady), "the older answer never shown: \(shown.states)")
    }

    /// The same with the older check's error thrown, as iOS's deadline or a failed call gives it: the newer answer
    /// stands. Red: the older error was applied last. Written after the change, its red shown on the red code.
    func testAnOlderStatusErrorDoesNotOverwriteANewerAnswer() async throws {
        let cloud = try await makeCloud()
        let older = Gate()
        let asked = Counter()
        cloud.accountStatusAnswerForTesting = {
            asked.count += 1
            if asked.count == 1 {
                await older.wait()
                throw CKError(.networkFailure)
            }
            return .available
        }
        let first = Task { await cloud.refreshAccountState() }
        let held = await waitUntil(timeout: 3) { older.waiting }
        XCTAssertTrue(held, "the older check waits on iOS")
        await cloud.refreshAccountState()   // the newer check answers at once
        XCTAssertTrue(cloud.accountState.isReady, "the newer answer: available")
        let shown = record(cloud)
        older.open()
        await first.value
        XCTAssertTrue(cloud.accountState.isReady, "the newer answer stands: \(cloud.accountState)")
        XCTAssertTrue(shown.states.allSatisfy(\.isReady), "the older error never shown: \(shown.states)")
    }

    // MARK: - An answer begun before another account was named (guard)

    /// Guard: a status check begun before a lookup named another account is set aside when it answers "no account", as
    /// ADR 0039 has it: it is older than the account now named. Since 1.16 (ADR 0116) the lookup no longer makes the state
    /// "available" itself: the check it asks for, begun after the naming, answers, here "available".
    func testAStatusAnswerBegunBeforeAnotherAccountWasNamedIsSetAside() async throws {
        let cloud = try await makeCloud()
        _ = await cloud.userRecordName()   // account-a named
        let answers = StatusAnswers(at: nil)   // waiting until released (Item276CutBackTests)
        cloud.accountStatusAnswerForTesting = { try await answers.answer() }
        let checking = Task { await cloud.refreshAccountState() }
        let asked = await waitUntil(timeout: 3) { answers.holding == 1 }
        XCTAssertTrue(asked, "the status check waits on iOS")
        answers.next = .available   // the check the naming asks for, begun after it
        cloud.accountIdentityForTesting = { "account-b" }
        let shown = record(cloud)
        _ = await cloud.userRecordName()   // another account named meanwhile
        answers.release(first: true, with: .noAccount)
        await checking.value
        let answered = await waitUntil(timeout: 3) { cloud.accountState.isReady }
        XCTAssertTrue(answered, "the older no account is set aside: \(cloud.accountState)")
        XCTAssertFalse(shown.states.contains(.noAccount), "the older no account never shown: \(shown.states)")
    }

    // MARK: - iOS's notice before the newer check begins (guard)

    /// Guard, written with the change: a status check begun before iOS's notice that the account changed answers for the
    /// account as it was, and is set aside though its answer comes before the newer check the notice starts has begun
    /// (ADR 0104). The notice is delivered inside the stand-in, after the older answer has come and before it is
    /// handled, so nothing can run between: the newer check has not begun when the older answer meets the rule. Round
    /// m8: the order had been left to the main actor's queue, and with the notice's line taken out the test passed one
    /// run in eight (GPT-6-m7.4). The newer answer is one of its own, which the last check waits for.
    func testAStatusAnswerBegunBeforeTheAccountNoticeIsSetAside() async throws {
        let cloud = try await makeCloud()
        _ = await cloud.userRecordName()   // account-a named: available
        let older = Gate()
        let newer = Gate()
        let asked = Counter()
        cloud.accountStatusAnswerForTesting = { [weak cloud] in
            asked.count += 1
            if asked.count == 1 {
                await older.wait()
                cloud?.noteAccountChanged()   // iOS's notice: after the older answer came, before it is handled
                return .noAccount             // as it was before the sign-in
            }
            await newer.wait()
            return .restricted                // the newer answer, unlike the state before
        }
        let first = Task { await cloud.refreshAccountState() }
        let held = await waitUntil(timeout: 3) { older.waiting }
        XCTAssertTrue(held, "the older check waits on iOS")
        let shown = record(cloud)
        older.open()
        await first.value
        XCTAssertTrue(cloud.accountState.isReady, "the older no account is set aside: \(cloud.accountState)")
        // At least two: a second account notice meanwhile, which every test's cloud takes, starts one more (GPT-6-m9.2).
        let newerAsked = await waitUntil(timeout: 3) { asked.count >= 2 }
        XCTAssertTrue(newerAsked, "the notice's newer check has begun")
        newer.open()
        let applied = await waitUntil(timeout: 3) { cloud.accountState == .restricted }
        XCTAssertTrue(applied, "the newer check's answer is applied: \(cloud.accountState)")
        XCTAssertFalse(shown.states.contains(.noAccount), "the older no account never shown: \(shown.states)")
    }

    // MARK: - Rigs and waits

    private final class Counter { var count = 0 }

    /// Every state the account takes after `record` is called, not only the last one a test reads: a state set and then
    /// put back before the read is still seen (GPT-6-m8.2). The subscription ends with the recorder.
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
    /// test's seam, and no engine: an engine's launch work looks the account up, which writes the very state these tests
    /// read (round m9: GPT-6-m8.2).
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

    /// The same with a Pro engine, for the sign-out test, which reads the arm check.
    private func makeRig() async throws -> (MonitoringEngine, CloudExfiltrator) {
        let cloud = try await makeCloud()
        let settings = AppSettings(alarm: true)
        settings.notifyOtherDevices = true
        settings.cloudBackup = true
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(), cloud: cloud,
                                                          camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        return (engine, cloud)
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
