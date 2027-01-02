//
//  Item290EveryOrderStops.swift
//  MalinoisTests
//
//  What a stop of Malinois would leave after each single write: each saved setting, each change of the armed session's own file, each new line of the
//  event log's journal, and each save of the log itself, which alone holds a change to an event that is in it already (a wrong PIN that joined a
//  photo, a flood's count, the photo's name).
//  A save of the log is queued and comes a moment after what it saves. Here it is held back until the thing that happens is through, and then let go
//  with whatever has been queued: that is the order in which a stop costs most, and it is the same in every run.
//

import Foundation
import Synchronization
import XCTest
@testable import Malinois

@MainActor
final class EveryOrderStops {
    /// After which write, and what is on the storage then.
    private(set) var stops: [Item290Stop] = []

    private let store: EventStore
    private let switches: EventStore.SwitchesForTesting
    private let folder: URL
    private let gate = EveryOrderGate()
    private let saves = EveryOrderSaves()
    private var marks: [Item290Mark: NSObject]
    /// What the journal and the log were seen to have, the journal's lines also once they have gone.
    private var journal: [UUID: Event], log: [UUID: Event]
    private var token: NSObjectProtocol?
    private weak var file: LiveSessionFile?

    /// `store` was built with `switches`, and its files are in `folder`. From here on every write is noted, and the log's saves wait.
    init(of store: EventStore, _ switches: EventStore.SwitchesForTesting, in folder: URL) {
        (self.store, self.switches, self.folder) = (store, switches, folder)
        store.drainIOForTesting()
        let now = Item290Stop.now(after: "the start", in: folder)
        marks = now.marks
        journal = Self.byID(now.lines)
        log = Self.byID(now.logged)
        let gate = gate
        switches.logSaveBegins = { gate.wait() }
        let saves = saves
        switches.checkpointObserver = { _, _, data in saves.add(data) }
        store.journalSyncObserverForTesting = { [weak self] in self?.look() }
        token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            guard Thread.isMainThread else { return }   // another part of iOS, on a thread of its own
            MainActor.assumeIsolated { self?.look() }
        }
    }

    /// The armed session's file, from here on: a change of it is a write like the others.
    func hears(_ its: LiveSessionFile) {
        file = its
        its.changedForTesting = { [weak self] what in self?.look(also: what) }
    }

    /// The thing is through: the saves that it queued are let go, and what each of them left is noted, with the settings and the journal as they are by now.
    func letTheLogBeSaved() {
        XCTAssertFalse(gate.hasGivenUp, "a save of the log waited too long and went by itself, so the stops are others")
        gate.open()
        store.drainIOForTesting()
        for save in saves.taken() { look(at: save) }
        look()
        gate.close()
    }

    /// Notes nothing any more, and holds nothing back.
    func finish() {
        gate.open()
        (switches.logSaveBegins, switches.checkpointObserver) = (nil, nil)
        store.journalSyncObserverForTesting = nil
        file?.changedForTesting = nil
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }

    private static func byID(_ events: [Event]) -> [UUID: Event] { Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }

    /// What is on the storage now that was not at the last look. `save`: with that in the log's place, as it was before the next save came.
    private func look(at save: Data? = nil, also change: String? = nil) {
        var now = Item290Stop.now(after: "", in: folder)
        if let save { now = Item290Stop(after: "", marks: now.marks, journal: now.journal, log: save, files: now.files, seen: now.seen) }
        let lines = now.lines, saved = Self.byID(now.logged)
        var what = lines.filter { journal[$0.id] == nil && log[$0.id] == nil }.map { "wrote " + Self.name($0) }
        for mark in Item290Mark.allCases where !mark.isTheSame(marks[mark], now.marks[mark]) { what.append((now.marks[mark] == nil ? "removed " : "saved ") + "\(mark)") }
        for (id, event) in saved {
            if let before = log[id] ?? journal[id] { what += Self.changes(from: before, to: event).map { "changed " + Self.name(event) + ": " + $0 } }
            else { what.append("saved the log with " + Self.name(event)) }
        }
        if let change { what.append(change) }
        (marks, log) = (now.marks, saved)
        for line in lines { journal[line.id] = line }
        guard !what.isEmpty else { return }
        stops.append(Item290Stop(after: what.sorted().joined(separator: ", "), marks: now.marks, journal: now.journal, log: now.log, files: now.files, seen: now.seen))
    }

    /// What an event says otherwise than before, as far as the promises ask for it.
    static func changes(from before: Event, to now: Event) -> [String] {
        var what: [String] = []
        if before.triggeredSensors != now.triggeredSensors { what.append("its tripwires") }
        if before.wrongPINCount != now.wrongPINCount { what.append("its wrong PINs") }
        if before.sustainedCount != now.sustainedCount { what.append("its trips") }
        if before.cancelCount != now.cancelCount { what.append("its cancels") }
        if before.mediaFilename != now.mediaFilename || before.captureFailure != now.captureFailure { what.append("its photo") }
        if before.ownerAttributed != now.ownerAttributed { what.append("whose it is") }
        return what
    }

    private static func name(_ event: Event) -> String {
        if let kind = event.stateChange { return kind.hasPrefix("resumed.") ? "resumed" : kind }
        if EveryOrderPromises.isADeparture(event) { return "a departure" }
        return event.interrupted == true ? "a stop" : "an event"
    }
}

extension Item290Stop {
    /// Both copies of an event, where a stop leaves two: the journal's line as it was written first, and the log's. `records` has one of them.
    var lines: [Event] { journal.map { EventStore.journaledEvents(in: $0) } ?? [] }
    var logged: [Event] { log.flatMap { try? StoredJSON.decode([Event].self, from: $0) } ?? [] }
}

/// What each save of the log has written, in its order, from the log's own queue.
private final class EveryOrderSaves: Sendable {
    private let all = Mutex<[Data]>([])

    func add(_ save: Data) { all.withLock { $0.append(save) } }
    func taken() -> [Data] {
        all.withLock { saves in
            defer { saves = [] }
            return saves
        }
    }
}

/// Holds the log's saves on their own queue until the test opens it. What in the app waits for a save goes on after a second or two without it. Should something wait for
/// ever, the gate gives up in the end, and the test fails.
private final class EveryOrderGate: @unchecked Sendable {
    private let changed = NSCondition()
    private var isOpen = false, gaveUp = false

    var hasGivenUp: Bool { changed.withLock { gaveUp } }

    func wait() {
        changed.lock()
        let end = Date().addingTimeInterval(20)
        while !isOpen, changed.wait(until: end) {}
        if !isOpen { gaveUp = true }
        changed.unlock()
    }

    func open() {
        changed.lock()
        isOpen = true
        changed.broadcast()
        changed.unlock()
    }

    func close() {
        changed.lock()
        isOpen = false
        changed.unlock()
    }
}

// MARK: - The promises after a stop just after one write

/// What the next start finds after a stop just after one write of a thing: `was` before the thing, `truth` with it. `isTheLast`: it was the thing's last
/// write but for the log's save, so that whoever did it is through and may have closed Malinois.
struct EveryOrderAfterAStop {
    let thing: EveryOrderThing
    let was: EveryOrderMoment
    let truth: EveryOrderTruth
    let stop: Item290Stop
    let found: Item290Found
    let isTheLast: Bool
    /// The armed session's absences, the one that begins with the thing among them.
    var absences = 0
    /// The new events that Malinois had in its log as the thing was done.
    var itsEvents: Set<UUID> = []

    var broken: [String] {
        let sessions = found.events.filter { $0.stateChange == "armed" }.flatMap { arm in saidOf(arm.id.uuidString) } + absencesSummedUp + nothingIsSaidToBeMissing
        return whatWasSavedIsThere + sessions + stopsOfNoSession + whatIsOwed + restart + (isTheLast ? itsOwnTrace : [])
    }

    /// Everything that was on the storage is in the log, and none of it says less.
    private var whatWasSavedIsThere: [String] { Self.isAllThere(stop, found) ? [] : ["Promises 1 to 3: what was on the storage at a stop is not in the log after it"] }

    static func isAllThere(_ stop: Item290Stop, _ found: Item290Found) -> Bool {
        let now = Dictionary(found.events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return (stop.lines + stop.logged).allSatisfy { saved in now[saved.id].map { EveryOrderPromises.saysNoLess($0, than: saved) } ?? false }
    }

    private func saidOf(_ session: String) -> [String] {
        let its = found.events.filter { $0.armedSession == session }
        let stops = its.filter(EveryOrderPromises.isAStop).count
        if its.contains(where: { $0.stateChange == "disarmed" }) { return stops > 0 ? ["Promises 6 and 7: a stop is told beside \"disarmed\""] : [] }
        if stops > 1 { return ["Promise 7: one stop of an armed session is told \(stops) times"] }
        // In the instant between a departure's entry and its mark, and at no other place.
        let known = was.ids, itsDeparture = its.first { EveryOrderPromises.isADeparture($0) && !known.contains($0.id) }
        if stops > 0, thing.itself == .malinoisLeaves, itsDeparture != nil { return [EveryOrderKnown.toldASecondWay] }
        return stops > 0 || EveryOrderPromises.isStillAway(its) ? [] : ["Promises 2 and 6: an armed session was stopped, and nothing is told of it"]
    }

    private var isGoingLive: Bool { thing == .theNextStep && was.phase == .calibrating }

    private var stopsOfNoSession: [String] {
        // One that an earlier start told, on a full iPhone, stays: the session's "armed" could not be saved. There is no second one.
        let earlier = was.log.filter { $0.interrupted == true }.compactMap(\.armedSession), all = found.stopsWithoutASession
        if all.allSatisfy({ session in all.count { $0 == session } <= earlier.count { $0 == session } }) { return [] }
        return [isGoingLive ? EveryOrderKnown.noBeginning : "Promise 7: a stop is told of an armed session that the log doesn't have"]
    }

    /// Promise 6: an armed session, or an automatic re-arm, that the PIN has not ended goes on: a re-arm is owed, or an entry says that it was declined.
    /// Promise 5: the owner's own countdown owes none, and has a trace.
    private var whatIsOwed: [String] {
        let known = was.ids, new = found.events.filter { !known.contains($0.id) }
        let isOwed = (found.marks[.reArmOwed] as? NSNumber)?.boolValue == true, isCounted = Self.counted(found.events) > Self.counted(was.log)
        let isAReArm = was.isAReArm && was.phase != .disarmed
        if was.phase.isLive || isAReArm || (isGoingLive && stop.marks[.armed] != nil) {
            let session = was.session?.uuidString
            let isTold = was.phase.isLive ? found.events.contains { $0.stateChange == "disarmed" && $0.armedSession == session } : isCounted
            if thing == .theRightPIN, isTold { return isOwed && was.phase.isLive ? ["Promise 6: the right PIN has ended an armed session, and after a stop the phone arms itself again"] : [] }
            return isOwed || new.contains { $0.stateChange == "reArmSkipped" } ? [] : ["Promise 6: a stop ends an armed session or an automatic re-arm without the PIN"]
        }
        guard was.phase.countdownHasBegun || stop.marks[.countdown] != nil else { return [] }
        return (isOwed ? ["Promise 6: after a stop the owner's countdown arms the phone by itself"] : [])
            + (new.isEmpty && !isCounted ? ["Promise 5: a countdown was stopped, and nothing is told of it"] : [])
    }

    /// Arms that came to nothing: later ones of a run count on one entry.
    static func counted(_ log: [Event]) -> Int {
        log.filter { $0.stateChange == "armingCancelled" || $0.stateChange == "armingInterrupted" }.reduce(0) { $0 + ($1.cancelCount ?? 1) }
    }

    private var restart: [String] {
        guard thing.itself == .restarted, was.phase.isLive, !was.onScreen, let session = was.session?.uuidString else { return [] }
        let isTold = found.events.contains { EveryOrderPromises.isAStop($0) && $0.armedSession == session }
        return isTold ? [] : ["Promise 2: a restart while Malinois is off the screen is not told"]
    }

    /// Promise 7: there is room here, and everything that was written is there. What an earlier start said, on a full iPhone, stays.
    private var nothingIsSaidToBeMissing: [String] {
        let known = was.ids
        return found.events.contains { EveryOrderPromises.saysThatSomeMayBeMissing($0) && !known.contains($0.id) }
            ? ["Promise 7: the log says that events may be missing, and none is"] : []
    }

    /// Promise 1: more than five absences have one entry on all of them, whichever write was the last, and five or fewer have none.
    private var absencesSummedUp: [String] {
        guard was.phase.isLive, let session = was.session?.uuidString else { return [] }
        let told = found.events.filter { $0.armedSession == session }.compactMap { EveryOrderPromises.summary($0)?.times }
        return told == (absences > 5 ? [absences] : []) ? [] : ["Promise 1: after a stop \(absences) absences are summed up as \(told)"]
    }

    /// Promise 3: a stop that follows at once takes no trip and no wrong PIN along. A trip that joins an event is saved with the log, and the stop here is just before that
    /// save: the event is there, without the name if it is new.
    private var itsOwnTrace: [String] {
        guard was.phase.isLive, [.aTrip, .anotherTripwire, .aWrongPIN].contains(thing) else { return [] }
        let sensor: SensorType = thing == .aTrip ? .motion : .touch, isNew = found.events.contains { event in
            itsEvents.contains(event.id) && event.triggeredSensors.contains(sensor) && event.armedSession == was.session?.uuidString
                && (thing != .aWrongPIN || event.wrongPINCount == 1)
        }
        if isNew { return [] }
        let joined = was.phase == .responding ? truth.photo?.of : was.flood
        guard thing != .aWrongPIN, let event = found.events.first(where: { $0.id == joined }) else {
            return ["Promise 3: a trip or a wrong PIN has no trace after a stop that followed at once"]
        }
        if !event.triggeredSensors.contains(sensor) { return [EveryOrderKnown.nameBeforeTheSave] }
        return was.phase == .responding || (event.sustainedCount ?? 0) > was.count(of: joined) ? [] : [EveryOrderKnown.floodsNumber]
    }
}
