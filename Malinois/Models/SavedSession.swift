//
//  SavedSession.swift
//  Malinois
//
//  What an armed session, its countdown and its automatic re-arm save for the next start of Malinois (BACKLOG 290; ADR 0122): ten
//  settings, in this file alone. Each step of an arm, a departure, a disarm and a start has a function of its own, since each is a
//  moment at which Malinois can be stopped; a copy of all ten is never written back. What a start makes of them is one table,
//  decided from what was found before anything is written (`Found.outcome`). No screen, sensor or iCloud type is in it.
//

import Foundation

extension InterruptionCause: Codable {}

/// The settings an armed session leaves for a start after a stop, ten and the stops that wait: who saves them, who takes them away, and
/// what they mean.
@MainActor
final class SavedSession {

    /// Under the names 1.16 saves the first ten by: one that changed would lose a phone's marks at its update.
    enum Mark: String, CaseIterable, Sendable {
        /// From going live to the disarm: one that a start finds was left by a stop. Its value is the display's brightness to give back.
        case armed = "com.malinois.armedSession.brightness"
        /// The live session's ID, that of its "armed" entry (ADR 0095), so that the record of a stop names the session it ended.
        case session = "com.malinois.armedSession.id"
        /// When the iPhone started up, and when that was read, beside `armed` and beside `reArming`: together they tell a restart from a
        /// close (`BootStamp.classify`; BACKLOG 53).
        case startUp = "com.malinois.armedSession.bootTime"
        case startUpRead = "com.malinois.armedSession.bootStampAt"
        /// When the five-minute check last saw monitoring run (ADR 0100's decision 5).
        case lastRan = "com.malinois.armedSession.lastRan"
        /// A countdown, or its calibration, is under way (R3.2). The owner's own is said and never re-armed.
        case countdown = "com.malinois.arming.inProgress"
        /// The automatic re-arm's countdown is under way (F1).
        case reArming = "com.malinois.recovery.inProgress"
        /// An automatic re-arm is owed: from the stop's record to the re-arm's countdown, or to the entry that it was declined (M4).
        case reArmOwed = "com.malinois.recovery.pendingReArm"
        /// The last time a re-arm was tried, against a loop of crashes.
        case lastReArm = "com.malinois.recovery.lastAt"
        /// The departure under way has its record, so a stop during it is that departure's (32.R6).
        case leftScreen = "com.malinois.armed.backgroundLapseLogged"
        /// The stops whose records wait for the event log's reading, each until its record is on disk (audit-19, BACKLOG 290).
        case stopsToRecord = "com.malinois.recovery.stopsToRecord"
    }

    /// A stop that a start has found and cannot record yet, since the event log is still being read. Its marks go meanwhile, so what
    /// they said is kept here, and a second stop in that moment does not lose it.
    struct WaitingStop: Codable, Equatable, Sendable {
        /// Its record's own, so that a start which finds it here and in the log writes no second one.
        let id: UUID
        let session: String
        let cause: InterruptionCause?
        let lastRan: Date?
        /// When the iPhone had started up, as the start that found the stop read it.
        let startedUp: Date?
        let foundAt: Date
        /// Malinois had left the screen, and the departure has its record: monitoring ended there. Nil otherwise.
        var hadLeftTheScreen: Bool?
    }

    /// What a start finds, read before anything is written.
    struct Found: Equatable, Sendable {
        /// The brightness to give back, zero included; nil when no armed session was left.
        var armed: Double?
        /// The session's name; `Event.noArmedSession` where nothing readable was saved.
        var session = Event.noArmedSession
        var reArming = false
        var reArmOwed = false
        var countdown = false
        var leftScreen = false
        /// A restart, or Malinois alone was closed; nil when that is not known.
        var cause: InterruptionCause?
        var lastRan: Date?

        /// What the start does with it, the first of the marks that is there deciding: an armed session, a re-arm's countdown, a re-arm still
        /// owed, whose stop has its record, or the owner's own countdown, which never re-arms. A departure's record stands for a stop of an
        /// armed session or a re-arm during it, and a second one would say it twice (32.R6), but not for a restart, which it cannot tell of
        /// (item 53).
        var outcome: Outcome {
            let isTold = leftScreen && cause != .rebooted
            if armed != nil {
                return Outcome(record: isTold ? nil : .stop, reArmOwed: true, leftScreenGoes: true, goes: [.armed, .session, .reArming, .countdown])
            }
            if reArming { return Outcome(record: isTold ? nil : .reArmStopped, reArmOwed: true, leftScreenGoes: true, goes: [.reArming, .countdown]) }
            if reArmOwed { return Outcome(reArmOwed: true, goes: [.countdown]) }
            // A departure's record says that Malinois waits; this one that it waits no more.
            if countdown { return Outcome(record: .armingInterrupted, leftScreenGoes: true, goes: [.countdown]) }
            return Outcome()
        }
    }

    /// The record a start owes.
    enum OwedRecord: Equatable, Sendable {
        /// The armed session's stop, under its name.
        case stop
        /// The automatic re-arm's countdown was stopped: a stop of no session.
        case reArmStopped
        /// "Arming did not complete", of the owner's own countdown.
        case armingInterrupted
    }

    /// What a start does with what it found.
    struct Outcome: Equatable, Sendable {
        var record: OwedRecord?
        var reArmOwed = false
        /// The departure's mark has said what it had to.
        var leftScreenGoes = false
        /// The marks that go once the record is written and the re-arm is owed, in this order.
        var goes: [Mark] = []
    }

    private var defaults: UserDefaults { .standard }

    #if DEBUG
    /// Test-only: hears a mark just after it has gone, by its name.
    var retiredForTesting: ((String) -> Void)?
    #endif

    // MARK: - An arm, a departure, a disarm

    /// The countdown runs: a stop from here to going live leaves this behind.
    func countdownBegan() { defaults.set(true, forKey: Mark.countdown.rawValue) }

    /// The sensors run, under the "Calibrated" card. A departure recorded before that is the countdown's and covers no stop of this
    /// session, so its mark goes before the armed one is there (BACKLOG 276's f4e1). The marks of the countdown go last: the armed one
    /// covers the session from here.
    func wentLive(brightness: Double, startUp: BootStamp?) {
        remove(.leftScreen)
        defaults.set(brightness, forKey: Mark.armed.rawValue)
        save(startUp)
        retire([.reArming, .countdown])
    }

    /// The live session's ID, saved just before its "armed" entry is written.
    func named(_ session: UUID) { defaults.set(session.uuidString, forKey: Mark.session.rawValue) }

    func monitoringRan(at now: Date = Date()) { defaults.set(now.timeIntervalSince1970, forKey: Mark.lastRan.rawValue) }

    /// After the departure's record (item 144): a stop between the two is recorded twice, never not at all.
    func departureRecorded() { defaults.set(true, forKey: Mark.leftScreen.rawValue) }

    func backOnScreen() { remove(.leftScreen) }

    /// The disarm, or a cancel: after "disarmed" is written. `withThePIN`: a re-arm still owed from before goes too, since whoever has
    /// the PIN has ended the watching (full-267, BACKLOG 290), and so does the time of the last try, which the next armed session has no
    /// part in. A cancel needs none, so it takes neither away: anyone could end a re-arm with ARM and Cancel.
    func ended(withThePIN: Bool) {
        retire([.armed])
        remove(.session)
        retire([.reArming, .countdown])
        removeStartUp()
        remove(.lastRan)
        if withThePIN {
            retire([.reArmOwed])
            remove(.lastReArm)
        }
    }

    // MARK: - A start

    /// The ten as a start finds them. When the iPhone had started up, and when monitoring last ran, are read once and go at once.
    func readAtAStart(startUp current: BootStamp?) -> Found {
        var found = Found()
        found.cause = BootStamp.classify(armed: startUpSaved, current: current)
        removeStartUp()
        found.lastRan = (value(.lastRan) as? Double).flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
        remove(.lastRan)
        found.armed = value(.armed) == nil ? nil : defaults.double(forKey: Mark.armed.rawValue)
        found.session = defaults.string(forKey: Mark.session.rawValue).flatMap(UUID.init(uuidString:))?.uuidString ?? Event.noArmedSession
        found.reArming = isSet(.reArming)
        found.reArmOwed = isSet(.reArmOwed)
        found.countdown = isSet(.countdown)
        found.leftScreen = isSet(.leftScreen)
        return found
    }

    /// Once the stop has its record: from here a start that ends before Malinois is on screen still leaves the re-arm owed (M4).
    func reArmIsOwed() { defaults.set(true, forKey: Mark.reArmOwed.rawValue) }

    /// Takes away the marks that are there, in this order. The caller has written what takes their place.
    func retire(_ marks: [Mark]) {
        for mark in marks where value(mark) != nil {
            remove(mark)
            #if DEBUG
            retiredForTesting?(mark.rawValue)
            #endif
        }
    }

    // MARK: - A stop whose record waits

    /// In the order in which they were found: more than one where Malinois was stopped again before the log could be read.
    var stopsToRecord: [WaitingStop] {
        (value(.stopsToRecord) as? Data).flatMap { try? StoredJSON.decode([WaitingStop].self, from: $0) } ?? []
    }

    /// Before the stop's marks go.
    func stopWaits(_ stop: WaitingStop) { save(stopsToRecord + [stop]) }

    /// Once its record is on disk.
    func stopIsRecorded(_ id: UUID) {
        let waiting = stopsToRecord
        if waiting.contains(where: { $0.id == id }) { save(waiting.filter { $0.id != id }) }
    }

    private func save(_ stops: [WaitingStop]) {
        guard !stops.isEmpty, let data = try? JSONEncoder().encode(stops) else { return remove(.stopsToRecord) }
        defaults.set(data, forKey: Mark.stopsToRecord.rawValue)
    }

    // MARK: - The automatic re-arm

    var owesAReArm: Bool { isSet(.reArmOwed) }

    /// Notes that a re-arm is tried at `now`, and gives the time of the last try, zero for none.
    func reArmTried(at now: TimeInterval) -> TimeInterval {
        let last = defaults.double(forKey: Mark.lastReArm.rawValue)
        defaults.set(now, forKey: Mark.lastReArm.rawValue)
        return last
    }

    /// After the entry that says so: the refusal uses this try up, and ends the count of them. The next armed session is one that the owner begins, and
    /// its first stop is no second one of this loop.
    func reArmDeclined() {
        retire([.reArmOwed])
        remove(.lastReArm)
    }

    /// The countdown has a mark of its own before what was owed goes, so a stop during it is seen (F1), and told from a restart (53).
    func reArmBegan(startUp: BootStamp?) {
        defaults.set(true, forKey: Mark.reArming.rawValue)
        save(startUp)
        retire([.reArmOwed])
    }

    // MARK: - One setting

    private func value(_ mark: Mark) -> Any? { defaults.object(forKey: mark.rawValue) }
    private func isSet(_ mark: Mark) -> Bool { defaults.bool(forKey: mark.rawValue) }
    private func remove(_ mark: Mark) { defaults.removeObject(forKey: mark.rawValue) }

    /// Nil when either half is missing: a mark from before BACKLOG 53, or a kernel that would not answer at the arm.
    private var startUpSaved: BootStamp? {
        guard let bootTime = value(.startUp) as? Double, let takenAt = value(.startUpRead) as? Double else { return nil }
        return BootStamp(bootTime: bootTime, takenAt: takenAt)
    }

    /// A kernel that will not answer leaves no stamp, so the next start tells nothing rather than guessing.
    private func save(_ startUp: BootStamp?) {
        guard let startUp else { return removeStartUp() }
        defaults.set(startUp.bootTime, forKey: Mark.startUp.rawValue)
        defaults.set(startUp.takenAt, forKey: Mark.startUpRead.rawValue)
    }

    private func removeStartUp() {
        remove(.startUp)
        remove(.startUpRead)
    }
}
