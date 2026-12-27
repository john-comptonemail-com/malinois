//
//  Item290RealTripwiresTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the gaps of the tests' audit of 2026-12-22 (docs/verification/1.17-test-gaps.md): what stands between a tripwire's
//  sensor and the log. Most tests report a trip to the engine themselves, past the tripwire's own latch, bar and memory. Here the
//  engine's four real tripwires are told what their sensors would tell them, and the log is read: that each trips again after its
//  first trip, that the sensitivity chosen in Settings decides what trips, and what Power and Sound remember. Coverage of code that
//  is there: green before and after, red under the breakages of docs/design/1.17/test-gaps/undo_290gaps.py.
//

import UIKit
import XCTest
@testable import Malinois

/// One phone with its real tripwires, and what each one's sensor tells it: iOS's own notice for Power, the camera's pictures for
/// Vision, a level for Sound, a reading for Motion. Nothing else is on but Touch and the camera, which takes a photo of each trip.
@MainActor
final class RealTripwires {
    static let all: [SensorType] = [.motion, .audio, .vision, .power]
    /// The room's level, in dBFS: the one Sound starts from as well, so that a short calibration that heard nothing changes nothing.
    static let room = AudioMonitor.defaultBaselineDB

    /// What the sensors say now. Apart from the rest, so that the monitors, which the engine keeps to the test's end, hold this alone.
    @MainActor
    final class Senses {
        var level = RealTripwires.room
        var microphoneUp = true
        var soundsUptime: TimeInterval = 1_000
        var visionsClock: TimeInterval = 1_000
        var battery = UIDevice.BatteryState.full
        /// How often Power has read the battery: once at its start, once at each notice it heard.
        var batteryReads = 0
    }

    let phone: Item265ArmingPhone
    let senses: Senses
    private let motion: MotionMonitor
    private let sound: AudioMonitor
    /// The log as this arm began: the phones of one test read the same file.
    private var earlier: Set<UUID> = []

    init(_ tripwires: [SensorType], sensitivity: Sensitivity = .medium) throws {
        let senses = Senses()
        let phone = Item265ArmingRig.phone {
            $0.enabledSensors = Set(tripwires + [.touch, .camera])
            $0.triggerMode = .any
            $0.captureMode = .photo
            $0.cameraPosition = .front
            $0.cameraReadiness = .instant
            $0.illumination = .off
            $0.responseMode = .stealth
            $0.jammingResponse = false
            for tripwire in [SensorType.motion, .audio, .vision] { $0.sensitivities[tripwire] = sensitivity }
        }
        let motion = try XCTUnwrap(phone.engine.monitorForTesting(.motion) as? MotionMonitor)
        let sound = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        let vision = try XCTUnwrap(phone.engine.monitorForTesting(.vision) as? VisionMonitor)
        let power = try XCTUnwrap(phone.engine.monitorForTesting(.power) as? PowerMonitor)
        motion.calibrationReadingsForTesting = Array(repeating: 0.004, count: 30)   // a still table: each level's least bar
        sound.recorderStartForTesting = { (allowed: true, started: true) }
        sound.recordingForTesting = { senses.microphoneUp }
        sound.currentLevelForTesting = { senses.level }
        sound.uptimeForTesting = { senses.soundsUptime }
        sound.deactivateAudioSessionForTesting = {}
        vision.uptimeForTesting = { senses.visionsClock }
        power.batteryStateProvider = {
            senses.batteryReads += 1
            return senses.battery
        }
        self.senses = senses
        self.phone = phone
        self.motion = motion
        self.sound = sound
    }

    func arm(file: StaticString = #filePath, line: UInt = #line) {
        earlier = Set(phone.store.events.map(\.id))
        Item265ArmingRig.arm(phone, file: file, line: line)
        XCTAssertTrue(pump(until: { phone.camera.running }, timeout: 3), "the camera is up - a control", file: file, line: line)
    }

    // MARK: What the sensors say

    /// Nothing happens: the room, the phone and the view are still. Long enough for Vision to be past its pause around a photo and to
    /// have taken the view in.
    func rest() {
        senses.visionsClock += 10
        for _ in 0..<(VisionMonitor.settleFrames + 3) { see(brighterShare: 0) }
        motion.sampleForTesting(gravity: (0, 0, -1), accel: 0.004, at: Date())
        for _ in 0...sound.warmupSamplesRemainingForTesting { hear(Self.room) }
    }

    /// One reading of the microphone's level, then the room again.
    func hear(_ level: Double) {
        senses.level = level
        sound.queuedMeterTickForTesting(calibration: false)()
        senses.level = Self.room
    }

    /// One picture from the camera, a share of it 40 shades brighter than the still view.
    private func see(brighterShare: Double) {
        let count = VisionFrame.width * VisionFrame.height
        let changed = Int(Double(count) * brighterShare)
        phone.camera.onVisionFrame?(VisionFrame(luma: (0..<count).map { $0 < changed ? UInt8(140) : UInt8(100) }), nil)
    }

    /// The battery's state is another, and iOS says so.
    func battery(becomes state: UIDevice.BatteryState) {
        senses.battery = state
        NotificationCenter.default.post(name: UIDevice.batteryStateDidChangeNotification, object: UIDevice.current)
    }

    /// Something of this strength happens: for Motion a push in g, with the phone kept level; for Sound so many dB over the room; for
    /// Vision a share of the view 40 shades brighter. For Power, whatever the strength, the cable goes out, or back in.
    func happens(_ strength: Double, to tripwire: SensorType) {
        switch tripwire {
        case .motion: motion.sampleForTesting(gravity: (0, 0, -1), accel: strength, at: Date())
        case .audio: hear(Self.room + strength)
        case .vision: see(brighterShare: strength)
        default: battery(becomes: senses.battery == .unplugged ? .charging : .unplugged)
        }
    }

    /// Something no level of sensitivity lets pass.
    private static let plain: [SensorType: Double] = [.motion: 1, .audio: 40, .vision: 0.2]
    func move(_ tripwire: SensorType) { happens(Self.plain[tripwire] ?? 0, to: tripwire) }

    // MARK: What the log has

    /// This armed session's incidents of `tripwire` alone.
    func incidents(_ tripwire: SensorType) -> Int {
        phone.store.events.filter { !$0.isStateChange && $0.triggeredSensors == [tripwire] && !earlier.contains($0.id) }.count
    }

    /// The readings of `tripwire` that its newest incident carries.
    func readings(_ tripwire: SensorType) -> [Double] {
        let incident = phone.store.events.first { !$0.isStateChange && $0.triggeredSensors == [tripwire] && !earlier.contains($0.id) }
        switch tripwire {
        case .motion: return incident?.motionTrace ?? []
        case .audio: return incident?.audioTrace ?? []
        case .vision: return incident?.visionTrace ?? []
        default: return []
        }
    }

    /// This armed session's entries of `kind`.
    func entries(_ kind: String) -> Int {
        phone.store.events.filter { $0.stateChange == kind && !earlier.contains($0.id) }.count
    }

    /// Whether the log comes to have `times` incidents of `tripwire`, the last one's response over.
    func hasAnswered(_ tripwire: SensorType, _ times: Int) -> Bool {
        pump(until: {
            incidents(tripwire) == times && phone.engine.state == .armed && !phone.engine.tripResponder.isHandlingTrigger
        }, timeout: 4)
    }

    @discardableResult
    func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }
}

@MainActor
final class Item290RealTripwiresTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290RealTripwires")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// How many readings an incident carries of its tripwire: the last three seconds of Motion's and Sound's, Vision's last thirty pictures.
    private static let kept: [SensorType: Int] = [.motion: 60, .audio: 30, .vision: 30]
    /// Just under what `RealTripwires.move` makes of each: a push of 1 g, 40 dB over the room, a fifth of the view.
    private static let tripping: [SensorType: Double] = [.motion: 0.99, .audio: RealTripwires.room + 39, .vision: 0.19]

    /// Somebody moves the phone, makes a noise, walks past or pulls the cable, and is photographed; when it happens again later in the
    /// same armed session, there is a second event. A tripwire that is not made ready again after its first trip would stay silent to
    /// the disarm, whoever comes then. The capture is a photo, since a long clip makes the tripwires ready itself. For Power it also
    /// holds that iOS's own notice of the cable is heard: nothing else tells of a cable that is back in its place a minute later
    /// (BACKLOG 290, the audit's 58, 86 and 91). Each incident carries the readings of its own tripwire, what tripped it among them,
    /// and only the last ones, not the whole night's: they are the graph, and part of what is signed (the audit's 250, 299 and 300).
    func testEachTripwireTripsAgainOnceItsFirstTripIsAnswered() throws {
        for tripwire in RealTripwires.all {
            let rig = try RealTripwires([tripwire])
            rig.phone.camera.visionTapActive = true   // as a camera that hands Vision its pictures says
            rig.arm()
            defer { rig.phone.engine.disarm() }
            for time in 1...2 {
                rig.rest()
                for _ in 0..<70 where Self.kept[tripwire] != nil { rig.happens(tripwire == .motion ? 0.004 : 0, to: tripwire) }
                rig.move(tripwire)
                XCTAssertTrue(rig.hasAnswered(tripwire, time), "\(tripwire), time \(time): \(rig.incidents(tripwire)) in the log")
                guard let kept = Self.kept[tripwire], let tripping = Self.tripping[tripwire] else { continue }
                let readings = rig.readings(tripwire)
                XCTAssertEqual(readings.count, kept, "\(tripwire), time \(time): how many readings its incident carries")
                XCTAssertTrue(readings.contains { $0 > tripping }, "\(tripwire), time \(time), what tripped it: \(readings)")
            }
        }
    }

    /// A trip can be answered in its own step: Test Sensors counts it and makes the tripwire ready at once, and so does an armed
    /// session that is counting somebody's repeated tampering as one long event. The tripwire must hear the next movement then, or it
    /// is deaf from the first counted trip on: in Test Sensors it flashes once and never again (BACKLOG 290, the audit's 85).
    func testEachTripwireIsFreeInTheStepOfItsTrip() throws {
        let rig = try RealTripwires(RealTripwires.all)
        let engine = rig.phone.engine
        engine.startDryRun()
        defer { engine.stopDryRun() }
        XCTAssertTrue(rig.pump(until: { engine.dryRunReadings[.vision] != nil }, timeout: 8), "Test Sensors is watching - a control")
        for tripwire in RealTripwires.all {
            rig.rest()
            for time in 1...2 {
                rig.move(tripwire)
                XCTAssertTrue(rig.pump(until: { engine.dryRunCounts[tripwire] == time }, timeout: 2),
                              "\(tripwire), time \(time): \(engine.dryRunCounts)")
            }
        }
    }

    /// The owner chooses High, Medium or Low in Settings: then a careful lift, a quiet sound or somebody at the edge of the view is an
    /// event, or is not, by that choice. At each level something just under its bar leaves nothing, and something just over it is an
    /// event. The strengths lie between README's figures for the levels (BACKLOG 290, the audit's 31, 82, 84 and 93).
    func testTheSensitivityChosenInSettingsDecidesWhatTrips() throws {
        let table: [(Sensitivity, SensorType, Double, Double)] = [   // the level, the tripwire, just under its bar, just over it
            (.high, .motion, 0.025, 0.035),   // 0.03 g
            (.medium, .motion, 0.05, 0.07),   // 0.06 g
            (.low, .motion, 0.10, 0.14),      // 0.12 g
            (.high, .audio, 6, 10),           // 8 dB over the room
            (.medium, .audio, 12, 16),        // 14 dB
            (.low, .audio, 19, 25),           // 22 dB
            (.high, .vision, 0.01, 0.03),     // 2% of the view
            (.medium, .vision, 0.04, 0.065),  // 5%
            (.low, .vision, 0.10, 0.15),      // 12%
        ]
        for (level, tripwire, under, over) in table {
            let rig = try RealTripwires([tripwire], sensitivity: level)
            rig.arm()
            defer { rig.phone.engine.disarm() }
            rig.rest()
            rig.happens(under, to: tripwire)
            // A trip is being answered from its own step on, so there is nothing to wait for.
            XCTAssertEqual(rig.phone.engine.state, .armed, "\(tripwire) at \(level): \(under) is under its bar")
            rig.rest()
            rig.happens(over, to: tripwire)
            XCTAssertTrue(rig.hasAnswered(tripwire, 1), "\(tripwire) at \(level): \(over) is over its bar")
        }
    }

    /// Somebody pulls the cable and puts it back while the photo of that is still being taken. When the cable is pulled again later,
    /// that is an event too: Power has noted that the phone was on its charger again (BACKLOG 290, the audit's 87).
    func testACablePutBackWhileThePullIsAnsweredIsNoted() throws {
        let rig = try RealTripwires([.power])
        rig.arm()
        defer { rig.phone.engine.disarm() }
        rig.phone.camera.holdStills = true
        rig.battery(becomes: .unplugged)
        XCTAssertTrue(rig.pump(until: { rig.phone.camera.stills.count == 1 }, timeout: 3), "the pull is being answered")
        let reads = rig.senses.batteryReads
        rig.battery(becomes: .charging)
        rig.pump(until: { rig.senses.batteryReads > reads }, timeout: 1)   // Power hears of it a step later; the last check judges
        rig.phone.camera.releaseStills()
        XCTAssertTrue(rig.hasAnswered(.power, 1), "one event for the pull: \(rig.incidents(.power))")
        rig.battery(becomes: .unplugged)
        XCTAssertTrue(rig.hasAnswered(.power, 2), "and one for the second pull: \(rig.incidents(.power))")
    }

    /// iOS loses track of the battery for a moment and says "unknown", and then somebody pulls the cable: that is still an event, since
    /// Power goes by the last state it knew (BACKLOG 290, the audit's 88).
    func testAnUnknownBatteryStateDoesNotForgetTheCharger() throws {
        let rig = try RealTripwires([.power])
        rig.arm()
        defer { rig.phone.engine.disarm() }
        let reads = rig.senses.batteryReads
        rig.battery(becomes: .unknown)
        XCTAssertTrue(rig.pump(until: { rig.senses.batteryReads > reads }, timeout: 2), "Power hears of it")
        XCTAssertEqual(rig.phone.engine.state, .armed, "unknown is no change - a control")
        rig.battery(becomes: .unplugged)
        XCTAssertTrue(rig.hasAnswered(.power, 1), "the pull after it: \(rig.incidents(.power))")
    }

    /// The log has at most three entries of a dead microphone for each armed session. The next armed session has its own: were they
    /// counted for as long as Malinois runs, a microphone that dies days later would leave nothing, and the owner would never learn
    /// that Sound could not hear (BACKLOG 290, the audit's 73).
    func testEachArmedSessionHasItsOwnThreeSoundOutages() throws {
        let rig = try RealTripwires([.audio])
        defer { rig.phone.engine.disarm() }
        func outage() {
            rig.hear(RealTripwires.room)
            rig.senses.microphoneUp = false
            rig.hear(-160)
            rig.senses.soundsUptime += SoundHealthTracker.threshold + 1
            rig.hear(-160)
            rig.senses.microphoneUp = true
            rig.hear(RealTripwires.room)
        }
        rig.arm()
        for _ in 1...4 { outage() }
        XCTAssertEqual(rig.entries("soundUnavailable"), 3, "at most three in one armed session - a control")
        rig.phone.engine.disarm()
        rig.arm()
        outage()
        XCTAssertEqual(rig.entries("soundUnavailable"), 1, "the next armed session has its own")
    }

    /// Vision sees only what the camera hands it, and the camera hands it pictures only when asked. Were it never asked, somebody in
    /// front of an armed phone would go unnoticed and nothing would say that Vision is blind (BACKLOG 290, the audit's 32).
    func testAnArmAsksTheCameraForPicturesExactlyWhileVisionIsOn() throws {
        for visionIsOn in [true, false] {
            let rig = try RealTripwires(visionIsOn ? [.vision] : [])
            rig.arm()
            defer { rig.phone.engine.disarm() }
            XCTAssertEqual(rig.phone.camera.visionTapRequests.last, visionIsOn, "Vision on: \(visionIsOn)")
        }
    }
}
