//
//  Item290UploadOrderTests.swift
//  MalinoisTests
//
//  BACKLOG 290, iCloud's step 1 in 1.17 (docs/design/1.17/icloud.md, Appendix A, 1, as amended 2026-12-22 for number 29 of
//  the review findings): the order of an upload run. What failed goes behind what was not yet tried, so that five clips that
//  cannot get through no longer hold back everything older; and after an outage a disarm or a cancelled countdown goes
//  first, before photos and clips. The rule by itself (`UploadRules`), then through the run, iCloud's answers stood in.
//  Written before the change, red at that commit against a stub that keeps the old order; the tests named as controls pass
//  on both sides.
//

import CloudKit
import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item290UploadOrderTests: XCTestCase {

    private typealias Rig = Item265Rig
    private typealias Work = UploadRules.Work

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Order")
        UserDefaults.standard.removeObject(forKey: MonitoringCloudCoordinator.owedDisarmAlertsKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: MonitoringCloudCoordinator.owedDisarmAlertsKey)
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The rule by itself

    /// A record of `minutesAgo`: an incident, a status entry of kind `status`, or an interruption.
    private func made(_ minutesAgo: Double, _ status: String? = nil, interrupted: Bool? = nil) -> Event {
        let at = Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60)
        return Event(startDate: at, endDate: at, triggeredSensors: status == nil && interrupted == nil ? [.motion] : [],
                     cloudSyncState: .pending, interrupted: interrupted, stateChange: status)
    }

    private func ids(_ events: [Event]) -> [UUID] { events.map(\.id) }

    /// The records of `records`, as uploads, in the order a pass hands them out.
    private func handedOut(_ records: [Event], _ marks: UploadRules.Marks) -> [UUID] {
        UploadRules.order(records.map(Work.upload), marks: marks).map(\.event.id)
    }

    /// One of everything, tried and not yet tried, in one pass. Red: status entries last, alerts behind them, and what
    /// failed where it was.
    func testAPassHandsItsWorkOutInThisOrder() {
        let work: [(name: String, work: Work)] = [
            ("arm", .upload(made(10, "armed"))), ("trip", .upload(made(20))),
            ("failed newest disarm", .upload(made(25, "disarmed"))), ("disarm", .upload(made(30, "disarmed"))),
            ("interruption", .upload(made(40, interrupted: true))), ("cancel", .upload(made(50, "armingCancelled"))),
            ("failed newest trip", .upload(made(60))), ("failed older trip", .upload(made(62))), ("failed interruption", .upload(made(65, interrupted: true))),
            ("failed older disarm", .upload(made(70, "disarmed"))), ("failed skipped re-arm", .upload(made(80, "reArmSkipped"))),
            ("failed reinstall", .upload(made(85, "reinstalled"))),
            ("failed arm", .upload(made(90, "armed"))), ("owed alert", .alert(made(100, "disarmed")))
        ]
        var marks = UploadRules.Marks()
        for name in ["failed older trip", "failed arm", "failed newest trip", "failed interruption", "failed older disarm", "failed newest disarm",
                     "failed skipped re-arm", "failed reinstall"] {
            for item in work where item.name == name { marks.noteFailure(item.work) }
        }
        let order = UploadRules.order(work.map { $0.work }, marks: marks).map { piece in
            work.first { $0.work.piece == piece.piece }?.name ?? "?"
        }
        XCTAssertEqual(order, ["disarm", "cancel", "owed alert", "failed newest disarm", "trip", "interruption",
                               "failed newest trip", "failed older trip", "arm", "failed interruption", "failed older disarm",
                               "failed skipped re-arm", "failed reinstall", "failed arm"], "the order of a pass")
    }

    /// Eight disarms, a trip and the arm of the session under way: the five newest disarms go before the trip and the other three
    /// behind it, so that arming and disarming many times without a network cannot push the evidence to the end. The arm, never
    /// tried, has a turn before the three: none of the eight ends its session. Once the five have failed, the other three do not
    /// take their places. Red: the trip first, then the status entries.
    func testAtMostTheFiveNewestDisarmsGoBeforeTheEvidence() {
        let arm = made(1, "armed"), trip = made(100)
        let disarms = (1...8).map { made(Double($0) * 10, "disarmed") }   // the newest first
        let five = Array(disarms[0..<5]), rest = Array(disarms[5...])
        let waiting: [Event] = [arm] + disarms + [trip]
        var marks = UploadRules.Marks()
        let first: [Event] = five + [trip, arm] + rest
        XCTAssertEqual(handedOut(waiting, marks), ids(first), "at most five disarms in front")
        for disarm in five { marks.noteFailure(.upload(disarm)) }
        let then: [Event] = [five[0], trip, arm] + rest + Array(five[1...])
        XCTAssertEqual(handedOut(waiting, marks), ids(then), "the older three do not take the places of five that failed")
    }

    /// An older disarm failed; then five newer ones and a trip wait, none of them tried. The five go before the trip and the older one
    /// behind it: never six. Red: the older one went sixth and the trip seventh.
    func testASixthDisarmDoesNotGoBeforeATrip() {
        let trip = made(5), five = (1...5).map { made(Double($0) * 10, "disarmed") }, older = made(90, "disarmed")
        var marks = UploadRules.Marks()
        marks.noteFailure(.upload(older))
        let waiting: [Event] = [trip] + five + [older], expected: [Event] = five + [trip, older]
        XCTAssertEqual(handedOut(waiting, marks), ids(expected), "five disarms, the trip, then the sixth")
    }

    /// Nothing gets through and nothing new comes: a pass hands out five and ends. Whatever has failed before, each piece has its turn
    /// within as many passes as there are pieces, all but an arm whose end still waits: that one alone would have another phone list
    /// this one as armed. Red: from the sixth on, those behind a few failed ends were never tried.
    func testEveryPieceHasItsTurnThoughNothingGetsThrough() {
        let kinds: [String?] = ["disarmed", "armed", nil, "thermalSerious", "interrupted", "reArmSkipped"]
        let records = (0..<30).map { n -> Event in
            let kind = kinds[n % kinds.count]
            return kind == "interrupted" ? made(Double(n * 10), interrupted: true) : made(Double(n * 10), kind)
        }
        let ends = records.filter { $0.stateChange == "disarmed" || $0.stateChange == "reArmSkipped" || $0.interrupted == true }
        let newestEnd = ends.map(\.startDate).max() ?? .distantPast
        let held = Set(records.filter { $0.stateChange == "armed" && $0.startDate <= newestEnd }.map(\.id))
        XCTAssertEqual(held.count, 5, "a control: the arms whose sessions have ended")
        for failedBefore in [0, 10, 30] {
            var marks = UploadRules.Marks()
            for record in records.prefix(failedBefore) { marks.noteFailure(.upload(record)) }
            var tried: Set<UUID> = []
            for _ in records {
                for piece in UploadRules.order(records.map(Work.upload), marks: marks).prefix(5) {
                    tried.insert(piece.event.id)
                    marks.noteFailure(piece)
                }
            }
            let never = records.filter { !tried.contains($0.id) && !held.contains($0.id) }
            XCTAssertEqual(never.map { $0.stateChange ?? "incident" }, [], "\(failedBefore) failed before: each has its turn")
        }
    }

    /// Five disarms that failed, an arm older than the last of them and one newer, neither tried. The newer, the session under way's, has
    /// its turn; the older waits behind every end, since its own may be among them. Red: both came behind all five.
    func testAnArmWhoseEndStillWaitsHasNoTurnBeforeTheEnds() {
        let newer = made(5, "armed"), older = made(35, "armed")
        let disarms = (1...5).map { made(Double($0) * 10, "disarmed") }
        var marks = UploadRules.Marks()
        for disarm in disarms { marks.noteFailure(.upload(disarm)) }
        let waiting: [Event] = [newer] + disarms + [older]
        let expected: [Event] = [disarms[0], newer] + Array(disarms[1...]) + [older]
        XCTAssertEqual(handedOut(waiting, marks), ids(expected), "the arm of an ended session last")
    }

    /// The same arm once its end is in iCloud and only that end's alert is owed: another phone knows that the session ended, so the arm
    /// has its turn. Red: it came behind all five.
    func testAnArmWhoseEndHasLandedHasItsTurn() {
        let arm = made(35, "armed"), alerts = (1...5).map { made(Double($0) * 10, "disarmed") }
        var marks = UploadRules.Marks()
        for alert in alerts { marks.noteFailure(.alert(alert)) }
        let order = UploadRules.order([.upload(arm)] + alerts.map(Work.alert), marks: marks).map(\.event.id)
        XCTAssertEqual(order, ids([alerts[0], arm] + Array(alerts[1...])), "the arm behind the newest alert")
    }

    /// Five disarms that failed and an entry never tried. A new entry comes just before each pass: the older one goes in the first pass all
    /// the same, so nobody who makes entries keeps another from being sent. Red: it was in no pass.
    func testNewEntriesKeepNoOlderOneWaiting() {
        let older = made(90, "thermalSerious"), disarms = (1...5).map { made(Double($0) * 10, "disarmed") }
        var marks = UploadRules.Marks()
        for disarm in disarms { marks.noteFailure(.upload(disarm)) }
        let waiting: [Event] = [made(1, "guidedAccessEnded")] + disarms + [older]
        XCTAssertTrue(handedOut(waiting, marks).prefix(5).contains(older.id), "the older entry in the first pass")
    }

    /// What failed goes by the order it failed in, whatever the records' dates say (a clock set back between them), and one
    /// that fails again goes to the end. Red: the records' own order.
    func testWhatFailedGoesInTheOrderItFailed() {
        let a = made(30, "armed"), b = made(20, "armed"), c = made(10, "armed")
        var marks = UploadRules.Marks()
        for event in [b, c, a] { marks.noteFailure(.upload(event)) }
        XCTAssertEqual(handedOut([c, b, a], marks), ids([b, c, a]), "in the order they failed")
        marks.noteFailure(.upload(b))
        XCTAssertEqual(handedOut([c, b, a], marks), ids([c, a, b]), "one that fails again, last")
    }

    /// Of the trips that failed, the newest in the log goes before the rest, which go by when they failed: not the last to
    /// fail, and not the one with the latest date (a clock set back before it was made).
    func testTheNewestTripThatFailedGoesBeforeTheOthers() {
        let newest = made(60), b = made(20), a = made(30)
        var marks = UploadRules.Marks()
        for event in [b, newest, a] { marks.noteFailure(.upload(event)) }
        XCTAssertEqual(handedOut([newest, b, a], marks), ids([newest, b, a]), "the newest in the log, then as they failed")
        marks.noteFailure(.upload(b))
        XCTAssertEqual(handedOut([newest, b, a], marks), ids([newest, a, b]), "one that fails again, last, and the newest first still")
    }

    /// A disarm's record and its owed alert each have a mark of their own, and one's going leaves the other's. Red: neither had one.
    func testARecordAndItsOwedAlertEachHaveAMark() {
        let disarm = made(10, "disarmed")
        var marks = UploadRules.Marks()
        marks.noteFailure(.upload(disarm))
        XCTAssertNotNil(marks.number(Work.upload(disarm).piece), "the record's mark")
        XCTAssertNil(marks.number(Work.alert(disarm).piece), "its alert has not failed")
        marks.noteFailure(.alert(disarm))
        XCTAssertNotNil(marks.number(Work.alert(disarm).piece), "now it has")
        XCTAssertNotEqual(marks.number(Work.alert(disarm).piece), marks.number(Work.upload(disarm).piece), "a mark of its own")
        marks.keep { piece, _ in piece.alert }
        XCTAssertNil(marks.number(Work.upload(disarm).piece), "the record's goes")
        XCTAssertNotNil(marks.number(Work.alert(disarm).piece), "its alert's stays")
    }

    /// Only a save that was tried, and that Malinois still allowed, can fail. Red: whatever did not land counted.
    func testWhatMalinoisStoppedOrNeverSentHasNotFailed() {
        XCTAssertEqual(UploadRules.end(landed: false, tried: true, stillAllowed: true), .failed, "a save that did not go through")
        XCTAssertEqual(UploadRules.end(landed: false, tried: true, stillAllowed: false), .stopped, "Malinois stopped it")
        XCTAssertEqual(UploadRules.end(landed: false, tried: false, stillAllowed: true), .stopped, "it was never sent")
        XCTAssertEqual(UploadRules.end(landed: true, tried: true, stillAllowed: false), .landed, "iCloud has it")
    }

    /// What is an answer, and so no sign of an outage: a refusal, whatever its reason. None is a save that ran out of time, lost its path
    /// or was put off, nor one that met the account's "temporarily unavailable"; and one of these among an upload's saves is enough.
    func testARefusalIsAnAnswerAndATimeoutIsNone() {
        let answers: [CKError.Code] = [.quotaExceeded, .serverRejectedRequest, .permissionFailure, .limitExceeded, .zoneNotFound, .invalidArguments]
        let none: [CKError.Code] = [.networkFailure, .networkUnavailable, .serverResponseLost, .serviceUnavailable, .requestRateLimited,
                                    .zoneBusy, .accountTemporarilyUnavailable, .internalError]   // the last: a save that ended without a word on its record
        for code in answers { XCTAssertTrue(CloudExfiltrator.wereAnswered([CKError(code)]), "an answer: \(code.rawValue)") }
        for code in none { XCTAssertFalse(CloudExfiltrator.wereAnswered([CKError(code)]), "no answer: \(code.rawValue)") }
        // The same inside a partial failure, as CloudKit hands over a record's own error.
        func inPart(_ code: CKError.Code) -> CKError {
            CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [CKRecord.ID(recordName: "x"): CKError(code)]])
        }
        for code in answers { XCTAssertTrue(CloudExfiltrator.wereAnswered([inPart(code)]), "an answer, in part: \(code.rawValue)") }
        for code in none { XCTAssertFalse(CloudExfiltrator.wereAnswered([inPart(code)]), "no answer, in part: \(code.rawValue)") }
        XCTAssertFalse(CloudExfiltrator.wereAnswered([CKError(.quotaExceeded), CKError(.networkFailure)]), "one save without an answer")
        XCTAssertFalse(CloudExfiltrator.wereAnswered([]), "nothing failed")
    }

    // MARK: - Through the run

    /// What the stand-in for iCloud answers an upload.
    private enum Answer {
        case lands
        /// No answer in time: no wait is named, and three in a row end a pass.
        case noAnswer
        /// Turned down: an answer, which ends no pass.
        case refused
        /// "Try again later": it ends the pass, and is given at once, before those beside it.
        case wait
    }

    /// The uploads a phone's runs hand out, pass by pass. Three go at once and may begin in any order, so a test asks for
    /// what is among a pass's first three, not for the first; each takes a moment, so that the three have begun before a
    /// fourth can.
    @MainActor
    private final class Passes {
        private(set) var tried: [[UUID]] = []
        var networkWorks = true   // false: no upload gets an answer, whatever `answer` says
        private var watches: [AnyCancellable] = []

        init(_ phone: Item265Phone, answer: @escaping @MainActor (Event) -> Answer) {
            watches.append(phone.engine.$pendingSweepActive.sink { [weak self] in if $0 { self?.tried.append([]) } })
            watches.append(phone.engine.$pendingSweepWaiting.sink { [weak self] in if $0 { self?.tried.append([]) } })
            phone.engine.sweepUploadForTesting = { [weak self] event in
                self?.note(event.id)
                let given = self?.networkWorks == false ? .noAnswer : answer(event)
                if case .wait = given { return (.localOnly, CloudExfiltrator.TransientFailure(retryAfter: 0.05)) }
                try? await Task.sleep(nanoseconds: 30_000_000)
                switch given {
                case .lands: return (.synced, nil)
                case .noAnswer: return (.localOnly, CloudExfiltrator.TransientFailure(retryAfter: nil))
                case .refused, .wait: return (.localOnly, nil)
                }
            }
        }

        private func note(_ id: UUID) {
            if tried.isEmpty { tried.append([]) }
            tried[tried.count - 1].append(id)
        }

        /// Whether `event` is among the first three of pass `pass`, counted from 0 over every run.
        func began(_ pass: Int, with event: Event) -> Bool {
            tried.indices.contains(pass) && tried[pass].prefix(3).contains(event.id)
        }
    }

    /// A phone whose launch's own run and read have ended, its runs' waits cut short.
    private func settledPhone() async throws -> Item265Phone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sweepWaitFloor = 0.05
        timing.sweepWaitCeiling = 0.2
        let phone = try await Rig.phone(timing: timing)
        let settled = await Rig.waitUntil(timeout: 10) {
            phone.engine.launchPullsEndedForTesting > 0 && !phone.engine.cloudRestoreInProgress
                && !phone.engine.pendingSweepActive
        }
        XCTAssertTrue(settled, "the launch's run and read ended")
        phone.saves.reset()
        return phone
    }

    /// `count` incidents without files that wait to go up, a minute apart from `minutesAgo` on, the newest first.
    private func trips(_ count: Int, on phone: Item265Phone, from minutesAgo: Double = 300) throws -> [Event] {
        let start = Date().addingTimeInterval(-minutesAgo * 60)
        let made = try (0..<count).map { try Rig.evidence(phone, cameras: [], at: start.addingTimeInterval(Double($0) * 60)) }
        return Array(made.reversed())
    }

    private func status(_ kind: String, minutesAgo: Double, on phone: Item265Phone) -> Event {
        Rig.statusEntry(phone, kind, at: Date().addingTimeInterval(-minutesAgo * 60))
    }

    private func synced(_ event: Event, on phone: Item265Phone) -> Bool {
        Rig.logged(phone, event)?.cloudSyncState == .synced
    }

    private func mark(_ event: Event, on phone: Item265Phone) -> Int? {
        phone.engine.cloudCoordinator.uploadMarks.number(Work.upload(event).piece)
    }

    /// A run, to its end.
    private func runToItsEnd(_ phone: Item265Phone) async {
        await phone.engine.retryPendingSync()
        let ended = await Rig.waitUntil(timeout: 15) { !phone.engine.pendingSweepActive }
        XCTAssertTrue(ended, "the run ended")
    }

    /// Five new records that never get an answer and one older: the older goes in the second pass. Red: each pass began
    /// with the same five, and it never went.
    func testARecordBehindFiveThatNeverAnswerGoesInTheSecondPass() async throws {
        let phone = try await settledPhone()
        let events = try trips(6, on: phone)
        let older = events[5]
        let passes = Passes(phone) { $0.id == older.id ? .lands : .noAnswer }
        await runToItsEnd(phone)
        XCTAssertEqual(Set(passes.tried.first ?? []), Set(ids(Array(events[0..<5]))), "a control: the first pass tries the five")
        XCTAssertTrue(passes.began(1, with: older), "the second pass begins with the one not yet tried")
        XCTAssertTrue(synced(older, on: phone), "the older record reached iCloud")
    }

    /// Fifteen that never get an answer and one older: a run ends after three passes, and the next goes on where it
    /// stopped. Red: it never went.
    func testARecordBehindFifteenThatNeverAnswerGoesInTheSecondRun() async throws {
        let phone = try await settledPhone()
        let older = try trips(16, on: phone)[15]
        let passes = Passes(phone) { $0.id == older.id ? .lands : .noAnswer }
        await runToItsEnd(phone)
        XCTAssertFalse(synced(older, on: phone), "a control: one run is not enough")
        let next = passes.tried.count
        await runToItsEnd(phone)
        XCTAssertTrue(passes.began(next, with: older), "the second run goes on where the first stopped")
        XCTAssertTrue(synced(older, on: phone), "the older record reached iCloud")
    }

    /// Five disarms that never get an answer and an entry that has not been tried, on a line that works for the entry: it goes in the
    /// second pass. Red: the five filled every pass, in this run and in each one after it, and the entry was never tried.
    func testAnEntryNeverTriedHasItsTurnBehindFiveDisarmsThatNeverAnswer() async throws {
        let phone = try await settledPhone()
        let entry = status("thermalSerious", minutesAgo: 90, on: phone)
        for minutes in [50.0, 40, 30, 20, 10] { _ = status("disarmed", minutesAgo: minutes, on: phone) }
        let passes = Passes(phone) { $0.id == entry.id ? .lands : .noAnswer }
        await runToItsEnd(phone)
        XCTAssertFalse(passes.tried.first?.contains(entry.id) ?? true, "a control: the first pass tries the five")
        XCTAssertTrue(passes.tried.dropFirst().first?.contains(entry.id) ?? false, "the entry has its turn in the second pass")
        XCTAssertTrue(synced(entry, on: phone), "and reaches iCloud")
    }

    /// The same for a trip that failed before: the newest failed trip and four failed disarms get no answer, and an older trip would. Red:
    /// it stood behind all five in every pass.
    func testAnOlderFailedTripHasItsTurnBehindFourFailedEnds() async throws {
        let phone = try await settledPhone()
        let older = try trips(1, on: phone)[0]
        let disarms = [50.0, 40, 30, 20].map { status("disarmed", minutesAgo: $0, on: phone) }
        let newest = try trips(1, on: phone, from: 5)[0]
        for event in disarms + [newest, older] { phone.engine.cloudCoordinator.uploadMarks.noteFailure(.upload(event)) }
        let passes = Passes(phone) { $0.id == older.id ? .lands : .noAnswer }
        await runToItsEnd(phone)
        XCTAssertTrue(passes.tried.first?.contains(older.id) ?? false, "the older trip has its turn in the first pass")
        XCTAssertTrue(synced(older, on: phone), "and reaches iCloud")
    }

    /// One trip gets no answer in time, one lands, and the seven behind them are turned down one after another: each is an answer, so the
    /// pass goes on to the last. Red: three refusals after the one timeout ended the pass, as an outage would.
    func testRefusalsAfterOneTimeoutDoNotEndThePass() async throws {
        let phone = try await settledPhone()
        let events = try trips(9, on: phone)
        let passes = Passes(phone) { $0.id == events[0].id ? .noAnswer : $0.id == events[1].id ? .lands : .refused }
        await phone.engine.retryPendingSync()   // the first pass
        XCTAssertEqual(Set(passes.tried.first ?? []), Set(ids(events)), "each of the nine is tried in the same pass")
        await Rig.waitUntil(timeout: 15) { !phone.engine.pendingSweepActive }
    }

    /// Control: timeouts with refusals between them are an outage all the same once there are three: a refusal ends no row of failures, so
    /// a pass can't be drawn out by them.
    func testControlThreeTimeoutsEndThePassThoughRefusalsLieBetween() async throws {
        let phone = try await settledPhone()
        let events = try trips(16, on: phone)
        let unanswered = Set(events.enumerated().filter { $0.offset % 2 == 0 }.map(\.element.id))
        let passes = Passes(phone) { unanswered.contains($0.id) ? .noAnswer : .refused }
        await phone.engine.retryPendingSync()   // the first pass
        XCTAssertLessThan(passes.tried.first?.count ?? 99, 12, "the pass ends")
        await Rig.waitUntil(timeout: 15) { !phone.engine.pendingSweepActive }
    }

    /// The uploader's own answers, for each sort of save by itself: of eight pieces the first gets no answer and the seven others are
    /// turned down after it. Each of the seven is tried in the first pass. Red: the second refusal after the timeout ended it.
    func testWhatICloudTurnsDownEndsNoPassForAnySort() async throws {
        for sort in ["a trip's record", "a trip's photo", "an entry", "an owed alert"] {
            let phone = try await settledPhone()
            let (names, pieces) = try await eightWaiting(sort, on: phone)
            let silent = sort == "an owed alert" ? 4 : 0   // of the five alerts that may go first, the oldest goes first
            phone.saves.reset()
            let gate = Item265Gate()
            defer { gate.open() }
            let asked = Set(names)
            phone.saves.gate = { asked.subtracting([names[silent]]).contains($0.recordID.recordName) ? gate : nil }
            phone.saves.answer = { record in
                guard asked.contains(record.recordID.recordName) else { return nil }   // a photo's own trip lands
                return CKError(record.recordID.recordName == names[silent] ? .networkFailure : .serverRejectedRequest)
            }
            let pass = Task { await phone.engine.retryPendingSync() }
            let gaveUp = await Rig.waitUntil(timeout: 15) { phone.engine.cloudCoordinator.uploadMarks.number(pieces[silent]) != nil }
            XCTAssertTrue(gaveUp, "\(sort), a control: the one with no answer has failed")
            gate.open()
            await pass.value   // the first pass
            let tried = Set(phone.saves.attempts.flatMap { $0 })
            XCTAssertEqual(names.filter { !tried.contains($0) }.count, 0, "\(sort): each of the seven is tried in the same pass")
            phone.saves.answer = { _ in nil }   // the run ends
            await Rig.waitUntil(timeout: 25) { !phone.engine.pendingSweepActive }
        }
    }

    /// Eight pieces of one sort that wait to go up, the newest first: the names of the saves in question, and the pieces.
    private func eightWaiting(_ sort: String, on phone: Item265Phone) async throws -> (names: [String], pieces: [UploadRules.Piece]) {
        switch sort {
        case "a trip's record":
            let events = try trips(8, on: phone)
            return (events.map { "meta-v2-" + $0.id.uuidString }, events.map { Work.upload($0).piece })
        case "a trip's photo":
            let events = try (1...8).reversed().map { try Rig.evidence(phone, cameras: ["rear"], at: Date().addingTimeInterval(-Double($0) * 60)) }
            return (events.reversed().map { Rig.photoName($0, camera: "rear") }, events.reversed().map { Work.upload($0).piece })
        case "an entry":
            let events = (1...8).reversed().map { status("thermalSerious", minutesAgo: Double($0), on: phone) }
            return (events.reversed().map { "state-v2-" + $0.id.uuidString }, events.reversed().map { Work.upload($0).piece })
        default:
            let events = (1...8).reversed().map { status("disarmed", minutesAgo: Double($0), on: phone) }
            phone.saves.answer = { $0.recordID.recordName.hasPrefix("disarm-v2-") ? CKError(.serverRejectedRequest) : nil }
            for event in events { await phone.engine.exfiltrate(event) }
            XCTAssertEqual(phone.engine.cloudCoordinator.owedDisarmAlerts, ids(events), "a control: eight alerts are owed")
            return (events.reversed().map { "disarm-v2-" + $0.id.uuidString }, events.reversed().map { Work.alert($0).piece })
        }
    }

    /// After an outage a disarm, a cancelled countdown, four photos and an arm wait: the disarm and the cancel are among
    /// the first three. Red: they came behind the photos.
    func testAfterAnOutageADisarmAndACancelledCountdownGoFirst() async throws {
        let phone = try await settledPhone()
        _ = status("armed", minutesAgo: 90, on: phone)
        _ = try trips(4, on: phone, from: 80)
        let disarm = status("disarmed", minutesAgo: 60, on: phone)
        let cancel = status("armingCancelled", minutesAgo: 50, on: phone)
        let passes = Passes(phone) { _ in .lands }
        await runToItsEnd(phone)
        XCTAssertTrue(passes.began(0, with: disarm), "the disarm before the photos")
        XCTAssertTrue(passes.began(0, with: cancel), "the cancelled countdown before the photos")
    }

    /// iCloud asks for a wait while the disarm goes up: the next pass begins with the disarm again, not with the evidence
    /// that waits. Red: the first pass began with the evidence.
    func testADisarmThatFailedIsAmongTheFirstTriedAgain() async throws {
        let phone = try await settledPhone()
        let events = try trips(8, on: phone)
        let disarm = status("disarmed", minutesAgo: 60, on: phone)
        var asked = false
        let passes = Passes(phone) { event in
            guard event.id == disarm.id, !asked else { return .lands }
            asked = true
            return .wait
        }
        await runToItsEnd(phone)
        XCTAssertTrue(passes.began(0, with: disarm), "the first pass begins with the disarm")
        XCTAssertTrue(passes.began(1, with: disarm), "the second pass begins with it again")
        XCTAssertTrue(events.allSatisfy { synced($0, on: phone) } && synced(disarm, on: phone), "everything went")
    }

    /// Five records that never get an answer and an owed "disarmed" alert: the alert goes. Red: it came after every
    /// record, so it was never sent.
    func testAnOwedAlertWithFiveRecordsThatNeverAnswerGoes() async throws {
        let phone = try await settledPhone()
        let disarm = status("disarmed", minutesAgo: 1, on: phone)
        let alert = "disarm-v2-" + disarm.id.uuidString
        phone.saves.answer = { $0.recordID.recordName == alert ? CKError(.serverRejectedRequest) : nil }
        await phone.engine.exfiltrate(disarm)
        XCTAssertTrue(synced(disarm, on: phone), "a control: its record landed")
        XCTAssertEqual(phone.engine.cloudCoordinator.owedDisarmAlerts, [disarm.id], "a control: its alert is owed")
        _ = try trips(5, on: phone)
        phone.saves.reset()
        phone.saves.answer = { $0.recordID.recordName == alert ? nil : CKError(.networkFailure) }
        await phone.engine.retryPendingSync()
        await Rig.waitUntil(timeout: 20) { !phone.saves.landed(alert).isEmpty || !phone.engine.pendingSweepActive }
        XCTAssertEqual(phone.saves.landed(alert).count, 1, "the owed alert went")
        phone.saves.answer = { _ in nil }   // the run ends
        await Rig.waitUntil(timeout: 20) { !phone.engine.pendingSweepActive }
    }

    /// Evidence that arrives while its record's upload fails makes a record that has not failed: it is among the first of
    /// the next pass, before those that failed. Red: the pass began with the newest three again.
    func testEvidenceThatArrivesDuringAFailedUploadHasNotFailed() async throws {
        let phone = try await settledPhone()
        let changed = try trips(5, on: phone)[4]   // the last of the five the first pass tries
        let store = phone.store
        var arrived = false
        let passes = Passes(phone) { event in
            if event.id == changed.id, !arrived {
                arrived = true
                var richer = event
                richer.thumbnailData = Data(repeating: 0xD8, count: 64)
                store.update(richer)
            }
            return .noAnswer
        }
        await runToItsEnd(phone)
        XCTAssertNotNil(Rig.logged(phone, changed)?.thumbnailData, "a control: the evidence arrived")
        XCTAssertTrue(passes.began(1, with: changed), "the version that was not tried goes first")
    }

    /// A mark goes once its record lands by any way, once the record changes, and once it has left the log. Red: nothing
    /// had a mark.
    func testAMarkGoesWithItsReason() async throws {
        let phone = try await settledPhone()
        let events = try trips(3, on: phone)
        let passes = Passes(phone) { _ in .refused }
        await runToItsEnd(phone)
        XCTAssertEqual(passes.tried.flatMap { $0 }.count, 3, "a control: each was tried once")
        XCTAssertTrue(events.allSatisfy { mark($0, on: phone) != nil }, "each has a mark")
        phone.engine.sweepUploadForTesting = nil
        await phone.engine.exfiltrate(events[0])   // no run's upload: a trip's own, say
        XCTAssertNil(mark(events[0], on: phone), "one that landed has none")
        var richer = events[1]
        richer.thumbnailData = Data(repeating: 0xD8, count: 64)
        phone.store.update(richer)
        XCTAssertNil(mark(events[1], on: phone), "one that changed has none")
        XCTAssertNotNil(mark(events[2], on: phone), "the one that still waits keeps it")
        phone.engine.cloudCoordinator.pruneUploadMarks(in: [])
        XCTAssertNil(mark(events[2], on: phone), "one that left the log has none")
    }

    /// The case the order is for, through the uploader itself: six trips with a photo each, every record lands, and the five
    /// newest photos never get an answer. The sixth trip's photo goes. (Written after the change; in 1.16 it never went.)
    func testAPhotoBehindFiveThatNeverAnswerGoes() async throws {
        let phone = try await settledPhone()
        let start = Date().addingTimeInterval(-3_600)
        let events = try (0..<6).map { try Rig.evidence(phone, cameras: ["rear"], at: start.addingTimeInterval(Double($0) * 60)) }
        let older = events[0]
        let stuck = Set(events[1...].map { Rig.photoName($0, camera: "rear") })
        phone.saves.answer = { stuck.contains($0.recordID.recordName) ? CKError(.networkFailure) : nil }
        await phone.engine.retryPendingSync()
        XCTAssertFalse(synced(older, on: phone), "a control: the first pass does not reach it")
        await Rig.waitUntil(timeout: 25) { self.synced(older, on: phone) || !phone.engine.pendingSweepActive }
        XCTAssertTrue(synced(older, on: phone), "the older photo went")
        XCTAssertEqual(phone.saves.landed(Rig.photoName(older, camera: "rear")).count, 1, "the photo itself, once, not its record alone")
        phone.saves.answer = { _ in nil }   // the run ends
        await Rig.waitUntil(timeout: 25) { !phone.engine.pendingSweepActive }
    }

    /// The uploader's own answers are what a mark goes by, not only the stand-in's: a trip whose record lands and whose
    /// photo gets no answer has failed, and so has a status entry that gets none.
    func testWhatTheUploaderCouldNotSendHasAMark() async throws {
        let phone = try await settledPhone()
        let trip = try Rig.evidence(phone, cameras: ["rear"], at: Date().addingTimeInterval(-600))
        let arm = status("armed", minutesAgo: 5, on: phone)
        let unanswered = [Rig.photoName(trip, camera: "rear"), "state-v2-" + arm.id.uuidString]
        phone.saves.answer = { unanswered.contains($0.recordID.recordName) ? CKError(.networkFailure) : nil }
        await phone.engine.retryPendingSync()   // the first pass
        XCTAssertEqual(phone.saves.landed("meta-v2-" + trip.id.uuidString).count, 1, "a control: the trip's record landed")
        XCTAssertNotNil(mark(trip, on: phone), "a trip whose photo got no answer has a mark")
        XCTAssertNotNil(mark(arm, on: phone), "so has a status entry that got none")
        phone.saves.answer = { _ in nil }   // the run ends
        await Rig.waitUntil(timeout: 25) { !phone.engine.pendingSweepActive }
    }

    /// Control: a run that Malinois stops, by iOS's account notice or by turning backup off, marks nothing it had under
    /// way, and nothing it had under way counts as sent: after the account notice not even a save that went through, since nobody
    /// knows whose iCloud took it. With backup off, a trip that was still to come is not begun.
    func testControlAStoppedRunMarksNothing() async throws {
        let stops: [(stop: String, answer: CKError?)] = [("the account notice", CKError(.networkFailure)), ("the account notice", nil),
                                                         ("backup turned off", CKError(.networkFailure))]
        for (stop, answer) in stops {
            let phone = try await settledPhone()
            let waiting = try trips(4, on: phone), events = waiting.prefix(3)   // the newest three go first
            let gate = Item265Gate()
            defer { gate.open() }
            phone.saves.gate = { _ in gate }
            let underWayNames = Set(events.map { "meta-v2-" + $0.id.uuidString })
            phone.saves.answer = { underWayNames.contains($0.recordID.recordName) ? answer : nil }
            let started = Task { await phone.engine.retryPendingSync() }
            let underWay = await Rig.waitUntil(timeout: 5) { phone.saves.attempts.count == 3 }
            XCTAssertTrue(underWay, "three uploads under way")
            XCTAssertEqual(Set(phone.saves.attempts.flatMap { $0 }), underWayNames, "a control: the newest three")
            if stop == "the account notice" {
                phone.cloud.accountIdentityForTesting = { nil }   // nobody is signed in yet: named, the account would bring the next run (1.18)
                phone.cloud.noteAccountChanged()
            } else {
                phone.settings.cloudBackup = false
            }
            gate.open()
            await started.value
            await Rig.waitUntil(timeout: 10) { !phone.engine.pendingSweepActive }
            XCTAssertTrue(events.allSatisfy { mark($0, on: phone) == nil }, "\(stop): a stop marks nothing")
            XCTAssertFalse(events.contains { synced($0, on: phone) }, "\(stop), \(answer == nil ? "saved" : "failed"): nor does it count as sent")
            if stop == "backup turned off" { XCTAssertEqual(phone.saves.attempts.count, 3, "the fourth is not begun") }
        }
    }

    /// Control: an upload whose own account lookup failed was never sent, so it has no mark, a trip's or a status entry's.
    func testControlAnUploadThatWasNeverSentHasNoMark() async throws {
        let phone = try await settledPhone()
        let trip = try trips(1, on: phone)[0]
        let arm = status("armed", minutesAgo: 5, on: phone)
        var lookups = 0
        phone.cloud.accountIdentityForTesting = {
            lookups += 1
            if lookups == 1 { return "account-a" }   // the pass's own
            throw CKError(.networkFailure)
        }
        await runToItsEnd(phone)
        XCTAssertGreaterThan(lookups, 2, "each upload asked for itself")
        XCTAssertEqual(phone.saves.attempts.count, 0, "nothing was sent")
        XCTAssertNil(mark(trip, on: phone), "a trip never sent has not failed")
        XCTAssertNil(mark(arm, on: phone), "nor has a status entry")
    }

    /// Control: one disarm that always fails costs a pass one of its three failures in a row and no more: the evidence
    /// behind it goes in the same pass, in the first run and in one after it.
    func testControlADisarmThatAlwaysFailsHoldsNoEvidenceBack() async throws {
        let phone = try await settledPhone()
        let disarm = status("disarmed", minutesAgo: 10, on: phone)
        let before = try trips(5, on: phone)
        let passes = Passes(phone) { $0.id == disarm.id ? .noAnswer : .lands }
        await runToItsEnd(phone)
        XCTAssertTrue(before.allSatisfy { passes.tried[0].contains($0.id) }, "the evidence in the same pass")
        let after = try trips(5, on: phone, from: 5)
        let next = passes.tried.count
        await runToItsEnd(phone)
        XCTAssertTrue(after.allSatisfy { passes.tried[next].contains($0.id) }, "and in the next run's first pass")
        XCTAssertFalse(synced(disarm, on: phone), "a control: the disarm still fails")
    }

    /// Control: twelve disarms that never get an answer hold a trip back for one pass at most.
    func testControlManyDisarmsThatNeverAnswerHoldATripBackForOnePassAtMost() async throws {
        let phone = try await settledPhone()
        let trip = try trips(1, on: phone)[0]
        for minutes in stride(from: 240.0, to: 120, by: -10) { _ = status("disarmed", minutesAgo: minutes, on: phone) }
        let passes = Passes(phone) { $0.id == trip.id ? .lands : .noAnswer }
        await runToItsEnd(phone)
        XCTAssertTrue(passes.tried.prefix(2).contains { $0.contains(trip.id) }, "the trip goes by the second pass")
    }

    /// Ten trips that failed again and again on a network that lets nothing through, then a new one that fails too: once the
    /// network works, the new one is among the first. It shows who has the phone, and the connection may be short.
    func testAfterALongOutageTheLatestTripGoesFirst() async throws {
        let phone = try await settledPhone()
        _ = try trips(10, on: phone)
        let passes = Passes(phone) { _ in .lands }
        passes.networkWorks = false
        await runToItsEnd(phone)
        let latest = try trips(1, on: phone, from: 1)[0]
        await runToItsEnd(phone)
        XCTAssertNotNil(mark(latest, on: phone), "a control: the latest trip failed too")
        passes.networkWorks = true
        let next = passes.tried.count
        await runToItsEnd(phone)
        XCTAssertTrue(passes.began(next, with: latest), "the latest trip is among the first once the network works")
    }

    /// Control: ten older trips that failed twenty times each, then five new ones that never get an answer on a line that
    /// works for the rest: the older ones have their turn in the second pass.
    func testControlOlderTripsHaveTheirTurnBehindFiveNewOnesThatNeverAnswer() async throws {
        let phone = try await settledPhone()
        let older = try trips(10, on: phone)
        for _ in 0..<20 { for trip in older { phone.engine.cloudCoordinator.uploadMarks.noteFailure(.upload(trip)) } }
        let stuck = Set(ids(try trips(5, on: phone, from: 60)))
        let passes = Passes(phone) { stuck.contains($0.id) ? .noAnswer : .lands }
        await runToItsEnd(phone)
        XCTAssertEqual(Set(passes.tried.first ?? []), stuck, "a control: the first pass tries the five new ones")
        XCTAssertTrue(older.contains { passes.began(1, with: $0) }, "an older trip has its turn in the second pass")
        XCTAssertTrue(older.allSatisfy { synced($0, on: phone) }, "and all of them went")
    }

    /// A disarm and the newest trip, both failing again, take two of the first three places and no more: the third is for
    /// the one that failed longest ago, and it lands in the same pass. Red: the newest trip had no place in front.
    func testTheThirdPlaceIsForTheOneThatFailedLongestAgo() async throws {
        let phone = try await settledPhone()
        let older = try trips(3, on: phone), newer = try trips(2, on: phone, from: 60)
        let disarm = status("disarmed", minutesAgo: 30, on: phone)
        for event in [older[2], older[1], older[0], newer[1], newer[0], disarm] {
            phone.engine.cloudCoordinator.uploadMarks.noteFailure(.upload(event))
        }
        let stuck = Set(ids(newer + [disarm]))
        let passes = Passes(phone) { stuck.contains($0.id) ? .noAnswer : .lands }
        await phone.engine.retryPendingSync()   // the first pass
        XCTAssertTrue(passes.began(0, with: disarm) && passes.began(0, with: newer[0]), "the newest disarm and the newest trip among the first three")
        XCTAssertTrue(passes.began(0, with: older[2]), "the third place is for the one that failed longest ago")
        XCTAssertTrue(synced(older[2], on: phone), "and it lands in the same pass")
        await Rig.waitUntil(timeout: 15) { !phone.engine.pendingSweepActive }
    }

    /// Control: a new trip goes before everything that failed.
    func testControlANewTripGoesBeforeWhatFailed() async throws {
        let phone = try await settledPhone()
        _ = try trips(5, on: phone)
        let passes = Passes(phone) { _ in .noAnswer }
        await runToItsEnd(phone)
        let new = try trips(1, on: phone, from: 1)[0]
        let next = passes.tried.count
        await runToItsEnd(phone)
        XCTAssertTrue(passes.began(next, with: new), "the new trip before what failed")
    }

    /// Control: an interruption that failed goes before the arms not yet tried, so that no other phone reads an arm without
    /// its end and lists this one as armed. A newer trip that failed too has the place in front of them.
    func testControlAnInterruptionThatFailedGoesBeforeTheArmsNotYetTried() async throws {
        let phone = try await settledPhone()
        for minutes in [120.0, 110, 100, 90] { _ = status("armed", minutesAgo: minutes, on: phone) }
        let at = Date().addingTimeInterval(-60 * 60)
        let interruption = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending, interrupted: true)
        phone.enrollment.registerLocalEvent(interruption)
        phone.store.add(interruption)
        let trip = try trips(1, on: phone, from: 30)[0]
        for event in [interruption, trip] { phone.engine.cloudCoordinator.uploadMarks.noteFailure(.upload(event)) }
        let passes = Passes(phone) { _ in .lands }
        await runToItsEnd(phone)
        XCTAssertTrue(passes.began(0, with: interruption), "the end before the arms")
    }

    /// Control: a backlog of late disarms sends one alert, the newest's, taken over the whole pass, in front or not.
    func testControlSevenLateDisarmsSendOneAlert() async throws {
        let phone = try await settledPhone()
        let disarms = (1...7).map { status("disarmed", minutesAgo: Double(8 - $0) * 60, on: phone) }   // the newest last
        phone.engine.sweepUploadForTesting = { _ in (.synced, nil) }
        await runToItsEnd(phone)
        let alerts = disarms.map { phone.engine.sweepDisarmSignalsForTesting[$0.id] ?? false }
        XCTAssertEqual(alerts, [false, false, false, false, false, false, true], "one alert, the newest's")
        XCTAssertEqual(phone.engine.sweepStandInAlertsForTesting, [], "and none in its place")
    }
}
