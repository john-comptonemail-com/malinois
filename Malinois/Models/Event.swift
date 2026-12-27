//
//  Event.swift
//  Malinois
//
//  A single tamper event: what tripped, when, the captured evidence, and
//  short sensor traces for the event window.
//

import Foundation

struct Event: Identifiable, Codable, Equatable, Hashable {
    // Facts fixed at the moment of the tamper.
    let id: UUID
    let startDate: Date
    // Which sensors tripped. `var` only so a coalesced "sustained activity" event can
    // accumulate the sensors seen across a flood; a normal event never mutates it.
    var triggeredSensors: [SensorType]
    // endDate is set once, after capture finishes (see MonitoringEngine.respond), when a covered screen's length is known
    // (MonitoringEngine+CoveredScreen.swift), or at each cancel a run's record counts.
    var endDate: Date

    /// Filename (relative to the media directory) of the primary evidence —
    /// a still (.jpg) or a clip (.mov).
    var mediaFilename: String?
    /// Optional second capture (used by the "Both" camera option — e.g. the
    /// primary is the front camera and this is the rear).
    var secondaryMediaFilename: String?
    /// A few-KB JPEG thumbnail, kept inline so the log renders without disk I/O
    /// and so the "tiny" CloudKit record has something to carry. For a clip this
    /// is its first frame.
    var thumbnailData: Data?

    /// Which camera each capture used ("front"/"rear") and, for clips, how long
    /// it recorded — surfaced as "F" / "B" durations in the log.
    var primaryCamera: String?
    var primaryDuration: Double?
    var secondaryCamera: String?
    var secondaryDuration: Double?

    /// Accelerometer user-acceleration magnitude samples across the window (g).
    let motionTrace: [Double]
    /// Audio level samples across the window (dBFS, roughly -160…0).
    let audioTrace: [Double]
    /// Vision tripwire samples across the window: fraction of the camera's view that changed
    /// per frame (0…1). Lets a vision trip show WHY it fired even when the photo looks empty.
    /// Optional so events saved before this field decode fine.
    var visionTrace: [Double]?

    var cloudSyncState: CloudSyncState

    /// True if the network was in a total blackout at capture time (a strong
    /// jamming indicator for a stationary armed device). Optional so events saved
    /// before this field decode fine — treat nil as false.
    var capturedOffline: Bool?

    /// For a coalesced "sustained activity" event (sensor flooding), how many trips
    /// it represents. Nil for a normal single-trip event.
    var sustainedCount: Int?

    /// True if this was captured while the disarm PIN pad was open and a correct PIN
    /// then followed, with no wrong one between them since 1.17: it says how the handling ended, not who made each move. Optional so events
    /// saved before this field decode fine — treat nil as false.
    var ownerAttributed: Bool?

    /// True for a "monitoring interrupted" record: the armed app was killed (force-quit,
    /// Voice Control "Close application", or an OS/OOM crash) without a clean disarm, and
    /// this was logged on the next launch by crash recovery. It carries no camera evidence
    /// (the app was gone), but the *fact* that protection stopped is itself worth recording
    /// and alerting on. Optional so older events decode fine — treat nil as false.
    var interrupted: Bool?

    /// Why an interruption record exists — an `InterruptionCause` raw value — or `nil` when
    /// the launch could not tell (a record from before BACKLOG 53, or a marker with no boot
    /// stamp). Stored as the raw string, like `stateChange`, so a value this build does not
    /// know reads as "unclassified" instead of failing the whole record.
    var interruptionCause: String?

    /// A monitoring state change — `"armed"` or `"disarmed"` — logged so protection turning
    /// on/off is an explicit, auditable record, not something the owner has to infer from
    /// remembering their arm time. Its point is the disarm case: an attacker who knows the
    /// PIN can disarm, but the event log has no delete affordance, so the "disarmed" entry stands
    /// as proof of exactly when protection stopped. (Since 1.12 a set-aside log, which is out of
    /// the event log, can be deleted behind the PIN, and that Delete leaves a status entry of its
    /// own: item 234.) `nil` for a normal event; carries no media. Optional so older events
    /// decode fine.
    var stateChange: String?

    /// Non-nil when this record was **mirrored from another device** rather than captured
    /// here — the name of the device that captured it.
    ///
    /// Deliberately explicit rather than inferred by comparing `deviceName`, because the
    /// evidence log is the most safety-critical structure in the app and a merge bug that
    /// silently interleaved foreign records with local ones would be very hard to notice.
    /// A mirrored copy is a *claim about another device*, not first-hand evidence captured
    /// here, and the UI says so. `nil` for everything captured locally, which is every event
    /// written before this shipped.
    var sourceDevice: String?

    /// The identifier the other device's record carried (ADR 0113), read leniently: a value that is not a UUID reads as
    /// none, and never stops the log's reading. Nil on this phone's own records and on copies that carried none.
    var sourceDeviceIdentifier: StoredDeviceIdentifier?

    /// `sourceDeviceIdentifier`'s UUID; nil when there is none.
    var sourceDeviceID: UUID? {
        get { sourceDeviceIdentifier?.uuid }
        set { sourceDeviceIdentifier = newValue.map { StoredDeviceIdentifier(uuid: $0) } }
    }

    /// Which generation of this event's cloud record this copy came from — the app's own
    /// monotonic revision, not CloudKit's change tag.
    ///
    /// One event is written to iCloud more than once: a sparse "fact" the instant a tripwire
    /// fires, then the full metadata with its thumbnail and final duration once capture
    /// finishes, then possibly again for owner attribution. Revisions order those writes, so a
    /// stalled early one cannot land last and overwrite a richer later one, and so a mirrored
    /// copy on another device can be replaced by a later revision of itself rather than being
    /// frozen at whatever arrived first. `nil` on events written before this existed.
    var cloudRevision: Int?

    /// True when the storage byte cap discarded this event's media and none remain in iCloud (34.H5, 1.2): either
    /// they never uploaded or a later cloud loss removed the last copies. Pruning synced media is silent while its
    /// cloud copy is believed to remain. A later metadata-only retry carries the loss instead of promising a download.
    /// Set only when no current receipt says any of the capture's files remain in iCloud (`uploadedMedia`, item 166's
    /// codex-23): part of a capture there keeps its download, here and on the other devices. With no
    /// record of a landed file, only once iCloud has been asked and holds none
    /// (`mediaDiscardUnchecked`, codex-24); never at once for a capture whose upload history this
    /// phone cannot know (`CloudEnrollment.uploadHistoryUnknown`, codex-29).
    var mediaDiscarded: Bool?

    /// The byte cap discarded this capture's files with no current record that any remain in iCloud (item 166's
    /// codex-24, the owner's option (b)); also owed when a later cloud loss voids an already-pruned capture's receipts.
    /// An older version keeps no receipts, and a file can land unnoticed (a kill or lost reply). The sweep asks before the
    /// capture is marked lost (`mediaDiscarded`); until then its download is offered, and, as with the
    /// mark, the capture takes no late camera file. Not for a record marked to stay (`keptLocal`): nothing of it was
    /// sent, so nothing is asked and no download is offered (ADR 0097). On this phone only (no record carries it).
    var mediaDiscardUnchecked: Bool?

    /// The camera files of this phone's own capture that reached iCloud (item 166's codex-23, the
    /// owner's option (a)): each file's camera token, noted as its upload lands, cleared only when
    /// iCloud's copies are found deleted or reset (`receiptEpoch`, item 174's codex-1), so the byte
    /// cap marks the capture lost only when none did. Nil until one lands, and on copies
    /// from other devices; kept on this phone (no record carries the field, though the record's list of
    /// its media names these files too: `mediaManifest`, deepseek-1 on ce4c949).
    var uploadedMedia: [String]?

    /// The generation of this phone's upload receipts (item 174's codex-1): raised when iCloud's copies are found deleted
    /// or reset (`EventStore.requeuedForReupload`), which voids the receipts noted before (`uploadedMedia`), so the byte
    /// cap asks iCloud again before it decides what was lost. Already-pruned captures owe that check too. An older
    /// copy of the event cannot bring receipts back, nor can a
    /// file that an upload started before then reports as landed. Nil until the first such loss; kept on this phone (no
    /// record carries it).
    var receiptEpoch: Int?

    /// Marked to stay on this phone: recorded while iCloud backup was off (item 115), or while the backup switch
    /// could not be read, the settings waiting for the unlock (ADR 0097), or written again under its first ID where
    /// its Delete's note says it stays (ADR 0098). It never uploads, even once backup is on (the owner's rulings). Set
    /// by the store when the event is added, and when a row saved with the old mark is read
    /// (`readingTheOldBackupMark`); nil otherwise.
    var keptLocal: Bool?

    /// Malinois does not upload this event's full photo or clip: its armed session had already stored its allowance of
    /// files for iCloud when the event was built (ADR 0114). Its record, thumbnail and alert go as any event's. Carried in
    /// the record's `metadataJSON`, so another device offers no download; nil otherwise.
    var filesStayOnThisPhone: Bool?

    /// An old mark, read and never written (ADR 0097's decision 5): a 1.14 development build saved it on a record
    /// written while the backup switch could not be read, to be decided later (ADR 0094, superseded). A saved row that
    /// has it is read as a record marked to stay (`readingTheOldBackupMark`), and saved again without it.
    var backupUndecided: Bool?

    /// This record as the store reads it from disk: one saved with the old mark is marked to stay, and has the mark no
    /// more (ADR 0097's decision 5).
    var readingTheOldBackupMark: Event {
        guard backupUndecided != nil else { return self }
        var read = self
        if backupUndecided == true { read.keptLocal = true }
        read.backupUndecided = nil
        return read
    }

    /// The armed session that was live when what this record records happened (ADR 0095): the ID of that session's
    /// "armed" entry, or `noArmedSession`; the exceptions are the next launch's record of an interruption, which names
    /// the session it ended (decision 3), and a removal reported at a later launch, which names the session its report
    /// owed saved (ADR 0099's decision 2), or none where a report saved before 1.14's round j has none. A shared record's
    /// ZIP shows the status entries that name the same session, up to that session's "disarmed" entry (decision 4).
    /// Set by the store when the record is added, unless its writer states it; no caller's copy changes it. No iCloud
    /// record carries it (a set-aside log's file, shared byte for byte, does); nil on records made before 1.14.
    var armedSession: String?

    /// What `armedSession` says on a record written while no armed session was live.
    static let noArmedSession = "none"

    /// After a slow Vision trip (item 239, ADR 0081): the name, in the media folder, of the still of the view the slow
    /// check compared against, given with the record's birth; the storage limit takes it with the record's photos. Never
    /// uploaded; nil on every other record, and on records from before 1.13.
    var visionReferenceFilename: String?
    /// When the camera took that still, by the phone's clock (item 239): a signed fact of the records that have one.
    var visionReferenceTakenAt: Date?
    /// On an "armed" record whose calibration learned a bar (BACKLOG 265's group 6, part 2): the bar Motion compared each
    /// jolt with, in whole millionths of a g, and the sensitivity it was learned at (`low`, `medium` or `high`); the
    /// sensitivity where Motion was on and its calibration learned none, with how many readings it got, none or one (BACKLOG
    /// 290). Signed facts of the records that have them; nil on every other record.
    var motionJoltBarMicroG: Int?
    var motionSensitivity: String?
    var motionReadings: Int?
    /// Whether the thumbnail's camera is not known (item 237's second half): set where a downloaded file gave the first
    /// place its camera's name while the record already had a thumbnail, which came with no camera named (another
    /// device's record from before 1.2 (31)). The event's screen then names no camera over that thumbnail when it stands
    /// in for a missing file. Kept on this phone only; nil on every other record.
    var thumbnailCameraUnknown: Bool?

    /// The names of the files of this record's in the media folder: its photo or clip, its second camera's, and its
    /// Vision reference still (item 239). What the store reads wherever it gathers a record's files.
    var storedMediaNames: [String] {
        [mediaFilename, secondaryMediaFilename, visionReferenceFilename].compactMap { $0 }
    }

    /// The names of this record's photo or clip and its second camera's file in the media folder: what the size limit
    /// removes, never the Vision still, which goes only with its record (ADR 0117).
    var storedCameraNames: [String] {
        [mediaFilename, secondaryMediaFilename].compactMap { $0 }
    }

    /// Whether this record is known to have no picture: the attempt failed, and there is no file, no thumbnail and no receipt of an upload. A failure alone doesn't
    /// say so, since a photo can still come late. With neither a failure nor a file the attempt isn't finished, or Malinois was stopped during it.
    var isKnownToHaveNoPicture: Bool {
        captureFailure != nil && storedMediaNames.isEmpty && thumbnailData == nil && (uploadedMedia ?? []).isEmpty
    }

    /// Whether this is a persistent noise's event that nothing joined (ADR 0127).
    var isANoiseAlone: Bool { persistentNoise == true && triggeredSensors == [.audio] && (wrongPINCount ?? 0) == 0 }

    /// Whether this record could be a missed upload if the event limit removed it: a first-hand
    /// record not fully backed up and not marked to stay on this phone, since 1.8.2 status entries
    /// and interruptions as well as incidents (item 169's codex-1). Flood records, other devices'
    /// copies and synced events never count. Whether its account lets it upload is the engine's
    /// question (item 114's marker; the store keeps only these for it, item 116's Q1).
    var mayBeAMissedUpload: Bool {
        !isMirrored && sustainedCount == nil && cloudSyncState != .synced && keptLocal != true
    }

    /// Why this event has no capture — or why its first capture failed before the one
    /// bounded retry attached a photo (item 54): a `CaptureFailureReason` raw value,
    /// allow-listed on the way in from the cloud. `nil` when the capture worked, or the
    /// camera tripwire was off.
    var captureFailure: String?
    /// Original camera coverage failures or saved-clip issues, keyed by front/rear.
    /// Historical: a later retry or download never clears these reasons. Optional for old events;
    /// cloud input permits only the two camera names and known CaptureFailureReason values.
    var captureFailuresByCamera: [String: String]?

    /// Records a saved clip's partial/unverified outcome without hiding surviving evidence.
    mutating func recordCaptureIssue(_ issue: CaptureFailureReason?, camera: String) {
        guard let issue else { return }
        var issues = captureFailuresByCamera ?? [:]
        issues[camera] = issue.rawValue
        captureFailuresByCamera = issues
    }

    /// Fixed-order coverage notices, plus the existing whole-capture failure/retry explanation.
    /// A surviving camera is original evidence; only interruption recovery can label a retry.
    var captureFailureMessages: [String] {
        var messages = ["front", "rear"].compactMap { camera -> String? in
            guard let raw = captureFailuresByCamera?[camera],
                  let reason = CaptureFailureReason(rawValue: raw) else { return nil }
            let label = camera == "front" ? "Front" : "Rear"
            return "\(label) camera, original capture: \(reason.summary)."
        }
        let hasMedia = mediaFilename != nil || secondaryMediaFilename != nil || thumbnailData != nil
            || !(cloudMediaManifest ?? []).isEmpty
        // With no photo or clip the whole's reason is one of the lenses' own, and said already, but where the clip had no room and the photo failed.
        let isSaid = captureFailure.map { (captureFailuresByCamera ?? [:]).values.contains($0) } ?? true
        if let why = captureFailureSummary, messages.isEmpty || hasMedia || !isSaid {
            if !hasMedia {
                messages.append("No photo or clip - \(why).")
            } else if captureFailure.flatMap(CaptureFailureReason.init(rawValue:))?.isInterruption == true {
                messages.append("The first capture failed - \(why). This photo was taken when the camera came back.")
            } else {
                messages.append("Capture issue - \(why). Saved evidence is available.")
            }
        }
        return messages
    }

    /// For a MIRRORED event: which camera tokens the capturing device says it uploaded
    /// full-media records under (the payload's manifest, 34's metadataJSON item + B1's
    /// robustness note). Retrieval then fetches exactly what exists instead of probing every
    /// slot blindly. `nil` on local events and on mirrors of records from before the
    /// manifest existed — the blind probe remains the fallback. Optional so older saved
    /// events decode fine.
    var cloudMediaManifest: [String]?

    /// How many wrong disarm PINs this record holds (item 49): 1 on the record a wrong PIN on
    /// the armed screen's pad minted, more when further attempts landed while its capture ran;
    /// on any other record, the attempts that landed during ITS capture. `nil` on every record
    /// without one. The typing itself rides the record as a Touch trip (`triggeredSensors`
    /// holds `.touch`), so a build that predates this field reads the record as a Touch row.
    /// Optional so older saved events decode fine.
    var wrongPINCount: Int?

    /// On a cancelled countdown's record, how many countdowns were cancelled in a row on it, with no watch live between
    /// and none more than ten minutes after the one before (item 169's codex-1); nil for one. The same on the record of one that did not
    /// complete, since 1.17 (BACKLOG 290). Kept on this phone: the
    /// record iCloud holds says the first. Optional so older saved events decode fine.
    var cancelCount: Int?

    /// On the entry written at an armed session's sixth covered screen (`coversCappedKind`): how many from the sixth on were there
    /// for less than a minute; nil for none, and on every other record. Kept on this phone, as a run of cancelled countdowns'
    /// count is. A signed fact of the entry that has it (BACKLOG 290).
    var coverCount: Int?
    /// True for Sound's event of a noise that persists (ADR 0127), which is no sudden sound. Nil in every other record.
    var persistentNoise: Bool?

    /// iOS's thermal state when the record was made, as `MonitoringEngine.thermalStateName`
    /// spells it ("nominal", "fair", "serious", "critical"; item 38, the owner's choice 3):
    /// context for a clip that stops early or a phone that went dark. `nil` on records from
    /// before 1.4 and on audit rows. Optional so older saved events decode fine.
    var thermalState: String?

    /// Whether this event came from another device via iCloud rather than this device's own
    /// sensors. Only ever true for merged copies.
    var isMirrored: Bool { sourceDevice != nil }

    /// Whether this device can say of a synced record only that the record is in iCloud, not its photo or clip: another
    /// device's copy, which cannot know what became of the capture; a capture past its allowance, which never goes up (ADR
    /// 0117); and one the size limit removed before it was known to be there. Its badge reads "Record synced", in grey.
    var onlyItsRecordIsKnownSynced: Bool {
        isMirrored || filesStayOnThisPhone == true || mediaDiscarded == true || mediaDiscardUnchecked == true
    }

    /// Whether this event's full capture can be in iCloud, so that "Download full evidence from
    /// iCloud" can find something (item 118): something was captured (a photo or clip, its thumbnail,
    /// either camera it used, or another device's list of the media it uploaded), and it was uploaded,
    /// by another device (a mirrored copy) or by this iPhone (synced, or a file of it this iPhone knows
    /// landed though the rest did not: `uploadedMedia`, item 166's codex-25). Not after a capture that
    /// never happened (the camera could not start, the camera tripwire was off), and not for this
    /// iPhone's events that never uploaded (no verified account, iCloud backup off), where a tap could
    /// only end in "Nothing came back".
    var fullCaptureMayBeInICloud: Bool {
        let captured = mediaFilename != nil || secondaryMediaFilename != nil || thumbnailData != nil
            || primaryCamera != nil || secondaryCamera != nil   // a Both capture's rear photo alone (Codex's V2)
            || !(cloudMediaManifest ?? []).isEmpty
        // A check still owed means iCloud was not yet asked (codex-24). Never for a record marked to stay, whatever its
        // synced flag or receipts say: the download's fetch would name it (ADR 0097's decision 6; gpt6.2-astra-h.7).
        return captured && keptLocal != true && filesStayOnThisPhone != true   // never uploaded past the allowance (ADR 0114)
            && (isMirrored || cloudSyncState == .synced || !(uploadedMedia ?? []).isEmpty || mediaDiscardUnchecked == true)
    }

    /// The sentence Share sends with this event (item 124's F15): a status entry or an interruption
    /// record is a log entry, in the owner's words (2026-10-17); a tamper event says what triggered,
    /// and how long its clip ran.
    func shareSentence(timestamp: String) -> String {
        if isStateChange || interrupted == true {
            let sentence = sensorSummary.hasSuffix(".") ? sensorSummary : sensorSummary + "."   // a stop's ends its own
            return "Malinois log entry on \(timestamp): \(sentence)"
        }
        // A signal loss, and a record the correct PIN marked, are log entries, never a "tamper event" (BACKLOG 265's
        // group 6, part 3: W11, W10).
        if isSignalLoss { return "Malinois log entry on \(timestamp): \(Self.signalLossShareWords)" }
        // Nor is a noise that persists and that nothing joined: it is no trip, and never marked as the owner's (ADR 0127; 1.17's full review, astra-117-8).
        var text = isANoiseAlone ? "Malinois log entry on \(timestamp): \(sensorSummary)."
            : ownerAttributed == true
            ? "Malinois log entry on \(timestamp): \(shareClause) \(Self.ownerMarkShareWords)"
            : "Malinois tamper event on \(timestamp) - \(shareClause)."   // the owner's own form, 2026-12-22 (A9)
        if !durationSummary.isEmpty { text += " Recording: \(durationSummary)." }
        return text
    }

    /// W10's end: a record the log marks "You (disarm)", after its clause (part 3).
    static let ownerMarkShareWords = "while the phone was being disarmed, and the correct PIN followed, so the log marks it You "
        + "(disarm)."
    /// W11: what every signal loss shows, with no duration, stillness or cause (part 3).
    static let signalLossShareWords = "Signal loss: while armed, Malinois suspected its connection had been cut."
    /// W12: the mark on the event's screen, under "Triggered by" (part 3).
    static let ownerMarkScreenWords = "You (disarm): recorded while the phone was being disarmed, and the correct PIN followed"

    /// The capture failure in the owner's words (item 54); nil when there was none, or the
    /// raw value is one this build does not know.
    var captureFailureSummary: String? {
        captureFailure.flatMap(CaptureFailureReason.init(rawValue:))?.summary
    }

    init(id: UUID = UUID(),
         startDate: Date,
         endDate: Date,
         triggeredSensors: [SensorType],
         mediaFilename: String? = nil,
         secondaryMediaFilename: String? = nil,
         thumbnailData: Data? = nil,
         primaryCamera: String? = nil,
         primaryDuration: Double? = nil,
         secondaryCamera: String? = nil,
         secondaryDuration: Double? = nil,
         motionTrace: [Double] = [],
         audioTrace: [Double] = [],
         visionTrace: [Double]? = nil,
         cloudSyncState: CloudSyncState = .pending,
         capturedOffline: Bool? = nil,
         sustainedCount: Int? = nil,
         ownerAttributed: Bool? = nil,
         interrupted: Bool? = nil,
         interruptionCause: String? = nil,
         stateChange: String? = nil,
         sourceDevice: String? = nil,
         cloudRevision: Int? = nil,
         mediaDiscarded: Bool? = nil,
         captureFailure: String? = nil,
         captureFailuresByCamera: [String: String]? = nil,
         cloudMediaManifest: [String]? = nil,
         wrongPINCount: Int? = nil,
         thermalState: String? = nil) {
        self.id = id
        self.startDate = startDate
        self.endDate = endDate
        self.triggeredSensors = triggeredSensors
        self.mediaFilename = mediaFilename
        self.secondaryMediaFilename = secondaryMediaFilename
        self.thumbnailData = thumbnailData
        self.primaryCamera = primaryCamera
        self.primaryDuration = primaryDuration
        self.secondaryCamera = secondaryCamera
        self.secondaryDuration = secondaryDuration
        self.motionTrace = motionTrace
        self.audioTrace = audioTrace
        self.visionTrace = visionTrace
        self.cloudSyncState = cloudSyncState
        self.capturedOffline = capturedOffline
        self.sustainedCount = sustainedCount
        self.ownerAttributed = ownerAttributed
        self.interrupted = interrupted
        self.interruptionCause = interruptionCause
        self.stateChange = stateChange
        self.sourceDevice = sourceDevice
        self.cloudRevision = cloudRevision
        self.mediaDiscarded = mediaDiscarded
        self.captureFailure = captureFailure
        self.captureFailuresByCamera = captureFailuresByCamera
        self.cloudMediaManifest = cloudMediaManifest
        self.wrongPINCount = wrongPINCount
        self.thermalState = thermalState
    }

    /// The camera token each full-media upload names its record with — "front"/"rear", with
    /// "primary"/"secondary" as the uploader's fallback when no camera was recorded. Shared
    /// between the exfiltrator's record names and the payload's manifest so the two can
    /// never disagree (the one-value-two-readers lesson this codebase keeps re-learning).
    var primaryMediaToken: String { primaryCamera ?? "primary" }
    var secondaryMediaToken: String { secondaryCamera ?? "secondary" }

    /// The full-media record names a download asks iCloud for (1.8.2's step 32, item 152's lead 10). A copy from
    /// another device: the names its record lists, or every name (nil) when it lists none. This iPhone's own record:
    /// only the cameras it names, the names its own upload gave their captures (every capture this app has stored
    /// since its first build names its camera), so none for a record that names no camera, which has none in iCloud.
    /// A capture another writer saved under any other name cannot join this iPhone's record or give it a camera.
    var downloadManifest: [String]? {
        guard !isMirrored else { return cloudMediaManifest }
        var cameras: [String] = []
        for camera in [primaryCamera, secondaryCamera].compactMap({ $0 }) where !cameras.contains(camera) {
            cameras.append(camera)
        }
        return cameras
    }

    /// Whether the record names a file this iPhone does not hold (item 167's A2): each name a download asks for
    /// (`downloadManifest`) matched to the file it stands for (`holdsFile(named:)`), so another camera's file never
    /// stands in for it (codex-7 on 073e5d2). A camera whose capture failed names none. A record holds two files at
    /// most: with both here, a download can add nothing more, whatever it names. Keeps "Download full evidence from
    /// iCloud" offered, on every visit, after a download that brought one camera's file of two, until the other is here
    /// too. False when the record names none.
    var namesMediaNotHeldHere: Bool {
        guard let names = downloadManifest, !names.isEmpty else { return false }
        guard mediaFilename == nil || secondaryMediaFilename == nil else { return false }   // both slots full
        return names.contains { !holdsFile(named: $0) }
    }

    /// Whether the file a download names `token` is here (codex-7 on 073e5d2): a camera's in the slot labelled with that
    /// camera, as a download places it (`MonitoringEngine.mediaPlacement`); a legacy position's ("primary", "secondary")
    /// in that position. A camera no slot is labelled with has no file here.
    private func holdsFile(named token: String) -> Bool {
        switch token {
        case "primary": return mediaFilename != nil
        case "secondary": return secondaryMediaFilename != nil
        default:
            if primaryCamera == token { return mediaFilename != nil }
            if secondaryCamera == token { return secondaryMediaFilename != nil }
            return false
        }
    }

    /// Whether a download could bring a file of the capture this iPhone does not hold (codex-5 on 0920241): by the names
    /// a download asks for when the record has them (`namesMediaNotHeldHere`), so a capture whose only file is its
    /// second (its front failed) offers nothing once that file is here; for a copy from a version before the list of
    /// uploaded media, which names none, while its first file is not here, as before.
    var mayLackAFileHere: Bool {
        downloadManifest == nil ? mediaFilename == nil : namesMediaNotHeldHere
    }

    /// Which full-media records this event's record names, each once: the payload's manifest (34's metadataJSON item +
    /// B1's robustness note). The files held here, and those this phone knows reached iCloud (`uploadedMedia`), so a file
    /// the storage limit removed after it landed stays named, and another device, or this iPhone reinstalled, can still
    /// ask iCloud for it (DeepSeek's deepseek-1 on ce4c949, the owner's option 1). A capture uploaded before 1.8.2 has no
    /// such record of what landed: for it, the files held. Empty when the event carries none.
    var mediaManifest: [String] {
        var tokens: [String] = []
        if mediaFilename != nil { tokens.append(primaryMediaToken) }
        if secondaryMediaFilename != nil { tokens.append(secondaryMediaToken) }
        for token in uploadedMedia ?? [] where !tokens.contains(token) { tokens.append(token) }
        return tokens
    }

    var duration: TimeInterval { endDate.timeIntervalSince(startDate) }

    /// A time in a record's words as the log gives it (ADR 0100's W6): the time alone on the day it is read, the date
    /// too on another day.
    static func clockText(_ date: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(date, inSameDayAs: now) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }

    /// Recording duration(s) labeled by camera: "Front 5.0 s", "Rear 5.0 s", or both for
    /// the "Both" option (A11; the owner, 2026-12-22). Empty for stills (no meaningful clip length).
    var durationSummary: String {
        func label(_ camera: String?) -> String { camera == "rear" ? "Rear" : "Front" }
        var parts: [String] = []
        if let d = primaryDuration { parts.append("\(label(primaryCamera)) \(String(format: "%.1f s", d))") }
        if let d = secondaryDuration { parts.append("\(label(secondaryCamera)) \(String(format: "%.1f s", d))") }
        return parts.joined(separator: " · ")
    }

    /// The detail screen's words for `thermalState` (item 38): plain, and saying what iOS does
    /// at each level. Screen text, so no em-dashes.
    var thermalStateSummary: String? {
        switch thermalState {
        case "nominal":  return "Normal"
        case "fair":     return "Slightly warm"
        case "serious":  return "Hot: iOS is slowing the phone"
        case "critical": return "Overheating: iOS may shut the phone down"
        default:         return nil
        }
    }

    /// A monitoring state-change record (armed / disarmed) carries no sensor evidence and is
    /// rendered differently in the log (no media, no sync badge).
    var isStateChange: Bool { stateChange != nil }

    /// A wrong PIN on a pad other than the armed screen's (ADR 0109): the one status entry Home counts as new.
    var isWrongPINEntry: Bool { stateChange.flatMap(WrongPINPad.init(kind:)) != nil }
    /// The status entries that Home counts as new: a wrong PIN's (ADR 0109), the unlock's going off for changed faces or
    /// fingers (ADR 0056), which only whoever changed them may have seen on the PIN screen, and `LogNews`.
    var isStatusEntryCountedAsNew: Bool {
        isWrongPINEntry || stateChange == Self.unlockEnrollmentChangedKind || stateChange.flatMap(LogNews.init(kind:)) != nil
    }

    /// The existing sensorless interference diagnostic, distinct from lifecycle/status
    /// and wrong-PIN records. It reports an alarm already raised; its upload cannot itself
    /// justify another alarm. Computed from existing fields, including older cloud copies.
    var isSignalLoss: Bool {
        triggeredSensors.isEmpty && !isStateChange && interrupted != true && (wrongPINCount ?? 0) == 0
    }

    /// Whether this arm record's recorded bar is above its recorded sensitivity's floor (BACKLOG 265's group 6, part 2
    /// (c)), read on the stored whole micro-g: the one criterion of the row's words (W7) and the card's (W9). Never on
    /// another device's copy, or a record without both facts.
    var motionBarRaised: Bool {
        guard let bar = recordedMotionBar else { return false }
        return MotionMonitor.isRaised(microG: bar.microG, sensitivity: bar.sensitivity)
    }

    /// The "Motion" row of an arm record's screen (W8, part 2 (d)): the recorded bar in g rounded up to the next
    /// thousandth, so a raised bar never shows the floor's figure, and the tilt its recorded sensitivity sets; nil
    /// without both facts (before 1.15, no estimate, Motion off) or on another device's copy.
    var motionBarLine: String? {
        guard let bar = recordedMotionBar else { return nil }
        let thousandths = (bar.microG + 999) / 1000
        return String(format: "Trips on a jolt above %d.%03d g or a tilt of %.1f°", thousandths / 1000, thousandths % 1000,
                      MotionMonitor.tiltThreshold(bar.sensitivity))
    }

    /// The two Motion facts, read: this phone's own "armed" record with a bar and a sensitivity it knows, the bar one a
    /// calibration can learn, at most 1 g (a larger one, as a damaged record could carry, is not read: the end look's
    /// astra-15).
    private var recordedMotionBar: (microG: Int, sensitivity: Sensitivity)? {
        guard stateChange == "armed", !isMirrored, let microG = motionJoltBarMicroG, microG >= 0, microG <= 1_000_000,
              let sensitivity = motionSensitivity.flatMap(Sensitivity.init(rawValue:)) else { return nil }
        return (microG, sensitivity)
    }

    /// W7: an "armed" record's words when calibration raised Motion's bar (part 2 (c)), its summary, so the log's row,
    /// the entry's screen and Share's sentence read them.
    static let motionRaisedArmedWords = "Monitoring armed; Motion less sensitive: the phone was moving while it calibrated"

    /// An "armed" record's words when Motion was on and its calibration got no readings, or too few, to learn from (BACKLOG 290;
    /// approved 2026-12-22 and 2026-12-23).
    static let motionUnreadArmedWords = "Monitoring armed; Motion got no readings while it calibrated"
    static let motionTooFewArmedWords = "Monitoring armed; Motion got too few readings while it calibrated"

    /// Whether this phone's "armed" record says either: it has Motion's sensitivity and no bar.
    var motionWasUnread: Bool {
        stateChange == "armed" && !isMirrored && motionJoltBarMicroG == nil
            && motionSensitivity.flatMap(Sensitivity.init(rawValue:)) != nil
    }

    var sensorSummary: String {
        switch stateChange {
        case "armed":
            if motionWasUnread { return motionReadings == 0 ? Self.motionUnreadArmedWords : Self.motionTooFewArmedWords }
            return motionBarRaised ? Self.motionRaisedArmedWords : "Monitoring armed"
        case "disarmed": return "Monitoring disarmed"
        case "gaLifted": return "Guided Access requirement lifted for one arm"
        case "cameraError": return "Camera session failed"   // during the countdown too: no "while armed" (approved 2026-12-23)
        case "armingCancelled":   // a run of them counts on one record (item 169's codex-1)
            if let count = cancelCount, count > 1 { return "Arming cancelled before going live, \(count) times in a row" }
            return "Arming cancelled before going live"
        case "armingInterrupted":   // as a run of cancels; the count approved 2026-12-23
            if let count = cancelCount, count > 1 { return "Arming did not complete, \(count) times in a row: the app ended during the countdown" }
            return "Arming did not complete: the app ended during the countdown"
        case Self.stayedDisarmedKind?:   // approved 2026-12-23
            return "Malinois was opened again and stays disarmed: it had left the screen before it was armed."
        case "thermalSerious":    return "Phone running hot while armed"                         // item 38
        case "thermalCritical":   return "Phone overheating while armed: iOS may shut it down"
        case "soundUnavailable":  return "Sound tripwire unavailable while armed: the microphone could not be restarted"   // item 105, F-09
        case "soundRestored":     return "Sound tripwire working again"
        case "motionStalled":     return "Motion tripwire stalled and was restarted"   // item 144 (g); no length since 1.14 (item 258's Codex-4)
        case Self.motionNotBackKind?:   // 1.17, BACKLOG 290; the owner's approved words (2026-12-22)
            return "Motion tripwire unavailable while armed: its readings stopped, and restarting it didn't bring them back"
        case "reinstalled":       return Self.reinstalledWords   // item 148's 5
        case "pinChanged":        return "Malinois PIN changed in Settings; the current PIN was entered first"   // item 153's MAL-03
        case "guidedAccessEnded": return "Guided Access ended while armed; monitoring went on"   // item 153's MAL-05; item 155's A7; item 240's words
        case Self.guidedAccessEndedWhileArmingKind?:   // approved 2026-12-23
            return "Guided Access ended during the countdown; Malinois armed without it"
        case "unsyncedRemoved":   return "Events not fully backed up to iCloud were removed to make room (log full)"   // items 114, 116
        case Self.sessionRecordsRemovedKind?:   // ADR 0114, the owner's approved words (2026-12-05)
            return "Some of this armed session's records were removed to make room (log full)"
        case Self.uploadAllowanceReachedKind?:
            return "This armed session reached its 1 GB allowance of photos and clips for iCloud: Malinois does not upload "
                + "later ones, and their events and thumbnails still go to iCloud"
        case "reArmSkipped":      return "Not re-armed automatically: Malinois was closed again too soon"   // item 153's MAL-10
        case "settingsReset":     return "Settings couldn't be read and were reset to their defaults"   // codex-10
        case Self.signaturesMissingKind?:   // item 190's A3
            return "Signatures this iPhone made earlier are missing: its earlier events can no longer be shared signed"
        case "backupOff":         return "iCloud backup turned off: events recorded while it is off are never uploaded"   // item 115; item 168's deepseek-2
        case "backupOn":          return "iCloud backup turned on"
        case Self.visionStoodDownKind?:   // BACKLOG 265's group 3, part 4; the approved words (section 12)
            return "Vision tripwire unavailable while armed: this iPhone went on battery, and Battery mode Auto turns the camera off"
        case Self.visionInterruptedKind?: return "Vision tripwire unavailable while armed: iOS interrupted the camera"
        case Self.visionNotStartedKind?:  return "Vision tripwire unavailable while armed: the camera didn't start"   // 1.17; the owner's words
        case Self.visionCaptureStuckKind?:   // 1.17, BACKLOG 290; the owner's approved words (2026-12-22)
            return "Vision tripwire unavailable while armed: a photo or clip that didn't finish still has the camera"
        case Self.iCloudUnreachableKind?:   // part 5(b)
            return "iCloud unreachable while armed: this iPhone showed a network but couldn't reach iCloud, so uploads and alerts may not have gone out"
        case Self.signalLossCappedKind?:   // part 6
            return "Signal lost again while armed: later signal losses in this armed session sound the siren but are not recorded or sent to your other devices or this iPhone's paired Apple Watch"
        case Self.networkLostKind?: return "Network lost while armed"   // 1.17, BACKLOG 290; these approved 2026-12-21
        case Self.networkLossesCappedKind?:
            return "Network lost again while armed: its return, and later losses that start no alarm, are not recorded in this armed session"
        case Self.volumeLowKind?:   return "Media volume below half while armed: the siren may be hard to hear"   // part 8, W19
        case Self.batteryLow20Kind?: return "Battery at or below 20% while armed"   // W21
        case Self.sirenNotSoundedKind?:   // BACKLOG 276's mythos-14; the owner, 2026-12-15: "words approved"
            return "The siren couldn't sound during an alert: a call or another app was using the audio"
        case Self.sirenNotSoundedNoCauseKind?:   // BACKLOG 276's f5w5; the owner, 2026-12-16: "yes, words approved"
            return "The siren couldn't sound during an alert"
        case Self.storageLowKind?:   // BACKLOG 290's number 33; the owner, 2026-12-22: "Approve all"
            return "Less than 1 GB of storage left while armed: if it fills up, new events, photos and clips can't be saved"
        case Self.batteryLow10Kind?: return "Battery at or below 10% while armed: the iPhone may shut down soon"   // W22
        case Self.lapsesCappedKind?:   // BACKLOG 265's group 6, part 7; W18
            return "Malinois left the screen again while armed: later times in this armed session are not recorded or sent to your other devices or this iPhone's paired Apple Watch, unless Malinois is closed or the iPhone restarts during one"
        case Self.voiceOverOnKind?: return "VoiceOver was switched on while armed"   // 1.17, BACKLOG 290; the owner's approved words (2026-12-22)
        case Self.assistiveTouchOnKind?: return "AssistiveTouch was switched on while armed"
        case Self.voiceOverOnWhileArmingKind?: return "VoiceOver was switched on while arming"   // these two approved 2026-12-23
        case Self.assistiveTouchOnWhileArmingKind?: return "AssistiveTouch was switched on while arming"
        case Self.coveredKind?: return coveredWords   // 1.17, BACKLOG 290; the owner's approved words (2026-12-22)
        case Self.coversCappedKind?: return shorterCoversWords   // approved 2026-12-23
        case Self.countdownLapsesCappedKind?:   // BACKLOG 276's neon-6; the owner, 2026-12-15: "yes, wording approved"
            return "Malinois left the screen again while arming: later times are not recorded or sent to your other devices or this iPhone's paired Apple Watch until a new count starts, unless Malinois is closed or the iPhone restarts during one. A new count starts when Malinois arms, or when the iPhone dates a departure earlier than the last one or at least ten minutes later."
        default:         break
        }
        if let kind = stateChange, let words = Self.protectionChangeSummary(kind: kind) { return words }
        if let kind = stateChange, let words = Self.clockChangeSummary(kind: kind) { return words }   // item 113
        if let kind = stateChange, let words = Self.resumedSummary(kind: kind) { return words }   // item 153's MAL-06
        if let kind = stateChange, let words = Self.outageEndSummary(kind: kind) { return words }   // BACKLOG 265's group 3
        if let kind = stateChange, let words = Self.sirenElsewhereSummary(kind: kind) { return words }   // 1.8.2's step 26
        if let kind = stateChange, let name = Self.outputConnectedName(kind: kind) {   // BACKLOG 265's group 6, part 8; W20
            return "Audio output connected while armed: \(name.isEmpty ? "headphones or another device" : name)"
        }
        if let kind = stateChange, let words = Self.signedRecordsGoneSummary(kind: kind) { return words }   // item 182
        if let kind = stateChange, let words = Self.setAsideDeletedSummary(kind: kind) { return words }   // item 234
        if let kind = stateChange, let words = Self.iCloudMediaPurgedSummary(kind: kind) { return words }   // item 235's A10
        if let kind = stateChange, let words = Self.iCloudMediaAutoPurgedSummary(kind: kind) { return words }   // ADR 0114
        if let kind = stateChange, let pad = WrongPINPad(kind: kind) { return pad.sentence }   // ADR 0109
        if let kind = stateChange, let news = LogNews(kind: kind) { return news.words }   // BACKLOG 290
        // A status entry this build does not know (a newer build's kind, or a damaged log) is
        // never "Signal loss", which asserts an attack. The cloud decoder already drops unknown
        // kinds; this covers the local log (item 105, F-09).
        if stateChange != nil { return "Status entry this version of Malinois does not recognize" }
        if interrupted == true {
            // BACKLOG 53: say what the launch could tell; a cause this build does not know,
            // or none at all (older records, a marker with no stamp), keeps the bare sentence.
            switch interruptionCause.flatMap(InterruptionCause.init(rawValue:)) {
            // ADR 0100's decision 5: a later launch's record runs from when monitoring last ran, and says so (W6);
            // one from an earlier build, its start and end within a second, says what it said. The last sentence since 1.17
            // (field-8; the owner, 2026-12-22): two times read as if watching began again at the second. It holds whether
            // Malinois then re-armed itself, was cancelled or did not try.
            case .rebooted where Self.isStopRecordWithItsTimes(self):
                return "Monitoring interrupted: the device restarted while armed. Monitoring last ran at "
                    + "\(Self.clockText(startDate)), and the device started again at \(Self.clockText(endDate)). After a restart, "
                    + "nothing is watched until Malinois is opened again."
            case .terminated where Self.isStopRecordWithItsTimes(self):
                return "Monitoring interrupted: the app was closed or crashed while armed. Monitoring last ran at "
                    + "\(Self.clockText(startDate)); recorded when Malinois next started, at \(Self.clockText(endDate))."
            // An automatic re-arm stopped during its countdown has these too, so no "while armed" (approved 2026-12-23).
            case .rebooted:     return "Monitoring interrupted: the device restarted"
            case .terminated:   return "Monitoring interrupted: the app was closed or crashed"
            case .backgrounded: return "Monitoring interrupted: the app was sent to the background while armed"
            case .locked:       // the usual way out under Guided Access, not the only one (item 153's MAL-06)
                return "Monitoring interrupted: the device was locked, or Malinois otherwise left the screen, while armed"
            case .backgroundedDuringCountdown:
                return "Malinois left the screen before it was armed. Nothing is monitored until it is armed."   // approved 2026-12-23
            case nil:           return "Monitoring interrupted: the app closed before a clean disarm"
            }
        }
        // A sensorless event is a connectivity-blackout ("possible jamming") capture.
        var base = triggeredSensors.isEmpty ? "Signal loss"
            : triggeredSensors.map { $0.displayName }.joined(separator: ", ")
        if persistentNoise == true, triggeredSensors.contains(.audio) {   // the developer's words, 2026-12-23; what joined it stands first
            base = (triggeredSensors.filter { $0 != .audio }.map { $0.displayName } + ["Sound, a noise that persists"]).joined(separator: ", ")
        }
        if let attempts = wrongPINCount, attempts > 0 {
            base = Self.wrongPINSummary(attempts: attempts,
                                        otherSensors: triggeredSensors.filter { $0 != .touch })
        }
        if let n = sustainedCount, n > 1 { return "\(base), sustained ×\(n)" }
        return base
    }

    // MARK: - Signatures missing from the signature file (item 190's A3, the owner's "a")

    /// The status kind for signatures this iPhone made that the signature file had lost, the Keychain's list of its keys
    /// showing it (an edited backup restored): its earlier records can no longer be shared signed.
    static let signaturesMissingKind = "signaturesMissing"

    /// A later launch's record of a restart or a kill dated by its own times: from when monitoring last ran to the
    /// start-up or its writing (ADR 0100's decision 5). It is placed in the log at its start, as the signer's lines
    /// are at theirs, and its sentence ends with its times. An earlier build wrote its start and end with two reads of
    /// the clock, so they can be a microsecond apart: a span under `stopRecordSpanMinimum` is an earlier build's
    /// (gpt-6.2-astra-m.2).
    static func isStopRecordWithItsTimes(_ event: Event) -> Bool {
        event.interrupted == true && event.endDate.timeIntervalSince(event.startDate) >= stopRecordSpanMinimum
    }

    /// The shortest span of a record dated by its own times: monitoring last ran at least a moment before the start-up
    /// or the next launch found the stop.
    static let stopRecordSpanMinimum: TimeInterval = 1

    /// Whether `event` is one of the evidence signer's lines in the log, placed by its time rather than first: a
    /// statement that signed records left the log (item 182), or that signatures are missing (item 190).
    static func isSignerLine(_ event: Event) -> Bool {
        guard let kind = event.stateChange else { return false }
        return kind == signaturesMissingKind || signedRecordsGone(kind: kind) != nil
    }

    // MARK: - Signed records no longer in the log (item 182; the owner's "a", "2 - a" and wording, 2026-10-31)

    private static let signedRecordsGonePrefix = "signedRecordsGone."

    /// The status kind for signed records that left the log other than by its limit (item 182): their count, then the
    /// first and last of their starts in whole seconds since 1970 by the phone's clock, "signedRecordsGone.3.<first>.<last>";
    /// "signedRecordsGone.3" when their starts are not known. The counts and times ride in the kind, so the cloud record
    /// needs no new field.
    static func signedRecordsGoneKind(count: Int, first: Date?, last: Date?) -> String {
        guard let first = first.flatMap(wholeSeconds), let last = last.flatMap(wholeSeconds) else {
            return signedRecordsGonePrefix + String(count)
        }
        return signedRecordsGonePrefix + "\(count).\(first).\(last)"
    }

    /// What a signed-records-gone kind records; nil for any other kind or a malformed one: only the numbers as
    /// `signedRecordsGoneKind` writes them, at least one record, the first time not after the last, one time for one
    /// record, and times from 1970 to 3000.
    static func signedRecordsGone(kind: String) -> (count: Int, first: Date?, last: Date?)? {
        guard kind.hasPrefix(signedRecordsGonePrefix) else { return nil }
        let parts = kind.dropFirst(signedRecordsGonePrefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 3, let count = Int(parts[0]), String(count) == parts[0],
              count >= 1, count <= 1_000_000 else { return nil }
        guard parts.count == 3 else { return (count, nil, nil) }
        guard let first = Int64(parts[1]), String(first) == parts[1], let last = Int64(parts[2]), String(last) == parts[2],
              first >= 0, first <= last, last <= 32_503_680_000, count > 1 || first == last else { return nil }
        return (count, Date(timeIntervalSince1970: TimeInterval(first)), Date(timeIntervalSince1970: TimeInterval(last)))
    }

    /// "A signed record from Oct 14, 9:03 PM is no longer in the log", or "3 signed records, from Oct 14, 9:03 PM to
    /// Oct 15, 8:10 AM, are no longer in the log" (the owner's approved words, 2026-10-31), the times as the watch's
    /// alerts show them; without times, "A signed record is no longer in the log" or "3 signed records are no longer in
    /// the log". nil unless `kind` is one.
    static func signedRecordsGoneSummary(kind: String) -> String? {
        guard let gone = signedRecordsGone(kind: kind) else { return nil }
        guard let first = gone.first, let last = gone.last else {
            return (gone.count == 1 ? "A signed record is no longer in the log" : "\(gone.count) signed records are no longer in the log")
                + laterChecksReportIt
        }
        if gone.count == 1 { return "A signed record from \(goneTime(first)) is no longer in the log" + laterChecksReportIt }
        return "\(gone.count) signed records, from \(goneTime(first)) to \(goneTime(last)), are no longer in the log" + laterChecksReportIt
    }

    /// The end of each form: whoever hands over evidence later is not surprised by the check (A10; the owner, 2026-12-22).
    private static let laterChecksReportIt = ". Later checks of evidence from this iPhone will report it"

    // MARK: - A set-aside log deleted (item 234's A1; the owner, 2026-11-11: "1", "wording approved also")

    private static let setAsideDeletedPrefix = "setAsideDeleted."

    /// What the status entry of a set-aside log's Delete records (item 234). A Delete removed records and photos from
    /// the phone, behind the PIN, and left no record, where a disarm, a settings change and a PIN change each leave one.
    struct SetAsideDeleted: Equatable, Sendable {
        /// When the log was set aside, as its name has it; nil for a name without a time.
        var setAsideAt: Date?
        /// How many records it could read; nil when its bytes could not be read.
        var records: Int?
        /// How many of the photos and clips only it named went with it; nil when not known (an entry owed by a Delete
        /// Malinois was stopped in, item 235).
        var mediaRemoved: Int?
        /// Whether photos and clips it names were left on the iPhone: Malinois could not tell which were only its own,
        /// or could not remove one; nil when not known.
        var mediaLeft: Bool?
    }

    /// The status kind for a set-aside log deleted at the owner's word: "setAsideDeleted.<when>.<records>.<removed>.<left>":
    /// when it was set aside in whole seconds since 1970 ("-" without a time), the records it could read ("-" when
    /// they are not known), the photos and clips that went with it, and 1 when any were left, else 0; since 1.13 all three
    /// counts "-" for an entry a Delete owed when Malinois was stopped before it (item 235's A11). The numbers ride in the
    /// kind, so the cloud record needs no new field, and an older version drops a kind it does not know.
    static func setAsideDeletedKind(_ deleted: SetAsideDeleted) -> String {
        func count(_ value: Int) -> String { String(min(max(value, 0), 1_000_000)) }
        let when = deleted.setAsideAt.flatMap(wholeSeconds).map { String($0) } ?? "-"
        let records = deleted.records.map(count) ?? "-"
        // Counts not known (item 235's A11: an entry owed by a Delete Malinois was stopped in): "-".
        let removed = deleted.mediaRemoved.map(count) ?? "-"
        let left = deleted.mediaLeft.map { $0 ? "1" : "0" } ?? "-"
        return setAsideDeletedPrefix + [when, records, removed, left].joined(separator: ".")
    }

    /// What a set-aside-deleted kind records; nil for any other kind or a malformed one: only the numbers as
    /// `setAsideDeletedKind` writes them, a time from 1970 to 3000, counts up to a million, or all three counts "-".
    static func setAsideDeleted(kind: String) -> SetAsideDeleted? {
        guard kind.hasPrefix(setAsideDeletedPrefix) else { return nil }
        let parts = kind.dropFirst(setAsideDeletedPrefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        func number(_ part: Substring, upTo limit: Int64) -> Int64? {
            guard let value = Int64(part), String(value) == part, value >= 0, value <= limit else { return nil }
            return value
        }
        var when: Date?
        if parts[0] != "-" {
            guard let seconds = number(parts[0], upTo: 32_503_680_000) else { return nil }
            when = Date(timeIntervalSince1970: TimeInterval(seconds))
        }
        var records: Int?
        if parts[1] != "-" {
            guard let read = number(parts[1], upTo: 1_000_000) else { return nil }
            records = Int(read)
        }
        // Counts not known (item 235's A11): all three together, as an owed entry writes them.
        if parts[2] == "-" || parts[3] == "-" {
            guard parts[2] == "-", parts[3] == "-", records == nil else { return nil }
            return SetAsideDeleted(setAsideAt: when, records: nil, mediaRemoved: nil, mediaLeft: nil)
        }
        guard let removed = number(parts[2], upTo: 1_000_000), parts[3] == "0" || parts[3] == "1" else { return nil }
        return SetAsideDeleted(setAsideAt: when, records: records, mediaRemoved: Int(removed), mediaLeft: parts[3] == "1")
    }

    /// "A set-aside log from Nov 7, 1:25 PM was deleted: 37 records, 4 photos and clips", or, where its photos and
    /// clips were left, "... was deleted: 37 records; its photos and clips were left on this iPhone" (the owner's
    /// approved words, 2026-11-11). Claude's, for what those two do not cover: "; others were left on this iPhone"
    /// after the count of those that went, when a removal failed part of the way; no count of records when the log's
    /// bytes could not be read; "A set-aside log was deleted" for a name without a time; "1 record", "1 photo or
    /// clip". Since 1.13, an entry a Delete owed when Malinois was stopped before it (item 235's A11): "... was deleted;
    /// Malinois was stopped before it could count what went with it" (the owner's approved words, 2026-11-12, W3). nil
    /// unless `kind` is one.
    static func setAsideDeletedSummary(kind: String) -> String? {
        guard let deleted = setAsideDeleted(kind: kind) else { return nil }
        let lead = deleted.setAsideAt.map { "A set-aside log from \(goneTime($0)) was deleted" } ?? "A set-aside log was deleted"
        let records = deleted.records.map { $0 == 1 ? "1 record" : "\($0) records" }
        // An entry owed by a Delete Malinois was stopped in (item 235's A11; the owner's "wording approved", W3).
        guard let removed = deleted.mediaRemoved, let left = deleted.mediaLeft else {
            return lead + "; Malinois was stopped before it could count what went with it"
        }
        let media = removed == 1 ? "1 photo or clip" : "\(removed) photos and clips"
        let counted = lead + ": " + [records, media].compactMap { $0 }.joined(separator: ", ")
        guard left else { return counted }
        if removed > 0 { return counted + "; others were left on this iPhone" }
        return lead + (records.map { ": " + $0 } ?? "") + "; its photos and clips were left on this iPhone"
    }

    // MARK: - "Free up iCloud space..." (item 235's A10; the owner, 2026-11-12: "as you recommend, wording approved", W4)

    private static let iCloudMediaPurgedPrefix = "iCloudMediaPurged."

    /// What the status entry of the owner's "Free up iCloud space..." records (item 235's A10): the period chosen, in
    /// months, how many events' full photos and clips iCloud was asked to delete, and whether part of it failed.
    struct ICloudMediaPurged: Equatable, Sendable {
        var months: Int
        var events: Int
        var failed: Bool
    }

    /// The status kind for it: "iCloudMediaPurged.<months>.<events>.<failed>", 1 when part failed, else 0.
    static func iCloudMediaPurgedKind(_ purged: ICloudMediaPurged) -> String {
        iCloudMediaPurgedPrefix + "\(min(max(purged.months, 0), 12)).\(min(max(purged.events, 0), 1_000_000))."
            + (purged.failed ? "1" : "0")
    }

    /// What such a kind records; nil for any other kind or a malformed one: only the numbers as `iCloudMediaPurgedKind`
    /// writes them for an entry it writes, a period of 1 to 12 months and 1 to a million events.
    static func iCloudMediaPurged(kind: String) -> ICloudMediaPurged? {
        guard kind.hasPrefix(iCloudMediaPurgedPrefix) else { return nil }
        let parts = kind.dropFirst(iCloudMediaPurgedPrefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let months = Int(parts[0]), String(months) == parts[0], (1...12).contains(months),
              let events = Int(parts[1]), String(events) == parts[1], (1...1_000_000).contains(events),
              parts[2] == "0" || parts[2] == "1" else { return nil }
        return ICloudMediaPurged(months: months, events: events, failed: parts[2] == "1")
    }

    /// "Full photos and clips of 37 events older than 6 months were deleted from iCloud", with "; some couldn't be deleted"
    /// when part of it failed ("1 event", "1 month"; the owner's approved words, 2026-11-12, W4). nil unless `kind` is one.
    static func iCloudMediaPurgedSummary(kind: String) -> String? {
        guard let purged = iCloudMediaPurged(kind: kind) else { return nil }
        let events = purged.events == 1 ? "1 event" : "\(purged.events) events"
        let months = purged.months == 1 ? "1 month" : "\(purged.months) months"
        let words = "Full photos and clips of \(events) older than \(months) were deleted from iCloud"
        return purged.failed ? words + "; some couldn't be deleted" : words
    }

    /// A time as the watch's alerts show one ("Oct 14, 9:03 PM", in the phone's own format).
    private static func goneTime(_ date: Date) -> String {
        "\(date.formatted(.dateTime.month(.abbreviated).day())), \(date.formatted(date: .omitted, time: .shortened))"
    }

    /// Whole seconds since 1970, rounded down; nil for a time a kind cannot carry.
    fileprivate static func wholeSeconds(_ date: Date) -> Int64? {
        let seconds = date.timeIntervalSince1970.rounded(.down)
        guard seconds.isFinite, seconds >= 0, seconds <= 32_503_680_000 else { return nil }
        return Int64(seconds)
    }

    // MARK: - The automatic clean-up's entry (ADR 0114)

    private static let iCloudMediaAutoPurgedPrefix = "iCloudMediaAutoPurged."

    /// The status kind of the automatic clean-up's first deletion under a period on this iPhone, in the manual one's form:
    /// "iCloudMediaAutoPurged.<months>.<events>.<failed>", `events` those of which iCloud deleted a file.
    static func iCloudMediaAutoPurgedKind(_ purged: ICloudMediaPurged) -> String {
        iCloudMediaAutoPurgedPrefix + iCloudMediaPurgedKind(purged).dropFirst(iCloudMediaPurgedPrefix.count)
    }

    /// What such a kind records; nil for any other kind or a malformed one, by the manual kind's rule.
    static func iCloudMediaAutoPurged(kind: String) -> ICloudMediaPurged? {
        guard kind.hasPrefix(iCloudMediaAutoPurgedPrefix) else { return nil }
        return iCloudMediaPurged(kind: iCloudMediaPurgedPrefix + kind.dropFirst(iCloudMediaAutoPurgedPrefix.count))
    }

    /// The entry's words (the owner's, 2026-12-05): "Automatic clean-up deleted full photos and clips of 37 events older
    /// than 12 months from iCloud. Later daily clean-ups under this setting add no entry.", "1 event" and "1 month" in the
    /// singular, and " Some couldn't be deleted." after the first sentence when part failed; nil unless `kind` is one.
    static func iCloudMediaAutoPurgedSummary(kind: String) -> String? {
        guard let purged = iCloudMediaAutoPurged(kind: kind) else { return nil }
        let events = purged.events == 1 ? "1 event" : "\(purged.events) events"
        let months = purged.months == 1 ? "1 month" : "\(purged.months) months"
        let first = "Automatic clean-up deleted full photos and clips of \(events) older than \(months) from iCloud."
        return first + (purged.failed ? " Some couldn't be deleted." : "") + " Later daily clean-ups under this setting add no entry."
    }

    /// The entry that the event limit took a record of the live armed session past its first ones (ADR 0114).
    static let sessionRecordsRemovedKind = "sessionRecordsRemoved"
    /// The entry that an armed session reached its allowance of photos and clips for iCloud (ADR 0114).
    static let uploadAllowanceReachedKind = "uploadAllowanceReached"

    // MARK: - Clock changes (item 113)

    /// The status kind for a clock jump seen during a watch (item 113): "clockChanged.8040" for a
    /// clock moved forward 2 h 14 min, "clockChanged.-180" for one moved back 3 min. The jump rides
    /// in the kind, so the cloud record needs no new field.
    static func clockChangeKind(seconds: Int) -> String { "clockChanged." + String(seconds) }

    /// The jump a clock-change kind records; nil for any other kind, a malformed one, no jump, or
    /// one beyond a century. The bound uses the magnitude, which cannot trap: `abs` of the
    /// smallest Int does, and a damaged record from iCloud or the log can hold it (item 116, R10).
    /// Only the number as `clockChangeKind` writes it (1.8.2's step 32): padded with zeros or
    /// signed with a plus it reads as the same number, so a record could carry a megabyte of zeros.
    static func clockChangeSeconds(kind: String) -> Int? {
        let prefix = "clockChanged."
        let digits = kind.dropFirst(prefix.count)
        guard kind.hasPrefix(prefix), let seconds = Int(digits), String(seconds) == digits,
              seconds != 0, seconds.magnitude <= 100 * 365 * 86_400 else { return nil }
        return seconds
    }

    /// "Device clock moved forward 2 h 14 min while armed"; nil unless `kind` is a clock change.
    static func clockChangeSummary(kind: String) -> String? {
        guard let seconds = clockChangeSeconds(kind: kind) else { return nil }
        return "Device clock moved \(seconds > 0 ? "forward" : "back") \(clockJumpWords(abs(seconds))) while armed"
    }

    /// A jump in at most two units: "3 min", "2 h 14 min", "1 d 1 h".
    static func clockJumpWords(_ seconds: Int) -> String {
        let days = seconds / 86_400, hours = seconds % 86_400 / 3_600, minutes = seconds % 3_600 / 60
        if days > 0 { return hours > 0 ? "\(days) d \(hours) h" : "\(days) d" }
        if hours > 0 { return minutes > 0 ? "\(hours) h \(minutes) min" : "\(hours) h" }
        return "\(max(minutes, 1)) min"
    }

    // MARK: - A watch resumed after a lapse (item 153's MAL-06)

    /// The status kind for a live watch back on screen after a lapse: "resumed.252" for 4 min 12 s not watched. The
    /// length rides in the kind, as a clock change's does, so the cloud record needs no new field.
    static func resumedKind(seconds: Int) -> String { "resumed." + String(max(1, seconds)) }

    /// The lapse a resumed kind records, in seconds; nil for any other kind, a malformed one, or one beyond a century
    /// (a damaged record from iCloud or the log). Only the number as `resumedKind` writes it, as for a clock change.
    static func resumedSeconds(kind: String) -> Int? {
        let prefix = "resumed."
        let digits = kind.dropFirst(prefix.count)
        guard kind.hasPrefix(prefix), let seconds = Int(digits), String(seconds) == digits,
              seconds > 0, seconds <= 100 * 365 * 86_400 else { return nil }
        return seconds
    }

    /// The canonical form of a clock-change or resume kind written with its number padded, by zeros or a plus sign,
    /// which an older version's decoder read as the same number (codex-13 on 1.8.2: a copy it saved kept the padding);
    /// any other kind is returned as it is.
    static func canonicalStatusKind(_ kind: String) -> String {
        let clock = "clockChanged.", resume = "resumed."
        if kind.hasPrefix(clock), clockChangeSeconds(kind: kind) == nil, let seconds = Int(kind.dropFirst(clock.count)),
           seconds != 0, seconds.magnitude <= 100 * 365 * 86_400 {
            return clockChangeKind(seconds: seconds)
        }
        if kind.hasPrefix(resume), resumedSeconds(kind: kind) == nil, let seconds = Int(kind.dropFirst(resume.count)),
           seconds > 0, seconds <= 100 * 365 * 86_400 {
            return resumedKind(seconds: seconds)
        }
        return kind
    }

    /// "Monitoring resumed after 4 min 12 s not watched"; nil unless `kind` is a resume.
    static func resumedSummary(kind: String) -> String? {
        guard let seconds = resumedSeconds(kind: kind) else { return nil }
        return "Monitoring resumed after \(lapseWords(seconds)) not watched"
    }

    /// A lapse to the second under an hour ("45 s", "4 min 12 s"), then as a clock jump reads ("2 h 14 min").
    static func lapseWords(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s" }
        guard seconds < 3_600 else { return clockJumpWords(seconds) }
        let minutes = seconds / 60, rest = seconds % 60
        return rest > 0 ? "\(minutes) min \(rest) s" : "\(minutes) min"
    }

    // MARK: - Another screen over Malinois while armed (BACKLOG 290)

    /// Another screen over Malinois while its sensors ran: its length is the entry's own, from its start to its end, added
    /// once that screen has gone.
    static let coveredKind = "covered"
    /// Written at the armed session's sixth: from then on only one of a minute or more has an entry of its own, and this one counts
    /// the shorter ones (`coverCount`).
    static let coversCappedKind = "coversCapped"

    /// The words of a `coveredKind` entry. No length where its end is its start (not known yet), or beyond a century (a damaged
    /// entry); one under a second is told as a second.
    private var coveredWords: String {
        guard duration > 0, duration <= 100 * 365 * 86_400 else { return "Another screen covered Malinois while armed" }
        return "Another screen covered Malinois for \(Self.lapseWords(Int(max(1, duration).rounded()))) while armed"
    }

    /// The words of a `coversCappedKind` entry: with its count, or, where it has none (as it is written, on another device, or a
    /// damaged one), what has an entry of its own from then on.
    private var shorterCoversWords: String {
        guard let count = coverCount, count > 0 else {
            return "Another screen covered Malinois again while armed. From now on, only times of a minute or more get their own entry."
        }
        return count == 1 ? "Another screen covered Malinois 1 more time while armed, for less than a minute"
            : "Another screen covered Malinois \(count) more times while armed, each for less than a minute"
    }

    /// VoiceOver, and AssistiveTouch, switched on while the sensors ran (BACKLOG 290).
    static let voiceOverOnKind = "voiceOverOn"
    static let assistiveTouchOnKind = "assistiveTouchOn"
    /// Either switched on between the ARM tap and go-live, written then.
    static let voiceOverOnWhileArmingKind = "voiceOverOnWhileArming"
    static let assistiveTouchOnWhileArmingKind = "assistiveTouchOnWhileArming"

    // MARK: - Outages of a tripwire or of iCloud while armed (BACKLOG 265's group 3, parts 4, 5 and 6)

    /// The outages whose end carries its length in the kind, as a resume's does: "motionRestored.125".
    enum OutageEnd: String, CaseIterable, Sendable {
        case motion = "motionRestored", vision = "visionRestored", iCloud = "iCloudReachable", network = "networkBack"
    }

    /// Motion's readings stopped, and its restarts did not bring them back for 30 seconds of an armed session (BACKLOG 290).
    static let motionNotBackKind = "motionNotBack"
    /// A reinstall's entry (item 148's 5; the owner's words, item 242's round q), and what the empty Event Log says until it is
    /// written (BACKLOG 290).
    static let reinstalledWords = "Malinois was reinstalled: its earlier event log was deleted with the app"
    /// Vision stood down on battery under Battery mode Auto, for 30 seconds of an armed session.
    static let visionStoodDownKind = "visionStoodDown"
    /// iOS interrupted the camera while Malinois was in front, for 30 seconds of an armed session.
    static let visionInterruptedKind = "visionInterrupted"
    /// The camera, asked for with Vision to watch, did not run for 30 seconds of an armed session (BACKLOG 290).
    static let visionNotStartedKind = "visionNotStarted"
    /// A photo or clip whose time ran out kept the camera for 30 seconds more of an armed session, with Vision to watch (BACKLOG 290).
    static let visionCaptureStuckKind = "visionCaptureStuck"
    /// Two beats in a row missed iCloud while the phone showed a network.
    static let iCloudUnreachableKind = "iCloudUnreachable"
    /// The armed session's fourth signal loss: later ones write no record.
    static let signalLossCappedKind = "signalLossCapped"
    /// No network for 30 seconds of an armed session, with no alarm; and the third such loss, whose return and later ones write none (BACKLOG 290).
    static let networkLostKind = "networkLost"
    static let networkLossesCappedKind = "networkLossesCapped"
    /// The armed session's sixth lapse: later ones write no record (BACKLOG 265's group 6, part 7).
    static let lapsesCappedKind = "lapsesCapped"
    /// The sixth lapse of a run of countdowns, those with no armed session live between them and each less than ten minutes
    /// after the last: later ones write no record (BACKLOG 276's neon-6).
    static let countdownLapsesCappedKind = "countdownLapsesCapped"
    /// The media volume iOS reported below half in an armed session where a siren can sound (part 8).
    static let volumeLowKind = "volumeLow"
    /// Malinois is back on the screen after a wait, and the arm its owner had started goes no further (BACKLOG 290, stage 7).
    static let stayedDisarmedKind = "stayedDisarmed"
    /// Guided Access was on during the countdown or calibration and off as the sensors began to run (ADR 0057, amended in 1.17).
    static let guidedAccessEndedWhileArmingKind = "guidedAccessEndedWhileArming"
    /// The battery at or below 20%, and at or below 10%, while armed and unplugged (part 8).
    static let batteryLow20Kind = "batteryLow20"
    /// An alert ended with the siren asked for, never playing and failing to start, every failed start iOS refusing the
    /// audio because a call or another app had it (BACKLOG 276's mythos-14 and f5w5).
    static let sirenNotSoundedKind = "sirenNotSounded"
    /// An alert ended with the siren asked for, never playing and failing to start, for a cause not known: the player or
    /// the siren's sound refused, another error, causes that differed, or Malinois's own camera maybe having the audio
    /// (BACKLOG 276's f5w5).
    static let sirenNotSoundedNoCauseKind = "sirenNotSoundedNoCause"
    /// Whether `kind` is one of the siren's two entries (BACKLOG 276's mythos-14 and f5w5).
    static func isSirenNotSounded(_ kind: String?) -> Bool {
        kind == sirenNotSoundedKind || kind == sirenNotSoundedNoCauseKind
    }
    static let batteryLow10Kind = "batteryLow10"
    private static let outputConnectedPrefix = "outputConnected."

    /// The status kind for the first new audio output of an armed session, its name as `sirenOutputName` gives it
    /// (part 8): "outputConnected.Owner's AirPods Pro".
    static func outputConnectedKind(name: String) -> String { outputConnectedPrefix + sirenOutputName(name) }

    /// The output an output-connected kind names, "" when iOS gave none; nil for any other kind, or one whose name is not
    /// as `outputConnectedKind` writes it.
    static func outputConnectedName(kind: String) -> String? {
        guard kind.hasPrefix(outputConnectedPrefix) else { return nil }
        let name = String(kind.dropFirst(outputConnectedPrefix.count))
        return sirenOutputName(name) == name ? name : nil
    }

    /// The status kind for an outage's end after `seconds`: "visionRestored.720".
    static func outageEndKind(_ end: OutageEnd, seconds: Int) -> String { end.rawValue + "." + String(max(1, seconds)) }

    /// The outage an end's kind records, with its length; nil for any other kind, a malformed one, or one beyond a century.
    /// Only the number as `outageEndKind` writes it, as for a resume (`resumedSeconds`).
    static func outageEnd(kind: String) -> (end: OutageEnd, seconds: Int)? {
        for end in OutageEnd.allCases {
            let prefix = end.rawValue + "."
            guard kind.hasPrefix(prefix) else { continue }
            let digits = kind.dropFirst(prefix.count)
            guard let seconds = Int(digits), String(seconds) == digits,
                  seconds > 0, seconds <= 100 * 365 * 86_400 else { return nil }
            return (end, seconds)
        }
        return nil
    }

    /// An outage's end in the approved words (section 12), its length as a lapse reads (`lapseWords`): "Motion tripwire
    /// working again after 2 min 5 s without readings"; nil unless `kind` is an outage's end.
    static func outageEndSummary(kind: String) -> String? {
        guard let (end, seconds) = outageEnd(kind: kind) else { return nil }
        switch end {
        case .motion: return "Motion tripwire working again after \(lapseWords(seconds)) without readings"
        case .vision: return "Vision tripwire working again after \(lapseWords(seconds))"
        case .iCloud: return "iCloud reachable again after \(lapseWords(seconds))"
        case .network: return "Network back after \(lapseWords(seconds))"   // approved 2026-12-21
        }
    }

    // MARK: - The siren played away from this iPhone's speaker (1.8.2's step 26; ADR 0062)

    private static let sirenElsewherePrefix = "sirenElsewhere."

    /// The status kind for an alarm that played through `device`, the name iOS gives the output, kept as
    /// `sirenOutputName` keeps it: "sirenElsewhere.Owner's AirPods Pro".
    static func sirenElsewhereKind(device: String) -> String { sirenElsewherePrefix + sirenOutputName(device) }

    /// An output's name as the log keeps it, as a device label is kept: no whitespace at either end, no control or
    /// direction characters, at most 40 characters and 160 bytes; empty when iOS gave none. It rides inside the entry's
    /// kind, through iCloud too, so it is bounded here.
    static func sirenOutputName(_ raw: String) -> String {
        let scalars = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        var kept = "", bytes = 0
        for character in String(String.UnicodeScalarView(scalars)).prefix(40) {
            bytes += character.utf8.count
            guard bytes <= 160 else { break }
            kept.append(character)
        }
        return kept.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The device a siren-elsewhere kind names, "" when iOS gave none; nil for any other kind, or one whose name is not
    /// as `sirenElsewhereKind` writes it (a damaged record from iCloud or the log).
    static func sirenElsewhereDevice(kind: String) -> String? {
        guard kind.hasPrefix(sirenElsewherePrefix) else { return nil }
        let name = String(kind.dropFirst(sirenElsewherePrefix.count))
        return sirenOutputName(name) == name ? name : nil
    }

    /// "The siren played through Owner's AirPods Pro, not this iPhone's speaker"; nil unless `kind` is a siren-elsewhere
    /// kind.
    static func sirenElsewhereSummary(kind: String) -> String? {
        guard let device = sirenElsewhereDevice(kind: kind) else { return nil }
        return "The siren played through \(device.isEmpty ? "headphones or another device" : device), not this iPhone's speaker"
    }

    // MARK: - iCloud backup (item 115)

    /// The status entry written just before backup turns off; the one record that still uploads.
    static let backupOffKind = "backupOff"
    /// The status entry written when backup turns back on.
    static let backupOnKind = "backupOn"

    // MARK: - An entry that stays on this iPhone by its kind (BACKLOG 290's number 33)

    /// Free storage fell under 1 GB in an armed session that began with more.
    static let storageLowKind = "storageLow"
    /// Whether Malinois never sends this entry anywhere, whatever iCloud backup is, as our privacy file says of free storage. It waits for no
    /// upload, and nothing holds it back; its screen offers no Share, and the ZIP of another event of its armed session shows its signature as a hash
    /// alone. A log that was set aside is shared whole, with such an entry if it has one.
    var staysByItsKind: Bool { stateChange == Self.storageLowKind }

    // MARK: - News of iCloud and of this log (BACKLOG 290's second round, part 2)

    /// What happened to where the evidence goes, or to this log itself, each of which can be the tampering: a status entry that Home
    /// counts as new, in the owner's words (2026-12-22: "Approve all").
    enum LogNews: Equatable, Sendable {
        /// iCloud access was verified for another account than before (number 24), with iCloud backup on or off then: off, nothing new
        /// goes there (W12).
        case accountChanged(backupOn: Bool)
        /// So many of this phone's records were gone from iCloud and go up again (number 25); with iCloud backup off, once it is on (W11).
        case copiesMissing(Int, backupOn: Bool)
        /// iCloud's protected data was reset, and the copies with it (number 25). No number: it grows as a log that waited for
        /// the unlock is read.
        case dataReset
        /// This log was put back by a restore from a backup, its newest record at so many seconds since 1970 (number 31).
        case restored(Int64)

        private static let missingPrefix = "iCloudCopiesMissing.", backupOffSuffix = ".backupOff", restoredPrefix = "restoredFromBackup."

        /// A restored log's, whose newest record ended at `newest`; nil for a time that a kind can't carry.
        static func fromABackup(newest: Date) -> LogNews? { Event.wholeSeconds(newest).map { .restored($0) } }

        var kind: String {
            switch self {
            case .accountChanged(let backupOn): backupOn ? "iCloudAccountChanged" : "iCloudAccountChangedBackupOff"
            case .copiesMissing(let count, let backupOn): Self.missingPrefix + String(count) + (backupOn ? "" : Self.backupOffSuffix)
            case .dataReset: "iCloudDataReset"
            case .restored(let seconds): Self.restoredPrefix + String(seconds)
            }
        }

        /// Only a kind as `kind` writes it, a number between 1 and a million, a time as `wholeSeconds` gives one.
        init?(kind: String) {
            switch kind {
            case Self.accountChanged(backupOn: true).kind: self = .accountChanged(backupOn: true)
            case Self.accountChanged(backupOn: false).kind: self = .accountChanged(backupOn: false)
            case Self.dataReset.kind: self = .dataReset
            case _ where kind.hasPrefix(Self.restoredPrefix):
                guard let seconds = Int64(kind.dropFirst(Self.restoredPrefix.count)),
                      Event.wholeSeconds(Date(timeIntervalSince1970: TimeInterval(seconds))) == seconds,
                      Self.restored(seconds).kind == kind else { return nil }
                self = .restored(seconds)
            default:
                let backupOn = !kind.hasSuffix(Self.backupOffSuffix)
                let number = kind.dropFirst(Self.missingPrefix.count).dropLast(backupOn ? 0 : Self.backupOffSuffix.count)
                guard kind.hasPrefix(Self.missingPrefix), let count = Int(number), (1...1_000_000).contains(count),
                      Self.copiesMissing(count, backupOn: backupOn).kind == kind else { return nil }
                self = .copiesMissing(count, backupOn: backupOn)
            }
        }

        var words: String {
            switch self {
            case .accountChanged(backupOn: true):
                "iCloud access verified for another iCloud account than before: new events and alerts go there"
            case .accountChanged(backupOn: false):
                "iCloud access verified for another iCloud account than before"
            case .copiesMissing(let count, backupOn: true):
                "\(count) of this iPhone's events \(count == 1 ? "was" : "were") missing from iCloud and will upload again"
            case .copiesMissing(let count, backupOn: false):
                "\(count) of this iPhone's events \(count == 1 ? "was" : "were") missing from iCloud. "
                    + "\(count == 1 ? "It" : "They") will upload once iCloud backup is on."
            case .dataReset:
                "iCloud's protected data was reset, which cleared the cloud copies. This iPhone's events will upload again."
            case .restored(let seconds):   // "may": iCloud can bring them back, and a move to a new iPhone looks the same
                "This event log may come from a backup: events recorded after "
                    + Event.clockText(Date(timeIntervalSince1970: TimeInterval(seconds))) + " may be missing"
            }
        }

        var icon: String {
            switch self {
            case .accountChanged: "person.icloud"
            case .copiesMissing, .dataReset: "exclamationmark.icloud"
            case .restored: "clock.arrow.circlepath"
            }
        }
    }

    // MARK: - Entries written only while disarmed (item 252)

    /// Whether `kind` is a status entry this phone writes, or for two kinds begins, only while no armed session is live
    /// (item 252, from item 243's
    /// fable-2 and gpt6.2-astra-1; ADR 0093): a PIN change, a settings change or reset, backup turned off or on, a
    /// set-aside log's Delete, iCloud space freed, a reinstall's entry, a re-arm skipped, a countdown cancelled or
    /// interrupted before its session went live, the Guided Access requirement waived for an arm (gpt6.2-astra-e.3).
    /// Each is written from Settings or another screen behind the disarmed app's PIN, at a launch before any re-arm, or
    /// at an arm before its "armed" entry. For records made before 1.14, which name no armed session, a ZIP's window
    /// ends before one, and one that is shared is shown alone; records made since name their session, and the list is
    /// not asked (ADR 0095). Two of its kinds can be written late, inside a session (iCloud space freed, a set-aside
    /// log's Delete): for the older records that stays as it was.
    static func isWrittenOnlyWhileDisarmed(_ kind: String) -> Bool {
        writtenOnlyWhileDisarmed.contains(kind) || isProtectionChangeKind(kind)
            || kind.hasPrefix(setAsideDeletedPrefix) || kind.hasPrefix(iCloudMediaPurgedPrefix)
    }

    /// The fixed kinds of `isWrittenOnlyWhileDisarmed`.
    private static let writtenOnlyWhileDisarmed: Set<String> = [
        "pinChanged", "settingsReset", "reinstalled", backupOffKind, backupOnKind, "reArmSkipped", "armingCancelled",
        "armingInterrupted", "gaLifted", stayedDisarmedKind,
    ]

    // MARK: - Protection settings changes (item 91)

    /// The audit kind that records one protection setting switched off or on (item 91):
    /// "settingOff.camera", "settingOn.requireGuidedAccess".
    static func protectionChangeKind(_ setting: String, on: Bool) -> String {
        (on ? "settingOn." : "settingOff.") + setting
    }

    /// The audit kind that records a setting set to a value (1.8.2's step 22; item 153's MAL-09):
    /// "settingSet.responseMode.stealth", "settingSet.gracePeriod.60", "settingSet.sensitivity.motion.low".
    static func settingValueKind(_ setting: String, _ value: String) -> String {
        "settingSet.\(setting).\(value)"
    }

    /// The Face ID or Touch ID unlock went off because a face or finger was added or removed (item 278, full-18; ADR 0056):
    /// an entry of its own, with the reason, written at once.
    static let unlockEnrollmentChangedKind = protectionChangeKind("biometricUnlock", on: false) + ".changed"

    /// The protection settings a change record can name switched off or on: the switchable
    /// tripwires, by their stored names, and four settings by name (Face ID unlock since 1.8.2).
    static let protectionSettingNames: [String] = SensorType.allCases.filter { $0 != .touch }.map(\.rawValue)
        + ["requireGuidedAccess", "otherDeviceAlerts", "jammingResponse", "biometricUnlock"]

    /// Every switched kind, and every value kind of the settings with a fixed set of values (the grace period's are
    /// numbers: `isProtectionChangeKind` reads those).
    static let protectionChangeKinds: Set<String> = {
        var kinds = Set(protectionSettingNames.flatMap {
            [protectionChangeKind($0, on: false), protectionChangeKind($0, on: true)]
        })
        kinds.formUnion(ResponseMode.allCases.map { settingValueKind("responseMode", $0.rawValue) })
        for tripwire in SensorType.sensitivityTripwires {
            kinds.formUnion(Sensitivity.allCases.map { settingValueKind("sensitivity." + tripwire.rawValue, $0.rawValue) })
        }
        kinds.formUnion(CameraReadiness.allCases.map { settingValueKind("cameraReadiness", $0.rawValue) })
        kinds.formUnion(IlluminationMode.allCases.map { settingValueKind("illumination", $0.rawValue) })
        kinds.formUnion(CloudRetention.allCases.map { settingValueKind("cloudRetention", $0.rawValue) })
        kinds.insert(unlockEnrollmentChangedKind)
        return kinds
    }()

    /// Whether `kind` is a settings change record (item 91; 1.8.2's step 22): the iCloud decoder's allow-list, and the
    /// log's icon, read it. A malformed or unknown one is not.
    static func isProtectionChangeKind(_ kind: String) -> Bool { protectionChangeSummary(kind: kind) != nil }

    /// Pure (unit-tested): the log's words for a change record, or nil for any other kind.
    static func protectionChangeSummary(kind: String) -> String? {
        if kind.hasPrefix("settingSet.") { return settingValueSummary(kind: kind) }
        guard protectionChangeKinds.contains(kind) else { return nil }
        if kind == unlockEnrollmentChangedKind {
            return "Face ID or Touch ID unlock switched off: a face or finger was added or removed on this iPhone"
        }
        let on = kind.hasPrefix("settingOn.")
        let name = String(kind.drop { $0 != "." }.dropFirst())
        let state = on ? "on" : "off"
        switch name {
        case "requireGuidedAccess":
            return on ? "Guided Access required again, in Settings" : "Guided Access no longer required, in Settings"
        case "otherDeviceAlerts": return "Alerts to your other devices switched \(state) in Settings"
        case "jammingResponse":   return "Alarm on suspected attack switched \(state) in Settings"
        // Off without "in Settings": a PIN screen also turns off one that was never set up on this iPhone (ADR 0056).
        case "biometricUnlock":
            return on ? "Face ID or Touch ID unlock switched on in Settings" : "Face ID or Touch ID unlock switched off"
        case SensorType.camera.rawValue: return "Camera switched \(state) in Settings"
        default:
            guard let tripwire = SensorType(rawValue: name) else { return nil }
            return "\(tripwire.displayName) tripwire switched \(state) in Settings"
        }
    }

    /// The words for a setting set to a value (1.8.2's step 22), or nil for a malformed kind or value: a sensitivity
    /// only where Settings offers one, a grace period only as a whole number of seconds up to an hour.
    private static func settingValueSummary(kind: String) -> String? {
        let parts = kind.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, let value = parts.last else { return nil }
        switch (parts[1], parts.count) {
        case ("responseMode", 3):
            return ResponseMode(rawValue: value).map { "Response mode set to \($0.displayName) in Settings" }
        case ("sensitivity", 4):
            guard let tripwire = SensorType(rawValue: parts[2]), SensorType.sensitivityTripwires.contains(tripwire),
                  let level = Sensitivity(rawValue: value) else { return nil }
            return "\(tripwire.displayName) sensitivity set to \(level.displayName) in Settings"
        case ("gracePeriod", 3):
            guard let seconds = Int(value), String(seconds) == value, (0...3_600).contains(seconds) else { return nil }
            return "Arming delay set to \(seconds) s in Settings"
        case ("cameraReadiness", 3):
            return CameraReadiness(rawValue: value).map { "Camera battery mode set to \($0.displayName) in Settings" }
        case ("illumination", 3):
            return IlluminationMode(rawValue: value).map { "Illumination set to \($0.displayName) in Settings" }
        case ("cloudRetention", 3):
            return CloudRetention(rawValue: value).map { "iCloud photo and video storage set to \($0.displayName) in Settings" }
        default:
            return nil
        }
    }

    /// Pure (unit-tested): how a record carrying wrong disarm PINs reads (item 49). The typing
    /// is the record's Touch, so the attempt names the record instead; any other tripwire on it
    /// fired first (the attempt joined that trip's capture) and is named first.
    static func wrongPINSummary(attempts: Int, otherSensors: [SensorType]) -> String {
        let times = attempts == 1 ? "" : " \(attempts) times"
        guard !otherSensors.isEmpty else { return "Wrong PIN entered" + times }
        return otherSensors.map { $0.displayName }.joined(separator: ", ") + ", wrong PIN entered" + times
    }

    /// What the share sheet's sentence says happened ("Malinois tamper event on <date> -
    /// <clause>."): "<tripwires> triggered", except on a record carrying a wrong PIN, which
    /// names the attempt instead (item 49) — an attempt is not something that "triggered". A noise that persists has a sentence of its own.
    var shareClause: String {
        if persistentNoise == true {   // what joined it is a trip: "Device motion, Sound triggered", as any other
            var plain = self
            plain.persistentNoise = nil
            return plain.shareClause
        }
        return (wrongPINCount ?? 0) > 0 ? sensorSummary : "\(sensorSummary) triggered"
    }

    /// Compact metadata dictionary pushed as JSON in the first (tiny) CloudKit
    /// record so the essential facts land before the full photo uploads.
    ///
    /// Payload v2 (34's metadataJSON item): the fields a mirror used to LOSE — the
    /// sustained-flood count, which camera(s) captured, clip durations, the pre-upload
    /// discard marker — plus the media manifest (B1's robustness note: which full-media
    /// records exist, so retrieval fetches exactly those). All conditional, so the
    /// pre-capture fact stays as tiny as ever; absent keys are how v1 records read too, and
    /// the decoder tolerates both directions by construction.
    var metadataJSON: Data? {
        var payload: [String: Any] = [
            "v": 2,
            "id": id.uuidString,
            "startDate": ISO8601DateFormatter().string(from: startDate),
            "endDate": ISO8601DateFormatter().string(from: endDate),
            "durationSeconds": duration,
            "triggeredSensors": triggeredSensors.map { $0.rawValue },
            "motionPeak": motionTrace.max() ?? 0,
            "audioPeak": audioTrace.max() ?? -160,
            "visionPeak": visionTrace?.max() ?? 0,
            "deviceName": DeviceInfo.name,
            "capturedOffline": capturedOffline ?? false,
            "ownerAttributed": ownerAttributed ?? false,
            "interrupted": interrupted ?? false
        ]
        if let device = DeviceIdentity.current() { payload["deviceID"] = device.uuidString }   // ADR 0113
        if let n = sustainedCount { payload["sustainedCount"] = n }
        if let n = wrongPINCount, n > 0 { payload["wrongPINCount"] = n }   // item 49
        if let thermal = thermalState { payload["thermalState"] = thermal }   // item 38, choice 3
        if let cause = interruptionCause { payload["interruptionCause"] = cause }
        if let camera = primaryCamera { payload["primaryCamera"] = camera }
        if let d = primaryDuration { payload["primaryDuration"] = d }
        if let camera = secondaryCamera { payload["secondaryCamera"] = camera }
        if let d = secondaryDuration { payload["secondaryDuration"] = d }
        if mediaDiscarded == true { payload["mediaDiscarded"] = true }
        if filesStayOnThisPhone == true { payload["filesStayOnThisPhone"] = true }   // another device offers no download (ADR 0114)
        if persistentNoise == true { payload["persistentNoise"] = true }   // ADR 0127
        if let reason = captureFailure { payload["captureFailure"] = reason }
        if let failures = captureFailuresByCamera, !failures.isEmpty {
            payload["captureFailuresByCamera"] = failures
        }
        let manifest = mediaManifest
        if !manifest.isEmpty { payload["media"] = manifest }
        return try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }
}

/// What ended an armed session without a clean disarm (BACKLOG 53). Rides
/// `Event.interruptionCause` as its raw value; `BootStamp.classify` tells the first two apart.
enum InterruptionCause: String, CaseIterable, Sendable {
    /// The device restarted while armed — a force-restart, a dead battery, an OS panic. The
    /// record appears at the next launch, which after a restart means after first unlock.
    case rebooted
    /// The app alone was ended while armed: force-quit, Voice Control "Close application",
    /// an OOM or app crash, or Guided Access ending with the app closed.
    case terminated
    /// An active session was sent to the background, where iOS stops the watch (32.R6).
    case backgrounded
    /// The app left the screen while armed under Guided Access (review 3, R3.3): the lock button is
    /// the usual way to background the app there, not the only one (a call or Siri, which SECURITY.md
    /// says can interrupt), so the record names the lock with that hedge (item 153's MAL-06). The raw value stays "locked" for
    /// the records already written. Whatever the tripwires could not see during it is compared
    /// against their baselines on resume where a tripwire has a state to compare (Power, Motion).
    case locked
    /// The countdown was sent to the background before the watch went live — a swipe-away
    /// during the grace seconds (item 74, line 6). It says that Malinois waits; after a close the relaunch's
    /// "Arming did not complete" says that it waits no more (BACKLOG 290, stage 7).
    case backgroundedDuringCountdown
}

/// The PIN pads other than the armed screen's disarm pad (ADR 0109; BACKLOG item 242's A10): Home's four gates, Settings'
/// Change PIN, a set-aside log's Delete, the pad that stops an automatic re-arm and the one that resumes after a
/// reinstall. A wrong PIN on one is a status entry of the pad's own kind, "wrongPIN." and its name; the armed screen's
/// pad keeps its own record, with a photo (item 49).
enum WrongPINPad: String, CaseIterable, Sendable {
    case log, settings, test, arm, changePIN, deleteSetAside, stopReArm, resume

    /// What every one of these kinds begins with.
    static let kindPrefix = "wrongPIN."

    /// The status entry's kind for a wrong PIN on this pad.
    var kind: String { Self.kindPrefix + rawValue }

    /// The pad a status kind names; nil for any other kind, a "wrongPIN." kind naming no pad of these included, which
    /// the cloud decoder drops (ADR 0109).
    init?(kind: String) {
        guard kind.hasPrefix(Self.kindPrefix) else { return nil }
        self.init(rawValue: String(kind.dropFirst(Self.kindPrefix.count)))
    }

    /// The Event Log's sentence for this pad's entry (the owner's approved words, 2026-12-02).
    var sentence: String {
        switch self {
        case .log:            "Wrong PIN entered to view the Event Log"
        case .settings:       "Wrong PIN entered to open Settings"
        case .test:           "Wrong PIN entered to test sensors"
        case .arm:            "Wrong PIN entered to arm"
        case .changePIN:      "Wrong PIN entered to change the PIN"
        case .deleteSetAside: "Wrong PIN entered to delete a set-aside log"
        case .stopReArm:      "Wrong PIN entered to stop re-arming"
        case .resume:         "Wrong PIN entered to resume with the existing PIN"
        }
    }
}

/// A device identifier as the log keeps it (ADR 0113): decoding never fails, and a value that is not a UUID reads as none.
struct StoredDeviceIdentifier: Codable, Equatable, Hashable, Sendable {
    let uuid: UUID?

    init(uuid: UUID?) { self.uuid = uuid }

    init(from decoder: Decoder) {
        let text = (try? decoder.singleValueContainer()).flatMap { try? $0.decode(String.self) }
        uuid = text.flatMap { UUID(uuidString: $0) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let uuid { try container.encode(uuid.uuidString) } else { try container.encodeNil() }
    }
}

/// This device's identifier for its records (ADR 0113): made once and kept in the Keychain for this device only.
enum DeviceIdentity {
    /// The identifier, made the first time it is asked for; nil when it cannot be read now.
    nonisolated static func current() -> UUID? {
        #if DEBUG
        if let overrideForTesting { return overrideForTesting }
        #endif
        return KeychainService.deviceIdentifier(create: true)
    }

    #if DEBUG
    /// A test's identifier for this device, in place of the Keychain's; nil outside tests. Set on the main thread only.
    nonisolated(unsafe) static var overrideForTesting: UUID?
    #endif
}

enum DeviceInfo {
    /// Read once; avoids importing UIKit into the model layer everywhere. Written in the engine's
    /// init and at each arm, on the main actor, where every reader is (item 97: Swift 6 asks for
    /// the promise in words).
    nonisolated(unsafe) static var name: String = "Unknown Device"

    /// The hardware model identifier ("iPhone18,4") from the kernel — or, in the Simulator,
    /// from the environment the simulator sets. Empty when unavailable.
    static var modelIdentifier: String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return sim
        }
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = systemInfo.machine
        return withUnsafeBytes(of: machine) { raw in
            // Failable on purpose (lint's optional_data_string_conversion): a mangled
            // C-string degrades to "" → `marketingName` → plain "iPhone", never garbage.
            String(bytes: raw.prefix(while: { $0 != 0 }), encoding: .utf8) ?? ""
        }
    }

    /// Marketing name for a model identifier — the device-label FALLBACK (owner's call,
    /// 2026-08-30): iOS reports a generic "iPhone" to apps, so an unlabeled device's mirrors
    /// were anonymous; the model name is clearer, and two same-model devices in one log is
    /// less confusing than two called "iPhone". Pure (unit-tested). Unknown identifiers pass
    /// through unchanged — "iPhone20,1" is honest where a guessed name would be wrong — and
    /// an empty identifier falls back to plain "iPhone". The table is generated from the
    /// SDK's own device-type registry (`xcrun simctl list devicetypes`), not memory; extend
    /// it per new hardware generation, with every identifier a model answers to (Xcode lists a
    /// second one for some, such as the 18 Pro Max's iPhone19,7). `Item82FoldableTests` reads that
    /// registry and fails, naming each one, when an iPhone in it is missing here (item 82: the
    /// iPhone Duo was).
    static func marketingName(forIdentifier id: String) -> String {
        guard !id.isEmpty else { return "iPhone" }
        return modelNames[id] ?? id
    }

    private static let modelNames: [String: String] = [
        "iPhone11,2": "iPhone XS",        "iPhone11,4": "iPhone XS Max",
        "iPhone11,6": "iPhone XS Max",    "iPhone11,8": "iPhone XR",
        "iPhone12,1": "iPhone 11",        "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE (2nd generation)",
        "iPhone13,1": "iPhone 12 mini",   "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro",    "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,2": "iPhone 13 Pro",    "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,4": "iPhone 13 mini",   "iPhone14,5": "iPhone 13",
        "iPhone14,6": "iPhone SE (3rd generation)",
        "iPhone14,7": "iPhone 14",        "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro",    "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15",        "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro",    "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro",    "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16",        "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e",
        "iPhone18,1": "iPhone 17 Pro",    "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,3": "iPhone 17",        "iPhone18,4": "iPhone Air",
        "iPhone18,5": "iPhone 17e",
        "iPhone19,2": "iPhone 18 Pro",    "iPhone19,3": "iPhone 18 Pro Max",
        "iPhone19,4": "iPhone Duo",       "iPhone19,7": "iPhone 18 Pro Max"
    ]
}
