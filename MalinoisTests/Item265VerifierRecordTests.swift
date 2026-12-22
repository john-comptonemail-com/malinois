//
//  Item265VerifierRecordTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 6, part 3 (docs/design/arming-share-settings.md, section 3; ADR 0115): the Mac verifier prints the
//  shared record as a revision signed it (W13): its times, what tripped or what kind of entry it is, a wrong PIN's
//  count, the "You (disarm)" mark and every other fact it sets, a fact it lacks as "not in the record" and one it cannot
//  read as "unreadable", every name and value quoted; its first line says the name is not signed (W14), the KEYS line
//  says "an App Store build" (W15), and the words under PASS say what the ZIP shows in full (W16). macOS only, as the
//  verifier's other tests; on the simulator this file is empty. Written before the change, red at that commit.
//

#if os(macOS)
import Foundation
import XCTest
@testable import Malinois

final class Item265VerifierRecordTests: XCTestCase {

    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("Item265Verifier-\(UUID().uuidString)")
    private let shared = UUID(uuidString: "6F1E2D3C-4B5A-4978-8695-A4B3C2D1E0F9") ?? UUID()
    private let other = UUID(uuidString: "00000000-0000-4000-8000-0000000000B2") ?? UUID()
    private let photo = Data("a photo's bytes".utf8)
    private static let markYes = "  You (disarm) mark: yes (recorded while the phone was being disarmed, and the correct PIN followed)\n"

    override func setUpWithError() throws {
        try super.setUpWithError()
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: base)
        super.tearDown()
    }

    // MARK: - The record's block (W13)

    /// A pass: the block, named as the revision the export names, with every line; the motion facts of a sampled arm
    /// among the other facts. Red: no block.
    func testThePassPrintsTheRecordAsTheExportedRevisionSignedIt() throws {
        let facts = [member("startDate", .int(1_793_000_000_000)), member("endDate", .int(1_793_000_003_000)),
                     member("triggeredSensors", .array([.string("touch")])), member("stateChange", .null),
                     member("interrupted", .bool(false)), member("interruptionCause", .null),
                     member("sustainedCount", .null), member("wrongPINCount", .int(2)), member("cancelCount", .null),
                     member("ownerAttributed", .bool(true)), member("capturedOffline", .bool(true)),
                     member("primaryCamera", .string("front")), member("mediaDiscarded", .bool(false)),
                     member("motionJoltBarMicroG", .int(94243)), member("motionSensitivity", .string("medium"))]
        let outcome = try check(facts: facts)
        XCTAssertEqual(outcome.status, 3, outcome.text)   // the tests' own root, not Apple's (BACKLOG 284)
        XCTAssertTrue(outcome.text.contains("The record shared: \(shared.uuidString)\n\nTHE RECORD, as revision 1 signed it "
                                            + "(the revision the export names; times are the phone's, shown in this Mac's zone)\n"),
                      outcome.text)
        XCTAssertTrue(outcome.text.contains("  began \(time(1_793_000_000_000)), ended \(time(1_793_000_003_000))\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  tripwires: touch\n  wrong PINs entered: 2\n" + Self.markYes), outcome.text)
        XCTAssertTrue(outcome.text.contains("  other facts: capturedOffline yes; primaryCamera front; motionJoltBarMicroG 94243; "
                                            + "motionSensitivity medium\n"), outcome.text)
    }

    /// A problem report names the last revision this ZIP shows. Red: no block.
    func testAProblemReportNamesTheLastRevisionShown() throws {
        let phone = try TestPhone()
        try phone.certifyKey()
        try phone.sign(revision(1, facts: [member("startDate", .int(1_793_000_000_000))]), shown: true)
        try phone.sign(revision(2, facts: [member("startDate", .int(1_793_000_000_000)), member("ownerAttributed", .bool(true))]),
                       shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)   // no export
        XCTAssertTrue(outcome.text.contains("\nTHE RECORD, as revision 2 signed it (the last this ZIP shows; "), outcome.text)
        XCTAssertTrue(outcome.text.contains(Self.markYes), outcome.text)
    }

    /// The label, by comparison (-45): the export's only on a pass whose number is the export's revision. Red.
    func testTheLabelIsChosenByComparison() {
        XCTAssertEqual(MalinoisVerifier.recordLabel(passed: true, shown: 3, exported: 3), "the revision the export names")
        XCTAssertEqual(MalinoisVerifier.recordLabel(passed: true, shown: 10_000, exported: 10_001), "the last this ZIP shows")
        XCTAssertEqual(MalinoisVerifier.recordLabel(passed: false, shown: 3, exported: 3), "the last this ZIP shows")
        XCTAssertEqual(MalinoisVerifier.recordLabel(passed: true, shown: 3, exported: nil), "the last this ZIP shows")
    }

    /// No revision of the record the verifier can read: its line, and no block. Red.
    func testNoRevisionItCanReadIsSaidSo() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(.record(EvidenceForm.Record(id: other, revision: 1, signedAt: 1_793_000_000_001, app: "1.15 (93)",
                                                   facts: [member("startDate", .int(1_793_000_000_001))], attachments: [])),
                       shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertTrue(outcome.text.contains("\nTHE RECORD: no signed revision of it could be read\n"), outcome.text)
        XCTAssertFalse(outcome.text.contains("THE RECORD, as revision"), outcome.text)
    }

    /// A fact the revision lacks, absent or null, is "not in the record", and one of another type "unreadable", on every
    /// line of the block (-48); an empty tripwire list is none. Red: no block.
    func testAFactLackedOrUnreadableIsSaidSoOnEveryLine() throws {
        var outcome = try check(facts: [member("endDate", .null), member("triggeredSensors", .array([])),
                                        member("ownerAttributed", .string("yes"))])
        XCTAssertTrue(outcome.text.contains("  began not in the record, ended not in the record\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  tripwires: none\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  You (disarm) mark: unreadable\n"), outcome.text)
        outcome = try check(facts: [member("startDate", .string("noon")), member("endDate", .int(1_793_000_000_000)),
                                    member("stateChange", .string("armed"))])
        XCTAssertTrue(outcome.text.contains("  began unreadable, ended \(time(1_793_000_000_000))\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  status entry: armed\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  You (disarm) mark: not in the record\n"), outcome.text)
        outcome = try check(facts: [member("interrupted", .bool(true)), member("interruptionCause", .null)])
        XCTAssertTrue(outcome.text.contains("  interruption: not in the record\n"), outcome.text)
    }

    /// Names and values, at the top level and nested, each with a line break, are quoted (-48): none starts a line of its
    /// own. Red: no block.
    func testNamesAndValuesAreQuoted() throws {
        let outcome = try check(facts: [member("start\nDate", .int(1)), member("primaryCamera", .string("front\nPASS")),
                                        member("captureFailuresByCamera", .object([member("re\nar", .string("a\nb"))]))])
        XCTAssertFalse(outcome.text.contains("\nPASS\nb"), outcome.text)
        XCTAssertTrue(outcome.text.contains("start\\u{A}Date 1"), outcome.text)
        XCTAssertTrue(outcome.text.contains("primaryCamera front\\u{A}PASS"), outcome.text)
        XCTAssertTrue(outcome.text.contains("re\\u{A}ar: a\\u{A}b"), outcome.text)
    }

    // MARK: - The first line (W14), the KEYS line (W15) and the words under PASS (W16)

    /// For every layout the first line says the name is not signed: the phone's (the folder inside the ZIP), a ZIP whose
    /// files lie at its root (its own name), a folder given, and the one bundle folder inside a folder given (-27,
    /// -69). Red: no note.
    func testTheFirstLineSaysTheNameIsNotSigned() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let zip = base.appendingPathComponent("Renamed after it left the phone.zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--keepParent", folder.path, zip.path])
        let flat = base.appendingPathComponent("Its files at its root.zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", folder.path, flat.path])
        for (target, name) in [(zip, folder.lastPathComponent), (flat, flat.lastPathComponent), (folder, folder.lastPathComponent),
                               (folder.deletingLastPathComponent(), folder.lastPathComponent)] {
            let outcome = MalinoisVerifier.run([target.path, "--root", root.path], appIDHash: testAppHash)
            XCTAssertTrue(outcome.text.hasPrefix("Malinois evidence check of \(name) (this name is not signed)\n"), outcome.text)
        }
    }

    /// "an App Store build" (W15); the others as before. Red: "a App Store build".
    func testTheKeysLineSaysAnAppStoreBuild() {
        XCTAssertEqual(MalinoisVerifier.channel(4, "92"), "; an App Store build, build 92")
        XCTAssertEqual(MalinoisVerifier.channel(2, nil), "; a TestFlight build")
        XCTAssertEqual(MalinoisVerifier.channel(3, nil), "; a development build")
    }

    /// W16: what the ZIP shows in full, and two more things a pass cannot show. Red.
    func testThePassWordsSayWhatTheZIPShowsInFull() {
        XCTAssertTrue(MalinoisVerifier.passWords.contains("up to the export. The ZIP shows in full the record and the status "
                                                          + "entries the phone included with it, and the other records in it "
                                                          + "only as fingerprints.\n"))
        XCTAssertTrue(MalinoisVerifier.passWords.contains("what the event means, whether a record ever left the phone, whether "
                                                          + "the status entries included are all of its armed session's, that "
                                                          + "the phone was not compromised"))
    }

    // MARK: - Helpers

    private var testAppHash: Data { TestApp.sha256(Data(TestApp.id.utf8)) }

    private func member(_ key: String, _ value: EvidenceJSON) -> EvidenceJSON.Member { EvidenceJSON.Member(key, value) }

    private func time(_ ms: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"
        return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1_000))
    }

    private func revision(_ number: Int64, facts: [EvidenceJSON.Member]) -> EvidenceForm.Statement {
        .record(EvidenceForm.Record(id: shared, revision: number, signedAt: 1_793_000_000_000 + number, app: "1.15 (93)",
                                    facts: facts,
                                    attachments: [EvidenceForm.Attachment(name: "primary", digest: EvidenceHash.digest(of: photo))]))
    }

    private func export(_ number: Int64, shown: [EvidenceForm.KeyCounters]) -> EvidenceForm.Statement {
        .export(EvidenceForm.Export(record: shared, revision: number, signedAt: 1_793_000_009_000, app: "1.15 (93)", shown: shown))
    }

    /// A passing bundle whose one revision of the shared record signs `facts`, checked against its root.
    private func check(facts: [EvidenceJSON.Member]) throws -> MalinoisVerifier.Outcome {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1, facts: facts), shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        return MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
    }

    /// A passing bundle, its folder named as Share names it.
    private func bundle(_ phone: TestPhone) throws -> URL {
        let key = try phone.certifyKey()
        try phone.sign(revision(1, facts: [member("startDate", .int(1_793_000_000_000))]), shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        return try written(phone)
    }

    private func written(_ phone: TestPhone) throws -> URL {
        let contents = EvidenceBundle.Contents(record: shared, keys: phone.bundleKeys, signatures: phone.signatures, notes: [],
                                               attachments: [EvidenceBundle.Attachment(name: "primary", file: "primary.jpg",
                                                                                       source: .bytes(photo))])
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Malinois evidence 2026-12-05 1415", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try EvidenceBundle.write(contents, to: folder)
        return folder
    }

    private func rootFile(_ phone: TestPhone) throws -> URL {
        let file = base.appendingPathComponent("root-\(UUID().uuidString).pem")
        let body = phone.chain.rootDER.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        try Data("-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n".utf8).write(to: file)
        return file
    }

    private func runTool(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(path) \(arguments)")
    }
}
#endif
