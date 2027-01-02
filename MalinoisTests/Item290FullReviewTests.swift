//
//  Item290FullReviewTests.swift
//  MalinoisTests
//
//  BACKLOG 290: what the full review of 1.18 found in the arming screen, the siren's volume, Vision and the armed screen (docs/verification/1.18-full-review/findings.md),
//  and two rulings of the developer of 2026-12-29: the first arm asks for Guided Access like any other, and an arm while no PIN is taken asks first. Written before the
//  changes, red at that commit unless marked a guard.
//

import AVFoundation
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290FullReviewTests: XCTestCase {
    private typealias Rig = Item290ArmedRig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290FullReview")
    }

    override func tearDown() {
        MainActor.assumeIsolated {   // a wait left behind would stand in every other test's arming list
            KeychainService.clocksForTesting = nil
            KeychainService.wipeStalePINData()
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func wait(_ what: String, _ timeout: TimeInterval = 5, line: UInt = #line, until condition: () -> Bool) {
        XCTAssertTrue(Rig.pump(until: condition, timeout: timeout), what, line: line)
    }

    // MARK: - The words on the volume (G-12, M2-15)

    /// Under Guided Access there is no Control Center, and "Cancel" leads to a slider that can't be moved: each line names the step that comes first. Without it the
    /// words are as they were. Red: they named a step that can't be taken.
    func testUnderGuidedAccessEachLineOnTheVolumeNamesTheFirstStep() {
        func lines(_ change: (inout ArmCheck.Input) -> Void) -> [String] {
            var input = ArmCheck.Input()
            change(&input)
            return ArmCheck.lines(input).map(\.text)
        }
        XCTAssertEqual(lines { ($0.volumeLow, $0.countsDown) = (true, true) }.first, "The siren's volume was low. Cancel, end Guided Access, then turn it up.")
        XCTAssertEqual(lines { $0.volumeNotKnown = .noSlider }.first, "End Guided Access, then check the siren's volume in Control Center.")
        let without: (inout ArmCheck.Input) -> Void = { $0.guidedAccessOn = false }
        XCTAssertTrue(lines { without(&$0); ($0.volumeLow, $0.countsDown) = (true, true) }.contains("The siren's volume was low. Cancel and turn it up so it can be heard."))
        XCTAssertTrue(lines { without(&$0); $0.volumeNotKnown = .noSlider }.contains("Check the siren's volume in Control Center."))
    }

    // MARK: - iOS's number while the siren sounds (G-4, G2-1)

    /// iOS's number is right a moment after a session with play and record is on, the siren's in Siren mode, and stayed old in one with playback, its other setting (the
    /// 17 Pro, 2026-12-29). So only the first says so, and not at once.
    func testOnlyTheSpeakersSettingMakesTheVolumeKnown() {
        for onSpeaker in [true, false] {
            let siren = SirenPlayer()
            siren.goFullVolume(onSpeaker: onSpeaker)
            defer { siren.stop() }
            wait("it plays - a control") { siren.isPlaying }
            XCTAssertFalse(siren.hasMadeTheVolumeKnown, "at once, on the speaker's setting: \(onSpeaker)")
            Rig.pump(until: { false }, timeout: 1.3)
            XCTAssertEqual(siren.hasMadeTheVolumeKnown, onSpeaker, "on the speaker's setting: \(onSpeaker)")
            siren.stop()
            XCTAssertFalse(siren.hasMadeTheVolumeKnown, "and not once it is over")
        }
    }

    // MARK: - Vision, while an alarm begins and the camera changes sides (G-1)

    /// A touch's photo is by the front camera, and the rear one is asked for again after it. An alarm that begins before it runs drops that request, which may have
    /// wanted the microphone: it is asked for once more, for photos, without it. Red: never, and Vision, which waits for the rear camera's pictures, judged none for as
    /// long as the siren sounded.
    func testTheCameraThatTheSirenDropsIsAskedForAgain() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 20
        let phone = Rig.phone(timing: timing) {
            ($0.enabledSensors, $0.jammingResponse) = ([.touch, .motion, .vision, .camera], true)
            ($0.cameraPosition, $0.cameraReadiness, $0.captureMode) = (.rear, .instant, .photo)
        }
        var fails = false
        phone.engine.evidencePushForTesting = { _ in
            while !fails { try? await Task.sleep(for: .milliseconds(10)) }
            return .init(syncState: .localOnly, metaFailureWasInterference: true)
        }
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        wait("the rear camera runs - a control") { phone.camera.visionLens == .rear }
        phone.camera.holdStills = true
        phone.engine.handleTrip(.touch)
        wait("its photo, by the front camera - a control") { phone.camera.stills.count == 1 && phone.camera.visionLens == .front }
        phone.camera.holdNextWarmUp = true
        phone.camera.releaseStills()
        wait("the rear one is asked for - a control") { phone.camera.heldWarmUps == 1 && phone.engine.sessionPhase == .watching }
        XCTAssertEqual(phone.engine.visionWaitsForALensForTesting, true, "and Vision waits for it - a control")
        phone.settings.captureMode = .clip3
        fails = true
        wait("its record can't be sent, and that alarm takes no photo - a control") { phone.engine.siren.soundRequestsForTesting > 0 }
        phone.camera.releaseHeldWarmUp()
        wait("it runs, and Vision with it", 3) { phone.camera.visionLens == .rear && phone.engine.visionWaitsForALensForTesting == false }
        XCTAssertTrue(phone.engine.alertActive, "while the siren sounds - a control")
        XCTAssertEqual(phone.camera.warmUps.last?.forClips, false, "without the microphone")
    }

    // MARK: - "Until clear" (A-3, G-7)

    /// The clip's quiet time and its ceiling go by the clock that no setting moves. Here that clock stands still: the clip goes on however long the other one runs, and
    /// ends as the quiet time is over on this one. Red: it went by the iPhone's own clock, which a correction moves.
    func testAnUntilClearClipGoesByTheSteadyClock() {
        var timing = EngineCharacterizationTests.fastTiming
        (timing.untilClearIdle, timing.untilClearMax, timing.untilClearPoll) = (0.4, 60, 0.02)
        let phone = Rig.phone(timing: timing) { $0.enabledSensors.insert(.camera); $0.captureMode = .untilClear }
        var lapse = ContinuousClock.now
        phone.engine.capturePipeline.lapseClockForTesting = { lapse }
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.handleTrip(.motion)
        wait("the clip runs - a control") { phone.engine.capturePipeline.isCapturingUntilClear }
        Rig.pump(until: { !phone.engine.capturePipeline.isCapturingUntilClear }, timeout: 1.5)
        XCTAssertTrue(phone.engine.capturePipeline.isCapturingUntilClear, "nothing has passed on the steady clock")
        lapse += .seconds(0.5)
        wait("and now it is over", 2) { !phone.engine.capturePipeline.isCapturingUntilClear }
    }

    // MARK: - "Armed for" (A-10)

    /// How long it is armed goes by the clock that no setting moves. Red: by the iPhone's own.
    func testArmedForGoesByTheSteadyClock() throws {
        let phone = Rig.phone()
        var lapse = ContinuousClock.now
        phone.engine.lapseClockForTesting = { lapse }
        XCTAssertNil(phone.engine.armedFor, "not armed")
        Rig.arm(phone)
        lapse += .seconds(600)
        XCTAssertEqual(try XCTUnwrap(phone.engine.armedFor), 600, accuracy: 2)
        phone.engine.disarm()
        XCTAssertNil(phone.engine.armedFor)
    }

    /// The digits above the PIN pad themselves: ten minutes later on that clock, they say so at the next second. A guard, for the pad could count by another clock
    /// (astra-118R-29).
    func testThePadShowsTheTimeOfTheSteadyClock() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.disarmEntryTimeout = 60   // the pad stays open
        let phone = Rig.phone(timing: timing)
        var lapse = ContinuousClock.now
        phone.engine.lapseClockForTesting = { lapse }
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.beginDisarmEntry()
        let recorder = OnScreenRecorder()
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "a scene - a control"))
        window.frame = CGRect(origin: .zero, size: CGSize(width: 402, height: 874))
        window.rootViewController = UIHostingController(rootView: ArmedView().environmentObject(phone.engine).environmentObject(phone.settings)
            .environmentObject(CameraController()).environment(\.onScreenRecorder, recorder))
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let isThere = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains("Armed for 0:00") }
        XCTAssertTrue(isThere, "the time - a control: \(recorder.shown)")
        lapse += .seconds(600)
        let counts = await Item265Rig.waitUntil(timeout: 4) { recorder.shown.contains("Armed for 10:00") }
        XCTAssertTrue(counts, "ten minutes later: \(recorder.shown.filter { $0.hasPrefix("Armed for") })")
    }

    // MARK: - The standard warning (A-11, M2-12)

    /// It says what Malinois knows: that something tripped. That it records, only while it does. An owner's own words stay. Red: a recording, an unauthorized person
    /// and a saved log, whatever had happened.
    func testTheStandardWarningSaysWhatMalinoisKnows() throws {
        let words = "This device is protected. Activity has been detected."
        XCTAssertEqual(AppSettings.shownAlertMessage(AppSettings.defaultAlertMessage, recording: false), words)
        XCTAssertEqual(AppSettings.shownAlertMessage(AppSettings.defaultAlertMessage, recording: true), "Recording in progress. " + words)
        XCTAssertEqual(AppSettings.shownAlertMessage("Hands off.", recording: true), "Hands off.")
        XCTAssertEqual(AppSettings.shownAlertMessage("", recording: false), words)
    }

    /// Settings that were saved by an earlier version have its standard text: it becomes the new one, in the field too. An owner's own stays. Red: the old one stayed.
    func testAnEarlierVersionsStandardWarningBecomesTheNewOne() throws {
        let earlier = "Recording in progress. This device is protected. Unauthorized access has been logged."
        for (stored, kept) in [(earlier, "This device is protected. Activity has been detected."), ("Hands off.", "Hands off.")] {
            let settings = AppSettings(alarm: true)
            settings.alertMessage = stored
            let read = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
            XCTAssertEqual(read.alertMessage, kept)
        }
    }

    // MARK: - The first arm (the developer, 2026-12-29: ADR 0010)

    /// A new install's first arm waits for Guided Access like every other one, and one tap on "Don't require it for this arm" is enough. Red: Malinois waived it by itself.
    func testTheFirstArmAsksForGuidedAccessToo() {
        let key = "com.malinois.onboarding.hasArmedOnce", saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        let phone = Rig.phone { ($0.requireGuidedAccess, $0.gracePeriodSeconds) = (true, 60) }
        phone.engine.beginArming()
        defer { phone.engine.disarm() }
        XCTAssertTrue(phone.engine.armingBlockedByGuidedAccess)
        XCTAssertFalse(phone.store.events.contains { $0.stateChange == "gaLifted" }, "nobody has waived anything")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "no countdown")
        phone.engine.liftGuidedAccessRequirementForThisArm()
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == "gaLifted" }.count, 1, "the owner's tap has its entry")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "one tap is enough")
    }

    // MARK: - The choice and "Before you arm" (astra-118R-11)

    /// The cover over the arming screen, once it stands: iOS's own, animated.
    private var coverStands: Bool {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.contains { window in
            guard let up = window.rootViewController?.presentedViewController, !(up is UIAlertController) else { return false }
            return !up.isBeingPresented && !up.isBeingDismissed && up.view.window != nil
        }
    }

    /// A new install without Guided Access, in the real app: one tap on "Don't require it for this arm", Start countdown, and "Before you arm" covers the screen, also
    /// after "Arm anyway". "I understand" starts the countdown: the choice holds for this attempt. The next one asks again. A guard, or red where the covered screen
    /// counts as gone.
    func testTheChoiceHoldsWhileBeforeYouArmCoversTheScreen() async throws {
        try Item290AppOnScreen.setPIN()
        let flags = ["hasArmedOnce"].map { "com.malinois.onboarding." + $0 }, saved = flags.map { UserDefaults.standard.object(forKey: $0) }
        let acknowledged = (OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedNoDeleteBriefing)
        defer {
            for (flag, value) in zip(flags, saved) { UserDefaults.standard.set(value, forKey: flag) }
            (OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedNoDeleteBriefing) = acknowledged
        }
        for asksFirst in [false, true] {
            let what = "asked first: \(asksFirst)"
            UserDefaults.standard.set(false, forKey: flags[0])
            (OnboardingState.acknowledgedDisarmBriefing, OnboardingState.acknowledgedNoDeleteBriefing) = (false, false)
            if asksFirst { try lockOut() }
            let phone = try await Item265Rig.phone()
            (phone.settings.requireGuidedAccess, phone.settings.gracePeriodSeconds) = (true, 60)
            phone.engine.simulateGuidedAccessForTesting(on: false)
            let app = try Item290AppOnScreen(phone)
            func press(_ label: String, line: UInt = #line) async throws {
                let isThere = await Item265Rig.waitUntil(timeout: 5) { app.recorder.actions[label] != nil }
                XCTAssertTrue(isThere, "\(label) - a control, \(what)", line: line)
                try XCTUnwrap(app.recorder.actions[label], line: line)()
            }
            phone.engine.beginArming()
            try await press("Don't require it for this arm")
            try await press("Start countdown")
            if asksFirst {
                let asked = await Item265Rig.waitUntil(timeout: 5) { phone.engine.armAnywayAsked }
                XCTAssertTrue(asked, "the question - a control")
                try await Task.sleep(for: .seconds(1))
                try await press("Arm anyway")
            }
            let covered = await Item265Rig.waitUntil(timeout: 5) { phone.engine.firstArmBriefing != nil && self.coverStands }
            XCTAssertTrue(covered, "\"Before you arm\" covers the screen - a control, \(what)")
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertTrue(phone.engine.guidedAccessLiftedThisArm, "the choice, under the cover, \(what)")
            phone.engine.acknowledgeFirstArmBriefing()
            let counts = await Item265Rig.waitUntil(timeout: 5) { phone.engine.state == .arming }
            XCTAssertTrue(counts, "the countdown, \(what)")
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(phone.engine.state, .arming, "and it goes on, \(what)")
            phone.engine.cancelArming()
            let isHome = await Item265Rig.waitUntil(timeout: 5) { app.recorder.actions["Start countdown"] == nil && !self.coverStands }
            XCTAssertTrue(isHome, "Home - a control, \(what)")
            phone.engine.beginArming()
            XCTAssertTrue(phone.engine.armingBlockedByGuidedAccess, "the next attempt asks again, \(what)")
            phone.engine.cancelArming()
            app.close()
        }
    }

    // MARK: - An arm while no PIN is taken (the developer, 2026-12-29: ADR 0101)

    /// A PIN, and nine wrong ones in a row, at a clock that stands: eight minutes.
    private func lockOut() throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN("4821"))
        KeychainService.resetAttempts()
        KeychainService.clocksForTesting = (awake: 10_000, asleep: 0)
        for _ in 0..<9 { _ = KeychainService.recordFailure() }
    }

    /// Whoever arms while no PIN is taken can't disarm: Start countdown asks first, with the reason, once for an arm. Cancel leaves the arming screen as it was. Red:
    /// the countdown started.
    func testAnArmDuringAWaitAsksFirst() throws {
        try lockOut()
        let phone = Rig.phone { $0.gracePeriodSeconds = 60 }
        phone.engine.beginArming()
        defer { phone.engine.disarm() }
        phone.engine.startCountdownTapped()
        XCTAssertTrue(phone.engine.armAnywayAsked)
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "no countdown before the answer")
        XCTAssertEqual(phone.engine.armAnywayRisks.title, "You can't disarm yet")
        XCTAssertEqual(phone.engine.armAnywayRisks.message, "Too many wrong PINs. You can't disarm for the next 8 minutes.")
        phone.engine.armAnywayAsked = false   // Cancel
        phone.engine.startCountdownTapped()
        XCTAssertTrue(phone.engine.armAnywayAsked, "asked again")
        phone.engine.armAnyway()
        XCTAssertFalse(phone.engine.armAnywayAsked)
        XCTAssertNotEqual(phone.engine.state, .disarmed)
        XCTAssertTrue(phone.engine.state == .arming || phone.engine.firstArmBriefing != nil, "it goes on")
    }

    private static let waitAlone = "Too many wrong PINs. You can't disarm for the next 8 minutes."
    private static let aSaveFailed = "Events, photos and clips from this armed session may not be saved on this iPhone."

    /// A phone at the first arming screen, with nothing asked yet.
    private func arming(saveFails: Bool = false, slowly: Bool = false) -> Item290ArmedPhone {
        let phone = Rig.phone { $0.gracePeriodSeconds = 60 }
        phone.store.drainIOForTesting()
        phone.store.switchesForTesting.logSaveFails = saveFails
        if slowly { phone.store.switchesForTesting.writeDelay = 0.3 }
        phone.engine.beginArming()
        return phone
    }

    /// Start countdown has gone on: the countdown runs, or "Before you arm" is up, which comes before it on a new install.
    private func goesOn(_ phone: Item290ArmedPhone) -> Bool { phone.engine.state == .arming || phone.engine.firstArmBriefing != nil }

    /// A save that fails from here on, and has been heard of.
    private func aSaveFails(_ phone: Item290ArmedPhone) {
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
        wait("a save has failed - a control") { phone.store.persistDegraded }
    }

    /// Both reasons are collected at one moment, a save that has not ended yet included, and the question gives both (astra-118R-4). With a failed save alone, its own
    /// words: another save can work, and photos and clips are then kept (astra-118R-14). Without either nothing is asked. Red: the wait alone, and that no photo or
    /// clip will be kept.
    func testTheQuestionGivesEachReason() throws {
        let nothing = arming()
        nothing.engine.startCountdownTapped()
        XCTAssertFalse(nothing.engine.armAnywayAsked, "nothing to ask")
        nothing.engine.disarm()
        let one = arming(saveFails: true, slowly: true)
        one.engine.startCountdownTapped()
        XCTAssertEqual(one.engine.armAnywayRisks.title, "The event log can't be saved")
        XCTAssertEqual(one.engine.armAnywayRisks.message, Self.aSaveFailed)
        one.engine.cancelArming()
        try lockOut()
        let both = arming(saveFails: true, slowly: true)
        XCTAssertFalse(both.store.persistDegraded, "no screen has heard of it - a control")
        both.engine.startCountdownTapped()
        XCTAssertEqual(both.engine.armAnywayRisks.title, "You can't disarm yet, and the event log can't be saved")
        XCTAssertEqual(both.engine.armAnywayRisks.message, Self.waitAlone + " " + Self.aSaveFailed)
        both.engine.armAnyway()
        Rig.pump(until: { false }, timeout: 1)
        XCTAssertFalse(both.engine.armAnywayAsked, "each was shown, and none is asked twice")
        XCTAssertNotEqual(both.engine.state, .disarmed)
        both.engine.cancelArming()
    }

    /// The answer accepts what the question showed. A save that failed since is asked about before anything starts, at the answer or once "Before you arm" has gone,
    /// and only that. Red: the countdown started, and nobody had said that the log can't be saved.
    func testAnAnswerAcceptsOnlyWhatWasShown() throws {
        let acknowledged = OnboardingState.acknowledgedNoDeleteBriefing
        defer { OnboardingState.acknowledgedNoDeleteBriefing = acknowledged }
        for duringTheBriefing in [false, true] {
            let what = "during the briefing: \(duringTheBriefing)"
            OnboardingState.acknowledgedNoDeleteBriefing = !duringTheBriefing
            try lockOut()
            let phone = arming()
            phone.engine.startCountdownTapped()
            XCTAssertEqual(phone.engine.armAnywayRisks.message, Self.waitAlone, "a control")
            if !duringTheBriefing { aSaveFails(phone) }
            phone.engine.armAnyway()
            if duringTheBriefing {
                XCTAssertNotNil(phone.engine.firstArmBriefing, "a control")
                aSaveFails(phone)
                phone.engine.acknowledgeFirstArmBriefing()
                phone.engine.firstArmBriefingDismissed()
            }
            Rig.pump(until: { phone.engine.armAnywayAsked }, timeout: 2)
            XCTAssertTrue(phone.engine.armAnywayAsked, what)
            XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "no countdown before the answer, \(what)")
            XCTAssertEqual(phone.engine.armAnywayRisks.title, "The event log can't be saved", what)
            XCTAssertEqual(phone.engine.armAnywayRisks.message, Self.aSaveFailed, what)
            phone.engine.armAnyway()
            XCTAssertTrue(goesOn(phone), "and now it goes on, \(what)")
            phone.engine.cancelArming()
        }
    }

    /// An answer has accepted the wait alone, and a save has failed: a question about that is owed, once the one before it or "Before you arm" has gone.
    private func aQuestionIsOwed(afterTheBriefing: Bool) throws -> Item290ArmedPhone {
        OnboardingState.acknowledgedNoDeleteBriefing = !afterTheBriefing
        try lockOut()
        let phone = arming()
        phone.engine.startCountdownTapped()
        if !afterTheBriefing { aSaveFails(phone) }
        phone.engine.armAnyway()
        if afterTheBriefing {
            XCTAssertNotNil(phone.engine.firstArmBriefing, "a control")
            aSaveFails(phone)
            phone.engine.acknowledgeFirstArmBriefing()
        }
        XCTAssertFalse(phone.engine.armAnywayAsked, "not yet - a control")
        return phone
    }

    /// Room again in that moment: the next save works, and nothing is left to ask. No question comes, and nothing starts by itself;
    /// Start countdown does. Red: it came, with a reason that was over (astra-118S-9).
    func testAnOwedQuestionAsksAboutWhatIsThereThen() throws {
        let acknowledged = OnboardingState.acknowledgedNoDeleteBriefing
        defer { OnboardingState.acknowledgedNoDeleteBriefing = acknowledged }
        for afterTheBriefing in [false, true] {
            let what = "after the briefing: \(afterTheBriefing)", phone = try aQuestionIsOwed(afterTheBriefing: afterTheBriefing)
            phone.store.switchesForTesting.logSaveFails = false
            phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion]))
            phone.store.drainIOForTesting()
            if afterTheBriefing { phone.engine.firstArmBriefingDismissed() }
            Rig.pump(until: { phone.engine.armAnywayAsked }, timeout: 1.2)
            XCTAssertFalse(phone.engine.armAnywayAsked, "\(what): \(phone.engine.armAnywayRisks.message)")
            XCTAssertFalse(goesOn(phone), "nothing starts by itself, \(what)")
            phone.engine.startCountdownTapped()
            XCTAssertTrue(goesOn(phone), "the owner's tap does, \(what)")
            phone.engine.cancelArming()
        }
    }

    /// Start countdown is tapped while a question is owed: that one is the answer to the tap, and no second one is on its way.
    /// Red: another came at once, which iOS loses while the one before it goes (astra-118S-25).
    func testATapWhileAQuestionIsOwedAsksNoSecondOne() throws {
        let acknowledged = OnboardingState.acknowledgedNoDeleteBriefing
        defer { OnboardingState.acknowledgedNoDeleteBriefing = acknowledged }
        for afterTheBriefing in [false, true] {
            let what = "after the briefing: \(afterTheBriefing)", phone = try aQuestionIsOwed(afterTheBriefing: afterTheBriefing)
            phone.engine.startCountdownTapped()
            XCTAssertFalse(phone.engine.armAnywayAsked, "at the tap, \(what)")
            XCTAssertFalse(goesOn(phone), "nor does anything start, \(what)")
            if afterTheBriefing { phone.engine.firstArmBriefingDismissed() }
            Rig.pump(until: { phone.engine.armAnywayAsked }, timeout: 2)
            XCTAssertTrue(phone.engine.armAnywayAsked, "the owed one, \(what)")
            XCTAssertEqual(phone.engine.armAnywayRisks.message, Self.aSaveFailed, what)
            phone.engine.armAnyway()
            XCTAssertTrue(goesOn(phone), "and its answer goes on, \(what)")
            phone.engine.cancelArming()
        }
    }

    /// iOS's own question over the arming screen.
    private func question(_ window: UIWindow) -> UIAlertController? {
        window.rootViewController?.presentedViewController.flatMap { $0 as? UIAlertController }.flatMap { $0.isBeingDismissed ? nil : $0 }
    }

    /// The question is left open and the wait ends: iOS never changes an open question's words, so it goes, and nothing starts by itself. Where the log can't be saved
    /// either, that is asked alone. Red: "You can't disarm for the next 8 minutes" stayed, however long (astra-118R-10).
    func testTheQuestionGoesWithTheWait() async throws {
        for logFails in [false, true] {
            let what = "the log fails: \(logFails)"
            try lockOut()
            let phone = arming(saveFails: logFails)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "a scene - a control")
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: CGSize(width: 402, height: 874))
            window.rootViewController = UIHostingController(rootView: ArmingView().environmentObject(phone.engine).environmentObject(phone.settings))
            window.isHidden = false
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            try await Task.sleep(for: .seconds(1))
            phone.engine.startCountdownTapped()
            let asked = await Item265Rig.waitUntil(timeout: 5) { self.question(window)?.message?.hasPrefix(Self.waitAlone) == true }
            XCTAssertTrue(asked, "the question - a control, \(what): \(self.question(window)?.message ?? "none")")
            try await Task.sleep(for: .seconds(2.5))
            XCTAssertNotNil(question(window), "it stays while the wait runs, \(what)")
            KeychainService.clocksForTesting = (awake: 10_000 + 481, asleep: 0)
            let isRight = await Item265Rig.waitUntil(timeout: 5) { self.question(window)?.message == (logFails ? Self.aSaveFailed : nil) }
            XCTAssertTrue(isRight, "\(what): \(self.question(window)?.message ?? "none")")
            XCTAssertEqual(phone.engine.armAnywayAsked, logFails, what)
            XCTAssertFalse(goesOn(phone), "nothing starts by itself, \(what)")
            if logFails { phone.engine.armAnyway() } else { phone.engine.startCountdownTapped() }
            XCTAssertTrue(goesOn(phone), "the owner's tap does, \(what)")
            phone.engine.cancelArming()
        }
    }
}
