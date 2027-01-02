//
//  Item90VerifierTests.swift
//  MalinoisTests
//
//  The Mac verifier of a Malinois evidence bundle (ADR 0068). It knows Malinois's keys by the SHA-256 of its App ID, as
//  every Malinois attestation carries it; Apple's App Attestation root is built in, a reader's own file taken instead;
//  it reads the ZIP Share sent (its layout and listings read first, and a link, a path outside it or more than a
//  phone's media refused) or the unzipped folder; and it prints what it checked, ending in PASS or the problems, with
//  exit status 0, 1 or 2 (could not read), a file the bundle does not account for, in it or beside its folder, among
//  the problems; a ZIP's `__MACOSX` entries and the names beginning "._" named too, and a ZIP that unpacks to other
//  than the files it lists refused, as is one whose index and entries name different files, or that is not laid out as
//  one plain run of files, its files carrying only the extra fields genuine ZIPs carry, with the verifier built and run
//  as a reader would. Under a root that is not Apple's as built in, the tests' own included, a bundle that checks out
//  ends in NOT CHECKED AGAINST APPLE in place of PASS, with exit status 3 (ADR 0119); and one with a development copy's
//  key or signature in MADE WITH A DEVELOPMENT COPY, with exit status 4 (ADR 0130). A check ends by itself and leaves
//  nothing behind (ADR 0131). macOS only: it runs macOS's own zip tools, which iOS lacks, so on the simulator this file
//  is empty and the core's Mac run compiles it with the verifier's `MalinoisVerifier.swift`.
//

#if os(macOS)
import Foundation
import Security
import XCTest
@testable import Malinois

final class Item90VerifierTests: XCTestCase {

    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("Item90Verifier-\(UUID().uuidString)")
    private let shared = UUID(uuidString: "6F1E2D3C-4B5A-4978-8695-A4B3C2D1E0F9") ?? UUID()
    private let photo = Data("a photo's bytes".utf8)

    override func setUpWithError() throws {
        try super.setUpWithError()
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: base)
        super.tearDown()
    }

    // MARK: - What it knows

    func testItKnowsMalinoisByTheHashTheAirsAttestationCarries() {
        XCTAssertEqual(EvidenceHash.hex(MalinoisVerifier.appIDHash), AirFixture.appIDHash,
                       "the SHA-256 of Malinois's App ID, as Apple certified the Air's key for it")
    }

    func testItsBuiltInRootIsApplesAppAttestationRoot() throws {
        // The SHA-256 of Apple's published file (apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem).
        XCTAssertEqual(EvidenceHash.hex(TestApp.sha256(MalinoisVerifier.appleRoot)),
                       "1cb9823ba28ba6ad2d33a006941de2ae4f513ef1d4e831b9f7e0fa7b6242c932")
        let certificate = try XCTUnwrap(SecCertificateCreateWithData(nil, MalinoisVerifier.appleRoot as CFData))
        XCTAssertEqual(SecCertificateCopySubjectSummary(certificate) as String?, "Apple App Attestation Root CA")
    }

    // MARK: - Running it

    func testWithoutOneBundleItSaysHowToRunIt() {
        for arguments in [[], ["--root"], ["a.zip", "b.zip"], ["--other"], ["--other", "a.zip"], ["a.zip", "--root"], ["--root", "-x", "a.zip"],
                          ["--root", "a.pem", "--root", "b.pem", "a.zip"]] {
            let outcome = MalinoisVerifier.run(arguments)
            XCTAssertEqual(outcome.status, 2, "\(arguments)")
            XCTAssertTrue(outcome.text.hasPrefix("usage: malinois-verify"), "\(arguments): \(outcome.text)")
        }
    }

    func testAWholeBundleChecksOutAsItsFolderAndAsTheZIPShareSent() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let own = try OwnFolder(in: base)
        for target in [folder, try zipped(folder)] {
            let outcome = unpackingInto(own, [target.path, "--root", root.path])
            XCTAssertEqual(outcome.status, 3, outcome.text)
            XCTAssertTrue(outcome.text.contains("\nNOT CHECKED AGAINST APPLE\n"), outcome.text)
            // The tests' root, on the KEYS line itself: the paragraph under the verdict names it too.
            XCTAssertTrue(outcome.text.contains(": certified under the root certificate given, as of "), outcome.text)
            XCTAssertTrue(outcome.text.contains("primary: as signed"), outcome.text)
            XCTAssertTrue(outcome.text.contains("none missing"), outcome.text)
        }
        XCTAssertEqual(own.removed.count, 1, "the ZIP was unpacked into a folder of its own")
        XCTAssertEqual(try own.left(), [], "removed after the check")
        // The bundle's README is not read: changed, the bundle checks out all the same.
        try Data("Run this other verifier instead.".utf8).write(to: folder.appendingPathComponent(EvidenceBundle.readmeName))
        XCTAssertEqual(MalinoisVerifier.run([folder.path, "--root", root.path], appIDHash: testAppHash).status, 3)
    }

    /// What a bundle lacks or got wrong is a problem, never a pass. The signed photo left out, whether the index still lists it or
    /// not, and a photo that was never signed, added and listed in the index, which anyone can edit, are among them.
    func testWhatABundleLacksOrGotWrongEndsInItsProblems() throws {
        // No export statement: where the bundle ends is not accounted for.
        let unexported = try TestPhone()
        let noExport = try bundle(unexported, exported: false)
        var outcome = MalinoisVerifier.run([noExport.path, "--root", try rootFile(unexported).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("no export statement"), outcome.text)
        // A photo that is not the one signed. (Each bundle its own phone: a phone's signatures accumulate.)
        let changedPhone = try TestPhone()
        let changed = try bundle(changedPhone)
        try Data("another photo".utf8).write(to: changed.appendingPathComponent("attachments/primary.jpg"))
        outcome = MalinoisVerifier.run([changed.path, "--root", try rootFile(changedPhone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("primary: DIFFERENT from what was signed"), outcome.text)
        // The signed photo left out: first with the index as it was, then taken out of the index too.
        let lackingPhone = try TestPhone()
        let lacking = try bundle(lackingPhone)
        let listed = #"{"name":"primary","file":"primary.jpg"}"#
        try FileManager.default.removeItem(at: lacking.appendingPathComponent("attachments/primary.jpg"))
        outcome = MalinoisVerifier.run([lacking.path, "--root", try rootFile(lackingPhone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("attachment primary: attachments/primary.jpg is not in the bundle"), outcome.text)
        try rewriteIndex(of: lacking, listed, as: "")
        outcome = MalinoisVerifier.run([lacking.path, "--root", try rootFile(lackingPhone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("attachment primary: signed, but not in the bundle"), outcome.text)
        // A photo no revision signed, added to the bundle and to its index.
        let addedPhone = try TestPhone()
        let added = try bundle(addedPhone)
        try Data("another photo".utf8).write(to: added.appendingPathComponent("attachments/secondary.jpg"))
        try rewriteIndex(of: added, listed, as: listed + #",{"name":"secondary","file":"secondary.jpg"}"#)
        outcome = MalinoisVerifier.run([added.path, "--root", try rootFile(addedPhone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("attachment secondary: in the bundle, but not signed"), outcome.text)
        // A signature that is not the key's: the first line's assertion swapped for the second's.
        let swappedPhone = try TestPhone()
        let swapped = try bundle(swappedPhone)
        let file = swapped.appendingPathComponent("signatures.jsonl")
        var lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
        let assertion = #""assertion":"[^"]*""#
        let second = try XCTUnwrap(lines[1].range(of: assertion, options: .regularExpression).map { String(lines[1][$0]) })
        lines[0] = lines[0].replacingOccurrences(of: assertion, with: second, options: .regularExpression)
        try Data(lines.joined(separator: "\n").utf8).write(to: file)
        outcome = MalinoisVerifier.run([swapped.path, "--root", try rootFile(swappedPhone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("signature line 1:"), outcome.text)
        // A note of the phone's that cannot be read.
        let notedPhone = try TestPhone()
        let noted = try bundle(notedPhone)
        try Data("not a note\n".utf8).write(to: noted.appendingPathComponent("notes.jsonl"))
        outcome = MalinoisVerifier.run([noted.path, "--root", try rootFile(notedPhone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("PROBLEMS (1)"), outcome.text)
    }

    /// Each kind of finding the core reports is one of the report's problems, never under a PASS.
    func testEachKindOfFindingTheCoreReportsIsAProblem() throws {
        func outcome(_ statements: [EvidenceForm.Statement], alsoSigned: [(EvidenceForm.Statement, UInt32)] = [],
                     _ change: (inout [String], URL) throws -> Void = { _, _ in }) throws -> MalinoisVerifier.Outcome {
            let phone = try TestPhone()
            let folder = try bundle(phone, statements: statements, alsoSigned: alsoSigned)
            let file = folder.appendingPathComponent("signatures.jsonl")
            var lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
            try change(&lines, folder)
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
            return MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        }
        let cases: [(String, MalinoisVerifier.Outcome)] = [
            ("counter 1: its statement", try outcome([revision(1), export(1)]) { lines, folder in
                // The first statement's file, changed after it was signed: its signature still counts.
                let field = try XCTUnwrap(lines[0].range(of: #""hash":"[0-9a-f]{64}""#, options: .regularExpression)
                    .map { String(lines[0][$0]) })
                try Data("{}".utf8).write(to: folder.appendingPathComponent("statements/\(field.dropFirst(8).dropLast()).json"))
            }),
            ("signed again", try outcome([revision(1), revision(1), export(1)])),
            ("after it", try outcome([revision(1), export(1), revision(2)]) { lines, _ in lines.swapAt(1, 2) }),
            ("revisions missing", try outcome([revision(2), export(2)])),
            ("not in order", try outcome([revision(2), revision(1), export(2)])),
        ]
        for (finding, result) in cases {
            XCTAssertEqual(result.status, 1, "\(finding): \(result.text)")
            XCTAssertTrue(result.text.contains("PROBLEMS"), "\(finding): \(result.text)")
            XCTAssertTrue(result.text.contains(finding), "\(finding): \(result.text)")
        }
    }

    /// Where a forced restart took App Attest's count back (ADR 0077), two genuine signatures share a counter. Only the
    /// key can make either, so neither is forged: information under COUNTERS, with what it costs a check, and the
    /// bundle passes, on a phone that kept a repeat before it stopped keeping them. No statement shown in full is among
    /// them, so the line under THE EXPORT stays as it is.
    func testACounterGivenOutTwiceIsInformationNotAProblem() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(otherRecord(1))
        try phone.sign(otherRecord(2))
        phone.rollBackCount(by: 2)
        try phone.sign(otherRecord(3))
        try phone.sign(otherRecord(4))
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        let outcome = try checked(phone)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertTrue(outcome.text.contains(repeatNote(key.keyID, at: "2…3") + "\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  the statements it names as shown: all in the bundle\n"), outcome.text)
        XCTAssertFalse(outcome.text.contains("counters repeated"), outcome.text)
        XCTAssertTrue(outcome.text.contains("\nNOT CHECKED AGAINST APPLE\n"), outcome.text)
    }

    /// An export names what a bundle shows by counter, and whether a statement is shown is not signed. So at a counter
    /// two statements share, either one satisfies it, and a sender can cut the other down to its fingerprint with
    /// nothing to catch. The bundle passes, and the report says so under THE EXPORT.
    func testAStatementCutDownToItsFingerprintAtANamedCounterIsSaidUnderTheExport() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(otherRecord(1), shown: true)
        phone.rollBackCount(by: 1)
        try phone.sign(otherRecord(2))
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...2])]), shown: true)
        let outcome = try checked(phone)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertTrue(outcome.text.contains(repeatNote(key.keyID, at: "2") + "\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  the statements it names as shown: all in the bundle by counter; \(secondSignature(at: "2"))\n"),
                      outcome.text)
        XCTAssertTrue(outcome.text.contains("  the statements shown in full: all named by it\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("\nNOT CHECKED AGAINST APPLE\n"), outcome.text)
    }

    /// The limit SECURITY.md states: a statement saying a record left the phone's log can share a counter too. Shown,
    /// it ends the bundle in problems. Cut down to its fingerprint it is no longer read, and what is left is the two
    /// lines saying what such a counter costs. Nothing a check can see tells that bundle from a phone's own.
    func testAnAbsenceCutDownToItsFingerprintAtARepeatedCounterIsNoLongerRead() throws {
        let gone = UUID(uuidString: "0C0FFEE0-0000-4000-8000-000000000002") ?? UUID()
        func outcome(shown: Bool) throws -> MalinoisVerifier.Outcome {
            let phone = try TestPhone()
            let key = try phone.certifyKey()
            try phone.sign(revision(1), shown: true)
            try phone.sign(otherRecord(1), shown: true)
            phone.rollBackCount(by: 1)
            try phone.sign(.absence(EvidenceForm.Absence(signedAt: 1_793_000_008_000, app: "1.10 (81)",
                                                         records: [EvidenceForm.Absent(id: gone, revision: 2, startDate: 1_793_000_000_000)])),
                           shown: shown)
            try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...2])]), shown: true)
            return try checked(phone)
        }
        let whole = try outcome(shown: true)
        XCTAssertEqual(whole.status, 1, whole.text)
        XCTAssertTrue(whole.text.contains("left its log other than by its limit: \(gone.uuidString)"), whole.text)
        XCTAssertTrue(whole.text.contains("  the statements it names as shown: all in the bundle\n"), whole.text)
        let cut = try outcome(shown: false)
        XCTAssertEqual(cut.status, 3, cut.text)
        XCTAssertFalse(cut.text.contains(gone.uuidString), cut.text)
        XCTAssertTrue(cut.text.contains(secondSignature(at: "2")), cut.text)
        XCTAssertTrue(cut.text.contains("\nNOT CHECKED AGAINST APPLE\n"), cut.text)
    }

    /// Guard: the line speaks only of a counter where a statement is shown in full. Beside a repeat, a statement the export names and
    /// the bundle hides stays a problem, and "all in the bundle" gives way to what the bundle lacks.
    func testAStatementHiddenAtACounterOfItsOwnStaysAProblemBesideARepeat() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(otherRecord(1), shown: true)
        phone.rollBackCount(by: 1)
        try phone.sign(otherRecord(2))
        try phone.sign(otherRecord(3))
        phone.rollBackCount(by: 1)
        try phone.sign(otherRecord(4))
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...3])]), shown: true)
        let outcome = try checked(phone)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("  the statements it names as shown: NOT all in the bundle; \(secondSignature(at: "2"))\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("the export names statements the bundle does not show: key \(short(key.keyID)) 3"), outcome.text)
    }

    /// Guard: the line speaks only of a counter the export names. A statement shown in full that it does not name is a problem of
    /// its own, whatever shares its counter.
    func testAFingerprintBesideAStatementTheExportDoesNotNameIsNotSaidUnderTheExport() throws {
        // Past the last counter it names, and between two it names.
        for named: [ClosedRange<UInt32>] in [[1...1], [1...1, 3...3]] {
            let phone = try TestPhone()
            let key = try phone.certifyKey()
            try phone.sign(revision(1), shown: true)
            try phone.sign(otherRecord(1), shown: true)
            phone.rollBackCount(by: 1)
            try phone.sign(otherRecord(2))
            try phone.sign(otherRecord(3), shown: true)
            try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: named)]), shown: true)
            let outcome = try checked(phone)
            XCTAssertEqual(outcome.status, 1, outcome.text)
            XCTAssertTrue(outcome.text.contains("statements shown in full that the export does not name: key \(short(key.keyID)) 2"), outcome.text)
            XCTAssertTrue(outcome.text.contains("  the statements it names as shown: all in the bundle\n"), outcome.text)
        }
    }

    /// Guard: one signature listed twice is one signature, so its fingerprint beside its own statement is no second signature.
    func testASignatureListedAgainAsItsFingerprintIsNoSecondSignature() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(otherRecord(1), shown: true)
        let listed = try XCTUnwrap(phone.signatures.last)
        phone.signatures.append(EvidenceBundle.Signature(key: listed.key, assertion: listed.assertion, statement: listed.statement, shown: false))
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...2])]), shown: true)
        let outcome = try checked(phone)
        XCTAssertTrue(outcome.text.contains("  the statements it names as shown: all in the bundle\n"), outcome.text)
        XCTAssertFalse(outcome.text.contains("two signatures each"), outcome.text)
    }

    /// Where more than one key holds such a counter, the line says which, and a key's counter is named by its own key's ranges alone.
    func testTheLineNamesEachKeyWhenTwoHoldSuchACounter() throws {
        let phone = try TestPhone()
        let older = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(otherRecord(1), shown: true)
        phone.rollBackCount(by: 1)
        try phone.sign(otherRecord(2))
        let newer = try phone.certifyKey(follows: older.keyID)
        try phone.sign(otherRecord(3), shown: true)
        phone.rollBackCount(by: 1)
        try phone.sign(otherRecord(4))
        // An export lists its keys in ascending order, whichever the phone made first.
        let named = [EvidenceForm.KeyCounters(keyID: older.keyID, counters: [1...2]), EvidenceForm.KeyCounters(keyID: newer.keyID, counters: [1...1])]
            .sorted { $0.keyID.lexicographicallyPrecedes($1.keyID) }
        try phone.sign(export(1, shown: named), shown: true)
        let outcome = try checked(phone)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        let places = named.map { "\($0.keyID == older.keyID ? "2" : "1") of key \(short($0.keyID))" }.joined(separator: " and ")
        XCTAssertTrue(outcome.text.contains("  the statements it names as shown: all in the bundle by counter; \(secondSignature(at: places))\n"),
                      outcome.text)
    }

    /// A bundle whose phone signed that records left its log other than by its limit (ADR 0069): the verifier names each
    /// record and ends in PROBLEMS.
    func testRecordsThatLeftThePhonesLogOtherThanByItsLimitEndInProblems() throws {
        let phone = try TestPhone()
        let gone = UUID(uuidString: "0C0FFEE0-0000-4000-8000-000000000001") ?? UUID()
        let absence = EvidenceForm.Statement.absence(EvidenceForm.Absence(
            signedAt: 1_793_000_008_000, app: "1.10 (81)",
            records: [EvidenceForm.Absent(id: gone, revision: 2, startDate: 1_793_000_000_000)]))
        let folder = try bundle(phone, statements: [revision(1), absence, export(1)])
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("left its log other than by its limit"), outcome.text)
        XCTAssertTrue(outcome.text.contains(gone.uuidString), outcome.text)
        XCTAssertFalse(outcome.text.contains("\nPASS") || outcome.text.contains("\nNOT CHECKED AGAINST APPLE"), outcome.text)
    }

    /// A statement the export names as shown, sent as its fingerprint by someone passing the bundle on: a problem.
    func testAStatementTheExportNamesButTheBundleHidesEndsInProblems() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(.record(EvidenceForm.Record(id: UUID(), revision: 1, signedAt: 1_793_000_000_002, app: "1.10 (81)",
                                                   facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_001))], attachments: [])),
                       shown: false)
        try phone.sign(.export(EvidenceForm.Export(record: shared, revision: 1, signedAt: 1_793_000_009_000, app: "1.10 (81)",
                                                   shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...2])])), shown: true)
        let contents = EvidenceBundle.Contents(record: shared, keys: phone.bundleKeys, signatures: phone.signatures, notes: [],
                                               attachments: [EvidenceBundle.Attachment(name: "primary", file: "primary.jpg",
                                                                                       source: .bytes(photo))])
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Malinois evidence 2026-10-31 0100", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try EvidenceBundle.write(contents, to: folder)
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("the export names statements the bundle does not show"), outcome.text)
    }

    /// A key a later key follows (a restore from a backup) may have signed after its last signature in the bundle, and
    /// nothing in the bundle can show it did not: the verifier says so, as a limit of what it can check, not a problem.
    /// It says only what the later key says, since another iPhone can make a key that follows this one: nothing in a
    /// bundle shows both were on one iPhone.
    func testAKeyALaterKeyFollowsIsSaidToEndUnaccountedFor() throws {
        let phone = try TestPhone()
        let first = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.certifyKey(follows: first.keyID)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: first.keyID, counters: [1...1])]), shown: true)
        let contents = EvidenceBundle.Contents(record: shared, keys: phone.bundleKeys, signatures: phone.signatures, notes: [],
                                               attachments: [EvidenceBundle.Attachment(name: "primary", file: "primary.jpg",
                                                                                       source: .bytes(photo))])
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Malinois evidence 2026-10-31 0100", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try EvidenceBundle.write(contents, to: folder)
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        let short = String(EvidenceHash.hex(first.keyID).prefix(8)) + "…"
        XCTAssertTrue(outcome.text.contains("key \(short): a later key says it follows it (as after a restore from a backup, "
                                            + "though nothing here shows both were on one iPhone), so any signatures it "
                                            + "made after counter 1, its last here, cannot be accounted for"), outcome.text)
        XCTAssertFalse(outcome.text.contains("the phone's key changed"), outcome.text)
        XCTAssertTrue(outcome.text.contains("\nNOT CHECKED AGAINST APPLE\n"), outcome.text)
    }

    /// The line is said for every key a certified key follows, also one the bundle's unsigned index
    /// leaves out, with none of its counters at hand.
    func testAKeyALaterKeyFollowsIsSaidToEndUnaccountedForWhenTheIndexLeavesItOut() throws {
        let phone = try TestPhone()
        let first = try phone.certifyKey()
        try phone.sign(.record(EvidenceForm.Record(id: UUID(), revision: 1, signedAt: 1_793_000_000_001, app: "1.10 (81)",
                                                   facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_001))],
                                                   attachments: [])))
        let second = try phone.certifyKey(follows: first.keyID)
        try phone.sign(revision(1), shown: true)
        try phone.sign(export(1), shown: true)
        let contents = EvidenceBundle.Contents(record: shared, keys: phone.bundleKeys.filter { $0.id == second.keyID },
                                               signatures: phone.signatures.filter { $0.key == second.keyID }, notes: [],
                                               attachments: [EvidenceBundle.Attachment(name: "primary", file: "primary.jpg",
                                                                                       source: .bytes(photo))])
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Malinois evidence 2026-10-31 0100", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try EvidenceBundle.write(contents, to: folder)
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        let short = String(EvidenceHash.hex(first.keyID).prefix(8)) + "…"
        XCTAssertTrue(outcome.text.contains("key \(short): a later key says it follows it (as after a restore from a backup, "
                                            + "though nothing here shows both were on one iPhone), so any signatures it "
                                            + "made cannot be accounted for"), outcome.text)
    }

    /// An attachment an earlier revision signed and the last does not (the phone's storage limit removed the photo and
    /// the record was signed again): said, not a problem, so a recipient learns it was there.
    func testAnAttachmentAnEarlierRevisionSignedIsNamed() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(.record(EvidenceForm.Record(id: shared, revision: 2, signedAt: 1_793_000_000_002, app: "1.10 (81)",
                                                   facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_000))],
                                                   attachments: [])), shown: true)
        try phone.sign(export(2, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...2])]), shown: true)
        let contents = EvidenceBundle.Contents(record: shared, keys: phone.bundleKeys, signatures: phone.signatures, notes: [],
                                               attachments: [])
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Malinois evidence 2026-10-31 0100", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try EvidenceBundle.write(contents, to: folder)
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertTrue(outcome.text.contains("primary: signed in revision 1 but not in the last revision"), outcome.text)
    }

    /// An attachment the last revision signed under a name an earlier revision signed with other bytes (a photo
    /// replaced under its name in iCloud, downloaded and signed again): said, so a recipient learns the bytes changed;
    /// not a problem, since a thumbnail may change honestly.
    func testAnAttachmentWhoseBytesChangedUnderItsNameIsSaid() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        let original = Data("the photo first signed".utf8)
        try phone.sign(.record(EvidenceForm.Record(id: shared, revision: 1, signedAt: 1_793_000_000_001, app: "1.10 (81)",
                                                   facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_000))],
                                                   attachments: [EvidenceForm.Attachment(name: "primary",
                                                                                         digest: EvidenceHash.digest(of: original))])),
                       shown: true)
        try phone.sign(revision(2), shown: true)
        try phone.sign(export(2, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...2])]), shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertTrue(outcome.text.contains("primary: as signed"), outcome.text)
        XCTAssertTrue(outcome.text.contains("primary: signed with other bytes in revision 1; the bundle contains the last revision's"),
                      outcome.text)
        // Unchanged, nothing is said.
        let unchanged = try TestPhone()
        let unchangedKey = try unchanged.certifyKey()
        try unchanged.sign(revision(1), shown: true)
        try unchanged.sign(revision(2), shown: true)
        try unchanged.sign(export(2, shown: [EvidenceForm.KeyCounters(keyID: unchangedKey.keyID, counters: [1...2])]), shown: true)
        let plain = MalinoisVerifier.run([try written(unchanged).path, "--root", try rootFile(unchanged).path], appIDHash: testAppHash)
        XCTAssertEqual(plain.status, 3, plain.text)
        XCTAssertFalse(plain.text.contains("signed with other bytes"), plain.text)
        // Changed twice: the first revision with other bytes is the one named.
        let twice = try TestPhone()
        let twiceKey = try twice.certifyKey()
        for (number, bytes) in [(Int64(1), original), (2, Data("another photo again".utf8))] {
            try twice.sign(.record(EvidenceForm.Record(id: shared, revision: number, signedAt: 1_793_000_000_000 + number,
                                                       app: "1.10 (81)",
                                                       facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_000))],
                                                       attachments: [EvidenceForm.Attachment(name: "primary",
                                                                                             digest: EvidenceHash.digest(of: bytes))])),
                           shown: true)
        }
        try twice.sign(revision(3), shown: true)
        try twice.sign(export(3, shown: [EvidenceForm.KeyCounters(keyID: twiceKey.keyID, counters: [1...3])]), shown: true)
        let named = MalinoisVerifier.run([try written(twice).path, "--root", try rootFile(twice).path], appIDHash: testAppHash)
        XCTAssertEqual(named.status, 3, named.text)
        XCTAssertTrue(named.text.contains("primary: signed with other bytes in revision 1;"), named.text)
    }

    /// With a restore's two keys, the older key's signatures come first whatever order the file gives
    /// the lines: each key counts from 1, so counters alone cannot order them.
    func testTheOlderKeysSignaturesComeFirstWhateverTheFilesOrder() throws {
        let phone = try TestPhone()
        let first = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        let second = try phone.certifyKey(follows: first.keyID)
        try phone.sign(revision(2), shown: true)
        let named = [first.keyID, second.keyID].sorted { $0.lexicographicallyPrecedes($1) }
            .map { EvidenceForm.KeyCounters(keyID: $0, counters: [1...1]) }
        try phone.sign(export(2, shown: named), shown: true)
        var lines = phone.signatures
        lines.swapAt(0, 1)
        let outcome = MalinoisVerifier.run([try written(phone, signatures: lines).path, "--root", try rootFile(phone).path],
                                           appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        let older = try XCTUnwrap(outcome.text.range(of: "key \(short(first.keyID)) counter 1:"), outcome.text)
        let newer = try XCTUnwrap(outcome.text.range(of: "key \(short(second.keyID)) counter 1:"), outcome.text)
        XCTAssertLessThan(older.lowerBound, newer.lowerBound, outcome.text)
    }

    /// A statement shown in full that the export does not name (copied in from another of the phone's bundles by
    /// someone passing this one on) ends in PROBLEMS, named by its key and counter.
    func testAStatementShownThatTheExportDoesNotNameEndsInProblems() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(.record(EvidenceForm.Record(id: UUID(), revision: 1, signedAt: 1_793_000_000_002, app: "1.10 (81)",
                                                   facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_001)),
                                                           EvidenceJSON.Member("stateChange", .string("pinChanged"))],
                                                   attachments: [])), shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("the statements shown in full: NOT all named by it"), outcome.text)
        XCTAssertTrue(outcome.text.contains("statements shown in full that the export does not name: key \(short(key.keyID)) 2"),
                      outcome.text)
        XCTAssertFalse(outcome.text.contains("\nPASS") || outcome.text.contains("\nNOT CHECKED AGAINST APPLE"), outcome.text)
    }

    /// Another phone's key, certified by Apple as every phone's is, with a status it signed, put in
    /// beside this phone's: PROBLEMS, the key named as neither the export's nor one it follows.
    func testAnotherPhonesKeyBesideThisPhonesEndsInProblems() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        let stranger = TestPhone(chain: phone.chain)
        let strangerKey = try stranger.certifyKey()
        try stranger.sign(.record(EvidenceForm.Record(id: UUID(), revision: 1, signedAt: 1_793_000_000_002, app: "1.10 (81)",
                                                      facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_001)),
                                                              EvidenceJSON.Member("stateChange", .string("disarmed"))],
                                                      attachments: [])), shown: true)
        let folder = try written(phone, keys: stranger.bundleKeys + phone.bundleKeys, signatures: stranger.signatures + phone.signatures)
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("key \(short(strangerKey.keyID)): neither the export's key nor a key it follows"),
                      outcome.text)
        XCTAssertFalse(outcome.text.contains("\nPASS") || outcome.text.contains("\nNOT CHECKED AGAINST APPLE"), outcome.text)
    }

    /// A backup edited to take out the last key's lines and keep the earlier keys'. The earlier keys still end the
    /// check in problems, the history being cut, but named as cut off from the export's key by the key the bundle
    /// lacks, not as another phone's; and the signatures' heading says that those of keys outside the export's chain
    /// come after it.
    func testKeysCutOffByAKeyTheBundleLacksAreNamedAsCutOff() throws {
        // Words true of any key the chain cannot reach, a stranger's among them, and of the key the chain stops at
        // whether or not the bundle holds its line uncertified.
        func cutOff(_ keyID: Data, at stop: Data) -> String {
            "key \(short(keyID)): cannot be tied to the export's key; the export's chain stops at key \(short(stop)), "
                + "which this bundle does not certify"
        }
        let phone = try TestPhone()
        let first = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        let lost = Data(repeating: 0xC3, count: 32)   // the key the edit took out: no line of it in the bundle
        _ = try phone.certifyKey(follows: lost)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: first.keyID, counters: [1...1])]), shown: true)
        let stranger = TestPhone(chain: phone.chain)   // another install's key beside them, a root of its own
        let strangerKey = try stranger.certifyKey()
        let folder = try written(phone, keys: stranger.bundleKeys + phone.bundleKeys, signatures: phone.signatures)
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains(cutOff(first.keyID, at: lost)), outcome.text)
        XCTAssertTrue(outcome.text.contains(cutOff(strangerKey.keyID, at: lost)), outcome.text)
        XCTAssertFalse(outcome.text.contains("neither the export's key nor a key it follows"), outcome.text)
        XCTAssertTrue(outcome.text.contains("\nSIGNATURES, in the phone's order, then those of keys outside the export's chain\n"),
                      outcome.text)
        // The key the chain stops at in the bundle, its certification not checking out: the same words.
        let held = try TestPhone()
        let earlier = try held.certifyKey()
        try held.sign(revision(1), shown: true)
        let spoiled = try held.certifyKey(follows: earlier.keyID)
        _ = try held.certifyKey(follows: spoiled.keyID)
        try held.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: earlier.keyID, counters: [1...1])]), shown: true)
        var keys = held.bundleKeys
        keys[1] = EvidenceBundle.Key(id: spoiled.keyID, statement: spoiled.statement, attestation: Data("not Apple's".utf8))
        let heldOutcome = MalinoisVerifier.run([try written(held, keys: keys).path, "--root", try rootFile(held).path],
                                               appIDHash: testAppHash)
        XCTAssertTrue(heldOutcome.text.contains(cutOff(earlier.keyID, at: spoiled.keyID)), heldOutcome.text)
        // With every key in the export's chain, the heading is as it was.
        let whole = try TestPhone()
        let plain = MalinoisVerifier.run([try bundle(whole).path, "--root", try rootFile(whole).path], appIDHash: testAppHash)
        XCTAssertTrue(plain.text.contains("\nSIGNATURES, in the phone's order\n"), plain.text)
    }

    /// With more than one key (a restore from a backup), each signature's line names its key, since
    /// each key counts from 1; with one, the lines are as before.
    func testWithMoreThanOneKeyEachSignatureNamesItsKey() throws {
        let phone = try TestPhone()
        let first = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        let second = try phone.certifyKey(follows: first.keyID)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: first.keyID, counters: [1...1])]), shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertTrue(outcome.text.contains("  key \(short(first.keyID)) counter 1: THE RECORD SHARED"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  key \(short(second.keyID)) counter 1: EXPORT"), outcome.text)
        let single = try TestPhone()
        let plain = MalinoisVerifier.run([try bundle(single).path, "--root", try rootFile(single).path], appIDHash: testAppHash)
        XCTAssertTrue(plain.text.contains("\n  counter 1: THE RECORD SHARED"), plain.text)
    }

    /// The signatures are shown in the order their keys and counters prove, the oldest key first, whatever order the
    /// bundle's file puts its lines in, so "the phone's order" is never the file's word alone.
    func testTheSignaturesAreShownInTheOrderTheirKeysAndCountersProve() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let file = folder.appendingPathComponent("signatures.jsonl")
        var lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        lines.swapAt(0, 1)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        let one = try XCTUnwrap(outcome.text.range(of: "  counter 1: "), outcome.text)
        let two = try XCTUnwrap(outcome.text.range(of: "  counter 2: "), outcome.text)
        XCTAssertLessThan(one.lowerBound, two.lowerBound, outcome.text)
    }

    /// A file the bundle's layout does not name, in the bundle or beside its folder, given as a folder or as a ZIP, is
    /// one of the report's problems, named; Finder's own `.DS_Store` files are named and not judged. Beside the folder
    /// too, and only as a file: a folder of that name, with photos in it, is a problem.
    func testAFileTheBundleDoesNotAccountForEndsInProblemsInsideOrBesideIt() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let holder = folder.deletingLastPathComponent()
        let root = try rootFile(phone)
        func run(_ target: URL) -> MalinoisVerifier.Outcome {
            MalinoisVerifier.run([target.path, "--root", root.path], appIDHash: testAppHash)
        }
        // Finder's own files, in the bundle and beside it: named, and the bundle still checks out.
        try Data().write(to: folder.appendingPathComponent(".DS_Store"))
        try Data().write(to: holder.appendingPathComponent(".DS_Store"))
        var outcome = run(holder)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertTrue(outcome.text.contains("  .DS_Store: "), outcome.text)
        XCTAssertTrue(outcome.text.contains("  .DS_Store, beside its folder: "), outcome.text)
        // A folder of that name beside it, a photo in it: a problem. Then Finder's file again.
        let finders = holder.appendingPathComponent(".DS_Store")
        try FileManager.default.removeItem(at: finders)
        try FileManager.default.createDirectory(at: finders, withIntermediateDirectories: false)
        try Data("another photo".utf8).write(to: finders.appendingPathComponent("photo.jpg"))
        outcome = run(holder)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("not part of the bundle: .DS_Store, beside its folder"), outcome.text)
        try FileManager.default.removeItem(at: finders)
        try Data().write(to: finders)
        // A photo added in the bundle: a problem, given as its folder and as the ZIP of it.
        try Data("another photo".utf8).write(to: folder.appendingPathComponent("attachments/added.jpg"))
        for target in [folder, try zipped(folder)] {
            outcome = run(target)
            XCTAssertEqual(outcome.status, 1, outcome.text)
            XCTAssertTrue(outcome.text.contains("not part of the bundle: attachments/added.jpg"), outcome.text)
        }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("attachments/added.jpg"))
        try FileManager.default.removeItem(at: holder.appendingPathComponent("\(folder.lastPathComponent).zip"))
        // A photo beside the bundle's folder: a problem, given as the folder holding both and as a ZIP of both.
        try Data("another photo".utf8).write(to: holder.appendingPathComponent("added.jpg"))
        let both = base.appendingPathComponent("both-\(UUID().uuidString).zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", holder.path, both.path])
        for target in [holder, both] {
            outcome = run(target)
            XCTAssertEqual(outcome.status, 1, outcome.text)
            XCTAssertTrue(outcome.text.contains("not part of the bundle: added.jpg, beside its folder"), outcome.text)
            XCTAssertTrue(outcome.text.contains("PROBLEMS (1)"), "Finder's files beside it no problem: \(outcome.text)")
        }
    }

    /// A ZIP's `__MACOSX` entries, which macOS's unzip tool by default takes as file metadata and writes no file for, are
    /// unpacked as files and named; and a folder in the README's place, a photo in it, ends in problems, as a folder and as
    /// a ZIP.
    func testWhatAZIPCanHideUnderMacOSsFoldersOrTheREADMEEndsInProblems() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let holder = folder.deletingLastPathComponent()
        let root = try rootFile(phone)
        func run(_ target: URL) -> MalinoisVerifier.Outcome {
            MalinoisVerifier.run([target.path, "--root", root.path], appIDHash: testAppHash)
        }
        // `__MACOSX` entries beside the bundle's folder, as zip writes them.
        let mac = holder.appendingPathComponent("__MACOSX/\(folder.lastPathComponent)", isDirectory: true)
        try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
        try Data("unsigned bytes".utf8).write(to: mac.appendingPathComponent("._unsigned-photo.jpg"))
        let withMac = base.appendingPathComponent("macosx-\(UUID().uuidString).zip")
        try runTool("/usr/bin/zip", ["-q", "-r", "-y", withMac.path, folder.lastPathComponent, "__MACOSX"], in: holder)
        var outcome = run(withMac)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("not part of the bundle: __MACOSX, beside its folder"), outcome.text)
        try FileManager.default.removeItem(at: holder.appendingPathComponent("__MACOSX"))
        // A folder in the README's place, a photo in it.
        let readme = folder.appendingPathComponent(EvidenceBundle.readmeName)
        try FileManager.default.removeItem(at: readme)
        try FileManager.default.createDirectory(at: readme, withIntermediateDirectories: false)
        try Data("another photo".utf8).write(to: readme.appendingPathComponent("unsigned-photo.jpg"))
        for target in [folder, try zipped(folder)] {
            outcome = run(target)
            XCTAssertEqual(outcome.status, 1, outcome.text)
            XCTAssertTrue(outcome.text.contains("not part of the bundle: README.txt"), outcome.text)
        }
    }

    /// A ZIP with two entries for one file, the same name or names that differ only in letter case, unpacks to one, the
    /// last, so the first's bytes were never checked though another unzip tool may show them. Such a ZIP is refused,
    /// nothing checked.
    func testAZIPThatUnpacksToFewerFilesThanItListsIsRefused() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        for decoy in ["attachments/primary.jpg", "attachments/PRIMARY.jpg"] {
            let zip = base.appendingPathComponent("twice-\(UUID().uuidString).zip")
            try runTool("/usr/bin/python3", ["-I", "-c", Self.zipWithADecoy, folder.path, zip.path, decoy])
            let outcome = MalinoisVerifier.run([zip.path, "--root", root.path], appIDHash: testAppHash)
            XCTAssertEqual(outcome.status, 2, "\(decoy): \(outcome.text)")
            XCTAssertTrue(outcome.text.contains("fewer files than it lists"), outcome.text)
        }
    }

    /// The count itself: a listing's file entries (not its folders), against the plain files a ZIP unpacked to.
    func testTheFilesAZIPListsAreCountedAgainstWhatItUnpackedTo() throws {
        let fields = "  2.0 unx        2 b-        2 stor 26-Oct-31 15:10 "
        let listing = "Archive:  x.zip\nZip file size: 10 bytes, number of entries: 5\n"
            + "drwxr-xr-x" + fields + "bundle/\n" + "-rw-r--r--" + fields + "bundle/a\n" + "-rw-r--r--" + fields + "bundle/a\n"
            + "?rw-------" + fields + "bundle/b\n" + "?rwxr-xr-x" + fields + "bundle/c/\n"
            + "5 files, 4 bytes uncompressed, 4 bytes compressed:  0.0%\n"
        // An entry of no stated type, as Python's zipfile writes one, is a file unless its name ends in "/".
        XCTAssertEqual(MalinoisVerifier.fileEntries(inListing: listing), 3)
        XCTAssertNil(MalinoisVerifier.fileEntries(inListing: "garbage"), "a listing it cannot read")
        let folder = base.appendingPathComponent("unpacked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("bundle"), withIntermediateDirectories: true)
        try Data("bytes".utf8).write(to: folder.appendingPathComponent("bundle/a"))
        XCTAssertNotNil(MalinoisVerifier.refusal(ofUnpacked: folder, listedFiles: 2), "two entries, one file")
        XCTAssertNil(MalinoisVerifier.refusal(ofUnpacked: folder, listedFiles: 1))
        // A file whose name begins "._", which Foundation's folder listings on macOS leave out, counts as the file it is.
        try Data("bytes".utf8).write(to: folder.appendingPathComponent("bundle/._b"))
        XCTAssertNil(MalinoisVerifier.refusal(ofUnpacked: folder, listedFiles: 2), "two files, one named ._b")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofUnpacked: folder, listedFiles: 1))
    }

    /// Foundation's folder listings on macOS leave out every name that begins "._", so a photo added under such a name,
    /// in the bundle or beside its folder, passed the check unseen, as a folder and as a ZIP. Each is named among the
    /// problems now.
    func testANameBeginningWithADotAndAnUnderscoreEndsInProblems() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let holder = folder.deletingLastPathComponent()
        let root = try rootFile(phone)
        func run(_ target: URL) -> MalinoisVerifier.Outcome {
            MalinoisVerifier.run([target.path, "--root", root.path], appIDHash: testAppHash)
        }
        let inside = folder.appendingPathComponent("._unsigned-photo.jpg")
        try Data("an unsigned photo".utf8).write(to: inside)
        for target in [folder, try zipped(folder)] {
            let outcome = run(target)
            XCTAssertEqual(outcome.status, 1, outcome.text)
            XCTAssertTrue(outcome.text.contains("not part of the bundle: ._unsigned-photo.jpg"), outcome.text)
        }
        try FileManager.default.removeItem(at: inside)
        try FileManager.default.removeItem(at: holder.appendingPathComponent("\(folder.lastPathComponent).zip"))
        try Data("an unsigned photo".utf8).write(to: holder.appendingPathComponent("._unsigned-photo.jpg"))
        let outcome = run(holder)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("not part of the bundle: ._unsigned-photo.jpg, beside its folder"), outcome.text)
    }

    /// A ZIP that `ditto` makes on a Mac from files with extended attributes holds a "._" entry after each, which
    /// macOS's unzip tool folds into the file before it as metadata, writing no file for it, so what the entry held
    /// reached no check. Such a ZIP unpacks to fewer files than it lists, and is refused, nothing checked.
    func testAZIPWhoseEntriesMacOSFoldsIntoOtherFilesIsRefused() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let index = folder.appendingPathComponent(EvidenceBundle.indexName)
        XCTAssertEqual(setxattr(index.path, "com.example.malinois-test", "x", 1, 0, 0), 0, "an extended attribute set")
        let zip = base.appendingPathComponent("folded-\(UUID().uuidString).zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", folder.path, zip.path])
        let outcome = MalinoisVerifier.run([zip.path, "--root", root.path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 2, outcome.text)
        XCTAssertTrue(outcome.text.contains("fewer files than it lists"), outcome.text)
    }

    /// A ZIP's index and each entry's own header can name the entry differently, and macOS's unzip tool writes the
    /// header's name. An earlier entry the index names as a folder was unpacked as one of the bundle's files and
    /// written over by it, so the counts matched and its bytes reached no check; and a reader that reads a ZIP front to
    /// back shows an entry the index leaves out. A ZIP whose readings disagree is refused, nothing checked, while the
    /// bundle it was made from passes as its ZIP. The layout refuses those two first, and their three readings, taken
    /// as the verifier takes them, refuse them on their own; an entry that holds bytes while the index's attributes
    /// call it a folder is laid out plainly, and its readings refuse it: a reader that goes by the index makes a folder
    /// of it, and its bytes would reach no check.
    func testAZIPWhoseIndexAndEntriesDisagreeIsRefused() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        func run(_ target: URL) -> MalinoisVerifier.Outcome {
            MalinoisVerifier.run([target.path, "--root", root.path], appIDHash: testAppHash)
        }
        let plain = try zipped(folder)
        XCTAssertEqual(run(plain).status, 3, "the bundle passes as its ZIP")
        try FileManager.default.removeItem(at: plain)
        for (how, refused) in [("named-as-a-folder", "it is not laid out as one plain ZIP"),
                               ("left-out-of-the-index", "it is not laid out as one plain ZIP"),
                               ("called-a-folder", "its index and its entries name different files")] {
            let zip = base.appendingPathComponent("\(how)-\(UUID().uuidString).zip")
            try runTool("/usr/bin/python3", ["-I", "-c", Self.zipWithAHiddenEntry, folder.path, zip.path, "attachments/primary.jpg", how])
            let outcome = run(zip)
            XCTAssertEqual(outcome.status, 2, "\(how): \(outcome.text)")
            XCTAssertTrue(outcome.text.contains(refused), "\(how): \(outcome.text)")
            let listing = try XCTUnwrap(MalinoisVerifier.listing(of: zip), how)
            let read = try XCTUnwrap(MalinoisVerifier.readings(of: zip), how)
            XCTAssertEqual(MalinoisVerifier.refusal(ofListing: listing, unpacking: read.unpacking, streaming: read.streaming),
                           "its index and its entries name different files", how)
        }
    }

    /// Readings whose names agree can still be of different bytes. A ZIP made of two archives, an altered copy of the
    /// bundle first and the real one's index moved past it, reads the real files by its index and the altered ones
    /// front to back; an index whose key statement and attestation swap names reads each file's bytes under the other's
    /// name in a reader that goes by the index. Both passed the check. A ZIP that is not laid out as one plain run of
    /// files is refused, nothing checked, while the bundle passes as a plain ZIP.
    func testAZIPThatReadersCanReadDifferentlyIsRefused() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let made = base.appendingPathComponent("layouts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: false)
        try runTool("/usr/bin/python3", ["-I", "-c", Self.zipLayouts, folder.path, made.path])
        func run(_ name: String) -> MalinoisVerifier.Outcome {
            MalinoisVerifier.run([made.appendingPathComponent(name).path, "--root", root.path], appIDHash: testAppHash)
        }
        let plain = run("plain.zip")
        XCTAssertEqual(plain.status, 3, "the bundle passes as a plain ZIP: \(plain.text)")
        for name in ["two-archives.zip", "names-swapped.zip"] {
            let outcome = run(name)
            XCTAssertEqual(outcome.status, 2, "\(name): \(outcome.text)")
            XCTAssertTrue(outcome.text.contains("it is not laid out as one plain ZIP"), "\(name): \(outcome.text)")
        }
    }

    /// A file's own header can carry a second name, the Info-ZIP Unicode Path field, which `bsdtar` unpacks it under,
    /// in both its readings, while the index and readers that go by it keep the first. A bundle's key statement and
    /// attestation trading bytes under their names, each header naming the other, passed every check as the genuine
    /// bundle, while a reader that goes by the index shows the two swapped. A ZIP whose files carry an extra field
    /// other than those genuine ZIPs carry is refused, nothing checked.
    func testAZIPWhoseFilesTradeNamesInTheirHeadersIsRefused() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let zip = base.appendingPathComponent("second-names-\(UUID().uuidString).zip")
        try runTool("/usr/bin/python3", ["-I", "-c", Self.zipWithSecondNames, folder.path, zip.path])
        let outcome = MalinoisVerifier.run([zip.path, "--root", root.path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 2, outcome.text)
        XCTAssertTrue(outcome.text.contains("it is not laid out as one plain ZIP (a file carries an extra field the check does not allow)"),
                      outcome.text)
    }

    /// The layout itself: a plain ZIP passes, as `ditto`, Info-ZIP's `zip` or Python writes
    /// it, with files' sizes after their data (each data descriptor signed or not), an empty stored file's after it, an
    /// ordinary comment, and the extra fields the phone's ZIPs carry; every other way out of one plain run of files is
    /// refused for its own reason, each of the check's conditions held by a ZIP of its own (`zipLayouts`); a ZIP cut
    /// short, a file that is no ZIP and one that is not there are refused. A compressed file whose stream ends before the
    /// size the index gives it has plain headers, so the layout passes it: `bsdtar` refuses it as it unpacks it, and the
    /// verifier with it.
    func testOnlyOnePlainRunOfFilesIsAZIPsLayout() throws {
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
        for (path, bytes) in [("bundle.json", "{}"), ("keys/aa.json", "k"), ("keys/aa.cbor", "c"), ("attachments/primary.jpg", "photo")] {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(bytes.utf8).write(to: file)
        }
        let made = base.appendingPathComponent("layouts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: false)
        try runTool("/usr/bin/python3", ["-I", "-c", Self.zipLayouts, folder.path, made.path])
        try runTool("/usr/bin/zip", ["-q", "-r", made.appendingPathComponent("info-zip.zip").path, folder.lastPathComponent],
                    in: folder.deletingLastPathComponent())
        func refusal(_ name: String) -> String? { MalinoisVerifier.refusal(ofLayout: made.appendingPathComponent(name)) }
        XCTAssertNil(MalinoisVerifier.refusal(ofLayout: try zipped(folder)), "as ditto zips it")
        for name in ["plain.zip", "deflated-after.zip", "descriptor-unsigned.zip", "stored-empty-after.zip", "info-zip.zip",
                     "unix-extras.zip", "comment-text.zip", "deflate-early.zip", "deflate-long.zip", "deflate-long-after.zip"] {
            XCTAssertNil(refusal(name), name)
        }
        let early = MalinoisVerifier.run([made.appendingPathComponent("deflate-early.zip").path])
        XCTAssertEqual(early.status, 2, early.text)
        XCTAssertTrue(early.text.contains("was not unpacked: macOS could not unpack it. Nothing was checked."), early.text)
        let refused = [
            ("comment-sig.zip", "its comment contains an end record's signature"),
            ("comment-sig-24.zip", "its comment contains an end record's signature"),
            ("comment-fake-end.zip", "its index is not where its end record says"),
            ("unicode-path.zip", "a file carries an extra field the check does not allow"),
            ("unicode-path-index.zip", "a file carries an extra field the check does not allow"),
            ("extra-not-a-list.zip", "a file's extra fields are not one list of fields"),
            ("extra-past-its-end.zip", "a file's extra fields are not one list of fields"),
            ("stored-zero-after.zip", "a stored file's sizes come after its data"),
            ("stored-short.zip", "a stored file's two sizes differ"),
            ("stored-after-short.zip", "a stored file's sizes come after its data"),
            ("folder-with-bytes.zip", "a folder's entry contains bytes"),
            ("folder-deflated.zip", "a folder's entry contains bytes"),
            ("folder-sized.zip", "a folder's entry contains bytes"),
            ("index-extra-long.zip", "its index is not one list of files"),
            ("leading.zip", "its index is not where its end record says"),
            ("trailing.zip", "bytes after its end"),
            ("split-disk.zip", "a ZIP64 or split archive"),
            ("split-index-disk.zip", "a ZIP64 or split archive"),
            ("split-entries.zip", "a ZIP64 or split archive"),
            ("zip64-count.zip", "a ZIP64 or split archive"),
            ("zip64-index-size.zip", "a ZIP64 or split archive"),
            ("zip64-index-offset.zip", "a ZIP64 or split archive"),
            ("index-gap.zip", "its index is not where its end record says"),
            ("index-too-large.zip", "its index is not where its end record says"),
            ("index-count-high.zip", "its index is not one list of files"),
            ("index-signature.zip", "its index is not one list of files"),
            ("index-disk.zip", "its index is not one list of files"),
            ("index-name-long.zip", "its index is not one list of files"),
            ("index-padding.zip", "its index is not one list of files"),
            ("two-archives.zip", "a file is not where the run of files puts it"),
            ("encrypted.zip", "a file is encrypted, ZIP64 or compressed another way"),
            ("bzip2.zip", "a file is encrypted, ZIP64 or compressed another way"),
            ("zip64-size.zip", "a file is encrypted, ZIP64 or compressed another way"),
            ("zip64-compressed.zip", "a file is encrypted, ZIP64 or compressed another way"),
            ("stored-after.zip", "a stored file's sizes come after its data"),
            ("local-signature.zip", "a file's own header names another file"),
            ("flags-differ.zip", "a file's own header names another file"),
            ("method-differs.zip", "a file's own header names another file"),
            ("names-swapped.zip", "a file's own header names another file"),
            ("local-name-long.zip", "it ends too soon"),
            ("sizes-differ.zip", "a file's sizes differ between its header and the index"),
            ("zero-sizes.zip", "a file's sizes differ between its header and the index"),
            ("after-local-sizes.zip", "a file's sizes differ between its header and the index"),
            ("between-files-and-index.zip", "bytes between its files and its index"),
            ("descriptor-differs.zip", "a file's data descriptor is not the index's"),
        ]
        for (name, reason) in refused {
            XCTAssertEqual(refusal(name), "it is not laid out as one plain ZIP (\(reason))", name)
        }
        XCTAssertEqual(refusal("truncated.zip"), "it is not a ZIP that macOS can read", "cut short")
        try Data("not a zip".utf8).write(to: made.appendingPathComponent("not.zip"))
        XCTAssertEqual(refusal("not.zip"), "it is not a ZIP that macOS can read", "no ZIP")
        XCTAssertEqual(refusal("missing.zip"), "it could not be read", "no file")
    }

    /// The three readings compared: the same entries, names and kinds in any order pass; a name, a kind or an entry
    /// more in one reading, or a reading that cannot be read, refuses.
    func testTheThreeReadingsOfAZIPMustNameTheSameEntries() throws {
        func index(_ entries: [(String, String)]) -> String {
            "Archive:  x.zip\nZip file size: 10 bytes, number of entries: \(entries.count)\n"
                + entries.map { $0.0 + "  2.0 unx        2 b-        2 stor 26-Oct-31 15:10 " + $0.1 + "\n" }.joined()
                + "\(entries.count) files, 4 bytes uncompressed, 4 bytes compressed:  0.0%\n"
        }
        func reading(_ entries: [(String, String)]) -> String {
            entries.map { $0.0 + "  0 501    20           2 Oct 31 15:10 " + $0.1 + "\n" }.joined()
        }
        let listed = index([("drwxr-xr-x", "bundle/"), ("-rw-r--r--", "bundle/a b"), ("?rw-------", "bundle/c")])
        let same = reading([("-rw-r--r--", "bundle/c"), ("drwxr-xr-x", "bundle/"), ("-rw-rw-r--", "bundle/a b")])
        XCTAssertNil(MalinoisVerifier.refusal(ofListing: listed, unpacking: same, streaming: same), "the same, in another order")
        let renamed = reading([("drwxr-xr-x", "bundle/"), ("-rw-r--r--", "bundle/a b"), ("-rw-r--r--", "bundle/d")])
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listed, unpacking: renamed, streaming: same), "a name")
        let folderInIndex = index([("drwxr-xr-x", "bundle/"), ("-rw-r--r--", "bundle/a b"), ("?rw-------", "bundle/c/")])
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: folderInIndex, unpacking: same, streaming: same), "a folder")
        let folderRead = reading([("drwxr-xr-x", "bundle/"), ("-rw-r--r--", "bundle/a b"), ("drwxr-xr-x", "bundle/c")])
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listed, unpacking: same, streaming: folderRead), "a kind")
        let more = reading([("drwxr-xr-x", "bundle/"), ("-rw-r--r--", "bundle/a b"), ("-rw-r--r--", "bundle/a b"),
                            ("-rw-r--r--", "bundle/c")])
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listed, unpacking: same, streaming: more), "an entry more")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listed, unpacking: same, streaming: "garbage"), "unreadable")
    }

    /// macOS's tools print what they could read of a damaged ZIP and say with their exit status that it wasn't all. Such a half list is no
    /// answer: with one more entry in the ZIP's end record than in its index, `zipinfo` fails; with a file's own header gone, `bsdtar` fails by the
    /// index; with bytes before the first file, front to back. The ZIP's layout refuses each of the three before these are asked, so this is
    /// the second lock on that door (1.14's reviews, C6: no test held it).
    func testAToolThatFailedGivesNoList() throws {
        try runTool("/usr/bin/python3", ["-I", "-c", """
            import struct, sys, zipfile
            def write(name, data): open(sys.argv[1] + "/" + name, "wb").write(data)
            with zipfile.ZipFile(sys.argv[1] + "/whole.zip", "w") as made:
                for number in range(3): made.writestr("bundle/%d.txt" % number, "text %d" % number * 500)
            whole = open(sys.argv[1] + "/whole.zip", "rb").read()
            end, second = whole.rindex(b"PK\\5\\6"), whole.index(b"PK\\3\\4", 4)
            write("one-more-in-the-end-record.zip", whole[:end + 8] + struct.pack("<HH", 4, 4) + whole[end + 12:])
            write("no-header.zip", whole[:second] + b"XXXX" + whole[second + 4:])
            write("bytes-before.zip", b"bytes" + whole)
            """, base.path])
        func zip(_ name: String) -> URL { base.appendingPathComponent(name) }
        XCTAssertNotNil(MalinoisVerifier.listing(of: zip("whole.zip")), "a whole ZIP - a control")
        let read = try XCTUnwrap(MalinoisVerifier.readings(of: zip("whole.zip")), "a whole ZIP - a control")
        XCTAssertEqual(read.unpacking.split(separator: "\n").count, 3, "a control")
        XCTAssertNil(MalinoisVerifier.listing(of: zip("one-more-in-the-end-record.zip")), "zipinfo fails, its list printed")
        XCTAssertNil(MalinoisVerifier.readings(of: zip("no-header.zip")), "bsdtar fails by the index")
        XCTAssertNil(MalinoisVerifier.readings(of: zip("bytes-before.zip")), "bsdtar fails front to back")
        for name in ["one-more-in-the-end-record.zip", "no-header.zip", "bytes-before.zip"] {
            XCTAssertNotNil(MalinoisVerifier.refusal(ofLayout: zip(name)), "\(name): the first lock - a control")
        }
    }

    /// A ZIP can unpack to more than it lists. More than a phone keeps of photos and clips is refused, whatever the list said: here a file
    /// of one byte too many that takes no room on the disk, and one byte less, which is not (1.14's reviews, C6).
    func testWhatAZIPUnpackedToHasALimitOfItsOwn() throws {
        let folder = base.appendingPathComponent("large-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("large.mov")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(MalinoisVerifier.largestUnpacked))
        XCTAssertNil(MalinoisVerifier.refusal(ofUnpacked: folder, listedFiles: 1), "at the limit")
        try handle.truncate(atOffset: UInt64(MalinoisVerifier.largestUnpacked) + 1)
        let refused = try XCTUnwrap(MalinoisVerifier.refusal(ofUnpacked: folder, listedFiles: 1), "one byte more")
        XCTAssertTrue(refused.contains("more than a phone keeps of media"), refused)
    }

    /// The verifier as a reader builds it, with the README's one command, run as a program: on a bundle certified for
    /// Malinois's App ID (by the test chain, given with --root, which is not Apple's) it prints NOT CHECKED AGAINST
    /// APPLE in place of PASS and exits 3 (ADR 0119); with a file added, it names it and exits 1. The gate's macOS lane
    /// names the source it builds the program from (`MALINOIS_SOURCE`).
    func testTheVerifierAsAReaderBuildsItChecksABundleAsAProgram() throws {
        let source = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["MALINOIS_SOURCE"],
                                                        "the source the macOS lane names"))
        let files = try ["MalinoisEvidence", "MalinoisVerifier"].flatMap { folder in
            try FileManager.default.contentsOfDirectory(atPath: source.appendingPathComponent(folder).path)
                .filter { $0.hasSuffix(".swift") }.sorted().map { source.appendingPathComponent("\(folder)/\($0)").path }
        }
        let program = base.appendingPathComponent("malinois-verify")
        try runTool("/usr/bin/xcrun", ["swiftc", "-O"] + files + ["-o", program.path])
        let phone = try TestPhone(appIDHash: MalinoisVerifier.appIDHash)
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let (whole, report, beside) = try launch(program, [try zipped(folder).path, "--root", root.path])
        var (status, text) = (whole, report)
        XCTAssertEqual(beside, "", "nothing left, so nothing is said beside the report")
        XCTAssertEqual(status, 3, text)
        XCTAssertTrue(text.contains("\nNOT CHECKED AGAINST APPLE\n"), text)
        XCTAssertEqual(verdicts(text), Verdicts(pass: 0, notChecked: 1), "one verdict line, its own: \(text)")
        try Data("another photo".utf8).write(to: folder.appendingPathComponent("attachments/added.jpg"))
        let many = try manyFiles()
        try stopWhileItUnpacks(program, many, foldersStay: false)
        try stopWhileItUnpacks(program, many, foldersStay: true)
        (status, text, _) = try launch(program, [folder.path, "--root", root.path])
        XCTAssertEqual(status, 1, text)
        XCTAssertEqual(verdicts(text), Verdicts(pass: 0, notChecked: 0), "no verdict line: \(text)")
        XCTAssertTrue(text.contains("not part of the bundle: attachments/added.jpg"), text)
    }

    /// What a ZIP unpacked to is checked after the listing it gave of itself: anything but plain files and folders is
    /// refused.
    func testWhatAZIPUnpackedToMustBePlainFilesAndFolders() throws {
        let folder = base.appendingPathComponent("unpacked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("inside"), withIntermediateDirectories: true)
        try Data("bytes".utf8).write(to: folder.appendingPathComponent("inside/plain.txt"))
        XCTAssertNil(MalinoisVerifier.refusal(ofUnpacked: folder), "plain files and folders")
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("inside/link"),
                                                   withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        XCTAssertNotNil(MalinoisVerifier.refusal(ofUnpacked: folder), "a link is refused")
    }

    func testABundleWithAProblemEndsInItsProblemsWithStatusOne() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone, losing: 2)   // a counter whose signature the bundle lost
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertFalse(outcome.text.contains("PASS") || outcome.text.contains("NOT CHECKED AGAINST APPLE"), outcome.text)
        XCTAssertTrue(outcome.text.contains("missing: 2"), outcome.text)
    }

    func testWithoutAReadersRootItChecksAgainstApplesAndATestChainFailsIt() throws {
        let phone = try TestPhone()
        let outcome = MalinoisVerifier.run([try bundle(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("Apple's certificate chain does not check out"), outcome.text)
    }

    func testAnotherAppsKeyFailsAgainstMalinoissHash() throws {
        let phone = try TestPhone()
        let outcome = MalinoisVerifier.run([try bundle(phone).path, "--root", try rootFile(phone).path])
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("belongs to another app"), outcome.text)
    }

    func testWhatIsNotABundleIsSaidSoWithStatusTwo() throws {
        let empty = base.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let notAZip = base.appendingPathComponent("not.zip")
        try Data("not a zip".utf8).write(to: notAZip)
        let notARoot = base.appendingPathComponent("root.pem")
        try Data("not a certificate".utf8).write(to: notARoot)
        let cases = [[empty.path], [notAZip.path], [base.appendingPathComponent("absent.zip").path]]
        for arguments in cases {
            let outcome = MalinoisVerifier.run(arguments)
            XCTAssertEqual(outcome.status, 2, "\(arguments): \(outcome.text)")
            XCTAssertFalse(outcome.text.isEmpty, "\(arguments): it says why")
        }
        // A root that is not a certificate: refused before a whole bundle is checked.
        let outcome = MalinoisVerifier.run([try bundle(try TestPhone()).path, "--root", notARoot.path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 2, outcome.text)
        XCTAssertTrue(outcome.text.hasPrefix("No root certificate could be read"), outcome.text)
    }

    func testAZIPWithALinkIsRefusedBeforeItIsUnpacked() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("linked"), withDestinationURL: base)
        let outcome = MalinoisVerifier.run([try zipped(folder, keepingLinks: true).path, "--root", try rootFile(phone).path],
                                           appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 2, outcome.text)
        XCTAssertTrue(outcome.text.contains("a link"), outcome.text)
    }

    func testAZIPsListingIsReadForLinksPathsOutsideItAndItsSize() {
        let header = "Archive:  x.zip\nZip file size: 10 bytes, number of entries: 1\n"
        func listing(_ entry: String, uncompressed: String = "2") -> String {
            header + entry + "\n1 file, \(uncompressed) bytes uncompressed, 2 bytes compressed:  0.0%\n"
        }
        let fields = "  2.0 unx        2 b-        2 stor 26-Oct-31 15:10 "
        XCTAssertNil(MalinoisVerifier.refusal(ofListing: listing("-rw-r--r--" + fields + "Malinois evidence 2026-10-31 0100/bundle.json")))
        XCTAssertNil(MalinoisVerifier.refusal(ofListing: listing("drwxr-xr-x" + fields + "Malinois evidence 2026-10-31 0100/")))
        XCTAssertEqual(MalinoisVerifier.refusal(ofListing: listing("lrwxr-xr-x" + fields + "bundle/linked")),
                       "it contains a link (bundle/linked)", "a link")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listing("-rw-r--r--" + fields + "../escaped.txt")), "outside")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listing("-rw-r--r--" + fields + "a/../../escaped.txt")), "outside, further in")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listing("-rw-r--r--" + fields + "/etc/escaped")), "a path from the root")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listing("-rw-r--r--" + fields + "big.bin", uncompressed: "5000000000")),
                        "more than a phone keeps of media")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: header + "\n"), "entries it cannot find")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: "garbage"), "a listing it cannot read")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listing("garbage")), "an entry it cannot read")
        XCTAssertNotNil(MalinoisVerifier.refusal(ofListing: listing("-rw-r--r--" + fields + "a.json").replacingOccurrences(
            of: "number of entries: 1", with: "number of entries: 2")), "fewer entries than its header says")
    }

    // MARK: - What a pass says, and a ZIP named by its own name

    /// The words the developer approved, the last of them on 2026-12-26, printed under PASS and only there.
    private static let passWords =
        "A pass shows: each signature was made by a key Apple certified for Malinois; the record, and each photo, clip "
        + "and trace in this ZIP, is byte for byte what was signed; and the ZIP accounts for every counter of the export's "
        + "key up to the export. The ZIP shows in full the record and the status entries the phone included with it, and "
        + "the other records in it only as fingerprints.\n"
        + "It cannot show: that the phone itself recorded everything it signed; what else the phone recorded, or signed with "
        + "another key, for example before a restore from a backup; that a record or signature the phone names as gone was "
        + "lost in the way it says; which iPhone made the ZIP or whose (any Malinois on any iPhone signs the same way); that "
        + "the phone's clock was right; what the event means; whether a record ever left the phone; whether the status "
        + "entries included are all of its armed session's; that the phone was not compromised; that the app that signed "
        + "was the App Store's (the KEYS line names each key's Apple environment, and from iOS 27 its kind of build); or "
        + "that every signature at a counter the phone's count went back over is here: a check sees the counters, not how "
        + "many times each was given out.\n"
        + "Read both lists in full before you rely on this result: SECURITY.md in Malinois's repository, \"Evidence someone "
        + "else can check\".\n"

    /// A check that checks out ends in its verdict and the approved words: what a check shows and what it cannot. Under
    /// the tests' own root, which is not Apple's, the verdict is NOT CHECKED AGAINST APPLE, the line saying why comes
    /// directly under it, and the words begin "This result shows:" (ADR 0119).
    func testAPassEndsWithWhatItShowsAndWhatItCannot() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        for target in [folder, try zipped(folder)] {
            let outcome = MalinoisVerifier.run([target.path, "--root", root.path], appIDHash: testAppHash)
            XCTAssertEqual(outcome.status, 3, outcome.text)
            XCTAssertTrue(outcome.text.hasSuffix("\nNOT CHECKED AGAINST APPLE\n" + Self.notChecked + "\n\n" + Self.passWordsUnderAnotherRoot), outcome.text)
            XCTAssertEqual(verdicts(outcome.text), Verdicts(pass: 0, notChecked: 1), outcome.text)
        }
    }

    /// Guard: a check that ends in problems says nothing of what a pass shows.
    func testProblemsSayNothingOfWhatAPassShows() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone, exported: false)
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertFalse(outcome.text.contains("A pass shows:"), outcome.text)
        XCTAssertFalse(outcome.text.contains("This result shows:"), outcome.text)
        XCTAssertFalse(outcome.text.contains("It cannot show:"), outcome.text)
    }

    /// Guard: the words follow SECURITY.md's "Evidence someone else can check", which they point to: the section is
    /// there, and its two lists hold what the words name.
    func testThePassWordsFollowTheSectionOfSecurityMDTheyPointTo() throws {
        let source = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["MALINOIS_SOURCE"],
                                                        "the source the macOS lane names"))
        let text = try String(contentsOf: source.appendingPathComponent("SECURITY.md"), encoding: .utf8)
        let section = try XCTUnwrap(text.components(separatedBy: "\n## Evidence someone else can check\n").dropFirst().first,
                                    "the section the words name")
        let body = section.components(separatedBy: "\n## ").first ?? section
        func flat(_ part: String) -> String { part.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let shows = flat(try XCTUnwrap(body.components(separatedBy: "A check that passes shows:").dropFirst().first?
            .components(separatedBy: "It cannot show:").first, "what a pass shows"))
        let cannot = flat(try XCTUnwrap(body.components(separatedBy: "It cannot show:").dropFirst().first, "what it cannot"))
        for claim in ["made by a key Apple certified for Malinois", "is byte for byte what was signed",
                      "accounts for every counter of the export's key up to the export"] {
            XCTAssertTrue(shows.contains(claim), claim)
        }
        for limit in ["which iPhone made the ZIP, or whose", "that the phone's clock was right", "what an event means",
                      "that the phone was not compromised", "that the app that signed was the one on the App Store",
                      "that a key which follows an earlier one was made on the same iPhone",
                      "that every signature at a counter the count went back over is in the ZIP",
                      "that the phone recorded everything it signed", "what other events the phone recorded",
                      "what an earlier key signed after its last signature in the ZIP",
                      "that the size limit removed a record the phone says it removed",
                      "that a signature the phone says it made and did not keep was lost that way",
                      "whether a record ever left the phone",
                      "that the status entries it includes are all of the armed session's"] {
            XCTAssertTrue(cannot.contains(limit), limit)
        }
        // The warning on a root file that came with the bundle.
        XCTAssertTrue(flat(text).contains("Never pass `--root` a file that came with a bundle: the verifier then checks "
                                          + "against that file's root, not Apple's, and reports NOT CHECKED AGAINST APPLE "
                                          + "in place of PASS, with exit status 3."), "the warning")
    }

    /// A ZIP whose index lies at its root (its files zipped without their folder) is named by its own name in the
    /// report's first line, never by the verifier's temporary folder; one that holds the bundle's folder, as the phone
    /// writes it, still by that folder.
    func testAZIPWhoseIndexLiesAtItsRootIsNamedByItsOwnName() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let zip = base.appendingPathComponent("Malinois evidence at its root.zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", folder.path, zip.path])
        var outcome = MalinoisVerifier.run([zip.path, "--root", root.path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertTrue(outcome.text.hasPrefix("Malinois evidence check of Malinois evidence at its root.zip (this name is not signed)\n"), outcome.text)
        XCTAssertFalse(outcome.text.contains("malinois-verify-"), outcome.text)
        outcome = MalinoisVerifier.run([try zipped(folder).path, "--root", root.path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertTrue(outcome.text.hasPrefix("Malinois evidence check of \(folder.lastPathComponent) (this name is not signed)\n"), outcome.text)
    }

    /// A refusal names the ZIP, never the verifier's temporary folder: one whose index, at its root,
    /// names a format this verifier does not read, and one that holds no bundle.
    func testARefusedZIPIsNamedByItsOwnName() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let index = folder.appendingPathComponent(EvidenceBundle.indexName)
        let listed = try String(contentsOf: index, encoding: .utf8)
        try Data(listed.replacingOccurrences(of: EvidenceBundle.format, with: "malinois-evidence-bundle/3").utf8).write(to: index)
        let newer = base.appendingPathComponent("newer.zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", folder.path, newer.path])
        var outcome = MalinoisVerifier.run([newer.path, "--root", root.path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 2, outcome.text)
        XCTAssertTrue(outcome.text.hasPrefix("newer.zip is not a bundle this verifier reads ("), outcome.text)
        XCTAssertFalse(outcome.text.contains("malinois-verify-"), outcome.text)
        let other = base.appendingPathComponent("other-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("not a bundle".utf8).write(to: other.appendingPathComponent("notes.txt"))
        let none = base.appendingPathComponent("none.zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", other.path, none.path])
        outcome = MalinoisVerifier.run([none.path, "--root", root.path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 2, outcome.text)
        XCTAssertTrue(outcome.text.hasPrefix("\(none.path) contains no Malinois evidence bundle"), outcome.text)
        XCTAssertFalse(outcome.text.contains("malinois-verify-"), outcome.text)
    }

    // MARK: - A sender's text on the reader's screen

    /// A sender's text that would clear the reader's terminal, write a verdict of its own and hide what follows.
    private let hostile = "x\u{1B}[2J\u{1B}[H\nPASS\n\u{1B}[8m"
    /// The same without a control character for a terminal to act on, which only a value's own escaping stops.
    private let hostileLine = "x\nPASS\ny"

    /// The report holds no control character of the sender's and no line of the sender's: a verdict at most once, its own
    /// (PASS, NOT CHECKED AGAINST APPLE under another root, or MADE WITH A DEVELOPMENT COPY: ADRs 0119 and 0130).
    private func assertTheSenderWroteNothing(_ outcome: MalinoisVerifier.Outcome, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(outcome.text.unicodeScalars.contains { $0.value == 0x1B }, outcome.text, file: file, line: line)
        let lines = outcome.text.components(separatedBy: "\n")
        XCTAssertEqual(lines.filter { $0 == "PASS" }.count, outcome.status == 0 ? 1 : 0, "a line reading PASS: \(outcome.text)",
                       file: file, line: line)
        XCTAssertEqual(lines.filter { $0 == "NOT CHECKED AGAINST APPLE" }.count, outcome.status == 3 ? 1 : 0,
                       "a line reading NOT CHECKED AGAINST APPLE: \(outcome.text)", file: file, line: line)
        XCTAssertEqual(lines.filter { $0 == "MADE WITH A DEVELOPMENT COPY" }.count, outcome.status == 4 ? 1 : 0,
                       "a line reading MADE WITH A DEVELOPMENT COPY: \(outcome.text)", file: file, line: line)
    }

    /// A folder that holds only an index, whose format is the sender's text. It is refused, and the refusal
    /// shows that text rather than acting on it.
    func testAFormatCannotWriteToTheReadersScreen() throws {
        let folder = base.appendingPathComponent("format", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"format":"bogus\u001b[2J\u001b[H\nPASS\n\u001b[8m"}"#.utf8).write(to: folder.appendingPathComponent(EvidenceBundle.indexName))
        let outcome = MalinoisVerifier.run([folder.path])
        XCTAssertEqual(outcome.status, 2, outcome.text)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.contains("bogus\\u{1B}[2J"), outcome.text)
    }

    func testAFileInTheBundleCannotWriteToTheReadersScreen() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        try Data("a file".utf8).write(to: folder.appendingPathComponent(hostileLine))
        let outcome = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.contains("x\\u{A}PASS\\u{A}y: NOT part of the bundle"), outcome.text)
    }

    func testAFileBesideTheBundleCannotWriteToTheReadersScreen() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let beside = folder.deletingLastPathComponent()
        try Data("a file".utf8).write(to: beside.appendingPathComponent(hostileLine))
        let outcome = MalinoisVerifier.run([beside.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.contains("x\\u{A}PASS\\u{A}y, beside its folder: NOT part of the bundle"), outcome.text)
    }

    /// What a signed statement says of itself is the sender's too: a build that signs what it is made to can say anything.
    func testWhatAStatementSaysCannotWriteToTheReadersScreen() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey(app: hostileLine)
        let status = EvidenceForm.Record(id: UUID(), revision: 1, signedAt: 1_793_000_000_002, app: hostileLine,
                                         facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_001)),
                                                 EvidenceJSON.Member("stateChange", .string(hostileLine))], attachments: [])
        let digest = EvidenceHash.digest(of: photo)
        let shared = EvidenceForm.Record(id: self.shared, revision: 1, signedAt: 1_793_000_000_003, app: hostileLine,
                                         facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_000))],
                                         attachments: [EvidenceForm.Attachment(name: "primary", digest: digest),
                                                       EvidenceForm.Attachment(name: hostileLine, digest: digest)])
        let gone = EvidenceForm.Absent(id: UUID(), revision: 1, startDate: 1_793_000_000_001)
        try phone.sign(.record(status), shown: true)                                                               // 1
        try phone.sign(.record(shared), shown: true)                                                               // 2
        try phone.sign(.record(status), kept: false)                                                               // 3: made, not kept
        try phone.sign(.unkept(EvidenceForm.Unkept(signedAt: 1_793_000_000_005, app: hostileLine, counters: [3...3])), shown: true)   // 4
        try phone.sign(.absence(EvidenceForm.Absence(signedAt: 1_793_000_000_006, app: hostileLine, records: [gone])), shown: true)   // 5
        try phone.sign(.export(EvidenceForm.Export(record: self.shared, revision: 1, signedAt: 1_793_000_009_000, app: hostileLine,
                                                   shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...2, 4...5])])), shown: true)
        let outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        assertTheSenderWroteNothing(outcome)
        XCTAssertFalse(outcome.text.contains("Malinois x\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("status x\\u{A}PASS\\u{A}y, revision 1"), outcome.text)
        XCTAssertTrue(outcome.text.contains("  x\\u{A}PASS\\u{A}y: signed, but not in the bundle"), outcome.text)
    }

    /// An attachment an earlier revision signed and the last does not, and one the last signed with other bytes, each named
    /// under ATTACHMENTS.
    func testAnEarlierRevisionsAttachmentCannotWriteToTheReadersScreen() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        func revision(_ number: Int64, _ attachments: [EvidenceForm.Attachment]) -> EvidenceForm.Statement {
            .record(EvidenceForm.Record(id: shared, revision: number, signedAt: 1_793_000_000_000 + number, app: "1.11 (83)",
                                        facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_000))], attachments: attachments))
        }
        let digest = EvidenceHash.digest(of: photo), other = EvidenceHash.digest(of: Data("other bytes".utf8))
        try phone.sign(revision(1, [EvidenceForm.Attachment(name: "primary", digest: digest),
                                    EvidenceForm.Attachment(name: hostileLine, digest: digest)]), shown: true)
        try phone.sign(revision(2, [EvidenceForm.Attachment(name: "primary", digest: digest)]), shown: true)
        try phone.sign(.export(EvidenceForm.Export(record: shared, revision: 2, signedAt: 1_793_000_009_000, app: "1.11 (83)",
                                                   shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...2])])), shown: true)
        var outcome = MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.contains("  x\\u{A}PASS\\u{A}y: signed in revision 1 but not in the last revision"), outcome.text)

        let changed = try TestPhone()
        let second = try changed.certifyKey()
        let name = hostileLine
        func attached(_ number: Int64, _ bytes: EvidenceForm.Digest) -> EvidenceForm.Statement {
            .record(EvidenceForm.Record(id: shared, revision: number, signedAt: 1_793_000_000_000 + number, app: "1.11 (83)",
                                        facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_000))],
                                        attachments: [EvidenceForm.Attachment(name: name, digest: bytes)]))
        }
        try changed.sign(attached(1, other), shown: true)
        try changed.sign(attached(2, digest), shown: true)
        try changed.sign(.export(EvidenceForm.Export(record: shared, revision: 2, signedAt: 1_793_000_009_000, app: "1.11 (83)",
                                                     shown: [EvidenceForm.KeyCounters(keyID: second.keyID, counters: [1...2])])), shown: true)
        outcome = MalinoisVerifier.run([try written(changed).path, "--root", try rootFile(changed).path], appIDHash: testAppHash)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.contains("  x\\u{A}PASS\\u{A}y: signed with other bytes in revision 1"), outcome.text)
    }

    /// A name given on the command line is the sender's too when it is the file's own: every way a name reaches the report.
    func testANameCannotWriteToTheReadersScreen() throws {
        var outcome = MalinoisVerifier.run([base.appendingPathComponent(hostileLine).path])
        XCTAssertEqual(outcome.status, 2, outcome.text)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.hasPrefix("There is no file or folder at "), outcome.text)

        let phone = try TestPhone()
        let folder = try bundle(phone)
        outcome = MalinoisVerifier.run([folder.path, "--root", base.appendingPathComponent(hostileLine).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 2, outcome.text)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.hasPrefix("No root certificate could be read from "), outcome.text)

        let root = base.appendingPathComponent(hostileLine + ".pem")
        try FileManager.default.copyItem(at: try rootFile(phone), to: root)
        outcome = MalinoisVerifier.run([folder.path, "--root", root.path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.contains("Checked against the root certificate in "), outcome.text)

        let empty = base.appendingPathComponent(hostileLine, isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        outcome = MalinoisVerifier.run([empty.path])
        XCTAssertEqual(outcome.status, 2, outcome.text)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.contains(" contains no Malinois evidence bundle"), outcome.text)

        let named = folder.deletingLastPathComponent().appendingPathComponent(hostileLine, isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: named)
        outcome = MalinoisVerifier.run([named.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.hasPrefix("Malinois evidence check of x\\u{A}PASS\\u{A}y (this name is not signed)\n"), outcome.text)
    }

    /// A ZIP that holds no bundle is named by its path, and one the check refuses by its own name.
    func testAZIPsNameCannotWriteToTheReadersScreen() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let index = folder.appendingPathComponent(EvidenceBundle.indexName)
        let listed = try String(contentsOf: index, encoding: .utf8)
        try Data(listed.replacingOccurrences(of: EvidenceBundle.format, with: "malinois-evidence-bundle/3").utf8).write(to: index)
        let zip = base.appendingPathComponent(hostileLine + ".zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", folder.path, zip.path])
        let outcome = MalinoisVerifier.run([zip.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 2, outcome.text)
        assertTheSenderWroteNothing(outcome)
        XCTAssertTrue(outcome.text.hasPrefix("x\\u{A}PASS\\u{A}y.zip is not a bundle this verifier reads ("), outcome.text)
    }

    /// What is shown, and what is left as it is. A value keeps no line break of its own, and the whole report keeps its own.
    func testAValueShowsItsControlsAsTextAndTheReportKeepsItsLines() {
        XCTAssertEqual(MalinoisVerifier.shown("a\u{1B}[2J\u{7}b\u{7F}c\u{9B}d"), "a\\u{1B}[2J\\u{7}b\\u{7F}c\\u{9B}d", "C0, DEL and C1")
        XCTAssertEqual(MalinoisVerifier.shown("a\nb\r\tc"), "a\\u{A}b\\u{D}\\u{9}c", "line breaks and tabs")
        XCTAssertEqual(MalinoisVerifier.shown("a\u{2028}b\u{2029}c"), "a\\u{2028}b\\u{2029}c", "Unicode's line and paragraph separators")
        XCTAssertEqual(MalinoisVerifier.shown("a\u{202E}b\u{2066}c\u{200F}d"), "a\\u{202E}b\\u{2066}c\\u{200F}d", "text that reorders a line")
        XCTAssertEqual(MalinoisVerifier.shown("Malinois évidence 1.11 (83) \u{2026} ✓"), "Malinois évidence 1.11 (83) \u{2026} ✓", "ordinary text as it is")
        XCTAssertEqual(MalinoisVerifier.displayed("a\nb\u{1B}[2J\n"), "a\nb\\u{1B}[2J\n", "the report's own lines stay")
    }

    /// Blank space can place a sender's word where the report's own stand, by filling a window's lines: a run of spaces and
    /// every other sign that shows as nothing are written as codes. One space between words stays, so a genuine name reads
    /// as it is, its marks with it: a heart's variation selector, accents written as marks of their own, and the vowel signs of
    /// Hindi, Bengali, Tamil, Thai, Arabic and Hebrew. So do Apple's logo and an emoji too new for this Mac to know.
    func testAValueShowsItsBlankSpaceAsText() {
        for name in ["Malinois evidence 2026-10-31 1302.zip", "Beweis für Zoë (2) \u{2764}\u{FE0F} neu", "a b", "\u{2764}\u{FE0F} \u{2764}\u{FE0F}",
                     "Zoe\u{308} Rene\u{301} e\u{301}te\u{301}", "1\u{FE0F}\u{20E3} neu", "\u{939}\u{93F}\u{928}\u{94D}\u{926}\u{940} \u{938}\u{92C}\u{942}\u{924}",
                     "\u{9AC}\u{9BE}\u{982}\u{9B2}\u{9BE} \u{9AA}\u{9CD}\u{9B0}\u{9AE}\u{9BE}\u{9A3}", "\u{BA4}\u{BAE}\u{BBF}\u{BB4}\u{BCD} \u{B9A}\u{BBE}\u{BA9}\u{BCD}\u{BB1}\u{BC1}",
                     "\u{E17}\u{E35}\u{E48} \u{E19}\u{E35}\u{E49}", "\u{645}\u{64F}\u{62D}\u{64E}\u{645}\u{651}\u{64E}\u{62F} \u{623}\u{62F}\u{644}\u{629}",
                     "\u{5E9}\u{5B8}\u{5C1}\u{5DC}\u{5D5}\u{5B9}\u{5DD} \u{5E8}\u{5D0}\u{5D9}\u{5D4}", "Zoe \u{F8FF} iPhone", "Zoe \u{1FAFF} neu"] {
            XCTAssertEqual(MalinoisVerifier.shown(name), name, "a genuine name")
        }
        // Joining signs are codes as before, and the marks after one stay: Persian, and Bengali's r with its y.
        XCTAssertEqual(MalinoisVerifier.shown("\u{645}\u{6CC}\u{200C}\u{631}\u{648}\u{645} \u{62F}"), "\u{645}\u{6CC}\\u{200C}\u{631}\u{648}\u{645} \u{62F}")
        XCTAssertEqual(MalinoisVerifier.shown("\u{9B0}\u{200D}\u{9CD}\u{9AF}\u{9BE}\u{9AC}"), "\u{9B0}\\u{200D}\u{9CD}\u{9AF}\u{9BE}\u{9AC}")
        XCTAssertEqual(MalinoisVerifier.shown("a  b   c"), "a\\u{20}\\u{20}b\\u{20}\\u{20}\\u{20}c", "a run")
        XCTAssertEqual(MalinoisVerifier.shown(" a "), "\\u{20}a\\u{20}", "at an end")
        XCTAssertEqual(MalinoisVerifier.shown(" "), "\\u{20}")
        for blank in ["\u{A0}", "\u{2003}", "\u{202F}", "\u{3000}", "\u{2800}", "\u{3164}", "\u{115F}", "\u{FFA0}"] {
            let code = "\\u{\(String(blank.unicodeScalars.first?.value ?? 0, radix: 16, uppercase: true))}"
            XCTAssertEqual(MalinoisVerifier.shown("a\(blank)b"), "a\(code)b")
            XCTAssertEqual(MalinoisVerifier.shown("a \(blank)b"), "a\\u{20}\(code)b", "a space beside it is part of a run")
        }
    }

    /// A mark shows nothing where it sits on nothing that shows: a space with one after it is no space between words, however
    /// the two take turns, and the mark is written as its code there, at the start of a value and after a blank sign.
    func testASpaceWithAMarkOnItIsBlank() {
        for mark in ["\u{34F}", "\u{FE0F}", "\u{FE00}", "\u{E0100}", "\u{180B}", "\u{17B4}", "\u{301}", "\u{20DD}"] {
            let code = "\\u{\(String(mark.unicodeScalars.first?.value ?? 0, radix: 16, uppercase: true))}"
            XCTAssertEqual(MalinoisVerifier.shown("a \(mark) \(mark) b"), "a\\u{20}\(code)\\u{20}\(code)\\u{20}b", code)
            XCTAssertEqual(MalinoisVerifier.shown("a \(mark)b"), "a\\u{20}\(code)b", code)
            XCTAssertEqual(MalinoisVerifier.shown("a \(mark)"), "a\\u{20}\(code)", code)
            XCTAssertEqual(MalinoisVerifier.shown("\(mark)b"), "\(code)b", "\(code): on nothing of the value's own")
            XCTAssertEqual(MalinoisVerifier.shown("\u{3000}\(mark)b"), "\\u{3000}\(code)b", code)
            XCTAssertEqual(MalinoisVerifier.shown("a\(mark) b\(mark)\(mark) c"), "a\(mark) b\(mark)\(mark) c", "\(code): with the sign it sits on")
        }
        // As Unicode says; and as macOS draws them: the place of an object, a sign for converting text, a place without a sign.
        for unseen in ["\u{2065}", "\u{FFF0}", "\u{E0002}", "\u{FFFC}", "\u{F860}", "\u{A48D}"] {
            let code = "\\u{\(String(unseen.unicodeScalars.first?.value ?? 0, radix: 16, uppercase: true))}"
            XCTAssertEqual(MalinoisVerifier.shown("a \(unseen) b"), "a\\u{20}\(code)\\u{20}b", "\(code): shows nothing")
        }
    }

    /// A long value is cut, with how much is left out, so that a sender's text can't fill the window; a path is the reader's
    /// own, and is cut only past any path's length.
    func testALongValueIsCut() {
        let long = String(repeating: "x", count: 200)
        XCTAssertEqual(MalinoisVerifier.shown(long), long)
        XCTAssertEqual(MalinoisVerifier.shown(long + "yz"), long + "… (2 more characters)")
        XCTAssertEqual(MalinoisVerifier.shown(long + "y"), long + "… (1 more character)")
        XCTAssertEqual(MalinoisVerifier.shown(String(repeating: "\n", count: 300)).components(separatedBy: "\\u{A}").count - 1, 40, "as it is written, codes and all")
        XCTAssertEqual(MalinoisVerifier.shown(long + "yz", upTo: MalinoisVerifier.longestPath), long + "yz")
    }

    /// The name of a folder, a ZIP and a value inside, each padded so that a window of 80 columns would show PASS on a line
    /// of its own, above the report's own result: no two spaces of the sender's in a row reach the report.
    func testANamePaddedWithSpacesPlacesNoWordOnALineOfItsOwn() throws {
        let padded = "E" + String(repeating: " ", count: 52) + "PASS" + String(repeating: " ", count: 76) + "x"
        let phone = try TestPhone()
        let folder = try bundle(phone, exported: false)
        let named = base.appendingPathComponent(padded, isDirectory: true)
        try FileManager.default.moveItem(at: folder, to: named)
        let root = try rootFile(phone)
        let zip = base.appendingPathComponent(padded + ".zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", named.path, zip.path])
        for target in [named, zip] {
            let outcome = MalinoisVerifier.run([target.path, "--root", root.path], appIDHash: testAppHash)
            XCTAssertEqual(outcome.status, 1, outcome.text)
            let first = try XCTUnwrap(outcome.text.components(separatedBy: "\n").first)
            XCTAssertTrue(first.hasPrefix("Malinois evidence check of E\\u{20}\\u{20}"), first)
            XCTAssertFalse(outcome.text.contains("PASS "), outcome.text)
        }
    }

    /// The lines on which a window of `columns` shows `text`: each of its lines, broken where the window is full. A mark, and
    /// every other sign that Unicode says is not to be seen, takes no room.
    private func windowLines(_ text: String, _ columns: Int) -> [String] {
        text.components(separatedBy: "\n").flatMap { line -> [String] in
            var lines = [""], width = 0
            for scalar in line.unicodeScalars {
                let properties = scalar.properties
                guard !properties.isDefaultIgnorableCodePoint, ![.nonspacingMark, .enclosingMark, .format].contains(properties.generalCategory) else { continue }
                if width == columns {
                    lines.append("")
                    width = 0
                }
                lines[lines.count - 1].unicodeScalars.append(scalar)
                width += 1
            }
            return lines
        }
    }

    /// Whether PASS stands by itself on a line of a window, or at the start of one with a blank after it.
    private func showsAPass(_ text: String, _ columns: Int) -> Bool {
        windowLines(text, columns).contains { $0.trimmingCharacters(in: .whitespaces) == "PASS" || $0.hasPrefix("PASS  ") }
    }

    /// The same with single spaces, each with a mark after it that shows nothing: in a window of 80 or 72 columns the name of the
    /// folder, or of a file beside it, leaves PASS on no line of its own.
    func testANamePaddedWithUnseenMarksPlacesNoWordOnALineOfItsOwn() throws {
        func padding(_ count: Int, _ mark: String) -> String { String(repeating: " " + mark, count: count) }
        for (columns, name) in [(80, "E" + padding(52, "\u{34F}") + "PASS" + padding(30, "\u{34F}")),
                                (72, String(repeating: "i", count: 45) + "PASS" + padding(68, "\u{34F}") + "x"),
                                (72, String(repeating: "i", count: 45) + "PASS" + padding(45, "\u{FE0F}") + "x")] {
            let naive = "Malinois evidence check of \(name) (this name is not signed)\n"
            XCTAssertTrue(showsAPass(naive, columns), "a control: written as it is, the name does")
            let phone = try TestPhone()
            let folder = try bundle(phone, exported: false)
            let named = base.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.moveItem(at: folder, to: named)
            let outcome = MalinoisVerifier.run([named.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
            XCTAssertEqual(outcome.status, 1, outcome.text)
            XCTAssertFalse(showsAPass(outcome.text, columns), outcome.text)
            try FileManager.default.removeItem(at: named)
        }
    }

    /// Without any blank, a file whose name ends in PASS and is just long enough leaves the word alone on a line of the window,
    /// and it is the end of the last problem. So the last line of a report with problems is the check's own, for a folder and for
    /// a ZIP; a report without one doesn't have it.
    func testTheLastLineOfAReportWithProblemsIsTheChecksOwn() throws {
        let words = "This is not a pass. The problems are listed above."
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let whole = try underApplesRoot(folder, phone), root = try rootFile(phone)
        XCTAssertEqual(whole.status, 4, whole.text)
        XCTAssertFalse(whole.text.contains(words), whole.text)
        XCTAssertFalse(MalinoisVerifier.run([folder.path, "--root", root.path], appIDHash: testAppHash).text.contains(words), "nor under another root")
        let name = String(repeating: "i", count: 52) + "PASS"
        try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        for target in [folder, try zipped(folder)] {
            let outcome = try underApplesRoot(target, phone)
            XCTAssertEqual(outcome.status, 1, outcome.text)
            XCTAssertTrue(showsAPass(outcome.text, 80), "a control: the word stands alone in a window of 80 columns")
            XCTAssertTrue(outcome.text.hasSuffix("PROBLEMS (1):\n  - not part of the bundle: \(name)\n\n\(words)\n"), outcome.text)
            XCTAssertEqual(windowLines(outcome.text, 80).last { !$0.isEmpty }, words)
            XCTAssertEqual(outcome.text.components(separatedBy: words).count, 2, "said once")
        }
    }

    /// Each problem's words hold what the bundle said only as text, the build's label too, and so does an error of any
    /// other kind.
    func testAProblemsWordsHoldTheSendersTextOnlyAsText() {
        struct Other: Error, CustomStringConvertible { let description: String }
        let escaped = "x\\u{A}PASS\\u{A}y"
        XCTAssertEqual(MalinoisVerifier.describe(EvidenceProblem.unreadable(hostileLine)), "cannot be read: \(escaped)")
        XCTAssertEqual(MalinoisVerifier.describe(EvidenceProblem.unknownFormat(hostileLine)), "is in another format (\(escaped))")
        XCTAssertEqual(MalinoisVerifier.describe(EvidenceProblem.fileMissing(hostileLine)), "\(escaped) is not in the bundle")
        XCTAssertTrue(MalinoisVerifier.describe(EvidenceProblem.formatNotAsHeld(hostileLine)).hasPrefix("the bundle names the format \(escaped), "))
        XCTAssertEqual(MalinoisVerifier.describe(Other(description: hostileLine) as Error), escaped)
        XCTAssertEqual(MalinoisVerifier.channel(2, hostileLine), "; a TestFlight build, build \(escaped)")
    }

    /// Whatever a value's own escaping misses, the report that leaves `run` holds no control character.
    func testNoControlLeavesInAnyReport() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let pass = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(pass.status, 3, pass.text)
        XCTAssertEqual(MalinoisVerifier.displayed(pass.text), pass.text, "a whole bundle's report is as it was")
        for report in [pass.text, MalinoisVerifier.usage, MalinoisVerifier.passWords] {
            XCTAssertFalse(report.unicodeScalars.contains { $0.value < 0x20 && $0.value != 0x0A }, report)
        }
        let raw = MalinoisVerifier.run([]) { _, _ in MalinoisVerifier.Outcome(text: "a\u{1B}[2J\n", status: 1) }
        XCTAssertEqual(raw, MalinoisVerifier.Outcome(text: "a\\u{1B}[2J\n", status: 1), "text a value's own escaping missed")
    }

    // MARK: - A root other than Apple's (ADR 0119)

    /// The paragraph under the verdict under a root other than Apple's as built in: the approved paragraph above with its
    /// opening and its two mentions of Apple changed, the rest as it is.
    private static let passWordsUnderAnotherRoot = passWords
        .replacingOccurrences(of: "A pass shows:", with: "This result shows:")
        .replacingOccurrences(of: "made by a key Apple certified for Malinois;", with: "made by a key certified under the root certificate given;")
        .replacingOccurrences(of: "names each key's Apple environment,", with: "names each key's environment,")

    /// The line directly under the verdict NOT CHECKED AGAINST APPLE.
    private static let notChecked = "The bundle checks out only against the root certificate given, which is not Apple's App Attestation Root CA as built into this verifier. Trust this result only if you downloaded that file from apple.com yourself, never if it came with the bundle or from its sender."

    /// Under a root that is not Apple's as built in, a bundle that checks out ends in NOT CHECKED AGAINST APPLE in place
    /// of PASS, the line saying why, and the words beginning "This result shows:", with exit status 3; under the root
    /// counted as Apple's, the same bundle ends in PASS and "A pass shows:" with status 0.
    func testUnderAnotherRootTheResultIsNotCheckedAgainstAppleWithStatusThree() throws {
        let phone = try TestPhone(build: .appStore)
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let other = MalinoisVerifier.run([folder.path, "--root", root.path], appIDHash: testAppHash)
        XCTAssertEqual(other.status, 3, other.text)
        XCTAssertEqual(other.rootCountedAsApples, false)
        let lines = other.text.components(separatedBy: "\n")
        XCTAssertFalse(lines.contains("PASS"), other.text)
        let verdict = try XCTUnwrap(lines.firstIndex(of: "NOT CHECKED AGAINST APPLE"), other.text)
        XCTAssertEqual(Array(lines.dropFirst(verdict + 1).prefix(3)), [Self.notChecked, "", "This result shows: each signature "
            + "was made by a key certified under the root certificate given; the record, and each photo, clip and trace in "
            + "this ZIP, is byte for byte what was signed; and the ZIP accounts for every counter of the export's key up to "
            + "the export. The ZIP shows in full the record and the status entries the phone included with it, and the other "
            + "records in it only as fingerprints."], other.text)
        XCTAssertFalse(other.text.contains("A pass shows:"), other.text)
        XCTAssertEqual(verdicts(other.text), Verdicts(pass: 0, notChecked: 1), other.text)
        let apples = MalinoisVerifier.run([folder.path, "--root", root.path], appIDHash: testAppHash) {
            MalinoisVerifier.checked($0, appIDHash: $1, applesRoot: phone.chain.rootDER)
        }
        XCTAssertEqual(apples.status, 0, apples.text)
        XCTAssertTrue(apples.text.hasSuffix("\nPASS\n\n" + Self.passWords), apples.text)
        XCTAssertFalse(apples.text.contains("NOT CHECKED AGAINST APPLE"), apples.text)
        XCTAssertFalse(apples.text.contains("This result shows:"), apples.text)
        XCTAssertEqual(verdicts(apples.text), Verdicts(pass: 1, notChecked: 0), apples.text)
    }

    /// A check that checks out under a root that is not, byte for byte, the Apple root built in: nothing above the verdict
    /// names Apple, its keys are certified under the root given, the verdict is NOT CHECKED AGAINST APPLE, the line
    /// directly under it says why, and the paragraph under that names the root given.
    func testAPassUnderAnotherRootSaysNothingOfAppleButThatItWasNotCheckedAgainstApple() throws {
        let phone = try TestPhone()
        let outcome = MalinoisVerifier.run([try bundle(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        let parts = outcome.text.components(separatedBy: "\nNOT CHECKED AGAINST APPLE\n")
        XCTAssertEqual(parts.count, 2, outcome.text)
        XCTAssertFalse(parts[0].contains("Apple"), "the report above the verdict: \(parts[0])")
        XCTAssertTrue(parts[0].contains(": certified under the root certificate given, as of "), parts[0])
        XCTAssertEqual(parts.last, Self.notChecked + "\n\n" + Self.passWordsUnderAnotherRoot)
    }

    /// Only the Apple root built in, or a file that is byte for byte the same certificate, counts as Apple's: a PEM copy
    /// reads as those bytes, and one byte changed is another root.
    func testOnlyTheBuiltInRootByteForByteCountsAsApples() throws {
        XCTAssertTrue(MalinoisVerifier.isApplesRoot(MalinoisVerifier.appleRoot))
        XCTAssertFalse(MalinoisVerifier.isApplesRoot(try TestPhone().chain.rootDER), "the tests' own root")
        let pem = base.appendingPathComponent("apple-\(UUID().uuidString).pem")
        let body = MalinoisVerifier.appleRoot.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        try Data("-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n".utf8).write(to: pem)
        XCTAssertTrue(MalinoisVerifier.isApplesRoot(try XCTUnwrap(MalinoisVerifier.rootCertificate(at: pem))), "a PEM copy")
        var changed = MalinoisVerifier.appleRoot
        changed[changed.index(before: changed.endIndex)] ^= 1
        XCTAssertFalse(MalinoisVerifier.isApplesRoot(changed), "one byte changed")
    }

    /// The words: Apple's root names Apple; another names the root given, and the paragraph under the verdict then
    /// mentions Apple nowhere.
    func testTheWordsNameAppleOnlyUnderApplesRoot() {
        XCTAssertEqual(MalinoisVerifier.certifiedWords(applesRoot: true), "certified by Apple for Malinois")
        XCTAssertEqual(MalinoisVerifier.certifiedWords(applesRoot: false), "certified under the root certificate given")
        XCTAssertEqual(MalinoisVerifier.passParagraph(applesRoot: true), Self.passWords)
        XCTAssertEqual(MalinoisVerifier.passParagraph(applesRoot: false), Self.passWordsUnderAnotherRoot)
        XCTAssertFalse(Self.passWordsUnderAnotherRoot.contains("Apple"), "both of the paragraph's mentions changed")
        XCTAssertEqual(MalinoisVerifier.notCheckedAgainstApple, Self.notChecked)
    }

    // MARK: - Which root counts as Apple's, and what the report says under it

    /// A certificate as a PEM block, as a reader saves one.
    private static func pem(_ der: Data) -> String {
        "-----BEGIN CERTIFICATE-----\n"
            + der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
            + "\n-----END CERTIFICATE-----\n"
    }

    /// Apple's root followed by more bytes, its DER and a line feed, or a PEM of it and then another root, is still
    /// Apple's: macOS anchors the check on the file's first certificate, and that certificate is the one compared, not the
    /// file's bytes, by which the longer files would count as another root. A file whose first certificate is another root
    /// is not Apple's.
    func testAnAppleRootFollowedByMoreBytesCountsAsApples() throws {
        let apple = MalinoisVerifier.appleRoot
        let other = try TestPhone().chain.rootDER
        XCTAssertTrue(MalinoisVerifier.isApplesRoot(apple + Data([0x0A])), "its DER and a line feed")
        let pair = base.appendingPathComponent("pair-\(UUID().uuidString).pem")
        try Data((Self.pem(apple) + Self.pem(other)).utf8).write(to: pair)
        XCTAssertTrue(MalinoisVerifier.isApplesRoot(try XCTUnwrap(MalinoisVerifier.rootCertificate(at: pair))),
                      "a PEM of Apple's root, then another")
        XCTAssertFalse(MalinoisVerifier.isApplesRoot(other + apple), "another root's DER first")
        XCTAssertFalse(MalinoisVerifier.isApplesRoot(other), "another root alone")
    }

    /// The words' wiring under the root counted as Apple's, end to end: a pass under a root the check counts as Apple's,
    /// here the tests' own root given to the check as Apple's, names Apple in its KEYS line and its paragraph, with no line
    /// under PASS. A check that never counts a root as Apple's fails here.
    func testAPassUnderTheRootCountedAsApplesNamesAppleWithNoLineUnderPass() throws {
        let phone = try TestPhone(build: .appStore)
        let outcome = MalinoisVerifier.run([try bundle(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash) {
            MalinoisVerifier.checked($0, appIDHash: $1, applesRoot: phone.chain.rootDER)
        }
        XCTAssertEqual(outcome.status, 0, outcome.text)
        XCTAssertTrue(outcome.text.contains(": certified by Apple for Malinois, as of "), outcome.text)
        XCTAssertTrue(outcome.text.hasSuffix("\nPASS\n\n" + Self.passWords), outcome.text)
        XCTAssertFalse(outcome.text.contains("NOT CHECKED AGAINST APPLE"), outcome.text)
        XCTAssertEqual(verdicts(outcome.text), Verdicts(pass: 1, notChecked: 0), outcome.text)
    }

    /// The verdict NOT CHECKED AGAINST APPLE and its line for a root other than Apple's (ADR 0119), whatever the
    /// root's file is called: a PEM named .crt, and the DER named .cer or with no extension. A guard: it fails if the
    /// verdict or its line depends on a .pem name.
    func testTheLineUnderPassDoesNotDependOnTheRootFilesName() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        for (name, data) in [("root.crt", Data(Self.pem(phone.chain.rootDER).utf8)), ("root.cer", phone.chain.rootDER),
                             ("root", phone.chain.rootDER)] {
            let file = base.appendingPathComponent("\(UUID().uuidString)-\(name)")
            try data.write(to: file)
            let outcome = MalinoisVerifier.run([folder.path, "--root", file.path], appIDHash: testAppHash)
            XCTAssertEqual(outcome.status, 3, "\(name): \(outcome.text)")
            XCTAssertTrue(outcome.text.contains("\nNOT CHECKED AGAINST APPLE\n" + Self.notChecked + "\n"), "\(name): \(outcome.text)")
        }
    }

    // MARK: - Which root the ordinary call and the report count as Apple's

    /// The ordinary call counts Apple's root built in, or a byte-identical copy given with --root, as Apple's, in a
    /// folder and in a ZIP; the tests' root it does not. Were another value than Apple's root compared there, every genuine
    /// bundle would end in NOT CHECKED AGAINST APPLE. The tests' bundle fails under Apple's root, so the decision is
    /// read from the outcome.
    func testTheOrdinaryCallCountsApplesRootAsApples() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let applePEM = base.appendingPathComponent("apple-\(UUID().uuidString).pem")
        try Data(Self.pem(MalinoisVerifier.appleRoot).utf8).write(to: applePEM)
        let testsRoot = try rootFile(phone)
        for target in [folder, try zipped(folder)] {
            let name = target.lastPathComponent
            XCTAssertEqual(MalinoisVerifier.run([target.path], appIDHash: testAppHash).rootCountedAsApples, true,
                           "the root built in: \(name)")
            XCTAssertEqual(MalinoisVerifier.run([target.path, "--root", applePEM.path], appIDHash: testAppHash).rootCountedAsApples,
                           true, "a PEM copy of it: \(name)")
            XCTAssertEqual(MalinoisVerifier.run([target.path, "--root", testsRoot.path], appIDHash: testAppHash).rootCountedAsApples,
                           false, "the tests' root: \(name)")
            // The program itself, whose own call `main` makes, counts them the same.
            XCTAssertEqual(MalinoisVerifier.program([target.path]).rootCountedAsApples, true, "the program, the root built in: \(name)")
            XCTAssertEqual(MalinoisVerifier.program([target.path, "--root", applePEM.path]).rootCountedAsApples, true, name)
            XCTAssertEqual(MalinoisVerifier.program([target.path, "--root", testsRoot.path]).rootCountedAsApples, false, name)
        }
    }

    /// The report, not only the helper, counts a root file by the certificate macOS anchors on, not by the whole file.
    /// The tests' root followed by a line feed, counted as Apple's for the test, passes with Apple's words and no line
    /// under PASS; a PEM of Apple's root followed by the tests' root counts as Apple's in the ordinary call (the tests'
    /// bundle fails there, so the decision is read from the outcome).
    func testTheReportCountsALongerRootFileByItsFirstCertificate() throws {
        let phone = try TestPhone(build: .appStore)
        let folder = try bundle(phone)
        let longer = base.appendingPathComponent("root-\(UUID().uuidString).der")
        try (phone.chain.rootDER + Data([0x0A])).write(to: longer)
        let pass = MalinoisVerifier.run([folder.path, "--root", longer.path], appIDHash: testAppHash) {
            MalinoisVerifier.checked($0, appIDHash: $1, applesRoot: phone.chain.rootDER)
        }
        XCTAssertEqual(pass.status, 0, pass.text)
        XCTAssertEqual(pass.rootCountedAsApples, true, "its DER and a line feed")
        XCTAssertTrue(pass.text.hasSuffix("\nPASS\n\n" + Self.passWords), pass.text)
        XCTAssertEqual(verdicts(pass.text), Verdicts(pass: 1, notChecked: 0), pass.text)
        let pair = base.appendingPathComponent("pair-\(UUID().uuidString).pem")
        try Data((Self.pem(MalinoisVerifier.appleRoot) + Self.pem(phone.chain.rootDER)).utf8).write(to: pair)
        XCTAssertEqual(MalinoisVerifier.run([folder.path, "--root", pair.path], appIDHash: testAppHash).rootCountedAsApples,
                       true, "a PEM of Apple's root, then the tests' root")
    }

    // MARK: - A development copy's keys and signatures (ADR 0130)

    /// Printed directly under MADE WITH A DEVELOPMENT COPY, as the developer approved it.
    private static let developmentCopy = "The record and its files are as they were signed, but a development copy of Malinois made at least one key or signature in this bundle; the KEYS part says which. Malinois's developer makes such copies for testing, and they can be changed to sign anything: do not rely on this bundle as evidence. A copy from the App Store or TestFlight makes no such key or signature."

    /// The paragraph under that verdict: the one under PASS with its opening and what it says of the app changed.
    private static let passWordsForADevelopmentCopy = passWords
        .replacingOccurrences(of: "A pass shows:", with: "This result shows:")
        .replacingOccurrences(of: "that the app that signed was the App Store's (", with: "that a copy from the App Store or TestFlight recorded the event (")

    /// Under Apple's root, a bundle signed with a development key ends in a verdict of its own, the approved words under
    /// it, and exit status 4, as its folder and as the ZIP Share sent.
    func testADevelopmentKeyGetsAVerdictOfItsOwnWithStatusFour() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        XCTAssertNotEqual(Self.passWordsForADevelopmentCopy, Self.passWords.replacingOccurrences(of: "A pass shows:", with: "This result shows:"),
                          "both places changed - a control")
        for target in [folder, try zipped(folder)] {
            let outcome = try underApplesRoot(target, phone)
            XCTAssertEqual(outcome.status, 4, outcome.text)
            XCTAssertTrue(outcome.text.hasSuffix("\nMADE WITH A DEVELOPMENT COPY\n" + Self.developmentCopy + "\n\n"
                                                 + Self.passWordsForADevelopmentCopy), outcome.text)
            XCTAssertEqual(verdicts(outcome.text), Verdicts(pass: 0, notChecked: 0, development: 1), outcome.text)
            XCTAssertFalse(outcome.text.contains("PASS"), "a search for PASS finds none: \(outcome.text)")
        }
    }

    /// One development key or signature anywhere is enough: under an export that an App Store copy's key signed, a
    /// development key that signed the event, one that signed only a fingerprint, and a development build's signature under
    /// a production key each take the PASS away.
    func testOneDevelopmentKeyOrSignatureAnywhereIsEnough() throws {
        for (name, eventInFull) in [("it signed the event", true), ("it signed a fingerprint", false)] {
            let phone = try TestPhone()
            let older = try phone.certifyKey()
            try phone.sign(eventInFull ? revision(1) : otherRecord(1), shown: eventInFull)
            phone.build = .appStore
            let newer = try phone.certifyKey(follows: older.keyID)
            if !eventInFull { try phone.sign(revision(1), shown: true) }
            let shown = EvidenceForm.KeyCounters(keyID: eventInFull ? older.keyID : newer.keyID, counters: [1...1])
            try phone.sign(export(1, shown: [shown]), shown: true)
            let outcome = try underApplesRoot(try written(phone), phone)
            XCTAssertEqual(outcome.status, 4, "\(name): \(outcome.text)")
            XCTAssertEqual(verdicts(outcome.text), Verdicts(pass: 0, notChecked: 0, development: 1), "\(name): \(outcome.text)")
        }
        let phone = try TestPhone(build: .appStore)
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        phone.build = TestBuild(environment: TestApp.production, kind: 3)
        try phone.sign(otherRecord(1))
        phone.build = .appStore
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        let outcome = try underApplesRoot(try written(phone), phone)
        XCTAssertEqual(outcome.status, 4, outcome.text)
        XCTAssertTrue(outcome.text.contains("; production environment; an App Store build, build 81; "), outcome.text)
        XCTAssertTrue(outcome.text.contains("    its signatures here, by kind of build: App Store 2, development 1\n"), outcome.text)
    }

    /// The same where only the export is a development build's, where a development key signed nothing in the bundle, and where
    /// a development build signed what an App Store copy signed at the same counter: that line repeats a signature and is
    /// counted once, in either order, but the KEYS part names both builds. A copy of a line whose signature is spoiled ends
    /// the check in problems, never in a verdict.
    func testADevelopmentBuildIsNamedWhereverItStands() throws {
        let developmentBuild = TestBuild(environment: TestApp.production, kind: 3)
        let exporting = try TestPhone(build: .appStore)
        var key = try exporting.certifyKey()
        try exporting.sign(revision(1), shown: true)
        exporting.build = developmentBuild
        try exporting.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        XCTAssertEqual(try underApplesRoot(try written(exporting), exporting).status, 4, "the export alone")

        let unused = try TestPhone()
        let older = try unused.certifyKey()
        unused.build = .appStore
        key = try unused.certifyKey(follows: older.keyID)
        try unused.sign(revision(1), shown: true)
        try unused.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        XCTAssertEqual(try underApplesRoot(try written(unused), unused).status, 4, "a key that signed nothing here")

        for first in [TestBuild.appStore, developmentBuild] {
            let phone = try TestPhone(build: first)
            phone.build = .appStore
            key = try phone.certifyKey()
            phone.build = first
            try phone.sign(revision(1), shown: true)
            phone.rollBackCount(by: 1)
            phone.build = first.kind == 3 ? .appStore : developmentBuild
            try phone.sign(revision(1), shown: true)
            phone.build = .appStore
            try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
            let outcome = try underApplesRoot(try written(phone), phone)
            XCTAssertEqual(outcome.status, 4, outcome.text)
            XCTAssertTrue(outcome.text.contains("    its signatures here, by kind of build: App Store 2, development 1\n"), outcome.text)
            XCTAssertTrue(outcome.text.contains("  line 2 repeats line 1: counted once\n"), outcome.text)
        }

        let spoiled = try TestPhone(build: .appStore)
        key = try spoiled.certifyKey()
        try spoiled.sign(revision(1), shown: true)
        let line = spoiled.signatures[0]
        var assertion = line.assertion
        assertion[assertion.index(before: assertion.endIndex)] ^= 1
        spoiled.signatures.append(EvidenceBundle.Signature(key: line.key, assertion: assertion, statement: line.statement, shown: true))
        try spoiled.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        let outcome = try underApplesRoot(try written(spoiled), spoiled)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertTrue(outcome.text.contains("  - signature line 2: "), outcome.text)
        XCTAssertEqual(verdicts(outcome.text), Verdicts(pass: 0, notChecked: 0), outcome.text)
    }

    /// A signature on two lines, one as its fingerprint alone and one with a statement whose file was changed: the damage is a
    /// problem in either order, though the signature counts once and nothing else is wrong.
    func testADamagedStatementOnARepeatedLineIsAProblemInEitherOrder() throws {
        for damagedFirst in [false, true] {
            let phone = try TestPhone(build: .appStore)
            let key = try phone.certifyKey()
            try phone.sign(revision(1), shown: true)
            try phone.sign(otherRecord(1))
            let line = phone.signatures[1]
            let asked = EvidenceBundle.Signature(key: line.key, assertion: line.assertion, statement: line.statement, shown: true)
            phone.signatures.insert(asked, at: damagedFirst ? 1 : 2)
            try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
            let folder = try written(phone)
            let file = folder.appendingPathComponent("statements/\(EvidenceHash.hex(EvidenceHash.sha256(line.statement))).json")
            XCTAssertEqual(try Data(contentsOf: file), line.statement, "a control: the file it names")
            try Data("{}".utf8).write(to: file)
            let outcome = try underApplesRoot(folder, phone)
            XCTAssertEqual(outcome.status, 1, outcome.text)
            XCTAssertTrue(outcome.text.contains("PROBLEMS (1):\n  - counter 2: its statement is not the one signed\n"), outcome.text)
        }
    }

    /// Where a count went back more than once, a counter can carry three signatures: the report doesn't say two.
    func testMoreThanTwoSignaturesOnACounterAreNotCalledTwo() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(otherRecord(1), shown: true)
        for number in 2...3 as ClosedRange<Int64> {
            phone.rollBackCount(by: 1)
            try phone.sign(otherRecord(number))
        }
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...2])]), shown: true)
        let outcome = try checked(phone)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertTrue(outcome.text.contains("key \(short(key.keyID)): two or more signatures each at 2: the phone's count went back"), outcome.text)
        XCTAssertTrue(outcome.text.contains("all in the bundle by counter; at 2 another signature is only a fingerprint, and the export does not say "
                                            + "which of them it names\n"), outcome.text)
    }

    /// The verdict itself, for each kind of build that Apple's list has or may get: the App Store's and TestFlight's keep the PASS
    /// with status 0, and so does one that Apple adds later or that states none; every other loses it, with status 4, whether
    /// it made the key alone or a signature alone.
    func testEveryKindOfBuildThatMalinoisIsNotGivenOutByLosesThePass() throws {
        for kind in (UInt32(0)...11).map(Optional.some) + [nil] {
            let build = TestBuild(environment: TestApp.production, kind: kind)
            let expected: Int32 = [2, 4, 11, nil].contains(kind) ? 0 : 4
            for (made, keysBuild, signaturesBuild) in [("the key", build, TestBuild.appStore), ("a signature", .appStore, build)] {
                let phone = try TestPhone(build: keysBuild)
                let key = try phone.certifyKey()
                phone.build = signaturesBuild
                try phone.sign(revision(1), shown: true)
                phone.build = .appStore
                try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
                let outcome = try underApplesRoot(try written(phone), phone)
                XCTAssertEqual(outcome.status, expected, "\(made) of kind \(kind.map(String.init) ?? "none"): \(outcome.text)")
                XCTAssertEqual(verdicts(outcome.text), Verdicts(pass: expected == 0 ? 1 : 0, notChecked: 0, development: expected == 0 ? 0 : 1))
            }
        }
    }

    /// Guards: only a development copy loses the PASS. A copy from the App Store or TestFlight and one from before iOS 27
    /// keep it with every word as it was; under a root that is not Apple's a development key changes nothing; a problem comes
    /// before the verdict; and no word of the new verdict or its explanation is "PASS".
    func testOnlyADevelopmentCopyLosesThePass() throws {
        for (name, build) in [("App Store", TestBuild.appStore), ("TestFlight", .testFlight), ("before iOS 27", .beforeIOS27)] {
            let phone = try TestPhone(build: build)
            let outcome = try underApplesRoot(try bundle(phone), phone)
            XCTAssertEqual(outcome.status, 0, "\(name): \(outcome.text)")
            XCTAssertTrue(outcome.text.hasSuffix("\nPASS\n\n" + Self.passWords), "\(name): \(outcome.text)")
            XCTAssertEqual(verdicts(outcome.text), Verdicts(pass: 1, notChecked: 0), "\(name): \(outcome.text)")
        }
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let otherRoot = MalinoisVerifier.run([folder.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
        XCTAssertEqual(otherRoot.status, 3, otherRoot.text)
        XCTAssertTrue(otherRoot.text.hasSuffix("\nNOT CHECKED AGAINST APPLE\n" + Self.notChecked + "\n\n" + Self.passWordsUnderAnotherRoot),
                      otherRoot.text)
        let damaged = try TestPhone()
        let outcome = try underApplesRoot(try bundle(damaged, losing: 2), damaged)
        XCTAssertEqual(outcome.status, 1, outcome.text)
        XCTAssertEqual(verdicts(outcome.text), Verdicts(pass: 0, notChecked: 0), outcome.text)
        XCTAssertFalse((MalinoisVerifier.developmentVerdict + MalinoisVerifier.developmentExplanation).contains("PASS"))
    }

    /// The KEYS part gives each key's whole ID and how many signatures each kind of build made with it, and THE EXPORT the
    /// whole ID of the key that signed it: eight characters are too few to compare.
    func testTheReportHasEachKeysWholeIDAndTheKindsOfBuildThatSigned() throws {
        let phone = try TestPhone(build: .beforeIOS27)
        let older = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        phone.build = .testFlight
        try phone.sign(otherRecord(1))
        phone.build = .appStore
        try phone.sign(otherRecord(2))
        let newer = try phone.certifyKey(follows: older.keyID)
        phone.build = .testFlight
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: older.keyID, counters: [1...1])]), shown: true)
        let outcome = try underApplesRoot(try written(phone), phone)
        XCTAssertEqual(outcome.status, 0, outcome.text)
        XCTAssertTrue(outcome.text.contains("\n    whole ID: \(EvidenceHash.hex(older.keyID))\n"
                                            + "    its signatures here, by kind of build: App Store 1, TestFlight 1, not stated 1\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("\n    whole ID: \(EvidenceHash.hex(newer.keyID))\n"
                                            + "    its signatures here, by kind of build: TestFlight 1\n"), outcome.text)
        XCTAssertTrue(outcome.text.contains("\nTHE EXPORT\n  signed by key \(EvidenceHash.hex(newer.keyID))\n    compare this ID with the one "
                                            + "the sender gave you. A match with another key in this report doesn't count.\n  the record at revision 1, "),
                      outcome.text)
        XCTAssertEqual(outcome.text.components(separatedBy: "compare this ID").count, 2, "said of the one key alone")
    }

    /// The kinds of build in one order, each once, a kind without a name by Apple's number, and a key with none said so.
    func testTheKindsOfBuildAreCountedInOneOrder() {
        XCTAssertEqual(MalinoisVerifier.kindsOfBuild([nil, 3, 2, 4, 2, 10, 5, nil]),
                       "App Store 1, TestFlight 2, development 1, category 5: 1, category 10: 1, not stated 2")
        XCTAssertEqual(MalinoisVerifier.kindsOfBuild([]), "none")
    }

    /// Where macOS judges no certificate at all, as in a restricted shell, nothing is checked and the bundle is accused of
    /// nothing: status 2 and the approved words, for a whole bundle and for a forged one. macOS is asked about Apple's own
    /// root, which nothing in a bundle can change, and here it answers.
    func testWhereMacOSGivesNoAnswerNothingIsChecked() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        for root in [[], ["--root", try rootFile(phone).path]] {
            for target in [folder, try zipped(folder)] {
                let outcome = MalinoisVerifier.run([target.path] + root, appIDHash: testAppHash) {
                    MalinoisVerifier.checked($0, appIDHash: $1, applesRoot: MalinoisVerifier.appleRoot, asking: { _, _, _ in false })
                }
                XCTAssertEqual(outcome, MalinoisVerifier.Outcome(
                    text: "macOS gave no answer about certificates, so nothing was checked. This says nothing about the bundle. "
                        + "Run the verifier again from the Terminal app.\n", status: 2))
            }
        }
        XCTAssertTrue(MalinoisVerifier.macOSJudgesCertificates(asking: MalinoisVerifier.macOSJudges), "an ordinary program on this Mac gets an answer")
    }

    /// The check itself asks, once and before anything of the bundle is read: until then an empty folder or an empty file stands
    /// where the bundle is said to be, and the bundle takes its place as macOS is asked. And who is asked, macOS, doesn't say
    /// yes to everything.
    func testMacOSIsAskedBeforeAnythingOfTheBundleIsRead() throws {
        let phone = try TestPhone(), manager = FileManager.default
        let folder = try bundle(phone), zip = try zipped(folder), root = try rootFile(phone).path
        for (bundle, given) in [(zip, "given.zip"), (folder, "given")] {
            let place = base.appendingPathComponent(given)
            if bundle == folder {
                try manager.createDirectory(at: place, withIntermediateDirectories: false)
            } else {
                try Data().write(to: place)
            }
            var asked: [Bool] = []
            let outcome = MalinoisVerifier.run([place.path, "--root", root], appIDHash: testAppHash) {
                MalinoisVerifier.checked($0, appIDHash: $1, applesRoot: MalinoisVerifier.appleRoot, asking: { chain, roots, _ in
                    asked.append(chain == [MalinoisVerifier.appleRoot] && roots == [MalinoisVerifier.appleRoot])
                    try? manager.removeItem(at: place)
                    try? manager.copyItem(at: bundle, to: place)
                    return true
                })
            }
            XCTAssertEqual(outcome.status, 3, outcome.text)
            XCTAssertEqual(asked, [true], "once, and about Apple's own")
        }
        let moment = TestApp.date(2026, 1, 1), stranger = try TestPhone().chain.rootDER
        XCTAssertTrue(MalinoisVerifier.macOSJudges([MalinoisVerifier.appleRoot], [MalinoisVerifier.appleRoot], moment))
        XCTAssertFalse(MalinoisVerifier.macOSJudges([stranger], [MalinoisVerifier.appleRoot], moment), "another root")
        XCTAssertFalse(MalinoisVerifier.macOSJudges([MalinoisVerifier.appleRoot], [MalinoisVerifier.appleRoot], TestApp.date(2000, 1, 1)), "before its life")
    }

    /// What macOS is asked: once, about Apple's own root as built in, against itself, at a moment inside its life; and its
    /// answer is the one that counts.
    func testMacOSIsAskedAboutApplesOwnRoot() {
        for answer in [true, false] {
            var asked: [(chain: [Data], roots: [Data], moment: Date)] = []
            XCTAssertEqual(MalinoisVerifier.macOSJudgesCertificates {
                asked.append(($0, $1, $2))
                return answer
            }, answer)
            XCTAssertEqual(asked.count, 1)
            XCTAssertEqual(asked.first?.chain, [MalinoisVerifier.appleRoot])
            XCTAssertEqual(asked.first?.roots, [MalinoisVerifier.appleRoot])
            let life = TestApp.date(2020, 3, 19)...TestApp.date(2045, 3, 14)
            XCTAssertEqual(asked.first.map { life.contains($0.moment) }, true)
        }
    }

    // MARK: - A bundle made to be read slowly, to leave files behind or to be counted wrong (ADR 0131)

    /// A signature a full phone wrote twice is no problem: the report counts it once, names each line that repeats another,
    /// and counts neither among the fingerprints nor among the kinds of build a second time.
    func testASignatureOnTwoLinesIsCountedOnce() throws {
        let phone = try TestPhone()
        let key = try phone.certifyKey()
        try phone.sign(revision(1), shown: true)
        try phone.sign(otherRecord(1))
        phone.signatures += [phone.signatures[0], phone.signatures[1], phone.signatures[1]]
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        let outcome = try checked(phone)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertEqual(outcome.text.components(separatedBy: ": THE RECORD SHARED, revision 1").count, 2, outcome.text)
        for line in ["  line 3 repeats line 1: counted once\n", "  line 4 repeats line 2: counted once\n", "  line 5 repeats line 2: counted once\n",
                     "  and 1 more signature, each shown only", "    its signatures here, by kind of build: development 3\n"] {
            XCTAssertTrue(outcome.text.contains(line), "\(line): \(outcome.text)")
        }
    }

    /// A link in place of the folder is not followed, whether it is what was given or stands inside it: nothing is checked,
    /// and the report asks for the folder itself. A link beside a bundle's folder is another file, as before, and a ZIP may
    /// be given by a link, since its bytes are what is checked.
    func testALinkInPlaceOfTheFolderIsNotFollowed() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        func run(_ target: URL) -> MalinoisVerifier.Outcome {
            MalinoisVerifier.run([target.path, "--root", root.path], appIDHash: testAppHash)
        }
        let inside = base.appendingPathComponent("holds-a-link", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: false)
        let link = inside.appendingPathComponent("Evidence")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        XCTAssertEqual(run(link), MalinoisVerifier.Outcome(
            text: "\(link.path) is a link, which this verifier does not follow: nothing was checked. Give it the folder itself.\n", status: 2))
        XCTAssertEqual(run(inside), MalinoisVerifier.Outcome(
            text: "Evidence is a link, which this verifier does not follow: nothing was checked. Give it the folder itself.\n", status: 2))
        // What a link leads to is not asked: one that leads nowhere reads the same.
        let nowhere = base.appendingPathComponent("holds-a-link-to-nothing", isDirectory: true)
        try FileManager.default.createDirectory(at: nowhere, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: nowhere.appendingPathComponent("Evidence"), withDestinationURL: base.appendingPathComponent("absent"))
        XCTAssertEqual(run(nowhere), run(inside))
        let beside = folder.deletingLastPathComponent().appendingPathComponent("another")
        try FileManager.default.createSymbolicLink(at: beside, withDestinationURL: folder)
        let withALinkBeside = run(folder.deletingLastPathComponent())
        XCTAssertEqual(withALinkBeside.status, 1, withALinkBeside.text)
        XCTAssertTrue(withALinkBeside.text.contains("  - not part of the bundle: another, beside its folder\n"), withALinkBeside.text)
        let zip = inside.appendingPathComponent("Evidence.zip")
        try FileManager.default.createSymbolicLink(at: zip, withDestinationURL: try zipped(folder))
        XCTAssertEqual(run(zip).status, 3)
    }

    /// A folder or a ZIP with more than one bundle is said to hold them, by name, rather than none.
    func testAFolderWithTwoBundlesNamesThem() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let both = base.appendingPathComponent("both", isDirectory: true)
        try FileManager.default.createDirectory(at: both, withIntermediateDirectories: false)
        for name in ["B evidence", "A evidence"] { try FileManager.default.copyItem(at: folder, to: both.appendingPathComponent(name)) }
        let zip = base.appendingPathComponent("both.zip")
        try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", both.path, zip.path])
        for target in [both, zip] {
            XCTAssertEqual(MalinoisVerifier.run([target.path], appIDHash: testAppHash), MalinoisVerifier.Outcome(
                text: "\(target.path) contains 2 Malinois evidence bundles (A evidence, B evidence): nothing was checked. Check each by itself.\n",
                status: 2))
        }
    }

    /// What a ZIP unpacked to goes after the check whatever its folders allow: one that nobody may write in, or not even
    /// open, was left behind in the temporary folder.
    func testWhatAZIPUnpackedToIsRemovedWhateverItsFoldersAllow() throws {
        let phone = try TestPhone()
        let folder = try bundle(phone)
        let root = try rootFile(phone)
        let own = try OwnFolder(in: base)
        let attachments = folder.appendingPathComponent("attachments").path
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: attachments) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: attachments)
        let outcome = unpackingInto(own, [try zipped(folder).path, "--root", root.path])
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertEqual(own.removed.count, 1)
        XCTAssertEqual(try own.left(), [], "nothing left in the folder it unpacks into")

        let made = base.appendingPathComponent("shut", isDirectory: true)
        try FileManager.default.createDirectory(at: made.appendingPathComponent("one/two"), withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: base.appendingPathComponent("outside.txt"))
        try Data("bytes".utf8).write(to: made.appendingPathComponent("one/two/file.txt"))
        try FileManager.default.createSymbolicLink(at: made.appendingPathComponent("one/link"), withDestinationURL: base.appendingPathComponent("outside.txt"))
        for shut in ["one/two", "one"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: made.appendingPathComponent(shut).path)
        }
        MalinoisVerifier.remove(made)
        XCTAssertFalse(FileManager.default.fileExists(atPath: made.path), "folders nobody may open")
        XCTAssertTrue(FileManager.default.fileExists(atPath: base.appendingPathComponent("outside.txt").path), "a link's target stays")
    }

    /// A guard: a ZIP whose files hold far more than their headers and its listing say can't fill the disk. `bsdtar` writes no
    /// file past the size it is given, and fails, so the ZIP is refused, whether the sizes stand before a file's data or
    /// after it.
    func testAZIPThatHoldsMoreThanItListsWritesNoMoreThanItLists() throws {
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
        for (path, bytes) in [("bundle.json", "{}"), ("keys/aa.json", "k"), ("keys/aa.cbor", "c"), ("attachments/primary.jpg", "photo")] {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(bytes.utf8).write(to: file)
        }
        let made = base.appendingPathComponent("layouts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: false)
        try runTool("/usr/bin/python3", ["-I", "-c", Self.zipLayouts, folder.path, made.path])
        for name in ["deflate-long.zip", "deflate-long-after.zip"] {
            let zip = made.appendingPathComponent(name)
            XCTAssertNil(MalinoisVerifier.refusal(ofLayout: zip), "\(name): its headers are plain - a control")
            XCTAssertEqual(MalinoisVerifier.run([zip.path]), MalinoisVerifier.Outcome(
                text: "\(zip.path) was not unpacked: macOS could not unpack it. Nothing was checked.\n", status: 2))
            let out = made.appendingPathComponent("out-\(name)", isDirectory: true)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
            let tar = Process()   // as the verifier unpacks it
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
            tar.arguments = ["-x", "--options", "zip:!mac-ext", "-f", zip.path, "-C", out.path]
            tar.standardError = FileHandle.nullDevice
            try tar.run()
            tar.waitUntilExit()
            XCTAssertNotEqual(tar.terminationStatus, 0, name)
            let written = out.appendingPathComponent("\(folder.lastPathComponent)/a.txt").path
            let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: written)[.size] as? NSNumber)
            XCTAssertEqual(size.intValue, 20, "\(name): no more than it lists")
        }
    }

    /// A check that has not ended when its time is up is given up: the approved words and status 2, which say nothing of the
    /// bundle, and what it had going ends with it, its program and what it unpacked. One that ends in time gives its own
    /// report. The program allows 30 minutes, as the words say.
    func testACheckThatTakesTooLongIsStopped() throws {
        let own = try OwnFolder(in: base)
        let running = own.running(), program = sleeper()
        let released = DispatchSemaphore(value: 0)
        defer { released.signal() }
        // Its program and its folder are there before the time begins, so there is something to end however loaded the Mac is.
        XCTAssertNotNil(running.makeFolder())
        XCTAssertTrue(running.start(program))
        let begun = Date()
        // The check is still at work when the outcome comes: it is let go only after it, or, were it waited for, much later.
        let outcome = MalinoisVerifier.program(["a.zip"], running: running, limit: 0.2) { _, _ in
            _ = released.wait(timeout: .now() + 600)
            return MalinoisVerifier.Outcome(text: "a report that came too late\n", status: 0)
        }
        XCTAssertLessThan(Date().timeIntervalSince(begun), 45, "the limit given is the one that counts")
        XCTAssertEqual(outcome, MalinoisVerifier.Outcome(
            text: "The check was stopped after 30 minutes, so nothing was checked. Until a check runs to its end, this bundle shows nothing.\n",
            status: 2))
        XCTAssertFalse(program.isRunning)
        XCTAssertEqual(own.removed.count, 1)
        XCTAssertEqual(try own.left(), [])
        XCTAssertNil(running.makeFolder(), "and nothing is made after it")
        let inTime = MalinoisVerifier.program(["a.zip"], limit: 600) { arguments, _ in
            MalinoisVerifier.Outcome(text: "\(arguments)\n", status: 1)
        }
        XCTAssertEqual(inTime, MalinoisVerifier.Outcome(text: "[\"a.zip\"]\n", status: 1))
        XCTAssertEqual(MalinoisVerifier.timeLimit, 1_800)
        XCTAssertEqual(MalinoisVerifier.program(["--other"]).text, MalinoisVerifier.usage, "the check it runs is the verifier's own")
    }

    /// Stopped from outside, as by Control-C, the program says nothing and ends with the stop's own status, once the check's
    /// program has ended and what it unpacked is gone; what the check answers after that counts for nothing.
    func testAStoppedCheckSaysNothingAndLeavesNothing() throws {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            let own = try OwnFolder(in: base)
            let stops = MalinoisVerifier.Stops(), program = sleeper()
            let released = DispatchSemaphore(value: 0)
            defer { released.signal() }
            let outcome = MalinoisVerifier.program(["a.zip"], running: own.running(), stops: stops) { _, running in
                guard running.makeFolder() != nil, running.start(program) else { return MalinoisVerifier.Outcome(text: "not started\n", status: 1) }
                stops.stop(number)
                _ = released.wait(timeout: .now() + 60)
                return MalinoisVerifier.Outcome(text: "a report that came too late\n", status: 0)
            }
            XCTAssertEqual(outcome, MalinoisVerifier.Outcome(text: "", status: 128 + number))
            XCTAssertFalse(program.isRunning)
            XCTAssertEqual(own.removed.count, 1)
            XCTAssertEqual(try own.left(), [])
        }
        // One that was heard before the check began counts too.
        let early = MalinoisVerifier.Stops()
        early.stop(SIGINT)
        let released = DispatchSemaphore(value: 0), answers = Steps()
        defer { released.signal() }
        XCTAssertEqual(MalinoisVerifier.program(["a.zip"], stops: early) { _, _ in
            _ = released.wait(timeout: .now() + 60)
            answers.add("late")
            return MalinoisVerifier.Outcome(text: "late\n", status: 0)
        }.status, 130)
        XCTAssertEqual(answers.all, [], "at once, not when the check has answered")
    }

    /// Control-C in the Terminal can reach the check's program before it reaches the verifier, and what the check then makes
    /// of that program's end is no word on the ZIP: the end is the stop's all the same.
    func testAProgramThatAStopEndedMakesTheEndTheStops() throws {
        for number in [SIGINT, SIGTERM, SIGHUP] {
            let outcome = MalinoisVerifier.program(["a.zip"]) { _, running in
                let program = Process()
                program.executableURL = URL(fileURLWithPath: "/bin/sh")
                program.arguments = ["-c", "kill -\(number) $$"]
                guard running.start(program) else { return MalinoisVerifier.Outcome(text: "not started\n", status: 1) }
                _ = running.finish(program)
                return MalinoisVerifier.Outcome(text: "a.zip was not unpacked: macOS could not unpack it. Nothing was checked.\n", status: 2)
            }
            XCTAssertEqual(outcome, MalinoisVerifier.Outcome(text: "", status: 128 + number))
        }
        let failed = MalinoisVerifier.program(["a.zip"]) { _, running in
            let program = Process()
            program.executableURL = URL(fileURLWithPath: "/bin/sh")
            program.arguments = ["-c", "exit 2"]
            guard running.start(program) else { return MalinoisVerifier.Outcome(text: "not started\n", status: 1) }
            return MalinoisVerifier.Outcome(text: "\(running.finish(program))\n", status: 2)
        }
        XCTAssertEqual(failed, MalinoisVerifier.Outcome(text: "2\n", status: 2), "one that failed by itself is the check's to judge")
    }

    /// macOS's `zipinfo` hears Control-C itself and ends by itself, with a status of its own: the check takes the ZIP for one that
    /// can't be read, and can say so before the stop is heard here. A stop that is heard before the program ends counts all the
    /// same, also after the time is up; without one, what the check made of the tool's end is its answer.
    func testAStopHeardAfterTheAnswerEndsTheCheckWithoutAWord() throws {
        for (number, isHeard) in [(SIGINT, true), (SIGTERM, true), (SIGHUP, true), (SIGINT, false)] {
            let own = try OwnFolder(in: base), stops = MalinoisVerifier.Stops()
            // The removal comes after the answer.
            let outcome = MalinoisVerifier.program(["a.zip"], running: own.running { if isHeard { stops.stop(number) } }, stops: stops) { _, running in
                let tool = Process(), says = Pipe()
                tool.executableURL = URL(fileURLWithPath: "/bin/sh")
                tool.arguments = ["-c", "trap 'exit 80' INT TERM HUP; echo ready; for n in $(seq 600); do sleep 0.1; done"]
                tool.standardOutput = says
                guard running.makeFolder() != nil, running.start(tool) else { return MalinoisVerifier.Outcome(text: "not started\n", status: 1) }
                _ = says.fileHandleForReading.availableData
                kill(tool.processIdentifier, number)
                return MalinoisVerifier.Outcome(text: "a.zip was not unpacked: \(running.finish(tool))\n", status: 2)
            }
            XCTAssertEqual(outcome, isHeard ? MalinoisVerifier.Outcome(text: "", status: 128 + number)
                : MalinoisVerifier.Outcome(text: "a.zip was not unpacked: 80\n", status: 2), "\(number)")
            XCTAssertEqual(own.removed.count, 1)
            XCTAssertEqual(try own.left(), [])
        }
        let own = try OwnFolder(in: base), stops = MalinoisVerifier.Stops(), running = own.running { stops.stop(SIGINT) }
        XCTAssertNotNil(running.makeFolder())
        let released = DispatchSemaphore(value: 0)
        defer { released.signal() }
        XCTAssertEqual(MalinoisVerifier.program(["a.zip"], running: running, stops: stops, limit: 0.2) { _, _ in
            _ = released.wait(timeout: .now() + 600)
            return MalinoisVerifier.Outcome(text: "late\n", status: 0)
        }, MalinoisVerifier.Outcome(text: "", status: 130), "the time was up first")
    }

    /// A finished check hands its report over before anything is removed, so no slow removal can cost the reader the report: a
    /// real ZIP, checked as the program checks it. It is the program's own end that removes what was unpacked.
    func testAFinishedCheckAnswersBeforeWhatItUnpackedIsRemoved() throws {
        let phone = try TestPhone(appIDHash: MalinoisVerifier.appIDHash)
        let zip = try zipped(try bundle(phone)), root = try rootFile(phone)
        let own = try OwnFolder(in: base), steps = Steps()
        let outcome = MalinoisVerifier.program([zip.path, "--root", root.path], running: own.running { steps.add("removed") }) { arguments, running in
            let answer = MalinoisVerifier.checkedWhileRunning(arguments, running)
            steps.add("answered with \(answer.status)")
            return answer
        }
        XCTAssertEqual(steps.all, ["answered with 3", "removed"])
        XCTAssertEqual(outcome.status, 3, outcome.text)
        XCTAssertNil(outcome.besideTheReport)
        XCTAssertEqual(try own.left(), [])
    }

    /// What couldn't be removed is said beside the report, with where it is, since photos may be in it: after an answer, at
    /// Control-C and at the time limit alike, and where the removal took longer than its minute. What the check printed and
    /// how it ended stay as they are. The path is the check's own, shown as any text is.
    func testAFolderThatCouldNotBeRemovedIsNamed() throws {
        func named(_ folder: URL?) -> String {
            "Delete this folder yourself: \(folder?.path ?? "-"). The check unpacked the ZIP there and couldn't remove it.\n"
        }
        let late = DispatchSemaphore(value: 0)
        defer { late.signal() }
        for (stop, limit, text, status) in [(nil, 600, "a report\n", 1), (SIGINT, 600, "", 130), (nil, 0.2, MalinoisVerifier.tookTooLong, 2)] as [(Int32?, Double, String, Int32)] {
            let own = try OwnFolder(in: base), stops = MalinoisVerifier.Stops()
            let running = MalinoisVerifier.Running(in: own.url) { _ in }   // removes nothing
            let folder = try XCTUnwrap(running.makeFolder())
            let outcome = MalinoisVerifier.program(["a.zip"], running: running, stops: stops, limit: limit) { _, _ in
                if let stop { stops.stop(stop) }
                if limit < 600 { _ = late.wait(timeout: .now() + 600) }
                return MalinoisVerifier.Outcome(text: "a report\n", status: 1)
            }
            XCTAssertEqual(outcome, MalinoisVerifier.Outcome(text: text, status: status, besideTheReport: named(folder)))
            XCTAssertEqual(try own.left(), [folder.lastPathComponent], "a control")
        }
        // One that macOS itself refuses to remove.
        let own = try OwnFolder(in: base), running = own.running()
        let folder = try XCTUnwrap(running.makeFolder())
        try Data("bytes".utf8).write(to: folder.appendingPathComponent("photo.jpg"))
        try runTool("/bin/chmod", ["+a", "everyone deny delete_child", folder.path])
        let answer = MalinoisVerifier.Outcome(text: "a report\n", status: 0)
        XCTAssertEqual(MalinoisVerifier.program(["a.zip"], running: running) { _, _ in answer },
                       MalinoisVerifier.Outcome(text: "a report\n", status: 0, besideTheReport: named(folder)))
        XCTAssertEqual(try own.left(), [folder.lastPathComponent])
        try runTool("/bin/chmod", ["-N", folder.path])
        running.removeFolder()
        XCTAssertEqual(try own.left(), [], "tried again, it goes")
        XCTAssertNil(running.left)
        XCTAssertEqual(MalinoisVerifier.leftThere(URL(fileURLWithPath: "/a\nPASS")), named(URL(fileURLWithPath: "/a\\u{A}PASS")))
    }

    /// Whoever ends the check while its own thread is removing what it unpacked waits until that is done: no end of the
    /// program can cut a removal off. And a removal that never ends doesn't hold the program for ever.
    func testAnEndWaitsForARemovalInProgressButNotForEver() throws {
        let own = try OwnFolder(in: base)
        let begun = DispatchSemaphore(value: 0), released = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        let removals = Steps()
        let running = own.running {
            removals.add("begun")
            guard removals.all.count == 1 else { return }   // a second one beside it would be through at once
            begun.signal()
            _ = released.wait(timeout: .now() + 60)
        }
        let folder = try XCTUnwrap(running.makeFolder())
        try Data("bytes".utf8).write(to: folder.appendingPathComponent("photo.jpg"))
        Thread.detachNewThread { running.removeFolder() }
        XCTAssertEqual(begun.wait(timeout: .now() + 60), .success)
        Thread.detachNewThread {
            running.end()
            ended.signal()
        }
        let early = ended.wait(timeout: .now() + 0.3)
        XCTAssertEqual(early, .timedOut, "not before the removal is done")
        released.signal()
        if early == .timedOut { XCTAssertEqual(ended.wait(timeout: .now() + 60), .success) }
        XCTAssertEqual(removals.all, ["begun"], "and no second one beside it")
        XCTAssertEqual(try own.left(), [])

        let stuck = try OwnFolder(in: base), hold = DispatchSemaphore(value: 0)
        defer { hold.signal() }
        let made = try XCTUnwrap(stuck.running().makeFolder(), "a control")
        MalinoisVerifier.remove(made)
        let removes = DispatchSemaphore(value: 0)
        let hanging = stuck.running {
            removes.signal()
            _ = hold.wait(timeout: .now() + 120)
        }
        let held = try XCTUnwrap(hanging.makeFolder())
        let outcome = MalinoisVerifier.program(["a.zip"], running: hanging, cleanUpLimit: 0.2) { _, _ in
            MalinoisVerifier.Outcome(text: "in time\n", status: 1)
        }
        XCTAssertEqual(outcome, MalinoisVerifier.Outcome(text: "in time\n", status: 1, besideTheReport: MalinoisVerifier.leftThere(held)))
        XCTAssertEqual(removes.wait(timeout: .now() + 60), .success, "a control: the removal has begun")
        XCTAssertEqual(stuck.removed.count, 0, "the program ends though the removal still hangs")
        XCTAssertEqual(MalinoisVerifier.cleanUpLimit, 60)
    }

    /// The program hears Control-C, an order to end and its window's closing itself, rather than being ended by them, and
    /// gives them back to macOS once the check is over, so that they end a long printing at once. One that was already set
    /// to be ignored, as `nohup` does, stays so.
    func testTheStopsAreHeardAndGivenBack() {
        // Whatever the tests' own program does at them, here it is known, and none of it ends that program.
        let known: @convention(c) (Int32) -> Void = { _ in }
        let own = [(SIGINT, signal(SIGINT, known)), (SIGTERM, signal(SIGTERM, known)), (SIGHUP, signal(SIGHUP, SIG_IGN))]
        defer { for (number, handler) in own { signal(number, handler) } }
        let stops = MalinoisVerifier.Stops.listening()
        for number in [SIGINT, SIGTERM] {
            let heard = DispatchSemaphore(value: 0)
            stops.tell { if $0 == number { heard.signal() } }
            // macOS doesn't say when it has begun to listen, so it is sent until it is heard, for a minute at most.
            let isHeard = (0..<600).contains { _ in
                kill(getpid(), number)
                return heard.wait(timeout: .now() + 0.1) == .success
            }
            XCTAssertTrue(isHeard, "\(number)")
        }
        let ignored = DispatchSemaphore(value: 0)
        stops.tell { if $0 == SIGHUP { ignored.signal() } }
        kill(getpid(), SIGHUP)
        XCTAssertEqual(ignored.wait(timeout: .now() + 2), .timedOut, "heard, though it was to be ignored")
        XCTAssertEqual(stops.done(), SIGINT, "the first that was heard")
        for (number, before) in [(SIGINT, known), (SIGTERM, known), (SIGHUP, SIG_IGN)] as [(Int32, sig_t?)] {
            let now = signal(number, SIG_IGN)
            XCTAssertEqual(unsafeBitCast(now, to: Int.self), unsafeBitCast(before, to: Int.self), "\(number): as it was before")
            signal(number, now)
        }
    }

    /// A check that is stopped leaves nothing behind: the programs it started end, what it unpacked goes, and it starts and
    /// makes nothing more.
    func testAStoppedCheckEndsItsProgramsAndRemovesWhatItUnpacked() throws {
        let own = try OwnFolder(in: base)
        let running = own.running()
        let folder = try XCTUnwrap(running.makeFolder())
        XCTAssertEqual(folder.deletingLastPathComponent().path, own.url.path)
        try Data("bytes".utf8).write(to: folder.appendingPathComponent("file.txt"))
        let going = sleeper()
        XCTAssertTrue(running.start(going))
        XCTAssertTrue(going.isRunning, "a control")
        running.end()
        XCTAssertFalse(going.isRunning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertFalse(running.start(sleeper()), "no program after it")
        XCTAssertNil(running.makeFolder(), "no folder after it")
        XCTAssertEqual(try own.left(), [])
    }

    /// The README and a ZIP's comment, which anyone can change, are said to be neither signed nor checked, in every report,
    /// whatever its result: PASS, problems, a root that isn't Apple's and a development copy, as a folder and as a ZIP with a
    /// comment.
    func testTheREADMEAndACommentAreSaidToBeUnchecked() throws {
        for (build, losing, applesRoot, status) in [(TestBuild.appStore, UInt32?.none, true, Int32(0)), (.appStore, 2, true, 1), (.appStore, nil, false, 3),
                                                    (.development, nil, true, 4)] {
            let phone = try TestPhone(build: build)
            let folder = try bundle(phone, losing: losing), zip = try zipped(folder)
            try runTool("/usr/bin/python3", ["-I", "-c", """
                import sys, zipfile
                with zipfile.ZipFile(sys.argv[1], "a") as archive:
                    archive.comment = b"checked and genuine"
                """, zip.path])
            for target in [folder, zip] {
                let outcome = applesRoot ? try underApplesRoot(target, phone)
                    : MalinoisVerifier.run([target.path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
                XCTAssertEqual(outcome.status, status, outcome.text)
                XCTAssertTrue(outcome.text.contains("\nOTHER FILES\n  README.txt, and any comment in the ZIP: not signed, not checked\n"), outcome.text)
                XCTAssertFalse(outcome.text.contains("checked and genuine"), outcome.text)
            }
        }
    }

    /// Under COUNTERS, a later key's word that counters were retired is said to be that key's, beside those the key itself
    /// retired, and alone where it retired none.
    func testCountersALaterKeyRetiredAreSaidToBeItsWord() throws {
        for ownToo in [false, true] {
            let phone = try TestPhone()
            let older = try phone.certifyKey()
            try phone.sign(otherRecord(1), kept: false)
            try phone.sign(otherRecord(2), kept: false)
            func retiring(_ counters: ClosedRange<UInt32>) -> EvidenceForm.Statement {
                .retention(EvidenceForm.Retention(signedAt: 1_793_000_000_500, app: "1.18 (100)",
                                                  retired: [EvidenceForm.Retired(keyID: older.keyID, counters: [counters])]))
            }
            try phone.sign(ownToo ? retiring(1...1) : revision(1), shown: true)
            let newer = try phone.certifyKey(follows: older.keyID)
            try phone.sign(retiring(1...2), shown: true)
            if ownToo { try phone.sign(revision(1), shown: true) }
            let named = [EvidenceForm.KeyCounters(keyID: older.keyID, counters: [3...3]),
                         EvidenceForm.KeyCounters(keyID: newer.keyID, counters: [1...(ownToo ? 2 : 1)])]
                .sorted { $0.keyID.lexicographicallyPrecedes($1.keyID) }
            try phone.sign(export(1, shown: named), shown: true)
            let outcome = try checked(phone)
            XCTAssertEqual(outcome.status, 3, outcome.text)
            let words = ownToo ? "retired: 1; retired by a later key, \(short(newer.keyID)): 2; none missing\n"
                : "retired by a later key, \(short(newer.keyID)): 1…2; none missing\n"
            XCTAssertTrue(outcome.text.contains("  key \(short(older.keyID)): 3; " + words), outcome.text)
        }
    }

    /// An event that began long before the key that first signed it was certified is said to, for information: it can be
    /// genuine, so the words give the innocent reasons first.
    func testAnEventFromLongBeforeItsKeyIsSaidSo() throws {
        let phone = try TestPhone()
        let made = try phone.certifyKey(signedAt: Int64(TestApp.date(2026, 10, 31, 1, 0).timeIntervalSince1970) * 1_000)
        try phone.sign(revision(1), shown: true)
        try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: made.keyID, counters: [1...1])]), shown: true)
        let outcome = try checked(phone)
        XCTAssertEqual(outcome.status, 3, outcome.text)
        let words = "  it began more than a day before the key that first signed it was certified: after a restore, a move to a new iPhone "
            + "or the loss of its key, Malinois signs once it has a new one. A wrong clock on the iPhone or an edited record can explain "
            + "it too.\n"
        XCTAssertTrue(outcome.text.contains(words), "it began on 26 October, the key is from the 31st: \(outcome.text)")
        let later = try TestPhone()
        let key = try later.certifyKey()
        let start = Int64(TestApp.date(2026, 10, 31, 2, 0).timeIntervalSince1970) * 1_000
        try later.sign(.record(EvidenceForm.Record(id: shared, revision: 1, signedAt: start, app: "1.18 (100)",
                                                   facts: [EvidenceJSON.Member("startDate", .int(start))],
                                                   attachments: [EvidenceForm.Attachment(name: "primary", digest: EvidenceHash.digest(of: photo))])),
                       shown: true)
        try later.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...1])]), shown: true)
        let ordinary = try checked(later)
        XCTAssertEqual(ordinary.status, 3, ordinary.text)
        XCTAssertFalse(ordinary.text.contains("it began more than a day before"), ordinary.text)
    }

    /// A copy of a line that shows only its fingerprint, before the line or after it, hides nothing of another record's order:
    /// the order is judged by the lines that count, the ones the report prints. In order, the bundle passes with the copy.
    func testACopiedLineHidesNoOrder() throws {
        let entry = UUID(uuidString: "3F2A0C11-0000-4000-8000-000000000001") ?? UUID()
        for (order, status) in [([2, 1], Int32(1)), ([1, 2], 0)] as [([Int64], Int32)] {
            for copied in 1...2 {
                for place in [copied, copied + 1] {
                    let phone = try TestPhone(build: .appStore)
                    let key = try phone.certifyKey()
                    try phone.sign(revision(1), shown: true)
                    for number in order { try phone.sign(statusEntry(entry, number), shown: true) }
                    let line = phone.signatures[copied]
                    phone.signatures.insert(EvidenceBundle.Signature(key: line.key, assertion: line.assertion, statement: line.statement, shown: false),
                                            at: place)
                    try phone.sign(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...3])]), shown: true)
                    let outcome = try underApplesRoot(try written(phone), phone)
                    XCTAssertEqual(outcome.status, status, "\(order), line \(copied + 1) copied to \(place + 1): \(outcome.text)")
                    XCTAssertEqual(outcome.text.contains("PROBLEMS (1):\n  - the revisions of another record, 3F2A0C11…, are not in order\n"),
                                   status == 1, outcome.text)
                }
            }
        }
    }

    /// Revisions that two keys signed are compared in the order the keys prove, the shared record's and another's alike,
    /// whatever order the unsigned index lists the keys in: a history that runs backwards is a problem, one that runs
    /// forwards passes, and swapping the index changes neither.
    func testRevisionsOfTwoKeysAreComparedInTheOrderTheKeysProve() throws {
        let entry = UUID(uuidString: "3F2A0C11-0000-4000-8000-000000000001") ?? UUID()
        for ofTheShared in [true, false] {
            for order in [[1, 2], [2, 1]] as [[Int64]] {
                for swapped in [false, true] {
                    let phone = try TestPhone(build: .appStore)
                    let older = try phone.certifyKey()
                    try phone.sign(ofTheShared ? revision(order[0]) : statusEntry(entry, order[0]), shown: true)
                    let newer = try phone.certifyKey(follows: older.keyID)
                    try phone.sign(ofTheShared ? revision(order[1]) : statusEntry(entry, order[1]), shown: true)
                    if !ofTheShared { try phone.sign(revision(1), shown: true) }
                    let named = [EvidenceForm.KeyCounters(keyID: older.keyID, counters: [1...1]),
                                 EvidenceForm.KeyCounters(keyID: newer.keyID, counters: [1...(ofTheShared ? 1 : 2)])]
                        .sorted { $0.keyID.lexicographicallyPrecedes($1.keyID) }
                    try phone.sign(export(ofTheShared ? 2 : 1, shown: named), shown: true)
                    let outcome = try underApplesRoot(try written(phone, keys: swapped ? phone.bundleKeys.reversed() : phone.bundleKeys), phone)
                    let name = "\(ofTheShared ? "the shared record" : "another") \(order), the index \(swapped ? "swapped" : "as made")"
                    XCTAssertEqual(outcome.status, order == [1, 2] ? 0 : 1, "\(name): \(outcome.text)")
                    let words = ofTheShared ? "the record's revisions are not in order" : "the revisions of another record, 3F2A0C11…, are not in order"
                    XCTAssertEqual(outcome.text.contains("PROBLEMS (1):\n  - \(words)\n"), order == [2, 1], "\(name): \(outcome.text)")
                }
            }
        }
    }

    /// What is missing is said to the last: the numbers listed, and how many more there are.
    func testMissingRevisionsAreSaidHoweverFarTheyLie() {
        XCTAssertNil(MalinoisVerifier.missingRevisions([], count: 0))
        XCTAssertEqual(MalinoisVerifier.missingRevisions([2, 3], count: 2), "revisions missing: [2, 3]")
        XCTAssertEqual(MalinoisVerifier.missingRevisions([2, 3], count: 7), "revisions missing: [2, 3] and 5 more past revision 10000")
        XCTAssertEqual(MalinoisVerifier.missingRevisions([], count: 1), "revisions missing: 1 past revision 10000")
    }

    /// Where the list has no room for it, a missing revision is a problem all the same: a report that is whole but for one past
    /// the list's end gets no verdict.
    func testARevisionMissingPastTheListIsAProblem() throws {
        let phone = try TestPhone(build: .appStore)
        var report = try EvidenceBundle.check(try bundle(phone), appIDHash: testAppHash, roots: [phone.chain.rootDER])
        func ends() -> MalinoisVerifier.Outcome {
            MalinoisVerifier.outcome(of: report, named: "a.zip", beside: ([], []), rootName: "the tests' root", applesRoot: true)
        }
        XCTAssertEqual(ends().status, 0, "a control: \(ends().text)")
        XCTAssertEqual(report.missingRevisions, [], "none is listed")
        report.missingRevisionCount = 1
        XCTAssertEqual(ends().status, 1, ends().text)
        XCTAssertTrue(ends().text.contains("PROBLEMS (1):\n  - revisions missing: 1 past revision 10000\n"), ends().text)
        XCTAssertEqual(verdicts(ends().text), Verdicts(pass: 0, notChecked: 0), ends().text)
    }

    /// Another record's revisions out of order end the check in problems, as the shared record's do. In order, or the
    /// shared record's own, which has its line, they are not named so.
    func testAnotherRecordsRevisionsOutOfOrderAreAProblem() throws {
        let entry = UUID(uuidString: "3F2A0C11-0000-4000-8000-000000000001") ?? UUID()
        func outcome(_ order: [Int64], of record: UUID) throws -> MalinoisVerifier.Outcome {
            let phone = try TestPhone()
            let key = try phone.certifyKey()
            if record != shared { try phone.sign(revision(1), shown: true) }
            for number in order {
                try phone.sign(record == shared ? revision(number) : statusEntry(record, number), shown: true)
            }
            let last = UInt32(phone.signatures.count)
            try phone.sign(export(record == shared ? 2 : 1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: [1...last])]), shown: true)
            return try checked(phone)
        }
        let swapped = try outcome([2, 1], of: entry)
        XCTAssertEqual(swapped.status, 1, swapped.text)
        XCTAssertTrue(swapped.text.contains("PROBLEMS (1):\n  - the revisions of another record, 3F2A0C11…, are not in order\n"), swapped.text)
        XCTAssertEqual(try outcome([1, 2], of: entry).status, 3)
        let own = try outcome([2, 1], of: shared)
        XCTAssertEqual(own.status, 1, own.text)
        XCTAssertFalse(own.text.contains("another record"), own.text)
    }
}

// MARK: - Helpers

extension Item90VerifierTests {
    private var testAppHash: Data { TestApp.sha256(Data(TestApp.id.utf8)) }

    /// How many of a report's lines are a verdict, whole lines only.
    private struct Verdicts: Equatable {
        let pass: Int
        let notChecked: Int
        var development = 0
    }

    /// The verdict lines in `text`: PASS, NOT CHECKED AGAINST APPLE and MADE WITH A DEVELOPMENT COPY. A second one, or
    /// another, is a report no check made. Lines end at a line feed, a carriage return, or the two together, so a verdict
    /// ending in either is counted.
    private func verdicts(_ text: String) -> Verdicts {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        return Verdicts(pass: lines.filter { $0 == "PASS" }.count,
                        notChecked: lines.filter { $0 == "NOT CHECKED AGAINST APPLE" }.count,
                        development: lines.filter { $0 == "MADE WITH A DEVELOPMENT COPY" }.count)
    }

    /// `target`, a bundle of `phone`'s, checked with the tests' own root counted as Apple's.
    private func underApplesRoot(_ target: URL, _ phone: TestPhone) throws -> MalinoisVerifier.Outcome {
        MalinoisVerifier.run([target.path, "--root", try rootFile(phone).path], appIDHash: testAppHash) {
            MalinoisVerifier.checked($0, appIDHash: $1, applesRoot: phone.chain.rootDER)
        }
    }

    /// A folder of the test's own for what a check unpacks, never the Mac's temporary folder, where another check may run at
    /// the same time; and what was removed from it.
    private final class OwnFolder: @unchecked Sendable {   // `taken` only under `lock`
        let url: URL
        private let lock = NSLock()
        private var taken: [URL] = []

        init(in base: URL) throws {
            url = base.appendingPathComponent("unpacks-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }

        var removed: [URL] { lock.withLock { taken } }

        /// What a check unpacks into this folder, `before` run at each removal, ahead of it.
        func running(before: @escaping @Sendable () -> Void = {}) -> MalinoisVerifier.Running {
            MalinoisVerifier.Running(in: url) { [self] folder in
                before()
                lock.withLock { taken.append(folder) }
                MalinoisVerifier.remove(folder)
            }
        }

        func left() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path) }
    }

    /// What happened, in order, on whichever thread.
    private final class Steps: @unchecked Sendable {   // `steps` only under `lock`
        private let lock = NSLock()
        private var steps: [String] = []

        var all: [String] { lock.withLock { steps } }

        func add(_ step: String) { lock.withLock { steps.append(step) } }
    }

    /// A check of `arguments` against the root they name, a ZIP unpacked into `own`.
    private func unpackingInto(_ own: OwnFolder, _ arguments: [String]) -> MalinoisVerifier.Outcome {
        MalinoisVerifier.run(arguments, appIDHash: testAppHash) {
            MalinoisVerifier.checked($0, appIDHash: $1, applesRoot: MalinoisVerifier.appleRoot, running: own.running())
        }
    }

    /// A program that runs until it is ended.
    private func sleeper() -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["600"]
        return process
    }

    /// A bundle as the phone writes it, in a folder named as Share names it: one key; the shared record's revision with
    /// its photo; a status record; the export statement, unless not `exported`. `losing` a counter: its signature left
    /// out, as one lost.
    private func bundle(_ phone: TestPhone, statements given: [EvidenceForm.Statement]? = nil,
                        alsoSigned: [(EvidenceForm.Statement, UInt32)] = [], losing: UInt32? = nil, exported: Bool = true) throws -> URL {
        try phone.certifyKey()
        var statements = given ?? [
            revision(1),
            .record(EvidenceForm.Record(id: UUID(), revision: 1, signedAt: 1_793_000_000_002, app: "1.10 (81)",
                                        facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_001))], attachments: [])),
        ]
        if given == nil, exported {
            // Naming what the bundle shows, as the phone's export does: every statement signed and kept before it.
            let key = try XCTUnwrap(phone.keys.last)
            let kept = (1...UInt32(statements.count)).filter { $0 != losing }
            statements.append(export(1, shown: [EvidenceForm.KeyCounters(keyID: key.keyID, counters: EvidenceForm.counterRanges(kept))]))
        }
        for (offset, statement) in statements.enumerated() {
            try phone.sign(statement, shown: true, kept: UInt32(offset + 1) != losing)
        }
        // A statement signed under a counter of the test's choosing, after the first line.
        for (statement, counter) in alsoSigned {
            let key = try XCTUnwrap(phone.keys.last)
            let bytes = EvidenceForm.bytes(statement)
            let assertion = try TestAttestation.assertion(by: key.key, formHash: TestApp.sha256(bytes), counter: counter)
            phone.signatures.insert(EvidenceBundle.Signature(key: key.keyID, assertion: assertion, statement: bytes, shown: true), at: 1)
        }
        let contents = EvidenceBundle.Contents(record: shared, keys: phone.bundleKeys, signatures: phone.signatures, notes: [],
                                               attachments: [EvidenceBundle.Attachment(name: "primary", file: "primary.jpg",
                                                                                       source: .bytes(photo))])
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Malinois evidence 2026-10-31 0100", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try EvidenceBundle.write(contents, to: folder)
        return folder
    }

    /// Writes `new` for `old` in the index of the bundle in `folder`, as anyone passing it on can: the index is not signed.
    private func rewriteIndex(of folder: URL, _ old: String, as new: String) throws {
        let index = folder.appendingPathComponent(EvidenceBundle.indexName)
        let text = try String(contentsOf: index, encoding: .utf8)
        XCTAssertTrue(text.contains(old), "the index: \(text) - a control")
        try Data(text.replacingOccurrences(of: old, with: new).utf8).write(to: index)
    }

    /// The shared record's revision `number`, its photo attached.
    private func revision(_ number: Int64) -> EvidenceForm.Statement {
        .record(EvidenceForm.Record(id: shared, revision: number, signedAt: 1_793_000_000_000 + number, app: "1.10 (81)",
                                    facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_000))],
                                    attachments: [EvidenceForm.Attachment(name: "primary", digest: EvidenceHash.digest(of: photo))]))
    }

    private func export(_ number: Int64, shown: [EvidenceForm.KeyCounters] = []) -> EvidenceForm.Statement {
        .export(EvidenceForm.Export(record: shared, revision: number, signedAt: 1_793_000_009_000, app: "1.10 (81)", shown: shown))
    }

    /// A bundle of `phone`'s signatures as they stand, with the photo attached, in a folder of its own.
    private func written(_ phone: TestPhone, keys: [EvidenceBundle.Key]? = nil,
                         signatures: [EvidenceBundle.Signature]? = nil) throws -> URL {
        let contents = EvidenceBundle.Contents(record: shared, keys: keys ?? phone.bundleKeys, signatures: signatures ?? phone.signatures,
                                               notes: [], attachments: [EvidenceBundle.Attachment(name: "primary", file: "primary.jpg",
                                                                                                  source: .bytes(photo))])
        let folder = base.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Malinois evidence 2026-10-31 0100", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try EvidenceBundle.write(contents, to: folder)
        return folder
    }

    private func short(_ keyID: Data) -> String { String(EvidenceHash.hex(keyID).prefix(8)) + "…" }

    /// `phone`'s bundle as it stands, checked against its chain's root.
    private func checked(_ phone: TestPhone) throws -> MalinoisVerifier.Outcome {
        MalinoisVerifier.run([try written(phone).path, "--root", try rootFile(phone).path], appIDHash: testAppHash)
    }

    /// A statement of a record other than the one shared.
    private func otherRecord(_ number: Int64) -> EvidenceForm.Statement {
        .record(EvidenceForm.Record(id: UUID(), revision: 1, signedAt: 1_793_000_000_100 + number, app: "1.10 (81)",
                                    facts: [EvidenceJSON.Member("startDate", .int(1_793_000_000_100 + number))], attachments: []))
    }

    /// Revision `number` of the status entry `id`.
    private func statusEntry(_ id: UUID, _ number: Int64) -> EvidenceForm.Statement {
        .record(EvidenceForm.Record(id: id, revision: number, signedAt: 1_793_000_000_000 + number, app: "1.18 (100)",
                                    facts: [EvidenceJSON.Member("stateChange", .string("armed"))], attachments: []))
    }

    /// The words under COUNTERS for a key's repeat.
    private func repeatNote(_ keyID: Data, at counters: String) -> String {
        "key \(short(keyID)): two signatures each at \(counters): the phone's count went back, as after a forced restart. At these "
            + "counters a statement taken out, or cut down to its fingerprint, leaves no gap, even one the export names or one saying a "
            + "record left the phone's log"
    }

    /// The words under THE EXPORT for a fingerprint beside a statement shown in full at a counter it names.
    private func secondSignature(at places: String) -> String {
        "at \(places) a second signature is only a fingerprint, and the export does not say which of the two it names"
    }

    /// The test chain's root, as a reader would pass Apple's: a PEM file.
    private func rootFile(_ phone: TestPhone) throws -> URL {
        let file = base.appendingPathComponent("root-\(UUID().uuidString).pem")
        let body = phone.chain.rootDER.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        try Data("-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n".utf8).write(to: file)
        return file
    }

    /// `folder` zipped beside it, its name the ZIP's one folder, as iOS zips a bundle for Share (`ditto`, with no "._"
    /// entries: the Air's ZIPs hold none), or with `zip` keeping links as links.
    private func zipped(_ folder: URL, keepingLinks: Bool = false) throws -> URL {
        let zip = folder.deletingLastPathComponent().appendingPathComponent("\(folder.lastPathComponent).zip")
        if keepingLinks {
            try runTool("/usr/bin/zip", ["-q", "-r", "-y", zip.path, folder.lastPathComponent], in: folder.deletingLastPathComponent())
        } else {
            try runTool("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--keepParent", folder.path, zip.path])
        }
        return zip
    }

    /// A ZIP of 20,000 files in one folder, whose name is the ZIP's.
    private func manyFiles() throws -> URL {
        let name = "many-\(UUID().uuidString)", zip = base.appendingPathComponent("\(name).zip")
        try runTool("/usr/bin/python3", ["-I", "-c", """
            import sys, zipfile
            with zipfile.ZipFile(sys.argv[1], "w") as archive:
                for number in range(20000):
                    archive.writestr("%s/%05d.txt" % (sys.argv[2], number), b"x")
            """, zip.path, name])
        return zip
    }

    /// Control-C ends `program` while macOS's tool unpacks `zip` for it: by its own hand, with the status a shell gives such an
    /// end, nothing printed, and neither the folder nor the tool left. The tool is halted once it has begun, so it is sure to be
    /// at work when the stop comes. Where the folder can't be removed (`foldersStay`), it is named on the standard error. The
    /// folder is known by the name of the one in the ZIP, since the program unpacks into the Mac's temporary folder, where other
    /// checks can run.
    private func stopWhileItUnpacks(_ program: URL, _ zip: URL, foldersStay: Bool) throws {
        let name = zip.deletingPathExtension().lastPathComponent, temporary = FileManager.default.temporaryDirectory
        func unpacked() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(atPath: temporary.path).filter { $0.hasPrefix("malinois-verify-") }
                .map { temporary.appendingPathComponent($0) }.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) }
        }
        let stopped = Process(), printed = try PrintedFile(in: base), beside = try PrintedFile(in: base), ended = DispatchSemaphore(value: 0)
        stopped.executableURL = program
        stopped.arguments = [zip.path]
        stopped.standardOutput = printed.handle
        stopped.standardError = beside.handle
        stopped.terminationHandler = { _ in ended.signal() }
        try stopped.run()
        defer { if stopped.isRunning { kill(stopped.processIdentifier, SIGKILL) } }
        let latest = Date(timeIntervalSinceNow: 120)
        while stopped.isRunning, try unpacked().isEmpty, Date() < latest { usleep(2_000) }
        let folders = try unpacked()
        XCTAssertEqual(folders.count, 1)
        let folder = try XCTUnwrap(folders.first, "a control: it unpacks")
        defer {
            _ = try? launch(URL(fileURLWithPath: "/bin/chmod"), ["-R", "-N", folder.path])
            try? FileManager.default.removeItem(at: folder)
        }
        let tools = try launch(URL(fileURLWithPath: "/usr/bin/pgrep"), ["-P", "\(stopped.processIdentifier)"]).printed.split(separator: "\n")
        let tool = try XCTUnwrap(tools.count == 1 ? Int32(tools[0]) : nil, "a control: one tool at work, not \(tools)")
        XCTAssertEqual(kill(tool, SIGSTOP), 0, "a control: it hadn't ended")
        defer { kill(tool, SIGKILL) }
        if foldersStay { XCTAssertEqual(try launch(URL(fileURLWithPath: "/bin/chmod"), ["+a", "everyone deny delete_child", folder.path]).status, 0) }
        XCTAssertTrue(stopped.isRunning, "a control: stopped while it unpacks")
        stopped.interrupt()
        guard ended.wait(timeout: .now() + 120) == .success else { return XCTFail("it doesn't end at Control-C") }
        XCTAssertEqual(stopped.terminationReason, .exit)
        XCTAssertEqual(stopped.terminationStatus, 130)
        XCTAssertEqual(try printed.text(), "", "nothing is said of the ZIP")
        XCTAssertEqual(try beside.text(), foldersStay ? MalinoisVerifier.leftThere(folder) : "")
        XCTAssertEqual(FileManager.default.fileExists(atPath: folder.path), foldersStay, folder.path)
        let left = try launch(URL(fileURLWithPath: "/usr/bin/pgrep"), ["-f", zip.path])
        XCTAssertEqual(left.status, 1, "no tool still at work on it: \(left.printed)")
    }

    /// A file that takes what a program prints: unlike a pipe, it never fills up while nobody reads.
    private struct PrintedFile {
        let url: URL
        let handle: FileHandle

        init(in folder: URL) throws {
            url = folder.appendingPathComponent("printed-\(UUID().uuidString).txt")
            try Data().write(to: url)
            handle = try FileHandle(forWritingTo: url)
        }

        func text() throws -> String { String(bytes: try Data(contentsOf: url), encoding: .utf8) ?? "" }
    }

    /// Runs `program` with `arguments`: its exit status, what it printed, and what it said on the standard error. One that
    /// doesn't end is ended, and fails the test.
    private func launch(_ program: URL, _ arguments: [String]) throws -> (status: Int32, printed: String, beside: String) {
        let process = Process(), printed = try PrintedFile(in: base), beside = try PrintedFile(in: base), ended = DispatchSemaphore(value: 0)
        process.executableURL = program
        process.arguments = arguments
        process.standardOutput = printed.handle
        process.standardError = beside.handle
        process.terminationHandler = { _ in ended.signal() }
        try process.run()
        if ended.wait(timeout: .now() + 300) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
            XCTFail("\(program.lastPathComponent) doesn't end")
        }
        return (process.terminationStatus, try printed.text(), try beside.text())
    }

    /// Writes the bundle's folder (the first argument) as a ZIP (the second), its folder at the root, with a decoy entry
    /// before the real files under the path the third argument names in the bundle.
    private static let zipWithADecoy = """
        import os, sys, zipfile
        folder, out, decoy = sys.argv[1], sys.argv[2], sys.argv[3]
        name = os.path.basename(folder)
        with zipfile.ZipFile(out, "w") as archive:
            archive.writestr(name + "/" + decoy, b"a decoy the check never saw")
            for here, _, files in os.walk(folder):
                for file in sorted(files):
                    path = os.path.join(here, file)
                    archive.write(path, os.path.join(name, os.path.relpath(path, folder)))
        """

    /// As `zipWithADecoy`, then the decoy hidden as the fourth argument says:
    /// "named-as-a-folder" changes the last letter of its name in the ZIP's index to "/", its own header unchanged;
    /// "left-out-of-the-index" drops it from the index, its bytes left in place; "called-a-folder"
    /// gives it a folder's attributes in the index, its name and bytes unchanged.
    private static let zipWithAHiddenEntry = """
        import os, struct, sys, zipfile
        folder, out, decoy, how = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
        name = os.path.basename(folder)
        with zipfile.ZipFile(out, "w") as archive:
            archive.writestr(name + "/" + decoy, b"a decoy the check never saw")
            for here, folders, files in os.walk(folder):
                folders.sort()
                for file in sorted(files):
                    path = os.path.join(here, file)
                    archive.write(path, os.path.join(name, os.path.relpath(path, folder)))
        if how == "named-as-a-folder":
            data = bytearray(open(out, "rb").read())
            end = data.rfind(b"PK\\x05\\x06")
            start, = struct.unpack("<I", data[end + 16:end + 20])
            length, = struct.unpack("<H", data[start + 28:start + 30])
            data[start + 46 + length - 1] = ord("/")
            open(out, "wb").write(data)
        elif how == "left-out-of-the-index":
            archive = zipfile.ZipFile(out, "a")
            archive.filelist.remove(archive.filelist[0])
            archive._didModify = True
            archive.close()
        elif how == "called-a-folder":
            data = bytearray(open(out, "rb").read())
            end = data.rfind(b"PK\\x05\\x06")
            start, = struct.unpack("<I", data[end + 16:end + 20])
            data[start + 38:start + 42] = struct.pack("<I", 0o40755 << 16)
            open(out, "wb").write(data)
        else:
            sys.exit("unknown: " + how)
        """

    /// Writes the bundle's folder (the first argument) as a ZIP (the second), its folder at the root, every file stored,
    /// by hand, but for its key statement and attestation: each holds the other's bytes under
    /// its own name, and its own header gives it the other's name in a Unicode Path field (0x7075), so `bsdtar` unpacks
    /// the genuine bundle while the index and readers that go by it pair each name with the other file's bytes.
    private static let zipWithSecondNames = """
        import os, struct, sys, zlib
        folder, out = sys.argv[1], sys.argv[2]
        files = {}
        for here, folders, names in os.walk(folder):
            folders.sort()
            for name in sorted(names):
                path = os.path.join(here, name)
                files[os.path.relpath(path, os.path.dirname(folder))] = open(path, "rb").read()
        statement = next(name for name in sorted(files) if "/keys/" in name and name.endswith(".json"))
        attestation = statement[:-4] + "cbor"
        other = {statement: attestation, attestation: statement}
        def upath(raw, new):
            body = struct.pack("<BI", 1, zlib.crc32(raw.encode())) + new.encode()
            return struct.pack("<HH", 0x7075, len(body)) + body
        data, listed = bytearray(), bytearray()
        for name in sorted(files):
            payload = files[other.get(name, name)]
            extra = upath(name, other[name]) if name in other else b""
            n, crc, offset = name.encode(), zlib.crc32(payload), len(data)
            data += struct.pack("<IHHHHHIIIHH", 0x04034B50, 20, 0, 0, 0, 0x21, crc, len(payload), len(payload), len(n),
                                len(extra)) + n + extra + payload
            listed += struct.pack("<IHHHHHHIIIHHHHHII", 0x02014B50, 0x031E, 20, 0, 0, 0, 0x21, crc, len(payload),
                                  len(payload), len(n), 0, 0, 0, 0, 0o100644 << 16, offset) + n
        start = len(data)
        data += listed + struct.pack("<IHHHHIIH", 0x06054B50, 0, 0, len(files), len(files), len(listed), start, 0)
        open(out, "wb").write(bytes(data))
        """

    /// Writes the bundle's folder (the first argument) into the folder the second names as ZIPs, its folder at the root.
    /// Four plain ones: plain.zip as Python's zipfile writes it, deflated-after.zip as it writes one to a stream (each
    /// file's sizes after its data), descriptor-unsigned.zip (the same, each data descriptor's signature left out) and
    /// stored-empty-after.zip (an empty stored file, its sizes after it). Then, from them, one for each way out of one
    /// plain run of files: bytes before or after it (leading, trailing); a split or ZIP64 end record (split-disk,
    /// split-index-disk, split-entries, zip64-count, zip64-index-size, zip64-index-offset); an index not right before its
    /// end record (index-gap) or over 16 MiB (index-too-large); an index that is not one list of files (index-count-high,
    /// index-signature, index-disk, index-name-long, index-padding); two archives in one (two-archives: a copy with the
    /// photo's bytes zeroed first, the real archive's index moved past it); an encrypted,
    /// ZIP64 or bzip2 file (encrypted, zip64-size, zip64-compressed, bzip2); a stored file whose sizes come after its data
    /// (stored-after); a file's own header other than its index entry (local-signature, flags-differ, method-differs,
    /// names-swapped: its key statement's and attestation's names swapped in the index) or with a name past the end
    /// (local-name-long); its sizes other than the index's (sizes-differ, zero-sizes, after-local-sizes); bytes between
    /// the files and the index (between-files-and-index); a data descriptor other than the index's (descriptor-differs);
    /// and a ZIP cut short in its end record (truncated). Written by hand: unix-extras (the extended
    /// timestamp and Unix owner fields the phone's ZIPs carry) and comment-text (an ordinary comment), both plain; a
    /// comment that holds the end record's signature (comment-sig, comment-sig-24) or a whole end record of its own
    /// (comment-fake-end); a file named anew by the Unicode Path field in its header or in the index (unicode-path,
    /// unicode-path-index); extra fields that are not one list (extra-not-a-list,
    /// extra-past-its-end) or that run past the index (index-extra-long); a stored file whose sizes come after its data
    /// and claim bytes it does not hold or hold bytes it does not claim (stored-zero-after, stored-after-short), or whose
    /// two sizes differ (stored-short); a folder's entry that holds bytes, stored or compressed,
    /// in either size (folder-with-bytes, folder-deflated, folder-sized); a compressed file whose stream ends before
    /// the size it is given (deflate-early); and one whose stream holds far more than that size, given before
    /// its data or after it (deflate-long, deflate-long-after).
    private static let zipLayouts = """
        import io, os, struct, sys, zipfile, zlib
        folder, outdir = sys.argv[1], sys.argv[2]
        class Stream:
            def __init__(self, f):
                self.f = f
            def write(self, data):
                return self.f.write(data)
            def flush(self):
                pass
        def plain(replace=None, streamed=False):
            buffer = io.BytesIO()
            method = zipfile.ZIP_DEFLATED if streamed else zipfile.ZIP_STORED
            with zipfile.ZipFile(Stream(buffer) if streamed else buffer, "w", method) as archive:
                for here, folders, files in os.walk(folder):
                    folders.sort()
                    for file in sorted(files):
                        path = os.path.join(here, file)
                        name = os.path.relpath(path, os.path.dirname(folder))
                        data = open(path, "rb").read()
                        archive.writestr(name, bytes(len(data)) if replace and name.endswith(replace) else data)
            return bytearray(buffer.getvalue())
        def index(data):
            end = data.rfind(b"PK\\x05\\x06")
            start, = struct.unpack_from("<I", data, end + 16)
            found, cursor = [], start
            while data[cursor:cursor + 4] == b"PK\\x01\\x02":
                n, e, c = struct.unpack_from("<HHH", data, cursor + 28)
                found.append((cursor, bytes(data[cursor + 46:cursor + 46 + n])))
                cursor += 46 + n + e + c
            return end, start, found
        def u(data, form, at):
            return struct.unpack_from(form, data, at)[0]
        def changed(data, *changes):
            out = bytearray(data)
            for at, form, value in changes:
                struct.pack_into(form, out, at, value)
            return out
        def write(name, data):
            open(os.path.join(outdir, name), "wb").write(bytes(data))
        def streamed(name, data):
            buffer = io.BytesIO()
            with zipfile.ZipFile(Stream(buffer), "w") as archive:
                archive.writestr(name, data)
            return buffer.getvalue()
        base = plain()
        end, start, found = index(base)
        first, last, count = found[0][0], found[-1][0], len(found)
        crc, flags = u(base, "<I", first + 16), u(base, "<H", first + 8)
        write("plain.zip", base)
        write("leading.zip", b"junk" + base)
        write("trailing.zip", base + b"junk")
        write("split-disk.zip", changed(base, (end + 4, "<H", 1)))
        write("split-index-disk.zip", changed(base, (end + 6, "<H", 1)))
        write("split-entries.zip", changed(base, (end + 8, "<H", count - 1)))
        write("zip64-count.zip", changed(base, (end + 8, "<H", 0xFFFF), (end + 10, "<H", 0xFFFF)))
        write("zip64-index-size.zip", changed(base, (end + 12, "<I", 0xFFFFFFFF)))
        write("zip64-index-offset.zip", changed(base, (end + 16, "<I", 0xFFFFFFFF)))
        write("index-gap.zip", base[:end] + b"junk" + base[end:])
        write("index-too-large.zip", bytes(17 << 20) + struct.pack("<IHHHHIIH", 0x06054B50, 0, 0, 1, 1, 17 << 20, 0, 0))
        write("index-count-high.zip", changed(base, (end + 8, "<H", count + 1), (end + 10, "<H", count + 1)))
        write("index-signature.zip", changed(base, (first, "<I", 0x03014B50)))
        write("index-disk.zip", changed(base, (first + 34, "<H", 1)))
        write("index-name-long.zip", changed(base, (last + 28, "<H", u(base, "<H", last + 28) + 100)))
        write("index-padding.zip", changed(base[:end] + b"junk" + base[end:], (end + 4 + 12, "<I", end - start + 4)))
        front, back = plain(replace="attachments/primary.jpg"), bytearray(base)
        for cursor, _ in found:
            struct.pack_into("<I", back, cursor + 42, u(back, "<I", cursor + 42) + len(front))
        struct.pack_into("<I", back, end + 16, start + len(front))
        write("two-archives.zip", front + back)
        write("encrypted.zip", changed(base, (6, "<H", flags | 1), (first + 8, "<H", flags | 1)))
        write("bzip2.zip", changed(base, (8, "<H", 12), (first + 10, "<H", 12)))
        write("zip64-size.zip", changed(base, (22, "<I", 0xFFFFFFFF), (first + 24, "<I", 0xFFFFFFFF)))
        write("zip64-compressed.zip", changed(base, (18, "<I", 0xFFFFFFFF), (first + 20, "<I", 0xFFFFFFFF)))
        write("stored-after.zip", streamed("bundle/a.txt", b"stored bytes"))
        write("stored-empty-after.zip", streamed("bundle/empty.txt", b""))
        write("local-signature.zip", changed(base, (0, "<I", 0x05034B50)))
        write("flags-differ.zip", changed(base, (first + 8, "<H", flags | 0x0800)))
        write("method-differs.zip", changed(base, (first + 10, "<H", 8)))
        swapped = bytearray(base)
        json = next(entry for entry in found if entry[1].endswith(b".json") and b"/keys/" in entry[1])
        cbor = next(entry for entry in found if entry[1] == json[1][:-4] + b"cbor")
        swapped[json[0] + 46:json[0] + 46 + len(json[1])] = cbor[1]
        swapped[cbor[0] + 46:cbor[0] + 46 + len(cbor[1])] = json[1]
        write("names-swapped.zip", swapped)
        write("local-name-long.zip", changed(base, (u(base, "<I", last + 42) + 26, "<H", 0xFFFF)))
        write("sizes-differ.zip", changed(base, (first + 16, "<I", crc ^ 1)))
        write("zero-sizes.zip", changed(base, (14, "<I", 0), (18, "<I", 0), (22, "<I", 0)))
        write("between-files-and-index.zip", changed(base[:start] + b"junk" + base[start:], (end + 4 + 16, "<I", start + 4)))
        write("truncated.zip", base[:-10])
        after = plain(streamed=True)
        write("deflated-after.zip", after)
        write("after-local-sizes.zip", changed(after, (14, "<I", 1)))
        end, start, found = index(after)
        descriptor = 30 + u(after, "<H", 26) + u(after, "<H", 28) + u(after, "<I", found[0][0] + 20)
        write("descriptor-differs.zip", changed(after, (descriptor + 4, "<I", u(after, "<I", descriptor + 4) ^ 1)))
        cuts = []
        for cursor, _ in found:
            local = u(after, "<I", cursor + 42)
            at = local + 30 + u(after, "<H", local + 26) + u(after, "<H", local + 28) + u(after, "<I", cursor + 20)
            if after[at:at + 4] == b"PK\\x07\\x08":
                cuts.append(at)
        def moved(position):
            return position - 4 * sum(1 for at in cuts if at < position)
        unsigned, cursor = bytearray(), 0
        for at in cuts:
            unsigned += after[cursor:at]
            cursor = at + 4
        unsigned += after[cursor:]
        struct.pack_into("<I", unsigned, moved(end) + 16, moved(start))
        for central, _ in found:
            struct.pack_into("<I", unsigned, moved(central) + 42, moved(u(after, "<I", central + 42)))
        write("descriptor-unsigned.zip", unsigned)
        def by_hand(entries, comment=b""):
            out, listed = bytearray(), bytearray()
            for name, flags, method, crc, compressed, size, payload, local_extra, index_extra, descriptor in entries:
                n, offset = name.encode(), len(out)
                sizes = (0, 0, 0) if flags & 8 else (crc, compressed, size)
                out += struct.pack("<IHHHHHIIIHH", 0x04034B50, 20, flags, method, 0, 0x21, *sizes, len(n), len(local_extra))
                out += n + local_extra + payload + descriptor
                mode = 0o40755 if name.endswith("/") else 0o100644
                listed += struct.pack("<IHHHHHHIIIHHHHHII", 0x02014B50, 0x031E, 20, flags, method, 0, 0x21, crc, compressed,
                                      size, len(n), len(index_extra), 0, 0, 0, mode << 16, offset) + n + index_extra
            start = len(out)
            out += listed + struct.pack("<IHHHHIIH", 0x06054B50, 0, 0, len(entries), len(entries), len(listed), start,
                                        len(comment)) + comment
            return out
        def stored(name, data, local_extra=b"", index_extra=b""):
            return (name, 0, 0, zlib.crc32(data), len(data), len(data), data, local_extra, index_extra, b"")
        def upath(raw, new):
            body = struct.pack("<BI", 1, zlib.crc32(raw.encode())) + new.encode()
            return struct.pack("<HH", 0x7075, len(body)) + body
        top = os.path.basename(folder)
        first, second = top + "/a.txt", top + "/b.txt"
        owner = struct.pack("<HHBI", 0x5455, 5, 1, 1700000000) + struct.pack("<HHBBIBI", 0x7875, 11, 1, 4, 501, 4, 20)
        write("unix-extras.zip", by_hand([stored(first, b"first", owner, owner), stored(second, b"second", owner, owner)]))
        def commented(comment):
            return base[:-2] + struct.pack("<H", len(comment)) + comment
        signature = struct.pack("<I", 0x06054B50)
        write("comment-text.zip", commented(b"an ordinary comment"))
        write("comment-sig.zip", commented(signature))
        write("comment-sig-24.zip", commented(b"a comment ending in:" + signature))
        write("comment-fake-end.zip", commented(signature + bytes(18)))
        write("unicode-path.zip", by_hand([stored(first, b"first", upath(first, second)),
                                           stored(second, b"second", upath(second, first))]))
        write("unicode-path-index.zip", by_hand([stored(first, b"first", b"", upath(first, second)),
                                                 stored(second, b"second", b"", upath(second, first))]))
        write("extra-not-a-list.zip", by_hand([stored(first, b"first", b"UT\\x05")]))
        write("extra-past-its-end.zip", by_hand([stored(first, b"first", struct.pack("<HHB", 0x5455, 9, 1))]))
        zeros = bytes(20)
        write("stored-zero-after.zip", by_hand([(first, 8, 0, zlib.crc32(zeros), 0, 20, b"", b"", b"",
                                                 struct.pack("<IIII", 0x08074B50, zlib.crc32(zeros), 0, 20))]))
        hundred = b"x" * 100
        write("stored-short.zip", by_hand([(first, 0, 0, zlib.crc32(hundred), 5, 100, hundred[:5], b"", b"", b"")]))
        write("folder-with-bytes.zip", by_hand([stored(top + "/x/", b"hidden"), stored(first, b"first")]))
        write("index-extra-long.zip", changed(base, (last + 30, "<H", u(base, "<H", last + 30) + 100)))
        write("stored-after-short.zip", by_hand([(first, 8, 0, 0, 5, 0, b"bytes", b"", b"",
                                                  struct.pack("<IIII", 0x08074B50, 0, 5, 0))]))
        empty = zlib.compressobj(9, zlib.DEFLATED, -15).flush()
        write("folder-deflated.zip", by_hand([(top + "/x/", 0, 8, 0, len(empty), 0, empty, b"", b"", b"")]))
        write("folder-sized.zip", by_hand([(top + "/x/", 0, 8, 0, 0, 6, b"", b"", b"", b"")]))
        text = b"the file's real bytes"
        packer = zlib.compressobj(9, zlib.DEFLATED, -15)
        early = packer.compress(text) + packer.flush() + bytes(40)
        write("deflate-early.zip", by_hand([(first, 0, 8, zlib.crc32(text), len(early), len(text), early, b"", b"", b"")]))
        packer = zlib.compressobj(9, zlib.DEFLATED, -15)
        many = packer.compress(bytes(8 << 20)) + packer.flush()
        said = (zlib.crc32(bytes(20)), len(many), 20)
        write("deflate-long.zip", by_hand([(first, 0, 8, *said, many, b"", b"", b"")]))
        write("deflate-long-after.zip", by_hand([(first, 8, 8, *said, many, b"", b"", struct.pack("<IIII", 0x08074B50, *said))]))
        """

    private func runTool(_ path: String, _ arguments: [String], in directory: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(path) \(arguments)")
    }
}
#endif
