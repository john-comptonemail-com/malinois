//
//  ArmingView.swift
//  MALINOIS
//
//  The pre-arm flow: Guided Access coaching with a live enabled/disabled
//  indicator, then the grace countdown, then the calibration progress. The first
//  screen and the countdown carry the arm check's list (ADR 0101).
//

import AVFoundation
import SwiftUI

struct ArmingView: View {
    /// The arming list's caption with the camera on Both: when the iPhone can't run the two cameras at once, the
    /// front camera records alone, its clip with sound by the grant-only rule; when one camera's recording fails or stops
    /// while both run, the other's clip is saved, silent. Each piece holds words only this caption has, which the release
    /// checks look for.
    static let bothCaption = "With the camera on Both, clips of both cameras are video only and will not contain audio. If the iPhone can't run "
        + "the two cameras at once, the front camera records alone, and its clip can have sound if Record audio in "
        + "clips is on and the microphone is allowed. If one camera's recording fails or stops while both run, the other's "
        + "clip is saved, without sound."

    /// Texts a test reads: "the armed session" for "the watch",
    /// and what to do when iOS says Guided Access is unavailable (from the support page).
    static let guidedAccessOnSubtitle = "The device is locked to Malinois - a snoop can't switch apps or use the power-off slider. A forced restart still ends the armed session."
    static let passcodeStep = "In Guided Access → Passcode Settings, set a Guided Access passcode. Make it DIFFERENT from your device passcode, and turn OFF the Face ID (or Touch ID) switch there, so someone who knows your unlock code can't end Guided Access. A forced restart still ends the armed session, and that code then unlocks the phone."
    static let guidedAccessUnavailable = "If iOS says Guided Access is unavailable, wait 3 to 5 minutes or restart the iPhone. This is an iOS bug, not Malinois."
    /// The setup steps folded into one line after the first armed session under Guided Access,
    /// with a button that opens them again.
    static let foldedSteps = "Triple-click the side (or Home) button, and tap Start if it shows."   // after its first time Guided Access starts at once
    /// The third step of the card on how to disarm.
    static func endGuidedAccessStep(onIOS major: Int = EndingGuidedAccess.thisIOS) -> String {
        "Then triple-click the side (or Home) button and enter your Guided Access passcode to end Guided Access."
            + EndingGuidedAccess.sentence(onIOS: major)
    }
    /// Siren mode's own step, which stays under the folded line: the fold comes after a first armed session in any mode, and
    /// Siren may be chosen later. In the other modes too, with "Alarm on suspected attack" on: that sounds a siren as well.
    static func volumeButtonsStep(onIOS major: Int = EndingGuidedAccess.thisIOS) -> String {
        "In Guided Access → \(EndingGuidedAccess.settingsButton(onIOS: major)), turn OFF Volume Buttons, so that nobody can turn the siren down."
    }
    static let showSetupSteps = "Show the setup steps"
    /// Under "Guided Access: ON": "Ready to arm." read as the end of it.
    static let notArmedYet = "Not armed yet. Tap Start countdown."
    /// What the Calibrated card's seal tells a test, never drawn.
    static let cardSeal = "The Calibrated card's seal"
    /// On the countdown: locked, the phone would not be armed until Malinois is opened again. And nothing is watched before the card, which alone says whether the
    /// spot is a good one.
    static let setItDown = "Set the device down, step back, and wait for the Calibrated card before you leave. Don't lock it: the screen goes dark by itself."
    /// The same under `unconfinedWarning`, which asks to stay nearby.
    static let setItDownNearby = "Set the device down. Don't lock it: the screen goes dark by itself."
    static let cardTriangle = "The Calibrated card's warning triangle"
    /// What a test presses the arming screens' buttons by, and puts a finger down on the card by. Never drawn.
    static let cancelOnTheFirstScreen = "Cancel on the first arming screen"
    static let startCountdown = "Start countdown"
    static let cancelOnTheCountdown = "Cancel on the countdown"
    static let withoutItThisArm = "Don't require it for this arm"
    static let cardPress = "The Calibrated card's press"
    /// The card's title, where everything calibrated and where something did not, and its last line: the sensors are live under it.
    static let calibrated = "Calibrated"
    static let notFullyCalibrated = "Not fully calibrated"
    static let monitoringHasStarted = "Monitoring has started."

    /// Pure (unit-tested): the steps fold once an armed session has gone live under Guided Access on this install.
    static func foldsSetupSteps(hasArmedUnderGuidedAccess: Bool) -> Bool { hasArmedUnderGuidedAccess }

    /// Pure (unit-tested): the Guided Access setup steps, in order. The Volume Buttons step only where a `siren` can sound;
    /// without it, the Side Button step no longer opens with "Also", which pointed back at it. "Tap Start" last:
    /// Guided Access comes on with it, and this list goes.
    static func guidedAccessSteps(siren: Bool, onIOS major: Int = EndingGuidedAccess.thisIOS) -> [String] {
        let sideButton = "in Guided Access → \(EndingGuidedAccess.settingsButton(onIOS: major)), turn OFF Side Button (Sleep/Wake Button on older phones). One press of it would otherwise lock the screen and suspend monitoring until you unlock; the lapse is recorded, but nothing is watched meanwhile. With it off, a press only shows the iOS banner that Guided Access is on, and the tripwires keep running."
        var steps = ["Open Settings → Accessibility → Guided Access and turn it on (one-time setup).",
                     passcodeStep,
                     FirstArmBriefing.voiceControlText,   // one wording with "Before you arm"
                     "Back in Malinois, triple-click the side (or Home) button to bring up Guided Access."]
        if siren {
            steps.append(volumeButtonsStep(onIOS: major))
            steps.append("Also " + sideButton)
        } else {
            steps.append("In " + sideButton.dropFirst(3))
        }
        return steps + ["Tap Start (top-right) to lock the device to Malinois."]
    }

    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showCancelPIN = false
    /// "Show the setup steps" was tapped on the folded line.
    @State private var showAllSetupSteps = false
    /// A finger down on the Calibrated card, so the Touch trip is reported once per press.
    @GestureState private var reviewPress = false
    /// The first screen's five minutes without a touch, while it is in front and "Before you arm", which has its own minute, isn't over it (ADR 0050).
    @StateObject private var rest = ScreenRest()
    @State private var inFront = true
    private var firstScreenWaits: Bool { inFront && engine.state == .guidedAccessCheck && engine.firstArmBriefing == nil }

    var body: some View {
        VStack(spacing: 28) {
            // While the screen is recorded or mirrored: the line atop every step; on the countdown
            // and through calibration with the Guided Access line, first, whole and no larger than accessibility size 3
            // (ADR 0118).
            switch engine.state {
            case .guidedAccessCheck:
                ScreenCaptureLine()
                guidedAccessStep
            case .arming:
                ArmingWarnings(engine: engine, place: ArmingWarnings.countdownPlace)
                graceStep.scrollingIfNeeded()
            case .calibrating:
                ArmingWarnings(engine: engine, place: engine.showingCalibrationReview ? ArmingWarnings.cardPlace
                                                                                       : ArmingWarnings.calibrationPlace)
                calibrationStep.scrollingIfNeeded()
            default:
                EmptyView()
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // On a charger (Auto) or in Instant mode the camera starts at the ARM tap, so
        // the REC badge shows on these screens too, as on the armed screen and in Test Sensors
        // (guideline 2.5.14: whenever a camera session is live), in room of its own.
        .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher, backdrop: nil)
        // While the Calibrated card shows, the engine already treats a
        // trip as live (it goes covert and records), so the card has the armed screen's Touch layer:
        // a press anywhere on the screen is a Touch trip, reported once per press. Nothing on the
        // card is a control, so the layer takes nothing from it.
        .overlay {
            if engine.state == .calibrating && engine.showingCalibrationReview {
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .touchTripwireLayer(press: $reviewPress, hold: nil)
            }
        }
        .onPress(reviewPress, reportedAs: Self.cardPress) { down in if down { engine.reportTouch() } }
        .background(EveryTouch(rest: rest))
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.elementFocusedNotification)) { _ in rest.somebodyIsThere() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in inFront = false }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in inFront = true }
        .onChange(of: firstScreenWaits, initial: true) { _, waits in
            guard waits else { return rest.end() }
            rest.begin(limit: engine.timing.firstArmingScreenTimeout) { engine.firstArmingScreenLeftUntouched() }
        }
        .onAppear {
            engine.refreshGuidedAccess()
            engine.refreshDevicePasscode()   // the no-passcode line
        }
        // An unused lift must not linger past the arming screen: leaving without
        // arming expires it, so a later arm re-asserts the owner's requirement.
        .onDisappear {
            engine.clearGuidedAccessLift()
            rest.end()
        }
        // A crash-recovery re-arm can only be stopped with the PIN.
        .fullScreenCover(isPresented: $showCancelPIN) {
            RecoveryCancelPINView { showCancelPIN = false }
        }
    }

    /// Cancel the arm — directly if the owner started it, but PIN-gated if it was an
    /// automatic re-arm after a crash (so a thief can't just tap it away).
    private func cancelArming() {
        if engine.armWasAutoRecovered { showCancelPIN = true }
        else { engine.cancelArming() }
    }

    /// The Vision tripwire's sentences on the arming screen. Never silently unprotected: say plainly when this tripwire
    /// won't be running, and which reason applies. The tap's own failure comes first: the device's answer, whether the
    /// tap actually came up, beats predicting it from the camera setting. Then whether the camera is kept warm for it,
    /// whatever the lens. Which camera that is, the arm check's list says (`ArmCheck.visionLensLine`). Pure
    /// (unit-tested).
    nonisolated static func visionGuidance(tapUnavailable: Bool, readiness: CameraReadiness) -> [String] {
        if tapUnavailable { return [visionUnavailableNote] }
        return readiness != .instant ? [visionWarmOnlyNote] : []
    }

    nonisolated static let visionUnavailableNote = "Vision detection isn't running on this device with the current camera setup - there wasn't capacity for it alongside the capture. The other tripwires still run."
    nonisolated static let visionWarmOnlyNote = "Vision detection watches through the camera only while it's warm - on a charger (Auto) or in Instant mode. On battery it's off; the other tripwires still run."

    /// Battery/power guidance for the grace screen, accurate to the current camera-readiness
    /// mode. The old copy assumed an always-warm camera ("keep it on a charger… warm camera
    /// drains the battery"), which is wrong for **Auto** (warm only while charging) and
    /// **Battery saver** (never warm) — on battery those cold-start the camera on a trigger,
    /// so there's no continuous camera drain to warn about.
    private var batteryGuidance: String {
        var parts: [String] = []
        // Refused, or never asked, the camera captures nothing: the list says so, and nothing here speaks of a warm camera or of clips.
        let camera = settings.isEnabled(.camera) && engine.camera.videoPermission == .authorized
        if camera {
            switch settings.cameraReadiness {
            case .instant:
                parts.append("Instant mode keeps the camera warm for zero-delay capture, which drains the battery - best kept on a charger.")
            case .auto:
                parts.append("On a charger the camera stays warm for instant capture; on battery it cold-starts on a trigger (~1–2 s) to save power.")
            case .batterySaver:
                parts.append("Battery saver cold-starts the camera on a trigger (~1–2 s), so it sips power on battery.")
            }
        } else {
            parts.append("The screen stays on (black) while armed - a light draw.")
        }
        // With the camera not allowed the list says Vision won't monitor: nothing here says how
        // it watches.
        if settings.isEnabled(.vision) && settings.isEnabled(.camera) && engine.camera.videoPermission == .authorized {
            parts += Self.visionGuidance(tapUnavailable: engine.visionTapUnavailable, readiness: settings.cameraReadiness)
        }
        // The capture-mode setting does not apply in Siren mode, and until now nothing in
        // the app said so: Settings offered "3-second clip" while every trigger would in fact
        // be photographed. Same rule as the tripwire caveats above — a setting that won't take
        // effect has to be stated before arming, not discovered in the Event Log afterwards.
        if camera, !ResponseTable.takesClips(in: settings.responseMode),
           settings.captureMode.isClip {
            parts.append(SettingsView.sirenClipNote)   // one wording with Settings
        }
        // Both-camera clips are silent. Said before arming rather than discovered on playback
        // after an incident, when the setting can no longer be changed for that night.
        // Irrelevant under Siren, where nothing is filmed at all — the caveat above covers that.
        if camera, ResponseTable.takesClips(in: settings.responseMode),
           settings.effectiveCameraPosition == .both,
           CameraController.supportsMultiCam,
           settings.captureMode.isClip {
            parts.append(Self.bothCaption)
        }
        // Clip audio is off by default; said before arming, like the Both caveat.
        if camera, ResponseTable.takesClips(in: settings.responseMode),
           settings.captureMode.isClip,
           !settings.clipAudio,
           !(settings.effectiveCameraPosition == .both && CameraController.supportsMultiCam) {
            parts.append("Clips are video only. Turn on Record audio in clips in Settings → Capture to add sound.")
        }
        if settings.isEnabled(.power) {
            parts.append("A power-connection change (plugging in or unplugging) is itself a tripwire.")
        }
        return parts.joined(separator: " ")
    }

    /// Said while an arm goes ahead without Guided Access: the owner can lift the requirement for any arm.
    /// Armed, the phone is unlocked behind a black screen, and Malinois can record someone leaving
    /// it but cannot stop them.
    static let unconfinedWarning = "Guided Access is off for this arm: anyone who picks it up can leave Malinois and use your unlocked phone. Stay nearby."

    /// Pure (unit-tested). Whether to show `unconfinedWarning`: the requirement was lifted for this
    /// arm and Guided Access is off. A blocked arm shows the "required" notice instead. The engine
    /// passes the automatic re-arm after an interruption as lifted, since it skips the requirement
    /// on purpose, and an arm with "Require Guided Access" switched off, which never
    /// asks for it.
    static func showsUnconfinedWarning(liftedThisArm: Bool, guidedAccessOn: Bool) -> Bool {
        liftedThisArm && !guidedAccessOn
    }

    // MARK: - Guided Access coaching

    private var guidedAccessStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {   // Start countdown in sight on a 17 Pro, with the slider in the list
                disarmInstructions

                // The arm check (ADR 0101): what won't work in this armed session, problems first, before Start countdown.
                ArmCheckList(.full, engine: engine)

                HStack {
                    Button("Cancel", role: .cancel) { cancelArming() }
                        .reportedTap(Self.cancelOnTheFirstScreen)
                        .buttonStyle(.bordered)
                    Spacer()
                    Button {
                        engine.startCountdownTapped()   // the one-time screen first, when it is due
                    } label: {
                        Text("Start countdown").reportedOnScreen("Start countdown").frame(maxWidth: .infinity)
                    }
                    .reportedTap(Self.startCountdown)
                    .buttonStyle(.borderedProminent)
                    .disabled(engine.armingBlockedByGuidedAccess)
                }

                if engine.armingBlockedByGuidedAccess { guidedAccessRequiredNotice }

                guidedAccessRecommendation
            }
            .padding()
        }
        // ADR 0101: while the event log can't be saved, or no PIN is taken, Start countdown asks again.
        .alert(engine.armAnywayRisks.title, isPresented: $engine.armAnywayAsked) {
            Button(ArmCheck.armAnywayButton) { engine.armAnyway() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(engine.armAnywayRisks.message)
        }
        .reportedDialog(engine.armAnywayRisks.title, isPresented: $engine.armAnywayAsked, button: ArmCheck.armAnywayButton) {
            engine.armAnyway()
        }
        // The one-time screen before the first arm, over this step once Start countdown asks for it; its
        // button acknowledges it and starts the countdown. Here, not on the screen's root, which presents the
        // recovery PIN.
        // Its dismissal asks "Arm anyway" when its "I understand" owed it.
        .fullScreenCover(item: $engine.firstArmBriefing, onDismiss: { engine.firstArmBriefingDismissed() },
                         content: { parts in
            FirstArmBriefingView(parts: parts, recording: engine.camera.isRecordingActivePublisher,
                                 onAcknowledge: { engine.acknowledgeFirstArmBriefing(shown: parts) },
                                 onActivity: engine.noteFirstArmBriefingActivity)   // its minute without a touch
        })
    }

    /// What `guidedAccessRequiredNotice` says under its heading.
    static let guidedAccessRequiredText = "Malinois refuses to arm without it - it's the configuration the app is designed for. Follow the steps below to turn it on, or lift the requirement for this arm if you're just testing. The setting stays on; turn it off for good in Settings → Security → Require Guided Access."

    /// Shown when "Require Guided Access" — on by default since 1.3 — is on and Guided Access
    /// is currently off, so arming is refused. Offers BOTH remedies inline — turn Guided
    /// Access on (steps below), or lift the requirement for this one arm — so this never
    /// dead-ends someone who can't or won't set up Guided Access right now.
    private var guidedAccessRequiredNotice: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Guided Access is required to arm", systemImage: "lock.slash")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            ReportedCaption(text: Self.guidedAccessRequiredText)
            Button("Don't require it for this arm") {
                // One-shot, logged, and the stored setting is untouched:
                // the old action here flipped `settings.requireGuidedAccess` permanently —
                // no PIN (arming is deliberately ungated), no log entry, and the owner's
                // future arms silently lost the requirement. Permanent changes belong in
                // Settings, behind its PIN.
                engine.liftGuidedAccessRequirementForThisArm()
            }
            .reportedTap(Self.withoutItThisArm)
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(.small)
            .frame(maxWidth: .infinity)   // centered in the notice
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
    }

    /// Guided Access status + coaching, shown below the arm controls. Required by default
    /// since 1.3 ("Require Guided Access"), liftable for one arm from the notice above. It hides the
    /// power-off slider; a forced restart, which nothing can block, still ends the watch
    /// (the lines said a snoop "can't ... power it off").
    @ViewBuilder
    private var guidedAccessRecommendation: some View {
        if engine.guidedAccessEnabled {
            header("Guided Access is on",
                   subtitle: Self.guidedAccessOnSubtitle)
            guidedAccessIndicator
            ReportedCaption(text: EndingGuidedAccess.changingItsSettings())
        } else {
            let required = engine.armingBlockedByGuidedAccess   // arming is refused without it, until it is lifted for this arm
            header(required ? "Turn on Guided Access" : "Recommended: turn on Guided Access",
                   subtitle: "It locks the device to Malinois so a snoop can't switch apps or use the power-off slider."
                       + (required ? "" : " Strongly recommended - but you can arm without it, for a first try or just to see how it works."))

            guidedAccessIndicator

            if Self.foldsSetupSteps(hasArmedUnderGuidedAccess: OnboardingState.hasArmedUnderGuidedAccess), !showAllSetupSteps {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Self.foldedSteps)
                        .font(.subheadline)
                        .reportedOnScreen(Self.foldedSteps)
                    if engine.aSirenCanSound {
                        Text(Self.volumeButtonsStep())
                            .font(.subheadline)
                            .reportedOnScreen(Self.volumeButtonsStep())
                    }
                    Button(Self.showSetupSteps, action: unfoldSetupSteps)
                        .font(.footnote)
                        .reportedAction(Self.showSetupSteps) { unfoldSetupSteps() }   // for a test to press
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    MainActorForEach(Array(Self.guidedAccessSteps(siren: engine.aSirenCanSound).enumerated()),
                                     id: \.offset) { item in
                        instruction(item.offset + 1, item.element)
                    }
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
            }

            Text(Self.guidedAccessUnavailable)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .reportedOnScreen(Self.guidedAccessUnavailable)

            Label("Without Guided Access, a snoop could switch away from Malinois or power it off before the evidence uploads.",
                  systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
    }

    /// Shown first on the arming screen so the owner knows how to get back in later: the armed
    /// screen is black, and after the first disarm its warning gives no hints. The hold leads, in
    /// large type, because owners missed it as the first of three small steps.
    private var disarmInstructions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("How to disarm", systemImage: "hand.raised.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.tint)
                Text(DisarmTip.holdHeadline)
                    .font(.title3.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .reportedOnScreen(DisarmTip.holdHeadline)
            }
            instruction(1, "Keep your finger down the whole time; a quick tap won't open it. A short vibration and a brighter screen mean the PIN pad is up.")
            instruction(2, "Enter your Malinois PIN to disarm. This works even while Guided Access is still on.")
            instruction(3, Self.endGuidedAccessStep())
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1.5))
    }

    private var guidedAccessIndicator: some View {
        HStack(spacing: 12) {
            Image(systemName: engine.guidedAccessEnabled ? "checkmark.shield.fill" : "shield.slash")
                .font(.title)
                .foregroundStyle(engine.guidedAccessEnabled ? .green : .orange)
            VStack(alignment: .leading) {
                Text(engine.guidedAccessEnabled ? "Guided Access: ON" : "Guided Access: OFF")
                    .font(.headline)
                let next = engine.guidedAccessEnabled ? Self.notArmedYet : "Turn it on before you leave the device."
                Text(next)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .reportedOnScreen(next)
            }
            Spacer()
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12)
            .fill((engine.guidedAccessEnabled ? Color.green : Color.orange).opacity(0.12)))
    }

    // MARK: - Grace countdown

    private var graceStep: some View {
        VStack(spacing: 20) {
            Text("Arming in")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("\(engine.graceRemaining)")
                .font(.system(size: 96, weight: .bold, design: .rounded))
                .monospacedDigit()
            let setItDown = engine.armCheckInput.unconfined ? Self.setItDownNearby : Self.setItDown
            Text(setItDown)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .reportedOnScreen(setItDown)
            // The last thing read before the screen goes dark, in red so it stands out:
            // under Guided Access the hold and the PIN are the only way back in.
            Label(DisarmTip.countdownReminder, systemImage: "hand.tap.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
                .reportedOnScreen(DisarmTip.countdownReminder)
            if engine.armWasAutoRecovered {
                Label("Re-arming after an interrupted session - PIN required to stop.",
                      systemImage: "arrow.clockwise.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            // The arm check's lines again (ADR 0101): the last screen the owner reads, and the only one an automatic
            // re-arm after a crash shows.
            ArmCheckList(.countdown, engine: engine)
            Label(batteryGuidance, systemImage: "battery.100")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
                .reportedOnScreen(batteryGuidance)   // read as shown by the tests
            Button("Cancel", role: .cancel) { cancelArming() }
                .reportedTap(Self.cancelOnTheCountdown)
                .buttonStyle(.bordered)
                .padding(.top)
        }
    }

    // MARK: - Arm-time notices

    /// What the ARM tap found, said before the owner walks away: iCloud backup is off, and the
    /// camera and microphone notices the arm raises, such as a denied or failed camera or clips that
    /// will have no sound. Only Home showed them, after the disarm. Since 1.14 the first arming
    /// screen and the countdown show them in the arm check's list (ADR 0101); calibration and the
    /// Calibrated card keep them here, since a camera can fail after the countdown.
    @ViewBuilder
    private func armTimeNotices(centered: Bool) -> some View {
        if !settings.cloudBackup {
            armTimeNotice(MonitoringEngine.backupOffNotice, systemImage: "icloud.slash", centered: centered)
        }
        // A camera or microphone this arm needs and iOS has not been asked about, with these screens' step:
        // "Calibrating sensors…" and the Calibrated card have no Cancel.
        if engine.cameraUnanswered {
            armTimeNotice(ArmCheck.unansweredCameraLine(on: .calibration), systemImage: "video.slash", centered: centered)
        } else if let notice = engine.cameraNotice, centered || !engine.cameraAskBlockedByGuidedAccess {
            armTimeNotice(notice, systemImage: "video.slash", centered: centered)
        }
        if let clause = engine.micUnanswered {
            armTimeNotice(ArmCheck.unansweredMicLine(clause, on: .calibration), systemImage: "mic.slash", centered: centered)
        }
        if let notice = engine.audioNotice {
            armTimeNotice(notice, systemImage: "mic.slash", centered: centered)
        }
    }

    private func armTimeNotice(_ text: String, systemImage: String, centered: Bool) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption)
            .foregroundStyle(.orange)
            .multilineTextAlignment(centered ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)   // never cut short on a small screen
            .padding(.horizontal, centered ? 16 : 0)
            .reportedOnScreen(text)
    }

    // MARK: - Calibration

    /// After a return, while it calibrates and on the card.
    static func notMonitoredLine(since left: Date, now: Date, calendar: Calendar = .current) -> String {
        "Nothing was monitored from \(left.clockWithItsDay(asOf: now, calendar: calendar)) until now: Malinois left the screen before it was armed."
    }

    @ViewBuilder private var notMonitoredNotice: some View {
        if let left = engine.notMonitoredSince {
            armTimeNotice(Self.notMonitoredLine(since: left, now: Date()), systemImage: "eye.slash", centered: true)
        }
    }

    private var calibrationStep: some View {
        VStack(spacing: 20) {
            if engine.showingCalibrationReview, let cal = engine.lastCalibration {
                // From the largest standard text size on, the seal's room goes to the lines below.
                if typeSize < .xxxLarge {
                    Image(systemName: cal.isWhole ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(cal.isWhole ? AnyShapeStyle(.tint) : AnyShapeStyle(.orange))
                        .reportedFact(cal.isWhole ? Self.cardSeal : Self.cardTriangle)
                }
                Text(cal.isWhole ? Self.calibrated : Self.notFullyCalibrated)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .reportedOnScreen(cal.isWhole ? Self.calibrated : Self.notFullyCalibrated)
                // What will not work this arm comes before the summary: a press on the card is a Touch trip, so the
                // owner cannot scroll to what is below the screen. Up to the largest standard text size what falls
                // below is the summary; from accessibility size 3 on the smallest phone a later notice can fall below
                // too, in part or whole, a stated limit.
                notMonitoredNotice
                armTimeNotices(centered: true)
                CalibrationSummaryView(summary: cal)
                    .padding(.horizontal, 24)
                Text(Self.monitoringHasStarted)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .reportedOnScreen(Self.monitoringHasStarted)
            } else {
                ProgressView(value: engine.calibrationProgress)
                    .progressViewStyle(.linear)
                    .padding(.horizontal, 40)
                Text("Calibrating sensors…")
                    .font(.headline)
                Text("Learning the resting position and ambient noise. Keep still.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                // A camera can fail after a short countdown (its warm-up has longer), and
                // going live warms it again, so calibration and the Calibrated card show the notices too.
                notMonitoredNotice
                armTimeNotices(centered: true)
            }
        }
    }

    // MARK: - Helpers

    private func header(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title.weight(.bold)).reportedOnScreen(title)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                .reportedOnScreen(subtitle)   // read as shown by the tests
        }
    }

    /// "Show the setup steps" on the folded line: every step again, until the screen closes.
    private func unfoldSetupSteps() { showAllSetupSteps = true }

    private func instruction(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
            Text(text).font(.subheadline)
        }
        .reportedOnScreen(text)
    }
}

/// The arm check's list (ADR 0101): on the first arming screen with its heading and, when no line is a problem and
/// Start countdown is not waiting for Guided Access, "Nothing to fix."; on the countdown, its lines alone. It observes
/// what its lines read, so a line comes and goes with its state (the network, the alert setup's answer, a write that
/// fails) while the screen is up.
private struct ArmCheckList: View {
    enum Style { case full, countdown }

    let style: Style
    @ObservedObject var engine: MonitoringEngine
    @ObservedObject var store: EventStore
    @ObservedObject var cloud: CloudExfiltrator
    @ObservedObject var enrollment: CloudEnrollment
    @ObservedObject var connectivity: ConnectivityMonitor
    @ObservedObject var settings: AppSettings

    /// For how many more minutes no PIN is taken. Nothing that the list observes changes with it, so it is read each second here, and not by the engine's own answers
    /// (`armCheckInput`), which others ask for far more often: each reading goes to the Keychain.
    @State private var minutesWithoutAPIN = 0

    private func readTheWait() {
        let minutes = ArmCheck.minutes(ofAWait: KeychainService.lockoutRemaining())
        if minutes != minutesWithoutAPIN { minutesWithoutAPIN = minutes }
    }

    /// The first screen has Apple's slider, and until it was read nothing is said of the volume, nor "Nothing to fix.". Which one was read is kept: as Guided Access
    /// goes on or off, the list is drawn with a new slider before its wait begins, and what the old one said was drawn once more.
    @State private var whatWasRead: [Bool]?
    private var whichSlider: [Bool] { [hasTheSlider, engine.guidedAccessEnabled] }
    private var theSliderWasRead: Bool { hasTheSlider && whatWasRead == whichSlider }
    @Environment(\.dynamicTypeSize) private var typeSize
    private var hasTheSlider: Bool { style == .full && engine.aSirenCanSound && engine.sirenVolumeNotKnown == nil }

    /// The volume, and a wait after wrong PINs, followed once a second while the list is on screen: read at the ARM tap and at Start
    /// countdown alone, the low-volume line stayed as it was when the owner turned the volume up.
    private func followTheVolumeAndTheWait() async {
        whatWasRead = nil
        if hasTheSlider { try? await Task.sleep(for: .seconds(0.5)) }   // when Apple's slider was first looked at
        while !Task.isCancelled {
            let looked = whichSlider   // one that comes with this look is read by the next
            engine.sliderHasSettled = hasTheSlider
            engine.armingRefreshSirenVolumeWarning()
            whatWasRead = looked
            readTheWait()
            engine.lookAtTheArmAnywayQuestionAgain()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    init(_ style: Style, engine: MonitoringEngine) {
        self.style = style
        self.engine = engine
        store = engine.eventStore
        cloud = engine.cloud
        enrollment = engine.cloud.enrollment
        connectivity = engine.connectivity
        settings = engine.settings
    }

    var body: some View {
        var input = engine.armCheckInput
        input.minutesWithoutAPIN = minutesWithoutAPIN
        return list(input)
            .onAppear(perform: readTheWait)   // before the first look at it, which could say "Nothing to fix."
            .task(id: whichSlider) { await followTheVolumeAndTheWait() }   // each brings a slider anew
    }

    @ViewBuilder
    private func list(_ input: ArmCheck.Input) -> some View {
        let lines = ArmCheck.lines(input)
        // While the owner's ARM tap's iCloud checks are out.
        let checking = ArmCheck.showsICloudChecking(input)
        switch style {
        case .full:
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ArmCheck.heading)
                        .font(.subheadline.weight(.semibold))
                        .reportedOnScreen(ArmCheck.heading)
                    // Above every line, so that nothing moves it under a finger.
                    if hasTheSlider {
                        slider
                        if theSliderWasRead {
                            if let low = lines.first(where: Self.isTheSliders) {
                                row(low, centered: false)
                            } else if engine.guidedAccessEnabled {
                                row(ArmCheck.Line(.grey, ArmCheck.sliderLockedLine, systemImage: "lock"), centered: false)
                            }
                        }
                    }
                }
                if checking {   // in place of "Nothing to fix.", which the checks may yet make untrue
                    Label(ArmCheck.iCloudCheckingLine, systemImage: "icloud")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .reportedOnScreen(ArmCheck.iCloudCheckingLine)
                } else if ArmCheck.showsNothingToFix(lines) && input.motionSilence != .firstAwaited && !engine.armingBlockedByGuidedAccess
                            && (theSliderWasRead || !hasTheSlider) {
                    // Not above a Start countdown greyed out for Guided Access, whose notice is below it.
                    Label(ArmCheck.nothingToFix, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                        .reportedOnScreen(ArmCheck.nothingToFix)
                }
                MainActorForEach(lines.filter { !Self.isTheSliders($0) }, id: \.id) { line in row(line, centered: false) }
                TestAlertRow(engine: engine, showsCaption: false)   // ADR 0102: a test before leaving
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
        case .countdown:
            // The line for Guided Access off is at the countdown's top, where a change shows without a drag (ADR 0118).
            VStack(spacing: 8) {
                MainActorForEach(lines.filter { $0.text != ArmingView.unconfinedWarning }, id: \.id) { line in
                    row(line, centered: true).padding(.horizontal)
                }
                if checking {   // the last line, grey, while the checks are out
                    row(ArmCheck.Line(.grey, ArmCheck.iCloudCheckingLine, systemImage: "icloud"), centered: true)
                        .padding(.horizontal)
                }
            }
        }
    }

    private static func isTheSliders(_ line: ArmCheck.Line) -> Bool { [ArmCheck.lowVolumeLine, ArmCheck.lowVolumeLockedLine].contains(line.text) }

    /// Apple's slider beside its words, or under them at the largest text sizes.
    private var slider: some View {
        let large = typeSize.isAccessibilitySize
        return (large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))) {
            Text(ArmCheck.volumeSliderLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: !large, vertical: true)
                .reportedOnScreen(ArmCheck.volumeSliderLabel)
            SirenVolumeSlider(engine: engine, isLocked: engine.guidedAccessEnabled).frame(height: 34).id(engine.guidedAccessEnabled)
        }
    }

    /// One line: red in semibold, orange and grey as the arming screens' notices were; the camera permission's line
    /// under its title, as its box was.
    private func row(_ line: ArmCheck.Line, centered: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 4) {
            if let title = line.title {
                Label(title, systemImage: line.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .reportedOnScreen(title)
                Text(line.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label(line.text, systemImage: line.systemImage)
                    .font(line.level == .red ? Font.subheadline.weight(.semibold) : Font.caption)
            }
        }
        .foregroundStyle(Self.color(line.level))
        .multilineTextAlignment(centered ? .center : .leading)
        .fixedSize(horizontal: false, vertical: true)   // never cut short on a small screen
        .reportedOnScreen(line.text)
    }

    private static func color(_ level: ArmCheck.Level) -> Color {
        switch level {
        case .red: return .red
        case .orange: return .orange
        case .grey: return .secondary
        }
    }
}

/// The test alert's button and its line (ADR 0102): in Settings under Cross-device alerts, with its caption, and at
/// the foot of the first arming screen's list. It observes what its button reads, and looks again each second, so the
/// minute between tests ends on screen.
struct TestAlertRow: View {
    let showsCaption: Bool
    @ObservedObject var engine: MonitoringEngine
    @ObservedObject var cloud: CloudExfiltrator
    @ObservedObject var enrollment: CloudEnrollment
    @ObservedObject var connectivity: ConnectivityMonitor
    @ObservedObject var settings: AppSettings

    init(engine: MonitoringEngine, showsCaption: Bool) {
        self.showsCaption = showsCaption
        self.engine = engine
        cloud = engine.cloud
        enrollment = engine.cloud.enrollment
        connectivity = engine.connectivity
        settings = engine.settings
    }

    var body: some View {
        MainActorTimelineView(.periodic(from: .now, by: 1)) { _ in   // its content reads the engine
            let availability = engine.testAlertAvailability
            VStack(alignment: .leading, spacing: 4) {
                Button(TestAlert.buttonTitle) { send() }
                    .disabled(!availability.isReady)
                    .reportedAction(TestAlert.buttonTitle) { send() }
                if showsCaption {
                    Text(TestAlert.captionText)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .reportedOnScreen(TestAlert.captionText)
                }
                if let line = engine.testAlertLineShown {   // not a full iCloud while signed out
                    Text(line)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .reportedOnScreen(line)
                }
                if case .greyed(let reason) = availability {
                    let words = showsCaption ? reason : TestAlert.underTheList(reason)
                    Text(words)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .reportedOnScreen(words)
                }
            }
        }
    }

    private func send() {
        Task { await engine.sendTestAlert() }
    }
}

/// The PIN that stops a crash-recovery re-arm, shown over the countdown. Its own view so a
/// test can lay it out.
/// The two warnings at the top of the countdown, "Calibrating sensors…", the Calibrated card and the stop PIN pad of an
/// automatic re-arm (ADR 0118): the screen-recording line and the
/// line that Guided Access is off for this arm, first, under REC, each whole at every text size and drawn no larger than
/// accessibility size 3, so both fit the smallest phone at the largest text with
/// room left below; the rest of the screen is drawn at the owner's size. Each line's icon sits in its first row, which
/// leaves the words the screen's whole width.
struct ArmingWarnings: View {
    @ObservedObject var engine: MonitoringEngine
    /// Which screen these are on, told to a test with the line: a screen over another tells its own line apart.
    let place: String
    @Environment(\.isSceneCaptured) private var captured

    /// The largest text size the two lines are drawn at, whatever the owner's setting.
    static let largestTextSize = DynamicTypeSize.accessibility3

    static let countdownPlace = "the countdown"
    static let calibrationPlace = "Calibrating sensors"
    static let cardPlace = "the Calibrated card"
    static let stopPadPlace = "the stop pad"

    /// What the line tells a test, never drawn.
    nonisolated static func lineReport(_ place: String) -> String { "Guided Access line: " + place }

    var body: some View {
        VStack(spacing: 12) {
            if captured {
                Text("\(Image(systemName: "record.circle")) \(ScreenCapture.line)")
                    .font(.footnote)
                    .reportedOnScreen(ScreenCapture.line)
            }
            if engine.armCheckInput.unconfined {
                Text("\(Image(systemName: "exclamationmark.triangle.fill")) \(ArmingView.unconfinedWarning)")
                    .font(.caption)
                    .reportedOnScreen(ArmingView.unconfinedWarning)
                    .reportedFact(Self.lineReport(place))
                    .id(place)   // a new place, as at the card, is a new line, told to a test where it is
            }
        }
        .foregroundStyle(.orange)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)   // whole, never cut short
        .frame(maxWidth: .infinity)
        .dynamicTypeSize(...Self.largestTextSize)
    }
}

struct RecoveryCancelPINView: View {
    @EnvironmentObject private var engine: MonitoringEngine
    var onDone: () -> Void

    var body: some View {
        // The pad covers the countdown while the camera the re-arm warmed keeps running, so it shows the
        // REC badge in a row of its own. Below that row the pad scrolls when it is taller than
        // the room, as at the largest text sizes on a small screen: the badge and Cancel stay reachable
        // instead of being pushed off the top and bottom. Every PIN pad scrolls so since
        // 1.8; one pad throughout, so the digits typed and the lockout survive the camera
        // starting.
        // The two warnings in a region of their own at the top, the pad below them scrolling in the room left, every key,
        // the lockout and Cancel reached there, the countdown running on (ADR 0118).
        VStack(spacing: 0) {
            ArmingWarnings(engine: engine, place: ArmingWarnings.stopPadPlace)
                .padding(.horizontal)
                .padding(.top, 8)
            PINEntryView(title: "Enter PIN to stop re-arming", showsCaptureLine: false) {
                onDone()
                engine.disarm()
            } onCancel: {
                onDone()
            } onFailure: {
                engine.noteWrongPIN(on: .stopReArm)   // a status entry naming the pad (ADR 0109)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher)
    }
}
