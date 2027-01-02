//
//  Item265CopiesCheckTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 5, part 6 (docs/design/event-log-retention.md; ADR 0114): the check of iCloud's copies. It looks
//  at the 10 newest synced records and 10 spread over the older ones, each group judged by the old rule; it also runs
//  at a return to the screen, at most hourly; one check runs at a time, an unlock's owed check after it; and after a
//  deletion it asks iCloud about the rest of the records in batches and sends again only those found missing, at the
//  account and receipt generation it read. Through a verified phone's engine, iCloud's answers stood in. Written before
//  the change, red at that commit (against a compile-only rule); the tests named as controls pass on both sides.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265CopiesCheckTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Copies")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The two groups

    /// The 10 newest synced records, and 10 spread over the older ones from the newest of them to the oldest, distinct;
    /// in a short log every older record once. Red: the 20 newest, and no older group.
    func testTheGroupsAreTheTenNewestAndTenSpreadOverTheOlder() {
        let records = (0..<100).map { record(minutesAgo: Double($0 + 1)) }   // the newest first
        let groups = MonitoringCloudCoordinator.cloudCheckGroups(records, newest: 10, spread: 10)
        XCTAssertEqual(groups.newest.map(\.id), records.prefix(10).map(\.id))
        let older = Array(records.dropFirst(10))
        XCTAssertEqual(groups.older.count, 10)
        XCTAssertEqual(Set(groups.older.map(\.id)).count, 10, "distinct")
        XCTAssertTrue(groups.older.allSatisfy { picked in older.contains { $0.id == picked.id } })
        XCTAssertEqual(groups.older.first?.id, older.first?.id, "from the newest of the older ones")
        XCTAssertEqual(groups.older.last?.id, older.last?.id, "to the oldest")
        let short = Array(records.prefix(15))
        XCTAssertEqual(MonitoringCloudCoordinator.cloudCheckGroups(short, newest: 10, spread: 10).older.map(\.id),
                       short.suffix(5).map(\.id), "a short log: every older record, once")
    }

    /// The older group's picks are spread evenly: of 90 older records, the 1st, 11th, 21st, 31st, 41st, 50th, 60th, 70th,
    /// 80th and 90th. A guard: nine consecutive picks and the oldest pass the checks above (the end look's gpt6.2-astra-17).
    func testTheOlderGroupsPicksAreSpreadEvenly() {
        let records = (0..<100).map { record(minutesAgo: Double($0 + 1)) }   // the newest first
        let older = Array(records.dropFirst(10))
        let groups = MonitoringCloudCoordinator.cloudCheckGroups(records, newest: 10, spread: 10)
        XCTAssertEqual(groups.older.map(\.id), [0, 10, 20, 30, 40, 49, 59, 69, 79, 89].map { older[$0].id })
    }

    // MARK: - What is found

    /// Every record older than the newest 10 deleted, after 10 new uploads: found, and the older ones go up again, Home
    /// saying so. Red: not found.
    func testADeletionOfEverythingOlderThanTheNewestTenIsFound() async throws {
        let (phone, records) = try await checkPhone(count: 60)
        answer(phone, present: Set(records.prefix(10).map(\.id)))
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(pending(phone).count, 50, "the older 50 go up again")
        XCTAssertTrue(records.prefix(10).allSatisfy { Item265Rig.logged(phone, $0)?.cloudSyncState == .synced })
        XCTAssertEqual(phone.engine.cloudResetNotice, MonitoringCloudCoordinator.cloudReuploadNotice(requeued: 50, backupOn: true))
    }

    /// Controls: every record present, or one missing (item 87: one record can be missing for its own reasons).
    func testAllPresentAndOneMissingAreNotADeletion() async throws {
        let (phone, records) = try await checkPhone(count: 60)
        answer(phone, present: Set(records.map(\.id)))
        await phone.engine.checkCloudCopies()
        answer(phone, present: Set(records.dropLast().map(\.id)))
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(pending(phone), [])
        XCTAssertNil(phone.engine.cloudResetNotice)
    }

    /// -9, the pinned limits: two missing among the ten older picks, exactly five of ten, and a single older record
    /// missing beside ten new ones are not found.
    func testEachGroupsLimits() async throws {
        let (phone, records) = try await checkPhone(count: 60)
        let older = MonitoringCloudCoordinator.cloudCheckGroups(records, newest: 10, spread: 10).older
        answer(phone, present: Set(records.map(\.id)).subtracting(older.prefix(2).map(\.id)))
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(pending(phone), [], "two of ten")
        answer(phone, present: Set(records.map(\.id)).subtracting(older.prefix(5).map(\.id)))
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(pending(phone), [], "exactly half")
        let (small, eleven) = try await checkPhone(count: 11)
        answer(small, present: Set(eleven.prefix(10).map(\.id)))
        await small.engine.checkCloudCopies()
        XCTAssertEqual(pending(small), [], "one older record beside ten new")
    }

    // MARK: - Only what iCloud no longer has (-3)

    /// A group reads deleted: the rest are asked about, and only the records found missing go up again; a record iCloud
    /// still has is left with its receipts, so the photo a clean-up deleted from it is not sent again. Red: nothing found
    /// here.
    func testOnlyTheRecordsFoundMissingGoUpAgain() async throws {
        let (phone, records) = try await checkPhone(count: 40)
        let groups = MonitoringCloudCoordinator.cloudCheckGroups(records, newest: 10, spread: 10)
        let picked = Set((groups.newest + groups.older).map(\.id))
        let stillThere = try XCTUnwrap(records.dropFirst(10).first { !picked.contains($0.id) }, "an older record not picked")
        answer(phone, present: Set(groups.newest.map(\.id)).union([stillThere.id]))
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(Item265Rig.logged(phone, stillThere)?.cloudSyncState, .synced, "present: not sent again")
        XCTAssertEqual(pending(phone).count, 29, "every missing record goes up again")
        XCTAssertEqual(phone.engine.cloudResetNotice, MonitoringCloudCoordinator.cloudReuploadNotice(requeued: 29, backupOn: true))
    }

    /// A batch of the rest with no conclusive answer requeues nothing of its own; the next check asks again. The batches behind it are
    /// asked about all the same (BACKLOG 290, the audit's 255). Red: nothing found.
    func testABatchWithNoAnswerRequeuesNothingOfItsOwn() async throws {
        let (phone, records) = try await checkPhone(count: 60)
        let newest = Set(records.prefix(10).map(\.id))
        let calls = Counter()
        phone.engine.cloudPresenceForTesting = { names in
            calls.value += 1
            return calls.value == 2 ? nil : Self.present(names, newest)   // the rest's first batch: no answer
        }
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(calls.value, 3, "the groups, then the rest in two batches")
        XCTAssertEqual(pending(phone).count, 30, "the older picks and the second batch's")
    }

    /// Once a deletion is found, a batch of the rest with no answer is asked about at the next check, though that check's
    /// groups find nothing missing, and only what iCloud lacks goes up again (the end look's gpt6.2-astra-2). Red: never
    /// asked again, the 20 left marked synced.
    func testABatchLeftUnansweredIsAskedAboutAtTheNextCheck() async throws {
        let (phone, records) = try await checkPhone(count: 60)
        let newest = Set(records.prefix(10).map(\.id))
        let calls = Counter()
        phone.engine.cloudPresenceForTesting = { names in
            calls.value += 1
            return calls.value == 3 ? nil : Self.present(names, newest)   // the rest's second batch: no answer
        }
        await phone.engine.checkCloudCopies()
        let requeued = pending(phone)
        XCTAssertEqual(requeued.count, 30, "the older picks and the first batch's")
        let unanswered = records.filter { !newest.contains($0.id) && Item265Rig.logged(phone, $0)?.cloudSyncState == .synced }
        XCTAssertEqual(unanswered.count, 20, "the batch with no answer")
        for event in requeued { phone.store.setSyncState(.synced, for: event.id) }   // the 30 back in iCloud
        answer(phone, present: newest.union(requeued.map(\.id)))
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(Set(pending(phone).map(\.id)), Set(unanswered.map(\.id)), "asked again: those 20 go up again")
    }

    /// A check that asks only about owed records sends again only those, never a record of its groups found missing alone,
    /// which by itself is no deletion. A guard (the follow-up look's gpt6.2-astra-8).
    func testAQuestionOfOwedRecordsSendsOnlyThose() async throws {
        let owing = try await phoneOwingAQuestion()
        let phone = owing.phone
        let older = MonitoringCloudCoordinator.cloudCheckGroups(owing.records, newest: 10, spread: 10).older
        let alone = try XCTUnwrap(older.first { owing.present.contains($0.id) })
        answer(phone, present: owing.present.subtracting([alone.id]))
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(Set(pending(phone).map(\.id)), owing.owed, "the owed records only")
        XCTAssertEqual(Item265Rig.logged(phone, alone)?.cloudSyncState, .synced, "not the one missing alone")
    }

    /// A check that finds every owed record in iCloud changes no notice: none goes up again. A guard (the follow-up look's
    /// Gemini 4 Neon mutation 3).
    func testOwedRecordsAllInICloudChangeNoNotice() async throws {
        let owing = try await phoneOwingAQuestion()
        let phone = owing.phone
        answer(phone, present: Set(owing.records.map(\.id)))
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(pending(phone), [])
        XCTAssertEqual(phone.engine.cloudResetNotice, owing.notice, "as the first check left it")
    }

    /// An owed record that falls into the next check's groups, found missing there alone, goes up again too. A guard (the
    /// second follow-up look's gpt6.2-astra-5 and Gemini 4 Neon-4).
    func testAnOwedRecordInTheNextChecksGroupsGoesUpAgain() async throws {
        let owing = try await phoneOwingAQuestion()
        let phone = owing.phone
        let newer = (0..<10).map { record(minutesAgo: 0.05 * Double($0 + 1)) }   // ten newer records: the groups move
        for event in newer.reversed() {
            phone.enrollment.registerLocalEvent(event)
            phone.store.add(event)
        }
        let groups = MonitoringCloudCoordinator.cloudCheckGroups(phone.store.events, newest: 10, spread: 10)
        let sampledOwed = try XCTUnwrap(groups.older.first { owing.owed.contains($0.id) }, "an owed record in the groups")
        answer(phone, present: Set(owing.records.map(\.id)).union(newer.map(\.id)).subtracting([sampledOwed.id]))
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(Item265Rig.logged(phone, sampledOwed)?.cloudSyncState, .pending, "it goes up again")
        XCTAssertEqual(Set(pending(phone).map(\.id)), [sampledOwed.id])
    }

    /// Owed records found missing that another recovery sent again meanwhile, at a new receipt generation, before this
    /// check's requeue, change no notice: this check sends none of them. A guard (the second follow-up look's Gemini 4
    /// Neon-3).
    func testOwedRecordsMissingButSentAgainMeanwhileChangeNoNotice() async throws {
        let owing = try await phoneOwingAQuestion()
        let phone = owing.phone
        phone.engine.cloudAccountForTesting = "account-a"
        phone.engine.cloudPresenceForTesting = { names in
            let asked = owing.owed.filter { id in names.contains { $0.hasSuffix(id.uuidString) } }
            if !asked.isEmpty { phone.store.requeueForReupload { asked.contains($0.id) } }   // another recovery, meanwhile
            return Self.present(names, owing.present)
        }
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(phone.engine.cloudResetNotice, owing.notice, "no notice of none sent again")
    }

    /// Owed records under another account, or one that cannot be confirmed, change no notice and go nowhere; they stay owed
    /// and are asked about under the verified account. A guard (the follow-up look's Gemini 4 Neon mutation 4).
    func testOwedRecordsUnderAnotherOrAnUnknownAccountChangeNoNotice() async throws {
        let owing = try await phoneOwingAQuestion()
        let phone = owing.phone
        answer(phone, present: owing.present, account: "account-b")
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(phone.engine.cloudResetNotice, owing.notice, "another account")
        phone.engine.cloudAccountForTesting = nil
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(phone.engine.cloudResetNotice, owing.notice, "an account not confirmed")
        XCTAssertEqual(pending(phone), [])
        answer(phone, present: owing.present)
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(Set(pending(phone).map(\.id)), owing.owed, "still owed, asked about under the verified account")
    }

    /// iCloud's copies are deleted. The check finds it, and the connection goes in the middle of its questions, in a lift: every event with a photo waits again, and the
    /// entries without one whose question got no answer still read as synced. The connection is back, and the next checks run: each photo has gone up once more and no
    /// second time, and the entries that were left over are in iCloud again too. A guard: until the change the photos were
    /// asked for by name.
    func testAConnectionThatGoesInTheMiddleSendsEachPhotoOnceMore() async throws {
        let phone = try await Item265Rig.phone()
        await Item265Rig.launchReadIsOver(phone)
        let photos = try (0..<12).map { try Item265Rig.evidence(phone, cameras: ["front"], at: Date().addingTimeInterval(-10 * Double($0 + 1))) }
        for event in photos { await phone.engine.exfiltrate(event) }
        for minutes in 10..<90 {   // no photo: eighty older ones
            phone.store.setSyncState(.synced, for: try Item265Rig.evidence(phone, cameras: [], at: Date().addingTimeInterval(-60 * Double(minutes))).id)
        }
        let names = photos.map { Item265Rig.photoName($0, camera: "front") }.sorted(), all = phone.store.events.filter { !$0.isStateChange }
        XCTAssertEqual(phone.saves.landed("photo-").sorted(), names, "a control")

        phone.saves.reset()   // deleted: only what lands from now on is there
        phone.saves.answer = { _ in CKError(.networkFailure) }
        phone.engine.cloudAccountForTesting = "account-a"
        let asked = Counter()
        phone.engine.cloudPresenceForTesting = { names in
            asked.value += 1
            return asked.value < 3 ? Set(names).intersection(phone.saves.landed) : nil
        }
        await phone.engine.checkCloudCopies()
        await Item265Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive }
        let left = all.filter { Item265Rig.logged(phone, $0)?.cloudSyncState == .synced }
        XCTAssertEqual(left.count, 52, "questions without an answer: \(asked.value) questions")
        XCTAssertTrue(photos.allSatisfy { Item265Rig.logged(phone, $0)?.cloudSyncState != .synced }, "every event with a photo waits")

        phone.saves.answer = { _ in nil }
        phone.engine.cloudPresenceForTesting = { names in Set(names).intersection(phone.saves.landed) }
        for _ in 1...3 {
            await phone.engine.retryPendingSync()
            await phone.engine.checkCloudCopies()
            await Item265Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive && all.allSatisfy { Item265Rig.logged(phone, $0)?.cloudSyncState == .synced } }
        }
        XCTAssertEqual(phone.saves.landed("photo-").sorted(), names, "each photo once")
        XCTAssertEqual(Set(phone.saves.landed("meta-v2-")), Set(all.map { "meta-v2-" + $0.id.uuidString }), "and every record is there again")
        XCTAssertEqual(phone.saves.landed("meta-v2-").count, all.count, "each once")
    }

    /// The same without a photo anywhere, and everything that was put back still waits: the left-over records are the only synced ones. The next check has no group to
    /// judge by, and asks about them all the same. Where it gets no answer again, they stay on the list, and the one after it goes by all. (With the change.)
    func testLeftOversThatAreTheOnlySyncedRecordsAreAskedAboutToo() async throws {
        let (phone, records) = try await checkPhone(count: 60)
        phone.saves.answer = { _ in CKError(.networkFailure) }
        let asked = Counter()
        phone.engine.cloudPresenceForTesting = { _ in
            asked.value += 1
            return asked.value < 3 ? [] : nil
        }
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(pending(phone).count, 40, "a control")
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(asked.value, 4, "asked, without an answer")
        XCTAssertNil(phone.engine.cloudCoordinator.recordsOfACheckWithoutAnAnswer)
        XCTAssertEqual(pending(phone).count, 40)
        phone.engine.cloudPresenceForTesting = { _ in [] }
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(pending(phone).count, records.count, "every one goes up again")
    }

    /// Another account signed in: the notice, and nothing goes up to it, as before; red only because the old sample, the
    /// 20 newest, found no deletion here.
    func testAnotherAccountIsToldAndNothingGoesUp() async throws {
        let (phone, records) = try await checkPhone(count: 60)
        answer(phone, present: Set(records.prefix(10).map(\.id)), account: "account-b")
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(pending(phone), [])
        XCTAssertTrue(phone.engine.cloudResetNotice?.hasPrefix("This phone's records are not in the iCloud account") == true)
    }

    // MARK: - When it runs (-10)

    /// As many events wait at a start as iCloud had, one photo of each refused before, and iCloud's copies have been deleted. What the start sends must not
    /// count as proof that the others are there: the deletion is found, all four go up, and both photos of those that waited. Red: two of four were missing,
    /// which is no deletion, and one photo of each was nowhere but here.
    func testAStartFindsADeletionThoughAsManyEventsWaited() async throws {
        try await aStartAfterADeletion { phone, _, answers in
            answers.open()
            phone.engine.letTheStartsStepGoForTesting()
        }
    }

    /// The same where iCloud takes long to answer whether it has them: no upload waits for that, and the answer counts all the same. Red: as above.
    func testAtAStartNoUploadWaitsForTheAnswerOnTheCopies() async throws {
        try await aStartAfterADeletion { phone, waiting, answers in
            phone.engine.letTheStartsStepGoForTesting()
            let areSent = await Item265Rig.waitUntil(timeout: 5) { waiting.allSatisfy { Item265Rig.logged(phone, $0)?.cloudSyncState == .synced } }
            XCTAssertTrue(areSent, "what waits is sent meanwhile")
            answers.open()
        }
    }

    /// iCloud holds the start's look at its copies for long and then gives no answer. Meanwhile the start has sent what waits and read iCloud, and its owner is back on the
    /// screen: both would have looked too, and found one running. So there is one more look, after that one and not beside it, and it goes by what was there before the
    /// start sent. Red: there was none, and nothing said that the copies were gone.
    func testAStartsLookWithoutAnAnswerIsMadeOnceMore() async throws {
        try await aStartAfterADeletion(looksWithoutAnAnswer: 1) { phone, waiting, answers in
            phone.engine.letTheStartsStepGoForTesting()
            let hasRead = await Item265Rig.waitUntil(timeout: 5) {
                phone.engine.launchPullsEndedForTesting > 0 && waiting.allSatisfy { Item265Rig.logged(phone, $0)?.cloudSyncState == .synced }
            }
            XCTAssertTrue(hasRead, "the start has sent and read - a control")
            phone.engine.handleScenePhase(true)
            try? await Task.sleep(for: .milliseconds(100))
            answers.open()
        }
    }

    /// Two events that iCloud had and two that wait, with one photo of each there, and then iCloud's copies are deleted. `start` lets the start's step go, and iCloud
    /// answers on the copies once it has opened the gate, but for the first `looksWithoutAnAnswer`, and never two at a time. In the end all four are there, whole.
    private func aStartAfterADeletion(looksWithoutAnAnswer: Int = 0, _ start: (Item265Phone, [Event], Item265Gate) async -> Void) async throws {
        MonitoringEngine.holdsTheStartsStepForTesting = true
        defer { MonitoringEngine.holdsTheStartsStepForTesting = false }
        let phone = try await Item265Rig.phone(), answers = Item265Gate()
        let sent = try (1...2).map { try Item265Rig.evidence(phone, cameras: [], at: Date().addingTimeInterval(-60 * Double($0))) }
        sent.forEach { phone.store.setSyncState(.synced, for: $0.id) }
        phone.saves.answer = { $0.recordID.recordName.hasPrefix("photo-rear") ? CKError(.quotaExceeded) : nil }
        let waiting = try (0..<2).map { _ in try Item265Rig.evidence(phone, cameras: ["front", "rear"]) }
        for event in waiting { await phone.engine.exfiltrate(event) }
        XCTAssertEqual(waiting.map { Item265Rig.logged(phone, $0)?.uploadedMedia }, [["front"], ["front"]], "one of each is there - a control")
        phone.saves.reset()   // the copies are deleted: only what lands from now on is there
        phone.saves.answer = { _ in nil }
        phone.engine.cloudAccountForTesting = "account-a"
        let looks = Counter(), running = Counter()
        phone.engine.cloudPresenceForTesting = { [saves = phone.saves] names in
            looks.value += 1
            running.value += 1
            XCTAssertEqual(running.value, 1, "one at a time")
            let isAnswered = looks.value > looksWithoutAnAnswer
            await answers.wait()
            running.value -= 1
            return isAnswered ? Set(names).intersection(saves.landed) : nil
        }
        await start(phone, waiting, answers)
        let photos = waiting.flatMap { event in ["front", "rear"].map { Item265Rig.photoName(event, camera: $0) } }
        let names = Set((sent + waiting).map { "meta-v2-" + $0.id.uuidString } + photos)
        let areThere = await Item265Rig.waitUntil(timeout: 5) { names.isSubset(of: phone.saves.landed) && !phone.engine.pendingSweepActive }
        XCTAssertTrue(areThere, "not there: \(names.subtracting(phone.saves.landed).sorted())")
        XCTAssertNotNil(phone.engine.cloudResetNotice, "and Home says it")
        await Item265Rig.waitUntil(timeout: 5) { phone.engine.launchPullsEndedForTesting > 0 }
    }

    /// A return to the screen checks, and not again within the hour. Red: no check at a return.
    func testAReturnToTheScreenChecksAtMostOnceAnHour() async throws {
        let (phone, records) = try await checkPhone(count: 30)
        let calls = Counter()
        let everything = Set(records.map(\.id))
        phone.engine.cloudPresenceForTesting = { names in
            calls.value += 1
            return Self.present(names, everything)
        }
        phone.engine.handleScenePhase(true)
        let reached19 = await Item265Rig.waitUntil(timeout: 3) { calls.value > 0 }
        XCTAssertTrue(reached19, "a check at the return")
        let after = calls.value
        phone.engine.handleScenePhase(true)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(calls.value, after, "none again within the hour")
    }

    /// A return checks again once the hour has passed, and after the clock was set back. A guard (the end look's Gemini 4
    /// Neon mutation 2: a check at the first return of a launch only).
    func testAReturnChecksAgainAfterAnHourAndAfterTheClockIsSetBack() async throws {
        let (phone, records) = try await checkPhone(count: 30)
        let calls = Counter()
        let everything = Set(records.map(\.id))
        phone.engine.cloudPresenceForTesting = { names in
            calls.value += 1
            return Self.present(names, everything)
        }
        let coordinator = phone.engine.cloudCoordinator
        let start = Date()
        await coordinator.checkCloudCopiesAtAReturn(now: start)
        XCTAssertEqual(calls.value, 1)
        await coordinator.checkCloudCopiesAtAReturn(now: start.addingTimeInterval(1_800))
        XCTAssertEqual(calls.value, 1, "not within the hour")
        await coordinator.checkCloudCopiesAtAReturn(now: start.addingTimeInterval(3_601))
        XCTAssertEqual(calls.value, 2, "again after the hour")
        await coordinator.checkCloudCopiesAtAReturn(now: start.addingTimeInterval(-86_400))
        XCTAssertEqual(calls.value, 3, "with the clock set back")
    }

    /// A look that got no answer is made once more where another was asked for beside it, by two at once too, and not again if that one gets none either. With nobody
    /// asking there is no second. Red: never.
    func testALookWithoutAnAnswerIsMadeOnceMoreAndNoOftener() async throws {
        let (phone, _) = try await checkPhone(count: 30)
        let looks = Counter(), gate = Item265Gate()
        phone.engine.cloudPresenceForTesting = { _ in
            looks.value += 1
            if looks.value == 2 { await gate.wait() }
            return nil
        }
        await phone.engine.checkCloudCopies()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(looks.value, 1, "nobody asked meanwhile")
        let look = Task { await phone.engine.checkCloudCopies() }
        let isHeld = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(isHeld)
        await phone.engine.checkCloudCopies()
        await phone.engine.checkCloudCopiesAtAReturn()
        XCTAssertEqual(looks.value, 2, "none beside it")
        gate.open()
        await look.value
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(looks.value, 3, "once more, and that is all")
        XCTAssertNil(phone.engine.cloudResetNotice)

        // The next look goes by the records that were there at those, and the one after an answer by all of them again.
        let sentSince = try Item265Rig.evidence(phone, cameras: []), asked = Names()
        phone.store.setSyncState(.synced, for: sentSince.id)
        phone.engine.cloudPresenceForTesting = { names in
            asked.value = Set(names)
            return asked.value
        }
        await phone.engine.checkCloudCopies()
        XCTAssertTrue(asked.value.count >= 20 && !asked.value.contains("meta-v2-" + sentSince.id.uuidString), "\(asked.value.count) asked about")
        await phone.engine.checkCloudCopies()
        XCTAssertTrue(asked.value.contains("meta-v2-" + sentSince.id.uuidString), "\(asked.value.count) asked about")
    }

    /// iCloud's answer to the start's look is slow in coming and says that all is there. Its copies are deleted meanwhile, the start's read ends, and the owner is back on
    /// the screen. Both ask for a look beside the running one, and one more goes after it: it finds the deletion. Red: the old answer stood for both.
    func testADeletionWhileTheStartLooksIsFoundByTheOneAfterIt() async throws {
        MonitoringEngine.holdsTheStartsStepForTesting = true
        defer { MonitoringEngine.holdsTheStartsStepForTesting = false }
        let phone = try await Item265Rig.phone(), looks = Counter(), running = Counter(), gate = Item265Gate()
        let sent = try (1...3).map { try Item265Rig.evidence(phone, cameras: [], at: Date().addingTimeInterval(-60 * Double($0))) }
        sent.forEach { phone.store.setSyncState(.synced, for: $0.id) }
        phone.engine.cloudAccountForTesting = "account-a"
        phone.engine.cloudPresenceForTesting = { [saves = phone.saves] names in
            looks.value += 1
            running.value += 1
            XCTAssertEqual(running.value, 1, "one at a time")
            defer { running.value -= 1 }
            guard looks.value == 1 else { return Set(names).intersection(saves.landed) }
            await gate.wait()
            return Set(names)
        }
        phone.engine.letTheStartsStepGoForTesting()
        let hasRead = await Item265Rig.waitUntil(timeout: 5) { gate.waiting && phone.engine.launchPullsEndedForTesting > 0 }
        XCTAssertTrue(hasRead, "the start has read - a control")
        phone.engine.handleScenePhase(true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(looks.value, 1, "none beside it")
        gate.open()
        let names = Set(sent.map { "meta-v2-" + $0.id.uuidString })
        let areThere = await Item265Rig.waitUntil(timeout: 5) { names.isSubset(of: phone.saves.landed) }
        XCTAssertTrue(areThere, "not there: \(names.subtracting(phone.saves.landed).count)")
        XCTAssertNotNil(phone.engine.cloudResetNotice, "and Home says it")
    }

    /// The first look had one record alone to ask about and got no answer. Then more came, and all are deleted. One record can never show a deletion, so the next look asks
    /// about them all. Red: about that one again, and it found nothing.
    func testALookWithoutAnAnswerOnOneRecordDoesNotNarrowTheNext() async throws {
        let (phone, _) = try await checkPhone(count: 1)
        phone.engine.cloudPresenceForTesting = { _ in nil }
        await phone.engine.checkCloudCopies()
        let later = try (0..<4).map { _ in try Item265Rig.evidence(phone, cameras: []) }
        later.forEach { phone.store.setSyncState(.synced, for: $0.id) }
        phone.engine.cloudPresenceForTesting = { _ in [] }
        await phone.engine.checkCloudCopies()
        XCTAssertEqual(phone.engine.cloudResetNotice, MonitoringCloudCoordinator.cloudReuploadNotice(requeued: 5, backupOn: true))
    }

    /// A record requeued and uploaded again at a newer receipt generation while a check waits on iCloud keeps its new
    /// receipts when that check finds the copies gone: the check sends again only what is still synced at the generation
    /// it read. A guard (the end look's gpt6.2-astra-19 and Gemini 4 Neon mutation 1).
    func testARecordUploadedAgainWhileACheckWaitsKeepsItsNewReceipts() async throws {
        let (phone, records) = try await checkPhone(count: 60, receipts: true)
        let gate = Item265Gate()
        let calls = Counter()
        phone.engine.cloudPresenceForTesting = { _ in
            calls.value += 1
            if calls.value == 1 { await gate.wait() }
            return []   // every copy gone
        }
        let check = Task { await phone.engine.checkCloudCopies() }
        let held = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held)
        let recovered = records[30]
        phone.store.requeueForReupload { $0.id == recovered.id }   // another recovery, meanwhile
        phone.store.noteMediaUploaded("front", for: recovered.id, epoch: 1)
        phone.store.setSyncState(.synced, for: recovered.id)   // uploaded again, at the new generation
        gate.open()
        await check.value
        let now = try XCTUnwrap(Item265Rig.logged(phone, recovered))
        XCTAssertEqual(now.receiptEpoch, 1, "not voided again")
        XCTAssertEqual(now.uploadedMedia, ["front"], "its new receipts")
        XCTAssertEqual(now.cloudSyncState, .synced)
    }

    /// One check at a time: a check asked while one waits on iCloud starts no second; a recovery that begins meanwhile is
    /// not voided again; one response, one count. Red: applied twice.
    func testOneCheckAtATime() async throws {
        let (phone, records) = try await checkPhone(count: 60)
        let gate = Item265Gate()
        let calls = Counter()
        phone.engine.cloudPresenceForTesting = { _ in
            calls.value += 1
            if calls.value == 1 { await gate.wait() }
            return []   // every copy gone
        }
        let first = Task { await phone.engine.checkCloudCopies() }   // the launch's, its answer held
        let reached20 = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(reached20)
        let second = Task { await phone.engine.checkCloudCopies() }   // Verify's, meanwhile
        try await Task.sleep(nanoseconds: 100_000_000)
        let recovering = records[30]
        phone.store.requeueForReupload { $0.id == recovering.id }   // a recovery already under way
        gate.open()
        await first.value
        await second.value
        XCTAssertEqual(Item265Rig.logged(phone, recovering)?.receiptEpoch, 1, "not voided a second time")
        XCTAssertEqual(phone.store.events.compactMap(\.receiptEpoch).max(), 1, "no generation moved twice")
        XCTAssertEqual(phone.engine.cloudResetNotice, MonitoringCloudCoordinator.cloudReuploadNotice(requeued: 59, backupOn: true))
    }

    /// A control: an unlock's owed check asked while one runs still runs, after it.
    func testTheUnlocksOwedCheckStillRuns() async throws {
        let (phone, records) = try await checkPhone(count: 30)
        let gate = Item265Gate()
        let calls = Counter()
        let everything = Set(records.map(\.id))
        phone.engine.cloudPresenceForTesting = { names in
            calls.value += 1
            if calls.value == 1 { await gate.wait() }
            return Self.present(names, everything)
        }
        let first = Task { await phone.engine.checkCloudCopies() }
        let reached21 = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(reached21)
        phone.engine.cloudCoordinator.cloudCopiesCheckOwedAfterTheReading = true
        phone.engine.cloudCoordinator.theReadingsWaitEnded()
        gate.open()
        await first.value
        let reached22 = await Item265Rig.waitUntil(timeout: 3) { calls.value >= 2 }
        XCTAssertTrue(reached22, "the owed check ran")
    }

    // MARK: - Helpers

    @MainActor
    private final class Counter { var value = 0 }
    private final class Names { var value: Set<String> = [] }

    /// A phone owing a question: its 60 records, the IDs iCloud has, those owed a question, and its check's notice.
    private struct Owing {
        let phone: Item265Phone
        let records: [Event]
        let present: Set<UUID>
        let owed: Set<UUID>
        let notice: String?
    }

    /// A phone whose check found iCloud's copies deleted and got no answer for the rest's second batch, the 30 it sent
    /// again back in iCloud.
    private func phoneOwingAQuestion() async throws -> Owing {
        let (phone, records) = try await checkPhone(count: 60)
        let newest = Set(records.prefix(10).map(\.id))
        let calls = Counter()
        phone.engine.cloudPresenceForTesting = { names in
            calls.value += 1
            return calls.value == 3 ? nil : Self.present(names, newest)   // the rest's second batch: no answer
        }
        await phone.engine.checkCloudCopies()
        let requeued = Set(pending(phone).map(\.id))
        let owed = Set(records.map(\.id)).subtracting(newest).subtracting(requeued)
        XCTAssertEqual(owed.count, 20, "the batch with no answer")
        for id in requeued { phone.store.setSyncState(.synced, for: id) }   // back in iCloud
        return Owing(phone: phone, records: records, present: newest.union(requeued), owed: owed,
                     notice: phone.engine.cloudResetNotice)
    }

    private func record(minutesAgo: Double, receipts: Bool = false) -> Event {
        let at = Date().addingTimeInterval(-minutesAgo * 60)
        var event = Event(startDate: at, endDate: at, triggeredSensors: [.touch], primaryCamera: "front", cloudSyncState: .synced)
        if receipts { event.uploadedMedia = ["front"] }
        return event
    }

    /// A verified phone with `count` of its own records in iCloud, the newest first, each bound to its account, added once
    /// the launch's pull and its own check have ended (on an empty log), so that no check of the test's is the launch's.
    private func checkPhone(count: Int, receipts: Bool = false) async throws -> (Item265Phone, [Event]) {
        let phone = try await Item265Rig.phone()
        let pulled = await Item265Rig.waitUntil(timeout: 5) {
            // Since 1.16 an unfinished launch pull shows no outcome (ADR 0116): the count of launch pulls ended.
            phone.engine.launchPullsEndedForTesting > 0 && !phone.engine.cloudRestoreInProgress
        }
        XCTAssertTrue(pulled, "the launch's pull ended")
        let records = (0..<count).map { record(minutesAgo: Double($0 + 1), receipts: receipts) }
        for event in records.reversed() {
            phone.enrollment.registerLocalEvent(event)
            phone.store.add(event)
        }
        phone.engine.cloudAccountForTesting = "account-a"
        return (phone, records)
    }

    /// iCloud answers that it has the records named in `present`, under every name, and nothing else.
    private func answer(_ phone: Item265Phone, present: Set<UUID>, account: String = "account-a") {
        phone.engine.cloudAccountForTesting = account
        phone.engine.cloudPresenceForTesting = { names in Self.present(names, present) }
    }

    nonisolated private static func present(_ names: [String], _ ids: Set<UUID>) -> Set<String> {
        Set(names.filter { name in ids.contains { name.hasSuffix($0.uuidString) } })
    }

    private func pending(_ phone: Item265Phone) -> [Event] {
        // Not the entry that says so since 1.17 (BACKLOG 290's number 25).
        phone.store.events.filter { $0.cloudSyncState == .pending && !$0.isStateChange }
    }
}
