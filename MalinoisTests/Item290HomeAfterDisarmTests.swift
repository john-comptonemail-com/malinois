//
//  Item290HomeAfterDisarmTests.swift
//  MalinoisTests
//
//  BACKLOG item 290 (docs/design/1.17/home-after-disarm.md, ruled by the developer, 2026-12-22 and 2026-12-23; ADR 0125): what Home says
//  of the armed session before, from the event log alone, until that has been opened with the PIN. A false "nothing was recorded" would
//  hide a tampering, so most of these ask what takes the calm line away, and that nobody without the PIN takes any other line away. The
//  screen is in Item290HomeLinesTests. Written before the rules, red at that commit unless marked a guard.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290HomeAfterDisarmTests: XCTestCase {
    private typealias Line = HomeAfterDisarm.Line
    private typealias Place = HomeAfterDisarm.Place

    /// A phone's log as a test writes it, the oldest first.
    private struct Phone {
        private(set) var log: [Event] = []
        private var seen: Set<UUID> = []
        private var session = Event.noArmedSession

        @discardableResult
        mutating func add(_ at: Date, kind: String? = nil, _ change: (inout Event) -> Void = { _ in }) -> Event {
            var event = Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .localOnly, stateChange: kind)
            event.armedSession = session
            change(&event)
            log.append(event)
            return event
        }
        mutating func arm(_ at: Date, _ change: (inout Event) -> Void = { _ in }) {
            add(at, kind: "armed") { $0.armedSession = $0.id.uuidString; change(&$0) }
            session = log.last?.armedSession ?? Event.noArmedSession
        }
        mutating func trip(_ at: Date) { add(at) { $0.triggeredSensors = [.touch] } }
        mutating func disarm(_ at: Date) {
            add(at, kind: "disarmed")
            session = Event.noArmedSession
        }
        /// Malinois was off the screen, closed or restarted; the last two end the session.
        mutating func interrupted(_ at: Date, _ cause: InterruptionCause?, ends: Bool = false) {
            add(at) { $0.interrupted = true; $0.interruptionCause = cause?.rawValue }
            if ends { session = Event.noArmedSession }
        }
        /// An arm that left the screen before it was armed, and how it ended: opened again, or closed.
        mutating func leave(_ at: Date, then end: String? = Event.stayedDisarmedKind, after: TimeInterval = 600) {
            interrupted(at, .backgroundedDuringCountdown)
            if let end { add(at.addingTimeInterval(after), kind: end) }
        }
        mutating func openTheLog() { seen = Set(log.map(\.id)) }
        /// Entries that count as seen though the log was not opened.
        mutating func countAsSeen(_ isSeen: (Event) -> Bool) { seen.formUnion(log.filter(isSeen).map(\.id)) }
        mutating func remove(_ kind: String) { log.removeAll { $0.stateChange == kind } }
        /// Entries that name no armed session, as before 1.14.
        mutating func forgetTheSession(of isForgotten: (Event) -> Bool) {
            for index in log.indices where isForgotten(log[index]) { log[index].armedSession = nil }
        }

        func story(_ state: HomeAfterDisarm.LogState = .whole, seenIsKnown: Bool = true, reArmNotice: Bool = false) -> HomeAfterDisarm {
            HomeAfterDisarm(log: log.reversed(), seen: seenIsKnown ? seen : nil, state: state, reArmNotice: reArmNotice)
        }
        func lines(_ state: HomeAfterDisarm.LogState = .whole) -> [Line] { story(state).lines }
    }

    private static func time(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second)) ?? .distantPast
    }
    /// Monday evening, and Tuesday morning.
    private static let evening = time(21, 22, 1), morning = time(22, 7, 1), now = time(22, 7, 5)

    /// Armed in the evening, picked up `seconds` before the disarm in the morning; `during` is what the night had.
    private func night(pickedUp seconds: TimeInterval? = 14, _ during: (inout Phone) -> Void = { _ in }) -> Phone {
        var phone = Phone()
        phone.arm(Self.evening)
        during(&phone)
        if let seconds { phone.trip(Self.morning.addingTimeInterval(-seconds)) }
        phone.disarm(Self.morning)
        return phone
    }

    private static func isCalm(_ line: Line) -> Bool {
        switch line {
        case .noEvents, .noEventsUntil: true
        default: false
        }
    }

    // MARK: - The one list

    /// Every kind the app writes, spelled out, by its place in the ruled table. Not the app's constants: a change of those is compared with it.
    private static let places: [(place: Place, kinds: [String])] = [
        (.quiet, ["armed", "disarmed", "thermalSerious", "batteryLow20", "batteryLow10", "volumeLow", "iCloudMediaAutoPurged.12.3.1"]),
        (.neverAsked, ["gaLifted", "pinChanged", "reinstalled", "settingsReset", "backupOn", "backupOff", "setAsideDeleted.-.-.-.-",
                       "setAsideDeleted.1772000000.12.3.1", "iCloudMediaPurged.6.37.1",
                       "settingOn.motion", "settingOff.motion", "settingOff.camera", "settingOn.biometricUnlock", "settingOff.requireGuidedAccess",
                       "settingOff.otherDeviceAlerts", "settingOff.jammingResponse", "settingSet.responseMode.stealth",
                       "settingSet.sensitivity.motion.low", "settingSet.gracePeriod.60", "settingSet.cameraReadiness.battery",
                       "settingSet.illumination.off", "settingSet.cloudRetention.months1", "wrongPIN.changePIN",
                       "wrongPIN.deleteSetAside"]),
        (.interrupted, ["resumed.95", "lapsesCapped", "motionStalled", "motionNotBack", "motionRestored.95", "soundUnavailable", "soundRestored",
                        "visionStoodDown", "visionInterrupted", "visionNotStarted", "visionCaptureStuck", "visionRestored.95"]),
        (.cancelled, ["armingCancelled"]),
        (.endedBeforeArming, ["armingInterrupted", "stayedDisarmed"]),
        (.homesOwnNotice, ["reArmSkipped"]),
        (.readTheLog, ["cameraError", "covered", "coversCapped", "voiceOverOn", "assistiveTouchOn", "voiceOverOnWhileArming",
                       "assistiveTouchOnWhileArming", "guidedAccessEnded", "guidedAccessEndedWhileArming", "clockChanged.95", "clockChanged.-7200",
                       "outputConnected.", "outputConnected.AirPods Pro", "sirenElsewhere.", "sirenElsewhere.AirPods Pro", "sirenNotSounded",
                       "sirenNotSoundedNoCause", "signalLossCapped", "networkLost", "networkBack.95",
                       "networkLossesCapped", "iCloudUnreachable", "iCloudReachable.95", "thermalCritical", "storageLow",
                       "sessionRecordsRemoved", "unsyncedRemoved", "uploadAllowanceReached", "countdownLapsesCapped", "iCloudCopiesMissing.12",
                       "iCloudCopiesMissing.12.backupOff", "iCloudDataReset", "iCloudAccountChanged", "iCloudAccountChangedBackupOff",
                       "settingOff.biometricUnlock.changed", "settingOff.biometricUnlock", "wrongPIN.stopReArm",
                       // None of these needs the PIN.
                       "wrongPIN.log", "wrongPIN.settings", "wrongPIN.test", "wrongPIN.arm", "wrongPIN.resume", "restoredFromBackup.1772000000",
                       "signaturesMissing", "signedRecordsGone.3", "signedRecordsGone.1.1772000000.1772000000"])
    ]

    /// Each kind has the place the table gives it, and so has every value of the families whose values the app lists. A kind with none, as a
    /// later version's or a damaged one's, is not quiet. Red: none has a place.
    func testEveryKindHasItsPlaceAndOneWithoutIsNotQuiet() {
        for (place, kinds) in Self.places {
            for kind in kinds {
                XCTAssertEqual(HomeAfterDisarm.place(ofKind: kind), place, kind)
                XCTAssertNotEqual(entry(kind).sensorSummary, Self.unknown, "a control: \(kind) is a kind the app has words for")
            }
        }
        XCTAssertEqual(Set(Self.places.flatMap(\.kinds)).count, Self.places.reduce(0) { $0 + $1.kinds.count }, "a control: each kind once")
        let listed = Event.protectionChangeKinds.union(WrongPINPad.allCases.map(\.kind)).union(Event.OutageEnd.allCases.map { Event.outageEndKind($0, seconds: 5) })
        for kind in listed { XCTAssertNotNil(HomeAfterDisarm.place(ofKind: kind), kind) }
        // The same kinds as the table of every kind has (`Item290RecordTableTests`): one added there needs a place here, and one placed here a row there.
        for kind in (TableRecords.fixedKinds + TableRecords.families).compactMap(\.event.stateChange) {
            XCTAssertNotNil(HomeAfterDisarm.place(ofKind: kind), "in the table, with no place on Home: \(kind)")
        }
        for kind in TableRecords.refused { XCTAssertNil(HomeAfterDisarm.place(ofKind: kind), "a kind no version writes: \(kind)") }
        let fixed = Set(Self.places.flatMap(\.kinds).filter { !$0.contains(".") })
        XCTAssertEqual(fixed.subtracting(TableRecords.fixed), [], "placed on Home, and not in the table")
        for kind in ["aKindOfALaterVersion", "", "Armed", "wrongPIN.disarm", "resumed.0", "settingOff.touch", "clockChanged.0"] {
            XCTAssertNil(HomeAfterDisarm.place(ofKind: kind), kind)
            XCTAssertEqual(HomeAfterDisarm.place(of: entry(kind)), .readTheLog, kind)
        }
    }

    private static let unknown = "Status entry this version of Malinois does not recognize"
    private func entry(_ kind: String?, _ change: (inout Event) -> Void = { _ in }) -> Event {
        var phone = Phone()
        return phone.add(Self.evening, kind: kind, change)
    }

    /// What an entry's kind alone does not say: why Malinois was away, how Motion was armed, and whether an entry of the kinds that are never
    /// asked names an armed session after all. Trips, wrong PINs on the armed screen and signal losses are no entries. Red: no place.
    func testAnEntrysOwnFactsCount() {
        for cause in InterruptionCause.allCases {
            XCTAssertEqual(HomeAfterDisarm.place(of: entry(nil) { $0.interrupted = true; $0.interruptionCause = cause.rawValue }),
                           cause == .backgroundedDuringCountdown ? .leftBeforeArming : .interrupted, "\(cause)")
        }
        for cause in [nil, "aCauseOfALaterVersion"] {
            XCTAssertEqual(HomeAfterDisarm.place(of: entry(nil) { $0.interrupted = true; $0.interruptionCause = cause }), .interrupted)
        }
        for (bar, place) in [(0, Place.quiet), (900_000, .readTheLog), (nil, .readTheLog)] as [(Int?, Place)] {
            let armed = entry("armed") { $0.motionJoltBarMicroG = bar; $0.motionSensitivity = "medium" }
            XCTAssertEqual(HomeAfterDisarm.place(of: armed), place, "Motion's bar \(String(describing: bar))")
        }
        XCTAssertEqual(HomeAfterDisarm.place(of: entry("armed")), .quiet, "Motion off")
        for (session, place) in [(nil, Place.neverAsked), (Event.noArmedSession, .neverAsked), (UUID().uuidString, .readTheLog)] as [(String?, Place)] {
            XCTAssertEqual(HomeAfterDisarm.place(of: entry("settingOff.motion") { $0.armedSession = session }), place, "\(String(describing: session))")
        }
        XCTAssertNil(HomeAfterDisarm.place(of: entry(nil) { $0.triggeredSensors = [.motion] }), "a trip")
        XCTAssertNil(HomeAfterDisarm.place(of: entry(nil) { $0.triggeredSensors = [.touch]; $0.wrongPINCount = 2 }), "a wrong PIN on the armed screen")
        XCTAssertNil(HomeAfterDisarm.place(of: entry(nil)), "a signal loss")
    }

    // MARK: - The calm line

    /// The number is the real one, rounded up, to 30 seconds and no further; past them the event is told by its time. Without any event it says
    /// so. Red: nothing is said.
    func testAQuietNightSaysHowLongBeforeTheDisarmTheFirstEventCame() {
        for (seconds, said) in [(14.0, 14), (0.2, 1), (0, 1), (1, 1), (13.2, 14), (29.2, 30), (30, 30)] {
            XCTAssertEqual(night(pickedUp: seconds).lines(), [.noEventsUntil(seconds: said)], "\(seconds)")
        }
        for seconds in [30.5, 31, 3_600] {
            XCTAssertEqual(night(pickedUp: seconds).lines(), [.firstEvent(Self.morning.addingTimeInterval(-seconds))], "\(seconds)")
        }
        XCTAssertEqual(night(pickedUp: nil).lines(), [.noEvents])
        let several = night { $0.trip(Self.morning.addingTimeInterval(-22)); $0.trip(Self.morning.addingTimeInterval(-3)) }
        XCTAssertEqual(several.lines(), [.noEventsUntil(seconds: 22)], "the first of them")
    }

    /// Each entry that is not quiet takes the calm line away, wherever in the night it is, and what stands instead is the table's; beside a quiet
    /// one the calm line stays. So does it beside one that is never asked. Red: nothing is said.
    func testAnEntryThatIsNotQuietEndsTheCalm() {
        for (place, kinds) in Self.places where ![.cancelled, .endedBeforeArming].contains(place) {
            for kind in kinds where !["armed", "disarmed"].contains(kind) {
                let expected: Line = switch place {
                case .quiet, .neverAsked: .noEventsUntil(seconds: 14)
                case .interrupted: .interrupted
                default: .readTheLog
                }
                let phone = night { $0.add(Self.time(22, 2, 14), kind: kind) { if place == .neverAsked { $0.armedSession = Event.noArmedSession } } }
                XCTAssertEqual(phone.lines(), [expected], kind)
            }
        }
        XCTAssertEqual(night { $0.add(Self.time(22, 2, 14), kind: "aKindOfALaterVersion") }.lines(), [.readTheLog])
        XCTAssertEqual(night { $0.interrupted(Self.time(22, 2, 14), .locked) }.lines(), [.interrupted])
        var gentle = Phone()
        gentle.arm(Self.evening) { $0.motionJoltBarMicroG = 900_000; $0.motionSensitivity = "medium" }
        gentle.disarm(Self.morning)
        XCTAssertEqual(gentle.lines(), [.readTheLog], "armed with Motion less sensitive")
    }

    /// A log put back from a backup, signatures or signed records that are gone, and a wrong PIN on a pad that anybody can reach: none of them needs the
    /// PIN, so each asks for the log to be read, after a quiet night, from before it, and with no night at all, until the log is opened. Not beside a
    /// sentence that asks for it already, and not for another device's copy (the developer, 2026-12-23). Red: they were never asked, and the
    /// calm line stood beside them.
    func testWhatNeedsNoPINAsksForTheLogToBeRead() {
        let calm = Line.noEventsUntil(seconds: 14), first = Self.time(22, 2, 14), later = Self.time(22, 7, 30)
        for kind in ["restoredFromBackup.1772000000", "signaturesMissing", "signedRecordsGone.3", "wrongPIN.log", "wrongPIN.settings", "wrongPIN.test",
                     "wrongPIN.arm", "wrongPIN.resume"] {
            var after = night()
            XCTAssertEqual(after.lines(), [calm], "a control: a quiet night")
            after.add(later, kind: kind)
            XCTAssertEqual(after.lines(), [.readTheLog], "\(kind), after the disarm")
            XCTAssertNotNil(after.story().lastArmed, "\(kind): the first line stays")
            after.openTheLog()
            XCTAssertEqual(after.lines(), [], "\(kind): the log was opened")
            after.add(later.addingTimeInterval(60), kind: kind)
            XCTAssertEqual(after.lines(), [.readTheLog], "\(kind), with no night that nobody has read of")

            var before = Phone()
            before.add(Self.time(21, 21, 0), kind: kind)
            before.arm(Self.evening)
            before.trip(Self.morning.addingTimeInterval(-14))
            before.disarm(Self.morning)
            XCTAssertEqual(before.lines(), [.readTheLog], "\(kind), from before the arm")

            var event = night { $0.trip(first) }
            event.add(later, kind: kind)
            XCTAssertEqual(event.lines(), [.firstEvent(first)], "\(kind): the event's line asks for it already")
            var away = night { $0.interrupted(first, .locked) }
            away.add(later, kind: kind)
            XCTAssertEqual(away.lines(), [.interrupted], "\(kind): so does the interruption's")
            var cancelled = night()
            cancelled.add(later, kind: "armingCancelled")
            cancelled.add(later.addingTimeInterval(60), kind: kind)
            XCTAssertEqual(cancelled.lines(), [.cancelled(later, armedSince: false), .readTheLog], "\(kind): a cancelled countdown's first form does not")

            var copy = night()
            copy.add(later, kind: kind) { $0.sourceDevice = "iPad mini"; $0.armedSession = nil }
            XCTAssertEqual(copy.lines(), [calm], "\(kind), another device's copy")
            for _ in 0..<5 { after.add(later.addingTimeInterval(120), kind: kind) }
            XCTAssertEqual(after.lines(.lacksSome), [.readTheLog], "\(kind), several, in a log that some have dropped out of: once")
        }
        for kind in ["wrongPIN.changePIN", "wrongPIN.deleteSetAside"] {
            var behindThePIN = night()
            behindThePIN.add(later, kind: kind)
            XCTAssertEqual(behindThePIN.lines(), [calm], "\(kind): that pad is reached only behind the PIN")
        }
    }

    /// Entries are known to be missing, and nobody has anything left to read: an empty log after a set-aside, one that was read whole, and one with
    /// another device's copies alone. The log is to be read, and nothing more is said. A log that is whole, or not read, or whose reading is not known, says
    /// nothing, as before. Red: nothing at all was said (astra-117f-10).
    func testALogThatLacksEntriesIsToBeReadThoughNothingInItIsNew() {
        var read = night()
        read.openTheLog()
        var copies = Phone()
        copies.add(Self.evening, kind: "armed") { $0.sourceDevice = "iPad mini"; $0.armedSession = nil }
        copies.add(Self.morning) { $0.triggeredSensors = [.touch]; $0.sourceDevice = "iPad mini"; $0.armedSession = nil }
        for (name, phone) in [("an empty log", Phone()), ("one that was read", read), ("copies alone", copies)] {
            XCTAssertEqual(phone.lines(.lacksSome), [.readTheLog], name)
            XCTAssertNil(phone.story(.lacksSome).lastArmed, "\(name): of which armed session, nobody can say")
            XCTAssertEqual(phone.lines(.whole), [], "\(name), and nothing is missing")
            XCTAssertEqual(phone.lines(.notRead), [], "\(name), not read")
            XCTAssertEqual(phone.story(.lacksSome, seenIsKnown: false).lines, [], "\(name), what was seen is not known")
        }
    }

    /// Where the log cannot tell, nothing calm is said: not yet read, what was seen not known, unread entries gone, the session's start not in
    /// the log, a session with no end in it. Where something is missing the log is to be read. Red: nothing is said where it should be read.
    func testWhereHomeCannotTellItSaysNothingCalm() {
        let quiet = night()
        XCTAssertEqual(quiet.story(seenIsKnown: false), HomeAfterDisarm(log: [], seen: [], state: .whole, reArmNotice: false), "what was seen is not known")
        XCTAssertEqual(quiet.lines(.notRead), [], "the log is not read")
        XCTAssertEqual(quiet.lines(.lacksSome), [.readTheLog], "unread entries are gone")
        var trimmed = quiet
        trimmed.remove("armed")
        XCTAssertEqual(trimmed.lines(), [.readTheLog], "its start is gone")
        XCTAssertNil(trimmed.story().lastArmed)
        var endless = quiet
        endless.arm(Self.time(22, 8, 0))
        XCTAssertEqual(endless.lines(), [.readTheLog], "armed again, with neither a disarm nor a stop")
        XCTAssertNil(endless.story().lastArmed, "the last armed session is not that night's")
        var stopped = endless
        stopped.interrupted(Self.time(22, 9, 0), .terminated, ends: true)
        XCTAssertEqual(stopped.lines(), [.interrupted])
        XCTAssertNil(stopped.story().lastArmed, "nor beside an interruption that was not in it")
        var earlier = Phone()
        earlier.arm(Self.time(20, 22, 0))
        earlier.arm(Self.evening)
        earlier.trip(Self.morning.addingTimeInterval(-14))
        earlier.disarm(Self.morning)
        XCTAssertEqual(earlier.lines(), [.readTheLog], "an earlier armed session with no end")
        var damaged = Phone()
        damaged.arm(Date(timeIntervalSinceReferenceDate: -1e15))
        damaged.disarm(Self.morning)
        XCTAssertNil(damaged.story().lastArmed, "no length that a clock could show")
        var clock = Phone()
        clock.arm(Self.evening)
        clock.trip(Self.time(22, 2, 14))
        clock.add(Self.time(21, 23, 0), kind: "clockChanged.-14400")
        clock.disarm(Self.time(21, 23, 30))
        XCTAssertEqual(clock.lines(), [.firstEvent(Self.time(22, 2, 14))], "the clock was set back: an event dated after the disarm")
    }

    /// A trip in the moment of the disarm is written a step after it, above it in the log: it is the armed session's all the same, and there was an event.
    /// So it is where the trip, the disarm or every entry names no armed session, as before 1.14: an event that is left out of "First event" as the
    /// disarm's own counts for the calm line. Red but for the first: "No events recorded while armed."
    func testAnEventWrittenJustAfterTheDisarmIsStillTheNights() {
        let unnamed: [(which: String, isForgotten: (Event) -> Bool)] = [
            ("none", { _ in false }), ("every entry", { _ in true }), ("the trip", { $0.stateChange == nil }),
            ("the disarm", { $0.stateChange == "disarmed" })
        ]
        for (which, isForgotten) in unnamed {
            var phone = Phone()
            phone.arm(Self.evening)
            let session = phone.log.last?.armedSession
            phone.disarm(Self.morning)
            phone.add(Self.morning.addingTimeInterval(-0.2)) { $0.triggeredSensors = [.motion]; $0.armedSession = session }
            phone.forgetTheSession(of: isForgotten)
            XCTAssertEqual(phone.lines(), [.noEventsUntil(seconds: 1)], "without the armed session's name: \(which)")
        }
        var older = night()
        older.forgetTheSession { _ in true }
        XCTAssertEqual(older.lines(), [.noEventsUntil(seconds: 14)], "a control: an ordinary night with no names")
    }

    /// A wrong PIN on the armed screen, which somebody else may have typed, a signal loss, and a noise that persists.
    private static let noDisarmsOwn: [(what: String, make: (inout Event) -> Void)] = [
        ("a wrong PIN", { $0.triggeredSensors = [.touch]; $0.wrongPINCount = 1 }),
        ("a signal loss", { $0.triggeredSensors = [] }),
        ("a noise that persists", { $0.triggeredSensors = [.audio]; $0.persistentNoise = true })
    ]

    /// The 30 seconds before a disarm are for a pick-up, the hold and the PIN. With one of those three among them none of the events in them is the disarm's
    /// own: Home names the first of all, a touch of some seconds before it too, and asks for the log to be read. So it is where the hold comes after it,
    /// where the session's start is no longer in the log, and where no entry names its armed session, as before 1.14. Red: "No events recorded until 18
    /// seconds before the disarm." (gemini2, G2-1).
    func testAWrongPINASignalLossOrANoiseIsNoPartOfTheDisarm() {
        let at = Self.morning.addingTimeInterval(-18), touch = Self.morning.addingTimeInterval(-24)
        for (what, make) in Self.noDisarmsOwn {
            XCTAssertEqual(night(pickedUp: nil) { $0.add(at, make) }.lines(), [.firstEvent(at)], "\(what), alone")
            let held = night(pickedUp: 6) { $0.add(at, make) }
            XCTAssertEqual(held.lines(), [.firstEvent(at)], "\(what), then the hold")
            XCTAssertEqual(night(pickedUp: 6) { $0.trip(touch); $0.add(at, make) }.lines(), [.firstEvent(touch)], "a touch, then \(what)")
            var trimmed = held
            trimmed.remove("armed")
            XCTAssertEqual(trimmed.lines(), [.firstEvent(at)], "\(what), the session's start gone")
            var unnamed = held
            unnamed.forgetTheSession { _ in true }
            XCTAssertEqual(unnamed.lines(), [.firstEvent(at)], "\(what), no entry with a name")
            var read = held
            read.openTheLog()
            XCTAssertEqual(read.lines(), [], "\(what), once the log was opened")
        }
    }

    /// A guard: what the owner's own handling can bring stays the disarm's own: a touch, a flood, a sudden sound, and a noise that a touch joined. Nor does it
    /// matter what another device recorded in those seconds, or what stood in the log before the phone was armed again.
    func testTheOwnersOwnHandlingStaysTheDisarmsOwn() {
        let at = Self.morning.addingTimeInterval(-18), calm = [Line.noEventsUntil(seconds: 18)]
        let own: [(what: String, make: (inout Event) -> Void)] = [
            ("a touch", { $0.triggeredSensors = [.touch] }), ("a flood", { $0.triggeredSensors = [.motion, .touch]; $0.sustainedCount = 30 }),
            ("a sudden sound", { $0.triggeredSensors = [.audio] }), ("no wrong PIN", { $0.triggeredSensors = [.touch]; $0.wrongPINCount = 0 }),
            ("a noise that a touch joined", { $0.triggeredSensors = [.touch, .audio]; $0.persistentNoise = true })
        ]
        for (what, make) in own { XCTAssertEqual(night(pickedUp: 6) { $0.add(at, make) }.lines(), calm, what) }
        for (what, make) in Self.noDisarmsOwn {
            let copy = night(pickedUp: 18) { $0.add(at.addingTimeInterval(4)) { make(&$0); $0.sourceDevice = "iPad mini"; $0.armedSession = nil } }
            XCTAssertEqual(copy.lines(), calm, "another device's: \(what)")
            var twice = Phone()
            twice.arm(Self.evening)
            twice.add(at.addingTimeInterval(-8), make)
            twice.disarm(at.addingTimeInterval(-5))
            twice.openTheLog()
            twice.arm(at.addingTimeInterval(-2))
            twice.trip(at)
            twice.disarm(Self.morning)
            XCTAssertEqual(twice.lines(), calm, "read, in the armed session before: \(what)")
        }
    }

    /// An event of the last armed session that did not come with its disarm ends the calm, though it counts as seen and the disarm does not. No way to that is
    /// known, since the log opens only behind the PIN, on a disarmed phone; but a night that had an event is never called quiet. One that came with the
    /// disarm counts too. Red: the calm line went by the unread events alone.
    func testAnEventThatCountsAsSeenIsStillTheNights() {
        for (at, said) in [(Self.time(22, 2, 14), Line.readTheLog), (Self.morning.addingTimeInterval(60), .readTheLog),
                           (Self.morning.addingTimeInterval(-22), .noEventsUntil(seconds: 22))] {
            var phone = night { if at < Self.morning { $0.trip(at) } }
            if at > Self.morning { phone.trip(at) }   // written a step after the disarm, with the clock changed
            phone.countAsSeen { $0.startDate == at }
            XCTAssertEqual(phone.lines(), [said], "\(at)")
        }
    }

    /// Another device's entries, and those that came back from iCloud, tell of another night. Red: nothing is said.
    func testOnlyThisPhonesOwnEntriesCount() {
        let phone = night { phone in
            for kind in [nil, "covered", "armingCancelled", "disarmed", "armed"] {
                phone.add(Self.time(22, 2, 14), kind: kind) { $0.sourceDevice = "iPad mini"; $0.armedSession = nil }
            }
        }
        XCTAssertEqual(phone.lines(), [.noEventsUntil(seconds: 14)])
    }

    // MARK: - An event, an interruption

    /// The first unread event is told, whichever armed session it is of: whoever has the PIN and disarms and arms again leaves the event of
    /// their own disarm. Beside it that monitoring was interrupted, where it was; both ask for the log already. Red: nothing is said.
    func testTheFirstUnreadEventOfAnySessionIsTold() {
        let first = Self.time(22, 2, 8)
        var phone = Phone()
        phone.arm(Self.evening)
        phone.trip(first)
        phone.disarm(Self.time(22, 2, 8, 20))
        XCTAssertEqual(phone.lines(), [.noEventsUntil(seconds: 20)], "their own disarm, as they see it")
        phone.arm(Self.time(22, 2, 31))
        phone.trip(Self.time(22, 3, 10))
        phone.trip(Self.morning.addingTimeInterval(-9))
        phone.disarm(Self.morning)
        XCTAssertEqual(phone.lines(), [.firstEvent(first)])
        XCTAssertEqual(phone.story().lastArmed, DateInterval(start: Self.time(22, 2, 31), end: Self.morning), "of the later one: its start tells it")
        phone.openTheLog()
        XCTAssertEqual(phone.story(), HomeAfterDisarm(log: [], seen: [], state: .whole, reArmNotice: false), "the log was opened")

        var silent = Phone()   // with VoiceOver on, say, no disarm leaves an event of its own
        silent.arm(Self.evening)
        silent.disarm(Self.time(22, 2, 10))
        XCTAssertEqual(silent.lines(), [.noEvents], "their own disarm, as they see it")
        silent.arm(Self.time(22, 2, 31))
        silent.disarm(Self.morning)
        XCTAssertEqual(silent.lines(), [.readTheLog], "two disarms, and no event of the first")

        let both = night { $0.trip(first); $0.interrupted(Self.time(22, 3, 0), .backgrounded); $0.add(Self.time(22, 3, 1), kind: "covered") }
        XCTAssertEqual(both.lines(), [.firstEvent(first), .interrupted])
        var stopped = Phone()
        stopped.arm(Self.evening)
        stopped.trip(first)
        stopped.interrupted(Self.time(22, 3, 0), .terminated, ends: true)
        XCTAssertEqual(stopped.lines(), [.firstEvent(first), .interrupted], "no disarm: every event counts")
    }

    // MARK: - An arm that came to nothing

    /// A cancelled countdown stands in place of the calm line, whether the log was read before or not, and beside the others; what else the night
    /// had is asked for beside it. Once armed again it asks for the log itself. Red: nothing is said.
    func testACancelledCountdownIsTold() {
        let at = Self.time(22, 8, 10), cancelled = Line.cancelled(at, armedSince: false)
        for read in [false, true] {
            var phone = night()
            if read { phone.openTheLog() }
            phone.add(at, kind: "armingCancelled")
            XCTAssertEqual(phone.lines(), [cancelled], "read before: \(read)")
            phone.arm(Self.time(22, 9, 0))
            phone.disarm(Self.time(22, 12, 0))
            // The first night's own pick-up is an event as any other from then on.
            let first: [Line] = read ? [] : [.firstEvent(Self.morning.addingTimeInterval(-14))]
            XCTAssertEqual(phone.lines(), first + [.cancelled(at, armedSince: true)], "armed again, read before: \(read)")
        }
        var covered = night { $0.add(Self.time(22, 2, 14), kind: "covered") }
        covered.add(at, kind: "armingCancelled")
        XCTAssertEqual(covered.lines(), [cancelled, .readTheLog])
        var tripped = night { $0.trip(Self.time(22, 2, 14)); $0.interrupted(Self.time(22, 3, 0), .locked) }
        tripped.add(at, kind: "armingCancelled")
        XCTAssertEqual(tripped.lines(), [.firstEvent(Self.time(22, 2, 14)), .interrupted, cancelled])
    }

    /// The start of an armed session can be missing from the log while its disarm is there, which shows too that the phone was monitored. What came to
    /// nothing before it no longer says otherwise, whatever the store knows of its log; what came to nothing after it does. Red: "Nothing has been
    /// monitored since." and "Nothing was monitored from … until now" stood over that disarm.
    func testALaterDisarmShowsThatThePhoneWasMonitoredSince() {
        let at = Self.time(21, 20, 10), later = Self.time(22, 8, 10)
        let begun: [(name: String, told: Line, write: (inout Phone) -> Void)] = [
            ("a cancelled countdown", .cancelled(at, armedSince: true), { $0.add(at, kind: "armingCancelled") }),
            ("a departure, opened again", .readTheLog, { $0.leave(at) }),
            ("a departure, closed", .readTheLog, { $0.leave(at, then: "armingInterrupted") }),
            ("a departure with nothing after it", .readTheLog, { $0.leave(at, then: nil) })
        ]
        for (name, told, write) in begun {
            var phone = Phone()
            write(&phone)
            phone.arm(Self.evening)
            phone.trip(Self.morning.addingTimeInterval(-14))
            phone.disarm(Self.morning)
            XCTAssertEqual(phone.lines(), [told], "a control: \(name), with the start in the log")
            phone.remove("armed")
            for state in [HomeAfterDisarm.LogState.whole, .lacksSome] { XCTAssertEqual(phone.lines(state), [told], "\(name), \(state)") }
            phone.add(later, kind: "armingCancelled")
            XCTAssertEqual(phone.lines(), [.cancelled(later, armedSince: false), .readTheLog], "\(name), and a countdown cancelled after the disarm")
        }
    }

    /// Malinois left the screen before it was armed and stays disarmed, opened again or closed: since when nothing was monitored, in place of the
    /// calm line. Armed after all, now or later, or past the departures that have an entry, the log is to be read. Red: nothing is said.
    func testAnArmThatLeftTheScreenIsTold() {
        let at = Self.time(22, 23, 42), left = Line.leftBeforeArming(at)
        for end in ["stayedDisarmed", "armingInterrupted", nil] {
            var unread = night()
            unread.leave(at, then: end)
            XCTAssertEqual(unread.lines(), [left], "\(end ?? "nothing yet"), in place of the calm line")
            var phone = night()
            phone.openTheLog()
            phone.leave(at, then: end)
            XCTAssertEqual(phone.lines(), [left], "\(end ?? "nothing yet")")
            phone.arm(Self.time(23, 9, 0))
            phone.disarm(Self.time(23, 12, 0))
            XCTAssertEqual(phone.lines(), [.readTheLog], "armed again, \(end ?? "nothing yet")")
        }
        var tripped = night { $0.trip(Self.time(22, 2, 14)) }
        tripped.leave(at)
        XCTAssertEqual(tripped.lines(), [.firstEvent(Self.time(22, 2, 14)), left])
        var covered = night { $0.add(Self.time(22, 2, 14), kind: "covered") }
        covered.leave(at)
        XCTAssertEqual(covered.lines(), [left, .readTheLog])

        var inTime = Phone()
        inTime.leave(at, then: nil)
        inTime.arm(at.addingTimeInterval(40))
        inTime.disarm(at.addingTimeInterval(4_000))
        XCTAssertEqual(inTime.lines(), [.readTheLog], "back in time, and armed")
        var given = Phone()
        given.leave(at, then: "armingCancelled", after: 10)
        XCTAssertEqual(given.lines(), [.cancelled(at.addingTimeInterval(10), armedSince: false), .readTheLog], "back in time, and cancelled")
        for kind in ["countdownLapsesCapped", "armingInterrupted"] {
            var phone = night()
            phone.add(at, kind: kind)
            XCTAssertEqual(phone.lines(), [.readTheLog], "\(kind) alone has no time of leaving")
        }
    }

    /// What followed a departure is found by its place among this phone's own rows, never by its time: with the clock set back meanwhile "stays disarmed" is
    /// dated hours before its departure. Another device's copies and this phone's rows that are placed by their time can stand between the two. A guard.
    func testWhatFollowedADepartureIsFoundByItsPlace() {
        let at = Self.time(22, 23, 42)
        for end in ["stayedDisarmed", "armingInterrupted"] {
            for setBack in [-7_200, 600] as [TimeInterval] {
                var phone = Phone()
                phone.leave(at, then: nil)
                for kind in ["armed", "disarmed", "armingCancelled", "stayedDisarmed", nil] {
                    phone.add(at.addingTimeInterval(60), kind: kind) { $0.sourceDevice = "iPad mini"; $0.armedSession = nil }
                }
                phone.add(at.addingTimeInterval(90), kind: "thermalSerious")
                phone.add(at.addingTimeInterval(setBack), kind: end)
                XCTAssertEqual(phone.lines(), [.leftBeforeArming(at)], "\(end), \(setBack) s after it by the clock")
                phone.add(at.addingTimeInterval(setBack + 30), kind: "settingsReset")
                XCTAssertEqual(phone.lines(), [.leftBeforeArming(at)], "\(end), and a settings reset")
                phone.add(at.addingTimeInterval(setBack + 60), kind: "signedRecordsGone.3")
                XCTAssertEqual(phone.lines(), [.leftBeforeArming(at), .readTheLog], "\(end), and a line of the signer's")
            }
            for (between, also) in [("settingsReset", []), ("cameraError", [.readTheLog]), ("wrongPIN.log", [.readTheLog])] as [(String, [Line])] {
                var phone = Phone()
                phone.leave(at, then: nil)
                phone.add(at.addingTimeInterval(60), kind: between)
                phone.add(at.addingTimeInterval(600), kind: end)
                XCTAssertEqual(phone.lines(), [.leftBeforeArming(at)] + also, "\(between) between the departure and \(end)")
            }
        }
    }

    /// After a stop the automatic re-arm comes first, and a departure during its countdown is not one of an arm the owner started: it goes on by itself.
    /// Malinois closed meanwhile, the next start waits for Pro's answer or for the PIN's recovery, and nothing follows the departure yet. Home
    /// asks for the log to be read. Once the re-arm was stopped with the PIN or left out, the next arm is the owner's; and so is one that has "stays
    /// disarmed" after it, whatever came before, since a re-arm never has. Red: a re-arm's departure was told as the owner's.
    func testAReArmsDepartureIsNotToldAsTheOwners() {
        let stop = Self.time(22, 2, 14), left = Self.time(22, 2, 30), next = Self.time(22, 8, 0)
        func stopped(read: Bool = false) -> Phone {
            var phone = Phone()
            phone.arm(Self.evening)
            phone.interrupted(stop, .terminated, ends: true)
            if read { phone.openTheLog() }
            return phone
        }
        var waits = stopped()
        waits.leave(left, then: nil)
        XCTAssertEqual(waits.lines(), [.interrupted], "the stop's line asks for the log already")
        var alone = stopped(read: true)
        alone.leave(left, then: nil)
        XCTAssertEqual(alone.lines(), [.readTheLog], "the stop was read before")
        alone.interrupted(left.addingTimeInterval(60), .rebooted)
        XCTAssertEqual(alone.lines(), [.interrupted], "and a restart while it waited")
        for kind in ["armingCancelled", "reArmSkipped"] {
            var owners = stopped(read: true)
            owners.add(left, kind: kind)
            owners.openTheLog()
            owners.leave(next, then: nil)
            XCTAssertEqual(owners.lines(), [.leftBeforeArming(next)], "\(kind): the next arm is the owner's")
        }
        for end in ["stayedDisarmed", "armingInterrupted"] {
            var owners = stopped(read: true)
            owners.leave(next, then: end)
            XCTAssertEqual(owners.lines(), [.leftBeforeArming(next)], "\(end): only an arm the owner started has it")
        }
        var skipped = stopped(read: true)
        skipped.leave(left, then: "reArmSkipped")
        XCTAssertEqual(skipped.story(reArmNotice: true).lines, [.readTheLog], "a re-arm's departure, and the next one left out")
    }

    /// ARM, Cancel, a lock and a close need no PIN. Whatever of them follows, in whatever order, a line that says that nothing is monitored stays,
    /// with its time, until the phone is armed; then the log is to be read. Red: nothing is said.
    func testNobodyWithoutThePINTakesALineAwayOrMovesItsTime() {
        let at = Self.time(22, 23, 42)
        let begun: [(name: String, line: Line, write: (inout Phone) -> Void)] = [
            ("a cancelled countdown", .cancelled(at, armedSince: false), { $0.add(at, kind: "armingCancelled") }),
            ("left before it was armed", .leftBeforeArming(at), { $0.leave(at) })
        ]
        let later: [(name: String, write: (inout Phone, Date) -> Void)] = [
            ("ARM and Cancel", { $0.add($1, kind: "armingCancelled") }),
            ("ARM and a lock", { $0.leave($1) }),
            ("ARM and a close", { $0.add($1, kind: "armingInterrupted") }),
            ("ARM, a lock and a close", { $0.leave($1, then: "armingInterrupted") }),
            ("ARM, a lock, back in time, Cancel", { $0.leave($1, then: "armingCancelled") }),
            ("a wrong PIN", { $0.add($1, kind: "wrongPIN.log") }),
            ("nothing", { _, _ in })
        ]
        for (name, line, write) in begun {
            for (first, doFirst) in later {
                for (second, doSecond) in later {
                    var phone = night()
                    write(&phone)
                    doFirst(&phone, at.addingTimeInterval(7_200))
                    doSecond(&phone, at.addingTimeInterval(14_400))
                    XCTAssertTrue(phone.lines().contains(line), "\(name), then \(first), then \(second): \(phone.lines())")
                    XCTAssertFalse(phone.lines().contains(where: Self.isCalm))
                    phone.arm(at.addingTimeInterval(20_000))
                    phone.interrupted(at.addingTimeInterval(20_100), .terminated, ends: true)
                    XCTAssertFalse(phone.lines().contains(where: Self.isCalm), "\(name), then armed and closed: \(phone.lines())")
                    phone.openTheLog()
                    XCTAssertEqual(phone.lines(), [], "the PIN takes them all")
                }
            }
        }
    }

    /// From the fifth cancelled countdown of a run on, one entry counts the later ones and its end moves with them: Home says when the first was, its
    /// start, or "since" would leave out the time between. Red: nothing is said.
    func testTheTimeOfACancelledCountdownIsItsEntrysStart() {
        let at = Self.time(22, 8, 10)
        var phone = night()
        phone.openTheLog()
        phone.add(at, kind: "armingCancelled") { $0.cancelCount = 7; $0.endDate = at.addingTimeInterval(480) }
        XCTAssertEqual(phone.lines(), [.cancelled(at, armedSince: false)])
        phone.arm(Self.time(22, 9, 0))
        phone.disarm(Self.time(22, 12, 0))
        XCTAssertEqual(phone.lines(), [.cancelled(at, armedSince: true)])
    }

    /// Six hundred phones on which anything happened in any order, each looked at after every step, with what is true kept beside the log: a sentence
    /// that says that nothing was monitored since stands only where the phone was not armed since, from the first unread one of its kind,
    /// and is there whenever it is true; the calm line stands only after a night in which nothing else was recorded, with everything before it
    /// read. Red: nothing is said.
    func testEverySentenceIsTrueWhateverHappenedInWhateverOrder() {
        var random = Seeded(state: 290), said = Set<String>()
        for number in 0..<600 {
            var phone = Phone(), truth = Truth(), now = Self.evening, story = [String]()
            for _ in 0..<Int.random(in: 1...7, using: &random) {
                now += TimeInterval(Int.random(in: 60...20_000, using: &random))
                switch Int.random(in: 0..<9, using: &random) {
                case 0, 1, 2, 3:
                    let had = ["nothing", "nothing", "an event", "a covered screen"].randomElement(using: &random) ?? ""
                    story.append("a night with \(had)")
                    truth.armed()
                    phone.arm(now)
                    if had == "an event" { phone.trip(now + 300); truth.event(now + 300) }
                    if had == "a covered screen" { phone.add(now + 300, kind: "covered"); truth.isUnquiet = true }
                    now += 5_000
                    phone.trip(now - 12)
                    phone.disarm(now)
                    truth.disarmed(pickedUp: now - 12)
                case 4, 5:
                    story.append("ARM and Cancel")
                    phone.add(now, kind: "armingCancelled")
                    truth.cancelled = truth.cancelled ?? now
                case 6, 7:
                    story.append("ARM and a lock")
                    phone.leave(now, then: Bool.random(using: &random) ? "stayedDisarmed" : "armingInterrupted", after: 30)
                    truth.left = truth.left ?? now
                    now += 30
                default:
                    story.append("the log opened")
                    phone.openTheLog()
                    truth = Truth()
                }
                let lines = phone.lines(), what = "\(number): \(story.joined(separator: ", ")): \(lines)"
                XCTAssertEqual(lines.filter { if case .cancelled(_, armedSince: false) = $0 { true } else { false } },
                               truth.cancelled.map { [.cancelled($0, armedSince: false)] } ?? [], what)
                XCTAssertEqual(lines.filter { if case .leftBeforeArming = $0 { true } else { false } }, truth.left.map { [.leftBeforeArming($0)] } ?? [], what)
                XCTAssertEqual(lines.filter { if case .firstEvent = $0 { true } else { false } }, truth.firstEvent.map { [.firstEvent($0)] } ?? [], what)
                XCTAssertEqual(lines.filter(Self.isCalm), truth.isCalm ? [.noEventsUntil(seconds: 12)] : [], what)
                XCTAssertEqual(lines.isEmpty, truth == Truth(), what)
                lines.forEach { said.insert(String("\($0)".prefix(9))) }
            }
        }
        XCTAssertEqual(said.count, 5, "a control: the calm line, an event, a cancelled countdown, a departure and the log to be read all came up: \(said)")
    }

    /// What is true of a phone since its log was opened, kept beside the log.
    private struct Truth: Equatable {
        /// The first since the phone was last armed.
        var cancelled: Date?, left: Date?
        /// The first event but the last disarm's own.
        private(set) var firstEvent: Date?
        private var pickedUp: Date?
        /// Something else that nobody has read.
        var isUnquiet = false

        var isCalm: Bool { pickedUp != nil && firstEvent == nil && !isUnquiet && cancelled == nil && left == nil }

        mutating func armed() {
            if let pickedUp { event(pickedUp) }   // an earlier disarm's own event is one as any other
            if cancelled != nil || left != nil { isUnquiet = true }
            (pickedUp, cancelled, left) = (nil, nil, nil)
        }
        mutating func event(_ at: Date) { firstEvent = firstEvent ?? at }
        mutating func disarmed(pickedUp at: Date) { pickedUp = at }
    }

    /// The same numbers at every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Home has a notice of its own on a re-arm that was left out; while that is up nothing is added, and nothing calm said. Gone with the next arm,
    /// the log is to be read. Red: nothing is said without it.
    func testAReArmLeftOutHasHomesOwnNotice() {
        var phone = night()
        phone.add(Self.time(22, 8, 0), kind: "reArmSkipped")
        XCTAssertEqual(phone.story(reArmNotice: true).lines, [], "in place of the calm line")
        XCTAssertEqual(phone.story(reArmNotice: false).lines, [.readTheLog])
    }

    // MARK: - The words

    /// The approved words, whole; a time has its day when that isn't today. Red: no words.
    func testTheWords() {
        func said(_ line: Line) -> String { line.words(asOf: Self.now).replacingOccurrences(of: "\u{202F}", with: " ") }
        XCTAssertEqual(said(.noEventsUntil(seconds: 14)), "No events recorded until 14 seconds before the disarm.")
        XCTAssertEqual(said(.noEventsUntil(seconds: 1)), "No events recorded until 1 second before the disarm.")
        XCTAssertEqual(said(.noEvents), "No events recorded while armed.")
        XCTAssertEqual(said(.firstEvent(Self.time(22, 2, 14))), "First event at 2:14 AM. Read every entry in the Event Log.")
        XCTAssertEqual(said(.firstEvent(Self.time(21, 23, 14))), "First event at Mon 11:14 PM. Read every entry in the Event Log.")
        XCTAssertEqual(said(.interrupted), "Monitoring was interrupted while armed. Read every entry in the Event Log.")
        XCTAssertEqual(said(.cancelled(Self.time(22, 6, 10), armedSince: false)), "Countdown cancelled at 6:10 AM. Nothing has been monitored since.")
        XCTAssertEqual(said(.cancelled(Self.time(22, 6, 10), armedSince: true)), "Countdown cancelled at 6:10 AM. Read every entry in the Event Log.")
        XCTAssertEqual(said(.leftBeforeArming(Self.time(21, 23, 42))),
                       "Nothing was monitored from Mon 11:42 PM until now: Malinois left the screen before it was armed.")
        XCTAssertEqual(Line.leftBeforeArming(Self.evening).advice, "To prevent this, arm under Guided Access with Side Button off in its Options.")
        XCTAssertEqual(said(.readTheLog), "Read every entry in the Event Log.")
        let last = DateInterval(start: Self.evening, end: Self.morning)
        XCTAssertEqual(HomeAfterDisarmLines.lastArmedWords(last, asOf: Self.now).replacingOccurrences(of: "\u{202F}", with: " "),
                       "Last armed Mon 10:01 PM – 7:01 AM · 9:00:00")
        let lines: [Line] = [.noEventsUntil(seconds: 3), .noEvents, .firstEvent(Self.morning), .interrupted, .cancelled(Self.morning, armedSince: false),
                             .cancelled(Self.morning, armedSince: true), .leftBeforeArming(Self.morning), .readTheLog]
        XCTAssertEqual(lines.map(\.warns), [false, false, false, true, true, true, true, false], "orange: nothing was monitored for a time")
        for line in lines {
            XCTAssertNotNil(UIImage(systemName: line.icon), "\(line): an SF Symbol this iOS has")
            // Anybody can read Home (item 221's ruling 4, item 245).
            for word in SensorType.allCases.map(\.displayName) + ["tripwire", "photo", "clip", "PIN", "nobody"] {
                XCTAssertFalse((line.words(asOf: Self.now) + (line.advice ?? "")).localizedCaseInsensitiveContains(word), "\(line) says \(word)")
            }
        }
    }
}
