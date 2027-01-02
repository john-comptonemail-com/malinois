//
//  SettingsSecurity.swift
//  Malinois
//
//  Settings' security: the PIN, Guided Access, the pad and Face ID, and the signing key's row
//  (a file of its own for each part of the form, with its words).
//

import SwiftUI

/// The PIN, and what guards an armed session and the app's own screens. Change PIN opens over Settings (`changingPIN`).
struct SettingsSecurityPart: View {
    @Binding var changingPIN: Bool
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var readings: SettingsReadings
    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var cloud: CloudExfiltrator

    private var facts: SettingsFacts {
        SettingsFacts(settings: settings, engine: engine, readings: readings, cloud: cloud, enrollment: .shared)
    }

    var body: some View {
        SettingsToFix(faults: facts.securityFaults)
        Section {
            Button("Change PIN") { changingPIN = true }
                .reportedTap(SettingsView.changePINAction)
            Toggle(isOn: Binding(
                get: { settings.requireGuidedAccess },
                set: { settings.requireGuidedAccess = $0 })) {
                VStack(alignment: .leading) {
                    Text("Require Guided Access")
                    Text(SettingsView.requireGuidedAccessCaption)
                        .font(.caption).foregroundStyle(.secondary)
                        .reportedOnScreen(SettingsView.requireGuidedAccessCaption)
                }
            }
            Toggle(isOn: Binding(
                get: { settings.scramblePINPad },
                set: { settings.scramblePINPad = $0 })) {
                VStack(alignment: .leading) {
                    Text("Scramble PIN pad")
                    ReportedCaption(text: "Randomizes the keypad each time Malinois asks for your PIN, so someone watching can't learn it from finger positions. Slower to enter - leave off if you rely on muscle memory.")
                }
            }
            // Bound to the enrolled set (ADR 0056). One closure for the switch and for a test's press.
            let setUnlock: @MainActor (Bool) -> Void = { on in
                // Off, unless it is tied to the faces enrolled now: on the record before it can be tied anew.
                let found = settings.biometricUnlock && !on ? BiometricBinding.standing() ?? .unbound : .bound
                BiometricBinding.setUnlock(on, settings: settings)
                if found != .bound { engine.noteUnlockTurnedOff(found) }
                readings.readUnlock()
            }
            Toggle(isOn: Binding(
                get: { settings.biometricUnlock },
                set: { setUnlock($0) })) {
                VStack(alignment: .leading) {
                    Text(BiometricKind.current.unlockToggleTitle)
                    Text(BiometricKind.current.unlockToggleCaption)
                        .font(.caption).foregroundStyle(.secondary)
                    if let words = facts.unlockCaption {
                        SettingsNote(text: words, font: .caption)
                    } else if let words = facts.unlockEndedCaption {
                        ReportedCaption(text: words)
                    }
                }
            }
            .reportedAction(BiometricKind.current.unlockToggleTitle) { setUnlock(!settings.biometricUnlock) }
        } footer: {
            Text(SettingsView.guidedAccessFooter)
                .reportedOnScreen(SettingsView.guidedAccessFooter)
        }
    }
}

/// The signing key (its words in `SigningKeyRow`): a certified key's first eight characters, as the verifier
/// names a key, with Copy for the whole ID, so the owner can give it to someone before sending a ZIP; before Apple has
/// certified a key, that it waits for Apple. No row where this iPhone cannot sign. The footer asks to give someone the
/// whole ID, so it shows only under a certified key.
struct SettingsSigningKeyPart: View {
    @EnvironmentObject private var readings: SettingsReadings

    /// Where the row's title and its Copy are laid out, for a test. Never drawn.
    static let titleFrame = "Signing key: its title"
    static let copyFrame = "Signing key: Copy"

    var body: some View {
        if let signingKey = readings.signingKey {
            Section {
                if let whole = SigningKeyRow.copyText(signingKey) {
                    let title = Text(SigningKeyRow.title).reportedFrame(Self.titleFrame)
                    let value = ReportedText(text: SigningKeyRow.value(signingKey)).font(.body.monospaced()).foregroundStyle(.secondary)
                    // On one line where the three fit it whole, else one below the other: at the largest text three columns broke inside the words.
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            title.fixedSize()
                            Spacer()
                            value.fixedSize()
                            copyButton(whole)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            title
                            value.lineLimit(1).minimumScaleFactor(0.5)
                            copyButton(whole)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(SigningKeyRow.title)
                        ReportedText(text: SigningKeyRow.value(signingKey))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                if SigningKeyRow.copyText(signingKey) != nil {
                    ReportedText(text: SigningKeyRow.footer)
                }
            }
        }
    }

    private func copyButton(_ whole: String) -> some View {
        let copy: @MainActor () -> Void = { UIPasteboard.general.string = whole }
        return Button(SigningKeyRow.copy) { copy() }
            .buttonStyle(.borderless)
            .fixedSize()
            .reportedAction(SigningKeyRow.copy, copy)
            .reportedFrame(Self.copyFrame)
    }
}

extension SettingsView {
    /// The Require Guided Access switch's caption, reported on screen for the tests that read Settings as shown. It names
    /// the power-off slider, which Guided Access hides; a forced restart still ends the watch (it
    /// said "powering the device off").
    static let requireGuidedAccessCaption = "Refuse to arm unless Guided Access is on. It's what stops a snoop swiping the app away or using the power-off slider. On by default; while you're still testing, the arming screen can lift it for one arm."

    /// The Security page's footer, reported on screen for the tests that read Settings as shown: that a forced restart
    /// still ends the armed session, which the Require Guided Access caption above does not say, and where Malinois
    /// coaches Guided Access (without repeating that caption).
    static let guidedAccessFooter = "A forced restart still ends the armed session, even under Guided Access. Malinois coaches you through Guided Access on the arming screen."

    /// Under Face ID unlock (or Touch ID's), on but not usable.
    static func unlockUnusableCaption(_ name: String) -> String {
        "\(name) can't be used right now, so the Event Log and Test Sensors ask for your PIN. Check \(name) in iOS Settings."
    }

    /// The same, on but never tied to this iPhone's faces or fingers.
    static func unlockNotSetUpCaption(_ name: String) -> String {
        "\(name) unlock isn't set up on this iPhone, so the Event Log and Test Sensors ask for your PIN. Turn it off and on to set it up."
    }

    /// The same, a face or finger added or removed since it was turned on: what that may mean, and what to do.
    static func unlockChangedCaption(_ kind: BiometricKind) -> String {
        "A face or finger was added or removed on this iPhone since you turned this on, so the Event Log and Test Sensors ask for "
            + "your PIN. If that wasn't you, someone else knows this iPhone's passcode. Check iOS Settings → \(kind.settingsScreen) "
            + "first, then turn this off and on to use \(kind.name) again."
    }

    /// The same once a PIN screen has turned it off for that reason, until its switch is next moved.
    static func unlockEndedCaption(_ kind: BiometricKind) -> String {
        "\(kind.name) unlock turned off: a face or finger was added or removed on this iPhone since you turned it on. If that wasn't you, someone else knows this iPhone's passcode. Check iOS Settings → \(kind.settingsScreen) before you turn it on again."
    }
}
