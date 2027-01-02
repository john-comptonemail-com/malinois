//
//  SettingsHelp.swift
//  Malinois
//
//  Settings' last page: the links to help, the privacy policy and the source
//  (a file of its own for each part of the form, with its words).
//

import SwiftUI

/// The app's outbound links but one — Help & FAQ, the privacy policy, and the
/// public source — on Settings' last page. (The fourth, the App Store's review page, is the
/// overview's last row.) Settings is PIN-gated and reachable only while disarmed, so
/// leaving the app from here is harmless; never put a link on `ArmedView`, where leaving is
/// exactly what Guided Access exists to prevent. Under Guided Access a tap silently does
/// nothing, so the footer says so and every row offers copy-the-address as the way out. The
/// destinations live in `AppLinks`, pinned by test.
struct SettingsHelpPart: View {
    @EnvironmentObject private var readings: SettingsReadings

    var body: some View {
        Section {
            MainActorForEach(AppLinks.rows) { row in
                Link(destination: row.url) {
                    Label(row.title, systemImage: row.symbol)
                }
                .contextMenu {
                    Button("Copy link", systemImage: "doc.on.doc") {
                        UIPasteboard.general.url = row.url
                    }
                }
            }
        } footer: {
            Text(AppLinks.footer(guidedAccessActive: readings.guidedAccess))
        }
    }
}
