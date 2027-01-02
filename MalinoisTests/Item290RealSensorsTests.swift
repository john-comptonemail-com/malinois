//
//  Item290RealSensorsTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the gaps of the tests' audit of 2026-12-22 (docs/verification/1.17-test-gaps.md): what Motion and Sound ask of iOS, and
//  what they do with its answers. The Simulator has no motion sensor, and Malinois has no permission for the microphone there, so until
//  now no test got as far. Here a test answers in iOS's place, at iOS's own methods, as Item290SmallFixesTests hears the charger's
//  switch: no reading and no sound is real, iOS never gets to ask for the microphone, and its own methods are back after each test,
//  whatever happened in it. Where a stand-in doesn't work on some iOS, a check that names it fails. Coverage of code that is there:
//  green before and after, red under the breakages of docs/design/1.17/test-gaps/undo_290gaps.py.
//

import AVFoundation
import CoreMotion
import Synchronization
import XCTest
@testable import Malinois

/// iOS's own methods that a test answers for now.
@MainActor
enum IOSMethods {
    private static var exchanged: [(method: Method, iOSs: IMP, ours: IMP)] = []

    /// `ours` answers for `type`'s method `name` from now on. It is a block that takes the object first and then what Apple's header
    /// says, in those types, made with `imp_implementationWithBlock` where the block's type is written out.
    static func exchange(_ name: String, of type: AnyClass, for ours: IMP, by standIn: String) throws {
        let method = try XCTUnwrap(class_getInstanceMethod(type, NSSelectorFromString(name)), "\(standIn): \(type) has no \(name)")
        exchanged.append((method: method, iOSs: method_setImplementation(method, ours), ours: ours))
    }

    /// An object of a class of iOS's that only iOS makes objects of. It is empty: ask it nothing that isn't answered in its place. And it
    /// is never let go, since iOS would then take apart what it never put together.
    nonisolated static func made<Thing: NSObject>(_ type: Thing.Type) throws -> Thing {
        let thing = try XCTUnwrap(class_createInstance(type, 0) as? Thing, "no \(type) can be made")
        _ = Unmanaged.passRetained(thing)
        return thing
    }

    /// iOS's own back in their places. For `tearDown`, once the engines are disarmed: until then a tripwire may still ask.
    static func putBack() {
        for (method, iOSs, ours) in exchanged.reversed() {
            method_setImplementation(method, iOSs)
            imp_removeBlock(ours)
        }
        exchanged = []
    }
}

/// CoreMotion with a motion sensor: a reading goes to whoever asked for them last and has not stopped them since, as a phone's do.
@MainActor
final class DeviceMotionStandIn {
    /// How often readings were asked for.
    var starts: Int { asked.count }
    /// Whoever asked, one after the other: a reading that was on its way as they were stopped is still taken.
    private var asked: [CMDeviceMotionHandler] = []
    private var deliver: CMDeviceMotionHandler?

    init() throws {
        let manager: AnyClass = type(of: MotionMonitor.manager), name = "DeviceMotionStandIn"
        let isThere: @convention(block) (CMMotionManager) -> Bool = { _ in true }
        let start: @convention(block) (CMMotionManager, OperationQueue, @escaping CMDeviceMotionHandler) -> Void = { _, _, handler in
            self.asked.append(handler)
            self.deliver = handler
        }
        let stop: @convention(block) (CMMotionManager) -> Void = { _ in self.deliver = nil }
        try IOSMethods.exchange("isDeviceMotionAvailable", of: manager, for: imp_implementationWithBlock(isThere), by: name)
        try IOSMethods.exchange("startDeviceMotionUpdatesToQueue:withHandler:", of: manager,
                                for: imp_implementationWithBlock(start), by: name)
        try IOSMethods.exchange("stopDeviceMotionUpdates", of: manager, for: imp_implementationWithBlock(stop), by: name)
    }

    /// One reading, of a phone that lies still in this pose.
    func read(gravity: CMAcceleration) { deliver?(Reading(gravity), nil) }

    /// One for the request `n`, counted from 0, that the main actor takes only now, whatever has been asked for or stopped since.
    func readLate(_ n: Int, gravity: CMAcceleration = CMAcceleration(x: 0, y: 0, z: -1)) { asked[n](Reading(gravity), nil) }

    private final class Reading: CMDeviceMotion {
        private let pose: CMAcceleration
        init(_ pose: CMAcceleration) {
            self.pose = pose
            super.init()
        }
        required init?(coder: NSCoder) { nil }
        override var gravity: CMAcceleration { pose }
        override var userAcceleration: CMAcceleration { CMAcceleration(x: 0, y: 0, z: 0) }
    }
}

/// iOS's answers about the microphone: whether Malinois may use it, whether a recorder starts and goes on, and the level it hears. The
/// app's recorder itself is a real one, which never gets to record; the phone's audio is left as it is.
@MainActor
final class MicrophoneStandIn {
    var permission: AVAudioApplication.recordPermission = .granted
    /// Whether a recorder starts when it is told to.
    var starts = true
    /// Whether the recorder records now: false once iOS has taken the microphone, until one is started again.
    var recording = false
    var level: Float = -50
    /// How often a recorder was told to record: what makes iOS ask, where it was never asked.
    var asks = 0
    /// The microphones that iOS offers: the iPhone's own, and one that somebody plugged in.
    let own: AVAudioSessionPortDescription, headsets: AVAudioSessionPortDescription
    /// Those that Malinois asked iOS for, in order.
    private(set) var askedFor: [AVAudioSessionPortDescription] = []

    init() throws {
        own = try IOSMethods.made(AVAudioSessionPortDescription.self)
        headsets = try IOSMethods.made(AVAudioSessionPortDescription.self)
        let mayRecord: @convention(block) (AVAudioApplication) -> Int = { _ in self.permission.rawValue }
        let record: @convention(block) (AVAudioRecorder) -> Bool = { _ in
            self.asks += 1
            self.recording = self.starts
            return self.starts
        }
        let isRecording: @convention(block) (AVAudioRecorder) -> Bool = { _ in self.recording }
        let averagePower: @convention(block) (AVAudioRecorder, UInt) -> Float = { _, _ in self.level }
        // The audio session's two, from any thread: they do nothing, and say that it went well.
        typealias SetCategory = @convention(block) @Sendable (AVAudioSession, NSString, NSString, UInt, UnsafeMutableRawPointer?) -> Bool
        typealias SetActive = @convention(block) @Sendable (AVAudioSession, Bool, UInt, UnsafeMutableRawPointer?) -> Bool
        let setCategory: SetCategory = { _, _, _, _, _ in true }
        let setActive: SetActive = { _, _, _, _ in true }
        let name = "MicrophoneStandIn", recorder: AnyClass = AVAudioRecorder.self
        let application: AnyClass = type(of: AVAudioApplication.shared), session: AnyClass = type(of: AVAudioSession.sharedInstance())
        try IOSMethods.exchange("recordPermission", of: application, for: imp_implementationWithBlock(mayRecord), by: name)
        try IOSMethods.exchange("record", of: recorder, for: imp_implementationWithBlock(record), by: name)
        try IOSMethods.exchange("isRecording", of: recorder, for: imp_implementationWithBlock(isRecording), by: name)
        try IOSMethods.exchange("averagePowerForChannel:", of: recorder, for: imp_implementationWithBlock(averagePower), by: name)
        try IOSMethods.exchange("setCategory:mode:options:error:", of: session, for: imp_implementationWithBlock(setCategory), by: name)
        try IOSMethods.exchange("setActive:withOptions:error:", of: session, for: imp_implementationWithBlock(setActive), by: name)
        // And the choice of the microphone, asked for on the main thread alone.
        let offered: @convention(block) (AVAudioSession) -> NSArray = { _ in [self.headsets, self.own] }
        let choose: @convention(block) (AVAudioSession, AVAudioSessionPortDescription?, UnsafeMutableRawPointer?) -> Bool = { _, port, _ in
            if let port { self.askedFor.append(port) }
            return true
        }
        let kind: @convention(block) (AVAudioSessionPortDescription) -> NSString = { port in
            (port === self.own ? AVAudioSession.Port.builtInMic : .headsetMic).rawValue as NSString
        }
        try IOSMethods.exchange("availableInputs", of: session, for: imp_implementationWithBlock(offered), by: name)
        try IOSMethods.exchange("setPreferredInput:error:", of: session, for: imp_implementationWithBlock(choose), by: name)
        try IOSMethods.exchange("portType", of: AVAudioSessionPortDescription.self, for: imp_implementationWithBlock(kind), by: name)
    }
}

/// A phone with a camera and a microphone, as far as the setup of one camera and any setup's start go: iOS allows both and gives them out,
/// the setup takes them in, and a start leaves the setup as the test says. Nothing runs, and nothing is recorded. The app's own setups are
/// real ones, which work on a queue of their own, so this answers on any thread.
final class CameraStandIn: Sendable {
    enum Part: Sendable { case camera, microphone }

    private struct State {
        var attached: [Part] = []
        var calls: [String] = []
        var startLeaves = CameraWarmState.running
        var running: Set<ObjectIdentifier> = []
        var interrupted: Set<ObjectIdentifier> = []
    }
    private let state = Mutex(State())
    // Made once and never changed.
    nonisolated(unsafe) private let camera: AVCaptureDevice
    nonisolated(unsafe) private let microphone: AVCaptureDevice
    nonisolated(unsafe) private let cameraInput: AVCaptureDeviceInput
    nonisolated(unsafe) private let microphoneInput: AVCaptureDeviceInput

    /// What the one camera's setup holds now.
    var attached: [Part] { state.withLock { $0.attached } }
    /// The starts and stops of any setup, in order.
    var calls: [String] { state.withLock { $0.calls } }
    func forgetCalls() { state.withLock { $0.calls = [] } }
    /// What the next starts leave: a setup that runs, one that iOS has interrupted, or one that never came up.
    func leave(_ outcome: CameraWarmState) { state.withLock { $0.startLeaves = outcome } }

    @MainActor
    init() throws {
        camera = try IOSMethods.made(AVCaptureDevice.self)
        microphone = try IOSMethods.made(AVCaptureDevice.self)
        cameraInput = try IOSMethods.made(AVCaptureDeviceInput.self)
        microphoneInput = try IOSMethods.made(AVCaptureDeviceInput.self)
        try giveOut()
        try takeIn()
        try startAndStop()
    }

    /// The camera, the microphone, and leave to use them.
    @MainActor
    private func giveOut() throws {
        let allowed: @convention(block) @Sendable (AnyClass, NSString) -> Int = { _, _ in AVAuthorizationStatus.authorized.rawValue }
        let aCamera: @convention(block) @Sendable (AnyClass, NSString, NSString?, Int) -> AVCaptureDevice? = { _, _, _, _ in self.camera }
        let aMicrophone: @convention(block) @Sendable (AnyClass, NSString) -> AVCaptureDevice? = { _, _ in self.microphone }
        let gives: @convention(block) @Sendable (AVCaptureDevice, NSString) -> Bool = { device, media in
            (device === self.microphone ? AVMediaType.audio : .video).rawValue == media as String
        }
        let name = "CameraStandIn", device: AnyClass = AVCaptureDevice.self
        let devices: AnyClass = try XCTUnwrap(object_getClass(AVCaptureDevice.self), "\(name): no class of its own")   // for its class's methods
        try IOSMethods.exchange("authorizationStatusForMediaType:", of: devices, for: imp_implementationWithBlock(allowed), by: name)
        try IOSMethods.exchange("defaultDeviceWithDeviceType:mediaType:position:", of: devices,
                                for: imp_implementationWithBlock(aCamera), by: name)
        try IOSMethods.exchange("defaultDeviceWithMediaType:", of: devices, for: imp_implementationWithBlock(aMicrophone), by: name)
        try IOSMethods.exchange("hasMediaType:", of: device, for: imp_implementationWithBlock(gives), by: name)
    }

    /// The one camera's setup takes in its camera and its microphone. What it would record with is taken in too, and forgotten.
    @MainActor
    private func takeIn() throws {
        // The input made here answers for the one the app has iOS make, and is given to it to let go of, as iOS's own would be.
        typealias Make = @convention(block) @Sendable (AVCaptureDeviceInput, AVCaptureDevice, UnsafeMutableRawPointer?) -> AVCaptureDeviceInput?
        let make: Make = { _, device, _ in
            let input = device === self.microphone ? self.microphoneInput : self.cameraInput
            _ = Unmanaged.passRetained(input)
            return input
        }
        let itsDevice: @convention(block) @Sendable (AVCaptureDeviceInput) -> AVCaptureDevice = { input in
            input === self.microphoneInput ? self.microphone : self.camera
        }
        let inputs: @convention(block) @Sendable (AVCaptureSession) -> NSArray = { _ in
            self.attached.map { $0 == .microphone ? self.microphoneInput : self.cameraInput } as NSArray
        }
        let room: @convention(block) @Sendable (AVCaptureSession, AnyObject) -> Bool = { _, _ in true }
        let add: @convention(block) @Sendable (AVCaptureSession, AVCaptureInput) -> Void = { _, input in
            let part = input === self.microphoneInput ? Part.microphone : .camera
            self.state.withLock { $0.attached.append(part) }
        }
        let remove: @convention(block) @Sendable (AVCaptureSession, AVCaptureInput) -> Void = { _, input in
            let part = input === self.microphoneInput ? Part.microphone : .camera
            self.state.withLock { $0.attached.removeAll { $0 == part } }
        }
        let addOutput: @convention(block) @Sendable (AVCaptureSession, AVCaptureOutput) -> Void = { _, _ in }
        let name = "CameraStandIn", input: AnyClass = AVCaptureDeviceInput.self, session: AnyClass = AVCaptureSession.self
        try IOSMethods.exchange("initWithDevice:error:", of: input, for: imp_implementationWithBlock(make), by: name)
        try IOSMethods.exchange("device", of: input, for: imp_implementationWithBlock(itsDevice), by: name)
        try IOSMethods.exchange("inputs", of: session, for: imp_implementationWithBlock(inputs), by: name)
        try IOSMethods.exchange("canAddInput:", of: session, for: imp_implementationWithBlock(room), by: name)
        try IOSMethods.exchange("addInput:", of: session, for: imp_implementationWithBlock(add), by: name)
        try IOSMethods.exchange("removeInput:", of: session, for: imp_implementationWithBlock(remove), by: name)
        try IOSMethods.exchange("canAddOutput:", of: session, for: imp_implementationWithBlock(room), by: name)
        try IOSMethods.exchange("addOutput:", of: session, for: imp_implementationWithBlock(addOutput), by: name)
    }

    /// Either setup's start and stop, and what each says of itself.
    @MainActor
    private func startAndStop() throws {
        let isRunning: @convention(block) @Sendable (AVCaptureSession) -> Bool = { session in
            let id = ObjectIdentifier(session)
            return self.state.withLock { $0.running.contains(id) }
        }
        let isInterrupted: @convention(block) @Sendable (AVCaptureSession) -> Bool = { session in
            let id = ObjectIdentifier(session)
            return self.state.withLock { $0.interrupted.contains(id) }
        }
        let start: @convention(block) @Sendable (AVCaptureSession) -> Void = { session in
            let id = ObjectIdentifier(session)
            self.state.withLock {
                $0.calls.append("start")
                if $0.startLeaves == .running { $0.running.insert(id) }
                if $0.startLeaves == .interrupted { $0.interrupted.insert(id) }
            }
        }
        let stop: @convention(block) @Sendable (AVCaptureSession) -> Void = { session in
            let id = ObjectIdentifier(session)
            self.state.withLock {
                $0.calls.append("stop")
                $0.running.remove(id)
                $0.interrupted.remove(id)
            }
        }
        let setups: [AnyClass] = [AVCaptureSession.self, AVCaptureMultiCamSession.self]   // the second may have methods of its own
        for setup in setups {
            try IOSMethods.exchange("isRunning", of: setup, for: imp_implementationWithBlock(isRunning), by: "CameraStandIn")
            try IOSMethods.exchange("isInterrupted", of: setup, for: imp_implementationWithBlock(isInterrupted), by: "CameraStandIn")
            try IOSMethods.exchange("startRunning", of: setup, for: imp_implementationWithBlock(start), by: "CameraStandIn")
            try IOSMethods.exchange("stopRunning", of: setup, for: imp_implementationWithBlock(stop), by: "CameraStandIn")
        }
    }
}

@MainActor
final class Item290RealSensorsTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290RealSensors")
    }

    override func tearDown() {
        TestIsolation.tearDown()   // disarms the engines, with the stand-ins still in place
        MainActor.assumeIsolated { IOSMethods.putBack() }
        super.tearDown()
    }

    @discardableResult
    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    /// A phone in Stealth with this tripwire, no camera, and a calibration long enough for several of the microphone's readings.
    private func phone(_ tripwire: SensorType) -> Item265ArmingPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 0.5
        return Item265ArmingRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, tripwire]
            $0.responseMode = .stealth
            $0.jammingResponse = false
        }
    }

    private func incidents(_ phone: Item265ArmingPhone, _ tripwire: SensorType) -> Int {
        phone.store.events.filter { !$0.isStateChange && $0.triggeredSensors == [tripwire] }.count
    }

    // MARK: - Motion

    /// iOS stops giving an armed phone its motion readings. Malinois finds that out by itself, says so in the log and asks for them
    /// again, and somebody who then picks the phone up is an event. Were nobody looking, or were they not asked for again, Motion would
    /// be deaf until the disarm, in the second case with an entry that says it "was restarted" (BACKLOG 290, the audit's 79 and 83).
    func testMotionWhoseReadingsStopIsStartedAgainAndHearsAgain() throws {
        let sensor = try DeviceMotionStandIn()
        let phone = phone(.motion)
        let motion = try XCTUnwrap(phone.engine.motionMonitorForTesting)
        var uptime: TimeInterval = 1_000
        motion.uptimeForTesting = { uptime }
        phone.engine.outageClockForTesting = { uptime }
        motion.calibrationReadingsForTesting = Array(repeating: 0.004, count: 30)   // learned lying on its back
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        sensor.read(gravity: CMAcceleration(x: 0, y: 0, z: -1))
        XCTAssertTrue(pump(until: { motion.recentTrace().count == 1 }, timeout: 2),
                      "DeviceMotionStandIn: its reading doesn't reach Motion, asked for \(sensor.starts) times - a control")
        let starts = sensor.starts
        uptime += MotionMonitor.stallThreshold + 2
        XCTAssertTrue(pump(until: { phone.store.events.contains { $0.stateChange == "motionStalled" } }, timeout: 5),
                      "found by Motion's own look, which comes every second and a half")
        XCTAssertEqual(sensor.starts, starts + 1, "asked for again")
        sensor.read(gravity: CMAcceleration(x: 0, y: 1, z: 0))   // stood upright
        XCTAssertTrue(pump(until: { incidents(phone, .motion) == 1 }, timeout: 3), "somebody picks it up: \(incidents(phone, .motion))")
    }

    /// The readings stop and are asked for again, and one of the old request is taken only now, as on a busy iPhone. Motion is not back for that, and the log
    /// doesn't say so; but it was measured, so somebody who picks the phone up in it is an event. The first one of the new request ends the outage. Red: the late one
    /// did.
    func testALateReadingDoesNotSayThatMotionIsBack() throws {
        let sensor = try DeviceMotionStandIn()
        let phone = phone(.motion)
        let motion = try XCTUnwrap(phone.engine.motionMonitorForTesting)
        var uptime: TimeInterval = 1_000
        motion.uptimeForTesting = { uptime }
        phone.engine.outageClockForTesting = { uptime }
        motion.calibrationReadingsForTesting = Array(repeating: 0.004, count: 30)
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        sensor.read(gravity: CMAcceleration(x: 0, y: 0, z: -1))
        XCTAssertTrue(pump(until: { motion.recentTrace().count == 1 }, timeout: 2), "a control: the watch reads")
        let old = sensor.starts - 1
        uptime += MotionMonitor.stallThreshold + 2
        XCTAssertTrue(pump(until: { phone.store.events.contains { $0.stateChange == "motionStalled" } }, timeout: 5), "a control: the stop is found")
        let isBack = { phone.store.events.contains { $0.sensorSummary.hasPrefix("Motion tripwire working again") } }
        sensor.readLate(old)
        pump(until: { false }, timeout: 0.3)
        XCTAssertFalse(isBack(), "nothing has come of the new request yet")
        sensor.readLate(old, gravity: CMAcceleration(x: 0, y: 1, z: 0))   // stood upright
        XCTAssertTrue(pump(until: { incidents(phone, .motion) == 1 }, timeout: 3), "a late reading is evidence all the same")
        XCTAssertFalse(isBack(), "and still says nothing of the new request")
        sensor.read(gravity: CMAcceleration(x: 0, y: 1, z: 0))
        XCTAssertTrue(pump(until: isBack, timeout: 3), "its first one")
    }

    /// Recalibrate in Test sensors, and a reading of the test before is taken during the new countdown: it counts for nothing and lights no row. Red: one more on
    /// the count, and a flash.
    func testALateReadingAfterRecalibrateCountsNothing() throws {
        let sensor = try DeviceMotionStandIn()
        let phone = phone(.motion)
        let motion = try XCTUnwrap(phone.engine.motionMonitorForTesting)
        motion.calibrationReadingsForTesting = Array(repeating: 0.004, count: 30)
        phone.engine.startDryRun()
        defer { phone.engine.stopDryRun() }
        XCTAssertTrue(pump(until: { phone.engine.lastCalibration != nil }, timeout: 8), "a control: the test watches")
        let old = sensor.starts - 1
        sensor.read(gravity: CMAcceleration(x: 0, y: 1, z: 0))
        XCTAssertTrue(pump(until: { phone.engine.dryRunCounts[.motion] == 1 }, timeout: 2), "a control: it trips")
        phone.engine.recalibrateDryRun()
        sensor.readLate(old, gravity: CMAcceleration(x: 0, y: 1, z: 0))
        pump(until: { false }, timeout: 0.3)
        XCTAssertNotNil(phone.engine.dryRunCountdown, "a control: the countdown runs")
        XCTAssertEqual(phone.engine.dryRunCounts[.motion], 1)
        XCTAssertNil(phone.engine.dryRunTrips[.motion], "no flash")
        XCTAssertEqual(motion.recentTrace(), [], "and nothing for a graph")
    }

    // MARK: - Sound

    /// Sound is on and iOS was never asked for the microphone. Arming must not make iOS ask: under Guided Access the question is
    /// blocked and can count as a refusal, and on a phone left alone anybody could refuse it, and Sound then can't listen. Telling a
    /// recorder to record is what makes iOS ask, so Sound tells none until the microphone is allowed (BACKLOG 290, the audit's 69).
    func testSoundAsksNothingWhereTheMicrophoneWasNeverAskedAbout() throws {
        let microphone = try MicrophoneStandIn()
        let allowed = phone(.audio)
        Item265ArmingRig.arm(allowed)
        allowed.engine.disarm()
        XCTAssertGreaterThan(microphone.asks, 0, "MicrophoneStandIn: Sound started no recorder with the microphone allowed - a control")
        microphone.permission = .undetermined
        microphone.asks = 0
        let neverAsked = phone(.audio)
        Item265ArmingRig.arm(neverAsked)
        neverAsked.engine.disarm()
        XCTAssertEqual(microphone.asks, 0, "iOS would have asked")
    }

    /// The microphone is allowed and doesn't start as the phone is armed. The "Calibrated" card says that it is unavailable, and not by
    /// a missing permission, so the owner doesn't look for the cause in the wrong place or take Sound to be listening (BACKLOG 290, the
    /// audit's 70).
    func testAMicrophoneThatDoesNotStartIsUnavailable() throws {
        let microphone = try MicrophoneStandIn()
        for (starts, quality, detail) in [(true, "Quiet", "ambient -50 dBFS"),
                                          (false, "Microphone unavailable", "allowed, but didn't start")] {
            microphone.starts = starts
            let phone = phone(.audio)
            Item265ArmingRig.arm(phone)
            defer { phone.engine.disarm() }
            let what = starts ? "MicrophoneStandIn: a recorder that starts and hears -50 - a control" : "one that doesn't start"
            XCTAssertEqual(phone.engine.lastCalibration?.audioQuality, quality, what)
            XCTAssertEqual(phone.engine.lastCalibration?.audioDetail, detail, what)
        }
    }

    /// A call, Siri or another app takes the microphone from an armed phone. Sound starts it again by itself and hears again: a loud
    /// noise after that is an event. Were it not started again, Sound would hear nothing from the first call on (BACKLOG 290, the
    /// audit's 72).
    func testSoundHearsAgainAfterTheMicrophoneWasTaken() throws {
        let microphone = try MicrophoneStandIn()
        let phone = phone(.audio)
        Item265ArmingRig.arm(phone)
        defer { phone.engine.disarm() }
        XCTAssertEqual(phone.engine.lastCalibration?.audioQuality, "Quiet", "MicrophoneStandIn: Sound heard the room - a control")
        let asks = microphone.asks
        microphone.recording = false
        XCTAssertTrue(pump(until: { microphone.asks > asks }, timeout: 4), "started again")
        microphone.level = -10
        XCTAssertTrue(pump(until: { incidents(phone, .audio) > 0 }, timeout: 4), "and it hears")
        microphone.level = -50
    }

    /// Somebody plugs a headset with a microphone, or an adapter that gives silence, into an armed phone: iOS then listens through that one, and Sound would no
    /// longer hear the room. Sound asks for the iPhone's own microphone as it begins, and again when a device is connected while it listens. Not for another
    /// change of the sound's way, which its own request brings about, and not once it is disarmed. Whether iOS keeps to it, only a phone shows. Red: it never
    /// asked.
    func testSoundAsksForTheIPhonesOwnMicrophone() throws {
        let microphone = try MicrophoneStandIn()
        let phone = phone(.audio)
        Item265ArmingRig.arm(phone)
        XCTAssertEqual(phone.engine.lastCalibration?.audioQuality, "Quiet", "MicrophoneStandIn: Sound heard the room - a control")
        let first = microphone.askedFor
        XCTAssertFalse(first.isEmpty, "as it began")
        IOSNotice.newAudioOutput()
        XCTAssertTrue(pump(until: { microphone.askedFor.count > first.count }, timeout: 2), "as something was plugged in")
        let asked = microphone.askedFor
        XCTAssertTrue(asked.allSatisfy { $0 === microphone.own }, "for the iPhone's own, each time")
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(),
                                        userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.override.rawValue])
        _ = pump(until: { microphone.askedFor.count > asked.count }, timeout: 0.5)
        XCTAssertEqual(microphone.askedFor.count, asked.count, "another change of the sound's way")
        phone.engine.disarm()
        IOSNotice.newAudioOutput()
        _ = pump(until: { microphone.askedFor.count > asked.count }, timeout: 0.5)
        XCTAssertEqual(microphone.askedFor.count, asked.count, "disarmed")
    }

    // MARK: - The clocks

    /// Somebody sets the phone's time back while it is armed. No tripwire's waits may hang on that: a dead microphone or motion sensor
    /// would be neither started again nor told of until the old time comes round, and Vision would watch nothing until then. So none of
    /// the three reads the calendar's clock, whose count of seconds is in the hundreds of millions. Each notes a time here with no clock
    /// of the test's own (BACKLOG 290, the audit's 71, 78 and 95).
    func testNoTripwireTimesOnTheCalendarClock() throws {
        /// What `monitor` has noted in its field `name`.
        func noted(_ name: String, by monitor: Any) throws -> Any {
            try XCTUnwrap(Mirror(reflecting: monitor).children.first { $0.label == name }?.value, "no field \(name)")
        }
        let motion = MotionMonitor()
        motion.sampleForTesting(gravity: (0, 0, -1), at: Date())
        let sampled = try XCTUnwrap(noted("lastSampleAt", by: motion) as? TimeInterval, "Motion noted no time")
        XCTAssertEqual(sampled, ProcessInfo.processInfo.systemUptime, accuracy: 5, "Motion")

        let sound = AudioMonitor()
        var up = true
        sound.recorderStartForTesting = { (allowed: true, started: true) }
        sound.recordingForTesting = { up }
        sound.currentLevelForTesting = { -50 }
        sound.deactivateAudioSessionForTesting = {}
        sound.start()
        defer { sound.stop() }
        let tick = sound.queuedMeterTickForTesting(calibration: false)
        tick()
        up = false
        tick()
        let health = try XCTUnwrap(noted("healthTracker", by: sound) as? SoundHealthTracker, "Sound's field is another")
        XCTAssertEqual(try XCTUnwrap(health.downSince, "Sound noted no time"), ProcessInfo.processInfo.systemUptime, accuracy: 5, "Sound")

        let vision = VisionMonitor()
        vision.ingest(VisionFrame(luma: [UInt8](repeating: 100, count: VisionFrame.width * VisionFrame.height)))
        let seen = try XCTUnwrap(noted("lastFrameAt", by: vision) as? TimeInterval, "Vision noted no time")
        // The very first look of a run comes out a fraction of a microsecond below nought: "now" is read before the start it is counted from.
        XCTAssertTrue((-1..<86_400).contains(seen), "Vision counts from this run's first look at its clock: \(seen)")
    }
}
