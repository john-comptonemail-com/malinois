//
//  Item290ArmedLaunchTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 1's third test (docs/design/1.17/armed-session.md, section 5 and Appendix E):
//  what a launch does with what an earlier run of Malinois left. The table has a row for every mix: which of four marks were
//  left, whether a departure had its record, and whether the iPhone started up again meanwhile. It says which mark wins,
//  which record is owed, and which marks go. Three questions are not the table's, and are asked apart: whether a launch may
//  act at all, whether the re-arm it owes may start, and when the 90 seconds are counted. Written on 1.16.1's code and true
//  of it, from the design's words and not from the code's.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290ArmedLaunchTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Launch")
        Item265SealedStore.begin()
    }

    override func tearDown() {
        Item265SealedStore.end()
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The table

    /// The rows (`Item290LaunchTable`).
    private typealias Row = Item290LaunchTable.Row
    private static let rows = Item290LaunchTable.rows

    /// The table is whole: 96 rows, no mix twice, and its totals those counted from the design: 32 stops of an armed session, 16 of
    /// a re-arm's countdown, 6 quiet entries (3 until stage 7), 42 with no record, and a re-arm owed after 84.
    func testTheTableHasARowForEveryMix() {
        XCTAssertEqual(Self.rows.count, 96)
        XCTAssertEqual(Set(Self.rows.map(\.name)).count, 96, "each mix once")
        let records = Dictionary(grouping: Self.rows, by: \.record).mapValues(\.count)
        XCTAssertEqual(records, ["stop": 32, "again": 16, "quiet": 6, "-": 42])
        XCTAssertEqual(Self.rows.filter(\.owed).count, 84)
    }

    /// The armed mark wins over every other: 48 rows. Home says that an armed session was interrupted.
    func testAnArmedSessionThatWasStopped() throws {
        try check(Self.rows.filter { $0.marks.contains(.armed) }, count: 48)
    }

    /// With no armed mark, a stopped re-arm's countdown is the next: 24 rows.
    func testAReArmsCountdownThatWasStopped() throws {
        try check(Self.rows.filter { !$0.marks.contains(.armed) && $0.marks.contains(.reArming) }, count: 24)
    }

    /// A re-arm still owed from an earlier launch, whose stop has its record: 12 rows, none with another.
    func testAReArmStillOwed() throws {
        try check(Self.rows.filter { $0.marks.isDisjoint(with: [.armed, .reArming]) && $0.marks.contains(.reArmOwed) }, count: 12)
    }

    /// The owner's own countdown, which never re-arms by itself, and nothing left at all: 12 rows.
    func testTheOwnersCountdownThatWasStoppedAndNoMarkAtAll() throws {
        try check(Self.rows.filter { $0.marks.isDisjoint(with: [.armed, .reArming, .reArmOwed]) }, count: 12)
    }

    private func check(_ rows: [Row], count: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(rows.count, count, "the rows - a control", file: file, line: line)
        for row in rows {
            let found = try Item290ArmedRig.openedAgain(after: try stop(row))
            XCTAssertEqual(found.says, row.says, "the record owed: \(row.name)", file: file, line: line)   // with its cause
            var left: Set<Item290Mark> = row.owed ? [.reArmOwed] : []
            if row.leftScreen, !row.departureGoes { left.insert(.leftScreen) }
            XCTAssertEqual(Set(found.marks.keys), left, "the marks after: \(row.name)", file: file, line: line)
            XCTAssertEqual(found.homeSaysInterrupted, row.marks.contains(.armed), "Home's line: \(row.name)", file: file, line: line)
        }
    }

    /// What `row` finds on disk: a log with an armed session, its departure's record when it left the screen, and the row's marks.
    private func stop(_ row: Row) throws -> Item290Stop {
        let now = try XCTUnwrap(BootStamp.current(), "the start-up time - a control")
        let session = UUID()
        var log = [Event(id: session, startDate: Date(timeIntervalSinceNow: -600), endDate: Date(timeIntervalSinceNow: -600),
                         triggeredSensors: [], cloudSyncState: .pending, stateChange: "armed")]
        if row.leftScreen {
            log.insert(Event(startDate: Date(timeIntervalSinceNow: -300), endDate: Date(timeIntervalSinceNow: -300),
                             triggeredSensors: [], cloudSyncState: .pending, interrupted: true,
                             interruptionCause: InterruptionCause.backgrounded.rawValue), at: 0)
        }
        for index in log.indices { log[index].armedSession = session.uuidString }
        var marks: [Item290Mark: NSObject] = [.lastRan: NSNumber(value: Date().timeIntervalSince1970 - 60)]
        for mark in row.marks { marks[mark] = NSNumber(value: true) }
        if row.marks.contains(.armed) {
            marks[.armed] = NSNumber(value: 0.5)
            marks[.session] = session.uuidString as NSString
        }
        if row.leftScreen { marks[.leftScreen] = NSNumber(value: true) }
        switch row.between {
        case .nothing:
            marks[.startUp] = NSNumber(value: now.bootTime)
            marks[.startUpRead] = NSNumber(value: now.takenAt)
        case .restart:   // armed before the iPhone's present start-up: that one was a day earlier
            marks[.startUp] = NSNumber(value: now.bootTime - 86_400)
            marks[.startUpRead] = NSNumber(value: now.bootTime - 3_600)
        case .unknown:
            break
        }
        return Item290Stop(after: row.name, marks: marks, journal: nil, log: try JSONEncoder().encode(log))
    }

    // MARK: - May it act?

    /// A launch on a locked phone, a push's say, changes nothing and records nothing, whichever marks were left; once Malinois is on
    /// screen it does its part.
    func testALockedLaunchLeavesEveryMarkUntilItIsOnScreen() throws {
        let rows = Self.rows.filter { !$0.leftScreen && $0.between == .nothing }
        XCTAssertEqual(rows.count, 16, "every mix of the marks - a control")
        for row in rows {
            let stop = try stop(row)
            let (phone, _) = try Item290ArmedRig.launch(after: stop, unlocked: false)
            XCTAssertEqual(Item290Mark.saved(), stop.marks, "nothing touched while locked: \(row.name)")
            XCTAssertEqual(phone.store.events.map(\.id), stop.records.map(\.id), "nothing recorded while locked: \(row.name)")
            phone.engine.handleScenePhase(true)
            let found = Item290Found(before: stop.records, events: phone.store.events, marks: Item290Mark.saved(),
                                     homeSaysInterrupted: phone.engine.recoveredInterruptedSession)
            XCTAssertEqual(found.says, row.says, "once on screen: \(row.name)")
        }
    }

    /// It does its part once, though three signals say that the phone can be read: Malinois on screen, on screen again, and the
    /// unlock. The re-arm's countdown runs by the second, and a second pass would take its mark for another stop.
    func testALaunchActsOnceForThreeSignals() throws {
        let row = try XCTUnwrap(Self.rows.first { $0.marks == [.armed] && !$0.leftScreen && $0.between == .nothing }, "the row - a control")
        let (phone, _) = try Item290ArmedRig.launch(after: try stop(row), entitlements: ProEntitlements(resolvedAs: .trial), unlocked: false)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.state, .arming, "the re-arm's countdown runs - a control")
        phone.engine.handleScenePhase(true)
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        Item290ArmedRig.pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(phone.store.events.filter { $0.interrupted == true }.count, 1, "one stop, one record")
        XCTAssertEqual(phone.engine.state, .arming, "and one countdown, which goes on")
    }

    // MARK: - May the re-arm start?

    /// A re-arm that has to wait, for Pro, a PIN recovery or the settings, was not tried: it stays owed, and the time of the last
    /// try stays as it was, or the wait itself would use up the 90 seconds. The PIN recovery's end
    /// asks again, and then the settings' reading, which starts it. (Pro's answer asks in the two tests on the 90 seconds, the
    /// screen in the next one.)
    func testAReArmHeldBackIsNotATryAndStartsWhenTheLastWaitEnds() throws {
        let settings = try Item265SealedStore.sealedSettings()
        MonitoringEngine.recoveryPendingForTesting = true
        let entitlements = ProEntitlements.unresolvedForTesting()
        let (phone, _) = try Item290ArmedRig.launch(after: owed(), entitlements: entitlements, settings: settings)
        func waits(_ why: String) {
            Item290ArmedRig.pump(until: { phone.engine.state != .disarmed }, timeout: 0.3)
            XCTAssertEqual(phone.engine.state, .disarmed, "not started: \(why)")
            XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "still owed: \(why)")
            XCTAssertNil(Item290Mark.saved()[.lastReArm], "not a try: \(why)")
        }
        waits("Pro is not known")
        phone.engine.handleScenePhase(true)
        waits("Pro is not known, Malinois on screen again")
        entitlements.resolveForTesting(as: .trial)
        waits("a PIN recovery is under way")
        MonitoringEngine.recoveryPendingForTesting = false
        phone.engine.noteRecoveryFinished(nil)
        waits("the settings are not read yet")
        Item265SealedStore.unseal(settings)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .arming }, timeout: 3), "the settings' reading starts it")
        XCTAssertTrue(phone.engine.armWasAutoRecovered, "the automatic re-arm")
        XCTAssertNil(Item290Mark.saved()[.reArmOwed], "owed no more")
        XCTAssertNotNil(Item290Mark.saved()[.lastReArm], "a try")
    }

    /// Malinois coming on screen asks as well, so that a re-arm whose own signal was missed is not owed for good.
    func testComingOnScreenAsksForAReArmStillOwed() throws {
        MonitoringEngine.recoveryPendingForTesting = true
        let (phone, _) = try Item290ArmedRig.launch(after: owed(), entitlements: ProEntitlements(resolvedAs: .trial))
        Item290ArmedRig.pump(until: { phone.engine.state != .disarmed }, timeout: 0.3)
        XCTAssertEqual(phone.engine.state, .disarmed, "held back by a PIN recovery - a control")
        MonitoringEngine.recoveryPendingForTesting = false   // ended, and nothing said so
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.state, .arming, "started as Malinois comes on screen")
        XCTAssertNil(Item290Mark.saved()[.reArmOwed], "owed no more")
    }

    // MARK: - The 90 seconds

    /// The 90 seconds are counted when the re-arm is tried, not when Malinois starts: one launched 88 seconds after the last one had
    /// armed the phone, whose Pro answer takes more than another two seconds, re-arms.
    func testTheNinetySecondsAreCountedAtTheTry() throws {
        let entitlements = ProEntitlements.unresolvedForTesting()
        let tried = Date().addingTimeInterval(-148)
        let (phone, _) = try Item290ArmedRig.launch(after: owed(lastTry: 148), entitlements: entitlements, grace: 60)
        XCTAssertLessThan(Date().timeIntervalSince(tried), 150,
                          "started within the 90 seconds and the arming delay's 60, so a check made then would decline - a control")
        Item290ArmedRig.pump(until: { false }, timeout: 2.5)
        XCTAssertEqual(phone.engine.state, .disarmed, "it waits for Pro - a control")
        entitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .arming || phone.engine.reArmSkipped }, timeout: 3), "tried")
        XCTAssertEqual(phone.engine.state, .arming, "more than 90 seconds by then")
        XCTAssertFalse(phone.engine.reArmSkipped)
    }

    /// Within the 90 seconds it is declined, once, with its entry; and that ends the count of the tries: what comes next is an arm its owner begins, whose
    /// first stop is no second one of this loop (117c-5; until then a declined try counted as the last one).
    func testADeclinedTryIsSaidAndEndsTheCount() throws {
        let entitlements = ProEntitlements.unresolvedForTesting()
        let stop = owed(lastTry: 60)
        let (phone, _) = try Item290ArmedRig.launch(after: stop, entitlements: entitlements)
        entitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.reArmSkipped }, timeout: 3), "declined")
        XCTAssertEqual(phone.engine.state, .disarmed)
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == "reArmSkipped" }.count, 1, "its entry")
        XCTAssertNil(Item290Mark.saved()[.reArmOwed], "the try is used up")
        XCTAssertNil(Item290Mark.saved()[.lastReArm], "and so is the count")
    }

    /// A phone that owes a re-arm, the last one tried `lastTry` seconds ago, or never.
    private func owed(lastTry: TimeInterval? = nil) -> Item290Stop {
        var marks: [Item290Mark: NSObject] = [.reArmOwed: NSNumber(value: true)]
        if let lastTry { marks[.lastReArm] = NSNumber(value: Date().timeIntervalSince1970 - lastTry) }
        return Item290Stop(after: "a launch that never came on screen", marks: marks, journal: nil, log: nil)
    }
}
