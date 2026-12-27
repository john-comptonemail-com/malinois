//
//  Item265RetentionStatementTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 5, part 5 (docs/design/event-log-retention.md; ADR 0114): the signature file's retention
//  statements. Each retention statement names the earlier ones and what they named, and they leave the file, so it has
//  one; a file an earlier version left with several is compacted at the first share, by a statement at the share's
//  time; and an export statement its readers would refuse is not signed. Through the signer, App Attest played by the
//  test's stand-in, each bundle checked by the evidence core's own check. Written before the change, red at that commit
//  (against a compile-only parameter); the control passes on both sides.
//

import DeviceCheck
import XCTest
@testable import Malinois

@MainActor
final class Item265RetentionStatementTests: XCTestCase {

    nonisolated private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Item265Retention-\(UUID().uuidString)")
    nonisolated private var media: URL { folder.appendingPathComponent("Media", isDirectory: true) }
    nonisolated private var out: URL { folder.appendingPathComponent("Out", isDirectory: true) }
    private var file: EvidenceSignatureFile { EvidenceSignatureFile(url: folder.appendingPathComponent(EvidenceSignatureFile.name)) }
    private let signedAt = TestApp.date(2026, 12, 5, 2, 0)
    private var generation = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    // MARK: - One statement in the file

    /// Two retirements: the file has one retention statement, naming the two retired records' counters and the first
    /// statement's; a bundle of a record left checks out, every gap retired. Red: two statements.
    func testTwoRetirementsLeaveOneStatementNamingTheFirst() async throws {
        let (signer, _, chain, _) = try makeSigner()
        var log = await signTrips(signer, count: 4)
        let counters = try recordCounters()
        let gone = [log[3], log[2]]   // the two oldest
        try await retireOldest(signer, &log)
        let firstStatement = try XCTUnwrap(retentions().first?.counter)
        try await retireOldest(signer, &log)
        let statements = retentions()
        XCTAssertEqual(statements.count, 1, "one retention statement")
        let named = Set(statements.first?.retention.retired.flatMap(\.counters).flatMap { Array($0) } ?? [])
        XCTAssertEqual(named, Set(gone.compactMap { counters[$0.id] } + [firstStatement]), "the records and the first statement")
        let made = try await exporter(signer).folder(of: log[0], log: log, in: out)
        let report = try check(try XCTUnwrap(made), chain)
        XCTAssertEqual(report.sequences.first?.missing, [], "every gap accounted for")
        XCTAssertEqual(report.problems, [])
        XCTAssertEqual(report.signatures.filter { isRetention($0.entry) }.count, 1, "the bundle shows one")
    }

    /// A long history over two keys, App Attest losing the first halfway: one statement at the end, well within the
    /// readers' limit, and a bundle the core's check passes for both keys, none of their counters missing. Red: one
    /// statement a retirement.
    func testALongHistoryOverTwoKeysLeavesOneStatement() async throws {
        let (signer, keys, chain, _) = try makeSigner()
        var log = await signTrips(signer, count: 3)
        for n in 0..<300 {
            if n == 150 {   // App Attest lost the first key: the next record's signature is refused, and a new key certified
                let key = try XCTUnwrap(file.read()?.last { $0.kind == .keyCertified }?.key)
                await keys.lose(key.base64EncodedString())
                try await addARecord(signer, &log)
            }
            log.insert(trip(100 + n), at: 0)
            try await retireOldest(signer, &log)
        }
        let entries = try XCTUnwrap(file.read())
        XCTAssertEqual(Set(entries.filter { $0.kind == .keyCertified }.compactMap(\.key)).count, 2, "two keys")
        let statements = retentions()
        XCTAssertEqual(statements.count, 1)
        XCTAssertLessThan(statements.first?.bytes ?? .max, EvidenceJSON.maximumBytes)
        let made = try await exporter(signer).folder(of: log[0], log: log, in: out)
        let report = try check(try XCTUnwrap(made), chain)
        XCTAssertEqual(report.sequences.flatMap(\.missing), [], "none missing on either key")
        XCTAssertEqual(report.problems, [])
    }

    /// A key App Attest lost: the new key's retention statement retires the old key's statement too, and a bundle passes.
    /// Red: both statements stay. The old key signed once more after its own statement, so what that statement named shows as a
    /// gap in every later ZIP unless the new one names it too: an honest iPhone's evidence would be reported as lacking
    /// signatures (BACKLOG 290, the audit's 321).
    func testANewKeysStatementRetiresTheOldKeysStatement() async throws {
        let (signer, keys, chain, _) = try makeSigner()
        var log = await signTrips(signer, count: 3)
        try await retireOldest(signer, &log)
        try await addARecord(signer, &log)   // signed with the old key, after its statement
        let oldKey = try XCTUnwrap(file.read()?.first { $0.kind == .keyCertified }?.key)
        await keys.lose(oldKey.base64EncodedString())
        try await addARecord(signer, &log)   // its signature refused: a new key certified
        try await addARecord(signer, &log)   // signed with the new key
        try await retireOldest(signer, &log)
        let statements = retentions()
        XCTAssertEqual(statements.count, 1)
        XCTAssertNotEqual(statements.first?.key, oldKey, "the new key's")
        let made = try await exporter(signer).folder(of: log[0], log: log, in: out)
        let report = try check(try XCTUnwrap(made), chain)
        XCTAssertEqual(report.sequences.flatMap(\.missing), [])
        XCTAssertEqual(report.problems, [])
    }

    // MARK: - A file an earlier version left (-11)

    /// A file 1.14 left with two retention statements, its last removal days before the share: the first share signs one
    /// that names them, at the share's time, and they leave the file; the bundle shows one and checks out. No unkept
    /// statement is signed for it (a control). Red: both statements, with their times, in the file and the bundle.
    func testAnEarlierVersionsStatementsAreCompactedAtTheFirstShare() async throws {
        let (signer, keys, chain, time) = try makeSigner()
        let log = await signTrips(signer, count: 5)
        let counters = try recordCounters()
        let key = try XCTUnwrap(file.read()?.first { $0.kind == .keyCertified }?.key)
        for retired in log.suffix(2) {   // as 1.14 retired them: a statement each, their signatures dropped
            let counter = try XCTUnwrap(counters[retired.id])
            try await signByHand(.retention(EvidenceForm.Retention(signedAt: 1, app: "1.14 (92)", retired: [
                EvidenceForm.Retired(keyID: key, counters: [counter...counter])])), key: key, keys: keys)
            XCTAssertTrue(file.dropSignatures { $0.record == retired.id })
        }
        XCTAssertEqual(retentions().count, 2, "as 1.14 left the file")
        time.advance(5 * 86_400)   // the share, days after the last removal
        let relaunched = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.15 (93)", now: { time.now },
                                        retryAfter: 0)
        let left = Array(log.prefix(3))
        await relaunched.logWritten(generation: 1, events: left)
        let made = try await exporter(relaunched).folder(of: left[0], log: left, in: out)
        let bundle = try XCTUnwrap(made)
        let statements = retentions()
        XCTAssertEqual(statements.count, 1, "one, naming the others")
        XCTAssertEqual(statements.first?.retention.signedAt, EvidenceForm.milliseconds(since1970: time.now), "the share's time")
        let report = try check(bundle, chain)
        XCTAssertEqual(report.signatures.filter { isRetention($0.entry) }.count, 1)
        XCTAssertEqual(report.sequences.first?.missing, [])
        XCTAssertEqual(report.problems, [])
        XCTAssertFalse(try XCTUnwrap(file.read()).contains { entry in
            if case .unkept? = entry.statement.flatMap({ try? EvidenceForm.read($0) }) { return true }
            return false
        }, "no unkept statement")
        _ = signer
    }

    /// App Attest lost the key (a restore from a backup), found at the first share's compaction: a new key, the compaction
    /// signed with it, then the export statement; the bundle shows one retention statement, the new key's, and checks out
    /// (the end look's gpt6.2-astra-9 and Gemini 4 Neon-1). Red: no bundle.
    func testAKeyLostAtTheFirstSharesCompactionIsRenewedAndTheShareHasItsBundle() async throws {
        let (signer, keys, chain, time) = try makeSigner()
        let (relaunched, left, key) = try await anEarlierVersionsFile(signer, keys, time)
        await keys.lose(key.base64EncodedString())
        let made = try await exporter(relaunched).folder(of: left[0], log: left, in: out)
        let bundle = try XCTUnwrap(made, "the first share's bundle")
        let statements = retentions()
        XCTAssertEqual(statements.count, 1, "one, naming the others")
        XCTAssertNotEqual(statements.first?.key, key, "the new key's")
        let report = try check(bundle, chain)
        XCTAssertEqual(report.signatures.filter { isRetention($0.entry) }.count, 1)
        XCTAssertEqual(report.sequences.flatMap(\.missing), [])
        XCTAssertEqual(report.problems, [])
    }

    /// The compaction's signature fails while the key stays: no bundle, so no ZIP shows the earlier statements and their
    /// times; the next share compacts and has its bundle, showing one (the end look's gpt6.2-astra-1). Red: the first share
    /// went on, both earlier statements in its bundle.
    func testAFailedCompactionGivesNoBundleAndTheNextShareCompacts() async throws {
        let (signer, keys, chain, time) = try makeSigner()
        let (relaunched, left, _) = try await anEarlierVersionsFile(signer, keys, time)
        await keys.failNextAssertions([DCError(.serverUnavailable)])
        let first = try await exporter(relaunched).folder(of: left[0], log: left, in: out)
        XCTAssertNil(first, "no bundle while the earlier statements are in the file")
        XCTAssertEqual(retentions().count, 2, "the file as it was")
        let again = folder.appendingPathComponent("Again", isDirectory: true)
        try FileManager.default.createDirectory(at: again, withIntermediateDirectories: true)
        let next = try await exporter(relaunched).folder(of: left[0], log: left, in: again)
        let bundle = try XCTUnwrap(next, "the next share's bundle")
        XCTAssertEqual(retentions().count, 1)
        let report = try check(bundle, chain)
        XCTAssertEqual(report.signatures.filter { isRetention($0.entry) }.count, 1, "one shown")
        XCTAssertEqual(report.problems, [])
    }

    // MARK: - An export its readers would refuse

    /// An export statement over the readers' limit is not signed: no counter spent, and Share goes without the signed ZIP.
    /// Red: signed, and refused by every reader.
    func testAnExportStatementOverTheReadersLimitIsNotSigned() async throws {
        let (signer, keys, _, _) = try makeSigner(maximumStatementBytes: 100)
        let log = await signTrips(signer, count: 3)
        let signatures = file.read()?.filter { $0.kind == .signature }.count
        let asked = await keys.assertionRequests
        let made = try await exporter(signer).folder(of: log[0], log: log, in: out)
        XCTAssertNil(made, "no signed ZIP")
        XCTAssertEqual(file.read()?.filter { $0.kind == .signature }.count, signatures, "nothing signed")
        let askedAfter = await keys.assertionRequests
        XCTAssertEqual(askedAfter, asked, "no counter spent")
    }

    // MARK: - Helpers

    private struct Statement {
        let key: Data?
        let counter: UInt32?
        let retention: EvidenceForm.Retention
        let bytes: Int
    }

    /// The file's retention statements, in its order.
    private func retentions() -> [Statement] {
        (file.read() ?? []).compactMap { entry in
            guard entry.kind == .signature, let bytes = entry.statement,
                  case .retention(let retention)? = try? EvidenceForm.read(bytes) else { return nil }
            return Statement(key: entry.key, counter: counter(of: entry), retention: retention, bytes: bytes.count)
        }
    }

    private func isRetention(_ entry: EvidenceSignedEntry?) -> Bool {
        if case .retention? = entry?.statement { return true }
        return false
    }

    /// Each record's signature counter, as the file has them now.
    private func recordCounters() throws -> [UUID: UInt32] {
        var counters: [UUID: UInt32] = [:]
        for entry in try XCTUnwrap(file.read()) where entry.kind == .signature {
            if let record = entry.record, let counter = counter(of: entry) { counters[record] = counter }
        }
        return counters
    }

    private func counter(of entry: EvidenceSignatureFile.Entry) -> UInt32? {
        guard let assertion = entry.assertion, let object = try? EvidenceCBOR.decode(assertion),
              let data = object["authenticatorData"]?.bytesValue else { return nil }
        return try? EvidenceAuthenticatorData.assertion(data).counter
    }

    /// Signs `statement` with `key` as the signer would, and appends its line, naming no record.
    private func signByHand(_ statement: EvidenceForm.Statement, key: Data, keys: FakeKeyService) async throws {
        let bytes = EvidenceForm.bytes(statement)
        let assertion = try await keys.generateAssertion(key.base64EncodedString(), clientDataHash: EvidenceHash.sha256(bytes))
        XCTAssertTrue(file.append(EvidenceSignatureFile.Entry(kind: .signature, key: key, statement: bytes, assertion: assertion)))
    }

    /// A file 1.14 left: five trips signed, the two oldest retired by a statement each, their signatures dropped; the
    /// signer launched again days later on the three left. Returns it, the log left and the key.
    private func anEarlierVersionsFile(_ signer: EvidenceSigner, _ keys: FakeKeyService, _ time: TestClock) async throws
        -> (EvidenceSigner, [Event], Data) {
        let log = await signTrips(signer, count: 5)
        let counters = try recordCounters()
        let key = try XCTUnwrap(file.read()?.first { $0.kind == .keyCertified }?.key)
        for retired in log.suffix(2) {
            let counter = try XCTUnwrap(counters[retired.id])
            try await signByHand(.retention(EvidenceForm.Retention(signedAt: 1, app: "1.14 (92)", retired: [
                EvidenceForm.Retired(keyID: key, counters: [counter...counter])])), key: key, keys: keys)
            XCTAssertTrue(file.dropSignatures { $0.record == retired.id })
        }
        XCTAssertEqual(retentions().count, 2, "as 1.14 left the file")
        time.advance(5 * 86_400)
        let relaunched = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.15 (93)", now: { time.now },
                                        retryAfter: 0)
        let left = Array(log.prefix(3))
        await relaunched.logWritten(generation: 1, events: left)
        return (relaunched, left, key)
    }

    /// `count` trips, signed once each, the newest first, as the log holds them.
    private func signTrips(_ signer: EvidenceSigner, count: Int) async -> [Event] {
        await signer.certifyIfNeeded(records: [])
        let log = (0..<count).map { trip($0) }.reversed().map { $0 }
        generation += 1
        await signer.logWritten(generation: generation, events: log)
        return log
    }

    /// A new trip in the log, signed by the next write.
    private func addARecord(_ signer: EvidenceSigner, _ log: inout [Event]) async throws {
        log.insert(trip(10_000 + log.count + generation), at: 0)
        generation += 1
        await signer.logWritten(generation: generation, events: log)
    }

    /// The log's limit retires the oldest record of `log` (newest first), its new records signed in the same write.
    private func retireOldest(_ signer: EvidenceSigner, _ log: inout [Event]) async throws {
        let gone = try XCTUnwrap(log.popLast())
        generation += 1
        await signer.logWritten(generation: generation, events: log, limitRemoved: [gone.id: gone.evidenceIdentity])
    }

    private func makeSigner(maximumStatementBytes: Int = EvidenceJSON.maximumBytes) throws
        -> (EvidenceSigner, FakeKeyService, TestAttestationChain, TestClock) {
        let chain = try TestAttestationChain()
        let keys = FakeKeyService(chain: chain)
        let time = TestClock(signedAt)
        let signer = EvidenceSigner(file: file, keys: keys, mediaDirectory: media, app: "1.15 (93)", now: { time.now },
                                    retryAfter: 0, maximumStatementBytes: maximumStatementBytes)
        return (signer, keys, chain, time)
    }

    private func exporter(_ signer: EvidenceSigner) -> EvidenceExporter {
        EvidenceExporter(signer: signer, mediaDirectory: media, temporaryDirectory: out)
    }

    private func check(_ bundle: URL, _ chain: TestAttestationChain) throws -> EvidenceBundle.Report {
        try EvidenceBundle.check(bundle, appID: TestApp.id, roots: [chain.rootDER])
    }

    private func trip(_ minute: Int) -> Event {
        let start = TestApp.date(2026, 12, 5, 1, 0).addingTimeInterval(Double(minute) * 60)
        return Event(startDate: start, endDate: start.addingTimeInterval(5), triggeredSensors: [.motion], motionTrace: [0.5, 1.5])
    }
}
