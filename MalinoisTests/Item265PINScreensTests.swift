//
//  Item265PINScreensTests.swift
//  MalinoisTests
//
//  BACKLOG item 265's group 1, the PIN screens (docs/design/pin-screens.md). Part 1, item 234's A6: the red lines,
//  "Incorrect PIN" and PIN setup's two, show until the next digit is typed; they never showed, cleared by the same
//  update that emptied the entry. Part 2, item 243's fable-4 (RULED B): while the screen is recorded or mirrored, a line
//  says so above every PIN pad and on the arming screen, and a key does not light up while pressed. Each test goes
//  through a laid-out screen, as the app shows it, but the key's face, which is drawn pressed and not pressed, since a
//  unit test cannot hold a finger on a key. Written before the fixes, red at that commit.
//
//  Part 3, item 242's A10 (RULED B, ADR 0109): a wrong PIN on any pad but the armed screen's writes one status entry
//  naming the pad, at once, with no photo and no alert; Home counts these entries as new; the reinstall record's
//  question is asked when the resume screen first shows, so a wrong PIN there cannot cost that record. With it, item
//  253's T4 (each pad offers Face ID or Touch ID only as its caller lets it) and T9 (the armed pad's wrong PIN, through
//  the armed screen). Each pad is opened as the app opens it: Home's gates by their buttons, the resume screen through
//  the launch's own screen (RootView). Two stand-ins, each said where it is used: the entry a set-aside log's Delete pad
//  writes during a visit to the log, written by the engine call that pad makes; and iOS's yes to Forgot PIN?'s device
//  authentication. Written before the change, red at that commit.
//
//  The end look's fixes (gpt6.2-astra's look at the feature, the owner's ruling of 2026-12-02): finding 1, the keys
//  stay where they are when a retry's first digit takes a red line off, on the entry pad and on setup, with finding
//  8's gaps (the line through a lockout's end, and a pad opened again); finding 2, a wrong PIN the owner has seen and
//  the log has since dropped is not new again when a pull brings back its copy. One more stand-in, said where it is
//  used: a lockout of a few seconds written in the Keychain. Written before the fixes, red at that commit.
//
//  BACKLOG 265's group 4 (ADR 0113): the first run's step offering Verify iCloud access, through the same launch
//  screen, never covers the countdown a resume's end starts, and follows a resume that starts none.
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item265PINScreensTests: XCTestCase {
    private static let pin = "4821"
    private static let screenSize = CGSize(width: 402, height: 874)

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265PIN")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Part 1: the red lines (item 234's A6)

    /// After a wrong PIN, "Incorrect PIN" stays on the pad until the next digit is typed. Red: the change that emptied
    /// the entry took it off in the same moment, so it never showed. Since 1.17 it says that the next one waits for ✓, as it does on
    /// every pad after a wrong PIN, one that had submitted by itself before included (A12, field-38; the owner, 2026-12-22: "Approve
    /// all eight"). Red for that: "Incorrect PIN", and the right PIN typed next did nothing.
    func testAWrongPINSaysIncorrectPINUntilTheNextDigit() async throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN(Self.pin))
        defer { KeychainService.wipeStalePINData() }   // the PIN, and the count the wrong PIN left
        let screen = try layOut(entryPad())
        defer { screen.close() }
        await submit("1357", on: screen)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(screen.recorder.shown.contains("Incorrect PIN. Type it again, then tap ✓."),
                      "after a wrong PIN: \(screen.recorder.shown)")
        XCTAssertNotNil(screen.recorder.actions["PIN key ✓"], "a control: the key it names")
        await press("PIN key 2", on: screen)
        let gone = await settles { !screen.recorder.shown.contains(PINEntryView.incorrectPINLine) }
        XCTAssertTrue(gone, "the next digit takes it off: \(screen.recorder.shown)")
    }

    /// A confirmation that does not match: setup goes back to its first entry and says why until the next digit.
    /// Red: it went back saying nothing.
    func testSetupSaysThePINsDidNotMatchUntilTheNextDigit() async throws {
        let screen = try layOut(PINSetupView(savePIN: { _ in true }, onDone: {}))
        defer { screen.close() }
        await enter("7394", on: screen)
        try await Task.sleep(for: .seconds(1))   // the move to "Confirm your PIN", and its animation
        await enter("7395", on: screen)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(screen.recorder.shown.contains(PINSetupView.mismatchLine),
                      "after a confirmation that does not match: \(screen.recorder.shown)")
        await press("PIN key 1", on: screen)
        let gone = await settles { !screen.recorder.shown.contains(PINSetupView.mismatchLine) }
        XCTAssertTrue(gone, "the next digit takes it off: \(screen.recorder.shown)")
    }

    /// A save that fails: setup goes back to its first entry and says so until the next digit. Red: it went back
    /// saying nothing.
    func testSetupSaysTheSaveFailedUntilTheNextDigit() async throws {
        let screen = try layOut(PINSetupView(savePIN: { _ in false }, onDone: {}))
        defer { screen.close() }
        await enter("7394", on: screen)
        try await Task.sleep(for: .seconds(1))
        await enter("7394", on: screen)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(screen.recorder.shown.contains(PINSetupView.saveFailedLine),
                      "after a save that failed: \(screen.recorder.shown)")
        await press("PIN key 1", on: screen)
        let gone = await settles { !screen.recorder.shown.contains(PINSetupView.saveFailedLine) }
        XCTAssertTrue(gone, "the next digit takes it off: \(screen.recorder.shown)")
    }

    /// A PIN that is easy to guess is warned of before setup goes on: with iOS's alert over the pad, the same four digits typed again
    /// save nothing. Otherwise setup takes 1234 or a year without a word, and they are among the first that an intruder tries (BACKLOG
    /// 290, the audit's 378).
    func testAnEasyPINIsWarnedOfBeforeItIsTaken() async throws {
        let saved = Saved()
        let screen = try layOut(PINSetupView(savePIN: { saved.pins.append($0); return true }, onDone: {}))
        defer { screen.close() }
        await enter("1234", on: screen)
        let warned = await settles(within: 2) { screen.host.presentedViewController != nil }
        XCTAssertTrue(warned, "the alert is up")
        await enter("1234", on: screen)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(saved.pins, [], "nothing is saved")
    }

    // MARK: - Part 2: a recorded or mirrored screen (item 243's fable-4)

    /// The entry pad says so while the screen is captured, from the moment iOS says so to the moment it stops, with
    /// the pad on screen throughout; never otherwise. Red: it never said so. Its own keys stay unlit in that time, as the line says:
    /// otherwise whoever has the recording reads the PIN off it (BACKLOG 290, the audit's 377).
    func testTheEntryPadSaysWhileTheScreenIsRecordedOrMirrored() async throws {
        let capture = Capture()
        let screen = try layOut(CaptureHost(capture: capture, content: entryPad()))
        defer { screen.close() }
        let padUp = await settles { screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(padUp, "the pad: \(screen.recorder.actions.keys.sorted())")
        XCTAssertFalse(screen.recorder.shown.contains(ScreenCapture.line), "not while the screen is not captured")
        XCTAssertTrue(screen.recorder.shown.contains(ScreenCapture.keyReport(lightsUp: true)), "the keys light up then")
        capture.captured = true
        let said = await settles { screen.recorder.shown.contains(ScreenCapture.line) }
        XCTAssertTrue(said, "while it is: \(screen.recorder.shown)")
        let unlit = await settles(within: 2) {
            screen.recorder.shown.contains(ScreenCapture.keyReport(lightsUp: false))
                && !screen.recorder.shown.contains(ScreenCapture.keyReport(lightsUp: true))
        }
        XCTAssertTrue(unlit, "and no key of the pad lights up: \(screen.recorder.shown)")
        capture.captured = false
        let unsaid = await settles { !screen.recorder.shown.contains(ScreenCapture.line) }
        XCTAssertTrue(unsaid, "and not after: \(screen.recorder.shown)")
    }

    /// PIN setup's pad says so too: a new PIN typed while the screen is captured shows in the capture as an entered
    /// one does. Red: it never said so.
    func testPINSetupSaysWhileTheScreenIsRecordedOrMirrored() async throws {
        let screen = try layOut(PINSetupView(savePIN: { _ in true }, onDone: {}).environment(\.isSceneCaptured, true))
        defer { screen.close() }
        let said = await settles { screen.recorder.shown.contains(ScreenCapture.line) }
        XCTAssertTrue(said, "setup's pad: \(screen.recorder.shown)")
    }

    /// The arming screen says so in its steps, the Guided Access check and the countdown, before the phone is left
    /// armed with the screen captured. Red: it never said so.
    func testTheArmingScreenSaysWhileTheScreenIsRecordedOrMirrored() async throws {
        let rig = makeRig()
        rig.engine.beginArming()
        XCTAssertEqual(rig.engine.state, .guidedAccessCheck, "the Guided Access check")
        let screen = try layOut(ArmingView()
            .environmentObject(rig.engine).environmentObject(rig.settings)
            .environment(\.isSceneCaptured, true))
        defer {
            screen.close()
            rig.engine.cancelArming()
        }
        let atTheCheck = await settles { screen.recorder.shown.contains(ScreenCapture.line) }
        XCTAssertTrue(atTheCheck, "the Guided Access check: \(screen.recorder.shown)")
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(rig.engine.state, .arming, "the countdown")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(screen.recorder.shown.contains(ScreenCapture.line), "the countdown: \(screen.recorder.shown)")
    }

    /// While the screen is captured, a key draws the same pressed or not, so a recording shows only the dots filling;
    /// otherwise a pressed key lights up, as before. Drawn, not pressed: a unit test cannot hold a key down. Red: a
    /// pressed key lit up either way.
    func testAKeyDoesNotLightUpWhileTheScreenIsRecordedOrMirrored() throws {
        XCTAssertEqual(try pixels(ofAKeyPressed: true, captured: true), try pixels(ofAKeyPressed: false, captured: true),
                       "while captured, a pressed key draws as one not pressed")
        XCTAssertNotEqual(try pixels(ofAKeyPressed: true, captured: false),
                          try pixels(ofAKeyPressed: false, captured: false),
                          "otherwise a pressed key lights up")
    }

    // MARK: - Part 3, each pad (item 242's A10; item 253's T4)

    /// Each of Home's four gates, opened by its button, writes one status entry for a wrong PIN, of that gate's own kind,
    /// timed when it was typed and naming no session, with no photo; and each offers Face ID or Touch ID only as Home
    /// lets it: the Event Log and Test Sensors gates may, Settings and ARM never (T4). Red: no gate wrote anything.
    func testEachOfHomesGatesWritesItsOwnEntryForAWrongPIN() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        let screen = try layOut(home(rig))
        defer { screen.close() }
        let gates: [(button: String, pad: String, kind: String, faceID: Bool)] = [
            (HomeView.eventLogAction, Self.logPad, "wrongPIN.log", true),
            (HomeView.settingsAction, Self.settingsPad, "wrongPIN.settings", false),
            (HomeView.testSensorsAction, "Enter PIN to test sensors", "wrongPIN.test", true),
            (HomeView.armAction, "Enter PIN to arm", "wrongPIN.arm", false),
        ]
        for gate in gates {   // four wrong PINs: the lockout's wait begins at the fifth
            await press(gate.button, on: screen)
            guard await padUp(gate.pad, on: screen) else { continue }
            assertFaceID(gate.faceID, on: screen, gate.pad)
            let before = Set(rig.store.events.map(\.id))
            let typed = Date()
            await submit(Self.wrongPIN, on: screen)
            _ = await settles(within: 3) { !self.wrongPINEntries(in: rig, since: before).isEmpty }
            let written = wrongPINEntries(in: rig, since: before)
            XCTAssertEqual(written.compactMap(\.stateChange), [gate.kind], "\(gate.pad): one entry, of its gate's kind")
            if let entry = written.first {
                XCTAssertEqual(entry.armedSession, Event.noArmedSession, "\(gate.pad): naming no session")
                XCTAssertLessThan(abs(entry.startDate.timeIntervalSince(typed)), 5, "\(gate.pad): timed when it was typed")
            }
            await cancel(gate.pad, on: screen)
        }
        XCTAssertTrue(rig.camera.stills.isEmpty, "no photo")
    }

    /// Guard: the right PIN at a gate writes no wrong-PIN entry, and neither does a refusal that compared no PIN. The
    /// refusal is made on a pad drawn open, as one drawn locked never asks the verifier (the look's finding 8): the PIN is
    /// gone from the Keychain after the pad opened, so the verifier refuses without comparing, as it does for a sealed
    /// Keychain or a lockout begun after the pad last read it. Passes at red, where nothing is written.
    func testTheRightPINOrARefusalAtAGateWritesNoWrongPINEntry() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        let screen = try layOut(home(rig))
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        guard await padUp(Self.logPad, on: screen) else { return }
        await submit(Self.pin, on: screen)
        let open = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        XCTAssertTrue(open, "the right PIN opens the log: \(screen.recorder.actions.keys.sorted())")
        XCTAssertTrue(wrongPINEntries(in: rig).isEmpty, "and writes no wrong-PIN entry")
        await press(HomeView.eventLogBack, on: screen)
        await press(HomeView.eventLogAction, on: screen)
        guard await padUp(Self.logPad, on: screen) else { return }
        KeychainService.wipeStalePINData()   // after the pad read the lockout and the PIN's length
        await enter(Self.wrongPIN, on: screen)   // the pad submits at the length it read
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(screen.recorder.shown.contains(Self.logPad), "the pad stands")
        XCTAssertFalse(screen.recorder.shown.contains(PINEntryView.incorrectPINLine), "no PIN was compared")
        XCTAssertTrue(wrongPINEntries(in: rig).isEmpty, "a refusal is no wrong PIN: \(kinds(in: rig))")
    }

    /// Settings' Change PIN, its first step: a wrong current PIN writes one entry of its kind; the right one moves on to
    /// the new PIN and writes none. PIN only (T4). Red: nothing was written.
    func testAWrongPINAtChangePINWritesItsEntry() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        let screen = try layOut(ChangePINView().environmentObject(rig.engine).environmentObject(rig.settings))
        defer { screen.close() }
        guard await padUp("Enter current PIN", on: screen) else { return }
        assertFaceID(false, on: screen, "Change PIN")
        await assertOneEntry("wrongPIN.changePIN", in: rig, typing: Self.wrongPIN, on: screen)
        await assertNoWrongPINEntry(in: rig, typing: Self.pin, on: screen) {
            !screen.recorder.shown.contains("Enter current PIN")
        }
    }

    /// A new PIN typed twice on Change PIN's own screen is saved, and the log says that the PIN was changed. Otherwise someone who
    /// knows the PIN changes it, the owner is locked out, and the Event Log has no word of it (BACKLOG 290, the audit's 97).
    func testANewPINTypedAtChangePINIsSavedAndOnTheRecord() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        let screen = try layOut(ChangePINView().environmentObject(rig.engine).environmentObject(rig.settings))
        defer { screen.close() }
        guard await padUp("Enter current PIN", on: screen) else { return }
        await submit(Self.pin, on: screen)
        let onwards = await settles { !screen.recorder.shown.contains("Enter current PIN") }
        XCTAssertTrue(onwards, "the current PIN leads on to the new one - a control: \(screen.recorder.shown)")
        await enter("7394", on: screen)
        try await Task.sleep(for: .seconds(1))   // the move to "Confirm your PIN", and its animation
        await enter("7394", on: screen)
        let recorded = await settles { self.kinds(in: rig).contains("pinChanged") }
        XCTAssertTrue(KeychainService.verify("7394"), "the new PIN is the PIN - a control")   // once: each wrong try counts
        XCTAssertTrue(recorded, "the log says that the PIN was changed: \(kinds(in: rig))")
        XCTAssertEqual(kinds(in: rig).filter { $0 == "pinChanged" }.count, 1, "in one entry")
    }

    /// A set-aside log's Delete: a wrong PIN on its pad writes one entry of its kind; the right one opens the
    /// confirmation and writes none. PIN only (T4). Red: nothing was written.
    func testAWrongPINAtASetAsideLogsDeleteWritesItsEntry() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        rig.store.drainIOForTesting()
        let log = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.corrupt-1762520000.json")
        try JSONEncoder().encode([earlierTrip()]).write(to: log)
        rig.store.refreshSetAsideLogs()
        let screen = try layOut(NavigationStack { SetAsideLogView(log: SetAsideLog(url: log)) }
            .environmentObject(rig.store).environmentObject(rig.engine)
            .environmentObject(rig.settings))
        defer { screen.close() }
        await press(SetAsideLogWords.deleteButton, on: screen)
        guard await padUp(SetAsideLogWords.deletePINTitle, on: screen) else { return }
        assertFaceID(false, on: screen, "Delete")
        await assertOneEntry("wrongPIN.deleteSetAside", in: rig, typing: Self.wrongPIN, on: screen)
        await assertNoWrongPINEntry(in: rig, typing: Self.pin, on: screen) {
            screen.recorder.shown.contains(SetAsideLogWords.deleteTitle)
        }
        await press("Cancel: " + SetAsideLogWords.deleteTitle, on: screen)
    }

    /// The pad that stops an automatic re-arm, over its countdown, before its session is live: a wrong PIN writes one
    /// entry of its kind, naming no session; the right one stops the re-arm and writes none. PIN only (T4). Red:
    /// nothing was written.
    func testAWrongPINOnTheReArmsPadBeforeItsSessionIsLiveNamesNoSession() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = launchOwingAReArm(grace: 60)
        let counting = await settles { rig.engine.state == .arming && rig.engine.armWasAutoRecovered }
        XCTAssertTrue(counting, "the owed re-arm counts down")
        let screen = try layOut(RecoveryCancelPINView {}.environmentObject(rig.engine).environmentObject(rig.settings))
        defer { screen.close() }
        guard await padUp(Self.stopReArmPad, on: screen) else { return }
        assertFaceID(false, on: screen, "the re-arm's pad")
        let entry = await assertOneEntry("wrongPIN.stopReArm", in: rig, typing: Self.wrongPIN, on: screen)
        XCTAssertEqual(entry?.armedSession, Event.noArmedSession, "naming no session: none is live")
        await assertNoWrongPINEntry(in: rig, typing: Self.pin, on: screen) { rig.engine.state == .disarmed }
    }

    /// The same pad left up through the calibration card after its session went live (a limit, ADR 0109): a wrong PIN
    /// there is a status entry naming that session, not the armed pad's photographed record. Red: nothing was written.
    func testAWrongPINOnTheReArmsPadDuringTheCalibrationCardNamesTheLiveSession() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = launchOwingAReArm(grace: 0, review: 30)
        let reviewing = await settles { rig.engine.showingCalibrationReview }
        XCTAssertTrue(reviewing, "the calibration card is up")
        let live = try XCTUnwrap(rig.engine.liveArmedSession, "the session is live from its armed entry")
        let screen = try layOut(RecoveryCancelPINView {}.environmentObject(rig.engine).environmentObject(rig.settings))
        defer {
            screen.close()
            rig.engine.disarm()
        }
        guard await padUp(Self.stopReArmPad, on: screen) else { return }
        let entry = await assertOneEntry("wrongPIN.stopReArm", in: rig, typing: Self.wrongPIN, on: screen)
        XCTAssertEqual(entry?.armedSession, live.uuidString, "naming the live session")
        XCTAssertFalse(rig.store.events.contains { ($0.wrongPINCount ?? 0) > 0 }, "not the armed pad's record")
    }

    // MARK: - Part 3, the resume screen and the reinstall record (the look's finding 1)

    /// After a reinstall that kept the PIN, with no earlier log: a wrong PIN, then the right one, on the resume screen
    /// as the launch shows it, then the first successful Verify iCloud access: both the wrong PIN's entry and the
    /// reinstall's. The answer comes from the log's folder. PIN only (T4). Red: no wrong-PIN entry.
    func testAWrongPINOnTheResumeScreenLeavesItsEntryAndTheReinstallRecordAtVerification() async throws {
        try theReinstallKeptThePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        guard try await resumeAfterAWrongPIN(rig) else { return }
        await verify(rig)
        XCTAssertEqual(kinds(in: rig).filter { $0 == "reinstalled" }.count, 1, "the reinstall's entry: \(kinds(in: rig))")
        XCTAssertEqual(wrongPINEntries(in: rig).compactMap(\.stateChange), ["wrongPIN.resume"], "and the wrong PIN's")
    }

    /// The same, the first arm coming before any verification. Red: no wrong-PIN entry.
    func testAWrongPINOnTheResumeScreenLeavesItsEntryAndTheReinstallRecordAtTheFirstArm() async throws {
        try theReinstallKeptThePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        guard try await resumeAfterAWrongPIN(rig) else { return }
        await arm(rig)
        XCTAssertEqual(kinds(in: rig).filter { $0 == "reinstalled" }.count, 1, "the reinstall's entry: \(kinds(in: rig))")
        XCTAssertEqual(wrongPINEntries(in: rig).compactMap(\.stateChange), ["wrongPIN.resume"], "and the wrong PIN's")
        rig.engine.disarm()
    }

    /// Malinois closed and opened again between the two PINs (a new engine and store on the same folder, the app's
    /// settings and the Keychain as they were): the screen shows again and asks nothing again, and the reinstall's entry
    /// still comes at the verification. Red: no wrong-PIN entry.
    func testTheResumeScreensAnswerOutlivesARelaunch() async throws {
        try theReinstallKeptThePIN()
        defer { KeychainService.wipeStalePINData() }
        let first = makeAppRig()
        let before = try layOut(root(first))
        guard await openTheResumePad(on: before) else { return before.close() }
        await submit(Self.wrongPIN, on: before)
        let written = await settles(within: 3) { !self.wrongPINEntries(in: first).isEmpty }
        before.close()
        guard written else { return XCTFail("no wrong-PIN entry: \(kinds(in: first))") }
        first.store.drainIOForTesting()
        let second = makeAppRig()
        let read = await settles { !self.wrongPINEntries(in: second).isEmpty }
        XCTAssertTrue(read, "the entry, read back from the folder")
        let after = try layOut(root(second))
        defer { after.close() }
        guard await openTheResumePad(on: after) else { return }
        await submit(Self.pin, on: after)
        let resumed = await settles { after.recorder.shown.contains("Settings") }
        XCTAssertTrue(resumed, "Home, the recovery finished: \(after.recorder.shown)")
        after.close()
        await verify(second)
        XCTAssertEqual(kinds(in: second).filter { $0 == "reinstalled" }.count, 1, "the reinstall's entry: \(kinds(in: second))")
    }

    /// iOS has none of the settings ready as Malinois starts, the mark that a PIN was set up among them, so the resume screen shows. Once they are there it goes by
    /// itself, no PIN asked, and Home comes (ADR 0141). Red: it stayed.
    func testTheResumeScreenGoesOnceTheSettingsAreThere() async throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN(Self.pin))
        Item265SealedStore.begin()
        defer {
            Item265SealedStore.end()
            KeychainService.wipeStalePINData()
        }
        let settings = try Item265SealedStore.sealedSettings(hiding: ["com.malinois.setupCompleted"])   // KeychainService's setup flag
        XCTAssertEqual(KeychainService.pendingRecovery, .lostSetupFlag, "a control")
        let rig = makeAppRig(settings: settings)
        let screen = try layOut(root(rig))
        defer { screen.close() }
        guard await openTheResumePad(on: screen) else { return }
        Item265SealedStore.unseal(settings)
        let isHome = await settles { screen.recorder.shown.contains("Settings") }
        XCTAssertTrue(isHome, "Home: \(screen.recorder.shown)")
        XCTAssertNil(KeychainService.pendingRecovery)
    }

    /// Forgot PIN? after a wrong PIN: the reset's finish owes the reinstall's entry as the existing PIN's does. Red: no
    /// wrong-PIN entry. The whole way since 1.17: the device owner's yes, stood in for iOS's, the new PIN typed twice, and Home. Otherwise
    /// the screen goes back to asking, and the log never says that Malinois was reinstalled and its earlier events are gone (BACKLOG 290,
    /// the audit's 305).
    func testForgotPINAfterAWrongPINStillOwesTheReinstallRecord() async throws {
        try theReinstallKeptThePIN()
        PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = true
        PINScreenAuthentication.evaluateForTesting = { _, reply in reply(true) }
        defer {
            PINScreenAuthentication.evaluateForTesting = nil
            PINScreenAuthentication.canEvaluateDeviceOwnerForTesting = nil
            KeychainService.wipeStalePINData()
        }
        let rig = makeAppRig()
        let screen = try layOut(root(rig))
        defer { screen.close() }
        guard await openTheResumePad(on: screen) else { return }
        await submit(Self.wrongPIN, on: screen)
        let written = await settles(within: 3) { !self.wrongPINEntries(in: rig).isEmpty }
        XCTAssertTrue(written, "the wrong PIN's entry: \(kinds(in: rig))")
        await cancel(Self.resumePad, on: screen)
        rig.store.drainIOForTesting()   // the wrong PIN's entry on disk, as on a phone by then
        await press(PINContinuityView.forgotPIN, on: screen)
        let granted = await settles { screen.recorder.actions[PINContinuityView.cancelReset] != nil }
        XCTAssertTrue(granted, "the device owner is asked, and a new PIN can be chosen - a control")
        await enter("7394", on: screen)
        try await Task.sleep(for: .seconds(1))   // the move to "Confirm your PIN", and its animation
        await enter("7394", on: screen)
        let home = await settles { screen.recorder.shown.contains("Settings") }
        XCTAssertTrue(home, "Home, the recovery finished: \(screen.recorder.shown)")
        screen.close()
        await verify(rig)
        XCTAssertEqual(kinds(in: rig).filter { $0 == "reinstalled" }.count, 1, "the reinstall's entry: \(kinds(in: rig))")
    }

    /// With an earlier log on the phone, the wrong PIN's entry and no reinstall's entry: the earlier log is not gone.
    /// Red: no wrong-PIN entry.
    func testWithAnEarlierLogAWrongPINOnTheResumeScreenOwesNoReinstallRecord() async throws {
        try theReinstallKeptThePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        rig.store.add(earlierTrip())
        rig.store.drainIOForTesting()
        guard try await resumeAfterAWrongPIN(rig) else { return }
        await verify(rig)
        XCTAssertFalse(kinds(in: rig).contains("reinstalled"), "no reinstall's entry: \(kinds(in: rig))")
    }

    /// Guard: with an earlier log and no wrong PIN, no reinstall's entry either, the answer taken from the log's folder.
    /// Passes at red, where the finish asks the folder.
    func testWithAnEarlierLogTheResumeScreenOwesNoReinstallRecord() async throws {
        try theReinstallKeptThePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        rig.store.add(earlierTrip())
        rig.store.drainIOForTesting()
        let screen = try layOut(root(rig))
        defer { screen.close() }
        guard await openTheResumePad(on: screen) else { return }
        await submit(Self.pin, on: screen)
        let resumed = await settles { screen.recorder.shown.contains("Settings") }
        XCTAssertTrue(resumed, "Home, the recovery finished: \(screen.recorder.shown)")
        screen.close()
        await verify(rig)
        XCTAssertFalse(kinds(in: rig).contains("reinstalled"), "no reinstall's entry: \(kinds(in: rig))")
    }

    // MARK: - Part 3, Home's count

    /// Home counts a wrong PIN's entry until the log next opens: one from the Settings gate; one from the log's own gate
    /// still new after that gate was cancelled; and the log's opening marks everything seen, an entry typed at its own
    /// gate just before included. Red: nothing was written, and status entries were never counted.
    func testHomeCountsWrongPINEntriesUntilTheLogOpens() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        let screen = try layOut(home(rig))
        defer { screen.close() }
        let plain = await settles { screen.recorder.shown.contains("Event Log") }
        XCTAssertTrue(plain, "nothing new to begin with: \(screen.recorder.shown)")
        await typeAWrongPIN(at: HomeView.settingsAction, pad: Self.settingsPad, on: screen)
        let one = await settles(within: 3) { screen.recorder.shown.contains("Event Log (1 new)") }
        guard one else { return XCTFail("the Settings gate's entry, counted: \(screen.recorder.shown)") }
        await typeAWrongPIN(at: HomeView.eventLogAction, pad: Self.logPad, on: screen)
        let two = await settles(within: 3) { screen.recorder.shown.contains("Event Log (2 new)") }
        XCTAssertTrue(two, "the log gate's, still new after a cancelled gate: \(screen.recorder.shown)")
        await press(HomeView.eventLogAction, on: screen)
        guard await padUp(Self.logPad, on: screen) else { return }
        await submit(Self.wrongPIN, on: screen)
        await submit(Self.pin, on: screen)
        let open = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        guard open else { return XCTFail("the log did not open: \(screen.recorder.actions.keys.sorted())") }
        XCTAssertEqual(wrongPINEntries(in: rig).count, 3, "three entries: \(kinds(in: rig))")
        XCTAssertEqual(rig.store.newRecordCount, 0, "seen as the log opens, the one at its own gate included")
        await press(HomeView.eventLogBack, on: screen)
        let none = await settles { screen.recorder.shown.contains("Event Log") }
        XCTAssertTrue(none, "nothing new on Home: \(screen.recorder.shown)")
    }

    /// An entry written during a visit to the log, as a set-aside log's Delete pad writes one (its screen is reached from
    /// the log; the engine call that pad makes stands in for it here): new while the visit lasts, and new on Home after a Back that no
    /// finger pressed, as by VoiceOver, since nobody touched the list (ADR 0149). The next opening reads it. Red: the close did.
    func testAnEntryWrittenDuringAVisitToTheLogStaysNewUntilTheListIsTouched() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        let screen = try layOut(home(rig))
        defer { screen.close() }
        await press(HomeView.eventLogAction, on: screen)
        guard await padUp(Self.logPad, on: screen) else { return }
        await submit(Self.pin, on: screen)
        let open = await settles { screen.recorder.actions[HomeView.eventLogBack] != nil }
        guard open else { return XCTFail("the log did not open: \(screen.recorder.actions.keys.sorted())") }
        rig.engine.noteWrongPIN(on: .deleteSetAside)
        XCTAssertEqual(rig.store.newRecordCount, 1, "new while the visit lasts: \(kinds(in: rig))")
        await press(HomeView.eventLogBack, on: screen)
        let counted = await settles { screen.recorder.shown.contains("Event Log (1 new)") }
        XCTAssertTrue(counted, "Home counts it: \(screen.recorder.shown)")
        XCTAssertEqual(rig.store.newRecordCount, 1)
        rig.store.markAllSeen(opening: true)
        XCTAssertEqual(rig.store.newRecordCount, 0, "read at the next opening")
    }

    /// One pulled from the owner's other device counts on Home, with that device's name on its row; one a restore brings
    /// in, dated before this install, is history and does not. Red: status entries were never counted.
    func testHomeCountsAnotherDevicesEntryButNotOneARestoreBringsIn() async throws {
        let rig = makeAppRig()
        rig.engine.cloudFetchForTesting = { _ in ([], false) }   // the start's own read ends early, so the restore is still owed
        let screen = try layOut(home(rig))
        defer { screen.close() }
        let loaded = await settles { rig.store.seenIDs != nil && screen.recorder.shown.contains("Event Log") }
        XCTAssertTrue(loaded, "the log read, nothing new: \(screen.recorder.shown)")
        XCTAssertNotNil(rig.store.restoreOwedSince, "a control: a restore is owed")
        rig.store.mergeFromCloud([mirrored("wrongPIN.settings", at: Date().addingTimeInterval(-86_400))])
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(screen.recorder.shown.contains("Event Log"), "history, not news: \(screen.recorder.shown)")
        rig.store.mergeFromCloud([mirrored("wrongPIN.arm", at: Date().addingTimeInterval(1))])
        let counted = await settles(within: 3) { screen.recorder.shown.contains("Event Log (1 new)") }
        XCTAssertTrue(counted, "the other device's, counted: \(screen.recorder.shown)")
    }

    // MARK: - An automatic re-arm that waits for the PIN

    /// A start that owes an automatic re-arm, opened from the lock screen a moment before iOS lets the PIN be read. The PIN is there, and no
    /// recovery is due; the screen asks to unlock the phone, and the re-arm waits, untried. `body` goes on from there.
    private func openedBeforeThePINCanBeRead(_ body: @MainActor (AppRig, Screen) async throws -> Void) async throws {
        MonitoringEngine.recoveryPendingForTesting = nil   // the Keychain's own answer
        defer {
            KeychainService.readStatusForTesting = nil
            KeychainService.wipeStalePINData()
        }
        try usePIN()
        Item290Mark.put([.reArmOwed: NSNumber(value: true)])
        KeychainService.readStatusForTesting = errSecInteractionNotAllowed
        let rig = makeAppRig(grace: 60)
        let screen = try layOut(root(rig))
        defer { screen.close() }
        rig.engine.handleScenePhase(true)
        let asks = await settles { rig.engine.startStepHasRun && screen.recorder.actions[RootView.retry] != nil }
        XCTAssertTrue(asks, "the screen asks to unlock the phone - a control")
        assertTheReArmWaits(rig, "while the PIN can't be read")
        try await body(rig, screen)
        rig.engine.disarm()
    }

    private func assertTheReArmWaits(_ rig: AppRig, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rig.engine.state, .disarmed, "\(what): no countdown", file: file, line: line)
        XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "\(what): the re-arm stays owed", file: file, line: line)
        XCTAssertNil(Item290Mark.saved()[.lastReArm], "\(what): and was not tried", file: file, line: line)
    }

    private func assertTheReArmBegins(_ rig: AppRig, _ what: String, file: StaticString = #filePath, line: UInt = #line) async {
        let counting = await settles { rig.engine.state == .arming }
        XCTAssertTrue(counting, "\(what): the re-arm's countdown runs", file: file, line: line)
        XCTAssertTrue(rig.engine.armWasAutoRecovered, "\(what): the automatic one", file: file, line: line)
        XCTAssertNil(Item290Mark.saved()[.reArmOwed], "\(what): owed no more", file: file, line: line)
    }

    /// iOS lets the PIN be read, and says so.
    private func unlock() {
        KeychainService.readStatusForTesting = nil
        XCTAssertNil(KeychainService.pendingRecovery, "no recovery is due - a control")
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
    }

    /// iOS says that the PIN can be read: the re-arm begins. Red: Home came up with ARM on it, and nothing said that a re-arm still waited.
    func testAnOwedReArmBeginsOnceIOSLetsThePINBeRead() async throws {
        try await openedBeforeThePINCanBeRead { rig, _ in
            self.unlock()
            await self.assertTheReArmBegins(rig, "at iOS's notice")
        }
    }

    /// The same by the screen's own button, should iOS's notice have come before the screen could hear it. Red: Home, and no countdown.
    func testAnOwedReArmBeginsAtRetryOnceThePINCanBeRead() async throws {
        try await openedBeforeThePINCanBeRead { rig, screen in
            screen.recorder.actions[RootView.retry]?()
            self.assertTheReArmWaits(rig, "Retry too early")
            KeychainService.readStatusForTesting = nil
            screen.recorder.actions[RootView.retry]?()
            await self.assertTheReArmBegins(rig, "at Retry")
        }
    }

    /// Home was up already, laid out while the PIN could be read and Malinois was in the background, as after a push; the phone was locked
    /// since. Opened from the lock screen a moment too early, Home has nothing to ask, and the re-arm begins at iOS's notice all the same.
    /// Red: it waited for the next time Malinois came on screen.
    func testAnOwedReArmBeginsAtTheUnlockThoughHomeWasUpAlready() async throws {
        MonitoringEngine.recoveryPendingForTesting = nil
        defer {
            MonitoringEngine.onScreenForTesting = nil
            KeychainService.readStatusForTesting = nil
            KeychainService.wipeStalePINData()
        }
        try usePIN()
        Item290Mark.put([.reArmOwed: NSNumber(value: true)])
        MonitoringEngine.onScreenForTesting = false
        let rig = makeAppRig(grace: 60)
        let screen = try layOut(root(rig))
        defer { screen.close() }
        let home = await settles { rig.engine.startStepHasRun && screen.recorder.shown.contains("Settings") }
        XCTAssertTrue(home, "Home - a control: \(screen.recorder.shown)")
        assertTheReArmWaits(rig, "in the background")
        KeychainService.readStatusForTesting = errSecInteractionNotAllowed
        MonitoringEngine.onScreenForTesting = nil
        rig.engine.handleScenePhase(true)
        assertTheReArmWaits(rig, "on screen, a moment too early")
        unlock()
        await assertTheReArmBegins(rig, "at iOS's notice")
        rig.engine.disarm()
    }

    /// The notice while Malinois is in the background: nothing begins there, where nobody could see the countdown or cancel it. It begins as
    /// Malinois comes on screen. A guard.
    func testNoReArmBeginsAtTheUnlockInTheBackground() async throws {
        defer { MonitoringEngine.onScreenForTesting = nil }
        try await openedBeforeThePINCanBeRead { rig, screen in
            MonitoringEngine.onScreenForTesting = false
            self.unlock()
            let home = await self.settles { screen.recorder.shown.contains("Settings") }
            XCTAssertTrue(home, "the screen has heard it - a control: \(screen.recorder.shown)")
            try await Task.sleep(for: .milliseconds(200))
            self.assertTheReArmWaits(rig, "in the background")
            MonitoringEngine.onScreenForTesting = nil
            rig.engine.handleScenePhase(true)
            await self.assertTheReArmBegins(rig, "on screen")
        }
    }

    // MARK: - The phone is unlocked between two of the questions

    /// Set up before, and its PIN is gone, as on an iPhone restored from another's backup: a recovery is due.
    private func thePINIsLost() {
        KeychainService.wipeStalePINData()
        UserDefaults.standard.set(true, forKey: "com.malinois.setupCompleted")   // KeychainService's setup flag
        XCTAssertEqual(KeychainService.pendingRecovery, .lostHash, "a recovery is due - a control")
    }

    /// The re-arm asks whether the PIN can be read and whether a recovery is due. The iPhone is unlocked just after the first answer. No countdown
    /// begins, since without a PIN nobody could end the armed session. Red: both answers were no, and it began.
    func testNoReArmBeginsWithoutAPINWhereThePhoneIsUnlockedBetweenTheTwoQuestions() async throws {
        MonitoringEngine.recoveryPendingForTesting = nil   // the Keychain's own answer
        defer {
            MonitoringEngine.onScreenForTesting = nil
            KeychainService.sealedReadsForTesting.withLock { $0 = 0 }
            KeychainService.wipeStalePINData()
        }
        try usePIN()   // the Keychain is there
        thePINIsLost()
        Item290Mark.put([.reArmOwed: NSNumber(value: true)])
        MonitoringEngine.onScreenForTesting = false
        let rig = makeAppRig(grace: 60)
        let ready = await settles { rig.engine.startStepHasRun }
        XCTAssertTrue(ready, "the start's own step has run - a control")
        KeychainService.sealedReadsForTesting.withLock { $0 = 1 }
        rig.engine.tryTheOwedReArm(onScreen: true)
        XCTAssertEqual(KeychainService.sealedReadsForTesting.withLock { $0 }, 0, "the lock answered once - a control")
        assertTheReArmWaits(rig, "without a PIN")
        rig.engine.disarm()
    }

    /// The same at a start, whose screen asks three questions: the iPhone is unlocked after two of them. It asks to unlock the phone, and Retry leads
    /// to the recovery. Red: Home came up, on an iPhone without a PIN.
    func testAStartUnlockedBetweenItsQuestionsAsksOnceMore() async throws {
        defer {
            KeychainService.sealedReadsForTesting.withLock { $0 = 0 }
            KeychainService.wipeStalePINData()
        }
        try usePIN()   // the Keychain is there
        thePINIsLost()
        let rig = makeAppRig()
        KeychainService.sealedReadsForTesting.withLock { $0 = 2 }
        let screen = try layOut(root(rig))
        defer { screen.close() }
        let asks = await settles { screen.recorder.actions[RootView.retry] != nil }
        XCTAssertEqual(KeychainService.sealedReadsForTesting.withLock { $0 }, 0, "the lock answered twice - a control")
        XCTAssertTrue(asks, "the screen asks to unlock the phone: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains("Settings"), "and Home is not up")
        screen.recorder.actions[RootView.retry]?()
        let gone = await settles { screen.recorder.actions[RootView.retry] == nil }
        XCTAssertTrue(gone, "Retry has its answer")
        XCTAssertFalse(screen.recorder.shown.contains("Settings"), "the recovery, not Home: \(screen.recorder.shown)")
    }

    // MARK: - Part 3, the words and the decoder

    /// The cloud decoder takes each of the eight kinds, so the owner's other devices on 1.15 show them, and drops
    /// `wrongPIN.` with any other ending, as it drops every kind it does not know. Red: it dropped all of them.
    func testTheCloudDecoderTakesTheEightKindsAndNoOtherWrongPINKind() {
        for (kind, _) in Self.wrongPINWords {
            let record = CloudExfiltrator.makeStateRecord(statusEntry(kind), kind: kind, deviceName: "iPhone Air")
            XCTAssertEqual(CloudExfiltrator.stateEvent(from: record)?.stateChange, kind, "\(kind) is read")
        }
        for kind in ["wrongPIN.", "wrongPIN", "wrongPIN.disarm", "wrongPIN.Log", "wrongPIN.log.again", "wrongPIN.log "] {
            let record = CloudExfiltrator.makeStateRecord(statusEntry(kind), kind: kind, deviceName: "iPhone Air")
            XCTAssertNil(CloudExfiltrator.stateEvent(from: record), "\"\(kind)\" is dropped")
        }
    }

    /// Each kind reads as the sentence the owner approved (2026-12-02), with an icon of its own that iOS has. Red: each
    /// read as a status entry this version does not recognize.
    func testEachWrongPINKindReadsAsItsOwnSentence() {
        for (kind, sentence) in Self.wrongPINWords {
            XCTAssertEqual(statusEntry(kind).sensorSummary, sentence)
            let icon = EventRow.placeholderIcon(for: kind)
            XCTAssertNotEqual(icon, EventRow.placeholderIcon(for: nil), "\(kind): an icon of its own")
            XCTAssertNotNil(UIImage(systemName: icon), "\(kind): \"\(icon)\" is an SF Symbol this iOS has")
        }
    }

    /// Guard: no alert anywhere, as for every status entry: iCloud sends no disarm alert for one, and the watch relay
    /// sends nothing. Passes at red.
    func testAWrongPINEntryRaisesNoAlertAnywhere() {
        for (kind, _) in Self.wrongPINWords {
            XCTAssertFalse(CloudExfiltrator.disarmSignalWanted(kind: kind), "\(kind): no disarm alert through iCloud")
            XCTAssertTrue(WatchAlertRelay.alerts(for: [statusEntry(kind)], alertsOn: true).isEmpty,
                          "\(kind): nothing relayed to the watch")
        }
    }

    // MARK: - Part 3, the armed screen (item 253's T9)

    /// On the armed screen, a wrong PIN typed on the disarm pad makes the "Wrong PIN entered" record, with its count of
    /// wrong PINs, and no status entry; the pad is PIN only (T4). Tested before through the engine's call only. Passes at
    /// red, which changes nothing here.
    func testAWrongPINOnTheArmedScreenIsItsOwnRecordAndNoStatusEntry() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig(timing: Self.padTiming)
        rig.settings.captureMode = .photo
        rig.settings.cameraPosition = .front
        await arm(rig)
        let screen = try layOut(ArmedView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(CameraController()))
        defer {
            screen.close()
            rig.engine.disarm()
        }
        rig.engine.beginDisarmEntry()
        guard await padUp("Enter PIN to disarm", on: screen) else { return }
        assertFaceID(false, on: screen, "the disarm pad")
        await submit(Self.wrongPIN, on: screen)
        let recorded = await settles { rig.store.events.contains { $0.wrongPINCount == 1 } }
        XCTAssertTrue(recorded, "the attempt's own record, with its count: \(kinds(in: rig))")
        XCTAssertTrue(wrongPINEntries(in: rig).isEmpty, "and no status entry: \(kinds(in: rig))")
    }

    // MARK: - The armed screen's and the countdown's own controls (BACKLOG 290, the audit of the tests, 2026-12-22)

    /// Cancel on the armed screen's PIN pad closes the pad and nothing else: Malinois stays armed, with no disarm in the log. The
    /// right PIN typed on it disarms. Otherwise anyone who holds the black screen for five seconds and taps Cancel turns Malinois
    /// off without the PIN (BACKLOG 290, the audit's 151).
    func testCancelOnTheArmedScreensPadLeavesItArmedAndTheRightPINDisarms() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let (rig, screen) = try await armedScreen()
        defer {
            screen.close()
            rig.engine.disarm()
        }
        rig.engine.beginDisarmEntry()
        guard await padUp(Self.disarmPad, on: screen) else { return }
        await cancel(Self.disarmPad, on: screen)
        XCTAssertFalse(rig.engine.disarmEntryActive, "back to the black screen - a control")
        XCTAssertEqual(rig.engine.state, .armed, "Cancel leaves it armed")
        XCTAssertFalse(kinds(in: rig).contains("disarmed"), "and the log has no disarm: \(kinds(in: rig))")
        guard rig.engine.state == .armed else { return }
        rig.engine.beginDisarmEntry()
        guard await padUp(Self.disarmPad, on: screen) else { return }
        await submit(Self.pin, on: screen)
        let disarmed = await settles { rig.engine.state == .disarmed }
        XCTAssertTrue(disarmed, "the right PIN disarms - a control")
        XCTAssertEqual(kinds(in: rig).filter { $0 == "disarmed" }.count, 1, "and is in the log - a control")
    }

    /// The PIN is changed from four digits to six, and the phone armed. The pad waits for all six: at the fourth and the fifth nothing is entered, or the owner would have
    /// a wrong PIN on record at each disarm. The sixth disarms, with no ✓. A guard (BACKLOG 289, what no test held).
    func testAfterAChangeToSixDigitsTheArmedPadWaitsForTheSixth() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let (rig, screen) = try await armedScreen()
        defer {
            screen.close()
            rig.engine.disarm()
        }
        XCTAssertTrue(rig.engine.changePIN(to: "739415"), "changed - a control")
        rig.engine.beginDisarmEntry()
        guard await padUp(Self.disarmPad, on: screen) else { return }
        await enter("7394", on: screen)
        for digit in ["1", nil] {
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(rig.engine.state, .armed)
            XCTAssertTrue(screen.recorder.shown.contains(Self.disarmPad), "the pad stands")
            XCTAssertNil(screen.recorder.actions["PIN key ✓"])
            XCTAssertFalse(rig.store.events.contains { $0.wrongPINCount != nil }, "no wrong PIN")
            if let digit { await press("PIN key " + digit, on: screen) }
        }
        await press("PIN key 5", on: screen)
        let disarmed = await settles { rig.engine.state == .disarmed }
        XCTAssertTrue(disarmed, "the sixth disarms")
        XCTAssertEqual(kinds(in: rig).filter { $0 == "disarmed" }.count, 1)
        XCTAssertFalse(rig.store.events.contains { $0.wrongPINCount != nil }, "and no wrong PIN")
    }

    /// A finger on the black armed screen is a Touch trip, with its photo. Lifted again it was a tap, and a disarm with the right PIN
    /// later on leaves its entry as it is; where the same press opened the PIN pad, the entry is marked as the owner's. Otherwise a
    /// stranger's touch leaves no entry, or one that stands faded in the log as the owner's own (BACKLOG 290, the audit's 153, 154).
    func testATapOnTheArmedScreenIsATouchTripAndNotTheOwnersUnlessItOpensThePad() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        for lifted in [true, false] {
            let what = lifted ? "a tap" : "the press that opens the pad"
            let (rig, screen) = try await armedScreen()
            defer {
                screen.close()
                rig.engine.disarm()
            }
            let before = Set(rig.store.events.map(\.id))   // the first round's entries: one log for the test
            func touches() -> [Event] { rig.store.events.filter { $0.triggeredSensors == [.touch] && !before.contains($0.id) } }
            await press(ArmedView.touchPress + ": down", on: screen)
            let caught = await settles { rig.engine.state == .armed && touches().contains { $0.mediaFilename != nil } }
            XCTAssertTrue(caught, "\(what): a Touch trip with its photo: \(touches().count)")
            guard let trip = touches().first else { continue }
            if lifted {
                await press(ArmedView.touchPress + ": up", on: screen)
                _ = await settles(within: 3) { !rig.engine.disarmEntry.inFlow }   // the screen has heard it before the pad opens
            }
            rig.engine.beginDisarmEntry()
            guard await padUp(Self.disarmPad, on: screen) else { continue }
            await submit(Self.pin, on: screen)
            let disarmed = await settles { rig.engine.state == .disarmed }
            XCTAssertTrue(disarmed, "\(what): the right PIN disarms - a control")
            let marked = rig.store.events.first { $0.id == trip.id }?.ownerAttributed == true
            XCTAssertEqual(marked, !lifted, "\(what): marked as the owner's")
        }
    }

    /// Cancel on the countdown of an automatic re-arm asks for the PIN, and the countdown runs on, under the pad and once the pad is
    /// cancelled. Otherwise whoever restarted the phone stops it from protecting itself with one tap (BACKLOG 290, the audit's 157).
    func testCancelOnAReArmsCountdownAsksForThePIN() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = launchOwingAReArm(grace: 60)
        let counting = await settles { rig.engine.state == .arming && rig.engine.armWasAutoRecovered }
        XCTAssertTrue(counting, "the owed re-arm counts down - a control")
        let screen = try layOut(arming(rig))
        defer {
            screen.close()
            rig.engine.disarm()
        }
        await press(ArmingView.cancelOnTheCountdown, on: screen)
        XCTAssertEqual(rig.engine.state, .arming, "Cancel alone stops nothing")
        guard await padUp(Self.stopReArmPad, on: screen) else { return }
        await cancel(Self.stopReArmPad, on: screen)
        XCTAssertEqual(rig.engine.state, .arming, "nor does the pad's Cancel")
    }

    /// Cancel on the owner's own countdown needs no PIN, and the log says that the arming was cancelled; on the first arming screen
    /// nothing was counting down yet, and it says nothing. Otherwise someone cancels the countdown the owner walked away from, and
    /// neither the log nor the owner's other devices say so (BACKLOG 290, the audit's 158).
    func testCancelOnTheOwnersCountdownIsOnTheRecord() async throws {
        let rig = makeAppRig(grace: 60)
        rig.engine.beginArming()
        let screen = try layOut(arming(rig))
        defer {
            screen.close()
            rig.engine.disarm()
        }
        await press(ArmingView.cancelOnTheFirstScreen, on: screen)
        let back = await settles { rig.engine.state == .disarmed }
        XCTAssertTrue(back, "the first arming screen's Cancel leads back - a control")
        XCTAssertFalse(kinds(in: rig).contains("armingCancelled"), "nothing was counting down - a control: \(kinds(in: rig))")
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(rig.engine.state, .arming, "counting down - a control")
        await press(ArmingView.cancelOnTheCountdown, on: screen)
        let stopped = await settles { rig.engine.state == .disarmed }
        XCTAssertTrue(stopped, "the countdown is stopped, with no PIN - a control")
        XCTAssertEqual(kinds(in: rig).filter { $0 == "armingCancelled" }.count, 1, "and the log says so: \(kinds(in: rig))")
    }

    // MARK: - The end look's finding 1: the keys stay put during a retry (and finding 8's gaps)

    /// After a wrong PIN, the retry's first digit takes "Incorrect PIN" off and the keys stay where they are: the line's
    /// row stays, blank, until the next entry is checked. A pad that has had no wrong entry has no row for the line, as
    /// before. Red: the row went with the line, and the keys moved up under the retry's second digit.
    func testTheKeysStayPutWhenTheRetrysFirstDigitTakesIncorrectPINOff() async throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN(Self.pin))
        defer { KeychainService.wipeStalePINData() }
        let screen = try layOut(entryPad())
        defer { screen.close() }
        let up = await settles { screen.recorder.frames["PIN key 1"] != nil }
        XCTAssertTrue(up, "the pad's keys laid out: \(screen.recorder.frames.keys.sorted())")
        let fresh = try keysTop(on: screen)
        await submit(Self.wrongPIN, on: screen)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(screen.recorder.shown.contains(PINEntryView.incorrectPINLine), "after a wrong PIN: \(screen.recorder.shown)")
        let afterTheWrongPIN = try keysTop(on: screen)
        XCTAssertGreaterThan(afterTheWrongPIN, fresh + 5, "a pad with no wrong entry has no row for the line")
        await press("PIN key 2", on: screen)
        let gone = await settles { !screen.recorder.shown.contains(PINEntryView.incorrectPINLine) }
        XCTAssertTrue(gone, "the retry's first digit takes the line off: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(try keysTop(on: screen), afterTheWrongPIN, accuracy: 0.5, "the keys stay where they were")
    }

    /// Setup, after a confirmation that does not match: the first digit takes the red line off and the keys stay where
    /// they are, the line's row staying, blank, until the new first entry moves on; the confirmation then looks as it
    /// did the first time. Red: the row went with the line, and the keys moved up under the second digit.
    func testSetupsKeysStayPutWhenTheFirstDigitTakesTheRedLineOff() async throws {
        let screen = try layOut(PINSetupView(savePIN: { _ in true }, onDone: {}))
        defer { screen.close() }
        await enter("7394", on: screen)
        try await Task.sleep(for: .seconds(1))   // the move to "Confirm your PIN", and its animation
        let confirming = try keysTop(on: screen)
        await enter("7395", on: screen)
        try await Task.sleep(for: .seconds(1))   // back to the first entry, and its animation
        XCTAssertTrue(screen.recorder.shown.contains(PINSetupView.mismatchLine), "after the mismatch: \(screen.recorder.shown)")
        let afterTheMismatch = try keysTop(on: screen)
        await press("PIN key 7", on: screen)
        let gone = await settles { !screen.recorder.shown.contains(PINSetupView.mismatchLine) }
        XCTAssertTrue(gone, "the first digit takes the line off: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(try keysTop(on: screen), afterTheMismatch, accuracy: 0.5, "the keys stay where they were")
        await enter("394", on: screen)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(try keysTop(on: screen), confirming, accuracy: 0.5,
                       "the confirmation as the first time: the line's row went with the move")
    }

    /// Finding 8: "Incorrect PIN" through a lockout's end. The lockout's line takes its place while the lockout lasts,
    /// the line comes back when it ends, as the entry it answers was wrong, and the next digit takes it off, the keys
    /// where they were throughout. A lockout of a few seconds written in the Keychain stands in for the thirty seconds
    /// five wrong PINs earn. Red: the keys moved at that digit.
    func testIncorrectPINThroughALockoutsEnd() async throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN(Self.pin))
        defer { KeychainService.wipeStalePINData() }
        let screen = try layOut(entryPad())
        defer { screen.close() }
        await submit(Self.wrongPIN, on: screen)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(screen.recorder.shown.contains(PINEntryView.incorrectPINLine), "after a wrong PIN: \(screen.recorder.shown)")
        let keys = try keysTop(on: screen)
        let uptime = ProcessInfo.processInfo.systemUptime
        KeychainService.writeLockoutValueForTesting("\(uptime + 2.5)|\(uptime)")
        let locked = await settles { screen.recorder.shown.contains { $0.hasPrefix("Too many attempts.") } }
        XCTAssertTrue(locked, "the lockout's line: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(PINEntryView.incorrectPINLine), "in the red line's place")
        XCTAssertEqual(try keysTop(on: screen), keys, accuracy: 0.5, "the keys stay put as the lockout begins")
        let back = await settles { screen.recorder.shown.contains(PINEntryView.incorrectPINLine) }
        XCTAssertTrue(back, "the red line back when the lockout ends: \(screen.recorder.shown)")
        XCTAssertEqual(try keysTop(on: screen), keys, accuracy: 0.5, "and as it ends")
        await press("PIN key 2", on: screen)
        let gone = await settles { !screen.recorder.shown.contains(PINEntryView.incorrectPINLine) }
        XCTAssertTrue(gone, "the next digit takes it off: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(try keysTop(on: screen), keys, accuracy: 0.5, "and at the next digit")
    }

    /// Finding 8: a pad closed after a wrong PIN and opened again is a new pad: no red line, and its keys where a fresh
    /// pad has them. Home's Settings gate, by its button. Passes at red: it pins what a new pad shows.
    func testAReopenedPadShowsNoRedLineWithItsKeysWhereAFreshPadHasThem() async throws {
        try usePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        let screen = try layOut(home(rig))
        defer { screen.close() }
        await press(HomeView.settingsAction, on: screen)
        guard await padUp(Self.settingsPad, on: screen) else { return }
        try await Task.sleep(for: .seconds(1))   // the sheet in its place
        let fresh = try keysTop(on: screen)
        await submit(Self.wrongPIN, on: screen)
        let wrong = await settles { screen.recorder.shown.contains(PINEntryView.incorrectPINLine) }
        XCTAssertTrue(wrong, "after a wrong PIN: \(screen.recorder.shown)")
        await cancel(Self.settingsPad, on: screen)
        await press(HomeView.settingsAction, on: screen)
        guard await padUp(Self.settingsPad, on: screen) else { return }
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(screen.recorder.shown.contains(PINEntryView.incorrectPINLine), "no red line on a new pad")
        XCTAssertEqual(try keysTop(on: screen), fresh, accuracy: 0.5, "and no row for one: the keys of a fresh pad")
    }

    // MARK: - The end look's finding 2: what the log dropped stays seen

    /// A wrong PIN the owner has seen, dropped from the log when this phone's 100 status entries are full, is not new
    /// again when a pull brings back its copy under its own ID, the log opened and closed meanwhile, before a relaunch
    /// and after it; another device's new wrong PIN in the same pull is new. Red: each opening and closing left the
    /// mark with the log's records alone, and the copy counted as new.
    func testASeenWrongPINIsNotNewAgainWhenAPullBringsItsCopyBack() {
        let store = EventStore()
        store.completeRestore()   // a phone whose restore finished long ago
        let start = Date().addingTimeInterval(-86_400)
        let guess = store.add(ownEntry(WrongPINPad.settings.kind, at: start))
        for minute in 1..<EventStore.maxAuditEvents {
            store.add(ownEntry("disarmed", at: start.addingTimeInterval(Double(minute) * 60)))
        }
        store.markAllSeen()   // the owner opens the log, the wrong PIN in it
        XCTAssertEqual(store.newRecordCount, 0, "seen")
        store.add(ownEntry("disarmed", at: Date()))   // the pool's 101st: the oldest, the wrong PIN, goes
        XCTAssertFalse(store.events.contains { $0.id == guess.id }, "the wrong PIN has left the log")
        store.markAllSeen()   // the log opened and closed meanwhile
        store.markAllSeen()
        let relaunched = EventStore()
        relaunched.markAllSeen()   // and again after a relaunch
        relaunched.markAllSeen()
        relaunched.mergeFromCloud([copyFromICloud(of: guess), mirrored(WrongPINPad.arm.kind, at: Date())])
        XCTAssertTrue(relaunched.events.contains { $0.id == guess.id }, "its copy back under its own ID")
        XCTAssertEqual(relaunched.newRecordCount, 1, "the other device's wrong PIN alone is new")
    }

    /// While a restore is owed (a new install whose restore has not yet reached iCloud's end), the history a pull
    /// brings leaves what the log dropped seen, as the log's opening does. Red: the restore's mark kept the log's
    /// records alone.
    func testARestoresHistoryLeavesWhatTheLogDroppedSeen() {
        let store = EventStore()   // a new install: its log read empty, so a restore is owed
        guard let since = store.restoreOwedSince else { return XCTFail("a new install owes a restore") }
        let guess = store.add(ownEntry(WrongPINPad.settings.kind, at: since.addingTimeInterval(1)))   // made here: news
        for step in 1..<EventStore.maxAuditEvents {
            store.add(ownEntry("disarmed", at: since.addingTimeInterval(1 + Double(step) / 100)))
        }
        store.markAllSeen()
        store.add(ownEntry("disarmed", at: since.addingTimeInterval(3)))
        XCTAssertFalse(store.events.contains { $0.id == guess.id }, "the wrong PIN has left the log")
        store.mergeFromCloud([mirrored(WrongPINPad.log.kind, at: since.addingTimeInterval(-3_600))])   // history
        store.mergeFromCloud([copyFromICloud(of: guess), mirrored(WrongPINPad.arm.kind, at: Date())])
        XCTAssertTrue(store.events.contains { $0.id == guess.id }, "its copy back under its own ID")
        XCTAssertEqual(store.newRecordCount, 1, "the other device's wrong PIN alone is new")
    }

    /// The mark the store writes: the log's seen records, then those seen before that the log no longer holds, the most
    /// recently dropped first, each once, up to the limit; the limit is as many records as one pull from iCloud can
    /// bring back, four queries of up to `EventStore.maxEvents` each. Red: the mark listed the log's records alone.
    func testTheSeenMarkListsWhatTheLogDroppedUpToWhatAPullCanBringBack() {
        let (a, b, c, d, e, f) = (UUID(), UUID(), UUID(), UUID(), UUID(), UUID())
        let before = [a, b, c, d, e]   // the log then (a, b, c), then d and e, dropped earlier, d the more recently
        XCTAssertEqual(EventStore.seenMark(seen: [f, a], log: [f, a], previous: before, droppedLimit: 10),
                       [f, a, b, c, d, e], "b and c dropped since: every record seen, the most recently dropped first")
        XCTAssertEqual(EventStore.seenMark(seen: [f, a], log: [f, a], previous: before, droppedLimit: 3),
                       [f, a, b, c, d], "the longest gone past the limit")
        XCTAssertEqual(EventStore.seenMark(seen: [e, f, a], log: [e, f, a], previous: before, droppedLimit: 10),
                       [e, f, a, b, c, d], "e back from a pull: listed with the log, once")
        XCTAssertGreaterThanOrEqual(EventStore.seenDroppedLimit, 4 * EventStore.maxEvents,
                                    "as many as one pull can bring back: four queries of up to \(EventStore.maxEvents)")
    }

    // MARK: - BACKLOG 265's group 4: the first run's step against a countdown (ADR 0113)

    /// After a reinstall that kept the PIN, with an automatic re-arm owed (the PIN's resume screen holds it), on Pro with
    /// iCloud backup on and no grant: the resume's end starts the re-arm's countdown, and the step offering Verify iCloud
    /// access does not cover it (gpt6.2-astra-5). Red: the step covers the countdown.
    func testTheStepDoesNotCoverTheReArmsCountdownAfterARecovery() async throws {
        MonitoringEngine.recoveryPendingForTesting = nil   // the Keychain's own answer: the recovery holds the re-arm
        try theReinstallKeptThePIN()
        defer { KeychainService.wipeStalePINData() }
        UserDefaults.standard.set(true, forKey: MonitoringEngine.pendingReArmKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: "com.malinois.recovery.lastAt")   // no loop
        let rig = makeAppRig(grace: 60)
        rig.settings.cloudBackup = true
        let screen = try layOut(root(rig))
        defer { screen.close() }
        guard await openTheResumePad(on: screen) else { return }
        await submit(Self.pin, on: screen)
        let counting = await settles { rig.engine.state == .arming }
        XCTAssertTrue(counting, "the owed re-arm's countdown runs: \(rig.engine.state)")
        _ = await settles(within: 1) { screen.recorder.shown.contains(FirstRunVerification.title) }
        XCTAssertFalse(screen.recorder.shown.contains(FirstRunVerification.title), "the step does not cover the countdown")
        rig.engine.cancelArming()
    }

    /// Control: the same resume with no re-arm owed ends on the step, the engine disarmed (the step's place in RootView,
    /// which gpt6.2-astra-16 found testable after all).
    func testTheStepFollowsAResumeWithNoCountdown() async throws {
        MonitoringEngine.recoveryPendingForTesting = nil
        try theReinstallKeptThePIN()
        defer { KeychainService.wipeStalePINData() }
        let rig = makeAppRig()
        rig.settings.cloudBackup = true
        let screen = try layOut(root(rig))
        defer { screen.close() }
        guard await openTheResumePad(on: screen) else { return }
        await submit(Self.pin, on: screen)
        let offered = await settles { screen.recorder.shown.contains(FirstRunVerification.title) }
        XCTAssertTrue(offered, "the step after the resume: \(screen.recorder.shown)")
        XCTAssertEqual(rig.engine.state, .disarmed)
    }

    /// Malinois is launched while the iPhone is still locked, after a reinstall that kept the PIN: once the phone is unlocked it asks for
    /// that PIN. Otherwise it opens Home without it; and where the PIN is lost it opens an ordinary first setup, in which anyone chooses a
    /// new PIN and reads the events. A link that an edited backup left in the signature file's place stays while the PIN is owed, so that
    /// the next launch asks again, and goes once nothing is owed, at an ordinary launch too: otherwise this iPhone never signs an event
    /// again, and nothing says so (BACKLOG 290, the audit's 352, 394 and 395).
    func testAKeptPINIsAskedForAtTheUnlockAndALinkGoesOnlyOnceNoRecoveryIsOwed() async throws {
        defer {
            KeychainService.readStatusForTesting = nil
            KeychainService.wipeStalePINData()
            EvidenceSignatureFile.resetLaunchQuestionForTesting()
        }
        try usePIN()
        let ordinary = try linkInTheSignatureFilesPlace()
        XCTAssertFalse(ordinary.freeItsPlaceIfAnswered(), "a launch that has not looked yet - a control")
        let usual = try layOut(root(makeAppRig()))
        let home = await settles { usual.recorder.shown.contains("Settings") }
        XCTAssertTrue(home, "an ordinary launch, on Home - a control: \(usual.recorder.shown)")
        XCTAssertTrue(ordinary.freeItsPlaceIfAnswered(), "nothing is owed: the link goes")
        usual.close()

        try theReinstallKeptThePIN()
        let rig = makeAppRig()
        let owed = try linkInTheSignatureFilesPlace()
        KeychainService.readStatusForTesting = errSecInteractionNotAllowed   // the iPhone locked
        let screen = try layOut(root(rig))
        defer { screen.close() }
        try await Task.sleep(for: .milliseconds(200))   // laid out, so that it hears iOS's notice
        KeychainService.readStatusForTesting = nil
        var asked = false
        for _ in 1...5 where !asked {   // the notice once more, should the screen not have been listening yet
            NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
            asked = await settles(within: 1) { screen.recorder.shown.contains("Your Malinois PIN was kept") }
        }
        XCTAssertTrue(asked, "unlocked, it asks for the PIN: \(screen.recorder.shown)")
        XCTAssertFalse(owed.freeItsPlaceIfAnswered(), "the PIN is owed: the link stays")
        guard asked, await openTheResumePad(on: screen) else { return }
        await submit(Self.pin, on: screen)
        let resumed = await settles { screen.recorder.shown.contains("Settings") }
        XCTAssertTrue(resumed, "Home, the recovery finished - a control: \(screen.recorder.shown)")
        XCTAssertTrue(owed.freeItsPlaceIfAnswered(), "nothing is owed now: the link goes")
    }

    // MARK: - Rigs and helpers

    /// The PINs setup saved.
    @MainActor
    private final class Saved { var pins: [String] = [] }

    /// A signature file with a link in its place, as an edited backup can leave one, and a launch that has not looked at it yet.
    private func linkInTheSignatureFilesPlace() throws -> EvidenceSignatureFile {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Item265PINLink-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = EvidenceSignatureFile(url: folder.appendingPathComponent(EvidenceSignatureFile.name))
        try FileManager.default.createSymbolicLink(at: file.url, withDestinationURL: folder.appendingPathComponent("elsewhere"))
        EvidenceSignatureFile.resetLaunchQuestionForTesting()
        return file
    }

    /// The entry pad as Home's log gate shows it; a wrong PIN does nothing more here than the pad itself does.
    private func entryPad() -> some View {
        PINEntryView(title: "Enter PIN to view log", onSuccess: {}, onCancel: {}, onFailure: {})
            .environmentObject(AppSettings(alarm: true))
    }

    /// The screen's capture, as iOS reports it, set by the test.
    private final class Capture: ObservableObject {
        @Published var captured = false
    }

    /// Hands its content the capture the test sets, as iOS hands a scene's.
    private struct CaptureHost<Content: View>: View {
        @ObservedObject var capture: Capture
        let content: Content
        var body: some View { content.environment(\.isSceneCaptured, capture.captured) }
    }

    private struct Rig {
        let engine: MonitoringEngine
        let settings: AppSettings
    }

    /// An engine that holds its countdown (a minute), with no Guided Access requirement, on the trial.
    private func makeRig() -> Rig {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(),
                                                          cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                          timing: EngineCharacterizationTests.fastTiming))
        return Rig(engine: engine, settings: settings)
    }

    // MARK: Part 3's rigs and helpers

    private static let wrongPIN = "1357"
    private static let logPad = "Enter PIN to view log"
    private static let settingsPad = "Enter PIN for Settings"
    private static let stopReArmPad = "Enter PIN to stop re-arming"
    private static let resumePad = "Enter your existing Malinois PIN"
    private static let disarmPad = "Enter PIN to disarm"

    /// The eight kinds, each with the Event Log's sentence the owner approved (2026-12-02).
    private static let wrongPINWords: KeyValuePairs<String, String> = [
        "wrongPIN.log": "Wrong PIN entered to view the Event Log",
        "wrongPIN.settings": "Wrong PIN entered to open Settings",
        "wrongPIN.test": "Wrong PIN entered to test sensors",
        "wrongPIN.arm": "Wrong PIN entered to arm",
        "wrongPIN.changePIN": "Wrong PIN entered to change the PIN",
        "wrongPIN.deleteSetAside": "Wrong PIN entered to delete a set-aside log",
        "wrongPIN.stopReArm": "Wrong PIN entered to stop re-arming",
        "wrongPIN.resume": "Wrong PIN entered to resume with the existing PIN",
    ]

    /// The characterization timing, with the disarm pad left open for longer than the typing takes (item 49's).
    private static let padTiming: EngineTiming = {
        var timing = EngineCharacterizationTests.fastTiming
        timing.disarmEntryTimeout = 5
        timing.disarmEntryCeiling = 10
        timing.disarmActivityGrace = 5
        return timing
    }()

    /// What the app hands its screens: the engine and what it was built with.
    private struct AppRig {
        let engine: MonitoringEngine
        let store: EventStore
        let settings: AppSettings
        let cloud: CloudExfiltrator
        let camera: FakeCamera
    }

    /// An install as the app builds one, whose Verify iCloud access succeeds for "account-A" (item 148's rig); a countdown of
    /// `grace` seconds and no Guided Access requirement; Home's pulls read nothing.
    private func makeAppRig(grace: Int = 0, timing: EngineTiming? = nil, settings stored: AppSettings? = nil) -> AppRig {
        let root = EventStore.rootOverrideForTesting ?? FileManager.default.temporaryDirectory
        let enrollment = CloudEnrollment(file: root.appendingPathComponent("enrollment-265/state.json"),
                                         authenticate: { _ in true })
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-A" }
        let settings = stored ?? AppSettings(alarm: true)
        if stored == nil {
            settings.gracePeriodSeconds = grace
            settings.requireGuidedAccess = false
            settings.responseMode = .alert
        }
        let store = EventStore()
        let camera = FakeCamera()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: cloud,
                                                          camera: camera,
                                                          timing: timing ?? EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        engine.cloudFetchForTesting = { _ in ([], true) }
        return AppRig(engine: engine, store: store, settings: settings, cloud: cloud,
                      camera: camera)
    }

    /// A launch owing an automatic re-arm, Malinois closed while armed ten minutes before, on the trial: the countdown
    /// starts in the start's own step.
    private func launchOwingAReArm(grace: Int, review: TimeInterval? = nil) -> AppRig {
        UserDefaults.standard.set(true, forKey: MonitoringEngine.pendingReArmKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: "com.malinois.recovery.lastAt")   // no loop
        var timing = EngineCharacterizationTests.fastTiming
        if let review { timing.calibrationReview = review }
        let rig = TestIsolation.holdingTheStart(makeAppRig(grace: grace, timing: timing))
        rig.engine.letTheStartsStepGoForTesting()
        return rig
    }

    /// Home as the app shows it, with what the app hands it.
    private func home(_ rig: AppRig) -> some View {
        HomeView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(rig.cloud)
            .environmentObject(rig.store)
    }

    /// The launch's own screen (RootView), with what the app hands it.
    private func root(_ rig: AppRig) -> some View {
        RootView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(rig.cloud)
            .environmentObject(rig.store)
    }

    /// The arming screens, with what the app hands them.
    private func arming(_ rig: AppRig) -> some View {
        ArmingView().environmentObject(rig.engine).environmentObject(rig.settings)
    }

    /// The armed screen of a phone that is armed. Its PIN pad stays up for as long as the app's own would, so that only a test closes
    /// it, and a press stays the owner's for as long as in the app.
    private func armedScreen() async throws -> (AppRig, Screen) {
        var timing = EngineCharacterizationTests.fastTiming
        timing.disarmEntryTimeout = EngineTiming.production.disarmEntryTimeout
        timing.disarmEntryCeiling = EngineTiming.production.disarmEntryCeiling
        timing.disarmCandidateWindow = EngineTiming.production.disarmCandidateWindow
        let rig = makeAppRig(timing: timing)
        rig.settings.captureMode = .photo
        rig.settings.cameraPosition = .front
        await arm(rig)
        return (rig, try layOut(ArmedView()
            .environmentObject(rig.engine).environmentObject(rig.settings).environmentObject(CameraController())))
    }

    /// The PIN, as after setup, with the ARM tap's check due (no correct entry on record, ADR 0054).
    private func usePIN() throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN(Self.pin))
        KeychainService.removeLastEntryForTesting()
    }

    /// A reinstall that kept the PIN: the PIN in the Keychain, and the setup flag gone with the app's settings, so the
    /// launch shows the resume screen.
    private func theReinstallKeptThePIN() throws {
        try KeychainTestEntitlement.needs(KeychainService.setPIN(Self.pin))
        UserDefaults.standard.removeObject(forKey: "com.malinois.setupCompleted")   // KeychainService's setup flag
        XCTAssertEqual(KeychainService.pendingRecovery, .lostSetupFlag, "the launch owes the resume screen")
    }

    /// Waits for the pad titled `title`, with its keys: whether it came up.
    @discardableResult
    private func padUp(_ title: String, on screen: Screen, file: StaticString = #filePath, line: UInt = #line) async -> Bool {
        let up = await settles { screen.recorder.shown.contains(title) && screen.recorder.actions["PIN key 1"] != nil }
        XCTAssertTrue(up, "the pad \"\(title)\": \(screen.recorder.shown)", file: file, line: line)
        return up
    }

    /// T4: the pad up on `screen` reports what its caller passed for Face ID or Touch ID.
    private func assertFaceID(_ allowed: Bool, on screen: Screen, _ pad: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(screen.recorder.shown.contains(PINEntryView.faceIDReport(allowed: allowed)),
                      "T4, \(pad): \(allowed ? "may offer Face ID" : "PIN only"): \(screen.recorder.shown)",
                      file: file, line: line)
        XCTAssertFalse(screen.recorder.shown.contains(PINEntryView.faceIDReport(allowed: !allowed)), "T4, \(pad)",
                       file: file, line: line)
    }

    /// Types `pin` on the pad up on `screen`, and checks it wrote one wrong-PIN entry, of `kind`: the entry.
    @discardableResult
    private func assertOneEntry(_ kind: String, in rig: AppRig, typing pin: String, on screen: Screen,
                                file: StaticString = #filePath, line: UInt = #line) async -> Event? {
        let before = Set(rig.store.events.map(\.id))
        await submit(pin, on: screen)
        _ = await settles(within: 3) { !self.wrongPINEntries(in: rig, since: before).isEmpty }
        let written = wrongPINEntries(in: rig, since: before)
        XCTAssertEqual(written.compactMap(\.stateChange), [kind], "one entry, of the pad's kind: \(kinds(in: rig))",
                       file: file, line: line)
        return written.first
    }

    /// Types the right PIN on the pad up on `screen`: the pad's own next step comes (`done`), and no wrong-PIN entry.
    private func assertNoWrongPINEntry(in rig: AppRig, typing pin: String, on screen: Screen,
                                       file: StaticString = #filePath, line: UInt = #line,
                                       until done: () -> Bool) async {
        let before = Set(rig.store.events.map(\.id))
        await submit(pin, on: screen)
        let moved = await settles(done)
        XCTAssertTrue(moved, "the right PIN's next step: \(screen.recorder.shown)", file: file, line: line)
        XCTAssertTrue(wrongPINEntries(in: rig, since: before).isEmpty, "no wrong-PIN entry: \(kinds(in: rig))",
                      file: file, line: line)
    }

    /// Cancels the pad titled `pad`, and waits until it and what presented it are gone.
    private func cancel(_ pad: String, on screen: Screen) async {
        await press("Cancel: " + pad, on: screen)
        let gone = await settles { !screen.recorder.shown.contains(pad) && screen.host.presentedViewController == nil }
        XCTAssertTrue(gone, "the pad closed: \(screen.recorder.shown)")
    }

    /// Opens the gate `button` names on Home, types a wrong PIN on its pad, and cancels the pad.
    private func typeAWrongPIN(at button: String, pad: String, on screen: Screen) async {
        await press(button, on: screen)
        guard await padUp(pad, on: screen) else { return }
        await submit(Self.wrongPIN, on: screen)
        await cancel(pad, on: screen)
    }

    /// The resume screen as the launch shows it, then its pad: whether the pad came up.
    private func openTheResumePad(on screen: Screen) async -> Bool {
        let shown = await settles { screen.recorder.shown.contains("Your Malinois PIN was kept") }
        XCTAssertTrue(shown, "the resume screen: \(screen.recorder.shown)")
        await press(PINContinuityView.useExistingPIN, on: screen)
        return await padUp(Self.resumePad, on: screen)
    }

    /// The launch's resume screen: a wrong PIN, then the right one, the wrong PIN's entry on disk between the two as on
    /// a phone; then the screen closed. Whether Home came up, the recovery finished.
    private func resumeAfterAWrongPIN(_ rig: AppRig) async throws -> Bool {
        let screen = try layOut(root(rig))
        defer { screen.close() }
        guard await openTheResumePad(on: screen) else { return false }
        assertFaceID(false, on: screen, "the resume pad")
        await submit(Self.wrongPIN, on: screen)
        _ = await settles(within: 3) { !self.wrongPINEntries(in: rig).isEmpty }
        XCTAssertEqual(wrongPINEntries(in: rig).compactMap(\.stateChange), ["wrongPIN.resume"],
                       "the wrong PIN's entry: \(kinds(in: rig))")
        rig.store.drainIOForTesting()
        await submit(Self.pin, on: screen)
        let resumed = await settles { screen.recorder.shown.contains("Settings") }
        XCTAssertTrue(resumed, "Home, the recovery finished: \(screen.recorder.shown)")
        return resumed
    }

    private func verify(_ rig: AppRig, file: StaticString = #filePath, line: UInt = #line) async {
        let enrolled = await rig.cloud.enrollCloudAccess().granted
        XCTAssertTrue(enrolled, "the verification succeeded", file: file, line: line)
        await rig.engine.cloudAccessVerified()
    }

    private func arm(_ rig: AppRig, file: StaticString = #filePath, line: UInt = #line) async {
        rig.engine.beginArming()
        rig.engine.confirmGuidedAccessAndStartGrace()
        let armed = await settles { rig.engine.state == .armed }
        XCTAssertTrue(armed, "countdown 0, calibration and its card reach .armed", file: file, line: line)
    }

    /// The wrong-PIN status entries in the rig's log, those not among `earlier`.
    private func wrongPINEntries(in rig: AppRig, since earlier: Set<UUID> = []) -> [Event] {
        rig.store.events.filter { $0.stateChange?.hasPrefix("wrongPIN.") == true && !earlier.contains($0.id) }
    }

    /// The kinds of the status entries in the rig's log, for a failure's message.
    private func kinds(in rig: AppRig) -> [String] { rig.store.events.compactMap(\.stateChange) }

    private func statusEntry(_ kind: String) -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .pending, stateChange: kind)
    }

    /// A status entry pulled from the owner's iPad, dated `date`.
    private func mirrored(_ kind: String, at date: Date) -> Event {
        Event(startDate: date, endDate: date, triggeredSensors: [], cloudSyncState: .synced, stateChange: kind,
              sourceDevice: "Office iPad")
    }

    /// A status entry of this phone's, `kind`, dated `date`, its copy in iCloud.
    private func ownEntry(_ kind: String, at date: Date) -> Event {
        Event(startDate: date, endDate: date, triggeredSensors: [], cloudSyncState: .synced, stateChange: kind)
    }

    /// `event`'s copy as a pull from iCloud brings it back to the phone that wrote it: its ID, with the phone's name.
    private func copyFromICloud(of event: Event) -> Event {
        Event(id: event.id, startDate: event.startDate, endDate: event.endDate, triggeredSensors: [],
              cloudSyncState: .synced, stateChange: event.stateChange, sourceDevice: "iPhone 17 Pro")
    }

    /// Where the pad's keys begin on `screen`, as last laid out: the top of its highest key (any key: a scrambled pad's
    /// digits move, its rows do not).
    private func keysTop(on screen: Screen, file: StaticString = #filePath, line: UInt = #line) throws -> CGFloat {
        let tops = screen.recorder.frames.filter { $0.key.hasPrefix("PIN key ") }.map(\.value.minY)
        return try XCTUnwrap(tops.min(), "no keys laid out: \(screen.recorder.frames.keys.sorted())", file: file, line: line)
    }

    /// A motion trip recorded the day before: an earlier log's record.
    private func earlierTrip() -> Event {
        let start = Date().addingTimeInterval(-86_400)
        return Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion])
    }

    /// A key's face as the pad draws it, pressed or not, on a screen captured or not: its pixels.
    private func pixels(ofAKeyPressed pressed: Bool, captured: Bool) throws -> Data {
        let key = PINKeyFace(label: Text("5")
                                .font(.title.weight(.regular))
                                .frame(width: 72, height: 72)
                                .background(Circle().fill(Color.primary.opacity(0.08)))
                                .foregroundStyle(.primary),
                             pressed: pressed)
            .environment(\.isSceneCaptured, captured)
            .environment(\.colorScheme, .dark)
            .background(Color.black)
        let renderer = ImageRenderer(content: key)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage, "the key did not draw")
        return try XCTUnwrap(image.dataProvider?.data as Data?, "the key's pixels")
    }

    /// Types `pin` on the laid-out pad, then ✓ where the pad waits for it.
    private func submit(_ pin: String, on screen: Screen) async {
        await enter(pin, on: screen)
        if screen.recorder.actions["PIN key ✓"] != nil { await press("PIN key ✓", on: screen) }
    }

    /// Types `pin` on the laid-out pad, key by key, as a finger would.
    private func enter(_ pin: String, on screen: Screen) async {
        for digit in pin.map(String.init) { await press("PIN key " + digit, on: screen) }
    }

    /// Presses the key or button `label` names on the laid-out screen, once it is offered.
    private func press(_ label: String, on screen: Screen) async {
        let up = await settles { screen.recorder.actions[label] != nil }
        XCTAssertTrue(up, "no \"\(label)\" to press: \(screen.recorder.actions.keys.sorted())")
        screen.recorder.actions[label]?()
        try? await Task.sleep(for: .milliseconds(50))
    }

    /// Waits, releasing the main actor for SwiftUI, until `condition` holds or `seconds` pass.
    private func settles(within seconds: Int = 5, _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(seconds))
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// A screen laid out in a window that stays up until `close()`, with what it reports (item 122's pattern).
    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        /// Whatever the screen still has up goes with it.
        @MainActor func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: Self.screenSize)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }
}
