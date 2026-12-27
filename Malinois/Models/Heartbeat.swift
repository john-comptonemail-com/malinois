//
//  Heartbeat.swift
//  Malinois
//
//  The heartbeat (item 52): while a watch is live on Pro, the phone sends a small encrypted record
//  to its owner's iCloud every few minutes, so another of the owner's devices can tell when it
//  was last heard from, and a silence becomes a fact with a time: "armed 14:02, heard from until
//  14:37, nothing after" is a dark moment on the record (a restart, a Faraday bag, destruction),
//  readable even if this phone never comes back.
//

import Foundation

/// One beat.
struct HeartbeatBeat: Equatable, Sendable {
    /// The session: the id of the watch's "armed" audit record, which is how a reader looking at
    /// that record finds its beats.
    let session: UUID
    /// 1 for the beat at go-live, then one more per interval. A beat that cannot be sent is
    /// dropped, never sent late, so a gap in the numbers is a gap in the trail.
    let sequence: Int
    let deviceName: String
    /// 0 to 1, or nil when iOS does not know it.
    let batteryLevel: Double?
    let charging: Bool
    /// iOS's thermal state as the beat went out, in the tamper records' words (nominal, fair,
    /// serious, critical; item 52's follow-up 1, from item 38), or nil for a state a later iOS
    /// adds. Context for a phone that went quiet: heat can shut one down.
    var thermalState: String? = nil
}

/// When another phone was last heard from, as the reader found it.
enum LastHeard: Equatable, Sendable {
    /// The server's time of the session's latest beat, and the battery that beat carried, when it carried a level
    /// (ADR 0106).
    case at(Date, battery: BeatBattery? = nil)
    /// No beat on record for the session (a phone on 1.3.x, the free tier, or offline throughout).
    case never
    /// iCloud could not be asked.
    case unknown
}

/// A watch this phone ran with the heartbeat, kept until the retention pass has trimmed its
/// trail (item 52's follow-up 2): its session (the arm record's id) and when it began. Kept
/// apart from the event log, whose cap drops an old watch's arm record before it comes due.
struct BeatSession: Codable, Equatable, Sendable {
    let id: UUID
    let start: Date
}

/// What one watch's trim came to (item 52's follow-up 2).
enum BeatTrimOutcome: Equatable, Sendable {
    /// Nothing of the trail is left: deleted, already gone, or the watch never beat.
    case trimmed
    /// The watch's last beat is newer than the cutoff: its trail waits for a later pass.
    case notYet
    /// iCloud could not be asked, or a delete failed: asked again at a later pass.
    case failed
}

/// A beat record as a trim reads it (item 52's follow-up 2): the server's time of it and the
/// number it carries, each nil when the record came back without it.
struct FetchedBeat: Equatable, Sendable {
    let modified: Date?
    let sequence: Int?
}

/// What one watch's latest record tells a trim to do (item 52's follow-up 2).
enum BeatTrimStep: Equatable, Sendable {
    /// Stop here, with this outcome.
    case stop(BeatTrimOutcome)
    /// Look at the numbers past the latest record's, then delete the trail from 1 through this.
    case deleteThrough(Int)
}

/// What a trim found at one number past the latest record's (item 52's follow-up 2): the two
/// records of a beat save separately, so a watch's last beats may have trail records its latest
/// record never counted.
enum BeatTailRecord: Equatable, Sendable {
    /// No such record, the usual answer.
    case absent
    /// A beat the latest record never counted, and the server's time of it.
    case at(Date)
    /// Its fetch failed.
    case unreadable
}

/// The battery a beat carried (item 255's M11; ADR 0106): its level, 0 to 1, and whether the phone was charging.
struct BeatBattery: Equatable, Sendable {
    let level: Double
    let charging: Bool
}

/// The heartbeat's pure rules (unit-tested).
enum Heartbeat {
    /// Another device armed, as this device knows it (ADR 0106): its name as its records carry it, and the session whose
    /// latest beat the reader fetches, the id of its newest arm record.
    struct ArmedDevice: Equatable, Sendable {
        let name: String
        let session: UUID
        let armedAt: Date
    }

    /// The other devices armed now, as this device knows them (ADR 0113): a device's monitoring starts with an arm and
    /// ends with a disarm, a stopped or skipped re-arm, an interruption of any cause, or a "reinstalled" record that
    /// carries the identifier; a device is listed while no end of its records comes at or after its newest arm. Records
    /// that carry an identifier are grouped by it, and one with `thisDeviceID` is this device's own; until that can be
    /// read, one with `thisDevice`'s name is. A record with none is read by name, `thisDevice`'s name left out, and lists
    /// its name only while no start or end of that name with an identifier comes at or after it; an end with none never
    /// closes a row that has one. A row shows the name of its device's newest record. At most `listedCap` are listed, the
    /// newest arms, in order of name and then of arm. `include` leaves out records that must not count: on Home, the
    /// copies another iCloud account supplied (round o, GPT-6-n.3).
    static func armedOtherDevices(_ events: [Event], thisDevice: String? = nil, thisDeviceID: UUID? = nil,
                                  include: (Event) -> Bool = { _ in true }) -> [ArmedDevice] {
        var identified: [UUID: [Event]] = [:]
        var named: [String: [Event]] = [:]
        for event in events {
            guard let device = event.sourceDevice, include(event) else { continue }
            if let id = event.sourceDeviceID {
                if let thisDeviceID { guard id != thisDeviceID else { continue } } else { guard device != thisDevice else { continue } }
                identified[id, default: []].append(event)
            } else if device != thisDevice {
                named[device, default: []].append(event)
            }
        }
        var rows: [ArmedDevice] = []
        for (_, records) in identified {
            guard let arm = newestArm(of: records), !records.contains(where: { ends($0, identified: true) && $0.startDate >= arm.startDate }),
                  let newest = records.max(by: { $0.startDate < $1.startDate }), let name = newest.sourceDevice else { continue }
            rows.append(ArmedDevice(name: name, session: arm.id, armedAt: arm.startDate))
        }
        let identifiedMarks = identified.values.joined().filter { $0.stateChange == "armed" || ends($0, identified: true) }
        for (name, records) in named {
            guard let arm = newestArm(of: records),
                  !records.contains(where: { ends($0, identified: false) && $0.startDate >= arm.startDate }),
                  !identifiedMarks.contains(where: { $0.sourceDevice == name && $0.startDate >= arm.startDate }) else { continue }
            rows.append(ArmedDevice(name: name, session: arm.id, armedAt: arm.startDate))
        }
        return Array(rows.sorted { $0.armedAt > $1.armedAt }.prefix(listedCap))
            .sorted { ($0.name, $0.armedAt) < ($1.name, $1.armedAt) }
    }

    /// The newest arm among `records`.
    private static func newestArm(of records: [Event]) -> Event? {
        records.filter { $0.stateChange == "armed" }.max { $0.startDate < $1.startDate }
    }

    /// Whether `event` ends its device's monitoring: a disarm or a stopped or skipped re-arm, an interruption whatever its
    /// cause, and, from a record that carries the identifier, a reinstall, which cannot be another phone's.
    private static func ends(_ event: Event, identified: Bool) -> Bool {
        if event.interrupted == true { return true }
        guard let kind = event.stateChange else { return false }
        return monitoringEnds.contains(kind) || (identified && kind == "reinstalled")
    }

    /// The records that end a device's monitoring (ADR 0106, as amended): a disarm, and the two an armed session can end
    /// with no disarm after them, an automatic re-arm stopped with the PIN before it went live and one the crash-loop
    /// guard skipped (round o, GPT-6-n.4). The interruption before either has already alerted the other devices.
    static let monitoringEnds: Set<String> = ["disarmed", "armingCancelled", "reArmSkipped"]

    /// The most devices Home lists (ADR 0113): the ones whose arms are newest.
    static let listedCap = 10

    /// The other devices Home lists as armed (ADR 0107): `armedOtherDevices` without this device's own name and without
    /// the copies another iCloud account supplied, as the enrollment knows them now. Home shows this list, and the event
    /// store keeps each listed device's arm record from its budget by the same list (round p, GPT-6-o.4).
    @MainActor static func listedOnHome(_ events: [Event]) -> [ArmedDevice] {
        let enrollment = CloudEnrollment.shared
        return armedOtherDevices(events, thisDevice: DeviceInfo.name, thisDeviceID: DeviceIdentity.current(),
                                 include: { enrollment.copyIsOfThisAccount($0.id) })
    }

    /// Home's section (ADR 0106; the owner's words, 2026-11-21: "b, wording approved").
    static let otherDevicesTitle = "Armed on your other devices"
    static let otherDevicesFooter = "A device that loses power or its connection, or is turned off, stops being heard from. "
        + "Malinois sends no alert when it does."

    /// A row's line on when the device was last heard from (ADR 0106): iOS's words for the time gone by, then the time,
    /// with the day before it when it is not today; or, in ADR 0020's words, why not. A beat iCloud dates after `now`
    /// (another clock) reads as heard now.
    static func lastHeardLine(_ heard: LastHeard?, now: Date) -> String {
        guard case .at(let date, _)? = heard else { return lastHeardText(heard) }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        let ago = formatter.localizedString(for: min(date, now), relativeTo: now)
        return "Last heard \(ago), at \(clock(date, now: now))"
    }

    /// The time of a sign of life, with the day before it when it is not today.
    private static func clock(_ date: Date, now: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: now) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    /// How old a device's last sign of life is, as it is read, before its row says that it may no longer be watching: three beats
    /// (field-15; BACKLOG 290, the second round).
    static let silentAfter: TimeInterval = 900
    /// Whether `heard`, read at `readAt`, is that old. By when it was read, not by the time now: an answer from before this device
    /// went to the background, or offline, is old without saying anything of the other.
    static func isSilent(_ heard: LastHeard, readAt: Date) -> Bool {
        guard case .at(let date, _) = heard else { return false }
        return readAt.timeIntervalSince(date) > silentAfter
    }
    /// The row's line then, in the owner's words (2026-12-22: "Approve all"). "May": a device that only lost its network goes on
    /// watching.
    static func silentLine(since date: Date, now: Date) -> String {
        "Not heard from since \(clock(date, now: now)). It may no longer be watching."
    }

    /// A row's battery line, in the owner's words, or nil when the beat carried no level (ADR 0106, as amended): iOS's
    /// flag means on a charger, charging or full, so it reads "plugged in" (the owner, 2026-11-22: "a, wording approved").
    static func batteryLine(_ heard: LastHeard?) -> String? {
        guard case .at(_, let battery?)? = heard else { return nil }
        let percent = Int((min(max(battery.level, 0), 1) * 100).rounded())
        return "Battery \(percent)%" + (battery.charging ? ", plugged in" : "")
    }

    /// How often the section reads again while it is on screen: a beat's interval (ADR 0106).
    static var otherDevicesReadInterval: TimeInterval {
        #if DEBUG
        if let otherDevicesReadIntervalForTesting { return otherDevicesReadIntervalForTesting }
        #endif
        return 300
    }

    /// How often a row's time gone by is reckoned anew while it is on screen, with no read of iCloud: its words count in minutes.
    static var otherDevicesLinePeriod: TimeInterval {
        #if DEBUG
        if let otherDevicesLinePeriodForTesting { return otherDevicesLinePeriodForTesting }
        #endif
        return 60
    }

    #if DEBUG
    /// A test's shorter interval; nil outside tests.
    nonisolated(unsafe) static var otherDevicesReadIntervalForTesting: TimeInterval?
    /// A test's shorter period (BACKLOG 290); nil outside tests.
    nonisolated(unsafe) static var otherDevicesLinePeriodForTesting: TimeInterval?
    #endif

    /// Whether a beat goes out now: a Pro session, online.
    static func beatAllowed(sessionPro: Bool, online: Bool) -> Bool {
        sessionPro && online
    }

    /// iOS's battery level as a beat carries it: nil when iOS does not know it (it says -1).
    static func batteryLevel(fromIOS level: Float) -> Double? {
        level < 0 ? nil : Double(level)
    }

    /// Whether an Event Log record shows when its phone was last heard from: an arm record from
    /// another phone, on Pro. Never a record of a set-aside log, which asks nothing of iCloud
    /// (item 213): its row would say "Checking iCloud" for good. The event's screen asks this for
    /// both the read and the row, so the two cannot disagree.
    static func showsLastHeard(for event: Event, pro: Bool, setAside: Bool) -> Bool {
        !setAside && pro && event.stateChange == "armed" && event.isMirrored
    }

    /// The detail row's words (nil: the reader has not answered yet).
    static func lastHeardText(_ heard: LastHeard?) -> String {
        switch heard {
        case .at(let date, _)?: return date.formatted(date: .abbreviated, time: .standard)
        case .never?:        return "No heartbeat on record"
        case .unknown?:      return "Could not check iCloud"
        case nil:            return "Checking iCloud"
        }
    }
}

/// Shared storage for this phone's heartbeat-cleanup registry. EventStore seeds a
/// readable legacy log before count migration can discard arm rows; the engine uses
/// the same keys and one-time marker when registering watches or trimming trails.
@MainActor
enum BeatSessionRegistry {
    private static let sessionsKey = "com.malinois.beats.sessions"
    private static let seededKey = "com.malinois.beats.sessionsSeeded"

    static func read() -> [BeatSession] {
        guard let data = UserDefaults.standard.data(forKey: sessionsKey),
              let sessions = try? StoredJSON.decode([BeatSession].self, from: data) else { return [] }
        return sessions
    }

    @discardableResult
    static func save(_ sessions: [BeatSession]) -> Bool {
        guard let data = try? JSONEncoder().encode(sessions) else { return false }
        UserDefaults.standard.set(data, forKey: sessionsKey)
        return true
    }

    /// Takes these armed sessions off the list: an arm read with the old mark is named to no trim (ADR 0097's decision 6).
    static func forget(_ ids: Set<UUID>) {
        let sessions = read()
        let left = sessions.filter { !ids.contains($0.id) }
        if left.count != sessions.count { save(left) }
    }

    /// Pure: add only first-hand armed records not already registered.
    nonisolated static func addingLegacyWatches(_ sessions: [BeatSession], from events: [Event]) -> [BeatSession] {
        let known = Set(sessions.map(\.id))
        let fromLog = events
            .filter { $0.stateChange == "armed" && !$0.isMirrored && !known.contains($0.id) }
            .map { BeatSession(id: $0.id, start: $0.startDate) }
        return sessions + fromLog
    }

    /// Call only after the store successfully read its complete on-disk log. Do not
    /// mark a sealed or fresh log as migrated; unlock will retry with the real history.
    static func seedIfNeeded(from events: [Event]) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: seededKey) else { return }
        guard save(addingLegacyWatches(read(), from: events)) else { return }
        defaults.set(true, forKey: seededKey)
    }
}
