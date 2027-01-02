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

    @ObservedObject private var enrollment = CloudEnrollment.shared
    @State private var isRetrying = false
    /// This visit's reads of iCloud under way, the opening one and a pull-down's or Retry's beside it, how many have begun, and whether the last to begin
    /// of those that have ended ran to its end, with its number.
    @State private var readsUnderWay = 0
    @State private var readsBegun = 0
    @State private var readThatDecides = 0
    @State private var readInThisVisit = false
    /// The list itself is on the screen, and no event or set-aside log over it. A number, since an empty log that fills has a new list before the old one goes.
    @State private var listsOnScreen = 0
    /// The held-event keys the last Hide covered, read once per visit.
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

    /// Pure (unit-tested): whether the held-events banner shows. Hidden only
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

    /// Pure (unit-tested): the banner's spinner shows for this screen's own request OR
    /// for a sweep anyone else started. The engine turns a second caller away at once while a
    /// sweep runs, so the screen's own flag alone dropped the spinner mid-sync.
    nonisolated static func bannerShowsSpinner(viewRetrying: Bool, sweepActive: Bool) -> Bool {
        viewRetrying || sweepActive
    }

    /// Pure (unit-tested): the banner's first line: how many entries wait, or, for an account that can't take them,
    /// its state in the words of Home's row, each of which names iCloud.
    nonisolated static func bannerLine(count: Int, account: CloudExfiltrator.AccountState) -> String {
        account.isReady ? "\(count) \(count == 1 ? "entry" : "entries") not yet synced to iCloud" : account.displayName
    }

    /// Pure (unit-tested): the banner's second line. iCloud being unavailable is the
    /// bigger news and keeps its instruction; otherwise, while the sweep waits out a throttle
    /// or an outage between passes, the banner says so — the count has stopped moving, and
    /// without a reason that reads as stuck.
    /// Since 1.16: the owner is asked to sign in only with no account, not when iCloud is restricted (an
    /// account can be signed in and restricted), needs attention, is still being checked or answered inconclusively. Since 1.17 it names
    /// iOS's switch for Malinois too, for which iOS gives the same answer.
    nonisolated static func bannerCaption(account: CloudExfiltrator.AccountState, sweepWaiting: Bool) -> String? {
        if account == .noAccount { return "In iOS Settings, sign in to iCloud or switch it on for Malinois, then tap Retry." }
        if sweepWaiting { return "Uploads are paused for a moment. The rest will continue automatically." }
        return nil
    }

    var body: some View {
        let summary = Self.syncSummary(events: eventStore.events, enrollment: enrollment)
        // What Deletes of set-aside logs left to tell: above the entries, each until the owner
        // dismisses it, and shown even with nothing else to list.
        let deleteNotices = eventStore.setAsideDeletionsToTell
        // With a record that this version can't read "Nothing" isn't known either: what the log says since then is of this device alone.
        let iCloudIsRead = readInThisVisit && engine.lastCloudPull?.unreadable ?? 0 == 0
        // How the last pull from iCloud went, above those: a list the owner
        // can pull down to try again, even with nothing else to list. While the start's read runs an earlier one's word stands back, but not this visit's own.
        let pullNotices = engine.cloudRestoreInProgress && !readInThisVisit ? [] : engine.lastCloudPull?.logLines ?? []
        // A log that could be neither read nor set aside, or one set aside that the list below can't show, in Home's words.
        let unreadableNotices = (eventStore.loadFailed ? [HomeView.logUnreadableNotice] : [])
            + (eventStore.setAsideNotListed ? [HomeView.setAsideNotListedNotice] : [])
            + (eventStore.journalNotReadInFull || eventStore.openings.visit?.journalIsDamaged == true ? [HomeView.journalNotReadInFullNotice] : [])
        // The line on this visit's read has its place for the whole visit, once an account was verified here.
        let readsICloud = cloud.enrollment.enrolledAccount != nil
        return Group {
            if eventStore.events.isEmpty && eventStore.setAsideLogs.isEmpty && deleteNotices.isEmpty && pullNotices.isEmpty
                && unreadableNotices.isEmpty {
                // Still a list the owner can pull down. On an installation verified before, until this visit's
                // read of iCloud has run to its end, it says that, in place of an all-clear that nothing confirmed; on
                // one never verified, how to see iCloud's events here; and where iCloud can't be read at all, that it
                // can't. A reinstall whose entry is not written yet comes first.
                let empty = Self.emptyWords(
                    reinstallOwed: engine.owesReinstallRecord,
                    unread: Self.iCloudLogUnread(grantStands: cloud.enrollment.grantStands,
                                                 signedOut: cloud.accountState.isDefinitiveAbsence, readInThisVisit: readInThisVisit),
                    neverVerified: cloud.enrollment.noAccountEverGranted,
                    readInThisVisit: readInThisVisit)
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
                            EventLogHeader(store: eventStore, iCloud: iCloudIsRead ? .finished : .notFinished)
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
                    // Each set-aside log at the top, read only on its own screen; the fresh log may be empty.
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
                        if summary.retryableCount > 0 { syncBanner(count: summary.retryableCount) }
                        if Self.heldBannerVisible(heldKeys: summary.heldKeys, dismissedKeys: hiddenHeldKeys) {
                            heldBanner(summary)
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
        .onAppear { listsOnScreen += 1 }
        .onDisappear { listsOnScreen -= 1 }
        .onAnyTouch { if listsOnScreen > 0 { eventStore.markSeenByATouch() } }
        .navigationTitle("Event Log")
        .navigationBarTitleDisplayMode(.inline)
        // Opportunistically re-sync anything stuck when the log opens.
        // The opening read, on the screen's own task: the Event Log closing cancels it.
        .task { await readICloud() }
        // What this visit has read goes with the account's verification, and counts again only after its next own read.
        .onReceive(engine.$lastCloudPull) { if $0 == nil { readInThisVisit = false } }
        // Home's authenticated navigation binding marks records seen before the log
        // opens, and a touch of the list those that came since. Appearance callbacks can run later than the return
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

    /// The Event Log could not be read, as Home says it in red, or its journal not in full, in orange as there.
    private func unreadableNoticeRow(_ line: String) -> some View {
        Label(line, systemImage: "externaldrive.badge.exclamationmark")
            .font(.caption)
            .foregroundStyle(line == HomeView.journalNotReadInFullNotice ? .orange : .red)
            .reportedOnScreen(line)
            .listRowSeparator(.hidden)
    }

    /// The opening read, or a pull-down's or Retry's: each is counted while it runs. One that did not run to its end, as offline, takes back what an earlier one of
    /// this visit had confirmed; not one that was only cancelled, nor one that began before another that has ended already.
    private func readICloud() async {
        readsUnderWay += 1
        readsBegun += 1
        let number = readsBegun
        let ranToItsEnd = await engine.readForTheOpenEventLog()
        if number > readThatDecides, ranToItsEnd || !Task.isCancelled { (readThatDecides, readInThisVisit) = (number, ranToItsEnd) }
        readsUnderWay -= 1
    }

    /// What a Delete of a set-aside log left to tell: that its photos and clips may still be on the
    /// phone, or that nothing was deleted. Delete's screen leaves for this one, so it is said here, and it stays until
    /// the owner presses OK: leaving the Event Log does not dismiss it, so however the screens close it is not lost.
    /// One line of how the last pull from iCloud went.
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

    /// The pull-down and Retry: the busy flag covers these two only, so one runs beside an opening read
    /// under way; push what's pending, then pull as much as the log can hold (the restore path after a reinstall).
    private func retry() async {
        guard !isRetrying else { return }
        isRetrying = true
        await readICloud()
        isRetrying = false
    }

    /// What `checkingLine` tells a test once no read runs, never drawn.
    static let readEnded = "Event Log: no read of iCloud runs"

    /// Whether the empty Event Log says its iCloud log has not been read: on an installation verified before
    /// (`CloudEnrollment.grantStands`), whether or not iCloud has named its account again since the launch, and no read run to its
    /// end in this visit, offline among the reasons. Up to 1.16 only while a restore was owed, with a verification of this launch, and
    /// a read since the launch counted, so an empty log said "No tamper events have been recorded." while it looked, and offline.
    /// Not with another account named, or signed out, where a
    /// pull-down can't read: the empty log says that instead (`emptyWords`).
    nonisolated static func iCloudLogUnread(grantStands: Bool, signedOut: Bool, readInThisVisit: Bool) -> Bool {
        grantStands && !signedOut && !readInThisVisit
    }

    /// Pure (unit-tested): the empty Event Log's words; while its iCloud log is unread, words that say so. On
    /// a device never verified for iCloud (`neverVerified`), which can show another device's alert and cannot read
    /// the event behind it: how to see it, not an all-clear.
    /// Before either, while a reinstall's entry is owed (`reinstallOwed`), that entry's own words: the log is empty because the
    /// earlier one was deleted. And what is left without a read that ran to its end in this
    /// visit (`readInThisVisit`) can't read iCloud at all: signed out, restricted, another account
    /// named, or a verification record that is damaged. No all-clear there either.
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
/// Above every notice: what was lost stands before what is late.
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
    /// Where the row's summary is laid out, for a test of its drawn height; nothing shown.
    static let summaryFrame = "Event row: its summary"
    let event: Event
    /// A record read from a set-aside log: it never uploads, so its badge says where it was when the log was
    /// set aside, and it has no hold note.
    var setAside = false
    /// A set-aside record the event log also has: no iCloud badge, since the event log's row for it
    /// has the one that is true now. Only the set-aside log's screen sets it.
    var alsoInLog = false
    /// Not seen before this visit of the Event Log, which says so.
    var isNew = false
    static let newWord = "New"
    /// Beside "Right PIN entered": the PIN's, and no person, since nobody knows who typed it (ADR 0133).
    static let rightPINSymbol = "key.fill"
    @ObservedObject private var enrollment = CloudEnrollment.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Why this record's upload is held; none for a set-aside record.
    private var holdReason: CloudEnrollment.UploadHoldReason? {
        guard !setAside else { return nil }
        return enrollment.uploadHoldReason(for: event)
    }

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 4) {
                Text(event.startDate, format: .dateTime.month().day().hour().minute().second())
                    .font(.subheadline.weight(.semibold))
                    // A list begins its line between two rows under the first text that it finds, which was another badge's in each.
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                Text(event.sensorSummary)
                    .font(Self.isAlarm(event) ? .caption.weight(.semibold) : .caption)
                    .foregroundStyle(Self.summaryColor(for: event).map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                    // Whole at the largest sizes: "Monitoring armed" and "Monitoring disarmed" were cut to the same word.
                    .lineLimit(typeSize.isAccessibilitySize ? nil : Self.summaryLineLimit(for: event))
                    .reportedFrame(Self.summaryFrame)   // for a test of its drawn height
                BadgeFlow {
                    if isNew {
                        Text(Self.newWord)
                            .bold()
                            .reportedOnScreen(Self.newWord)
                    }
                    if event.ownerAttributed == true {
                        EntryBadge(words: Event.rightPINWords, symbol: Self.rightPINSymbol)
                            .foregroundStyle(.secondary)
                    }
                    // A mirrored copy is a claim about another device, not evidence this
                    // device witnessed — it must never read as first-hand. Only the facts and
                    // thumbnail travel automatically; the full capture can be pulled on demand
                    // from the event's detail view.
                    if let source = event.sourceDevice {
                        EntryBadge(words: source, symbol: "icloud.and.arrow.down")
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
    }

    /// A row the owner must not miss (`RecordRules`). Static so a test can read it.
    static func isAlarm(_ event: Event) -> Bool { RecordRules.isRed(event) }

    /// The summary's color for a row the owner must not miss, red; nil keeps the secondary style.
    static func summaryColor(for event: Event) -> Color? { isAlarm(event) ? .red : nil }

    /// How many lines the summary may take: no limit where the whole sentence counts (`RecordRules`), since three lines cut some at the larger
    /// text sizes; one otherwise.
    static func summaryLineLimit(for event: Event) -> Int? { RecordRules.isShownWhole(event) ? nil : 1 }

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

    /// Icon for an event with no captured image: the list's for a status entry (`StatusKind`), otherwise the "no frame" camera glyph. Static
    /// so a test can read it.
    static func placeholderIcon(for stateChange: String?) -> String {
        stateChange.flatMap(StatusKind.init(_:))?.line.icon ?? StatusKind.noIcon
    }

    @ViewBuilder
    private var syncBadge: some View {
        // Arm/disarm rows carry this badge too. They were exempt until 1.1, on the reasoning
        // that a state record was "a local audit entry, not evidence awaiting upload" — true
        // until Malinois started pushing the audit trail, and misleading ever since. A disarm
        // record that never left the device is the most consequential upload failure the owner
        // can have: the cloud copy is the entire reason that record survives an attacker who
        // deletes the app, and silence about it read as success. Its words and colour are the event's screen's too
        // (`CloudSyncState.badge` and `tint`): a set-aside record's is never green, nor one of which only
        // the record is known to be in iCloud (`Event.onlyItsRecordIsKnownSynced`).
        let held = holdReason != nil || event.staysByItsKind, recordOnly = event.onlyItsRecordIsKnownSynced
        let badge = event.cloudSyncState.badge(held: held, setAside: setAside, recordOnly: recordOnly)
        EntryBadge(words: badge, symbol: "icloud")
            .badgeTint(event.cloudSyncState.tint(held: held, setAside: setAside, recordOnly: recordOnly))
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
    /// value, so a test reads the colour each screen gives and not only the rule.
    func badgeTint(_ tint: CloudSyncState.BadgeTint) -> some View {
        foregroundStyle(tint.color).reportedFact(tint.reported)
    }
}
