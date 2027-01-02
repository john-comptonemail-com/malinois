//
//  SavedSession.swift
//  Malinois
//
//  What an armed session, its countdown and its automatic re-arm save for the next start of Malinois (ADR 0122): thirteen
//  settings, in this file alone, and beside them the small file that says "an armed session is live" (`LiveSessionFile`; ADR 0139). Each step of an arm, a departure, a disarm and a start has a function of its own, since each is a
//  moment at which Malinois can be stopped; a copy of them all is never written back. What a start makes of them is one table,
//  decided from what was found before anything is written (`Found.outcome`), and nothing that was found goes before that is written. No screen,
//  sensor or iCloud type is in it.
//

import Foundation

extension InterruptionCause: Codable {}

/// The settings an armed session leaves for a start after a stop: who saves them, who takes them away, and what they mean.
@MainActor
final class SavedSession {

    /// Under the names 1.16 saves the first ten by: one that changed would lose a phone's marks at its update.
    enum Mark: String, CaseIterable, Sendable {
        /// From going live to the disarm: one that a start finds was left by a stop. Its value is the display's brightness to give back.
        case armed = "com.malinois.armedSession.brightness"
        /// The live session's ID, that of its "armed" entry (ADR 0095), so that the record of a stop names the session it ended.
        case session = "com.malinois.armedSession.id"
        /// When the iPhone started up, and when that was read, beside `armed` and beside `reArming`: together they tell a restart from a
        /// close (`BootStamp.classify`).
        case startUp = "com.malinois.armedSession.bootTime"
        case startUpRead = "com.malinois.armedSession.bootStampAt"
        /// When the five-minute check last saw monitoring run (ADR 0100's decision 5).
        case lastRan = "com.malinois.armedSession.lastRan"
        /// A countdown, or its calibration, is under way. The owner's own is said and never re-armed.
        case countdown = "com.malinois.arming.inProgress"
        /// The automatic re-arm's countdown is under way.
        case reArming = "com.malinois.recovery.inProgress"
        /// An automatic re-arm is owed: from the stop's record to the re-arm's countdown, or to the entry that it was declined.
        case reArmOwed = "com.malinois.recovery.pendingReArm"
        /// The last time a re-arm was tried, against a loop of crashes.
        case lastReArm = "com.malinois.recovery.lastAt"
        /// The departure under way has its record, so a stop during it is that departure's.
        case leftScreen = "com.malinois.armed.backgroundLapseLogged"
        /// The stops whose records wait for the event log's reading, each until its record is on disk.
        case stopsToRecord = "com.malinois.recovery.stopsToRecord"
        /// How often and how long Malinois was off the screen, once that has no entry of its own any more (ADR 0134): there, a summary is due unless the
        /// log has it.
        case timeOffScreen = "com.malinois.armedSession.timeOffScreen"
        /// The file still there counts no more: it could not be deleted, or its session's stop isn't in the log yet and waits in `stopsToRecord`. Its
        /// value is that session's ID, or a word for a file that could not be read.
        case fileIsOver = "com.malinois.armedSession.fileIsOver"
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

    /// An armed session's times off the screen, the first ones too. One value, so that no stop can leave a new number beside an old length, with its
    /// session's name, so that it is never taken for another's.
    struct TimeOffScreen: Codable, Equatable, Sendable {
        let session: String
        let times: Int
        /// Of those that have ended. Exact: many short ones would each be rounded away.
        let seconds: Double

        /// For the entry, which can carry a century.
        var wholeSeconds: Int { Int(min(seconds, 100 * 365 * 86_400)) }

        /// What Malinois saves: a damaged one is none.
        fileprivate var canBeTrue: Bool {
            UUID(uuidString: session) != nil && ResponseTable.wantsASummary(departures: times) && seconds.isFinite && seconds >= 0
        }
    }

    /// What a start finds, read before anything is written.
    struct Found: Equatable, Sendable {
        /// The brightness to give back, zero included; nil when no armed session was left, or it was disarmed.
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
        /// Whatever the other marks say: a start that was stopped after its marks had gone may have left it.
        var timeOffScreen: TimeOffScreen?
        /// The session's stop has its entry already, from a start that was stopped before it had finished. No second one, but the re-arm is owed.
        var stopIsTold = false
        /// The brightness of a session that was left as armed and that the log, or the file by its name, says was disarmed. It is over: no stop, no
        /// re-arm.
        var disarmed: Double?
        /// The settings are of before a disarm: the marks of a session that is over are there still.
        var settingsAreOfTheDisarmed = false

        /// What the start does with it, the first of the marks that is there deciding: an armed session, a re-arm's countdown, a re-arm still
        /// owed, whose stop has its record, or the owner's own countdown, which never re-arms. A departure's record stands for a stop of an
        /// armed session or a re-arm during it, and a second one would say it twice, but not for a restart, which it cannot tell of.
        var outcome: Outcome {
            let isTold = leftScreen && cause != .rebooted
            if armed != nil {
                return Outcome(record: isTold || stopIsTold ? nil : .stop, reArmOwed: true, leftScreenGoes: true, goes: [.armed, .session, .reArming, .countdown])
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
        /// "Arming did not complete", of the owner's own countdown, or of "Before you arm" before it.
        case armingInterrupted
    }

    /// What a start does with what it found.
    struct Outcome: Equatable, Sendable {
        var record: OwedRecord?
        var reArmOwed = false
        /// The departure's mark has said what it had to.
        var leftScreenGoes = false
        /// The marks that go once the record is written and the re-arm is owed, in this order (`startHasRead`).
        var goes: [Mark] = []
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// The other place that knows of a live session, on the storage from the moment before "Monitoring armed".
    let file = LiveSessionFile()

    #if DEBUG
    /// Test-only: hears a mark just after it has gone, by its name.
    var retiredForTesting: ((String) -> Void)?
    #endif

    // MARK: - An arm, a departure, a disarm

    /// The countdown runs, or "Before you arm" is on the screen, which comes before it once Start countdown was tapped: a stop from here to going live leaves
    /// this behind.
    func countdownBegan() { defaults.set(true, forKey: Mark.countdown.rawValue) }

    /// The sensors run, under the "Calibrated" card. A departure recorded before that is the countdown's and covers no stop of this
    /// session, so its mark goes before the armed one is there. So does an earlier session's name, which a disarm that was cut off may have left: a start
    /// would ask the log about that one, read "disarmed", and hide a stop of this one. The marks of the countdown go last: the armed one
    /// covers the session from here.
    func wentLive(brightness: Double, startUp: BootStamp?) {
        remove(.leftScreen)
        remove(.session)
        defaults.set(brightness, forKey: Mark.armed.rawValue)
        save(startUp)
        retire([.reArming, .countdown])
    }

    /// The live session's ID, saved just before its "armed" entry is written, and the file with it: iOS stores the settings some time later, and a
    /// power cut until then would leave the entry and nothing that says it was stopped.
    func named(_ session: UUID, on device: UUID? = DeviceIdentity.current()) {
        defaults.set(session.uuidString, forKey: Mark.session.rawValue)
        let live = LiveSessionFile.Session(id: session, brightness: defaults.double(forKey: Mark.armed.rawValue), startUp: startUpSaved, device: device)
        if file.begin(live) { remove(.fileIsOver) }   // it was of the file that stood there
    }

    func monitoringRan(at now: Date = Date()) { defaults.set(now.timeIntervalSince1970, forKey: Mark.lastRan.rawValue) }

    /// After the departure's record: a stop between the two is recorded twice, never not at all.
    func departureRecorded() { defaults.set(true, forKey: Mark.leftScreen.rawValue) }

    func backOnScreen() { remove(.leftScreen) }

    /// The disarm, or a cancel: after "disarmed" is written. `withThePIN`: a re-arm still owed from before goes too, since whoever has
    /// the PIN has ended the watching, and so does the time of the last try, which the next armed session has no
    /// part in. A cancel needs none, so it takes neither away: anyone could end a re-arm with ARM and Cancel.
    func ended(withThePIN: Bool) {
        // Its summary is written by now. Another session's stays: a start has still to tell of it.
        if let session = defaults.string(forKey: Mark.session.rawValue) { timeOffScreenIsTold(of: session) }
        // What an earlier session still owed first: once the armed mark has gone, no setting names the session that was disarmed, and a re-arm still owed would
        // come after the PIN. And the last try's time, or the next armed session's first stop would count as the second of this loop.
        if withThePIN { retire([.reArmOwed]) }
        if withThePIN { remove(.lastReArm) }
        retire([.armed])
        remove(.session)
        retire([.reArming, .countdown])
        removeStartUp()
        remove(.lastRan)
    }

    /// The file of `session` has said what it had to, after "disarmed" or once the session's stop has its entry on the storage. `entriesMissing`: some of its
    /// entries could not be saved, "disarmed" perhaps among them, so the file keeps saying that under another name, and no longer that a session is
    /// live. Where neither can be done, the setting says it. No session given: a file that nobody could read.
    func fileEnds(_ session: UUID?, entriesMissing: Bool = false) {
        let isDone = if entriesMissing, let session { file.endWithEntriesMissing(session) } else { file.end(session) }
        if !isDone { return fileCountsNoMore(session) }
        if file.isGone { remove(.fileIsOver) }   // an earlier session's file may stand there still, and the setting is of that one
    }

    /// A start has read the file of `session` and written what it said. It stays, and counts no more, while the session's stop waits to be saved, or while the
    /// entry does that says some of its entries may be missing.
    func fileIsRead(_ session: UUID?) {
        let name = session?.uuidString ?? Event.noArmedSession
        if stopsToRecord.contains(where: { $0.session == name }) || file.lacksEntries(of: session) { fileCountsNoMore(session) } else { fileEnds(session) }
    }

    /// The file stays for now, and the settings have what it says.
    func fileCountsNoMore(_ session: UUID?) { defaults.set(session?.uuidString ?? Self.unreadableFile, forKey: Mark.fileIsOver.rawValue) }
    private static let unreadableFile = "unreadable"

    // MARK: - A start

    /// What a start asks the event log about an armed session, by its name.
    struct AskedOfTheLog {
        /// This iPhone's own log has the session's "disarmed".
        let isDisarmed: (String) -> Bool
        /// It has the entry of the session's stop. A departure's is not that.
        let hasItsStop: (String) -> Bool
        /// The newest session that began after that one had ended, by its stop or by a departure with no return. Nil where the log doesn't show that plainly.
        var begunAfterItsEnd: (String) -> String? = { _ in nil }
    }

    /// What an earlier run left, from both places, the file first; nothing is taken away. The two can contradict each other, since a power cut takes back
    /// what iOS had not stored of the settings and leaves the file. So the log is asked of each by itself, and a session's brightness, start-up time and
    /// name always come from one place. `renamed`: the file that says of its session that it was disarmed.
    ///
    /// A re-arm that is owed or under way in the settings has no name to ask for, so it stays owed: once more than asked where they are of before a disarm, and
    /// never once less.
    func whatWasLeft(file: LiveSessionFile.Reading, renamed: LiveSessionFile.Reading, startUp current: BootStamp?, on device: UUID?, log: AskedOfTheLog) -> Found {
        func isDisarmed(_ session: String) -> Bool {
            session != Event.noArmedSession && (renamed.session?.id.uuidString == session || log.isDisarmed(session))
        }
        // Disarmed itself, or the newest that was armed after its end was. One without a name is never over: no "armed" has none.
        func isOver(_ session: String) -> Bool { isDisarmed(session) || log.begunAfterItsEnd(session).map(isDisarmed) ?? false }
        func isTold(_ session: String) -> Bool { log.hasItsStop(session) || stopsToRecord.contains { $0.session == session } }

        let settings = readAtAStart(startUp: current), name = settings.armed == nil ? nil : settings.session
        var found = settings
        if let name, isOver(name) {
            found = Found(timeOffScreen: settings.timeOffScreen, disarmed: settings.armed, settingsAreOfTheDisarmed: true)
        } else if let name, name != Event.noArmedSession {
            found.stopIsTold = isTold(name)
        }

        let over = value(.fileIsOver) as? String
        switch file {
        case .nothing, .notYet:
            return found
        case .damaged:
            // A session was live, and the settings know of none that is not over: a stop with no known cause.
            guard over != Self.unreadableFile, found.armed == nil, !settings.reArming, !settings.reArmOwed else { return found }
            return Found(armed: found.disarmed ?? 0, countdown: settings.countdown, timeOffScreen: settings.timeOffScreen)
        case .session(let left):
            let session = left.id.uuidString
            guard over != session else { return found }
            guard !isOver(session) else {
                if found.disarmed == nil { found.disarmed = left.brightness }
                return found
            }
            let told = isTold(session), isTheSettingsToo = name == session
            // Its stop is told, and the settings have another session whose stop is not: that one, or it would never be.
            if told, found.armed != nil, !isTheSettingsToo, !found.stopIsTold { return found }
            return Found(armed: left.brightness, session: session, reArming: settings.reArming, reArmOwed: settings.reArmOwed, countdown: settings.countdown,
                         leftScreen: isTheSettingsToo && settings.leftScreen,
                         cause: BootStamp.classify(armed: left.startUp(on: device), current: current) ?? (isTheSettingsToo ? settings.cause : nil),
                         lastRan: isTheSettingsToo ? settings.lastRan : nil, timeOffScreen: settings.timeOffScreen, stopIsTold: told)
        }
    }

    /// The settings alone, as a start finds them.
    func readAtAStart(startUp current: BootStamp?) -> Found {
        var found = Found()
        found.cause = BootStamp.classify(armed: startUpSaved, current: current)
        found.lastRan = (value(.lastRan) as? Double).flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
        found.armed = value(.armed) == nil ? nil : defaults.double(forKey: Mark.armed.rawValue)
        found.session = defaults.string(forKey: Mark.session.rawValue).flatMap(UUID.init(uuidString:))?.uuidString ?? Event.noArmedSession
        found.reArming = isSet(.reArming)
        found.reArmOwed = isSet(.reArmOwed)
        found.countdown = isSet(.countdown)
        found.leftScreen = isSet(.leftScreen)
        found.timeOffScreen = timeOffScreen
        if found.timeOffScreen == nil { remove(.timeOffScreen) }
        return found
    }

    /// Once the stop has its record: from here a start that ends before Malinois is on screen still leaves the re-arm owed.
    func reArmIsOwed() { defaults.set(true, forKey: Mark.reArmOwed.rawValue) }

    /// The end of a start's look, once everything is written: the marks that `outcome` names, then what belongs to a session that is over in any case, a
    /// name and the times that a disarm was cut off before, then the departure's.
    func startHasRead(_ outcome: Outcome) {
        retire(outcome.goes)
        remove(.session)
        removeStartUp()
        remove(.lastRan)
        if outcome.leftScreenGoes { backOnScreen() }
    }

    /// Takes away the marks, in this order, without asking first whether they are there: iOS can have none of the settings for a while, and have them
    /// again later, and a mark that stayed would tell of a session that is over. The caller has written what takes their place.
    func retire(_ marks: [Mark]) {
        for mark in marks {
            #if DEBUG
            let isThere = value(mark) != nil
            #endif
            remove(mark)
            #if DEBUG
            if isThere { retiredForTesting?(mark.rawValue) }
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

    // MARK: - The time off the screen

    private var timeOffScreen: TimeOffScreen? {
        (value(.timeOffScreen) as? Data).flatMap { try? StoredJSON.decode(TimeOffScreen.self, from: $0) }.flatMap { $0.canBeTrue ? $0 : nil }
    }

    /// At each departure from the sixth on, before its entry, and at each return.
    func timeOffScreen(is time: TimeOffScreen) {
        guard let data = try? JSONEncoder().encode(time) else { return }
        defaults.set(data, forKey: Mark.timeOffScreen.rawValue)
    }

    /// Once that session's summary is written. One that another session has saved meanwhile stays.
    func timeOffScreenIsTold(of session: String) {
        if timeOffScreen?.session == session { retire([.timeOffScreen]) }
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

    /// The countdown has a mark of its own before what was owed goes, so a stop during it is seen, and told from a restart. An older departure stands for no stop
    /// of it, so that mark goes first.
    func reArmBegan(startUp: BootStamp?) {
        remove(.leftScreen)
        defaults.set(true, forKey: Mark.reArming.rawValue)
        save(startUp)
        retire([.reArmOwed])
    }

    // MARK: - One setting

    private func value(_ mark: Mark) -> Any? { defaults.object(forKey: mark.rawValue) }
    private func isSet(_ mark: Mark) -> Bool { defaults.bool(forKey: mark.rawValue) }
    private func remove(_ mark: Mark) { defaults.removeObject(forKey: mark.rawValue) }

    /// Nil when either half is missing: a mark from before the boot time was saved with it, or a kernel that would
    /// not answer at the arm.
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
