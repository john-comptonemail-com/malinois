//
//  CamerasStandIn.swift
//  MalinoisTests
//
//  A phone's two cameras, microphone and lamp for the tests of the app's camera class: the Simulator has none. iOS's own methods answer
//  as a phone's would, as far as the app's two camera setups ask them, and every start, stop and change is noted with the queue it came on.
//  Nothing runs and nothing is recorded; what a real camera does, only a phone shows.
//

import AVFoundation
import Synchronization
import XCTest
@testable import Malinois

/// iOS with a front camera, a rear camera with a lamp, and a microphone. The app's setups are real objects of iOS's, asked and changed on a
/// queue of the app's own, so this answers on any thread. Put iOS's own methods back with `IOSMethods.putBack()` once the cameras are done.
final class CamerasStandIn: Sendable {
    /// The app's two setups: for one camera, and for both at once.
    enum Setup: String, Sendable, CaseIterable { case one, both }

    /// One of iOS's objects, kept to be told apart and handed back. Unchecked: it is made once and nothing here changes it.
    struct Kept<Thing: AnyObject>: @unchecked Sendable {
        let it: Thing
        init(_ it: Thing) { self.it = it }
    }

    /// What a connection of the setup for both cameras joins.
    private struct Link: Sendable {
        let connection: Kept<AVCaptureConnection>
        let camera: String
        let output: Kept<AVCaptureOutput>
    }

    private struct State: Sendable {
        var calls: [String] = []
        var queues: Set<String> = []
        var misplaced: [String] = []
        var setups: [Setup: Kept<AVCaptureSession>] = [:]
        var inputs: [ObjectIdentifier: [Kept<AVCaptureDeviceInput>]] = [:]
        var outputs: [ObjectIdentifier: [Kept<AVCaptureOutput>]] = [:]
        var links: [ObjectIdentifier: [Link]] = [:]
        var made: [ObjectIdentifier: Link] = [:]
        var running: Set<ObjectIdentifier> = []
        var interrupted: Set<ObjectIdentifier> = []
        var changing: Set<ObjectIdentifier> = []
        var lampIsOurs = false
        var lit = false
        var startLeaves = CameraWarmState.running
        var refusesOutputs = false
        var cost: Float = 0.5
        var visionsTurn: CGFloat = 0
        var visionsConnectionWorks = true
        var whenCalled: (@Sendable (String) -> Void)?
    }

    private let state = Mutex(State())
    private let front, rear, microphone: Kept<AVCaptureDevice>
    private let frontInput, rearInput, microphoneInput: Kept<AVCaptureDeviceInput>
    private let frontPort, rearPort: Kept<AVCaptureInput.Port>
    /// Where Vision's pictures come over, in either setup.
    let visionsConnection: Kept<AVCaptureConnection>

    // MARK: What a test reads and sets

    /// Every start, stop and change so far, in order: "one: start", "both: + Vision", "lamp on".
    var calls: [String] { state.withLock { $0.calls } }
    /// The starts and stops among them.
    var startsAndStops: [String] { calls.filter { $0.hasSuffix(": start") || $0.hasSuffix(": stop") } }
    /// The names of the queues they came on.
    var queues: Set<String> { state.withLock { $0.queues } }
    /// What iOS answers with an exception: a start or a stop between a change's beginning and its end, and a lamp switched by somebody who
    /// has not taken hold of the camera first.
    var misplaced: [String] { state.withLock { $0.misplaced } }
    /// Whether any setup runs.
    var anythingRuns: Bool { state.withLock { !$0.running.isEmpty } }
    /// Whether the rear camera's lamp is lit.
    var isLit: Bool { state.withLock { $0.lit } }

    /// What `setup` takes in: "photos", "clips", "Vision", in the order added.
    func outputs(of setup: Setup) -> [String] {
        state.withLock { state in
            guard let session = state.setups[setup] else { return [] }
            return (state.outputs[ObjectIdentifier(session.it)] ?? []).map { Self.name(of: $0.it) }
        }
    }

    /// What `setup` takes pictures and sound from: "front camera", "rear camera", "microphone", in the order added.
    func inputs(of setup: Setup) -> [String] {
        let its = state.withLock { state in state.setups[setup].flatMap { state.inputs[ObjectIdentifier($0.it)] } ?? [] }
        return its.map { name(of: $0.it) }
    }

    /// Which camera of the setup for both feeds what: "front photos", "rear clips", "front Vision".
    func links() -> Set<String> {
        state.withLock { state in
            guard let session = state.setups[.both] else { return [] }
            return Set((state.links[ObjectIdentifier(session.it)] ?? []).map { "\($0.camera) \(Self.name(of: $0.output.it))" })
        }
    }

    /// The output of the setup for both that `camera` records its clips with.
    func clipOutput(of camera: String) -> Kept<AVCaptureOutput>? {
        state.withLock { state in
            guard let session = state.setups[.both] else { return nil }
            return state.links[ObjectIdentifier(session.it)]?.first { $0.camera == camera && $0.output.it is AVCaptureMovieFileOutput }?.output
        }
    }

    /// Vision's output while `setup` has it.
    func visionsOutput(in setup: Setup) -> Kept<AVCaptureVideoDataOutput>? {
        state.withLock { state in
            guard let session = state.setups[setup] else { return nil }
            return (state.outputs[ObjectIdentifier(session.it)] ?? []).compactMap { $0.it as? AVCaptureVideoDataOutput }.first.map { Kept($0) }
        }
    }

    /// The app's own `setup`, once it has been started, stopped or changed.
    func session(_ setup: Setup) -> Kept<AVCaptureSession>? { state.withLock { $0.setups[setup] } }

    /// What the next starts leave: a setup that runs, one that iOS has interrupted, or one that never came up.
    func leave(_ outcome: CameraWarmState) { state.withLock { $0.startLeaves = outcome } }
    /// Whether iOS refuses every output from now on.
    func refuseOutputs(_ refuses: Bool) { state.withLock { $0.refusesOutputs = refuses } }
    /// How much of the phone the setup for both uses, 1.0 being all that it has.
    func use(_ cost: Float) { state.withLock { $0.cost = cost } }
    /// iOS hands Vision its pictures turned by so many degrees, and the photos and clips as they are.
    func turnVisionsPictures(by degrees: CGFloat) { state.withLock { $0.visionsTurn = degrees } }
    /// iOS takes Vision's output into every setup, and never hands it a picture: the connection is there and stays inactive.
    func breakVisionsConnection() { state.withLock { $0.visionsConnectionWorks = false } }
    /// `setup` runs, or doesn't, by iOS's own doing.
    func run(_ setup: Setup, _ runs: Bool) {
        state.withLock { state in
            guard let session = state.setups[setup] else { return }
            if runs { state.running.insert(ObjectIdentifier(session.it)) } else { state.running.remove(ObjectIdentifier(session.it)) }
        }
    }
    func forgetCalls() { state.withLock { $0.calls = [] } }
    /// Called with each call's name before it has any effect, on the queue it came on: a test holds the camera up there.
    func whenCalled(_ held: (@Sendable (String) -> Void)?) { state.withLock { $0.whenCalled = held } }
    /// A phone just switched on, for a camera just made.
    func startOver() { state.withLock { $0 = State() } }

    // MARK: iOS's answers

    @MainActor
    init() throws {
        front = Kept(try IOSMethods.made(AVCaptureDevice.self))
        rear = Kept(try IOSMethods.made(AVCaptureDevice.self))
        microphone = Kept(try IOSMethods.made(AVCaptureDevice.self))
        frontInput = Kept(try IOSMethods.made(AVCaptureDeviceInput.self))
        rearInput = Kept(try IOSMethods.made(AVCaptureDeviceInput.self))
        microphoneInput = Kept(try IOSMethods.made(AVCaptureDeviceInput.self))
        frontPort = Kept(try IOSMethods.made(AVCaptureInput.Port.self))
        rearPort = Kept(try IOSMethods.made(AVCaptureInput.Port.self))
        visionsConnection = Kept(try IOSMethods.made(AVCaptureConnection.self))
        try giveOut()
        try light()
        try takeInputs()
        try takeOutputs()
        try joinBothCameras()
        try answerForVision()
        try startAndStop()
    }

    private static let us = "CamerasStandIn"
    /// The app's setups are of these two classes; the second may have methods of its own.
    private static let setups: [AnyClass] = [AVCaptureSession.self, AVCaptureMultiCamSession.self]

    private static func kind(of session: AVCaptureSession) -> Setup { session is AVCaptureMultiCamSession ? .both : .one }

    private static func name(of output: AVCaptureOutput) -> String {
        switch output {
        case is AVCapturePhotoOutput: return "photos"
        case is AVCaptureMovieFileOutput: return "clips"
        case is AVCaptureVideoDataOutput: return "Vision"
        default: return "\(type(of: output))"
        }
    }

    private func name(of input: AVCaptureInput) -> String {
        input === microphoneInput.it ? "microphone" : input === frontInput.it ? "front camera" : "rear camera"
    }

    /// Notes a call and the queue it came on, then lets a test hold it up, before it has any effect.
    private func note(_ call: String, on session: AVCaptureSession? = nil) {
        let queue = String(cString: __dispatch_queue_get_label(nil))
        let setup = session.map { (kind: Self.kind(of: $0), kept: Kept($0)) }
        let name = setup.map { "\($0.kind.rawValue): \(call)" } ?? call
        let held = state.withLock { state in
            state.calls.append(name)
            state.queues.insert(queue)
            if let setup { state.setups[setup.kind] = setup.kept }
            return state.whenCalled
        }
        held?(name)
    }

    /// Notes the queue of a call that `calls` leaves out: a change's beginning and end, and a connection.
    private func noteTheQueue() {
        let queue = String(cString: __dispatch_queue_get_label(nil))
        _ = state.withLock { $0.queues.insert(queue) }
    }

    /// The cameras and the microphone, and leave to use them. The phone runs both cameras at once.
    @MainActor
    private func giveOut() throws {
        let device: AnyClass = AVCaptureDevice.self
        let devices: AnyClass = try XCTUnwrap(object_getClass(AVCaptureDevice.self), "\(Self.us): no class of its own")
        let both: AnyClass = try XCTUnwrap(object_getClass(AVCaptureMultiCamSession.self), "\(Self.us): no class of its own")
        let allowed: @convention(block) @Sendable (AnyClass, NSString) -> Int = { _, _ in AVAuthorizationStatus.authorized.rawValue }
        let supported: @convention(block) @Sendable (AnyClass) -> Bool = { _ in true }
        let aCamera: @convention(block) @Sendable (AnyClass, NSString, NSString?, Int) -> AVCaptureDevice? = { _, _, _, position in
            position == AVCaptureDevice.Position.back.rawValue ? self.rear.it : self.front.it
        }
        let aMicrophone: @convention(block) @Sendable (AnyClass, NSString) -> AVCaptureDevice? = { _, _ in self.microphone.it }
        let gives: @convention(block) @Sendable (AVCaptureDevice, NSString) -> Bool = { device, media in
            (device === self.microphone.it ? AVMediaType.audio : .video).rawValue == media as String
        }
        let kind: @convention(block) @Sendable (AVCaptureDevice) -> NSString = { _ in
            AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue as NSString
        }
        try IOSMethods.exchange("authorizationStatusForMediaType:", of: devices, for: imp_implementationWithBlock(allowed), by: Self.us)
        try IOSMethods.exchange("defaultDeviceWithDeviceType:mediaType:position:", of: devices, for: imp_implementationWithBlock(aCamera), by: Self.us)
        try IOSMethods.exchange("defaultDeviceWithMediaType:", of: devices, for: imp_implementationWithBlock(aMicrophone), by: Self.us)
        try IOSMethods.exchange("hasMediaType:", of: device, for: imp_implementationWithBlock(gives), by: Self.us)
        try IOSMethods.exchange("deviceType", of: device, for: imp_implementationWithBlock(kind), by: Self.us)
        try IOSMethods.exchange("isMultiCamSupported", of: both, for: imp_implementationWithBlock(supported), by: Self.us)
    }

    /// The rear camera has a lamp, the front one none.
    @MainActor
    private func light() throws {
        let has: @convention(block) @Sendable (AVCaptureDevice) -> Bool = { $0 === self.rear.it }
        let lock: @convention(block) @Sendable (AVCaptureDevice, UnsafeMutableRawPointer?) -> Bool = { _, _ in
            self.state.withLock { $0.lampIsOurs = true }
            return true
        }
        let unlock: @convention(block) @Sendable (AVCaptureDevice) -> Void = { _ in self.state.withLock { $0.lampIsOurs = false } }
        let set: @convention(block) @Sendable (AVCaptureDevice, Int) -> Void = { _, mode in
            let lit = mode == AVCaptureDevice.TorchMode.on.rawValue
            self.note(lit ? "lamp on" : "lamp off")
            self.state.withLock { state in
                if !state.lampIsOurs { state.misplaced.append("lamp") }
                state.lit = lit
            }
        }
        let device: AnyClass = AVCaptureDevice.self
        try IOSMethods.exchange("hasTorch", of: device, for: imp_implementationWithBlock(has), by: Self.us)
        try IOSMethods.exchange("lockForConfiguration:", of: device, for: imp_implementationWithBlock(lock), by: Self.us)
        try IOSMethods.exchange("unlockForConfiguration", of: device, for: imp_implementationWithBlock(unlock), by: Self.us)
        try IOSMethods.exchange("setTorchMode:", of: device, for: imp_implementationWithBlock(set), by: Self.us)
    }

    /// A setup takes in a camera and a microphone, and lets go of them.
    @MainActor
    private func takeInputs() throws {
        // The input made here answers for the one the app has iOS make, and is given to it to let go of, as iOS's own would be.
        typealias Make = @convention(block) @Sendable (AVCaptureDeviceInput, AVCaptureDevice, UnsafeMutableRawPointer?) -> AVCaptureDeviceInput?
        let make: Make = { _, device, _ in
            let input = device === self.microphone.it ? self.microphoneInput.it : device === self.rear.it ? self.rearInput.it : self.frontInput.it
            _ = Unmanaged.passRetained(input)
            return input
        }
        let itsDevice: @convention(block) @Sendable (AVCaptureDeviceInput) -> AVCaptureDevice = { input in
            input === self.microphoneInput.it ? self.microphone.it : input === self.rearInput.it ? self.rear.it : self.front.it
        }
        let inputs: @convention(block) @Sendable (AVCaptureSession) -> NSArray = { session in
            let id = ObjectIdentifier(session)
            return (self.state.withLock { $0.inputs[id] ?? [] }).map(\.it) as NSArray
        }
        let room: @convention(block) @Sendable (AVCaptureSession, AnyObject) -> Bool = { _, _ in true }
        let add: @convention(block) @Sendable (AVCaptureSession, AVCaptureDeviceInput) -> Void = { session, input in
            self.note("+ \(self.name(of: input))", on: session)
            let id = ObjectIdentifier(session), kept = Kept(input)
            self.state.withLock { $0.inputs[id, default: []].append(kept) }
        }
        let remove: @convention(block) @Sendable (AVCaptureSession, AVCaptureDeviceInput) -> Void = { session, input in
            self.note("- \(self.name(of: input))", on: session)
            let id = ObjectIdentifier(session), kept = Kept(input)
            self.state.withLock { $0.inputs[id]?.removeAll { $0.it === kept.it } }
        }
        let input: AnyClass = AVCaptureDeviceInput.self
        try IOSMethods.exchange("initWithDevice:error:", of: input, for: imp_implementationWithBlock(make), by: Self.us)
        try IOSMethods.exchange("device", of: input, for: imp_implementationWithBlock(itsDevice), by: Self.us)
        for setup in Self.setups {
            try IOSMethods.exchange("inputs", of: setup, for: imp_implementationWithBlock(inputs), by: Self.us)
            try IOSMethods.exchange("canAddInput:", of: setup, for: imp_implementationWithBlock(room), by: Self.us)
            try IOSMethods.exchange("addInput:", of: setup, for: imp_implementationWithBlock(add), by: Self.us)
            try IOSMethods.exchange("addInputWithNoConnections:", of: setup, for: imp_implementationWithBlock(add), by: Self.us)
            try IOSMethods.exchange("removeInput:", of: setup, for: imp_implementationWithBlock(remove), by: Self.us)
        }
    }

    /// A setup takes in what it records with. An output belongs to one setup at a time: while another has it, iOS says no.
    @MainActor
    private func takeOutputs() throws {
        let outputs: @convention(block) @Sendable (AVCaptureSession) -> NSArray = { session in
            let id = ObjectIdentifier(session)
            return (self.state.withLock { $0.outputs[id] ?? [] }).map(\.it) as NSArray
        }
        let room: @convention(block) @Sendable (AVCaptureSession, AVCaptureOutput) -> Bool = { _, output in
            let kept = Kept(output)
            return self.state.withLock { state in
                !state.refusesOutputs && !state.outputs.values.contains { $0.contains { $0.it === kept.it } }
            }
        }
        let add: @convention(block) @Sendable (AVCaptureSession, AVCaptureOutput) -> Void = { session, output in
            self.note("+ \(Self.name(of: output))", on: session)
            let id = ObjectIdentifier(session), kept = Kept(output)
            self.state.withLock { $0.outputs[id, default: []].append(kept) }
        }
        let remove: @convention(block) @Sendable (AVCaptureSession, AVCaptureOutput) -> Void = { session, output in
            self.note("- \(Self.name(of: output))", on: session)
            let id = ObjectIdentifier(session), kept = Kept(output)
            self.state.withLock { state in
                state.outputs[id]?.removeAll { $0.it === kept.it }
                state.links[id]?.removeAll { $0.output.it === kept.it }   // iOS takes its connections out with it
            }
        }
        for setup in Self.setups {
            try IOSMethods.exchange("outputs", of: setup, for: imp_implementationWithBlock(outputs), by: Self.us)
            try IOSMethods.exchange("canAddOutput:", of: setup, for: imp_implementationWithBlock(room), by: Self.us)
            try IOSMethods.exchange("addOutput:", of: setup, for: imp_implementationWithBlock(add), by: Self.us)
            try IOSMethods.exchange("addOutputWithNoConnections:", of: setup, for: imp_implementationWithBlock(add), by: Self.us)
            try IOSMethods.exchange("removeOutput:", of: setup, for: imp_implementationWithBlock(remove), by: Self.us)
        }
    }

    /// In the setup for both cameras the app joins each camera to each output by hand, and asks how much of the phone that uses.
    @MainActor
    private func joinBothCameras() throws {
        typealias Ports = @convention(block) @Sendable (AVCaptureDeviceInput, NSString?, NSString?, Int) -> NSArray
        let ports: Ports = { input, _, _, _ in [input === self.rearInput.it ? self.rearPort.it : self.frontPort.it] }
        typealias Join = @convention(block) @Sendable (AVCaptureConnection, NSArray, AVCaptureOutput) -> AVCaptureConnection?
        let join: Join = { _, ports, output in
            guard let connection = try? IOSMethods.made(AVCaptureConnection.self) else { return nil }
            let fromRear = ports.firstObject as AnyObject? === self.rearPort.it
            let link = Link(connection: Kept(connection), camera: fromRear ? "rear" : "front", output: Kept(output))
            self.state.withLock { $0.made[ObjectIdentifier(link.connection.it)] = link }
            _ = Unmanaged.passRetained(connection)
            return connection
        }
        let connections: @convention(block) @Sendable (AVCaptureSession) -> NSArray = { session in
            let id = ObjectIdentifier(session)
            return (self.state.withLock { $0.links[id] ?? [] }).map(\.connection.it) as NSArray
        }
        let room: @convention(block) @Sendable (AVCaptureSession, AVCaptureConnection) -> Bool = { _, _ in true }
        let add: @convention(block) @Sendable (AVCaptureSession, AVCaptureConnection) -> Void = { session, connection in
            self.noteTheQueue()
            let id = ObjectIdentifier(session), its = ObjectIdentifier(connection)
            self.state.withLock { state in
                if let link = state.made[its] { state.links[id, default: []].append(link) }
            }
        }
        let remove: @convention(block) @Sendable (AVCaptureSession, AVCaptureConnection) -> Void = { session, connection in
            self.noteTheQueue()
            let id = ObjectIdentifier(session), kept = Kept(connection)
            self.state.withLock { $0.links[id]?.removeAll { $0.connection.it === kept.it } }
        }
        let cost: @convention(block) @Sendable (AVCaptureSession) -> Float = { _ in self.state.withLock { $0.cost } }
        try IOSMethods.exchange("portsWithMediaType:sourceDeviceType:sourceDevicePosition:", of: AVCaptureDeviceInput.self,
                                for: imp_implementationWithBlock(ports), by: Self.us)
        try IOSMethods.exchange("initWithInputPorts:output:", of: AVCaptureConnection.self, for: imp_implementationWithBlock(join), by: Self.us)
        for setup in Self.setups {
            try IOSMethods.exchange("connections", of: setup, for: imp_implementationWithBlock(connections), by: Self.us)
            try IOSMethods.exchange("canAddConnection:", of: setup, for: imp_implementationWithBlock(room), by: Self.us)
            try IOSMethods.exchange("addConnection:", of: setup, for: imp_implementationWithBlock(add), by: Self.us)
            try IOSMethods.exchange("removeConnection:", of: setup, for: imp_implementationWithBlock(remove), by: Self.us)
            try IOSMethods.exchange("hardwareCost", of: setup, for: imp_implementationWithBlock(cost), by: Self.us)
        }
    }

    /// Vision's output has a connection while it is in a setup, and none otherwise. The other outputs answer as they do in the
    /// Simulator.
    @MainActor
    private func answerForVision() throws {
        let asked = "connectionWithMediaType:", vision: AnyClass = AVCaptureVideoDataOutput.self, connection: AnyClass = AVCaptureConnection.self
        let method = try XCTUnwrap(class_getInstanceMethod(vision, NSSelectorFromString(asked)), "\(Self.us): no \(asked)")
        typealias IOSs = @convention(c) (AnyObject, Selector, NSString) -> AVCaptureConnection?
        let iOSs = unsafeBitCast(method_getImplementation(method), to: IOSs.self)
        let itsConnection: @convention(block) @Sendable (AVCaptureOutput, NSString) -> AVCaptureConnection? = { output, media in
            guard output is AVCaptureVideoDataOutput else { return iOSs(output, NSSelectorFromString("connectionWithMediaType:"), media) }
            let kept = Kept(output)
            let isIn = self.state.withLock { state in state.outputs.values.contains { $0.contains { $0.it === kept.it } } }
            return isIn ? self.visionsConnection.it : nil
        }
        let works: @convention(block) @Sendable (AVCaptureConnection) -> Bool = { connection in
            connection !== self.visionsConnection.it || self.state.withLock { $0.visionsConnectionWorks }
        }
        let no: @convention(block) @Sendable (AVCaptureConnection) -> Bool = { _ in false }
        let turn: @convention(block) @Sendable (AVCaptureConnection) -> CGFloat = { connection in
            connection === self.visionsConnection.it ? self.state.withLock { $0.visionsTurn } : 0
        }
        let settings: @convention(block) @Sendable (AVCaptureVideoDataOutput, NSDictionary?) -> Void = { _, _ in }
        try IOSMethods.exchange(asked, of: vision, for: imp_implementationWithBlock(itsConnection), by: Self.us)
        try IOSMethods.exchange("setVideoSettings:", of: vision, for: imp_implementationWithBlock(settings), by: Self.us)
        try IOSMethods.exchange("isActive", of: connection, for: imp_implementationWithBlock(works), by: Self.us)
        try IOSMethods.exchange("isVideoMirrored", of: connection, for: imp_implementationWithBlock(no), by: Self.us)
        try IOSMethods.exchange("videoRotationAngle", of: connection, for: imp_implementationWithBlock(turn), by: Self.us)
    }

    /// Either setup's start and stop, the beginning and the end of a change, and what a setup says of itself.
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
            self.note("start", on: session)
            let id = ObjectIdentifier(session)
            self.state.withLock { state in
                if state.changing.contains(id) { state.misplaced.append("start") }
                if state.startLeaves == .running { state.running.insert(id) }
                if state.startLeaves == .interrupted { state.interrupted.insert(id) }
            }
        }
        let stop: @convention(block) @Sendable (AVCaptureSession) -> Void = { session in
            self.note("stop", on: session)
            let id = ObjectIdentifier(session)
            self.state.withLock { state in
                if state.changing.contains(id) { state.misplaced.append("stop") }
                state.running.remove(id)
                state.interrupted.remove(id)
            }
        }
        let begin: @convention(block) @Sendable (AVCaptureSession) -> Void = { session in
            self.noteTheQueue()
            let id = ObjectIdentifier(session)
            _ = self.state.withLock { $0.changing.insert(id) }
        }
        let commit: @convention(block) @Sendable (AVCaptureSession) -> Void = { session in
            self.noteTheQueue()
            let id = ObjectIdentifier(session)
            _ = self.state.withLock { $0.changing.remove(id) }
        }
        for setup in Self.setups {
            try IOSMethods.exchange("isRunning", of: setup, for: imp_implementationWithBlock(isRunning), by: Self.us)
            try IOSMethods.exchange("isInterrupted", of: setup, for: imp_implementationWithBlock(isInterrupted), by: Self.us)
            try IOSMethods.exchange("startRunning", of: setup, for: imp_implementationWithBlock(start), by: Self.us)
            try IOSMethods.exchange("stopRunning", of: setup, for: imp_implementationWithBlock(stop), by: Self.us)
            try IOSMethods.exchange("beginConfiguration", of: setup, for: imp_implementationWithBlock(begin), by: Self.us)
            try IOSMethods.exchange("commitConfiguration", of: setup, for: imp_implementationWithBlock(commit), by: Self.us)
        }
    }
}

/// Holds a queue up at one call, the first that comes, until the test lets it go; by itself after ten seconds, so that a failing test ends.
final class HeldUp: Sendable {
    private let came = Mutex(false)
    private let letGoOn = DispatchSemaphore(value: 0)

    /// Whether the queue stands there.
    var isThere: Bool { came.withLock { $0 } }

    /// Called on the queue that is to wait.
    func wait() {
        let isFirst = came.withLock { came in
            defer { came = true }
            return !came
        }
        if isFirst, letGoOn.wait(timeout: .now() + 10) == .timedOut { XCTFail("held up for ten seconds, and nobody let go - a control") }
    }

    func letGo() { letGoOn.signal() }
}
