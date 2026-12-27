//
//  EvidenceExporter.swift
//  Malinois
//
//  The export bundle of a signed record (BACKLOG item 90, phase 4; the owner's rulings of 2026-10-31; ADR 0067), built
//  when the owner shares it: the signer signs an export statement, then the bundle takes every signature in the file's
//  order, in full the record's revisions, the status records of its armed session (those that name the same session;
//  for records from before 1.14, by the log's order: ADR 0095), the retention, absence and unkept statements (item
//  188) and the export statement, every
//  other as its hash; the phone's notes; and the attachments the record's latest revision signed, from the files on the
//  phone. iOS zips the folder. A record with no signature of this phone's has no bundle and is shared as before, as is
//  one whose export statement no key can sign (item 187), and one whose attachments or facts are not what its latest
//  revision signed (items 190 and 234).
//

import Foundation

struct EvidenceExporter: Sendable {
    let signer: EvidenceSigner
    /// The folder of the log's photo and clip files.
    let mediaDirectory: URL
    /// Where bundles are built: the app's temporary folder.
    let temporaryDirectory: URL

    #if DEBUG
    /// Test-only: run between the check of the photo and clip files' bytes and their lookup for the bundle, where the
    /// store's storage cleanup can come (item 190's codex-4 on 29d6501).
    nonisolated(unsafe) static var afterTheBytesCheckForTesting: (@Sendable () -> Void)?
    #endif

    init(signer: EvidenceSigner, mediaDirectory: URL, temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.signer = signer
        self.mediaDirectory = mediaDirectory
        self.temporaryDirectory = temporaryDirectory
    }

    /// The bundle of `record`, zipped, in a folder of its own in the temporary folder, ready to share: `log` is the event
    /// log as the app holds it. nil when the record has no signature of this phone's, no key could sign its export
    /// statement (item 187, deepseek-1), the signature file cannot be read now, the record's photos, clips and traces
    /// are not the bytes its latest revision signed, on the phone or as copied (item 190), or its facts are not the ones
    /// that revision signed (item 234: a change not signed yet, or one whose signature failed). The caller removes the
    /// ZIP's folder once the share is done.
    func bundle(of record: Event, log: [Event]) async throws -> URL? {
        let manager = FileManager.default
        let place = try Self.shareFolder(in: temporaryDirectory)
        do {
            guard let folder = try await folder(of: record, log: log, in: place) else {
                try? manager.removeItem(at: place)
                return nil
            }
            let zip = place.appendingPathComponent(folder.lastPathComponent + ".zip")
            try Self.zip(folder, to: zip)
            try manager.removeItem(at: folder)
            return zip
        } catch {
            try? manager.removeItem(at: place)
            throw error
        }
    }

    /// Signs the export statement and writes the bundle's folder into `directory`; nil as for `bundle(of:log:)`, a folder
    /// written whose copies are not the bytes signed left for the caller to remove.
    func folder(of record: Event, log: [Event], in directory: URL) async throws -> URL? {
        // What the bundle shows of the log, named in its export statement (item 182, the owner's "B").
        let showing = Self.watch(around: record, in: log).union([record.id])
        guard let snapshot = await signer.export(of: record.id, showing: showing),
              let made = Self.assembled(of: record, log: log, snapshot: snapshot, mediaDirectory: mediaDirectory) else {
            return nil
        }
        let folder = directory.appendingPathComponent(Self.bundleName(for: record), isDirectory: true)
        try EvidenceBundle.write(made.contents, to: folder)
        // The copies as written are the bytes the latest revision signed (item 190's codex-4 on 29d6501, the owner's "b"):
        // a photo or clip the store replaced after the check and before its copy makes no bundle.
        guard Self.holds(made.contents.attachments, in: folder, asSigned: made.signed) else { return nil }
        return folder
    }

    /// What the bundle of `record` holds, from the signature file's `snapshot` and the log; nil when the record has no
    /// signature in it, or when its attachments or its facts are not the ones its latest revision there signed (items
    /// 190 and 234).
    static func contents(of record: Event, log: [Event], snapshot: EvidenceExportSnapshot,
                         mediaDirectory: URL) -> EvidenceBundle.Contents? {
        assembled(of: record, log: log, snapshot: snapshot, mediaDirectory: mediaDirectory)?.contents
    }

    /// A bundle's contents, with the attachments the record's latest revision signed, which its copies must be.
    private struct Assembled {
        let contents: EvidenceBundle.Contents
        let signed: [EvidenceForm.Attachment]
    }

    /// `contents`, with the attachments the record's latest revision signed.
    private static func assembled(of record: Event, log: [Event], snapshot: EvidenceExportSnapshot,
                                  mediaDirectory: URL) -> Assembled? {
        let watch = watch(around: record, in: log)
        let lastSignature = snapshot.entries.lastIndex { $0.kind == .signature }
        // The keys the signer acts on, by the same rule (item 182, codex-1 on 68bd96b3).
        let keys = EvidenceSignatureFile.listedKeys(in: snapshot.entries).map {
            EvidenceBundle.Key(id: $0.key, statement: $0.statement, attestation: $0.attestation)
        }
        var signatures: [EvidenceBundle.Signature] = []
        var notes: [EvidenceBundle.Note] = []
        var latest: EvidenceForm.Record?
        for (index, entry) in snapshot.entries.enumerated() {
            switch entry.kind {
            case .keyLost:
                if let key = entry.key { notes.append(.keyLost(key: key, at: entry.at.flatMap(EvidenceForm.milliseconds(since1970:)))) }
            case .signature:
                guard let key = entry.key, let statement = entry.statement, let assertion = entry.assertion else { continue }
                var shown = false
                switch try? EvidenceForm.read(statement) {
                case .record(let revision)?:
                    shown = revision.id == record.id || watch.contains(revision.id)
                    if revision.id == record.id { latest = revision }
                case .retention?, .absence?, .unkept?:
                    // What the limit retired, what left the log otherwise (item 182), and the signatures made and not kept,
                    // which a verifier counts only when it reads them (item 188).
                    shown = true
                case .export?:
                    // This export's only: an earlier share's is shown as its hash, like any other record's.
                    shown = snapshot.signedExport && index == lastSignature
                case .key?, nil:
                    break
                }
                signatures.append(EvidenceBundle.Signature(key: key, assertion: assertion, statement: statement, shown: shown))
            case .keyPending, .keyCertified, .unsupported, .absenceLogged, .historyMissing:
                break
            }
        }
        guard let latest else { return nil }
        // Only the bytes the latest revision signed (item 190, deepseek-2): the record as the share holds it, its
        // attachments made as the signer makes them, must be what that revision signed. A change the signer has not
        // signed yet (a thumbnail replaced, a photo attached, a clip the limit removed) makes no bundle, which the
        // phone's own check would read as altered; the record waits for the signer's next pass.
        guard attachmentsAsSigned(of: record, mediaDirectory: mediaDirectory) == latest.attachments else { return nil }
        // And only the facts it signed (item 234's A2, Codex-2 of the third full review): a change to the record that
        // no revision has signed (the owner's mark after the right PIN, a wrong-PIN count, a capture's failure note),
        // whether the signer has not come to it yet or its signature failed, makes no bundle. The ZIP went out with
        // the earlier facts and checked out, and nothing said they were not the event's.
        guard latest.facts == record.evidenceFacts else { return nil }
        #if DEBUG
        afterTheBytesCheckForTesting?()
        #endif
        // Every attachment the latest revision signed, or no bundle (item 190's codex-4 on 29d6501, the owner's "b"): the
        // store's storage cleanup, on its own queue, can remove a file after the check above.
        var attachments: [EvidenceBundle.Attachment] = []
        for signed in latest.attachments {
            guard let found = attachment(named: signed.name, of: record, mediaDirectory: mediaDirectory) else { return nil }
            attachments.append(found)
        }
        let contents = EvidenceBundle.Contents(record: record.id, keys: keys, signatures: signatures, notes: notes,
                                               attachments: attachments)
        return Assembled(contents: contents, signed: latest.attachments)
    }

    /// Whether the attachment files written in `folder` are the bytes `signed` names: one for each, in the order
    /// `assembled` puts them (item 190's codex-4 on 29d6501).
    private static func holds(_ attachments: [EvidenceBundle.Attachment], in folder: URL,
                              asSigned signed: [EvidenceForm.Attachment]) -> Bool {
        Swift.zip(attachments, signed).allSatisfy { written, expected in
            let copy = folder.appendingPathComponent("\(EvidenceBundle.attachmentsFolder)/\(written.file)")
            return (try? EvidenceHash.digest(ofFileAt: copy)) == expected.digest
        }
    }

    /// The status records of the armed session `record` belongs to, in `log`: this phone's own, the record left out; none
    /// when it belongs to no session, or is a status record written after its session's "disarmed" entry. Status records
    /// are the state changes and the interruptions; other incidents are not among them.
    ///
    /// A record made since 1.14 names its armed session, or none (`Event.armedSession`; ADR 0095): the window is the
    /// status records that name the same session, up to the session's "disarmed" entry in the log; a record that names
    /// none, and a status record placed after its session's "disarmed" entry, is shown alone (decision 4). So an entry
    /// written late, one placed by its time and a kind written on either side of a session move no session's bounds
    /// (gpt6.2-astra-e.3, e.4, e.9), and what names a session after its disarm is not shown with it (f.6).
    ///
    /// A record made before names nothing, and the log's order decides, among the records that name nothing (ADR 0093):
    /// the session runs from its arm (or from the record itself, when the limit retired the arm) to its disarm, or else
    /// to the row before the next arm, or before the first entry this phone writes only while no session is live (a
    /// forced restart's session has no disarm; item 243's fable-2), or to the end of the log. A record made after its
    /// session ended (a disarm, or such an entry, between it and the arm before it), or one that is itself such an
    /// entry, is shown alone (gpt6.2-astra-1). A shared disarm ends its own session. In the order things happened on this
    /// phone, the log's own (newest first, as the store orders it; ADR 0069, section 6), never by the records' times,
    /// which the phone's clock sets (item 187, codex-2 on 09d997f).
    static func watch(around record: Event, in log: [Event]) -> Set<UUID> {
        // This phone's own records: another device's arm or disarm is not this phone's session. Nor an entry that stays on this iPhone by
        // its kind (`Event.staysByItsKind`): its signature stands in the bundle as a hash, like any other record's (BACKLOG 290).
        let own = log.filter { !$0.isMirrored && (!$0.staysByItsKind || $0.id == record.id) }
        // The record as the log has it: a caller's copy from before the add has no name.
        guard let record = own.first(where: { $0.id == record.id }) else { return [] }
        if let session = record.armedSession {
            guard session != Event.noArmedSession else { return [] }
            // The session's status entries, oldest first, to its "disarmed" entry: what names the session and was
            // written after that entry is not among them, and such a status entry, shared, comes alone (ADR 0095's
            // decision 4: the next launch's record of an interruption can name a session already disarmed).
            var entries = Array(own.filter { $0.armedSession == session && isStatus($0) }.reversed())
            if let end = entries.firstIndex(where: { $0.stateChange == "disarmed" }) { entries = Array(entries[...end]) }
            if isStatus(record), !entries.contains(where: { $0.id == record.id }) { return [] }
            return Set(entries.filter { $0.id != record.id }.map(\.id))
        }
        // Made before 1.14: the order's rule, among the records that name nothing, oldest first.
        let ordered = Array(own.filter { $0.armedSession == nil }.reversed())
        guard let index = ordered.firstIndex(where: { $0.id == record.id }) else { return [] }
        if writtenOnlyWhileDisarmed(record) { return [] }
        // Back to the session's arm, the record's own when it is one. A disarm, or an entry written only while disarmed,
        // met first: the record was made after its session ended, and is shown alone.
        var start = index
        if record.stateChange != "armed" {
            for earlier in stride(from: index - 1, through: 0, by: -1) {
                let row = ordered[earlier]
                if row.stateChange == "armed" {
                    start = earlier
                    break
                }
                if row.stateChange == "disarmed" || writtenOnlyWhileDisarmed(row) { return [] }
            }
        }
        // On to the session's end: its disarm (the record's own when it is one), or else the row before the next arm, or
        // before an entry written only while disarmed, or the log's end.
        var end = ordered.count - 1
        for later in index..<ordered.count {
            let row = ordered[later]
            if row.stateChange == "disarmed" {
                end = later
                break
            }
            if later > index, row.stateChange == "armed" || writtenOnlyWhileDisarmed(row) {
                end = later - 1
                break
            }
        }
        // The end is never before the record, so never before the start.
        let window = ordered[start...max(start, end)]
        return Set(window.filter { $0.id != record.id && isStatus($0) }.map(\.id))
    }

    /// Whether `event` is a status record: a state change or an interruption.
    private static func isStatus(_ event: Event) -> Bool { event.isStateChange || event.interrupted == true }

    /// Whether `event` is one this phone writes only while no armed session is live, for the order's rule: a status entry
    /// of `Event`'s list, or a countdown's own lapse, an interruption whose cause says so and which has no status kind
    /// (gpt6.2-astra-e.3).
    private static func writtenOnlyWhileDisarmed(_ event: Event) -> Bool {
        if event.interrupted == true {
            return event.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue
        }
        return event.stateChange.map(Event.isWrittenOnlyWhileDisarmed) ?? false
    }

    /// The folders bundles were made in that a share left behind (the app ended with its sheet open), listed at launch
    /// before any share can begin (item 243's gpt6-astra-3): the launch's background task removes only these, so a share
    /// made before that task runs keeps its ZIP. Only a folder named as a bundle's: the prefix, then a UUID as this code
    /// writes one.
    static func leftoverFolders(in temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> [URL] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path) else { return [] }
        return names.filter { name in
            guard name.hasPrefix(folderPrefix) else { return false }
            let identifier = String(name.dropFirst(folderPrefix.count))
            return UUID(uuidString: identifier)?.uuidString == identifier
        }.map { temporaryDirectory.appendingPathComponent($0, isDirectory: true) }
    }

    /// Removes the folders `leftoverFolders` listed.
    static func remove(_ folders: [URL]) {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
    }

    /// Lists the leftover folders and removes them at once: for a folder no share can be using (the tests'; the launch
    /// lists first and removes later).
    static func removeLeftovers(in temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        remove(leftoverFolders(in: temporaryDirectory))
    }

    /// The start of the name of the folder each bundle is made in.
    static let folderPrefix = "MalinoisExport-"

    #if DEBUG
    /// Stands in for the write of a share's file protection in tests (item 252, mythos5.2's D): the Simulator keeps no
    /// Data Protection, so a test records each folder and ZIP the protection is applied to, or refuses one.
    nonisolated(unsafe) static var shareProtectionForTesting: ((URL) throws -> Void)?
    #endif

    /// A share's folder of its own in `temporaryDirectory`, named so that a launch clears one a share left behind
    /// (`leftoverFolders`), with the evidence's own protection before anything is written in it (item 252, mythos5.2's
    /// D): the temporary folder's default class left a ZIP the app ended with its sheet open readable while the phone
    /// was locked, where the evidence it copies is not. Share of a set-aside log makes its folder here too.
    static func shareFolder(in temporaryDirectory: URL) throws -> URL {
        let place = temporaryDirectory.appendingPathComponent(folderPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        do {
            try protectForSharing(place)
        } catch {
            try? FileManager.default.removeItem(at: place)
            throw error
        }
        return place
    }

    /// Gives `url` the evidence's own protection, "complete unless open" (item 252): a share's folder while it is empty,
    /// so that new files in it take its class, and the ZIP's place while it is empty, before its bytes are copied in. A
    /// protection that cannot be applied throws, and the share goes on without its ZIP, as when one cannot be made.
    static func protectForSharing(_ url: URL) throws {
        #if DEBUG
        if let stand = shareProtectionForTesting { return try stand(url) }
        #endif
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: url.path)
    }

    /// The bundle's name: "Malinois evidence", then the record's date and time on the phone's clock.
    static func bundleName(for record: Event) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return "Malinois evidence \(formatter.string(from: record.startDate))"
    }

    // MARK: - Helpers

    /// An attachment the latest revision signed, from the record as the phone holds it now: a photo or clip from its file
    /// (while it is still a plain file in the media folder), the thumbnail, a trace's bytes.
    private static func attachment(named name: String, of record: Event, mediaDirectory: URL) -> EvidenceBundle.Attachment? {
        switch name {
        case "primary": return mediaFile(record.mediaFilename, as: name, in: mediaDirectory)
        case "secondary": return mediaFile(record.secondaryMediaFilename, as: name, in: mediaDirectory)
        case "visionReference": return mediaFile(record.visionReferenceFilename, as: name, in: mediaDirectory)   // item 239
        case "thumbnail": return record.thumbnailData.map { EvidenceBundle.Attachment(name: name, file: "thumbnail.jpg", source: .bytes($0)) }
        case "motionTrace": return trace(record.motionTrace, as: name)
        case "audioTrace": return trace(record.audioTrace, as: name)
        case "visionTrace": return trace(record.visionTrace ?? [], as: name)
        default: return nil
        }
    }

    /// The record's attachments as the signer would sign them now (`Event.evidenceAttachments`): its photo and clip files'
    /// and its Vision reference still's digests (item 239), read by the signer's rule, a plain file in the media folder
    /// or none; nil when one is there and is not a plain file, or cannot be read (item 190, deepseek-2).
    private static func attachmentsAsSigned(of record: Event, mediaDirectory: URL) -> [EvidenceForm.Attachment]? {
        var digests: [EvidenceForm.Digest?] = []
        for filename in [record.mediaFilename, record.secondaryMediaFilename, record.visionReferenceFilename] {
            guard let filename, let url = EvidenceSigner.mediaFile(named: filename, in: mediaDirectory),
                  let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType else {
                digests.append(nil)
                continue
            }
            guard type == .typeRegular, let digest = try? EvidenceHash.digest(ofFileAt: url) else { return nil }
            digests.append(digest)
        }
        return record.evidenceAttachments(primary: digests[0], secondary: digests[1], visionReference: digests[2])
    }

    /// A photo or clip as the bundle holds it: named for its attachment, with its file's extension when that is a plain one.
    private static func mediaFile(_ filename: String?, as name: String, in directory: URL) -> EvidenceBundle.Attachment? {
        guard let filename, let url = EvidenceSigner.mediaFile(named: filename, in: directory),
              (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeRegular else {
            return nil
        }
        let withExtension = "\(name).\((filename as NSString).pathExtension)"
        let file = EvidenceBundle.isPlainFileName(withExtension, of: name) ? withExtension : name
        return EvidenceBundle.Attachment(name: name, file: file, source: .file(url))
    }

    private static func trace(_ samples: [Double], as name: String) -> EvidenceBundle.Attachment {
        EvidenceBundle.Attachment(name: name, file: "\(name).bin", source: .bytes(EvidenceForm.traceBytes(samples)))
    }

    /// Zips `folder` into `destination` as iOS does for uploading: the folder itself, in a standard ZIP. The ZIP's place
    /// is made first, empty, and given the evidence's protection (`protectForSharing`); the bytes of the ZIP iOS makes
    /// are then copied into it (item 252's round f, gpt6.2-astra-e.7). It was copied whole and protected after: a copy
    /// has its source's class until it is changed, and a stop between the two left it so until the next launch. Share
    /// of a set-aside log zips its folder the same way (item 122).
    static func zip(_ folder: URL, to destination: URL) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try protectForSharing(destination)
        var coordination: NSError?
        var copying: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordination) { zipped in
            // The ZIP iOS makes lasts only while this runs.
            do {
                try copyBytes(of: zipped, into: destination)
            } catch {
                copying = error
            }
        }
        if let coordination { throw coordination }
        if let copying { throw copying }
    }

    /// Copies a file's bytes into a file that is already there, which stays under its own protection.
    static func copyBytes(of source: URL, into destination: URL) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty { try output.write(contentsOf: chunk) }
    }
}
