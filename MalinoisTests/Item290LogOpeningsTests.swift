//
//  Item290LogOpeningsTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, "A header for the Event Log" (the developer, 2026-12-23; ADR 0124): what is kept for it. When the log was
//  last opened, which only the PIN does, so that somebody else's opening shows at the next one; which records nobody had seen; and
//  whether some of this phone's own dropped out of a full log before anybody had. Through the store and its real files. Written before
//  the change, red at that commit; the guards pass on both sides, and say so.
//

import XCTest
@testable import Malinois

@MainActor
final class Item290LogOpeningsTests: XCTestCase {

    /// The iPhone's clocks, moved by the test: the one its owner sees and can set, and the one that only runs.
    private final class Clocks {
        var wall = Date(timeIntervalSince1970: 1_798_000_000)
        /// When the iPhone last started, by the clock as it is now.
        var boot = Date(timeIntervalSince1970: 1_798_000_000 - 400_000)
        private(set) var steady = ContinuousClock.now

        var now: LogOpenings.Moment {
            .init(wall: wall, boot: BootStamp(bootTime: boot.timeIntervalSince1970, takenAt: wall.timeIntervalSince1970), steady: steady)
        }

        func pass(_ hours: Double) {
            wall += hours * 3600
            steady = steady.advanced(by: .seconds(hours * 3600))
        }

        /// The clock set by hand: iOS moves its record of the last start with it.
        func set(by hours: Double) {
            wall += hours * 3600
            boot += hours * 3600
        }

        func restart() { boot = wall }
    }

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290LogOpenings")
    }

    override func tearDown() {
        MainActor.assumeIsolated { LogOpenings.Moment.nowForTesting = nil }
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// A launch: the store as the folder has it, on the test's clocks.
    private func launch(_ clocks: Clocks) -> EventStore {
        LogOpenings.Moment.nowForTesting = { clocks.now }   // before the store starts: it asks then too
        return EventStore()
    }

    /// The Event Log opened with the PIN, as Home does it, and closed again unless `close` is false; what it knew of the last opening.
    @discardableResult
    private func visit(_ store: EventStore, close: Bool = true) -> LogOpenings.LastOpening? {
        store.markAllSeen(opening: true)
        let last = store.openings.visit?.last
        if close { store.markAllSeen() }
        return last
    }

    private func folder() throws -> URL { try XCTUnwrap(EventStore.rootOverrideForTesting) }
    private func file() throws -> URL { try folder().appendingPathComponent(LogOpenings.fileName) }

    private func entry(_ kind: String? = nil, from device: String? = nil, _ secondsAgo: TimeInterval = 0) -> Event {
        let at = Date().addingTimeInterval(-secondsAgo)
        return Event(startDate: at, endDate: at, triggeredSensors: kind == nil ? [.motion] : [],
                     cloudSyncState: device == nil ? .localOnly : .synced, stateChange: kind, sourceDevice: device)
    }

    private func assertTime(_ last: LogOpenings.LastOpening?, _ expected: Date, _ what: String, line: UInt = #line) {
        guard case .at(let time, _) = last else { return XCTFail("\(what): \(String(describing: last))", line: line) }
        XCTAssertEqual(time.timeIntervalSince(expected), 0, accuracy: 1, what, line: line)
    }

    // MARK: - The time of the last opening

    /// The first visit knows of none. After that each knows of the one before it, in the same run and after a launch: somebody else who
    /// knows the PIN and opens the log at night is the time its owner sees in the morning. Red: no time is kept.
    func testSomebodyElsesOpeningIsTheTimeTheNextVisitShows() {
        for relaunch in [false, true] {
            let clocks = Clocks()
            UserDefaults.standard.removeObject(forKey: LogOpenings.countKey)
            try? FileManager.default.removeItem(at: folder())
            var store = launch(clocks)
            XCTAssertEqual(visit(store), .never, "the first visit")
            let evening = clocks.wall
            clocks.pass(7)
            if relaunch { store = launch(clocks) }
            assertTime(visit(store), evening, "at night, relaunched: \(relaunch)")
            let night = clocks.wall
            clocks.pass(4)
            if relaunch { store = launch(clocks) }
            assertTime(visit(store), night, "in the morning, relaunched: \(relaunch)")
        }
    }

    /// The clock is set back for somebody else's opening and put right after it. While Malinois runs, the time is right all the same. After
    /// a launch it is not known, and is not shown: neither the time the clock gave then nor the one of the opening before.
    func testAClockSetBackForAnOpeningGivesNoWrongTime() {
        for (hours, relaunch) in [(-5.0, false), (-5, true), (2, false), (2, true), (9, true)] {
            let clocks = Clocks()
            var store = launch(clocks)
            visit(store)
            clocks.pass(7)
            let night = clocks.wall
            clocks.set(by: hours)
            visit(store)
            clocks.set(by: -hours)
            clocks.pass(4)
            if relaunch { store = launch(clocks) }
            let last = visit(store)
            if relaunch {
                XCTAssertEqual(last, .notKnown, "set by \(hours) hours")
            } else {
                assertTime(last, night, "set by \(hours) hours")
            }
        }
    }

    /// Home asks whether the log may have been opened since a disarm. After such an opening its time is not known, so it may; it was given the clock's wrong time, by
    /// which the disarm came later. With the clock left alone the time answers. Red: the wrong time.
    func testAnOpeningWhoseTimeIsNotKnownMayHaveBeenSince() {
        for hours in [-5.0, 0] {
            let clocks = Clocks()
            var store = launch(clocks)
            visit(store)
            clocks.pass(7)
            let before = clocks.wall
            clocks.pass(1)
            clocks.set(by: hours)
            visit(store)
            clocks.set(by: -hours)
            clocks.pass(1)
            let after = clocks.wall
            store = launch(clocks)
            XCTAssertTrue(store.openings.mayHaveBeenOpened(since: before), "set by \(hours) hours")
            XCTAssertEqual(store.openings.mayHaveBeenOpened(since: after), hours != 0, "since the opening, set by \(hours) hours")
        }
    }

    /// The same, and the iPhone restarted once the clock is right again: the time it gave then lies before the restart, as a true one would, and
    /// is not shown either. The visit after the next has a time again. Red (the independent look): the time the clock was set to is shown.
    func testAClockSetBackAndARestartGiveNoWrongTime() {
        let clocks = Clocks()
        visit(launch(clocks))
        clocks.pass(7)
        clocks.set(by: -6)
        visit(launch(clocks))
        clocks.set(by: 6)
        clocks.restart()
        clocks.pass(4)
        XCTAssertEqual(visit(launch(clocks)), .notKnown)
        let morning = clocks.wall
        clocks.pass(1)
        assertTime(visit(launch(clocks)), morning, "and the next is known")
    }

    /// The log is opened twice or more under the false clock, so that each agrees with the one before it: every one of them is in doubt, whether the iPhone is
    /// restarted once the clock is right or not, and also where it had not run for as long as the clock is moved, so that its last start lies after
    /// the time the clock was set to. The doubt ends with a restart (the outside look, mythos-117c-2, gemini-117c-3). Red: the second one was
    /// taken for sound, and the time the clock was set to was shown.
    func testMoreThanOneOpeningUnderAFalseClockGivesNoWrongTime() {
        for (restarts, hasRunShortly) in [(true, false), (false, true), (true, true), (false, false)] {
            let what = "restarted: \(restarts), had run shortly: \(hasRunShortly)", clocks = Clocks()
            UserDefaults.standard.removeObject(forKey: LogOpenings.countKey)
            try? FileManager.default.removeItem(at: folder())
            visit(launch(clocks))
            clocks.pass(4)
            if hasRunShortly { clocks.restart() }
            clocks.pass(3)
            clocks.set(by: -6.9)
            for _ in 0..<3 {
                visit(launch(clocks))
                clocks.pass(0.02)
            }
            clocks.set(by: 6.9)
            if restarts {
                clocks.restart()
                clocks.pass(1)
                _ = launch(clocks)   // Malinois starts after it, and sees that the iPhone was restarted
            }
            clocks.pass(3)
            XCTAssertEqual(visit(launch(clocks)), .notKnown, what)
            let morning = clocks.wall
            clocks.pass(1)
            if restarts {
                assertTime(visit(launch(clocks)), morning, "\(what): the next is known")
            } else {
                XCTAssertEqual(visit(launch(clocks)), .notKnown, "\(what): in doubt until a restart")
                clocks.restart()
                clocks.pass(1)
                XCTAssertEqual(visit(launch(clocks)), .notKnown, "\(what): the one before the restart was in doubt too")
                let after = clocks.wall
                clocks.pass(1)
                assertTime(visit(launch(clocks)), after, "\(what): and the next is known")
            }
        }
    }

    /// The iPhone is restarted first, then the clock set back, the log opened once and the clock put right: nothing contradicts that opening, but nothing shows
    /// that the iPhone was restarted after it either, and its time lies before the last start only because the clock was moved. It is not known,
    /// and the next one is (mythos-117c-2). Red: the time the clock was set to was shown.
    func testARestartFirstAndOneOpeningUnderAFalseClockGiveNoWrongTime() {
        let clocks = Clocks()
        visit(launch(clocks))
        clocks.pass(7)
        clocks.restart()
        clocks.pass(0.05)
        clocks.set(by: -6.9)
        visit(launch(clocks))
        clocks.set(by: 6.9)
        clocks.pass(4)
        XCTAssertEqual(visit(launch(clocks)), .notKnown)
        let morning = clocks.wall
        clocks.pass(1)
        assertTime(visit(launch(clocks)), morning, "and the next is known")
    }

    /// A true restart leaves the time also of an opening made when the iPhone had not run for long: Malinois's own start after it, within as long, has shown that
    /// it was restarted, and notes it. Without such a start it cannot be told from a changed clock, and is not known, once. A guard but for the
    /// last two.
    func testATrueRestartIsSeenByMalinoissOwnStart() {
        for startsSoon in [true, false] {
            let clocks = Clocks()
            UserDefaults.standard.removeObject(forKey: LogOpenings.countKey)
            try? FileManager.default.removeItem(at: folder())
            clocks.restart()
            clocks.pass(1)
            visit(launch(clocks))
            let evening = clocks.wall
            clocks.pass(5)
            clocks.restart()
            clocks.pass(startsSoon ? 0.5 : 20)
            _ = launch(clocks)   // Malinois starts, and the log is not opened
            clocks.pass(100)
            _ = launch(clocks)
            clocks.pass(1)
            let last = visit(launch(clocks))
            if startsSoon { assertTime(last, evening, "Malinois was started within an hour of the restart") }
            else { XCTAssertEqual(last, .notKnown, "it was not") }
            let now = clocks.wall
            clocks.pass(1)
            assertTime(visit(launch(clocks)), now, "and the next is known, started soon: \(startsSoon)")
        }
    }

    /// A restart of the iPhone between two openings is no change of the clock: the time stands. An iPhone that does not say when it started
    /// has nothing to compare, and a time to come is never shown.
    func testARestartLeavesTheTime() {
        let clocks = Clocks()
        visit(launch(clocks))
        let evening = clocks.wall
        clocks.pass(3)
        clocks.restart()
        clocks.pass(8)
        assertTime(visit(launch(clocks)), evening, "restarted since")

        let now = clocks.now
        XCTAssertEqual(LogOpenings.opening(at: evening, boot: nil, asOf: now), .at(evening))
        XCTAssertEqual(LogOpenings.opening(at: now.wall.addingTimeInterval(3600), boot: nil, asOf: now), .notKnown)
    }

    /// An opening that could not be written down is not passed over: in this run its time is known, and after a launch it says that it is
    /// not, where the file still has the opening before, or nothing. Red: no time is kept.
    func testAnOpeningThatCouldNotBeKeptIsNotKnownNeverTheOneBefore() throws {
        let clocks = Clocks()
        let store = launch(clocks)
        store.add(entry())
        visit(store)
        store.drainIOForTesting()
        clocks.pass(7)
        let night = clocks.wall
        let files = FileManager.default, root = try folder()
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        visit(store)
        store.drainIOForTesting()
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        XCTAssertTrue(files.fileExists(atPath: try file().path), "a control: the evening's opening is still in the file")
        clocks.pass(4)
        XCTAssertEqual(visit(launch(clocks)), .notKnown, "after a launch")
        clocks.pass(1)
        assertTime(visit(store), night, "in the run that saw it")
    }

    /// A file that can't be read, or something else in its place: there was an opening, and its time is not known. The visit after it has one
    /// again. Red: no time is kept.
    func testATimeThatCannotBeReadIsNotKnown() throws {
        let clocks = Clocks()
        visit(launch(clocks))
        clocks.pass(1)
        try Data("{\"number\":".utf8).write(to: file())
        XCTAssertEqual(visit(launch(clocks)), .notKnown, "damaged")
        let then = clocks.wall
        clocks.pass(1)
        assertTime(visit(launch(clocks)), then, "and the next is known")
        try FileManager.default.removeItem(at: file())
        XCTAssertEqual(visit(launch(clocks)), .notKnown, "gone")
    }

    /// Somebody opens the Event Log while it can be neither read nor set aside: nothing is marked as seen, but the opening counts. Red: no
    /// time is kept.
    func testAnOpeningOfALogThatCannotBeReadCounts() throws {
        let clocks = Clocks()
        let root = try folder(), files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not a log".utf8).write(to: root.appendingPathComponent("events.json"))
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        let store = launch(clocks)
        XCTAssertTrue(store.loadFailed, "a control: neither read nor set aside")
        visit(store)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        clocks.pass(2)
        XCTAssertEqual(visit(launch(clocks)), .notKnown)
    }

    // MARK: - For how long it was open

    private func openFor(_ last: LogOpenings.LastOpening?) -> TimeInterval? {
        guard case .at(_, let openFor) = last else { return nil }
        return openFor
    }

    private func post(_ notice: Notification.Name) { NotificationCenter.default.post(name: notice, object: nil) }

    /// A quarter of an hour in the log, whoever closed it: the next visit has it, in the same run and after a launch, and whatever was done to the clock meanwhile.
    /// Red: the time alone.
    func testTheNextVisitKnowsForHowLongTheLogWasOpen() {
        let clocks = Clocks()
        for (relaunch, moved) in [(false, 0.0), (true, 0), (false, -3)] {
            var store = launch(clocks)
            store.markAllSeen(opening: true)
            clocks.pass(0.125)
            clocks.set(by: moved)
            clocks.pass(0.125)
            store.theLogCloses()
            clocks.set(by: -moved)
            clocks.pass(8)
            if relaunch { store = launch(clocks) }
            XCTAssertEqual(openFor(visit(store)) ?? -1, 900, accuracy: 1, "relaunched: \(relaunch), moved: \(moved)")
        }
    }

    /// Malinois swiped away in the app switcher with the log open: it left the front first, and the length until then is there. Back in front, the visit goes on, and a
    /// stop from there leaves none: a length that is too short would be false. Red: the time alone.
    func testLeavingTheFrontKeepsTheLengthAndComingBackTakesItOut() {
        let clocks = Clocks()
        for back in [false, true] {
            let store = launch(clocks)
            store.markAllSeen(opening: true)
            let at = clocks.wall
            clocks.pass(0.25)
            post(UIApplication.willResignActiveNotification)
            if back { post(UIApplication.didBecomeActiveNotification) }
            clocks.pass(8)
            let last = visit(launch(clocks))   // stopped with the log open
            assertTime(last, at, "its time, back: \(back)")
            if back { XCTAssertNil(openFor(last)) } else { XCTAssertEqual(openFor(last) ?? -1, 900, accuracy: 1) }
        }
    }

    /// Off the screen the log closes, and what the clocks do from then on is no reading. A guard.
    func testAfterTheCloseNothingIsAdded() {
        let clocks = Clocks(), store = launch(clocks)
        store.markAllSeen(opening: true)
        clocks.pass(0.25)
        store.theLogCloses()
        clocks.pass(3)
        post(UIApplication.didBecomeActiveNotification)
        post(UIApplication.willResignActiveNotification)
        store.theLogCloses()
        XCTAssertEqual(openFor(visit(launch(clocks))) ?? -1, 900, accuracy: 1)
    }

    /// The length is no opening: the count stays, and a file that can't be written keeps the opening's time. A guard.
    func testTheLengthCountsNoOpeningAndLosesNoTime() throws {
        let clocks = Clocks(), store = launch(clocks)
        store.markAllSeen(opening: true)
        let at = clocks.wall, count = UserDefaults.standard.integer(forKey: LogOpenings.countKey)
        clocks.pass(0.25)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder().path)
        store.theLogCloses()
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder().path)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: LogOpenings.countKey), count)
        let last = visit(launch(clocks))
        assertTime(last, at, "its time is still there")
        XCTAssertNil(openFor(last))
    }

    /// A file of 1.17, without a length, still gives its time. A guard.
    func testAFileOfAnEarlierVersionGivesItsTime() throws {
        let clocks = Clocks(), store = launch(clocks)
        visit(store)
        let at = clocks.wall
        var kept = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file())) as? [String: Any])
        kept["openFor"] = nil
        try JSONSerialization.data(withJSONObject: kept).write(to: file())
        clocks.pass(8)
        let last = visit(launch(clocks))
        assertTime(last, at, "1.17's")
        XCTAssertNil(openFor(last))
    }

    // MARK: - What nobody had seen

    /// By the seen mark, status entries and other devices' among them, whatever their dates; and a visit whose end was missed, Malinois
    /// stopped with the log open, leaves what came during it to the next. Red: nothing is counted.
    func testAVisitHasWhatNobodyHadSeen() {
        let clocks = Clocks()
        let store = launch(clocks)
        store.completeRestore()
        store.add(entry(nil, 900))
        visit(store)
        let armed = entry("armed"), tamper = entry(), other = entry(nil, from: "iPad", 7200)
        store.add(armed)
        store.add(tamper)
        store.mergeFromCloud([other])
        visit(store, close: false)
        XCTAssertEqual(store.openings.visit?.unseen, [armed.id, tamper.id, other.id])
        let late = entry("disarmed")
        store.add(late)
        store.drainIOForTesting()
        let next = launch(clocks)   // stopped with the log open
        visit(next, close: false)
        XCTAssertEqual(next.openings.visit?.unseen, [late.id])
        let during = entry()
        next.add(during)
        next.markAllSeen()
        XCTAssertEqual(next.openings.visit?.unseen, [late.id, during.id], "what came while it was open is this visit's")
    }

    /// History that a restore brings is no news here either, as for Home. A guard.
    func testWhatARestoreBringsIsNotCounted() {
        let store = launch(Clocks())   // an empty log: a restore is owed
        visit(store)
        store.mergeFromCloud([entry(nil, from: "iPad", 7200)])
        visit(store)
        XCTAssertEqual(store.openings.visit?.unseen ?? [], [])
    }

    // MARK: - Entries that dropped out unread

    /// A full status history is everybody's after some fifty arms, and entries that were read drop out of it for good: no word of it. One
    /// that nobody had read is another matter, across a launch too, until a visit has said so. Red: never said.
    func testOnlyAnUnreadEntryThatDropsOutIsToldOf() {
        let clocks = Clocks()
        var store = launch(clocks)
        for _ in 0..<EventStore.maxAuditEvents { store.add(entry("armed")) }
        visit(store)
        for _ in 0..<10 { store.add(entry("armed")) }
        XCTAssertEqual(store.events.count, EventStore.maxAuditEvents, "a control: the limit took ten")
        visit(store)
        XCTAssertEqual(store.openings.visit?.unreadDropped, false, "a full log, and every entry that dropped out was read")

        for _ in 0...EventStore.maxAuditEvents { store.add(entry("armed")) }   // one more than there is room for, none read
        store.drainIOForTesting()
        store = launch(clocks)
        visit(store)
        XCTAssertEqual(store.openings.visit?.unreadDropped, true, "one that nobody had read, after a launch")
        store.drainIOForTesting()
        store = launch(clocks)
        visit(store)
        XCTAssertEqual(store.openings.visit?.unreadDropped, true, "a visit that was cut short before it was shown does not end it")
        store.openings.theDropWasShown()
        store = launch(clocks)
        visit(store)
        XCTAssertEqual(store.openings.visit?.unreadDropped, false, "the header has said so")
    }

    /// What one read of iCloud brings and the limit takes at once never stood in the log, so it is not told. A guard; one that stood there is told since 1.18
    /// (Item290OtherDevicesPlacesTests).
    func testAnotherDevicesEntryThatComesAndGoesInOneReadIsNotToldOf() {
        let store = launch(Clocks())
        store.completeRestore()
        store.mergeFromCloud((0...EventStore.maxMirroredAuditEvents).map { entry("disarmed", from: "iPad", Double($0)) })
        XCTAssertEqual(store.events.count, EventStore.maxMirroredAuditEvents, "a control: the limit took one")
        visit(store)
        XCTAssertEqual(store.openings.visit?.unreadDropped ?? false, false)
        XCTAssertEqual(store.openings.visit?.unreadCopiesDropped ?? false, false)
    }

    /// A launch trims a log that is over its limit before it reads what was seen: what goes is judged once that is known. Red: never said.
    func testAnEntryThatALaunchTrimsIsJudgedByWhatWasSeen() throws {
        let root = try folder()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let log = (0...EventStore.maxAuditEvents).map { entry("armed", Double($0)) }   // one too many, the newest first
        for seen in [true, false] {
            try JSONEncoder().encode(log).write(to: root.appendingPathComponent("events.json"))
            try JSONEncoder().encode(seen ? log.map(\.id) : []).write(to: root.appendingPathComponent(EventStore.seenFileName))
            let store = launch(Clocks())
            XCTAssertEqual(store.events.count, EventStore.maxAuditEvents, "a control: trimmed")
            visit(store)
            XCTAssertEqual(store.openings.visit?.unreadDropped, !seen, "seen before: \(seen)")
            store.openings.theDropWasShown()
            store.drainIOForTesting()
        }
    }

    // MARK: - The files

    /// The header's two files are no evidence of an earlier install, as the seen mark is none: a launch without a PIN would ask for its
    /// recovery. Red: they are.
    func testTheHeadersFilesAreNoEvidence() throws {
        let root = try folder()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in [LogOpenings.fileName, LogOpenings.droppedFileName] { try Data("x".utf8).write(to: root.appendingPathComponent(name)) }
        XCTAssertFalse(KeychainService.hasPriorLocalEvidence(in: root))
    }
}
