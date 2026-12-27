//
//  Item290SmallFixesTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, 1.17's smaller fixes with no new words (docs/design/1.17/small-fixes-notes.md): the camera's warning,
//  the badge on another device's copies, the note after a share without the signed ZIP, a log entry cut to one line,
//  Recalibrate in Test Sensors, the download's two lines, and the Calibrated card at the largest standard text. Each
//  written before its fix, red at that commit, through the engine or the screen laid out for real.
//

import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290SmallFixesTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Small")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - 1. A vague camera warning never replaces a precise one (1.16's mythos-18, f3e4)

    private static let refusedCamera =
        "Camera access is denied - no photo or video evidence can be captured. Allow Camera in iOS Settings → Privacy."
    private static let failedWarmUp = "Camera unavailable - evidence capture may fail. Check camera permission."
    private static let failedCapture = "A camera capture failed - an event may be missing its photo or clip."
    /// What iOS says of an error, which no line on screen repeats.
    private static let systemError = NSError(domain: "AVFoundationErrorDomain", code: -11_800,
                                             userInfo: [NSLocalizedDescriptionKey: "The operation could not be completed"])

    /// A phone whose camera takes photos, in Stealth, with `readiness` and its charger as `charging` says.
    private func cameraPhone(_ readiness: CameraReadiness, charging: Bool, camera: FakeCamera = FakeCamera(),
                             _ configure: (AppSettings) -> Void = { _ in }) -> Item265ArmingPhone {
        let phone = Item265ArmingRig.phone(camera: camera) {
            $0.enabledSensors = [.touch, .camera]
            $0.captureMode = .photo
            $0.cameraReadiness = readiness
            $0.responseMode = .stealth
            configure($0)
        }
        phone.engine.chargingForTesting = charging
        return phone
    }

    /// The charger plugged in, which warms the camera in Auto, and that warm-up's answer.
    private func plugIn(_ phone: Item265ArmingPhone, file: StaticString = #filePath, line: UInt = #line) {
        let asked = phone.camera.engineWarmUpCalls
        phone.engine.chargingForTesting = true
        phone.engine.handleBatteryStateChange(charging: true)
        XCTAssertTrue(pump(until: { phone.camera.engineWarmUpCalls > asked }, timeout: 3), "a control: a warm-up was asked",
                      file: file, line: line)
        pump(until: { false }, timeout: 0.3)
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    /// mythos-18: the camera refused and kept warm: the line that says so stays when the warm-up fails. Red: "Camera
    /// unavailable - evidence capture may fail. Check camera permission. (...)" replaced it.
    func testARefusedCameraKeepsItsOwnWarningWhenItsWarmUpFails() {
        let camera = FakeCamera()
        camera.videoPermission = .denied
        camera.warmUpError = CameraController.CameraError.unauthorized
        let phone = cameraPhone(.instant, charging: false, camera: camera)
        Item265ArmingRig.arm(phone)
        XCTAssertTrue(pump(until: { camera.engineWarmUpCalls > 0 }, timeout: 3), "a control: a warm-up was asked")
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(phone.engine.cameraNotice, Self.refusedCamera)
    }

    /// Test Sensors with Vision on and the camera refused: Home then says that the camera is refused. Red: the vague line,
    /// with the system's text in brackets.
    func testTestSensorsWithTheCameraRefusedLeavesThePreciseWarning() {
        let camera = FakeCamera()
        camera.videoPermission = .denied
        camera.warmUpError = CameraController.CameraError.unauthorized
        let phone = cameraPhone(.instant, charging: false, camera: camera) { $0.enabledSensors.insert(.vision) }
        phone.engine.startDryRun()
        XCTAssertTrue(pump(until: { phone.engine.cameraNotice != nil }, timeout: 3), "a line comes")
        phone.engine.stopDryRun()
        XCTAssertEqual(phone.engine.cameraNotice, Self.refusedCamera)
    }

    /// A warm-up that fails with nothing else to say: today's words, and nothing of the system's error. Red: "(The
    /// operation could not be completed)" at its end.
    func testAFailedWarmUpShowsNoSystemErrorText() {
        let camera = FakeCamera()
        camera.warmUpError = Self.systemError
        let phone = cameraPhone(.instant, charging: false, camera: camera)
        Item265ArmingRig.arm(phone)
        XCTAssertTrue(pump(until: { phone.engine.cameraNotice != nil }, timeout: 3), "a line comes")
        XCTAssertEqual(phone.engine.cameraNotice, Self.failedWarmUp)
    }

    /// f3e4: a trip's photo failed and the event may be missing it; the charger is then plugged in and the warm-up fails:
    /// the line that something is missing stays, and the camera's failure is said after it, once however often it fails: a
    /// camera that is down leaves Vision blind, and only this line says so. Red: "evidence capture may fail" replaced it;
    /// then, with the first of the fixes, the failure was not said.
    func testAFailedCapturesLineStaysWhenALaterWarmUpFails() {
        let camera = FakeCamera()
        camera.stillError = CameraController.CameraError.captureFailed
        let phone = cameraPhone(.auto, charging: false, camera: camera)
        Item265ArmingRig.arm(phone)
        phone.engine.handleTrip(.touch)
        XCTAssertTrue(pump(until: { phone.engine.cameraNotice == Self.failedCapture }, timeout: 5),
                      "a control: the photo's line: \(String(describing: phone.engine.cameraNotice))")
        XCTAssertTrue(pump(until: { !phone.engine.tripResponder.isHandlingTrigger && !phone.engine.capturePipeline.isBusy },
                           timeout: 5), "the response ended")
        camera.warmUpError = Self.systemError
        plugIn(phone)
        XCTAssertEqual(phone.engine.cameraNotice, Self.failedCapture + " " + Self.failedWarmUp)
        phone.engine.chargingForTesting = false
        phone.engine.handleBatteryStateChange(charging: false)
        pump(until: { false }, timeout: 0.3)
        plugIn(phone)
        XCTAssertEqual(phone.engine.cameraNotice, Self.failedCapture + " " + Self.failedWarmUp, "said once")
    }

    /// The rule for every line the camera has, after a warm-up that fails: a line that says nothing can be captured now
    /// stays alone; one about a photo or clip already lost stays, with the failure after it; one that says the camera still
    /// takes something gives way. So the failure always shows. Red: the lost ones stood alone, as if the camera worked.
    func testAFailedWarmUpAlwaysShowsWhateverLineWasThere() {
        func after(_ shown: String?) -> String {
            MonitoringEngine.cameraLine(afterAFailedWarmUp: Self.failedWarmUp, over: shown)
        }
        let interruptions: [CaptureInterruptionReason] = [.background, .anotherApp, .sharedScreen, .audioClient,
                                                          .systemPressure, .unknown]
        let nothingNow = [Self.refusedCamera, Self.failedWarmUp, MonitoringEngine.stuckCameraLine,
                          "Camera unavailable - an evidence capture failed. Check camera permission in iOS Settings.",
                          "Camera unavailable - response timed out; recovery is pending. The event was logged."]
            + interruptions.map { MonitoringTripResponder.interruptionNotice($0) }
        for line in nothingNow { XCTAssertEqual(after(line), line) }
        for line in [Self.failedCapture, "A camera capture failed - see the event for missing camera coverage.",
                     "A capture could not be saved - see the event for details."] {
            XCTAssertEqual(after(line), line + " " + Self.failedWarmUp)
            XCTAssertEqual(after(after(line)), line + " " + Self.failedWarmUp, "said once")
        }
        for line in [nil, MonitoringEngine.bothUnsupportedNotice, MonitoringEngine.bothFallbackNotice,
                     EvidenceCapturePipeline.rearUnavailableNotice, EvidenceCapturePipeline.clipStorageFullNotice] {
            XCTAssertEqual(after(line), Self.failedWarmUp, "\(line ?? "no line")")
        }
        XCTAssertEqual(MonitoringEngine.cameraLine(afterAFailedWarmUp: Self.refusedCamera, over: Self.failedWarmUp),
                       Self.refusedCamera, "the refusal says more than the vague line")
    }

    /// One camera whose start iOS leaves stopped at the ARM tap: iOS says so by a notice, not an error, and the engine takes
    /// that notice only once the countdown runs, so the first arming screen has to be told by the start's own answer. Red:
    /// no line there, and "Nothing to fix." with a camera that did not start.
    func testACameraLeftStoppedAtTheArmShowsOnTheFirstArmingScreen() {
        let camera = FakeCamera()
        camera.notRunningAfterStart = [.front]
        let phone = cameraPhone(.instant, charging: false, camera: camera) { $0.cameraPosition = .front }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertTrue(pump(until: { !camera.engineWarmUpAsks.isEmpty }, timeout: 3), "a control: a warm-up was asked")
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "a control: the first arming screen")
        XCTAssertEqual(phone.engine.cameraNotice, Self.failedWarmUp)
        XCTAssertTrue(ArmCheck.lines(phone.engine.armCheckInput).map(\.text).contains(Self.failedWarmUp), "in its list")
    }

    /// iOS already has the camera at the ARM tap, or takes it on the first arming screen: the line says so there, in the words
    /// it has while armed, and goes when iOS gives the camera back (full-65; BACKLOG 290, the second round). Red: no line, and
    /// "Nothing to fix.", with no photo to be taken and Vision blind.
    func testACameraIOSHoldsAtTheArmShowsOnTheFirstArmingScreen() {
        func line(_ reason: CaptureInterruptionReason) -> String { MonitoringTripResponder.interruptionNotice(reason) }
        let camera = FakeCamera()
        camera.interruptedAfterStart = [.front]
        let phone = cameraPhone(.instant, charging: false, camera: camera) { $0.cameraPosition = .front }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertTrue(pump(until: { !camera.engineWarmUpAsks.isEmpty }, timeout: 3), "a control: a warm-up was asked")
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "a control: the first arming screen")
        XCTAssertEqual(phone.engine.cameraNotice, line(.unknown), "held before the tap: iOS gave no reason")
        XCTAssertFalse(ArmCheck.showsNothingToFix(ArmCheck.lines(phone.engine.armCheckInput)), "in its list, a warning")
        camera.onSessionEvent?(.interrupted(.anotherApp))
        XCTAssertEqual(phone.engine.cameraNotice, line(.anotherApp), "taken on this screen, with its reason")
        camera.onSessionEvent?(.interruptionEnded)
        XCTAssertNil(phone.engine.cameraNotice, "iOS gave it back")
        camera.onSessionEvent?(.interrupted(.background))
        XCTAssertNil(phone.engine.cameraNotice, "a control: Malinois left for iOS Settings, as the first step asks, and comes back")
    }

    /// The camera runs from the ARM tap on, and can fail on the first arming screen too: the line says so there, in the words it has from
    /// the countdown on (number 12; found by the armed session). No entry, as for an interruption: "while armed" is not true yet. A
    /// failure once the countdown has begun, right after, still has its own. Red: no line, and "Nothing to fix."
    func testACameraThatFailsOnTheFirstArmingScreenShowsThere() {
        let failed = MonitoringTripResponder.cameraSessionFailedNotice
        let camera = FakeCamera()
        let phone = cameraPhone(.instant, charging: false, camera: camera) { $0.cameraPosition = .front }
        func entries() -> Int { phone.store.events.filter { $0.stateChange == "cameraError" }.count }
        camera.onSessionEvent?(.runtimeError("a test's error"))
        XCTAssertNil(phone.engine.cameraNotice, "a control: disarmed, nothing is said")
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertTrue(pump(until: { !camera.engineWarmUpAsks.isEmpty }, timeout: 3), "a control: a warm-up was asked")
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "a control: the first arming screen")
        LateReport.$cameraReportedIn.withValue(UUID().uuidString) { camera.onSessionEvent?(.runtimeError("a test's error")) }
        XCTAssertNil(phone.engine.cameraNotice, "a control: the camera runs; an earlier armed session's failure, heard late, is not this one's")
        camera.onSessionEvent?(.runtimeError("a test's error"))
        XCTAssertEqual(phone.engine.cameraNotice, failed)
        XCTAssertFalse(ArmCheck.showsNothingToFix(ArmCheck.lines(phone.engine.armCheckInput)), "in its list, a warning")
        XCTAssertEqual(entries(), 0, "nothing is armed yet")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.cameraNotice, failed, "it stays through the countdown")
        camera.onSessionEvent?(.runtimeError("a test's error"))
        XCTAssertEqual(entries(), 1, "a failure from the countdown on has its entry, the first one's wait not begun on the arming screen")
    }

    /// The reason iOS gave before the ARM tap is the line's, while that interruption lasts; one that has ended says nothing of
    /// this start. Not in Test Sensors, which has a row of its own. Red: no line.
    func testAHeldCamerasLineHasTheReasonThatStillStands() {
        for ended in [false, true] {
            let camera = FakeCamera()
            camera.interruptedAfterStart = [.front]
            let phone = cameraPhone(.instant, charging: false, camera: camera) { $0.cameraPosition = .front }
            camera.onSessionEvent?(.interrupted(.systemPressure))
            XCTAssertNil(phone.engine.cameraNotice, "a control: disarmed, nothing is said")
            if ended { camera.onSessionEvent?(.interruptionEnded) }
            phone.engine.beginArming()
            XCTAssertTrue(pump(until: { phone.engine.cameraNotice != nil }, timeout: 3), "the line, ended \(ended)")
            XCTAssertEqual(phone.engine.cameraNotice,
                           MonitoringTripResponder.interruptionNotice(ended ? .unknown : .systemPressure), "ended \(ended)")
            phone.engine.cancelArming()
        }
    }

    /// A camera session killed under the engine: the line says so, that Malinois starts it again, and nothing of the system's error.
    /// Red: that error in brackets; then "it restarts at the next capture", while the engine starts it at once or within the minute
    /// (1.17's review by Mythos, finding 14; the developer's words, 2026-12-23).
    func testAFailedCameraSessionsLineShowsNoSystemErrorText() {
        let camera = FakeCamera()
        let phone = cameraPhone(.auto, charging: false, camera: camera)
        Item265ArmingRig.arm(phone)
        camera.onSessionEvent?(.runtimeError("The operation could not be completed"))
        XCTAssertEqual(phone.engine.cameraNotice, "The camera session failed. Malinois will start it again.")
    }

    /// The camera interrupted by another app, with a warm-up that fails meanwhile: the line that says why stays, and goes
    /// when the interruption ends. Red: the vague line replaced it, and nothing then took that one away.
    func testAnInterruptionsLineStaysThroughAFailedWarmUpAndGoesWithIt() {
        let camera = FakeCamera()
        let phone = cameraPhone(.auto, charging: false, camera: camera)
        Item265ArmingRig.arm(phone)
        camera.onSessionEvent?(.interrupted(.anotherApp))
        let interrupted = MonitoringTripResponder.interruptionNotice(.anotherApp)
        XCTAssertEqual(phone.engine.cameraNotice, interrupted, "a control")
        camera.warmUpError = Self.systemError
        plugIn(phone)
        XCTAssertEqual(phone.engine.cameraNotice, interrupted)
        camera.warmUpError = nil
        camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(pump(until: { phone.engine.cameraNotice == nil }, timeout: 3),
                      "gone with the interruption: \(String(describing: phone.engine.cameraNotice))")
    }

    /// A guard: a line that says the camera still takes something gives way to a warm-up that fails, since it is no longer
    /// true: Both on a phone that cannot run both, a session that failed and is started again, and a full clip store.
    func testALineThatSaysTheCameraStillWorksGivesWay() {
        let both = FakeCamera()
        both.warmUpError = Self.systemError
        let one = cameraPhone(.instant, charging: false, camera: both) { $0.cameraPosition = .both }
        Item265ArmingRig.arm(one)
        XCTAssertTrue(pump(until: { one.engine.cameraNotice?.hasPrefix(Self.failedWarmUp) == true }, timeout: 3),
                      "Both on one camera: \(String(describing: one.engine.cameraNotice))")

        let failed = FakeCamera()
        let two = cameraPhone(.auto, charging: false, camera: failed)
        Item265ArmingRig.arm(two)
        failed.onSessionEvent?(.runtimeError("a test's error"))
        XCTAssertEqual(two.engine.cameraNotice, MonitoringTripResponder.cameraSessionFailedNotice, "a control")
        failed.warmUpError = Self.systemError
        plugIn(two)
        XCTAssertEqual(two.engine.cameraNotice?.hasPrefix(Self.failedWarmUp), true,
                       "a failed session: \(String(describing: two.engine.cameraNotice))")

        let full = FakeCamera()
        full.clipStorageFull = true
        let three = cameraPhone(.auto, charging: false, camera: full) { $0.captureMode = .clip3 }
        Item265ArmingRig.arm(three)
        three.engine.handleTrip(.touch)
        XCTAssertTrue(pump(until: { three.engine.cameraNotice == EvidenceCapturePipeline.clipStorageFullNotice }, timeout: 5),
                      "a control: \(String(describing: three.engine.cameraNotice))")
        XCTAssertTrue(pump(until: { !three.engine.tripResponder.isHandlingTrigger && !three.engine.capturePipeline.isBusy },
                           timeout: 5), "the response ended")
        full.warmUpError = Self.systemError
        plugIn(three)
        XCTAssertEqual(three.engine.cameraNotice?.hasPrefix(Self.failedWarmUp), true,
                       "a full clip store: \(String(describing: three.engine.cameraNotice))")
    }

    // MARK: - 2. "Record synced" where only the record is known to be in iCloud (1.16's astra-2, mythos-4, mythos-19)

    private struct ScreenRig {
        let store: EventStore
        let engine: MonitoringEngine
        let entitlements: ProEntitlements
    }

    private func screenRig(budget: Int64? = nil) -> ScreenRig {
        let store = EventStore()
        if let budget { store.mediaBudgetForTesting = budget }
        let entitlements = ProEntitlements(resolvedAs: .trial)
        let engine = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store,
                                                          cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                          entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        return ScreenRig(store: store, engine: engine, entitlements: entitlements)
    }

    private func detail(_ event: Event, _ rig: ScreenRig) -> some View {
        NavigationStack { EventDetailView(event: event) }
            .environmentObject(rig.store).environmentObject(rig.engine).environmentObject(rig.entitlements)
    }

    /// What the Event Log's row and the event's screen show of `event`.
    private func bothScreens(_ event: Event, _ rig: ScreenRig) throws -> [(name: String, shown: [String])] {
        [("the row", try shownOnScreen(EventRow(event: event).environmentObject(rig.entitlements)).shown),
         ("the screen", try shownOnScreen(detail(event, rig)).shown)]
    }

    private func event(minutesAgo: Double, state: CloudSyncState = .synced, _ change: (inout Event) -> Void) -> Event {
        let at = Date().addingTimeInterval(-minutesAgo * 60)
        var event = Event(startDate: at, endDate: at, triggeredSensors: [.touch], primaryCamera: "front",
                          cloudSyncState: state)
        change(&event)
        return event
    }

    /// Another device's copies: with a capture, and of a disarm, which has none: this phone knows only that the record
    /// reached iCloud. Both screens read "Record synced" in grey. Red: "iCloud synced" in green.
    func testAnotherDevicesCopyReadsRecordSyncedInGrey() throws {
        let rig = screenRig()
        let tamper = event(minutesAgo: 1) {
            $0.sourceDevice = "iPhone Air"
            $0.cloudRevision = 2
        }
        let at = Date().addingTimeInterval(-120)
        var disarm = Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: "disarmed")
        disarm.cloudSyncState = .synced
        disarm.sourceDevice = "iPhone Air"
        rig.store.merge([tamper, disarm])
        for (what, copy) in [("a tamper", tamper), ("a disarm", disarm)] {
            for (name, shown) in try bothScreens(copy, rig) {
                XCTAssertTrue(shown.contains("Record synced"), "\(what), \(name): \(shown)")
                XCTAssertTrue(shown.contains("Badge tint: grey"), "\(what), \(name): \(shown)")
                XCTAssertFalse(shown.contains("iCloud synced"), "\(what), \(name): \(shown)")
            }
        }
    }

    /// mythos-19: this phone's record whose photo or clip the size limit removed before it uploaded, known lost or not yet
    /// checked with iCloud: the record alone is known to be there. Red: "iCloud synced" in green, beside the line that says
    /// that no copy is available.
    func testARecordWhoseCaptureTheSizeLimitRemovedReadsRecordSyncedInGrey() throws {
        let rig = screenRig()
        let lost = event(minutesAgo: 1) { $0.mediaDiscarded = true }
        let unchecked = event(minutesAgo: 2) { $0.mediaDiscardUnchecked = true }
        rig.store.add(lost)
        rig.store.add(unchecked)
        for (what, record) in [("lost", lost), ("not checked", unchecked)] {
            for (name, shown) in try bothScreens(record, rig) {
                XCTAssertTrue(shown.contains("Record synced"), "\(what), \(name): \(shown)")
                XCTAssertTrue(shown.contains("Badge tint: grey"), "\(what), \(name): \(shown)")
                XCTAssertFalse(shown.contains("iCloud synced"), "\(what), \(name): \(shown)")
            }
        }
    }

    /// A guard: this phone's own record, everything uploaded, stays green, and one still waiting stays orange.
    func testThisPhonesOwnRecordsReadAsBefore() throws {
        let rig = screenRig()
        let synced = event(minutesAgo: 1) { _ in }
        let waiting = event(minutesAgo: 2, state: .pending) { $0.mediaDiscarded = true }
        for (name, shown) in try bothScreens(synced, rig) {
            XCTAssertTrue(shown.contains("iCloud synced"), "\(name): \(shown)")
            XCTAssertTrue(shown.contains("Badge tint: green"), "\(name): \(shown)")
        }
        XCTAssertEqual(waiting.cloudSyncState.badge(held: false, setAside: false, recordOnly: true), "Syncing…")
        XCTAssertEqual(waiting.cloudSyncState.tint(held: false, setAside: false, recordOnly: true), .orange)
    }

    // MARK: - 3. "Sent without the signed evidence ZIP" where the reader is (1.16's mythos-31)

    /// The share sheet iOS shows, under what SwiftUI presents.
    private static func shareSheet(in controller: UIViewController?) -> UIActivityViewController? {
        guard let controller else { return nil }
        if let sheet = controller as? UIActivityViewController { return sheet }
        for child in controller.children { if let sheet = shareSheet(in: child) { return sheet } }
        return shareSheet(in: controller.presentedViewController)
    }

    /// An event's screen scrolled to its end on the small phone, a share by AirDrop that goes without the ZIP (the signer has
    /// not compared the log in this launch): the note is in view, and the reader is still where they were. Red: the note is
    /// above the top, at the start of what scrolls.
    func testTheNoteAfterAShareWithoutTheZIPIsInViewWhereTheReaderIs() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Item290-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = EvidenceSignatureFile(url: folder.appendingPathComponent(EvidenceSignatureFile.name))
        let keys = FakeKeyService(chain: try TestAttestationChain())
        let signer = EvidenceSigner(file: file, keys: keys, mediaDirectory: folder, app: "1.17 (97)", retryAfter: 0)
        await signer.certifyIfNeeded(records: [])
        let at = Date().addingTimeInterval(-60)
        let record = Event(startDate: at, endDate: at.addingTimeInterval(5), triggeredSensors: [.motion],
                           motionTrace: [0.5, 1.5, 0.2], audioTrace: [-50, -20, -48])
        await signer.logWritten(generation: 1, events: [record])
        let relaunched = EvidenceSigner(file: file, keys: keys, mediaDirectory: folder, app: "1.17 (97)", retryAfter: 0)
        let readiness = await relaunched.exportReadiness(record.id)
        XCTAssertEqual(readiness, .notNow, "a control: signed, and not to be offered now")
        let exporter = EvidenceExporter(signer: relaunched, mediaDirectory: folder,
                                        temporaryDirectory: folder.appendingPathComponent("tmp"))
        let rig = screenRig()
        rig.store.add(record)
        let screen = try layOut(detail(record, rig).environment(\.evidenceExporter, exporter)
            .environment(\.dynamicTypeSize, .accessibility3), size: Self.small)
        defer { screen.close() }
        let ready = await settles { screen.recorder.actions["Share evidence"] != nil }
        XCTAssertTrue(ready, "Share on the screen")
        let scroll = try XCTUnwrap(Self.scrollViews(in: screen.window).first { $0.contentSize.height > $0.bounds.height + 100 },
                                   "a control: the screen scrolls")
        let end = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
        scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
        screen.recorder.actions["Share evidence"]?()
        let open = await settles { Self.shareSheet(in: screen.host.presentedViewController) != nil }
        XCTAssertTrue(open, "the share sheet")
        let sheet = try XCTUnwrap(Self.shareSheet(in: screen.host.presentedViewController))
        sheet.completionWithItemsHandler?(.airDrop, true, nil, nil)   // as iOS ends a share that went
        screen.host.dismiss(animated: false)
        let said = await settles { screen.recorder.shown.contains(ShareNote.notMade) }
        XCTAssertTrue(said, "the note: \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(500))
        screen.host.view.layoutIfNeeded()
        let note = try XCTUnwrap(screen.recorder.frames[ShareNote.notMade], "the note's place")
        XCTAssertGreaterThanOrEqual(note.minY, 0, "its top in view: \(note)")
        XCTAssertLessThanOrEqual(note.maxY, Self.small.height, "its end in view: \(note)")
        XCTAssertGreaterThan(scroll.contentOffset.y, 100, "the reader is still down the screen")
    }

    // MARK: - 4. The entry that events were removed before they were backed up, whole (1.16's mythos-92)

    /// "Events not fully backed up to iCloud were removed to make room (log full)", drawn on a narrow screen: every word.
    /// Red: one line, its end cut off.
    func testTheRemovedToMakeRoomEntryShowsItsWholeSentence() throws {
        func entry(_ kind: String) -> Event {
            let at = Date(timeIntervalSince1970: 1_780_000_000)
            return Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: kind)
        }
        XCTAssertNil(EventRow.summaryLineLimit(for: entry("unsyncedRemoved")))
        XCTAssertEqual(EventRow.summaryLineLimit(for: entry("disarmed")), 1, "a control: another entry as before")
        let rig = screenRig()
        let size = CGSize(width: 320, height: 400)
        func height(_ kind: String) throws -> CGFloat {
            let frames = try shownOnScreen(EventRow(event: entry(kind)).environmentObject(rig.entitlements), in: size).frames
            return try XCTUnwrap(frames[EventRow.summaryFrame], "\(kind): no summary").height
        }
        let oneLine = try height("disarmed")
        XCTAssertGreaterThan(try height("unsyncedRemoved"), oneLine * 1.5, "drawn whole (one line is \(oneLine) points)")
    }

    // MARK: - 5. Recalibrate in Test Sensors (f3f5, 1.16's astra-10)

    /// f3f5: Recalibrate empties the rows at once, and the new test reads from nothing earlier. Red: the last reading stays
    /// through the countdown and the calibration.
    func testRecalibrateEmptiesTheOldReadings() throws {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion] }
        let motion = try XCTUnwrap(phone.engine.monitorForTesting(.motion) as? MotionMonitor)
        phone.engine.startDryRun()
        defer { phone.engine.stopDryRun() }
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.motion] != nil }, timeout: 8), "the test is watching")
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.004, at: Date())   // under its bar: no trip
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.motion]?.value == "0.004 g" }, timeout: 2), "a reading")
        phone.engine.recalibrateDryRun()
        XCTAssertNotNil(phone.engine.dryRunCountdown, "a control: it calibrates again")
        XCTAssertTrue(phone.engine.dryRunReadings.isEmpty, "no old reading: \(phone.engine.dryRunReadings)")
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.motion] != nil }, timeout: 8), "it watches again")
        XCTAssertEqual(phone.engine.dryRunReadings[.motion]?.value, "0.000 g", "and reads from nothing earlier")
    }

    /// astra-10: with the Power tripwire off, Recalibrate leaves iOS reporting the charger, which the camera's Auto mode
    /// follows for Vision's row: the last thing asked of iOS is to go on. Red: Power's stop had asked it to end the reports
    /// for the rest of the visit.
    func testRecalibrateStillFollowsTheCharger() throws {
        let reports = try ChargerReports()
        defer { reports.stop() }
        let phone = Item265ArmingRig.phone {
            $0.enabledSensors = [.touch, .camera, .vision]
            $0.cameraReadiness = .auto
        }
        phone.engine.startDryRun()
        defer { phone.engine.stopDryRun() }
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.vision] != nil }, timeout: 8), "the test is watching")
        XCTAssertEqual(reports.asked.last, true, "a control: followed since the test's start: \(reports.asked)")
        phone.engine.recalibrateDryRun()
        XCTAssertEqual(reports.asked.last, true, "still followed: \(reports.asked)")
        XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.vision] != nil }, timeout: 8), "it watches again")
        XCTAssertEqual(reports.asked.last, true, "and after the calibration: \(reports.asked)")
    }

    // MARK: - 6. "No room" and "downloaded" never together (1.16's astra-11)

    private static let download = "Download full evidence from iCloud"
    private static let incomplete = "A capture downloaded, but not everything could be checked - try again for the rest."

    /// A photo's bytes, `bytes` long: a JPEG's first bytes and its last two.
    private static func photo(bytes: Int) -> Data {
        Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 0x5A, count: max(0, bytes - 6)) + Data([0xFF, 0xD9])
    }

    /// What iCloud hands over for one camera of the download's event: a photo of eight bytes, or a file that cannot be read
    /// once it is here.
    private enum Handed { case photo, unreadable }

    /// Presses the download of another phone's Both event and gives what the screen then shows. iCloud hands over
    /// `cameras`, and answers for every camera when `complete`.
    private func shownAfterADownload(budget: Int64 = 1_000, _ cameras: [(name: String, file: Handed)] = [("front", .photo)],
                                     complete: Bool = false, until said: String) async throws -> [String] {
        let rig = screenRig(budget: budget)
        let stored = await rig.store.store(.still(Self.photo(bytes: 12)), ext: "jpg")
        let name = try XCTUnwrap(stored?.filename, "a photo of this phone's")
        rig.store.add(event(minutesAgo: 60) { $0.mediaFilename = name })
        let copy = event(minutesAgo: 10) {
            $0.secondaryCamera = "rear"
            $0.sourceDevice = "iPhone Air"
            $0.cloudRevision = 2
        }
        rig.store.merge([copy])
        let media = try cameras.map { camera in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Item290-\(UUID().uuidString).jpg")
            if camera.file == .photo { try Self.photo(bytes: 8).write(to: url) }
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            return CloudExfiltrator.FetchedMedia(slot: camera.name, camera: camera.name, fileURL: url)
        }
        rig.engine.fullMediaFetchForTesting = { _, _ in
            CloudExfiltrator.FullMediaFetch(media: media, complete: complete)
        }
        let screen = try layOut(detail(copy, rig), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        let offered = await settles { screen.recorder.actions[Self.download] != nil }
        XCTAssertTrue(offered, "the download offered: \(screen.recorder.shown)")
        screen.recorder.actions[Self.download]?()
        let answered = await settles { screen.recorder.shown.contains(said) }
        XCTAssertTrue(answered, "\"\(said)\": \(screen.recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        return screen.recorder.shown
    }

    /// The front's photo has no room and the rear's could not be checked: the screen says there is no room, and not that a
    /// capture downloaded. Red: both.
    func testNoRoomIsNotSaidBesideACaptureDownloaded() async throws {
        let shown = try await shownAfterADownload(budget: 16, until: EventDetailView.downloadNoRoomNote)
        XCTAssertFalse(shown.contains(Self.incomplete), "nothing downloaded: \(shown)")
    }

    /// A guard: the front's photo saved and the rear's not checked still says so.
    func testACaptureDownloadedWithTheRestUncheckedStillSaysSo() async throws {
        let shown = try await shownAfterADownload(until: Self.incomplete)
        XCTAssertFalse(shown.contains(EventDetailView.downloadNoRoomNote), "\(shown)")
    }

    // MARK: - 7. The Calibrated card at the largest standard text (Xcode Cloud's build 40)

    /// The card on the small phone, REC on, Guided Access off, with three lines, the camera's its own for a refused camera
    /// and the refused microphone's, which the Sound tripwire needs (with the camera refused there is no clip to need it):
    /// at the largest standard text it leaves out its seal, one size below it keeps it, and every line is whole in view at
    /// both, where a press is a Touch trip and nothing can be scrolled. Red: the seal at both.
    func testTheCardLeavesOutItsSealAtTheLargestStandardText() async throws {
        let armedOnce = OnboardingState.hasArmedOnce
        OnboardingState.hasArmedOnce = true
        defer { OnboardingState.hasArmedOnce = armedOnce }
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 0.5
        timing.calibrationReview = 60
        let camera = FakeCamera()
        camera.videoPermission = .denied
        camera.warmUpError = CameraController.CameraError.unauthorized
        camera.microphonePermission = .denied
        let phone = Item265ArmingRig.phone(timing: timing, camera: camera) {
            $0.gracePeriodSeconds = 1
            $0.cloudBackup = false
            $0.cameraReadiness = .instant
            $0.captureMode = .clip3
            $0.clipAudio = true
            $0.enabledSensors.insert(.audio)
        }
        let sound = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        sound.recorderStartForTesting = { (allowed: false, started: false) }   // refused, as the camera's stand-in has it
        camera.setRecordingActive(true)
        phone.engine.simulateGuidedAccessForTesting(on: false)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        defer { phone.engine.disarm() }
        let screens = try [DynamicTypeSize.xxLarge, .xxxLarge].map { size in
            (size, try layOut(ArmingView().environmentObject(phone.engine).environmentObject(phone.entitlements)
                .environmentObject(phone.settings).environment(\.dynamicTypeSize, size), size: Self.small))
        }
        defer { screens.forEach { $0.1.close() } }
        let card = await settles(within: 10) { phone.engine.showingCalibrationReview }
        XCTAssertTrue(card, "the card")
        let notices = [MonitoringEngine.backupOffNotice, phone.engine.cameraNotice, phone.engine.audioNotice].compactMap { $0 }
        XCTAssertEqual(notices.count, 3, "three lines: \(notices)")
        try await Task.sleep(for: .milliseconds(500))
        for (size, screen) in screens {
            screen.host.view.layoutIfNeeded()
            // The microphone is refused here, so since A7 a triangle stands in the seal's place (BACKLOG 290's second round).
            XCTAssertEqual(screen.recorder.shown.contains(ArmingView.cardTriangle), size == .xxLarge, "the triangle at \(size)")
            let view = Self.scrollViews(in: screen.window).first.map { $0.convert($0.bounds, to: screen.window) }
                ?? CGRect(origin: .zero, size: Self.small)
            for notice in notices {
                let frame = try XCTUnwrap(screen.recorder.frames[notice], "\(notice) at \(size)")
                XCTAssertGreaterThanOrEqual(frame.minY, view.minY - 0.5, "\(notice) at \(size): its top in view")
                XCTAssertLessThanOrEqual(frame.maxY, view.maxY + 0.5, "\(notice) at \(size): whole in view: \(frame) in \(view)")
            }
        }
    }

    // MARK: - S3. A download that arrived but couldn't be kept (item 241's A3)

    private static let nothingCameBack = "Nothing came back - the full capture may not be in iCloud, or iCloud isn't reachable."
    private static let notKept = "A capture came back from iCloud but couldn't be saved on this iPhone - try again later."

    /// S3 (the owner, 2026-12-21: "approve all ten"): the photo came back and could not be saved: the screen says so. Red:
    /// "Nothing came back", which is untrue.
    func testACaptureThatCameBackAndCouldNotBeSavedIsSaid() async throws {
        let shown = try await shownAfterADownload([("front", .unreadable)], complete: true, until: Self.notKept)
        XCTAssertFalse(shown.contains(Self.nothingCameBack), "\(shown)")
        XCTAssertFalse(shown.contains(Self.incomplete), "\(shown)")
    }

    /// One camera's photo saved and the other's not: the screen says what happened to the other, and not that it could not
    /// be checked. Red: "A capture downloaded, but not everything could be checked".
    func testOneCaptureSavedAndTheOtherNotSaysWhichIsTrue() async throws {
        let shown = try await shownAfterADownload([("front", .photo), ("rear", .unreadable)], complete: true,
                                                  until: Self.notKept)
        XCTAssertFalse(shown.contains(Self.incomplete), "\(shown)")
        XCTAssertFalse(shown.contains(Self.nothingCameBack), "\(shown)")
    }

    /// A guard: a download that brought nothing still says so.
    func testADownloadThatBroughtNothingStillSaysSo() async throws {
        let shown = try await shownAfterADownload([], complete: true, until: Self.nothingCameBack)
        XCTAssertFalse(shown.contains(Self.notKept), "\(shown)")
    }

    // MARK: - S4. An event without its photo because Malinois couldn't use the camera (1.16's mythos-35)

    /// S4 (the owner, 2026-12-21: "approve all ten"), after each of the sentences it ends: true whether the camera was
    /// refused, restricted or never asked for. The value saved, uploaded and signed stays as it is. Red: "camera access is
    /// denied in iOS Settings".
    func testAnEventTheCameraWasNotAllowedForSaysSoInEveryCase() {
        XCTAssertEqual(CaptureFailureReason.unauthorized.rawValue, "unauthorized", "what is saved")
        let none = event(minutesAgo: 1) { $0.captureFailure = "unauthorized" }
        XCTAssertEqual(none.captureFailureMessages, ["No photo or clip - Malinois wasn't allowed to use the camera."])
        let front = event(minutesAgo: 1) { $0.captureFailuresByCamera = ["front": "unauthorized"] }
        XCTAssertEqual(front.captureFailureMessages,
                       ["Front camera, original capture: Malinois wasn't allowed to use the camera."])
    }

    // MARK: - S5. A microphone that is allowed and did not start (1.16's mythos-37)

    /// S5 (the owner, 2026-12-21: "approve all ten"): beside "Microphone unavailable" on the Calibrated card and in Test
    /// Sensors, and on Test Sensors' Sound row, a microphone that is allowed and did not start is not blamed on the
    /// permission; one that is not allowed still is. Red: "check mic permission" for both.
    func testAnAllowedMicrophoneThatDidNotStartIsNotBlamedOnThePermission() throws {
        for (allowed, card, row) in [(true, "allowed, but didn't start", "allowed, but didn't start"),
                                     (false, "check mic permission", "check microphone permission")] {
            let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .audio] }
            let sound = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
            sound.recorderStartForTesting = { (allowed: allowed, started: false) }
            phone.engine.startDryRun()
            defer { phone.engine.stopDryRun() }
            XCTAssertTrue(pump(until: { phone.engine.dryRunReadings[.audio] != nil }, timeout: 8), "the test is watching")
            XCTAssertEqual(phone.engine.lastCalibration?.audioQuality, "Microphone unavailable", "allowed: \(allowed)")
            XCTAssertEqual(phone.engine.lastCalibration?.audioDetail, card, "allowed: \(allowed)")
            XCTAssertEqual(phone.engine.dryRunReadings[.audio]?.value, "Mic unavailable", "allowed: \(allowed)")
            XCTAssertEqual(phone.engine.dryRunReadings[.audio]?.detail, row, "allowed: \(allowed)")
        }
    }

    // MARK: - S8. The countdown's note on clips in Siren mode (1.16's mythos-52)

    /// S8 (the owner, 2026-12-21: "approve all ten"): in Siren mode with a clip chosen, the countdown says what Settings says,
    /// from the one constant. Red: its own sentence, whose reason holds only with sound in clips, and which leaves Stealth
    /// out.
    func testTheCountdownsSirenNoteIsSettingsOwn() async throws {
        let phone = Item265ArmingRig.phone {
            $0.gracePeriodSeconds = 60
            $0.enabledSensors = [.touch, .camera]
            $0.responseMode = .siren
            $0.captureMode = .clip3
        }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        defer { phone.engine.cancelArming() }
        let screen = try layOut(ArmingView().environmentObject(phone.engine).environmentObject(phone.entitlements)
            .environmentObject(phone.settings), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        let says = await settles { screen.recorder.shown.contains { $0.contains(SettingsView.sirenClipNote) } }
        XCTAssertTrue(says, "Settings' note: \(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains { $0.contains("recording a clip needs the microphone") },
                       "\(screen.recorder.shown)")
    }

    // MARK: - Helpers

    private static let small = CGSize(width: 375, height: 647)

    /// A screen laid out in a window that stays up until `close()`, with what it reports.
    private struct Screen {
        let recorder: OnScreenRecorder
        let host: UIViewController
        let window: UIWindow

        @MainActor func close() {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func layOut<V: View>(_ view: V, size: CGSize) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        return Screen(recorder: recorder, host: host, window: window)
    }

    /// Waits, releasing the main actor for SwiftUI, until `condition` holds or `seconds` pass.
    private func settles(within seconds: Int = 5, _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(seconds))
        while !condition(), clock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    /// The scroll views under `view`.
    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        var found: [UIScrollView] = []
        var pending: [UIView] = [view]
        while let next = pending.popLast() {
            pending.append(contentsOf: next.subviews)
            if let scroll = next as? UIScrollView, !scroll.isHidden, scroll.bounds.height > 0 { found.append(scroll) }
        }
        return found
    }
}
