//
//  RecordTableRecords.swift
//  MalinoisTests
//
//  The records of the table of every kind of entry (BACKLOG item 290; docs/design/1.17/event-log.md, stage 1, Appendix B):
//  every kind of status entry, every family of kinds with its smallest, its largest and refused values, the incidents, the
//  mixes of fields that can be stored, one record's moments, and each stored field missing, empty, false or zero. The kinds
//  are spelled out here, never taken from the app's constants: the table is what a change of those is compared with.
//  `RecordTable` asks the app about each; `Item290RecordTableTests` compares the answers with the kept file.
//

import Foundation
@testable import Malinois

/// One record of the table.
struct TableRecord {
    let name: String
    let event: Event
    /// The times its words can give, by the name the table shows in their place: a time's text depends on where it is read.
    var times: [String: Date] = [:]
    /// The copies of it that another device's reader is asked for.
    var copies: [TableCopy] = [.today]
    /// Asked of a whole store and engine too (`RecordTable.askedByRunning`).
    var isAMix = false
}

/// How a copy reaches another device.
enum TableCopy: String {
    /// As this version writes the record.
    case today = "copy"
    /// As 1.1 to 1.14 wrote it: with no identifier of the device.
    case withoutIdentifier = "copy from before 1.15"
    /// As 1.0 wrote it: another record type, every field in the clear, no revision, and eleven facts in its JSON. A status entry in
    /// this form was written only by builds between 1.0 and 1.1; the reader still takes one.
    case ofVersion10 = "copy from 1.0"
}

@MainActor
enum TableRecords {
    /// Every record has this ID, so that no row depends on another's place.
    static let id = UUID(uuidString: "7A1E0000-0000-4000-8000-000000000001") ?? UUID()
    /// The armed session the records name, where they name one.
    static let session = "7A1E0000-0000-4000-8000-000000000002"
    /// 4 March 2026, 05:06:07.25 UTC: a day that is over, so that no text says only the time.
    static let start = TestApp.date(2026, 3, 4, 5, 6).addingTimeInterval(7.25)
    private static let noImage = Data([0xFF, 0xD8, 0xFF, 0xD9])

    static var all: [TableRecord] { fixedKinds + families + refusedKinds + armedEntries + incidents + interruptions + mixes + moments }

    /// A record, lasting `lasting` seconds, changed by `change`.
    static func made(_ sensors: [SensorType] = [], lasting: TimeInterval = 5, kind: String? = nil, motion: [Double] = [],
                     audio: [Double] = [], _ change: (inout Event) -> Void = { _ in }) -> Event {
        var event = Event(id: id, startDate: start, endDate: start.addingTimeInterval(lasting), triggeredSensors: sensors,
                          motionTrace: motion, audioTrace: audio, cloudSyncState: .pending, stateChange: kind)
        change(&event)
        return event
    }

    private static func entry(_ kind: String, _ times: [String: Date] = [:]) -> TableRecord {
        TableRecord(name: "entry " + kind, event: made(lasting: 0, kind: kind), times: times)
    }

    private static func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    // MARK: - Every fixed kind

    /// The fixed kinds of 1.18, 65. 1.16 had 33 and 1.17 had 51: those marked are new since.
    static let fixed = [
        "armed", "disarmed", "gaLifted", "cameraError", "armingCancelled", "armingInterrupted", "thermalSerious", "thermalCritical",
        "soundUnavailable", "soundRestored", "motionStalled", "motionNotBack" /* new */, "reinstalled", "pinChanged",
        "guidedAccessEnded", "unsyncedRemoved", "sessionRecordsRemoved", "uploadAllowanceReached", "reArmSkipped", "settingsReset",
        "signaturesMissing", "backupOff", "backupOn", "visionStoodDown", "visionInterrupted", "visionNotStarted" /* new */,
        "visionCaptureStuck" /* new */, "iCloudUnreachable", "signalLossCapped", "volumeLow", "batteryLow20", "batteryLow10",
        "networkLost" /* new */, "networkLossesCapped" /* new */,
        "sirenNotSounded", "sirenNotSoundedNoCause", "storageLow" /* new */, "lapsesCapped", "countdownLapsesCapped",
        "iCloudAccountChanged" /* new */, "iCloudAccountChangedBackupOff" /* new */, "iCloudDataReset" /* new */,
        "settingOff.biometricUnlock.changed", /* new */
        "covered", /* and all below: new */ "coversCapped", "voiceOverOn", "voiceOverOnWhileArming", "assistiveTouchOn",
        "assistiveTouchOnWhileArming", "guidedAccessEndedWhileArming", "stayedDisarmed",
        // New in 1.18.
        "visionNoPictures", "soundUnavailableRepeatedly", "visionUnavailableRepeatedly", "biometricRefused.log", "biometricRefused.test",
        "iCloudOffOrSignedOut", "iCloudAvailableAgain", "sirenInterrupted", "sirenInterruptedNoCause", "armingLeftUntouched", "iCloudAlertsOff", "iCloudAlertsPartlyOff",
        "eventsNotSaved",
        "newSigningKey",
    ]
    private static let endsOrArms: Set<String> = ["armed", "disarmed", "armingCancelled", "reArmSkipped", "reinstalled"]

    static var fixedKinds: [TableRecord] {
        fixed.map { kind in
            var record = entry(kind)
            if endsOrArms.contains(kind) { record.copies = [.today, .withoutIdentifier, .ofVersion10] }
            record.isAMix = kind == "thermalSerious"
            return record
        }
    }

    // MARK: - Every family

    /// The settings that a change's kind can name switched on or off, and the values of those set to one.
    static let switched = ["motion", "power", "proximity", "audio", "vision", "camera", "requireGuidedAccess", "otherDeviceAlerts",
                           "jammingResponse", "biometricUnlock", "clipAudio" /* new in 1.18 */]
    static let setTo: [(setting: String, values: [String])] = [
        ("responseMode", ["alert", "stealth", "siren"]),
        ("sensitivity.motion", ["low", "medium", "high"]), ("sensitivity.audio", ["low", "medium", "high"]),
        ("sensitivity.vision", ["low", "medium", "high"]), ("sensitivity.touch", ["low", "medium", "high"]),
        ("gracePeriod", ["0", "60", "3600"]),
        ("cameraReadiness", ["instant", "auto", "battery"]),
        ("illumination", ["off", "auto", "on"]),
        ("cloudRetention", ["forever", "manual", "months1", "months3", "months6", "months12"]),
        // New in 1.18.
        ("cameraPosition", ["front", "rear", "auto", "both"]), ("captureMode", ["photo", "clip", "clip5", "untilClear"]),
    ]
    static let pads = ["log", "settings", "test", "arm", "changePIN", "deleteSetAside", "stopReArm", "resume"]
    /// A hundred years in seconds, the most that a kind's length may say.
    private static let century = "3153600000"
    /// The last second a kind's time may name, at the end of the year 2999.
    private static let last = "32503680000"

    static var families: [TableRecord] {
        var records = switched.flatMap { [entry("settingOn." + $0), entry("settingOff." + $0)] }
        records += setTo.flatMap { set in set.values.map { entry("settingSet.\(set.setting).\($0)") } }
        records += pads.map { entry("wrongPIN." + $0) }
        for outage in ["resumed", "motionRestored", "visionRestored", "iCloudReachable", "networkBack"] {
            records += ["1", "95", "7325", century].map { entry("\(outage).\($0)") }
        }
        records += ["1", "-1", "-7200", century, "-" + century].map { entry("clockChanged.\($0)") }
        for output in ["sirenElsewhere.", "outputConnected."] {
            records += ["", "AirPods Pro", "Kitchen. HomePod", String(repeating: "a", count: 40)].map { entry(output + $0) }
        }
        records += [entry("signedRecordsGone.1"), entry("signedRecordsGone.3"), entry("signedRecordsGone.1000000"),
                    entry("signedRecordsGone.1.1772000000.1772000000", ["first": at(1_772_000_000)]),
                    entry("signedRecordsGone.3.1772000000.1772090000", ["first": at(1_772_000_000), "last": at(1_772_090_000)]),
                    entry("signedRecordsGone.1000000.0.\(last)", ["first": at(0), "last": at(32_503_680_000)])]
        records += [entry("setAsideDeleted.-.-.-.-"), entry("setAsideDeleted.0.-.0.1", ["set aside": at(0)]),
                    entry("setAsideDeleted.1772000000.0.0.0", ["set aside": at(1_772_000_000)]),
                    entry("setAsideDeleted.1772000000.1.1.0", ["set aside": at(1_772_000_000)]),
                    entry("setAsideDeleted.1772000000.12.3.1", ["set aside": at(1_772_000_000)]),
                    entry("setAsideDeleted.1772000000.-.-.-", ["set aside": at(1_772_000_000)]),
                    entry("setAsideDeleted.\(last).1000000.1000000.1", ["set aside": at(32_503_680_000)])]
        for purge in ["iCloudMediaPurged", "iCloudMediaAutoPurged"] {
            records += ["1.1.0", "6.37.1", "12.1000000.1"].map { entry("\(purge).\($0)") }
        }
        // New in 1.18, these two and the clean-ups that were cut off or never confirmed.
        for away in ["timeAway", "timeAwayBeforeStop"] {
            records += ["2.1", "6.252", "9.3840", "1000000." + century].map { entry("\(away).\($0)") }
        }
        for purge in ["iCloudMediaPurgeStopped", "iCloudMediaPurgeUnconfirmed"] { records += ["1", "6", "12"].map { entry("\(purge).\($0)") } }
        records += ["1", "12", "1000000"].flatMap { [entry("iCloudCopiesMissing." + $0), entry("iCloudCopiesMissing.\($0).backupOff")] }
        records += [entry("restoredFromBackup.0", ["restored": at(0)]),
                    entry("restoredFromBackup.1772000000", ["restored": at(1_772_000_000)]),
                    entry("restoredFromBackup.\(last)", ["restored": at(32_503_680_000)])]
        return records
    }

    /// Texts no version writes: unknown, empty, or a family's spelled another way or out of its bounds. This phone's own log keeps
    /// one and says that it does not know it; from iCloud it is refused.
    static let refused = [
        "", "aKindOfALaterVersion", "Armed", "armed ", "settingOff.touch", "settingOn.biometricUnlock.changed",
        "settingSet.sensitivity.power.low", "settingSet.sensitivity.low", "settingSet.gracePeriod.3601", "settingSet.gracePeriod.060",
        "settingSet.gracePeriod.", "settingSet.responseMode.loud", "settingSet.cameraReadiness.batterySaver",
        "wrongPIN.", "wrongPIN.Log", "wrongPIN.disarm", "resumed.", "resumed.0", "resumed.095", "resumed.3153600001",
        "motionRestored.0125", "visionRestored.x", "iCloudReachable.0", "clockChanged.0", "clockChanged.060", "clockChanged.+60",
        "clockChanged.3153600001", "sirenElsewhere", "sirenElsewhere. AirPods", "sirenElsewhere." + String(repeating: "a", count: 41),
        "outputConnected", "outputConnected.AirPods ", "signedRecordsGone.0", "signedRecordsGone.03", "signedRecordsGone.1000001",
        "signedRecordsGone.3.100", "signedRecordsGone.3.200.100", "signedRecordsGone.1.100.200", "setAsideDeleted.-.5.-.-",
        "setAsideDeleted.01.0.0.0", "setAsideDeleted.0.0.0.2", "setAsideDeleted.0.0.0", "iCloudMediaPurged.0.1.0",
        "iCloudMediaPurged.13.1.0", "iCloudMediaPurged.6.0.0", "iCloudMediaPurged.06.37.0", "iCloudMediaPurged.6.37.2",
        "iCloudMediaAutoPurged.0.1.0", "iCloudMediaAutoPurged.6.37.2", "iCloudCopiesMissing.", "iCloudCopiesMissing.0",
        "iCloudCopiesMissing.01", "iCloudCopiesMissing.1000001", "iCloudCopiesMissing.5.backupOn", "restoredFromBackup.",
        "restoredFromBackup.-1", "restoredFromBackup.007", "restoredFromBackup.32503680001",
        "timeAway", "timeAway.", "timeAway.9", "timeAway.1.60", "timeAway.9.0", "timeAway.09.60", "timeAway.9.060", "timeAway.9.60.1",
        "timeAway.1000001.60", "timeAway.9.3153600001", "timeAwayBeforeStop.1.60", "timeAwayBeforeStop.9", "timeAwayBeforeStop.9.-60",
        "biometricRefused.", "biometricRefused.settings", "settingSet.cameraPosition.top", "settingSet.captureMode.clip3",
        "settingSet.clipAudio.on", "iCloudMediaPurgeStopped.", "iCloudMediaPurgeStopped.0", "iCloudMediaPurgeStopped.13",
        "iCloudMediaPurgeStopped.06", "iCloudMediaPurgeStopped.6.1", "iCloudMediaPurgeUnconfirmed.0", "iCloudMediaPurgeUnconfirmed.13",
    ]
    static var refusedKinds: [TableRecord] { refused.map { entry($0) } }

    // MARK: - Entries with more than their kind

    static var armedEntries: [TableRecord] {
        func armed(_ name: String, bar: Int?, _ sensitivity: String?) -> TableRecord {
            TableRecord(name: "entry armed, " + name, event: made(lasting: 0, kind: "armed") {
                $0.motionJoltBarMicroG = bar
                $0.motionSensitivity = sensitivity
            })
        }
        return [
            armed("Motion's bar at zero", bar: 0, "medium"), armed("Motion's bar raised, low", bar: 900_000, "low"),
            armed("Motion's bar raised, medium", bar: 900_000, "medium"), armed("Motion's bar raised, high", bar: 900_000, "high"),
            armed("Motion's bar beyond 1 g", bar: 1_000_001, "medium"), armed("a bar with no sensitivity", bar: 900_000, nil),
            armed("a sensitivity with no bar", bar: nil, "medium"), armed("a sensitivity not known", bar: 900_000, "extreme"),
            TableRecord(name: "entry armingCancelled, three in a row", event: made(lasting: 0, kind: "armingCancelled") { $0.cancelCount = 3 }),
            TableRecord(name: "entry armingCancelled, one", event: made(lasting: 0, kind: "armingCancelled") { $0.cancelCount = 1 }),
            TableRecord(name: "entry armingInterrupted, three in a row", event: made(kind: "armingInterrupted") { $0.cancelCount = 3 }),
            TableRecord(name: "entry armed, Motion with no readings", event: made(lasting: 0, kind: "armed") {
                ($0.motionSensitivity, $0.motionReadings) = ("medium", 0)
            }),
            TableRecord(name: "entry armed, Motion with too few readings", event: made(lasting: 0, kind: "armed") {
                ($0.motionSensitivity, $0.motionReadings) = ("medium", 1)
            }),
            TableRecord(name: "entry covered, two minutes", event: made(lasting: 120, kind: "covered")),
            TableRecord(name: "entry covered, half a second", event: made(lasting: 0.5, kind: "covered")),
            TableRecord(name: "entry coversCapped, one", event: made(lasting: 0, kind: "coversCapped") { $0.coverCount = 1 }),
            TableRecord(name: "entry coversCapped, three", event: made(lasting: 0, kind: "coversCapped") { $0.coverCount = 3 }),
            TableRecord(name: "entry pinChanged, kept on this phone", event: made(lasting: 0, kind: "pinChanged") { $0.keptLocal = true }),
        ]
    }

    // MARK: - Incidents

    static var incidents: [TableRecord] {
        let everyForm: [TableCopy] = [.today, .withoutIdentifier, .ofVersion10]
        return [
            TableRecord(name: "trip", event: made([.touch]), copies: everyForm, isAMix: true),
            TableRecord(name: "trip, two tripwires with their readings",
                        event: made([.power, .motion], motion: [0.5, 1.5], audio: [-60, -20.5])),
            TableRecord(name: "trip, every tripwire", event: made(SensorType.allCases)),
            TableRecord(name: "trip, Vision alone", event: made([.vision]) { $0.visionTrace = [0.25, 0.5] }),
            TableRecord(name: "trip, Vision's slow check, with its still", event: made([.vision]) {
                $0.visionReferenceFilename = "7A1E0000-0000-4000-8000-000000000003.jpg"
                $0.visionReferenceTakenAt = start.addingTimeInterval(-30)
            }),
            TableRecord(name: "trip, with no network", event: made([.touch]) { $0.capturedOffline = true }),
            TableRecord(name: "trip, running hot", event: made([.touch]) { $0.thermalState = "serious" }),
            TableRecord(name: "trip, a heat not known", event: made([.touch]) { $0.thermalState = "melting" }),
            TableRecord(name: "trip, marked as yours", event: made([.touch]) { $0.ownerAttributed = true }, isAMix: true),
            TableRecord(name: "trip, kept on this phone", event: made([.touch]) { $0.keptLocal = true }),
            TableRecord(name: "trip, past the allowance", event: made([.touch]) { withAPhoto(&$0); $0.filesStayOnThisPhone = true }),
            TableRecord(name: "trip, its photo lost", event: made([.touch]) { $0.mediaDiscarded = true }),
            TableRecord(name: "trip, its photo removed, iCloud not asked yet", event: made([.touch]) { $0.mediaDiscardUnchecked = true }),
            TableRecord(name: "trip, no photo, with the reason", event: made([.touch]) { $0.captureFailure = "cameraUnavailable" }),
            TableRecord(name: "trip, no photo, a reason not known", event: made([.touch]) { $0.captureFailure = "gremlins" }),
            TableRecord(name: "trip, clips of both cameras", event: made([.touch]) {
                withAPhoto(&$0)
                $0.mediaFilename = "7A1E0000-0000-4000-8000-000000000004.mov"
                $0.secondaryMediaFilename = "7A1E0000-0000-4000-8000-000000000005.mov"
                ($0.primaryDuration, $0.secondaryCamera, $0.secondaryDuration) = (5.25, "rear", 4)
                $0.captureFailuresByCamera = ["rear": "clipPartial"]
            }, copies: everyForm),
            TableRecord(name: "trip lasting thirty days", event: made([.touch], lasting: 30 * 86_400)),
            TableRecord(name: "trip that ends before it starts", event: made([.touch], lasting: -5)),
            TableRecord(name: "wrong PIN", event: made([.touch]) { $0.wrongPINCount = 1 }, copies: everyForm, isAMix: true),
            TableRecord(name: "wrong PIN, three times", event: made([.touch]) { $0.wrongPINCount = 3 }),
            TableRecord(name: "wrong PIN after a jolt", event: made([.motion, .touch]) { $0.wrongPINCount = 2 }),
            TableRecord(name: "wrong PIN with no tripwire", event: made { $0.wrongPINCount = 1 }),
            TableRecord(name: "flood of fourteen", event: made([.touch, .motion]) { $0.sustainedCount = 14 }, copies: everyForm, isAMix: true),
            TableRecord(name: "flood of one", event: made([.touch]) { $0.sustainedCount = 1 }, isAMix: true),
            TableRecord(name: "flood of none", event: made([.touch]) { $0.sustainedCount = 0 }),
            TableRecord(name: "signal loss", event: made { $0.capturedOffline = true }, copies: everyForm, isAMix: true),
            TableRecord(name: "noise that persists", event: made([.audio], audio: [-49, -48.5]) { $0.persistentNoise = true }, copies: everyForm),
            TableRecord(name: "noise that persists, joined by a jolt", event: made([.motion, .audio]) { $0.persistentNoise = true }),
        ]
    }

    /// Gives `event` a photo of the front camera, with its thumbnail.
    private static func withAPhoto(_ event: inout Event) {
        event.mediaFilename = "7A1E0000-0000-4000-8000-000000000006.jpg"
        event.primaryCamera = "front"
        event.thumbnailData = noImage
    }

    // MARK: - Interruptions

    static let causes = ["rebooted", "terminated", "backgrounded", "locked", "backgroundedDuringCountdown"]

    static var interruptions: [TableRecord] {
        func stopped(_ name: String, _ cause: String?, lasting: TimeInterval = 0, copies: [TableCopy] = [.today], isAMix: Bool = false,
                     _ change: @escaping (inout Event) -> Void = { _ in }) -> TableRecord {
            TableRecord(name: "interruption, " + name, event: made(lasting: lasting) {
                $0.interrupted = true
                $0.interruptionCause = cause
                change(&$0)
            }, copies: copies, isAMix: isAMix)
        }
        return causes.map { stopped($0, $0) } + [
            stopped("no cause", nil, copies: [.today, .withoutIdentifier, .ofVersion10], isAMix: true),
            stopped("a cause not known", "swallowed"),
            stopped("rebooted, with its two times", "rebooted", lasting: 7_200),
            stopped("terminated, with its two times", "terminated", lasting: 7_200, copies: [.today, .withoutIdentifier]),
            stopped("terminated, half a second", "terminated", lasting: 0.5),
            stopped("locked, two hours", "locked", lasting: 7_200),
            stopped("terminated, thirty days", "terminated", lasting: 30 * 86_400),
        ]
    }

    // MARK: - Two things at once

    /// Mixes of fields. This version writes a wrong PIN during a flood and a flood of one; the others can come from a damaged log
    /// or another device's record.
    static var mixes: [TableRecord] {
        [
            TableRecord(name: "mix: entry and interruption", event: made(lasting: 0, kind: "thermalSerious") { $0.interrupted = true }, isAMix: true),
            TableRecord(name: "mix: entry and interruption, two hours", event: made(lasting: 7_200, kind: "thermalSerious") { $0.interrupted = true }),
            TableRecord(name: "mix: disarmed and interruption", event: made(lasting: 0, kind: "disarmed") { $0.interrupted = true }),
            TableRecord(name: "mix: pinChanged and interruption", event: made(lasting: 0, kind: "pinChanged") { $0.interrupted = true }),
            TableRecord(name: "mix: entry with wrong PINs", event: made(lasting: 0, kind: "thermalSerious") { $0.wrongPINCount = 2 }, isAMix: true),
            TableRecord(name: "mix: entry with a flood's count", event: made(lasting: 0, kind: "thermalSerious") { $0.sustainedCount = 14 }, isAMix: true),
            TableRecord(name: "mix: entry with a tripwire", event: made([.motion], lasting: 0, kind: "thermalSerious"), isAMix: true),
            TableRecord(name: "mix: entry marked as yours", event: made(lasting: 0, kind: "thermalSerious") { $0.ownerAttributed = true }, isAMix: true),
            TableRecord(name: "mix: interruption with a tripwire", event: made([.motion]) { $0.interrupted = true }, isAMix: true),
            TableRecord(name: "mix: interruption by Vision alone", event: made([.vision]) { $0.interrupted = true }),
            TableRecord(name: "mix: interruption with wrong PINs", event: made([.touch]) { ($0.interrupted, $0.wrongPINCount) = (true, 2) }),
            TableRecord(name: "mix: interruption with a flood's count", event: made([.touch]) { ($0.interrupted, $0.sustainedCount) = (true, 14) },
                        isAMix: true),
            TableRecord(name: "mix: wrong PINs during a flood", event: made([.touch, .motion]) { ($0.wrongPINCount, $0.sustainedCount) = (2, 14) },
                        isAMix: true),
            TableRecord(name: "mix: flood marked as yours", event: made([.touch]) { ($0.ownerAttributed, $0.sustainedCount) = (true, 14) }, isAMix: true),
            TableRecord(name: "mix: a cause and no interruption", event: made([.touch]) { $0.interruptionCause = "rebooted" }),
            TableRecord(name: "mix: nothing but its ID and times", event: made(lasting: 0), isAMix: true),
        ]
    }

    // MARK: - One record's moments

    static var moments: [TableRecord] {
        func trip(_ name: String, _ change: @escaping (inout Event) -> Void) -> TableRecord {
            TableRecord(name: "a trip's life: " + name, event: made([.touch], motion: [0.5]) {
                $0.armedSession = session
                change(&$0)
            })
        }
        return [
            trip("1, as it trips") { $0.endDate = $0.startDate },
            trip("2, with its photo") { withAPhoto(&$0) },
            trip("3, after a failed upload") { withAPhoto(&$0); $0.cloudSyncState = .localOnly },
            trip("4, uploaded") { withAPhoto(&$0); $0.cloudSyncState = .synced; $0.uploadedMedia = ["front"] },
            trip("5, marked as yours") {
                withAPhoto(&$0)
                ($0.cloudSyncState, $0.uploadedMedia, $0.ownerAttributed) = (.synced, ["front"], true)
            },
            trip("6, its photo removed after the upload") {
                withAPhoto(&$0)
                ($0.cloudSyncState, $0.uploadedMedia, $0.mediaFilename) = (.synced, ["front"], nil)
            },
            trip("7, sent again after iCloud was wiped") { withAPhoto(&$0); $0.receiptEpoch = 2 },
        ]
    }

    // MARK: - Each stored field

    /// Records with every field that such a record can have: a trip of this phone's, another device's copy of one, a status entry and
    /// an interruption. Each of their fields is then taken away, emptied, turned round or set to zero, one at a time, in the saved
    /// JSON (`RecordTable.withOneFieldChanged`): a missing value, an empty text and a zero are three things.
    static var withEveryField: [TableRecord] {
        let trip = made([.touch, .motion], motion: [0.5, 1.5], audio: [-60, -20.5]) {
            withAPhoto(&$0)
            $0.secondaryMediaFilename = "7A1E0000-0000-4000-8000-000000000005.mov"
            ($0.primaryDuration, $0.secondaryCamera, $0.secondaryDuration) = (5.25, "rear", 4)
            ($0.visionTrace, $0.capturedOffline, $0.sustainedCount, $0.ownerAttributed) = ([0.25], true, 14, true)
            ($0.cloudRevision, $0.mediaDiscarded, $0.mediaDiscardUnchecked, $0.uploadedMedia) = (3, true, true, ["front"])
            ($0.receiptEpoch, $0.keptLocal, $0.filesStayOnThisPhone, $0.backupUndecided) = (2, true, true, true)
            ($0.armedSession, $0.visionReferenceFilename) = (session, "7A1E0000-0000-4000-8000-000000000003.jpg")
            ($0.visionReferenceTakenAt, $0.thumbnailCameraUnknown) = (start.addingTimeInterval(-30), true)
            ($0.captureFailure, $0.captureFailuresByCamera) = ("cameraUnavailable", ["rear": "clipPartial"])
            ($0.wrongPINCount, $0.thermalState) = (2, "serious")
        }
        var copy = trip
        (copy.keptLocal, copy.backupUndecided, copy.armedSession, copy.mediaDiscardUnchecked) = (nil, nil, nil, nil)
        (copy.uploadedMedia, copy.receiptEpoch, copy.cloudMediaManifest) = (nil, nil, ["front", "rear"])
        copy.sourceDevice = RecordTable.sender
        copy.sourceDeviceID = RecordTable.senderID
        let entry = made(lasting: 0, kind: "armed") {
            ($0.armedSession, $0.motionJoltBarMicroG, $0.motionSensitivity, $0.cancelCount) = (session, 900_000, "medium", 3)
            ($0.motionReadings, $0.coverCount) = (1, 3)
            ($0.soundHadNoReadings, $0.visionHadNoCamera, $0.armedByItself, $0.volumeWentBelowHalf) = (true, true, true, true)
            ($0.soundWasNotAllowed, $0.motionWasNotAllowed, $0.armedOnBattery) = (true, true, true)
        }
        let stop = made(lasting: 7_200) {
            ($0.interrupted, $0.interruptionCause, $0.armedSession) = (true, "terminated", session)
        }
        let times = ["start": start, "end": start.addingTimeInterval(7_200)]
        let noise = made([.audio]) { ($0.persistentNoise, $0.armedSession) = (true, session) }   // ADR 0127
        let moved = made([.motion]) {
            ($0.visionWatchedTheMove, $0.camerasLost, $0.armedSession) = (true, ["front", "rear"], session)
            ($0.primaryCamera, $0.secondaryCamera) = ("front", "rear")
        }
        return [TableRecord(name: "every field, a trip", event: trip), TableRecord(name: "every field, a copy", event: copy),
                TableRecord(name: "every field, a noise that persists", event: noise),
                TableRecord(name: "every field, a phone that was moved", event: moved),
                TableRecord(name: "every field, an entry", event: entry), TableRecord(name: "every field, an interruption", event: stop, times: times)]
    }

    /// The seven values every record has, as a version before each later field saved it.
    static let theOldestForm = ["id", "startDate", "endDate", "triggeredSensors", "motionTrace", "audioTrace", "cloudSyncState"]

    /// Copies as an older version saved them, before a limit: what the log makes of each as it is read (`CloudExfiltrator.boundedCopy`).
    static let savedByAnOlderVersion: [(name: String, changes: [String: Any])] = [
        ("tripwires twice and out of order", ["triggeredSensors": ["touch", "motion", "touch"]]),
        ("a list of files with unknown names", ["cloudMediaManifest": ["rear", "front", "rear", "attic"]]),
        ("a thumbnail over the limit", ["thumbnailData": Data(count: 64 * 1_024 + 1).base64EncodedString()]),
        ("a name of a hundred letters", ["sourceDevice": String(repeating: "n", count: 100)]),
        ("an empty name", ["sourceDevice": ""]),
        ("an identifier that is none", ["sourceDeviceIdentifier": "not one"]),
        ("a clock change with a plus sign", ["stateChange": "clockChanged.+60"]),
        ("a return with a leading zero", ["stateChange": "resumed.095"]),
        ("a kind not known", ["stateChange": "aKindOfALaterVersion"]),
    ]
}
