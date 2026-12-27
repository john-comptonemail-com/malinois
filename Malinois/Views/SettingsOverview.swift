//
//  SettingsOverview.swift
//  Malinois
//
//  What Settings opens on: a row for each page, with its present value or what is wrong there (BACKLOG item 278; approved by
//  the owner, 2026-12-21: "Settings - looks good"). `SettingsFacts` holds the rule for what a row may say.
//

import SwiftUI

/// The overview's rows, in three groups. A page's row opens it (`path`); Arming delay is the setting itself; Rate Malinois
/// opens the App Store.
struct SettingsOverview: View {
    @Binding var path: [SettingsPage]
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var cloud: CloudExfiltrator
    @EnvironmentObject private var entitlements: ProEntitlements
    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var readings: SettingsReadings
    @ObservedObject private var enrollment = CloudEnrollment.shared
    /// On a short screen the gaps between the groups give way, never the rows.
    @State private var isShort = false

    var body: some View {
        let facts = SettingsFacts(settings: settings, entitlements: entitlements, engine: engine, readings: readings,
                                  cloud: cloud, enrollment: enrollment)
        Form {
            Section {
                row(.tripwires, facts.tripwiresRow)
                row(.response, facts.responseRow)
                ArmingDelayRow()
                row(.capture, facts.captureRow)
            } header: { ReportedText(text: "Monitoring") }
            Section {
                row(.security, facts.securityRow)
                row(.iCloud, facts.iCloudRow)
            } header: { ReportedText(text: "Device") }
            Section {
                row(.help, .init(words: ""))
                if !readings.guidedAccess { SettingsRateRow() }   // a tap could do nothing then
            } header: { ReportedText(text: "Malinois") }
        }
        .listSectionSpacing(isShort ? .compact : .default)
        .scrollIndicatorsFlash(onAppear: true)   // when it does not all fit, as at larger text (nothing otherwise)
        .onGeometryChange(for: Bool.self) { SettingsOverview.isShort($0.size.height) } action: { isShort = $0 }
    }

    /// Whether a form this tall is a small phone's: about 575 points on an iPhone SE, over 650 on the next smallest.
    nonisolated static func isShort(_ height: CGFloat) -> Bool { height < 620 }

    private func row(_ page: SettingsPage, _ says: SettingsFacts.Row) -> some View {
        NavigationLink(value: page) {
            SettingsRowLabel(name: page.title, row: says) { Image(systemName: page.symbol) }
        }
        .reportedAction(page.openAction) { withoutAnimation { path = [page] } }
    }
}

/// The overview's last row (item 279; RULED, 2026-12-21): the App Store's review page for Malinois, on the owner's tap alone.
/// Its arrow points out of the app, where the others point to a page; VoiceOver says it in words.
struct SettingsRateRow: View {
    @Environment(\.openURL) private var openURL

    private func openReviewPage() { openURL(AppLinks.review) }

    var body: some View {
        Button(action: openReviewPage) {
            HStack(spacing: 8) {
                SettingsRowLabel(name: "Rate Malinois", row: .init(words: "")) { Image(systemName: "star") }
                Image(systemName: "arrow.up.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(SettingsView.rateHint)
        .reportedAction(SettingsView.rateAction, openReviewPage)
    }
}

extension SettingsView {
    /// What VoiceOver says after the row's name (R3): leaving Malinois closes Settings, everything in it saved.
    static let rateHint = "Opens the App Store and closes Settings."
    /// The row, under which a test presses it. Never drawn.
    static let rateAction = "Settings: Rate Malinois"
}
