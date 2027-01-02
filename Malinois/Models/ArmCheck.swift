//
//  ArmCheck.swift
//  MALINOIS
//
//  The arm check (ADR 0101): one list
//  on the arming screens of what won't work in the armed session about to start, problems first.
//

import AVFoundation
import Foundation

/// What the arming screens say won't work in the armed session about to start (ADR 0101): an event log that can't be
/// saved in red, the rest in orange, and in grey what is no fault: the siren with Alarm on suspected attack on, and one line on
/// Camera, on Vision's camera or on Sound in a noise that persists. A pure function of what the phone knows at the arm, tested
/// state by state. Lines that Home shows too keep Home's words; the new ones are the owner's.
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
    /// warn about: iCloud verified and reachable, backup and alerts on, online, Siren mode with the alarm on.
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
        /// For how many more minutes no PIN is taken, after wrong ones (`minutes(ofAWait:)`); 0 with no wait. The list's screen reads it.
        var minutesWithoutAPIN = 0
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
        /// (`MonitoringEngine.cloudRefusalShown`).
        var uploadRefused = false
        /// The refusal shown names a full iCloud: the refusal slot's only, never a refused file's
        /// (`MonitoringEngine.cloudRefusalNamesFullICloud`).
        var refusedForQuota = false
        /// The arm's alert setup did not finish (`MonitoringEngine.alertSetupOwed`, ADR 0100's decision 3).
        var alertSetupOwed = false
        var online = true
        /// Alarm on suspected attack (`AppSettings.jammingResponse`).
        var alarmOn = true
        var mode: ResponseMode = .siren
        /// `MonitoringEngine.sirenVolumeLow` and `sirenVolumeNotKnown`.
        var volumeLow = false
        var volumeNotKnown: VolumeNotKnown?
        /// The list is the countdown's, which has no slider.
        var countsDown = false
        var cameraNotice: String?
        var audioNotice: String?
        /// iOS cannot show the camera permission while Guided Access is on: the owner's own ARM tap's question
        /// was stopped.
        var cameraAskBlocked = false
        /// The same for the microphone, with what needs it.
        var micAskBlocked: MicClause?
        /// The camera the armed session needs, unanswered; the microphone, with what needs it.
        var cameraUnanswered = false
        var micUnanswered: MicClause?
        /// Guided Access is on now: a box asks to end it only then; with it ended, the unanswered line with the screen's
        /// step instead.
        var guidedAccessOn = true
        /// The screen the list is drawn on, for the step its unanswered lines give.
        var permissionScreen: PermissionScreen = .ownArm
        /// The Guided Access requirement was lifted for this arm, or the arm is the automatic re-arm after an
        /// interruption, and Guided Access is off.
        var unconfined = false
        /// The no-passcode warning, when the phone has no device passcode.
        var noPasscodeWarning: String?
        /// The owner's ARM tap's iCloud checks (the test save and the alert setup) have not all answered
        /// (`MonitoringEngine.iCloudCheckingAtArm`).
        var iCloudChecking = false
        /// This arm's test save failed, with no answer or a refusal that no other line names (`MonitoringEngine.iCloudCheckFailedAtArm`).
        var iCloudCheckFailed = false
        /// The battery at 20% or less and not charging, as iOS reports it, by the rule of the log's 20% entry.
        var batteryLow = false
        /// iCloud's account status ended in an error, not a confirmed absence (`accountUnavailable` is true for it too).
        var accountStatusError = false
        /// Vision on, as the arm would run it (`AppSettings.effectiveEnabledSensors`), and what decides whether
        /// it monitors: the Camera switch, the camera's readiness, the charger, and whether its frame tap came up at the
        /// arm's warm-up (`MonitoringEngine.visionTapUnavailable`): the tap's connection, read as the camera's setup
        /// commits, before any frame flows, so a tap that came up and gives Vision no frame is not seen here.
        /// The defaults monitor.
        var visionOn = false
        var cameraOn = true
        /// Device motion, as the arm would run it.
        var motionOn = true
        /// Sound, as the arm would run it (ADR 0127).
        var soundOn = false
        /// Why Device motion, on, can't trip: `MonitoringEngine.motionSilence`.
        var motionSilence: MotionMonitor.Silence?
        /// VoiceOver and AssistiveTouch are on, as iOS says (`MonitoringEngine.assistiveFeatures`).
        var voiceOverOn = false
        var assistiveTouchOn = false
        /// Malinois may use the camera (`AVAuthorizationStatus.authorized`): denied, restricted, or not yet asked because
        /// iOS cannot ask under Guided Access, Vision gets no frames.
        var cameraAllowed = true
        var cameraReadiness: CameraReadiness = .instant
        var charging = true
        var visionFramesUnavailable = false
        /// Which camera, as the arm would use it (`AppSettings.effectiveCameraPosition`): Vision watches through it.
        var visionLens: CameraChoice = .front
    }

    // MARK: - The words

    /// The heading of the arming list.
    static let heading = "Check before you arm"
    static let nothingToFix = "Nothing to fix."
    static let armAnywayTitle = "The event log can't be saved"
    /// The log can't be read (since 1.17 with what goes with the events): nothing is saved until it can. A save that failed says less: the next one can work.
    static let armAnywayMessage = "Events from this armed session may not be saved on this iPhone, and no photo or clip will be kept."
    static let armAnywayMessageAfterASave = "Events, photos and clips from this armed session may not be saved on this iPhone."
    static let armAnywayButton = "Arm anyway"
    /// What "Arm anyway" is asked about, collected at one moment (ADR 0101): no PIN is taken for so many minutes, the log can't be read, its last save failed.
    struct Risks: Equatable, Sendable {
        var minutesWithoutAPIN = 0
        var logUnreadable = false
        var logNotSaving = false

        /// Without how long the wait still is: that changes by itself, and is no new reason.
        private var kinds: [Bool] { [minutesWithoutAPIN > 0, logUnreadable, logNotSaving] }
        var isEmpty: Bool { !kinds.contains(true) }
        func hasTheReasons(of other: Risks) -> Bool { kinds == other.kinds }

        /// What of these an answer to `shown` has not covered yet.
        func beyond(_ shown: Risks) -> Risks {
            Risks(minutesWithoutAPIN: shown.minutesWithoutAPIN > 0 ? 0 : minutesWithoutAPIN, logUnreadable: logUnreadable && !shown.logUnreadable,
                  logNotSaving: logNotSaving && !shown.logNotSaving && !shown.logUnreadable)
        }

        func and(_ other: Risks) -> Risks {
            Risks(minutesWithoutAPIN: max(minutesWithoutAPIN, other.minutesWithoutAPIN), logUnreadable: logUnreadable || other.logUnreadable,
                  logNotSaving: logNotSaving || other.logNotSaving)
        }

        /// The question's words.
        var title: String {
            guard minutesWithoutAPIN > 0 else { return armAnywayTitle }
            return logUnreadable || logNotSaving ? "You can't disarm yet, and the event log can't be saved" : "You can't disarm yet"
        }
        var message: String {
            let wait = minutesWithoutAPIN > 0 ? pinWaitLine(minutes: minutesWithoutAPIN) : nil
            return [wait, logUnreadable ? armAnywayMessage : logNotSaving ? armAnywayMessageAfterASave : nil].compactMap(\.self).joined(separator: " ")
        }
    }
    static let lowStorageLine = "Less than 1 GB of storage is free. If it fills up while armed, new events, photos and "
        + "clips can't be saved."
    static let iCloudNotVerifiedLine = "iCloud access isn't verified on this iPhone, so nothing from this armed session "
        + "will upload or alert your other devices through iCloud. Verify it in Settings before you leave."
    static let backupOffNoAlertsLine = "Your other devices aren't alerted through iCloud while backup is off."
    static let iCloudUnavailableLine = "iCloud isn't available on this iPhone right now, so evidence stays here and your "
        + "other devices aren't alerted through iCloud until it is."
    /// No iCloud account on an installation never verified: what it records stays on this iPhone for good, so no wait
    /// that ends.
    static let iCloudUnavailableUnverifiedLine = "iCloud isn't available on this iPhone and its access isn't verified, "
        + "so nothing from this armed session will upload or alert your other devices through iCloud."
    static let iCloudFullLine = "Your iCloud storage is full, so new evidence stays on this iPhone and your other devices "
        + "aren't alerted through iCloud. Free up iCloud storage before you leave."
    static let alertsOffLine = "Cross-device alerts are off on this iPhone, so your other devices may not be told of a tamper."
    static let alertSetupOwedLine = "Alerts to your other devices through iCloud aren't set up yet. Malinois tries again "
        + "every five minutes while armed."
    static let noNetworkUploadsLine = "No network right now: uploads and alerts through iCloud wait until there is one."
    /// The same with Cross-device alerts off: no alert waits.
    static let noNetworkUploadsOnlyLine = "No network right now: uploads wait until there is one."
    static let noNetworkAlarmLine = "The alarm on signal loss starts once this iPhone has had a network while armed."

    /// In place of "Nothing to fix." on the first screen, and on the countdown's list, while the owner's ARM tap's iCloud
    /// checks are out; the words of Home's iCloud row while iOS answers.
    static let iCloudCheckingLine = "Checking iCloud…"
    /// The test save failed, and nothing else on the list says why: "Nothing to fix." would read as "your evidence gets out".
    static let iCloudCheckFailedLine = "The iCloud check failed. Uploads and alerts may have to wait."
    /// The same where no alert waits: Cross-device alerts are off, or not set up yet, which has a line of its own.
    static let iCloudCheckFailedUploadsLine = "The iCloud check failed. Uploads may have to wait."
    /// It does not say "Verify it in Settings", as `iCloudNotVerifiedLine` does: that would send
    /// every new event to the other account.
    static let anotherAccountLine = "This iPhone is signed in to another iCloud account than the one you verified, so nothing from "
        + "this armed session will upload or alert your other devices through iCloud."
    static let lowBatteryLine = "The battery is at 20% or less and not charging. Plug in this iPhone, or it may shut down "
        + "while armed."
    // What is off, and so leaves less behind.
    static let motionOffLine = "Device motion is off, so lifting or moving this iPhone may leave no record."
    // Device motion on, and no readings.
    static let motionReadingsLine = "Device motion gets no readings, so it can't trip."
    static let motionNotAllowedLine = "Malinois isn't allowed to read motion data, so Device motion can't trip."
    static let motionNoSensorLine = "Device motion isn't available on this device, so it can't trip."
    static let cameraOffLine = "Camera is off, so no photo or clip will be captured."
    static let voiceOverLine = "VoiceOver is on, so a touch on the armed screen may leave no record, and holding it for 5 seconds "
        + "may not open the PIN screen."
    /// iOS says it only under Guided Access, where iOS Settings can't be reached: hence the last sentence.
    static let assistiveTouchLine = "AssistiveTouch is on. Its button stays on the armed screen, and anyone can lock this iPhone "
        + "with it, which pauses monitoring. To turn it off, end Guided Access and go to iOS Settings → Accessibility → Touch."
    /// With Alarm on suspected attack on: what can sound the siren besides a trip, in words true without exact timings, which SECURITY.md gives in full. A lost
    /// network, with a trip or without, and `uploads` (backup on, in a build with iCloud) a trip's upload that fails. Two minutes at most each time: the PIN or
    /// the network's return ends it sooner. In Siren mode the line promises no trip that alarm: one under 2 seconds of loss gets the ordinary one.
    static func suspectedAttackLine(_ mode: ResponseMode, uploads: Bool) -> String {
        let cause = uploads ? "a lost network or a failed upload" : "a lost network"
        return mode == .siren
            ? "With “Alarm on suspected attack” on, \(cause) can also sound the siren, at full volume, for up to two minutes each time."
            : "“Alarm on suspected attack” is on: in this mode too, \(cause) can sound the siren, for up to two minutes each time."
    }

    // Why Vision won't
    // monitor, in the arming list; when Vision's frames did not come up, the countdown's own sentence
    // (`ArmingView.visionUnavailableNote`).
    static let visionCameraOffLine = "Camera is off, so Vision won't monitor this armed session. Turn Camera on in Settings "
        + "to use it."
    static let visionOnBatteryLine = "This iPhone is on battery, so Vision won't monitor until it's plugged in (Battery mode "
        + "Auto). Choose Instant to keep Vision monitoring on battery."
    static let visionBatterySaverLine = "Battery mode is Battery saver, so Vision won't monitor. Choose Auto or Instant in "
        + "Settings to use it."
    // Below the camera's own line, which
    // says how to allow it.
    static let visionCameraNotAllowedLine = "Malinois isn't allowed to use the camera, so Vision won't monitor this "
        + "armed session."

    // Which camera Vision watches through, in grey. With Both it is the front one.
    static let visionThroughTheFrontLine = "Vision watches through the front camera. With this iPhone face down, it sees only the table."
    static let visionThroughTheRearLine = "Vision watches through the rear camera. With this iPhone on its back, it sees only the table."
    static let visionThroughAutosCameraLine = "Vision watches through the front camera, or through the rear one while this iPhone lies face down."

    // What Sound misses in a noise that persists, in grey (ADR 0127).
    static let persistentNoiseLine = "During a persistent noise, Sound can't hear quieter ones. With Vision on, the camera still watches."

    /// Why nobody can say how loud the siren can get: the volume in use is another output's, or Apple's control has no slider to read.
    enum VolumeNotKnown: Sendable { case anotherOutputs, noSlider }

    // The siren's volume: beside Apple's slider on the first screen, under it, on the countdown, and where nobody knows it.
    static let volumeSliderLabel = "Siren volume"
    static let lowVolumeLine = "The siren's volume is low. Turn it up here so it can be heard."
    static let sliderLockedLine = "To change it, end Guided Access first."
    static let lowVolumeLockedLine = "The siren's volume is low. End Guided Access, then turn it up here."
    static let lowVolumeCountdownLine = "The siren's volume was low. Cancel and turn it up so it can be heard."
    static let lowVolumeCountdownLockedLine = "The siren's volume was low. Cancel, end Guided Access, then turn it up."
    static let volumeElsewhereLine = "Disconnect headphones or speakers to check the siren's volume."
    static let volumeNotKnownLine = "Check the siren's volume in Control Center."
    static let volumeNotKnownLockedLine = "End Guided Access, then check the siren's volume in Control Center."

    // Words already on the arming screens, kept as they were.
    static let cameraAskTitle = "Allow the camera first"

    /// The screens a permission's line is drawn on, each with the step it allows:
    /// Home; the owner's own arm's first screen and countdown; an automatic re-arm's countdown; and "Calibrating
    /// sensors…" with the Calibrated card. The armed screen draws none.
    enum PermissionScreen: Equatable, Sendable { case home, ownArm, reArmCountdown, calibration }

    /// The step `screen` allows for a permission iOS has not been asked about (the endings of the two
    /// lines below).
    static func permissionStep(on screen: PermissionScreen) -> String {
        switch screen {
        case .home: return "To allow it, tap ARM with Guided Access off."
        case .ownArm: return "To allow it, tap Cancel, end Guided Access if it's on, and tap ARM again."
        case .reArmCountdown: return "To allow it, tap Cancel and enter your PIN, then tap ARM with Guided Access off."
        case .calibration: return "To allow it, once armed, disarm, then tap ARM with Guided Access off."
        }
    }

    /// The camera unanswered, with `screen`'s step.
    static func unansweredCameraLine(on screen: PermissionScreen) -> String {
        "The camera hasn't been allowed yet, so no photo or clip can be captured. " + permissionStep(on: screen)
    }

    /// The microphone unanswered, saying what needs it, with `screen`'s step.
    static func unansweredMicLine(_ clause: MicClause, on screen: PermissionScreen) -> String {
        "Microphone access hasn't been allowed yet, so \(clause.words). " + permissionStep(on: screen)
    }

    /// The camera's box, which states only the camera's effect and names the Home button an iPhone SE triple-clicks.
    static func cameraAskLine(onIOS major: Int = EndingGuidedAccess.thisIOS) -> String {
        "iOS can't show the camera permission while Guided Access is on, so no photo or clip can be captured yet. Tap Cancel, "
            + "end Guided Access \(EndingGuidedAccess.click(onIOS: major)), tap ARM again and allow the camera, then start Guided Access."
    }
    /// The microphone's box, with what needs it.
    static let micAskTitle = "Allow the microphone first"
    static func micAskLine(_ clause: MicClause, onIOS major: Int = EndingGuidedAccess.thisIOS) -> String {
        "iOS can't show the microphone permission while Guided Access is on, so \(clause.words) yet. Tap Cancel, "
            + "end Guided Access \(EndingGuidedAccess.click(onIOS: major)), tap ARM again and allow the microphone, then start Guided Access."
    }

    /// Under this many bytes free, as iOS counts storage (1 GB), the list warns.
    static let lowStorageThreshold: Int64 = 1_000_000_000

    // MARK: - The rules

    /// The list, red first, then orange, then grey. Each iCloud line applies with backup on, in a build with
    /// iCloud; backup off has lines of its own. An alert setup that did not finish is said only
    /// when no other line says why the other devices are not alerted. Last, with Alarm on suspected attack on, the
    /// alarm's line in every mode, beside any warning.
    @MainActor
    static func lines(_ input: Input) -> [Line] {
        var lines = storeLines(input) + iCloudLines(input) + networkAndSirenLines(input) + deviceLines(input)
        // Grey: events and alerts still come without the camera. With Vision on, its own orange line says it.
        if !input.cameraOn && !input.visionOn { lines.append(Line(.grey, cameraOffLine, systemImage: "video.slash")) }
        if let text = visionLensLine(input) { lines.append(Line(.grey, text, systemImage: SensorType.vision.iconName)) }
        if showsThePersistentNoiseLine(input) { lines.append(Line(.grey, persistentNoiseLine, systemImage: SensorType.audio.iconName)) }
        if input.alarmOn {   // grey: the alarm sounds the siren in every mode, for its own causes
            let line = suspectedAttackLine(input.mode, uploads: input.backupOn && !input.cloudUnavailable)
            lines.append(Line(.grey, line, systemImage: "speaker.wave.2"))
        }
        return lines
    }

    /// Red, an event log that can't be saved, in Home's words (only these ask "Arm anyway"); then this phone's storage,
    /// journal and settings, and a wait after wrong PINs.
    @MainActor
    private static func storeLines(_ input: Input) -> [Line] {
        let log = "externaldrive.badge.exclamationmark"
        var lines: [Line] = []
        if input.logUnreadable { lines.append(Line(.red, HomeView.logUnreadableNotice, systemImage: log)) }
        if input.logNotSaving { lines.append(Line(.red, HomeView.logNotice, systemImage: log)) }
        if storageIsLow(input.freeStorageBytes) { lines.append(Line(.orange, lowStorageLine, systemImage: "internaldrive")) }
        if saysTheJournalFails(journalFailing: input.journalFailing, logNotSaving: input.logNotSaving, logUnreadable: input.logUnreadable) {
            lines.append(Line(.orange, HomeView.journalNotice, systemImage: log))
        }
        if input.settingsWereReset {
            lines.append(Line(.orange, HomeView.settingsResetNotice, systemImage: "gear.badge.xmark"))
        }
        if input.minutesWithoutAPIN > 0 {
            lines.append(Line(.orange, pinWaitLine(minutes: input.minutesWithoutAPIN), systemImage: "lock.badge.clock"))
        }
        return lines
    }

    /// The minutes that a wait of so many seconds after wrong PINs takes, rounded up, so that the line never says less, and changes once a minute.
    static func minutes(ofAWait seconds: TimeInterval) -> Int { Int((max(0, seconds) / 60).rounded(.up)) }

    /// While no PIN is taken after wrong ones: whoever arms now can neither disarm nor stop a siren until then.
    static func pinWaitLine(minutes: Int) -> String {
        "Too many wrong PINs. You can't disarm for the next " + (minutes == 1 ? "minute." : "\(minutes) minutes.")
    }

    /// Whether what is recorded now stays on this iPhone for good: an installation not verified, whose new events do not
    /// wait for a verified account (`CloudEnrollment.newEventsBindToVerifiedAccount`).
    static func staysOnThisPhone(_ input: Input) -> Bool { !input.verified && !input.newEventsBound }

    /// What such an installation is told: that another account is signed in, or that none is verified.
    static func notVerifiedLine(_ input: Input) -> String { input.anotherAccount ? anotherAccountLine : iCloudNotVerifiedLine }

    /// iCloud, backup and the other devices' alerts.
    @MainActor
    private static func iCloudLines(_ input: Input) -> [Line] {
        let cloud = "icloud.slash"
        let iCloud = input.backupOn && !input.cloudUnavailable
        let unavailable = iCloud && input.accountUnavailable
        let unverified = iCloud && !unavailable && staysOnThisPhone(input)
        let fullICloud = iCloud && input.uploadRefused && input.refusedForQuota
        var lines: [Line] = []
        if !input.backupOn {   // the backup line in its words, then what it stops
            lines.append(Line(.orange, MonitoringEngine.backupOffNotice, systemImage: cloud))
            if input.alertsOn { lines.append(Line(.orange, backupOffNoAlertsLine, systemImage: "bell.slash")) }
        }
        if unavailable {   // with no verification, nothing waits for iCloud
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
        if input.backupOn && !input.alertsOn { lines.append(Line(.orange, alertsOffLine, systemImage: "bell.slash")) }
        // Only when no other line says why the other devices are not alerted (ADR 0101's decision 2): the full-iCloud
        // line does.
        if input.backupOn && input.alertsOn && input.alertSetupOwed && input.online && !unavailable && !unverified && !fullICloud {
            lines.append(Line(.orange, alertSetupOwedLine, systemImage: "bell.slash"))
        }
        // Only where no line above speaks of iCloud, nor the one on a missing network.
        if iCloud && input.iCloudCheckFailed && input.online && !unavailable && !unverified && !input.uploadRefused {
            lines.append(Line(.orange, input.alertsOn && !input.alertSetupOwed ? iCloudCheckFailedLine : iCloudCheckFailedUploadsLine,
                              systemImage: cloud))
        }
        return lines
    }

    /// The network, for uploads and alerts and for the alarm on signal loss (ADR 0100's decision 4), then the siren.
    private static func networkAndSirenLines(_ input: Input) -> [Line] {
        var lines: [Line] = []
        // Only where an upload can follow a network: not with no account, whose line says so, nor where what is
        // recorded stays on this iPhone, nor beside a full iCloud, which a network alone does not
        // end; with Cross-device alerts off no alert waits, and the line says uploads alone.
        if !input.online && input.backupOn && !input.cloudUnavailable && !input.accountUnavailable
            && !staysOnThisPhone(input) && !(input.uploadRefused && input.refusedForQuota) {
            lines.append(Line(.orange, input.alertsOn ? noNetworkUploadsLine : noNetworkUploadsOnlyLine,
                              systemImage: "wifi.slash"))
        }
        if !input.online && input.alarmOn { lines.append(Line(.orange, noNetworkAlarmLine, systemImage: "wifi.slash")) }
        if let why = input.volumeNotKnown {
            let elsewhere = why == .anotherOutputs
            let words = elsewhere ? volumeElsewhereLine : input.guidedAccessOn ? volumeNotKnownLockedLine : volumeNotKnownLine
            lines.append(Line(.orange, words, systemImage: elsewhere ? "headphones" : "speaker.slash.fill"))
        } else if input.volumeLow {
            let words = input.countsDown ? (input.guidedAccessOn ? lowVolumeCountdownLockedLine : lowVolumeCountdownLine)
                : input.guidedAccessOn ? lowVolumeLockedLine : lowVolumeLine
            lines.append(Line(.orange, words, systemImage: "speaker.slash.fill"))
        }
        if input.batteryLow { lines.append(Line(.orange, lowBatteryLine, systemImage: "battery.25percent")) }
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

    /// Device motion off or without readings, the camera, Vision and the microphone, then VoiceOver and
    /// AssistiveTouch, Guided Access and the passcode.
    @MainActor
    private static func deviceLines(_ input: Input) -> [Line] {
        let warning = "exclamationmark.triangle.fill"
        var lines: [Line] = []
        // A warning, though it is the owner's choice, as backup or alerts off is: it is what notices a pick-up.
        if !input.motionOn { lines.append(Line(.orange, motionOffLine, systemImage: SensorType.motion.iconName)) }
        if let text = input.motionSilence.flatMap(motionLine) {
            lines.append(Line(.orange, text, systemImage: SensorType.motion.iconName))
        }
        if input.cameraAskBlocked, input.guidedAccessOn {
            lines.append(Line(.orange, cameraAskLine(), systemImage: "camera.badge.ellipsis", title: cameraAskTitle))
        } else if input.cameraUnanswered {
            lines.append(Line(.orange, unansweredCameraLine(on: input.permissionScreen), systemImage: "video.slash"))
        } else if let notice = input.cameraNotice {
            lines.append(Line(.orange, notice, systemImage: "video.slash"))
        }
        if let text = visionLine(input) { lines.append(Line(.orange, text, systemImage: "eye.slash")) }
        if let clause = input.micAskBlocked, input.guidedAccessOn {
            lines.append(Line(.orange, micAskLine(clause), systemImage: "mic.slash", title: micAskTitle))
        } else if let clause = input.micUnanswered {
            lines.append(Line(.orange, unansweredMicLine(clause, on: input.permissionScreen), systemImage: "mic.slash"))
        }
        if let notice = input.audioNotice { lines.append(Line(.orange, notice, systemImage: "mic.slash")) }
        if input.voiceOverOn { lines.append(Line(.orange, voiceOverLine, systemImage: "accessibility")) }
        if input.assistiveTouchOn { lines.append(Line(.orange, assistiveTouchLine, systemImage: "accessibility")) }
        if input.unconfined { lines.append(Line(.orange, ArmingView.unconfinedWarning, systemImage: warning)) }
        if let text = input.noPasscodeWarning { lines.append(Line(.orange, text, systemImage: warning)) }
        return lines
    }

    /// Pure: whether the line on the journal shows, here and on Home. It says that the log "is saving normally", so not where it isn't, nor where it could not be read.
    static func saysTheJournalFails(journalFailing: Bool, logNotSaving: Bool, logUnreadable: Bool) -> Bool {
        journalFailing && !logNotSaving && !logUnreadable
    }

    /// Pure (unit-tested): whether the list says "Checking iCloud…": the owner's ARM tap's iCloud
    /// checks out, with backup on, in a build with iCloud. The first screen says it in place of "Nothing to fix.".
    static func showsICloudChecking(_ input: Input) -> Bool {
        input.iCloudChecking && input.backupOn && !input.cloudUnavailable
    }

    /// Whether the list's lines leave room for "Nothing to fix.": no red or orange line, the grey one being no problem.
    /// The first arming screen also leaves it out while Start countdown waits for Guided Access, and while
    /// Device motion's first reading is awaited.
    static func showsNothingToFix(_ lines: [Line]) -> Bool { !lines.contains { $0.level != .grey } }

    /// Pure (unit-tested): the line when Vision is on and will not monitor in the armed session about to start:
    /// Camera off; the camera not allowed; Battery saver; Auto on battery; or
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

    /// Pure (unit-tested): whether Vision, on, has no camera, by the rule of its line. A camera whose pictures alone don't come up is one.
    static func visionHasNoCamera(_ input: Input) -> Bool {
        var withItsPictures = input
        withItsPictures.visionFramesUnavailable = false
        return visionLine(withItsPictures) != nil
    }

    /// Pure (unit-tested): which camera Vision watches through, while it will watch (`visionLine`) and no line says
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
    /// checking (a full iCloud is not named while signed out).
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
        input.backupOn = settings.cloudBackup
        input.alertsOn = settings.notifyOtherDevices
        input.cloudUnavailable = cloud.cloudUnavailable
        input.verified = cloud.enrollment.verified
        input.newEventsBound = cloud.enrollment.newEventsBindToVerifiedAccount
        input.enrollmentDamaged = cloud.enrollment.isDamaged
        input.anotherAccount = anotherAccountSignedIn
        input.accountUnavailable = ArmCheck.accountUnavailable(cloud.accountState)
        // No confirmed absence: an error, or "temporarily unavailable", greys no test.
        switch cloud.accountState {
        case .error, .temporarilyUnavailable: input.accountStatusError = true
        default: break
        }
        input.uploadRefused = cloudRefusalShown   // a full iCloud not named while signed out
        input.refusedForQuota = cloudRefusalNamesFullICloud   // a refused file's is the general line
        input.alertSetupOwed = alertSetupOwed
        input.online = connectivity.isOnline
        input.alarmOn = settings.jammingResponse
        input.mode = settings.responseMode
        input.volumeLow = sirenVolumeLow
        input.volumeNotKnown = sirenVolumeNotKnown
        input.countsDown = sessionPhase == .countdown
        input.cameraNotice = cameraNotice
        input.audioNotice = audioNotice
        input.cameraAskBlocked = cameraAskBlockedByGuidedAccess
        input.micAskBlocked = micAskBlockedByGuidedAccess
        input.cameraUnanswered = cameraUnanswered
        input.micUnanswered = micUnanswered
        input.guidedAccessOn = guidedAccessEnabled
        // The list is drawn on the first arming screen and the countdown: an automatic re-arm's has its own step.
        input.permissionScreen = armWasAutoRecovered ? .reArmCountdown : .ownArm
        // The automatic re-arm skips the requirement on purpose, so it warns as a lifted arm does; so
        // does an arm with "Require Guided Access" switched off, and a running countdown or
        // calibration, which go on when Guided Access ends during them (one rule for the
        // countdown, the two calibration screens and the stop pad). The first screen still blocks instead.
        input.unconfined = ArmingView.showsUnconfinedWarning(
            liftedThisArm: guidedAccessLiftedThisArm || armWasAutoRecovered || !settings.requireGuidedAccess
                || state == .arming || state == .calibrating,
            guidedAccessOn: guidedAccessEnabled)
        input.noPasscodeWarning = devicePasscodeMissing ? BiometricKind.current.noPasscodeWarning : nil
        input.iCloudChecking = iCloudCheckingAtArm
        input.iCloudCheckFailed = iCloudCheckFailedAtArm
        input.batteryLow = batteryLowNow
        // Vision as the arm would run it, and what decides whether it monitors.
        input.visionOn = settings.effectiveEnabledSensors.contains(.vision)
        input.cameraOn = settings.isEnabled(.camera)
        input.motionOn = settings.effectiveEnabledSensors.contains(.motion)
        input.motionSilence = motionSilence
        input.soundOn = settings.effectiveEnabledSensors.contains(.audio)
        input.voiceOverOn = assistiveFeatures.voiceOver
        input.assistiveTouchOn = assistiveFeatures.assistiveTouch
        input.cameraAllowed = camera.videoPermission == .authorized
        input.cameraReadiness = settings.cameraReadiness
        input.charging = chargingNow
        input.visionFramesUnavailable = visionTapUnavailable
        input.visionLens = settings.effectiveCameraPosition
        return input
    }
}
