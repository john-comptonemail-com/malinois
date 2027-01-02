//
//  WatchAlertStatus.swift
//  MalinoisWatch
//
//  What the watch's screen says about alerts (ADR 0042). Pure (Foundation, and CloudKit's account status and
//  errors only), so the iPhone test suite compiles it too and checks the wording and the rules.
//

import CloudKit
import Foundation

/// Whether alerts will reach this watch, in the screen's words, with one line per check so the
/// screen always says what it is waiting for.
struct WatchAlertStatus: Equatable {
    /// The watch's registration for the alert pushes.
    enum Registration: Equatable { case pending, registered, failed }
    /// The iCloud account the pushes come through, as far as the watch can tell. `needsAttention`: iOS's "temporarily
    /// unavailable", or error 36, while which Apple asks an app to send iCloud nothing.
    enum Account: Equatable { case unknown, available, unavailable, needsAttention }
    /// Permission to show alerts on this watch, which the watch asks for itself.
    enum Notifications: Equatable { case unknown, allowed, denied }
    /// The account's tamper subscription as the iCloud server lists it to this watch. Missing means
    /// Cross-device alerts are off, or the watch sees a different account or environment. `paused`: not listed while
    /// the account needs attention, or the listing answered error 36.
    enum Subscriptions: Equatable { case unknown, found, partly, missing, unreadable(String), paused }
    /// The direct link from the paired iPhone (ADR 0043), how the watch hears its own iPhone's
    /// alerts while it is connected through that iPhone, when iCloud sends it none.
    enum Link: Equatable { case starting, ready, unavailable }
    /// The path an alert took to the watch, shown on the screen so a test can tell them apart.
    enum AlertSource: String, Equatable { case iPhoneLink, iCloud }

    /// What the watch knows so far.
    struct Checks: Equatable {
        var registration: Registration = .pending
        var account: Account = .unknown
        var notifications: Notifications = .unknown
        var subscriptions: Subscriptions = .unknown
        var link: Link = .starting
        /// When the watch app last saw an alert arrive; kept on the watch only.
        var lastAlert: Date?
        /// Which path brought that alert, when known.
        var lastAlertSource: AlertSource?
    }

    /// Pure (unit-tested). Whether an alert delivered at `date` is newer than the last one known.
    static func isNewer(_ date: Date, than last: Date?) -> Bool { last.map { date > $0 } ?? true }

    /// Pure (unit-tested). Whether a background wake for the iPhone link may end: the link is up,
    /// has handed over everything queued, and every alert it handed over has been posted. The link
    /// reports nothing pending as soon as it has handed an alert over, and a wake ended then could
    /// let watchOS suspend the app before the alert was shown. A
    /// failed activation ends it too: nothing more can arrive.
    static func mayEndLinkWake(activated: Bool, contentPending: Bool, alertsInFlight: Int,
                               activationFailed: Bool = false) -> Bool {
        activationFailed || (activated && !contentPending && alertsInFlight == 0)
    }

    /// Pure (unit-tested). The relayed alerts the watch has shown, and those it is
    /// posting now. An alert is remembered only once its post succeeded: remembered before, a post
    /// that failed was never tried again, though the iPhone sends each alert twice while the watch
    /// app is open (live and queued). A copy arriving while the first is still being posted is
    /// not posted as well.
    struct RelayLedger: Equatable {
        /// The alerts shown, newest last, at most `rememberedRelayLimit`; kept across launches.
        var shown: [String] = []
        /// The alerts being posted now. Not kept: a post the app's end cut short showed nothing.
        var posting: Set<String> = []

        /// Whether to post `id`: not when it was shown or is being posted. True marks it as posting.
        mutating func begin(_ id: String) -> Bool {
            guard !shown.contains(id), !posting.contains(id) else { return false }
            posting.insert(id)
            return true
        }

        /// Ends the post `begin` allowed, remembering `id` among the alerts shown only when `posted`
        /// says so (an alert summed up is remembered in its summary instead; ADR 0051).
        mutating func finish(_ id: String, posted: Bool) {
            posting.remove(id)
            if posted { shown = WatchAlertStatus.remembering(id, in: shown) }
        }
    }

    /// How many relayed alerts shown on their own the watch remembers: 50
    /// until 1.8 (73), then 500, so the late queued copies of many alerts shown live are still
    /// recognized.
    static let rememberedRelayLimit = 500

    /// Pure (unit-tested). The remembered alert identifiers with `id` added, newest last, the
    /// oldest giving way at `limit`; one already remembered changes nothing. Kept across launches,
    /// so the queued copy of an alert the open app already showed live is recognized after a restart.
    static func remembering(_ id: String, in ids: [String], limit: Int = rememberedRelayLimit) -> [String] {
        guard !ids.contains(id) else { return ids }
        return Array((ids + [id]).suffix(limit))
    }

    /// Pure (unit-tested). The path a delivered alert took: the iPhone link's alerts carry
    /// identifiers starting "malinois-relay-" (`WatchAlertMessage.notificationIdentifier`; a test
    /// keeps the two in step); iCloud's are the system's own.
    static func source(ofNotification identifier: String) -> AlertSource {
        identifier.hasPrefix("malinois-relay-") ? .iPhoneLink : .iCloud
    }

    let headline: String
    let detail: String
    let lines: [String]

    /// Pure (unit-tested): notifications off first, whatever else is wrong, since no alert shows on this watch then, by either way, the
    /// iPhone's own over the link among them; then a failed sign-up, an iCloud account that needs attention or is
    /// missing, and a missing or unreadable subscription; ready once all are known good; otherwise "Checking…". The lines say how each
    /// check stands, whatever the headline names.
    static func describe(_ checks: Checks) -> WatchAlertStatus {
        let lines = lineTexts(checks)
        func status(_ headline: String, _ detail: String) -> WatchAlertStatus {
            WatchAlertStatus(headline: headline, detail: detail, lines: lines)
        }
        switch (checks.registration, checks.account, checks.notifications, checks.subscriptions) {
        case (_, _, .denied, _):
            return status("Notifications are off", "Turn on notifications for Malinois in the Watch app on your iPhone.")
        case (.failed, _, _, _):
            // Only iCloud's: the iPhone's own come over the link.
            return status("Can't get iCloud alerts", "The iPhone can still send its own. Open Malinois on the watch again later.")
        case (_, .needsAttention, _, _):
            // What the screen's headline and detail say where iCloud needs attention.
            return status("iCloud needs attention", "Check iCloud in iOS Settings.")
        case (_, .unavailable, _, _):
            // iCloud carries the other devices' alerts; the link, the iPhone's own. What to do names
            // iOS's switch for Malinois too, for which iOS gives the same answer.
            return status("iCloud unavailable", "Alerts from your other devices come through iCloud; this watch's iPhone can "
                          + "also send its own over the link between them. "
                          + "On the iPhone this watch is paired with, sign in to iCloud or switch it on for Malinois.")
        case (_, _, _, .missing):
            return status("Alerts are off for this account", "Turn on Cross-device alerts in Malinois on your iPhone (Settings → iCloud).")
        case (_, _, _, .partly):
            return status("Some alerts are off", "iCloud has only one of Malinois's two alerts, for a tamper and for a disarm. On your iPhone, check in Malinois "
                          + "(Settings → iCloud) that iCloud access is verified and Cross-device alerts is on. When you arm it next, Malinois tries to turn both on again.")
        case (_, _, _, .unreadable(let reason)):
            return status("Can't check alerts", "iCloud didn't answer: \(reason) Open Malinois on the watch again later.")
        case (.registered, .available, .allowed, .found):
            // The two routes an alert takes, and no promise beyond them.
            return status("Ready for alerts", "When Malinois detects tampering on one of your devices, the alert can come "
                          + "here. Alerts from this watch's iPhone can come over the link between them; any device's can come "
                          + "through iCloud, sent when that device can reach iCloud and received when this watch has a "
                          + "connection, through its iPhone's internet or its own Wi-Fi or cellular. watchOS decides when it "
                          + "shows.")
        default:
            return status("Checking…", "Setting up alerts on this watch.")
        }
    }

    private static func lineTexts(_ checks: Checks) -> [String] {
        let signUp = switch checks.registration {
        case .pending: "waiting"
        case .registered: "done"
        case .failed: "failed"
        }
        let account = switch checks.account {
        case .unknown: "checking"
        case .available: "signed in"
        case .unavailable: "off or signed out"   // iOS answers the same for both
        case .needsAttention: "needs attention"
        }
        let notifications = switch checks.notifications {
        case .unknown: "waiting for your answer"
        case .allowed: "allowed"
        case .denied: "off"
        }
        let subscription = switch checks.subscriptions {
        case .unknown: "checking"
        case .found: "found"
        case .partly: "one of two found"
        case .missing: "not found"
        case .unreadable: "couldn't check"
        case .paused: "couldn't check"
        }
        let link = switch checks.link {
        case .starting: "starting"
        case .ready: "ready"
        case .unavailable: "unavailable"
        }
        // Not "none yet": an alert this watch showed is this app's only once the app has seen it.
        let lastAlert = checks.lastAlert.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "none seen by this app yet"
        var lines = ["Sign-up: \(signUp)", "iCloud: \(account)", "Notifications: \(notifications)",
                     "Alert subscription: \(subscription)", "iPhone link: \(link)", "Last alert: \(lastAlert)"]
        if checks.lastAlert != nil, let source = checks.lastAlertSource {
            lines.append("Last alert came through: \(source == .iPhoneLink ? "iPhone link" : "iCloud")")
        }
        return lines
    }
}

/// The watch's two iCloud status reads, the account and the subscription listing, each held to a deadline:
/// a read that does not answer in time leaves the screen saying it could not check, not its last answer.
/// Foundation-only like the rest of this file, so the iPhone test suite checks it with reads that never answer.
enum WatchCloudCheck {
    /// Each read's deadline, the one the iPhone's reads without files have.
    static let readDeadline: TimeInterval = 20
    /// The screen's reason when the subscription listing is past its deadline.
    static let pastDeadline = "The check took longer than 20 seconds."

    /// iOS's account status as the watch reads it: "temporarily unavailable" is an account that needs
    /// attention; no answer, or "could not determine", is still unknown.
    /// iOS's status check that threw `error`: error 36 is an account that needs
    /// attention, as "temporarily unavailable" is, so the listing is not sent; any other error is still unknown.
    static func account(statusError error: Error) -> WatchAlertStatus.Account {
        carriesAccountPause(error) ? .needsAttention : .unknown
    }

    static func account(fromStatus status: CKAccountStatus?) -> WatchAlertStatus.Account {
        switch status {
        case .available: return .available
        case .noAccount, .restricted: return .unavailable
        case .temporarilyUnavailable: return .needsAttention
        default: return .unknown
        }
    }

    /// Pure (unit-tested): what the account's list says of the two alerts, by `ids`: both, for a tamper and for a disarm, one alone, or neither. The test
    /// alert's is none.
    static func subscriptions(in ids: Set<String>) -> WatchAlertStatus.Subscriptions {
        let ours = ids.intersection([WatchAlertPairing.tamperSubscriptionID, WatchAlertPairing.disarmSubscriptionID])
        return ours.count == 2 ? .found : ours.isEmpty ? .missing : .partly
    }

    /// The subscription listing's failure as the screen reads it: error 36, the operation's or nested in a partial
    /// failure, is the account's pause; anything else, the reason iCloud gave.
    static func subscriptions(failedWith error: Error) -> WatchAlertStatus.Subscriptions {
        carriesAccountPause(error) ? .paused : .unreadable(error.localizedDescription)
    }

    /// Whether `error` is, or nests, CloudKit's error 36 (`accountTemporarilyUnavailable`).
    static func carriesAccountPause(_ error: Error) -> Bool {
        guard let ck = error as? CKError else { return false }
        if ck.code == .accountTemporarilyUnavailable { return true }
        return ck.partialErrorsByItemID?.values.contains { carriesAccountPause($0) } ?? false
    }

    /// The watch's two reads in order, each within its deadline: the account, then the subscription listing, which it
    /// does not send while the account needs attention (Apple asks for no CloudKit operation then). A listing that
    /// answers error 36 shows the account's state.
    @MainActor
    static func run(account: @escaping @MainActor @Sendable () async -> WatchAlertStatus.Account,
                    subscriptions: @escaping @MainActor @Sendable () async -> WatchAlertStatus.Subscriptions)
        async -> (account: WatchAlertStatus.Account, subscriptions: WatchAlertStatus.Subscriptions) {
        let read = await self.account(read: account)
        guard read != .needsAttention else { return (read, .paused) }
        let listed = await self.subscriptions(read: subscriptions)
        return (listed == .paused ? .needsAttention : read, listed)
    }

    /// The account read's answer, or `.unknown` when it does not come within `deadline`.
    @MainActor
    static func account(within deadline: TimeInterval = WatchCloudCheck.readDeadline,
                        read: @escaping @MainActor @Sendable () async -> WatchAlertStatus.Account)
        async -> WatchAlertStatus.Account {
        await first(read, within: deadline, orElse: .unknown)
    }

    /// The subscription listing's answer, or `.unreadable(pastDeadline)` when it does not come within `deadline`.
    @MainActor
    static func subscriptions(within deadline: TimeInterval = WatchCloudCheck.readDeadline,
                              read: @escaping @MainActor @Sendable () async -> WatchAlertStatus.Subscriptions)
        async -> WatchAlertStatus.Subscriptions {
        await first(read, within: deadline, orElse: .unreadable(pastDeadline))
    }

    /// The read's answer, or `late` when it does not come within `deadline`, as `WatchRelayInbox.readList` races its
    /// list. A read past its deadline still runs to its end, and its answer is dropped.
    @MainActor
    private static func first<T: Sendable>(_ read: @escaping @MainActor @Sendable () async -> T,
                                           within deadline: TimeInterval, orElse late: T) async -> T {
        await withCheckedContinuation { (done: CheckedContinuation<T, Never>) in
            let answer = OneAnswer()
            Task { @MainActor in
                let value = await read()
                if answer.claim() { done.resume(returning: value) }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(0, deadline) * 1_000_000_000))
                if answer.claim() { done.resume(returning: late) }
            }
        }
    }
}

/// Which of a read and its deadline answered first (`WatchCloudCheck`).
@MainActor
private final class OneAnswer {
    private var given = false

    /// True the first time only.
    func claim() -> Bool {
        guard !given else { return false }
        given = true
        return true
    }
}
