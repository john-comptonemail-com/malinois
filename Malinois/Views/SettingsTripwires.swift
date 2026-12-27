//
//  SettingsTripwires.swift
//  Malinois
//
//  Settings' tripwires, and their sensitivity
//  (BACKLOG 278, step 4: a file of its own for each part of the form, with its words).
//

import AVFoundation
import SwiftUI

/// The switchable tripwires, then Touch, which has no switch.
struct SettingsTripwiresPart: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var entitlements: ProEntitlements
    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var readings: SettingsReadings

    /// The camera's answer, for the captions under Camera and Vision (BACKLOG 265's group 6, part 1 (e); item 278): the
    /// engine's camera's, as the arm reads it.
    private var videoPermission: AVAuthorizationStatus { engine.camera.videoPermission }

    var body: some View {
        Section {
            // Touch has no switch (item 83, ADR 0015): its row follows the switchable ones.
            MainActorForEach(SensorType.tripwires.filter { $0 != .touch }) { sensor in
                Toggle(isOn: SettingsView.switchBinding(for: sensor, settings: settings, readings: readings)) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Label(sensor.displayName, systemImage: sensor.iconName)
                            if SensorType.proTripwires.contains(sensor) && !entitlements.proActive { ProTag() }
                        }
                        .reportedOnScreen("Tripwire: " + sensor.displayName)   // for a test to read
                        Text(sensor.summary)
                            .font(.caption).foregroundStyle(.secondary)
                        // A Pro tripwire switched on without Pro is stored but clamped off at
                        // arm time (`effectiveSensors`). Without this the toggle reads ON and
                        // the sensor never runs — the user believes they are covered and a
                        // clean log reads as "nothing happened". The saved choice is
                        // deliberately kept, per "store intent, clamp at use", so say so.
                        if sensor.isInertWithoutPro(enabled: settings.isEnabled(sensor),
                                                    pro: entitlements.proActive) {
                            SettingsNote(text: "On, but not running - \(sensor.displayName) needs Pro. Your choice is saved and resumes if you upgrade.")
                        }
                        if sensor == .audio, settings.isEnabled(.audio), readings.microphone == .denied {
                            SettingsNote(text: SettingsView.soundRefusedCaption, symbol: "mic.slash")
                        } else if sensor == .audio, settings.isEnabled(.audio), let words = SettingsView.soundCaption(mic: readings.microphone) {
                            SettingsNote(text: words, symbol: "mic.slash")   // W2 (BACKLOG 265's group 6, part 1 (e))
                        }
                        if sensor == .vision, settings.isEnabled(.vision), entitlements.proActive,   // without Pro, the line above
                           let words = SettingsView.visionCaption(cameraOn: settings.isEnabled(.camera), video: videoPermission,
                                                                  readiness: settings.cameraReadiness) {
                            SettingsNote(text: words)   // A2 (item 278)
                        }
                        if sensor == .vision, settings.isEnabled(.vision) {
                            Text(SettingsView.visionNeedsLight)
                                .font(.caption2).foregroundStyle(.secondary)
                                .reportedOnScreen(SettingsView.visionNeedsLight)
                            Text(CameraChoice.faceDownVisionHint)
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            touchRow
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
}

/// The sensitivity of the tripwires that have one.
struct SettingsSensitivityPart: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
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
            Text(SettingsView.sensitivityCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .reportedOnScreen(SettingsView.sensitivityCaption)
        }
    }

    private func sensitivityBinding(for sensor: SensorType) -> Binding<Sensitivity> {
        Binding(
            get: { settings.sensitivity(for: sensor) },
            set: { settings.sensitivities[sensor] = $0 })
    }
}

extension SettingsView {
    /// Under Vision while it is on (BACKLOG 290's number 10; the owner, 2026-12-22: "Approve all"). "May": nobody has measured it.
    static let visionNeedsLight = "Vision needs light. In the dark, or with the lens covered, it may not see anyone."

    /// Under Settings' sensitivity pickers (item 258's W7; the owner, 2026-11-23: "wording approved").
    static let sensitivityCaption = "Power and Touch have no sensitivity: a cable change or any touch trips them."

    /// Under the Sound tripwire, the microphone refused.
    static let soundRefusedCaption = "Microphone access is off for Malinois in iOS Settings, so the Sound tripwire can't listen. Allow Microphone under iOS Settings → Apps → Malinois."

    /// Pure (unit-tested; part 1 (e)): W2 under the Sound tripwire, the microphone never asked; nil otherwise.
    static func soundCaption(mic: CameraController.MicrophonePermission) -> String? {
        guard mic == .undetermined else { return nil }
        return "Microphone access hasn't been allowed yet, so the Sound tripwire can't listen. Malinois asks for it at an "
            + "ARM tap that needs it, with Guided Access off."
    }

    /// Pure (unit-tested; item 278's A2): under Vision, on with Pro, why it won't monitor: the arming list's reasons that
    /// the owner can put right, in its order (`ArmCheck.visionLine`). Waiting for a charger (Auto) is not one: it works once
    /// plugged in, the caption above says so, and the arming list warns when it matters.
    static func visionCaption(cameraOn: Bool, video: AVAuthorizationStatus, readiness: CameraReadiness) -> String? {
        if !cameraOn { return "Camera is off, so Vision won't monitor. Turn Camera on in Capture." }
        if video != .authorized { return "Malinois isn't allowed to use the camera, so Vision won't monitor." }
        guard readiness == .batterySaver else { return nil }
        return "Battery mode is Battery saver, so Vision won't monitor. Choose Auto or Instant in Capture."
    }

    /// The switch of a tripwire, and of the camera, on `settings`: what switching each one does beside.
    static func switchBinding(for sensor: SensorType, settings: AppSettings, readings: SettingsReadings) -> Binding<Bool> {
        Binding(
            get: { settings.isEnabled(sensor) },
            set: { on in
                if on { settings.enabledSensors.insert(sensor) }
                else { settings.enabledSensors.remove(sensor) }
                // The microphone is asked for here, when the Sound tripwire is switched on,
                // not at launch (item 69); the monitor never records without the grant.
                if sensor == .audio,
                   Self.asksForMicrophone(switchedOn: on, guidedAccessOn: UIAccessibility.isGuidedAccessEnabled) {
                    readings.requestMicrophone()
                }
                // Rear and Auto serve Vision only (ADR 0012): switching it off returns the
                // camera to Front, which is what the picker will offer from now on.
                if !on && sensor == .vision {
                    settings.cameraPosition = AppSettings.cameraChoice(settings.cameraPosition, visionOn: false)
                }
            })
    }
}
