//
//  Item265BeatOutageTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3, part 5(b) (docs/design/owner-told.md, sections 5 and 9; mythos-7; the looks' -13, -14, -30,
//  -31; P-2): beats that miss iCloud while a network shows. A beat counts when it was sent and failed with a network
//  showing, in the live armed session, for a network-class reason at the account lookup (an armed session this phone
//  bound to its verified account only) or at the save, or at its deadline; iCloud's own answers (a record confirmed, a
//  refusal, a throttle) end a run; anything else counts for nothing and ends nothing. The second counted beat in a row
//  writes a quiet entry, and the first beat to reach iCloud after it the end, with the length from the first counted
//  beat; part 4's cap and suspension rules apply. A beat's failed lookup notes no transient failure for the sweep (P-2).
//  Written before the change, red at that commit unless marked a control. The end look's -4 (time away before the
//  outage opens) came with its fix, red before it.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265BeatOutageTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Beat")
    }

    override func tearDown() {
        CloudExfiltrator.deadlineScaleForTesting = 1
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - What one beat met (the uploader)

    /// The account lookup's typed result has a case of its own for an account that is there but not ready, which a
    /// throttle no longer shares.
    func testTheLookupsTypedResultHasACaseOfItsOwnForAnAccountNotReady() {
        XCTAssertEqual(CloudExfiltrator.identityLookup(.failure(CKError(.accountTemporarilyUnavailable))), .notReady)
        XCTAssertNotEqual(CloudExfiltrator.identityLookup(.failure(CKError(.requestRateLimited))), .notReady)
    }

    /// A verified installation's uploader, the armed session `session` bound to its account unless `bound` is false.
    private func beatCloud(verified: Bool = true, bound: Bool = true) async throws -> (cloud: CloudExfiltrator, session: UUID) {
        let enrollment: CloudEnrollment
        if verified {
            enrollment = try await Item265Rig.verifiedEnrollment()
        } else {
            let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
                .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
            enrollment = CloudEnrollment(file: file, authenticate: { _ in true })
        }
        let session = UUID()
        if bound { enrollment.registerSession(session) }
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        return (cloud, session)
    }

    /// What a beat of `session` met when its two records got `answers`, in order (nil: no answer by the deadline).
    private func result(_ cloud: CloudExfiltrator, _ session: UUID,
                        _ answers: [Result<Void, Error>?]) async -> CloudExfiltrator.BeatResult {
        cloud.beatSaveForTesting = { records in
            var out: [String: Result<Void, Error>] = [:]
            for (record, answer) in zip(records, answers) {
                if let answer { out[record.recordID.recordName] = answer }
            }
            return out
        }
        return await cloud.pushBeatReporting(HeartbeatBeat(session: session, sequence: 1, deviceName: "Item 265",
                                                           batteryLevel: 0.5, charging: true))
    }

    private static let confirmed: Result<Void, Error> = .success(())
    private static func failed(_ code: CKError.Code) -> Result<Void, Error> { .failure(CKError(code)) }

    /// The beat's two records are read one by one, at the deadline too: one confirmed lands it; a refusal or a throttle
    /// is iCloud's answer, a full iCloud's named; the network class and the deadline miss it; a save CloudKit never
    /// confirmed, an account not ready and the app's own gates count for nothing.
    func testABeatsTwoRecordsAreReadOneByOne() async throws {
        let (cloud, session) = try await beatCloud()
        let cases: [([Result<Void, Error>?], CloudExfiltrator.BeatResult, String)] = [
            ([Self.confirmed, Self.confirmed], .landed, "both confirmed"),
            ([Self.confirmed, Self.failed(.networkFailure)], .landed, "one record landed"),
            ([nil, Self.confirmed], .landed, "one confirmed by the deadline"),
            ([Self.failed(.networkFailure), Self.failed(.networkUnavailable)], .missed, "the network class"),
            ([nil, nil], .missed, "the deadline"),
            ([Self.failed(.quotaExceeded), Self.failed(.networkFailure)], .answered(quota: true), "a full iCloud"),
            ([Self.failed(.serverRejectedRequest), nil], .answered(quota: false), "a refusal"),
            ([Self.failed(.permissionFailure), Self.failed(.permissionFailure)], .answered(quota: false), "a refusal"),
            ([Self.failed(.requestRateLimited), Self.failed(.requestRateLimited)], .answered(quota: false), "a throttle"),
            ([Self.failed(.internalError), Self.failed(.internalError)], .nothing, "a save CloudKit never confirmed"),
            ([Self.failed(.accountTemporarilyUnavailable), Self.failed(.accountTemporarilyUnavailable)], .nothing,
             "an account not ready at the save"),
            ([Self.failed(.notAuthenticated), Self.failed(.notAuthenticated)], .nothing, "the app's own gates"),
        ]
        for (answers, expected, why) in cases {
            let met = await result(cloud, session, answers)
            XCTAssertEqual(met, expected, why)
        }
    }

    /// A failed lookup counts by its typed result: the network class misses iCloud (the armed session bound to the
    /// verified account), a throttle is iCloud's answer, an account not ready and no account count for nothing.
    func testABeatsFailedLookupCountsByItsTypedResult() async throws {
        let (cloud, session) = try await beatCloud()
        let both = [Self.confirmed, Self.confirmed]
        cloud.accountIdentityForTesting = { throw CKError(.networkUnavailable) }
        var met = await result(cloud, session, both)
        XCTAssertEqual(met, .missed, "the network class")
        cloud.accountIdentityForTesting = { throw CKError(.requestRateLimited) }
        met = await result(cloud, session, both)
        XCTAssertEqual(met, .answered(quota: false), "a throttle")
        cloud.accountIdentityForTesting = { throw CKError(.accountTemporarilyUnavailable) }
        met = await result(cloud, session, both)
        XCTAssertEqual(met, .nothing, "an account not ready at the lookup")
        cloud.accountIdentityForTesting = { nil }
        met = await result(cloud, session, both)
        XCTAssertEqual(met, .nothing, "no account")
    }

    /// P-2: a beat's failed lookup notes no transient failure for the sweep, against `pushBeat`'s own rule before.
    func testABeatsFailedLookupNotesNoTransientFailureForTheSweep() async throws {
        let (cloud, session) = try await beatCloud()
        cloud.clearTransientFailure()
        cloud.accountIdentityForTesting = { throw CKError(.networkUnavailable) }
        _ = await result(cloud, session, [Self.confirmed, Self.confirmed])
        XCTAssertNil(cloud.lastTransientFailure)
    }

    /// Control (-31): a failed lookup counts for nothing unless this phone's own record binds the armed session to the
    /// account it is verified for and no other account has been seen since: an installation not verified, an armed
    /// session bound to no account, another account seen.
    func testControlAFailedLookupCountsOnlyForAnArmedSessionOfTheVerifiedAccount() async throws {
        let both = [Self.confirmed, Self.confirmed]
        let (unverified, first) = try await beatCloud(verified: false)
        unverified.accountIdentityForTesting = { throw CKError(.networkUnavailable) }
        var met = await result(unverified, first, both)
        XCTAssertEqual(met, .nothing, "not verified")
        let (unbound, second) = try await beatCloud(bound: false)
        unbound.accountIdentityForTesting = { throw CKError(.networkUnavailable) }
        met = await result(unbound, second, both)
        XCTAssertEqual(met, .nothing, "bound to no account")
        let (seen, third) = try await beatCloud()
        seen.accountIdentityForTesting = { "account-b" }
        _ = await result(seen, third, both)
        seen.accountIdentityForTesting = { throw CKError(.networkUnavailable) }
        met = await result(seen, third, both)
        XCTAssertEqual(met, .nothing, "another account seen")
    }

    // MARK: - The outage (the coordinator)

    /// The uptime clock the test drives.
    private final class Clock { var now: TimeInterval = 0 }

    /// Each beat's result, as the test sets it, in place of iCloud's: landed when none is set. A gate holds the next
    /// beat's answer until the test opens it.
    @MainActor
    private final class Beats {
        var next: [CloudExfiltrator.BeatResult] = []
        var gate: Item265Gate?
        private(set) var asked = 0
        private(set) var answered = 0

        func answer(_ beat: HeartbeatBeat) async -> CloudExfiltrator.BeatResult {
            asked += 1
            let result = next.isEmpty ? CloudExfiltrator.BeatResult.landed : next.removeFirst()
            if let gate {
                self.gate = nil
                await gate.wait()
            }
            answered += 1
            return result
        }
    }

    /// The group's phone with no countdown, its beats answered by `beats`, its outages on `clock`, armed.
    private func armedPhone(_ beats: Beats, clock: Clock) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 0 }
        phone.engine.beatResultForTesting = { beat in await beats.answer(beat) }
        phone.engine.outageClockForTesting = { clock.now }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed")
        try await Task.sleep(nanoseconds: 200_000_000)   // the go-live beat
        return phone
    }

    /// One beat at `time` that meets `result`, and its result applied.
    private func beat(_ phone: Item265Phone, _ beats: Beats, _ result: CloudExfiltrator.BeatResult, at time: TimeInterval,
                      clock: Clock) async {
        clock.now = time
        beats.next = [result]
        let before = beats.answered
        phone.engine.beatNowForTesting()
        await Item265Rig.waitUntil(timeout: 1) { beats.answered > before }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    private func iCloudKinds(_ phone: Item265Phone) -> [String] {
        phone.store.events.sorted { $0.startDate < $1.startDate }.compactMap(\.stateChange)
            .filter { $0 == Event.iCloudUnreachableKind || $0.hasPrefix(Event.OutageEnd.iCloud.rawValue + ".") }
    }

    /// Two counted beats in a row write the entry; the first beat to reach iCloud after them writes its end, with the
    /// length from the first counted beat: 25 min.
    func testTwoCountedBeatsWriteTheEntryAndTheNextLandedOneItsEnd() async throws {
        let beats = Beats(), clock = Clock()
        let phone = try await armedPhone(beats, clock: clock)
        defer { phone.engine.disarm() }
        await beat(phone, beats, .missed, at: 100, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [], "one beat writes nothing")
        await beat(phone, beats, .missed, at: 400, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind])
        await beat(phone, beats, .missed, at: 700, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind], "one entry an outage")
        await beat(phone, beats, .landed, at: 1_600, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind, "iCloudReachable.1500"])
    }

    /// Somebody lets the armed phone show a network and lets nothing through: iCloud takes the heartbeats and never answers. After the
    /// second the log says that iCloud couldn't be reached. Taken for iCloud's own answer, the log would never say it. The beats are the
    /// timer's own, and each waits its thirty seconds, here one and a half (BACKLOG 290, the audit's 16).
    func testTwoHeartbeatsICloudNeverAnswersAreInTheLog() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.heartbeatInterval = 0.3
        let phone = try await Item265Rig.phone(timing: timing) { $0.gracePeriodSeconds = 0 }
        var beats: [CKModifyRecordsOperation] = []
        phone.cloud.beatSubmitForTesting = { beats.append($0) }   // taken, and never answered
        CloudExfiltrator.deadlineScaleForTesting = 0.05
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "a control: armed")
        defer { phone.engine.disarm() }
        let written = await Item265Rig.waitUntil(timeout: 10) { !self.iCloudKinds(phone).isEmpty }
        XCTAssertTrue(written, "the log says that iCloud couldn't be reached")
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind], "once")
        XCTAssertEqual(beats.first?.isCancelled, true, "a control: the first beat was given up, unanswered")
    }

    /// A refusal or a throttle between two failures breaks the run: nothing is written.
    func testARefusalOrAThrottleBetweenTwoFailuresBreaksTheRun() async throws {
        let beats = Beats(), clock = Clock()
        let phone = try await armedPhone(beats, clock: clock)
        defer { phone.engine.disarm() }
        await beat(phone, beats, .missed, at: 100, clock: clock)
        await beat(phone, beats, .answered(quota: false), at: 400, clock: clock)
        await beat(phone, beats, .missed, at: 700, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [])
        await beat(phone, beats, .missed, at: 1_000, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind], "the run counted from the beat after the answer")
    }

    /// A beat that counts for nothing between two missed ones ends nothing (-30): the entry is written.
    func testABeatThatCountsForNothingBetweenTwoMissedEndsNothing() async throws {
        let beats = Beats(), clock = Clock()
        let phone = try await armedPhone(beats, clock: clock)
        defer { phone.engine.disarm() }
        await beat(phone, beats, .missed, at: 100, clock: clock)
        await beat(phone, beats, .nothing, at: 400, clock: clock)
        await beat(phone, beats, .missed, at: 700, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind])
        await beat(phone, beats, .nothing, at: 1_000, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind], "nor an open outage")
        await beat(phone, beats, .landed, at: 1_300, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind, "iCloudReachable.1200"])
    }

    /// A result that comes after its armed session ended changes nothing, in that session or the next.
    func testAResultAfterTheDisarmChangesNothing() async throws {
        let beats = Beats(), clock = Clock()
        let phone = try await armedPhone(beats, clock: clock)
        await beat(phone, beats, .missed, at: 100, clock: clock)
        let gate = Item265Gate()
        beats.gate = gate
        beats.next = [.missed]
        clock.now = 400
        let before = beats.answered
        phone.engine.beatNowForTesting()
        let held = await Item265Rig.waitUntil(timeout: 1) { gate.waiting }
        XCTAssertTrue(held, "the second beat held")
        phone.engine.disarm()
        let rearmed = await Item265Rig.arm(phone)
        XCTAssertTrue(rearmed, "armed again")
        try await Task.sleep(nanoseconds: 200_000_000)
        gate.open()
        await Item265Rig.waitUntil(timeout: 1) { beats.answered > before }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(iCloudKinds(phone), [], "the late result counted in neither armed session")
        await beat(phone, beats, .missed, at: 700, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [], "the new armed session's first counted beat")
        await beat(phone, beats, .missed, at: 1_000, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind])
        phone.engine.disarm()
    }

    /// A beat sent with a network showing whose network was gone when it failed counts for nothing.
    func testABeatWhoseNetworkWasGoneWhenItFailedCountsForNothing() async throws {
        let beats = Beats(), clock = Clock()
        let phone = try await armedPhone(beats, clock: clock)
        defer { phone.engine.disarm() }
        await beat(phone, beats, .missed, at: 100, clock: clock)
        let gate = Item265Gate()
        beats.gate = gate
        beats.next = [.missed]
        clock.now = 400
        let before = beats.answered
        phone.engine.beatNowForTesting()
        let held = await Item265Rig.waitUntil(timeout: 1) { gate.waiting }
        XCTAssertTrue(held, "the second beat held")
        phone.engine.simulateConnectivityForTesting(online: false)
        gate.open()
        await Item265Rig.waitUntil(timeout: 1) { beats.answered > before }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(iCloudKinds(phone), [])
        phone.engine.simulateConnectivityForTesting(online: true)
        await beat(phone, beats, .missed, at: 700, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind], "the beat sent online and failing online")
    }

    /// Four outages in one armed session: three entries, two ends; the third's end and the fourth write nothing.
    func testFourICloudOutagesWriteThreeEntriesAndTwoEnds() async throws {
        let beats = Beats(), clock = Clock()
        let phone = try await armedPhone(beats, clock: clock)
        defer { phone.engine.disarm() }
        for outage in 0..<4 {
            let start = 1_000 * Double(outage + 1)
            await beat(phone, beats, .missed, at: start, clock: clock)
            await beat(phone, beats, .missed, at: start + 300, clock: clock)
            await beat(phone, beats, .landed, at: start + 600, clock: clock)
        }
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind, "iCloudReachable.600",
                                            Event.iCloudUnreachableKind, "iCloudReachable.600",
                                            Event.iCloudUnreachableKind])
    }

    /// A suspension neither opens nor ends the outage, and its lapse is left out of the length: 400 s before the app
    /// left, 100 s after it came back.
    func testASuspensionsLapseIsLeftOutOfTheOutagesLength() async throws {
        let beats = Beats(), clock = Clock()
        let phone = try await armedPhone(beats, clock: clock)
        defer { phone.engine.disarm() }
        await beat(phone, beats, .missed, at: 100, clock: clock)
        await beat(phone, beats, .missed, at: 400, clock: clock)
        clock.now = 500
        phone.engine.handleEnteredBackground()
        clock.now = 1_100
        phone.engine.handleScenePhase(true)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind], "the return ends nothing")
        await beat(phone, beats, .landed, at: 1_200, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind, "iCloudReachable.500"])
    }

    /// Time away before the outage opens is left out of its length too, from the first counted beat (the end look's -4):
    /// beats missed at 100 and 400, the app away from 200 to 350, iCloud reached at 700: 7 min 30 s. Red: 10 min, the
    /// time away before the second beat opened the outage counted.
    func testTimeAwayBeforeTheOutageOpensIsLeftOutOfItsLength() async throws {
        let beats = Beats(), clock = Clock()
        let phone = try await armedPhone(beats, clock: clock)
        defer { phone.engine.disarm() }
        await beat(phone, beats, .missed, at: 100, clock: clock)
        clock.now = 200
        phone.engine.handleEnteredBackground()
        clock.now = 350
        phone.engine.handleScenePhase(true)
        try await Task.sleep(nanoseconds: 100_000_000)
        await beat(phone, beats, .missed, at: 400, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind])
        await beat(phone, beats, .landed, at: 700, clock: clock)
        XCTAssertEqual(iCloudKinds(phone), [Event.iCloudUnreachableKind, "iCloudReachable.450"], "the 150 s away left out")
    }

    /// Control (-31): an installation not verified, its armed session bound to no account: two failed lookups write
    /// nothing, through the uploader's own reading of the beat.
    func testControlAnUnverifiedInstallationsFailedLookupsWriteNothing() async throws {
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting)
            .appendingPathComponent("grant-" + UUID().uuidString).appendingPathComponent("state.json")
        let unverified = CloudEnrollment(file: file, authenticate: { _ in true })
        let phone = try await Item265Rig.phone(enrollment: unverified) { $0.gracePeriodSeconds = 0 }
        let clock = Clock()
        phone.engine.outageClockForTesting = { clock.now }
        phone.cloud.accountIdentityForTesting = { throw CKError(.networkUnavailable) }
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed")
        defer { phone.engine.disarm() }
        for time in [100.0, 400, 700] {
            clock.now = time
            phone.engine.beatNowForTesting()
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        XCTAssertEqual(iCloudKinds(phone), [])
    }
}
