//
//  Item290LateWorkTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 6 (docs/design/1.17/armed-session.md, section 4 and Appendix J): nothing late acts for something
//  that is over. A timer that has run out, a photo about to be taken and a siren that waits for the microphone each act a moment later; by
//  then what they were for can be over, or have been given more time. Each test makes the two come in the same step: the timer is fired by
//  hand, or the trip and the right PIN follow each other with nothing in between. Each failed before the stage.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290LateWorkTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Late")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The phone

    /// Armed on Pro with a network and a front photo for each trip, in Alert, "Alarm on suspected attack" on, unless `configure` says otherwise. No
    /// timer runs out by itself within a test unless `change` says so.
    private func armed(_ change: (inout EngineTiming) -> Void = { _ in }, _ configure: (AppSettings) -> Void = { _ in }) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sustainedIdleClear = 30
        timing.floodCaptureInterval = 60
        timing.alertDuration = 30
        timing.blackoutDebounce = 30
        timing.disarmEntryTimeout = 60
        change(&timing)
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion, .power, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
            $0.responseMode = .alert
            $0.jammingResponse = true
            configure($0)
        }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        Item290ArmedRig.arm(phone)
        return phone
    }

    private func pump(_ seconds: TimeInterval) { Item290ArmedRig.pump(until: { false }, timeout: seconds) }

    private func wait(_ what: String, file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool) {
        XCTAssertTrue(Item290ArmedRig.pump(until: condition, timeout: 4), what, file: file, line: line)
    }

    private func trip(_ phone: Item290ArmedPhone, _ sensor: SensorType, times: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<times {
            phone.engine.handleTrip(sensor)
            wait("answered - a control", file: file, line: line) { phone.engine.sessionPhase == .watching }
        }
    }

    /// The running timer that `owner` keeps under `name`.
    private func timer(_ name: String, of owner: Any, file: StaticString = #filePath, line: UInt = #line) throws -> Timer {
        let value = try XCTUnwrap(Mirror(reflecting: owner).children.first { $0.label == name }?.value, "\(name) is there - a control", file: file, line: line)
        if let timer = value as? Timer { return timer }
        return try XCTUnwrap(Mirror(reflecting: value).children.first?.value as? Timer, "\(name) runs - a control", file: file, line: line)
    }

    private func incidents(_ phone: Item290ArmedPhone) -> [Event] {
        phone.store.events.reversed().filter { !$0.isStateChange && $0.interrupted != true && !$0.triggeredSensors.isEmpty }
    }

    // MARK: - Change 1: a trip is on record in the step that takes it in

    /// A trip or a wrong PIN, and the right PIN in the same step, on an open pad: its record is there before the disarm, so the disarm marks the trip's, and
    /// it is sent. Red: it was written after "disarmed", with nothing to say whose it was.
    func testATripJustBeforeTheRightPINIsOnRecordAndMarked() {
        for wrongPIN in [false, true] {
            let phone = armed()
            var sent: [UUID] = []
            phone.engine.evidencePushForTesting = { sent.append($0.id); return .init(syncState: .synced, metaFailureWasInterference: nil) }
            phone.engine.noteDisarmCandidate()
            phone.engine.beginDisarmEntry()
            phone.engine.noteDisarmActivity()
            let earlier = incidents(phone).count   // the two phones share the log's folder
            if wrongPIN { phone.engine.noteWrongDisarmPIN() } else { phone.engine.handleTrip(.motion) }
            XCTAssertEqual(incidents(phone).count, earlier + 1, "on record at once, a wrong PIN: \(wrongPIN)")
            phone.engine.disarm()
            pump(0.5)
            XCTAssertEqual(incidents(phone).count, earlier + 1, "one record, a wrong PIN: \(wrongPIN)")
            let record = incidents(phone).last
            XCTAssertEqual(record?.ownerAttributed, wrongPIN ? nil : true, "marked, a wrong PIN: \(wrongPIN)")   // the page's change 9
            XCTAssertEqual(record?.armedSession, phone.store.events.first { $0.stateChange == "armed" }?.armedSession, "of its session")
            XCTAssertEqual(record?.wrongPINCount, wrongPIN ? 1 : nil)
            wait("sent, a wrong PIN: \(wrongPIN)") { record.map { sent.contains($0.id) } ?? false }
        }
    }

    // MARK: - Change 2: no photo for a session that is over

    /// A trip, a flood's timed photo and a lost network's, and the right PIN in the same step: no photo is taken of whoever disarms, armed again at once or not. The
    /// trip's record says why it has none; the flood's photo leaves no record; the loss's own record stays. Red: a flood's photo had its record after the
    /// disarm, and with the phone armed again the others took theirs on the arming screen.
    func testNoPhotoIsTakenOnceTheSessionIsOver() {
        let ofATrip = armed()
        ofATrip.engine.handleTrip(.motion)
        ofATrip.engine.disarm()
        ofATrip.engine.beginArming()
        pump(0.5)
        ofATrip.engine.cancelArming()
        XCTAssertEqual(ofATrip.camera.stills.count, 0, "a trip's")
        XCTAssertEqual(incidents(ofATrip).first?.captureFailure, CaptureFailureReason.disarmed.rawValue, "and it says why")

        let ofAFlood = armed({ $0.floodCaptureInterval = 0.1 })
        trip(ofAFlood, .motion, times: 11)
        pump(0.3)
        let photos = ofAFlood.camera.stills.count, records = incidents(ofAFlood).count
        ofAFlood.engine.handleTrip(.motion)
        ofAFlood.engine.disarm()
        pump(0.5)
        XCTAssertEqual(ofAFlood.camera.stills.count, photos, "a flood's")
        XCTAssertEqual(incidents(ofAFlood).count, records, "and no record of one")

        let ofALoss = armed()
        ofALoss.engine.simulateConnectivityForTesting(online: false)
        ofALoss.engine.carryOut(ofALoss.engine.shown(.theNetworkHasBeenGoneForLong), afterALongLoss: true)
        XCTAssertEqual(ofALoss.engine.escalation, .blackout, "its alarm - a control")
        ofALoss.engine.disarm()
        ofALoss.engine.beginArming()
        pump(0.5)
        ofALoss.engine.cancelArming()
        XCTAssertEqual(ofALoss.camera.stills.count, 0, "a lost network's")
        XCTAssertEqual(ofALoss.store.events.filter { $0.isSignalLoss }.count, 1, "its record stays")
    }

    // MARK: - Change 3: a timer acts in the step in which it runs out

    /// Two timers run out while the main thread is held: the first stops the second, whose work never comes; and stopped by whatever else, a timer whose time is over
    /// does nothing. What the whole change rests on. A guard.
    func testATimerStoppedInTimeDoesNothing() {
        var done: [String] = []
        var second: Timer?
        Timer.commonMode(interval: 0.05, repeats: false) { done.append("first"); second?.invalidate() }
        second = Timer.commonMode(interval: 0.06, repeats: false) { done.append("second") }
        let third = Timer.commonMode(interval: 0.05, repeats: false) { done.append("third") }
        Thread.sleep(forTimeInterval: 0.1)
        third.invalidate()
        pump(0.3)
        XCTAssertEqual(done, ["first"])
    }

    /// A flood's alarm runs out, and a trip comes in the same step: the alarm is over, and the trip starts it again. Red: the trip gave it more time, and then
    /// it ended all the same, with somebody still at the phone.
    func testATripAsTheAlarmRunsOutHasItsAlarm() throws {
        let phone = armed()
        trip(phone, .motion, times: 12)
        XCTAssertEqual(phone.engine.escalation, .flood, "a flood's alarm - a control")
        try timer("alertDismissTimer", of: phone.engine).fire()
        phone.engine.handleTrip(.motion)
        pump(0.3)
        XCTAssertEqual(phone.engine.escalation, .flood, "up, for the trip that came")
        phone.engine.disarm()
    }

    /// The PIN pad's time runs out, and a key is pressed in the same step: whether the pad is open is known then. Red: the key was taken, and the pad closed on it.
    func testAKeyAsThePadRunsOut() throws {
        let phone = armed()
        phone.engine.noteDisarmCandidate()
        phone.engine.beginDisarmEntry()
        XCTAssertTrue(phone.engine.disarmEntryActive, "open - a control")
        try timer("timer", of: phone.engine.disarmEntry).fire()
        XCTAssertFalse(phone.engine.disarmEntryActive, "closed as its time runs out")
        phone.engine.noteDisarmActivity()
        let isOpen = phone.engine.disarmEntryActive
        pump(0.3)
        XCTAssertEqual(phone.engine.disarmEntryActive, isOpen, "a pad that takes a key stays")
        phone.engine.disarm()
    }

    /// The network comes back and goes again just as its 30 seconds end. Red: the check met the new loss and sounded the alarm for a loss of a moment.
    func testALossOfAMomentHasNoAlarm() throws {
        let phone = armed()
        phone.engine.simulateConnectivityForTesting(online: false)
        try timer("blackoutTimer", of: phone.engine).fire()
        phone.engine.simulateConnectivityForTesting(online: true)
        phone.engine.simulateConnectivityForTesting(online: false)
        pump(0.3)
        XCTAssertNil(phone.engine.escalation, "the new loss has just begun")
        phone.engine.disarm()
    }

    /// The siren's quiet ten seconds run out as it is stopped and started again. Red: the new one rose to full volume at once.
    func testANewSirenHasItsQuietTenSeconds() throws {
        let siren = SirenPlayer()
        siren.start(rampUp: true)
        defer { siren.stop() }
        try timer("rampTimer", of: siren).fire()
        siren.stop()
        siren.start(rampUp: true)
        let fades = siren.fadesForTesting.count
        pump(0.3)
        XCTAssertEqual(siren.fadesForTesting.count, fades, "no rise yet")
    }

    /// A flood is over just as another trip comes: that trip, past the limit still, begins the next. Red: it joined the one that then ended, and the trip after
    /// it had a flood's record of its own.
    func testATripAsAFloodEndsBeginsTheNext() throws {
        let phone = armed()
        trip(phone, .motion, times: 12)
        let first = try XCTUnwrap(phone.engine.liveFloodAnchorID, "a flood - a control")
        try timer("sustainedClearTimer", of: phone.engine.tripResponder).fire()
        trip(phone, .motion)
        pump(0.3)
        let now = try XCTUnwrap(phone.engine.liveFloodAnchorID, "a flood is open")
        XCTAssertNotEqual(now, first, "the next")
        XCTAssertEqual(phone.store.events.first { $0.id == first }?.sustainedCount, 2, "the first as it ended")
        phone.engine.disarm()
    }

    /// The "Calibrated" card is up for its own time. The phone is disarmed under it and armed again at once. Red: the first card's end closed the second early.
    func testACardIsNotClosedByTheOneBefore() {
        let phone = armed({ $0.calibrationReview = 0.1 })
        phone.engine.disarm()
        var timing = EngineCharacterizationTests.fastTiming
        timing.calibrationReview = 2
        let again = Item290ArmedRig.phone(timing: timing)
        func toTheCard() -> Date {
            again.engine.beginArming()
            again.engine.confirmGuidedAccessAndStartGrace()
            wait("the card - a control") { again.engine.sessionPhase == .card }
            return Date()
        }
        _ = toTheCard()
        pump(1.2)
        again.engine.disarm()
        let since = toTheCard()
        while Date().timeIntervalSince(since) < 1.5 {
            pump(0.05)
            guard again.engine.sessionPhase == .card else { break }
        }
        XCTAssertEqual(again.engine.sessionPhase, .card, "still there after a second and a half of its two")
        again.engine.disarm()
    }

    // MARK: - Change 4: the siren's start and a loss's photo know their alarm

    /// A lost network's siren waits for the microphone; the network is back, and somebody types a wrong PIN. In Alert its warning is silent. Red: the siren that
    /// waited sounded over it.
    func testASirenThatWaitedIsNotForALaterWarning() {
        let phone = armed({ $0.sirenMicReleaseWait = 10; $0.blackoutDebounce = 0.05 }, { $0.captureMode = .clip3 })
        phone.camera.holdMicDrop = true
        phone.engine.simulateConnectivityForTesting(online: false)
        wait("the network's alarm - a control") { phone.engine.escalation == .blackout && phone.camera.micDrops == 1 }
        phone.engine.simulateConnectivityForTesting(online: true)
        XCTAssertFalse(phone.engine.alertActive, "over - a control")
        phone.engine.noteWrongDisarmPIN()
        wait("the wrong PIN's warning - a control") { phone.engine.alertActive }
        phone.camera.releaseMicDrop()
        pump(0.5)
        XCTAssertEqual(phone.engine.siren.soundRequestsForTesting, 0, "silent, as Alert is")
        XCTAssertTrue(phone.engine.alertActive, "still up - a control")
        phone.engine.disarm()
    }

    /// A first lost network's photo comes late, once a second loss's alarm is up: the first's record gets it, and the second's alarm is not told that its photo was
    /// saved. A photo of its own is. Red: Home said of the second that evidence capture ran normally.
    func testALatePhotoIsNotToldToALaterAlarm() {
        let phone = armed({ $0.blackoutDebounce = 0.05 })
        phone.camera.holdStills = true
        phone.engine.simulateConnectivityForTesting(online: false)
        wait("the first's photo is being taken - a control") { phone.engine.escalation == .blackout && phone.camera.stills.count == 1 }
        phone.engine.simulateConnectivityForTesting(online: true)
        phone.engine.simulateConnectivityForTesting(online: false)
        wait("the second's alarm - a control") { phone.engine.escalation == .blackout }
        phone.camera.holdStills = false
        phone.camera.releaseStills()
        let losses = { phone.store.events.reversed().filter { $0.isSignalLoss } }
        wait("the first's record has its photo") { losses().first?.mediaFilename != nil }
        XCTAssertEqual(losses().count, 2, "two losses - a control")
        XCTAssertEqual(phone.engine.alarm.up?.captures.saved, false, "not the second's")
        phone.engine.disarm()

        let other = armed({ $0.blackoutDebounce = 0.05 })
        other.engine.simulateConnectivityForTesting(online: false)
        wait("its own photo counts") { other.engine.alarm.up?.captures.saved == true }
        other.engine.disarm()
    }
}
