//
//  Item290NoiseThatPersistsTests.swift
//  MalinoisTests
//
//  BACKLOG 290: Sound follows a room that slowly grows louder, and used to leave nothing of it. A noise that stays about 10 dB over the calibrated room is
//  an event of its own now, "Sound, a noise that persists" (ADR 0127). And a trip of Sound that joins a flood leaves the other tripwires as they are.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290NoiseThatPersistsTests: XCTestCase {
    /// The developer's words, 2026-12-23.
    private static let row = "Sound, a noise that persists"
    /// For how long a phone counts as just moved, in seconds: more than any test takes on a slow machine, so the test itself moves the clock past it.
    private static let justMoved = 100.0
    /// The longest that the phone may take for an answer, in seconds. A wait ends as soon as the answer is there; four Simulators at once have needed more
    /// than three seconds for one trip (2026-12-30).
    private static let atMost = 30.0

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Noise")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The phone and the room

    /// The room as the microphone has it, and the clock its readings are timed by.
    @MainActor private final class Room {
        var level = -60.0
        var now: TimeInterval = 1_000
        var hears = true
    }

    /// Armed in a room at -60 dB with Sound on, and a photo for each trip, unless `configure` says otherwise. Answers the phone and a function that lets
    /// so many seconds of the room pass, a reading each tenth. Every five seconds, and at the end, the phone finishes what it has begun: it watches again, or
    /// its photo is held, or its clip runs.
    private func armed(_ room: Room, _ configure: (AppSettings) -> Void = { _ in },
                       timing change: (inout EngineTiming) -> Void = { _ in }) throws -> (phone: Item290ArmedPhone, listen: (Double) -> Void) {
        var timing = EngineCharacterizationTests.fastTiming
        change(&timing)
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion, .audio, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
            configure($0)
        }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        audio.recordingForTesting = { room.hears }
        audio.currentLevelForTesting = { room.level }
        audio.uptimeForTesting = { room.now }
        audio.recorderStartForTesting = { (true, true) }
        audio.deactivateAudioSessionForTesting = {}
        Item290ArmedRig.arm(phone)
        XCTAssertEqual(audio.calibratedBaselineDB, -60, "the calibrated room - a control")
        let tick = audio.queuedMeterTickForTesting(calibration: false), camera = phone.camera
        func isDone() -> Bool { phone.engine.sessionPhase == .watching || camera.isTakingAStill || camera.clips.count > camera.clipEnds }
        return (phone, { seconds in
            for reading in 1...Int(seconds * 10) {
                room.now += 0.1
                tick()
                if reading.isMultiple(of: 50) { Item290ArmedRig.pump(until: isDone, timeout: Self.atMost) }
            }
            Item290ArmedRig.letRunWhatIsReady()
            Item290ArmedRig.pump(until: isDone, timeout: Self.atMost)
        })
    }

    /// Whether `answer` comes, however busy the machine is.
    private func comes(_ answer: () -> Bool) -> Bool { Item290ArmedRig.pump(until: answer, timeout: Self.atMost) }

    private func pump(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool { Item290ArmedRig.pump(until: condition, timeout: seconds) }

    private func incidents(_ phone: Item290ArmedPhone) -> [Event] { Array(Item290ArmedRig.incidents(phone.store).reversed()) }

    // MARK: - A noise that persists

    /// The room grows 11 dB louder and stays so, too little for a trip: within about a minute it is an event, with its photo and its alert, and its row says
    /// what it was. Once: ten minutes later there is no second. Red: nothing.
    func testANoiseThatStaysIsAnEvent() throws {
        let room = Room()
        let (phone, listen) = try armed(room)
        var sent: Set<UUID> = []
        phone.engine.cloudCoordinator.factPushedForTesting = { sent.insert($0.id) }
        listen(60)
        XCTAssertEqual(incidents(phone), [], "a quiet room - a control")
        room.level = -49
        listen(20)
        XCTAssertEqual(incidents(phone), [], "not yet - a control")
        listen(40)
        let event = try XCTUnwrap(incidents(phone).first)
        XCTAssertEqual(event.triggeredSensors, [.audio])
        XCTAssertEqual(event.sensorSummary, Self.row)
        XCTAssertNotNil(event.mediaFilename, "with its photo")
        XCTAssertTrue(sent.contains(event.id), "and its alert")
        listen(600)
        XCTAssertEqual(incidents(phone).count, 1, "one")
        phone.engine.disarm()
    }

    /// Never the siren, in Siren mode either: a fan would sound it at night. Its message shows in Alert, as a trip's does, and in no other mode. Nor does it
    /// start the network's alarm, with the network gone or its send failing. Red: there is no event.
    func testItNeverSoundsTheSiren() throws {
        for mode in ResponseMode.allCases {
            for networkIsGone in [false, true] {
                let room = Room()
                let (phone, listen) = try armed(room) {
                    $0.responseMode = mode
                    $0.jammingResponse = true
                } timing: { $0.alertDuration = 60 }   // its message stays until the test has looked
                phone.engine.evidencePushForTesting = { _ in .init(syncState: .localOnly, metaFailureWasInterference: true) }
                let earlier = incidents(phone).count
                if networkIsGone {
                    phone.engine.simulateConnectivityForTesting(online: false)
                    Item290ArmedRig.pump(until: { false }, timeout: 2.1)
                }
                let what = "\(mode), the network gone: \(networkIsGone)"
                room.level = -49
                var showed = false
                for _ in 0..<12 {
                    listen(5)
                    showed = showed || phone.engine.alertActive
                }
                Item290ArmedRig.pump(until: { false }, timeout: 0.3)
                XCTAssertEqual(incidents(phone).count, earlier + 1, what)
                XCTAssertEqual(phone.engine.siren.soundRequestsForTesting, 0, what)
                XCTAssertNil(phone.engine.escalation, what)
                XCTAssertEqual(showed, mode == .alert, "its message, \(what)")
                phone.engine.disarm()
            }
        }
    }

    /// 9 dB is less than the mark, for as long as it likes: many a fan and air conditioner. A guard.
    func testLessThanTheMarkIsNone() throws {
        let room = Room()
        let (phone, listen) = try armed(room)
        room.level = -51
        listen(600)
        XCTAssertEqual(incidents(phone), [])
        phone.engine.disarm()
    }

    /// A trip whose photo is being taken comes first: the noise has its event after it. And no flood counts it: the flood's limits are of trips.
    func testAPhotoBeingTakenComesFirst() throws {
        let room = Room()
        let (phone, listen) = try armed(room)
        room.level = -49
        phone.camera.holdStills = true
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(comes { phone.camera.stills.count == 1 }, "its photo is being taken - a control")
        listen(60)
        XCTAssertEqual(incidents(phone).map(\.triggeredSensors), [[.motion]], "the trip's alone")
        XCTAssertNil(incidents(phone).first?.persistentNoise)
        phone.camera.releaseStills()
        XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "answered - a control")
        listen(5)
        XCTAssertEqual(incidents(phone).map(\.triggeredSensors), [[.motion], [.audio]], "then the noise's")
        XCTAssertEqual(incidents(phone).last?.sustainedCount, nil)
        XCTAssertEqual(phone.engine.tripResponder.recentTriggerTimes.count, 1, "counted: the trip")
        phone.engine.disarm()
    }

    /// Something that joins the noise's photo is a trip like any other: in Siren mode its siren sounds. Its name stands first; and where Sound itself trips, the
    /// record is Sound's, in its words and in its signed facts. Red: that one said the noise alone.
    func testWhatJoinsItIsATrip() throws {
        for (sensor, words) in [(SensorType.motion, "Device motion, " + Self.row), (.audio, "Sound")] {
            let room = Room()
            let (phone, listen) = try armed(room) { $0.responseMode = .siren }
            let earlier = incidents(phone).count
            room.level = -49
            phone.camera.holdStills = true
            listen(45)
            XCTAssertTrue(comes { phone.camera.stills.count == 1 }, "the noise's photo - a control")
            XCTAssertEqual(phone.engine.siren.soundRequestsForTesting, 0, "a control")
            phone.engine.handleTrip(sensor)
            phone.camera.releaseStills()
            XCTAssertTrue(comes { phone.engine.siren.soundRequestsForTesting > 0 }, "the siren of the trip")
            XCTAssertEqual(incidents(phone).count, earlier + 1, "one record")
            let event = try XCTUnwrap(incidents(phone).last)
            XCTAssertEqual(event.sensorSummary, words)
            XCTAssertEqual(event.evidenceFacts.contains { $0.key == "persistentNoise" }, sensor != .audio, "its signed facts, \(sensor)")
            phone.engine.disarm()
        }
    }

    /// Sound itself trips during the photo of a noise's event, with a touch or alone. The event is Sound's own from there, by its name and in its signed facts, and no
    /// noise's any more; that it began as one stays on it, also once it is saved and read again. Red: that went with the noise.
    func testANoisesEventInWhichSoundTripsKeepsThatItBeganAsANoise() throws {
        for joins in [[SensorType.audio], [.touch, .audio], [.audio, .touch]] {
            let room = Room()
            let (phone, listen) = try armed(room)
            room.level = -49
            phone.camera.holdStills = true
            listen(45)
            XCTAssertTrue(comes { phone.camera.stills.count == 1 }, "the noise's photo - a control")
            for sensor in joins { phone.engine.handleTrip(sensor) }
            phone.camera.releaseStills()
            XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "answered - a control")
            let event = try XCTUnwrap(incidents(phone).last), saved = try StoredJSON.decode(Event.self, from: JSONEncoder().encode(event))
            for (what, its) in [("in the log", event), ("read again", saved)] {
                XCTAssertTrue(its.beganAsANoise, "\(joins), \(what)")
                XCTAssertNotEqual(its.persistentNoise, true, "it is no noise's event any more, \(joins), \(what)")
                XCTAssertFalse(its.evidenceFacts.contains { $0.key == "persistentNoise" }, "nor by its signed facts, \(joins), \(what)")
            }
            phone.engine.disarm()
        }
    }

    /// One reading can be both, a trip and the one at which the noise is due. The trip comes first and has its own record; the noise is asked about again.
    /// Red: the noise began a record, which the trip joined.
    func testATripInTheSameReadingComesFirst() throws {
        let room = Room()
        let (phone, _) = try armed(room)
        let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
        let tick = audio.queuedMeterTickForTesting(calibration: false)
        var calls: [String] = []
        audio.onPersistentNoise = { calls.append("noise"); return false }
        audio.onTrip = { _ in calls.append("trip") }
        room.level = -49
        for _ in 0..<600 where calls.isEmpty { room.now += 0.1; tick() }
        XCTAssertEqual(calls, ["noise"], "it is due - a control")
        room.level = -20
        room.now += 0.1
        tick()
        XCTAssertEqual(calls, ["noise", "trip", "noise"])
        phone.engine.disarm()
    }

    // MARK: - It is no trip

    /// A noise's event leaves every other tripwire as it is, at its end and during a long clip. Once a trip has joined it they start afresh, as after any trip.
    /// Red: they did after a noise too.
    func testItLeavesTheOtherTripwiresAsTheyAre() throws {
        for (mode, joined) in [(CaptureMode.photo, false), (.untilClear, false), (.photo, true)] {
            let what = "\(mode), a trip joined: \(joined)"
            let room = Room()
            let (phone, listen) = try armed(room) { $0.captureMode = mode }
            let motion = Item290LatchingMonitor(type: .motion)
            phone.engine.replaceMonitorForTesting(motion)
            let earlier = incidents(phone).count, before = motion.restingPlaces
            room.level = -49
            phone.camera.holdStills = joined
            listen(45)
            if joined {
                phone.engine.handleTrip(.power)
                phone.camera.releaseStills()
            }
            XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "answered - a control, \(what)")
            XCTAssertEqual(incidents(phone).count, earlier + 1, "a control, \(what)")
            XCTAssertEqual(phone.camera.clips.count, mode == .untilClear ? 1 : 0, "a control, \(what)")
            if joined { XCTAssertGreaterThan(motion.restingPlaces, before, what) } else { XCTAssertEqual(motion.restingPlaces, before, what) }
            phone.engine.disarm()
        }
    }

    /// A trip or a wrong PIN joins a noise's long clip, which is a trip's from then on: every tripwire starts afresh while it still runs, so that what they
    /// notice next keeps it going. (The test above has the end.)
    func testWhatJoinsItsLongClipStartsThemAfreshDuringIt() throws {
        let cases: [(String, (MonitoringEngine) -> Void)] = [("a trip", { $0.handleTrip(.power) }), ("a wrong PIN", { $0.noteWrongDisarmPIN() })]
        for (what, joins) in cases {
            let room = Room()
            let (phone, listen) = try armed(room, { $0.captureMode = .untilClear }, timing: { $0.untilClearIdle = 600; $0.untilClearMax = 600 })
            let motion = Item290LatchingMonitor(type: .motion)
            phone.engine.replaceMonitorForTesting(motion)
            let before = motion.restingPlaces
            room.level = -49
            listen(45)
            XCTAssertEqual(phone.camera.clips.count, 1, "its clip - a control, \(what)")
            _ = pump(0.5) { false }
            XCTAssertEqual(phone.engine.sessionPhase, .responding, "still runs - a control, \(what)")
            XCTAssertEqual(motion.restingPlaces, before, "and leaves the others - a control, \(what)")
            joins(phone.engine)
            XCTAssertTrue(comes { motion.restingPlaces > before }, "afresh once \(what) has joined")
            XCTAssertEqual(phone.engine.sessionPhase, .responding, "during the clip, \(what)")
            phone.engine.disarm()
        }
    }

    /// A lost network was looked at while the phone watched, and sounded nothing, since the phone had just been moved. A noise's event asks for no second look.
    /// Red: it did, and the network's alarm sounded.
    func testItAsksForNoSecondLookAtALostNetwork() throws {
        let room = Room()
        let (phone, listen) = try armed(room, { $0.jammingResponse = true }, timing: { $0.blackoutDebounce = 0.3; $0.stationaryWindow = Self.justMoved })
        var ahead = Duration.zero
        phone.engine.lapseClockForTesting = { ContinuousClock.now + ahead }
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "a trip is answered - a control")
        phone.engine.simulateConnectivityForTesting(online: false)
        XCTAssertTrue(comes { phone.store.events.contains { $0.stateChange == Event.networkLostKind } }, "looked at - a control")
        XCTAssertNil(phone.engine.escalation, "just moved - a control")
        ahead = .seconds(Self.justMoved + 1)
        room.level = -49
        listen(45)
        XCTAssertEqual(incidents(phone).last?.persistentNoise, true, "its event - a control")
        _ = pump(0.4) { false }
        XCTAssertNil(phone.engine.escalation)
        phone.engine.disarm()
    }

    /// A network that was lost for long while the noise's photo was being taken is looked at after it, as after a trip's (a guard).
    func testALossDuringItsPhotoIsLookedAtAfterIt() throws {
        let room = Room()
        let (phone, listen) = try armed(room, { $0.jammingResponse = true }, timing: { $0.blackoutDebounce = 0.3 })
        room.level = -49
        phone.camera.holdStills = true
        listen(45)
        XCTAssertTrue(comes { phone.camera.stills.count == 1 }, "the noise's photo - a control")
        phone.engine.simulateConnectivityForTesting(online: false)
        _ = pump(0.6) { false }
        XCTAssertNil(phone.engine.escalation, "not while it is taken - a control")
        phone.camera.releaseStills()
        XCTAssertTrue(comes { phone.engine.escalation == .blackout }, "after it")
        phone.engine.disarm()
    }

    /// In a flood somebody touches the screen again, which asks for one more look at a lost network, and a noise's photo begins before that look comes. The phone
    /// is looked at after the photo. Red: the first look, which sounded nothing since the phone had just been moved, was taken for this one, and nothing came.
    func testALookThatATouchAskedForComesAfterItsPhoto() throws {
        let room = Room()
        let (phone, _) = try armed(room, { $0.jammingResponse = true },
                                   timing: { $0.blackoutDebounce = 0.3; $0.stationaryWindow = Self.justMoved; $0.sustainedIdleClear = 600; $0.floodCaptureInterval = 600
                                             $0.floodWindow = 600; $0.networkAlarmDuration = 600 })
        var ahead = Duration.zero
        phone.engine.lapseClockForTesting = { ContinuousClock.now + ahead }
        for trip in 1...16 {
            phone.engine.handleTrip(trip == 16 ? .motion : .touch)
            XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "trip \(trip) - a control")
        }
        XCTAssertNotNil(phone.engine.liveFloodAnchorID, "a flood - a control")
        phone.engine.simulateConnectivityForTesting(online: false)
        XCTAssertTrue(comes { phone.store.events.contains { $0.stateChange == Event.networkLostKind } }, "looked at - a control")
        XCTAssertNotEqual(phone.engine.escalation, .blackout, "just moved - a control")
        ahead = .seconds(Self.justMoved + 1)
        let taken = phone.camera.stills.count
        phone.camera.holdStills = true
        phone.engine.handleTrip(.touch)
        XCTAssertTrue(phone.engine.tripResponder.handleANoiseThatPersists(), "a noise - a control")
        XCTAssertTrue(comes { phone.camera.stills.count == taken + 1 }, "its photo - a control")
        _ = pump(0.4) { false }
        XCTAssertNotEqual(phone.engine.escalation, .blackout, "not while it is taken - a control")
        phone.camera.releaseStills()
        XCTAssertTrue(comes { phone.engine.escalation == .blackout }, "after it")
        phone.engine.disarm()
    }

    /// In a flood of Device motion the noise has its event; the first sharp sound after it has its record too. Red: the noise had counted as Sound's own, and the
    /// sound only added its name to the flood's.
    func testItIsNoRecordOfSoundsOwn() throws {
        let room = Room()
        let (phone, listen) = try armed(room, { $0.enabledSensors.remove(.camera) },
                                        timing: { $0.floodWindow = 600; $0.sustainedIdleClear = 600; $0.floodCaptureInterval = 600 })
        for trip in 1...16 {
            phone.engine.handleTrip(.motion)
            XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "trip \(trip) - a control")
        }
        XCTAssertNotNil(phone.engine.liveFloodAnchorID, "a flood - a control")
        room.level = -49
        listen(45)
        XCTAssertEqual(incidents(phone).last?.persistentNoise, true, "its event - a control")
        phone.engine.handleTrip(.audio)
        XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "answered - a control")
        let sound = try XCTUnwrap(incidents(phone).last)
        XCTAssertEqual(sound.triggeredSensors, [.audio])
        XCTAssertNil(sound.persistentNoise, "a record of its own")
        phone.engine.disarm()
    }

    /// It began before anybody came: under the owner's own typing it is not marked as theirs, where a trip is. Red: it was.
    func testItIsNeverMarkedAsTheOwners() throws {
        let room = Room()
        let (phone, listen) = try armed(room, timing: { $0.disarmEntryTimeout = 600; $0.disarmEntryCeiling = 600; $0.disarmWarningCap = 600 })
        phone.engine.noteDisarmCandidate()
        phone.engine.beginDisarmEntry()
        room.level = -49
        listen(45)
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "answered - a control")
        phone.engine.disarm()
        XCTAssertEqual(incidents(phone).map(\.triggeredSensors), [[.audio], [.motion]], "a control")
        XCTAssertNil(incidents(phone).first?.ownerAttributed, "the noise's")
        XCTAssertEqual(incidents(phone).last?.ownerAttributed, true, "the trip's - a control")
    }

    /// While a flood's photo has the camera the noise waits, and both have theirs. Red: it did not wait, and had none.
    func testItWaitsForAFloodsPhoto() throws {
        let room = Room()
        let (phone, listen) = try armed(room)
        phone.engine.tripResponder.cadenceCaptureBusy = true
        room.level = -49
        listen(60)
        XCTAssertEqual(incidents(phone), [], "it waits")
        phone.engine.tripResponder.cadenceCaptureBusy = false
        listen(5)
        XCTAssertEqual(incidents(phone).map(\.persistentNoise), [true])
        XCTAssertNotNil(incidents(phone).first?.mediaFilename, "with its photo")
        phone.engine.disarm()
    }

    /// A wrong PIN could not have its photo, since iOS had the camera, and has it once iOS lets go. A noise's event meanwhile, which has none either, doesn't take
    /// that place. Red: it did.
    func testItTakesNoPhotoThatATripIsOwed() throws {
        let room = Room()
        let (phone, listen) = try armed(room)
        phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        phone.camera.stillError = CameraController.CameraError.captureFailed
        phone.camera.interruptionReasonValue = .anotherApp
        phone.engine.noteWrongDisarmPIN()
        XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "answered - a control")
        let pin = try XCTUnwrap(incidents(phone).last?.id)
        XCTAssertEqual(phone.engine.tripResponder.captureRetry?.eventID, pin, "its photo is owed - a control")
        room.level = -49
        listen(45)
        XCTAssertEqual(incidents(phone).last?.persistentNoise, true, "its event - a control")
        XCTAssertNil(incidents(phone).last?.mediaFilename, "without a photo - a control")
        XCTAssertEqual(phone.engine.tripResponder.captureRetry?.eventID, pin, "the wrong PIN's still")
        phone.engine.disarm()
    }

    /// Where nobody else is owed a photo, a noise whose own could not be taken has it once iOS lets go of the camera (a guard).
    func testItHasItsOwnLatePhoto() throws {
        let room = Room()
        let (phone, listen) = try armed(room)
        phone.camera.onSessionEvent?(.interrupted(.anotherApp))
        phone.camera.stillError = CameraController.CameraError.captureFailed
        phone.camera.interruptionReasonValue = .anotherApp
        room.level = -49
        listen(45)
        let noise = try XCTUnwrap(incidents(phone).last)
        XCTAssertEqual(noise.persistentNoise, true, "its event - a control")
        XCTAssertNil(noise.mediaFilename, "without a photo - a control")
        XCTAssertEqual(phone.engine.tripResponder.captureRetry?.eventID, noise.id, "its photo is owed")
        phone.camera.stillError = nil
        phone.camera.interruptionReasonValue = nil
        phone.camera.onSessionEvent?(.interruptionEnded)
        XCTAssertTrue(comes { incidents(phone).last?.mediaFilename != nil }, "and comes")
        XCTAssertEqual(incidents(phone).last?.id, noise.id, "on its own event")
        phone.engine.disarm()
    }

    /// The log is full, its older records are on this iPhone alone, and iCloud has the noise, whose photo is still being taken. A wrong PIN needs a place, and
    /// "Signal loss" another. The noise stays, with the typing's Touch and its photo. Red: it was the one to go.
    func testItStaysInAFullLogWhileItsPhotoIsTaken() throws {
        let room = Room()
        let (phone, listen) = try armed(room)
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "answered - a control")
        phone.store.merge((1...(EventStore.maxIncidentEvents - 2)).map { minutes in
            let at = Date().addingTimeInterval(-86_400 - Double(minutes) * 60)
            return Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .localOnly)
        })
        phone.camera.holdStills = true
        room.level = -49
        listen(45)
        let noise = try XCTUnwrap(incidents(phone).last)
        XCTAssertEqual(noise.persistentNoise, true, "its event - a control")
        XCTAssertEqual(incidents(phone).count, EventStore.maxIncidentEvents, "the log is full - a control")
        phone.store.setSyncState(.synced, for: noise.id)
        phone.engine.noteWrongDisarmPIN()
        phone.engine.escalate(.blackout)
        XCTAssertTrue(phone.store.events.contains(where: \.isSignalLoss), "a control")
        XCTAssertEqual(incidents(phone).count, EventStore.maxIncidentEvents, "one has gone for it - a control")
        phone.camera.releaseStills()
        XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "answered - a control")
        let kept = phone.store.events.first { $0.id == noise.id }
        XCTAssertEqual(kept?.triggeredSensors, [.audio, .touch], "its event, with the typing")
        XCTAssertNil(kept?.wrongPINCount)
        XCTAssertEqual(incidents(phone).filter { $0.wrongPINCount == 1 }.count, 1, "and the wrong PIN's own")
        XCTAssertNotNil(kept?.mediaFilename, "and its photo")
        phone.engine.disarm()
    }

    /// In Alert its message waits while somebody types on the PIN pad, as any trip's does, and comes once the pad is closed. Red: it never came.
    func testItsMessageWaitsForTheTyping() throws {
        let room = Room()
        let (phone, listen) = try armed(room, { $0.responseMode = .alert },
                                        timing: { $0.alertDuration = 60; $0.disarmEntryTimeout = 600; $0.disarmEntryCeiling = 600
                                                  $0.disarmActivityGrace = 600; $0.disarmWarningCap = 600 })
        phone.engine.noteDisarmCandidate()
        phone.engine.beginDisarmEntry()
        phone.engine.noteDisarmActivity()
        room.level = -49
        listen(45)
        XCTAssertEqual(incidents(phone).last?.persistentNoise, true, "its event - a control")
        XCTAssertFalse(phone.engine.alertActive, "it waits")
        phone.engine.endDisarmEntry()
        XCTAssertTrue(comes { phone.engine.alertActive }, "and comes")
        phone.engine.disarm()
    }

    /// A phone armed in a loud room, louder than the ceiling of Sound's bar: the room itself is no noise. Nor is one that Sound first hears once armed, its
    /// calibration having heard nothing.
    func testALoudRoomIsNoNoise() throws {
        for heardNothing in [false, true] {
            let room = Room()
            room.level = -24
            let phone = Item290ArmedRig.phone { $0.enabledSensors = [.touch, .audio] }
            let audio = try XCTUnwrap(phone.engine.monitorForTesting(.audio) as? AudioMonitor)
            audio.recordingForTesting = { room.hears }
            audio.currentLevelForTesting = { room.level }
            audio.uptimeForTesting = { room.now }
            audio.recorderStartForTesting = { (true, true) }
            audio.deactivateAudioSessionForTesting = {}
            room.hears = !heardNothing
            Item290ArmedRig.arm(phone)
            room.hears = true
            let earlier = incidents(phone).count
            let tick = audio.queuedMeterTickForTesting(calibration: false)
            for _ in 0..<1_200 { room.now += 0.1; tick() }
            Item290ArmedRig.pump(until: { false }, timeout: 0.3)
            XCTAssertFalse(incidents(phone).dropFirst(earlier).contains { $0.persistentNoise == true }, "its calibration heard nothing: \(heardNothing)")
            phone.engine.disarm()
        }
    }

    // MARK: - On a full log

    /// An armed session's first 50 incidents stay on a full log while it is live. A machine that goes on and off near the phone doesn't use those places up; a
    /// noise that a trip or a wrong PIN has joined counts as that. Red: its events had all of them, and the first trip after them had none.
    func testItsEventsTakeNoneOfTheFirstPlaces() {
        let session = UUID().uuidString
        func event(_ minute: Int, _ sensors: [SensorType], noise: Bool? = nil, wrongPINs: Int? = nil) -> Event {
            let at = Date(timeIntervalSince1970: 1_800_000_000 + Double(minute) * 60)
            var event = Event(startDate: at, endDate: at, triggeredSensors: sensors, cloudSyncState: .localOnly, wrongPINCount: wrongPINs)
            event.armedSession = session
            event.persistentNoise = noise
            return event
        }
        let noises = (0..<EventStore.liveSessionFirstIncidents + 10).map { event($0, [.audio], noise: true) }
        let others = [event(100, [.motion]), event(101, [.motion, .audio], noise: true), event(102, [.audio], noise: true, wrongPINs: 1), event(103, [.audio])]
        XCTAssertEqual(EventStore.liveSessionPins((noises + others).reversed(), liveSession: session), Set(others.map(\.id)))
    }

    // MARK: - The rule by itself

    /// So many seconds of a room at `rise` dB over itself, a reading each tenth. Answers when events came, in seconds from the first reading.
    private func events(_ parts: [(seconds: Double, rise: Double)], trips: Bool = false, pauseAfter: Int? = nil, pause: Double = 600) -> [Int] {
        var noise = PersistentNoise(), now = 1_000.0, found: [Int] = []
        for (index, part) in parts.enumerated() {
            for _ in 0..<Int(part.seconds * 10) {
                now += 0.1
                if noise.isDue(rise: part.rise, trips: trips, at: now) {
                    noise.heard(at: now)
                    found.append(Int((now - 1_000).rounded()))
                }
            }
            if index == pauseAfter { now += pause }
        }
        return found
    }

    /// Half of the last minute at 10 dB; a little less of either is not enough.
    func testHalfOfTheLastMinute() {
        XCTAssertEqual(events([(29, 10), (31, 0)]), [])
        XCTAssertEqual(events([(31, 10)]), [30])
        XCTAssertEqual(events([(15, 10), (20, 0), (16, 10)]), [50], "in two parts")
        XCTAssertEqual(events([(600, 9.9)]), [])
        XCTAssertEqual(events(Array(repeating: [(25.0, 12.0), (35, 0)], count: 20).flatMap { $0 }), [])
    }

    /// While it lasts, every two hours, also when it has become a little quieter. It is over after a minute within 6 dB of the room with no trip; then the next
    /// comes at the earliest half an hour after the last.
    func testEveryTwoHoursAndNoSoonerThanHalfAnHour() {
        XCTAssertEqual(events([(4.5 * 3_600, 11)]), [30, 7_230, 14_430])
        XCTAssertEqual(events([(40, 11), (7_300, 7)]), [30, 7_230], "quieter, and not over")
        XCTAssertEqual(events([(40, 11), (59, 5), (7_300, 11)]), [30, 7_230], "a break of less than a minute")
        XCTAssertEqual(events([(40, 11), (70, 5), (3_000, 11)]), [30, 1_830], "over, and back at once")
        XCTAssertEqual(events([(40, 11), (3_000, 5), (100, 11)]), [30, 3_070], "over, and back later")
        XCTAssertEqual(events([(40, 11), (70, 5), (3_000, 11)], trips: true), [30], "with Sound's trips all the while it is not over")
    }

    /// Its event of every two hours comes only while the noise is there. After a quiet spell in which two hours are up it is over, and what comes back is a new one.
    /// Red: the event came into the quiet, and what came back counted as the same.
    func testTheNextEventNeedsTheNoise() {
        XCTAssertEqual(events([(7_180, 11), (65, 0), (2_000, 11)]), [30, 7_275], "two hours are up in the quiet")
        XCTAssertEqual(events([(40, 11), (100, 0)], pauseAfter: 0, pause: 8_000), [30], "or while nothing was heard")
        XCTAssertEqual(events([(7_210, 11), (30, 0), (100, 11)]), [30, 7_240], "a shorter one is no end: with its next reading")
        XCTAssertEqual(events([(40, 11), (1_740, 0), (40, 11), (65, 0), (2_000, 11)]), [30, 1_830, 3_630], "the quiet had begun before its event")
    }

    /// A pause, as for a clip with sound or the siren, counts neither for the noise nor for the quiet.
    func testAPauseCountsForNothing() {
        XCTAssertEqual(events([(20, 11), (9, 11)], pauseAfter: 0), [])
        XCTAssertEqual(events([(20, 11), (32, 11)], pauseAfter: 0), [650], "heard again for half a minute")
        XCTAssertEqual(events([(40, 11), (30, 5), (20, 5), (7_000, 11)], pauseAfter: 1), [30, 7_230], "30 and 20 seconds of quiet with ten minutes between them")
    }

    // MARK: - The record

    /// Another device reads it back and shows the same row; one record without it is written and signed as before.
    func testTheRecordOnAnotherDeviceAndSigned() throws {
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.audio], cloudSyncState: .pending)
        XCTAssertFalse(event.evidenceFacts.contains { $0.key == "persistentNoise" })
        XCTAssertFalse(try XCTUnwrap(String(bytes: XCTUnwrap(event.metadataJSON), encoding: .utf8)).contains("persistentNoise"))
        XCTAssertEqual(event.sensorSummary, "Sound")
        event.persistentNoise = true
        XCTAssertEqual(event.evidenceFacts.last, EvidenceJSON.Member("persistentNoise", .bool(true)))
        let copy = try XCTUnwrap(CloudExfiltrator.event(from: CloudExfiltrator.makeMetaRecord(event, deviceName: "iPhone Air", thumbnailURL: nil)))
        XCTAssertEqual(copy.sensorSummary, Self.row)
    }

    /// Shared, a noise alone is a log entry in its own words, with its clip's length, here and as another device's copy. It is no trip, so no "tamper event", and
    /// no "Sound triggered". What something joined, a tripwire or a wrong PIN, stays a tamper event, and so does any trip of Sound's. Red: "Malinois tamper
    /// event on … - Sound triggered." for a fan (astra-117-8).
    func testSharedItIsALogEntryOfANoise() throws {
        let at = "Dec 24, 2026 at 3:14 AM"
        var noise = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.audio], cloudSyncState: .pending)
        XCTAssertEqual(noise.shareSentence(timestamp: at), "Malinois tamper event on \(at) - Sound triggered.", "a trip of Sound's - a control")
        noise.persistentNoise = true
        XCTAssertEqual(noise.shareSentence(timestamp: at), "Malinois log entry on \(at): Sound, a noise that persists.")
        let copy = try XCTUnwrap(CloudExfiltrator.event(from: CloudExfiltrator.makeMetaRecord(noise, deviceName: "iPhone Air", thumbnailURL: nil)))
        XCTAssertEqual(copy.shareSentence(timestamp: at), "Malinois log entry on \(at): Sound, a noise that persists.", "another device's copy")
        var clip = noise
        (clip.mediaFilename, clip.primaryCamera, clip.primaryDuration) = ("clip.mov", "front", 5)
        XCTAssertEqual(clip.shareSentence(timestamp: at), "Malinois log entry on \(at): Sound, a noise that persists. Recording: Front 5.0 s.")
        var jolted = noise
        jolted.triggeredSensors = [.motion, .audio]
        XCTAssertEqual(jolted.shareSentence(timestamp: at), "Malinois tamper event on \(at) - Device motion triggered during a noise that persists.",
                       "a jolt joined it")
        var typed = noise
        typed.wrongPINCount = 1
        XCTAssertEqual(typed.shareSentence(timestamp: at), "Malinois tamper event on \(at) - Wrong PIN entered during a noise that persists.",
                       "a wrong PIN joined it")
    }

    /// What joined a noise is told as in any other event, with Sound left out: the noise is named at the end, once. So it is with two tripwires, with a wrong PIN
    /// beside one, with a run of trips, and with a clip. Red: "Device motion, Sound triggered", as if a sudden sound had been heard.
    func testSharedWhatJoinedANoiseIsToldWithoutSound() {
        func clause(_ sensors: [SensorType], _ change: (inout Event) -> Void = { _ in }) -> String {
            var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: sensors, cloudSyncState: .pending)
            event.persistentNoise = true
            change(&event)
            return event.shareSentence(timestamp: "3:14 AM")
        }
        let during = " during a noise that persists."
        XCTAssertEqual(clause([.touch, .audio, .motion]), "Malinois tamper event on 3:14 AM - Touch, Device motion triggered" + during)
        XCTAssertEqual(clause([.motion, .audio]) { $0.wrongPINCount = 2 }, "Malinois tamper event on 3:14 AM - Device motion, wrong PIN entered 2 times" + during)
        XCTAssertEqual(clause([.motion, .audio]) { $0.sustainedCount = 14 }, "Malinois tamper event on 3:14 AM - Device motion, sustained ×14 triggered" + during)
        XCTAssertEqual(clause([.motion, .audio]) { ($0.mediaFilename, $0.primaryCamera, $0.primaryDuration) = ("clip.mov", "front", 5) },
                       "Malinois tamper event on 3:14 AM - Device motion triggered\(during) Recording: Front 5.0 s.")
    }

    /// What Sound's switch says of it, in Settings and in Test Sensors (the developer's words, 2026-12-24).
    func testSoundsSwitchNamesItToo() {
        XCTAssertEqual(SensorType.audio.summary, "A sudden sound nearby, or a noise that goes on, louder than the room's usual level.")
    }

    // MARK: - A trip of Sound that joins a flood

    /// In a loud noise Sound's trips join one record, several a second. Each leaves the other tripwires as they are; one of another tripwire that joins frees them
    /// all, as before. Red: Sound's freed them all too.
    func testAJoinedTripOfSoundLeavesTheOtherTripwiresAlone() throws {
        let room = Room()
        let (phone, _) = try armed(room, { $0.enabledSensors.remove(.camera) }, timing: { $0.floodWindow = 600; $0.sustainedIdleClear = 600 })
        let motion = Item290LatchingMonitor(type: .motion)
        phone.engine.replaceMonitorForTesting(motion)
        for trip in 1...12 {
            phone.engine.handleTrip(.audio)
            XCTAssertTrue(comes { phone.engine.sessionPhase == .watching }, "trip \(trip) - a control")
        }
        let flood = try XCTUnwrap(incidents(phone).last { $0.sustainedCount != nil }, "a flood - a control")
        let before = motion.restingPlaces
        XCTAssertGreaterThan(before, 0, "an answered trip frees every tripwire - a control")
        for _ in 0..<5 { phone.engine.handleTrip(.audio) }
        XCTAssertEqual(phone.store.events.first { $0.id == flood.id }?.sustainedCount, 7, "they joined, each heard - a control")
        XCTAssertEqual(motion.restingPlaces, before, "Sound's")
        phone.engine.disarm()
    }
}
