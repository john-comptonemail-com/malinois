//
//  AppSettingsTests.swift
//  MalinoisTests
//

import XCTest
import UIKit
import SwiftUI
@testable import Malinois

final class AppSettingsTests: XCTestCase {

    func testDefaults() {
        let s = AppSettings()
        XCTAssertEqual(s.illumination, .auto)
        XCTAssertTrue(s.notifyOtherDevices)
        XCTAssertEqual(s.captureMode, .clip3, "video is the default capture")
        XCTAssertEqual(s.cameraPosition, .front,
                       "the lens facing whoever handles the phone (ADR 0012); Rear/Auto serve the Vision setup")
        XCTAssertFalse(s.jammingResponse, "Alarm on suspected attack starts off on a new install (BACKLOG 290; it was on before 1.17)")
        XCTAssertEqual(s.responseMode, .alert, "alert message is the default response")
        XCTAssertEqual(s.alertMessage, AppSettings.defaultAlertMessage)
        XCTAssertFalse(s.isEnabled(.audio), "audio is off by default")
        XCTAssertTrue(s.isEnabled(.motion))
        XCTAssertEqual(s.cameraReadiness, .auto, "Auto (warm while charging) is the default battery mode")
        XCTAssertFalse(s.scramblePINPad, "PIN-pad scrambling is opt-in, off by default")
        XCTAssertFalse(s.biometricUnlock, "Face ID unlock is opt-in, off by default — two doors make the weaker one the boundary")
        XCTAssertFalse(s.clipAudio, "clips are video only until the owner adds sound (item 69)")
    }

    /// Item 69: the setting is off for new installs; an install from before it existed keeps
    /// the audio it had — the migration reads the microphone permission it already gave.
    func testClipAudioMigratesFromTheMicrophonePermissionOnlyWhenUnstored() {
        XCTAssertTrue(AppSettings.migratedClipAudio(stored: nil, micGranted: true))
        XCTAssertFalse(AppSettings.migratedClipAudio(stored: nil, micGranted: false))
        XCTAssertFalse(AppSettings.migratedClipAudio(stored: false, micGranted: true), "a stored choice wins")
        XCTAssertTrue(AppSettings.migratedClipAudio(stored: true, micGranted: false),
                      "a stored choice wins even with the mic since revoked; the arm-time notice covers that")
    }

    /// F-23: arming would be inert with no tripwire enabled — the flag the UI warns on. Since
    /// item 83 that state cannot be reached: Touch is always on, so even a set holding only the
    /// camera (a capture path, not a tripwire), or nothing, has an active tripwire.
    func testHasActiveTripwire() {
        let s = AppSettings()
        s.enabledSensors = [.motion]
        XCTAssertTrue(s.hasActiveTripwire)
        s.enabledSensors = [.camera]   // camera is a capture path, not a tripwire …
        XCTAssertTrue(s.hasActiveTripwire, "… but Touch rides along (item 83)")
        s.enabledSensors = []
        XCTAssertTrue(s.hasActiveTripwire, "an empty set still has Touch (item 83)")
        s.enabledSensors = [.camera, .touch]
        XCTAssertTrue(s.hasActiveTripwire)
    }

    /// The pure battery-readiness decision drives whether the camera is kept warm.
    func testCameraReadinessKeepsWarmDecision() {
        // Instant: always warm, regardless of power.
        XCTAssertTrue(CameraReadiness.instant.keepsCameraWarm(charging: true))
        XCTAssertTrue(CameraReadiness.instant.keepsCameraWarm(charging: false))
        // Battery saver: always cold-start, regardless of power.
        XCTAssertFalse(CameraReadiness.batterySaver.keepsCameraWarm(charging: true))
        XCTAssertFalse(CameraReadiness.batterySaver.keepsCameraWarm(charging: false))
        // Auto: warm only while charging.
        XCTAssertTrue(CameraReadiness.auto.keepsCameraWarm(charging: true))
        XCTAssertFalse(CameraReadiness.auto.keepsCameraWarm(charging: false))
    }

    /// `.charging` and `.full` count as on-external-power; `.unplugged`/`.unknown` don't.
    func testChargingStateClassification() {
        XCTAssertTrue(MonitoringEngine.isChargingState(.charging))
        XCTAssertTrue(MonitoringEngine.isChargingState(.full))
        XCTAssertFalse(MonitoringEngine.isChargingState(.unplugged))
        XCTAssertFalse(MonitoringEngine.isChargingState(.unknown))
    }

    func testCodableRoundTripPreservesFields() throws {
        let s = AppSettings()
        s.illumination = .on
        s.notifyOtherDevices = false
        s.jammingResponse = false
        s.gracePeriodSeconds = 30
        s.captureMode = .clip5
        s.cameraPosition = .both
        s.cameraReadiness = .batterySaver
        s.enabledSensors = [.motion, .audio]
        s.sensitivities[.motion] = .high
        s.responseMode = .siren
        s.alertMessage = "Custom warning"
        s.scramblePINPad = true

        let data = try JSONEncoder().encode(s)
        let d = try JSONDecoder().decode(AppSettings.self, from: data)

        XCTAssertEqual(d.illumination, .on)
        XCTAssertFalse(d.notifyOtherDevices)
        XCTAssertFalse(d.jammingResponse)
        XCTAssertEqual(d.gracePeriodSeconds, 30)
        XCTAssertEqual(d.captureMode, .clip5)
        XCTAssertEqual(d.cameraPosition, .both)
        XCTAssertEqual(d.cameraReadiness, .batterySaver)
        XCTAssertEqual(d.enabledSensors, [.motion, .audio, .touch], "Touch always rides along (item 83)")
        XCTAssertEqual(d.sensitivity(for: .motion), .high)
        XCTAssertEqual(d.responseMode, .siren)
        XCTAssertEqual(d.alertMessage, "Custom warning")
        XCTAssertTrue(d.scramblePINPad)
    }

    /// A settings blob saved by a build that still had the removed `motionCorroborated`
    /// trigger mode must NOT fail to decode. A hard `decode` would throw on the retired raw
    /// value, failing the whole AppSettings decode — and `load()`'s `try?` would then reset
    /// EVERY setting, not just this one. It must fall back to `.any` and keep the rest.
    func testRetiredTriggerModeFallsBackWithoutWipingOtherSettings() throws {
        let json = Data("""
        {"enabledSensors":["motion","audio"],"sensitivities":[],"triggerMode":"motionCorroborated",\
        "gracePeriodSeconds":45,"captureMode":"clip5","alertMessage":"Custom warning",\
        "deviceLabel":"Desk iPhone","notifyOtherDevices":false}
        """.utf8)
        let d = try JSONDecoder().decode(AppSettings.self, from: json)

        XCTAssertEqual(d.triggerMode, .any, "the retired mode maps to the only remaining one")
        // The rest of the user's configuration must survive intact.
        XCTAssertEqual(d.gracePeriodSeconds, 45)
        XCTAssertEqual(d.captureMode, .clip5)
        XCTAssertEqual(d.alertMessage, "Custom warning")
        XCTAssertEqual(d.deviceLabel, "Desk iPhone")
        XCTAssertFalse(d.notifyOtherDevices)
        XCTAssertEqual(d.enabledSensors, [.motion, .audio, .touch], "a blob saved without Touch loads with it (item 83)")
    }

    /// The settings as 1.16 stored them, as text: each is read under the name and the value it was stored with, and stored under
    /// the same name again. A changed one would put the owner's choice back to its default at the update, with nothing said: the
    /// camera from Both or Rear to Front, for one. The other tests write and read with the same build, so both sides move together
    /// (BACKLOG 290, the audit's 99). Every value here is away from its default.
    func testEverySettingIsReadUnderTheNameItWasStoredUnder() throws {
        let stored = Data("""
        {"enabledSensors":["motion","audio","touch"],"sensitivities":["motion","high","audio","low"],"triggerMode":"any",\
        "gracePeriodSeconds":42,"captureMode":"clip5","cameraPosition":"both","cameraReadiness":"battery",\
        "deviceLabel":"Study iPhone","illumination":"off","notifyOtherDevices":false,"cloudRetention":"months1",\
        "jammingResponse":false,"clipAudio":true,"cloudBackup":false,"responseMode":"siren","alertMessage":"Hands off",\
        "scramblePINPad":true,"requireGuidedAccess":false,"sirenRampUp":false,"biometricUnlock":true,\
        "guidedAccessDefaultMigration":1}
        """.utf8)
        let read = try JSONDecoder().decode(AppSettings.self, from: stored)
        XCTAssertEqual(read.enabledSensors, [.motion, .audio, .touch])
        XCTAssertEqual(read.sensitivity(for: .motion), .high)
        XCTAssertEqual(read.sensitivity(for: .audio), .low)
        XCTAssertEqual(read.gracePeriodSeconds, 42)
        XCTAssertEqual(read.captureMode, .clip5)
        XCTAssertEqual(read.cameraPosition, .both)
        XCTAssertEqual(read.cameraReadiness, .batterySaver)
        XCTAssertEqual(read.deviceLabel, "Study iPhone")
        XCTAssertEqual(read.illumination, .off)
        XCTAssertFalse(read.notifyOtherDevices)
        XCTAssertEqual(read.cloudRetention, .months1)
        XCTAssertFalse(read.jammingResponse)
        XCTAssertTrue(read.clipAudio)
        XCTAssertFalse(read.cloudBackup)
        XCTAssertEqual(read.responseMode, .siren)
        XCTAssertEqual(read.alertMessage, "Hands off")
        XCTAssertTrue(read.scramblePINPad)
        XCTAssertFalse(read.requireGuidedAccess)
        XCTAssertFalse(read.sirenRampUp)
        XCTAssertTrue(read.biometricUnlock)
        func names(_ data: Data) throws -> Set<String> {
            Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        }
        XCTAssertEqual(try names(JSONEncoder().encode(read)), try names(stored), "and stored under the same names")
    }

    /// The owner chose Rear or Auto for Vision, for a phone that lies face down: the choice is still there the next time Malinois
    /// starts. Front would look at the table (BACKLOG 290, the audit's 100). Without Vision neither serves anything, and a start
    /// goes back to Front, as before.
    func testRearAndAutoAreKeptAtAStartWhileVisionIsOn() throws {
        for camera in [CameraChoice.rear, .auto] {
            for vision in [true, false] {
                let settings = AppSettings()
                settings.enabledSensors = vision ? [.motion, .camera, .vision] : [.motion, .camera]
                settings.cameraPosition = camera
                let started = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
                XCTAssertEqual(started.cameraPosition, vision ? camera : .front, "\(camera), Vision \(vision ? "on" : "off")")
            }
        }
    }

    func testLegacyCaptureModeRawValue() {
        XCTAssertEqual(CaptureMode(rawValue: "clip"), .clip3, "old '3-second clip' raw value migrates")
    }

    /// Owner ruling 2026-09-02 (with item 53): Guided Access is required by default from 1.3 —
    /// and, owner ruling 2026-09-04 (item 65, finding 6), for EXISTING installs too: 1.2 always
    /// stored the switch, off, so the new default alone never reached them. A blob without the
    /// migration marker turns the switch on once and gains the marker; a blob that carries the
    /// marker keeps whatever the owner chose after that.
    func testRequireGuidedAccessIsOnByDefaultAndMigratesExistingInstallsOnce() throws {
        XCTAssertTrue(AppSettings().requireGuidedAccess, "fresh install requires Guided Access")
        let withoutKey = Data("""
        {"enabledSensors":["motion"],"sensitivities":[],"triggerMode":"any",\
        "gracePeriodSeconds":15,"captureMode":"photo"}
        """.utf8)
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: withoutKey).requireGuidedAccess,
                      "a blob from before the key gets the new default")
        let storedOffBy12 = Data("""
        {"enabledSensors":["motion"],"sensitivities":[],"triggerMode":"any",\
        "gracePeriodSeconds":15,"captureMode":"photo","requireGuidedAccess":false}
        """.utf8)
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: storedOffBy12).requireGuidedAccess,
                      "1.2 stored the switch off without anyone choosing it — the migration turns it on")
        let optedOutAfterMigration = Data("""
        {"enabledSensors":["motion"],"sensitivities":[],"triggerMode":"any",\
        "gracePeriodSeconds":15,"captureMode":"photo","requireGuidedAccess":false,\
        "guidedAccessDefaultMigration":1}
        """.utf8)
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: optedOutAfterMigration).requireGuidedAccess,
                       "a choice made after the migration is respected")
        // An owner who turns it off keeps it off: the marker travels with the blob.
        let s = AppSettings()
        s.requireGuidedAccess = false
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertFalse(decoded.requireGuidedAccess, "the owner's own opt-out survives a save/load")
    }

    /// The migration rule itself (item 65, finding 6).
    func testMigratedRequireGuidedAccessRule() {
        XCTAssertTrue(AppSettings.migratedRequireGuidedAccess(stored: false, migration: 0), "a 1.2 'off' was never chosen")
        XCTAssertTrue(AppSettings.migratedRequireGuidedAccess(stored: nil, migration: 0))
        XCTAssertFalse(AppSettings.migratedRequireGuidedAccess(stored: false, migration: 1), "a post-migration choice stands")
        XCTAssertTrue(AppSettings.migratedRequireGuidedAccess(stored: true, migration: 1))
        XCTAssertTrue(AppSettings.migratedRequireGuidedAccess(stored: nil, migration: 1), "no value at all is the 1.3 default")
    }

    func testDecodeAppliesDefaultsForMissingNewKeys() throws {
        // Also covers backward compatibility: the JSON still carries the removed
        // `requireGuidedAccess` key, which must now be ignored rather than fail.
        let json = Data("""
        {"enabledSensors":["motion"],"sensitivities":[],"triggerMode":"any",\
        "gracePeriodSeconds":15,"captureMode":"photo","requireGuidedAccess":true}
        """.utf8)
        let d = try JSONDecoder().decode(AppSettings.self, from: json)
        XCTAssertEqual(d.illumination, .auto)
        XCTAssertTrue(d.notifyOtherDevices)
        XCTAssertEqual(d.cameraPosition, .front,
                       "the decode fallback has to agree with the initialiser's default")
        XCTAssertEqual(d.cameraReadiness, .auto, "settings saved before battery mode existed default to Auto")
        XCTAssertFalse(d.scramblePINPad, "PIN-pad scrambling is off by default and for pre-existing settings")
        XCTAssertFalse(d.biometricUnlock, "Face ID unlock decodes off for settings saved before it existed")
    }

    // MARK: - Pro gating (paywall spec)

    /// Audio is the only Pro *tripwire*; every other sensor stays free so the free tier still
    /// detects the primary threats. Pro is a pass-through.
    func testEffectiveSensorsGateOnlyProTripwires() {
        let all: Set<SensorType> = [.motion, .power, .touch, .audio, .vision]
        XCTAssertEqual(AppSettings.effectiveSensors(all, pro: true), all, "Pro keeps everything")
        XCTAssertEqual(AppSettings.effectiveSensors(all, pro: false),
                       [.motion, .power, .touch], "free drops audio and vision")
        // Motion — the primary threat — is never gated.
        XCTAssertTrue(AppSettings.effectiveSensors([.motion], pro: false).contains(.motion))
    }

    /// Drift guard. The Pro pair is declared once in `SensorType.proTripwires` and read from
    /// three unrelated places: this clamp, the Settings row, and the Test Sensors row. If the
    /// clamp and the declaration ever disagree, the failure is silent and nasty — a toggle
    /// reads ON, the sensor never runs at arm time, and a clean event log looks like proof
    /// that nothing happened. Derived from `allCases` so a newly added sensor is covered
    /// automatically rather than needing this test updated.
    func testEffectiveSensorsStripsExactlyTheDeclaredProTripwires() {
        let all = Set(SensorType.allCases).subtracting(SensorType.retiredTripwires)
        let stripped = all.subtracting(AppSettings.effectiveSensors(all, pro: false))
        XCTAssertEqual(stripped, SensorType.proTripwires,
                       "the entitlement clamp must strip exactly SensorType.proTripwires — no more, no less")
        XCTAssertEqual(AppSettings.effectiveSensors(all, pro: true), all,
                       "Pro is a pass-through regardless of what is declared Pro")
    }

    /// Multi-cam ("Both") clamps to front on the free tier; single-camera choices pass through.
    func testEffectiveCameraClampsBothToFront() {
        XCTAssertEqual(AppSettings.effectiveCamera(.both, pro: false), .front)
        XCTAssertEqual(AppSettings.effectiveCamera(.both, pro: true), .both)
        for c in [CameraChoice.front, .rear, .auto] {
            XCTAssertEqual(AppSettings.effectiveCamera(c, pro: false), c, "single-camera choices are free")
        }
    }

    /// Item 74 line 2, ruled "captions only" (owner, 2026-09-29): with Rear or Auto, a touch
    /// landing during a rear capture gets no front photo, so their captions point at Both. The
    /// Vision tripwire's hint sent a phone lying face down to Both until 1.16, where Vision
    /// watches through the front camera, at the table: since 1.16.1 it names Rear and says so
    /// (1.17's full review, full-1; BACKLOG 290), and since 1.17 it calls the row "Which camera".
    /// No em-dashes on screens.
    func testRearAndAutoCaptionsPointAtBothAndTheVisionHintAtRear() {
        for choice in [CameraChoice.rear, .auto] {
            XCTAssertTrue(choice.pickerCaption?.contains("Both uses the front and rear cameras at once") == true, "\(choice)")
        }
        XCTAssertNil(CameraChoice.front.pickerCaption)
        XCTAssertNil(CameraChoice.both.pickerCaption, "Both's caption depends on the device and stays in the view")
        XCTAssertTrue(CameraChoice.faceDownVisionHint.contains("Which camera to Rear, so that Vision watches the room."))
        XCTAssertTrue(CameraChoice.faceDownVisionHint.contains("With Both, Vision watches through the front camera"))
        XCTAssertFalse(CameraChoice.faceDownVisionHint.contains("or to Both"))
        for text in [CameraChoice.rear.pickerCaption, CameraChoice.auto.pickerCaption, CameraChoice.faceDownVisionHint] {
            XCTAssertFalse(text?.contains("\u{2014}") == true, "no em-dashes on screens")
        }
    }

    /// Longer video (5s / until-clear) clamps to the free 3s clip; photo and 3s pass through.
    func testEffectiveCaptureClampsLongerVideoToThreeSecondClip() {
        XCTAssertEqual(AppSettings.effectiveCapture(.clip5, pro: false), .clip3)
        XCTAssertEqual(AppSettings.effectiveCapture(.untilClear, pro: false), .clip3)
        XCTAssertEqual(AppSettings.effectiveCapture(.photo, pro: false), .photo, "photo is free")
        XCTAssertEqual(AppSettings.effectiveCapture(.clip3, pro: false), .clip3, "3s clip is free")
        XCTAssertEqual(AppSettings.effectiveCapture(.untilClear, pro: true), .untilClear, "Pro keeps it")
    }

    /// A free user whose only chosen tripwire is the Pro audio sensor used to have no
    /// *effective* tripwire and needed the warning. Since item 83 Touch is always on, so the
    /// free tier is never inert: audio is clamped off, Touch still counts.
    func testProAwareTripwireKeepsTouchWhenOnlyAudioChosenOnFree() {
        let s = AppSettings()
        s.enabledSensors = [.audio]
        XCTAssertTrue(s.hasActiveTripwire(pro: false), "audio is clamped off without Pro, Touch still counts")
        XCTAssertEqual(s.effectiveEnabledSensors(pro: false), [.touch])
        XCTAssertTrue(s.hasActiveTripwire(pro: true), "with Pro the audio tripwire counts too")
        s.enabledSensors = [.audio, .motion]
        XCTAssertTrue(s.hasActiveTripwire(pro: false), "motion still protects the free tier")
    }

    /// Cross-device alerts are Pro-only, whatever the saved switch says. (iCloud backup's Pro rule
    /// is the engine's `cloudAllowed`.)
    func testCrossDeviceAlertsAreProOnly() {
        let s = AppSettings()
        s.notifyOtherDevices = true
        XCTAssertFalse(s.notifyOtherDevicesEffective(pro: false), "no cross-device push on free")
        XCTAssertTrue(s.notifyOtherDevicesEffective(pro: true))
    }

    /// The 30-day trial window: open within 30 days of the start, closed after, and never
    /// active without a recorded start. A backward device clock fails toward the user.
    func testTrialWindow() {
        let start = Date()
        XCTAssertFalse(ProEntitlements.trialActive(start: nil, now: start), "no start → not in trial")
        XCTAssertTrue(ProEntitlements.trialActive(start: start, now: start.addingTimeInterval(29 * 86_400)))
        XCTAssertFalse(ProEntitlements.trialActive(start: start, now: start.addingTimeInterval(31 * 86_400)))
        // Exactly at the boundary is expired (>= 30 days).
        XCTAssertFalse(ProEntitlements.trialActive(start: start, now: start.addingTimeInterval(30 * 86_400)))
        // Clock moved earlier than the start → still active, not expired early.
        XCTAssertTrue(ProEntitlements.trialActive(start: start, now: start.addingTimeInterval(-10 * 86_400)))
    }

    /// Early-Access (BACKLOG 66): a purchase wins; a member is Pro for good, program open or
    /// closed; while the program is open anyone is; after it closes a newcomer gets the trial,
    /// then free. And 1.3 ships with the program open (owner ruling 2026-09-04).
    @MainActor
    func testResolvedStatusDuringAndAfterEarlyAccess() {
        let now = Date()
        let fresh = now.addingTimeInterval(-86_400)
        let lapsed = now.addingTimeInterval(-40 * 86_400)
        XCTAssertEqual(ProEntitlements.resolvedStatus(purchased: true, member: true, programOpen: true,
                                                      trialStart: nil, now: now), .pro)
        XCTAssertEqual(ProEntitlements.resolvedStatus(purchased: false, member: true, programOpen: false,
                                                      trialStart: lapsed, now: now), .earlyAccess,
                       "a member keeps Pro after the program closes, however old the install")
        XCTAssertEqual(ProEntitlements.resolvedStatus(purchased: false, member: false, programOpen: true,
                                                      trialStart: lapsed, now: now), .earlyAccess,
                       "while the program is open everyone has Pro — even a 1.2 install whose trial ran out")
        XCTAssertEqual(ProEntitlements.resolvedStatus(purchased: false, member: false, programOpen: false,
                                                      trialStart: fresh, now: now), .trial,
                       "after the program closes a newcomer gets the trial")
        XCTAssertEqual(ProEntitlements.resolvedStatus(purchased: false, member: false, programOpen: false,
                                                      trialStart: lapsed, now: now), .free)
        XCTAssertTrue(ProEntitlements.earlyAccessProgramOpen, "1.3 ships with Early-Access open")
        XCTAssertTrue(ProEntitlements(resolvedAs: .earlyAccess).proActive, "Early-Access is Pro for every gate")
        XCTAssertNil(ProEntitlements(resolvedAs: .earlyAccess).trialDaysRemaining, "and it has no clock")
    }

    // MARK: - Onboarding

    /// The Guided Access nudge is deliberately narrow: once, only after a session that actually
    /// ran, and never to an owner who already has Guided Access on. A security prompt shown to
    /// someone who has already done the thing is how prompts get trained into reflexive
    /// dismissal — which costs more than the nudge gains.
    func testGuidedAccessPromptFiresOnceAndNeverWhenAlreadySecured() {
        // The case it exists for: a completed session with Guided Access off.
        XCTAssertTrue(OnboardingState.shouldPromptForGuidedAccess(
            completedASession: true, guidedAccessOn: false, alreadySeen: false))

        // Already using Guided Access → never nag.
        XCTAssertFalse(OnboardingState.shouldPromptForGuidedAccess(
            completedASession: true, guidedAccessOn: true, alreadySeen: false),
                       "an owner who already enabled Guided Access must not be told they're unprotected")

        // Shown before → once only.
        XCTAssertFalse(OnboardingState.shouldPromptForGuidedAccess(
            completedASession: true, guidedAccessOn: false, alreadySeen: true))

        // Arming cancelled before the watch went live is not a completed session, so the prompt
        // must not fire off the back of it.
        XCTAssertFalse(OnboardingState.shouldPromptForGuidedAccess(
            completedASession: false, guidedAccessOn: false, alreadySeen: false))
    }

    // MARK: - The launch window before entitlement is known

    /// Reported from TestFlight 2026-08-26: opening the app flashed "Pro trial ended" with a
    /// $9.99 upsell before settling on the trial that was still active. `status` starts `.free`
    /// — the right default for capability, since nothing should unlock before entitlement is
    /// proven — but read as messaging it says "this owner has no entitlement" during every
    /// launch's StoreKit round trip.
    func testTrialEndedStaysQuietUntilEntitlementIsActuallyKnown() {
        XCTAssertFalse(ProEntitlements.trialHasEnded(status: .free, hasTrialStart: true,
                                                     hasResolved: false),
                       "an unchecked entitlement must never announce a downgrade")
        XCTAssertTrue(ProEntitlements.trialHasEnded(status: .free, hasTrialStart: true,
                                                    hasResolved: true),
                      "once resolved, a free status with a recorded start is a used-up trial")
    }

    func testAnActiveTrialOrPurchaseNeverReportsTheTrialEnded() {
        XCTAssertFalse(ProEntitlements.trialHasEnded(status: .trial, hasTrialStart: true,
                                                     hasResolved: true))
        XCTAssertFalse(ProEntitlements.trialHasEnded(status: .pro, hasTrialStart: true,
                                                     hasResolved: true))
        XCTAssertFalse(ProEntitlements.trialHasEnded(status: .free, hasTrialStart: false,
                                                     hasResolved: true),
                       "no recorded start means the trial was never begun, not that it lapsed")
    }

    /// ADR 0012 (owner ruling 2026-09-05): Front is the default — it faces whoever handles the
    /// phone — and Rear/Auto serve the Vision tripwire's watching-the-room setup, so they are
    /// kept only while Vision is on and clamp to Front otherwise; Both keeps the front lens.
    func testCameraDefaultsToFrontAndRearOrAutoNeedVision() {
        XCTAssertEqual(AppSettings().cameraPosition, .front)
        XCTAssertEqual(AppSettings.cameraChoice(.auto, visionOn: false), .front)
        XCTAssertEqual(AppSettings.cameraChoice(.rear, visionOn: false), .front)
        XCTAssertEqual(AppSettings.cameraChoice(.auto, visionOn: true), .auto)
        XCTAssertEqual(AppSettings.cameraChoice(.both, visionOn: false), .both, "Both includes the front lens; not gated")
        XCTAssertEqual(AppSettings.effectiveCamera(.rear, pro: true, visionOn: false), .front)
        XCTAssertEqual(AppSettings.effectiveCamera(.rear, pro: true, visionOn: true), .rear)
    }

    // MARK: - A corrupt settings blob must not silently reset everything (review finding 16)

    /// One malformed or wrongly-typed field made the whole decode throw, and every unrelated
    /// setting reverted with it — Guided Access enforcement, PIN-pad scrambling, which tripwires
    /// are on, the response mode. All of those default to the *less* protective value, so a
    /// silent reset quietly reduces protection, which is the one thing this app's settings must
    /// never do without saying so.
    @MainActor   // `AppSettings.load()` runs on the main actor since 1.8.1 (ADR 0055)
    func testACorruptSettingsBlobIsPreservedAndAnnounced() throws {
        let key = "com.malinois.settings"
        let saved = UserDefaults.standard.data(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
            UserDefaults.standard.removeObject(forKey: AppSettings.resetPendingKey)   // the reset's owed record
        }

        let blob = Data("{\"gracePeriodSeconds\":\"not a number\"}".utf8)
        UserDefaults.standard.set(blob, forKey: key)
        let loaded = AppSettings.load()

        XCTAssertTrue(AppSettings.loadWasReset, "the owner has to be told their settings went back to defaults")
        XCTAssertEqual(loaded.gracePeriodSeconds, AppSettings().gracePeriodSeconds)
        // Since Codex's review of 1.8 (V1) the reset's settings are stored at once in place of the unreadable
        // blob, which is set aside first: the blob is not left to be written over, and a relaunch reads the reset.
        let stored = try XCTUnwrap(UserDefaults.standard.data(forKey: key), "the reset's settings are stored at once")
        XCTAssertNotEqual(stored, blob, "the unreadable blob is not left in place")
        XCTAssertNoThrow(try JSONDecoder().decode(AppSettings.self, from: stored), "what is stored now decodes")

        let stashed = UserDefaults.standard.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(key + ".corrupt-") }
        XCTAssertFalse(stashed.isEmpty, "and it is preserved, in case the bytes are recoverable by hand")
        XCTAssertTrue(stashed.contains { UserDefaults.standard.data(forKey: $0) == blob }, "the stash holds the original bytes")
        stashed.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    /// Item 220's defect 4, the settings' half (a subagent's second path inventory, 2026-11-10; the fix's own inventory
    /// had left it, counting only two launches in one second). The unreadable settings are stashed under a key with the
    /// whole second, and a stash of that second still kept was stored over: the earlier bytes were gone, and nothing
    /// said so. It takes the clock set back to the second of a kept stash, or two unreadable blobs in one second. Each
    /// is now kept under a key of its own.
    ///
    /// Two stashes are put there first, of this second and the next (the test cannot know the second the load reads),
    /// and no more: Malinois keeps the newest three stashes and reaps the rest as a load ends, so with more than two the
    /// reaping decides the test. As first written this test put six, and failed the same way with the fix and without
    /// it (chain i's green run, 2026-11-10). That it fails without the fix is shown by the fix's undo check.
    @MainActor
    func testAStashOfTheSameSecondIsNotStoredOver() throws {
        let key = "com.malinois.settings"
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: key)
        func stashes() -> [String] { defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(key + ".corrupt-") } }
        defer {
            if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
            defaults.removeObject(forKey: AppSettings.resetPendingKey)
            stashes().forEach { defaults.removeObject(forKey: $0) }
        }
        stashes().forEach { defaults.removeObject(forKey: $0) }   // any an earlier test left would count toward the three kept
        let now = Int(Date().timeIntervalSince1970)
        let taken = [now, now + 1].map { "\(key).corrupt-\($0)" }
        let earlier = Data("an earlier stash".utf8)
        taken.forEach { defaults.set(earlier, forKey: $0) }
        let blob = Data("{\"gracePeriodSeconds\":\"not a number\"}".utf8)
        defaults.set(blob, forKey: key)

        _ = AppSettings.load()
        for stash in taken {
            XCTAssertEqual(defaults.data(forKey: stash), earlier, "the earlier stashes are as they were")
        }
        let new = stashes().filter { !taken.contains($0) }
        XCTAssertEqual(new.count, 1, "one more stash: \(stashes().sorted())")
        XCTAssertEqual(new.first.flatMap { defaults.data(forKey: $0) }, blob, "the unreadable settings as they were")
        XCTAssertEqual(new.first?.hasSuffix("-2"), true, "under its second's key, with a number after it: \(new)")
    }

    /// The key a stash takes: the plain one, with its seconds, while no key of that second is taken; then "-2", "-3" and
    /// so on, the number after the last one taken (item 226's Codex-6; the first one free, until then: a test below has
    /// the difference); the plain one again when the last try is taken. Its time still reads from it, for the reaping
    /// of old stashes. Written with item 220's fix, for its undo check.
    func testAStashTakesThePlainKeyThenTheNumberAfterTheLastTaken() {
        let at = Date(timeIntervalSince1970: 1_762_520_000)
        func key(taking: Set<String>, tries: Int = 100) -> String {
            AppSettings.stashKey(now: at, tries: tries) { taking.contains($0) }
        }
        let plain = "com.malinois.settings.corrupt-1762520000", second = plain + "-2"
        XCTAssertEqual(key(taking: []), plain)
        XCTAssertEqual(key(taking: [plain]), second)
        XCTAssertEqual(key(taking: [plain, second]), plain + "-3")
        XCTAssertEqual(key(taking: [plain, second], tries: 2), plain, "every try taken: the plain key")
        XCTAssertEqual(EventStore.corruptArtifactDate(second), at, "the key still gives its time")
    }

    /// Of two stashes of one second the later is the newer one. When the newest three are kept, it is the earlier of the
    /// two that is reaped, in whatever order they are found. The reaping went by the time in the key alone, so which of
    /// the two it took was a matter of the order it met them in, and it could be the one just made (found while
    /// correcting the test above, chain i, 2026-11-10; tried on the Mac with the app's own function). Written before the
    /// fix, red at that commit.
    func testOfTwoStashesOfOneSecondTheEarlierIsReapedFirst() {
        let now = Date(timeIntervalSince1970: 1_762_600_000)
        let plain = "com.malinois.settings.corrupt-1762520000", later = plain + "-2"
        let newer = ["com.malinois.settings.corrupt-1762530000", "com.malinois.settings.corrupt-1762540000"]
        func reaped(_ names: [String]) -> [String] {
            let stamps: [(name: String, date: Date)] = names.compactMap { name in
                EventStore.corruptArtifactDate(name).map { (name, $0) }
            }
            return EventStore.reapableCorruptArtifacts(stamps: stamps, now: now)
        }
        XCTAssertEqual(reaped(newer + [plain, later]), [plain], "the earlier one found first")
        XCTAssertEqual(reaped(newer + [later, plain]), [plain], "the later one found first")
        XCTAssertEqual(reaped([later, plain] + newer), [plain], "the pair found before the newer ones")
    }

    /// Codex's look at 1.12's three rounds of fixes (BACKLOG item 226's Codex-6; the owner, 2026-11-10: "yes, it is"): a
    /// key freed below the others of its second is not given again. The key was the first one free, while the reaping
    /// takes the number after the seconds as the order of making: once the plain key of a second had been reaped, the
    /// next stash of that second took it again and counted as the oldest. Written before the fix, red at that commit.
    func testAStashKeyFreedBelowTheOthersOfItsSecondIsNotGivenAgain() {
        let at = Date(timeIntervalSince1970: 1_762_520_000)
        func key(taking: Set<String>, tries: Int = 100) -> String {
            AppSettings.stashKey(now: at, tries: tries) { taking.contains($0) }
        }
        let plain = "com.malinois.settings.corrupt-1762520000"
        XCTAssertEqual(key(taking: [plain + "-2", plain + "-3", plain + "-4"]), plain + "-5", "after the last one taken")
        XCTAssertEqual(key(taking: [plain, plain + "-3"]), plain + "-4", "a free key between two taken is passed over too")
        XCTAssertEqual(key(taking: [plain + "-2"], tries: 2), plain, "the last try taken: the plain key, as before")
    }

    /// The naming and the reaping together, as a load has them: six loads of unreadable settings in one second, each
    /// stashed and the reaping then run, and each load's bytes are there when it ends. Each half passed its own test
    /// while the fifth stash of a second was reaped as it was made (Codex-6): the fourth load's reaping frees the plain
    /// key, and the fifth took it. Written before the fix, red at that commit.
    func testEachStashOfOneSecondOutlivesTheReapingThatFollowsIt() {
        let at = Date(timeIntervalSince1970: 1_762_520_000)
        var kept: [String: Int] = [:]
        for load in 1...6 {
            let key = AppSettings.stashKey(now: at) { kept[$0] != nil }
            kept[key] = load
            let stamps: [(name: String, date: Date)] = kept.keys.compactMap { name in
                EventStore.corruptArtifactDate(name).map { (name, $0) }
            }
            for reaped in EventStore.reapableCorruptArtifacts(stamps: stamps, now: at) { kept[reaped] = nil }
            XCTAssertEqual(kept[key], load, "load \(load)'s stash, \(key), is there when the load ends: \(kept.keys.sorted())")
            XCTAssertEqual(kept.count, min(load, 3), "the newest three are kept")
        }
        XCTAssertEqual(kept.values.sorted(), [4, 5, 6], "and they are the last three made")
    }

    /// The same through a real load. Three stashes of this second are put there as a fourth load's reaping leaves them
    /// ("-2", "-3" and "-4", the plain key free again), then unreadable settings are loaded: their stash is kept, under
    /// the key after the last. The test cannot hold the clock: a load that falls into a later second than the stashes
    /// put there shows nothing either way, and is tried again. Written before the fix, red at that commit.
    @MainActor
    func testALoadInASecondWhoseFirstStashWasReapedKeepsItsBytes() throws {
        let key = "com.malinois.settings"
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: key)
        func stashes() -> [String] { defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(key + ".corrupt-") } }
        defer {
            if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
            defaults.removeObject(forKey: AppSettings.resetPendingKey)
            stashes().forEach { defaults.removeObject(forKey: $0) }
        }
        let blob = Data("{\"gracePeriodSeconds\":\"not a number\"}".utf8)
        for _ in 1...5 {
            stashes().forEach { defaults.removeObject(forKey: $0) }
            let plain = "\(key).corrupt-\(Int(Date().timeIntervalSince1970))"
            for number in 2...4 { defaults.set(Data("an earlier stash".utf8), forKey: "\(plain)-\(number)") }
            defaults.set(blob, forKey: key)

            _ = AppSettings.load()
            let withTheBlob = stashes().filter { defaults.data(forKey: $0) == blob }
            if withTheBlob.contains(where: { !$0.hasPrefix(plain) }) { continue }   // a later second: nothing shown
            XCTAssertEqual(withTheBlob, [plain + "-5"], "the unreadable settings are kept, after the last: \(stashes().sorted())")
            XCTAssertEqual(stashes().sorted(), [plain + "-3", plain + "-4", plain + "-5"], "the newest three of the second")
            return
        }
        XCTFail("five loads each fell into a later second than the stashes put there for them")
    }

    // MARK: - Cloud retention policy (32.R2)

    /// A new install starts at Keep forever (ADR 0114); settings saved before the policy existed decode to that version's
    /// default, 12 months. An unknown future case degrades to Keep forever instead of resetting everything (item 224's
    /// point 3, Item224FailureNoticeTests).
    func testCloudRetentionDefaultsAndRoundTrip() throws {
        let fresh = AppSettings()
        XCTAssertEqual(fresh.cloudRetention, .forever, "a new install deletes nothing until a period is chosen")

        // Round trip preserves an explicit choice.
        fresh.cloudRetention = .manual
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(fresh))
        XCTAssertEqual(decoded.cloudRetention, .manual)

        // A blob with no cloudRetention key (pre-1.2) decodes to the default.
        // Force cast: deserializing JSONEncoder's own output of a struct, which is
        // always a dictionary — and in a test, a crash is a failure like any other.
        var dict = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(fresh)) as! [String: Any] // swiftlint:disable:this force_cast
        dict.removeValue(forKey: "cloudRetention")
        let legacy = try JSONSerialization.data(withJSONObject: dict)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: legacy).cloudRetention,
                       .months12)
    }

    /// Seventh-review #6, the settings half: corrupt-load stashes accumulated in
    /// UserDefaults forever. load() now reaps aged ones through the shared tombstone rule.
    @MainActor   // `AppSettings.load()` runs on the main actor since 1.8.1 (ADR 0055)
    func testLoadReapsAgedCorruptStashes() {
        let defaults = UserDefaults.standard
        let prefix = "com.malinois.settings.corrupt-"
        let ancient = prefix + "1000000000"                          // 2001 - long past the month
        let freshStamp = Int(Date().timeIntervalSince1970) - 60      // a minute ago
        let fresh = prefix + String(freshStamp)
        defaults.set(Data([1]), forKey: ancient)
        defaults.set(Data([2]), forKey: fresh)
        defer { defaults.removeObject(forKey: fresh) }

        _ = AppSettings.load()

        XCTAssertNil(defaults.object(forKey: ancient), "the aged stash is reaped at load")
        XCTAssertNotNil(defaults.object(forKey: fresh), "a recent stash survives - the owner gets a month")
    }
}
