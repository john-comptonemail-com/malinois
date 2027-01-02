//
//  EventStore+MediaLimit.swift
//  Malinois
//
//  Which photos and clips go first where the size limit is reached: files that iCloud has, then those that are only on this iPhone, each the oldest first, and
//  last of all the first files of the latest armed session, whether iCloud has them or not. By their place in the log, never by their times. A long handling's
//  files are like any other's: nobody can tell a hand from a noise. The functions here only look and answer; `EventStore.pruneMediaBytes` acts on it.
//

import Foundation

extension EventStore {
    /// How much of the latest armed session's first files is spared, a tenth of the limit: what came first is what led to all that follows. The event whose
    /// file crosses it is spared whole.
    nonisolated static func firstFilesBytes(of limit: Int64 = maxMediaBytes) -> Int64 { limit / 10 }

    /// An event's photos and clips, as the size limit sees them.
    struct MediaRow: Equatable, Sendable {
        let id: UUID
        /// Its photos and clips alone, without the still that Vision compared against.
        var bytes: Int64 = 0
        /// iCloud has them, as far as the event says (`EventStore.isInICloud`).
        var isInICloud = false
        /// Among the latest armed session's first.
        var isAmongTheFirst = false
    }

    /// Whether iCloud has an event's photos and clips, as far as the event says: it is synced, none of its files stays on this iPhone for good, and they aren't known to be
    /// gone from iCloud, as another device's clip can be that was downloaded here before.
    nonisolated static func isInICloud(_ event: Event) -> Bool {
        event.cloudSyncState == .synced && event.filesStayOnThisPhone != true && event.mediaDiscarded != true
    }

    /// The latest armed session of this iPhone, by its beginning or its end, whichever is the newest in `events`, the log newest first: a long session's "Monitoring armed"
    /// can have left a full log, and "disarmed" names the session too.
    nonisolated static func latestSession(in events: [Event]) -> String? {
        let begins = StatusKind.Fixed.armed.rawValue, ends = StatusKind.Fixed.disarmed.rawValue
        let entry = events.first { !$0.isMirrored && [begins, ends].contains($0.stateChange) }
        return entry?.stateChange == begins ? entry?.id.uuidString : entry?.armedSession.flatMap { $0 == Event.noArmedSession ? nil : $0 }
    }

    /// Pure (unit-tested): the first incidents of the latest armed session, the oldest first: those that both limits spare until the next one begins. A disarm ends the
    /// running clip, which is saved after it, and an upload that a limit waited for can end after it: either would take the night's first in the moment before the owner
    /// looks. `events`: the log, newest first.
    nonisolated static func firstOfTheLatestSession(_ events: [Event]) -> [UUID] {
        guard let session = latestSession(in: events) else { return [] }
        return events.filter { !$0.isMirrored && $0.armedSession == session && RecordRules.isAmongTheFirstIncidents($0) }
            .suffix(liveSessionFirstIncidents).reversed().map(\.id)
    }

    /// How large the photos and clips of each event are, and Vision's stills by themselves, as the media folder has them.
    struct MediaSizes: Sendable {
        var cameras: [UUID: Int64] = [:]
        var stills: [UUID: Int64] = [:]
        var total: Int64 { cameras.values.reduce(0, +) + stills.values.reduce(0, +) }

        /// Without the events that have a file among `held`, the ones that set-aside logs name. Such a file is never deleted while its log is kept (ADR 0048), and since a
        /// damaged log's entries go back into the event log, both name it.
        mutating func leaveOut(_ held: Set<String>, of events: [Event]) {
            for event in events where !held.isDisjoint(with: event.storedMediaNames) { (cameras[event.id], stills[event.id]) = (nil, nil) }
        }
    }

    /// Every photo and clip that a set-aside log in `root` names, under a name the store gives, each log read once; nil where the folder or one of them can't be read.
    nonisolated static func mediaNamesInSetAsideLogs(in root: URL) -> Set<String>? {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return nil }
        var names: Set<String> = []
        for entry in entries where entry.hasPrefix(SetAsideLog.namePrefix) {
            let log = root.appendingPathComponent(entry)
            guard isPlainFile(log), let data = try? Data(contentsOf: log) else { return nil }
            names.formUnion(SetAsideLog.storedMediaNames(in: SetAsideLog.searchForms(of: data)))
        }
        return names
    }

    /// Asks the media folder for every file that `events` name: up to about a thousand, so off the main thread.
    nonisolated static func mediaSizes(of events: [Event], in dir: URL) -> MediaSizes {
        var sizes = MediaSizes()
        for event in events {
            let cameras = event.storedCameraNames, stills = event.storedMediaNames.filter { !cameras.contains($0) }
            if !cameras.isEmpty { sizes.cameras[event.id] = cameras.reduce(0) { $0 + mediaFileSize(named: $1, in: dir) } }
            if !stills.isEmpty { sizes.stills[event.id] = stills.reduce(0) { $0 + mediaFileSize(named: $1, in: dir) } }
        }
        return sizes
    }

    /// Pure (unit-tested): the log's events as the limit sees them, in the log's order. `bytes`: how large each one's photos and clips are.
    nonisolated static func mediaRows(of events: [Event], bytes: [UUID: Int64], firstBytes: Int64 = firstFilesBytes()) -> [MediaRow] {
        var first: Set<UUID> = [], counted: Int64 = 0
        for id in firstOfTheLatestSession(events) where counted < firstBytes {
            first.insert(id)
            counted += bytes[id] ?? 0
        }
        return events.map { event in
            MediaRow(id: event.id, bytes: bytes[event.id] ?? 0, isInICloud: isInICloud(event), isAmongTheFirst: first.contains(event.id))
        }
    }

    /// Pure (unit-tested): whose photos and clips go to get under `budget`, and of those whose iCloud isn't known to have, which their events have to say. `rows`:
    /// the log's, newest first.
    /// - Parameters:
    ///   - uploading: the events whose upload runs, neither counted nor taken, so that no other goes in the place of one that will go by itself as it ends.
    ///   - stillBytes: Vision's stills of the others, counted and never taken: a still goes only with its record (ADR 0117).
    nonisolated static func mediaToRemove(from rows: [MediaRow], budget: Int64, uploading: Set<UUID> = [],
                                          stillBytes: Int64 = 0) -> (removed: Set<UUID>, notInICloud: Set<UUID>) {
        let counted = rows.filter { !uploading.contains($0.id) }
        var total = counted.reduce(Int64(0)) { $0 + $1.bytes } + max(0, stillBytes)
        var removed: Set<UUID> = [], notInICloud: Set<UUID> = []
        let steps: [(MediaRow) -> Bool] = [{ !$0.isAmongTheFirst && $0.isInICloud }, { !$0.isAmongTheFirst }, { _ in true }]
        for isDue in steps {
            for row in counted.reversed() where total > budget && row.bytes > 0 && isDue(row) && !removed.contains(row.id) {
                removed.insert(row.id)
                if !row.isInICloud { notInICloud.insert(row.id) }
                total -= row.bytes
            }
        }
        return (removed, notInICloud)
    }
}
