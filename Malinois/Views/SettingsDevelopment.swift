//
//  SettingsDevelopment.swift
//  Malinois
//
//  Debug builds only: the development rows at the foot of Help & feedback.
//

import SwiftUI
import UserNotifications

#if DEBUG

/// Debug-only device-check helpers, including a PIN-recovery preview whose authentication
/// completion never repairs setup or changes the PIN.
struct SettingsDevelopmentPart: View {
    var body: some View {
        Section("Development (debug builds only)") {
            Item79SeedRow()
            Item76AlertPreviewRow()
            PINRecoveryPreviewRow()
        }
    }
}

/// Presents the real recovery authentication UI without changing Keychain or setup state.
/// This entry is reachable only inside authenticated Settings in a Debug build.
private struct PINRecoveryPreviewRow: View {
    @State private var isPresented = false

    var body: some View {
        Button("Preview PIN recovery (no changes)") { isPresented = true }
            .sheet(isPresented: $isPresented) { PINRecoveryPreviewView() }
    }
}

/// Exercises PINRecoveryView's real LocalAuthentication callback. Success only changes this
/// preview's local message; it never calls RootView.resolveRecovery or presents PIN setup.
private struct PINRecoveryPreviewView: View {
    @ObservedObject private var enrollment = CloudEnrollment.shared
    @EnvironmentObject private var engine: MonitoringEngine
    @Environment(\.dismiss) private var dismiss
    @State private var authenticated = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("Preview only. Your PIN and saved data stay unchanged. Cancel the system authentication prompt to test recovery cancellation.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                if authenticated {
                    Spacer()
                    Text("Authentication completed. No changes made.")
                        .multilineTextAlignment(.center)
                    Text("To test cancellation, close this preview and open it again.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                } else {
                    PINRecoveryView(kind: .lostHash, onAuthenticated: { _ in authenticated = true })
                }
            }
            .padding(.top)
            .navigationTitle("PIN recovery preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Debug builds only (item 79's device legs): seeds the Event Log with arm/disarm records that
/// never reached iCloud — the state a long stretch in Airplane Mode leaves — so the sync legs
/// need no hours offline. When the log is full it makes room only by dropping the oldest
/// mirrored copies (iCloud still holds them); an event only this device holds is never pushed
/// out. The records upload to the development iCloud like any others, and each "disarmed" one
/// sends its alert.
struct Item79SeedRow: View {
    @EnvironmentObject private var eventStore: EventStore
    @State private var note: String?

    private var copies: Int { eventStore.events.lazy.filter(\.isMirrored).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Item 79: seed 100 unsynced arm/disarm records") {
                let result = eventStore.seedUnsyncedBacklogForTesting(count: 100)
                if result.added == 0 {
                    note = "Nothing was added: the status history is full and holds no status copies from iCloud, "
                        + "and this device's own events are never pushed out for test data."
                } else {
                    let dropped = result.droppedCopies > 0
                        ? ", dropping the \(result.droppedCopies) oldest copies from iCloud to make room" : ""
                    note = "Added \(result.added)\(dropped). They upload on the next reconnect, "
                        + "foreground, or Event Log visit."
                }
            }
            Text("Log: \(eventStore.events.count) of \(EventStore.maxEvents), \(copies) of them copies from "
                 + "iCloud. The seed uses the 100 status slots and can replace only status copies.")
                .font(.caption).foregroundStyle(.secondary)
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Historical detailed-alert preview for development comparison. Current maintenance
/// notifications stay generic and do not use AlertRewrite (ADR 0039). This helper never
/// exercises the extension's delivery or cloud-fetch path.
struct Item76AlertPreviewRow: View {
    @EnvironmentObject private var eventStore: EventStore
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Preview legacy detailed alerts") {
                Task { note = await schedule() }
            }
            Text("Historical wording, not current generic delivery. Alerts arrive in 5, 10 and 15 seconds "
                 + "from now: lock the screen to see them arrive.")
                .font(.caption).foregroundStyle(.secondary)
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func schedule() async -> String {
        let device = DeviceInfo.name
        var alerts: [AlertRewrite] = []
        if let newest = eventStore.events.first(where: { !$0.isStateChange }) {
            alerts.append(.forTamper(newest, deviceName: device))
        }
        let vision = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.vision], cloudSyncState: .synced)
        alerts.append(.forTamper(vision, deviceName: device))
        alerts.append(.forDisarm(deviceName: device))
        var scheduled = 0
        for (index, alert) in alerts.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = alert.playsSound ? .default : nil
            content.interruptionLevel = alert.timeSensitive ? .timeSensitive : .active
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(5 * (index + 1)), repeats: false)
            let request = UNNotificationRequest(identifier: "malinois.item76.preview.\(index)", content: content,
                                                trigger: trigger)
            if (try? await UNUserNotificationCenter.current().add(request)) != nil { scheduled += 1 }
        }
        return scheduled == alerts.count
            ? "Scheduled \(scheduled)."
            : "Scheduled \(scheduled) of \(alerts.count): check Malinois's notification permission."
    }
}

#endif
