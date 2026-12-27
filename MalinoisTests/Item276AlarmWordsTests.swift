//
//  Item276AlarmWordsTests.swift
//  MalinoisTests
//
//  BACKLOG 276, feature 4's mythos-8 (Mythos 5.2's, item 275; uncommon, Medium), route (b) (the owner, 2026-12-15:
//  "b, words approved"), and its end look's round (gpt6.3-astra's f4w1 to f4w11 at 2db5c67; the owner, 2026-12-15: "yes,
//  words approved"): Settings' caption under "Alarm on suspected attack" and the arming list say what can sound the siren
//  that switch sounds and what ends it, in words true without exact timings (SECURITY.md has the exact conditions); the
//  caption's failed send only in a build with iCloud (f4w7); Siren mode's own line (f4w6); a note on each response hint
//  and on the ramp's caption while the switch is on (f4w1, f4w6); the switch beside its title, the caption below it
//  (f4w8), shown and reported from one value (f4w10); the alarm's whole line beside every warning (f4w11). What ends the
//  alarm is unchanged (the rebuild's, `docs/design/upload-alarm-end.md`). Written before the change, red at that commit;
//  the tests named as controls pass on both sides.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item276AlarmWordsTests: XCTestCase {
    /// Settings' caption, in a build with iCloud (the owner, 2026-12-15: "yes, words approved"; its beginning, true whichever
    /// way the switch is, 2026-12-21: "wording approved", A9 of 1.17's Settings); since ADR 0128 it no longer names Pro.
    static let settingsCaption = "Off: losing the network won't sound the siren, and a flood of triggers won't escalate. On: "
        + "abandon covert mode when the pattern looks like a sophisticated attack. Once this iPhone has had a network while "
        + "armed, the siren can sound, even in Stealth, when the network stays gone or when a trip is handled with the network gone. With iCloud backup on, a network failure while sending "
        + "a trip to iCloud can sound it too, a check of your iCloud account included. It stops after two minutes, at your PIN, "
        + "or when a lost network returns; another trip can start it again. A sensor flood shows the on-screen warning - it sirens "
        + "only if your response is Siren."
    /// The same in a build with no iCloud: no failed send, and nothing on how long one lasts.
    static let settingsCaptionWithoutICloud = "Off: losing the network won't sound the siren, and a flood of triggers won't "
        + "escalate. On: abandon covert mode when the pattern looks like a sophisticated attack. "
        + "Once this iPhone has had a network while armed, the siren can sound, even in Stealth, when the network stays gone "
        + "or when a trip is handled with the network gone. It stops after two minutes, at your PIN, or when a lost network returns; "
        + "another trip can start it again. A sensor flood shows the on-screen warning - it sirens only if your response is Siren."
    /// The arming list's line in Alert and Stealth (2a).
    static let armingLine = "In this mode too, the siren can sound (Alarm on suspected attack) once this iPhone has had a "
        + "network while armed: when the network stays gone, or when a trip is handled with the network gone. It stops after two "
        + "minutes, at your PIN, or when a lost network returns; another trip can start it again."
    /// Siren mode's own line (2c), reworded in the follow-up look's last round so it no longer promises the attack alarm
    /// for every trip (gpt6.3-astra-f4x1; the owner, 2026-12-15: "A, and i, as you recommend, except put the setting name
    /// in quotes").
    static let sirenModeLine = "With “Alarm on suspected attack” on, losing the network can also sound the siren, with or "
        + "without a trip, once this iPhone has had a network while armed. That alarm starts at full volume. It stops after two "
        + "minutes, at your PIN, or when a lost network returns; another trip can start it again."
    /// The failed send's sentence, after either line on Pro with iCloud backup on in a build with iCloud (2b).
    static let failedSendSentence = "A network failure while sending a trip to iCloud can sound it too, a check of your "
        + "iCloud account included."
    /// The response hints and the ramp's caption, as they stand (unchanged by the round; Stealth's last sentence is of 2026-12-24).
    static let alertHint = "Evidence is captured silently, then a warning appears on screen - a deterrent that also "
        + "serves as the disarm prompt."
    static let stealthHint = "Covert: no warning appears and the screen stays dark, apart from the REC badge and the iOS "
        + "recording indicator while the camera or the microphone is on and, in dim light, the light for the photo or clip "
        + "(Capture → Illumination). Evidence is still captured, and uploaded if iCloud is verified and backup is on."
    static let sirenHint = "Captures evidence, shows the warning, and sounds a loud alarm (plays even on silent) until "
        + "the tamper stops or you disarm."
    static let rampCaption = "The alarm opens quietly and rises to full over about 20 seconds, so disarming your own "
        + "device isn't a jolt. Turn off for maximum volume immediately."
    /// The notes after them while the switch is on (3a to 3c, and the Alert hint's), the setting's name in quotes since
    /// the follow-up look's last round, as in Siren mode's line.
    static let alertNote = "With “Alarm on suspected attack” on, a suspected attack also sounds the siren."
    static let stealthNote = "With “Alarm on suspected attack” on, a suspected attack still lights the screen with a "
        + "warning and sounds the siren, and a flood of triggers shows a warning."
    static let sirenNote = "With “Alarm on suspected attack” on, a suspected attack sounds it at full volume for up to "
        + "two minutes; your PIN or a lost network's return ends it sooner."
    static let rampNote = "With “Alarm on suspected attack” on, a suspected attack or a flood of triggers sounds it at "
        + "full volume at once."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276AlarmWords")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Rig

    /// The alarm's lines on the arming list (its siren symbol), for the group's phone on `pro` and as `configure` sets it:
    /// what the engine hands the arming screens.
    private func sirenLines(pro: Bool = true, configure: (AppSettings) -> Void) async throws -> [String] {
        let phone = try await Item265Rig.phone(pro: pro, configure: configure)
        return ArmCheck.lines(phone.engine.armCheckInput).filter { $0.systemImage == "speaker.wave.2" }.map(\.text)
    }

    /// A screen laid out in a window that stays up until `close()`, with what it reports (item 122's pattern).
    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    /// Tall enough for every row of Settings (round m5's).
    private func layOut<V: View>(_ view: V, height: CGFloat = 12_000) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: height)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }

    /// Settings as the phone shows it; `cloud` in place of the phone's uploader when given (a build with no iCloud).
    private func settingsScreen(_ phone: Item265Phone, cloud: CloudExfiltrator? = nil) -> some View {
        SettingsView()
            .environmentObject(phone.settings).environmentObject(cloud ?? phone.cloud)
            .environmentObject(phone.entitlements).environmentObject(phone.engine)
            .environmentObject(phone.store).environmentObject(CameraController())
    }

    /// Lays out Settings for a phone set up by `configure` and answers whether `text` came on screen.
    private func settingsShows(_ text: String, pro: Bool = true, configure: (AppSettings) -> Void) async throws
        -> (shown: Bool, all: [String]) {
        let phone = try await Item265Rig.phone(pro: pro, configure: configure)
        let screen = try layOut(settingsScreen(phone))
        defer { screen.close() }
        try await openSettingsPage(.response, in: screen.recorder)
        let shown = await Item265Rig.waitUntil(timeout: 5) { screen.recorder.shown.contains(text) }
        return (shown, screen.recorder.shown)
    }

    // MARK: - Settings: the caption (item 1)

    /// Settings' caption says what can sound the siren and what ends it, whatever the mode, the tier and the switch: in
    /// Stealth on Pro with the switch on, and in Siren mode on the free tier with it off. Red: the words before the round.
    func testSettingsCaptionSaysWhatCanSoundTheSirenAndWhatEndsIt() async throws {
        let cases: [(pro: Bool, mode: ResponseMode, alarmOn: Bool)] = [(true, .stealth, true), (false, .siren, false)]
        for (pro, mode, alarmOn) in cases {
            let result = try await settingsShows(Self.settingsCaption, pro: pro) {
                $0.responseMode = mode; $0.jammingResponse = alarmOn
            }
            XCTAssertTrue(result.shown, "\(mode), Pro \(pro), the switch \(alarmOn ? "on" : "off"): \(result.all)")
        }
    }

    /// In a build with no iCloud (the Simulator, or a build that could not open its iCloud container), the caption
    /// leaves out the failed send, which cannot happen there (gpt6.3-astra-f4w7). Red: the caption named it in every build.
    func testInABuildWithNoICloudTheCaptionLeavesOutTheFailedSend() async throws {
        let phone = try await Item265Rig.phone()
        let noICloud = CloudExfiltrator()
        await noICloud.refreshAccountState()   // the Simulator has no iCloud container
        XCTAssertTrue(noICloud.cloudUnavailable, "a build with no iCloud")
        let screen = try layOut(settingsScreen(phone, cloud: noICloud))
        defer { screen.close() }
        try await openSettingsPage(.response, in: screen.recorder)
        let shown = await Item265Rig.waitUntil(timeout: 5) {
            screen.recorder.shown.contains(Self.settingsCaptionWithoutICloud)
        }
        XCTAssertTrue(shown, "\(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(Self.settingsCaption), "no failed send where it cannot happen")
    }

    /// The switch sits on the line of its title, and the caption is a text of its own below it (gpt6.3-astra-f4w8):
    /// before, the whole caption was the switch's label, so at the largest text size the switch sat in the middle of
    /// it, the title out of sight. Red: the switch's row held the caption.
    func testTheSwitchSitsBesideItsTitleWithTheCaptionBelowIt() async throws {
        let phone = try await Item265Rig.phone()
        let screen = try layOut(settingsScreen(phone))
        defer { screen.close() }
        try await openSettingsPage(.response, in: screen.recorder)
        let placed = await Item265Rig.waitUntil(timeout: 5) {
            screen.recorder.frames[SettingsView.alarmSwitchFrame] != nil
                && screen.recorder.frames[SettingsView.alarmCaptionFrame] != nil
        }
        XCTAssertTrue(placed, "both laid out: \(screen.recorder.frames.keys.sorted())")
        let row = try XCTUnwrap(screen.recorder.frames[SettingsView.alarmSwitchFrame])
        let caption = try XCTUnwrap(screen.recorder.frames[SettingsView.alarmCaptionFrame])
        XCTAssertLessThanOrEqual(row.maxY, caption.minY + 0.5, "the caption below the switch's row, not in it: \(row), \(caption)")
    }

    // MARK: - Settings: the hints' notes (item 3)

    /// While the switch is on, each mode's hint gains its note; with it off, the hint stands as it was (gpt6.3-astra-f4w1,
    /// f4w6; the Alert hint's note by the owner's approval). Red: no note.
    func testEachHintGainsItsNoteWhileTheSwitchIsOn() async throws {
        let hints: [(ResponseMode, String, String)] = [
            (.alert, Self.alertHint, Self.alertNote), (.stealth, Self.stealthHint, Self.stealthNote),
            (.siren, Self.sirenHint, Self.sirenNote)
        ]
        for (mode, hint, note) in hints {
            let on = try await settingsShows(hint + " " + note) { $0.responseMode = mode; $0.jammingResponse = true }
            XCTAssertTrue(on.shown, "\(mode), the switch on: \(on.all)")
            let off = try await settingsShows(hint) { $0.responseMode = mode; $0.jammingResponse = false }
            XCTAssertTrue(off.shown, "\(mode), the switch off: the hint alone: \(off.all)")
            XCTAssertFalse(off.all.contains { $0.contains(note) }, "\(mode), the switch off: no note")
        }
    }

    /// In Siren mode the ramp's caption gains its note while the switch is on, and stands alone while it is off
    /// (gpt6.3-astra-f4w6). Red: no note, and the caption was not reported.
    func testTheRampsCaptionGainsItsNoteWhileTheSwitchIsOn() async throws {
        let on = try await settingsShows(Self.rampCaption + " " + Self.rampNote) {
            $0.responseMode = .siren; $0.jammingResponse = true
        }
        XCTAssertTrue(on.shown, "the switch on: \(on.all)")
        let off = try await settingsShows(Self.rampCaption) { $0.responseMode = .siren; $0.jammingResponse = false }
        XCTAssertTrue(off.shown, "the switch off: \(off.all)")
    }

    // MARK: - The arming list (item 2)

    /// In Alert and Stealth on Pro with iCloud backup on, the line says what can sound the siren on this phone, then the
    /// failed send's sentence. Red: the words before the round.
    func testInAlertAndStealthOnProWithBackupTheLineNamesEveryCause() async throws {
        for mode in [ResponseMode.alert, .stealth] {
            let lines = try await sirenLines { $0.responseMode = mode }
            XCTAssertEqual(lines, [Self.armingLine + " " + Self.failedSendSentence], "\(mode)")
        }
    }

    /// On the free tier, which uploads nothing, the line names the phone's own causes alone. Red: the old line.
    func testOnTheFreeTierTheLineNamesThePhonesOwnCausesAlone() async throws {
        for mode in [ResponseMode.alert, .stealth] {
            let lines = try await sirenLines(pro: false) { $0.responseMode = mode }
            XCTAssertEqual(lines, [Self.armingLine], "\(mode)")
        }
    }

    /// With iCloud backup off, nothing uploads either: the phone's own causes alone. Red: the old line.
    func testWithBackupOffTheLineNamesThePhonesOwnCausesAlone() async throws {
        for mode in [ResponseMode.alert, .stealth] {
            let lines = try await sirenLines { $0.responseMode = mode; $0.cloudBackup = false }
            XCTAssertEqual(lines, [Self.armingLine], "\(mode)")
        }
    }

    /// In Siren mode on Pro with iCloud backup on, the mode's own line comes first, then the failed send's sentence, in
    /// grey: the list still says "Nothing to fix.". Red: the failed send's sentence alone, in the words before the round.
    func testInSirenModeOnProWithBackupItsOwnLineThenTheFailedSend() async throws {
        let phone = try await Item265Rig.phone { $0.responseMode = .siren }
        let lines = ArmCheck.lines(phone.engine.armCheckInput).filter { $0.systemImage == "speaker.wave.2" }
        XCTAssertEqual(lines, [ArmCheck.Line(.grey, Self.sirenModeLine + " " + Self.failedSendSentence,
                                             systemImage: "speaker.wave.2")])
        XCTAssertTrue(ArmCheck.showsNothingToFix(lines), "a grey line is no problem")
    }

    /// In Siren mode with nothing uploading, on the free tier or with backup off, the mode's own line still shows: a lost
    /// network alone can sound the siren there, at full volume and until the PIN (gpt6.3-astra-f4w6). Red: no line.
    func testInSirenModeWithNothingUploadingItsOwnLineStillShows() async throws {
        let free = try await sirenLines(pro: false) { $0.responseMode = .siren }
        XCTAssertEqual(free, [Self.sirenModeLine], "the free tier")
        let backupOff = try await sirenLines { $0.responseMode = .siren; $0.cloudBackup = false }
        XCTAssertEqual(backupOff, [Self.sirenModeLine], "backup off")
    }

    /// In a build with no iCloud, as for the list's other iCloud lines, no failed send can sound the siren: each mode's
    /// own line alone. Red: the old line in Stealth, and none in Siren mode.
    func testWithNoICloudInTheBuildNoFailedSendIsNamed() {
        var input = ArmCheck.Input()
        input.cloudUnavailable = true
        input.mode = .stealth
        XCTAssertEqual(ArmCheck.lines(input).filter { $0.systemImage == "speaker.wave.2" }.map(\.text), [Self.armingLine])
        input.mode = .siren
        XCTAssertEqual(ArmCheck.lines(input).filter { $0.systemImage == "speaker.wave.2" }.map(\.text),
                       [Self.sirenModeLine])
    }

    /// Beside every warning, in every mode, the list's last row is the alarm's line, whole: its mode's causes, and the
    /// failed send's sentence exactly where an upload can follow (Pro, backup on, iCloud in the build).
    /// gpt6.3-astra-f4w11: the tests of mixed warnings read the other lines only, so a rule that dropped the line, or its
    /// iCloud sentence, beside one warning escaped them. Red: the words before the round, and no line in Siren mode
    /// without an upload. The follow-up look's last round adds two warnings at once and each of Vision's (f4x6).
    func testBesideEveryWarningTheLastRowIsTheAlarmsWholeLine() {
        let warnings: [(String, (inout ArmCheck.Input) -> Void)] = [
            ("nothing", { _ in }),
            ("an unreadable log", { $0.logUnreadable = true }),
            ("a log not saving", { $0.logNotSaving = true }),
            ("a failing journal", { $0.journalFailing = true }),
            ("low storage", { $0.freeStorageBytes = 1 }),
            ("settings reset", { $0.settingsWereReset = true }),
            ("not verified", { $0.verified = false; $0.newEventsBound = false }),
            ("no account", { $0.accountUnavailable = true }),
            ("a full iCloud", { $0.uploadRefused = true; $0.refusedForQuota = true }),
            ("a refusal", { $0.uploadRefused = true }),
            ("an alert setup owed", { $0.alertSetupOwed = true }),
            ("alerts off", { $0.alertsOn = false }),
            ("no network", { $0.online = false }),
            ("low volume", { $0.volumeLow = true }),
            ("the camera's notice", { $0.cameraNotice = "camera" }),
            ("the microphone's notice", { $0.audioNotice = "microphone" }),
            ("Guided Access off", { $0.unconfined = true }),
            ("no passcode", { $0.noPasscodeWarning = "passcode" }),
            ("the free tier", { $0.pro = false }),
            ("backup off", { $0.backupOn = false }),
            ("no iCloud in the build", { $0.cloudUnavailable = true }),
            // The follow-up look's last round (gpt6.3-astra-f4x6): two warnings at once, and each of Vision's.
            ("no network and an alert setup owed", { $0.online = false; $0.alertSetupOwed = true }),
            ("Vision with Camera off", { $0.visionOn = true; $0.cameraOn = false }),
            ("Vision with the camera not allowed", { $0.visionOn = true; $0.cameraAllowed = false }),
            ("Vision in Battery saver", { $0.visionOn = true; $0.cameraReadiness = .batterySaver }),
            ("Vision on battery in Auto", { $0.visionOn = true; $0.cameraReadiness = .auto; $0.charging = false }),
            ("Vision's frames not up", { $0.visionOn = true; $0.visionFramesUnavailable = true })
        ]
        for mode in ResponseMode.allCases {
            for (name, warning) in warnings {
                var input = ArmCheck.Input()
                input.mode = mode
                warning(&input)
                let own = mode == .siren ? Self.sirenModeLine : Self.armingLine
                let upload = input.pro && input.backupOn && !input.cloudUnavailable
                let lines = ArmCheck.lines(input)
                XCTAssertEqual(lines.last, ArmCheck.Line(.grey, upload ? own + " " + Self.failedSendSentence : own,
                                                         systemImage: "speaker.wave.2"), "\(mode), \(name)")
                XCTAssertEqual(lines.filter { $0.systemImage == "speaker.wave.2" }.count, 1, "\(mode), \(name): one line")
            }
        }
    }

    /// Control: with Alarm on suspected attack off, no mode has the alarm's lines, nor since 1.17 one on the switch (Item290SwitchDefaultTests).
    func testWithTheAlarmOffNoModeHasTheLines() async throws {
        for mode in ResponseMode.allCases {
            let phone = try await Item265Rig.phone { $0.responseMode = mode; $0.jammingResponse = false }
            let lines = ArmCheck.lines(phone.engine.armCheckInput)
            XCTAssertEqual(lines.filter { $0.systemImage == "speaker.wave.2" }, [], "\(mode)")
        }
    }
}
