//
//  MonitoringCloudCoordinator+AccountNotice.swift
//  Malinois
//
//  What iOS says of the iCloud account, in one place: after its notice that something changed there, what waits is sent; and where iCloud was switched off for
//  Malinois, or signed out, the Event Log says so, and says when it is back (ADR 0138). Home shows it only while it is so.
//

import Foundation

extension MonitoringCloudCoordinator {
    /// iOS's notice that something about the iCloud account changed (a new sign-in, or a password entered again) ended every upload, since Malinois
    /// can't know whose iCloud they would end in. Now iOS and iCloud have answered: where it is the verified account, what waits is sent, after a
    /// run that is still ending. The notice comes at a start by itself, too, with nothing waiting: no run then.
    func theAccountNoticeIsAnswered() {
        guard cloud.enrollment.verified else {
            checkWait = .init()   // no answer yet: the next five-minute check asks, however long iCloud turned things down before
            return
        }
        sweepIfSomethingWaits()
    }

    /// At most so many entries that iCloud is off in one armed session, and so many between two: the switch in iOS Settings needs no PIN.
    nonisolated static let iCloudOffEntriesLimit = 3

    /// iOS has said how the account stands, or iCloud has named the verified account: after iOS's notice, at a start, or as Malinois comes back to the screen,
    /// whichever finds it. Off is written for an iPhone verified for iCloud with backup on, once until it is back. That it is back is written only once the
    /// verified account is named: somebody else's, signed in meanwhile, brings no upload back. Whether it is off already is asked of the event log, so a start goes
    /// on where the last one ended. iOS gives one answer for "switched off for Malinois" and "signed out". Its other answers are no such thing.
    func noteWhetherICloudIsThere() {
        eventStore.whenTheReadingHasSettled { [weak self] in   // on a locked iPhone the log can't be asked yet
            guard let self, !cloud.cloudUnavailable else { return }
            let kinds = [StatusKind.Fixed.iCloudOffOrSignedOut, .iCloudAvailableAgain].map(\.rawValue)
            let last = eventStore.events.first { !$0.isMirrored && kinds.contains($0.stateChange ?? "") }
            let isOff = last?.stateChange == StatusKind.Fixed.iCloudOffOrSignedOut.rawValue
            let now = entriesOfThisTime([.iCloudOffOrSignedOut])
            // The third of a time stands for all that come after it, so its return isn't said in that time, and the next time asks anew.
            let standsForMore = isOff && now.count >= Self.iCloudOffEntriesLimit
            if cloud.accountState == .noAccount {
                guard !isOff || lastOfItsTime(last), cloud.enrollment.enrolledAccount != nil, settings.cloudBackupKnownOn,
                      now.count < Self.iCloudOffEntriesLimit else { return }
                logStateChange(.fixed(.iCloudOffOrSignedOut))
            } else if cloud.accountState.isReady, cloud.enrollment.verified, isOff, !standsForMore {
                logStateChange(.fixed(.iCloudAvailableAgain))
            }
        }
    }

    /// Whether `entry`, that iCloud is off, was the last that its own time allowed: iCloud may have come and gone since without a word.
    private func lastOfItsTime(_ entry: Event?) -> Bool {
        guard let entry, let at = eventStore.events.firstIndex(where: { $0.id == entry.id }) else { return false }
        let session = entry.armedSession ?? Event.noArmedSession
        var count = 0
        for other in eventStore.events[at...] where !other.isMirrored {
            if session == Event.noArmedSession, other.stateChange == StatusKind.Fixed.armed.rawValue { break }
            if other.stateChange == entry.stateChange, (other.armedSession ?? Event.noArmedSession) == session { count += 1 }
        }
        return count >= Self.iCloudOffEntriesLimit
    }

    /// This iPhone's own entries of `kinds` in the live armed session, or, with none live, since the last arm; the newest first. What decides how often an entry
    /// is written is read from the log itself, so nothing has to be saved beside it.
    func entriesOfThisTime(_ kinds: [StatusKind.Fixed]) -> [Event] {
        let named = kinds.map(\.rawValue), live = host?.cloudHostLiveArmedSessionName
        var found: [Event] = []
        for entry in eventStore.events where !entry.isMirrored {
            guard let kind = entry.stateChange else { continue }
            if live == nil, kind == StatusKind.Fixed.armed.rawValue { break }
            if named.contains(kind), (entry.armedSession ?? Event.noArmedSession) == (live ?? Event.noArmedSession) { found.append(entry) }
        }
        return found
    }
}
