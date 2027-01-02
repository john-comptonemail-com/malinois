//
//  MonitoringEngine+ArmFacts.swift
//  Malinois
//
//  What did not work as an armed session began, for its "armed" entry (ADR 0132). All of it is known before the entry is made, and goes in with it, so
//  that the entry's first signature has it: a fact that came a step later would be a second one, which says something else than the first.
//

import Foundation

/// The facts of an "armed" entry.
struct ArmFacts {
    /// Motion's bar and its sensitivity, or that its calibration learned none (`MonitoringEngine.armedMotionBar`).
    var motionBar: (microG: Int?, sensitivity: Sensitivity, readings: Int?)?
    /// It learned none, and iOS doesn't allow motion data.
    var motionWasNotAllowed = false
    /// Sound was on, and its microphone gave no reading while it calibrated.
    var soundHadNoReadings = false
    /// And iOS doesn't allow its microphone.
    var soundWasNotAllowed = false
    /// Vision was on, and had no camera.
    var visionHadNoCamera = false
    /// Malinois armed the phone again by itself, after a stop.
    var armedByItself = false
    /// Power / Cable was on, and took "on battery" as the normal state.
    var wasOnBattery = false

    /// Puts them on `entry`, before the log has it. What is not so is left out: it would be signed as one more fact that says nothing.
    func fill(_ entry: inout Event) {
        (entry.motionJoltBarMicroG, entry.motionSensitivity, entry.motionReadings) = (motionBar?.microG, motionBar?.sensitivity.rawValue, motionBar?.readings)
        if motionWasNotAllowed { entry.motionWasNotAllowed = true }
        if soundHadNoReadings { entry.soundHadNoReadings = true }
        if soundWasNotAllowed { entry.soundWasNotAllowed = true }
        if visionHadNoCamera { entry.visionHadNoCamera = true }
        if armedByItself { entry.armedByItself = true }
        if wasOnBattery { entry.armedOnBattery = true }
    }
}

extension MonitoringEngine {
    /// What didn't work, as it is now that the sensors have calibrated and monitoring begins. The charger is asked, and not the engine's own note of it, which is
    /// put right only after the entry: the cable can slip out during the countdown.
    var armFacts: ArmFacts {
        var facts = ArmFacts(motionBar: armedMotionBar)
        facts.motionWasNotAllowed = facts.motionBar.map { $0.microG == nil } == true && MotionMonitor.isKeptFromMalinois
        facts.soundHadNoReadings = settings.effectiveEnabledSensors.contains(.audio)
            && (monitors[.audio] as? AudioMonitor)?.calibrationHeardNothing == true
        facts.soundWasNotAllowed = facts.soundHadNoReadings && (monitors[.audio] as? AudioMonitor)?.allowed == false
        facts.visionHadNoCamera = ArmCheck.visionHasNoCamera(armCheckInput)
        facts.armedByItself = armWasAutoRecovered
        facts.wasOnBattery = (monitors[.power] as? PowerMonitor)?.takesBatteryAsNormal == true   // no state, where it is off
        return facts
    }
}
