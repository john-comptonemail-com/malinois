//
//  Item265HomeListTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 4, parts 2 and 7 (docs/design/icloud-devices.md; ADR 0113): every interruption record ends a
//  device's row on the other devices' Home until its next arm, "resumed" lists nothing, an end at its arm's own time
//  ends it, and Home lists at most ten devices, those armed most recently; the event store spares only their arms.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265HomeListTests: XCTestCase {
    private static let elsewhere = "Kitchen iPhone"
    private static let reader = "Reader iPad"
    private let readerID = UUID()

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisHomeList")
    }

    override func tearDown() {
        DeviceIdentity.overrideForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// `event` as another device reads it after a pull: through the upload's builder (a status entry's record, or the
    /// meta record an interruption or evidence goes up as, its JSON made by the sending device) and the pull's decoder,
    /// sent by `name` with the identifier `id`.
    private static func readElsewhere(_ event: Event, name: String = elsewhere, id: UUID?) throws -> Event {
        if let kind = event.stateChange {
            return try XCTUnwrap(CloudExfiltrator.stateEvent(from: CloudExfiltrator.makeStateRecord(
                event, kind: kind, deviceName: name, deviceID: id)))
        }
        let before = DeviceIdentity.overrideForTesting
        DeviceIdentity.overrideForTesting = id ?? UUID()   // never the real Keychain's
        defer { DeviceIdentity.overrideForTesting = before }
        let record = CloudExfiltrator.makeMetaRecord(event, deviceName: name, thumbnailURL: nil)
        if id == nil { try dropIdentifier(from: record) }   // an earlier version's JSON, which has none
        return try XCTUnwrap(CloudExfiltrator.event(from: record))
    }

    /// Takes the identifier out of a meta record's JSON, as a record from before 1.15 has none (gpt6.2-astra-14).
    private static func dropIdentifier(from record: CKRecord) throws {
        let json = try XCTUnwrap(record.encryptedValues["metadataJSON"] as? String)
        var payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        payload["deviceID"] = nil
        let data = try JSONSerialization.data(withJSONObject: payload)
        record.encryptedValues["metadataJSON"] = try XCTUnwrap(String(data: data, encoding: .utf8)) as CKRecordValue
    }

    private func listed(_ records: [Event]) -> [Heartbeat.ArmedDevice] {
        Heartbeat.armedOtherDevices(records, thisDevice: Self.reader, thisDeviceID: readerID)
    }

    private func newest(_ phone: Item265Phone, _ match: (Event) -> Bool) throws -> Event {
        try XCTUnwrap(phone.store.events.filter(match).max { $0.startDate < $1.startDate })
    }

    // MARK: - An interruption ends the row (part 2)

    /// A real engine armed, then sent to the background: right after the interruption is merged, another device's Home
    /// leaves it out; its "resumed" lists nothing; its next arm lists it again under the new armed session; a disarm
    /// ends that. Red: listed after the interruption, which 1.14 does not read (-60).
    func testABackgroundLapseEndsTheRowUntilTheNextArm() async throws {
        let phone = try await Item265Rig.phone { $0.gracePeriodSeconds = 0 }
        let id = UUID()
        let armedOK = await Item265Rig.arm(phone)
        XCTAssertTrue(armedOK)
        let arm = try Self.readElsewhere(newest(phone) { $0.stateChange == "armed" }, id: id)
        XCTAssertEqual(listed([arm]).map(\.session), [arm.id], "listed once the arm is merged")
        phone.engine.handleEnteredBackground()
        let lapse = try Self.readElsewhere(newest(phone) { $0.interrupted == true }, id: id)
        XCTAssertEqual(lapse.interruptionCause, InterruptionCause.backgrounded.rawValue)
        XCTAssertEqual(listed([arm, lapse]), [], "the interruption ends the row")
        phone.engine.handleScenePhase(true)
        let resumed = try Self.readElsewhere(newest(phone) { $0.stateChange.flatMap(Event.resumedSeconds(kind:)) != nil },
                                             id: id)
        XCTAssertEqual(listed([arm, lapse, resumed]), [], "\"resumed\" lists nothing")
        phone.engine.disarm()
        let disarm = try Self.readElsewhere(newest(phone) { $0.stateChange == "disarmed" }, id: id)
        let armedAgain = await Item265Rig.arm(phone)
        XCTAssertTrue(armedAgain)
        let again = try Self.readElsewhere(newest(phone) { $0.stateChange == "armed" }, id: id)
        XCTAssertNotEqual(again.id, arm.id)
        XCTAssertEqual(listed([arm, lapse, resumed, disarm, again]).map(\.session), [again.id],
                       "listed again under the new armed session")
        phone.engine.disarm()
        let ended = try Self.readElsewhere(newest(phone) { $0.stateChange == "disarmed" }, id: id)
        XCTAssertEqual(listed([arm, lapse, resumed, disarm, again, ended]), [], "a disarm ends it")
    }

    /// The next launch's record of a restart or a forced quit, as the engine writes it at the relaunch, ends the row too,
    /// with or without an identifier. Red: listed. A phone restarted or closed before its first five-minute check has its stop dated at the
    /// arm's own time, and ends its row too: listed as armed, nothing would be watching it (BACKLOG 290, the audit's 68). The arm is in the
    /// past: a date in the future is moved as it is read, the arm's and the stop's each on its own.
    func testANextLaunchsInterruptionRecordEndsTheRow() throws {
        let armedAt = Date(timeIntervalSince1970: 1_790_000_000)
        let checks: [(what: String, lastRan: Date?)] = [("a check ten minutes later", armedAt.addingTimeInterval(600)), ("no check yet", nil)]
        for cause in [InterruptionCause.rebooted, .terminated] {
            for id in [UUID(), nil] as [UUID?] {
                for check in checks {
                    let armRow = Event(startDate: armedAt, endDate: armedAt, triggeredSensors: [], cloudSyncState: .pending,
                                       stateChange: "armed")
                    let times = MonitoringEngine.stopRecordTimes(cause: cause, lastRan: check.lastRan, sessionsNewest: armedAt,
                                                                 startedUp: nil, now: armedAt.addingTimeInterval(3_600))
                    var stop = Event(startDate: times.start, endDate: times.end, triggeredSensors: [],
                                     cloudSyncState: .pending, interrupted: true, interruptionCause: cause.rawValue)
                    stop.armedSession = armRow.id.uuidString
                    let arm = try Self.readElsewhere(armRow, id: id)
                    let lapse = try Self.readElsewhere(stop, id: id)
                    let which = "\(cause), identifier \(id == nil ? "none" : "carried"), \(check.what)"
                    XCTAssertEqual(lapse.startDate == arm.startDate, check.lastRan == nil, "a control: the stop's own time: \(which)")
                    XCTAssertEqual(listed([arm, lapse]), [], which)
                }
            }
        }
    }

    /// An end at its arm's own time ends it, whichever order the log holds them in ("at or after", -33). Red: by the
    /// order read, the arm first. With the device's identifier on both, as every record since 1.15 has it, and with none (BACKLOG 290, the
    /// audit's 68).
    func testAnEndAtItsArmsOwnTimeEndsIt() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        for id in [nil, UUID()] {
            func made(_ kind: String?, interruption: InterruptionCause? = nil) -> Event {
                var event = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .synced,
                                  interrupted: interruption == nil ? nil : true, interruptionCause: interruption?.rawValue,
                                  stateChange: kind, sourceDevice: Self.elsewhere)
                event.sourceDeviceID = id
                return event
            }
            let arm = made("armed"), carried = id == nil ? "no identifier" : "an identifier"
            for kind in ["disarmed", "armingCancelled", "reArmSkipped"] {
                let end = made(kind)
                XCTAssertEqual(listed([arm, end]), [], "\(kind) after the arm in the log, \(carried)")
                XCTAssertEqual(listed([end, arm]), [], "\(kind) before the arm in the log, \(carried)")
            }
            XCTAssertEqual(listed([arm, made(nil, interruption: .locked)]), [], "an interruption at the arm's own time, \(carried)")
        }
    }

    /// The limit, pinned (-10): an interruption dated before its arm, by a clock set back between the two, leaves the arm
    /// the newest record, and the device listed.
    func testAnInterruptionDatedBeforeItsArmLeavesTheArmListed() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let arm = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .synced, stateChange: "armed",
                        sourceDevice: Self.elsewhere)
        let lapse = Event(startDate: at.addingTimeInterval(-60), endDate: at.addingTimeInterval(-60), triggeredSensors: [],
                          cloudSyncState: .synced, interrupted: true,
                          interruptionCause: InterruptionCause.terminated.rawValue, sourceDevice: Self.elsewhere)
        XCTAssertEqual(listed([arm, lapse]).map(\.session), [arm.id])
    }

    // MARK: - The budget (parts 2 and 7)

    private func mirrored(_ kind: String?, from device: String, at seconds: TimeInterval, id: UUID? = nil,
                          interrupted: Bool = false) -> Event {
        let date = Date(timeIntervalSince1970: 1_790_000_000 + seconds)
        var event = Event(startDate: date, endDate: date, triggeredSensors: [], cloudSyncState: .synced,
                          interrupted: interrupted ? true : nil,
                          interruptionCause: interrupted ? InterruptionCause.backgrounded.rawValue : nil,
                          stateChange: kind, sourceDevice: device)
        event.sourceDeviceID = id
        return event
    }

    /// Control (-32): an arm and its interruption, then enough other devices' entries to turn the pool over, with no
    /// resume: the device is not listed at any point, and the arm, older than its interruption, goes first.
    func testAPausedDeviceIsNotListedWhenThePoolTurnsOver() {
        let store = EventStore()
        let arm = mirrored("armed", from: "Hall iPhone", at: 0)
        let lapse = mirrored(nil, from: "Hall iPhone", at: 1, interrupted: true)
        store.merge([arm, lapse])
        XCTAssertEqual(Heartbeat.armedOtherDevices(store.events), [])
        for start in stride(from: 2, to: 2 + EventStore.maxMirroredAuditEvents, by: 10) {
            store.merge((0..<10).map { mirrored("pinChanged", from: "Office iPad", at: TimeInterval(start + $0)) })
            XCTAssertEqual(Heartbeat.armedOtherDevices(store.events), [], "never listed as the pool turns over")
        }
        XCTAssertFalse(store.events.contains { $0.id == arm.id }, "the arm went before its interruption")
    }

    /// Control (-38): one armed device and ten paused ones: the armed one is listed, the paused ones take no place.
    func testOneActiveDeviceBesideTenPausedOnesIsListed() {
        var records: [Event] = []
        for n in 0..<10 {
            records.append(mirrored("armed", from: "Paused \(n)", at: TimeInterval(100 + n)))
            records.append(mirrored(nil, from: "Paused \(n)", at: TimeInterval(200 + n), interrupted: true))
        }
        let active = mirrored("armed", from: "Active iPhone", at: 50)
        XCTAssertEqual(Heartbeat.armedOtherDevices(records + [active]).map(\.session), [active.id])
    }

    /// Home lists at most ten devices, the ten armed most recently, in order of name. Red: all eleven.
    func testHomeListsTheTenArmedMostRecently() {
        let arms = (0..<11).map { mirrored("armed", from: "Device \(String(format: "%02d", $0))", at: TimeInterval($0),
                                           id: UUID()) }
        let rows = Heartbeat.armedOtherDevices(arms)
        XCTAssertEqual(rows.map(\.session), arms.dropFirst().map(\.id), "the ten newest, by name")
    }

    /// The limit, pinned: ten made-up arms newer than a real device's push its row off the list.
    func testTenNewerMadeUpArmsPushARealDeviceOff() {
        let real = mirrored("armed", from: "Owner's iPad", at: 0, id: UUID())
        let madeUp = (1...10).map { mirrored("armed", from: "Made-up \($0)", at: TimeInterval($0), id: UUID()) }
        XCTAssertFalse(Heartbeat.armedOtherDevices([real] + madeUp).contains { $0.session == real.id })
    }
}
