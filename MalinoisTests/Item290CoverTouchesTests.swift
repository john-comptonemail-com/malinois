//
//  Item290CoverTouchesTests.swift
//  MalinoisTests
//
//  BACKLOG 290: the view Malinois lays over its own window while it is not in front lets touches through while armed, so a
//  touch there is one on the black screen under it. While disarmed, before the screen is covert, and with the PIN pad up it
//  takes them, as before. Written before the change, red at that commit. And that the view is there at all, from the launch on:
//  no test had looked (the audit's 389).
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290CoverTouchesTests: XCTestCase {
    private typealias Rig = Item265ArmingRig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290CoverTouches")
        MainActor.assumeIsolated { PrivacyCover.shared.start() }   // the test runner's app has no app delegate to start it
    }

    override func tearDown() {
        MainActor.assumeIsolated { PrivacyCover.shared.stopForTesting() }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A window of the test's own with one view, a plain one or a screen's, and what a touch in its middle reaches: which view iOS
    /// would give it to. That iOS sends one to an app that is not in front takes a phone.
    @MainActor
    private final class Screen {
        let window: UIWindow
        let under: UIView
        private let before: UIWindow?

        init(showing screen: UIViewController? = nil) throws {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "a scene")
            before = scene.windows.first { $0.isKeyWindow }
            window = UIWindow(windowScene: scene)
            let controller = screen ?? UIViewController()
            if screen == nil { controller.view = UIView() }
            under = controller.view
            window.rootViewController = controller
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }

        /// iOS takes Malinois out of front, as its notice says.
        func leaveTheFront() { NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil) }

        /// And puts it back in front.
        func returnToTheFront() { NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil) }

        /// Whether Malinois's own view lies over the window.
        var isCovered: Bool { window.subviews.last.map { !under.isDescendant(of: $0) } ?? false }
        /// Whether a touch in the middle reaches the view under it.
        var touchesReachIt: Bool {
            window.hitTest(CGPoint(x: window.bounds.midX, y: window.bounds.midY), with: nil)?.isDescendant(of: under) ?? false
        }

        func close() {
            window.isHidden = true
            before?.makeKey()
        }
    }

    private func phone(countdown: Int = 0, card: TimeInterval? = nil) -> Item265ArmingPhone {
        var timing = EngineCharacterizationTests.fastTiming
        if let card { timing.calibrationReview = card }
        return Rig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion]
            $0.gracePeriodSeconds = countdown
        }
    }

    /// From the launch on, a view of Malinois's own lies over its whole window while it is not in front, over an open sheet too, and
    /// goes as it returns. Otherwise the app switcher, and the picture iOS keeps of Malinois, show anyone who holds the phone what the
    /// PIN guards: the Event Log's photos, Settings or Test sensors (BACKLOG 290, the audit's 389).
    func testFromTheLaunchOnTheWholeWindowIsCoveredWhileMalinoisIsNotInFront() throws {
        PrivacyCover.shared.stopForTesting()   // here only the launch starts it
        let screen = try Screen()
        defer { screen.close() }
        screen.leaveTheFront()
        XCTAssertFalse(screen.isCovered, "nothing has started it yet - a control")
        _ = AppDelegate().application(UIApplication.shared, didFinishLaunchingWithOptions: nil)
        let sheet = UIViewController()   // Settings and Test sensors are sheets
        sheet.view.backgroundColor = .white
        screen.window.rootViewController?.present(sheet, animated: false)
        XCTAssertTrue(Rig.pump(until: { sheet.view.window === screen.window }, timeout: 3), "an open sheet - a control")
        screen.leaveTheFront()
        let top = try XCTUnwrap(screen.window.subviews.last)
        XCTAssertFalse(sheet.view.isDescendant(of: top) || screen.under.isDescendant(of: top), "a view of Malinois's own is on top")
        XCTAssertEqual(top.frame, screen.window.bounds, "over the whole window")
        XCTAssertTrue(!top.isHidden && top.alpha == 1 && top.backgroundColor?.cgColor.alpha == 1, "and nothing shows through it")
        screen.returnToTheFront()
        XCTAssertNil(top.window, "gone as Malinois returns")
    }

    /// Armed, a touch goes through Malinois's own view; once disarmed under it, no more. Red: the view takes it.
    func testWhileArmedATouchGoesThrough() throws {
        let screen = try Screen()
        defer { screen.close() }
        let phone = phone()
        Rig.arm(phone)
        XCTAssertTrue(screen.touchesReachIt, "in front - a control")
        screen.leaveTheFront()
        XCTAssertTrue(screen.isCovered, "covered - a control")
        XCTAssertTrue(screen.touchesReachIt)
        phone.engine.disarm()
        XCTAssertTrue(screen.isCovered, "still covered - a control")
        XCTAssertFalse(screen.touchesReachIt, "disarmed")
    }

    /// The armed screen itself in the plain view's place: a touch goes to it, black as it is (a guard).
    func testWhileArmedATouchGoesToTheArmedScreen() throws {
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        let screen = try Screen(showing: UIHostingController(rootView: ArmedView().environmentObject(phone.engine)
            .environmentObject(phone.settings).environmentObject(CameraController()).environmentObject(phone.entitlements)))
        defer { screen.close() }
        XCTAssertTrue(Rig.pump(until: { screen.touchesReachIt }, timeout: 3), "in front - a control")
        screen.leaveTheFront()
        XCTAssertTrue(screen.isCovered, "covered - a control")
        XCTAssertTrue(screen.touchesReachIt)
    }

    /// Under the Calibrated card, where the screen is not black yet, the view takes them (a guard).
    func testUnderTheCalibratedCardNoTouchGoesThrough() throws {
        let screen = try Screen()
        defer { screen.close() }
        let phone = phone(card: 2)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        defer { phone.engine.disarm() }
        XCTAssertTrue(Rig.pump(until: { phone.engine.sessionPhase.sensorsRunning }, timeout: 5), "the card - a control")
        XCTAssertFalse(phone.engine.sessionPhase.covert, "not black yet - a control")
        screen.leaveTheFront()
        XCTAssertFalse(screen.touchesReachIt, "the card")
        XCTAssertTrue(Rig.pump(until: { phone.engine.state == .armed }, timeout: 5), "armed - a control")
        XCTAssertTrue(screen.touchesReachIt, "the card gone")
    }

    /// A view that came during the countdown and is still there once armed lets them through as well. Red: it takes them.
    func testOneThatCameDuringTheCountdownLetsThemThroughOnceArmed() throws {
        let screen = try Screen()
        defer { screen.close() }
        let phone = phone()
        defer { phone.engine.disarm() }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        screen.leaveTheFront()
        XCTAssertTrue(screen.isCovered, "covered - a control")
        XCTAssertFalse(screen.touchesReachIt, "not yet armed")
        XCTAssertTrue(Rig.pump(until: { phone.engine.state == .armed }, timeout: 5), "armed - a control")
        XCTAssertTrue(screen.touchesReachIt)
    }

    /// The PIN pad up, the view takes them; the pad gone, it lets them through again. Red: never.
    func testWithThePINPadUpNoTouchGoesThrough() throws {
        let screen = try Screen()
        defer { screen.close() }
        let phone = phone()
        Rig.arm(phone)
        defer { phone.engine.disarm() }
        phone.engine.beginDisarmEntry()
        XCTAssertTrue(phone.engine.disarmEntryActive, "the pad - a control")
        screen.leaveTheFront()
        XCTAssertFalse(screen.touchesReachIt, "the pad up")
        phone.engine.endDisarmEntry()
        XCTAssertTrue(screen.touchesReachIt, "the pad gone")
        phone.engine.beginDisarmEntry()
        XCTAssertFalse(screen.touchesReachIt, "up again under it")
    }

    /// Disarmed, and on the arming screens, the view takes them (a guard: green before the change).
    func testWhileDisarmedOrArmingNoTouchGoesThrough() throws {
        let screen = try Screen()
        defer { screen.close() }
        let phone = phone(countdown: 60)
        screen.leaveTheFront()
        XCTAssertTrue(screen.isCovered, "covered - a control")
        XCTAssertFalse(screen.touchesReachIt, "disarmed")
        phone.engine.beginArming()
        XCTAssertFalse(screen.touchesReachIt, "the first arming screen")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "the countdown - a control")
        XCTAssertFalse(screen.touchesReachIt, "the countdown")
        phone.engine.cancelArming()
    }
}
