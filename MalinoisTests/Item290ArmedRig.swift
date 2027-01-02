//
//  Item290ArmedRig.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 1 (docs/design/1.17/armed-session.md, section 5): the phone its tests share,
//  the ten settings an armed session saves, and Malinois opened again on what was on disk at a stop. The stand-ins: the
//  screen's brightness (the Simulator's is a constant), a tripwire that latches as Motion does, and a watcher that sees
//  each write of the ten settings and each line of the journal as it is made. What a test needs for its meaning, and does
//  not itself prove, says "a control" in its message.
//

import XCTest
@testable import Malinois

/// One phone of the armed session's tests.
@MainActor
struct Item290ArmedPhone {
    let engine: MonitoringEngine
    let store: EventStore
    let settings: AppSettings
    let camera: FakeCamera
    let display: DisplayForTesting
}

@MainActor
enum Item290ArmedRig {

    /// A phone: Touch and Motion with no camera, one tripwire enough, no countdown, Guided Access not required,
    /// Stealth, no alarm on a suspected attack, online, its volume, battery and heat ones that write no entry, its screen at
    /// `brightness`; the settings then as `configure` leaves them. `unlocked` answers the launch's question whether the phone
    /// can be read, and `stored` stands for the stored settings. `configure` comes before the other two closures, so that a
    /// trailing one is it (Swift 6 matches them forward only).
    static func phone(timing: EngineTiming = EngineCharacterizationTests.fastTiming, store given: EventStore? = nil,
                      settings stored: AppSettings? = nil, brightness: CGFloat = 0.8,
                      _ configure: (AppSettings) -> Void = { _ in },
                      thermal: @escaping @MainActor () -> ProcessInfo.ThermalState = { .nominal },
                      unlocked: @escaping @MainActor () -> Bool = { true }) -> Item290ArmedPhone {
        let settings = stored ?? AppSettings(alarm: true)
        if stored == nil {
            settings.gracePeriodSeconds = 0
            settings.requireGuidedAccess = false
            settings.enabledSensors = [.touch, .motion]
            settings.triggerMode = .any
            settings.responseMode = .stealth
            settings.jammingResponse = false
            settings.cloudBackup = true
        }
        configure(settings)
        let store = given ?? EventStore()
        let camera = FakeCamera()
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: camera, timing: timing,
                                                          protectedDataAvailable: unlocked, thermalState: thermal))
        let display = DisplayForTesting(brightness: brightness)
        engine.displayForTesting = display
        engine.simulateConnectivityForTesting(online: true)
        engine.simulateGuidedAccessForTesting(on: false)   // whatever the phone the tests run on says
        engine.outputVolumeForTesting = { 1.0 }
        engine.batteryForTesting = { (level: 0.9, state: .unplugged) }
        engine.devicePasscodeMissingForTesting = false
        engine.settingsWereResetForTesting = false
        return Item290ArmedPhone(engine: engine, store: store, settings: settings,
                                 camera: camera, display: display)
    }

    /// Turns the main run loop until `condition` holds or `timeout` passes.
    @discardableResult
    static func pump(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        Item265ArmingRig.pump(until: condition, timeout: timeout)
    }

    /// Lets the main loop run what is ready, and waits for nothing.
    static func letRunWhatIsReady() {
        var turns = 0
        while turns < 500, CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource { turns += 1 }
    }

    /// Arms through the countdown (0 s), calibration and the Calibrated card, to the armed screen.
    static func arm(_ phone: Item290ArmedPhone, file: StaticString = #filePath, line: UInt = #line) {
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        XCTAssertTrue(pump(until: { phone.engine.state == .armed }, timeout: 5), "armed - a control", file: file, line: line)
    }

    /// A phone that has come to `stage` and stays there.
    static func phone(at stage: SessionPhase) -> Item290ArmedPhone {
        var timing = EngineCharacterizationTests.fastTiming
        if stage == .calibrating { timing.calibrationDuration = 30 }
        if stage == .card { timing.calibrationReview = 60 }
        let phone = Self.phone(timing: timing) {
            if stage == .guidedAccessCheck || stage == .countdown { $0.gracePeriodSeconds = 60 }
            if stage == .responding {   // its photo is held, so the answer goes on
                $0.enabledSensors = [.touch, .motion, .camera]
                $0.captureMode = .photo
                $0.cameraPosition = .front
                $0.cameraReadiness = .batterySaver
                $0.illumination = .off
            }
        }
        if stage == .disarmed { return phone }
        phone.engine.beginArming()
        if stage != .guidedAccessCheck { phone.engine.confirmGuidedAccessAndStartGrace() }
        if stage == .responding {
            XCTAssertTrue(pump(until: { phone.engine.sessionPhase == .watching }, timeout: 5), "armed - a control")
            phone.camera.holdStills = true
            phone.engine.handleTrip(.motion)
            XCTAssertTrue(pump(until: { phone.camera.stills.count == 1 }, timeout: 3), "its photo is held - a control")
        }
        XCTAssertTrue(pump(until: { phone.engine.sessionPhase == stage }, timeout: 5), "at \(stage) - a control")
        return phone
    }

    /// This phone's incidents, newest first: no status entry, no stop.
    static func incidents(_ store: EventStore) -> [Event] {
        store.events.filter { !$0.isMirrored && !$0.isStateChange && $0.interrupted != true }
    }

    /// From here neither the log nor the journal in `folder` takes a record. A journal must be there: with none, a new one is made, and takes one line.
    ///
    /// So it has to stay there. A moment after a save of the log the journal is tidied up, and goes if the log has all of its lines. That may still be to come here, of a
    /// save before this one: it leaves the journal alone.
    static func fillTheDisk(_ switches: EventStore.SwitchesForTesting, in folder: URL) throws {
        switches.journalIsLeftAlone = true
        letRunWhatIsReady()
        let journal = folder.appendingPathComponent(Item290Stop.journalName)
        if !FileManager.default.fileExists(atPath: journal.path) { try Data().write(to: journal) }
        switches.logSaveFails = true
        switches.journalOpenFails = true
    }

    /// The log can be saved again. The journal's lines have a switch of their own, `journalOpenFails`.
    static func makeRoomForTheLog(_ switches: EventStore.SwitchesForTesting) { (switches.logSaveFails, switches.journalIsLeftAlone) = (false, false) }

    // MARK: - Malinois opened again after a stop

    /// Malinois as it starts on what was on disk at `stop`, in a folder of its own, its start's own step held unless `held` says
    /// otherwise, so a re-arm it owes stays owed. With `unlocked` it looks at what was left at once; without, it waits for the unlock or
    /// the screen.
    static func launch(after stop: Item290Stop, timing: EngineTiming = EngineCharacterizationTests.fastTiming,
                       held: Bool = true, settings: AppSettings? = nil,
                       switches: EventStore.SwitchesForTesting = EventStore.SwitchesForTesting(), unlocked: Bool = true,
                       logSealed lock: LockState? = nil, grace: Int = 60) throws -> (phone: Item290ArmedPhone, folder: URL) {
        let own = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder")
        let folder = own.appendingPathComponent("again-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try (stop.journal ?? Data()).write(to: folder.appendingPathComponent(Item290Stop.journalName))
        let log = folder.appendingPathComponent(Item290Stop.logName)
        try stop.log?.write(to: log)
        try stop.seen?.write(to: folder.appendingPathComponent(Item290Stop.seenName))
        try stop.putFiles(in: folder)
        if lock != nil { try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path) }
        TestIsolation.clearRecoveryFlags()
        Item290Mark.put(stop.marks)
        EventStore.rootOverrideForTesting = folder
        defer { EventStore.rootOverrideForTesting = own }
        let store: EventStore
        if let lock { store = EventStore(protectedDataAvailable: { lock.unlocked }, switchesForTesting: switches) }
        else { store = EventStore(switchesForTesting: switches) }
        func start() -> Item290ArmedPhone {
            Self.phone(timing: timing, store: store, settings: settings, { if settings == nil { $0.gracePeriodSeconds = grace } }, unlocked: { unlocked })
        }
        let phone = held ? TestIsolation.holdingTheStart(start()) : start()
        return (phone, folder)
    }

    /// What Malinois finds when it is opened again, unlocked and on screen, after `stop`.
    static func openedAgain(after stop: Item290Stop) throws -> Item290Found {
        let (phone, _) = try launch(after: stop)
        let found = Item290Found(before: stop.records, events: phone.store.events, marks: Item290Mark.saved(),
                                 homeSaysInterrupted: phone.engine.recoveredInterruptedSession)
        phone.store.drainIOForTesting()
        return found
    }
}

// MARK: - The ten settings

/// The settings an armed session saves: ten (the design's Appendix E), under the names 1.16 saves them by, since 1.17 an eleventh, and since 1.18 a twelfth.
/// Spelled out here: a name that changed would lose a phone's marks at its update.
enum Item290Mark: String, CaseIterable {
    /// The armed mark, whose value is the brightness to give back.
    case armed = "com.malinois.armedSession.brightness"
    /// The armed session's ID.
    case session = "com.malinois.armedSession.id"
    /// When the iPhone started up, and when that was read: together they tell a restart from a close.
    case startUp = "com.malinois.armedSession.bootTime"
    case startUpRead = "com.malinois.armedSession.bootStampAt"
    /// When the five-minute check last ran.
    case lastRan = "com.malinois.armedSession.lastRan"
    /// A countdown, or its calibration, is under way.
    case countdown = "com.malinois.arming.inProgress"
    /// The automatic re-arm's countdown is under way.
    case reArming = "com.malinois.recovery.inProgress"
    /// A re-arm is owed.
    case reArmOwed = "com.malinois.recovery.pendingReArm"
    /// The last time a re-arm was tried.
    case lastReArm = "com.malinois.recovery.lastAt"
    /// The departure under way has its record.
    case leftScreen = "com.malinois.armed.backgroundLapseLogged"
    /// The stops whose records wait for the log's reading (audit-19).
    case stopsToRecord = "com.malinois.recovery.stopsToRecord"
    /// How often and how long Malinois was off the screen, from the sixth time on.
    case timeOffScreen = "com.malinois.armedSession.timeOffScreen"
    /// The live session's file counts no more, though it is still there.
    case fileIsOver = "com.malinois.armedSession.fileIsOver"
    /// The numbers of records that could not be saved.
    case unsaved = "com.malinois.recovery.unsavedEntries"

    /// Those that are saved now.
    static func saved() -> [Item290Mark: NSObject] {
        var found: [Item290Mark: NSObject] = [:]
        for mark in allCases { found[mark] = UserDefaults.standard.object(forKey: mark.rawValue) as? NSObject }
        return found
    }

    /// Saves these and no other of the ten.
    static func put(_ marks: [Item290Mark: NSObject]) {
        for mark in allCases {
            if let value = marks[mark] { UserDefaults.standard.set(value, forKey: mark.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: mark.rawValue) }
        }
    }

    /// Whether the two values are one: the start-up time within a second, since the Mac's clock may correct it meanwhile.
    func isTheSame(_ one: NSObject?, _ other: NSObject?) -> Bool {
        if self == .startUp, let one = one as? NSNumber, let other = other as? NSNumber {
            return abs(one.doubleValue - other.doubleValue) < 1
        }
        return one == other
    }
}

// MARK: - A stop

/// What a stop of Malinois leaves at one moment: the last thing written before it, the ten settings, and the event log, its
/// journal and the note of what was read as they are on disk.
struct Item290Stop {
    static let journalName = "events.journal"
    static let logName = "events.json"
    static let seenName = "seen.json"

    let after: String
    let marks: [Item290Mark: NSObject]
    let journal: Data?
    let log: Data?
    /// The armed session's file and the renamed one, by name: "live-session.json" and "entries-missing.json".
    var files: [String: Data] = [:]
    /// The note of what was read, which a real phone keeps too. Nil where there is none: then nothing counts as read.
    var seen: Data?

    /// The same with the settings as `marks` has them: after a power cut iOS may have stored none of the last ones, and the files are there.
    func afterAPowerCut(marks: [Item290Mark: NSObject] = [:]) -> Item290Stop {
        Item290Stop(after: after + ", and the power gone", marks: marks, journal: journal, log: log, files: files, seen: seen)
    }

    /// The stop now, of the Malinois whose store is in `folder`. The journal is read before the log: a line leaves it only once
    /// the log has the record.
    static func now(after: String, in folder: URL) -> Item290Stop {
        let journal = try? Data(contentsOf: folder.appendingPathComponent(journalName))
        let log = try? Data(contentsOf: folder.appendingPathComponent(logName))
        return Item290Stop(after: after, marks: Item290Mark.saved(), journal: journal, log: log, files: files(in: folder),
                           seen: try? Data(contentsOf: folder.appendingPathComponent(seenName)))
    }

    /// The files, where a start looks for them.
    func putFiles(in folder: URL) throws {
        guard !files.isEmpty else { return }
        let place = folder.appendingPathComponent("LiveSession", isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for (name, content) in files { try content.write(to: place.appendingPathComponent(name)) }
    }

    /// The same where the iPhone has started up again since: what the settings and the file have of a start-up is of a day before the present one.
    func withARestartSince() throws -> Item290Stop {
        let now = try XCTUnwrap(BootStamp.current(), "the start-up time - a control")
        let startUp = now.bootTime - 86_400, read = now.bootTime - 3_600
        var marks = marks
        if marks[.startUp] != nil { (marks[.startUp], marks[.startUpRead]) = (NSNumber(value: startUp), NSNumber(value: read)) }
        let files = try files.mapValues { content in
            var file = try XCTUnwrap(JSONSerialization.jsonObject(with: content) as? [String: Any], "the file - a control")
            (file["startUp"], file["startUpRead"]) = (startUp, read)
            return try JSONSerialization.data(withJSONObject: file)
        }
        return Item290Stop(after: after, marks: marks, journal: journal, log: log, files: files, seen: seen)
    }

    static func files(in folder: URL) -> [String: Data] {
        let files = folder.appendingPathComponent("LiveSession", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: files.path)) ?? []
        return names.reduce(into: [:]) { $0[$1] = try? Data(contentsOf: files.appendingPathComponent($1)) }
    }

    /// The records on disk, each once.
    var records: [Event] {
        let journaled = journal.map { EventStore.journaledEvents(in: $0) } ?? []
        let logged = log.flatMap { try? StoredJSON.decode([Event].self, from: $0) } ?? []
        let known = Set(journaled.map(\.id))
        return journaled + logged.filter { !known.contains($0.id) }
    }
}

/// What Malinois found when it was opened again after a stop.
struct Item290Found {
    /// The records on disk at the stop.
    let before: [Event]
    /// The log once the launch had done its part, newest first.
    let events: [Event]
    /// The ten settings then.
    let marks: [Item290Mark: NSObject]
    /// Home says that an armed session was interrupted.
    let homeSaysInterrupted: Bool

    /// The records this launch wrote.
    var written: [Event] {
        let known = Set(before.map(\.id))
        return events.filter { !known.contains($0.id) }
    }

    /// A stop's cause, as the lists of the tests say it.
    static func words(for cause: InterruptionCause?) -> String {
        switch cause {
        case .terminated: "closed"
        case .rebooted: "restarted"
        default: cause?.rawValue ?? "cause not known"
        }
    }

    /// The causes a departure's record can have: Malinois left the screen, and may have come back.
    static let departures: [InterruptionCause] = [.backgrounded, .locked, .backgroundedDuringCountdown]

    /// Whether `record` tells of a departure.
    static func isADeparture(_ record: Event) -> Bool {
        record.interrupted == true && departures.contains { $0.rawValue == record.interruptionCause }
    }

    /// In words: what this launch wrote, a stop with its cause, and whether it owes a re-arm.
    var says: String {
        let words = written.map { record -> String in
            guard record.interrupted == true else {
                return record.stateChange == "armingInterrupted" ? "arming did not complete" : record.stateChange ?? "an incident"
            }
            let cause = " (" + Self.words(for: record.interruptionCause.flatMap(InterruptionCause.init(rawValue:))) + ")"
            guard let name = record.armedSession, name != Event.noArmedSession else { return "a stop of no session" + cause }
            let arms = events.filter { $0.stateChange == "armed" }.map(\.id.uuidString)
            if arms.first == name { return "a stop of its session" + cause }
            return (arms.contains(name) ? "a stop of an earlier session" : "a stop of a session not in the log") + cause
        }
        return (words.isEmpty ? "no record" : words.joined(separator: " and ")) + (marks[.reArmOwed] == nil ? "" : ", re-arm owed")
    }

    /// The armed sessions in the log without an end there, by name: no "disarmed" and no stop names them. A departure is no end.
    var sessionsWithoutAnEnd: [String] {
        sessions { $0.stateChange == "disarmed" || ($0.interrupted == true && !Self.isADeparture($0)) }
    }

    /// Those with neither an end nor a departure: nothing in the log says that the phone was not watched to the present.
    var sessionsNothingIsSaidOf: [String] {
        sessions { $0.stateChange == "disarmed" || $0.interrupted == true }
    }

    /// The armed sessions, by name, that no record of `those` names.
    private func sessions(withNoneOf those: (Event) -> Bool) -> [String] {
        let named = Set(events.filter(those).compactMap(\.armedSession))
        return events.filter { $0.stateChange == "armed" }.map(\.id.uuidString).filter { !named.contains($0) }
    }

    /// The stops in the log that name a session whose "armed" entry it does not have.
    var stopsWithoutASession: [String] {
        let arms = Set(events.filter { $0.stateChange == "armed" }.map(\.id.uuidString))
        return events.filter { $0.interrupted == true }.compactMap(\.armedSession)
            .filter { $0 != Event.noArmedSession && !arms.contains($0) }
    }
}

// MARK: - The launch's table

/// What a launch does with what an earlier run left, from the design's words (section 5, test 3) and not from the code's. The launch's
/// tests ask a whole Malinois of each row, and `Item290SavedSessionTests` the rule alone.
enum Item290LaunchTable {
    /// 16 mixes of the four marks, each with six cases: 96 rows. The marks left, in the order in which they win; the record owed
    /// when Malinois was stopped on screen, then when it had left the screen and that departure had its record, each for the
    /// iPhone as it was, started up again, or not known; whether a re-arm is owed after; and what becomes of the departure's mark.
    ///
    /// - `stop`: the armed session's stop, under its name. `again`: the automatic re-arm's countdown was stopped, a stop of no
    ///   session. `quiet`: "Arming did not complete", a status entry with no alert. `-`: no record.
    static let table = """
        armed reArming reArmOwed countdown | stop  stop  stop  | - stop  - | owed | goes
        armed reArming reArmOwed           | stop  stop  stop  | - stop  - | owed | goes
        armed reArming countdown           | stop  stop  stop  | - stop  - | owed | goes
        armed reArming                     | stop  stop  stop  | - stop  - | owed | goes
        armed reArmOwed countdown          | stop  stop  stop  | - stop  - | owed | goes
        armed reArmOwed                    | stop  stop  stop  | - stop  - | owed | goes
        armed countdown                    | stop  stop  stop  | - stop  - | owed | goes
        armed                              | stop  stop  stop  | - stop  - | owed | goes
        reArming reArmOwed countdown       | again again again | - again - | owed | goes
        reArming reArmOwed                 | again again again | - again - | owed | goes
        reArming countdown                 | again again again | - again - | owed | goes
        reArming                           | again again again | - again - | owed | goes
        reArmOwed countdown                | -     -     -     | - -     - | owed | stays
        reArmOwed                          | -     -     -     | - -     - | owed | stays
        countdown                          | quiet quiet quiet | quiet quiet quiet | none | goes
        none                               | -     -     -     | - -     - | none | stays
        """

    /// What happened to the iPhone between the stop and the launch.
    enum Between: String, CaseIterable {
        case nothing = "as it was", restart = "started up again", unknown = "not known"

        /// The record's cause.
        var cause: InterruptionCause? {
            switch self {
            case .nothing: .terminated
            case .restart: .rebooted
            case .unknown: nil
            }
        }
    }

    struct Row {
        let marks: Set<Item290Mark>
        let leftScreen: Bool
        let between: Between
        let record: String
        let owed: Bool
        let departureGoes: Bool

        var name: String {
            let left = marks.isEmpty ? "no mark" : marks.map { "\($0)" }.sorted().joined(separator: ", ")
            return "\(left); \(leftScreen ? "off the screen" : "on screen"); the iPhone \(between.rawValue)"
        }

        /// The row in the words of what is found.
        var says: String {
            let cause = " (" + Item290Found.words(for: between.cause) + ")"
            let words = ["stop": "a stop of its session" + cause, "again": "a stop of no session" + cause,
                         "quiet": "arming did not complete", "-": "no record"][record] ?? "an unknown word in the table"
            return words + (owed ? ", re-arm owed" : "")
        }
    }

    static let rows: [Row] = table.split(separator: "\n").flatMap { line -> [Row] in
        let parts = line.split(separator: "|").map { $0.split(separator: " ").map(String.init) }
        guard parts.count == 5, parts[1].count == 3, parts[2].count == 3 else { return [] }
        let marks = Set(Item290Mark.allCases.filter { parts[0].contains("\($0)") })
        let owed = parts[3] == ["owed"], goes = parts[4] == ["goes"]
        return [false, true].flatMap { left in
            zip(Between.allCases, parts[left ? 2 : 1]).map { between, record in
                Row(marks: marks, leftScreen: left, between: between, record: record, owed: owed, departureGoes: goes)
            }
        }
    }
}

// MARK: - The watcher of writes

/// Sees every change of the ten settings and every line of the journal as it is written, and keeps what a stop just then would
/// leave. iOS tells of a change of the settings inside the call that makes it (`testTheWatcherSeesEachWriteAsItIsMade`), and the
/// store of a line once it is synced. A write seen late would join the next one's name, and fail the test's list of writes.
@MainActor
final class Item290Writes {
    private(set) var stops: [Item290Stop] = []
    private let folder: URL
    private let store: EventStore
    private var marks: [Item290Mark: NSObject]
    private var known: Set<UUID>
    private var token: NSObjectProtocol?
    private let file: LiveSessionFile?

    /// Given the armed session's `file`, its writes are among them.
    init(of store: EventStore, in folder: URL, file: LiveSessionFile? = nil) {
        self.file = file
        self.store = store
        self.folder = folder
        let start = Item290Stop.now(after: "the start", in: folder)
        marks = start.marks
        known = Set(start.records.map(\.id))
        store.journalSyncObserverForTesting = { [weak self] in self?.look() }
        file?.changedForTesting = { [weak self] what in self?.look(also: what) }
        token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                       queue: nil) { [weak self] _ in
            guard Thread.isMainThread else { return }   // another part of iOS, on a thread of its own: none of the ten
            MainActor.assumeIsolated {
                guard let self else { return }
                self.look()
            }
        }
    }

    /// Watches no longer.
    func finish() {
        store.journalSyncObserverForTesting = nil
        file?.changedForTesting = nil
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }

    private func look(also change: String? = nil) {
        let now = Item290Stop.now(after: "", in: folder)
        let written = now.records.filter { !known.contains($0.id) }
        var what = written.map { "wrote " + Self.name($0) }
        for mark in Item290Mark.allCases where !mark.isTheSame(marks[mark], now.marks[mark]) {
            what.append((now.marks[mark] == nil ? "removed " : "saved ") + "\(mark)")
        }
        if let change { what.append(change) }
        guard !what.isEmpty else { return }
        marks = now.marks
        known.formUnion(written.map(\.id))
        stops.append(Item290Stop(after: what.joined(separator: " with "), marks: now.marks, journal: now.journal, log: now.log, files: now.files, seen: now.seen))
    }

    private static func name(_ record: Event) -> String {
        if let kind = record.stateChange { return kind.hasPrefix("resumed.") ? "resumed" : kind }
        guard record.interrupted == true else { return "an incident" }
        return Item290Found.isADeparture(record) ? "a departure" : "a stop"
    }
}

// MARK: - A tripwire that latches

/// A tripwire that hears one movement and then nothing until it is freed, as Motion is, and counts how often its resting place
/// was taken anew.
@MainActor
final class Item290LatchingMonitor: SensorMonitor {
    let type: SensorType
    var isEnabled = true
    var sensitivity: Sensitivity = .medium
    var onTrip: ((SensorType) -> Void)?
    private(set) var latched = false
    private(set) var restingPlaces = 0
    /// How often it was told that Malinois is back on the screen, so that it compares with what was before.
    private(set) var returnsToldOf = 0
    /// Whether it runs. One that is put in once the phone is armed runs from the first.
    private var runs: Bool

    init(type: SensorType, needsStart: Bool = false) { (self.type, runs) = (type, !needsStart) }

    func start() { (runs, latched) = (true, false) }
    func stop() { (runs, latched) = (false, false) }
    func rearm() { latched = false }
    func rearmAndRebaseline() {
        restingPlaces += 1
        latched = false
    }

    func resumeAfterSuspension() { returnsToldOf += 1 }

    /// Someone moves the phone. Answers whether the tripwire heard it.
    func move() -> Bool {
        guard runs, isEnabled, !latched else { return false }
        latched = true
        onTrip?(type)
        return true
    }
}
