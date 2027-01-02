//
//  Item290EveryOrderStartTests.swift
//  MalinoisTests
//
//  Every order of what a start of Malinois is made of (1.18): it is built, its own step comes a moment later, the iPhone is unlocked, Malinois comes on
//  the screen, or a push has started it and no screen comes. Before it a stop: with a re-arm owed already, of an armed session, of an automatic
//  re-arm's countdown, or of the owner's own. After each thing the test asks:
//
//  - An automatic re-arm that is owed begins once: never in the building, never without a screen, and at the latest as Malinois is on one. Or an entry
//    says that it was declined, as where another was tried a moment before.
//  - One that is not owed never begins.
//  - What was stopped is told once: by the first start that can read what was left, and by no other.
//

import Combine
import XCTest
@testable import Malinois

// MARK: - What was stopped

/// The stop that an order begins with.
struct EveryOrderLeft {
    let name: String
    let stop: Item290Stop
    /// The files beside the log, by name: above all the one that says which entries were read.
    let files: [String: Data]
    /// A re-arm is owed; and one was tried a moment before.
    var owed = true, tried = false
    /// Stops and unfinished countdowns that the log tells already, and those that the next start has to tell.
    var stopsTold = 0, stopsToTell = 0, countdownsToTell = 0

    /// Each comes from a whole phone that got there.
    @MainActor
    static func all() throws -> [EveryOrderLeft] {
        func left(_ name: String, in folder: URL, of store: EventStore) throws -> EveryOrderLeft {
            store.drainIOForTesting()
            let files = try EveryOrderRig.filesBesideTheLog(in: folder).map { ($0.lastPathComponent, try Data(contentsOf: $0)) }
            return EveryOrderLeft(name: name, stop: Item290Stop.now(after: name, in: folder), files: Dictionary(uniqueKeysWithValues: files))
        }
        func left(_ name: String, _ start: EveryOrderEngine.Start, _ truth: (inout EveryOrderLeft) -> Void) throws -> EveryOrderLeft {
            let phone = try EveryOrderEngine(start)
            defer { phone.putAway() }
            var its = try left(name, in: phone.folder, of: phone.store)
            truth(&its)
            return its
        }
        let armed = try left("a stop while armed", .watching) { $0.stopsToTell = 1 }
        // A push has started Malinois since, which told the stop and had no screen for the re-arm. Then it was stopped again.
        let pushed = try EveryOrderStart(armed)
        defer { pushed.putAway() }
        for thing in [EveryOrderStart.Thing.pushedAndUnlocked, .itsOwnStep] { try pushed.happens(thing) { XCTFail("on the way to a re-arm that is owed: \($0)") } }
        let (phone, folder) = try XCTUnwrap(pushed.its)
        var owed = try left("a stop with a re-arm owed", in: folder, of: phone.store)
        owed.stopsTold = 1
        return [owed, armed,
                try left("a stop while armed, off the screen", .watchingAway) { _ in },   // its departure tells of it
                try left("a stop in an automatic re-arm's countdown", .openedAgain) { ($0.tried, $0.stopsTold, $0.stopsToTell) = (true, 1, 1) },
                try left("a stop in the owner's countdown", .countdown) { ($0.owed, $0.countdownsToTell) = (false, 1) }]
    }
}

// MARK: - The phone

@MainActor
final class EveryOrderStart: EveryOrderWholePhone {
    enum Thing: String, CaseIterable {
        // iOS calls the iPhone locked while an app is being built, also where it isn't. The other two ways don't rely on that.
        case opened = "Malinois is opened"
        case openedAndUnlocked = "Malinois is opened, and iOS calls the iPhone unlocked at once"
        case pushed = "a push starts Malinois with no screen"
        case pushedAndUnlocked = "a push starts Malinois with no screen, and iOS calls the iPhone unlocked at once"
        case itsOwnStep = "the start's own step comes"
        case theUnlock = "the iPhone is unlocked"
        case onScreen = "Malinois is on the screen"
        case leaves = "Malinois leaves the screen"
        case theNextStep = "the next step comes"
        case theRightPIN = "the right PIN"

        static let ways = asIOSDoesIt + unlockedAtOnce, asIOSDoesIt = [Thing.opened, .pushed], unlockedAtOnce = [Thing.openedAndUnlocked, .pushedAndUnlocked]
        var isAStart: Bool { Self.ways.contains(self) }
        var isAPush: Bool { self == .pushed || self == .pushedAndUnlocked }
        var isUnlocked: Bool { self == .pushedAndUnlocked || self == .openedAndUnlocked }
    }

    /// What is so in truth, whatever Malinois makes of it.
    private struct Truth {
        var owed: Bool, tried: Bool
        var stopsTold: Int, stopsToTell: Int, countdownsTold = 0, countdownsToTell: Int
        /// In this run of Malinois: what was left could be read; the main loop had a turn; Malinois is in front, and its screen has said so.
        var isRead = false, hadATurn = false, isInFront = false, isOnScreen = false
        /// Re-arms that began, in every run.
        var began = 0
    }

    private let things: [Thing], mayStopAgain: Bool
    private var switches = EventStore.SwitchesForTesting()
    private var stop: Item290Stop
    private(set) var its: (phone: Item290ArmedPhone, folder: URL)?
    /// Where the files beside the log are, of the Malinois that was stopped.
    private var beside: URL
    private var truth: Truth
    private var isUnlocked = false
    private var listening: AnyCancellable?
    private var writes: EveryOrderStops?
    private var isWatched = false
    private(set) var stopsTried = 0

    /// Malinois does not run, and `left` is what its stop left. `ways`: how it can be started. `mayStopAgain`: also a second time, after another stop.
    init(_ left: EveryOrderLeft, _ ways: [Thing] = Thing.ways, mayStopAgain: Bool = false) throws {
        TestIsolation.setUp(folderPrefix: "EveryOrderStart")
        beside = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder").appendingPathComponent("left", isDirectory: true)
        try FileManager.default.createDirectory(at: beside, withIntermediateDirectories: true)
        for (name, data) in left.files { try data.write(to: beside.appendingPathComponent(name)) }
        self.mayStopAgain = mayStopAgain
        things = ways + Thing.allCases.filter { !$0.isAStart }
        stop = left.stop
        truth = Truth(owed: left.owed, tried: left.tried, stopsTold: left.stopsTold, stopsToTell: left.stopsToTell, countdownsToTell: left.countdownsToTell)
    }

    func putAway() {
        TestIsolation.dropThePendingSaves()
        listening = nil
        EveryOrderEngine.isWrittenNoMore(switches)
        EveryOrderRig.iOSSays(.background)   // a step that had no turn yet begins nothing now
        EveryOrderEngine.settle()
        TestIsolation.disarmTrackedEngines()
        EveryOrderEngine.settle()
        TestIsolation.tearDownFolderAndFlags()
        EveryOrderRig.iOSSays(.active)
    }

    var canHappen: [Thing] {
        guard let phase = its?.phone.engine.sessionPhase else { return things.filter(\.isAStart) }
        return things.filter {
            switch $0 {
            case .opened, .openedAndUnlocked, .pushed, .pushedAndUnlocked: mayStopAgain
            case .itsOwnStep: !truth.hadATurn
            case .theUnlock: !truth.isRead
            case .onScreen: !truth.isOnScreen
            case .leaves: truth.isOnScreen
            case .theNextStep: [.countdown, .calibrating, .card].contains(phase)
            case .theRightPIN: truth.isOnScreen && phase != .disarmed
            }
        }
    }

    // MARK: A thing happens

    func isReported(_ note: (String) -> Void) {}

    func happens(_ thing: Thing, _ note: (String) -> Void) throws {
        let was = (truth: truth, log: its?.phone.store.events ?? stop.records)
        try perform(thing, note)
        letItRun()
        asked(thing, was.truth, was.log).forEach(note)
    }

    /// Once the main loop had its turn, what is ready runs after each thing. Before, it would bring the start's own step.
    private func letItRun() { if truth.hadATurn { EveryOrderEngine.settle() } }

    func happensStoppedAtEachWrite(_ thing: Thing, _ note: (String) -> Void) throws {
        let was = (truth: truth, log: its?.phone.store.events ?? stop.records)
        isWatched = true
        if !thing.isAStart, let its {
            writes = EveryOrderStops(of: its.phone.store, switches, in: its.folder)
            writes?.hears(its.phone.engine.saved.file)
        }
        try perform(thing, note)
        isWatched = false
        guard let writes, let its else { return XCTFail("nobody watches the writes") }
        let itself = writes.stops + [Item290Stop.now(after: "it is through", in: its.folder)]
        writes.letTheLogBeSaved()
        letItRun()
        writes.letTheLogBeSaved()
        writes.finish()
        self.writes = nil
        let declined = asked(thing, was.truth, was.log, note)
        for stop in itself + writes.stops.dropFirst(itself.count - 1) {
            stopsTried += 1
            let found = try Item290ArmedRig.openedAgain(after: stop)
            for what in afterAStop(stop, found, during: thing, was.truth, was.log, declined) {
                note(what + (what == EveryOrderKnown.toldASecondWay ? "" : " [after: \(stop.after)]"))
            }
        }
    }

    private func perform(_ thing: Thing, _ note: (String) -> Void) throws {
        if thing.isAStart { return try starts(thing, note) }
        guard let engine = its?.phone.engine else { return }
        switch thing {
        case .itsOwnStep:
            truth.hadATurn = true
            EveryOrderEngine.settle()
        case .theUnlock:   // called as its notice calls it, which would bring a turn of the main loop
            (isUnlocked, truth.isRead) = (true, true)
            engine.runDeferredRecovery(appIsActive: false)
        case .onScreen:
            EveryOrderRig.iOSSays(.active)
            (isUnlocked, truth.isRead, truth.isInFront, truth.isOnScreen) = (true, true, true, true)
            engine.handleScenePhase(true)
        case .leaves:
            EveryOrderRig.iOSSays(.background)
            (truth.isInFront, truth.isOnScreen) = (false, false)
            engine.handleScenePhase(false)
            engine.handleEnteredBackground()
        case .theNextStep:
            switch engine.armedSession.stage {
            case .arming(_, .countdown(let end, _)):
                let passed = max(end, engine.lapseNow) - ContinuousClock.now   // the countdown takes its time
                engine.lapseClockForTesting = { ContinuousClock.now + passed }
                engine.armingFlow.startCalibration(after: end)
            case .arming(_, .calibrating(let run)): engine.armingFlow.finishCalibrationAndArm(run: run)
            default: engine.goCovert()
            }
        default:
            engine.noteDisarmCandidate()
            engine.beginDisarmEntry()
            engine.disarm()
        }
    }

    private func starts(_ thing: Thing, _ note: (String) -> Void) throws {
        listening = nil
        if let its {
            isStopped(its.phone.engine)
            (stop, beside) = (Item290Stop.now(after: "", in: its.folder), its.folder)
            // The stopped one lives on in this process: it is made quiet.
            EveryOrderEngine.isWrittenNoMore(switches)
            EveryOrderRig.iOSSays(.background)
            EveryOrderEngine.settle()
            its.phone.engine.disarm()
            EveryOrderEngine.settle()
            switches = EventStore.SwitchesForTesting()
        }
        (truth.hadATurn, truth.isOnScreen, truth.isInFront, truth.isRead) = (false, false, !thing.isAPush, thing.isUnlocked)
        isUnlocked = thing.isUnlocked
        EveryOrderRig.iOSSays(thing.isAPush ? .background : .inactive)
        let built = try EveryOrderRig.builtAgain(after: stop, beside: beside, switches, unlocked: { [weak self] in self?.isUnlocked ?? true }, readied: { store, folder in
            if isWatched { writes = EveryOrderStops(of: store, switches, in: folder) }
        })
        its = built
        writes?.hears(built.phone.engine.saved.file)
        let engine = built.phone.engine, marks = Item290Mark.saved()
        if engine.sessionPhase != .disarmed { note("An automatic re-arm begins while Malinois is still being built") }
        if stop.marks[.reArmOwed] != nil, marks[.reArmOwed] == nil { note("Malinois is still being built, and a re-arm is no longer owed") }
        if marks[.lastReArm] != stop.marks[.lastReArm] { note("Malinois is still being built, and a re-arm was tried") }
        listening = engine.armedSessionToldForTesting.sink { [weak self] session in
            if session.phase == .guidedAccessCheck, session.terms?.origin == .automaticReArm { self?.truth.began += 1 }
        }
    }

    /// Malinois is stopped where it is: what the next start has to tell, and whether it owes a re-arm.
    private func isStopped(_ engine: MonitoringEngine) {
        guard engine.sessionPhase != .disarmed else { return }
        truth.owed = true   // armed, or on the way there by a re-arm: nobody else arms in these orders
        if truth.isInFront { truth.stopsToTell += 1 }   // off the screen the departure tells of it
    }

    // MARK: What is asked

    @discardableResult
    private func asked(_ thing: Thing, _ was: Truth, _ log: [Event], _ note: (String) -> Void) -> Bool {
        let broken = asked(thing, was, log)
        broken.forEach(note)
        return its.map { Self.count("reArmSkipped", $0.phone.store.events) > Self.count("reArmSkipped", log) } ?? false
    }

    private func asked(_ thing: Thing, _ was: Truth, _ log: [Event]) -> [String] {
        guard let (phone, _) = its else { return [] }
        let now = phone.store.events, began = truth.began - was.began, declined = Self.count("reArmSkipped", now) - Self.count("reArmSkipped", log)
        var broken: [String] = []
        // The re-arm.
        if began > 0 {
            if !truth.isInFront { broken.append("An automatic re-arm begins without a screen") }
            if !truth.isRead { broken.append("An automatic re-arm begins before Malinois has looked at what was left") }
        }
        if began + declined > 1 { broken.append("One re-arm was owed, and it begins twice") }
        if began + declined > 0, !truth.owed { broken.append("An automatic re-arm begins that is not owed, or no longer") }
        if declined > 0, !truth.tried { broken.append("An owed re-arm is declined, and none was tried before it") }
        if truth.owed, truth.isOnScreen, began + declined == 0 { broken.append("Malinois is on the screen, and an owed re-arm neither begins nor is declined in the log") }
        if began + declined > 0 { truth.owed = false }
        if began > 0 { truth.tried = true }
        // What was stopped.
        if truth.isRead {
            truth.stopsTold += truth.stopsToTell
            truth.countdownsTold += truth.countdownsToTell
            (truth.stopsToTell, truth.countdownsToTell) = (0, 0)
        }
        let stops = now.filter(EveryOrderPromises.isAStop).count, countdowns = Self.count("armingInterrupted", now)
        if stops != truth.stopsTold { broken.append(stops < truth.stopsTold ? "Promise 2: a stop is not told" : "Promise 7: a stop is told twice, or was none") }
        if countdowns < truth.countdownsTold { broken.append("Promise 5: a countdown that was stopped is not told") }
        if countdowns > truth.countdownsTold { broken.append("Promise 7: a stopped countdown is told twice, or was none") }
        if !Set(log.map(\.id)).isSubset(of: now.map(\.id)) { broken.append("Promises 1 to 3: an entry is gone from the log") }
        // Home.
        if truth.isOnScreen, phone.engine.sessionPhase == .disarmed, truth.stopsTold + truth.countdownsTold > 0 {
            var moment = EveryOrderMoment(log: now)
            moment.home = HomeAfterDisarm(of: phone.store, reArmNotice: phone.engine.reArmSkipped).lines
            if moment.homeIsCalm { broken.append("Promise 8: Home sounds calm though something happened") }
        }
        return broken
    }

    /// Malinois is stopped just after one write of `thing`, and opened again.
    private func afterAStop(_ stop: Item290Stop, _ found: Item290Found, during thing: Thing, _ was: Truth, _ log: [Event], _ declined: Bool) -> [String] {
        var broken = EveryOrderAfterAStop.isAllThere(stop, found) ? [] : ["Promises 1 to 3: what was on the storage at a stop is not in the log after it"]
        // Armed, on the way there, or owed: only the PIN or an entry ends that.
        let protects = was.owed || truth.owed || truth.began > was.began || its?.phone.engine.sessionPhase != .disarmed
        let isOver = thing == .theRightPIN || (declined && Self.count("reArmSkipped", found.events) > 0)
        if protects, !isOver, found.marks[.reArmOwed] == nil { broken.append("A stop takes away a re-arm that is owed") }
        let stops = found.events.filter(EveryOrderPromises.isAStop).count, countdowns = Self.count("armingInterrupted", found.events)
        if stops < truth.stopsTold + truth.stopsToTell { broken.append("Promise 2: a stop is not told") }
        if countdowns < truth.countdownsTold + truth.countdownsToTell { broken.append("Promise 5: a countdown that was stopped is not told") }
        if countdowns > truth.countdownsTold + truth.countdownsToTell {
            // In the instant after an entry on that countdown, and nowhere else: this start's own, or "cancelled", which the right PIN writes as it ends a re-arm's
            // countdown. The PIN then takes the re-arm's mark away before the countdown's. Stopped between the two, the next start finds a countdown that nobody
            // ended, and tells of it. That order is right: a stop never takes the entry along, no re-arm comes after the PIN, and one thing is told in two ways.
            let isCancelled = thing == .theRightPIN && EveryOrderAfterAStop.counted(found.events) == EveryOrderAfterAStop.counted(log) + 2
            let isOnceMore = countdowns == truth.countdownsTold + 1 && (was.countdownsToTell > 0 || isCancelled)
            broken.append(isOnceMore ? EveryOrderKnown.toldASecondWay : "Promise 7: a stopped countdown is told \(countdowns) times")
        }
        for arm in found.events where arm.stateChange == "armed" && found.events.filter({ EveryOrderPromises.isAStop($0) && $0.armedSession == arm.id.uuidString }).count > 1 {
            broken.append("Promise 7: one stop of an armed session is told twice")
        }
        return broken
    }

    private static func count(_ kind: String, _ log: [Event]) -> Int { log.filter { $0.stateChange == kind }.count }
}

// MARK: - The orders

@MainActor
final class Item290EveryOrderStartTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try MainActor.assumeIsolated { try EveryOrderRig.answersForIOS() }
        if EveryOrderLength.isNight { executionTimeAllowance = 3_600 }   // the test tool allows five minutes
    }

    override func tearDown() {
        MainActor.assumeIsolated { IOSMethods.putBack() }
        super.tearDown()
    }

    private typealias Thing = EveryOrderStart.Thing

    /// Each walk: which ways to be started, and how many things with that.
    private func holds(_ walks: [(ways: [Thing], length: Int)], mayStopAgain: Bool = false, stoppedAtEachWrite: Bool = false, atLeast: Int) throws {
        var orders = EveryOrderOfWholePhones<EveryOrderStart>()
        for left in try EveryOrderLeft.all() {
            for (ways, length) in walks {
                try orders.walk(from: left.name, length: length, stoppedAtEachWrite: stoppedAtEachWrite) { try EveryOrderStart(left, ways, mayStopAgain: mayStopAgain) }
            }
        }
        let known = stoppedAtEachWrite ? [EveryOrderKnown.toldASecondWay] : []
        orders.holds(known: known, shown: known, atLeast: atLeast)
    }

    /// One start, and every order of what comes after it. Where iOS calls the iPhone unlocked at once, there is one thing less to come.
    func testEveryOrderOfAStart() throws {
        try holds(EveryOrderLength.isNight ? [(Thing.ways, 7)] : [(Thing.asIOSDoesIt, 4), (Thing.unlockedAtOnce, 3)], atLeast: EveryOrderLength.of(200, night: 2_900))
    }

    /// Malinois is stopped again at any place, and started again.
    func testEveryOrderOfStartsAndStops() throws {
        try holds(EveryOrderLength.isNight ? [(Thing.ways, 4), (Thing.asIOSDoesIt, 5)] : [(Thing.unlockedAtOnce, 3)], mayStopAgain: true,
                  atLeast: EveryOrderLength.of(160, night: 10_500))
    }

    /// The last thing, which may be the start itself, is stopped after each write that it makes.
    func testEveryOrderOfAStartWithAStopAtEachWrite() throws {
        try holds(EveryOrderLength.isNight ? (1...4).map { (Thing.ways, $0) } : [(Thing.ways, 1), (Thing.asIOSDoesIt, 2)], stoppedAtEachWrite: true,
                  atLeast: EveryOrderLength.of(50, night: 450))
    }
}
