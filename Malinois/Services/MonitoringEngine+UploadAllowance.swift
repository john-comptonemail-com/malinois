//
//  MonitoringEngine+UploadAllowance.swift
//  Malinois
//
//  What an armed session uploads (ADR 0114): each may store 1 GB of full photos and clips for iCloud. Past it, each later
//  event of the session is marked as it is built, and Malinois never uploads its files; its record, thumbnail and alert
//  go as any event's.
//

import Foundation

extension MonitoringEngine {
    /// Counts a camera file stored for one of this phone's records against the armed session the record names, once, as
    /// it is stored (`EventStore.onFirstHandMediaStored`): every uploadable camera slot's, on every tier, whichever
    /// session is live now. Not the files of a record marked to stay, or of one already marked: they are not for upload.
    func countForTheAllowance(_ event: Event, bytes: Int64) {
        guard let session = event.armedSession, session != Event.noArmedSession, !event.isMirrored,
              event.keptLocal != true, event.filesStayOnThisPhone != true else { return }
        storedForUpload[session, default: 0] += bytes
    }

    /// True when Malinois uploads none of the files of an event built now for `session`, that session having stored its
    /// allowance for iCloud; nil otherwise, and for no session.
    func filesStayOnThisPhone(session: String?) -> Bool? {
        guard let session, session != Event.noArmedSession,
              storedForUpload[session, default: 0] >= uploadAllowanceBytes else { return nil }
        return true
    }

    /// The first marked event of a session armed with Pro, with backup on, writes one quiet entry naming the session, so
    /// its ZIP shows it; in a session armed on the free tier, or with backup off, the mark is set with no entry.
    func noteMarkedEvent(_ event: Event) {
        guard event.filesStayOnThisPhone == true, let session = event.armedSession, session != Event.noArmedSession,
              armedPro, settings.cloudBackupKnownOn, !allowanceEntriesWritten.contains(session) else { return }
        allowanceEntriesWritten.insert(session)
        logStateChange(Event.uploadAllowanceReachedKind, armedSession: session)
    }
}
