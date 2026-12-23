//
//  PhonePosition.swift
//  Malinois
//
//  Whether the phone lies face down, for the camera choice Auto (BACKLOG 290, full-2). iOS's own orientation
//  (`UIDevice.orientation`) stands still while Portrait Orientation Lock is on, so Auto stayed on the front camera with the
//  phone face down; the accelerometer goes on telling how the phone lies.
//

import CoreMotion
import Foundation

@MainActor
final class PhonePosition {
    /// Motion's own manager, since Apple says to create only one in an app. The accelerometer is a stream apart from the one
    /// Motion reads: this runs whether or not the Motion tripwire does, and neither stops the other.
    private var manager: CMMotionManager {
        #if DEBUG
        if let managerForTesting { return managerForTesting }
        #endif
        return MotionMonitor.manager
    }
    /// A queue of its own: stopping the updates cancels everything on the queue they are given.
    private let queue = OperationQueue()
    /// The latest readings along the axis through the screen, in g, and when each came: about 1 lying face down, -1 on its back.
    /// By Apple's page on `UIAcceleration` that axis runs "from back (negative values) to front (positive values)", and a phone
    /// "laying still with its back on a horizontal surface" reads -1 on it. CoreMotion's pages give no sign; a phone has to show it.
    private var readings: [(z: Double, at: TimeInterval)] = []
    private(set) var isRunning = false
    /// Which start the readings are of: one still on its way from before the last start does not count.
    private var run = 0
    /// What the last second's readings said together as the last one came: the one answer, for a lens and for a turn alike. Between two
    /// readings the oldest can run out, and their average then say what it says at neither.
    private var lay: Bool?
    /// When the phone last turned from face down or to it, or the readings began or began again; nil once that was told.
    private var turnedAt: TimeInterval?
    /// Called once the phone has lain one way for `settledAfter` since then (full-8), whichever way it lay before: a photo may have
    /// put the camera on another lens meanwhile, so the listener compares.
    var onSettled: (() -> Void)?

    /// How long a reading counts, in seconds: an older one says how the phone lay, not how it lies.
    nonisolated static let currentFor: TimeInterval = 1
    /// Face down from here up, in g: within about 37 degrees of flat.
    nonisolated static let faceDownAbove = 0.8
    /// How long the phone must lie one way before that counts as settled, in seconds, so that a phone being handled settles
    /// seldom.
    nonisolated static let settledAfter: TimeInterval = 3

    init() { queue.maxConcurrentOperationCount = 1 }

    /// Reads from now on, ten times a second, until `stop()`.
    func start() {
        guard !isRunning else { return }
        isRunning = true
        run += 1
        guard manager.isAccelerometerAvailable else { return }
        manager.accelerometerUpdateInterval = 0.1
        // @Sendable: CoreMotion calls this on `queue`, never the main actor (item 97, as in MotionMonitor).
        manager.startAccelerometerUpdates(to: queue) { @Sendable [weak self, run] data, _ in
            guard let z = data?.acceleration.z else { return }
            Task { @MainActor in
                guard let self, self.run == run else { return }
                self.take(z)
            }
        }
    }

    /// Malinois is back on screen: the readings, where they are wanted, are asked for afresh, since Apple's pages do not say that
    /// they go on after a sleep, and none from before counts.
    func restart() {
        guard isRunning else { return }
        stop()
        start()
    }

    func stop() {
        isRunning = false
        manager.stopAccelerometerUpdates()
        readings.removeAll()
        lay = nil
        turnedAt = nil
    }

    /// One reading, as it comes.
    func take(_ z: Double) {
        guard isRunning else { return }   // one still on its way at the stop
        let before = isFaceDown   // nil after a gap
        readings = currentReadings + [(z, steadyNow())]
        lay = readings.reduce(0) { $0 + $1.z } / Double(readings.count) > Self.faceDownAbove
        if lay != before {
            turnedAt = steadyNow()
        } else if let turnedAt, steadyNow() - turnedAt >= Self.settledAfter {
            self.turnedAt = nil
            onSettled?()
        }
    }

    /// Whether the phone lies face down now, by the readings of the second up to the last one together, so that a knock does not count
    /// as a turn; nil with no reading in the last second.
    var isFaceDown: Bool? { currentReadings.isEmpty ? nil : lay }

    private var currentReadings: [(z: Double, at: TimeInterval)] {
        let now = steadyNow()
        return readings.filter { now - $0.at < Self.currentFor }
    }

    /// The clock the readings are timed on, in seconds: `ContinuousClock`, as Vision's, which runs on while the phone sleeps, so that a
    /// reading from before a sleep is an old one after it.
    private func steadyNow() -> TimeInterval {
        #if DEBUG
        if let uptimeForTesting { return uptimeForTesting() }
        #endif
        return (ContinuousClock.now - Self.steadyOrigin) / .seconds(1)
    }

    private static let steadyOrigin = ContinuousClock.now

    #if DEBUG
    /// The steady clock a test drives.
    var uptimeForTesting: (() -> TimeInterval)?
    /// The motion manager a test gives, since the Simulator's own has no accelerometer.
    var managerForTesting: CMMotionManager?
    #endif
}
