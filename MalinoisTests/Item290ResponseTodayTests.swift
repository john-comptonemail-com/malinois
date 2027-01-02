//
//  Item290ResponseTodayTests.swift
//  MalinoisTests
//
//  BACKLOG 290, what Malinois does when something trips (docs/design/1.17/response-table.md, Appendix E's step 1): the cells of the page's
//  table that no test held, on the code as it is before its rules move into one place. They go in by a trip, a PIN, a lost network or a
//  failed send, and read what was recorded, photographed, sent, shown and sounded, never a rule by itself: the move's steps 2 to 4 leave
//  them as they are. Each passes when it is written. A few hold what a later change of the page alters, and turn round with it.
//

import os
import XCTest
@testable import Malinois

@MainActor
final class Item290ResponseTodayTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Response")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The phone

    /// The short times, with a flood that goes on until the test ends it, alerts that stay up, and a pad that stays open and quiet.
    private static let timing: EngineTiming = {
        var t = EngineCharacterizationTests.fastTiming
        t.sustainedIdleClear = 30
        t.alertDuration = 30
        t.disarmEntryTimeout = 60
        t.disarmEntryCeiling = 120
        t.disarmActivityGrace = 20
        t.disarmWarningCap = 30
        return t
    }()

    private static func times(_ change: (inout EngineTiming) -> Void) -> EngineTiming {
        var timing = timing
        change(&timing)
        return timing
    }

    /// Armed on Pro with a network, a front photo for each trip, in Stealth, "Alarm on suspected attack" off, unless `configure` says otherwise.
    private func armed(_ timing: EngineTiming = Item290ResponseTodayTests.timing, online: Bool = true,
                       _ configure: (AppSettings) -> Void = { _ in }) -> Item290ArmedPhone {
        let phone = Item290ArmedRig.phone(timing: timing) {
            $0.enabledSensors = [.touch, .motion, .power, .camera]
            $0.captureMode = .photo
            $0.cameraPosition = .front
            configure($0)
        }
        phone.engine.evidencePushForTesting = { _ in .init(syncState: .synced, metaFailureWasInterference: nil) }
        phone.engine.simulateConnectivityForTesting(online: online)
        Item290ArmedRig.arm(phone)
        return phone
    }

    private func pump(_ seconds: TimeInterval) { Item290ArmedRig.pump(until: { false }, timeout: seconds) }

    private func wait(_ what: String, file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool) {
        XCTAssertTrue(Item290ArmedRig.pump(until: condition, timeout: 4), what, file: file, line: line)
    }

    /// `count` trips of `sensors` in turn, each answered before the next.
    private func trip(_ phone: Item290ArmedPhone, _ sensors: SensorType..., times count: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        for index in 0..<count {
            phone.engine.handleTrip(sensors[index % sensors.count])
            wait("trip \(index + 1) is answered - a control", file: file, line: line) { phone.engine.sessionPhase == .watching }
        }
    }

    /// The records of trips, wrong PINs and floods, oldest first. A flood's are those with a count.
    private func records(_ phone: Item290ArmedPhone) -> [Event] {
        phone.store.events.reversed().filter { !$0.isStateChange && $0.interrupted != true && !$0.triggeredSensors.isEmpty }
    }

    private func floods(_ phone: Item290ArmedPhone) -> [Event] { records(phone).filter { $0.sustainedCount != nil } }

    /// The records sent quickly, the alerts of the owner's other devices, each once: as they are asked for, not as they arrive.
    @MainActor private final class Sent {
        private(set) var ids: [UUID] = []
        init(_ phone: Item290ArmedPhone) {
            phone.engine.cloudCoordinator.factPushedForTesting = { [weak self] event in
                if !event.isStateChange, self?.ids.contains(event.id) == false { self?.ids.append(event.id) }
            }
        }
    }

    /// A flood of Motion under way: its eleventh trip's record, handled.
    private func floodUnderWay(_ phone: Item290ArmedPhone, file: StaticString = #filePath, line: UInt = #line) throws -> Event {
        trip(phone, .motion, times: 11, file: file, line: line)
        return try XCTUnwrap(floods(phone).first { $0.id == phone.engine.liveFloodAnchorID }, "the flood's record - a control", file: file, line: line)
    }

    private func record(_ event: Event, in phone: Item290ArmedPhone) -> Event? { phone.store.events.first { $0.id == event.id } }

    // MARK: - Row 1: the camera has another photo to finish

    /// A trip finds the photo of a "Signal loss" still being taken: its record is there at once and gets one photo when the camera is free. Of two
    /// such trips the later gets it, and the earlier one's record says that the camera was busy.
    func testATripThatFindsASignalLosssPhotoRunningGetsItsOwnLater() throws {
        for count in [1, 2] {
            let phone = armed(Self.times { $0.blackoutDebounce = 0.2 }) { $0.jammingResponse = true }
            let before = Set(records(phone).map(\.id))
            phone.camera.holdStills = true
            phone.engine.simulateConnectivityForTesting(online: false)
            wait("the photo of the Signal loss - a control") { phone.camera.stills.count == 1 }
            for sensor in [SensorType.touch, .motion].prefix(count) { trip(phone, sensor) }
            let mine = records(phone).filter { !before.contains($0.id) }
            XCTAssertEqual(mine.count, count, "each has its record at once")
            XCTAssertEqual(mine.compactMap(\.mediaFilename), [], "and no photo yet")
            phone.camera.releaseStills()
            let last = try XCTUnwrap(mine.last)
            wait("the later one's photo, \(count)") { record(last, in: phone)?.mediaFilename != nil }
            pump(0.3)
            XCTAssertEqual(phone.camera.stills.count, 2, "one photo more, \(count)")
            if count == 2 {
                XCTAssertNil(record(mine[0], in: phone)?.mediaFilename, "none for the earlier")
                XCTAssertEqual(record(mine[0], in: phone)?.captureFailure, CaptureFailureReason.cameraBusy.rawValue, "which says why")
            }
            phone.engine.disarm()
        }
    }

    /// The same with a flood's photo, found by a wrong PIN, which no flood takes in.
    func testAWrongPINThatFindsAFloodsPhotoRunningGetsItsOwnLater() throws {
        let phone = armed()
        _ = try floodUnderWay(phone)
        pump(0.35)   // the next flood photo is due
        phone.camera.holdStills = true
        let taken = phone.camera.stills.count
        phone.engine.handleTrip(.motion)
        wait("a flood's photo - a control") { phone.camera.stills.count == taken + 1 }
        phone.engine.noteWrongDisarmPIN()
        wait("the wrong PIN's record says that the camera is busy") {
            records(phone).first { $0.wrongPINCount == 1 }?.captureFailure == CaptureFailureReason.cameraBusy.rawValue
        }
        phone.camera.releaseStills()
        wait("its photo, once the camera is free") { records(phone).first { $0.wrongPINCount == 1 }?.mediaFilename != nil }
        phone.engine.disarm()
    }

    // MARK: - Row 2: what comes during a photo

    /// The same tripwire again during its own photo leaves nothing: no record, no count, no name twice. Another one joins by its name.
    func testARepeatDuringAPhotoLeavesNothingAndAnotherTripwireItsName() throws {
        let phone = armed()
        phone.camera.holdStills = true
        phone.engine.handleTrip(.motion)
        wait("its photo is being taken - a control") { phone.camera.stills.count == 1 }
        phone.engine.handleTrip(.motion)
        phone.camera.releaseStills()
        wait("answered - a control") { phone.engine.sessionPhase == .watching }
        let first = try XCTUnwrap(records(phone).last)
        XCTAssertEqual(records(phone).count, 1, "one record")
        XCTAssertEqual(first.triggeredSensors, [.motion])
        XCTAssertNil(first.sustainedCount, "and nothing says that there was a second")
        phone.camera.holdStills = true
        phone.engine.handleTrip(.motion)
        wait("the next photo is being taken - a control") { phone.camera.stills.count == 2 }
        phone.engine.handleTrip(.power)
        phone.camera.releaseStills()
        wait("answered - a control") { phone.engine.sessionPhase == .watching }
        XCTAssertEqual(records(phone).map(\.triggeredSensors), [[.motion], [.motion, .power]], "another one joins by its name")
        phone.engine.disarm()
    }

    // MARK: - Rows 3a and 3b: a flood

    /// Ten trips of one tripwire in a minute are ten records, and the eleventh's is a flood's. Fifteen of all are fifteen, and the sixteenth's is.
    func testBothSidesOfEachLimit() {
        for (sensors, limit) in [([SensorType.motion], 10), ([.motion, .power, .touch], 15)] {
            let phone = armed()
            let before = records(phone).count
            for index in 0..<limit { trip(phone, sensors[index % sensors.count]) }
            XCTAssertEqual(records(phone).count, before + limit, "each has a record of its own, \(limit)")
            XCTAssertNil(phone.engine.liveFloodAnchorID, "\(limit) are no flood")
            trip(phone, sensors[limit % sensors.count])
            XCTAssertEqual(records(phone).count, before + limit + 1, "the next has one too")
            XCTAssertEqual(records(phone).last?.sustainedCount, 1, "and it is a flood's: \(limit + 1)")
            XCTAssertEqual(phone.engine.liveFloodAnchorID, records(phone).last?.id)
            phone.engine.disarm()
        }
    }

    /// With Camera off the trip that makes it a flood is sent, as every trip's record, and no later one of the flood: no photo, so no alert. With
    /// Camera on each of the flood's photos is a record of its own, and an alert.
    func testTheAlertsOfAFloodWithCameraOffAndOn() throws {
        for camera in [false, true] {
            let phone = armed { if !camera { $0.enabledSensors.remove(.camera) } }
            let sent = Sent(phone)
            let flood = try floodUnderWay(phone)
            XCTAssertTrue(sent.ids.contains(flood.id), "the flood's own record, Camera on: \(camera)")
            let alerts = sent.ids.count
            for _ in 0..<3 {
                pump(0.35)   // past the time between two flood photos
                wait("the photo before it is through - a control") { !phone.engine.cadenceCaptureBusy }   // a trip during it gets none, and on a busy Mac it takes longer
                trip(phone, .motion)
            }
            pump(0.2)
            XCTAssertEqual(sent.ids.count, alerts + (camera ? 3 : 0), "Camera on: \(camera)")
            XCTAssertEqual(floods(phone).filter { $0.id != flood.id && $0.sustainedCount == 1 }.count, camera ? 3 : 0, "Camera on: \(camera)")
            XCTAssertEqual(record(flood, in: phone)?.sustainedCount, 4, "all three are counted, Camera on: \(camera)")
            phone.engine.disarm()
        }
    }

    /// Another tripwire in a flood of Motion's: with up to fifteen trips in all each of its trips has its own record, photo and alert. Past them its
    /// second within the minute joins the flood's by its name, with none of them; its first is change 2's (Item290ResponseVisibleTests).
    func testAnotherTripwireInAFlood() throws {
        let phone = armed { $0.enabledSensors = [.touch, .motion, .power, .camera] }
        let sent = Sent(phone)
        let flood = try floodUnderWay(phone)   // eleven
        trip(phone, .power)   // the twelfth of all
        let own = try XCTUnwrap(records(phone).last)
        XCTAssertEqual(own.triggeredSensors, [.power], "its own record")
        XCTAssertNil(own.sustainedCount)
        XCTAssertNotNil(own.mediaFilename, "its photo")
        XCTAssertTrue(sent.ids.contains(own.id), "its alert")
        trip(phone, .motion, times: 4)   // sixteen
        let count = records(phone).count, alerts = sent.ids.count
        pump(0.1)
        phone.engine.handleTrip(.power)
        XCTAssertEqual(record(flood, in: phone)?.triggeredSensors, [.motion, .power], "past fifteen it joins by its name")
        XCTAssertEqual(records(phone).filter { $0.triggeredSensors == [.power] && $0.sustainedCount == nil }.count, 1, "with no second record of its own")
        XCTAssertLessThanOrEqual(records(phone).count - count, 1, "a flood's photo at most")
        XCTAssertLessThanOrEqual(sent.ids.count - alerts, 1)
        phone.engine.disarm()
    }

    /// A flood's photo is due, and in the same moment a wrong PIN takes the camera: the flood's photo is given up, its trip is counted, and the
    /// wrong PIN has its own.
    func testAFloodsPhotoIsGivenUpToAnotherCapture() throws {
        let phone = armed()
        let flood = try floodUnderWay(phone)
        pump(0.35)
        let taken = phone.camera.stills.count, count = floods(phone).count
        phone.engine.handleTrip(.motion)   // its photo is due, a step from now
        phone.engine.noteWrongDisarmPIN()
        wait("the wrong PIN is answered - a control") { phone.engine.sessionPhase == .watching }
        pump(0.2)
        XCTAssertEqual(phone.camera.stills.count, taken + 1, "one photo")
        XCTAssertNotNil(records(phone).first { $0.wrongPINCount == 1 }?.mediaFilename, "the wrong PIN's")
        XCTAssertEqual(floods(phone).count, count, "no record of a flood's photo")
        XCTAssertEqual(record(flood, in: phone)?.sustainedCount, 2, "the trip is counted")
        phone.engine.disarm()
    }

    /// A flood ends while another record's photo is still being taken: its final count is sent, the other record is not touched, and the next trip
    /// past the limit begins a flood's record of its own.
    func testAFloodThatEndsDuringAnotherRecordsCapture() throws {
        let phone = armed(Self.times { $0.sustainedIdleClear = 1 })
        let flood = try floodUnderWay(phone)
        trip(phone, .motion, times: 2)
        var sent: [UUID: Int] = [:]
        phone.engine.cloudCoordinator.factPushedForTesting = { sent[$0.id] = $0.sustainedCount ?? 0 }
        phone.camera.holdStills = true
        phone.engine.noteWrongDisarmPIN()
        wait("the wrong PIN's photo is being taken - a control") { records(phone).contains { $0.wrongPINCount == 1 } }
        wait("the flood is over") { phone.engine.liveFloodAnchorID == nil }
        XCTAssertEqual(sent[flood.id], 3, "its final count is sent")
        XCTAssertEqual(phone.engine.sessionPhase, .responding, "the other is still being answered")
        phone.camera.releaseStills()
        wait("answered - a control") { phone.engine.sessionPhase == .watching }
        XCTAssertEqual(records(phone).first { $0.wrongPINCount == 1 }?.triggeredSensors, [.touch], "nothing of the flood joined it")
        trip(phone, .motion)
        XCTAssertNotEqual(phone.engine.liveFloodAnchorID, flood.id)
        XCTAssertEqual(records(phone).last?.sustainedCount, 1, "a new flood's record")
        XCTAssertEqual(record(flood, in: phone)?.sustainedCount, 3, "the earlier one's stays")
        phone.engine.disarm()
    }

    // MARK: - Row 4: a wrong PIN with no network

    /// A wrong PIN with the network gone has its record, which says so, and one front photo, where clips from the rear camera are chosen. With the switch
    /// on, two seconds after the loss, it also starts the network's alarm, as a trip does; with it off, nothing sounds or shows in Stealth.
    func testAWrongPINWithNoNetwork() throws {
        for alarmOn in [false, true] {
            let phone = armed { $0.jammingResponse = alarmOn; $0.captureMode = .clip3; $0.enabledSensors.insert(.vision); $0.cameraPosition = .rear }
            XCTAssertEqual(phone.engine.effectiveCameraPosition, .rear, "the rear camera, which counts with Vision on alone - a control")
            let before = records(phone).count
            phone.engine.simulateConnectivityForTesting(online: false)
            pump(2.2)
            phone.engine.noteWrongDisarmPIN()
            wait("answered - a control") { phone.engine.sessionPhase == .watching && records(phone).count == before + 1 }
            let wrong = try XCTUnwrap(records(phone).last)
            XCTAssertEqual(wrong.wrongPINCount, 1)
            XCTAssertEqual(wrong.capturedOffline, true, "the switch: \(alarmOn)")
            XCTAssertEqual(phone.camera.stills.count, 1, "one photo, the switch: \(alarmOn)")
            XCTAssertEqual(wrong.primaryCamera, "front", "a front photo, whatever the settings say")
            XCTAssertEqual(phone.camera.clips.count, 0, "and no clip")
            XCTAssertEqual(phone.engine.escalation, alarmOn ? .blackout : nil, "the switch: \(alarmOn)")
            XCTAssertEqual(phone.engine.alertActive, alarmOn, "the switch: \(alarmOn)")
            phone.engine.disarm()
        }
    }

    // MARK: - Row 6: a loss with no alarm

    /// The network is gone past the check's time and no alarm starts: with the switch off, or with a phone that has just moved. A quiet entry then, and
    /// one when it is back (the page's change 6; Item290NetworkEntriesTests). Red: nothing.
    func testALossWithNoAlarmIsTwoQuietEntries() {
        for (alarmOn, moved) in [(false, false), (true, true)] {
            let phone = armed(Self.times { $0.blackoutDebounce = 0.2 }) { $0.jammingResponse = alarmOn; $0.enabledSensors.remove(.camera) }
            if moved { trip(phone, .motion) }
            let log = phone.store.events.count
            phone.engine.simulateConnectivityForTesting(online: false)
            pump(1)
            XCTAssertEqual(phone.store.events.count, log + 1, "gone, the switch: \(alarmOn)")
            XCTAssertFalse(phone.engine.alertActive, "the switch: \(alarmOn)")
            phone.engine.simulateConnectivityForTesting(online: true)
            pump(0.3)
            XCTAssertEqual(phone.store.events.count, log + 2, "back, the switch: \(alarmOn)")
            XCTAssertTrue(phone.store.events.prefix(2).allSatisfy(\.isStateChange), "both quiet")
            phone.engine.disarm()
        }
    }

    // MARK: - Row D: a flood in Siren mode

    /// In Siren mode with the quiet start on, a trip's siren begins quietly; the flood's is loud at once.
    func testAFloodInSirenModeIsLoudAtOnce() throws {
        let phone = armed { $0.responseMode = .siren; $0.sirenRampUp = true; $0.jammingResponse = true; $0.enabledSensors.remove(.camera) }
        let siren = phone.engine.siren
        trip(phone, .motion, times: 10)
        wait("a trip's siren - a control") { siren.isPlaying }
        XCTAssertEqual(siren.startLevelForTesting, SirenPlayer.rampStartVolume, "it begins quietly - a control")
        XCTAssertNil(phone.engine.escalation, "no flood yet - a control")
        trip(phone, .motion)
        XCTAssertEqual(phone.engine.escalation, .flood)
        wait("the siren that plays is loud at once") { siren.fadesForTesting.last == SirenPlayer.Fade(level: 1, seconds: 0) }
        siren.silenceForTesting()   // the suite's siren is mute: started again, it says how loud it is by now
        siren.ensureSounding()
        XCTAssertEqual(siren.startLevelForTesting, 1, "loud")
        phone.engine.disarm()
    }

    /// In a flood, with a wrong PIN's warning up, its siren should sound and doesn't, as after a call: the next trip tries it again at once, and does
    /// not wait for the camera to give the microphone back.
    func testAFloodsTripTriesASilentSirenAtOnce() throws {
        let phone = armed(Self.times { $0.alertDuration = 0.8; $0.sirenMicReleaseWait = 1.5 }) {
            $0.responseMode = .siren; $0.sirenRampUp = false; $0.jammingResponse = true; $0.captureMode = .clip3
        }
        let siren = phone.engine.siren
        _ = try floodUnderWay(phone)
        wait("the flood's warning has faded - a control") { !phone.engine.alertActive }
        phone.engine.noteWrongDisarmPIN()
        wait("the wrong PIN's siren - a control") { phone.engine.alertActive && siren.isPlaying && phone.engine.sessionPhase == .watching }
        XCTAssertNil(phone.engine.escalation, "under the owner's message - a control")
        siren.silenceForTesting()
        phone.camera.holdMicDrop = true
        let requests = siren.soundRequestsForTesting
        phone.engine.handleTrip(.motion)
        XCTAssertEqual(phone.engine.escalation, .flood, "the flood's warning - a control")
        XCTAssertEqual(siren.soundRequestsForTesting, requests + 1, "tried at once")
        XCTAssertTrue(siren.isPlaying, "and it sounds")
        phone.camera.releaseMicDrop()
        phone.engine.disarm()
    }

    // MARK: - Row E: a lost network

    /// The network's alarm outlasts every other warning's time, and ends with the network's return. (Its own two minutes, the page's change 3, are
    /// in Item290AlarmEndTests.)
    func testTheNetworksAlarmOutlastsAWarningsTime() {
        let phone = armed(Self.times { $0.blackoutDebounce = 0.2; $0.alertDuration = 0.3 }) { $0.jammingResponse = true; $0.enabledSensors.remove(.camera) }
        phone.engine.simulateConnectivityForTesting(online: false)
        wait("its alarm - a control") { phone.engine.escalation == .blackout }
        pump(1.5)
        XCTAssertEqual(phone.engine.escalation, .blackout, "five times a warning's length later")
        XCTAssertTrue(phone.engine.alertActive)
        phone.engine.simulateConnectivityForTesting(online: true)
        XCTAssertNil(phone.engine.escalation, "the network is back")
        XCTAssertFalse(phone.engine.alertActive)
        phone.engine.disarm()
    }

    /// The network goes and is back before its alarm: the return ends nothing, neither a trip's warning nor its siren.
    func testAReturnThatFindsNoNetworksAlarmEndsNothing() {
        let phone = armed { $0.responseMode = .siren; $0.sirenRampUp = false; $0.jammingResponse = true; $0.enabledSensors.remove(.camera) }
        trip(phone, .motion)
        wait("the trip's siren - a control") { phone.engine.siren.isPlaying }
        phone.engine.simulateConnectivityForTesting(online: false)
        pump(0.2)
        phone.engine.simulateConnectivityForTesting(online: true)
        XCTAssertTrue(phone.engine.alertActive, "the trip's warning stays")
        XCTAssertTrue(phone.engine.siren.isPlaying, "and its siren")
        phone.engine.disarm()
    }

    /// In a flood whose own warning is up, the network has been gone for more than two seconds: a trip that only joins the flood does not start the
    /// network's alarm. (A phone carried away has that: ruled.)
    func testATripThatJoinsAFloodStartsNoNetworksAlarm() throws {
        let phone = armed { $0.jammingResponse = true; $0.enabledSensors.remove(.camera) }
        let flood = try floodUnderWay(phone)
        XCTAssertEqual(phone.engine.escalation, .flood, "its own warning - a control")
        phone.engine.simulateConnectivityForTesting(online: false)
        pump(2.2)
        trip(phone, .motion)
        XCTAssertEqual(record(flood, in: phone)?.sustainedCount, 2, "the trip is counted in the flood's record")
        pump(0.2)
        XCTAssertEqual(phone.engine.escalation, .flood, "and no other")
        XCTAssertFalse(phone.store.events.contains(where: \.isSignalLoss))
        phone.engine.disarm()
    }

    /// Armed with no network: its absence is no alarm, however long. A network seen after that counts, and losing it is one.
    func testANetworkFirstSeenAfterArmingAndThenLost() {
        let phone = armed(Self.times { $0.blackoutDebounce = 0.2 }, online: false) { $0.jammingResponse = true; $0.enabledSensors.remove(.camera) }
        pump(0.8)
        XCTAssertNil(phone.engine.escalation, "none was seen: nothing is lost")
        phone.engine.simulateConnectivityForTesting(online: true)
        pump(0.1)
        phone.engine.simulateConnectivityForTesting(online: false)
        wait("seen, then lost") { phone.engine.escalation == .blackout }
        phone.engine.disarm()
    }

    // MARK: - Row F: a failed send

    /// What the full sends come to: `fails` says which fail on the network though one shows; the others go through.
    private func sends(_ phone: Item290ArmedPhone, fail fails: @escaping @MainActor (Event) async -> Bool) {
        phone.engine.evidencePushForTesting = { event in
            await fails(event) ? .init(syncState: .localOnly, metaFailureWasInterference: true) : .init(syncState: .synced, metaFailureWasInterference: nil)
        }
    }

    /// A send fails while a later trip's clip records with sound: the alarm starts at once, and the clip goes on for its whole three seconds and is kept.
    /// The clip here is a file of the test's own: whether the sound in it goes on too is a phone check (response-table.md, Appendix F's r16).
    func testAFailedSendsAlarmDuringAClipThatRecordsSound() throws {
        let phone = armed { $0.jammingResponse = true; $0.captureMode = .clip3; $0.clipAudio = true }
        let clipEnds = Item265Gate(), sendEnds = Item265Gate()
        var first: UUID?
        sends(phone) { event in
            guard event.id == first else { return false }
            await sendEnds.wait()
            return true
        }
        phone.engine.handleTrip(.touch)
        wait("the first trip's record - a control") { records(phone).last != nil }
        first = records(phone).last?.id
        Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 8)
        let endedAt = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
        phone.camera.endClipProbeForTesting = {
            endedAt.withLock { $0 = ContinuousClock.now }
            await clipEnds.wait()
        }
        let beforeIt = ContinuousClock.now
        phone.engine.handleTrip(.motion)
        wait("the second trip's clip records - a control") { phone.camera.clips.count == 2 }
        XCTAssertNil(phone.engine.escalation, "no alarm yet - a control")
        sendEnds.open()
        wait("the alarm, during the clip") { phone.engine.escalation == .blackout }
        XCTAssertEqual(phone.engine.sessionPhase, .responding, "the clip still records - a control")
        clipEnds.open()
        Item290ArmedRig.pump(until: { phone.engine.sessionPhase == .watching }, timeout: 8)
        let itsEnd = try XCTUnwrap(endedAt.withLock { $0 }, "the clip was ended - a control")
        XCTAssertGreaterThanOrEqual(itsEnd - beforeIt, .seconds(3), "the alarm's start leaves it its whole length")
        let second = try XCTUnwrap(records(phone).last)
        XCTAssertNotNil(second.mediaFilename, "the clip is kept")
        XCTAssertNil(second.captureFailure)
        XCTAssertEqual(phone.engine.escalation, .blackout, "and the alarm goes on")
        phone.engine.disarm()
    }

    /// A flood's photo that can't be sent though a network shows starts no alarm: only a trip's own record does (the page's change 3). Red: it does.
    func testAFloodsPhotoThatCannotBeSentStartsNoAlarm() throws {
        let phone = armed { $0.jammingResponse = true }
        let flood = try floodUnderWay(phone)
        XCTAssertEqual(phone.engine.escalation, .flood, "the flood's own warning - a control")
        var failed = 0
        sends(phone) {
            guard $0.sustainedCount == 1, $0.id != flood.id else { return false }
            failed += 1
            return true
        }
        pump(0.35)
        phone.engine.handleTrip(.motion)
        wait("its send failed - a control") { failed == 1 }
        pump(0.3)
        XCTAssertNotEqual(phone.engine.escalation, .blackout)
        phone.engine.disarm()
    }

    // MARK: - While the owner types the PIN

    /// A trip's warning waits while somebody types on the pad. A flood's, a lost network's and a failed send's do not.
    func testASuspectedAttackDoesNotWaitForTheTyping() throws {
        for what in ["a trip", "a flood", "a lost network", "a failed send"] {
            let phone = armed(Self.times { $0.blackoutDebounce = 0.2 }) {
                $0.responseMode = .alert
                $0.jammingResponse = what != "a trip"
                $0.enabledSensors.remove(.camera)
            }
            phone.engine.beginDisarmEntry()
            switch what {
            case "a flood":
                trip(phone, .motion, times: 10)
                XCTAssertFalse(phone.engine.alertActive, "ten trips' warnings wait - a control")
                trip(phone, .motion)
            case "a lost network":
                phone.engine.simulateConnectivityForTesting(online: false)
                pump(0.6)
            case "a failed send":
                sends(phone) { _ in true }
                trip(phone, .motion)
                pump(0.3)
            default:
                trip(phone, .motion)
            }
            XCTAssertEqual(phone.engine.alertActive, what != "a trip", what)
            XCTAssertEqual(phone.engine.escalation, ["a flood": .flood, "a lost network": .blackout, "a failed send": .blackout][what], what)
            phone.engine.disarm()
        }
    }

    /// A trip's warning waits for the pad, the network's alarm comes and goes, and the warning still shows once the pad is closed.
    func testAWarningThatWaitsOutlastsTheNetworksAlarm() {
        let phone = armed(Self.times { $0.blackoutDebounce = 0.2; $0.stationaryWindow = 0 }) {
            $0.responseMode = .alert; $0.jammingResponse = true; $0.enabledSensors.remove(.camera)
        }
        phone.engine.beginDisarmEntry()
        trip(phone, .touch)
        XCTAssertFalse(phone.engine.alertActive, "it waits - a control")
        phone.engine.simulateConnectivityForTesting(online: false)
        wait("the network's alarm - a control") { phone.engine.escalation == .blackout }
        phone.engine.simulateConnectivityForTesting(online: true)
        XCTAssertFalse(phone.engine.alertActive, "over with the network's return")
        phone.engine.endDisarmEntry()
        XCTAssertTrue(phone.engine.alertActive, "and the trip's warning comes")
        XCTAssertNil(phone.engine.escalation, "as the owner's message")
        phone.engine.disarm()
    }

    // MARK: - "You (disarm)"

    /// Somebody types two wrong PINs, the owner takes the phone and types the right one on the same pad: neither record is marked the owner's, nor its
    /// photo. Since the page's change 9; before, both were. Red: marked.
    func testTwoPeopleOnOnePadAreNotOneOwner() {
        let phone = armed()
        phone.engine.beginDisarmEntry()
        for _ in 0..<2 {
            let count = records(phone).count
            phone.engine.noteWrongDisarmPIN()
            wait("its record and photo - a control") { records(phone).count == count + 1 && phone.engine.sessionPhase == .watching }
        }
        phone.engine.disarm()
        XCTAssertEqual(records(phone).map(\.ownerAttributed), [nil, nil])
        XCTAssertEqual(records(phone).compactMap(\.mediaFilename).count, 2, "with their photos")
    }

    /// A wrong PIN in the same moment as a trip, before the trip's photo is asked for: it has a record of its own, and is lost nowhere. The right PIN on
    /// that pad marks neither (the page's change 9). Red: marked.
    func testAWrongPINInTheMomentOfATripHasItsOwnRecord() {
        let phone = armed()
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)
        XCTAssertEqual(records(phone).map(\.wrongPINCount), [nil], "the trip's record alone - a control")
        phone.engine.noteWrongDisarmPIN()
        XCTAssertEqual(records(phone).map(\.wrongPINCount), [nil, 1], "at once")
        wait("answered - a control") { phone.engine.sessionPhase == .watching }
        XCTAssertEqual(records(phone).map(\.triggeredSensors), [[.motion, .touch], [.touch]], "the trip and the typing")
        phone.engine.disarm()
        XCTAssertEqual(records(phone).map(\.ownerAttributed), [nil, nil])
    }

    /// The right PIN marks what came after the last wrong one, and nothing before it: a trip on the open pad, a wrong PIN, and a trip after it. Red: all
    /// three.
    func testOnlyWhatFollowsTheLastWrongPINIsMarked() {
        let phone = armed()
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)
        wait("a trip - a control") { records(phone).count == 1 && phone.engine.sessionPhase == .watching }
        phone.engine.noteWrongDisarmPIN()
        wait("a wrong PIN - a control") { records(phone).count == 2 && phone.engine.sessionPhase == .watching }
        phone.engine.handleTrip(.power)
        wait("a trip after it - a control") { records(phone).count == 3 && phone.engine.sessionPhase == .watching }
        phone.engine.disarm()
        XCTAssertEqual(records(phone).first { $0.triggeredSensors == [.motion] }?.ownerAttributed, nil, "before it")
        XCTAssertEqual(records(phone).first { $0.wrongPINCount == 1 }?.ownerAttributed, nil, "the wrong PIN")
        XCTAssertEqual(records(phone).first { $0.triggeredSensors == [.power] }?.ownerAttributed, true, "after it")
    }

    /// A wrong PIN during a trip's photo takes the mark from that trip's record for good: a trip that joins it later does not give it back. Red: marked.
    func testARecordFromBeforeAWrongPINStaysUnmarked() {
        let phone = armed()
        phone.camera.holdStills = true
        phone.engine.beginDisarmEntry()
        phone.engine.handleTrip(.motion)
        wait("its photo is being taken - a control") { phone.camera.stills.count == 1 }
        phone.engine.noteWrongDisarmPIN()
        phone.engine.handleTrip(.power)
        phone.camera.releaseStills()
        wait("answered - a control") { phone.engine.sessionPhase == .watching && records(phone).count == 2 }
        XCTAssertEqual(records(phone).last?.wrongPINCount, 1, "a control")
        XCTAssertEqual(records(phone).first?.triggeredSensors.contains(.power), true, "a control")
        phone.engine.disarm()
        XCTAssertEqual(records(phone).map(\.ownerAttributed), [nil, nil])
    }

    /// A wrong PIN, Cancel, the screen pressed again and the right PIN: nothing from before the second press is marked, and the press is. A guard.
    func testACancelledPadLeavesItsRecordsUnmarked() {
        let phone = armed()
        phone.engine.noteDisarmCandidate()
        phone.engine.beginDisarmEntry()
        phone.engine.noteWrongDisarmPIN()
        wait("its record - a control") { records(phone).count == 1 && phone.engine.sessionPhase == .watching }
        phone.engine.endDisarmEntry()
        phone.engine.noteDisarmCandidate()
        phone.engine.handleTrip(.touch)
        wait("the press's - a control") { records(phone).count == 2 && phone.engine.sessionPhase == .watching }
        phone.engine.beginDisarmEntry()
        phone.engine.disarm()
        XCTAssertEqual(records(phone).first { $0.wrongPINCount == 1 }?.ownerAttributed, nil)
        XCTAssertEqual(records(phone).first { $0.wrongPINCount == nil }?.ownerAttributed, true, "the press")
    }
}
