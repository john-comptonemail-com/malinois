//
//  ChangePINView.swift
//  Malinois
//
//  Change PIN, opened from Settings: the current PIN's pad, then the new PIN's setup.
//

import SwiftUI

struct ChangePINView: View {
    /// Where Change PIN's REC row is, for a test (BACKLOG 276's C′), through both its steps.
    static let badgePlace = "Change PIN"

    @ObservedObject private var enrollment = CloudEnrollment.shared
    @EnvironmentObject private var engine: MonitoringEngine
    @Environment(\.dismiss) private var dismiss
    @State private var stage: Stage = .verify
    @State private var error: String?

    enum Stage { case verify, setNew }

    var body: some View {
        Group {
            switch stage {
            case .verify:
                PINEntryView(title: "Enter current PIN") {
                    stage = .setNew
                } onCancel: {
                    dismiss()
                } onFailure: {
                    engine.noteWrongPIN(on: .changePIN)   // a status entry naming the pad (ADR 0109)
                }
            case .setNew:
                // The save and its record are one engine step (item 153's MAL-03; item 162's G1): a failed save
                // records nothing, and a saved one is on the record before the view goes.
                PINSetupView(savePIN: { engine.changePIN(to: $0) }, onDone: { dismiss() })
            }
        }
        // One row through both steps, over the pad's dark (C′).
        .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher, reportedAs: Self.badgePlace)
    }
}
