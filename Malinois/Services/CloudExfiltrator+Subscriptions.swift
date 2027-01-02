//
//  CloudExfiltrator+Subscriptions.swift
//  Malinois
//
//  What an alert to the owner's other devices looks like, and which of the account's subscriptions have to be saved again. Every function
//  here only looks at what it is given and answers; the saving stays in CloudExfiltrator.swift, whose class sits at the lint size limit.
//

import CloudKit
import Foundation

extension CloudExfiltrator {
    /// Pure (unit-tested): the tamper subscription — `metaRecordTypeV2`, match everything,
    /// a static body (no field of the record is plaintext, so none could be interpolated).
    nonisolated static func makeTamperSubscription() -> CKQuerySubscription {
        makeSubscription(recordType: metaRecordTypeV2, id: subscriptionID,
                         body: "Tamper detected on your device.")
    }

    /// Pure (unit-tested): the disarm subscription — `disarmSignalRecordTypeV2`,
    /// match everything (only disarms and cancelled countdowns are written to it), the same static
    /// shape; its sentence names both.
    nonisolated static func makeDisarmSubscription() -> CKQuerySubscription {
        makeSubscription(recordType: disarmSignalRecordTypeV2, id: disarmSubscriptionID,
                         body: "Malinois was disarmed, or arming was cancelled, on one of your devices.")
    }

    private nonisolated static func makeSubscription(recordType: String, id: String,
                                                     body: String) -> CKQuerySubscription {
        let subscription = CKQuerySubscription(
            recordType: recordType,
            predicate: NSPredicate(value: true),
            subscriptionID: id,
            options: [.firesOnRecordCreation])
        let info = CKSubscription.NotificationInfo()
        info.title = "Malinois"
        info.alertBody = body
        info.soundName = "default"
        info.shouldSendContentAvailable = true   // wake the other device to pull the record into its log
        // Older enrolled clients may enrich mutable alerts. This maintenance build's extension
        // keeps generic text: it has no installation-bound grant for private-record reads.
        info.shouldSendMutableContent = true
        subscription.notificationInfo = info
        return subscription
    }

    /// Pure (unit-tested): which of the two current subscriptions to save, given what the account
    /// already has, in the order they are established — tamper first, so the alert that has
    /// shipped since 1.0 never waits on the newer one. A missing one is created; one without
    /// mutable pushes (made by 1.3.x) is saved again under its own ID, which replaces
    /// it: a new ID would make a device still on 1.3.x, which creates only missing IDs, add the
    /// old one back, and a mixed account would get two alerts per event. One that alerts with a
    /// retired sentence is saved again the same way, and only a sentence this build
    /// knows to be retired: a later build's is left alone, so devices on two builds never take
    /// turns saving their own. One that would fire on other records, or on none, is saved again too: another kind,
    /// record type, filter, firing or zone (`Shape`, ADR 0113). So is one without words, which shows nothing, and one without a sound, which nobody
    /// hears (ADR 0135); a localization key in the words' place is a later build's, and left alone.
    nonisolated static func subscriptionsToSave(existing: [String: StoredSubscription]) -> [CKQuerySubscription] {
        [makeTamperSubscription(), makeDisarmSubscription()].filter { wanted in
            guard let stored = existing[wanted.subscriptionID] else { return true }
            return !stored.mutable || stored.isWordless || !stored.sounds || stored.body.map(retiredSubscriptionBodies.contains) == true
                || stored.shape.map { $0 != shape(of: wanted) } == true
        }
    }

    /// Sentences an earlier build's subscriptions alerted with: 1.8.1's disarm sentence,
    /// which did not say that a cancelled countdown sends the alert too.
    nonisolated static let retiredSubscriptionBodies: Set<String> = ["Malinois was disarmed on one of your devices."]

    /// What `subscriptionsToSave` reads of a subscription the account already has: whether it sends mutable pushes, the
    /// sentence it alerts with or the localization key in its place, its shape (nil where a test builds one without), and whether it makes a sound.
    struct StoredSubscription: Equatable, Sendable {
        let mutable: Bool
        let body: String?
        var localizationKey: String? = nil
        var shape: Shape? = nil
        var sounds = true
        /// It has nothing to say: it wakes Malinois at most, and shows nothing.
        var isWordless: Bool { (body ?? "").isEmpty && (localizationKey ?? "").isEmpty }
    }

    /// Pure: what `subscriptionsToSave` and `testSubscriptionWanted` read of the account's subscriptions, by ID.
    nonisolated static func storedSubscriptions(_ existing: [CKSubscription]) -> [String: StoredSubscription] {
        Dictionary(existing.map { subscription in
            (subscription.subscriptionID, StoredSubscription(mutable: subscription.notificationInfo?.shouldSendMutableContent ?? false,
                                                             body: subscription.notificationInfo?.alertBody,
                                                             localizationKey: subscription.notificationInfo?.alertLocalizationKey,
                                                             shape: shape(of: subscription),
                                                             sounds: subscription.notificationInfo?.soundName != nil))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Pure (unit-tested): the test's own subscription: `testRecordTypeV2`, match everything, the test's own words,
    /// and a real alert's title, sound, wake and extension (`makeSubscription`), so a test arrives as a tamper alert
    /// does. Saved only by a test (`sendTestAlert`), never by the alert setup, so its failure never reads as the
    /// setup's.
    nonisolated static func makeTestSubscription() -> CKQuerySubscription {
        makeSubscription(recordType: testRecordTypeV2, id: testSubscriptionID, body: TestAlert.alertBody)
    }

    // MARK: - A wait that iCloud names

    /// Whether a setup of the alerts may be tried again now: iCloud named no wait, or it is over.
    var alertSetupMayBegin: Bool { alertSetupNotBefore.map { ContinuousClock.now >= $0 } ?? true }

    /// A setup's listing or save failed: where iCloud said how long to stay away, that is kept. Not told to the runs of uploads
    /// (`noteTransientFailure`), whose evidence waits for no alert.
    func noteTheWaitOfASetup(_ error: Error) {
        guard let wait = Self.transientFailures(in: error).compactMap(\.retryAfter).max() else { return }
        alertSetupNotBefore = ContinuousClock.now + .seconds(min(wait, 86_400))   // a number that a clock can take
    }
}
