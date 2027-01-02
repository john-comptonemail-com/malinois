//
//  ProtectedFile.swift
//  Malinois
//
//  How the app looks at and reads a file it stores under Data Protection, and how it waits for the unlock (ADR 0090, from
//  ADR 0016's rule): a link is never followed, and a plain file whose bytes cannot be read is sealed while UIKit says the
//  phone is locked, broken once it says unlocked. The event log's store reads every file of its launch this way, and the
//  settings their canary.
//

import Foundation
import UIKit

enum ProtectedFile {
    /// What a look at a path found, by its own attributes, a link's never followed.
    enum Looked: Sendable {
        /// A plain file.
        case plainFile
        /// Something else: a folder, a link.
        case notAPlainFile
        /// Nothing under that name.
        case nothing
        /// The look itself failed (the folder it is in cannot be searched, say): what is there is not known.
        case notKnown
    }

    /// What is at `url`, a link's own attributes read, never its file's: three ways of not being a plain file told apart.
    /// Nothing under a name is not a link whose file cannot be reached
    /// (`fileExists` follows a link, and answers no when it cannot get there), and a look that failed is neither.
    nonisolated static func look(at url: URL) -> Looked {
        do {
            let type = try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
            return type == .typeRegular ? .plainFile : .notAPlainFile
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .nothing
        } catch {
            return .notKnown
        }
    }

    /// What a look and a read of a file found, before UIKit is asked.
    enum Found: Equatable, Sendable {
        /// Nothing under the name.
        case nothing
        /// A plain file, read.
        case bytes(Data)
        /// A plain file, or one that could not be looked at, whose bytes could not be read.
        case readFailed
        /// A folder or a link in the file's place: never followed, never read.
        case notAPlainFile
    }

    /// Looks at `url` without following a link, then reads a plain file. UIKit is not asked: the settings take any read
    /// that failed for a canary that cannot be read, and judge it at a notice (ADR 0055).
    nonisolated static func find(_ url: URL) -> Found {
        switch look(at: url) {
        case .nothing: return .nothing
        case .notAPlainFile: return .notAPlainFile
        case .plainFile, .notKnown:
            guard let data = try? Data(contentsOf: url) else { return .readFailed }
            return .bytes(data)
        }
    }

    /// What the reading takes a file for (ADR 0090's decision 3).
    enum Reading: Equatable, Sendable {
        /// Nothing under the name.
        case nothing
        /// A plain file, read.
        case bytes(Data)
        /// A plain file whose bytes cannot be read while UIKit says the phone is locked: the reading waits for the unlock,
        /// and nothing is set aside, removed or written over.
        case sealed
        /// A plain file whose bytes cannot be read while UIKit says the phone is unlocked: broken, not sealed.
        case unreadable
        /// A folder or a link in the file's place, whatever the lock state: nothing sealed is either.
        case notAPlainFile
    }

    /// `find`, with UIKit asked only when a read failed (ADR 0016's rule): sealed while it says locked, unreadable once
    /// it says unlocked. UIKit's "locked" inside `MalinoisApp.init` reads an unlocked phone as locked, which only defers.
    /// One that failed is read once more where UIKit says unlocked, and UIKit asked again if that fails too: the phone can be
    /// unlocked between the read and the question, and a whole file would then be taken for broken.
    @MainActor static func read(_ url: URL, protectedDataAvailable: @MainActor () -> Bool) -> Reading {
        if let reading = settled(find(url)) { return reading }
        guard protectedDataAvailable() else { return .sealed }
        if let reading = settled(find(url)) { return reading }
        return protectedDataAvailable() ? .unreadable : .sealed
    }

    /// What `found` is where the lock has no part in it; nil for a read that failed.
    nonisolated private static func settled(_ found: Found) -> Reading? {
        switch found {
        case .nothing: return .nothing
        case .bytes(let data): return .bytes(data)
        case .notAPlainFile: return .notAPlainFile
        case .readFailed: return nil
        }
    }
}

/// The wait for the unlock (ADR 0016's two signals; ADR 0090): the unlock notice or the app becoming active, whichever
/// comes first, ends it and runs its work, once; work that finds a file still sealed begins it again. Shared by the event
/// log's store and the settings.
@MainActor final class UnlockWait {
    private var observers: [NSObjectProtocol] = []
    private var work: (@MainActor () -> Void)?

    /// Whether it is waiting.
    var isWaiting: Bool { work != nil }

    /// Waits for the first of the two notices, then runs `work` once. Begun again while waiting, it changes nothing.
    func begin(_ work: @escaping @MainActor () -> Void) {
        guard self.work == nil else { return }
        self.work = work
        let center = NotificationCenter.default
        observers = [UIApplication.protectedDataDidBecomeAvailableNotification,
                     UIApplication.didBecomeActiveNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.end() }
            }
        }
    }

    /// Ends the wait without running its work: what it waited for was settled another way.
    func cancel() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        work = nil
    }

    private func end() {
        guard let work else { return }   // the other notice ended it already
        cancel()
        work()
    }
}
