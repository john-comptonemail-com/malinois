//
//  Item290AppOnScreen.swift
//  MalinoisTests
//
//  BACKLOG 290 (the audit of the tests, 2026-12-22): the app from its first screen, sent off the screen and brought back the
//  way iOS does it. iOS changes the scene's phase one step at a time, and RootView tells the engine; the tests before these
//  told the engine themselves, so none noticed whether RootView still does. A test that leaves the screen, or comes back to
//  it, uses this in place of the engine's `handleEnteredBackground` and `handleScenePhase`.
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

/// `RootView` over a test's own phone, in a window that stays up until `close()`. It needs a PIN in the Keychain, or the
/// first screen is the welcome: `Item290AppOnScreen.setPIN()` first.
@MainActor
final class Item290AppOnScreen {
    let recorder = OnScreenRecorder()
    private let steps = SceneSteps()
    private let window: UIWindow
    private let screen: UIView

    convenience init(_ phone: Item265Phone) throws {
        try self.init(phone.engine, phone.store)
    }

    init(_ engine: MonitoringEngine, _ store: EventStore) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 402, height: 874))
        let root = RootView()
            .environmentObject(engine)
            .environmentObject(engine.settings)
            .environmentObject(engine.cloud)
            .environmentObject(store)
            .environmentObject(CameraController())   // as the app hands its screens one (the armed screen's REC badge reads it)
        let host = UIHostingController(rootView: SteppedScene(steps: steps, content: root)
            .environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        screen = host.view
        window.rootViewController = host
        window.isHidden = false
    }

    /// A PIN, so that the first screen is the app and not the welcome. Skips only when the build has no Keychain entitlement.
    static func setPIN() throws {
        try KeychainTestEntitlement.require()
        XCTAssertTrue(KeychainService.setPIN("2468"), "the PIN was set")
    }

    /// Malinois goes to the background: a swipe up, the side button, another app.
    func leave(file: StaticString = #filePath, line: UInt = #line) async {
        await step(through: [.inactive, .background], file: file, line: line)
    }

    /// Malinois comes back from the background to the front.
    func comeBack(file: StaticString = #filePath, line: UInt = #line) async {
        await step(through: [.inactive, .active], file: file, line: line)
    }

    /// Control Center, Notification Center or a call's banner over Malinois, which stays on the screen beneath it.
    func cover(file: StaticString = #filePath, line: UInt = #line) async {
        await step(through: [.inactive], file: file, line: line)
    }

    /// What covered Malinois is gone.
    func uncover(file: StaticString = #filePath, line: UInt = #line) async {
        await step(through: [.active], file: file, line: line)
    }

    /// Away and back with nothing drawn between: as when the main thread is busy meanwhile.
    func awayAndBackUndrawn(only phases: [ScenePhase] = [.inactive, .background, .inactive, .active]) {
        for phase in phases {
            let old = steps.phase
            steps.phase = phase
            IOSNotices.send(phase, after: old)
        }
    }

    /// Its contents go first: iOS 18 can keep a closed window's screen for a while, and `RootView` in it would still hear iOS's notices. With its own engine it then took the
    /// re-arm that a later test's mark says is owed, since all engines of a run share the settings (iOS 18.0, 11 of 20 rounds, 2026-12-29).
    func close() {
        steps.isClosed = true
        draw()
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Has the screen drawn now, whether or not the simulator would. On iOS 18 the screen hears a change of phase only when it draws, and SwiftUI may drop
    /// one ("tried to update multiple times per frame"): a simulator that drew nothing for a moment lost a departure that way (iOS 18.0, 2026-12-25).
    func draw() {
        screen.setNeedsLayout()
        screen.layoutIfNeeded()
    }

    /// Each phase in turn, the next only once the laid-out screen has heard the one before, and drawn anew: two set at once would reach it as one.
    private func step(through phases: [ScenePhase], file: StaticString, line: UInt) async {
        for phase in phases {
            draw()
            let before = steps.heard
            let old = steps.phase
            steps.phase = phase
            IOSNotices.send(phase, after: old)
            let heard = await Item265Rig.waitUntil(timeout: 5) {
                self.draw()
                return self.steps.heard > before
            }
            XCTAssertTrue(heard, "the screen heard that the scene is \(phase)", file: file, line: line)
        }
    }
}

/// iOS's own notices to the app, as it sends them beside each change of the scene's phase.
enum IOSNotices {
    static func send(_ phase: ScenePhase, after old: ScenePhase) {
        switch phase {
        case .active: NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        case .background: NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        case .inactive where old == .active: NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        default: break   // on the way back from the background iOS sends none of the three
        }
    }
}

/// The scene's phase as a test sets it, and how many changes of it the screen has heard.
@MainActor
private final class SceneSteps: ObservableObject {
    @Published var phase: ScenePhase = .active
    @Published var isClosed = false
    private(set) var heard = 0
    func hear() { heard += 1 }
}

private struct SteppedScene<Content: View>: View {
    @ObservedObject var steps: SceneSteps
    let content: Content

    var body: some View {
        if !steps.isClosed {
            content
                .background { SceneListener(steps: steps) }
                .environment(\.scenePhase, steps.phase)
        }
    }
}

/// Hears each phase as RootView does, in the same pass.
private struct SceneListener: View {
    let steps: SceneSteps
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Color.clear.onChange(of: phase) { _, _ in steps.hear() }
    }
}
