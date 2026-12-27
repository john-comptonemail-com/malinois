//
//  Item265DeviceIdentifierTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 4, part 3 (docs/design/icloud-devices.md; ADR 0113): each device makes an identifier for itself,
//  kept in its own Keychain, and its records carry it (a status entry in an encrypted field, an evidence or interruption
//  record in its JSON), so Home tells apart two devices with one name. A status entry iCloud refuses with the field is
//  sent again without it; the merge learns an identifier one way; the log reads a bad value as none.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item265DeviceIdentifierTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisDeviceIdentifier")
    }

    override func tearDown() {
        DeviceIdentity.overrideForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    private let base = Date(timeIntervalSince1970: 1_790_000_000)

    private func mirrored(_ kind: String?, from device: String, at seconds: TimeInterval, id: UUID? = nil,
                          interrupted: Bool = false) -> Event {
        let date = base.addingTimeInterval(seconds)
        var event = Event(startDate: date, endDate: date, triggeredSensors: kind == nil && !interrupted ? [.motion] : [],
                          cloudSyncState: .synced, interrupted: interrupted ? true : nil,
                          interruptionCause: interrupted ? InterruptionCause.backgrounded.rawValue : nil,
                          stateChange: kind, sourceDevice: device)
        event.sourceDeviceID = id
        return event
    }

    private func rows(_ events: [Event], thisDevice: String = "Reader iPad", thisDeviceID: UUID? = UUID())
        -> [Heartbeat.ArmedDevice] {
        Heartbeat.armedOtherDevices(events, thisDevice: thisDevice, thisDeviceID: thisDeviceID)
    }

    // MARK: - The identifier

    /// The identifier is made once, kept for this device only and readable after the first unlock, never synced, and
    /// read the same each time. Red: none made. A record's own question makes it: with none made, a new iPhone's clean-up
    /// deletes photos from iCloud with no entry in the Event Log (BACKLOG 290, the audit's 342).
    func testTheIdentifierIsMadeOnceAndKeptForThisDeviceOnly() throws {
        KeychainService.deleteDeviceIdentifierForTesting()
        defer { KeychainService.deleteDeviceIdentifierForTesting() }
        XCTAssertNil(KeychainService.deviceIdentifier(create: false), "none until asked for")
        try KeychainTestEntitlement.require()
        let made = try XCTUnwrap(DeviceIdentity.current(), "made the first time a record asks for it")
        XCTAssertEqual(KeychainService.deviceIdentifier(create: true), made, "an add only: the same one again")
        XCTAssertEqual(DeviceIdentity.current(), made, "what a record sends")
        let kept = try XCTUnwrap(KeychainService.deviceIdentifierKeptForTesting())
        XCTAssertEqual(kept.accessible, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertFalse(kept.synchronizable)
    }

    /// A status entry carries the identifier in an encrypted field, and the pull's decoder reads it back. Red: not
    /// carried.
    func testAStatusEntryCarriesTheIdentifierEncrypted() throws {
        let id = UUID()
        let event = Event(startDate: base, endDate: base, triggeredSensors: [], stateChange: "armed")
        let record = CloudExfiltrator.makeStateRecord(event, kind: "armed", deviceName: "Hall iPhone", deviceID: id)
        XCTAssertNil(record["deviceID"], "never in the clear")
        XCTAssertEqual(record.encryptedValues["deviceID"] as? String, id.uuidString)
        XCTAssertEqual(CloudExfiltrator.stateEvent(from: record)?.sourceDeviceID, id)
        let without = CloudExfiltrator.makeStateRecord(event, kind: "armed", deviceName: "Hall iPhone")
        XCTAssertNil(without.encryptedValues["deviceID"], "none when none is given")
    }

    /// An evidence or interruption record carries it in its JSON, and the decoder reads it back. Red: not carried.
    func testAnEvidenceRecordCarriesTheIdentifierInItsJSON() throws {
        let id = UUID()
        DeviceIdentity.overrideForTesting = id
        for interrupted in [false, true] {
            let event = Event(startDate: base, endDate: base, triggeredSensors: interrupted ? [] : [.motion],
                              interrupted: interrupted ? true : nil)
            let json = try XCTUnwrap(event.metadataJSON)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
            XCTAssertEqual(object["deviceID"] as? String, id.uuidString)
            let record = CloudExfiltrator.makeMetaRecord(event, deviceName: "Hall iPhone", thumbnailURL: nil)
            XCTAssertEqual(CloudExfiltrator.event(from: record)?.sourceDeviceID, id)
        }
    }

    /// A value that is not a UUID is dropped and the record still read, by each decoder and by the bound a mirror loaded
    /// from the log is held to. Red: the bound left it.
    func testAValueThatIsNotAUUIDIsDroppedAndTheRecordStillRead() throws {
        let event = Event(startDate: base, endDate: base, triggeredSensors: [], stateChange: "armed")
        let record = CloudExfiltrator.makeStateRecord(event, kind: "armed", deviceName: "Hall iPhone")
        record.encryptedValues["deviceID"] = "not-a-uuid" as CKRecordValue
        let read = try XCTUnwrap(CloudExfiltrator.stateEvent(from: record), "the record still read")
        XCTAssertNil(read.sourceDeviceID)
        let meta = CloudExfiltrator.makeMetaRecord(Event(startDate: base, endDate: base, triggeredSensors: [.motion]),
                                                   deviceName: "Hall iPhone", thumbnailURL: nil)
        meta.encryptedValues["metadataJSON"] = #"{"v":2,"interrupted":false,"deviceID":42}"# as CKRecordValue
        let evidence = try XCTUnwrap(CloudExfiltrator.event(from: meta), "the record still read")
        XCTAssertNil(evidence.sourceDeviceID)
        var loaded = mirrored("armed", from: "Hall iPhone", at: 0)
        loaded.sourceDeviceIdentifier = StoredDeviceIdentifier(uuid: nil)
        XCTAssertNil(CloudExfiltrator.boundedCopy(loaded).sourceDeviceIdentifier, "the bound drops it too")
    }

    // MARK: - Home's rule

    /// Two devices with one name and two identifiers are two rows; when the newer disarms, the other stays. Red: one row,
    /// then none.
    func testTwoDevicesWithOneNameAreTwoRows() {
        let a = UUID(), b = UUID()
        let armA = mirrored("armed", from: "iPhone", at: 0, id: a)
        let armB = mirrored("armed", from: "iPhone", at: 10, id: b)
        XCTAssertEqual(rows([armA, armB]).map(\.session), [armA.id, armB.id], "two rows, in order of their arms")
        let disarmB = mirrored("disarmed", from: "iPhone", at: 20, id: b)
        XCTAssertEqual(rows([armA, armB, disarmB]).map(\.session), [armA.id], "the other stays")
    }

    /// A device with this device's name and another identifier is listed. Red: hidden, as this device's own.
    func testADeviceWithThisDevicesNameAndAnotherIdentifierIsListed() {
        let arm = mirrored("armed", from: "iPhone", at: 0, id: UUID())
        XCTAssertEqual(rows([arm], thisDevice: "iPhone").map(\.session), [arm.id])
    }

    /// A record with this device's own identifier is this device's, come back after a reinstall, whatever its name.
    /// Red: listed under its old name.
    func testARecordWithThisDevicesIdentifierIsNotListed() {
        let mine = UUID()
        XCTAssertEqual(rows([mirrored("armed", from: "Before the rename", at: 0, id: mine)], thisDeviceID: mine), [])
    }

    /// Control (gpt6.2-astra's M1, Gemini 4 Neon's mutation 3): while this device's identifier cannot be read, before
    /// the first unlock, a record with an identifier and this device's name is this device's own and not listed.
    func testWhileItsIdentifierCannotBeReadThisDevicesNameIsLeftOut() {
        XCTAssertEqual(rows([mirrored("armed", from: "Reader iPad", at: 0, id: UUID())], thisDeviceID: nil), [])
    }

    /// Control: records with no identifier go by name, as before.
    func testRecordsWithNoIdentifierGoByNameAsBefore() {
        let arm = mirrored("armed", from: "Hall iPhone", at: 0)
        XCTAssertEqual(rows([arm]).map(\.session), [arm.id])
        XCTAssertEqual(rows([arm, mirrored("disarmed", from: "Hall iPhone", at: 10)]), [])
        XCTAssertEqual(rows([arm], thisDevice: "Hall iPhone"), [], "this device's name")
    }

    /// A device updated to 1.15 ends its old row with its first start or end record under the identifier.
    func testANameOnlyArmEndsAtTheDevicesFirstIdentifiedStartOrEnd() {
        let id = UUID()
        let old = mirrored("armed", from: "Hall iPhone", at: 0)
        XCTAssertEqual(rows([old, mirrored("disarmed", from: "Hall iPhone", at: 10, id: id)]), [])
        let new = mirrored("armed", from: "Hall iPhone", at: 10, id: id)
        XCTAssertEqual(rows([old, new]).map(\.session), [new.id])
    }

    /// Control (Gemini 4 Neon's mutation 4): an identified start or end at the same time as a name-only arm ends that row,
    /// "at or after" it (-33).
    func testAnIdentifiedMarkAtTheSameTimeAsANameOnlyArmEndsItsRow() {
        let old = mirrored("armed", from: "Hall iPhone", at: 0)
        XCTAssertEqual(rows([old, mirrored("disarmed", from: "Hall iPhone", at: 0, id: UUID())]), [])
    }

    /// Control (-5, -60): an evidence record, neither a start nor an end, ends nothing.
    func testAnIdentifiedEvidenceRecordEndsNoNameOnlyArm() {
        let old = mirrored("armed", from: "Hall iPhone", at: 0)
        XCTAssertEqual(rows([old, mirrored(nil, from: "Hall iPhone", at: 10, id: UUID())]).map(\.session), [old.id])
    }

    /// A "reinstalled" record with an identifier ends its row; one without ends nothing. Red: the first still listed.
    func testAReinstalledRecordWithAnIdentifierEndsItsRow() {
        let id = UUID()
        XCTAssertEqual(rows([mirrored("armed", from: "Hall iPhone", at: 0, id: id),
                             mirrored("reinstalled", from: "Hall iPhone", at: 10, id: id)]), [])
        let arm = mirrored("armed", from: "Hall iPhone", at: 0)
        XCTAssertEqual(rows([arm, mirrored("reinstalled", from: "Hall iPhone", at: 10)]).map(\.session), [arm.id],
                       "without an identifier it could be another phone's")
    }

    /// A label changed while armed: one row, with the name on that device's newest record. Red: the old name.
    func testALabelChangedWhileArmedIsOneRowWithTheNewestName() {
        let id = UUID()
        let arm = mirrored("armed", from: "Old label", at: 0, id: id)
        let later = mirrored(nil, from: "New label", at: 10, id: id)
        XCTAssertEqual(rows([arm, later]).map(\.name), ["New label"])
    }

    /// The transitions, each pinned as a limit (-40): a 1.14 arm under one label and the same phone's first 1.15 stop
    /// under another leave the old label's row; an identified arm, then a disarm and an arm without the identifier, list
    /// the phone twice; an end without the identifier never closes a row that has one.
    func testTheIdentityTransitionsArePinned() {
        let id = UUID()
        let oldArm = mirrored("armed", from: "Old label", at: 0)
        XCTAssertEqual(rows([oldArm, mirrored("disarmed", from: "New label", at: 10, id: id)]).map(\.session), [oldArm.id])
        let identified = mirrored("armed", from: "Hall iPhone", at: 0, id: id)
        let bareDisarm = mirrored("disarmed", from: "Hall iPhone", at: 10)
        let bareArm = mirrored("armed", from: "Hall iPhone", at: 20)
        XCTAssertEqual(rows([identified, bareDisarm]).map(\.session), [identified.id], "a bare end closes no identified row")
        XCTAssertEqual(rows([identified, bareDisarm, bareArm]).map(\.session), [identified.id, bareArm.id], "listed twice")
    }

    /// Home's offer to allow notifications counts a record with another identifier, even under this device's name. Red:
    /// not seen.
    func testAnotherIdentifierUnderThisDevicesNameCountsAsAnotherDevice() {
        let record = mirrored("armed", from: "iPhone", at: 0, id: UUID())
        XCTAssertTrue(MonitoringEngine.otherDeviceSeen(events: [record], thisDevice: "iPhone", thisDeviceID: UUID()))
        XCTAssertFalse(MonitoringEngine.otherDeviceSeen(events: [mirrored("armed", from: "iPhone", at: 0)],
                                                        thisDevice: "iPhone", thisDeviceID: UUID()), "a name alone")
    }

    // MARK: - The fallback for a missed schema step (-13)

    /// The status entries a phone's saves sent, each with whether it carried the identifier, answered by `answer`
    /// (given the operation and how many status entries were sent before it) through the real save's reading.
    private final class Sends {
        var statusEntries: [(name: String, withID: Bool)] = []
        /// What each says, as another device reads it.
        var kinds: [String?] = []
        var answer: (CKModifyRecordsOperation, Int) -> Void = { _, _ in }
    }

    private func sendingPhone(_ sends: Sends) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone()
        DeviceIdentity.overrideForTesting = UUID()
        phone.cloud.saveAttemptForTesting = nil
        phone.cloud.submitForTesting = { operation in
            let sentBefore = sends.statusEntries.count
            for record in operation.recordsToSave ?? [] where record.recordType == CloudExfiltrator.stateRecordTypeV2 {
                sends.statusEntries.append((record.recordID.recordName, record.encryptedValues["deviceID"] != nil))
                sends.kinds.append(CloudExfiltrator.stateEvent(from: record)?.stateChange)
            }
            sends.answer(operation, sentBefore)
        }
        return phone
    }

    private static func land(_ operation: CKModifyRecordsOperation) {
        for record in operation.recordsToSave ?? [] { operation.perRecordSaveBlock?(record.recordID, .success(record)) }
        operation.modifyRecordsResultBlock?(.success(()))
    }

    /// The record's own refusal with `code`, then the operation's success, as CloudKit's Swift layer delivers them (it
    /// turns an operation-level partial failure into success).
    private static func refuse(_ operation: CKModifyRecordsOperation, _ code: CKError.Code) {
        for record in operation.recordsToSave ?? [] { operation.perRecordSaveBlock?(record.recordID, .failure(CKError(code))) }
        operation.modifyRecordsResultBlock?(.success(()))
    }

    private func entry(_ phone: Item265Phone, _ kind: String = "pinChanged") -> Event {
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .pending, stateChange: kind)
        phone.enrollment.registerLocalEvent(event)
        return event
    }

    /// A status entry refused with the field, as `.invalidArguments` or `.serverRejectedRequest` for its own record ID, is
    /// sent again without it, under the same record name, and lands; the next status entry goes without it. Red: the
    /// entry failed.
    func testAStatusEntryRefusedWithTheFieldIsSentAgainWithoutIt() async throws {
        for code in [CKError.Code.invalidArguments, .serverRejectedRequest] {
            let sends = Sends()
            sends.answer = { operation, before in
                let carried = operation.recordsToSave?.first?.encryptedValues["deviceID"] != nil
                if before == 0 && carried { Self.refuse(operation, code) } else { Self.land(operation) }
            }
            let phone = try await sendingPhone(sends)
            let first = entry(phone)
            let pushed = await phone.cloud.pushStateChangeReportingAlert(first)
            XCTAssertTrue(pushed.landed, "\(code): sent again and landed")
            XCTAssertEqual(sends.statusEntries.map(\.name), [CloudExfiltrator.cloudRecordName(for: first),
                                                             CloudExfiltrator.cloudRecordName(for: first)], "the same record")
            XCTAssertEqual(sends.statusEntries.map(\.withID), [true, false])
            XCTAssertEqual(sends.kinds, ["pinChanged", "pinChanged"], "each says what the entry says (BACKLOG 290, the audit's 17)")
            let next = await phone.cloud.pushStateChangeReportingAlert(entry(phone))
            XCTAssertTrue(next.landed)
            XCTAssertEqual(sends.statusEntries.last?.withID, false, "\(code): the next goes without it")
        }
    }

    /// Control: a refusal of another kind is not sent again.
    func testOtherRefusalsAreNotSentAgain() async throws {
        let sends = Sends()
        sends.answer = { operation, before in
            if before == 0 { Self.refuse(operation, .permissionFailure) } else { Self.land(operation) }
        }
        let phone = try await sendingPhone(sends)
        let refused = await phone.cloud.pushStateChangeReportingAlert(entry(phone))
        XCTAssertFalse(refused.landed)
        XCTAssertEqual(sends.statusEntries.count, 1, "not sent again")
    }

    /// The fallback's rule for a failure (-13): the two codes, alone or as the record's own entry in a partial failure;
    /// another code, or another record's entry, is no refusal of this record's field. Red: never.
    func testTheRefusalsThatAMissingFieldCanCause() {
        let own = CKRecord.ID(recordName: "state-v2-" + UUID().uuidString)
        let other = CKRecord.ID(recordName: "state-v2-" + UUID().uuidString)
        func partial(_ id: CKRecord.ID, _ code: CKError.Code) -> CKError {
            CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [id: CKError(code)]])
        }
        XCTAssertTrue(CloudExfiltrator.refusesAField(CKError(.invalidArguments), recordID: own))
        XCTAssertTrue(CloudExfiltrator.refusesAField(CKError(.serverRejectedRequest), recordID: own))
        XCTAssertTrue(CloudExfiltrator.refusesAField(partial(own, .invalidArguments), recordID: own))
        XCTAssertFalse(CloudExfiltrator.refusesAField(partial(other, .invalidArguments), recordID: own), "another record's")
        XCTAssertFalse(CloudExfiltrator.refusesAField(CKError(.permissionFailure), recordID: own))
        XCTAssertFalse(CloudExfiltrator.refusesAField(partial(own, .quotaExceeded), recordID: own))
    }

    /// The resend stays inside the entry's gates: no resend once the account changed, nor for an ordinary entry once
    /// backup is off; the backup-off entry itself, refused with the field while backup is off, is sent again and lands
    /// (-39).
    func testTheResendStaysInsideTheEntrysGates() async throws {
        let lapsed = Sends()
        lapsed.answer = { operation, before in
            if before == 0 {
                NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
                Self.refuse(operation, .invalidArguments)
            } else { Self.land(operation) }
        }
        let first = try await sendingPhone(lapsed)
        _ = await first.cloud.pushStateChangeReportingAlert(entry(first))
        XCTAssertEqual(lapsed.statusEntries.count, 1, "no resend under a lapsed lease")

        let off = Sends()
        let second = try await sendingPhone(off)
        off.answer = { operation, before in
            if before == 0 {
                second.settings.cloudBackup = false
                Self.refuse(operation, .invalidArguments)
            } else { Self.land(operation) }
        }
        _ = await second.cloud.pushStateChangeReportingAlert(entry(second))
        XCTAssertEqual(off.statusEntries.count, 1, "no resend for an ordinary entry with backup off")

        let offEntry = Sends()
        offEntry.answer = { operation, before in
            let carried = operation.recordsToSave?.first?.encryptedValues["deviceID"] != nil
            if before == 0 && carried { Self.refuse(operation, .invalidArguments) } else { Self.land(operation) }
        }
        let third = try await sendingPhone(offEntry)
        let backupOff = entry(third, Event.backupOffKind)   // recorded before uploads stop, as the switch's off does
        third.settings.cloudBackup = false
        let pushed = await third.cloud.pushStateChangeReportingAlert(backupOff)
        XCTAssertTrue(pushed.landed, "the backup-off entry is sent again and lands")
        XCTAssertEqual(offEntry.statusEntries.map(\.withID), [true, false])
    }

    /// A resend that fails too is classified as any refusal is (a full iCloud noted) and leaves the identifier on, and a
    /// fresh launch after an omission sends the field again.
    func testAFailedResendLeavesTheIdentifierOnAndALaunchSendsItAgain() async throws {
        let sends = Sends()
        sends.answer = { operation, before in
            if before == 0 { Self.refuse(operation, .invalidArguments) }
            else if before == 1 { Self.refuse(operation, .quotaExceeded) }
            else { Self.land(operation) }
        }
        let phone = try await sendingPhone(sends)
        let failed = await phone.cloud.pushStateChangeReportingAlert(entry(phone))
        XCTAssertFalse(failed.landed)
        XCTAssertEqual(failed.recordFailure?.quota, true, "the resend's full iCloud, as any refusal's")
        XCTAssertEqual(sends.statusEntries.map(\.withID), [true, false])
        _ = await phone.cloud.pushStateChangeReportingAlert(entry(phone))
        XCTAssertEqual(sends.statusEntries.last?.withID, true, "the identifier still on")

        let omitted = Sends()
        omitted.answer = { operation, before in
            if before == 0 { Self.refuse(operation, .invalidArguments) } else { Self.land(operation) }
        }
        let relaunched = try await sendingPhone(omitted)
        _ = await relaunched.cloud.pushStateChangeReportingAlert(entry(relaunched))
        let fresh = Item265Rig.cloud(enrollment: relaunched.enrollment, saves: Item265Saves(), checks: Item265Checks())
        fresh.saveAttemptForTesting = nil
        var carried: [Bool] = []
        fresh.submitForTesting = { (operation: CKModifyRecordsOperation) in
            for record in operation.recordsToSave ?? [] { carried.append(record.encryptedValues["deviceID"] != nil) }
            Self.land(operation)
        }
        _ = await fresh.pushStateChangeReportingAlert(entry(relaunched))
        XCTAssertEqual(carried, [true], "a fresh launch sends the field again")
    }

    // MARK: - The merge (-4, -54)

    /// Where a newer copy replaces the held one, an identifier the held copy has stays when the newer has none, and is
    /// never written over. Red: lost, or replaced.
    func testANewerCopyKeepsTheIdentifierTheHeldCopyHas() {
        let id = UUID()
        var held = mirrored(nil, from: "Hall iPhone", at: 0, id: id)
        held.cloudRevision = 1
        var newer = held
        newer.cloudRevision = 2
        newer.sourceDeviceID = nil
        XCTAssertEqual(EventStore.merged(local: [held], incoming: [newer]).first?.sourceDeviceID, id)
        newer.sourceDeviceID = UUID()
        XCTAssertEqual(EventStore.merged(local: [held], incoming: [newer]).first?.sourceDeviceID, id, "never written over")
    }

    /// Where the held copy stays, a mirror with no identifier takes the one a copy of the same event brings, in the same
    /// pass as the loss flag; one already there is never replaced, and first-hand records are untouched. Red: not learned.
    func testAHeldMirrorLearnsTheIdentifierACopyBrings() {
        let id = UUID()
        var held = mirrored(nil, from: "Hall iPhone", at: 0)
        held.cloudRevision = 1
        var copy = held
        copy.sourceDeviceID = id
        copy.mediaDiscarded = true
        let learned = EventStore.merged(local: [held], incoming: [copy]).first
        XCTAssertEqual(learned?.sourceDeviceID, id)
        XCTAssertEqual(learned?.mediaDiscarded, true, "the loss flag in the same pass")
        var known = held
        known.sourceDeviceID = UUID()
        XCTAssertEqual(EventStore.merged(local: [known], incoming: [copy]).first?.sourceDeviceID, known.sourceDeviceID)
        var firstHand = Event(startDate: base, endDate: base, triggeredSensors: [.motion])
        firstHand.cloudRevision = 1
        var claim = firstHand
        claim.sourceDevice = "Hall iPhone"
        claim.sourceDeviceID = id
        XCTAssertEqual(EventStore.merged(local: [firstHand], incoming: [claim]).first, firstHand, "first-hand untouched")
    }

    /// A mirror stored on 1.14, learning the identifier from the 1.15 copy at the next pull: taken, its downloaded file
    /// carried over, the change counted and saved, so a relaunch reads it. Red: no identifier.
    func testTheIdentifierLearnedAtAPullIsSavedAndSurvivesARelaunch() throws {
        let id = UUID()
        let store = EventStore()
        var held = mirrored(nil, from: "Hall iPhone", at: 0)
        held.cloudRevision = 1
        held.mediaFilename = "downloaded-" + UUID().uuidString + ".jpg"
        store.merge([held])
        var copy = held
        copy.mediaFilename = nil
        copy.sourceDeviceID = id
        let changed = store.merge([copy])
        XCTAssertEqual(changed, 1, "counted as a change")
        XCTAssertEqual(store.events.first { $0.id == held.id }?.sourceDeviceID, id)
        XCTAssertEqual(store.events.first { $0.id == held.id }?.mediaFilename, held.mediaFilename, "the download kept")
        store.flush()
        store.drainIOForTesting()
        let relaunched = EventStore()
        XCTAssertEqual(relaunched.events.first { $0.id == held.id }?.sourceDeviceID, id, "saved")
    }

    /// A writer's copy of a mirror from before it learned the identifier (a download written back) keeps the identifier
    /// the log holds: it moves one way. Red: lost.
    func testAWritersCopyFromBeforeKeepsTheIdentifierTheLogHolds() {
        var held = mirrored(nil, from: "Hall iPhone", at: 0)
        let copy = held
        held.sourceDeviceID = UUID()
        XCTAssertEqual(EventStore.preservingMonotonicFields(current: held, incoming: copy).sourceDeviceID, held.sourceDeviceID)
    }

    /// The log's own bytes: a mirror whose identifier is a value that is not a UUID reads as one with none, and the log
    /// is not set aside.
    func testABadIdentifierInTheLogsBytesReadsAsNone() throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let mirror = mirrored("armed", from: "Hall iPhone", at: 0)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(mirror)) as? [String: Any])
        object["sourceDeviceIdentifier"] = 42
        try JSONSerialization.data(withJSONObject: [object]).write(to: root.appendingPathComponent("events.json"))
        let store = EventStore()
        XCTAssertTrue(store.setAsideLogs.isEmpty, "not set aside")
        let read = try XCTUnwrap(store.events.first { $0.id == mirror.id })
        XCTAssertNil(read.sourceDeviceID)
    }
}
