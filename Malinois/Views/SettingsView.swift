//
//  SettingsView.swift
//  Malinois
//
//  Tripwires, per-sensor sensitivity, grace period, capture mode, trigger
//  mode, Guided Access enforcement, PIN change, and iCloud status.
//

import AVFoundation
import SwiftUI
import UserNotifications

struct SettingsView: View {
    /// Where Settings' REC row is, for a test (BACKLOG 276's C′).
    static let badgePlace = "Settings"

    /// Texts item 240 tests: "monitoring starts" for "the watch goes live" (the owner, 2026-11-12: "(a), (i), 1 to 4
    /// approved"), and the lawful-use line under "Record audio in clips" (the owner's words, "wording approved").
    static let armingDelayCaption = "Any enabled tripwire fires on its own. Time to set the device down and step away before monitoring starts."
    /// "Alarm on suspected attack"'s caption: what can sound the siren in every mode and what ends it, in words true
    /// without exact timings, which SECURITY.md gives in full (BACKLOG 276's mythos-8, route (b), and its end look's round;
    /// the owner, 2026-12-15: "yes, words approved"). In a build with iCloud; `alarmCaptionWithoutICloud` in one without.
    static let alarmCaption = "Abandon covert mode when the pattern looks like a sophisticated attack. Once this iPhone has had a network while armed, the siren can sound, even in Stealth, when the network stays gone or when a trip is handled with the network gone. With Pro and iCloud backup on, a network failure while sending to iCloud can sound it too, a check of your iCloud account or a later retry included. Your PIN ends it, and so does a lost network's return; after a failed send, it lasts until your PIN while a network still shows. A sensor flood shows the on-screen warning - it sirens only if your response is Siren."
    /// The same in a build with no iCloud (the Simulator, or a build that could not open its iCloud container), where no
    /// send can fail (gpt6.3-astra-f4w7).
    static let alarmCaptionWithoutICloud = "Abandon covert mode when the pattern looks like a sophisticated attack. Once this iPhone has had a network while armed, the siren can sound, even in Stealth, when the network stays gone or when a trip is handled with the network gone. Your PIN ends it, and so does a lost network's return. A sensor flood shows the on-screen warning - it sirens only if your response is Siren."
    /// The caption shown: its failed send only in a build with iCloud (f4w7), whatever Pro and backup say, which it names.
    static func alarmCaptionShown(cloudUnavailable: Bool) -> String {
        cloudUnavailable ? alarmCaptionWithoutICloud : alarmCaption
    }
    /// "Start quiet, then ramp up"'s caption, and its note while "Alarm on suspected attack" is on: that alarm, and in
    /// Siren mode a flood's, starts at full volume (gpt6.3-astra-f4w6; the owner, 2026-12-15: "yes, words approved").
    static let rampCaption = "The alarm opens quietly and rises to full over about 20 seconds, so disarming your own device isn't a jolt. Turn off for maximum volume immediately."
    static let rampAlarmNote = "With “Alarm on suspected attack” on, a suspected attack or a flood of triggers sounds it at full volume at once."
    static func rampCaptionShown(alarmOn: Bool) -> String { alarmOn ? rampCaption + " " + rampAlarmNote : rampCaption }
    /// Where the switch's row and its caption are laid out, for a test of the layout (gpt6.3-astra-f4w8). Debug only.
    static let alarmSwitchFrame = "Alarm on suspected attack: the switch's row"
    static let alarmCaptionFrame = "Alarm on suspected attack: the caption"
    static let audioLawfulUse = "Recording people's voices without their consent is against the law in some places. Check the rules where you use Malinois before turning this on."

    /// The iCloud backup switch's caption (item 115). It also names the iPhone's own backups, which it does not
    /// control (Fable's fable-1 on 1.8 (75)).
    static let backupCaption = "Uploads this iPhone's events, photos and clips to your private iCloud. Off: nothing new uploads (a file already being sent finishes), and events recorded while it is off are never uploaded, even after you turn it back on. Turning it off needs Face ID, Touch ID or your passcode and leaves an entry in your log, also sent to iCloud. While it is off, your other devices get no alerts from this iPhone through iCloud; your paired Apple Watch still gets them directly. This switch does not change your iPhone's own backups (iCloud Backup, or a backup made with a computer), which include Malinois's evidence when they are on."
    /// The alerts switch's name, which a test that lays out Settings presses it by (GPT-6-m4.9).
    static let alertsSwitchAction = "Cross-device alerts"
    /// The Verify iCloud access button's label, under which a test that hosts the screen presses it.
    static let verifyAction = "Verify iCloud access"
    /// The Done button, under which a test that opens Settings from Home closes it.
    static let doneAction = "Settings: Done"
    /// Under the capture Mode picker while the response is Siren and the mode is a clip (W35): Siren's captures are
    /// photos, so the clip settings below it wait for Alert or Stealth.
    static let sirenClipNote = "Siren mode photographs each trigger instead of filming it, so the clip settings apply "
        + "when the response is Alert or Stealth."
    /// The notifications row's button and its answer, as a test that lays out Settings reads them (GPT-6-m4.9).
    static let notificationsAllow = "Allow"
    static let notificationsAllowed = "Allowed"
    /// The Cross-device alerts switch's caption, reported on screen for the tests that read Settings as shown. It names both
    /// paths (item 166's B2, Codex's codex-4): the account's iCloud alerts, which the switch removes for every device, and
    /// each iPhone's own alerts to its watch, which follow that iPhone's switch (ADR 0043). Another iPhone or iPad needs a
    /// PIN and iCloud access verified there, as only then does Malinois ask it for notifications (BACKLOG 286's mythos-2).
    static let alertsCaption = "Alert every device on this iCloud account the moment any of them is triggered - and the moment any of them is disarmed. Turning this off needs fresh device authentication and removes the account's iCloud alerts for every device; turning it on restores them. Another device with alerts on may restore them, and each iPhone keeps sending its own alerts to its own Apple Watch until its own switch is off. Another iPhone or iPad gets these alerts once Malinois on it has a PIN, verified iCloud access and notifications allowed. An Apple Watch gets these alerts after Malinois has been opened on it once."
    /// The Require Guided Access switch's caption, reported on screen for the tests that read Settings as shown. It names
    /// the power-off slider, which Guided Access hides; a forced restart still ends the watch (item 168's deepseek-3: it
    /// said "powering the device off").
    /// Under Settings' sensitivity pickers (item 258's W7; the owner, 2026-11-23: "wording approved").
    static let sensitivityCaption = "Power and Touch have no sensitivity: a cable change or any touch trips them."
    /// Under the Device label: Home's list of the other armed devices goes by name (item 258's W8, Codex-2).
    static let deviceLabelCaption = "Names this device in evidence and on your other devices' Home. Leave blank to use "
        + "the model name shown; give two devices of the same model different labels."
    static let requireGuidedAccessCaption = "Refuse to arm unless Guided Access is on. It's what stops a snoop swiping the app away or using the power-off slider. On by default; while you're still testing, the arming screen can lift it for one arm."
    /// The Security section's footer, reported on screen for the tests that read Settings as shown: that a forced restart
    /// still ends the armed session, which the Require Guided Access caption above does not say, and where Malinois
    /// coaches Guided Access (item 242: B1, gpt6-astra-3, then round q, without repeating that caption; the owner's
    /// "wording approved", 2026-11-14).
    static let guidedAccessFooter = "A forced restart still ends the armed session, even under Guided Access. Malinois coaches you through Guided Access on the arming screen."
    /// The iCloud section's footer on the free tier: Malinois uploads no evidence, but the iPhone's own backups can hold the
    /// evidence (fable-1; it said the evidence was "on this device only").
    static let freeTierNote = "iCloud backup and cross-device alerts are Pro. On the free tier, Malinois uploads no evidence; your iPhone's own backups (iCloud Backup, or a computer) can still include it."
    /// The iCloud Photo & Video Storage caption: the setting acts on every device's photos and clips, so the shortest
    /// one wins (fable-4).
    static let retentionCaption = "Applies to full-resolution photos and clips in iCloud, from all your devices: if they are set differently, the shortest setting wins. Event facts, thumbnails, and arm/disarm records are always kept. Events newer than 30 days are protected. Cleanup may wait until iCloud provides a sufficiently recent timestamp."
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var cloud: CloudExfiltrator
    @EnvironmentObject private var entitlements: ProEntitlements
    @ObservedObject private var enrollment = CloudEnrollment.shared
    @EnvironmentObject private var engine: MonitoringEngine
    @Environment(\.dismiss) private var dismiss

    @State private var showChangePIN = false
    @State private var showPaywall = false
    @State private var showPurgeDialog = false
    @State private var purgeNote: String?
    /// Guided Access blocks leaving the app, which is what the Help links do — tracked so the
    /// section's footer can say so while it is on (same pattern as the PIN pad's caption). It also
    /// greys out Verify iCloud access, whose Face ID / passcode sheet iOS holds until it ends (item 135).
    @State private var gaActive = UIAccessibility.isGuidedAccessEnabled
    /// The microphone permission, re-read after every prompt this screen raises (item 69).
    @State private var micPermission = CameraController.microphonePermission
    /// The camera's answer, for W25 (BACKLOG 265's group 6, part 1 (e)).
    @State private var videoPermission = AVCaptureDevice.authorizationStatus(for: .video)
    /// The notifications permission, for the iCloud section's row (item 69); nil until read.
    @State private var notificationStatus: UNAuthorizationStatus?
    /// The signer, for the signing key's row (item 199); nil where the app sets none (a test's screen).
    @Environment(\.evidenceExporter) private var exporter
    /// The signing key, read from the signer each time Settings opens (item 199); nil until read, and where this iPhone
    /// cannot sign.
    @State private var signingKey: SigningKey?

    var body: some View {
        NavigationStack {
            Form {
                proSection
                sensorsSection
                responseSection
                sensitivitySection
                triggerSection
                captureSection
                securitySection
                iCloudSection
                signingKeySection
                consideringSection
                helpSection
                #if DEBUG
                spikeSection   // development previews/seeders, and item 14's probes with SPIKE14
                #endif
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIAccessibility.guidedAccessStatusDidChangeNotification)) { _ in
                gaActive = UIAccessibility.isGuidedAccessEnabled
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { settings.save(); dismiss() }
                        .reportedAction(Self.doneAction) { settings.save(); dismiss() }
                }
            }
            .sheet(isPresented: $showChangePIN) { ChangePINView().environmentObject(settings) }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .task {
                micPermission = CameraController.microphonePermission
                videoPermission = AVCaptureDevice.authorizationStatus(for: .video)
                notificationStatus = await NotificationPermission.status()
                await cloud.refreshAccountState()
            }
            .task { signingKey = await exporter?.signer.signingKey() }
        }
        // While the camera may still be stopping (a disarm, Test Sensors): its own row, above Done (C′).
        .recordingRowAboveBar(reportedAs: Self.badgePlace, whileLive: engine.camera.isRecordingActivePublisher)
        // Persist even if the sheet is swiped down instead of tapping Done.
        .onDisappear { settings.save() }
    }

    // MARK: - Sections

    @ViewBuilder
    private var proSection: some View {
        Section {
            if entitlements.status == .pro {
                HStack {
                    Label { Text("Malinois Pro") } icon: { CollarIcon(height: 16) }
                    Spacer()
                    Text("Active").foregroundStyle(.green)
                }
            } else if entitlements.status == .earlyAccess {
                // Early-Access (BACKLOG 66): Pro is free and permanent; the row stays a door to
                // the support screen.
                Button { showPaywall = true } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label { Text("Malinois Pro - Early-Access") } icon: { CollarIcon(height: 16) }
                                .font(.body.weight(.semibold))
                            Spacer()
                            Text("Active").foregroundStyle(.green)
                        }
                        let support = "Free and permanent for Early-Access installs. Tap to support the project; it adds nothing you don't already have. \(PaywallView.oneTimeCaption(displayPrice: entitlements.product?.displayPrice))"
                        Text(support)
                            .font(.caption).foregroundStyle(.secondary)
                            .reportedOnScreen(support)
                    }
                }
            } else {
                // Free OR trial — always offer the purchase (buyable during the trial too).
                Button { showPaywall = true } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label {
                                Text(entitlements.status == .trial ? "Malinois Pro - trial" : "Unlock Malinois Pro")
                            } icon: {
                                CollarIcon(height: 16)
                            }
                            .font(.body.weight(.semibold))
                            Spacer()
                            if entitlements.status == .trial, let d = entitlements.trialDaysRemaining {
                                Text("\(d)d left").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        let price = PaywallView.oneTimeCaption(displayPrice: entitlements.product?.displayPrice)
                        let offer = entitlements.status == .trial
                            ? "Everything's unlocked during your trial. Buy now to keep it. \(price)"
                            : "iCloud backup, cross-device alerts, both cameras, longer clips, and the sound tripwire. \(price)"
                        Text(offer)
                            .font(.caption).foregroundStyle(.secondary)
                            .reportedOnScreen(offer)
                    }
                }
            }
        }
    }

    private var sensorsSection: some View {
        Section {
            // Touch has no switch (item 83, ADR 0015): its row follows the switchable ones.
            MainActorForEach(SensorType.tripwires.filter { $0 != .touch }) { sensor in
                Toggle(isOn: binding(for: sensor)) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Label(sensor.displayName, systemImage: sensor.iconName)
                                .reportedOnScreen("Tripwire: " + sensor.displayName)   // for a test to read
                            if SensorType.proTripwires.contains(sensor) { proMark }
                            if SensorType.proTripwires.contains(sensor) && !entitlements.proActive { proTag }
                        }
                        Text(sensor.summary)
                            .font(.caption).foregroundStyle(.secondary)
                        // A Pro tripwire switched on without Pro is stored but clamped off at
                        // arm time (`effectiveSensors`). Without this the toggle reads ON and
                        // the sensor never runs — the user believes they are covered and a
                        // clean log reads as "nothing happened". The saved choice is
                        // deliberately kept, per "store intent, clamp at use", so say so.
                        if sensor.isInertWithoutPro(enabled: settings.isEnabled(sensor),
                                                    pro: entitlements.proActive) {
                            Label("On, but not running - \(sensor.displayName) needs Pro. Your choice is saved and resumes if you upgrade.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        if sensor == .audio, settings.isEnabled(.audio), micPermission == .denied {
                            Label("Microphone access is off for Malinois in iOS Settings, so the Sound tripwire can't listen. Allow Microphone under iOS Settings → Apps → Malinois.",
                                  systemImage: "mic.slash")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        } else if sensor == .audio, settings.isEnabled(.audio), let words = Self.soundCaption(mic: micPermission) {
                            Label(words, systemImage: "mic.slash")   // W2 (BACKLOG 265's group 6, part 1 (e))
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .reportedOnScreen(words)
                        }
                        if sensor == .vision, settings.isEnabled(.vision) {
                            Text(CameraChoice.faceDownVisionHint)
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            touchRow
        } header: {
            Text("Tripwires")
        } footer: {
            Text("Any enabled tripwire fires on its own. Vision runs only while the camera is warm; on battery the other tripwires still cover you.")
        }
    }

    /// Touch, shown but not switchable (item 83, ADR 0015): nothing benign touches the armed
    /// screen, and Touch is what photographs whoever opens the disarm pad, so turning it off
    /// only ever removed protection.
    private var touchRow: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Label(SensorType.touch.displayName, systemImage: SensorType.touch.iconName)
                Text(SensorType.touch.summary)
                    .font(.caption).foregroundStyle(.secondary)
                Text("Anything that touches the armed screen is a person, so Touch can't be switched off.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Text("Always on")
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// The Pro mark beside a Pro-gated control (owner's ask, 2026-09-04): the collar, small,
    /// shown whether or not Pro is active — it says what the control is, not whether it is
    /// locked; the "PRO" pill below still says locked.
    private var proMark: some View {
        CollarIcon(height: 12).accessibilityLabel("Pro")
    }

    /// Small "PRO" pill for a Pro-gated control.
    private var proTag: some View {
        Text("PRO")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
            .foregroundStyle(.tint)
    }

    private var sensitivitySection: some View {
        Section("Sensitivity") {
            // Not Touch, which trips at any contact whatever the setting (item 258's Codex-7).
            MainActorForEach(SensorType.sensitivityPickers) { sensor in
                Picker(selection: sensitivityBinding(for: sensor)) {
                    ForEach(Sensitivity.allCases) { @Sendable in Text($0.displayName).tag($0) }
                } label: {
                    Label(sensor.displayName, systemImage: sensor.iconName)
                }
                .reportedOnScreen("Sensitivity: " + sensor.displayName)
            }
            Text(Self.sensitivityCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .reportedOnScreen(Self.sensitivityCaption)
        }
    }

    private var triggerSection: some View {
        Section {
            Stepper(value: Binding(
                get: { settings.gracePeriodSeconds },
                set: { settings.gracePeriodSeconds = $0 }), in: 5...120, step: 5) {
                Text("Arming Grace Period: \(settings.gracePeriodSeconds)s")
            }
            // Under Arming by the owner's ruling (2026-09-05): a whole-watch behaviour that
            // overrides the response mode — Stealth included — rather than a response setting.
            // The switch on the line of its title, the caption a text of its own below it (gpt6.3-astra-f4w8): as the
            // switch's label, the whole caption put the switch mid-caption at the largest text sizes, its title out of
            // sight.
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Alarm on suspected attack", isOn: Binding(
                    get: { settings.jammingResponse },
                    set: { settings.jammingResponse = $0 }))
                    .reportedFrame(Self.alarmSwitchFrame)
                ReportedCaption(text: Self.alarmCaptionShown(cloudUnavailable: cloud.cloudUnavailable))
                    .reportedFrame(Self.alarmCaptionFrame)
            }
        } header: {
            Text("Arming")
        } footer: {
            Text(Self.armingDelayCaption)
        }
    }

    private var responseSection: some View {
        Section {
            // Two pickers on this screen are labelled "Mode" (this one and Capture's); the
            // section headers carry the context for sighted users, the accessibility labels
            // carry it for VoiceOver (owner's renames, 2026-09-05).
            Picker(selection: Binding(
                get: { settings.responseMode },
                set: { settings.responseMode = $0 })) {
                ForEach(ResponseMode.allCases) { @Sendable in Text($0.displayName).tag($0) }
            } label: {
                Text("Mode")
            }
            .accessibilityLabel("Response mode")
            if settings.responseMode.showsMessage {
                VStack(alignment: .leading, spacing: 4) {
                    Text("On-screen message").font(.caption).foregroundStyle(.secondary)
                    TextField("Message", text: Binding(
                        get: { settings.alertMessage },
                        set: { settings.alertMessage = $0 }), axis: .vertical)
                        .lineLimit(1...3)
                }
            }
            ReportedCaption(text: responseCaption)

            if settings.responseMode == .siren {
                Toggle(isOn: Binding(
                    get: { settings.sirenRampUp },
                    set: { settings.sirenRampUp = $0 })) {
                    VStack(alignment: .leading) {
                        Text("Start quiet, then ramp up")
                        ReportedCaption(text: Self.rampCaptionShown(alarmOn: settings.jammingResponse))
                    }
                }
            }

        } header: {
            Text("Tripwire Response")
        } footer: {
            if settings.responseMode == .siren {
                Text("iOS gives no app control of the hardware volume buttons, so the alarm plays at whatever the media volume is. For Siren mode, turn OFF Volume Buttons in Guided Access → Options so it can't be turned down while armed.")
            }
        }
    }

    private var clipAudioCaption: String {
        Self.clipAudioCaption(clipAudio: settings.clipAudio, mic: micPermission, bothShown: clipAudioBothShown)
    }

    /// Whether the caption under Record audio in clips is a warning now (BACKLOG 273 (2)).
    private var clipAudioCaptionWarnsNow: Bool {
        Self.clipAudioCaptionWarns(clipAudio: settings.clipAudio, mic: micPermission, bothShown: clipAudioBothShown)
    }

    /// Whether the caption under Record audio in clips is Both's.
    private var clipAudioBothShown: Bool {
        Self.bothCaptionShown(saved: settings.cameraPosition, pro: entitlements.proActive, multiCam: multiCam)
    }

    /// Whether this iPhone records both cameras at once, as the engine's camera answers it for the arm: the hardware's
    /// answer on a phone, a test's own camera in a test.
    private var multiCam: Bool { engine.camera.supportsMultiCam }

    /// Pure (unit-tested; BACKLOG 265's group 6, part 1 (e)): the caption under Record audio in clips: W29 with the
    /// camera the armed session would use on Both, each of its pieces made of words only it has, which the release checks
    /// look for; while off, W30 with the microphone never asked, W32 or W33 once it is answered; W1 with it on and the
    /// microphone never asked.
    static func clipAudioCaption(clipAudio: Bool, mic: CameraController.MicrophonePermission, bothShown: Bool) -> String {
        if bothShown {
            return "With the camera on Both, clips of both cameras are video only: recording both cameras at once leaves no "
                + "room for the microphone. If the iPhone can't run the two cameras at once, the front camera records alone, "
                + "and its clip can have sound if this is on and the microphone is allowed. If one camera's recording fails or "
                + "stops while both run, the other's clip is saved, without sound."
        }
        switch (clipAudio, mic) {
        case (false, .undetermined):
            return "Clips are video only. Turn this on to add sound from the microphone; iOS asks for microphone access the "
                + "first time you turn it on with Guided Access off."
        case (false, .granted):
            return "Clips are video only. Turn this on to add sound from the microphone."
        case (false, .denied):
            return "Clips are video only. Microphone access is off for Malinois in iOS Settings, so turning this on adds no "
                + "sound until you allow it under iOS Settings → Apps → Malinois."
        case (true, .denied):
            return "Microphone access is off for Malinois in iOS Settings, so clips stay video only until you allow it under iOS Settings → Apps → Malinois."
        case (true, .undetermined):
            return "Microphone access hasn't been allowed yet, so clips have no sound. Malinois asks for it at an ARM tap "
                + "that needs it, with Guided Access off."
        case (true, .granted):
            return "Clips include sound from the microphone."
        }
    }

    /// Pure (unit-tested; BACKLOG 273 (2), RULED 2026-12-11): whether the caption under Record audio in clips is a
    /// warning, drawn in orange as W2 and W25 are: the switch on with the microphone never asked (W1) or turned off for
    /// Malinois. Every other caption, Both's included, is grey: nothing the owner switched on fails there.
    static func clipAudioCaptionWarns(clipAudio: Bool, mic: CameraController.MicrophonePermission, bothShown: Bool) -> Bool {
        !bothShown && clipAudio && mic != .granted
    }

    /// What the caption's colour tells a test that lays Settings out, never drawn (a unit test reads no colour from a
    /// laid-out screen; `ClipAudioCaption` is drawn in its colour for one).
    static func clipAudioCaptionReport(warns: Bool) -> String { "Record audio in clips: caption in " + (warns ? "orange" : "grey") }

    /// Pure (unit-tested; part 1 (g)): whether the Both caption shows: the camera the armed session would use is Both (Pro's,
    /// so a free phone uses the front camera) on a phone that records both cameras at once, not the saved choice alone.
    static func bothCaptionShown(saved: CameraChoice, pro: Bool, multiCam: Bool) -> Bool {
        AppSettings.effectiveCamera(saved, pro: pro) == .both && multiCam
    }

    /// Pure (unit-tested): the caption under the Camera picker with Both saved: on a phone that records both cameras at
    /// once, the two cameras' sentence only when the armed session would use Both (Pro's: a free phone uses the front
    /// camera, as Settings' footer says; the end look's astra-4); on one that cannot, that Both captures the front camera
    /// only; nil otherwise.
    static func bothPickerCaption(saved: CameraChoice, pro: Bool, multiCam: Bool, clip: Bool) -> String? {
        guard saved == .both else { return nil }
        guard multiCam else { return "This device doesn't support multi-cam - “Both” will capture the front camera only." }
        guard AppSettings.effectiveCamera(saved, pro: pro) == .both else { return nil }
        return clip ? "Captures the front and rear cameras simultaneously. Video only; clips of both cameras will not contain audio."
                    : "Captures the front and rear cameras simultaneously."
    }

    /// Pure (unit-tested; part 1 (e)): W2 under the Sound tripwire, the microphone never asked; nil otherwise.
    static func soundCaption(mic: CameraController.MicrophonePermission) -> String? {
        guard mic == .undetermined else { return nil }
        return "Microphone access hasn't been allowed yet, so the Sound tripwire can't listen. Malinois asks for it at an "
            + "ARM tap that needs it, with Guided Access off."
    }

    /// Pure (unit-tested; part 1 (e)): W25 under Camera, the camera never asked; nil otherwise.
    static func cameraCaption(video: AVAuthorizationStatus) -> String? {
        guard video == .notDetermined else { return nil }
        return "Camera access hasn't been allowed yet, so no photo or clip can be captured. Malinois asks for it at an ARM "
            + "tap that needs it, with Guided Access off."
    }

    /// Pure (unit-tested; part 1 (b)): whether switching a setting on asks iOS for the microphone: never under Guided
    /// Access, where a blocked question could be taken for a refusal.
    static func asksForMicrophone(switchedOn: Bool, guidedAccessOn: Bool) -> Bool { switchedOn && !guidedAccessOn }

    /// Asks iOS for the microphone if it has never been asked, then re-reads the answer for
    /// the captions that depend on it (item 69).
    private func requestMicrophone() {
        Task {
            _ = await CameraController.requestMicrophoneAccessIfUndetermined()
            micPermission = CameraController.microphonePermission
        }
    }

    private var responseCaption: String {
        Self.responseCaption(for: settings.responseMode, alarmOn: settings.jammingResponse)
    }

    /// The caption under the response mode's picker (unit-tested: the words must say what the code does).
    nonisolated static func responseHint(for mode: ResponseMode) -> String {
        switch mode {
        case .alert:   return "Evidence is captured silently, then a warning appears on screen - a deterrent that also serves as the disarm prompt."
        case .stealth: return "Covert: no warning appears and the screen stays dark, apart from the REC badge and the iOS recording indicator while the camera records. Evidence is still captured, and uploaded when iCloud backup is on (Pro)."
        case .siren:   return "Captures evidence, shows the warning, and sounds a loud alarm (plays even on silent) until the tamper stops or you disarm."
        }
    }

    /// The note after each hint while "Alarm on suspected attack" is on: what that switch adds in the mode
    /// (gpt6.3-astra-f4w1, f4w6; the owner, 2026-12-15: "yes, words approved"). With it off, each hint is true as it is.
    /// The setting's name in quotes since the follow-up look's last round, as in Siren mode's line on the arming list.
    nonisolated static func alarmNote(for mode: ResponseMode) -> String {
        switch mode {
        case .alert:   return "With “Alarm on suspected attack” on, a suspected attack also sounds the siren."
        case .stealth: return "With “Alarm on suspected attack” on, a suspected attack still lights the screen with a warning and sounds the siren, and a flood of triggers shows a warning."
        case .siren:   return "With “Alarm on suspected attack” on, a suspected attack sounds it at full volume until your PIN or a lost network's return."
        }
    }

    /// The caption shown under the picker: the mode's hint, and its note while the switch is on.
    nonisolated static func responseCaption(for mode: ResponseMode, alarmOn: Bool) -> String {
        alarmOn ? responseHint(for: mode) + " " + alarmNote(for: mode) : responseHint(for: mode)
    }

    private var captureSection: some View {
        Section {
            // The camera lives HERE, not under Tripwires: it isn't a tripwire, and
            // sitting beside Vision made it read like one (owner request, 2026-08-23).
            Toggle(isOn: binding(for: .camera)) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(SensorType.camera.displayName, systemImage: SensorType.camera.iconName)
                    Text(SensorType.camera.summary)
                        .font(.caption).foregroundStyle(.secondary)
                    if settings.isEnabled(.camera), let words = Self.cameraCaption(video: videoPermission) {
                        Text(words)   // W25 (BACKLOG 265's group 6, part 1 (e))
                            .font(.caption).foregroundStyle(.orange)
                            .reportedOnScreen(words)
                    }
                }
            }
            Picker(selection: Binding(
                get: { settings.captureMode },
                set: { settings.captureMode = $0 })) {
                ForEach(CaptureMode.allCases) { @Sendable in Text($0.displayName).tag($0) }
            } label: {
                // No collar on this row or the Camera row (owner, 2026-09-05): not every option
                // in these pickers is Pro, and the mark read as if the whole picker were. The
                // footer still names the Pro options while Pro is inactive.
                Text("Mode")
            }
            .accessibilityLabel("Capture mode")
            if settings.responseMode == .siren, settings.captureMode.isClip {
                Text(Self.sirenClipNote)   // W35: the clip settings below do not apply in Siren mode
                    .font(.caption).foregroundStyle(.orange)
                    .reportedOnScreen(Self.sirenClipNote)
            }
            if settings.captureMode.isClip {
                // Off by default (owner ruling, 2026-09-05): clips are video only until the
                // owner adds sound, and that is the moment iOS asks for the microphone.
                Toggle(isOn: Binding(
                    get: { settings.clipAudio },
                    set: { on in
                        settings.clipAudio = on
                        if Self.asksForMicrophone(switchedOn: on, guidedAccessOn: UIAccessibility.isGuidedAccessEnabled) {
                            requestMicrophone()
                        }
                    })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Record audio in clips")
                        ClipAudioCaption(text: clipAudioCaption, warns: clipAudioCaptionWarnsNow)   // BACKLOG 273 (2)
                        Text(Self.audioLawfulUse)
                            .font(.caption).foregroundStyle(.secondary)
                            .reportedOnScreen(Self.audioLawfulUse)
                    }
                }
            }
            Picker(selection: Binding(
                get: { settings.cameraPosition },
                set: { settings.cameraPosition = $0 })) {
                // Rear and Auto serve the Vision tripwire's setup only (ADR 0012).
                ForEach(CameraChoice.allCases.filter { settings.isEnabled(.vision) || !$0.needsVision }) { @Sendable in
                    Text($0.displayName).tag($0)
                }
            } label: {
                Text("Camera")
            }
            if !settings.isEnabled(.vision) {
                Text("Rear and Auto appear when the Vision tripwire is on: the rear camera is only worth using while the camera is watching the room, as with a phone lying face down.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let caption = settings.cameraPosition.pickerCaption {
                Text(caption)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let caption = Self.bothPickerCaption(saved: settings.cameraPosition, pro: entitlements.proActive,
                                                    multiCam: multiCam, clip: settings.captureMode.isClip) {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(multiCam ? Color.secondary : Color.orange)
                    .reportedOnScreen(caption)
            }
            Picker("Battery mode", selection: Binding(
                get: { settings.cameraReadiness },
                set: { settings.cameraReadiness = $0 })) {
                ForEach(CameraReadiness.allCases) { @Sendable in Text($0.displayName).tag($0) }
            }
            Text(settings.cameraReadiness.summary)
                .font(.caption).foregroundStyle(.secondary)
            Picker("Illumination", selection: Binding(
                get: { settings.illumination },
                set: { settings.illumination = $0 })) {
                ForEach(IlluminationMode.allCases) { @Sendable in Text($0.displayName).tag($0) }
            }
            Text("Lights the shot (screen flash front / LED rear) so evidence isn't black. Auto only fires in dim light; Off = full stealth.")
                .font(.caption).foregroundStyle(.secondary)
        } header: {
            Text("Capture")
        } footer: {
            if !entitlements.proActive {
                Text("“Both” cameras and 5-second / until-clear clips are Pro. The free tier captures a single camera and up to a 3-second clip.")
            }
        }
    }

    private var securitySection: some View {
        Section {
            Button("Change PIN") { showChangePIN = true }
            Toggle(isOn: Binding(
                get: { settings.requireGuidedAccess },
                set: { settings.requireGuidedAccess = $0 })) {
                VStack(alignment: .leading) {
                    Text("Require Guided Access")
                    Text(Self.requireGuidedAccessCaption)
                        .font(.caption).foregroundStyle(.secondary)
                        .reportedOnScreen(Self.requireGuidedAccessCaption)
                }
            }
            Toggle(isOn: Binding(
                get: { settings.scramblePINPad },
                set: { settings.scramblePINPad = $0 })) {
                VStack(alignment: .leading) {
                    Text("Scramble PIN pad")
                    Text("Randomizes the disarm keypad each time, so someone watching can't learn your PIN from finger positions. Slower to enter - leave off if you rely on muscle memory.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: Binding(
                get: { settings.biometricUnlock },
                set: { BiometricBinding.setUnlock($0, settings: settings) })) {   // bound to the enrolled set (ADR 0056)
                VStack(alignment: .leading) {
                    Text(BiometricKind.current.unlockToggleTitle)
                    Text(BiometricKind.current.unlockToggleCaption)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Security")
        } footer: {
            Text(Self.guidedAccessFooter)
                .reportedOnScreen(Self.guidedAccessFooter)
        }
    }

    private var iCloudSection: some View {
        Section {
            if entitlements.proActive {
                VStack(alignment: .leading, spacing: 8) {
                    Text(enrollment.verified ? "Cloud access verified" : "Cloud access paused")
                        .font(.headline)
                    if !enrollment.notice.isEmpty {   // none once the verification is lost (h3)
                        Text(enrollment.notice).font(.caption).foregroundStyle(.secondary)
                            .reportedOnScreen(enrollment.notice)
                    }
                    if !enrollment.verified {
                        Button(enrollmentBusy ? "Verifying…" : Self.verifyAction) { verifyTapped() }
                        .reportedAction(Self.verifyAction) { verifyTapped() }
                        .disabled(!Self.verifyAvailable(guidedAccess: gaActive, busy: enrollmentBusy,
                                                        disarmed: engine.state == .disarmed,
                                                        enrollmentDamaged: enrollment.isDamaged))
                        Text(Self.verifyCaption(guidedAccess: gaActive))
                            .font(.caption).foregroundStyle(.secondary)
                        if let verifyNote {   // no account named before the device check (ADR 0113)
                            Text(verifyNote).font(.caption).foregroundStyle(.orange)
                                .reportedOnScreen(verifyNote)
                        }
                    }
                }
                .onChange(of: cloud.accountState) { verifyNote = nil }   // said of the account as it was
            }
            HStack {
                Text("Account")
                Spacer()
                Text(cloud.accountState.displayName)
                    .foregroundStyle(cloud.accountState.isReady ? .green : .orange)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Device label").font(.caption).foregroundStyle(.secondary)
                // The placeholder IS the effective default (owner's ask, 2026-08-30): an
                // empty field shows exactly what the device will be called, in placeholder
                // grey — the standard type-to-override idiom — instead of a hypothetical
                // example beside a caption explaining the real fallback.
                TextField(DeviceInfo.marketingName(forIdentifier: DeviceInfo.modelIdentifier),
                          text: Binding(
                    get: { settings.deviceLabel },
                    set: { settings.deviceLabel = $0 }))
                Text(Self.deviceLabelCaption)
                    .font(.caption).foregroundStyle(.secondary)
                    .reportedOnScreen(Self.deviceLabelCaption)
            }
            if entitlements.proActive {   // item 115
                Toggle(isOn: Binding(
                    get: { settings.cloudBackup },
                    set: { applyCloudBackup($0) })) {
                    VStack(alignment: .leading) {
                        HStack { Text("iCloud backup"); proMark }
                        Text(Self.backupCaption)
                            .font(.caption).foregroundStyle(.secondary)
                            .reportedOnScreen(Self.backupCaption)
                    }
                }
                .disabled(backupControlBusy || engine.state != .disarmed)
                if let backupNote {
                    Text(backupNote).font(.caption).foregroundStyle(.orange)
                }
            }
            Toggle(isOn: Binding(
                get: { settings.notifyOtherDevices },
                set: { applyCrossDeviceAlerts($0) })) {
                VStack(alignment: .leading) {
                    HStack { Text(Self.alertsSwitchAction); proMark }
                    Text(Self.alertsCaption)
                        .font(.caption).foregroundStyle(.secondary)
                        .reportedOnScreen(Self.alertsCaption)
                }
            }
            .disabled(cloudControlBusy)
            .reportedAction(Self.alertsSwitchAction) { applyCrossDeviceAlerts(!settings.notifyOtherDevices) }
            if let subscriptionNote {
                Text(subscriptionNote).font(.caption).foregroundStyle(.orange)
            }
            if entitlements.proActive {
                TestAlertRow(engine: engine, showsCaption: true)   // ADR 0102
                    .disabled(cloudControlBusy)   // not while the switch's change runs (GPT-6-m3.11)
            }
            // The notifications ask lives here too (owner, 2026-09-05): Home shows it only once
            // another device's evidence has arrived, and its Hide button points here.
            if entitlements.proActive, let notificationStatus {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Notifications on this device")
                        Spacer()
                        switch notificationStatus {
                        case .authorized, .provisional, .ephemeral:
                            Text(Self.notificationsAllowed).foregroundStyle(.green)
                                .reportedOnScreen(Self.notificationsAllowed)
                        case .denied:
                            Text("Off").foregroundStyle(.orange)
                        default:
                            Button(Self.notificationsAllow) { allowNotifications() }
                                .font(.caption.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
                                .reportedAction(Self.notificationsAllow) { allowNotifications() }
                        }
                    }
                    Text(notificationStatus == .denied
                         ? "Alerts from your other devices can't be shown here until you allow Notifications for Malinois under iOS Settings → Apps → Malinois."
                         : "Needed only to show alerts from your other devices on this one; arming never needs it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker(selection: Binding(
                get: { settings.cloudRetention },
                set: { settings.cloudRetention = $0 })) {
                ForEach(CloudRetention.allCases) { @Sendable in Text($0.displayName).tag($0) }
            } label: {
                HStack { Text("iCloud Photo & Video Storage"); proMark }
            }
            Text(Self.retentionCaption)
                .font(.caption).foregroundStyle(.secondary)
            if settings.cloudRetention == .manual {
                Button("Free up iCloud space…") { showPurgeDialog = true }
                    .reportedAction("Free up iCloud space…") { showPurgeDialog = true }
                    .confirmationDialog("Delete full-resolution photos and clips from iCloud?",
                                        isPresented: $showPurgeDialog, titleVisibility: .visible) {
                        purgeChoice(1)
                        purgeChoice(3)
                        purgeChoice(6)
                        purgeChoice(12)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Event facts, thumbnails, and arm/disarm records are kept. Nothing newer than 30 days can be deleted. This cannot be undone.")
                    }
                    // A test that lays Settings out presses the six months' choice (item 235's A10).
                    .reportedDialog("Delete full-resolution photos and clips from iCloud?", isPresented: $showPurgeDialog,
                                    button: "Older than 6 months: Delete full-resolution photos and clips from iCloud?") {
                        Task { await runPurge(monthsOld: 6) }
                    }
            }
            if let purgeNote {
                Text(purgeNote).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            HStack { Text("iCloud"); proMark }
        } footer: {
            if !entitlements.proActive {
                Text(Self.freeTierNote)
            }
        }
    }

    @State private var subscriptionNote: String?
    @State private var backupControlBusy = false
    @State private var backupNote: String?
    @State private var cloudControlBusy = false
    @State private var enrollmentBusy = false
    @State private var verifyNote: String?

    /// Verify iCloud access: the engine's verification, as the first run's step runs it, and the no-account line when
    /// iCloud named no account before the device check (ADR 0113).
    private func verifyTapped() {
        enrollmentBusy = true
        Task {
            let outcome = await engine.verifyCloudAccess()
            verifyNote = outcome == .unavailable ? FirstRunVerification.noAccountLine : nil
            enrollmentBusy = false
        }
    }

    /// Whether Verify iCloud access can be tapped (item 135): only while disarmed, not already verifying, and with
    /// Guided Access off. Under Guided Access iOS holds the Face ID / passcode sheet until it ends (BACKLOG 44) and
    /// `CloudEnrollment.deviceAuthentication` refuses at once, so a tap would do nothing visible.
    nonisolated static func verifyAvailable(guidedAccess: Bool, busy: Bool, disarmed: Bool,
                                            enrollmentDamaged: Bool = false) -> Bool {
        !busy && disarmed && !guidedAccess && !enrollmentDamaged   // a damaged record: it cannot succeed (ADR 0113)
    }

    /// The line under Verify iCloud access (item 135): while Guided Access is on, why the button is greyed out.
    nonisolated static func verifyCaption(guidedAccess: Bool) -> String {
        guidedAccess
            ? "End Guided Access to verify: iOS holds Face ID and passcode prompts until it ends."
            : "Uses Face ID, Touch ID, or your device passcode. End Guided Access before verifying. Evidence already tied to another or unknown account stays local."
    }

    /// iCloud backup (item 115): off needs fresh device authentication, then the engine records it
    /// before uploads stop; on needs nothing. The engine changes it only while disarmed, checked
    /// again after Face ID (item 116).
    private func applyCloudBackup(_ enabled: Bool) {
        guard !backupControlBusy, enabled != settings.cloudBackup else { return }
        backupNote = nil
        guard !enabled else {
            if !engine.setCloudBackup(true) { backupNote = "iCloud backup is still off: it can be changed only while disarmed." }
            return
        }
        backupControlBusy = true
        Task {
            defer { backupControlBusy = false }
            guard await CloudEnrollment.deviceAuthentication("Turn off iCloud backup for Malinois") else {
                backupNote = "iCloud backup is still on: turning it off needs Face ID, Touch ID or your passcode, with Guided Access ended."
                return
            }
            if !engine.setCloudBackup(false) { backupNote = "iCloud backup is still on: it can be changed only while disarmed." }
        }
    }

    /// The notifications row's Allow: iOS's prompt, then its answer in the row and Home's line.
    private func allowNotifications() {
        Task {
            await NotificationPermission.requestIfUndetermined()
            self.notificationStatus = await NotificationPermission.status()
            await engine.refreshNotificationHealth()   // Home's line (gemini-4-neon-m2.4)
        }
    }

    /// The switch controls account subscriptions. OFF requires fresh device authentication;
    /// save the local preference only after the server confirms, so cancellation changes nothing.
    private func applyCrossDeviceAlerts(_ enabled: Bool) {
        guard !cloudControlBusy else { return }
        guard entitlements.proActive else {
            settings.notifyOtherDevices = enabled
            settings.save()
            return
        }
        cloudControlBusy = true
        subscriptionNote = nil
        Task {
            defer { cloudControlBusy = false }
            let landed = await Self.changeCrossDeviceAlerts(
                to: enabled, ask: { await NotificationPermission.requestIfUndetermined() },
                readAgain: {   // the row and Home's line (gemini-4-neon-m2.4, GPT-6-m3.2)
                    notificationStatus = await NotificationPermission.status()
                    await engine.refreshNotificationHealth()
                },
                change: { await engine.changeCrossDeviceAlerts($0) })   // it answers for the alert setup (GPT-6-m5.6)
            if landed {
                settings.notifyOtherDevices = enabled
                settings.save()
            } else {
                subscriptionNote = "iCloud could not confirm the change. Your local preference is unchanged; retry after verifying iCloud access and ending Guided Access. Turning alerts off requires device authentication. A failed cloud request may have changed some subscriptions."
            }
        }
    }

    /// The switch's change, in its order: turned on, iOS's notification permission asked first if it never was, and the
    /// notifications read again at once (`readAgain`), whatever iCloud then answers, so the row below and Home no longer
    /// offer "Allow" after the owner's answer (GPT-6-m3.2); then the change in iCloud (`change`). Answers whether it
    /// landed.
    static func changeCrossDeviceAlerts(to enabled: Bool, ask: () async -> Void, readAgain: () async -> Void,
                                        change: (Bool) async -> Bool) async -> Bool {
        if enabled {
            await ask()
            await readAgain()
        }
        return await change(enabled)
    }

    /// BACKLOG 14's demand-check line, added at the owner's direction (2026-08-30). The
    /// feature was spiked to completion and then DEFERRED (2026-09-01: it closes only the
    /// quiet PIN path, which 1.3 makes loud instead), so this line is now the reopen gate's
    /// instrument — support@ asks are what bring item 14 back. Honest tense: no "Planned".
    /// Deliberately text-only even now that the Help section below carries the app's
    /// outbound links (item 21): this is a survey line, not a support surface, and its
    /// address is the same support@ every other user-facing surface shows — copyable, not
    /// tappable.
    private var consideringSection: some View {
        Section {
            Text("Hardware-key disarm - Malinois couldn't be disarmed without a physical security key you enroll (NFC or USB-C). The hard parts are proven on our test devices; whether it ships depends on demand. If you'd use it, email support@comptonemail.com and say so.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("Considering")
        }
    }

    /// The signing key (item 199; the owner's approved words in `SigningKeyRow`): a certified key's ID as the verifier
    /// prints a key, with Copy for the whole ID, so the owner can give it to someone before sending a ZIP; before Apple has
    /// certified a key, that it waits for Apple. No row where this iPhone cannot sign. The footer names "these eight
    /// characters", so it shows only under a certified key.
    @ViewBuilder
    private var signingKeySection: some View {
        if let signingKey {
            Section {
                if let whole = SigningKeyRow.copyText(signingKey) {
                    HStack {
                        Text(SigningKeyRow.title)
                        Spacer()
                        Text(SigningKeyRow.value(signingKey))
                            .font(.body.monospaced())
                            .foregroundStyle(.secondary)
                        Button(SigningKeyRow.copy) { UIPasteboard.general.string = whole }
                            .buttonStyle(.borderless)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(SigningKeyRow.title)
                        Text(SigningKeyRow.value(signingKey))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                if SigningKeyRow.copyText(signingKey) != nil {
                    Text(SigningKeyRow.footer)
                }
            }
        }
    }

    /// BACKLOG 21: the app's only outbound links — Help & FAQ, the privacy policy, and the
    /// public source — at the foot of Settings. Settings is PIN-gated and reachable only
    /// while disarmed, so leaving the app from here is harmless; never put a link on
    /// `ArmedView`, where leaving is exactly what Guided Access exists to prevent. Under
    /// Guided Access a tap silently does nothing, so the footer says so and every row offers
    /// copy-the-address as the way out. The destinations live in `AppLinks`, pinned by test.
    private var helpSection: some View {
        Section {
            MainActorForEach(AppLinks.rows) { row in
                Link(destination: row.url) {
                    Label(row.title, systemImage: row.symbol)
                }
                .contextMenu {
                    Button("Copy link", systemImage: "doc.on.doc") {
                        UIPasteboard.general.url = row.url
                    }
                }
            }
        } header: {
            Text("Help")
        } footer: {
            Text(AppLinks.footer(guidedAccessActive: gaActive))
        }
    }

    /// The purge dialog's choice for photos and clips older than `months` (item 246: four buttons rather than a loop, as
    /// a fixed list needs none).
    private func purgeChoice(_ months: Int) -> some View {
        Button("Older than \(months) month\(months == 1 ? "" : "s")", role: .destructive) {
            Task { await runPurge(monthsOld: months) }
        }
    }

    /// The Manual retention mode's explicit purge (32.R2). The 30-day protection floor is
    /// enforced by the cloud entry point using server dates, independent of the phone clock.
    /// Through the engine, which writes its entry in the Event Log (item 235's A10).
    private func runPurge(monthsOld months: Int) async {
        guard entitlements.proActive else { return }
        purgeNote = "Deleting…"
        let result = await engine.freeUpICloudSpace(monthsOld: months)
        purgeNote = Self.purgeNote(result)
    }

    /// What Settings says once a purge has run: the events of which iCloud deleted a full photo or clip, as the Event Log's
    /// entry counts them, a name already gone counting for none; when part failed, that count with the failure's words,
    /// or the failure's words alone when nothing was confirmed deleted (ADR 0117; the owner's approved words, 2026-12-14).
    static func purgeNote(_ result: CloudExfiltrator.CloudPurgeResult) -> String {
        let deleted = "Deleted full media from \(result.eventsDeleted) event(s)."
        let failed = "Some records couldn't be deleted - check iCloud and try again."
        guard result.failed else { return deleted }
        return result.eventsDeleted > 0 ? deleted + " " + failed : failed
    }

    // MARK: - Bindings

    private func binding(for sensor: SensorType) -> Binding<Bool> {
        Binding(
            get: { settings.isEnabled(sensor) },
            set: { on in
                if on { settings.enabledSensors.insert(sensor) }
                else { settings.enabledSensors.remove(sensor) }
                // The microphone is asked for here, when the Sound tripwire is switched on,
                // not at launch (item 69); the monitor never records without the grant.
                if sensor == .audio,
                   Self.asksForMicrophone(switchedOn: on, guidedAccessOn: UIAccessibility.isGuidedAccessEnabled) {
                    requestMicrophone()
                }
                // Rear and Auto serve Vision only (ADR 0012): switching it off returns the
                // camera to Front, which is what the picker will offer from now on.
                if !on && sensor == .vision {
                    settings.cameraPosition = AppSettings.cameraChoice(settings.cameraPosition, visionOn: false)
                }
            })
    }

    private func sensitivityBinding(for sensor: SensorType) -> Binding<Sensitivity> {
        Binding(
            get: { settings.sensitivity(for: sensor) },
            set: { settings.sensitivities[sensor] = $0 })
    }
}

/// A caption that shows `text` and tells a test that lays out the screen the same `text`: one value for both, so what a
/// test reads is what is drawn (gpt6.3-astra-f4w10: a caption shown and reported from two values let a stale shown
/// text pass).
private struct ReportedCaption: View {
    let text: String

    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).reportedOnScreen(text)
    }
}

// MARK: - Change PIN

struct ChangePINView: View {
    /// Where Change PIN's REC row is, for a test (BACKLOG 276's C′), through both its steps.
    static let badgePlace = "Change PIN"

    @ObservedObject private var enrollment = CloudEnrollment.shared
    @EnvironmentObject private var engine: MonitoringEngine
    @Environment(\.dismiss) private var dismiss
    @State private var stage: Stage = .verify
    @State private var error: String?

    enum Stage { case verify, setNew }

    var body: some View {
        Group {
            switch stage {
            case .verify:
                PINEntryView(title: "Enter current PIN") {
                    stage = .setNew
                } onCancel: {
                    dismiss()
                } onFailure: {
                    engine.noteWrongPIN(on: .changePIN)   // a status entry naming the pad (ADR 0109)
                }
            case .setNew:
                // The save and its record are one engine step (item 153's MAL-03; item 162's G1): a failed save
                // records nothing, and a saved one is on the record before the view goes.
                PINSetupView(savePIN: { engine.changePIN(to: $0) }, onDone: { dismiss() })
            }
        }
        // One row through both steps, over the pad's dark (C′).
        .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher, reportedAs: Self.badgePlace)
    }
}

#if DEBUG

extension SettingsView {
    /// Debug-only device-check helpers, including a PIN-recovery preview whose authentication
    /// completion never repairs setup or changes the PIN. SPIKE14 adds item 14's probes.
    var spikeSection: some View {
        Section("Development (debug builds only)") {
            #if SPIKE14
            NavigationLink("Item 14 spike — NFC / smart-card probes") { Spike14View() }
            #endif
            Item79SeedRow()
            Item76AlertPreviewRow()
            PINRecoveryPreviewRow()
        }
    }
}

/// Presents the real recovery authentication UI without changing Keychain or setup state.
/// This entry is reachable only inside authenticated Settings in a Debug build.
private struct PINRecoveryPreviewRow: View {
    @State private var isPresented = false

    var body: some View {
        Button("Preview PIN recovery (no changes)") { isPresented = true }
            .sheet(isPresented: $isPresented) { PINRecoveryPreviewView() }
    }
}

/// Exercises PINRecoveryView's real LocalAuthentication callback. Success only changes this
/// preview's local message; it never calls RootView.resolveRecovery or presents PIN setup.
private struct PINRecoveryPreviewView: View {
    @ObservedObject private var enrollment = CloudEnrollment.shared
    @EnvironmentObject private var engine: MonitoringEngine
    @Environment(\.dismiss) private var dismiss
    @State private var authenticated = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("Preview only. Your PIN and saved data stay unchanged. Cancel the system authentication prompt to test recovery cancellation.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                if authenticated {
                    Spacer()
                    Text("Authentication completed. No changes made.")
                        .multilineTextAlignment(.center)
                    Text("To test cancellation, close this preview and open it again.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                } else {
                    PINRecoveryView(kind: .lostHash, onAuthenticated: { _ in authenticated = true })
                }
            }
            .padding(.top)
            .navigationTitle("PIN recovery preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

#if SPIKE14

// MARK: - BACKLOG 14 spike harness (0a + 0c's API half) — throwaway, removed post-spike
//
// Compiled only with the `SPIKE14` compilation condition (add it to the Debug configuration's
// Active Compilation Conditions), since item 97 (ADR 0023): item 14 is demand-gated, and this
// harness was not brought to Swift 6's concurrency checking, which it fails. Bring it there when
// item 14 resumes.

import CryptoTokenKit
import CryptoKit
import CommonCrypto
#if canImport(CoreNFC)
import CoreNFC
#endif

/// On-screen, timestamped log so results are readable on device mid-Guided-Access —
/// the deferral question (does the system NFC sheet queue under GA the way the Face ID
/// sheet does, BACKLOG 44?) is answered by WHEN lines appear, so every line is stamped.
final class Spike14Model: NSObject, ObservableObject {
    @Published var log: [String] = []

    private var nfcSession: NFCTagReaderSession?
    private var slotSession: Any?   // TKSmartCardSlotNFCSession (iOS 26 type; stored as Any for the iOS 18 target)
    private var pollTask: Task<Void, Never>?
    private var lastLoggedState = -1
    /// The 9E public key (65-byte uncompressed EC point) captured at enroll, verified
    /// against at disarm-sim. In the real feature this lives in the Keychain roster;
    /// here a static stands in so backing out of the spike screen (which recreates the
    /// model, as the 0d run discovered) doesn't drop the enrollment mid-session.
    private static var storedEnrolledKey: Data?
    private var enrolledPublicKey: Data? {
        get { Self.storedEnrolledKey }
        set { Self.storedEnrolledKey = newValue }
    }
    /// The PIV PIN, entered at runtime for a personalized key (retrieves its PIN-protected
    /// management key). Never stored, never committed — lives only in memory for the run.
    @Published var pivPIN: String = ""
    /// A custom management key entered as hex, for a personalized key whose key the owner
    /// holds (set it, but did NOT store it PIN-protected). Runtime-only, never committed.
    @Published var pivMgmtKeyHex: String = ""
    /// Probe 4 refuses to GENERATE over an occupied 9E slot unless this is ON — protects a
    /// personalized key already carrying a card-auth credential, and makes re-running 4 on
    /// the fresh key (whose 9E the first green run filled) a deliberate act.
    @Published var allowOverwrite9E = false
    private let selectPIVAPDU: [UInt8] =
        [0x00, 0xA4, 0x04, 0x00, 0x0B, 0xA0, 0x00, 0x00, 0x03, 0x08, 0x00, 0x00, 0x10, 0x00, 0x01, 0x00, 0x00]
    private let defaultMgmtKey = Data([0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
                                       0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
                                       0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08])

    /// The slot the probes should target: any enumerated slot first (a WIRED key shows up
    /// in `slotNames` — no sheet, no timeout), else the live NFC session's slot.
    @available(iOS 26.0, *)
    private func bestSlotName(_ mgr: TKSmartCardSlotManager) -> String? {
        if let wired = mgr.slotNames.first { return wired }
        return (slotSession as? TKSmartCardSlotNFCSession)?.slotName
    }

    private func stamp(_ line: String) {
        DispatchQueue.main.async {
            self.log.append(Date().formatted(date: .omitted, time: .standard) + "  " + line)
        }
    }

    /// Probe 1 — CryptoTokenKit posture: manager, NFC support, and whatever slots the
    /// system currently enumerates (the USB-C answer requires a CCID reader plugged in
    /// at tap time; empty is the expected reading without one).
    func probeSlots() {
        guard let mgr = TKSmartCardSlotManager.default else {
            stamp("1: defaultManager = nil — unexpected on iOS per TKSmartCard.h:22")
            return
        }
        stamp("1: defaultManager OK")
        if #available(iOS 26.0, *) {
            stamp("1: isNFCSupported = \(mgr.isNFCSupported())")
        } else {
            stamp("1: iOS < 26 — no isNFCSupported")
        }
        stamp("1: slotNames (\(mgr.slotNames.count)): [\(mgr.slotNames.joined(separator: ", "))]")
    }

    /// Probe 2 — the route-A transport: iOS 26's native NFC smart-card slot, with the
    /// system-presented UI. The log's job is the timing: called → sheet → session/error.
    func createNFCSlot() {
        guard #available(iOS 26.0, *) else { stamp("2: needs iOS 26"); return }
        guard let mgr = TKSmartCardSlotManager.default else { stamp("2: no manager"); return }
        stamp("2: createNFCSlot CALLED — does the system sheet appear NOW?")
        mgr.createNFCSlot(message: "Malinois item-14 spike") { [weak self] session, error in
            if let session {
                self?.slotSession = session
                self?.stamp("2: session created, slotName = \(session.slotName ?? "nil")")
                // The sheet covers our buttons and dismissing it kills the slot — so the
                // rest of the flow is hands-free: poll for the card, SELECT on arrival.
                if let name = session.slotName { self?.startPolling(mgr: mgr, name: name) }
            } else if let error = error as NSError? {
                self?.stamp("2: error \(error.domain) \(error.code) — \(error.localizedDescription)")
            } else {
                self?.stamp("2: nil session, nil error")
            }
        }
    }

    /// Hands-free card wait: logs state TRANSITIONS every ~0.7 s for 30 s; on a card
    /// arriving (muteCard/validCard) fires SELECT PIV automatically; logs the slot dying
    /// (which also measures the sheet's real lifetime) or the timeout.
    @available(iOS 26.0, *)
    private func startPolling(mgr: TKSmartCardSlotManager, name: String) {
        pollTask?.cancel()
        lastLoggedState = -1
        let t0 = Date()
        pollTask = Task { [weak self] in
            let states = ["missing", "empty", "probing", "muteCard", "validCard"]
            while !Task.isCancelled, Date().timeIntervalSince(t0) < 30 {
                let slot: TKSmartCardSlot? = await withCheckedContinuation { cont in
                    mgr.getSlot(withName: name) { cont.resume(returning: $0) }
                }
                guard let slot else {
                    self?.stamp("2: slot GONE at +\(Int(Date().timeIntervalSince(t0)))s — sheet/session ended")
                    return
                }
                let raw = Int(slot.state.rawValue)
                if raw != self?.lastLoggedState {
                    self?.lastLoggedState = raw
                    let label = states.indices.contains(raw) ? states[raw] : "raw \(raw)"
                    self?.stamp("2: state → \(label) at +\(Int(Date().timeIntervalSince(t0)))s")
                }
                if raw >= 3 {   // muteCard / validCard: something is in the field
                    self?.stamp("2: CARD IN FIELD — running SELECT PIV")
                    self?.selectPIV()
                    return
                }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
            if !Task.isCancelled { self?.stamp("2: poll timeout (30 s), no card seen") }
        }
    }

    func endNFCSlot() {
        pollTask?.cancel()
        if #available(iOS 26.0, *), let session = slotSession as? TKSmartCardSlotNFCSession {
            session.end()
            stamp("2b: end()")
        } else {
            stamp("2b: no live slot session")
        }
        slotSession = nil
    }

    /// Probe 2c — the question the GA run raised: is a created slot's RF field actually
    /// LIVE even when the system sheet is suppressed (GA), or is the session an empty
    /// shell? Tap with no card, then with any contactless card held to the top edge —
    /// a state change to probing/muteCard/validCard means the radio is on and route A
    /// works under GA without any system chrome at all.
    func probeLiveSlot() {
        guard #available(iOS 26.0, *) else { stamp("2c: needs iOS 26"); return }
        guard let mgr = TKSmartCardSlotManager.default else { stamp("2c: no manager"); return }
        stamp("2c: slotNames now (\(mgr.slotNames.count)): [\(mgr.slotNames.joined(separator: ", "))]")
        guard let name = bestSlotName(mgr) else {
            stamp("2c: no slot anywhere — plug a key in, or tap 2 first")
            return
        }
        mgr.getSlot(withName: name) { [weak self] slot in
            guard let slot else { self?.stamp("2c: getSlot → nil"); return }
            let states = ["missing", "empty", "probing", "muteCard", "validCard"]
            let raw = Int(slot.state.rawValue)
            let label = states.indices.contains(raw) ? states[raw] : "raw \(raw)"
            self?.stamp("2c: slot state = \(label), ATR \(slot.atr != nil ? "PRESENT" : "nil")")
        }
    }

    /// Probe 2d — the PIV handshake: SELECT the PIV applet over the live slot, logging
    /// the raw response, status word, and timing. SW 9000 proves transport + card +
    /// applet in one APDU; the bytes are the spike plan's fixture capture.
    func selectPIV() {
        guard #available(iOS 26.0, *) else { stamp("2d: needs iOS 26"); return }
        guard let mgr = TKSmartCardSlotManager.default,
              let name = bestSlotName(mgr) else {
            stamp("2d: no slot anywhere — plug a key in, or tap 2 first")
            return
        }
        mgr.getSlot(withName: name) { [weak self] slot in
            guard let slot else { self?.stamp("2d: getSlot → nil"); return }
            guard let card = slot.makeSmartCard() else {
                self?.stamp("2d: makeSmartCard → nil (no card in the field?)")
                return
            }
            let t0 = Date()
            card.beginSession { ok, error in
                guard ok else {
                    self?.stamp("2d: beginSession failed — \(error?.localizedDescription ?? "?")")
                    return
                }
                // SELECT the PIV AID (A0 00 00 03 08 00 00 10 00 01 00), Le appended.
                let apdu = Data([0x00, 0xA4, 0x04, 0x00, 0x0B,
                                 0xA0, 0x00, 0x00, 0x03, 0x08, 0x00, 0x00, 0x10, 0x00, 0x01, 0x00,
                                 0x00])
                card.transmit(apdu) { response, error in
                    let ms = Int(Date().timeIntervalSince(t0) * 1000)
                    if let response {
                        let hex = response.map { String(format: "%02X", $0) }.joined(separator: " ")
                        self?.stamp("2d: [\(ms) ms] \(response.count) bytes: \(hex.prefix(150))\(hex.count > 150 ? "…" : "")")
                        if response.count >= 2 {
                            let sw = response.suffix(2).map { String(format: "%02X", $0) }.joined()
                            self?.stamp("2d: SW = \(sw)\(sw == "9000" ? " — PIV APPLET SELECTED ✓" : "")")
                        }
                    } else {
                        self?.stamp("2d: [\(ms) ms] transmit error — \(error?.localizedDescription ?? "?")")
                    }
                    card.endSession()
                }
            }
        }
    }

    // MARK: - Probes 4 & 5: the full PIV crypto round trip (spike 0c)

    /// Probe 4 — ENROLL: SELECT → learn the mgmt-key algorithm → mutual-authenticate with
    /// the default management key → GENERATE an ECC P-256 key in slot 9E → read + store its
    /// public key. This is the one operation that needs the management key; the real feature
    /// runs it once per key, in Settings, behind the PIN, outside GA.
    func enroll() {
        Task { [weak self] in
            guard #available(iOS 26.0, *) else { self?.stamp("4: needs iOS 26"); return }
            await self?.enrollFlow()
        }
    }

    /// Probe 5 — DISARM SIM: SELECT → sign a fresh random challenge with the 9E key
    /// (slot 9E is PIN-policy NEVER, so possession alone signs — no PIN, no touch) →
    /// verify the ECDSA signature against the enrolled public key with CryptoKit.
    func disarmSim() {
        Task { [weak self] in
            guard #available(iOS 26.0, *) else { self?.stamp("5: needs iOS 26"); return }
            await self?.disarmFlow()
        }
    }

    @available(iOS 26.0, *)
    private func enrollFlow() async {
        guard let card = await acquireCard("4") else { return }
        defer { cleanup(card) }
        guard let (_, sw) = await tx(card, selectPIVAPDU, "4:SEL"), sw == 0x9000 else {
            stamp("4: SELECT failed — aborting"); return
        }
        // Learn the management-key algorithm + whether it is the factory default
        // (YubiKey GET METADATA, fw 5.3+).
        var alg: UInt8 = 0x03      // default assumption: legacy 3-key TDES
        var isDefault = true       // if metadata is unavailable, assume default and try
        if let (m, msw) = await tx(card, [0x00, 0xF7, 0x00, 0x9B, 0x00], "4:META"), msw == 0x9000 {
            if let a = tlvValue(0x01, in: m)?.first { alg = a }
            isDefault = (tlvValue(0x05, in: m)?.first == 0x01)
            stamp("4: mgmt-key alg = \(hex(alg)) (\(algName(alg))), default = \(isDefault ? "yes" : "NO")")
        } else {
            stamp("4: no metadata (older fw) — assuming default TDES")
        }
        // Guard the target slot: never silently overwrite an existing 9E credential
        // (GET METADATA on 9E: 9000 = occupied, 6A88 = empty, 6D00 = older fw can't say).
        guard let (_, esw) = await tx(card, [0x00, 0xF7, 0x00, 0x9E, 0x00], "4:9E?") else {
            stamp("4: card unresponsive — aborting"); return
        }
        switch esw {
        case 0x9000 where !allowOverwrite9E:
            stamp("4: 9E ALREADY HOLDS A KEY — flip 'Allow overwriting 9E' to run deliberately.")
            return
        case 0x9000: stamp("4: 9E occupied — overwriting (toggle ON)")
        case 0x6A88: stamp("4: 9E empty ✓")
        default: stamp("4: 9E occupancy unknown (\(String(format: "%04X", esw))) — proceeding")
        }
        // Choose the management key. Factory-default for the untouched majority; for a
        // PERSONALIZED key, the PIN-protected key the YubiKey stores under the PIV PIN —
        // the shipping path for developers / enterprise-managed keys. We NEVER reset a
        // user's key.
        let key: Data
        if isDefault {
            key = defaultMgmtKey
            stamp("4: using the factory-default mgmt key")
        } else if let entered = dataFromHex(pivMgmtKeyHex), !pivMgmtKeyHex.isEmpty {
            // The owner set a custom key and holds it — the common personalized case.
            key = entered
            stamp("4: using the entered mgmt key (\(entered.count) B)")
        } else if !pivPIN.isEmpty {
            // The --protect case: the key stores its mgmt key under the PIN. NOTE the object
            // ID here (0x5FFF01) came back as a CERTIFICATE on the owner's key — that's the
            // attestation cert, so this address is wrong for the protected key; retrieval is
            // parked pending the correct object. Raw-key entry above is the working path.
            guard await verifyPIN(card, pivPIN) else { stamp("4: PIN verify failed — aborting"); return }
            stamp("4: PIN OK ✓")
            guard let retrieved = await retrieveProtectedMgmtKey(card) else {
                stamp("4: couldn't read a PIN-protected mgmt key (wrong object / not --protect). Paste the key's hex in the Mgmt key field instead."); return
            }
            key = retrieved
            stamp("4: retrieved PIN-protected mgmt key (\(retrieved.count) B) ✓")
        } else {
            stamp("4: custom mgmt key — paste its hex in the Mgmt key field (or PIN for a --protect key), then retry 4. Shipping handles both; we never reset.")
            return
        }
        // A mispasted key should say so — not masquerade as an auth/touch problem.
        let expected = [0x03: 24, 0x08: 16, 0x0A: 24, 0x0C: 32][Int(alg)] ?? 24
        guard key.count == expected else {
            stamp("4: mgmt key is \(key.count) B but \(algName(alg)) needs \(expected) B — check the pasted hex.")
            return
        }
        guard await mgmtAuth(card, alg: alg, key: key) else {
            stamp("4: mgmt auth FAILED — wrong key value? If touch-protected and blinking, touch it and retry.")
            return
        }
        stamp("4: mgmt auth OK ✓")
        // GENERATE ECC P-256 (alg 0x11) in slot 9E.
        guard let (g, gsw) = await tx(card, [0x00, 0x47, 0x00, 0x9E, 0x05, 0xAC, 0x03, 0x80, 0x01, 0x11, 0x00], "4:GEN"),
              gsw == 0x9000, let point = extractECPoint(g) else {
            stamp("4: GENERATE failed or no public key in response"); return
        }
        enrolledPublicKey = point
        stamp("4: 9E key generated, public key stored (\(point.count) B) ✓ — now run 5")
    }

    @available(iOS 26.0, *)
    private func disarmFlow() async {
        guard let point = enrolledPublicKey else { stamp("5: enroll first (run 4)"); return }
        guard let card = await acquireCard("5") else { return }
        defer { cleanup(card) }
        guard let (_, sw) = await tx(card, selectPIVAPDU, "5:SEL"), sw == 0x9000 else {
            stamp("5: SELECT failed — aborting"); return
        }
        var cbytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &cbytes)
        let challenge = Data(cbytes)
        let digest = [UInt8](Data(SHA256.hash(data: challenge)))   // the card signs this 32-byte hash directly
        let body: [UInt8] = [0x7C, 0x24, 0x82, 0x00, 0x81, 0x20] + digest
        let apdu: [UInt8] = [0x00, 0x87, 0x11, 0x9E, UInt8(body.count)] + body + [0x00]
        let t0 = Date()
        guard let (r, ssw) = await tx(card, apdu, "5:SIGN"), ssw == 0x9000,
              let outer = tlvValue(0x7C, in: r), let der = tlvValue(0x82, in: outer) else {
            stamp("5: SIGN failed or no signature in response"); return
        }
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        do {
            let pub = try P256.Signing.PublicKey(x963Representation: point)
            let sig = try P256.Signing.ECDSASignature(derRepresentation: der)
            let ok = pub.isValidSignature(sig, for: challenge)
            stamp("5: [\(ms) ms] CryptoKit verify = \(ok ? "VALID ✓ — ROUND TRIP COMPLETE" : "INVALID ✗")")
        } catch {
            stamp("5: verify error — \(error.localizedDescription)")
        }
    }

    /// Probe 6 — 0d: one full disarm cycle with a per-phase timing breakdown
    /// (card-present → SELECT → sign+verify). Tap 5×, re-presenting the key each time,
    /// for the ramp numbers; run with the siren toggle ON for the coexistence leg.
    func disarmTiming() {
        Task { [weak self] in
            guard #available(iOS 26.0, *) else { self?.stamp("6: needs iOS 26"); return }
            await self?.disarmTimingFlow()
        }
    }

    @available(iOS 26.0, *)
    private func disarmTimingFlow() async {
        guard let point = enrolledPublicKey else { stamp("6: enroll first (run 4)"); return }
        guard let card = await acquireCard("6", pollMs: 100) else { return }
        defer { cleanup(card) }
        let tCard = Date()
        guard let (_, sw) = await tx(card, selectPIVAPDU, "6:SEL"), sw == 0x9000 else {
            stamp("6: SELECT failed"); return
        }
        let tSel = Date()
        var cbytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, 32, &cbytes)
        let challenge = Data(cbytes)
        let digest = [UInt8](Data(SHA256.hash(data: challenge)))
        let body: [UInt8] = [0x7C, 0x24, 0x82, 0x00, 0x81, 0x20] + digest
        let apdu: [UInt8] = [0x00, 0x87, 0x11, 0x9E, UInt8(body.count)] + body + [0x00]
        guard let (r, ssw) = await tx(card, apdu, "6:SIGN"), ssw == 0x9000,
              let outer = tlvValue(0x7C, in: r), let der = tlvValue(0x82, in: outer),
              let pub = try? P256.Signing.PublicKey(x963Representation: point),
              let sig = try? P256.Signing.ECDSASignature(derRepresentation: der),
              pub.isValidSignature(sig, for: challenge) else {
            stamp("6: sign/verify FAILED"); return
        }
        let tEnd = Date()
        func ms(_ a: Date, _ b: Date) -> Int { Int(b.timeIntervalSince(a) * 1000) }
        stamp("6: VALID — card→done \(ms(tCard, tEnd)) ms (SELECT \(ms(tCard, tSel)), sign+verify \(ms(tSel, tEnd)))")
    }

    /// Probe 0 — RESET the PIV applet to factory defaults so a DEDICATED test key reaches a
    /// known management-key state (the purchased keys ship with a non-default mgmt key, so
    /// enroll can't authenticate). DESTRUCTIVE: wipes all PIV keys/certs and resets PIN
    /// (123456), PUK (12345678), and the management key to the well-known default. Blocks
    /// the PIN and PUK first (PIV requires both blocked before RESET is allowed). Use WIRED
    /// (fast, ~24 APDUs). Never run against a key holding real PIV credentials.
    func resetPIV() {
        Task { [weak self] in
            guard #available(iOS 26.0, *) else { self?.stamp("0: needs iOS 26"); return }
            await self?.resetFlow()
        }
    }

    @available(iOS 26.0, *)
    private func resetFlow() async {
        guard let card = await acquireCard("0") else { return }
        defer { cleanup(card) }
        guard let (_, sw) = await tx(card, selectPIVAPDU, "0:SEL"), sw == 0x9000 else { stamp("0: SELECT failed"); return }
        let wrong: [UInt8] = [0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39, 0x39]   // "99999999"
        let newPUK: [UInt8] = [0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30]
        for _ in 0..<12 {   // block the PIN
            guard let (_, s) = await tx(card, [0x00, 0x20, 0x00, 0x80, 0x08] + wrong, "0:PINblk") else { break }
            if s == 0x6983 || s == 0x63C0 { stamp("0: PIN blocked"); break }
        }
        for _ in 0..<12 {   // block the PUK (CHANGE REFERENCE, wrong current)
            guard let (_, s) = await tx(card, [0x00, 0x24, 0x00, 0x81, 0x10] + wrong + newPUK, "0:PUKblk") else { break }
            if s == 0x6983 || s == 0x63C0 { stamp("0: PUK blocked"); break }
        }
        guard let (_, rsw) = await tx(card, [0x00, 0xFB, 0x00, 0x00], "0:RESET") else { stamp("0: reset no response"); return }
        guard rsw == 0x9000 else { stamp("0: RESET → \(hex(UInt8(rsw >> 8)))\(hex(UInt8(rsw & 0xFF))) — PIN/PUK not fully blocked?"); return }
        stamp("0: PIV RESET OK ✓ — mgmt key now default; run 4")
        if let (m, msw) = await tx(card, [0x00, 0xF7, 0x00, 0x9B, 0x00], "0:META"), msw == 0x9000, let a = tlvValue(0x01, in: m)?.first {
            stamp("0: post-reset mgmt alg = \(hex(a)) (\(algName(a))), default = \(tlvValue(0x05, in: m)?.first.map(hex) ?? "?")")
        }
    }

    /// VERIFY the PIV PIN (needed to read a personalized key's PIN-protected mgmt key).
    /// PIN is ASCII, padded to 8 bytes with 0xFF.
    @available(iOS 26.0, *)
    private func verifyPIN(_ card: TKSmartCard, _ pin: String) async -> Bool {
        var pinBytes = [UInt8](pin.utf8)
        guard !pinBytes.isEmpty, pinBytes.count <= 8 else { stamp("4: PIN must be 1–8 chars"); return false }
        while pinBytes.count < 8 { pinBytes.append(0xFF) }
        guard let (_, sw) = await tx(card, [0x00, 0x20, 0x00, 0x80, 0x08] + pinBytes, "4:VERIFY") else { return false }
        if sw == 0x9000 { return true }
        if (sw & 0xFFF0) == 0x63C0 { stamp("4: wrong PIN, \(Int(sw & 0x0F)) tries left") }
        else if sw == 0x6983 { stamp("4: PIN blocked") }
        return false
    }

    /// Read the YubiKey's PIN-protected management key after a successful VERIFY PIN:
    /// GET DATA on the PIVMAN protected-data object — PIV's "printed information" object,
    /// **0x5FC109**, PIN-gated by its ACL; ykman's `--protect` stores the key there as
    /// 53 → 88 → 89. (The first attempt read 0x5FFF01, which is the Yubico ATTESTATION
    /// object — that's why the owner's run got a certificate back.) The response is the
    /// management key itself, so tx masks it out of the on-screen log.
    @available(iOS 26.0, *)
    private func retrieveProtectedMgmtKey(_ card: TKSmartCard) async -> Data? {
        let apdu: [UInt8] = [0x00, 0xCB, 0x3F, 0xFF, 0x05, 0x5C, 0x03, 0x5F, 0xC1, 0x09, 0x00]
        guard let (r, sw) = await tx(card, apdu, "4:GETPROT", maskData: true), sw == 0x9000 else { return nil }
        let outer = tlvValue(0x53, in: r) ?? r
        let mid = tlvValue(0x88, in: outer) ?? outer
        return tlvValue(0x89, in: mid)
    }

    /// PIV management-key mutual authentication (GENERAL AUTHENTICATE, key ref 9B) with the
    /// supplied key — factory-default for an untouched key, or the retrieved PIN-protected
    /// key for a personalized one. TDES / AES-128/192/256 per the metadata algorithm; the
    /// block cipher runs on CommonCrypto (CryptoKit exposes no raw ECB). Returns true when
    /// the card accepts our witness (SW 9000).
    @available(iOS 26.0, *)
    private func mgmtAuth(_ card: TKSmartCard, alg: UInt8, key: Data) async -> Bool {
        let isAES = (alg == 0x08 || alg == 0x0A || alg == 0x0C)
        let block = isAES ? 16 : 8
        let ccAlg = isAES ? CCAlgorithm(kCCAlgorithmAES) : CCAlgorithm(kCCAlgorithm3DES)
        // Step 1 — ask the card for a witness (encrypted under the mgmt key).
        guard let (r1, sw1) = await tx(card, [0x00, 0x87, alg, 0x9B, 0x04, 0x7C, 0x02, 0x80, 0x00, 0x00], "4:AUTH1"),
              sw1 == 0x9000, let outer1 = tlvValue(0x7C, in: r1), let encWitness = tlvValue(0x80, in: outer1),
              let witness = cryptECB(encWitness, key: key, alg: ccAlg, op: CCOperation(kCCDecrypt)), witness.count == block else {
            return false
        }
        // Step 2 — return the decrypted witness + our own challenge.
        var chal = [UInt8](repeating: 0, count: block)
        _ = SecRandomCopyBytes(kSecRandomDefault, block, &chal)
        let d: [UInt8] = [0x80, UInt8(block)] + [UInt8](witness) + [0x81, UInt8(block)] + chal
        let bodyBytes: [UInt8] = [0x7C, UInt8(d.count)] + d
        let apdu2: [UInt8] = [0x00, 0x87, alg, 0x9B, UInt8(bodyBytes.count)] + bodyBytes + [0x00]
        guard let (_, sw2) = await tx(card, apdu2, "4:AUTH2") else { return false }
        return sw2 == 0x9000
    }

    // MARK: Spike crypto/APDU helpers (throwaway)

    private func hex(_ b: UInt8) -> String { String(format: "%02X", b) }
    private func algName(_ a: UInt8) -> String {
        switch a { case 0x03: "3DES"; case 0x08: "AES-128"; case 0x0A: "AES-192"; case 0x0C: "AES-256"; default: "?" }
    }

    /// Transmit one APDU, following 61xx GET RESPONSE chaining (a big object like a
    /// certificate comes back across several reads), logging the final SW + accumulated
    /// bytes. Returns (responseData-minus-SW, statusWord).
    private func tx(_ card: TKSmartCard, _ apdu: [UInt8], _ tag: String,
                    maskData: Bool = false) async -> (Data, UInt16)? {
        var accumulated = Data()
        var current = Data(apdu)
        while true {
            let resp: Data? = await withCheckedContinuation { cont in
                card.transmit(current) { r, _ in cont.resume(returning: r) }
            }
            guard let resp, resp.count >= 2 else { stamp("\(tag) ← ERR no data"); return nil }
            let bytes = [UInt8](resp)
            let sw1 = bytes[bytes.count - 2], sw2 = bytes[bytes.count - 1]
            accumulated.append(contentsOf: bytes[0..<bytes.count - 2])
            if sw1 == 0x61 {   // more data — GET RESPONSE, Le = sw2 (0 ⇒ 256)
                current = Data([0x00, 0xC0, 0x00, 0x00, sw2]); continue
            }
            let sw = (UInt16(sw1) << 8) | UInt16(sw2)
            let shown: String
            if maskData {   // secret payloads (a retrieved mgmt key) must not reach the screenshot-able log
                shown = "…masked…"
            } else {
                let dhex = accumulated.map { String(format: "%02X", $0) }.joined()
                shown = dhex.count > 120 ? String(dhex.prefix(120)) + "…" : dhex
            }
            stamp("\(tag) ← \(String(format: "%04X", sw)) [\(accumulated.count)B] \(shown)")
            return (accumulated, sw)
        }
    }

    private func dataFromHex(_ s: String) -> Data? {
        let clean = s.filter(\.isHexDigit)
        guard !clean.isEmpty, clean.count % 2 == 0 else { return nil }
        var out = [UInt8](); var i = clean.startIndex
        while i < clean.endIndex {
            let j = clean.index(i, offsetBy: 2)
            guard let b = UInt8(clean[i..<j], radix: 16) else { return nil }
            out.append(b); i = j
        }
        return Data(out)
    }

    /// Acquire a live card: prefer an enumerated WIRED slot (no sheet); else create the NFC
    /// slot and poll ~20 s for the key. Returns a card with an open session.
    @available(iOS 26.0, *)
    private func acquireCard(_ label: String, pollMs: UInt64 = 300) async -> TKSmartCard? {
        guard let mgr = TKSmartCardSlotManager.default else { stamp("\(label): no manager"); return nil }
        let name: String
        if let wired = mgr.slotNames.first(where: { $0 != "Built-in NFC Slot" }) {
            name = wired; stamp("\(label): wired slot [\(wired)]")
        } else {
            stamp("\(label): createNFCSlot — hold the key to the top edge")
            let session: TKSmartCardSlotNFCSession? = await withCheckedContinuation { cont in
                mgr.createNFCSlot(message: "Malinois — present your key") { s, _ in cont.resume(returning: s) }
            }
            guard let session, let sname = session.slotName else { stamp("\(label): NFC slot failed"); return nil }
            slotSession = session; name = sname
        }
        let t0 = Date()
        while Date().timeIntervalSince(t0) < 20 {
            let slot: TKSmartCardSlot? = await withCheckedContinuation { cont in
                mgr.getSlot(withName: name) { cont.resume(returning: $0) }
            }
            if let slot, let card = slot.makeSmartCard() {
                let ok: Bool = await withCheckedContinuation { cont in card.beginSession { o, _ in cont.resume(returning: o) } }
                if ok { return card }
                stamp("\(label): beginSession failed"); return nil
            }
            try? await Task.sleep(nanoseconds: pollMs * 1_000_000)
        }
        stamp("\(label): no card within 20 s"); return nil
    }

    @available(iOS 26.0, *)
    private func cleanup(_ card: TKSmartCard) {
        card.endSession()
        if let s = slotSession as? TKSmartCardSlotNFCSession { s.end() }
        slotSession = nil
    }

    /// ECB block-cipher for the management-key handshake (CryptoKit has no raw ECB).
    private func cryptECB(_ data: Data, key: Data, alg: CCAlgorithm, op: CCOperation) -> Data? {
        let blockSize = (alg == CCAlgorithm(kCCAlgorithm3DES)) ? kCCBlockSize3DES : kCCBlockSizeAES128
        var out = [UInt8](repeating: 0, count: data.count + blockSize)
        var moved = 0
        let status = data.withUnsafeBytes { dptr in
            key.withUnsafeBytes { kptr in
                CCCrypt(op, alg, CCOptions(kCCOptionECBMode),
                        kptr.baseAddress, key.count, nil,
                        dptr.baseAddress, data.count,
                        &out, out.count, &moved)
            }
        }
        guard status == kCCSuccess else { return nil }
        return Data(out.prefix(moved))
    }

    /// First top-level TLV with `tag` (1-byte tags; 1/2-byte length forms). Enough for the
    /// PIV structures here: 7C→80/81/82, and metadata 01/05.
    private func tlvValue(_ tag: UInt8, in data: Data) -> Data? {
        let b = [UInt8](data); var i = 0
        while i < b.count {
            let t = b[i]; i += 1
            guard i < b.count else { return nil }
            var len = Int(b[i]); i += 1
            if len == 0x81 { guard i < b.count else { return nil }; len = Int(b[i]); i += 1 }
            else if len == 0x82 { guard i + 1 < b.count else { return nil }; len = (Int(b[i]) << 8) | Int(b[i + 1]); i += 2 }
            guard i + len <= b.count else { return nil }
            if t == tag { return Data(b[i..<i + len]) }
            i += len
        }
        return nil
    }

    /// The 65-byte uncompressed EC point (04‖X‖Y) from a GENERATE response
    /// (7F49 → 86 41 04 …), located by the 0x86 tag to avoid the 2-byte 7F49 wrapper.
    private func extractECPoint(_ d: Data) -> Data? {
        let b = [UInt8](d); var i = 0
        while i + 1 < b.count {
            if b[i] == 0x86 {
                let len = Int(b[i + 1]); let start = i + 2
                if len == 65, start + len <= b.count, b[start] == 0x04 { return Data(b[start..<start + len]) }
            }
            i += 1
        }
        return nil
    }

    /// Probe 3 — CoreNFC comparison for the same sheet-under-GA question.
    func startCoreNFC() {
        guard NFCTagReaderSession.readingAvailable else {
            stamp("3: readingAvailable = false (simulator, or entitlement not granted)")
            return
        }
        let session = NFCTagReaderSession(pollingOption: [.iso14443], delegate: self, queue: nil)
        session?.alertMessage = "Malinois item-14 spike"
        nfcSession = session
        stamp("3: begin() — does the sheet appear NOW?")
        session?.begin()
    }

    func stopCoreNFC() {
        nfcSession?.invalidate()
        stamp("3b: invalidate()")
    }
}

extension Spike14Model: NFCTagReaderSessionDelegate {
    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {
        stamp("3: SHEET ACTIVE (didBecomeActive)")   // the money line under GA
    }
    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {
        stamp("3: invalidated — \(error.localizedDescription)")
        DispatchQueue.main.async { self.nfcSession = nil }
    }
    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        stamp("3: detected \(tags.count) tag(s)")
    }
}

struct Spike14View: View {
    @StateObject private var model = Spike14Model()
    @State private var confirmingReset = false
    /// 0d coexistence leg: the REAL SirenPlayer (same audio session, category, and
    /// full-volume looped asset the feature will sound over). Created on first use;
    /// popping this screen deallocates it, which also silences a forgotten siren.
    @State private var siren: SirenPlayer?
    @State private var sirenOn = false

    var body: some View {
        List {
            Section("Personalized key (leave blank for a default key)") {
                SecureField("Mgmt key hex — if you set + hold it", text: $model.pivMgmtKeyHex)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                SecureField("PIV PIN — for a --protect key", text: $model.pivPIN)
                    .keyboardType(.numberPad)
                Toggle("Allow overwriting 9E (probe 4)", isOn: $model.allowOverwrite9E)
            }
            Section("Probes") {
                Button("1 · Smart-card slot probe") { model.probeSlots() }
                Button("2 · Create NFC slot (route-A transport)") { model.createNFCSlot() }
                Button("2b · End NFC slot session") { model.endNFCSlot() }
                Button("2c · Probe live slot (hold a card)") { model.probeLiveSlot() }
                Button("2d · SELECT PIV applet (hold the key)") { model.selectPIV() }
                Button("4 · Enroll: mgmt-auth + GENERATE 9E") { model.enroll() }
                Button("5 · Disarm sim: sign + CryptoKit verify") { model.disarmSim() }
                Button("0 · RESET PIV (destructive — dedicated key only)", role: .destructive) {
                    confirmingReset = true
                }
                Button("3 · CoreNFC tag session (comparison)") { model.startCoreNFC() }
                Button("3b · End CoreNFC session") { model.stopCoreNFC() }
            }
            Section("0d — siren coexistence + disarm timing") {
                Toggle("Siren (REAL player, full volume — loud)", isOn: $sirenOn)
                    .onChange(of: sirenOn) { _, on in
                        if on {
                            let s = siren ?? SirenPlayer()
                            siren = s
                            s.start()
                        } else {
                            siren?.stop()
                        }
                    }
                Button("6 · Disarm timing (tap ×5, re-present the key)") { model.disarmTiming() }
            }
            Section("Log — screenshot this; the timestamps carry the story") {
                if model.log.isEmpty {
                    Text("No entries yet.").foregroundStyle(.secondary)
                }
                ForEach(Array(model.log.enumerated()), id: \.offset) { @Sendable _, line in
                    Text(line).font(.caption.monospaced())
                }
            }
        }
        .navigationTitle("Item 14 spike")
        .alert("Reset the PIV applet?", isPresented: $confirmingReset) {
            Button("Reset — wipe this key's PIV", role: .destructive) { model.resetPIV() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Wipes ALL PIV keys and certificates, then resets PIN, PUK, and the "
                 + "management key to factory defaults. Dedicated test key only — never "
                 + "a key holding real credentials.")
        }
    }
}

#endif   // SPIKE14

/// Debug builds only (item 79's device legs): seeds the Event Log with arm/disarm records that
/// never reached iCloud — the state a long stretch in Airplane Mode leaves — so the sync legs
/// need no hours offline. When the log is full it makes room only by dropping the oldest
/// mirrored copies (iCloud still holds them); an event only this device holds is never pushed
/// out. The records upload to the development iCloud like any others, and each "disarmed" one
/// sends its alert.
struct Item79SeedRow: View {
    @EnvironmentObject private var eventStore: EventStore
    @State private var note: String?

    private var copies: Int { eventStore.events.lazy.filter(\.isMirrored).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Item 79: seed 100 unsynced arm/disarm records") {
                let result = eventStore.seedUnsyncedBacklogForTesting(count: 100)
                if result.added == 0 {
                    note = "Nothing was added: the status history is full and holds no status copies from iCloud, "
                        + "and this device's own events are never pushed out for test data."
                } else {
                    let dropped = result.droppedCopies > 0
                        ? ", dropping the \(result.droppedCopies) oldest copies from iCloud to make room" : ""
                    note = "Added \(result.added)\(dropped). They upload on the next reconnect, "
                        + "foreground, or Event Log visit."
                }
            }
            Text("Log: \(eventStore.events.count) of \(EventStore.maxEvents), \(copies) of them copies from "
                 + "iCloud. The seed uses the 100 status slots and can replace only status copies.")
                .font(.caption).foregroundStyle(.secondary)
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Historical detailed-alert preview for development comparison. Current maintenance
/// notifications stay generic and do not use AlertRewrite (ADR 0039). This helper never
/// exercises the extension's delivery or cloud-fetch path.
struct Item76AlertPreviewRow: View {
    @EnvironmentObject private var eventStore: EventStore
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Preview legacy detailed alerts") {
                Task { note = await schedule() }
            }
            Text("Historical wording, not current generic delivery. Alerts arrive in 5, 10 and 15 seconds "
                 + "from now: lock the screen to see them arrive.")
                .font(.caption).foregroundStyle(.secondary)
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func schedule() async -> String {
        let device = DeviceInfo.name
        var alerts: [AlertRewrite] = []
        if let newest = eventStore.events.first(where: { !$0.isStateChange }) {
            alerts.append(.forTamper(newest, deviceName: device))
        }
        let vision = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.vision], cloudSyncState: .synced)
        alerts.append(.forTamper(vision, deviceName: device))
        alerts.append(.forDisarm(deviceName: device))
        var scheduled = 0
        for (index, alert) in alerts.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = alert.playsSound ? .default : nil
            content.interruptionLevel = alert.timeSensitive ? .timeSensitive : .active
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(5 * (index + 1)), repeats: false)
            let request = UNNotificationRequest(identifier: "malinois.item76.preview.\(index)", content: content,
                                                trigger: trigger)
            if (try? await UNUserNotificationCenter.current().add(request)) != nil { scheduled += 1 }
        }
        return scheduled == alerts.count
            ? "Scheduled \(scheduled)."
            : "Scheduled \(scheduled) of \(alerts.count): check Malinois's notification permission."
    }
}

#endif

/// The caption under Record audio in clips (BACKLOG 273 (2)): orange when it warns, grey otherwise, and what it tells a
/// test of its colour, from the one value (gpt6.3-astra-f5e8).
struct ClipAudioCaption: View {
    let text: String
    let warns: Bool

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(warns ? Color.orange : Color.secondary)
            .reportedFact(SettingsView.clipAudioCaptionReport(warns: warns))
    }
}
