//
//  EventLogView.swift
//  Malinois
//
//  PIN-gated list of tamper events with per-event exfiltration status.
//

import SwiftUI

struct EventLogView: View {
    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var cloud: CloudExfiltrator
    @EnvironmentObject private var entitlements: ProEntitlements

    @ObservedObject private var enrollment = CloudEnrollment.shared
    @State private var isRetrying = false
    /// This visit's reads of iCloud under way, the opening one and a pull-down's or Retry's beside it, and whether one has run to
    /// its end (full-22, field-26; BACKLOG 290, the second round).
    @State private var readsUnderWay = 0
    @State private var readInThisVisit = false
    /// The held-event keys the last Hide covered (owner, 2026-10-11), read once per visit.
    @State private var hiddenHeldKeys = EventLogView.dismissedHeldKeys()

    private var unsyncedCount: Int { EventStore.unsyncedCount(in: eventStore.events) }

    struct SyncSummary {
        var retryableCount = 0
        var heldCount = 0
        var reasons: [CloudEnrollment.UploadHoldReason] = []
        /// One `heldBannerKey` per held event: what the held banner's Hide covers.
        var heldKeys: Set<String> = []
    }

    /// Shares the banner's eligibility/counting rules with regression tests.
    static func syncSummary(events: [Event], enrollment: CloudEnrollment) -> SyncSummary {
        var summary = SyncSummary()
        for event in events where !event.isMirrored && event.cloudSyncState != .synced && !event.staysByItsKind {
            if let reason = enrollment.uploadHoldReason(for: event) {
                summary.heldCount += 1
                summary.heldKeys.insert(heldBannerKey(eventID: event.id, reason: reason))
                if !summary.reasons.contains(reason) { summary.reasons.append(reason) }
            } else {
                summary.retryableCount += 1
            }
        }
        return summary
    }

    /// What the held banner's Hide remembers for one held event: its ID and why it is held, so
    /// the same event held for a different reason counts as new.
    static func heldBannerKey(eventID: UUID, reason: CloudEnrollment.UploadHoldReason) -> String {
        "\(eventID.uuidString)|\(reason.rawValue)"
    }

    /// Pure (unit-tested; owner, 2026-10-11): whether the held-events banner shows. Hidden only
    /// while every event held now, with its current reason, was covered by the last Hide: a newly
    /// held event or a changed reason brings it back, and events leaving the held set do not.
    /// Hide changes only the banner; each event's badge and explanation stay.
    nonisolated static func heldBannerVisible(heldKeys: Set<String>, dismissedKeys: Set<String>) -> Bool {
        !heldKeys.isEmpty && !heldKeys.isSubset(of: dismissedKeys)
    }

    /// Where the held banner's Hide is remembered: this device's defaults, never iCloud.
    nonisolated static let heldBannerDismissedKey = "com.malinois.eventLog.heldBannerDismissed"

    /// The held-event keys covered by the last Hide; empty if Hide was never tapped.
    nonisolated static func dismissedHeldKeys(in defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: heldBannerDismissedKey) ?? [])
    }

    /// Records a Hide for exactly these held-event keys, replacing the previous one, so what is
    /// stored never outgrows the held set it covers.
    nonisolated static func rememberHeldBannerDismissal(_ keys: Set<String>, in defaults: UserDefaults = .standard) {
        defaults.set(keys.sorted(), forKey: heldBannerDismissedKey)
    }

    /// Pure (unit-tested; item 79): the banner's spinner shows for this screen's own request OR
    /// for a sweep anyone else started. The engine turns a second caller away at once while a
    /// sweep runs, so the screen's own flag alone dropped the spinner mid-sync.
    nonisolated static func bannerShowsSpinner(viewRetrying: Bool, sweepActive: Bool) -> Bool {
        viewRetrying || sweepActive
    }

    /// Pure (unit-tested): the banner's first line: how many events wait, or, for an account that can't take them,
    /// its state in the words of Home's row, each of which names iCloud.
    nonisolated static func bannerLine(count: Int, account: CloudExfiltrator.AccountState) -> String {
        account.isReady ? "\(count) event(s) not yet synced to iCloud" : account.displayName
    }

    /// Pure (unit-tested; item 79): the banner's second line. iCloud being unavailable is the
    /// bigger news and keeps its instruction; otherwise, while the sweep waits out a throttle
    /// or an outage between passes, the banner says so — the count has stopped moving, and
    /// without a reason that reads as stuck.
    /// Since 1.16 (feature 1): the owner is asked to sign in only with no account, not when iCloud is restricted (an
    /// account can be signed in and restricted), needs attention, is still being checked or answered inconclusively. Since 1.17 it names
    /// iOS's switch for Malinois too, for which iOS gives the same answer.
    nonisolated static func bannerCaption(account: CloudExfiltrator.AccountState, sweepWaiting: Bool) -> String? {
        if account == .noAccount { return "In iOS Settings, sign in to iCloud or switch it on for Malinois, then tap Retry." }
        if sweepWaiting { return "Uploads are paused for a moment. The rest will continue automatically." }
        return nil
    }

    var body: some View {
        let summary = Self.syncSummary(events: eventStore.events, enrollment: enrollment)
        // What Deletes of set-aside logs left to tell (item 227's DS-5): above the entries, each until the owner
        // dismisses it, and shown even with nothing else to list.
        let deleteNotices = eventStore.setAsideDeletionsToTell
        // How the last pull from iCloud went (item 227's Codex-1; the owner's W7 and W8), above those: a list the owner
        // can pull down to try again, even with nothing else to list.
        let pullNotices = engine.cloudRestoreInProgress ? [] : engine.lastCloudPull?.logLines ?? []
        // A log that could be neither read nor set aside, or one set aside that the list below can't show, in Home's words
        // (full-194; BACKLOG 290, the second round).
        let unreadableNotices = (eventStore.loadFailed ? [HomeView.logUnreadableNotice] : [])
            + (eventStore.setAsideNotListed ? [HomeView.setAsideNotListedNotice] : [])
        // The line on this visit's read has its place for the whole visit, on Pro once an account was verified here.
        let readsICloud = entitlements.proActive && cloud.enrollment.enrolledAccount != nil
        return Group {
            if eventStore.events.isEmpty && eventStore.setAsideLogs.isEmpty && deleteNotices.isEmpty && pullNotices.isEmpty
                && unreadableNotices.isEmpty {
                // Still a list the owner can pull down, and, on a Pro installation verified before, until this visit's
                // read of iCloud has run to its end, the owner's approved words (Q7) over an all-clear nothing confirmed; on
                // one never verified, how to see iCloud's events here (1.17's S1), and where iCloud can't be read at all, that. A
                // reinstall whose entry is not written yet comes first (BACKLOG 290).
                let empty = Self.emptyWords(
                    reinstallOwed: engine.owesReinstallRecord,
                    unread: Self.iCloudLogUnread(pro: entitlements.proActive, grantStands: cloud.enrollment.grantStands,
                                                 signedOut: cloud.accountState.isDefinitiveAbsence, readInThisVisit: readInThisVisit),
                    neverVerified: entitlements.proActive && cloud.enrollment.noAccountEverGranted,
                    readInThisVisit: readInThisVisit || !entitlements.proActive)
                List {
                    if readsICloud { checkingRow }
                    ContentUnavailableView(empty.title, systemImage: "list.bullet.rectangle", description: Text(empty.detail))
                        .reportedOnScreen(empty.title)
                        .reportedOnScreen(empty.detail)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .refreshable { await retry() }
            } else {
                List {
                    if eventStore.events.isEmpty {
                        if EventLogReinstallLine.shows(owed: engine.owesReinstallRecord, over: eventStore.events) { EventLogReinstallLine() }
                        if readsICloud { checkingRow }
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            EventLogHeader(store: eventStore, iCloud: !entitlements.proActive ? .none : readInThisVisit ? .finished : .notFinished)
                            if readsICloud { checkingLine }   // in the header's row: a row of its own left an empty band above the first entry
                        }
                        .listRowSeparator(.hidden)
                        if EventLogReinstallLine.shows(owed: engine.owesReinstallRecord, over: eventStore.events) { EventLogReinstallLine() }
                    }
                    MainActorForEach(unreadableNotices, id: \.self) { line in unreadableNoticeRow(line) }
                    MainActorForEach(pullNotices, id: \.self) { line in pullNoticeRow(line) }
                    MainActorForEach(deleteNotices, id: \.self) { outcome in
                        if let notice = SetAsideLogWords.deleteNotice(for: outcome) { deleteNoticeRow(notice, of: outcome) }
                    }
                    // Each set-aside log at the top (item 122), read only on its own screen; the fresh log may be empty.
                    if !eventStore.setAsideLogs.isEmpty {
                        Section {
                            MainActorForEach(eventStore.setAsideLogs) { setAside in
                                NavigationLink {
                                    SetAsideLogView(log: setAside)
                                } label: {
                                    SetAsideLogRow(log: setAside)
                                }
                            }
                        }
                    }
                    if unsyncedCount > 0 {
                        // On the free tier these events never sync (cloud backup is Pro), so
                        // don't promise a sync or offer a no-op Retry — say plainly they were
                        // not uploaded (P-05; item 168's deepseek-2).
                        if entitlements.proActive {
                            if summary.retryableCount > 0 { syncBanner(count: summary.retryableCount) }
                            if Self.heldBannerVisible(heldKeys: summary.heldKeys, dismissedKeys: hiddenHeldKeys) {
                                heldBanner(summary)
                            }
                        } else {
                            freeTierBanner
                        }
                    }
                    MainActorForEach(eventStore.events) { event in
                        NavigationLink {
                            EventDetailView(event: event)
                        } label: {
                            EventRow(event: event, isNew: eventStore.isNew(event))
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable { await retry() }
            }
        }
        .navigationTitle("Event Log")
        .navigationBarTitleDisplayMode(.inline)
        // Opportunistically re-sync anything stuck when the log opens.
        // The opening read, on the screen's own task: the Event Log closing cancels it (1.16's feature 1).
        .task { await readICloud() }
        // Home's authenticated navigation binding marks records seen before each
        // open/close transition. Appearance callbacks can run later than the return
        // to Home; a late callback must not clear records received after the visit.
    }

    /// This visit's read of iCloud, while it runs, in Home's words. Its room stays when it has ended, blank, so that no row moves
    /// under a finger.
    private var checkingRow: some View { checkingLine.listRowSeparator(.hidden) }

    private var checkingLine: some View {
        let words = MonitoringCloudCoordinator.LaunchPullKind.checking.homeLabel
        let reading = readsUnderWay > 0
        return Label(words, systemImage: "icloud.and.arrow.down")
            .font(.caption)
            .foregroundStyle(.secondary)
            .opacity(reading ? 1 : 0)
            .accessibilityHidden(!reading)
            .reportedFact(reading ? words : Self.readEnded)
    }

    /// The Event Log could not be read, as Home says it in red.
    private func unreadableNoticeRow(_ line: String) -> some View {
        Label(line, systemImage: "externaldrive.badge.exclamationmark")
            .font(.caption)
            .foregroundStyle(.red)
            .reportedOnScreen(line)
            .listRowSeparator(.hidden)
    }

    /// The opening read, or a pull-down's or Retry's: each is counted while it runs, and one that ran to its end is this visit's.
    private func readICloud() async {
        readsUnderWay += 1
        if await engine.readForTheOpenEventLog() { readInThisVisit = true }
        readsUnderWay -= 1
    }

    /// What a Delete of a set-aside log left to tell (item 227's DS-5): that its photos and clips may still be on the
    /// phone, or that nothing was deleted. Delete's screen leaves for this one, so it is said here, and it stays until
    /// the owner presses OK: leaving the Event Log does not dismiss it, so however the screens close it is not lost.
    /// One line of how the last pull from iCloud went (item 227's Codex-1).
    private func pullNoticeRow(_ line: String) -> some View {
        Label(line, systemImage: "icloud.slash")
            .font(.caption)
            .foregroundStyle(.orange)
            .reportedOnScreen(line)
            .listRowSeparator(.hidden)
    }

    private func deleteNoticeRow(_ notice: SetAsideLogWords.DeleteNotice, of outcome: SetAsideLogDeletion) -> some View {
        let dismissed: @MainActor () -> Void = { eventStore.setAsideDeletionWasTold(outcome) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label(notice.title, systemImage: "exclamationmark.triangle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .reportedOnScreen(notice.title)
                Spacer()
                Button(SetAsideLogWords.deleteNoticeButton, action: dismissed)
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .reportedAction(SetAsideLogWords.deleteNoticeButton + ": " + notice.title, dismissed)
            }
            Text(notice.message)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .reportedOnScreen(notice.message)
        }
        .listRowSeparator(.hidden)
    }

    /// Offers Retry only for eligible local uploads; held evidence has a separate explanation.
    private func syncBanner(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(cloud.accountState.isReady ? .orange : .red).frame(width: 8, height: 8)
                Text(Self.bannerLine(count: count, account: cloud.accountState))
                    .font(.caption)
                    .reportedOnScreen(Self.bannerLine(count: count, account: cloud.accountState))
                Spacer()
                if Self.bannerShowsSpinner(viewRetrying: isRetrying, sweepActive: engine.pendingSweepActive) {
                    ProgressView()
                } else {
                    Button("Retry") { Task { await retry() } }
                        .font(.caption.weight(.semibold))
                }
            }
            if let caption = Self.bannerCaption(account: cloud.accountState, sweepWaiting: engine.pendingSweepWaiting) {
                Text(caption)
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .listRowSeparator(.hidden)
    }

    /// Held evidence is retained, not queued for Retry. Details distinguish account holds
    /// from enrollment/storage problems without exposing account identifiers. Hide covers the
    /// events held now (`heldBannerVisible`); each event keeps its own badge and explanation.
    private func heldBanner(_ summary: SyncSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label("\(summary.heldCount) event(s) kept on this device", systemImage: "internaldrive")
                    .font(.caption)
                Spacer()
                Button("Hide") {
                    Self.rememberHeldBannerDismissal(summary.heldKeys)
                    hiddenHeldKeys = summary.heldKeys
                }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            ForEach(summary.reasons, id: \.self) { @Sendable reason in
                Text(reason.explanation).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .listRowSeparator(.hidden)
    }

    /// Free-tier variant of the sync banner: cloud backup is Pro, so Malinois uploads none of these
    /// events. No Retry (it would no-op behind the `proActive` guard) — just the honest state.
    private var freeTierBanner: some View {
        let text = Self.freeTierBannerText(count: unsyncedCount)
        return HStack(spacing: 6) {
            Circle().fill(.secondary).frame(width: 8, height: 8)
            Text(text)
                .font(.caption)
                .reportedOnScreen(text)   // read as shown by item 168's tests
            Spacer()
        }
        .listRowSeparator(.hidden)
    }

    /// The free-tier banner's words for `count` events: not uploaded, rather than "stay on this device", which the
    /// iPhone's own backups can make untrue (item 168's deepseek-2).
    static func freeTierBannerText(count: Int) -> String {
        "iCloud backup is Pro - \(count) event(s) not uploaded"
    }

    /// The pull-down and Retry (1.16's feature 1): the busy flag covers these two only, so one runs beside an opening read
    /// under way; push what's pending, then pull as much as the log can hold (the restore path after a reinstall).
    private func retry() async {
        guard !isRetrying else { return }
        isRetrying = true
        await readICloud()
        isRetrying = false
    }

    /// What `checkingLine` tells a test once no read runs, never drawn.
    static let readEnded = "Event Log: no read of iCloud runs"

    /// Whether the empty Event Log says its iCloud log has not been read (Q7): on Pro, on an installation verified before
    /// (`CloudEnrollment.grantStands`), whether or not iCloud has named its account again since the launch, and no read run to its
    /// end in this visit, offline among the reasons. Up to 1.16 only while a restore was owed, with a verification of this launch, and
    /// a read since the launch counted, so an empty log said "No tamper events have been recorded." while it looked, and offline
    /// (full-22; the owner, 2026-12-22, in place of the design's limit 8). Not with another account named, or signed out, where a
    /// pull-down can't read (s2, g3; the owner's ruling (b), simplify): the empty log says that instead (`emptyWords`).
    nonisolated static func iCloudLogUnread(pro: Bool, grantStands: Bool, signedOut: Bool, readInThisVisit: Bool) -> Bool {
        pro && grantStands && !signedOut && !readInThisVisit
    }

    /// Pure (unit-tested): the empty Event Log's words; while its iCloud log is unread, the owner's approved words (Q7). On
    /// Pro, on a device never verified for iCloud (`neverVerified`), which can show another device's alert and cannot read
    /// the event behind it: how to see it, not an all-clear (1.16's mythos-3; the owner, 2026-12-21: "approve all ten").
    /// Before either, while a reinstall's entry is owed (`reinstallOwed`), that entry's own words: the log is empty because the
    /// earlier one was deleted (BACKLOG 290; the developer, 2026-12-23). And what is left without a read that ran to its end in this
    /// visit (`readInThisVisit`; true without Pro, where nothing is read) can't read iCloud at all: signed out, restricted, another account
    /// named, or a verification record that is damaged. No all-clear there either (1.17's full review, astra-117-2; the developer, 2026-12-24).
    nonisolated static func emptyWords(reinstallOwed: Bool, unread: Bool, neverVerified: Bool,
                                       readInThisVisit: Bool) -> (title: String, detail: String) {
        let title = "No events on this device yet"
        if reinstallOwed {
            let iCloud = unread || neverVerified ? " " + emptyWords(reinstallOwed: false, unread: unread, neverVerified: neverVerified, readInThisVisit: false).detail : ""
            return (title, Event.reinstalledWords + "." + iCloud)
        }
        if unread { return (title, "Your event log in iCloud hasn't been read yet. Pull down to try again.") }
        if neverVerified {
            return (title, "To see events from your iCloud here, including your other devices', verify iCloud access in Settings.")
        }
        guard readInThisVisit else { return (title, "Malinois can't read your event log in iCloud right now. Check iCloud in Settings.") }
        return ("No events", "No tamper events have been recorded.")
    }
}

/// The line under the header of an Event Log that other entries, or its notices, have filled while a reinstall's own entry is not written yet:
/// the empty log's sentence (`EventLogView.emptyWords`), without which the earlier events would be gone and nothing would say why.
/// Above every notice: what was lost stands before what is late (BACKLOG 290; the developer, 2026-12-23).
struct EventLogReinstallLine: View {
    private let words = Event.reinstalledWords + "."

    /// Pure: never beside the entry itself, should Malinois have stopped between writing it and noting it. Another device's
    /// entry, or one that came back from iCloud, is a copy and tells of another log.
    static func shows(owed: Bool, over events: [Event]) -> Bool {
        owed && !events.contains { $0.stateChange == "reinstalled" && !$0.isMirrored }
    }

    var body: some View {
        Label(words, systemImage: EventRow.placeholderIcon(for: "reinstalled"))
            .font(.caption)
            .foregroundStyle(.orange)
            .read(as: words)
            .reportedOnScreen(words)
            .listRowSeparator(.hidden)
    }
}

struct EventRow: View {
    /// Where the row's summary is laid out, for a test of its drawn height; nothing shown (gpt6.3-astra-f5e9).
    static let summaryFrame = "Event row: its summary"
    let event: Event
    /// A record read from a set-aside log (item 213): it never uploads, so its badge says where it was when the log was
    /// set aside, and it has no hold note.
    var setAside = false
    /// A set-aside record the event log also has (item 214's fable-4): no iCloud badge, since the event log's row for it
    /// has the one that is true now. Only the set-aside log's screen sets it.
    var alsoInLog = false
    /// Not seen before this visit of the Event Log, which says so (BACKLOG 290's number 19; the owner's word, 2026-12-22).
    var isNew = false
    static let newWord = "New"
    /// The mark of the owner's own handling: recorded while the phone was being disarmed, and the right PIN followed.
    static let ownerWord = "You (disarm)"
    @ObservedObject private var enrollment = CloudEnrollment.shared
    @EnvironmentObject private var entitlements: ProEntitlements

    /// Why this record's upload is held, on Pro; none for a set-aside record (item 213).
    private var holdReason: CloudEnrollment.UploadHoldReason? {
        guard !setAside, entitlements.proActive else { return nil }
        return enrollment.uploadHoldReason(for: event)
    }

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 4) {
                Text(event.startDate, format: .dateTime.month().day().hour().minute().second())
                    .font(.subheadline.weight(.semibold))
                Text(event.sensorSummary)
                    .font(Self.isAlarm(event) ? .caption.weight(.semibold) : .caption)
                    .foregroundStyle(Self.summaryColor(for: event).map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                    .lineLimit(Self.summaryLineLimit(for: event))
                    .reportedFrame(Self.summaryFrame)   // for a test of its drawn height (gpt6.3-astra-f5e9)
                HStack(spacing: 6) {
                    if isNew {
                        Text(Self.newWord)
                            .bold()
                            .reportedOnScreen(Self.newWord)
                    }
                    if event.ownerAttributed == true {
                        Label(Self.ownerWord, systemImage: "person.fill.checkmark")
                            .foregroundStyle(.secondary)
                            .reportedOnScreen(Self.ownerWord)
                    }
                    // A mirrored copy is a claim about another device, not evidence this
                    // device witnessed — it must never read as first-hand. Only the facts and
                    // thumbnail travel automatically; the full capture can be pulled on demand
                    // from the event's detail view (34.B1).
                    if let source = event.sourceDevice {
                        Label(source, systemImage: "icloud.and.arrow.down")
                            .foregroundStyle(.blue)
                    }
                    if !event.durationSummary.isEmpty {
                        Text(event.durationSummary)
                    }
                    if CloudSyncState.showsBadge(setAside: setAside, alsoInLog: alsoInLog) {
                        syncBadge
                    }
                }
                .font(.caption2)
                if holdReason != nil {
                    Text("Kept on this device · Open for details")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
        // Events captured while you were disarming are your own handling — de-emphasize
        // them so they don't read as tampers.
        .opacity(event.ownerAttributed == true ? 0.5 : 1)
    }

    /// A row the owner must not miss: the evidence signer's lines, signed records gone from the log other than by its
    /// limit (item 182; the owner, 2026-10-31: "could we make those 'no longer in the log' entries red or somehow
    /// otherwise highlight them? Easy to miss as they are") and signatures missing (item 190's A3). Static so a test can
    /// read it.
    static func isAlarm(_ event: Event) -> Bool { Event.isSignerLine(event) }

    /// The summary's color for a row the owner must not miss, red; nil keeps the secondary style.
    static func summaryColor(for event: Event) -> Color? { isAlarm(event) ? .red : nil }

    /// How many lines the summary may take: no limit for a row the owner must not miss, its whole sentence at every text
    /// size (three lines cut it at the larger ones: item 190's claude-1), and none for the entry of a set-aside log's
    /// Delete, whose numbers are at its sentence's end and would be cut off (item 234); one otherwise.
    static func summaryLineLimit(for event: Event) -> Int? {
        if isAlarm(event) { return nil }
        if (event.wrongPINCount ?? 0) > 0 { return nil }   // the PIN tried stands last, after the tripwires (full-105; BACKLOG 290)
        if event.stateChange.flatMap(Event.setAsideDeleted(kind:)) != nil { return nil }   // item 234
        if event.stateChange.flatMap(Event.iCloudMediaPurged(kind:)) != nil { return nil }   // item 235's A10
        if let kind = event.stateChange, Event.iCloudMediaAutoPurged(kind: kind) != nil || kind == Event.sessionRecordsRemovedKind
            || kind == Event.uploadAllowanceReachedKind { return nil }   // ADR 0114's entries, every word shown
        if event.stateChange == "reinstalled" { return nil }   // what was deleted, at its end (BACKLOG 290)
        if event.stateChange == "unsyncedRemoved" { return nil }   // what went, and why, at its end (1.16's mythos-92)
        // Vision's outages and Motion's second entry, whose cause is at the end (1.17, BACKLOG 290).
        if let kind = event.stateChange,
           [Event.motionNotBackKind, Event.visionStoodDownKind, Event.visionInterruptedKind, Event.visionNotStartedKind,
            Event.visionCaptureStuckKind].contains(kind) { return nil }
        // A stop's times end its sentence (ADR 0100); what a departure before it was armed means ends that one's (BACKLOG 290).
        if Event.isStopRecordWithItsTimes(event)
            || event.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue { return nil }
        if event.motionBarRaised || event.motionWasUnread { return nil }   // W7, every word shown (BACKLOG 265's group 6, part 2 (c)); 290
        // The entries that say later ones are not recorded, every word shown (BACKLOG 276's mythos-13), and another screen's two,
        // with a length or a number inside their sentences; what "stays disarmed" and Guided Access's end while arming mean ends theirs
        // (BACKLOG 290).
        if let kind = event.stateChange,
           [Event.signalLossCappedKind, Event.networkLossesCappedKind, Event.lapsesCappedKind, Event.countdownLapsesCappedKind, Event.coversCappedKind,
            Event.coveredKind, Event.stayedDisarmedKind, Event.guidedAccessEndedWhileArmingKind].contains(kind) { return nil }
        if Event.isSirenNotSounded(event.stateChange) { return nil }   // every word shown (BACKLOG 276's mythos-14, f5w5)
        if event.stateChange == Event.unlockEnrollmentChangedKind { return nil }   // its reason ends its sentence (item 278)
        // What it means ends it (BACKLOG 290).
        if event.stateChange.flatMap(Event.LogNews.init(kind:)) != nil || event.staysByItsKind { return nil }
        return 1
    }

    private var isVideo: Bool { event.mediaFilename?.lowercased().hasSuffix(".mov") ?? false }

    @ViewBuilder
    private var thumbnail: some View {
        if let data = event.thumbnailData,
           let ui = BoundedImageDecoder.image(from: data, maxPixelSize: BoundedImageDecoder.thumbnailDisplayPixels,
                                              maxSourcePixels: BoundedImageDecoder.maxThumbnailSourcePixels) {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    if isVideo {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(.white)
                            .shadow(radius: 2)
                    }
                }
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(Self.isAlarm(event) ? Color.red.opacity(0.15) : Color.secondary.opacity(0.15))
                .frame(width: 52, height: 52)
                .overlay(Image(systemName: Self.placeholderIcon(for: event.stateChange))
                    .foregroundStyle(Self.summaryColor(for: event).map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary)))
        }
    }

    /// Icon for an event with no captured image — a lock for a monitoring state change,
    /// otherwise the "no frame" camera glyph. Static so a test can read it (item 144 (g)).
    static func placeholderIcon(for stateChange: String?) -> String {
        switch stateChange {
        case "armed":    return "lock.fill"
        case "disarmed": return "lock.open.fill"
        case "gaLifted": return "lock.slash"
        case "armingCancelled":   return "xmark.shield"
        case "armingInterrupted", Event.stayedDisarmedKind?: return "exclamationmark.shield"
        case "thermalSerious":    return "thermometer.medium"   // item 38
        case "thermalCritical":   return "thermometer.high"
        case "soundUnavailable":  return "mic.slash"   // item 105, F-09
        case "soundRestored":     return "mic"
        case "motionStalled", Event.motionNotBackKind: return SensorType.motion.iconName   // item 144 (g); BACKLOG 290
        case "reinstalled":       return "arrow.down.app"   // item 148's 5
        case "pinChanged":        return "key.fill"   // item 153's MAL-03
        case "guidedAccessEnded", Event.guidedAccessEndedWhileArmingKind?:
            return "lock.trianglebadge.exclamationmark"   // item 153's MAL-05
        case "unsyncedRemoved":   return "tray.full"   // item 114
        case "reArmSkipped":      return "exclamationmark.arrow.triangle.2.circlepath"   // item 153's MAL-10, Home's notice's symbol
        case "settingsReset":     return "arrow.counterclockwise"   // codex-10
        case "backupOff":         return "icloud.slash"   // item 115
        case "backupOn":          return "icloud"
        case let kind?:           return familyIcon(for: kind) ?? "camera.metering.none"
        case nil:                 return "camera.metering.none"
        }
    }

    /// The icon for a status kind of a family, whose kinds carry a value or name a pad; nil for a kind of no family.
    /// `placeholderIcon`'s own cases, in their order, apart since 1.15 so that neither function grows past the lint's
    /// complexity limit.
    private static func familyIcon(for kind: String) -> String? {
        if Event.isProtectionChangeKind(kind) { return "slider.horizontal.3" }   // item 91; step 22's seven
        if Event.clockChangeSeconds(kind: kind) != nil { return "clock.badge.exclamationmark" }   // item 113
        if Event.resumedSeconds(kind: kind) != nil { return "eye" }   // item 153's MAL-06
        if kind == Event.coveredKind || kind == Event.coversCappedKind { return "rectangle.on.rectangle" }   // BACKLOG 290
        if [Event.voiceOverOnKind, Event.assistiveTouchOnKind, Event.voiceOverOnWhileArmingKind,
            Event.assistiveTouchOnWhileArmingKind].contains(kind) { return "accessibility" }
        if Event.sirenElsewhereDevice(kind: kind) != nil { return "headphones" }   // 1.8.2's step 26
        if Event.setAsideDeleted(kind: kind) != nil || Event.iCloudMediaPurged(kind: kind) != nil
            || Event.iCloudMediaAutoPurged(kind: kind) != nil {
            return "trash"   // a set-aside log deleted, "Free up iCloud space...", the automatic clean-up (ADR 0114)
        }
        if kind == Event.sessionRecordsRemovedKind { return "tray.full" }   // as the log's other removals (ADR 0114)
        if kind == Event.uploadAllowanceReachedKind { return "exclamationmark.icloud" }   // ADR 0114
        if Event.isSirenNotSounded(kind) { return "speaker.slash" }   // BACKLOG 276's mythos-14, f5w5
        if Event.signedRecordsGone(kind: kind) != nil || kind == Event.signaturesMissingKind {
            return "exclamationmark.triangle.fill"   // items 182 and 190, in red
        }
        if WrongPINPad(kind: kind) != nil { return "exclamationmark.lock" }   // a wrong PIN on a pad (ADR 0109)
        if let news = Event.LogNews(kind: kind) { return news.icon }   // BACKLOG 290
        if kind == Event.storageLowKind { return "internaldrive" }
        return outageIcon(for: kind)
    }

    /// The icon for an outage's opening or end, of a tripwire, of iCloud or of signal losses' records (BACKLOG 265's group
    /// 3, parts 4 to 6); nil for any other kind.
    private static func outageIcon(for kind: String) -> String? {
        switch kind {
        case Event.visionStoodDownKind, Event.visionInterruptedKind, Event.visionNotStartedKind, Event.visionCaptureStuckKind:
            return "eye.slash"
        case Event.iCloudUnreachableKind: return "icloud.slash"
        case Event.signalLossCappedKind: return "antenna.radiowaves.left.and.right.slash"
        case Event.networkLostKind, Event.networkLossesCappedKind: return "wifi.slash"
        default: break
        }
        switch Event.outageEnd(kind: kind)?.end {
        case .motion?: return SensorType.motion.iconName
        case .vision?: return SensorType.vision.iconName
        case .iCloud?: return "icloud"
        case .network?: return "wifi"
        case nil: return nil
        }
    }

    @ViewBuilder
    private var syncBadge: some View {
        // Arm/disarm rows carry this badge too. They were exempt until 1.1, on the reasoning
        // that a state record was "a local audit entry, not evidence awaiting upload" — true
        // until BACKLOG 8 started pushing the audit trail, and misleading ever since. A disarm
        // record that never left the device is the most consequential upload failure the owner
        // can have: the cloud copy is the entire reason that record survives an attacker who
        // deletes the app, and silence about it read as success. Its words and colour are the event's screen's too
        // (`CloudSyncState.badge` and `tint`): a set-aside record's is never green (item 227's DS-2), nor one of which only
        // the record is known to be in iCloud (`Event.onlyItsRecordIsKnownSynced`).
        let held = holdReason != nil || event.staysByItsKind, recordOnly = event.onlyItsRecordIsKnownSynced
        let badge = event.cloudSyncState.badge(held: held, setAside: setAside, recordOnly: recordOnly)
        Label(badge, systemImage: "icloud")
            .badgeTint(event.cloudSyncState.tint(held: held, setAside: setAside, recordOnly: recordOnly))
            .reportedOnScreen(badge)
    }
}

extension CloudSyncState.BadgeTint {
    /// The colour each tint is drawn in, in the Event Log's row and on the event's screen.
    var color: Color {
        switch self {
        case .green:  return .green
        case .orange: return .orange
        case .red:    return .red
        case .grey:   return .secondary
        }
    }

    /// What a badge drawn in this tint tells a test that lays out its screen ("Badge tint: grey").
    var reported: String { "Badge tint: \(self)" }
}

extension View {
    /// Draws an iCloud badge in `tint`'s colour and tells a test that lays out the screen which tint it is, from the one
    /// value, so a test reads the colour each screen gives and not only the rule (gpt6.3-astra's mutation 3 on 1.16's
    /// feature 2).
    func badgeTint(_ tint: CloudSyncState.BadgeTint) -> some View {
        foregroundStyle(tint.color).reportedFact(tint.reported)
    }
}
