//
//  ProtectionSettings.swift
//  Malinois
//
//  The settings a PIN-holder could weaken before the owner's next session:
//  every switchable tripwire (the Camera tripwire included; Touch cannot be switched off),
//  Require Guided Access, alerts to the owner's other devices, and the jamming
//  response. A change to any of them leaves an audit record. Since 1.8.2 seven
//  more, set to a value or switched: the response mode, sensitivity, the grace period, the camera's
//  battery mode, illumination, Face ID unlock and iCloud storage's retention. Since 1.18 three more: which
//  camera, the capture mode, and whether clips have sound.
//

import Foundation

/// A snapshot of the protection settings, compared with the last one the log recorded.
struct ProtectionSettings: Codable, Equatable {
    /// The switchable tripwires that are on. Touch is never in it: it cannot be switched off.
    var tripwires: Set<SensorType>
    var requireGuidedAccess: Bool
    var otherDeviceAlerts: Bool
    var jammingResponse: Bool
    // Since 1.8.2. Optional, so a baseline recorded before them still reads: a setting it lacks is
    // never compared with it, and launch fills it in without a record (`fillingMissing`).
    var sensitivities: [SensorType: Sensitivity]?
    var gracePeriodSeconds: Int?
    var responseMode: ResponseMode?
    var cameraReadiness: CameraReadiness?
    var illumination: IlluminationMode?
    var biometricUnlock: Bool?
    var cloudRetention: CloudRetention?
    // Since 1.18, in the same way.
    var captureMode: CaptureMode?
    var clipAudio: Bool?
    var cameraPosition: CameraChoice?

    init(tripwires: Set<SensorType>, requireGuidedAccess: Bool, otherDeviceAlerts: Bool, jammingResponse: Bool,
         sensitivities: [SensorType: Sensitivity]? = nil, gracePeriodSeconds: Int? = nil, responseMode: ResponseMode? = nil,
         cameraReadiness: CameraReadiness? = nil, illumination: IlluminationMode? = nil, biometricUnlock: Bool? = nil,
         cloudRetention: CloudRetention? = nil, captureMode: CaptureMode? = nil, clipAudio: Bool? = nil, cameraPosition: CameraChoice? = nil) {
        self.tripwires = tripwires.subtracting([.touch])
        self.requireGuidedAccess = requireGuidedAccess
        self.otherDeviceAlerts = otherDeviceAlerts
        self.jammingResponse = jammingResponse
        self.sensitivities = sensitivities
        self.gracePeriodSeconds = gracePeriodSeconds
        self.responseMode = responseMode
        self.cameraReadiness = cameraReadiness
        self.illumination = illumination
        self.biometricUnlock = biometricUnlock
        self.cloudRetention = cloudRetention
        self.captureMode = captureMode
        self.clipAudio = clipAudio
        self.cameraPosition = cameraPosition
    }

    /// The owner's settings as they stand.
    init(_ settings: AppSettings) {
        self.init(tripwires: settings.enabledSensors, requireGuidedAccess: settings.requireGuidedAccess,
                  otherDeviceAlerts: settings.notifyOtherDevices, jammingResponse: settings.jammingResponse,
                  sensitivities: settings.sensitivities, gracePeriodSeconds: settings.gracePeriodSeconds,
                  responseMode: settings.responseMode, cameraReadiness: settings.cameraReadiness,
                  illumination: settings.illumination, biometricUnlock: settings.biometricUnlock,
                  cloudRetention: settings.cloudRetention, captureMode: settings.captureMode, clipAudio: settings.clipAudio,
                  cameraPosition: settings.cameraPosition)
    }

    /// This snapshot with each value it lacks taken from `current`: a baseline recorded before 1.8.2, or before 1.18, adopts
    /// them at launch without a record (ADR 0019), so the first change after the update is compared with them.
    func fillingMissing(from current: ProtectionSettings) -> ProtectionSettings {
        var filled = self
        filled.sensitivities = sensitivities ?? current.sensitivities
        filled.gracePeriodSeconds = gracePeriodSeconds ?? current.gracePeriodSeconds
        filled.responseMode = responseMode ?? current.responseMode
        filled.cameraReadiness = cameraReadiness ?? current.cameraReadiness
        filled.illumination = illumination ?? current.illumination
        filled.biometricUnlock = biometricUnlock ?? current.biometricUnlock
        filled.cloudRetention = cloudRetention ?? current.cloudRetention
        filled.captureMode = captureMode ?? current.captureMode
        filled.clipAudio = clipAudio ?? current.clipAudio
        filled.cameraPosition = cameraPosition ?? current.cameraPosition
        return filled
    }

    /// This snapshot as it is compared with `recorded`, and remembered. Switching Vision off takes the camera from Rear or Auto back to Front by itself (ADR 0012), and
    /// Vision's own record says so: nobody chose Front. So the earlier choice stands while Vision is off. Vision on again with the camera still at Front is a
    /// change that has its record then, in a later visit too.
    func withTheCameraThatVisionTookAlong(from recorded: ProtectionSettings) -> ProtectionSettings {
        guard !tripwires.contains(.vision), cameraPosition == .front, let earlier = recorded.cameraPosition, earlier.needsVision else { return self }
        var kept = self
        kept.cameraPosition = earlier
        return kept
    }

    /// The switchable tripwires in the app's own order. Touch is not one: it cannot be switched off. Nor is a tripwire of earlier
    /// versions: a baseline that 1.16 recorded can hold Proximity, and the update that took it out is no change of the owner's (ADR 0121).
    static let switchableTripwires: [SensorType] = SensorType.allCases.filter { $0 != .touch && !SensorType.retiredTripwires.contains($0) }

    /// Pure (unit-tested): the audit kinds for what changed between two snapshots, one per setting
    /// that changed, weakening or restoring, in a fixed order: the tripwires in the app's own
    /// order, then Guided Access, the other devices' alerts, the jamming response, then the ten
    /// since 1.8.2 and 1.18 in the order of the Settings screen.
    static func changeKinds(from old: ProtectionSettings, to new: ProtectionSettings) -> [String] {
        var kinds: [String] = []
        for tripwire in switchableTripwires where old.tripwires.contains(tripwire) != new.tripwires.contains(tripwire) {
            kinds.append(Event.protectionChangeKind(tripwire.rawValue, on: new.tripwires.contains(tripwire)))
        }
        let named: [(String, Bool, Bool)] = [
            ("requireGuidedAccess", old.requireGuidedAccess, new.requireGuidedAccess),
            ("otherDeviceAlerts", old.otherDeviceAlerts, new.otherDeviceAlerts),
            ("jammingResponse", old.jammingResponse, new.jammingResponse),
        ]
        for (name, before, after) in named where before != after {
            kinds.append(Event.protectionChangeKind(name, on: after))
        }
        return kinds + valueChangeKinds(from: old, to: new)
    }

    /// The ten since 1.8.2 and 1.18, in the order of the Settings screen: the response mode, sensitivity
    /// (only where Settings offers it), the grace period, the capture mode, the clips' sound, which camera, the battery mode, illumination,
    /// Face ID unlock, retention. A setting either snapshot lacks is not compared. A tripwire without a sensitivity of its own runs on the default, and is
    /// compared as that: one that came after the install has none saved until somebody chooses it.
    private static func valueChangeKinds(from old: ProtectionSettings, to new: ProtectionSettings) -> [String] {
        var kinds: [String] = []
        func compare(_ name: String, _ before: String?, _ after: String?) {
            if let before, let after, before != after { kinds.append(Event.settingValueKind(name, after)) }
        }
        compare("responseMode", old.responseMode?.rawValue, new.responseMode?.rawValue)
        for tripwire in SensorType.sensitivityTripwires {
            compare("sensitivity." + tripwire.rawValue, old.sensitivities.map { ($0[tripwire] ?? .whenNoneIsSaved).rawValue },
                    new.sensitivities.map { ($0[tripwire] ?? .whenNoneIsSaved).rawValue })
        }
        compare("gracePeriod", old.gracePeriodSeconds.map(String.init), new.gracePeriodSeconds.map(String.init))
        compare("captureMode", old.captureMode?.rawValue, new.captureMode?.rawValue)
        if let before = old.clipAudio, let after = new.clipAudio, before != after { kinds.append(Event.protectionChangeKind("clipAudio", on: after)) }
        compare("cameraPosition", old.cameraPosition?.rawValue, new.cameraPosition?.rawValue)
        compare("cameraReadiness", old.cameraReadiness?.rawValue, new.cameraReadiness?.rawValue)
        compare("illumination", old.illumination?.rawValue, new.illumination?.rawValue)
        if let before = old.biometricUnlock, let after = new.biometricUnlock, before != after {
            kinds.append(Event.protectionChangeKind("biometricUnlock", on: after))
        }
        compare("cloudRetention", old.cloudRetention?.asOffered.rawValue, new.cloudRetention?.asOffered.rawValue)
        return kinds
    }
}
