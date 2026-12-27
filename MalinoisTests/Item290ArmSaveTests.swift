//
//  Item290ArmSaveTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, full-15 (ruled 2026-12-23): an iPhone already full as its owner taps ARM. Start countdown asks "Arm
//  anyway" while the event log can't be saved, but only a save that has failed says so, and the ARM tap tried none: Malinois
//  armed without the question, and the first save failed when the owner had gone. The owner's tap on ARM now tries one save,
//  and Start countdown waits a moment for its answer where it isn't there yet (ADR 0101's decision 3, as amended). Written
//  before the change, red at that commit; the tests named as guards pass on both sides.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290ArmSaveTests: XCTestCase {

    private typealias Rig = Item265ArmingRig

    /// Counts the saves of the log tried, on the store's file queue, whatever came of them.
    private final class Tries: @unchecked Sendable {
        private let lock = NSLock()
        private var tried = 0
        var count: Int { lock.withLock { tried } }
        func add() { lock.withLock { tried += 1 } }
    }
    private let tries = Tries()

    /// The one-time screen before an arm, acknowledged for these tests and put back after: Start countdown then goes to the
    /// countdown at once (`Item248RoundLTests` says why it is unsafe by promise).
    nonisolated(unsafe) private var briefingFlags: [Bool] = []

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290ArmSave")
        briefingFlags = [OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedGuidedAccessBriefing,
                         OnboardingState.acknowledgedVoiceControlBriefing, OnboardingState.acknowledgedSideButtonBriefing,
                         OnboardingState.acknowledgedNoDeleteBriefing]
        setBriefingFlags([true, true, true, true, true])
    }

    override func tearDown() {
        TestIsolation.tearDown()
        if briefingFlags.count == 5 { setBriefingFlags(briefingFlags) }
        super.tearDown()
    }

    nonisolated private func setBriefingFlags(_ flags: [Bool]) {
        OnboardingState.acknowledgedDisarmBriefing = flags[0]
        OnboardingState.acknowledgedGuidedAccessBriefing = flags[1]
        OnboardingState.acknowledgedVoiceControlBriefing = flags[2]
        OnboardingState.acknowledgedSideButtonBriefing = flags[3]
        OnboardingState.acknowledgedNoDeleteBriefing = flags[4]
    }

    // MARK: - The question

    /// The storage filled up while nothing was saved: no save has failed yet as the owner taps ARM. The arming list says that
    /// the log can't be saved before Start countdown is tapped, and Start countdown asks. Red: the list says nothing, and the
    /// countdown starts.
    func testAnIPhoneAlreadyFullIsAskedAboutAtTheARMTap() throws {
        let phone = phone()
        phone.store.switchesForTesting.logSaveFails = true
        XCTAssertFalse(phone.store.persistDegraded, "a control: no save has failed")
        phone.engine.beginArming()
        XCTAssertTrue(Rig.pump(until: { phone.engine.armCheckInput.logNotSaving }, timeout: 3), "the list says so")
        phone.engine.startCountdownTapped()
        XCTAssertTrue(phone.engine.armAnywayAsked, "asked")
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "no countdown before the answer")
        phone.engine.armAnyway()
        XCTAssertEqual(phone.engine.state, .arming, "the answer starts it")
    }

    /// Start countdown tapped before the try has ended: it waits for the answer, then asks. Red: the countdown starts.
    func testStartCountdownWaitsForATryThatHasNotEnded() throws {
        let phone = phone()
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.switchesForTesting.writeDelay = 0.3
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        XCTAssertTrue(phone.engine.armAnywayAsked, "asked")
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "no countdown before the answer")
    }

    /// Room was made since the save that failed: the ARM tap's try works, and nothing is asked. Red: nothing tries, so Start
    /// countdown asks about a phone that can save again.
    func testNothingIsAskedOnceTheTryWorks() throws {
        let phone = phone()
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.add(Self.trip())
        quiet(phone)
        XCTAssertTrue(phone.store.persistDegraded, "a control: a save has failed")
        phone.store.switchesForTesting.logSaveFails = false
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        XCTAssertFalse(phone.engine.armAnywayAsked, "nothing to ask")
        XCTAssertEqual(phone.engine.state, .arming, "the countdown")
    }

    /// The first-arm screen's "I understand" asks by the same answer. Red: the countdown starts.
    func testTheFirstArmScreenAsksByTheSameAnswer() throws {
        let phone = phone()
        phone.engine.beginArming()
        quiet(phone)
        OnboardingState.acknowledgedNoDeleteBriefing = false
        phone.engine.firstArmBriefing = FirstArmBriefing.Parts(disarm: false, guidedAccess: false, voiceControl: false,
                                                              sideButton: false, noDelete: true)
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.switchesForTesting.writeDelay = 0.3
        phone.store.add(Self.trip())   // a save that fails, not yet heard of
        XCTAssertFalse(phone.store.persistDegraded, "a control: not heard of yet")
        phone.engine.acknowledgeFirstArmBriefing()
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "no countdown before the answer")
        phone.engine.firstArmBriefingDismissed()
        XCTAssertTrue(phone.engine.armAnywayAsked, "asked once the screen has gone")
    }

    // MARK: - One try

    /// Each ARM tap of the owner's tries once, and Start countdown not again. Red: none tries.
    func testEachARMTapTriesOnce() throws {
        let phone = phone()
        phone.store.add(Self.trip())
        quiet(phone)
        for arm in 1...2 {
            let before = tries.count
            phone.engine.beginArming()
            quiet(phone)
            XCTAssertEqual(tries.count, before + 1, "one try at ARM tap \(arm)")
            phone.engine.startCountdownTapped()
            quiet(phone)
            XCTAssertEqual(tries.count, before + 1, "none at Start countdown \(arm)")
            phone.engine.cancelArming()
            quiet(phone)
        }
    }

    /// The return to the screen tries a failed save again; an ARM tap at that moment and the return are one try, whichever
    /// comes first in it. (With the change left out the return alone tries.)
    func testAReturnAndAnARMTapAtOnceAreOneTry() throws {
        let phone = phone()
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.add(Self.trip())
        quiet(phone)
        XCTAssertTrue(phone.store.persistDegraded, "a control: a save has failed")
        var before = tries.count
        phone.engine.handleScenePhase(true)
        phone.engine.beginArming()
        quiet(phone)
        XCTAssertEqual(tries.count, before + 1, "one try for both")
        phone.engine.cancelArming()
        quiet(phone)
        // The return's try is already waiting its turn as ARM is tapped.
        before = tries.count
        phone.store.switchesForTesting.writeDelay = 0.3
        phone.store.flush()   // stands for the return's own save
        phone.engine.beginArming()
        quiet(phone)
        XCTAssertEqual(tries.count, before + 1, "a save that waits is the try")
    }

    /// A change of the settings since the last arm is put on the record at the ARM tap: its save is the try, so the tap saves no more
    /// often than the entry does by itself, as when Settings closes. Guard.
    func testAnEntryTheARMTapWritesIsTheTry() throws {
        let phone = phone()
        phone.engine.beginArming()
        quiet(phone)
        phone.engine.cancelArming()
        quiet(phone)
        phone.settings.gracePeriodSeconds = 30   // a setting whose change is recorded
        var before = tries.count, entries = phone.store.events.count
        phone.engine.recordProtectionChanges()   // Settings has closed
        quiet(phone)
        let byItself = tries.count - before
        XCTAssertEqual(phone.store.events.count, entries + 1, "a control: the change's entry")
        XCTAssertGreaterThan(byItself, 0, "a control: it is saved")
        phone.settings.gracePeriodSeconds = 60
        (before, entries) = (tries.count, phone.store.events.count)
        phone.engine.beginArming()
        quiet(phone)
        XCTAssertEqual(phone.store.events.count, entries + 1, "a control: the change's entry, at the tap")
        XCTAssertEqual(tries.count, before + byItself, "its save, and no other")
    }

    /// Guard: the automatic re-arm neither tries nor asks, on a phone that is full.
    func testTheAutomaticReArmNeitherTriesNorAsks() throws {
        let phone = phone()
        quiet(phone)
        phone.store.switchesForTesting.logSaveFails = true
        let before = tries.count
        phone.engine.beginArming(origin: .automaticReArm)
        phone.engine.beginGraceCountdown()
        XCTAssertEqual(phone.engine.state, .arming, "its countdown")
        quiet(phone)
        XCTAssertEqual(tries.count, before, "no try")
        XCTAssertFalse(phone.engine.armAnywayAsked, "nothing asked")
    }

    // MARK: - The taps are not held up

    /// A log of 500 events whose save takes a second: the ARM tap doesn't wait for it. (After the change; without it nothing is
    /// saved.) The countdown starts once the save has worked.
    func testTheARMTapDoesNotWaitForTheSave() throws {
        try plantLog(of: 500)
        let phone = phone()
        quiet(phone)
        XCTAssertEqual(phone.store.events.count, 500, "a control: the log")
        phone.store.switchesForTesting.writeDelay = 0.7
        let before = tries.count, tapped = ContinuousClock.now
        phone.engine.beginArming()
        XCTAssertLessThan(ContinuousClock.now - tapped, .milliseconds(500), "the arming screen comes at once")
        phone.engine.startCountdownTapped()
        XCTAssertEqual(phone.engine.state, .arming, "the countdown, once the save has worked")
        XCTAssertEqual(tries.count, before + 1, "the save was tried")
    }

    /// A clip that is being stored holds the file queue: Start countdown waits a second at most, and then goes on by what is
    /// known. The countdown's list says so once the save has failed. (After the change.)
    func testStartCountdownWaitsASecondAtMost() throws {
        let phone = phone()
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.switchesForTesting.writeDelay = 3
        phone.engine.beginArming()
        let tapped = ContinuousClock.now
        phone.engine.startCountdownTapped()
        XCTAssertLessThan(ContinuousClock.now - tapped, .seconds(2), "no longer than that")
        XCTAssertEqual(phone.engine.state, .arming, "the countdown")
        XCTAssertFalse(phone.engine.armCheckInput.logNotSaving, "a control: not known yet")
        XCTAssertTrue(Rig.pump(until: { phone.engine.armCheckInput.logNotSaving }, timeout: 6), "said on the countdown")
    }

    // MARK: - Helpers

    /// A phone on the free tier with no network and backup off, so that no upload and no clean-up saves the log by itself, and
    /// with a minute's countdown. Its saves of the log are counted.
    private func phone() -> Item265ArmingPhone {
        let phone = Rig.phone(pro: false) {
            $0.gracePeriodSeconds = 60
            $0.responseMode = .alert
            $0.enabledSensors = [.touch, .motion]
            $0.cloudBackup = false
        }
        phone.engine.outputVolumeForTesting = { 1 }
        phone.engine.batteryForTesting = { (0.8, .unplugged) }
        phone.engine.devicePasscodeMissingForTesting = false
        phone.engine.settingsWereResetForTesting = false
        phone.engine.simulateConnectivityForTesting(online: false)
        phone.store.switchesForTesting.logSaveBegins = { [tries] in tries.add() }
        quiet(phone)
        return phone
    }

    private static func trip(at date: Date = Date()) -> Event {
        Event(startDate: date, endDate: date, triggeredSensors: [.touch], cloudSyncState: .localOnly)
    }

    /// A log of `count` trips on disk, before the store is built.
    private func plantLog(of count: Int) throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let now = Date()
        let log = (0..<count).map { Self.trip(at: now.addingTimeInterval(-60 * Double($0 + 1))) }
        try JSONEncoder().encode(log).write(to: root.appendingPathComponent("events.json"))
    }

    /// Lets the file queue and the main actor run what they have, until no more saves are tried.
    private func quiet(_ phone: Item265ArmingPhone) {
        let deadline = Date().addingTimeInterval(8)
        var before = -1
        while tries.count != before, Date() < deadline {
            before = tries.count
            for _ in 0..<2 {
                phone.store.drainIOForTesting()
                Rig.pump(until: { false }, timeout: 0.1)
            }
        }
    }
}
