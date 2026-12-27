//
//  MonitoringCloudCoordinator+CloudCopies.swift
//  Malinois
//
//  The cloud coordinator's cloud-loss checks and reupload notices. State lives in the coordinator core.
//

import Foundation
import OSLog
import Combine
import UIKit
import AVFoundation
import UserNotifications

extension MonitoringCloudCoordinator {

    /// How many records the check asks iCloud about at once: its two groups', or a batch of the rest's.
    nonisolated static let cloudCheckSampleSize = 20
    /// The check's groups (ADR 0114): the 10 newest synced records, and 10 spread over the older ones.
    nonisolated static let cloudCheckNewest = 10
    nonisolated static let cloudCheckSpread = 10

    /// How many captures awaiting a discard check (item 166's codex-24) one sweep pass asks iCloud about, in one fetch: a
    /// few record names each (two cameras, two schema generations), well within what one CloudKit fetch takes.
    nonisolated static let discardCheckBatchSize = 20

    /// Pure (unit-tested): which records the check looks for: this phone's own records that
    /// reached iCloud, the newest `limit`, newest first. Never a mirror (the capturing device owns
    /// it), a record still waiting to go up, or one marked to stay, whatever its synced flag says (ADR 0097's decision 6).
    nonisolated static func cloudCheckSample(_ events: [Event], limit: Int) -> [Event] {
        Array(events.filter { $0.cloudSyncState == .synced && !$0.isMirrored && $0.keptLocal != true }
            .sorted { $0.startDate > $1.startDate }
            .prefix(limit))
    }

    /// Pure (unit-tested): the check's two groups (ADR 0114): this phone's `newest` newest synced records, and `spread`
    /// more spread evenly over the older ones, from the newest of them to the oldest, distinct, each group newest first;
    /// in a short log every older record once.
    nonisolated static func cloudCheckGroups(_ events: [Event], newest: Int, spread: Int) -> (newest: [Event], older: [Event]) {
        let synced = cloudCheckSample(events, limit: .max)
        let older = Array(synced.dropFirst(newest))
        guard older.count > spread, spread > 1 else { return (Array(synced.prefix(newest)), Array(older.prefix(max(spread, 0)))) }
        let step = Double(older.count - 1) / Double(spread - 1)
        return (Array(synced.prefix(newest)), (0..<spread).map { older[Int((Double($0) * step).rounded())] })
    }

    /// Pure (unit-tested): whether the missing share says the copies were deleted: most of them
    /// gone, and never a single one (one record can be missing for its own reasons).
    nonisolated static func cloudCopiesDeleted(sampled: Int, missing: Int) -> Bool {
        missing >= 2 && missing * 2 > sampled
    }

    /// What the check does about deleted copies (item 87).
    enum CloudWipeResponse: Equatable { case reupload, differentAccount, unknownAccount }

    /// Pure (unit-tested): the response, from the account this installation is verified for and the
    /// current one (item 152's lead 13; before 1.8.2, the account remembered at the first check). The
    /// records go back up only to the account they went to; to another one never (the owner's
    /// evidence must not land in someone else's iCloud), and with either account unknown the check
    /// only reports.
    nonisolated static func cloudWipeResponse(enrolledAccount: String?, currentAccount: String?) -> CloudWipeResponse {
        guard let enrolledAccount, let currentAccount else { return .unknownAccount }
        return enrolledAccount == currentAccount ? .reupload : .differentAccount
    }

    /// Whether iCloud still has this phone's synced records: after the launch pull, once a log that waited for the unlock
    /// is read, and at a return to the screen. "Delete Data from iCloud" in iOS Settings needs only the unlocked phone
    /// outside Guided Access and raises no error at the next save, so nothing else notices it. An answer that is not
    /// conclusive changes nothing. It looks for, and puts back, only the records bound to the account this installation
    /// is verified for, so an older account's records, absent from the new one by design, are not taken for a deletion.
    /// It looks at two groups, the newest records and some spread over the older ones, each judged by
    /// `cloudCopiesDeleted`; when either reads deleted, it asks about the rest too and sends again only what iCloud no
    /// longer has (ADR 0114). The records of a batch that got no answer are asked about at the next check, whatever its
    /// groups read. One check runs at a time: another asked meanwhile starts none, except the one owed since the unlock's
    /// wait, which runs after it.
    func checkCloudCopies() async {
        guard entitlements.proActive else { return }
        // While the event log's reading waits none of its records is in memory to look for: made again once it is read
        // (`theReadingsWaitEnded`; round d4).
        guard !eventStore.isWaitingForUnlock else { cloudCopiesCheckOwedAfterTheReading = true; return }
        guard !cloudCopiesCheckRunning else { return }
        cloudCopiesCheckRunning = true
        defer { cloudCopiesCheckEnded() }
        let enrollment = cloud.enrollment
        guard let enrolled = enrollment.enrolledAccount else { return }   // nothing went up from an unverified one
        let bound = eventStore.events.filter { enrollment.isBound($0, to: enrolled) }
        let groups = Self.cloudCheckGroups(bound, newest: Self.cloudCheckNewest, spread: Self.cloudCheckSpread)
        let sample = groups.newest + groups.older
        guard !sample.isEmpty else { return }
        // Each record under every name it can have: evidence 1.0 uploaded is still under 1.0's.
        guard let present = await cloudPresence(sample.flatMap(CloudExfiltrator.cloudRecordNames(for:))) else { return }
        let missing = Self.missingCopies(sample, present: present)
        let found = [groups.newest, groups.older].contains { group in
            Self.cloudCopiesDeleted(sampled: group.count, missing: group.filter { missing.contains($0.id) }.count)
        }
        // The records an earlier check could not ask about, still synced at the generation it read.
        let unanswered = unansweredCopies
        let owed = Self.cloudCheckSample(bound, limit: .max).filter { unanswered[$0.id] == ($0.receiptEpoch ?? 0) }
        guard found || !owed.isEmpty else { return }   // no group reads deleted and nothing owed: nothing to say
        let current = await cloudAccountName()
        switch Self.cloudWipeResponse(enrolledAccount: enrolled, currentAccount: current) {
        case .reupload:
            // Only what iCloud no longer has goes up again: the rest asked about too, in batches, or only the records
            // owed; a batch with no answer sends nothing, its records asked about at the next check. The records bound
            // to that account only (item 152's lead 13), never a mirror, and only while still synced at the receipt
            // generation looked for, so a recovery already under way is not voided again.
            let sampled = Set(sample.map(\.id))
            let rest = (found ? Self.cloudCheckSample(bound, limit: .max) : owed).filter { !sampled.contains($0.id) }
            var gone = found ? missing : missing.intersection(owed.map(\.id))
            var noAnswer: [UUID: Int] = [:]
            for start in stride(from: 0, to: rest.count, by: Self.cloudCheckSampleSize) {
                let batch = Array(rest[start..<min(start + Self.cloudCheckSampleSize, rest.count)])
                guard let answered = await cloudPresence(batch.flatMap(CloudExfiltrator.cloudRecordNames(for:))) else {
                    batch.forEach { noAnswer[$0.id] = $0.receiptEpoch ?? 0 }
                    continue
                }
                gone.formUnion(Self.missingCopies(batch, present: answered))
            }
            noteUnansweredCopies(noAnswer, asked: sampled.union(rest.map(\.id)))
            let generation = Dictionary((sample + rest).map { ($0.id, $0.receiptEpoch ?? 0) }, uniquingKeysWith: { first, _ in first })
            let requeued = eventStore.requeueForReupload { event in
                gone.contains(event.id) && event.cloudSyncState == .synced && enrollment.isBound(event, to: enrolled)
                    && (event.receiptEpoch ?? 0) == generation[event.id]
            }
            // None queued again (each sent again meanwhile by another recovery): nothing to say (astra-d21), as no
            // notice ever said "0 of them".
            guard requeued > 0 else {
                if found { Log.engine.info("Cloud copies missing (\(gone.count, privacy: .public)); none requeued") }
                return
            }
            cloudReuploadCount = requeued
            refreshCloudReuploadNotice()
            // On the record too, for Home's line goes at the next ARM (BACKLOG 290's number 25).
            logStateChange(Event.LogNews.copiesMissing(requeued, backupOn: settings.cloudBackup).kind)
            Log.engine.warning("Cloud copies missing (\(gone.count, privacy: .public) of \(sample.count + rest.count, privacy: .public)); requeued \(requeued, privacy: .public)")
            sweepAfterTheRunningOne()   // a sweep running now chose its records before these (round d3, as GPT-6-d.2)
        case .differentAccount where found:
            cloudResetNotice = "This phone's records are not in the iCloud account it is signed into, which is not "
                + "the one it used before. Malinois uploaded none of them to this account; they are still on this phone."
            Log.engine.warning("Cloud copies missing under a different iCloud account; nothing uploaded")
        case .unknownAccount where found:
            cloudResetNotice = "iCloud no longer has this phone's records. They are still on this phone."
            Log.engine.warning("Cloud copies missing; the account cannot be confirmed, so nothing uploaded")
        case .differentAccount, .unknownAccount:
            break   // only records owed, and the account not the verified one: asked again at a later check
        }
    }

    /// The records a check found iCloud's copies deleted for and could not ask about, a batch of the rest unanswered, by
    /// the receipt generation it read: asked about at the next check, whatever its groups read (ADR 0114). Each record is
    /// bound to the account it went to, so a check asks only about those of the account verified then.
    nonisolated static let cloudCopiesUnansweredKey = "com.malinois.retention.cloudCopiesUnanswered"

    private var unansweredCopies: [UUID: Int] {
        let stored = UserDefaults.standard.dictionary(forKey: Self.cloudCopiesUnansweredKey) as? [String: Int] ?? [:]
        return Dictionary(stored.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Records `noAnswer` as owed; of those owed before, it keeps the records this check did not ask about that are still
    /// in the log at the generation read (one not synced at this moment), and drops the rest.
    private func noteUnansweredCopies(_ noAnswer: [UUID: Int], asked: Set<UUID>) {
        let epochs = Dictionary(eventStore.events.map { ($0.id, $0.receiptEpoch ?? 0) }, uniquingKeysWith: { first, _ in first })
        let owed = unansweredCopies.filter { id, epoch in !asked.contains(id) && epochs[id] == epoch }
            .merging(noAnswer) { _, read in read }
        if owed.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.cloudCopiesUnansweredKey)
        } else {
            UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: owed.map { ($0.key.uuidString, $0.value) }),
                                      forKey: Self.cloudCopiesUnansweredKey)
        }
    }

    /// Pure: the records of `events` none of whose names iCloud answered present.
    nonisolated static func missingCopies(_ events: [Event], present: Set<String>) -> Set<UUID> {
        Set(events.filter { !CloudExfiltrator.cloudRecordNames(for: $0).contains(where: present.contains) }.map(\.id))
    }

    /// A check ended: an unlock's owed check asked while it ran runs now.
    private func cloudCopiesCheckEnded() {
        cloudCopiesCheckRunning = false
        guard cloudCopiesCheckOwedAfterTheRunningOne else { return }
        cloudCopiesCheckOwedAfterTheRunningOne = false
        let lifetime = retainHostForFiniteWork()
        Task { defer { lifetime.keepAlive() }; await checkCloudCopies() }
    }

    /// The check at a return to the screen, at most once an hour, the hour taken as it starts, before it waits on iCloud
    /// (ADR 0114); a clock set back does not hold it off.
    func checkCloudCopiesAtAReturn(now: Date = Date()) async {
        if let last = lastCloudCopiesCheckAtAReturn, now >= last, now.timeIntervalSince(last) < 3_600 { return }
        lastCloudCopiesCheckAtAReturn = now
        await checkCloudCopies()
    }

    /// The launch check's notice in the words for the backup switch as it is now: turned back on, as it asks, it no
    /// longer asks (Codex's codex-1 on 76). Nothing when the check queued nothing.
    func refreshCloudReuploadNotice() {
        guard let count = cloudReuploadCount else { return }
        cloudResetNotice = Self.cloudReuploadNotice(requeued: count, backupOn: settings.cloudBackup)
    }

    /// Item 166's codex-24 (the owner's option (b)): a locally discarded capture with no current receipt is marked
    /// lost only once iCloud says it holds none of its files, including after cloud loss voids an already-pruned
    /// capture's receipts. What iCloud holds becomes the
    /// capture's record instead. Asked at each sweep pass, under the pass's lease (no identity lookup of its own), in one
    /// fetch for up to `discardCheckBatchSize` of this phone's captures bound to the lease's account, whose records the
    /// check reads, the oldest first; an answer that is not conclusive leaves them to the next pass or sweep, their
    /// download offered meanwhile.
    func checkDiscardedCaptures(lease: CloudEnrollment.Lease) async {
        let batch = Array(eventStore.capturesAwaitingDiscardCheck
            .filter { cloud.enrollment.isBound($0, to: lease.account) }
            .sorted { $0.startDate < $1.startDate }
            .prefix(Self.discardCheckBatchSize))
        guard !batch.isEmpty else { return }
        let names = batch.map { CloudExfiltrator.fullMediaRecordNames(for: $0.id, manifest: $0.downloadManifest) }
        guard let present = await cloudPresence(names.flatMap { $0 }, lease: lease) else { return }   // no answer: asked again later
        for (event, eventNames) in zip(batch, names) {
            let landed = eventNames.filter(present.contains).compactMap(Self.mediaToken(fromPhotoRecordName:))
            eventStore.resolveDiscardCheck(event.id, landed: Set(landed), epoch: event.receiptEpoch)
        }
    }

    /// How many captures await a discard check this phone can ask iCloud about (bound to the verified account): a pass
    /// whose check met a transient failure comes back for them, as for a record still to upload (item 166's codex-28).
    var discardChecksOwed: Int {
        guard let account = cloud.enrollment.enrolledAccount else { return 0 }
        return eventStore.capturesAwaitingDiscardCheck.filter { cloud.enrollment.isBound($0, to: account) }.count
    }

    /// Whether a capture the byte limit discards with no record of a landed file needs iCloud asked before it is marked
    /// lost (item 166's codex-24): not one that can never have gone up, marked to stay on this phone (recorded while
    /// iCloud backup was off, or while the switch could not be read: ADR 0097) or tied to no account (the binding every
    /// upload needs); those are marked at once. A record the restore's rebuild tied
    /// to no account is not one of those: its upload history is unknown (codex-29), and its check is owed.
    func discardNeedsACheck(_ event: Event) -> Bool {
        switch cloud.enrollment.uploadHoldReason(for: event) {
        case .backupOff?: return false
        case .unknownAccount?: return cloud.enrollment.uploadHistoryUnknown(for: event)
        default: return event.keptLocal != true
        }
    }

    /// Pure (unit-tested): the camera or slot token of a photo record's name, "photo-front-v2-…" → "front".
    nonisolated static func mediaToken(fromPhotoRecordName name: String) -> String? {
        guard name.hasPrefix("photo-") else { return nil }
        return name.dropFirst("photo-".count).split(separator: "-").first.map(String.init)
    }

    private func cloudPresence(_ names: [String]) async -> Set<String>? {
        #if DEBUG
        if let presence = cloudPresenceForTesting { return await presence(names) }
        #endif
        return await cloud.presentRecordNames(names)
    }

    /// The same under a lease the caller holds (codex-24's check, under the sweep pass's lease).
    private func cloudPresence(_ names: [String], lease: CloudEnrollment.Lease) async -> Set<String>? {
        #if DEBUG
        if let presence = cloudPresenceForTesting { return await presence(names) }
        #endif
        return await cloud.presentRecordNames(names, lease: lease)
    }

    private func cloudAccountName() async -> String? {
        #if DEBUG
        if cloudPresenceForTesting != nil { return cloudAccountForTesting }
        #endif
        return await cloud.userRecordName()
    }
}
