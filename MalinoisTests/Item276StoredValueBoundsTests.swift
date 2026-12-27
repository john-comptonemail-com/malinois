//
//  Item276StoredValueBoundsTests.swift
//  MalinoisTests
//
//  BACKLOG 276's feature 6, task C (item 270's #10; the owner's "a" for C1 to C4, 2026-12-17): values no writer of the
//  app stores, which a damaged or edited file can hold, are read within what the app writes. C1: the Apple Watch app's
//  owed alert whose count of refused posts is the largest integer is dropped at its next refusal, without a crash. C2:
//  the alert extensions' burst record with a last-sounded time that is not a finite number lets the flood's ten-minute
//  reminder sound. C3: a stored grace period out of Settings' range is read within 0 to 120 seconds. C4: a saved time
//  monitoring last ran that is not finite gives the interruption's record real times, which the log can save. Written
//  before the fixes, red at that commit; Item276HostileValuesFuzzTests found C1 and C2.
//
//  The end look's round (gpt6.3-astra's look at a3dada7; the owner's "a", 2026-12-17), written before its fixes and
//  red at that commit unless marked a guard: f6c1 to f6c3, three stored counts bounded before they are raised; f6c4,
//  the burst record's arrivals read as finite times only; three more readers the round's inventory of stored times
//  found (the removal marker's time, the restored brightness, the Pro trial's days left); and C2's and C4's tests
//  made to fail under the two mutations the look found unguarded (f6c13, f6c15).
//
//  The last round (Mythos 5.2's follow-up look at 4351bfd; the owner's "a", 2026-12-17): f6q1, the iCloud clean-up's
//  saved times later than now, red at its commit; f6c4's earlier form and the marker's reader made to fail under
//  Mythos's two surviving mutations (f6q4, f6q5).
//

import XCTest
@testable import Malinois

@MainActor
final class Item276StoredValueBoundsTests: XCTestCase {
    private let session = UUID().uuidString

    /// The stored values these tests write, removed before and after each.
    private static let keys = [MonitoringEngine.calmDisarmsKey, MonitoringEngine.cancelRunKey,
                               MonitoringEngine.lastMarkerAtKey, MonitoringEngine.lastMarkerWatchKey,
                               MonitoringEngine.armedLastRanKey]

    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MalinoisItem276StoredValueBounds")
        Self.clearTheirValues()
    }

    override func tearDown() {
        Self.clearTheirValues()
        Self.assertTheirValuesCleared()
        TestIsolation.tearDown()
        super.tearDown()
    }

    /// The stored values these tests write and the trial's debug start, cleared. XCTest's setUp and tearDown are not
    /// main-actor isolated but run on the main thread (item 97); only statics are touched, so no test is sent across.
    nonisolated private static func clearTheirValues() {
        MainActor.assumeIsolated {
            for key in keys { UserDefaults.standard.removeObject(forKey: key) }
            ProEntitlements.debugTrialStartOverride = nil
        }
    }

    /// The same, checked cleared at each test's end (f6r5: with tearDown's clearing left out, the next setUp cleared
    /// them again and every test passed).
    nonisolated private static func assertTheirValuesCleared() {
        MainActor.assumeIsolated {
            XCTAssertNil(ProEntitlements.debugTrialStartOverride, "the trial's debug start cleared")
            for key in keys { XCTAssertNil(UserDefaults.standard.object(forKey: key), "\(key) cleared") }
        }
    }

    /// A disarmed engine on a store of its own, its entitlement unresolved, so nothing reaches iCloud.
    private func disarmedEngine(store: EventStore = EventStore()) -> MonitoringEngine {
        TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store, cloud: CloudExfiltrator(),
                                             camera: FakeCamera(), entitlements: ProEntitlements.unresolvedForTesting()))
    }

    // MARK: - C1: the watch's owed alerts

    /// An owed alert whose stored count of refused posts is the largest integer (a damaged list): its next refusal drops
    /// it, and nothing traps. Red: the count's `+= 1` overflowed and stopped the app.
    func testAnOwedAlertWithTheLargestRefusalCountIsDroppedAtItsNextRefusal() throws {
        let suite = "Item276OwedCount-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let message = WatchAlertMessage(kind: .tamper, eventID: UUID(), at: Date(timeIntervalSinceReferenceDate: 786_000_000))
        let damaged = [WatchRelayOwed.Entry(kind: message.kind, eventID: message.eventID, at: message.at,
                                            refusedPosts: Int.max)]
        defaults.set(try JSONEncoder().encode(damaged), forKey: WatchRelayOwed.key)
        XCTAssertTrue(WatchRelayOwed.postRefused(message.notificationIdentifier, defaults: defaults), "dropped")
        XCTAssertEqual(WatchRelayOwed.all(defaults: defaults), [], "the list without it")
    }

    // MARK: - C2: the alert extensions' burst record

    /// A burst running in the record, its last-sounded time not a finite number (a damaged record), then a tamper alert
    /// every 20 seconds for 25 minutes: read as a record from before 1.15, the first alert sounds and the reminder every
    /// ten minutes after it, three separate sounds (f6c13: one sound at ten minutes met both earlier checks). Red: every
    /// alert of the flood came quietly.
    func testABurstRecordWhoseLastSoundedTimeIsNotFiniteStillSoundsTheReminder() throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        for lastSounded in [Double.nan, -Double.nan, Double.infinity, -Double.infinity] {
            let suite = "Item276Burst-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let arrivals = [-50.0, -40, -30, -20].map { base.timeIntervalSince1970 + $0 }   // a burst, running
            defaults.set(["arrivals": arrivals, "burstLast": base.timeIntervalSince1970 - 20, "lastSounded": lastSounded],
                         forKey: "burst")
            let sounded = (0..<75).map { Double($0) * 20 }.filter { offset in
                !AlertBurst.arriveRecorded(at: { base.addingTimeInterval(offset) }, sounds: true, defaults: defaults,
                                           key: "burst")
            }
            XCTAssertEqual(sounded, [0, AlertBurst.reminder, 2 * AlertBurst.reminder], "\(lastSounded)")
        }
    }

    // MARK: - C3: the grace period

    /// A stored grace period out of Settings' range (5 to 120 seconds; only a damaged or edited settings file holds one)
    /// is read within 0 to 120; a value in range is read as stored. Red: read as stored, and the largest integer stopped
    /// the app at the countdown's first tick.
    func testAStoredGracePeriodOutOfRangeIsReadWithinIt() throws {
        let key = "com.malinois.settings"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        for (stored, read) in [(Int.max, 120), (121, 120), (-5, 0), (Int.min, 0), (15, 15), (0, 0), (120, 120)] {
            let settings = AppSettings(alarm: true)
            settings.gracePeriodSeconds = stored
            UserDefaults.standard.set(try JSONEncoder().encode(settings), forKey: key)
            XCTAssertEqual(AppSettings.load().gracePeriodSeconds, read, "stored \(stored)")
        }
    }

    // MARK: - C4: the time monitoring last ran

    /// The launch after an interruption, the saved time monitoring last ran not a number: the record of the interruption
    /// has real times and the log saves it, a new reader finding it. Red: the record's start was not a number, so the
    /// journal and the log could not be written.
    func testANaNLastRunLeavesTheInterruptionsRecordSavable() throws {
        try checkTheRecordIsSavable(afterALastRunOf: .nan)
    }

    /// The same with minus infinity, which the record's start also took. Red: as above.
    func testAMinusInfinityLastRunLeavesTheInterruptionsRecordSavable() throws {
        try checkTheRecordIsSavable(afterALastRunOf: -.infinity)
    }

    /// The launch after an interruption of an armed session of this boot, the saved time monitoring last ran `saved`,
    /// with a record of the session at `sessionsRecord` in the log or none: the launch's record of the interruption,
    /// checked savable and with the times it has after no saved time (f6c15): its start the session's record's time, or
    /// with no record both times the launch's own.
    @discardableResult
    private func checkTheRecordIsSavable(afterALastRunOf saved: Double, sessionsRecord: Date? = nil,
                                         file: StaticString = #filePath, line: UInt = #line) throws -> Event {
        let now = try XCTUnwrap(BootStamp.current())
        let armed = BootStamp(bootTime: now.bootTime, takenAt: now.takenAt - 7_200)   // this boot: the app alone ended
        let defaults = UserDefaults.standard
        defaults.set(0.5, forKey: MonitoringEngine.armedMarkerKey)
        defaults.set(session, forKey: MonitoringEngine.armedSessionKey)
        defaults.set(armed.bootTime, forKey: MonitoringEngine.armedBootTimeKey)
        defaults.set(armed.takenAt, forKey: MonitoringEngine.armedBootStampAtKey)
        defaults.set(saved, forKey: MonitoringEngine.armedLastRanKey)
        let store = EventStore()
        if let sessionsRecord {
            var armed = Event(startDate: sessionsRecord, endDate: sessionsRecord, triggeredSensors: [], stateChange: "armed")
            armed.armedSession = session
            store.add(armed)
        }
        _ = TestIsolation.track(MonitoringEngine(settings: AppSettings(alarm: true), eventStore: store, cloud: CloudExfiltrator(),
                                                 camera: FakeCamera(), entitlements: ProEntitlements.unresolvedForTesting()))
        let record = try XCTUnwrap(store.events.first { $0.interrupted == true }, "the launch wrote its record",
                                   file: file, line: line)
        XCTAssertTrue(record.startDate.timeIntervalSinceReferenceDate.isFinite, "a real start", file: file, line: line)
        XCTAssertTrue(record.endDate.timeIntervalSinceReferenceDate.isFinite, "a real end", file: file, line: line)
        XCTAssertNotNil(EventStore.journalLine(for: record), "a line the journal can write", file: file, line: line)
        store.drainIOForTesting()
        XCTAssertTrue(EventStore().events.contains { $0.id == record.id }, "saved: a new reader finds it",
                      file: file, line: line)
        if let sessionsRecord {
            XCTAssertEqual(record.startDate.timeIntervalSince1970, sessionsRecord.timeIntervalSince1970, accuracy: 0.001,
                           "its start the session's record's time, as after no saved time", file: file, line: line)
        } else {
            XCTAssertEqual(record.startDate, record.endDate, "both times the launch's, as after no saved time",
                           file: file, line: line)
            XCTAssertLessThan(abs(record.startDate.timeIntervalSinceNow), 60, "the launch's time", file: file, line: line)
        }
        return record
    }

    /// The same with plus infinity (f6c15).
    func testAPlusInfinityLastRunLeavesTheInterruptionsRecordSavable() throws {
        try checkTheRecordIsSavable(afterALastRunOf: .infinity)
    }

    /// f6c15: a record of the armed session in the log an hour before, and the saved last-run time plus infinity: the
    /// interruption's record starts at that record's time, as after no saved time. A guard: fails under a reader that
    /// takes plus infinity as a time.
    func testAPlusInfinityLastRunStartsTheRecordAtTheSessionsRecord() throws {
        try checkTheRecordIsSavable(afterALastRunOf: .infinity,
                                    sessionsRecord: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) - 3_600))
    }

    /// f6c15 and the mutation gpt6.3-astra's look found unguarded (1970 read for a time that is not finite): a saved
    /// last-run time that is NaN or an infinity is read as none, and taken away. A guard: passes before the round's fixes.
    func testANonFiniteLastRunIsReadAsNone() {
        let engine = disarmedEngine()
        for saved in [Double.nan, -Double.nan, Double.infinity, -Double.infinity] {
            UserDefaults.standard.set(saved, forKey: MonitoringEngine.armedLastRanKey)
            XCTAssertNil(engine.saved.readAtAStart(startUp: nil).lastRan, "\(saved)")
            XCTAssertNil(UserDefaults.standard.object(forKey: MonitoringEngine.armedLastRanKey), "taken away (\(saved))")
        }
    }

    // MARK: - f6c1 to f6c3: stored counts bounded before they are raised

    /// f6c1: a calm disarm, the stored count of calm disarms the largest integer (a damaged or edited store): it asks for
    /// a rating, as from the third calm disarm on, the count saved stays small, and nothing traps. Red: the count's `+ 1`
    /// overflowed and stopped the app, after the disarm's entry and before the armed marker went.
    func testACalmDisarmOnTheLargestStoredCountAsksAndNothingTraps() {
        let engine = disarmedEngine()
        UserDefaults.standard.set(Int.max, forKey: MonitoringEngine.calmDisarmsKey)
        engine.noteDisarmForRatingRequest(watchStartedAt: Date())
        XCTAssertTrue(engine.ratingRequestPending, "it asks, as from the third calm disarm on")
        XCTAssertEqual(UserDefaults.standard.integer(forKey: MonitoringEngine.calmDisarmsKey),
                       MonitoringEngine.calmDisarmsBeforeRatingRequest + 1, "the count saved stays small")
    }

    /// f6c2: the requeue after iCloud's copies are found gone, on a row whose receipt generation is the largest integer
    /// (a damaged or edited log): requeued, its receipts voided, its generation left at the largest, and nothing traps;
    /// an ordinary row's generation still advances by one. Red: the generation's `+ 1` overflowed and stopped the app.
    func testARequeueOnTheLargestReceiptGenerationVoidsItsReceiptsAndNothingTraps() {
        func synced(_ generation: Int?) -> Event {
            let at = Date(timeIntervalSince1970: 1_800_000_000)
            var event = Event(startDate: at, endDate: at, triggeredSensors: [.touch], cloudSyncState: .synced)
            event.receiptEpoch = generation
            event.uploadedMedia = ["front"]
            return event
        }
        let requeued = EventStore.requeuedForReupload([synced(Int.max), synced(4), synced(nil)]).events
        XCTAssertEqual(requeued.map(\.receiptEpoch), [Int.max, 5, 1])
        XCTAssertTrue(requeued.allSatisfy { $0.uploadedMedia == nil && $0.cloudSyncState == .pending },
                      "each requeued, its receipts voided")
    }

    /// f6c3: a countdown cancelled within its run's minute, the run's record holding the largest cancel count (a damaged
    /// or edited log): the cancel counts on that record, which stays at the largest count, and nothing traps. The
    /// engine's arming asks for no PIN (Home does), so no Keychain. Red: the count's `+ 1` overflowed and stopped the app.
    func testACancelOnARunAtTheLargestCountStaysThereAndNothingTraps() throws {
        let store = EventStore()
        let settings = AppSettings(alarm: true)
        settings.gracePeriodSeconds = 60
        let engine = TestIsolation.track(MonitoringEngine(settings: settings, eventStore: store, cloud: CloudExfiltrator(),
                                                          camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .free),
                                                          timing: EngineCharacterizationTests.fastTiming,
                                                          thermalState: { .nominal }))
        engine.simulateGuidedAccessForTesting(on: true)
        func cancelACountdown() {
            engine.beginArming()
            engine.confirmGuidedAccessAndStartGrace()
            XCTAssertEqual(engine.state, .arming)
            engine.cancelArming()
            XCTAssertEqual(engine.state, .disarmed)
        }
        cancelACountdown()
        try markTheFirstFiveCancelsTold()   // BACKLOG 290, full-77
        var record = try XCTUnwrap(store.events.first { $0.stateChange == "armingCancelled" }, "the run's record")
        record.cancelCount = Int.max
        store.update(record)
        cancelACountdown()
        let cancels = store.events.filter { $0.stateChange == "armingCancelled" }
        XCTAssertEqual(cancels.map(\.id), [record.id], "it counts on the run's record")
        XCTAssertEqual(cancels.first?.cancelCount, Int.max, "which stays at the largest count")
    }

    // MARK: - f6c4 and C2: the burst record's times that are not finite

    /// f6c4: four tamper alerts 30, 20 and 10 seconds before a time and 10 seconds after it, the first one's stored time
    /// then not a finite number (a damaged record), and the clock moved back to that time: the next alert sounds, as when
    /// the record has real times only. In the record as it is now, and in the form before it: there a list of arrivals
    /// alone, a time that is not finite before the four, with no burst running, so that only the clock's check makes the
    /// alert sound (f6q4: written with a burst running, that form sounded whatever its arrivals). Red: a NaN first in the
    /// list hid the later time from the clock's check, and the alert came quietly.
    func testANonFiniteArrivalNeverHidesALaterOneFromTheClocksCheck() throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        for broken in [Double.nan, -Double.nan, Double.infinity, -Double.infinity] {
            for earlierForm in [false, true] {
                let suite = "Item276BurstArrivals-\(UUID().uuidString)"
                let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
                defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
                if earlierForm {
                    defaults.set([broken] + [-30.0, -20, -10, 10].map { base.timeIntervalSince1970 + $0 }, forKey: "burst")
                } else {
                    for offset in [-30.0, -20, -10, 10] {
                        _ = AlertBurst.arriveRecorded(at: { base.addingTimeInterval(offset) }, sounds: true, defaults: defaults,
                                                      key: "burst")
                    }
                    var stored = try XCTUnwrap(defaults.dictionary(forKey: "burst"))
                    var arrivals = try XCTUnwrap(stored["arrivals"] as? [Double])
                    arrivals[0] = broken
                    stored["arrivals"] = arrivals
                    defaults.set(stored, forKey: "burst")
                }
                let quiet = AlertBurst.arriveRecorded(at: { base }, sounds: true, defaults: defaults, key: "burst")
                XCTAssertFalse(quiet, "the clock moved back: it sounds (\(broken), \(earlierForm ? "the earlier form" : "now"))")
            }
        }
    }

    /// The burst record's times that are not finite numbers, which only a damaged or edited record has, read as none,
    /// in the record as it is now and in the form before it: such an arrival dropped, such a burst's last or last-sounded
    /// time absent (f6c13: both stored times checked directly; the mutation gpt6.3-astra's look found unguarded reads the
    /// record's burst's last unchecked). Red: such an arrival was read.
    func testABurstRecordsNonFiniteTimesReadAsNone() throws {
        let real = 1_800_000_000.0
        for broken in [Double.nan, -Double.nan, Double.infinity, -Double.infinity] {
            let suite = "Item276BurstRead-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            defaults.set(["arrivals": [broken, real], "burstLast": broken, "lastSounded": broken], forKey: "now")
            XCTAssertEqual(AlertBurst.record(defaults: defaults, key: "now"),
                           AlertBurst.Record(arrivals: [Date(timeIntervalSince1970: real)], burstLast: nil, lastSounded: nil),
                           "\(broken)")
            defaults.set([broken, real], forKey: "before")
            defaults.set(broken, forKey: AlertBurst.burstKey("before"))
            XCTAssertEqual(AlertBurst.record(defaults: defaults, key: "before"),
                           AlertBurst.Record(arrivals: [Date(timeIntervalSince1970: real)], burstLast: nil),
                           "the earlier form, \(broken)")
        }
    }

    /// A running burst's record whose burst's last is not a finite number decides the next alert as the same record with
    /// no burst's last does, in the record as it is now and in the form before it. A guard: passes before the round's
    /// fixes, and fails under the mutation that reads the record's burst's last unchecked (gpt6.3-astra's).
    func testANonFiniteBurstLastDecidesAsNone() throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let arrivals = [-50.0, -40, -30, -20].map { base.timeIntervalSince1970 + $0 }
        let lastSounded = base.timeIntervalSince1970 - 30
        func quiet(_ store: (UserDefaults) -> Void) throws -> Bool {
            let suite = "Item276BurstLast-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            store(defaults)
            return AlertBurst.arriveRecorded(at: { base }, sounds: true, defaults: defaults, key: "burst")
        }
        let withNone = try quiet { $0.set(["arrivals": arrivals, "lastSounded": lastSounded], forKey: "burst") }
        let withNoneBefore = try quiet { $0.set(arrivals, forKey: "burst") }
        for broken in [Double.nan, -Double.nan, Double.infinity, -Double.infinity] {
            let now = try quiet { $0.set(["arrivals": arrivals, "burstLast": broken, "lastSounded": lastSounded], forKey: "burst") }
            XCTAssertEqual(now, withNone, "the record now, \(broken)")
            let before = try quiet {
                $0.set(arrivals, forKey: "burst")
                $0.set(broken, forKey: AlertBurst.burstKey("burst"))
            }
            XCTAssertEqual(before, withNoneBefore, "the earlier form, \(broken)")
        }
    }

    // MARK: - The round's inventory of stored times: three more readers

    /// The time of the last "records removed before upload" marker saved as NaN or an infinity (a damaged or edited
    /// store): a marker is due while disarmed, as with no time saved, so the next removal writes one and its real time
    /// replaces the bad one. Red: with NaN neither of the due rule's comparisons held, and no marker came again while
    /// disarmed.
    func testANonFiniteMarkerTimeLeavesTheNextMarkerDue() {
        let engine = disarmedEngine()
        for broken in [Double.nan, -Double.nan, Double.infinity, -Double.infinity] {
            UserDefaults.standard.set(broken, forKey: MonitoringEngine.lastMarkerAtKey)
            XCTAssertNil(engine.lastUnsyncedRemovalMarker, "read as no marker (\(broken)); f6q5: the infinities too")
            XCTAssertTrue(MonitoringEngine.unsyncedRemovalMarkerIsDue(last: engine.lastUnsyncedRemovalMarker, armedSince: nil,
                                                                      now: Date()), "\(broken)")
        }
    }

    /// The brightness saved before an armed session, which the launch after an interruption restores, saved as NaN or an
    /// infinity (a damaged or edited store): the floor, 0.4, is restored. Red: NaN and plus infinity passed the floor.
    func testANonFiniteSavedBrightnessRestoresTheFloor() {
        for broken in [CGFloat.nan, CGFloat.infinity, -CGFloat.infinity] {
            XCTAssertEqual(MonitoringEngine.restoredBrightness(previous: broken), 0.4, "\(broken)")
        }
        XCTAssertEqual(MonitoringEngine.restoredBrightness(previous: 0.7), 0.7, "a real level, as it was")
        XCTAssertEqual(MonitoringEngine.restoredBrightness(previous: 0.1), 0.4, "the floor")
    }

    /// A Pro trial whose start reads as plus infinity or as a time past any calendar (a damaged or edited store; the
    /// debug override stands in for the stored start here), which the trial takes for a clock moved back, so the trial
    /// is active: its days left are the trial's length at most, and nothing traps. Not reached while the Early-Access
    /// program is open. Red: the days left's conversion to a whole number trapped.
    func testATrialStartPastAnyCalendarLeavesTheDaysLeftWithinTheTrial() {
        let entitlements = ProEntitlements(resolvedAs: .trial)
        for start in [Date(timeIntervalSince1970: .infinity), Date(timeIntervalSince1970: 1e300)] {
            ProEntitlements.debugTrialStartOverride = start
            XCTAssertEqual(entitlements.trialDaysRemaining, ProEntitlements.trialDays, "\(start.timeIntervalSince1970)")
        }
        ProEntitlements.debugTrialStartOverride = Date().addingTimeInterval(-10 * 86_400)
        XCTAssertEqual(entitlements.trialDaysRemaining, ProEntitlements.trialDays - 10, "a real start, as before")
    }

    // MARK: - The last round (Mythos 5.2's follow-up look; the owner's "a", 2026-12-17)

    /// f6q1: the automatic iCloud clean-up's saved success or attempt time later than now (plus infinity, or a time far
    /// ahead: the clock moved back, or a damaged or edited store) is not a recent run, as in the test alert's rule: the
    /// clean-up is due, and its own stamps then replace the time. A real recent run backs it off as before. Red: such a
    /// time stopped the clean-up for good.
    func testACleanUpTimeLaterThanNowLeavesTheCleanUpDue() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for later in [Date(timeIntervalSince1970: .infinity), now.addingTimeInterval(365 * 86_400), now.addingTimeInterval(1)] {
            XCTAssertTrue(MonitoringEngine.autoPurgeDue(lastSuccess: later, lastAttempt: nil, now: now), "success \(later)")
            XCTAssertTrue(MonitoringEngine.autoPurgeDue(lastSuccess: nil, lastAttempt: later, now: now), "attempt \(later)")
        }
        for broken in [Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: -.infinity)] {
            XCTAssertTrue(MonitoringEngine.autoPurgeDue(lastSuccess: broken, lastAttempt: broken, now: now), "due, as before")
        }
        XCTAssertFalse(MonitoringEngine.autoPurgeDue(lastSuccess: now.addingTimeInterval(-3_600), lastAttempt: nil, now: now),
                       "a success an hour ago backs it off, as before")
        XCTAssertFalse(MonitoringEngine.autoPurgeDue(lastSuccess: nil, lastAttempt: now, now: now), "an attempt just now, as before")
    }
}
