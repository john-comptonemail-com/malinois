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

/// Debug builds only: seeds the Event Log with arm/disarm records that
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

/// Sample alerts on this same iPhone, each with the sound that the real one has on another device (ADR 0143): the way to hear Malinois's
/// own sound with one phone. The first has today's words. The rest are the detailed wordings of 1.4, kept for comparison: today's alerts
/// stay generic and do not use AlertRewrite (ADR 0039). This helper never exercises the extension's delivery or cloud-fetch path.
struct Item76AlertPreviewRow: View {
    @EnvironmentObject private var eventStore: EventStore
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Sample alerts, with their sounds") {
                Task { note = await schedule() }
            }
            Text("First a tamper alert as your other devices show it, with Malinois's own sound. Then the older, detailed "
                 + "wordings, \"disarmed\" last. One every 5 seconds: lock the screen to see them arrive.")
                .font(.caption).foregroundStyle(.secondary)
            if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// The samples, in the order they come. `newest`: the log's newest event, if it has one.
    nonisolated static func samples(newest: Event?, device: String) -> [AlertRewrite] {
        let body = CloudExfiltrator.makeTamperSubscription().notificationInfo?.alertBody ?? ""
        var alerts = [AlertRewrite(title: "Malinois", body: body, playsSound: true, timeSensitive: true)]
        if let newest { alerts.append(.forTamper(newest, deviceName: device)) }
        let vision = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.vision], cloudSyncState: .synced)
        alerts.append(.forTamper(vision, deviceName: device))
        alerts.append(.forDisarm(deviceName: device))
        return alerts
    }

    /// The sound of a sample: Malinois's own for a tamper alert, the standard one for "disarmed". The file's name is the alert
    /// extension's (`TamperSound.fileName`), which the app doesn't compile; a test keeps the two equal.
    nonisolated static func sound(for alert: AlertRewrite) -> UNNotificationSound? {
        guard alert.playsSound else { return nil }
        return alert.timeSensitive ? UNNotificationSound(named: UNNotificationSoundName("tamper-alert.wav")) : .default
    }

    private func schedule() async -> String {
        let alerts = Self.samples(newest: eventStore.events.first { !$0.isStateChange }, device: DeviceInfo.name)
        var scheduled = 0
        for (index, alert) in alerts.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = Self.sound(for: alert)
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
