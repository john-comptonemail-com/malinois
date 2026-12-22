//
//  Item276ScreensWordsTests.swift
//  MalinoisTests
//
//  BACKLOG 276's feature 5, "Screens and texts", task 2: the words the owner approved on 2026-12-15 ("yes, all as you
//  recommend, words approved"; the wording page 1.16-feature5-wording.md, part B), each where it shows. mythos-1: what
//  the other device needs, in four places (in build 96's words since BACKLOG 286's mythos-2). mythos-42: what forgetting
//  the PIN costs. mythos-12: Home's line after an
//  interrupted armed session, in new words, until the owner's own ARM tap and across a relaunch. mythos-14: a quiet log
//  entry when an alert ended with the siren unsounded. mythos-16: "Checking iCloud…" while the owner's ARM tap's iCloud
//  checks are out, in place of "Nothing to fix.". mythos-18: a low battery not charging on the arming list. mythos-19:
//  Proximity on a device without the sensor, on the arming list and in Test sensors. Written before the change, red at
//  that commit against compile-only stubs; the tests named as guards pass on both sides.
//

import CloudKit
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item276ScreensWordsTests: XCTestCase {

    /// What the other devices need, as the Pro screen says it (BACKLOG 286's mythos-2; the owner, 2026-12-20: "Approve as
    /// written"); the first run's step and the trial welcome say "there too" after their own Verify.
    private static let otherDevices = "On an iPhone or iPad, install Malinois, set a PIN, verify iCloud access and allow "
        + "notifications; on the watch, open it once."
    private static let otherDevicesThereToo = "On an iPhone or iPad, install Malinois, set a PIN, verify iCloud access "
        + "there too and allow notifications; on an Apple Watch, open it once."
    private static let otherDevicesCaption = "Another iPhone or iPad gets these alerts once Malinois on it has a PIN, "
        + "verified iCloud access and notifications allowed."
    private static let interrupted = "An armed session was interrupted: Malinois stopped or the iPhone restarted while armed. "
        + "The Event Log has the record."
    private static let sirenEntry = "The siren couldn't sound during an alert: a call or another app was using the audio"
    private static let checking = "Checking iCloud…"
    private static let lowBattery = "The battery is at 20% or less and not charging. Plug in this iPhone, or it may shut "
        + "down while armed."
    private static let proximityLine = "Proximity isn't available on this device, so it can't trip."
    private static let proximityRow = "Not available on this device"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276Words")
    }

    override func tearDown() {
        MainActor.assumeIsolated { ProximityMonitor.availableForTesting = nil }
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - mythos-1: what the other device needs, in four places

    /// The Pro screen's row, the first run's iCloud step, the trial welcome's row and Settings' caption under Cross-device
    /// alerts, in the approved words: since build 96 another iPhone or iPad needs a PIN and iCloud access verified there,
    /// as only then does Malinois ask it for notifications (BACKLOG 286's mythos-2). Red: "open it once" was all they said.
    func testTheFourPlacesSayWhatTheOtherDeviceNeeds() throws {
        let paywall = try XCTUnwrap(PaywallView.benefits.first { $0.feature == .crossDevicePush })
        XCTAssertEqual(paywall.detail, "Your other iPhone, iPad and Apple Watch get a tamper alert when they can be reached. "
            + Self.otherDevices)
        XCTAssertTrue(FirstRunVerification.text.hasSuffix(" For the alerts on your other devices: on an iPhone or iPad, "
            + "install Malinois, set a PIN, verify iCloud access there too and allow notifications; on an Apple Watch, open "
            + "it once."), FirstRunVerification.text)
        XCTAssertEqual(TrialWelcomeView.proRows[1].2, "Once you verify iCloud access, your other devices get a tamper alert "
            + "through iCloud when they can be reached. " + Self.otherDevicesThereToo)
        XCTAssertTrue(SettingsView.alertsCaption.hasSuffix(" until its own switch is off. " + Self.otherDevicesCaption
            + " An Apple Watch gets these alerts after Malinois has been opened on it once."), SettingsView.alertsCaption)
    }

    /// Settings shows the caption with it, as laid out. Red: the caption without it.
    func testSettingsShowsTheCaptionWithTheOtherDevicesSentence() throws {
        let shown = try settingsShownOnScreen()
        XCTAssertTrue(shown.contains { $0.contains(Self.otherDevicesCaption) }, "\(shown)")
    }

    // MARK: - mythos-42: what forgetting the PIN costs

    /// The PIN setup screen's advice ends with the approved sentence (option A), as laid out. Red: no such sentence.
    func testThePINSetupScreenSaysWhatForgettingThePINCosts() throws {
        let shown = try shownOnScreen(PINSetupView(savePIN: { _ in false }, onDone: {})).shown
        let advice = try XCTUnwrap(shown.first { $0.hasPrefix("\(PINSetupView.defaultLength) digits.") }, "\(shown)")
        XCTAssertEqual(advice, "4 digits. Required to disarm Malinois and to view captured evidence. Use a code different "
            + "from your iPhone passcode and your Guided Access passcode. If you forget it, the only way to set a new one is "
            + "to delete and reinstall Malinois, which deletes the evidence on this iPhone.")
    }

    // MARK: - mythos-12: Home's line after an interrupted armed session

    /// A launch after an armed session was killed: the engine on the defaults a kill leaves, the Pro check not yet
    /// answered (the owed re-arm waits for it), Require Guided Access off.
    private func launchAfterAKill() -> (MonitoringEngine, ProEntitlements) {
        UserDefaults.standard.set(0.5, forKey: MonitoringEngine.armedMarkerKey)   // the armed session's marker, left behind
        UserDefaults.standard.set(Date().timeIntervalSince1970 - 600, forKey: "com.malinois.recovery.lastAt")   // no loop
        return launch()
    }

    /// The next launch after the one that recovered, as a plain launch: its owed re-arm ran meanwhile, in the app.
    private func relaunch() -> (MonitoringEngine, ProEntitlements) {
        UserDefaults.standard.removeObject(forKey: MonitoringEngine.pendingReArmKey)
        return launch()
    }

    /// An engine launched on fresh settings, the Pro check not yet answered.
    private func launch() -> (MonitoringEngine, ProEntitlements) {
        let settings = AppSettings()
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = false
        settings.enabledSensors = [.touch, .motion]
        let entitlements = ProEntitlements.unresolvedForTesting()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: EventStore(),
                                                          cloud: CloudExfiltrator(), camera: FakeCamera(),
                                                          entitlements: entitlements,
                                                          timing: EngineCharacterizationTests.fastTiming))
        return (engine, entitlements)
    }

    private func home(_ engine: MonitoringEngine, _ entitlements: ProEntitlements) -> some View {
        HomeView()
            .environmentObject(engine)
            .environmentObject(engine.settings)
            .environmentObject(engine.cloud)
            .environmentObject(engine.eventStore)
            .environmentObject(entitlements)
            .environment(\.scenePhase, .active)
    }

    /// Home says it in the approved words. Red: "Recovered an interrupted armed session - re-syncing any pending
    /// evidence.".
    func testHomeSaysAnArmedSessionWasInterruptedInTheApprovedWords() throws {
        let (engine, entitlements) = launchAfterAKill()
        XCTAssertTrue(engine.recoveredInterruptedSession, "the recovery ran")
        let shown = try shownOnScreen(home(engine, entitlements)).shown
        XCTAssertTrue(shown.contains(Self.interrupted), "\(shown)")
        XCTAssertFalse(shown.contains { $0.hasPrefix("Recovered an interrupted armed session") }, "\(shown)")
    }

    /// The automatic re-arm that follows leaves the line: the owner who comes back and disarms sees it. Red: the re-arm
    /// cleared it.
    func testTheAutomaticReArmLeavesTheLine() throws {
        let (engine, entitlements) = launchAfterAKill()
        entitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item265ArmingRig.pump(until: { engine.state == .arming }, timeout: 5), "the owed re-arm counts down")
        XCTAssertTrue(engine.armWasAutoRecovered, "the automatic re-arm")
        XCTAssertTrue(engine.recoveredInterruptedSession, "the line stays through the automatic re-arm")
        engine.disarm()
        let shown = try shownOnScreen(home(engine, entitlements)).shown
        XCTAssertTrue(shown.contains(Self.interrupted), "on Home after the disarm: \(shown)")
    }

    /// A relaunch shows it again, once the settings have loaded. Red: gone with the process.
    func testTheLineOutlivesARelaunch() {
        _ = launchAfterAKill()
        let (relaunched, entitlements) = relaunch()
        entitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item265ArmingRig.pump(until: { relaunched.recoveredInterruptedSession }, timeout: 3),
                      "shown by the next launch")
    }

    /// The owner's own ARM tap ends it, for good: a launch after it shows nothing. A guard at the red commit, where the
    /// arm cleared the line in memory and nothing was saved.
    func testTheOwnersOwnArmTapEndsIt() {
        _ = launchAfterAKill()
        let (relaunched, entitlements) = relaunch()
        entitlements.resolveForTesting(as: .trial)
        Item265ArmingRig.pump(until: { relaunched.recoveredInterruptedSession }, timeout: 3)
        relaunched.beginArming()
        XCTAssertFalse(relaunched.recoveredInterruptedSession, "gone at the owner's ARM tap")
        relaunched.cancelArming()
        let (again, againPro) = relaunch()
        againPro.resolveForTesting(as: .trial)
        Item265ArmingRig.pump(until: { false }, timeout: 0.5)
        XCTAssertFalse(again.recoveredInterruptedSession, "and at the next launch")
    }

    // MARK: - mythos-14: a log entry when the siren could not sound

    // An alert that ended with the siren unsounded, through real sequences since the round (gpt6.3-astra-f5w13):
    // Item276ScreensWordsRoundTests, which replace the test that set 1.15's flag with no alert.

    /// Its words, whole on its row, and another device reads it from iCloud. Red: an unknown kind, dropped.
    func testTheEntrysWordsAndAnotherDeviceReadsIt() throws {
        let at = Date(timeIntervalSince1970: 1_780_000_000)
        let entry = Event(startDate: at, endDate: at, triggeredSensors: [], stateChange: Event.sirenNotSoundedKind)
        XCTAssertEqual(entry.sensorSummary, Self.sirenEntry)
        XCTAssertNil(EventRow.summaryLineLimit(for: entry), "every word on its row")
        let record = CKRecord(recordType: CloudExfiltrator.stateRecordTypeV2, recordID: CKRecord.ID(recordName: "state-x"))
        record["eventID"] = UUID().uuidString as CKRecordValue
        record["kind"] = Event.sirenNotSoundedKind as CKRecordValue
        record["startDate"] = at as CKRecordValue
        record["deviceName"] = "iPhone Air" as CKRecordValue
        let copy = try XCTUnwrap(CloudExfiltrator.stateEvent(from: record), "another device drops the kind")
        XCTAssertEqual(copy.stateChange, Event.sirenNotSoundedKind)
    }

    // MARK: - mythos-16: "Checking iCloud…" while the ARM tap's checks are out

    /// A verified Pro phone with nothing else to warn about.
    private func quietPhone() async throws -> Item265Phone {
        let phone = try await Item265Rig.phone()
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.simulateConnectivityForTesting(online: true)
        phone.engine.freeStorageForTesting = { 50_000_000_000 }
        phone.engine.outputVolumeForTesting = { 1.0 }
        phone.engine.devicePasscodeMissingForTesting = false
        phone.engine.settingsWereResetForTesting = false
        phone.engine.batteryForTesting = { (1.0, .unplugged) }
        return phone
    }

    private func arming(_ phone: Item265Phone) -> some View {
        ArmingView()
            .environmentObject(phone.engine)
            .environmentObject(phone.entitlements)
            .environmentObject(phone.settings)
    }

    /// The owner's ARM tap, iCloud's test save not answered yet: the first screen says "Checking iCloud…", not "Nothing
    /// to fix."; once it answers, "Nothing to fix.". Red: "Nothing to fix." at once.
    func testWhileTheARMTapsICloudChecksAreOutTheListSaysCheckingICloud() async throws {
        let phone = try await quietPhone()
        let gate = Item265Gate()
        phone.checks.saveGate = gate
        let screen = try layOut(arming(phone))
        defer { screen.close(); gate.open() }
        phone.engine.beginArming()
        let saving = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(saving, "the check's save is out")
        let checking = await Item265Rig.waitUntil(timeout: 3) { screen.recorder.shown.contains(Self.checking) }
        XCTAssertTrue(checking, "\(screen.recorder.shown)")
        XCTAssertFalse(screen.recorder.shown.contains(ArmCheck.nothingToFix), "\(screen.recorder.shown)")
        gate.open()
        let answered = await Item265Rig.waitUntil(timeout: 3) {
            screen.recorder.shown.contains(ArmCheck.nothingToFix) && !screen.recorder.shown.contains(Self.checking)
        }
        XCTAssertTrue(answered, "once iCloud answered: \(screen.recorder.shown)")
        phone.engine.cancelArming()
    }

    /// The countdown's list says it too while the check is out, read once the first screen's heading has gone and the
    /// countdown's reminder is in (chain 1.16a's `undo_276f5b.py` 17: read before, it was the first screen's line). Red:
    /// nothing there.
    func testTheCountdownSaysCheckingICloudToo() async throws {
        let phone = try await quietPhone()
        phone.settings.gracePeriodSeconds = 60
        let gate = Item265Gate()
        phone.checks.saveGate = gate
        let screen = try layOut(arming(phone))
        defer { screen.close(); gate.open() }
        phone.engine.beginArming()
        let saving = await Item265Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(saving, "the check's save is out")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "the countdown")
        let countdown = await Item265Rig.waitUntil(timeout: 3) {
            !screen.recorder.shown.contains(ArmCheck.heading) && screen.recorder.shown.contains(DisarmTip.countdownReminder)
        }
        XCTAssertTrue(countdown, "the countdown in front: \(screen.recorder.shown)")
        let checking = await Item265Rig.waitUntil(timeout: 3) { screen.recorder.shown.contains(Self.checking) }
        XCTAssertTrue(checking, "on the countdown: \(screen.recorder.shown)")
        phone.engine.cancelArming()
    }

    /// The rule: only on Pro with backup on, in a build with iCloud, while the checks are out. Red: never.
    func testTheCheckingLinesRule() {
        var input = ArmCheck.Input()
        input.iCloudChecking = true
        XCTAssertTrue(ArmCheck.showsICloudChecking(input), "Pro, backup on, checks out")
        var off = input
        off.backupOn = false
        XCTAssertFalse(ArmCheck.showsICloudChecking(off), "backup off")
        var free = input
        free.pro = false
        XCTAssertFalse(ArmCheck.showsICloudChecking(free), "the free tier")
        var noICloud = input
        noICloud.cloudUnavailable = true
        XCTAssertFalse(ArmCheck.showsICloudChecking(noICloud), "a build with no iCloud")
        XCTAssertFalse(ArmCheck.showsICloudChecking(ArmCheck.Input()), "the checks answered")
    }

    /// The automatic re-arm, which checks nothing, never says it. A guard.
    func testTheAutomaticReArmNeverSaysCheckingICloud() {
        let (engine, entitlements) = launchAfterAKill()
        entitlements.resolveForTesting(as: .trial)
        XCTAssertTrue(Item265ArmingRig.pump(until: { engine.state == .arming }, timeout: 5), "the owed re-arm counts down")
        XCTAssertFalse(engine.armCheckInput.iCloudChecking)
        engine.disarm()
    }

    // MARK: - mythos-18: a low battery on the arming list

    /// At 20% or less and not charging: the line, in orange; charging, above 20% or unknown: none. Red: never.
    func testALowBatteryNotChargingIsOnTheList() {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion] }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let cases: [(Float, UIDevice.BatteryState, Bool)] = [(0.20, .unplugged, true), (0.05, .unplugged, true),
                                                             (0.20, .charging, false), (0.10, .full, false),
                                                             (0.21, .unplugged, false), (-1, .unknown, false)]
        for (level, state, shown) in cases {
            phone.engine.batteryForTesting = { (level, state) }
            let line = ArmCheck.lines(phone.engine.armCheckInput).first { $0.text == Self.lowBattery }
            XCTAssertEqual(line != nil, shown, "\(level) \(state)")
            if shown { XCTAssertEqual(line?.level, .orange) }
        }
    }

    /// The first arming screen shows it, as laid out, and not "Nothing to fix.". Red: "Nothing to fix.".
    func testTheFirstArmingScreenShowsTheLowBatteryLine() async throws {
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion] }
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.batteryForTesting = { (0.15, .unplugged) }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let shown = try await shownOnScreen(ArmingView().environmentObject(phone.engine)
            .environmentObject(phone.entitlements).environmentObject(phone.settings),
                                            until: { $0.contains(Self.lowBattery) }).shown
        XCTAssertFalse(shown.contains(ArmCheck.nothingToFix), "\(shown)")
    }

    // MARK: - mythos-19: Proximity on a device without the sensor

    /// Proximity on, on a device without the sensor: the line, in orange; off, or with the sensor, none. Red: never.
    func testProximityWithoutTheSensorIsOnTheList() {
        ProximityMonitor.availableForTesting = false
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion, .proximity] }
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let line = ArmCheck.lines(phone.engine.armCheckInput).first { $0.text == Self.proximityLine }
        XCTAssertEqual(line?.level, .orange, "the line")
        phone.settings.enabledSensors = [.touch, .motion]
        XCTAssertFalse(ArmCheck.lines(phone.engine.armCheckInput).contains { $0.text == Self.proximityLine }, "Proximity off")
        phone.settings.enabledSensors = [.touch, .motion, .proximity]
        ProximityMonitor.availableForTesting = true
        XCTAssertFalse(ArmCheck.lines(phone.engine.armCheckInput).contains { $0.text == Self.proximityLine }, "the sensor")
    }

    /// Test sensors' Proximity row says so, in place of its reading. Red: the reading row.
    func testTestSensorsSaysProximityIsNotAvailable() async throws {
        ProximityMonitor.availableForTesting = false
        let phone = Item265ArmingRig.phone { $0.enabledSensors = [.touch, .motion, .proximity] }
        let screen = DryRunView()
            .environmentObject(phone.engine)
            .environmentObject(phone.settings)
            .environmentObject(phone.entitlements)
            .environmentObject(CameraController())
        let shown = try await shownOnScreen(screen, until: { $0.contains(Self.proximityRow) }).shown
        XCTAssertTrue(shown.contains(Self.proximityRow), "\(shown)")
    }

    // MARK: - Laying out a screen that stays up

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

    private func layOut<V: View>(_ view: V) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                                  "the test host has no window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 402, height: 874))
        let host = UIHostingController(rootView: view.environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, host: host, window: window)
    }
}
