//
//  Item265ArmingRig.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6 (Arming, Share and Settings; docs/design/arming-share-settings.md): the phone its engine tests
//  share. The real engine and store on the test's folder, the fake camera, Pro by default (the trial), Guided Access not
//  required and no countdown, so an arm reaches the armed screen in a moment.
//

import XCTest
@testable import Malinois

/// One phone of the group's engine tests.
@MainActor
struct Item265ArmingPhone {
    let engine: MonitoringEngine
    let camera: FakeCamera
    let store: EventStore
    let settings: AppSettings
    let entitlements: ProEntitlements
}

@MainActor
enum Item265ArmingRig {

    /// A phone: Pro (the trial) unless `pro` is false, no countdown, Guided Access not required, the settings as
    /// `configure` leaves them.
    static func phone(pro: Bool = true, timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                      camera: FakeCamera = FakeCamera(),
                      _ configure: (AppSettings) -> Void = { _ in }) -> Item265ArmingPhone {
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 0
        settings.requireGuidedAccess = false
        configure(settings)
        let store = EventStore()
        let entitlements = ProEntitlements(resolvedAs: pro ? .trial : .free)
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: camera, entitlements: entitlements, timing: timing))
        return Item265ArmingPhone(engine: engine, camera: camera, store: store, settings: settings,
                                  entitlements: entitlements)
    }

    /// Spins the main run loop until `condition` holds or `timeout` passes.
    @discardableResult
    static func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    /// Arms through the countdown (0 s), calibration and the Calibrated card, to the armed screen.
    static func arm(_ phone: Item265ArmingPhone, file: StaticString = #filePath, line: UInt = #line) {
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 5),
                      "the arm reaches the armed screen", file: file, line: line)
    }
}
