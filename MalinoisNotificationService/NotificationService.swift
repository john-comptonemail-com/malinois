//
//  NotificationService.swift
//  MalinoisNotificationService
//

import CloudKit
import UserNotifications

/// Delivers the subscription's generic alert without reading private CloudKit evidence.
/// The extension cannot verify the main app's installation-bound enrollment. Until a shared
/// authorization design is implemented and tested across reinstalls, fetching details here
/// would bypass that boundary. Words and sound remain as sent, but for a tamper alert: it is shown
/// Time Sensitive (ADR 0045), decided from the subscription the
/// push names, since a subscription cannot ask for that level itself, and with Malinois's own sound
/// (ADR 0143); one of many arriving at once comes quietly and says so (ADR 0061), counted from the
/// extension's own record of tamper arrivals. The test alert is shown as a tamper alert is.
final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        // Only a tamper alert's level depends on the burst count (ADR 0061): anything else is answered as sent.
        guard Self.isTamperAlert(request.content.userInfo) else {
            contentHandler(Self.leveled(request.content))
            return
        }
        // Counted from the extension's own record of tamper arrivals, which the owner clearing the list does not
        // empty, and answered at once.
        contentHandler(Self.deliver(request.content, now: Date(), defaults: .standard, key: AlertBurst.arrivalsKey))
    }

    /// A tamper alert as this extension shows it, and the path's record kept under `key` in `defaults` after it: one
    /// decision, the same for the record and the delivery (ADR 0113), made under the burst record's lock with `now` read
    /// inside it (`AlertBurst.arriveRecorded`).
    static func deliver(_ content: UNNotificationContent, now: @autoclosure () -> Date, defaults: UserDefaults,
                        key: String, app: URL = TamperSound.thisApp) -> UNNotificationContent {
        leveled(content, quiet: AlertBurst.arriveRecorded(at: now, sounds: content.sound != nil, defaults: defaults,
                                                          key: key), app: app)
    }

    /// A tamper alert as decided: quietly, in words that say so, or Time Sensitive in the words as sent, with Malinois's own sound (`loud`).
    static func leveled(_ content: UNNotificationContent, quiet: Bool, app: URL) -> UNNotificationContent {
        guard let mutable = content.mutableCopy() as? UNMutableNotificationContent else { return content }
        if quiet {
            mutable.interruptionLevel = .passive
            mutable.sound = nil
            mutable.body = AlertBurst.quietBody
        } else {
            loud(mutable, app: app)
        }
        return mutable
    }

    /// Time Sensitive, and with Malinois's own sound where one was sent (ADR 0143). Where `app` lacks the file, the alert keeps the
    /// sound that was sent: it never comes without one for that.
    private static func loud(_ content: UNMutableNotificationContent, app: URL) {
        content.interruptionLevel = .timeSensitive
        if content.sound != nil, let own = TamperSound.own(in: app) { content.sound = own }
    }

    /// The alert as sent, Time Sensitive and with Malinois's own sound when the tamper subscription sent it, or quietly, in words that say
    /// so, when it is one of many tamper alerts arriving at once (`AlertBurst`, ADR 0061); the test alert as a tamper alert; anything else
    /// unchanged.
    /// `earlierTamperArrivals`: when the extension's earlier tamper alerts arrived, from its own record; `burstLast`: the
    /// running burst's last, kept beside it.
    static func leveled(_ content: UNNotificationContent, earlierTamperArrivals: [Date] = [], burstLast: Date? = nil,
                        now: Date = Date(), app: URL = TamperSound.thisApp) -> UNNotificationContent {
        let subscriptionID = CKNotification(fromRemoteNotificationDictionary: content.userInfo)?.subscriptionID
        guard isTimeSensitive(subscriptionID: subscriptionID),
              let mutable = content.mutableCopy() as? UNMutableNotificationContent else { return content }
        // The burst is a tamper alert's alone: a test is Time Sensitive and never counted nor worded as one (ADR 0102).
        if subscriptionID == tamperSubscriptionID, AlertBurst.arrive(now, after: AlertBurst.Record(arrivals: earlierTamperArrivals, burstLast: burstLast)).quiet {
            mutable.interruptionLevel = .passive
            mutable.sound = nil
            mutable.body = AlertBurst.quietBody
            return mutable
        }
        loud(mutable, app: app)
        return mutable
    }

    /// Whether a push is a tamper alert: the tamper subscription sent it. What the burst counts, and only that.
    static func isTamperAlert(_ userInfo: [AnyHashable: Any]) -> Bool {
        CKNotification(fromRemoteNotificationDictionary: userInfo)?.subscriptionID == tamperSubscriptionID
    }

    /// The tamper subscription's ID (`CloudExfiltrator`'s; a test keeps the two equal). Held here,
    /// since the extension compiles none of the app's cloud code.
    static let tamperSubscriptionID = "malinois-tamper-meta-v2-sub"
    /// The test alert's subscription's ID (ADR 0102; `CloudExfiltrator.testSubscriptionID`).
    static let testSubscriptionID = "malinois-test-v2-sub"

    /// Pure (unit-tested; ADR 0045): whether a pushed alert is
    /// shown Time Sensitive. The tamper subscription's alerts are, so they break through Focus and
    /// Sleep as 1.4's and 1.5's did; the disarm alert and anything else keep their level. Decided
    /// from the push alone, reading no record (ADR 0039), so a Vision-only trip is not told apart. The test alert is too,
    /// so it shows whether a Focus or the Scheduled Summary would hold a tamper alert back (ADR 0102).
    static func isTimeSensitive(subscriptionID: String?) -> Bool {
        subscriptionID == tamperSubscriptionID || subscriptionID == testSubscriptionID
    }
}

/// Malinois's own sound for a tamper alert on the owner's other iPhones and iPads, and for the test alert, which has to sound like one
/// (ADR 0143). Not for the Apple Watch: watchOS has no sound by name.
enum TamperSound {
    /// The one place that names the file, `Malinois/Support/tamper-alert.wav`. Another sound under the same name takes its place.
    static let fileName = "tamper-alert.wav"

    /// The app that this code runs for.
    static var thisApp: URL { app(of: Bundle.main.bundleURL) }

    /// Pure (unit-tested): the app that holds `bundle`: an extension's bundle is in its app's PlugIns folder.
    static func app(of bundle: URL) -> URL {
        bundle.pathExtension == "appex" ? bundle.deletingLastPathComponent().deletingLastPathComponent() : bundle
    }

    /// Malinois's sound, which iOS looks for by its name in the app's bundle and not in the extension's; nil where `app` has no such file,
    /// so that iOS is never asked for one that isn't there.
    static func own(in app: URL) -> UNNotificationSound? {
        guard FileManager.default.fileExists(atPath: app.appendingPathComponent(fileName).path) else { return nil }
        return UNNotificationSound(named: UNNotificationSoundName(fileName))
    }
}
