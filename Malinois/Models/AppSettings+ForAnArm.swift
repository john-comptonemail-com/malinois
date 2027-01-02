//
//  AppSettings+ForAnArm.swift
//  Malinois
//
//  The tripwires and the camera as an arm uses them, which is not always what is saved.
//

import Foundation

extension AppSettings {
    /// The tripwires, and the camera, that an arm uses. Two rules hold whatever is saved: Touch is always on (ADR 0015), and Rear
    /// and Auto, which serve Vision alone, are Front while Vision is off (ADR 0012).
    var effectiveEnabledSensors: Set<SensorType> { Self.withTouch(enabledSensors) }
    var effectiveCameraPosition: CameraChoice {
        Self.cameraChoice(cameraPosition, visionOn: effectiveEnabledSensors.contains(.vision))
    }
}
