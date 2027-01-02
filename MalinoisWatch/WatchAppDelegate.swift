//
//  WatchAppDelegate.swift
//  MalinoisWatch
//
//  Registers the watch for the Malinois alert pushes (ADR 0042). The watch registers its
//  own device token, so an alert reaches the wrist over the watch's own connection, also when the
//  armed iPhone is the watch's own: an armed iPhone stays in the foreground and never forwards its
//  notifications to its watch. The push carries the alert's fixed text; nothing is fetched. The alerts
//  its own iPhone relays (ADR 0043) are handled by `WatchRelayInbox` (ADR 0051), which pairs each with
//  iCloud's copy of the same event; the watch's alert extension shows iCloud's (ADR 0052).
//

import CloudKit
import os
import OSLog
import UserNotifications
import WatchConnectivity
import WatchKit

/// The watch's alert readiness, shown on its screen.
@MainActor
final class WatchAlertState: ObservableObject {
    @Published var registration: WatchAlertStatus.Registration = .pending
    @Published var account: WatchAlertStatus.Account = .unknown
    @Published var notifications: WatchAlertStatus.Notifications = .unknown
    @Published var subscriptions: WatchAlertStatus.Subscriptions = .unknown
    @Published var link: WatchAlertStatus.Link = .starting
    @Published var lastAlert = UserDefaults.standard.object(forKey: WatchAppDelegate.lastAlertReceivedKey) as? Date
    @Published var lastAlertSource = UserDefaults.standard.string(forKey: WatchAppDelegate.lastAlertSourceKey)
        .flatMap(WatchAlertStatus.AlertSource.init(rawValue:))
}

@MainActor
final class WatchAppDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate, WCSessionDelegate {
    let state = WatchAlertState()
    /// An error's domain and code, safe to log publicly; the description is logged privately
    /// (as the iPhone app's `Log.ref`).
    nonisolated static func reference(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain)#\(nsError.code)"
    }

    /// When the watch app last saw an alert arrive, kept on the watch for its screen.
    nonisolated static let lastAlertReceivedKey = "com.malinois.watch.lastAlertReceived"
    /// Which path brought that alert, kept beside it.
    nonisolated static let lastAlertSourceKey = "com.malinois.watch.lastAlertSource"
    private let log = Logger(subsystem: "com.johncompton.Malinois.watchkitapp", category: "alerts")
    /// Background wakes for the iPhone link, held until the delivered alerts are handled, and given
    /// back at the app's own deadline at the latest, well inside watchOS's 15 seconds.
    private lazy var linkWakes = Self.makeLinkWakes()

    /// The wakes' keeper: a wake given back is completed without a snapshot, and a
    /// deadline is a task sleeping on the main actor.
    private static func makeLinkWakes() -> WatchLinkWakes<WKWatchConnectivityRefreshBackgroundTask> {
        WatchLinkWakes<WKWatchConnectivityRefreshBackgroundTask>(
            end: { $0.setTaskCompletedWithSnapshot(false) },
            after: { delay, action in
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
                    action()
                }
            })
    }
    /// The relayed alerts' handling (ADR 0043, ADR 0051): each event once, kept across launches (the
    /// iPhone sends an alert live while the app is open and queued as well, and a copy arriving after
    /// the app restarted must not alert again); one more than an hour old joins one summary; iCloud's
    /// copy of the event in the list is paired with it (ADR 0052).
    private let relayInbox = WatchRelayInbox(
        post: { request in try await UNUserNotificationCenter.current().add(request) },
        delivered: { await WatchAppDelegate.deliveredAlerts() },
        remove: { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: $0) })
    /// Set when the link's activation completes without activating; a held wake then ends, since
    /// nothing more can arrive. Cleared at each new activation.
    private var activationFailed = false
    /// Relayed alerts the link has handed over but the app has not yet handled (posted on their own or
    /// in the summary, or passed over as already shown). The link reports nothing pending as soon as it
    /// has handed an alert over, so a wake is held until this is zero too
    /// (a wake ended in between could lose the alert).
    private let alertsInFlight = OSAllocatedUnfairLock(initialState: 0)

    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = self
        // Registration needs no permission; showing an alert does, asked for when the app opens.
        WKApplication.shared().registerForRemoteNotifications()
        handOwedAlerts()   // before the link can hand new ones over
        activateLink()
    }

    /// The paired iPhone's own alerts come over this link (ADR 0043): iCloud never sends a watch the
    /// alerts its own iPhone causes.
    private func activateLink() {
        guard WCSession.isSupported() else { state.link = .unavailable; return }
        activationFailed = false
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// watchOS wakes the app in the background to deliver the iPhone's queued alerts. Each wake is
    /// held until nothing is left to deliver, or until the app's own deadline; other kinds of wake
    /// are finished at once.
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        var heldALinkWake = false
        for task in backgroundTasks {
            if let linkTask = task as? WKWatchConnectivityRefreshBackgroundTask {
                heldALinkWake = true
                activateLink()
                // Out of time: give the wake back rather than be ended by watchOS, which can cost
                // the app its background deliveries; an alert not yet posted stays owed either way.
                // The deadline `linkWakes` sets comes first: on 1.8.2
                // (79) watchOS ended the app at 15 seconds with a wake still held.
                linkTask.expirationHandler = { [weak self] in
                    Task { @MainActor in self?.linkWakes.giveBack(linkTask) }
                }
                linkWakes.hold(linkTask)
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
        // The alerts an earlier run was handed and did not handle, before the wake can end.
        if heldALinkWake { handOwedAlerts() }
        finishLinkTasksIfDone()
    }

    /// Hands the owed alerts to the inbox (`WatchRelayOwed`): at launch, and at each wake for the link. Each
    /// is counted in flight until handled, so a wake is held for them as for new ones, and given back at its deadline as
    /// now; one the wake's end cuts off again stays owed for the next run.
    private func handOwedAlerts() {
        let tasks = relayInbox.receiveOwed()
        guard !tasks.isEmpty else { return }
        alertsInFlight.withLock { $0 += tasks.count }
        Task { @MainActor in
            for task in tasks {
                if await task.value { recordAlert(source: .iPhoneLink) }
                alertsInFlight.withLock { $0 -= 1 }
            }
            finishLinkTasksIfDone()
        }
    }

    private func finishLinkTasksIfDone() {
        let session = WCSession.default
        guard WatchAlertStatus.mayEndLinkWake(activated: session.activationState == .activated,
                                              contentPending: session.hasContentPending,
                                              alertsInFlight: alertsInFlight.withLock { $0 },
                                              activationFailed: activationFailed) else { return }
        linkWakes.giveBackAll()
    }

    /// Hands a relayed alert to the inbox, which shows it on the wrist with its time, joins it to the
    /// summary, or knows it already (ADR 0051). Recorded for the screen only once something was posted.
    private func showRelayed(_ message: WatchAlertMessage) async {
        if await relayInbox.receive(message) { recordAlert(source: .iPhoneLink) }
    }

    /// Each time the app is opened: sign up again (a token can change), read the newest delivered
    /// alert (on the watch, so it does not wait for the network), then the permission to show
    /// alerts, then the iCloud checks.
    func applicationDidBecomeActive() {
        WKApplication.shared().registerForRemoteNotifications()
        Task {
            await relayInbox.reconcile()   // iCloud's copies of alerts already shown (ADR 0052)
            await refreshLastAlert()
            await requestNotificationPermission()
            if state.notifications == .allowed { handOwedAlerts() }   // refused while off, owed again
            await refreshCloud()
        }
    }

    /// An alert push arrived; the system shows the alert itself, through the alert extension (ADR 0052).
    /// The push can wake the app (its remote-notification background mode; whether and when is up to
    /// watchOS): recorded for the screen, then iCloud's copies of events already handled leave the list,
    /// which keeps the relayed copies, with their times. The tidy-up's read of the list has a deadline, so
    /// the wake ends in time.
    func didReceiveRemoteNotification(_ userInfo: [AnyHashable: Any],
                                      fetchCompletionHandler completionHandler: @escaping (WKBackgroundFetchResult) -> Void) {
        recordAlert(source: .iCloud)
        Task {
            await relayInbox.reconcile()
            completionHandler(.newData)
        }
    }

    /// The watch's notification list, as the pairing reads it (ADR 0052).
    static func deliveredAlerts() async -> [WatchAlertPairing.Delivered] {
        await UNUserNotificationCenter.current().deliveredNotifications().map {
            WatchAlertPairing.Delivered(identifier: $0.request.identifier, content: $0.request.content)
        }
    }

    private func recordAlert(at date: Date = Date(), source: WatchAlertStatus.AlertSource) {
        UserDefaults.standard.set(date, forKey: Self.lastAlertReceivedKey)
        UserDefaults.standard.set(source.rawValue, forKey: Self.lastAlertSourceKey)
        state.lastAlert = date
        state.lastAlertSource = source
    }

    /// When the app opens: the newest alert still in the watch's notification list and the path
    /// that brought it, since an alert iCloud delivers in the background never wakes the app. One
    /// older than the alert already recorded changes nothing.
    private func refreshLastAlert() async {
        let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
        guard let newest = delivered.max(by: { $0.date < $1.date }) else { return }
        recordAlertIfNewer(at: newest.date, source: WatchAlertStatus.source(ofNotification: newest.request.identifier))
    }

    /// The last alert is the one delivered last, not the one looked at last.
    private func recordAlertIfNewer(at date: Date, source: WatchAlertStatus.AlertSource) {
        guard WatchAlertStatus.isNewer(date, than: state.lastAlert) else { return }
        recordAlert(at: date, source: source)
    }

    func didRegisterForRemoteNotifications(withDeviceToken deviceToken: Data) {
        log.info("Registered for alert pushes")
        state.registration = .registered
    }

    func didFailToRegisterForRemoteNotificationsWithError(_ error: Error) {
        log.error("Alert push registration failed: \(Self.reference(error), privacy: .public) \(error, privacy: .private)")
        state.registration = .failed
    }

    /// Asks for permission to show alerts. A one-iPhone owner's armed iPhone never receives an
    /// alert, so the iPhone app may never have asked; an answer already given returns at once,
    /// without a prompt.
    private func requestNotificationPermission() async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        state.notifications = granted ? .allowed : .denied
    }

    /// Each cloud check's number, so only the newest one's answer is shown.
    private var cloudRefreshGeneration = 0

    /// The iCloud account the alerts come through, then the account's subscriptions: the watch's one
    /// server call, which reads no event records and says whether the tamper alert is set up. Each read
    /// has a deadline, so a stalled one leaves the screen saying it could not check. While
    /// iOS says the account is temporarily unavailable the listing is not sent.
    private func refreshCloud() async {
        cloudRefreshGeneration += 1
        let generation = cloudRefreshGeneration
        let checked = await WatchCloudCheck.run(account: {
            do {
                return WatchCloudCheck.account(fromStatus: try await Self.container().accountStatus())
            } catch {
                return WatchCloudCheck.account(statusError: error)   // error 36 needs attention (1.16)
            }
        }, subscriptions: { [log] in
            do {
                let subscriptions = try await Self.container().privateCloudDatabase.allSubscriptions()
                return WatchCloudCheck.subscriptions(in: Set(subscriptions.map { $0.subscriptionID }))
            } catch {
                log.error("Subscription check failed: \(Self.reference(error), privacy: .public) \(error, privacy: .private)")
                return WatchCloudCheck.subscriptions(failedWith: error)
            }
        })
        // Only the newest check's answer is shown: an older one ending later changes nothing.
        guard generation == cloudRefreshGeneration else { return }
        state.account = checked.account
        state.subscriptions = checked.subscriptions
    }

    /// The container the alerts' records and subscription live in.
    private static func container() -> CKContainer { CKContainer(identifier: "iCloud.com.johncompton.Malinois") }

    /// An alert arriving while the app is open still shows, and is recorded; the summary's quiet
    /// updates are listed only (ADR 0051).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler:
                                                @escaping (UNNotificationPresentationOptions) -> Void) {
        let identifier = notification.request.identifier
        Task { @MainActor in self.recordAlert(source: WatchAlertStatus.source(ofNotification: identifier)) }
        completionHandler(WatchRelayInbox.presentationOptions(for: notification.request.content))
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        let ready = activationState == .activated && session.isCompanionAppInstalled
        let failed = activationState != .activated
        Task { @MainActor in
            self.state.link = ready ? .ready : .unavailable
            self.activationFailed = failed
            self.finishLinkTasksIfDone()
        }
    }

    /// A queued alert from the paired iPhone, delivered in the background or at launch. Written down and counted before
    /// this returns, since the link hands a queued alert over once and reports nothing pending once it has: the count
    /// holds the wake until the alert is shown, and the list (`WatchRelayOwed`) keeps it owed should the
    /// wake end first, for the next run to show.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        let message = WatchAlertMessage(userInfo: userInfo)
        if let message {
            WatchRelayOwed.note(message)
            alertsInFlight.withLock { $0 += 1 }
        }
        Task { @MainActor in
            if let message {
                await self.showRelayed(message)
                self.alertsInFlight.withLock { $0 -= 1 }
            }
            self.finishLinkTasksIfDone()
        }
    }

    /// The same alert sent at once while the watch app is open.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let alert = WatchAlertMessage(userInfo: message)
        Task { @MainActor in
            if let alert { await self.showRelayed(alert) }
        }
    }

    /// An alert opened from the watch face is recorded too, by the time it was delivered.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let (identifier, delivered) = (response.notification.request.identifier, response.notification.date)
        Task { @MainActor in self.recordAlertIfNewer(at: delivered, source: WatchAlertStatus.source(ofNotification: identifier)) }
        completionHandler()
    }
}
