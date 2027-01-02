//
//  Item290RepositoryFolderTests.swift
//  MalinoisTests
//
//  When a test that reads a file of the repository steps aside (`skipWithoutTheRepository`): on a machine without the repository, and never
//  because a file is missing.
//

import XCTest

final class Item290RepositoryFolderTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RepositoryFolder-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Neither the folder, nor one that holds only the scripts Xcode Cloud brings along: the test is skipped, which is no failure.
    func testATestStepsAsideWhereThereIsNoRepository() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("ci_scripts"), withIntermediateDirectories: true)
        for place in [folder, folder.appendingPathComponent("not there")] {
            XCTAssertThrowsError(try skipWithoutTheRepository(at: place), place.lastPathComponent) { XCTAssertTrue($0 is XCTSkip, "\($0)") }
        }
    }

    /// The repository is there and a file is not, as after a file was renamed: the test goes on and fails at the file, or the rename would pass
    /// for a machine without the repository.
    func testATestGoesOnWhereAFileOfTheRepositoryIsMissing() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Malinois.xcodeproj"), withIntermediateDirectories: true)
        XCTAssertNoThrow(try skipWithoutTheRepository(at: folder))
        XCTAssertThrowsError(try String(contentsOf: folder.appendingPathComponent("Malinois/Renamed.swift"), encoding: .utf8)) {
            XCTAssertFalse($0 is XCTSkip, "\($0)")
        }
    }
}
