//
//  ArmCheck.swift
//  MALINOIS
//
//  The arm check (ADR 0101; BACKLOG item 248's round l; the owner, 2026-11-20: "a, a, a, wording approved"): one list
//  on the arming screens of what won't work in the armed session about to start, problems first.
//

import AVFoundation
import Foundation

/// What the arming screens say won't work in the armed session about to start (ADR 0101): an event log that can't be
/// saved in red, the rest in orange, and in grey what is no fault: the siren with Alarm on suspected attack on, and one line on
/// Camera, on Vision's camera or on Sound in a noise that persists. A pure function of what the phone knows at the arm, tested
/// state by state. Lines that Home shows too keep Home's words; the new ones are the owner's (N1 to N13, approved 2026-11-20).
enum ArmCheck {

    /// A line's weight: red asks again at Start countdown ("Arm anyway"), orange only warns, grey only says.
    enum Level: Int, Comparable, Sendable {
        case red, orange, grey
        static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// One line of the list. `title` is set only for the camera permission's line, which keeps its box's title.
    struct Line: Equatable, Identifiable, Sendable {
        let level: Level
        let text: String
        let systemImage: String
        let title: String?
        var id: String { text }

        init(_ level: Level, _ text: String, systemImage: String, title: String? = nil) {
            self.level = level
            self.text = text
            self.systemImage = systemImage
            self.title = title
        }
    }

    /// What the check reads, as `MonitoringEngine.armCheckInput` gathers it. The defaults are a phone with nothing to
    /// warn about: Pro, iCloud verified and reachable, backup and alerts on, online, Siren mode with the alarm on.
    struct Input: Equatable, Sendable {
        /// `EventStore.loadFailed`: the log could be neither read nor set aside.
        var logUnreadable = false
        /// `EventStore.persistDegraded`: the log's writes fail.
        var logNotSaving = false
        /// `EventStore.journalDegraded`: the journal's appends fail.
        var journalFailing = false
        /// The free storage read at the ARM tap; nil when it was not read or the look failed.
        var freeStorageBytes: Int64?
        /// `AppSettings.loadWasReset`: the settings could not be read and were reset, and the owner has not been in Settings since.
        var settingsWereReset = false
        var pro = true
        var backupOn = true
        /// Cross-device alerts (`AppSettings.notifyOtherDevices`).
        var alertsOn = true
        /// A build with no iCloud container (the Simulator): Home says so, and no iCloud line applies.
        var cloudUnavailable = false
        /// `CloudEnrollment.verified`.
        var verified = true
        /// `CloudEnrollment.isDamaged`: the verification record cannot be read, so Verify iCloud access is greyed out.
        var enrollmentDamaged = false
        /// `MonitoringEngine.anotherAccountSignedIn`: another iCloud account than the verified one.
        var anotherAccount = false
        /// `CloudEnrollment.newEventsBindToVerifiedAccount`: new events wait for the verified account.
        var newEventsBound = true
        /// iCloud's answer that there is no account to use, or an error (`accountUnavailable(_:)`).
        var accountUnavailable = false
        /// iCloud refused an upload, and nothing has gone through since, or a photo or clip of an event still waiting
        /// (`MonitoringEngine.cloudRefusalShown`; BACKLOG 265's group 3, part 1).
        var uploadRefused = false
        /// The refusal shown names a full iCloud: the refusal slot's only, never a refused file's
        /// (`MonitoringEngine.cloudRefusalNamesFullICloud`; RULED 7 C).
        var refusedForQuota = false
        /// The arm's alert setup did not finish (`MonitoringEngine.alertSetupOwed`, ADR 0100's decision 3).
        var alertSetupOwed = false
        var online = true
        /// Alarm on suspected attack (`AppSettings.jammingResponse`).
        var alarmOn = true
        var mode: ResponseMode = .siren
        /// `MonitoringEngine.sirenVolumeLow`.
        var volumeLow = false
        var cameraNotice: String?
        var audioNotice: String?
        /// iOS cannot show the camera permission while Guided Access is on (item 69): the owner's own ARM tap's question
        /// was stopped (BACKLOG 265's group 6, part 1 (c)).
        var cameraAskBlocked = false
        /// The same for the microphone, with what needs it (part 1 (c)).
        var micAskBlocked: MicClause?
        /// The camera the armed session needs, unanswered; the microphone, with what needs it (part 1 (d)).
        var cameraUnanswered = false
        var micUnanswered: MicClause?
        /// Guided Access is on now: a box asks to end it only then; with it ended, the unanswered line with the screen's
        /// step instead (the end look's astra-3).
        var guidedAccessOn = true
        /// The screen the list is drawn on, for the step its unanswered lines give (part 1 (d)).
        var permissionScreen: PermissionScreen = .ownArm
        /// The Guided Access requirement was lifted for this arm, or the arm is the automatic re-arm after an
        /// interruption, and Guided Access is off.
        var unconfined = false
        /// The no-passcode warning, when the phone has no device passcode.
        var noPasscodeWarning: String?
        /// The owner's ARM tap's iCloud checks (the test save and the alert setup) have not all answered (BACKLOG 276's
        /// mythos-16; `MonitoringEngine.iCloudCheckingAtArm`).
        var iCloudChecking = false
        /// The battery at 20% or less and not charging, as iOS reports it, by the rule of the log's 20% entry (mythos-18).
        var batteryLow = false
        /// iCloud's account status ended in an error, not a confirmed absence (`accountUnavailable` is true for it too).
        var accountStatusError = false
        /// Vision on and Pro's, as the arm would run it (`AppSettings.effectiveEnabledSensors`), and what decides whether
        /// it monitors: the Camera switch, the camera's readiness, the charger, and whether its frame tap came up at the
        /// arm's warm-up (`MonitoringEngine.visionTapUnavailable`): the tap's connection, read as the camera's setup
        /// commits, before any frame flows, so a tap that came up and gives Vision no frame is not seen here (BACKLOG
        /// 265's group 3, RULED 36 a). The defaults monitor (item 258's Codex-1, mythos-5).
        var visionOn = false
        var cameraOn = true
        /// Device motion, as the arm would run it (field-6; BACKLOG 290).
        var motionOn = true
        /// Sound, as the arm would run it (Pro's; ADR 0127).
        var soundOn = false
        /// Why Device motion, on, can't trip: `MonitoringEngine.motionSilence` (BACKLOG 290).
        var motionSilence: MotionMonitor.Silence?
        /// VoiceOver and AssistiveTouch are on, as iOS says (full-12, full-85; `MonitoringEngine.assistiveFeatures`).
        var voiceOverOn = false
        var assistiveTouchOn = false
        /// Malinois may use the camera (`AVAuthorizationStatus.authorized`): denied, restricted, or not yet asked because
        /// iOS cannot ask under Guided Access, Vision gets no frames (item 258's round u).
        var cameraAllowed = true
        var cameraReadiness: CameraReadiness = .instant
        var charging = true
        var visionFramesUnavailable = false
        /// Which camera, as the arm would use it (`AppSettings.effectiveCameraPosition`): Vision watches through it.
        var visionLens: CameraChoice = .front
    }

    // MARK: - The words (N1 to N13; the owner, 2026-11-20: "wording approved")

    /// N1, reworded (BACKLOG 273 (3); the owner, 2026-12-11: "wording approved").
    static let heading = "Check before you arm"
    static let nothingToFix = "Nothing to fix."
    static let armAnywayTitle = "The event log can't be saved"
    /// Since 1.17 with what goes with the events (full-207; the owner, 2026-12-22: "8 approved").
    static let armAnywayMessage = "Events from this armed session may not be saved on this iPhone, and no photo or clip will be kept."
    static let armAnywayButton = "Arm anyway"
    static let lowStorageLine = "Less than 1 GB of storage is free. If it fills up while armed, new events, photos and "
        + "clips can't be saved."
    static let iCloudNotVerifiedLine = "iCloud access isn't verified on this iPhone, so nothing from this armed session "
        + "will upload or alert your other devices through iCloud. Verify it in Settings before you leave."
    static let backupOffNoAlertsLine = "Your other devices aren't alerted through iCloud while backup is off."
    static let iCloudUnavailableLine = "iCloud isn't available on this iPhone right now, so evidence stays here and your "
        + "other devices aren't alerted through iCloud until it is."
    /// No iCloud account on an installation never verified: what it records stays on this iPhone for good, so no wait
    /// that ends (gpt-6.2-astra-m.4; the owner, 2026-11-20: "wording approved").
    static let iCloudUnavailableUnverifiedLine = "iCloud isn't available on this iPhone and its access isn't verified, "
        + "so nothing from this armed session will upload or alert your other devices through iCloud."
    static let iCloudFullLine = "Your iCloud storage is full, so new evidence stays on this iPhone and your other devices "
        + "aren't alerted through iCloud. Free up iCloud storage before you leave."
    static let alertsOffLine = "Cross-device alerts are off, so your other devices won't be told of a tamper."
    static let alertSetupOwedLine = "Alerts to your other devices through iCloud aren't set up yet. Malinois tries again "
        + "every five minutes while armed."
    static let noNetworkUploadsLine = "No network right now: uploads and alerts through iCloud wait until there is one."
    /// N10 with Cross-device alerts off: no alert waits (GPT-6-m2.10; the owner, 2026-11-20: "wording approved").
    static let noNetworkUploadsOnlyLine = "No network right now: uploads wait until there is one."
    static let noNetworkAlarmLine = "The alarm on signal loss starts once this iPhone has had a network while armed."

    // Feature 5's words (BACKLOG 276's mythos-16, -18 and -19; the owner, 2026-12-15: "words approved").
    /// In place of "Nothing to fix." on the first screen, and on the countdown's list, while the owner's ARM tap's iCloud
    /// checks are out; the words of Home's iCloud row while iOS answers.
    static let iCloudCheckingLine = "Checking iCloud…"
    /// The owner's words, 2026-12-22 ("Approve all"; BACKLOG 290's number 24): "Verify it in Settings" sent everything to that account.
    static let anotherAccountLine = "This iPhone is signed in to another iCloud account than the one you verified, so nothing from "
        + "this armed session will upload or alert your other devices through iCloud."
    static let lowBatteryLine = "The battery is at 20% or less and not charging. Plug in this iPhone, or it may shut down "
        + "while armed."
    // The second round's (BACKLOG 290; the owner, 2026-12-22: "Approve all"): what is off, and so leaves less behind.
    static let motionOffLine = "Device motion is off, so lifting or moving this iPhone may leave no record."
    // Device motion on, and no readings (BACKLOG 290; the owner, 2026-12-22: "approve all eleven texts").
    static let motionReadingsLine = "Device motion gets no readings, so it can't trip."
    static let motionNotAllowedLine = "Malinois isn't allowed to read motion data, so Device motion can't trip."
    static let motionNoSensorLine = "Device motion isn't available on this device, so it can't trip."
    static let cameraOffLine = "Camera is off, so no photo or clip will be captured."
    static let voiceOverLine = "VoiceOver is on, so a touch on the armed screen may leave no record, and holding it for 5 seconds "
        + "may not open the PIN screen."
    /// iOS says it only under Guided Access, where iOS Settings can't be reached: hence the last sentence.
    static let assistiveTouchLine = "AssistiveTouch is on. Its button stays on the armed screen, and anyone can lock this iPhone "
        + "with it, which pauses monitoring. To turn it off, end Guided Access and go to iOS Settings → Accessibility → Touch."
    /// In Alert and Stealth with Alarm on suspected attack on: what can sound the siren on this phone, in words true
    /// without exact timings, which SECURITY.md gives in full (BACKLOG 276's mythos-8, route (b), and its end look's round;
    /// the owner, 2026-12-15: "yes, words approved").
    static let sirenInEveryModeLine = "In this mode too, the siren can sound (Alarm on suspected attack) once this iPhone has "
        + "had a network while armed: when the network stays gone, or when a trip is handled with the network gone. "
        + networkAlarmsEnd
    /// How long the network's alarm lasts and what starts it again, after either line (BACKLOG 290; approved 2026-12-21).
    static let networkAlarmsEnd = "It stops after two minutes, at your PIN, or when a lost network returns; another trip can start it again."
    /// In Siren mode with it on, whatever the tier (gpt6.3-astra-f4w6): a lost network alone can sound the siren there,
    /// at full volume and for two minutes at most, which a trip's siren does not wait for. Reworded in the
    /// follow-up look's last round so that no trip is promised that alarm (f4x1; the owner, 2026-12-15: "A, and i, as you
    /// recommend, except put the setting name in quotes"): a trip under 2 seconds of loss gets the ordinary alarm.
    static let sirenModeLine = "With “Alarm on suspected attack” on, losing the network can also sound the siren, with or "
        + "without a trip, once this iPhone has had a network while armed. That alarm starts at full volume. " + networkAlarmsEnd
    /// After either, on Pro with backup on in a build with iCloud: what a failed send adds, the account's check among it (f4w4; the later retry of
    /// f4w5 starts no alarm since BACKLOG 290).
    static let sirenOnAFailedSendSentence = "A network failure while sending a trip to iCloud can sound it too, a check of your iCloud "
        + "account included."

    // Round t's words, W1 to W3 (BACKLOG item 258; the owner, 2026-11-23: "wording approved, except change "Vision won't
    // watch" to "vision won't monitor""); when Vision's frames did not come up, the countdown's own sentence
    // (`ArmingView.visionUnavailableNote`).
    static let visionCameraOffLine = "Camera is off, so Vision won't monitor this armed session. Turn Camera on in Settings "
        + "to use it."
    static let visionOnBatteryLine = "This iPhone is on battery, so Vision won't monitor until it's plugged in (Battery mode "
        + "Auto). Choose Instant to keep Vision monitoring on battery."
    static let visionBatterySaverLine = "Battery mode is Battery saver, so Vision won't monitor. Choose Auto or Instant in "
        + "Settings to use it."
    // Round u's W1 (BACKLOG item 258; the owner, 2026-11-24: "wording approved"): below the camera's own line, which
    // says how to allow it.
    static let visionCameraNotAllowedLine = "Malinois isn't allowed to use the camera, so Vision won't monitor this "
        + "armed session."

    // Which camera Vision watches through, in grey (the developer, 2026-12-23; BACKLOG 290). With Both it is the front one.
    static let visionThroughTheFrontLine = "Vision watches through the front camera. With this iPhone face down, it sees only the table."
    static let visionThroughTheRearLine = "Vision watches through the rear camera."
    static let visionThroughAutosCameraLine = "Vision watches through the front camera, or through the rear one while this iPhone lies face down."

    // What Sound misses in a noise that persists, in grey (approved by the developer, 2026-12-24; ADR 0127).
    static let persistentNoiseLine = "During a persistent noise, Sound can't hear quieter ones. With Vision on, the camera still watches."

    // Words already on the arming screens, kept as they were (the owner's earlier approvals).
    static let lowVolumeLine = "Media volume is low - turn it up now so the siren is audible (it can't override the "
        + "volume buttons)."
    static let cameraAskTitle = "Allow the camera first"

    /// The screens a permission's line is drawn on, each with the step it allows (BACKLOG 265's group 6, part 1 (d)):
    /// Home; the owner's own arm's first screen and countdown; an automatic re-arm's countdown; and "Calibrating
    /// sensors…" with the Calibrated card. The armed screen draws none.
    enum PermissionScreen: Equatable, Sendable { case home, ownArm, reArmCountdown, calibration }

    /// The step `screen` allows for a permission iOS has not been asked about (W5's and W6's endings).
    static func permissionStep(on screen: PermissionScreen) -> String {
        switch screen {
        case .home: return "To allow it, tap ARM with Guided Access off."
        case .ownArm: return "To allow it, tap Cancel, end Guided Access if it's on, and tap ARM again."
        case .reArmCountdown: return "To allow it, tap Cancel and enter your PIN, then tap ARM with Guided Access off."
        case .calibration: return "To allow it, once armed, disarm, then tap ARM with Guided Access off."
        }
    }

    /// W5, the camera unanswered, with `screen`'s step.
    static func unansweredCameraLine(on screen: PermissionScreen) -> String {
        "The camera hasn't been allowed yet, so no photo or clip can be captured. " + permissionStep(on: screen)
    }

    /// W6, the microphone unanswered, saying what needs it, with `screen`'s step.
    static func unansweredMicLine(_ clause: MicClause, on screen: PermissionScreen) -> String {
        "Microphone access hasn't been allowed yet, so \(clause.words). " + permissionStep(on: screen)
    }

    /// W4: the camera's box, which states only the camera's effect and names the Home button an iPhone SE triple-clicks
    /// (part 1 (c)).
    static let cameraAskLine = "iOS can't show the camera permission while Guided Access is on, so no photo or clip can "
        + "be captured yet. Tap Cancel, end Guided Access (triple-click the side (or Home) button), tap ARM again and "
        + "allow the camera, then start Guided Access."
    /// W3: the microphone's box, with what needs it.
    static let micAskTitle = "Allow the microphone first"
    static func micAskLine(_ clause: MicClause) -> String {
        "iOS can't show the microphone permission while Guided Access is on, so \(clause.words) yet. Tap Cancel, end "
            + "Guided Access (triple-click the side (or Home) button), tap ARM again and allow the microphone, then start "
            + "Guided Access."
    }

    /// Under this many bytes free, as iOS counts storage (1 GB), the list warns (the owner's choice 2 (a)).
    static let lowStorageThreshold: Int64 = 1_000_000_000

    // MARK: - The rules

    /// The list, red first, then orange, then grey. Each iCloud line applies on Pro with backup on, in a build with
    /// iCloud; the free tier and backup off have lines of their own. An alert setup that did not finish is said only
    /// when no other line says why the other devices are not alerted. Last, with Alarm on suspected attack on, the
    /// alarm's line in every mode, beside any warning (gpt6.3-astra-f4w6, f4w11).
    @MainActor
    static func lines(_ input: Input) -> [Line] {
        var lines = storeLines(input) + iCloudLines(input) + networkAndSirenLines(input) + deviceLines(input)
        // Grey: events and alerts still come without the camera. With Vision on, its own orange line says it (field-6).
        if !input.cameraOn && !input.visionOn { lines.append(Line(.grey, cameraOffLine, systemImage: "video.slash")) }
        if let text = visionLensLine(input) { lines.append(Line(.grey, text, systemImage: SensorType.vision.iconName)) }
        if showsThePersistentNoiseLine(input) { lines.append(Line(.grey, persistentNoiseLine, systemImage: SensorType.audio.iconName)) }
        if input.alarmOn {   // grey: the alarm sounds the siren in every mode, for its own causes (BACKLOG 276's mythos-8)
            let own = input.mode == .siren ? sirenModeLine : sirenInEveryModeLine
            let failedSend = input.pro && input.backupOn && !input.cloudUnavailable
            lines.append(Line(.grey, failedSend ? own + " " + sirenOnAFailedSendSentence : own, systemImage: "speaker.wave.2"))
        }
        return lines
    }

    /// Red, an event log that can't be saved, in Home's words (only these ask "Arm anyway"); then this phone's storage,
    /// journal and settings.
    @MainActor
    private static func storeLines(_ input: Input) -> [Line] {
        let log = "externaldrive.badge.exclamationmark"
        var lines: [Line] = []
        if input.logUnreadable { lines.append(Line(.red, HomeView.logUnreadableNotice, systemImage: log)) }
        if input.logNotSaving { lines.append(Line(.red, HomeView.logNotice, systemImage: log)) }
        if storageIsLow(input.freeStorageBytes) { lines.append(Line(.orange, lowStorageLine, systemImage: "internaldrive")) }
        if input.journalFailing && !input.logNotSaving { lines.append(Line(.orange, HomeView.journalNotice, systemImage: log)) }
        if input.settingsWereReset {
            lines.append(Line(.orange, HomeView.settingsResetNotice, systemImage: "gear.badge.xmark"))
        }
        return lines
    }

    /// Whether what is recorded now stays on this iPhone for good: an installation not verified, whose new events do not
    /// wait for a verified account (N4's condition; `CloudEnrollment.newEventsBindToVerifiedAccount`).
    static func staysOnThisPhone(_ input: Input) -> Bool { !input.verified && !input.newEventsBound }

    /// What such an installation is told: that another account is signed in, or that none is verified (BACKLOG 290's number 24).
    static func notVerifiedLine(_ input: Input) -> String { input.anotherAccount ? anotherAccountLine : iCloudNotVerifiedLine }

    /// iCloud, backup and the other devices' alerts.
    @MainActor
    private static func iCloudLines(_ input: Input) -> [Line] {
        let cloud = "icloud.slash"
        let iCloud = input.pro && input.backupOn && !input.cloudUnavailable
        let unavailable = iCloud && input.accountUnavailable
        let unverified = iCloud && !unavailable && staysOnThisPhone(input)
        let fullICloud = iCloud && input.uploadRefused && input.refusedForQuota
        var lines: [Line] = []
        if !input.pro {
            lines.append(Line(.orange, ArmingView.freeTierNotice, systemImage: cloud))
        } else if !input.backupOn {   // the backup line in its words, then what it stops (N5)
            lines.append(Line(.orange, MonitoringEngine.backupOffNotice, systemImage: cloud))
            if input.alertsOn { lines.append(Line(.orange, backupOffNoAlertsLine, systemImage: "bell.slash")) }
        }
        if unavailable {   // with no verification, nothing waits for iCloud: the owner's line (gpt-6.2-astra-m.4)
            lines.append(Line(.orange, staysOnThisPhone(input) ? iCloudUnavailableUnverifiedLine : iCloudUnavailableLine,
                              systemImage: cloud))
        }
        if unverified {   // a damaged record greys out the button the unverified line points to (ADR 0113)
            lines.append(Line(.orange, input.enrollmentDamaged ? CloudEnrollment.damagedRecordLine : notVerifiedLine(input),
                              systemImage: cloud))
        }
        if iCloud && input.uploadRefused {
            lines.append(Line(.orange, input.refusedForQuota ? iCloudFullLine : HomeView.uploadRefusedNotice,
                              systemImage: cloud))
        }
        let alerts = input.pro && input.backupOn
        if alerts && !input.alertsOn { lines.append(Line(.orange, alertsOffLine, systemImage: "bell.slash")) }
        // Only when no other line says why the other devices are not alerted (ADR 0101's decision 2): the full-iCloud
        // line does.
        if alerts && input.alertsOn && input.alertSetupOwed && input.online && !unavailable && !unverified && !fullICloud {
            lines.append(Line(.orange, alertSetupOwedLine, systemImage: "bell.slash"))
        }
        return lines
    }

    /// The network, for uploads and alerts and for the alarm on signal loss (ADR 0100's decision 4), then the siren.
    private static func networkAndSirenLines(_ input: Input) -> [Line] {
        var lines: [Line] = []
        // Only where an upload can follow a network: not with no account, whose line says so, nor where what is
        // recorded stays on this iPhone (gpt-6.2-astra-m.4), nor beside a full iCloud, which a network alone does not
        // end; with Cross-device alerts off no alert waits, and the owner's line says uploads alone (GPT-6-m2.10).
        if !input.online && input.pro && input.backupOn && !input.cloudUnavailable && !input.accountUnavailable
            && !staysOnThisPhone(input) && !(input.uploadRefused && input.refusedForQuota) {
            lines.append(Line(.orange, input.alertsOn ? noNetworkUploadsLine : noNetworkUploadsOnlyLine,
                              systemImage: "wifi.slash"))
        }
        if !input.online && input.alarmOn { lines.append(Line(.orange, noNetworkAlarmLine, systemImage: "wifi.slash")) }
        if input.volumeLow { lines.append(Line(.orange, lowVolumeLine, systemImage: "speaker.slash.fill")) }
        if input.batteryLow { lines.append(Line(.orange, lowBatteryLine, systemImage: "battery.25percent")) }   // mythos-18
        return lines
    }

    /// Device motion on, and no readings; no line while the first is awaited.
    static func motionLine(_ silence: MotionMonitor.Silence) -> String? {
        switch silence {
        case .notAllowed: return motionNotAllowedLine
        case .noSensor: return motionNoSensorLine
        case .noReadings: return motionReadingsLine
        case .firstAwaited: return nil
        }
    }

    /// Device motion off or without readings, the camera, Vision (item 258) and the microphone (item 120's notices), then VoiceOver and
    /// AssistiveTouch, Guided Access and the passcode.
    @MainActor
    private static func deviceLines(_ input: Input) -> [Line] {
        let warning = "exclamationmark.triangle.fill"
        var lines: [Line] = []
        // A warning, though it is the owner's choice, as backup or alerts off is: it is what notices a pick-up (field-6).
        if !input.motionOn { lines.append(Line(.orange, motionOffLine, systemImage: SensorType.motion.iconName)) }
        if let text = input.motionSilence.flatMap(motionLine) {
            lines.append(Line(.orange, text, systemImage: SensorType.motion.iconName))
        }
        if input.cameraAskBlocked, input.guidedAccessOn {
            lines.append(Line(.orange, cameraAskLine, systemImage: "camera.badge.ellipsis", title: cameraAskTitle))
        } else if input.cameraUnanswered {   // W5 (BACKLOG 265's group 6, part 1 (d))
            lines.append(Line(.orange, unansweredCameraLine(on: input.permissionScreen), systemImage: "video.slash"))
        } else if let notice = input.cameraNotice {
            lines.append(Line(.orange, notice, systemImage: "video.slash"))
        }
        if let text = visionLine(input) { lines.append(Line(.orange, text, systemImage: "eye.slash")) }
        if let clause = input.micAskBlocked, input.guidedAccessOn {   // W3 (part 1 (c))
            lines.append(Line(.orange, micAskLine(clause), systemImage: "mic.slash", title: micAskTitle))
        } else if let clause = input.micUnanswered {   // W6 (part 1 (d))
            lines.append(Line(.orange, unansweredMicLine(clause, on: input.permissionScreen), systemImage: "mic.slash"))
        }
        if let notice = input.audioNotice { lines.append(Line(.orange, notice, systemImage: "mic.slash")) }
        if input.voiceOverOn { lines.append(Line(.orange, voiceOverLine, systemImage: "accessibility")) }   // full-12
        if input.assistiveTouchOn { lines.append(Line(.orange, assistiveTouchLine, systemImage: "accessibility")) }   // full-85
        if input.unconfined { lines.append(Line(.orange, ArmingView.unconfinedWarning, systemImage: warning)) }
        if let text = input.noPasscodeWarning { lines.append(Line(.orange, text, systemImage: warning)) }
        return lines
    }

    /// Whether Start countdown asks again, "Arm anyway": only while the event log can't be saved (the owner,
    /// 2026-11-17).
    static func asksArmAnyway(logUnreadable: Bool, logNotSaving: Bool) -> Bool { logUnreadable || logNotSaving }

    static func asksArmAnyway(_ input: Input) -> Bool {
        asksArmAnyway(logUnreadable: input.logUnreadable, logNotSaving: input.logNotSaving)
    }

    /// Pure (unit-tested; BACKLOG 276's mythos-16): whether the list says "Checking iCloud…": the owner's ARM tap's iCloud
    /// checks out, on Pro with backup on, in a build with iCloud. The first screen says it in place of "Nothing to fix.".
    static func showsICloudChecking(_ input: Input) -> Bool {
        input.iCloudChecking && input.pro && input.backupOn && !input.cloudUnavailable
    }

    /// Whether the list's lines leave room for "Nothing to fix.": no red or orange line, the grey one being no problem.
    /// The first arming screen also leaves it out while Start countdown waits for Guided Access (GPT-6-c.1), and while
    /// Device motion's first reading is awaited (BACKLOG 290).
    static func showsNothingToFix(_ lines: [Line]) -> Bool { !lines.contains { $0.level != .grey } }

    /// Pure (unit-tested): the line when Vision is on and will not monitor in the armed session about to start (item
    /// 258's Codex-1 and mythos-5 (b)): Camera off; the camera not allowed (round u); Battery saver; Auto on battery; or
    /// its frames not come up with the camera. Nil when it monitors, or is off. The engine starts Vision's monitor only
    /// with Camera on, and Vision has frames only while the camera is warm and allowed.
    static func visionLine(_ input: Input) -> String? {
        guard input.visionOn else { return nil }
        if !input.cameraOn { return visionCameraOffLine }
        if !input.cameraAllowed { return visionCameraNotAllowedLine }
        switch input.cameraReadiness {
        case .batterySaver: return visionBatterySaverLine
        case .auto where !input.charging: return visionOnBatteryLine
        case .instant, .auto: break
        }
        return input.visionFramesUnavailable ? ArmingView.visionUnavailableNote : nil
    }

    /// Pure (unit-tested; BACKLOG 290): which camera Vision watches through, while it will watch (`visionLine`) and no line says
    /// that the camera fails. Of the camera's lines, only the two that say that Both runs on the front camera alone leave it: Vision
    /// watches through that one then too.
    @MainActor
    static func visionLensLine(_ input: Input) -> String? {
        guard input.visionOn, visionLine(input) == nil else { return nil }
        if let notice = input.cameraNotice,
           notice != MonitoringEngine.bothUnsupportedNotice, notice != MonitoringEngine.bothFallbackNotice { return nil }
        switch input.visionLens {
        case .front, .both: return visionThroughTheFrontLine
        case .rear: return visionThroughTheRearLine
        case .auto: return visionThroughAutosCameraLine
        }
    }

    /// Pure (unit-tested; ADR 0127): whether the list says what Sound misses in a noise that persists: with Sound on and Vision off, where
    /// Vision would watch if it were on, by the rule of its own two lines. Elsewhere its second sentence would be untrue.
    @MainActor
    static func showsThePersistentNoiseLine(_ input: Input) -> Bool {
        guard input.soundOn, !input.visionOn else { return false }
        var withVision = input
        withVision.visionOn = true
        return visionLensLine(withVision) != nil
    }

    /// Whether the free storage read at the arm is under the threshold; an unread or failed look is no answer, and
    /// warns of nothing.
    static func storageIsLow(_ bytes: Int64?) -> Bool { bytes.map { $0 < lowStorageThreshold } ?? false }

    /// iCloud's answer that there is no account to use: none, restricted, or an error. Still checking is no answer.
    static func accountUnavailable(_ state: CloudExfiltrator.AccountState) -> Bool {
        switch state {
        case .noAccount, .restricted, .temporarilyUnavailable, .error: return true
        case .unknown, .available: return false
        }
    }

    /// iCloud's answer that there is no account to use: none, or restricted. An error is no such answer, nor is still
    /// checking (GPT-6-m4.5: a full iCloud is not named while signed out).
    static func accountConfirmedAbsent(_ state: CloudExfiltrator.AccountState) -> Bool {
        switch state {
        case .noAccount, .restricted: return true
        case .unknown, .available, .temporarilyUnavailable, .error: return false
        }
    }
}

extension MonitoringEngine {
    /// What the arm check reads (ADR 0101), as the phone knows it now.
    var armCheckInput: ArmCheck.Input {
        var input = ArmCheck.Input()
        input.logUnreadable = eventStore.loadFailed
        input.logNotSaving = eventStore.persistDegraded
        input.journalFailing = eventStore.journalDegraded
        input.freeStorageBytes = freeStorageBytes
        #if DEBUG
        input.settingsWereReset = settingsWereResetForTesting ?? AppSettings.loadWasReset
        #else
        input.settingsWereReset = AppSettings.loadWasReset
        #endif
        input.pro = entitlements.proActive
        input.backupOn = settings.cloudBackup
        input.alertsOn = settings.notifyOtherDevices
        input.cloudUnavailable = cloud.cloudUnavailable
        input.verified = cloud.enrollment.verified
        input.newEventsBound = cloud.enrollment.newEventsBindToVerifiedAccount
        input.enrollmentDamaged = cloud.enrollment.isDamaged
        input.anotherAccount = anotherAccountSignedIn
        input.accountUnavailable = ArmCheck.accountUnavailable(cloud.accountState)
        // No confirmed absence (GPT-6-m2.12): an error, or "temporarily unavailable" (1.16's feature 1, s6), greys no test.
        switch cloud.accountState {
        case .error, .temporarilyUnavailable: input.accountStatusError = true
        default: break
        }
        input.uploadRefused = cloudRefusalShown   // a full iCloud not named while signed out (GPT-6-m4.5)
        input.refusedForQuota = cloudRefusalNamesFullICloud   // a refused file's is the general line (BACKLOG 265's group 3)
        input.alertSetupOwed = alertSetupOwed
        input.online = connectivity.isOnline
        input.alarmOn = settings.jammingResponse
        input.mode = settings.responseMode
        input.volumeLow = sirenVolumeLow
        input.cameraNotice = cameraNotice
        input.audioNotice = audioNotice
        input.cameraAskBlocked = cameraAskBlockedByGuidedAccess
        input.micAskBlocked = micAskBlockedByGuidedAccess
        input.cameraUnanswered = cameraUnanswered
        input.micUnanswered = micUnanswered
        input.guidedAccessOn = guidedAccessEnabled
        // The list is drawn on the first arming screen and the countdown: an automatic re-arm's has its own step.
        input.permissionScreen = armWasAutoRecovered ? .reArmCountdown : .ownArm
        // The automatic re-arm skips the requirement on purpose (F-12), so it warns as a lifted arm does (GPT-6-c.2); so
        // does an arm with "Require Guided Access" switched off (BACKLOG 276's mythos-17), and a running countdown or
        // calibration, which go on when Guided Access ends during them (gpt6.3-astra-f5e1; f5d13: one rule for the
        // countdown, the two calibration screens and the stop pad). The first screen still blocks instead.
        input.unconfined = ArmingView.showsUnconfinedWarning(
            liftedThisArm: guidedAccessLiftedThisArm || armWasAutoRecovered || !settings.requireGuidedAccess
                || state == .arming || state == .calibrating,
            guidedAccessOn: guidedAccessEnabled)
        input.noPasscodeWarning = devicePasscodeMissing ? BiometricKind.current.noPasscodeWarning : nil
        input.iCloudChecking = iCloudCheckingAtArm   // BACKLOG 276's mythos-16
        input.batteryLow = batteryLowNow   // mythos-18
        // Vision as the arm would run it, and what decides whether it monitors (item 258's Codex-1 and mythos-5).
        input.visionOn = settings.effectiveEnabledSensors(pro: entitlements.proActive).contains(.vision)
        input.cameraOn = settings.isEnabled(.camera)
        input.motionOn = settings.effectiveEnabledSensors(pro: entitlements.proActive).contains(.motion)
        input.motionSilence = motionSilence
        input.soundOn = settings.effectiveEnabledSensors(pro: entitlements.proActive).contains(.audio)
        input.voiceOverOn = assistiveFeatures.voiceOver
        input.assistiveTouchOn = assistiveFeatures.assistiveTouch
        input.cameraAllowed = camera.videoPermission == .authorized
        input.cameraReadiness = settings.cameraReadiness
        input.charging = chargingNow
        input.visionFramesUnavailable = visionTapUnavailable
        input.visionLens = settings.effectiveCameraPosition(pro: entitlements.proActive)
        return input
    }
}
