//
//  UnsavedEntries.swift
//  Malinois
//
//  The note of records that could not be saved, for the next start (ADR 0140). On a full iPhone a new record is in memory alone, and gone once
//  Malinois is closed. Its number is kept in the settings meanwhile, which survive a close; the next start compares the numbers with the event
//  log, and where one is missing it says that some may be. Only numbers are in it, and no record. The settings can't be read before the first
//  unlock after a restart, so nobody asks here before the log's reading has settled.
//

import Foundation

@MainActor
final class UnsavedEntries {
    static let key = "com.malinois.recovery.unsavedEntries"
    /// So many numbers are kept. One that is missing is enough for the word, so of more it is noted only that there were.
    nonisolated static let most = 50

    /// What is saved.
    struct Note: Codable, Equatable, Sendable {
        /// The records that no save has reached, the oldest first.
        var numbers: [UUID] = []
        /// There were more than `most`.
        var more = false
        /// The entry in which a start says so, noted before it is written: a start that finds it in the log writes no second one.
        var entry: UUID?

        /// Whether a log that has the records `held` may lack some. `renamed`: the armed session's file says so by its name (`LiveSessionFile`), which is enough: a
        /// restart can take this note back to an older one, and not the file.
        func saysThatSomeMayBeMissing(from held: Set<UUID>, renamed: Bool) -> Bool { more || renamed || numbers.contains { !held.contains($0) } }
    }

    /// What an earlier run left, until a start has dealt with it.
    private lazy var earlier: Note? = Self.stored
    /// This run's, the oldest first, all of them.
    private(set) var ofThisRun: [UUID] = []
    /// Told at each record of this run whose line could not be written.
    var onMissing: (() -> Void)?
    /// Told when nothing is missing any more: what else says so can go. It goes before the note does, so that a stop in between leaves a note that the log
    /// answers. Never before the start has asked: until then it is of an earlier run.
    var onNoneMissing: (() -> Void)?
    private var startHasAsked = false

    /// Nil where there is none. One that can't be read is not that: something was noted.
    private static var stored: Note? {
        guard let stored = UserDefaults.standard.object(forKey: key) else { return nil }
        return (stored as? Data).flatMap { try? StoredJSON.decode(Note.self, from: $0) } ?? Note(more: true)
    }

    /// No line of the record `id` could be written, at once as that has failed.
    func isMissing(_ id: UUID) {
        guard !ofThisRun.contains(id) else { return }
        ofThisRun.append(id)
        save()
        onMissing?()
    }

    /// These are on the storage now. One that the log's limit took before it was ever saved is never among them, and stays. With the entry that says it of an
    /// earlier run, that run is dealt with: what is lost from here on is new.
    func areSaved(_ ids: Set<UUID>) {
        guard ofThisRun.contains(where: ids.contains) else { return }
        ofThisRun.removeAll(where: ids.contains)
        if let entry = earlier?.entry, ids.contains(entry) { earlier = nil }
        save()
    }

    /// At a start, once the log is read and what waited for it is written: the entry to say it in, under the number that it keeps from start to
    /// start, `number` where the file gives one. Nil where the log has everything, and then the note goes. A number that somebody has read (`isRead`) and that
    /// no save has reached is used up: what was lost since would count as read with it.
    func entryOwed(held: Set<UUID>, renamed: Bool, isRead: (UUID) -> Bool = { _ in false }, under number: UUID? = nil) -> UUID? {
        startHasAsked = true
        var note = earlier ?? Note()
        guard note.saysThatSomeMayBeMissing(from: held, renamed: renamed) else {
            isSaid()
            return nil
        }
        func isUsedUp(_ number: UUID?) -> Bool { number.map { !held.contains($0) && isRead($0) } ?? false }
        let number = isUsedUp(number) ? nil : number
        if isUsedUp(note.entry) { note.entry = nil }
        // The file's number, as long as its entry is still to be written. With that one in the log, the entry that is noted, or a new one for what was lost since.
        let isThere = number.map(held.contains) ?? false, isMore = note.more || note.numbers.contains { !held.contains($0) }
        let entry = (isThere ? nil : number) ?? note.entry ?? (isMore ? nil : number) ?? UUID()
        note.entry = entry
        if renamed { note.more = true }   // which the file says by its name, and it may be gone when the next start asks
        earlier = note
        save()
        return entry
    }

    /// That entry is on the storage, or none is needed.
    func isSaid() {
        earlier = nil
        save()
    }

    private func save() {
        let numbers = (earlier?.numbers ?? []) + ofThisRun
        let note = Note(numbers: Array(numbers.prefix(Self.most)), more: earlier?.more == true || numbers.count > Self.most, entry: earlier?.entry)
        guard note != Note() else {
            if startHasAsked { onNoneMissing?() }
            if UserDefaults.standard.object(forKey: Self.key) != nil { UserDefaults.standard.removeObject(forKey: Self.key) }
            return
        }
        if let data = try? JSONEncoder().encode(note) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
