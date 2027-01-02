//
//  SensorMonitor.swift
//  Malinois
//
//  Common surface for every tripwire. The MonitoringEngine owns a collection of
//  these, calibrates the ones that need it, starts them when Armed, and receives
//  trips through `onTrip`.
//

import Foundation

@MainActor
protocol SensorMonitor: AnyObject {
    /// Which sensor this is.
    var type: SensorType { get }

    /// Whether the engine should run this monitor.
    var isEnabled: Bool { get set }

    /// Coarse sensitivity; each monitor maps it to concrete thresholds.
    var sensitivity: Sensitivity { get set }

    /// Called on the main actor when this sensor trips. The engine assigns this with
    /// `[weak self]`; keep that convention — capturing the engine strongly here would
    /// create an engine ⇄ monitor retain cycle.
    var onTrip: ((SensorType) -> Void)? { get set }

    /// True if this monitor needs a calibration pass before Armed.
    var requiresCalibration: Bool { get }

    /// Begin sampling for calibration (no trips fire during calibration).
    func beginCalibration()

    /// Finish calibration; compute and store the baseline from samples gathered
    /// since beginCalibration().
    func endCalibration()

    /// Start watching (trips may now fire).
    func start()

    /// Stop watching and release hardware.
    func stop()

    /// Pause for a capture that borrows hardware without ending its shared audio session.
    func pauseForCapture()

    /// Clear the one-shot trip latch ONLY, keeping the learned baseline. Used by the
    /// refractory sweep, where a trip aged out
    /// without firing — re-baselining there would let an attacker "ratchet" the device
    /// past the threshold in small sub-threshold steps.
    func rearm()

    /// Clear the latch AND adopt the current pose/level as the new baseline (Sound: keep the level it has adapted to). Called
    /// only after a real trigger, at each look of an until-clear recording and at the response's end, so a device
    /// moved and left in a new spot doesn't trip forever. Defaults to `rearm()` for monitors with no baseline to move.
    func rearmAndRebaseline()

    /// The app is back in the foreground after a suspension it could not watch through — a
    /// Guided Access lock, an answered call. A monitor whose state can change
    /// silently while suspended compares the live state with its baseline here; a state that
    /// changed while nobody could watch IS the event. The default does nothing.
    func resumeAfterSuspension()

    /// A recent trace sample for the event window (implementation-specific unit).
    /// Motion returns user-accel magnitude (g); audio returns dBFS. Others return
    /// an empty array.
    func recentTrace() -> [Double]

    /// Empties what `recentTrace()` returns. The engine calls it on every monitor at each start of Test sensors and of
    /// each arm's calibration, so no reading of an earlier test or armed session reaches a record.
    func clearReadings()

    /// A live reading for the dry-run / test view — the current value plus the
    /// trip threshold. Nil for sensors with nothing continuous to show (e.g. touch), and for Motion and Sound without a reading in the last three
    /// seconds: the row then has a dash, and not the last one for as long as the test runs.
    func liveReading() -> SensorReading?
}

extension SensorMonitor {
    func pauseForCapture() { stop() }
    var requiresCalibration: Bool { false }
    func beginCalibration() {}
    func endCalibration() {}
    /// Most monitors have no movable baseline — re-arming is the same either way.
    func rearmAndRebaseline() { rearm() }
    func resumeAfterSuspension() {}
    func recentTrace() -> [Double] { [] }
    /// A monitor with no readings has none to empty; Sound empties its own at each stop and start.
    func clearReadings() {}
    func liveReading() -> SensorReading? { nil }
}

/// A snapshot of a sensor's current state for the live "Test sensors" view.
struct SensorReading {
    /// The current value, formatted (e.g. "0.12 g", "-48 dBFS", "On battery").
    let value: String
    /// A hint about where it trips (e.g. "trips > 0.06 g").
    let detail: String
    /// 0…1 for a progress bar.
    let level: Double
    /// True when the current value is at or past the trip point.
    let hot: Bool

    /// The row of a tripwire that has given nothing for `RecentReadings.maxAge`: for Motion the arming list's words (`ArmCheck.motionReadingsLine`).
    static func stopped(_ sensor: SensorType) -> SensorReading {
        SensorReading(value: "-", detail: "\(sensor.displayName) gets no readings, so it can't trip.", level: 0, hot: false)
    }
}

/// Human-readable calibration result, surfaced after the 3-second calibration and
/// in the test view, so the user can see whether the spot is stable/quiet enough.
struct CalibrationSummary {
    let motionQuality: String?
    let motionDetail: String?
    let audioQuality: String?
    let audioDetail: String?

    var isEmpty: Bool { motionQuality == nil && audioQuality == nil }
    /// Whether everything that was to calibrate did: not Motion with too few readings, nor a microphone that gave none, or heard nothing.
    var isWhole: Bool {
        motionQuality != MonitoringEngine.motionNotCalibratedWords && audioQuality != MonitoringEngine.microphoneUnavailableWords
            && audioQuality != AudioMonitor.heardNothing
    }
}

/// A tripwire's last readings, for the graph of an event and for Test sensors. Each only while it is recent: once it is older than `maxAge` an event would show
/// what was before the tripwire stopped as if it were its own. By the age, asked as the readings are, and not by emptying them where a tripwire stops or
/// Malinois comes back to the front: it goes on reading under Control Center, and whoever opened that first would take the run-up out of the graph.
struct RecentReadings {
    /// As long as a graph itself. The microphone starts anew now and then, within two seconds: what it heard just before stays in.
    static let maxAge: Duration = .seconds(3)
    let capacity: Int
    /// By the clock that goes on while the iPhone sleeps: by the uptime clock the readings of an hour ago would still be fresh. A reading's time is when
    /// Malinois took it, which on a busy iPhone can be later than it was measured.
    private var readings: [(value: Double, at: ContinuousClock.Instant)] = []

    init(capacity: Int) { self.capacity = capacity }

    mutating func append(_ value: Double, at now: ContinuousClock.Instant) {
        readings.append((value, now))
        if readings.count > capacity { readings.removeFirst() }
    }

    /// Those an event at `now` may show.
    func recent(at now: ContinuousClock.Instant) -> [Double] { readings.filter { now - $0.at <= Self.maxAge }.map(\.value) }

    /// None since they were emptied, however long ago.
    var isEmpty: Bool { readings.isEmpty }

    mutating func removeAll() { readings.removeAll() }
}
