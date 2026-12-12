//
//  CloudExfiltrator+RetentionAnswers.swift
//  Malinois
//
//  What iCloud answered a retention pass's batch of deletions (ADR 0114). Apart from CloudExfiltrator.swift, which
//  sits at the lint size limit.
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
