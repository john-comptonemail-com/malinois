//
//  Item265OwedDisarmAlertTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 3, part 2 (A9, P6; the design's -5, -6, -18 to -22, -29, -34, -35, -42): a disarm alert that
//  fails once. A disarm or cancelled countdown saves its silent record, then the small record whose subscription alerts
//  the other devices; when the first landed and the second did not, the row was marked synced and the alert was never
//  sent again. Now such an alert is owed: a short list in the settings store, at most 20, read once the settings have
//  loaded, sent again at each sweep pass under the pass's rules (a row's filters, the late rule, three at a time, the
//  closed door, the follow-up's wait), alone by the same record name while its row is synced, behind its record when
//  the row is pending again. A pass counts only its own work. Written before the change, red at that commit (against
//  compile-only stubs); the tests named as controls pass on both sides.
//

import CloudKit
import Combine
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item265OwedDisarmAlertTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem265Owed")
        UserDefaults.standard.removeObject(forKey: MonitoringCloudCoordinator.owedDisarmAlertsKey)
        Item265SealedStore.begin()
    }

    override func tearDown() {
        Item265SealedStore.end()
        UserDefaults.standard.removeObject(forKey: MonitoringCloudCoordinator.owedDisarmAlertsKey)
        TestIsolation.tearDown()
        super.tearDown()
    }

    private typealias Rig = Item265Rig

    // MARK: - Helpers

    private func disarm(_ phone: Item265Phone, minutesAgo: Double) -> Event {
        Rig.statusEntry(phone, "disarmed", at: Date().addingTimeInterval(-minutesAgo * 60))
    }

    private func alert(_ event: Event) -> String { "disarm-v2-" + event.id.uuidString }
    private func record(_ event: Event) -> String { "state-v2-" + event.id.uuidString }

    /// The owed list as the settings store holds it, oldest first.
    private var owed: [UUID] {
        (UserDefaults.standard.stringArray(forKey: MonitoringCloudCoordinator.owedDisarmAlertsKey) ?? [])
            .compactMap(UUID.init(uuidString:))
    }

    /// A disarm whose record landed and whose alert iCloud refused, at its live upload.
    private func owedDisarm(_ phone: Item265Phone, minutesAgo: Double = 1) async -> Event {
        let event = disarm(phone, minutesAgo: minutesAgo)
        let name = alert(event)
        let previous = phone.saves.answer
        phone.saves.answer = { $0.recordID.recordName == name ? CKError(.serverRejectedRequest) : previous($0) }
        await phone.engine.exfiltrate(event)
        phone.saves.answer = previous
        return event
    }

    /// A sweep, to its end.
    private func sweep(_ phone: Item265Phone, timeout: TimeInterval = 15) async {
        await phone.engine.retryPendingSync()
        await Rig.waitUntil(timeout: timeout) { !phone.engine.pendingSweepActive }
    }

    // MARK: - What is owed

    /// A sweep's alert that fails is owed; a late disarm the pass muted asked for none, so it is not. Red: nothing was
    /// owed.
    func testASweepsFailedAlertIsOwedAndAMutedOneIsNot() async throws {
        let phone = try await Rig.phone()
        let older = disarm(phone, minutesAgo: 50), newer = disarm(phone, minutesAgo: 30)
        let failing = alert(newer)
        phone.saves.answer = { $0.recordID.recordName == failing ? CKError(.serverRejectedRequest) : nil }
        await sweep(phone)
        XCTAssertEqual(Rig.logged(phone, newer)?.cloudSyncState, .synced, "its record landed")
        XCTAssertEqual(phone.saves.attempted(alert(older)), [], "muted: no alert asked for")
        XCTAssertEqual(owed, [newer.id], "the newest's failed alert is owed, the muted one is not")
    }

    /// Two late disarms go up after a time without internet. The newest, which was to carry the one alert, is refused, so the older one's is sent in its place,
    /// though at that moment iCloud can't be asked for the account: the run knows it already. Red: the alert was dropped, and nothing owed it.
    func testTheAlertInItsPlaceGoesThoughTheAccountCannotBeLookedUpForAMoment() async throws {
        let phone = try await Rig.phone()
        let older = disarm(phone, minutesAgo: 50), newer = disarm(phone, minutesAgo: 30)
        let refused = record(newer), last = record(older)
        phone.saves.answer = { [cloud = phone.cloud] saved in
            let name = saved.recordID.recordName
            if name == last { cloud.accountIdentityForTesting = { throw CKError(.networkFailure) } }
            return name == refused ? CKError(.permissionFailure) : nil
        }
        await phone.engine.retryPendingSync()
        await Rig.waitUntil(timeout: 5) { phone.saves.landed.contains(self.alert(older)) }
        XCTAssertEqual(Rig.logged(phone, older)?.cloudSyncState, .synced, "the older one's record landed - a control")
        XCTAssertNotEqual(Rig.logged(phone, newer)?.cloudSyncState, .synced, "the newest's didn't - a control")
        XCTAssertEqual(phone.saves.landed(alert(older)), [alert(older)], "its alert went")
    }

    /// 21 owed alerts drop the oldest; a repeated ID is one entry. Red: the stub added nothing.
    func testTwentyOneOwedAlertsDropTheOldestAndARepeatedIDIsOneEntry() {
        let ids = (0..<21).map { _ in UUID() }
        var list: [UUID] = []
        for id in ids { list = MonitoringCloudCoordinator.addingOwedDisarmAlert(id, to: list) }
        XCTAssertEqual(list, Array(ids.dropFirst()), "at most 20, the oldest dropped first")
        XCTAssertEqual(MonitoringCloudCoordinator.addingOwedDisarmAlert(ids[5], to: list), list, "one entry per event")
    }

    // MARK: - Sent again

    /// An owed alert alone asks for a sweep (the unlock's, the settings' load's and the armed check's question) and goes
    /// in it, alone, by the same record name: the audit record is not sent again, and the list is empty after. Red:
    /// nothing was owed, and nothing asked for a sweep.
    func testAnOwedAlertAloneAsksForASweepAndGoesInIt() async throws {
        let phone = try await Rig.phone()
        let event = await owedDisarm(phone)
        XCTAssertEqual(Rig.logged(phone, event)?.cloudSyncState, .synced, "its record landed")
        XCTAssertEqual(owed, [event.id], "its alert is owed")
        XCTAssertTrue(phone.engine.cloudCoordinator.somethingWaitsForASweep, "it asks for a sweep")
        phone.saves.reset()
        phone.engine.sweepIfSomethingWaits()
        let sent = await Rig.waitUntil(timeout: 5) { phone.saves.landed(self.alert(event)).count == 1 }
        XCTAssertTrue(sent, "the alert went")
        await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        XCTAssertEqual(phone.saves.attempted(record(event)), [], "the audit record is created once")
        XCTAssertEqual(owed, [], "it left the list")
        XCTAssertFalse(phone.engine.cloudCoordinator.somethingWaitsForASweep)
        phone.saves.reset()
        await sweep(phone)
        XCTAssertEqual(phone.saves.attempted(alert(event)), [], "nothing on the following pass")
    }

    /// An owed alert that fails on the network with a network showing is sent again in the follow-up pass: the
    /// follow-up's count sees it. Red: nothing was owed.
    func testAFollowUpPassSendsAnOwedAlertThatFailedOnTheNetwork() async throws {
        let phone = try await Rig.phone()
        let event = await owedDisarm(phone)
        phone.saves.reset()
        let name = alert(event)
        var failures = 0
        phone.saves.answer = { record in
            guard record.recordID.recordName == name, failures < 3 else { return nil }
            failures += 1
            return CKError(.networkFailure)
        }
        await sweep(phone)
        XCTAssertEqual(phone.saves.attempted(name).count, 4, "the first pass's three attempts, then the follow-up's")
        XCTAssertEqual(phone.saves.landed(name).count, 1)
        XCTAssertEqual(owed, [])
    }

    /// A pass with an older owed late disarm and a newer one whose record fails sends the older's alert as the stand-in:
    /// an owed alert counts as landed for the stand-in rule. Red: nothing was owed.
    func testAnOlderOwedLateDisarmStandsInForANewerWhoseRecordFails() async throws {
        let phone = try await Rig.phone()
        let older = await owedDisarm(phone, minutesAgo: 50)
        XCTAssertEqual(owed, [older.id])
        let newer = disarm(phone, minutesAgo: 30)
        let failing = record(newer)
        phone.saves.reset()
        phone.saves.answer = { $0.recordID.recordName == failing ? CKError(.serverRejectedRequest) : nil }
        await sweep(phone)
        XCTAssertEqual(phone.saves.landed(alert(older)).count, 1, "the older's alert stands in")
        XCTAssertEqual(phone.saves.attempted(alert(newer)), [], "the newer's record failed: no alert behind it")
        XCTAssertEqual(owed, [], "the stand-in went")
    }

    /// Over two passes (-29): an older owed late disarm stands in for a newer whose record fails, and its alert fails:
    /// it stays owed, the muted one with it, until a later pass's late alert goes. Red: nothing was owed.
    func testAFailedStandInStaysOwedWithTheMutedOnesUntilALaterPassesLateAlertGoes() async throws {
        let phone = try await Rig.phone()
        let oldest = await owedDisarm(phone, minutesAgo: 70)
        let older = await owedDisarm(phone, minutesAgo: 50)
        XCTAssertEqual(owed, [oldest.id, older.id])
        let newer = disarm(phone, minutesAgo: 30)
        let failingRecord = record(newer), failingAlert = alert(older)
        phone.saves.reset()
        phone.saves.answer = { record in
            [failingRecord, failingAlert].contains(record.recordID.recordName) ? CKError(.serverRejectedRequest) : nil
        }
        await sweep(phone)
        XCTAssertEqual(phone.saves.attempted(alert(older)).count, 1, "the stand-in was tried")
        XCTAssertEqual(phone.saves.attempted(alert(oldest)), [], "muted")
        XCTAssertEqual(owed, [oldest.id, older.id], "the failed stand-in stays owed, and the muted one with it")
        phone.saves.reset()
        phone.saves.answer = { _ in nil }
        await sweep(phone)
        XCTAssertEqual(phone.saves.landed(alert(newer)).count, 1, "the newest carries the pass's late alert")
        XCTAssertEqual(phone.saves.attempted(alert(oldest)), [], "muted again")
        XCTAssertEqual(owed, [], "the late alert went: the muted ones leave")
    }

    /// The phone was switched off twice while it had no connection. Back online, iCloud takes the older record and not the newer, so the one
    /// alert goes for the older, and fails. It is owed, and goes when the connection next returns, though the newer record is refused
    /// again. Forgotten, no other device would hear that Malinois was switched off (BACKLOG 290, the audit's 59).
    func testAStandInThatFailsIsOwedAndGoesAtTheNextConnection() async throws {
        let phone = try await Rig.phone()
        phone.engine.simulateConnectivityForTesting(online: false)
        let older = disarm(phone, minutesAgo: 50), newer = disarm(phone, minutesAgo: 30)
        let newersRecord = record(newer), oldersAlert = alert(older)
        phone.saves.answer = { [newersRecord, oldersAlert].contains($0.recordID.recordName) ? CKError(.permissionFailure) : nil }
        phone.engine.simulateConnectivityForTesting(online: true)
        let tried = await Rig.waitUntil(timeout: 5) { !phone.saves.attempted(oldersAlert).isEmpty }
        XCTAssertTrue(tried, "a control: the older's alert goes in the newer's place")
        await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        XCTAssertEqual(phone.saves.landed(oldersAlert), [], "a control: and fails")
        XCTAssertEqual(owed, [older.id], "so it is owed")

        phone.saves.answer = { $0.recordID.recordName == newersRecord ? CKError(.permissionFailure) : nil }
        phone.engine.simulateConnectivityForTesting(online: false)
        phone.engine.simulateConnectivityForTesting(online: true)
        let sent = await Rig.waitUntil(timeout: 5) { phone.saves.landed(oldersAlert).count == 1 }
        XCTAssertTrue(sent, "it goes as the connection next returns")
        await Rig.waitUntil(timeout: 5) { !phone.engine.pendingSweepActive }
        XCTAssertEqual(owed, [], "and is owed no more")
    }

    /// After an encrypted-data reset the row is pending again: the record and its alert go as one upload, the alert
    /// once, behind its record. Red: nothing was owed.
    func testAfterAResetAnOwedAlertGoesBehindItsRecordInOneUpload() async throws {
        let phone = try await Rig.phone()
        let event = await owedDisarm(phone)
        XCTAssertEqual(owed, [event.id])
        _ = phone.store.requeueAllForReupload()
        phone.saves.reset()
        await sweep(phone)
        let sent = phone.saves.attempts.flatMap { $0 }.filter { [record(event), alert(event)].contains($0) }
        XCTAssertEqual(sent, [record(event), alert(event)], "one upload: the record, then its alert, once")
        XCTAssertEqual(owed, [])
    }

    // MARK: - Full iCloud and the reset (-34)

    /// An owed alert sent alone that meets a full iCloud notes one, and stays owed. Red: nothing was owed or sent.
    func testAnOwedAlertSentAloneThatMeetsAFullICloudNotesOne() async throws {
        let phone = try await Rig.phone()
        let event = await owedDisarm(phone)
        let name = alert(event)
        phone.saves.answer = { $0.recordID.recordName == name ? CKError(.quotaExceeded) : nil }
        await sweep(phone)
        XCTAssertEqual(phone.engine.uploadRefusalLine, ArmCheck.iCloudFullLine, "a full iCloud is noted")
        XCTAssertEqual(owed, [event.id], "still owed")
    }

    /// An owed alert that meets the encrypted-data reset flags it; the recovery re-queues, and the next pass sends the
    /// audit record first, its alert behind it. Red: nothing was owed or sent.
    func testAnOwedAlertThatMeetsAResetFlagsItAndTheNextPassSendsTheRecordFirst() async throws {
        let phone = try await Rig.phone()
        let event = await owedDisarm(phone)
        phone.saves.reset()
        let name = alert(event)
        var resets = 0
        phone.saves.answer = { record in
            guard record.recordID.recordName == name, resets == 0 else { return nil }
            resets += 1
            return CKError(.zoneNotFound)
        }
        await sweep(phone)
        let landed = await Rig.waitUntil(timeout: 10) { phone.saves.landed(name).count == 1 }
        XCTAssertTrue(landed, "its alert went in the next pass")
        await Rig.waitUntil(timeout: 10) { !phone.engine.pendingSweepActive }
        XCTAssertNotNil(phone.engine.cloudResetNotice, "the reset was acted on")
        let sent = phone.saves.attempts.flatMap { $0 }.filter { [record(event), name].contains($0) }
        XCTAssertEqual(sent, [name, record(event), name], "the alert alone, refused; then the record first, its alert behind")
        XCTAssertEqual(owed, [])
    }

    // MARK: - What a pass counts (-35)

    /// Six owed alerts failing on the network with a network showing: the door closes after three failures in a row,
    /// and the sweep stops after three passes that did nothing, not at its 20th. Red: nothing was owed or sent.
    /// The pass hands out three at a time and one more after each of the first two failures, so five of the six go in each
    /// pass; since 1.17 the sixth, not yet tried, goes in the second pass (BACKLOG 290; before, it was never handed out).
    func testFailingOwedAlertsCloseTheDoorAndEndTheSweepAfterThreeIdlePasses() async throws {
        let phone = try await Rig.phone()
        var events: [Event] = []
        for minutes in [6.0, 5, 4, 3, 2, 1] { events.append(await owedDisarm(phone, minutesAgo: minutes)) }
        XCTAssertEqual(owed.count, 6)
        phone.saves.reset()
        phone.saves.answer = { $0.recordID.recordName.hasPrefix("disarm-v2-") ? CKError(.networkFailure) : nil }
        var ends: [Int] = []   // how many saves had been tried as each pass ended
        let watch = phone.engine.$pendingSweepWaiting.sink { if $0 { ends.append(phone.saves.attempts.count) } }
        defer { watch.cancel() }
        await sweep(phone, timeout: 30)
        XCTAssertEqual(phone.saves.attempted("disarm-v2-").count, 45,
                       "three passes, five alerts each before the door closes, three attempts each")
        XCTAssertEqual(ends, [15, 30], "a control: two waits, between three passes")
        let first = Set(phone.saves.attempts.prefix(15).flatMap { $0 }), second = Set(phone.saves.attempts.dropFirst(15).prefix(15).flatMap { $0 })
        XCTAssertEqual(first.count, 5, "a control: five in the first pass")
        XCTAssertEqual(second.intersection(Set(events.map(alert)).subtracting(first)).count, 1, "the sixth goes in the second pass")
        XCTAssertEqual(owed.count, 6, "all still owed")
    }

    /// No stand-in after a wait iCloud named in the pass: it is owed instead, for a later pass. Red: the stand-in went.
    func testNoStandInAfterAWaitICloudNamedItIsOwedInstead() async throws {
        let phone = try await Rig.phone()
        let older = disarm(phone, minutesAgo: 50), newer = disarm(phone, minutesAgo: 30)
        let throttled = record(newer)
        phone.saves.answer = { record in
            record.recordID.recordName == throttled
                ? CKError(.requestRateLimited, userInfo: [CKErrorRetryAfterKey: 1.0]) : nil
        }
        await phone.engine.retryPendingSync()   // the first pass
        XCTAssertEqual(Rig.logged(phone, older)?.cloudSyncState, .synced, "the older's record landed, its alert muted")
        XCTAssertEqual(phone.saves.attempted(alert(older)), [], "no stand-in after a wait iCloud named")
        XCTAssertEqual(owed, [older.id], "owed instead")
        phone.saves.answer = { _ in nil }
        await Rig.waitUntil(timeout: 15) { !phone.engine.pendingSweepActive }
    }

    /// An owed ID with backup off asks for no sweep and joins no pass, and stays owed. Red: nothing was owed, so it never
    /// asked for one with backup on.
    func testAnOwedIDWithBackupOffAsksForNoSweep() async throws {
        let phone = try await Rig.phone()
        let event = await owedDisarm(phone)
        XCTAssertTrue(phone.engine.cloudCoordinator.somethingWaitsForASweep, "with backup on, it asks")
        phone.settings.cloudBackup = false
        XCTAssertFalse(phone.engine.cloudCoordinator.somethingWaitsForASweep, "with backup off, it does not")
        phone.saves.reset()
        await sweep(phone)
        XCTAssertEqual(phone.saves.attempted(alert(event)), [], "it joins no pass")
        XCTAssertEqual(owed, [event.id], "and stays owed")
    }

    /// An owed ID held on this phone for good (the restore's rebuild held it) asks for no sweep, sends nothing, and leaves
    /// the list unsent. Red: the list was never read, so it stayed.
    func testAHeldOwedIDSendsNothingAndLeavesTheList() async throws {
        let at = Date().addingTimeInterval(-60)
        let held = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .synced, stateChange: "disarmed")
        UserDefaults.standard.set([held.id.uuidString], forKey: MonitoringCloudCoordinator.owedDisarmAlertsKey)
        let phone = try await Rig.phone()
        phone.enrollment.registerLocalEvent(held, staysOnThisPhone: true)   // bound to no account
        _ = phone.store.add(held)
        phone.store.setSyncState(.synced, for: held.id)
        XCTAssertFalse(phone.engine.cloudCoordinator.somethingWaitsForASweep, "it asks for no sweep")
        await sweep(phone)
        XCTAssertEqual(phone.saves.attempted(alert(held)), [], "it sends nothing")
        XCTAssertEqual(owed, [], "it leaves the list unsent")
    }

    /// Control: an ineligible newest owed ID mutes none (an owed ID joins a pass through a row's filters, before the late
    /// rule): the older eligible late disarm carries the pass's alert.
    func testControlAnIneligibleNewestOwedIDMutesNone() async throws {
        let newestAt = Date().addingTimeInterval(-20 * 60)
        let newest = Event(startDate: newestAt, endDate: newestAt, triggeredSensors: [], cloudSyncState: .synced,
                           stateChange: "disarmed")
        UserDefaults.standard.set([newest.id.uuidString], forKey: MonitoringCloudCoordinator.owedDisarmAlertsKey)
        let phone = try await Rig.phone()
        phone.enrollment.registerLocalEvent(newest, staysOnThisPhone: true)   // held: ineligible
        _ = phone.store.add(newest)
        phone.store.setSyncState(.synced, for: newest.id)
        let older = disarm(phone, minutesAgo: 40)
        await sweep(phone)
        XCTAssertEqual(phone.saves.landed(alert(older)).count, 1, "the older carries the pass's late alert")
    }

    // MARK: - Read once the settings have loaded (-18)

    /// The list is read by a new coordinator only once the settings have loaded: while they wait for the unlock a pass
    /// sends nothing and nothing writes the list; at the load it is read and its alert goes. Red: nothing was owed. The store answers nothing
    /// for the list until the unlock, as a sealed one does: read too early it is empty, counts as read, and the alert is forgotten, so the
    /// other devices never hear of that disarm (BACKLOG 290, the audit's 48).
    func testTheListIsReadOnlyOnceTheSettingsHaveLoaded() async throws {
        let first = try await Rig.phone()
        let event = await owedDisarm(first)
        XCTAssertEqual(owed, [event.id])
        first.cloud.accountIdentityForTesting = { nil }   // the first launch's engine sends nothing more
        first.store.drainIOForTesting()
        let sealed = try Item265SealedStore.sealedSettings(hiding: [MonitoringCloudCoordinator.owedDisarmAlertsKey])
        let second = try await Rig.phone(enrollment: first.enrollment, settings: sealed)
        let read = await Rig.waitUntil(timeout: 3) { Rig.logged(second, event) != nil }
        XCTAssertTrue(read, "the second launch read the log")
        await sweep(second)
        XCTAssertEqual(second.saves.attempted(alert(event)), [], "while the settings wait, the list is not read")
        XCTAssertNil(UserDefaults.standard.object(forKey: MonitoringCloudCoordinator.owedDisarmAlertsKey), "a control: nor written")
        Item265SealedStore.unseal(sealed)
        let sent = await Rig.waitUntil(timeout: 5) { second.saves.landed(self.alert(event)).count == 1 }
        XCTAssertTrue(sent, "read at the load, and sent")
        await Rig.waitUntil(timeout: 5) { !second.engine.pendingSweepActive }
        XCTAssertEqual(owed, [])
    }

    /// One whose event is gone from the log leaves the list only once the log has been read: a log not yet read drops
    /// none. Red: the list was never read, so the ID never left it.
    func testALogNotYetReadDropsNoOwedID() async throws {
        let ghost = UUID()
        UserDefaults.standard.set([ghost.uuidString], forKey: MonitoringCloudCoordinator.owedDisarmAlertsKey)
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let log = root.appendingPathComponent("events.json")
        try JSONEncoder().encode([Event]()).write(to: log)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)   // sealed
        let lock = Item265Lock()
        let store = EventStore(protectedDataAvailable: { lock.unlocked })
        XCTAssertTrue(store.isWaitingForUnlock, "the log's reading waits")
        let phone = try await Rig.phone(store: store)
        await sweep(phone)
        XCTAssertEqual(owed, [ghost], "a log not yet read drops none")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        lock.unlocked = true
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        let opened = await Rig.waitUntil(timeout: 5) { !store.isWaitingForUnlock }
        XCTAssertTrue(opened, "the log is read")
        await sweep(phone)
        XCTAssertEqual(owed, [], "its event is not in the log: it leaves")
    }
}

/// Whether the phone is unlocked, for a store whose reading waits for it.
final class Item265Lock: @unchecked Sendable {
    var unlocked = false
}
