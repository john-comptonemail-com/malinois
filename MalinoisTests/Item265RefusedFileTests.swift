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
            .environmentObject(phone.store)
            .environmentObject(phone.entitlements)).shown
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
