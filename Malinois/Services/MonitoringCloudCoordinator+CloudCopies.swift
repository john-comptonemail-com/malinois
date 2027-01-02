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

    /// How many captures awaiting a discard check one sweep pass asks iCloud about, in one fetch: a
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

    /// What the check does about deleted copies.
    enum CloudWipeResponse: Equatable { case reupload, differentAccount, unknownAccount }

    /// Pure (unit-tested): the response, from the account this installation is verified for and the
    /// current one (before 1.8.2, the account remembered at the first check). The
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
    /// `cloudCopiesDeleted`; when either reads deleted, it asks about the rest too and sends again what iCloud no
    /// longer has and every event with a photo or clip (ADR 0114). The records of a batch that got no answer are asked about at the next check, whatever its
    /// groups read, and are none of them. One check runs at a time: for all that are asked for meanwhile one more runs after it, since its
    /// answer can be older than what they ask about, or none. After one without an answer the next goes by the records that were there at that one.
    func checkCloudCopies() async {
        // While the event log's reading waits none of its records is in memory to look for: made again once it is read
        // (`theReadingsWaitEnded`).
        guard !eventStore.isWaitingForUnlock else { cloudCopiesCheckOwedAfterTheReading = true; return }
        guard !cloudCopiesCheckRunning else { cloudCopiesCheckOwedAfterTheRunningOne = true; return }
        cloudCopiesCheckRunning = true
        defer { cloudCopiesCheckEnded() }
        let enrollment = cloud.enrollment
        guard let enrolled = enrollment.enrolledAccount else { return }   // nothing went up from an unverified one
        let ours = eventStore.events.filter { enrollment.isBound($0, to: enrolled) }
        // The records an earlier check could not ask about, still synced at the generation it read: asked about now, whatever the groups say, and left out of them.
        // Missing, they are of the deletion that was found then, and would pass for a second one, with every photo sent once more.
        let unanswered = unansweredCopies
        let owed = Self.cloudCheckSample(ours, limit: .max).filter { unanswered[$0.id] == ($0.receiptEpoch ?? 0) }, areOwed = Set(owed.map(\.id))
        let bound = ours.filter { !areOwed.contains($0.id) }
        // After a check without an answer, of the records that it could pick from: what was sent since is no proof that the others are there.
        // One record alone could never show a deletion (`cloudCopiesDeleted`), so then of all.
        let before = recordsOfACheckWithoutAnAnswer.map { ids in bound.filter { ids.contains($0.id) } } ?? bound, there = before.count > 1 ? before : bound
        let groups = Self.cloudCheckGroups(there, newest: Self.cloudCheckNewest, spread: Self.cloudCheckSpread)
        let sample = groups.newest + groups.older
        recordsOfACheckWithoutAnAnswer = sample.isEmpty ? nil : Set(Self.cloudCheckSample(there, limit: .max).map(\.id))   // until the answer is there
        guard !(sample.isEmpty && owed.isEmpty) else { return }
        // Each record under every name it can have: evidence 1.0 uploaded is still under 1.0's. With nothing but owed ones there is no group to ask about.
        guard let present = sample.isEmpty ? [] : await cloudPresence(sample.flatMap(CloudExfiltrator.cloudRecordNames(for:))) else { return }
        recordsOfACheckWithoutAnAnswer = nil
        let missing = Self.missingCopies(sample, present: present)
        let found = [groups.newest, groups.older].contains { group in
            Self.cloudCopiesDeleted(sampled: group.count, missing: group.filter { missing.contains($0.id) }.count)
        }
        guard found || !owed.isEmpty else { return }   // no group reads deleted and nothing owed: nothing to say
        let current = await cloudAccountName()
        switch Self.cloudWipeResponse(enrolledAccount: enrolled, currentAccount: current) {
        case .reupload:
            // Only what iCloud no longer has goes up again: the rest asked about too, in batches, or only the records
            // owed; a batch with no answer sends nothing, its records asked about at the next check. The records bound
            // to that account only, never a mirror (`putBack`).
            let sampled = Set(sample.map(\.id))
            let rest = (found ? Self.cloudCheckSample(ours, limit: .max) : owed).filter { !sampled.contains($0.id) }
            var gone = found ? missing : []   // one missing alone is no deletion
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
            // Where a deletion is found, what an event had noted of its photos and clips says nothing of what iCloud has: its record can be there again without them, sent
            // alone since, for a mark or a count, in an earlier run too. So each such event goes up whole, in one change of the log with the records that are gone, before
            // anything is sent: a stop of Malinois leaves either all of it or the deletion to be found again. A photo that is there after all goes up a second time, under
            // its name.
            let again = putBack(ours, lacking: found ? gone.union(withPhotosNoted(ours)) : gone, account: enrolled), recordsGone = again.intersection(gone).count
            if recordsGone > 0 {
                cloudReuploadCount = recordsGone
                refreshCloudReuploadNotice()
                // On the record too, for Home's line goes at the next ARM.
                logStateChange(.news(.copiesMissing(recordsGone, backupOn: settings.cloudBackup)))
                Log.engine.warning("Cloud copies missing (\(gone.count, privacy: .public) of \(sample.count + rest.count, privacy: .public)); requeued \(recordsGone, privacy: .public)")
            } else if found {
                // Each sent again meanwhile by another recovery: nothing to say, as no notice ever said "0 of them". Nor of one that lacked its photos alone.
                Log.engine.info("Cloud copies missing (\(gone.count, privacy: .public)); none requeued")
            }
            if !again.isEmpty { sweepAfterTheRunningOne() }   // a sweep running now chose its records before these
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

    /// Puts those of `asked` that iCloud lacks back to wait, their receipts void, and says which. Also one that waits already, or has come to since iCloud was asked, for a
    /// mark or a count: with its old receipts it would go up without its photo, and read as synced. Only while it is at the receipts' generation that `asked` has, so that a
    /// recovery already under way isn't voided again.
    private func putBack(_ asked: [Event], lacking: Set<UUID>, account: String) -> Set<UUID> {
        let generation = Dictionary(asked.filter { lacking.contains($0.id) }.map { ($0.id, $0.receiptEpoch ?? 0) }, uniquingKeysWith: { first, _ in first })
        var again: Set<UUID> = []
        eventStore.requeueForReupload { event in
            guard cloud.enrollment.isBound(event, to: account), generation[event.id] == event.receiptEpoch ?? 0 else { return false }
            again.insert(event.id)
            return true
        }
        return again
    }

    /// The events of `events`, this phone's own, that have photos or clips noted as landed in iCloud. Not one that the clean-up's period is past: its photos may be gone on
    /// purpose.
    private func withPhotosNoted(_ events: [Event]) -> Set<UUID> {
        let cleanedUp = MonitoringEngine.recordedProtection()?.cloudRetention?.autoMonths.map { CloudExfiltrator.purgeCutoff(monthsOld: $0, now: Date()) }
        return Set(events.filter { event in
            !event.isMirrored && event.keptLocal != true && event.uploadedMedia?.isEmpty == false && cleanedUp.map { event.startDate > $0 } ?? true
        }.map(\.id))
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

    /// A check ended: where others were asked for while it ran, one runs now for them all.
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
    /// longer asks. Nothing when the check queued nothing.
    func refreshCloudReuploadNotice() {
        guard let count = cloudReuploadCount else { return }
        cloudResetNotice = Self.cloudReuploadNotice(requeued: count, backupOn: settings.cloudBackup)
    }

    /// A locally discarded capture with no current receipt, or the file of one of its two cameras with none, is marked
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
    /// whose check met a transient failure comes back for them, as for a record still to upload.
    var discardChecksOwed: Int {
        guard let account = cloud.enrollment.enrolledAccount else { return 0 }
        return eventStore.capturesAwaitingDiscardCheck.filter { cloud.enrollment.isBound($0, to: account) }.count
    }

    /// Whether a capture the byte limit discards needs iCloud asked, of the files with no record that they landed, before one is marked
    /// lost: not one that can never have gone up, marked to stay on this phone (recorded while
    /// iCloud backup was off, or while the switch could not be read: ADR 0097) or tied to no account (the binding every
    /// upload needs); those are marked at once. A record the restore's rebuild tied
    /// to no account is not one of those: its upload history is unknown, and its check is owed.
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

    /// The same under a lease the caller holds (the sweep pass's).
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
