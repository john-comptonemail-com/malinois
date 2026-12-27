//
//  Item271PullToRefreshTests.swift
//  MalinoisTests
//
//  BACKLOG item 271's B (docs/design/home-reads.md, cut back by the owner's ruling (b) of 2026-12-13): pull to refresh
//  on Home. Home's middle part is one scroll view that can always be pulled down; the pull-down awaits Home's own pull
//  alone (gpt6.3-astra's t11), asks iOS's status without waiting for it, and restarts no reader (t8). Through the
//  engine and the real Home, iCloud's answers stood in. Written before the change, red at that commit (against a
//  compile-only stub that keeps today's behavior: no pull to refresh).
//

import CloudKit
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item271PullToRefreshTests: XCTestCase {

    private static let iPhone17Pro = CGSize(width: 402, height: 874)
    private static let shortPhone = CGSize(width: 375, height: 647)   // iPhone SE, below the status bar

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem271Refresh")
    }

    override func tearDown() {
        Heartbeat.otherDevicesReadIntervalForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The pull-down, through the engine

    /// The pull-down runs Home's own pull and asks iOS's status, and returns when the pull ends although iOS has not
    /// answered: the spinner follows Home's pull alone (t11). The stalled answer is let go at the end whatever happened,
    /// so a pull-down that waited for it fails here rather than hanging. Red: the stub did neither.
    func testThePullDownRunsHomesPullAndAsksIOSWithoutWaitingForIt() async throws {
        let p = try await phone()
        let answers = StatusAnswers(at: nil)   // iOS's answer waits, with no deadline under the test seam
        p.cloud.accountStatusForTesting = nil
        p.cloud.accountStatusAnswerForTesting = { try await answers.answer() }
        let asked = Limits(), ended = Limits()
        p.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            return ([], true)
        }
        let refresh = Task {
            await p.engine.refreshHome()
            ended.add(1)
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        while ended.limits.isEmpty && clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(ended.limits.isEmpty, "the spinner waited for iOS's answer")
        if !ended.limits.isEmpty {
            try await waitUntil("iOS asked") { answers.asked > 0 }
            XCTAssertGreaterThan(answers.holding, 0, "the pull-down ended before iOS answered")
        }
        answers.release(first: true, with: .available)
        await refresh.value
        XCTAssertEqual(asked.limits, [CloudExfiltrator.fetchPageSize], "Home's own pull")
    }

    /// A pull-down while one of Home's pulls runs ends at once, and that pull runs again when it ends (owed, as today).
    /// Red: nothing was owed, so the running pull did not run again.
    func testThePullDownWhileHomesPullRunsEndsAtOnceAndThatPullRunsAgain() async throws {
        let p = try await phone()
        let gate = Item265Gate()
        defer { gate.open() }
        let asked = Limits()
        p.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            await gate.wait()
            return ([], true)
        }
        let running = Task { await p.engine.pullForHome() }
        try await waitUntil("Home's pull running") { asked.limits.count == 1 }
        await p.engine.refreshHome()
        XCTAssertEqual(asked.limits.count, 1, "no second pull beside the running one")
        gate.open()
        await running.value
        XCTAssertEqual(asked.limits.count, 2, "the owed pull ran after the running one")
    }

    /// Offline, the pull-down reads nothing and ends at once; the pull it asked for is owed to the connection's return.
    /// Red: nothing was owed.
    func testThePullDownOfflineEndsAtOnceAndIsOwedToTheConnectionsReturn() async throws {
        let p = try await phone()
        let asked = Limits()
        p.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            return ([], true)
        }
        p.engine.simulateConnectivityForTesting(online: false)
        await p.engine.refreshHome()
        XCTAssertEqual(asked.limits, [], "offline: nothing read")
        p.engine.simulateConnectivityForTesting(online: true)
        await p.engine.pullForHomeIfOwed()   // what Home asks for at the connection's return
        XCTAssertTrue(asked.limits.contains(CloudExfiltrator.fetchPageSize), "the owed pull: \(asked.limits)")
    }

    /// A pull-down that fails while verified puts up the line; after iOS's account notice, unverified, it does not (task
    /// 1's rule). Red: the stub ran no pull.
    func testAFailedPullDownPutsUpTheLineOnlyWhileVerified() async throws {
        let p = try await phone()
        p.engine.requiresCloudLeaseForTesting = true
        p.engine.cloudFetchForTesting = { _ in ([], false) }
        await p.engine.refreshHome()
        XCTAssertEqual(p.engine.lastCloudPull?.complete, false, "verified: the line")
        p.cloud.accountIdentityForTesting = { throw CKError(.networkFailure) }
        p.cloud.noteAccountChanged()
        await p.engine.refreshHome()
        XCTAssertNil(p.engine.lastCloudPull, "unverified: no line")
    }

    // MARK: - The pull-down, on the real Home

    /// Home can be pulled down on a tall phone, where its content fits, and the pull-down runs Home's own pull. Red:
    /// Home had no scroll view there, and no pull to refresh.
    func testHomeCanBePulledDownOnATallPhoneAndThatRunsHomesPull() async throws {
        let rig = makeRig()
        await settle(rig)
        let asked = Limits()
        rig.engine.cloudFetchForTesting = { limit in
            asked.add(limit)
            await fakeFetchPause()
            return ([], true)
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active), in: Self.iPhone17Pro)
        defer { screen.close() }
        try await waitUntil("Home's pull as it appears") { asked.limits.count >= 1 }
        try await Task.sleep(for: .milliseconds(300))
        let before = asked.limits.count
        let scroll = try XCTUnwrap(Self.middle(in: screen.window), "Home has no scroll view to pull down")
        XCTAssertTrue(scroll.alwaysBounceVertical, "it can be pulled although its content fits")
        let control = try XCTUnwrap(scroll.refreshControl, "Home has no pull to refresh")
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        try await waitUntil("the pull-down's pull") { asked.limits.count > before }
        XCTAssertEqual(asked.limits.last, CloudExfiltrator.fetchPageSize, "Home's own pull")
    }

    /// The pull-down restarts no reader: a listed device's beats are not read again at once (t8). Coverage of the rule
    /// once the control exists. Red: no pull to refresh.
    func testThePullDownRestartsNoReader() async throws {
        Heartbeat.otherDevicesReadIntervalForTesting = 300   // the reader's next round outlasts the test
        let rig = makeRig()
        await settle(rig)
        rig.engine.cloudFetchForTesting = { _ in
            await fakeFetchPause()
            return ([], true)
        }
        rig.store.merge([mirrored("armed", from: "Office iPad", at: 100)])
        let reads = Limits()
        rig.engine.latestBeatFetchForTesting = { _ in
            reads.add(1)
            return .at(Date())
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active), in: Self.iPhone17Pro)
        defer { screen.close() }
        try await waitUntil("the reader's first round") { reads.limits.count >= 1 }
        try await Task.sleep(for: .milliseconds(300))
        let before = reads.limits.count
        let control = try XCTUnwrap(Self.middle(in: screen.window)?.refreshControl, "Home has no pull to refresh")
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(reads.limits.count, before, "the pull-down restarted no reader")
    }

    /// On an SE, Home can be pulled down with no device listed; with ten listed it is taller than the room, and can
    /// still be pulled down. Red: with nothing listed Home fitted the SE and had no scroll view.
    func testHomeOnAnSEWithNoneAndThenTenListedCanBePulledDown() async throws {
        let rig = makeRig()
        await settle(rig)
        rig.engine.cloudFetchForTesting = { _ in
            await fakeFetchPause()
            return ([], true)
        }
        rig.engine.latestBeatFetchForTesting = { _ in .at(Date()) }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active), in: Self.shortPhone)
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotNil(Self.middle(in: screen.window)?.refreshControl, "pullable with nothing listed")
        rig.store.merge((0..<10).map { mirrored("armed", from: "Device \($0)", at: 100 + TimeInterval($0)) })
        try await waitUntil("ten listed, taller than the room") {
            guard let scroll = Self.middle(in: screen.window) else { return false }
            return scroll.contentSize.height > scroll.bounds.height
        }
        let scroll = try XCTUnwrap(Self.middle(in: screen.window))
        XCTAssertNotNil(scroll.refreshControl, "still pullable")
        XCTAssertLessThan(scroll.convert(scroll.bounds, to: screen.window).maxY, Self.shortPhone.height - 40,
                          "the Event Log and Settings buttons stay below it, on screen")
    }

    // MARK: - The end look's round (gpt6.3-astra on c7dd0788, v1 to v4)

    /// A pull that stops (here one evidence match answers error 36) merges nothing: its batch is partial, and a partial
    /// batch could list a device whose interruption it did not read, with no line to say so (v1). The earlier clean
    /// outcome stands, as task 1's stop rule says. Red: the arm was merged and the stopped device listed.
    func testAStoppedPullListsNoDeviceItsBatchCouldNotEnd() async throws {
        let p = try await phone()
        CloudEnrollment.sharedForTesting = p.enrollment   // the one Home's list reads
        p.cloud.readSubmitForTesting = { ($0 as? CKQueryOperation)?.queryResultBlock?(.success(nil)) }
        await p.engine.pullForHome()
        let clean = try XCTUnwrap(p.engine.lastCloudPull)
        XCTAssertTrue(clean.complete, "a control: a clean pull first")
        let pair = armAndInterruption()
        p.cloud.readSubmitForTesting = { operation in
            guard let query = operation as? CKQueryOperation else { return }
            if query.query?.recordType == pair.stop.recordType {
                query.recordMatchedBlock?(pair.stop.recordID, .failure(CKError(.accountTemporarilyUnavailable)))
            }
            if query.query?.recordType == pair.arm.recordType { query.recordMatchedBlock?(pair.arm.recordID, .success(pair.arm)) }
            query.queryResultBlock?(.success(nil))
        }
        await p.engine.pullForHome()
        XCTAssertTrue(p.enrollment.verified)
        XCTAssertEqual(p.engine.lastCloudPull, clean, "a stop changes no outcome")
        XCTAssertEqual(Heartbeat.listedOnHome(p.store.events).map(\.session), [], "nothing of the stopped batch merged")
    }

    /// A pull reads the status entries before the evidence. The sender's sweep uploads an interruption before its arm,
    /// so when both land while the pull runs, an arm the pull sees comes with its interruption (v1). Here the
    /// interruption is in iCloud from the pull's second query on, the arm from its third. Red: the evidence was read
    /// first, before the interruption landed, and the arm after: a clean pull listed the stopped device.
    func testAPullReadsTheStatusEntriesBeforeTheEvidence() async throws {
        let p = try await phone()
        CloudEnrollment.sharedForTesting = p.enrollment
        let pair = armAndInterruption()
        let queries = Limits()
        p.cloud.readSubmitForTesting = { operation in
            guard let query = operation as? CKQueryOperation else { return }
            queries.add(1)
            let landed = queries.limits.count
            if query.query?.recordType == pair.stop.recordType, landed >= 2 {
                query.recordMatchedBlock?(pair.stop.recordID, .success(pair.stop))
            }
            if query.query?.recordType == pair.arm.recordType, landed >= 3 {
                query.recordMatchedBlock?(pair.arm.recordID, .success(pair.arm))
            }
            query.queryResultBlock?(.success(nil))
        }
        await p.engine.pullForHome()
        XCTAssertEqual(queries.limits.count, 4, "the four queries")
        XCTAssertEqual(p.engine.lastCloudPull?.complete, true)
        XCTAssertEqual(Heartbeat.listedOnHome(p.store.events).map(\.session), [], "no arm without its interruption")
    }

    /// The real control: the spinner runs while Home's pull runs, iOS's status is asked at once, and the spinner ends
    /// when the pull ends although iOS has not answered (v3: catches the spinner ending early, the status check after
    /// the pull, and a gesture that skips it). Coverage.
    func testThePullDownsSpinnerFollowsHomesPullAndAsksIOSAtOnce() async throws {
        let rig = makeRig()
        await settle(rig)
        rig.engine.cloudFetchForTesting = { _ in
            await fakeFetchPause()
            return ([], true)
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active), in: Self.iPhone17Pro)
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(500))   // Home's own pull and status check as it appears
        let held = StatusAnswers(at: nil)
        defer { held.release(first: true, with: .available) }
        rig.cloud.accountStatusForTesting = nil
        rig.cloud.accountStatusAnswerForTesting = { try await held.answer() }
        let gate = Item265Gate()
        defer { gate.open() }
        let fetches = Limits()
        rig.engine.cloudFetchForTesting = { limit in
            fetches.add(limit)
            await gate.wait()
            return ([], true)
        }
        let control = try XCTUnwrap(Self.middle(in: screen.window)?.refreshControl, "Home has no pull to refresh")
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        try await waitUntil("Home's pull and iOS's status both asked") { fetches.limits.count == 1 && held.asked > 0 }
        XCTAssertTrue(control.isRefreshing, "the spinner runs while Home's pull runs")
        gate.open()
        try await waitUntil("the spinner ends with Home's pull") { !control.isRefreshing }
        XCTAssertGreaterThan(held.holding, 0, "it ended although iOS had not answered")
    }

    /// Home's middle part is centred when it fits; with ten devices listed it is taller than the room and its end can
    /// be scrolled to; with the ten disarmed it fits, centred, again (v4). Red: Home did not report where its middle
    /// part is laid out (the layout itself was centred).
    func testHomeIsCentredWhenItFitsAndItsEndReachableWhenItDoesNot() async throws {
        let rig = makeRig()
        await settle(rig)
        rig.engine.cloudFetchForTesting = { _ in
            await fakeFetchPause()
            return ([], true)
        }
        rig.engine.latestBeatFetchForTesting = { _ in .at(Date()) }
        let recorder = OnScreenRecorder()
        let screen = try layOut(home(rig).environment(\.scenePhase, .active).environment(\.onScreenRecorder, recorder),
                                in: Self.iPhone17Pro)
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(400))
        try assertCentred(recorder, in: screen.window, "nothing listed")
        rig.store.merge((0..<10).map { mirrored("armed", from: "Device \($0)", at: 100 + TimeInterval($0)) })
        try await waitUntil("ten listed, taller than the room") {
            guard let scroll = Self.middle(in: screen.window) else { return false }
            return scroll.contentSize.height > scroll.bounds.height + 1
        }
        let scroll = try XCTUnwrap(Self.middle(in: screen.window))
        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
        try await Task.sleep(for: .milliseconds(200))
        let part = try XCTUnwrap(recorder.frames[Self.middlePart], "Home does not report its middle part")
        XCTAssertEqual(part.maxY, scroll.convert(scroll.bounds, to: screen.window).maxY, accuracy: 1, "its end reachable")
        scroll.setContentOffset(.zero, animated: false)
        rig.store.merge((0..<10).map { mirrored("disarmed", from: "Device \($0)", at: 200 + TimeInterval($0)) })
        try await waitUntil("none listed, it fits again") {
            guard let scroll = Self.middle(in: screen.window) else { return false }
            return scroll.contentSize.height <= scroll.bounds.height + 1
        }
        try await Task.sleep(for: .milliseconds(200))
        try assertCentred(recorder, in: screen.window, "the ten disarmed")
    }

    // MARK: - The follow-up look's checks (gpt6.3-astra on 913a8d9b, w3 to w5): they pass, and each fails under the
    // mutation it names.

    /// Both records land after the pull's first query, the interruption and then the arm: the status read first sees
    /// neither, so no arm comes without its interruption, and the next pull brings both and lists nothing (w5's M1).
    /// Coverage.
    func testBothRecordsLandingAfterTheFirstQueryListNothing() async throws {
        let p = try await phone()
        CloudEnrollment.sharedForTesting = p.enrollment
        let pair = armAndInterruption()
        let queries = Limits()
        p.cloud.readSubmitForTesting = { operation in
            guard let query = operation as? CKQueryOperation else { return }
            queries.add(1)
            if queries.limits.count >= 2 {
                for record in [pair.stop, pair.arm] where query.query?.recordType == record.recordType {
                    query.recordMatchedBlock?(record.recordID, .success(record))
                }
            }
            query.queryResultBlock?(.success(nil))
        }
        await p.engine.pullForHome()
        XCTAssertEqual(queries.limits.count, 4)
        XCTAssertEqual(p.engine.lastCloudPull, CloudPullOutcome(complete: true, unreadable: 0))
        XCTAssertEqual(Heartbeat.listedOnHome(p.store.events).map(\.session), [], "no arm without its interruption")
        await p.engine.pullForHome()
        XCTAssertEqual(p.store.events.count, 2, "the next pull brings both")
        XCTAssertEqual(Heartbeat.listedOnHome(p.store.events).map(\.session), [])
    }

    /// The first pull ever, with no earlier outcome, stops: nothing of it is merged, the store stays empty and no
    /// outcome is shown; the next pull, finishing, brings both records and lists nothing (w5's M2). Coverage.
    func testAStoppedFirstPullMergesNothing() async throws {
        let p = try await phone()
        CloudEnrollment.sharedForTesting = p.enrollment
        let pair = armAndInterruption()
        XCTAssertNil(p.engine.lastCloudPull, "a control: no earlier outcome")
        XCTAssertTrue(p.store.events.isEmpty, "a control: an empty log")
        let stops = Limits()
        stops.add(1)
        p.cloud.readSubmitForTesting = { operation in
            guard let query = operation as? CKQueryOperation else { return }
            if query.query?.recordType == pair.arm.recordType { query.recordMatchedBlock?(pair.arm.recordID, .success(pair.arm)) }
            if query.query?.recordType == pair.stop.recordType {
                let answer: Result<CKRecord, Error> = stops.limits.isEmpty
                    ? .success(pair.stop) : .failure(CKError(.accountTemporarilyUnavailable))
                query.recordMatchedBlock?(pair.stop.recordID, answer)
            }
            query.queryResultBlock?(.success(nil))
        }
        await p.engine.pullForHome()
        XCTAssertTrue(p.enrollment.verified)
        XCTAssertNil(p.engine.lastCloudPull, "a stop shows no outcome")
        XCTAssertTrue(p.store.events.isEmpty, "nothing of the stopped batch merged")
        stops.removeAll()
        await p.engine.pullForHome()
        XCTAssertEqual(p.store.events.count, 2)
        XCTAssertEqual(Heartbeat.listedOnHome(p.store.events).map(\.session), [])
    }

    /// The real control's spinner still runs well into a slow Home pull, and into a Home pull owed meanwhile, and ends
    /// only when the last one ends, iOS's status still unanswered (w3: catches a handler that returns after a fixed
    /// time). Coverage.
    func testThePullDownsSpinnerRunsThroughASlowPullAndOneOwed() async throws {
        let rig = makeRig()
        await settle(rig)
        rig.engine.cloudFetchForTesting = { _ in
            await fakeFetchPause()
            return ([], true)
        }
        let screen = try layOut(home(rig).environment(\.scenePhase, .active), in: Self.iPhone17Pro)
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(500))
        let held = StatusAnswers(at: nil)
        let first = Item265Gate(), second = Item265Gate()
        defer {
            first.open()
            second.open()
            held.release(first: true, with: .available)
        }
        rig.cloud.accountStatusForTesting = nil
        rig.cloud.accountStatusAnswerForTesting = { try await held.answer() }
        let fetches = Limits()
        rig.engine.cloudFetchForTesting = { limit in
            fetches.add(limit)
            if fetches.limits.count == 1 { await first.wait() } else { await second.wait() }
            return ([], true)
        }
        let control = try XCTUnwrap(Self.middle(in: screen.window)?.refreshControl, "Home has no pull to refresh")
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        try await waitUntil("the pull and iOS's status both asked") { first.waiting && held.holding > 0 }
        try await Task.sleep(for: .milliseconds(850))
        XCTAssertTrue(control.isRefreshing, "the spinner runs well into a slow pull")
        await rig.engine.pullForHome()   // asked for while the pull-down's runs: owed
        XCTAssertEqual(fetches.limits.count, 1)
        first.open()
        try await waitUntil("the owed pull begins") { second.waiting }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(control.isRefreshing, "the spinner runs through the owed pull")
        second.open()
        try await waitUntil("the spinner ends with the last pull") { !control.isRefreshing }
        XCTAssertEqual(fetches.limits.count, 2)
        XCTAssertGreaterThan(held.holding, 0, "although iOS has not answered")
    }

    /// With ten devices listed, Home shows all ten names, the last one can be scrolled into view and the end of the
    /// middle part reached; with the ten disarmed, from the bottom, it is centred again (w4: catches a list cut to nine
    /// rows). Coverage.
    func testHomeShowsAllTenListedDevicesAndTheLastCanBeReached() async throws {
        let rig = makeRig()
        await settle(rig)
        rig.engine.cloudFetchForTesting = { _ in
            await fakeFetchPause()
            return ([], true)
        }
        rig.engine.latestBeatFetchForTesting = { _ in .at(Date()) }
        let recorder = OnScreenRecorder()
        let screen = try layOut(home(rig).environment(\.scenePhase, .active).environment(\.onScreenRecorder, recorder),
                                in: Self.iPhone17Pro)
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(400))
        let names = (0..<10).map { "Device \($0)" }
        rig.store.merge(names.enumerated().map { mirrored("armed", from: $0.element, at: 100 + TimeInterval($0.offset)) })
        try await waitUntil("ten listed, taller than the room") {
            guard let scroll = Self.middle(in: screen.window) else { return false }
            return scroll.contentSize.height > scroll.bounds.height + 1
        }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(recorder.shown.filter { names.contains($0) }.sorted(), names, "all ten names shown")
        let scroll = try XCTUnwrap(Self.middle(in: screen.window))
        let room = scroll.convert(scroll.bounds, to: screen.window)
        let bottom = scroll.contentSize.height - scroll.bounds.height
        let last = try XCTUnwrap(recorder.frames[names[9]], "the tenth row reports no frame")
        scroll.setContentOffset(CGPoint(x: 0, y: min(bottom, max(0, last.midY - room.midY))), animated: false)
        try await Task.sleep(for: .milliseconds(300))
        let seen = try XCTUnwrap(recorder.frames[names[9]])
        XCTAssertGreaterThanOrEqual(seen.minY, room.minY - 1, "the tenth row in view")
        XCTAssertLessThanOrEqual(seen.maxY, room.maxY + 1, "the tenth row in view")
        scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        try await Task.sleep(for: .milliseconds(300))
        let part = try XCTUnwrap(recorder.frames[Self.middlePart])
        XCTAssertEqual(part.maxY, room.maxY, accuracy: 1, "the end reached")
        rig.store.merge(names.enumerated().map { mirrored("disarmed", from: $0.element, at: 200 + TimeInterval($0.offset)) })
        try await waitUntil("no row left") { recorder.shown.allSatisfy { !names.contains($0) } }
        try await Task.sleep(for: .milliseconds(500))
        try assertCentred(recorder, in: screen.window, "the ten disarmed, from the bottom")
    }

    // MARK: - Rigs and helpers

    private struct Rig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let cloud: CloudExfiltrator
        let entitlements: ProEntitlements
    }

    /// A Pro phone with a fresh store, as Home's round p tests build it: the pulls through the test seam need no lease.
    private func makeRig() -> Rig {
        let settings = AppSettings(alarm: true)
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let cloud = CloudExfiltrator()
        let store = EventStore()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        return Rig(engine: engine, store: store, settings: settings, cloud: cloud, entitlements: entitlements)
    }

    /// The engine's own launch work given 300 ms to end before a test counts Home's pulls.
    private func settle(_ rig: Rig) async {
        try? await waitUntil("the launch pull") { !rig.engine.cloudRestoreInProgress }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    /// A verified Pro phone (group 265's rig), its launch pull ended.
    private func phone() async throws -> Item265Phone {
        let phone = try await Item265Rig.phone()
        try await waitUntil("the launch's pull ended") {
            phone.engine.launchPullsEndedForTesting > 0 && !phone.engine.cloudRestoreInProgress
        }
        return phone
    }

    /// The key under which Home reports where its middle part is laid out (`reportedFrame`).
    private static let middlePart = "Home's middle part"

    /// Fails unless Home's middle part fits its scroll view with equal room above and below.
    private func assertCentred(_ recorder: OnScreenRecorder, in window: UIWindow, _ when: String) throws {
        let scroll = try XCTUnwrap(Self.middle(in: window), "no scroll view: \(when)")
        let room = scroll.convert(scroll.bounds, to: window)
        let part = try XCTUnwrap(recorder.frames[Self.middlePart], "Home does not report its middle part: \(when)")
        XCTAssertLessThanOrEqual(part.height, room.height + 1, "it fits: \(when)")
        XCTAssertEqual(part.minY - room.minY, room.maxY - part.maxY, accuracy: 2, "centred: \(when)")
    }

    /// Another device's arm, and its interruption five minutes later, as iCloud holds them: the status record and the
    /// evidence record, each with the device's identifier.
    private func armAndInterruption() -> (arm: CKRecord, stop: CKRecord) {
        let device = UUID()
        let start = Date().addingTimeInterval(-600)
        let arm = Event(startDate: start, endDate: start, triggeredSensors: [], cloudSyncState: .synced, stateChange: "armed")
        let armRecord = CloudExfiltrator.makeStateRecord(arm, kind: "armed", deviceName: "Office iPad", deviceID: device)
        let stopAt = start.addingTimeInterval(300)
        let stop = Event(startDate: stopAt, endDate: stopAt, triggeredSensors: [], cloudSyncState: .synced,
                         interrupted: true, interruptionCause: InterruptionCause.backgrounded.rawValue)
        let saved = DeviceIdentity.overrideForTesting
        DeviceIdentity.overrideForTesting = device
        defer { DeviceIdentity.overrideForTesting = saved }
        return (armRecord, CloudExfiltrator.makeMetaRecord(stop, deviceName: "Office iPad", thumbnailURL: nil))
    }

    /// Home as a test hosts it.
    private func home(_ rig: Rig) -> some View {
        HomeView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(rig.cloud)
            .environmentObject(rig.store).environmentObject(rig.entitlements)
    }

    /// A record mirrored from another device, `seconds` into a fixed day.
    private func mirrored(_ kind: String, from device: String, at seconds: TimeInterval) -> Event {
        let date = Date(timeIntervalSince1970: 1_790_000_000 + seconds)
        return Event(startDate: date, endDate: date, triggeredSensors: [], cloudSyncState: .synced, stateChange: kind,
                     sourceDevice: device)
    }

    /// A screen laid out in a window of `size` that stays up until `close()`.
    private struct Screen {
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V, in size: CGSize) throws -> Screen {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: view)
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        return Screen(host: host, window: window)
    }

    /// Home's middle part: the scroll view with a pull to refresh, else the tallest scroll view on screen.
    private static func middle(in window: UIWindow) -> UIScrollView? {
        window.layoutIfNeeded()
        var found: [UIScrollView] = []
        var pending: [UIView] = [window]
        while let next = pending.popLast() {
            pending.append(contentsOf: next.subviews)
            if let scroll = next as? UIScrollView, !scroll.isHidden, scroll.bounds.height > 0 { found.append(scroll) }
        }
        return found.first { $0.refreshControl != nil } ?? found.max { $0.bounds.height < $1.bounds.height }
    }

    /// Lets the main actor run until `condition` is true; after ten seconds, fails, naming what it waited for.
    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while !condition() {
            guard clock.now < deadline else { return XCTFail("waited ten seconds: \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Each stood-in read's limit, or each call, in order.
    @MainActor
    private final class Limits {
        private(set) var limits: [Int] = []
        func add(_ limit: Int) { limits.append(limit) }
        func removeAll() { limits.removeAll() }
    }
}
