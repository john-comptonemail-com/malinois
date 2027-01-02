//
//  Item290LensAgainTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, full-8 of the full review of 2026-12-22, and what full-2's fix leaves open: with the camera choice Auto the
//  lens was chosen only where the camera is warmed or a photo taken. So a phone laid face down after the armed session had gone
//  live, or put back face down after a long handling, kept Vision on the front camera, watching the table, until something else
//  warmed the camera. The lens is now chosen again once the phone has lain another way for a while. The Simulator has no
//  accelerometer: the tests give the readings. Written before the change, red at that commit; the guards say so. For 1.16.1 (the
//  owner, 2026-12-22), and for 1.17 as it is.
//

import CoreMotion
import XCTest
@testable import Malinois

@MainActor
final class Item290LensAgainTests: XCTestCase {

    /// The uptime clock, moved by the test.
    private final class Clock { var now: TimeInterval = 1_000 }
    /// What each lens sees, still or with a hand across it.
    private typealias Views = Item265CameraOwnershipTests

    /// Along the axis through the screen, in g.
    private static let faceDown = 1.0, inTheHand = -0.5

    /// A motion manager with an accelerometer, which the Simulator's has not: how often its readings are asked for and stopped, and
    /// where each goes.
    private final class FakeMotion: CMMotionManager {
        private(set) var starts = 0, stops = 0
        private(set) var deliver: CMAccelerometerHandler?
        override var isAccelerometerAvailable: Bool { true }
        override func startAccelerometerUpdates(to queue: OperationQueue, withHandler handler: @escaping CMAccelerometerHandler) {
            starts += 1
            deliver = handler
        }
        override func stopAccelerometerUpdates() { stops += 1 }
    }

    /// One reading of its accelerometer, along the axis through the screen, in g.
    private final class Reading: CMAccelerometerData {
        private let z: Double
        init(_ z: Double) { self.z = z; super.init() }
        required init?(coder: NSCoder) { nil }
        override var acceleration: CMAcceleration { CMAcceleration(x: 0, y: 0, z: z) }
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290LensAgain")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A Pro phone with the camera on Auto and kept warm, Vision on and Motion off, under Portrait Orientation Lock.
    private func autoPhone(_ clock: Clock, _ configure: (AppSettings) -> Void = { _ in }) -> Item265ArmingPhone {
        let phone = Item265ArmingRig.phone {
            $0.enabledSensors = [.touch, .camera, .vision]
            $0.captureMode = .photo
            $0.cameraPosition = .auto
            $0.cameraReadiness = .instant
            $0.responseMode = .stealth
            configure($0)
        }
        phone.engine.phonePosition.uptimeForTesting = { clock.now }
        phone.engine.iOSSaysFaceDownForTesting = false
        return phone
    }

    /// The phone lies so for `seconds`, ten readings a second.
    private func lies(_ phone: Item265ArmingPhone, _ clock: Clock, _ z: Double, for seconds: Double) {
        for _ in 0..<Int((seconds * 10).rounded()) {
            clock.now += 0.1
            phone.engine.phonePosition.take(z)
        }
        pump(until: { false }, timeout: 0.2)   // a warm-up asked for lands
    }

    /// Arms with the phone lying so from the countdown on.
    private func arm(_ phone: Item265ArmingPhone, _ clock: Clock, lying z: Double) {
        phone.engine.beginArming()
        lies(phone, clock, Self.inTheHand, for: 0.5)
        phone.engine.confirmGuidedAccessAndStartGrace()
        for _ in 0..<20 {
            clock.now += 0.1
            phone.engine.phonePosition.take(z)
        }
        XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 5), "armed")
        pump(until: { false }, timeout: 0.3)
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    /// The lens last asked for, once it is `lens` or three seconds have passed: the request comes a step after the reading behind it.
    private func lens(_ phone: Item265ArmingPhone, becomes lens: CameraChoice) -> CameraChoice? {
        pump(until: { phone.camera.engineWarmUpAsks.last == lens }, timeout: 3)
        return phone.camera.engineWarmUpAsks.last
    }

    private func floodsPhoto(_ phone: Item265ArmingPhone) {
        let before = phone.camera.stills.count
        Task { await phone.engine.captureCadenceForTesting(blackout: false) }
        XCTAssertTrue(pump(until: { phone.camera.stills.count > before && !phone.engine.tripResponder.cadenceCaptureBusy
                                    && !phone.engine.capturePipeline.isBusy }, timeout: 5), "the flood's photo")
        pump(until: { false }, timeout: 0.2)
    }

    /// Armed in the hand and laid face down only then, with no tripwire to take a photo of it: Vision's camera goes to the rear
    /// lens once the phone has lain so for three seconds, not before, and once. Lifted for good, it goes back to the front. Red:
    /// it stayed on the front lens all night, watching the table.
    func testAPhoneLaidFaceDownAfterGoingLiveGetsTheRearLens() {
        let clock = Clock()
        let phone = autoPhone(clock)
        arm(phone, clock, lying: Self.inTheHand)
        defer { phone.engine.disarm() }
        XCTAssertEqual(lens(phone, becomes: .front), .front, "a control: in the hand at go-live")
        let asked = phone.camera.engineWarmUpCalls   // every request, one that a later one replaced too
        lies(phone, clock, Self.inTheHand, for: 5)
        XCTAssertEqual(phone.camera.engineWarmUpCalls, asked, "it stays as it is: nothing to choose")
        lies(phone, clock, Self.faceDown, for: 3.7)   // face down by the average of a second after 0.9
        XCTAssertEqual(phone.camera.engineWarmUpCalls, asked, "not before it has lain so for three seconds")
        lies(phone, clock, Self.faceDown, for: 0.8)
        XCTAssertEqual(lens(phone, becomes: .rear), .rear, "laid face down")
        XCTAssertEqual(phone.camera.engineWarmUpCalls, asked + 1, "once")
        lies(phone, clock, Self.faceDown, for: 20)
        XCTAssertEqual(phone.camera.engineWarmUpCalls, asked + 1, "and then left alone")
        lies(phone, clock, Self.inTheHand, for: 4.5)
        XCTAssertEqual(lens(phone, becomes: .front), .front, "lifted for good")
    }

    /// full-8: a phone lying face down is lifted, a flood's photo is taken in the hand, and the phone is put back face down a
    /// moment later, with no photo after that. Vision's camera, left on the front lens by that photo, goes back to the rear one.
    /// Red: it stayed on the front lens.
    func testAPhonePutBackAfterAPhotoInTheHandGetsTheRearLensAgain() {
        let clock = Clock()
        let phone = autoPhone(clock)
        arm(phone, clock, lying: Self.faceDown)
        defer { phone.engine.disarm() }
        XCTAssertEqual(lens(phone, becomes: .rear), .rear, "a control: face down at go-live")
        lies(phone, clock, Self.faceDown, for: 5)   // it has lain so for a while
        lies(phone, clock, Self.inTheHand, for: 1)
        floodsPhoto(phone)
        XCTAssertEqual(lens(phone, becomes: .front), .front, "a control: the photo in the hand leaves the front lens")
        lies(phone, clock, Self.faceDown, for: 4.5)
        XCTAssertEqual(lens(phone, becomes: .rear), .rear)
    }

    /// A guard: a phone that is handled, turned over again and again and never still for three seconds, does not start the camera
    /// again each time: not once in half a minute.
    func testAPhoneBeingHandledDoesNotStartTheCameraAgainAndAgain() {
        let clock = Clock()
        let phone = autoPhone(clock)
        arm(phone, clock, lying: Self.faceDown)
        defer { phone.engine.disarm() }
        lies(phone, clock, Self.faceDown, for: 5)
        let asked = phone.camera.engineWarmUpCalls
        for _ in 0..<9 {
            lies(phone, clock, Self.inTheHand, for: 1.5)
            lies(phone, clock, Self.faceDown, for: 2)
        }
        XCTAssertEqual(phone.camera.engineWarmUpCalls, asked)
    }

    /// Vision at the change: the front lens's frames count for nothing once the camera is asked to change, the rear lens's first
    /// ones only re-anchor, so two views of a still room bring no trip, and a movement the rear lens sees then does. Red: the
    /// camera stayed on the front lens.
    func testVisionReAnchorsOnTheLensChosenAgain() throws {
        let clock = Clock()
        let phone = autoPhone(clock)
        // Before the arm: Vision's wait after the Calibrated card (ADR 0123) has to end by this clock, and by the real one it can lie far ahead, late in a long run.
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        vision.uptimeForTesting = { clock.now }
        arm(phone, clock, lying: Self.inTheHand)
        defer { phone.engine.disarm() }
        func see(_ view: VisionFrame, _ frames: Int) {
            for _ in 0..<frames {
                clock.now += 0.1
                phone.camera.onVisionFrame?(view, nil)
            }
        }
        func tripped() -> Bool {
            pump(until: { false }, timeout: 0.1)
            return phone.engine.state == .triggered || phone.store.events.contains { $0.triggeredSensors.contains(.vision) }
        }
        see(Views.frontCeiling, 5)
        phone.camera.holdNextWarmUp = true
        for _ in 0..<45 {   // its frames go on while the phone lies so: a gap of five seconds would re-anchor too
            see(Views.frontCeiling, 1)
            phone.engine.phonePosition.take(Self.faceDown)
        }
        XCTAssertTrue(pump(until: { phone.camera.heldWarmUps == 1 }, timeout: 2), "the change to the rear lens is asked for")
        see(Views.handAcross, 4)
        XCTAssertFalse(tripped(), "nothing counts during the change")
        phone.camera.releaseHeldWarmUp()
        XCTAssertTrue(pump(until: { phone.camera.visionLens == .rear }, timeout: 2), "on the rear lens")
        pump(until: { false }, timeout: 0.1)
        see(Views.rearRoom, 6)
        XCTAssertFalse(tripped(), "no trip on two views of a still room")
        see(Views.handAcross, 3)
        XCTAssertTrue(tripped(), "a movement the rear lens sees trips")
    }

    /// Guards: a camera kept cold is not started for it; one that a photo has is left to that photo's release, which chooses the
    /// lens itself; and after the disarm nothing is chosen.
    func testAColdCameraACaptureAndADisarmAreLeftAlone() {
        let clock = Clock()
        let cold = autoPhone(clock) { $0.cameraReadiness = .batterySaver }
        arm(cold, clock, lying: Self.inTheHand)
        var asked = cold.camera.engineWarmUpCalls
        lies(cold, clock, Self.faceDown, for: 5)
        XCTAssertEqual(cold.camera.engineWarmUpCalls, asked, "Battery saver keeps the camera cold")
        cold.engine.disarm()

        let busy = autoPhone(clock)
        arm(busy, clock, lying: Self.inTheHand)
        busy.camera.holdStills = true
        let before = busy.camera.stills.count
        Task { await busy.engine.captureCadenceForTesting(blackout: false) }
        XCTAssertTrue(pump(until: { busy.camera.stills.count > before }, timeout: 3), "a photo has the camera")
        asked = busy.camera.engineWarmUpCalls
        lies(busy, clock, Self.faceDown, for: 5)
        XCTAssertEqual(busy.camera.engineWarmUpCalls, asked, "nothing while it does")
        busy.camera.releaseStills()
        XCTAssertTrue(pump(until: { busy.camera.engineWarmUpAsks.last == .rear }, timeout: 3), "its release chooses")
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(busy.camera.engineWarmUpCalls, asked + 1, "once")
        busy.engine.disarm()
        asked = busy.camera.engineWarmUpCalls
        lies(busy, clock, Self.inTheHand, for: 5)
        XCTAssertEqual(busy.camera.engineWarmUpCalls, asked, "disarmed")
    }

    /// The readings stop for a while, as while Malinois is suspended, and the camera comes back in that moment on the lens iOS's
    /// orientation gives, the front under the rotation lock: once the readings have been back for three seconds the lens is chosen
    /// again, though the phone never turned. Red: it stayed on the front lens.
    func testAfterAGapInTheReadingsTheLensIsChosenAgain() {
        let clock = Clock()
        let phone = autoPhone(clock)
        arm(phone, clock, lying: Self.faceDown)
        defer { phone.engine.disarm() }
        lies(phone, clock, Self.faceDown, for: 5)
        XCTAssertEqual(lens(phone, becomes: .rear), .rear, "a control")
        phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        clock.now += 60
        phone.camera.onSessionEvent?(.interruptionEnded)
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(lens(phone, becomes: .front), .front, "a control: no reading, so iOS's orientation")
        lies(phone, clock, Self.faceDown, for: 4.5)
        XCTAssertEqual(lens(phone, becomes: .rear), .rear)
    }

    /// A knock in the last second before the armed session goes live, on a phone lying face down with the rotation lock off: that
    /// second's average says it does not lie so, and Vision's camera comes up on the front lens, where iOS's own orientation, 1.16's
    /// only answer, says face down. It goes to the rear lens once the phone has lain still for three seconds, with nothing else
    /// happening (Astra's look at 1.16.1, 1). Red: it stayed on the front lens, watching the table.
    func testAKnockJustBeforeGoingLiveIsPutRight() {
        let clock = Clock()
        let phone = autoPhone(clock)
        phone.engine.beginArming()
        lies(phone, clock, Self.inTheHand, for: 0.5)
        phone.engine.confirmGuidedAccessAndStartGrace()
        phone.engine.iOSSaysFaceDownForTesting = true   // no rotation lock
        for z in Array(repeating: Self.faceDown, count: 19) + [-2] {
            clock.now += 0.1
            phone.engine.phonePosition.take(z)
        }
        XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 5), "armed")
        defer { phone.engine.disarm() }
        pump(until: { phone.camera.engineWarmUpAsks.count == 2 }, timeout: 3)
        XCTAssertEqual(phone.camera.engineWarmUpAsks, [.front, .front], "a control: at the ARM tap, and at go-live by the knock")
        let asked = phone.camera.engineWarmUpCalls
        lies(phone, clock, Self.faceDown, for: 4.5)
        XCTAssertEqual(lens(phone, becomes: .rear), .rear)
        XCTAssertEqual(phone.camera.engineWarmUpCalls, asked + 1, "once")
        XCTAssertFalse(phone.store.events.contains { !$0.isStateChange }, "with no trip")
    }

    /// The camera asked onto the front lens and slow to start, as after another app had it: the lens it last ran is still the rear one
    /// when the phone has lain face down for three seconds. The rear lens is asked for all the same, and the front lens's start, late,
    /// counts for nothing. Red: it ended on the front lens.
    func testALensAskedForAndNotYetRunningIsReplacedToo() {
        let clock = Clock()
        let phone = autoPhone(clock)
        arm(phone, clock, lying: Self.faceDown)
        defer { phone.engine.disarm() }
        lies(phone, clock, Self.faceDown, for: 5)
        XCTAssertEqual(phone.camera.visionLens, .rear, "a control")
        phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        clock.now += 60
        phone.camera.holdNextWarmUp = true
        phone.camera.onSessionEvent?(.interruptionEnded)   // no reading, so iOS's orientation: the front
        XCTAssertTrue(pump(until: { phone.camera.heldWarmUps == 1 }, timeout: 3), "a control: the front lens's start is held")
        let asked = phone.camera.engineWarmUpAsks.count, dropped = phone.camera.droppedWarmUps
        lies(phone, clock, Self.faceDown, for: 4.5)
        XCTAssertTrue(pump(until: { phone.camera.engineWarmUpAsks.count == asked + 1 }, timeout: 3), "a new request, the front's still held")
        phone.camera.releaseHeldWarmUp()
        XCTAssertTrue(pump(until: { phone.camera.droppedWarmUps == dropped + 1 }, timeout: 3), "the front lens's start counts for nothing")
        pump(until: { false }, timeout: 0.3)
        XCTAssertEqual(phone.camera.visionLens, .rear)
        XCTAssertEqual(lens(phone, becomes: .rear), .rear)
    }

    /// Every turn is told once the phone has lain so for three seconds, whatever the angles it turns from and to: also where the
    /// average passes the limit as an old reading runs out, and not as a new one comes. Red for some of the angles: the turn went
    /// unseen, and the lens stayed as it was (found by trying these tests, 2026-12-22).
    func testATurnBetweenAnyTwoAnglesIsTold() {
        for faceDown in [1.0, 0.95, 0.9, 0.85] {
            for other in [-1.0, -0.7, -0.5, -0.2, 0, 0.3, 0.5, 0.7, 0.75] {
                let clock = Clock(), position = PhonePosition(), what = "from \(other) to \(faceDown)"
                position.managerForTesting = FakeMotion()
                position.uptimeForTesting = { clock.now }
                var told: [Bool?] = []
                position.onSettled = { [weak position] in told.append(position?.isFaceDown) }
                position.start()
                for z in [other, faceDown, other, faceDown] {
                    for _ in 0..<45 {
                        clock.now += 0.1
                        position.take(z)
                    }
                }
                XCTAssertEqual(told, [false, true, false, true], what)
                position.stop()
            }
        }
    }

    /// A lens asked for between two readings is the last reading's: a knock among the readings of a phone lying face down does not turn
    /// it over for a moment, as the oldest of them runs out before the next one comes. The phone was settled before, so nothing would
    /// put the lens right (Astra's second look at 1.16.1, 1). Red: the front lens, watching the table, with every reading saying face
    /// down.
    func testALensAskedForBetweenTwoReadingsIsTheLastOnes() {
        let clock = Clock()
        let phone = autoPhone(clock)
        phone.engine.beginArming()
        lies(phone, clock, Self.inTheHand, for: 0.5)
        phone.engine.confirmGuidedAccessAndStartGrace()
        for z in Array(repeating: Self.faceDown, count: 50) + [-0.9] {
            clock.now += 0.1
            phone.engine.phonePosition.take(z)
        }
        XCTAssertEqual(phone.engine.phonePosition.isFaceDown, true, "a control: the knock alone changes nothing")
        clock.now += 0.11   // the next reading a hundredth late
        XCTAssertEqual(phone.engine.phonePosition.isFaceDown, true, "nor does the oldest reading's end")
        XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 5), "armed")
        defer { phone.engine.disarm() }
        XCTAssertEqual(lens(phone, becomes: .rear), .rear, "at go-live")
        lies(phone, clock, Self.faceDown, for: 4.5)
        XCTAssertEqual(lens(phone, becomes: .rear), .rear, "and from then on")
    }

    /// Back on screen, as after a lock, how the phone lies is read afresh: iOS is asked for its readings again, since Apple's pages do
    /// not say that they go on after a sleep, and what was read before is not how the phone lies now, though less than a second old by
    /// the clock. The lens is chosen again once the new readings have been there for three seconds (Mythos's look at 1.16.1, 1 and 2).
    /// Red: nothing was asked again, and the old readings counted.
    func testBackOnScreenThePositionIsReadAfresh() {
        let clock = Clock(), motion = FakeMotion()
        let phone = autoPhone(clock)
        phone.engine.phonePosition.managerForTesting = motion
        arm(phone, clock, lying: Self.faceDown)
        defer { phone.engine.disarm() }
        lies(phone, clock, Self.faceDown, for: 5)
        XCTAssertEqual(motion.starts, 1, "a control: from the ARM tap")
        XCTAssertEqual(lens(phone, becomes: .rear), .rear, "a control")
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(false)
        clock.now += 0.5
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(motion.starts, 2, "asked for again")
        XCTAssertEqual(motion.stops, 1, "in place of the first")
        XCTAssertTrue(phone.engine.phonePosition.isRunning)
        XCTAssertNil(phone.engine.phonePosition.isFaceDown, "nothing from before counts")
        lies(phone, clock, Self.inTheHand, for: 4.5)
        XCTAssertEqual(lens(phone, becomes: .front), .front, "and the lens follows the new readings")
        phone.engine.disarm()
        XCTAssertEqual(motion.stops, 2, "the disarm ends it")
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(motion.starts, 2, "and a return after that starts nothing")
    }

    /// iOS's own readings, by the way they come in: each one counts, ten asked for a second; none that was still on its way from before
    /// a return to the screen, or from an armed session that has ended, counts in the next. Red: those counted.
    func testAReadingStillOnItsWayFromBeforeDoesNotCount() throws {
        let clock = Clock(), motion = FakeMotion()
        let phone = autoPhone(clock)
        phone.engine.iOSSaysFaceDownForTesting = false
        let position = phone.engine.phonePosition
        position.managerForTesting = motion
        phone.engine.beginArming()
        defer { phone.engine.disarm() }
        let first = try XCTUnwrap(motion.deliver, "a control: readings are asked for")
        XCTAssertEqual(motion.accelerometerUpdateInterval, 0.1, accuracy: 0.001)
        first(Reading(Self.faceDown), nil)
        XCTAssertTrue(pump(until: { position.isFaceDown == true }, timeout: 2), "a control: a reading counts")
        phone.engine.handleScenePhase(true)
        let second = try XCTUnwrap(motion.deliver)
        first(Reading(Self.faceDown), nil)
        pump(until: { false }, timeout: 0.2)
        XCTAssertNil(position.isFaceDown, "one from before the return")
        second(Reading(Self.inTheHand), nil)
        XCTAssertTrue(pump(until: { position.isFaceDown == false }, timeout: 2), "a new one counts")
        phone.engine.cancelArming()
        phone.engine.beginArming()
        second(Reading(Self.faceDown), nil)
        pump(until: { false }, timeout: 0.2)
        XCTAssertNil(position.isFaceDown, "one from the armed session before")
    }

    /// The lens chosen again while Test Sensors learns the room: the calibration starts over, so that it knows the new lens's view alone.
    /// The still room then brings no trip and a movement does. Red: both lenses' views were learned as one, and the still room
    /// tripped (the fresh look at 1.16.1's change, 1).
    func testALensChangedDuringACalibrationStartsItAfresh() {
        let vision = VisionMonitor(), clock = Clock()
        vision.uptimeForTesting = { clock.now }
        var trips = 0
        vision.onTrip = { _ in trips += 1 }
        func see(_ view: VisionFrame, _ frames: Int) {
            for _ in 0..<frames {
                clock.now += 0.1
                vision.ingest(view)
            }
        }
        vision.beginCalibration()
        see(Views.frontCeiling, 5)
        vision.pauseForLensChange()
        see(Views.handAcross, 2)
        vision.endLensPause()
        see(Views.rearRoom, 5)
        vision.endCalibration()
        vision.start()
        see(Views.rearRoom, 4)
        XCTAssertEqual(trips, 0, "the still room")
        see(Views.handAcross, 3)
        XCTAssertEqual(trips, 1, "a movement")
    }

    /// Test Sensors shows what an armed session would do: laid face down while it is open, Vision's row watches through the rear
    /// lens. Red: the front.
    func testTestSensorsChoosesTheLensAgainToo() {
        let clock = Clock()
        let phone = autoPhone(clock)
        phone.engine.chargingForTesting = true
        phone.engine.startDryRun()
        defer { phone.engine.stopDryRun() }
        XCTAssertTrue(pump(until: { phone.camera.engineWarmUpAsks.last == .front }, timeout: 3), "a control: opened in the hand")
        lies(phone, clock, Self.inTheHand, for: 1)
        lies(phone, clock, Self.faceDown, for: 4.5)
        XCTAssertEqual(lens(phone, becomes: .rear), .rear)
    }
}
