//
//  RecordRules.swift
//  Malinois
//
//  What Malinois does with a record because of what it is: one function for each question (ADR 0132). Every record has the same fields, most of
//  them empty, and none says whether it is a trip, a long handling (a flood), a signal loss, an interruption or a status entry, so each answer is
//  read from the fields that are filled.
//
//  The answers differ from question to question, on purpose. An interruption is evidence for its upload and for the Watch, and new until it was
//  read, as a trip is; for the log's limits and for a ZIP it is an entry. One label for each record would silence its alert, or change what a full
//  log removes.
//
//  A record is only read here, without a store, a clock or a setting, and nothing is made from an answer. Not asked here: what a record is for its
//  signature, which the signer and the limits' removals read from the fields themselves (`Event+Evidence.swift`); what belongs to one kind of
//  status entry (`StatusKind`); the order of the uploads (`UploadRules`); and what Home says after a disarm (`HomeAfterDisarm`).
//

import Foundation

enum RecordRules {

    // MARK: - What kind of record it is

    /// An entry, not an event: a status entry or an interruption. So the log's limits count it, the live armed session keeps it among its first
    /// entries, the Event Log's header adds it up, a ZIP shows it around an incident, and its screen says "Entry" above what it says.
    static func isAnEntry(_ record: Event) -> Bool { record.isStateChange || record.interrupted == true }

    /// Part of a flood, a long handling: its own record, or a photo of it. On a full log its records go before other evidence. At the 2 GB limit its
    /// photos and clips go in the same order as any other's (ADR 0146).
    static func isOfAFlood(_ record: Event) -> Bool { record.sustainedCount != nil }

    /// A flood's own record, which counts its trips, and no photo of it.
    static func isAFloodsRecord(_ record: Event) -> Bool { (record.sustainedCount ?? 0) > 1 }

    // MARK: - Who is told

    /// Goes up to iCloud as a status entry, a record of its own type that raises no tamper alert, and its failure no alarm. Every other record goes
    /// up as evidence, an interruption too.
    static func goesUpAsAStatusEntry(_ record: Event) -> Bool { record.isStateChange }

    /// The alert that a new record sends to this iPhone's paired Watch: "disarmed" for a disarm or a cancelled countdown, none for another status
    /// entry, the tamper alert for all else, an interruption too. None for another device's.
    static func alertOnTheWatch(_ record: Event) -> WatchAlertMessage.Kind? {
        guard !record.isMirrored else { return nil }
        guard let kind = record.stateChange else { return .tamper }
        return CloudExfiltrator.disarmSignalWanted(kind: kind) ? .disarm : nil
    }

    /// That alert has the time it is sent, not the record's own: an interruption's record can start hours before it is written.
    static func isToldAsItIsSent(_ record: Event) -> Bool { !record.isStateChange && record.interrupted == true }

    // MARK: - In the log

    /// Counts as new until somebody with the PIN has read it: everything but the status entries, and of those the kinds that the list marks so.
    static func isNewUntilRead(_ record: Event) -> Bool { !record.isStateChange || record.isStatusEntryCountedAsNew }

    /// May have one of the places that a full log keeps for the live armed session's first incidents. Not a noise that persists and that nothing
    /// joined: a machine near the phone would have them all in a few days, and somebody's visit none.
    static func isAmongTheFirstIncidents(_ record: Event) -> Bool { !isAnEntry(record) && !record.isANoiseAlone }

    /// A start's entry of a stop: Malinois was closed or crashed, the iPhone restarted, or nobody knows which. Not a departure's, from which Malinois may have
    /// come back.
    static func isAStop(_ record: Event) -> Bool {
        guard record.interrupted == true else { return false }
        return switch record.interruptionCause.flatMap(InterruptionCause.init(rawValue:)) {
        case .rebooted, .terminated, nil: true
        case .backgrounded, .locked, .backgroundedDuringCountdown: false
        }
    }

    /// Takes its place in the log by its own time, not first: another device's copy, the evidence signer's lines, and a stop's record that has two
    /// times (ADR 0100).
    static func isPlacedByItsTime(_ record: Event) -> Bool {
        record.isMirrored || Event.isSignerLine(record) || Event.isStopRecordWithItsTimes(record)
    }

    // MARK: - An armed session's course

    /// Ends its device's monitoring, for Home's list of armed devices: a disarm or a stopped or skipped re-arm, an interruption whatever its cause,
    /// and, where the record says which device it is (`identified`), a reinstall, which cannot be another phone's then.
    static func endsMonitoring(_ record: Event, identified: Bool) -> Bool {
        if record.interrupted == true { return true }
        guard let kind = record.stateChange else { return false }
        return Heartbeat.monitoringEnds.contains(kind) || (identified && kind == "reinstalled")
    }

    /// This phone writes it only while no armed session is live: a status entry of the list's, or a countdown's own lapse, an interruption whose
    /// cause says so.
    static func isWrittenOnlyWhileDisarmed(_ record: Event) -> Bool {
        if record.interrupted == true { return record.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue }
        return record.stateChange.map(Event.isWrittenOnlyWhileDisarmed) ?? false
    }

    /// In an armed session, makes its disarm no calm one: anything of this iPhone's but a status entry, unless the right PIN marked it as the owner's.
    static func speaksAgainstACalmDisarm(_ record: Event) -> Bool {
        !record.isStateChange && !record.isMirrored && record.ownerAttributed != true
    }

    // MARK: - On the screens

    /// Stands in red in the Event Log, as what must not be missed: the evidence signer's lines, on signed records that left the log other than by its
    /// limit and on missing signatures. Not the one on a new signing key, which is normal after a move to a new iPhone.
    static func isRed(_ record: Event) -> Bool { Event.isSignerLine(record) && record.stateChange != Event.newSigningKeyKind }

    /// Its whole sentence stands in its row, at every text size: where the list of kinds says so, and where what matters stands at the
    /// sentence's end.
    static func isShownWhole(_ record: Event) -> Bool {
        if record.statusLine?.length == .whole { return true }
        if (record.wrongPINCount ?? 0) > 0 { return true }   // the PIN tried stands last, after the tripwires
        // A stop's times end its sentence (ADR 0100); what a departure before it was armed means ends that one's.
        if Event.isStopRecordWithItsTimes(record)
            || record.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue { return true }
        return record.motionBarRaised || record.motionWasUnread || record.soundWasUnread || record.visionWasWithoutACamera || record.wasArmedOnBattery
            || record.volumeWentDown
    }

    /// Its screen has a "Duration" row. Only where the time between its start and its end says something of what it records. So not for:
    /// - an interruption: its start and end are when monitoring last ran and when it was found, or both its writing, and its sentence gives
    ///   them (ADR 0100's decision 5);
    /// - the entry that counts the shorter covered screens, which has none;
    /// - a record with a clip, whose own length is shown (`showsRecording`), unless it is a flood's, which goes on long after its clip;
    /// - "Signal loss" and a noise that persists: theirs is the time Malinois took to answer, whatever the loss or the noise lasted;
    /// - a time that would read "0.00 s" or less: a status entry of one moment, a covered screen whose length is not known, a trip whose
    ///   photo is still being taken, an end before its start;
    /// - another device's copy that lasts a day: its reader cuts a longer one there (`CloudExfiltrator.clampedEndDate`).
    static func showsDuration(_ record: Event) -> Bool {
        if record.interrupted == true || record.stateChange == Event.coversCappedKind { return false }
        if showsRecording(record), !isAFloodsRecord(record) { return false }
        if record.isSignalLoss || record.persistentNoise == true { return false }
        if record.isMirrored, record.duration >= 86_400 { return false }
        return record.duration >= 0.005
    }

    /// Its screen has a "Recording" row, the length of each of its clips.
    static func showsRecording(_ record: Event) -> Bool {
        record.interrupted != true && record.stateChange != Event.coversCappedKind && !record.durationSummary.isEmpty
    }

    /// Its words are a sentence already, so that an alert needs no "Tamper detected:" before them: an interruption's and a wrong PIN's.
    static func isASentenceAlready(_ record: Event) -> Bool { record.interrupted == true || (record.wrongPINCount ?? 0) > 0 }
}
