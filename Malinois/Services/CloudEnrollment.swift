import Foundation
import LocalAuthentication
import UIKit

/// Installation-bound permission to use one iCloud account. No PIN or evidence is stored here.
/// The file is excluded from backup and disappears with the app container on uninstall; a restore rebuilds it holding
/// every restored record (`holdRestoredEvents`).
@MainActor
final class CloudEnrollment: ObservableObject {
    private static let production = CloudEnrollment()
    #if DEBUG
    /// Tests inject a per-test file; already-created services retain their own policy instance.
    static var sharedForTesting: CloudEnrollment?
    /// The writes synced to the storage medium this process.
    nonisolated(unsafe) static var fullSyncsForTesting = 0
    #endif
    static var shared: CloudEnrollment {
        #if DEBUG
        if let sharedForTesting { return sharedForTesting }
        #endif
        return production
    }

    struct Lease: Equatable, Sendable {
        let account: String
        let generation: UUID
    }

    /// Presentation only; never grants cloud permission or changes an event's account binding.
    enum UploadHoldReason: String, CaseIterable {
        case unknownAccount, differentAccount, verificationRequired, unavailable
        /// The file recording which account this installation is verified for was read and cannot be decoded, or a
        /// newer version wrote it (ADR 0113).
        case damaged
        /// Marked to stay on this phone: recorded while iCloud backup was off, or while the backup switch
        /// could not be read (ADR 0097), or written again under its first ID where its Delete's note says it stays
        /// (ADR 0098). Malinois never uploads it.
        case backupOff

        var explanation: String {
            switch self {
            case .unknownAccount:
                return "These events have no verified iCloud account. Malinois won't upload them, and Retry can't. Use Share on an event to save a copy elsewhere."
            case .differentAccount:
                return "These events belong to a different iCloud account and cannot upload to the current account."
            case .verificationRequired:
                return "Verify iCloud access in Settings before uploading these events."
            case .unavailable:
                return "Cloud verification information is unavailable. Unlock this device and check Settings → iCloud."
            case .damaged:
                return CloudEnrollment.damagedRecordLine
            case .backupOff:
                return "These events were recorded while iCloud backup was off, or before Malinois could read its settings, as can happen right after a restart. Malinois will never upload them, even after backup is turned back on. Use Share on an event to save a copy elsewhere."
            }
        }
    }

    /// Explains a local upload hold using already-known state, without prompting or resolving iCloud.
    func uploadHoldReason(for event: Event) -> UploadHoldReason? {
        guard !event.isMirrored, event.cloudSyncState != .synced, !event.staysByItsKind else { return nil }
        if event.keptLocal == true { return .backupOff }   // ADR 0097: marked to stay on this phone
        guard let state else { return isDamaged ? .damaged : .unavailable }
        guard let owner = owner(of: event.id), !owner.isEmpty else { return .unknownAccount }
        guard let account = resolvedAccount ?? state.observedDifferentAccount ?? state.account else {
            return .verificationRequired
        }
        guard owner == account else { return .differentAccount }
        guard state.account == account, state.observedDifferentAccount == nil, !captureHeld else {
            return .verificationRequired
        }
        // A durable grant makes same-account offline events retryable, even before identity
        // can be resolved again. The cloud service still obtains a fresh lease before upload.
        return nil
    }

    private struct State: Codable {
        var version = 1
        var installation = UUID()
        var account: String?
        var observedDifferentAccount: String?
        var owners: [String: String] = [:]
        var remoteOwners: [String: String] = [:]
        var migrationSeeded = false
        /// The first-hand records the restore's rebuild held, their upload history unknown, written
        /// with their bindings. Optional: a file written before it has none.
        var restoredHolds: Set<String>?
        /// The account for which the alerts to the owner's other devices were all set up once since it was verified (ADR 0100). Optional: missing
        /// in a file from before it, which counts as never.
        var alertsSetUpFor: String?
    }

    @Published private(set) var verified = false
    /// The line above Verify on Settings' iCloud page; before a first verification, what it is for.
    @Published private(set) var notice = CloudEnrollment.notVerifiedYetNotice
    static let notVerifiedYetNotice = "Verify iCloud access before anything can upload. Monitoring works without it."
    /// The same while iCloud names another account than the verified one: "Verify" alone would send every new event
    /// there.
    static let otherAccountNotice = "iCloud is paused: this iPhone is signed in to another iCloud account than the one you verified. "
        + "Sign in to your own again, or verify this one."
    private let file: URL
    private let authenticate: @MainActor (String) async -> Bool
    private let guidedAccess: @MainActor () -> Bool
    private let persist: (Data, URL) throws -> Void
    /// Whether the phone's protected data can be read now: a file that cannot be read while it can is damaged, one that
    /// cannot while it cannot is sealed, until the first unlock (ADR 0098's decision 4).
    private let protectedDataAvailable: @MainActor () -> Bool
    @Published private var state: State?
    private var generation = UUID()
    private var resolvedAccount: String?
    private var authenticating = false
    private var captureHeld = false
    /// Whether the hold in memory, or its lifting, is not in the file yet: its save failed.
    private var noteUnsaved = false
    /// The newest name iCloud gave while this file could not be read (`applyNameGivenWhileUnread`).
    private var namedWhileUnread: String?
    /// Bindings owed: a record's binding that could not be written when the record was made (a
    /// full disk), with the account it was to be bound to then, written with the next write that succeeds; never bound to
    /// an account verified after it. Until then they count as written (`owner(of:)`): Malinois knows the account, only the writing
    /// failed. Closed before one is written, it knows it no more, and the record stays on this iPhone.
    private var owedBindings: [UUID: String] = [:]
    /// The same for copies from iCloud: the account that supplied each, where that could not be written.
    private var owedSuppliers: [UUID: String] = [:]
    /// Records made while this file could not be read (before the first unlock, or damaged), each with the backup rule's
    /// answer at its writing (true: to stay, tied to no account; ADR 0097's decision 3): bound at the file's first read,
    /// before anything that read starts can change the account, to no account or to the account the file names then.
    private var owedBindingsUnread: [UUID: Bool] = [:]
    /// Whether a save of this file is still outstanding, that is unconfirmed: a record's binding retained for the next
    /// write, or the hold or its lifting whose last save failed, even when the file already says the same.
    /// Every save writes what is retained here, so the first one that succeeds ends it.
    private var saveOutstanding: Bool { noteUnsaved || alertsNoteUnsaved || !owedBindings.isEmpty || !owedSuppliers.isEmpty }
    /// Whether what is noted of the alerts' setup is in memory alone: its save failed.
    private var alertsNoteUnsaved = false

    /// - Parameters:
    ///   - file: where the grant is kept (tests pass their own).
    ///   - authenticate: the device-owner check (Face ID, Touch ID or the passcode).
    ///   - persist: the grant's write.
    ///   - guidedAccess: whether Guided Access is on, read when a verification fails.
    init(file: URL? = nil,
         authenticate: @escaping @MainActor (String) async -> Bool = CloudEnrollment.deviceAuthentication,
         persist: @escaping (Data, URL) throws -> Void = CloudEnrollment.write,
         guidedAccess: @escaping @MainActor () -> Bool = { UIAccessibility.isGuidedAccessEnabled },
         protectedDataAvailable: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable }) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CloudEnrollment/state.json")
        self.authenticate = authenticate
        self.persist = persist
        self.guidedAccess = guidedAccess
        self.protectedDataAvailable = protectedDataAvailable
        _ = load()
    }

    /// What an account name iCloud gave does, applied once per answer by the identity lookup that received it, whoever
    /// asked: the hold of another account (`noteAccount`), the account resolved for leases, the live
    /// verification, and a lease when the name is the account this installation is verified for. Only a positively
    /// resolved identity may issue an operation lease. A save the hold needed that fails gives no lease. A name given while
    /// this file cannot be read is applied at its first read. Background callers never prompt.
    func authorize(account: String) -> Lease? {
        guard !account.isEmpty, load() else {
            invalidateAccount()
            if !account.isEmpty { namedWhileUnread = account }
            return nil
        }
        if resolvedAccount != account {
            generation = UUID()
            resolvedAccount = account
        }
        guard noteAccount(account) else { return nil }
        verified = state?.account == account
        guard verified else {
            notice = state?.account?.isEmpty == false ? Self.otherAccountNotice : Self.notVerifiedYetNotice
            return nil
        }
        notice = Self.verifiedNotice
        return Lease(account: account, generation: generation)
    }

    /// The hold for a name iCloud gave (ADR 0076, section 2): records made from now on are tied to no account while
    /// another account than the verified one is named, and to the verified one again once it is named. Either applies in
    /// memory at once; a save that fails is made again at the next naming of that account, besides going with the next
    /// write that succeeds. False when a save it needed failed: the caller gets no lease from it.
    private func noteAccount(_ account: String) -> Bool {
        guard var next = state, let granted = next.account else { return true }
        if granted != account {
            captureHeld = true
            if next.observedDifferentAccount != account || noteUnsaved {
                next.observedDifferentAccount = account
                // A restrictive observation must survive a failed save in memory so
                // a later successful event write cannot silently drop the hold.
                state?.observedDifferentAccount = account
                noteUnsaved = true
                guard commit(next) else { return false }
            }
        } else if next.observedDifferentAccount != nil || captureHeld || noteUnsaved {
            next.observedDifferentAccount = nil
            // The verified account named again ties the records made from now on to it, even if this save fails: the
            // next write that succeeds carries the lifting; a relaunch before one finds the hold again.
            state?.observedDifferentAccount = nil
            captureHeld = false
            noteUnsaved = true
            guard commit(next) else { return false }
        }
        return true
    }

    /// A name iCloud gave while this file could not be read, the newest only: its hold is applied at the
    /// file's first read, after the bindings owed by then, which follow the file as it reads (ADR 0097).
    private func applyNameGivenWhileUnread() {
        guard let named = namedWhileUnread else { return }
        namedWhileUnread = nil
        _ = noteAccount(named)
    }

    /// Recheck after every suspension before using a result or starting the next cloud operation.
    func isCurrent(_ lease: Lease) -> Bool {
        verified && lease.generation == generation && lease.account == resolvedAccount && state?.account == lease.account
    }

    /// Invalidates in-flight work immediately. A transient identity failure does not erase a durable grant. The
    /// verified notice goes with the verification, so Settings does not say it beside "Cloud access paused";
    /// a lookup that names the account again says it again.
    func invalidateAccount() {
        generation = UUID()
        resolvedAccount = nil
        verified = false
        if notice == Self.verifiedNotice { notice = "" }
    }

    /// What a save of this file that fails says (a full disk, usually).
    static let storageNotice = "Cloud verification could not be saved. Free device storage and retry; local evidence is kept."

    /// What Settings says under "Cloud access verified".
    static let verifiedNotice = "This installation is verified for iCloud. Evidence from an unknown or different account stays local."

    /// What a verification that fails with Guided Access on says: iOS holds the Face ID / passcode sheet
    /// until Guided Access ends, so `deviceAuthentication` refuses at once.
    static let guidedAccessNotice = "Verification did not complete: Guided Access was on. Local monitoring remains available."

    /// The device-owner check on its own, for a change that is not this file's: turning iCloud backup off.
    func ownerConfirms(_ reason: String) async -> Bool { await authenticate(reason) }

    /// Explicit foreground enrollment. A changed account, cancellation, or failed durable write grants nothing.
    func enroll(account: String, resolve: @escaping @MainActor () async -> String?) async -> Bool {
        guard !Task.isCancelled, !authenticating, !account.isEmpty, load() else { return false }
        authenticating = true
        defer { authenticating = false }
        let attempt = generation
        guard await authenticate("Verify access to Malinois iCloud evidence on this installation."),
              !Task.isCancelled, generation == attempt,
              await resolve() == account,
              !Task.isCancelled, generation == attempt,
              var next = state else {
            // Each name the attempt received was applied as it arrived, so a failed attempt applies nothing
            // of its own. Its words only while access is not verified: a lookup may have named the verified account.
            if !verified {
                // Read now, not when the tap came: Guided Access may have started during the attempt. While
                // a save is outstanding, the storage message comes first: its remedy is the one to follow.
                // That save is tried once more first, writing only what memory already has for the next write,
                // so the message says what storage does now: space freed since, the attempt's own words.
                // The file was read before the attempt (`load()` above stops a damaged one), so none is written over.
                if saveOutstanding, let retained = state { _ = commit(retained) }
                notice = saveOutstanding ? Self.storageNotice
                    : guidedAccess() ? Self.guidedAccessNotice
                    : "Verification did not complete. Local monitoring remains available; retry while disarmed."
            }
            return false
        }
        next.alertsSetUpFor = nil   // each verification sets the alerts up anew, before anything is sent
        next.account = account
        next.observedDifferentAccount = nil
        guard commit(next) else { return false }
        captureHeld = false
        resolvedAccount = account
        generation = UUID()
        verified = true
        notice = Self.verifiedNotice
        return true
    }

    /// Account-wide alert removal always needs a new system authentication, even for an enrolled installation. It checks
    /// the lease it is given and applies no account name of its own.
    func authorizeAccountControl(lease: Lease) async -> Lease? {
        guard !Task.isCancelled, !authenticating, isCurrent(lease) else { return nil }
        authenticating = true
        defer { authenticating = false }
        guard await authenticate("Turn off Malinois cross-device alerts for this entire iCloud account."),
              !Task.isCancelled, isCurrent(lease) else { return nil }
        return lease
    }

    /// Whether an event recorded now is to stay on this phone: recorded while iCloud backup is off, or while
    /// the backup switch cannot be read (ADR 0097); the engine
    /// supplies it. Such an event is registered to no account: the hold every
    /// version since 1.5.1 keeps, so an older version installed over this one, which ignores
    /// `Event.keptLocal`, still never uploads it.
    var holdsNewEventsLocal: () -> Bool = { false }

    /// Whether this installation was verified, and no other account has been seen since: while iCloud has not named the
    /// account again (`verified` false), it only waits, offline or after a relaunch, with nothing to verify.
    /// Whatever iCloud backup is. Presentation only; it grants nothing.
    var grantStands: Bool {
        guard let account = state?.account, !account.isEmpty else { return false }
        return !captureHeld && state?.observedDifferentAccount == nil
    }

    /// Whether iCloud has named another account than the one verified here, and not that one again since: new events are tied to
    /// no account. Presentation only.
    var anotherAccountSeen: Bool { state?.account?.isEmpty == false && !grantStands }

    /// Whether this installation was ever verified, by what is read of the file already.
    private var wasGranted: Bool { state?.account?.isEmpty == false }

    /// Whether an event recorded now is tied to this installation's verified account, so it uploads once iCloud names
    /// that account again, with no new verification: true while a verified installation waits
    /// for iCloud, offline or after a relaunch. False before the first verification, after another account was seen,
    /// and while iCloud backup is off or its switch cannot be read: Malinois does not upload those events. Presentation
    /// only; it grants nothing.
    var newEventsBindToVerifiedAccount: Bool { grantStands && !holdsNewEventsLocal() }

    /// Registers ownership at capture time, never opportunistically when an upload is attempted. A binding that cannot be
    /// written then (a full disk) or read (before the first unlock) is owed, and written later to the account in force at
    /// capture, never to one verified after it; it was skipped, and the record held for good.
    func registerLocalEvent(_ event: Event) { registerLocalEvent(event, staysOnThisPhone: nil) }

    /// The same with a decision given in the backup rule's place, for a first writing decided before it is written (a
    /// set-aside Delete's entry, by its note: ADR 0098's decision 3); nil, and the rule answers. A binding already there
    /// stands, whatever is given (ADR 0097's decision 4). A record written again goes through `registerWrittenAgain`.
    func registerLocalEvent(_ event: Event, staysOnThisPhone: Bool?) {
        guard !event.isMirrored else { return }
        register(id: event.id, staysOnThisPhone: staysOnThisPhone)
    }

    /// A watch's heartbeat shares the arm record's identity and account ownership.
    func registerSession(_ id: UUID) { register(id: id) }

    /// What this phone knows of where a record's first writing went, for its next writing under the same ID (ADR 0098).
    enum FirstWriting: Equatable {
        /// The file cannot be read yet (sealed, before the first unlock): the writing waits (ADR 0098's
        /// decision 4).
        case notReadableYet
        /// The file cannot be read on an unlocked phone, or its bytes were read and do not decode (damaged, whatever UIKit
        /// says of the lock): the record is written, bound to no account.
        case unreadable
        /// Bound to no account: it stayed on this phone.
        case stays
        /// Bound to this account.
        case account(String)
        /// No binding; a copy of it came from iCloud under this account.
        case copyFrom(String)
        /// Neither a binding nor a copy: nothing says where it went.
        case unknown
    }

    /// Where the record `id`'s first writing went, as this phone knows it now (ADR 0098's decisions 1, 2 and 4): its
    /// binding, written or owed, which is never changed once written (ADR 0097's decision 4); with none, the account a
    /// copy of it came from (`remoteOwners`, noted by the fetch that brought it); with neither, nothing. A file that
    /// cannot be read is told apart from one that has no answer, and a sealed one from a damaged one: a file whose bytes
    /// were read and do not decode is damaged whatever UIKit says of the lock.
    func firstWriting(of id: UUID) -> FirstWriting {
        guard load() else { return fileDamaged || protectedDataAvailable() ? .unreadable : .notReadableYet }
        if let owner = owner(of: id) {
            return owner.isEmpty ? .stays : .account(owner)
        }
        if let supplier = supplier(of: id), !supplier.isEmpty { return .copyFrom(supplier) }
        return .unknown
    }

    /// The account that the record `id` is bound to, written or owed: empty where it is bound to none, nil where it has no binding.
    private func owner(of id: UUID) -> String? { state?.owners[id.uuidString] ?? owedBindings[id] }

    /// The account that supplied the copy `id`, written or owed; nil where none is noted.
    private func supplier(of id: UUID) -> String? { state?.remoteOwners[id.uuidString] ?? owedSuppliers[id] }

    /// A record written again under its first ID (ADR 0098): bound only to the account its first writing was tied to
    /// (`account`), or to none, never to the account verified now. A binding already there stands. Where the file cannot
    /// be read, the record is owed a binding to no account, written at the file's first read unless the file has one
    /// for it then (`writeBindingsOwedSinceAnUnreadFile`).
    func registerWrittenAgain(_ id: UUID, to account: String?) {
        guard load() else {
            owedBindingsUnread[id] = true
            return
        }
        guard var next = state, next.owners[id.uuidString] == nil, owedBindings[id] == nil else { return }
        let owner = account ?? ""
        next.owners[id.uuidString] = owner
        if !save(next) { owedBindings[id] = owner }   // a full disk: owed, as it is, for the next write
    }

    /// A set-aside log's Delete registers its entry's ID when it writes its note, before the Delete (ADR 0098's decision
    /// 3): as the entry's first writing is registered, by the account's hold then and the note's answer, so a stop
    /// during the Delete leaves the binding that writing would have made.
    func registerOwedEntry(_ id: UUID, staysOnThisPhone: Bool) {
        register(id: id, staysOnThisPhone: staysOnThisPhone)
    }

    /// A settings reset made in this run registers its record's ID when the reset is recorded, before the record waits
    /// for the event log's reading: by the account's hold
    /// and the backup rule then, as the record's first writing would be registered, so a stop in the wait leaves the
    /// binding that writing would have made, which the record written again at the next launch follows (ADR 0098).
    func registerSettingsResetRecord(_ id: UUID) {
        register(id: id)
    }

    private func register(id: UUID, staysOnThisPhone: Bool? = nil) {
        guard load() else {   // the file cannot be read now: owed, written at its first read
            // The backup rule's answer is fixed now, at the writing: at the file's first read the switch may say
            // otherwise (ADR 0097's decision 3). A decision given takes the rule's place (ADR 0098's decision 3).
            owedBindingsUnread[id] = staysOnThisPhone ?? holdsNewEventsLocal()
            return
        }
        guard var next = state, next.owners[id.uuidString] == nil, owedBindings[id] == nil else { return }
        // Empty binding is a durable hold, so a later cloud mirror cannot adopt this local ID.
        // Offline captures retain their verified owner unless a different account was positively
        // observed. That hold survives relaunch and later identity failures; only new verification
        // or positively resolving the original account permits binding future captures again.
        // Recorded while iCloud backup is off: held the same way, for good.
        // The same rule as Home's iCloud row and line (`newEventsBindToVerifiedAccount`); a decision given takes the
        // backup rule's place (a Delete's entry, by its note: ADR 0098's decision 3).
        let heldByTheAccount = captureHeld || next.observedDifferentAccount != nil
        let owner = heldByTheAccount || (staysOnThisPhone ?? holdsNewEventsLocal()) ? "" : (next.account ?? "")
        next.owners[id.uuidString] = owner
        if !save(next) { owedBindings[id] = owner }   // a full disk: owed, with its account, for the next write
    }

    /// The bindings of records made while this file could not be read, written at its first read:
    /// to the account the file names, as a record made then would have been bound, before anything that read
    /// starts can change it. A write that fails leaves them owed with that account, for the next write that succeeds.
    private func writeBindingsOwedSinceAnUnreadFile() {
        guard !owedBindingsUnread.isEmpty, let state else { return }
        // Held by what the file says of the account, as it reads now, or by the backup rule as it answered when the
        // record was made (ADR 0097's decision 3).
        let heldByTheAccount = captureHeld || state.observedDifferentAccount != nil
        for (id, heldAtTheWriting) in owedBindingsUnread where state.owners[id.uuidString] == nil {
            owedBindings[id] = heldByTheAccount || heldAtTheWriting ? "" : (state.account ?? "")
        }
        owedBindingsUnread.removeAll()
        _ = save(state)
    }

    /// What this file still owes since a save of it that failed, saved now: tried at the five-minute check and at each return to the screen
    /// (ADR 0100). Answers whether that worked; false where nothing is owed.
    func saveWhatIsOwed() -> Bool {
        guard saveOutstanding, let state else { return false }
        return save(state)
    }

    /// The bindings' one-time rebuild when their file is missing: after a restore from a device backup, which leaves this
    /// file out, or an update from before 1.5.1. Called once a complete local log is readable; a locked or partial log
    /// must not settle it. Hold rather than guess: nothing the backup
    /// keeps proves which account a restored record went to, or that it was held, so every first-hand record is held,
    /// tied to no account; other devices' copies are left unbound, for the next fetch from the verified account to bind
    /// (`registerRemoteEvents`). A binding already there is never relabelled. Each record it holds is noted as restored,
    /// its upload history unknown (`restoredHolds`), in the same write as its binding, so no kill
    /// can leave one without the other. A record whose binding is owed (`owedBindings`: its write failed) is
    /// this phone's, bound at capture, not restored: this write carries its binding to the account in force then.
    /// Answers the time of the newest record in the log, another device's copy too, once it is saved and where no account was verified:
    /// what a log put back by a restore has, with or without events of this iPhone's own; nil otherwise.
    @discardableResult
    func holdRestoredEvents(_ events: [Event]) -> Date? {
        guard load(), var next = state, !next.migrationSeeded else { return nil }
        var restored = next.restoredHolds ?? []
        var newest: Date?
        for event in events where owner(of: event.id) == nil {
            newest = max(newest ?? .distantPast, max(event.startDate, event.endDate))
            guard !event.isMirrored else { continue }
            next.owners[event.id.uuidString] = ""
            restored.insert(event.id.uuidString)
        }
        next.restoredHolds = restored.isEmpty ? nil : restored
        next.migrationSeeded = true
        return save(next) && next.account == nil ? newest : nil
    }

    /// Whether this phone cannot know where its own record `event` went: one the restore's rebuild
    /// held (`holdRestoredEvents`), or one with no binding at all, as a restored record has until the rebuild runs, which
    /// waits for a readable log; every record this app makes is bound at birth. A record recorded while the
    /// installation was not uploading is bound to no account at birth, and is not one of these: it never went up.
    func uploadHistoryUnknown(for event: Event) -> Bool {
        guard load(), let state, !event.isMirrored else { return false }
        return owner(of: event.id) == nil || state.restoredHolds?.contains(event.id.uuidString) == true
    }

    /// Whether every alert to the owner's other devices was set up once for the account that this installation is verified for (ADR 0100). It says
    /// nothing of whether the alerts are there now: another device can have turned them off since.
    var alertsWereSetUp: Bool { state?.account != nil && state?.alertsSetUpFor == state?.account }

    /// Every alert has been set up for `account`.
    func noteAlertsSetUp(for account: String) {
        guard state?.account == account, !alertsWereSetUp else { return }
        noteAlerts(account)
    }

    /// This iPhone is about to turn the alerts off for the whole account. Noted before that, and not after: should iCloud's answer be lost, the switch
    /// here still says "on", and with the note still there Malinois would take the missing alerts for another device's doing.
    func forgetAlertsSetUp() {
        guard state?.alertsSetUpFor != nil else { return }
        noteAlerts(nil)
    }

    /// Counts in memory at once, whether or not it can be saved, so that not every run of uploads waits for a setup again on a full iPhone.
    private func noteAlerts(_ account: String?) {
        state?.alertsSetUpFor = account
        guard let state else { return }
        alertsNoteUnsaved = !save(state)
    }

    /// Binds newly restored mirrors to the account that supplied them without relabeling existing evidence. A fetch
    /// whose records are all bound already leaves the file as it is: every write
    /// reaches the storage medium, and every push from iCloud runs a fetch. A copy the log no
    /// longer holds loses its binding at the next foreground's cleanup, so a fetch that brings it again writes it again
    /// (a cost ADR 0107 states). Where they can't be written they are kept in memory, and the copies are shown: Malinois knows whose they are.
    /// False only where the account is no longer the one that supplied them.
    func registerRemoteEvents(_ events: [Event], lease: Lease) -> Bool {
        guard isCurrent(lease), var next = state else { return false }
        let new = events.map(\.id).filter { supplier(of: $0) == nil }
        guard !new.isEmpty else { return true }
        for id in new { next.remoteOwners[id.uuidString] = lease.account }
        if !save(next) { for id in new { owedSuppliers[id] = lease.account } }
        return true
    }

    /// Whether the record is held on this device for good: bound to no account, an empty binding written or owed, as a
    /// record made before the first verification, after another account was seen or while iCloud backup was off is
    /// (`register`), and as the restore's rebuild leaves a restored one. No lease ever uploads it (`authorizeUpload`), so
    /// a sweep asked for it alone would make its identity lookup for nothing. A record with no binding
    /// yet, or one asked while the file cannot be read, is not: its binding may still come.
    func holdsForGood(_ event: Event) -> Bool {
        guard !event.isMirrored else { return false }
        return owner(of: event.id)?.isEmpty == true
    }

    func authorizeUpload(event: Event, lease: Lease) -> Bool {
        !event.isMirrored && isCurrent(lease) && owner(of: event.id) == lease.account
    }

    /// Whether the verified account may read the record `id` from its own iCloud. This phone's records are read only
    /// by the account each is bound to; a record the restore held makes no claim of its own,
    /// so, as for a record another device made, the account that supplied a copy under its ID
    /// reads it. Its upload stays held (`authorizeUpload`), and a record held because nothing could upload when it was
    /// made still refuses a copy under its ID (ADR 0039).
    func authorizeRecord(_ id: UUID, lease: Lease) -> Bool {
        guard isCurrent(lease) else { return false }
        // A restored hold's binding is always the empty one `holdRestoredEvents` wrote with it.
        if let owner = owner(of: id), state?.restoredHolds?.contains(id.uuidString) != true { return owner == lease.account }
        return supplier(of: id) == lease.account
    }

    func authorizeSession(session: UUID, startedAt: Date? = nil, lease: Lease) -> Bool {
        isCurrent(lease) && owner(of: session) == lease.account
    }

    /// Whether this phone's own record binds the armed session `session` to the account this installation is verified
    /// for, no other account seen since: what lets a beat's failed account lookup,
    /// which gives no lease to check the armed session with, count toward iCloud's outage. It grants nothing.
    func sessionIsOfTheVerifiedAccount(_ session: UUID) -> Bool {
        guard let account = enrolledAccount, state?.observedDifferentAccount == nil, !captureHeld else { return false }
        return firstWriting(of: session) == .account(account)
    }

    /// The account this installation is verified for (its durable grant), or nil before the first verification or
    /// while the grant cannot be read. The iCloud-copies check reads it; it grants nothing.
    var enrolledAccount: String? {
        guard load(), let account = state?.account, !account.isEmpty else { return nil }
        return account
    }

    /// Whether the copy `id` from another device is the verified account's, for Home's list of the other devices armed
    /// (ADR 0106, as amended): supplied under the account this installation is verified for, or
    /// with no supplier noted (a copy merged before the fetch noted one). After another account is verified, the copies
    /// the account before supplied are that account's. Presentation only, it grants nothing; it reads the file as it is
    /// loaded and never loads it, since a screen asks it while it is drawn.
    func copyIsOfThisAccount(_ id: UUID) -> Bool {
        guard let supplier = supplier(of: id), !supplier.isEmpty else { return true }
        return supplier == state?.account
    }

    /// Whether `account` is the account this installation is verified for (its durable grant): false before the first
    /// verification and for another account, nil while the grant cannot be read. A full iCloud's refusal is the
    /// verified account's (ADR 0103). It grants nothing.
    func isVerifiedAccount(_ account: String) -> Bool? {
        guard load() else { return nil }
        return state?.account == account
    }

    /// Whether `event` was bound to `account` as it was recorded (`registerLocalEvent`): the records that may go up to
    /// that account, and the ones the iCloud-copies check looks for there. Never a mirror. It
    /// grants nothing: an upload still needs a current lease (`authorizeUpload`).
    func isBound(_ event: Event, to account: String) -> Bool {
        guard load(), !event.isMirrored, !account.isEmpty else { return false }
        return owner(of: event.id) == account
    }

    /// Prunes the bindings no record needs any longer: one was kept per record ever recorded, and
    /// the whole file is rewritten at every new one. `keeping` is every ID that may still need its binding: the log's
    /// records (its own and copies), uploads under way, the watches whose heartbeat records iCloud may hold, and the
    /// records still owed a writing, which come back first-hand (ADR 0098). The hold rule stands for
    /// what the log holds; a record gone from it that comes back from iCloud comes back as a copy, bound to the
    /// account that supplies it (ADR 0039). Call only with the complete log read. Returns how many went.
    @discardableResult
    func pruneBindings(keeping: Set<UUID>) -> Int {
        guard load(), var next = state else { return 0 }
        let keep = Set(keeping.map(\.uuidString))
        let before = next.owners.count + next.remoteOwners.count
        next.owners = next.owners.filter { keep.contains($0.key) }
        next.remoteOwners = next.remoteOwners.filter { keep.contains($0.key) }
        next.restoredHolds = next.restoredHolds.map { $0.filter(keep.contains) }   // the notes go with their bindings
        let pruned = before - next.owners.count - next.remoteOwners.count
        guard pruned > 0, save(next) else { return 0 }
        return pruned
    }

    /// Whether the file's last read got its bytes and could not decode them, or found another version: damaged, whatever
    /// UIKit says of the lock, which can say locked while the app is made on an unlocked phone.
    /// A file whose bytes could not be read may be sealed.
    private var fileDamaged = false

    /// Whether the file was read, or is not there yet, and names no account ever granted (ADR 0113): read again if a
    /// launch before the first unlock could not, as the grant's other readers do; false while it is sealed or damaged,
    /// when that cannot be known.
    var noAccountEverGranted: Bool { load() && state?.account == nil }

    /// Whether the file was read and is damaged, or a newer version wrote it (ADR 0113): nothing it grants, and Verify
    /// iCloud access cannot succeed until an update reads it or a reinstall replaces it.
    var isDamaged: Bool { state == nil && fileDamaged }

    /// The notice for a damaged file.
    nonisolated static let damagedNotice = "Malinois can't read its iCloud verification record: it is damaged, or a newer Malinois "
        + "wrote it. Local evidence is kept. If an update doesn't fix it, only reinstalling Malinois turns iCloud backup "
        + "back on, and that deletes the evidence on this iPhone."
    /// The line pointing to that notice, in the Event Log, on Home, in the arm check and as the Test alert row's reason.
    nonisolated static let damagedRecordLine = "Malinois can't read its iCloud verification record. See Settings → iCloud."

    /// Read failures remain unresolved and are retried after unlock; corrupt or future-version files are never overwritten.
    private func load() -> Bool {
        if state != nil { return true }
        var bytesRead = false
        do {
            let bytes = try Data(contentsOf: file)
            bytesRead = true
            let stored = try StoredJSON.decode(State.self, from: bytes)
            guard stored.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
            state = stored
            fileDamaged = false
            captureHeld = stored.observedDifferentAccount != nil
            writeBindingsOwedSinceAnUnreadFile()
            applyNameGivenWhileUnread()
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            state = State()
            fileDamaged = false
            writeBindingsOwedSinceAnUnreadFile()
            applyNameGivenWhileUnread()
            return true
        } catch {
            // Damaged when its bytes were read (ADR 0113), else not readable now. Said once, not again at each read: a
            // screen that reads the grant as it is drawn is not drawn again for the same notice.
            fileDamaged = bytesRead
            let words = bytesRead ? Self.damagedNotice
                : "Cloud verification state is unavailable. Unlock this device and retry; local evidence is kept."
            if notice != words { notice = words }
            return false
        }
    }

    /// A save that decides whose iCloud is used: a verification, another account's hold and its lifting. One that fails grants nothing, and ends
    /// every upload under way.
    private func commit(_ next: State) -> Bool {
        if save(next) { return true }
        invalidateAccount()
        notice = Self.storageNotice
        return false
    }

    /// A save of what is noted of records alone. One that fails ends nothing: each record's account is known, stays in memory, and has to be the
    /// one that iCloud names whenever the record is sent (ADR 0076). What it says of the storage it says only on an installation that was never
    /// verified, or while another account's hold or its lifting is unsaved: a verification that stands was saved, though iCloud hasn't named its
    /// account since the start. Once a save has worked it is said no more, but where nothing was ever verified: there the next try to verify says what is so.
    private func save(_ next: State) -> Bool {
        var next = next
        // What is owed since a write that failed goes with this one, each binding to its own account.
        for (id, owner) in owedBindings where next.owners[id.uuidString] == nil { next.owners[id.uuidString] = owner }
        for (id, supplier) in owedSuppliers where next.remoteOwners[id.uuidString] == nil { next.remoteOwners[id.uuidString] = supplier }
        do {
            try persist(JSONEncoder().encode(next), file)
            state = next
            owedBindings.removeAll()
            owedSuppliers.removeAll()
            noteUnsaved = false   // every write carries the hold as it stands in memory, or ends it on purpose
            alertsNoteUnsaved = false   // and the note on the alerts
            if !verified, notice == Self.storageNotice, wasGranted { notice = grantStands ? "" : Self.otherAccountNotice }
            return true
        } catch {
            if !verified, noteUnsaved || !wasGranted { notice = Self.storageNotice }
            return false
        }
    }

    /// Atomic, protected, non-backed-up installation state. A failed write never opens the cloud gate. The write
    /// reaches the storage medium before it returns (`F_FULLFSYNC`, as the journal's append does):
    /// an event's binding is written before its journal line, and left in the OS's caches, a forced restart within
    /// seconds of a trip could keep the line and lose the binding, the event then held as unknown account. A sync that
    /// fails is logged: the state written still survives a kill, not a power cut.
    nonisolated static func write(_ data: Data, to file: URL) throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        guard let handle = try? FileHandle(forUpdating: file) else {
            Log.cloud.error("Enrollment full sync skipped: the file could not be opened — the state survives a kill, not a power cut")
            return
        }
        defer { try? handle.close() }
        guard fcntl(handle.fileDescriptor, F_FULLFSYNC) != -1 else {
            let failure = errno
            Log.cloud.error("Enrollment full sync failed (errno \(failure, privacy: .public)) — the state survives a kill, not a power cut")
            return
        }
        #if DEBUG
        fullSyncsForTesting += 1
        #endif
    }

    /// Face ID, Touch ID or the passcode, asked only while the app is active. Under Guided Access iOS holds the
    /// sheet until Guided Access ends, so this refuses at once rather than leave a request waiting;
    /// Settings greys out Verify iCloud access meanwhile and says why.
    static func deviceAuthentication(_ reason: String) async -> Bool {
        guard UIApplication.shared.applicationState == .active, !UIAccessibility.isGuidedAccessEnabled else { return false }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }
}
