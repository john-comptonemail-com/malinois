//
//  Item290OnTheScreenTests.swift
//  MalinoisTests
//
//  BACKLOG 290, row 73 of 1.18's list: what three weaker tests said of a screen without looking at it (code1-18 and code1-21 of the first
//  look at 1.17's code). One read the armed screen's source for its REC sign, one asked for Home's line on two set-aside logs by its words
//  alone, and one asked only the rule for a failure that nobody scrolled to. Here each is on the screen itself. No line of the app changed.
//

import AVFoundation
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290OnTheScreenTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290OnTheScreen")
    }

    override func tearDown() {
        if let camera { _ = camera.waitersForTesting() }   // what still waits on its queue is done before iOS's own methods are back
        camera = nil
        MainActor.assumeIsolated { IOSMethods.putBack() }
        TestIsolation.tearDown()
        super.tearDown()
    }

    nonisolated(unsafe) private var camera: CameraController?   // set and read on the main thread

    // MARK: - The REC sign on the armed screen

    /// Armed, the black screen says REC for as long as a camera runs, and no longer: in each of the three modes, with a warning up, and with
    /// every setting that could seem to stand against it turned off (Apple's guideline 2.5.14). From the camera's own start and stop, as iOS
    /// tells of them, to the sign as it is drawn, inside the screen.
    func testTheArmedScreenSaysRECForAsLongAsACameraRuns() async throws {
        let cameras = try CamerasStandIn()
        let camera = CameraController()
        self.camera = camera
        _ = try await camera.warmUp(forClips: false, camera: .front)
        camera.shutDown()
        _ = camera.waitersForTesting()
        let session = try XCTUnwrap(cameras.session(.one), "a control")
        func iOSSays(cameraRuns runs: Bool) {
            cameras.run(.one, runs)
            NotificationCenter.default.post(name: runs ? AVCaptureSession.didStartRunningNotification : AVCaptureSession.didStopRunningNotification,
                                            object: session.it)
        }
        for mode in ResponseMode.allCases {
            let phone = Item290ArmedRig.phone(timing: Self.aWarningThatStays) {
                $0.responseMode = mode
                $0.enabledSensors = [.touch, .motion]
                $0.captureMode = .photo
            }
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            let armed = await Item265Rig.waitUntil(timeout: 5) { phone.engine.sessionPhase == .watching }
            XCTAssertTrue(armed, "\(mode): armed - a control")
            let screen = try Screen(ArmedView().environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(camera))
            defer { screen.close() }
            for warned in [false, true] {
                if warned {
                    phone.engine.handleTrip(.motion)
                    let up = await Item265Rig.waitUntil(timeout: 5) { phone.engine.alertActive }
                    XCTAssertEqual(up, mode != .stealth, "\(mode): a warning, but in Stealth - a control")
                }
                XCTAssertFalse(screen.shown.contains("REC"), "\(mode), warned \(warned): no camera runs: \(screen.shown)")
                iOSSays(cameraRuns: true)
                let said = await Item265Rig.waitUntil(timeout: 5) { screen.shown.contains("REC") }
                XCTAssertTrue(said, "\(mode), warned \(warned): a camera runs: \(screen.shown)")
                let placed = await Item265Rig.waitUntil(timeout: 5) { screen.frame("REC").map(Screen.bounds.contains) ?? false }
                XCTAssertTrue(placed, "\(mode), warned \(warned): on the screen: \(String(describing: screen.frame("REC")))")
                iOSSays(cameraRuns: false)
                let gone = await Item265Rig.waitUntil(timeout: 5) { !screen.shown.contains("REC") }
                XCTAssertTrue(gone, "\(mode), warned \(warned): the camera has stopped: \(screen.shown)")
            }
            phone.engine.disarm()
        }
    }

    /// The engine's test timing, with a warning that stays up while the camera starts and stops under it.
    private static var aWarningThatStays: EngineTiming {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 60
        return timing
    }

    // MARK: - Home's line on the logs set aside

    /// With two event logs set aside, Home says two, and that they are at the top of the Event Log; with one of them deleted, one.
    func testHomeSaysHowManyLogsWereSetAside() async throws {
        let phone = try await Item265Rig.phone()
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let logs = ["events.corrupt-1762520000.json", "events.corrupt-1762500000.json"].map(root.appendingPathComponent)
        for log in logs { try Data("[".utf8).write(to: log) }
        let home = try Screen(HomeView().environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.cloud)
            .environmentObject(phone.store).environmentObject(CameraController()))
        defer { home.close() }
        let two = "Malinois set aside 2 event logs it couldn't read. They're at the top of the Event Log."
        let one = "Malinois set aside an event log it couldn't read. It's at the top of the Event Log."
        phone.store.refreshSetAsideLogs()
        let saysTwo = await Item265Rig.waitUntil(timeout: 5) { home.shown.contains(two) }
        XCTAssertTrue(saysTwo && !home.shown.contains(one), "\(home.shown)")
        let deleted = await phone.store.deleteSetAsideLog(SetAsideLog(url: logs[0]))
        XCTAssertNotEqual(deleted, .notDeleted, "a control")
        let saysOne = await Item265Rig.waitUntil(timeout: 5) { home.shown.contains(one) }
        XCTAssertTrue(saysOne && !home.shown.contains(two), "\(home.shown)")
    }

    // MARK: - A failure further down than the screen

    /// A clean-up that fails while the iCloud page is open, but further down than the screen shows, is said at the top of the page the next
    /// time; in a window as tall as the whole page it was read in its place, and is not said again.
    func testAFailureFurtherDownThanTheScreenIsSaidAtTheTopNextTime() async throws {
        for (height, isSeen) in [(CGFloat(12_000), true), (874, false)] {
            let phone = try await Item265Rig.phone { $0.cloudRetention = .manual }
            CloudEnrollment.sharedForTesting = phone.enrollment   // Settings reads the shared one
            await phone.cloud.refreshAccountState()
            await Item265Rig.launchReadIsOver(phone)
            phone.cloud.retentionAccessForTesting = CloudExfiltrator.RetentionAccess(
                serverDate: { _ in nil }, mediaEvents: { _, _ in ([], false) }, beatRecords: { _, _ in [:] },
                delete: { _ in .deletedAll([]) })
            let settings = try SettingsVisits(phone)
            defer { settings.end() }
            let open = try await settings.open(.iCloud, height: height)
            let below = "Free up iCloud space…"
            let isOnScreen = await Item265Rig.waitUntil(timeout: isSeen ? 5 : 0.5) { open.actions[below] != nil }
            XCTAssertEqual(isOnScreen, isSeen, "\(height) points: the clean-up's row is on the screen, or isn't - a control")
            phone.engine.startCleanUp(monthsOld: 6)
            let failed = await Item265Rig.waitUntil(timeout: 5) { phone.engine.settingsChanges.failed(.cleanUp) }
            XCTAssertTrue(failed, "\(height) points: iCloud answers nothing - a control")
            try await Task.sleep(for: .milliseconds(300))
            let line = try XCTUnwrap(phone.engine.settingsChanges.lineBesideItsControl(.cleanUp), "a control")
            XCTAssertEqual(open.shown.contains(line), isSeen, "\(height) points: \(open.shown)")
            await settings.close()

            let next = try await settings.open(.iCloud, height: 874)
            let said = await Item265Rig.waitUntil(timeout: isSeen ? 0.5 : 5) { next.shown.contains(SettingsView.fixReport("Last change failed")) }
            XCTAssertEqual(said, !isSeen, "\(height) points: at the top the next time: \(next.shown)")
            XCTAssertEqual(next.shown.contains(line), !isSeen, "\(height) points: with what failed: \(next.shown)")
            await settings.close()
        }
    }

    // MARK: - The screen

    /// `view` in a window the size of a phone's screen that stays up until `close()`.
    @MainActor
    private final class Screen {
        static let bounds = CGRect(x: 0, y: 0, width: 402, height: 874)

        private let recorder = OnScreenRecorder()
        private let window: UIWindow

        var shown: [String] { recorder.shown }
        func frame(_ text: String) -> CGRect? { recorder.frames[text] }

        init(_ view: some View) throws {
            window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
            window.frame = Self.bounds
            let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
            host.safeAreaRegions = []
            window.rootViewController = host
            window.isHidden = false
        }

        func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }
}
