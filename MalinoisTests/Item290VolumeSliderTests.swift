//
//  Item290VolumeSliderTests.swift
//  MalinoisTests
//
//  BACKLOG 290, row 75 of 1.18's list: the arming list goes by the media volume that iOS tells, and on an iPhone 17 Pro that number stayed old after a change
//  in Control Center, over the Home Screen and by Apple's own slider (2026-12-29, docs/design/1.18/volume/answer-2-17-pro.md). A volume at a quarter had "Nothing
//  to fix.". Apple's slider stood right each time, so it is on the first arming screen, and Malinois goes by where it stands. Written before the change, red at
//  that commit unless marked a guard.
//

import AVFoundation
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290VolumeSliderTests: XCTestCase {
    private static let label = "Siren volume"
    /// Under Guided Access, which every phone here has on unless its test says otherwise; `lowWithoutIt` is the line without.
    private static let low = "The siren's volume is low. End Guided Access, then turn it up here."
    private static let lowWithoutIt = "The siren's volume is low. Turn it up here so it can be heard."
    private static let locked = "To change it, end Guided Access first."
    private static let wasLow = "The siren's volume was low. Cancel, end Guided Access, then turn it up."
    private static let elsewhere = "Disconnect headphones or speakers to check the siren's volume."
    private static let notKnown = "End Guided Access, then check the siren's volume in Control Center."
    private static let speaker = SirenOutput(port: .builtInSpeaker, name: "Speaker")
    private static let headphones = SirenOutput(port: .bluetoothA2DP, name: "Headphones")

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Slider")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The volume of an iPhone as the 17 Pro's was: Apple's slider stands where it is, and the number that iOS tells stays as it was until a session of the app's, such
    /// as Sound's microphone's, is on.
    @MainActor private final class Sound {
        let slider: UISlider?
        private(set) var number: Float
        /// Kept, as SwiftUI may keep a control whose screen has gone. Nobody knows whether its slider then still follows the volume: this one doesn't.
        private(set) var controls: [UIView] = []
        /// A slider that was just shown stands wrong at first: nobody has looked at a real one sooner than half a second after.
        private var isSettling = false
        /// False: a new one goes on standing wrong, however slow the Mac is.
        var settles: Bool
        var aSessionIsOn = false { didSet { tell() } }
        var volume: Float { didSet { tell() } }

        init(_ volume: Float, number: Float, hasASlider: Bool = true, settles: Bool = true) {
            (self.volume, self.number, self.settles) = (volume, number, settles)
            slider = hasASlider ? UISlider() : nil
            tell()
        }

        private func tell() {
            if !isSettling, controls.isEmpty || slider?.window != nil { slider?.value = volume }
            if aSessionIsOn { number = volume }
        }

        /// Apple's control: its slider is somewhere within.
        func control() -> UIView {
            let outer = UIView(), inner = UIView()
            outer.addSubview(inner)
            if let slider { inner.addSubview(slider) }
            controls.append(outer)
            isSettling = true
            slider?.value = volume < 0.5 ? 1 : 0
            guard settles else { return outer }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.4))
                self?.isSettling = false
                self?.tell()
            }
            return outer
        }
    }

    /// A phone with nothing else to fix, in Siren mode unless `configure` says otherwise, whose volume is `sound`.
    private func phone(_ sound: Sound, timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                       _ configure: (AppSettings) -> Void = { _ in }) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone(timing: timing)
        phone.settings.responseMode = .siren
        phone.settings.gracePeriodSeconds = 60
        configure(phone.settings)
        phone.engine.simulateGuidedAccessForTesting(on: true)
        phone.engine.freeStorageForTesting = { 50_000_000_000 }
        phone.engine.batteryForTesting = { (1.0, .unplugged) }
        phone.engine.outputVolumeForTesting = { sound.number }
        phone.engine.siren.outputsForTesting = [Self.speaker]
        SirenVolumeSlider.controlForTesting = { _ in sound.control() }
        return phone
    }

    private func wait(_ condition: () -> Bool) async -> Bool { await Item265Rig.waitUntil(timeout: 5, condition) }

    // MARK: - The row

    /// The slider is on the first arming screen wherever a siren can sound, by a trip or by the alarm on a suspected attack, and nowhere else: not where none can, and
    /// not on the countdown, when the phone is being put down. Red: nowhere.
    func testTheSliderIsOnTheFirstScreenWhereASirenCanSound() async throws {
        for (mode, alarm, wanted) in [(ResponseMode.siren, false, true), (.alert, true, true), (.stealth, true, true), (.alert, false, false), (.stealth, false, false)] {
            let sound = Sound(0.8, number: 0.8)
            let phone = try await phone(sound) { ($0.responseMode, $0.jammingResponse) = (mode, alarm) }
            phone.engine.beginArming()
            let screen = try layOut(phone)
            defer { screen.close() }
            let what = "\(mode), alarm \(alarm)"
            _ = await wait { screen.shown.contains(ArmCheck.nothingToFix) }
            XCTAssertEqual(screen.shown.contains(Self.label), wanted, "\(what): \(screen.shown)")
            XCTAssertEqual(sound.slider?.window != nil, wanted, "Apple's own control, \(what)")
            phone.engine.confirmGuidedAccessAndStartGrace()
            let countsDown = await wait { screen.shown.contains(ArmingView.setItDown) }
            XCTAssertTrue(countsDown, "the countdown - a control, \(what)")
            XCTAssertFalse(screen.shown.contains(Self.label), "on the countdown, \(what)")
            XCTAssertNil(sound.slider?.window, "on the countdown, \(what)")
            phone.engine.cancelArming()
        }
    }

    // MARK: - The line

    /// The developer's own look at 9:01: iOS still tells the volume from before, and in Control Center it was turned down to a quarter. The line is there, and "Nothing
    /// to fix." never was. Turned up with the slider, the line goes and the green words come, though iOS's number is still old. Red: "Nothing to fix.", and no line.
    ///
    /// iOS's number goes in steps of 5%, and the slider freely: dragged to about the middle it is at half, as iOS calls it then. Red, later that day: 48% was low.
    func testTheLineGoesByTheSliderAndNotByAnOldNumber() async throws {
        let sound = Sound(0.25, number: 0.9), phone = try await phone(sound)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let screen = try layOut(phone)
        defer { screen.close() }
        var wasCalm = false
        let said = await wait {
            wasCalm = wasCalm || screen.shown.contains(ArmCheck.nothingToFix)
            return screen.shown.contains(Self.low)
        }
        XCTAssertTrue(said, "\(screen.shown)")
        XCTAssertFalse(wasCalm, "nothing calm was said before it")
        sound.volume = 0.8
        let up = await wait { !screen.shown.contains(Self.low) && screen.shown.contains(ArmCheck.nothingToFix) }
        XCTAssertTrue(up, "turned up: \(screen.shown)")
        XCTAssertEqual(sound.number, 0.9, "the number is still old - a control")
        sound.volume = 0.47
        let down = await wait { screen.shown.contains(Self.low) && !screen.shown.contains(ArmCheck.nothingToFix) }
        XCTAssertTrue(down, "45% in iOS's steps: \(screen.shown)")
        sound.volume = 0.48
        let half = await wait { !screen.shown.contains(Self.low) && screen.shown.contains(ArmCheck.nothingToFix) }
        XCTAssertTrue(half, "50% in iOS's steps: \(screen.shown)")
    }

    /// The other way round: iOS still tells the low volume from before, and it was turned up in Control Center. Nothing is wrong, and nothing says so for a moment
    /// either. Red: the line, which stayed.
    func testAnOldLowNumberMakesNoLine() async throws {
        let sound = Sound(0.8, number: 0.2), phone = try await phone(sound)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let screen = try layOut(phone)
        defer { screen.close() }
        var warned = false
        let calm = await wait {
            warned = warned || screen.shown.contains { $0 == Self.low }
            return screen.shown.contains(ArmCheck.nothingToFix)
        }
        XCTAssertTrue(calm, "\(screen.shown)")
        XCTAssertFalse(warned, "nor was it there before the slider was read")
    }

    /// Apple promises no slider within its control. Without one nobody knows the volume, and iOS's number can be an old one: the list sends to Control Center, on both
    /// screens, and says neither that the volume is low nor "Nothing to fix.". Armed, no entry is made of the old number; once iOS tells a new one that is low, there is
    /// one, and nobody can say when it went down. Red: iOS's old number counted.
    func testWithoutASliderTheVolumeIsNotKnown() async throws {
        for number in [Float(0.2), 0.9] {
            let sound = Sound(0.6, number: number, hasASlider: false)
            let phone = try await phone(sound) { ($0.gracePeriodSeconds, $0.enabledSensors) = (2, [.touch]) }
            let earlier = Set(phone.store.events.map(\.id)), entry = { phone.store.events.first { $0.stateChange == "volumeLow" && !earlier.contains($0.id) } }
            phone.engine.beginArming()
            let screen = try layOut(phone)
            defer { screen.close() }
            var wasSure = false
            let said = await wait {
                wasSure = wasSure || screen.shown.contains { [Self.low, Self.wasLow, ArmCheck.nothingToFix].contains($0) }
                return screen.shown.contains(Self.notKnown)
            }
            XCTAssertTrue(said, "iOS tells \(number): \(screen.shown)")
            XCTAssertFalse(wasSure || screen.shown.contains(Self.label), "iOS tells \(number): \(screen.shown)")
            phone.engine.confirmGuidedAccessAndStartGrace()
            let onTheCountdown = await wait { screen.shown.contains(ArmingView.setItDown) && screen.shown.contains(Self.notKnown) }
            XCTAssertTrue(onTheCountdown, "iOS tells \(number): \(screen.shown)")
            let armed = await wait { phone.engine.isLive }
            XCTAssertTrue(armed, "armed - a control")
            XCTAssertNil(phone.engine.tally.volumeWasAtHalf, "nobody knows, iOS tells \(number)")
            phone.engine.runArmedCheck()
            XCTAssertNil(entry(), "an old number, \(number)")
            sound.aSessionIsOn = true
            sound.volume = 0.3
            phone.engine.runArmedCheck()
            XCTAssertEqual(try XCTUnwrap(entry(), "low, and iOS tells it").volumeWentBelowHalf, false, "nobody can say when")
            phone.engine.disarm()
            phone.store.markAllSeen()
            phone.store.drainIOForTesting()
        }
    }

    /// Headphones are disconnected on the first screen, and the slider comes: nothing is said of the volume until it has been read, though iOS's old number is a high
    /// one. Red: "Nothing to fix." stood there first.
    func testASliderThatComesLaterIsWaitedForToo() async throws {
        let sound = Sound(0.25, number: 0.9), phone = try await phone(sound)
        phone.engine.siren.outputsForTesting = [Self.headphones]
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let screen = try layOut(phone)
        defer { screen.close() }
        _ = await wait { screen.shown.contains(Self.elsewhere) }
        try await Task.sleep(for: .seconds(1.2))   // the list has looked twice
        phone.engine.siren.outputsForTesting = [Self.speaker]
        var wasCalm = false
        let said = await wait {
            wasCalm = wasCalm || screen.shown.contains(ArmCheck.nothingToFix)
            return screen.shown.contains(Self.low)
        }
        XCTAssertTrue(said, "\(screen.shown)")
        XCTAssertFalse(wasCalm)
    }

    /// The countdown goes by where the slider stood last, in words of its own, since there is none there. A number of iOS's that changes meanwhile is news, and counts.
    /// Red: no line.
    func testTheCountdownKeepsWhatTheSliderSaid() async throws {
        let sound = Sound(0.25, number: 0.9), phone = try await phone(sound)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let screen = try layOut(phone)
        defer { screen.close() }
        _ = await wait { screen.shown.contains(Self.low) }
        phone.engine.confirmGuidedAccessAndStartGrace()
        let said = await wait { screen.shown.contains(Self.wasLow) }
        XCTAssertTrue(said, "\(screen.shown)")
        XCTAssertFalse(screen.shown.contains(Self.low), "there is nothing to turn it up with \"here\"")
        try await Task.sleep(for: .seconds(1.3))
        XCTAssertTrue(screen.shown.contains(Self.wasLow), "a second later too: \(screen.shown)")
        sound.volume = 0.8
        sound.aSessionIsOn = true
        let gone = await wait { !screen.shown.contains(Self.wasLow) }
        XCTAssertTrue(gone, "iOS tells a new number: \(screen.shown)")
    }

    /// With headphones or a speaker connected the slider moves their volume, which says nothing of the siren's: no slider, and a sentence in its place, on both screens.
    /// Disconnected, the slider comes. The iPhone's own receiver, which iOS can name while a clip's microphone is ready, is nothing to disconnect. Red: "Nothing to
    /// fix.".
    func testWithAnotherOutputItAsksToDisconnectIt() async throws {
        let sound = Sound(0.8, number: 0.8), phone = try await phone(sound)
        phone.engine.siren.outputsForTesting = [Self.headphones]
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let screen = try layOut(phone)
        defer { screen.close() }
        let said = await wait { screen.shown.contains(Self.elsewhere) }
        XCTAssertTrue(said, "\(screen.shown)")
        XCTAssertFalse(screen.shown.contains(Self.label) || screen.shown.contains(ArmCheck.nothingToFix), "\(screen.shown)")
        phone.engine.siren.outputsForTesting = [SirenOutput(port: .builtInReceiver, name: "Receiver")]
        let back = await wait { screen.shown.contains(Self.label) && screen.shown.contains(ArmCheck.nothingToFix) }
        XCTAssertTrue(back && !screen.shown.contains(Self.elsewhere), "\(screen.shown)")
        phone.engine.siren.outputsForTesting = [Self.headphones]
        phone.engine.confirmGuidedAccessAndStartGrace()
        let onTheCountdown = await wait { screen.shown.contains(ArmingView.setItDown) && screen.shown.contains(Self.elsewhere) }
        XCTAssertTrue(onTheCountdown, "\(screen.shown)")
    }

    // MARK: - Under Guided Access (the 17 Pro, 2026-12-29, docs/design/1.18/volume/handover-slider.md, section 11)

    /// With Guided Access's Volume Buttons option off Apple's slider doesn't set the volume, and can stay where it was let go. An app can't see that option, so while
    /// Guided Access is on no touch reaches the slider, it looks inactive, and VoiceOver doesn't find it. Without Guided Access it is as it was. Red: it could be moved
    /// either way.
    func testUnderGuidedAccessTheSliderCantBeMoved() async throws {
        for guidedAccess in [true, false] {
            let sound = Sound(0.8, number: 0.8), phone = try await phone(sound)
            phone.engine.simulateGuidedAccessForTesting(on: guidedAccess)
            phone.engine.beginArming()
            defer { phone.engine.cancelArming() }
            let screen = try layOut(phone)
            defer { screen.close() }
            let isThere = await wait { sound.slider?.window != nil && (sound.slider?.bounds.width ?? 0) > 0 }
            XCTAssertTrue(isThere, "on the screen - a control")
            let slider = try XCTUnwrap(sound.slider), control = try XCTUnwrap(sound.controls.last)
            let middle = slider.convert(CGPoint(x: slider.bounds.midX, y: slider.bounds.midY), to: screen.window)
            let touched = screen.window.hitTest(middle, with: nil)
            XCTAssertEqual(touched?.isDescendant(of: control), !guidedAccess, "a finger on it, Guided Access \(guidedAccess): \(String(describing: touched))")
            XCTAssertEqual(control.accessibilityElementsHidden, guidedAccess, "VoiceOver, Guided Access \(guidedAccess)")
            XCTAssertEqual(control.alpha < 1, guidedAccess, "its look, Guided Access \(guidedAccess)")
        }
    }

    /// The volume is fine, and Guided Access is on: under the slider stands how to change it. Not without Guided Access. Red: nothing.
    func testUnderGuidedAccessTheListSaysHowToChangeTheVolume() async throws {
        let sound = Sound(0.8, number: 0.8), phone = try await phone(sound)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let screen = try layOut(phone)
        defer { screen.close() }
        let said = await wait { screen.shown.contains(Self.locked) }
        XCTAssertTrue(said, "\(screen.shown)")
        XCTAssertTrue(screen.shown.contains(ArmCheck.nothingToFix), "nothing is wrong: \(screen.shown)")
        phone.engine.simulateGuidedAccessForTesting(on: false)
        let gone = await wait { !screen.shown.contains(Self.locked) }
        XCTAssertTrue(gone, "\(screen.shown)")
        try await Task.sleep(for: .seconds(0.8))
        XCTAssertFalse(screen.shown.contains(Self.locked), "nor once the slider was read: \(screen.shown)")
    }

    /// The volume is low, and Guided Access is on: the line asks to end it first, and stands alone under the slider. Without Guided Access it asks to turn the volume
    /// up there, and goes as that is done. Red: it asked for what the slider didn't do.
    func testUnderGuidedAccessALowVolumeAsksToEndItFirst() async throws {
        let sound = Sound(0.25, number: 0.9), phone = try await phone(sound)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let screen = try layOut(phone)
        defer { screen.close() }
        let said = await wait { screen.shown.contains(Self.low) }
        XCTAssertTrue(said, "\(screen.shown)")
        XCTAssertFalse(screen.shown.contains(Self.lowWithoutIt) || screen.shown.contains(Self.locked), "\(screen.shown)")
        phone.engine.simulateGuidedAccessForTesting(on: false)
        let without = await wait { screen.shown.contains(Self.lowWithoutIt) && !screen.shown.contains(Self.low) }
        XCTAssertTrue(without, "\(screen.shown)")
        sound.volume = 0.8
        let gone = await wait { !screen.shown.contains(Self.lowWithoutIt) }
        XCTAssertTrue(gone, "\(screen.shown)")
    }

    /// A slider that was dragged can stand at a volume that isn't there. As Guided Access goes on, and as it ends, a new control takes its place, whose slider stands
    /// right; nothing is said of the volume until that one was read. Red: the old one counted for one more drawing, with "Nothing to fix." over a volume of a quarter.
    func testGuidedAccessGoingOnOrOffBringsANewControl() async throws {
        let sound = Sound(0.25, number: 0.9), phone = try await phone(sound)
        phone.engine.simulateGuidedAccessForTesting(on: false)
        phone.engine.beginArming()
        defer { phone.engine.cancelArming() }
        let screen = try layOut(phone)
        defer { screen.close() }
        _ = await wait { screen.shown.contains(Self.lowWithoutIt) }
        sound.slider?.value = 0.8   // let go there, and the volume stayed
        let isFooled = await wait { !screen.shown.contains(Self.lowWithoutIt) }
        XCTAssertTrue(isFooled, "a control: \(screen.shown)")
        try await Task.sleep(for: .seconds(0.75))   // shortly before the old one would be read again, when the new one doesn't stand right yet
        for guidedAccess in [true, false] {
            let made = sound.controls.count
            let drawnBefore = screen.recorder.shownInOrder.count
            phone.engine.simulateGuidedAccessForTesting(on: guidedAccess)
            let said = await wait { screen.shown.contains(guidedAccess ? Self.low : Self.lowWithoutIt) }
            XCTAssertTrue(said, "Guided Access \(guidedAccess): \(screen.shown)")
            // Not for one drawing either: every text that has appeared since is asked.
            XCTAssertFalse(screen.recorder.shownInOrder.dropFirst(drawnBefore).contains(ArmCheck.nothingToFix), "Guided Access \(guidedAccess)")
            XCTAssertEqual(sound.controls.count, made + 1, "a new one, Guided Access \(guidedAccess)")
        }
    }

    // MARK: - A quick Start countdown (after Astra's look, 2026-12-29)

    /// Start countdown comes before the new slider stands right. Its place then is not the volume's: iOS's number counts, on the countdown, as monitoring begins and
    /// while armed. Red: the passing place counted for the whole session: no word of a low volume, or a low one where it was up, and after it "went below half" of a
    /// volume that rose.
    func testAQuickStartDoesNotTakeAPassingPlaceAlong() async throws {
        for (volume, isLow) in [(Float(0.2), true), (0.8, false)] {
            let sound = Sound(volume, number: volume, settles: false), phone = try await phone(sound) { ($0.gracePeriodSeconds, $0.enabledSensors) = (1, [.touch]) }
            let earlier = Set(phone.store.events.map(\.id))   // the first phone's, in the same folder
            phone.engine.beginArming()
            let screen = try layOut(phone)
            defer { screen.close() }
            let isThere = await wait { sound.slider?.window != nil }
            XCTAssertTrue(isThere, "on the screen - a control")
            XCTAssertEqual(sound.slider?.value, isLow ? 1 : 0, "and wrong as yet - a control")
            phone.engine.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(phone.engine.sirenVolumeLow, isLow, "the countdown's line, at \(volume)")
            let armed = await wait { phone.engine.isLive }
            XCTAssertTrue(armed, "armed - a control")
            XCTAssertEqual(phone.engine.tally.volumeWasAtHalf, !isLow, "as monitoring began, at \(volume)")
            (sound.volume, sound.aSessionIsOn) = (volume + 0.05, true)
            phone.engine.runArmedCheck()
            let entry = phone.store.events.first { $0.stateChange == "volumeLow" && !earlier.contains($0.id) }
            XCTAssertEqual(entry != nil, isLow, "at \(volume)")
            XCTAssertNil(entry?.volumeWentBelowHalf, "it rose, and the list had said that it is low")
            phone.engine.disarm()
        }
    }

    /// The volume is turned up with the slider, Guided Access is started, and Start countdown comes at once: the slider's place before Guided Access goes on counting,
    /// which stood right, and not the new one's passing place. Red: that one did, and the countdown called the volume low.
    func testAQuickStartUnderGuidedAccessKeepsThePlaceSeenBefore() async throws {
        let sound = Sound(0.2, number: 0.2), phone = try await phone(sound) { ($0.gracePeriodSeconds, $0.enabledSensors) = (1, [.touch]) }
        phone.engine.simulateGuidedAccessForTesting(on: false)
        phone.engine.beginArming()
        let screen = try layOut(phone)
        defer { screen.close() }
        _ = await wait { phone.engine.sirenVolumeLow }
        sound.volume = 0.8
        let isUp = await wait { !phone.engine.sirenVolumeLow }
        XCTAssertTrue(isUp, "turned up - a control")
        let made = sound.controls.count
        sound.settles = false
        phone.engine.simulateGuidedAccessForTesting(on: true)
        let isNew = await wait { sound.controls.count > made && sound.slider?.window != nil }
        XCTAssertTrue(isNew, "a new slider - a control")
        XCTAssertEqual(sound.slider?.value, 0, "which stands wrong as yet - a control")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertFalse(phone.engine.sirenVolumeLow, "the countdown's line")
        let armed = await wait { phone.engine.isLive }
        XCTAssertTrue(armed, "armed - a control")
        XCTAssertEqual(phone.engine.tally.volumeWasAtHalf, true, "as monitoring began")
        phone.engine.disarm()
    }

    // MARK: - The armed session

    /// Mute at first, turned up with the slider, armed, and somebody mutes it again: iOS's number is what it was when the slider was last seen, so nothing tells until
    /// a siren has sounded with play and record, which makes that number right. No look in between, unlike in the test below. Red: the slider's old place went on
    /// counting.
    func testOnceTheSirenHasSoundedTheSlidersOldPlaceIsForgotten() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 2   // a real one lasts eight seconds
        let sound = Sound(0, number: 0), phone = try await armedFromTheScreen(sound, timing: timing) { sound.volume = 0.8 }
        phone.settings.sirenRampUp = false
        sound.volume = 0
        XCTAssertEqual(sound.number, 0, "iOS has told no other number - a control")
        phone.engine.handleTrip(.touch)
        let sounds = await Item265Rig.waitUntil(timeout: 10) { phone.engine.siren.isPlaying }
        XCTAssertTrue(sounds, "the siren sounds - a control")
        XCTAssertFalse(phone.store.events.contains { $0.stateChange == "volumeLow" }, "nobody can tell yet - a control")
        sound.aSessionIsOn = true
        let isOver = await Item265Rig.waitUntil(timeout: 40) { !phone.engine.alertActive }
        XCTAssertTrue(isOver, "and is over - a control")
        XCTAssertEqual(phone.store.events.first { $0.stateChange == "volumeLow" }?.volumeWentBelowHalf, true)
        phone.engine.disarm()
    }

    /// The same, and the five-minute look comes while the siren sounds: iOS's number is right by then, so the look goes by it, and the disarm before the alarm's end
    /// loses nothing. In the first second it isn't known to be, and the slider's place counts. Red: that counted until the alarm ended by itself (astra-118R-16).
    func testALookWhileTheSirenSoundsGoesByItsNumber() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 20
        let sound = Sound(0, number: 0), phone = try await armedFromTheScreen(sound, timing: timing) { sound.volume = 0.8 }
        phone.settings.sirenRampUp = false
        sound.volume = 0
        phone.engine.handleTrip(.touch)
        let sounds = await Item265Rig.waitUntil(timeout: 10) { phone.engine.siren.isPlaying }
        XCTAssertTrue(sounds, "the siren sounds - a control")
        sound.aSessionIsOn = true
        phone.engine.runArmedCheck()
        XCTAssertFalse(phone.store.events.contains { $0.stateChange == "volumeLow" }, "in its first second")
        let isKnown = await Item265Rig.waitUntil(timeout: 5) { phone.engine.siren.hasMadeTheVolumeKnown }
        XCTAssertTrue(isKnown, "a control")
        phone.engine.runArmedCheck()
        XCTAssertEqual(phone.store.events.first { $0.stateChange == "volumeLow" }?.volumeWentBelowHalf, true)
        XCTAssertTrue(phone.engine.alertActive, "while it sounds - a control")
        phone.engine.disarm()
    }

    /// An owner does what the line asks: the volume was low, and they turn it up with the slider. iOS's number stays low. Armed, with Sound off, nothing may say that
    /// somebody turned the siren down. When somebody does, and iOS tells it, the entry says that it went down while armed. Red: monitoring began with the old number, and
    /// the first look wrote an entry.
    func testAVolumeTurnedUpWithTheSliderIsNotCalledLowWhileArmed() async throws {
        let sound = Sound(0.2, number: 0.2), phone = try await armedFromTheScreen(sound) { sound.volume = 0.8 }
        XCTAssertEqual(sound.number, 0.2, "still old - a control")
        XCTAssertEqual(phone.engine.tally.volumeWasAtHalf, true, "it began at half or more")
        phone.engine.runArmedCheck()
        XCTAssertNil(phone.store.events.first { $0.stateChange == "volumeLow" }, "nobody turned it down")
        sound.aSessionIsOn = true
        phone.engine.runArmedCheck()
        XCTAssertNil(phone.store.events.first { $0.stateChange == "volumeLow" }, "nor when iOS's number catches up")
        sound.volume = 0.2   // the very number that was old before
        phone.engine.runArmedCheck()
        let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == "volumeLow" }, "turned down while armed")
        XCTAssertEqual(entry.volumeWentBelowHalf, true)
        phone.engine.disarm()
    }

    /// A volume that was low by the slider as monitoring began, the line read and left, though iOS still told a high one: the entry says that it was low, and not that
    /// somebody turned it down. Red: iOS's number alone counted, so there was no entry.
    func testAVolumeLeftLowIsToldAsLow() async throws {
        let sound = Sound(0.25, number: 0.9), phone = try await armedFromTheScreen(sound) {}
        XCTAssertEqual(phone.engine.tally.volumeWasAtHalf, false)
        phone.engine.runArmedCheck()
        let entry = try XCTUnwrap(phone.store.events.first { $0.stateChange == "volumeLow" }, "the entry")
        XCTAssertNil(entry.volumeWentBelowHalf, "the list had said it, and nobody turned it down")
        phone.engine.disarm()
    }

    /// Where the slider stood for one arm says nothing of the next, which Malinois may begin by itself, with a countdown alone: that one goes by iOS's number, as before
    /// 1.18. A guard.
    func testTheNextArmBeginsWithoutTheOldPlace() async throws {
        let sound = Sound(0.25, number: 0.9), phone = try await phone(sound)
        phone.engine.beginArming()
        let screen = try layOut(phone)
        _ = await wait { phone.engine.sirenVolumeLow }
        screen.close()
        phone.engine.cancelArming()
        phone.engine.beginArming(origin: .automaticReArm)
        phone.engine.beginGraceCountdown()
        XCTAssertEqual(phone.engine.sessionPhase, .countdown, "a control")
        XCTAssertFalse(phone.engine.sirenVolumeLow)
        phone.engine.disarm()
    }

    // MARK: - Helpers

    /// Armed as a person arms: the first screen, where they do `onTheFirstScreen` and see the list follow it, Start countdown, and the screen until monitoring runs.
    private func armedFromTheScreen(_ sound: Sound, timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                                    _ onTheFirstScreen: () -> Void) async throws -> Item265Phone {
        let phone = try await phone(sound, timing: timing) { ($0.gracePeriodSeconds, $0.enabledSensors) = (1, [.touch]) }
        phone.engine.beginArming()
        let screen = try layOut(phone)
        defer { screen.close() }
        _ = await wait { phone.engine.sirenVolumeLow }
        onTheFirstScreen()
        _ = await wait { phone.engine.sirenVolumeLow == (sound.volume < 0.5) }
        phone.engine.confirmGuidedAccessAndStartGrace()
        let armed = await wait { phone.engine.isLive }
        XCTAssertTrue(armed, "armed - a control")
        return phone
    }

    private struct Screen {
        let recorder: OnScreenRecorder
        let window: UIWindow
        @MainActor var shown: [String] { recorder.shown }

        @MainActor func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    /// The arming screen, on a screen that stays up, and the texts it shows.
    private func layOut(_ phone: Item265Phone) throws -> Screen {
        let recorder = OnScreenRecorder()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "a scene - a control")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: CGSize(width: 402, height: 874))
        let host = UIHostingController(rootView: ArmingView().environmentObject(phone.engine).environmentObject(phone.settings).environment(\.onScreenRecorder, recorder))
        host.safeAreaRegions = []
        window.rootViewController = host
        window.isHidden = false
        return Screen(recorder: recorder, window: window)
    }
}
