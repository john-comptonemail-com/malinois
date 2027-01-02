//
//  Item290EveryOrderEngine.swift
//  MalinoisTests
//
//  A whole Malinois for the orders of events: the engine on a phone whose sensors, camera, network and clocks are stand-ins, its event log and
//  its saved settings on real storage. No timer of Malinois's own comes by itself; the test makes the call that it would make. So an order is the
//  same in every run and waits for nothing. After each thing the promises are asked (`Item290EveryOrderPromises`), and at an order's end
//  Malinois can be stopped after each single write (`Item290EveryOrderStops`).
//

import Synchronization
import UIKit
import XCTest
@testable import Malinois

// MARK: - The rig, in one place

@MainActor
enum EveryOrderRig {
    static let timing: EngineTiming = {
        var timing = EngineTiming.production   // no timer of Malinois's own comes: the test makes the call that it would make
        (timing.calibrationDuration, timing.calibrationReview, timing.alertDuration, timing.blackoutDebounce) = (3_000, 3_000, 3_000, 3_000)
        (timing.autoExposureSettle, timing.reconfigureSettle, timing.flashSettle) = (0, 0, 0)
        (timing.cameraStandbyDelay, timing.refractorySweepInterval, timing.disarmEntryTimeout, timing.disarmEntryCeiling) = (3_000, 3_000, 3_000, 3_000)
        return timing
    }()

    /// A phone on `store`. Its start's own step waits for the main loop's next turn, as in the app.
    static func phone(_ store: EventStore, settings: AppSettings? = nil, unlocked: @escaping @MainActor () -> Bool = { true }) -> Item290ArmedPhone {
        Item290ArmedRig.phone(timing: timing, store: store, settings: settings, {
            guard settings == nil else { return }
            ($0.gracePeriodSeconds, $0.responseMode, $0.enabledSensors) = (60, .alert, [.touch, .motion, .camera])
            ($0.captureMode, $0.cameraPosition, $0.cameraReadiness, $0.illumination, $0.cloudBackup) = (.photo, .front, .batterySaver, .off, false)
        }, unlocked: unlocked)
    }

    // MARK: Where iOS says that Malinois is

    private static let state = Mutex(UIApplication.State.active.rawValue)

    /// What iOS answers when it is asked, whatever it has reported: a start's own step asks it, since a push can start Malinois with no screen.
    static func iOSSays(_ now: UIApplication.State) { state.withLock { $0 = now.rawValue } }

    /// From here iOS answers so, until `IOSMethods.putBack()`.
    static func answersForIOS() throws {
        iOSSays(.active)
        let answer: @convention(block) (UIApplication) -> Int = { _ in state.withLock { $0 } }
        try IOSMethods.exchange("applicationState", of: UIApplication.self, for: imp_implementationWithBlock(answer), by: "EveryOrderRig")
    }

    // MARK: Opened again

    static func filesBesideTheLog(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != Item290Stop.logName }
    }

    /// What Malinois keeps in the iPhone's settings beside an armed session's: Home's notices, and the runs of cancelled and of stopped countdowns.
    static func keptBesideTheMarks() -> [String: Any] {
        let marks = Set(Item290Mark.allCases.map(\.rawValue))
        return UserDefaults.standard.dictionaryRepresentation().filter { $0.key.hasPrefix("com.malinois.") && !marks.contains($0.key) }
    }

    /// Malinois built again on what was on the storage, with the files beside the log: above all the one that says which entries were read. Only built:
    /// neither its own step nor a screen has come. `kept`: what was in the settings beside the marks. `readied`: once the log is there, and before the
    /// engine.
    static func builtAgain(after stop: Item290Stop, beside old: URL, settings: AppSettings? = nil, kept: [String: Any] = [:], _ switches: EventStore.SwitchesForTesting,
                           unlocked: @escaping @MainActor () -> Bool, readied: (EventStore, URL) -> Void = { _, _ in }) throws -> (phone: Item290ArmedPhone, folder: URL) {
        let own = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder"), files = FileManager.default
        let folder = own.appendingPathComponent("again-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in try filesBesideTheLog(in: old) { try files.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent)) }
        try (stop.journal ?? Data()).write(to: folder.appendingPathComponent(Item290Stop.journalName))
        try stop.log?.write(to: folder.appendingPathComponent(Item290Stop.logName))
        TestIsolation.clearRecoveryFlags()
        Item290Mark.put(stop.marks)
        for (key, value) in kept { UserDefaults.standard.set(value, forKey: key) }
        try stop.putFiles(in: folder)
        EventStore.rootOverrideForTesting = folder
        defer { EventStore.rootOverrideForTesting = own }
        let store = EventStore(switchesForTesting: switches)
        readied(store, folder)
        return (phone(store, settings: settings, unlocked: unlocked), folder)
    }
}

// MARK: - The walk

/// A phone that can't be copied, so each order is gone through from its beginning.
@MainActor
protocol EveryOrderWholePhone: AnyObject {
    associatedtype Thing: Hashable, RawRepresentable where Thing.RawValue == String

    var canHappen: [Thing] { get }
    /// It happens, and `note` hears what that breaks.
    func happens(_ thing: Thing, _ note: (String) -> Void) throws
    /// The same as an order's last thing, and Malinois is stopped after each write that it makes.
    func happensStoppedAtEachWrite(_ thing: Thing, _ note: (String) -> Void) throws
    /// The order is over: what iOS still owes is reported.
    func isReported(_ note: (String) -> Void) throws
    /// How many such stops there were.
    var stopsTried: Int { get }
    func putAway()
}

/// Every order of one length, and what they broke.
@MainActor
struct EveryOrderOfWholePhones<Phone: EveryOrderWholePhone> {
    private(set) var broken: [String: (start: String, order: [Phone.Thing], times: Int)] = [:]
    private(set) var orders = 0, stops = 0

    mutating func walk(from start: String, length: Int, stoppedAtEachWrite: Bool, _ phone: () throws -> Phone) throws {
        let began = ContinuousClock.now, before = (orders: orders, stops: stops)
        var could: [[Phone.Thing]: [Phone.Thing]] = [:], done: Set<[Phone.Thing]> = [], ahead: [[Phone.Thing]] = [[]]
        while let head = ahead.popLast() {
            if head.count < length, let can = could[head] {
                ahead += can.reversed().map { head + [$0] }
                continue
            }
            if done.contains(head) { continue }
            // One order that begins like this, and what could have happened at each of its places.
            let order = try autoreleasepool { try run(head, start, length, stoppedAtEachWrite, phone) { could[$0] = $1 } }
            XCTAssertTrue(done.insert(order).inserted, "the same order twice, from \(start): \(words(order))")
            orders += 1
            if head.count < length { ahead.append(head) }
        }
        let seconds = (ContinuousClock.now - began) / .seconds(1)
        print("EVERY ORDER, the engine, from \(start): \(orders - before.orders) orders of \(length), \(stops - before.stops) stops at a write, \(String(format: "%.1f", seconds)) s")
        for (what, it) in broken.sorted(by: { $0.key < $1.key }) where it.start == start { print("   \(what): \(it.times) times, the shortest: \(words(it.order))") }
    }

    /// One order, which begins with `head` and goes on with the first thing that can happen.
    private mutating func run(_ head: [Phone.Thing], _ start: String, _ length: Int, _ stoppedAtEachWrite: Bool, _ make: () throws -> Phone,
                              _ could: ([Phone.Thing], [Phone.Thing]) -> Void) throws -> [Phone.Thing] {
        let phone = try make()
        defer { phone.putAway() }
        var order: [Phone.Thing] = [], heard: [String] = []
        for place in 0..<length {
            let can = phone.canHappen
            if place < head.count, !can.contains(head[place]) { XCTFail("The same order went another way: \(words(Array(head[...place]))), from \(start)") }
            could(order, can)
            order.append(place < head.count ? head[place] : try XCTUnwrap(can.first, "nothing can happen"))
            if stoppedAtEachWrite, place == length - 1 { try phone.happensStoppedAtEachWrite(order[place]) { heard.append($0) } }
            else { try phone.happens(order[place]) { heard.append($0) } }
            for what in heard { note(what, start, order) }
            heard = []
        }
        try phone.isReported { heard.append($0) }
        for what in heard { note(what, start, order) }
        stops += phone.stopsTried
        return order
    }

    private mutating func note(_ what: String, _ start: String, _ order: [Phone.Thing]) {
        guard let old = broken[what] else { return broken[what] = (start, order, 1) }
        broken[what] = old.order.count <= order.count ? (old.start, old.order, old.times + 1) : (start, order, old.times + 1)
    }

    private func words(_ order: [Phone.Thing]) -> String { order.map(\.rawValue).joined(separator: "; ") }

    /// Fails for each thing that an order breaks and that is not `known`, and for each of `shown` that no order runs into any more: its line goes.
    /// `atLeast`: how many orders there must have been, so that a walk that has become short does not pass; `stopsAtLeast`: the same of the stops at a write.
    func holds(known: [String] = [], shown: [String] = [], atLeast: Int, stopsAtLeast: Int = 0, file: StaticString = #filePath, line: UInt = #line) {
        if let what = EveryOrderLength.notUnderstood { XCTFail(what, file: file, line: line) }
        for (what, it) in broken.sorted(by: { ($0.value.order.count, $0.key) < ($1.value.order.count, $1.key) }) where !known.contains(what) {
            XCTFail("\(what). Seen \(it.times) times. The shortest order, from \(it.start): \(words(it.order))", file: file, line: line)
        }
        for what in shown where broken[what] == nil {
            XCTFail("It holds now, so its line goes from the list of what is known not to hold: \(what)", file: file, line: line)
        }
        XCTAssertGreaterThanOrEqual(orders, atLeast, "the walk is shorter than it was", file: file, line: line)
        XCTAssertGreaterThanOrEqual(stops, stopsAtLeast, "there are fewer stops at a write than there were", file: file, line: line)
    }
}

// MARK: - One phone

@MainActor
final class EveryOrderEngine: EveryOrderWholePhone {
    enum Start: String, CaseIterable {
        case disarmed = "a disarmed phone", firstScreen = "the first arming screen", countdown = "the countdown", countdownAway = "the countdown, off the screen"
        case calibrating = "calibrating", card = "the Calibrated card", watching = "watching", watchingAway = "watching, off the screen"
        case answering = "answering a trip", atThePad = "the PIN pad open, and the hold for it left a touch", openedAgain = "opened again after a stop"
        case afterFiveAbsences = "armed, after five absences", awayTheSixthTime = "armed, off the screen for the sixth time", flood = "in a flood"
        case fullIPhone = "armed, and the iPhone is full", armedAnyway = "armed on a full iPhone, an earlier quiet night unread"
        case fullToTheLast = "armed, and the iPhone is full to the last: a file can have no other name either"
    }

    private(set) var phone: Item290ArmedPhone
    private(set) var folder: URL
    private(set) var truth = EveryOrderTruth()
    private var switches = EventStore.SwitchesForTesting()
    private var onScreen = true, online = true
    /// The clocks that no setting moves, ahead of the Mac's.
    private var ahead = 0.0
    /// What iOS has not reported yet. Its reports come in their order: this one before another of its kind and, if it is a departure, before Malinois's own next step
    /// (`comesFirst`), and after anything else. One that Malinois did not live to hear is gone with it.
    private var owed: EveryOrderThing?
    /// Where the phone is in truth, for what somebody can do on its screen: `onScreen` is what Malinois has heard.
    private var isInFront = true {
        didSet {
            EveryOrderRig.iOSSays(isInFront ? .active : .background)
            truth.isInFront = isInFront
        }
    }
    private let things: [EveryOrderThing]
    /// Motion as it is on a phone: it hears one movement, and the next only once the app has freed it.
    private var motion = Item290LatchingMonitor(type: .motion, needsStart: true)
    var engine: MonitoringEngine { phone.engine }
    var store: EventStore { phone.store }

    /// A phone that has come to `start`, where `things` can happen.
    init(_ start: Start = .disarmed, _ things: [EveryOrderThing] = EveryOrderThing.plain) throws {
        self.things = things
        EveryOrderRig.iOSSays(.active)   // whatever the order before this one left
        TestIsolation.setUp(folderPrefix: "EveryOrder")
        folder = try XCTUnwrap(EventStore.rootOverrideForTesting, "the test's folder")
        phone = EveryOrderRig.phone(EventStore(switchesForTesting: switches))
        engine.replaceMonitorForTesting(motion)
        setClocks()
        truth.arm = .disarmed
        Self.settle()   // the start's own step
        try reach(start)
    }

    private func setClocks() {
        phone.camera.holdStills = true
        engine.lapseClockForTesting = { [weak self] in ContinuousClock.now + .seconds(self?.ahead ?? 0) }
        engine.outageClockForTesting = { [weak self] in ProcessInfo.processInfo.systemUptime + (self?.ahead ?? 0) }
    }

    func putAway() {
        TestIsolation.dropThePendingSaves()
        Self.isWrittenNoMore(switches)
        phone.camera.releaseStills()
        Self.settle()
        TestIsolation.disarmTrackedEngines()
        Self.settle()
        TestIsolation.tearDownFolderAndFlags()
    }

    /// A Malinois whose order is over writes nothing more: it is disarmed only so that it is quiet, and each entry on the storage takes a hundredth of a second.
    static func isWrittenNoMore(_ switches: EventStore.SwitchesForTesting) { (switches.logSaveFails, switches.journalOpenFails) = (true, true) }

    /// Lets run what is ready, and waits for nothing.
    static func settle() { Item290ArmedRig.letRunWhatIsReady() }

    /// Goes on as soon as `condition` holds. So long because on a Mac with much else to do a photo had once not ended after three seconds.
    static func wait(_ most: Double = 30, until condition: () -> Bool) -> Bool {
        let end = ContinuousClock.now + .seconds(most)
        while !condition(), ContinuousClock.now < end { _ = CFRunLoopRunInMode(.defaultMode, 0.0005, true) }
        return condition()
    }

    var moment: EveryOrderMoment {
        var now = EveryOrderMoment(log: store.events, phase: engine.sessionPhase, onScreen: onScreen, isAReArm: engine.armWasAutoRecovered,
                                   session: engine.armedSession.watch?.id)
        // A calibration that was left waits as a countdown that was over in the moment of leaving.
        if case .arming(_, .countdown(let end, .some(let left))) = engine.armedSession.stage { now.calibrationWasLeft = end == left.instant }
        if now.phase == .disarmed { now.home = HomeAfterDisarm(of: store, reArmNotice: engine.reArmSkipped).lines }
        now.flood = engine.liveFloodAnchorID
        now.returnsToldOf = motion.returnsToldOf
        now.cameraIsTaken = phone.camera.isTakingAStill
        now.hasAnExtraPhoto = engine.cadenceCaptureBusy
        return now
    }

    // MARK: The situations

    private func reach(_ start: Start) throws {
        let arm: [EveryOrderThing] = [.armAndStart, .theNextStep, .theNextStep, .theNextStep]
        let way: [EveryOrderThing] = switch start {
        case .disarmed, .firstScreen: []
        case .countdown: Array(arm[..<1])
        case .countdownAway: [.armAndStart, .malinoisLeaves]
        case .calibrating: Array(arm[..<2])
        case .card: Array(arm[..<3])
        case .watching, .fullIPhone, .fullToTheLast, .flood, .atThePad: arm
        case .watchingAway: arm + [.malinoisLeaves]
        case .answering: arm + [.aTrip]
        case .openedAgain: arm + [.closedAndOpened]
        case .afterFiveAbsences, .awayTheSixthTime: arm + [.malinoisLeaves, .malinoisIsBack]
        case .armedAnyway: arm + [.theRightPIN]
        }
        for thing in way { try happens(thing) { XCTFail("on the way to \(start.rawValue): \($0)") } }
        switch start {
        case .firstScreen:
            engine.beginArming()
            truth.arm = .firstScreen
        case .atThePad:
            engine.noteDisarmCandidate()
            for thing in [EveryOrderThing.anotherTripwire, .thePhotoEnds] { try happens(thing) { XCTFail("on the way to the pad: \($0)") } }
            engine.beginDisarmEntry()
        case .afterFiveAbsences, .awayTheSixthTime:   // one was real, and four like it are noted, which is all that the next one goes by
            engine.tally.lapses = 5
            engine.tally.timeOffScreen += .seconds(4 * Self.anAbsence)
            truth.absences = 5
            truth.secondsAway += 4 * Self.anAbsence
            truth.secondsAwayAndBack = truth.secondsAway
            if start == .awayTheSixthTime { try happens(.malinoisLeaves) { XCTFail("on the way to the sixth absence: \($0)") } }
        case .flood:   // ten trips of the last minute are noted, and the next begins the flood
            engine.tripResponder.sensorTripTimes[.motion] = Array(repeating: engine.lapseNow, count: 10)
            engine.tripResponder.recentTriggerTimes = Array(repeating: engine.lapseNow, count: 10)
            for thing in [EveryOrderThing.aTrip, .thePhotoEnds] { try happens(thing) { XCTFail("on the way to a flood: \($0)") } }
            XCTAssertNotNil(engine.liveFloodAnchorID, "a flood - a control")
            engine.tripResponder.lastFloodPersist = engine.lapseNow   // its number has just been saved, and the next time is in two seconds
        case .fullIPhone: try fillsUp()
        case .fullToTheLast:
            truth.hasRefusedNewNames = true
            try fillsUp()
        case .armedAnyway:
            try fillsUp()
            engine.logStateChange("pinChanged")
            XCTAssertTrue(Self.wait { store.persistDegraded }, "the save fails - a control")
            engine.beginArming()
            engine.armingFlow.startCountdownTapped()
            XCTAssertTrue(engine.armingFlow.armAnywayAsked, "it asks - a control")
            engine.armingFlow.armAnyway()
            if engine.armingFlow.firstArmBriefing != nil { engine.armingFlow.acknowledgeFirstArmBriefing() }
            truth.arm = .countdown
            for thing in arm.dropFirst() { try happens(thing) { XCTFail("on the way to \(start.rawValue): \($0)") } }
        default: break
        }
        Self.settle()
    }

    private func fillsUp() throws {
        store.drainIOForTesting()
        try Item290ArmedRig.fillTheDisk(switches, in: folder)
        truth.isFull = true
        noRoomForAFile()
    }

    /// The armed session's own file can't be written on a full iPhone either. A new name for one that is there, and its end, may still go through; full to the last, an iPhone
    /// refuses them too.
    private func noRoomForAFile() {
        guard truth.isFull else { return }
        let refusesNames = truth.hasRefusedNewNames
        engine.saved.file.stepsForTesting = { _, step in if step == .write || (refusesNames && step == .move) { throw CocoaError(.fileWriteOutOfSpace) } }
    }

    /// There is room again, and what waits is saved: Malinois tries at its five-minute check and at each return.
    private func hasRoomAgain() {
        (truth.isFull, truth.seconds) = (false, nil)
        Item290ArmedRig.makeRoomForTheLog(switches)
        switches.journalOpenFails = false
        engine.saved.file.stepsForTesting = { _, _ in }
        store.tryAFailedSaveAgain()
        store.drainIOForTesting()   // it looks whether the last save failed
        Self.settle()
        store.drainIOForTesting()   // and saves
        // That it is saved reaches the store a step later, which on a Mac with much else to do isn't ready yet. Until then the armed session's file says that
        // entries may be missing.
        _ = Self.wait(10) { [store] in
            store.drainIOForTesting()
            return store.unsaved.ofThisRun.isEmpty
        }
    }

    // MARK: A thing happens

    /// It happens, what is ready runs, and the promises are asked: of what Malinois has heard.
    func happens(_ thing: EveryOrderThing, _ note: (String) -> Void) throws {
        if thing.itself == .malinoisLeaves || thing.itself == .malinoisIsBack { isInFront = thing.itself == .malinoisIsBack }
        if thing.isReportedLate {   // what was late before it is reported by now
            try isReported(note)
            theAbsencePasses(thing)
            return owed = thing.itself
        }
        if let late = owed, Self.comesFirst(late, before: thing) { try isReported(note) }
        if thing.isAStart { owed = nil }
        theAbsencePasses(thing)
        try asked(thing, note)
        try isReported(note)
    }

    /// Seconds, by the clocks that no setting moves.
    private static let anAbsence = 90

    /// An absence ends, whether or not Malinois has heard of it yet: it has been away for a minute and a half.
    private func theAbsencePasses(_ thing: EveryOrderThing) {
        guard thing.itself == .malinoisIsBack, truth.isLive else { return }
        ahead += Double(Self.anAbsence)
        truth.secondsAway += Self.anAbsence
    }

    /// Both tell of the network, or both of the screen. And since 1.18 a departure is heard of before a countdown or a calibration can end: iOS's notice comes to Malinois
    /// itself, ahead of its next timer (ADR 0149; `Item290OffScreenTests/testACalibrationThatEndsOffTheScreenArmsNothing`).
    private static func comesFirst(_ late: EveryOrderThing, before thing: EveryOrderThing) -> Bool {
        let screen: [EveryOrderThing] = [.malinoisLeaves, .malinoisIsBack]
        if late.itself == .malinoisLeaves, thing.itself == .theNextStep { return true }
        return late.itself == .theNetwork ? thing.itself == .theNetwork : screen.contains(late.itself) && screen.contains(thing.itself)
    }

    /// What iOS has not reported yet, reported now.
    func isReported(_ note: (String) -> Void) throws {
        guard let late = owed else { return }
        owed = nil
        try asked(late, note)
    }

    private func asked(_ thing: EveryOrderThing, _ note: (String) -> Void) throws {
        let was = moment, before = truth
        if thing == .thereIsRoom { hasRoomAgain() } else { try perform(thing) }
        homeIsAskedAtOnce(after: thing, was, before, note)
        Self.settle()
        noteThePhoto(was)
        promisesAreAsked(after: thing, was, before, note)
    }

    private func promisesAreAsked(after thing: EveryOrderThing, _ was: EveryOrderMoment, _ before: EveryOrderTruth, _ note: (String) -> Void) {
        EveryOrderPromises(thing, was: was, now: moment, before: before, truth: truth).broken.forEach(note)
        if thing == .aWrongPIN { truth.logAtTheLastWrongPIN = moment.ids }
    }

    /// Home stands there as the pad goes, before anything else has had its turn.
    private func homeIsAskedAtOnce(after thing: EveryOrderThing, _ was: EveryOrderMoment, _ before: EveryOrderTruth, _ note: (String) -> Void) {
        guard thing == .theRightPIN else { return }
        EveryOrderPromises(thing, was: was, now: moment, before: before, truth: truth).broken.filter { $0.hasPrefix("Promise 8") }.forEach(note)
    }

    /// What somebody at the phone can do now, or the phone itself.
    var canHappen: [EveryOrderThing] {
        var now = moment
        now.onScreen = isInFront
        return things.filter { EveryOrderFollows.canHappen($0, at: now, truth) }
    }

    /// The same, and Malinois stopped after each write that it makes: what the next start finds is asked too. Only at an order's end. Where a photo's end is
    /// waited for, or the iPhone is full, nothing can be held back, and the thing just happens.
    func happensStoppedAtEachWrite(_ thing: EveryOrderThing, _ note: (String) -> Void) throws {
        guard thing != .thePhotoEnds, !thing.isReportedLate, !truth.isFull else { return try happens(thing, note) }
        if let late = owed, Self.comesFirst(late, before: thing) { try isReported(note) }
        if thing.isAStart { owed = nil }
        if thing.itself == .malinoisLeaves || thing.itself == .malinoisIsBack { isInFront = thing.itself == .malinoisIsBack }
        theAbsencePasses(thing)
        let was = moment, before = truth
        watchesTheStart = thing.isAStart   // whose log is there only once it is built
        if !watchesTheStart { watchTheWrites() }
        try perform(thing)
        let its = Set(store.events.filter { !was.ids.contains($0.id) && EveryOrderPromises.isAnIncident($0) }.map(\.id))
        let writes = try XCTUnwrap(itsWrites, "its writes are watched")
        (watchesTheStart, itsWrites) = (false, nil)
        homeIsAskedAtOnce(after: thing, was, before, note)
        let itself = writes.stops + [Item290Stop.now(after: "it is through", in: folder)]
        writes.letTheLogBeSaved()
        Self.settle()
        writes.letTheLogBeSaved()
        writes.finish()
        noteThePhoto(was)
        let then = truth
        promisesAreAsked(after: thing, was, before, note)
        try isReported(note)
        for (place, stop) in (itself + writes.stops.dropFirst(itself.count - 1)).enumerated() {
            stopsTried += 1
            let found = try Item290ArmedRig.openedAgain(after: stop)
            EveryOrderAfterAStop(thing: thing, was: was, truth: then, stop: stop, found: found, isTheLast: place == itself.count - 1,
                                 absences: max(before.absences, then.absences), itsEvents: its).broken
                .forEach { note($0 + (EveryOrderKnown.inTheNight.contains($0) ? "" : " [after: \(stop.after)]")) }
        }
    }
    private(set) var stopsTried = 0
    private var watchesTheStart = false
    private var itsWrites: EveryOrderStops?

    private func watchTheWrites() {
        itsWrites = EveryOrderStops(of: store, switches, in: folder)
        itsWrites?.hears(engine.saved.file)
    }

    /// The photo that is being taken: an answer's, or a flood's next one, which has an event of its own while the phone goes on watching.
    private func noteThePhoto(_ was: EveryOrderMoment) {
        let new = store.events.first { !was.ids.contains($0.id) && EveryOrderPromises.isAnIncident($0) }
        let next = was.flood == nil || engine.sessionPhase != .watching ? nil
            : new.flatMap { $0.sustainedCount == 1 && $0.captureFailure == nil && $0.mediaFilename == nil ? $0 : nil }
        anExtraPhotoReachesTheCamera(was, itHasAnEvent: next != nil)
        let isAnAnswers = engine.sessionPhase == .responding && was.phase != .responding
        guard let event = isAnAnswers ? new : next else { return }
        truth.photo = .init(of: event.id)
    }

    /// A flood's next photo and an event's late one begin a moment before the stand-in camera has them. Nothing is asked before that; and one that has begun and never gets
    /// there is a fault of its own. The camera has it once it holds it: how many photos have begun says less, since the one before may be counted late.
    private func anExtraPhotoReachesTheCamera(_ was: EveryOrderMoment, itHasAnEvent: Bool) {
        _ = Self.wait(10) { !self.aLatePhotoIsDue }
        let camera = phone.camera, hasBegun = engine.cadenceCaptureBusy && !was.hasAnExtraPhoto
        _ = Self.wait(10) { [engine] in camera.isTakingAStill || !engine.cadenceCaptureBusy }
        guard !camera.isTakingAStill, hasBegun || itHasAnEvent || engine.cadenceCaptureBusy else { return }
        XCTFail("an extra photo has begun, and it never reaches the camera")
    }

    /// An event's late photo can be taken now, and Malinois has not begun it yet: that is a task of its own, which a busy Mac begins some time after the
    /// photo before it has ended. A trip that came in between would find the camera free or taken, as it happens.
    private var aLatePhotoIsDue: Bool {
        let responder = engine.tripResponder
        guard let late = responder.captureRetry, late.interruptionEnded, late.session == responder.armSession, engine.sessionPhase == .watching,
              !engine.capturePipeline.isBusy, !engine.cadenceCaptureBusy else { return false }
        if case .taken = responder.kept(.anExtraPhotoIsTaken(.late(from: late.camera))).picture { return true }
        return false
    }

    private func joinsThePhoto(_ sensor: SensorType) {
        if engine.sessionPhase == .responding { truth.photo?.trips.insert(sensor) }
    }

    /// The countdown has run out, and its timer asks for the calibration: off the screen too, where it is refused. There the clock goes back, since a return after the
    /// countdown's end is none of these orders' things.
    private func theCountdownRunsOut(at end: ContinuousClock.Instant) {
        let before = ahead
        ahead += max((end - engine.lapseNow) / .seconds(1), 0)
        engine.armingFlow.startCalibration(after: end)
        if !onScreen { ahead = before }
    }

    private func perform(_ thing: EveryOrderThing) throws {
        truth.seconds = nil
        switch thing.itself {
        case .armAndStart:
            if truth.arm == .disarmed { engine.beginArming() }
            engine.confirmGuidedAccessAndStartGrace()
            (truth.arm, truth.isAReArm) = (.countdown, false)
        case .theNextStep:
            switch engine.armedSession.stage {
            case .arming(_, .countdown(let end, _)):
                theCountdownRunsOut(at: end)
            case .arming(_, .calibrating(let run)):
                engine.armingFlow.finishCalibrationAndArm(run: run)
            default: engine.goCovert()
            }
            theNextStepComes()
        case .cancel:
            if truth.hasBegun, !truth.isAReArm { truth.unread.armsToNothing += 1 }
            if !truth.isAReArm { truth.arm = .disarmed }
            engine.cancelArming()
        case .theRightPIN:
            if truth.isLive {
                truth.unread.disarms += 1
                noAbsenceYet()
            } else { truth.unread.armsToNothing += 1 }
            truth.arm = .disarmed
            opensThePad()
            engine.disarm()
        case .aWrongPIN:
            truth.unread.wrongPINs += 1
            guard truth.isLive else { return engine.noteWrongPIN(on: .stopReArm) }
            joinsThePhoto(.touch)   // somebody typed it
            opensThePad()
            engine.noteWrongDisarmPIN()
        case .aTrip, .anotherTripwire: trips(thing == .aTrip ? .motion : .touch)
        case .thePhotoEnds: thePhotoEnds()   // it waits for the log's own queue, so nothing is held back
        case .malinoisLeaves, .malinoisIsBack: movesOnOrOffTheScreen(thing)
        case .theNetwork:
            online.toggle()
            let isOnline = online
            if !online, truth.isLive { truth.unread.others += 1 }
            reported(thing) { [engine] in
                engine.simulateConnectivityForTesting(online: isOnline)
                if !isOnline { engine.networkHasBeenGoneForLongForTesting() }
            }
        case .theClockIsSet:
            if truth.isLive { truth.unread.others += 1 }
            engine.clockWatch.clockMovedForTesting(by: 3_600)
            engine.clockWatch.check()
        case .aTripwireStops:
            (truth.tripwireOut, truth.unread.outages) = (.motion, truth.unread.outages + 1)
            engine.handleMotionStall(count: 1)
        case .itWatchesAgain:
            ahead += 45
            (truth.tripwireOut, truth.seconds) = (nil, 45)
            engine.handleMotionReadingsBack()
        case .closedAndOpened, .restarted: try starts(restarted: thing == .restarted)
        default: break
        }
    }

    /// The countdown's or the calibration's end, which only comes on the screen; or the card's.
    private func theNextStepComes() {
        if truth.arm == .countdown, onScreen { truth.arm = .calibrating }
        else if truth.arm == .calibrating {
            truth.arm = .live
            noAbsenceYet()
            truth.tripwireOut = nil
        }
    }

    private func trips(_ sensor: SensorType) {
        truth.unread.trips += 1
        let answers = engine.sessionPhase == .responding
        joinsThePhoto(sensor)
        // While a photo is taken a tripwire that has tripped is deaf: the trip is one that was on its way already.
        if sensor == .touch || (!motion.move() && answers) { engine.handleTrip(sensor) }
    }

    /// An armed session begins, or one is over.
    private func noAbsenceYet() { (truth.absences, truth.secondsAway, truth.secondsAwayAndBack) = (0, 0, 0) }

    private func opensThePad() {
        guard !engine.disarmEntryActive else { return }
        engine.noteDisarmCandidate()
        engine.beginDisarmEntry()
    }

    private func reported(_ thing: EveryOrderThing, _ report: @escaping () -> Void) {
        report()
        if thing != thing.itself { report() }
    }

    private func movesOnOrOffTheScreen(_ thing: EveryOrderThing) {
        if thing.itself == .malinoisLeaves {
            onScreen = false
            if truth.hasBegun { (truth.absences, truth.unread.absences) = (truth.absences + 1, truth.unread.absences + 1) }
            if truth.arm == .calibrating { truth.arm = .calibrationLeft }
            truth.hasLeftWhileFull = truth.isFull
            reported(thing) { [engine] in
                engine.handleScenePhase(false)
                engine.handleEnteredBackground()
            }
        } else {
            onScreen = true
            truth.hasLeftWhileFull = false
            if truth.isLive { (truth.seconds, truth.secondsAwayAndBack) = (Self.anAbsence, truth.secondsAway) }
            if truth.arm == .calibrationLeft {   // a re-arm calibrates again, and the owner's own arm comes to nothing
                truth.arm = truth.isAReArm ? .calibrating : .disarmed
                if !truth.isAReArm { truth.unread.armsToNothing += 1 }
            }
            reported(thing) { [engine] in engine.handleScenePhase(true) }
        }
    }

    /// This photo alone goes on, also where the camera gets it only now. A late one that Malinois begins as this one ends stays in the camera, as each that begins.
    private func thePhotoEnds() {
        let photo = truth.photo?.of
        phone.camera.letTheHeldStillsGoOn()
        let isThrough = Self.wait { [self] in
            let isOver = engine.sessionPhase != .responding
                && store.events.first { $0.id == photo }.map { $0.mediaFilename != nil || $0.captureFailure != nil } ?? true
            if !isOver { phone.camera.letTheHeldStillsGoOn() }
            return isOver
        }
        XCTAssertTrue(isThrough, "the photo ends - a control")
        truth.photo = nil
    }

    private func starts(restarted: Bool) throws {
        if truth.hasBegun { truth.unread.stops += 1 }
        // An event is on the storage at once, by its line in the journal. A tripwire's name that joined one is saved with the log, which has its time here: the night stops
        // Malinois before that too, after each single write.
        truth.saved = Set(Item290Stop.now(after: "", in: folder).records.map(\.id))
        XCTAssertTrue(truth.isFull || truth.saved.isSuperset(of: store.events.map(\.id)), "each event is on the storage at once")
        store.drainIOForTesting()
        var stop = Item290Stop.now(after: "", in: folder)
        let goesOn = truth.isLive || (truth.isAReArm && truth.hasBegun), declined = store.events.filter { $0.stateChange == "reArmSkipped" }.count
        let kept = EveryOrderRig.keptBesideTheMarks()
        if restarted { stop = try stop.withARestartSince() }
        // The stopped one lives on in this process: it is made quiet.
        Self.isWrittenNoMore(switches)
        phone.camera.releaseStills()
        engine.disarm()
        engine.simulateConnectivityForTesting(online: false)
        Self.settle()
        switches = EventStore.SwitchesForTesting()
        if truth.isFull { Self.isWrittenNoMore(switches) }
        let settings = phone.settings, isWatched = watchesTheStart
        (onScreen, isInFront) = (true, true)
        // What an earlier run left is looked at in the building, or, where the writes are watched, as Malinois comes on screen.
        (phone, folder) = try EveryOrderRig.builtAgain(after: stop, beside: folder, settings: settings, kept: kept, switches, unlocked: { !isWatched })
        motion = Item290LatchingMonitor(type: .motion, needsStart: true)
        engine.replaceMonitorForTesting(motion)
        setClocks()
        noRoomForAFile()
        noAbsenceYet()
        (truth.photo, truth.tripwireOut, truth.hasLeftWhileFull) = (nil, nil, false)
        if !online { engine.simulateConnectivityForTesting(online: false) }
        Self.settle()   // the start's own step, before the screen: the other orders of the two are `Item290EveryOrderStartTests`'
        if isWatched { watchTheWrites() }
        engine.handleScenePhase(true)
        // What goes on after a stop is a re-arm, unless the log says that it was declined.
        (truth.arm, truth.isAReArm) = (goesOn && store.events.filter { $0.stateChange == "reArmSkipped" }.count == declined ? .countdown : .disarmed, goesOn)
    }
}
