//
//  EventStore+TestSwitches.swift
//  Malinois
//
//  What only tests and Debug builds use of the event store: a made-up backlog for the device checks, and the switches with which a
//  test makes a save fail or a file stay sealed. All of it is compiled out of Release. Apart from EventStore.swift, which sits at
//  the lint size limit.
//

import CryptoKit
import Foundation

#if DEBUG
// MARK: - A seeded backlog for the device checks of the sweep (Debug builds only)

extension EventStore {
    /// Debug-only, pure (unit-tested): the backlog a long stretch in
    /// Airplane Mode leaves behind — arm/disarm audit records that never
    /// reached iCloud, alternating from "armed", one second apart, oldest first, the newest dated
    /// `endingAt`. First-hand records, not mirrors, so the pending sweep uploads them.
    nonisolated static func seededBacklog(count: Int, endingAt end: Date) -> [Event] {
        guard count > 0 else { return [] }
        return (0..<count).map { i in
            let at = end.addingTimeInterval(Double(i - (count - 1)))
            return Event(startDate: at, endDate: at, triggeredSensors: [],
                         cloudSyncState: .localOnly,
                         stateChange: i.isMultiple(of: 2) ? "armed" : "disarmed")
        }
    }

    /// Pure (unit-tested): how many seeded status records fit in the status pool. Free
    /// status slots first, then `mirrored` copies counted in the same pool; neither owned status history nor
    /// any incident is displaced for debug data. Since ADR 0088 the seed passes no copies: other devices' status
    /// entries have a pool of their own.
    nonisolated static func seedRoom(requested: Int, current: Int, cap: Int, mirrored: Int) -> Int {
        max(0, min(requested, cap - current + max(0, mirrored)))
    }

    /// Debug-only: adds up to `count` seeded records and returns how many were added and how many
    /// mirrored copies the log dropped to make room. Oldest first, so the log stays newest-first.
    /// Starts no upload: the natural triggers do that (a reconnect, the foreground, opening the
    /// Event Log), and those are what the legs exercise.
    /// Since ADR 0088 other devices' status entries have a budget of their own: the seed fills this
    /// phone's own status budget only, and no copy gives way to it.
    @discardableResult
    func seedUnsyncedBacklogForTesting(count: Int, now: Date = Date()) -> (added: Int, droppedCopies: Int) {
        let audits = events.filter(RecordRules.isAnEntry)
        let copiesBefore = audits.lazy.filter(\.isMirrored).count
        let room = Self.seedRoom(requested: count, current: audits.count - copiesBefore, cap: Self.maxAuditEvents,
                                 mirrored: 0)
        for event in Self.seededBacklog(count: room, endingAt: now) { add(event) }
        let copiesAfter = events.lazy.filter {
            RecordRules.isAnEntry($0) && $0.isMirrored
        }.count
        return (room, copiesBefore - copiesAfter)
    }
}
#endif

#if DEBUG
// MARK: - A store's test switches

/// The fields of a store's test switches (`EventStore.SwitchesForTesting`), all off at first.
private struct SwitchesForTestingState {
    var logSaveFails = false
    var fullSyncFails = false
    var journalIsLeftAlone = false
    var sealed = false
    var killBeforeReplacing = false
    var clipProtectionRefused = false
    var stagedCopy: ((URL) -> Void)?
    var pendingClipsFolder: URL?
    var setAsideDeleteBegins: ((URL) -> Void)?
    var limitRemovalsKey: (@Sendable (Bool) -> SymmetricKey?)?
    var journalOpenFails = false
    var journalTailLookFails = false
    var journalRewriteFails = false
    var reportsOwedSetAsideFails = false
    var afterTheLogIsRead: (@MainActor () -> Void)?
    var checkpointObserver: (@Sendable (URL, [Event], Data) -> Void)?
    var writeDelay: TimeInterval = 0
    var logSaveBegins: (@Sendable () -> Void)?
    var saveStep: (@Sendable (String, WholeFile.Step) throws -> Void)?
}

extension EventStore {
    /// The app has one store, whose file queue saves one file after another. A test that opens a second store on the same folder has two queues, and `WholeFile` has one
    /// fixed name beside a file: two saves at once would take away what the other has written there, and one of them would fail.
    nonisolated static let oneSaveAtATimeForTesting = NSLock()

    /// The switches a test sets for one store: given to the store when it is built
    /// and held by it for its life, so that no test's switch reaches another test's store and no test leaves a static
    /// behind to reset (a teardown resetting a static while a store's queued write still read it stopped 1.8.2's, 1.10's
    /// and 1.14's candidates under ThreadSanitizer). The store's queued work reads them on its file queue while a test
    /// changes them on the main thread, so every field is read and set under one lock; a callback is copied under the
    /// lock and called once it is let go, so one that waits, or one that reads another switch, cannot hold it. Every
    /// switch is off until a test sets it. Compiled out of Release, so no shipped path can consult it. Unchecked for the
    /// compiler in this one place: the lock is what makes its uses one at a time.
    final class SwitchesForTesting: @unchecked Sendable {
        private let lock = NSLock()
        private var state = SwitchesForTestingState()

        private func read<Value>(_ field: KeyPath<SwitchesForTestingState, Value>) -> Value {
            lock.withLock { state[keyPath: field] }
        }

        private func write<Value>(_ field: WritableKeyPath<SwitchesForTestingState, Value>, _ value: Value) {
            lock.withLock { state[keyPath: field] = value }
        }

        /// Every save of the log fails, as a disk refusing it would. Read on the file
        /// queue as each write runs.
        var logSaveFails: Bool {
            get { read(\.logSaveFails) }
            set { write(\.logSaveFails, newValue) }
        }
        /// No checkpoint tidies the journal up, whatever the saves before have put in the log: for a test that needs the file to stay where it is.
        var journalIsLeftAlone: Bool {
            get { read(\.journalIsLeftAlone) }
            set { write(\.journalIsLeftAlone, newValue) }
        }
        /// The push of each saved file in its place fails (`WholeFile.Step.flushAgain`), as a disk refusing it would.
        var fullSyncFails: Bool {
            get { read(\.fullSyncFails) }
            set { write(\.fullSyncFails, newValue) }
        }
        /// Stands in for a phone locked past its grace period, which the Simulator
        /// does not enforce: a file of the store's under "complete unless open" cannot be reopened by its path.
        var sealed: Bool {
            get { read(\.sealed) }
            set { write(\.sealed, newValue) }
        }
        /// The writer stops before renaming a file that replaces one, leaving its temporary file, as a kill there would.
        var killBeforeReplacing: Bool {
            get { read(\.killBeforeReplacing) }
            set { write(\.killBeforeReplacing, newValue) }
        }
        /// iOS refuses to raise a waiting clip to the store's protection, or a downloaded one.
        var clipProtectionRefused: Bool {
            get { read(\.clipProtectionRefused) }
            set { write(\.clipProtectionRefused, newValue) }
        }
        /// Called on the file queue with the whole file that a save is about to put into its place, a photo's staged copy or the waiting clip,
        /// before its size is checked against the record: a test shortens it there, as a short write would.
        var stagedCopy: ((URL) -> Void)? {
            get { read(\.stagedCopy) }
            set { write(\.stagedCopy, newValue) }
        }
        /// Where the camera's clips wait, in place of `CameraController.pendingClipsFolder`.
        var pendingClipsFolder: URL? {
            get { read(\.pendingClipsFolder) }
            set { write(\.pendingClipsFolder, newValue) }
        }
        /// Called on the file queue with the store's folder as a set-aside log's delete begins there: a
        /// test reads the Deletes' notes as they are on disk then.
        var setAsideDeleteBegins: ((URL) -> Void)? {
            get { read(\.setAsideDeleteBegins) }
            set { write(\.setAsideDeleteBegins, newValue) }
        }
        /// A test's key for the limit's removals' check, in place of the keychain's; its nil answer
        /// means no key, as the keychain's does.
        var limitRemovalsKey: (@Sendable (Bool) -> SymmetricKey?)? {
            get { read(\.limitRemovalsKey) }
            set { write(\.limitRemovalsKey, newValue) }
        }
        /// The journal's open for an append fails, as a refused open would.
        var journalOpenFails: Bool {
            get { read(\.journalOpenFails) }
            set { write(\.journalOpenFails, newValue) }
        }
        /// The append's look at the journal's last byte fails, as a read that fails would.
        var journalTailLookFails: Bool {
            get { read(\.journalTailLookFails) }
            set { write(\.journalTailLookFails, newValue) }
        }
        /// The journal written again cannot be written, as on a full phone.
        var journalRewriteFails: Bool {
            get { read(\.journalRewriteFails) }
            set { write(\.journalRewriteFails, newValue) }
        }
        /// An unreadable file of reports owed cannot be set aside either, so it is frozen.
        var reportsOwedSetAsideFails: Bool {
            get { read(\.reportsOwedSetAsideFails) }
            set { write(\.reportsOwedSetAsideFails, newValue) }
        }
        /// Called in the moment after the reading has read the log, at the launch and at the unlock's reload: a test seals
        /// a file read with the log there, as the keys going in that moment would.
        var afterTheLogIsRead: (@MainActor () -> Void)? {
            get { read(\.afterTheLogIsRead) }
            set { write(\.afterTheLogIsRead, newValue) }
        }
        /// Observes every snapshot the store writes, on the file queue, after the write and its attachment checkpoint:
        /// the store's folder, the snapshot and the bytes on disk. Read on the main actor when a write is
        /// queued and handed to that write, so a write calls the observer set when it was queued.
        var checkpointObserver: (@Sendable (URL, [Event], Data) -> Void)? {
            get { read(\.checkpointObserver) }
            set { write(\.checkpointObserver, newValue) }
        }
        /// Each queued log write first waits this long on the file queue, as a slow disk would. Read
        /// when the write is queued, as the observer is.
        var writeDelay: TimeInterval {
            get { read(\.writeDelay) }
            set { write(\.writeDelay, newValue) }
        }
        /// Called on the file queue as each save of the log begins, whatever comes of it: a test counts the tries.
        var logSaveBegins: (@Sendable () -> Void)? {
            get { read(\.logSaveBegins) }
            set { write(\.logSaveBegins, newValue) }
        }
        /// Asked on the file queue before each step of a save of the log, and of the two files that are saved before it, with the file's name: a step that a
        /// test refuses fails as the iPhone's own refusal would, and a copy of the folder made there is what a stop leaves.
        var saveStep: (@Sendable (String, WholeFile.Step) throws -> Void)? {
            get { read(\.saveStep) }
            set { write(\.saveStep, newValue) }
        }
    }
}
#endif
