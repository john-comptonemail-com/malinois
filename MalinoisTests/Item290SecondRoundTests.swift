//
//  Item290SecondRoundTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, the second round (the owner, 2026-12-22: "Approve the round", and its words "Approve all"): faults that the
//  three big reviews of 1.17 found, each of which can hide a tamper or make things look calm when they are not
//  (docs/verification/1.17-findings.md; the words, docs/verification/1.17-second-round-words.md). Here: the arming list, a
//  microphone that gives only silence, countdowns cancelled in a row, and an event's words. The rest stand in the test files of
//  what they change. Each written before its fix, red at that commit; the guards pass on both sides, and say so.
//

import AVFoundation
import Combine
import SwiftUI
import UserNotifications
import XCTest
@testable import Malinois

/// A run of cancelled countdowns whose first five were each told: what comes next counts as every cancel did before that rule
/// (full-77), for the older tests of a run.
func markTheFirstFiveCancelsTold() throws {
    var run = try XCTUnwrap(UserDefaults.standard.dictionary(forKey: MonitoringEngine.cancelRunKey))
    run["count"] = 5
    UserDefaults.standard.set(run, forKey: MonitoringEngine.cancelRunKey)
}

extension XCTestCase {
    /// "Before you arm"'s part on emergency calls (W1), due at every arm under Guided Access until acknowledged, as `acknowledged`
    /// for this test, and as it was after it. The tests of the other parts have it acknowledged.
    func emergencyCallsPart(acknowledged: Bool = true) {
        let key = "com.malinois.onboarding.acknowledgedEmergencyCallsBriefing"
        let before = UserDefaults.standard.object(forKey: key) as? Bool
        UserDefaults.standard.set(acknowledged, forKey: key)
        addTeardownBlock {
            if let before { UserDefaults.standard.set(before, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    /// Waits until iOS has answered once with its list of notifications, which the watch's alert extension asks for before it shows an
    /// alert. A Simulator that was started a moment ago took up to 34 seconds for its first answer (2026-12-28, four started at once), and the
    /// five seconds that the tests of the extension give it are meant for Malinois.
    @MainActor
    func waitForTheListOfNotifications() async {
        await fulfillment(of: [theListOfNotifications()], timeout: 120)
    }

    private func theListOfNotifications() -> XCTestExpectation {
        let answered = expectation(description: "iOS's list of notifications")
        UNUserNotificationCenter.current().getDeliveredNotifications { _ in answered.fulfill() }
        return answered
    }
}

@MainActor
final class Item290SecondRoundTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Second")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    private func texts(_ phone: Item265ArmingPhone) -> [String] { ArmCheck.lines(phone.engine.armCheckInput).map(\.text) }

    // MARK: - What is off, before the arm (number 8; full review and field-6)

    private static let motionOff = "Device motion is off, so lifting or moving this iPhone may leave no record."
    private static let cameraOff = "Camera is off, so no photo or clip will be captured."

    /// Device motion off is a warning: it is the tripwire that notices a pick-up. Camera off is said in grey, since events and
    /// alerts still come, and not beside Vision's own orange line, which says it already. Red: neither was said, under "Nothing
    /// to fix.".
    func testATripwireThatIsOffIsSaidBeforeTheArm() {
        var input = ArmCheck.Input()
        input.motionOn = false
        var lines = ArmCheck.lines(input)
        XCTAssertEqual(lines.first { $0.text == Self.motionOff }?.level, .orange, "\(lines.map(\.text))")
        XCTAssertFalse(ArmCheck.showsNothingToFix(lines), "a warning")

        input = ArmCheck.Input()
        input.cameraOn = false
        lines = ArmCheck.lines(input)
        XCTAssertEqual(lines.first { $0.text == Self.cameraOff }?.level, .grey, "\(lines.map(\.text))")
        XCTAssertTrue(ArmCheck.showsNothingToFix(lines), "no fault")

        input.visionOn = true
        input.motionOn = false
        lines = ArmCheck.lines(input)
        XCTAssertFalse(lines.contains { $0.text == Self.cameraOff }, "Vision's line says it: \(lines.map(\.text))")
        XCTAssertTrue(lines.contains { $0.text == ArmCheck.visionCameraOffLine }, "a control: that line")
        XCTAssertEqual(lines.map(\.level), lines.map(\.level).sorted(), "red, then orange, then grey")
    }

    /// The engine's own list, from the switches as the arm would run them.
    func testTheListReadsWhichTripwiresAreOff() {
        let bare = Item265ArmingRig.phone { $0.enabledSensors = [.touch] }
        XCTAssertTrue(texts(bare).contains(Self.motionOff), "\(texts(bare))")
        XCTAssertTrue(texts(bare).contains(Self.cameraOff), "\(texts(bare))")
        let whole = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion, .camera] }
        XCTAssertFalse(texts(whole).contains(Self.motionOff) || texts(whole).contains(Self.cameraOff), "a control: \(texts(whole))")
    }

    // MARK: - "Before you arm": emergency calls (W1; field-32)

    /// The onboarding flags of this test, put back after it: every other part acknowledged.
    private func onlyEmergencyCallsAreDue() {
        let flags = ["Disarm", "GuidedAccess", "VoiceControl", "SideButton", "NoDelete"]
            .map { "com.malinois.onboarding.acknowledged\($0)Briefing" }
        for key in flags {
            let before = UserDefaults.standard.object(forKey: key) as? Bool
            UserDefaults.standard.set(true, forKey: key)
            addTeardownBlock {
                if let before { UserDefaults.standard.set(before, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        emergencyCallsPart(acknowledged: false)
    }

    /// Under Guided Access an iPhone can't call for help, which the owner reads once before arming under it, one who armed before
    /// 1.17 too: the part is due with Guided Access on until it is acknowledged, waits for an arm under it otherwise, and never
    /// holds an automatic re-arm. Red: nothing said it.
    func testEmergencyCallsAreExplainedOnceBeforeAnArmUnderGuidedAccess() {
        for (owner, guided, seen) in [(true, true, false), (true, true, true), (true, false, false), (false, true, false)] {
            let due = FirstArmBriefing.partsDue(ownerStarted: owner, guidedAccessOn: guided, disarmAcknowledged: true,
                                                guidedAccessAcknowledged: true, voiceControlAcknowledged: true,
                                                sideButtonAcknowledged: true, emergencyCallsAcknowledged: seen)
            let expected = owner && guided && !seen
            XCTAssertEqual(due.emergencyCalls, expected, "\(owner) \(guided) \(seen)")
            XCTAssertEqual(due.isEmpty, !expected, "\(owner) \(guided) \(seen)")
        }
        let only = FirstArmBriefing.Parts(disarm: false, guidedAccess: false, emergencyCalls: true)
        XCTAssertNotEqual(only.id, FirstArmBriefing.Parts(disarm: false, guidedAccess: false).id, "a screen of its own")

        onlyEmergencyCallsAreDue()
        // An install that armed before 1.17, whose store has nothing on this part.
        let armedOnce = OnboardingState.hasArmedOnce
        defer { OnboardingState.hasArmedOnce = armedOnce }
        OnboardingState.hasArmedOnce = true
        UserDefaults.standard.removeObject(forKey: "com.malinois.onboarding.acknowledgedEmergencyCallsBriefing")
        OnboardingState.seedFirstArmBriefing()
        XCTAssertFalse(OnboardingState.acknowledgedEmergencyCallsBriefing, "never seeded: one who armed before reads it too")
        let phone = Item265ArmingRig.phone { $0.gracePeriodSeconds = 60 }
        phone.engine.simulateGuidedAccessForTesting(on: false)
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        XCTAssertEqual(phone.engine.state, .arming, "a control: without Guided Access nothing waits")
        phone.engine.cancelArming()
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "the countdown waits for \"I understand\"")
        XCTAssertEqual(phone.engine.firstArmBriefing, only)
        phone.engine.acknowledgeFirstArmBriefing()
        XCTAssertTrue(OnboardingState.acknowledgedEmergencyCallsBriefing)
        XCTAssertEqual(phone.engine.state, .arming)
        phone.engine.cancelArming()
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        XCTAssertEqual(phone.engine.state, .arming, "once")
        phone.engine.cancelArming()
    }

    /// Guided Access begun while "Before you arm" is up: what is due under it comes before the countdown, on the same screen, and is acknowledged only once it was
    /// shown (118W4-2, 118W5-1). Red: "I understand" to the other part started the countdown, and "Emergency calls and alarms" waited for the next arm.
    func testGuidedAccessBegunUnderBeforeYouArmBringsItsPartsBeforeTheCountdown() {
        onlyEmergencyCallsAreDue()
        OnboardingState.acknowledgedDisarmBriefing = false   // put back by the teardown above
        let phone = Item265ArmingRig.phone { $0.gracePeriodSeconds = 60 }
        phone.engine.simulateGuidedAccessForTesting(on: false)
        phone.engine.beginArming()
        phone.engine.startCountdownTapped()
        let firstPage = FirstArmBriefing.Parts(disarm: true, guidedAccess: false)
        XCTAssertEqual(phone.engine.firstArmBriefing, firstPage, "a control: the one part due")
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.acknowledgeFirstArmBriefing(shown: firstPage)
        XCTAssertTrue(OnboardingState.acknowledgedDisarmBriefing, "what was shown")
        XCTAssertFalse(OnboardingState.acknowledgedEmergencyCallsBriefing, "what was not")
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "the countdown waits")
        let nextPage = FirstArmBriefing.Parts(disarm: false, guidedAccess: false, emergencyCalls: true)
        XCTAssertEqual(phone.engine.firstArmBriefing, nextPage)
        phone.engine.acknowledgeFirstArmBriefing(shown: firstPage)   // a second tap, on the page that is going (astra-118-14)
        XCTAssertFalse(OnboardingState.acknowledgedEmergencyCallsBriefing, "it doesn't answer the page that nobody has read yet")
        XCTAssertEqual(phone.engine.firstArmBriefing, nextPage)
        phone.engine.acknowledgeFirstArmBriefing(shown: nextPage)
        XCTAssertTrue(OnboardingState.acknowledgedEmergencyCallsBriefing)
        XCTAssertNil(phone.engine.firstArmBriefing)
        XCTAssertEqual(phone.engine.state, .arming, "then it starts")
        phone.engine.cancelArming()
    }

    /// The part on the screen, in the owner's words, after the way to end Guided Access, which it needs; not when it isn't due. Alarms and
    /// timers since the owner's own test of 2026-12-22 (field-37; "Approve both"). Red: emergency calls and Crash Detection alone.
    func testTheEmergencyCallsPartUsesTheApprovedWords() throws {
        let heading = "Emergency calls and alarms"
        let words = "While Guided Access is on, this iPhone can't call emergency services, and Crash Detection doesn't work, and alarms and "
            + "timers may make no sound. To call for help, end Guided Access first: triple-click the side (or Home) button, enter your "
            + "Guided Access passcode and tap End." + EndingGuidedAccess.sentence()
        func screen(_ due: Bool) throws -> [String] {
            try shownOnScreen(FirstArmBriefingView(parts: .init(disarm: false, guidedAccess: true, emergencyCalls: due),
                                                   recording: Just(false).eraseToAnyPublisher()) {}).shown
        }
        let shown = try screen(true)
        XCTAssertTrue(shown.contains(heading) && shown.contains(words), "\(shown)")
        let other = try screen(false)
        XCTAssertFalse(other.contains(heading) || other.contains(words), "a control: acknowledged")
    }

    /// The question "Arm anyway" says what else a log that can't be saved costs (W4, full-207): without an entry on disk, no photo or
    /// clip is kept either. Red: "Events from this armed session may not be saved on this iPhone."
    func testArmAnywaySaysThatNoPhotoOrClipWillBeKept() {
        XCTAssertEqual(ArmCheck.armAnywayMessage,
                       "Events from this armed session may not be saved on this iPhone, and no photo or clip will be kept.")
    }

    /// While arming is refused without Guided Access, the screen says "Turn on Guided Access", and not that one can arm without it; both come
    /// back once the requirement is lifted for this arm (A17, full-50; the owner, 2026-12-22). Red: "Recommended", right under "Malinois
    /// refuses to arm without it". The button there lifts it for this arm alone, with an entry in the log, and Settings keeps it: otherwise
    /// one tap by whoever holds the phone, with no PIN, ends it for every later arm (BACKLOG 290, the audit's 390).
    func testGuidedAccessIsNotRecommendedWhereItIsRequired() throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true   // the first arm lifts the requirement by itself
        defer { OnboardingState.hasArmedOnce = armedOnce }
        func refused() -> Item265ArmingPhone {
            let phone = Item265ArmingRig.phone { $0.requireGuidedAccess = true }
            phone.engine.simulateGuidedAccessForTesting(on: false)
            phone.engine.beginArming()
            XCTAssertTrue(phone.engine.armingBlockedByGuidedAccess, "a control: refused")
            return phone
        }
        let phone = refused(), lifted = refused()   // a phone each: a screen that closes takes its phone's lift back
        defer { phone.engine.cancelArming(); lifted.engine.cancelArming() }
        let recommended = "Recommended: turn on Guided Access"
        let why = "It locks the device to Malinois so a snoop can't switch apps or use the power-off slider."
        let orWithout = " Strongly recommended - but you can arm without it, for a first try or just to see how it works."
        var shown = try armingScreen(phone)
        XCTAssertTrue(shown.contains("Turn on Guided Access") && shown.contains(why), "\(shown)")
        XCTAssertFalse(shown.contains(recommended) || shown.contains(why + orWithout), "\(shown)")
        shown = try armingScreen(lifted, then: { recorder in
            guard let button = recorder.actions[ArmingView.withoutItThisArm] else { return false }
            button()
            return true
        })
        XCTAssertTrue(lifted.settings.requireGuidedAccess, "the setting stays on")
        XCTAssertEqual(lifted.store.events.filter { $0.stateChange == "gaLifted" }.count, 1, "and the log has the exception")
        XCTAssertTrue(shown.contains(recommended) && shown.contains(why + orWithout), "lifted: \(shown)")
        XCTAssertFalse(shown.contains("Turn on Guided Access"), "lifted: \(shown)")
    }

    // MARK: - An event's labels (A11; the owner, 2026-12-22: "3 - 7 approved")

    /// An event's screen names the iCloud copy as that, and calls a status entry an entry, which nothing triggered. Red: "Exfiltration",
    /// as if something had been taken from the phone, and "Triggered by: Monitoring armed".
    func testAnEventsScreenSaysICloudCopyAndCallsAStatusEntryAnEntry() throws {
        let phone = Item265ArmingRig.phone()
        let tamper = try eventScreen(event([.motion]), on: phone)
        XCTAssertTrue(tamper.contains("iCloud copy") && tamper.contains("Triggered by"), "\(tamper)")
        XCTAssertFalse(tamper.contains("Exfiltration") || tamper.contains("Entry"), "\(tamper)")
        let at = Date()
        let armed = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending, stateChange: "armed")
        let lapse = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending, interrupted: true,
                          interruptionCause: "backgrounded")
        for entry in [armed, lapse] {
            let shown = try eventScreen(entry, on: phone)
            XCTAssertTrue(shown.contains("Entry"), "\(shown)")
            XCTAssertFalse(shown.contains("Triggered by"), "\(shown)")
        }
    }

    // MARK: - Sentences that said too much, or in the developer's words (A20 to A22, A11; the owner, 2026-12-22)

    /// Each as approved: a refused upload, two reasons for no photo or clip, a PIN that didn't move with a new iPhone, and the log's line
    /// with no iCloud account, which names iOS's switch for Malinois too (the developer, 2026-12-23). Red: the words before.
    func testTheRewordedSentences() {
        XCTAssertEqual(HomeView.uploadRefusedNotice, "iCloud refused an evidence upload. It stays on this iPhone, and Malinois will try "
                       + "again. If this line stays, check your iCloud storage.")
        XCTAssertEqual(CaptureFailureReason.captureTimedOut.summary, "the camera didn't answer in time")
        XCTAssertEqual(CaptureFailureReason.cameraBusy.summary, "the camera was still busy with an earlier capture")
        XCTAssertEqual(PINRecoveryView.unreadablePIN, "Your Malinois PIN can't be read on this iPhone. A PIN doesn't move to a new "
                       + "iPhone. Authenticate with Face ID, Touch ID, or your device passcode to set a new one.")
        XCTAssertEqual(EventLogView.bannerCaption(account: .noAccount, sweepWaiting: false),
                       "In iOS Settings, sign in to iCloud or switch it on for Malinois, then tap Retry.")
    }

    /// iOS gives Malinois the same answer with nobody signed in to iCloud and with only its own switch for Malinois off, so Home's iCloud
    /// row names both (seen on the developer's phone; the developer's words, 2026-12-23). Red: "No iCloud account", which sends
    /// someone who is signed in to look for a sign-out that isn't there.
    func testHomesICloudRowNamesIOSsSwitchBesideASignOut() async throws {
        let words = "iCloud off or signed out"
        XCTAssertEqual(CloudExfiltrator.AccountState.noAccount.displayName, words)
        let phone = try await Item265Rig.phone()
        phone.cloud.accountStatusForTesting = .noAccount
        await phone.cloud.refreshAccountState()
        XCTAssertEqual(phone.cloud.accountState, .noAccount, "a control")
        let home = try shownOnScreen(HomeView().environmentObject(phone.engine).environmentObject(phone.settings)
            .environmentObject(phone.cloud).environmentObject(phone.store)
            .environmentObject(CameraController())).shown
        XCTAssertTrue(home.contains(words), "\(home)")
    }

    /// The banner counts every entry that waits, while the header above it tells events from other entries (the first look at 1.18's pictures, 19). Red: "7 event(s)" under
    /// "2 events, 7 other entries".
    func testTheEventLogsBannerCountsEntries() {
        for (count, words) in [(1, "1 entry not yet synced to iCloud"), (2, "2 entries not yet synced to iCloud"), (7, "7 entries not yet synced to iCloud")] {
            XCTAssertEqual(EventLogView.bannerLine(count: count, account: .available), words)
        }
    }

    /// Over the Event Log's waiting events, an account that can't take them is said in its own words, which name iCloud each time: no
    /// "iCloud unavailable - " before them (2026-12-23). Red:
    /// "iCloud unavailable - iCloud off or signed out", and "iCloud unavailable - Checking iCloud…" for a moment after each start.
    func testTheEventLogsBannerSaysTheAccountsStateOnce() async throws {
        typealias State = CloudExfiltrator.AccountState
        XCTAssertEqual(EventLogView.bannerLine(count: 2, account: .available), "2 entries not yet synced to iCloud", "a control")
        for state in [State.unknown, .noAccount, .restricted, .temporarilyUnavailable, .error("x")] {
            let line = EventLogView.bannerLine(count: 2, account: state)
            XCTAssertEqual(line, state.displayName)
            XCTAssertEqual(line.components(separatedBy: " - ")[0].components(separatedBy: "iCloud").count, 2, "iCloud once: \(line)")
        }
        let phone = try await Item265Rig.phone()
        CloudEnrollment.sharedForTesting = phone.enrollment   // the one the Event Log observes
        phone.cloud.accountStatusForTesting = .noAccount
        await phone.cloud.refreshAccountState()
        let at = Date()
        let waits = Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .pending)
        phone.enrollment.registerLocalEvent(waits)
        phone.store.add(waits)
        XCTAssertEqual(EventLogView.syncSummary(events: phone.store.events, enrollment: phone.enrollment).retryableCount, 2,
                       "a control: the event, and the entry that iCloud is off (1.18)")
        let shown = try shownOnScreen(NavigationStack { EventLogView() }
            .environmentObject(phone.store).environmentObject(phone.engine).environmentObject(phone.cloud)).shown
        XCTAssertTrue(shown.contains("iCloud off or signed out"), "\(shown)")
    }

    // MARK: - The arming screens' words (A1 and A7; the owner, 2026-12-22: "Approve all eight")

    private func armingScreen(_ phone: Item265ArmingPhone, then press: (OnScreenRecorder) -> Bool = { _ in false }) throws -> [String] {
        try shownOnScreen(ArmingView().environmentObject(phone.engine)
            .environmentObject(phone.settings), then: press).shown
    }

    /// Under "Guided Access: ON" the first arming screen says that nothing is armed yet, and what is still to do (A1; full-50, field-7).
    /// Red: "Ready to arm.", which someone who has just started Guided Access can take for the end of it.
    func testWithGuidedAccessOnTheArmingScreenSaysThatNothingIsArmedYet() throws {
        let phone = Item265ArmingRig.phone { $0.gracePeriodSeconds = 60 }
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let shown = try armingScreen(phone)
        XCTAssertTrue(shown.contains("Not armed yet. Tap Start countdown."), "\(shown)")
    }

    /// The card after calibration says that monitoring has started, for the sensors are live under it; and where Motion had too few
    /// readings, or the microphone gave none, its title says "Not fully calibrated", with a warning triangle in place of the seal (A7,
    /// full-51). Red: "Arming…", and "Calibrated" with a seal over "Microphone unavailable".
    func testTheCardSaysThatMonitoringHasStartedAndWhatDidNotCalibrate() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationReview = 6
        // The Simulator has no CoreMotion: Motion never has enough readings there.
        let cases: [(what: String, sensors: Set<SensorType>, whole: Bool)] = [
            ("nothing to calibrate", [.touch], true), ("Motion", [.touch, .motion], false), ("the microphone", [.touch, .audio], false),
        ]
        for one in cases {
            let phone = Item265ArmingRig.phone(timing: timing) { $0.enabledSensors = one.sensors }
            let sound = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
            sound.recorderStartForTesting = { (allowed: false, started: false) }
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            XCTAssertTrue(pump(until: { phone.engine.showingCalibrationReview }, timeout: 5), "the card, \(one.what)")
            let shown = try armingScreen(phone)
            XCTAssertTrue(shown.contains("Monitoring has started."), "\(one.what): \(shown)")
            XCTAssertEqual(shown.contains("Calibrated"), one.whole, "\(one.what): \(shown)")
            XCTAssertEqual(shown.contains("Not fully calibrated"), !one.whole, "\(one.what): \(shown)")
            XCTAssertEqual(shown.contains(ArmingView.cardSeal), one.whole, "the seal, \(one.what)")
            phone.engine.disarm()
        }
    }

    /// A microphone that gave no sound at all while it calibrated, only the recorder's own "no data", is not praised as a quiet room (W13;
    /// the owner, 2026-12-22: "Approve all 4"): the card says that it heard nothing, under "Not fully calibrated", and Test Sensors says
    /// so too, its row until the first real level. Red: "Quiet", ambient -50 dBFS, which nobody measured, and "Calibrated" with its seal.
    func testAMicrophoneThatHeardNothingIsNotCalledQuiet() throws {
        let nothing = "Microphone heard nothing"
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationReview = 6
        for hears in [false, true] {
            var level = hears ? -50.0 : -160
            let phone = Item265ArmingRig.phone(timing: timing) { $0.enabledSensors = [.touch, .audio] }
            let sound = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
            sound.recorderStartForTesting = { (allowed: true, started: true) }
            sound.recordingForTesting = { true }
            sound.currentLevelForTesting = { level }
            sound.deactivateAudioSessionForTesting = {}
            phone.engine.startDryRun()
            XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.audio] != nil }, timeout: 8), "a control: the test is watching")
            XCTAssertEqual(phone.engine.lastCalibration?.audioQuality, hears ? "Quiet" : nothing)
            XCTAssertEqual(phone.engine.lastCalibration?.audioDetail, hears ? "ambient -50 dBFS" : nil)
            XCTAssertEqual(phone.engine.dryRunReadings[.audio]?.value, hears ? "-50 dBFS" : nothing, "Test Sensors' row")
            level = -50
            XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.audio]?.value == "-50 dBFS" }, timeout: 3), "once it hears")
            phone.engine.stopDryRun()

            level = hears ? -50 : -160
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            XCTAssertTrue(pump(until: { phone.engine.showingCalibrationReview }, timeout: 5), "a control: the card")
            let shown = try armingScreen(phone)
            XCTAssertEqual(shown.contains(nothing), !hears, "\(shown)")
            XCTAssertEqual(shown.contains("Not fully calibrated"), !hears, "\(shown)")
            XCTAssertEqual(shown.contains(ArmingView.cardSeal), hears, "the seal")
            phone.engine.disarm()
        }
    }

    // MARK: - The Sound tripwire (number 3)

    /// A microphone that says it records and gives only silence, the recorder's own "no data" and never a quiet room's, is a
    /// microphone that doesn't work: after ten seconds of it the recorder is made anew, and after thirty in a row the log says that
    /// Sound is unavailable, then that it works again at the first real level. Red: "recording" counted as working, so Sound was deaf
    /// for the whole armed session with nothing said and nothing tried.
    func testAMicrophoneThatGivesOnlySilenceIsMadeAnewThenReported() {
        let audio = AudioMonitor()
        var uptime: TimeInterval = 1_000, level = -50.0, restarts = 0
        var reports: [SoundHealthTracker.Report] = []
        audio.currentLevelForTesting = { level }
        audio.recordingForTesting = { true }
        audio.uptimeForTesting = { uptime }
        audio.restartForTesting = { restarts += 1 }
        audio.deactivateAudioSessionForTesting = {}
        audio.onHealthReport = { reports.append($0) }
        audio.start()
        defer { audio.stop() }
        let tick = audio.queuedMeterTickForTesting(calibration: false)
        func pass(_ seconds: Int) { for _ in 0..<seconds { uptime += 1; tick() } }
        pass(5)
        level = -160
        pass(9)
        XCTAssertEqual(restarts, 0, "a control: a recorder just started reads the same for a moment")
        level = -50
        pass(5)
        XCTAssertEqual(reports, [], "a control: a short silence is no outage")
        level = -160
        pass(12)
        XCTAssertEqual(restarts, 1, "made anew")
        XCTAssertEqual(reports, [], "and not yet reported")
        pass(20)
        XCTAssertEqual(reports, [.unavailable])
        level = -50
        pass(1)
        XCTAssertEqual(reports, [.unavailable, .restored])
    }

    // MARK: - Countdowns cancelled in a row (number 28; full-77)

    /// The first five cancels of a run each have an entry, and with it an alert on the owner's other devices, as the first five
    /// times Malinois leaves the screen do (ADR 0115): someone else's Cancel right after the owner's own is told of. After five, a
    /// cancel within a minute counts on the last one's entry, so a hundred cancels push nothing out of the log. A saved number that
    /// can't be is read within its bounds. Red: every cancel within a minute of the first only raised its count, and no device was
    /// told.
    func testTheFirstFiveCancelsInARowEachHaveTheirOwnEntry() async throws {
        let phone = try await Item265Rig.phone()   // verified and online, its uploads answered, a minute's countdown
        phone.engine.simulateGuidedAccessForTesting(on: true)
        func cancelACountdown() {
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(phone.engine.state, .arming, "a control: a countdown")
            phone.engine.cancelArming()
        }
        func cancels() -> [Event] { phone.store.events.filter { $0.stateChange == "armingCancelled" } }
        for number in 1...5 {
            cancelACountdown()
            XCTAssertEqual(cancels().count, number, "cancel \(number)")
            XCTAssertNil(cancels().first?.cancelCount, "its own entry")
        }
        /// The alerts of the entries there are, by their records' names; and those sent, each as often as it was tried.
        func due() -> [String] { cancels().map { "disarm-v2-" + $0.id.uuidString }.sorted() }
        func tried() -> [String] { phone.saves.attempted("disarm-v2-").sorted() }
        func landed() -> [String] { phone.saves.landed("disarm-v2-").sorted() }
        /// So many entries, each marked as sent. iCloud's answer alone is not enough: until its entry is marked, a change of it or a round
        /// of uploads sends it once more, under the same name and with no second alert.
        func areSent(_ count: Int) -> Bool { cancels().count == count && cancels().allSatisfy { $0.cloudSyncState == .synced } }
        await Item265Rig.waitUntil(timeout: 10) { areSent(5) }
        XCTAssertEqual(landed(), due(), "and its own alert on the other devices")
        cancelACountdown()
        XCTAssertEqual(cancels().count, 5, "the sixth counts on the fifth's")
        XCTAssertEqual(cancels().first?.cancelCount, 2)
        for damaged in [Int.max, -3] {
            var run = try XCTUnwrap(UserDefaults.standard.dictionary(forKey: MonitoringEngine.cancelRunKey))
            run["count"] = damaged
            UserDefaults.standard.set(run, forKey: MonitoringEngine.cancelRunKey)
            let before = cancels().count
            cancelACountdown()
            XCTAssertEqual(cancels().count, damaged < 0 ? before + 1 : before, "a saved number of \(damaged)")
        }
        // The last cancel has an entry of its own, and its alert goes the same way as one for the two before it would: with it up, and
        // nothing left to send, those two had none, nor the fifth's sent again.
        await Item265Rig.waitUntil(timeout: 10) { areSent(6) }
        await phone.engine.retryPendingSync()
        XCTAssertEqual(cancels().count, 6, "a control: the entries")
        XCTAssertEqual(landed(), due(), "an alert for each entry")
        XCTAssertEqual(tried(), due(), "each tried once: the cancels that count on another's entry have none")
    }

    // MARK: - An event's words (numbers 7, 21 and 23; field-18, full-105, field-8)

    private func event(_ sensors: [SensorType], vision: [Double]? = nil, wrongPINs: Int? = nil, sourceDevice: String? = nil,
                       minutesAgo: Double = 1) -> Event {
        let at = Date().addingTimeInterval(-60 * minutesAgo)
        var event = Event(startDate: at, endDate: at, triggeredSensors: sensors, visionTrace: vision, cloudSyncState: .pending,
                          sourceDevice: sourceDevice)
        event.wrongPINCount = wrongPINs
        return event
    }

    private func eventScreen(_ event: Event, on phone: Item265ArmingPhone) throws -> [String] {
        try shownOnScreen(NavigationStack { EventDetailView(event: event) }
            .environmentObject(phone.store).environmentObject(phone.engine).environmentObject(phone.engine.cloud)
            .environmentObject(phone.settings)).shown
    }

    /// The screen of an event that Device motion tripped says nothing of what Vision did after it, since that can't be known for certain;
    /// Vision's own entries say when it stopped (the outside looks at the rest of 1.17; the developer, 2026-12-23). A record that a build
    /// of 1.17 marked for that sentence reads as any other. Red: "If this iPhone was moved, Vision went on watching whatever its camera
    /// then faced."
    func testAMovedPhonesEventSaysNothingOfWhatVisionDidAfterIt() throws {
        let phone = Item265ArmingRig.phone()
        let armed = UUID()
        func entry(_ kind: String, id: UUID = UUID(), minutesAgo: Double) -> Event {
            let at = Date().addingTimeInterval(-60 * minutesAgo)
            var entry = Event(id: id, startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending, stateChange: kind)
            entry.armedSession = armed.uuidString   // a session is named by its "armed" entry
            return entry
        }
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(event([.motion], vision: [0, 0.01], minutesAgo: 180)))
                                   as? [String: Any])
        fields["visionWatching"] = true
        fields["armedSession"] = armed.uuidString
        let moved = try JSONDecoder().decode(Event.self, from: JSONSerialization.data(withJSONObject: fields))
        for event in [entry("armed", id: armed, minutesAgo: 300), moved, entry("disarmed", minutesAgo: 60)] { phone.store.add(event) }
        XCTAssertEqual(moved.visionTrace, [0, 0.01], "a control: Vision had watched")
        let shown = try eventScreen(moved, on: phone)
        XCTAssertTrue(shown.contains("Triggered by"), "a control: its screen: \(shown)")
        XCTAssertFalse(shown.contains { $0.contains("went on watching") }, "\(shown)")
    }

    /// The Event Log's row of an event in which somebody tried a PIN shows every word: the PIN stands last, after the tripwires,
    /// and one line cut it off. An ordinary event keeps its line. Red: one line.
    func testAWrongPINIsNotCutOffInTheEventLogsRow() {
        let guessed = event([.motion, .power, .proximity], wrongPINs: 3)
        XCTAssertTrue(guessed.sensorSummary.hasSuffix("wrong PIN entered 3 times"), "a control: last (\(guessed.sensorSummary))")
        XCTAssertNil(EventRow.summaryLineLimit(for: guessed))
        XCTAssertEqual(EventRow.summaryLineLimit(for: event([.motion, .power, .proximity])), 1, "a control: no PIN tried")
    }

    // MARK: - VoiceOver and AssistiveTouch (numbers 11 and 13; full-12, full-85, field-25)

    private static let voiceOverOn = "VoiceOver is on, so a touch on the armed screen may leave no record, and holding it for 5 "
        + "seconds may not open the PIN screen."
    private static let assistiveTouchOn = "AssistiveTouch is on. Its button stays on the armed screen, and anyone can lock this "
        + "iPhone with it, which pauses monitoring. To turn it off, end Guided Access and go to iOS Settings → Accessibility → Touch."

    /// Each is a warning in the list, in the owner's words. Red: neither was said, under "Nothing to fix.".
    func testVoiceOverAndAssistiveTouchAreWarnedOf() {
        for (words, set) in [(Self.voiceOverOn, { $0.voiceOverOn = true }), (Self.assistiveTouchOn, { $0.assistiveTouchOn = true })]
            as [(String, (inout ArmCheck.Input) -> Void)] {
            var input = ArmCheck.Input()
            XCTAssertFalse(ArmCheck.lines(input).contains { $0.text == words }, "a control: off")
            set(&input)
            let lines = ArmCheck.lines(input)
            XCTAssertEqual(lines.first { $0.text == words }?.level, .orange, "\(lines.map(\.text))")
            XCTAssertFalse(ArmCheck.showsNothingToFix(lines), "a warning")
        }
    }

    /// The engine asks iOS as the arming screen comes, as Guided Access starts or ends, and at iOS's own notices. AssistiveTouch
    /// is answered for only while Guided Access is on (`UIAccessibility.h`), so its line comes as Guided Access starts, on the
    /// same screen. Red: nothing asked.
    func testTheListFollowsVoiceOverAndAssistiveTouch() {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion, .camera] }
        phone.engine.simulateGuidedAccessForTesting(on: false)
        phone.engine.assistiveFeaturesForTesting = MonitoringEngine.AssistiveFeatures(voiceOver: true, assistiveTouch: true)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "a control: the first arming screen")
        XCTAssertTrue(texts(phone).contains(Self.voiceOverOn), "at the ARM tap: \(texts(phone))")
        XCTAssertFalse(texts(phone).contains(Self.assistiveTouchOn), "iOS has no answer without Guided Access")
        phone.engine.simulateGuidedAccessForTesting(on: true)
        XCTAssertTrue(texts(phone).contains(Self.assistiveTouchOn), "as Guided Access starts: \(texts(phone))")
        phone.engine.assistiveFeaturesForTesting = MonitoringEngine.AssistiveFeatures()
        for notice in [UIAccessibility.voiceOverStatusDidChangeNotification, UIAccessibility.assistiveTouchStatusDidChangeNotification] {
            NotificationCenter.default.post(name: notice, object: nil)
        }
        XCTAssertTrue(pump(until: { !self.texts(phone).contains(Self.voiceOverOn) && !self.texts(phone).contains(Self.assistiveTouchOn) },
                           timeout: 2), "at iOS's notices: \(texts(phone))")
    }
}
