//
//  Item152AssetStallDeadlineTests.swift
//  MalinoisTests
//
//  BACKLOG 152's lead 2, item 145 step 17 (ADR 0003 amended). Every save attempt raced a fixed 20 s deadline, the
//  clip's CKAsset included, with no progress observed, so a clip that needs more than 20 s to send was cut off on
//  every attempt and every pass, and only its meta record and thumbnail reached iCloud (a 30 s Until clear clip is
//  tens of MB; a 10 Mbps uplink moves about 1.25 MB/s). Now a record carrying an asset races a stall deadline: the
//  20 s restart whenever CloudKit reports progress, within an overall cap; records without an asset keep the fixed
//  20 s. The operation is driven here through a seam at the operation level, since the Simulator has no container.
//  Written before the change, red at that commit (against compile-only stubs).
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item152AssetStallDeadlineTests: XCTestCase {

    // Set in setUp and removed in tearDown, which XCTest runs without main-actor isolation (item 97).
    nonisolated(unsafe) private var directory = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem152Stall")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MalinoisItem152Stall-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        CloudExfiltrator.deadlineScaleForTesting = 1
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Helpers

    private struct Rig {
        let cloud: CloudExfiltrator
        let policy: CloudEnrollment
        let event: Event
        let media: URL
    }

    /// A verified installation on "account-A", with a registered incident and a small media file for it.
    private func rig() async throws -> Rig {
        let policy = CloudEnrollment(file: directory.appendingPathComponent("enrollment.json"), authenticate: { _ in true })
        let cloud = CloudExfiltrator(enrollment: policy)
        cloud.accountIdentityForTesting = { "account-A" }
        let enrolled = await cloud.enrollCloudAccess().granted
        try XCTSkipUnless(enrolled, "the enrollment could not be written")
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        policy.registerLocalEvent(event)
        let media = directory.appendingPathComponent("clip.mov")
        try Data(repeating: 0x4D, count: 4096).write(to: media)
        return Rig(cloud: cloud, policy: policy, event: event, media: media)
    }

    /// Waits for `condition`, yielding the main actor meanwhile (the runner notes a cancel from its own task, up to
    /// one tick after the save has returned).
    private func waitFor(_ condition: () -> Bool, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        return condition()
    }

    private func statusEvent() -> Event {
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [])
        event.stateChange = "armed"
        return event
    }

    /// Drives a save's operation as CloudKit would (the Simulator has no container): progress every `every` seconds
    /// until `silentAfter` (nil: never silent), finishing with success after `finishAfter` (nil: never), and noting when
    /// the save cancelled it. With `finishSmallRecordsAtOnce`, an operation without an asset finishes at once.
    private final class Runner: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled: [Date] = []
        private var submissions = 0
        private let every: TimeInterval
        private let silentAfter: TimeInterval?
        private let finishAfter: TimeInterval?
        private let finishSmallRecordsAtOnce: Bool

        init(every: TimeInterval, silentAfter: TimeInterval?, finishAfter: TimeInterval?, finishSmallRecordsAtOnce: Bool = true) {
            self.every = every
            self.silentAfter = silentAfter
            self.finishAfter = finishAfter
            self.finishSmallRecordsAtOnce = finishSmallRecordsAtOnce
        }

        var cancelledAt: [Date] { lock.withLock { cancelled } }
        var submitted: Int { lock.withLock { submissions } }

        func run(_ op: CKModifyRecordsOperation) {
            lock.withLock { submissions += 1 }
            let records = op.recordsToSave ?? []
            let finish = (finishSmallRecordsAtOnce && !CloudExfiltrator.carriesAsset(records)) ? 0 : finishAfter
            let began = Date()
            Task.detached { [self] in
                var progress = 0.0
                while !op.isCancelled {
                    let elapsed = Date().timeIntervalSince(began)
                    if let finish, elapsed >= finish {
                        for record in records { op.perRecordSaveBlock?(record.recordID, .success(record)) }
                        op.modifyRecordsResultBlock?(.success(()))
                        return
                    }
                    if silentAfter.map({ elapsed < $0 }) ?? true {
                        progress = min(progress + 0.01, 0.99)
                        for record in records { op.perRecordProgressBlock?(record, progress) }
                    }
                    try? await Task.sleep(nanoseconds: UInt64(every * 1_000_000_000))
                }
                lock.withLock { cancelled.append(Date()) }
            }
        }
    }

    // MARK: - The rule

    /// A photo or clip's record carries an asset, and so does a meta record with a thumbnail; a status record, or a
    /// meta record without one, does not.
    func testTheRuleTellsRecordsWithAnAssetApart() throws {
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        let media = directory.appendingPathComponent("still.jpg")
        try Data(repeating: 0x4A, count: 16).write(to: media)
        XCTAssertTrue(CloudExfiltrator.carriesAsset([CloudExfiltrator.makePhotoRecord(event, mediaURL: media, suffix: "photo-front")]))
        XCTAssertTrue(CloudExfiltrator.carriesAsset([CloudExfiltrator.makeMetaRecord(event, deviceName: "x", thumbnailURL: media)]),
                      "the thumbnail is an asset too")
        XCTAssertFalse(CloudExfiltrator.carriesAsset([CloudExfiltrator.makeMetaRecord(event, deviceName: "x", thumbnailURL: nil)]))
        XCTAssertFalse(CloudExfiltrator.carriesAsset([CloudExfiltrator.makeStateRecord(event, kind: "armed", deviceName: "x")]))
        XCTAssertFalse(CloudExfiltrator.carriesAsset([]))
    }

    /// The production numbers: a 20 s stall, a 10-minute cap for an asset.
    func testTheProductionDeadlines() {
        XCTAssertEqual(CloudExfiltrator.saveAttemptDeadline, 20)
        XCTAssertEqual(CloudExfiltrator.assetSaveCap, 600)
    }

    // MARK: - The stall deadline

    /// Progress keeps an asset's save alive past the stall: a clip that keeps moving lands. By the shipped times, a hundredth of each: the
    /// 20 s are 0.2 s and the ten minutes 6 s. With one of them in the other's place, a clip that needs more than 20 seconds would never
    /// reach iCloud (BACKLOG 290, the audit's 195).
    func testProgressKeepsAnAssetSaveAlive() async throws {
        let rig = try await rig()
        CloudExfiltrator.deadlineScaleForTesting = 0.01
        let runner = Runner(every: 0.05, silentAfter: nil, finishAfter: 0.6)   // three stalls' worth of progress
        rig.cloud.submitForTesting = runner.run
        let outcome = await rig.cloud.exfiltrate(rig.event, fullMediaURL: rig.media)
        XCTAssertEqual(outcome.syncState, .synced, "the clip landed after 0.6 s of progress")
        XCTAssertTrue(runner.cancelledAt.isEmpty, "nothing was cut off")
        XCTAssertEqual(runner.submitted, 2, "the meta record and the photo record, one attempt each")
    }

    /// Silence past the stall still cancels the attempt as a network-class failure, as the fixed deadline did: the
    /// attempt is retried, and the sweep hears a transient failure. Half a second passes before the second try and a second before the
    /// third: at once, a network that is gone for a moment would use up all three (BACKLOG 290, the audit's 198).
    func testSilencePastTheStallCancelsTheAttemptAsTransient() async throws {
        let rig = try await rig()
        rig.cloud.saveDeadlinesForTesting = (stall: 0.2, assetCap: 5)
        let runner = Runner(every: 0.05, silentAfter: 0.1, finishAfter: nil)   // progress for 0.1 s, then nothing
        rig.cloud.submitForTesting = runner.run
        let began = Date()
        let outcome = await rig.cloud.exfiltrate(rig.event, fullMediaURL: rig.media)
        XCTAssertEqual(outcome.syncState, .pending, "the meta landed; the clip waits for the sweep")
        let threeCancels = await waitFor({ runner.cancelledAt.count == 3 }, timeout: 2)
        XCTAssertTrue(threeCancels, "each attempt cancelled past the stall: \(runner.cancelledAt.count)")
        let first = try XCTUnwrap(runner.cancelledAt.first)
        XCTAssertGreaterThan(first.timeIntervalSince(began), 0.15, "after the stall, not before")
        XCTAssertLessThan(first.timeIntervalSince(began), 1.0, "and not long after")
        // A try is cut off about 0.3 s after it began.
        let between = zip(runner.cancelledAt.dropFirst(), runner.cancelledAt).map { $0.timeIntervalSince($1) }
        XCTAssertGreaterThan(between.first ?? 0, 0.6, "half a second's wait before the second: \(between)")
        XCTAssertGreaterThan(between.last ?? 0, 1.1, "a second's before the third: \(between)")
        XCTAssertEqual(rig.cloud.lastTransientFailure, .init(retryAfter: nil), "network-class, for the sweep")
    }

    /// The cap bounds the whole wait: progress that never ends is cut off at the cap, not at the stall.
    func testTheCapEndsAnAssetSaveThatNeverFinishes() async throws {
        let rig = try await rig()
        rig.cloud.saveDeadlinesForTesting = (stall: 0.2, assetCap: 0.5)
        let runner = Runner(every: 0.05, silentAfter: nil, finishAfter: nil)   // progress for ever
        rig.cloud.submitForTesting = runner.run
        let began = Date()
        let outcome = await rig.cloud.exfiltrate(rig.event, fullMediaURL: rig.media)
        XCTAssertEqual(outcome.syncState, .pending)
        let threeCancels = await waitFor({ runner.cancelledAt.count == 3 }, timeout: 2)
        XCTAssertTrue(threeCancels, "each attempt cancelled at the cap: \(runner.cancelledAt.count)")
        let first = try XCTUnwrap(runner.cancelledAt.first)
        XCTAssertGreaterThan(first.timeIntervalSince(began), 0.45, "the cap, not the stall")
        XCTAssertLessThan(first.timeIntervalSince(began), 1.5)
    }

    /// A record without an asset keeps the fixed deadline: progress, if any, does not extend it.
    func testASmallRecordKeepsTheFixedDeadline() async throws {
        let rig = try await rig()
        rig.cloud.saveDeadlinesForTesting = (stall: 0.2, assetCap: 5)
        let runner = Runner(every: 0.05, silentAfter: nil, finishAfter: nil, finishSmallRecordsAtOnce: false)
        rig.cloud.submitForTesting = runner.run
        let event = statusEvent()
        rig.policy.registerLocalEvent(event)
        let began = Date()
        let landed = await rig.cloud.pushStateChange(event)
        XCTAssertFalse(landed)
        let threeCancels = await waitFor({ runner.cancelledAt.count == 3 }, timeout: 2)
        XCTAssertTrue(threeCancels, "each attempt cancelled at the fixed deadline: \(runner.cancelledAt.count)")
        let first = try XCTUnwrap(runner.cancelledAt.first)
        XCTAssertLessThan(first.timeIntervalSince(began), 0.45, "the fixed deadline: progress did not extend it")
    }

    // MARK: - What comes back slowly (BACKLOG 290, the audit's 191 and 193)

    /// On a slow connection the owner opens the Event Log and downloads a clip. Each entry and each part of the clip comes before the time
    /// limit is up, and all of it takes longer than that: nothing is cut off. A limit on the whole would cut off the same page and the
    /// same clip at every try, and what is in iCloud could not be had there.
    func testWhatStillArrivesFromICloudIsNotCutOff() async throws {
        let rig = try await rig()
        let cloud = rig.cloud, event = rig.event.id
        cloud.readDeadlineForTesting = 0.4
        let entries = (0..<7).map { _ in CloudExfiltrator.makeStateRecord(statusEvent(), kind: "armed", deviceName: "Kitchen iPhone") }
        let clip = CloudExfiltrator.makePhotoRecord(rig.event, mediaURL: rig.media, suffix: "photo-front")
        cloud.readSubmitForTesting = { operation in
            if let page = operation as? CKQueryOperation {
                let slow = page.query?.recordType == CloudExfiltrator.stateRecordTypeV2
                Task {
                    for entry in slow ? entries : [] {
                        try? await Task.sleep(for: .milliseconds(100))
                        page.recordMatchedBlock?(entry.recordID, .success(entry))
                    }
                    page.queryResultBlock?(.success(nil))
                }
            }
            if let download = operation as? CKFetchRecordsOperation {
                Task {
                    for part in 1...7 {
                        try? await Task.sleep(for: .milliseconds(100))
                        download.perRecordProgressBlock?(clip.recordID, Double(part) / 8)
                    }
                    download.perRecordResultBlock?(clip.recordID, .success(clip))
                    download.fetchRecordsResultBlock?(.success(()))
                }
            }
        }
        let download = Task { @MainActor in await cloud.fetchFullMedia(for: event)?.media.map(\.camera) }
        let read = await cloud.fetchRecentEventsReporting()
        XCTAssertEqual(read.events.count, 7, "every entry of the page")
        XCTAssertTrue(read.complete, "read to the end")
        let cameras = await download.value
        XCTAssertEqual(cameras, ["front"], "the clip")
    }

    // MARK: - A save that ends without a word (BACKLOG 290, the audit's 10)

    /// iCloud ends an upload as a success and says nothing of what was in it, as on 2026-08-28 on an iPhone in Airplane Mode: neither the
    /// record nor, the second time, the photo has arrived. Read as arrived, it would say "synced" in the log and never be sent again,
    /// and the owner's other devices would hear nothing of it (BACKLOG 290, the audit's 10).
    func testASaveThatEndsWithoutAWordOnItsRecordHasNotLanded() async throws {
        let rig = try await rig()
        let icloud = ICloudStandIn()
        icloud.serve(rig.cloud)
        icloud.answer = { _ in .endsWithoutAWord }
        let nothing = await rig.cloud.exfiltrate(rig.event, fullMediaURL: nil)
        XCTAssertEqual(nothing.syncState, .localOnly, "its record has not arrived")
        XCTAssertEqual(nothing.metaFailureWasInterference, false, "which is no sign of a blocked connection either")

        let second = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        rig.policy.registerLocalEvent(second)
        icloud.answer = { operation in
            let records = (operation as? CKModifyRecordsOperation)?.recordsToSave ?? []
            return CloudExfiltrator.carriesAsset(records) ? .endsWithoutAWord : .does
        }
        let half = await rig.cloud.exfiltrate(second, fullMediaURL: rig.media)
        XCTAssertEqual(icloud.records.map(\.recordType), [CloudExfiltrator.metaRecordTypeV2], "a control: its record is there, its photo isn't")
        XCTAssertEqual(half.syncState, .pending, "its photo is still to be sent")
    }
}
