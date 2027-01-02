//
//  Item265SignatureFileLinkTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 4, part 4 (docs/design/icloud-devices.md; ADR 0113): the evidence signer's file is opened as the
//  journal is, never through a link: the read, the check and the append work through one descriptor of a plain file, a
//  missing file is made exclusively, and a new or empty file is given the store's protection before its first line. A
//  link in its place is removed, never followed, once the launch has answered whether an earlier install's evidence is
//  there; until then it is read as "cannot read now" and counted as evidence.
//

import XCTest
@testable import Malinois

final class Item265SignatureFileLinkTests: XCTestCase {
    private var folder: URL!
    private var file: EvidenceSignatureFile { EvidenceSignatureFile(url: folder.appendingPathComponent(EvidenceSignatureFile.name)) }

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Item265Link-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        EvidenceSignatureFile.resetLaunchQuestionForTesting()
    }

    override func tearDownWithError() throws {
        EvidenceSignatureFile.resetLaunchQuestionForTesting()
        EvidenceSignatureFile.beforeCreateForTesting = nil
        EvidenceSignatureFile.protectionForTesting = nil
        try? FileManager.default.removeItem(at: folder)
        try super.tearDownWithError()
    }

    private static let line = EvidenceSignatureFile.Entry(kind: .unsupported, at: Date(timeIntervalSince1970: 1_800_000_000))

    /// A scratch file with one signed line of its own, outside the log's folder.
    private func scratch() throws -> (URL, Data) {
        let url = folder.appendingPathComponent("scratch-" + UUID().uuidString)
        let bytes = Data(#"{"kind":"signature","record":"8A1C3E52-0E44-4F0B-9C1B-6E1D0C3A9F10"}"#.utf8) + Data("\n".utf8)
        try bytes.write(to: url)
        return (url, bytes)
    }

    private func plantLink(to target: URL) throws {
        try FileManager.default.createSymbolicLink(at: file.url, withDestinationURL: target)
    }

    private func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    /// A link to a scratch file in the signature file's place: the read, the check and the append leave the scratch file
    /// as it was and read none of its lines. Red: read through, and appended to.
    func testALinkInTheFilesPlaceIsNeitherReadNorAppendedThrough() throws {
        let (target, bytes) = try scratch()
        try plantLink(to: target)
        XCTAssertNil(file.read(), "read as cannot read now")
        XCTAssertFalse(file.canAppend())
        XCTAssertFalse(file.append(Self.line))
        XCTAssertEqual(try Data(contentsOf: target), bytes, "the scratch file as it was")
        XCTAssertTrue(isLink(file.url), "the link stays until the launch has answered")
    }

    /// Once the launch's question has its answer the link is removed, itself and never its target, and the file begins
    /// again: no entries, then the one line in a plain file. Red: never removed.
    func testTheLinkIsRemovedOnceTheLaunchHasAnswered() throws {
        let (target, bytes) = try scratch()
        try plantLink(to: target)
        XCTAssertFalse(file.freeItsPlaceIfAnswered(), "not before the answer")
        EvidenceSignatureFile.noteLaunchQuestionAnswered()
        XCTAssertTrue(file.freeItsPlaceIfAnswered())
        XCTAssertFalse(isLink(file.url))
        XCTAssertEqual(try Data(contentsOf: target), bytes, "its target untouched")
        XCTAssertEqual(file.read(), [])
        XCTAssertTrue(file.append(Self.line))
        XCTAssertEqual(file.read(), [Self.line])
        let values = try file.url.resourceValues(forKeys: [.isRegularFileKey])
        XCTAssertEqual(values.isRegularFile, true, "a plain file")
    }

    /// What was moved aside from the file's place.
    private func movedAside() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("evidence-signatures.") && $0.lastPathComponent != EvidenceSignatureFile.name }
    }

    /// What is neither a link nor a plain file is moved aside at the same moment as a link is removed, with what is in it, and the file begins again. A second one in the
    /// same second takes no other's name. Red: it stayed.
    func testWhatIsNoPlainFileIsMovedAsideOnceTheLaunchHasAnswered() throws {
        for round in 1...2 {
            EvidenceSignatureFile.resetLaunchQuestionForTesting()
            try? FileManager.default.removeItem(at: file.url)
            try FileManager.default.createDirectory(at: file.url, withIntermediateDirectories: false)
            try Data("\(round)".utf8).write(to: file.url.appendingPathComponent("inside"))
            XCTAssertFalse(file.freeItsPlaceIfAnswered(), "not before the answer")
            XCTAssertNil(file.read(), "read as cannot read now until then")
            EvidenceSignatureFile.noteLaunchQuestionAnswered()
            XCTAssertTrue(file.freeItsPlaceIfAnswered())
            XCTAssertEqual(file.read(), [])
            XCTAssertTrue(file.append(Self.line))
            XCTAssertEqual(file.read(), [Self.line])
        }
        let kept = try movedAside().map { try String(contentsOf: $0.appendingPathComponent("inside"), encoding: .utf8) }
        XCTAssertEqual(kept.sorted(), ["1", "2"], "each kept, with what is in it")
    }

    /// Control (Gemini 4 Neon's mutation 1): once the launch has answered, a plain file in the signature file's place is left as it is, also while it can't be read, as on
    /// a locked iPhone.
    func testAPlainFileIsLeftInPlaceOnceTheLaunchHasAnswered() throws {
        let bytes = Data(#"{"kind":"signature","record":"8A1C3E52-0E44-4F0B-9C1B-6E1D0C3A9F10"}"#.utf8) + Data("\n".utf8)
        try bytes.write(to: file.url)
        EvidenceSignatureFile.noteLaunchQuestionAnswered()
        for permissions in [0o600, 0o000] {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.url.path)
            XCTAssertFalse(file.freeItsPlaceIfAnswered(), "nothing removed")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.url.path)
        XCTAssertEqual(try Data(contentsOf: file.url), bytes, "the file as it was")
        XCTAssertEqual(try movedAside(), [])
    }

    /// A link that points nowhere: the append creates nothing at its target. Red: created through.
    func testALinkThatPointsNowhereCreatesNothingAtItsTarget() throws {
        let nowhere = folder.appendingPathComponent("nowhere-" + UUID().uuidString)
        try plantLink(to: nowhere)
        XCTAssertFalse(file.append(Self.line))
        XCTAssertFalse(FileManager.default.fileExists(atPath: nowhere.path))
    }

    /// Control: a folder in the file's place reads as cannot read now and refuses the append, as a locked phone does.
    func testAFolderInTheFilesPlaceIsRefused() throws {
        try FileManager.default.createDirectory(at: file.url, withIntermediateDirectories: true)
        XCTAssertNil(file.read())
        XCTAssertFalse(file.append(Self.line))
    }

    /// The exclusive create (-22, -57): a plain file put in place between finding none and making one makes the create
    /// fail, and the helper opens that file by its rules, so its line stays and the new one follows. Red: the create
    /// emptied it.
    func testTheCreateIsExclusiveAndThenOpensWhatIsThereByItsRules() throws {
        let earlier = EvidenceSignatureFile.Entry(kind: .keyLost, at: Date(timeIntervalSince1970: 1_700_000_000))
        EvidenceSignatureFile.beforeCreateForTesting = { [file] in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let bytes = (try? encoder.encode(earlier)) ?? Data()
            FileManager.default.createFile(atPath: file.url.path, contents: bytes + Data("\n".utf8))
        }
        XCTAssertTrue(file.append(Self.line))
        XCTAssertEqual(file.read(), [earlier, Self.line])
    }

    /// A protection that cannot be set before the first write: nothing is written, on a new file and on an existing empty
    /// one (-14). Red: written.
    func testNoLineIsWrittenWhereTheProtectionCannotBeSet() throws {
        EvidenceSignatureFile.protectionForTesting = { _ in false }
        XCTAssertFalse(file.append(Self.line), "a new file")
        XCTAssertEqual(file.read() ?? [Self.line], [], "nothing in it")
        XCTAssertTrue(FileManager.default.createFile(atPath: file.url.path, contents: Data()))
        XCTAssertFalse(file.append(Self.line), "an existing empty file")
        XCTAssertEqual(try Data(contentsOf: file.url), Data())
    }

    /// The iPhone is full: the signature file opens and its line can't be written. The signature must not count as saved:
    /// Malinois would take the event for signed though its signature is nowhere (BACKLOG 290, the audit's 315). The file's
    /// descriptor is made read-only once it is open, so the write itself fails, as it does with no space left.
    func testALineTheDiskRefusesIsNotCountedAsWritten() throws {
        let path = file.url.path
        EvidenceSignatureFile.protectionForTesting = { descriptor in
            let readOnly = open(path, O_RDONLY)
            guard readOnly >= 0 else { return false }
            defer { close(readOnly) }
            return dup2(readOnly, descriptor) == descriptor
        }
        XCTAssertFalse(file.append(Self.line), "a line that isn't in the file counts as written")
        XCTAssertEqual(try Data(contentsOf: file.url), Data(), "nothing was written - a control")
        EvidenceSignatureFile.protectionForTesting = nil
        XCTAssertTrue(file.append(Self.line), "with room again, the same line is written - a control")
        XCTAssertEqual(file.read(), [Self.line], "and it is in the file - a control")
    }

    /// In the Simulator the signature file carries no protection class, like the log's own files
    /// (`testTheSimulatorSetsNoProtectionClassOnTheStoresFiles`): a class set on the Mac's own volume seals the file with the
    /// Mac's screen lock. Red: it was sealed, so from 2026-12-04 every signing test failed while the developer's Mac was locked
    /// (154 on 2026-12-25), and test runs needed an unlocked Mac (BACKLOG 290).
    func testTheSimulatorSetsNoProtectionClassOnTheSignatureFile() throws {
        XCTAssertTrue(file.append(Self.line), "the first line makes the file")
        let descriptor = open(file.url.path, O_RDONLY)
        XCTAssertGreaterThanOrEqual(descriptor, 0, "the file opens whatever the Mac's lock")
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        XCTAssertNotEqual(fcntl(descriptor, F_GETPROTECTIONCLASS), EventStore.completeUnlessOpenClass, "no sealed class in the Simulator")
        XCTAssertTrue(file.append(Self.line), "a second line opens it again")
        XCTAssertEqual(file.read()?.count, 2)
    }

    /// The launch's question counts a link, or anything that is not a plain file, as evidence, and a file it cannot read
    /// yet (sealed) too; a plain file of key lines only, once readable, shows none. A second launch before the recovery
    /// screen finds the link where it was, and counts it again (-43, -47).
    func testTheLaunchsQuestionCountsALinkAndWaitsForASealedFile() throws {
        let (target, _) = try scratch()
        try plantLink(to: target)
        XCTAssertTrue(EvidenceSignatureFile.showsRecords(at: file.url), "a link counts")
        EvidenceSignatureFile.resetLaunchQuestionForTesting()   // a second launch, before the recovery screen
        XCTAssertFalse(file.freeItsPlaceIfAnswered())
        XCTAssertTrue(isLink(file.url))
        XCTAssertTrue(EvidenceSignatureFile.showsRecords(at: file.url), "counted again")
        try FileManager.default.removeItem(at: file.url)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try (encoder.encode(EvidenceSignatureFile.Entry(kind: .keyPending, key: Data(count: 32))) + Data("\n".utf8))
            .write(to: file.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.url.path)
        XCTAssertTrue(EvidenceSignatureFile.showsRecords(at: file.url), "sealed: no answer, counted")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.url.path)
        XCTAssertFalse(EvidenceSignatureFile.showsRecords(at: file.url), "after the unlock: key lines only")
    }
}
