//
//  Item290SmallICloudTests.swift
//  MalinoisTests
//
//  1.18, the parts of rows 66 and 63 that are iCloud's: a record that iCloud has lost and that was taken for synced, an owed alert tried twice in a pass, a
//  flood sent twice at a disarm, an event that stood at "Syncing…" though it had arrived, and a log from a backup with nothing in it of this iPhone's own.
//

import CloudKit
import XCTest
@testable import Malinois

@MainActor
final class Item290SmallICloudTests: XCTestCase {

    private typealias Rig = Item265Rig

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290SmallICloud")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func quietPhone(timing: EngineTiming = EngineCharacterizationTests.fastTiming) async throws -> Item265Phone {
        let phone = try await Rig.phone(timing: timing) { $0.gracePeriodSeconds = 0 }
        await Rig.launchReadIsOver(phone)
        let quiet = await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive && !phone.engine.cloudCoordinator.somethingWaitsForASweep }
        XCTAssertTrue(quiet, "nothing waits - a control")
        phone.saves.reset()
        return phone
    }

    /// A clip without a small picture is in iCloud. The size limit takes the clip from this iPhone, and then somebody deletes Malinois's data in iCloud: the
    /// record goes up again, though there is less of it here than before. An older copy of a record that is still there writes nothing, as before. Red: it
    /// was taken for an older copy too, and the event showed as synced with nothing of it in iCloud.
    func testARecordGoesAgainOnceICloudHasLostItsCopies() async throws {
        let enrollment = try await Rig.verifiedEnrollment(), saves = Item265Saves()
        let cloud = Rig.cloud(enrollment: enrollment, saves: saves, checks: Item265Checks())
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], mediaFilename: "clip.mov", cloudSyncState: .pending)
        enrollment.registerLocalEvent(event)
        _ = await cloud.pushFact(event)
        event.mediaFilename = nil
        _ = await cloud.pushFact(event)
        XCTAssertEqual(saves.landed("meta-v2-").count, 1, "a poorer copy writes nothing over it - a control")
        event = try XCTUnwrap(EventStore.requeuedForReupload([event]).events.first)
        let again = await cloud.pushFact(event)
        XCTAssertTrue(again)
        XCTAssertEqual(saves.landed("meta-v2-").count, 2, "once iCloud's copies are gone, it goes again")
    }

    /// A disarm from before is in iCloud, and its alert is still owed. iCloud turns it down once more: it is tried once in the run, not a second time a moment
    /// later. Red: twice.
    func testAnOwedAlertIsTriedOnceInARun() async throws {
        let phone = try await quietPhone()
        phone.saves.answer = { $0.recordID.recordName.hasPrefix("disarm-v2-") ? CKError(.serverRejectedRequest) : nil }
        let disarm = Rig.statusEntry(phone, "disarmed", at: Date().addingTimeInterval(-1_800))
        await phone.engine.retryPendingSync()
        await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        XCTAssertEqual(Rig.logged(phone, disarm)?.cloudSyncState, .synced, "the disarm is in iCloud - a control")
        XCTAssertEqual(phone.engine.cloudCoordinator.owedDisarmAlerts, [disarm.id], "and its alert is owed - a control")
        phone.saves.reset()
        await phone.engine.retryPendingSync()
        await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        XCTAssertEqual(phone.saves.attempted("disarm-v2-").count, 1, "tried once: \(phone.saves.attempts)")
        XCTAssertEqual(phone.engine.cloudCoordinator.owedDisarmAlerts, [disarm.id], "and still owed")
    }

    /// The right PIN is typed while a long handling still goes on, one record with a count, and marks it as the owner's. The disarm sends that record
    /// once, with the mark and the final count. Red: twice, one after the other.
    func testAFloodThatIsStillOpenIsSentOnceAtTheDisarm() async throws {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sustainedIdleClear = 30
        let phone = try await quietPhone(timing: timing)
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        let flood = try await aFlood(on: phone)
        phone.engine.handleTrip(.motion)
        await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive && Rig.waits(phone, for: flood) == false }
        phone.saves.reset()
        phone.store.markOwnerAttributed([flood])
        phone.engine.reExfiltrateOwnerAttributed([flood])   // as the disarm does with what the right PIN marks, before it seals the flood
        phone.engine.disarm()
        let name = "meta-v2-" + flood.uuidString
        let sent = await Rig.waitUntil(timeout: 5) { !phone.saves.landed(name).isEmpty }
        XCTAssertTrue(sent, "it is sent")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(phone.saves.attempted(name).count, 1, "once")
    }

    /// The owner disarms while a photo of their own touch is still on its way. The photo arrives, and then the mark "You (disarm)": all of it is in iCloud, and
    /// the event shows as synced. Red: "Syncing…", until the next run sent the photo a second time. One that has got a second photo meanwhile waits for it.
    func testAnEventMarkedWhileItWentUpIsSyncedOnceTheMarkHasArrived() async throws {
        for anotherPhoto in [false, true] {
            let phone = try await quietPhone()
            let event = try Rig.evidence(phone)
            let gate = Item265Gate()
            defer { gate.open() }
            phone.saves.gate = { $0.recordID.recordName.hasPrefix("photo-") ? gate : nil }
            let upload = Task { await phone.engine.exfiltrate(event, as: .again) }
            let underWay = await Rig.waitUntil(timeout: 5) { gate.waiting }
            XCTAssertTrue(underWay, "its photo is on its way - a control")
            phone.store.markOwnerAttributed([event.id])
            if anotherPhoto, var richer = Rig.logged(phone, event) {
                richer.secondaryMediaFilename = "second.jpg"
                richer.secondaryCamera = "front"
                phone.store.update(richer)
            }
            phone.engine.reExfiltrateOwnerAttributed([event.id])
            gate.open()
            _ = await upload.value
            let marked = await Rig.waitUntil(timeout: 5) { phone.saves.landed("meta-v2-").count == 2 }
            XCTAssertTrue(marked, "the mark is in iCloud - a control")
            await Rig.waitUntil(timeout: 1) { Rig.logged(phone, event)?.cloudSyncState == .synced }
            XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState == .synced, !anotherPhoto, "another photo \(anotherPhoto)")
            XCTAssertEqual(phone.saves.attempted("photo-").count, 1, "the photo went up once")
        }
    }

    /// A photo has arrived, and before the owner's mark does somebody deletes Malinois's data in iCloud. The mark's record alone gets through: the event
    /// isn't called synced, since its photo is gone from iCloud and has to go again. It holds before and after.
    func testAWipeBetweenAPhotoAndItsMarkIsNotCalledSynced() async throws {
        let phone = try await quietPhone()
        let event = try Rig.evidence(phone)
        let gate = Item265Gate()
        defer { gate.open() }
        phone.saves.gate = { $0.recordID.recordName.hasPrefix("photo-") ? gate : nil }
        let upload = Task { await phone.engine.exfiltrate(event, as: .again) }
        let underWay = await Rig.waitUntil(timeout: 5) { gate.waiting }
        XCTAssertTrue(underWay, "its photo is on its way - a control")
        phone.store.markOwnerAttributed([event.id])
        gate.open()
        _ = await upload.value
        XCTAssertEqual(phone.saves.landed("photo-").count, 1, "the photo has arrived - a control")
        XCTAssertNotNil(phone.engine.cloudCoordinator.landedMeanwhile[event.id], "all but the mark is there - a control")
        _ = phone.store.requeueAllForReupload()   // what Malinois does once it has found iCloud's copies gone
        phone.saves.answer = { $0.recordID.recordName.hasPrefix("photo-") ? CKError(.networkFailure) : nil }
        let marked = await phone.cloud.pushFact(try XCTUnwrap(Rig.logged(phone, event)))
        XCTAssertTrue(marked, "the mark's record gets through - a control")
        XCTAssertNotEqual(Rig.logged(phone, event)?.cloudSyncState, .synced, "its photo isn't in iCloud")
    }

    /// A long handling goes on, one record with a count, and all of it was in iCloud before the next touch. From that touch on the record waits again,
    /// also once a count has arrived, since the next one is due: a stop of Malinois would otherwise leave iCloud's count behind for good. Once the
    /// handling is over its last count settles it, and its photo isn't sent again. Red: it went on showing as synced.
    func testAHandlingThatGoesOnIsNotCalledSynced() async throws {
        let (phone, flood) = try await aHandlingInICloud()
        phone.engine.handleTrip(.motion)
        XCTAssertEqual(state(of: flood, on: phone), .pending, "one touch more: it waits")
        let counted = await phone.cloud.pushFact(try XCTUnwrap(phone.store.events.first { $0.id == flood }))
        XCTAssertTrue(counted, "the count gets through - a control")
        XCTAssertEqual(state(of: flood, on: phone), .pending, "it goes on: not yet")
        phone.engine.disarm()
        let settled = await Rig.waitUntil(timeout: 5) { self.state(of: flood, on: phone) == .synced }
        XCTAssertTrue(settled, "over: its last count settles it")
        XCTAssertEqual(phone.saves.attempted("photo-rear-v2-" + flood.uuidString), [], "its photo doesn't go again")
    }

    /// The same, and Malinois is stopped before the count is sent: the next start sends it. Red: the record was synced on the storage too, so no run took
    /// it, and the owner's other devices kept the old count.
    func testACountThatWasNeverSentGoesWithTheNextStart() async throws {
        let (phone, flood) = try await aHandlingInICloud()
        phone.engine.handleTrip(.motion)
        phone.store.flush()
        let count = try XCTUnwrap(phone.store.events.first { $0.id == flood }?.sustainedCount)
        XCTAssertEqual(phone.saves.attempted("meta-v2-" + flood.uuidString), [], "this count isn't sent yet - a control")
        phone.store.drainIOForTesting()
        var arrived: [Int?] = []
        let next = try await Rig.phone(enrollment: phone.enrollment, store: EventStore(), answering: { saves in
            saves.answer = { record in
                if record.recordID.recordName == "meta-v2-" + flood.uuidString { arrived.append(CloudExfiltrator.event(from: record)?.sustainedCount) }
                return nil
            }
        })
        let gone = await Rig.waitUntil(timeout: 5) { self.state(of: flood, on: next) == .synced && !arrived.isEmpty }
        XCTAssertTrue(gone, "the next start sends it")
        XCTAssertEqual(arrived.last, count, "with the count that the log has")
        XCTAssertEqual(next.saves.attempted("photo-rear-v2-" + flood.uuidString), [], "and without its photo, which is there")
    }

    /// The owner disarms, and the right PIN marks an event that was in iCloud already. Malinois is stopped before the mark is sent: the next start sends
    /// it, without the photo. Not stopped, the event shows as synced again once the mark has arrived. Red: it was synced on the storage too, and the
    /// owner's other devices went on showing a trip that nobody explained.
    func testAMarkThatWasNeverSentGoesWithTheNextStart() async throws {
        for stopped in [true, false] {
            let phone = try await quietPhone()
            let event = try Rig.evidence(phone), name = "meta-v2-" + event.id.uuidString
            await phone.engine.exfiltrate(event, as: .again)
            XCTAssertEqual(state(of: event.id, on: phone), .synced, "all of it is in iCloud - a control")
            phone.saves.reset()
            let gate = Item265Gate()
            defer { gate.open() }
            phone.saves.gate = { $0.recordID.recordName == name ? gate : nil }
            phone.engine.disarmEntry.noteCandidate()
            phone.engine.disarmEntry.noteCandidateEvent(event.id)
            phone.engine.disarm()
            let onItsWay = await Rig.waitUntil(timeout: 5) { gate.waiting }
            XCTAssertTrue(onItsWay, "the mark is being sent - a control")
            guard stopped else {
                gate.open()
                let green = await Rig.waitUntil(timeout: 5) { self.state(of: event.id, on: phone) == .synced }
                XCTAssertTrue(green, "the mark has arrived: synced again")
                XCTAssertEqual(phone.saves.attempted("photo-"), [], "without the photo")
                continue
            }
            phone.store.drainIOForTesting()
            var marked = 0
            let next = try await Rig.phone(enrollment: phone.enrollment, store: EventStore(), answering: { saves in
                saves.answer = { record in
                    if record.recordID.recordName == name, CloudExfiltrator.event(from: record)?.ownerAttributed == true { marked += 1 }
                    return nil
                }
            })
            let gone = await Rig.waitUntil(timeout: 5) { self.state(of: event.id, on: next) == .synced && marked > 0 }
            XCTAssertTrue(gone, "the next start sends the mark")
            XCTAssertEqual(next.saves.attempted("photo-"), [], "without the photo, which is there")
        }
    }

    private func state(of id: UUID, on phone: Item265Phone) -> CloudSyncState? { phone.store.events.first { $0.id == id }?.cloudSyncState }

    /// Armed, with a long handling under way whose record is in iCloud whole; nothing is noted of what was sent for it.
    private func aHandlingInICloud() async throws -> (Item265Phone, UUID) {
        var timing = EngineCharacterizationTests.fastTiming
        timing.sustainedIdleClear = 30
        let phone = try await quietPhone(timing: timing)
        let live = await Rig.arm(phone)
        XCTAssertTrue(live, "armed - a control")
        let flood = try await aFlood(on: phone)
        await phone.engine.exfiltrate(try XCTUnwrap(phone.store.events.first { $0.id == flood }), as: .again)
        let whole = await Rig.waitUntil(timeout: 5) { self.state(of: flood, on: phone) == .synced && !phone.engine.pendingSweepActive }
        XCTAssertTrue(whole, "all of it is in iCloud - a control")
        phone.saves.reset()
        return (phone, flood)
    }

    /// Trips until they are one long handling: its record's ID.
    private func aFlood(on phone: Item265Phone) async throws -> UUID {
        let deadline = Date().addingTimeInterval(20)
        while phone.engine.liveFloodAnchorID == nil, Date() < deadline {
            phone.engine.handleTrip(.motion)
            await Rig.waitUntil(timeout: 3) { phone.engine.state == .armed }
        }
        return try XCTUnwrap(phone.engine.liveFloodAnchorID, "a flood - a control")
    }

    /// A backup is put back whose log had no event of this iPhone's own, only what another device had sent. The log says all the same that it may come
    /// from a backup, with the time of its newest record. Red: nothing.
    func testALogFromABackupWithOnlyAnotherDevicesEventsSaysSoToo() async throws {
        UserDefaults.standard.set(true, forKey: "com.malinois.recovery.bindingsFileKept")
        let folder = try XCTUnwrap(EventStore.rootOverrideForTesting), at = Date().addingTimeInterval(-7_200)
        var copy = Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .synced)
        copy.sourceDevice = "Kitchen iPad"
        let store = EventStore()
        XCTAssertEqual(store.mergeFromCloud([copy]), 1, "a control")
        store.drainIOForTesting()
        let phone = try await Rig.phone(enrollment: CloudEnrollment(file: folder.appendingPathComponent("gone/state.json"), authenticate: { _ in true }),
                                        store: EventStore())
        XCTAssertEqual(phone.store.events.compactMap(\.stateChange).filter { $0.hasPrefix("restoredFromBackup") },
                       ["restoredFromBackup.\(Int(at.timeIntervalSince1970.rounded(.down)))"])
    }
}

private extension Item265Rig {
    /// Whether the record `id` still waits to go up.
    static func waits(_ phone: Item265Phone, for id: UUID) -> Bool { phone.store.events.first { $0.id == id }?.cloudSyncState != .synced }
}
