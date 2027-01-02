//
//  Item290UnsavedNoteTests.swift
//  MalinoisTests
//
//  The note of records that could not be saved, by itself (`UnsavedEntries`; ADR 0140): which numbers it has, when it goes, and when a start says
//  that some may be missing. What the event log and a whole Malinois make of it is in Item290UnsavedEntriesTests.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290UnsavedNoteTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Note")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private typealias Note = UnsavedEntries.Note

    /// What the next start will find.
    private var stored: Note? {
        (UserDefaults.standard.object(forKey: UnsavedEntries.key) as? Data).flatMap { try? JSONDecoder().decode(Note.self, from: $0) }
    }

    /// In the order in which they came, each once, and gone with the last one that is saved.
    func testANumberStaysUntilItsRecordIsSaved() {
        let note = UnsavedEntries(), first = UUID(), second = UUID()
        XCTAssertNil(note.entryOwed(held: [], renamed: false), "a start with nothing to say")
        var told = 0
        note.onNoneMissing = { told += 1 }
        note.isMissing(first)
        note.isMissing(second)
        note.isMissing(first)
        XCTAssertEqual(stored, Note(numbers: [first, second]))
        note.areSaved([UUID()])
        XCTAssertEqual(stored, Note(numbers: [first, second]), "another record's save")
        note.areSaved([first])
        XCTAssertEqual(stored, Note(numbers: [second]))
        XCTAssertEqual(told, 0)
        note.areSaved([second, first])
        XCTAssertNil(UserDefaults.standard.object(forKey: UnsavedEntries.key))
        XCTAssertEqual(told, 1, "what else says so can go")
    }

    /// Fifty numbers, then only that there were more; and with all of them saved, that goes too.
    func testOfMoreThanFiftyItIsNotedThatThereWere() {
        let note = UnsavedEntries(), ids = (0..<52).map { _ in UUID() }
        ids.prefix(50).forEach(note.isMissing)
        XCTAssertEqual(stored, Note(numbers: Array(ids.prefix(50))))
        ids.suffix(2).forEach(note.isMissing)
        XCTAssertEqual(stored, Note(numbers: Array(ids.prefix(50)), more: true))
        note.areSaved(Set(ids.prefix(10)))
        XCTAssertEqual(stored, Note(numbers: Array(ids.suffix(42))), "those that are left")
        note.areSaved(Set(ids))
        XCTAssertNil(stored)
    }

    /// The question of a start, by itself.
    func testWhenALogMayLackSome() {
        let kept = UUID(), gone = UUID(), held: Set<UUID> = [kept, UUID()]
        // The note; whether the file has its other name; and what is so.
        let cases: [(String, Note, Bool, Bool)] = [
            ("nothing noted", Note(), false, false),
            ("every number is in the log", Note(numbers: [kept]), false, false),
            ("one is not", Note(numbers: [kept, gone]), false, true),
            ("more than it could hold", Note(numbers: [kept], more: true), false, true),
            ("the file's name alone, after a restart", Note(), true, true),
            ("the file's name, and every number is in the log: a later one may never have been noted", Note(numbers: [kept]), true, true),
            ("the file's name, and one is not", Note(numbers: [gone]), true, true),
        ]
        for (what, note, file, isSo) in cases {
            XCTAssertEqual(note.saysThatSomeMayBeMissing(from: held, renamed: file), isSo, what)
        }
    }

    /// The entry keeps its number from start to start, until it is on the storage.
    func testTheEntryKeepsItsNumberUntilItIsSaid() throws {
        let gone = UUID()
        UnsavedEntries().isMissing(gone)
        let entry = try XCTUnwrap(UnsavedEntries().entryOwed(held: [], renamed: false))
        XCTAssertEqual(stored, Note(numbers: [gone], entry: entry), "noted before it is written")
        let next = UnsavedEntries()
        XCTAssertEqual(next.entryOwed(held: [], renamed: false), entry, "a start that was stopped before it could be saved")
        next.isSaid()
        XCTAssertNil(stored)
        XCTAssertNil(UnsavedEntries().entryOwed(held: [], renamed: false))
    }

    /// Each record whose line fails is told at once, for the armed session's file. And when nothing is missing any more, the file's name goes first and the note
    /// after it: stopped in between, a note is left that the log answers, and no name that nothing answers.
    func testTheFileHearsOfEachFailureAndGoesBeforeTheNote() {
        let note = UnsavedEntries(), first = UUID(), second = UUID()
        XCTAssertNil(note.entryOwed(held: [], renamed: false))
        var failures = 0, noteAtTheEnd: Note?
        note.onMissing = { failures += 1 }
        note.onNoneMissing = { noteAtTheEnd = self.stored }
        note.isMissing(first)
        XCTAssertEqual(failures, 1)
        note.isMissing(first)
        note.isMissing(second)
        XCTAssertEqual(failures, 2, "each record once")
        note.areSaved([first, second])
        XCTAssertEqual(noteAtTheEnd, Note(numbers: [first, second]), "still there as the file's name goes")
        XCTAssertNil(stored)
    }

    /// Until the start has asked, what the file says by its name is of an earlier run: a line of this one that fails and is saved a moment later, as the stops
    /// are written, takes nothing of it away.
    func testNothingGoesBeforeTheStartHasAsked() {
        let note = UnsavedEntries(), now = UUID()
        var told = 0
        note.onNoneMissing = { told += 1 }
        note.isMissing(now)
        note.areSaved([now])
        XCTAssertEqual(told, 0)
        XCTAssertNotNil(note.entryOwed(held: [now], renamed: true))
        XCTAssertEqual(told, 0)
        note.isSaid()
        XCTAssertEqual(told, 1)
    }

    /// The file of a session gives the entry its number, and the note keeps that one: a start that finds the entry in the log writes no second.
    func testTheFilesNumberIsTheEntrys() {
        let number = UUID(), gone = UUID()
        UnsavedEntries().isMissing(gone)
        XCTAssertNotEqual(UnsavedEntries().entryOwed(held: [], renamed: false), number)
        XCTAssertEqual(UnsavedEntries().entryOwed(held: [], renamed: true, under: number), number)
        XCTAssertEqual(UnsavedEntries().entryOwed(held: [number], renamed: false), number, "the file is gone by then")
    }

    /// Once the entry is saved, the earlier run is dealt with. A record that is lost after that has an entry of its own. Red: the old entry stood for it, and nothing
    /// was said.
    func testWhatIsLostAfterTheEntryHasAWordOfItsOwn() throws {
        let gone = UUID(), later = UUID()
        UnsavedEntries().isMissing(gone)
        let note = UnsavedEntries()
        let entry = try XCTUnwrap(note.entryOwed(held: [], renamed: false))
        note.isMissing(entry)   // its line fails at first
        note.isMissing(later)
        note.areSaved([entry])
        XCTAssertEqual(stored, Note(numbers: [later]))
        let next = try XCTUnwrap(UnsavedEntries().entryOwed(held: [entry], renamed: false))
        XCTAssertNotEqual(next, entry)
    }

    /// The same where a session's file is still there, whose entry is in the log. With nothing lost since, that entry is enough.
    func testTheFilesEntryStandsForNothingThatIsLostLater() {
        let number = UUID(), later = UUID()
        XCTAssertEqual(UnsavedEntries().entryOwed(held: [number], renamed: true, under: number), number)
        UserDefaults.standard.removeObject(forKey: UnsavedEntries.key)
        UnsavedEntries().isMissing(later)
        let entry = UnsavedEntries().entryOwed(held: [number], renamed: true, under: number)
        XCTAssertNotNil(entry)
        XCTAssertNotEqual(entry, number)
        XCTAssertEqual(UnsavedEntries().entryOwed(held: [number], renamed: true, under: number), entry, "and it keeps its number too")
    }

    /// An entry that somebody has read and that was never saved is used up, the note's and the file's: the next start has a new number. One that is saved is not, read or
    /// not. Red: what was lost since counted as read with it.
    func testAnEntryThatWasReadAndNeverSavedIsUsedUp() throws {
        let gone = UUID(), number = UUID()
        UnsavedEntries().isMissing(gone)
        let entry = try XCTUnwrap(UnsavedEntries().entryOwed(held: [], renamed: false))
        let next = try XCTUnwrap(UnsavedEntries().entryOwed(held: [], renamed: false, isRead: { $0 == entry }))
        XCTAssertNotEqual(next, entry)
        XCTAssertEqual(UnsavedEntries().entryOwed(held: [], renamed: false, isRead: { $0 == entry }), next, "and that one it keeps")
        XCTAssertEqual(UnsavedEntries().entryOwed(held: [next], renamed: false, isRead: { $0 == next }), next, "it is in the log")
        UserDefaults.standard.removeObject(forKey: UnsavedEntries.key)
        XCTAssertNotEqual(UnsavedEntries().entryOwed(held: [], renamed: true, isRead: { $0 == number }, under: number), number)
        UserDefaults.standard.removeObject(forKey: UnsavedEntries.key)
        XCTAssertEqual(UnsavedEntries().entryOwed(held: [number], renamed: true, isRead: { $0 == number }, under: number), number, "it is in the log")
    }

    /// Known from the file's name alone, it is noted for the next start as well: the file may be gone by then.
    func testWhatTheFilesNameSaysIsNotedToo() throws {
        let entry = try XCTUnwrap(UnsavedEntries().entryOwed(held: [], renamed: true))
        XCTAssertEqual(UnsavedEntries().entryOwed(held: [], renamed: false), entry)
    }

    /// Everything is in the log after all, and no file says otherwise: the note goes, and so does what else says it.
    func testANoteOfRecordsThatAreInTheLogGoesWithoutAWord() {
        let kept = UUID()
        UnsavedEntries().isMissing(kept)
        let note = UnsavedEntries()
        var told = 0
        note.onNoneMissing = { told += 1 }
        XCTAssertNil(note.entryOwed(held: [kept], renamed: false))
        XCTAssertNil(stored)
        XCTAssertEqual(told, 1)
    }

    /// A record of this run fails while an earlier run's are still to be told: each goes in its own time.
    func testThisRunsNumbersStandBesideAnEarlierOnes() throws {
        let earlier = UUID(), now = UUID()
        UnsavedEntries().isMissing(earlier)
        let note = UnsavedEntries()
        note.isMissing(now)
        XCTAssertEqual(stored, Note(numbers: [earlier, now]))
        let entry = try XCTUnwrap(note.entryOwed(held: [now], renamed: false), "this run's is in memory")
        note.areSaved([now, earlier])
        XCTAssertEqual(stored, Note(numbers: [earlier], entry: entry), "nobody can save the earlier one any more")
        note.isMissing(now)
        note.isSaid()
        XCTAssertEqual(stored, Note(numbers: [now]))
        XCTAssertEqual(note.ofThisRun, [now])
    }

    /// A note that can't be read is no "nothing": something was noted.
    func testADamagedNoteSaysThatSomeMayBeMissing() {
        for damaged in [Data("[".utf8) as NSData, NSString(string: "a text")] as [NSObject] {
            UserDefaults.standard.set(damaged, forKey: UnsavedEntries.key)
            XCTAssertNotNil(UnsavedEntries().entryOwed(held: [], renamed: false), "\(damaged)")
        }
    }
}
