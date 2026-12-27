//
//  Item290ArmedSessionTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 1 (docs/design/1.17/armed-session.md, section 5): what an armed session does today
//  that nothing held, before its state is gathered into one value. The first completed watch kept on Home through later
//  cancels (test 4); a trip taken in just before the right PIN (test 5); a flood that goes on (test
//  6); the first checks under the Calibrated card (test 7); the brightness given back (test 8); the cover and the quiet
//  notifications (test 9). And the silent siren's entry in iCloud (test 2), written before its fix and red at that commit.
//  The rest is true of 1.16.1's code.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290ArmedSessionTests: XCTestCase {
    nonisolated private static let walkthroughSeenKey = "com.malinois.onboarding.seenGuidedAccessPrompt"
    // Read and written by setUp and tearDown alone, which XCTest runs on the main thread, one test at a time.
    nonisolated(unsafe) private var walkthroughSeen: Any?

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Session")
        walkthroughSeen = UserDefaults.standard.object(forKey: Self.walkthroughSeenKey)
        UserDefaults.standard.set(true, forKey: Self.walkthroughSeenKey)
    }

    override func tearDown() {
        if let walkthroughSeen { UserDefaults.standard.set(walkthroughSeen, forKey: Self.walkthroughSeenKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.walkthroughSeenKey) }
        walkthroughSeen = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item290ArmedRig.pump(until: condition, timeout: timeout)
    }

    // MARK: - Test 8: the brightness you armed with

    /// The level is read on the first arming screen, while the owner looks at it. The phone is then laid face down and iOS dims the
    /// screen; the disarm gives back the first screen's level, not the dimmed one.
    func testTheFirstScreensBrightnessComesBackAtTheDisarm() {
        let phone = Item290ArmedRig.phone(brightness: 0.8)
        phone.engine.beginArming()
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "the first screen - a control")
        phone.display.brightness = 0.05   // face down, in the dark: iOS dims it
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 5), "armed - a control")
        XCTAssertEqual(phone.display.brightness, 0, "black while armed - a control")
        phone.engine.disarm()
        XCTAssertEqual(phone.display.brightness, 0.8, accuracy: 0.001, "the level the owner armed with")
    }

    /// Each arm reads it afresh.
    func testTheNextArmReadsTheBrightnessAfresh() {
        let phone = Item290ArmedRig.phone(brightness: 0.8)
        Item290ArmedRig.arm(phone)
        phone.engine.disarm()
        phone.display.brightness = 0.6   // the owner turns it down
        Item290ArmedRig.arm(phone)
        phone.engine.disarm()
        XCTAssertEqual(phone.display.brightness, 0.6, accuracy: 0.001, "the second arm's level")
    }

    /// A very dim level comes back at 0.4, so that the phone never looks dead after a disarm.
    func testAVeryDimScreenComesBackReadable() {
        let phone = Item290ArmedRig.phone(brightness: 0.1)
        Item290ArmedRig.arm(phone)
        phone.engine.disarm()
        XCTAssertEqual(phone.display.brightness, 0.4, accuracy: 0.001)
    }

    /// Off the screen the phone has its own brightness, and back on it the armed screen is black again.
    func testOffTheScreenThePhoneHasItsBrightness() {
        let phone = Item290ArmedRig.phone(brightness: 0.8)
        Item290ArmedRig.arm(phone)
        phone.engine.handleScenePhase(false)
        XCTAssertEqual(phone.display.brightness, 0.8, accuracy: 0.001, "not left black for the other apps")
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.display.brightness, 0, "black again")
        phone.engine.disarm()
    }

    /// Stopped while armed, the screen is left black; the next launch gives back the level the owner armed with.
    func testAfterAStopTheLaunchGivesTheBrightnessBack() throws {
        let phone = Item290ArmedRig.phone(brightness: 0.8)
        Item290ArmedRig.arm(phone)
        phone.store.drainIOForTesting()
        let stop = Item290Stop.now(after: "armed", in: try XCTUnwrap(EventStore.rootOverrideForTesting))
        phone.engine.disarm()
        let (next, _) = try Item290ArmedRig.launch(after: stop, unlocked: false)
        next.display.brightness = 0   // as the stop left it
        next.engine.handleScenePhase(true)
        XCTAssertEqual(next.display.brightness, 0.8, accuracy: 0.001)
    }

    // MARK: - Test 4: a completed watch, then a cancel

    /// "Last armed" on Home stays when the next attempt is cancelled, on its way and after, wherever it is cancelled: the owner
    /// still reads when the phone was last protected.
    func testACancelledAttemptLeavesTheLastCompletedWatch() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 0.6
        let phone = Item290ArmedRig.phone(timing: timing)
        Item290ArmedRig.arm(phone)
        phone.engine.disarm()
        let last = try XCTUnwrap(phone.engine.lastArmedInterval, "a completed watch - a control")
        let length = try XCTUnwrap(phone.engine.lastArmedDuration, "and its length - a control")
        for place in ["the first screen", "the countdown", "calibration"] {
            phone.settings.gracePeriodSeconds = place == "calibration" ? 0 : 60
            phone.engine.beginArming()
            if place != "the first screen" { phone.engine.confirmGuidedAccessAndStartGrace() }
            let there: SessionPhase = place == "the first screen" ? .guidedAccessCheck : place == "the countdown" ? .countdown : .calibrating
            XCTAssertTrue(pump(until: { phone.engine.sessionPhase == there }, timeout: 3), "at \(place) - a control")
            XCTAssertEqual(phone.engine.lastArmedDuration, length, "its length, at \(place)")
            phone.engine.cancelArming()
            XCTAssertEqual(phone.engine.state, .disarmed, "cancelled at \(place) - a control")
            XCTAssertEqual(phone.engine.lastArmedDuration, length, "its length, cancelled at \(place)")
            XCTAssertEqual(phone.engine.lastArmedInterval?.start, last.start, "its start, cancelled at \(place)")
            XCTAssertEqual(phone.engine.lastArmedInterval?.end, last.end, "its end, cancelled at \(place)")
        }
        XCTAssertEqual(phone.store.events.filter { $0.stateChange == "disarmed" }.count, 1, "a cancel is no disarm")
    }

    /// With no completed watch a cancel makes none.
    func testACancelWithNoCompletedWatchShowsNone() {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 60 }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "the countdown runs - a control")
        phone.engine.cancelArming()
        XCTAssertNil(phone.engine.lastArmedDuration)
        XCTAssertNil(phone.engine.lastArmedInterval)
    }

    /// The Guided Access walkthrough is offered after a watch that the owner has seen run without Guided Access, never after a
    /// cancel (a guard: since the small fixes only a live watch's disarm offers it).
    func testACancelOffersNoWalkthrough() {
        UserDefaults.standard.set(false, forKey: Self.walkthroughSeenKey)
        let phone = Item290ArmedRig.phone()
        phone.engine.simulateGuidedAccessForTesting(on: true)
        Item290ArmedRig.arm(phone)
        phone.engine.disarm()
        XCTAssertFalse(phone.engine.guidedAccessWalkthroughDue, "armed under Guided Access: nothing to teach - a control")
        phone.engine.simulateGuidedAccessForTesting(on: false)
        phone.settings.gracePeriodSeconds = 60
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertEqual(phone.engine.state, .arming, "the countdown runs - a control")
        phone.engine.cancelArming()
        XCTAssertFalse(phone.engine.guidedAccessWalkthroughDue, "a cancelled countdown offers none")
        phone.settings.gracePeriodSeconds = 0
        Item290ArmedRig.arm(phone)
        phone.engine.disarm()
        XCTAssertTrue(phone.engine.guidedAccessWalkthroughDue, "a completed watch without Guided Access does - a control")
    }

    // MARK: - Test 5: a trip taken in just before the right PIN

    // A trip's record is made in the trip's own step, since stage 6 (the design's section 4, rows 2 and 8), and its photo is asked for a moment later: by
    // then the right PIN can have ended the armed session. Red before that: the record came after the PIN too.

    /// A phone whose camera takes one photo at a trip, and which then warns on its screen.
    private func phoneWithACamera(timing: EngineTiming = EngineCharacterizationTests.fastTiming) -> Item290ArmedPhone {
        Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
            $0.cameraReadiness = .batterySaver
            $0.illumination = .off
            $0.responseMode = .alert
        }
    }

    /// The trip is on record at once, before the "disarmed" entry, under its session's name; no photo is taken, and the record says that monitoring
    /// was disarmed.
    func testATripJustBeforeTheDisarmIsKeptWithoutAPhoto() throws {
        let phone = phoneWithACamera()
        Item290ArmedRig.arm(phone)
        let session = try XCTUnwrap(phone.engine.liveArmedSession, "the live session - a control")
        phone.engine.handleTrip(.touch)
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).count, 1, "on record in its own step")
        phone.engine.disarm()
        XCTAssertTrue(pump(until: { Item290ArmedRig.incidents(phone.store).first?.captureFailure != nil }, timeout: 5), "its record")
        let incidents = Item290ArmedRig.incidents(phone.store)
        XCTAssertEqual(incidents.count, 1)
        XCTAssertEqual(incidents.first?.armedSession, session.uuidString, "under its session's name")
        XCTAssertEqual(incidents.first?.captureFailure, CaptureFailureReason.disarmed.rawValue, "why it has no photo")
        XCTAssertEqual(phone.camera.stills.count, 0, "no photo of whoever disarmed the phone")
        let order = phone.store.events.map(\.id)   // newest first
        let trip = try XCTUnwrap(incidents.first.flatMap { order.firstIndex(of: $0.id) })
        let disarmed = try XCTUnwrap(phone.store.events.firstIndex { $0.stateChange == "disarmed" })
        XCTAssertGreaterThan(trip, disarmed, "the record comes before \"disarmed\"")
        XCTAssertEqual(phone.engine.state, .disarmed)
        XCTAssertFalse(phone.engine.alertActive, "no warning on a disarmed phone")
    }

    /// Tripped while the PIN is typed, the trip is marked as the owner's, also when it is taken in with the last key.
    func testATripWithTheLastKeyIsMarkedAsTheOwners() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.disarmEntryTimeout = 30   // the pad stays open through the test
        timing.disarmEntryCeiling = 60
        timing.disarmCandidateWindow = 30
        let phone = Item290ArmedRig.phone(timing: timing)
        Item290ArmedRig.arm(phone)
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { phone.engine.state == .armed && Item290ArmedRig.incidents(phone.store).count == 1 }, timeout: 3),
                      "recorded while the PIN is typed - a control")
        phone.engine.disarm()
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).first?.ownerAttributed, true, "the owner's own handling - a control")

        Item290ArmedRig.arm(phone)
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)
        phone.engine.disarm()   // in the same step
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).count, 2, "on record")
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).first?.ownerAttributed, true, "marked as the first is")
    }

    /// The PIN pad is open as Malinois leaves the screen: whoever opened it need not be who comes back. The pad is closed at the return, so the right PIN on the next one
    /// marks nothing as the owner's of what came before the departure, nor the cable, pulled while Malinois was away and noticed at the return; what comes under the
    /// new pad is marked. Red: the first pad was still open, and the PIN on it marked both.
    func testATimeAwayClosesThePINPad() throws {
        for typed in [false, true] {
            let what = "typed on: \(typed)"
            let phone = phoneWithAPad { $0.enabledSensors = [.touch, .motion, .power] }
            let power = try XCTUnwrap(phone.engine.monitorForTesting(.power) as? PowerMonitor)
            var battery = UIDevice.BatteryState.charging
            power.batteryStateProvider = { battery }
            Item290ArmedRig.arm(phone)
            let earlier = Set(phone.store.events.map(\.id))
            let incidents = { Item290ArmedRig.incidents(phone.store).filter { !earlier.contains($0.id) }.reversed().map { $0 } }
            phone.engine.beginDisarmEntry()
            if typed { phone.engine.noteDisarmActivity() }
            phone.engine.handleTrip(.motion)
            XCTAssertTrue(pump(until: { phone.engine.sessionPhase == .watching && incidents().count == 1 }, timeout: 3), "before the departure - a control, \(what)")
            leave(phone)
            battery = .unplugged
            phone.engine.handleScenePhase(true)
            XCTAssertFalse(phone.engine.disarmEntryActive, "closed, \(what)")
            XCTAssertTrue(pump(until: { phone.engine.sessionPhase == .watching && incidents().count == 2 }, timeout: 3), "the cable - a control, \(what)")
            if !phone.engine.disarmEntryActive { phone.engine.beginDisarmEntry() }
            phone.engine.handleTrip(.motion)
            XCTAssertTrue(pump(until: { phone.engine.sessionPhase == .watching && incidents().count == 3 }, timeout: 3), "under the new pad - a control, \(what)")
            phone.engine.disarm()
            XCTAssertEqual(incidents().map(\.triggeredSensors), [[.motion], [.power], [.motion]], "a control, \(what)")
            XCTAssertEqual(incidents().map { $0.ownerAttributed == true }, [false, false, true], what)
        }
    }

    /// In Alert a trip's message waits while somebody types. If Malinois leaves the screen then, it is not started off the screen, where nobody sees it, but shows at
    /// the return. Red: it waited on, under the pad that was still open.
    func testAMessageThatWaitedForThePadShowsAtTheReturn() {
        let phone = phoneWithAPad { $0.responseMode = .alert }
        Item290ArmedRig.arm(phone)
        phone.engine.beginDisarmEntry()
        phone.engine.noteDisarmActivity()
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3), "answered - a control")
        XCTAssertFalse(phone.engine.alertActive, "it waits - a control")
        leave(phone)
        XCTAssertFalse(phone.engine.alertActive, "not off the screen")
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(phone.engine.alertActive, "at the return")
        phone.engine.disarm()
    }

    /// Control Centre, the notification shade or a banner takes no pad away: Malinois never left the screen (a guard).
    func testAPadStaysOpenWhereMalinoisNeverLeftTheScreen() {
        let phone = phoneWithAPad()
        Item290ArmedRig.arm(phone)
        phone.engine.beginDisarmEntry()
        phone.engine.handleScenePhase(false)
        phone.engine.handleScenePhase(true)
        XCTAssertTrue(phone.engine.disarmEntryActive)
        phone.engine.disarm()
    }

    /// A phone whose PIN pad stays open by itself through the test.
    private func phoneWithAPad(_ configure: (AppSettings) -> Void = { _ in }) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        (timing.disarmEntryTimeout, timing.disarmEntryCeiling, timing.disarmCandidateWindow) = (60, 60, 60)
        (timing.disarmActivityGrace, timing.disarmWarningCap, timing.alertDuration) = (60, 60, 60)
        return Item290ArmedRig.phone(timing: timing, configure)
    }

    /// Malinois leaves the screen, as for the lock button.
    private func leave(_ phone: Item290ArmedPhone) {
        phone.engine.handleScenePhase(false)
        phone.engine.handleEnteredBackground()
    }

    /// Armed again in the same step: a photo is taken only for the armed session that is live, so the old trip takes none on the new arming screen, where it
    /// would most likely be of the owner. Red: it did.
    func testATripFromBeforeTheDisarmTakesNoPhotoOnTheNextArmingScreen() throws {
        let phone = phoneWithACamera()
        Item290ArmedRig.arm(phone)
        let session = try XCTUnwrap(phone.engine.liveArmedSession, "the live session - a control")
        phone.engine.handleTrip(.touch)
        phone.engine.disarm()
        phone.engine.beginArming()
        XCTAssertTrue(pump(until: { Item290ArmedRig.incidents(phone.store).first?.captureFailure != nil }, timeout: 5), "the trip is done with")
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).first?.captureFailure, CaptureFailureReason.disarmed.rawValue, "why it has no photo")
        XCTAssertEqual(phone.camera.stills.count, 0)
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).first?.armedSession, session.uuidString, "the old session's")
        XCTAssertEqual(phone.engine.state, .guidedAccessCheck, "the first arming screen stays")
        phone.engine.cancelArming()
    }

    /// The trip that makes a flood, taken in just before the right PIN: the flood is recorded and its warning raised in the trip's own step, so the
    /// disarm ends both. Red: the warning came up on the disarmed phone.
    func testAFloodJustBeforeTheDisarmRaisesNoWarningOnADisarmedPhone() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 1
        let phone = Item290ArmedRig.phone(timing: timing) { $0.jammingResponse = true }
        Item290ArmedRig.arm(phone)
        for trip in 1...MonitoringEngine.floodTripThreshold {
            phone.engine.handleTrip(.motion)
            XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 3), "trip \(trip) answered - a control")
        }
        XCTAssertNil(phone.engine.escalation, "no flood yet - a control")
        phone.engine.handleTrip(.motion)
        XCTAssertEqual(phone.engine.escalation, .flood, "in the trip's own step")
        phone.engine.disarm()
        XCTAssertNil(phone.engine.escalation, "over with the PIN")
        XCTAssertFalse(pump(until: { phone.engine.alertActive }, timeout: 0.7), "and none comes after it")
        XCTAssertEqual(phone.engine.state, .disarmed)
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).first?.sustainedCount, 1, "the flood is on record")
    }

    /// A wrong PIN just before the right one stays on the record, with no photo and, typed on no open pad here, no mark of the owner's: what was
    /// taken in is always finished.
    func testAWrongPINJustBeforeTheRightOneIsKept() throws {
        let phone = phoneWithACamera()
        Item290ArmedRig.arm(phone)
        let session = try XCTUnwrap(phone.engine.liveArmedSession, "the live session - a control")
        phone.engine.noteWrongDisarmPIN()
        phone.engine.disarm()
        XCTAssertTrue(pump(until: { Item290ArmedRig.incidents(phone.store).first?.captureFailure != nil }, timeout: 5), "its record")
        let incidents = Item290ArmedRig.incidents(phone.store)
        XCTAssertEqual(incidents.map(\.wrongPINCount), [1])
        XCTAssertEqual(incidents.first?.armedSession, session.uuidString)
        XCTAssertEqual(phone.camera.stills.count, 0)
        XCTAssertNotEqual(incidents.first?.ownerAttributed, true)
    }

    // MARK: - Test 6: a flood that goes on

    /// A phone in a flood that has its record, its Motion one that latches. No sweep frees it, and the flood ends in no test.
    private func phoneInAFlood(_ configure: (AppSettings) -> Void = { _ in }) throws -> (Item290ArmedPhone, Item290LatchingMonitor, UUID) {
        var timing = EngineCharacterizationTests.fastTiming
        timing.refractorySweepInterval = 60   // what frees a tripwire here is the trip's own answer
        timing.sustainedIdleClear = 30
        timing.floodCaptureInterval = 60
        timing.blackoutDebounce = 60
        let phone = Item290ArmedRig.phone(timing: timing, configure)
        let motion = Item290LatchingMonitor(type: .motion)
        phone.engine.replaceMonitorForTesting(motion)
        Item290ArmedRig.arm(phone)
        for trip in 1...(MonitoringEngine.floodTripThreshold + 1) {
            XCTAssertTrue(motion.move(), "trip \(trip) is heard - a control")
            XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 3), "trip \(trip) answered - a control")
        }
        let flood = try XCTUnwrap(phone.engine.liveFloodAnchorID, "the flood has its record - a control")
        return (phone, motion, flood)
    }

    /// Someone goes on moving the phone. Each later trip is counted on the flood's one record, and in the same step the tripwire is
    /// freed and takes its new resting place, so that the next movement is heard. No new answer begins: the phone stays "watching".
    func testEachLaterTripOfAFloodFreesTheTripwireForTheNext() throws {
        let (phone, motion, flood) = try phoneInAFlood()
        let incidents = Item290ArmedRig.incidents(phone.store).count
        for count in 2...6 {
            let before = motion.restingPlaces
            XCTAssertTrue(motion.move(), "movement \(count) of the flood is heard")
            XCTAssertEqual(phone.engine.sessionPhase, .watching, "movement \(count): no answer of its own")
            XCTAssertFalse(motion.latched, "movement \(count): the tripwire is free again")
            XCTAssertEqual(motion.restingPlaces, before + 1, "movement \(count): from its new resting place")
            XCTAssertTrue(phone.engine.tripResponder.latchedSensors.isEmpty, "movement \(count): nothing waits for a sweep")
            XCTAssertEqual(phone.store.events.first { $0.id == flood }?.sustainedCount, count, "counted")
        }
        XCTAssertEqual(Item290ArmedRig.incidents(phone.store).count, incidents, "on one record")
        phone.engine.disarm()
    }

    /// The network is looked at again with each later trip too: a loss whose check was not possible is not forgotten in a flood. A check that still waits is left as it
    /// is: put in place of it at each trip, it was put off for as long as the trips came. Red.
    func testEachLaterTripOfAFloodLooksAtTheNetworkAgain() throws {
        let (phone, motion, _) = try phoneInAFlood { $0.jammingResponse = true }
        XCTAssertTrue(phone.engine.connectionSeenWhileArmed, "a network was seen while armed - a control")
        phone.engine.simulateConnectivityForTesting(online: false)
        let first = try XCTUnwrap(phone.engine.blackoutTimer, "the loss's check waits - a control")
        XCTAssertTrue(motion.move(), "the flood goes on - a control")
        XCTAssertTrue(phone.engine.blackoutTimer === first, "the check that waits stays")
        XCTAssertTrue(first.isValid)
        first.fire()   // its time comes, and the phone has just moved: no alarm
        Item290ArmedRig.pump(until: { false }, timeout: 0.05)
        XCTAssertNotEqual(phone.engine.escalation, .blackout, "none - a control")
        XCTAssertTrue(motion.move(), "the flood goes on - a control")
        let second = try XCTUnwrap(phone.engine.blackoutTimer, "the check after the trip")
        XCTAssertFalse(first === second, "looked at again")
        XCTAssertTrue(second.isValid)
        phone.engine.disarm()
    }

    /// A phone at rest whose network is gone has its alarm in time, however quickly the trips of a flood follow one another. Red: each put the check off.
    func testAFloodDoesNotPutTheNetworksCheckOff() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 0.4
        timing.sustainedIdleClear = 30
        let phone = Item290ArmedRig.phone(timing: timing) { $0.jammingResponse = true }
        Item290ArmedRig.arm(phone)
        for number in 1...11 {
            phone.engine.handleTrip(.touch)
            XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3), "trip \(number) is answered - a control")
        }
        XCTAssertNotNil(phone.engine.liveFloodAnchorID, "a flood - a control")
        phone.engine.simulateConnectivityForTesting(online: false)
        let end = Date().addingTimeInterval(1.5)
        while Date() < end, phone.engine.escalation != .blackout {
            phone.engine.handleTrip(.touch)
            Item290ArmedRig.pump(until: { false }, timeout: 0.01)
        }
        XCTAssertEqual(phone.engine.escalation, .blackout, "its alarm, while the flood goes on")
        XCTAssertTrue(phone.store.events.contains(where: \.isSignalLoss), "and its record")
        phone.engine.disarm()
    }

    // MARK: - Test 7: the first checks under the card

    /// What was heard of the heartbeats, with the part of the session each was sent in.
    @MainActor private final class Heard {
        var beats: [(beat: HeartbeatBeat, phase: SessionPhase)] = []
    }

    /// The first heartbeat, a phone already hot and a battery already low are told the moment the sensors run, under the Calibrated
    /// card, and name the armed session. A check that took the card for calibration would tell none of them.
    func testTheFirstChecksUnderTheCardSeeALiveSession() throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationReview = 60   // the card stays through the test
        let phone = Item290ArmedRig.phone(timing: timing, thermal: { .serious })
        phone.engine.batteryForTesting = { (level: 0.15, state: .unplugged) }
        let heard = Heard()
        phone.engine.beatSendForTesting = { [weak engine = phone.engine] beat in
            heard.beats.append((beat: beat, phase: engine?.sessionPhase ?? .disarmed))
            return true
        }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { phone.engine.showingCalibrationReview }, timeout: 5), "the card is up - a control")
        XCTAssertEqual(phone.engine.sessionPhase, .card, "and stays - a control")
        let armed = try XCTUnwrap(phone.store.events.first { $0.stateChange == "armed" }, "armed - a control")
        let told = phone.store.events.filter { $0.isStateChange }
        XCTAssertEqual(told.reversed().map(\.stateChange), ["armed", "thermalSerious", Event.batteryLow20Kind], "told under the card, in order")
        XCTAssertEqual(Set(told.map(\.armedSession)), [armed.id.uuidString], "each in the armed session")
        XCTAssertTrue(pump(until: { !heard.beats.isEmpty }, timeout: 3), "the first heartbeat, under the card")
        XCTAssertEqual(heard.beats.first?.beat.session, armed.id, "of this session")
        XCTAssertEqual(heard.beats.first?.beat.sequence, 1)
        XCTAssertEqual(heard.beats.first?.phase, .card)
        phone.engine.disarm()
    }

    // MARK: - Test 9: the black cover and the quiet notifications

    /// From the countdown to the disarm the app switcher shows black, and an alert that arrives while Malinois is open shows no
    /// banner and makes no sound. Not on the first arming screen, where the owner still reads; and no more once disarmed.
    func testTheCoverAndTheQuietNotificationsFollowTheSession() {
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationDuration = 0.5
        timing.calibrationReview = 0.5
        let phone = Item290ArmedRig.phone(timing: timing)
        phone.engine.beginArming()
        expect(covered: false, "the first screen", phone.engine.sessionPhase == .guidedAccessCheck)
        phone.engine.confirmGuidedAccessAndStartGrace()
        expect(covered: true, "the countdown", phone.engine.sessionPhase == .countdown)
        expect(covered: true, "calibration", pump(until: { phone.engine.sessionPhase == .calibrating }, timeout: 3))
        expect(covered: true, "the Calibrated card", pump(until: { phone.engine.sessionPhase == .card }, timeout: 3))
        expect(covered: true, "the armed screen", pump(until: { phone.engine.sessionPhase == .watching }, timeout: 3))
        phone.engine.handleTrip(.motion)
        expect(covered: true, "a trip's answer", phone.engine.sessionPhase == .responding)
        phone.engine.disarm()
        expect(covered: false, "disarmed", phone.engine.sessionPhase == .disarmed)
    }

    /// A cancel takes them off, and the automatic re-arm's countdown puts them on as the owner's does.
    func testACancelTakesTheCoverOffAndAReArmPutsItOn() throws {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 60 }
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        expect(covered: true, "the countdown", phone.engine.sessionPhase == .countdown)
        phone.engine.cancelArming()
        expect(covered: false, "cancelled", phone.engine.sessionPhase == .disarmed)
        let owed = Item290Stop(after: "a launch that never came on screen", marks: [.reArmOwed: NSNumber(value: true)],
                               journal: nil, log: nil)
        let (next, _) = try Item290ArmedRig.launch(after: owed, entitlements: ProEntitlements(resolvedAs: .trial))
        expect(covered: true, "the re-arm's countdown", pump(until: { next.engine.sessionPhase == .countdown }, timeout: 3))
        next.engine.disarm()
        expect(covered: false, "the re-arm stopped with the PIN", next.engine.sessionPhase == .disarmed)
    }

    private func expect(covered: Bool, _ place: String, _ there: Bool, line: UInt = #line) {
        XCTAssertTrue(there, "at \(place) - a control", line: line)
        XCTAssertEqual(PrivacyCover.shared.isCovert, covered, "the black cover, at \(place)", line: line)
        // The answer iOS gets for an alert that arrives now. (That iOS asks for it is `willPresent`'s one line: a test cannot make
        // the notification it is handed.)
        XCTAssertEqual(AppDelegate.presentationNow() == [.list], covered, "quiet notifications, at \(place)", line: line)
    }

    // MARK: - Test 2: the silent siren's entry in iCloud

    /// An armed session on Pro whose siren could not sound, as `refuse` makes it, disarmed while its warning is up. `proEnds`: the
    /// trial ran out meanwhile. Answers the names under which the siren's entry and "disarmed" go to iCloud, and what got there.
    private func disarmedWithASilentSiren(pro: Bool = true, proEnds: Bool = true, backup: Bool = true, kind: String,
                                          _ refuse: (SirenPlayer) -> Void) async throws
        -> (phone: Item265Phone, siren: String, disarmed: String) {
        var timing = EngineCharacterizationTests.fastTiming
        timing.alertDuration = 30   // the warning is still up at the disarm
        let phone = try await Item265Rig.phone(pro: pro, timing: timing, configure: {
            $0.gracePeriodSeconds = 0
            $0.enabledSensors = [.touch, .motion]
            $0.triggerMode = .any
            $0.responseMode = .siren
            $0.sirenRampUp = false
            $0.cloudBackup = backup
        })
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed, "armed - a control")
        refuse(phone.engine.siren)
        phone.engine.handleTrip(.motion)
        let asked = await Item265Rig.waitUntil(timeout: 3) { phone.engine.siren.soundRequestsForTesting >= 1 }
        XCTAssertTrue(asked, "the siren is asked to sound, and does not - a control")
        if proEnds { phone.entitlements.resolveForTesting(as: .free) }
        phone.engine.disarm()
        let siren = try XCTUnwrap(phone.store.events.first { $0.stateChange == kind }, "the siren's entry in the log - a control")
        let disarmed = try XCTUnwrap(phone.store.events.first { $0.stateChange == "disarmed" }, "\"disarmed\" in the log - a control")
        XCTAssertEqual(siren.armedSession, disarmed.armedSession, "of one armed session - a control")
        return (phone, CloudExfiltrator.cloudRecordName(for: siren), CloudExfiltrator.cloudRecordName(for: disarmed))
    }

    /// Whether `record` reaches iCloud within `seconds`.
    private func reaches(_ phone: Item265Phone, _ record: String, within seconds: TimeInterval = 5) async -> Bool {
        await Item265Rig.waitUntil(timeout: seconds) { phone.saves.landed.contains(record) }
    }

    /// The trial runs out while the phone is armed, and its siren could not sound: a call had the audio, say. Whoever looks from
    /// another device reads that the phone was disarmed, and must read that its siren was silent too. Red: the entry stayed on the
    /// phone ("Local only"), since the disarm had let go of the session's Pro before it was written.
    func testASirenThatACallKeptSilentIsToldInICloudThoughProEnded() async throws {
        let found = try await disarmedWithASilentSiren(kind: Event.sirenNotSoundedKind) { $0.activationFailuresForTesting = 1_000 }
        let disarmed = await reaches(found.phone, found.disarmed)
        XCTAssertTrue(disarmed, "\"disarmed\" reaches iCloud - a control")
        let siren = await reaches(found.phone, found.siren)
        XCTAssertTrue(siren, "the silent siren's entry, on the terms of \"disarmed\"")
    }

    /// The same for a siren that did not start and gave no reason. Red: the same.
    func testASirenThatDidNotStartIsToldInICloudThoughProEnded() async throws {
        let found = try await disarmedWithASilentSiren(kind: Event.sirenNotSoundedNoCauseKind) { $0.playFailuresForTesting = 1_000 }
        let disarmed = await reaches(found.phone, found.disarmed)
        XCTAssertTrue(disarmed, "\"disarmed\" reaches iCloud - a control")
        let siren = await reaches(found.phone, found.siren)
        XCTAssertTrue(siren, "the silent siren's entry, on the terms of \"disarmed\"")
    }

    /// Both entries are marked as staying on the phone, their work done, and neither was ever tried: not a send that was late or
    /// failed.
    private func neitherWasTried(_ found: (phone: Item265Phone, siren: String, disarmed: String), line: UInt = #line) async {
        let names = [found.siren, found.disarmed]
        func entries() -> [Event] { found.phone.store.events.filter { names.contains(CloudExfiltrator.cloudRecordName(for: $0)) } }
        let kept = await Item265Rig.waitUntil(timeout: 5) { entries().count == 2 && entries().allSatisfy { $0.cloudSyncState == .localOnly } }
        XCTAssertTrue(kept, "both stay on the phone: \(entries().map(\.cloudSyncState))", line: line)
        await found.phone.engine.retryPendingSync()
        XCTAssertEqual(found.phone.saves.attempts.flatMap { $0 }.filter(names.contains), [], "neither was tried", line: line)
    }

    /// The same terms the other way: with iCloud backup off neither goes (a guard).
    func testWithBackupOffNeitherEntryGoesToICloud() async throws {
        let found = try await disarmedWithASilentSiren(proEnds: false, backup: false, kind: Event.sirenNotSoundedKind) {   // so a later try asks too
            $0.activationFailuresForTesting = 1_000
        }
        await neitherWasTried(found)
    }

    /// And on a phone without Pro neither does (a guard).
    func testWithoutProNeitherEntryGoesToICloud() async throws {
        let found = try await disarmedWithASilentSiren(pro: false, proEnds: false, kind: Event.sirenNotSoundedKind) {
            $0.activationFailuresForTesting = 1_000
        }
        await neitherWasTried(found)
    }
}
