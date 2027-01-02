//
//  EventDetailView.swift
//  Malinois
//
//  Full evidence for a single event: the captured still, sensor traces, and the
//  exfiltration status.
//

import SwiftUI
import AVKit

struct EventDetailView: View {
    let event: Event
    /// A record read from a set-aside log: shown as that log has it, read only, with no Share of its own (its
    /// log's screen shares the whole file), no download and nothing asked of iCloud; and nothing said of an upload, since
    /// it never uploads: no hold, no "Last heard from", and its iCloud row says where it was, or, for a record
    /// the event log also has, is not shown.
    var setAside = false
    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var engine: MonitoringEngine
    @Environment(\.evidenceExporter) private var exporter
    @ObservedObject private var enrollment = CloudEnrollment.shared

    /// Why this record's upload is held; none for a set-aside record, which never uploads.
    private var holdReason: CloudEnrollment.UploadHoldReason? {
        guard !setAside else { return nil }
        return enrollment.uploadHoldReason(for: current)
    }

    /// A set-aside record the event log also has: its screen shows no iCloud row, since the event
    /// log's row for it has the one that is true now. Read from the event log as it is, as the set-aside log's mark is.
    private var alsoInLog: Bool { setAside && eventStore.events.contains { $0.id == event.id } }

    /// The sheet Share opened, with what it sends, fixed when it opens. The sheet is handed these, not
    /// what the screen held when SwiftUI last drew it: the first sheet a screen opened was handed the screen's first
    /// drawing, without the bundle (the device check of 2026-10-31).
    @State private var sharing: ShareRequest?
    /// While Share asks whether this phone signed the record, before its sheet opens.
    @State private var openingShare = false
    /// The evidence bundle the open sheet offers, made only when the owner picks where to send it,
    /// and removed once the sheet is gone.
    @State private var bundleItem: EvidenceBundleItem?
    /// After a share that went without the signed evidence ZIP, why: shown until the owner leaves the screen,
    /// and cleared when Share opens again.
    @State private var shareNote: String?
    @State private var downloading = false
    @State private var downloadFoundNothing = false
    /// A download ran but some iCloud slots went unchecked — keeps the download
    /// section up for a retry even after a capture landed.
    @State private var downloadIncomplete = false
    /// A capture iCloud gave is not the one this iPhone signed for the record, and was not added.
    @State private var downloadRefused = false
    /// A capture the download brought did not fit within the size limit, and was not added.
    @State private var downloadNoRoom = false
    /// A capture the download brought could not be saved here.
    @State private var downloadNotKept = false
    /// When the phone that armed this watch was last heard from (an arm record from
    /// another phone); nil until the reader answers.
    @State private var lastHeard: LastHeard?

    /// The live copy from the store — the view renders THIS, so a download that attaches
    /// media reflows the screen the moment the store updates. Falls back to the
    /// passed value for an event no longer in the store. A set-aside log's record is shown
    /// as that log has it, even when the log has it too.
    private var current: Event { setAside ? event : (eventStore.events.first { $0.id == event.id } ?? event) }

    var body: some View {
        // The note above what scrolls, not over it: a scroll view draws under a top inset (ADR 0118).
        VStack(spacing: 0) {
            shareNoteBar
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    mediaSection

                    metadata

                    if current.motionTrace.count > 1 {   // of one reading there is no line to draw
                        traceSection("Motion (g)", values: current.motionTrace, color: .blue)
                    }
                    if current.audioTrace.count > 1 {
                        traceSection("Sound (dBFS)", values: current.audioTrace, color: .purple)
                    }
                }
                .padding()
            }
        }
        .task(id: shareNote) { await announceShareNote() }
        .navigationTitle("Event")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !setAside, !current.staysByItsKind {   // one that never leaves this iPhone is not offered to be sent either
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: startShare) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share evidence")
                    .reportedAction("Share evidence", startShare)
                }
            }
        }
        .sheet(item: $sharing, onDismiss: finishShare) { request in
            ShareSheet(items: request.items) { destination, completed in
                // The sheet's own end: the bundle and the reason the request was opened with, whichever of
                // this and the sheet's dismissal comes first.
                shareNote = ShareNote.line(readiness: request.readiness, completed: completed, destination: destination,
                                           made: request.bundle?.madeForTheDestination, mirrored: current.isMirrored)
                // How the share ended, and whether the ZIP's making was asked for.
                request.bundle?.shareEnded(destination: destination, completed: completed)
            }
        }
        .keepsTheScreenOpen(while: downloading || openingShare || sharing != nil)   // what a download came to is said here alone
        .task(id: current.id) {
            guard Heartbeat.showsLastHeard(for: current, setAside: setAside) else { return }
            lastHeard = await engine.lastHeard(session: current.id)
        }
    }

    /// The note after a share that went without the signed ZIP, above what scrolls, so it shows wherever the reader
    /// is; no larger than the arming screens' warnings, so the event keeps most of a small screen.
    @ViewBuilder
    private var shareNoteBar: some View {
        if let shareNote {
            Label(shareNote, systemImage: "doc.zipper")
                .font(.footnote)
                .foregroundStyle(.orange)
                .reportedOnScreen(shareNote)
                .fixedSize(horizontal: false, vertical: true)   // whole, never cut short
                .dynamicTypeSize(...ArmingWarnings.largestTextSize)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// VoiceOver says the note once the share sheet has had a moment to leave: said over a closing sheet, it can be lost.
    private func announceShareNote() async {
        guard let shareNote else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled else { return }
        AccessibilityNotification.Announcement(shareNote).post()
    }

    /// What Share hands the system sheet: the sentence, each photo or clip still on the phone, then the evidence bundle
    /// of a record this phone signed, made only when the owner picks where to send it.
    static func shareItems(sentence: String, media: [URL?], bundle: EvidenceBundleItem?) -> [Any] {
        var items: [Any] = [sentence]
        // Share BOTH captures for a "Both" event — the secondary is often the face shot
        // you'd most want to hand to security, and dropping it silently is a footgun.
        for url in media {
            if let url, FileManager.default.fileExists(atPath: url.path) {
                items.append(url)
            }
        }
        if let bundle { items.append(bundle) }
        return items
    }

    /// Text summary + the media file (if present) to hand to the system share sheet
    /// — for sending evidence to building security, police, or a group chat — then `bundle`.
    private func shareItems(bundle: EvidenceBundleItem?) -> [Any] {
        // The formatted value already carries its own "at" ("Aug 3, 2026 at 2:15 PM"), so the
        // sentence takes "on" — otherwise it reads "tampering at … at …".
        let timestamp = current.startDate.formatted(date: .abbreviated, time: .shortened)
        return Self.shareItems(sentence: current.shareSentence(timestamp: timestamp),
                               media: [eventStore.mediaURL(for: current), eventStore.secondaryMediaURL(for: current)],
                               bundle: bundle)
    }

    private func startShare() { Task { await openShare() } }

    /// Opens the share sheet: for a record this phone signed, with its evidence bundle as one more item, made only when
    /// the owner picks where to send it. A second tap meanwhile opens nothing more.
    private func openShare() async {
        guard sharing == nil, !openingShare else { return }
        openingShare = true
        defer { openingShare = false }
        let offer = await EvidenceBundleItem.offer(of: current, log: eventStore.events, exporter: exporter)
        bundleItem = offer.item
        shareNote = nil
        sharing = ShareRequest(items: shareItems(bundle: offer.item), bundle: offer.item, readiness: offer.readiness)
    }

    /// Once the sheet is gone: its bundle removed off the main thread, which never waits on one still being made.
    private func finishShare() {
        guard let item = bundleItem else { return }
        bundleItem = nil
        Task.detached { item.finish() }
    }

    /// The files the media section shows, the first camera's and the second's: a live event's as its Share and its
    /// upload have them, a set-aside record's through the store's own two for it, which take nothing through a media
    /// folder that is a link (ADR 0078's decision 5).
    static func shownMedia(of event: Event, in store: EventStore, setAside: Bool) -> (primary: URL?, secondary: URL?) {
        setAside ? (store.setAsideMediaURL(for: event), store.setAsideSecondaryMediaURL(for: event))
                 : (store.mediaURL(for: event), store.secondaryMediaURL(for: event))
    }

    /// The Vision reference still the media section shows: the file, when it is on the phone, by the same
    /// rules as the photos'.
    static func shownVisionReference(of event: Event, in store: EventStore, setAside: Bool) -> URL? {
        guard let url = setAside ? store.setAsideVisionReferenceURL(for: event) : store.visionReferenceURL(for: event),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// The words under the still: the time the still was taken,
    /// with its date when that is not the day the event began.
    static func visionReferenceCaption(takenAt: Date, eventStart: Date) -> String {
        let time = Calendar.current.isDate(takenAt, inSameDayAs: eventStart)
            ? takenAt.formatted(date: .omitted, time: .shortened)
            : takenAt.formatted(date: .abbreviated, time: .shortened)
        return "The view at \(time), which Vision compared against"
    }

    /// Whether the first place's camera is named over what it shows: not over a thumbnail standing in for a
    /// missing file when the thumbnail's camera is not known, the place having taken a downloaded file's camera (the
    /// note is set only on a record with a thumbnail).
    static func namesTheFirstCamera(_ event: Event, fileHere: Bool) -> Bool {
        fileHere || event.thumbnailCameraUnknown != true
    }

    /// The line under the download when a capture did not fit within the size limit,
    /// with 1.17's last sentence: a full iPhone can rarely
    /// make the room.
    static let downloadNoRoomNote = "A capture wasn't downloaded: there isn't room for it on this iPhone. Malinois stores "
        + "up to 2 GB of photos and clips here, and a download never deletes others to make room. Another of your devices "
        + "with Malinois may have room for it."

    /// The line under the download when a capture came back and could not be kept.
    static let downloadNotKeptNote = "A capture came back from iCloud but couldn't be saved on this iPhone - try again later."

    /// A marked event's line, past its armed session's allowance for iCloud (ADR 0114):
    /// on this iPhone, where a full capture was stored.
    static let filesNotUploadedLine =
        "Full photo or clip not uploaded: its armed session had reached its 1 GB allowance for iCloud."
    /// The same event's line on another device, in place of its download.
    static let filesStayedOnTheArmedIPhoneLine =
        "The full capture stayed on the armed iPhone: its armed session had reached its 1 GB allowance for iCloud."

    /// Whether `event` shows a capture stored on the armed iPhone, by either camera, not lost there: where the allowance's
    /// line may show, beside a capture issue of the stored capture too, never beside a loss or where nothing was stored
    /// (ADR 0114). The cameras' names are set only with a stored capture.
    static func showsAStoredCapture(_ event: Event) -> Bool {
        event.mediaDiscarded != true
            && (event.mediaFilename != nil || event.secondaryMediaFilename != nil || event.primaryCamera != nil
                || event.secondaryCamera != nil)
    }

    /// The line of a removal whose check of iCloud is owed (`Event.mediaDiscardUnchecked`): the storage cap removed the
    /// file, and whether iCloud has a copy is not known yet, or ever where the check cannot run (ADR 0117).
    /// Shown while the record names no photo or clip of the capture.
    static let copyNotKnownLine = "The storage cap removed the local full capture. It isn't known whether iCloud has a copy."

    /// Whether that line shows: the storage cap removed the capture with its check of iCloud owed, no photo or clip of it is here, and nothing is known of either camera.
    /// Where something is, each camera has its own line (`removedCameraLines`).
    static func showsTheCopyIsNotKnown(for event: Event) -> Bool {
        event.mediaDiscardUnchecked == true && event.mediaDiscarded != true && event.storedCameraNames.isEmpty
            && (event.uploadedMedia ?? []).isEmpty && (event.camerasLost ?? []).isEmpty
    }

    /// What the storage cap took of one camera: a line for each camera whose file is lost, or of which nobody knows yet whether iCloud has it. None while that
    /// camera's file is here, as after a download, and none beside a line for the whole capture.
    static func removedCameraLines(of event: Event) -> [RemovedCameraLine] {
        guard event.mediaDiscarded != true, !showsTheCopyIsNotKnown(for: event) else { return [] }
        let landed = event.uploadedMedia ?? []
        return ["front", "rear"].compactMap { camera in
            guard !event.holdsFile(named: camera) else { return nil }
            let removed = "The storage cap removed the \(camera) camera's full capture."
            if (event.camerasLost ?? []).contains(camera) { return RemovedCameraLine(words: removed + " No copy is available in iCloud.", isLost: true) }
            guard event.mediaDiscardUnchecked == true, [event.primaryCamera, event.secondaryCamera].contains(camera), !landed.contains(camera) else { return nil }
            return RemovedCameraLine(words: removed + " It isn't known whether iCloud has a copy.", isLost: false)
        }
    }

    struct RemovedCameraLine: Equatable, Sendable {
        let words: String
        /// iCloud has answered, and has none.
        let isLost: Bool
    }

    /// Under a "Device motion" event during which Vision watched: it takes whatever its camera then faces as the normal view, and no entry says so.
    static let movedPhoneLine =
        "If this iPhone was moved, its camera may have faced something else from then on, and Vision may have missed somebody."

    /// Whether the line shows. Not beside the right PIN's mark: the disarm followed at once.
    static func showsTheMovedPhoneLine(for event: Event) -> Bool { event.visionWatchedTheMove == true && event.ownerAttributed != true }

    /// The explanation beside the still.
    static let visionReferenceExplanation =
        "Vision tripped on a slow change: over a third of the view had changed since then."

    @ViewBuilder
    private var mediaSection: some View {
        let shown = Self.shownMedia(of: current, in: eventStore, setAside: setAside)
        VStack(alignment: .leading, spacing: 8) {
            if Self.namesTheFirstCamera(current, fileHere: shown.primary.map { FileManager.default.fileExists(atPath: $0.path) } ?? false),
               let label = captureLabel(camera: current.primaryCamera, duration: current.primaryDuration) {
                Text(label).font(.caption).foregroundStyle(.secondary).reportedOnScreen(label)
            }
            EvidenceMediaView(url: shown.primary,
                              fallbackThumbnail: current.thumbnailData)
            if current.secondaryMediaFilename != nil {
                if let label = captureLabel(camera: current.secondaryCamera, duration: current.secondaryDuration) {
                    Text(label).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                }
                EvidenceMediaView(url: shown.secondary,
                                  fallbackThumbnail: nil)
            }
            // A slow Vision trip's still of the view it compared against, when its file is on the phone.
            if let reference = Self.shownVisionReference(of: current, in: eventStore, setAside: setAside),
               let taken = current.visionReferenceTakenAt {
                visionReferenceSection(reference, takenAt: taken)
            }
            // The storage cap removed the local files, and none remain in iCloud: before their first upload or after
            // a detected cloud loss. Say so without claiming an upload never happened, and offer no empty download. Not while a download of it is here:
            // the file, not the name alone, which an older copy of the record can bring back; and not where the look for it failed.
            if current.mediaDiscarded == true, eventStore.holdsACameraFile(current) == false {
                Label("The storage cap removed the local full capture. No copy is available in iCloud.",
                      systemImage: "externaldrive.badge.xmark")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .reportedOnScreen("The storage cap removed the local full capture. No copy is available in iCloud.")
            }
            // One camera's file of two, whose event has no line for the whole capture.
            MainActorForEach(Self.removedCameraLines(of: current), id: \.words) { line in
                Label(line.words, systemImage: line.isLost ? "externaldrive.badge.xmark" : "questionmark.circle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .reportedOnScreen(line.words)
            }
            // Removed with its check of iCloud owed: whether iCloud has a copy is not known (ADR 0117), with or without a
            // thumbnail; the download below stays offered. Said while the record names no photo or clip
            // of it: a download that brought one back ends it, and the lines above speak of the other camera.
            if Self.showsTheCopyIsNotKnown(for: current) {
                Label(Self.copyNotKnownLine, systemImage: "questionmark.circle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .reportedOnScreen(Self.copyNotKnownLine)
            }
            // Past its armed session's allowance, its files were never uploaded (ADR 0114): said where the record
            // shows a stored capture; another device shows its own line, and no download.
            if current.filesStayOnThisPhone == true, !setAside, Self.showsAStoredCapture(current) {
                let line = current.isMirrored ? Self.filesStayedOnTheArmedIPhoneLine : Self.filesNotUploadedLine
                Text(line).font(.caption2).foregroundStyle(.secondary).reportedOnScreen(line)
            }
            // Original per-camera coverage remains visible alongside successful evidence.
            // Only a whole-capture failure can describe an attached photo as the bounded retry.
            // Built on the main thread, as each reports its words to the screen's tests.
            MainActorForEach(current.captureFailureMessages, id: \.self) { message in
                Label(message, systemImage: "camera.badge.ellipsis")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .reportedOnScreen(message)
            }
            // The retrieval half of the backup promise: a restored or
            // byte-pruned event has no local media, but its full capture may still be in
            // iCloud — reachable by deterministic record ID, so this needs no schema work.
            // Offered while a file the record names is not here, on every visit
            // (a download that brought the front of a Both capture whose rear had not uploaded
            // yet), and not once every named file is (a capture whose only file is its
            // rear); a copy that names none keeps the old rule. An INCOMPLETE download
            // (some slots went unchecked) keeps the section up even after a capture landed, so
            // the owner can retry for the rest. Offered only where a copy can exist:
            // never after a capture that never happened, or for this iPhone's events that never
            // uploaded.
            if !setAside, current.mayLackAFileHere || downloadIncomplete, !current.isStateChange,
               current.mediaDiscarded != true, current.fullCaptureMayBeInICloud {
                downloadSection
            }
        }
    }

    /// The still, the time it was taken and why it is here.
    private func visionReferenceSection(_ url: URL, takenAt: Date) -> some View {
        let caption = Self.visionReferenceCaption(takenAt: takenAt, eventStart: current.startDate)
        return VStack(alignment: .leading, spacing: 6) {
            EvidenceMediaView(url: url, fallbackThumbnail: nil)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .reportedOnScreen(caption)
            Text(Self.visionReferenceExplanation)
                .font(.caption)
                .reportedOnScreen(Self.visionReferenceExplanation)
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var downloadSection: some View {
        if downloading {
            HStack(spacing: 8) {
                ProgressView()
                Text("Downloading from iCloud…").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Button(action: startDownload) {
                    Label { Text("Download full evidence from iCloud").reportedOnScreen("Download full evidence from iCloud") }
                          icon: { Image(systemName: "icloud.and.arrow.down") }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .reportedAction("Download full evidence from iCloud", startDownload)
                if downloadRefused {
                    Text("A capture in iCloud differs from the one this iPhone recorded, so it wasn't added - iCloud's copy is unchanged.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .reportedOnScreen("A capture in iCloud differs from the one this iPhone recorded, so it wasn't added - iCloud's copy is unchanged.")
                }
                if downloadNoRoom {
                    Text(Self.downloadNoRoomNote)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .reportedOnScreen(Self.downloadNoRoomNote)
                }
                if downloadNotKept {
                    Text(Self.downloadNotKeptNote)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .reportedOnScreen(Self.downloadNotKeptNote)
                }
                if downloadFoundNothing {
                    Text("Nothing came back - the full capture may not be in iCloud, or iCloud isn't reachable.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .reportedOnScreen("Nothing came back - the full capture may not be in iCloud, or iCloud isn't reachable.")
                } else if downloadIncomplete, !downloadNotKept {   // the line above says what became of the rest
                    // Landed something, but a slot went unchecked: say so instead
                    // of presenting a partial download as the whole story.
                    Text("A capture downloaded, but not everything could be checked - try again for the rest.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .reportedOnScreen("A capture downloaded, but not everything could be checked - try again for the rest.")
                }
            }
        }
    }

    /// Downloads the event's full capture from iCloud and says how it went: a capture that is not the one this iPhone
    /// signed, not added; one with no room for it, not added; one that could not be saved;
    /// nothing came back; or not everything could be checked.
    private func startDownload() {
        Task {
            downloading = true
            downloadRefused = false
            downloadNoRoom = false
            downloadNotKept = false
            downloadFoundNothing = false
            downloadIncomplete = false
            let outcome = await engine.downloadFullEvidence(for: current.id)
            downloading = false
            downloadRefused = outcome.refused
            downloadNoRoom = outcome.noRoom
            downloadNotKept = outcome.notKept
            // Something came back (not added, no room for it, or not saved): not "nothing came back".
            downloadFoundNothing = !outcome.landed && !outcome.refused && !outcome.noRoom && !outcome.notKept
            // "A capture downloaded, but …" only when one was: with none, the lines above say what happened,
            // and the download stays offered, the record still lacking its file here.
            downloadIncomplete = outcome.landed && !outcome.complete
        }
    }

    /// "Front camera · 5.0s" / "Rear camera" style label for a capture.
    private func captureLabel(camera: String?, duration: Double?) -> String? {
        let name: String? = camera == "front" ? "Front camera"
                          : camera == "rear"  ? "Rear camera" : nil
        switch (name, duration) {
        case let (n?, d?): return "\(n) · \(String(format: "%.1fs", d))"
        case let (n?, nil): return n
        case let (nil, d?): return String(format: "Recording · %.1fs", d)
        default: return nil
        }
    }

    /// Whether the detail screen shows a record's "Duration" and "Recording" rows (`RecordRules`). Static so a test can read them.
    static func showsDuration(for event: Event) -> Bool { RecordRules.showsDuration(event) }
    static func showsRecording(for event: Event) -> Bool { RecordRules.showsRecording(event) }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Time", current.startDate.formatted(date: .abbreviated, time: .standard))
            if let source = current.sourceDevice {   // as the log's list has it: an entry can say "this iPhone", and here that is another one
                row("Recorded by", source).reportedOnScreen("Recorded by: " + source)
            }
            if Self.showsDuration(for: current) { timeRow("Duration", String(format: "%.2f s", current.duration)) }
            if Self.showsRecording(for: current) { timeRow("Recording", current.durationSummary) }
            // Nothing triggered a status entry, or the record of an interruption.
            let label = RecordRules.isAnEntry(current) ? "Entry" : "Triggered by"
            row(label, current.sensorSummary)
                .reportedOnScreen(label)
            if Self.showsTheMovedPhoneLine(for: current) {
                Text(Self.movedPhoneLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .reportedOnScreen(Self.movedPhoneLine)
            }
            if current.ownerAttributed == true {
                Text(Event.ownerMarkScreenWords)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .reportedOnScreen(Event.ownerMarkScreenWords)
            }
            if let motion = current.motionBarLine {   // The bar and tilt the "armed" record recorded
                row("Motion", motion)
                    .reportedOnScreen(motion)
            }
            if let thermal = current.thermalStateSummary {
                row("Phone temperature", thermal)
            }
            if Heartbeat.showsLastHeard(for: current, setAside: setAside) {
                row("Last heard from", Heartbeat.lastHeardText(lastHeard))
                // The battery that beat carried, in Home's words (ADR 0106).
                if let battery = Heartbeat.batteryLine(lastHeard) {
                    Text(battery)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .reportedOnScreen(battery)
                }
            }
            if CloudSyncState.showsBadge(setAside: setAside, alsoInLog: alsoInLog) {
                let held = holdReason != nil || current.staysByItsKind, recordOnly = current.onlyItsRecordIsKnownSynced
                let badge = current.cloudSyncState.badge(held: held, setAside: setAside, recordOnly: recordOnly)
                BesideOrUnder(label: "iCloud copy") {
                    EntryBadge(words: badge, symbol: "icloud", font: .subheadline)
                        .badgeTint(current.cloudSyncState.tint(held: held, setAside: setAside, recordOnly: recordOnly))
                }
                .reportedOnScreen("iCloud copy")
            }
            if let holdReason {
                Text(holdReason.explanation)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
    }

    private func traceSection(_ title: String, values: [Double], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).reportedOnScreen(title)
            Sparkline(values: values, color: color)
                .frame(height: 80)
                .padding(.vertical, 4)
        }
    }

    /// How long: told to a test with its value.
    private func timeRow(_ label: String, _ value: String) -> some View { row(label, value).reportedOnScreen(label + " " + value) }

    private func row(_ label: String, _ value: String) -> some View { BesideOrUnder(label: label) { Text(value) } }
}

/// A label and its value: beside each other, as ever, and at the accessibility text sizes under each other where one line has no room for both, since a time
/// and a badge broke inside their words there.
struct BesideOrUnder<Value: View>: View {
    let label: String
    @ViewBuilder let value: Value
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    beside
                    VStack(alignment: .leading, spacing: 0) {
                        name
                        value
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                beside
            }
        }
        .font(.subheadline)
    }

    private var name: some View { Text(label).foregroundStyle(.secondary) }

    private var beside: some View {
        HStack {
            name
            Spacer()
            value.multilineTextAlignment(.trailing)
        }
    }
}

/// A minimal line chart for a sensor trace.
struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        MainActorGeometryReader { size in
            let minV = values.min() ?? 0
            let maxV = values.max() ?? 1
            let range = max(maxV - minV, 0.0001)
            Path { path in
                for (i, v) in values.enumerated() {
                    let x = values.count > 1
                        ? size.width * CGFloat(i) / CGFloat(values.count - 1)
                        : 0
                    let y = size.height * (1 - CGFloat((v - minV) / range))
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            .background(RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.06)))
        }
    }
}

/// Renders one piece of evidence: a playable video for a `.mov`, an image for a
/// still, or a thumbnail / placeholder fallback.
struct EvidenceMediaView: View {
    let url: URL?
    let fallbackThumbnail: Data?

    /// The words over a thumbnail shown in place of a photo or clip that is not on this phone.
    static let thumbnailOnly = "Thumbnail only - full media not on this device"

    /// What a test that lays out the view reads for the photo it shows: the file's name after this. Nothing in
    /// Release.
    static let pictureReport = "Evidence picture: "

    // Loaded once per url (via .task) rather than rebuilt on every body pass — a
    // fresh AVPlayer per render restarted playback, and reading the still on the
    // main thread hitched the scroll.
    @StateObject private var picture = EvidencePictureLoad()
    @StateObject private var hold = ClipHold()
    @Environment(\.screenRest) private var rest

    var body: some View {
        Group {
            if let player = picture.player {
                VideoPlayer(player: player)
                    .frame(height: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .onAppear { hold.follow(player, for: rest) }
                    .onChange(of: ObjectIdentifier(player)) { hold.follow(player, for: rest) }
                    .onDisappear { hold.itsPlaceDisappeared(for: rest) }
            } else if let image = picture.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .reportedOnScreen(Self.pictureReport + (picture.imageName ?? ""))
            } else if mediaPresent {
                // Present but still decoding — a neutral placeholder, never the
                // "not on this device" badge (which would flash misleadingly).
                placeholder
            } else if let fallbackThumbnail,
                      let ui = BoundedImageDecoder.image(from: fallbackThumbnail,
                                                         maxPixelSize: BoundedImageDecoder.thumbnailDisplayPixels,
                                                         maxSourcePixels: BoundedImageDecoder.maxThumbnailSourcePixels) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .bottom) {
                        Text(Self.thumbnailOnly)
                            .reportedOnScreen(Self.thumbnailOnly)
                            .font(.caption2)
                            .padding(6)
                            .background(.ultraThinMaterial)
                    }
            } else {
                placeholder
            }
        }
        .task(id: url) { await picture.load(url) }
    }

    /// Whether the full-res media file actually exists on this device.
    private var mediaPresent: Bool {
        guard let url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color.secondary.opacity(0.15))
            .frame(height: 220)
            .overlay(Image(systemName: "camera.metering.none")
                .font(.largeTitle).foregroundStyle(.secondary))
    }
}

/// The picture an `EvidenceMediaView` shows for its file: a player for a clip, or a photo decoded off the main thread.
/// A load starts each time the view's file changes (its `.task(id:)`), and only the latest load puts its photo up:
/// a decode that returns after a later load began is dropped, so that after another device's update moves a file
/// to the other camera's place, the old photo never comes back under the wrong camera.
@MainActor
final class EvidencePictureLoad: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var image: UIImage?
    /// The name of the file `image` was decoded from.
    @Published private(set) var imageName: String?
    /// How many loads have begun: a decode is put up only by the latest.
    private var loadsBegun = 0

    /// Loads `url`'s picture in place of the one shown: a clip's player at once, a photo once it is decoded, unless a
    /// later load began meanwhile.
    func load(_ url: URL?) async {
        loadsBegun &+= 1
        let thisLoad = loadsBegun
        player = nil
        image = nil
        imageName = nil
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        if url.pathExtension.lowercased() == "mov" {
            player = AVPlayer(url: url)
            return
        }
        let decoded = await Self.decode(url)
        guard thisLoad == loadsBegun else { return }   // a later load began: its file is the one on screen now
        image = decoded
        imageName = decoded == nil ? nil : url.lastPathComponent
    }

    /// Reads and decodes a full-res still off the main thread, within the decoder's bounds: an image
    /// over its pixel cap keeps the neutral placeholder.
    private static func decode(_ url: URL) async -> UIImage? {
        #if DEBUG
        if let decodeForTesting { return await decodeForTesting(url) }
        #endif
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return BoundedImageDecoder.image(from: data, maxPixelSize: BoundedImageDecoder.fullDisplayPixels)
        }.value
    }

    #if DEBUG
    /// A test's decode in place of the real one, so that it can hold a decode and order the results.
    static var decodeForTesting: (@MainActor (URL) async -> UIImage?)?
    #endif
}

/// What one share sheet sends, fixed when Share opens it, with its bundle and, when it has none, the
/// signer's reason, for the line after the share.
struct ShareRequest: Identifiable {
    let id = UUID()
    let items: [Any]
    var bundle: EvidenceBundleItem?
    var readiness: EvidenceExportReadiness?
}

/// Thin wrapper around `UIActivityViewController` for exporting an event's
/// evidence (text summary + media file) via the system share sheet. `ended` hears the sheet's end: the destination
/// picked, and whether the share completed (false when it was cancelled).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var ended: @MainActor (UIActivity.ActivityType?, Bool) -> Void = { _, _ in }
    func makeUIViewController(context: Context) -> UIActivityViewController {
        #if DEBUG
        context.environment.onScreenRecorder?.handed(items)   // what a test that lays out the screen reads
        #endif
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let ended = ended
        controller.completionWithItemsHandler = { destination, completed, _, _ in
            MainActor.assumeIsolated { ended(destination, completed) }   // UIKit calls it on the main thread
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
