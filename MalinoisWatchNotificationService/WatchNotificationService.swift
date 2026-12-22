//
//  WatchNotificationService.swift
//  MalinoisWatchNotificationService
//
//  The watch's alert extension (BACKLOG 140, TestFlight 1.8 (74); ADR 0052): each iCloud alert passes through it before
//  watchOS shows it. A tamper alert is shown Time Sensitive, as the iPhone's extension shows it (ADR 0045), so the first
//  copy to arrive breaks through a Focus; iCloud's copy of an event whose relayed copy is already in the list is shown
//  quietly, since that copy tapped; and a tamper alert that is one of many arriving at once comes quietly, saying so
//  (ADR 0061), counted from the extension's own record of iCloud tamper arrivals, which the app's tidy-up of the list
//  cannot empty (item 169's codex-3). It reads the push and the watch's list of notifications, and keeps that record:
//  no CloudKit record (ADR 0039), the words as sent but for a burst. The iPhone app's tests compile it too.
//

import UserNotifications

/// Shows each iCloud alert by `WatchAlertPairing.iCloudContent`; if it does not finish in time, watchOS shows the push
/// as sent.
final class WatchNotificationService: UNNotificationServiceExtension {
    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        // Handed to the list's completion, which UserNotifications calls once, on its own queue.
        nonisolated(unsafe) let deliver = contentHandler
        nonisolated(unsafe) let content = request.content
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let listed = Set(notifications.map(\.request.identifier))
            deliver(Self.deliver(content, deliveredIdentifiers: listed, now: Date(), defaults: .standard,
                                 key: AlertBurst.arrivalsKey))
        }
    }

    /// An iCloud alert as this extension shows it, given the identifiers in the watch's list, and the path's record kept
    /// under `key` in `defaults` after it. Its pairing is decided first, so a copy of an alert the relay already showed,
    /// shown quietly, counts toward the burst without taking a reminder's slot; then one decision goes to the record and
    /// the delivery (ADR 0113), made under the burst record's lock with `now` read inside it (`AlertBurst.arriveRecorded`;
    /// BACKLOG 276's neon-3).
    static func deliver(_ content: UNNotificationContent, deliveredIdentifiers listed: Set<String>,
                        now: @autoclosure () -> Date, defaults: UserDefaults, key: String) -> UNNotificationContent {
        guard WatchAlertPairing.isICloudTamperAlert(userInfo: content.userInfo) else {
            return WatchAlertPairing.iCloudContent(content, deliveredIdentifiers: listed, now: now())
        }
        let paired = WatchAlertPairing.iCloudAlert(userInfo: content.userInfo)
            .map { listed.contains($0.relayIdentifier) } ?? false
        let quiet = AlertBurst.arriveRecorded(at: now, sounds: !paired && content.sound != nil, defaults: defaults,
                                              key: key)
        return WatchAlertPairing.iCloudContent(content, deliveredIdentifiers: listed, quiet: quiet)
    }
}
