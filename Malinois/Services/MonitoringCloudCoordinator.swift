import Foundation
import Combine

/// The watch facts and orchestration cloud work needs. No generic engine escape hatch.
@MainActor
protocol MonitoringCloudHost: AnyObject {
    var cloudHostState: MonitoringState { get }
    var cloudHostSessionPhase: SessionPhase { get }   // ADR 0089
    var cloudHostArmedSince: Date? { get }
    var cloudHostIsCharging: Bool { get }
    var cloudHostLiveFloodAnchorID: UUID? { get }
    func cloudEventCountDidChange(to count: Int)
    /// A full send failed on the network: what that shows and sounds; and doing it.
    func cloudShown(_ send: FailedSend) -> Shown
    func cloudCarryOut(_ shown: Shown)
    /// The armed session live now, by the name its records carry (ADR 0095); nil while none is.
    var cloudHostLiveArmedSessionName: String? { get }
    func cloudRefreshNotificationHealth() async
    func cloudRecordBackupChange(_ kind: StatusKind)
    /// A status entry under `id`, naming `armedSession`: the automatic clean-up's (ADR 0114).
    func cloudLogStatusEntry(_ kind: StatusKind, id: UUID, armedSession: String)
    func cloudWriteOwedReinstallRecord()
    /// The five-minute check while armed, on the heartbeat's tick (ADR 0100).
    func cloudHostArmedCheck()
}

/// Owns cloud coordination state; the engine remains its observable facade and watch host.
@MainActor
final class MonitoringCloudCoordinator {
    weak var host: (any MonitoringCloudHost)?
    let settings: AppSettings
    let eventStore: EventStore
    let cloud: CloudExfiltrator
    let timing: EngineTiming
    let connectivity: ConnectivityMonitor
    let thermalState: @MainActor () -> ProcessInfo.ThermalState

    // Keep original initial values and publish every assignment, including an equal value.
    // These callbacks are installed before watchBackupSetting, without an initial replay.
    var onCloudResetNoticeChange: @MainActor (String?) -> Void = { _ in }
    var onCloudPushRefusedChange: @MainActor (Bool) -> Void = { _ in }
    var onCloudPushRefusedForQuotaChange: @MainActor (Bool) -> Void = { _ in }
    var onCloudRestoreInProgressChange: @MainActor (Bool) -> Void = { _ in }
    var onCurrentLaunchPullChange: @MainActor (LaunchPullKind) -> Void = { _ in }
    var onLastCloudPullChange: @MainActor (CloudPullOutcome?) -> Void = { _ in }
    var onPendingSweepActiveChange: @MainActor (Bool) -> Void = { _ in }
    var onPendingSweepWaitingChange: @MainActor (Bool) -> Void = { _ in }

    var cloudResetNotice: String? { willSet { onCloudResetNoticeChange(newValue) } }
    var cloudPushRefused = false { willSet { onCloudPushRefusedChange(newValue) } }
    /// The refusal was for a full iCloud (ADR 0101), set and cleared with `cloudPushRefused`.
    var cloudPushRefusedForQuota = false { willSet { onCloudPushRefusedForQuotaChange(newValue) } }
    /// How many refusals this run has noted, an evidence upload's or a test's (`noteRefusal`): a save that went through
    /// clears only a refusal noted before it began (ADR 0103).
    var refusalsNoted = 0
    /// The events with a photo or clip iCloud refused after their record landed:
    /// Home and the arm check show the general refusal line while any is here. Apart from the one refusal slot
    /// above, so no later refusal replaces it and no other upload clears it: an event leaves only when its own upload goes
    /// through in full (its row synced) or it leaves the log (`pruneRefusedFiles`). In memory: a relaunch forgets it.
    var refusedFileEvents: Set<UUID> = [] {
        didSet { if refusedFileEvents.isEmpty != oldValue.isEmpty { onFileRefusalsChange(!refusedFileEvents.isEmpty) } }
    }
    var onFileRefusalsChange: @MainActor (Bool) -> Void = { _ in }
    /// The log's changes, which take a refused file's event off the list, and a mark off what failed.
    var refusedFilesWatch: AnyCancellable?
    /// Losing the verification clears the orange line and its count at once.
    var verificationWatch: AnyCancellable?
    /// The owed "disarmed" alerts, oldest first: the settings store's list once read, with
    /// any owed before the read joined at its end.
    var owedDisarmAlerts: [UUID] = []
    /// The settings store's owed list has been read, which waits for the settings to load (`loadOwedDisarmAlerts`):
    /// until then nothing writes it.
    var owedDisarmAlertsLoaded = false
    var cloudRestoreInProgress = false { willSet { onCloudRestoreInProgressChange(newValue) } }
    /// One of Home's pulls is running (`pullForHome`): no second starts meanwhile.
    var homePullInProgress = false
    /// Home asked for a pull while one ran or while offline: one more is owed (`pullForHome`).
    var homePullOwed = false
    /// A deeper launch pull asked for while one ran (Verify iCloud access's): run after it, at least this deep (ADR 0113).
    var deeperRestoreOwed: Int?
    /// The connection came back while one of Home's pulls ran: if that pull ends incomplete, one more attempt at once
    /// (`pullForHomeIfOwed`).
    var homePullReconnected = false
    var currentLaunchPull: LaunchPullKind = .checking { willSet { onCurrentLaunchPullChange(newValue) } }
    /// How the last pull of the event log from iCloud went; nil until a pull has run.
    var lastCloudPull: CloudPullOutcome? { willSet { onLastCloudPullChange(newValue) } }
    /// The largest depth a pull that puts up the line asked for since one that deep ran to the end: only a pull that
    /// asks as far clears the line.
    var unfinishedDepth: Int?
    /// Each pull's number, in the order they began, and the newest number of a finished read at each depth: an older
    /// read's failure is not shown over a later one that finished as deep.
    var pullSequence = 0
    var finishedReads: [Int: Int] = [:]
    /// How many records the finished pulls could not read, and how far the deepest of them asked that found one: only one that finishes as deep can say that there is none,
    /// not one that is cut off either (`noteOutcome`).
    var unreadableFound: (count: Int, depth: Int)?
    var pendingSweepActive = false { willSet { onPendingSweepActiveChange(newValue) } }
    var pendingSweepWaiting = false { willSet { onPendingSweepWaitingChange(newValue) } }

    // Authoritative state, not mirrors. Internal because moved extensions use it across files.
    var cloudReuploadCount: Int?
    var encryptedResetHandled = false
    /// How many events the reset's notice says are re-uploading: those re-queued when the reset was found, and those the
    /// store re-queued once its reading had read the log (a reset found while it waited).
    var reuploadingAfterTheReset = 0
    var bindingsInUse: [UUID: Int] = [:]
    /// The events with a joined name whose sending waits for its turn, and those whose own full sending has been asked for and isn't over (`pushAJoinedName`).
    var joinedNamesThatWait: Set<UUID> = []
    var fullSendsAskedFor: Set<UUID> = []
    var retryingSync = false
    var sweepRerunOwed = false
    /// What failed in this launch's upload runs, which decides their order (`UploadRules`). In memory, across runs.
    var uploadMarks = UploadRules.Marks()
    /// What is left of the time that the run under way may wait for the alerts to the other devices (`setTheAlertsUpFirst`).
    var alertsTimeLeft = alertsFirstLimit
    /// The records of which all was in iCloud before their row in the log changed, as they were then (`aFactLanded`).
    var landedMeanwhile: [UUID: Event] = [:]
    /// How long the five-minute check leaves what iCloud turns down.
    var checkWait = UploadRules.CheckWait()
    /// The tries of a disarm that didn't reach iCloud (`keepTryingTheDisarm`).
    var disarmTries = DisarmTries()
    /// iCloud turned a sign of life down, and none has got through since (`noteBeatResult`).
    var aBeatWasTurnedDown = false
    /// The launch's check of iCloud's copies ran while the event log's reading waited, and had none of the log's records
    /// to look for: it is made again once a reload has read the log (`theReadingsWaitEnded`).
    var cloudCopiesCheckOwedAfterTheReading = false
    /// A check of iCloud's copies is running: another asked meanwhile starts none beside it (ADR 0114).
    var cloudCopiesCheckRunning = false
    /// The records that a check could pick from which has no answer, or not yet: the next one goes by them.
    var recordsOfACheckWithoutAnAnswer: Set<UUID>?
    /// Another check was asked for while one ran: one runs once that one ends (ADR 0114), since the answer can be older than what was asked for.
    var cloudCopiesCheckOwedAfterTheRunningOne = false
    /// When a return to the screen last started a check of iCloud's copies: at most one an hour (ADR 0114).
    var lastCloudCopiesCheckAtAReturn: Date?
    var heartbeatSession: UUID?
    var heartbeatSequence = 0
    var heartbeatTimer: Timer?
    /// iCloud's outage as the beats tell it, and whether the app is away from the
    /// screen, which the next armed session's tracker starts with.
    var beatOutage = BeatOutage()
    var beatOutageAppAway = false
    /// The signer of the log, whose signatures each capture a download brings is compared with before it joins its
    /// record: the launch hands it the log's signer
    /// (`MalinoisApp.makeServices`); without one (a test's engine), nothing is compared.
    var downloadSigner: EvidenceSigner?
    /// Begins a setup of the alerts to the owner's other devices, under a run's lease or one of its own, and answers it: the engine's
    /// (`refreshAlertSetup`), which keeps whether one is still owed.
    var beginAlertSetup: @MainActor (CloudEnrollment.Lease?) -> Task<Void, Never>? = { _ in nil }
    /// What the looks at the account's alerts have found (`MonitoringEngine.lookAtTheAlerts`), and who is told that it changed.
    var alertsLook = AlertsLook() { didSet { if alertsLook.off != oldValue.off { onAlertsFoundOffChange() } } }
    var onAlertsFoundOffChange: @MainActor () -> Void = {}
    /// How long after a first answer that alerts are off iCloud is asked again.
    var alertsLookAgainAfter: Duration = .seconds(10)

    // These main-file constants are not function/type bodies, so the move-kit parser does
    // not copy them. Keep both original limits explicitly with stageDownloadedAsset.
    nonisolated static let maxDownloadedStillBytes = 25 * 1024 * 1024
    nonisolated static let maxDownloadedMovieBytes = 600 * 1024 * 1024

    init(settings: AppSettings, eventStore: EventStore, cloud: CloudExfiltrator,
         timing: EngineTiming, connectivity: ConnectivityMonitor,
         thermalState: @escaping @MainActor () -> ProcessInfo.ThermalState) {
        self.settings = settings
        self.eventStore = eventStore
        self.cloud = cloud
        self.timing = timing
        self.connectivity = connectivity
        self.thermalState = thermalState
        eventStore.onRequeuedAfterTheReading = { [weak self] more in self?.requeuedAfterTheReading(more) }
        eventStore.onTheWaitEnded = { [weak self] in self?.theReadingsWaitEnded() }
        // The bindings' pruning waits for the evidence signer's naming of its lines (ADR 0098's decision 5), and runs then.
        eventStore.onSignerNamedItsLines = { [weak self] in self?.pruneCloudBindingsIfReadable() }
        refusedFilesWatch = eventStore.$events.sink { [weak self] events in
            self?.pruneRefusedFiles(in: events)
            self?.pruneUploadMarks(in: events)
        }
        // A change from verified to not, not each "not verified" set again on an installation never verified.
        verificationWatch = cloud.enrollment.$verified.removeDuplicates().dropFirst().sink { [weak self] verified in
            if !verified { self?.verificationLost() }
        }
    }

    /// A refused file's event leaves the list once its row is synced, its own upload having gone through in full, or once
    /// it has left the log. Reads the log as it is about to be (`events`): the publisher fires before the store's
    /// value changes.
    func pruneRefusedFiles(in events: [Event]) {
        guard !refusedFileEvents.isEmpty else { return }
        let waiting = Set(events.lazy.filter { $0.cloudSyncState != .synced }.map(\.id))
        let kept = refusedFileEvents.intersection(waiting)
        if kept != refusedFileEvents { refusedFileEvents = kept }
    }

    // These names preserve existing moved expressions. Each access asks the current host;
    // never cache this group across an await. An unattached component has no active watch.
    var state: MonitoringState { host?.cloudHostState ?? .disarmed }
    var sessionPhase: SessionPhase { host?.cloudHostSessionPhase ?? .disarmed }
    var armedSince: Date? { host?.cloudHostArmedSince }
    var isCharging: Bool { host?.cloudHostIsCharging ?? true }
    var liveFloodAnchorID: UUID? { host?.cloudHostLiveFloodAnchorID }

    // A bridge, not another count. Only pullFromCloud writes it, immediately after merge.
    var eventCount: Int {
        get { eventStore.events.count }
        set { host?.cloudEventCountDidChange(to: newValue) }
    }

    // Keep the original backup/Verify ordering without importing their engine concerns.
    func logStateChange(_ kind: StatusKind) { host?.cloudRecordBackupChange(kind) }
    func writeOwedReinstallRecord() { host?.cloudWriteOwedReinstallRecord() }
    func refreshNotificationHealth() async { await host?.cloudRefreshNotificationHealth() }

    /// Bind a newly created first-hand record before journaling or any asynchronous capture/upload work.
    func registerLocalEvent(_ event: Event) { cloud.enrollment.registerLocalEvent(event) }

    /// Clear the per-watch notices: the reset notice and the re-upload count. The process reset guard stays set. Since
    /// 1.14 an iCloud refusal is not one of them: it stays until an upload goes through, and the arm check shows it
    /// (ADR 0101).
    func resetWatchNotices() {
        cloudResetNotice = nil
        cloudReuploadCount = nil
    }

    /// A finite operation's explicit strong ownership of the host. It is never stored on
    /// the coordinator, timer or uploader, so it cannot create a permanent ownership cycle.
    @MainActor
    struct FiniteWorkLifetime {
        private let owner: (any MonitoringCloudHost)?
        init(owner: (any MonitoringCloudHost)?) { self.owner = owner }
        func keepAlive() { withExtendedLifetime(owner) {} }
    }

    /// Take this synchronously before creating a task, not inside its first scheduled turn.
    func retainHostForFiniteWork() -> FiniteWorkLifetime { FiniteWorkLifetime(owner: host) }

    #if DEBUG
    var evidencePushForTesting: ((Event) async -> CloudExfiltrator.ExfilOutcome)?
    var sweepUploadForTesting: ((Event) async -> (state: CloudSyncState,
                                                transient: CloudExfiltrator.TransientFailure?))?
    var sweepTransientForTesting: CloudExfiltrator.TransientFailure?
    var sweepDisarmSignalsForTesting: [UUID: Bool] = [:]
    var sweepStandInAlertsForTesting: [UUID] = []
    var cloudPresenceForTesting: (([String]) async -> Set<String>?)?
    var cloudAccountForTesting: String?
    var cloudFetchForTesting: ((Int) async -> (events: [Event], complete: Bool))?
    /// How many launch pulls have ended, deferred or run: what a test waits on.
    var launchPullsEndedForTesting = 0
    /// With `cloudFetchForTesting`: how many records its fetch found and could not read.
    var cloudUnreadableForTesting = 0
    var beatSendForTesting: ((HeartbeatBeat) async -> Bool)?
    /// The uptime clock the tripwires' and iCloud's outages are timed on.
    var outageClockForTesting: (() -> TimeInterval)?
    /// What a beat met, in place of iCloud's answer; before `beatSendForTesting`.
    var beatResultForTesting: ((HeartbeatBeat) async -> CloudExfiltrator.BeatResult)?
    var latestBeatFetchForTesting: ((UUID) async -> LastHeard)?
    var beatTrailsTrimForTesting: (@MainActor ([BeatSession]) async -> [UUID: BeatTrimOutcome])?
    var requiresCloudLeaseForTesting = false
    var fullMediaFetchForTesting: (@MainActor (UUID, [String]?) async -> CloudExfiltrator.FullMediaFetch?)?
    /// Told of each fact `pushFactIfCloud` sends on, past its backup check (a test
    /// reads a flood's final push).
    var factPushedForTesting: (@MainActor (Event) -> Void)?
    #endif
}
