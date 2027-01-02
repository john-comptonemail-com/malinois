//
//  Item265UploadAllowanceTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 5, part 4 (docs/design/event-log-retention.md; ADR 0114): what an armed session uploads. Each
//  armed session may store 1 GB of full photos and clips for iCloud, both cameras' files counted and never the Vision
//  reference, on every tier; once it has, each later event of the session is marked as it is built: its record,
//  thumbnail and alert go as before, and Malinois never uploads its files, by any path. The first marked event of a
//  session with backup on writes one entry naming the session; the event's screen says why, and another
//  device offers no download. A marked file the storage cap takes is a loss at once. Through a verified phone's engine
//  (`Item265Rig`), each file submission observed at the uploader's own save, the allowance and the photos' size the
//  test's own. Written before the change, red at that commit (against compile-only stubs); the tests named as controls
//  pass on both sides.
//

import CloudKit
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item265UploadAllowanceTests: XCTestCase {

    private static let entryWords = "This armed session reached its 1 GB allowance of photos and clips for iCloud: Malinois "
        + "does not upload later ones, except, since version 1.18, a wrong PIN's photo, and their events and thumbnails still go to iCloud"
    private static let screenLine = "Full photo or clip not uploaded: its armed session had reached its 1 GB allowance for iCloud."
    private static let otherDeviceLine =
        "The full capture stayed on the armed iPhone: its armed session had reached its 1 GB allowance for iCloud."
    private static let download = "Download full evidence from iCloud"
    private static let lossLine = "The storage cap removed the local full capture. No copy is available in iCloud."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Allowance")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Past the allowance

    /// Two trips store the allowance; the third event's record and thumbnail go up, its photo does not, it is marked, and
    /// one entry names the session; a fourth writes no second entry. Red: every photo uploaded, nothing marked, no entry.
    /// The app's own allowance is the 1 GB that the entry and the screens name: were it less, an armed session's photos would stop
    /// going to iCloud long before the owner is told they do (BACKLOG 290, the audit's 226).
    func testPastTheAllowanceTheRecordGoesUpAndTheFileDoesNot() async throws {
        let phone = try await allowancePhone(allowance: nil)
        XCTAssertEqual(phone.engine.uploadAllowanceBytes, 1_000_000_000, "the app's own: 1 GB")
        phone.engine.uploadAllowanceBytes = 2_000
        let armed8 = await Item265Rig.arm(phone)
        XCTAssertTrue(armed8, "armed")
        let first = try await trip(phone), second = try await trip(phone)
        XCTAssertTrue(sent(phone, photoOf: first) && sent(phone, photoOf: second), "within the allowance: uploaded")
        let third = try await trip(phone)
        XCTAssertEqual(third.filesStayOnThisPhone, true, "marked")
        XCTAssertTrue(phone.saves.landed("meta-v2-").contains("meta-v2-" + third.id.uuidString), "its record went up")
        XCTAssertFalse(sent(phone, photoOf: third), "its photo did not")
        XCTAssertNotNil(Item265Rig.logged(phone, third)?.mediaFilename, "it is on this iPhone")
        let session = try XCTUnwrap(phone.engine.liveArmedSession).uuidString
        let entry = try XCTUnwrap(allowanceEntries(phone).first, "the entry")
        XCTAssertEqual(entry.armedSession, session, "it names the session")
        XCTAssertEqual(entry.sensorSummary, Self.entryWords)
        XCTAssertTrue(EvidenceExporter.watch(around: third, in: phone.store.events).contains(entry.id),
                      "a ZIP of the session's records shows it")
        let fourth = try await trip(phone)
        XCTAssertEqual(fourth.filesStayOnThisPhone, true)
        XCTAssertFalse(sent(phone, photoOf: fourth))
        XCTAssertEqual(allowanceEntries(phone).count, 1, "once a session")
    }

    /// A wrong PIN's photo goes up past the allowance too, since it shows who tried; and those photos use up nothing of it. Red: it stayed on this iPhone.
    func testAWrongPINsPhotoGoesUpPastTheAllowanceAndTakesNothingOfIt() async throws {
        let phone = try await allowancePhone()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        func wrongPIN() async throws -> Event {
            let before = Set(phone.store.events.map(\.id))
            phone.engine.noteWrongDisarmPIN()
            var found: Event?
            let isStored = await Item265Rig.waitUntil(timeout: 8) {
                found = phone.store.events.first { !before.contains($0.id) && ($0.wrongPINCount ?? 0) > 0 }
                return found?.mediaFilename != nil && found?.cloudSyncState == .synced && phone.engine.state == .armed
            }
            XCTAssertTrue(isStored, "its photo is stored, and it is synced")
            return try XCTUnwrap(found)
        }
        for _ in 0..<2 { _ = try await wrongPIN() }
        let first = try await trip(phone), second = try await trip(phone)
        XCTAssertTrue(sent(phone, photoOf: first) && sent(phone, photoOf: second), "the wrong PINs' photos took nothing of the allowance")
        let third = try await trip(phone)
        XCTAssertFalse(sent(phone, photoOf: third), "past it - a control")
        let tried = try await wrongPIN()
        XCTAssertNotEqual(tried.filesStayOnThisPhone, true)
        XCTAssertTrue(sent(phone, photoOf: tried), "a wrong PIN's photo goes all the same")
    }

    /// The pending sweep after the disarm leaves a marked event's files where they are. Red: it uploaded them.
    func testThePendingSweepAfterTheDisarmSendsNoMarkedFile() async throws {
        let phone = try await allowancePhone()
        let armed9 = await Item265Rig.arm(phone)
        XCTAssertTrue(armed9)
        _ = try await trip(phone)
        _ = try await trip(phone)
        phone.saves.answer = { _ in CKError(.networkFailure) }   // the third's upload fails: it waits for the sweep
        let third = try await trip(phone, waitForItsUpload: false)
        phone.engine.disarm()
        phone.saves.answer = { _ in nil }
        await phone.engine.retryPendingSync()
        let reached10 = await Item265Rig.waitUntil(timeout: 5) { Item265Rig.logged(phone, third)?.cloudSyncState == .synced }
        XCTAssertTrue(reached10,
                      "the sweep sent its record")
        XCTAssertFalse(sent(phone, photoOf: third), "and not its photo")
    }

    /// A control: the next arm starts a new count.
    func testTheNextArmStartsANewCount() async throws {
        let phone = try await allowancePhone()
        let armed11 = await Item265Rig.arm(phone)
        XCTAssertTrue(armed11)
        for _ in 0..<3 { _ = try await trip(phone) }
        phone.engine.disarm()
        let armed12 = await Item265Rig.arm(phone)
        XCTAssertTrue(armed12)
        let next = try await trip(phone)
        XCTAssertNotEqual(next.filesStayOnThisPhone, true)
        XCTAssertTrue(sent(phone, photoOf: next))
    }

    /// The entry is written while a session is under way: a marked event that comes after its session's disarm writes none, and one of the
    /// session that is under way does.
    func testNoEntryOnceTheSessionIsOver() async throws {
        let phone = try await allowancePhone()
        let over = try await markedTripWithNoEntry(phone)
        phone.engine.disarm()
        phone.engine.noteMarkedEvent(over)
        XCTAssertEqual(allowanceEntries(phone), [], "no entry after the disarm")
        let live = try await markedTripWithNoEntry(phone)
        XCTAssertNotEqual(live.armedSession, over.armedSession, "another session - a control")
        phone.engine.noteMarkedEvent(live)
        XCTAssertEqual(allowanceEntries(phone).map(\.armedSession), [live.armedSession], "the session under way has one - a control")
    }

    /// Arms, and trips past the allowance with iCloud backup off, so that the marked trip writes no entry by itself; then backup is on again.
    private func markedTripWithNoEntry(_ phone: Item265Phone) async throws -> Event {
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        _ = try await trip(phone)
        _ = try await trip(phone)
        phone.settings.cloudBackup = false
        let marked = try await trip(phone, waitForItsUpload: false)
        XCTAssertEqual(marked.filesStayOnThisPhone, true, "marked - a control")
        phone.settings.cloudBackup = true
        return marked
    }

    /// With iCloud backup off, a session past the allowance marks its events and writes no entry: none of them goes to
    /// iCloud. A guard (the end look's Gemini 4 Neon mutation 4).
    func testNoEntryWithBackupOff() async throws {
        let phone = try await allowancePhone()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        _ = try await trip(phone)
        _ = try await trip(phone)
        phone.settings.cloudBackup = false
        let third = try await trip(phone, waitForItsUpload: false)
        XCTAssertEqual(third.filesStayOnThisPhone, true, "marked")
        XCTAssertEqual(allowanceEntries(phone), [], "no entry")
    }

    /// A flood still and a blackout's record past the allowance are marked as they are built, as a trip's event is, and
    /// the session's entry is written once. A guard (the undo list's 42 and 43, which no test drove before).
    func testAFloodStillAndABlackoutPastTheAllowanceAreMarked() async throws {
        let phone = try await allowancePhone()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        _ = try await trip(phone)
        _ = try await trip(phone)
        let responder = phone.engine.tripResponder
        let idle = await Item265Rig.waitUntil(timeout: 3) { !responder.isHandlingTrigger && !responder.isCapturingUntilClear }
        XCTAssertTrue(idle, "the trip's handling ended")
        let session = try XCTUnwrap(phone.engine.liveArmedSession).uuidString
        let before = Set(phone.store.events.map(\.id))
        await responder.captureFloodEvidence([.motion], armedSession: session)
        let still = try XCTUnwrap(phone.store.events.first { !before.contains($0.id) && $0.sustainedCount != nil }, "the still")
        XCTAssertEqual(still.filesStayOnThisPhone, true, "the flood still marked")
        let blackout = phone.engine.logBlackoutRecord()
        XCTAssertEqual(Item265Rig.logged(phone, blackout)?.filesStayOnThisPhone, true, "the blackout's record marked")
        XCTAssertEqual(allowanceEntries(phone).count, 1, "one entry")
        XCTAssertFalse(sent(phone, photoOf: still), "no file of the still")
    }

    // MARK: - What counts (-6)

    /// -6: a second camera's file counts: one Both trip stores the allowance, and the next event is marked. Red: not
    /// marked.
    func testASecondCamerasFileCounts() async throws {
        let phone = try await allowancePhone(both: true)
        let armed15 = await Item265Rig.arm(phone)
        XCTAssertTrue(armed15)
        let both = try await trip(phone)
        XCTAssertNotNil(both.secondaryMediaFilename, "two photos stored")
        let next = try await trip(phone)
        XCTAssertEqual(next.filesStayOnThisPhone, true)
    }

    /// A control: the Vision reference still, which never uploads, is not counted.
    func testTheVisionReferenceIsNotCounted() async throws {
        let phone = try await allowancePhone()
        let armed16 = await Item265Rig.arm(phone)
        XCTAssertTrue(armed16)
        var slow = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.vision])
        slow.visionReferenceFilename = UUID().uuidString + ".jpg"
        let added = phone.store.add(slow)
        phone.store.saveVisionReference(Data(repeating: 0xD8, count: 5_000), for: added)
        phone.store.drainIOForTesting()
        let next = try await trip(phone)
        XCTAssertNotEqual(next.filesStayOnThisPhone, true)
    }

    /// A late file of an earlier armed session counts against that session, not the one live when it is stored: after a
    /// re-arm, a file of the session before stores the whole allowance, and the new session's next trip is not marked. A
    /// guard (the end look's gpt6.2-astra-18).
    func testALateFileCountsAgainstItsOwnSession() async throws {
        let phone = try await allowancePhone()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        let earlier = phone.store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch]))   // its photo saving
        phone.engine.disarm()
        let rearmed = await Item265Rig.arm(phone)
        XCTAssertTrue(rearmed)
        let late = await phone.store.store(.still(Data(repeating: 0xD8, count: 2_000)), ext: "jpg", attachingTo: earlier,
                                           camera: "front")
        XCTAssertNotNil(late, "the late file stored")
        XCTAssertEqual(phone.engine.filesStayOnThisPhone(session: earlier.armedSession), true,
                       "its own session counts it (the follow-up look's gpt6.2-astra-14)")
        let next = try await trip(phone)
        XCTAssertNotEqual(next.filesStayOnThisPhone, true, "the new session has stored nothing")
    }

    /// A file of a record marked to stay on this iPhone (recorded with backup off) is not counted: Malinois uploads none of
    /// it. A guard (the end look's Gemini 4 Neon mutation 3).
    func testAFileOfARecordMarkedToStayIsNotCounted() async throws {
        let phone = try await allowancePhone()
        let armed = await Item265Rig.arm(phone)
        XCTAssertTrue(armed)
        var stays = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        stays.keptLocal = true
        let added = phone.store.add(stays)
        let stored = await phone.store.store(.still(Data(repeating: 0xD8, count: 2_000)), ext: "jpg", attachingTo: added,
                                             camera: "front")
        XCTAssertNotNil(stored, "its file stored")
        let next = try await trip(phone)
        XCTAssertNotEqual(next.filesStayOnThisPhone, true)
    }

    /// -6: an old caller's copy written back leaves the mark. Red: cleared.
    func testAnOldCallersCopyKeepsTheMark() throws {
        let store = EventStore()
        addTeardownBlock { @MainActor in store.drainIOForTesting() }
        var marked = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        marked.filesStayOnThisPhone = true
        store.add(marked)
        var copy = marked
        copy.filesStayOnThisPhone = nil
        copy.endDate = Date().addingTimeInterval(3)
        store.update(copy)
        XCTAssertEqual(store.events.first?.filesStayOnThisPhone, true)
    }

    /// -6: an event whose row left the log before its upload: the copy the upload has still sends no file. Red: sent.
    func testARowGoneFromTheLogStillSendsNoFile() async throws {
        let phone = try await Item265Rig.phone()
        let event = try markedEvidence(phone, addedToTheLog: false)
        await phone.engine.exfiltrate(event)
        XCTAssertTrue(phone.saves.landed("meta-v2-").contains("meta-v2-" + event.id.uuidString))
        XCTAssertFalse(sent(phone, photoOf: event))
    }

    /// -6: a refused upload's retry and a requeue after a detected deletion still send no marked file. Red: sent.
    func testARetryAndARequeueStillSendNoFile() async throws {
        let phone = try await Item265Rig.phone()
        let event = try markedEvidence(phone)
        phone.saves.answer = { _ in CKError(.quotaExceeded) }
        await phone.engine.exfiltrate(event)
        phone.saves.answer = { _ in nil }
        await phone.engine.exfiltrate(event)   // the retry
        XCTAssertFalse(sent(phone, photoOf: event), "the retry")
        phone.store.requeueForReupload { $0.id == event.id }
        await phone.engine.exfiltrate(event)
        XCTAssertFalse(sent(phone, photoOf: event), "after a requeue")
    }

    // MARK: - The storage cap (-7)

    /// -7: at the storage cap a marked, synced flood photo is never taken for one iCloud has: its discard is marked a loss
    /// at once, and the event's screen says the full capture is gone; a newer file that is only here stays. Red: taken silently.
    func testAMarkedFilesDiscardAtTheStorageCapIsALossAtOnce() async throws {
        let phone = try await Item265Rig.phone()
        var marked = try evidence(phone, bytes: 5_000)
        marked.filesStayOnThisPhone = true
        marked.sustainedCount = 1
        marked.cloudSyncState = .synced
        phone.store.add(marked)
        var newer = try evidence(phone, bytes: 5_000)
        newer.cloudSyncState = .localOnly   // only here too: of the two the older one goes
        phone.store.mediaBudgetForTesting = 6_000
        phone.store.add(newer)
        let reached17 = await Item265Rig.waitUntil(timeout: 3) { Item265Rig.logged(phone, marked)?.mediaFilename == nil }
        XCTAssertTrue(reached17,
                      "the cap took it")
        XCTAssertEqual(Item265Rig.logged(phone, marked)?.mediaDiscarded, true, "a loss, at once")
        XCTAssertNotNil(Item265Rig.logged(phone, newer)?.mediaFilename, "the newer file stays")
        let shown = try shownOnScreen(detail(try XCTUnwrap(Item265Rig.logged(phone, marked)), phone)).shown
        XCTAssertTrue(shown.contains("The storage cap removed the local full capture. No copy is available in iCloud."),
                      "\(shown)")
    }

    /// The storage cap's discard of a marked file reopens its synced record, so the loss reaches iCloud and the other
    /// devices: the record of a marked flood photo goes up again saying so, with no file (the end look's
    /// gpt6.2-astra-5). Red: left synced, the loss never sent.
    func testAMarkedFilesDiscardGoesUpToICloud() async throws {
        let phone = try await Item265Rig.phone()
        var marked = try evidence(phone, bytes: 5_000)
        marked.filesStayOnThisPhone = true
        marked.sustainedCount = 1
        marked.cloudSyncState = .synced
        phone.store.add(marked)
        let sentRecord = Captured()
        let name = "meta-v2-" + marked.id.uuidString
        phone.saves.answer = { record in
            if record.recordID.recordName == name { sentRecord.record = record }
            return nil
        }
        var newer = try evidence(phone, bytes: 5_000)
        newer.cloudSyncState = .localOnly   // only here too: of the two the older one goes
        phone.store.mediaBudgetForTesting = 6_000
        phone.store.add(newer)
        let took = await Item265Rig.waitUntil(timeout: 3) { Item265Rig.logged(phone, marked)?.mediaDiscarded == true }
        XCTAssertTrue(took, "the cap took it, a loss")
        await phone.engine.retryPendingSync()
        let went = await Item265Rig.waitUntil(timeout: 5) { sentRecord.record != nil }
        XCTAssertTrue(went, "its record went up again")
        let copy = try XCTUnwrap(sentRecord.record.flatMap(CloudExfiltrator.event(from:)))
        XCTAssertEqual(copy.mediaDiscarded, true, "with the loss")
        // Its thumbnail is all that ever leaves this iPhone of such a picture (BACKLOG 290, the audit's 178).
        XCTAssertNotNil(sentRecord.record?["thumbnail"] as? CKAsset, "with its thumbnail")
        XCTAssertFalse(sent(phone, photoOf: marked), "and no file")
    }

    /// -7: a marked file is never taken as one iCloud has: at the storage cap, an older marked file whose record went up
    /// stays, and a newer ordinary synced file goes in its place. Red: the marked one went, as a cloud-backed copy.
    func testAMarkedFileIsNotTakenAsACloudBackedCopy() async throws {
        let phone = try await Item265Rig.phone()
        var marked = try evidence(phone, bytes: 5_000)
        marked.filesStayOnThisPhone = true
        marked.cloudSyncState = .synced
        phone.store.add(marked)
        var ordinary = try evidence(phone, bytes: 5_000)
        ordinary.cloudSyncState = .synced
        phone.store.mediaBudgetForTesting = 6_000
        phone.store.add(ordinary)
        let took = await Item265Rig.waitUntil(timeout: 3) { Item265Rig.logged(phone, ordinary)?.mediaFilename == nil }
        XCTAssertTrue(took, "the ordinary synced file went")
        XCTAssertNotNil(Item265Rig.logged(phone, marked)?.mediaFilename, "the marked file stays")
    }

    // MARK: - The screens

    /// A marked event's screen says its full photo or clip was not uploaded and why, where a capture was stored;
    /// not for an event whose capture failed. Red: never said.
    func testAMarkedEventsScreenSaysWhy() async throws {
        let phone = try await Item265Rig.phone()
        let marked = try markedEvidence(phone)
        XCTAssertTrue(try shownOnScreen(detail(marked, phone)).shown.contains(Self.screenLine))
        var failed = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch],
                           captureFailure: CaptureFailureReason.cameraUnavailable.rawValue)
        failed.filesStayOnThisPhone = true
        phone.store.add(failed)
        XCTAssertFalse(try shownOnScreen(detail(failed, phone)).shown.contains(Self.screenLine), "no capture stored")
    }

    /// Another device on 1.15 reads the mark from the record and offers no download, showing its own line, though it reads
    /// the record as synced; a record without the mark offers its download as before. Red: the mark not read, and the
    /// download offered.
    func testAnotherDeviceReadsTheMarkAndOffersNoDownload() async throws {
        let phone = try await Item265Rig.phone()
        var marked = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], primaryCamera: "front")
        marked.mediaFilename = "front.jpg"
        marked.filesStayOnThisPhone = true
        let record = CloudExfiltrator.makeMetaRecord(marked, deviceName: "iPhone Air", thumbnailURL: nil)
        let copy = try XCTUnwrap(CloudExfiltrator.event(from: record), "decoded")
        XCTAssertEqual(copy.filesStayOnThisPhone, true, "the mark read")
        XCTAssertFalse(copy.fullCaptureMayBeInICloud)
        phone.store.merge([copy])
        let shown = try shownOnScreen(detail(copy, phone)).shown
        XCTAssertTrue(shown.contains(Self.otherDeviceLine), "\(shown)")
        XCTAssertFalse(shown.contains(Self.download))
        var plain = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], primaryCamera: "front")
        plain.mediaFilename = "front.jpg"
        let plainCopy = try XCTUnwrap(CloudExfiltrator.event(from: CloudExfiltrator.makeMetaRecord(plain, deviceName: "iPhone Air",
                                                                                                   thumbnailURL: nil)))
        XCTAssertNil(plainCopy.filesStayOnThisPhone, "a record without the mark reads as before")
        phone.store.merge([plainCopy])
        XCTAssertTrue(try shownOnScreen(detail(plainCopy, phone)).shown.contains(Self.download), "a control")
    }

    /// The line that a capture was not uploaded shows only where the record shows a stored capture, either camera's: never
    /// beside a loss, nor for a capture that failed with nothing stored, on this iPhone as on another device (the end
    /// look's gpt6.2-astra-4 and Gemini 4 Neon-2). Red: another device showed it for a failed capture, a capture not yet stored and beside the loss, and this
    /// iPhone beside the loss.
    func testTheLineOnlyForAStoredCaptureAndNeverBesideALossOrAFailure() async throws {
        let phone = try await Item265Rig.phone()
        func copy(_ event: Event) throws -> Event {
            try XCTUnwrap(CloudExfiltrator.event(from: CloudExfiltrator.makeMetaRecord(event, deviceName: "iPhone Air",
                                                                                       thumbnailURL: nil)))
        }
        func shown(_ event: Event) throws -> [String] { try shownOnScreen(detail(event, phone)).shown }
        var failed = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch],
                           captureFailure: CaptureFailureReason.cameraUnavailable.rawValue)
        failed.filesStayOnThisPhone = true
        var early = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])   // its capture not yet stored
        early.filesStayOnThisPhone = true
        var lost = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], primaryCamera: "front")
        lost.filesStayOnThisPhone = true
        lost.mediaDiscarded = true
        for (event, what) in [(failed, "a failed capture"), (early, "a capture not yet stored"), (lost, "a lost capture")] {
            let mirror = try copy(event)
            phone.store.merge([mirror])
            XCTAssertFalse(try shown(mirror).contains(Self.otherDeviceLine), "another device: \(what)")
        }
        XCTAssertTrue(try shown(try copy(lost)).contains(Self.lossLine), "another device: the loss shown")
        var lostHere = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], primaryCamera: "front")
        lostHere.filesStayOnThisPhone = true
        lostHere.mediaDiscarded = true
        phone.store.add(lostHere)
        let here = try shown(try XCTUnwrap(Item265Rig.logged(phone, lostHere)))
        XCTAssertTrue(here.contains(Self.lossLine))
        XCTAssertFalse(here.contains(Self.screenLine), "this iPhone: never beside the loss")
        var second = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])   // the second camera's alone
        second.secondaryCamera = "rear"
        second.secondaryMediaFilename = "rear.jpg"
        second.filesStayOnThisPhone = true
        let secondCopy = try copy(second)
        phone.store.merge([secondCopy])
        XCTAssertTrue(try shown(secondCopy).contains(Self.otherDeviceLine), "the second camera's capture alone")
    }

    /// A stored capture with a capture issue shows the line too, beside the issue's own words, on this iPhone and on
    /// another device: one camera failed and the other stored (in either slot), a clip saved with an issue, a photo taken
    /// again after an interruption; a whole-capture failure, nothing stored, shows none (the follow-up look's Gemini 4
    /// Neon-1 and gpt6.2-astra-2; the second follow-up look's astra-2 and -3). Red at f7cc0694: hidden beside each issue.
    func testTheLineBesideACaptureIssueOfAStoredCapture() async throws {
        let phone = try await Item265Rig.phone()
        func shown(_ event: Event) throws -> [String] { try shownOnScreen(detail(event, phone)).shown }
        func copy(_ event: Event) throws -> Event {
            try XCTUnwrap(CloudExfiltrator.event(from: CloudExfiltrator.makeMetaRecord(event, deviceName: "iPhone Air",
                                                                                       thumbnailURL: nil)))
        }
        func marked(_ camera: String?, _ file: String?, _ issue: (inout Event) -> Void) -> Event {
            var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], primaryCamera: camera)
            event.mediaFilename = file
            event.filesStayOnThisPhone = true
            issue(&event)
            return event
        }
        let cases: [(String, () -> Event)] = [
            ("one camera failed, the other stored", {
                marked("rear", "rear.jpg") { $0.captureFailuresByCamera = ["front": CaptureFailureReason.captureFailed.rawValue] }
            }),
            ("a clip saved with an issue", { marked("front", "front.mov") { $0.recordCaptureIssue(.clipPartial, camera: "front") } }),
            ("a photo taken again after an interruption", {
                marked("front", "front.jpg") { $0.captureFailure = CaptureFailureReason.interruptedInBackground.rawValue }
            }),
            ("the rear capture in the second slot beside the front's failure", {
                marked(nil, nil) {
                    $0.secondaryCamera = "rear"
                    $0.secondaryMediaFilename = "rear.jpg"
                    $0.captureFailuresByCamera = ["front": CaptureFailureReason.captureFailed.rawValue]
                }
            }),
        ]
        for (what, build) in cases {
            let here = phone.store.add(build())
            let shownHere = try shown(here)
            XCTAssertFalse(here.captureFailureMessages.isEmpty, "\(what): a capture message")
            XCTAssertTrue(here.captureFailureMessages.allSatisfy(shownHere.contains), "this iPhone: \(what)'s message shown")
            XCTAssertTrue(shownHere.contains(Self.screenLine), "this iPhone: \(what)")
            let mirror = try copy(build())
            phone.store.merge([mirror])
            let shownThere = try shown(mirror)
            XCTAssertTrue(mirror.captureFailureMessages.allSatisfy(shownThere.contains), "another device: \(what)'s message shown")
            XCTAssertTrue(shownThere.contains(Self.otherDeviceLine), "another device: \(what)")
        }
        let failed = marked(nil, nil) { $0.captureFailure = CaptureFailureReason.cameraUnavailable.rawValue }
        XCTAssertFalse(try shown(phone.store.add(failed)).contains(Self.screenLine), "a whole-capture failure: none")
        let failedCopy = try copy(marked(nil, nil) { $0.captureFailure = CaptureFailureReason.cameraUnavailable.rawValue })
        phone.store.merge([failedCopy])
        XCTAssertFalse(try shown(failedCopy).contains(Self.otherDeviceLine), "nor on another device")
    }

    /// A marked record with a stored file and no camera's name shows the line on this iPhone: the file alone shows a
    /// stored capture. A guard (the second follow-up look's Gemini 4 Neon-1).
    func testARecordWithAFileAndNoCameraNameShowsTheLine() async throws {
        let phone = try await Item265Rig.phone()
        var event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch])
        event.mediaFilename = "front.jpg"
        event.filesStayOnThisPhone = true
        let added = phone.store.add(event)
        XCTAssertTrue(try shownOnScreen(detail(added, phone)).shown.contains(Self.screenLine))
    }

    /// An ordinary marked photo, not a flood's, that the storage cap takes goes up again with the loss. A guard (the
    /// follow-up look's gpt6.2-astra-6: the reopening limited to flood photos).
    func testAnOrdinaryMarkedPhotosDiscardGoesUpToICloud() async throws {
        let phone = try await Item265Rig.phone()
        var marked = try evidence(phone, bytes: 5_000)
        marked.filesStayOnThisPhone = true
        marked.cloudSyncState = .synced
        let sentRecord = Captured()
        let name = "meta-v2-" + marked.id.uuidString
        phone.saves.answer = { record in
            if record.recordID.recordName == name { sentRecord.record = record }
            return nil
        }
        phone.store.mediaBudgetForTesting = 4_000   // its file alone is over: the storage cap's last pass takes it
        phone.store.add(marked)
        let took = await Item265Rig.waitUntil(timeout: 3) { Item265Rig.logged(phone, marked)?.mediaDiscarded == true }
        XCTAssertTrue(took, "the cap took it, a loss")
        await phone.engine.retryPendingSync()
        let went = await Item265Rig.waitUntil(timeout: 5) { sentRecord.record != nil }
        XCTAssertTrue(went, "its record went up again")
        XCTAssertEqual(try XCTUnwrap(sentRecord.record.flatMap(CloudExfiltrator.event(from:))).mediaDiscarded, true)
    }

    /// A marked record that is not synced (here local only) stays as it is when the storage cap takes its file: only a
    /// synced one goes up again. A guard (the follow-up look's Gemini 4 Neon mutation 5).
    func testAMarkedRecordThatIsNotSyncedIsNotReopenedByADiscard() async throws {
        let phone = try await Item265Rig.phone()
        var marked = try evidence(phone, bytes: 5_000)
        marked.filesStayOnThisPhone = true
        marked.cloudSyncState = .localOnly
        phone.store.mediaBudgetForTesting = 4_000
        phone.store.add(marked)
        let took = await Item265Rig.waitUntil(timeout: 3) { Item265Rig.logged(phone, marked)?.mediaDiscarded == true }
        XCTAssertTrue(took, "the cap took it, a loss")
        XCTAssertEqual(Item265Rig.logged(phone, marked)?.cloudSyncState, .localOnly)
    }

    // MARK: - Helpers

    @MainActor
    private final class Captured { var record: CKRecord? }

    /// A Pro phone verified for "account-a", backup on, armed with Touch and the camera at once: each trip a front photo
    /// (and a rear one with `both`) of 1,000 bytes, the allowance 2,000 bytes unless `allowance` says otherwise (nil: the app's own).
    private func allowancePhone(both: Bool = false, allowance: Int64? = 2_000) async throws -> Item265Phone {
        let phone = try await Item265Rig.phone(configure: { settings in
            settings.gracePeriodSeconds = 0
            settings.enabledSensors = [.touch, .camera]
            settings.captureMode = .photo
            settings.cameraPosition = both ? .both : .front
            settings.cameraReadiness = .instant
            settings.responseMode = .stealth
        })
        phone.camera.stillData = Data(repeating: 0xD8, count: 1_000)
        phone.camera.supportsMultiCam = both
        if let allowance { phone.engine.uploadAllowanceBytes = allowance }
        return phone
    }

    /// A touch trip: its event, once its photo is stored and, unless told not to, its upload ended.
    private func trip(_ phone: Item265Phone, waitForItsUpload: Bool = true) async throws -> Event {
        let before = Set(phone.store.events.map(\.id))
        phone.engine.reportTouch()
        var found: Event?
        let stored = await Item265Rig.waitUntil(timeout: 5) {
            found = phone.store.events.first { !before.contains($0.id) && $0.triggeredSensors.contains(.touch) }
            return found?.mediaFilename != nil && phone.engine.state == .armed
        }
        XCTAssertTrue(stored, "the trip's photo stored")
        let event = try XCTUnwrap(found)
        if waitForItsUpload {
            let reached18 = await Item265Rig.waitUntil(timeout: 5) { Item265Rig.logged(phone, event)?.cloudSyncState == .synced }
            XCTAssertTrue(reached18,
                          "its upload ended")
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        return try XCTUnwrap(Item265Rig.logged(phone, event))
    }

    /// Whether the uploader asked iCloud to save a full photo or clip of `event`.
    private func sent(_ phone: Item265Phone, photoOf event: Event) -> Bool {
        phone.saves.attempted("photo-").contains { $0.hasSuffix(event.id.uuidString) }
    }

    private func allowanceEntries(_ phone: Item265Phone) -> [Event] {
        phone.store.events.filter { $0.stateChange == Event.uploadAllowanceReachedKind }
    }

    /// An evidence event with a front photo of `bytes` bytes, bound to the phone's account, not yet in the log.
    private func evidence(_ phone: Item265Phone, bytes: Int = 4_096) throws -> Event {
        let folder = phone.store.mediaDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "item265-front-\(UUID().uuidString).jpg"
        try Data(repeating: 0xD8, count: bytes).write(to: folder.appendingPathComponent(name))
        let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: [.touch], mediaFilename: name,
                          thumbnailData: Data([0xFF, 0xD8, 0xFF, 0xD9]), primaryCamera: "front", cloudSyncState: .pending)
        phone.enrollment.registerLocalEvent(event)
        return event
    }

    /// A marked event, as one built past the allowance, in the log unless told otherwise.
    private func markedEvidence(_ phone: Item265Phone, addedToTheLog: Bool = true) throws -> Event {
        var event = try evidence(phone)
        event.filesStayOnThisPhone = true
        return addedToTheLog ? phone.store.add(event) : event
    }

    private func detail(_ event: Event, _ phone: Item265Phone) -> some View {
        NavigationStack { EventDetailView(event: event) }
            .environmentObject(phone.store)
            .environmentObject(phone.engine)
    }
}
