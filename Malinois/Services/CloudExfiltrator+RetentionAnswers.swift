//
//  CloudExfiltrator+RetentionAnswers.swift
//  Malinois
//
//  What iCloud answered a retention pass's batch of deletions (ADR 0114), and the retention clock's observation (moved
//  here unchanged in 1.16's feature 1); how the purge walk knows an old record's event (BACKLOG 280). Apart from
//  CloudExfiltrator.swift, which sits at the lint size limit.
//

import CloudKit
import Foundation

extension CloudExfiltrator.RetentionAccess {
    /// One batch's answer: the names now absent from iCloud, deleted now or already gone (`unknownItem`), whether any part
    /// failed, and the names iCloud answered deleted now, never one already gone.
    struct DeleteAnswer: Sendable {
        var absent: Int
        var failed: Bool
        var deleted: Set<CKRecord.ID>

        /// Every name in `ids` deleted now; `failed` as given.
        static func deletedAll(_ ids: [CKRecord.ID], failed: Bool = false) -> DeleteAnswer {
            DeleteAnswer(absent: ids.count, failed: failed, deleted: Set(ids))
        }
    }
}

extension CloudExfiltrator.RetentionAccess.DeleteAnswer {
    /// A batch's answer as `CloudExfiltrator.delete(_:from:lease:)` gives it, read as the clean-up reads it: one reading
    /// for the clean-up and for a test of that deletion (gpt6.3-astra's f2e1 on 1.16's feature 2).
    init(_ answer: (deleted: Int, failed: Bool, deletedNow: Set<CKRecord.ID>)) {
        self.init(absent: answer.deleted, failed: answer.failed, deleted: answer.deletedNow)
    }
}

extension CloudExfiltrator {
    /// CloudKit invokes its callbacks off the main actor; the observed system date is
    /// guarded independently of operation completion and deadline cancellation.
    final class RetentionClockObservation: @unchecked Sendable {
        private let lock = NSLock()
        private var date: Date?

        func record(_ candidate: Date?) {
            guard let candidate, candidate.timeIntervalSince1970.isFinite else { return }
            lock.lock(); defer { lock.unlock() }
            date = max(date ?? candidate, candidate)
        }

        func snapshot() -> Date? {
            lock.lock(); defer { lock.unlock() }
            return date
        }
    }
}

extension CloudExfiltrator {
    /// What the purge walk reads of one meta record (BACKLOG 280): its name, iCloud's creation time, and its eventID
    /// field when the field holds text.
    struct PurgeWalkRecord: Equatable, Sendable {
        let name: String
        let created: Date?
        let eventIDField: String?
    }

    /// The purge walk's reading of `record` (BACKLOG 280).
    nonisolated static func purgeWalkRecord(of record: CKRecord) -> PurgeWalkRecord {
        PurgeWalkRecord(name: record.recordID.recordName, created: record.creationDate,
                        eventIDField: customField("eventID", of: record) as? String)
    }

    /// Pure (unit-tested; BACKLOG 280): the events one page of a meta type's records, oldest first, names for the
    /// purge, and whether it reached `cutoff`, where the walk stops. An event is known by its record's name alone
    /// (`meta-v2-<uuid>`, `meta-<uuid>`), whose age is the record's own, so the purge deletes the full media of no event
    /// but the one whose record is old: a record whose eventID field names another event is skipped out loud, nothing
    /// deleted or counted for it, as is a record whose name names no event; a field that names no event, or none, leaves
    /// the name to decide. A record with no creation time is skipped out loud too (seventh review, #7). Under-deletion
    /// stays the safe direction, and a skipped record is no failure of the walk.
    nonisolated static func purgeWalkEvents(_ page: [PurgeWalkRecord], cutoff: Date) -> (ids: [UUID], reachedCutoff: Bool) {
        var ids: [UUID] = []
        for record in page {
            guard let created = record.created else {
                Log.cloud.error("Purge walk: record without creationDate skipped")
                continue
            }
            guard created < cutoff else { return (ids, true) }
            guard let id = eventID(fromMetaRecordName: record.name) else {
                Log.cloud.error("Purge walk: \(record.name, privacy: .private) names no event: skipped, nothing deleted")
                continue
            }
            if let field = record.eventIDField, let named = UUID(uuidString: field), named != id {
                Log.cloud.error("Purge walk: \(record.name, privacy: .private) names another event in its eventID field: skipped, nothing deleted")
                continue
            }
            ids.append(id)
        }
        return (ids, false)
    }
}
