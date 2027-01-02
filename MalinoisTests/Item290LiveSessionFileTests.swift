//
//  Item290LiveSessionFileTests.swift
//  MalinoisTests
//
//  The file "an armed session is live" by itself (`LiveSessionFile`; ADR 0139): what it holds, what is read of a file that is damaged, locked, a
//  folder or a link, and that a deletion takes only the session it is meant for. What a whole Malinois does with it is in Item290PowerCutTests
//  and Item290ArmedStopsTests.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290LiveSessionFileTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Live")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private typealias Session = LiveSessionFile.Session
    private struct Refused: Error {}
    private let stamp = BootStamp(bootTime: 5_000, takenAt: 5_600)
    private var place: URL { LiveSessionFile.folderNow.appendingPathComponent("live-session.json") }
    private var markedPlace: URL { LiveSessionFile.folderNow.appendingPathComponent("live-entries-missing.json") }

    private func session(_ id: UUID = UUID(), brightness: Double = 0.8, device: UUID? = UUID()) -> Session {
        Session(id: id, brightness: brightness, startUp: stamp, device: device)
    }

    private func read(_ name: LiveSessionFile.Name = .live, unlocked: Bool = true) -> LiveSessionFile.Reading {
        LiveSessionFile().read(name, protectedDataAvailable: { unlocked })
    }

    /// What one Malinois writes the next reads, and a newer session takes the older one's place.
    func testTheNextStartReadsWhatWasWritten() {
        XCTAssertEqual(read(), .nothing)
        let first = session(), second = session()
        XCTAssertTrue(LiveSessionFile().begin(first))
        XCTAssertEqual(read(), .session(first))
        XCTAssertTrue(LiveSessionFile().begin(second))
        XCTAssertEqual(read(), .session(second))
        XCTAssertEqual(read(.entriesMissing), .nothing)
    }

    /// The start-up time counts only on the iPhone that wrote it. iOS leaves the file out of a backup on request, which it doesn't promise.
    func testAStartUpTimeOfAnotherIPhoneIsNotKnown() {
        let here = UUID()
        XCTAssertEqual(session(device: here).startUp(on: here), stamp)
        XCTAssertNil(session(device: here).startUp(on: UUID()), "another iPhone's")
        XCTAssertNil(session(device: here).startUp(on: nil), "which one this is can't be read")
        XCTAssertNil(session(device: nil).startUp(on: here))
        XCTAssertNil(session(device: nil).startUp(on: nil), "two that nobody knows are not the same")
        XCTAssertNil(Session(id: UUID(), brightness: 1, startUp: nil, device: here).startUp(on: here))
    }

    /// A level that is no number would stop the save: the file has zero, which gives the least back.
    func testABrightnessThatIsNoNumberStopsNoSave() {
        XCTAssertTrue(LiveSessionFile().begin(session(brightness: .nan)))
        XCTAssertEqual(read().session?.brightness, 0)
    }

    /// Damaged, a folder or a link: something was there. And a file that a locked iPhone can't read yet is neither that nor nothing.
    func testWhatCannotBeReadIsNotNothing() throws {
        XCTAssertTrue(LiveSessionFile().begin(session()))
        try Data("{\"id\":".utf8).write(to: place)
        XCTAssertEqual(read(), .damaged, "half a file")
        XCTAssertEqual(read(unlocked: false), .damaged, "read, so not locked")
        XCTAssertTrue(LiveSessionFile().begin(session()))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: place.path)
        XCTAssertEqual(read(unlocked: false), .notYet)
        XCTAssertEqual(read(unlocked: true), .damaged, "unlocked, and it can't be read")
        try FileManager.default.removeItem(at: place)
        let other = LiveSessionFile.folderNow.appendingPathComponent("other")
        try JSONEncoder().encode(session()).write(to: other)
        try FileManager.default.createSymbolicLink(at: place, withDestinationURL: other)
        XCTAssertEqual(read(), .damaged, "a link is not followed")
        XCTAssertTrue(LiveSessionFile().end(nil))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "nor is its file deleted")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false)
        XCTAssertEqual(read(unlocked: false), .damaged, "a folder, locked or not")
        XCTAssertTrue(LiveSessionFile().end(nil))
        XCTAssertEqual(read(), .nothing)
    }

    /// Given a session, only its own file goes. An entry can reach the storage late, when the next session's file is there already.
    func testADeletionForOneSessionLeavesAnothersFile() {
        let older = session(), newer = session(), file = LiveSessionFile()
        XCTAssertTrue(file.begin(newer))
        XCTAssertTrue(file.end(older.id), "nothing of that one is left")
        XCTAssertTrue(file.end(nil), "nor is there one that nobody can read")
        XCTAssertEqual(read(), .session(newer))
        XCTAssertTrue(file.end(newer.id))
        XCTAssertEqual(read(), .nothing)
        XCTAssertTrue(file.end(newer.id), "once more")
    }

    /// A file that was damaged while its session was live goes with the session's end all the same. Left behind, the next start would tell of a stop that never
    /// was.
    func testADamagedFileGoesWithTheSessionThatEnds() throws {
        let live = session(), file = LiveSessionFile()
        XCTAssertTrue(file.begin(live))
        try Data("{".utf8).write(to: place)
        XCTAssertEqual(read(), .damaged, "a control")
        XCTAssertTrue(file.end(live.id))
        XCTAssertEqual(read(), .nothing)
    }

    /// With entries missing the file changes its name and nothing else, and no longer says "live".
    func testAFileWithEntriesMissingHasAnotherName() {
        let live = session(), file = LiveSessionFile()
        XCTAssertTrue(file.isGone)
        XCTAssertTrue(file.endWithEntriesMissing(live.id), "none there: nothing to rename")
        XCTAssertEqual(read(.entriesMissing), .nothing)
        XCTAssertTrue(file.begin(live))
        XCTAssertFalse(file.isGone)
        XCTAssertTrue(file.endWithEntriesMissing(live.id))
        XCTAssertTrue(file.isGone)
        XCTAssertEqual(read(), .nothing)
        XCTAssertEqual(read(.entriesMissing), .session(live))
        file.nothingIsMissing()
        XCTAssertEqual(read(.entriesMissing), .nothing)
    }

    // MARK: - Entries missing while it is live

    private typealias Left = LiveSessionFile.Left
    private func left(unlocked: Bool = true) -> Left { LiveSessionFile().whatIsLeft(protectedDataAvailable: { unlocked }) }

    /// At the first entry that can't be saved the file says so by its name, and still that the session is live, on the storage at once. It goes with the session's
    /// end as the other does, and with entries missing at the disarm it says that then.
    func testALiveFileSaysThatEntriesAreMissing() {
        let live = session(), file = LiveSessionFile()
        file.entriesAreMissing(in: live.id)
        XCTAssertEqual(left(), Left(), "none there: nothing to rename")
        XCTAssertTrue(file.begin(live))
        XCTAssertEqual(left(), Left(live: .session(live)))
        var steps: [WholeFile.Step] = []
        file.stepsForTesting = { _, step in steps.append(step) }
        file.entriesAreMissing(in: live.id)
        XCTAssertEqual(steps, [.move, .flushTheFolder], "no room needed for a content")
        file.entriesAreMissing(in: live.id)
        XCTAssertEqual(steps.count, 2, "once")
        XCTAssertEqual(left(), Left(live: .session(live), lacksEntries: true))
        XCTAssertFalse(file.isGone)
        XCTAssertTrue(file.lacksEntries(of: live.id))
        XCTAssertFalse(file.lacksEntries(of: UUID()))
        XCTAssertFalse(file.lacksEntries(of: nil))
        XCTAssertTrue(file.end(UUID()))
        XCTAssertEqual(left(), Left(live: .session(live), lacksEntries: true), "another session's end")
        XCTAssertTrue(file.endWithEntriesMissing(live.id))
        XCTAssertEqual(left(), Left(disarmed: .session(live)))
        XCTAssertTrue(file.begin(live))
        file.entriesAreMissing(in: live.id)
        XCTAssertTrue(file.end(live.id))
        XCTAssertTrue(file.isGone)
    }

    /// Another session's file is not marked: it would say of that one what is so of this.
    func testAnEarlierSessionsFileIsNotMarked() {
        let earlier = session(), file = LiveSessionFile()
        XCTAssertTrue(file.begin(earlier))
        file.entriesAreMissing(in: UUID())
        XCTAssertEqual(left(), Left(live: .session(earlier)))
    }

    /// Everything saved after all: the live file has its first name again.
    func testWithNothingMissingTheLiveFileHasItsFirstName() {
        let live = session(), file = LiveSessionFile()
        XCTAssertTrue(file.begin(live))
        file.entriesAreMissing(in: live.id)
        file.nothingIsMissing()
        XCTAssertEqual(left(), Left(live: .session(live)))
        XCTAssertFalse(file.lacksEntries(of: live.id))
        file.entriesAreMissing(in: live.id)
        file.entriesAreSaid(of: UUID())
        XCTAssertTrue(left().lacksEntries, "said of another session")
        file.entriesAreSaid(of: live.id)
        XCTAssertEqual(left(), Left(live: .session(live)))
    }

    /// The next session's arm finds an earlier one's marked file, whose stop still waits to be saved. The new file takes over that entries are missing, in one step with
    /// the old one's going. The earlier session was stopped, and nothing calls it disarmed; also where the arm is cut off between the two.
    func testTheNextArmTakesOverWhatAnEarlierFileSaysOfItsEntries() {
        let earlier = session(), next = session(), file = LiveSessionFile()
        XCTAssertTrue(file.begin(earlier))
        file.entriesAreMissing(in: earlier.id)
        var isNext = false
        file.stepsForTesting = { _, step in   // cut off between the new file's place and the renaming
            if isNext { throw Refused() }
            if step == .flushTheFolder { isNext = true }
        }
        XCTAssertTrue(file.begin(next))
        XCTAssertEqual(Set([place, markedPlace].map { ProtectedFile.look(at: $0) == .plainFile }), [true], "both - a control")
        XCTAssertEqual(left(), Left(live: .session(next), lacksEntries: true))
        file.stepsForTesting = { _, _ in }
        file.finishTheArm()
        XCTAssertEqual(read(), .nothing)
        XCTAssertEqual(left(), Left(live: .session(next), lacksEntries: true), "as the next start does first")
        XCTAssertTrue(file.lacksEntries(of: next.id))
        XCTAssertTrue(file.begin(earlier))
        XCTAssertEqual(left(), Left(live: .session(earlier), lacksEntries: true), "and in one go")
        XCTAssertEqual(read(), .nothing, "one file, not two")
        file.nothingIsMissing()
        XCTAssertEqual(left(), Left(live: .session(earlier)))
    }

    /// One of the names that can't be read yet is not "nothing", whichever it is, and a damaged one is a session that nobody can name.
    func testNoNameThatCannotBeReadIsNothing() throws {
        for name in LiveSessionFile.Name.allCases {
            try? FileManager.default.removeItem(at: LiveSessionFile.folderNow)
            XCTAssertTrue(LiveSessionFile().begin(session()))
            let there = LiveSessionFile.folderNow.appendingPathComponent(name.rawValue)
            if name != .live { try FileManager.default.moveItem(at: place, to: there) }
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: there.path)
            XCTAssertTrue(left(unlocked: false).isNotYet, name.rawValue)
            XCTAssertFalse(left(unlocked: true).isNotYet, name.rawValue)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: there.path)
            try Data("{".utf8).write(to: there)
            XCTAssertEqual(left(), name == .entriesMissing ? Left(disarmed: .damaged) : Left(live: .damaged, lacksEntries: name == .liveEntriesMissing), name.rawValue)
            XCTAssertEqual(LiveSessionFile().lacksEntries(of: nil), name == .liveEntriesMissing)
        }
    }

    /// The number of the entry on missing entries is a session's own, and the same at every start.
    func testTheEntrysNumberIsTheSessions() {
        let one = session(), other = session()
        XCTAssertEqual(one.entryOnMissing, Session(id: one.id, brightness: 0, startUp: nil, device: nil).entryOnMissing)
        XCTAssertNotEqual(one.entryOnMissing, one.id)
        XCTAssertNotEqual(one.entryOnMissing, other.entryOnMissing)
    }

    /// A newer session is disarmed while an earlier one's file still stands there, its stop not saved yet. That file keeps its name: with the other one it would
    /// say that the earlier session was disarmed, and hide its stop.
    func testAnEarlierSessionsFileKeepsItsNameAtAnothersDisarm() {
        let earlier = session(), file = LiveSessionFile()
        XCTAssertTrue(file.begin(earlier))
        XCTAssertTrue(file.endWithEntriesMissing(UUID()))
        XCTAssertEqual(read(), .session(earlier))
        XCTAssertEqual(read(.entriesMissing), .nothing)
    }

    /// Each failure is said to the caller, and leaves the file as it was.
    func testAFailureIsSaid() {
        let first = session(), file = LiveSessionFile()
        XCTAssertTrue(file.begin(first))
        file.stepsForTesting = { _, _ in throw Refused() }
        XCTAssertFalse(file.begin(session()))
        XCTAssertFalse(file.end(first.id))
        XCTAssertFalse(file.endWithEntriesMissing(first.id))
        XCTAssertEqual(read(), .session(first))
        file.stepsForTesting = { _, _ in }
        XCTAssertTrue(file.endWithEntriesMissing(first.id))
        file.stepsForTesting = { _, _ in throw Refused() }
        file.nothingIsMissing()
        XCTAssertEqual(read(.entriesMissing), .session(first), "it stays, for the next start")
        file.stepsForTesting = { _, _ in }
        let live = session()
        XCTAssertTrue(file.begin(live))
        file.stepsForTesting = { _, _ in throw Refused() }
        file.entriesAreMissing(in: live.id)
        XCTAssertEqual(read(), .session(live), "live all the same")
    }

    /// The folder stays out of backups after every write, not only after the first: a backup that brought the file to another iPhone would report a
    /// stop there.
    func testTheFolderIsKeptOutOfBackupsAfterEveryWrite() throws {
        for _ in 1...2 {
            XCTAssertTrue(LiveSessionFile().begin(session()))
            let folder = URL(fileURLWithPath: LiveSessionFile.folderNow.path, isDirectory: true)   // a new URL, which remembers nothing
            XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
            var included = folder, values = URLResourceValues()
            values.isExcludedFromBackup = false
            try included.setResourceValues(values)
        }
    }
}
