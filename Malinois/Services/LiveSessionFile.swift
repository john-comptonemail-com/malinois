//
//  LiveSessionFile.swift
//  Malinois
//
//  The small file that says "an armed session is live" (ADR 0139). iOS puts a saved setting on the storage some time after it was set, and a power
//  cut in between takes it back. This file is on the storage before the event log says "Monitoring armed", and gone only after "Monitoring
//  disarmed", so that the next start knows of the session whatever became of the settings. Where an entry can't be saved while the session is live,
//  the file gets another name, which needs no room: "live, and entries are missing". Where a disarm leaves such entries, it is not deleted but gets a
//  third: "that session was disarmed, and entries are missing" (ADR 0140). What a start makes of the three is `SavedSession`'s.
//

import Foundation
import OSLog

@MainActor
final class LiveSessionFile {
    /// What the file holds.
    struct Session: Codable, Equatable, Sendable {
        /// The ID of the session's "armed" entry.
        let id: UUID
        /// The display's brightness to give back.
        let brightness: Double
        /// When the iPhone had started up, and when that was read (`BootStamp`); nil where it wasn't known.
        let startUp: Double?
        let startUpRead: Double?
        /// The iPhone that wrote it (`DeviceIdentity`): iOS keeps the file out of backups by request, which is no promise.
        let device: UUID?

        init(id: UUID, brightness: Double, startUp: BootStamp?, device: UUID?) {
            self.id = id
            self.brightness = brightness.isFinite ? brightness : 0   // which gives back the least
            self.startUp = startUp?.bootTime
            startUpRead = startUp?.takenAt
            self.device = device
        }

        /// The iPhone's start-up time, for telling a restart from a close; nil where another iPhone wrote it, or nobody can say which.
        func startUp(on device: UUID?) -> BootStamp? {
            guard let device, device == self.device, let startUp, let startUpRead else { return nil }
            return BootStamp(bootTime: startUp, takenAt: startUpRead)
        }

        /// The entry that says "some entries of this session may be missing".
        var entryOnMissing: UUID { id.number(of: .entriesMissing) }
    }

    /// What is there under one of the names.
    enum Reading: Equatable, Sendable {
        case nothing
        case session(Session)
        /// Something that can't be read on an unlocked iPhone, that is no such record, or a folder or link in its place: a session was live, and which one
        /// isn't known.
        case damaged
        /// It can't be read before the first unlock after a restart. Not "nothing": who asks has to wait.
        case notYet

        var session: Session? { if case .session(let session) = self { session } else { nil } }
    }

    enum Name: String, CaseIterable, Sendable {
        case live = "live-session.json"
        /// Live, and an entry could not be saved since, or one of an earlier session that was stopped (`finishTheArm`).
        case liveEntriesMissing = "live-entries-missing.json"
        /// Disarmed, and entries of it could not be saved.
        case entriesMissing = "entries-missing.json"
    }

    /// What an earlier run left, under all of the names.
    struct Left: Equatable, Sendable {
        /// The session that nothing says was disarmed.
        var live = Reading.nothing
        /// Its entries may not all be in the log.
        var lacksEntries = false
        /// The session that was disarmed with entries missing.
        var disarmed = Reading.nothing

        /// One of them can't be read before the first unlock.
        var isNotYet: Bool { live == .notYet || disarmed == .notYet }
    }

    /// Fixed as the engine is built, as the event log's folder is.
    private let folder: URL

    #if DEBUG
    /// Asked before each step of a save, a new name or a deletion; a step that it refuses fails, as on a full iPhone.
    var stepsForTesting: (Name, WholeFile.Step) throws -> Void = { _, _ in }
    /// Told once the file has come, gone or changed its name.
    var changedForTesting: ((String) -> Void)?
    #endif

    init(folder: URL = LiveSessionFile.folderNow) { self.folder = folder }

    /// Application Support, of this installation alone; a test's beside its event log.
    static var folderNow: URL {
        #if DEBUG
        if let root = EventStore.rootOverrideForTesting { return root.appendingPathComponent(folderName, isDirectory: true) }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(folderName, isDirectory: true)
    }
    static let folderName = "LiveSession"

    private func url(_ name: Name) -> URL { folder.appendingPathComponent(name.rawValue) }

    func read(_ name: Name, protectedDataAvailable: @MainActor () -> Bool) -> Reading {
        switch ProtectedFile.read(url(name), protectedDataAvailable: protectedDataAvailable) {
        case .nothing: return .nothing
        case .sealed: return .notYet
        case .unreadable, .notAPlainFile: return .damaged
        case .bytes(let data): return (try? StoredJSON.decode(Session.self, from: data)).map(Reading.session) ?? .damaged
        }
    }

    func whatIsLeft(protectedDataAvailable: @MainActor () -> Bool) -> Left {
        let live = read(.live, protectedDataAvailable: protectedDataAvailable), marked = read(.liveEntriesMissing, protectedDataAvailable: protectedDataAvailable)
        let disarmed = read(.entriesMissing, protectedDataAvailable: protectedDataAvailable)
        // Both only where `begin` was cut off (`finishTheArm`): the session is the newer one's then.
        return Left(live: live == .nothing || marked == .notYet ? marked : live, lacksEntries: marked != .nothing, disarmed: disarmed)
    }

    /// Before the session's "armed" entry is written. Where it fails the session is armed all the same, and the settings alone tell the next start of it.
    /// - Returns: whether the file is there.
    @discardableResult
    func begin(_ session: Session) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            // The folder, not the file: a file that takes the other's place would come without the mark. A backup that brought the file to
            // another iPhone would report a stop there.
            var kept = folder, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try kept.setResourceValues(values)
            try WholeFile.save(JSONEncoder().encode(session), at: url(.live), protection: .untilFirstUnlock, before: { try step(.live, $0) })
        } catch {
            Log.engine.error("The live session's file could not be written: \(Log.ref(error), privacy: .public)")
            return false
        }
        changed("saved the file")
        finishTheArm()
        return true
    }

    /// `begin` found an earlier session's file that says entries are missing: the new one takes that over, in the step in which the old one goes. Of the earlier session,
    /// which was stopped, nothing more is said: it was not disarmed. Asked again by a start, which may come after a stop between the two.
    func finishTheArm() {
        if ProtectedFile.look(at: url(.live)) != .nothing, ProtectedFile.look(at: url(.liveEntriesMissing)) != .nothing {
            rename(.live, to: .liveEntriesMissing, "marked the file")
        }
    }

    /// An entry could not be saved while `session` is live. From here on a stop of any kind finds that said, a power cut too, which takes back what the
    /// settings say of it. Where the file could not be written at the arm, there is none to rename.
    func entriesAreMissing(in session: UUID) {
        if read(.live, protectedDataAvailable: { true }).session?.id == session { rename(.live, to: .liveEntriesMissing, "marked the file") }
    }

    /// Everything is saved after all, or the log says that something isn't: what the names say of it goes.
    func nothingIsMissing() {
        remove(.entriesMissing)
        unmark()
    }

    /// The log says that entries of `session` may be missing, whatever else could not be saved since.
    func entriesAreSaid(of session: UUID?) {
        if lacksEntries(of: session) { unmark() }
    }

    private func unmark() {
        if ProtectedFile.look(at: url(.live)) == .nothing { rename(.liveEntriesMissing, to: .live, "unmarked the file") } else { remove(.liveEntriesMissing) }
    }

    /// Whether the file says that entries of `session` are missing; nil asks it of a file that nobody can read.
    func lacksEntries(of session: UUID?) -> Bool {
        let there = read(.liveEntriesMissing, protectedDataAvailable: { true })
        return there != .nothing && there.session?.id == session
    }

    /// The live file goes with `session`, and one that nobody can read goes with whichever ends: left behind by a disarm, it would tell the next start of a
    /// stop that never was. Another session's stays: a newer one may have taken its place.
    /// - Returns: whether nothing of it is left.
    @discardableResult
    func end(_ session: UUID?) -> Bool { liveNames(of: session).map(remove).allSatisfy { $0 } }

    /// The names under which a file says that `session` is live, or can't be read.
    private func liveNames(of session: UUID?) -> [Name] {
        [Name.live, .liveEntriesMissing].filter { name in
            guard ProtectedFile.look(at: url(name)) != .nothing else { return false }
            return read(name, protectedDataAvailable: { true }).session.map { $0.id == session } ?? true
        }
    }

    @discardableResult
    private func remove(_ name: Name) -> Bool {
        guard ProtectedFile.look(at: url(name)) != .nothing else { return true }
        do { try WholeFile.remove(url(name), before: { try step(name, $0) }) } catch {
            Log.engine.error("The file \(name.rawValue, privacy: .public) could not be deleted: \(Log.ref(error), privacy: .public)")
            return false
        }
        changed(name == .entriesMissing ? "removed the renamed file" : "removed the file")
        return true
    }

    /// Whether no file says that a session is live.
    var isGone: Bool { [Name.live, .liveEntriesMissing].allSatisfy { ProtectedFile.look(at: url($0)) == .nothing } }

    /// `session` was disarmed, and entries of it could not be saved. Where there is no such file, as after an arm on a full iPhone, there is nothing
    /// to rename. An earlier session's file, whose stop still waits to be saved, keeps its name: renamed, it would say that one was disarmed, and hide
    /// the stop.
    /// - Returns: whether no file says that `session` is live any more.
    @discardableResult
    func endWithEntriesMissing(_ session: UUID) -> Bool {
        liveNames(of: session).map { rename($0, to: .entriesMissing, "renamed the file") }.allSatisfy { $0 }
    }

    /// - Returns: whether nothing has the old name any more.
    @discardableResult
    private func rename(_ name: Name, to new: Name, _ what: String) -> Bool {
        guard ProtectedFile.look(at: url(name)) != .nothing else { return true }
        do { try WholeFile.move(url(name), to: url(new), before: { try step(name, $0) }) } catch {
            Log.engine.error("The live session's file could not be renamed: \(Log.ref(error), privacy: .public)")
            return false
        }
        changed(what)
        return true
    }

    private func step(_ name: Name, _ step: WholeFile.Step) throws {
        #if DEBUG
        try stepsForTesting(name, step)
        #endif
    }

    private func changed(_ what: String) {
        #if DEBUG
        changedForTesting?(what)
        #endif
    }
}

/// An armed session's ID.
extension UUID {
    /// An entry on that session which more than one start may have to write.
    enum EntryOfASession { case entriesMissing, timeOffScreen }

    /// That entry's own number, made from the session's: the same at every start, so that one which finds the entry in the log writes no second, and one that a full
    /// iPhone lost is not missing once the next start has written it.
    func number(of entry: EntryOfASession) -> UUID {
        var bytes = uuid
        switch entry {
        case .entriesMissing: bytes.15 = ~bytes.15
        case .timeOffScreen: bytes.14 = ~bytes.14
        }
        return UUID(uuid: bytes)
    }
}
