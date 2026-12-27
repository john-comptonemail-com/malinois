//
//  MalinoisApp.swift
//  Malinois
//
//  App entry point. Wires up the shared services and registers for the remote
//  (CloudKit) pushes that alert the user's OTHER devices when a trip lands.
//

import SwiftUI
import CloudKit
import OSLog
import UIKit
import UserNotifications

// Release builds start here; Debug builds start at `AppEntry` below (item 84).
#if !DEBUG
@main
#endif
struct MalinoisApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // Shared object graph.
    @StateObject private var settings: AppSettings
    @StateObject private var eventStore: EventStore
    @StateObject private var cloud: CloudExfiltrator
    @StateObject private var camera: CameraController
    @StateObject private var entitlements: ProEntitlements
    @StateObject private var engine: MonitoringEngine
    /// Sends this iPhone's own alerts straight to its paired watch (item 57, ADR 0043).
    private let watchRelay: WatchAlertRelay
    /// Signs this iPhone's records after each write of the log (item 90, ADR 0065).
    private let evidenceSigning: EvidenceSigning
    /// Makes a signed record's export bundle for Share (item 90, phase 4; ADR 0067).
    private let evidenceExporter: EvidenceExporter

    #if DEBUG
    /// Set when this app builds its services (item 84): a unit test asserts that the test
    /// runner's launch never does.
    @MainActor static var builtServices = false
    #endif

    init() {
        #if DEBUG
        Self.builtServices = true
        #endif
        let services = Self.makeServices()
        self.watchRelay = services.watchRelay
        self.evidenceSigning = services.evidenceSigning
        self.evidenceExporter = services.evidenceExporter
        _settings = StateObject(wrappedValue: services.settings)
        _eventStore = StateObject(wrappedValue: services.eventStore)
        _cloud = StateObject(wrappedValue: services.cloud)
        _camera = StateObject(wrappedValue: services.camera)
        _entitlements = StateObject(wrappedValue: services.entitlements)
        _engine = StateObject(wrappedValue: services.engine)
    }

    /// The services the launch builds.
    struct Services {
        let settings: AppSettings
        let eventStore: EventStore
        let cloud: CloudExfiltrator
        let camera: CameraController
        let entitlements: ProEntitlements
        let watchRelay: WatchAlertRelay
        let evidenceSigning: EvidenceSigning
        /// Makes a signed record's export bundle for Share (item 90, phase 4).
        let evidenceExporter: EvidenceExporter
        let engine: MonitoringEngine
    }

    /// Builds the services in launch order, with what must come first. One function, so tests run
    /// the launch's order instead of reading this file (the test-suite audit's P4). The launch
    /// passes nothing; a test passes its own settings, Pro check and watch sender.
    /// `reinstallSuspected`: a test's answer to whether the Keychain has a PIN while the setup flag is gone; nil reads it.
    static func makeServices(settings: AppSettings? = nil, entitlements: ProEntitlements? = nil,
                             relaySend: ((WatchAlertMessage) -> Void)? = nil, reinstallSuspected: Bool? = nil) -> Services {
        // The reinstall entry's question, first, before anything here writes to the log's folder (ADR 0114).
        askWhetherAnEarlierLogSurvived(reinstallSuspected: reinstallSuspected)
        // Clear clip temp files a failed store-move orphaned (disk full mid-recording), and
        // pending recordings no event took (item 108, F8), keeping those a refused save left
        // waiting for this launch (BACKLOG 180's A3). Off the launch path — nothing waits on it,
        // and it only touches files over a day (temp) or a month (pending) old.
        // A share's bundles the app ended before removing (item 90, phase 4), listed now, before any share can begin, so
        // the task below never takes a share's ZIP made before it runs (item 243's gpt6-astra-3).
        let leftoverExports = EvidenceExporter.leftoverFolders()
        // The event store's folder, read here on the main thread, so the sweep never reads the tests' folder from its own
        // (BACKLOG 265): the same folder the store built below uses.
        let storeFolder = EventStore.resolvedRoot()
        Task.detached(priority: .background) {
            CameraController.sweepOrphanedClips()
            CameraController.sweepPendingClipsAtLaunch(storeFolder: storeFolder)
            EvidenceExporter.remove(leftoverExports)
        }
        // Before this launch can start any upload; repeated construction preserves assets still in use.
        CloudExfiltrator.sweepOrphanedThumbnails()
        let settings = settings ?? AppSettings.load()
        // Before anything can arm, once the settings can be read (ADR 0055; at once on an unlocked launch): whether the
        // tamper warning still shows how to disarm (item 107), and whether the one-time screen before the first arm is
        // due (item 131).
        settings.whenResolved { _ in
            OnboardingState.seedHasDisarmedOnce()
            OnboardingState.seedFirstArmBriefing()
            OnboardingState.seedFirstSessionCard()   // item 240's D1: new installs only
        }
        let eventStore = EventStore()
        let cloud = CloudExfiltrator()
        let camera = CameraController()
        let entitlements = entitlements ?? ProEntitlements()
        // Started before the engine, so a record the engine writes at launch is relayed too.
        let watchRelay = WatchAlertRelay(store: eventStore, settings: settings, entitlements: entitlements,
                                         send: relaySend)
        watchRelay.start()
        // Before the engine too, so the records it writes at launch are signed (item 90, phase 2).
        let evidenceSigning = EvidenceSigning(store: eventStore)
        let engine = MonitoringEngine(settings: settings,
                                      eventStore: eventStore,
                                      cloud: cloud,
                                      camera: camera,
                                      entitlements: entitlements)
        // The signer's lines in the event log (item 182): a signed record that left the log other than by its limit.
        evidenceSigning.writeLines(signerLineWriter(for: engine))
        // A capture a download brings joins its record only as this signer signed it (item 190's A4, its download half;
        // item 192's step 2, the owner's "a").
        engine.downloadSigner = evidenceSigning.signer
        let evidenceExporter = EvidenceExporter(signer: evidenceSigning.signer, mediaDirectory: eventStore.mediaDirectory)
        return Services(settings: settings, eventStore: eventStore, cloud: cloud, camera: camera,
                        entitlements: entitlements, watchRelay: watchRelay, evidenceSigning: evidenceSigning,
                        evidenceExporter: evidenceExporter, engine: engine)
    }

    /// Whether an earlier log survived, asked of the log's folder before this launch's services write there (ADR 0114),
    /// when the Keychain has a PIN while the setup flag is gone (a reinstall) and the settings can be read, and only when
    /// no answer is stored: the resume screen's question (`MonitoringEngine.noteRecoveryShown`) asks only then.
    static func askWhetherAnEarlierLogSurvived(reinstallSuspected: Bool? = nil) {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: MonitoringEngine.earlierEvidenceAtRecoveryKey) == nil,
              AppSettings.canaryState() != .unreadable,
              reinstallSuspected ?? (KeychainService.pendingRecovery == .lostSetupFlag) else { return }
        defaults.set(KeychainService.hasPriorLocalEvidence(in: EventStore.resolvedRoot()),
                     forKey: MonitoringEngine.earlierEvidenceAtRecoveryKey)
    }

    /// The writer of the evidence signer's lines in the event log that the launch hands the signer (item 182): the
    /// engine's `logSignerLine`, with the signer's word on whether the line is its first writing passed on (ADR 0098).
    /// Answers false once the engine is gone. A function of its own so a test writes a line through the app's own writer
    /// (item 252's round j4: gpt6.2-astra-j.4).
    static func signerLineWriter(for engine: MonitoringEngine) -> @MainActor @Sendable (String, UUID, Date, Bool) -> Bool {
        { [weak engine] kind, id, at, first in
            guard let engine else { return false }
            // A line written again waits while the enrollment file is sealed (ADR 0098).
            return engine.logSignerLine(kind, id: id, at: at, firstWriting: first)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(engine)
                .environmentObject(settings)
                .environmentObject(eventStore)
                .environmentObject(cloud)
                .environmentObject(camera)
                .environmentObject(entitlements)
                .environment(\.evidenceExporter, evidenceExporter)
                .task {
                    // Registration needs no permission and feeds the CloudKit pushes; the
                    // permission to SHOW an alert is asked in context instead (item 69).
                    UIApplication.shared.registerForRemoteNotifications()
                }
        }
    }
}

#if DEBUG
/// Debug builds' entry point (item 84). When the test runner launches the app to host the unit
/// tests, it gets `TestHostApp`, an empty stand-in: no engine, no event log, nothing listening,
/// so nothing in the process reacts to what the tests do except what the tests build. Every
/// other launch, a Debug build run from Xcode for the device legs included, is the real app.
@main
@MainActor
enum AppEntry {
    static func main() {
        if TestHost.isTestRunnerLaunch(xcTestLoaded: NSClassFromString("XCTestCase") != nil,
                                       environment: ProcessInfo.processInfo.environment) {
            TestHostApp.main()
        } else {
            MalinoisApp.main()
        }
    }
}

/// The app the test runner gets (item 84): one empty window.
struct TestHostApp: App {
    var body: some Scene {
        WindowGroup { Color.clear }
    }
}

/// Recognizes the test runner's launch (item 84).
enum TestHost {
    /// Pure (unit-tested). XCTest is in the process only when the test runner injects it (the app
    /// does not link it), and the runner names the bundle it injects in the environment.
    nonisolated static func isTestRunnerLaunch(xcTestLoaded: Bool, environment: [String: String]) -> Bool {
        xcTestLoaded || environment["XCInjectBundleInto"] != nil || environment["XCTestConfigurationFilePath"] != nil
    }
}
#endif

/// The notifications prompt, asked where it matters (item 69): on a device that will RECEIVE
/// cross-device alerts — from Home's "Allow notifications" line, or when Cross-device alerts is
/// switched on — never at launch. The sending device needs no permission at all.
enum NotificationPermission {
    #if DEBUG
    /// Test-only: iOS's answer and its prompt, stood in, so a test that lays out Settings never asks the simulator
    /// itself (GPT-6-m4.9). Unsafe by the promise that tests set and clear them on the main thread between runs.
    nonisolated(unsafe) static var statusForTesting: (() async -> UNAuthorizationStatus)?
    nonisolated(unsafe) static var requestForTesting: (() async -> Void)?
    #endif

    /// The current authorization, for the Settings → iCloud row.
    static func status() async -> UNAuthorizationStatus {
        #if DEBUG
        if let statusForTesting { return await statusForTesting() }
        #endif
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func requestIfUndetermined() async {
        #if DEBUG
        if let requestForTesting { return await requestForTesting() }
        #endif
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await MainActor.run { UIApplication.shared.registerForRemoteNotifications() }
    }
}

/// Handles remote-notification registration, incoming CloudKit pushes, and notification taps.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        PrivacyCover.shared.start()
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// Pure (unit-tested): which notifications are tamper alerts. Every CloudKit push
    /// carries the "ck" payload; the app's only other notification — the trial-end local
    /// notice — does not, and must open the app normally rather than deep-link to the log.
    nonisolated static func isTamperAlert(userInfo: [AnyHashable: Any]) -> Bool {
        // A tapped test alert opens Malinois as it was, not the Event Log: nothing of a test is in it (ADR 0102).
        userInfo["ck"] != nil
            && CKNotification(fromRemoteNotificationDictionary: userInfo)?.subscriptionID != CloudExfiltrator.testSubscriptionID
    }

    /// A tamper alert was TAPPED: route to the Event Log — behind its existing PIN gate —
    /// because the moment the owner opens an alert is the moment they want the evidence,
    /// not Home (owner ask, 2026-08-30). The gate is unchanged: the tap saves a hop, never
    /// a credential.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        if Self.isTamperAlert(userInfo: userInfo) {
            Task { @MainActor in RemotePushCoordinator.shared.onOpenEventLog?() }
        }
        completionHandler()
    }

    /// Foreground delivery: without a delegate, an alert arriving while the app is open
    /// showed nothing at all. One exception, decided async so the covert state can be read
    /// on the main actor: while a watch is live the screen is deliberately black, and a
    /// banner lighting it up would advertise the app covert mode exists to conceal — the
    /// alert shows no banner and plays no sound there, and waits in Notification Center
    /// (`foregroundPresentation`).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // The handler type is not Sendable, so the task takes it under nonisolated(unsafe): it is
        // called once, on the main actor, as before (item 97). The async form of this method would
        // serve too; the handler form is kept so nothing changes in how iOS calls the app.
        nonisolated(unsafe) let completionHandler = completionHandler
        Task { @MainActor in
            completionHandler(Self.presentationNow())
        }
    }

    /// How an alert that arrives now, while Malinois is open, is shown: `foregroundPresentation`, by the black cover's own answer.
    static func presentationNow() -> UNNotificationPresentationOptions {
        foregroundPresentation(covert: PrivacyCover.shared.isCovert)
    }

    /// Pure (unit-tested; BACKLOG 276's mythos-15): how an alert that arrives while Malinois is open is shown. Arming or
    /// armed (`covert`), in Notification Center alone, with no banner and no sound; otherwise as any alert.
    nonisolated static func foregroundPresentation(covert: Bool) -> UNNotificationPresentationOptions {
        covert ? [.list] : [.banner, .sound, .list]
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        // CloudKit manages the token; nothing to store client-side — but the OUTCOME is
        // health state the engine surfaces (34.H7).
        Task { @MainActor in RemotePushCoordinator.shared.registrationFailed = false }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Log-only used to be the whole story — a device that could never receive a
        // cross-device alert looked exactly like a healthy one (34.H7).
        Log.app.error("Remote notification registration failed: \(Log.ref(error), privacy: .public) \(error, privacy: .private)")
        Task { @MainActor in RemotePushCoordinator.shared.registrationFailed = true }
    }

    /// A CloudKit subscription push arrived on one of the user's other devices.
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        // The subscription's NotificationInfo has already surfaced the alert. Now pull the
        // record down and keep a copy here (BACKLOG 9b), so the evidence lives on a device an
        // attacker would have to compromise separately.
        //
        // The handler is called with the REAL result, after the fetch returns. It used to fire
        // `.newData` immediately, while the fetch had not begun: that reported success for work
        // that might fail, and told iOS the background work was done while it was still
        // running — leaving the system free to suspend the app mid-copy, which is the one thing
        // this push exists to prevent.
        Task { @MainActor in
            completionHandler(await RemotePushCoordinator.shared.handlePush())
        }
    }
}

/// Bridges the AppDelegate to the engine for background pushes, so the completion handler can
/// report the fetch's real outcome.
///
/// A coordinator rather than a direct reference because UIKit constructs the AppDelegate and it
/// does not own the object graph — the same boundary the previous `NotificationCenter` broadcast
/// preserved. Unlike a broadcast, this one can be awaited and can return a result.
@MainActor
final class RemotePushCoordinator {
    static let shared = RemotePushCoordinator()
    private init() {}

    /// Set by `MonitoringEngine`. Absent only before the engine exists, in which case there is
    /// nothing to fetch into and `.noData` is the honest answer.
    var onPush: (() async -> UIBackgroundFetchResult)?

    /// Set by `MonitoringEngine`: a tapped tamper alert wants the Event Log opened (behind
    /// its PIN gate). Same boundary reasoning as `onPush` — UIKit constructs the delegate
    /// and it has no handle on the engine.
    var onOpenEventLog: (() -> Void)?

    /// Whether the last APNs registration attempt failed (34.H7). The AppDelegate writes it;
    /// the engine reads it when refreshing notification health.
    var registrationFailed = false

    func handlePush() async -> UIBackgroundFetchResult {
        guard let onPush else { return .noData }
        return await onPush()
    }
}

/// Covers the whole window while the app leaves the foreground, so the snapshot iOS takes for
/// the app switcher shows this instead of whatever was on screen (BACKLOG 3).
///
/// What it protects: the event log, Settings and Test Sensors all sit behind the PIN, so the
/// PIN — not the device passcode — is the boundary around the evidence and the configuration.
/// The switcher snapshot crossed it. A card showing evidence thumbnails, a capture frame, or
/// which tripwires are armed is readable by anyone holding the unlocked phone without entering
/// anything, and those snapshots persist between launches.
///
/// Deliberately UIKit, at the window, rather than a SwiftUI overlay:
///  * Settings and Test Sensors are presented as **sheets**, which an overlay in the root view
///    does not cover — precisely the screens most worth covering.
///  * The notification handler runs synchronously before the snapshot, whereas a SwiftUI state
///    change waits for the next render pass and can lose the race.
///
/// (Lives in this file rather than its own because the project lists its sources individually,
/// so a new file needs an Xcode project edit to join the target.)
@MainActor
final class PrivacyCover {
    static let shared = PrivacyCover()

    /// Mirrors the engine's state. While a watch is live the screen is deliberately black, and
    /// putting the emblem in the app switcher would *add* information rather than hide it —
    /// the opposite of what covert mode is for. So the cover stays plain black then.
    var isCovert = false

    /// While the armed screen is black and no PIN pad is up, a touch goes through the cover to the Touch tripwire under it
    /// (BACKLOG 290); at every other time the cover takes it, so nothing under it can be pressed unseen.
    var letsTouchesThrough = false {
        didSet { cover?.isUserInteractionEnabled = !letsTouchesThrough }
    }

    private var cover: UIView?
    private var observers: [NSObjectProtocol] = []

    private init() {}

    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.willResignActiveNotification,
                               object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PrivacyCover.shared.install() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                               object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PrivacyCover.shared.remove() }
            }
        ]
    }

    #if DEBUG
    /// Test-only: the test runner's app has no app delegate, so a test starts this itself, and stops it after.
    func stopForTesting() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        remove()
    }
    #endif

    private var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }

    private func install() {
        guard cover == nil, let window = keyWindow else { return }
        let view = UIView(frame: window.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.backgroundColor = isCovert ? .black : UIColor(Brand.emblemGround)
        view.isUserInteractionEnabled = !letsTouchesThrough

        // The emblem artwork sits on `emblemGround` already, so against that fill it reads as
        // one piece rather than a logo pasted onto a panel.
        if !isCovert, let emblem = UIImage(named: "MalinoisEmblem") {
            let image = UIImageView(image: emblem)
            image.contentMode = .scaleAspectFit
            image.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(image)
            NSLayoutConstraint.activate([
                image.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                image.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 160)
            ])
        }
        window.addSubview(view)
        cover = view
    }

    private func remove() {
        cover?.removeFromSuperview()
        cover = nil
    }
}
