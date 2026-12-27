//
//  Item290PINWaitTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, full-200 and audit-17 (ruled 2026-12-23): the wait after wrong PINs is kept with the time the iPhone had
//  been awake since it started. After a restart that clock begins again, and the wait was passed over while it stood below the
//  wait's own time; nothing deleted it, so it came back once the clock had passed that point, and the right PIN was refused for
//  up to an hour. A wait is now deleted once it has run out or once it is certain that the iPhone has restarted since, at every
//  start and return of Malinois too; how long the iPhone had slept is kept beside it, which tells a restart in more cases.
//  Written before the change, red at that commit; the tests named as guards pass on both sides.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290PINWaitTests: XCTestCase {

    private static let pin = "4821"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290PINWait")
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            KeychainService.clocksForTesting = nil
            KeychainService.wipeStalePINData()
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - After a restart

    /// Malinois was opened soon after the restart, when the clock still stood below the wait's own time, and is open again as the
    /// clock passes it: the right PIN is taken. Red: the old wait is back, for most of an hour.
    func testAWaitFoundStaleDoesNotComeBack() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        restart(awake: 40, asleep: 0)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "a control: not yet at the wait's own time")
        restart(awake: 50_100, asleep: 260_000)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "the old wait doesn't come back")
        XCTAssertEqual(KeychainService.verifyEntry(Self.pin), .correct, "the right PIN is taken")
    }

    /// Nobody opened Malinois before the clock had passed the wait's own time. The iPhone has slept less since its start than it had
    /// when the wait was set, which only a restart can bring about. Red: refused.
    func testAWaitFromAnEarlierStartIsKnownByTheSleep() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        restart(awake: 50_100, asleep: 30_000)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "a wait of an earlier start")
        XCTAssertEqual(KeychainService.verifyEntry(Self.pin), .correct, "the right PIN is taken")
    }

    /// A wait that ran out is gone for good, whatever comes after: here a restart, and nobody opened Malinois until the clock stood
    /// inside the old wait again, with more sleep than then. Red: refused.
    func testAWaitThatRanOutDoesNotComeBack() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        KeychainService.clocksForTesting = (awake: 53_601, asleep: 200_000)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "a control: it ran out")
        restart(awake: 50_100, asleep: 400_000)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "and doesn't come back")
    }

    /// Malinois looks at each start of its own, though no PIN pad shows. Red: nothing looks.
    func testAStartOfMalinoisDeletesAWaitOfAnEarlierStart() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        restart(awake: 40, asleep: 0)
        _ = Item265ArmingRig.phone()
        XCTAssertNil(KeychainService.lockoutValueForTesting, "deleted at the start")
    }

    /// And at each return to the screen: here the wait ran out while Malinois was away. Red: nothing looks.
    func testAReturnToTheScreenDeletesAWaitThatRanOut() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        let phone = Item265ArmingRig.phone()
        XCTAssertNotNil(KeychainService.lockoutValueForTesting, "a control: still running")
        KeychainService.clocksForTesting = (awake: 53_601, asleep: 210_000)
        phone.engine.handleScenePhase(true)
        XCTAssertNil(KeychainService.lockoutValueForTesting, "deleted at the return")
    }

    // MARK: - An hour that the computer rounds up

    /// The wait of an hour set at a time where its end is rounded up by a hair (about one in 140 is): it runs down, and is over after its hour. Red: it was taken for
    /// damage, and each look that came after a restart of Malinois set a fresh hour, even long after the first was over.
    func testAnHourThatIsRoundedUpRunsDownAndEnds() throws {
        let setAt: TimeInterval = 3_000 + 0x3p-41
        for (awake, left) in [(setAt, 3_600.0), (setAt + 1_800, 1_800), (setAt + 9_000, 0)] {
            try lockOut(awake: setAt, asleep: 0)
            restart(awake: awake, asleep: 0)
            XCTAssertEqual(KeychainService.lockoutRemaining(), left, accuracy: 1, "\(awake - setAt) s after it was set")
        }
        XCTAssertEqual(KeychainService.verifyEntry(Self.pin), .correct, "the right PIN is taken")
    }

    // MARK: - What stays (guards)

    /// Malinois closed and opened again, without a restart: the wait goes on, also where the iPhone slept meanwhile.
    func testAWaitOfThisStartGoesOn() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        for (awake, asleep) in [(50_000.0, 200_000.0), (50_100, 200_000), (50_100, 290_000)] {
            restart(awake: awake, asleep: asleep)
            XCTAssertEqual(KeychainService.lockoutRemaining(), 53_600 - awake, accuracy: 1, "awake \(awake), asleep \(asleep)")
            XCTAssertEqual(KeychainService.verifyEntry(Self.pin), .notChecked, "refused")
        }
        _ = Item265ArmingRig.phone()
        XCTAssertNotNil(KeychainService.lockoutValueForTesting, "a start of Malinois leaves it")
    }

    /// A wait that 1.16 wrote has no sleep beside it: as in 1.16, it is of an earlier start only while the clock stands below its own
    /// time. A record left from another wait says nothing of it. Found stale once, it is gone. Red: it comes back.
    func testAWaitThat116WroteIsReadAsBefore() throws {
        try lockOut(awake: 70_000, asleep: 500_000)
        KeychainService.writeLockoutValueForTesting("53600.0|50000.0")   // as 1.16 writes one, over 1.17's
        restart(awake: 50_100, asleep: 30_000)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 3_500, accuracy: 1, "its start can't be told: as before")
        restart(awake: 40, asleep: 0)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "a control: of an earlier start")
        restart(awake: 50_100, asleep: 600_000)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "and doesn't come back")
    }

    /// The oldest form, one time on the iPhone's own clock, is read as before and left where it is.
    func testTheOldestFormIsReadAsBefore() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        let ends = Date().timeIntervalSince1970 + 600
        KeychainService.writeLockoutValueForTesting(String(ends))
        restart(awake: 40, asleep: 0)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 600, accuracy: 2, "by the clock")
        KeychainService.writeLockoutValueForTesting(String(ends - 1_200))
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "over")
        XCTAssertNotNil(KeychainService.lockoutValueForTesting, "and left where it is")
    }

    /// 1.16 can come back through TestFlight: the wait is stored in the form it reads, two numbers, so it finds no damage there and
    /// sets no new wait.
    func testTheWaitIsStoredInTheFormThat116Reads() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        XCTAssertEqual(KeychainService.lockoutValueForTesting, "53600.0|50000.0")
    }

    /// The count of wrong PINs stays when a wait goes: the next wrong one earns the longest wait at once, and that wait is this
    /// start's.
    func testTheCountStaysWhenAWaitGoes() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        restart(awake: 40, asleep: 0)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "a control: the wait is of an earlier start")
        XCTAssertEqual(KeychainService.failedAttemptsValueForTesting, "12", "the count")
        XCTAssertEqual(KeychainService.verifyEntry("0000"), .wrong)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 3_600, accuracy: 1, "the longest wait")
        restart(awake: 60, asleep: 0)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 3_580, accuracy: 1, "of this start")
    }

    /// A damaged wait is replaced by a fresh one (item 144), which is of this start, and no longer after a restart. Red: it comes back.
    func testTheFreshWaitForADamagedOneKnowsItsStart() throws {
        try lockOut(awake: 50_000, asleep: 200_000)
        KeychainService.writeLockoutValueForTesting("garbage")
        restart(awake: 50_010, asleep: 200_000)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 3_600, accuracy: 1, "a control: a fresh wait")
        restart(awake: 50_100, asleep: 30_000)
        XCTAssertEqual(KeychainService.lockoutRemaining(), 0, "of an earlier start")
    }

    // MARK: - Helpers

    /// A PIN, and twelve wrong ones in a row: a wait of an hour, set at these clocks.
    private func lockOut(awake: TimeInterval, asleep: TimeInterval) throws {
        try XCTSkipUnless(KeychainService.setPIN(Self.pin), "Keychain unavailable in this build")
        KeychainService.resetAttempts()
        KeychainService.clocksForTesting = (awake: awake, asleep: asleep)
        for _ in 0..<12 { _ = KeychainService.recordFailure() }
        XCTAssertEqual(KeychainService.lockoutRemaining(), 3_600, accuracy: 1, "a control: an hour")
    }

    /// Malinois starts anew, with nothing in memory, and the iPhone's clocks stand here.
    private func restart(awake: TimeInterval, asleep: TimeInterval) {
        KeychainService.clearMirroredLockoutForTesting()
        KeychainService.clocksForTesting = (awake: awake, asleep: asleep)
    }
}
