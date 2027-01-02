import Foundation

@MainActor
protocol MonitoringTripHost: AnyObject {
    // Read on demand. Do not copy these into a second session/watch snapshot.
    func tripSituation() -> Situation
    /// How many of the network's alarms have run out their two minutes (`Alarm.haveRunOut`).
    var tripAlarmsRunOut: Int { get }
    var tripState: MonitoringState { get }
    var tripSession: Int { get }
    var tripDryRunActive: Bool { get }
    var tripCameraShouldBeWarm: Bool { get }

    // Sensor mechanisms stay on the engine. nil vs [] is preserved for vision traces.
    func tripConsumeDryRun(_ sensor: SensorType) -> Bool
    /// The clock that no setting moves.
    var tripLapseNow: ContinuousClock.Instant { get }
    func tripNoteMotion()
    func tripRecentTrace(for sensor: SensorType) -> [Double]?
    /// Whether Vision watches at this moment.
    func tripVisionIsWatching() -> Bool
    /// The still of the reference a slow Vision trip compared against, handed over once.
    func tripTakeVisionReferenceStill() -> VisionStill?
    func tripRearmSensor(_ sensor: SensorType)
    func tripRebaselineEnabledSensors()
    func tripRebaselineSensor(_ sensor: SensorType)

    // Synchronous root publications, at their original positions in the responder's sequence.
    func tripGoCovert()
    /// An answer begins (ADR 0122): the session's number, which the answer brings back when it is done; nil when none may begin.
    func tripRespond() -> Int?
    func tripStampTrigger(at date: Date)
    func tripPublishEventCount(_ count: Int)
    func tripNoteCandidateEvent(_ id: UUID)
    /// A wrong PIN on the armed screen's pad: what is recorded up to it stays unmarked, whoever types the right one.
    func tripNoteWrongPIN()
    /// True when Malinois uploads none of the files of an event built now for `armedSession`, its session past its
    /// allowance for iCloud; nil when they may upload (ADR 0114).
    func tripFilesStayOnThisPhone(_ armedSession: String?) -> Bool?
    /// An event just added: when marked, its session's allowance entry, once (ADR 0114).
    func tripNoteMarkedEvent(_ event: Event)
    /// Whether the session numbered `session` is still the live one, its answer under way.
    func tripMayReturn(after session: Int) -> Bool
    func tripReturnToWatching(after session: Int)
    /// A network lost while its check could not run is looked at again.
    func tripRecheckBlackout(afterANoise: Bool)

    // Physical response policy stays on root. No alert/siren/screen flags leak into the protocol.
    /// What the table says of `moment`, shown and sounded.
    /// `capture`: what the trip's own capture came to, for the alert's record.
    func tripShow(_ moment: ShownMoment, capture: AlertCaptures.Outcome?)
    /// Whether the screen may light a flood's next photo, somebody having `handled` the phone lately or not.
    func tripLightsAFloodsPhoto(handled: Bool) -> Bool
    /// A signal loss's frame, taken, saved or not.
    func tripNoteSignalLossFrame(saved: Bool, alarm: Int?)
    /// The one decision about the camera when a capture lets it go, or at a trip response's end
    /// (ADR 0111).
    func tripDecideCameraAtRelease()
    func tripWarmActiveCamera()
    /// The camera is down and is not started now: Vision's stop, if it should be watching, counts from here.
    func tripNoteVisionAwaitsTheCamera()

    /// The engine's phase (ADR 0089): one derivation, read here as the engine has it.
    var tripSessionPhase: SessionPhase { get }

    // Direct session notice publication differs from policy-checked capture failure reporting.
    func tripSetCameraNotice(_ notice: String?)
    /// Clears Home's camera notice only while it is still `notice`.
    func tripClearCameraNotice(matching notice: String)
    func tripReportCaptureNotice(_ notice: String?)
    func tripLogCameraError()
    /// The name of the armed session live now, or `Event.noArmedSession` (ADR 0095).
    var tripArmedSessionName: String { get }
}

/// Owns trip, flood and interrupted-capture coordination. Hardware and published UI stay on its weak root host.
@MainActor
final class MonitoringTripResponder {
    weak var host: (any MonitoringTripHost)?
    let settings: AppSettings
    let eventStore: EventStore
    let camera: any EvidenceCamera
    let capturePipeline: EvidenceCapturePipeline
    let cloudCoordinator: MonitoringCloudCoordinator
    let connectivity: ConnectivityMonitor
    let timing: EngineTiming
    let thermalState: @MainActor () -> ProcessInfo.ThermalState

    init(settings: AppSettings, eventStore: EventStore, camera: any EvidenceCamera,
         capturePipeline: EvidenceCapturePipeline, cloudCoordinator: MonitoringCloudCoordinator,
         connectivity: ConnectivityMonitor, timing: EngineTiming,
         thermalState: @escaping @MainActor () -> ProcessInfo.ThermalState) {
        self.settings = settings
        self.eventStore = eventStore
        self.camera = camera
        self.capturePipeline = capturePipeline
        self.cloudCoordinator = cloudCoordinator
        self.connectivity = connectivity
        self.timing = timing
        self.thermalState = thermalState
    }

    var correlationWindow: TimeInterval { timing.correlationWindow }

    /// How often, while armed, to free latched-but-uncorroborated sensors.
    var refractorySweepInterval: TimeInterval { timing.refractorySweepInterval }

    var refractoryTimer: Timer?

    // MARK: - Flood coalescing
    /// What a flood is timed on, all of it: the clock that no setting moves. By the iPhone's own, set back by an hour, its next photo and its next save waited for
    /// an hour, and set forward, the trips of the last minute were forgotten.
    var steadyNow: ContinuousClock.Instant { host?.tripLapseNow ?? ContinuousClock.now }

    /// The iPhone's own clock, which can be set at any moment: a trip's date.
    var dateNow: Date {
        #if DEBUG
        if let dateForTesting { return dateForTesting() }
        #endif
        return Date()
    }
    #if DEBUG
    var dateForTesting: (() -> Date)?
    #endif

    /// The time in which trips are counted; how many are a flood is `ResponseTable`'s.
    var floodWindow: TimeInterval { timing.floodWindow }

    /// A flood is considered over once its sensor is quiet this long.
    var sustainedIdleClear: TimeInterval { timing.sustainedIdleClear }

    /// Even during a flood, keep capturing on this cadence (photo-only) so a real tamper
    /// that merely looks like a flood is never left un-photographed. Coalescing then
    /// suppresses log spam and upload volume, not the evidence itself.
    var floodCaptureInterval: TimeInterval { timing.floodCaptureInterval }

    var lastFloodCapture: ContinuousClock.Instant?

    /// When somebody last touched or moved the phone, or its cable, during a photo or clip too: whether a flood's photo is lit under
    /// the warning (`captureFloodEvidence`).
    var lastHandled: ContinuousClock.Instant?
    nonisolated static let tripwiresOfAHand: Set<SensorType> = [.touch, .motion, .power]
    /// How long after that somebody counts as being at the phone.
    nonisolated static let handledFor: TimeInterval = 60

    /// The flood's count as it last went to iCloud, and when; from its first record on.
    var lastFloodSend: (count: Int, at: ContinuousClock.Instant)?

    /// Last time the coalesced counter was flushed to disk — the write, not the count,
    /// is throttled; in-memory stays current and the clear timer flushes the final value.
    var lastFloodPersist: ContinuousClock.Instant?

    var sensorTripTimes: [SensorType: [ContinuousClock.Instant]] = [:]
    /// When each tripwire last began a record: a trip's, or a flood's first. What it joined is none.
    var lastOwnRecord: [SensorType: ContinuousClock.Instant] = [:]
    /// The answer under way, or the last one, is to a noise that persists (`isAnsweringANoiseAlone`).
    var theAnswerIsToANoise = false

    /// The current coalesced "sustained activity" event, while flooding. Every write works on
    /// the stored copy (`storedAnchor`), since the record can change while the flood runs; this
    /// copy names the record, and stands in for it only if the store has dropped it.
    var sustainedEvent: Event? {
        didSet { if sustainedEvent?.id != oldValue?.id { eventStore.openFloodRecord = sustainedEvent?.id } }
    }

    /// The live flood's record, which the engine still pushes after its row has left a full log: its account binding
    /// is kept.
    var liveFloodAnchorID: UUID? { sustainedEvent?.id }

    var sustainedClearTimer: Timer?

    /// Recent trips awaiting the combination check: sensor → timestamp.
    var recentTrips: [SensorType: Date] = [:]

    /// Sensors that have tripped and not yet been re-armed. A one-shot monitor stays
    /// latched until a trigger fires (→ `resetForTheNextTrip`) or the refractory sweep frees it.
    ///
    /// KEEP THE SWEEP — as defence in depth. Every latch path today does reach `resetForTheNextTrip`:
    /// a trip either fires a trigger (`respond` → `resetForTheNextTrip`), coalesces into a flood (→ the same),
    /// or lands during a capture and is folded into the in-flight event without latching at
    /// all (`tripsDuringCapture`). This comment used to claim that a trip
    /// arriving while `isHandlingTrigger` was true latched without a re-arm — that path
    /// never existed: the flag and `.triggered` are always set together, so the state guard
    /// dropped such trips outright (fixed above). The sweep stays because
    /// its failure mode — a latched monitor silently deaf — is exactly the one worth a
    /// half-second backstop against any future path that forgets.
    var latchedSensors: Set<SensorType> = []

    /// A trip or a wrong PIN is being answered. One answer runs at a time: only its own end, or the disarm, ends it.
    var isHandlingTrigger: Bool { sessionPhase == .responding }

    /// Trips that arrived while a capture was already running (`.triggered`, photo or fixed
    /// clip). Each is on the in-flight event in the log at once (`EventStore.join`), and
    /// folded into the response's own copy when the capture finishes: a
    /// grab-then-unplug whose cable pull landed inside the ~1–5 s capture window used to be
    /// recorded as "Device motion" only — the second step's trip was dropped with no record
    /// anywhere. Until-clear clips were the only mode that handled the window.
    /// By arm session: one set for the whole engine let a response from an earlier
    /// watch, still saving after a disarm and re-arm, fold the new watch's trips into its own
    /// event and clear them from the new one. A disarm no longer drops the trips pending
    /// then: the capture's response still folds them when it ends.
    var tripsDuringCapture: [Int: Set<SensorType>] = [:]

    /// How many of the network's alarms had run out their two minutes when the last trip or wrong PIN came, one that joined a photo or clip included: its
    /// answer and its send take it along (`ResponseTable`, rows E and F).
    private(set) var alarmsRunOutAtTheLastTrip = 0
    func noteThatATripCame() { alarmsRunOutAtTheLastTrip = host?.tripAlarmsRunOut ?? 0 }

    /// The record that the last answer began with.
    var lastAnswered: UUID?

    #if DEBUG
    /// Pauses a completed evidence write before its response performs camera cleanup.
    /// Tests replace the watch during this suspension to exercise stale response ownership.
    var captureStoredForTesting: ((UUID) async -> Void)?

    #endif

    /// True while a blackout, flood-cadence or retry capture is using the camera (ADR 0003).
    var cadenceCaptureBusy = false {
        didSet {
            // The interruption's end may have arrived during a flood/blackout still.
            // Its release is the next opportunity; no polling or extra end is needed.
            if oldValue && !cadenceCaptureBusy { scheduleInterruptedCaptureRetry() }
        }
    }

    /// A capture that failed for an interruption, waiting for the interruption to end, or that found the camera busy.
    /// One slot: the latest such failure; consumed by the one bounded retry. A wrong PIN typed while another record's
    /// capture ran has it too, and that capture's own failure doesn't take it back.
    var captureRetry: CaptureRetry?

    /// The interruption text this handler put in Home's camera notice, while it may still be there: the end of the
    /// interruption clears the notice only if it still says this, so a runtime error's, a warm-up failure's or a
    /// capture failure's notice that replaced it stays (a yes/no flag before, which only a
    /// capture failure's report cleared).
    var interruptionNoticeShown: String?

    /// When the last camera runtime error was acted on. Runtime errors arrive in storms (a
    /// session that cannot start emits one per attempt), so within `cameraErrorDebounce` a
    /// repeat adds no audit record and no re-warm of its own — one of each per storm, never a
    /// record-and-re-warm loop. Since 1.17 the camera is started again when that wait is over
    /// (`cameraRestart`), and a wait ends with its armed session.
    var lastCameraRuntimeErrorAt: Date?
    /// The start owed to a camera that failed again within that wait; nil when none is.
    var cameraRestart: Timer?

    /// The latest interruption the camera reported, and when the latest one
    /// ended. A capture that fails with no interruption live at the end of its attempt may still
    /// be the casualty of one that began (and ended) during it — the failure is then classified
    /// from this, and the one bounded retry runs at once instead of waiting for an end that has
    /// already come.
    var lastInterruption: (reason: CaptureInterruptionReason, at: Date)?

    var lastInterruptionEndedAt: Date?

    /// Trigger timestamps inside the flood window, for the count of all trips (`tripsInTheLastMinute`).
    var recentTriggerTimes: [ContinuousClock.Instant] = []

    /// What the table says of `moment`, from the facts as they are now.
    func kept(_ moment: KeptMoment) -> Kept { ResponseTable.kept(moment, host?.tripSituation() ?? Situation()) }

    func show(_ moment: ShownMoment, capture: AlertCaptures.Outcome? = nil) { host?.tripShow(moment, capture: capture) }

    // These adapters always read the current root, including after a suspension.
    var state: MonitoringState { host?.tripState ?? .disarmed }
    var armSession: Int { host?.tripSession ?? -1 }
    var showingCalibrationReview: Bool { sessionPhase == .card }
    var sessionPhase: SessionPhase { host?.tripSessionPhase ?? .disarmed }   // ADR 0089
    var dryRunActive: Bool { host?.tripDryRunActive ?? false }
    var cameraShouldBeWarm: Bool { host?.tripCameraShouldBeWarm ?? false }
    var isCapturingUntilClear: Bool { capturePipeline.isCapturingUntilClear }

    func goCovert() { host?.tripGoCovert() }
    func warmActiveCamera() { host?.tripWarmActiveCamera() }
    func decideCameraAtRelease() { host?.tripDecideCameraAtRelease() }
    func report(cameraNotice notice: String?) { host?.tripReportCaptureNotice(notice) }
    func beginBindingUse(_ id: UUID) { cloudCoordinator.beginBindingUse(id) }
    func endBindingUse(_ id: UUID) { cloudCoordinator.endBindingUse(id) }
    /// A record's own photo or clip, from before the record is in the log until what came of it is in the record: its binding stays, and a
    /// full log leaves the record. Not for a send, which needs the binding alone.
    func beginCapture(for id: UUID) { beginBindingUse(id); eventStore.captureBegins(for: id) }
    func endCapture(for id: UUID) { eventStore.captureEnds(for: id); endBindingUse(id) }
    func pushFactIfCloud(_ event: Event) { cloudCoordinator.pushFactIfCloud(event) }
    /// The record `what` is written: sent quickly, where the table says so.
    func sendNow(_ event: Event, _ what: SentRecord) {
        if kept(.aRecordIsWritten(what)).send == .quick { pushFactIfCloud(event) }
    }
    /// It is complete: sent in full, as whose the table says.
    func sendInFull(_ event: Event, _ what: SentRecord) {
        guard case .full(let whose) = kept(.aRecordIsComplete(what)).send else { return }
        cloudCoordinator.exfiltrateInBackground(event, as: whose)
    }

    /// Acquired before strong finite spawns; for the weak retry, acquired only after task admission.
    struct FiniteWorkLifetime {
        private let owner: (any MonitoringTripHost)?
        init(owner: (any MonitoringTripHost)?) { self.owner = owner }
        func keepAlive() { withExtendedLifetime(owner) {} }
    }
    func retainHostForFiniteWork() -> FiniteWorkLifetime { FiniteWorkLifetime(owner: host) }

    /// Original startWatching fragment, before the connection baseline and monitor start.
    func resetForWatchStart() {
        recentTrips.removeAll()
        latchedSensors.removeAll()
        sensorTripTimes.removeAll()
        lastOwnRecord.removeAll()
        recentTriggerTimes.removeAll()   // Don't inherit a prior session's aggregate-flood count
        sustainedEvent = nil             // nor its flood anchor
        lastFloodCapture = nil
        lastFloodSend = nil
        lastFloodPersist = nil
        lastHandled = nil
    }
    /// The disarm's step 5, what the armed session's answers kept for later: a photo to be tried again and a camera to be started
    /// again, which never cross a disarm, the sweep, and the flood with what was counted towards one, its final
    /// count sent before (`sealFloodAtDisarm`). It takes no camera from a photo still under way (`cadenceCaptureBusy`).
    func endWhatIsOwed() {
        captureRetry = nil
        cameraRestart?.invalidate(); cameraRestart = nil
        lastCameraRuntimeErrorAt = nil
        refractoryTimer?.invalidate(); refractoryTimer = nil
        sustainedEvent = nil
        lastFloodCapture = nil
        lastFloodSend = nil
        lastFloodPersist = nil
        lastOwnRecord.removeAll()
        sensorTripTimes.removeAll()
        recentTriggerTimes.removeAll()
    }
    /// The disarm's last step: the trips not answered and the tripwires that wait.
    func clearTriggerStateAfterDisarm() {
        recentTrips.removeAll()
        latchedSensors.removeAll()
        // Not `tripsDuringCapture`: the in-flight response folds it into its record when its capture ends, and it is its own session's.
    }
    func noteCaptureNoticeReplacedInterruption() { interruptionNoticeShown = nil }
}
