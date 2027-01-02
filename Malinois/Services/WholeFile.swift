//
//  WholeFile.swift
//  Malinois
//
//  A file saved whole: written beside its place, pushed through to the storage, and only then moved there. Wherever Malinois or the iPhone is
//  stopped, the place has the file as it was or as it is to be, and never a part of one. The same for its going and for a new name, each on the
//  storage before the caller goes on (ADR 0139).
//

import Foundation
import OSLog

enum WholeFile {
    /// iOS's protection for a file, by the number `fcntl` has for it.
    enum Protection: Int32, Sendable {
        /// "Complete unless open": a locked iPhone can make such a file, and can't open it again.
        case unlessOpen = 2
        /// "Until first unlock": from the first unlock after a restart on it can always be read.
        case untilFirstUnlock = 3
    }

    /// The steps of a save, in their order. A test is asked before each, and one that it refuses fails as the iPhone's own refusal would.
    enum Step: CaseIterable, Sendable { case create, write, flush, move, flushTheFolder, flushAgain }

    /// Saves `data` at `url`, in a folder that is there. A throw leaves the old file as it was, and nothing beside it.
    /// - Returns: whether the file was pushed through once more after its move, by the descriptor that wrote it, which a locked iPhone allows. If not, the file is there, and
    ///   a power cut may still bring the old one back.
    @discardableResult
    nonisolated static func save(_ data: Data, at url: URL, protection: Protection, before step: (Step) throws -> Void = { _ in }) throws -> Bool {
        let folder = url.deletingLastPathComponent(), staging = try freeName(beside: url)
        try step(.create)
        // Written through the descriptor that made it: a locked iPhone refuses to open such a file a second time.
        let descriptor = open(staging.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw failure() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        defer { try? handle.close() }
        do {
            guard protects(descriptor, with: protection) else { throw failure() }
            try step(.write)
            try handle.write(contentsOf: data)
            try step(.flush)
            guard fcntl(descriptor, F_FULLFSYNC) != -1 else { throw failure() }
            try step(.move)
            guard rename(staging.path, url.path) == 0 else { throw failure() }
        } catch {
            unlink(staging.path)
            throw error
        }
        _ = flush(folder, before: step)
        return (try? step(.flushAgain)) != nil && fcntl(descriptor, F_FULLFSYNC) != -1
    }

    /// Gives the file at `url` the name `new` beside it, in place of whatever plain file or link has that name. It needs no room for the file's
    /// content.
    @discardableResult
    nonisolated static func move(_ url: URL, to new: URL, before step: (Step) throws -> Void = { _ in }) throws -> Bool {
        try step(.move)
        guard rename(url.path, new.path) == 0 else { throw failure() }
        return flush(new.deletingLastPathComponent(), before: step)
    }

    /// Takes away what is at `url`: a file, a link itself and never what it leads to, or a folder with what is in it. Nothing there is no failure.
    /// - Returns: whether its going is on the storage too.
    @discardableResult
    nonisolated static func remove(_ url: URL, before step: (Step) throws -> Void = { _ in }) throws -> Bool {
        try step(.move)
        if unlink(url.path) != 0 {
            let refusal = errno
            if refusal == ENOENT { return true }
            guard case .notAPlainFile = ProtectedFile.look(at: url) else { throw failure(refusal) }
            try FileManager.default.removeItem(at: url)
        }
        return flush(url.deletingLastPathComponent(), before: step)
    }

    /// One fixed name beside the file, cleared of what a stop left there, so that nothing piles up. A folder with that name, which only an edited
    /// backup brings, doesn't stop the saves: a name of its own then.
    nonisolated private static func freeName(beside url: URL) throws -> URL {
        let folder = url.deletingLastPathComponent()
        let fixed = folder.appendingPathComponent("." + url.lastPathComponent + ".new")
        if unlink(fixed.path) == 0 || errno == ENOENT { return fixed }
        return folder.appendingPathComponent("." + url.lastPathComponent + "." + UUID().uuidString + ".new")
    }

    /// Pushes a folder's names through to the storage: without it a power cut can take a move back, though the file itself was flushed.
    nonisolated private static func flush(_ folder: URL, before step: (Step) throws -> Void) -> Bool {
        guard (try? step(.flushTheFolder)) != nil else { return false }
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        if fcntl(descriptor, F_FULLFSYNC) != -1 { return true }
        let refusal = errno
        Log.store.error("A folder's full sync failed (errno \(refusal, privacy: .public)): the change survives a close, perhaps not a power cut")
        return false
    }

    /// A file that has the protection already, from its folder, is left as it is: a locked iPhone refuses any change of it, even to the same.
    nonisolated private static func protects(_ descriptor: Int32, with protection: Protection) -> Bool {
        #if targetEnvironment(simulator)
        return true   // the Simulator keeps none: one set there seals the file with the Mac's own screen lock
        #else
        return fcntl(descriptor, F_GETPROTECTIONCLASS) == protection.rawValue
            || fcntl(descriptor, F_SETPROTECTIONCLASS, protection.rawValue) != -1
        #endif
    }

    nonisolated private static func failure(_ number: Int32 = errno) -> POSIXError { POSIXError(POSIXErrorCode(rawValue: number) ?? .EIO) }
}
