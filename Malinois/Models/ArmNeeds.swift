//
//  ArmNeeds.swift
//  Malinois
//
//  BACKLOG 265's group 6, part 1 (docs/design/arming-share-settings.md; ADR 0115): what the armed session an ARM tap is
//  starting needs of the camera and the microphone, from one pure rule.
//

import Foundation

/// What needs the microphone, as W3 and W6 say it.
enum MicClause: Equatable, Sendable {
    case clips, sound, both

    /// What goes without the microphone, in W3's and W6's words.
    var words: String {
        switch self {
        case .clips: return "clips have no sound"
        case .sound: return "the Sound tripwire can't listen"
        case .both: return "clips have no sound and the Sound tripwire can't listen"
        }
    }
}

/// The armed session's needs (part 1 (a)), for the session the ARM tap is starting, never the engine's state now: the
/// camera (Camera on, which Vision needs too), Sound (the Sound tripwire on and Pro's), and clips with sound (Camera on
/// and allowed, clips as the armed session records them: not Siren mode's photos, not Both on a phone that records both
/// cameras at once, and Record audio in clips on). It decides the ARM tap's two questions, the arming list's boxes and
/// lines, and the notices; never whether a clip has sound, which stays the grant's alone (`clipAudioAllowed`).
struct ArmNeeds: Equatable, Sendable {
    var camera = false
    var sound = false
    var clips = false

    /// Whether the microphone is needed: by Sound, whatever the camera's answer, or by clips.
    var microphone: Bool { sound || clips }

    /// What needs the microphone, nil when nothing does.
    var micClause: MicClause? {
        switch (sound, clips) {
        case (true, true): return .both
        case (true, false): return .sound
        case (false, true): return .clips
        case (false, false): return nil
        }
    }

    /// The rule, from Pro as `pro` gives it and the settings Pro gives, whether this phone records both cameras at once,
    /// and whether the camera is allowed.
    @MainActor static func forArm(settings: AppSettings, pro: Bool, multiCam: Bool, cameraAllowed: Bool) -> ArmNeeds {
        let sensors = settings.effectiveEnabledSensors(pro: pro)
        let cameraOn = sensors.contains(.camera)
        let clips = MonitoringEngine.micPermissionMatters(
            audioSensorOn: false,
            cameraOn: cameraOn && cameraAllowed,
            captureIsClip: ResponseTable.takesClips(in: settings.responseMode) && settings.effectiveCaptureMode(pro: pro).isClip,
            multiCam: settings.effectiveCameraPosition(pro: pro) == .both && multiCam,
            clipAudioOn: settings.clipAudio)
        return ArmNeeds(camera: cameraOn, sound: sensors.contains(.audio), clips: clips)
    }

    /// Pure (unit-tested; part 1 (b)): whether the ARM tap asks iOS for the microphone: the armed session needs it, iOS
    /// has never been asked, and Guided Access is off, where a blocked question could be taken for a refusal.
    nonisolated static func microphoneQuestionIsDue(needed: Bool, undetermined: Bool, guidedAccessOn: Bool) -> Bool {
        needed && undetermined && !guidedAccessOn
    }
}
