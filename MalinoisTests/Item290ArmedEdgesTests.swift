//
//  Item290ArmedEdgesTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, full-5 of the full review of 2026-12-22, confirmed by the owner on an iPhone with 1.16 the same day: a
//  finger at the very top or bottom of the armed screen left no Touch entry, and a hold there opened no PIN screen. Written
//  before the fix, red at that commit. For 1.16.1, and for 1.17 as it is.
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
}
