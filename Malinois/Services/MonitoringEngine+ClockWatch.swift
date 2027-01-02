//
//  MonitoringEngine+ClockWatch.swift
//  Malinois
//
//  A clock jump during a live watch leaves a quiet status entry. Kept
//  apart from MonitoringEngine.swift, which sat at the lint size limits.
//

import Foundation

extension MonitoringEngine {
    /// Times the watch from go-live against a clock no setting can move (`ClockWatch`).
    func startClockWatch() {
        clockWatch.start { [weak self] seconds in self?.recordClockChange(seconds) }
    }

    /// A jump the clock watch saw. Like the heat warnings it rides the silent audit type, never a
    /// siren or a cross-device alert: an automatic time correction looks the same as a deliberate
    /// change. Recorded only while a watch is live (nothing while disarmed).
    func recordClockChange(_ seconds: Int) {
        guard isLive else { return }
        logStateChange(.clockChanged(seconds: seconds))
    }
}
