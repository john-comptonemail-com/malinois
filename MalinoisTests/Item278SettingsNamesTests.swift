//
//  Item278SettingsNamesTests.swift
//  MalinoisTests
//
//  BACKLOG 278, step 5: the names that Settings' controls take, and the sentences that say where a setting is
//  (docs/design/1.17/settings/wording-list.md, whose numbers the comments give; all approved by the owner, 2026-12-21).
//  Each part becomes a page of its own, so a control's name can no longer lean on the heading above it, and a direction
//  names the page. The words are written out here. Written before the change, red at that commit.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item278SettingsNamesTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem278Names")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// B1 to B3: two pickers were called "Mode", and one "Camera" under a switch of that name. Red: those names.
    func testEachPickerHasANameOfItsOwn() throws {
        let response = try settingsShownOnScreen(.response)
        XCTAssertTrue(response.contains("Response mode"), "\(response)")
        let capture = try settingsShownOnScreen(.capture)
        XCTAssertTrue(capture.contains("Capture mode") && capture.contains("Which camera"), "\(capture)")
        for shown in [response, capture] {
            XCTAssertFalse(shown.contains("Mode") || shown.contains("Camera"), "\(shown)")
        }
    }

    /// C6 (and C5, which `Item265MicrophoneAskTests` holds): a note names the page and the control it speaks of, which are
    /// no longer on the same screen. Red: the control's old name.
    func testVisionsHintNamesThePickerByItsName() {
        XCTAssertEqual(CameraChoice.faceDownVisionHint, "For a phone lying face down, set Capture → Which camera to Rear, so that "
                       + "Vision watches the room. With Both, Vision watches through the front camera, which then faces the table.")
    }

    /// The two directions in the app name the page the requirement is on, on the arming screen and in the walkthrough after
    /// the first armed session, whose first sentence no longer says that the arming screen shows the steps every time (S10,
    /// mythos-53): they fold away after the first armed session under Guided Access. Red: the words before.
    func testTheDirectionsNameThePage() throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true   // the first arm lifts the requirement by itself (BACKLOG 68)
        defer { OnboardingState.hasArmedOnce = armedOnce }
        let settings = AppSettings(alarm: true)
        settings.requireGuidedAccess = true
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(), cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(), entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        engine.beginArming()
        defer { engine.cancelArming() }
        XCTAssertTrue(engine.armingBlockedByGuidedAccess, "a control: the requirement stands, Guided Access is off")
        let arming = try shownOnScreen(ArmingView().environmentObject(engine).environmentObject(entitlements)
            .environmentObject(settings), in: CGSize(width: 402, height: 6_000)).shown
        XCTAssertTrue(arming.contains("Malinois refuses to arm without it - it's the configuration the app is designed for. Follow "
            + "the steps below to turn it on, or lift the requirement for this arm if you're just testing. The setting stays on; "
            + "turn it off for good in Settings → Security → Require Guided Access."), "\(arming)")
        let walkthrough = try shownOnScreen(GuidedAccessPromptView(onDismiss: {}), in: CGSize(width: 402, height: 3_000)).shown
        XCTAssertTrue(walkthrough.contains("Malinois requires it to arm by default - the arming screen has these steps too, with a "
            + "one-arm skip for testing. Turning the requirement off for good is in Settings → Security → Require Guided "
            + "Access."), "\(walkthrough)")
    }
}
