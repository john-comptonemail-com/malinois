//
//  SettingsResponse.swift
//  Malinois
//
//  Settings' tripwire response with the alarm on a suspected attack, and the arming delay's row on the overview
//  (a file of its own for each part of the form, with its words).
//

import AVFoundation
import SwiftUI

/// What a trip does: the mode, its message and the siren's ramp.
struct SettingsResponsePart: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var engine: MonitoringEngine   // the camera's permission, which a test's camera answers

    var body: some View {
        Section {
            // "Response mode", and Capture's "Capture mode": both were "Mode" while the headings above them told them apart.
            Picker(selection: Binding(
                get: { settings.responseMode },
                set: { settings.responseMode = $0 })) {
                ForEach(ResponseMode.allCases) { @Sendable in Text($0.displayName).tag($0) }
            } label: {
                Text(SettingsView.responseModeName)
            }
            .reportedOnScreen(SettingsView.responseModeName)
            if settings.responseMode.showsMessage {
                VStack(alignment: .leading, spacing: 4) {
                    Text("On-screen message").font(.caption).foregroundStyle(.secondary)
                    TextField("Message", text: Binding(
                        get: { settings.alertMessage },
                        set: { settings.alertMessage = $0 }), axis: .vertical)
                        .lineLimit(1...3)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                ReportedCaption(text: responseCaption)
                // Not in amber, which on these pages means that something switched on can't work: here all works as it is set.
                if let words = SettingsView.stealthLightNote(for: settings.responseMode, cameraOn: settings.isEnabled(.camera),
                                                             video: engine.camera.videoPermission, illumination: settings.illumination) {
                    Text(words).font(.caption).reportedOnScreen(words)
                }
            }

            if settings.responseMode == .siren {
                Toggle(isOn: Binding(
                    get: { settings.sirenRampUp },
                    set: { settings.sirenRampUp = $0 })) {
                    VStack(alignment: .leading) {
                        Text("Start quiet, then ramp up")
                        ReportedCaption(text: SettingsView.rampCaptionShown(alarmOn: settings.jammingResponse))
                    }
                }
            }
        } footer: {
            if settings.responseMode == .siren {
                ReportedText(text: SettingsView.volumeButtonsNote())
            }
        }
    }

    private var responseCaption: String {
        SettingsView.responseCaption(for: settings.responseMode, alarmOn: settings.jammingResponse,
                                     cameraNote: SettingsView.stealthCameraNote(
                                        cameraOn: settings.isEnabled(.camera), video: engine.camera.videoPermission,
                                        readiness: settings.cameraReadiness))
    }
}

/// "Alarm on suspected attack", below the mode it can override, Stealth included: its four notes stand beside the switch
/// they depend on.
struct SettingsAlarmPart: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var cloud: CloudExfiltrator

    var body: some View {
        Section {
            // The switch on the line of its title, the caption a text of its own below it: as the
            // switch's label, the whole caption put the switch mid-caption at the largest text sizes, its title out of
            // sight.
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Alarm on suspected attack", isOn: Binding(
                    get: { settings.jammingResponse },
                    set: { settings.jammingResponse = $0 }))
                    .reportedFrame(SettingsView.alarmSwitchFrame)
                ReportedCaption(text: SettingsView.alarmCaptionShown(cloudUnavailable: cloud.cloudUnavailable))
                    .reportedFrame(SettingsView.alarmCaptionFrame)
            }
        } footer: {
            // In Siren mode it stands below the mode, which sounds the siren at every trip.
            if settings.jammingResponse, settings.responseMode != .siren { ReportedText(text: SettingsView.volumeButtonsNote()) }
        }
    }
}

/// The arming delay: the row is the setting, and opens a menu in place, whose heading says what the delay is for.
/// A tap on it changes nothing by itself.
struct ArmingDelayRow: View {
    @EnvironmentObject private var settings: AppSettings

    private static func words(_ seconds: Int) -> String { "\(seconds) sec" }

    var body: some View {
        let delays = SettingsView.armingDelays(saved: settings.gracePeriodSeconds)
        Menu {
            Section(SettingsView.armingDelayCaption) {   // iOS draws no heading over a picker here, so each value is a switch
                MainActorForEach(delays, id: \.self) { seconds in
                    Toggle(Self.words(seconds), isOn: Binding(get: { settings.gracePeriodSeconds == seconds },
                                                              set: { _ in settings.gracePeriodSeconds = seconds }))
                }
            }
        } label: {
            HStack(spacing: 6) {
                SettingsRowLabel(name: SettingsView.armingDelayName, row: .init(words: Self.words(settings.gracePeriodSeconds))) {
                    Image(systemName: "timer")
                }
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SettingsView.armingDelayName)
        .accessibilityValue(SettingsView.armingDelaySpoken(settings.gracePeriodSeconds))
        .accessibilityHint(SettingsView.armingDelayCaption)
        .reportedChoices(SettingsView.armingDelayName, delays.map(Self.words)) { chosen in
            if let seconds = delays.first(where: { Self.words($0) == chosen }) { settings.gracePeriodSeconds = seconds }
        }
    }
}

extension SettingsView {
    /// The response picker's name.
    static let responseModeName = "Response mode"

    /// The delay's row, and the values its menu offers, with a `saved` one that is not among them in its
    /// place: it is kept, shown and used until another is chosen.
    static let armingDelayName = "Arming delay"
    static func armingDelays(saved: Int) -> [Int] { Set([5, 10, 15, 20, 30, 45, 60, 90, 120, saved]).sorted() }
    /// The delay as VoiceOver says it: "sec" is for the eye.
    static func armingDelaySpoken(_ seconds: Int) -> String { "\(seconds) seconds" }

    /// The heading of the delay's menu, read while choosing.
    static let armingDelayCaption = "Time to set the device down before monitoring starts. Stay until the Calibrated card shows."

    /// "Alarm on suspected attack"'s caption: what can sound the siren in every mode and what ends it, in words true
    /// without exact timings, which SECURITY.md gives in full.
    /// In a build with iCloud; `alarmCaptionWithoutICloud` in one without.
    static let alarmCaption = "Off: losing the network won't sound the siren, and a flood of triggers won't escalate. On: abandon covert mode when the pattern looks like a sophisticated attack. Once this iPhone has had a network while armed, the siren can sound, even in Stealth, when the network stays gone or when a trip is handled with the network gone. With iCloud backup on, a network failure while sending a trip to iCloud can sound it too, a check of your iCloud account included. It stops after two minutes, at your PIN, or when a lost network returns; another trip can start it again. A sensor flood shows the on-screen warning - it sirens only if your response is Siren."

    /// The same in a build with no iCloud (the Simulator, or a build that could not open its iCloud container), where no
    /// send can fail.
    static let alarmCaptionWithoutICloud = "Off: losing the network won't sound the siren, and a flood of triggers won't escalate. On: abandon covert mode when the pattern looks like a sophisticated attack. Once this iPhone has had a network while armed, the siren can sound, even in Stealth, when the network stays gone or when a trip is handled with the network gone. It stops after two minutes, at your PIN, or when a lost network returns; another trip can start it again. A sensor flood shows the on-screen warning - it sirens only if your response is Siren."

    /// The caption shown: its failed send only in a build with iCloud, whatever the backup switch says, which it names.
    static func alarmCaptionShown(cloudUnavailable: Bool) -> String {
        cloudUnavailable ? alarmCaptionWithoutICloud : alarmCaption
    }

    /// "Start quiet, then ramp up"'s caption, and its note while "Alarm on suspected attack" is on: that alarm, and in
    /// Siren mode a flood's, starts at full volume.
    static let rampCaption = "The alarm opens quietly and rises to full over about 20 seconds, so disarming your own device isn't a jolt. Turn off for maximum volume immediately."

    static let rampAlarmNote = "With “Alarm on suspected attack” on, a suspected attack or a flood of triggers sounds it at full volume at once."

    static func rampCaptionShown(alarmOn: Bool) -> String { alarmOn ? rampCaption + " " + rampAlarmNote : rampCaption }

    /// Where the switch's row and its caption are laid out, for a test of the layout. Debug only.
    static let alarmSwitchFrame = "Alarm on suspected attack: the switch's row"

    static let alarmCaptionFrame = "Alarm on suspected attack: the caption"

    /// The caption under the response mode's picker (unit-tested: the words must say what the code does).
    nonisolated static func responseHint(for mode: ResponseMode) -> String {
        switch mode {
        case .alert:   return "Evidence is captured silently, then a warning appears on the screen."
        case .stealth: return "Covert: no warning appears and the screen stays dark, apart from the REC badge and the iOS recording indicator while the camera or the microphone is on. Evidence is still captured, and uploaded if iCloud is verified and backup is on."
        case .siren:   return "Captures evidence, shows the warning, and sounds a loud alarm (plays even on silent) until the tamper stops or you disarm."
        }
    }

    /// Pure: what follows Stealth's hint while an armed Malinois keeps the camera on, and with it the REC badge and iOS's
    /// indicator: always on Instant, on a charger on Auto, by the rule the engine follows (`CameraReadiness.keepsCameraWarm`). Nil
    /// on Battery saver, and with Camera off or not allowed by iOS.
    nonisolated static func stealthCameraNote(cameraOn: Bool, video: AVAuthorizationStatus, readiness: CameraReadiness) -> String? {
        guard cameraOn, video == .authorized else { return nil }
        if readiness.keepsCameraWarm(charging: false) { return "Malinois keeps the camera on the whole time (Capture → Battery mode)." }
        guard readiness.keepsCameraWarm(charging: true) else { return nil }
        return "On a charger, Malinois keeps the camera on the whole time (Capture → Battery mode)."
    }

    /// Pure: what a photo or clip does to Stealth's dark screen while Illumination can light the room, and what a dark one costs. Nil with
    /// Illumination Off, in the other modes, and with Camera off or refused by iOS, where nothing is taken. Where iOS has not been asked yet the note stands: the
    /// first arm asks, and nobody comes back to this page for it.
    nonisolated static func stealthLightNote(for mode: ResponseMode, cameraOn: Bool, video: AVAuthorizationStatus,
                                             illumination: IlluminationMode) -> String? {
        guard mode == .stealth, cameraOn, [.authorized, .notDetermined].contains(video) else { return nil }
        switch illumination {
        case .off:  return nil
        case .auto: return "In dim light, the screen turns white or the rear light comes on for each photo or clip. To stay dark, set Illumination to Off (Capture); photos and clips may then be black."
        case .on:   return "The screen turns white or the rear light comes on for each photo or clip. To stay dark, set Illumination to Off (Capture); photos and clips may then be black."
        }
    }

    /// The note after each hint while "Alarm on suspected attack" is on: what that switch adds in the mode.
    /// With it off, each hint is true as it is.
    /// The setting's name in quotes, as in Siren mode's line on the arming list.
    nonisolated static func alarmNote(for mode: ResponseMode) -> String {
        switch mode {
        case .alert:   return "With “Alarm on suspected attack” on, a suspected attack also sounds the siren."
        case .stealth: return "With “Alarm on suspected attack” on, a suspected attack still lights the screen with a warning and sounds the siren, and a flood of triggers shows a warning."
        case .siren:   return "With “Alarm on suspected attack” on, a suspected attack sounds it at full volume for up to two minutes; your PIN or a lost network's return ends it sooner."
        }
    }

    /// Below what can sound a siren: the mode, or in the other modes the alarm's switch.
    nonisolated static func volumeButtonsNote(onIOS major: Int = EndingGuidedAccess.thisIOS) -> String {
        "iOS gives no app control of the hardware volume buttons, so the alarm plays at whatever the media volume is. "
            + "Turn OFF Volume Buttons in Guided Access → \(EndingGuidedAccess.settingsButton(onIOS: major)) so it can't be turned down while armed."
    }

    /// The caption shown under the picker: the mode's hint, in Stealth what the camera does (`stealthCameraNote`), and the
    /// mode's note while the alarm's switch is on.
    nonisolated static func responseCaption(for mode: ResponseMode, alarmOn: Bool, cameraNote: String?) -> String {
        var sentences = [responseHint(for: mode)]
        if mode == .stealth, let cameraNote { sentences.append(cameraNote) }
        if alarmOn { sentences.append(alarmNote(for: mode)) }
        return sentences.joined(separator: " ")
    }
}
