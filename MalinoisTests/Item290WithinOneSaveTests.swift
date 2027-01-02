//
//  Item290WithinOneSaveTests.swift
//  MalinoisTests
//
//  What the log's limit has taken, as the signer hears it with each save. An entry that came after a save was made, and that the limit took before the signer heard of
//  that save, was ticked off as never signed. The next save still had it, so it was signed; a later one hadn't, and nobody knew any more that the limit had taken it:
//  the log said in red that a signed entry is gone, and every later ZIP had a problem, though nothing was wrong. It takes more than a hundred entries within the time of
//  one save. Found by the random sequences (`Item290SignedSequencesTests`) on 2026-12-29. Here the saves are let go one after another, so no timing decides.
//

import DeviceCheck
import XCTest
@testable import Malinois

@MainActor
final class Item290WithinOneSaveTests: XCTestCase {
    private var time = TestApp.date(2026, 10, 31, 2, 0)

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "Item290WithinOneSave")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The entry came after the save of another entry, and a hundred more came before the signer had heard of that save.
    func testAnEntryThatCameAndWentWithinOneSaveIsNotSaidToBeGone() async throws {
        let phone = Phone(FakeKeyService(chain: try TestAttestationChain()))
        defer { phone.letAllSavesGo() }
        try await comes("Apple certifies the key - a control") { phone.entries.contains { $0.kind == .keyCertified } }
        phone.holdSaves()
        let first = add(to: phone)
        try await aBurst(on: phone, after: first) { phone.letGo(1) }
    }

    /// The same as Malinois starts: the signer hears of the log as it was read, and by then the entry has come and gone.
    func testAnEntryThatCameAndWentAsMalinoisStartedIsNotSaidToBeGone() async throws {
        let keys = FakeKeyService(chain: try TestAttestationChain())
        let before = Phone(keys)
        try await comes("Apple certifies the key - a control") { before.entries.contains { $0.kind == .keyCertified } }
        await keys.failNextAssertions([DCError(.serverUnavailable)])
        let first = add(to: before)   // not signed yet, so that the next start's first look at the log shows by its signature
        try await settled(before)
        XCTAssertFalse(before.signed(first), "a control")

        let phone = Phone(keys)
        defer { phone.letAllSavesGo() }
        phone.holdSaves()
        try await aBurst(on: phone, after: first) {}
    }

    /// Malinois ended after the note of what the limit takes and before the save of the log without it: the log still has an entry under that ID, so nothing was taken.
    /// If it isn't the one that was signed, the signed one is gone, and is said to be. A start's first save, which brings back an entry from the journal, hands over no
    /// such removal either. A guard: each save has handed over its own removals since 1.18.
    func testAStartsFirstSaveHasNoRemovalOfAnEntryThatTheLogStillHas() async throws {
        try KeychainTestEntitlement.require()
        let keys = FakeKeyService(chain: try TestAttestationChain())
        let before = Phone(keys)
        try await comes("Apple certifies the key - a control") { before.entries.contains { $0.kind == .keyCertified } }
        let taken = add(to: before)
        try await comes("it is signed - a control") { before.signed(taken) }
        try await settled(before)

        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        let key = try XCTUnwrap(KeychainService.limitRemovalsKey(create: true))
        try EventStore.limitRemovalsData([taken.id: taken.evidenceIdentity], key: key).write(to: root.appendingPathComponent(EventStore.limitRemovalsFileName))
        let changed = entry(taken.id)   // the same entry, by its ID, at another time
        try JSONEncoder().encode([changed]).write(to: root.appendingPathComponent("events.json"))
        let unsaved = entry()
        try XCTUnwrap(EventStore.journalLine(for: unsaved)).write(to: root.appendingPathComponent("events.journal"))

        let phone = Phone(keys)
        try await comes("the entry from the journal is signed - a control") { phone.signed(unsaved) }
        XCTAssertEqual(try phone.namedGone(), [taken.id], "the signed entry is said to be gone")
        XCTAssertFalse(try phone.aStatementNamesWhatTheLimitTook(), "and not to have been taken by the limit")
        XCTAssertEqual(phone.said.count, 1, "the log has its line: \(phone.said)")
    }

    // MARK: - The burst

    /// An entry comes and goes while the signer hears of `first` alone, and then the saves land. `firstIsHeardOf`: what lets the signer hear of it.
    private func aBurst(on phone: Phone, after first: Event, firstIsHeardOf: () -> Void) async throws {
        let queued = phone.savesQueued
        let brief = add(to: phone)
        var last = brief
        for _ in 0..<EventStore.maxAuditEvents { last = add(to: phone) }
        XCTAssertEqual(phone.store.limitRemovals, [first.id, brief.id], "the limit took both before a save had landed - a control")
        firstIsHeardOf()
        try await comes("the signer has heard of the log with the first alone - a control") { phone.signed(first) }

        // The saves with the short-lived entry in them: all but the last two, which are without the first, and without both.
        let journal = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("events.journal")
        phone.letGo(phone.savesQueued - queued - 2)
        try await comes("it was in a save, so it is signed - a control") { phone.signed(brief) }
        try await comes("its line has left the journal - a control") {
            (try? Data(contentsOf: journal)).map { !$0.contains(Data(brief.id.uuidString.utf8)) } ?? true
        }
        try await Task.sleep(for: .milliseconds(100))   // and what the store keeps for as long as the line is there
        phone.letGo(2)
        try await comes("the last save has been heard of - a control") { phone.signed(last) }
        XCTAssertEqual(try phone.namedGone(), [], "nothing is said to be gone")
        XCTAssertEqual(phone.said, [], "nor does the log say so")
        XCTAssertTrue(try phone.aStatementNamesWhatTheLimitTook(), "the limit took both, and a statement says so")
        XCTAssertFalse(phone.signed(first) || phone.signed(brief), "it has their signatures, which have left the file")
        try await comes("and the store may forget them") { phone.store.limitRemovals.isEmpty }
    }

    // MARK: - Helpers

    private func entry(_ id: UUID = UUID()) -> Event {
        time += 60
        return Event(id: id, startDate: time, endDate: time, triggeredSensors: [], cloudSyncState: .pending, stateChange: "settingsReset")
    }

    private func add(to phone: Phone) -> Event {
        let entry = entry()
        phone.savesQueued += 1
        return phone.store.add(entry)
    }

    /// Its saves have landed, and the signer has heard of them.
    private func settled(_ phone: Phone) async throws {
        phone.store.drainIOForTesting()
        try await Task.sleep(for: .milliseconds(200))
    }

    private func comes(_ what: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        let came = await Item265Rig.waitUntil(timeout: 20, condition)
        XCTAssertTrue(came, what, line: line)
        if !came { throw XCTestError(.timeoutWhileWaiting) }   // what follows would only say it again
    }

    /// The app's log and its signing, from a start on, in the test's folder.
    @MainActor
    private final class Phone {
        let store: EventStore
        var savesQueued = 0
        private(set) var said: [String] = []
        private let signing: EvidenceSigning
        private let switches = EventStore.SwitchesForTesting()
        private let gate = DispatchSemaphore(value: 0)

        init(_ keys: FakeKeyService) {
            store = EventStore(switchesForTesting: switches)
            signing = EvidenceSigning(store: store, keys: keys, center: NotificationCenter(), retryAfter: 0)
            signing.writeLines { [weak self] kind, _, _, _ in
                self?.said.append(kind.text)
                return true
            }
        }

        /// From here on each save of the log waits for its turn (`letGo`).
        func holdSaves() { switches.logSaveBegins = { [gate] in gate.wait() } }
        func letGo(_ saves: Int) { for _ in 0..<saves { gate.signal() } }
        func letAllSavesGo() {
            switches.logSaveBegins = nil
            letGo(2 * EventStore.maxAuditEvents)
            store.drainIOForTesting()
        }

        var entries: [EvidenceSignatureFile.Entry] { EvidenceSignatureFile(url: store.evidenceSignaturesURL).read() ?? [] }
        func signed(_ event: Event) -> Bool { entries.contains { $0.kind == .signature && $0.record == event.id } }

        private func statements() throws -> [EvidenceForm.Statement] {
            try entries.filter { $0.kind == .signature }.compactMap(\.statement).map { try EvidenceForm.read($0) }
        }

        /// The entries that a statement says have left the log otherwise than by its limit.
        func namedGone() throws -> [UUID] {
            try statements().flatMap { statement -> [UUID] in
                if case .absence(let gone) = statement { return gone.records.map(\.id) }
                return []
            }
        }

        func aStatementNamesWhatTheLimitTook() throws -> Bool {
            try statements().contains { if case .retention = $0 { true } else { false } }
        }
    }
}
