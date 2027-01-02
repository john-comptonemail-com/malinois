//
//  Item290EndingGuidedAccessTests.swift
//  MalinoisTests
//
//  The seven texts that say how Guided Access is ended: on iOS 18 each names the double-click as well, for where the triple-click does nothing, and from iOS
//  26 on none speaks of it (Apple's pages differ on iOS 18; ADR 0072). Written before the change, red at that commit.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290EndingGuidedAccessTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290EndingGuidedAccess")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let sentence = " If that does nothing on iOS 18, double-click."
    private static let click = "(triple-click the side (or Home) button)"
    private static let bothClicks = "(triple-click the side (or Home) button; if that does nothing on iOS 18, double-click)"

    /// The three texts that end with the way out: the approved sentence after them, on iOS 18 alone. Red: on no iOS.
    func testTheThreeTextsThatEndWithTheWayOut() {
        let texts: [(String, (Int) -> String, String)] = [
            ("before the first arm", { FirstArmBriefing.guidedAccessText(onIOS: $0) },
             "After you disarm, triple-click the side (or Home) button, enter your Guided Access passcode, and tap End."),
            ("emergency calls", { FirstArmBriefing.emergencyCallsText(onIOS: $0) },
             "While Guided Access is on, this iPhone can't call emergency services, and Crash Detection doesn't work, and alarms and timers may make no "
                + "sound. To call for help, end Guided Access first: triple-click the side (or Home) button, enter your Guided Access passcode and tap End."),
            ("at every arm", { ArmingView.endGuidedAccessStep(onIOS: $0) },
             "Then triple-click the side (or Home) button and enter your Guided Access passcode to end Guided Access.")]
        for (name, text, words) in texts {
            XCTAssertEqual(text(18), words + Self.sentence, "\(name), iOS 18")
            for later in [26, 27] { XCTAssertEqual(text(later), words, "\(name), iOS \(later)") }
        }
    }

    /// The four in which the click stands in brackets: there too, and never after "then start Guided Access.", which takes a triple-click everywhere. Red: on
    /// no iOS.
    func testTheFourTextsWithTheClickInBrackets() {
        let texts: [(String, (Int) -> String, (String) -> String)] = [
            ("the camera's box", { ArmCheck.cameraAskLine(onIOS: $0) },
             { "iOS can't show the camera permission while Guided Access is on, so no photo or clip can be captured yet. Tap Cancel, end Guided Access \($0), "
                + "tap ARM again and allow the camera, then start Guided Access." }),
            ("the microphone's box", { ArmCheck.micAskLine(.sound, onIOS: $0) },
             { "iOS can't show the microphone permission while Guided Access is on, so the Sound tripwire can't listen yet. Tap Cancel, end Guided Access \($0), "
                + "tap ARM again and allow the microphone, then start Guided Access." }),
            ("the PIN's reset", { PINRecoveryView.guidedAccessBlockedLine(onIOS: $0) },
             { "End Guided Access first \($0) - iOS won't show the verification screen while it's on. Then tap Try Again." }),
            ("the links", { AppLinks.footer(guidedAccessActive: true, onIOS: $0) },
             { "Links open in Safari. Guided Access is on, so end it first \($0) - or long-press a row to copy its address." })]
        for (name, text, words) in texts {
            XCTAssertEqual(text(18), words(Self.bothClicks), "\(name), iOS 18")
            for later in [26, 27] { XCTAssertEqual(text(later), words(Self.click), "\(name), iOS \(later)") }
        }
    }

    // MARK: - Where its settings are

    /// The button's name is the one that the iPhone's own iOS gives it, in every text that names it, and never both. Red: "Options" on every iOS.
    func testEveryTextCallsTheSettingsWhatThisIOSCallsThem() {
        let left = HomeAfterDisarm.Line.leftBeforeArming(Date())
        let texts: [(String, (Int) -> String?, (String) -> String)] = [
            ("the arming screen, Guided Access on", { EndingGuidedAccess.changingItsSettings(onIOS: $0) },
             { "To change its settings: triple-click, enter its passcode and tap \($0)." + ($0 == "Options" ? Self.sentence : "") }),
            ("before the first arm", { FirstArmBriefing.sideButtonText(onIOS: $0) },
             { "In Guided Access's \($0), turn Side Button OFF (Sleep/Wake Button on older phones). If it is on, one press locks the screen, and nothing is "
                + "watched until you unlock. Malinois can't see this setting, so this is up to you." }),
            ("Home, after an arm that never came", { left.advice(onIOS: $0) },
             { "To prevent this, arm under Guided Access with Side Button off in its \($0)." }),
            ("the arming screen, the volume", { ArmingView.volumeButtonsStep(onIOS: $0) }, { "In Guided Access → \($0), turn OFF Volume Buttons, so that nobody can turn the siren down." }),
            ("Settings, the volume", { SettingsView.volumeButtonsNote(onIOS: $0) },
             { "iOS gives no app control of the hardware volume buttons, so the alarm plays at whatever the media volume is. "
                + "Turn OFF Volume Buttons in Guided Access → \($0) so it can't be turned down while armed." }),
            ("the welcome, the volume", { GuidedAccessPromptView.volumeButtonsOff(onIOS: $0) },
             { "With Volume Buttons turned off in its \($0), the siren can't be turned down" }),
            ("the welcome, the side button", { GuidedAccessPromptView.sideButtonOff(onIOS: $0) },
             { "With Side Button turned off in its \($0), one press can't lock the phone and pause monitoring" })]
        for (major, name) in [(18, "Options"), (26, "Session Settings"), (27, "Session Settings")] {
            for (place, text, words) in texts { XCTAssertEqual(text(major), words(name), "\(place), iOS \(major)") }
            for siren in [true, false] {
                let step = ArmingView.guidedAccessSteps(siren: siren, onIOS: major).first { $0.contains("turn OFF Side Button") }
                XCTAssertTrue(step?.lowercased().contains("in guided access → \(name.lowercased()), turn off side button") == true, "\(step ?? "none"), iOS \(major)")
            }
        }
    }

    /// The arming screen says how to get to them once Guided Access is on, when it no longer shows them by itself, and not while it is off. Red: nowhere.
    func testTheArmingScreenSaysHowToGetToTheSettings() async throws {
        let phone = try await Item265Rig.phone()
        let line = "To change its settings: triple-click, enter its passcode and tap " + (EndingGuidedAccess.thisIOS < 26 ? "Options." + Self.sentence : "Session Settings.")
        for on in [true, false] {
            phone.engine.simulateGuidedAccessForTesting(on: on)
            phone.engine.beginArming()
            let shown = try shownOnScreen(ArmingView().environmentObject(phone.engine).environmentObject(phone.settings)).shown
            XCTAssertEqual(shown.contains(line), on, "Guided Access on: \(on): \(shown)")
            phone.engine.cancelArming()
        }
    }

    /// The screens show the text of this iPhone's iOS. Red: iOS 18 without its sentence.
    func testTheScreensShowThisIPhonesText() throws {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        XCTAssertEqual(EndingGuidedAccess.thisIOS, major)
        XCTAssertEqual(FirstArmBriefing.guidedAccessText, FirstArmBriefing.guidedAccessText(onIOS: major))
        XCTAssertEqual(FirstArmBriefing.emergencyCallsText, FirstArmBriefing.emergencyCallsText(onIOS: major))
        XCTAssertEqual(FirstArmBriefing.guidedAccessText.hasSuffix(Self.sentence), major < 26, "iOS \(major)")
        XCTAssertEqual(ArmCheck.cameraAskLine().contains(Self.bothClicks), major < 26, "iOS \(major)")
    }
}
