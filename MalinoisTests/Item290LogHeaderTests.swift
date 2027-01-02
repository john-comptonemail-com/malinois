//
//  Item290LogHeaderTests.swift
//  MalinoisTests
//
//  BACKLOG item 290, "A header for the Event Log" (the developer, 2026-12-23; ADR 0124): what it says above the entries, and how
//  it is laid out. What is kept for it is in `Item290LogOpeningsTests`. Written before the change, red at that commit.
//

import CloudKit
import SwiftUI
import XCTest
@testable import Malinois

@MainActor
final class Item290LogHeaderTests: XCTestCase {

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem290LogHeader")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    // MARK: - The words

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        return calendar
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    private static let now = date(2026, 12, 23, 7, 5)

    private func entry(_ at: Date = Item290LogHeaderTests.now, _ kind: String? = nil, from device: String? = nil,
                       interrupted: Bool = false) -> Event {
        var event = Event(startDate: at, endDate: at, triggeredSensors: kind == nil && !interrupted ? [.motion] : [],
                          cloudSyncState: device == nil ? .localOnly : .synced, stateChange: kind, sourceDevice: device)
        if interrupted { event.interrupted = true }
        return event
    }

    /// The header's rows, "label: value", for `events`, the newest first, of which the first `unseen` were not seen.
    private func rows(_ last: LogOpenings.LastOpening?, _ events: [Event], unseen: Int = 0, dropped: Bool = false,
                      iCloud: EventLogHeader.ICloudRead = .finished) -> [String] {
        let new = Set(events.prefix(unseen).map(\.id))
        let visit = last.map { LogOpenings.Visit(last: $0, unseen: new, unreadDropped: dropped) }
        let words = EventLogHeader.Words(visit: visit, events: events, seen: Set(events.map(\.id)), iCloud: iCloud, now: Self.now, calendar: Self.calendar,
                                         locale: Locale(identifier: "en_US"))
        // iOS puts a narrow space before "AM".
        return (words?.rows ?? []).map { ($0.label + ": " + $0.value).replacingOccurrences(of: "\u{202F}", with: " ") }
    }

    /// Today and yesterday by their names, else the day, with its year when it is not this one. Red: there is no header.
    func testTheHeaderSaysWhenTheLogWasLastOpened() {
        let log = [entry(), entry(Self.date(2026, 12, 3))]
        for (at, words) in [(Self.date(2026, 12, 23, 3, 14), "Today, 3:14 AM"), (Self.date(2026, 12, 22, 20, 12), "Yesterday, 8:12 PM"),
                            (Self.date(2026, 12, 16, 18, 30), "Dec 16, 6:30 PM"), (Self.date(2025, 12, 23, 7, 5), "Dec 23, 2025, 7:05 AM")] {
            XCTAssertEqual(rows(.at(at), log), ["Last opened: " + words, "Since then: Nothing", "Total: 2 since Dec 3"])
        }
        XCTAssertEqual(rows(.notKnown, log, unseen: 1), ["Last opened: Unknown", "Since then: 1 event", "Total: 2 since Dec 3"])
        XCTAssertEqual(rows(.at(Self.now), [entry(), entry(Self.date(2025, 11, 3))]).last, "Total: 2 since Nov 3, 2025")
    }

    /// The first visit has no opening to count from, whatever is new: the total alone. An empty log has no header. Red: nothing.
    func testTheFirstVisitHasTheTotalAloneAndAnEmptyLogNoHeader() {
        let log = [entry(), entry(Self.date(2026, 12, 3))]
        XCTAssertEqual(rows(.never, log, unseen: 1), ["Total: 2 since Dec 3"])
        XCTAssertEqual(rows(nil, log), ["Total: 2 since Dec 3"])
        XCTAssertEqual(rows(.at(Self.now), []), [])
    }

    /// For how long the log was open: whole minutes, with the hours apart from an hour on; nothing under a minute, or where it is not known. Red: the time alone.
    func testTheHeaderSaysForHowLongTheLogWasOpen() {
        let log = [entry()], at = Self.date(2026, 12, 22, 21, 58)
        for (seconds, words) in [(nil, ""), (0, ""), (59.9, ""), (60, ", for 1 min"), (14 * 60 + 59, ", for 14 min"), (3_600, ", for 1 h"),
                                 (3_840, ", for 1 h 4 min"), (90_000, ", for 25 h")] as [(TimeInterval?, String)] {
            XCTAssertEqual(rows(.at(at, openFor: seconds), log).first, "Last opened: Yesterday, 9:58 PM" + words, "\(seconds ?? -1) seconds")
        }
    }

    /// Events and status entries apart, as the log's limits have them: an interrupted armed session's record is a status entry; another
    /// device's count with this phone's. Red: nothing.
    func testWhatCameSinceIsEventsAndStatusApart() {
        let cases: [([Event], String)] = [
            ([entry()], "1 event"), ([entry(), entry()], "2 events"), ([entry(Self.now, "armed")], "1 entry"),
            ([entry(Self.now, "armed"), entry(Self.now, "disarmed"), entry(Self.now, "armed")], "3 entries"), ([entry(), entry(Self.now, "armed")], "1 event, 1 other entry"),
            ([entry(Self.now, "disarmed"), entry(), entry(Self.now, "armed")], "1 event, 2 other entries"),
            ([entry(Self.now, interrupted: true), entry(Self.now, nil, from: "iPad"), entry(Self.now, "disarmed", from: "iPad")],
             "1 event, 2 other entries")
        ]
        for (new, words) in cases {
            XCTAssertEqual(rows(.at(Self.now), new + [entry(Self.date(2026, 12, 3))], unseen: new.count)[safe: 1], "Since then: " + words)
        }
    }

    /// "Nothing" is said once this visit's read of iCloud has run to its end. Until then it speaks of this device
    /// alone (beside astra-117-2). Counts, and the first visit, are as they were. Red: "Nothing" while iCloud had not been read.
    func testUntilICloudWasReadNothingIsSaidOfThisDeviceAlone() throws {
        let log = [entry(), entry(Self.date(2026, 12, 3))], last = LogOpenings.LastOpening.at(Self.date(2026, 12, 23, 3, 14))
        for (iCloud, words) in [(EventLogHeader.ICloudRead.notFinished, "Nothing on this device"), (.finished, "Nothing")] {
            XCTAssertEqual(rows(last, log, iCloud: iCloud)[safe: 1], "Since then: " + words, "\(iCloud)")
            XCTAssertEqual(rows(last, log, unseen: 1, iCloud: iCloud)[safe: 1], "Since then: 1 event", "\(iCloud)")
            XCTAssertEqual(rows(.never, log, iCloud: iCloud), ["Total: 2 since Dec 3"], "\(iCloud), the first visit")
        }
        let visit = LogOpenings.Visit(last: last, unseen: [], unreadDropped: false)
        let words = try XCTUnwrap(EventLogHeader.Words(visit: visit, events: log, seen: Set(log.map(\.id)), iCloud: .notFinished, now: Self.now,
                                                       calendar: Self.calendar, locale: Locale(identifier: "en_US")))
        XCTAssertTrue(words.spoken.contains(". Since then: Nothing on this device. Total: 2 since Dec 3"), "VoiceOver: \(words.spoken)")
    }

    /// The row that something was lost, last, and only then. VoiceOver hears the rows in the order they are read. Red: nothing.
    func testTheRowOnUnreadEntriesComesLastAndTheOrderIsHeard() throws {
        let log = [entry(), entry(Self.date(2026, 12, 3))]
        XCTAssertEqual(rows(.at(Self.date(2026, 12, 23, 3, 14)), log, unseen: 1, dropped: true),
                       ["Last opened: Today, 3:14 AM", "Since then: 1 event", "Total: 2 since Dec 3", "Log full: Unread entries dropped out"])
        let visit = LogOpenings.Visit(last: .notKnown, unseen: [], unreadDropped: true)
        let words = try XCTUnwrap(EventLogHeader.Words(visit: visit, events: log, seen: Set(log.map(\.id)), iCloud: .finished, now: Self.now, calendar: Self.calendar,
                                                       locale: Locale(identifier: "en_US")))
        XCTAssertEqual(words.spoken, "Last opened: Unknown. Since then: Nothing. Total: 2 since Dec 3. Log full: Unread entries dropped out")
    }

    /// While it is not known what was seen, as before the log can be read, what came since is left out and never "Nothing" (the outside look, astra-117c-8,
    /// gemini-117c-21). Red: "Nothing" stood above an entry nobody had read.
    func testWhatCameSinceIsLeftOutWhileItIsNotKnown() throws {
        for last in [LogOpenings.LastOpening.at(Self.date(2026, 12, 23, 3, 14)), .notKnown] {
            let words = try XCTUnwrap(EventLogHeader.Words(visit: LogOpenings.Visit(last: last, unseen: [], unreadDropped: false), events: [entry()], seen: nil,
                                                           iCloud: .finished, now: Self.now, calendar: Self.calendar, locale: Locale(identifier: "en_US")))
            XCTAssertNil(words.since)
            XCTAssertEqual(words.rows.map(\.label), ["Last opened", "Total"])
        }
    }

    /// Three of 1.17's sentences say at their end what they mean, and are whole in the log's row at any text size (gemini-117c-12). Red: cut after one line.
    func testTheArmingsNewSentencesAreWholeInTheLog() {
        var left = entry(interrupted: true)
        left.interruptionCause = InterruptionCause.backgroundedDuringCountdown.rawValue
        for row in [left, entry(Self.now, Event.stayedDisarmedKind), entry(Self.now, Event.guidedAccessEndedWhileArmingKind)] {
            XCTAssertNil(EventRow.summaryLineLimit(for: row), row.sensorSummary)
        }
        var locked = entry(interrupted: true)
        locked.interruptionCause = InterruptionCause.locked.rawValue
        XCTAssertEqual(EventRow.summaryLineLimit(for: locked), 1, "a control: another interruption as before")
    }

    // MARK: - On the screen

    private func phone() -> Item265ArmingPhone {
        let phone = Item265ArmingRig.phone()
        phone.store.completeRestore()
        return phone
    }

    /// Home's way into the log, behind its PIN, and out of it.
    private func route(_ phone: Item265ArmingPhone, _ open: Bool) {
        HomeView.eventLogPresentation(.init(get: { !open }, set: { _ in }), store: phone.store).wrappedValue = open
    }

    private func eventLog(_ phone: Item265ArmingPhone) throws -> [String] {
        try shownOnScreen(NavigationStack { EventLogView() }.environmentObject(phone.store).environmentObject(phone.engine)
            .environmentObject(phone.engine.cloud).environmentObject(phone.settings)).shown
    }

    /// The Event Log itself: the total alone on the first visit; then when it was last opened, and what came since, that which comes while it is
    /// open among it; and "Nothing on this device" on a visit with nothing new, since this phone was never verified and iCloud not read. Red: no
    /// header.
    func testTheEventLogHasTheHeader() throws {
        let phone = phone()
        XCTAssertFalse(try eventLog(phone).contains("Total"), "an empty log")
        phone.store.add(entry(Date()))
        route(phone, true)
        var shown = try eventLog(phone)
        XCTAssertTrue(shown.contains("Total"), "\(shown)")
        XCTAssertFalse(shown.contains("Last opened"), "the first visit: \(shown)")
        route(phone, false)

        phone.store.add(entry(Date(), "armed"))
        phone.store.add(entry(Date()))
        route(phone, true)
        shown = try eventLog(phone)
        XCTAssertTrue(shown.contains("Last opened") && shown.contains("1 event, 1 other entry"), "\(shown)")
        phone.store.mergeFromCloud([entry(Date(), nil, from: "iPad")])
        shown = try eventLog(phone)
        XCTAssertTrue(shown.contains("2 events, 1 other entry"), "one more came while it is open: \(shown)")
        XCTAssertFalse(shown.contains("Log full"), "\(shown)")
        phone.store.markSeenByATouch()   // a finger on the list
        phone.store.markSeenByATouch()   // and one on Back
        route(phone, false)

        route(phone, true)
        XCTAssertTrue(try eventLog(phone).contains("Nothing on this device"))
        route(phone, false)
    }

    /// The orange row stands for one visit: once shown it is said, and the next visit has none. Red: never there.
    func testTheRowOnUnreadEntriesStandsForOneVisit() throws {
        let phone = phone()
        for _ in 0...EventStore.maxAuditEvents { phone.store.add(entry(Date(), "armed")) }
        route(phone, true)
        XCTAssertTrue(try eventLog(phone).contains("Unread entries dropped out"))
        route(phone, false)
        route(phone, true)
        let shown = try eventLog(phone)
        XCTAssertFalse(shown.contains("Unread entries dropped out"), "\(shown)")
        XCTAssertTrue(shown.contains("Total"), "a control: the header")
        route(phone, false)
    }

    /// The line on this visit's read of iCloud keeps its room for the whole visit, so that no row moves under a finger. Under the header that is
    /// no more than its own text: the first entry stands lower by that than on a phone never verified, which has no such line. Red: by an empty row.
    func testTheFirstEntryFollowsTheHeaderAndStaysWhereItIs() async throws {
        final class Gate { var isOpen = false }
        let gate = Gate(), phone = try await Item265Rig.phone()
        _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress }
        var uploaded = entry(Date())
        uploaded.cloudSyncState = .synced   // else the line on what is not uploaded stands between the two
        phone.store.add(uploaded)
        phone.engine.cloudFetchForTesting = { _ in
            while !gate.isOpen { try? await Task.sleep(for: .milliseconds(10)) }
            return ([], true)
        }
        let recorder = OnScreenRecorder()
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UIHostingController(rootView: NavigationStack { EventLogView() }.environmentObject(phone.store)
            .environmentObject(phone.engine).environmentObject(phone.cloud).environment(\.onScreenRecorder, recorder))
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let checking = "Checking iCloud for new events…"
        let reads = await Item265Rig.waitUntil(timeout: 5) { recorder.shown.contains(checking) }
        XCTAssertTrue(reads, "it says that it reads: \(recorder.shown)")
        try await Task.sleep(for: .milliseconds(300))
        let meanwhile = try XCTUnwrap(recorder.frames[EventRow.summaryFrame], "a control: the entry's row")
        gate.isOpen = true
        let ended = await Item265Rig.waitUntil(timeout: 5) { !recorder.shown.contains(checking) }
        XCTAssertTrue(ended, "a control: the read's end")
        try await Task.sleep(for: .milliseconds(300))
        func distance(_ frames: [String: CGRect]) throws -> CGFloat {
            try XCTUnwrap(frames[EventRow.summaryFrame]).minY - XCTUnwrap(frames[EventLogHeader.place("Total")]).maxY
        }
        XCTAssertEqual(try XCTUnwrap(recorder.frames[EventRow.summaryFrame]).minY, meanwhile.minY, accuracy: 0.5, "no row moves")
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("never.json")
        let never = try await Item265Rig.phone(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        never.store.add(uploaded)
        let plain = try shownOnScreen(NavigationStack { EventLogView() }.environmentObject(never.store).environmentObject(never.engine)
            .environmentObject(never.cloud))
        XCTAssertFalse(plain.shown.contains(checking) || plain.shown.contains(EventLogView.readEnded), "a control: no such line: \(plain.shown)")
        let lower = try distance(recorder.frames) - distance(plain.frames)
        XCTAssertGreaterThan(lower, 5, "a control: the line's room")
        XCTAssertLessThan(lower, 30, "the first entry follows the header")
    }

    /// The same in the Event Log itself: while the visit's read runs, and once it has ended; offline, signed out, restricted, with another
    /// account named, and never verified, where none runs to its end. Red: "Nothing" in all of them.
    /// Each of these logs stays open, and is read live, well after the end of its read: until 1.18 the words were copied as the log came up,
    /// so a header that said "Nothing" only after a refused read passed (BACKLOG 290, astra-117c-11). How long a read takes to its end is seen
    /// here first, on the same machine; a refused one has fewer steps.
    func testTheEventLogSaysNothingOnThisDeviceUntilItHasReadICloud() async throws {
        let short = "Nothing", long = "Nothing on this device", clock = ContinuousClock()
        /// Read once and closed, and open again with nothing new.
        func secondVisit(_ phone: Item265Phone) async {
            _ = await Item265Rig.waitUntil(timeout: 5) { !phone.engine.cloudRestoreInProgress }
            var uploaded = entry(Date())
            uploaded.cloudSyncState = .synced
            phone.store.add(uploaded)
            phone.store.markAllSeen(opening: true)
            phone.store.markAllSeen()
            phone.store.markAllSeen(opening: true)
        }
        let phone = try await Item265Rig.phone()
        await secondVisit(phone)
        let answer = Item265Gate()
        defer { answer.open() }
        phone.engine.cloudFetchForTesting = { _ in
            await answer.wait()
            return ([], true)
        }
        let reading = try OpenLog(phone)
        defer { reading.close() }
        let underWay = await Item265Rig.waitUntil(timeout: 5) { answer.waiting && reading.shown.contains(long) }
        XCTAssertTrue(underWay, "while it reads: \(reading.shown)")
        XCTAssertFalse(reading.shown.contains(short), "while it reads: \(reading.shown)")
        answer.open()
        let ended = await Item265Rig.waitUntil(timeout: 5) { reading.shown.contains(short) }
        XCTAssertTrue(ended && !reading.shown.contains(long), "read to its end: \(reading.shown)")
        reading.close()

        let opened = clock.now, again = try OpenLog(phone)   // nothing holds this visit's read up
        defer { again.close() }
        let read = await Item265Rig.waitUntil(timeout: 5) { again.shown.contains(short) }
        XCTAssertTrue(read, "how long a read takes - a control: \(again.shown)")
        let wait = max(.milliseconds(500), (clock.now - opened) * 5)
        again.close()

        func staysSo(_ what: String, _ phone: Item265Phone) async throws {
            let log = try OpenLog(phone)
            defer { log.close() }
            try await Task.sleep(for: wait)
            XCTAssertTrue(log.shown.contains(long) && !log.shown.contains(short), "\(what): \(log.shown)")
            let ranToItsEnd = await phone.engine.readForTheOpenEventLog()
            XCTAssertFalse(ranToItsEnd, "\(what): no read runs to its end - a control")
        }
        phone.engine.simulateConnectivityForTesting(online: false)
        try await staysSo("offline", phone)
        phone.engine.simulateConnectivityForTesting(online: true)
        for status in [CloudExfiltrator.AccountState.noAccount, .restricted] {
            let phone = try await Item265Rig.phone()
            phone.engine.requiresCloudLeaseForTesting = true
            phone.cloud.accountIdentityForTesting = { throw CKError(.notAuthenticated) }
            phone.cloud.accountStatusForTesting = status
            await phone.cloud.refreshAccountState()   // signed out has an entry of its own (1.18), which the first visit sees
            await secondVisit(phone)
            try await staysSo("\(status)", phone)
        }
        let other = try await Item265Rig.phone()
        await secondVisit(other)
        other.engine.requiresCloudLeaseForTesting = true
        other.cloud.accountIdentityForTesting = { "account-b" }
        _ = await other.cloud.acquireCloudLease()
        try await staysSo("another account", other)
        let file = try XCTUnwrap(EventStore.rootOverrideForTesting).appendingPathComponent("never.json")
        let never = try await Item265Rig.phone(enrollment: CloudEnrollment(file: file, authenticate: { _ in true }))
        await secondVisit(never)
        never.engine.requiresCloudLeaseForTesting = true
        try await staysSo("never verified", never)
    }

    /// The Event Log in a window that stays up until `close()`, so that what it shows is read as it is at that moment.
    @MainActor
    private struct OpenLog {
        private let recorder = OnScreenRecorder()
        private let window: UIWindow

        var shown: [String] { recorder.shown }

        init(_ phone: Item265Phone) throws {
            window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
            window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
            window.rootViewController = UIHostingController(rootView: NavigationStack { EventLogView() }
                .environmentObject(phone.store).environmentObject(phone.engine).environmentObject(phone.cloud)
                .environment(\.onScreenRecorder, recorder))
            window.isHidden = false
        }

        func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    // MARK: - The layout

    /// The longer words are whole at every text size too, and when they go, as the read ends, the header keeps its height: no row moves under a finger. A
    /// guard, red only where the words are there and nothing keeps their room.
    func testNothingOnThisDeviceIsWholeAtEveryTextSizeAndLeavesNoGap() throws {
        let store = EventStore()
        store.completeRestore()
        store.add(entry(Self.date(2024, 12, 23)))
        for _ in 0..<110 { store.add(entry(Date())) }
        store.markAllSeen(opening: true)
        store.markAllSeen()
        store.markAllSeen(opening: true)
        try checkTheLayout(store, rows: 3, iCloud: .notFinished)
        try checkTheLayout(store, rows: 3, iCloud: .finished)
        for width in [CGFloat(320), 402] {
            for size in DynamicTypeSize.allCases {
                let heights = [EventLogHeader.ICloudRead.notFinished, .finished].map { iCloud in
                    UIHostingController(rootView: EventLogHeader(store: store, iCloud: iCloud).environment(\.dynamicTypeSize, size))
                        .sizeThatFits(in: CGSize(width: width, height: 10_000)).height
                }
                XCTAssertGreaterThan(heights[0], 10, "a control")
                XCTAssertEqual(heights[0], heights[1], accuracy: 0.5, "\(width), \(size)")
            }
        }
    }

    /// At the ordinary text size the total stands at the right, its lines beside the other two; at the largest below them. In between it is by
    /// what fits. Whichever it is, on the narrowest and an ordinary width nothing is cut, broken inside a word, or over the edge, and nothing
    /// lies over anything else. Red: no header.
    func testTheTotalMovesBelowWhenItNoLongerFitsAndNothingIsCut() throws {
        let store = EventStore()
        store.completeRestore()
        store.add(entry(Date().addingTimeInterval(-86_400 * 20)))
        store.markAllSeen(opening: true)
        store.markAllSeen()
        for _ in 0..<12 { store.add(entry(Date())) }
        for _ in 0...EventStore.maxAuditEvents { store.add(entry(Date(), "armed")) }
        store.markAllSeen(opening: true)
        try checkTheLayout(store, rows: 4)
    }

    /// A long total beside short words for the other two: what stands beside is whole there too, on each width where it stands so. Red (the
    /// independent look) if a grid gives the total no more than its share of the width, as a row of texts would; a guard if it does not.
    func testALongTotalBesideShortWordsIsNotCut() throws {
        let store = EventStore()
        store.completeRestore()
        store.add(entry(Self.date(2024, 12, 23)))
        for _ in 0..<110 { store.add(entry(Date())) }
        store.markAllSeen(opening: true)
        store.markAllSeen()
        store.markAllSeen(opening: true)
        try checkTheLayout(store, rows: 3)
    }

    private func checkTheLayout(_ store: EventStore, rows: Int, iCloud: EventLogHeader.ICloudRead = .finished) throws {
        let words = try XCTUnwrap(EventLogHeader.Words(visit: store.openings.visit, events: store.events, seen: store.seenIDs, iCloud: iCloud))
        XCTAssertEqual(words.rows.count, rows, "a control: every row")
        let opened = try XCTUnwrap(words.opened), since = try XCTUnwrap(words.since)
        for width in [CGFloat(320), 402] {
            for size in [DynamicTypeSize.xSmall, .large, .xxLarge, .accessibility1, .accessibility3, .accessibility5] {
                let what = "\(width), \(size)"
                let frames = try shownOnScreen(EventLogHeader(store: store, iCloud: iCloud).environment(\.dynamicTypeSize, size),
                                               in: CGSize(width: width, height: 1_200)).frames
                func frame(_ text: String) throws -> CGRect { try XCTUnwrap(frames[EventLogHeader.place(text)], "\(what): no \"\(text)\"") }
                for row in words.rows {
                    for (text, weight) in [(row.label, Font.Weight.regular), (row.value, .semibold)] {
                        let drawn = try frame(text)
                        XCTAssertGreaterThanOrEqual(drawn.minX, -0.5, "\(what): \(text)")
                        XCTAssertLessThanOrEqual(drawn.maxX, width + 0.5, "\(what): \(text)")
                        XCTAssertGreaterThanOrEqual(drawn.height + 1, height(text, weight, size, in: drawn.width), "\(what): \"\(text)\" is cut")
                        for word in text.split(separator: " ") {
                            XCTAssertGreaterThanOrEqual(drawn.width + 1, self.width(String(word), weight, size), "\(what): \"\(text)\" is broken")
                        }
                    }
                }
                let parts = try words.rows.flatMap { try [frame($0.label), frame($0.value)] }
                for (index, one) in parts.enumerated() {
                    for other in parts[(index + 1)...] {
                        XCTAssertFalse(one.insetBy(dx: 0.5, dy: 0.5).intersects(other.insetBy(dx: 0.5, dy: 0.5)), "\(what): \(one) over \(other)")
                    }
                }
                let total = try frame(words.total.value), beside = total.minY < (try frame(since.value)).maxY - 1
                if beside {
                    XCTAssertEqual(total.maxX, width, accuracy: 1, "\(what): at the right edge")
                    XCTAssertEqual(total.midY, try frame(since.value).midY, accuracy: 1, what)
                    XCTAssertEqual(try frame(words.total.label).midY, try frame(opened.value).midY, accuracy: 1, what)
                }
                if let dropped = words.dropped {
                    XCTAssertGreaterThan(try frame(dropped.label).minY, total.maxY - 1, "\(what): the orange row is the last")
                }
                if size == .large, width == 402 { XCTAssertTrue(beside, "at the ordinary size, beside") }
                if size == .accessibility5 { XCTAssertFalse(beside, "at the largest, below") }
            }
        }
    }

    private func text(_ text: String, _ weight: Font.Weight, _ size: DynamicTypeSize, in width: CGFloat) -> CGSize {
        UIHostingController(rootView: Text(text).font(.caption2).fontWeight(weight).environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: width, height: 10_000))
    }

    private func height(_ words: String, _ weight: Font.Weight, _ size: DynamicTypeSize, in width: CGFloat) -> CGFloat {
        text(words, weight, size, in: width + 1).height
    }

    private func width(_ words: String, _ weight: Font.Weight, _ size: DynamicTypeSize) -> CGFloat {
        text(words, weight, size, in: 10_000).width
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
