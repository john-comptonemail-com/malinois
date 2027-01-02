//
//  SetAsideLogView.swift
//  Malinois
//
//  A set-aside event log's screen and its row in the Event Log.
//  The screen reads the file when it opens and never writes it: the records it could read,
//  each opening read only, a mark on a record the event log also has, and no iCloud badge on it, Share of the
//  whole file with the photos and clips it names, and Delete, which removes it and at once the photos and clips only it
//  names. The Event Log opens with the PIN or, where the owner turned that on, a face or finger, and so does this screen;
//  Delete asks for the PIN itself, every time, and then for a confirmation (a face or finger opens what is read,
//  and deletes nothing).
//

import SwiftUI

/// A set-aside log's row in the Event Log: when it was set aside and how many records it could and could not read.
struct SetAsideLogRow: View {
    let log: SetAsideLog
    @State private var reading: SetAsideLog.Reading?

    private var words: String {
        reading.map { SetAsideLogWords.row(setAsideAt: log.setAsideAt, records: $0.records.count, unreadable: $0.unreadable) }
            ?? SetAsideLogWords.title
    }

    var body: some View {
        Label {
            Text(words)
                .font(.subheadline)
                .reportedOnScreen(words)
        } icon: {
            Image(systemName: "externaldrive.badge.exclamationmark").foregroundStyle(.orange)
        }
        .task(id: log.id) { reading = await Task.detached { [log] in SetAsideLog.read(log) }.value }
    }
}

/// A set-aside log's own screen: the records it could read, read only. Nothing goes back into the event log from here: a start did that as it set the log
/// aside (`EventStore.takeBack`), and for a log that an earlier version set aside none does.
struct SetAsideLogView: View {
    /// Where the Delete PIN pad's REC row is, for a test.
    static let deletePadBadgePlace = "the set-aside log's Delete PIN pad"
    /// Under what a test presses its Share.
    static let shareAction = "Share the set-aside log"
    #if DEBUG
    /// What a test puts before Share makes the ZIP, which takes a moment only with large clips.
    static var beforeTheZIPForTesting: (@MainActor () async -> Void)?
    #endif

    let log: SetAsideLog
    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var engine: MonitoringEngine
    @Environment(\.dismiss) private var dismiss
    @State private var reading: SetAsideLog.Reading?
    /// Delete's steps: its PIN pad, then its confirmation.
    @State private var deleteSteps = SetAsideLogDeleteSteps()
    /// While Delete runs: the screen leaves for the Event Log once it is done.
    @State private var deleting = false
    /// The sheet Share opened, with the ZIP it sends.
    @State private var sharing: ShareRequest?
    /// The ZIP the open sheet sends, removed once the sheet is gone.
    @State private var sharedZIP: URL?
    /// While Share makes the ZIP, before its sheet opens.
    @State private var preparing = false
    /// The last Share made no ZIP: the screen says so until the next one.
    @State private var notShared = false

    var body: some View {
        List {
            Section {
                let words = SetAsideLogWords.explanation(itsRecordsAreBack: eventStore.logsReadInPart[log.id] != nil)
                Text(words)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .reportedOnScreen(words)
            }
            if let reading {
                if reading.records.isEmpty {
                    Text(SetAsideLogWords.noneReadable)
                        .foregroundStyle(.secondary)
                } else {
                    let inTheLog = Set(eventStore.events.map(\.id))
                    MainActorForEach(reading.records) { record in
                        let alsoInLog = inTheLog.contains(record.id)
                        NavigationLink {
                            EventDetailView(event: record, setAside: true)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                EventRow(event: record, setAside: true, alsoInLog: alsoInLog)
                                if alsoInLog {
                                    Text(SetAsideLogWords.alsoInLog)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .reportedOnScreen(SetAsideLogWords.alsoInLog)
                                }
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
            Section {
                if engine.setAsideLogsCanBeDeleted {
                    Button(SetAsideLogWords.deleteButton, role: .destructive) { deleteSteps.deletePressed() }
                        .reportedTap(SetAsideLogWords.deleteButton)
                        .disabled(deleting)
                } else {
                    // No Delete while its note could not be saved (ADR 0099's decision 4).
                    Text(SetAsideLogWords.deleteUnavailable)
                        .foregroundStyle(.secondary)
                        .reportedOnScreen(SetAsideLogWords.deleteUnavailable)
                }
            }
        }
        .listStyle(.plain)
        // Above the list and not in it: Share is at the top, and a long log would have scrolled the line away.
        .safeAreaInset(edge: .top, spacing: 0) {
            if notShared {
                Label { Text(SetAsideLogWords.notShared).reportedOnScreen(SetAsideLogWords.notShared) }
                      icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
        }
        .confirmationDialog(SetAsideLogWords.deleteTitle, isPresented: $deleteSteps.confirming, titleVisibility: .visible) {
            Button(SetAsideLogWords.deleteButton, role: .destructive, action: delete)
        } message: {
            Text(SetAsideLogWords.deleteMessage)
        }
        .reportedDialog(SetAsideLogWords.deleteTitle, isPresented: $deleteSteps.confirming,
                        button: SetAsideLogWords.deleteButton + ": " + SetAsideLogWords.deleteTitle, delete)
        // The PIN only, whatever opened the Event Log: this pad is never given leave to take a face or finger. The
        // confirmation opens once the pad has gone, as Home opens a screen after its own pad.
        .fullScreenCover(isPresented: $deleteSteps.askingPIN, onDismiss: padHasGone) {
            PINEntryView(title: SetAsideLogWords.deletePINTitle) {
                deleteSteps.pinWasEntered()
            } onCancel: {
                deleteSteps.padWasCancelled()
            } onFailure: {
                engine.noteWrongPIN(on: .deleteSetAside)   // a status entry naming the pad (ADR 0109)
            }
            .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher, reportedAs: Self.deletePadBadgePlace)
        }
        // Only the background: Control Centre or a call's banner over Malinois closes nothing, as on Home.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in deleteSteps.malinoisLeftTheScreen() }
        .navigationTitle(SetAsideLogWords.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if preparing {
                    ProgressView()
                } else {
                    Button(action: startShare) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share")
                    .reportedAction(Self.shareAction, startShare)
                }
            }
        }
        .task(id: log.id) { reading = await Task.detached { [log] in SetAsideLog.read(log) }.value }
        .sheet(item: $sharing, onDismiss: finishShare) { ShareSheet(items: $0.items) }
        .keepsTheScreenOpen(while: preparing || sharing != nil)
    }

    /// Makes the ZIP off the main thread (a log's clips can be large), then opens the sheet with it alone.
    private func startShare() {
        guard sharing == nil, !preparing else { return }
        preparing = true
        notShared = false
        let mediaDirectory = eventStore.mediaDirectory
        Task {
            #if DEBUG
            await Self.beforeTheZIPForTesting?()
            #endif
            // Not a photo or clip the current log names, nor one a capture still being saved names;
            // no ZIP when what is being saved cannot be read.
            guard let liveMedia = await eventStore.mediaSetAsideShareLeavesOut() else {
                (preparing, notShared) = (false, true)
                return
            }
            let zip = await Task.detached { [log] in
                try? SetAsideLogShare.zip(of: log, mediaDirectory: mediaDirectory, liveMedia: liveMedia)
            }.value
            preparing = false
            guard let zip else {
                notShared = true
                return
            }
            sharedZIP = zip
            sharing = ShareRequest(items: [zip])
        }
    }

    /// iOS says the PIN pad has gone: Delete's steps say whether the confirmation opens.
    private func padHasGone() {
        deleteSteps.padHasGone()
    }

    /// Deletes the log, and at once the photos and clips only it names, then leaves for the Event
    /// Log, which lists what is left, and says so when Delete may have left the log's photos and clips or deleted nothing:
    /// the store keeps that answer for it. The Delete is the engine's, which writes its status entry:
    /// no screen deletes through the store.
    private func delete() {
        guard !deleting else { return }
        deleting = true
        Task {
            _ = await engine.deleteSetAsideLog(log)   // the delete and its status entry, one step
            deleting = false
            dismiss()
        }
    }

    /// Once the sheet is gone: its ZIP removed, off the main thread.
    private func finishShare() {
        guard let zip = sharedZIP else { return }
        sharedZIP = nil
        Task.detached { SetAsideLogShare.remove(zip) }
    }
}
