//
//  Item290WholeFileTests.swift
//  MalinoisTests
//
//  A file saved whole (`WholeFile`; ADR 0139): whatever fails, and wherever Malinois is stopped, its place has the old file or the new one,
//  nothing is left beside it, and what is moved, renamed or deleted is on the storage before the caller goes on. The tests show that each push
//  to the storage is asked for, and in which order; that the storage obeys, no test can show.
//

import XCTest
@testable import Malinois

final class Item290WholeFileTests: XCTestCase {
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    private var file: URL { folder.appendingPathComponent("note.json") }
    private let old = Data("old".utf8), new = Data("new and longer".utf8)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("MalinoisItem290Whole-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private struct Refused: Error {}

    private var names: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.sorted() ?? [] }

    // MARK: - A save

    /// The steps come in this order, each once, and the file has its place only with the move: until then the old one is there.
    func testTheFileIsWrittenAndFlushedBesideItsPlaceBeforeItGoesThere() throws {
        try old.write(to: file)
        var steps: [WholeFile.Step] = []
        let isOnTheStorage = try WholeFile.save(new, at: file, protection: .untilFirstUnlock) { step in
            steps.append(step)
            XCTAssertEqual(try Data(contentsOf: self.file), [.flushTheFolder, .flushAgain].contains(step) ? self.new : self.old, "before \(step)")
        }
        XCTAssertEqual(steps, [.create, .write, .flush, .move, .flushTheFolder, .flushAgain])
        XCTAssertTrue(isOnTheStorage)
        XCTAssertEqual(try Data(contentsOf: file), new)
        XCTAssertEqual(names, ["note.json"], "nothing beside it")
    }

    /// Each push is the full one, `F_FULLFSYNC`, right behind its step: an ordinary flush says yes too, and leaves the data in the storage's own cache. No test
    /// can see the difference, so this one reads the code. Changed on purpose, it needs a check on a real iPhone: restarted at once, is the file there?
    func testEachPushIsTheFullOne() throws {
        try skipWithoutTheRepository()
        let place = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Malinois/Services/WholeFile.swift")
        let code = try String(contentsOf: place, encoding: .utf8).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix("//") }
        let content = try XCTUnwrap(code.firstIndex(of: "try step(.flush)"), "the content's step")
        XCTAssertEqual(code[content + 1], "guard fcntl(descriptor, F_FULLFSYNC) != -1 else { throw failure() }", "the content")
        XCTAssertTrue(code.contains("if fcntl(descriptor, F_FULLFSYNC) != -1 { return true }"), "the folder's names")
        XCTAssertTrue(code.contains("return (try? step(.flushAgain)) != nil && fcntl(descriptor, F_FULLFSYNC) != -1"), "the file in its place")
        XCTAssertEqual(code.filter { $0.contains("FSYNC") || $0.contains("fsync") }.count, 3, "and no other kind")
    }

    /// What was flushed is the whole content: at the move the file beside has all of it.
    func testTheMoveTakesAFileWithItsWholeContent() throws {
        try WholeFile.save(new, at: file, protection: .unlessOpen) { step in
            guard step == .move else { return }
            XCTAssertEqual(try Data(contentsOf: self.folder.appendingPathComponent(".note.json.new")), self.new)
        }
        XCTAssertEqual(try Data(contentsOf: file), new, "where there was none before")
    }

    /// Any step up to the move that fails, on a full iPhone say, leaves the old file, and nothing beside it.
    func testAStepThatFailsLeavesTheOldFile() throws {
        try old.write(to: file)
        for failing in WholeFile.Step.allCases where ![.flushTheFolder, .flushAgain].contains(failing) {
            XCTAssertThrowsError(try WholeFile.save(new, at: file, protection: .untilFirstUnlock) { if $0 == failing { throw Refused() } }, "\(failing)")
            XCTAssertEqual(try Data(contentsOf: file), old, "\(failing)")
            XCTAssertEqual(names, ["note.json"], "\(failing)")
        }
    }

    /// The new file is there, and where it couldn't be pushed through in its place the caller hears that a power cut may still take the move back. The folder's push alone
    /// says nothing of it: an iPhone may refuse that one always.
    func testAFileThatCannotBePushedThroughInItsPlaceIsSaid() throws {
        for (step, isThrough) in [(WholeFile.Step.flushAgain, false), (.flushTheFolder, true)] {
            XCTAssertEqual(try WholeFile.save(new, at: file, protection: .untilFirstUnlock) { if $0 == step { throw Refused() } }, isThrough, "\(step)")
            XCTAssertEqual(try Data(contentsOf: file), new, "\(step)")
        }
    }

    /// The push in its place goes through the handle that wrote the file: a locked iPhone lets nobody open it again. Here nobody can.
    func testTheFileIsPushedThroughWithoutBeingOpenedAgain() throws {
        XCTAssertTrue(try WholeFile.save(new, at: file, protection: .unlessOpen) { step in
            if step == .flushTheFolder { try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: self.file.path) }
        })
        XCTAssertNil(try? Data(contentsOf: file), "a control")
    }

    /// What a stop left beside the file is cleared by the next save, and a folder with that name, or a link, stops none: a link's file is not written to.
    func testWhatStandsInTheWayStopsNoSave() throws {
        let staging = folder.appendingPathComponent(".note.json.new"), other = folder.appendingPathComponent("other")
        try old.write(to: staging)
        try WholeFile.save(new, at: file, protection: .untilFirstUnlock)
        XCTAssertEqual(names, ["note.json"], "left by a stop")

        try old.write(to: other)
        try FileManager.default.createSymbolicLink(at: staging, withDestinationURL: other)
        try WholeFile.save(old, at: file, protection: .untilFirstUnlock)
        XCTAssertEqual(try Data(contentsOf: file), old)
        XCTAssertEqual(names, ["note.json", "other"], "a link")

        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        try old.write(to: staging.appendingPathComponent("inside"))
        try WholeFile.save(new, at: file, protection: .untilFirstUnlock)
        XCTAssertEqual(try Data(contentsOf: file), new)
        XCTAssertEqual(names, [".note.json.new", "note.json", "other"], "a folder, left as it is")
    }

    /// A link in the file's own place is replaced, and what it leads to stays.
    func testALinkInTheFilesPlaceIsReplacedAndNotFollowed() throws {
        let other = folder.appendingPathComponent("other")
        try old.write(to: other)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        try WholeFile.save(new, at: file, protection: .untilFirstUnlock)
        XCTAssertEqual(try Data(contentsOf: other), old)
        XCTAssertEqual(ProtectedFile.look(at: file), .plainFile)
        XCTAssertEqual(try Data(contentsOf: file), new)
    }

    // MARK: - A new name, and a deletion

    func testANewNameTakesTheOthersPlaceAndIsOnTheStorage() throws {
        let renamed = folder.appendingPathComponent("renamed.json")
        try new.write(to: file)
        try old.write(to: renamed)
        var steps: [WholeFile.Step] = []
        XCTAssertTrue(try WholeFile.move(file, to: renamed) { steps.append($0) })
        XCTAssertEqual(steps, [.move, .flushTheFolder])
        XCTAssertEqual(names, ["renamed.json"])
        XCTAssertEqual(try Data(contentsOf: renamed), new)
        XCTAssertThrowsError(try WholeFile.move(file, to: renamed), "nothing there to rename")
        XCTAssertEqual(try Data(contentsOf: renamed), new)
    }

    func testADeletionTakesWhateverIsThereAndNotWhatALinkLeadsTo() throws {
        let other = folder.appendingPathComponent("other")
        try old.write(to: other)
        var steps: [WholeFile.Step] = []
        try new.write(to: file)
        XCTAssertTrue(try WholeFile.remove(file) { steps.append($0) }, "a file")
        XCTAssertEqual(steps, [.move, .flushTheFolder])
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        XCTAssertTrue(try WholeFile.remove(file), "a link")
        XCTAssertEqual(try Data(contentsOf: other), old, "its file stays")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        try old.write(to: file.appendingPathComponent("inside"))
        XCTAssertTrue(try WholeFile.remove(file), "a folder with something in it")
        XCTAssertEqual(names, ["other"])
        XCTAssertTrue(try WholeFile.remove(file), "nothing there is no failure")
        try new.write(to: file)
        XCTAssertThrowsError(try WholeFile.remove(file) { if $0 == .move { throw Refused() } }, "and one that fails is said")
        XCTAssertEqual(try Data(contentsOf: file), new)
    }
}
