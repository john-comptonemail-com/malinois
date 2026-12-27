//
//  Item290ResponseVisibleTests.swift
//  MalinoisTests
//
//  BACKLOG 290, the changes of docs/design/1.17/response-table.md, section 2, that somebody who uses Malinois can notice (ADR 0126). Change 2:
//  in a flood, a tripwire that had no record of its own in the last minute has one, with its photo or clip and its alert, but for the tripwire
//  that is over its own limit. They go in by a trip and read what was recorded, photographed, sent and shown; the table's own cells are in
//  Item290ResponseRulesTests.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290ResponseVisibleTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Visible")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The phone

    /// Armed on Pro with a network and a photo for each trip, in Stealth, "Alarm on suspected attack" off, unless `configure` says otherwise. A
    /// flood goes on until the test ends it, and none of its timed photos comes in between unless `change` says so.
    private func armed(_ change: (inout EngineTiming) -> Void = { _ in }, _ configure: (AppSettings) -> Void = { _ in }) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sustainedIdleClear = 30
        timing.floodCaptureInterval = 60
        change(&timing)
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion, .power, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
            configure($0)
        }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        Item290ArmedRig.arm(phone)
        return phone
    }

    private func isAnswered(_ phone: Item290ArmedPhone, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 4), "\(what) is answered - a control",
                      file: file, line: line)
    }

    private func trip(_ phone: Item290ArmedPhone, _ sensor: SensorType, file: StaticString = #filePath, line: UInt = #line) {
        phone.engine.handleTrip(sensor)
        isAnswered(phone, "\(sensor)", file: file, line: line)
    }

    /// The phone is being shaken: eleven trips of Motion that have a record each, the eleventh a flood's, and nine that join it. Twenty in all,
    /// past both limits.
    private func shake(_ phone: Item290ArmedPhone, file: StaticString = #filePath, line: UInt = #line) throws -> UUID {
        for _ in 0..<11 { trip(phone, .motion, file: file, line: line) }
        let flood = try XCTUnwrap(phone.engine.liveFloodAnchorID, "a flood - a control", file: file, line: line)
        for _ in 0..<9 { trip(phone, .motion, file: file, line: line) }
        XCTAssertEqual(record(flood, phone)?.sustainedCount, 10, "nine joined it - a control", file: file, line: line)
        return flood
    }

    private func record(_ id: UUID, _ phone: Item290ArmedPhone) -> Event? { phone.store.events.first { $0.id == id } }

    /// The records a trip of `sensor` started, but for a flood's, oldest first.
    private func own(_ sensor: SensorType, _ phone: Item290ArmedPhone) -> [Event] {
        phone.store.events.reversed().filter { !$0.isStateChange && $0.sustainedCount == nil && $0.triggeredSensors.contains(sensor) }
    }

    // MARK: - Change 2: another tripwire in a flood

    /// The phone is being shaken and the cable is pulled: its own record, photo and alert. The flood goes on beside it, without its name. Again within
    /// the minute it joins. Red: the first time it joined too, with neither photo nor alert.
    func testTheCablePulledInAFloodHasItsOwnRecordPhotoAndAlert() throws {
        let phone = armed()
        let flood = try shake(phone)
        var alerts: [UUID] = []
        phone.engine.cloudCoordinator.factPushedForTesting = { if !$0.isStateChange { alerts.append($0.id) } }
        trip(phone, .power)
        XCTAssertEqual(own(.power, phone).map(\.triggeredSensors), [[.power]], "one record of its own")
        let cable = own(.power, phone).first
        XCTAssertNotNil(cable?.mediaFilename, "with its photo")
        XCTAssertTrue(cable.map { alerts.contains($0.id) } ?? false, "and its alert")
        XCTAssertEqual(record(flood, phone)?.triggeredSensors, [.motion], "not the flood's")
        XCTAssertEqual(record(flood, phone)?.sustainedCount, 10, "nor counted with it")
        XCTAssertEqual(phone.engine.liveFloodAnchorID, flood, "the flood goes on")
        trip(phone, .motion)
        XCTAssertEqual(record(flood, phone)?.sustainedCount, 11, "and the shaking joins it as before")
        trip(phone, .power)
        XCTAssertEqual(own(.power, phone).count, 1, "again within the minute: no second record")
        XCTAssertEqual(record(flood, phone)?.triggeredSensors, [.motion, .power], "it joins by its name")
        phone.engine.disarm()
    }

    /// What counts is a tripwire's own records, not its trips: one that trips again and again below its limit has a record of its own at least every two
    /// minutes, however long the flood lasts. The shaking itself, over its limit, goes on joining. The minute is three seconds here. Red: once it had joined
    /// it went on joining for as long as its trips came within a minute of each other.
    func testATripwireHasItsOwnAgainAMinuteAfterItsLast() throws {
        let phone = armed { $0.floodWindow = 3 }
        for _ in 0..<11 { trip(phone, .motion) }
        let flood = try XCTUnwrap(phone.engine.liveFloodAnchorID, "a flood - a control")
        let shakeOn = { (seconds: TimeInterval) in
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                self.trip(phone, .motion)
                Item290ArmedRig.pump(until: { false }, timeout: 0.1)
            }
        }
        shakeOn(0.5)
        let shaken = own(.motion, phone).count
        trip(phone, .power)
        shakeOn(1.7)
        trip(phone, .power)
        XCTAssertEqual(own(.power, phone).count, 1, "within the minute it joins")
        shakeOn(1.7)
        trip(phone, .power)
        XCTAssertEqual(own(.power, phone).count, 2, "a minute after its last record its own again, whatever joined meanwhile")
        shakeOn(0.5)
        XCTAssertEqual(phone.engine.liveFloodAnchorID, flood, "still the same flood - a control")
        XCTAssertEqual(own(.motion, phone).count, shaken, "the shaking, over its own limit, has none")
        phone.engine.disarm()
    }

    /// The cable is pulled while a photo is being taken: it joins that record, as ever. That is no record of its own, so the next trip has one.
    func testATripThatJoinedAPhotoIsNoRecordOfItsOwn() throws {
        let phone = armed()
        let flood = try shake(phone)
        phone.camera.holdStills = true
        let taken = phone.camera.stills.count
        phone.engine.noteWrongDisarmPIN()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.camera.stills.count == taken + 1 && phone.engine.sessionPhase == .responding }, timeout: 4),
                      "its photo is being taken - a control")
        phone.engine.handleTrip(.power)
        phone.camera.holdStills = false
        phone.camera.releaseStills()
        isAnswered(phone, "the wrong PIN")
        XCTAssertEqual(own(.power, phone).map(\.wrongPINCount), [1], "it is on the wrong PIN's record")
        trip(phone, .power)
        XCTAssertEqual(own(.power, phone).count, 2, "the next has its own")
        XCTAssertEqual(record(flood, phone)?.triggeredSensors, [.motion])
        phone.engine.disarm()
    }

    /// With "Alarm on suspected attack" on, the cable pulled in a flood whose warning has faded brings that warning back at once, as every trip of a flood did
    /// in 1.16, and in Siren mode the siren, loud. With the switch off Stealth shows nothing, and a noise or a wrong PIN brings no flood's warning. Red:
    /// nothing came at once, and in Stealth nothing at all.
    func testAnotherTripwireBringsAFloodsWarningBack() throws {
        let cases: [(String, set: (ResponseMode, switchIsOn: Bool), Bool, (Item290ArmedPhone) -> Void)] = [
            ("the cable, Stealth", (.stealth, true), true, { $0.engine.handleTrip(.power) }),
            ("the cable, Siren mode", (.siren, true), true, { $0.engine.handleTrip(.power) }),
            ("the cable, the switch off", (.stealth, false), false, { $0.engine.handleTrip(.power) }),
            ("a noise", (.stealth, true), false, { XCTAssertTrue($0.engine.tripResponder.handleANoiseThatPersists(), "a control") }),
            ("a wrong PIN", (.stealth, true), false, { $0.engine.noteWrongDisarmPIN() }),
        ]
        for (what, set, comesBack, happens) in cases {
            let phone = armed({ $0.alertDuration = 30 }, { $0.responseMode = set.0; $0.jammingResponse = set.switchIsOn; $0.sirenRampUp = true })
            _ = try shake(phone)
            phone.engine.carryOut(phone.engine.shown(.itsTimeIsOver))
            XCTAssertFalse(phone.engine.alertActive, "faded - a control, \(what)")
            phone.camera.holdStills = true
            let earlier = phone.store.events.count
            happens(phone)
            XCTAssertEqual(phone.engine.sessionPhase, .responding, "a record and a photo of its own - a control, \(what)")
            XCTAssertEqual(phone.store.events.count, earlier + 1, "a control, \(what)")
            XCTAssertEqual(phone.engine.escalation, comesBack ? .flood : nil, what)
            if set.0 == .siren {
                XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.siren.isPlaying }, timeout: 3), "its siren, \(what)")
                XCTAssertEqual(phone.engine.siren.startLevelForTesting, 1, "loud, \(what)")
            }
            phone.camera.releaseStills()
            isAnswered(phone, what)
            phone.engine.disarm()
        }
    }

    // MARK: - Change 2: the lens of a flood's photo

    /// Rear is chosen. Somebody touches the screen in a flood: the front camera, which sees who it is, for the touch's own record and for the
    /// flood's photo that a later touch brings. A movement's stays the rear. Red: a flood's photo was taken from the rear whatever brought it.
    func testATouchInAFloodIsPhotographedFromTheFront() throws {
        let phone = armed({ $0.floodCaptureInterval = 0.3 }, { $0.enabledSensors.insert(.vision); $0.cameraPosition = .rear })
        let flood = try shake(phone)
        let photos = { phone.store.events.reversed().filter { $0.sustainedCount == 1 && $0.id != flood && $0.mediaFilename != nil } }
        trip(phone, .touch)
        XCTAssertEqual(own(.touch, phone).map(\.primaryCamera), ["front"], "the touch's own")
        for (sensor, lens) in [(SensorType.touch, "front"), (.motion, "rear")] {
            Item290ArmedRig.pump(until: { false }, timeout: 0.5)   // the next flood photo is due, and none is being taken
            let before = photos().count
            trip(phone, sensor)
            XCTAssertTrue(Item290ArmedRig.pump(until: { photos().count > before }, timeout: 3), "the flood's photo, by \(sensor) - a control")
            XCTAssertEqual(photos().last?.triggeredSensors, [sensor], "\(sensor)'s - a control")
            XCTAssertEqual(photos().last?.primaryCamera, lens, "by \(sensor)")
        }
        phone.engine.disarm()
    }

    // MARK: - Change 7: a warning that faded in a flood

    /// Siren mode, the switch off: the phone is put down until the siren is over, and taken up again. The siren comes back, quiet at first as after any trip. Red:
    /// nothing for the rest of the shaking.
    func testAFadedSirenComesBackQuietly() throws {
        let phone = armed({ $0.alertDuration = 0.4 }, { $0.responseMode = .siren; $0.sirenRampUp = true })
        phone.engine.siren.stop()
        _ = try shake(phone)
        phone.engine.carryOut(phone.engine.shown(.itsTimeIsOver))
        XCTAssertFalse(phone.engine.alertActive || phone.engine.siren.isPlaying, "over - a control")
        phone.engine.handleTrip(.motion)
        XCTAssertTrue(phone.engine.alertActive, "the message is back")
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.siren.isPlaying }, timeout: 3), "and the siren plays")
        XCTAssertEqual(phone.engine.siren.startLevelForTesting, SirenPlayer.rampStartVolume, "quietly")
        phone.engine.disarm()
    }

    /// Somebody types on the PIN pad as the next trip comes: the message waits, as any trip's does, and comes once the typing ends. Red: it never came.
    func testAFadedWarningWaitsForTheTyping() throws {
        let phone = armed({ $0.alertDuration = 30; $0.disarmEntryTimeout = 60; $0.disarmActivityGrace = 0.5; $0.disarmWarningCap = 30 }, { $0.responseMode = .alert })
        _ = try shake(phone)
        phone.engine.carryOut(phone.engine.shown(.itsTimeIsOver))
        XCTAssertFalse(phone.engine.alertActive, "over - a control")
        phone.engine.noteDisarmCandidate()
        phone.engine.beginDisarmEntry()
        phone.engine.noteDisarmActivity()
        phone.engine.handleTrip(.motion)
        XCTAssertFalse(phone.engine.alertActive, "it waits")
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.engine.alertActive }, timeout: 4), "and comes")
        phone.engine.disarm()
    }

    /// Stealth shows none, however long the flood lasts. A guard.
    func testStealthShowsNoneInAFlood() throws {
        let phone = armed()
        _ = try shake(phone)
        XCTAssertFalse(phone.engine.alertActive)
        phone.engine.disarm()
    }
}
