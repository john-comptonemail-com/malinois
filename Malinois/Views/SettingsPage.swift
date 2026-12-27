//
//  SettingsPage.swift
//  Malinois
//
//  The six pages behind Settings' overview (BACKLOG item 278; docs/design/1.17/settings/design.md): what each is called and
//  holds.
//

import SwiftUI

/// Settings' overview, or one of the six pages behind it (item 278).
enum SettingsPage: String, CaseIterable {
    case overview, tripwires, response, capture, security, iCloud, help

    /// Its title, and its row's name on the overview.
    var title: String {
        switch self {
        case .overview: "Settings"
        case .tripwires: "Tripwires"
        case .response: "Tripwire Response"
        case .capture: "Capture"
        case .security: "Security"
        case .iCloud: "iCloud"
        case .help: "Help & feedback"
        }
    }

    /// Its row's symbol.
    var symbol: String {
        switch self {
        case .overview: "gearshape"
        case .tripwires: "waveform.path.ecg"
        case .response: "bell"
        case .capture: "camera"
        case .security: "lock"
        case .iCloud: "icloud"
        case .help: "questionmark.circle"
        }
    }
}

/// What a page holds. Change PIN opens over Settings (`changingPIN`).
struct SettingsPageForm: View {
    let page: SettingsPage
    @Binding var changingPIN: Bool
    @EnvironmentObject private var engine: MonitoringEngine

    var body: some View {
        Form {
            switch page {
            case .overview: EmptyView()
            case .tripwires:
                SettingsTripwiresPart()
                SettingsSensitivityPart()
            case .response:
                SettingsResponsePart()
                SettingsAlarmPart()
            case .capture: SettingsCapturePart()
            case .security:
                SettingsSecurityPart(changingPIN: $changingPIN)
                SettingsSigningKeyPart()
            case .iCloud: SettingsICloudPart()
            case .help:
                SettingsHelpPart()
                #if DEBUG
                SettingsDevelopmentPart()   // development previews/seeders
                #endif
            }
        }
        .onAppear { if page == .iCloud { engine.iCloudPageOpened() } }   // where a failed change is said (item 278)
        .onDisappear { if page == .iCloud { engine.iCloudPageClosed() } }
    }
}

extension SettingsPage {
    /// What a page's row on the overview, the way back, and Done are pressed by in a test. Never drawn.
    var openAction: String { "Settings: open " + rawValue }
    static let backAction = "Settings: back"
    var doneAction: String { self == .overview ? SettingsView.doneAction : "Settings: Done on " + rawValue }
}

#if DEBUG
extension SettingsPage {
    /// What this page tells a test that lays out Settings while it is on screen, so that the test knows it reads the page
    /// it means: a text looked for on another page is always absent. Nothing in Release.
    var mark: String { "Settings page: " + rawValue }
}
#endif

extension View {
    /// Tells a test that lays out this screen that `page` of Settings is on it (item 278). Nothing in Release.
    func reportedSettingsPage(_ page: SettingsPage) -> some View {
        #if DEBUG
        reportedFact(page.mark)
        #else
        self
        #endif
    }
}
