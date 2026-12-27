//
//  Item290IOSNotice.swift
//  MalinoisTests
//
//  BACKLOG 290, the audit of the tests: iOS's own notices, posted as iOS posts them, and what Malinois asks of iOS for the charger.
//  Most tests told the engine of a change themselves, so none saw a Malinois that had stopped listening.
//

import AVFoundation
import UIKit
import XCTest
@testable import Malinois

/// iOS's own notices: the answer is changed first, then the notice is posted, and nothing of the engine's is called, so only its own
/// listener can take the change. Each of its listeners hears a notice from any sender. Guided Access, the charger and the heat are
/// taken a turn later, so a test waits for what follows (a synchronous test turns the run loop, an async one suspends).
@MainActor
enum IOSNotice {
    /// Guided Access is on from now, or off.
    static func guidedAccess(_ on: Bool, _ engine: MonitoringEngine) {
        engine.setGuidedAccessAnswerForTesting(on: on)
        NotificationCenter.default.post(name: UIAccessibility.guidedAccessStatusDidChangeNotification, object: nil)
    }

    /// The charger was plugged in, or pulled out.
    static func charger(_ on: Bool, _ engine: MonitoringEngine) {
        engine.chargingForTesting = on
        NotificationCenter.default.post(name: UIDevice.batteryStateDidChangeNotification, object: UIDevice.current)
    }

    /// The battery, not charging, is at `level` from now.
    static func batteryLevel(_ level: Float, _ engine: MonitoringEngine) {
        engine.batteryForTesting = { (level, .unplugged) }
        NotificationCenter.default.post(name: UIDevice.batteryLevelDidChangeNotification, object: UIDevice.current)
    }

    /// Headphones, a speaker or a car was connected. A test can't make the route before it, which iOS sends along, so none is named,
    /// and the Simulator's own output is the new one.
    static func newAudioOutput() {
        NotificationCenter.default.post(
            name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue])
    }

    /// The phone's heat, for an engine made with `thermalState: { heat.state }`.
    @MainActor
    final class Heat {
        private(set) var state = ProcessInfo.ThermalState.nominal

        func becomes(_ new: ProcessInfo.ThermalState) {
            state = new
            NotificationCenter.default.post(name: ProcessInfo.thermalStateDidChangeNotification, object: ProcessInfo.processInfo)
        }
    }
}

/// What Malinois asks of iOS for the charger's reports, on or off, in order, each request passed on to iOS. The Simulator
/// reads `isBatteryMonitoringEnabled` as off whatever is set (BACKLOG 265's group 6 found it too), so a test hears the
/// requests themselves.
@MainActor
final class ChargerReports {
    private(set) var asked: [Bool] = []
    private let method: Method
    private let iOSsOwn: IMP

    init() throws {
        let setter = #selector(setter: UIDevice.isBatteryMonitoringEnabled)
        method = try XCTUnwrap(class_getInstanceMethod(UIDevice.self, setter), "iOS's setter")
        iOSsOwn = method_getImplementation(method)
        let passOn = unsafeBitCast(iOSsOwn, to: (@convention(c) (UIDevice, Selector, Bool) -> Void).self)
        let heard: @convention(block) (UIDevice, Bool) -> Void = { [weak self] device, on in
            self?.asked.append(on)
            passOn(device, setter, on)
        }
        method_setImplementation(method, imp_implementationWithBlock(heard))
    }

    /// iOS's own setter back in its place.
    func stop() { imp_removeBlock(method_setImplementation(method, iOSsOwn)) }
}
