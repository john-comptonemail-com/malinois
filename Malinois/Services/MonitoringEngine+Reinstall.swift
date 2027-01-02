//
//  MonitoringEngine+Reinstall.swift
//  Malinois
//
//  The reinstall record: a launch that recognises a reinstall (a PIN survived in the
//  Keychain while the setup flag and the log did not) owes one status entry in the new log, written at the first
//  successful Verify iCloud access or the first watch, whichever comes first. Whether the log survived is asked when
//  the resume screen first shows (ADR 0109). Kept apart from MonitoringEngine.swift, which sat at the
//  lint size limit.
//

import Foundation
import Synchronization
import UIKit

extension MonitoringEngine {
    /// Set while this install owes its reinstall record. In UserDefaults, which a reinstall empties, so an install owes
    /// at most one.
    nonisolated static let reinstallRecordOwedKey = "com.malinois.recovery.reinstallRecordOwed"

    /// Whether this install still owes its reinstall record, read anew each time: the empty Event Log says it meanwhile.
    var owesReinstallRecord: Bool { UserDefaults.standard.bool(forKey: Self.reinstallRecordOwedKey) }

    /// Pure (unit-tested): whether a finished launch recovery owes the record. Only a recognised reinstall: a PIN
    /// survived in the Keychain while the setup flag did not (`.lostSetupFlag`), and no earlier log survived either,
    /// or the record's words would be false. A damaged credential (`.lostHash`) is not a reinstall, and a fresh install
    /// has no recovery.
    nonisolated static func reinstallRecordOwed(recovery: KeychainService.RecoveryKind?, priorLocalEvidence: Bool) -> Bool {
        recovery == .lostSetupFlag && !priorLocalEvidence
    }

    /// Whether a PIN recovery is pending, or might be: the Keychain's answer, unless a test injects
    /// one, and a sealed Keychain counts as pending (nothing is known about the PIN, so the watch waits and
    /// the re-arm stays owed; `RootView` asks again once the Keychain answers, and so does the next foreground). That is asked first: with the
    /// phone unlocked between the two questions, the other order had "no" for both. No automatic re-arm runs while it is
    /// (`performRecoveryReArm`).
    var pinRecoveryPending: Bool {
        #if DEBUG
        if let injected = Self.recoveryPendingForTesting { return injected }
        #endif
        return KeychainService.pinPresence == .sealedByLock || KeychainService.pendingRecovery != nil   // sealed: not known usable
    }

    #if DEBUG
    /// A test's answer to whether a PIN recovery is pending; nil reads the Keychain. `TestIsolation.setUp` sets false,
    /// since the Keychain and the test host's own log are shared by every test in the process, and a test of the
    /// recovery itself sets nil.
    nonisolated(unsafe) static var recoveryPendingForTesting: Bool?
    #endif

    /// Whether an earlier log survived, as the log's folder answered when the resume screen first showed (ADR 0109's
    /// decision 7): read when the recovery finishes, so that an entry written on that screen, a wrong PIN's, is never
    /// taken for an earlier log, which would cost the reinstall record. In UserDefaults, which a reinstall empties, as
    /// the record's own flag is; gone once the recovery finishes.
    nonisolated static let earlierEvidenceAtRecoveryKey = "com.malinois.recovery.earlierEvidenceAtRecovery"

    /// RootView's resume screen appeared: the reinstall record's question is asked now, of the log's folder, before
    /// anything on the screen can write to it (ADR 0109's decision 7). Asked once: a relaunch that shows the screen again
    /// keeps the first answer, as the folder may hold that screen's own entries by then.
    func noteRecoveryShown() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: Self.earlierEvidenceAtRecoveryKey) == nil else { return }
        defaults.set(eventStore.folderHasPriorEvents, forKey: Self.earlierEvidenceAtRecoveryKey)
    }

    /// RootView's launch recovery finished: the existing PIN was entered, or a new one set after device authentication.
    /// `priorLocalEvidence` is the answer the log's folder gave when the resume screen first showed
    /// (`noteRecoveryShown`), or the folder's answer now (`EventStore.folderHasPriorEvents`: the container's in the
    /// app) if none was taken, unless a test passes one.
    func noteRecoveryFinished(_ recovery: KeychainService.RecoveryKind?, priorLocalEvidence: Bool? = nil) {
        let defaults = UserDefaults.standard
        let asked = defaults.object(forKey: Self.earlierEvidenceAtRecoveryKey) as? Bool   // when the screen first showed
        let priorLocalEvidence = priorLocalEvidence ?? asked ?? eventStore.folderHasPriorEvents
        defaults.removeObject(forKey: Self.earlierEvidenceAtRecoveryKey)
        if Self.reinstallRecordOwed(recovery: recovery, priorLocalEvidence: priorLocalEvidence) {
            defaults.set(true, forKey: Self.reinstallRecordOwedKey)
        }
        tryTheOwedReArm()   // it waited for this
    }

    /// Writes the owed record, once: at a successful Verify iCloud access, where it binds to the verified account and
    /// uploads as a silent fact the owner's other devices see; or at the first watch, where an install that
    /// has not verified keeps it on this phone (a record made before verifying is tied to no account for good). Never
    /// a siren or an alert. The flag is cleared after the write, so a kill between the two writes the record again
    /// rather than never, as for the interruption record.
    func writeOwedReinstallRecord() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.reinstallRecordOwedKey) else { return }
        logStateChange(.fixed(.reinstalled))
        defaults.removeObject(forKey: Self.reinstallRecordOwedKey)
    }

    /// The watch's first records, `session` the live one's ID: an owed reinstall record, then the explicit "armed" audit
    /// entry, once per continuous watch. The log knows the session from that entry (ADR 0095), its name published the moment before so that
    /// the entry names itself: it is written under the session's name, its own ID, which is saved beside the armed
    /// marker, planted a step before, for the next launch's record of an interruption; the reinstall record, written
    /// first, names none. What didn't work as monitoring began goes in with the "armed" entry (`armFacts`).
    func logWatchStart(_ session: UUID) {
        let facts = armFacts
        if visionTapWanted, !facts.visionHadNoCamera { visionToWatchAtTheCountdown = true }   // the entry says that it watches, whatever the charger does next
        writeOwedReinstallRecord()
        liveArmedSession = session
        saved.named(session)
        logStateChange(.fixed(.armed), id: session, filling: facts.fill)
    }

    /// What a record written now says of its armed session: the live one's name, or none (ADR 0095).
    var armedSessionName: String { liveSession.name }

    /// The live armed session's name: the ID of its "armed" entry, from that entry to the "disarmed" one (ADR 0095). A copy of
    /// `armedSession`'s own, for the log and the camera's queue, and compared with it after each move (`moveCompleted`).
    var liveArmedSession: UUID? {
        get { liveSession.id }
        set { liveSession.id = newValue }
    }
}

/// The live armed session, readable off the main actor: the camera reads its name where a session event arrives, on
/// its own queue, for the engine, which hears the event a step later (ADR 0095's decision 3).
final class LiveSession: Sendable {
    private let live = Mutex<UUID?>(nil)

    /// The session's ID, nil when none is live.
    var id: UUID? {
        get { live.withLock { $0 } }
        set { live.withLock { $0 = newValue } }
    }

    /// The session's name, or `Event.noArmedSession`.
    var name: String { id?.uuidString ?? Event.noArmedSession }
}

/// What a report handed to the engine a step later says of its own moment (ADR 0095's decision 3: a writer that writes
/// later than what it records states the session). Two writers are told it by the task that carries their report.
enum LateReport {
    /// The armed session live when the camera reported the session event being delivered, by its name, or
    /// `Event.noArmedSession`; nil where the camera was told of none.
    @TaskLocal static var cameraReportedIn: String?
    /// The armed session live when the event limit made the removal being reported, or `Event.noArmedSession`.
    @TaskLocal static var removalSession: String?
}
