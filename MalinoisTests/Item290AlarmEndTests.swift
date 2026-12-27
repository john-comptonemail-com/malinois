//
//  Item290AlarmEndTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the response page's change 3 (docs/design/1.17/response-table.md, rows E, F and 5; ADR 0126): the network's alarm, of a lost network
//  or of a trip that can't be sent, ends two minutes after it started. Nothing makes it longer, nothing puts it back, and one loss is one "Signal
//  loss". Who may start it again: a trip that comes after its end, and nobody else.
//

import AVFoundation
import XCTest
@testable import Malinois

@MainActor
final class Item290AlarmEndTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290AlarmEnd")
    }

    override func tearDown() {
        SirenPlayer.recheckIntervalForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The phone

    /// The clock that no setting moves, ahead of the real one by what the test adds: the phone slept, or was away.
    @MainActor private final class Clock {
        private var ahead = 0.0
        var now: ContinuousClock.Instant { ContinuousClock.now + .seconds(ahead) }
        func forward(_ seconds: Double) { ahead += seconds }
    }

    /// Armed in Stealth on Pro with a network, "Alarm on suspected attack" on, a front photo for each trip, unless `configure` says otherwise. The
    /// network's alarm lasts `lasting` seconds; a loss is asked about after 0.2.
    private func armed(lasting: TimeInterval = 0.8, _ clock: Clock? = nil, _ change: (inout EngineTiming) -> Void = { _ in },
                       settings configure: (AppSettings) -> Void = { _ in }) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.blackoutDebounce = 0.2
        timing.networkAlarmDuration = lasting
        timing.alertDuration = 0.3
        change(&timing)
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion, .power, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
            $0.jammingResponse = true
            configure($0)
        }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        if let clock { phone.engine.lapseClockForTesting = { clock.now } }
        Item290ArmedRig.arm(phone)
        return phone
    }

    private func pump(_ seconds: TimeInterval) { Item290ArmedRig.pump(until: { false }, timeout: seconds) }

    private func wait(_ what: String, file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool) {
        XCTAssertTrue(Item290ArmedRig.pump(until: condition, timeout: 4), what, file: file, line: line)
    }

    private func lose(_ phone: Item290ArmedPhone) { phone.engine.simulateConnectivityForTesting(online: false) }
    private func find(_ phone: Item290ArmedPhone) { phone.engine.simulateConnectivityForTesting(online: true) }
    private func isLoud(_ phone: Item290ArmedPhone) -> Bool { phone.engine.escalation == .blackout }

    /// "Signal loss" and the network's entries, oldest first.
    private func entries(_ phone: Item290ArmedPhone) -> [String] {
        phone.store.events.reversed().compactMap { event in
            if event.isSignalLoss { return "Signal loss" }
            return event.stateChange.flatMap { $0.hasPrefix("networkBack") ? "back" : $0.hasPrefix("network") ? $0 : nil }
        }
    }

    /// The full sends for which `fails` answers yes fail on the network.
    private func sends(_ phone: Item290ArmedPhone, fails: @escaping @MainActor (Event) async -> Bool) {
        phone.engine.evidencePushForTesting = { event in
            await fails(event) ? .init(syncState: .localOnly, metaFailureWasInterference: true) : .init(syncState: .synced, metaFailureWasInterference: nil)
        }
    }

    /// The trip's photo taken, its record sent, and the phone watching again.
    private func trip(_ phone: Item290ArmedPhone, _ sensor: SensorType = .motion, file: StaticString = #filePath, line: UInt = #line) {
        phone.engine.handleTrip(sensor)
        wait("a trip is answered - a control", file: file, line: line) { phone.engine.sessionPhase == .watching }
    }

    // MARK: - Its end

    /// A lost network's alarm stops once, by itself, message and siren, with the network still gone, and nothing puts it back. The network's return is
    /// written later. Red: it went on until the return.
    func testALostNetworksAlarmStopsByItself() {
        let phone = armed()
        lose(phone)
        wait("its alarm - a control") { isLoud(phone) && phone.engine.siren.isPlaying }
        wait("its end") { !isLoud(phone) }
        XCTAssertFalse(phone.engine.alertActive, "the message too")
        XCTAssertFalse(phone.engine.siren.isPlaying, "and the siren")
        for _ in 0..<15 {
            pump(0.1)
            XCTAssertFalse(phone.engine.alertActive, "nothing puts it back")
        }
        XCTAssertEqual(entries(phone), ["Signal loss"])
        find(phone)
        XCTAssertEqual(entries(phone), ["Signal loss", "back"], "how long it was gone")
        phone.engine.disarm()
    }

    /// The two minutes themselves, on the clock that goes on while the phone sleeps: at 119 it is up, at 120 and 121 it is not. Red: up at each.
    func testItLastsTwoMinutes() {
        XCTAssertEqual(EngineTiming.production.networkAlarmDuration, 120)
        for (seconds, isUp) in [(119.0, true), (120, false), (121, false)] {
            let clock = Clock()
            let phone = armed(lasting: 120, clock)
            lose(phone)
            wait("its alarm - a control") { isLoud(phone) }
            clock.forward(seconds)
            phone.engine.carryOut(phone.engine.shown(.itsTimeIsOver))
            XCTAssertEqual(isLoud(phone), isUp, "after \(seconds) s")
            phone.engine.disarm()
        }
    }

    /// Nothing moves its end: a trip that joins a photo, the trips of a flood, a pad that closes, a warning's own time that would be longer; in Stealth and in
    /// Alert. The end itself is compared after each. Red: it has no end.
    func testNothingMakesItLonger() throws {
        for mode in [ResponseMode.stealth, .alert] {
            let clock = Clock()
            let phone = armed(lasting: 120, clock, { $0.alertDuration = 300; $0.sustainedIdleClear = 30 }, settings: { $0.responseMode = mode })
            lose(phone)
            wait("its alarm - a control") { isLoud(phone) }
            let end = try XCTUnwrap(phone.engine.alarm.up?.end, "it has an end, \(mode)")
            func isWhereItWas(_ after: String) {
                XCTAssertTrue(isLoud(phone), "\(after), \(mode): still up - a control")
                XCTAssertEqual(phone.engine.alarm.up?.end, end, "\(after), \(mode)")
            }
            wait("its own photo is taken - a control") { phone.camera.stills.count == 1 && !phone.engine.cadenceCaptureBusy }
            phone.camera.holdStills = true
            phone.engine.handleTrip(.motion)
            wait("a photo is being taken - a control") { phone.camera.stills.count == 2 }
            phone.engine.handleTrip(.power)
            isWhereItWas("a trip that joins a photo")
            phone.camera.releaseStills()
            wait("answered - a control") { phone.engine.sessionPhase == .watching }
            isWhereItWas("its answer")
            phone.engine.beginDisarmEntry()
            phone.engine.noteDisarmActivity()
            phone.engine.endDisarmEntry()
            isWhereItWas("a pad that closes")
            for _ in 0..<14 { trip(phone) }
            let flood = try XCTUnwrap(phone.engine.liveFloodAnchorID, "a flood - a control")
            let counted = phone.store.events.first { $0.id == flood }?.sustainedCount ?? 0
            trip(phone)
            XCTAssertEqual(phone.store.events.first { $0.id == flood }?.sustainedCount, counted + 1, "its trips join it - a control")
            isWhereItWas("a flood's trips")
            clock.forward(120)
            phone.engine.carryOut(phone.engine.shown(.itsTimeIsOver))
            XCTAssertFalse(phone.engine.alertActive, "over at its end, \(mode)")
            phone.engine.disarm()
        }
    }

    /// Its own timer ends it on time, though trips go on meanwhile: each asks for the end anew, and is given what is left (a guard; the test above ends it
    /// itself).
    func testItsOwnTimerEndsItOnTimeWhileTripsGoOn() {
        let phone = armed(lasting: 2.4, nil, { $0.sustainedIdleClear = 30 }, settings: { $0.enabledSensors.remove(.camera) })
        lose(phone)
        wait("its alarm - a control") { isLoud(phone) }
        let began = Date()
        while Date().timeIntervalSince(began) < 1.6 { trip(phone) }
        XCTAssertTrue(isLoud(phone), "still up - a control")
        wait("its end") { !isLoud(phone) }
        XCTAssertLessThan(Date().timeIntervalSince(began), 3.4, "no longer than it was given")
        phone.engine.disarm()
    }

    // MARK: - What the siren does by itself

    /// A call across the end: the siren does not come back as the call ends, nor by its own check, nor by a start tried again. Red: it does.
    func testNoRestartOfTheSirensOwnOutlastsIt() {
        let restarts: [(String, (Item290ArmedPhone) -> Void)] = [
            ("a call's end", { _ in
                NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                                                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])
            }),
            ("its own check", { _ in }),
            ("a warning that goes on", { $0.engine.siren.ensureSounding() })
        ]
        for (what, restart) in restarts {
            SirenPlayer.recheckIntervalForTesting = what == "its own check" ? 0.1 : 60
            let clock = Clock()
            let phone = armed(lasting: 120, clock)
            lose(phone)
            wait("its siren - a control") { isLoud(phone) && phone.engine.siren.isPlaying }
            phone.engine.siren.silenceForTesting()   // the call has the sound
            clock.forward(121)
            restart(phone)
            pump(0.5)
            XCTAssertFalse(phone.engine.siren.isPlaying, "\(what): silent")
            XCTAssertFalse(phone.engine.alertActive, "\(what): and over")
            phone.engine.disarm()
        }
    }

    /// A siren that still plays past the end, its timer late, as after a sleep: its own check of every five seconds ends the alarm, message and all. Red: the check looked
    /// at a silent siren alone, and this one went on.
    func testItsOwnCheckEndsASirenThatStillPlays() {
        SirenPlayer.recheckIntervalForTesting = 0.1
        let clock = Clock()
        let phone = armed(lasting: 120, clock)
        lose(phone)
        wait("its siren - a control") { isLoud(phone) && phone.engine.siren.isPlaying }
        pump(0.3)
        XCTAssertTrue(phone.engine.siren.isPlaying, "not before the end - a control")
        clock.forward(121)
        wait("silent") { !phone.engine.siren.isPlaying }
        XCTAssertFalse(phone.engine.alertActive, "and the message is gone")
        XCTAssertEqual(phone.engine.alarm.haveRunOut(at: clock.now), 1, "it ran out, as by its timer")
        phone.engine.disarm()
    }

    /// A start that the audio session refused is tried again 0.4 seconds later: past the end it is not. Red: it plays.
    func testAStartTriedAgainPastTheEndDoesNotPlay() {
        let clock = Clock()
        let phone = armed(lasting: 120, clock)
        phone.engine.siren.activationFailuresForTesting = 1
        lose(phone)
        wait("its first start was refused - a control") { isLoud(phone) && phone.engine.siren.activationFailuresForTesting == 0 }
        XCTAssertFalse(phone.engine.siren.isPlaying, "a control")
        clock.forward(121)
        pump(0.8)
        XCTAssertFalse(phone.engine.siren.isPlaying)
        XCTAssertFalse(phone.engine.alertActive)
        phone.engine.disarm()
    }

    /// Malinois comes back to the screen after its end, its timer not yet fired: the alarm is over at once. Red: up.
    func testTheReturnToTheScreenEndsOneThatIsOver() {
        let clock = Clock()
        let phone = armed(lasting: 120, clock)
        lose(phone)
        wait("its alarm - a control") { isLoud(phone) }
        clock.forward(121)
        phone.engine.handleScenePhase(true)
        XCTAssertFalse(phone.engine.alertActive)
        phone.engine.disarm()
    }

    /// A trip that finds it over, its timer not yet fired, gets an alarm of its own; the one before is ended first, and counts as run out.
    func testATripThatFindsItOverStartsANewOne() {
        let clock = Clock()
        let phone = armed(lasting: 120, clock)
        lose(phone)
        wait("its alarm - a control") { isLoud(phone) }
        pump(2.0)
        clock.forward(121)
        trip(phone)
        XCTAssertTrue(isLoud(phone))
        XCTAssertEqual(phone.engine.alarm.up?.number, 2, "a new one")
        XCTAssertEqual(phone.engine.alarm.haveRunOut(at: clock.now), 1, "the first ran out")
        phone.engine.disarm()
    }

    // MARK: - Who may start it again

    /// A trip that came while it sounded, and is answered after its end, does not start it again: its photo took longer, and nobody may be there any
    /// more. The next trip does, and the loss is one "Signal loss" all the same. Red: the first starts it.
    func testATripThatCameWhileItSoundedDoesNotStartItAgain() {
        let phone = armed(lasting: 0.8) { $0.networkAlarmDuration = 2.6 }
        lose(phone)
        wait("its alarm - a control") { isLoud(phone) }
        pump(2.0)                                      // the network is gone long enough for a trip to start it
        phone.camera.holdStills = true
        let taken = phone.camera.stills.count
        phone.engine.handleTrip(.power)   // not Motion: a phone just moved is not asked about, and nothing would show that the loss had its alarm
        wait("a photo is being taken - a control") { phone.camera.stills.count == taken + 1 }
        XCTAssertTrue(isLoud(phone), "it came before the end - a control")
        wait("the alarm's end") { !isLoud(phone) }
        phone.camera.releaseStills()
        wait("answered - a control") { phone.engine.sessionPhase == .watching }
        pump(0.3)
        XCTAssertFalse(isLoud(phone), "one that came before")
        trip(phone)
        XCTAssertTrue(isLoud(phone), "one that came after")
        XCTAssertEqual(entries(phone), ["Signal loss"], "one for the loss")
        XCTAssertEqual(phone.engine.tally.signalLosses, 1, "and one place among the three")
        phone.engine.disarm()
    }

    /// A trip or a wrong PIN that joins that photo after the end came after it, and the answer to both starts the alarm again. Red: it did not end.
    func testOneThatJoinsAfterTheEndStartsItAgain() {
        for wrongPIN in [false, true] {
            let phone = armed { $0.networkAlarmDuration = 3.5 }
            lose(phone)
            wait("its alarm - a control") { isLoud(phone) }
            pump(2.0)
            phone.camera.holdStills = true
            let taken = phone.camera.stills.count
            phone.engine.handleTrip(.motion)
            wait("a photo is being taken - a control") { phone.camera.stills.count == taken + 1 }
            XCTAssertTrue(isLoud(phone), "the first came before the end - a control")
            wait("the alarm's end, a wrong PIN: \(wrongPIN)") { !isLoud(phone) }
            if wrongPIN { phone.engine.noteWrongDisarmPIN() } else { phone.engine.handleTrip(.power) }
            phone.camera.releaseStills()
            wait("one that joined after it, a wrong PIN: \(wrongPIN)") { phone.engine.sessionPhase == .watching && isLoud(phone) }
            phone.engine.disarm()
        }
    }

    /// The same where a network shows and a trip can't be sent: a send that fails after the end starts nothing if its trip came before it. Red: it does.
    func testASendThatFailsAfterTheEndDoesNotStartItAgain() {
        let phone = armed(lasting: 1.5)
        let gate = Item265Gate()
        var held: UUID?
        sends(phone) { event in
            if event.id == held { await gate.wait() }
            return true
        }
        trip(phone)
        wait("a failed send's alarm - a control") { isLoud(phone) }
        phone.camera.holdStills = true
        let taken = phone.camera.stills.count
        phone.engine.handleTrip(.power)
        wait("the second's photo is being taken - a control") { phone.camera.stills.count == taken + 1 }
        held = phone.store.events.first { $0.triggeredSensors == [.power] }?.id
        XCTAssertNotNil(held, "its record - a control")
        phone.camera.releaseStills()
        wait("its send is under way - a control") { gate.waiting }
        XCTAssertTrue(isLoud(phone), "before the end - a control")
        wait("the alarm's end") { !isLoud(phone) }
        gate.open()
        wait("its send has failed, and was judged in the same step - a control") { phone.store.events.first { $0.id == held }?.cloudSyncState == .localOnly }
        XCTAssertFalse(isLoud(phone), "one that came before")
        trip(phone)
        wait("one that came after") { isLoud(phone) }
        phone.engine.disarm()
    }

    /// Only the first full send of a trip's own record starts it: not a retry's, a flood's photo's, a late photo's, a noise's or a "Signal loss"'s. Red: each does.
    func testOnlyATripsOwnFirstSendStartsIt() async {
        let cases: [(FullSend, Bool)] = [(.ofATrip(after: 0), true), (.again, false), (.ofAFloodsPhoto, false), (.withALatePhoto, false),
                                         (.ofASignalLoss, false), (.ofANoise, false)]
        for (whose, starts) in cases {
            let phone = armed()
            sends(phone) { _ in true }
            let event = phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.motion], cloudSyncState: .pending))
            await phone.engine.exfiltrate(event, as: whose, cloudAllowedOverride: true)
            XCTAssertEqual(isLoud(phone), starts, "\(whose)")
            phone.engine.disarm()
        }
    }

    /// The same through the engine: iOS had the camera as a trip came, and lets go minutes later. The photo taken then is sent, as a late one's, and can't go out: nobody
    /// may be there any more, and no alarm starts (a guard).
    func testALatePhotoThatCannotBeSentStartsNone() throws {
        let phone = armed()
        phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        phone.camera.stillError = CameraController.CameraError.captureFailed
        phone.camera.interruptionReasonValue = .anotherApp
        trip(phone)
        let event = try XCTUnwrap(phone.engine.tripResponder.captureRetry?.eventID, "its photo is owed - a control")
        var failed = 0
        sends(phone) { if $0.id == event, $0.mediaFilename != nil { failed += 1 }; return true }
        phone.camera.stillError = nil
        phone.camera.interruptionReasonValue = nil
        phone.camera.onSessionEvent?(.interruptionEnded)
        wait("the late photo's send has failed - a control") { failed == 1 && phone.store.events.first { $0.id == event }?.cloudSyncState == .localOnly }
        XCTAssertFalse(phone.engine.alertActive)
        XCTAssertNil(phone.engine.escalation)
        phone.engine.disarm()
    }

    // MARK: - One "Signal loss" for each loss

    /// The network goes while a failed send's alarm sounds, and is still gone at 30 seconds: no second alarm, then or after the end, and the end stays
    /// where it was. The loss has its quiet entry, and its return. Red: the alarm did not end.
    func testALossUnderAFailedSendsAlarmStartsNoSecondOne() {
        let phone = armed(lasting: 1.0)
        sends(phone) { !$0.isSignalLoss }
        trip(phone, .power)   // not Motion: a phone just moved is asked about otherwise
        wait("a failed send's alarm - a control") { isLoud(phone) }
        let began = Date()
        lose(phone)
        wait("the loss is in the log") { entries(phone).contains(Event.networkLostKind) }
        XCTAssertTrue(isLoud(phone), "while it sounds - a control")
        wait("the alarm's end") { !isLoud(phone) }
        XCTAssertLessThan(Date().timeIntervalSince(began), 1.6, "where it was")
        pump(0.8)
        phone.engine.recheckBlackoutOnReturnToArmed()
        pump(0.3)
        XCTAssertFalse(isLoud(phone), "no second one for the loss")
        find(phone)
        XCTAssertEqual(entries(phone), ["Signal loss", Event.networkLostKind, "back"])
        phone.engine.disarm()
    }

    /// The failed send's alarm is over before the loss has lasted its 30 seconds: the loss is asked about as always, and has an alarm and a "Signal loss" of its
    /// own. Red: the first alarm did not end.
    func testALossThatOutlastsAFailedSendsAlarmHasItsOwn() {
        let phone = armed(lasting: 0.5) { $0.blackoutDebounce = 1.2 }
        sends(phone) { !$0.isSignalLoss }
        trip(phone, .power)
        wait("a failed send's alarm - a control") { isLoud(phone) }
        lose(phone)
        wait("its end") { !isLoud(phone) }
        wait("the loss's own alarm") { isLoud(phone) }
        XCTAssertEqual(entries(phone), ["Signal loss", "Signal loss"])
        phone.engine.disarm()
    }

    // MARK: - What comes after it

    /// A trip straight after the end, in Alert mode with the network back: its message is up for its whole time, and nothing left of the alarm cuts it
    /// short. A guard.
    func testAWarningStraightAfterItHasItsWholeTime() {
        let phone = armed(lasting: 0.6) { $0.alertDuration = 1.0 } settings: { $0.responseMode = .alert }
        sends(phone) { $0.triggeredSensors == [.motion] }
        trip(phone)
        wait("a failed send's alarm - a control") { isLoud(phone) }
        wait("its end") { !isLoud(phone) && !phone.engine.alertActive }
        trip(phone, .power)
        XCTAssertTrue(phone.engine.alertActive, "the trip's message")
        pump(0.6)
        XCTAssertTrue(phone.engine.alertActive, "for its whole time")
        wait("then it ends") { !phone.engine.alertActive }
        phone.engine.disarm()
    }
}
