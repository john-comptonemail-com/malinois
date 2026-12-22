//
//  Item265BurstReminderTests.swift
//  MalinoisTests
//
//  BACKLOG 265's group 4, part 6 (docs/design/icloud-devices.md; ADR 0113): during a running burst of tamper alerts, the
//  first alert at least ten minutes after the last one that sounded is Time Sensitive with its sound again. On each path
//  the decision is made once and the same one goes to the record and to the delivery; an arrival moves the burst's
//  last-sounded time only when the path shows it Time Sensitive with its sound.
//

import CloudKit
import UserNotifications
import XCTest
@testable import Malinois

@MainActor
final class Item265BurstReminderTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    /// A suite of defaults of the test's own, removed by name when the test ends, and checked gone after (f6d9: the
    /// tests passed with the removal left out). Teardown blocks run last in, first out: the check, registered first,
    /// runs after the removal.
    private func defaults() throws -> UserDefaults {
        let suite = "Item265Burst-\(UUID().uuidString)"
        addTeardownBlock {   // a removed domain reads as empty
            XCTAssertTrue(UserDefaults.standard.persistentDomain(forName: suite)?.isEmpty ?? true, "the suite removed")
        }
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    /// The decisions for arrivals at `seconds` after `base`, each through the rule and the record it leaves; every one
    /// shown with its sound when not quiet.
    private func quietness(_ seconds: [TimeInterval]) -> [Bool] {
        var record = AlertBurst.Record(arrivals: [], burstLast: nil)
        return seconds.map { offset in
            let arrival = AlertBurst.arrive(base.addingTimeInterval(offset), after: record)
            record = arrival.record
            return arrival.quiet
        }
    }

    /// The offsets in `seconds` whose arrival was not quiet.
    private func loud(_ seconds: [TimeInterval]) -> [TimeInterval] {
        zip(seconds, quietness(seconds)).filter { !$0.1 }.map(\.0)
    }

    // MARK: - The rule

    /// Tamper alerts every 20 seconds for 25 minutes: the first three sound, then the first one at least ten minutes after
    /// the third, then the first ten minutes after that; the rest are quiet. Red: all quiet after the first three.
    func testAFloodSoundsAgainTenMinutesAfterTheLastThatSounded() {
        let every20 = (0..<75).map { Double($0) * 20 }
        XCTAssertEqual(loud(every20), [0, 20, 40, 640, 1240])
    }

    /// Control: a burst's first three sound and its fourth is quiet; a lone alert long after sounds.
    func testTheFirstThreeAndALoneAlertAreAsBefore() {
        XCTAssertEqual(quietness([0, 10, 20, 30]), [false, false, false, true])
        XCTAssertEqual(quietness([0, 1_000]), [false, false])
    }

    /// A record of the earlier form has no last-sounded time: the next arrival of a running burst sounds, and the one after
    /// it is quiet again. Red: quiet.
    func testARecordOfTheEarlierFormLetsTheNextArrivalOfARunningBurstSound() {
        let before = AlertBurst.Record(arrivals: [0.0, 10, 20, 30].map { base.addingTimeInterval($0) },
                                       burstLast: base.addingTimeInterval(30))
        let first = AlertBurst.arrive(base.addingTimeInterval(40), after: before)
        XCTAssertFalse(first.quiet, "the first slot after the update sounds")
        XCTAssertEqual(first.record.lastSounded, base.addingTimeInterval(40))
        XCTAssertTrue(AlertBurst.arrive(base.addingTimeInterval(50), after: first.record).quiet, "the next is quiet")
    }

    /// Control: a clock set back starts the record afresh, and that arrival sounds.
    func testAClockSetBackStartsAfreshAsBefore() {
        let before = AlertBurst.Record(arrivals: [0.0, 10, 20, 30].map { base.addingTimeInterval($0) },
                                       burstLast: base.addingTimeInterval(30), lastSounded: base.addingTimeInterval(20))
        let arrival = AlertBurst.arrive(base.addingTimeInterval(25), after: before)
        XCTAssertFalse(arrival.quiet)
        XCTAssertEqual(arrival.record.arrivals, [base.addingTimeInterval(25)])
        XCTAssertNil(arrival.record.burstLast)
    }

    /// Control: the 150-second gap ends a burst as before; 149 seconds does not.
    func testTheGapsBoundaryIsAsItWas() {
        XCTAssertEqual(quietness([0, 10, 20, 30, 179]), [false, false, false, true, true])
        XCTAssertEqual(quietness([0, 10, 20, 30, 180]), [false, false, false, true, false])
    }

    /// A sparse run longer than the record's fifty arrivals (one every 40 seconds) still sounds every ten minutes. Red:
    /// quiet to the end.
    func testASparseRunLongerThanTheRecordSoundsEveryTenMinutes() {
        let run = [0.0, 10, 20] + (1...60).map { 20 + Double($0) * 40 }
        XCTAssertEqual(loud(run), [0, 10, 20, 620, 1_220, 1_820, 2_420])
    }

    /// A short rapid replay (forty arrivals a second apart) sounds three times, all inside the ten minutes.
    func testAShortRapidReplaySoundsThreeTimes() {
        XCTAssertEqual(loud((0..<40).map(Double.init)), [0, 1, 2])
    }

    // MARK: - Through the iPhone's extension

    private static let tamperBody = CloudExfiltrator.makeTamperSubscription().notificationInfo?.alertBody ?? ""

    /// An iCloud tamper push as the subscription sends it, with its sound unless `sound` is false.
    private static func push(subscriptionID: String = NotificationService.tamperSubscriptionID, sound: Bool = true,
                             recordName: String = "meta-v2-" + UUID().uuidString) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Malinois"
        content.body = tamperBody
        content.sound = sound ? .default : nil
        content.userInfo = ["aps": ["alert": ["title": "Malinois", "body": tamperBody], "content-available": 1,
                                    "mutable-content": 1, "sound": "default"],
                            "ck": ["ce": 2, "cid": "iCloud.com.johncompton.Malinois", "nid": UUID().uuidString,
                                   "qry": ["dbs": 2, "fo": 1, "rid": recordName, "sid": subscriptionID,
                                           "zid": "_defaultZone", "zoid": "_defaultOwner"]]]
        return content
    }

    /// A running burst in `defaults` under `key`, by the new form: its last arrival 40 seconds before `now`, the one
    /// that sounded `sounded` seconds before.
    private func runningBurst(_ defaults: UserDefaults, key: String, now: Date, sounded: TimeInterval) {
        AlertBurst.commit(AlertBurst.Record(arrivals: [120.0, 80, 40].map { now.addingTimeInterval(-$0) },
                                            burstLast: now.addingTimeInterval(-40),
                                            lastSounded: now.addingTimeInterval(-sounded)),
                          defaults: defaults, key: key)
    }

    /// Ten minutes after the last that sounded, the iPhone's extension shows the next tamper alert Time Sensitive with its
    /// sound, and the one after it quietly. Red: both quiet.
    func testTheIPhonesExtensionSoundsTheReminderThenQuietsTheNext() throws {
        let defaults = try defaults()
        let now = base.addingTimeInterval(10_000)
        runningBurst(defaults, key: "burst", now: now, sounded: 610)
        let reminder = NotificationService.deliver(Self.push(), now: now, defaults: defaults, key: "burst")
        XCTAssertEqual(reminder.interruptionLevel, .timeSensitive)
        XCTAssertNotNil(reminder.sound)
        XCTAssertEqual(reminder.body, Self.tamperBody, "the words as sent")
        let next = NotificationService.deliver(Self.push(), now: now.addingTimeInterval(10), defaults: defaults, key: "burst")
        XCTAssertEqual(next.interruptionLevel, .passive)
        XCTAssertEqual(AlertBurst.record(defaults: defaults, key: "burst").lastSounded, now, "the reminder's time kept")
    }

    /// Control: inside the ten minutes the running burst stays quiet.
    func testTheIPhonesExtensionKeepsARunningBurstQuietInsideTheTenMinutes() throws {
        let defaults = try defaults()
        let now = base.addingTimeInterval(10_000)
        runningBurst(defaults, key: "burst", now: now, sounded: 300)
        XCTAssertEqual(NotificationService.deliver(Self.push(), now: now, defaults: defaults, key: "burst").interruptionLevel,
                       .passive)
    }

    /// A tamper alert due a reminder but sent with no sound is shown Time Sensitive and does not move the last-sounded
    /// time, so the next audible one sounds (-57). Red: both quiet.
    func testASoundlessReminderDoesNotSpendTheSlot() throws {
        let defaults = try defaults()
        let now = base.addingTimeInterval(10_000)
        runningBurst(defaults, key: "burst", now: now, sounded: 610)
        let soundless = NotificationService.deliver(Self.push(sound: false), now: now, defaults: defaults, key: "burst")
        XCTAssertEqual(soundless.interruptionLevel, .timeSensitive)
        XCTAssertNil(soundless.sound)
        XCTAssertEqual(AlertBurst.record(defaults: defaults, key: "burst").lastSounded, now.addingTimeInterval(-610),
                       "the slot not spent")
        let audible = NotificationService.deliver(Self.push(), now: now.addingTimeInterval(10), defaults: defaults, key: "burst")
        XCTAssertEqual(audible.interruptionLevel, .timeSensitive)
        XCTAssertNotNil(audible.sound)
    }

    // MARK: - Through the watch's extension

    /// An iCloud copy of an alert the relay already showed, due a reminder, is shown quietly (the relayed copy tapped) and
    /// does not spend the reminder's slot: the next iCloud tamper alert sounds (-9). Red: the paired copy took the slot
    /// (or there was no reminder).
    func testAPairedCopyNeverTakesTheReminderSlot() throws {
        let defaults = try defaults()
        let now = base.addingTimeInterval(10_000)
        runningBurst(defaults, key: "burst", now: now, sounded: 610)
        let event = UUID()
        let relayed = WatchAlertPairing.Pair(kind: .tamper, eventID: event).relayIdentifier
        let paired = WatchNotificationService.deliver(
            Self.push(subscriptionID: WatchAlertPairing.tamperSubscriptionID, recordName: "meta-v2-" + event.uuidString),
            deliveredIdentifiers: [relayed], now: now, defaults: defaults, key: "burst")
        XCTAssertEqual(paired.interruptionLevel, .passive, "the relayed copy tapped")
        let next = WatchNotificationService.deliver(Self.push(subscriptionID: WatchAlertPairing.tamperSubscriptionID),
                                                    deliveredIdentifiers: [], now: now.addingTimeInterval(10),
                                                    defaults: defaults, key: "burst")
        XCTAssertEqual(next.interruptionLevel, .timeSensitive, "the reminder still due")
        XCTAssertNotNil(next.sound)
    }

    /// A watch that has shown only copies the relay already showed (none of them sounded) sounds the first alert of the
    /// burst it has no copy of: a record says what last sounded, "nothing yet" included (gpt6.2-astra-1). Red: quiet.
    func testAWatchThatShowedOnlyPairedCopiesSoundsTheFirstUnpairedAlert() throws {
        let defaults = try defaults()
        for offset in [0.0, 10, 20] {
            let event = UUID()
            let relayed = WatchAlertPairing.Pair(kind: .tamper, eventID: event).relayIdentifier
            let paired = WatchNotificationService.deliver(
                Self.push(subscriptionID: WatchAlertPairing.tamperSubscriptionID, recordName: "meta-v2-" + event.uuidString),
                deliveredIdentifiers: [relayed], now: base.addingTimeInterval(offset), defaults: defaults, key: "burst")
            XCTAssertEqual(paired.interruptionLevel, .passive, "the relayed copy tapped")
        }
        let unpaired = WatchNotificationService.deliver(Self.push(subscriptionID: WatchAlertPairing.tamperSubscriptionID),
                                                        deliveredIdentifiers: [], now: base.addingTimeInterval(30),
                                                        defaults: defaults, key: "burst")
        XCTAssertEqual(unpaired.interruptionLevel, .timeSensitive, "it sounds")
        XCTAssertNotNil(unpaired.sound)
    }

    /// An arrival that finds the clock moved back starts the record afresh from it; shown without its sound (a paired
    /// copy), it leaves "nothing yet" as the last that sounded, not a record read as an earlier version's (the rule of
    /// gpt6.2-astra-1, at a clock moved back). Red: no last-sounded time.
    func testAnArrivalAfterTheClockMovedBackShownWithoutItsSoundLeavesNothingSounded() {
        let later = base.addingTimeInterval(3_600)
        let before = AlertBurst.Record(arrivals: [later], burstLast: nil, lastSounded: later)
        let afresh = AlertBurst.arrive(base, after: before, sounds: false)
        XCTAssertFalse(afresh.quiet)
        XCTAssertEqual(afresh.record, AlertBurst.Record(arrivals: [base], burstLast: nil, lastSounded: .distantPast))
    }

    // MARK: - Through the watch app's relay

    /// The watch app's relay inbox with a clock, a store and a notification centre of its own, which refuses the next
    /// `failures` posts.
    @MainActor
    private final class RelayRig {
        let defaults: UserDefaults
        var clock: Date
        var posted: [UNNotificationRequest] = []
        var failures = 0
        private(set) var inbox: WatchRelayInbox!

        init(defaults: UserDefaults, clock: Date) {
            self.defaults = defaults
            self.clock = clock
            inbox = WatchRelayInbox(defaults: defaults, now: { [unowned self] in self.clock },
                                    post: { [unowned self] request in
                                        if self.failures > 0 {
                                            self.failures -= 1
                                            throw CocoaError(.featureUnsupported)
                                        }
                                        self.posted.append(request)
                                    })
        }

        /// A fresh relayed tamper alert, handled now.
        @discardableResult
        func tamper(at sent: Date? = nil) async -> Bool {
            await inbox.receive(WatchAlertMessage(kind: .tamper, eventID: UUID(), at: sent ?? clock.addingTimeInterval(-5)))
        }
    }

    /// Control (-34): three relayed alerts summed up (over an hour old), then a fresh one: it sounds, the summed ones not
    /// counting toward the burst.
    func testSummedUpRelayedAlertsDoNotCountTowardTheBurst() async throws {
        let relay = RelayRig(defaults: try defaults(), clock: base)
        for _ in 0..<3 { await relay.tamper(at: base.addingTimeInterval(-7_200)) }
        await relay.tamper()
        XCTAssertEqual(relay.posted.last?.content.interruptionLevel, .timeSensitive)
    }

    /// The relay: three quick alerts, then one every 40 seconds; the reminder ten minutes after the third is refused by
    /// the notification centre, which leaves the record as it was, so the next alert sounds (-34). Red: quiet.
    func testARefusedRelayedReminderLeavesTheRecordAndTheNextSounds() async throws {
        let relay = RelayRig(defaults: try defaults(), clock: base)
        for offset in [0.0, 10, 20] { relay.clock = base.addingTimeInterval(offset); await relay.tamper() }
        for k in 1...14 { relay.clock = base.addingTimeInterval(20 + Double(k) * 40); await relay.tamper() }
        XCTAssertEqual(relay.posted.count, 17)
        XCTAssertEqual(relay.posted.dropFirst(3).map(\.content.interruptionLevel).filter { $0 != .passive }, [],
                       "quiet inside the ten minutes")
        relay.failures = 1
        relay.clock = base.addingTimeInterval(20 + 15 * 40)   // 620 s: the reminder's slot
        await relay.tamper()
        XCTAssertEqual(relay.posted.count, 17, "the reminder was refused")
        relay.clock = base.addingTimeInterval(20 + 16 * 40)
        await relay.tamper()
        XCTAssertEqual(relay.posted.last?.content.interruptionLevel, .timeSensitive, "the next one is the reminder")
    }
}
