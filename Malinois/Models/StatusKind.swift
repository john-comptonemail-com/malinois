//
//  StatusKind.swift
//  Malinois
//
//  The one list of every kind of status entry (ADR 0132): for each its words, its icon, what Home makes of it until somebody has read it,
//  and how the Event Log, the log's limit and iCloud treat it. A new kind is one line here; one without words, an icon, a place on Home or
//  a word on its length does not build. What a kind's text can carry, such as a length, is written and read in Event.swift.
//
//  An entry's own facts can add to the words (`Event.sensorSummary`) and change its place on Home (`HomeAfterDisarm.place(of:)`).
//

import Foundation

enum StatusKind: Equatable, Sendable {
    /// One whose text is always the same.
    case fixed(Fixed)
    /// A protection setting switched, or set to a value; its text names both.
    case settingChanged(String)
    case clockChanged(seconds: Int)
    case resumed(seconds: Int)
    /// How often and how long Malinois was off the screen in a whole armed session: written at its disarm, or by the next start.
    case timeAway(times: Int, seconds: Int)
    case timeAwayBeforeStop(times: Int, seconds: Int)
    case outageEnded(Event.OutageEnd, seconds: Int)
    case sirenElsewhere(device: String)
    case outputConnected(name: String)
    case signedRecordsGone(count: Int, first: Date?, last: Date?)
    case setAsideDeleted(Event.SetAsideDeleted)
    case iCloudMediaPurged(Event.ICloudMediaPurged)
    case iCloudMediaAutoPurged(Event.ICloudMediaPurged)
    /// "Free up iCloud space..." with a period in months, cut off by a stop of Malinois, or with no answer from iCloud.
    case iCloudMediaPurgeStopped(months: Int)
    case iCloudMediaPurgeUnconfirmed(months: Int)
    case wrongPIN(WrongPINPad)
    case news(Event.LogNews)

    /// The kinds whose text is always the same, by that text: it is saved, sent and signed, so none may ever change.
    enum Fixed: String, CaseIterable, Sendable {
        case armed, disarmed, gaLifted, armingCancelled, armingInterrupted, stayedDisarmed, reArmSkipped, armingLeftUntouched
        case guidedAccessEnded, guidedAccessEndedWhileArming
        case thermalSerious, thermalCritical, volumeLow, batteryLow20, batteryLow10, storageLow
        case cameraError, soundUnavailable, soundRestored, soundUnavailableRepeatedly, motionStalled, motionNotBack
        case visionStoodDown, visionInterrupted, visionNotStarted, visionCaptureStuck, visionNoPictures, visionUnavailableRepeatedly
        case lapsesCapped, countdownLapsesCapped, covered, coversCapped
        case voiceOverOn, assistiveTouchOn, voiceOverOnWhileArming, assistiveTouchOnWhileArming
        case sirenNotSounded, sirenNotSoundedNoCause, sirenInterrupted, sirenInterruptedNoCause
        case iCloudUnreachable, signalLossCapped, networkLost, networkLossesCapped
        case iCloudOffOrSignedOut, iCloudAvailableAgain, iCloudAlertsOff, iCloudAlertsPartlyOff
        case reinstalled, pinChanged, settingsReset, backupOff, backupOn
        case unlockEnrollmentChanged = "settingOff.biometricUnlock.changed"
        /// iOS refused a face or finger on one of the two screens that take one. Not every attempt has one (ADR 0109, as amended for 1.18).
        case biometricRefusedAtTheLog = "biometricRefused.log", biometricRefusedAtTestSensors = "biometricRefused.test"
        case unsyncedRemoved, sessionRecordsRemoved, uploadAllowanceReached, signaturesMissing, newSigningKey, eventsNotSaved
    }

    /// The kind that a saved text names; nil for one that this version does not write, or that is spelled another way.
    init?(_ text: String) {
        if let fixed = Fixed(rawValue: text) { self = .fixed(fixed) }
        else if Event.isProtectionChangeKind(text) { self = .settingChanged(text) }
        else if let seconds = Event.clockChangeSeconds(kind: text) { self = .clockChanged(seconds: seconds) }
        else if let seconds = Event.resumedSeconds(kind: text) { self = .resumed(seconds: seconds) }
        else if let away = Event.timeAway(kind: text) { self = .timeAway(times: away.times, seconds: away.seconds) }
        else if let away = Event.timeAwayBeforeStop(kind: text) { self = .timeAwayBeforeStop(times: away.times, seconds: away.seconds) }
        else if let (end, seconds) = Event.outageEnd(kind: text) { self = .outageEnded(end, seconds: seconds) }
        else if let device = Event.sirenElsewhereDevice(kind: text) { self = .sirenElsewhere(device: device) }
        else if let name = Event.outputConnectedName(kind: text) { self = .outputConnected(name: name) }
        else if let gone = Event.signedRecordsGone(kind: text) { self = .signedRecordsGone(count: gone.count, first: gone.first, last: gone.last) }
        else if let deleted = Event.setAsideDeleted(kind: text) { self = .setAsideDeleted(deleted) }
        else if let purged = Event.iCloudMediaPurged(kind: text) { self = .iCloudMediaPurged(purged) }
        else if let purged = Event.iCloudMediaAutoPurged(kind: text) { self = .iCloudMediaAutoPurged(purged) }
        else if let months = Event.iCloudMediaPurgeStoppedMonths(kind: text) { self = .iCloudMediaPurgeStopped(months: months) }
        else if let months = Event.iCloudMediaPurgeUnconfirmedMonths(kind: text) { self = .iCloudMediaPurgeUnconfirmed(months: months) }
        else if let pad = WrongPINPad(kind: text) { self = .wrongPIN(pad) }
        else if let news = Event.LogNews(kind: text) { self = .news(news) }
        else { return nil }
    }

    /// The text it is saved, sent and signed as.
    var text: String {
        switch self {
        case .fixed(let fixed): fixed.rawValue
        case .settingChanged(let text): text
        case .clockChanged(let seconds): Event.clockChangeKind(seconds: seconds)
        case .resumed(let seconds): Event.resumedKind(seconds: seconds)
        case .timeAway(let times, let seconds): Event.timeAwayKind(times: times, seconds: seconds)
        case .timeAwayBeforeStop(let times, let seconds): Event.timeAwayBeforeStopKind(times: times, seconds: seconds)
        case .outageEnded(let end, let seconds): Event.outageEndKind(end, seconds: seconds)
        case .sirenElsewhere(let device): Event.sirenElsewhereKind(device: device)
        case .outputConnected(let name): Event.outputConnectedKind(name: name)
        case .signedRecordsGone(let count, let first, let last): Event.signedRecordsGoneKind(count: count, first: first, last: last)
        case .setAsideDeleted(let deleted): Event.setAsideDeletedKind(deleted)
        case .iCloudMediaPurged(let purged): Event.iCloudMediaPurgedKind(purged)
        case .iCloudMediaAutoPurged(let purged): Event.iCloudMediaAutoPurgedKind(purged)
        case .iCloudMediaPurgeStopped(let months): Event.iCloudMediaPurgeStoppedKind(months: months)
        case .iCloudMediaPurgeUnconfirmed(let months): Event.iCloudMediaPurgeUnconfirmedKind(months: months)
        case .wrongPIN(let pad): pad.kind
        case .news(let news): news.kind
        }
    }

    // MARK: - What a line says

    struct Line: Sendable {
        /// The Event Log's sentence, but for what the entry's own facts add.
        let words: String
        /// The symbol where a row has no photo.
        let icon: String
        /// What an unread one means for Home.
        let home: HomeAfterDisarm.Place
        let length: Length
        let marks: Marks

        init(_ words: String, icon: String, home: HomeAfterDisarm.Place, _ length: Length, _ marks: Marks = []) {
            (self.words, self.icon, self.home, self.length, self.marks) = (words, icon, home, length, marks)
        }
    }

    /// How much of its sentence a row of the Event Log shows: all, at every text size, where what counts stands at its end; or one line.
    enum Length: Sendable { case whole, oneLine }

    /// What is so for a few kinds only. Every other entry goes to iCloud with the log, and gives way to newer ones on a full log.
    struct Marks: OptionSet, Sendable {
        let rawValue: Int
        /// Home's button counts it until it is read (`Event.isStatusEntryCountedAsNew`).
        static let countedAsNew = Marks(rawValue: 1)
        /// The log's limit passes over it while its armed session is live: it is written once and stands for many (`EventStore.liveSessionPins`).
        static let keptWhileArmed = Marks(rawValue: 2)
        /// Somebody tried to get in, or changed what opens Malinois. The log's limit passes over the first ten of these that nobody has read
        /// (`EventStore.unseenPins`).
        static let keptAsATry = Marks(rawValue: 4)
        /// Evidence is gone, or may not have got out, or a time was not watched. The first ten of these that nobody has read have places of their
        /// own, so that no number of tries takes them.
        static let keptAsALoss = Marks(rawValue: 8)
        /// Of those with its very text only the first that nobody has read is kept so: the same words can come again and again, and would
        /// otherwise have all ten places by themselves.
        static let onlyTheFirstIsKept = Marks(rawValue: 16)
        /// It can be written at a later start, so it says nothing of when monitoring last ran (`MonitoringEngine.armedSessionsNewestRecord`).
        static let writtenLater = Marks(rawValue: 32)
        /// It never leaves this iPhone (`Event.staysByItsKind`), and none is taken from iCloud.
        static let staysOnThisPhone = Marks(rawValue: 64)
    }

    /// The symbol of a kind with none of its own, and of one that this version does not know: "no picture".
    static let noIcon = "camera.metering.none"

    // MARK: - The list

    /// What the list says of this kind. The kinds that carry a value: their words are Event.swift's, beside their spelling.
    var line: Line {
        switch self {
        case .fixed(let fixed): fixed.line
        // Off on a PIN screen, or by its owner in Settings: the entry is the same, so it is not quiet.
        case .settingChanged(let text):
            Line(said(Event.protectionChangeSummary), icon: "slider.horizontal.3",
                 home: text == Event.protectionChangeKind("biometricUnlock", on: false) ? .readTheLog : .neverAsked, .whole)
        case .clockChanged: Line(said(Event.clockChangeSummary), icon: "clock.badge.exclamationmark", home: .readTheLog, .oneLine)
        case .resumed: Line(said(Event.resumedSummary), icon: "eye", home: .interrupted, .oneLine)
        case .timeAway: Line(said(Event.timeAwaySummary), icon: "eye", home: .interrupted, .whole, .keptAsALoss)
        case .timeAwayBeforeStop: Line(said(Event.timeAwaySummary), icon: "eye", home: .interrupted, .whole, [.keptAsALoss, .writtenLater])
        case .outageEnded(.motion, _): Line(said(Event.outageEndSummary), icon: SensorType.motion.iconName, home: .interrupted, .oneLine)
        case .outageEnded(.vision, _): Line(said(Event.outageEndSummary), icon: SensorType.vision.iconName, home: .interrupted, .oneLine)
        case .outageEnded(.iCloud, _): Line(said(Event.outageEndSummary), icon: "icloud", home: .readTheLog, .oneLine)
        case .outageEnded(.network, _): Line(said(Event.outageEndSummary), icon: "wifi", home: .readTheLog, .oneLine)
        case .sirenElsewhere: Line(said(Event.sirenElsewhereSummary), icon: "headphones", home: .readTheLog, .oneLine)
        case .outputConnected: Line(said(Event.outputConnectedSummary), icon: Self.noIcon, home: .readTheLog, .oneLine)
        case .signedRecordsGone: Line(said(Event.signedRecordsGoneSummary), icon: "exclamationmark.triangle.fill", home: .readTheLog, .whole,
                                       .keptAsALoss)
        case .setAsideDeleted: Line(said(Event.setAsideDeletedSummary), icon: "trash", home: .neverAsked, .whole)
        case .iCloudMediaPurged: Line(said(Event.iCloudMediaPurgedSummary), icon: "trash", home: .neverAsked, .whole)
        case .iCloudMediaAutoPurged: Line(said(Event.iCloudMediaAutoPurgedSummary), icon: "trash", home: .quiet, .whole)
        // Unlike the finished clean-up's they ask for the log: nobody can say how much is gone.
        case .iCloudMediaPurgeStopped, .iCloudMediaPurgeUnconfirmed:
            Line(said(Event.iCloudMediaPurgeNotFinishedSummary), icon: "trash", home: .readTheLog, .whole, [.keptAsALoss, .onlyTheFirstIsKept])
        // Change PIN alone is reached only behind the PIN; at the others somebody without it can try, at a set-aside log's Delete where a face or finger opens the log.
        case .wrongPIN(let pad):
            Line(pad.sentence, icon: "exclamationmark.lock", home: pad == .changePIN ? .neverAsked : .readTheLog,
                 .oneLine, [.countedAsNew, .keptAsATry])
        case .news(let news): Line(news.words, icon: news.icon, home: .readTheLog, .whole, [.countedAsNew, .keptAsALoss, .onlyTheFirstIsKept])
        }
    }

    /// The words that Event.swift gives a text of this family.
    private func said(_ words: (String) -> String?) -> String { words(text) ?? Event.kindNotKnownWords }
}

private extension StatusKind.Fixed {
    var line: StatusKind.Line {
        typealias Line = StatusKind.Line
        return switch self {
        // Arming and disarming
        case .armed: Line("Monitoring armed", icon: "lock.fill", home: .quiet, .oneLine)
        case .disarmed: Line("Monitoring disarmed", icon: "lock.open.fill", home: .quiet, .oneLine)
        case .gaLifted: Line("Guided Access requirement lifted for one arm", icon: "lock.slash", home: .neverAsked, .oneLine)
        case .armingCancelled: Line("Arming cancelled before going live", icon: "xmark.shield", home: .cancelled, .oneLine)
        case .armingInterrupted:
            Line("Arming did not complete: Malinois ended before the phone was armed", icon: "exclamationmark.shield", home: .endedBeforeArming, .oneLine)
        case .stayedDisarmed:
            Line("Malinois was opened again and stays disarmed: it had left the screen before it was armed.",
                 icon: "exclamationmark.shield", home: .endedBeforeArming, .whole)
        case .reArmSkipped:   // the symbol of Home's notice
            Line("Not re-armed automatically: Malinois was closed again too soon",
                 icon: "exclamationmark.arrow.triangle.2.circlepath", home: .homesOwnNotice, .oneLine)
        case .armingLeftUntouched:
            Line("Arming stopped: the “Before you arm” screen was left untouched for a minute", icon: "xmark.shield", home: .armingStopped, .whole)
        case .guidedAccessEnded:
            Line("Guided Access ended while armed; monitoring went on", icon: "lock.trianglebadge.exclamationmark", home: .readTheLog, .oneLine)
        case .guidedAccessEndedWhileArming:
            Line("Guided Access ended during the countdown; Malinois armed without it",
                 icon: "lock.trianglebadge.exclamationmark", home: .readTheLog, .whole)

        // The phone
        case .thermalSerious: Line("Phone running hot while armed", icon: "thermometer.medium", home: .quiet, .oneLine)
        case .thermalCritical:
            Line("Phone overheating while armed: iOS may shut it down", icon: "thermometer.high", home: .readTheLog, .oneLine)
        case .volumeLow:
            Line("Media volume below half while armed: the siren may be hard to hear", icon: StatusKind.noIcon, home: .quiet, .oneLine)
        case .batteryLow20: Line("Battery at or below 20% while armed", icon: StatusKind.noIcon, home: .quiet, .oneLine)
        case .batteryLow10:
            Line("Battery at or below 10% while armed: the iPhone may shut down soon", icon: StatusKind.noIcon, home: .quiet, .oneLine)
        case .storageLow:
            Line("Less than 1 GB of storage left while armed: if it fills up, new events, photos and clips can't be saved",
                 icon: "internaldrive", home: .readTheLog, .whole, .staysOnThisPhone)

        // The camera and the tripwires
        case .cameraError: Line("Camera session failed", icon: StatusKind.noIcon, home: .readTheLog, .oneLine)   // in the countdown too: no "while armed"
        case .soundUnavailable:
            Line("Sound tripwire unavailable while armed: the microphone could not be restarted", icon: "mic.slash", home: .interrupted, .oneLine)
        case .soundRestored: Line("Sound tripwire working again", icon: "mic", home: .interrupted, .oneLine)
        case .soundUnavailableRepeatedly:   // "could not be restarted" would be untrue: it was, each time
            Line("Sound tripwire unavailable more than once while armed, for 30 s or more in all", icon: "mic.slash", home: .interrupted, .whole,
                 .keptWhileArmed)
        case .motionStalled:   // no length since 1.14
            Line("Motion tripwire stalled and was restarted", icon: SensorType.motion.iconName, home: .interrupted, .oneLine)
        case .motionNotBack:
            Line("Motion tripwire unavailable while armed: its readings stopped, and restarting it didn't bring them back",
                 icon: SensorType.motion.iconName, home: .interrupted, .whole)
        case .visionStoodDown:
            Line("Vision tripwire unavailable while armed: this iPhone went on battery, and Battery mode Auto turns the camera off",
                 icon: "eye.slash", home: .interrupted, .whole)
        case .visionInterrupted:
            Line("Vision tripwire unavailable while armed: iOS interrupted the camera", icon: "eye.slash", home: .interrupted, .whole)
        case .visionNotStarted:
            Line("Vision tripwire unavailable while armed: the camera didn't start", icon: "eye.slash", home: .interrupted, .whole)
        case .visionCaptureStuck:
            Line("Vision tripwire unavailable while armed: a photo or clip that didn't finish still has the camera",
                 icon: "eye.slash", home: .interrupted, .whole)

        case .visionNoPictures:
            Line("Vision tripwire unavailable while armed: the camera ran, but Vision got no pictures from it",
                 icon: "eye.slash", home: .interrupted, .whole)
        case .visionUnavailableRepeatedly:
            Line("Vision tripwire unavailable more than once while armed, for 30 s or more in all", icon: "eye.slash", home: .interrupted, .whole,
                 .keptWhileArmed)

        // Malinois off the screen, or under another one
        case .lapsesCapped:
            Line("Malinois left the screen again while armed: later times in this armed session get no entry of their own and are not sent to your other devices or this iPhone's paired Apple Watch, unless Malinois is closed or the iPhone restarts during one",
                 icon: StatusKind.noIcon, home: .interrupted, .whole, .keptWhileArmed)
        case .countdownLapsesCapped:
            Line("Malinois left the screen again while arming: later times are not recorded or sent to your other devices or this iPhone's paired Apple Watch until a new count starts, unless Malinois is closed or the iPhone restarts during one. A new count starts when Malinois arms, or when the iPhone dates a departure earlier than the last one or at least ten minutes later.",
                 icon: StatusKind.noIcon, home: .readTheLog, .whole)
        case .covered: Line("Another screen covered Malinois while armed", icon: "rectangle.on.rectangle", home: .readTheLog, .whole)
        case .coversCapped:
            Line("Another screen covered Malinois again while armed. From now on, only times of a minute or more get their own entry.",
                 icon: "rectangle.on.rectangle", home: .readTheLog, .whole, .keptWhileArmed)
        case .voiceOverOn: Line("VoiceOver was switched on while armed", icon: "accessibility", home: .readTheLog, .oneLine)
        case .assistiveTouchOn: Line("AssistiveTouch was switched on while armed", icon: "accessibility", home: .readTheLog, .oneLine)
        case .voiceOverOnWhileArming: Line("VoiceOver was switched on while arming", icon: "accessibility", home: .readTheLog, .oneLine)
        case .assistiveTouchOnWhileArming:
            Line("AssistiveTouch was switched on while arming", icon: "accessibility", home: .readTheLog, .oneLine)

        // The siren
        case .sirenNotSounded:
            Line("The siren couldn't sound during an alert: a call or another app was using the audio",
                 icon: "speaker.slash", home: .readTheLog, .whole)
        case .sirenNotSoundedNoCause: Line("The siren couldn't sound during an alert", icon: "speaker.slash", home: .readTheLog, .whole)
        case .sirenInterrupted:   // whether or not it came back
            Line("The siren was interrupted during an alert: a call or another app took the audio", icon: "speaker.slash", home: .readTheLog, .whole)
        case .sirenInterruptedNoCause: Line("The siren was interrupted during an alert", icon: "speaker.slash", home: .readTheLog, .whole)

        // The network and iCloud
        case .iCloudUnreachable:
            Line("iCloud unreachable while armed: this iPhone showed a network but couldn't reach iCloud, so uploads and alerts may not have gone out",
                 icon: "icloud.slash", home: .readTheLog, .oneLine, [.keptAsALoss, .onlyTheFirstIsKept])
        case .signalLossCapped:
            Line("Signal lost again while armed: later signal losses in this armed session sound the siren but are not recorded or sent to your other devices or this iPhone's paired Apple Watch",
                 icon: "antenna.radiowaves.left.and.right.slash", home: .readTheLog, .whole)
        case .networkLost: Line("Network lost while armed", icon: "wifi.slash", home: .readTheLog, .oneLine)
        case .networkLossesCapped:
            Line("Network lost again while armed: its return, and later losses that start no alarm, are not recorded in this armed session",
                 icon: "wifi.slash", home: .readTheLog, .whole)
        case .iCloudOffOrSignedOut:   // iOS gives one answer for both; alerts to this iPhone's own Apple Watch go on
            Line("iCloud off or signed out: uploads and iCloud alerts wait until it is back", icon: "icloud.slash", home: .readTheLog, .whole,
                 [.countedAsNew, .keptAsALoss, .onlyTheFirstIsKept])
        case .iCloudAvailableAgain: Line("iCloud available again", icon: "icloud", home: .neverAsked, .whole)   // that it was off asks for the log
        case .iCloudAlertsOff:
            Line("iCloud alerts were off, though Cross-device alerts is on here: another of your devices may have turned them off",
                 icon: "bell.slash", home: .readTheLog, .whole, [.countedAsNew, .keptAsALoss, .onlyTheFirstIsKept])
        case .iCloudAlertsPartlyOff:
            Line("Some iCloud alerts were off, though Cross-device alerts is on here: another of your devices may have turned them off",
                 icon: "bell.slash", home: .readTheLog, .whole, [.countedAsNew, .keptAsALoss, .onlyTheFirstIsKept])
        case .backupOff:
            Line("iCloud backup turned off: events recorded while it is off are never uploaded", icon: "icloud.slash", home: .neverAsked, .oneLine)
        case .backupOn: Line("iCloud backup turned on", icon: "icloud", home: .neverAsked, .oneLine)

        // Settings, and the app itself
        case .reinstalled: Line(Event.reinstalledWords, icon: "arrow.down.app", home: .neverAsked, .whole)
        case .pinChanged:
            Line("Malinois PIN changed in Settings; the current PIN was entered first", icon: "key.fill", home: .neverAsked, .oneLine)
        case .settingsReset:
            Line("Settings couldn't be read and were reset to their defaults", icon: "arrow.counterclockwise", home: .neverAsked, .oneLine)
        case .unlockEnrollmentChanged:   // only whoever changed them may have seen it on the PIN screen
            Line("Face ID or Touch ID unlock switched off: a face or finger was added or removed on this iPhone",
                 icon: "slider.horizontal.3", home: .readTheLog, .whole, [.countedAsNew, .keptAsATry, .onlyTheFirstIsKept])

        case .biometricRefusedAtTheLog:   // it says only what iOS says: one's own wet finger can be refused too
            Line("Face or finger not recognized when opening the Event Log", icon: "exclamationmark.lock", home: .readTheLog, .whole,
                 [.countedAsNew, .keptAsATry, .onlyTheFirstIsKept])
        case .biometricRefusedAtTestSensors:
            Line("Face or finger not recognized when opening Test sensors", icon: "exclamationmark.lock", home: .readTheLog, .whole,
                 [.countedAsNew, .keptAsATry, .onlyTheFirstIsKept])

        // The log itself
        case .eventsNotSaved:
            Line("Some earlier events couldn't be saved and may be missing from the log",
                 icon: "externaldrive.badge.exclamationmark", home: .entriesMissing, .whole,
                 [.countedAsNew, .keptAsALoss, .onlyTheFirstIsKept])
        case .unsyncedRemoved:
            Line("Events not fully backed up to iCloud were removed to make room (log full)", icon: "tray.full", home: .readTheLog, .whole,
                 [.keptAsALoss, .onlyTheFirstIsKept, .writtenLater])
        case .sessionRecordsRemoved:   // ADR 0114
            Line("Some of this armed session's records were removed to make room (log full)", icon: "tray.full", home: .readTheLog, .whole,
                 [.keptWhileArmed, .keptAsALoss, .onlyTheFirstIsKept, .writtenLater])
        case .uploadAllowanceReached:   // ADR 0114
            Line("This armed session reached its 1 GB allowance of photos and clips for iCloud: Malinois does not upload later ones, except, since version 1.18, a wrong PIN's photo, and their events and thumbnails still go to iCloud",
                 icon: "exclamationmark.icloud", home: .readTheLog, .whole, .keptWhileArmed)
        case .signaturesMissing:
            Line("Signatures this iPhone made earlier are missing: its earlier events can no longer be shared signed",
                 icon: "exclamationmark.triangle.fill", home: .readTheLog, .whole, [.keptAsALoss, .onlyTheFirstIsKept])
        case .newSigningKey:   // calm, not red: whoever moves to a new iPhone reads it once
            Line("Malinois has a new signing key. That is normal after a move to a new iPhone or a restore from a backup. "
                 + "If you did neither, someone may have restored this iPhone.",
                 icon: "signature", home: .readTheLog, .whole, [.countedAsNew, .keptAsALoss, .onlyTheFirstIsKept])
        }
    }
}
