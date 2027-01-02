//
//  VisionCount.swift
//  Malinois
//
//  Which of the camera's pictures Vision is given. A value of its own, so that it can be tested without a camera.
//
//  Every fifteenth, two a second at iOS's usual 30: Vision's thresholds and its rolling picture of the room were tried at that rhythm. Malinois sets no rate, so in a dark
//  room or on a hot iPhone the camera may give far fewer. So one is also given once two seconds have passed since the last: at 7.5 a second or more nothing changes, and
//  below it Vision's pictures stay near enough for it to compare them (`VisionMonitor.frameGapForResettle`).
//

import Foundation

struct VisionCount: Equatable, Sendable {
    /// How long Vision waits at most for a picture, of a camera that gives some.
    static let atMost: TimeInterval = 2

    private var count = 0
    /// Since when the two seconds run, and when the camera gave its last picture.
    private var since: TimeInterval = 0
    private var last: TimeInterval?

    /// Asked with each picture of the camera, at its time on the uptime clock, which no setting moves. The two seconds run only while the camera gives pictures: after a
    /// pause as long as that they begin anew, or Vision would judge the first one of a camera that has only just started. The count goes on where it stood.
    mutating func gives(at now: TimeInterval) -> Bool {
        if last.map({ now - $0 > Self.atMost }) ?? true { since = now }
        last = now
        count += 1
        guard count >= CameraController.visionDecimation || now - since >= Self.atMost else { return false }
        (count, since) = (0, now)
        return true
    }
}
