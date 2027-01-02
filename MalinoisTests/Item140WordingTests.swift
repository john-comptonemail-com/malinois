import XCTest
@testable import Malinois

/// The app's own words say what the code does: they promise nothing that Guided Access doesn't guarantee, name Vision where the
/// camera's permission covers it, and don't call a permanent hold "paused".
@MainActor
final class Item140WordingTests: XCTestCase {
    /// SECURITY.md: call and Siri behaviour has varied across the owner's tests; neither is an unconditional
    /// no-interruption guarantee. And the event's record is pushed before the photo, so "nothing would have reached
    /// your iCloud" was not so.
    func testTheGuidedAccessScreenPromisesNoUninterruptedMonitoring() {
        XCTAssertFalse(GuidedAccessPromptView.callsAndSiri.contains("can interrupt monitoring"))
        // Nor that the siren comes back after a call: past the alarm's end it does not (1.17; the developer, 2026-12-24).
        XCTAssertEqual(GuidedAccessPromptView.callsAndSiri, "Calls and Siri are restricted")
        XCTAssertFalse(GuidedAccessPromptView.sessionNotice.contains("nothing would have reached your iCloud"))
        // Nor that Malinois saw what happened: after a call or a lock during the session nobody knows (1.18; the developer, 2026-12-28).
        // Nor that the whole session was without Guided Access, which can come on later, nor that anything was to upload, which backup can be off for.
        XCTAssertEqual(GuidedAccessPromptView.sessionNotice, "Monitoring began **without Guided Access**. Anyone holding your phone could have swiped Malinois away or "
                       + "switched the phone off, and monitoring would have stopped.")
    }

    /// The camera permission covers Vision too: with it on, the camera watches its view while it is ready.
    func testTheCameraPermissionNamesVision() throws {
        let text = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String)
        XCTAssertTrue(text.contains("Vision"), text)
    }

    /// Events recorded before the install's first verification never upload (item 140's A2): not "paused".
    /// Since 1.8.2 in what Malinois does, not where the events stay (item 168's deepseek-flash-3).
    func testHomeSaysMalinoisWontUploadEventsRecordedBeforeVerification() {
        XCTAssertTrue(HomeView.iCloudPausedNotice.contains("Malinois won't upload events recorded before then"),
                      HomeView.iCloudPausedNotice)
    }

    // MARK: - Item 162's B1 (1.8.2's step 7)

    /// Stealth's caption promised an upload whatever the iCloud backup switch said; an upload needs the switch and
    /// the install's verification. The developer's wording, without "(Pro)" since ADR 0128, names both since 2026-12-24 (BACKLOG 290;
    /// astra-117c-10). Red at item 162's red commit: "Evidence is still captured and uploaded."
    func testStealthsCaptionSaysUploadsNeedICloudBackup() {
        let caption = SettingsView.responseHint(for: .stealth)
        XCTAssertTrue(caption.hasSuffix("Evidence is still captured, and uploaded if iCloud is verified and backup is on."), caption)
        XCTAssertFalse(caption.contains("captured and uploaded."), caption)
    }
}
