//
//  MonitoringEngine+SoundHealth.swift
//  Malinois
//
//  The Sound tripwire's health records: a microphone that stops working during a
//  live watch leaves a quiet status entry, and another when it works again. Kept apart from
//  MonitoringEngine.swift, which sat at the lint size limits.
//

import Foundation

extension MonitoringEngine {
    /// The Sound tripwire's monitor, with its health reports wired to the log.
    func makeAudioMonitor() -> AudioMonitor {
        let audio = AudioMonitor()
        audio.onHealthReport = { [weak self] report in self?.handleSoundHealthReport(report) }
        audio.onPersistentNoise = { [weak self] in self?.tripResponder.handleANoiseThatPersists() ?? false }   // ADR 0127
        return audio
    }

    /// Records a Sound outage or recovery while a watch is live. Like the heat warnings, these ride
    /// the silent audit type: never a siren or a cross-device alert, since a microphone taken by a
    /// call or another app looks the same as one taken on purpose.
    func handleSoundHealthReport(_ report: SoundHealthTracker.Report) {
        guard isLive else { return }
        for kind in Self.soundHealthRecordKinds(report) { logStateChange(.fixed(kind)) }
    }

    /// Pure: the status records each report writes, in their order.
    nonisolated static func soundHealthRecordKinds(_ report: SoundHealthTracker.Report) -> [StatusKind.Fixed] {
        switch report {
        case .unavailable: return [.soundUnavailable]
        case .restored: return [.soundRestored]
        case .unavailableRepeatedly: return [.soundUnavailableRepeatedly]
        case .outageThatIsOver: return [.soundUnavailable, .soundRestored]
        }
    }
}
