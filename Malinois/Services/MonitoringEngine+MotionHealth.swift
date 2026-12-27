//
//  MonitoringEngine+MotionHealth.swift
//  Malinois
//
//  The Motion tripwire's monitor, its stall reports wired to the engine (BACKLOG 144 (g), item 145 step 5): since 1.15
//  each outage writes an entry when it opens and one when readings come back (BACKLOG 265's group 3, part 4;
//  MonitoringEngine+TripwireOutages.swift). Kept apart from MonitoringEngine.swift, which sits at the lint size limit.
//

import Foundation

extension MonitoringEngine {
    /// The Motion tripwire's monitor, with its stalls and the readings after them wired to the outages.
    func makeMotionMonitor() -> MotionMonitor {
        let motion = MotionMonitor()
        motion.onStall = { [weak self] count, quietFor in self?.handleMotionStall(count: count, quietFor: quietFor) }
        motion.onReadingsBack = { [weak self] in self?.handleMotionReadingsBack() }
        motion.onSilence = { [weak self] silence in self?.motionSilence = silence }   // the arming list's (BACKLOG 290)
        return motion
    }

    /// From the owner's ARM tap or the automatic re-arm: whether Device motion, on, gets readings, for the arming list
    /// (BACKLOG 290). Its calibration or the arm's end stops it.
    func lookForMotionReadings() {
        guard settings.effectiveEnabledSensors(pro: entitlements.proActive).contains(.motion) else { return }
        (monitors[.motion] as? MotionMonitor)?.startLooking()
    }
}
