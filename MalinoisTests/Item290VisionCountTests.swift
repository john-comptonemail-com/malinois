//
//  Item290VisionCountTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.18, beside row 13: Vision is given every 15th picture of the camera, two a second at iOS's usual 30. Malinois sets no rate, so in a dark room or on a
//  hot iPhone iOS may give far fewer; under three a second Vision's pictures come more than five seconds apart, and it compares none of them (mythos-34 of 1.16's review,
//  never measured). Now a picture is also given once two seconds have passed since the last. Red before that, but for the guards.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290VisionCountTests: XCTestCase {

    /// The camera gives `rate` pictures a second for `seconds`, from `start` on. The times at which Vision gets one.
    private func given(_ count: inout VisionCount, _ rate: Double, for seconds: Double, from start: Double = 1_000) -> [Double] {
        (0..<Int((seconds * rate).rounded())).map { start + Double($0) / rate }.filter { count.gives(at: $0) }
    }

    /// At 30, 15 and 8 a second nothing changes: the same pictures as by the count alone, picture for picture, over an hour, and with some that the camera leaves
    /// out. A guard.
    func testAtAnOrdinaryRateItIsEveryFifteenthAsBefore() {
        for rate in [30.0, 24, 15, 8] {
            var count = VisionCount(), number = 0, others: [Int] = []
            for picture in 0..<Int(3_600 * rate) where picture % 97 != 0 {
                number += 1
                if count.gives(at: 1_000 + Double(picture) / rate) != (number % 15 == 0) { others.append(number) }
            }
            XCTAssertEqual(others.prefix(5), [], "\(rate) a second")
            XCTAssertGreaterThan(number, 28_000, "an hour - a control")
        }
    }

    /// In a dark room: at any rate from 7 a second down to one every two seconds Vision gets a picture every two seconds, or with the camera's next one, and so never more
    /// than five seconds apart, from which on it compares nothing. Red: from three a second down they came further apart.
    func testASlowCameraGivesOneEveryTwoSeconds() {
        for rate in [7.0, 5, 3, 2, 1, 0.5] {
            var count = VisionCount()
            let times = given(&count, rate, for: 600)
            let apart = zip(times.dropFirst(), times).map { $0 - $1 }
            XCTAssertGreaterThan(times.count, 190, "\(rate) a second")
            XCTAssertLessThanOrEqual(apart.max() ?? .infinity, max(2, 1 / rate) + 1 / rate + 0.001, "\(rate) a second")
            XCTAssertGreaterThanOrEqual(apart.min() ?? 0, 2 - 0.001, "nor more often, \(rate) a second")
            XCTAssertLessThan(apart.max() ?? .infinity, VisionMonitor.frameGapForResettle, "\(rate) a second: near enough for Vision to compare")
        }
    }

    /// After a picture that was given by the time the count begins again: the room is lit, and the next is the fifteenth from there. Red: no picture by the time.
    func testTheCountBeginsAgainAfterAPictureByTheTime() {
        var count = VisionCount()
        XCTAssertEqual(given(&count, 1, for: 3), [1_002], "two seconds from the first - by the time")
        let lit = given(&count, 30, for: 2, from: 1_002.1)
        XCTAssertEqual(lit.first ?? 0, 1_002.1 + 14.0 / 30, accuracy: 0.001)
        XCTAssertEqual(lit.count, 4)
    }

    /// The camera stops and starts again. Its first picture after the pause is not given for the pause's sake: Vision would judge one of a camera that has only just
    /// started. The count goes on where it stood, as before, and the two seconds begin anew. A guard, but for the slow camera.
    func testAPauseGivesNoPicture() {
        for pause in [2.5, 4, 60, 36_000] {
            var count = VisionCount()
            XCTAssertEqual(given(&count, 30, for: 1.0 / 3), [], "ten pictures")
            let after = given(&count, 30, for: 1, from: 1_000 + pause)
            XCTAssertEqual(after.first ?? 0, 1_000 + pause + 4.0 / 30, accuracy: 0.001, "the fifth after \(pause) s, the fifteenth in all")
            var slow = VisionCount()
            _ = given(&slow, 1, for: 2)
            XCTAssertEqual(given(&slow, 1, for: 3, from: 1_000 + pause + 2), [1_000 + pause + 4], "a slow camera, two seconds after \(pause) s")
        }
    }

    private final class Seen { var count = 0 }

    /// The camera's own place that asks, in real time: one that gives five pictures a second hands Vision one after two seconds, before the fifteenth. A guard.
    func testTheCameraAsksWithThePicturesOwnTime() throws {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 640, 480, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &made)
        let picture = try XCTUnwrap(made), camera = CameraController(), seen = Seen()
        camera.onVisionFrame = { _, _ in seen.count += 1 }
        var pictures = 0
        while seen.count == 0, pictures < CameraController.visionDecimation - 1 {
            camera.processVisionFrameForTesting(picture)
            pictures += 1
            Item265ArmingRig.pump(until: { seen.count > 0 }, timeout: 0.2)
        }
        XCTAssertEqual(seen.count, 1, "after \(pictures) pictures")
    }

    /// Fifteen pictures handed over at once give Vision one. A guard.
    func testTheFirstIsTheFifteenth() {
        var count = VisionCount()
        XCTAssertEqual((1...30).filter { _ in count.gives(at: 1_000) }, [15, 30])
    }
}
