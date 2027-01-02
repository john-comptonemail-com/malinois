//
//  Item290HomeNoticesTests.swift
//  MalinoisTests
//
//  1.18's orange lines among Home's notices: events that were never saved, a log set aside of which a part couldn't be read, iCloud's
//  alerts found off, and new events that aren't signed. The first is read from the event log, until it has been opened with the PIN.
//  Written before the change, red at that commit unless marked a guard.
//

import DeviceCheck
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290HomeNoticesTests: XCTestCase {
    /// No night is named: the line stands until the log is opened, which can be nights later.
    private static let neverSaved = "Some earlier events couldn't be saved and may be missing from the log. This iPhone's storage may have been full."
    private static let notSigned = "New events aren't signed yet. Connect to the internet and open Malinois again, so that Apple can certify "
        + "this iPhone's signing key."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290HomeNotices")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - Events that were never saved

    /// The log has the entry that a start writes after a run that couldn't save to its end: Home says so, and asks for the log to be
    /// read, until the Event Log has been opened behind its PIN.
    func testEventsThatWereNeverSavedAreSaidOnHomeUntilTheEventLogIsOpened() throws {
        let phone = phone()
        phone.store.add(entry("eventsNotSaved"))
        let before = try shown(phone)
        XCTAssertTrue(before.contains(Self.neverSaved), "\(before)")
        XCTAssertTrue(before.contains("Read every entry in the Event Log."), "\(before)")
        openTheLog(phone)
        let after = try shown(phone)
        XCTAssertFalse(after.contains(Self.neverSaved), "\(after)")
        XCTAssertFalse(after.contains("Read every entry in the Event Log."), "\(after)")
    }

    /// Guard: such an entry of another device's, or one of this iPhone's that came back from iCloud, tells of another time.
    func testAnotherDevicesEntryOnEventsNeverSavedIsNotSaidHere() throws {
        let phone = phone()
        phone.store.mergeFromCloud([entry("eventsNotSaved", from: "iPad")])
        XCTAssertEqual(phone.store.events.map(\.isMirrored), [true], "a control: a copy")
        let shown = try shown(phone)
        XCTAssertFalse(shown.contains(Self.neverSaved), "\(shown)")
    }

    // MARK: - New events that aren't signed

    /// As the app has it. While Apple hasn't answered, Home says nothing, so that a first start with a connection shows no flash. A
    /// request that failed: it says so. Malinois comes to the front again with a connection, seconds later: the key is certified,
    /// and the line is gone.
    func testHomeSaysThatNewEventsArentSignedFromTheFirstFailedRequestToTheCertification() async throws {
        let phone = phone(), center = NotificationCenter()
        let keys = FakeKeyService(chain: try TestAttestationChain(), attestFailures: [DCError(.serverUnavailable)])
        await keys.holdNextAttestation()
        let signing = EvidenceSigning(store: phone.store, keys: keys, center: center)
        try await waitUntil { await keys.attestRequests.count == 1 }
        var shown = try shown(phone)
        XCTAssertFalse(shown.contains(Self.notSigned), "\(shown)")
        await keys.releaseHeldAttestation()
        try await waitUntil { phone.store.newEventsWaitForAKey }
        shown = try self.shown(phone)
        XCTAssertTrue(shown.contains(Self.notSigned), "\(shown)")
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try await waitUntil { !phone.store.newEventsWaitForAKey }
        shown = try self.shown(phone)
        XCTAssertFalse(shown.contains(Self.notSigned), "\(shown)")
        withExtendedLifetime(signing) {}
    }

    /// App Attest has no key to give on this iPhone, or the signature file can't be written: no connection would help, and Home says that new events can't be signed. It takes
    /// that back once one is. Red: it said nothing.
    func testHomeSaysThatNewEventsCannotBeSignedThoughNoConnectionWouldHelp() async throws {
        let without = phone()
        let unsupported = EvidenceSigning(store: without.store, keys: FakeKeyService(supported: false, chain: try TestAttestationChain()),
                                          center: NotificationCenter())
        try await says(without, true, "no App Attest")
        withExtendedLifetime(unsupported) {}

        let phone = phone(), place = phone.store.evidenceSignaturesURL
        let signing = EvidenceSigning(store: phone.store, keys: FakeKeyService(chain: try TestAttestationChain()), center: NotificationCenter())
        try await waitUntil { EvidenceSignatureFile(url: place).read()?.contains { $0.kind == .keyCertified } == true }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: place.path)
        phone.store.add(entry("settingsReset"))
        try await says(phone, true, "a file that can't be written")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: place.path)
        phone.store.add(entry("settingsReset"))
        try await says(phone, false, "written again")
        withExtendedLifetime(signing) {}
    }

    /// An iPhone that can't sign, and whose event log can't be saved. Home says both, and nothing beside "New events aren't being saved" that promises the opposite. Red:
    /// "Malinois records them as usual".
    func testHomePromisesNoRecordingBesideALogThatIsNotSaved() async throws {
        let phone = phone()
        let signing = EvidenceSigning(store: phone.store, keys: FakeKeyService(supported: false, chain: try TestAttestationChain()), center: NotificationCenter())
        try await says(phone, true, "no App Attest")
        phone.store.switchesForTesting.logSaveFails = true
        phone.store.add(entry("settingsReset"))
        try await waitUntil { phone.store.persistDegraded }
        try await says(phone, true, "and no save")
        let shown = try shown(phone)
        XCTAssertTrue(shown.contains(HomeView.logNotice), "\(shown)")
        XCTAssertFalse(shown.contains { $0.contains("records them") }, "\(shown)")
        withExtendedLifetime(signing) {}
    }

    /// The signature file takes nothing at the first start, on an unlocked iPhone with a connection: not the line of the key that Apple is to certify, or not the
    /// certificate that Apple gave. A connection helps with neither, so Home says that new events can't be signed, and goes on saying it while events are recorded. Once
    /// the file takes them, the next return to the front has a key, and what was recorded meanwhile is signed. Red: "Connect to the internet".
    func testAFileThatTakesNoKeyIsNoMatterOfTheConnection() async throws { try await aFirstStart(isTheCertificateRefused: false) }
    func testAFileThatTakesNoCertificateIsNoMatterOfTheConnection() async throws { try await aFirstStart(isTheCertificateRefused: true) }

    private func aFirstStart(isTheCertificateRefused isTheCertificate: Bool) async throws {
        let what = isTheCertificate ? "the certificate" : "the key's line", center = NotificationCenter()
        let phone = phone(), place = phone.store.evidenceSignaturesURL, files = FileManager.default
        let keys = FakeKeyService(chain: try TestAttestationChain())
        if isTheCertificate { await keys.holdNextAttestation() } else { try Data().write(to: place) }
        func takesLines(_ takes: Bool) throws { try files.setAttributes([.posixPermissions: takes ? 0o644 : 0o444], ofItemAtPath: place.path) }
        if !isTheCertificate { try takesLines(false) }
        let signing = EvidenceSigning(store: phone.store, keys: keys, center: center, retryAfter: 0)
        if isTheCertificate {
            try await waitUntil { await keys.attestRequests.count == 1 }
            try takesLines(false)
            await keys.releaseHeldAttestation()
        }
        try await says(phone, true, what)
        let event = phone.store.add(entry("settingsReset"))
        phone.store.drainIOForTesting()
        try await Task.sleep(for: .milliseconds(300))
        try await says(phone, true, "\(what), after another event")
        try takesLines(true)
        func isSigned() -> Bool { EvidenceSignatureFile(url: place).read()?.contains { $0.kind == .signature && $0.record == event.id } == true }
        for _ in 0..<20 where !isSigned() {   // a key that Apple has certified once can be refused the second time, and the next return makes another
            center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertTrue(isSigned(), what)
        try await says(phone, false, "\(what): taken")
        withExtendedLifetime(signing) {}
    }

    /// The signature file has no room for an event's signature, and Home says that new events can't be signed. Once there is room somebody shares the event, before
    /// anything else is recorded: the signature is saved, the share has its ZIP, and Home takes its sentence back. Red: it stood until the next event.
    func testAShareThatSavesTheSignatureTakesTheSentenceBack() async throws {
        let phone = phone(), place = phone.store.evidenceSignaturesURL, keys = FakeKeyService(chain: try TestAttestationChain())
        let signing = EvidenceSigning(store: phone.store, keys: keys, center: NotificationCenter())
        try await waitUntil { EvidenceSignatureFile(url: place).read()?.contains { $0.kind == .keyCertified } == true }
        await keys.holdNextAssertion()
        let event = phone.store.add(entry("settingsReset"))
        try await waitUntil { await keys.assertionRequests == 1 }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: place.path)
        await keys.releaseHeldAssertion()
        try await says(phone, true, "no room")
        let without = await signing.signer.exportReadiness(event.id)
        XCTAssertEqual(without, .notNow)
        try await says(phone, true, "after a share without the ZIP")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: place.path)
        let with = await signing.signer.exportReadiness(event.id)
        XCTAssertEqual(with, .ready)
        try await says(phone, false, "after a share with it")
    }

    /// The signer's words travel by themselves. Of two, the one with the higher number counts, in whichever order they arrive: the
    /// line never stays though events are signed, nor goes though they aren't.
    func testAnEarlierWordOfTheSignersThatArrivesLateChangesNothing() {
        let store = phone().store
        store.noteTheSigner(waitsForAKey: false, change: 2)
        store.noteTheSigner(waitsForAKey: true, change: 1)
        XCTAssertFalse(store.newEventsWaitForAKey)
        store.noteTheSigner(waitsForAKey: true, change: 3)
        store.noteTheSigner(waitsForAKey: false, change: 2)
        XCTAssertTrue(store.newEventsWaitForAKey)
    }

    /// Nothing is said of the log's entries while it isn't known which of them somebody has read; what a set-aside log says needs no such
    /// knowledge. Both at once stand in this order. (With the change.)
    func testWhatIsSaidAndInWhichOrder() {
        let missing = entry("eventsNotSaved"), another = entry("settingsReset")
        XCTAssertEqual(HomeNotice.now(log: [another, missing], seen: [another.id], logsSetAside: 1),
                       [.eventsNotSaved, .logsSetAside(1, partsNotRead: nil)])
        XCTAssertEqual(HomeNotice.now(log: [another, missing], seen: [missing.id], logsSetAside: 0), [], "read")
        XCTAssertEqual(HomeNotice.now(log: [missing], seen: nil, logsSetAside: 1), [.logsSetAside(1, partsNotRead: nil)])
        XCTAssertEqual(HomeNotice.now(log: [another], seen: [], logsSetAside: 0), [], "another entry")
    }

    // MARK: - The words

    /// Each as approved. A log set aside with nothing back from it, or beside another, keeps the words it had. (With the change.)
    func testTheWordsAreTheApprovedOnes() {
        XCTAssertEqual(HomeNotice.eventsNotSaved.words, Self.neverSaved)
        func readInPart(_ parts: String) -> String {
            "Malinois couldn't read \(parts) of the event log, and entries may be missing there. What it could read is kept. The log as it was is "
                + "at the top of the Event Log."
        }
        XCTAssertEqual(HomeNotice.logsSetAside(1, partsNotRead: 3).words, readInPart("3 parts"))
        XCTAssertEqual(HomeNotice.logsSetAside(1, partsNotRead: 1).words, readInPart("1 part"))
        let asBefore = "Malinois set aside an event log it couldn't read. It's at the top of the Event Log."
        for unknown in [nil, 0] { XCTAssertEqual(HomeNotice.logsSetAside(1, partsNotRead: unknown).words, asBefore) }
        XCTAssertEqual(HomeNotice.logsSetAside(2, partsNotRead: 3).words,
                       "Malinois set aside 2 event logs it couldn't read. They're at the top of the Event Log.")
        let off = "iCloud alerts are off, though Cross-device alerts is on here. Another of your devices may have turned them off. "
            + "When you arm this iPhone, Malinois tries to turn them on again."
        XCTAssertEqual(HomeNotice.alertsOff(some: false).words, off)
        XCTAssertEqual(HomeNotice.alertsOff(some: true).words, "Some " + off)
        XCTAssertEqual(HomeNotice.newEventsNotSigned.words, Self.notSigned)
        XCTAssertEqual(HomeNotice.newEventsCannotBeSigned.words, "New events can't be signed on this iPhone, so they are shared without the signed evidence ZIP.")
        for notice in [HomeNotice.eventsNotSaved, .logsSetAside(1, partsNotRead: nil), .alertsOff(some: true), .newEventsNotSigned] {
            XCTAssertNotNil(UIImage(systemName: notice.symbol), "no such symbol: \(notice.symbol)")
        }
    }

    // MARK: - The phone

    private func phone() -> Item290ArmedPhone {
        let phone = Item290ArmedRig.phone { $0.gracePeriodSeconds = 0 }
        phone.store.completeRestore()
        return phone
    }

    private func entry(_ kind: String, from device: String? = nil) -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .synced, stateChange: kind, sourceDevice: device)
    }

    /// Waits until `condition` holds, for a minute at most.
    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<6_000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("waited a minute")
    }

    /// Whether Home says within two seconds that new events can't be signed; and never the advice to connect, which wouldn't help then.
    private func says(_ phone: Item290ArmedPhone, _ expected: Bool, _ what: String) async throws {
        let cannot = HomeNotice.newEventsCannotBeSigned.words
        var shown: [String] = []
        for _ in 0..<40 {
            shown = try self.shown(phone)
            if shown.contains(cannot) == expected { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(shown.contains(cannot), expected, "\(what): \(shown)")
        XCTAssertFalse(shown.contains(Self.notSigned), "\(what): no advice that wouldn't help: \(shown)")
    }

    /// Home's texts.
    private func shown(_ phone: Item290ArmedPhone) throws -> [String] {
        try shownOnScreen(HomeView().environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.engine.cloud)
            .environmentObject(phone.store).environmentObject(CameraController())).shown
    }

    /// The Event Log opened behind its PIN, and closed.
    private func openTheLog(_ phone: Item290ArmedPhone) {
        for open in [true, false] {
            HomeView.eventLogPresentation(.init(get: { !open }, set: { _ in }), store: phone.store).wrappedValue = open
        }
    }
}
