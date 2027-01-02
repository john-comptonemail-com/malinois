//
//  RepositoryFolder.swift
//  MalinoisTests
//
//  Some tests read a file of the repository, such as the watch app's code, which this test bundle can't run. Apple's machines (Xcode Cloud) test
//  what another machine built, without the repository: there these tests step aside, so that a pass there means a pass. Everywhere else a file
//  that isn't found fails its test.
//

import XCTest

/// The repository's folder, as it was where the tests were compiled.
private let repositoryFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

/// At the head of every test that reads a file of the repository. Skips the test only where there is no repository at all: no `Malinois.xcodeproj`
/// beside the tests' folder. Where there is one, the test goes on, and fails at a file that is missing.
func skipWithoutTheRepository(at folder: URL = repositoryFolder) throws {
    let project = folder.appendingPathComponent("Malinois.xcodeproj")
    try XCTSkipUnless(FileManager.default.fileExists(atPath: project.path), "reads a file of the repository, which this machine doesn't have")
}
