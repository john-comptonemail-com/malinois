//
//  SettingsCapture.swift
//  Malinois
//
//  Settings' capture: the camera, clips and their sound, which camera, the battery mode and the light
//  (BACKLOG 278, step 4: a file of its own for each part of the form, with its words).
//

import AVFoundation
import SwiftUI

/// The camera, and how it captures.
struct SettingsCapturePart: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var entitlements: ProEntitlements
    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var readings: SettingsReadings

    @EnvironmentObject private var cloud: CloudExfiltrator

    private var facts: SettingsFacts {
        SettingsFacts(settings: settings, entitlements: entitlements, engine: engine, readings: readings, cloud: cloud,
                      enrollment: .shared)
    }

    /// The camera's answer, for the captions under Camera and Vision (BACKLOG 265's group 6, part 1 (e); item 278): the
    /// engine's camera's, as the arm reads it.
    private var videoPermission: AVAuthorizationStatus { engine.camera.videoPermission }

    var body: some View {
        let facts = facts
        SettingsToFix(faults: facts.captureFaults)   // a camera still held (full-112)
        Section {
            // The camera lives HERE, not under Tripwires: it isn't a tripwire, and
            // sitting beside Vision made it read like one (owner request, 2026-08-23).
            Toggle(isOn: SettingsView.switchBinding(for: .camera, settings: settings, readings: readings)) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {   // or iOS puts the picture above the name (`SettingsNote`)
                        Label(SensorType.camera.displayName, systemImage: SensorType.camera.iconName)
                    }
                    .reportedOnScreen("Switch: " + SensorType.camera.displayName)   // for a test to read
                    Text(SensorType.camera.summary)
                        .font(.caption).foregroundStyle(.secondary)
                    if settings.isEnabled(.camera), let words = SettingsView.cameraCaption(video: videoPermission) {
                        Text(words)   // W25 (BACKLOG 265's group 6, part 1 (e)), or A1 (item 278)
                            .font(.caption).settingsWarning()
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
                Text(SettingsView.captureModeName)
            }
            .reportedOnScreen(SettingsView.captureModeName)
            ReportedCaption(text: SettingsView.photosMakeNoSound)
            if !ResponseTable.takesClips(in: settings.responseMode), settings.captureMode.isClip {
                Text(SettingsView.sirenClipNote)   // W35: the clip settings below do not apply in Siren mode
                    .font(.caption).foregroundStyle(Color.settingsWarning)   // the one warning the row does not show
                    .reportedOnScreen(SettingsView.sirenClipNote)
            }
            if settings.captureMode.isClip {
                // Off by default (owner ruling, 2026-09-05): clips are video only until the
                // owner adds sound, and that is the moment iOS asks for the microphone.
                Toggle(isOn: Binding(
                    get: { settings.clipAudio },
                    set: { on in
                        settings.clipAudio = on
                        if SettingsView.asksForMicrophone(switchedOn: on, guidedAccessOn: UIAccessibility.isGuidedAccessEnabled) {
                            readings.requestMicrophone()
                        }
                    })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Record audio in clips")
                        ClipAudioCaption(text: clipAudioCaption, warns: facts.clipSoundFails)   // BACKLOG 273 (2)
                        Text(SettingsView.audioLawfulUse)
                            .font(.caption).foregroundStyle(.secondary)
                            .reportedOnScreen(SettingsView.audioLawfulUse)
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
                Text(SettingsView.whichCameraName)
            }
            .reportedOnScreen(SettingsView.whichCameraName)
            if !settings.isEnabled(.vision) {
                Text("Rear and Auto appear when the Vision tripwire is on: the rear camera is only worth using while the camera is watching the room, as with a phone lying face down.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let caption = settings.cameraPosition.pickerCaption {
                Text(caption)
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let caption = SettingsView.bothPickerCaption(saved: settings.cameraPosition, pro: entitlements.proActive,
                                                            multiCam: multiCam, clip: settings.captureMode.isClip) {
                SettingsLine(text: caption, warns: facts.bothCantRun)
            }
            if let caption = SettingsView.bothVisionCaption(saved: settings.cameraPosition, visionWatches: visionWatches) {
                ReportedCaption(text: caption)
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
            Text("Lights the shot (screen flash front / LED rear) so evidence isn't black. Auto only fires in dim light; Off never does.")
                .font(.caption).foregroundStyle(.secondary)
        } footer: {
            if !entitlements.proActive {
                SettingsLine(text: SettingsView.captureProNote, warns: facts.savedCaptureNeedsPro, font: nil)
            }
        }
    }

    /// Whether Vision would watch: on, Pro's, and with none of the reasons that the Tripwires page gives (`visionCaption`).
    private var visionWatches: Bool {
        settings.effectiveEnabledSensors(pro: entitlements.proActive).contains(.vision)
            && SettingsView.visionCaption(cameraOn: settings.isEnabled(.camera), video: videoPermission,
                                          readiness: settings.cameraReadiness) == nil
    }

    private var clipAudioCaption: String {
        SettingsView.clipAudioCaption(clipAudio: settings.clipAudio, mic: readings.microphone, bothShown: clipAudioBothShown)
    }

    /// Whether the caption under Record audio in clips is Both's.
    private var clipAudioBothShown: Bool {
        SettingsView.bothCaptionShown(saved: settings.cameraPosition, pro: entitlements.proActive, multiCam: multiCam)
    }

    /// Whether this iPhone records both cameras at once, as the engine's camera answers it for the arm: the hardware's
    /// answer on a phone, a test's own camera in a test.
    private var multiCam: Bool { engine.camera.supportsMultiCam }
}

/// The caption under Record audio in clips (BACKLOG 273 (2)): amber when it warns, grey otherwise, and what it tells a
/// test of its colour, from the one value (gpt6.3-astra-f5e8).
struct ClipAudioCaption: View {
    let text: String
    let warns: Bool

    var body: some View {
        Text(text)
            .font(.caption)
            .settingsWarning(warns)
            .reportedFact(SettingsView.clipAudioCaptionReport(warns: warns))
    }
}

extension SettingsView {
    /// The capture picker's name, and that of the picker of which camera.
    static let captureModeName = "Capture mode"
    static let whichCameraName = "Which camera"
    /// Under Capture mode, whichever it is: every mode takes photos too, as of a wrong PIN (BACKLOG 290's number 35; the owner,
    /// 2026-12-22: "Approve all").
    static let photosMakeNoSound = "Photos are taken without iOS's shutter sound. In some countries iOS always plays it."

    /// The page's footer on the free tier, a warning where a saved choice needs Pro.
    static let captureProNote = "“Both” cameras and 5-second / until-clear clips are Pro. The free tier captures a single camera and up to a 3-second clip."

    static let audioLawfulUse = "Recording people's voices without their consent is against the law in some places. Check the rules where you use Malinois before turning this on."

    /// Under the capture Mode picker while the response is Siren and the mode is a clip (W35): Siren's captures are
    /// photos, so the clip settings below it wait for Alert or Stealth.
    static let sirenClipNote = "Siren mode takes photos instead of clips, so the clip settings apply "
        + "when Tripwire Response is Alert or Stealth."

    /// Pure (unit-tested): under Camera, why nothing can be captured: the camera never asked (W25; part 1 (e)), or refused,
    /// with where to allow it (item 278's A1); nil while it is allowed.
    static func cameraCaption(video: AVAuthorizationStatus) -> String? {
        switch video {
        case .notDetermined:
            return "Camera access hasn't been allowed yet, so no photo or clip can be captured. Malinois asks for it at an ARM "
                + "tap that needs it, with Guided Access off."
        case .denied, .restricted:
            return "Camera access is off for Malinois in iOS Settings, so no photo or clip can be captured. Allow Camera under iOS Settings → Apps → Malinois."
        default: return nil
        }
    }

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
    /// warning, drawn in amber as W2 and W25 are: the switch on with the microphone never asked (W1) or turned off for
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

    /// Pure (unit-tested; full-1): under the Camera picker with Both saved, while Vision watches: through the front camera alone,
    /// which lies on the table when the phone is face down.
    static func bothVisionCaption(saved: CameraChoice, visionWatches: Bool) -> String? {
        guard saved == .both, visionWatches else { return nil }
        return "Vision watches through the front camera only. For a phone lying face down, choose Rear."
    }
}
