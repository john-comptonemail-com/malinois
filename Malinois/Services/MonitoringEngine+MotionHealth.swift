//
//  MonitoringEngine+MotionHealth.swift
//  Malinois
//
//  The Motion tripwire's monitor, its stall reports wired to the engine: since 1.15
//  each outage writes an entry when it opens and one when readings come back
//  (MonitoringEngine+TripwireOutages.swift). Kept apart from MonitoringEngine.swift, which sat at the lint size limit.
//

import Foundation

extension MonitoringEngine {
    /// The Motion tripwire's monitor, with its stalls and the readings after them wired to the outages.
    func makeMotionMonitor() -> MotionMonitor {
        let motion = MotionMonitor()
        motion.onStall = { [weak self] count, quietFor in self?.handleMotionStall(count: count, quietFor: quietFor) }
        motion.onReadingsBack = { [weak self] in self?.handleMotionReadingsBack() }
        motion.onSilence = { [weak self] silence in self?.motionSilence = silence }   // the arming list's and Settings'
        return motion
    }

    /// From the owner's ARM tap or the automatic re-arm: whether Device motion, on, gets readings, for the arming
    /// list. Its calibration or the arm's end stops it. A look of Settings' that still goes makes way: the arm's is its own.
    func lookForMotionReadings() {
        let motion = monitors[.motion] as? MotionMonitor
        guard settings.effectiveEnabledSensors.contains(.motion) else { motion?.endLooking(); return }
        motion?.startLooking(anew: true)
    }

    /// The same while Settings is open, for its row on the tripwires and the line under Device motion's switch: from its opening, and from the switch
    /// turned on in it. Not while an arm is under way, which has a look of its own.
    func lookForMotionReadingsInSettings() {
        guard !isUnderWay else { return }
        guard settings.effectiveEnabledSensors.contains(.motion) else { return endTheLookOfSettings() }
        (monitors[.motion] as? MotionMonitor)?.startLooking()
    }

    /// Settings closed, or Device motion was switched off in it. An arm that began under Settings, as an automatic re-arm can, keeps its own look:
    /// without it the arming list would say of a Motion without readings that there is nothing to fix.
    func endTheLookOfSettings() {
        guard !isUnderWay else { return }
        (monitors[.motion] as? MotionMonitor)?.endLooking()
    }
}
