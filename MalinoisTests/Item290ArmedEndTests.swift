//
//  Item290ArmedEndTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 4 (docs/design/1.17/armed-session.md, Appendix D; ADR 0122): the one end of an armed
//  session or an attempt. Whatever the disarm writes goes on the terms the session was begun with, up to its last step; the
//  session's number counts no more from the disarm's first steps on; the steps keep their order; and from every stage nothing is
//  left running, marked or owed. The first two are red at their commit, the rest guards: so it was before.
//

import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item290ArmedEndTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290End")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let underWay: [SessionPhase] = [.guidedAccessCheck, .countdown, .calibrating, .card, .watching, .responding]

    // MARK: - The terms and the number

    /// The trial runs out while the phone is armed. What the disarm writes goes where the session's other entries went, whichever of
    /// its steps writes it: the session's Pro holds until the session is over, and no step has to be handed it. Red: it was taken back
    /// at the start, and an entry whose step had not been handed it stayed on the phone.
    func testWhatTheDisarmWritesGoesOnTheSessionsTerms() {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        phone.entitlements.resolveForTesting(as: .free)
        XCTAssertTrue(phone.engine.cloudAllowed, "armed on Pro - a control")
        var allowed: [String: Bool] = [:]
        let listening = phone.store.$events.sink { [engine = phone.engine] events in
            if let kind = events.first?.stateChange, allowed[kind] == nil { allowed[kind] = engine.cloudAllowed }
        }
        defer { listening.cancel() }
        phone.engine.disarm()
        XCTAssertEqual(allowed["disarmed"], true, "as \"disarmed\" is written")
        XCTAssertFalse(phone.engine.armedPro, "over with the session")
        XCTAssertFalse(phone.engine.cloudAllowed, "what comes later goes by Pro as it is now")
    }

    /// The same of another screen that is still over Malinois at the disarm: its length goes on its entry on the session's Pro, though the trial has run
    /// out meanwhile (owed since the armed session's branch met the covered screens').
    func testTheDisarmEndsAnotherScreensEntryOnTheSessionsTerms() throws {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        phone.engine.handleScenePhase(false)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.store.events.first?.stateChange == Event.coveredKind }, timeout: 4), "its entry - a control")
        let entry = try XCTUnwrap(phone.store.events.first)
        phone.entitlements.resolveForTesting(as: .free)
        var allowed: Bool?
        let listening = phone.store.$events.sink { [engine = phone.engine] events in
            if let now = events.first(where: { $0.id == entry.id }), now.endDate > now.startDate, allowed == nil { allowed = engine.cloudAllowed }
        }
        defer { listening.cancel() }
        phone.engine.disarm()
        XCTAssertEqual(allowed, true, "as its length is written")
        let kinds = phone.store.events.prefix(2).map(\.stateChange)
        XCTAssertEqual(kinds, ["disarmed", Event.coveredKind], "and \"disarmed\" comes after it")
    }

    /// The session's number counts no more before the disarm does anything else with the session: as what was tripped while the PIN was
    /// typed is marked as the owner's, an answer still to come would find its session over. Red: the number counted until after that.
    /// Nobody can meet it, the disarm being one step.
    func testTheNumberCountsNoMoreAsTheOwnersEventsAreMarked() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.disarmEntryTimeout = 30   // the pad stays open through the test
        timing.disarmEntryCeiling = 60
        timing.disarmCandidateWindow = 30
        let phone = Item290ArmedRig.phone(timing: timing)
        Item290ArmedRig.arm(phone)
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.state == .armed && Item290ArmedRig.incidents(phone.store).count == 1 },
                                           timeout: 3), "recorded while the PIN is typed - a control")
        let number = phone.engine.armSession
        var then: Int?
        let listening = phone.store.$events.sink { [engine = phone.engine] events in
            if then == nil, events.contains(where: { $0.ownerAttributed == true }) { then = engine.armSession }
        }
        defer { listening.cancel() }
        XCTAssertNil(then, "nothing marked yet - a control")
        phone.engine.disarm()
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).first?.ownerAttributed, true, "the owner's own handling - a control")
        XCTAssertEqual(try XCTUnwrap(then, "heard - a control"), number + 1, "the next attempt's already")
    }

    // MARK: - The order

    /// A tripwire that says whether it runs.
    @MainActor private final class RunningMonitor: SensorMonitor {
        let type: SensorType = .motion
        var isEnabled = true
        var sensitivity: Sensitivity = .medium
        var onTrip: ((SensorType) -> Void)?
        private(set) var runs = false
        func start() { runs = true }
        func stop() { runs = false }
        func rearm() {}
    }

    /// The phone at one moment of its disarm.
    private struct Moment: Equatable {
        var warning: Bool
        var sensorsRun: Bool
        var live: Bool
        /// The armed mark, which a launch after a stop here would find.
        var marked: Bool
        /// The name under which the log files what is written.
        var named: Bool
        var beats: Bool
        /// The screen has the brightness the owner armed with.
        var lit: Bool
        /// Home has this watch as the last one.
        var last: Bool
    }

    /// Hears a disarm, and keeps what the phone was like as "disarmed" was written, as the armed mark went and as the screens were told.
    @MainActor private final class Steps {
        private(set) var written: Moment?
        private(set) var markGone: Moment?
        private(set) var told: Moment?
        private let phone: Item290ArmedPhone
        private let motion: RunningMonitor
        private var listening: [AnyCancellable] = []
        private var token: NSObjectProtocol?

        init(_ phone: Item290ArmedPhone, _ motion: RunningMonitor) {
            self.phone = phone
            self.motion = motion
            listening.append(phone.store.$events.sink { [weak self] events in
                guard let self, self.written == nil, events.first?.stateChange == "disarmed" else { return }
                self.written = self.now()
            })
            listening.append(phone.engine.armedSessionToldForTesting.sink { [weak self] session in
                guard let self, session.phase == .disarmed else { return }
                self.told = self.now()
            })
            token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                           queue: nil) { [weak self] _ in
                guard Thread.isMainThread else { return }   // another part of iOS, on a thread of its own: not this mark
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.lookAtTheMark()
                }
            }
        }

        func finish() {
            listening = []
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
        }

        private func lookAtTheMark() {
            if markGone == nil, Item290Mark.saved()[.armed] == nil { markGone = now() }
        }

        private func now() -> Moment {
            let engine = phone.engine
            return Moment(warning: engine.alertActive, sensorsRun: motion.runs, live: engine.isLive,
                          marked: Item290Mark.saved()[.armed] != nil, named: engine.liveArmedSession != nil,
                          beats: engine.heartbeatSession != nil, lit: abs(phone.display.brightness - 0.75) < 0.001,
                          last: engine.lastArmedInterval != nil)
        }
    }

    /// Everything stops, then "disarmed" is written, while a stop would still find an armed phone; then the owner has the brightness
    /// back and the marks go; and only when all of it is done are the screens told, and Home has its line.
    func testTheEndKeepsItsOrder() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 30   // the warning is still up at the disarm
        let phone = Item290ArmedRig.phone(timing: timing, brightness: 0.75) { $0.responseMode = .alert }
        let motion = RunningMonitor()
        phone.engine.replaceMonitorForTesting(motion)
        Item290ArmedRig.arm(phone)
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.alertActive && phone.engine.state == .armed }, timeout: 3),
                      "the warning is up - a control")
        XCTAssertTrue(motion.runs, "its tripwire runs - a control")
        XCTAssertNotEqual(phone.display.brightness, 0.75, accuracy: 0.001, "not the owner's brightness - a control")
        let steps = Steps(phone, motion)
        phone.engine.disarm()
        steps.finish()
        XCTAssertEqual(steps.written, Moment(warning: false, sensorsRun: false, live: true, marked: true, named: true, beats: true,
                                             lit: false, last: false), "as \"disarmed\" is written")
        XCTAssertEqual(steps.markGone, Moment(warning: false, sensorsRun: false, live: true, marked: false, named: true, beats: true,
                                              lit: true, last: false), "as the armed mark goes")
        XCTAssertEqual(steps.told, Moment(warning: false, sensorsRun: false, live: false, marked: false, named: false, beats: false,
                                          lit: true, last: true), "as the screens are told")
    }

    // MARK: - Nothing left

    /// From the first arming screen to a trip still being answered, the end is one: no timer, no heartbeat, no mark, no name and no
    /// warning is left, the brightness is back, and a live session alone has its "disarmed" and is Home's last one. The answer that
    /// ends later changes nothing.
    func testTheEndLeavesNothingBehindFromEveryStage() {
        for stage in Self.underWay {
            let phone = Item290ArmedRig.phone(at: stage)
            let engine = phone.engine
            phone.settings.responseMode = .alert       // it warns of a trip, and looks at a network that is lost
            phone.settings.jammingResponse = true
            engine.simulateConnectivityForTesting(online: false)
            XCTAssertEqual(engine.blackoutTimer != nil, stage.isLive, "from \(stage): the network is to be looked at - a control")
            func ends() -> Int { phone.store.events.filter { $0.stateChange == "disarmed" }.count }
            let before = ends()   // the phones of one test share its log
            engine.disarm()
            XCTAssertEqual(engine.sessionPhase, .disarmed, "from \(stage)")
            XCTAssertNil(engine.armingFlow.graceTimer, "from \(stage): the countdown's timer")
            XCTAssertNil(engine.armingFlow.calibrationTimer, "from \(stage): calibration's")
            XCTAssertNil(engine.tripResponder.refractoryTimer, "from \(stage): the sweep's")
            XCTAssertNil(engine.blackoutTimer, "from \(stage): the network check's")
            XCTAssertNil(engine.heartbeatSession, "from \(stage): the heartbeats")
            XCTAssertNil(engine.liveArmedSession, "from \(stage): the name")
            XCTAssertEqual(Item290Mark.saved(), [:], "from \(stage): the marks")
            XCTAssertEqual(phone.display.brightness, 0.8, accuracy: 0.001, "from \(stage): the brightness")
            XCTAssertEqual(ends() - before, stage.isLive ? 1 : 0, "from \(stage): \"disarmed\", for a live session alone")
            XCTAssertEqual(engine.lastArmedInterval != nil, stage.isLive, "from \(stage): Home's last armed session")
            phone.camera.releaseStills()
            if stage == .responding {
                XCTAssertTrue(Item290ArmedRig.pump(until: {
                    Item290ArmedRig.incidents(phone.store).first.map { $0.mediaFilename != nil || $0.captureFailure != nil } ?? false
                }, timeout: 3), "its answer has ended - a control")
            }
            Item290ArmedRig.pump(until: { false }, timeout: 0.2)
            XCTAssertEqual(engine.sessionPhase, .disarmed, "from \(stage), later")
            XCTAssertFalse(engine.alertActive, "from \(stage), later: no warning on a disarmed phone")
        }
    }

    /// What the answers to trips kept for later is the ended session's, and goes with it: a photo to be tried again, a camera to be
    /// started again, a flood and what was counted towards one, a tripwire that waits. What an answer still under way has yet to add to
    /// its record stays for it, and so does its hold on the camera, so that arming again at once does not disturb a photo still finishing.
    func testTheEndLeavesTheResponderNothingButALateAnswersShare() {
        let phone = Item290ArmedRig.phone()
        Item290ArmedRig.arm(phone)
        let responder = phone.engine.tripResponder
        let session = phone.engine.armSession
        let record = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], sustainedCount: 3)
        phone.store.add(record)
        responder.captureRetry = MonitoringTripResponder.CaptureRetry(eventID: record.id, camera: .front, failedAt: Date(),
                                                                      cloudAllowed: true, session: session, interruptionEnded: false)
        let again = Timer.commonMode(interval: 60, repeats: false) { }
        responder.cameraRestart = again
        responder.lastCameraRuntimeErrorAt = Date()
        let quiet = Timer.commonMode(interval: 60, repeats: false) { }
        responder.sustainedClearTimer = quiet
        responder.sustainedEvent = record
        responder.lastFloodCapture = Date()
        responder.lastFloodPersist = Date()
        responder.sensorTripTimes = [.motion: [Date()]]
        responder.recentTriggerTimes = [Date()]
        responder.recentTrips = [.motion: Date()]
        responder.latchedSensors = [.motion]
        responder.tripsDuringCapture = [session: [.motion]]
        responder.wrongPINsDuringCapture = [session: 2]
        responder.cadenceCaptureBusy = true
        XCTAssertNotNil(responder.refractoryTimer, "the sweep runs - a control")

        phone.engine.disarm()

        XCTAssertNil(responder.captureRetry, "the photo to be tried again")
        XCTAssertNil(responder.cameraRestart, "the camera's start")
        XCTAssertFalse(again.isValid, "and its timer")
        XCTAssertNil(responder.lastCameraRuntimeErrorAt, "the wait between two failures")
        XCTAssertNil(responder.refractoryTimer, "the sweep")
        XCTAssertNil(responder.sustainedClearTimer, "the flood's quiet end")
        XCTAssertFalse(quiet.isValid, "and its timer")
        XCTAssertNil(responder.sustainedEvent, "the flood")
        XCTAssertNil(responder.lastFloodCapture, "its last photo")
        XCTAssertNil(responder.lastFloodPersist, "its last save")
        XCTAssertEqual(responder.sensorTripTimes, [:], "each tripwire's trips towards a flood")
        XCTAssertEqual(responder.recentTriggerTimes, [], "all of them towards one")
        XCTAssertEqual(responder.recentTrips, [:], "the trips not answered")
        XCTAssertEqual(responder.latchedSensors, [], "the tripwires that wait")
        XCTAssertEqual(responder.tripsDuringCapture, [session: [.motion]], "a late answer's trips stay")
        XCTAssertEqual(responder.wrongPINsDuringCapture, [session: 2], "and its wrong PINs")
        XCTAssertTrue(responder.cadenceCaptureBusy, "and its hold on the camera")
        responder.cadenceCaptureBusy = false
    }
}
