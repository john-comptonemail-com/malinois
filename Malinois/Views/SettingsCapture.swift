//
//  SettingsCapture.swift
//  Malinois
//
//  Settings' capture: the camera, clips and their sound, which camera, the battery mode and the light
//  (a file of its own for each part of the form, with its words).
//

import AVFoundation
import SwiftUI

/// The camera, and how it captures.
struct SettingsCapturePart: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var readings: SettingsReadings

    @EnvironmentObject private var cloud: CloudExfiltrator

    private var facts: SettingsFacts {
        SettingsFacts(settings: settings, engine: engine, readings: readings, cloud: cloud, enrollment: .shared)
    }

    /// The camera's answer, for the captions under Camera and Vision: the
    /// engine's camera's, as the arm reads it.
    private var videoPermission: AVAuthorizationStatus { engine.camera.videoPermission }

    var body: some View {
        let facts = facts
        SettingsToFix(faults: facts.captureFaults)   // a camera still held
        Section {
            // The camera lives HERE, not under Tripwires: it isn't a tripwire, and
            // sitting beside Vision made it read like one.
            Toggle(isOn: SettingsView.switchBinding(for: .camera, settings: settings, readings: readings)) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {   // or iOS puts the picture above the name (`SettingsNote`)
                        Label(SensorType.camera.displayName, systemImage: SensorType.camera.iconName)
                    }
                    .reportedOnScreen("Switch: " + SensorType.camera.displayName)   // for a test to read
                    Text(SensorType.camera.summary)
                        .font(.caption).foregroundStyle(.secondary)
                    if settings.isEnabled(.camera), let words = SettingsView.cameraCaption(video: videoPermission) {
                        Text(words)   // what is wrong with the camera's permission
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
                Text(SettingsView.captureModeName)
            }
            .reportedOnScreen(SettingsView.captureModeName)
            ReportedCaption(text: SettingsView.photosMakeNoSound)
            if !ResponseTable.takesClips(in: settings.responseMode), settings.captureMode.isClip {
                Text(SettingsView.sirenClipNote)   // The clip settings below do not apply in Siren mode
                    .font(.caption).foregroundStyle(Color.settingsWarning)   // the one warning the row does not show
                    .reportedOnScreen(SettingsView.sirenClipNote)
            }
            if settings.captureMode.isClip {
                // Off by default: clips are video only until the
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
                        ClipAudioCaption(text: clipAudioCaption, warns: facts.clipSoundFails)
                        Text(SettingsView.audioLawfulUse)
                            .font(.caption).foregroundStyle(.secondary)
                            .reportedOnScreen(SettingsView.audioLawfulUse)
                    }
                }
            }
            Picker(selection: SettingsView.whichCamera(settings, engine)) {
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
            if let caption = SettingsView.bothPickerCaption(saved: settings.cameraPosition, multiCam: multiCam, clip: settings.captureMode.isClip) {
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
        }
    }

    /// Whether Vision would watch: on, and with none of the reasons that the Tripwires page gives (`visionCaption`).
    private var visionWatches: Bool {
        settings.isEnabled(.vision)
            && SettingsView.visionCaption(cameraOn: settings.isEnabled(.camera), video: videoPermission,
                                          readiness: settings.cameraReadiness) == nil
    }

    private var clipAudioCaption: String {
        SettingsView.clipAudioCaption(clipAudio: settings.clipAudio, mic: readings.microphone, bothShown: clipAudioBothShown)
    }

    /// Whether the caption under Record audio in clips is Both's.
    private var clipAudioBothShown: Bool {
        SettingsView.bothCaptionShown(saved: settings.cameraPosition, multiCam: multiCam)
    }

    /// Whether this iPhone records both cameras at once, as the engine's camera answers it for the arm: the hardware's
    /// answer on a phone, a test's own camera in a test.
    private var multiCam: Bool { engine.camera.supportsMultiCam }
}

/// The caption under Record audio in clips: amber when it warns, grey otherwise, and what it tells a
/// test of its colour, from the one value.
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

    /// The picker of which camera: what somebody chooses there. That it was Front by their own choice can't be told afterwards, where Vision is switched off next.
    static func whichCamera(_ settings: AppSettings, _ engine: MonitoringEngine) -> Binding<CameraChoice> {
        Binding(get: { settings.cameraPosition }, set: { (settings.cameraPosition, engine.frontWasChosen) = ($0, $0 == .front) })
    }

    /// Under Capture mode, whichever it is: every mode takes photos too, as of a wrong PIN.
    static let photosMakeNoSound = "Photos are taken without iOS's shutter sound. In some countries iOS always plays it."

    static let audioLawfulUse = "Recording people's voices without their consent is against the law in some places. Check the rules where you use Malinois before turning this on."

    /// Under the capture Mode picker while the response is Siren and the mode is a clip: Siren's captures are
    /// photos, so the clip settings below it wait for Alert or Stealth.
    static let sirenClipNote = "Siren mode takes photos instead of clips, so the clip settings apply "
        + "when Tripwire Response is Alert or Stealth."

    /// Pure (unit-tested): under Camera, why nothing can be captured: the camera never asked, or refused,
    /// with where to allow it; nil while it is allowed.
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

    /// Pure (unit-tested): the caption under Record audio in clips: with the
    /// camera the armed session would use on Both, that clips of both cameras have no sound, each of its pieces made of
    /// words only it has, which the release checks look for; otherwise what the switch and iOS's answer on the
    /// microphone come to.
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

    /// Pure (unit-tested): whether the caption under Record audio in clips is a
    /// warning, drawn in amber as the other permissions' lines are: the switch on with the microphone never asked
    /// or turned off for Malinois. Every other caption, Both's included, is grey: nothing the owner switched on
    /// fails there.
    static func clipAudioCaptionWarns(clipAudio: Bool, mic: CameraController.MicrophonePermission, bothShown: Bool) -> Bool {
        !bothShown && clipAudio && mic != .granted
    }

    /// What the caption's colour tells a test that lays Settings out, never drawn (a unit test reads no colour from a
    /// laid-out screen; `ClipAudioCaption` is drawn in its colour for one).
    static func clipAudioCaptionReport(warns: Bool) -> String { "Record audio in clips: caption in " + (warns ? "orange" : "grey") }

    /// Pure (unit-tested): whether the Both caption shows: Both is saved, on a phone that records both cameras at once.
    static func bothCaptionShown(saved: CameraChoice, multiCam: Bool) -> Bool {
        saved == .both && multiCam
    }

    /// Pure (unit-tested): the caption under the Camera picker with Both saved: on a phone that records both cameras at
    /// once, the two cameras' sentence; on one that cannot, that Both captures the front camera only; nil otherwise.
    static func bothPickerCaption(saved: CameraChoice, multiCam: Bool, clip: Bool) -> String? {
        guard saved == .both else { return nil }
        guard multiCam else { return "This device doesn't support multi-cam - “Both” will capture the front camera only." }
        return clip ? "Captures the front and rear cameras simultaneously. Video only; clips of both cameras will not contain audio."
                    : "Captures the front and rear cameras simultaneously."
    }

    /// Pure (unit-tested): under the Camera picker with Both saved, while Vision watches: through the front camera alone,
    /// which lies on the table when the phone is face down.
    static func bothVisionCaption(saved: CameraChoice, visionWatches: Bool) -> String? {
        guard saved == .both, visionWatches else { return nil }
        return "Vision watches through the front camera only. For a phone lying face down, choose Rear."
    }
}
