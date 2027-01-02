//
//  Event+Evidence.swift
//  Malinois
//
//  A record as evidence signing signs it (`EvidenceForm`'s record layout): its facts, in a fixed order,
//  and its attachments, each covered by its hash. Every stored field of `Event` is either a fact here or named in
//  `notEvidenceFields` with the reason, and a test holds the two lists to the type, so a new field cannot join the log
//  without someone deciding whether it is evidence.
//

import Foundation

extension Event {
    /// The stored fields that are not facts, each with the reason.
    static let notEvidenceFields: [String: String] = [
        "id": "the statement names the record by it",
        "mediaFilename": "a file name on this phone; the attachment covers the file itself",
        "secondaryMediaFilename": "a file name on this phone; the attachment covers the file itself",
        "visionReferenceFilename": "a file name on this phone; the attachment covers the file itself",
        "thumbnailData": "covered by its attachment's hash",
        "motionTrace": "covered by its attachment's hash",
        "audioTrace": "covered by its attachment's hash",
        "visionTrace": "covered by its attachment's hash",
        "cloudSyncState": "upload bookkeeping, which changes as the upload goes",
        "sourceDevice": "marks another device's copy, which this phone does not sign",
        "sourceDeviceIdentifier": "the identifier another device's copy carried, which this phone does not sign",
        "cloudRevision": "upload bookkeeping: the generation of the record iCloud holds",
        "mediaDiscardUnchecked": "upload bookkeeping, kept on this phone only",
        "uploadedMedia": "upload bookkeeping, kept on this phone only",
        "receiptEpoch": "upload bookkeeping, kept on this phone only",
        "keptLocal": "whether the record may upload, not what it records",
        "filesStayOnThisPhone": "whether the record's files may upload, not what it records",
        "backupUndecided": "an old mark of whether the record may upload, read and no longer written",
        "armedSession": "which status entries a ZIP shows beside the record: the phone's bookkeeping",
        "cloudMediaManifest": "another device's list of its uploads, on its copies only",
        "thumbnailCameraUnknown": "a label for the screen on this phone's copies, of a thumbnail its attachment covers",
        "soundWasNotAllowed": "keeps Home quiet at your own arm; that Sound had no readings is the fact",
        "motionWasNotAllowed": "keeps Home quiet at your own arm; that Motion had no readings is the fact",
    ]

    /// The record's facts, in their fixed order, every one always present (null when the record has no value), but the
    /// last: the time of a slow Vision trip's still, `visionReferenceTakenAt`, only in a record with one (ADR
    /// 0081's decision 4), so that no record without one changes, and none is signed again for it. Times and lengths are
    /// whole milliseconds, null when none can hold them (a damaged log's); a flag the record leaves unset is false, as
    /// the app reads it. So are those added since: each stands behind the ones before it, and only in a record that has it.
    var evidenceFacts: [EvidenceJSON.Member] {
        func text(_ value: String?) -> EvidenceJSON { value.map(EvidenceJSON.string) ?? .null }
        func number(_ value: Int?) -> EvidenceJSON { value.map { EvidenceJSON.int(Int64($0)) } ?? .null }
        func time(_ date: Date) -> EvidenceJSON { EvidenceForm.milliseconds(since1970: date).map(EvidenceJSON.int) ?? .null }
        func length(_ seconds: Double?) -> EvidenceJSON {
            seconds.flatMap { EvidenceForm.milliseconds($0) }.map(EvidenceJSON.int) ?? .null
        }
        // Each camera once, in the order of their names' bytes, so the dictionary's own order never shows.
        let failures = (captureFailuresByCamera ?? [:])
            .sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
            .map { EvidenceJSON.Member($0.key, .string($0.value)) }
        var facts = [
            EvidenceJSON.Member("startDate", time(startDate)),
            EvidenceJSON.Member("endDate", time(endDate)),
            EvidenceJSON.Member("triggeredSensors", .array(triggeredSensors.map { EvidenceJSON.string($0.rawValue) })),
            EvidenceJSON.Member("stateChange", text(stateChange)),
            EvidenceJSON.Member("interrupted", .bool(interrupted == true)),
            EvidenceJSON.Member("interruptionCause", text(interruptionCause)),
            EvidenceJSON.Member("sustainedCount", number(sustainedCount)),
            EvidenceJSON.Member("wrongPINCount", number(wrongPINCount)),
            EvidenceJSON.Member("cancelCount", number(cancelCount)),
            EvidenceJSON.Member("ownerAttributed", .bool(ownerAttributed == true)),
            EvidenceJSON.Member("capturedOffline", .bool(capturedOffline == true)),
            EvidenceJSON.Member("thermalState", text(thermalState)),
            EvidenceJSON.Member("captureFailure", text(captureFailure)),
            EvidenceJSON.Member("captureFailuresByCamera", failures.isEmpty ? .null : .object(failures)),
            EvidenceJSON.Member("primaryCamera", text(primaryCamera)),
            EvidenceJSON.Member("primaryDuration", length(primaryDuration)),
            EvidenceJSON.Member("secondaryCamera", text(secondaryCamera)),
            EvidenceJSON.Member("secondaryDuration", length(secondaryDuration)),
            EvidenceJSON.Member("mediaDiscarded", .bool(mediaDiscarded == true)),
        ]
        if let taken = visionReferenceTakenAt { facts.append(EvidenceJSON.Member("visionReferenceTakenAt", time(taken))) }
        // An "armed" record's Motion bar and sensitivity: last, and only when present,
        // so a record without them signs byte for byte as before.
        if let bar = motionJoltBarMicroG { facts.append(EvidenceJSON.Member("motionJoltBarMicroG", .int(Int64(bar)))) }
        if let sensitivity = motionSensitivity { facts.append(EvidenceJSON.Member("motionSensitivity", .string(sensitivity))) }
        if let readings = motionReadings { facts.append(EvidenceJSON.Member("motionReadings", .int(Int64(readings)))) }
        // The count of the shorter covered screens, likewise.
        if let covers = coverCount { facts.append(EvidenceJSON.Member("coverCount", .int(Int64(covers)))) }
        if persistentNoise == true { facts.append(EvidenceJSON.Member("persistentNoise", .bool(true))) }   // likewise (ADR 0127)
        // The seven of 1.18, likewise. Their names and this order stand in every ZIP that is shared, so a later fact goes behind them (ADR 0132).
        for (name, isSo) in [("soundHadNoReadings", soundHadNoReadings), ("visionHadNoCamera", visionHadNoCamera), ("armedByItself", armedByItself),
                             ("volumeWentBelowHalf", volumeWentBelowHalf), ("visionWatchedTheMove", visionWatchedTheMove)] where isSo == true {
            facts.append(EvidenceJSON.Member(name, .bool(true)))
        }
        let lost = Self.camerasInOrder(camerasLost ?? [])
        if !lost.isEmpty { facts.append(EvidenceJSON.Member("camerasLost", .array(lost.map(EvidenceJSON.string)))) }
        if armedOnBattery == true { facts.append(EvidenceJSON.Member("armedOnBattery", .bool(true))) }
        return facts
    }

    /// `cameras` as `camerasLost` has them: "front", then "rear", each once, and no other name.
    static func camerasInOrder(_ cameras: [String]) -> [String] { ["front", "rear"].filter(cameras.contains) }

    /// The record's attachments, in their fixed order: its photo or clip files (`primary`, `secondary`: their digests,
    /// which the caller reads, knowing where the files are), the Vision reference still (`visionReference`),
    /// the thumbnail, and each sensor trace with samples.
    func evidenceAttachments(primary: EvidenceForm.Digest?, secondary: EvidenceForm.Digest?,
                             visionReference: EvidenceForm.Digest? = nil) -> [EvidenceForm.Attachment] {
        var attachments: [EvidenceForm.Attachment] = []
        if let primary { attachments.append(EvidenceForm.Attachment(name: "primary", digest: primary)) }
        if let secondary { attachments.append(EvidenceForm.Attachment(name: "secondary", digest: secondary)) }
        if let visionReference { attachments.append(EvidenceForm.Attachment(name: "visionReference", digest: visionReference)) }
        if let thumbnailData {
            attachments.append(EvidenceForm.Attachment(name: "thumbnail", digest: EvidenceHash.digest(of: thumbnailData)))
        }
        let traces = [("motionTrace", motionTrace), ("audioTrace", audioTrace), ("visionTrace", visionTrace ?? [])]
        for (name, samples) in traces where !samples.isEmpty {
            attachments.append(EvidenceForm.Attachment(name: name, digest: EvidenceHash.digest(of: EvidenceForm.traceBytes(samples))))
        }
        return attachments
    }

    /// One revision of the record, ready to sign: its `revision` number, the phone's clock at signing, and the app's
    /// version and build ("1.10 (81)").
    func evidenceRecord(revision: Int64, signedAt: Date, app: String,
                        primary: EvidenceForm.Digest?, secondary: EvidenceForm.Digest?,
                        visionReference: EvidenceForm.Digest? = nil) -> EvidenceForm.Record {
        // The phone's clock now is always a whole number of milliseconds since 1970 well inside the range.
        EvidenceForm.Record(id: id, revision: revision, signedAt: EvidenceForm.milliseconds(since1970: signedAt) ?? 0, app: app,
                            facts: evidenceFacts,
                            attachments: evidenceAttachments(primary: primary, secondary: secondary, visionReference: visionReference))
    }
}

/// What a record of this phone's is, apart from its ID: its start, its kind (an incident, or which status entry) and
/// whether it is an interruption record, which the app never changes once it has made a record:
/// a row under a signed record's ID with another is another record. The log's limit
/// chooses its pool by the last two (`EventStore.pruneToCountCap`).
struct RecordIdentity: Hashable, Codable, Sendable {
    /// When the record started, in milliseconds by the phone's clock, as its "startDate" fact holds it.
    let start: Int64?
    /// Its "stateChange" fact: nil for an incident.
    let kind: String?
    /// Its "interrupted" fact: a record of monitoring interrupted, which the log's limit counts with the status entries.
    let interrupted: Bool

    init(start: Int64?, kind: String?, interrupted: Bool = false) {
        self.start = start
        self.kind = kind
        self.interrupted = interrupted
    }
}

extension Event {
    /// This record's identity (`RecordIdentity`).
    var evidenceIdentity: RecordIdentity {
        RecordIdentity(start: EvidenceForm.milliseconds(since1970: startDate), kind: stateChange, interrupted: interrupted == true)
    }
}
