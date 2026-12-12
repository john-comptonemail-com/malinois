//
//  MotionReadingsRecorder.swift
//  Malinois
//
//  BACKLOG 265's group 6, part 2 (e) (docs/design/arming-share-settings.md; ADR 0115): in a development build only, the
//  readings of each calibration and the readings Motion compares with its bar while armed, each with its time, saved to
//  a file in the app's container for the device step's measurements. Nothing of it is in a Release build.
//

import Foundation

#if DEBUG
/// The development build's record of Motion's readings (part 2 (e)), for the device step that measures surfaces for 1.16's
/// estimate. Each calibration starts a file, `Documents/MotionReadings/calibration-<time>.csv`: its calibration's readings
/// first, then each reading Motion reads while armed, until the next calibration. One line a reading: the kind
/// (`calibration` or `armed`), the phone's clock to the millisecond, the uptime in seconds, the reading in g to the
/// millionth, and for an armed reading the jolt bar in force when it was read (empty while a trip's latch skips the
/// compare); a reading that trips on a tilt was compared with the tilt's threshold, not that bar. Test Sensors, which runs
/// Motion while disarmed, starts no file and adds no line (the end look's astra-13). Under the test runner it writes only
/// to a test's folder. Armed readings stop at `armedLimit` a file, about half an hour's, so an armed session left
/// overnight cannot fill the phone.
@MainActor
enum MotionReadingsRecorder {
    /// One reading with its times.
    struct Reading {
        let uptime: TimeInterval
        let wall: Date
        let g: Double
    }

    /// A test's folder for the files; nil writes to the container's, and nothing under the test runner.
    static var folderForTesting: URL?

    /// Set while Test Sensors runs, whose readings are no armed session's (the end look's astra-13). A test that reads
    /// the files sets it false first: Test Sensors an earlier test left running leaves it set.
    static var testSensorsRunning = false

    /// The armed lines a file takes: half an hour at 20 a second.
    static let armedLimit = 36_000

    private static var file: URL?
    private static var pending: [String] = []
    private static var armedLines = 0
    /// Lines held before a write: about 10 seconds of readings at 20 a second.
    private static let batch = 200

    private static let underTests = TestHost.isTestRunnerLaunch(
        xcTestLoaded: NSClassFromString("XCTestCase") != nil, environment: ProcessInfo.processInfo.environment)

    private static let clock: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()

    /// Starts a file with a calibration's readings; none for Test Sensors' calibration, and none of its readings after.
    static func saveCalibration(_ readings: [Reading]) {
        flush()
        armedLines = 0
        guard !testSensorsRunning, let folder = folder() else { file = nil; return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            file = nil
            return
        }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let name = "calibration-\(stamp.string(from: Date())).csv"
        file = folder.appendingPathComponent(name)
        pending = ["kind,clock,uptime,g,bar"] + readings.map { line("calibration", $0, bar: nil) }
        flush()
    }

    /// A reading Motion read while armed, with the jolt bar in force (nil when a trip's latch skipped the compare); a
    /// reading that trips on a tilt was compared with the tilt's threshold, not that bar.
    static func noteArmed(_ reading: Reading, bar: Double?) {
        guard file != nil, armedLines < armedLimit else { return }
        armedLines += 1
        pending.append(line("armed", reading, bar: bar))
        if armedLines == armedLimit { pending.append("stopped,,,,after \(armedLimit) armed readings") }
        if pending.count >= batch { flush() }
    }

    /// Writes the lines not yet written.
    static func flush() {
        defer { pending = [] }
        guard let file, !pending.isEmpty else { return }
        let data = Data((pending.joined(separator: "\n") + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: file)
        }
    }

    private static func folder() -> URL? {
        if let folderForTesting { return folderForTesting }
        if underTests { return nil }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MotionReadings", isDirectory: true)
    }

    private static func line(_ kind: String, _ reading: Reading, bar: Double?) -> String {
        let barText = bar.map { String(format: "%.6f", $0) } ?? ""
        return "\(kind),\(clock.string(from: reading.wall)),\(String(format: "%.3f", reading.uptime)),"
            + "\(String(format: "%.6f", reading.g)),\(barText)"
    }
}
#endif
