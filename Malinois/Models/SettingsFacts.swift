//
//  SettingsFacts.swift
//  Malinois
//
//  What each row of Settings' overview says, and what its page says is wrong (BACKLOG 278, step 5;
//  docs/design/1.17/settings/design.md, "What a row may say", RULED). The owner, 2026-12-21: "only show the "good state"
//  indicator on the main screen if everything in the submenu is set up properly". One list for each page, worst first,
//  serves both: the row takes its first, the page says every one, at its top or beside its control. So a row can't warn of
//  something its page does not explain, nor stay quiet about something its page warns of. Only what is switched on and
//  can't work is in a list; what the owner switched off is said plainly.
//

import AVFoundation
import Foundation

/// What Settings' rows and pages read, as values: what is switched on, and what iOS and iCloud say.
@MainActor
struct SettingsFacts {
    /// What a row says: the good value, or in amber the first thing that is wrong.
    struct Row: Equatable {
        let words: String
        var warns = false
    }

    /// One thing on a page that is switched on and can't work.
    struct Fault: Equatable {
        /// The row's few words.
        let row: String
        /// The sentence at the top of the page; nil where the page says it beside its control.
        var sentence: String?
        /// iOS can still ask for notifications: the sentence has the button.
        var offersNotifications = false
        /// Changes that failed: the page draws each as the engine keeps it (`SettingsChanges.failuresAtTheTop`).
        var isAChange = false
    }

    /// iCloud refused an upload: for a full storage, or for another reason.
    enum Refusal { case full, refused }

    /// Whether Pro is active; nil until the Pro check has answered.
    var pro: Bool? = true
    // Tripwires
    var sensors: Set<SensorType> = [.touch, .motion, .power, .camera]
    var microphone = CameraController.MicrophonePermission.granted
    var camera = AVAuthorizationStatus.authorized
    var readiness = CameraReadiness.auto
    // Tripwire Response and Capture
    var responseMode = ResponseMode.alert
    var captureMode = CaptureMode.clip3
    var cameraPosition = CameraChoice.front
    var multiCam = true
    var clipAudio = false
    /// The camera is still held by an earlier capture whose time ran out (`EvidenceCapturePipeline.holdsExpiredCapture`).
    var cameraHeld = false
    // Security
    var requiresGuidedAccess = true
    var passcodeMissing = false
    var unlockOn = false
    var unlockUnusable = false
    /// How the unlock stands with the faces or fingers enrolled now; nil where nothing can be compared.
    var unlockStanding: BiometricBinding.Verdict? = .bound
    /// A PIN screen turned it off for changed faces or fingers (`BiometricBinding.endedByNewFaces`).
    var unlockEndedByNewFaces = false
    var biometric = BiometricKind.current
    // iCloud
    var account = CloudExfiltrator.AccountState.available
    var verified = true
    /// Verified before, and only waiting for iCloud (`SettingsView.waitsForICloud`).
    var waitsForICloud = false
    /// Another iCloud account than the one verified here is signed in (`MonitoringEngine.anotherAccountSignedIn`).
    var anotherAccount = false
    /// What the enrollment has to say of its last lookup, verification or save (`CloudEnrollment.notice`).
    var enrollmentNotice = ""
    /// No verified account here: Cross-device alerts is this iPhone's own to change (`MonitoringEngine.alertsAreLocal`).
    var alertsAreLocal = false
    /// Whether there is a network.
    var online = true
    var backupOn = true
    /// Backup is off because a settings reset switched it off, not the owner (`AppSettings.backupOffByReset`).
    var backupOffByReset = false
    var alertsOn = true
    var refusal: Refusal?
    var alertSetupOwed = false
    var notifications = MonitoringEngine.NotificationFacts()
    /// Another device's evidence has reached this phone, the test Home uses to offer notifications.
    var otherDeviceSeen = false
    /// What the changes that failed, not yet seen, came to, in words.
    var failedChanges: [String] = []
    /// When the last automatic clean-up of iCloud's photos and clips failed, with a period chosen; nil once one went through.
    var cleanUpFailedAt: Date?
}

// MARK: - What is wrong on each page, worst first, and what its row says

extension SettingsFacts {
    /// The row of a page with `faults`: the first of them, in amber, or `good`.
    private static func row(_ faults: [Fault], good: Row) -> Row {
        faults.first.map { Row(words: $0.row, warns: true) } ?? good
    }

    // MARK: Tripwires

    /// Each is said under its own switch: "needs Pro", the microphone, and why Vision won't monitor. Vision waiting for a
    /// charger is none of them (`SettingsView.visionCaption`).
    var tripwiresFaults: [Fault] {
        let sound = sensors.contains(.audio), vision = sensors.contains(.vision)
        guard pro ?? true else {
            switch (sound, vision) {
            case (true, true): return [Fault(row: "Sound and Vision need Pro")]
            case (true, false): return [Fault(row: "Sound needs Pro")]
            case (false, true): return [Fault(row: "Vision needs Pro")]
            case (false, false): return []
            }
        }
        var faults: [Fault] = []
        if sound, microphone != .granted { faults.append(Fault(row: Self.microphoneNeeded)) }
        if vision, SettingsView.visionCaption(cameraOn: sensors.contains(.camera), video: camera, readiness: readiness) != nil {
            faults.append(Fault(row: "Vision won't monitor"))
        }
        return faults
    }

    /// The switches as they are set, Touch always among them.
    var tripwiresRow: Row {
        let on = SensorType.tripwires.filter { $0 == .touch || sensors.contains($0) }
        return Self.row(tripwiresFaults, good: Row(words: "\(on.count) of \(SensorType.tripwires.count) on"))
    }

    private static let microphoneNeeded = "Microphone access needed"

    // MARK: Tripwire Response

    /// Nothing on this page can be on and not work: the arming screen checks the volume.
    var responseRow: Row {
        switch responseMode {
        case .alert: Row(words: "Silent alert")
        case .stealth: Row(words: "Stealth")
        case .siren: Row(words: "Siren")
        }
    }

    // MARK: Capture

    /// Whether what is captured is a clip: Siren mode takes photos.
    private var capturesClips: Bool { captureMode.isClip && ResponseTable.takesClips(in: responseMode) }

    /// Whether sound in clips is on and can't be had: its caption under the switch is a warning.
    var clipSoundFails: Bool {
        sensors.contains(.camera) && capturesClips && SettingsView.clipAudioCaptionWarns(
            clipAudio: clipAudio, mic: microphone,
            bothShown: SettingsView.bothCaptionShown(saved: cameraPosition, pro: pro ?? true, multiCam: multiCam))
    }

    /// Whether a saved choice is not used without Pro: Both, or a long clip.
    var savedCaptureNeedsPro: Bool { !captureNeedsPro.isEmpty }

    private var captureNeedsPro: [Fault] {
        guard pro == false, sensors.contains(.camera), camera == .authorized else { return [] }
        if cameraPosition == .both { return [Fault(row: "Both needs Pro")] }
        return capturesClips && AppSettings.effectiveCapture(captureMode, pro: false) != captureMode
            ? [Fault(row: "Long clips need Pro")] : []
    }

    /// Whether Both is saved, with Pro, on a phone that can't run two cameras at once.
    var bothCantRun: Bool { sensors.contains(.camera) && cameraPosition == .both && !multiCam && pro ?? true }

    /// With Camera off nothing here is on. Each is said beside its control, but for a camera still held, which has none.
    var captureFaults: [Fault] {
        guard sensors.contains(.camera) else { return [] }
        guard camera == .authorized else { return [Fault(row: "Camera access needed")] }
        var faults: [Fault] = []
        if cameraHeld { faults.append(Fault(row: "Camera unavailable", sentence: MonitoringEngine.stuckCameraLine)) }   // full-112
        if clipSoundFails { faults.append(Fault(row: Self.microphoneNeeded)) }
        faults += captureNeedsPro
        if bothCantRun { faults.append(Fault(row: "Can't use Both")) }
        return faults
    }

    /// What would really be captured.
    var captureRow: Row {
        guard sensors.contains(.camera) else { return Row(words: "Camera off") }
        let pro = pro ?? true
        let vision = AppSettings.effectiveSensors(sensors, pro: pro).contains(.vision)
        let which = switch AppSettings.effectiveCamera(cameraPosition, pro: pro, visionOn: vision) {
        case .front: "Front"
        case .rear: "Rear"
        case .auto: "Auto"
        case .both: "Both"
        }
        let what = switch capturesClips ? AppSettings.effectiveCapture(captureMode, pro: pro) : .photo {
        case .photo: "photo"
        case .clip3: "3 sec clip"
        case .clip5: "5 sec clip"
        case .untilClear: "until clear"
        }
        return Self.row(captureFaults, good: Row(words: which + " · " + what))
    }

    // MARK: Security

    /// The passcode at the top of the page, in the arming screen's words but for "iOS Settings", since "Settings" there is
    /// this screen; the unlock under its switch.
    var securityFaults: [Fault] {
        var faults: [Fault] = []
        if passcodeMissing {
            faults.append(Fault(row: "No iPhone passcode", sentence: biometric.noPasscodeInSettings))
        }
        if unlockOn, unlockUnusable || unlockNotSetUp {
            faults.append(Fault(row: biometric.name + " not working"))
        } else if unlockOn, unlockStanding == .changed {   // full-18
            faults.append(Fault(row: biometric.name + " changed"))
        }
        return faults
    }

    /// Whether the unlock was never tied to this iPhone's faces or fingers (after a move to a new iPhone), or what it is tied
    /// to can't be read: no PIN screen offers it.
    private var unlockNotSetUp: Bool { unlockStanding == .unbound || unlockStanding == .lasting }

    /// Why the unlock, on, does not work, under its switch; nil while it does.
    var unlockCaption: String? {
        guard unlockOn else { return nil }
        if unlockUnusable { return SettingsView.unlockUnusableCaption(biometric.name) }
        if unlockNotSetUp { return SettingsView.unlockNotSetUpCaption(biometric.name) }
        return unlockStanding == .changed ? SettingsView.unlockChangedCaption(biometric) : nil
    }

    /// Why it is off, where a PIN screen turned it off for changed faces or fingers: plainly, as nothing that is on fails.
    var unlockEndedCaption: String? { !unlockOn && unlockEndedByNewFaces ? SettingsView.unlockEndedCaption(biometric) : nil }

    var securityRow: Row {
        Self.row(securityFaults, good: Row(words: requiresGuidedAccess ? "Guided Access required" : "Guided Access not required"))
    }

    // MARK: iCloud

    /// What iOS says is wrong with the account, while backup or alerts are on: nothing else needs it. The page's Account row says it.
    private var accountFault: Fault? {
        guard backupOn || alertsOn else { return nil }
        guard account != .available, account != .unknown else { return nil }
        // The row's part of the account's own words: "iCloud error - check iCloud in iOS Settings".
        return Fault(row: account.displayName.components(separatedBy: " - ")[0])
    }

    /// Whose account it is, which the page's heading says, and the sentence under it: another than the one verified here, whatever is
    /// switched on, as on Home, since it can be somebody's doing (1.17's review by Mythos, finding 3); or one still to be verified, while
    /// backup or alerts are on.
    private var accessFault: Fault? {
        if anotherAccount { return Fault(row: "Another account") }
        guard backupOn || alertsOn, account == .available || account == .unknown, !verified, !waitsForICloud else { return nil }
        return Fault(row: "Verification needed")
    }

    /// What keeps the alerts of other devices from being shown here, or noticed, in Home's order and words, with what to
    /// do; nil while nothing does, or with the alerts off.
    private var hearingFault: Fault? {
        guard alertsOn else { return nil }
        if notifications.authUndetermined {
            return Fault(row: "Notifications off", sentence: "Alerts from your other devices can't be shown here until you allow notifications.",
                         offersNotifications: true)
        }
        if notifications.authDenied { return Fault(row: "Notifications off", sentence: SettingsView.notificationsRefusedCaption) }
        guard let said = MonitoringEngine.notificationNotice(
            authDenied: false, registrationFailed: notifications.registrationFailed, notifyOtherDevices: true, pro: true,
            timeSensitiveOff: notifications.timeSensitiveOff, scheduledSummary: notifications.scheduledSummary,
            soundsOff: notifications.soundsOff, shownNowhere: notifications.shownNowhere) else { return nil }
        return notifications.registrationFailed
            ? Fault(row: "Can't get alerts", sentence: said)   // what to do is in the sentence, as on Home (A11; BACKLOG 290)
            : Fault(row: "Alerts may be missed", sentence: said + " You can change this under iOS Settings → Apps → Malinois.")
    }

    static let changeFailed = "Last change failed"

    /// The sentence on the notifications for beside their row, in grey, while no other device has been seen: what holds an
    /// alert back. A refusal, and a question never asked, the row says itself.
    var notificationsAside: String? {
        guard !otherDeviceSeen, !notifications.authUndetermined, !notifications.authDenied else { return nil }
        return hearingFault?.sentence
    }

    /// Whether nothing that iOS says of the notifications keeps an alert of another device from being seen here, or noticed.
    var notificationsWork: Bool { hearingFault == nil }

    /// Whether what iOS says of the notifications counts as wrong: the alerts are on, and another device has been seen.
    var notificationsCount: Bool { pro == true && otherDeviceSeen && hearingFault != nil }

    /// Those that count: what is switched on and can't work. What keeps other devices' alerts back counts only once another
    /// device has been seen: there is nothing to hear from one iPhone alone.
    var iCloudFaults: [Fault] {
        guard pro == true else { return [] }
        var faults: [Fault] = []
        if !failedChanges.isEmpty {
            faults.append(Fault(row: Self.changeFailed, sentence: failedChanges.joined(separator: " "), isAChange: true))
        }
        // In Home's order: backup that a settings reset switched off, not the owner (1.17's review by Mythos, finding 6; the page says it
        // beside the switch); then, with backup on, what iOS says of the account, as Home's iCloud row stands above the line on another
        // one; with backup off that line stands alone.
        if backupOffByReset { faults.append(Fault(row: "Backup off")) }
        faults += (backupOn ? [accountFault, accessFault] : [accessFault, accountFault]).compactMap { $0 }
        if backupOn, let refusal {
            faults.append(Fault(row: refusal == .full ? "iCloud full" : "Upload refused",
                                sentence: HomeView.uploadRefusedLine(quota: refusal == .full)))
        }
        // As the arming list: a full iCloud, or an account that is not there, says why already.
        if backupOn, alertsOn, alertSetupOwed, refusal != .full, verified, account.isReady {
            faults.append(Fault(row: "Alerts not set up", sentence: SettingsView.alertSetupOwedCaption))
        }
        if otherDeviceSeen, let hearingFault { faults.append(hearingFault) }
        return faults
    }

    /// Whether the Account row warns: iOS says what is wrong with the account, and something needs it.
    var accountWarns: Bool { pro == true && accountFault != nil }
    /// Whether the page's heading, "Cloud access paused", warns: another account is signed in, or a verification is needed and something
    /// needs it.
    var headingWarns: Bool { pro == true && accessFault != nil }

    /// What the page says under its heading, unless this iPhone only waits for iCloud: that another account is signed in, by the fact
    /// that the row, the heading and Home go by; then what the enrollment has to say of a verification or a save. What it says of the
    /// account itself is what a lookup last found, which iOS may have answered otherwise since (astra-117b-7).
    var accessCaptions: [String] {
        guard anotherAccount else {
            return enrollmentNotice.isEmpty || enrollmentNotice == CloudEnrollment.otherAccountNotice ? [] : [enrollmentNotice]
        }
        let ofTheAccount = ["", CloudEnrollment.otherAccountNotice, CloudEnrollment.notVerifiedYetNotice]
        return [CloudEnrollment.otherAccountNotice] + (ofTheAccount.contains(enrollmentNotice) ? [] : [enrollmentNotice])
    }

    /// What waits for a network, under "Cloud access verified", in the arming list's words; nil where nothing waits for one
    /// (full-112). While this iPhone waits for iCloud itself, that is what it says.
    var networkCaption: String? {
        guard pro == true, backupOn, verified, account.isReady, !online else { return nil }
        return alertsOn ? ArmCheck.noNetworkUploadsLine : ArmCheck.noNetworkUploadsOnlyLine
    }

    /// The last automatic clean-up failed, under its picker; nil without Pro, which it needs.
    var cleanUpCaption: String? { pro == true ? cleanUpFailedAt.map(SettingsView.cleanUpFailedCaption) : nil }

    /// A fault first; then what the owner switched off or what only needs a moment, plain; then the notifications' words,
    /// plain while no other device has been seen; "Access verified" when there is nothing to say.
    var iCloudRow: Row {
        guard let pro else { return Row(words: "") }
        guard pro else { return Row(words: "Backup is Pro") }
        let good: String = !backupOn ? "Backup off"
            : account == .unknown ? account.displayName
            : waitsForICloud ? HomeView.iCloudWaitingRow
            : networkCaption != nil ? "No network"
            : !alertsOn ? "Alerts off"
            : hearingFault?.row ?? "Access verified"
        return Self.row(iCloudFaults, good: Row(words: good))
    }
}

// MARK: - From the app

extension SettingsFacts {
    /// As the app has them now. `cloud` and `enrollment` are what Settings shows: the engine's own, but in a test.
    init(settings: AppSettings, entitlements: ProEntitlements, engine: MonitoringEngine, readings: SettingsReadings,
         cloud: CloudExfiltrator, enrollment: CloudEnrollment) {
        pro = entitlements.hasResolved ? entitlements.proActive : nil
        sensors = settings.enabledSensors
        microphone = readings.microphone
        camera = engine.camera.videoPermission
        readiness = settings.cameraReadiness
        responseMode = settings.responseMode
        captureMode = settings.captureMode
        cameraPosition = settings.cameraPosition
        multiCam = engine.camera.supportsMultiCam
        clipAudio = settings.clipAudio
        cameraHeld = engine.capturePipeline.holdsExpiredCapture
        requiresGuidedAccess = settings.requireGuidedAccess
        passcodeMissing = readings.passcodeMissing
        unlockOn = settings.biometricUnlock
        unlockUnusable = readings.unlockUnusable
        unlockStanding = readings.unlockStanding
        unlockEndedByNewFaces = readings.unlockEndedByNewFaces
        account = cloud.accountState
        verified = enrollment.verified
        waitsForICloud = SettingsView.waitsForICloud(cloud.accountState, verified: enrollment.verified,
                                                     grantStands: enrollment.grantStands,
                                                     saveFailed: enrollment.notice == CloudEnrollment.storageNotice)
        anotherAccount = engine.anotherAccountSignedIn
        enrollmentNotice = enrollment.notice
        alertsAreLocal = entitlements.proActive && MonitoringEngine.alertsAreLocal(
            verified: enrollment.verified, grantStands: enrollment.grantStands, account: cloud.accountState)
        online = readings.online
        backupOn = settings.cloudBackup
        backupOffByReset = !settings.cloudBackup && AppSettings.backupOffByReset
        alertsOn = settings.notifyOtherDevices
        refusal = !engine.cloudRefusalShown ? nil : engine.cloudRefusalNamesFullICloud ? .full : .refused
        alertSetupOwed = engine.alertSetupOwed
        notifications = engine.notificationFacts
        otherDeviceSeen = readings.otherDeviceSeen
        failedChanges = engine.settingsChanges.unseenFailures
        cleanUpFailedAt = settings.cloudRetention.autoMonths == nil ? nil : MonitoringCloudCoordinator.automaticCleanUpFailedAt
    }
}
