//
//  Item290HomeLinesTests.swift
//  MalinoisTests
//
//  BACKLOG item 290 (docs/design/1.17/home-after-disarm.md; ADR 0125): Home's lines on the armed session before, on the real Home, from an
//  engine that armed, tripped, left the screen, was cancelled and disarmed. The rules by themselves are in Item290HomeAfterDisarmTests.
//  Written before the change, red at that commit unless marked a guard.
//

import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290HomeLinesTests: XCTestCase {
    private static let read = "Read every entry in the Event Log."
    private static let interrupted = "Monitoring was interrupted while armed. Read every entry in the Event Log."
    private static let advice = "To prevent this, arm under Guided Access with Side Button off in its \(EndingGuidedAccess.settingsButton())."

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290HomeLines")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func phone(_ store: EventStore? = nil, grace: Int = 0) -> Item290ArmedPhone {
        let phone = Item290ArmedRig.phone(store: store) { $0.gracePeriodSeconds = grace }
        phone.store.completeRestore()
        return phone
    }

    private func home(_ phone: Item290ArmedPhone) -> some View {
        HomeView().environmentObject(phone.engine).environmentObject(phone.settings).environmentObject(phone.engine.cloud)
            .environmentObject(phone.store).environmentObject(CameraController())
    }

    /// Home's texts, with iOS's narrow space before "AM" as a plain one.
    private func shown(_ phone: Item290ArmedPhone) throws -> [String] {
        try shownOnScreen(home(phone)).shown.map { $0.replacingOccurrences(of: "\u{202F}", with: " ") }
    }

    private func clock(_ time: Date) -> String {
        time.clockWithItsDay(asOf: Date()).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// The Event Log opened behind its PIN, and closed.
    private func openTheLog(_ phone: Item290ArmedPhone) {
        for open in [true, false] {
            HomeView.eventLogPresentation(.init(get: { !open }, set: { _ in }), store: phone.store).wrappedValue = open
        }
    }

    private func trip(_ phone: Item290ArmedPhone) {
        let before = phone.store.events.count
        phone.engine.handleTrip(.touch)
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.store.events.count > before && !phone.engine.tripResponder.isHandlingTrigger }, timeout: 5),
                      "the trip's event - a control")
    }

    /// The hold's own event, then the disarm: how many seconds before it the event came, and when the armed session was. Closed and opened
    /// again, Home says the same from the log, and once the log was opened behind its PIN the first line alone is left. Red: the first line alone, and
    /// after a new start not even that.
    func testHomeSaysHowQuietTheNightWasUntilTheLogIsOpened() throws {
        let phone = phone()
        Item290ArmedRig.arm(phone)
        trip(phone)
        phone.engine.disarm()
        let words = try shown(phone)
        let said = try XCTUnwrap(words.first { $0.hasPrefix("No events recorded until ") }, "\(words)")
        XCTAssertNotNil(said.wholeMatch(of: /No events recorded until (1 second|[2-9] seconds) before the disarm\./), said)
        let last = try XCTUnwrap(phone.engine.lastArmedInterval), first = "Last armed \(clock(last.start)) – \(clock(last.end)) · "
        XCTAssertTrue(words.contains { $0.hasPrefix(first) }, "\(words)")
        XCTAssertTrue(words.contains("Event Log (1 new)"), "a control: the disarm's own event counts as new: \(words)")

        let again = self.phone(EventStore())
        XCTAssertNil(again.engine.lastArmedInterval, "a control: the new start knows of no armed session")
        let later = try shown(again)
        XCTAssertTrue(later.contains(said) && later.contains { $0.hasPrefix(first) }, "from the log: \(later)")
        openTheLog(again)
        XCTAssertFalse(try shown(again).contains { $0.hasPrefix("No events recorded") })
        openTheLog(phone)
        let after = try shown(phone)
        XCTAssertFalse(after.contains { $0.hasPrefix("No events recorded") }, "\(after)")
        XCTAssertTrue(after.contains { $0.hasPrefix(first) }, "the first line stays: \(after)")
    }

    /// A wrong PIN on the armed screen, and seconds later the right one: Home does not say how quiet the time before was, but when the first event came, and asks
    /// for the log to be read. Red: "No events recorded until 1 second before the disarm." (gemini2, G2-1).
    func testAWrongPINRightBeforeTheDisarmAsksForTheLog() throws {
        let phone = phone()
        Item290ArmedRig.arm(phone)
        trip(phone)
        let first = try XCTUnwrap(phone.store.events.first { $0.triggeredSensors == [.touch] }?.startDate, "a control: the touch before it")
        phone.engine.noteWrongDisarmPIN()
        XCTAssertTrue(Item290ArmedRig.pump(until: { phone.store.events.contains { $0.wrongPINCount == 1 } && !phone.engine.tripResponder.isHandlingTrigger },
                                           timeout: 5), "a control: the wrong PIN's event")
        phone.engine.disarm()
        let words = try shown(phone)
        XCTAssertTrue(words.contains("First event at \(clock(first)). \(Self.read)"), "\(words)")
        XCTAssertFalse(words.contains { $0.hasPrefix("No events recorded") }, "\(words)")
        openTheLog(phone)
        XCTAssertFalse(try shown(phone).contains { $0.hasPrefix("First event at") })
    }

    /// Two armed sessions and nobody has opened the log: Home says that the phone was disarmed twice, in one notice with why it asks for the log, until the log is
    /// opened. After the first alone it says nothing of that. Red: the number stood nowhere.
    func testHomeSaysHowOftenThePhoneWasDisarmed() throws {
        let phone = phone()
        Item290ArmedRig.arm(phone)
        phone.engine.disarm()
        XCTAssertFalse(try shown(phone).contains { $0.contains("Disarmed") }, "one - a control")
        Item290ArmedRig.arm(phone)
        phone.engine.disarm()
        let words = try shown(phone)
        XCTAssertTrue(words.contains("Disarmed twice since the Event Log was last opened. " + Self.read), "\(words)")
        openTheLog(phone)
        XCTAssertFalse(try shown(phone).contains { $0.contains("Disarmed") }, "the log was opened")
    }

    /// The phone's clock was set back past the arm: the disarm is dated before it. Home then has no first line, on this run as after a new start, and never a
    /// time at which nobody disarmed. An armed session of no length, or of an hour, has one. Red: the arm's time stood for the disarm's.
    func testADisarmDatedBeforeItsArmHasNoFirstLine() throws {
        let armed = Date().addingTimeInterval(-7_200), nothingSaid = HomeAfterDisarm(log: [], seen: [], state: .whole, reArmNotice: false)
        for length in [-600, -0.5] as [TimeInterval] {
            let disarmed = armed.addingTimeInterval(length)
            XCTAssertNil(HomeAfterDisarmLines.lastArmed((start: armed, end: disarmed), nothingSaid), "\(length) s")
            let log = [(disarmed, "disarmed"), (armed, "armed")].map {
                Event(startDate: $0, endDate: $0, triggeredSensors: [], cloudSyncState: .localOnly, stateChange: $1)
            }
            let story = HomeAfterDisarm(log: log, seen: [], state: .whole, reArmNotice: false)
            XCTAssertFalse(story.lines.isEmpty, "a control: the log has that armed session")
            XCTAssertNil(HomeAfterDisarmLines.lastArmed(nil, story), "\(length) s, after a new start")
        }
        for length in [0, 3_600] as [TimeInterval] {
            let last = try XCTUnwrap(HomeAfterDisarmLines.lastArmed((start: armed, end: armed.addingTimeInterval(length)), nothingSaid))
            XCTAssertEqual(last, DateInterval(start: armed, duration: length))
        }
    }

    /// A damaged log was set aside, and then came a quiet night. Nobody may have read what stood in that log, so Home asks for the log to be read, after a
    /// close and a new start as before it, until the log is opened. The next night is calm again. Red: calm after the new start.
    func testALogThatWasSetAsideAsksForTheLogUntilItIsOpened() throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a log".utf8).write(to: root.appendingPathComponent("events.json"))
        func quietNight(_ phone: Item290ArmedPhone) {
            Item290ArmedRig.arm(phone)
            trip(phone)
            phone.engine.disarm()
        }
        func isCalm(_ words: [String]) -> Bool { words.contains { $0.hasPrefix("No events recorded") } }
        let first = phone()
        XCTAssertTrue(first.store.logWasQuarantined, "a control: set aside at this start")
        quietNight(first)
        var words = try shown(first)
        XCTAssertTrue(words.contains(Self.read) && !isCalm(words), "\(words)")
        first.store.drainIOForTesting()

        let again = phone(EventStore())
        XCTAssertTrue(again.store.hasReadTheLog, "a control: this start read the fresh log")
        words = try shown(again)
        XCTAssertTrue(words.contains(Self.read) && !isCalm(words), "after a new start: \(words)")
        openTheLog(again)
        quietNight(again)
        words = try shown(again)
        XCTAssertTrue(isCalm(words) && !words.contains(Self.read), "a night after the log was opened: \(words)")
    }

    /// Before anything new is recorded too (astra-117f-10): right after the set-aside, after a new start, and with another device's copies alone. The line goes
    /// with the opening of the log, also where a mark from before says that unread entries dropped out: the header, which tells of that and takes the mark
    /// away, is not drawn over an empty log. It is told all the same, once the log has an entry again. Red: Home said nothing but its notice on the backup.
    func testALogSetAsideAsksForTheLogBeforeAnythingIsRecorded() throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting), dropped = root.appendingPathComponent(LogOpenings.droppedFileName)
        for unreadHadDropped in [false, true] {
            let when = unreadHadDropped ? ", unread entries had dropped out before" : ""
            try? FileManager.default.removeItem(at: root)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data("not a log".utf8).write(to: root.appendingPathComponent("events.json"))
            if unreadHadDropped { try Data().write(to: dropped) }
            let first = phone()
            XCTAssertTrue(first.store.logWasQuarantined && first.store.events.isEmpty, "a control: set aside, and nothing recorded since")
            XCTAssertTrue(try shown(first).contains(Self.read), "right after the set-aside\(when)")
            first.store.drainIOForTesting()

            let again = phone(EventStore())
            XCTAssertTrue(again.store.acceptsWrites && !again.store.logWasQuarantined && again.store.events.isEmpty, "a control: a new start, still with no log")
            XCTAssertTrue(try shown(again).contains(Self.read), "after a new start\(when)")
            openTheLog(again)
            XCTAssertFalse(try shown(again).contains(Self.read), "the log was opened\(when)")
            again.store.drainIOForTesting()

            let later = phone(EventStore())
            XCTAssertFalse(try shown(later).contains(Self.read), "nor after another start\(when)")
            Item290ArmedRig.arm(later)
            later.engine.disarm()
            XCTAssertEqual(try shown(later).contains(Self.read), unreadHadDropped, "with an entry in the log again\(when)")
            later.store.drainIOForTesting()
        }
        try FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a log".utf8).write(to: root.appendingPathComponent("events.json"))
        let copies = phone(), at = Date().addingTimeInterval(-600)
        copies.store.mergeFromCloud([Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .synced, sourceDevice: "iPad mini")])
        XCTAssertEqual(copies.store.events.map(\.isMirrored), [true], "a control: another device's copy alone")
        XCTAssertTrue(try shown(copies).contains(Self.read), "with copies alone")
        openTheLog(copies)
        XCTAssertFalse(try shown(copies).contains(Self.read), "with copies alone, the log was opened")
    }

    /// Stands for the phone's lock.
    private final class Lock: @unchecked Sendable {
        var unlocked = false
    }

    /// iOS can start Malinois before the first unlock after a restart, when the preferences read as empty and the log waits: the two marks of missing entries,
    /// a log set aside and a journal that could not be read, are read again at the unlock (mythos-117f-1). A quiet night in that same run is not called
    /// quiet. What the start had read already is never taken back. Red: "No events recorded until 1 second before the disarm."
    func testAMarkThatTheStartCouldNotReadIsReadAtTheUnlock() throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting), files = FileManager.default, defaults = UserDefaults.standard
        let keys = ["com.malinois.recovery.logSetAsideUnread", "com.malinois.recovery.journalDamageUnseen"]
        defer { for key in keys { defaults.removeObject(forKey: key) } }
        func sealedStart() throws -> (phone: Item290ArmedPhone, unlock: () throws -> Void) {
            try? files.removeItem(at: root)
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            let log = root.appendingPathComponent("events.json"), lock = Lock()
            try Data("[]".utf8).write(to: log)
            try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: log.path)
            let started = phone(EventStore(protectedDataAvailable: { lock.unlocked }))
            XCTAssertTrue(started.store.isWaitingForUnlock, "a control: the log waits")
            return (started, {
                try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
                lock.unlocked = true
                NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
                XCTAssertTrue(Item290ArmedRig.pump(until: { started.store.acceptsWrites }, timeout: 3), "a control: read at the unlock")
            })
        }
        for key in keys {
            for other in keys { defaults.removeObject(forKey: other) }
            let (phone, unlock) = try sealedStart()
            defaults.set(true, forKey: key)   // it was there all along: the start read it as empty
            XCTAssertFalse(phone.store.aLogSetAsideIsUnread || phone.store.journalNotReadInFull, "a control: \(key) is not known yet")
            try unlock()
            XCTAssertEqual(phone.store.stateForHome, .lacksSome, key)
            Item290ArmedRig.arm(phone)
            trip(phone)
            phone.engine.disarm()
            let words = try shown(phone)
            XCTAssertTrue(words.contains(Self.read) && !words.contains { $0.hasPrefix("No events recorded") }, "\(key): \(words)")
            phone.store.drainIOForTesting()
        }
        for key in keys { defaults.set(true, forKey: key) }
        let (known, unlock) = try sealedStart()
        for key in keys { defaults.removeObject(forKey: key) }
        try unlock()
        XCTAssertTrue(known.store.aLogSetAsideIsUnread && known.store.journalNotReadInFull, "what the start had read stands")
        known.store.drainIOForTesting()

        let (whole, unlockWhole) = try sealedStart()
        try unlockWhole()
        XCTAssertEqual(whole.store.stateForHome, .whole, "a control: with no mark there is nothing to ask")
    }

    /// The mark of that by itself. It is kept before the damaged log is moved, so a stop between the two never leaves a log set aside with no mark; a move that
    /// fails shows it, and the next start says so though it reads the log. The opening of a log that Malinois could read takes the mark away, in the run that set
    /// the log aside too; the log's closing does not, nor does an opening while it can't be read. Red: the next start says that its log is whole.
    func testTheMarkOfALogSetAsideStaysUntilTheLogIsOpened() throws {
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting), files = FileManager.default, log = root.appendingPathComponent("events.json")
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a log".utf8).write(to: log)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        let stuck = EventStore()
        XCTAssertTrue(stuck.loadFailed, "a control: neither read nor moved")
        stuck.markAllSeen(opening: true)
        XCTAssertEqual(stuck.stateForHome, .notRead)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try Data("[]".utf8).write(to: log)
        let later = EventStore()
        XCTAssertTrue(later.hasReadTheLog, "a control")
        XCTAssertEqual(later.stateForHome, .lacksSome, "the start before could not read its log")
        later.markAllSeen()
        XCTAssertEqual(later.stateForHome, .lacksSome, "the log's closing alone")
        later.markAllSeen(opening: true)
        XCTAssertEqual(later.stateForHome, .whole, "the log was opened")
        XCTAssertEqual(EventStore().stateForHome, .whole, "and it stays so")
        later.drainIOForTesting()

        try Data("not a log".utf8).write(to: log)
        let aside = EventStore()
        XCTAssertTrue(aside.logWasQuarantined, "a control: set aside")
        XCTAssertEqual(aside.stateForHome, .lacksSome)
        aside.markAllSeen(opening: true)
        XCTAssertEqual(aside.stateForHome, .whole, "opened in the run that set the log aside")
        XCTAssertEqual(EventStore().stateForHome, .whole)
    }

    /// Off the screen while armed: orange, with VoiceOver's "Warning", and no calm line. Red: not a word.
    func testHomeSaysThatMonitoringWasInterrupted() throws {
        let phone = phone()
        Item290ArmedRig.arm(phone)
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        phone.engine.disarm()
        let words = try shown(phone)
        XCTAssertTrue(words.contains(Self.interrupted) && words.contains(HomeView.tintReport(Self.interrupted, warns: true)), "\(words)")
        XCTAssertTrue(words.contains("Spoken: " + HomeView.spoken(Self.interrupted, warns: true)), "\(words)")
        XCTAssertFalse(words.contains { $0.hasPrefix("No events recorded") }, "\(words)")
    }

    /// Locked during the countdown: since when nothing was monitored, and what to do. ARM and Cancel, by whoever has the phone, take neither away, and add
    /// the cancelled countdown. Armed after all, and disarmed, the log is to be read. Red: not a word.
    func testHomeSaysThatAnArmLeftTheScreenAndNobodyTakesItAway() throws {
        let phone = phone(grace: 1)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        phone.engine.handleEnteredBackground()
        let left = Date()
        Item290ArmedRig.pump(until: { false }, timeout: 1.5)
        phone.engine.handleScenePhase(true)
        XCTAssertEqual(phone.engine.sessionPhase, .disarmed, "a control: it stays disarmed")
        let line = "Nothing was monitored from \(clock(left)) until now: Malinois left the screen before it was armed."
        var words = try shown(phone)
        XCTAssertTrue(words.contains(line) && words.contains(Self.advice), "\(words)")
        XCTAssertTrue(words.contains("Spoken: " + HomeView.spoken(line + " " + Self.advice, warns: true)), "\(words)")

        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        phone.engine.cancelArming()
        words = try shown(phone)
        XCTAssertTrue(words.contains(line) && words.contains(Self.advice), "\(words)")
        XCTAssertTrue(words.contains { $0.hasPrefix("Countdown cancelled at ") && $0.hasSuffix(" Nothing has been monitored since.") }, "\(words)")

        phone.settings.gracePeriodSeconds = 0
        Item290ArmedRig.arm(phone)
        phone.engine.disarm()
        words = try shown(phone)
        XCTAssertFalse(words.contains(line) || words.contains(Self.advice), "armed since: \(words)")
        XCTAssertTrue(words.contains { $0.hasPrefix("Countdown cancelled at ") && $0.hasSuffix(" " + Self.read) }, "\(words)")
        openTheLog(phone)
        words = try shown(phone)
        XCTAssertFalse(words.contains { $0.hasPrefix("Countdown cancelled") || $0.hasSuffix(Self.read) }, "\(words)")
    }

    /// The same in the store, which places rows: with the clock set back two hours meanwhile, and copies from another device that come down later and
    /// take their place by their time; and after a new start. A guard.
    func testTheStoreKeepsADepartureAndItsEndInTheirOrder() throws {
        let store = EventStore(), at = Date().addingTimeInterval(-600)
        store.completeRestore()
        store.add(Event(startDate: at, endDate: at, triggeredSensors: [], cloudSyncState: .localOnly, interrupted: true,
                        interruptionCause: InterruptionCause.backgroundedDuringCountdown.rawValue))
        let setBack = at.addingTimeInterval(-7_200)
        store.add(Event(startDate: setBack, endDate: setBack, triggeredSensors: [], cloudSyncState: .localOnly, stateChange: Event.stayedDisarmedKind))
        store.mergeFromCloud([("armed", 3_600.0), ("disarmed", 1_800), ("armingCancelled", 0)].map { kind, before in
            let time = at.addingTimeInterval(-before)
            return Event(startDate: time, endDate: time, triggeredSensors: [], cloudSyncState: .synced, stateChange: kind, sourceDevice: "iPad mini")
        })
        XCTAssertEqual(store.events.count, 5, "a control: the copies are in the log")
        for store in [store, EventStore()] {
            XCTAssertEqual(HomeAfterDisarm(of: store, reArmNotice: false).lines, [.leftBeforeArming(at)], "\(store.events.map { $0.stateChange ?? "left" })")
        }
    }

    /// An automatic re-arm left the screen, and Malinois was closed while it waited. The next start has not come to its own step yet, with Home on the
    /// screen: it says that monitoring was interrupted, and not that an arm its owner started left the screen.
    func testAReArmThatStillWaitsIsNotToldAsTheOwnersArm() throws {
        let phone = phone()
        Item290ArmedRig.arm(phone)
        let again = Item290ArmedRig.phone(store: EventStore()) { $0.gracePeriodSeconds = 60 }
        XCTAssertTrue(Item290ArmedRig.pump(until: { again.engine.sessionPhase == .countdown }, timeout: 3), "a control: it re-arms by itself")
        XCTAssertTrue(again.engine.armWasAutoRecovered, "a control")
        again.engine.handleEnteredBackground()
        let waiting = TestIsolation.holdingTheStart(Item290ArmedRig.phone(store: EventStore()) { $0.gracePeriodSeconds = 60 })
        XCTAssertEqual(waiting.engine.sessionPhase, .disarmed, "a control: it waits")
        XCTAssertNotNil(Item290Mark.saved()[.reArmOwed], "a control: for a re-arm that is owed")
        XCTAssertTrue(waiting.store.events.contains { $0.interruptionCause == InterruptionCause.backgroundedDuringCountdown.rawValue }, "a control")
        let words = try shown(waiting)
        XCTAssertTrue(words.contains(Self.interrupted), "\(words)")
        XCTAssertFalse(words.contains { $0.hasPrefix("Nothing was monitored from") || $0.hasPrefix("No events recorded") }, "\(words)")
    }

    /// None of it needs the PIN, so from the sixth departure of a run on, and from the sixth cancelled countdown of a minute on, no entry is written for
    /// each. Once those that stand for them have been read, the next one has an entry again: Home would say nothing of a phone that stayed
    /// disarmed. Red: it said nothing.
    func testWhatComesAfterTheLogWasReadIsToldHoweverManyCameBefore() throws {
        let phone = phone(grace: 1)
        func leave() {
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            phone.engine.handleEnteredBackground()
            Item290ArmedRig.pump(until: { false }, timeout: 1.3)
            phone.engine.handleScenePhase(true)
        }
        func cancel() {
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            phone.engine.cancelArming()
        }
        func entries(_ kind: String) -> Int { phone.store.events.filter { $0.stateChange == kind }.count }
        for _ in 0..<7 { leave() }
        XCTAssertEqual(entries(Event.countdownLapsesCappedKind), 1, "a control: one stands for the sixth and the seventh")
        openTheLog(phone)
        XCTAssertFalse(try shown(phone).contains(Self.read), "a control: read")
        leave()
        XCTAssertTrue(try shown(phone).contains(Self.read), "the eighth, after the log was read")
        leave()
        XCTAssertEqual(entries(Event.countdownLapsesCappedKind), 2, "and one stands for the ninth again")

        openTheLog(phone)
        for _ in 0..<7 { cancel() }
        XCTAssertEqual(entries("armingCancelled"), 5, "a control: the fifth counts the later ones")
        openTheLog(phone)
        cancel()
        let words = try shown(phone)
        XCTAssertTrue(words.contains { $0.hasPrefix("Countdown cancelled at ") && $0.hasSuffix(" Nothing has been monitored since.") }, "\(words)")
        cancel()
        XCTAssertEqual(entries("armingCancelled"), 6, "the next is counted on it")
    }

    /// Malinois was stopped, or its iPhone was full, right as the sixth departure of a run was counted: the entry that stands for it and the later ones is not in the
    /// log. The next departure has it, and Home says it; the one after has none of its own. Red: neither had one, and Home said nothing of a phone that stayed disarmed.
    func testTheEntryForManyDeparturesIsWrittenWhereItIsMissing() throws {
        let phone = phone(grace: 1)
        UserDefaults.standard.set(["count": 6, "last": Date().timeIntervalSince1970 - 60] as [String: Any], forKey: MonitoringEngine.countdownLapseRunKey)
        openTheLog(phone)
        XCTAssertFalse(try shown(phone).contains(Self.read), "a control: all is read")
        for _ in 0..<2 {
            phone.engine.beginArming()
            phone.engine.confirmGuidedAccessAndStartGrace()
            phone.engine.handleEnteredBackground()
            Item290ArmedRig.pump(until: { false }, timeout: 1.3)
            phone.engine.handleScenePhase(true)
            XCTAssertEqual(phone.store.events.filter { $0.stateChange == Event.countdownLapsesCappedKind }.count, 1)
            XCTAssertTrue(try shown(phone).contains(Self.read))
        }
    }

    /// The owner mistypes the PIN on the way into the log: Home asks for the log to be read, and the right one, which opens it, takes that away at once. After a
    /// wrong one on Settings' pad it stands until the log is opened. More of them than the log can hold leave the line there, once, and nothing
    /// calm. Red: the calm line stood beside a wrong PIN.
    func testAWrongPINOnHomeAsksForTheLogUntilItIsOpened() throws {
        let phone = phone()
        Item290ArmedRig.arm(phone)
        trip(phone)
        phone.engine.disarm()
        func isCalm(_ words: [String]) -> Bool { words.contains { $0.hasPrefix("No events recorded") } }
        XCTAssertTrue(isCalm(try shown(phone)), "a control: a quiet night")
        for pad in [WrongPINPad.log, .settings] {
            phone.engine.noteWrongPIN(on: pad)
            var words = try shown(phone)
            XCTAssertTrue(words.contains(Self.read) && !isCalm(words), "\(pad): \(words)")
            openTheLog(phone)
            words = try shown(phone)
            XCTAssertFalse(words.contains(Self.read) || isCalm(words), "\(pad), the log was opened: \(words)")
        }
        for _ in 0..<(EventStore.maxAuditEvents + 20) { phone.engine.noteWrongPIN(on: .log) }
        XCTAssertEqual(phone.store.stateForHome, .lacksSome, "a control: more than the log can hold")
        let words = try shown(phone)
        XCTAssertEqual(words.filter { $0 == Self.read }.count, 1, "\(words)")
        XCTAssertFalse(isCalm(words), "\(words)")
    }

    /// The store's own answers that end the calm: a log that is not read, and unread entries that dropped out, across a new start, until a visit has
    /// said so; and one set aside at this start, with whatever nobody had read in it. Red: it says that it is whole.
    func testTheStoreSaysWhereItsLogIsNotWhole() throws {
        let store = EventStore()
        store.completeRestore()
        XCTAssertEqual(store.stateForHome, .whole)
        for _ in 0...EventStore.maxAuditEvents {
            store.add(Event(startDate: Date(), endDate: Date(), triggeredSensors: [], cloudSyncState: .localOnly, stateChange: "armed"))
        }
        XCTAssertEqual(store.stateForHome, .lacksSome, "the limit took one that nobody had read")
        let again = EventStore()
        XCTAssertEqual(again.stateForHome, .lacksSome, "after a new start")
        // Told by the file alone: a new start can come on the entry too much again.
        let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
        XCTAssertTrue(LogOpenings(folder: { root }, options: []).anUnreadEntryIsGone, "it was kept")
        again.markAllSeen(opening: true)
        again.openings.theDropWasShown()
        XCTAssertEqual(again.stateForHome, .whole, "a visit has said so")

        let bad = root.appendingPathComponent("damaged"), files = FileManager.default
        try files.createDirectory(at: bad, withIntermediateDirectories: true)
        try Data("not a log".utf8).write(to: bad.appendingPathComponent("events.json"))
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bad.path)
        defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bad.path) }
        EventStore.rootOverrideForTesting = bad
        let damaged = EventStore()
        XCTAssertTrue(damaged.loadFailed, "a control: neither read nor set aside")
        XCTAssertEqual(damaged.stateForHome, .notRead)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bad.path)
        let aside = EventStore()
        XCTAssertTrue(aside.logWasQuarantined, "a control: set aside, a fresh log in its place")
        XCTAssertEqual(aside.stateForHome, .lacksSome)
    }

    /// Whoever writes an entry has to name a kind of the one list, which gives each a place on Home: the writer takes nothing else. It saves the
    /// kind as the text that the log, iCloud and the signatures have always had.
    func testTheWriterSavesEachKindOfTheListAsItsText() throws {
        let phone = phone()
        for text in (TableRecords.fixedKinds + TableRecords.families).compactMap(\.event.stateChange) {
            let kind = try XCTUnwrap(StatusKind(text), text)
            let id = phone.engine.logStateChange(kind).id
            XCTAssertEqual(phone.store.events.first { $0.id == id }?.stateChange, text)
            XCTAssertNotNil(HomeAfterDisarm.place(ofKind: text), text)
        }
        XCTAssertNil(HomeAfterDisarm.place(ofKind: "aKindOfALaterVersion"), "a control")
    }

    /// Every line there can be at once, on the smallest iPhone and an ordinary one, at the ordinary text size and larger: ARM stands whole on the screen
    /// without scrolling, smaller where the lines leave it less room, and above them where that is not enough. The lines are whole, and
    /// nothing lies over them. At the very largest size the rows above ARM fill the screen with no line at all: there the lines stand under it. Red: ARM was below the
    /// screen's edge. Since "More below" ARM leaves that its room too, where something stands under it.
    func testARMStaysOnTheScreenUnderEveryLineAtOnce() throws {
        let phone = phone(grace: 1)
        phone.store.add(Event(startDate: Date().addingTimeInterval(-7_200), endDate: Date(), triggeredSensors: [.touch], cloudSyncState: .localOnly))
        phone.settings.gracePeriodSeconds = 0
        Item290ArmedRig.arm(phone)
        trip(phone)
        phone.engine.handleEnteredBackground()
        phone.engine.handleScenePhase(true)
        phone.engine.disarm()
        phone.settings.gracePeriodSeconds = 1
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        phone.engine.handleEnteredBackground()
        Item290ArmedRig.pump(until: { false }, timeout: 1.5)
        phone.engine.handleScenePhase(true)
        phone.engine.beginArming()
        phone.engine.confirmGuidedAccessAndStartGrace()
        phone.engine.cancelArming()
        let small = CGSize(width: 375, height: 667), ordinary = CGSize(width: 402, height: 874)
        for (size, text) in [(small, DynamicTypeSize.large), (small, .xxxLarge), (ordinary, .large), (ordinary, .xxxLarge), (ordinary, .accessibility1),
                             (ordinary, .accessibility5)] {
            let screen = try shownOnScreen(home(phone).environment(\.dynamicTypeSize, text), in: size)
            for start in ["Last armed ", "First event at ", Self.interrupted, "Countdown cancelled at ", "Nothing was monitored from ", Self.advice] {
                XCTAssertTrue(screen.shown.contains { $0.hasPrefix(start) }, "a control: \(size), \(text), \(start): \(screen.shown)")
            }
            let arm = try XCTUnwrap(screen.frames[HomeView.armFrame], "\(size), \(text): ARM")
            let lines = try XCTUnwrap(screen.frames[HomeAfterDisarmLines.frame], "\(size), \(text): the lines")
            XCTAssertFalse(arm.intersects(lines), "\(size), \(text): \(arm) over \(lines)")
            XCTAssertGreaterThan(arm.height, 105.5, "\(size), \(text): large enough to hit")
            XCTAssertEqual(arm.width, arm.height, accuracy: 0.5, "\(size), \(text): round")
            if text == .accessibility5 {   // no room for ARM there with no line either: the lines take none of it, and it gives up no more than the room of "More below"
                XCTAssertGreaterThan(lines.minY, arm.maxY, "\(size), \(text): the lines under it")
                XCTAssertGreaterThanOrEqual(arm.width, HomeMiddleLayout.arm - HomeMoreBelow.height - 0.5, "\(size), \(text)")
                continue
            }
            if size == ordinary, text == .large {   // there is room for both
                XCTAssertLessThan(lines.maxY, arm.minY, "\(size), \(text): the lines first: \(screen.shown)")
            }
            // Home's two buttons stand under the part that scrolls, but for the largest sizes, where they are its end.
            XCTAssertLessThanOrEqual(arm.maxY, size.height - (text.isAccessibilitySize ? 0 : 50), "\(size), \(text): on the screen without scrolling: \(screen.shown)")
        }
    }

    /// The layout by itself, with parts of a known height: ARM takes what the lines leave it, less 44 points for "More below" where a notice stands under it or the lines
    /// do. Where they leave less than 150, and only there, they stand under it, and it takes no less for them. Red: the notices stood above ARM and took its room.
    func testARMTakesWhatTheLinesLeaveIt() throws {
        for (room, notices, side, linesFirst) in [(CGFloat(600), CGFloat(40), CGFloat(220), true), (500, 40, 192, true), (460, 40, 152, true), (414, 40, 106, true),
                                                  (413, 40, 220, false), (230, 40, 128, false), (460, 0, 196, true), (414, 0, 150, true), (413, 0, 220, false)] {
            let screen = try shownOnScreen(HomeMiddleLayout(room: room, hasLines: true) {
                Color.clear.frame(height: 40)
                Color.clear.frame(height: 200).reportedFrame("lines")
                Color.clear.reportedFrame("ARM")
                Color.clear.frame(height: notices)
                Color.clear.frame(height: 40)
            })
            let arm = try XCTUnwrap(screen.frames["ARM"]), lines = try XCTUnwrap(screen.frames["lines"])
            XCTAssertEqual(arm.width, side, accuracy: 0.5, "in \(room) points")
            XCTAssertEqual(arm.height, side, accuracy: 0.5, "in \(room) points")
            XCTAssertEqual(lines.maxY < arm.minY, linesFirst, "in \(room) points: \(lines), \(arm)")
            XCTAssertFalse(arm.intersects(lines), "in \(room) points")
        }
    }

    /// The layout by itself with no line to tell: where a notice would end below the edge, ARM leaves "More below" its room too, else that lies over it (found in
    /// 1.18's second look at the join). Where everything fits, with no notice, and where ARM has less than 150 points it is as large as ever. Red: 220 points,
    /// whatever the room.
    func testWithNoLineARMLeavesMoreBelowItsRoomToo() throws {
        for (room, notices, side) in [(CGFloat(290), CGFloat(40), CGFloat(188)), (208, 40, 106), (207, 40, 220), (400, 200, 220), (310, 10, 220), (290, 0, 220),
                                      (250, 0, 220)] {
            let screen = try shownOnScreen(HomeMiddleLayout(room: room, hasLines: false) {
                Color.clear.frame(height: 40)
                Color.clear.frame(height: 0)
                Color.clear.reportedFrame("ARM")
                Color.clear.frame(height: notices)
                Color.clear.frame(height: 40)
            })
            let arm = try XCTUnwrap(screen.frames["ARM"])
            XCTAssertEqual(arm.width, side, accuracy: 0.5, "in \(room) points, a notice of \(notices)")
            XCTAssertEqual(arm.height, side, accuracy: 0.5, "in \(room) points, a notice of \(notices)")
        }
    }

    /// With no line to tell, and with one on an ordinary iPhone, ARM is as large as ever, under the lines. A guard.
    func testARMIsAsLargeAsEverUnderOneLine() throws {
        let phone = phone()
        for armed in [false, true] {
            if armed {
                Item290ArmedRig.arm(phone)
                trip(phone)
                phone.engine.disarm()
            }
            let screen = try shownOnScreen(home(phone))
            let arm = try XCTUnwrap(screen.frames[HomeView.armFrame])
            XCTAssertEqual(arm.width, 220, accuracy: 0.5, "after an armed session: \(armed): \(screen.shown)")
            XCTAssertEqual(arm.height, 220, accuracy: 0.5, "after an armed session: \(armed)")
            if armed { XCTAssertGreaterThan(arm.minY, try XCTUnwrap(screen.frames[HomeAfterDisarmLines.frame]).maxY) }
        }
    }
}
