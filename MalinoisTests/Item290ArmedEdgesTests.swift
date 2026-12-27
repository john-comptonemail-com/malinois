//
//  Item290ArmedEdgesTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, full-5 of the full review of 2026-12-22, confirmed by the owner on an iPhone with 1.16 the same day: a
//  finger at the very top or bottom of the armed screen left no Touch entry, and a hold there opened no PIN screen. Written
//  before the fix, red at that commit. For 1.16.1, and for 1.17 as it is. With it, from the audit of the tests of the same day: a
//  touch needs no movement (its 155).
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290ArmedEdgesTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Edges")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// On a phone with a safe area at each end, the shape a finger meets on the armed screen is the whole screen: its first and
    /// last points, and those on either side of both safe areas' lines. SwiftUI tests a touch against that shape and nothing
    /// else. Red: the shape stopped at both lines, so a touch that began beyond them left no entry and opened no PIN screen.
    func testTheArmedScreensTouchLayerReachesTheScreensEdges() throws {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch] }
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let recorder = OnScreenRecorder()
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let host = UIHostingController(rootView: ArmedView()
            .environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(CameraController())
            .environment(\.onScreenRecorder, recorder))
        host.additionalSafeAreaInsets = UIEdgeInsets(top: 20, left: 0, bottom: 34, right: 0)   // on any phone, one at each end
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        XCTAssertTrue(Item265ArmingRig.pump(until: { recorder.frames[ArmedView.touchArea] != nil }, timeout: 3),
                      "the layer: \(recorder.shown)")
        Item265ArmingRig.pump(until: { false }, timeout: 0.3)
        let insets = host.view.safeAreaInsets, height = window.bounds.height
        XCTAssertGreaterThanOrEqual(insets.top, 20, "a control: a safe area at the top")
        XCTAssertGreaterThanOrEqual(insets.bottom, 34, "a control: and at the bottom")
        let area = try XCTUnwrap(recorder.frames[ArmedView.touchArea])
        let places: [(name: String, y: CGFloat)] = [
            ("the first point", 0.5), ("just above the top line", insets.top - 1), ("just under it", insets.top + 1),
            ("the middle", height / 2), ("just above the bottom line", height - insets.bottom - 1),
            ("just under it", height - insets.bottom + 1), ("the last point", height - 0.5),
        ]
        for (name, y) in places {
            XCTAssertTrue(area.contains(CGPoint(x: window.bounds.midX, y: y)), "\(name), at \(y): the layer is \(area)")
        }
    }

    /// A touch on the armed screen or on the Calibrated card counts as a finger comes down, whether it then moves or not: the drag
    /// that both screens' layer listens for has no distance to cover first. With SwiftUI's own ten points, someone who taps the
    /// black screen, or rests a finger on it, leaves no entry, no photo and no alert (BACKLOG 290, the audit's 155). Read off the
    /// layer's own gestures, as `Item246RoundUTests` reads a view's loops: a test can't make one.
    func testATouchNeedsNoMovementOnEitherScreen() {
        let press = GestureState(wrappedValue: false)
        let armed = gestures(in: Color.clear.touchTripwireLayer(press: press, hold: (5, {})))
        let card = gestures(in: Color.clear.touchTripwireLayer(press: press, hold: nil))
        XCTAssertEqual(armed.drags.map { $0.minimumDistance }, [0], "the armed screen: one drag, counted from its first point")
        XCTAssertEqual(card.drags.map { $0.minimumDistance }, [0], "the Calibrated card: the same")
        XCTAssertEqual(armed.holds.map { $0.minimumDuration }, [5], "the walk finds the hold that opens the PIN pad - a control")
        XCTAssertEqual(card.holds.count, 0, "which the card does not have - a control")
    }

    private struct Gestures {
        var drags: [DragGesture] = []
        var holds: [LongPressGesture] = []
    }

    /// Every drag and hold in `value`, a view's own value, wherever SwiftUI's modifiers keep them. Objects are not walked: none
    /// of a view's own gestures live in one.
    private func gestures(in value: Any, depth: Int = 0) -> Gestures {
        var found = Gestures()
        if let drag = value as? DragGesture {
            found.drags = [drag]
        } else if let hold = value as? LongPressGesture {
            found.holds = [hold]
        } else if depth < 40 {
            let mirror = Mirror(reflecting: value)
            guard mirror.displayStyle != .class else { return found }
            for child in mirror.children {
                let inside = gestures(in: child.value, depth: depth + 1)
                found.drags += inside.drags
                found.holds += inside.holds
            }
        }
        return found
    }
}
