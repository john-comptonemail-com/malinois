//
//  DryRunView.swift
//  Malinois
//
//  Live "Test Sensors" mode: arms the enabled tripwires and shows their readings
//  in real time WITHOUT recording anything or going covert. Lets the user confirm
//  placement, tune sensitivity, and see it work before a real arm — without
//  polluting the (undeletable) event log.
//

import SwiftUI

struct DryRunView: View {
    /// Where Test Sensors' REC row is, for a test, from Home and from Welcome.
    static let badgePlace = "Test Sensors"
    /// At its top, whichever tripwires are on: Sound's own row asks for a clap or a word.
    static let advice = "Move or tap the phone to see each sensor react. Nothing is recorded and no events are logged."

    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    private var testedSensors: [SensorType] {
        SensorType.tripwires.filter { settings.isEnabled($0) }
    }

    /// In Settings' words: the monitor knows only that no picture comes. Nil where a charger is all that is missing, which the row says itself.
    private var whyVisionCannotWork: String? {
        SettingsView.visionCaption(cameraOn: settings.isEnabled(.camera), video: engine.camera.videoPermission, readiness: settings.cameraReadiness)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                // ~10 Hz re-render so the "would trip" highlights decay smoothly.
                MainActorTimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    VStack(spacing: 14) {
                        Text(Self.advice)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                            .reportedOnScreen(Self.advice)

                        if let n = engine.dryRunCountdown {
                            // Settle window: the hand that tapped the button must
                            // be off the phone before the noise floor is learned.
                            HStack(spacing: 8) {
                                Image(systemName: "hand.raised")
                                Text("Set the phone down. Calibrating in \(n)…")
                            }
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                        } else if engine.dryRunActive && engine.lastCalibration == nil {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Calibrating…").foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 8)
                        }

                        if let cal = engine.lastCalibration, !cal.isEmpty {
                            CalibrationSummaryView(summary: cal)
                        }

                        MainActorForEach(testedSensors) { sensor in
                            if sensor == .touch {
                                touchPad
                            } else {
                                let why = sensor == .vision ? whyVisionCannotWork : nil
                                let reading = why.map { SensorReading(value: "-", detail: $0, level: 0, hot: false) } ?? engine.dryRunReadings[sensor]
                                SensorReadingRow(
                                    sensor: sensor,
                                    reading: reading,
                                    count: engine.dryRunCounts[sensor] ?? 0,
                                    tripped: isTripped(sensor, reading: reading),
                                    hint: why == nil ? sensor.testHint : nil)
                            }
                        }

                        if testedSensors.isEmpty {
                            ContentUnavailableView("No sensors enabled",
                                                   systemImage: "sensor.tag.radiowaves.forward",
                                                   description: Text("Enable sensors in Settings to test them."))
                                .padding(.top, 40)
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Test Sensors")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Disabled during the settle countdown — it is already recalibrating.
                    Button("Recalibrate") { engine.recalibrateDryRun() }
                        .disabled(engine.dryRunCountdown != nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        // 2.5.14: the test warms the camera for the vision row, so the indicator shows here too, in a row of its own above
        // Recalibrate and Done, from the engine's camera, which production shares with this screen.
        .recordingRowAboveBar(reportedAs: Self.badgePlace, whileLive: engine.camera.isRecordingActivePublisher)
        .onAppear { engine.startDryRun() }
        .onDisappear { engine.stopDryRun() }
    }

    private func isTripped(_ sensor: SensorType, reading: SensorReading?) -> Bool {
        if reading?.hot == true { return true }
        // Linger longer than the flash, so a trip that was looked away from is still seen.
        if let last = engine.dryRunTrips[sensor], Date().timeIntervalSince(last) < 1.8 { return true }
        return false
    }

    private var touchPad: some View {
        let tripped = isTripped(.touch, reading: nil)
        let count = engine.dryRunCounts[.touch] ?? 0
        return VStack(spacing: 6) {
            Image(systemName: "hand.tap.fill").font(.title2)
            Text(tripped ? "TOUCH DETECTED" : "Tap here to test touch")
                .font(.subheadline.weight(tripped ? .bold : .regular))
            if count > 0 {
                Text("detected \(count)×").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(tripped ? Color.red : .secondary)
        .frame(maxWidth: .infinity, minHeight: 90)
        .background(RoundedRectangle(cornerRadius: 12)
            .fill(tripped ? Color.red.opacity(0.15) : Color.primary.opacity(0.05)))
        .contentShape(Rectangle())
        .onTapGesture { engine.dryRunReportTouch() }
        .animation(.easeOut(duration: 0.2), value: tripped)
    }
}

/// One sensor's live value, bar, and trip threshold — highlighted red when it's
/// currently over the trip point (or just fired in the test).
struct SensorReadingRow: View {
    let sensor: SensorType
    let reading: SensorReading?
    let count: Int
    let tripped: Bool
    /// What to do to see it react; none where nothing would.
    let hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(sensor.displayName, systemImage: sensor.iconName)
                    .font(.subheadline.weight(.semibold))
                    .reportedOnScreen("Test Sensors: " + sensor.displayName)   // for a test to read
                if count > 0 {
                    Text("\(count)×")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.red.opacity(0.15)))
                        .foregroundStyle(.red)
                }
                Spacer()
                Text(reading?.value ?? "-")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(tripped ? Color.red : .primary)
            }
            ProgressView(value: reading?.level ?? 0)
                .tint(tripped ? .red : Brand.blue)
            Text(tripped ? "WOULD TRIP" : (reading?.detail ?? "…"))
                .font(.caption2.weight(tripped ? .bold : .regular))
                .foregroundStyle(tripped ? Color.red : .secondary)
                .reportedOnScreen(reading?.detail ?? "…")
            if let hint {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .reportedOnScreen(hint)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(tripped ? Color.red : Color.clear, lineWidth: 2))
        .animation(.easeOut(duration: 0.2), value: tripped)
    }
}

/// The calibration result card — reused by the arming review and the test view.
struct CalibrationSummaryView: View {
    let summary: CalibrationSummary
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let q = summary.motionQuality {
                row("Resting stability", q, summary.motionDetail)
            }
            if let q = summary.audioQuality {
                row("Ambient noise", q, summary.audioDetail)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Brand.blue.opacity(0.10)))
    }

    /// The label and reading, with the detail beside them; at the accessibility text sizes one under
    /// the other, each the card's width: side by side there, each column was a few letters wide and
    /// words broke ("Rest- / ing").
    @ViewBuilder
    private func row(_ label: String, _ quality: String, _ detail: String?) -> some View {
        let reading = VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).reportedOnScreen(label)
            Text(quality).font(.subheadline.weight(.semibold)).reportedOnScreen(quality)
        }
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                reading
                if let detail {
                    Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary).reportedOnScreen(detail)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                reading
                Spacer()
                if let detail {
                    Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary).reportedOnScreen(detail)
                }
            }
        }
    }
}
