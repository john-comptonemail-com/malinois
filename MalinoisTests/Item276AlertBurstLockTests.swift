//
//  Item276AlertBurstLockTests.swift
//  MalinoisTests
//
//  BACKLOG 276, feature 4's neon-3 (Gemini 4 Neon's, item 275; rare compound, Low; 1.16 RULED (a)): each alert
//  extension reads its record of tamper arrivals, decides, and writes the record after it as one step, under one lock
//  that both extensions' code shares, with the time read inside it. Two tamper alerts handled at the same instant by one
//  extension's process cannot both read the record before either writes it (a fourth alert sounding as a third, an
//  arrival lost from the record), and the arrivals are written in the order of their times (a later one written first
//  read as the clock moved back, which started the record afresh and sounded). Written before the change, red at that
//  commit.
//

import CloudKit
import UserNotifications
import XCTest
@testable import Malinois

final class Item276AlertBurstLockTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private var suites: [String] = []

    override func tearDown() {
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        super.tearDown()
    }

    /// A fresh suite of `ThreadedDefaults`, whose first `meetingReads` reads of a record meet (see the class).
    fileprivate func defaults(meetingReads: Int = 0) throws -> ThreadedDefaults {
        let suite = "Item276BurstLock-\(UUID().uuidString)"
        suites.append(suite)
        let defaults = try XCTUnwrap(ThreadedDefaults(suiteName: suite))
        defaults.meetingReads = meetingReads
        return defaults
    }

    /// A tamper push as the tamper subscription sends it, with its sound (item 265's burst tests' form).
    private static func push(subscriptionID: String) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Malinois"
        content.body = "Tamper detected on your device"
        content.sound = .default
        content.userInfo = ["aps": ["alert": ["title": "Malinois", "body": "Tamper detected on your device"],
                                    "content-available": 1, "mutable-content": 1, "sound": "default"],
                            "ck": ["ce": 2, "cid": "iCloud.com.johncompton.Malinois", "nid": UUID().uuidString,
                                   "qry": ["dbs": 2, "fo": 1, "rid": "meta-v2-" + UUID().uuidString,
                                           "sid": subscriptionID, "zid": "_defaultZone", "zoid": "_defaultOwner"]]]
        return content
    }

    /// The iPhone's extension, or the watch's, as each delivers a tamper alert from iCloud with none in the watch's list.
    enum Path: CaseIterable, Sendable {
        case iPhone, watch

        /// The level the path shows the alert at, as its raw value.
        func deliver(now: @autoclosure () -> Date, defaults: UserDefaults) -> UInt {
            switch self {
            case .iPhone:
                return NotificationService.deliver(Item276AlertBurstLockTests.push(subscriptionID:
                    NotificationService.tamperSubscriptionID), now: now(), defaults: defaults, key: "burst")
                    .interruptionLevel.rawValue
            case .watch:
                return WatchNotificationService.deliver(Item276AlertBurstLockTests.push(subscriptionID:
                    WatchAlertPairing.tamperSubscriptionID), deliveredIdentifiers: [], now: now(), defaults: defaults,
                    key: "burst").interruptionLevel.rawValue
            }
        }
    }

    // MARK: - Two at once

    /// Two arrivals before which the record holds two: each read alone, the first is the third and sounds, the second the
    /// fourth and comes quietly; the record then holds all four. Here both read the record at the same moment: with the
    /// lock the second waits for the first's write. Red: both read two, both sound, and the record holds three.
    func testTwoAlertsAtOnceAreDecidedOneAfterTheOther() throws {
        for path in Path.allCases {
            let defaults = try defaults(meetingReads: 2)
            AlertBurst.commit(AlertBurst.Record(arrivals: [base.addingTimeInterval(-20), base.addingTimeInterval(-10)],
                                                burstLast: nil, lastSounded: base.addingTimeInterval(-10)),
                              defaults: defaults, key: "burst")
            let levels = Collected<UInt>()
            let base = self.base, shared = Shared(defaults: defaults)
            let finished = Self.onThreads([
                { levels.add(path.deliver(now: base, defaults: shared.defaults)) },
                { levels.add(path.deliver(now: base, defaults: shared.defaults)) },
            ])
            XCTAssertTrue(finished, "\(path): both delivered")
            let loud = UNNotificationInterruptionLevel.timeSensitive.rawValue
            let quiet = UNNotificationInterruptionLevel.passive.rawValue
            XCTAssertEqual(levels.all.filter { $0 == loud }.count, 1, "\(path): one sounds: \(levels.all)")
            XCTAssertEqual(levels.all.filter { $0 == quiet }.count, 1, "\(path): the other comes quietly")
            XCTAssertEqual(AlertBurst.record(defaults: defaults, key: "burst").arrivals.count, 4,
                           "\(path): the record holds every arrival")
        }
    }

    /// The first arrival reads its time slowly, and the second, a second later, comes while it does: with the time read
    /// inside the lock the second waits, so the record takes them in the order of their times, both kept. Red: the
    /// second is written first, and the first then reads as the clock moved back, starting the record afresh with it
    /// alone.
    func testTheTimeIsReadInsideTheLock() throws {
        for path in Path.allCases {
            let defaults = try defaults(), shared = Shared(defaults: defaults)
            let first = base, second = base.addingTimeInterval(1)
            let meeting = SlowClock()
            Thread {
                _ = path.deliver(now: meeting.read(returning: first), defaults: shared.defaults)
                meeting.firstDone.signal()
            }.start()
            XCTAssertEqual(meeting.reading.wait(timeout: .now() + 2), .success, "\(path): the first reads its time")
            Thread {
                _ = path.deliver(now: second, defaults: shared.defaults)
                meeting.secondDone.signal()
            }.start()
            XCTAssertEqual(meeting.firstDone.wait(timeout: .now() + 3), .success, "\(path): the first finished")
            XCTAssertEqual(meeting.secondDone.wait(timeout: .now() + 3), .success, "\(path): the second finished")
            XCTAssertEqual(AlertBurst.record(defaults: defaults, key: "burst").arrivals, [first, second],
                           "\(path): both arrivals, in their times' order")
        }
    }

    // MARK: - The watch's list of alerts still to be shown

    /// On the watch, one alert is written down on the link's own thread at the very moment another is taken off the list on the main
    /// one: the list then holds the new one. Without one lock around each read, change and write it could be forgotten, and one whose
    /// wake ends before it is shown would never appear (BACKLOG 290, the audit's 145). Both read the list at the same moment, as above.
    func testAnAlertWrittenDownWhileAnotherIsTakenOffStaysOwed() throws {
        for takenOffFirst in [true, false] {
            let defaults = try defaults()
            let shown = WatchAlertMessage(kind: .tamper, eventID: UUID(), at: base)
            let new = WatchAlertMessage(kind: .tamper, eventID: UUID(), at: base.addingTimeInterval(1))
            WatchRelayOwed.note(shown, defaults: defaults)
            XCTAssertEqual(WatchRelayOwed.all(defaults: defaults).map(\.eventID), [shown.eventID], "- a control: owed")
            defaults.meet(next: 2)
            let shared = Shared(defaults: defaults)
            let takeOff: @Sendable () -> Void = { WatchRelayOwed.handled(shown.notificationIdentifier, defaults: shared.defaults) }
            let writeDown: @Sendable () -> Void = { WatchRelayOwed.note(new, defaults: shared.defaults) }
            XCTAssertTrue(Self.onThreads(takenOffFirst ? [takeOff, writeDown] : [writeDown, takeOff]), "- a control: both ended")
            XCTAssertEqual(WatchRelayOwed.all(defaults: defaults).map(\.eventID), [new.eventID], "the new one alone is owed")
        }
    }

    // MARK: - Threads

    /// Runs each of `bodies` on a thread of its own, together, and answers whether all ended within `timeout`.
    private static func onThreads(_ bodies: [@Sendable () -> Void], timeout: TimeInterval = 5) -> Bool {
        let ended = Ended()
        for body in bodies {
            ended.group.enter()
            Thread { body(); ended.group.leave() }.start()
        }
        return ended.group.wait(timeout: .now() + timeout) == .success
    }
}

/// The threads' group, shared with them.
private final class Ended: @unchecked Sendable {
    let group = DispatchGroup()
}

/// What the threads report, under a lock.
private final class Collected<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value] = []

    func add(_ value: Value) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var all: [Value] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

/// A clock that, when read, says so (`reading`) and then waits, at most half a second, for the second arrival to finish
/// (`secondDone`) before it answers: the first arrival's time is read while the second comes. `firstDone`: the first
/// arrival's delivery ended.
private final class SlowClock: @unchecked Sendable {
    let reading = DispatchSemaphore(value: 0)
    let firstDone = DispatchSemaphore(value: 0)
    let secondDone = DispatchSemaphore(value: 0)

    func read(returning time: Date) -> Date {
        reading.signal()
        if secondDone.wait(timeout: .now() + 0.5) == .success { secondDone.signal() }   // left for the test's own wait
        return time
    }
}

/// User defaults the tests' threads share (Apple documents `UserDefaults` as safe to use from any thread). The first
/// `meetingReads` reads of a record each wait, at most half a second, until that many have begun: two deliveries that
/// both read the record before either writes it, as two threads of one process can. With one lock around the read, the
/// decision and the write, the second cannot read until the first has written, so the first's wait runs out and the two
/// go in turn.
private final class ThreadedDefaults: UserDefaults {
    var meetingReads = 0
    private let lock = NSLock()
    private var reads = 0
    private let met = DispatchSemaphore(value: 0)

    override func dictionary(forKey defaultName: String) -> [String: Any]? {
        meet()
        return super.dictionary(forKey: defaultName)
    }

    /// The watch's list of alerts still to be shown is kept as data (BACKLOG 290).
    override func data(forKey defaultName: String) -> Data? {
        meet()
        return super.data(forKey: defaultName)
    }

    /// The next `count` reads meet, whatever was read before.
    func meet(next count: Int) {
        lock.lock()
        defer { lock.unlock() }
        reads = 0
        meetingReads = count
    }

    private func meet() {
        lock.lock()
        reads += 1
        let read = reads, meeting = meetingReads
        lock.unlock()
        if read <= meeting {
            if read == meeting {
                for _ in 1..<max(meeting, 1) { met.signal() }   // the last to begin lets the others go
            } else {
                _ = met.wait(timeout: .now() + 0.5)
            }
        }
    }
}

/// `ThreadedDefaults` as the threads share it. A box, and not `@unchecked Sendable` on the class: Swift 6.4.4 does not take that
/// word for a subclass of `UserDefaults` when it compiles this file together with certain others, and which those are goes by the
/// Mac's number of cores (Xcode Cloud's build 41 stopped here, on code that had compiled on the owner's Mac; BACKLOG 290).
private struct Shared: @unchecked Sendable {
    let defaults: ThreadedDefaults
}
