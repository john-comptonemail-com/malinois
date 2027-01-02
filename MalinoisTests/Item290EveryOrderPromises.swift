//
//  Item290EveryOrderPromises.swift
//  MalinoisTests
//
//  What can happen to Malinois on a phone, what can follow what, and the twelve promises as questions to the event log and to Home after each
//  thing. Above them stands what the app is for: to know that the phone is as it was left, or to know that it isn't. Nothing here starts
//  Malinois: the questions are asked of plain values, so each can be tried on a log that is made up (`Item290EveryOrderPromisesTests`).
//
//   1. Every time Malinois leaves the screen has a trace, from the start of the countdown to the disarm.
//   2. Every stop has a trace once Malinois is opened again.
//   3. Every trip and every wrong PIN has a trace while the tripwires run.
//   4. Armed means that something is watching.
//   5. An arm that comes to nothing has a trace, from the start of the countdown on.
//   6. Only the PIN ends an armed session or an automatic re-arm.
//   7. The log says nothing that did not happen.
//   8. Home never sounds calm when the log is not; and after a quiet session it says so, or an entry gives the reason.
//   9. Changing the iPhone's clock hides nothing and moves no length.
//  10. While armed, every tripwire that is on can trip again.
//  11. The right PIN marks as the owner's only what can be theirs.
//  12. Whenever a tripwire stops watching, or all of them do, that has a trace.
//

import Foundation
@testable import Malinois

// MARK: - What can happen

enum EveryOrderThing: String, CaseIterable {
    case armAndStart = "ARM and Start"
    case theNextStep = "the next step comes"
    case cancel = "Cancel"
    case theRightPIN = "the right PIN"
    case aWrongPIN = "a wrong PIN"
    case aTrip = "a trip"
    case anotherTripwire = "a trip of another tripwire"
    case thePhotoEnds = "the photo ends"
    case malinoisLeaves = "Malinois leaves the screen"
    case malinoisIsBack = "Malinois is back on the screen"
    case theNetwork = "the network goes or returns"
    case closedAndOpened = "Malinois is closed and opened again"
    case restarted = "the iPhone restarts and Malinois is opened again"
    case theClockIsSet = "the clock is set"
    case aTripwireStops = "a tripwire stops watching"
    case itWatchesAgain = "that tripwire watches again"
    case thereIsRoom = "the iPhone has room again, and Malinois tries its save again"
    // What iOS reports twice, or only after the next thing.
    case leavesTwice = "Malinois leaves the screen, and iOS says so twice"
    case leavesLate = "Malinois leaves the screen, and iOS says so late"
    case isBackTwice = "Malinois is back on the screen, and iOS says so twice"
    case isBackLate = "Malinois is back on the screen, and iOS says so late"
    case networkTwice = "the network goes or returns, and iOS says so twice"
    case networkLate = "the network goes or returns, and iOS says so late"

    /// The thing itself, however iOS reports it.
    var itself: EveryOrderThing {
        switch self {
        case .leavesTwice, .leavesLate: .malinoisLeaves
        case .isBackTwice, .isBackLate: .malinoisIsBack
        case .networkTwice, .networkLate: .theNetwork
        default: self
        }
    }

    var isAStart: Bool { self == .closedAndOpened || self == .restarted }
    var isReportedLate: Bool { [.leavesLate, .isBackLate, .networkLate].contains(self) }

    /// In every run of the suite; and all of them in the night.
    static let plain = allCases.filter { $0.itself == $0 }
    /// What bears on the times off the screen: their begin and end, however iOS reports them, what ends the armed session, and the clock.
    static let ofAbsences = allCases.filter { [.malinoisLeaves, .malinoisIsBack, .theRightPIN, .closedAndOpened, .restarted, .theClockIsSet].contains($0.itself) }
    /// What bears on the armed session's file: what makes one, ends one or reads one, what has an entry to lose, and room.
    static let ofTheFile: [EveryOrderThing] = [.armAndStart, .theNextStep, .theRightPIN, .aTrip, .malinoisLeaves, .malinoisIsBack, .closedAndOpened, .restarted, .thereIsRoom]
}

// MARK: - One moment

/// The event log, the armed session and Home at one moment, as somebody could read them there.
struct EveryOrderMoment {
    /// The newest first.
    var log: [Event] = []
    var phase = SessionPhase.disarmed
    var onScreen = true
    var isAReArm = false
    /// The live session's name.
    var session: UUID?
    /// Its countdown is long over: a calibration that was left waits so for the return.
    var calibrationWasLeft = false
    /// What Home says under DISARMED.
    var home: [HomeAfterDisarm.Line] = []
    /// The flood's event, where one goes on.
    var flood: UUID?
    /// The camera's stand-in is taking a photo, whoever asked for it.
    var cameraIsTaken = false
    /// Whether Malinois has begun an extra photo, a flood's next or an event's late one. For the rig alone: no promise asks it.
    var hasAnExtraPhoto = false
    /// How often the stand-in for Motion was told of a return to the screen.
    var returnsToldOf: Int?

    var ids: Set<UUID> { Set(log.map(\.id)) }
    var homeIsCalm: Bool { home.contains { if case .noEvents = $0 { true } else if case .noEventsUntil = $0 { true } else { false } } }
    func count(of id: UUID?) -> Int { log.first { $0.id == id }?.sustainedCount ?? 0 }
}

/// What truly happened, whatever the log says of it.
struct EveryOrderTruth {
    /// The photo that is being taken, and the tripwires that have joined its event. A wrong PIN is an event of its own, and joins with its Touch alone.
    struct Photo {
        let of: UUID
        var trips: Set<SensorType> = []
    }

    /// Since somebody with the PIN last opened the log.
    struct Unread {
        var trips = 0, wrongPINs = 0, absences = 0, stops = 0, armsToNothing = 0, outages = 0, others = 0
        /// Armed sessions that the PIN has ended.
        var disarms = 0

        /// Something that Home may not be calm of. A trip alone may have come with the disarm.
        var speaksAgainstCalm: Bool { wrongPINs + absences + stops + armsToNothing + outages > 0 }
        var nothingHappened: Bool { !speaksAgainstCalm && trips + others == 0 }
    }

    /// How far an arm has come, by what the test itself has done. It is never read from Malinois: a fault that ended an armed session by itself would take the
    /// test along, which would go on asking what fits a disarmed phone.
    enum Arm {
        case disarmed, firstScreen, countdown, calibrating, live
        /// Malinois left the screen during the calibration, and has not come back.
        case calibrationLeft
    }

    /// Nil in a log that is made up, unless the phone's part is what is asked.
    var arm: Arm?
    /// Where Malinois is, whether or not it has heard of it (`EveryOrderMoment.onScreen`).
    var isInFront = true
    /// It is an automatic re-arm.
    var isAReArm = false
    var isLive: Bool { arm == .live }
    /// From the countdown's start to the disarm.
    var hasBegun: Bool { arm != nil && arm != .disarmed && arm != .firstScreen }
    /// What was on the storage when Malinois was stopped.
    var saved: Set<UUID> = []

    var photo: Photo?
    /// The times this armed session, or this run of countdowns, was off the screen.
    var absences = 0
    /// How long the armed session's were in all, by the clock that no setting moves; and without one whose end Malinois has not heard of.
    var secondsAway = 0, secondsAwayAndBack = 0
    /// The tripwire that has stopped watching: Motion, in these orders.
    var tripwireOut: SensorType?
    var isFull = false
    /// Full to the last, it has refused the armed session's file another name too, as an iPhone Air did 43 of 44 times (ADR 0140). It stays so once it has room again: what
    /// the log lacks by then is gone.
    var hasRefusedNewNames = false
    /// The iPhone was full as Malinois left the screen, and it isn't back yet.
    var hasLeftWhileFull = false
    /// The log as the last wrong PIN on the pad that is open left it.
    var logAtTheLastWrongPIN: Set<UUID> = []
    var unread = Unread()
    /// How long it was off the screen, or a tripwire out, by the clock that no setting moves.
    var seconds: Int?
}

// MARK: - What can follow what

enum EveryOrderFollows {
    static func canHappen(_ thing: EveryOrderThing, at now: EveryOrderMoment, _ truth: EveryOrderTruth) -> Bool {
        let phase = now.phase, arms = [.countdown, .calibrating].contains(phase)
        switch thing.itself {
        case .armAndStart: return now.onScreen && (phase == .disarmed || phase == .guidedAccessCheck)
        case .theNextStep: return arms || phase == .card
        case .cancel: return now.onScreen && (arms || phase == .guidedAccessCheck)   // of a re-arm too, which it may not end
        case .theRightPIN, .aWrongPIN: return now.onScreen && ([.watching, .responding].contains(phase) || (now.isAReArm && arms))
        case .aTrip: return phase.isLive
        case .anotherTripwire: return phase.isLive && now.onScreen   // a touch
        case .thePhotoEnds: return truth.photo != nil
        case .malinoisLeaves: return now.onScreen
        case .malinoisIsBack: return !now.onScreen
        case .aTripwireStops: return phase.isLive && now.onScreen && truth.tripwireOut == nil
        case .itWatchesAgain: return phase.isLive && now.onScreen && truth.tripwireOut != nil
        case .thereIsRoom: return truth.isFull
        default: return true
        }
    }
}

// MARK: - What is known not to hold

/// Each line in words of its own. Which work cures it, and what stays, is not said here. The test fails when no order runs into a line any more. That tells of a cure
/// only where the questions below ask for what the cure gives, so a question may have to change with it.
enum EveryOrderKnown {
    static let floodsNumber = "Promise 3: after a stop a flood's number of trips is up to two seconds behind"
    static let fullIPhone = "The iPhone is full: what could not be saved is gone once Malinois is closed. The next start says that entries may be missing, not which"

    static let noNewName = "The iPhone is full to the last, and the armed session's file keeps its name: the entry on missing entries names no session, so the log shows one with no end"

    /// Seen in every run.
    static let always = [floodsNumber, fullIPhone, noNewName]

    /// Seen by longer orders, or by a stop between two writes.
    static let nameBeforeTheSave = "Promise 3: stopped just before the log is saved, an event lacks the name of a tripwire that has just joined it"
    static let toldASecondWay = "Promise 7: stopped in the instant after an entry, the same is told a second way"
    static let noBeginning = "Promise 6: stopped just before \"Monitoring armed\", a stop of a session that has no beginning"
    static let toldAfterRoom = "Promise 7: the iPhone was full as Malinois left the screen, and has room again: saved after all, the departure has the stop told beside it"
    static let inTheNight = always + [nameBeforeTheSave, toldASecondWay, noBeginning, toldAfterRoom]
}

// MARK: - The promises after one thing

/// Asked with the moment before a thing, the one after it, and what truly happened up to and with it. Each answer is what is broken, in words.
struct EveryOrderPromises {
    let thing: EveryOrderThing
    let was: EveryOrderMoment, now: EveryOrderMoment
    let before: EveryOrderTruth, truth: EveryOrderTruth

    private let new: [Event]
    private let kinds: [String]

    init(_ thing: EveryOrderThing, was: EveryOrderMoment, now: EveryOrderMoment, before: EveryOrderTruth, truth: EveryOrderTruth) {
        (self.thing, self.was, self.now, self.before, self.truth) = (thing.itself, was, now, before, truth)
        let known = was.ids
        new = now.log.filter { !known.contains($0.id) }
        kinds = new.compactMap(\.stateChange)
    }

    // What an entry is.
    static func isADeparture(_ event: Event) -> Bool {
        event.interrupted == true && ["backgrounded", "locked", "backgroundedDuringCountdown"].contains(event.interruptionCause)
    }
    static func isAStop(_ event: Event) -> Bool { event.interrupted == true && !isADeparture(event) }
    static func isAnIncident(_ event: Event) -> Bool { event.stateChange == nil && event.interrupted != true && !event.isSignalLoss }
    /// The tripwire that an entry says has stopped; and the one that it says watches again, with how long it didn't.
    static func tripwireOut(_ kind: String) -> SensorType? {
        switch kind {
        case "motionStalled": .motion
        case "soundUnavailable": .audio
        case Event.visionStoodDownKind, Event.visionInterruptedKind, Event.visionNotStartedKind, Event.visionCaptureStuckKind: .vision
        default: nil
        }
    }
    static func tripwireBack(_ kind: String) -> (tripwire: SensorType, seconds: Int)? {
        guard let (end, seconds) = Event.outageEnd(kind: kind), end == .motion || end == .vision else { return nil }
        return (end == .motion ? .motion : .vision, seconds)
    }

    /// The one entry on all of an armed session's absences, a disarm's or a start's: how many, and how long in all.
    static func summary(_ event: Event) -> (times: Int, seconds: Int)? {
        event.stateChange.flatMap { Event.timeAway(kind: $0) ?? Event.timeAwayBeforeStop(kind: $0) }
    }

    /// A start's entry that events of an earlier run could not be saved, and that some may be missing.
    static func saysThatSomeMayBeMissing(_ event: Event) -> Bool { event.stateChange == "eventsNotSaved" }

    private func count(_ kind: String) -> Int { kinds.filter { $0 == kind }.count }
    private var departures: Int { new.filter(Self.isADeparture).count }
    private var stops: [Event] { new.filter(Self.isAStop) }
    private var incidents: [Event] { new.filter(Self.isAnIncident) }

    /// All that is broken.
    var broken: [String] {
        nothingIsGone() + nothingIsLess() + onlyThePINMarks() + onlyWhatHappened() + itsPartIsRight() + eachSessionHasItsEnd() + ofTheThing + absencesSummedUp() + home()
    }

    private var ofTheThing: [String] {
        switch thing {
        case .armAndStart: now.phase == .countdown ? [] : ["The countdown does not begin"]
        case .theNextStep: theNextStep()
        case .cancel: cancelled()
        case .theRightPIN: disarmed()
        case .aWrongPIN: wrongPIN()
        case .aTrip, .anotherTripwire: trip(thing == .aTrip ? .motion : .touch)
        case .thePhotoEnds: photo()
        case .malinoisLeaves: leaves()
        case .malinoisIsBack: isBack()
        case .closedAndOpened, .restarted: started()
        case .aTripwireStops: tripwireStops()
        case .itWatchesAgain: tripwireWatches()
        default: []
        }
    }

    // MARK: 7, and nothing goes

    private var gone: Set<UUID> { was.ids.subtracting(now.ids) }

    /// Only from a full iPhone, only at a start, and only what could not be saved before it; and then one entry says so.
    /// It keeps its number from start to start until it is saved, so it need not be new.
    private func nothingIsGone() -> [String] {
        guard !gone.isEmpty else {
            return thing.isAStart && new.contains(where: Self.saysThatSomeMayBeMissing) ? ["Promise 7: the log says that events may be missing, and none is"] : []
        }
        guard thing.isAStart, truth.isFull, gone.isDisjoint(with: truth.saved) else { return ["Promises 1 to 3: an entry is gone from the log"] }
        let said = now.log.filter(Self.saysThatSomeMayBeMissing).count
        return said == 1 ? [EveryOrderKnown.fullIPhone] : ["Promises 1 to 3: entries are gone from the log, and it says so \(said) times"]
    }

    /// Promise 3: what an event says of trips and wrong PINs only grows. At a start, what was in memory alone is asked for by itself (`joinedAndStopped`).
    private func nothingIsLess() -> [String] {
        guard !thing.isAStart else { return [] }
        let before = Dictionary(was.log.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return now.log.allSatisfy { event in before[event.id].map { Self.saysNoLess(event, than: $0) } ?? true } ? [] : ["Promise 3: an event loses a tripwire, a wrong PIN or a count"]
    }

    /// Promise 11: an event becomes the owner's at the right PIN, and at nothing else. Which ones may is asked there (`disarmed`).
    private func onlyThePINMarks() -> [String] {
        guard thing != .theRightPIN else { return [] }
        let already = Set(was.log.filter { $0.ownerAttributed == true }.map(\.id))
        return now.log.contains { $0.ownerAttributed == true && !already.contains($0.id) } ? ["Promise 11: an event is marked as the owner's without the right PIN"] : []
    }

    static func saysNoLess(_ event: Event, than before: Event) -> Bool {
        Set(before.triggeredSensors).isSubset(of: Set(event.triggeredSensors)) && (event.wrongPINCount ?? 0) >= (before.wrongPINCount ?? 0)
            && (event.sustainedCount ?? 0) >= (before.sustainedCount ?? 0) && (event.cancelCount ?? 1) >= (before.cancelCount ?? 1)
    }

    private func onlyWhatHappened() -> [String] {
        var broken: [String] = []
        for kind in kinds where !mayWrite(kind) { broken.append("Promise 7: something is told that was not: \(kind.prefix { $0 != "." })") }
        if thing != .theNetwork, new.contains(where: \.isSignalLoss) { broken.append("Promise 7: something is told that was not: a lost signal") }
        if incidents.count > 1 { broken.append("Promise 7: one thing is told as \(incidents.count) events") }
        if thing != .malinoisLeaves, departures > 0 { broken.append("Promise 7: an absence is told that was none") }
        if !thing.isAStart, !stops.isEmpty { broken.append("Promise 7: a stop is told that was none") }
        if ![.aTrip, .anotherTripwire, .aWrongPIN].contains(thing), !incidents.isEmpty { broken.append("Promise 7: an event is told that was none") }
        return broken
    }

    /// Which entries a thing may leave, beside the departures, the stops and the events, which are asked for by themselves. Any other says what did not happen,
    /// and after a quiet night it would even pass as Home's reason.
    private func mayWrite(_ kind: String) -> Bool {
        switch thing {
        case .theNextStep: kind == "armed"
        case .cancel: kind == "armingCancelled"
        case .theRightPIN: kind == "disarmed" || kind == "armingCancelled" || Event.timeAway(kind: kind) != nil
        case .aWrongPIN: kind == WrongPINPad.stopReArm.kind
        case .malinoisLeaves: kind == Event.lapsesCappedKind || kind == Event.countdownLapsesCappedKind
        case .malinoisIsBack: kind == Event.stayedDisarmedKind || Event.resumedSeconds(kind: kind) != nil
        case .theNetwork: kind == "networkLost" || kind == "networkLossesCapped" || Event.outageEnd(kind: kind)?.end == .network
        case .theClockIsSet: Event.clockChangeSeconds(kind: kind) != nil
        case .aTripwireStops: Self.tripwireOut(kind) != nil
        case .itWatchesAgain: Self.tripwireBack(kind) != nil
        case .closedAndOpened, .restarted:
            ["armingInterrupted", "reArmSkipped", "eventsNotSaved"].contains(kind) || Event.timeAwayBeforeStop(kind: kind) != nil
        default: false
        }
    }

    // MARK: 1, 4, 5, 6: arming, leaving, coming back, ending

    /// Malinois is where the test's own steps have brought it, and nowhere else.
    private func itsPartIsRight() -> [String] {
        guard let arm = truth.arm else { return [] }
        let isRight = switch arm {
        case .disarmed: now.phase == .disarmed
        case .firstScreen: now.phase == .guidedAccessCheck
        case .countdown, .calibrationLeft: now.phase == .countdown
        case .calibrating: now.phase == .calibrating
        case .live: now.phase.isLive
        }
        if isRight { return was.phase.isLive && now.phase.isLive && now.session != was.session ? ["Promise 6: an armed session goes on as another"] : [] }
        return switch arm {
        case .live: ["Promise 6: an armed session ended, and not by the PIN"]
        case .disarmed, .firstScreen: ["Promise 6: the phone arms itself, or is still armed, and nobody asked for it"]
        case .countdown, .calibrating, .calibrationLeft:
            [truth.isAReArm ? "Promise 6: an automatic re-arm ended, and not by the PIN" : "Promise 5: a countdown ended, or went on, by itself"]
        }
    }

    private func theNextStep() -> [String] {
        if [.countdown, .calibrating].contains(was.phase), !truth.isInFront || !was.onScreen {
            return now.phase == .countdown ? [] : ["Promise 4: arming goes on while Malinois is off the screen"]
        }
        switch was.phase {
        case .countdown: return now.phase == .calibrating ? [] : ["Promise 4: the countdown is over and calibration does not begin"]
        case .calibrating:
            return count("armed") == 1 && now.phase.isLive ? [] : ["Promise 6: the phone is armed without one entry that says so"]
        default:
            return count("armed") == 0 ? [] : ["Promise 7: armed is told a second time"]
        }
    }

    /// How often an arm was told as cancelled: later ones of a run count on one entry.
    private static func cancels(_ log: [Event]) -> Int { log.filter { $0.stateChange == "armingCancelled" }.reduce(0) { $0 + ($1.cancelCount ?? 1) } }

    private func cancelled() -> [String] {
        if was.isAReArm, was.phase != .guidedAccessCheck { return now.phase == was.phase && new.isEmpty ? [] : ["Promise 6: a Cancel without the PIN ends an automatic re-arm"] }
        let told = Self.cancels(now.log) - Self.cancels(was.log), had = was.phase == .guidedAccessCheck ? 0 : 1
        return (now.phase == .disarmed ? [] : ["Cancel does not cancel"]) + (told == had ? [] : ["Promise 5: a cancelled countdown is told \(told) times"])
    }

    private func disarmed() -> [String] {
        var broken = now.phase == .disarmed ? [] : ["Promise 6: the right PIN does not disarm"]
        if was.phase.isLive, count("disarmed") != 1 { broken.append("Promise 6: the end of an armed session is told \(count("disarmed")) times") }
        if !was.phase.isLive, Self.cancels(now.log) != Self.cancels(was.log) + 1 { broken.append("Promise 5: a re-arm that the PIN ended is not told once") }
        for event in now.log where event.ownerAttributed == true && was.log.first(where: { $0.id == event.id })?.ownerAttributed != true {
            if (event.wrongPINCount ?? 0) > 0 { broken.append("Promise 11: a wrong PIN is marked as the owner's") }
            if event.isANoiseAlone { broken.append("Promise 11: a noise that persists is marked as the owner's") }
            if truth.logAtTheLastWrongPIN.contains(event.id) { broken.append("Promise 11: something from before the last wrong PIN is marked as the owner's") }
            if let its = event.armedSession, let session = was.session, its != session.uuidString { broken.append("Promise 11: something of an earlier session is marked as the owner's") }
        }
        return broken
    }

    private func leaves() -> [String] {
        guard was.phase.countdownHasBegun else { return new.isEmpty ? [] : ["Promise 7: an absence is told of a phone that was not armed"] }
        let saysThereWereMore = count(was.phase.isLive ? Event.lapsesCappedKind : Event.countdownLapsesCappedKind)
        switch truth.absences {
        case ...5: return departures == 1 ? [] : ["Promise 1: an absence is told \(departures) times"]
        case 6: return departures + saysThereWereMore == 1 ? [] : ["Promise 1: the sixth absence has no entry, or two"]
        default: return departures + saysThereWereMore < 2 ? [] : ["Promise 7: one absence is told twice"]   // its end tells of all of them: `absencesSummedUp`
        }
    }

    private func isBack() -> [String] {
        var broken: [String] = []
        let lengths = kinds.compactMap { Event.resumedSeconds(kind: $0) }
        if was.phase.isLive {
            if before.absences <= 5, lengths.count != 1 { broken.append("Promise 1: the length of an absence is told \(lengths.count) times") }
            if let told = lengths.first, let seconds = truth.seconds, abs(told - seconds) > 1 { broken.append("Promise 9: an absence of \(seconds) seconds is told as one of \(told)") }
        } else if !lengths.isEmpty { broken.append("Promise 7: monitoring is said to be back that had not begun") }
        if was.phase.isLive, let before = was.returnsToldOf, let after = now.returnsToldOf, after <= before {
            broken.append("Promise 10: after the return a tripwire goes on as if nobody had been away")
        }
        if was.calibrationWasLeft {
            let isRight = was.isAReArm ? now.phase == .calibrating : now.phase == .disarmed && count(Event.stayedDisarmedKind) == 1
            if !isRight { broken.append("Promise 5: a calibration that was left neither begins again nor is told as one that came to nothing") }
        } else if now.phase != was.phase { broken.append("The return changes the armed session's part") }
        return broken
    }

    /// From the sixth absence on none has a length of its own, and from the seventh none has an entry. So the end of the armed session has one entry on all of them, the first
    /// five too: how many, and how long in all. The right PIN writes it just before "disarmed". After a stop the next start does, which can't know how long the last
    /// one was if it had no end. With five or fewer there is none, and never a second one.
    private func absencesSummedUp() -> [String] {
        guard thing == .theRightPIN || thing.isAStart else { return [] }   // at anything else `mayWrite` refuses it
        let told = new.filter { Self.summary($0) != nil }
        guard was.phase.isLive, before.absences > 5 else {
            return told.isEmpty ? [] : ["Promise 7: absences are summed up that were five or fewer, or of no armed session that ends here"]
        }
        guard told.count == 1, let all = Self.summary(told[0]), told[0].armedSession == was.session?.uuidString else {
            return ["Promise 1: \(before.absences) absences are summed up \(told.count) times, or under another armed session's name"]
        }
        var broken: [String] = []
        if all.times != before.absences { broken.append("Promise 1: \(before.absences) absences are summed up as \(all.times)") }
        let least = thing.isAStart ? before.secondsAwayAndBack : before.secondsAway
        if all.seconds < least || all.seconds > before.secondsAway + 1 {
            broken.append("Promise 9: absences of \(least) to \(before.secondsAway) seconds in all are summed up as \(all.seconds)")
        }
        if thing == .theRightPIN, new.drop(while: { $0.stateChange != "disarmed" }).dropFirst().first?.id != told[0].id {
            broken.append("Promise 1: absences are summed up elsewhere than just before \"disarmed\"")
        }
        return broken
    }

    /// Promise 6, in the log: one beginning, and one end, but for the session that is live. Where "disarmed" could not be saved, the entry that says that some may be missing
    /// names the session, and stands for its end.
    private func eachSessionHasItsEnd() -> [String] {
        now.log.filter { $0.stateChange == "armed" && $0.id != now.session }.flatMap { arm -> [String] in
            let its = now.log.filter { $0.armedSession == arm.id.uuidString }
            let ends = its.filter { $0.stateChange == "disarmed" || Self.isAStop($0) }.count
            if ends > 1 { return ["Promise 6: an armed session has \(ends) ends"] }
            if ends > 0 || Self.isStillAway(its) || its.contains(where: Self.saysThatSomeMayBeMissing) { return [] }
            let isKnown = truth.hasRefusedNewNames && now.log.contains(where: Self.saysThatSomeMayBeMissing)
            return [isKnown ? EveryOrderKnown.noNewName : "Promise 6: an armed session has no end"]
        }
    }

    /// The last that the log has of a session's absences is a departure, which stands for a stop during it. `its`: that session's entries, the newest first.
    static func isStillAway(_ its: [Event]) -> Bool {
        its.first { isADeparture($0) || $0.stateChange.flatMap(Event.resumedSeconds(kind:)) != nil }.map(isADeparture) ?? false
    }

    // MARK: 3 and 10: trips and wrong PINs

    private func wrongPIN() -> [String] {
        let lost = ["Promise 3: a wrong PIN has no trace"]
        if !was.phase.isLive { return count(WrongPINPad.stopReArm.kind) == 1 ? [] : lost }
        func pins(_ log: [Event]) -> Int { log.reduce(0) { $0 + ($1.wrongPINCount ?? 0) } }
        guard pins(now.log) == pins(was.log) + 1 else { return lost }
        return incidents.contains { $0.wrongPINCount == 1 && $0.triggeredSensors.contains(.touch) && $0.armedSession == was.session?.uuidString }
            ? [] : ["Promise 3: a wrong PIN is no event of its own"]
    }

    private func trip(_ sensor: SensorType) -> [String] {
        let noTrace = ["Promises 3 and 10: a trip has no trace"], notAnswered = ["Promise 10: a trip has an event, and nothing answers it"]
        func isNamed(on id: UUID?) -> Bool { now.log.first { $0.id == id }?.triggeredSensors.contains(sensor) == true }
        // One that joins a flood is counted there, once, with its name. A new event beside it is that of the flood's next photo.
        if let flood = was.flood, now.count(of: flood) > was.count(of: flood) {
            let isThere = now.count(of: flood) == was.count(of: flood) + 1 && isNamed(on: flood)
            return (isThere ? [] : noTrace) + (incidents.allSatisfy { $0.id == truth.photo?.of || foundTheCameraTaken($0) } ? [] : notAnswered)
        }
        if let event = incidents.first(where: { $0.triggeredSensors.contains(sensor) }) { return now.phase == .responding || foundTheCameraTaken(event) ? [] : notAnswered }
        return isNamed(on: truth.photo?.of) ? [] : noTrace
    }

    /// An event's answer is over at once where a wrong PIN's late photo has the camera just then: the event says so, and its own photo comes after that one.
    private func foundTheCameraTaken(_ event: Event) -> Bool { was.cameraIsTaken && event.captureFailure == CaptureFailureReason.cameraBusy.rawValue }

    private func photo() -> [String] {
        guard let photo = before.photo else { return [] }
        var broken = was.phase == .responding && now.phase != .watching ? ["Promise 10: after the photo nothing watches"] : []
        guard let event = now.log.first(where: { $0.id == photo.of }) else { return broken + ["Promise 3: the event of a photo is gone"] }
        if !photo.trips.isSubset(of: Set(event.triggeredSensors)) { broken.append("Promise 3: a trip that joined a photo is not on its event") }
        return broken
    }

    // MARK: 2: a start

    private func started() -> [String] {
        let wasReArming = was.isAReArm && (was.phase == .countdown || was.phase == .calibrating)
        var broken: [String] = []
        if was.phase.isLive || wasReArming {
            // The departure's record stands for a close during it, where the log still has it. Past the fifth there is none, and one that could not be saved is gone: the stop
            // has an entry then.
            let departure = was.onScreen || thing == .restarted || before.absences > 5 ? nil : was.log.first(where: Self.isADeparture)
            let departureTells = departure.map { now.ids.contains($0.id) } ?? false
            if departureTells, stops.count == 1, before.hasLeftWhileFull {
                broken.append(EveryOrderKnown.toldAfterRoom)
            } else if stops.count != (departureTells ? 0 : 1) {
                broken.append(stops.isEmpty ? "Promise 2: a stop is not told" : "Promise 7: a stop is told \(stops.count) times, or beside its departure")
            } else if let stop = stops.first, stop.interruptionCause != (thing == .restarted ? "rebooted" : "terminated") {
                broken.append("Promise 7: a stop is told with another cause")
            }
            if count("reArmSkipped") == 0, !(now.phase == .countdown && now.isAReArm) { broken.append("Promise 2: after a stop the phone neither arms itself again nor says why not") }
        } else if was.phase == .countdown || was.phase == .calibrating {
            if count("armingInterrupted") != 1 { broken.append("Promise 5: a countdown that was stopped is told \(count("armingInterrupted")) times") }
            if now.phase != .disarmed { broken.append("Promise 6: the owner's countdown arms the phone by itself after a stop") }
        } else if now.phase != .disarmed || !new.allSatisfy(Self.saysThatSomeMayBeMissing) { broken.append("Promise 7: a start after nothing tells or does something") }
        return broken + joinedAndStopped()
    }

    /// What had joined an event when Malinois was stopped: a tripwire's name is saved with the log at once, a flood's number every two seconds at most. An event that is gone
    /// itself is `nothingIsGone`'s.
    private func joinedAndStopped() -> [String] {
        var names: [UUID: Set<SensorType>] = [:], broken: [String] = []
        if let photo = before.photo { names[photo.of] = photo.trips }
        if let flood = was.log.first(where: { $0.id == was.flood }) { names[flood.id, default: []].formUnion(flood.triggeredSensors) }
        let isLost = now.log.contains { event in names[event.id].map { !$0.isSubset(of: Set(event.triggeredSensors)) } ?? false }
        if isLost { broken.append("Promise 3: the name of a tripwire that joined an event is gone after a stop") }
        if let flood = was.flood, now.count(of: flood) < was.count(of: flood) { broken.append(EveryOrderKnown.floodsNumber) }
        return broken
    }

    // MARK: 12: a tripwire that stops

    private func tripwireStops() -> [String] {
        let told = kinds.compactMap(Self.tripwireOut)
        guard told.count == 1 else { return ["Promise 12: a tripwire that stops watching is told \(told.count) times"] }
        return told[0] == truth.tripwireOut ? [] : ["Promise 12: another tripwire is said to have stopped than the one that did"]
    }

    private func tripwireWatches() -> [String] {
        let told = kinds.compactMap(Self.tripwireBack)
        guard told.count == 1 else { return ["Promise 12: a tripwire that watches again is told \(told.count) times"] }
        guard told[0].tripwire == before.tripwireOut else { return ["Promise 12: another tripwire is said to watch again than the one that does"] }
        guard let seconds = truth.seconds, abs(told[0].seconds - seconds) > 1 else { return [] }
        return ["Promise 12: a tripwire that was out for \(seconds) seconds is told as out for \(told[0].seconds)"]
    }

    // MARK: 8: Home

    /// Both halves. The log is not opened in these orders but where `unread` says so.
    private func home() -> [String] {
        guard now.phase == .disarmed else { return [] }
        let unread = truth.unread
        if now.homeIsCalm {
            if unread.speaksAgainstCalm { return ["Promise 8: Home sounds calm though something happened"] }
            if unread.disarms > 1 { return ["Promise 8: Home sounds calm though somebody has disarmed more than once"] }   // it may not have been the owner
            if now.home.contains(.noEvents), unread.trips > 0 { return ["Promise 8: Home says that there were no events, and there was a trip"] }
            return !gone.isEmpty ? ["Promise 8: Home sounds calm though entries are gone from the log"] : []
        }
        guard unread.disarms > 0, unread.nothingHappened, !theLogGivesAReason else { return [] }
        return ["Promise 8: a quiet session is over, and Home does not say so"]
    }

    /// An entry that is not quiet. Or a further disarm that nobody has read: somebody who has the PIN may have disarmed and armed again, and Home cannot
    /// know who it was (ADR 0125, decision 2).
    private var theLogGivesAReason: Bool {
        truth.unread.disarms > 1 || now.log.contains { entry in
            switch HomeAfterDisarm.place(of: entry) {
            case nil, .quiet, .neverAsked: false
            default: true
            }
        }
    }
}
