//
//  SettingsShared.swift
//  Malinois
//
//  What the parts of Settings share: what iOS says, read once for all of them, the Pro marks and the reported captions
//  (BACKLOG 278, step 4: a file of its own for each part of the form, with its words).
//

import SwiftUI

/// What iOS says that Settings shows, read each time Settings opens and again after each answer given in it, not by each of
/// its parts. One for each opening: `SettingsView` makes it and hands it down.
@MainActor
final class SettingsReadings: ObservableObject {
    /// Guided Access blocks leaving the app, which is what the Help links do — tracked so the
    /// page's footer can say so while it is on (same pattern as the PIN pad's caption). It also
    /// greys out Verify iCloud access, whose Face ID / passcode sheet iOS holds until it ends (item 135).
    @Published var guidedAccess = UIAccessibility.isGuidedAccessEnabled
    /// The microphone permission, re-read after every prompt this screen raises (item 69).
    @Published var microphone = CameraController.microphonePermission
    /// Whether Face ID or Touch ID can't be used, for a reason that lasts (item 278's A13).
    @Published var unlockUnusable = false
    /// How the unlock stands with the faces or fingers enrolled now (full-18); nil where nothing can be compared.
    @Published var unlockStanding: BiometricBinding.Verdict?
    /// Whether a PIN screen turned the unlock off for changed faces or fingers (W17).
    @Published var unlockEndedByNewFaces = false
    /// Whether this iPhone has no passcode (item 278's D15).
    @Published var passcodeMissing = false
    /// Whether another device's evidence has reached this phone (`MonitoringEngine.otherDeviceSeen`): before that, nothing is
    /// lost when other devices' alerts can't be shown here (item 278).
    @Published var otherDeviceSeen = false
    /// Whether there is a network, as `ConnectivityMonitor` last found it.
    @Published var online = true
    /// The signing key, read from the signer each time Settings opens (item 199); nil until read, and where this iPhone
    /// cannot sign.
    @Published var signingKey: SigningKey?

    /// Reads the permissions, and what else its rows need of this phone, as Settings opens.
    func read(for engine: MonitoringEngine) async {
        microphone = CameraController.microphonePermission
        readUnlock()
        passcodeMissing = engine.armingDevicePasscodeMissingNow
        otherDeviceSeen = engine.anotherDeviceSeen
        if !engine.notificationsRead { await engine.refreshNotificationHealth() }   // read already, but in a test (full-118)
    }

    /// Whether the unlock can be used, and is still tied to the faces or fingers enrolled now: looking changes nothing.
    func readUnlock() {
        unlockUnusable = BiometricBinding.unusable
        unlockStanding = BiometricBinding.standing()
        unlockEndedByNewFaces = BiometricBinding.endedByNewFaces
    }

    /// Asks iOS for the microphone if it has never been asked, then re-reads the answer for
    /// the captions that depend on it (item 69).
    func requestMicrophone() {
        Task {
            _ = await CameraController.requestMicrophoneAccessIfUndetermined()
            microphone = CameraController.microphonePermission
        }
    }
}

/// Small "PRO" pill for a control that needs Pro, on an install without it. There is none (ADR 0128); it goes with the check.
struct ProTag: View {
    var body: some View {
        Text("PRO")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
            .foregroundStyle(.tint)
            .reportedOnScreen("PRO")
    }
}

/// A row's symbol, name and value on one line; the value under the name where the two don't fit one line, as on a narrow phone
/// or at larger text; and without the symbol where the name doesn't fit beside it, at the largest sizes, so that no name
/// breaks inside a word. In amber, with a triangle, when it warns (item 278).
///
/// Not a `Label`: in a list it takes more room than it tells `ViewThatFits`, which then took for one line what was not.
struct SettingsRowLabel<Icon: View>: View {
    let name: String
    let row: SettingsFacts.Row
    @ViewBuilder let icon: () -> Icon
    /// The symbols' column, as wide as a list's own, so that the names stand under each other.
    @ScaledMetric private var column: CGFloat = 28

    private var title: some View {
        Text(name).foregroundStyle(Color.primary).reportedFrame(SettingsView.rowNameFrame(name))
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    /// The symbol and the name on one line. The symbol adds nothing to the row's height.
    private var symbolAndTitle: some View {
        HStack(spacing: 12) {
            icon().imageScale(.large).foregroundStyle(Color.accentColor).accessibilityHidden(true).frame(width: column, height: 1)
            title
        }
        .fixedSize()
    }

    private var value: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if row.warns { SettingsWarningMark().font(.footnote) }
            Text(row.words).font(.body).reportedFrame(SettingsView.rowValueFrame(name))
        }
        .foregroundStyle(row.warns ? Color.settingsWarning : Color.secondary)
    }

    /// The value under the name: it may take a second line, so its length decides nothing. At the largest sizes it is drawn no
    /// larger than its longest word has room for, beside its triangle: "Notifications" broke in two on a small phone with
    /// Display Zoom.
    @ViewBuilder private var valueBelow: some View {
        if !row.words.isEmpty {
            ViewThatFits(in: .horizontal) {
                valueDrawn(upTo: .accessibility5)
                valueDrawn(upTo: .accessibility3)
                valueDrawn(upTo: .accessibility1)
                valueDrawn(upTo: .xLarge)
            }
            .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The value at the owner's text size, at most `largest`, needing no more width than its longest word: that word, on one line
    /// and never seen, is what `ViewThatFits` measures. Both name their font, the list's own: without one, a list row's text is
    /// drawn at the owner's size whatever limit stands here.
    private func valueDrawn(upTo largest: DynamicTypeSize) -> some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 4) {
                if row.warns { Image(systemName: "exclamationmark.triangle.fill").font(.footnote) }
                Text(row.words.split(separator: " ").max { $0.count < $1.count } ?? "").font(.body)
            }
            .fixedSize()
            .hidden()
            .accessibilityHidden(true)
            value.frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .dynamicTypeSize(...largest)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                symbolAndTitle
                Spacer(minLength: 8)
                value.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                symbolAndTitle
                valueBelow
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                valueBelow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .reportedOnScreen(row.words)
        .reportedFact(SettingsView.rowReport(name, row))
    }
}

extension Color {
    /// Settings' warnings: amber, darker in the light look, where iOS's orange is hard to read on white (item 278).
    static let settingsWarning = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0xF7 / 255, green: 0xB3 / 255, blue: 0x4C / 255, alpha: 1)
            : UIColor(red: 0x97 / 255, green: 0x50 / 255, blue: 0x0C / 255, alpha: 1)
    })
}

extension View {
    /// The look of a line of Settings that may warn: amber while it does, grey otherwise. It tells a test which, so that a
    /// page can be held to its row (item 278).
    func settingsWarning(_ warns: Bool = true) -> some View {
        foregroundStyle(warns ? Color.settingsWarning : Color.secondary).reportedFact(SettingsView.warningReport(warns))
    }
}

/// The triangle beside words that are a warning here and can be a plain value elsewhere: VoiceOver, which reads no colour, says
/// so (full-115).
struct SettingsWarningMark: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .accessibilityLabel(SettingsView.warningSpoken)
            .reportedFact(SettingsView.spokenReport(SettingsView.warningSpoken))
    }
}

/// A warning under a switch, its picture beside its words. Not a `Label`: one that stands straight in a switch's row has its
/// picture above its title there, as iOS lays it out.
struct SettingsNote: View {
    let text: String
    var symbol = "exclamationmark.triangle.fill"
    var font = Font.caption2

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbol).accessibilityHidden(true)   // the words say it all
            Text(text).reportedOnScreen(text)
        }
        .font(font)
        .settingsWarning()
    }
}

/// A line of a page that stands there whether it warns or not: in amber, with the triangle, while it does.
struct SettingsLine: View {
    let text: String
    let warns: Bool
    /// Nil where the place has its own, as a footer has.
    var font: Font? = .caption

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if warns { SettingsWarningMark() }
            Text(text)
        }
        .settingsWarning(warns)
        .reportedOnScreen(text)
    }

    var body: some View {
        if let font { line.font(font) } else { line }
    }
}

/// The group at the top of a page: what is switched on there and can't work, worst first, each with what to do.
struct SettingsToFix: View {
    let faults: [SettingsFacts.Fault]
    /// The changes that failed, first (`SettingsChanges`).
    var changes: [SettingsChanges.Change] = []
    var askForNotifications: @MainActor () -> Void = {}
    @EnvironmentObject private var engine: MonitoringEngine

    var body: some View {
        let said = faults.filter { $0.sentence != nil && !$0.isAChange }
        if !changes.isEmpty || !said.isEmpty {
            Section {
                MainActorForEach(changes, id: \.self) { change in
                    if let line = engine.settingsChanges.line(change) {
                        row(SettingsFacts.changeFailed) { SettingsChangeLine(change: change, line: line, font: .subheadline) }
                    }
                }
                MainActorForEach(said, id: \.row) { fault in
                    if let sentence = fault.sentence {
                        row(fault.row) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(sentence).font(.subheadline).reportedOnScreen(sentence)
                                if fault.offersNotifications {
                                    Button(SettingsView.notificationsAllow) { askForNotifications() }
                                        .font(.caption.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
                                        .reportedAction(SettingsView.fixAllowAction) { askForNotifications() }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func row(_ words: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            SettingsWarningMark().settingsWarning()
            content()
        }
        .reportedFact(SettingsView.fixReport(words))
    }
}

/// What a change made in Settings came to (item 278), as the engine keeps it, telling the engine that it has been on
/// screen: a row further down the form is not drawn, and does not say so, until it is scrolled to. Not while Malinois's privacy
/// cover is over it, from which Malinois may leave the screen, Settings closing (full-213); and the engine counts nothing as seen
/// in a Settings that has been told to close (mythos-117-4).
struct SettingsChangeLine: View {
    @EnvironmentObject private var engine: MonitoringEngine
    @Environment(\.scenePhase) private var scenePhase
    let change: SettingsChanges.Change
    let line: String
    var warns = true
    var font = Font.caption

    var body: some View {
        Text(line).font(font).settingsWarning(warns)
            .reportedOnScreen(line)
            .onChange(of: engine.settingsChanges.results[change], initial: true) {
                if scenePhase != .inactive, UIApplication.shared.applicationState == .active { engine.sawSettingsChange(change) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { engine.sawSettingsChange(change) }
            }
    }
}

/// A caption that shows `text` and tells a test that lays out the screen the same `text`: one value for both, so what a
/// test reads is what is drawn (gpt6.3-astra-f4w10: a caption shown and reported from two values let a stale shown
/// text pass).
struct ReportedCaption: View {
    let text: String

    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).reportedOnScreen(text)
    }
}

/// As `ReportedCaption`, for a text that takes its look from where it stands: a footer, or a row's value.
struct ReportedText: View {
    let text: String

    var body: some View { Text(text).reportedOnScreen(text) }
}

extension SettingsView {
    /// What a page's group of what is wrong tells a test of each line, by its row's words. Never drawn.
    static func fixReport(_ row: String) -> String { "To fix: " + row }
    /// The button that asks iOS for notifications in that group, under which a test presses it.
    static let fixAllowAction = "To fix: Allow"

    /// What a line that may warn tells a test. Never drawn.
    static func warningReport(_ warns: Bool) -> String { "Settings: a line in " + (warns ? "amber" : "grey") }

    /// What VoiceOver says of a warning's triangle, and what that tells a test. Never drawn.
    static let warningSpoken = "Warning"
    static func spokenReport(_ words: String) -> String { "Spoken: " + words }

    /// Where a row's name and its value are laid out, for a test. Never drawn.
    static func rowNameFrame(_ name: String) -> String { "Row name: " + name }
    static func rowValueFrame(_ name: String) -> String { "Row value: " + name }

    /// What a row tells a test that lays it out: its name and value, and whether it warns. Never drawn.
    static func rowReport(_ name: String, _ row: SettingsFacts.Row) -> String {
        "Row: \(name): \(row.words)" + (row.warns ? " (warning)" : "")
    }

    /// Pure (unit-tested; part 1 (b)): whether switching a setting on asks iOS for the microphone: never under Guided
    /// Access, where a blocked question could be taken for a refusal.
    static func asksForMicrophone(switchedOn: Bool, guidedAccessOn: Bool) -> Bool { switchedOn && !guidedAccessOn }
}
