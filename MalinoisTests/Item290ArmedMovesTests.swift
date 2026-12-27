//
//  Item290ArmedMovesTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 3 (docs/design/1.17/armed-session.md, Appendices A to D; ADR 0122): the moves as a
//  whole Malinois makes them. A move refused leaves no timer, mark, record or change of the screen behind; the screens are told
//  once for each move, when it is done; an automatic re-arm is one from its first step; each arm counts afresh; and the names
//  the app has always asked by say what the value says. The value by itself is in Item290ArmedValueTests. Written before the
//  engine kept the value, red at that commit.
//

import Combine
import XCTest
@testable import Malinois

@MainActor
final class Item290ArmedMovesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Moves")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let stages: [SessionPhase] = [.disarmed, .guidedAccessCheck, .countdown, .calibrating, .card, .watching, .responding]

    /// What the screens are told of the armed session, from when it is made to when the test ends.
    @MainActor private final class Told {
        var phases: [SessionPhase] = []
        /// The engine's own answer at each telling, and whether it answers a trip and re-arms by itself.
        var found: [SessionPhase] = []
        var answering: [Bool] = []
        var reArming: [Bool] = []
        private var listening: AnyCancellable?

        init(_ engine: MonitoringEngine) {
            listening = engine.armedSessionToldForTesting.sink { [weak self, weak engine] session in
                guard let self, let engine else { return }
                self.phases.append(session.phase)
                self.found.append(engine.sessionPhase)
                self.answering.append(engine.tripResponder.isHandlingTrigger)
                self.reArming.append(engine.armWasAutoRecovered)
            }
        }
    }

    // MARK: - A move refused

    /// Start countdown's own step, reached from anywhere but the first arming screen (a tap that comes twice, or late): nothing of
    /// a countdown begins. An armed phone stays armed, a disarmed one disarmed. Red: it began a countdown from every stage.
    func testStartCountdownBeginsNothingFromAnotherStage() {
        for stage in Self.stages where stage != .guidedAccessCheck {
            let phone = Item290ArmedRig.phone(at: stage)
            let flow = phone.engine.armingFlow
            let timer = flow.graceTimer
            let marks = Item290Mark.saved()
            let records = phone.store.events.count
            let told = Told(phone.engine)
            phone.engine.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(phone.engine.sessionPhase, stage, "at \(stage)")
            XCTAssertTrue(flow.graceTimer === timer, "at \(stage): no timer of its own")
            XCTAssertEqual(Item290Mark.saved(), marks, "at \(stage): the marks as they were")
            XCTAssertEqual(phone.store.events.count, records, "at \(stage): no record")
            XCTAssertEqual(told.phases, [], "at \(stage): the screens are told nothing")
            phone.camera.releaseStills()
            phone.engine.disarm()
        }
    }

    /// Start countdown a second time leaves the first one's end where it is: the owner who reads "8" has eight seconds, not ten
    /// again. Red: the countdown began anew.
    func testASecondStartKeepsTheFirstDeadline() throws {
        let phone = Item290ArmedRig.phone(at: .countdown)
        let deadline = try XCTUnwrap(phone.engine.armingFlow.graceEndsAt, "it runs - a control")
        Item290ArmedRig.pump(until: { false }, timeout: 0.1)
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.armingFlow.graceEndsAt, deadline)
        phone.engine.cancelArming()
    }

    /// An ARM tap while the phone is arming or armed (one whose own check answers late) changes nothing at all: what the session has
    /// counted, its marks and the log stay as they are, and the screens are told nothing (a guard: so it was before this stage).
    func testARefusedARMTapChangesNothing() {
        let counted = SessionTally(signalLosses: 2, lapses: 3, entriesLogged: ["volume"], thermalKindsLogged: ["thermalSerious"],
                                   lastMotionTrip: Date(timeIntervalSince1970: 1_800_000_000), connectionSeen: true, bothCamerasFailed: true)
        for stage in Self.stages where stage != .disarmed {
            let phone = Item290ArmedRig.phone(at: stage)
            phone.engine.tally = counted
            phone.engine.coveredScreen.count = 4
            phone.engine.assistiveTouchWasOff = true
            phone.engine.assistiveEntriesOwed = [Event.voiceOverOnWhileArmingKind]
            let session = phone.engine.armedSession
            let marks = Item290Mark.saved()
            let log = phone.store.events
            let told = Told(phone.engine)
            phone.engine.beginArming()
            XCTAssertEqual(phone.engine.armedSession, session, "at \(stage): the session")
            XCTAssertEqual(phone.engine.tally, counted, "at \(stage): what it has counted")
            XCTAssertEqual(phone.engine.coveredScreen.count, 4, "at \(stage): the other screens over it")
            XCTAssertTrue(phone.engine.assistiveTouchWasOff, "at \(stage): AssistiveTouch, as iOS said it")
            XCTAssertEqual(phone.engine.assistiveEntriesOwed, [Event.voiceOverOnWhileArmingKind], "at \(stage): what is owed at go-live")
            XCTAssertEqual(Item290Mark.saved(), marks, "at \(stage): its marks")
            XCTAssertEqual(phone.store.events, log, "at \(stage): the log")
            XCTAssertEqual(told.phases, [], "at \(stage): the screens")
            phone.camera.releaseStills()
            phone.engine.disarm()
        }
    }

    /// A re-arm asked for while the phone is arming or armed is not begun, and stays owed: nothing says it was tried, and no mark
    /// of a re-arm's countdown is left to be read as one that was stopped. Red: its marks went before anything asked.
    func testAReArmThatCannotBeginStaysOwed() {
        for stage in Self.stages where stage != .disarmed {
            let phone = Item290ArmedRig.phone(at: stage)
            UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
            let marks = Item290Mark.saved()
            let records = phone.store.events.count
            phone.engine.performRecoveryReArm()
            XCTAssertEqual(phone.engine.sessionPhase, stage, "at \(stage)")
            XCTAssertEqual(Item290Mark.saved(), marks, "at \(stage): still owed, and no try noted")
            XCTAssertEqual(phone.store.events.count, records, "at \(stage): no record")
            XCTAssertFalse(phone.engine.armWasAutoRecovered, "at \(stage): the owner's own arm stays the owner's")
            UserDefaults.standard.removeObject(forKey: Item290Mark.reArmOwed.rawValue)
            phone.camera.releaseStills()
            phone.engine.disarm()
        }
    }

    /// A disarm with nothing armed invents nothing: no record, no completed watch, and the screen's brightness is left as the owner
    /// has it. Red: the screen went to the brightness of some earlier time.
    func testADisarmWithNothingArmedLeavesTheScreenAlone() {
        let phone = Item290ArmedRig.phone(brightness: 0.8)
        let records = phone.store.events.count
        phone.display.brightness = 0.2
        phone.engine.disarm()
        XCTAssertEqual(phone.display.brightness, 0.2, accuracy: 0.001)
        XCTAssertEqual(phone.store.events.count, records)
        XCTAssertNil(phone.engine.lastArmedInterval)
        XCTAssertEqual(phone.engine.sessionPhase, .disarmed)
    }

    // MARK: - What the screens are told

    /// An arm, a trip and the disarm: the screens are told once for each of the eight moves, in their order.
    func testTheScreensAreToldOnceForEachMove() {
        let phone = Item290ArmedRig.phone()
        let told = Told(phone.engine)
        Item290ArmedRig.arm(phone)
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3), "answered - a control")
        phone.engine.disarm()
        XCTAssertEqual(told.phases, [.guidedAccessCheck, .countdown, .calibrating, .card, .watching, .responding, .watching, .disarmed])
    }

    /// Leaving the screen before go-live and coming back are moves too, each told once; an automatic re-arm that calibrated counts as counting down meanwhile.
    func testTheScreensAreToldOfLeavingAndOfTheReturn() {
        for stage in [SessionPhase.countdown, .calibrating] {
            var timing = EngineCharacterizationTests.fastTiming
            timing.calibrationDuration = 30
            let phone = Item290ArmedRig.phone(timing: timing) { $0.gracePeriodSeconds = stage == .countdown ? 60 : 0 }
            UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
            phone.engine.performRecoveryReArm()
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == stage }, timeout: 3), "at \(stage) - a control")
            let told = Told(phone.engine)
            phone.engine.handleEnteredBackground()
            phone.engine.handleEnteredBackground()   // refused: nothing to tell
            XCTAssertEqual(told.phases, [.countdown], "it left at \(stage)")
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(told.phases, stage == .countdown ? [.countdown, .countdown] : [.countdown, .countdown, .calibrating], "back, it left at \(stage)")
            phone.engine.disarm()
        }
    }

    /// The screens themselves are told, not the tests alone, and once: the card's going changes nothing else they watch, so they draw
    /// the armed screen for this one change (a guard: so it was before this stage). A move refused gives them nothing to draw. The
    /// other moves change more that the screens watch in the same step, so only this one's telling can be counted by itself.
    func testTheCardsGoingAloneMakesTheScreensDrawAgain() {
        let phone = Item290ArmedRig.phone(at: .card)
        var drawn = 0
        let watching = phone.engine.objectWillChange.sink { _ in drawn += 1 }
        defer { watching.cancel() }
        phone.engine.goCovert()
        XCTAssertEqual(phone.engine.sessionPhase, .watching, "the armed screen - a control")
        XCTAssertEqual(drawn, 1, "once")
        drawn = 0
        phone.engine.goCovert()
        XCTAssertEqual(drawn, 0, "no card is up: refused, and nothing to draw")
        phone.engine.disarm()
    }

    /// Whoever is told of a move finds it done: the phone is where it says, an answer under way is known as one, so that no second
    /// one can begin, and once it watches again none is.
    func testWhoeverIsToldFindsTheMoveDone() {
        let phone = Item290ArmedRig.phone()
        let told = Told(phone.engine)
        Item290ArmedRig.arm(phone)
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3), "answered - a control")
        phone.engine.disarm()
        XCTAssertEqual(told.phases.count, 8, "one for each move - a control")
        XCTAssertEqual(told.found, told.phases)
        XCTAssertEqual(told.answering, told.phases.map { $0 == .responding })
    }

    /// An automatic re-arm is one from its first step on: the arming screen never shows, for a moment, as the owner's own, whose
    /// Cancel asks for no PIN.
    func testAnAutomaticReArmIsOneFromItsFirstStep() {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 60 }
        UserDefaults.standard.set(true, forKey: Item290Mark.reArmOwed.rawValue)
        let told = Told(phone.engine)
        phone.engine.performRecoveryReArm()
        XCTAssertEqual(told.phases, [.guidedAccessCheck, .countdown])
        XCTAssertEqual(told.reArming, [true, true])
        phone.engine.cancelArming()
        XCTAssertEqual(phone.engine.sessionPhase, .countdown, "Cancel does not end it")
        phone.engine.disarm()
        XCTAssertFalse(phone.engine.armWasAutoRecovered, "over with its session")
        phone.engine.beginArming()
        XCTAssertFalse(phone.engine.armWasAutoRecovered, "the owner's next arm is the owner's")
        phone.engine.cancelArming()
        XCTAssertEqual(phone.engine.sessionPhase, .disarmed)
    }

    // MARK: - The counts

    /// What one armed session has counted and written once is not held against the next: its first time off the screen is recorded
    /// again, and so is the heat of a phone that is still hot.
    func testEachArmCountsAfresh() {
        let phone = Item290ArmedRig.phone(thermal: { .serious })
        func heatRecords() -> Int { phone.store.events.filter { $0.stateChange == "thermalSerious" }.count }
        Item290ArmedRig.arm(phone)
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        phone.engine.tripNoteMotion(at: Date())
        XCTAssertEqual(phone.engine.tally.lapses, 1, "its time off the screen is counted")
        XCTAssertEqual(phone.engine.tally.thermalKindsLogged, ["thermalSerious"], "and its heat record")
        XCTAssertNotNil(phone.engine.tally.lastMotionTrip, "and when Motion last tripped")
        XCTAssertTrue(phone.engine.tally.connectionSeen, "and that a network was seen")
        XCTAssertEqual(heatRecords(), 1, "written once - a control")
        // The rest as a session that met everything leaves them, so that none can be forgotten.
        phone.engine.tally.signalLosses = 4
        phone.engine.tally.networkLosses = 3
        phone.engine.tally.guidedAccessWhileArming = true
        phone.engine.tally.entriesLogged = ["volume"]
        phone.engine.tally.bothCamerasFailed = true
        for (count, fresh) in zip(Mirror(reflecting: phone.engine.tally).children, Mirror(reflecting: SessionTally()).children) {
            XCTAssertNotEqual("\(count.value)", "\(fresh.value)", "\(count.label ?? "a count") is filled - a control")
        }
        phone.engine.disarm()
        phone.engine.beginArming()
        XCTAssertEqual(phone.engine.tally, SessionTally(), "the next arm's first screen")
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 5), "armed again - a control")
        XCTAssertEqual(heatRecords(), 2, "the next armed session has its own")
        phone.engine.disarm()
    }

    // MARK: - Test Sensors

    /// Test Sensors shows an owner on Pro its Pro rows to its end, even when the trial runs out meanwhile, and lends that answer to
    /// nothing else: what goes to iCloud goes by an armed session's Pro, or by Pro as it is now. Red: it was lent to uploads.
    func testTestSensorsKeepsItsProToItself() {
        let phone = Item290ArmedRig.phone {
            $0.cameraPosition = .both
            $0.enabledSensors = [.touch, .motion, .audio]
        }
        phone.engine.startDryRun()
        XCTAssertTrue(phone.engine.dryRunActive, "Test Sensors runs - a control")
        XCTAssertEqual(phone.engine.monitors[.audio]?.isEnabled, true, "Sound, Pro's, among its rows - a control")
        phone.entitlements.resolveForTesting(as: .free)
        phone.engine.applyEnabledAndSensitivity()   // were the switches applied again, by the visit's Pro
        XCTAssertEqual(phone.engine.effectiveCameraPosition, .both, "its rows go on as they were opened")
        XCTAssertEqual(phone.engine.monitors[.audio]?.isEnabled, true, "Sound among them")
        XCTAssertFalse(phone.engine.armedPro, "no armed session has Pro")
        XCTAssertFalse(phone.engine.cloudAllowed, "and nothing goes to iCloud on the test's account")
        phone.engine.stopDryRun()
        XCTAssertEqual(phone.engine.effectiveCameraPosition, .front, "over with the test")
    }

    /// A start of both cameras that fails in Test Sensors is that visit's, and one that failed in an armed session is that
    /// session's: neither says anything about the other. Red: one value stood for both.
    func testBothCamerasFailingInTestSensorsIsThatVisitsAlone() {
        let phone = Item290ArmedRig.phone()
        phone.engine.startDryRun()
        phone.engine.noteBothCamerasFailed()
        XCTAssertFalse(phone.engine.tally.bothCamerasFailed, "nothing of an armed session's")
        XCTAssertEqual(phone.engine.testSensorsVisit?.bothCamerasFailed, true, "the visit knows it")
        phone.engine.stopDryRun()
        Item290ArmedRig.arm(phone)
        XCTAssertFalse(phone.engine.tally.bothCamerasFailed, "the arm tries both")
        phone.engine.noteBothCamerasFailed()
        XCTAssertTrue(phone.engine.tally.bothCamerasFailed, "and counts its own")
        phone.engine.disarm()
        phone.engine.startDryRun()
        XCTAssertTrue(phone.engine.tally.bothCamerasFailed, "a visit leaves it alone")
        XCTAssertEqual(phone.engine.testSensorsVisit?.bothCamerasFailed, false, "and tries both itself")
        phone.engine.stopDryRun()
    }

    // MARK: - The older names

    /// Each name the app has always asked by says what the value says, at every stage; the ID the log and the heartbeats keep is
    /// the live session's own.
    func testTheOlderNamesSayWhatTheValueSays() {
        for stage in Self.stages {
            let phone = Item290ArmedRig.phone(at: stage)
            let engine = phone.engine
            let session = engine.armedSession
            XCTAssertEqual(session.phase, stage, "at \(stage)")
            XCTAssertEqual(engine.state, stage.state, "at \(stage)")
            XCTAssertEqual(engine.sessionPhase, stage, "at \(stage)")
            XCTAssertEqual(session.watch != nil, stage.isLive, "at \(stage): an ID and a start while live, and only then")
            XCTAssertEqual(engine.armedSince, session.watch?.since, "at \(stage)")
            XCTAssertEqual(engine.liveArmedSession, session.watch?.id, "at \(stage)")
            XCTAssertEqual(engine.heartbeatSession, session.watch?.id, "at \(stage)")
            XCTAssertEqual(engine.showingCalibrationReview, stage == .card, "at \(stage)")
            XCTAssertEqual(engine.tripResponder.isHandlingTrigger, stage == .responding, "at \(stage)")
            XCTAssertEqual(engine.armedPro, stage.isUnderWay, "at \(stage): Pro as this arm took it")
            XCTAssertEqual(engine.armingFlow.graceEndsAt != nil, stage == .countdown, "at \(stage)")
            XCTAssertEqual(engine.armSession, session.number, "at \(stage)")
            phone.camera.releaseStills()
            engine.disarm()
        }
    }
}
