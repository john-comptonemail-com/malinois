//
//  CoreTypes.swift
//  Malinois
//
//  Shared enumerations used across the monitoring engine, sensors, and UI.
//

import Foundation

/// The identities of the tripwires, and of the Camera. `proximity` is one of earlier versions: since 1.16.2 it is never
/// enabled or armed, and stays a value only so that events and settings records of those versions, here and on the owner's
/// other devices, are read (ADR 0121).
enum SensorType: String, Codable, CaseIterable, Identifiable {
    case motion
    case power
    case proximity   // of earlier versions: see above
    case audio
    case vision
    case camera
    case touch

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .motion:    return "Device motion"
        case .power:     return "Power / Cable"
        case .proximity: return "Proximity"
        // "Sound", not "Audio": onboarding, the listing and the support page all
        // said Sound already — only Settings and Test Sensors disagreed, so this is the odd one
        // out being brought into line rather than a new name. The raw value stays `audio`, as
        // `motion`'s did when it became "Device motion" — renaming a raw value would orphan
        // every saved event.
        case .audio:     return "Sound"
        case .vision:    return "Vision"
        case .camera:    return "Camera"
        case .touch:     return "Touch"
        }
    }

    /// One line under the Settings toggle: what the sensor actually watches. Exists because
    /// "Motion" beside "Vision" reads as camera motion detection — it isn't; the phone itself
    /// moving is the trigger, and the caption says so without relying on the label.
    var summary: String {
        switch self {
        case .motion:    return "The phone itself is moved, tilted or bumped."
        case .power:     return "The charging cable is pulled or plugged in."
        case .proximity: return ""   // no switch offers it (ADR 0121)
        case .audio:     return "A sudden sound nearby, or a noise that goes on, louder than the room's usual level."
        case .vision:    return "Movement seen by the camera - with Camera on, and only while the camera is warm (Battery mode on Instant, or on Auto while plugged in)."
        case .camera:    return "Capture photo or video evidence when a tripwire fires."
        case .touch:     return "The screen is tapped or swiped."
        }
    }

    var iconName: String {
        switch self {
        case .motion:    return "move.3d"
        case .power:     return "powerplug"
        case .proximity: return "hand.raised"
        case .audio:     return "waveform"
        case .vision:    return "eye"
        case .camera:    return "camera"
        case .touch:     return "hand.tap"
        }
    }

    /// How to trigger this sensor, for the Test Sensors view.
    var testHint: String {
        switch self {
        case .motion:    return "Bump or lift the phone, or tilt it."
        case .power:     return "Plug in or unplug the charging cable."
        case .proximity: return ""   // Test Sensors has no row of it (ADR 0121)
        case .audio:     return "Clap or speak close to the phone."
        case .vision:    return "Wave a hand in front of the camera. Needs the camera warm, as when armed: Instant mode, or Auto while charging; otherwise it shows \"No frames\"."
        case .camera:    return "Captures evidence on any trigger."
        case .touch:     return "Tap the pad below."
        }
    }

    /// Camera is the evidence-capture device, not itself a tripwire the user
    /// selects to "trip on". These are the sensors that can start an event.
    static var tripwires: [SensorType] {
        [.motion, .power, .audio, .vision, .touch]
    }

    /// A tripwire of earlier versions, which is never enabled or armed (ADR 0121).
    static let retiredTripwires: Set<SensorType> = [.proximity]

    /// The tripwires with a sensitivity setting, in Settings' order: Power is binary. The settings records
    /// (1.8.2's step 22) read it, Touch's among them, though Settings offers Touch none since 1.14 (`sensitivityPickers`).
    static var sensitivityTripwires: [SensorType] {
        tripwires.filter { $0 != .power }
    }

    /// The tripwires Settings offers a sensitivity picker for: not Touch, which trips at any contact whatever the setting
    /// (item 258's Codex-7). Touch stays among `sensitivityTripwires`, so its older settings records are still read.
    static var sensitivityPickers: [SensorType] {
        sensitivityTripwires.filter { $0 != .touch }
    }

    /// The tripwires gated behind Pro. Defined once here because the set is consulted from
    /// three unrelated places — the entitlement clamp (`AppSettings.effectiveSensors`), the
    /// Settings row, and the Test Sensors row — and they must never disagree: a UI that
    /// forgets a sensor is Pro shows a toggle that silently does nothing at arm time.
    static var proTripwires: Set<SensorType> { [.audio, .vision] }

    /// Whether this sensor is enabled in name only — switched on, but clamped off at use
    /// because the owner isn't entitled. The Settings and Test Sensors rows both surface
    /// this, so "the paywall never silently reduces protection" holds per-row and not only
    /// in the all-tripwires-locked case that `hasActiveTripwire(pro:)` catches.
    func isInertWithoutPro(enabled: Bool, pro: Bool) -> Bool {
        enabled && !pro && Self.proTripwires.contains(self)
    }
}

/// Per-sensor coarse sensitivity. Each monitor maps this to concrete thresholds.
enum Sensitivity: String, Codable, CaseIterable, Identifiable {
    case low
    case medium
    case high

    /// What a tripwire runs on that has none of its own saved.
    static let whenNoneIsSaved = Sensitivity.medium

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .low:    return "Low"
        case .medium: return "Medium"
        case .high:   return "High"
        }
    }
}

/// How individual sensor trips combine into an actual trigger.
/// How individual sensor trips combine into a trigger.
///
/// Only one mode ships today: any enabled tripwire fires on its own. A second mode
/// ("Motion-confirmed" — motion had to be corroborated by audio/proximity within the
/// correlation window) was removed: it was a setting almost nobody changed, and its
/// correlation logic was the source of a real deafness bug (a lone uncorroborated trip
/// could latch a one-shot monitor — the fix is the refractory sweep, which is retained as a
/// backstop, though every latch path now reaches a re-arm: see `MonitoringEngine`'s
/// `latchedSensors`). Kept as an enum rather than inlined so re-introducing it is a purely
/// additive change — see BACKLOG "Motion-confirmed trigger mode".
enum TriggerMode: String, Codable, CaseIterable, Identifiable {
    /// Any single enabled sensor tripping fires the alarm.
    case any

    var id: String { rawValue }

    /// Whether the set of tripped sensors should fire a trigger under this mode.
    /// Pure — the single source of truth for trigger correlation (unit-tested).
    func shouldFire(for sensors: Set<SensorType>) -> Bool {
        switch self {
        case .any:
            return !sensors.isEmpty
        }
    }
}

/// High-level state machine for the whole app. (Exfiltration is not a state —
/// it runs in the background after re-arming, so the app returns straight to
/// `.armed` once evidence is captured.)
enum MonitoringState: Equatable {
    case disarmed
    case guidedAccessCheck
    case arming              // grace countdown before calibration
    case calibrating         // learning resting gravity + noise floor
    case armed               // watching
    case triggered           // event detected, capturing

    var isActive: Bool {
        switch self {
        case .disarmed, .guidedAccessCheck: return false
        default: return true
        }
    }
}

/// Which part of an armed session the app is in (ADR 0089): `MonitoringState`'s cases, with `.calibrating` split where
/// the sensors start (go-live, as calibration ends), from when the "Calibrated" card shows until the screen goes covert.
/// Read from the armed session's one value (`ArmedSession.phase`; ADR 0122), never stored beside it. The three
/// questions the code asks of it are named below; a place that means the plain armed state asks for `.watching`. Whether it
/// is armed at all has three names of its own, in ArmedSession.swift (BACKLOG 290).
enum SessionPhase: Equatable, Sendable {
    case disarmed
    case guidedAccessCheck
    case countdown     // the grace countdown (`.arming`)
    case calibrating   // learning the resting state; the sensors not yet running
    case card          // the sensors started, the "Calibrated" card up: running, the screen not yet covert
    case watching      // running, covert, no trip being answered (`.armed`)
    case responding    // running, covert, a trip being answered (`.triggered`)

    /// The phase of a place that has only the state, and whether the sensors have started.
    init(state: MonitoringState, sensorsStarted: Bool) {
        switch state {
        case .disarmed:          self = .disarmed
        case .guidedAccessCheck: self = .guidedAccessCheck
        case .arming:            self = .countdown
        case .calibrating:       self = sensorsStarted ? .card : .calibrating
        case .armed:             self = .watching
        case .triggered:         self = .responding
        }
    }

    /// The sensors run: from the end of calibration, the card included, to the disarm. Asked under the name `isLive`.
    var sensorsRunning: Bool { self == .card || self == .watching || self == .responding }

    /// The screen is covert: the sensors run and the card has gone. Whether the sensors have started never makes a
    /// phase covert, so a place that has only the state may ask `SessionPhase(state: state, sensorsStarted: false).covert`.
    var covert: Bool { self == .watching || self == .responding }

    /// The sensors run and no trip is being answered.
    var runningAndIdle: Bool { self == .card || self == .watching }
}

extension TimeInterval {
    /// Human clock string: "H:MM:SS" past an hour, otherwise "M:SS".
    var clockString: String {
        let total = Int(self)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }
}

extension Date {
    /// "11:42 PM", or with its day, "Tue 11:42 PM", when that is not `now`'s: how the screens name a time a person looks back at.
    func clockWithItsDay(asOf now: Date, calendar: Calendar = .current) -> String {
        let time = formatted(.dateTime.hour().minute())
        return calendar.isDate(self, inSameDayAs: now) ? time : formatted(.dateTime.weekday(.abbreviated)) + " " + time
    }
}

/// Whether an event's evidence has reached iCloud.
enum CloudSyncState: String, Codable {
    case pending    // not yet pushed
    case synced     // full-res record confirmed in CloudKit
    case localOnly  // exhausted retries / no account — only on disk

    var displayName: String {
        switch self {
        case .pending:   return "Syncing…"
        case .synced:    return "iCloud synced"
        case .localOnly: return "Local only"
        }
    }

    /// A set-aside record's badge when it was backed up before its log was set aside (item 227's DS-2): what the file
    /// recorded, in the past tense. The screens never ask iCloud about a set-aside record, so they do not say "iCloud
    /// synced", which reads as checked now.
    static let syncedWhenSetAside = "Synced when set aside"

    /// The badge once only the record is known to be in iCloud (`Event.onlyItsRecordIsKnownSynced`): with a thumbnail when
    /// the capture made one, and nothing said of its photo or clip (ADR 0117; the owner's approved words, 2026-12-14).
    static let recordSynced = "Record synced"

    /// The badge's colour, one decision for the Event Log's row and the event's screen.
    enum BadgeTint: Equatable {
        case green, orange, red, grey
    }

    /// The words of a record's iCloud badge, in the Event Log and on its screen: `displayName`, or "Local only" while its
    /// upload is held. A record of a set-aside log never uploads and no hold applies to it (item 213): "Synced when set
    /// aside" if it was backed up before the log was set aside, "Local only" otherwise, never "Syncing…". `recordOnly`: only
    /// the record is known to be in iCloud (`Event.onlyItsRecordIsKnownSynced`): "Record synced" once it is, never "iCloud
    /// synced" (ADR 0117).
    func badge(held: Bool, setAside: Bool, recordOnly: Bool = false) -> String {
        if setAside { return self == .synced ? Self.syncedWhenSetAside : CloudSyncState.localOnly.displayName }
        if held { return CloudSyncState.localOnly.displayName }
        return self == .synced && recordOnly ? Self.recordSynced : displayName
    }

    /// The badge's colour, for the same record as `badge(held:setAside:recordOnly:)`: grey for a set-aside or held record
    /// and for "Record synced", which is not everything in iCloud; green, orange or red by the sync state otherwise.
    func tint(held: Bool, setAside: Bool, recordOnly: Bool = false) -> BadgeTint {
        if setAside || held { return .grey }
        switch self {
        case .synced:    return recordOnly ? .grey : .green
        case .pending:   return .orange
        case .localOnly: return .red
        }
    }

    /// Whether a record's iCloud badge shows: always in the event log; on a set-aside log's screens, not for a record the
    /// event log also has (item 214's fable-4). Its copy in the set-aside log keeps the state the file froze, often
    /// "waiting to upload" for a record the journal brought back, while the event log's row for the same record, which
    /// the mark "Also in your event log" points to, has the badge that is true now.
    static func showsBadge(setAside: Bool, alsoInLog: Bool) -> Bool {
        !(setAside && alsoInLog)
    }
}
