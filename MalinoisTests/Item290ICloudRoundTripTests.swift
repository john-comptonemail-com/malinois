//
//  Item290ICloudRoundTripTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, the audit's gaps 3 to 8 and 17 (docs/verification/1.17-test-gaps.md): what one phone sends to iCloud, as the
//  owner's other device reads it. Before, the tests looked at what is sent and at what is read apart, on records they made
//  themselves, so a mistake in either half, or in what a pull asks for, went by. Here two phones share one account (`ICloudStandIn`):
//  the real upload's records are kept, and the real pull finds them there, or doesn't. They pass on the code as it is; each was
//  written for the breakages it names (docs/design/1.17/test-gaps/undo_290gaps.py).
//  Since groups B and C (docs/verification/1.17-test-gaps-bc.md) also what one phone has in iCloud: that each camera's file goes up as
//  it is and comes back as it was, that nothing else goes or comes, and that a launch sees what was deleted there.
//

import CloudKit
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290ICloudRoundTripTests: XCTestCase {

    /// The two phones' identifiers. They live in one process, which has one identifier at a time: `read` changes it.
    nonisolated private static let thisID = UUID()
    nonisolated private static let otherID = UUID()

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290RoundTrip")
        DeviceIdentity.overrideForTesting = Self.thisID
    }

    override func tearDown() {
        DeviceIdentity.overrideForTesting = nil
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The two phones

    /// A verified phone whose iCloud is `icloud`, its launch's own read over: `icloud` answers that too, so nothing waits for a time
    /// limit. The touch tripwire alone, so that an arm and a disarm are all that its log gets.
    private func phone(_ icloud: ICloudStandIn) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch]
        }
        icloud.serve(phone.cloud)
        let settled = await Item265Rig.waitUntil(timeout: 5) {
            phone.engine.launchPullsEndedForTesting > 0 && !phone.engine.cloudRestoreInProgress
        }
        XCTAssertTrue(settled, "a control: the launch's own read is over")
        return phone
    }

    /// The owner's other device, with a log and a verification of its own. Make it before the first phone is armed: a launch reads the
    /// marks of an armed session, and all phones of a test share them.
    private func otherDevice(_ icloud: ICloudStandIn) async throws -> Item265Phone {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MalinoisItem290Other-" + UUID().uuidString, isDirectory: true)
        let first = EventStore.rootOverrideForTesting
        EventStore.rootOverrideForTesting = folder
        defer { EventStore.rootOverrideForTesting = first }
        let other = try await phone(icloud)
        let store = other.store
        addTeardownBlock { @MainActor in
            store.drainIOForTesting()
            try? FileManager.default.removeItem(at: folder)
        }
        CloudEnrollment.sharedForTesting = other.enrollment   // the one its Home's list reads
        return other
    }

    /// An alert reaches the other device, which then reads iCloud as iOS has it do. What it has afterwards: its copy of `event`, and how
    /// many devices its Home lists as armed.
    private func read(_ event: Event, on other: Item265Phone) async -> (copy: Event?, armed: Int) {
        DeviceIdentity.overrideForTesting = Self.otherID
        defer { DeviceIdentity.overrideForTesting = Self.thisID }
        _ = await other.engine.handleRemotePush()
        return (Item265Rig.logged(other, event), Heartbeat.listedOnHome(other.store.events).count)
    }

    /// `phone`'s status entry of `kind`, once iCloud has it.
    private func entry(_ kind: String, of phone: Item265Phone) async throws -> Event {
        let there = await Item265Rig.waitUntil(timeout: 5) {
            phone.store.events.first { $0.stateChange == kind }?.cloudSyncState == .synced
        }
        XCTAssertTrue(there, "a control: \(kind) is in iCloud")
        return try XCTUnwrap(phone.store.events.first { $0.stateChange == kind })
    }

    /// `count` incidents of the first phone, a minute apart and the newest last, as iCloud got them.
    private func incidents(_ count: Int, in icloud: ICloudStandIn) -> [Event] {
        (1...count).map { number in
            let at = Date().addingTimeInterval(TimeInterval((number - count - 1) * 60))
            let event = Event(startDate: at, endDate: at, triggeredSensors: [.touch])
            icloud.keep(CloudExfiltrator.makeMetaRecord(event, deviceName: "Kitchen iPhone", thumbnailURL: nil))
            return event
        }
    }

    /// What the real Home shows.
    private func home(_ phone: Item265Phone) throws -> [String] {
        try shownOnScreen(HomeView()
            .environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.cloud)
            .environmentObject(phone.store).environmentObject(phone.entitlements)).shown
    }

    // MARK: - What is sent is what is read

    /// Somebody switches this phone off. The other device's log says "Monitoring disarmed" at the time it happened, and its Home stops
    /// listing this phone as armed. With either half wrong the owner reads "Signal loss", or that the phone is armed still (BACKLOG 290,
    /// the audit's 5 and 17).
    func testAnotherDeviceReadsThatThisOneWasArmedAndThenDisarmed() async throws {
        let icloud = ICloudStandIn()
        let other = try await otherDevice(icloud)
        let phone = try await phone(icloud)
        let live = await Item265Rig.arm(phone)
        XCTAssertTrue(live, "a control: armed")
        let arm = try await entry("armed", of: phone)
        let first = await read(arm, on: other)
        XCTAssertEqual(first.copy?.stateChange, "armed", "the arm, in the other device's log")
        XCTAssertEqual(first.armed, 1, "its Home lists this phone as armed")
        phone.engine.disarm()
        let disarm = try await entry("disarmed", of: phone)
        let second = await read(disarm, on: other)
        XCTAssertEqual(second.copy?.stateChange, "disarmed", "the disarm, in the other device's log")
        XCTAssertEqual(second.copy?.startDate, disarm.startDate, "at its own time")
        XCTAssertEqual(second.armed, 0, "its Home lists this phone no more")
    }

    /// A stranger handles this phone, and then the owner does, with the right PIN after it. On the other device the owner's own is marked
    /// "You (disarm)" and the stranger's isn't: it would be shown faded, as nothing to look at (BACKLOG 290, the audit's 3 and 4).
    func testOnlyAnIncidentThatWasMarkedIsTheOwnersOnAnotherDevice() async throws {
        let icloud = ICloudStandIn()
        let other = try await otherDevice(icloud)
        let phone = try await phone(icloud)
        phone.engine.simulateConnectivityForTesting(online: false)
        let strangers = try Item265Rig.evidence(phone, cameras: [])
        var owners = try Item265Rig.evidence(phone, cameras: [])
        owners.ownerAttributed = true
        phone.store.update(owners)
        phone.engine.simulateConnectivityForTesting(online: true)   // both go up as the network returns
        let sent = await Item265Rig.waitUntil(timeout: 5) {
            [strangers, owners].allSatisfy { Item265Rig.logged(phone, $0)?.cloudSyncState == .synced }
        }
        XCTAssertTrue(sent, "a control: both are in iCloud")
        let after = await read(strangers, on: other)
        let copy = try XCTUnwrap(after.copy, "the stranger's, in the other device's log")
        XCTAssertNotEqual(copy.ownerAttributed, true, "nobody marked it")
        XCTAssertEqual(Item265Rig.logged(other, owners)?.ownerAttributed, true, "the owner's own")
    }

    // MARK: - What a pull asks for

    /// iCloud holds more incidents than one page. An alert reaches the other device, and what has just happened is in its log: a pull asks
    /// for everything, the newest first. Oldest first, it would read the same old hundred at every alert; asking for nothing, it
    /// would find nothing and count as having read it all (BACKLOG 290, the audit's 6 and 7). What version 1.0 sent comes too, in a
    /// form of its own that nothing writes any more (183).
    func testAPullBringsTheNewestOfMoreThanAHundredIncidents() async throws {
        let icloud = ICloudStandIn()
        let other = try await otherDevice(icloud)
        let sent = incidents(CloudExfiltrator.fetchPageSize + 1, in: icloud)
        let newest = try XCTUnwrap(sent.last), oldest = try XCTUnwrap(sent.first)
        let first = Event(startDate: Date().addingTimeInterval(-86_400), endDate: Date().addingTimeInterval(-86_400), triggeredSensors: [.touch])
        icloud.keep(asVersion10Sent(first))
        let after = await read(newest, on: other)
        XCTAssertNotNil(after.copy, "the newest incident, in the other device's log")
        XCTAssertNil(Item265Rig.logged(other, oldest), "the oldest is the one that one page leaves out")
        XCTAssertEqual(Item265Rig.logged(other, first)?.triggeredSensors, [.touch], "version 1.0's incident, in the other device's log")
    }

    /// `event` as version 1.0 sent it: another type, another name, every field in the clear and no revision.
    private func asVersion10Sent(_ event: Event) -> CKRecord {
        let record = CKRecord(recordType: CloudExfiltrator.metaRecordType, recordID: CKRecord.ID(recordName: "meta-" + event.id.uuidString))
        record["eventID"] = event.id.uuidString as CKRecordValue
        record["startDate"] = event.startDate as CKRecordValue
        record["endDate"] = event.endDate as CKRecordValue
        record["triggeredSensors"] = event.triggeredSensors.map(\.rawValue).joined(separator: ",") as CKRecordValue
        record["deviceName"] = "Kitchen iPhone" as CKRecordValue
        return record
    }

    /// A new iPhone, or Malinois installed again: opening the Event Log brings all that iCloud holds, not only the newest hundred of each
    /// kind. Nothing would say that the older ones are missing: the read would count as complete (BACKLOG 290, the audit's 185 and 192).
    func testAPullReadsPastTheFirstPage() async throws {
        let icloud = ICloudStandIn()
        icloud.pointer = try ICloudStandIn.madeUpPointer()
        let other = try await otherDevice(icloud)
        let sent = incidents(CloudExfiltrator.fetchPageSize + 1, in: icloud)
        let newest = try XCTUnwrap(sent.last), oldest = try XCTUnwrap(sent.first)
        DeviceIdentity.overrideForTesting = Self.otherID
        await other.engine.eventLogOpened()
        XCTAssertNotNil(Item265Rig.logged(other, newest), "a control: the newest")
        XCTAssertNotNil(Item265Rig.logged(other, oldest), "the oldest, on the second page")
        XCTAssertEqual(other.engine.lastCloudPull?.complete, true, "a control: read to the end")
    }

    /// iCloud finds an incident and can't hand it over, perhaps the one that matters. Home says that the log was not read in full, and
    /// stops saying so once a pull has brought it (BACKLOG 290, the audit's 8).
    func testAnIncidentICloudCannotHandOverIsSaidOnHome() async throws {
        let icloud = ICloudStandIn()
        let other = try await otherDevice(icloud)
        let sent = incidents(2, in: icloud)
        DeviceIdentity.overrideForTesting = Self.otherID
        icloud.cannotHandOver = [CloudExfiltrator.cloudRecordName(for: sent[0])]
        await other.engine.pullForHome()
        XCTAssertEqual(other.store.events.map(\.id), [sent[1].id], "the other incident came")
        XCTAssertEqual(other.engine.lastCloudPull?.complete, false, "one is missing")
        var shown = try home(other)
        XCTAssertTrue(shown.contains(CloudPullOutcome.homeIncomplete), "\(shown)")
        icloud.cannotHandOver = []
        await other.engine.pullForHome()
        let whole = await Item265Rig.waitUntil(timeout: 5) { other.engine.lastCloudPull?.complete == true }
        XCTAssertTrue(whole, "read in full")
        XCTAssertNotNil(Item265Rig.logged(other, sent[0]), "the missing one came")
        shown = try home(other)
        XCTAssertFalse(shown.contains(CloudPullOutcome.homeIncomplete), "\(shown)")
    }

    // MARK: - What goes up, and what comes back

    /// A JPEG's first bytes, and then `mark` over and over: a photo that is told from another by its bytes.
    private func photo(_ mark: UInt8) -> Data { Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: mark, count: 1_020) }

    /// `event`'s photo records in iCloud, by name.
    private func photosInICloud(_ event: Event, _ icloud: ICloudStandIn) -> [String] {
        icloud.records.map(\.recordID.recordName).filter { $0.hasPrefix("photo-") && $0.hasSuffix(event.id.uuidString) }
    }

    /// Someone is photographed by both cameras, and in another incident by one, with the still of the view before it. Each camera's photo
    /// is in iCloud as it is, and the still, which can show whoever was in the room earlier, isn't there at all. Then this iPhone's own
    /// photos are gone, as its storage limit does it, and "Download full evidence" brings each back in its place. A photo that
    /// something else has put in iCloud under the other camera's name doesn't join the incident as if this iPhone had taken it
    /// (BACKLOG 290, the audit's 177, 368 and 262).
    func testEachCamerasPhotoComesBackAsItWasAndNothingElseDoes() async throws {
        let icloud = ICloudStandIn()
        let phone = try await phone(icloud)
        let folder = phone.store.mediaDirectory
        let both = try Item265Rig.evidence(phone, cameras: ["front", "rear"])
        try photo(1).write(to: folder.appendingPathComponent(XCTUnwrap(both.mediaFilename)))
        try photo(2).write(to: folder.appendingPathComponent(XCTUnwrap(both.secondaryMediaFilename)))

        let name = UUID().uuidString + ".jpg", still = UUID().uuidString + ".jpg"
        var slow = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.vision], mediaFilename: name, primaryCamera: "front")
        slow.visionReferenceFilename = still
        try photo(3).write(to: folder.appendingPathComponent(name))
        try photo(4).write(to: folder.appendingPathComponent(still))
        phone.enrollment.registerLocalEvent(slow)
        slow = phone.store.add(slow)
        for event in [both, slow] {
            await phone.engine.exfiltrate(event)
            XCTAssertEqual(Item265Rig.logged(phone, event)?.cloudSyncState, .synced, "a control: it went up")
        }
        XCTAssertNotNil(phone.store.visionReferenceURL(for: slow), "a control: the still is on this iPhone")
        XCTAssertEqual(photosInICloud(slow, icloud), [Item265Rig.photoName(slow, camera: "front")], "the photo alone, never the still")

        for event in [both, slow] {
            var without = try XCTUnwrap(Item265Rig.logged(phone, event))
            without.mediaFilename = nil
            without.secondaryMediaFilename = nil
            phone.store.update(without)
        }
        let stray = folder.appendingPathComponent(UUID().uuidString + ".jpg")
        try photo(5).write(to: stray)
        icloud.keep(CloudExfiltrator.makePhotoRecord(slow, mediaURL: stray, suffix: "photo-rear"))
        for event in [both, slow] {
            let download = await phone.engine.downloadFullEvidence(for: event.id)
            XCTAssertTrue(download.landed, "a control: something came back")
        }
        let back = try XCTUnwrap(Item265Rig.logged(phone, both))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(phone.store.mediaURL(for: back))), photo(1), "the front camera's own photo")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(phone.store.secondaryMediaURL(for: back))), photo(2), "the rear camera's own photo")
        let after = try XCTUnwrap(Item265Rig.logged(phone, slow))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(phone.store.mediaURL(for: after))), photo(3), "the one camera's own photo")
        XCTAssertNil(after.secondaryMediaFilename, "not the photo that this iPhone never took")
    }

    // MARK: - What was deleted in iCloud

    /// Someone deletes Malinois's data in iOS Settings while Malinois is closed, and iOS says nothing of it. The next launch asks iCloud,
    /// takes its answer for each record, and sends again what is gone and nothing else. Without it the records say "synced" and are on
    /// this iPhone alone (BACKLOG 290, the audit's 179, 190 and 258).
    func testCopiesDeletedFromICloudGoUpAgainAtTheNextLaunch() async throws {
        let icloud = ICloudStandIn()
        let phone = try await phone(icloud)
        let events = try (1...3).map { try Item265Rig.evidence(phone, cameras: [], at: Date().addingTimeInterval(TimeInterval($0 * -60))) }
        let synced = { events.allSatisfy { Item265Rig.logged(phone, $0)?.cloudSyncState == .synced } }
        await phone.engine.retryPendingSync()
        let sent = await Item265Rig.waitUntil(timeout: 5, synced)
        XCTAssertTrue(sent, "a control: the three are in iCloud")
        icloud.lose(events[0])
        icloud.lose(events[1])

        await phone.engine.restoreFromCloudAtLaunch()
        let names = events.map { CloudExfiltrator.cloudRecordName(for: $0) }
        let again = await Item265Rig.waitUntil(timeout: 5) {
            Set(names).isSubset(of: icloud.records.map(\.recordID.recordName)) && synced()
        }
        XCTAssertTrue(again, "the two that were gone are in iCloud again")
        let saves = icloud.recordChanges.flatMap { $0.recordsToSave ?? [] }.map(\.recordID.recordName)
        XCTAssertEqual(names.map { name in saves.filter { $0 == name }.count }, [2, 2, 1], "each of the two once more, the third not")
        XCTAssertEqual(phone.engine.cloudResetNotice, MonitoringCloudCoordinator.cloudReuploadNotice(requeued: 2, backupOn: true), "and Home says so")
    }
}
