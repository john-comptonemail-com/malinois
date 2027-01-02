//
//  EvidenceSignatureFile.swift
//  Malinois
//
//  The file of evidence signatures beside the event log
//  (a file of its own, never inside the records, so a fault in signing cannot damage a record):
//  `evidence-signatures.jsonl`, one entry a line, appended and synced to disk, and rewritten only to drop the signatures
//  of records the log's limit retired. Protected as the log is: unreadable while the phone is locked.
//

import Foundation
import Synchronization

struct EvidenceSignatureFile: Sendable {
    /// The file's name, in the event log's folder.
    static let name = "evidence-signatures.jsonl"

    /// The largest file whose lines the launch reads to judge whether it shows records (`showsRecords(at:)`). A new
    /// install's key lines come to a few kilobytes; a file past this counts unread.
    static let launchReadLimit = 1 << 20

    /// Whether the file at `url` shows that its folder held records, for the launch's question whether an earlier
    /// install's evidence is there (`KeychainService.hasPriorLocalEvidence`). The signer writes this file at launch,
    /// before any PIN exists, so a new install's has key lines only: a key made (`keyPending`) or lost (`keyLost`), a
    /// certification naming no records (`keyCertified`), or this device's lack of App Attest (`unsupported`). Those show
    /// nothing (the file alone made a second launch before a PIN ask for PIN recovery, and a
    /// reinstall owe no entry). A signed statement, an absence statement's line, a history gap, or a certification that
    /// names the log's records shows records. So does whatever this cannot rule out: a file that is not a regular file
    /// (a link) or cannot be read (the phone locked, a fault), one past `launchReadLimit`, or a line that does not
    /// decode (a kind added later, or a line a kill cut short).
    static func showsRecords(at url: URL) -> Bool {
        guard case .plain(let handle, let size) = opening(url, forWriting: false) else { return true }
        defer { try? handle.close() }
        guard size <= launchReadLimit, let data = try? handle.readToEnd() ?? Data() else { return true }
        return showsRecords(data)
    }

    /// What is in the file's place, opened without following a link (ADR 0113, as the journal is: ADR 0096).
    private enum Opening {
        /// Nothing at its name.
        case missing
        /// A plain file, open through this one descriptor, and its size when opened.
        case plain(FileHandle, size: UInt64)
        /// A link in its place, never followed.
        case link
        /// Something else (a folder), or a file that cannot be opened now (the phone locked, a fault).
        case refused
    }

    /// Opens the file at `url` without following a link, and only as a plain file.
    private static func opening(_ url: URL, forWriting: Bool) -> Opening {
        let descriptor = open(url.path, (forWriting ? O_RDWR : O_RDONLY) | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT: return .missing
            case ELOOP: return .link
            default: return .refused
            }
        }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, (opened.st_mode & S_IFMT) == S_IFREG else {
            close(descriptor)
            return .refused
        }
        return .plain(FileHandle(fileDescriptor: descriptor, closeOnDealloc: true), size: UInt64(opened.st_size))
    }

    /// `showsRecords(at:)` for the file's bytes, line by line.
    static func showsRecords(_ data: Data) -> Bool {
        for line in data.split(separator: newline, omittingEmptySubsequences: true) {
            guard let entry = try? StoredJSON.decode(Entry.self, from: Data(line)) else { return true }
            switch entry.kind {
            case .keyLost, .unsupported:
                continue
            case .keyPending, .keyCertified:
                if !(entry.existing ?? []).isEmpty { return true }   // the install's first: the records the log had
            case .signature, .absenceLogged, .historyMissing:
                return true
            }
        }
        return false
    }

    /// What an entry is.
    enum EntryKind: String, Codable, Sendable {
        /// A key made, with the statement Apple is asked to certify (kept for retries with the same statement).
        case keyPending
        /// Apple's certification of that key.
        case keyCertified
        /// A key App Attest no longer has (a restore from a backup, a reinstall), or one that Apple did not certify: a new one
        /// follows it.
        case keyLost
        /// A signed statement: a record's revision, or a retention, export, absence or unkept statement.
        case signature
        /// This device cannot sign (App Attest unsupported): said once.
        case unsupported
        /// The event log's line for an absence statement is written: the records the statement names, so a
        /// relaunch does not write it again; or the line that `historyMissing` or a `keyCertified` owed, under its ID.
        case absenceLogged
        /// Keys the Keychain's list names that the file had lost when it was read, with records of the log's from before
        /// that launch (an edited backup restored): the keys, and the ID of the event log's line owed.
        case historyMissing
    }

    /// One line of the file.
    struct Entry: Codable, Equatable, Sendable {
        var kind: EntryKind
        /// The key ID, 32 bytes.
        var key: Data?
        /// The key statement (`keyPending`) or the signed statement (`signature`), in the fixed form.
        var statement: Data?
        /// Apple's attestation object (`keyCertified`).
        var attestation: Data?
        /// App Attest's assertion object (`signature`).
        var assertion: Data?
        /// The record a revision is of (`signature`; none for a retention statement).
        var record: UUID?
        /// The records the log held when the install's first key was certified (`keyCertified`): never signed.
        var existing: [UUID]?
        /// The records an entry names (`absenceLogged`), or the ID of the event log's line it owes (`historyMissing`; `keyCertified`
        /// since 1.18, where the key takes the place of a lost one).
        var records: [UUID]?
        /// The key IDs an entry names, 32 bytes each (`historyMissing`).
        var keys: [Data]?
        /// When, by the phone's clock (`keyLost`, `unsupported`, `absenceLogged`, `historyMissing`, a `keyCertified` that owes a line).
        var at: Date?

        init(kind: EntryKind, key: Data? = nil, statement: Data? = nil, attestation: Data? = nil, assertion: Data? = nil,
             record: UUID? = nil, existing: [UUID]? = nil, records: [UUID]? = nil, keys: [Data]? = nil, at: Date? = nil) {
            self.kind = kind
            self.key = key
            self.statement = statement
            self.attestation = attestation
            self.assertion = assertion
            self.record = record
            self.existing = existing
            self.records = records
            self.keys = keys
            self.at = at
        }
    }

    /// A key a bundle lists: certified in the file after a key statement of its own, with that statement and Apple's
    /// certification.
    struct ListedKey: Equatable, Sendable {
        let key: Data
        let statement: Data
        let attestation: Data
    }

    /// The keys every bundle lists, in the order certified: each key certified after a key statement of its own, with
    /// the latest such statement before its certification (the one it was made with). A key never certified, or
    /// certified with no statement before it, is not listed. The export lists exactly these, and the signer acts on
    /// these alone, so a key whose certification is itself forged is acted on only where
    /// every bundle shows it failing its check.
    static func listedKeys(in entries: [Entry]) -> [ListedKey] {
        var statements: [Data: Data] = [:]
        var listed: [ListedKey] = []
        for entry in entries {
            switch entry.kind {
            case .keyPending:
                if let key = entry.key, let statement = entry.statement { statements[key] = statement }
            case .keyCertified:
                if let key = entry.key, let statement = statements[key], let attestation = entry.attestation,
                   !listed.contains(where: { $0.key == key }) {
                    listed.append(ListedKey(key: key, statement: statement, attestation: attestation))
                }
            case .keyLost, .signature, .unsupported, .absenceLogged, .historyMissing:
                break
            }
        }
        return listed
    }

    let url: URL

    /// Whether this launch's question whether an earlier install's evidence is there has had its answer: the PIN decision
    /// has read the folder, and a recovery it called for has finished (ADR 0113). Until then what is no plain file
    /// stays in the file's place, read as "cannot read now", so the next launch counts it again.
    private static let launchQuestionAnswered = Mutex(false)

    /// Posted as the launch's question gets its answer, once: the signer asks for the first key again then, where the file could not be read before.
    static let launchQuestionWasAnswered = Notification.Name("com.malinois.evidence.launchQuestionWasAnswered")

    /// The launch's question has had its answer.
    static func noteLaunchQuestionAnswered() {
        let isNew = launchQuestionAnswered.withLock { answered in
            defer { answered = true }
            return !answered
        }
        if isNew { NotificationCenter.default.post(name: launchQuestionWasAnswered, object: nil) }
    }

    /// Frees the file's place of what is no plain file, once the launch's question has had its answer: a link is removed, the link itself
    /// and never what it points to; anything else is moved aside with what is in it, as from the log's place
    /// (`EventStore.setAsideURL`). A plain file stays, also one that the lock keeps from being read. True when the place is free again.
    func freeItsPlaceIfAnswered() -> Bool {
        guard Self.launchQuestionAnswered.withLock({ $0 }) else { return false }
        var inPlace = stat()
        guard lstat(url.path, &inPlace) == 0 else { return false }
        switch inPlace.st_mode & S_IFMT {
        case S_IFREG: return false
        case S_IFLNK:
            guard unlink(url.path) == 0 else { return false }
            Log.store.error("Evidence signatures: a link stood in the file's place: removed, the file begins again")
        default:
            guard (try? FileManager.default.moveItem(at: url, to: EventStore.setAsideURL(for: url))) != nil else { return false }
            Log.store.error("Evidence signatures: no plain file stood in the file's place: moved aside, the file begins again")
        }
        return true
    }

    #if DEBUG
    /// A new launch, for tests: the question not answered yet.
    static func resetLaunchQuestionForTesting() { launchQuestionAnswered.withLock { $0 = false } }
    /// Run between finding no file and making one, for tests that put something in its place there.
    nonisolated(unsafe) static var beforeCreateForTesting: (() -> Void)?
    /// Stands in for setting a new or empty file's protection, for tests; nil uses the store's (`EventStore.protects`).
    nonisolated(unsafe) static var protectionForTesting: ((Int32) -> Bool)?
    #endif

    /// The entries, in order; nil when the file exists and cannot be read now (the phone locked, or a fault): nothing may
    /// be written then. A missing file reads as no entries. A line that does not decode (a write a kill cut short, or a
    /// kind no longer written, such as an earlier development build's note of records set aside) is skipped.
    func read() -> [Entry]? {
        let data: Data
        switch Self.opening(url, forWriting: false) {
        case .missing: return []
        case .link, .refused: return nil
        case .plain(let handle, _):
            defer { try? handle.close() }
            guard let read = try? handle.readToEnd() ?? Data() else { return nil }   // an empty file: no entries
            data = read
        }
        var entries: [Entry] = []
        for line in data.split(separator: Self.newline, omittingEmptySubsequences: true) {
            if let entry = try? StoredJSON.decode(Entry.self, from: Data(line)) {
                entries.append(entry)
            } else {
                Log.store.error("Evidence signatures: a line that does not decode was skipped")
            }
        }
        return entries
    }

    /// Whether the file can take a line now: it opens for writing, or there is none yet. The log is written as a new file
    /// each time, which its protection allows while the phone is locked; this one is appended to, which it does not. It
    /// checks the lock, not the space: a line a full disk refuses once App Attest has made its signature, the signer holds
    /// and writes first at its next turn (ADR 0073).
    func canAppend() -> Bool {
        switch Self.opening(url, forWriting: true) {
        case .missing: return true
        case .link, .refused: return false
        case .plain(let handle, _):
            try? handle.close()
            return true
        }
    }

    /// Appends `entry` as one line and syncs it to disk; false when it could not.
    func append(_ entry: Entry) -> Bool {
        guard let line = try? Self.encoded(entry), let (handle, size) = openForAppending() else { return false }
        defer { try? handle.close() }
        // A new file, or an empty one a create left behind, takes the store's protection before its first line.
        if size == 0 && !Self.protects(handle.fileDescriptor) { return false }
        do {
            var bytes = line
            bytes.append(Self.newline)
            // A line a kill cut short has no newline: this one starts a line of its own.
            let end = try handle.seekToEnd()
            if end > 0 {
                try handle.seek(toOffset: end - 1)
                if try handle.read(upToCount: 1) != Data([Self.newline]) { bytes.insert(Self.newline, at: 0) }
                try handle.seekToEnd()
            }
            try handle.write(contentsOf: bytes)
            try handle.synchronize()
            return true
        } catch {
            Log.store.error("Evidence signatures: an append failed: \(Log.ref(error), privacy: .public)")
            return false
        }
    }

    /// The file opened for an append: the plain file there, or one made where there is nothing, exclusively, so anything
    /// put at its name meanwhile makes the create fail and is opened by the same rules. Nil for a link or anything else.
    private func openForAppending() -> (FileHandle, UInt64)? {
        if case .plain(let handle, let size) = Self.opening(url, forWriting: true) { return (handle, size) }
        guard case .missing = Self.opening(url, forWriting: false) else { return nil }
        #if DEBUG
        Self.beforeCreateForTesting?()
        #endif
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        if descriptor >= 0 { return (FileHandle(fileDescriptor: descriptor, closeOnDealloc: true), 0) }
        guard errno == EEXIST, case .plain(let handle, let size) = Self.opening(url, forWriting: true) else { return nil }
        return (handle, size)
    }

    /// Whether the file open at `descriptor` has the store's protection, "complete unless open", given it now if not.
    private static func protects(_ descriptor: Int32) -> Bool {
        #if DEBUG
        if let protectionForTesting { return protectionForTesting(descriptor) }
        #endif
        return EventStore.protects(descriptor)
    }

    /// Rewrites the file without the signatures `drop` picks, at once and whole; false when it could not.
    func dropSignatures(where drop: (Entry) -> Bool) -> Bool {
        guard let entries = read() else { return false }
        let kept = entries.filter { !($0.kind == .signature && drop($0)) }
        guard kept.count != entries.count else { return true }
        var data = Data()
        do {
            for entry in kept {
                data.append(try Self.encoded(entry))
                data.append(Self.newline)
            }
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            return true
        } catch {
            Log.store.error("Evidence signatures: a rewrite failed: \(Log.ref(error), privacy: .public)")
            return false
        }
    }

    private static let newline = UInt8(ascii: "\n")

    private static func encoded(_ entry: Entry) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(entry)
    }
}
