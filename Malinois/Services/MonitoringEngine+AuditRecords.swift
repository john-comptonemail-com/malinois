//
//  MonitoringEngine+AuditRecords.swift
//  Malinois
//
//  Added in 1.8.1 (ADR 0057). Two things left no trace in the log: a PIN change in Settings, so
//  a PIN-holder could lock the owner out without a record, and Guided Access ending while the watch was live, the
//  earliest sign of its passcode-holder, given while the phone is still online. Both are now quiet status entries on
//  the silent audit type, like "disarmed" and "gaLifted": pushed to the owner's other devices, no alert.
//  Since 1.12 a set-aside log's Delete is a third: it removes records and photos from the phone. Since 1.15
//  a wrong PIN on any pad but the armed screen's is a fourth (ADR 0109).
//

import Foundation

extension MonitoringEngine {
    #if DEBUG
    /// Test-only: Malinois stopped between a set-aside log's Delete note and the Delete itself.
    nonisolated(unsafe) static var stopAfterTheDeletesNoteForTesting = false
    /// Test-only: hears the text of an entry that couldn't be read back, in place of the stop (`checkThatItReadsBack`).
    static var kindNotReadBackForTesting: ((String) -> Void)?
    #endif

    /// Stops a test build where the text of `kind`, about to be written, can't be read back as itself: a new setting without its words, or a value out
    /// of bounds. This iPhone would call the entry one that it doesn't know, and the owner's other devices would refuse it (ADR 0132). In the
    /// App Store's build nothing is asked, and the entry is written: one that nobody can read says more than none.
    static func checkThatItReadsBack(_ kind: StatusKind) {
        #if DEBUG
        guard StatusKind(kind.text)?.text != kind.text else { return }
        if let kindNotReadBackForTesting { return kindNotReadBackForTesting(kind.text) }
        assertionFailure("an entry that the list of kinds can't read back: \(kind.text)")
        #endif
    }

    /// Whether a set-aside log can be deleted now, which the screen asks before it offers Delete: only while the event log
    /// takes writes, since the Delete's note is saved with it (ADR 0099's decision 4), and not while what a start took back of one is in no save yet, as on a
    /// full iPhone: the set-aside log is then the only file that has those records.
    var setAsideLogsCanBeDeleted: Bool { eventStore.acceptsWrites && !eventStore.whatWasTakenBackIsUnsaved }

    /// A status entry written again under its first ID (ADR 0098): the account its first writing was tied to, or none,
    /// and whether it is marked to stay.
    struct WrittenAgain: Equatable {
        let account: String?
        let marked: Bool
    }

    /// Writes again, under its first ID, a status entry whose first writing may have gone (ADR 0098): it takes its first
    /// writing's answer, a note's where one recorded it (`noteSays`, true: it stays, marked), and goes only to the account
    /// that writing was tied to, its binding's or, with none, its copy's; it is held, not marked, where nothing names an
    /// account. Answers whether it was written: not while the enrollment file is sealed (decision 4), the writing then
    /// owed still, by its note or by the signer's statement.
    @discardableResult
    func logWrittenAgain(_ kind: StatusKind, id: UUID, at: Date?, noteSays staysOnThisPhone: Bool?) -> Bool {
        let first = cloud.enrollment.firstWriting(of: id)
        let account: String?
        switch first {
        case .notReadableYet: return false
        case .account(let named), .copyFrom(let named): account = staysOnThisPhone == true ? nil : named
        case .unreadable, .stays, .unknown: account = nil
        }
        logStateChange(kind, id: id, at: at, writtenAgain: WrittenAgain(account: account, marked: staysOnThisPhone == true))
        return true
    }

    /// Settings' Change PIN saved a new PIN (the current one entered first): one "pinChanged" record, written by
    /// `changePIN`. The recovery flows keep their own record ("reinstalled"), or none for a damaged credential
    /// (ADR 0040).
    func notePINChanged() {
        logStateChange(.fixed(.pinChanged))
    }

    /// A wrong PIN on `pad`, any pad but the armed screen's, whose attempt has its own record: one status entry
    /// naming the pad, written at once, with no photo and no alert, uploaded as the other status entries are
    /// (ADR 0109). It names the session live then: none, but on the re-arm's pad left up through the calibration card,
    /// whose entry names that session (a limit the ADR states).
    func noteWrongPIN(on pad: WrongPINPad) {
        logStateChange(.wrongPIN(pad))
    }

    /// How many entries on a refused face or finger may wait unread, both screens together, and after how long one more comes all the same.
    static let unreadRefusals = 5
    static let refusalPause: Duration = .seconds(600)

    /// iOS refused a face or a finger at the PIN screen of the Event Log or of Test sensors, `kind` saying which: one status entry, as quiet as a wrong
    /// PIN's there (ADR 0109). With `unreadRefusals` that nobody has read there is one more only each `refusalPause`: no wait of Malinois's slows a face as
    /// one slows a wrong PIN, and a pad opened again and again would push older entries out of a full log. The pause runs from the last one of this run, by
    /// the clock that no setting moves. Without it five of the owner's own, unread since a test of the sensors, would hide somebody else's try for as long
    /// as they stay unread. The first try after a start of Malinois is always written: starts and tries in a row leave entries, and a hidden try would leave none.
    func noteBiometricRefused(_ kind: StatusKind.Fixed) {
        let kinds = [StatusKind.Fixed.biometricRefusedAtTheLog, .biometricRefusedAtTestSensors].map(\.rawValue)
        let unread = eventStore.events.filter { event in
            !event.isMirrored && event.stateChange.map(kinds.contains) == true && !eventStore.hasBeenSeen(event.id)
        }
        let now = lapseNow
        guard unread.count < Self.unreadRefusals || now - lastRefusalNoted >= Self.refusalPause else { return }
        lastRefusalNoted = now
        logStateChange(.fixed(kind))
    }

    /// Settings' Change PIN saves the new PIN through here: the save and its record are one step, so a
    /// failed save changes nothing and records nothing, and a saved one is on the record before the view goes. `save`
    /// is the Keychain's, or a test's. Returns whether the PIN was saved.
    func changePIN(to pin: String, save: @MainActor (String) -> Bool = KeychainService.setPIN) -> Bool {
        guard save(pin) else { return false }
        notePINChanged()
        return true
    }

    /// The owner's Delete of a set-aside log: the store's delete and its
    /// record are one step, as a PIN change and its record are, so the app has no Delete that leaves none. The entry
    /// says when the log was set aside, how many records it could read, and how many photos and clips went with it or
    /// that they were left; it is a status entry like the others, uploaded and signed with the log. Nothing is
    /// written when nothing was deleted, nor for a log that was gone already. Since 1.13 a note comes first:
    /// should Malinois be stopped between the delete and its entry, the next launch writes the entry the note owes
    /// (`watchSetAsideDeletesOwed`). The entry is written under the note's ID, and the note goes only once a saved log
    /// holds it (retired as the entry was written, stored or not, a note could go while no save
    /// had kept its entry); a Delete that removed nothing owes no entry, and its note goes at once. The note records
    /// whether the entry stays on this phone, decided as it is written, and its binding is registered with it, before the
    /// Delete, so a stop during the Delete leaves the account's hold as it was then (ADR 0098's decision 3). No Delete
    /// while the event log takes no writes: its note could not be saved (ADR 0099's decision 4); nor before a save has what was taken back of one.
    @discardableResult
    func deleteSetAsideLog(_ log: SetAsideLog) async -> SetAsideLogDeletion {
        guard setAsideLogsCanBeDeleted else { return .notDeleted }
        let owed = eventStore.oweSetAsideDeleteEntry(for: log)
        cloud.enrollment.registerOwedEntry(owed.id, staysOnThisPhone: owed.staysOnThisPhone ?? true)
        #if DEBUG
        if Self.stopAfterTheDeletesNoteForTesting { return .notDeleted }   // Malinois stopped here, in a test
        #endif
        let report = await eventStore.deleteSetAsideLogReporting(log)
        if report.removedLog {
            logStateChange(.setAsideDeleted(Event.SetAsideDeleted(
                setAsideAt: log.setAsideAt, records: report.records, mediaRemoved: report.mediaRemoved,
                mediaLeft: report.outcome == .deletedMediaLeft)), id: owed.id,   // its note goes with the save that keeps it
                           armedSession: Event.noArmedSession,   // begun while disarmed, whenever it ends (ADR 0095)
                           staysOnThisPhone: owed.staysOnThisPhone)
        } else {
            eventStore.retireSetAsideDeleteOwed(owed.id)   // nothing deleted, no entry owed
        }
        return report.outcome
    }

    /// Writes the entries owed by Deletes a launch before was stopped in, which the store hands over at
    /// launch and at the unlock's reload: each at the moment of its Delete, under its note's ID, with no counts ("...
    /// was deleted; Malinois was stopped before it could count what went with it"). Each goes only where
    /// its first writing went (ADR 0098): its note's answer, and the account its binding or its copy names, or none. While
    /// the enrollment file is sealed it is not written, its note still owed for the next launch or reload.
    func watchSetAsideDeletesOwed() {
        eventStore.onSetAsideDeleteOwed = { [weak self] owed in
            guard let self else { return }
            logWrittenAgain(.setAsideDeleted(Event.SetAsideDeleted(
                setAsideAt: owed.setAsideAt, records: nil, mediaRemoved: nil, mediaLeft: nil)), id: owed.id, at: owed.at,
                            noteSays: owed.staysOnThisPhone)
        }
    }

    /// Guided Access went from on to off while the watch was live (armed, triggered, or the calibration review, when
    /// the sensors already watch; not the countdown): one "guidedAccessEnded" record, written at iOS's notice or at
    /// the resume re-sample. The watch keeps running; a re-sample with the same value records nothing.
    func noteGuidedAccessChange(from wasOn: Bool, to isOn: Bool) {
        if isOn { noteGuidedAccessWhileArming() }
        guard wasOn, !isOn, isLive else { return }   // The review is live
        logStateChange(.fixed(.guidedAccessEnded))
    }

    /// Guided Access is on during the countdown or calibration: looked at as the countdown begins and at each change.
    func noteGuidedAccessWhileArming() {
        if guidedAccessEnabled, [.countdown, .calibrating].contains(sessionPhase) { tally.guidedAccessWhileArming = true }
    }

    /// The sensors begin to run without Guided Access, which was on during the countdown or calibration: one entry, after "armed". An
    /// end that iOS has yet to tell of is the armed session's own, a moment later.
    func noteGuidedAccessEndedWhileArming() {
        if tally.guidedAccessWhileArming, !guidedAccessEnabled { logStateChange(.fixed(.guidedAccessEndedWhileArming)) }
    }
}
