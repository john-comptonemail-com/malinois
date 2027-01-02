//
//  Item290ScreensSettingsTests.swift
//  MalinoisTests
//
//  What Settings says since 1.18: how many tripwires are on, of the four that have a switch; Device motion on that can't trip, on the first page
//  and under its switch; in Stealth the light for a photo or clip, in a note of its own; and the signing key's row at the largest text. Written
//  before the change, red at that commit.
//

import AVFoundation
import SwiftUI
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290ScreensSettingsTests: XCTestCase {

    private typealias Silence = MotionMonitor.Silence
    private static let cannotTrip = "Device motion can't trip"

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290ScreensSettings")
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            MotionMonitor.sensorForTesting = nil
            MotionMonitor.notAllowedForTesting = false
        }
        TestIsolation.tearDown()   // disarms the engines, with a stand-in still in place
        MainActor.assumeIsolated { IOSMethods.putBack() }
        super.tearDown()
    }

    // MARK: - How many tripwires are on

    /// Every mix of the four switches: how many of the four are on, Touch counted in none, and with all four off that Touch alone is left. Red:
    /// "… of 5 on", Touch among them.
    func testTheRowCountsTheFourThatHaveASwitch() {
        let four: [SensorType] = [.motion, .power, .audio, .vision]
        for mix in 0..<16 {
            let on = four.enumerated().filter { mix & (1 << $0.offset) != 0 }.map(\.element)
            for touch in [Set<SensorType>([.touch]), []] {
                var facts = SettingsFacts()
                facts.sensors = Set(on).union([.camera]).union(touch)
                facts.readiness = .instant
                XCTAssertEqual(facts.tripwiresRow, .init(words: on.isEmpty ? "Touch only" : "\(on.count) of 4 on"), "\(on), Touch \(touch)")
            }
        }
    }

    // MARK: - Stealth, and the light for a photo or clip

    static let autoNote = "In dim light, the screen turns white or the rear light comes on for each photo or clip. To stay dark, set Illumination to Off "
        + "(Capture); photos and clips may then be black."
    static let alwaysNote = "The screen turns white or the rear light comes on for each photo or clip. To stay dark, set Illumination to Off (Capture); "
        + "photos and clips may then be black."
    private static let notes: [IlluminationMode: String] = [.auto: autoNote, .on: alwaysNote]

    /// The note stands only in Stealth, with a camera that takes photos or that iOS has not been asked for yet, and with an Illumination that can light the room.
    /// Red: none before iOS was asked, when most people choose Stealth.
    func testTheNoteOnTheLightOverEveryMix() {
        for mode in ResponseMode.allCases { for camera in [true, false] { for illumination in IlluminationMode.allCases {
            for video in [AVAuthorizationStatus.authorized, .denied, .restricted, .notDetermined] {
                let expected = mode == .stealth && camera && (video == .authorized || video == .notDetermined) ? Self.notes[illumination] : nil
                XCTAssertEqual(SettingsView.stealthLightNote(for: mode, cameraOn: camera, video: video, illumination: illumination), expected,
                               "\(mode), Camera \(camera), \(video.rawValue), \(illumination)")
            }
        } } }
    }

    /// The page shows it as a text of its own, plainly: nothing there fails, so neither the page nor its row warns. Red: no note.
    func testThePageShowsTheNoteAndDoesNotWarn() throws {
        for (illumination, note) in [(IlluminationMode.auto, Self.autoNote), (.on, Self.alwaysNote), (.off, nil)] {
            let shown = try settingsShownOnScreen(.response) {
                $0.responseMode = .stealth
                $0.enabledSensors = [.touch, .motion, .camera]
                $0.illumination = illumination
            }
            XCTAssertEqual(Set(shown).intersection([Self.autoNote, Self.alwaysNote]), Set([note].compactMap { $0 }), "\(illumination): \(shown)")
            XCTAssertFalse(shown.contains(SettingsView.warningReport(true)), "\(illumination): nothing in amber")
        }
    }

    // MARK: - Device motion that can't trip

    /// Device motion on that can't trip is what the row says, before the microphone and Vision; nothing of it while the first reading is awaited,
    /// with readings, or with Device motion off. Red: no such fault.
    func testDeviceMotionThatCannotTripIsOnTheRowFirst() {
        var facts = SettingsFacts()
        facts.sensors = [.touch, .motion, .audio, .vision]   // Sound and Vision can't work either: no microphone, no Camera
        facts.microphone = .denied
        for silence in [Silence.notAllowed, .noSensor, .noReadings] {
            facts.motionSilence = silence
            XCTAssertEqual(facts.tripwiresRow, .init(words: Self.cannotTrip, warns: true), "\(silence)")
            XCTAssertEqual(facts.tripwiresFaults.map(\.row), [Self.cannotTrip, "Microphone access needed", "Vision won't monitor"], "\(silence)")
        }
        for silence in [Silence.firstAwaited, nil] {
            facts.motionSilence = silence
            XCTAssertEqual(facts.tripwiresFaults.map(\.row), ["Microphone access needed", "Vision won't monitor"], "\(String(describing: silence))")
        }
        facts.sensors.remove(.motion)
        facts.motionSilence = .noSensor
        XCTAssertFalse(facts.tripwiresFaults.map(\.row).contains(Self.cannotTrip), "off")
    }

    /// Settings, open, has each of the three reasons on its first page's row and, whole, under the switch; none once the switch is off. Red: "3 of
    /// 5 on", and nothing under the switch.
    func testSettingsSaysWhyDeviceMotionCannotTrip() async throws {
        let cases: [(name: String, sensor: Bool, notAllowed: Bool, words: String)] = [
            ("no sensor", false, false, Item290MotionReadingsTests.noSensorWords),
            ("not allowed", true, true, Item290MotionReadingsTests.notAllowedWords),
            ("no readings", true, false, Item290MotionReadingsTests.noReadingsWords)]
        for one in cases {
            MotionMonitor.sensorForTesting = one.sensor
            MotionMonitor.notAllowedForTesting = one.notAllowed
            let phone = try await Item265Rig.phone()
            let settings = try SettingsVisits(phone)
            let first = try await settings.open(.overview)
            let warns = SettingsView.rowReport("Tripwires", .init(words: Self.cannotTrip, warns: true))
            let onTheRow = await Item265Rig.waitUntil(timeout: 8) { first.shown.contains(warns) }
            XCTAssertTrue(onTheRow, "\(one.name): \(first.shown)")
            try await openSettingsPage(.tripwires, in: first)
            let underTheSwitch = await Item265Rig.waitUntil(timeout: 5) { first.shown.contains(one.words) }
            XCTAssertTrue(underTheSwitch, "\(one.name): \(first.shown)")
            phone.settings.enabledSensors = [.touch, .power]
            let gone = await Item265Rig.waitUntil(timeout: 5) { !first.shown.contains(one.words) }
            XCTAssertTrue(gone, "\(one.name), switched off: \(first.shown)")
            settings.end()
        }
    }

    /// The switch turned on while Settings is open begins the look. Red: nothing looks.
    func testTheSwitchBeginsTheLook() async throws {
        MotionMonitor.sensorForTesting = false
        let phone = try await Item265Rig.phone { $0.enabledSensors = [.touch, .power] }
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        let open = try await settings.open(.tripwires)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(open.shown.contains(Item290MotionReadingsTests.noSensorWords), "off: \(open.shown)")
        phone.settings.enabledSensors = [.touch, .power, .motion]
        let said = await Item265Rig.waitUntil(timeout: 5) { open.shown.contains(Item290MotionReadingsTests.noSensorWords) }
        XCTAssertTrue(said, "\(open.shown)")
        phone.settings.enabledSensors = [.touch, .power]
        let ended = await Item265Rig.waitUntil(timeout: 5) { phone.engine.motionSilence == nil }
        XCTAssertTrue(ended, "switched off, nothing looks: \(String(describing: phone.engine.motionSilence))")
    }

    /// The arm's look is measured from its own beginning, whatever Settings' has waited before. Red: Settings' went on, and the arming list said at once
    /// that no readings come.
    func testTheArmsLookBeginsAnew() throws {
        MotionMonitor.sensorForTesting = true
        let motion = MotionMonitor()
        var uptime: TimeInterval = 1_000, silence: Silence?
        motion.uptimeForTesting = { uptime }
        motion.onSilence = { silence = $0 }
        defer { motion.endLooking() }
        motion.startLooking()
        XCTAssertEqual(silence, .firstAwaited)
        uptime += 30
        motion.startLooking()
        XCTAssertEqual(silence, .firstAwaited, "one that goes already goes on")
        motion.startLooking(anew: true)
        let looked = Item265ArmingRig.pump(until: { silence != .firstAwaited }, timeout: 1.5)
        XCTAssertFalse(looked, "the arm has waited for none yet: \(String(describing: silence))")
        motion.endLooking()
        XCTAssertNil(silence)
    }

    /// The same through the engine, by the readings that CoreMotion gives each request for them. One that Settings' look asked for and that is taken late is none of
    /// the arm's, also where the arm begins at the same moment; one of a request that was given up after three seconds doesn't say that readings come. The arm's look
    /// goes on when Settings closes after it. Red: both did.
    func testAnArmWaitsForAReadingOfItsOwn() async throws {
        let sensor = try DeviceMotionStandIn()
        MotionMonitor.sensorForTesting = true
        for inVain in [true, false] {
            let phone = try await Item265Rig.phone(), motion = try XCTUnwrap(phone.engine.motionMonitorForTesting), first = sensor.starts
            var uptime: TimeInterval = 1_000
            motion.uptimeForTesting = { uptime }
            phone.engine.lookForMotionReadingsInSettings()
            XCTAssertEqual(phone.engine.motionSilence, .firstAwaited, "a control: Settings looks")
            XCTAssertEqual(sensor.starts, first + 1, "a control: and asks")
            if inVain {
                uptime += 30
                let again = await Item265Rig.waitUntil(timeout: 5) { sensor.starts == first + 2 }
                XCTAssertTrue(again, "a control: asked for again")
                await late(sensor, first)
                XCTAssertEqual(phone.engine.motionSilence, .noReadings, "one of the request that was given up")
            }
            let ofSettings = sensor.starts - 1
            phone.engine.beginArming()
            XCTAssertEqual(phone.engine.motionSilence, .firstAwaited, "the arm's own wait")
            phone.engine.endTheLookOfSettings()
            await late(sensor, ofSettings)
            XCTAssertEqual(phone.engine.motionSilence, .firstAwaited, "Settings' reading, taken late; it had waited in vain: \(inVain)")
            await late(sensor, sensor.starts - 1)
            XCTAssertNil(phone.engine.motionSilence, "its own")
            phone.engine.cancelArming()
        }
    }

    /// A reading of the request `n`, and the main actor has taken it.
    private func late(_ sensor: DeviceMotionStandIn, _ n: Int) async {
        sensor.readLate(n)
        await Task { @MainActor in }.value
    }

    /// Device motion is switched off and an arm begins before Settings has told of it, as an automatic re-arm can: nothing goes on looking. Red: the look went on
    /// until the disarm.
    func testAnArmWithDeviceMotionOffEndsSettingsLook() async throws {
        MotionMonitor.sensorForTesting = false
        let phone = try await Item265Rig.phone()
        phone.engine.lookForMotionReadingsInSettings()
        XCTAssertEqual(phone.engine.motionSilence, .noSensor, "a control: Settings looks")
        phone.settings.enabledSensors = [.touch, .power]
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        XCTAssertNil(phone.engine.motionSilence)
    }

    /// The look ends with Settings: nothing asks the sensor for readings on Home. Red: no look.
    func testTheLookEndsWithSettings() async throws {
        MotionMonitor.sensorForTesting = false
        let phone = try await Item265Rig.phone()
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        _ = try await settings.open(.overview)
        let looks = await Item265Rig.waitUntil(timeout: 5) { phone.engine.motionSilence == .noSensor }
        XCTAssertTrue(looks, "\(String(describing: phone.engine.motionSilence))")
        await settings.close()
        let ended = await Item265Rig.waitUntil(timeout: 5) { phone.engine.motionSilence == nil }
        XCTAssertTrue(ended, "\(String(describing: phone.engine.motionSilence))")
    }

    /// An arm that begins while Settings is still up has a look of its own, which Settings' close leaves alone, so its list goes on saying what is
    /// wrong. Red: no look in Settings; without the guard the list lost its line.
    func testAnArmThatBeginsUnderSettingsKeepsItsOwnLook() async throws {
        MotionMonitor.sensorForTesting = false
        let phone = try await Item265Rig.phone()
        let settings = try SettingsVisits(phone)
        defer { settings.end() }
        _ = try await settings.open(.overview)
        let looks = await Item265Rig.waitUntil(timeout: 5) { phone.engine.motionSilence == .noSensor }
        XCTAssertTrue(looks, "Settings' look")
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        await settings.close()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(phone.engine.motionSilence, .noSensor, "the arm's own look goes on")
        XCTAssertTrue(ArmCheck.lines(phone.engine.armCheckInput).map(\.text).contains(Item290MotionReadingsTests.noSensorWords), "and its list says so")
    }

    // MARK: - The signing key's row

    /// At the largest text, on every width, "Signing key", the ID's beginning and "Copy" are whole; at the ordinary size they stand on one line.
    /// Red: three narrow columns, "Sig / ning / key" and "Cop / y".
    func testTheSigningKeysRowIsWholeAtTheLargestText() throws {
        let id = Data(repeating: 0x5A, count: 32)
        let readings = SettingsReadings()
        readings.signingKey = .certified(id)
        for (width, size) in [(CGFloat(402), DynamicTypeSize.large), (320, .accessibility5), (375, .accessibility5), (402, .accessibility5)] {
            let screen = try shownOnScreen(Form { SettingsSigningKeyPart() }.environmentObject(readings).dynamicTypeSize(size),
                                           in: CGSize(width: width, height: 2_400))
            let title = try XCTUnwrap(screen.frames[SettingsSigningKeyPart.titleFrame], "\(width), \(size): \(screen.frames.keys.sorted())")
            let copy = try XCTUnwrap(screen.frames[SettingsSigningKeyPart.copyFrame], "\(width), \(size): no Copy")
            let value = try XCTUnwrap(screen.frames[SigningKeyRow.value(.certified(id))], "\(width), \(size): the ID's beginning is not there")
            XCTAssertTrue(screen.shown.contains(SigningKeyRow.value(.certified(id))), "\(width), \(size)")
            // Half its size at the least: what the row allows, and at that size it is whole.
            XCTAssertGreaterThanOrEqual(value.width + 1, idWidth(SigningKeyRow.value(.certified(id)), size) / 2, "\(width), \(size): the ID is cut: \(value)")
            XCTAssertLessThanOrEqual(value.maxX, width - 32 + 1, "\(width), \(size): the ID runs out of the row")
            XCTAssertGreaterThanOrEqual(title.width + 1, wordWidth("Signing", size), "\(width), \(size): the title breaks inside a word: \(title)")
            XCTAssertGreaterThanOrEqual(copy.width + 1, wordWidth("Copy", size), "\(width), \(size): Copy breaks: \(copy)")
            XCTAssertLessThanOrEqual(max(title.maxX, copy.maxX), width - 32 + 1, "\(width), \(size): inside the row")
            if size == .large { XCTAssertEqual(title.midY, copy.midY, accuracy: 4, "one line at the ordinary size") }
        }
    }

    /// The ID's beginning on one line, in the row's own font at `size`.
    private func idWidth(_ text: String, _ size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: Text(text).font(.body.monospaced()).dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).width
    }

    /// `word` on one line in the list's own font at `size`.
    private func wordWidth(_ word: String, _ size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: Text(word).font(.body).dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).width
    }
}
