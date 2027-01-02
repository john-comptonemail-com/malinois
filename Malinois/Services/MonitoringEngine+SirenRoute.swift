//
//  MonitoringEngine+SirenRoute.swift
//  Malinois
//
//  Where the siren plays (ADR 0062, in place of ADR 0053's countdown warning): in
//  Siren mode from this iPhone's speaker whatever is connected, and an alarm that plays anywhere else is logged. Kept
//  apart from MonitoringEngine.swift, which sat at the lint size limits.
//

import Foundation

extension MonitoringEngine {
    /// Logs where an alarm played when that was not this iPhone's speaker: a status entry, silent on the other devices as
    /// every status entry is. The siren tells it once an alarm (`SirenPlayer.onPlayingElsewhere`).
    func noteSirenPlayedElsewhere(_ output: SirenOutput) {
        logStateChange(.sirenElsewhere(device: output.name))
    }

    #if DEBUG
    /// Test-only: where the siren plays, in place of iOS's route (the siren's own seam).
    var sirenOutputsForTesting: [SirenOutput]? {
        get { siren.outputsForTesting }
        set { siren.outputsForTesting = newValue }
    }
    #endif
}
