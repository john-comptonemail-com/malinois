//
//  Item265RefusedFileTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3, part 1 (A6; the design's -7, -8, -25, -28, -33, -38, -46): a photo or clip that iCloud refused
//  after the event's record landed. Its error was dropped: the upload ended `.pending`, the event read "Syncing…" for
//  good and Home said nothing. Now a refusal of the file (a full iCloud, a size limit, a rejected request, a permission
//  failure, the encrypted-data reset) makes the upload `.localOnly` as a refusal of the file, never the record's: Home
//  and the arm check show today's general line, never the full-iCloud line, from a list of refused events of its own
//  (RULED 28 C), which only the event's own upload in full or its leaving the log clears. The next upload sends no file
//  whose receipt the log's copy holds. Written before the change, red at that commit (against compile-only stubs);
//  the tests named as controls pass on both sides. The end look's -2 (a later retry that meets no refusal stays "Local
//  only") came with its fix, red before it, with a control; its -16 (the thumbnail sent again) passes on both sides.
//

import CloudKit
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item265RefusedFileTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Refused")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private typealias Rig = Item265Rig

    /// The five refusals of a file, as iCloud gives them.
    private static let refusals: [(String, CKError.Code)] = [("a full iCloud", .quotaExceeded),
                                                             ("a size limit", .limitExceeded),
                                                             ("a rejected request", .serverRejectedRequest),
                                                             ("a permission failure", .permissionFailure),
                                                             ("the encrypted-data reset", .zoneNotFound)]

    /// Every photo of the phone's uploads refused with `code`; everything else lands.
    private func refusePhotos(_ phone: Item265Phone, _ code: CKError.Code) {
        phone.saves.answer = { $0.recordID.recordName.hasPrefix("photo-") ? CKError(code) : nil }
    }

    /// Every record of `event` refused for a full iCloud; everything else lands.
    private func refuseRecords(of event: Event, _ phone: Item265Phone) {
        let previous = phone.saves.answer
        phone.saves.answer = { record in
            record.recordID.recordName.hasSuffix(event.id.uuidString) ? CKError(.quotaExceeded) : previous(record)
        }
    }

    private func home(_ phone: Item265Phone) throws -> [String] {
        try shownOnScreen(HomeView()
            .environmentObject(phone.engine)
            .environmentObject(phone.settings)
            .environmentObject(phone.cloud)
            .environmentObject(phone.store)).shown
    }

    // MARK: - The rule (pure)

    /// The five refusals of a file are named, through a partial failure too; no other failure is.
    func testThePureRuleNamesTheFiveRefusalsAndNoOtherFailure() {
        for (name, code) in Self.refusals + [("the zone deleted by the owner", .userDeletedZone)] {
            XCTAssertTrue(CloudExfiltrator.failureIsFileRefusal(CKError(code)), name)
        }
        let partial = CKError(.partialFailure, userInfo: [CKPartialErrorsByItemIDKey: [
            CKRecord.ID(recordName: "photo-rear-v2-x"): CKError(.quotaExceeded)]])
        XCTAssertTrue(CloudExfiltrator.failureIsFileRefusal(partial), "a full iCloud inside a partial failure")
        let others: [CKError.Code] = [.networkFailure, .networkUnavailable, .serverResponseLost, .requestRateLimited,
                                      .serviceUnavailable, .zoneBusy, .internalError, .notAuthenticated, .assetFileNotFound,
                                      .assetFileModified, .operationCancelled]
        for code in others {
            XCTAssertFalse(CloudExfiltrator.failureIsFileRefusal(CKError(code)), "\(code.rawValue)")
        }
        XCTAssertFalse(CloudExfiltrator.failureIsFileRefusal(NSError(domain: "other", code: 1)))
    }

    // MARK: - What the owner sees

    /// Each of the five refusals of a photo after its record landed: Home and the arm check show the general line, never
    /// the full-iCloud line, and the event shows "Local only". Red: the upload ended `.pending`, and nothing showed.
    func testEachOfTheFiveRefusalsShowsTheGeneralLineAndLocalOnly() async throws {
        for (name, code) in Self.refusals {
            let phone = try await Rig.phone()
            let event = try Rig.evidence(phone)
            refusePhotos(phone, code)
            await phone.engine.exfiltrate(event)
            XCTAssertEqual(phone.saves.landed("meta-v2-"), ["meta-v2-" + event.id.uuidString], "\(name): the record landed")
            XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .localOnly, "\(name): Local only")
            XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "\(name): the general line")
            let check = Rig.armCheck(phone)
            XCTAssertTrue(check.contains(HomeView.uploadRefusedNotice), "\(name): \(check)")
            XCTAssertFalse(check.contains(ArmCheck.iCloudFullLine), "\(name): never the full-iCloud line")
            XCTAssertFalse(phone.engine.alertActive, "\(name): never loud")
        }
    }

    /// Someone resets iCloud's protected data, which deletes every copy there. Whatever is sent next meets it first: an incident's record,
    /// its photo, a status entry or the alert behind a disarm. Each notes it, so that the deleted copies are sent again; one that
    /// didn't would leave them "synced" on this iPhone alone until something else is sent (BACKLOG 290, the audit's 180).
    func testEverySaveThatMeetsAResetNotesIt() async throws {
        let enrollment = try await Rig.verifiedEnrollment()
        let saves = Item265Saves()
        let cloud = Rig.cloud(enrollment: enrollment, saves: saves, checks: Item265Checks())
        let photo = FileManager.default.temporaryDirectory.appendingPathComponent("item290-\(UUID().uuidString).jpg")
        try Data(repeating: 0xD8, count: 16).write(to: photo)
        addTeardownBlock { try? FileManager.default.removeItem(at: photo) }
        let sends: [(what: String, refused: String, kind: String?)] = [
            ("an incident's record", "meta-", nil), ("its photo", "photo-", nil),
            ("a status entry", "state-", "armed"), ("a disarm's alert", "disarm-", "disarmed")
        ]
        for (what, refused, kind) in sends {
            let event = Event(startDate: Date(), endDate: Date(), triggeredSensors: kind == nil ? [.touch] : [], stateChange: kind)
            enrollment.registerLocalEvent(event)
            saves.answer = { $0.recordID.recordName.hasPrefix(refused) ? CKError(.zoneNotFound) : nil }
            if kind == nil {
                _ = await cloud.exfiltrate(event, fullMediaURL: refused == "photo-" ? photo : nil)
            } else {
                await cloud.pushStateChange(event)
            }
            XCTAssertEqual(saves.attempted(refused).count, 1, "a control: \(what) was sent")
            XCTAssertTrue(cloud.encryptedDataResetDetected, what)
            cloud.acknowledgeEncryptedDataReset()   // what sends the copies again does so once it has noted them
            saves.reset()
        }
    }

    /// A full iCloud's refusal of a photo, on the real Home: the general line, not the full-iCloud line, whose "your
    /// other devices aren't alerted" would not be true (the record's creation alerted them).
    func testHomeShowsTheGeneralLineForAFullICloudsRefusalOfAPhoto() async throws {
        let phone = try await Rig.phone()
        let event = try Rig.evidence(phone)
        refusePhotos(phone, .quotaExceeded)
        await phone.engine.exfiltrate(event)
        let shown = try home(phone)
        XCTAssertTrue(shown.contains(HomeView.uploadRefusedNotice), "\(shown)")
        XCTAssertFalse(shown.contains(ArmCheck.iCloudFullLine), "\(shown)")
    }

    // MARK: - What clears it (RULED 28 C)

    /// A landed status entry, a test alert, another event's upload in full, a camera-less record and the ARM tap's check
    /// clear nothing in the list: the general line stays. Red: nothing was noted to begin with.
    func testOnlyItsOwnUploadClearsIt() async throws {
        let phone = try await Rig.phone()
        let event = try Rig.evidence(phone)
        refusePhotos(phone, .quotaExceeded)
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice)
        let refused = Rig.photoName(event, camera: "rear")
        phone.saves.answer = { $0.recordID.recordName == refused ? CKError(.quotaExceeded) : nil }   // the others land
        await phone.engine.exfiltrate(Rig.statusEntry(phone, "motionStalled"))
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "a landed status entry clears nothing")
        await phone.engine.sendTestAlert()
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "a landed test clears nothing")
        await phone.engine.exfiltrate(try Rig.evidence(phone, cameras: ["front"]))
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "another event's upload in full")
        await phone.engine.exfiltrate(try Rig.evidence(phone, cameras: []))
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "a camera-less record")
        phone.engine.beginArming()
        await Rig.waitUntil(timeout: 3) { !phone.checks.deleted.isEmpty }   // the check landed, then its record went
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "a landed check clears nothing")
        phone.engine.cancelArming()
        phone.saves.answer = { _ in nil }
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .synced)
        XCTAssertNil(phone.engine.uploadRefusalLine, "its own upload in full clears it")
    }

    /// An upload begun before a newer refusal still joins the list, and leaves the slot as it is: the newer full
    /// iCloud's line shows first, and the general line once a landed status entry clears it. Red: at the slot's clearing
    /// nothing was left to show.
    func testAnUploadBegunBeforeANewerRefusalStillJoinsTheList() async throws {
        let phone = try await Rig.phone()
        let event = try Rig.evidence(phone)
        let gate = Item265Gate()
        phone.saves.gate = { $0.recordID.recordName.hasPrefix("photo-") ? gate : nil }
        refusePhotos(phone, .serverRejectedRequest)
        let upload = Task { await phone.engine.exfiltrate(event) }
        let held = await Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the photo's save is held")
        let other = try Rig.evidence(phone, cameras: [])
        refuseRecords(of: other, phone)
        await phone.engine.exfiltrate(other)   // a newer refusal: a full iCloud's
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine)
        gate.open()
        _ = await upload.value
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "the slot is as it was")
        await phone.engine.exfiltrate(Rig.statusEntry(phone, "motionStalled"))
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "the list held the photo's refusal")
    }

    /// Both orders with a full iCloud's refusal in the slot, the photo's first: the general line; a record's quota
    /// refusal: the full-iCloud line; a landed status entry: the general line again. Red: the photo noted nothing.
    func testThePhotoFirstThenARecordsFullICloudThenALandedStatusEntry() async throws {
        let phone = try await Rig.phone()
        let event = try Rig.evidence(phone)
        refusePhotos(phone, .quotaExceeded)
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice)
        let other = try Rig.evidence(phone, cameras: [])
        refuseRecords(of: other, phone)
        await phone.engine.exfiltrate(other)
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "a full iCloud's line shows first")
        XCTAssertTrue(Rig.armCheck(phone).contains(ArmCheck.iCloudFullLine))
        await phone.engine.exfiltrate(Rig.statusEntry(phone, "motionStalled"))
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "the general line once it clears")
        XCTAssertTrue(Rig.armCheck(phone).contains(HomeView.uploadRefusedNotice))
    }

    /// The other order: a record's quota refusal first (the full-iCloud line), then the photo's (the full-iCloud line
    /// stays), then the slot cleared (the general line). Red: at the slot's clearing nothing was left to show.
    func testARecordsFullICloudFirstThenThePhotoThenTheSlotCleared() async throws {
        let phone = try await Rig.phone()
        let other = try Rig.evidence(phone, cameras: [])
        refuseRecords(of: other, phone)
        await phone.engine.exfiltrate(other)
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine)
        let event = try Rig.evidence(phone)
        refusePhotos(phone, .quotaExceeded)
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "the full-iCloud line stays")
        phone.saves.answer = { $0.recordID.recordName.hasPrefix("photo-") ? CKError(.quotaExceeded) : nil }
        await phone.engine.exfiltrate(Rig.statusEntry(phone, "motionStalled"))
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "then the general line")
    }

    /// The two arm-check lines the full-iCloud line hides stay hidden only for the slot's full iCloud: with the photo's
    /// refusal alone and no network, the network's line shows. Red: nothing was noted, so no refusal line either.
    func testThePhotosRefusalHidesNoNetworkLine() async throws {
        let phone = try await Rig.phone()
        let event = try Rig.evidence(phone)
        refusePhotos(phone, .quotaExceeded)
        await phone.engine.exfiltrate(event)
        phone.engine.simulateConnectivityForTesting(online: false)
        let check = Rig.armCheck(phone)
        XCTAssertTrue(check.contains(HomeView.uploadRefusedNotice), "\(check)")
        XCTAssertTrue(check.contains(ArmCheck.noNetworkUploadsLine), "\(check)")
    }

    /// After a relaunch nothing shows until a retry of the upload is refused: the relaunch's own sweep is that retry, its
    /// photo held here at its save and refused. Red: nothing showed before the relaunch. (Corrected with the fix: the
    /// relaunched phone's sweep, which the red commit's test let land the photo before refusing anything, now meets the
    /// refusal and the hold from the start.)
    func testAfterARelaunchNothingShowsUntilARetryIsRefused() async throws {
        let phone = try await Rig.phone()
        let event = try Rig.evidence(phone)
        refusePhotos(phone, .quotaExceeded)
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice)
        phone.store.drainIOForTesting()
        let gate = Item265Gate()
        let relaunched = try await Rig.phone(enrollment: phone.enrollment, answering: { saves in
            saves.gate = { $0.recordID.recordName.hasPrefix("photo-") ? gate : nil }
            saves.answer = { $0.recordID.recordName.hasPrefix("photo-") ? CKError(.quotaExceeded) : nil }
        })
        let read = await Rig.waitUntil(timeout: 3) { Rig.logged(relaunched, event) != nil }
        XCTAssertTrue(read, "the relaunched phone read the log")
        XCTAssertEqual(Rig.logged(relaunched, event)?.cloudSyncState, .localOnly, "still Local only")
        XCTAssertNil(relaunched.engine.uploadRefusalLine, "the list is forgotten")
        let held = await Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(held, "the relaunch's sweep retried the photo")
        XCTAssertNil(relaunched.engine.uploadRefusalLine, "nothing shows while the retry has no answer")
        gate.open()
        let shown = await Rig.waitUntil(timeout: 3) { relaunched.engine.uploadRefusalLine == HomeView.uploadRefusedNotice }
        XCTAssertTrue(shown, "the retry's refusal shows it again")
    }

    // MARK: - A later retry that meets no refusal (the end look's -2)

    /// A later retry of the refused file that lands nothing new and meets no refusal leaves the event "Local only" with
    /// the general line: its record lands again and its file fails on the network (as a save past its deadline does) or
    /// is throttled. While the event is on the list its file is still owed, and SECURITY.md says the event shows "Local
    /// only" until its own upload goes through in full. Red: the retry's `.pending` replaced "Local only", and the event
    /// read "Syncing…" again while the notice still showed.
    func testALaterRetryThatMeetsNoRefusalLeavesItLocalOnly() async throws {
        let cases: [(String, CKError.Code)] = [("a network failure, as at a save's deadline", .networkFailure),
                                               ("a throttle", .requestRateLimited)]
        for (name, code) in cases {
            let phone = try await Rig.phone()
            let event = try Rig.evidence(phone)
            refusePhotos(phone, .quotaExceeded)
            await phone.engine.exfiltrate(event)
            XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .localOnly, "\(name): refused first")
            phone.saves.reset()
            refusePhotos(phone, code)
            await phone.engine.exfiltrate(event)
            XCTAssertEqual(phone.saves.landed("meta-v2-"), ["meta-v2-" + event.id.uuidString], "\(name): the record landed again")
            XCTAssertTrue(phone.saves.attempted("photo-").contains(Rig.photoName(event, camera: "rear")), "\(name): the file tried")
            XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .localOnly, "\(name): still Local only")
            XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice, "\(name): the general line stays")
            XCTAssertFalse(phone.engine.alertActive, "\(name): never loud")
        }
    }

    /// Control: after a relaunch the list is forgotten (the design's limit), so a retry whose file fails on the network
    /// reads "Syncing…", as before the change: only the list keeps an event "Local only".
    func testControlAfterARelaunchARetryFailingOnTheNetworkReadsSyncing() async throws {
        let phone = try await Rig.phone()
        let event = try Rig.evidence(phone)
        refusePhotos(phone, .quotaExceeded)
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .localOnly)
        phone.store.drainIOForTesting()
        let relaunched = try await Rig.phone(enrollment: phone.enrollment, answering: { saves in
            saves.answer = { $0.recordID.recordName.hasPrefix("photo-") ? CKError(.networkFailure) : nil }
        })
        let retried = await Rig.waitUntil(timeout: 8) {
            !relaunched.saves.attempted("photo-").isEmpty && Rig.logged(relaunched, event)?.cloudSyncState == .pending
        }
        XCTAssertTrue(retried, "the relaunch's sweep retried the file: \(String(describing: Rig.logged(relaunched, event)?.cloudSyncState))")
        XCTAssertNil(relaunched.engine.uploadRefusalLine, "nothing refused since the relaunch")
    }

    // MARK: - Both cameras, and what is sent again (-33)

    /// Both cameras, in both orders, one file landed and one refused: the next upload sends the record, its thumbnail
    /// with it (the end look's -16), and the refused file only, the landed file's receipt staying. Red: the upload ended
    /// `.pending` and the next sent both files.
    func testBothCamerasTheNextUploadSendsTheRefusedFileOnly() async throws {
        for cameras in [["front", "rear"], ["rear", "front"]] {
            for refusedIndex in [0, 1] {
                let label = "\(cameras), the \(refusedIndex == 0 ? "first" : "second") refused"
                let phone = try await Rig.phone()
                let event = try Rig.evidence(phone, cameras: cameras, thumbnail: Data(repeating: 0xD8, count: 512))
                let refused = Rig.photoName(event, camera: cameras[refusedIndex])
                let landed = Rig.photoName(event, camera: cameras[1 - refusedIndex])
                phone.saves.answer = { $0.recordID.recordName == refused ? CKError(.quotaExceeded) : nil }
                await phone.engine.exfiltrate(event)
                XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .localOnly, label)
                XCTAssertEqual(Rig.logged(phone, event)?.uploadedMedia, [cameras[1 - refusedIndex]], label)
                phone.saves.reset()
                var thumbnailsSent: [Bool] = []   // per save of the record, whether it carried the thumbnail
                phone.saves.answer = { record in
                    if record.recordID.recordName.hasPrefix("meta-v2-") { thumbnailsSent.append(record["thumbnail"] is CKAsset) }
                    return nil
                }
                await phone.engine.exfiltrate(event)
                XCTAssertEqual(phone.saves.attempted("meta-v2-"), ["meta-v2-" + event.id.uuidString], "\(label): the record")
                XCTAssertEqual(thumbnailsSent, [true], "\(label): its thumbnail sent again with it")
                XCTAssertEqual(phone.saves.attempted("photo-"), [refused], "\(label): the refused file only")
                XCTAssertFalse(phone.saves.attempted("photo-").contains(landed), label)
                XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .synced, label)
                XCTAssertEqual(Set(Rig.logged(phone, event)?.uploadedMedia ?? []), Set(cameras), "\(label): both receipts")
                XCTAssertNil(phone.engine.uploadRefusalLine, label)
            }
        }
    }

    /// Control: after a reset voids the receipts, both files go again.
    func testControlAfterAResetBothFilesGoAgain() async throws {
        let phone = try await Rig.phone()
        let event = try Rig.evidence(phone, cameras: ["front", "rear"])
        let refused = Rig.photoName(event, camera: "rear")
        phone.saves.answer = { $0.recordID.recordName == refused ? CKError(.quotaExceeded) : nil }
        await phone.engine.exfiltrate(event)
        _ = phone.store.requeueAllForReupload()
        phone.saves.reset()
        phone.saves.answer = { _ in nil }
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(Set(phone.saves.attempted("photo-")),
                       [Rig.photoName(event, camera: "front"), Rig.photoName(event, camera: "rear")], "both files go")
    }

    /// One of two photos is in iCloud, and the other was refused. Then iCloud's copies are deleted, which the ordinary check finds by the other entries. What was noted of the
    /// first photo is over with them, whether the event still waits or a retry has sent the rest just before, as at each start. So both photos go up, and the size limit takes
    /// none that is only here. Red: the first photo was never sent again, the event read as synced, and the limit took it.
    func testAfterICloudsCopiesWereDeletedAPartlySentEventGoesUpWhole() async throws {
        for cameras in [["front", "rear"], ["rear", "front"]] {
            for isRetriedFirst in [false, true] {
                let label = "\(cameras), a retry first: \(isRetriedFirst)", phone = try await Rig.phone()
                await Rig.launchReadIsOver(phone)
                for minutes in 1...3 {
                    phone.store.setSyncState(.synced, for: try Rig.evidence(phone, cameras: [], at: Date().addingTimeInterval(-60 * Double(minutes))).id)
                }
                let event = try Rig.evidence(phone, cameras: cameras), photos = cameras.map { Rig.photoName(event, camera: $0) }
                phone.saves.answer = { $0.recordID.recordName == photos[1] ? CKError(.quotaExceeded) : nil }
                await phone.engine.exfiltrate(event)
                XCTAssertEqual(Rig.logged(phone, event)?.uploadedMedia, [cameras[0]], "\(label): one is there - a control")

                phone.saves.reset()   // the copies are deleted: only what lands from now on is there
                phone.saves.answer = { _ in nil }
                phone.engine.cloudAccountForTesting = "account-a"
                phone.engine.cloudPresenceForTesting = { names in Set(names).intersection(phone.saves.landed) }
                if isRetriedFirst {
                    await phone.engine.exfiltrate(try XCTUnwrap(Rig.logged(phone, event)))
                    XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .synced, "\(label): a control")
                }
                await phone.engine.checkCloudCopies()
                await Rig.waitUntil(timeout: 3) {
                    !phone.engine.pendingSweepActive && Set(photos).isSubset(of: phone.saves.landed) && Rig.logged(phone, event)?.cloudSyncState == .synced
                }
                XCTAssertEqual(Set(phone.saves.landed("photo-")), Set(photos), "\(label): both photos are in iCloud")

                phone.store.mediaBudgetForTesting = 10
                try Rig.evidence(phone, cameras: [])
                let isTaken = await Rig.waitUntil(timeout: 3) { Rig.logged(phone, event)?.storedCameraNames == [] }
                XCTAssertTrue(isTaken, "\(label): the limit takes both - a control")
                XCTAssertNil(Rig.logged(phone, event)?.mediaDiscardUnchecked, "\(label): as an event that iCloud has")
            }
        }
    }

    /// An event and its photo are in iCloud, whose copies are then deleted. The right PIN marks the event, and that goes up alone: iCloud has its record again,
    /// without the photo. A check that finds the deletion by the others sends the photo too. Red: the record was there, so the photo was never sent again.
    func testAfterICloudsCopiesWereDeletedAnEventThatAMarkBroughtBackGoesUpWhole() async throws {
        let phone = try await Rig.phone()
        await Rig.launchReadIsOver(phone)
        for minutes in 1...3 {
            phone.store.setSyncState(.synced, for: try Rig.evidence(phone, cameras: [], at: Date().addingTimeInterval(-60 * Double(minutes))).id)
        }
        let event = try Rig.evidence(phone, cameras: ["front"]), photo = Rig.photoName(event, camera: "front")
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(phone.saves.landed("photo-"), [photo], "it is there - a control")

        phone.saves.reset()   // the copies are deleted: only what lands from now on is there
        phone.engine.cloudCoordinator.reopenUntilItsFactLands(event.id)
        phone.store.markOwnerAttributed([event.id])
        phone.engine.reExfiltrateOwnerAttributed([event.id])
        await Rig.waitUntil(timeout: 3) { Rig.logged(phone, event)?.cloudSyncState == .synced }
        XCTAssertEqual(phone.saves.landed, ["meta-v2-" + event.id.uuidString], "its mark alone - a control")
        phone.engine.cloudAccountForTesting = "account-a"
        phone.engine.cloudPresenceForTesting = { names in Set(names).intersection(phone.saves.landed) }
        await phone.engine.checkCloudCopies()
        await Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive && phone.saves.landed.contains(photo) }
        XCTAssertEqual(phone.saves.landed("photo-"), [photo], "its photo is in iCloud again")
        XCTAssertEqual(Rig.logged(phone, event)?.ownerAttributed, true, "with its mark")
    }

    /// Three events that iCloud had, one with its photo, which has gone up in full in this run; then iCloud's copies are deleted.
    private func afterADeletion() async throws -> (phone: Item265Phone, event: Event, photo: String) {
        let phone = try await Rig.phone()
        await Rig.launchReadIsOver(phone)
        for minutes in 1...3 {
            phone.store.setSyncState(.synced, for: try Rig.evidence(phone, cameras: [], at: Date().addingTimeInterval(-60 * Double(minutes))).id)
        }
        let event = try Rig.evidence(phone, cameras: ["front"]), photo = Rig.photoName(event, camera: "front")
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(phone.saves.landed("photo-"), [photo], "it is there - a control")
        phone.saves.reset()   // only what lands from now on is there
        phone.engine.cloudAccountForTesting = "account-a"
        phone.engine.cloudPresenceForTesting = { names in Set(names).intersection(phone.saves.landed) }
        return (phone, event, photo)
    }

    /// A long handling ends, and its count is sent once more though it hasn't grown: nothing was saved, so the row stood as synced all the while. iCloud has the record
    /// again, without the photo. A check that finds the deletion by the others sends the photo too. Red: it was never sent again.
    func testAfterICloudsCopiesWereDeletedARecordThatWasSentAloneGoesUpWhole() async throws {
        let (phone, event, photo) = try await afterADeletion()
        phone.engine.pushFactIfCloud(try XCTUnwrap(Rig.logged(phone, event)))   // as the handling's quiet timer does
        await Rig.waitUntil(timeout: 3) { !phone.saves.landed.isEmpty }
        XCTAssertEqual(phone.saves.landed, ["meta-v2-" + event.id.uuidString], "the record alone - a control")
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .synced, "synced all the while - a control")
        await phone.engine.checkCloudCopies()
        await Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive && phone.saves.landed.contains(photo) }
        XCTAssertEqual(phone.saves.landed("photo-"), [photo], "its photo is in iCloud again")
    }

    /// The right PIN's mark has sent the record alone; then a check that finds the deletion waits for iCloud's answer, and meanwhile another recovery sends the event
    /// whole. What the check comes back with is older than that: the new receipt stands, and the photo doesn't go a second time. Red: the check took the receipt back.
    func testAnOldAnswerTakesNoNewReceiptBack() async throws {
        let (phone, event, photo) = try await afterADeletion(), gate = Item265Gate()
        phone.engine.cloudCoordinator.reopenUntilItsFactLands(event.id)
        phone.store.markOwnerAttributed([event.id])
        phone.engine.reExfiltrateOwnerAttributed([event.id])
        await Rig.waitUntil(timeout: 3) { Rig.logged(phone, event)?.cloudSyncState == .synced }
        XCTAssertEqual(phone.saves.landed, ["meta-v2-" + event.id.uuidString], "its mark alone - a control")
        phone.engine.cloudPresenceForTesting = { names in
            guard gate.opened else {
                await gate.wait()
                return []   // of before the other recovery
            }
            return Set(names).intersection(phone.saves.landed)
        }
        let check = Task { await phone.engine.checkCloudCopies() }
        let isHeld = await Rig.waitUntil(timeout: 3) { gate.waiting }
        XCTAssertTrue(isHeld)
        phone.store.requeueForReupload { $0.id == event.id }   // another recovery
        await phone.engine.exfiltrate(try XCTUnwrap(Rig.logged(phone, event)))
        XCTAssertEqual(phone.saves.landed("photo-"), [photo], "whole again - a control")
        gate.open()
        await check.value
        await Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive }
        let now = try XCTUnwrap(Rig.logged(phone, event))
        XCTAssertEqual(now.receiptEpoch, 1, "not voided again")
        XCTAssertEqual(now.uploadedMedia, ["front"], "its new receipt")
        XCTAssertEqual(now.cloudSyncState, .synced)
        XCTAssertEqual(phone.saves.landed("photo-"), [photo], "and no second upload")
        XCTAssertNotNil(phone.engine.cloudResetNotice, "the deletion was found - a control")
    }

    /// The same, but Malinois is closed in between: the next start knows nothing of what the last one sent. It asks for the photos by name, sends the one that is
    /// gone, and tells of the three events that were gone and no more. Red: the event read as synced, with no photo in iCloud.
    func testAfterARestartAnEventWithoutItsPhotoInICloudIsSentWhole() async throws {
        let (before, event, photo) = try await afterADeletion()
        before.engine.pushFactIfCloud(try XCTUnwrap(Rig.logged(before, event)))
        await Rig.waitUntil(timeout: 3) { !before.saves.landed.isEmpty }
        let inICloud = before.saves.landed
        before.store.drainIOForTesting()
        let phone = try await Rig.phone(enrollment: before.enrollment, store: EventStore())
        await Rig.launchReadIsOver(phone)
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .synced, "a control")
        phone.engine.cloudAccountForTesting = "account-a"
        phone.engine.cloudPresenceForTesting = { names in Set(names).intersection(inICloud + phone.saves.landed) }
        await phone.engine.checkCloudCopies()
        await Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive && phone.saves.landed.contains(photo) }
        XCTAssertEqual(phone.saves.landed("photo-"), [photo], "its photo is in iCloud again")
        XCTAssertEqual(phone.engine.cloudResetNotice, MonitoringCloudCoordinator.cloudReuploadNotice(requeued: 3, backupOn: true))
    }

    /// Four events are gone from iCloud. Two newer ones came after that and are there with their photos. What is told are the four. The newer ones go up once more too, since
    /// nothing here says which photos are there after a deletion, and after that no more. (With the change: until then the photos were asked for by name.)
    func testWhatIsThereWithItsPhotoIsNotTold() async throws {
        let (phone, _, photo) = try await afterADeletion()
        let newer = try (0..<2).map { _ in try Rig.evidence(phone, cameras: ["front"]) }
        for one in newer { await phone.engine.exfiltrate(one) }
        let photos = newer.map { Rig.photoName($0, camera: "front") }
        XCTAssertEqual(phone.saves.landed("photo-").sorted(), photos.sorted(), "a control: theirs")
        for _ in 1...3 {
            await phone.engine.checkCloudCopies()
            await Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive && phone.saves.landed.contains(photo) }
        }
        XCTAssertEqual(phone.engine.cloudResetNotice, MonitoringCloudCoordinator.cloudReuploadNotice(requeued: 4, backupOn: true))
        XCTAssertEqual(phone.saves.attempted("photo-").sorted(), (photos + photos + [photo]).sorted())
    }

    /// Two events, one of them 400 days old, are in iCloud with their photos. The copies are deleted, and then the record of each is sent alone. The clean-up in iCloud may
    /// have deleted the old one's photo by its period of six months: it is not sent there again, the newer one's is. A guard.
    func testAPhotoThatTheCleanUpMayHaveDeletedIsNotSentAgain() async throws {
        let (sent, newer, _) = try await photosSentAgain(after: .months6)
        XCTAssertEqual(sent, [newer])
    }

    /// The same without a clean-up: both photos go again, however old. So it is the period, and nothing else, that holds the old one back. A guard.
    func testWithoutACleanUpAnOldPhotoThatIsGoneIsSentAgain() async throws {
        let (sent, newer, old) = try await photosSentAgain(after: .forever)
        XCTAssertEqual(Set(sent), [newer, old])
        XCTAssertEqual(sent.count, 2, "each once")
    }

    private func photosSentAgain(after period: CloudRetention) async throws -> (sent: [String], newer: String, old: String) {
        let (phone, event, photo) = try await afterADeletion()
        let old = try Rig.evidence(phone, cameras: ["front"], at: Date().addingTimeInterval(-400 * 86_400)), oldPhoto = Rig.photoName(old, camera: "front")
        await phone.engine.exfiltrate(old)
        XCTAssertEqual(phone.saves.landed("photo-"), [oldPhoto], "it is there - a control")
        phone.saves.reset()   // deleted too
        for one in [event, old] { phone.engine.pushFactIfCloud(try XCTUnwrap(Rig.logged(phone, one))) }
        await Rig.waitUntil(timeout: 3) { phone.saves.landed.count == 2 }
        XCTAssertEqual(Set(phone.saves.landed), Set([event, old].map { "meta-v2-" + $0.id.uuidString }), "the records alone - a control")
        XCTAssertEqual([event, old].map { Rig.logged(phone, $0)?.cloudSyncState }, [.synced, .synced], "a control")
        phone.engine.settings.cloudRetention = period
        phone.engine.recordProtectionChanges()
        XCTAssertEqual(MonitoringEngine.recordedProtection()?.cloudRetention, period, "a control: the period is on record")
        await phone.engine.checkCloudCopies()
        await Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive && phone.saves.landed.contains(photo) }
        XCTAssertNotNil(phone.engine.cloudResetNotice, "the deletion was found - a control")
        return (phone.saves.landed("photo-"), photo, oldPhoto)
    }

    /// iCloud's copies are deleted, and a check asks for them. While it waits for the answer the right PIN marks one of the events, whose record is on its way when the answer
    /// comes. It is gone like the others: it is told with them, and goes up with its photo. Red: its mark went up alone, it read as synced, and the photo was nowhere but
    /// here.
    func testAnEventThatIsMarkedWhileTheAnswerIsAwaitedGoesUpWhole() async throws {
        let (phone, event, photo) = try await afterADeletion(), answer = Item265Gate(), sending = Item265Gate()
        phone.engine.cloudPresenceForTesting = { names in
            let there = Set(names).intersection(phone.saves.landed)
            await answer.wait()
            return there
        }
        phone.saves.gate = { $0.recordID.recordName == "meta-v2-" + event.id.uuidString ? sending : nil }
        let check = Task { await phone.engine.checkCloudCopies() }
        let isHeld = await Rig.waitUntil(timeout: 3) { answer.waiting }
        XCTAssertTrue(isHeld, "a control")
        phone.engine.cloudCoordinator.reopenUntilItsFactLands(event.id)
        phone.store.markOwnerAttributed([event.id])
        phone.engine.reExfiltrateOwnerAttributed([event.id])
        let isOnItsWay = await Rig.waitUntil(timeout: 3) { sending.waiting }
        XCTAssertTrue(isOnItsWay, "a control")
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .pending, "a control")
        answer.open()
        await check.value
        sending.open()
        await Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive && Rig.logged(phone, event)?.cloudSyncState == .synced }
        XCTAssertEqual(phone.saves.landed("photo-"), [photo], "its photo is in iCloud again")
        XCTAssertEqual(Rig.logged(phone, event)?.ownerAttributed, true, "with its mark")
        XCTAssertEqual(phone.engine.cloudResetNotice, MonitoringCloudCoordinator.cloudReuploadNotice(requeued: 4, backupOn: true))
    }

    /// iCloud's copies are deleted. The right PIN's mark has an event waiting, with the old receipt of its photo; its record couldn't be sent yet. A check finds the
    /// deletion by the others, and the run that follows sends all of them. At no moment does the event count as in iCloud while its photo isn't there, so the size limit
    /// never takes the only one for a copy. Red: the run sent its record alone, and it read as synced while iCloud was asked for the photo.
    func testAnEventThatWaitsWithAnOldReceiptIsNeverSyncedWithoutItsPhoto() async throws {
        let (phone, event, photo) = try await afterADeletion(), photosAskedFor = Item265Gate()
        defer { photosAskedFor.open() }
        phone.engine.cloudPresenceForTesting = { names in
            if names.contains(where: { $0.hasPrefix("photo-") }) { await photosAskedFor.wait() }
            return Set(names).intersection(phone.saves.landed)
        }
        phone.saves.answer = { _ in CKError(.networkFailure) }
        phone.engine.cloudCoordinator.reopenUntilItsFactLands(event.id)
        phone.store.markOwnerAttributed([event.id])
        phone.engine.reExfiltrateOwnerAttributed([event.id])
        await Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive && !phone.saves.attempts.isEmpty }
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .pending, "a control")
        XCTAssertEqual(Rig.logged(phone, event)?.uploadedMedia, ["front"], "a control: its old receipt")
        var tooSoon = false
        let watch = phone.store.$events.sink { events in
            if let row = events.first(where: { $0.id == event.id }), EventStore.isInICloud(row), !phone.saves.landed.contains(photo) { tooSoon = true }
        }
        phone.saves.answer = { _ in nil }
        let check = Task { await phone.engine.checkCloudCopies() }
        await Rig.waitUntil(timeout: 3) { Rig.logged(phone, event)?.cloudSyncState == .synced }
        XCTAssertFalse(tooSoon, "synced without its photo")
        XCTAssertEqual(phone.saves.landed("photo-"), [photo], "which is there")
        XCTAssertEqual(Rig.logged(phone, event)?.ownerAttributed, true, "with its mark")
        photosAskedFor.open()
        await check.value
        withExtendedLifetime(watch) {}
    }

    /// iCloud's copies are deleted, and the record of an event with a photo was sent alone since. The check finds the deletion, the run after it brings the records back, and
    /// Malinois stops before one photo has gone. At the next start iCloud has every record again, so no check could find anything: the log itself says what is still to be
    /// sent. Red: it read as synced, and nothing but a reminder beside the log, which a sudden stop can lose, knew that its photo was missing.
    func testAStopAfterADeletionWasFoundLosesNoPhoto() async throws {
        let (before, event, photo) = try await afterADeletion(), photosAskedFor = Item265Gate(), onItsWay = Item265Gate()
        defer { [photosAskedFor, onItsWay].forEach { $0.open() } }
        before.engine.pushFactIfCloud(try XCTUnwrap(Rig.logged(before, event)))
        await Rig.waitUntil(timeout: 3) { !before.saves.landed.isEmpty }
        before.saves.gate = { $0.recordID.recordName.hasPrefix("photo-") ? onItsWay : nil }   // where the stop finds it
        before.engine.cloudPresenceForTesting = { names in
            if names.contains(where: { $0.hasPrefix("photo-") }) { await photosAskedFor.wait() }
            return Set(names).intersection(before.saves.landed)
        }
        let records = before.store.events.filter { !$0.isStateChange }.map { "meta-v2-" + $0.id.uuidString }
        Task { await before.engine.checkCloudCopies() }
        let areBack = await Rig.waitUntil(timeout: 5) { Set(records).isSubset(of: before.saves.landed) }
        XCTAssertTrue(areBack, "every record is there again - a control")
        XCTAssertEqual(before.saves.landed("photo-"), [], "and no photo - a control")
        try await Task.sleep(for: .milliseconds(200))   // what landed is noted in the log
        before.store.drainIOForTesting()
        let inICloud = before.saves.landed
        UserDefaults.standard.removeObject(forKey: "com.malinois.retention.cloudPhotosNotAskedAbout")   // the reminder of before the change, lost in the stop

        let phone = try await Rig.phone(enrollment: before.enrollment, store: EventStore())
        await Rig.launchReadIsOver(phone)
        phone.engine.cloudAccountForTesting = "account-a"
        phone.engine.cloudPresenceForTesting = { names in Set(names).intersection(inICloud + phone.saves.landed) }
        await phone.engine.checkCloudCopies()
        await Rig.waitUntil(timeout: 3) { !phone.engine.pendingSweepActive && phone.saves.landed.contains(photo) }
        XCTAssertEqual(phone.saves.landed("photo-"), [photo])
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .synced)
    }

    /// Both cameras, one refused and one failing on the network: the refusal outranks, "Local only" and the general
    /// line. Red: `.pending` and nothing shown.
    func testOneRefusedAndOneFailingOnTheNetworkIsLocalOnly() async throws {
        let phone = try await Rig.phone()
        let event = try Rig.evidence(phone, cameras: ["front", "rear"])
        let refused = Rig.photoName(event, camera: "front"), failing = Rig.photoName(event, camera: "rear")
        phone.saves.answer = { record in
            switch record.recordID.recordName {
            case refused: return CKError(.permissionFailure)
            case failing: return CKError(.networkFailure)
            default: return nil
            }
        }
        await phone.engine.exfiltrate(event)
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .localOnly)
        XCTAssertEqual(phone.engine.uploadRefusalLine, HomeView.uploadRefusedNotice)
        XCTAssertFalse(phone.engine.alertActive, "never loud")
    }

    // MARK: - Controls

    /// Control: a photo's network failure, a throttle, a file missing before its save and a result CloudKit never
    /// confirmed stay as today: "Syncing…" and quiet, for the sweep to try again.
    func testControlOtherFailuresOfAPhotoStaySyncingAndQuiet() async throws {
        let cases: [(String, Error?)] = [("a network failure", CKError(.networkFailure)),
                                         ("a throttle", CKError(.requestRateLimited)),
                                         ("a missing file", nil),
                                         ("an unconfirmed result", CKError(.internalError))]
        for (name, error) in cases {
            let phone = try await Rig.phone()
            let event = try Rig.evidence(phone)
            if let error {
                phone.saves.answer = { $0.recordID.recordName.hasPrefix("photo-") ? error : nil }
            } else {
                let url = try XCTUnwrap(phone.store.mediaURL(for: event))
                try FileManager.default.removeItem(at: url)
            }
            await phone.engine.exfiltrate(event)
            XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .pending, "\(name): Syncing…")
            XCTAssertNil(phone.engine.uploadRefusalLine, "\(name): quiet")
            XCTAssertFalse(phone.engine.alertActive, name)
        }
    }
}
