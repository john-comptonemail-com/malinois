//
//  MonitoringEngine+TestSensors.swift
//  Malinois
//
//  Test Sensors (the dry run): moved unchanged from MonitoringEngine.swift,
//  which sat at the lint size limit. Members the class needs elsewhere are internal; the stored state stays in
//  the class.
//

import Foundation
import OSLog
import Combine
import UIKit
import AVFoundation
import UserNotifications

/// What one visit of Test Sensors has to itself, from its opening to its close, and no armed session (ADR 0122).
struct TestSensorsVisit: Equatable, Sendable {
    /// A two-camera start failed in this visit: it warms the front camera alone from then on.
    var bothCamerasFailed = false
}

extension MonitoringEngine {

    /// Starts a live sensor test: calibrate, run the enabled monitors, and publish
    /// their readings — but create no events and never engage the covert screen, so
    /// the user can tune sensitivity and confirm placement without polluting the log.
    func startDryRun() {
        guard !isUnderWay, !dryRunActive else { return }
        testSensorsVisit = TestSensorsVisit()   // Sound and Vision are in use from here; both cameras are tried again, as each arm does
        dryRunActive = true
        readHowThePhoneLies()   // for Auto; Vision's first lens comes before any reading, the settled one after
        #if DEBUG
        MotionReadingsRecorder.testSensorsRunning = true   // its readings are no armed session's
        #endif
        dryRunReadings = [:]
        dryRunTrips = [:]
        dryRunCounts = [:]
        lastCalibration = nil
        clearMonitorReadings()
        applyEnabledAndSensitivity()
        // The vision row needs frames: the camera warmed for the test where the armed watch would keep it warm, by the
        // camera-readiness setting and the charging state, never where the watch would see nothing.
        syncVisionTap()
        warmCameraForTestSensors()
        // Settle window first: count down visibly, THEN calibrate — the user is
        // still holding the phone from tapping the button, and that handling is exactly the
        // noise the calibration must not learn.
        startDryRunSettle()
    }

    /// Re-learns the baselines without ending the test.
    ///
    /// Placement testing is iterative — set the phone down, read the numbers, move it, read
    /// again — and every move invalidates the baseline those numbers are measured against.
    /// Vision is the clearest case: its baseline *is* the scene, so after a move the row
    /// reports a large permanent change that means nothing at all. The only way to re-baseline
    /// used to be closing the sheet and reopening it, which also discarded the trip tally the
    /// owner was watching.
    ///
    /// Trip counts are kept on purpose; the settle countdown runs again because tapping the
    /// button is itself handling, and that is exactly the noise calibration must not learn.
    func recalibrateDryRun() {
        guard dryRunActive, dryRunCountdown == nil else { return }
        dryRunGeneration += 1   // a calibration in flight is abandoned: its completion must not fire
        for (_, m) in monitors { m.stop() }
        // Power's stop, whether that tripwire is on or not, ends iOS's reports of the charger, which the camera's Auto mode
        // follows for Vision's row: on again for the rest of the visit.
        UIDevice.current.isBatteryMonitoringEnabled = true
        dryRunTimer?.invalidate(); dryRunTimer = nil
        dryRunReadings = [:]     // no row shows the test before
        clearMonitorReadings()
        dryRunTrips = [:]
        lastCalibration = nil
        startDryRunSettle()
    }

    /// The settle countdown, then calibration. Shared by the initial start and by a
    /// re-calibration so the two can never drift apart.
    private func startDryRunSettle() {
        dryRunCountdown = Self.dryRunSettleSeconds
        dryRunSettleTimer?.invalidate()
        dryRunSettleTimer = Timer.commonMode(interval: 1, repeats: true) { [weak self] in
            guard let self, self.dryRunActive, let remaining = self.dryRunCountdown else { return }
            if remaining > 1 {
                self.dryRunCountdown = remaining - 1
            } else {
                self.dryRunSettleTimer?.invalidate(); self.dryRunSettleTimer = nil
                self.dryRunCountdown = nil
                self.beginDryRunCalibration()
            }
        }
    }

    /// The calibrate-then-watch half of the dry run, after the settle countdown has elapsed.
    private func beginDryRunCalibration() {
        for (_, m) in monitors where m.isEnabled && m.requiresCalibration { m.beginCalibration() }
        let generation = dryRunGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + calibrationDuration) { [weak self] in
            // Stale after a Recalibrate or a stop: the monitors were stopped and a new settle
            // countdown is running — ending "this" calibration would end the NEW one early and
            // start the monitors mid-settle.
            guard let self, self.dryRunActive, self.dryRunGeneration == generation else { return }
            for (_, m) in self.monitors where m.isEnabled && m.requiresCalibration { m.endCalibration() }
            self.lastCalibration = self.makeCalibrationSummary()
            for (_, m) in self.monitors where m.isEnabled { m.start() }
            self.dryRunWatchesSince = self.lapseNow
            self.dryRunTimer = Timer.commonMode(interval: 0.15, repeats: true) { [weak self] in self?.sampleDryRun() }
        }
    }

    private func sampleDryRun() {
        guard dryRunActive else { return }
        var readings: [SensorType: SensorReading] = [:]
        // A row without one says so once it has waited for as long as a reading counts: a good calibration stands above it, and is of the past.
        let hasWaited = lapseNow - dryRunWatchesSince > RecentReadings.maxAge
        for type in SensorType.tripwires {
            guard let m = monitors[type], m.isEnabled else { continue }
            readings[type] = m.liveReading() ?? (hasWaited ? .stopped(type) : nil)
        }
        dryRunReadings = readings
    }

    func stopDryRun() {
        // Only a dry run that is running: arming ends it itself,
        // and the sheet's close that follows, as the screen changes, must not stop the session's monitors or stand its
        // camera down.
        guard dryRunActive else { return }
        dryRunActive = false
        #if DEBUG
        MotionReadingsRecorder.testSensorsRunning = false
        #endif
        dryRunGeneration += 1   // no calibration completion outlives the dry run
        dryRunTimer?.invalidate(); dryRunTimer = nil
        dryRunSettleTimer?.invalidate(); dryRunSettleTimer = nil
        dryRunCountdown = nil
        phonePosition.stop()
        // The dry run may have warmed the camera for the vision row: stood down as at Auto's stand-down, Vision with it,
        // so a warm-up this test asked for, still running, counts for nothing in the next test or watch: its frames, its
        // tap's state and its late answer.
        standDownCamera()
        for (_, m) in monitors { m.stop() }
        dryRunReadings = [:]
        dryRunTrips = [:]
        dryRunCounts = [:]
        testSensorsVisit = nil   // the tripwires and the camera are in use no more
    }

    /// The test view's touch pad reports here. Touch has no switch, so every tap counts.
    func dryRunReportTouch() {
        guard dryRunActive else { return }
        dryRunTrips[.touch] = Date()
        dryRunCounts[.touch, default: 0] += 1
    }
}
