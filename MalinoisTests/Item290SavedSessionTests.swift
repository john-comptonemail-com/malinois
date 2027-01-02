//
//  Item290SavedSessionTests.swift
//  MalinoisTests
//
//  BACKLOG 290, "One armed session", stage 5 (docs/design/1.17/armed-session.md, Appendix E; ADR 0122): the ten settings an armed
//  session saves, by themselves, with no Malinois around them. What a start does with each of the 96 mixes, as the table in the
//  design's words has it; what each step saves and takes away, and what it leaves alone; and what a start reads of settings that
//  are missing, half there or damaged. That a whole Malinois does the same is in Item290ArmedLaunchTests and
//  Item290ArmedStopsTests. Written against stand-ins that do nothing, red at that commit.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290SavedSessionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290Saved")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private static let another = UUID().uuidString   // whose time off the screen is saved
    /// Each of them with a value of its own, none that a step saves.
    private static let all: [Item290Mark: NSObject] = {
        var marks: [Item290Mark: NSObject] = [.armed: NSNumber(value: 0.61), .session: NSString(string: "an earlier one"),
                                              .startUp: NSNumber(value: 1_000.0), .startUpRead: NSNumber(value: 1_600.0),
                                              .lastRan: NSNumber(value: 1_500.0), .lastReArm: NSNumber(value: 900.0),
                                              .stopsToRecord: NSData(data: Data("[]".utf8)),
                                              .timeOffScreen: NSData(data: Data(#"{"session":"\#(another)","times":7,"seconds":90}"#.utf8))]
        for mark in [Item290Mark.countdown, .reArming, .reArmOwed, .leftScreen] { marks[mark] = NSNumber(value: true) }
        return marks
    }()

    // MARK: - The table

    /// The rule alone, asked of each of the 96 rows: the record owed, whether a re-arm is owed after it, what becomes of the departure's
    /// mark, and which marks go. The armed mark goes first of them, so that no stop in between can leave an armed session's other marks
    /// to be read as a countdown's.
    func testTheTableByItself() {
        XCTAssertEqual(Item290LaunchTable.rows.count, 96, "the rows - a control")
        let records: [String: SavedSession.OwedRecord?] = ["stop": .stop, "again": .reArmStopped, "quiet": .armingInterrupted, "-": nil]
        for row in Item290LaunchTable.rows {
            var found = SavedSession.Found()
            found.armed = row.marks.contains(.armed) ? 0 : nil   // zero is a brightness, and an armed session
            found.reArming = row.marks.contains(.reArming)
            found.reArmOwed = row.marks.contains(.reArmOwed)
            found.countdown = row.marks.contains(.countdown)
            found.leftScreen = row.leftScreen
            found.cause = row.between.cause
            let outcome = found.outcome
            XCTAssertEqual(outcome.record, records[row.record] ?? nil, "the record: \(row.name)")
            XCTAssertEqual(outcome.reArmOwed, row.owed, "a re-arm owed: \(row.name)")
            XCTAssertEqual(outcome.leftScreenGoes, row.departureGoes, "the departure's mark: \(row.name)")
            let left = row.marks.subtracting(outcome.goes.compactMap { Item290Mark(rawValue: $0.rawValue) })
            XCTAssertEqual(left.subtracting([.reArmOwed]), [], "every mark but the re-arm's goes: \(row.name)")
            XCTAssertFalse(outcome.goes.contains(.reArmOwed), "what is owed is not taken away here: \(row.name)")
            if row.marks.contains(.armed) { XCTAssertEqual(outcome.goes.first, .armed, "the armed mark first: \(row.name)") }
        }
    }

    // MARK: - Each step

    /// What a step did to the ten: those it saved, with a value or with whatever value, and those it took away.
    private struct Change: Equatable {
        var saved: Set<Item290Mark> = []
        var removed: Set<Item290Mark> = []
    }

    private func change(from marks: [Item290Mark: NSObject] = Item290SavedSessionTests.all, _ step: (SavedSession) -> Void) -> Change {
        Item290Mark.put(marks)
        step(SavedSession())
        let now = Item290Mark.saved()
        var change = Change()
        for mark in Item290Mark.allCases where now[mark] != marks[mark] {
            if now[mark] == nil { change.removed.insert(mark) } else { change.saved.insert(mark) }
        }
        return change
    }

    /// Each step saves its own and takes its own away, and leaves every other alone: what a stop just after it finds is that step's.
    func testEachStepTouchesItsOwnMarksAlone() {
        let stamp = BootStamp(bootTime: 5_000, takenAt: 5_600)
        let id = UUID()
        XCTAssertEqual(change(from: [:]) { $0.countdownBegan() }, Change(saved: [.countdown]), "a countdown begins")
        XCTAssertEqual(change { $0.wentLive(brightness: 0.8, startUp: stamp) },
                       Change(saved: [.armed, .startUp, .startUpRead], removed: [.session, .leftScreen, .reArming, .countdown]),
                       "going live, and no earlier session's name stays beside the mark")
        XCTAssertEqual(change { $0.wentLive(brightness: 0.8, startUp: nil) },
                       Change(saved: [.armed], removed: [.session, .leftScreen, .reArming, .countdown, .startUp, .startUpRead]),
                       "going live, the start-up not known: no stamp of an earlier time is left beside it")
        XCTAssertEqual(change { $0.named(id) }, Change(saved: [.session]), "the session's name")
        XCTAssertEqual(Item290Mark.saved()[.session], NSString(string: id.uuidString))
        XCTAssertEqual(change { $0.monitoringRan(at: Date(timeIntervalSince1970: 7_000)) }, Change(saved: [.lastRan]), "the five-minute check")
        XCTAssertEqual(change(from: [:]) { $0.departureRecorded() }, Change(saved: [.leftScreen]), "a departure has its record")
        XCTAssertEqual(change { $0.backOnScreen() }, Change(removed: [.leftScreen]), "back on the screen")
        let ended: Set<Item290Mark> = [.armed, .session, .reArming, .countdown, .startUp, .startUpRead, .lastRan]
        XCTAssertEqual(change { $0.ended(withThePIN: false) }, Change(removed: ended), "a cancel")
        XCTAssertEqual(change { $0.ended(withThePIN: true) }, Change(removed: ended.union([.reArmOwed, .lastReArm])), "the disarm")
        XCTAssertEqual(change(from: [:]) { $0.reArmIsOwed() }, Change(saved: [.reArmOwed]), "a re-arm is owed")
        XCTAssertEqual(change { $0.reArmDeclined() }, Change(removed: [.reArmOwed, .lastReArm]), "a re-arm is declined, and the count of tries with it")
        XCTAssertEqual(change(from: [.reArmOwed: NSNumber(value: true)]) { $0.reArmBegan(startUp: stamp) },
                       Change(saved: [.reArming, .startUp, .startUpRead], removed: [.reArmOwed]), "a re-arm begins")
        XCTAssertEqual(change(from: [.reArmOwed: NSNumber(value: true), .startUp: NSNumber(value: 1), .startUpRead: NSNumber(value: 2)]) { $0.reArmBegan(startUp: nil) },
                       Change(saved: [.reArming], removed: [.reArmOwed, .startUp, .startUpRead]), "a re-arm begins, the start-up not known")
        XCTAssertEqual(change { $0.retire([.countdown, .reArming]) }, Change(removed: [.countdown, .reArming]), "a start takes away what it is told to")
        let over: Set<Item290Mark> = [.session, .startUp, .startUpRead, .lastRan]
        XCTAssertEqual(change { $0.startHasRead(SavedSession.Outcome()) }, Change(removed: over), "and at its end a name and the times, whatever it found")
        XCTAssertEqual(change { $0.startHasRead(SavedSession.Outcome(leftScreenGoes: true, goes: [.armed, .countdown])) },
                       Change(removed: over.union([.armed, .countdown, .leftScreen])), "with what its table names")
    }

    /// A try gives the time of the one before, none being zero, and notes its own.
    func testATryNotesItsTimeAndGivesTheLast() {
        let saved = SavedSession()
        Item290Mark.put([:])
        XCTAssertEqual(saved.reArmTried(at: 2_000), 0, "none before")
        XCTAssertEqual(saved.reArmTried(at: 2_050), 2_000)
        XCTAssertEqual(Item290Mark.saved(), [.lastReArm: NSNumber(value: 2_050.0)], "and nothing else")
        XCTAssertFalse(saved.owesAReArm)
        Item290Mark.put([.reArmOwed: NSNumber(value: true)])
        XCTAssertTrue(saved.owesAReArm)
    }

    /// A damaged setting that is no number: no time is made of it, and an armed session is still found.
    func testASettingThatIsNoNumberIsNoTime() {
        Item290Mark.put([.armed: NSNumber(value: Double.nan), .lastRan: NSNumber(value: Double.nan)])
        let found = SavedSession().readAtAStart(startUp: nil)
        XCTAssertNil(found.lastRan)
        XCTAssertNotNil(found.armed, "an armed session was left")
        XCTAssertEqual(found.outcome.record, .stop)
        XCTAssertEqual(MonitoringEngine.restoredBrightness(previous: CGFloat(found.armed ?? 1)), 0.4, "and the display gets the least it is given back")
    }

    // MARK: - A stop whose record waits

    /// The stops whose records wait are kept in their order, each until it is said to be recorded; with the last one the setting goes. A
    /// setting that can't be read holds none.
    func testAStopWaitsUntilItIsRecorded() {
        let saved = SavedSession()
        Item290Mark.put([:])
        func stop(_ session: String, cause: InterruptionCause?) -> SavedSession.WaitingStop {
            SavedSession.WaitingStop(id: UUID(), session: session, cause: cause, lastRan: nil, startedUp: Date(timeIntervalSince1970: 5_000),
                                     foundAt: Date(timeIntervalSince1970: 6_000))
        }
        let first = stop(UUID().uuidString, cause: .rebooted), second = stop(Event.noArmedSession, cause: nil)
        XCTAssertEqual(saved.stopsToRecord, [])
        saved.stopWaits(first)
        saved.stopWaits(second)
        XCTAssertEqual(SavedSession().stopsToRecord, [first, second], "as the next start reads them")
        XCTAssertEqual(Set(Item290Mark.saved().keys), [.stopsToRecord], "and nothing else is saved")
        saved.stopIsRecorded(first.id)
        XCTAssertEqual(saved.stopsToRecord, [second])
        saved.stopIsRecorded(first.id)
        XCTAssertEqual(saved.stopsToRecord, [second], "once")
        saved.stopIsRecorded(second.id)
        XCTAssertEqual(Item290Mark.saved(), [:])
        Item290Mark.put([.stopsToRecord: NSData(data: Data("not a list".utf8))])
        XCTAssertEqual(saved.stopsToRecord, [])
        saved.stopWaits(first)
        XCTAssertEqual(saved.stopsToRecord, [first], "and one that comes then is kept")
    }

    // MARK: - What a start reads

    /// A start reads the settings as they were left, and takes none of them away: a second stop there finds the same. Red: the start-up time and the time
    /// monitoring last ran went at once, and a second stop lost the cause.
    func testAStartReadsWhatWasLeft() {
        let id = UUID()
        var marks = Self.all
        marks[.session] = NSString(string: id.uuidString)
        Item290Mark.put(marks)
        let found = SavedSession().readAtAStart(startUp: BootStamp(bootTime: 1_000, takenAt: 9_000))
        XCTAssertEqual(found.armed, 0.61)
        XCTAssertEqual(found.session, id.uuidString)
        XCTAssertEqual([found.reArming, found.reArmOwed, found.countdown, found.leftScreen], [true, true, true, true])
        XCTAssertEqual(found.cause, .terminated, "the iPhone has run since")
        XCTAssertEqual(found.lastRan, Date(timeIntervalSince1970: 1_500))
        XCTAssertEqual(found.timeOffScreen, SavedSession.TimeOffScreen(session: Self.another, times: 7, seconds: 90))
        XCTAssertEqual(Item290Mark.saved(), marks)
        Item290Mark.put(marks)
        XCTAssertEqual(SavedSession().readAtAStart(startUp: BootStamp(bootTime: 8_000, takenAt: 9_000)).cause, .rebooted, "started up again since")
    }

    /// Settings that iOS doesn't have for a while: none can be read, and what is taken away has to go all the same.
    private final class Unanswering: UserDefaults {
        var removed: Set<String> = []
        override func object(forKey name: String) -> Any? { nil }
        override func string(forKey name: String) -> String? { nil }
        override func bool(forKey name: String) -> Bool { false }
        override func double(forKey name: String) -> Double { 0 }
        override func removeObject(forKey name: String) { removed.insert(name) }
    }

    /// The file has told of the session while iOS had none of the settings. The marks go together, read or not. Red: the name went without a question and the armed mark
    /// stayed, as it could not be read; once iOS had them again, a stop of no session was told.
    func testAStartTakesAwayMarksThatItCannotRead() throws {
        let settings = try XCTUnwrap(Unanswering(suiteName: "MalinoisItem290Unanswering"))
        SavedSession(defaults: settings).startHasRead(SavedSession.Found(armed: 0.8).outcome)
        for mark in [Item290Mark.armed, .session, .reArming, .countdown, .startUp, .startUpRead, .lastRan, .leftScreen] {
            XCTAssertTrue(settings.removed.contains(mark.rawValue), "\(mark)")
        }
    }

    /// A setting that is missing, half there or damaged is taken for what it still says, and never for more.
    func testAStartReadsDamagedSettingsForWhatTheyStillSay() {
        func found(_ marks: [Item290Mark: NSObject], startUp: BootStamp? = BootStamp(bootTime: 1_000, takenAt: 9_000)) -> SavedSession.Found {
            Item290Mark.put(marks)
            return SavedSession().readAtAStart(startUp: startUp)
        }
        XCTAssertEqual(found([:]), SavedSession.Found(), "nothing left")
        XCTAssertEqual(found([.armed: NSNumber(value: 0)]).armed, 0, "a black screen's brightness is an armed session")
        XCTAssertEqual(found([.armed: NSString(string: "bright")]).armed, 0, "whatever its value, the mark is there")
        XCTAssertEqual(found([.session: NSString(string: "not an ID")]).session, Event.noArmedSession)
        XCTAssertNil(found([.startUp: NSNumber(value: 1_000)]).cause, "half a stamp tells nothing")
        XCTAssertNil(found([.startUp: NSNumber(value: 1_000), .startUpRead: NSNumber(value: 1_600)], startUp: nil).cause, "nor one without the other end")
        XCTAssertNil(found([.lastRan: NSNumber(value: Double.infinity)]).lastRan, "no time at all")
        XCTAssertFalse(found([.countdown: NSNumber(value: false)]).countdown, "a mark that says no")
    }
}
