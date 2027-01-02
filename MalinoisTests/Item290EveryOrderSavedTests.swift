//
//  Item290EveryOrderSavedTests.swift
//  MalinoisTests
//
//  Every order of an arm, its countdown, its departures, its end and a new start of Malinois, on the settings that they save for the next start
//  (`SavedSession`, ADR 0122), written in the engine's order. After each thing, and after each single write within it, the next start is
//  asked what it would find. Rules 7 to 11 of the armed phone:
//
//   7. From going live until "disarmed" is written, a start always finds that the phone was armed.
//   8. A saved mark goes only after what takes its place has been written. One goes earlier: at a return, the note of rule 11, since that departure
//      is over.
//   9. A re-arm that is owed stays owed until it begins, or an entry says that it was declined, or the PIN has ended it.
//  10. The owner's own countdown never arms the phone by itself after a stop.
//  11. The note "this departure is recorded" covers a stop during that departure and no other.
//
//  An armed session has a small file beside these settings (`LiveSessionFile`). Here it can't be written, as on a full iPhone, so the settings have to
//  do alone; the file has tests of its own, and the orders on a whole Malinois have it.
//
//  The entries are stand-ins here: that the engine writes them where this phone does, and a stop whose record waits for the event log, are held
//  by the engine's own tests.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290EveryOrderSavedTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisEveryOrderSaved")
        MainActor.assumeIsolated { EveryOrderWrites.now = EveryOrderWrites() }
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            EveryOrderWrites.now?.finish()
            EveryOrderWrites.now = nil
        }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// What a stop between two writes does today, though it should not.
    private let known = [EveryOrderSavedPhone.stopBesideTheReArmsEnd, EveryOrderSavedPhone.departureAndStop, EveryOrderSavedPhone.reArmsStopTwice,
                         EveryOrderSavedPhone.countdownsEndTwice, EveryOrderSavedPhone.noBeginning]

    func testEveryOrderOfWhatIsSaved() {
        var orders = EveryOrder<EveryOrderSavedPhone>("what is saved")
        orders.walk(from: [EveryOrderSavedPhone()], length: EveryOrderLength.of(6, night: 7))
        orders.holds(known: known, atLeast: 2_000)
    }

    func testEverySituationOfWhatIsSaved() {
        var orders = EveryOrder<EveryOrderSavedPhone>("what is saved")
        orders.visitEachSituation(from: [EveryOrderSavedPhone()])
        orders.holds(known: known, atLeast: 400)
        XCTAssertNil(EveryOrder<EveryOrderSavedPhone>.leavesSomethingOut(from: [EveryOrderSavedPhone()], length: 5), "what is remembered")
    }

    /// A control: each write is seen by itself, or a stop between two of them would never be asked about.
    func testEachWriteIsSeen() throws {
        let writes = try XCTUnwrap(EveryOrderWrites.now)
        writes.begin(with: [:])
        SavedSession().wentLive(brightness: 0.8, startUp: BootStamp(bootTime: 1_000, takenAt: 1_600))
        writes.entry()
        SavedSession().ended(withThePIN: true)
        XCTAssertEqual(writes.end().map { $0.marks.count }, [1, 2, 3, 3, 2, 1, 0], "three saved, the entry, three taken away")
    }
}

// MARK: - The writes

/// The settings an armed session saves, and each write of them as it is made.
@MainActor
final class EveryOrderWrites {
    typealias Marks = [SavedSession.Mark: NSObject]

    /// What a stop just after one write would leave: the settings, and whether the entry that belongs to the step is in the log by then, and the one on
    /// all of the armed session's times off the screen.
    struct Write {
        let marks: Marks
        let isTold: Bool, isSummedUp: Bool
    }

    static var now: EveryOrderWrites?

    private var writes: [Write] = []
    private var marks: Marks = [:]
    private var isTold = false, isSummedUp = false, watches = false
    private var token: NSObjectProtocol?

    init() {
        marks = Self.saved()
        token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            guard Thread.isMainThread else { return }   // another part of iOS, on a thread of its own
            MainActor.assumeIsolated { self?.look() }
        }
    }

    func finish() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }

    /// The settings are `marks`, and from here each write is noted.
    func begin(with its: Marks) {
        watches = false
        for mark in SavedSession.Mark.allCases where marks[mark] != its[mark] {
            if let value = its[mark] { UserDefaults.standard.set(value, forKey: mark.rawValue) } else { UserDefaults.standard.removeObject(forKey: mark.rawValue) }
        }
        (marks, writes, isTold, isSummedUp, watches) = (its, [], false, false, true)
    }

    /// The step's entry is in the event log.
    func entry() {
        isTold = true
        note()
    }

    /// The entry on all of the armed session's times off the screen is.
    func summary() {
        isSummedUp = true
        note()
    }

    private func note() { writes.append(Write(marks: marks, isTold: isTold, isSummedUp: isSummedUp)) }

    func end() -> [Write] {
        look()
        watches = false
        return writes
    }

    private func look() {
        guard watches else { return }
        let found = Self.saved()
        guard found != marks else { return }
        marks = found
        note()
    }

    static func saved() -> Marks {
        var found: Marks = [:]
        for mark in SavedSession.Mark.allCases { found[mark] = UserDefaults.standard.object(forKey: mark.rawValue) as? NSObject }
        return found
    }
}

// MARK: - The phone

/// A phone, as far as the settings go that an armed session leaves for the next start.
struct EveryOrderSavedPhone: EveryOrderPhone {
    enum Thing: String, CaseIterable {
        case theCountdownStarts = "the owner's countdown starts"
        case aReArmIsTried = "the automatic re-arm is tried"
        case itGoesLive = "the phone goes live"
        case malinoisLeaves = "Malinois leaves the screen"
        case malinoisLeavesUnrecorded = "Malinois leaves the screen without a record of its own"
        case malinoisIsBack = "Malinois is back on the screen"
        case isBackTooLate = "Malinois is back after the countdown's end and the phone stays disarmed"
        case theRightPIN = "the right PIN"
        case cancel = "Cancel"
        case tenMinutesPass = "ten minutes pass"
        case closedAndOpened = "Malinois is closed and opened again"
        case restartedAndOpened = "the iPhone restarts and Malinois is opened again"
    }

    enum Phase: Hashable { case disarmed, ownersCountdown, reArmsCountdown, live }

    static let stopBesideTheReArmsEnd = "Promises 6 and 7: stopped just after the PIN has ended a re-arm, a stop is told and a new re-arm comes"
    static let departureAndStop = "Promise 7: stopped just after the entry of a departure while armed, a stop is told beside it"
    static let reArmsStopTwice = "Promise 7: stopped just after the entry of a departure or of a stop in a re-arm's countdown, that stop is told, or told again"
    static let countdownsEndTwice = "Promise 7: stopped just after an entry on a countdown that came to nothing, it is told once more as stopped"
    static let noBeginning = "Promise 6: stopped just before \"Monitoring armed\", a stop of a session without a beginning"

    let start = "a disarmed phone"
    private var marks: EveryOrderWrites.Marks = [:]

    // What truly happened, held beside the settings.
    private var phase = Phase.disarmed
    private var isAway = false, departureIsRecorded = false
    /// The armed session was off the screen more than five times: from then on a departure has no record of its own.
    private var wasAwayOften = false
    private var isOwed = false
    private var session: UUID?
    private var lastTry: Double?
    private var startedUp = 1_000.0, now = 2_000.0

    private static let armingDelay = 60
    /// From here on a try is no part of a loop, however long ago it was.
    private static let longAgo = 200.0
    private var stamp: BootStamp { BootStamp(bootTime: startedUp, takenAt: now) }

    // MARK: What can follow what

    func canHappen(_ thing: Thing) -> Bool {
        switch thing {
        case .theCountdownStarts: return phase == .disarmed && !isAway
        case .aReArmIsTried: return phase == .disarmed && !isAway && isOwed
        case .itGoesLive: return (phase == .ownersCountdown || phase == .reArmsCountdown) && !isAway
        case .malinoisLeaves, .malinoisLeavesUnrecorded: return phase != .disarmed && !isAway
        case .malinoisIsBack: return isAway
        case .isBackTooLate: return isAway && phase == .ownersCountdown
        case .theRightPIN: return (phase == .live || phase == .reArmsCountdown) && !isAway
        case .cancel: return phase == .ownersCountdown && !isAway
        case .tenMinutesPass: return lastTry.map { now - $0 < Self.longAgo } ?? false || (phase == .live && !isAway && marks[.lastRan] == nil)
        case .closedAndOpened, .restartedAndOpened: return true
        }
    }

    // MARK: What it does

    mutating func happens(_ thing: Thing) -> [String] {
        guard let writes = EveryOrderWrites.now else { return ["The test has no watcher of the writes"] }
        let was = self, saved = SavedSession()
        saved.file.stepsForTesting = { _, _ in throw CancellationError() }
        var broken: [String] = []
        now += 40
        writes.begin(with: marks)
        switch thing {
        case .theCountdownStarts:
            saved.countdownBegan()
            phase = .ownersCountdown
        case .aReArmIsTried:
            tries(saved, writes, &broken)
        case .itGoesLive:   // `startWatching`: the marks, the name, then "Monitoring armed"
            let its = UUID()
            saved.wentLive(brightness: 0.8, startUp: stamp)
            saved.named(its)
            writes.entry()
            (phase, session) = (.live, its)
        case .malinoisLeaves, .malinoisLeavesUnrecorded:
            if phase == .live, thing == .malinoisLeavesUnrecorded { wasAwayOften = true }
            savesTheTimeOffScreen(saved, seconds: 400)
            isAway = true
            departureIsRecorded = thing == .malinoisLeaves
            if departureIsRecorded {
                writes.entry()
                saved.departureRecorded()
            }
        case .malinoisIsBack:
            savesTheTimeOffScreen(saved, seconds: 490)
            saved.backOnScreen()
            isAway = false
        case .isBackTooLate, .cancel:
            saved.backOnScreen()
            isAway = false
            writes.entry()
            saved.ended(withThePIN: false)
            phase = .disarmed
        case .theRightPIN:
            if wasAwayOften { writes.summary() }
            writes.entry()
            saved.ended(withThePIN: true)
            (phase, isOwed, session, lastTry, wasAwayOften) = (.disarmed, false, nil, nil, false)
        case .tenMinutesPass:
            now += 600
            if phase == .live, !isAway { saved.monitoringRan(at: Date(timeIntervalSince1970: now)) }
        case .closedAndOpened, .restartedAndOpened:
            starts(saved, writes, restarted: thing == .restartedAndOpened, &broken)
        }
        let made = writes.end()
        marks = made.last?.marks ?? marks
        stoppedAtEachWrite(was, thing, made, &broken)
        return broken
    }

    /// `aTimeOffScreenBegins` and `theTimeOffScreenEnds`: from the sixth on, before anything else is written of it.
    private func savesTheTimeOffScreen(_ saved: SavedSession, seconds: Double) {
        guard wasAwayOften, let session else { return }
        saved.timeOffScreen(is: .init(session: session.uuidString, times: 6, seconds: seconds))
    }

    /// `performRecoveryReArm`: the try is noted, and it is declined as the second within 90 seconds and the arming delay.
    private mutating func tries(_ saved: SavedSession, _ writes: EveryOrderWrites, _ broken: inout [String]) {
        let window = MonitoringEngine.crashLoopWindow(armingDelay: Self.armingDelay)
        let isTheSecond = lastTry.map { now - $0 < window } ?? false
        let isDeclined = MonitoringEngine.isCrashLoop(lastAttempt: saved.reArmTried(at: now), now: now, window: window)
        if isDeclined != isTheSecond { broken.append("Rule 9: a re-arm is \(isDeclined ? "declined though it is not" : "tried though it is") the second in a short time") }
        lastTry = now
        isOwed = false
        if isDeclined {
            writes.entry()
            saved.reArmDeclined()
            lastTry = nil
        } else {
            saved.reArmBegan(startUp: stamp)
            saved.countdownBegan()
            phase = .reArmsCountdown
        }
    }

    /// `recoverInterruptedSessionIfNeeded`: read, the record, the entry on the times off the screen, the re-arm owed, and then the marks go.
    private mutating func starts(_ saved: SavedSession, _ writes: EveryOrderWrites, restarted: Bool, _ broken: inout [String]) {
        if restarted { startedUp = now }
        now += 5
        let found = EveryOrderFound.found(saved, startUp: stamp, .init()), outcome = found.outcome
        if outcome.record != nil { writes.entry() }
        if found.timeOffScreen != nil { writes.summary() }
        if outcome.reArmOwed, !found.reArmOwed { saved.reArmIsOwed() }
        saved.startHasRead(outcome)
        saved.backOnScreen()   // on the screen again
        if let left = found.timeOffScreen { saved.timeOffScreenIsTold(of: left.session) }   // once its entry is on disk

        let mustArm = phase == .live || phase == .reArmsCountdown || isOwed
        let departureTells = isAway && departureIsRecorded && !restarted
        if phase == .live {
            if found.armed == nil { broken.append("Rule 7: a start does not find that the phone was armed") }
            else if found.session != session?.uuidString { broken.append("Rule 7: a start finds another armed session than the one that was live") }
        } else if found.armed != nil { broken.append("Promise 7: a start finds an armed phone that was none") }
        if wasAwayOften, found.timeOffScreen?.session != session?.uuidString { broken.append("Promise 1: a start finds nothing on more than five absences") }
        if !wasAwayOften, found.timeOffScreen != nil { broken.append("Promise 7: a start finds more than five absences where there were none") }
        if mustArm, !outcome.reArmOwed { broken.append("Rule 9: a re-arm that is owed is lost at a start") }
        if !mustArm, outcome.reArmOwed {
            broken.append(phase == .ownersCountdown ? "Rule 10: the owner's countdown arms the phone by itself" : "Promise 7: a re-arm of nothing")
        }
        let expected: SavedSession.OwedRecord? = switch phase {
        case .live: departureTells ? nil : .stop
        case .reArmsCountdown: departureTells ? nil : .reArmStopped
        case .ownersCountdown: isOwed ? nil : .armingInterrupted   // where a re-arm is owed, that goes on
        case .disarmed: nil
        }
        if outcome.record != expected {
            if expected != nil, outcome.record == nil {
                broken.append(found.leftScreen ? "Rule 11: a departure's note covers a stop that it does not know of" : "Promise 2: a stop is not told")
            } else { broken.append(departureTells ? "Rule 11: a stop during a recorded departure is told a second time" : "Promise 7: a start tells of something that was not") }
        }
        (phase, isAway, isOwed, session, wasAwayOften) = (.disarmed, false, outcome.reArmOwed, nil, false)
    }

    // MARK: A stop at each write

    private func stoppedAtEachWrite(_ was: Self, _ thing: Thing, _ writes: [EveryOrderWrites.Write], _ broken: inout [String]) {
        var before = was.marks
        for write in writes {
            for mark in before.keys where write.marks[mark] == nil && !Self.mayGo(mark, thing, write) {
                broken.append("Rule 8: \"\(mark)\" goes before what takes its place is written")
            }
            before = write.marks
            let isAStart = thing == .closedAndOpened || thing == .restartedAndOpened, isTold = write.isTold && was.phase == .live
            let log = EveryOrderFound.Log(isDisarmed: isTold && thing == .theRightPIN, hasItsStop: isTold && isAStart)
            stopped(was, thing, write, EveryOrderFound.outcome(of: write.marks, startUp: stamp, log), &broken)
        }
    }

    /// Rule 8: what must be there when a mark goes.
    private static func mayGo(_ mark: SavedSession.Mark, _ thing: Thing, _ write: EveryOrderWrites.Write) -> Bool {
        let marks = write.marks
        let isAStart = thing == .closedAndOpened || thing == .restartedAndOpened
        let isTheEnd = [.theRightPIN, .cancel, .isBackTooLate].contains(thing) && write.isTold
        switch mark {
        // At a start, what tells of the stop goes after the mark of the armed session or the re-arm that was stopped.
        case .startUp, .startUpRead, .lastRan: return isTheEnd || (isAStart && marks[.armed] == nil && marks[.reArming] == nil)
        case .leftScreen: return !isAStart || (marks[.armed] == nil && marks[.reArming] == nil)
        case .armed: return isTheEnd || (isAStart && marks[.reArmOwed] != nil)
        case .session: return marks[.armed] == nil
        case .reArming: return isTheEnd || marks[.armed] != nil || marks[.reArmOwed] != nil
        case .countdown: return isTheEnd || marks[.armed] != nil || marks[.reArmOwed] != nil || (isAStart && write.isTold)
        case .reArmOwed: return marks[.reArming] != nil || (write.isTold && (thing == .theRightPIN || thing == .aReArmIsTried))
        case .lastReArm: return write.isTold && (thing == .theRightPIN || thing == .aReArmIsTried)
        case .stopsToRecord: return true
        case .timeOffScreen: return write.isSummedUp
        case .fileIsOver: return true   // there is no file here
        }
    }

    /// Malinois is stopped just after `write`: what the next start says and does of it.
    private func stopped(_ was: Self, _ thing: Thing, _ write: EveryOrderWrites.Write, _ outcome: SavedSession.Outcome, _ broken: inout [String]) {
        let isAStart = thing == .closedAndOpened || thing == .restartedAndOpened
        // The PIN has ended it, or its entry says that it was declined.
        let isOver = write.isTold && (thing == .theRightPIN || thing == .aReArmIsTried)
        let mustArm = (was.phase == .live || was.phase == .reArmsCountdown || was.isOwed) && !isOver
        if mustArm, !outcome.reArmOwed { broken.append("Rule 9: stopped in the middle, a re-arm that is owed is lost") }
        if was.phase == .live, !isOver, !isAStart, write.marks[.armed] == nil {
            broken.append("Rule 7: stopped in the middle, a start does not find that the phone was armed")
        }
        if !mustArm, !isOver, thing != .itGoesLive, outcome.reArmOwed { broken.append("Rule 10: stopped in the middle, the owner's countdown arms the phone by itself") }

        let hadBegun = was.phase != .disarmed
        let departureTells = was.isAway && was.departureIsRecorded
        if hadBegun, !write.isTold, outcome.record == nil, !(was.phase == .ownersCountdown && was.isOwed) {
            if !departureTells { broken.append("Promise 2: stopped in the middle, nothing is told") }
            else if thing == .restartedAndOpened { broken.append("Promise 2: a restart during a departure is not told") }
        }
        if thing == .itGoesLive, !write.isTold, write.marks[.armed] != nil { broken.append(Self.noBeginning) }
        if thing == .theRightPIN, write.isTold, outcome.reArmOwed {
            broken.append(was.phase == .live ? "Promises 6 and 7: a stop is told beside \"disarmed\"" : Self.stopBesideTheReArmsEnd)
        } else if outcome.record != nil, thing != .itGoesLive, thing != .aReArmIsTried, write.isTold || (thing == .closedAndOpened && departureTells) {
            // Which record can come beside which entry. A start asks the log whether the stop of an armed session is told, and takes a departure's note away last; the
            // countdown of a re-arm has no name to ask for.
            let known = switch (was.phase, outcome.record) {
            case (.live, .stop) where thing == .malinoisLeaves: Self.departureAndStop
            case (.reArmsCountdown, .reArmStopped) where write.isTold: Self.reArmsStopTwice
            case (.ownersCountdown, .armingInterrupted) where write.isTold: Self.countdownsEndTwice
            case (.reArmsCountdown, .armingInterrupted) where write.isTold && thing == .theRightPIN: Self.countdownsEndTwice
            default: "Promise 7: stopped in the middle, something is told a second time, or that never was"
            }
            broken.append(known)
        }
    }

    // MARK: What is remembered

    struct Remembered: Hashable {
        let phase: Phase
        let isAway: Bool, departureIsRecorded: Bool, wasAwayOften: Bool, isOwed: Bool
        let marks: Set<SavedSession.Mark>
        let startUpIsThisOne: Bool, savedTry: Double?, lastTry: Double?
    }

    var remembered: Remembered {
        func age(_ time: Double?) -> Double? { time.map { min(now - $0, Self.longAgo) } }
        return Remembered(phase: phase, isAway: isAway, departureIsRecorded: departureIsRecorded, wasAwayOften: wasAwayOften, isOwed: isOwed, marks: Set(marks.keys),
                          startUpIsThisOne: (marks[.startUp] as? NSNumber)?.doubleValue == startedUp,
                          savedTry: age((marks[.lastReArm] as? NSNumber)?.doubleValue), lastTry: age(lastTry))
    }
}

/// What a start would make of settings, asked once for each kind of them: only whether a mark is there, whether the iPhone has restarted since, and what the event log
/// says decide it.
@MainActor
enum EveryOrderFound {
    /// What the event log says of the armed session that the settings name. No other has begun since: here the settings are never older than the log.
    struct Log: Hashable {
        var isDisarmed = false, hasItsStop = false
    }

    private struct Kind: Hashable {
        let marks: Set<SavedSession.Mark>
        let startedUp: Double?
        let log: Log
    }

    /// Read as a start reads it, where there is no file.
    static func found(_ saved: SavedSession, startUp: BootStamp, _ log: Log) -> SavedSession.Found {
        saved.whatWasLeft(file: .nothing, renamed: .nothing, startUp: startUp, on: nil,
                          log: .init(isDisarmed: { _ in log.isDisarmed }, hasItsStop: { _ in log.hasItsStop }))
    }

    private static var known: [Kind: SavedSession.Outcome] = [:]

    static func outcome(of marks: EveryOrderWrites.Marks, startUp: BootStamp, _ log: Log) -> SavedSession.Outcome {
        let saved = (marks[.startUp] as? NSNumber)?.doubleValue
        let kind = Kind(marks: Set(marks.keys), startedUp: saved.map { startUp.bootTime - $0 }, log: log)
        if let outcome = known[kind] { return outcome }
        let held = EveryOrderWrites.saved()
        put(marks)
        let outcome = found(SavedSession(), startUp: startUp, log).outcome
        put(held)
        known[kind] = outcome
        return outcome
    }

    private static func put(_ marks: EveryOrderWrites.Marks) {
        for mark in SavedSession.Mark.allCases {
            if let value = marks[mark] { UserDefaults.standard.set(value, forKey: mark.rawValue) } else { UserDefaults.standard.removeObject(forKey: mark.rawValue) }
        }
    }
}
