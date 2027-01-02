//
//  Item290SignatureFilePlaceTests.swift
//  MalinoisTests
//
//  What is in the signature file's place and is no plain file: a link has been removed since 1.15 (ADR 0113, decision 5), and since 1.18 anything else is moved aside at
//  the same moment, so that signing and the signer's entries go on.
//

import DeviceCheck
import UIKit
import XCTest
@testable import Malinois

@MainActor
final class Item290SignatureFilePlaceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "Item290SignatureFilePlace")
        EvidenceSignatureFile.resetLaunchQuestionForTesting()
    }

    override func tearDown() {
        EvidenceSignatureFile.resetLaunchQuestionForTesting()
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The signatures have gone, and what is in their place is no plain file. Once the launch has answered whether an earlier install's evidence is there, and not before, it
    /// is moved aside with what is in it: the log says that signatures are missing, and new entries are signed. Red: neither.
    func testWhatIsNoPlainFileInTheFilesPlaceIsMovedAsideAndSigningGoesOn() async throws {
        let keys = FakeKeyService(chain: try TestAttestationChain())
        let before = Phone(keys)
        let signs = await Item265Rig.waitUntil(timeout: 20) { before.lastKey != nil }
        XCTAssertTrue(signs, "Apple certifies the key - a control")
        let earlier = before.add(entry(1))
        let signed = await Item265Rig.waitUntil(timeout: 20) { before.signed(earlier) }
        XCTAssertTrue(signed, "an entry is signed - a control")
        let lost = try XCTUnwrap(before.lastKey)
        await keys.lose(lost.base64EncodedString())
        let place = before.store.evidenceSignaturesURL
        try FileManager.default.removeItem(at: place)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false)
        try Data("something".utf8).write(to: place.appendingPathComponent("inside"))

        let phone = Phone(keys)
        phone.add(entry(2))
        phone.store.drainIOForTesting()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(phone.said, [], "nothing before the launch's answer")
        XCTAssertTrue(FileManager.default.fileExists(atPath: place.appendingPathComponent("inside").path), "and it is where it was")

        EvidenceSignatureFile.noteLaunchQuestionAnswered()   // and nobody has to leave the screen and come back
        let certified = await Item265Rig.waitUntil(timeout: 20) { phone.lastKey.map { $0 != lost } ?? false }
        XCTAssertTrue(certified, "it has a new key")
        let next = phone.add(entry(3))
        let signsAgain = await Item265Rig.waitUntil(timeout: 20) { phone.signed(next) }
        XCTAssertTrue(signsAgain, "and signs again")
        XCTAssertTrue(phone.said.contains(Event.signaturesMissingKind), "the log says that signatures are missing: \(phone.said)")
        let aside = try FileManager.default.contentsOfDirectory(atPath: place.deletingLastPathComponent().path)
            .filter { $0.hasPrefix("evidence-signatures.") && $0 != EvidenceSignatureFile.name }
        XCTAssertEqual(aside.count, 1, "it is kept, under a name of its own: \(aside)")
        let inside = aside.first.map { place.deletingLastPathComponent().appendingPathComponent($0).appendingPathComponent("inside") }
        XCTAssertEqual(inside.flatMap { try? Data(contentsOf: $0) }, Data("something".utf8), "with what is in it")
    }

    /// A first start without a connection: Apple can't certify the key yet. What is recorded meanwhile, over a second start too, is signed once it has; what the log held as
    /// Apple was first asked never is. Red: nothing from before the certification was.
    func testWhatIsRecordedWhileTheFirstKeyWaitsIsSigned() async throws {
        let keys = FakeKeyService(chain: try TestAttestationChain(), attestFailures: Array(repeating: DCError(.serverUnavailable), count: 2))
        EvidenceSignatureFile.noteLaunchQuestionAnswered()
        let earlier = EventStore(), old = earlier.add(entry(1))
        earlier.drainIOForTesting()
        var phone = Phone(keys)
        let isAsked = await comes { await keys.attestRequests.count == 1 }
        XCTAssertTrue(isAsked, "a control")
        try await Task.sleep(for: .milliseconds(200))
        let first = phone.add(entry(2))
        phone.store.drainIOForTesting()
        phone = Phone(keys)
        let isAskedAgain = await comes { await keys.attestRequests.count == 2 }
        XCTAssertTrue(isAskedAgain, "a control: still no connection")
        try await Task.sleep(for: .milliseconds(200))
        let second = phone.add(entry(3))
        phone.comesToTheFront()
        let isCertified = await Item265Rig.waitUntil(timeout: 20) { phone.lastKey != nil }
        XCTAssertTrue(isCertified, "a control")
        let third = phone.add(entry(4))
        let areSigned = await Item265Rig.waitUntil(timeout: 20) { [first, second, third].allSatisfy(phone.signed) }
        XCTAssertTrue(areSigned, "\([first, second, third].map(phone.signed))")
        XCTAssertFalse(phone.signed(old), "what was there before is never signed")
    }

    /// An event is signed, and the file has no room for the signature. Once there is room, a share before the next event has its ZIP: the event is signed. Without room it is
    /// "not now", and never "not signed". Red: "this event isn't signed".
    func testASignatureThatWaitsForRoomIsNoMissingOne() async throws {
        let keys = FakeKeyService(chain: try TestAttestationChain())
        EvidenceSignatureFile.noteLaunchQuestionAnswered()
        let phone = Phone(keys)
        let isCertified = await Item265Rig.waitUntil(timeout: 20) { phone.lastKey != nil }
        XCTAssertTrue(isCertified, "a control")
        let place = phone.store.evidenceSignaturesURL, files = FileManager.default
        await keys.holdNextAssertion()
        let event = phone.add(entry(1))
        let isHeld = await comes { await keys.assertionRequests == 1 }
        XCTAssertTrue(isHeld, "a control")
        try files.setAttributes([.posixPermissions: 0o444], ofItemAtPath: place.path)
        await keys.releaseHeldAssertion()
        try await Task.sleep(for: .milliseconds(300))
        let without = await phone.readiness(event)
        XCTAssertEqual(without, .notNow, "no room")
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: place.path)
        let with = await phone.readiness(event)
        XCTAssertEqual(with, .ready)
        XCTAssertTrue(phone.signed(event))
    }

    /// A first start without a connection, and one event recorded then. Malinois comes to the front with a connection, and nothing more is recorded: the event is signed
    /// with the certificate, and a share has its ZIP. What the log held as Apple was first asked never is. Red: it was signed only once something else was recorded.
    func testWhatWaitedForTheFirstKeyIsSignedAsSoonAsThereIsOne() async throws {
        let keys = FakeKeyService(chain: try TestAttestationChain(), attestFailures: [DCError(.serverUnavailable)])
        EvidenceSignatureFile.noteLaunchQuestionAnswered()
        let earlier = EventStore(), old = earlier.add(entry(1))
        earlier.drainIOForTesting()
        let phone = Phone(keys)
        let isAsked = await comes { await keys.attestRequests.count == 1 }
        XCTAssertTrue(isAsked, "a control")
        try await Task.sleep(for: .milliseconds(200))
        let event = phone.add(entry(2))
        phone.store.drainIOForTesting()
        try await Task.sleep(for: .milliseconds(300))
        let without = await phone.readiness(event)
        XCTAssertEqual(without, .notSigned, "a control: no key yet")
        phone.comesToTheFront()
        let isSigned = await Item265Rig.waitUntil(timeout: 5) { phone.signed(event) }
        XCTAssertTrue(isSigned)
        let (with, ofTheOld) = (await phone.readiness(event), await phone.readiness(old))
        XCTAssertEqual(with, .ready)
        XCTAssertEqual(ofTheOld, .notSigned, "what was there before never is")
    }

    /// An event is shared in the moment in which it is being signed: that is "not now", since a share right after it has the ZIP. An event that is never signed is "not
    /// signed" then too. Red: "this event isn't signed".
    func testAnEventThatIsBeingSignedIsNoUnsignedOne() async throws {
        let keys = FakeKeyService(chain: try TestAttestationChain())
        EvidenceSignatureFile.noteLaunchQuestionAnswered()
        let earlier = EventStore(), old = earlier.add(entry(1))
        earlier.drainIOForTesting()
        let phone = Phone(keys)
        let isCertified = await Item265Rig.waitUntil(timeout: 20) { phone.lastKey != nil }
        XCTAssertTrue(isCertified, "a control")
        await keys.holdNextAssertion()
        let event = phone.add(entry(2))
        let isHeld = await comes { await keys.assertionRequests == 1 }
        XCTAssertTrue(isHeld, "a control")
        let (meanwhile, ofTheOld) = (await phone.readiness(event), await phone.readiness(old))
        XCTAssertEqual(meanwhile, .notNow)
        XCTAssertEqual(ofTheOld, .notSigned)
        await keys.releaseHeldAssertion()
        let isSigned = await Item265Rig.waitUntil(timeout: 20) { phone.signed(event) }
        XCTAssertTrue(isSigned, "a control")
        let after = await phone.readiness(event)
        XCTAssertEqual(after, .ready)
    }

    // MARK: - Helpers

    /// Whether `condition`, which asks the stand-in for App Attest, comes true within twenty seconds.
    private func comes(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<2_000 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    private func entry(_ minute: Int) -> Event {
        let at = TestApp.date(2026, 10, 31, 2, minute)
        return Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .pending, stateChange: "settingsReset")
    }

    /// The app's log and its signing, from a start on, in the test's folder.
    @MainActor
    private final class Phone {
        let store = EventStore()
        private(set) var said: [String] = []
        private let signing: EvidenceSigning
        private let center = NotificationCenter()

        init(_ keys: FakeKeyService) {
            signing = EvidenceSigning(store: store, keys: keys, center: center, retryAfter: 0)
            signing.writeLines { [weak self] kind, _, _, _ in
                self?.said.append(kind.text)
                return true
            }
        }

        @discardableResult
        func add(_ entry: Event) -> Event { store.add(entry) }
        func readiness(_ event: Event) async -> EvidenceExportReadiness { await signing.signer.exportReadiness(event.id) }
        func comesToTheFront() { center.post(name: UIApplication.didBecomeActiveNotification, object: nil) }

        private var entries: [EvidenceSignatureFile.Entry] { EvidenceSignatureFile(url: store.evidenceSignaturesURL).read() ?? [] }
        var lastKey: Data? { entries.last { $0.kind == .keyCertified }?.key }
        func signed(_ event: Event) -> Bool { entries.contains { $0.kind == .signature && $0.record == event.id } }
    }
}
