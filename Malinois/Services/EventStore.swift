//
//  EventStore.swift
//  Malinois
//
//  The local, offline-first record of tamper events. Metadata is persisted as a
//  single JSON file; full-resolution media lives as individual files alongside.
//  This is the fallback that guarantees evidence exists even with no network.
//

import Foundation
import OSLog
import Combine
import CryptoKit
import UIKit

@MainActor
final class EventStore: ObservableObject {

    @Published private(set) var events: [Event] = []

    /// Where the reading of the log stands (ADR 0090): one value in place of five flags, changed only by the reading's own
    /// steps (`load`, `setAside`, the unlock's reload). The store's guards ask it through `acceptsWrites`, `hasReadTheLog`
    /// and `isWaitingForUnlock`.
    enum LogReading: Equatable, Sendable {
        /// Nothing at the log's place, and nothing else the launch reads is sealed: a first launch, or a log set aside at
        /// an earlier launch with nothing written since. The records in memory are the log's.
        case noLog
        /// This launch, or the unlock's reload, read the log and decoded it: the in-memory log is the truth about the disk.
        case read
        /// A file the launch reads could not be read while UIKit said the phone was locked, NOT because it is damaged: a
        /// silent push can launch the app before the unlock, and setting the still-encrypted, healthy log aside would
        /// strand real evidence (V-01). Nothing is written, and the reading runs again at the unlock notice or the app
        /// becoming active, whichever comes first (item 86 and its review, ADR 0016); with no log too, since the store's
        /// other files are sealed as the log would be (item 242's A11).
        case waitingForUnlock
        /// The log could not be read on an unlocked phone, did not decode, or was not a plain file, and was moved aside as
        /// a timestamped backup; a fresh log started (F-11; item 73, review 2 R2.2). `listed` is false for a folder or a
        /// link, which the list of set-aside logs does not show (it takes plain files only since 1.12, item 218) and Home
        /// names at that launch (item 224's point 1, ADR 0085). What was moved stays where it was moved, and stops the
        /// media sweep and the limits' removals, as item 218 decided.
        case setAside(listed: Bool)
        /// The log could not be read, and could not be moved aside either: nothing is written, so the un-backed-up file is
        /// never written over, and Home says so (R-05).
        case frozen
    }

    /// Where the reading of the log stands (ADR 0090).
    @Published private(set) var reading: LogReading = .noLog

    /// The log could be neither read nor moved aside (`frozen`): Home's red line (R-05).
    var loadFailed: Bool { reading == .frozen }

    /// The log was set aside and a fresh one started (`setAside`; item 73, review 2 R2.2).
    var logWasQuarantined: Bool {
        if case .setAside = reading { return true }
        return false
    }

    /// What was set aside is not a log the list shows (`setAside(listed: false)`): Home says so at that launch, in 1.11's
    /// words (item 224's point 1).
    var setAsideNotListed: Bool { reading == .setAside(listed: false) }

    /// Whether the in-memory log is this launch's reading of the log on disk (`read`): the one state in which a record
    /// missing from it is provably not on disk either. Item 52's follow-up 2 adds the log's own arm records to the
    /// heartbeat's list of watches only then, before count migration can remove arm rows; a log still locked after a
    /// restart, or one started fresh, reads as empty. Item 90's signer reads it at each write: a signed record missing from
    /// a log this launch did not read left with that log, and was not retired by the limit. The launch's media sweep runs
    /// only then.
    var hasReadTheLog: Bool { reading == .read }

    /// Whether the reading waits for the unlock (`waitingForUnlock`). The seen mark and the reports owed's load wait while
    /// it does, and run on a frozen log; the unlock's reload runs only while it does.
    var isWaitingForUnlock: Bool { reading == .waitingForUnlock }

    /// True while a deferred load reads the log at unlock (item 57, the 1.6 review's finding 1):
    /// what appears in `events` meanwhile is history from disk, not news, so the watch relay sends
    /// nothing for it. A moment within the reload, not a state the reading rests in (ADR 0090).
    private(set) var isReadingHistory = false

    /// The records this phone made itself (`add`) while the reading waited, until a reload ends with the reading settled
    /// (ADR 0091). At the unlock their copies in memory, which have every change made since, take the place of their saved
    /// rows, in the journal and in a log that a reload which waited again part-way through had written; and a wait that
    /// begins part-way through a reload leaves them in memory as they are. A copy from iCloud is never one of them.
    private var madeWhileWaiting: Set<UUID> = []

    /// The records a re-upload asked while the reading waited reached (iCloud's encrypted-data reset; the owner's "2a"):
    /// at the end of a reload that settles, the others are re-queued once (`requeueWhatTheReadingOwes`). Nil when none is
    /// owed.
    private var requeueOwedAfterTheReading: Set<UUID>?

    /// Hears how many records a re-upload asked while the reading waited re-queued once the reading had read the log; the
    /// cloud coordinator's notice counts them with the rest. The sweep that sends them is the one `onTheWaitEnded` asks.
    var onRequeuedAfterTheReading: ((Int) -> Void)?

    /// Hears that a reload ended the reading's wait for the unlock (the log read, set aside or frozen), after any
    /// re-queue a reset found meanwhile owed: the launch's sweep ran while the log could not be read and saw none of its
    /// records, and the unlock brings no trigger of its own, so the cloud coordinator asks for a sweep when anything is
    /// waiting to go up (GPT-6-d2.1).
    var onTheWaitEnded: (() -> Void)?

    /// True after a RUNTIME persist failure (disk full, I/O error) until the next successful
    /// write (F6): "written to disk" is an async dispatch, and a failed write used to be
    /// log-only — the owner saw events in the UI that were never durably stored. Surfaced on
    /// Home beside `loadFailed`.
    @Published private(set) var persistDegraded = false
    /// The event logs set aside because they could not be read as a whole (item 122), newest first: listed after each load
    /// (at launch, and after the unlock when the launch could not read the log), once it has set one aside, and kept until
    /// the owner deletes one. Home says so while any is kept; the Event Log lists them at its top.
    @Published private(set) var setAsideLogs: [SetAsideLog] = []
    /// What Deletes of set-aside logs left to tell the owner (item 227's DS-5), each kind once, in the order they
    /// happened: a Delete that deleted nothing, and one that removed its log and may have left the log's photos and
    /// clips. The Event Log, where Delete's screen leaves for, shows each until the owner dismisses it there
    /// (`setAsideDeletionWasTold`). A whole delete adds nothing and takes nothing away. Kept in memory only.
    @Published private(set) var setAsideDeletionsToTell: [SetAsideLogDeletion] = []
    /// The notes of set-aside logs' Deletes whose status entries are not yet written, as written beside the log (item
    /// 235's A11; `SetAsideDeleteOwed`).
    private var setAsideDeletesOwed: [SetAsideDeleteOwed] = []
    /// The entries a load found owed, by Deletes a launch before was stopped in, until the engine listens.
    private var setAsideDeleteEntriesOwed: [SetAsideDeleteOwed] = []
    /// Writes the entry a Delete's note owes (the engine's), handed each one found at launch or at the unlock's reload,
    /// a turn of the main actor later, and once it is set.
    var onSetAsideDeleteOwed: ((SetAsideDeleteOwed) -> Void)? {
        didSet { handOverSetAsideDeletesOwed() }
    }
    /// A birth-journal append or full sync failed, so the crash-durability promise does not
    /// hold for recent events (item 73, review 1 R6). The full log write still lands them.
    @Published private(set) var journalDegraded = false
    /// The journal could not be read in full: at a launch the file could not be read while UIKit said the phone was
    /// unlocked, or was not a plain file; or a line that ended did not decode, an empty one included, as a launch read it
    /// or as the checkpoint was about to drop it (item 252's rounds e and f). So a record only the journal named may be
    /// missing from the log. Home says so (item 224's point 12; ADR 0090's decision 5), at every start, until the Event Log
    /// has been opened after Home could show it (full-180): the log has no entry of it, and for one run alone a start that
    /// nobody saw, a silent push's, used it up. The journal itself is never written over: the append does not write over one
    /// it cannot open, nor the checkpoint one it cannot read.
    @Published private(set) var journalNotReadInFull = UserDefaults.standard.bool(forKey: EventStore.journalDamageUnseenKey)
    private static let journalDamageUnseenKey = "com.malinois.recovery.journalDamageUnseen"
    /// A log was set aside, and the Event Log has not been opened since, at this start or an earlier one: nobody may have read what stood in it, so Home asks
    /// for the log to be read and calls no night a quiet one (`stateForHome`; ADR 0125). `reading` says it of this launch alone.
    @Published private(set) var aLogSetAsideIsUnread = UserDefaults.standard.bool(forKey: EventStore.logSetAsideUnreadKey)
    private static let logSetAsideUnreadKey = "com.malinois.recovery.logSetAsideUnread"
    /// Home could be read while it said so (`homeCouldBeRead`): the next opening of the log takes the line away.
    private var homeCouldShowTheJournalsDamage = false
    /// The damaged lines Home was told of that are still in the journal: the checkpoint that drops them has nothing new to say.
    private var journalDamageSaid: Set<Data> = []
    /// ioQueue-confined mirror, so the main-actor hop happens only on state CHANGES. Held to the queue by its type, as
    /// the four like it are (`QueueConfined`, item 220's defect 2): each was a field marked unsafe, kept to the queue
    /// by its comment alone.
    nonisolated private let persistFailedOnQueue = QueueConfined(false, onQueueLabelled: EventStore.ioQueueLabel)
    /// Media a limit dropped while the log write before its deletion had failed: deleted after the next write that
    /// succeeds, those that log no longer names (item 165's A1). `ioQueue`-confined, as `persistFailedOnQueue`.
    nonisolated private let mediaOwedDeletion = QueueConfined(Set<String>(), onQueueLabelled: EventStore.ioQueueLabel)
    /// The wait for the unlock while the reading waits (ADR 0016's two signals; ADR 0090).
    private let unlockWait = UnlockWait()

    /// Whether the device's protected data can be read now: UIKit's answer, injected so a test can
    /// answer the way UIKit does while the app is still being built (item 86; the engine has the
    /// same seam).
    private let protectedDataAvailable: @MainActor () -> Bool

    /// Independent count budgets: routine status history must not crowd out incidents,
    /// and a stream of incidents must not erase the separate status history (ADR 0035).
    static let maxIncidentEvents = 500
    /// This phone's own status entries.
    static let maxAuditEvents = 100
    /// Other devices' status entries, all of them together: a budget of their own (ADR 0088; item 242's round q), so they
    /// no longer compete with this phone's own status history, which they still cannot push out. Before, they shared it
    /// and went first, so a phone whose status history was full dropped each one as it arrived (TestFlight 88's step 8).
    nonisolated static let maxMirroredAuditEvents = 100
    /// Combined bound, requested per record type from iCloud: more than both status budgets need of the status type.
    /// No pool borrows unused capacity from another; media remains subject to its separate byte cap.
    static let maxEvents = maxIncidentEvents + maxAuditEvents

    /// Media-size cap. With video the default, 500 clips could be ~15 GB, so the
    /// oldest events' *media* is dropped past this budget (the log entries — thumbnail
    /// + metadata — are kept, so the forensic record survives; only the heavy files go).
    nonisolated static let maxMediaBytes: Int64 = 2_000_000_000   // ~2 GB

    /// Data-Protection level for evidence at rest: encrypted while the device is
    /// locked, unless the file is currently open (so an in-flight upload/read
    /// isn't interrupted). Stronger than the container default.
    nonisolated private let writeProtection: Data.WritingOptions = [.atomic, .completeFileProtectionUnlessOpen]

    private let fileManager = FileManager.default
    /// Serial queue so background writes never race or land out of order. Also the
    /// queue that `store(_:ext:)` uses to keep all media I/O off the main actor.
    nonisolated private let ioQueue = DispatchQueue(label: EventStore.ioQueueLabel, qos: .utility)
    /// The file queue's name: what the state confined to it checks it is used on (`QueueConfined`).
    nonisolated private static let ioQueueLabel = "com.malinois.eventstore.io"

    // Directory URLs are computed with FileManager (thread-safe) and no actor
    // state, so the resolvers are `nonisolated static` — usable from `ioQueue`.

    /// Whether any prior local evidence survives, including journal, media and attachment
    /// intents when the primary log is missing. Empty directories, freshly generated
    /// seen/restore bookkeeping and the evidence signer's key lines are not evidence (item 242).
    /// Inspection errors require recovery. Observation only: never creates, deletes or decrypts files.
    nonisolated static var containerHasPriorEvents: Bool {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return KeychainService.hasPriorLocalEvidence(in: docs.appendingPathComponent("MalinoisEvents", isDirectory: true))
    }

    /// `containerHasPriorEvents`, asked of this store's own folder: the container's in the app, and a test's own under
    /// the isolation seam (ADR 0109's decision 7: the reinstall record's question, as a test lays the folder out).
    nonisolated var folderHasPriorEvents: Bool { KeychainService.hasPriorLocalEvidence(in: root) }

    #if DEBUG
    /// Test-only (the isolation seam, 1.3 step 3): redirects the store's whole on-disk
    /// footprint — log, journal, media — to a directory the test owns. Set it before building
    /// an `EventStore`, clear it in tearDown. Each store reads it ONCE, when it is built (item
    /// 84): moving or clearing it later never redirects a store that already exists — one that
    /// outlived its test used to follow it into the next test's folder, or into the test host's
    /// real log. Compiled out of Release, so no shipped path can ever consult it. Read and set on the main thread only
    /// (BACKLOG 265): each store reads it as it is built, and the launch's sweep of waiting clips is handed the folder
    /// rather than reading this from its own thread. The store's other test switches are its own (`switchesForTesting`).
    nonisolated(unsafe) static var rootOverrideForTesting: URL?
    /// Observes the crash window after committed media, before the caller can attach it.
    var attachmentPublishedForTesting: ((UUID, String) -> Void)?
    /// Drains queued disk writes before a test removes a crash-snapshot directory.
    func drainIOForTesting() { ioQueue.sync {} }
    /// Runs the attachment recovery now, as a retry's recovery at launch can while a capture saves (BACKLOG 176's
    /// codex-1).
    func recoverMediaAttachmentsForTesting() { recoverMediaAttachments() }
    /// A smaller media budget than the shipped 2 GB, for one store (item 116).
    var mediaBudgetForTesting: Int64?
    /// Awaited after the clean-up has measured the files, before it decides (item 116).
    var mediaMeasuredForTesting: (@MainActor () async -> Void)?
    /// Awaited after a download's measure of the photos and clips, before it is compared (BACKLOG 233 (b)): a test saves
    /// a capture there, as one can be saved while the files are measured.
    var downloadMeasuredForTesting: (@MainActor () async -> Void)?
    /// Whether no byte-limit pass is running or owed: a test waits on it before a step that must not race one.
    var byteCapPruneIdleForTesting: Bool { !byteCapPruneRunning }
    #endif

    /// The folder this store keeps its log, journal and media in: ~/Documents/MalinoisEvents/,
    /// or the test override. Fixed when the store is built (item 84); only its CREATION stays
    /// lazy (`ensured`), as before — a launch on a locked device may not be able to create it
    /// yet, and the next access retries.
    nonisolated private let root: URL

    #if DEBUG
    /// This store's test switches (`SwitchesForTesting`; BACKLOG 265), given when it is built and held for its life.
    nonisolated let switchesForTesting: SwitchesForTesting
    #endif

    /// Where a store built now keeps its files. Creates nothing. Read on the main thread: the launch hands it to its sweep
    /// of waiting clips (BACKLOG 265).
    nonisolated static func resolvedRoot() -> URL {
        #if DEBUG
        if let override = rootOverrideForTesting { return override }
        #endif
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("MalinoisEvents", isDirectory: true)
    }

    /// `dir`, created first if it is missing, at the evidence protection class — on every
    /// access, the way the folder resolvers always have.
    nonisolated private static func ensured(_ dir: URL) -> URL {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        return dir
    }

    /// Directory for full-res stills / clips, under a store's folder.
    nonisolated private static func mediaDirectoryURL(in root: URL) -> URL {
        ensured(ensured(root).appendingPathComponent("Media", isDirectory: true))
    }

    private var rootURL: URL { Self.ensured(root) }
    private var metadataURL: URL { rootURL.appendingPathComponent("events.json") }
    var mediaDirectory: URL { Self.mediaDirectoryURL(in: root) }
    /// Where evidence signing keeps its signatures: beside the log, in a file of their own (BACKLOG item 90; the
    /// owner's ruling of 2026-10-31, "1 - a").
    nonisolated var evidenceSignaturesURL: URL { root.appendingPathComponent(EvidenceSignatureFile.name) }

    /// Hears each write of the log once it is on disk (item 90's signer): the write's number, rising, and the events
    /// written. Called on the main actor after the write, never on a trigger's path.
    var onDurableWrite: ((Int, [Event]) -> Void)?
    /// The number of the last write queued, for `onDurableWrite`.
    private var writesQueued = 0
    /// The saves of the log queued whose end the main actor has not heard of yet (`saveForTheArm`).
    private var savesOut = 0
    /// This phone's own records in the log as the store first read it: at launch, or at the unlock when the launch could
    /// not read it; nil until then. The signer tells by it history the log kept from a reinstall's empty log (item 190's
    /// codex-2 and deepseek-3 on b7702f5, the owner's "a").
    private(set) var logReadAtLaunch: Set<UUID>?
    /// Told `logReadAtLaunch` when it comes after the signer was made (the unlock).
    var onLogRead: ((Set<UUID>) -> Void)?

    /// Keeps this phone's own records in the log as read, once it can be written, and tells `onLogRead`: at launch no one
    /// listens yet, and the signer reads `logReadAtLaunch`.
    private func noteTheLogRead(_ onDisk: [Event]) {
        guard acceptsWrites else { return }
        let read = Set(onDisk.filter { !$0.isMirrored }.map(\.id))
        logReadAtLaunch = read
        onLogRead?(read)
    }

    /// Whether the log may be written now (`noLog`, `read` or `setAside`): the reading is not waiting for the unlock and
    /// the log is not frozen. The records in memory are then the log's, on a first launch with no log too (item 90's signer
    /// notes them when this install's key is first certified, never to be signed).
    var acceptsWrites: Bool {
        switch reading {
        case .noLog, .read, .setAside: return true
        case .waitingForUnlock, .frozen: return false
        }
    }

    #if DEBUG
    /// - Parameters:
    ///   - protectedDataAvailable: whether the device's protected data can be read; UIKit's answer unless a test injects
    ///     one.
    ///   - switchesForTesting: this store's test switches (Debug builds only; BACKLOG 265), every one off unless the test
    ///     sets it.
    init(protectedDataAvailable: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable },
         switchesForTesting: SwitchesForTesting = SwitchesForTesting()) {
        self.switchesForTesting = switchesForTesting
        root = Self.resolvedRoot()
        self.protectedDataAvailable = protectedDataAvailable
        openTheLog()
    }
    #else
    /// - Parameter protectedDataAvailable: whether the device's protected data can be read; UIKit's
    ///   answer unless a test injects one.
    init(protectedDataAvailable: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable }) {
        root = Self.resolvedRoot()
        self.protectedDataAvailable = protectedDataAvailable
        openTheLog()
    }
    #endif

    /// Tells the signer the log on disk as the store read it, when no write follows to tell it (item 182, codex-3 on
    /// 68bd96b3, the owner's "a"), so the signer compares at launch, or at the unlock, not only at the first write. Not
    /// while the load failed or waits for the unlock, and not once a write is queued, whose own notice holds the log as
    /// written. After the caller's work, so the signer's hearing is set up first at launch.
    private func handTheSignerTheLogRead(_ onDisk: [Event], writesAtLoad: Int) {
        guard acceptsWrites, writesQueued == writesAtLoad else { return }
        writesQueued += 1
        let writeNumber = writesQueued
        Task { @MainActor [weak self] in self?.onDurableWrite?(writeNumber, onDisk) }
    }

    // MARK: - Mutations

    /// Adds a record of this phone's, first in the log whatever its time: the limit takes rows by their place in the
    /// log, so a clock set back never has a new row taken in its own add (the clock, on 92bf0605, the owner's "a").
    /// The signer's line, `placedByItsTime`, at its absence statement's time, goes below every row newer than it
    /// instead, so it takes no newer row's place in the limit (codex-2 on c2202a26).  Returns the record as the log
    /// has it, the store's mark included, which is the copy a status entry's writer sends (`logStateChange`)
    /// (gpt6.2-astra-h.2). `staysOnThisPhone` is a decision given in the switch's place: a Delete's note's, for its entry
    /// at its first writing, and the mark of every record written again (ADR 0098: its note's answer, or not marked);
    /// nil for a record the switch decides now, as every other record written once is. A record under
    /// an ID this phone's own row in the log already has adds nothing, and that row is returned as it is (round i's N1:
    /// an owed entry handed over twice).
    @discardableResult
    func add(_ incoming: Event, placedByItsTime: Bool = false, staysOnThisPhone: Bool? = nil) -> Event {
        if let existing = events.first(where: { $0.id == incoming.id && !$0.isMirrored }) { return existing }
        var event = incoming
        // Recorded while iCloud backup is off (item 115), or while the switch cannot be read (ADR 0097): it stays. A
        // decision given takes the switch's place (ADR 0098).
        if staysOnThisPhone ?? keepsNewEventsLocal() { event.keptLocal = true }
        // The armed session live now, unless the record's writer stated one: a writer that writes later than what it
        // records does (ADR 0095).
        if event.armedSession == nil { event.armedSession = armedSessionForNewEvents() }
        if isWaitingForUnlock { madeWhileWaiting.insert(event.id) }   // its copy in memory wins at the unlock (ADR 0091)
        appendToJournal(event)        // durable FIRST — the record exists before anything else (ADR 0005)
        // An iCloud copy under the record's ID gives way to it: the evidence signer's line, written again after it was
        // lost here (codex-4 on 417158fe). Left beside it, a later pull would keep the copy.
        events.removeAll { $0.id == event.id && $0.isMirrored }
        let place = placedByItsTime ? (events.lastIndex { $0.startDate > event.startDate }.map { $0 + 1 } ?? 0) : 0
        events.insert(event, at: place)
        addedByTheReport?.append(event.id)   // a removal's report's entry: its report owed waits for it (ADR 0099)
        // The row this add puts in is never the one its own limit takes, and the rows it does take have their journal
        // lines retired with this write, as the journal's recovery and the load do (codex-1 on 92bf0605, the owner's
        // "a").
        let before = Set(events.map(\.id))
        let removedMedia = pruneToCountCap(sparing: event.id)   // cheap, in-memory — safe on the trigger path
        persist(alsoRetiring: before.subtracting(events.map(\.id)))
        // Media deletes enqueue AFTER the metadata write (34.H4): the queue is serial, so the
        // snapshot that no longer references these files reaches disk before the files go — a
        // kill in between leaves an orphan for the launch sweep, never a dangling reference.
        deleteMediaNames(removedMedia)
        scheduleByteCapPrune()        // byte cap statting runs OFF the trigger path (F-19)
        return event
    }

    /// Folds events mirrored from iCloud into the log, newest-first: a new id is added, and a
    /// copy of one already held replaces it only as `supersedes` allows. The log keeps the order things happened on
    /// this phone, never a sort by time, which a clock set back would steer (codex-1 on 995f7d98, the owner's "a"): the
    /// rows it holds stay where they are; this phone's own rows it did not hold (the journal's recovery, what was
    /// written while the phone was locked) go first, as given, the newest first; another device's copies, and this
    /// phone's signer lines (written at their statement's time, `add`'s `placedByItsTime`), take their place by their
    /// time, below every row newer than them (codex-1 on 2bbc3574).
    ///
    /// **First-hand evidence always wins.** An incoming copy never replaces an event captured
    /// on this device, whatever it claims; it is discarded outright, never merged field by
    /// field. This is the safety property the whole feature rests on: the log is the most
    /// critical structure in the app, first-hand evidence captured on this device outranks a
    /// claim arriving over the network, and an update path is exactly where a merge bug would
    /// be able to damage real evidence. A MIRROR (another device's event held here) may be
    /// replaced by a copy of itself that knows more, a later revision or an equal one with a
    /// grown count, a new failure reason or a newly staged thumbnail, and keeps the media downloaded onto it
    /// (`inheritingLocalEnrichment`). From a copy of any revision it learns that its capture was
    /// lost after its local files were discarded (`learningTheLoss`).
    ///
    /// Pure so it can be tested without CloudKit, which cannot run in the Simulator at all.
    nonisolated static func merged(local: [Event], incoming: [Event]) -> [Event] {
        var byID = [UUID: Event](minimumCapacity: local.count + incoming.count)
        var order: [UUID] = []
        for e in local where byID.updateValue(e, forKey: e.id) == nil { order.append(e.id) }
        var arrived: [UUID] = [], byTime: [UUID] = []
        for e in incoming {
            if let existing = byID[e.id] {
                if supersedes(incoming: e, existing: existing) {
                    byID[e.id] = inheritingLocalEnrichment(existing: existing, incoming: e)
                } else if let learned = learningFromACopy(existing: existing, incoming: e) {
                    byID[e.id] = learned
                }
            } else {
                byID[e.id] = e
                // The signer's lines by their time (items 182, 190), and a stop's record dated by its times (ADR 0100).
                if e.isMirrored || Event.isSignerLine(e) || Event.isStopRecordWithItsTimes(e) {
                    byTime.append(e.id)
                } else {
                    arrived.append(e.id)
                }
            }
        }
        var result = (arrived + order).compactMap { byID[$0] }
        for id in byTime {
            guard let row = byID[id] else { continue }
            result.insert(row, at: result.lastIndex { $0.startDate > row.startDate }.map { $0 + 1 } ?? 0)
        }
        return result
    }

    /// Whether an incoming copy may replace one already held.
    ///
    /// **First-hand evidence is never replaced** — that is the rule the whole merge exists to
    /// protect, and it is unconditional. What used to be conflated with it is the case of a
    /// *mirror* meeting a later revision of itself: an id already present was rejected outright,
    /// so a copy fetched from another device was frozen at whatever arrived first. In practice
    /// that was always the sparse pre-capture "fact", because the subscription fires on record
    /// creation and the fast fact is what creates it — so the other device kept a thumbnail-less
    /// stub of every event, permanently, and no later fetch could repair it.
    ///
    /// A mirror may therefore be superseded by a strictly later revision of the same event, or
    /// by an equal revision that has learned more: a count that grew, a capture's failure
    /// reason it did not have (item 94), or a thumbnail whose first staging failed. A mirror still never displaces
    /// first-hand evidence,
    /// whatever its revision.
    nonisolated static func supersedes(incoming: Event, existing: Event) -> Bool {
        guard existing.isMirrored, incoming.isMirrored else { return false }
        let incomingRev = incoming.cloudRevision ?? 0
        let existingRev = existing.cloudRevision ?? 0
        if incomingRev > existingRev { return true }
        // Equal revisions can still differ in the fields whose values grow WITHIN a revision:
        // the coalesced flood count, and the wrong-PIN count (item 49 — a capture that failed
        // leaves the full push at the fact's revision, so the fact's count-less copy froze the
        // same way). Without this arm, a mirror that first fetched rev 2 at count 1 was FROZEN —
        // every later fetch carried the same revision, failed strictly-greater, and the
        // receiving device showed a plain row while the capturing device said "sustained ×14"
        // (found live 2026-08-30 on the build-25 pair; 34.H8's thumbnail freeze, resurfaced
        // through count progress). The capture's failure reason froze the same way (item 94:
        // a failed capture attaches no evidence, so its push keeps the fact's revision, and the
        // other phone never said why there was no photo). A staged thumbnail can newly arrive at the same revision too.
        // Monotonic on purpose: a count must grow, a reason newly appear or a thumbnail newly arrive; no count may
        // shrink and the reason may not go away. Replays and stale duplicates still lose.
        guard incomingRev == existingRev else { return false }
        let floods = (incoming: incoming.sustainedCount ?? 0, existing: existing.sustainedCount ?? 0)
        let attempts = (incoming: incoming.wrongPINCount ?? 0, existing: existing.wrongPINCount ?? 0)
        let reason = (incoming: incoming.captureFailure != nil, existing: existing.captureFailure != nil)
        guard floods.incoming >= floods.existing, attempts.incoming >= attempts.existing,
              reason.incoming || !reason.existing else { return false }
        return floods.incoming > floods.existing || attempts.incoming > attempts.existing
            || (reason.incoming && !reason.existing)
            || (incoming.thumbnailData != nil && existing.thumbnailData == nil)
    }

    /// Pure (unit-tested): what a superseding mirror copy inherits from the copy it replaces.
    /// A cloud-decoded mirror carries `mediaFilename` nil BY CONSTRUCTION (the file is not on
    /// this device) — but the owner may have downloaded full evidence onto this mirror, and a
    /// wholesale replacement dropped that reference, stranding the file for the orphan sweep
    /// to delete (eighth-review M3). Locally-born enrichment survives, each downloaded file in
    /// the slot of its camera (`carryingFiles`); everything the cloud copy actually carries
    /// (counts, revision, metadata) wins as before.
    nonisolated static func inheritingLocalEnrichment(existing: Event, incoming: Event) -> Event {
        var out = carryingFiles(of: existing, into: incoming)
        if existing.mediaDiscarded == true { out.mediaDiscarded = true }   // never taken back (item 166's A2)
        if existing.isMirrored, let known = existing.sourceDeviceID { out.sourceDeviceID = known }   // never replaced (ADR 0113)
        // A thumbnail whose camera is not known stays so while the newer copy names no camera for the first place either
        // (item 237): the place's name is still the downloaded file's.
        if existing.thumbnailCameraUnknown == true, incoming.primaryCamera == nil { out.thumbnailCameraUnknown = true }
        // Never a thumbnail the decoder would refuse (codex-13 on 1.8.2: one an older version saved).
        if out.thumbnailData == nil, let kept = existing.thumbnailData, kept.count <= CloudExfiltrator.maxThumbnailBytes {
            out.thumbnailData = kept
        }
        return out
    }

    /// Pure (unit-tested): `incoming` with the files downloaded onto `existing`, each in the slot of its camera
    /// (item 201). A file the download placed by its camera (`MonitoringCloudCoordinator.mediaPlacement`) goes to the
    /// slot the later record names for that camera; where it names none, the file keeps its own slot if the later
    /// record leaves that slot unnamed, or else takes the other, unnamed one, and gives the slot its camera. A file a
    /// legacy position placed, with no camera known, keeps its position. When the files would not land in empty
    /// slots of their own, they keep the slots they had, as before 1.12: no file is dropped.
    nonisolated static func carryingFiles(of existing: Event, into incoming: Event) -> Event {
        var out = incoming
        let held = [existing.mediaFilename.map { (file: $0, camera: existing.primaryCamera, primary: true) },
                    existing.secondaryMediaFilename.map { (file: $0, camera: existing.secondaryCamera, primary: false) }]
            .compactMap { $0 }
        func label(_ primary: Bool) -> String? { primary ? incoming.primaryCamera : incoming.secondaryCamera }
        func empty(_ primary: Bool) -> Bool { (primary ? incoming.mediaFilename : incoming.secondaryMediaFilename) == nil }
        /// The slot a file goes to: true for the first.
        func slot(file camera: String?, from primary: Bool) -> Bool {
            guard let camera else { return primary }   // a legacy position: kept
            if incoming.primaryCamera == camera { return true }
            if incoming.secondaryCamera == camera { return false }
            if label(primary) == nil { return primary }
            if label(!primary) == nil { return !primary }
            return primary
        }
        let slots = held.map { slot(file: $0.camera, from: $0.primary) }
        guard Set(slots).count == slots.count, slots.allSatisfy(empty) else {
            if out.mediaFilename == nil { out.mediaFilename = existing.mediaFilename }
            if out.secondaryMediaFilename == nil { out.secondaryMediaFilename = existing.secondaryMediaFilename }
            return out
        }
        for (item, primary) in zip(held, slots) {
            if primary {
                out.mediaFilename = item.file
                if out.primaryCamera == nil, let camera = item.camera {
                    out.primaryCamera = camera
                    // Named after the downloaded file while the copy has a thumbnail, which came with no camera named
                    // (item 237).
                    if out.thumbnailData != nil { out.thumbnailCameraUnknown = true }
                }
            } else {
                out.secondaryMediaFilename = item.file
                if out.secondaryCamera == nil { out.secondaryCamera = item.camera }
            }
        }
        return out
    }

    /// Pure (unit-tested): a mirror that learns its capture is gone locally and from iCloud (item
    /// 166's A2, Codex's codex-2). The capturing phone marks the loss (`mediaDiscarded`) on a copy that
    /// may carry the same revision as the one held (the thumbnail stays) or, from an older version,
    /// a lower one; neither may replace it (`supersedes`), so the flag alone is taken, and the copy
    /// held keeps everything else it had. First-hand evidence is never touched; nil when nothing is
    /// learned.
    nonisolated static func learningTheLoss(existing: Event, incoming: Event) -> Event? {
        guard existing.isMirrored, incoming.isMirrored, incoming.mediaDiscarded == true,
              existing.mediaDiscarded != true else { return nil }
        var learned = existing
        learned.mediaDiscarded = true
        return learned
    }

    /// Pure (unit-tested): what a held mirror learns from a copy of itself that does not replace it, in one pass: the loss
    /// flag (`learningTheLoss`), and the identifier of the device that made it, when it has none (ADR 0113). Never over an
    /// identifier already there, and never on first-hand evidence; nil when nothing is learned.
    nonisolated static func learningFromACopy(existing: Event, incoming: Event) -> Event? {
        var learned = learningTheLoss(existing: existing, incoming: incoming) ?? existing
        if existing.isMirrored, incoming.isMirrored, existing.sourceDeviceID == nil, let id = incoming.sourceDeviceID {
            learned.sourceDeviceID = id
        }
        return learned == existing ? nil : learned
    }

    /// How many events are still waiting to reach iCloud — the count behind the Event Log's
    /// sync banner.
    ///
    /// Arm/disarm records **are** counted. They were excluded until 1.1 on the grounds that
    /// they never sync, which stopped being true when BACKLOG 8 started pushing the audit
    /// trail. Leaving them out meant a disarm record that failed to upload raised nothing at
    /// all — and that is the failure that matters most, because the cloud copy is the whole
    /// reason a disarm record outlives an attacker deleting the app. Not an entry that never leaves this iPhone
    /// (`Event.staysByItsKind`).
    nonisolated static func unsyncedCount(in events: [Event]) -> Int {
        events.filter { $0.cloudSyncState != .synced && !$0.staysByItsKind }.count
    }

    /// Reconciles the on-disk log with entries queued while the log was unreadable.
    ///
    /// Both sides are first-hand records from this device, so both survive; ids dedupe them and
    /// the result is newest-first like everything else: what was written while the phone was locked (`queued`, the
    /// newest first) goes first, as it came, whatever its time (codex-1 on 995f7d98). A record this phone made while the
    /// reading waited is on both sides as it is in memory: the reload took that copy for its saved rows, the journal's
    /// line and the log's row (`rows(_:takingTheCopiesMadeWhileWaiting:)`; ADR 0091), since the merge prefers the disk's
    /// copy of a first-hand record and a saved row is an older one. A copy from iCloud is never taken that way, so it meets
    /// the rule for copies here.
    ///
    /// **This replaces a real data-loss path** (external review, 2026-08-26). The old code
    /// ended the wait (`awaitingUnlock`, before ADR 0090) *without reading the disk copy* whenever anything had been added
    /// while locked — its comment said it was keeping those entries "rather than clobber [them]
    /// with the disk copy", but the effect was the reverse: re-enabling persistence meant the
    /// next write put that small in-memory array over the entire historical log. Reachable in
    /// practice, and on the one path where it costs the most — a force-quit followed by a
    /// background launch before first unlock, which is exactly when the log matters.
    nonisolated static func reconciledAfterUnlock(disk: [Event], queued: [Event]) -> [Event] {
        merged(local: disk, incoming: queued)
    }

    /// Applies `merged` and persists. Returns how many events the log keeps of those inserted **or
    /// updated**, counted after the limit's pass (round q, GPT-6-p.5), so callers can stay quiet when a
    /// fetch found nothing; 0, with nothing written, when the limit gives the log back as it was (round p,
    /// GPT-6-o.11).
    ///
    /// Persistence is keyed on *content having changed*, never on the count having grown
    /// (34-review H8): a mirror superseded by a later revision of itself keeps the count
    /// identical, and the old `added > 0` guard skipped the persist — so the F5 enrichment
    /// repair existed only in memory and evaporated at the next launch.
    @discardableResult
    func merge(_ incoming: [Event]) -> Int {
        let before = events
        let next = Self.merged(local: events, incoming: incoming)
        let changes = Self.mergeChanges(from: before, to: next)
        guard changes.inserted + changes.updated > 0 else { return 0 }   // the log as it was (codex-1 on 995f7d98)
        events = next
        let removedMedia = pruneToCountCap()
        // Every copy taken in was removed again by the limit, the log as it was: a page of copies older than all the full
        // budget keeps (a listed device's arm kept, ADR 0088 as amended). Nothing to write or report (GPT-6-o.11).
        guard events != before else { return 0 }
        let kept = Self.mergeChanges(from: before, to: events)   // what the limit's pass left (GPT-6-p.5)
        Log.store.info("Merged \(kept.inserted, privacy: .public) new + \(kept.updated, privacy: .public) updated mirrored event(s) from iCloud")
        persist()
        deleteMediaNames(removedMedia)   // after the checkpoint (34.H4), as in add()
        scheduleByteCapPrune()
        return kept.inserted + kept.updated
    }

    // MARK: - New since the owner last looked (item 81)

    /// The file beside the log that holds the seen mark.
    static let seenFileName = "seen.json"

    /// The records the owner has seen: every record in the log when the Event Log was last
    /// opened or closed (it is PIN-gated, so opening it means the owner), plus the history a
    /// restore brought in (`mergeFromCloud(_:)`), plus the records seen before that the log has since dropped, up to
    /// `seenDroppedLimit` of them (the end look's finding 2 on 1.15's PIN screens), less another device's copies that something joined
    /// since (`joinedSince`). Kept on this device only, beside the log. Nil until established: the first time the log can be read with this feature, whatever it
    /// already holds counts as seen (history, not news).
    @Published private(set) var seenIDs: Set<UUID>?

    /// The seen mark as stored, in its order (`seenMark(seen:log:previous:droppedLimit:)`): the log's records first,
    /// then those the log has dropped, the most recently dropped first.
    private var seenOrder: [UUID] = []

    /// The file beside the log that says a restore is owed (item 89, C1).
    static let restoreOwedFileName = "restore-owed.json"

    /// When this install first read an empty log (a reinstall, or a new iPhone on the account),
    /// while iCloud's records have yet to come down: a restore is owed. Until a launch pull
    /// reaches iCloud (`completeRestore()`), what a pull brings that is dated before this moment
    /// is history. Judged by the moment, not by an empty log (the 1.4 review, item 89, C1): a
    /// restore that waits past the first arm is still history, and a phone that only receives
    /// still counts its first mirror.
    private(set) var restoreOwedSince: Date?

    private var restoreOwedURL: URL { rootURL.appendingPathComponent(Self.restoreOwedFileName) }

    private struct RestoreOwed: Codable {
        let since: Date
    }

    private var seenURL: URL { rootURL.appendingPathComponent(Self.seenFileName) }

    /// When the log was last opened, and what its header says of the entries (BACKLOG 290; ADR 0124).
    private(set) lazy var openings = LogOpenings(folder: { [unowned self] in self.rootURL }, options: writeProtection)

    /// Pure (unit-tested): how many records are new since the owner last looked: the records
    /// Home counts (everything but arm/disarm and the other status entries, but for a wrong PIN's on a pad
    /// other than the armed screen's, ADR 0109, and the unlock's going off for changed faces, ADR 0056)
    /// that are not in `seen`. Nothing is new until the mark exists.
    nonisolated static func newRecordCount(in events: [Event], seen: Set<UUID>?) -> Int {
        guard let seen else { return 0 }
        return events.lazy.filter { isNew($0, seen: seen) }.count
    }

    /// Pure: the same of one record, for Home's count and for the Event Log's rows.
    nonisolated private static func isNew(_ event: Event, seen: Set<UUID>) -> Bool {
        (!event.isStateChange || event.isStatusEntryCountedAsNew) && !seen.contains(event.id)
    }

    /// The records that Home counted as the Event Log opened: their rows say "New" until it closes (BACKLOG 290's number 19).
    private(set) var newAsTheLogOpened: Set<UUID> = []

    /// Whether `event`'s row says "New" in this visit: Home counted it, or it came while the log is open.
    func isNew(_ event: Event) -> Bool {
        newAsTheLogOpened.contains(event.id) || seenIDs.map { Self.isNew(event, seen: $0) } ?? false
    }

    /// Whether somebody with the PIN has seen the record `id`; not where that is not known.
    func hasBeenSeen(_ id: UUID) -> Bool { seenIDs?.contains(id) == true }

    /// What Home's Event Log button counts.
    var newRecordCount: Int { Self.newRecordCount(in: events, seen: seenIDs) }

    /// The owner has looked: everything in the log now is seen, and what was seen before stays seen when the log has
    /// dropped it (`seenMark(seen:log:previous:droppedLimit:)`). Home's authenticated
    /// log navigation calls this before publishing an open or close transition. Only when the records in memory are the
    /// log's (`acceptsWrites`): while the reading waits they are only those made meanwhile, and a mark of them alone made
    /// the whole history read as new after the unlock (item 251's note); on a frozen log the mark would lose the history's
    /// too. The mark set when none could be read is `establishSeenMark`'s, which a frozen log still gets.
    /// `opening`: the log opens, and its rows go on saying which records were new; otherwise it closes, and none does.
    func markAllSeen(opening: Bool = false) {
        if opening { noteJournalDamageSeen() }   // of a log that can't be read too
        // For the header (BACKLOG 290), and before the guard: an opening counts also where the log can't be read or written.
        let unseen = seenIDs.map { seen in Set(events.lazy.map(\.id).filter { !seen.contains($0) }) } ?? []
        if opening { openings.begin(unseen: unseen) } else { openings.end(unseen: unseen) }
        guard acceptsWrites else { return }
        if opening, aLogSetAsideIsUnread {   // a log set aside stands at the top of the list that opens
            UserDefaults.standard.removeObject(forKey: Self.logSetAsideUnreadKey)
            aLogSetAsideIsUnread = false
        }
        // By the seen mark alone, not by the visit before (`newAsTheLogOpened`), whose end can have been missed.
        newAsTheLogOpened = if opening, let seen = seenIDs { Set(events.lazy.filter { Self.isNew($0, seen: seen) }.map(\.id)) } else { [] }
        let log = events.map(\.id)
        saveSeenIDs(Self.seenMark(seen: log, log: Set(log), previous: seenOrder, droppedLimit: Self.seenDroppedLimit))
    }

    /// How many records the seen mark lists that the log no longer holds: as many as one pull from iCloud can bring
    /// back, four queries (two record types, each in two schema generations) of up to `maxEvents` records each. A record
    /// the log drops when its pool is full can come back with a pull under its own ID, and is not new then (the end
    /// look's finding 2 on 1.15's PIN screens: a wrong PIN's status entry, in a pool of 100, counted as new again).
    static let seenDroppedLimit = 4 * maxEvents

    /// Pure (unit-tested): the seen mark to store, in order: `seen`, the log's records the owner has seen, in the log's
    /// order; then the records of `previous`, the mark as it was, that the log (`log`) no longer holds, each once and
    /// at most `droppedLimit` of them. The mark lists the log's records before those it had dropped, so the ones
    /// dropped since come first, and the longest gone are the first past the limit (the end look's finding 2).
    nonisolated static func seenMark(seen: [UUID], log: Set<UUID>, previous: [UUID], droppedLimit: Int) -> [UUID] {
        var mark = seen
        var listed = Set(seen)
        var dropped = 0
        for id in previous where !log.contains(id) && !listed.contains(id) {
            guard dropped < droppedLimit else { break }
            mark.append(id)
            listed.insert(id)
            dropped += 1
        }
        return mark
    }

    /// A pull from iCloud: `merge(_:)`, and while a restore is owed, the records it inserted
    /// that are dated before the install count as seen: history, not news. Anything dated after
    /// it, and any record the log already held, keeps its own state, and what the log has dropped stays seen, as at
    /// the log's opening (the end look's finding 2 on 1.15's PIN screens). A copy that something joined after it was read is new again
    /// (`joinedSince`), unless a restore's.
    @discardableResult
    func mergeFromCloud(_ incoming: [Event]) -> Int {
        let held = events, before = Set(held.map(\.id))
        let changed = merge(incoming)
        let again = Self.joinedSince(held, in: events.filter { $0.startDate >= restoreOwedSince ?? .distantPast })
        if seenIDs?.isDisjoint(with: again) == false { saveSeenIDs(seenOrder.filter { !again.contains($0) }) }
        if let since = restoreOwedSince, let seen = seenIDs {
            let inserted = events.filter { !before.contains($0.id) }
            let history = Self.historyIDs(inserted: inserted, installedAt: since)
            if !history.isEmpty {
                let log = events.map(\.id)
                let seenNow = log.filter { seen.contains($0) || history.contains($0) }
                saveSeenIDs(Self.seenMark(seen: seenNow, log: Set(log), previous: seenOrder,
                                          droppedLimit: Self.seenDroppedLimit))
            }
        }
        return changed
    }

    /// Pure (unit-tested): which of another device's copies in `log` have a tripwire that the copy in `held` had not, or their first wrong PIN: news to who
    /// has read that one (1.17's full review, astra-117-1). No other change is, a late photo or an upload's progress among them, nor one that came with
    /// "You (disarm)". A noise that persists is no trip (ADR 0127), so Sound's own trip in it is a tripwire more.
    nonisolated static func joinedSince(_ held: [Event], in log: [Event]) -> Set<UUID> {
        func tripped(_ event: Event) -> Set<SensorType> { Set(event.triggeredSensors).subtracting(event.persistentNoise == true ? [.audio] : []) }
        let before = Dictionary(held.lazy.filter(\.isMirrored).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Set(log.lazy.filter { now in
            guard let was = before[now.id], now.ownerAttributed != true else { return false }
            return !tripped(now).isSubset(of: tripped(was)) || (now.wrongPINCount ?? 0) > 0 && (was.wrongPINCount ?? 0) == 0
        }.map(\.id))
    }

    /// Pure (unit-tested; item 89, C1): which of the records a pull inserted are history: the
    /// ones dated before this install first read its log.
    nonisolated static func historyIDs(inserted: [Event], installedAt: Date) -> Set<UUID> {
        Set(inserted.lazy.filter { $0.startDate < installedAt }.map(\.id))
    }

    /// A launch pull reached iCloud and ran to the end: the restore owed since the install is
    /// done, and what later pulls bring is news.
    func completeRestore() {
        guard restoreOwedSince != nil else { return }
        restoreOwedSince = nil
        try? FileManager.default.removeItem(at: restoreOwedURL)
    }

    /// At launch and after the unlock reload: read the mark, or, the first time, adopt the log's history, not what
    /// this phone made while the reading waited. Waits while the log cannot be read (a locked launch), so the history
    /// it adopts is the real one.
    private func establishSeenMark() {
        guard seenIDs == nil, !isWaitingForUnlock else { return }
        openings.noteAStart()   // before anybody opens the log in this run
        let restore = ProtectedFile.read(restoreOwedURL, protectedDataAvailable: protectedDataAvailable)
        let seen = ProtectedFile.read(seenURL, protectedDataAvailable: protectedDataAvailable)
        guard restore != .sealed, seen != .sealed else {   // never written over while the phone is locked (item 242's A11)
            waitForUnlockForAFileReadWithTheLog()
            return
        }
        if case .bytes(let data) = restore, let owed = try? StoredJSON.decode(RestoreOwed.self, from: data) {
            restoreOwedSince = owed.since
        }
        if case .bytes(let data) = seen, let stored = try? StoredJSON.decode([UUID].self, from: data) {
            seenIDs = Set(stored)
            seenOrder = stored
            judgeWhatTheLimitTook(takenBeforeTheMark)
        } else if seen != .nothing {
            // A mark that is there and cannot be read: what was seen is not known, so nothing counts as seen, and Home's count
            // is too high for once. As seen, it hid whatever had happened (full-188; BACKLOG 290). No restore is owed: this is no
            // new install, so what iCloud brings is news.
            saveSeenIDs([])
            judgeWhatTheLimitTook(takenBeforeTheMark)
        } else {
            // The first launch with this feature: the log's history is adopted as seen. Not
            // what this phone made while the reading waited, which the unlock's reload has placed by now: those are new
            // (round i: gpt6.2-astra-h.5). An empty history here is a new install: iCloud's records are still to come, and
            // they are history (round i's N5). Noted before the mark, so a stop between the two notes it again.
            let history = events.filter { !madeWhileWaiting.contains($0.id) }
            // A restore is owed on the log as first read in this run, before any merge or trim: the count limit can take
            // every older row from the log in memory (ADR 0099's decision 3).
            if !(firstReadHadHistory ?? !history.isEmpty), restoreOwedSince == nil { oweRestore(since: Date()) }
            saveSeenIDs(history.map(\.id))
        }
        takenBeforeTheMark = []
    }

    /// Records of this phone's own that the count limit took before the seen mark was read, as a launch's trim does.
    private var takenBeforeTheMark: [UUID] = []

    /// The count limit took records of this phone's own: whether anybody had seen them, for the header (BACKLOG 290).
    private func judgeWhatTheLimitTook(_ ids: [UUID]) {
        guard let seen = seenIDs else { return takenBeforeTheMark += ids }
        if ids.contains(where: { !seen.contains($0) }) { openings.anUnreadEntryDroppedOut() }
    }

    /// The mark as it is stored, for the trims of a start, which come before `establishSeenMark`: read alone, nothing adopted. Nil where there is
    /// none, or it can't be read yet.
    private func storedSeenMark() -> Set<UUID>? {
        guard case .bytes(let data) = ProtectedFile.read(seenURL, protectedDataAvailable: protectedDataAvailable) else { return nil }
        return (try? StoredJSON.decode([UUID].self, from: data)).map(Set.init)
    }

    private func oweRestore(since date: Date) {
        restoreOwedSince = date
        guard let data = try? JSONEncoder().encode(RestoreOwed(since: date)) else { return }
        try? data.write(to: restoreOwedURL, options: writeProtection)
    }

    /// Stores the mark in its order (`seenOrder`), a list of IDs beside the log, which a version before 1.15 reads as
    /// the set it always was.
    private func saveSeenIDs(_ ids: [UUID]) {
        seenOrder = ids
        seenIDs = Set(ids)
        guard let data = try? JSONEncoder().encode(ids) else { return }
        try? data.write(to: seenURL, options: writeProtection)
    }

    /// Pure (unit-tested): what a merge actually changed — events present now that weren't
    /// before, and events whose content differs from the copy previously held.
    nonisolated static func mergeChanges(from before: [Event],
                                         to after: [Event]) -> (inserted: Int, updated: Int) {
        let byID = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var inserted = 0, updated = 0
        for e in after {
            guard let old = byID[e.id] else { inserted += 1; continue }
            if old != e { updated += 1 }
        }
        return (inserted, updated)
    }

    /// Enforces independent incident and status budgets. Class priority applies within
    /// a pool, never across it: old status entries cannot evict a recent incident.
    /// Returns media names for deletion after the caller has queued its metadata write.
    /// `spared`: the row an add puts in, never taken by that add's limit, counted as already going as a row whose
    /// upload runs (codex-1 on 92bf0605).
    @discardableResult
    private func pruneToCountCap(sparing spared: UUID? = nil) -> [String] {
        // Preserve every legacy first-hand watch before a smaller status budget drops
        // its arm row. The shared registry's marker makes this a one-time operation.
        if hasReadTheLog { BeatSessionRegistry.seedIfNeeded(from: events) }
        // Each pool by the rows' place in the log, newest first, never by their times, which a clock set back can
        // change (the clock, on 92bf0605, the owner's "a"; an edited backup's order is a stated limit, SECURITY.md).
        // The arm record of each other device Home lists as armed stays, by Home's own list (ADR 0088, as amended; rounds
        // o and p, GPT-6-n.2 and o.4).
        let listedArms = Set(Heartbeat.listedOnHome(events).map(\.session))
        // The armed session live at this pass, its first rows passed over (ADR 0114).
        let seen = seenIDs ?? (overACountBudget ? storedSeenMark() : nil)
        let pinned = Self.liveSessionPins(events, liveSession: armedSessionForNewEvents())
            .union(Self.unseenPins(events, seen: seen))   // and the first wrong PINs nobody has seen (full-183)
        let victims = Set(Self.countEvictionOrder(
            events: events.map { EvictionRow(id: $0.id,
                                             at: $0.startDate,
                                             isFlood: $0.sustainedCount != nil,
                                             isAFloodsRecord: ($0.sustainedCount ?? 0) > 1,
                                             hasNoPicture: $0.isKnownToHaveNoPicture,
                                             session: $0.armedSession,
                                             isSynced: Self.countsAsSyncedAtTheEventLimit($0),   // ADR 0117
                                             isAudit: $0.isStateChange || $0.interrupted == true,
                                             isMirrored: $0.isMirrored,
                                             inFlight: uploadsInFlight[$0.id] != nil || linesHeldForTheSigner.contains($0.id)
                                                 || $0.id == spared,
                                             armsAListedDevice: listedArms.contains($0.id),
                                             // Unseen, it may show somebody else who knew the PIN (full-211, BACKLOG 290).
                                             isOwnerDisarm: $0.ownerAttributed == true && !$0.isMirrored && seen?.contains($0.id) == true,
                                             pinned: pinned.contains($0.id) || $0.id == openFloodRecord || capturesUnderWay[$0.id] != nil) },
            incidentCap: Self.maxIncidentEvents, auditCap: Self.maxAuditEvents, mirroredAuditCap: Self.maxMirroredAuditEvents))
        // Item 114: a budget still over after this pass waited for an upload, or for a line the evidence signer holds;
        // check again when it ends or is let go.
        defer {
            if !uploadsInFlight.isEmpty || !linesHeldForTheSigner.isEmpty, overACountBudget { limitsWaitForUploads = true }
        }
        guard !victims.isEmpty else { return [] }
        var removedNames: [String] = []
        var removed: [Event] = []
        events.removeAll { e in
            guard victims.contains(e.id) else { return false }
            removedNames.append(contentsOf: e.storedMediaNames)
            removed.append(e)
            return true
        }
        // This phone's own records the limit removed, for evidence signing: on disk before the log that drops them
        // (item 182; `persist`), each with what the removed row was (codex-1 on eaac8b96).
        for event in removed where !event.isMirrored { limitRemovalsAsRemoved[event.id] = event.evidenceIdentity }
        judgeWhatTheLimitTook(removed.filter { !$0.isMirrored }.map(\.id))
        // Every row the limit removes owes its journal line's retirement, whichever path asked for the pass (codex-2 on
        // 2bbc3574): kept owed until a checkpoint retires it.
        journalRetirementsOwed.formUnion(removed.lazy.map(\.id))
        let watch = evictionWatch()
        let session = armedSessionForNewEvents()   // the session live at this removal, for its report's entry (ADR 0095)
        // What the marker could count, without a thumbnail, none dropped (item 116, Q1), owed on disk: the file queue
        // writes it before the log the caller saves next, so a kill before the report runs does not lose it (item 166's
        // A1, Codex's codex-1).
        let candidates = removed.filter(\.mayBeAMissedUpload).map(Self.lightCopy)
        let owed = candidates.isEmpty ? nil : OwedReport(id: UUID(), events: candidates, watch: watch, session: session)
        if let owed { oweReport(owed) }
        if let report = onCountEviction {
            let ids = Set(removed.map(\.id))
            reportsInFlight.formUnion(ids)
            Task { @MainActor [weak self] in
                // Item 114's marker, outside this mutation, told the armed session live at the removal; once the event
                // log's reading has settled, asked as it runs (ADR 0099's decision 2).
                self?.whenTheReadingHasSettled { [weak self] in
                    guard let self else { return }
                    let added = runReport { LateReport.$removalSession.withValue(session) { report(removed, watch) } }
                    reportsInFlight.subtract(ids)
                    if let owed { retireReportsOwed([owed.id], onceSaved: added) }
                }
            }
        } else if let owed {
            unreportedEvictions.append((owed.events, owed.watch, owed.id, owed.session))   // until the engine listens
        }
        return removedNames
    }

    /// Whether a count budget is still over, which only an upload in flight leaves it (item 114): the incidents, this
    /// phone's own status entries, or other devices' (ADR 0088).
    private var overACountBudget: Bool {
        let status = events.filter { $0.isStateChange || $0.interrupted == true }
        let copies = status.lazy.filter(\.isMirrored).count
        return events.count - status.count > Self.maxIncidentEvents || status.count - copies > Self.maxAuditEvents
            || copies > Self.maxMirroredAuditEvents
    }

    /// Migrates a readable legacy log without waiting for another incident. A sealed or
    /// unreadable log is never overwritten. Unlock reconciliation enforces the same budgets.
    private func enforceCountCapsAfterLoad() {
        guard hasReadTheLog else { return }
        let before = Set(events.map(\.id))
        let removedMedia = pruneToCountCap()
        let retired = before.subtracting(events.map(\.id))
        guard !retired.isEmpty else { return }
        // Existing journal lines may already match the loaded snapshot, so recovery did
        // not touch them. Retire trimmed rows only after their absence is saved durably.
        persist(alsoRetiring: retired)
        deleteMediaNames(removedMedia)
    }

    // MARK: - Uploads in flight (item 114, from item 108's F5)

    /// Events whose upload is running now (an incident's evidence or a status entry's record),
    /// counted because a retry can overlap the response's own upload. The event limit and the
    /// storage cap leave them alone until the last upload ends.
    private var uploadsInFlight: [UUID: Int] = [:]
    /// A limit left something for an upload to finish: apply both again when the uploads end.
    private var limitsWaitForUploads = false

    /// The event limit's removals, for the engine's marker (item 114), with the watch each was made in. Called after
    /// the removal is saved, on a later turn of the main actor, so a marker the engine adds cannot re-enter it; the
    /// armed session that was live at the removal travels with the call (`LateReport.removalSession`; for the removals
    /// handed over later, the one saved with each report owed, "none" for one saved before 1.14's round j). Removals
    /// made before it is set (the trims while the log loads at launch, item
    /// 116's R6, and the reports a launch before still owed, item 166's A1) are kept and handed over when it is, and
    /// not while the reading waits.
    var onCountEviction: (([Event], Date?) -> Void)? {
        didSet { handOverUnreported() }
    }

    /// Hands the removals kept for the report to it, once it is set; each report owed is retired from disk once its
    /// report has run (item 166's A1) and a saved log has the entry it wrote (ADR 0099's decision 1).
    private func handOverUnreported() {
        // Not while the reading waits: the journal, read with the log, may still bring back a record a report is owed for
        // (codex-26), so a reading that waits again at the journal hands nothing on (round i's N4).
        guard !isWaitingForUnlock, let report = onCountEviction, !unreportedEvictions.isEmpty else { return }
        let held = unreportedEvictions
        unreportedEvictions = []
        let ids = Set(held.flatMap { $0.events.map(\.id) })
        reportsInFlight.formUnion(ids)
        Task { @MainActor [weak self] in
            // Once the event log's reading has settled, asked as they run (ADR 0099's decision 2). Each names the armed
            // session its removal was made in, saved with its report; "none" for one saved before a report had one.
            self?.whenTheReadingHasSettled { [weak self] in
                guard let self else { return }
                var added: [UUID] = []
                for batch in held {
                    added += runReport {
                        LateReport.$removalSession.withValue(batch.session ?? Event.noArmedSession) {
                            report(batch.events, batch.watch)
                        }
                    }
                }
                reportsInFlight.subtract(ids)
                retireReportsOwed(Set(held.map(\.owed)), onceSaved: added)
            }
        }
    }

    /// The removals whose marker report has not run yet: kept until the engine listens (`unreportedEvictions`), or
    /// handed to a report that runs a turn later. The marker's rule reads their account bindings, so those are kept
    /// until it has run (item 153's MAL-08).
    var removalsAwaitingReport: Set<UUID> {
        reportsInFlight.union(unreportedEvictions.flatMap { $0.events.map(\.id) })
    }

    /// The removals handed to a report that has not run yet.
    private var reportsInFlight: Set<UUID> = []

    /// The watch a removal is made in (the engine's `armedSince`), read when it is made: the report
    /// runs a turn later, and a disarm in between must not move it out of its watch (item 116, N2).
    var evictionWatch: () -> Date? = { nil }

    /// Removals no one has heard yet that the marker could count (`Event.mayBeAMissedUpload`), with
    /// their watch, without their thumbnails. Nothing else is kept, and nothing of this is dropped:
    /// bounding it lost the one loss the marker exists to report, first a large launch trim whole
    /// (item 116, P1), then an incident crowded out by status entries (Q1). It holds only events
    /// this store held a moment before, or a launch before still owed (`reportsOwed`), and only until
    /// the engine listens, when the Pro check first answers: normally seconds after launch, though
    /// nothing forces StoreKit to answer. Each carries the id of its report owed.
    private var unreportedEvictions: [(events: [Event], watch: Date?, owed: UUID, session: String?)] = []

    // MARK: - The event limit's removals, for evidence signing (item 182)

    /// The file beside the log that names this phone's own records the event limit removed, until evidence signing has
    /// accounted for them.
    static let limitRemovalsFileName = "limit-removals.json"

    /// This phone's own records the event limit removed, until the signer has accounted for them (`forgetLimitRemovals`):
    /// written beside the log before the log that drops them and read back at launch, so a kill between the two cannot
    /// make a removal by the limit look like a record that left the log some other way (item 182, the owner's "a"; the
    /// reports owed keep the same order, codex-22). The signer hears them with each write (`EvidenceSigning`). Each with
    /// what the removed row was, its start, kind and interruption, so the signer retires a record only when the row the
    /// limit removed was that record (codex-1 on eaac8b96 and c2202a26, the owner's "a").
    private(set) var limitRemovalsAsRemoved: [UUID: RecordIdentity] = [:]

    /// The IDs of the limit's removals (`limitRemovalsAsRemoved`).
    var limitRemovals: Set<UUID> { Set(limitRemovalsAsRemoved.keys) }

    /// The removals as last written to disk (nil: not known), so a log write writes them first when they differ.
    /// `ioQueue`-confined.
    nonisolated private let limitRemovalsOnDisk = QueueConfined<[UUID: RecordIdentity]?>(nil, onQueueLabelled: EventStore.ioQueueLabel)

    /// A file of removals that cannot be read and could not be set aside: never written over.
    private var limitRemovalsFrozen = false

    /// This phone's key for the removals' check, once read or made. `ioQueue`-confined.
    nonisolated private let limitRemovalsKeyRead = QueueConfined<SymmetricKey?>(nil, onQueueLabelled: EventStore.ioQueueLabel)

    private var limitRemovalsURL: URL { rootURL.appendingPathComponent(Self.limitRemovalsFileName) }

    /// Forgets the removals the signer has accounted for: retired with a signed statement, or never signed here. One
    /// whose journal line is still owed retirement stays until the line is retired, then goes, so a kill before the
    /// checkpoint cannot leave the line to bring the row back as a write that never landed (codex-1 on 995f7d98).
    func forgetLimitRemovals(_ ids: Set<UUID>) {
        let owed = ids.intersection(journalRetirementsOwed)
        limitRemovalsForgottenOnRetirement.formUnion(owed)
        let before = limitRemovalsAsRemoved.count
        for id in ids.subtracting(owed) { limitRemovalsAsRemoved[id] = nil }
        if limitRemovalsAsRemoved.count != before { saveLimitRemovals() }
    }

    /// Forgets the removals the signer accounted for whose journal lines are no longer owed retirement.
    private func forgetRemovalsNoLongerOwed() {
        let ready = limitRemovalsForgottenOnRetirement.subtracting(journalRetirementsOwed)
        guard !ready.isEmpty else { return }
        limitRemovalsForgottenOnRetirement.subtract(ready)
        forgetLimitRemovals(ready)
    }

    /// Writes the removals on the file queue, so a write asked for before a log write lands before it; the file goes once
    /// none is left. Not while the log waits for the first unlock or could not be read: no log is written then either.
    private func saveLimitRemovals() {
        guard acceptsWrites, !limitRemovalsFrozen else { return }
        let removals = limitRemovalsAsRemoved
        let url = limitRemovalsURL
        let options = writeProtection
        ioQueue.async { [weak self] in _ = self?.writeLimitRemovalsOnQueue(removals, to: url, options: options) }
    }

    /// Writes `removals`, checked with this phone's key (or removes the file when there are none), and records them as
    /// what is on disk; false when that failed, the key's read too. The log is written all the same: signing never
    /// holds the log up. A removal that never reached the disk can only be named gone after a kill, never a record that
    /// left otherwise named retired (ADR 0066).
    nonisolated private func writeLimitRemovalsOnQueue(_ removals: [UUID: RecordIdentity], to url: URL,
                                                       options: Data.WritingOptions) -> Bool {
        do {
            if removals.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            } else {
                guard let key = limitRemovalsKeyOnQueue() else { throw CocoaError(.fileWriteNoPermission) }
                try Self.limitRemovalsData(removals, key: key).write(to: url, options: options)
            }
            limitRemovalsOnDisk.set(removals)
            return true
        } catch {
            Log.store.error("Failed to save the limit's removals: \(Log.ref(error), privacy: .public)")
            return false
        }
    }

    /// At launch and after the unlock's reload, before the journal's recovery, whose log write writes them (codex-3 on
    /// 73441cbe): the removals not yet accounted for, as far as this phone's key vouches for them (codex-1 on 73441cbe,
    /// the owner's "1 - a"). A file that cannot be read, or whose check does not hold with the key (edited, or made with a
    /// key this phone does not have, as after a restore onto another iPhone), is set aside, never taken for none and
    /// written over: the signer names its signed records gone, never retired. One sealed while the phone is locked makes
    /// the reading wait (ADR 0090).
    private func loadLimitRemovals() {
        guard acceptsWrites else { return }
        let url = limitRemovalsURL
        var stored: [UUID: RecordIdentity] = [:]
        switch ProtectedFile.read(url, protectedDataAvailable: protectedDataAvailable) {
        case .nothing: break
        case .sealed:
            waitForUnlockForAFileReadWithTheLog()   // never taken for damaged while the phone is locked (item 242's A11)
            return
        case .bytes(let data):
            if let key = limitRemovalsKey(create: false), let checked = Self.limitRemovals(in: data, key: key) {
                stored = checked
            } else {
                setLimitRemovalsAside(url)
            }
        case .unreadable, .notAPlainFile:
            setLimitRemovalsAside(url)
        }
        if !limitRemovalsFrozen {
            let onDisk = stored
            ioQueue.async { [weak self] in self?.limitRemovalsOnDisk.set(onDisk) }
        }
        limitRemovalsAsRemoved.merge(stored) { inMemory, _ in inMemory }
        if limitRemovalsAsRemoved != stored { saveLimitRemovals() }
    }

    /// After the journal's recovery: a record the log holds was not removed after all (a kill before the log's write),
    /// unless only an iCloud copy holds its ID.
    private func dropLimitRemovalsHeld() {
        guard acceptsWrites else { return }
        let before = limitRemovalsAsRemoved.count
        for event in events where !event.isMirrored { limitRemovalsAsRemoved[event.id] = nil }
        if limitRemovalsAsRemoved.count != before { saveLimitRemovals() }
    }

    private func setLimitRemovalsAside(_ url: URL) {
        let backup = Self.setAsideURL(for: url)   // a name not yet taken (item 220's defect 4)
        if (try? fileManager.moveItem(at: url, to: backup)) == nil {
            limitRemovalsFrozen = true
            Log.store.fault("limit-removals.json unreadable or unchecked and could not be set aside; it is not written over")
        } else {
            Log.store.error("limit-removals.json unreadable or unchecked; preserved as \(backup.lastPathComponent, privacy: .public)")
        }
    }

    /// This phone's key for the removals' check, made at the first write that needs it. `ioQueue`-confined.
    nonisolated private func limitRemovalsKeyOnQueue() -> SymmetricKey? {
        if let read = limitRemovalsKeyRead.get() { return read }
        let key = limitRemovalsKey(create: true)
        limitRemovalsKeyRead.set(key)
        return key
    }

    /// The key that checks the removals' file: this phone's, kept in the keychain for this device only
    /// (`KeychainService.limitRemovalsKey`), or this store's test key (`switchesForTesting`), whose nil means no key.
    nonisolated func limitRemovalsKey(create: Bool) -> SymmetricKey? {
        #if DEBUG
        if let key = switchesForTesting.limitRemovalsKey { return key(create) }
        #endif
        return KeychainService.limitRemovalsKey(create: create)
    }

    /// The removals' file: each removal, by ID ascending, with what the removed row was, and their check, an HMAC-SHA256
    /// with this phone's key, so an edited backup restored can neither add a record to them (codex-1 on 73441cbe) nor
    /// change what a removed row was (codex-1 on eaac8b96 and c2202a26). A file of an earlier form does not read: set
    /// aside, its records are named gone.
    private struct CheckedLimitRemovals: Codable {
        let removals: [LimitRemoval]
        let check: Data
    }

    /// One of the removals in their file: the ID, and the removed row's start, kind and interruption.
    private struct LimitRemoval: Codable {
        let id: UUID
        let start: Int64?
        let kind: String?
        /// True for an interruption record; left out otherwise.
        let interrupted: Bool?
    }

    /// The removals' file holding `removals`, checked with `key`.
    nonisolated static func limitRemovalsData(_ removals: [UUID: RecordIdentity], key: SymmetricKey) throws -> Data {
        let sorted = removals.sorted { $0.key.uuidString < $1.key.uuidString }
            .map { LimitRemoval(id: $0.key, start: $0.value.start, kind: $0.value.kind,
                                interrupted: $0.value.interrupted ? true : nil) }
        let check = Data(HMAC<SHA256>.authenticationCode(for: limitRemovalsCheckInput(sorted), using: key))
        return try JSONEncoder().encode(CheckedLimitRemovals(removals: sorted, check: check))
    }

    /// The removals `data` holds when it is the removals' file and its check holds with `key`; nil otherwise.
    nonisolated static func limitRemovals(in data: Data, key: SymmetricKey) -> [UUID: RecordIdentity]? {
        guard let file = try? StoredJSON.decode(CheckedLimitRemovals.self, from: data),
              HMAC<SHA256>.isValidAuthenticationCode(file.check, authenticating: limitRemovalsCheckInput(file.removals),
                                                     using: key) else { return nil }
        return Dictionary(file.removals.map { ($0.id, RecordIdentity(start: $0.start, kind: $0.kind,
                                                                     interrupted: $0.interrupted == true)) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// What the check covers: this file's use of the key and its form, then each removal in the file's order, one a line:
    /// its ID, its start or "-", its kind's bytes in base64 or "-", and 1 for an interruption record or 0.
    nonisolated private static func limitRemovalsCheckInput(_ removals: [LimitRemoval]) -> Data {
        let lines = removals.map { removal in
            [removal.id.uuidString, removal.start.map(String.init) ?? "-",
             removal.kind.map { Data($0.utf8).base64EncodedString() } ?? "-", removal.interrupted == true ? "1" : "0"]
                .joined(separator: " ")
        }
        return Data((["malinois limit removals 3"] + lines).joined(separator: "\n").utf8)
    }

    // MARK: - Reports owed (item 166's A1)

    /// The file beside the log that holds the event limit's reports still owed.
    static let reportsOwedFileName = "reports-owed.json"

    /// A removal the marker's report has not heard yet: what it could count (light copies) and the watch it was made in.
    /// Written beside the log before the log that drops its events, kept until its report has run, and read back at
    /// launch, so a kill before the report runs does not lose it (item 166's A1, Codex's codex-1).
    private struct OwedReport: Codable, Equatable {
        let id: UUID
        let events: [Event]
        let watch: Date?
        /// The armed session live at the removal, which its entry names (ADR 0099's decision 2); "none" with none live,
        /// and nil in a report saved before 1.14's round j or by a store no engine has told of its armed sessions.
        let session: String?
    }

    /// The reports owed, as written beside the log.
    private var reportsOwed: [OwedReport] = []

    /// The reports owed as last written to disk (nil: not known, before they are read or after a file that could not be
    /// set aside), so a log write can check its reports are there first (`persist`, codex-22). `ioQueue`-confined.
    nonisolated private let reportsOwedOnDisk = QueueConfined<[OwedReport]?>(nil, onQueueLabelled: EventStore.ioQueueLabel)

    /// An unreadable file of reports owed that could not be set aside: never written over, and no log that drops an event
    /// whose report is owed is written either.
    private var reportsOwedFrozen = false

    private var reportsOwedURL: URL { rootURL.appendingPathComponent(Self.reportsOwedFileName) }

    private func oweReport(_ owed: OwedReport) {
        reportsOwed.append(owed)
        saveReportsOwed()
    }

    /// Drops the reports owed `ids`, and saves what is still owed. While their file is frozen nothing of them is saved, and
    /// a log write that dropped an event one of them named was refused (`persist`): the log is written again now, so that
    /// write's records reach the disk without waiting for a later one (chain j; the second documents sweep's K3).
    private func retireReportsOwed(_ ids: Set<UUID>) {
        let before = reportsOwed.count
        reportsOwed.removeAll { ids.contains($0.id) }
        guard reportsOwed.count != before else { return }
        if reportsOwedFrozen { persist() } else { saveReportsOwed() }
    }

    /// The records of this phone's that a removal's report adds while it runs: its "removed to make room" entry, when the
    /// marker's allowance writes one (`runReport`). Nil while no report runs.
    private var addedByTheReport: [UUID]?

    /// The marker the engine wrote in this run whose entry is not saved yet (round j2; the owner's "a" on the second
    /// documents sweep's K2): it stands for the allowance until a saved log has the entry, when the engine's stored
    /// marker takes it. In memory only, so a stop before the save leaves the allowance unspent, and the report owed,
    /// handed over again at the next launch, writes the entry then.
    var unsavedRemovalMarker: (at: Date, watch: Date?)?

    /// The records the reports still owed name: their account bindings stay through a pruning until the report owed is
    /// retired, since its next run reads them (round j2; the owner's "a" on the second documents sweep's K2).
    var recordsNamedByReportsOwed: Set<UUID> {
        Set(reportsOwed.lazy.flatMap { $0.events.map(\.id) })
    }

    /// Runs a removal's report and answers the records it added, which its report owed waits for.
    private func runReport(_ report: () -> Void) -> [UUID] {
        let outer = addedByTheReport
        addedByTheReport = []
        report()
        let added = addedByTheReport ?? []
        addedByTheReport = outer.map { $0 + added }
        return added
    }

    /// Retires the reports owed `ids` once a saved log has every record their reports added, at once where they added
    /// none: a report owed goes only by a saved log that has its entry, never because the entry is in memory (ADR 0099's
    /// decision 1; round j2, the owner's "a" on the documents sweep's J3). One whose entry is never saved in this run
    /// stays owed, and is handed over again at the next launch.
    private func retireReportsOwed(_ ids: Set<UUID>, onceSaved added: [UUID]) {
        // While their file is frozen the reports owed never reach disk, and a log write that drops an event they name is
        // refused while they are owed: they are retired once their report has run, and the log written then, so the
        // log's writes go on (the second documents sweep's K3).
        guard !reportsOwedFrozen, let first = added.first else { retireReportsOwed(ids); return }
        whenOnDisk(first) { [weak self] in self?.retireReportsOwed(ids, onceSaved: Array(added.dropFirst())) }
    }

    /// Writes the reports owed on the file queue, so a write asked for before a log write lands before it; the file goes
    /// once none is owed. Not while the log waits for the first unlock (the file may be there, unread) or could not be
    /// read: the log is not written then either, so nothing it held is gone from disk. A write that fails is tried again
    /// by the next log write, which waits for it (`persist`, codex-22).
    private func saveReportsOwed() {
        guard acceptsWrites, !reportsOwedFrozen else { return }
        let owed = reportsOwed
        let url = reportsOwedURL
        let options = writeProtection
        ioQueue.async { [weak self] in _ = self?.writeReportsOwedOnQueue(owed, to: url, options: options) }
    }

    /// Writes `owed` (or removes the file when none is owed) and records it as what is on disk; false when that failed.
    nonisolated private func writeReportsOwedOnQueue(_ owed: [OwedReport], to url: URL, options: Data.WritingOptions) -> Bool {
        do {
            if owed.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            } else {
                try JSONEncoder().encode(owed).write(to: url, options: options)
            }
            reportsOwedOnDisk.set(owed)
            return true
        } catch {
            Log.store.error("Failed to save the reports owed: \(Log.ref(error), privacy: .public) \(error, privacy: .private)")
            return false
        }
    }

    /// At launch and after the unlock reload, before the journal's recovery and the log's trims, which may owe reports of
    /// their own and write the file (codex-22): the reports a launch before still owed, kept for the report as the launch
    /// trims are (`handOverUnreported`). A file that cannot be read is set aside, never taken for none and written over;
    /// one sealed while the phone is locked makes the reading wait (ADR 0090).
    private func loadReportsOwed() {
        guard !isWaitingForUnlock else { return }
        let url = reportsOwedURL
        var stored: [OwedReport] = []
        switch ProtectedFile.read(url, protectedDataAvailable: protectedDataAvailable) {
        case .nothing: break
        case .sealed:
            waitForUnlockForAFileReadWithTheLog()   // never taken for damaged while the phone is locked (item 242's A11)
            return
        case .bytes(let data):
            if let decoded = try? StoredJSON.decode([OwedReport].self, from: data) {
                // A copy saved with the old mark is of a record that stays: no upload missed (ADR 0097's decision 5); an arm
                // among them leaves the trim list (decision 6).
                forgetTrimsOfArmsWithTheOldMark(decoded.flatMap(\.events))
                stored = decoded.map { OwedReport(id: $0.id, events: $0.events.map(\.readingTheOldBackupMark), watch: $0.watch,
                                                  session: $0.session) }
            } else {
                setReportsOwedAside(url)
            }
        case .unreadable, .notAPlainFile:
            setReportsOwedAside(url)
        }
        if !reportsOwedFrozen {
            let onDisk = stored
            ioQueue.async { [weak self] in self?.reportsOwedOnDisk.set(onDisk) }
        }
        let known = Set(reportsOwed.map(\.id))
        for report in stored where !known.contains(report.id) {
            reportsOwed.append(report)
            unreportedEvictions.append((report.events, report.watch, report.id, report.session))
        }
        dropReportsOwedForEventsHeld()
        if reportsOwed != stored { saveReportsOwed() }
        // Handed over only after the journal's recovery (codex-26): a report listening at an unlock would otherwise get one
        // for an incident the recovery then brings back (`reloadAfterUnlock` hands them over once it has run).
    }

    /// The journal can bring back an event a report is owed for: it is not lost, so its report is no longer owed.
    private func dropReportsOwedForEventsHeld() {
        let held = Set(events.map(\.id))
        guard reportsOwed.contains(where: { $0.events.contains { held.contains($0.id) } }) else { return }
        reportsOwed = reportsOwed.compactMap { report in
            let gone = report.events.filter { !held.contains($0.id) }
            return gone.isEmpty ? nil : OwedReport(id: report.id, events: gone, watch: report.watch, session: report.session)
        }
        let kept = Dictionary(reportsOwed.map { ($0.id, $0.events) }, uniquingKeysWith: { first, _ in first })
        unreportedEvictions = unreportedEvictions.compactMap { batch in
            kept[batch.owed].map { ($0, batch.watch, batch.owed, batch.session) }
        }
        saveReportsOwed()
    }

    /// An unreadable file of reports owed, kept aside as a damaged log is (`setAside`): the reports start afresh. If it
    /// cannot even be moved, it is never written over, and a log that would drop an event whose report is owed waits.
    private func setReportsOwedAside(_ url: URL) {
        let backup = Self.setAsideURL(for: url)   // a name not yet taken (item 220's defect 4)
        #if DEBUG
        let moved = !switchesForTesting.reportsOwedSetAsideFails && (try? fileManager.moveItem(at: url, to: backup)) != nil
        #else
        let moved = (try? fileManager.moveItem(at: url, to: backup)) != nil
        #endif
        if !moved {
            reportsOwedFrozen = true
            Log.store.fault("reports-owed.json unreadable and could not be set aside; it is not written over")
        } else {
            Log.store.error("reports-owed.json unreadable; preserved as \(backup.lastPathComponent, privacy: .public)")
        }
    }

    /// A lighter copy for the marker's rule, which reads none of the evidence: the thumbnail and the
    /// Vision trace go; the motion and sound traces cannot be cleared and stay (at most 60 and 30
    /// samples as the monitors record them; a log written otherwise is not checked).
    nonisolated private static func lightCopy(_ event: Event) -> Event {
        var lite = event
        lite.thumbnailData = nil
        lite.visionTrace = nil
        return lite
    }

    /// Whether an event added now is to stay on this phone: recorded while iCloud backup is off (item 115), or while the
    /// backup switch cannot be read, the settings waiting for the unlock (ADR 0097); the engine supplies it. Such an
    /// event is marked `keptLocal` and never uploads.
    var keepsNewEventsLocal: () -> Bool = { false }

    /// What a record added now says of its armed session (ADR 0095): the ID of the live session's "armed" entry, or
    /// `Event.noArmedSession`; the engine supplies it. Nil, with no engine, and the record names nothing.
    var armedSessionForNewEvents: () -> String? = { nil }
    /// The record of the flood that goes on, which counts its trips: the event limit never takes it (117e; BACKLOG 290). What was counted after it had gone
    /// would be nowhere in the log. Once the flood is over it goes with the floods.
    var openFloodRecord: UUID?
    /// The records whose photo or clip is being taken now, and by how many captures: the event limit never takes them (BACKLOG 290). What a capture brings, and
    /// what joined it meanwhile, would have no record to go to. In memory alone, as a capture is. (`captureBegins`, `captureEnds`.)
    var capturesUnderWay: [UUID: Int] = [:]

    /// Told of each camera file stored for one of this phone's records, with its size: the engine counts the armed
    /// session's files for iCloud (ADR 0114).
    var onFirstHandMediaStored: (Event, Int64) -> Void = { _, _ in }

    /// Marks an event's upload as running: an incident's evidence, or a status entry's record
    /// (item 116, R5).
    func beginUpload(_ id: UUID) { uploadsInFlight[id, default: 0] += 1 }

    /// Ends one upload of the event. Once none are left, limits that waited for one apply again.
    func endUpload(_ id: UUID) {
        guard let running = uploadsInFlight[id] else { return }
        uploadsInFlight[id] = running > 1 ? running - 1 : nil
        guard uploadsInFlight.isEmpty else { return }
        applyLimitsThatWaited()
    }

    /// The limits again, when they waited for an upload or a held line; nothing when they did not wait.
    private func applyLimitsThatWaited() {
        guard limitsWaitForUploads else { return }
        limitsWaitForUploads = false
        let removedMedia = pruneToCountCap()
        persist()
        deleteMediaNames(removedMedia)   // after the checkpoint (34.H4), as in add()
        scheduleByteCapPrune()
    }

    /// The evidence signer's lines still owed their note (item 182; codex-3 on ba2e282e, the owner's "a"): the limit takes
    /// none of them, as it takes no record whose upload is running, so none leaves the log before the signer notes it
    /// written, and the limit's removal of one shows the log held it.
    private(set) var linesHeldForTheSigner: Set<UUID> = []

    /// Whether the evidence signer has named the lines it owes in this run, which it does once at its file's first read,
    /// none or some, once the keys its file lost are dealt with: until then the bindings' pruning waits, those lines'
    /// bindings being what their next writing reads (ADR 0098's decision 5).
    private(set) var signerHasNamedItsLines = false

    /// Told once, when the evidence signer first names the lines it owes (`signerHasNamedItsLines`): the cloud coordinator
    /// prunes the bindings then, where the log is read, so a pruning the launch had to leave does not wait for the app's
    /// next foreground (item 252's round j4: gemini-4-neon-j.1, gpt6.2-astra-j.2).
    var onSignerNamedItsLines: (() -> Void)?

    /// Holds `ids`, the signer's owed lines, from the limit, in place of those held before; once one is let go, limits
    /// that waited apply again. The first call tells `onSignerNamedItsLines`.
    func holdLinesForTheSigner(_ ids: Set<UUID>) {
        let letGo = !linesHeldForTheSigner.isSubset(of: ids)
        let firstNaming = !signerHasNamedItsLines
        linesHeldForTheSigner = ids
        signerHasNamedItsLines = true
        if letGo { applyLimitsThatWaited() }
        if firstNaming { onSignerNamedItsLines?() }
    }

    /// This phone's own records on disk, in the log as read at the launch or the unlock's reload and in the journal's
    /// lines then read, and in each saved write since, never what is only in memory: the Deletes' notes are read against
    /// it, and `whenOnDisk` waits on it, for a settings reset's note and a report owed (ADR 0099's decision 1).
    private(set) var idsOnDisk: Set<UUID> = []

    /// Whether the log, as first read in this run with the journal's lines, had records from before the run's wait (ADR
    /// 0099's decision 3); nil until it is read, and never decided while the reading waits, when none of the log's
    /// records is in memory (round j2).
    private var firstReadHadHistory: Bool?

    /// Work that waits for the event log's reading to settle (ADR 0099's decision 2): the removals' reports, the count
    /// limit's own among them, the Deletes' entries owed and a settings reset's record. Drained by the reload that ends
    /// with the reading settled, each item asking again when it runs.
    private var waitingForTheReading: [@MainActor () -> Void] = []

    /// Work owed once this phone's own record is on disk, by ID (ADR 0099's decision 1): a settings reset's note, and a
    /// report owed, retired once the entry its report wrote is saved (round j2).
    private var waitingForTheDisk: [UUID: [@MainActor () -> Void]] = [:]

    /// Runs `work` now, unless the event log's reading waits: then once it has settled (ADR 0099's decision 2). Asked when
    /// the work runs, not only when it is scheduled, so a wait begun in between holds it.
    func whenTheReadingHasSettled(_ work: @escaping @MainActor () -> Void) {
        if isWaitingForUnlock { waitingForTheReading.append(work) } else { work() }
    }

    /// Runs `work` once this phone's own record `id` is on disk (`idsOnDisk`): now where it is, else at the saved write
    /// that has it (ADR 0099's decision 1).
    func whenOnDisk(_ id: UUID, _ work: @escaping @MainActor () -> Void) {
        if idsOnDisk.contains(id) { work() } else { waitingForTheDisk[id, default: []].append(work) }
    }

    /// A saved write landed: its records are on disk, and the work that waited for them runs.
    fileprivate func noteOnDisk(_ stored: Set<UUID>) {
        idsOnDisk.formUnion(stored)
        for id in stored {
            guard let work = waitingForTheDisk.removeValue(forKey: id) else { continue }
            work.forEach { $0() }
        }
    }

    /// The reading has settled: what waited for it is asked again, a turn later, so a wait begun meanwhile holds it.
    fileprivate func drainWhatWaitedForTheReading() {
        guard !waitingForTheReading.isEmpty else { return }
        let waited = waitingForTheReading
        waitingForTheReading = []
        Task { @MainActor [weak self] in
            guard let self else { return }
            for work in waited { whenTheReadingHasSettled(work) }
        }
    }

    /// Whether an upload of the event is running.
    func isUploading(_ id: UUID) -> Bool { uploadsInFlight[id] != nil }

    /// The events whose uploads are running: their account bindings are kept (item 153's MAL-08).
    var uploadsUnderWay: Set<UUID> { Set(uploadsInFlight.keys) }

    private var byteCapPruneRunning = false
    private var byteCapPruneRepeat = false

    /// Debounced trigger for the byte-cap prune. Kept OFF the trigger path (F-19): the
    /// prune stats up to ~1000 media files, which must not delay the sub-second fact push
    /// at capture time. Exactly one runner at a time; an add() that lands during a pass
    /// requests one more pass afterward, so nothing is missed and nothing runs twice (R-08).
    /// Also requested by every write that attaches media (`update`, recovery; Codex's V3).
    private func scheduleByteCapPrune() {
        if byteCapPruneRunning { byteCapPruneRepeat = true; return }
        byteCapPruneRunning = true
        Task { @MainActor in
            repeat {
                self.byteCapPruneRepeat = false
                await self.pruneMediaBytes()
            } while self.byteCapPruneRepeat
            self.byteCapPruneRunning = false
        }
    }

    /// Frees storage until on-disk media is under the byte budget, dropping flood media
    /// before genuine (the pure `mediaEvictionOrder`). The expensive part — statting
    /// every media file — runs off the main actor; only the decision + the in-memory
    /// mutation happen on it. An event that changed while its files were measured (a late
    /// capture attached, its upload reopened) is left for the next pass, which judges it as it
    /// is now (item 140, A1).
    private func pruneMediaBytes() async {
        // Not while the reading waits or the log is frozen: no write could drop the names it would take (ADR 0091:
        // GPT-6-c1). A pass after the reading has settled judges the media then.
        guard acceptsWrites else { return }
        let dir = mediaDirectory
        let snapshot = events.map { (id: $0.id,
                                     isFlood: $0.sustainedCount != nil,
                                     isSynced: $0.cloudSyncState == .synced && $0.filesStayOnThisPhone != true,
                                     media: $0.storedMediaNames, camera: $0.storedCameraNames) }
        let neverUploaded = Set(events.filter { $0.filesStayOnThisPhone == true }.map(\.id))   // ADR 0114
        var budget = Self.maxMediaBytes
        #if DEBUG
        if let mediaBudgetForTesting { budget = mediaBudgetForTesting }
        #endif
        let inFlight = Set(uploadsInFlight.keys)   // item 114: an upload's media waits for it to end
        let (evict, discarded, waited) = await Task.detached { () -> (Set<UUID>, Set<UUID>, Bool) in
            func size(_ name: String) -> Int64 {
                // A name that is not a plain file name names no file of the log's (item 187).
                guard let file = EventStore.mediaFile(named: name, in: dir) else { return 0 }
                let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
                return (attrs?[.size] as? Int64) ?? 0
            }
            // A still counts toward the limit and is never removed: it goes only with its record (ADR 0117).
            let stills = snapshot.map { row in row.media.filter { !row.camera.contains($0) }.reduce(Int64(0)) { $0 + size($1) } }
            let sizes = snapshot.map { (id: $0.id, isFlood: $0.isFlood, isSynced: $0.isSynced,
                                        bytes: $0.camera.reduce(Int64(0)) { $0 + size($1) }) }
            let stillBytes = zip(snapshot, stills).reduce(Int64(0)) { inFlight.contains($1.0.id) ? $0 : $0 + $1.1 }
            let order = EventStore.mediaEvictionOrder(sizes: sizes, budget: budget, inFlight: inFlight,
                                                      neverUploaded: neverUploaded, stillBytes: stillBytes)
            let waited = !inFlight.isEmpty && sizes.reduce(Int64(0)) { $0 + $1.bytes } + stills.reduce(0, +) > budget
            return (order.evict, order.discardedBeforeUpload, waited)
        }.value
        #if DEBUG
        if let mediaMeasuredForTesting { await mediaMeasuredForTesting() }
        #endif
        if waited {
            // Over budget only with an upload's media: check again when it ends. If it ended while
            // the files were measured, nothing is left to call back: look again now (item 116, R7).
            if uploadsInFlight.isEmpty { byteCapPruneRepeat = true } else { limitsWaitForUploads = true }
        }
        guard !evict.isEmpty else { return }
        if !discarded.isEmpty {
            Log.store.warning("Size limit: chose for removal the media of \(discarded.count, privacy: .public) event(s) whose record is not synced or whose files stay on this phone")
        }
        let measured = Dictionary(snapshot.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var names: [String] = []
        for idx in events.indices where evict.contains(events[idx].id) {
            // An upload that began while the files were measured keeps its media (item 114).
            guard uploadsInFlight[events[idx].id] == nil else { limitsWaitForUploads = true; continue }
            // Not as measured: a late capture attached, its upload reopened. Deleting now would take
            // evidence that never uploaded, unmarked; the next pass judges it as it is (item 140, A1).
            let now = events[idx]
            guard let was = measured[now.id],
                  was.media == now.storedMediaNames,
                  was.isSynced == (now.cloudSyncState == .synced && now.filesStayOnThisPhone != true),
                  was.isFlood == (now.sustainedCount != nil) else {
                byteCapPruneRepeat = true
                continue
            }
            names.append(contentsOf: events[idx].storedCameraNames)   // never the Vision still (ADR 0117)
            events[idx].mediaFilename = nil
            events[idx].secondaryMediaFilename = nil
            // The badge and detail view must not read a later meta-only retry as everything
            // having made it (34.H5): a capture none of whose files is known to have reached iCloud
            // (item 166's codex-23: part of a capture there keeps its download) is marked lost
            // once iCloud, asked at the engine's sweep, holds none of them (codex-24).
            if discarded.contains(events[idx].id), (events[idx].uploadedMedia ?? []).isEmpty {
                if discardNeedsCheck(events[idx]), events[idx].filesStayOnThisPhone != true {
                    events[idx].mediaDiscardUnchecked = true
                } else {
                    events[idx].mediaDiscarded = true   // it can never have gone up: lost, as before
                    // A marked record already synced goes up again, so iCloud and the other devices learn the loss
                    // (ADR 0114).
                    if events[idx].filesStayOnThisPhone == true, events[idx].cloudSyncState == .synced {
                        events[idx].cloudSyncState = .pending
                    }
                }
            }
        }
        persist()
        deleteMediaNames(names)   // after the checkpoint (34.H4): references drop before files
    }

    /// The size limit's budget for the photos and clips the log names: 2 GB, or a test's own.
    var mediaBudget: Int64 {
        #if DEBUG
        if let mediaBudgetForTesting { return mediaBudgetForTesting }
        #endif
        return Self.maxMediaBytes
    }

    /// The names of the photos and clips the event log names now, every event's.
    var storedMediaNamesNow: [String] { events.flatMap(\.storedMediaNames) }

    /// The photos and clips the event log names, in bytes, each file's size as the size limit measures it, every event's
    /// included, an upload's under way too; with the names measured, so a caller can tell whether a capture was saved
    /// while the files were measured (BACKLOG 233 (b): a download is added only if it fits with them). The files are
    /// measured off the main actor.
    func measureStoredMedia() async -> (names: [String], bytes: Int64) {
        let dir = mediaDirectory
        let names = storedMediaNamesNow
        let bytes = await Task.detached { () -> Int64 in
            names.reduce(Int64(0)) { total, name in total + EventStore.mediaFileSize(named: name, in: dir) }
        }.value
        #if DEBUG
        if let downloadMeasuredForTesting { await downloadMeasuredForTesting() }
        #endif
        return (names, bytes)
    }

    /// The size of the file the log names `name`, as the size limit reads it; 0 for none.
    nonisolated static func mediaFileSize(named name: String, in dir: URL) -> Int64 {
        guard let file = mediaFile(named: name, in: dir),
              let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int64 else { return 0 }
        return max(0, size)
    }

    private func deleteMedia(for events: [Event]) {
        deleteMediaNames(events.flatMap(\.storedMediaNames))
    }

    /// Deletes media files on the ioQueue — off the main actor, consistent with the
    /// rest of the store's file I/O. Every limit and eviction deletes through here, and a file a
    /// set-aside log may refer to is kept (item 120, Codex's V1; ADR 0048): the journal and an
    /// attachment intent can bring an event back, with its photo, after its log was set aside,
    /// and the limits would then delete evidence the set-aside log keeps. A file goes only once a
    /// write that drops its reference was made and has succeeded (item 165's A1; ADR 0091).
    private func deleteMediaNames(_ names: [String]) {
        guard !names.isEmpty else { return }
        // No write is made while the reading waits or the log is frozen, so none dropped their names: the log on disk may
        // still name them (ADR 0091: GPT-6-c1).
        let written = acceptsWrites
        ioQueue.async { [self] in
            // Only once the log that drops them is down (34.H4): after a failed write, or none, the log on disk still names
            // them, so they wait for the next write that succeeds (item 165's A1). The queue is serial, so the flag is the
            // outcome of the write each caller queued just before.
            if persistFailedOnQueue.get() || !written {
                mediaOwedDeletion.update { $0.formUnion(names) }
                return
            }
            removeMediaOnQueue(names)
        }
    }

    /// Deletes media files, on `ioQueue`, except those a set-aside log may refer to, and never by a name that is not a
    /// plain file name (`mediaFile(named:in:)`, item 187): such a name names no file of the log's. Only a plain file
    /// goes, and none while the media folder is not a real folder (item 218's Codex-1, Claude's inventory of its shape):
    /// a folder an edited backup put under a photo's name went with everything in it, and a link in the media folder's
    /// place was followed into another folder.
    nonisolated private func removeMediaOnQueue(_ names: [String]) {
        let dir = Self.mediaDirectoryURL(in: root)
        guard Self.realDirectory(dir) else {
            if !names.isEmpty { Log.store.fault("Deleted no media: the media folder is not a real folder") }
            return
        }
        let kept = Self.mediaNamesSetAsideLogsMayReference(names, in: Self.ensured(root))
        if !kept.isEmpty {
            Log.store.info("Kept \(kept.count, privacy: .public) media file(s) a set-aside log refers to")
        }
        var refused = 0
        for name in names where !kept.contains(name) {
            guard let file = Self.mediaFile(named: name, in: dir), Self.isPlainFileOrNothing(file) else {
                refused += 1
                continue
            }
            try? FileManager.default.removeItem(at: file)
        }
        if refused > 0 {
            Log.store.fault("Deleted no file for \(refused, privacy: .public) media name(s) that name no plain file")
        }
    }

    /// After a write that succeeded, on `ioQueue`: the media owed deletion (item 165's A1) that the log just written no
    /// longer names goes now.
    nonisolated private func removeMediaOwedDeletion(notNamedIn snapshot: [Event]) {
        let waiting = mediaOwedDeletion.get()
        guard !waiting.isEmpty else { return }
        let named = Set(snapshot.flatMap(\.storedMediaNames))
        let owed = waiting.subtracting(named)
        mediaOwedDeletion.set([])
        removeMediaOnQueue(Array(owed))
    }

    /// Which of `names` a set-aside event log (`events.corrupt-*`) may refer to: each name whose
    /// bytes appear in one, and all of them when the folder or a set-aside log cannot be read. A
    /// set-aside log does not decode, so its bytes are searched (item 120, V1).
    /// They are searched as written and with a JSON escape read (item 230: `SetAsideLog.searchForms`), since
    /// the log's screen decodes its records. That finds every spelling of a name the store gives
    /// (`isStoredMediaName`), which is the only kind a set-aside log names (item 231's Codex-10). A name of
    /// another form that a log's bytes happen to have is still kept here, which is more than that rule asks:
    /// this search never removes, and the limits' removals ask it for any name a row of the log has.
    /// Only a plain file is opened (item 218's rule for Codex-1, which this search had been left out of): a link
    /// or a folder under a set-aside log's name is not read, wherever it leads, and keeps every name, as an entry
    /// that cannot be read does.
    nonisolated static func mediaNamesSetAsideLogsMayReference(_ names: [String], in root: URL) -> Set<String> {
        mediaNamesSetAsideLogsReference(names, in: root) ?? Set(names)
    }

    /// The search behind `mediaNamesSetAsideLogsMayReference`: which of `names` appear in a set-aside log's bytes, and
    /// nil where that one answers every name, because the folder, or an entry named like a set-aside log, cannot be
    /// read as a plain file. A set-aside log's Delete asks this one, to say that it could not tell which photos and
    /// clips were only the deleted log's (item 227's DS-5).
    nonisolated static func mediaNamesSetAsideLogsReference(_ names: [String], in root: URL) -> Set<String>? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: root.path) else { return nil }
        var kept: Set<String> = []
        for entry in entries where entry.hasPrefix("events.corrupt-") {
            let url = root.appendingPathComponent(entry)
            guard isPlainFile(url), let data = try? Data(contentsOf: url) else { return nil }
            let forms = SetAsideLog.searchForms(of: data)
            for name in names where !kept.contains(name) && SetAsideLog.names(name, in: forms) {
                kept.insert(name)
            }
        }
        return kept
    }

    /// Launch-time reconciliation of the Media directory against the log (39.R1.6 + 31.F14):
    /// deletes files no event references — true leaks: a cadence still whose record was
    /// evicted before its update landed (before the newest-event exemption), a byte-prune
    /// deletion that failed (`deleteMediaNames` is best-effort `try?`), a B3-era stray. They
    /// are invisible to the byte cap (it stats only referenced names) and to the UI, so they
    /// accumulate without bound.
    ///
    /// Refusals, because deleting evidence by mistake is the one unforgivable failure here:
    /// runs only when this launch decoded the log (`hasReadTheLog` — an empty or partial
    /// in-memory log must never be treated as the truth about the disk), refuses wholesale
    /// while any `events.corrupt-*.json` backup exists or the folder cannot be listed (after a
    /// corruption, unreferenced media may be real evidence whose metadata was lost — the F-11
    /// backup is the tombstone that says so, and since item 120 it is never deleted
    /// automatically, so true leaks stay too), touches only files this store named (UUID basenames, the tmp sweeper's
    /// P3 lesson), and only past an age floor — a capture is stored moments before its event
    /// update lands, and the sweep must never race that window. Unresolved attachment
    /// intents additionally suspend sweeping until recovery/checkpoint or bounded aging. The rule itself is pure
    /// (`orphanedMediaNames`).
    private func sweepOrphanedMedia() {
        guard hasReadTheLog else { return }
        let inMemoryReferences = Set(events.flatMap(\.storedMediaNames))
        ioQueue.async { [self, storeRoot = root] in
            // Recovery may have changed memory while its atomic log replacement failed.
            // Only the snapshot actually on disk can authorize retirement. This read and
            // the checkpoint's sync run on the metadata writer's serial queue.
            let logURL = storeRoot.appendingPathComponent("events.json")
            guard let data = try? Data(contentsOf: logURL),
                  let persisted = try? StoredJSON.decode([Event].self, from: data) else { return }
            checkpointAttachments(persistedSnapshot: persisted, cleanLoad: true, logURL: logURL,
                                  protectedReferences: inMemoryReferences)
            let referenced = inMemoryReferences.union(persisted.flatMap(\.storedMediaNames))
            let pending = storeRoot.appendingPathComponent("MediaAttachments")
            // Anything under the folder's name but nothing: a link that cannot be reached is not "no folder" (item 224's
            // point 11), and `attachmentFiles` reads a real folder only.
            if ProtectedFile.look(at: pending) != .nothing {
                guard let files = attachmentFiles(), files.isEmpty else { return }
            }
            let fm = FileManager.default
            let root = Self.ensured(storeRoot)
            // A folder that cannot be listed might hold a set-aside log: sweep nothing.
            guard let rootNames = try? fm.contentsOfDirectory(atPath: root.path) else { return }
            // A set-aside log is never deleted automatically (item 120, F5; build 70's stopgap).
            // Since the seventh review (#6) a launch deleted one 30 days old, or once three newer
            // ones existed, and this sweep then deleted every photo and clip only it referred to.
            // Now each is kept with its media, and while one exists the sweep deletes nothing.
            // Reading one record by record and sharing it are item 122 (1.8).
            let corruptBackupPresent = rootNames.contains { $0.hasPrefix("events.corrupt-") }
            let dir = Self.mediaDirectoryURL(in: storeRoot)
            // Only in a real folder, and only plain files (item 218's Codex-1, Claude's inventory of its shape): a
            // folder an edited backup put under a photo's name went with everything in it. Where probed, Foundation's
            // listing by URL lists nothing through a link in the folder's place; the rule here does not rest on that.
            guard Self.realDirectory(dir) else { return }
            let onDisk: [(name: String, modified: Date)] = ((try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles])) ?? []).compactMap { url in
                    guard UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                          Self.isPlainFile(url),
                          let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                              .contentModificationDate
                    else { return nil }   // not ours, not a plain file, or unreadable — never sweep what we can't judge
                    return (url.lastPathComponent, modified)
                }
            let orphans = Self.orphanedMediaNames(onDisk: onDisk, referenced: referenced,
                                                  corruptBackupPresent: corruptBackupPresent, now: Date())
            guard !orphans.isEmpty else { return }
            for name in orphans { try? fm.removeItem(at: dir.appendingPathComponent(name)) }
            Log.store.info("Swept \(orphans.count, privacy: .public) orphaned media file(s) nothing referenced")
        }
    }

    /// Pure (unit-tested): which corrupt-artifact names may be reaped — anything older than
    /// `maxAge`, plus anything beyond the `keepNewest` most recent regardless of age. Used for
    /// the settings stashes (`AppSettings`), which otherwise accumulated without bound (seventh
    /// review, #6). Set-aside event logs no longer use it: they and their media are kept
    /// (item 120, F5). A future-dated stamp reads as young: kept, same clock-weirdness rule as
    /// the sweep's. Of two of one second the later is the newer, by the number after the seconds
    /// in its name (`corruptArtifactOrder`; item 220): by the time alone, which of the two was
    /// reaped depended on the order they were found in, and could be the one just made.
    nonisolated static func reapableCorruptArtifacts(stamps: [(name: String, date: Date)],
                                                     now: Date,
                                                     keepNewest: Int = 3,
                                                     maxAge: TimeInterval = 30 * 86_400) -> [String] {
        stamps.sorted {
            ($0.date, corruptArtifactOrder($0.name)) > ($1.date, corruptArtifactOrder($1.name))
        }.enumerated().compactMap { idx, s in
            (idx >= keepNewest || now.timeIntervalSince(s.date) > maxAge) ? s.name : nil
        }
    }

    /// The unix timestamp embedded in a corrupt-artifact name ("…corrupt-<seconds>…"), if
    /// parseable — both the log backups and the settings stashes carry one by construction.
    nonisolated static func corruptArtifactDate(_ name: String) -> Date? {
        guard let range = name.range(of: "corrupt-") else { return nil }
        let digits = name[range.upperBound...].prefix { $0.isNumber }
        return Int(digits).map { Date(timeIntervalSince1970: Double($0)) }
    }

    /// Pure (unit-tested): a set-aside file's place among those of its second, from its name: 1 for the plain name, the
    /// number after the seconds for a later one (`setAsideURL`: `-2`, `-3` and so on). So that the list of set-aside
    /// logs is newest first within a second too (item 220's defect 4).
    nonisolated static func corruptArtifactOrder(_ name: String) -> Int {
        guard let range = name.range(of: "corrupt-") else { return 1 }
        let afterSeconds = name[range.upperBound...].drop { $0.isNumber }
        guard afterSeconds.first == "-" else { return 1 }
        return Int(afterSeconds.dropFirst().prefix { $0.isNumber }) ?? 1
    }

    /// Where a file that cannot be read is set aside: beside it, as `<name>.corrupt-<seconds>.json`, the seconds those of
    /// `now`. While a name of that second is already there, a number follows the seconds, `-2`, `-3` and so on (item
    /// 220's defect 4): two set-asides in one second, or the clock set back to the second of a set-aside log still kept,
    /// left the second file unmoved, and the store then wrote nothing until the next launch. The number is the one after
    /// the LAST name taken of that second, never a lower one that is free again (item 226's Codex-6): it is the order
    /// the files of a second were made in, which the list of set-aside logs and the reaping of settings stashes go by,
    /// and a name given a second time counted as the oldest. The name starts as every set-aside's does and still gives
    /// its time (`corruptArtifactDate`). When the last of `tries` names is taken it is the plain one: while that is
    /// taken too, the move fails as it did. `taken` is asked of the entry itself, so a link that leads nowhere counts.
    nonisolated static func setAsideURL(
        for url: URL, now: Date = Date(), tries: Int = 100,
        taken: (URL) -> Bool = { (try? FileManager.default.attributesOfItem(atPath: $0.path)) != nil }
    ) -> URL {
        let seconds = Int(now.timeIntervalSince1970)
        let base = url.deletingPathExtension()
        func name(_ number: Int) -> URL {
            base.appendingPathExtension(number == 1 ? "corrupt-\(seconds).json" : "corrupt-\(seconds)-\(number).json")
        }
        let last = max(2, tries)
        guard let lastTaken = (1...last).last(where: { taken(name($0)) }) else { return name(1) }
        return lastTaken < last ? name(lastTaken + 1) : name(1)
    }

    /// Pure (unit-tested): which on-disk media names the sweep may delete — unreferenced AND
    /// past the age floor, and none at all while a corrupt-log backup exists. A future-dated
    /// modification time fails the age test, so clock weirdness reads as "too young to touch".
    nonisolated static func orphanedMediaNames(onDisk: [(name: String, modified: Date)],
                                               referenced: Set<String>,
                                               corruptBackupPresent: Bool,
                                               now: Date,
                                               minAge: TimeInterval = 86_400) -> [String] {
        guard !corruptBackupPresent else { return [] }
        return onDisk
            .filter { !referenced.contains($0.name) && now.timeIntervalSince($0.modified) >= minAge }
            .map(\.name)
    }

    // MARK: - Write-ahead journal (H4 / 31.F3; ADR 0005)

    /// One JSON-encoded event per line, appended synchronously at birth. Everything journal-
    /// shaped runs on the MAIN actor — append, recovery, checkpoint — so the file has exactly
    /// one writer and nothing races (the full metadata write stays on `ioQueue`; only its
    /// success SIGNAL hops back here). Single chokepoint on purpose: item 35's sealing hooks
    /// the journaled path.
    nonisolated private static func journalURL(in root: URL) -> URL {
        ensured(root).appendingPathComponent("events.journal")
    }
    /// This store's journal, in the folder it was built with (item 84).
    private var journalFile: URL { Self.journalURL(in: root) }
    /// Cheap gate so the per-persist checkpoint is a no-op while nothing is journaled.
    private var journalHasEntries = false
    /// One log line per process for a failing journal — it degrades to the old behavior
    /// (in-memory + async persist), and a locked launch fails EVERY append until unlock.
    private var journalFailureLogged = false
    #if DEBUG
    /// Journal full syncs that have landed this process — one per append, before `add`
    /// returns. The sync itself is invisible from a test; that it happens is the net (53).
    private(set) var journalFullSyncsForTesting = 0
    /// Called as each append's full sync lands: what had reached the medium before the line (item 153's MAL-07).
    var journalSyncObserverForTesting: (() -> Void)?
    /// Full-log syncs that preceded a checkpoint's retirement of journal lines (53).
    private(set) var logFullSyncsForTesting = 0
    /// Full syncs of the journal's rewrite, when a checkpoint retires some lines and others are still needed (item
    /// 234's A3): what replaces the journal reaches the medium before it takes the journal's place.
    private(set) var journalRewriteFullSyncsForTesting = 0
    /// Rewrites of the journal tried (GPT-6-d.3): a test waits for one before it looks at what the rewrite left.
    private(set) var journalRewritesTriedForTesting = 0
    #endif

    /// What the append found in the journal's place (ADR 0096).
    enum JournalOpening {
        case opened(FileHandle)
        case nothing
        case notAPlainFile
    }

    /// Opens the journal for an append without following a link, and only when it is a plain file (ADR 0096; item 252's
    /// gpt6.2-astra-f.5: the append followed a link, and round f's cut then truncated the file it pointed to). A link in
    /// the journal's place is removed, the link itself and never its file, and the answer is that nothing is there.
    /// `notAPlainFile` also answers for a journal that cannot be opened at all: either way it is left as it is.
    static func openJournalForAppending(at url: URL) -> JournalOpening {
        let descriptor = open(url.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            let failure = errno
            if failure == ENOENT { return .nothing }
            var inPlace = stat()
            guard failure == ELOOP, lstat(url.path, &inPlace) == 0, (inPlace.st_mode & S_IFMT) == S_IFLNK,
                  unlink(url.path) == 0 else { return .notAPlainFile }
            Log.store.error("A link stood in the journal's place: removed, the journal begins again")
            return .nothing
        }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, (opened.st_mode & S_IFMT) == S_IFREG else {
            close(descriptor)
            return .notAPlainFile
        }
        return .opened(FileHandle(fileDescriptor: descriptor, closeOnDealloc: true))
    }

    /// Appends the event's birth line BEFORE the caller proceeds — the point (H4/31.F3):
    /// `persist()` is an async full-file write, so a kill between detection and that write
    /// used to erase the event entirely, and the free tier has no cloud copy to survive it.
    /// The append is followed, still before the caller proceeds, by a full sync through to the
    /// storage medium (`F_FULLFSYNC`): a completed write survives process death — the
    /// force-quit / Voice Control close / OOM kills this app actually meets — but sits in OS
    /// caches until the kernel flushes, an undocumented interval that can be tens of seconds,
    /// and a forced power-off inside that window lost what a kill could not. The sync costs
    /// the trigger path about 4 ms (measured on an iPhone Air, 2026-09-02, BACKLOG 53) — the
    /// price of "the record exists first" being true on the medium, not just in memory. Its
    /// cost is logged per event so it can be re-read on a device (ADR 0005, as amended).
    /// The line starts on a line of its own: after a torn last line (an append cut by a power
    /// cut or a forced restart, or a partial write), it used to be written straight after the
    /// fragment, so neither decoded, and the event rested on the async log write alone until a
    /// checkpoint shed the fragment (item 129, F1).
    /// An event that does not encode has no line, and that is an append that failed, said on Home as
    /// any other (item 220's defect 3): it used to be passed over without a word. The log's own write
    /// of such an event fails too, and says so itself.
    /// The journal is opened only as a plain file, never through a link in its place (`openJournalForAppending`; ADR
    /// 0096).
    private func appendToJournal(_ event: Event) {
        guard var line = Self.journalLine(for: event) else {
            journalDegraded = true
            if !journalFailureLogged {
                journalFailureLogged = true
                Log.store.error("Journal append failed: the event did not encode — birth records fall back to the async log write")
            }
            return
        }
        let url = journalFile
        var appended = false
        var sync: (synced: Bool, errno: Int32, elapsed: Duration)?
        #if DEBUG
        let openFails = switchesForTesting.journalOpenFails
        let tailLookFails = switchesForTesting.journalTailLookFails
        #else
        let openFails = false
        let tailLookFails = false
        #endif
        // The journal is opened only as a plain file (ADR 0096): never through a link, which is removed, itself and never
        // its file, the journal then beginning again; a folder, or a file that cannot be opened, is left as it is.
        // (A refused open, in a test, is as before: no journal is opened, and one is made only where none is there.)
        switch openFails ? JournalOpening.nothing : Self.openJournalForAppending(at: url) {
        case .opened(let handle):
            // The journal's last byte: a newline, something else, or not known, the look having failed.
            var endsOnANewline: Bool?
            if !tailLookFails, let end = try? handle.seekToEnd() {
                if end == 0 {
                    endsOnANewline = true   // empty: nothing to end
                } else if (try? handle.seek(toOffset: end - 1)) != nil, let last = try? handle.read(upToCount: 1),
                          let byte = last.first {
                    endsOnANewline = byte == 0x0A
                }
            }
            if endsOnANewline == false {
                // A torn last line is cut away, so that it never becomes a line that ended (item 252's round f); a whole
                // record lacking only its newline is ended, as before, and so is a fragment that cannot be cut, which a
                // later read then says.
                if (try? handle.seek(toOffset: 0)) != nil, let all = try? handle.readToEnd(),
                   let torn = Self.journalTornTailStart(all), (try? handle.truncate(atOffset: UInt64(torn))) != nil {
                    Log.store.info("A torn last journal line was cut away before the next line")
                } else {
                    line.insert(0x0A, at: 0)
                }
            } else if endsOnANewline == nil {
                // Not known to end on a newline, the look having failed: the new line stands by itself, and what was
                // there has ended (item 129's F1, for a look that fails; gpt6.2-astra-f.8).
                line.insert(0x0A, at: 0)
            }
            appended = ((try? handle.seekToEnd()) != nil) && ((try? handle.write(contentsOf: line)) != nil)
            if appended { sync = Self.fullSync(handle) } else { try? handle.close() }
        case .nothing:
            // Only a journal that is not there yet is made here: one that could not be opened is never written over, or
            // the lines the log has not taken yet would be lost (item 187, qwen-5 on 09d997f).
            appended = (try? line.write(to: url, options: [.completeFileProtectionUnlessOpen, .withoutOverwriting])) != nil
            // First line of a fresh file: the write created it; reopen for the barrier.
            if appended, let handle = try? FileHandle(forWritingTo: url) { sync = Self.fullSync(handle) }
        case .notAPlainFile:
            break   // left as it is: the append fails, and Home says so
        }
        if appended {
            journalHasEntries = true
            journalDegraded = !(sync?.synced ?? false)   // a full sync that failed is a promise that does not hold (item 73, R6)
            if let sync, sync.synced {
                #if DEBUG
                journalFullSyncsForTesting += 1
                journalSyncObserverForTesting?()
                #endif
                let ms = sync.elapsed / .milliseconds(1)
                Log.store.info("Journal full sync took \(ms, format: .fixed(precision: 2), privacy: .public) ms")
            } else {
                let failure = sync?.errno ?? -1
                Log.store.error("Journal full sync failed (errno \(failure, privacy: .public)) — the line survives a kill, not a power cut")
            }
        } else {
            journalDegraded = true   // surfaced on Home, not only in the console (item 73, review 1 R6)
            if !journalFailureLogged {
                journalFailureLogged = true
                Log.store.error("Journal append failed — birth records fall back to the async log write")
            }
        }
    }

    /// `F_FULLFSYNC` on an open handle — through the drive's cache to the medium — timed, with
    /// `errno` read on the spot. Closes the handle. Called on the main actor by the append
    /// (the trigger path's ~4 ms) and on `ioQueue` by the checkpoint.
    /// The journal written again with `data` (item 234's A3): a staging file beside it, fully synced (`F_FULLFSYNC`), then
    /// moved into the journal's place, so that a power cut leaves the old journal or the new one whole. The staging file
    /// is made new, under the store's protection, and written and synced through the descriptor that made it, as
    /// `writeSealed` writes the log's (GPT-6-d.3): what was at its name is removed as itself, a file a kill left or a link
    /// (an edited backup), never written through, and a folder there is left as it is. False, the journal as it was, when
    /// the staging file cannot be made or written, does not reach the medium, or the move fails.
    private func replaceJournal(at url: URL, with data: Data) -> Bool {
        #if DEBUG
        journalRewritesTriedForTesting += 1
        #endif
        let staging = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".rewrite")
        guard unlink(staging.path) == 0 || errno == ENOENT else {
            Log.store.error("The journal's staging name is taken by a folder or cannot be cleared: the journal is left as it was")
            return false
        }
        let descriptor = open(staging.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        #if targetEnvironment(simulator)
        let protected = true   // the Simulator keeps no Data Protection (`writeSealed`)
        #else
        let protected = Self.protects(descriptor)
        #endif
        #if DEBUG
        if switchesForTesting.journalRewriteFails {   // a descriptor that only reads: the write below fails, as on a full phone
            let readsOnly = open(staging.path, O_RDONLY | O_CLOEXEC)
            dup2(readsOnly, descriptor)
            close(readsOnly)
        }
        #endif
        guard protected, (try? handle.write(contentsOf: data)) != nil else {
            try? handle.close()
            unlink(staging.path)
            return false
        }
        let sync = Self.fullSync(handle)   // and closes it
        guard sync.synced else {
            Log.store.error("The journal's rewrite did not reach the medium (errno \(sync.errno, privacy: .public)): the journal is left as it was")
            unlink(staging.path)
            return false
        }
        #if DEBUG
        journalRewriteFullSyncsForTesting += 1
        #endif
        guard rename(staging.path, url.path) == 0 else {
            unlink(staging.path)
            return false
        }
        return true
    }

    nonisolated private static func fullSync(_ handle: FileHandle) -> (synced: Bool, errno: Int32, elapsed: Duration) {
        var synced = false
        var failure: Int32 = 0
        let elapsed = ContinuousClock().measure {
            synced = fcntl(handle.fileDescriptor, F_FULLFSYNC) != -1
            if !synced { failure = errno }
        }
        try? handle.close()
        return (synced, failure, elapsed)
    }

    /// Pure (unit-tested): one event, one line — compact JSON plus a trailing newline. The
    /// encoder never emits a raw newline inside compact JSON (strings escape it), which is
    /// the invariant the line-splitting rests on; pinned by test.
    nonisolated static func journalLine(for event: Event) -> Data? {
        guard var data = try? JSONEncoder().encode(event) else { return nil }
        data.append(0x0A)
        return data
    }

    /// Pure (unit-tested): decodes journal lines tolerantly. A garbage line — or the torn
    /// final line of an append the kill cut mid-write, the file's whole reason to exist —
    /// is skipped, never fatal: one bad stitch must not void the rest of the net.
    nonisolated static func journaledEvents(in data: Data) -> [Event] {
        journaledEventsAsWritten(in: data)
            .map(\.readingTheOldBackupMark)   // a line with the old mark is a record that stays (ADR 0097's decision 5)
    }

    /// Pure: the same lines as they were written, the old mark as it is, for the arms read with it (decision 6).
    nonisolated static func journaledEventsAsWritten(in data: Data) -> [Event] {
        data.split(separator: 0x0A).compactMap { try? StoredJSON.decode(Event.self, from: Data($0)) }
    }

    /// Pure (unit-tested): where a torn last line starts in the journal's bytes, for the next append to cut it away
    /// (item 252's round f, gpt6.2-astra-e.5): the bytes after the last newline, when they are not a record. Nil when the
    /// last line ended, when what follows the last newline is a whole record lacking only its newline (the append ends
    /// it instead, item 129's F1), and when there is nothing. A torn line is the one the journal passes over without a
    /// word (item 144's F5); ended by the next append's newline it read as a line that ended, said or not by whether
    /// a launch or the checkpoint met it first.
    nonisolated static func journalTornTailStart(_ data: Data) -> Int? {
        guard let last = data.last, last != 0x0A else { return nil }
        let start = data.lastIndex(of: 0x0A).map { data.index(after: $0) } ?? data.startIndex
        guard (try? StoredJSON.decode(Event.self, from: Data(data[start...]))) == nil else { return nil }
        return data.distance(from: data.startIndex, to: start)
    }

    /// Pure (unit-tested): whether a line that ended, its newline written, does not decode (item 224's point 12). A torn
    /// last line, left by an append a power cut interrupted, has no newline after it: it is the one line the journal skips
    /// by design (item 144's F5), and says nothing. A last line that ended and does not decode is damage, as a line
    /// before it is (item 252's gpt6.2-astra-2: every last line was passed over, and the only copy of an event could go
    /// with no word on Home). An empty line that ended is one too (gpt6.2-astra-e.6): the split used to drop it. The
    /// writer makes one only where it could not look at the journal's last byte, and that byte was a newline or the
    /// journal was empty (ADR 0096).
    nonisolated static func journalSkipsALineThatEnded(_ data: Data) -> Bool { !journalLinesDamaged(in: data).isEmpty }

    /// Pure: those lines, their bytes.
    nonisolated private static func journalLinesDamaged(in data: Data) -> Set<Data> {
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        lines.removeLast()   // what follows the last newline: nothing, or the torn line
        return Set(lines.map { Data($0) }.filter { (try? StoredJSON.decode(Event.self, from: $0)) == nil })
    }

    /// The journal is damaged: Home says so from now on (`journalNotReadInFull`).
    private func noteJournalDamage() {
        UserDefaults.standard.set(true, forKey: Self.journalDamageUnseenKey)
        journalNotReadInFull = true
    }

    /// Home has been in front for a moment with nothing over it, so what it says could be read.
    func homeCouldBeRead() { homeCouldShowTheJournalsDamage = journalNotReadInFull }

    /// The Event Log opens, behind its gate: what Home could show of the journal has been seen by its owner.
    private func noteJournalDamageSeen() {
        guard homeCouldShowTheJournalsDamage else { return }
        homeCouldShowTheJournalsDamage = false
        UserDefaults.standard.removeObject(forKey: Self.journalDamageUnseenKey)
        journalNotReadInFull = false
    }

    /// Home's two marks of missing entries (`journalNotReadInFull`, `aLogSetAsideIsUnread`) again, once the wait for the unlock has ended: a start
    /// before the first unlock after a restart read them as empty, as the whole preferences store (ADR 0055), and Home could have called a night quiet in
    /// that run. Only ever set here: what takes a mark away is an opening of the log.
    private func readHomesMarksAgain() {
        if UserDefaults.standard.bool(forKey: Self.journalDamageUnseenKey) { journalNotReadInFull = true }
        if UserDefaults.standard.bool(forKey: Self.logSetAsideUnreadKey) { aLogSetAsideIsUnread = true }
    }

    /// Pure (unit-tested): saved rows read back at the unlock, each row of a record this phone made while the reading
    /// waited taken as that record is in memory, the others as they are, in their order (ADR 0091). The log's rows are
    /// read so: a row of such a record is one that a reload which waited again part-way through wrote, and what changed
    /// the record afterwards (an upload's completion, an update) waited for a write. Its journal line, the record as it
    /// was added, is passed over at the reload, which places the copy in memory (`recoverFromJournal`, round h).
    nonisolated static func rows(_ rows: [Event], takingTheCopiesMadeWhileWaiting made: [Event]) -> [Event] {
        guard !made.isEmpty else { return rows }
        let inMemory = Dictionary(made.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.map { inMemory[$0.id] ?? $0 }
    }

    /// Pure (unit-tested): of what was in memory when the reading began again, the records this phone made itself while
    /// it waited (`made`), never a copy from iCloud under one's ID (ADR 0091; GPT-6-c2.1).
    nonisolated static func copiesMadeWhileWaiting(_ queued: [Event], made: Set<UUID>) -> [Event] {
        queued.filter { made.contains($0.id) && !$0.isMirrored }
    }

    /// Folds journal entries the log lost back in (at launch, and again after an unlock
    /// reload). `merged` folds by id, so entries the log already holds are no-ops and
    /// first-hand rows are never displaced. A copy from iCloud under a line's ID is not a row the log holds: it gives way
    /// to the line, this phone's own row, as it gives way to a record added under its ID (item 252's round j4:
    /// gpt6.2-astra-j.5, with round i's i.12). Runs even when the log came up fresh after a
    /// corruption quarantine — the journal tail is then genuine recovery. Lines are retired
    /// only when a later metadata write SUCCEEDS (`journalCheckpoint`), so a failed recovery
    /// persist never costs the net. A journal sealed while the phone is locked makes the reading
    /// wait, and is read at the unlock reload (ADR 0090); one that cannot be read on an unlocked
    /// phone, or a line that ended and does not decode, is said on Home (item 224's point 12; item 252).
    /// At the unlock's reload, `madeWhileWaiting` is what this phone made itself while the reading waited, as it is in
    /// memory (`copiesMadeWhileWaiting(_:made:)`): the line of such a record is passed over, and the record takes its
    /// place here from memory, with every change made to it since, together with the others made then and in the order
    /// they were made (ADR 0091; item 252's gpt6.2-astra-g.9: one with a line came back here, below one that had none,
    /// which waited for the reconciliation). A copy from
    /// iCloud is never one of them, so a line only the journal has comes back first-hand and the merge refuses the copy
    /// (GPT-6-c2.1). They take their place on every outcome of the journal's read but a sealed journal, which makes the
    /// reading wait again with them in memory: a journal read, absent, unreadable or not a plain file. So they are in the
    /// log before the reload reads the Deletes' notes and recovers the attachments (round i: gpt6.2-astra-h.4, N1).
    private func recoverFromJournal(madeWhileWaiting: [Event] = []) {
        var lines: [Event] = []
        let read = ProtectedFile.read(journalFile, protectedDataAvailable: protectedDataAvailable)
        switch read {
        case .sealed:   // read at the unlock, not passed over until the next launch (item 242's A11)
            waitForUnlockForAFileReadWithTheLog()
            return
        case .nothing, .unreadable, .notAPlainFile:
            // Neither read nor written over (the append opens no journal it cannot open, and the checkpoint rewrites none it
            // cannot read): Home says so (item 224's point 12). No journal at all is nothing to say.
            if read != .nothing {
                noteJournalDamage()
                Log.store.error("The journal could not be read; it is left as it is")
            }
        case .bytes(let data):
            let damaged = Self.journalLinesDamaged(in: data)   // a torn last line is the one skipped by design (item 144's F5)
            if !damaged.isEmpty {
                noteJournalDamage()
                journalDamageSaid = damaged
                Log.store.error("A journal line that ended did not decode and was passed over")
            }
            journalHasEntries = !data.isEmpty
            let asWritten = Self.journaledEventsAsWritten(in: data)
            forgetTrimsOfArmsWithTheOldMark(asWritten)
            lines = asWritten.map(\.readingTheOldBackupMark)   // a line with the old mark is a record that stays
            idsOnDisk.formUnion(asWritten.lazy.filter { !$0.isMirrored }.map(\.id))   // on disk (ADR 0099's decision 1)
        }
        // Whether there was history before this run's wait, decided at the first read of the log, on the log as read and
        // the journal's lines, before any merge or trim, and holding for the run (ADR 0099's decision 3). Never while the
        // reading waits: a launch that waits has none of the log's records, so its empty log is not the log as read
        // (round j2; the documents sweep's J2).
        if firstReadHadHistory == nil, !isWaitingForUnlock {
            let older: (Event) -> Bool = { !self.madeWhileWaiting.contains($0.id) }
            firstReadHadHistory = events.contains(where: older) || lines.contains(where: older)
        }
        // This phone's own rows: a copy from iCloud under a line's ID gives way to the line, as it gives way to a record
        // added under its ID (`add`), so the line is never retired with only the copy left in the log (item 252's round
        // j4: gpt6.2-astra-j.5, with round i's i.12).
        let known = Set(events.lazy.filter { !$0.isMirrored }.map(\.id))
        let unheld = lines.filter { !known.contains($0.id) }
        // A row the limit removed after its write landed, its line not yet retired at a kill, is not a write that never
        // landed: never brought back, its removal kept for the signer, its line retired (codex-1 on 995f7d98).
        let removedByTheLimit = Set(unheld.lazy.map(\.id).filter { self.limitRemovalsAsRemoved[$0] != nil })
        let madeMeanwhile = Set(madeWhileWaiting.map(\.id))
        let missing = unheld.filter { !removedByTheLimit.contains($0.id) && !madeMeanwhile.contains($0.id) }
        // What this phone made while the reading waited takes its place here, all of it, as it is in memory and in the
        // order it was made, whether or not the journal has a line for each (ADR 0091; item 252's gpt6.2-astra-g.9).
        let made = madeWhileWaiting.filter { !known.contains($0.id) && self.limitRemovalsAsRemoved[$0.id] == nil }
        guard !missing.isEmpty || !removedByTheLimit.isEmpty || !made.isEmpty else { return }
        var retired = removedByTheLimit
        var removedMedia: [String] = []
        if !missing.isEmpty || !made.isEmpty {
            // The copies from iCloud under their IDs go first: the merge never lets a row of this phone's replace one.
            let firstHand = Set(missing.lazy.map(\.id)).union(made.lazy.map(\.id))
            events.removeAll { $0.isMirrored && firstHand.contains($0.id) }
            // The journal holds them as they came, the oldest first; the log puts the newest first (codex-1 on
            // 995f7d98).
            events = Self.merged(local: events, incoming: Array(missing.reversed()))
            events = Self.merged(local: events, incoming: made)   // above them: the newest first, as in memory
            let beforePrune = Set(events.map(\.id))
            removedMedia = pruneToCountCap()
            // A recovered line whose event the cap immediately re-evicts must still retire
            // (ext-review #3's second path): it used to survive every checkpoint, so each
            // launch resurrected it, evicted it again, and left the line — churn forever and
            // an unbounded journal. Retired only via the SUCCESS path of the persist that
            // durably records the absence; a failed persist keeps the line, the safe direction.
            // Include previously known rows removed by an upgrade, not only recovered
            // rows: their journal lines must not resurrect on another launch either.
            retired.formUnion(beforePrune.subtracting(events.map(\.id)))
        }
        persist(alsoRetiring: retired)
        deleteMediaNames(removedMedia)
        if !missing.isEmpty {
            Log.store.warning("Recovered \(missing.count, privacy: .public) event(s) from the journal — their log write never landed")
        }
    }

    /// The UNION of every successfully-persisted snapshot's ids in the current burst,
    /// waiting for one coalesced checkpoint pass; nil when none is scheduled. One pass per
    /// burst because a checkpoint per persist would be O(N²) busywork (each pass re-reads
    /// the whole journal; the 500-add retention tests made the storm visible as seconds of
    /// main-queue drain). The union — not the newest snapshot — because an id can be
    /// persisted and then EVICTED inside the same burst, and its line must still retire
    /// (ext-review #3): retiring a line is safe the moment ANY successful persist carried
    /// its event; retiring late is safe only while the line's event is merely redundant,
    /// not intentionally removed.
    private var pendingCheckpointIDs: Set<UUID>?

    /// The journal lines owed retirement: the rows a write's limit, the recovery or the load removed, kept until a
    /// checkpoint has retired them, across failed writes and failed syncs, and handed to every write until then
    /// (codex-2 on 995f7d98, the owner's "a").
    private var journalRetirementsOwed: Set<UUID> = []

    /// The removals the signer accounted for while their journal lines were owed retirement: forgotten once retired
    /// (codex-1 on 995f7d98).
    private var limitRemovalsForgottenOnRetirement: Set<UUID> = []

    /// Pure (unit-tested): how a new successful snapshot's ids join a pending checkpoint
    /// (ext-review #3, 2026-08-31). REPLACING lost ids across the debounce: persist-with-X
    /// succeeds → X is evicted inside the 50 ms window → persist-without-X succeeds and its
    /// smaller set superseded the first — X's birth line was never retired, and every
    /// relaunch "recovered" the intentionally evicted event (evicting another row to make
    /// room, then re-pruning X with its line STILL standing: churn forever, against media
    /// deleted long ago). UNION is safe by construction: an id enters this set only via a
    /// persist that SUCCEEDED, so its journal line is redundant either way — the event is
    /// in the log file, or it was deliberately removed after being safely on disk.
    nonisolated static func coalescedCheckpointIDs(pending: Set<UUID>?,
                                                   newlyPersisted: Set<UUID>) -> Set<UUID> {
        (pending ?? []).union(newlyPersisted)
    }

    /// Coalesces checkpoint requests: a burst of persist successes becomes one pass over
    /// the journal with the union of the burst's successfully-persisted ids, after a short
    /// debounce lets the burst land.
    private func scheduleJournalCheckpoint(persistedIDs: Set<UUID>) {
        let alreadyScheduled = pendingCheckpointIDs != nil
        pendingCheckpointIDs = Self.coalescedCheckpointIDs(pending: pendingCheckpointIDs,
                                                           newlyPersisted: persistedIDs)
        guard !alreadyScheduled else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            if let ids = self.pendingCheckpointIDs {
                self.pendingCheckpointIDs = nil
                self.journalCheckpoint(persistedIDs: ids)
            }
        }
    }

    /// A metadata write reached the OS: every journal line whose event is in that snapshot is
    /// redundant — but only once the full log is on the *medium*, or a power cut between the
    /// line's retirement and the kernel's flush of the log could lose the event through the
    /// retirement itself (BACKLOG 53). So the pass first full-syncs the log on `ioQueue` —
    /// one flush per checkpoint pass, which is one per burst — and retires on return.
    private func journalCheckpoint(persistedIDs: Set<UUID>) {
        guard journalHasEntries else {
            journalRetirementsOwed.subtract(persistedIDs)   // no journal: no line left to retire
            forgetRemovalsNoLongerOwed()
            return
        }
        let logURL = metadataURL
        ioQueue.async { [weak self] in
            var synced = false
            if let handle = try? FileHandle(forWritingTo: logURL) {
                let result = Self.fullSync(handle)
                synced = result.synced
                #if DEBUG
                if self?.switchesForTesting.fullSyncFails == true { synced = false }
                #endif
                let ms = result.elapsed / .milliseconds(1)
                if synced {
                    Log.store.info("Full log sync landed in \(ms, format: .fixed(precision: 2), privacy: .public) ms before retiring journal lines")
                } else {
                    Log.store.error("Full log sync failed (errno \(result.errno, privacy: .public)) — journal lines are kept")
                }
            } else {
                Log.store.error("Full log sync could not open the log — journal lines are kept")
            }
            // A sync that did not land keeps the lines: the journal stays the net (the same
            // safe direction as a failed persist). They retire on the next successful pass.
            guard synced else { return }
            Task { @MainActor in
                #if DEBUG
                self?.logFullSyncsForTesting += 1
                #endif
                self?.retireJournalLines(persistedIDs: persistedIDs)
            }
        }
    }

    /// Rewrites the journal without the retired lines (usually: removes it). Entries born
    /// after the snapshot was taken keep their lines, so a mid-persist `add` loses nothing; a
    /// rewrite also sheds any torn tail, self-healing the file.
    private func retireJournalLines(persistedIDs: Set<UUID>) {
        guard journalHasEntries else {
            journalRetirementsOwed.subtract(persistedIDs)
            forgetRemovalsNoLongerOwed()
            return
        }
        let url = journalFile
        // Read only as a plain file (ADR 0096): a link put in the journal's place is not followed, and stays owed.
        guard case .plainFile = ProtectedFile.look(at: url), let data = try? Data(contentsOf: url) else { return }
        // A line that ended and is not a record is dropped below: Home says so first, whether or not a launch read it
        // (item 252's round f, gpt6.2-astra-e.5). A torn last line is not one, and is shed quietly, as before.
        let damaged = Self.journalLinesDamaged(in: data)
        if !damaged.isSubset(of: journalDamageSaid) {
            noteJournalDamage()
            journalDamageSaid = damaged   // a rewrite that fails below leaves them, and the next has nothing new to say
            Log.store.error("A journal line that ended did not decode; the checkpoint drops it")
        }
        let survivors = Self.journaledEvents(in: data).filter { !persistedIDs.contains($0.id) }
        if survivors.isEmpty {
            guard (try? FileManager.default.removeItem(at: url)) != nil else { return }   // still owed
            journalHasEntries = false
        } else {
            var out = Data()
            for event in survivors { if let line = Self.journalLine(for: event) { out.append(line) } }
            // The rewrite reaches the medium before it takes the journal's place, as each append does (item 234's A3).
            guard replaceJournal(at: url, with: out) else { return }   // still owed: the journal as it was
        }
        journalDamageSaid = []   // gone with the rewrite: the same bytes again are new damage
        journalRetirementsOwed.subtract(persistedIDs)   // retired (codex-2 on 995f7d98)
        forgetRemovalsNoLongerOwed()
    }

    func update(_ event: Event, persistNow: Bool = true) {
        guard let idx = events.firstIndex(where: { $0.id == event.id }) else { return }
        let before = events[idx]
        events[idx] = Self.preservingMonotonicFields(current: before, incoming: event)
        if persistNow { persist() }
        // Media this write attaches counts toward the byte limit now, not at the next event or merge: a
        // capture, a retry, a late file, a download (item 129's F4; Codex's V3, BACKLOG 128).
        if Self.attachesMedia(before: before, after: events[idx]) { scheduleByteCapPrune() }
    }

    /// Pure: whether a write gives the event a media file it did not have.
    nonisolated static func attachesMedia(before: Event, after: Event) -> Bool {
        (after.mediaFilename != nil && after.mediaFilename != before.mediaFilename)
            || (after.secondaryMediaFilename != nil && after.secondaryMediaFilename != before.secondaryMediaFilename)
    }

    /// Pure (unit-tested): a whole-value update may never walk back fields that only move
    /// forward. Callers hold value copies of an event across async gaps — `respond()` holds
    /// one across the whole capture — and anything written to the STORED copy meanwhile
    /// (owner attribution at disarm, a sync state advanced by a completed push) was silently
    /// erased when the stale copy was written back (sixth-review F2). Attribution is
    /// monotonic at `true`; sync state reuses the exact `setSyncState` rule this write-back
    /// used to bypass. So is `keptLocal` (item 116, R1): `add` marks the stored copy of an
    /// event recorded while iCloud backup is off, and the response's own copy, written back
    /// when its capture ends, never had the mark.
    nonisolated static func preservingMonotonicFields(current: Event, incoming: Event) -> Event {
        var out = incoming
        if current.ownerAttributed == true { out.ownerAttributed = true }
        if current.keptLocal == true { out.keptLocal = true }
        if current.filesStayOnThisPhone == true { out.filesStayOnThisPhone = true }   // set as it was built (ADR 0114)
        // The store's own, set at the add: a writer's copy, made before it, has no name unless it stated one (ADR 0095).
        out.armedSession = current.armedSession
        // A capture's loss, and a check of it still owed, are not taken back by a copy from before them (codex-24).
        if current.mediaDiscarded == true { out.mediaDiscarded = true }
        if current.mediaDiscardUnchecked == true, out.mediaDiscarded != true { out.mediaDiscardUnchecked = true }
        // The camera files that reached iCloud only grow (item 166's codex-23), within one generation: a copy from before
        // iCloud's copies were found gone brings back none of the receipts that loss voided (item 174's codex-1).
        let generation = max(current.receiptEpoch ?? 0, incoming.receiptEpoch ?? 0)
        func receipts(_ event: Event) -> [String] { (event.receiptEpoch ?? 0) == generation ? event.uploadedMedia ?? [] : [] }
        let landed = receipts(incoming) + receipts(current).filter { !receipts(incoming).contains($0) }
        out.uploadedMedia = landed.isEmpty ? nil : landed
        out.receiptEpoch = generation == 0 ? nil : generation
        if !mayTransitionSyncState(from: current.cloudSyncState, to: incoming.cloudSyncState) {
            out.cloudSyncState = current.cloudSyncState
        }
        // A Vision reference still the record no longer names is not named again by a copy from before (item 239): every
        // copy names it from the record's birth, so its going is the only change, and the trip response's own copy is
        // written back when its capture ends.
        if current.visionReferenceFilename == nil { out.visionReferenceFilename = nil }
        // A thumbnail's camera, once not known, is not known again by a copy from before the note (item 237).
        if current.thumbnailCameraUnknown == true { out.thumbnailCameraUnknown = true }
        // The device's identifier a mirror learned is not lost by a copy from before it (ADR 0113).
        if out.sourceDeviceID == nil, let known = current.sourceDeviceID { out.sourceDeviceID = known }
        return out
    }

    /// iCloud's answer for a capture the byte cap discarded unchecked (item 166's codex-24): the camera files it holds
    /// become the capture's record of what landed; with none, no receipt of a file that landed while it was asked
    /// (codex-27: an answer sampled before the file landed), and no photo or clip of it back on this phone (a download
    /// since the removal: BACKLOG 286's neon-1), the capture is marked lost, and a record already synced is reopened so
    /// the mark reaches iCloud and the other devices. With a photo or clip back here, the check ends with no mark; where
    /// a look for one failed, the check stays owed. `epoch` is the generation of the capture's receipts when iCloud was
    /// asked: an answer asked for before iCloud's copies were found gone is not taken, and the check stays owed for one
    /// asked for after (BACKLOG 176's codex-2).
    func resolveDiscardCheck(_ id: UUID, landed: Set<String>, epoch: Int?) {
        guard let idx = events.firstIndex(where: { $0.id == id }), events[idx].mediaDiscardUnchecked == true,
              (events[idx].receiptEpoch ?? 0) == (epoch ?? 0) else { return }
        let known = events[idx].uploadedMedia ?? []
        if landed.isEmpty, known.isEmpty {
            switch holdsACameraFile(events[idx]) {
            case nil:
                return   // a look failed: no loss claimed, and the check asked again at the next pass
            case true?:
                break    // a photo or clip of it is here again (neon-1): nothing lost, and nothing landed is noted
            case false?:
                events[idx].mediaDiscarded = true
                if events[idx].cloudSyncState == .synced { events[idx].cloudSyncState = .pending }
            }
        } else {
            events[idx].uploadedMedia = known + landed.sorted().filter { !known.contains($0) }
        }
        events[idx].mediaDiscardUnchecked = nil
        persist()
    }

    /// Whether a photo or clip `event` names is in the media folder (BACKLOG 286's neon-1): true for one, false when each
    /// is confirmed gone (nothing under its name, or something other than a plain file), nil when a look failed and none
    /// was found. The file, not the name alone: a copy written back from before the size limit's removal still names the
    /// files it deleted (codex-24). Never the Vision still (`storedCameraNames`, ADR 0117).
    func holdsACameraFile(_ event: Event) -> Bool? {
        var lookFailed = false
        for name in event.storedCameraNames {
            guard let url = Self.mediaFile(named: name, in: mediaDirectory) else { continue }
            switch ProtectedFile.look(at: url) {
            case .plainFile: return true
            case .notKnown: lookFailed = true
            case .nothing, .notAPlainFile: continue
            }
        }
        return lookFailed ? nil : false
    }

    /// Whether a capture the byte cap discards with no record of a landed file needs iCloud asked before it is marked
    /// lost (item 166's codex-24); the engine supplies it. False for one that can never have gone up, marked at once.
    var discardNeedsCheck: (Event) -> Bool = { _ in true }

    /// The captures whose discard iCloud is still to be asked about (`resolveDiscardCheck`). Never one marked to stay on
    /// this phone, whatever is flagged on it and whatever its binding: nothing of it was sent, and the check's fetch
    /// would name it (ADR 0097's decision 6).
    var capturesAwaitingDiscardCheck: [Event] {
        events.filter { $0.mediaDiscardUnchecked == true && !$0.isMirrored && $0.keptLocal != true }
    }

    /// A capture's full file reached iCloud (item 166's codex-23): its camera token is noted on this phone's own event, so
    /// the byte cap never marks the capture lost when part of it is in iCloud. `epoch` is the receipts'
    /// generation the upload began in (`Event.receiptEpoch`): a landing from before iCloud's copies were found gone is
    /// not noted, since it may have landed in the iCloud that was then wiped (item 174's codex-1).
    func noteMediaUploaded(_ token: String, for id: UUID, epoch: Int? = nil) {
        guard let idx = events.firstIndex(where: { $0.id == id }), !events[idx].isMirrored,
              (events[idx].receiptEpoch ?? 0) == (epoch ?? 0),
              !(events[idx].uploadedMedia ?? []).contains(token) else { return }
        events[idx].uploadedMedia = (events[idx].uploadedMedia ?? []) + [token]
        persist()
    }

    /// Flush the current in-memory log to disk. Used by callers that batched updates with
    /// `persistNow: false` (the flood coalescer, F2) and now need the final state durable.
    func flush() { persist() }

    /// Waits, `seconds` at most, for the writes already queued, the log's among them, to run: for a change with no
    /// journal line of its own (item 170's codex-2: a cancel that counts on its run's record). Answers whether the queue
    /// was through in time; only then can a kill after this not undo them, and a write that ran can still have been
    /// skipped or have failed (`persist`). Bounded (item 171), since a clip being stored ahead of the log's write holds
    /// the queue for seconds: the write then lands after the wait, and a kill before it loses it (item 172's codex-1).
    /// On the main actor, for the owner's own action, never on the trigger path.
    @discardableResult
    func waitForQueuedWrites(atMost seconds: TimeInterval) -> Bool {
        let through = DispatchSemaphore(value: 0)
        ioQueue.async { through.signal() }
        return through.wait(timeout: .now() + seconds) == .success
    }

    func setSyncState(_ state: CloudSyncState, for id: UUID) {
        guard let idx = events.firstIndex(where: { $0.id == id }) else { return }
        // Monotonic at synced (34.H9): several retry paths can race one event — the fast
        // fact, the full upload, reconnect, foreground and log-open retries — and a LATE
        // duplicate's failure must not walk an already-synced event back to pending or
        // local-only. The record is on the server; a red badge would be false, and the
        // observed-failure escalation (ADR 0001) must never fire off a duplicate's loss.
        guard Self.mayTransitionSyncState(from: events[idx].cloudSyncState, to: state) else { return }
        events[idx].cloudSyncState = state
        persist()
    }

    /// Pure (unit-tested): `.synced` is terminal except to itself.
    nonisolated static func mayTransitionSyncState(from: CloudSyncState, to: CloudSyncState) -> Bool {
        from != .synced || to == .synced
    }

    /// Reopens one `.synced` event for upload (item 65, finding 3): the one bounded retry
    /// (item 54) attaches media to a record that was already `.synced` WITHOUT any — its meta had
    /// landed and there was nothing else to send — so the record now carries something the cloud
    /// copy lacks, and a failed upload of it must be retried like any other. The monotonic guard
    /// would refuse the walk back; this is the second sanctioned path around it, beside
    /// `requeueAllForReupload`, for the same reason: "synced" has stopped being true.
    func reopenForReupload(_ id: UUID) {
        guard let idx = events.firstIndex(where: { $0.id == id }),
              events[idx].cloudSyncState == .synced else { return }
        events[idx].cloudSyncState = .pending
        persist()
    }

    /// `update` and `reopenForReupload` as ONE write (item 155's S1, Codex's second look): a capture's completion
    /// writes the event's final state, media attached, and reopens it if a sparse upload during the capture marked
    /// it synced, in the same persisted snapshot. As two calls they were two queued writes, and the first put the
    /// media beside the synced state on disk: a kill between them left an event the sweep skipped and whose photo
    /// the byte cap deleted as a cloud-backed copy, unmarked. The monotonic rule applies as in `update`; the walk
    /// back from synced is the one `reopenForReupload` sanctions, for the same reason. Local captures only: a
    /// mirrored download is never reopened.
    func updateAndReopenForReupload(_ event: Event) {
        guard let idx = events.firstIndex(where: { $0.id == event.id }) else { return }
        let before = events[idx]
        var merged = Self.preservingMonotonicFields(current: before, incoming: event)
        if merged.cloudSyncState == .synced { merged.cloudSyncState = .pending }
        events[idx] = merged
        persist()
        if Self.attachesMedia(before: before, after: merged) { scheduleByteCapPrune() }   // as `update` does
    }

    /// Requeues every synced event for re-upload after an iCloud encrypted-data reset
    /// (34.H13): Apple purged the cloud copies, so "synced" is no longer true of any of
    /// them. This is the one sanctioned path around the monotonic sync-state guard — the
    /// guard exists so a late duplicate's FAILURE can't walk a synced event back; this is
    /// the opposite case, a deliberate global truth-restoration. Returns how many changed.
    /// While the reading waits the log's records are not in memory: they are re-queued once a reload has read them (the
    /// owner's "2a"), each record reached now only once. Reached now are only the records whose copies the unlock takes,
    /// those this phone made while waiting (ADR 0091): a copy from iCloud under a record's ID is not re-queued (it is the
    /// capturing phone's to re-upload), and the record the log has under that ID is re-queued once the log is read
    /// (GPT-6-d.1).
    @discardableResult
    func requeueAllForReupload() -> Int {
        if isWaitingForUnlock {
            let reached = Self.copiesMadeWhileWaiting(events, made: madeWhileWaiting).map(\.id)
            requeueOwedAfterTheReading = (requeueOwedAfterTheReading ?? []).union(reached)
        }
        return requeueForReupload { _ in true }
    }

    /// The re-upload a reset asked while the reading waited, for the records it did not reach then (the owner's "2a"): at
    /// the end of a reload that settles, every other record of this phone's is re-queued once, and
    /// `onRequeuedAfterTheReading` hears how many.
    private func requeueWhatTheReadingOwes() {
        guard let reached = requeueOwedAfterTheReading else { return }
        requeueOwedAfterTheReading = nil
        let more = requeueForReupload { !reached.contains($0.id) }
        onRequeuedAfterTheReading?(more)
    }

    /// `requeueAllForReupload` for the events `picked` chooses (item 152's lead 13): the iCloud-copies check puts back
    /// only the records bound to the installation's verified account. Returns how many changed.
    @discardableResult
    func requeueForReupload(where picked: (Event) -> Bool) -> Int {
        let result = Self.requeuedForReupload(events, only: Set(events.filter(picked).map(\.id)))
        guard result.events != events else { return 0 }   // a receipt voided is saved too (item 174's codex-1)
        events = result.events
        persist()
        return result.changed
    }

    /// Pure (unit-tested): the log with every synced FIRST-HAND event returned to pending, and the
    /// upload receipts of every first-hand event it picks voided in a new generation, a partly
    /// uploaded capture's too (item 174's codex-1). A capture already pruned locally owes a new-generation loss check.
    /// Local-only and already-pending events keep their
    /// sync state — they are in the retry set regardless. Mirrors are excluded (eighth-review M4): the capturing device owns its
    /// evidence's re-upload, and re-publishing a mirror stamped this device's name — under
    /// `.allKeys`, racing the capturing device's richer re-upload — falsified provenance
    /// and could regress the cloud copy. The accepted residue: if the capturing device is
    /// gone, its mirrored copies stay local after an encrypted-data reset. `only`, when given, limits it to those
    /// events (item 152's lead 13).
    nonisolated static func requeuedForReupload(_ events: [Event], only: Set<UUID>? = nil) -> (events: [Event], changed: Int) {
        var changed = 0
        let out = events.map { e -> Event in
            guard !e.isMirrored, only?.contains(e.id) ?? true else { return e }
            var copy = e
            // iCloud's copies are gone, so what this phone noted as landed no longer says what iCloud holds, for a
            // partly uploaded capture as for a synced one (item 174's codex-1): void, in a new generation that no older
            // copy and no earlier upload's report can bring back. A generation at the largest integer, which only a
            // damaged or edited log has, stays there.
            copy.uploadedMedia = nil
            copy.receiptEpoch = min(e.receiptEpoch ?? 0, Int.max - 1) + 1
            // A capture already pruned while synced no longer has its local files or a current cloud receipt.
            // Owe the existing account-bound check in this generation before deciding whether its capture is lost.
            // Not for a record marked to stay: nothing of it was ever sent (ADR 0097's decision 6).
            if e.mediaFilename == nil, e.secondaryMediaFilename == nil, e.mediaDiscarded != true, e.keptLocal != true,
               e.primaryCamera != nil || e.secondaryCamera != nil {
                copy.mediaDiscardUnchecked = true
            }
            if e.cloudSyncState == .synced {
                copy.cloudSyncState = .pending   // iCloud's copy is gone
                if e.keptLocal != true { changed += 1 }   // one marked to stay never goes up again (ADR 0097's decision 6)
            }
            return copy
        }
        return (out, changed)
    }

    /// Flags events (captured during disarm PIN entry) as the owner's own handling,
    /// once a correct PIN confirmed it. The record is kept — the log stays append-only —
    /// just labelled so it doesn't read as a tamper.
    func markOwnerAttributed(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        var changed = false
        for idx in events.indices where ids.contains(events[idx].id) {
            events[idx].ownerAttributed = true
            changed = true
        }
        if changed { persist() }
    }

    /// The event's photo or clip file, for its screen, Share and an upload: nil without one, when its name is not a plain
    /// file name (`mediaFile(named:in:)`), or when what is under it is not a plain file, a link or a folder an edited
    /// backup put there (item 190's deepseek-5; the export's bundle already took none). A name with nothing under it yet
    /// keeps its URL, for the callers that look.
    func mediaURL(for event: Event) -> URL? {
        guard let name = event.mediaFilename, let url = Self.mediaFile(named: name, in: mediaDirectory) else { return nil }
        return Self.isPlainFileOrNothing(url) ? url : nil
    }

    /// The event's second camera's file, as `mediaURL(for:)`.
    func secondaryMediaURL(for event: Event) -> URL? {
        guard let name = event.secondaryMediaFilename, let url = Self.mediaFile(named: name, in: mediaDirectory) else { return nil }
        return Self.isPlainFileOrNothing(url) ? url : nil
    }

    /// The event's Vision reference still (item 239), for its screen, as `mediaURL(for:)`.
    func visionReferenceURL(for event: Event) -> URL? {
        guard let name = event.visionReferenceFilename, let url = Self.mediaFile(named: name, in: mediaDirectory) else { return nil }
        return Self.isPlainFileOrNothing(url) ? url : nil
    }

    /// A set-aside record's Vision reference still, as `setAsideMediaURL(for:)`.
    func setAsideVisionReferenceURL(for event: Event) -> URL? {
        guard Self.realDirectory(mediaDirectory), let name = event.visionReferenceFilename, Self.isStoredMediaName(name) else {
            return nil
        }
        return visionReferenceURL(for: event)
    }

    /// Saves a slow Vision trip's still (item 239, ADR 0081) under the name its record was born with, in the media folder,
    /// on the file queue, after the log write that names it: only for a record the log has under that name, only under a
    /// name of the store's own form, and never over a file already there. A kill before it leaves a record naming a file
    /// not on the phone, which the signer leaves out and the screen shows no still for, as for a photo. Sealed as every
    /// file of the store's is.
    func saveVisionReference(_ jpeg: Data, for event: Event) {
        guard let name = event.visionReferenceFilename, Self.isStoredMediaName(name),
              events.contains(where: { $0.id == event.id && $0.visionReferenceFilename == name }) else { return }
        ioQueue.async { [weak self, root] in   // weak: queued work never keeps the store alive (item 84)
            guard let self else { return }
            let media = Self.mediaDirectoryURL(in: root)
            guard Self.realDirectory(media) else { return }
            let file = media.appendingPathComponent(name)
            guard ProtectedFile.look(at: file) == .nothing else {
                Log.store.error("The Vision reference still was not saved: a file is already under its name")
                return
            }
            do {
                try self.writeSealed(jpeg, to: file)
            } catch {
                Log.store.error("The Vision reference still could not be saved: \(Log.ref(error), privacy: .public)")
            }
        }
    }

    /// A set-aside record's photo or clip file, for its screen (item 122): as `mediaURL(for:)`, and nil while the media
    /// folder is not a real folder, as a set-aside log's Share and Delete have it (ADR 0078's decision 5). The screen
    /// showed the file through a link an edited backup had put in the folder's place (item 226's Codex-5): the file was
    /// asked, the folder was not. A live event's screen, its Share and its upload still read through `mediaURL(for:)`
    /// (the owner's ruling of 2026-11-10; BACKLOG item 224's point 7). And nil for a name the store never gives
    /// (`isStoredMediaName`, item 231's Codex-10): a set-aside log names no file by one, here as in its Share and its
    /// Delete, so the screen shows the record's thumbnail only, as for a name that is not a plain file name.
    func setAsideMediaURL(for event: Event) -> URL? {
        guard Self.realDirectory(mediaDirectory), let name = event.mediaFilename, Self.isStoredMediaName(name) else { return nil }
        return mediaURL(for: event)
    }

    /// A set-aside record's second camera's file, as `setAsideMediaURL(for:)`.
    func setAsideSecondaryMediaURL(for event: Event) -> URL? {
        guard Self.realDirectory(mediaDirectory), let name = event.secondaryMediaFilename, Self.isStoredMediaName(name) else {
            return nil
        }
        return secondaryMediaURL(for: event)
    }

    /// Whether what is at `url` is a plain file, or nothing: its own attributes, a link's never followed (item 190).
    nonisolated static func isPlainFileOrNothing(_ url: URL) -> Bool {
        guard let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType else {
            return true
        }
        return type == .typeRegular
    }

    /// Whether what is at `url` is a plain file: its own attributes, a link's never followed, and a folder is not one.
    /// The rule for a set-aside log and for each photo or clip it names, in its list and its Share, and for the
    /// launch's sweep (item 218's Codex-1): only an edited backup restored to the phone puts a link or a folder where
    /// the app keeps a file. It answers no for what could not be looked at, too; a set-aside log's Delete, which must
    /// tell that apart, asks `ProtectedFile.look(at:)` (item 228; ADR 0090), as the launch's reading of the store's files
    /// and the two sweeps' looks at the folder of captures still being saved do.
    nonisolated static func isPlainFile(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeRegular
    }

    /// The file a photo's or clip's name from the log stands for in the media folder `directory`, when the name is a
    /// plain file name: not empty, not "." or "..", with no "/" and no NUL (which ends a name at the file system); nil for
    /// any other name, which names no file (item 187, deepseek-3 on 09d997f, the owner's "a"). The app names its files
    /// by UUID; only a log restored from an edited backup holds another name, and would otherwise lead the limit to delete,
    /// or an upload to send, a file outside the media folder, or the folder itself. The one rule for every path a name
    /// from the log becomes, the signer's and the export's included.
    nonisolated static func mediaFile(named name: String, in directory: URL) -> URL? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { return nil }
        return directory.appendingPathComponent(name)
    }

    /// Whether `name` is a name the store gives a photo or clip: a UUID as `UUID().uuidString` writes it, in capitals,
    /// and ".jpg" or ".mov", byte for byte. Every build has given these names and no other (`store(_:ext:)`, and the
    /// attachment intents since they exist).
    ///
    /// The one rule for what a set-aside log names (item 231, Codex-10; the owner, 2026-11-11: "a, wording
    /// approved"): its record's screen shows, its Share carries and its Delete removes a file under such a name only.
    /// A set-aside log is searched for a name, not decoded, while its screen decodes its records, and the two must
    /// agree on what the log names. For a name of this form they do: JSON can write each of its characters as itself
    /// or as its unicode escape, the search reads both (`SetAsideLog.searchForms`), and no other text is the same name
    /// to the decoder or to a phone's file system, which tells capitals from lower case: plain digits, the letters
    /// here, hyphens and a dot have no equivalent form. For a wider name they did not: a quote's short escape and an
    /// accented letter as one character or as two each wrote one name two ways, so that Delete of one set-aside log
    /// took a photo another one's screen showed. A file under any other name is none of a set-aside log's. It stays;
    /// once no set-aside log is kept, the launch's sweep takes it if it has a UUID before its last dot and no record
    /// names it, and leaves it otherwise. A live event's screen, its Share and its upload read by
    /// `mediaFile(named:in:)` alone, as they did. One limit stays, on a volume that ignores case, which the
    /// Simulator's is and a phone's is not: there a row of the event log can name a set-aside log's photo in another
    /// case, and the app compares names.
    nonisolated static func isStoredMediaName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard bytes.count == 40 else { return false }
        for (index, byte) in bytes[..<36].enumerated() {
            switch index {
            case 8, 13, 18, 23:
                guard byte == UInt8(ascii: "-") else { return false }
            default:
                guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                    || (UInt8(ascii: "A")...UInt8(ascii: "F")).contains(byte) else { return false }
            }
        }
        let ending = Array(bytes[36...])
        return ending == Array(".jpg".utf8) || ending == Array(".mov".utf8)
    }

    /// A captured payload to persist. Stills arrive as in-memory JPEG data; clips
    /// arrive as a file already on disk (their temp URL) and are *moved*, never
    /// read into memory — so a 120 s until-clear clip never lands in RAM or on the
    /// main thread.
    enum MediaSource: Sendable {
        case still(Data)
        case clip(URL)
    }

    /// Result of a successful `store`: the on-disk filename plus a derived thumbnail.
    struct StoredMedia: Sendable {
        let filename: String
        let thumbnail: Data?
    }

    /// A first-hand capture's destination, recorded before its media is published. No event
    /// is created from this file: recovery requires an existing log/journal identity.
    private struct AttachmentIntent: Codable, Sendable {
        var version = 1
        let eventID: UUID
        let startDate: Date
        let secondary: Bool
        let camera: String
        let duration: Double?
        var captureIssue: String?
        let filename: String
        var byteCount: Int64 = 0
        var thumbnail: Data?
        /// The waiting clip's own file name, when the clip waits where the camera leaves it: a save that a refusal left
        /// undone runs again from it at the next launch or deferred load (1.8.2's step 63; BACKLOG 176).
        var source: String?
    }

    nonisolated private var attachmentDirectory: URL { root.appendingPathComponent("MediaAttachments") }
    /// The attachment folder's limit. A save is admitted with three entries free, for its manifest, its staging file and
    /// the temporary file that replaces the manifest (BACKLOG 176's codex-3).
    nonisolated private static let attachmentLimit = 1_200
    /// How far past its limit the folder is still read, so that one a kill left over it, under the earlier rule of two
    /// entries, is still recovered and cleaned rather than refused for good (codex-3).
    nonisolated private static let attachmentReadMargin = 8
    nonisolated private static let intentByteLimit: Int64 = 512_000

    /// Stores first-hand evidence with an explicit recovery destination. Pass the logged
    /// event and the capture's physical camera, slot and (for clips) duration. A protected,
    /// synced intent precedes publication of a completely saved file. Relaunch can attach
    /// that file even if the caller's update never runs. Unknown, mirrored, occupied or
    /// mismatched targets fail without consuming the source. Downloads keep using the
    /// context-free overload: their placement must be decided after awaiting the download.
    /// Retained staging payloads plus the incoming payload must fit the media byte cap;
    /// an overfull or unreadable staging area refuses admission before consuming the source.
    /// Returns nil on any storage failure; a save whose own file the recovery attached while
    /// it ran returns that file (BACKLOG 176's codex-1). This does not claim power-cut atomicity across
    /// directory renames; recovery validates both the intent and the completed media.
    func store(_ source: MediaSource, ext: String, attachingTo event: Event,
               secondary: Bool = false, camera: String, duration: Double? = nil,
               captureIssue: String? = nil) async -> StoredMedia? {
        guard acceptsWrites,
              let current = events.first(where: { $0.id == event.id }), current.startDate == event.startDate,
              camera == "front" || camera == "rear",
              duration.map({ $0.isFinite && $0 >= 0 }) ?? true else { return nil }
        switch source {
        case .still: guard ext == "jpg", duration == nil else { return nil }
        case .clip: guard ext == "mov" else { return nil }
        }
        var intent = AttachmentIntent(eventID: event.id, startDate: event.startDate, secondary: secondary,
                                      camera: camera, duration: duration, captureIssue: captureIssue, filename: UUID().uuidString + "." + ext)
        if case .clip(let url) = source, waits(url) { intent.source = url.lastPathComponent }
        guard Self.accepts(intent, for: current) else { return nil }
        let pending = intent
        let saved: (StoredMedia, Int64)? = await withCheckedContinuation { continuation in
            ioQueue.async {
                let stored = self.storeRecoverably(source, intent: pending)
                let file = stored.map { Self.mediaDirectoryURL(in: self.root).appendingPathComponent($0.filename) }
                continuation.resume(returning: stored.map { ($0, file.flatMap(Self.regularSize) ?? 0) })
            }
        }
        let stored = saved?.0
        #if DEBUG
        if let stored { attachmentPublishedForTesting?(event.id, stored.filename) }
        #endif
        // Publication suspends the caller. A deletion/discard or another attachment during
        // that interval must not be undone by the late result. The durable intent remains
        // subject to these same checks at recovery; the saved bytes are not destroyed here.
        // The recovery attaching this very file meanwhile (a retry's, at launch) completes the
        // save rather than refusing it (BACKLOG 176's codex-1).
        guard let stored, let latest = events.first(where: { $0.id == event.id }) else { return nil }
        let slot = intent.secondary ? latest.secondaryMediaFilename : latest.mediaFilename
        guard slot == stored.filename || Self.accepts(intent, for: latest) else { return nil }
        onFirstHandMediaStored(latest, saved?.1 ?? 0)   // the armed session's allowance counts it (ADR 0114)
        return stored
    }

    nonisolated private static func accepts(_ intent: AttachmentIntent, for event: Event) -> Bool {
        // A capture the byte limit discarded takes no late file, marked lost or its check owed (item 166's codex-24).
        guard event.id == intent.eventID, event.startDate == intent.startDate,
              !event.isMirrored, !event.isStateChange, event.mediaDiscarded != true,
              event.mediaDiscardUnchecked != true else { return false }
        let filename = intent.secondary ? event.secondaryMediaFilename : event.mediaFilename
        let camera = intent.secondary ? event.secondaryCamera : event.primaryCamera
        let otherFilename = intent.secondary ? event.mediaFilename : event.secondaryMediaFilename
        let otherCamera = intent.secondary ? event.primaryCamera : event.secondaryCamera
        return filename == nil && (camera == nil || camera == intent.camera)
            && (otherFilename == nil || otherCamera != intent.camera)
    }

    /// Reject links (including multiply linked files), directories and unexpectedly large
    /// manifests before reading them. Parent directories are checked separately.
    nonisolated private static func regularSize(_ url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.referenceCount] as? NSNumber)?.intValue == 1 else { return nil }
        return (attrs[.size] as? NSNumber)?.int64Value
    }

    /// Whether what is at `url` is a real folder: its own attributes, so a link to a folder is not one. A set-aside
    /// log's Share asks it of the media folder too (item 218's Codex-1).
    nonisolated static func realDirectory(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type]) as? FileAttributeType == .typeDirectory
    }

    /// Bounded capacity for pending slots and interrupted staging files. Enumeration and decoding are bounded; a
    /// directory more than a few entries past its limit, or unreadable, refuses new work and orphan deletion.
    nonisolated private func attachmentFiles() -> [URL]? { Self.attachmentFiles(in: root) }

    nonisolated private static func attachmentFiles(in root: URL) -> [URL]? {
        let attachmentDirectory = root.appendingPathComponent("MediaAttachments")
        guard realDirectory(root), realDirectory(attachmentDirectory) else { return nil }
        var failed = false
        guard let enumerator = FileManager.default.enumerator(at: attachmentDirectory,
            includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants],
            errorHandler: { _, _ in failed = true; return false }) else { return nil }
        var files: [URL] = []
        for case let url as URL in enumerator {
            guard files.count < attachmentLimit + attachmentReadMargin else { return nil }
            files.append(url)
        }
        return failed ? nil : files
    }

    nonisolated private func readIntent(_ url: URL) -> AttachmentIntent? {
        guard Self.mayBeIntent(url), let data = try? Data(contentsOf: url) else { return nil }
        return Self.validIntent(data, at: url)
    }

    /// A file whose name and size an intent's could be: a regular `<UUID>.json` within the intent's byte limit.
    nonisolated private static func mayBeIntent(_ url: URL) -> Bool {
        guard url.pathExtension == "json", UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
              let size = regularSize(url), size <= intentByteLimit else { return false }
        return true
    }

    nonisolated private static func validIntent(_ data: Data, at url: URL) -> AttachmentIntent? {
        guard let intent = try? StoredJSON.decode(AttachmentIntent.self, from: data), intent.version == 1,
              intent.camera == "front" || intent.camera == "rear",
              intent.duration.map({ $0.isFinite && $0 >= 0 }) ?? true,
              intent.startDate.timeIntervalSinceReferenceDate.isFinite,
              intent.byteCount > 0, intent.byteCount <= maxMediaBytes,
              intent.filename == url.deletingPathExtension().lastPathComponent + ".jpg"
                || intent.filename == url.deletingPathExtension().lastPathComponent + ".mov",
              intent.filename.hasSuffix(".mov") || intent.duration == nil else { return nil }
        return intent
    }

    /// The file names of the clips the attachment intents name as waiting where the camera left them (1.8.2's step 63:
    /// a refused save leaves its clip there, and the next launch's `attachWaitingClips` saves it from its intent), read
    /// without loading the store, in the store's folder `root`, which the launch hands the camera's sweep (BACKLOG 180's
    /// A3; BACKLOG 265). Nil when the intents cannot all be
    /// read (they are sealed while the phone is locked, as every file of the store's is, or the folder is past its
    /// limit): the sweep must then remove nothing. A file that is not a valid intent names no clip, as the launch would
    /// not save from it either.
    nonisolated static func waitingClipNamesClaimedByIntents(in root: URL) -> Set<String>? {
        // A link that cannot be reached is not "no folder" (item 224's point 11): `attachmentFiles` reads a real folder only.
        guard ProtectedFile.look(at: root.appendingPathComponent("MediaAttachments")) != .nothing else { return [] }
        guard let files = attachmentFiles(in: root) else { return nil }
        var names: Set<String> = []
        for url in files where mayBeIntent(url) {
            guard let data = try? Data(contentsOf: url) else { return nil }   // sealed or unreadable: it might name any
            if let source = validIntent(data, at: url)?.source { names.insert(source) }
        }
        return names
    }

    nonisolated private func syncFile(_ url: URL) throws {
        #if DEBUG
        if switchesForTesting.sealed { throw CocoaError(.fileWriteNoPermission) }   // reopened by path (step 63)
        #endif
        let result = Self.fullSync(try FileHandle(forWritingTo: url))
        guard result.synced else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Serial-queue admission for staging bytes, separate from pruning committed media.
    /// Count logical file lengths (including sparse files), never allocated blocks. Unknown
    /// sizes and links fail closed; a file is measured, never opened, since a phone locked
    /// past its grace period refuses to reopen one (1.8.2's step 63). Subtracting from the
    /// remaining budget avoids overflow. Refusal neither deletes evidence nor moves the incoming source.
    nonisolated private static func admitsStaging(incomingBytes: Int64, files: [URL]) -> Bool {
        guard incomingBytes > 0, incomingBytes <= maxMediaBytes else { return false }
        var remaining = maxMediaBytes
        for url in files where url.pathExtension == "pending" {
            guard let bytes = regularSize(url), bytes >= 0, bytes <= remaining else { return false }
            remaining -= bytes
        }
        return incomingBytes <= remaining
    }

    /// Runs only on ioQueue. The final rename is the commit marker: a kill before it leaves
    /// only the original temporary source or staging bytes, never attachable evidence.
    nonisolated private func storeRecoverably(_ source: MediaSource, intent initial: AttachmentIntent) -> StoredMedia? {
        let fm = FileManager.default
        guard Self.realDirectory(root) else { return nil }
        let media = Self.mediaDirectoryURL(in: root)
        let directory = Self.ensured(attachmentDirectory)
        guard Self.realDirectory(root), Self.realDirectory(media), Self.realDirectory(directory),
              let files = attachmentFiles(), files.count <= Self.attachmentLimit - 3,
              !files.contains(where: {
                  guard let held = readIntent($0) else { return false }
                  return held.eventID == initial.eventID
                    && (held.secondary == initial.secondary || held.camera == initial.camera)
                    && Self.regularSize(media.appendingPathComponent(held.filename)) == held.byteCount
              }) else { return nil }
        var intent = initial
        let stem = String(intent.filename.dropLast(4))
        let manifest = directory.appendingPathComponent(stem + ".json")
        let staged = directory.appendingPathComponent(stem + ".pending")
        let destination = media.appendingPathComponent(intent.filename)
        do {
            switch source {
            case .still(let bytes): intent.byteCount = Int64(bytes.count)
            case .clip(let url):
                guard let size = Self.regularSize(url) else { return nil }
                intent.byteCount = size
            }
            guard Self.admitsStaging(incomingBytes: intent.byteCount, files: files) else { return nil }
            // Each file is written and flushed through the handle that wrote it, never reopened by its path: a phone
            // locked past its grace period refuses that reopen, and the save failed there (1.8.2's step 63; the audit's
            // lead 7, reproduced on the owner's iPhone Air).
            try writeSealed(JSONEncoder().encode(intent), to: manifest)
            switch source {
            case .still(let bytes):
                try writeSealed(bytes, to: staged)
                intent.thumbnail = CameraController.thumbnail(from: bytes)
            case .clip(let url):
                // AVFoundation needs the movie's recognized suffix. The staging name is
                // intentionally .pending (not published evidence), which it cannot decode.
                // Read the finished source before moving it; publication and protection
                // still complete before this thumbnail or filename reaches the caller.
                intent.thumbnail = CameraController.videoThumbnail(from: url, duration: intent.duration)
                // Flushed, and raised to the store's protection, while it still waits where the camera left it, whose
                // protection a sealed phone still opens: a refusal leaves it there, whole, for the next launch, never
                // deleted (step 63). The move keeps the file and its protection.
                guard Self.fullSync(try FileHandle(forWritingTo: url)).synced else { throw CocoaError(.fileWriteUnknown) }
                try raiseClipProtection(url)
                try fm.moveItem(at: url, to: staged)
            }
            #if DEBUG
            switchesForTesting.stagedCopy?(staged)
            #endif
            guard Self.regularSize(staged) == intent.byteCount else { throw CocoaError(.fileReadCorruptFile) }
            let data = try JSONEncoder().encode(intent)
            guard data.count <= Self.intentByteLimit else { throw CocoaError(.fileWriteUnknown) }
            try writeSealed(data, to: manifest)
            try fm.moveItem(at: staged, to: destination)
            return StoredMedia(filename: intent.filename, thumbnail: intent.thumbnail)
        } catch {
            // Keep the intent and any fully protected staging bytes for conservative cleanup.
            // No final filename was published, so recovery cannot mistake a partial write for success.
            Log.store.error("Recoverable media save failed: \(Log.ref(error), privacy: .public)")
            return nil
        }
    }

    /// Where the camera leaves its recordings (`CameraController.pendingClipsFolder`).
    nonisolated private var waitingClipsFolder: URL {
        #if DEBUG
        if let folder = switchesForTesting.pendingClipsFolder { return folder }
        #endif
        return CameraController.pendingClipsFolder
    }

    /// Whether `url` is a recording waiting where the camera leaves it.
    nonisolated private func waits(_ url: URL) -> Bool {
        url.deletingLastPathComponent().standardizedFileURL.path == waitingClipsFolder.standardizedFileURL.path
            && Self.isRecordingName(url.lastPathComponent)
    }

    /// Whether an intent's clip still waits where the camera left it (BACKLOG 180's codex-1): a clip that cannot be looked
    /// at counts as waiting, so its intent is kept rather than aged out.
    nonisolated private func sourceStillWaits(_ intent: AttachmentIntent) -> Bool {
        guard let name = intent.source else { return false }
        let clip = waitingClipsFolder.appendingPathComponent(name)
        guard waits(clip) else { return false }
        do {
            _ = try FileManager.default.attributesOfItem(atPath: clip.path)
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return false
        } catch {
            return true
        }
    }

    /// A recording's own file name: a UUID and ".mov", with no path in it.
    nonisolated private static func isRecordingName(_ name: String) -> Bool {
        name.hasSuffix(".mov") && UUID(uuidString: String(name.dropLast(4))) != nil
    }

    /// Asks for an upload pass once the waiting-clip retry has attached a clip: its recovery can land after the launch's
    /// own pass chose its records (BACKLOG 176's codex-5). The engine supplies it, as for a late camera file.
    var mediaAttachedLate: () -> Void = {}

    /// 1.8.2's step 63: the saves a refusal left undone, run again from the clips still waiting where the camera left
    /// them, each from its own intent, which names the clip; what they publish the recovery then attaches, under the same
    /// checks as at launch, and an upload pass is asked for. Off the main actor, as any save; at launch and at the
    /// deferred load only (BACKLOG 176), when every clip it finds is from an earlier run of the app, whose capture has
    /// ended: at an unlock a capture could be saving, or still holding the event of a clip it could not save.
    private func attachWaitingClips() {
        guard acceptsWrites else { return }
        ioQueue.async { [weak self] in
            guard let self, let files = self.attachmentFiles() else { return }
            let media = self.root.appendingPathComponent("Media")
            var saved = false
            for url in files {
                guard let intent = self.readIntent(url), let name = intent.source,
                      Self.regularSize(media.appendingPathComponent(intent.filename)) != intent.byteCount else { continue }
                let clip = self.waitingClipsFolder.appendingPathComponent(name)
                guard self.waits(clip), FileManager.default.fileExists(atPath: clip.path) else { continue }
                var retry = intent
                retry.thumbnail = nil
                if self.storeRecoverably(.clip(clip), intent: retry) != nil { saved = true }
            }
            guard saved else { return }
            Task { @MainActor [weak self] in
                if self?.recoverMediaAttachments() == true { self?.mediaAttachedLate() }
            }
        }
    }

    /// Reads only bounded local intents after log/journal recovery, also on deferred unlock.
    /// Applies enrichment to the current event, never replaces its other metadata. Conflicts,
    /// unknown identities, missing/partial media and corrupt intents remain unattached.
    /// Answers whether it attached any.
    @discardableResult
    private func recoverMediaAttachments() -> Bool {
        guard acceptsWrites else { return false }
        let recovered: [AttachmentIntent] = ioQueue.sync {
            guard Self.realDirectory(root), Self.realDirectory(root.appendingPathComponent("Media")),
                  let files = attachmentFiles() else { return [] }
            return files.compactMap { url in
                guard let intent = readIntent(url),
                      Self.regularSize(root.appendingPathComponent("Media").appendingPathComponent(intent.filename))
                        == intent.byteCount else { return nil }
                return intent
            }
        }
        // Two conflicting intents for one slot are ambiguous; directory order is never a decision.
        let grouped = Dictionary(grouping: recovered) { "\($0.eventID)-\($0.secondary)" }
        let cameras = Dictionary(grouping: recovered) { "\($0.eventID)-\($0.camera)" }
        var changed = false
        for intents in grouped.values where intents.count == 1 {
            let intent = intents[0]
            guard cameras["\(intent.eventID)-\(intent.camera)"]?.count == 1 else { continue }
            guard let idx = events.firstIndex(where: { $0.id == intent.eventID }),
                  Self.accepts(intent, for: events[idx]) else { continue }
            if let issue = intent.captureIssue, CaptureFailureReason(rawValue: issue) != nil {
                var issues = events[idx].captureFailuresByCamera ?? [:]
                issues[intent.camera] = issue
                events[idx].captureFailuresByCamera = issues
            }
            if intent.secondary {
                events[idx].secondaryMediaFilename = intent.filename
                events[idx].secondaryCamera = intent.camera
                events[idx].secondaryDuration = intent.duration
            } else {
                events[idx].mediaFilename = intent.filename
                events[idx].primaryCamera = intent.camera
                events[idx].primaryDuration = intent.duration
                if let thumbnail = intent.thumbnail { events[idx].thumbnailData = thumbnail }
            }
            if events[idx].cloudSyncState == .synced { events[idx].cloudSyncState = .pending }
            changed = true
        }
        if changed {
            persist()
            scheduleByteCapPrune()   // recovered media counts toward the byte limit too (Codex's V3)
        }
        return changed
    }

    /// Retires only intents whose matching attachment is in a fully synced snapshot. The
    /// caller must supply a just-written or freshly disk-decoded snapshot on ioQueue, with
    /// no intervening metadata writes. A failed write/sync keeps the recovery record. On a clean launch, abandoned entries
    /// age out after 30 days, with at most 1,207 directory entries (the limit and a few past it) examined per pass; while
    /// any remain, the ordinary 24-hour media sweep stays suspended. Corrupt/locked logs
    /// never authorize this cleanup. Only UUID-named regular files in our own folder go.
    nonisolated private func checkpointAttachments(persistedSnapshot: [Event], cleanLoad: Bool, logURL: URL,
                                                   protectedReferences: Set<String> = []) {
        guard let files = attachmentFiles(), !files.isEmpty else { return }
        do { try syncFile(logURL) } catch { return }
        let byID = Dictionary(persistedSnapshot.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for url in files {
            let intent = readIntent(url)
            let event = intent.flatMap { byID[$0.eventID] }
            let attached = intent.map { item in
                guard let event, event.startDate == item.startDate else { return false }
                return (item.secondary ? event.secondaryMediaFilename : event.mediaFilename) == item.filename
            } ?? false
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
            let expired = cleanLoad && modified.map { Date().timeIntervalSince($0) > 30 * 86_400 } == true
            // A committed file still awaiting an eligible attachment is never aged out, nor the intent of a clip still
            // waiting where the camera left it: its retry saves from that intent (BACKLOG 180's codex-1).
            let recoverable = intent.flatMap { item in
                event.map { Self.accepts(item, for: $0)
                    && (Self.regularSize(root.appendingPathComponent("Media").appendingPathComponent(item.filename))
                        == item.byteCount || sourceStillWaits(item)) }
            } ?? false
            // Journal-only recovery may not yet exist in the durable log. Memory can
            // veto aging, but can never authorize successful attachment retirement.
            let protectedInMemory = intent.map { protectedReferences.contains($0.filename) } ?? false
            guard attached || (expired && !recoverable && !protectedInMemory),
                  ["json", "pending"].contains(url.pathExtension),
                  UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                  let size = Self.regularSize(url) else { continue }
            // An I/O/Data Protection failure is not corruption. Keep unreadable intents;
            // an oversized manifest is already known invalid without allocating its bytes.
            if !attached, url.pathExtension == "json", size <= Self.intentByteLimit,
               (try? Data(contentsOf: url)) == nil { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Persists a captured payload and derives its thumbnail entirely OFF the main
    /// actor. Both are heavy for clips (tens of MB / a video-frame decode), and
    /// doing them on `@MainActor` hitched the UI at exactly the moment the app
    /// needs to stay responsive. Returns nil if the write/move fails, so callers
    /// never reference media that isn't there.
    nonisolated func store(_ source: MediaSource, ext: String) async -> StoredMedia? {
        await withCheckedContinuation { cont in
            ioQueue.async {
                let name = UUID().uuidString + "." + ext
                let dest = Self.mediaDirectoryURL(in: self.root).appendingPathComponent(name)
                do {
                    let thumbnail: Data?
                    switch source {
                    case .still(let data):
                        try data.write(to: dest, options: self.writeProtection)
                        thumbnail = CameraController.thumbnail(from: data)
                    case .clip(let url):
                        if FileManager.default.fileExists(atPath: dest.path) {
                            try? FileManager.default.removeItem(at: dest)
                        }
                        try FileManager.default.moveItem(at: url, to: dest)
                        // `moveItem` carries the temp file's protection, not the media
                        // directory's, so this has to be re-applied — and it is part of storing
                        // the clip, not a nicety after it. It used to be `try?`, which reported
                        // success for a clip left at weaker protection than every still beside
                        // it: readable on a locked device, in the one file most likely to show a
                        // face. Failing here is honest — the capture is reported as not stored,
                        // which is what the badge and the retry path already know how to handle.
                        try Self.applyClipProtectionOrRemove(at: dest, applying: self.raiseClipProtection)
                        thumbnail = CameraController.videoThumbnail(from: dest)
                    }
                    cont.resume(returning: StoredMedia(filename: name, thumbnail: thumbnail))
                } catch {
                    Log.store.error("Failed to store media \(name, privacy: .public): \(Log.ref(error), privacy: .public) \(error, privacy: .private)")
                    cont.resume(returning: nil)
                }
            }
        }
    }

    /// Removes the media file `filename` that a download stored and did not attach (item 194's codex-2, the owner's "a"):
    /// only a plain name in the media folder that no record names, so another capture's evidence is never touched.
    func discardUnattached(_ filename: String) {
        guard !events.contains(where: { $0.mediaFilename == filename || $0.secondaryMediaFilename == filename }),
              let file = Self.mediaFile(named: filename, in: mediaDirectory) else { return }
        try? FileManager.default.removeItem(at: file)
    }

    /// Writes `data` to `url` under the store's protection ("complete unless open"), flushing it through the descriptor
    /// that wrote it, then renames it into place, replacing any file there (1.8.2's step 63, the audit's lead 7): a phone
    /// locked past its grace period lets such a file be created and written, but refuses to reopen one by its path, and
    /// refuses to change its class (`protects`, step 64). A leftover from a kill before the rename is a UUID-named file
    /// of the same kind, which the 30-day clean-up retires.
    nonisolated private func writeSealed(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        var flushed = false
        #if targetEnvironment(simulator)
        // The Simulator keeps no Data Protection, as Foundation's protection options do not there: a class set on the
        // Mac's own volume seals with the Mac's screen lock, and the suite failed while the Mac was locked.
        let protected = true
        #else
        let protected = Self.protects(descriptor)
        #endif
        if protected, (try? handle.write(contentsOf: data)) != nil {
            flushed = Self.fullSync(handle).synced   // and closes it
        } else {
            try? handle.close()
        }
        #if DEBUG
        if switchesForTesting.killBeforeReplacing, FileManager.default.fileExists(atPath: url.path) { throw CocoaError(.fileWriteUnknown) }
        #endif
        guard flushed, rename(temporary.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Data Protection's "complete unless open" class (class B), as `fcntl`'s F_SETPROTECTIONCLASS takes it.
    nonisolated static let completeUnlessOpenClass: Int32 = 2

    /// Gives a file the writer has just created the store's protection, "complete unless open", through the descriptor
    /// that created it, and answers whether the file has it. A file that has it already, from the store's folder, is
    /// left as it is: a sealed phone refuses any change of a "complete unless open" file's class, even to the same class
    /// (the owner's iPhone Air, 2026-10-28: EPERM, BACKLOG 176's step 64), while a file of a weaker class still takes it.
    /// `currentClass` and `setClass` stand in for `fcntl` only in tests.
    nonisolated static func protects(_ descriptor: Int32,
                                     currentClass: (Int32) -> Int32 = { fcntl($0, F_GETPROTECTIONCLASS) },
                                     setClass: (Int32) -> Bool = {
                                         fcntl($0, F_SETPROTECTIONCLASS, EventStore.completeUnlessOpenClass) != -1
                                     }) -> Bool {
        currentClass(descriptor) == completeUnlessOpenClass || setClass(descriptor)
    }

    /// Raises a clip to the store's protection ("complete unless open"), in place: one the camera left, or one just moved in
    /// (`store(_:ext:)`).
    nonisolated private func raiseClipProtection(_ url: URL) throws {
        #if DEBUG
        if switchesForTesting.clipProtectionRefused { throw CocoaError(.fileWriteNoPermission) }
        #endif
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen],
                                              ofItemAtPath: url.path)
    }

    /// Applies evidence-grade protection to a just-moved clip, as one transaction with the
    /// move: if the attribute cannot be applied, the file is REMOVED before the error is
    /// rethrown (34-review B3).
    ///
    /// F15 made this failure a real failure instead of a `try?` — correct — but forgot the
    /// file it leaves behind: the caller reports "not stored", so the event carries no
    /// filename, yet the moved clip stayed on disk at the temp file's weaker protection —
    /// readable on a locked device, invisible to the byte cap, and outside the tmp sweeper's
    /// reach. An untracked under-protected clip is the exact artefact the attribute exists
    /// to prevent, so failing must not manufacture one. `apply` is the store's
    /// `raiseClipProtection`, or a test's own: `setAttributes` cannot be made to fail on demand.
    nonisolated static func applyClipProtectionOrRemove(at dest: URL, applying apply: (URL) throws -> Void) throws {
        do { try apply(dest) }
        catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
    }

    // MARK: - Persistence

    /// Encodes and writes the metadata off the main actor (the array — thumbnails
    /// inline — can be large). A snapshot + serial queue keep writes ordered and
    /// race-free. `alsoRetiring` joins the checkpoint set on SUCCESS only: ids whose
    /// journal lines this snapshot makes obsolete even though their events are NOT in it
    /// (recovered-then-evicted, ext-review #3's second path) — once the file that omits
    /// them is durably down, their absence is deliberate, and their lines must stop
    /// resurrecting them at every launch. On failure nothing retires, so the journal
    /// still recovers them — the safe direction.
    private func persist(alsoRetiring: Set<UUID> = []) {
        journalRetirementsOwed.formUnion(alsoRetiring)   // owed until a checkpoint retires them, whatever this write does
        guard acceptsWrites else { return }   // never overwrite an un-backed-up (R-05) or still-encrypted (V-01) log
        let retiring = journalRetirementsOwed
        let snapshot = events
        writesQueued += 1
        let writeNumber = writesQueued
        savesOut += 1
        let url = metadataURL
        let options = writeProtection
        let cleanLoad = hasReadTheLog
        let owed = reportsOwed
        let owedURL = reportsOwedURL
        let owedFrozen = reportsOwedFrozen
        let removals = limitRemovalsAsRemoved
        let removalsURL = limitRemovalsURL
        let removalsFrozen = limitRemovalsFrozen
        #if DEBUG
        let observer = switchesForTesting.checkpointObserver   // read here, on the main actor (item 155's T1)
        let delay = switchesForTesting.writeDelay
        #endif
        ioQueue.async { [weak self] in
            #if DEBUG
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            #endif
            guard let self else { return }
            defer { Task { @MainActor in self.savesOut -= 1 } }
            #if DEBUG
            self.switchesForTesting.logSaveBegins?()
            #endif
            do {
                // The limit's removals before the log that drops them (item 182): a write that fails is tried again by the
                // next log write, and never holds this one up.
                if !removalsFrozen, removals != self.limitRemovalsOnDisk.get() {
                    _ = self.writeLimitRemovalsOnQueue(removals, to: removalsURL, options: options)
                }
                // A log never drops an event whose report is owed until that report is on disk (item 166's A1, codex-22):
                // a write of the reports owed that failed is tried again here, and the log waits while it fails.
                if owed != self.reportsOwedOnDisk.get(), !(owedFrozen && owed.isEmpty) {
                    guard !owedFrozen, self.writeReportsOwedOnQueue(owed, to: owedURL, options: options) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
                #if DEBUG
                if self.switchesForTesting.logSaveFails { throw CocoaError(.fileWriteUnknown) }   // read as the write runs
                #endif
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: options)
                self.checkpointAttachments(persistedSnapshot: snapshot, cleanLoad: cleanLoad, logURL: url)
                self.removeMediaOwedDeletion(notNamedIn: snapshot)
                #if DEBUG
                observer?(self.root, snapshot, data)
                #endif
                if self.persistFailedOnQueue.get() {
                    self.persistFailedOnQueue.set(false)
                    Task { @MainActor in self.persistDegraded = false }
                }
                // This snapshot is durably on disk — its events' journal lines are now
                // redundant and can be retired (on the main actor, the journal's one writer).
                let persistedIDs = Set(snapshot.map(\.id)).union(retiring)
                Task { @MainActor in self.scheduleJournalCheckpoint(persistedIDs: persistedIDs) }
                // A Delete's note goes once a saved log has its entry, never before (item 243's gpt6-astra-1); this
                // phone's own records are on disk now (ADR 0099's decision 1).
                let ownStored = Set(snapshot.lazy.filter { !$0.isMirrored }.map(\.id))
                Task { @MainActor in self.retireSetAsideDeletesOwed(storedIn: ownStored) }
                Task { @MainActor in self.noteOnDisk(ownStored) }
                // On disk: the signer may sign what it holds (item 90), on the main actor, never on the write's queue.
                Task { @MainActor in self.onDurableWrite?(writeNumber, snapshot) }
            } catch {
                Log.store.fault("Failed to persist event metadata: \(Log.ref(error), privacy: .public) \(error, privacy: .private)")
                if !self.persistFailedOnQueue.get() {
                    self.persistFailedOnQueue.set(true)
                    Task { @MainActor in self.persistDegraded = true }
                }
            }
        }
    }

    /// Tries a failed save of the log again, once (BACKLOG 290; ADR 0100's decision 6): asked by the five-minute check while
    /// armed and by the return to the screen. The file queue looks, after every save queued before now, whether the last one
    /// failed; if so, the log is saved by the ordinary `persist`, as it is then. A save queued since the asking is that try,
    /// whatever comes of it, so two askings at once make one. While the reading waits for the unlock, and on a frozen log,
    /// `persist` refuses as it always does.
    func tryAFailedSaveAgain() {
        let asked = writesQueued
        ioQueue.async { [weak self] in
            guard let self, self.persistFailedOnQueue.get() else { return }
            Task { @MainActor in
                if self.writesQueued == asked { self.persist() }
            }
        }
    }

    /// One save of the log as the owner taps ARM (full-15; ADR 0101's decision 3), by the ordinary `persist`: on an iPhone that
    /// was full before, no save has failed yet, and nothing would ask "Arm anyway". A save already waiting its turn is that
    /// try, the tap's own entry's or a second try's; and a second try asked for just before finds this one queued. The tap
    /// does not wait: the arming list says it as the save fails, and Start countdown asks `lastSaveFailed`.
    func saveForTheArm() {
        guard savesOut == 0 else { return }
        persist()
    }

    /// Whether the last save of the log failed, as the file queue has it after every save queued before now: the screens hear
    /// of it a moment later (`persistDegraded`). It waits `seconds` at most, for the owner's own tap: where a clip being
    /// stored holds the queue longer, the answer is what the screens have heard. The queue hurries for it.
    func lastSaveFailed(waitingAtMost seconds: TimeInterval) -> Bool {
        let through = DispatchSemaphore(value: 0)
        let answer = OSAllocatedUnfairLock(initialState: false)
        ioQueue.async(qos: .userInitiated, flags: .enforceQoS) { [persistFailedOnQueue] in
            let failed = persistFailedOnQueue.get()
            answer.withLock { $0 = failed }
            through.signal()
        }
        guard through.wait(timeout: .now() + seconds) == .success else { return persistDegraded }
        return answer.withLock { $0 }
    }

    /// Reads the log from disk, telling a SEALED file from a DAMAGED one (V-01, item 86 and its
    /// review):
    ///  - bytes that read and decode: the log;
    ///  - bytes that read but do not decode: damaged, whatever the lock state (a sealed file cannot
    ///    be read at all), so it is set aside at once;
    ///  - bytes that cannot be read: sealed while UIKit says the phone is locked, so the load
    ///    waits; set aside only once UIKit says the phone is unlocked and they still cannot be
    ///    read. UIKit's "locked" is not trusted to mean damaged (inside `MalinoisApp.init` it
    ///    reads an unlocked phone as locked, ADR 0016), and the app being on screen is not
    ///    trusted to mean unlocked (a lock-screen notification tap can make the app active an
    ///    instant before the keys arrive: KeychainService and RootView, found live 2026-08-30).
    ///  - a folder or a link in the log's place: set aside at once, whatever the lock state, and a link never followed,
    ///    whether or not its file can be reached (item 224's point 11; ADR 0090's decision 4);
    ///  - nothing there: no log, unless another file the launch reads is sealed, which makes the reading wait as a sealed
    ///    log does (item 242's A11; ADR 0090's decision 3).
    private func load() {
        idsOnDisk = []   // this phone's own records on disk, as this read finds them (ADR 0099's decision 1)
        let url = metadataURL
        let data: Data
        switch ProtectedFile.read(url, protectedDataAvailable: protectedDataAvailable) {
        case .nothing:
            if anotherFileIsSealed() {
                waitForUnlock()
            } else {
                // The log read is empty: at the unlock's reload, what was recorded meanwhile is not taken for records the
                // log held (the signer's history), and is merged back after the reading, as with a log read.
                events = []
                reading = .noLog
            }
            return
        case .sealed:
            // Sealed: a background push-launch before first unlock hits this on a HEALTHY
            // file, and renaming it — a metadata op that succeeds even while the content is
            // protected — would strand real evidence in a backup we never re-read (V-01).
            // Leave it untouched, block persist(), and try again at the unlock notice or
            // when the app becomes active.
            waitForUnlock()
            Log.store.info("events.json unreadable while the device reads as locked; deferring load until unlock")
            return
        case .notAPlainFile:
            // Nothing sealed is a folder or a link, so it is set aside whatever the lock state, never followed or read; but
            // while another file the launch reads is sealed the reading waits first, and sets it aside at the unlock,
            // where Home says so (a set-aside followed by a wait would end as no log, and say nothing).
            if anotherFileIsSealed() { waitForUnlock() } else { setAside(url) }
            return
        case .unreadable:
            setAside(url)   // broken on an unlocked phone, where nothing reads as sealed
            return
        case .bytes(let read):
            data = read
        }
        guard let decoded = try? StoredJSON.decode([Event].self, from: data) else {
            setAside(url)   // readable but undecodable: damaged, whatever the lock state
            return
        }
        // A file read with the log that is sealed makes the reading wait before the log's records are used: the wait never
        // has them in memory, only what was recorded meanwhile, which the limits and the unlock's merge rely on (ADR 0090,
        // amended: GPT-6-c1, c2).
        if anotherFileIsSealed() {
            waitForUnlock()
            return
        }
        // Copies from iCloud held to the limits a fresh one is read under: an older version saved them before 1.8.2's
        // step 32, and a refetch at the same revision does not replace them (codex-13 on 1.8.2). Written back when that
        // changed a row, so the disk no longer holds what was trimmed (codex-13's second look), once the journal and
        // the attachments are recovered (`writeBackBoundedCopies`, codex-18).
        // A row a 1.14 development build saved with the old mark is read as one that stays (ADR 0097's decision 5), and
        // written back so, with the copies held to their limits; an arm among them leaves the trim list (decision 6).
        forgetTrimsOfArmsWithTheOldMark(decoded)
        let bounded = decoded.map { CloudExfiltrator.boundedCopy($0.readingTheOldBackupMark) }
        events = bounded
        idsOnDisk = Set(decoded.lazy.filter { !$0.isMirrored }.map(\.id))
        reading = .read   // the in-memory log is the truth about the disk; any wait is over
        if bounded != decoded { boundedCopiesOwedAWrite = true }
    }

    /// Set by a load that held a copy to the limits: the log on disk still holds the copy as an older version saved it.
    private var boundedCopiesOwedAWrite = false

    /// Writes the log back when its load held a copy to the limits (codex-13's second look), after journal and
    /// attachment recovery (codex-18 on 1.8.2): a write's checkpoint ages out an attachment intent whose incident is
    /// not in what it writes, and before recovery an incident only the journal knows is not.
    private func writeBackBoundedCopies() {
        guard boundedCopiesOwedAWrite else { return }
        boundedCopiesOwedAWrite = false
        persist()
    }
}

// MARK: - Set-aside logs, and the wait for the unlock (beside the class, whose size the lint limits)

extension EventStore {
    /// Lists the set-aside event logs in the store's folder again (item 122).
    func refreshSetAsideLogs() {
        setAsideLogs = SetAsideLog.all(in: Self.ensured(root))
    }

    /// The photos and clips Share of a set-aside log leaves out (ADR 0087; item 241's A4, gpt6-astra-r1 and -m1): those a
    /// capture still being saved names, by its attachment intent, and those the log names. What is being saved is read
    /// first, off the main actor, and the log's names after: an intent goes only once a log that names its photo or clip
    /// has been written, which is after the log here took it, so a capture whose intent goes between the two reads is in
    /// the log by the second. A clip the launch's retry saves (`attachWaitingClips`) is published before the log names it
    /// (gpt6-astra-m1); its intent names it all along. Nil when what is being saved cannot be read: Share then makes no ZIP.
    /// Share's own reader (`mediaNamedByCapturesBeingSavedForShare`), which passes over what recovery never acts on
    /// (gpt6-astra-n1), not Delete's.
    func mediaSetAsideShareLeavesOut() async -> Set<String>? {
        let saving = await Task.detached { [self] in mediaNamedByCapturesBeingSavedForShare() }.value
        guard let saving else { return nil }
        return saving.union(SetAsideLogShare.liveMedia(of: events))
    }

    /// Deletes a set-aside log at the owner's word, from its screen (item 122's decision 3 (a); the owner, 2026-11-07: the
    /// photos and clips only it names go at once), then lists the set-aside logs again. Only a plain file named
    /// `events.corrupt-…` in the store's own folder is deleted: not a folder or a link under such a name, which only an
    /// edited backup restored to the phone can put there (item 218's Codex-1). With it go, at once, the photos and clips
    /// under a name the store gives (`isStoredMediaName`, item 231) whose names its bytes have (as written, or with a
    /// JSON escape read: item 230) and that nothing else names (`mediaGoingWithASetAsideLog`), plain files in a real
    /// media folder only. A log whose bytes cannot be read goes
    /// alone: what it names is not known, and the launch's sweep takes those once nothing names them. On the store's
    /// own queue, as the sweep is. The names the event log has in memory
    /// are read before the queue's turn; a record added meanwhile names a new file, since photos and clips are named by
    /// fresh UUIDs, and no set-aside log can name it (Fable's note in item 213: this relies on those names staying
    /// fresh).
    ///
    /// Its answer says what happened (item 227's DS-5): `.notDeleted` when the log was not deleted, and then nothing
    /// was; `.deleted` when it went with each photo and clip only it names, or was gone already; `.deletedMediaLeft`
    /// when it went and Malinois could not tell which photos and clips were only its own, or could not remove one. Any
    /// answer but `.deleted` is kept in `setAsideDeletionsToTell`, for the Event Log to say until the owner dismisses it.
    func deleteSetAsideLog(_ log: SetAsideLog) async -> SetAsideLogDeletion {
        await deleteSetAsideLogReporting(log).outcome
    }

    /// `deleteSetAsideLog`, with what the status entry of the Delete says (item 234's A1): whether the log's file went
    /// by this call, how many records it had and how many photos and clips went with it. The app's Delete is the
    /// engine's (`MonitoringEngine.deleteSetAsideLog`), which writes that entry.
    func deleteSetAsideLogReporting(_ log: SetAsideLog) async -> SetAsideLogDeletionReport {
        let storeRoot = Self.ensured(root)
        guard log.id.hasPrefix(SetAsideLog.namePrefix),
              log.url.deletingLastPathComponent().resolvingSymlinksInPath().path == storeRoot.resolvingSymlinksInPath().path
        else {
            keepToTell(.notDeleted)
            return SetAsideLogDeletionReport(outcome: .notDeleted, removedLog: false, records: nil, mediaRemoved: 0)
        }
        let inMemory = Set(events.flatMap(\.storedMediaNames))
        let report = await withCheckedContinuation { (done: CheckedContinuation<SetAsideLogDeletionReport, Never>) in
            ioQueue.async { [self] in
                done.resume(returning: deleteSetAsideLogOnQueue(log.url, root: storeRoot, inMemory: inMemory))
            }
        }
        keepToTell(report.outcome)
        refreshSetAsideLogs()
        return report
    }

    /// Keeps a Delete's answer for the Event Log to say, each kind once: not a whole delete, which has nothing to tell
    /// and takes nothing away from what an earlier Delete left to tell.
    private func keepToTell(_ outcome: SetAsideLogDeletion) {
        guard outcome != .deleted, !setAsideDeletionsToTell.contains(outcome) else { return }
        setAsideDeletionsToTell.append(outcome)
    }

    /// The owner dismissed the Event Log's notice of `outcome`.
    func setAsideDeletionWasTold(_ outcome: SetAsideLogDeletion) {
        setAsideDeletionsToTell.removeAll { $0 == outcome }
    }

    /// `deleteSetAsideLog`'s work on the store's queue: the file first, so a failure leaves its photos and clips with it.
    /// Only a plain file is a set-aside log, and only plain files in a real media folder go with it (item 218's Codex-1):
    /// a folder under either name went with everything in it, a link's bytes are another file's, and a link in the media
    /// folder's place leads into another folder. A plain file that cannot be read still goes, alone. One that cannot
    /// even be looked at is not deleted, and is not taken for a log already gone (item 228's Codex-7). And only a file
    /// under a name the store gives goes with it (`isStoredMediaName`, item 231's Codex-10): a file under any other
    /// name is not the log's, stays, and is nothing to tell.
    ///
    /// Once the log is gone, each place where Malinois cannot tell which photos and clips are only its own, or cannot
    /// remove one, answers `.deletedMediaLeft` (item 227's DS-5): the log's bytes, the media folder's listing, the event
    /// log on disk, a capture's record or another set-aside log could not be read, something that is not a real folder
    /// is in the media folder's place, what is under a photo's name there could not be looked at (item 228's Codex-8),
    /// a link or a folder is where the event log is kept or a link where the captures still being saved are (item
    /// 229's Codex-9: nothing is asked through a link), or a removal failed. Each of these left the photos and clips
    /// without a word.
    nonisolated private func deleteSetAsideLogOnQueue(_ file: URL, root: URL, inMemory: Set<String>) -> SetAsideLogDeletionReport {
        #if DEBUG
        switchesForTesting.setAsideDeleteBegins?(root)
        #endif
        let manager = FileManager.default
        // What the Delete's status entry says (item 234's A1), as far as this call got.
        var removedLog = false
        var records: Int?
        var removed = 0
        func answer(_ outcome: SetAsideLogDeletion) -> SetAsideLogDeletionReport {
            SetAsideLogDeletionReport(outcome: outcome, removedLog: removedLog, records: records, mediaRemoved: removed)
        }
        switch ProtectedFile.look(at: file) {
        case .plainFile:
            break
        case .nothing:
            // The log is gone already (its Delete asked twice, the first still under way when the second was), which
            // is what was asked.
            return answer(.deleted)
        case .notAPlainFile, .notKnown:
            // A folder or a link there is not a set-aside log. And where the look failed, the log may well be there:
            // nothing is deleted, and that is not a log already gone (item 228's Codex-7).
            return answer(.notDeleted)
        }
        let bytes = try? Data(contentsOf: file)
        guard (try? manager.removeItem(at: file)) != nil else { return answer(.notDeleted) }
        removedLog = true
        guard let bytes else { return answer(.deletedMediaLeft) }
        records = SetAsideLog.reading(bytes).records.count
        let media = Self.mediaDirectoryURL(in: root)
        // The media folder is made whenever it is asked for, so what is not a real folder here is a link or a file in
        // its place: nothing is looked at through it, and what is left is not known.
        guard Self.realDirectory(media) else { return answer(.deletedMediaLeft) }
        guard let onPhone = try? manager.contentsOfDirectory(atPath: media.path) else { return answer(.deletedMediaLeft) }
        var named: [String] = []
        // Only a file under a name the store gives is the log's (item 231's Codex-10): for such a name the search
        // finds every spelling, in this log and in the others. A name with a UUID before its last dot and anything
        // after it was taken too, and for those one log's spelling was found and another's was not. One search of the
        // log collects every such name, not one for each file in the media folder (item 232's DS-5).
        let inTheLog = SetAsideLog.storedMediaNames(in: SetAsideLog.searchForms(of: bytes))
        for name in onPhone where inTheLog.contains(name) {
            switch ProtectedFile.look(at: media.appendingPathComponent(name)) {
            case .plainFile:
                named.append(name)
            case .notAPlainFile, .nothing:
                // A folder or a link under a photo's name is no photo of the log's, and a file that went after the
                // listing is no longer on the phone.
                continue
            case .notKnown:
                // Whether this is a photo of the log's cannot be told, so nothing more is removed, and the owner is
                // told: it was passed over as if it were no file, and the delete counted as a whole one (item 228's
                // Codex-8).
                return answer(.deletedMediaLeft)
            }
        }
        guard !named.isEmpty else { return answer(.deleted) }
        guard let onDisk = Self.mediaNamedOnDisk(in: root) else { return answer(.deletedMediaLeft) }
        guard let saving = mediaNamedByCapturesBeingSaved() else { return answer(.deletedMediaLeft) }
        guard let otherLogs = Self.mediaNamesSetAsideLogsReference(named, in: root) else { return answer(.deletedMediaLeft) }
        let going = Self.mediaGoingWithASetAsideLog(named: named, inMemory: inMemory, onDisk: onDisk, otherLogs: otherLogs,
                                                    saving: saving)
        let left = going.filter { (try? manager.removeItem(at: media.appendingPathComponent($0))) == nil }
        Log.store.info("A set-aside log deleted at the owner's word, with \(going.count - left.count, privacy: .public) photo(s) and clip(s) only it named")
        removed = going.count - left.count
        return answer(left.isEmpty ? .deleted : .deletedMediaLeft)
    }

    /// Pure (unit-tested): which of `named`, the photos and clips a deleted set-aside log names, go with it (item 122): none the
    /// event log names, in memory or on disk; none another set-aside log may name; none a capture still being saved names;
    /// and none at all when the log on disk or a capture's record could not be read (nil).
    nonisolated static func mediaGoingWithASetAsideLog(named: [String], inMemory: Set<String>, onDisk: Set<String>?,
                                                       otherLogs: Set<String>, saving: Set<String>?) -> [String] {
        guard let onDisk, let saving else { return [] }
        return named.filter { !inMemory.contains($0) && !onDisk.contains($0) && !otherLogs.contains($0) && !saving.contains($0) }
    }

    /// The photos and clips the event log on disk names: none when nothing is under the log's name; nil when what is
    /// there cannot be read, cannot be looked at, or is not a plain file. A link there is not followed (item 229's
    /// Codex-9): `fileExists` followed one, and took a file it could not reach for no log, so that a photo that log
    /// names went with a set-aside log.
    nonisolated private static func mediaNamedOnDisk(in root: URL) -> Set<String>? {
        let url = root.appendingPathComponent("events.json")
        switch ProtectedFile.look(at: url) {
        case .nothing: return []
        case .notAPlainFile, .notKnown: return nil
        case .plainFile: break
        }
        guard let data = try? Data(contentsOf: url), let logged = try? StoredJSON.decode([Event].self, from: data) else { return nil }
        return Set(logged.flatMap(\.storedMediaNames))
    }

    /// The photos and clips a capture still being saved names, by its attachment intent: none when nothing is under
    /// their folder's name, so none is waiting; nil when the folder, or one of them, cannot be read. A link there is
    /// not followed (item 229, Codex-9's twin): `attachmentFiles` reads a real folder only, and `fileExists` had taken
    /// a link to a folder it could not reach for no folder.
    nonisolated private func mediaNamedByCapturesBeingSaved() -> Set<String>? {
        guard ProtectedFile.look(at: root.appendingPathComponent("MediaAttachments")) != .nothing else { return [] }
        guard let files = attachmentFiles() else { return nil }
        var names: Set<String> = []
        for url in files where url.pathExtension == "json" {
            guard let intent = readIntent(url) else { return nil }
            names.insert(intent.filename)
        }
        return names
    }

    /// Share's reading of the same folder (item 241's gpt6-astra-n1; ADR 0087): the photo or clip of each intent recovery
    /// would act on. A file recovery never acts on names nothing: one it never reads (`mayBeIntent`: not a plain file
    /// under an intent's kind of name and size), and one that reads but is no intent under its name (`validIntent`), as
    /// the writer's temporary is, which a stop between a manifest's write and its rename leaves (`writeSealed`) until the
    /// 30-day clean-up: Delete's reader takes it for unknown, and Share then made no ZIP for that long. Nil when the
    /// folder cannot be listed or a file there cannot be read: what it names is not known. Delete keeps its own reader,
    /// whose "unknown" leaves photos and clips and says so.
    nonisolated private func mediaNamedByCapturesBeingSavedForShare() -> Set<String>? {
        guard ProtectedFile.look(at: root.appendingPathComponent("MediaAttachments")) != .nothing else { return [] }
        guard let files = attachmentFiles() else { return nil }
        var names: Set<String> = []
        for url in files where url.pathExtension == "json" {
            guard Self.mayBeIntent(url) else { continue }   // recovery never reads it
            guard let data = try? Data(contentsOf: url) else { return nil }   // there, but not readable: not known
            if let intent = Self.validIntent(data, at: url) { names.insert(intent.filename) }   // else no intent under its name
        }
        return names
    }

    /// Sets a damaged or broken log aside as a timestamped backup and starts fresh (F-11). The log as read is then
    /// nothing, as with no log: at the unlock's reload, what was in memory is not taken for its records (the signer's
    /// history, the record of what is new), and what was made while the reading waited takes its place above what the
    /// journal brings back (ADR 0091; round i's N3, gpt6.2-astra-h.3).
    private func setAside(_ url: URL) {
        events = []
        // The locked-file question is settled: a deferred load that lands here leaves the wait whatever the quarantine
        // outcome (32.R4: left waiting, `persist()` stayed refused for the rest of the process, silently, with nothing on
        // Home saying so). `frozen` alone governs the un-backupable case, and that one IS surfaced.
        // Do NOT start empty and let the next persist()
        // silently overwrite it — that would destroy recoverable evidence. Preserve it as a
        // timestamped backup, then start fresh (F-11). Under a name not yet taken (item 220's defect 4): a second
        // set-aside in the same second as one still kept failed to move, and persistence stayed off until a relaunch.
        // A link is moved as itself, never its file (item 224's point 11).
        // Home's mark goes first (`aLogSetAsideIsUnread`): after a stop between the two the damaged log is still in its place, and never set aside with no
        // mark. It stays where the move fails: a log that this start could not read is not called whole at the next one.
        UserDefaults.standard.set(true, forKey: Self.logSetAsideUnreadKey)
        aLogSetAsideIsUnread = true
        let backup = Self.setAsideURL(for: url)
        if (try? fileManager.moveItem(at: url, to: backup)) == nil {
            // Couldn't even preserve it — so refuse to overwrite it either (R-05).
            // persist() no-ops while frozen, and Home surfaces the frozen state.
            reading = .frozen
            Log.store.fault("events.json unreadable and un-backupable; persistence disabled to avoid data loss")
        } else {
            Log.store.error("events.json unreadable or corrupt; preserved as \(backup.lastPathComponent, privacy: .public)")
            // Home says so (item 73, review 2 R2.2); the backup stays (item 120, F5). The list takes plain files only (item
            // 218): a folder or a link set aside is not listed, and Home says so itself (item 224's point 1).
            reading = .setAside(listed: Self.isPlainFile(backup))
        }
    }

    /// The reading waits for the unlock (V-01, ADR 0016): nothing is written, and the reading runs again at the unlock
    /// notice or the app becoming active, whichever comes first (where UIKit, asked again, answers for the running app).
    /// A reading still sealed then waits again.
    private func waitForUnlock() {
        reading = .waitingForUnlock
        unlockWait.begin { [weak self] in self?.reloadAfterUnlock() }
    }

    /// A file read with the log was sealed: the reading waits, and nothing of the store's is set aside, removed or written
    /// over because the phone was locked (ADR 0090's decision 3). A frozen log stays frozen: nothing more of it is read in
    /// this run, and the sealed file is left as it is.
    private func waitForUnlockForAFileReadWithTheLog() {
        guard reading != .frozen else { return }
        // A wait that begins after the log was read drops what the reading read, the log's records and the journal's: the
        // wait never has them in memory (ADR 0091: GPT-6-c1, c2). It leaves what this phone made itself while the
        // reading waited, as it is now, with what the reload's steps added to it (ADR 0091; GPT-6-c2.2): at the launch
        // there is none; in the unlock's reload, its journal recovery may already have written such a record into the log,
        // and its copy in memory, not that row, is the record at the next unlock.
        if reading != .waitingForUnlock { events = events.filter { madeWhileWaiting.contains($0.id) } }
        waitForUnlock()
    }

    /// The files the launch and the unlock's reload read beside the log (ADR 0090's decision 3).
    private var filesReadWithTheLog: [URL] {
        [journalFile, reportsOwedURL, limitRemovalsURL, setAsideDeletesOwedURL, seenURL, restoreOwedURL]
    }

    /// Whether one of them cannot be read while UIKit says the phone is locked. Asked when there is no log, which is
    /// otherwise the reading's only sign of the lock: a launch while the phone was locked took those files, sealed as the
    /// log would be, for damaged (item 242's A11). A first launch, with none of them, does not wait.
    private func anotherFileIsSealed() -> Bool {
        filesReadWithTheLog.contains { ProtectedFile.read($0, protectedDataAvailable: protectedDataAvailable) == .sealed }
    }

    private func reloadAfterUnlock() {
        guard isWaitingForUnlock else { return }
        // Whatever was added while the log was unreadable. The realistic case is an
        // interrupted-session record: a background launch before first unlock constructs the
        // engine, and `recoverInterruptedSessionIfNeeded` logs one during construction.
        let queued = events
        // Reads the disk copy and ends the wait, or sets a damaged or broken file aside and
        // ends it too. A file still sealed (the app active an instant before the keys arrive, or
        // the device re-locked before an unlock notice was handled) leaves both alone:
        // persistence stays blocked, `queued` is still all we have, and the reading waits again,
        // with nothing after it run (ADR 0090: each step's own guard used to stop it).
        isReadingHistory = true
        load()
        guard !isWaitingForUnlock else {
            isReadingHistory = false
            return
        }
        readHomesMarksAgain()
        // Once a reload ends with the reading settled, what was made while it waited is ordinary history (ADR 0091).
        defer {
            if !isWaitingForUnlock {
                madeWhileWaiting.removeAll()
                requeueWhatTheReadingOwes()   // a reset found while the reading waited (the owner's "2a")
                onTheWaitEnded?()             // and then what is waiting to go up is sent (GPT-6-d2.1)
                drainWhatWaitedForTheReading()   // the reports and entries that waited for it (ADR 0099's decision 2)
            }
        }
        #if DEBUG
        switchesForTesting.afterTheLogIsRead?()
        #endif
        refreshSetAsideLogs()   // item 122: the one this load set aside among them
        let onDisk = events, writesAtLoad = writesQueued   // the log as read, for the signer (item 182, codex-3)
        noteTheLogRead(onDisk)
        loadReportsOwed()      // item 166's A1: before the recovery's and the reconciliation's trims (codex-22)
        loadLimitRemovals()    // item 182: before the recovery too, whose log write writes them (codex-3)
        // What this phone made itself while the reading waited, as it is in memory, takes the place of its saved rows: the
        // log's (a reload that waited again part-way through may have written it) and, in the journal's recovery below,
        // of its line: placed there with the others made then, in order. A copy from iCloud never does (ADR 0091).
        let madeHere = Self.copiesMadeWhileWaiting(queued, made: madeWhileWaiting)
        events = Self.rows(events, takingTheCopiesMadeWhileWaiting: madeHere)
        recoverFromJournal(madeWhileWaiting: madeHere)
        isReadingHistory = false
        dropReportsOwedForEventsHeld()
        dropLimitRemovalsHeld()
        handOverUnreported()   // the reports still owed, now that the recovery has run (codex-26)
        loadSetAsideDeletesOwed()   // item 235's A11
        recoverMediaAttachments()
        attachWaitingClips()   // step 63
        writeBackBoundedCopies()
        establishSeenMark()    // item 81: the history is known now; what was queued stays new
        // What the launch's recovery brought back from the journal while the removals could not be read is not brought
        // back if the limit removed it, as the recovery now does: its line retired (codex-1 on 995f7d98).
        let removedByTheLimit = Set(queued.lazy.map(\.id).filter { self.limitRemovalsAsRemoved[$0] != nil })
        let kept = queued.filter { !removedByTheLimit.contains($0.id) }
        guard !kept.isEmpty else {
            if !removedByTheLimit.isEmpty { persist(alsoRetiring: removedByTheLimit) }
            enforceCountCapsAfterLoad()
            handTheSignerTheLogRead(onDisk, writesAtLoad: writesAtLoad)
            return
        }
        events = Self.reconciledAfterUnlock(disk: events, queued: kept)
        let beforePrune = Set(events.map(\.id))
        let removedMedia = pruneToCountCap()
        persist(alsoRetiring: beforePrune.subtracting(events.map(\.id)).union(removedByTheLimit))
        deleteMediaNames(removedMedia)   // after the checkpoint (34.H4)
        scheduleByteCapPrune()
        Log.store.info("Reconciled \(kept.count, privacy: .public) queued event(s) with the log on unlock")
    }
}

// MARK: - Opening the log as the store is built

extension EventStore {
    /// What the store does as it is built, in this order: the log read, the files read with it, the journal's recovery,
    /// the limits and the attachments' recovery, and the signer told what was read.
    private func openTheLog() {
        load()
        #if DEBUG
        switchesForTesting.afterTheLogIsRead?()
        #endif
        refreshSetAsideLogs()   // item 122: the one this load set aside among them
        let onDisk = events, writesAtLoad = writesQueued   // the log as read, for the signer (item 182, codex-3)
        noteTheLogRead(onDisk)
        loadReportsOwed()   // item 166's A1: before the journal's recovery and the launch trims add their own (codex-22)
        loadLimitRemovals()   // item 182: before the journal's recovery too, whose log write writes them (codex-3)
        recoverFromJournal()
        dropReportsOwedForEventsHeld()   // the journal may have brought one back
        dropLimitRemovalsHeld()          // or a removal's record
        loadSetAsideDeletesOwed()        // item 235's A11: the Deletes' notes, once their entries could be back
        enforceCountCapsAfterLoad()
        recoverMediaAttachments()
        attachWaitingClips()   // a clip a sealed phone kept waiting before the app ended (step 63)
        writeBackBoundedCopies()
        sweepOrphanedMedia()
        establishSeenMark()   // item 81
        handTheSignerTheLogRead(onDisk, writesAtLoad: writesAtLoad)
    }
}

// MARK: - A set-aside log's Delete: its entry owed until written (item 235's A11; ADR 0078's decision 7)

extension EventStore {
    /// The file beside the log that holds the Deletes' notes.
    nonisolated static let setAsideDeletesOwedFileName = "set-aside-deletes-owed.json"

    /// The note a set-aside log's Delete writes before it deletes anything (item 235's A11): which log, when it was
    /// set aside, the moment of the Delete, and the ID its status entry is written under, which ties the note to its
    /// entry, and whether the entry stays on this phone (ADR 0098). At the next launch a note whose entry is on disk as
    /// this phone's own row is done (ADR 0099), one whose log is still there deleted nothing, and the others are owed
    /// their entry
    /// (`loadSetAsideDeletesOwed`). An edited backup could add a note, and so an entry saying a log was deleted; it
    /// can never take an entry away.
    struct SetAsideDeleteOwed: Codable, Equatable, Sendable {
        /// The ID the Delete's status entry is written under.
        let id: UUID
        /// The log's file name.
        let log: String
        /// When the log was set aside, as its name has it.
        let setAsideAt: Date?
        /// The moment of the Delete.
        let at: Date
        /// Whether the entry stays on this phone, decided when the note is written, before the Delete, by the backup rule
        /// as it answers then: the entry's first writing and every later one take it (ADR 0098). Nil in a note written
        /// before round i: its entry then goes by its binding, or, with none and no copy, is held.
        var staysOnThisPhone: Bool?
    }

    private var setAsideDeletesOwedURL: URL { rootURL.appendingPathComponent(Self.setAsideDeletesOwedFileName) }

    /// Before a Delete: its note, written on the store's queue, so before the delete's own turn there. The note
    /// records whether the entry stays, the backup rule's answer now; the engine writes the entry under the note's ID
    /// with that decision, and the note goes once a saved log holds the entry.
    func oweSetAsideDeleteEntry(for log: SetAsideLog, at time: Date = Date()) -> SetAsideDeleteOwed {
        let owed = SetAsideDeleteOwed(id: UUID(), log: log.id, setAsideAt: log.setAsideAt, at: time,
                                      staysOnThisPhone: keepsNewEventsLocal())
        setAsideDeletesOwed.append(owed)
        saveSetAsideDeletesOwed()
        return owed
    }

    /// The notes whose entries a saved log now holds (item 243's gpt6-astra-1): each goes only then, so a Delete whose
    /// entry no save has kept still owes it at the next launch, where it is written under the note's ID, once.
    func retireSetAsideDeletesOwed(storedIn stored: Set<UUID>) {
        guard setAsideDeletesOwed.contains(where: { stored.contains($0.id) }) else { return }
        setAsideDeletesOwed.removeAll { stored.contains($0.id) }
        saveSetAsideDeletesOwed()
    }

    /// An arm a 1.14 development build saved with the old mark leaves the list of armed sessions whose heartbeat trails
    /// retention trims, wherever the store reads it (the log, the journal, a report owed): nothing is asked of iCloud
    /// about a record marked to stay, and the list outlives the arm's row (ADR 0097's decision 6; gpt6.2-astra-h.6).
    private func forgetTrimsOfArmsWithTheOldMark(_ asWritten: [Event]) {
        let arms = Set(asWritten.lazy.filter { $0.backupUndecided == true && $0.stateChange == "armed" && !$0.isMirrored }
            .map(\.id))
        guard !arms.isEmpty else { return }
        BeatSessionRegistry.forget(arms)
    }

    /// The records still owed a writing, whose bindings the pruning leaves for it (ADR 0098): each Delete's
    /// note, and each of the signer's lines owed that the signer has named.
    var idsOwedAWriting: Set<UUID> {
        Set(setAsideDeletesOwed.map(\.id)).union(linesHeldForTheSigner)
    }

    /// A Delete that removed nothing: no entry is owed, and its note goes at once.
    func retireSetAsideDeleteOwed(_ id: UUID) {
        let before = setAsideDeletesOwed.count
        setAsideDeletesOwed.removeAll { $0.id == id }
        if setAsideDeletesOwed.count != before { saveSetAsideDeletesOwed() }
    }

    /// Writes the notes on the store's queue; the file goes once none is owed. Not while the log waits for the unlock or
    /// could not be read: the log is not written then either. A write that fails is logged, and the Delete goes on, as it
    /// did before notes.
    private func saveSetAsideDeletesOwed() {
        guard acceptsWrites else { return }
        let owed = setAsideDeletesOwed, url = setAsideDeletesOwedURL, options = writeProtection
        ioQueue.async {
            do {
                if owed.isEmpty {
                    if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                } else {
                    try JSONEncoder().encode(owed).write(to: url, options: options)
                }
            } catch {
                Log.store.error("Failed to save the Deletes' notes: \(Log.ref(error), privacy: .public) \(error, privacy: .private)")
            }
        }
    }

    /// At launch and after the unlock's reload, once the set-aside logs are listed and the journal recovered (which can
    /// bring an entry back): the notes a launch before left. A note whose log is still listed deleted nothing, and goes;
    /// one whose entry is on disk as this phone's own row (the log as read, or the journal's lines; never one only in
    /// memory, or a copy: ADR 0099) was done, and goes; the others are owed their entry, handed to the engine once the
    /// reading has settled, unless its row is in memory already. A file
    /// that cannot be read is removed, with a log line: its entries are lost, as every such entry was before 1.13. One
    /// sealed while the phone is locked makes the reading wait, and is read at the unlock (item 242's A11; ADR 0090).
    func loadSetAsideDeletesOwed() {
        guard acceptsWrites else { return }
        let url = setAsideDeletesOwedURL
        let read = ProtectedFile.read(url, protectedDataAvailable: protectedDataAvailable)
        if read == .nothing { return }
        if read == .sealed {   // never taken for damaged while the phone is locked (item 242's A11)
            waitForUnlockForAFileReadWithTheLog()
            return
        }
        guard case .bytes(let data) = read, let notes = try? StoredJSON.decode([SetAsideDeleteOwed].self, from: data) else {
            Log.store.error("The Deletes' notes could not be read and were removed")
            try? fileManager.removeItem(at: url)
            return
        }
        let listed = Set(setAsideLogs.map(\.id))
        let written = idsOnDisk   // this phone's own row on disk, never one only in memory or a copy (ADR 0099)
        let owed = notes.filter { !listed.contains($0.log) && !written.contains($0.id) }
        setAsideDeletesOwed = owed
        setAsideDeleteEntriesOwed = owed
        if owed != notes { saveSetAsideDeletesOwed() }
        handOverSetAsideDeletesOwed()
    }

    /// Hands the entries owed to the engine once it listens, a turn of the main actor later (as `handOverUnreported`
    /// does), so an entry it writes cannot re-enter the load, and only once the event log's reading has settled, asked
    /// when they are handed (ADR 0099's decision 2). An entry whose own row is in memory already is not handed over again;
    /// each note goes once a saved log has its entry (`retireSetAsideDeletesOwed(storedIn:)`, item 243's gpt6-astra-1).
    fileprivate func handOverSetAsideDeletesOwed() {
        guard onSetAsideDeleteOwed != nil, !setAsideDeleteEntriesOwed.isEmpty else { return }
        Task { @MainActor [weak self] in
            self?.whenTheReadingHasSettled { [weak self] in
                guard let self, let write = onSetAsideDeleteOwed else { return }
                let owed = setAsideDeleteEntriesOwed.filter { note in
                    !events.contains { $0.id == note.id && !$0.isMirrored }
                }
                setAsideDeleteEntriesOwed = []
                for note in owed { write(note) }
            }
        }
    }
}

#if DEBUG
// MARK: - A seeded backlog for item 79's device legs (Debug builds only)

extension EventStore {
    /// Debug-only (item 79's device legs), pure (unit-tested): the backlog a long stretch in
    /// Airplane Mode leaves behind (the owner's, 2026-09-20) — arm/disarm audit records that never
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
    /// Since ADR 0088 (item 242's round q) other devices' status entries have a budget of their own: the seed fills this
    /// phone's own status budget only, and no copy gives way to it.
    @discardableResult
    func seedUnsyncedBacklogForTesting(count: Int, now: Date = Date()) -> (added: Int, droppedCopies: Int) {
        let audits = events.filter { $0.isStateChange || $0.interrupted == true }
        let copiesBefore = audits.lazy.filter(\.isMirrored).count
        let room = Self.seedRoom(requested: count, current: audits.count - copiesBefore, cap: Self.maxAuditEvents,
                                 mirrored: 0)
        for event in Self.seededBacklog(count: room, endingAt: now) { add(event) }
        let copiesAfter = events.lazy.filter {
            ($0.isStateChange || $0.interrupted == true) && $0.isMirrored
        }.count
        return (room, copiesBefore - copiesAfter)
    }
}
#endif

#if DEBUG
// MARK: - A store's test switches (BACKLOG 265; docs/design/event-store-split.md)

/// The fields of a store's test switches (`EventStore.SwitchesForTesting`), all off at first.
private struct SwitchesForTestingState {
    var logSaveFails = false
    var fullSyncFails = false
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
}

extension EventStore {
    /// The switches a test sets for one store (BACKLOG 265, the owner's ruling "1"): given to the store when it is built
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

        /// Every save of the log fails, as a disk refusing it would (item 243's round s, gpt6-astra-1). Read on the file
        /// queue as each write runs.
        var logSaveFails: Bool {
            get { read(\.logSaveFails) }
            set { write(\.logSaveFails, newValue) }
        }
        /// The log's full sync before a journal checkpoint fails, as a disk refusing it would (item 182, codex-2 on
        /// 995f7d98).
        var fullSyncFails: Bool {
            get { read(\.fullSyncFails) }
            set { write(\.fullSyncFails, newValue) }
        }
        /// Stands in for a phone locked past its grace period (1.8.2's step 63, the audit's lead 7), which the Simulator
        /// does not enforce: a file of the store's under "complete unless open" cannot be reopened by its path.
        var sealed: Bool {
            get { read(\.sealed) }
            set { write(\.sealed, newValue) }
        }
        /// The writer stops before renaming a file that replaces one, leaving its temporary file, as a kill there would
        /// (BACKLOG 176's codex-3).
        var killBeforeReplacing: Bool {
            get { read(\.killBeforeReplacing) }
            set { write(\.killBeforeReplacing, newValue) }
        }
        /// Step 63: iOS refuses to raise a waiting clip to the store's protection, or a downloaded one (BACKLOG 290).
        var clipProtectionRefused: Bool {
            get { read(\.clipProtectionRefused) }
            set { write(\.clipProtectionRefused, newValue) }
        }
        /// Called on the file queue with the staged copy, before its size is checked against the record: a test shortens
        /// it there, as a short write would.
        var stagedCopy: ((URL) -> Void)? {
            get { read(\.stagedCopy) }
            set { write(\.stagedCopy, newValue) }
        }
        /// Step 63: where the camera's clips wait, in place of `CameraController.pendingClipsFolder`.
        var pendingClipsFolder: URL? {
            get { read(\.pendingClipsFolder) }
            set { write(\.pendingClipsFolder, newValue) }
        }
        /// Called on the file queue with the store's folder as a set-aside log's delete begins there (item 235's A11): a
        /// test reads the Deletes' notes as they are on disk then.
        var setAsideDeleteBegins: ((URL) -> Void)? {
            get { read(\.setAsideDeleteBegins) }
            set { write(\.setAsideDeleteBegins, newValue) }
        }
        /// A test's key for the limit's removals' check, in place of the keychain's (item 182's codex-1); its nil answer
        /// means no key, as the keychain's does.
        var limitRemovalsKey: (@Sendable (Bool) -> SymmetricKey?)? {
            get { read(\.limitRemovalsKey) }
            set { write(\.limitRemovalsKey, newValue) }
        }
        /// The journal's open for an append fails, as a refused open would (item 187's round B, qwen-5).
        var journalOpenFails: Bool {
            get { read(\.journalOpenFails) }
            set { write(\.journalOpenFails, newValue) }
        }
        /// The append's look at the journal's last byte fails, as a read that fails would (item 252's round g, f.8).
        var journalTailLookFails: Bool {
            get { read(\.journalTailLookFails) }
            set { write(\.journalTailLookFails, newValue) }
        }
        /// The journal written again cannot be written, as on a full phone (BACKLOG 290, the audit's 212).
        var journalRewriteFails: Bool {
            get { read(\.journalRewriteFails) }
            set { write(\.journalRewriteFails, newValue) }
        }
        /// An unreadable file of reports owed cannot be set aside either, so it is frozen (round j2; the second documents
        /// sweep's K3).
        var reportsOwedSetAsideFails: Bool {
            get { read(\.reportsOwedSetAsideFails) }
            set { write(\.reportsOwedSetAsideFails, newValue) }
        }
        /// Called in the moment after the reading has read the log, at the launch and at the unlock's reload: a test seals
        /// a file read with the log there, as the keys going in that moment would (round c2).
        var afterTheLogIsRead: (@MainActor () -> Void)? {
            get { read(\.afterTheLogIsRead) }
            set { write(\.afterTheLogIsRead, newValue) }
        }
        /// Observes every snapshot the store writes, on the file queue, after the write and its attachment checkpoint
        /// (item 155's S1): the store's folder, the snapshot and the bytes on disk. Read on the main actor when a write is
        /// queued and handed to that write (item 155's T1), so a write calls the observer set when it was queued.
        var checkpointObserver: (@Sendable (URL, [Event], Data) -> Void)? {
            get { read(\.checkpointObserver) }
            set { write(\.checkpointObserver, newValue) }
        }
        /// Each queued log write first waits this long on the file queue, as a slow disk would (item 170's codex-2). Read
        /// when the write is queued, as the observer is.
        var writeDelay: TimeInterval {
            get { read(\.writeDelay) }
            set { write(\.writeDelay, newValue) }
        }
        /// Called on the file queue as each save of the log begins, whatever comes of it: a test counts the tries (BACKLOG 290).
        var logSaveBegins: (@Sendable () -> Void)? {
            get { read(\.logSaveBegins) }
            set { write(\.logSaveBegins, newValue) }
        }
    }
}
#endif

/// A value only one queue may touch (item 220's defect 2; the owner, 2026-11-09: "a for defect 2"). The store keeps a
/// few pieces of state for its file queue alone. Each was a field marked unsafe, whose confinement only its comment
/// stated, so a new use from another thread would have compiled, and raced. Here the value has one way in, and in
/// Debug builds, which the tests run, each use checks that it is on the queue named `label`: a use from anywhere else
/// is reported, to a test's own hook or by stopping (`QueueConfinement`). A Release build makes no check, and behaves
/// as the fields did. The queue is known by its name, which a value can take before its queue is made: two queues of
/// one name are not told apart (each store's file queue has the one name). Unchecked for the compiler in this one
/// place: the queue is what makes its uses one at a time.
final class QueueConfined<Value>: @unchecked Sendable {
    private var value: Value
    private let label: String

    /// - Parameter label: the name of the queue the value is confined to (`DispatchQueue(label:)`).
    init(_ value: Value, onQueueLabelled label: String) {
        self.value = value
        self.label = label
    }

    /// The value, on its queue.
    func get() -> Value {
        check()
        return value
    }

    /// Replaces the value, on its queue.
    func set(_ new: Value) {
        check()
        value = new
    }

    /// Changes the value in place, on its queue.
    func update<Result>(_ change: (inout Value) -> Result) -> Result {
        check()
        return change(&value)
    }

    /// In Debug builds: reports a use that is not on the value's queue.
    private func check() {
        #if DEBUG
        if String(cString: __dispatch_queue_get_label(nil)) != label { QueueConfinement.violated() }
        #endif
    }
}

/// What a use of a `QueueConfined` value off its queue does, in Debug builds: a test's hook when one is set, a stop
/// otherwise, so that the tests of anything that makes such a use fail where it is made.
enum QueueConfinement {
    #if DEBUG
    /// Test-only: called for a use off the queue, in place of the stop.
    nonisolated(unsafe) static var violationForTesting: (@Sendable () -> Void)?

    static func violated() {
        if let violationForTesting {
            violationForTesting()
        } else {
            preconditionFailure("a queue-confined value was used off its queue")
        }
    }
    #endif
}
