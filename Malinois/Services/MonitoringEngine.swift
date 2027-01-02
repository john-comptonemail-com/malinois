//
//  MonitoringEngine.swift
//  Malinois
//
//  The coordinator / primary view-model. Drives the state machine, owns the
//  sensor monitors, the camera, the cloud exfiltrator and the event store. Its trip
//  responder turns sensor trips into stored evidence; its cloud coordinator owns upload
//  coordination. Its arming flow owns progression and timers. This root retains published
//  watch state, physical response policy and recovery marker transitions.
//
//  State machine:
//    disarmed → guidedAccessCheck → arming (grace) → calibrating (~3s)
//             → armed → triggered → armed (re-arm immediately & keep watching)
//  On a trigger the app captures, re-arms, then uploads to iCloud in the
//  background (upload is not a state). Reaching `disarmed` requires the PIN.
//

import Foundation
import OSLog
import Combine
import UIKit
import AVFoundation
import UserNotifications

/// A "go loud" escalation — the app has abandoned covertness because the trigger
/// pattern points to a sophisticated adversary, not an opportunistic snoop.
enum Escalation: Equatable {
    /// Suspected jamming.
    case blackout
    /// Sustained synthetic tampering (flooding).
    case flood

    var message: String {
        switch self {
        case .blackout: return "POSSIBLE SIGNAL INTERFERENCE\nTHIS DEVICE IS PROTECTED"
        case .flood:    return "SUSTAINED TAMPERING DETECTED\nTHIS DEVICE IS PROTECTED"
        }
    }
}

@MainActor
final class MonitoringEngine: ObservableObject {

    // MARK: - Published state

    /// The armed session (ADR 0122): whether Malinois is disarmed, arming or live, which part of that it is in, and the last
    /// completed watch. It changes by its own functions alone, each called at one place in this file; everything else reads it, or
    /// one of the older names, which are views of it (MonitoringEngine+ArmedSession.swift). The screens are told when what they show
    /// of it changes: once for each move or lift, and never for one that was refused.
    private(set) var armedSession = ArmedSession() {
        willSet { if !newValue.looksTheSame(as: armedSession) { objectWillChange.send() } }
        didSet {
            // The app-switcher cover shows the emblem when there is something to hide, and
            // plain black while a watch is live — where a logo would advertise the app that
            // covert mode exists to conceal.
            PrivacyCover.shared.isCovert = countdownHasBegun
            // A countdown ends a test, and its sending at once: the minute since the tap still counts.
            if state == .arming || state == .armed, testAlertAttempt != nil {
                testAlertAttempt = nil
                testAlertSending = false
            }
            #if DEBUG
            if !armedSession.looksTheSame(as: oldValue) { armedSessionToldForTesting.send(armedSession) }
            #endif
            refreshCoverTouches()
        }
    }
    /// The protection settings whose change has its entry in memory alone, the log not saved yet (`recordProtectionChanges`).
    var protectionAwaitingTheLog: ProtectionSettings?
    /// The last choice at Settings' picker of which camera, in this run of Malinois, was Front. Where the camera is at Front though the settings last recorded have
    /// it at Rear or Auto, and Vision is off, that tells somebody's choice from Malinois's own step back (`withTheCameraThatVisionTookAlong`).
    var frontWasChosen = false
    /// What the armed session has counted and written once: made afresh by each arm. Not published, as no screen shows it.
    var tally = SessionTally()
    @Published private(set) var guidedAccessEnabled: Bool = UIAccessibility.isGuidedAccessEnabled {
        didSet {
            // On while disarmed, the screen stays on a while; off, it may sleep at once.
            if guidedAccessEnabled != oldValue { resetGuidedAccessScreenHold() }
            noteGuidedAccessChange(from: oldValue, to: guidedAccessEnabled)   // ended during a watch: a record
        }
    }

    /// Whether this iPhone has no device passcode: a forced restart then opens it and
    /// ends Guided Access, and the arming screen says so. Read when that screen appears and when the app is back on it
    /// (`refreshDevicePasscode`, in MonitoringEngine+ArmPINCheck.swift, which sets it).
    @Published var devicePasscodeMissing = false

    @Published private(set) var graceRemaining: Int = 0
    @Published private(set) var calibrationProgress: Double = 0   // 0…1
    @Published var lastTriggerDate: Date?
    @Published var eventCount: Int = 0

    /// True while the capture flash (white screen) is lighting a front-camera
    /// shot. ArmedView shows a full-screen white overlay when this is set.
    @Published private(set) var captureFlash = false

    /// The live armed session (`liveArmedSession`, ADR 0095), where the camera's queue can read it too.
    let liveSession = LiveSession()

    /// A camera-related warning to surface on Home (e.g. multi-cam fell back to
    /// front-only). Nil when there's nothing to report.
    @Published private(set) var cameraNotice: String?

    /// A microphone-related warning (denied permission, dead recorder) — sibling of
    /// `cameraNotice`, surfaced on Home.
    @Published private(set) var audioNotice: String?

    /// Set when an alert ended with the siren asked for, never sounding and failing to start:
    /// Home's notice once the owner is back, in the words for a known cause or without one, its
    /// second sentence only when that alert's evidence capture ran normally. It follows the last alert: gone when a
    /// later alert's siren has sounded, and at the next arm.
    @Published private(set) var sirenNotice: String?
    /// Home's siren notice when the cause is known: every failed start was iOS refusing the audio (the words of 1.15).
    nonisolated static let sirenNoticeWithCause = "The siren couldn't sound during the last alert - the audio output was held (a call or another app). The alert and evidence capture ran normally."
    /// Home's siren notice when the cause is not known.
    nonisolated static let sirenNoticeNoCause = "The siren couldn't sound during the last alert. The alert and evidence capture ran normally."
    /// The two notices' first sentences alone, for an alert whose evidence capture did not run normally or made none: the
    /// second says it ran normally.
    nonisolated static let sirenNoticeWithCauseAlone = "The siren couldn't sound during the last alert - the audio output was held (a call or another app)."
    nonisolated static let sirenNoticeNoCauseAlone = "The siren couldn't sound during the last alert."
    /// The interruption's record that Home's line names: the recovery's own record, or the lapse
    /// logged as the armed session went to the background; saved beside the line until the owner's own ARM tap. Home
    /// says "The Event Log has the record." only while the log has it.
    @Published private(set) var interruptedSessionRecord: UUID?

    /// TAKES the siren's record of the alert just ended, at each of its ends: its own time
    /// (`endWhatIsUp`), the disarm and the network's return, before the siren stops, with the
    /// alert's record of its evidence capture. An alert in which the siren was asked for, never played and failed
    /// to start, however few its tries, sets Home's notice and writes a quiet entry, which outlives the notice;
    /// at a disarm the entry comes before "disarmed". Each names the cause only when it is known, and
    /// the notice says the capture ran normally only when it did. An alert whose siren sounded takes an earlier
    /// alert's notice away: it follows the last alert; a disarm with no alert under way leaves it. One that sounded and was then
    /// cut off leaves a quiet entry too, whether or not it came back, with the cause where it is known. Taking it
    /// leaves no alert's silence to a later one. `ended`: the alarm just over, nil where none was up.
    func noteSirenOutcome(of ended: Alarm.Current?) {
        let captures = ended?.captures ?? AlertCaptures(), cutOff = siren.cutOff   // asked before it is taken
        switch siren.takeAlertOutcome() {
        case .nothing:
            return
        case .sounded:
            sirenNotice = nil
            if let cutOff { logStateChange(.fixed(cutOff == .audioTaken ? .sirenInterrupted : .sirenInterruptedNoCause)) }
        case .didNotSound(let causeKnown):
            sirenNotice = Self.sirenNotice(causeKnown: causeKnown, captureRanNormally: captures.ranNormally)
            logStateChange(.fixed(causeKnown ? .sirenNotSounded : .sirenNotSoundedNoCause))
        }
    }

    /// Pure (unit-tested): Home's siren notice for an alert whose siren did not sound, with or without its cause,
    /// its second sentence, that the alert and evidence capture ran normally, only when the capture did.
    nonisolated static func sirenNotice(causeKnown: Bool, captureRanNormally: Bool) -> String {
        switch (causeKnown, captureRanNormally) {
        case (true, true): sirenNoticeWithCause
        case (true, false): sirenNoticeWithCauseAlone
        case (false, true): sirenNoticeNoCause
        case (false, false): sirenNoticeNoCauseAlone
        }
    }

    /// Cross-device alerts can be silently impossible on THIS device — Notifications denied
    /// for the app, or APNs registration failed — while Home still says "iCloud ready".
    /// Surfaced beside the camera/mic notices; nil when healthy or when the
    /// feature isn't in play. Made from what iOS said at the last refresh with the alerts switch as it is now, so a
    /// change in Settings shows at once.
    var notificationNotice: String? {
        Self.notificationNotice(authDenied: notificationFacts.authDenied,
                                registrationFailed: notificationFacts.registrationFailed,
                                notifyOtherDevices: settings.notifyOtherDevices,
                                timeSensitiveOff: notificationFacts.timeSensitiveOff,
                                scheduledSummary: notificationFacts.scheduledSummary,
                                soundsOff: notificationFacts.soundsOff, shownNowhere: notificationFacts.shownNowhere)
    }
    /// What iOS said of this device's notifications at the last refresh (`refreshNotificationHealth`).
    @Published private(set) var notificationFacts = NotificationFacts()
    /// Whether iOS has been asked for them in this run: before that, Settings says nothing of them.
    private(set) var notificationsRead = false
    /// Home offers the notifications prompt while this is true: a device that will
    /// receive cross-device alerts, and iOS has never been asked. Made from what iOS said at the last refresh with the
    /// switch and the account as they are now. The cheap conditions first: the enrollment's file
    /// and the event log are read only when they decide, not each time Home is drawn. Never under Guided
    /// Access, where iOS shows no permission question (ADR 0011): asked before anything else.
    var notificationAskDue: Bool {
        guard !guidedAccessEnabled else { return false }
        let cheapOnesHold = Self.notificationAskIsDue(
            authUndetermined: notificationFacts.authUndetermined, notifyOtherDevices: settings.notifyOtherDevices,
            cloudReady: cloud.accountState.isReady,
            otherDeviceSeen: true,   // the rule with the costly conditions granted
            hidden: OnboardingState.notificationAskHidden)
        guard cheapOnesHold else { return false }
        return cloud.enrollment.enrolledAccount != nil || anotherDeviceSeen   // its durable grant
    }
    /// Whether another device's evidence has reached this log (`otherDeviceSeen`). It searches the log and reads this device's
    /// identifier: not for a screen to ask as it draws (`otherDeviceKnown` is Home's).
    var anotherDeviceSeen: Bool {
        #if DEBUG
        otherDeviceSearchesForTesting += 1
        #endif
        return Self.otherDeviceSeen(events: eventStore.events, thisDevice: DeviceInfo.name, thisDeviceID: DeviceIdentity.current())
    }
    /// `anotherDeviceSeen` as last asked, for Home's line, which is drawn often: asked where a record of
    /// another device can have come in, when the log is read and when a pull has added to it, and at each refresh of iOS's
    /// answers (`noteOtherDevices`).
    @Published private(set) var otherDeviceKnown = false
    private func noteOtherDevices() {
        let known = anotherDeviceSeen
        if known != otherDeviceKnown { otherDeviceKnown = known }
    }
    /// Whether this iPhone is signed in to another iCloud account than the one verified here: what Home,
    /// Settings and the arming list say then. Not once iOS has no account, or a restricted one, which they say instead; still so while
    /// iOS calls the account temporarily unavailable or can't say. The arming list has a line on
    /// that state, which takes this one's place there (`ArmCheck.iCloudLines`).
    var anotherAccountSignedIn: Bool {
        cloud.enrollment.anotherAccountSeen && !cloud.accountState.isDefinitiveAbsence
    }
    /// Home makes Apple's rating request while this is true (`MonitoringEngine+RatingRequest.swift`).
    @Published var ratingRequestPending = false
    /// The one-time Guided Access walkthrough is due or up, over Home, from the disarm that raised it until its button
    /// (`noteDisarmForWalkthrough`); `RootView` shows it.
    @Published var guidedAccessWalkthroughDue = false
    /// The arming screen says the camera could not be asked for because Guided Access was on;
    /// computed at every arm, for the owner's own ARM tap only.
    @Published private(set) var cameraAskBlockedByGuidedAccess = false
    /// The same for the microphone, with what needs it; nil when its question was not stopped.
    @Published private(set) var micAskBlockedByGuidedAccess: MicClause?
    /// The camera this arm needs, unanswered by iOS, and the microphone, with what needs it; computed at every
    /// arm, and Home says them after it.
    @Published private(set) var cameraUnanswered = false
    @Published private(set) var micUnanswered: MicClause?

    /// iCloud's encrypted data was reset: Apple purged the cloud copies, and this
    /// device is re-uploading what it still holds. Surfaced until the next arm.
    @Published private(set) var cloudResetNotice: String?

    /// iCloud REFUSED an evidence upload (quota, auth, schema, key reset) — the server
    /// answered, so it is not interference and must not siren; it IS an owner
    /// problem, so Home says so. Cleared when an upload goes through; since 1.14 not at the arm, whose check shows it
    /// (ADR 0101).
    @Published private(set) var cloudPushRefused = false
    /// The refusal was iCloud's answer that its storage is full: Home and the arm check say so plainly
    /// (ADR 0101). Set and cleared with `cloudPushRefused`. The test's line that names a full iCloud goes with it.
    @Published private(set) var cloudPushRefusedForQuota = false {
        didSet {
            if oldValue, !cloudPushRefusedForQuota, let line = testAlertLine, TestAlert.namesFullICloud(line) {
                testAlertLine = nil
            }
        }
    }
    /// Whether an event waits in the coordinator's list of refused files: a photo or clip iCloud refused after its record
    /// landed, until the event's own upload goes through in full or it leaves the log.
    /// In memory: a relaunch forgets it.
    @Published private(set) var fileRefusalsPending = false
    /// Whether the refusal slot is named: a full iCloud's is the verified account's, so it is not named while iCloud says
    /// there is no account, and is named again when the account is back.
    var slotRefusalShown: Bool {
        cloudPushRefused && !(cloudPushRefusedForQuota && ArmCheck.accountConfirmedAbsent(cloud.accountState))
    }
    /// Whether Home and the arm check show a refusal: the slot's, or a refused file's.
    var cloudRefusalShown: Bool { slotRefusalShown || fileRefusalsPending }
    /// Whether the refusal shown names a full iCloud: only the slot's, never a refused file's, whose record reached iCloud
    /// and alerted the other devices. A full iCloud's line shows first; the general line once it clears.
    var cloudRefusalNamesFullICloud: Bool { cloudPushRefusedForQuota && slotRefusalShown }
    /// Home's refusal line, nil while none shows.
    var uploadRefusalLine: String? {
        cloudRefusalShown ? HomeView.uploadRefusedLine(quota: cloudRefusalNamesFullICloud) : nil
    }

    /// Set at launch when a prior armed session didn't end cleanly (force-quit /
    /// crash): we recovered the screen brightness and kicked off a re-sync. Shown
    /// on Home, saved across relaunches, and cleared at the owner's own ARM tap, never by the automatic re-arm that
    /// follows the recovery.
    @Published private(set) var recoveredInterruptedSession = false
    /// Set when the crash-loop guard declines an automatic re-arm: Home says so. Cleared on the next arm.
    @Published private(set) var reArmSkipped = false
    /// The owner's ARM tap's iCloud checks are out, or an earlier ARM tap's test save is out or may still be made: the
    /// arming list says "Checking iCloud…".
    @Published private(set) var iCloudCheckingAtArm = false
    /// Which arm's checks, and which of them is still out; nil at each arm until the owner's ARM tap begins them.
    var armICloudChecks: ArmICloudChecks? {
        didSet { refreshICloudCheckingAtArm() }
    }
    /// The owner's ARM taps whose test save is out or may still be made, by their arm's generation, across arms:
    /// each from its account lookup's start until the lookup ends with no save made or the save
    /// answers. An earlier arm's save, its arm cancelled or not, before or after its lookup answered, can still answer
    /// with a full iCloud, which shows at once, so no arm says "Nothing to fix." until every such tap is done.
    var armICloudSavesOut: Set<Int> = [] {
        didSet { refreshICloudCheckingAtArm() }
    }
    /// Those of them whose save has been made: a tap whose lookup made none can make none once its warm-up is over.
    var armICloudSavesMade: Set<Int> = []
    /// This arm's test save failed, by iCloud's silence or a refusal other than a full iCloud's, which has its own line: the arming
    /// list says so. Cleared at each arm.
    @Published var iCloudCheckFailedAtArm = false

    private func refreshICloudCheckingAtArm() {
        let out = (armICloudChecks?.out ?? false) || !armICloudSavesOut.isEmpty
        if iCloudCheckingAtArm != out { iCloudCheckingAtArm = out }
    }
    /// A launch-time pull from iCloud is running: Home says so, so an
    /// empty log on a fresh install reads as "still loading", not "gone". `currentLaunchPull`
    /// says whether it is a restore or a routine check.
    @Published private(set) var cloudRestoreInProgress = false
    /// What the running launch pull is doing, for Home's wording: a restore
    /// only for an empty log or an owed restore, otherwise a routine check for new events.
    @Published private(set) var currentLaunchPull: LaunchPullKind = .checking
    /// How the last pull of the event log from iCloud went: Home and the Event Log say it.
    @Published private(set) var lastCloudPull: CloudPullOutcome?
    /// The parts of the one-time screen before the first arm while it shows; set only by
    /// `startCountdownTapped`, cleared by `acknowledgeFirstArmBriefing`, when an arm begins, and when its minute
    /// without a touch runs out (ADR 0050's decision 8); auto-lock and the minute follow it (`firstArmBriefingDidChange`).
    @Published var firstArmBriefing: FirstArmBriefing.Parts? { didSet { firstArmBriefingDidChange() } }

    /// Set at arm when a siren can sound in the armed session (Siren mode, or Alarm on suspected attack in any mode:
    /// ADR 0101) but the device's media volume is low — the siren plays at system volume and can't override the
    /// hardware buttons, so warn the owner while they can still turn it up. Surfaced in the arming screens'
    /// list.
    @Published private(set) var sirenVolumeLow = false
    /// Set in its place where nobody can say how loud the siren can get.
    @Published private(set) var sirenVolumeNotKnown: ArmCheck.VolumeNotKnown?
    /// Apple's volume control on the first arming screen, and where its slider was last seen in this arm, nil without one, with iOS's number then (`mediaVolumeNow()`).
    weak var volumeControl: UIView?
    var sliderSeen: (place: Float?, number: Float)?
    /// Whether that slider was on the screen long enough to stand right, which the arming list says; until then nothing is taken from it.
    var sliderHasSettled = false
    /// The free storage the arm check reads (ADR 0101), at the ARM tap; nil when not read or the look failed.
    @Published private(set) var freeStorageBytes: Int64?
    /// Start countdown's second question, "Arm anyway", is up (ADR 0101): asked by the arming flow while the event log can't be saved or no PIN is taken after wrong ones,
    /// and cleared by either answer.
    @Published var armAnywayAsked = false
    /// What it asks about, or asked last: it keeps its words while it closes, and iOS never changes an open one's.
    var armAnywayRisks = ArmCheck.Risks(logUnreadable: true)

    /// What is up on the armed screen, and the warning that waits (ADR 0126). It changes where `ResponseTable`'s answers are carried
    /// out (MonitoringEngine+Response.swift) and at the disarm. The screens are told when what they show of it changes.
    var alarm = Alarm() {
        willSet { if !newValue.looksTheSame(as: alarm) { objectWillChange.send() } }
        didSet {
            #if DEBUG
            if !alarm.looksTheSame(as: oldValue) { alarmToldForTesting.send(alarm) }
            #endif
        }
    }
    #if DEBUG
    /// Test-only: tells of the alarm each time the screens are told of it, once the change is made.
    let alarmToldForTesting = PassthroughSubject<Alarm, Never>()
    #endif
    /// True while the on-screen tamper warning is showing (alert / siren modes).
    /// ArmedView renders the warning message when this is set.
    var alertActive: Bool { alarm.up != nil }
    /// Active "go loud" escalation (jamming blackout or a tamper flood), or nil.
    /// ArmedView shows the reason's warning.
    var escalation: Escalation? { alarm.up?.kind.escalation }
    /// Live network reachability (mirrors the connectivity monitor) — surfaced on
    /// Home as a "you're offline, evidence can't upload" warning.
    @Published var isOnline = true

    /// Result of the most recent calibration — shown as a brief "calibration
    /// complete" review before going covert, and in the Test Sensors view.
    @Published var lastCalibration: CalibrationSummary?

    /// Live "Test Sensors" (dry-run) state — sensors run and report readings, but
    /// nothing is recorded and the screen never goes covert.
    @Published var dryRunActive = false
    @Published var dryRunReadings: [SensorType: SensorReading] = [:]
    /// Last "would-trip" time per sensor, so the test view can flash it.
    @Published var dryRunTrips: [SensorType: Date] = [:]
    /// Cumulative would-trip count per sensor, a persistent tally.
    @Published var dryRunCounts: [SensorType: Int] = [:]
    /// Seconds until dry-run calibration begins — a visible "set the phone down" settle window,
    /// so the motion noise floor isn't learned from the hand that just tapped "Test sensors".
    /// The arming flow gets this for free from its grace period; the dry run used to skip
    /// straight to calibrating and learn garbage. Nil once calibrating/running.
    @Published var dryRunCountdown: Int?
    nonisolated static let dryRunSettleSeconds = 3
    /// Bumped by a re-calibration or a stop, so the completion of a calibration that was
    /// abandoned mid-flight finds itself stale and does nothing.
    var dryRunGeneration = 0
    var dryRunSettleTimer: Timer?

    // MARK: - Collaborators

    let settings: AppSettings
    let eventStore: EventStore
    let cloud: CloudExfiltrator
    /// Owns cloud coordination; the engine remains the observable watch host.
    let cloudCoordinator: MonitoringCloudCoordinator
    /// Owns trip, flood and retry coordination; root remains the watch and capture-pipeline host.
    let tripResponder: MonitoringTripResponder
    /// Owns arming progression and timers; root retains publications, hardware and recovery.
    let armingFlow: MonitoringArmingFlow
    /// The capture pipeline, through its seam (`EvidenceCamera`): `CameraController` in the
    /// app, a fake in the characterization tests.
    let camera: any EvidenceCamera
    /// The capture mechanism: warm-up, settle, illumination, still or clip, the
    /// both-cameras path. This engine is its host — the conformance sits at the end of the file.
    let capturePipeline: EvidenceCapturePipeline
    /// The disarm-entry state machine: the attribution candidate window, the
    /// "actively typing" grace, the pad's timeout/ceiling, and the owner-attribution event
    /// set. This engine hosts it and mirrors its `isActive` into `disarmEntryActive` below.
    let disarmEntry: DisarmEntryCoordinator
    /// Every duration the engine schedules against, through its seam (`EngineTiming`):
    /// `.production` in the app, a compressed copy in the characterization tests.
    let timing: EngineTiming

    var monitors: [SensorType: SensorMonitor] = [:]

    // MARK: - Internal timing

    /// Before the Auto illumination check, give the camera this long to re-meter
    /// the scene the device is *now* in — a resting phone often faces a dark
    /// surface, which would otherwise flash a shot that's actually in a lit room.
    private var autoExposureSettle: TimeInterval { timing.autoExposureSettle }
    /// How long a total connectivity loss must persist before it's treated as
    /// suspected jamming (rides out brief registration flaps / fades).
    var blackoutDebounce: TimeInterval { timing.blackoutDebounce }
    /// A motion trip within this window means the device isn't stationary — the
    /// blackout is then the "tamper carried away" case, not pre-emptive jamming.
    var stationaryWindow: TimeInterval { timing.stationaryWindow }

    var dryRunTimer: Timer?
    /// When Test sensors began to watch, on `lapseNow`'s clock: from there each row waits for its first reading.
    var dryRunWatchesSince = ContinuousClock.now
    var blackoutTimer: Timer?
    /// The end of the time after which a loss has its quiet entry.
    var networkLossTimer: Timer?
    private var guidedAccessObserver: NSObjectProtocol?
    private var assistiveObservers: [NSObjectProtocol] = []

    // MARK: - Camera battery-readiness
    /// Whether the device is on external power. Drives the Auto readiness policy
    /// (warm while charging, cold-start on battery). Assume true until measured.
    private var isCharging = true
    private var batteryStateObserver: NSObjectProtocol?
    /// Deferred camera teardown when Auto flips to battery, so an unplug that also
    /// fires a trigger still captures from the warm session before it stands down.
    private var cameraStandbyTimer: Timer?
    private var cameraStandbyDelay: TimeInterval { timing.cameraStandbyDelay }

    // MARK: - Jamming / connectivity
    let connectivity: ConnectivityMonitor
    /// Whether the alert subscriptions' automatic setup is owed: the arm's or a returning connection's setup was
    /// wanted and did not finish. The five-minute check tries it again while it is; a setup that finished is not
    /// repeated, so a switch turned off on another device stays off (ADR 0100's decision 3). Published: the arming
    /// screens' list says so once the arm's setup has answered (ADR 0101).
    @Published var alertSetupOwed = false
    /// The newest alert setup begun: the arm's, a returning connection's, the check's or a test's. Only its answer is
    /// noted, so an older setup that finishes later never writes over a newer one's.
    var alertSetupGeneration = 0
    /// The newest alert setup that has answered: an answer is noted unless one begun later has.
    var alertSetupAnsweredGeneration = 0
    /// A test alert under way (ADR 0102): its button says so until the test ends.
    @Published var testAlertSending = false
    /// The line under the test alert's button after a test: what went, then why the rest did not (ADR 0102).
    @Published var testAlertLine: String?
    /// When this run's last test alert began, on the clock no setting moves (`lapseNow`); nil when none began in this run.
    /// Another waits a minute (`TestAlert.tooSoon`).
    var testAlertLastStart: ContinuousClock.Instant?
    /// When this run last wrote an entry on a refused face or finger (`noteBiometricRefused`), on the same clock; before the first, long enough ago for it.
    var lastRefusalNoted = ContinuousClock.now - MonitoringEngine.refusalPause
    /// The test under way, until it ends or a countdown ends it.
    var testAlertAttempt: UUID?
    /// The changes made in Settings that iCloud or iOS answers later, under way or answered and not yet seen
    /// (`MonitoringEngine+SettingsChanges.swift`). Kept here because they outlive the Settings that began them.
    @Published var settingsChanges = SettingsChanges()
    /// When the current total connectivity loss began (nil while online). Feeds the
    /// trigger-time go-loud's blip filter: a WiFi↔cellular handoff can read as a sub-second
    /// unsatisfied path, and a trigger landing inside that instant must not sound the
    /// blackout siren on a coincidence.
    var networkLoss: NetworkLoss?

    /// True while the disarm PIN pad is open — a **mirror** of `DisarmEntryCoordinator.isActive`,
    /// kept @Published so the PIN pad view binding is unchanged. Suppresses only
    /// the *presentation* — the capture flash and the alert overlay, so they don't fight the
    /// raised PIN-pad brightness — while detection and capture keep running underneath.
    @Published private(set) var disarmEntryActive = false { didSet { refreshCoverTouches() } }

    /// Whether a touch goes through Malinois's own cover to the armed screen (`PrivacyCover.letsTouchesThrough`).
    private func refreshCoverTouches() {
        PrivacyCover.shared.letsTouchesThrough = sessionPhase.covert && !disarmEntryActive
    }

    /// True while an "until clear" clip is recording; sensor trips refresh
    /// the pipeline's activity clock (which decides when to stop) instead of firing a new
    /// event.
    var isCapturingUntilClear: Bool { capturePipeline.isCapturingUntilClear }

    /// Tamper-alert display (alert / siren response modes).
    let siren = SirenPlayer()   // internal for MonitoringEngine+SirenMicRelease.swift and the tests
    private var alertDismissTimer: Timer?
    private var alertDuration: TimeInterval { timing.alertDuration }      // extends on each new trigger
    nonisolated static let alertScreenBrightness: CGFloat = 0.55
    /// Minimum brightness while the camera is live (2.5.14): the REC badge must be visibly
    /// legible — "the app cannot go blank during recording." Below the alert level so the
    /// alert still reads as the louder state.
    nonisolated static let recordingScreenBrightness: CGFloat = 0.33
    /// Re-runs refreshBrightness when the camera session starts/stops, so the screen
    /// lifts out of covert black the moment recording begins.
    private var recordingIndicatorSub: AnyCancellable?
    /// Hears iOS's answers on the iCloud account, for Settings' no-account line.
    private var accountStateSub: AnyCancellable?
    /// The Audio sensor is paused while the siren sounds so their audio sessions
    /// (mic capture vs. alarm playback) don't fight; resumed when the siren stops.
    private(set) var audioPausedForSiren = false
    /// True while the audio tripwire is paused because a clip is recording.
    private var audioPausedForCapture = false

    #if DEBUG
    /// Test-only: the display a test stands in for the phone's, which `displayBrightness` then reads and sets.
    var displayForTesting: DisplayForTesting?
    /// Test-only: hears each move's comparison of the live session's ID with its two copies, in place of the stop
    /// (`moveCompleted`): the move, and what disagreed.
    var moveComparedForTesting: ((ArmedMove, [String]) -> Void)?
    /// Test-only: tells of the armed session each time the screens are told of it, once the change is made.
    let armedSessionToldForTesting = PassthroughSubject<ArmedSession, Never>()
    #endif

    /// Pure (unit-tested). The display never comes back from a watch below 0.4:
    /// the pre-arm level is sampled while the owner holds the phone, but auto-brightness
    /// in a dim room can leave it near the floor, and the disarm then drops the screen from the
    /// PIN pad's 0.6 to that. The crash-recovery restore has used this floor since 32; now every
    /// restore does. A saved level that is not finite, which only a damaged store has, restores the floor.
    nonisolated static func restoredBrightness(previous: CGFloat) -> CGFloat { previous.isFinite ? max(previous, 0.4) : 0.4 }

    /// The settings an armed session leaves for the next start: saved and read there alone.
    let saved = SavedSession()
    // Their names, by which the tests have always known them. The app itself goes through `saved`.
    static let armedMarkerKey = SavedSession.Mark.armed.rawValue
    static let armedSessionKey = SavedSession.Mark.session.rawValue
    static let armedBootTimeKey = SavedSession.Mark.startUp.rawValue
    static let armedBootStampAtKey = SavedSession.Mark.startUpRead.rawValue
    nonisolated static let armedLastRanKey = SavedSession.Mark.lastRan.rawValue
    static let armingInProgressKey = SavedSession.Mark.countdown.rawValue
    static let recoveryInProgressKey = SavedSession.Mark.reArming.rawValue
    static let pendingReArmKey = SavedSession.Mark.reArmOwed.rawValue
    static let backgroundLapseLoggedKey = SavedSession.Mark.leftScreen.rawValue

    /// Guided Access state as of the last disarm, so the next arm can say whether it changed
    /// while nobody was watching. Deliberately narrow: the app cannot observe
    /// GA changes while suspended at all — the notification only reaches a running process,
    /// and GA locks the device to a *single* app, so while Malinois is backgrounded any GA
    /// session belongs to something else. Comparing across a disarm is the one question the
    /// code can actually answer, and it is the one that means something: it only fires when
    /// the current state contradicts the owner's own last configuration.
    /// No longer kept: the state was sampled
    /// inside the disarm, before the owner's own exit from Guided Access, so the arming screen
    /// told the person who had ended it "you didn't leave it this way" after every normal
    /// cycle. A launch removes what a 1.3 (44) install left behind.
    private static let retiredGuidedAccessAtDisarmKey = "com.malinois.guidedAccess.atLastDisarm"
    /// Whether a test last found iCloud full, saved by 1.14 (ADR 0105's decision 5), retired by 1.15:
    /// each ARM tap checks iCloud itself. A launch removes what a 1.14 install left, without reading it.
    nonisolated static let retiredFullICloudRefusalKey = "com.malinois.testAlert.fullICloudRefusal"
    /// Home's notice that the automatic re-arm was skipped, saved until the next arm.
    nonisolated static let reArmSkippedNoticeKey = "com.malinois.recovery.reArmSkippedNotice"
    /// Home's line that an armed session was interrupted, saved until the owner's own ARM tap.
    nonisolated static let interruptedSessionNoticeKey = "com.malinois.recovery.interruptedSessionNotice"
    /// The ID of the record Home's line names, saved beside the line until the owner's own ARM tap.
    nonisolated static let interruptedSessionRecordKey = "com.malinois.recovery.interruptedSessionRecord"

    /// Installs synchronous one-way mirrors before settings resolution can write or upload a record.
    private func installCloudCoordinatorMirrors() {
        cloudCoordinator.host = self
        cloudCoordinator.onCloudResetNoticeChange = { [weak self] in self?.cloudResetNotice = $0 }
        cloudCoordinator.onCloudPushRefusedChange = { [weak self] in self?.cloudPushRefused = $0 }
        cloudCoordinator.onCloudPushRefusedForQuotaChange = { [weak self] in self?.cloudPushRefusedForQuota = $0 }
        cloudCoordinator.onFileRefusalsChange = { [weak self] in self?.fileRefusalsPending = $0 }
        // Since 1.15 no refusal outlasts a launch: each ARM tap checks iCloud itself.
        // What a 1.14 install saved goes, unread.
        UserDefaults.standard.removeObject(forKey: Self.retiredFullICloudRefusalKey)
        // It is the verified account's: iCloud naming another clears it, the first lookup after a launch included; a
        // lookup that fails, or iOS's notice alone, clears nothing.
        cloud.anotherAccountNamed = { [weak self] in self?.cloudCoordinator.forgetFullICloudRefusal() }
        cloudCoordinator.onCloudRestoreInProgressChange = { [weak self] in self?.cloudRestoreInProgress = $0 }
        cloudCoordinator.onCurrentLaunchPullChange = { [weak self] in self?.currentLaunchPull = $0 }
        cloudCoordinator.onLastCloudPullChange = { [weak self] in self?.lastCloudPull = $0 }
        cloudCoordinator.onPendingSweepActiveChange = { [weak self] in self?.pendingSweepActive = $0 }
        cloudCoordinator.onPendingSweepWaitingChange = { [weak self] in self?.pendingSweepWaiting = $0 }
    }

    /// Install weak synchronous will-set bridges before startup callbacks can begin an arming flow.
    private func installArmingFlowMirrors() {
        armingFlow.onGraceRemainingChange = { [weak self] in self?.graceRemaining = $0 }
        armingFlow.onCalibrationProgressChange = { [weak self] in self?.calibrationProgress = $0 }
    }

    // MARK: - Init

    /// Whether the device's protected data — the event log's class-B files among it — is
    /// readable and writable right now. Injected so a test can stage a locked launch;
    /// production reads UIKit. UIKit answers false while the app is
    /// still being built, even on an unlocked phone, so a false here only makes the
    /// launch recovery wait — for the unlock, or for the app becoming active.
    private let protectedDataAvailable: @MainActor () -> Bool

    /// iOS's thermal state: `ProcessInfo`'s, injected so a test does not read the
    /// host's (a hot Mac could flake the sentinel's tests).
    let thermalState: @MainActor () -> ProcessInfo.ThermalState   // internal for MonitoringEngine+Thermal.swift

    init(settings: AppSettings,
         eventStore: EventStore,
         cloud: CloudExfiltrator,
         camera: any EvidenceCamera,
         timing: EngineTiming = .production,
         protectedDataAvailable: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable },
         thermalState: @escaping @MainActor () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState }) {
        let connectivity = ConnectivityMonitor()
        self.connectivity = connectivity
        self.settings = settings
        self.eventStore = eventStore
        self.cloud = cloud
        self.camera = camera
        self.timing = timing
        self.protectedDataAvailable = protectedDataAvailable
        self.thermalState = thermalState
        let capturePipeline = EvidenceCapturePipeline(camera: camera, timing: timing)
        self.capturePipeline = capturePipeline
        self.disarmEntry = DisarmEntryCoordinator(timing: timing)
        let cloudCoordinator = MonitoringCloudCoordinator(
            settings: settings, eventStore: eventStore, cloud: cloud,
            timing: timing, connectivity: connectivity, thermalState: thermalState)
        self.cloudCoordinator = cloudCoordinator
        self.tripResponder = MonitoringTripResponder(
            settings: settings, eventStore: eventStore, camera: camera, capturePipeline: capturePipeline,
            cloudCoordinator: cloudCoordinator, connectivity: connectivity, timing: timing, thermalState: thermalState)
        self.armingFlow = MonitoringArmingFlow(settings: settings, eventStore: eventStore, camera: camera, timing: timing)
        self.eventCount = eventStore.events.count
        installCloudCoordinatorMirrors()
        tripResponder.host = self
        armingFlow.host = self
        installArmingFlowMirrors()
        // The backup-off rules come first: the settings' resolution below can write a record at once, a
        // reset's, and a record made while backup is off must be kept on this phone like any other.
        watchBackupSetting()
        seedCloudOwnershipIfReadable()
        capturePipeline.host = self
        camera.sessionAtReport = { [liveSession] in liveSession.name }
        camera.onSessionEvent = { [weak self] event in self?.handleCameraSessionEvent(event) }
        disarmEntry.host = self
        // Mirror the pad's open state into the @Published property the PIN pad view binds to,
        // so the extraction leaves the view untouched.
        disarmEntry.onActiveChange = { [weak self] active in self?.disarmEntryActive = active }
        siren.onPlayingElsewhere = { [weak self] output in self?.noteSirenPlayedElsewhere(output) }   // ADR 0062
        siren.isOver = { [weak self] in self?.endAnAlarmThatIsOver() ?? false }

        // The first-use protection baseline (kept if a valid one was saved, so a change left unreported across a
        // restart is still caught) and the device name, once the settings can be read (ADR 0055).
        runLaunchWorkWhenSettingsResolve()
        // Enables UIDevice.orientation (face-up/face-down), Auto's answer where the accelerometer gives none.
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        buildMonitors()
        phonePosition.onSettled = { [weak self] in self?.chooseAutosLensAgain() }
        observeGuidedAccess()
        observeBatteryState()
        observeRemotePush()
        eventStore.whenTheReadingHasSettled { [weak self] in   // at the unlock, if the log waits for it
            self?.noteOtherDevices()
            KeychainService.deleteAFinishedLockout()   // with the phone unlocked, as the PIN's items need it
        }
        connectivity.onChange = { [weak self] online in self?.handleConnectivityChange(online) }
        connectivity.onUnchangedFirstReport = { [weak self] online in
            if let self, online, self.isLive { self.tally.connectionSeen = true }   // a network, seen though it is no change
        }
        connectivity.start()
        // Lift the covert screen out of true black whenever the camera goes live, and drop
        // back when it stops (2.5.14 — the REC badge must be visible while recording).
        // `.receive(on:)` defers past the @Published willSet, so the property reads current.
        recordingIndicatorSub = camera.isRecordingActivePublisher
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshBrightness() }
        accountStateSub = cloud.$accountState
            .removeDuplicates()
            .dropFirst()   // the state as it is now
            .sink { [weak self] _ in self?.accountStateChanged() }
        eventStore.unsaved.onMissing = { [weak self] in
            if let self, let session = liveArmedSession { saved.file.entriesAreMissing(in: session) }
        }
        eventStore.unsaved.onNoneMissing = { [saved] in saved.file.nothingIsMissing() }
        handTheUploaderTheLog()
        watchSetAsideDeletesOwed()
        recoverInterruptedSessionIfNeeded()
        UserDefaults.standard.removeObject(forKey: Self.retiredGuidedAccessAtDisarmKey)
        scheduleTheStartsStep()
    }

    /// The start's own step (`doTheStartsStep`) in the next turn of the main loop, not inside the building: the evidence signer and the
    /// check of downloads are joined to the engine only once it is built. Not tied to a screen either: a push can start Malinois with
    /// none, and what waits is sent and iCloud read then too.
    private func scheduleTheStartsStep() {
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated { self?.doTheStartsStep() }
        }
    }

    /// What a start does with what an earlier run of Malinois left, in four parts. `appIsActive`:
    /// the app has just become active, which settles the lock question: an app on screen means an unlocked phone.
    ///
    /// What waits for iCloud is sent by the start's own step (`doTheStartsStep`), not from here.
    private func recoverInterruptedSessionIfNeeded(appIsActive: Bool = false) {
        // 1. May it act? Once, after the unlock or on screen, whichever comes first; before that, nothing is read or taken away.
        // It has to know what the log says of the session, and what the file of the live session and the settings say (ADR 0139, ADR 0141): it waits
        // for each. Acting before the log could be read, it kept the stop in a setting meanwhile, which a second power cut takes back.
        guard !startHasLooked else { return }
        if appIsActive { hasBeenOnScreen = true }
        // A push can launch the app while the device is locked. Consuming
        // the marker and boot stamp now, the record below goes into a store that cannot
        // persist until the unlock — and if iOS ended the process first, the interruption was
        // gone for good (the owed re-arm survived; the evidence did not). Wait for the unlock,
        // everything untouched, and run once then. The re-arm defers to the foreground anyway.
        // This runs inside `MalinoisApp.init`, where UIKit answers "locked" even on an
        // unlocked phone, and an unlocked phone sends no unlock notice — 1.3.2 waited until the
        // next lock and unlock. So the wait also ends when the app becomes active.
        guard hasBeenOnScreen || protectedDataAvailable() else { return observeProtectedDataForRecovery() }
        guard whatCanBeReadNow() else { return }
        startHasLooked = true
        stopObservingProtectedData()

        // 2. What was left, and what is to be done with it: a table, decided before anything is written but the stops that earlier starts had found and
        // could not save, which come first.
        saved.file.finishTheArm()   // which an earlier run may have been stopped in
        for stop in saved.stopsToRecord { writeTheStop(stop, waited: true) }
        let files = saved.file.whatIsLeft(protectedDataAvailable: { true })   // the live one went just now, if its session's stop was saved already
        let startUp = BootStamp.current()
        let found = saved.whatWasLeft(file: files.live, renamed: files.disarmed, startUp: startUp, on: DeviceIdentity.current(), log: askedOfTheLog)
        var outcome = found.outcome
        // After a loss of the settings nobody knows what the phone would be armed with: the stop is told, and the owner arms (ADR 0141).
        if settings.wereLost { outcome.reArmOwed = false }

        // 3. The record, then what is owed, then the marks go, and the file last, so that another stop in between cannot erase what is not written yet.
        if let brightness = found.armed ?? found.disarmed {
            // Covert mode may have stranded the SYSTEM brightness near 0 with no chance to reset it.
            displayBrightness = Self.restoredBrightness(previous: CGFloat(brightness))
        }
        if found.armed != nil {
            recoveredInterruptedSession = true
            UserDefaults.standard.set(true, forKey: Self.interruptedSessionNoticeKey)   // until the owner's own ARM tap
        }
        switch outcome.record {
        case .stop: recordTheStop(found, startUp: startUp)
        case .reArmStopped: logInterruptedSession(cause: found.cause)
        case .armingInterrupted: armingFlow.recordUnfinishedCountdown()
        case nil: if found.armed != nil { nameTheDeparture(of: found.session) }
        }
        if let left = found.timeOffScreen { summarizeTheTimeOffScreen(of: left) }
        if outcome.reArmOwed, !found.reArmOwed { saved.reArmIsOwed() }
        if found.settingsAreOfTheDisarmed, found.armed == nil {   // what its disarm was cut off in, or a power cut brought back
            saved.ended(withThePIN: true)
            saved.backOnScreen()   // which would stand for a stop of the next re-arm
        }
        // Where a departure's record stands for the stop, no entry of the stop would tell the next start that this file has been read.
        if outcome.record == nil, files.live != .nothing { saved.fileIsRead(files.live.session?.id) }
        saved.startHasRead(outcome)
        if outcome.record != nil, files.live != .nothing { saved.fileIsRead(files.live.session?.id) }
        sayThatEntriesMayBeMissing(files)   // after the stops, one of which may have been such an entry

        // 4. The attempt. Re-arm re-enters the arming flow with a *visible*, cancellable grace countdown —
        // the owner's cancel window. `init` also runs on a background (push)
        // launch where nobody's watching, so it waits for the first foreground there. While Malinois is still being built
        // it is refused, whatever iOS says of the lock, and the start's own step tries it a moment later
        // (`startStepHasRun`). It stays owed throughout, so a terminate before any of those loses nothing.
        if outcome.reArmOwed { tryTheOwedReArm() }
    }

    /// The armed app was ended without a disarm (force-quit, Voice Control "Close application", a crash, a restart): the kill itself
    /// leaves no capture, so the log says it. Its push to the owner's other devices, and the retry of anything else pending, is the
    /// start's own step's (`doTheStartsStep`). Written whether or not the re-arm is later declined.
    ///
    /// Dated from when monitoring last ran to the start-up after a restart, otherwise to now (ADR 0100), with the armed session's newest record in the log,
    /// which has been read by then.
    private func recordTheStop(_ found: SavedSession.Found, startUp: BootStamp?) {
        writeTheStop(SavedSession.WaitingStop(id: UUID(), session: found.session, cause: found.cause, lastRan: found.lastRan,
                                              startedUp: startUp.map { Date(timeIntervalSince1970: $0.bootTime) }, foundAt: Date(),
                                              hadLeftTheScreen: found.leftScreen ? true : nil), waited: false)
    }

    /// `waited`: an earlier start had found it and could not save it. One that can't be saved now either, on a full iPhone, waits for the next start in the
    /// settings, and for this one's next save of the log. Its file stays until then, and counts no more while the settings have it.
    private func writeTheStop(_ stop: SavedSession.WaitingStop, waited: Bool) {
        var waits = waited
        if !waited || !eventStore.events.contains(where: { $0.id == stop.id && !$0.isMirrored }) {   // else written by a start before this one
            // Monitoring ended at a departure, whatever the session was still to write: a photo's end, or a lost network's entry.
            let departure = stop.hadLeftTheScreen == true ? newestInterruption(of: stop.session)?.startDate : nil
            let times = Self.stopRecordTimes(cause: stop.cause, lastRan: departure ?? stop.lastRan,
                                             sessionsNewest: departure ?? armedSessionsNewestRecord(stop.session),
                                             startedUp: stop.startedUp, now: stop.foundAt)
            let record = logInterruptedSession(id: stop.id, cause: stop.cause, ended: stop.session, times: times)
            if !waited, eventStore.journalDegraded {   // of this entry's own line
                saved.stopWaits(stop)
                waits = true
            }
            noteInterruptionRecord(record.id)   // the record Home's line names
        }
        guard waits else { return }
        eventStore.whenOnDisk(stop.id) { [weak self] in
            self?.saved.stopIsRecorded(stop.id)
            self?.saved.fileIsRead(UUID(uuidString: stop.session))
        }
    }

    /// The lapse logged as the armed session went to the background is this interruption's record: Home's line
    /// names it while the log has it.
    private func nameTheDeparture(of session: String) {
        guard session != Event.noArmedSession else { return }
        noteInterruptionRecord(newestInterruption(of: session)?.id)
    }

    /// What the log says of an armed session. A copy from iCloud says nothing: it came back from another time.
    private var askedOfTheLog: SavedSession.AskedOfTheLog {
        let own = eventStore.events.filter { !$0.isMirrored }
        // The entry on missing records names the session whose "disarmed" was among them (`sayThatEntriesMayBeMissing`).
        let ends = [StatusKind.Fixed.disarmed.rawValue, StatusKind.Fixed.eventsNotSaved.rawValue]
        func isAnArm(_ entry: Event) -> Bool { entry.stateChange == StatusKind.Fixed.armed.rawValue }
        func isAReturn(_ entry: Event) -> Bool { entry.stateChange.flatMap(Event.resumedSeconds) != nil }
        return .init(isDisarmed: { session in own.contains { $0.armedSession == session && $0.stateChange.map(ends.contains) == true } },
                     hasItsStop: { session in own.contains { RecordRules.isAStop($0) && $0.armedSession == session } },
                     begunAfterItsEnd: { session in
            // By their places and by their times: a line that was written late, on a full iPhone, can stand above what came after it, and a clock can be set back.
            // It is the newest by its place. No older one answers where its time doesn't fit, or where a newer entry names another session, whose "armed" is missing.
            let its = own.filter { $0.armedSession == session }, later = own.prefix { $0.id != its.first?.id }
            guard its.contains(where: RecordRules.isAStop) || its.first(where: { $0.interrupted == true || isAReturn($0) })?.interrupted == true,
                  let last = its.first, let armed = its.last(where: isAnArm), let next = later.first(where: isAnArm),
                  next.startDate >= max(last.startDate, armed.startDate),
                  later.first(where: { ![nil, Event.noArmedSession].contains($0.armedSession) })?.armedSession == next.armedSession else { return nil }
            return next.armedSession
        })
    }

    /// Records of an earlier run that could not be saved: one entry says so where the log lacks one (ADR 0140), under a number of its session's own where the armed
    /// session's file says it by its name, so that a second power cut brings no second entry. Where that session was disarmed, the entry names it: the file
    /// goes with the entry, and the entry has to say in its place that the session was disarmed, since the settings in which it is live can come back. A
    /// session that was stopped is not named. The file of either goes once the entry is on the storage.
    private func sayThatEntriesMayBeMissing(_ files: LiveSessionFile.Left) {
        // This iPhone's own alone: a copy that iCloud brought back ends no doubt, and Home leaves copies out too.
        let unsaved = eventStore.unsaved, held = Set(eventStore.events.lazy.filter { !$0.isMirrored }.map(\.id)), disarmed = files.disarmed.session?.id.uuidString
        let number = (files.lacksEntries ? files.live : files.disarmed).session?.entryOnMissing
        guard let entry = unsaved.entryOwed(held: held, renamed: files.lacksEntries || files.disarmed != .nothing, isRead: { eventStore.hasBeenSeen($0) },
                                            under: number) else { return }
        if !held.contains(entry) { logStateChange(.fixed(.eventsNotSaved), id: entry, armedSession: disarmed) }
        let isSaid: @MainActor () -> Void = { [weak self] in
            unsaved.isSaid()
            guard files.lacksEntries, let self else { return }
            saved.file.entriesAreSaid(of: files.live.session?.id)
            saved.fileIsRead(files.live.session?.id)
        }
        // Its own line is enough. Waiting for the log's save, what is lost meanwhile would count as said too.
        if held.contains(entry) || !eventStore.journalDegraded { isSaid() } else { eventStore.whenOnDisk(entry, isSaid) }
    }

    /// The newest interruption the log has of `session`: while Malinois is off the screen, its departure's record.
    private func newestInterruption(of session: String) -> Event? {
        guard session != Event.noArmedSession else { return nil }
        return eventStore.events.first { $0.interrupted == true && $0.armedSession == session }
    }

    /// The start's own step, once: a moment after the building (`scheduleTheStartsStep`), or as Malinois comes on screen, should that be
    /// first (`handleScenePhase`). In this order: look whether iCloud still has this phone's records, before what is sent now is among them; listen for what the event log's
    /// limit removes, the trims made while the log was read at this start included, which the store kept; try the automatic re-arm that is
    /// owed; ask for what waits for iCloud to be sent, a record of a stop written in the building among it; and then read iCloud, which also
    /// finishes a restore owed since the install and looks for the records once more. The read follows the sending
    /// unless another one was under way already, whose end it doesn't wait for. Nothing else begins the
    /// listening, or that whole read. With no screen, as after a push, the re-arm goes on waiting for one: a countdown nobody can see or
    /// cancel must not start unwatched. The rest runs either way.
    func doTheStartsStep() {   // internal for MonitoringEngine+Screen.swift
        #if DEBUG
        guard !startStepIsHeldForTesting else { return }
        #endif
        guard !startStepHasRun else { return }
        startStepHasRun = true   // first: the re-arm below waits for it
        writeTheEntryOfACleanUpCutOff()   // before what waits is sent
        Task { await checkCloudCopies() }   // so it picks what to look for before then as well; nothing waits for its answer
        watchCountEvictions()
        tryTheOwedReArm()
        Task {
            await retryPendingSync()
            await restoreFromCloudAtLaunch()   // The log fills without a visit to it
        }
    }

    #if DEBUG
    /// Test-only: while true, an engine that is built holds its start's own step, on screen too, until the test lets it go.
    static var holdsTheStartsStepForTesting = false
    private var startStepIsHeldForTesting = MonitoringEngine.holdsTheStartsStepForTesting
    /// Test-only: the step that was held, now.
    func letTheStartsStepGoForTesting() {
        startStepIsHeldForTesting = false
        doTheStartsStep()
    }
    #endif

    // The launch pull's pure rules (`launchSyncLimit`, `launchPullKind`) are in
    // MonitoringCloudCoordinator+LaunchPull.swift; the compatibility facade forwards existing calls.

    // MARK: - Recovery re-arm, going to the background, the interruption records

    /// Whether the start's own step has begun (`doTheStartsStep`), which is never while Malinois is still being built: no
    /// automatic re-arm begins before it. A countdown begun in the building would run before the evidence signer and the check of
    /// downloads are joined to the engine, and before any screen could show it. iOS calls the phone locked then (ADR 0016), which holds
    /// the re-arm back as well, but that is iOS's answer and not a rule of ours.
    private(set) var startStepHasRun = false

    #if DEBUG
    /// Observes an existing recovery marker immediately after its real removal, without adding a scheduling hop.
    var recoveryMarkerRetiredForTesting: ((String) -> Void)? {
        get { saved.retiredForTesting }
        set { saved.retiredForTesting = newValue }
    }
    #endif

    /// Tries the automatic re-arm that is still owed, at each signal that can end a wait of its: the start's own step, Malinois on screen,
    /// the settings' load, the PIN that can be read at last, the end of a PIN recovery. Only on a disarmed phone, with Malinois on screen,
    /// where its countdown can be seen and cancelled; never before the start's own step (`startStepHasRun`); and never before the start's
    /// own look, which does too: that would read this countdown's mark as a stopped one's and record a false interruption. `onScreen`: a
    /// scene that has just become active is. Nor with settings that nobody chose, after iOS has lost the owner's (ADR 0141).
    func tryTheOwedReArm(onScreen: Bool? = nil) {
        guard !isUnderWay, startStepHasRun, !launchRecoveryWaiting, !settings.wereLost, saved.owesAReArm,
              onScreen ?? isOnScreen else { return }
        performRecoveryReArm()
    }

    /// Executes an owed crash-recovery re-arm, applying the crash-loop guard. Retires the owed
    /// flag after installing recovery-in-progress, or recording the declined crash-loop attempt.
    /// Times actual *attempts* (not mere detections), so a re-arm that was only deferred
    /// never counts toward the loop. Called from the foreground: directly on a foreground
    /// launch, from the start's own step (`doTheStartsStep`), or
    /// from `handleScenePhase` when a deferred re-arm comes due.
    func performRecoveryReArm() {   // internal for MonitoringEngine+Reinstall.swift
        // No watch behind the PIN-recovery screen: a backup restored onto another iPhone
        // carries the owed re-arm but not the PIN, and a watch nobody can stop must not start. The flag stays owed,
        // and the recovery's end runs it (`noteRecoveryFinished`).
        guard !pinRecoveryPending else {
            Log.engine.info("Recovery re-arm deferred until the PIN recovery completes")
            return
        }
        // Not on the defaults a launch before the first unlock holds: the countdown's length, the
        // tripwires and the response are the owner's settings, which load at the unlock. The flag stays owed, and their
        // load runs it.
        guard !settings.awaitingUnlock else {
            Log.engine.info("Recovery re-arm deferred until the settings load")
            settings.whenResolved { [weak self] _ in self?.tryTheOwedReArm() }
            return
        }
        // Asked before the try is noted and the owed mark is used up: a phone already arming or armed keeps it owed.
        guard armedSession.refusalToBegin == nil else { return }
        // Re-protect automatically, but if two re-arm attempts land within the window
        // the armed state itself is crashing the app — stop, so we don't loop; better to
        // stay put (the interruption was logged) so the owner can intervene.
        let now = Date().timeIntervalSince1970
        let window = Self.crashLoopWindow(armingDelay: settings.gracePeriodSeconds)
        guard !Self.isCrashLoop(lastAttempt: saved.reArmTried(at: now), now: now, window: window) else {
            reArmSkipped = true   // Home says so
            // Saved until the next arm, before the owed re-arm's marker retires.
            UserDefaults.standard.set(true, forKey: Self.reArmSkippedNoticeKey)
            logStateChange(.fixed(.reArmSkipped))   // and the Event Log, quietly
            saved.reArmDeclined()
            return
        }
        saved.reArmBegan(startUp: BootStamp.current())
        reArmAfterRecovery()
    }

    /// Pure (unit-tested): two re-arm attempts inside the window mean arming is crash-looping.
    /// A clock set back between attempts makes the delta negative — not "less than 90 seconds
    /// later" but an unknowable gap; it reads as no loop, so a legitimate recovery is never
    /// refused for an epoch that ran backwards.
    nonisolated static func isCrashLoop(lastAttempt: TimeInterval, now: TimeInterval,
                                        window: TimeInterval = 90) -> Bool {
        let delta = now - lastAttempt
        return lastAttempt > 0 && delta >= 0 && delta < window
    }

    /// Pure: how soon after the last try another is a loop: within 90 seconds of its re-arming, whose arming delay comes before that. A
    /// try is noted as it begins, so with a delay of 90 seconds or more none was ever within 90.
    nonisolated static func crashLoopWindow(armingDelay: Int) -> TimeInterval { 90 + TimeInterval(max(0, armingDelay)) }

    /// When a live watch was last sent to the background, on the clock no setting moves (`lapseNow`): its return
    /// records how long nothing was watched. In memory only: a process killed meanwhile never
    /// resumes, and its relaunch records the interruption instead.
    var backgroundLapseStartedAt: ContinuousClock.Instant?

    /// An active session — arming, calibrating or armed — has been sent to the background,
    /// so protection has stopped, or never finished starting.
    ///
    /// iOS gives no way to keep watching: the camera cannot run in the background, and the only
    /// background mode this app declares is `remote-notification`, so the process is suspended
    /// shortly after. Under Guided Access — the configuration Malinois is designed to run in —
    /// it takes a lock, a call or Siri. Without it, a swipe does it, and until now it produced
    /// **nothing**: a stretch with no protection and no entry in the log saying so, which is exactly
    /// the silence this app exists to replace. Someone swiping the app away to handle a device
    /// unobserved is not a hypothetical attacker; it is the obvious move.
    func handleEnteredBackground() {
        guard countdownHasBegun else { return }
        Log.engine.warning("Armed session sent to the background; monitoring has stopped")
        screenUncovered(toTheBackground: true)   // before the lapse, so the log reads in order
        // Before the sensors are live (the countdown, or calibration before its card) the lapse is the countdown's;
        // under the card they are, and it is one while armed.
        if !isLive {
            // It waits there: nothing goes live off the screen. Recorded within a cap of five, counted across countdowns.
            if armingFlow.leaveTheScreen() { recordCountdownLapse() }
        } else if backgroundLapseStartedAt == nil {
            // A lapse counts, and for the first five is recorded, only when one opens.
            aTimeOffScreenBegins()
            let kept = ResponseTable.kept(.malinoisLeavesTheScreen(departures: tally.lapses), situation())
            if kept.record == .aDeparture {
                logInterruptedSession(cause: Self.backgroundInterruptionCause(guidedAccessOn: guidedAccessEnabled,
                                                                              duringCountdown: false))
                markTheDepartureRecorded()
            }
            if kept.entry == .laterDeparturesHaveNoRecord { logStateChange(.fixed(.lapsesCapped)) }
            tripResponder.sendFloodAtDeparture()   // after the departure's own alert
        }
        noteOutagesAppLeft()   // open outages stop running while away
    }

    /// Pure (unit-tested): what sent an active session to the
    /// background. During the countdown the watch is not live yet, and the lapse is named for
    /// the countdown. Under Guided
    /// Access the lock button is the usual way to background a live watch, not the only one (a call or
    /// Siri can), so that lapse is named a lock, with that hedge; without it a swipe-away is as
    /// likely, and the generic cause stands.
    nonisolated static func backgroundInterruptionCause(guidedAccessOn: Bool, duringCountdown: Bool) -> InterruptionCause {
        if duringCountdown { return .backgroundedDuringCountdown }
        return guidedAccessOn ? .locked : .backgrounded
    }

    /// Logs the interruption record. `cause` is what could be told about the ending — a
    /// restart, an app kill, a backgrounding; nil keeps the bare record. `times`: a later launch's
    /// record of a stop runs from when monitoring last ran (ADR 0100's decision 5) and is placed in the log at that
    /// time; nil for a record written as it happens, start and end now.
    @discardableResult
    func logInterruptedSession(id: UUID = UUID(), cause: InterruptionCause?, ended session: String? = nil,
                               times: (start: Date, end: Date)? = nil) -> Event {
        let now = Date()
        let times = times ?? (now, now)
        var event = Event(id: id, startDate: times.start, endDate: times.end,
                          triggeredSensors: [], cloudSyncState: .pending, interrupted: true,
                          interruptionCause: cause?.rawValue)
        event.armedSession = session   // the next launch's record names the session it ended (ADR 0095)
        cloud.enrollment.registerLocalEvent(event)
        let stored = eventStore.add(event, placedByItsTime: Event.isStopRecordWithItsTimes(event))   // as the merge places it (ADR 0100)
        eventCount = eventStore.events.count
        pushFactIfCloud(event)   // cross-device alert
        return stored
    }

    /// Logs an explicit "armed" / "disarmed" record so the timeline of when protection was
    /// on or off is auditable — the point being the disarm case: an attacker who knows the
    /// PIN can turn monitoring off, but the event log has no delete affordance, so the "disarmed"
    /// entry stands as proof of exactly when it happened (rather than the owner having to infer it
    /// from a re-armed session's start time). A set-aside log's Delete (1.12), which removes
    /// records and photos from the phone behind the PIN, writes an entry here itself
    /// (`deleteSetAsideLog`). Pushed to the cloud as a silent audit record;
    /// a disarm additionally writes the disarm signal that fires the
    /// correctly-worded push on the owner's other devices — never through the
    /// tamper subscription, whose static body would be wrong and noisy for a routine arm.
    ///
    /// Every status entry of this iPhone's is written here, each of a kind of the one list (`StatusKind`), which has words, a symbol and a place
    /// on Home for every one (ADR 0132). The log, iCloud and the signatures have the kind's text. A kind that stays on this iPhone stays, unless
    /// the caller decides otherwise (`staysOnThisPhone`); an entry written again keeps the decision of its first writing. `filling` puts the facts on it
    /// that it has beyond its kind.
    @discardableResult
    func logStateChange(_ kind: StatusKind, id: UUID = UUID(), at: Date? = nil,
                        armedSession: String? = nil, staysOnThisPhone: Bool? = nil,
                        writtenAgain: WrittenAgain? = nil, filling: (inout Event) -> Void = { _ in }) -> Event {
        Self.checkThatItReadsBack(kind)
        let staysOnThisPhone = staysOnThisPhone ?? (kind.line.marks.contains(.staysOnThisPhone) ? true : nil)
        // `.pending` rather than `.localOnly`: these now DO leave the device,
        // via the silent `TamperEventState` type. `exfiltrate` resolves the state, and
        // marks it `.localOnly` where the entry stays on this iPhone, so the badge stays honest.
        // `id` is the caller's when the record must be found again: a reset's. `at` is the caller's
        // when the record's time is not the time of writing: the signer's line, at its absence statement's.
        let time = at ?? Date()
        var event = Event(id: id, startDate: time, endDate: time,
                          triggeredSensors: [], cloudSyncState: .pending, stateChange: kind.text)
        // The store names the session live now; a writer that writes later than what it records states it, and an entry
        // under a time of its own is not of this moment: none (ADR 0095's decision 3), unless its writer states the session.
        event.armedSession = armedSession ?? (at != nil ? Event.noArmedSession : nil)
        // The facts of its own, before anything else has it, so its first signed revision has them.
        filling(&event)
        // A first writing is registered by the backup rule, or by the decision given; one written again under its first
        // ID only to the account its first writing was tied to, or to none (ADR 0098).
        if let writtenAgain { cloud.enrollment.registerWrittenAgain(id, to: writtenAgain.account) }
        else { cloud.enrollment.registerLocalEvent(event, staysOnThisPhone: staysOnThisPhone) }
        // The store's copy, its mark included, is what goes up: once the limit has taken the row, the copy itself still
        // says it stays. The signer's line goes by its time (the clock).
        let record = eventStore.add(event, placedByItsTime: at != nil && armedSession == nil,   // one with its session goes first
                                    staysOnThisPhone: writtenAgain.map(\.marked) ?? staysOnThisPhone)
        eventCount = eventStore.events.count
        let hold = BackgroundAssertion.begin("malinois-state-task")   // before the task
        beginBindingUse(record.id)   // until the upload ends: its pin starts only in the task
        Task {
            defer { hold.end(); endBindingUse(record.id) }
            await exfiltrate(record, as: .ofAStatusEntry)
        }
        return record
    }

    /// The evidence signer's line: a status record written as `logStateChange` writes one, under the ID the
    /// signer made from its statement and at the time it gives, its statement's, so a line written again is the line as
    /// signed, unless this phone's own log has that ID already; an iCloud copy under it gives way
    /// to it (`EventStore.add`). `firstWriting`: the signer made the line in this run, so this is
    /// its first writing, which goes by the backup rule as every record written once does. Otherwise the line is owed
    /// from an earlier launch and is written again: it goes only where its first writing went (ADR 0098), to the account
    /// its binding names, or, the binding gone, the account its copy came from, and is held where nothing names one; a
    /// caller that does not say is taken as writing it again. Answers whether it was written: a line written again waits
    /// while the enrollment file is sealed, so the signer tries again.
    @discardableResult
    func logSignerLine(_ kind: StatusKind, id: UUID, at: Date, firstWriting: Bool = false) -> Bool {
        guard !eventStore.events.contains(where: { $0.id == id && !$0.isMirrored }) else { return true }
        guard !firstWriting else {
            logStateChange(kind, id: id, at: at)   // written once: by the backup rule
            return true
        }
        return logWrittenAgain(kind, id: id, at: at, noteSays: nil)
    }

    // MARK: - Thermal sentinel: the records and the listener are in
    // MonitoringEngine+Thermal.swift; the listener itself stays here.

    var thermalObserver: NSObjectProtocol?
    /// Times each watch against a clock no setting can move (MonitoringEngine+ClockWatch.swift).
    let clockWatch = ClockWatch()
    /// Motion's and Vision's outages in the live armed session.
    var outages = TripwireOutages()
    /// Whether Vision was to watch when this arm's countdown began, or by the arm's own entry: on, its camera allowed and to be kept ready. A camera that Battery mode
    /// turns off after that, or that iOS takes, is Vision's outage though Vision never ran, from go-live to its first picture, after which
    /// that it ran says the same (`VisionWatch.hasCompared`).
    var visionToWatchAtTheCountdown = false
    /// Another screen over Malinois, and how many the armed session has had (MonitoringEngine+CoveredScreen.swift).
    var coveredScreen = CoveredScreen()
    /// Whether Malinois is in front, by iOS's last notice; nil where none has come yet, as in the first instant after a start (`isInFront`).
    var sceneIsActive: Bool?
    /// Whether iOS said that AssistiveTouch was off: at the ARM tap, at Start countdown, as the sensors began to run, or at its own
    /// notice since the last of them. iOS says so only under Guided Access.
    var assistiveTouchWasOff = false
    /// The entries owed at go-live for VoiceOver and AssistiveTouch switched on since the ARM tap.
    var assistiveEntriesOwed: Set<String> = []
    /// The observers of the volume, output, battery, VoiceOver and AssistiveTouch entries.
    var armedEntriesObservers: [NSObjectProtocol] = []
    /// The photos and clips an armed session may store for iCloud before Malinois uploads no more of them (ADR 0114): 1 GB,
    /// or a test's own.
    var uploadAllowanceBytes: Int64 = 1_000_000_000
    /// The bytes of the photos and clips stored for iCloud, by the armed session their records name (ADR 0114). In memory:
    /// a relaunch ends the armed session, and its re-arm starts a session of its own.
    var storedForUpload: [String: Int64] = [:]
    /// The armed sessions whose allowance entry was written (ADR 0114).
    var allowanceEntriesWritten: Set<String> = []
    /// The armed session whose entry of its own removed records is written and not yet saved (ADR 0114).
    var sessionRemovalEntryUnsaved: String?

    /// Home's notice of a skipped re-arm, saved until the next arm, shown by a
    /// later launch once the settings have loaded, as the skip itself waits for them. Only a stored true shows it:
    /// a text or a number put under the key by hand does not.
    func showSavedReArmSkippedNotice() {
        guard let saved = UserDefaults.standard.object(forKey: Self.reArmSkippedNoticeKey) as? NSNumber,
              CFGetTypeID(saved) == CFBooleanGetTypeID(), saved.boolValue else { return }
        reArmSkipped = true
    }

    /// Home's line that an armed session was interrupted, saved until the owner's own ARM tap,
    /// shown by a later launch once the settings have loaded, as the skipped re-arm's is. Only a stored true shows it: a
    /// text or a number put under the key by hand does not.
    func showSavedInterruptedSessionNotice() {
        guard let saved = UserDefaults.standard.object(forKey: Self.interruptedSessionNoticeKey) as? NSNumber,
              CFGetTypeID(saved) == CFBooleanGetTypeID(), saved.boolValue else { return }
        recoveredInterruptedSession = true
        // With the record it names, if one was noted.
        interruptedSessionRecord = UserDefaults.standard.string(forKey: Self.interruptedSessionRecordKey).flatMap(UUID.init(uuidString:))
    }

    /// The record Home's line names: the recovery's own, or the lapse that already said so; saved beside the line until
    /// the owner's own ARM tap. None found: none named, and Home's line leaves out its last sentence.
    private func noteInterruptionRecord(_ id: UUID?) {
        interruptedSessionRecord = id
        if let id { UserDefaults.standard.set(id.uuidString, forKey: Self.interruptedSessionRecordKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.interruptedSessionRecordKey) }
    }

    /// Re-enter the arming flow after a recovered interruption, skipping the Guided
    /// Access coaching (it was presumably already set up) so the device re-protects on
    /// its own. The grace countdown still runs, so the owner can cancel if present.
    private func reArmAfterRecovery() {
        beginArming(origin: .automaticReArm)   // checks no iCloud
        refreshGuidedAccess()
        // Bypasses the "Require Guided Access" gate on purpose: a crash may well have ended
        // Guided Access, and refusing to re-arm would leave the device unprotected.
        beginGraceCountdown()
    }

    private func buildMonitors() {
        let motion = makeMotionMonitor()   // stall reports wired
        let power = PowerMonitor()
        let audio = makeAudioMonitor()   // health reports wired
        let vision = VisionMonitor()
        monitors = [
            .motion: motion, .power: power, .audio: audio, .vision: vision
        ]
        // Frames from the camera's video tap feed the vision tripwire.
        // With each frame, the still of Vision's reference when it asked for one; and its asking goes to the camera
        // (ADR 0081).
        // Each counts as one that came, before Vision's own rules leave it out (`handleVisionPicture`).
        camera.onVisionFrame = { [weak self, weak vision] frame, still in
            self?.handleVisionPicture(takenAt: frame.takenAt)
            vision?.ingest(frame, still: still)
        }
        vision.onReferenceStillWanted = { [camera] number in camera.requestVisionStill(generation: number) }
        vision.onEvaluatedFrame = { [weak self] takenAt in self?.handleVisionFrameEvaluated(takenAt: takenAt) }
        for (_, m) in monitors {
            m.onTrip = { [weak self] type in self?.handleTrip(type) }
        }
    }

    #if DEBUG

    /// Test-only: the clock a lapse is timed on, in place of `ContinuousClock`.
    var lapseClockForTesting: (() -> ContinuousClock.Instant)?
    /// Test-only: each record the engine's upload is handed (`exfiltrate`), seen as the
    /// upload receives it, a status entry's writer's among them.
    var statusUploadForTesting: ((Event) -> Void)?
    /// Test-only: the alert-subscription refreshes a reconnect has asked for, counted as it
    /// asks, so a test sees that none was without waiting for a task that would come later.
    var alertRefreshesAskedForTesting = 0

    #endif

    /// A CloudKit push means another of the owner's devices just recorded a tamper. Pull the
    /// evidence down and keep a copy here — the point being that the copy then
    /// lives somewhere the attacker holding the *other* device cannot reach.
    ///
    /// Posted by the AppDelegate rather than called directly: UIKit constructs that object
    /// and it has no handle on the engine, so a notification keeps the boundary intact. The
    /// subscription sets `shouldSendContentAvailable`, so this can run with the app in the
    /// background — which is exactly when it matters most and is least visible.
    private func observeRemotePush() {
        RemotePushCoordinator.shared.onPush = { [weak self] in
            await self?.handleRemotePush() ?? .noData
        }
        RemotePushCoordinator.shared.onRegistrationAnswer = { [weak self] in
            guard let self, notificationsRead else { return }   // read with the rest otherwise
            notificationFacts.registrationFailed = RemotePushCoordinator.shared.registrationFailed
        }
        // A tapped tamper alert routes to the Event Log. The flag
        // is consumed by Home when it can actually present the PIN gate — a tap while armed
        // waits for the disarm, and a cold-launch tap survives until Home first appears.
        RemotePushCoordinator.shared.onOpenEventLog = { [weak self] in
            guard let self else { return }
            eventLogAskedForWhileArmed = isUnderWay
            eventLogOpenRequests += 1
        }
    }

    /// A tapped cross-device alert asked for the Event Log. Home consumes this (and shows
    /// its PIN gate); published so it survives launch/arming states until Home is visible. Counted, so that a second tap
    /// while the first waits is a change Home sees.
    @Published private(set) var eventLogOpenRequests = 0
    var eventLogOpenRequested: Bool { eventLogOpenRequests > 0 }
    /// The last one came while Malinois was armed, and waits for the disarm; not one whose arming was cancelled, which takes no PIN (`disarm`).
    private(set) var eventLogAskedForWhileArmed = false
    func consumeEventLogOpenRequest() { eventLogOpenRequests = 0 }

    /// Whether the start has looked at what an earlier run left, once in a run. Until then nothing arms, cancels or clears: it would take away, or write
    /// over, what this start has still to tell of (ADR 0139). Only an instant, as a rule: what the look waits for comes with the unlock, or with Malinois on
    /// the screen.
    private(set) var startHasLooked = false
    var launchRecoveryWaiting: Bool { !startHasLooked }   // internal for +Reinstall.swift
    /// Malinois has been on the screen in this run, so the iPhone was unlocked.
    private var hasBeenOnScreen = false
    /// The observers behind the locked-launch deferral above: the unlock and the app becoming active, whichever lets the look be taken.
    private var protectedDataRecoveryObserver: NSObjectProtocol?
    private var activeRecoveryObserver: NSObjectProtocol?
    /// The settings or the log's reading have been asked to say when they are there.
    private var looksWhenItCan = false

    /// Whether nothing that the look asks for has to be waited for. Otherwise the look comes by itself once it can.
    private func whatCanBeReadNow() -> Bool {
        let files = saved.file.whatIsLeft(protectedDataAvailable: protectedDataAvailable)
        if !settings.awaitingUnlock, !eventStore.isWaitingForUnlock, !files.isNotYet { return true }
        observeProtectedDataForRecovery()
        guard !looksWhenItCan, settings.awaitingUnlock || eventStore.isWaitingForUnlock else { return false }
        looksWhenItCan = true
        let again: @MainActor () -> Void = { [weak self] in
            self?.looksWhenItCan = false
            self?.runDeferredRecovery(appIsActive: false)
        }
        if settings.awaitingUnlock { settings.whenResolved { _ in again() } } else { eventStore.whenTheReadingHasSettled(again) }
        return false
    }

    private func observeProtectedDataForRecovery() {
        guard protectedDataRecoveryObserver == nil else { return }
        let center = NotificationCenter.default
        protectedDataRecoveryObserver = center.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.runDeferredRecovery(appIsActive: false) }
            }
        activeRecoveryObserver = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.runDeferredRecovery(appIsActive: true) }
            }
    }

    private func stopObservingProtectedData() {
        for observer in [protectedDataRecoveryObserver, activeRecoveryObserver] { observer.map(NotificationCenter.default.removeObserver) }
        protectedDataRecoveryObserver = nil
        activeRecoveryObserver = nil
    }

    /// Takes the start's look if it is still owed and can be taken now: from whichever notice came, from the app on screen, or before an arm.
    /// The stored settings are read first, if they can be.
    func runDeferredRecovery(appIsActive: Bool) {
        guard !startHasLooked else { return }
        // The settings first: whether the recovery's record stays on this phone is backup's answer, which the settings' own
        // wait gives a turn later; written before it, the record would stay whatever backup says. Where the keys can be read
        // now, the settings can be too (ADR 0055), and a re-arm this launch owes starts on them.
        settings.resolveIfReadable(onScreen: appIsActive)
        recoverInterruptedSessionIfNeeded(appIsActive: appIsActive)
        if startHasLooked { sweepIfSomethingWaits() }   // its record of the interruption, after the launch's sweep had run
    }

    private func observeGuidedAccess() {
        guidedAccessObserver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.guidedAccessStatusDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshGuidedAccess() }
            }
        assistiveObservers = [UIAccessibility.voiceOverStatusDidChangeNotification,
                              UIAccessibility.assistiveTouchStatusDidChangeNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshAssistiveFeatures(atAssistiveTouchsNotice: name == UIAccessibility.assistiveTouchStatusDidChangeNotification)
                }
            }
        }
    }

    func refreshGuidedAccess() {
        guidedAccessEnabled = guidedAccessNow
        refreshAssistiveFeatures()
    }

    /// VoiceOver and AssistiveTouch, which the arming list warns of. iOS answers for
    /// AssistiveTouch only while Guided Access is on, "always false" without it (`UIAccessibility.h`), so it is asked again
    /// as Guided Access starts and at its own notice, which iOS posts only then.
    struct AssistiveFeatures: Equatable, Sendable {
        var voiceOver = false
        var assistiveTouch = false
    }
    @Published private(set) var assistiveFeatures = AssistiveFeatures()
    private func refreshAssistiveFeatures(atAssistiveTouchsNotice: Bool = false) {
        var now = AssistiveFeatures(voiceOver: UIAccessibility.isVoiceOverRunning,
                                    assistiveTouch: UIAccessibility.isAssistiveTouchRunning)
        #if DEBUG
        if let assistiveFeaturesForTesting { now = assistiveFeaturesForTesting }
        #endif
        if !guidedAccessEnabled { now.assistiveTouch = false }
        // Its own notice, with Guided Access on in iOS's answer now as well, tells switched off from no answer.
        if atAssistiveTouchsNotice, guidedAccessEnabled, guidedAccessNow, !now.assistiveTouch { assistiveTouchWasOff = true }
        noteAssistiveFeatures(now)
        if now != assistiveFeatures { assistiveFeatures = now }
    }
    #if DEBUG
    /// iOS's answers, given by a test.
    var assistiveFeaturesForTesting: AssistiveFeatures?
    #endif

    /// Whether Guided Access is on: iOS's answer, or, under the test seam, the test's.
    private var guidedAccessNow: Bool {
        #if DEBUG
        if let on = guidedAccessForTesting { return on }
        #endif
        return UIAccessibility.isGuidedAccessEnabled
    }

    #if DEBUG
    /// Test-only: turns Guided Access on or off as the engine sees it, the way iOS's
    /// notice does. The simulator cannot start a Guided Access session.
    func simulateGuidedAccessForTesting(on: Bool) {
        guidedAccessForTesting = on
        refreshGuidedAccess()
    }
    /// Test-only: changes Guided Access as iOS would before its notice is handled, the engine
    /// not reading it: only the engine's own next read takes the change.
    func setGuidedAccessAnswerForTesting(on: Bool) { guidedAccessForTesting = on }
    private var guidedAccessForTesting: Bool?
    /// Test-only: whether the phone has no passcode, as the engine reads it. The Simulator has one.
    var devicePasscodeMissingForTesting: Bool?
    /// Test-only: the system volume, as the siren's low-volume warning reads it.
    var outputVolumeForTesting: (() -> Float)?
    /// Test-only: the free storage, as the arm check reads it at the ARM tap.
    var freeStorageForTesting: (() -> Int64?)?
    /// Test-only: whether the settings were reset at their load, as the arm check reads it; the process-wide
    /// `AppSettings.loadWasReset` is kept until Settings was open, so another test's reset can be read.
    var settingsWereResetForTesting: Bool?
    /// Test-only: whether the phone is on a charger, as the engine reads it at the arm, at go-live
    /// and for Test Sensors (`chargingNow`).
    var chargingForTesting: Bool?
    /// Test-only: the PIN pad's deadlines, for their clock.
    var disarmEntryForTesting: DisarmEntryCoordinator { disarmEntry }
    /// Test-only: the Motion tripwire's monitor, for its calibration's readings.
    var motionMonitorForTesting: MotionMonitor? { monitors[.motion] as? MotionMonitor }
    /// Test-only: the battery's level and state, as the armed entries read them.
    var batteryForTesting: (() -> (level: Float, state: UIDevice.BatteryState))?
    /// Test-only: whether a paired watch running Malinois would get the test alert's watch part, in place of
    /// the link's answer (the Simulator has no watch).
    var testAlertWatchReadyForTesting: Bool?
    /// Test-only: takes the test alert's watch part in place of the link.
    var testAlertWatchSendForTesting: ((WatchAlertMessage) -> Void)?
    /// Test-only: the test alert's wall clock, in place of `Date()`.
    var testAlertNowForTesting: (() -> Date)?
    #endif

    // MARK: - Camera battery-readiness

    nonisolated static func isChargingState(_ state: UIDevice.BatteryState) -> Bool {
        state == .charging || state == .full
    }

    /// Whether the phone is on a charger now, as the camera-readiness setting reads it: the battery state, or in DEBUG a
    /// test's value when it sets one. Internal for MonitoringEngine+Screen.swift, which reads it
    /// on the return from a suspension.
    var chargingNow: Bool {
        #if DEBUG
        if let chargingForTesting { return chargingForTesting }
        #endif
        return Self.isChargingState(UIDevice.current.batteryState)
    }

    private func observeBatteryState() {
        batteryStateObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.batteryStateDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleBatteryStateChange() }   // in the notice itself, as Power
            }
    }

    /// Reacts to plug/unplug. Only the Auto policy cares — Instant and Battery saver
    /// are fixed. Plugging in mid-watch restores instant capture; unplugging stands
    /// the camera down (deferred, so a simultaneous unplug trigger still shoots warm).
    private func handleBatteryStateChange() {
        handleBatteryStateChange(charging: chargingNow)
    }

    /// As the plug or unplug the system reports, `charging` the new state. Internal for a test and
    /// for the return from a suspension, which reports what the app slept through.
    /// Test Sensors follows it as a watch does, for its Vision row.
    func handleBatteryStateChange(charging: Bool) {
        guard charging != isCharging else { return }
        isCharging = charging
        if !charging { noteBatteryWhileArmed() }   // an unplugging
        objectWillChange.send()   // the arm check's Vision line follows the charger
        // Test Sensors runs only disarmed: arming ends it. An armed session's sensors run under the "Calibrated" card
        // too, so a charger change there applies the setting at once (ADR 0089).
        guard sessionPhase.runningAndIdle || dryRunActive, settings.cameraReadiness == .auto,
              settings.isEnabled(.camera) else { return }
        if cameraShouldBeWarm {
            cameraStandbyTimer?.invalidate(); cameraStandbyTimer = nil
            if dryRunActive {
                if visionTapWanted { warmActiveCamera() }
            } else if !isHandlingTrigger && !isCapturingUntilClear {
                // Only re-warm if we're not already mid-capture (the session is up then).
                warmActiveCamera()
            }
        } else {
            scheduleCameraStandby()
        }
    }

    /// Test Sensors' camera, kept as the armed watch keeps it: warmed for the
    /// Vision row only when the camera-readiness setting keeps it warm now, the charging state measured afresh as arming
    /// measures it, so the test never shows Vision tripping where the watch would see nothing. Internal for
    /// MonitoringEngine+TestSensors.swift.
    func warmCameraForTestSensors() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        isCharging = chargingNow
        if visionTapWanted && cameraShouldBeWarm { warmActiveCamera() }
    }

    /// Defer standing the camera down: if the unplug also fired a trigger, that
    /// capture runs on the still-warm session and `respond` tears it down after;
    /// otherwise this timer does, once nothing is capturing.
    private func scheduleCameraStandby() {
        cameraStandbyTimer?.invalidate()
        cameraStandbyTimer = Timer.commonMode(interval: cameraStandbyDelay, repeats: false) { [weak self] in self?.standByCameraIfIdle() }
    }

    private func standByCameraIfIdle() {
        cameraStandbyTimer = nil
        guard sessionPhase.runningAndIdle || dryRunActive, !cameraShouldBeWarm, !isHandlingTrigger,
              !isCapturingUntilClear else { return }   // the card too (ADR 0089)
        standDownCamera()
    }

    /// Stands the camera down, and Vision with it: a frame still on its way, or from a warm-up still running, counts for
    /// nothing until the engine has the camera up again, and that warm-up's late answer writes nothing (no tap state, no
    /// failure notice), as at the disarm.
    /// Every stand-down the engine decides comes here. Nothing while a capture has the camera: its release decides then
    /// (ADR 0111). Internal for MonitoringEngine+TestSensors.swift.
    func standDownCamera() {
        guard !capturePipeline.isBusy else { return }
        noteVisionStopped(.stoodDown)   // on battery under Auto, once Vision ran or was to: its outage's stop
        stopCamera()
    }

    /// The stop itself, with no gate: the stand-down's bookkeeping, then the camera's stop. The disarm calls it directly,
    /// so no capture holds its stop back. The count moves before the stop reaches the
    /// camera, so a warm-up decided earlier cannot be admitted behind the stop and start the camera after it.
    private func stopCamera() {
        noteCameraStoodDown()
        camera.shutDown()
    }

    /// The camera stood down, by the engine or by a capture's timeout (the pipeline's quarantine,
    /// `captureCameraQuarantined`): a stop moves the camera's count, so a warm-up still on its way is dropped at the camera's
    /// queue and its late answer is stale, and Vision counts frames for nothing until
    /// the engine has the camera up again.
    private func noteCameraStoodDown() {
        _ = camera.moveAdmissionCount()
        visionMonitor?.cameraStoodDown()
    }

    // MARK: - Arming flow

    /// Step 1: user tapped Arm → show the Guided Access coaching screen.
    /// Evidence metadata's device name: the owner's label if set, else the (generic on
    /// modern iOS) system name. Refreshed each arm so a Settings edit takes effect, and when
    /// Settings closes; a new name tells the screens that read it, Home's list
    /// of the other devices armed among them.
    func refreshDeviceName() {   // internal for MonitoringEngine+SettingsGuard.swift
        // Unlabeled fallback is the MODEL name, not `UIDevice.name` — iOS hands apps a
        // generic "iPhone" there, which made every unlabeled device's mirrors anonymous
        // (two "iPhone Air"s in a log beat two "iPhone"s).
        let name = Self.sanitizedDeviceLabel(
            settings.deviceLabel,
            fallback: DeviceInfo.marketingName(forIdentifier: DeviceInfo.modelIdentifier))
        guard name != DeviceInfo.name else { return }
        objectWillChange.send()
        DeviceInfo.name = name
    }

    /// Pure (unit-tested). The label rides in every cloud record and cross-device alert, so
    /// it is bounded here at the source — an unbounded free-text
    /// field has no business inside evidence metadata.
    nonisolated static func sanitizedDeviceLabel(_ raw: String, fallback: String) -> String {
        let label = raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)
        return label.isEmpty ? fallback : String(label)
    }

    /// Pure (unit-tested). The tamper warning is owner-authored free text rendered
    /// full-screen at trigger time — same rule as the device label ("store intent,
    /// clamp at use"): bounded at the render so no stored value, however it got there,
    /// can turn the alert screen into an unbounded scroll, and blank falls back to the
    /// default so a cleared field can't blank the tamper screen.
    nonisolated static func sanitizedAlertMessage(_ raw: String, fallback: String) -> String {
        let message = raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)
        return message.isEmpty ? fallback : String(message)
    }

    // MARK: - The tripwires and the camera in use

    /// What this visit of Test Sensors has to itself; nil while it is closed.
    var testSensorsVisit: TestSensorsVisit?
    /// Whether the tripwires and the camera are in use at all: from the arm to the disarm's last step, or while Test Sensors is open.
    /// Otherwise Sound and Vision read as off and the camera as Front, whatever is switched on: nothing that asks on a disarmed phone
    /// is told to listen, to watch, or to run both cameras.
    private var sensorsAreInUse: Bool { testSensorsVisit != nil || isUnderWay }
    private var effectiveSensors: Set<SensorType> {
        sensorsAreInUse ? settings.effectiveEnabledSensors : settings.effectiveEnabledSensors.subtracting([.audio, .vision])
    }
    private func sensorEnabled(_ t: SensorType) -> Bool { effectiveSensors.contains(t) }
    var effectiveCameraPosition: CameraChoice { sensorsAreInUse ? settings.effectiveCameraPosition : .front }

    /// Whether the camera session should be kept warm right now, per the user's
    /// battery-readiness setting and the current charging state. Internal for MonitoringEngine+TripwireOutages.swift: a
    /// frame counts for Vision's outages only with the camera warm under this policy.
    var cameraShouldBeWarm: Bool {
        settings.isEnabled(.camera) && settings.cameraReadiness.keepsCameraWarm(charging: isCharging)
    }

    // MARK: - Camera warm-up at arm (the bounded warm-up itself is EvidenceCapturePipeline.withDeadline)

    /// Brings up the session for whichever camera(s) the settings select — used both
    /// for the pre-arm warm and when Auto flips back to warm (device plugged in).
    ///
    /// One user of the camera at a time (ADR 0111): nothing while a capture has the camera, whose
    /// release decides then. Each call is a new decision: it moves the camera's count, and the warm-up carries
    /// the count's new value, so the camera's queue drops it once anything later has moved the count: a newer
    /// decision, a stop, a capture's claim, the siren taking the microphone. Its timeout, its success, the Vision tap's
    /// state and its failure notice are this request's only while the count is still its own.
    func warmActiveCamera() {
        guard !capturePipeline.isBusy else {
            // Still held by a capture whose time ran out earlier, before this arm or on battery: Vision's outage.
            if capturePipeline.holdsExpiredCapture { noteVisionAwaitsTheCamera(.captureKeepsTheCamera) }
            return
        }
        guard settings.isEnabled(.camera) else { return }
        // Never asked yet (Guided Access blocked the ARM tap's ask): no warm-up and
        // no "camera unavailable" notice — the arming screen carries the honest one.
        guard camera.videoPermission != .notDetermined else { return }
        noteVisionAwaitsTheCamera()   // Vision's outage if it does not run
        syncVisionTap()
        visionMonitor?.cameraWarming()   // Test Sensors' Vision row: no frames until this warm-up finishes
        // Warm the shape the NEXT CAPTURE will actually use, not the configured one.
        //
        // These two decisions used to disagree, and the disagreement was expensive. Warming
        // used the setting's clip (mic attached), while every capture during an
        // alarm uses a still (no mic: `ResponseTable`). So each trigger rebuilt the
        // session twice, and because attaching a mic seizes the app's audio session, every
        // rebuild interrupted the siren — which then resumed itself through SirenPlayer's
        // interruption handler. On device (2026-08-26) that was an alarm dying roughly every
        // five seconds and restarting, plus a vision tap torn down and re-established on every
        // cycle, plus a still capture that eventually timed out mid-reconfiguration.
        //
        // Asking the same table means that in Siren mode the session is simply never
        // clip-shaped while armed: no mic, no audio-session contention, and the vision tap
        // stays up continuously instead of being rebuilt per trigger.
        let next = nextPicture
        let forClips = next.photoOrClip.isClip
        camera.clipAudio = Self.clipAudioAllowed(setting: settings.clipAudio,
                                                 micGranted: camera.microphonePermission == .granted)
        let target = next.lens
        lensAskedFor = target
        let admission = camera.moveAdmissionCount()
        // A warm-up onto another lens than the camera last ran pauses Vision until its own completion:
        // frames carry no lens, so one from the lens before must not count against the new one.
        if let ran = camera.visionLens, ran != (target == .both ? .front : target) { visionMonitor?.pauseForLensChange() }
        // The task holds the engine until its warm-up ends or the deadline passes; the warm-up itself, which can outlast
        // the deadline, holds it only weakly (`engineWarmUp`), so one that ends late does not keep the engine alive.
        Task { [self] in
            switch await engineWarmUp(target, forClips: forClips, admission: admission) {
            case .done:
                break
            case .bothFailed(let notRunning):
                await fallBackToTheFront(forClips: forClips, admission: admission, notRunning: notRunning)
            }
        }
    }

    /// The lens the last engine warm-up asked for, which the camera may not have reached yet, for `chooseAutosLensAgain`.
    private var lensAskedFor: CameraChoice?

    /// What an engine warm-up left for its caller: nothing more to do, or a two-camera start that failed (by an error, or
    /// started and left stopped) under a current count, for the front fallback.
    private enum EngineWarmUpEnd { case done, bothFailed(notRunning: Bool) }

    /// One engine warm-up of `target` under `admission`, bounded by the warm-up's deadline. Its answer is this request's
    /// only while `admission` is still the count: an outdated one, or one the camera's queue dropped, writes nothing. A
    /// start that leaves the camera running ends Vision's lens pause, in time or late (`engineWarmUpRan`).
    private func engineWarmUp(_ target: CameraChoice, forClips: Bool, admission: Int) async -> EngineWarmUpEnd {
        let state: CameraWarmState
        do {
            state = try await EvidenceCapturePipeline.withDeadline(timing.warmUpDeadline) { [weak self, camera] in
                let state = try await camera.warmUpForEngine(forClips: forClips, camera: target, admission: admission)
                if state == .running { await self?.engineWarmUpRan(admission) }
                return state
            }
        } catch {
            guard camera.admissionIsCurrent(admission) else { return .done }
            if target == .both, error as? CameraController.CameraError != .timedOut { return .bothFailed(notRunning: false) }
            reportCameraWarmupFailure(error)
            noteEngineWarmUpAnswered()
            return .done
        }
        guard camera.admissionIsCurrent(admission) else { return .done }   // a newer decision or a stop owns the state now
        if target == .both, state == .notRunning { return .bothFailed(notRunning: true) }
        // Both cameras run: the engine's own rear notice from an earlier fallback is no longer true.
        if target == .both, state == .running { clearCaptureNotice(matching: Self.bothFallbackNotice) }
        if state == .interrupted { noteCameraHeldByIOS() }   // it started, and iOS has it
        // One camera left stopped: iOS's notice of it is taken only from the countdown on, so the first arming screen hears it
        // from this answer.
        if state == .notRunning { reportCameraWarmupFailure(CameraController.CameraError.sessionNotRunning) }
        noteEngineWarmUpAnswered()
        return .done
    }

    /// A warm-up answered that iOS has the camera: Vision's stop in a live armed session, and the interruption's line where no
    /// other camera line shows, from the ARM tap on.
    private func noteCameraHeldByIOS() {
        noteVisionStopped(.interrupted)
        if cameraNotice == nil { tripResponder.noteCameraHeldAtAStart() }
    }

    /// The engine's fallback after a failed two-camera start: the front camera alone,
    /// under the same count, so a stop or a disarm landing meanwhile drops it too. It succeeds only with the front running
    /// afterwards; then the rear's notice shows, where no other notice does. A front iOS has interrupted writes no rear's notice,
    /// only the interruption's own. A failing front gives the warm-up
    /// failure notice, as any failed warm-up does; in every case the tap's state and the microphone's notice follow, as
    /// after any warm-up that answers.
    private func fallBackToTheFront(forClips: Bool, admission: Int, notRunning: Bool) async {
        noteBothCamerasFailed()
        Log.engine.error("Two-camera warm-up failed (\(notRunning ? "left stopped" : "refused", privacy: .public)); warming the front camera alone")
        do {
            let state = try await EvidenceCapturePipeline.withDeadline(timing.warmUpDeadline) { [weak self, camera] in
                let state = try await camera.warmUpForEngine(forClips: forClips, camera: .front, admission: admission)
                if state == .running { await self?.engineWarmUpRan(admission) }
                return state
            }
            guard camera.admissionIsCurrent(admission) else { return }
            guard state != .notRunning else {
                reportCameraWarmupFailure(CameraController.CameraError.sessionNotRunning)
                noteEngineWarmUpAnswered()
                return
            }
            if state == .running, cameraNotice == nil { cameraNotice = Self.bothFallbackNotice }
            if state == .interrupted { noteCameraHeldByIOS() }   // as after a warm-up of one camera
            noteEngineWarmUpAnswered()
        } catch {
            guard camera.admissionIsCurrent(admission) else { return }
            reportCameraWarmupFailure(error)
            noteEngineWarmUpAnswered()
        }
    }

    /// An engine warm-up under `admission` left the camera running, in time or after its deadline, whose wait abandons a
    /// warm-up rather than stopping it: while `admission` is still the count, Test Sensors' Vision row reads frames from
    /// now, Vision's pause across a lens change
    /// ends, and an armed session waits for its first picture. One that came late has been told as unavailable, which is no longer true, and its connection
    /// to Vision was asked before it had one: it is asked again.
    private func engineWarmUpRan(_ admission: Int) {
        guard camera.admissionIsCurrent(admission) else { return }
        noteVisionsCameraRuns()
        takeBackTheFailedStartsLine()
        noteEngineWarmUpAnswered()
        visionMonitor?.cameraWarmed()
        visionMonitor?.endLensPause()
    }

    /// A current engine warm-up answered, whether it ran, failed or timed out (as 1.14 did after any):
    /// the Vision tap's state and the microphone's notice, from the setup as it stands.
    private func noteEngineWarmUpAnswered() {
        visionMonitor?.tapActive = camera.visionTapActive
        visionTapUnavailable = (camera.visionTapActive == false)
        refreshMicNotice()
    }

    /// Permission preflight: a denied camera or microphone must be surfaced at ARM
    /// time, not discovered when a capture fails. The camera check is independent of the
    /// warm/cold readiness decision — under Auto-on-battery or Battery saver the camera is
    /// never warmed at arm, so warm-up failure reporting alone left a denied camera fully
    /// silent in exactly the common unattended configuration. Only definitive denial warns;
    /// `.notDetermined` just means the launch prompt hasn't been answered yet.
    private func refreshPermissionNotices() {
        let cam = camera.videoPermission
        if settings.isEnabled(.camera), cam == .denied || cam == .restricted {
            cameraNotice = Self.cameraRefusedNotice
        }
        // A camera never asked is said by its own line, with each screen's step.
        // Clips need the mic as much as the Sound tripwire does: with Sound off
        // and clip capture on, a denied microphone meant every clip recorded SILENTLY with
        // no warning anywhere — discovered only on playback, after the incident. The arm's needs decide it, so Siren
        // mode's photos bring no denied-clip warning.
        if armNeeds.microphone, camera.microphonePermission == .denied {
            audioNotice = Self.microphoneRefusedNotice
        }
    }

    /// Pure (unit-tested). Whether a denied microphone deserves a warning at arm time: the
    /// Sound tripwire needs it, and so does clip capture — a clip session without a mic
    /// records silently.
    nonisolated static func micPermissionMatters(audioSensorOn: Bool, cameraOn: Bool,
                                                 captureIsClip: Bool, multiCam: Bool = false,
                                                 clipAudioOn: Bool = true) -> Bool {
        // In multi-cam ("Both") mode the clip half is moot: those clips carry no audio track
        // by design — a GRANTED mic records nothing either, so a denied
        // one is not the reason and the warning would mislead. The same
        // holds when the owner keeps clip audio off. The Sound tripwire's claim on
        // the mic stands in every mode.
        audioSensorOn || (cameraOn && captureIsClip && !multiCam && clipAudioOn)
    }

    /// Pure (unit-tested). A clip session attaches the microphone only when the owner turned
    /// "Record audio in clips" on AND iOS has granted the microphone.
    nonisolated static func clipAudioAllowed(setting: Bool, micGranted: Bool) -> Bool {
        setting && micGranted
    }

    /// After a warm-up: a clip session that asked for the microphone and
    /// could not attach it records silent clips although the owner asked for sound — the
    /// denied-permission notice never covered this, and the console line reached nobody.
    private func refreshMicNotice() {
        guard camera.micUnavailableForClips else { return }
        audioNotice = "The microphone couldn't be attached to the camera - video clips will have no sound."
    }

    /// The camera refused, or barred by a restriction, as the arm finds it and as a warm-up that fails for it says.
    static let cameraRefusedNotice = "Camera access is denied - no photo or video evidence can be captured. Allow Camera under iOS Settings → Apps → Malinois."
    static let microphoneRefusedNotice = "Microphone access is denied - the Sound tripwire won't run and video clips will have no audio. Allow Microphone under iOS Settings → Apps → Malinois."
    /// A warm-up that failed with nothing more precise to say; iOS's own error goes to the system log alone.
    static let warmUpFailedNotice = "Camera unavailable - evidence capture may fail. Check camera permission."
    static let bothUnsupportedNotice = "This device doesn't support multi-cam - “Both” captures the front camera only."

    /// The camera's line once a warm-up has failed for `failure`, over the line shown before: the failure always
    /// shows, since a camera that is down leaves Vision blind and no entry in the log says so. It takes the place of the vague
    /// line and of those that say the camera still takes something, which it makes untrue. A line that says why nothing can
    /// be captured now stays as it is. After any other, such as one of a photo or clip already lost, it is said as well.
    static func cameraLine(afterAFailedWarmUp failure: String, over shown: String?) -> String {
        let stillWorks = [bothUnsupportedNotice, bothFallbackNotice, EvidenceCapturePipeline.rearUnavailableNotice,
                          EvidenceCapturePipeline.clipStorageFullNotice, MonitoringTripResponder.cameraSessionFailedNotice]
        guard let shown, shown != warmUpFailedNotice, !stillWorks.contains(shown) else { return failure }
        let nothingNow = shown == cameraRefusedNotice || shown.hasPrefix("Camera unavailable - ")
            || shown.hasPrefix(MonitoringTripResponder.interruptionOpening)
        return nothingNow || shown.hasSuffix(failure) ? shown : shown + " " + failure
    }

    /// Surfaces a camera warm-up failure so the user isn't left "armed but blind", in the most precise words there are.
    private func reportCameraWarmupFailure(_ error: Error) {
        Log.engine.error("Camera warm-up failed at arming: \(Log.ref(error), privacy: .public) \(error, privacy: .private)")
        let refused = error as? CameraController.CameraError == .unauthorized
        let failure = refused ? Self.cameraRefusedNotice : Self.warmUpFailedNotice
        let line = Self.cameraLine(afterAFailedWarmUp: failure, over: cameraNotice)
        guard line != cameraNotice else { return }
        failedStartsLine = (line, cameraNotice)
        cameraNotice = line
    }

    /// The line of a camera's start that failed, and the one it took the place of or was added to.
    private var failedStartsLine: (line: String, before: String?)?

    /// The camera runs after all: the line that it doesn't goes, and what stood there before it is back, "“Both” captures the front camera only" among it.
    /// Another line that has come since stays.
    private func takeBackTheFailedStartsLine() {
        if let failed = failedStartsLine, cameraNotice == failed.line { cameraNotice = failed.before }
        failedStartsLine = nil
    }

    /// Pure (unit-tested). Only the RECEIVING side is at stake: the cross-device
    /// subscription fires server-side, so the sending device needs no notification
    /// permission — but a device that cannot show the "tamper detected" push must say so
    /// instead of implying it will arrive. Silent when the
    /// owner has the feature off — there is no alert to miss.
    /// What keeps a received alert back on this device.
    nonisolated static let timeSensitiveOffLine = "Time Sensitive is off for Malinois, so alerts from your other devices "
        + "won't break through a Focus that doesn't allow Malinois."
    nonisolated static let scheduledSummaryLine = "Malinois's notifications go to the Scheduled Summary, so alerts from "
        + "your other devices can arrive late."
    nonisolated static let soundsOffLine = "Sounds are off for Malinois's notifications, so alerts from your other devices "
        + "arrive silently."

    nonisolated static let shownNowhereLine = "Lock Screen, Notification Center and Banners are all off for Malinois's notifications, so "
        + "you may not see alerts from your other devices here."

    /// What iOS said of this device's notifications at the last refresh (ADR 0101's decision 6).
    struct NotificationFacts: Equatable, Sendable {
        var authDenied = false
        var registrationFailed = false
        var timeSensitiveOff = false
        var scheduledSummary = false
        var soundsOff = false
        /// iOS has never been asked for notifications on this device.
        var authUndetermined = false
        /// Allowed, and shown in none of the places iOS has for them.
        var shownNowhere = false
    }

    /// Pure (unit-tested): whether iOS shows an allowed notification nowhere: none of the three places is on, and one at least is
    /// off. A place that this device does not have is neither.
    nonisolated static func shownNowhere(lockScreen: UNNotificationSetting, notificationCenter: UNNotificationSetting,
                                         banner: UNNotificationSetting) -> Bool {
        let places = [lockScreen, notificationCenter, banner]
        return !places.contains(.enabled) && places.contains(.disabled)
    }

    #if DEBUG
    /// Sets what iOS said of this device's notifications, as a refresh would.
    func setNotificationFactsForTesting(_ facts: NotificationFacts) {
        notificationsRead = true
        notificationFacts = facts
    }
    /// How often the log was searched for another device's record.
    private(set) var otherDeviceSearchesForTesting = 0
    #endif

    /// Since 1.14 it also says what keeps a shown alert back (ADR 0101): Time Sensitive off, the
    /// Scheduled Summary, sounds off, in that order, after a refusal or a failed registration, which say it alone; and so, since
    /// 1.17, does an alert that iOS shows nowhere.
    nonisolated static func notificationNotice(authDenied: Bool, registrationFailed: Bool,
                                               notifyOtherDevices: Bool, timeSensitiveOff: Bool = false,
                                               scheduledSummary: Bool = false, soundsOff: Bool = false,
                                               shownNowhere: Bool = false) -> String? {
        guard notifyOtherDevices else { return nil }
        if authDenied {
            return "Notifications are off for Malinois - tamper alerts from your other devices won't be shown on this device. Allow Notifications in iOS Settings."
        }
        if registrationFailed {
            return "This device can't receive alerts from your other devices right now. Close Malinois and open it again to retry."
        }
        if shownNowhere { return shownNowhereLine }
        let heldBack = [(timeSensitiveOff, timeSensitiveOffLine), (scheduledSummary, scheduledSummaryLine),
                        (soundsOff, soundsOffLine)].filter { $0.0 }.map { $0.1 }
        return heldBack.isEmpty ? nil : heldBack.joined(separator: " ")
    }

    /// Re-reads notification authorization and the APNs outcome. Called on foreground and
    /// at arm — `notificationSettings` is the only way to observe a toggle flipped in iOS
    /// Settings while the app was suspended (the same blind spot Guided Access has).
    func refreshNotificationHealth() async {
        defer { notificationsRead = true }
        #if DEBUG
        if NotificationPermission.statusForTesting != nil {   // a test's answer, never the simulator's own settings
            let status = await NotificationPermission.status()
            notificationFacts = NotificationFacts(authDenied: status == .denied, authUndetermined: status == .notDetermined)
            noteOtherDevices()
            return
        }
        #endif
        let center = await UNUserNotificationCenter.current().notificationSettings()
        let asked = center.authorizationStatus != .notDetermined   // never asked: iOS has no settings to read yet
        notificationFacts = NotificationFacts(
            authDenied: center.authorizationStatus == .denied,
            registrationFailed: RemotePushCoordinator.shared.registrationFailed,
            timeSensitiveOff: asked && center.timeSensitiveSetting == .disabled,
            scheduledSummary: asked && center.scheduledDeliverySetting == .enabled,
            soundsOff: asked && center.soundSetting == .disabled,
            authUndetermined: center.authorizationStatus == .notDetermined,
            shownNowhere: asked && Self.shownNowhere(lockScreen: center.lockScreenSetting, notificationCenter: center.notificationCenterSetting,
                                                     banner: center.alertSetting))
        noteOtherDevices()
    }

    /// Pure (unit-tested): whether evidence from ANOTHER device on the
    /// account has reached this log.
    /// A device's own pre-reinstall records come back mirrored through the launch restore,
    /// so "any mirrored record" showed the notifications line on a single-device
    /// account after any reinstall. Only a record stamped with
    /// another device's name counts; a relabelled device sees the line once, and Hide covers it.
    nonisolated static func otherDeviceSeen(events: [Event], thisDevice: String, thisDeviceID: UUID? = nil) -> Bool {
        events.contains { event in
            guard event.isMirrored else { return false }
            if let id = event.sourceDeviceID, let thisDeviceID { return id != thisDeviceID }   // ADR 0113
            return event.sourceDevice != thisDevice
        }
    }

    /// Home's Hide button: remembered per install; Settings → iCloud keeps the ask.
    func hideNotificationAsk() {
        OnboardingState.notificationAskHidden = true
        objectWillChange.send()   // the invitation reads the flag
    }

    /// Pure (unit-tested). iOS shows no permission alert while Guided Access is on, so an ARM
    /// tap under it cannot ask for the camera: the arming screen says
    /// so when the camera is needed and has never been asked.
    nonisolated static func cameraAskBlocked(guidedAccessOn: Bool, cameraNeeded: Bool,
                                             undetermined: Bool) -> Bool {
        guidedAccessOn && cameraNeeded && undetermined
    }

    /// Pure (unit-tested). Whether Home should offer the notifications prompt: only
    /// a device that will RECEIVE cross-device alerts is asked — iCloud ready, Cross-device
    /// alerts on — only while iOS has never been asked, only once evidence from ANOTHER device
    /// on this iCloud account has arrived in this device's log (a record stamped with another
    /// device's name — `otherDeviceSeen`;
    /// "that number will be very small for a while") or, since 1.8.2, once this installation has
    /// been verified for iCloud (`verified`; two devices with one name, or an
    /// account with no events yet, never saw it), and not after the owner tapped Hide.
    nonisolated static func notificationAskIsDue(authUndetermined: Bool, notifyOtherDevices: Bool,
                                                 cloudReady: Bool,
                                                 otherDeviceSeen: Bool, verified: Bool = false, hidden: Bool) -> Bool {
        authUndetermined && notifyOtherDevices && cloudReady && (otherDeviceSeen || verified) && !hidden
    }

    /// Whether a user-initiated arm is currently blocked for want of Guided Access.
    /// Drives the arming screen, which offers both remedies (turn GA on, or lift the
    /// requirement for this arm) rather than dead-ending.
    var armingBlockedByGuidedAccess: Bool {
        armingFlow.armingBlockedByGuidedAccess
    }

    /// The bar Motion's calibration learned for this arm, in whole micro-g with its sensitivity, when Motion is on:
    /// the "armed" record's two facts; the sensitivity and the number of readings when the
    /// calibration got too few to learn one; nil otherwise.
    var armedMotionBar: (microG: Int?, sensitivity: Sensitivity, readings: Int?)? {
        guard sensorEnabled(.motion), let motion = monitors[.motion] as? MotionMonitor, motion.isEnabled else { return nil }
        if let bar = motion.calibratedBar { return (microG: bar.microG, sensitivity: bar.sensitivity, readings: nil) }
        guard motion.calibrationLearnedNothing else { return nil }
        return (microG: nil, sensitivity: motion.sensitivity, readings: motion.calibrationReadingCount)
    }

    /// Why Device motion, on, can't trip, while the arming list shows or Settings is open (`MotionMonitor.silence`).
    @Published var motionSilence: MotionMonitor.Silence?

    /// The Calibrated card's Motion words: with no estimate, `motionNotCalibratedWords`; with a raised bar,
    /// `motionRaisedCardWords`, on the row's criterion; otherwise today's "Very stable" or "Stable" by the
    /// noise.
    nonisolated static let motionNotCalibratedWords = "Not calibrated: too few motion readings"
    nonisolated static let microphoneUnavailableWords = "Microphone unavailable"
    nonisolated static let motionRaisedCardWords = "Unsteady: light bumps may not trip"

    /// Turns the raw calibration numbers into plain-language quality labels.
    func makeCalibrationSummary() -> CalibrationSummary {
        var motionQ: String?, motionD: String?, audioQ: String?, audioD: String?
        if settings.isEnabled(.motion), let m = monitors[.motion] as? MotionMonitor {
            if let bar = m.calibratedBar {
                let n = m.calibratedNoiseFloor
                motionQ = MotionMonitor.isRaised(microG: bar.microG, sensitivity: bar.sensitivity)
                    ? Self.motionRaisedCardWords : n < 0.008 ? "Very stable" : "Stable"
                motionD = String(format: "Background motion: %.3f g", n)
            } else {
                motionQ = Self.motionNotCalibratedWords   // no reading to measure: no background figure either
            }
        }
        if sensorEnabled(.audio), let a = monitors[.audio] as? AudioMonitor {
            if !a.healthy {
                // A dead recorder reports the -160 floor, which the thresholds below
                // would praise as "Very quiet" — a failure dressed as excellence.
                audioQ = Self.microphoneUnavailableWords
                audioD = a.allowed ? AudioMonitor.didNotStart : "check mic permission"
            } else if a.calibrationHeardNothing {
                audioQ = AudioMonitor.heardNothing   // no level to give: the one it starts from is no measurement
            } else {
                let db = a.calibratedRoomDB
                audioQ = db < -55 ? "Very quiet" : db < -42 ? "Quiet" : db < -30 ? "Moderate" : "Noisy - may false-trip"
                audioD = String(format: "ambient %.0f dBFS", db)
            }
        }
        return CalibrationSummary(motionQuality: motionQ, motionDetail: motionD,
                                  audioQuality: audioQ, audioDetail: audioD)
    }

    /// Begin watching: reset the trip/flood state, snapshot the connectivity canary,
    /// and start the monitors + refractory sweep; then the armed session goes live, with its ID and its start.
    /// Does NOT go covert — the calibration review stays visible meanwhile, but the
    /// sensors are already live so there's no blind window before covert.
    /// `run`: the calibration that is complete, for which going live was asked in this same step (`finishCalibrationAndArm`).
    private func startWatching(run: Int) {
        tripResponder.resetForWatchStart()
        // Canary baseline: only a *loss* of a path we had is suspicious. Its first reading is the
        // OBSERVED one, not the optimistic default: before NWPath's first report — the
        // crash-recovery re-arm at launch — no path has been seen, or a later offline trigger
        // force-sirens in Stealth on a false jamming call. A path seen later counts (ADR 0100).
        tally.connectionSeen = connectivity.observedOnline
        tally.lastMotionTrip = nil
        for (_, m) in monitors where m.isEnabled { m.start() }
        startRefractorySweep()
        // Live from here, so that its first records and the first checks below find a live session.
        let watch = ArmedSession.Watch(id: UUID(), since: Date(), liveSince: lapseNow)
        guard armedSession.goLive(run: run, as: watch).admitted != nil else { return }   // asked in this step; refused, nothing may say "armed"
        theSettingsAreTheOwners()   // after a loss of the settings nothing but the owner's own arm comes here
        markWatchLive()              // recoverable from THIS moment, not from covert
        UserDefaults.standard.removeObject(forKey: Self.cancelRunKey)   // the next cancel is its own
        UserDefaults.standard.removeObject(forKey: Self.countdownLapseRunKey)   // and the next countdown lapse
        UserDefaults.standard.removeObject(forKey: Self.unfinishedRunKey)   // and the next that does not complete
        logWatchStart(watch.id)      // "armed", after an owed reinstall record
        noteGuidedAccessEndedWhileArming()
        startHeartbeat(session: watch.id)   // Its beats name this record
        armingFlow.consumeLiftSpree() // the watch going live consumes the lift spree
        OnboardingState.hasArmedOnce = true
        if guidedAccessEnabled { OnboardingState.hasArmedUnderGuidedAccess = true }   // The steps fold
        startThermalSentinel()           // idempotent within a watch
        startClockWatch()
        observeArmedEntries()
        noteBatteryWhileArmed()          // a phone already low at go-live
        // Reconcile the camera to the readiness policy at go-live: charging may have
        // changed during the grace/calibration since beginArming's pre-warm decision.
        isCharging = chargingNow
        if cameraShouldBeWarm { warmActiveCamera() } else { standDownCamera() }
    }

    /// Recomputes the "siren too quiet to be heard" warning, by Apple's slider on the first arming screen (`mediaVolumeNow()`). No audio
    /// session is activated to sample it, so no other audio is ducked or interrupted. Called at the ARM tap, each second while
    /// an arming screen shows, and at Start countdown.
    private func refreshSirenVolumeWarning() {
        let volume = mediaVolumeNow(), low = aSirenCanSound && (volume ?? 1) < 0.5
        let notKnown: ArmCheck.VolumeNotKnown? = !aSirenCanSound ? nil : theVolumeIsAnotherOutputs ? .anotherOutputs : volume == nil ? .noSlider : nil
        if low != sirenVolumeLow { sirenVolumeLow = low }
        if notKnown != sirenVolumeNotKnown { sirenVolumeNotKnown = notKnown }
    }

    /// Reads the free storage for the arm check (ADR 0101), at the ARM tap: what iOS counts as available for important
    /// data, purgeable space included. A look that fails is nil, which warns of nothing.
    func refreshFreeStorage() { freeStorageBytes = freeStorageNow }

    /// The free storage as iOS counts it now; nil when the look fails.
    var freeStorageNow: Int64? {
        #if DEBUG
        if let freeStorageForTesting { return freeStorageForTesting() }
        #endif
        let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// End the calibration review and switch to the covert armed state. Also called
    /// early as an answer starts, when a tamper fires during the review.
    func goCovert() {
        armingFlow.goCovert()
    }

    func applyEnabledAndSensitivity() {
        let active = effectiveSensors
        for type in SensorType.tripwires {
            guard let m = monitors[type] else { continue }
            m.isEnabled = active.contains(type)
            m.sensitivity = settings.sensitivity(for: type)
        }
        // Vision only means something with a camera to look through.
        if let v = monitors[.vision] { v.isEnabled = active.contains(.vision) && settings.isEnabled(.camera) }
    }

    private var visionMonitor: VisionMonitor? { monitors[.vision] as? VisionMonitor }
    #if DEBUG
    var visionWaitsForALensForTesting: Bool? { visionMonitor?.lensPaused }
    #endif

    /// True when the vision tripwire was asked for and the camera could not deliver it — the
    /// multi-cam hardware budget, or a connection that attached and stayed inactive. Published
    /// so the arming screen states what this device actually does, instead of predicting it
    /// from the camera setting. `nil` (camera cold) is not a failure and does not set this.
    @Published private(set) var visionTapUnavailable = false

    /// Tell the camera whether to attach the vision tap on its next warm-up. Called before
    /// every warm-up path so a settings change can't leave the tap in the wrong state.
    func syncVisionTap() {
        camera.setVisionTapEnabled(visionTapWanted)
    }

    /// The engine-side truth `syncVisionTap` hands the camera — also consulted directly
    /// where the engine used to read the camera's own flag back from the main actor
    /// (that read was half of the cross-queue race).
    var visionTapWanted: Bool {
        sensorEnabled(.vision) && settings.isEnabled(.camera)
    }

    // MARK: - Screen brightness, the idle timer, the covert screen, the boot stamp and the disarm entry's forwarding: in MonitoringEngine+Screen.swift; its state stays here

    /// The Guided Access screen hold's timer (nil: no hold running), and the number of the latest
    /// hold, so a hold whose end was already on its way never ends the one that replaced it.
    var guidedAccessScreenHoldTimer: Timer?

    var guidedAccessScreenHoldNumber = 0

    // MARK: - Tamper response (alert / siren)

    /// Its end, `lasts` from now: tampering that goes on moves it. The network's alarm was given its end as it started, and nothing moves that.
    func scheduleItsEnd(_ lasts: Shown.Lasts) {
        let left = alarm.up?.end.map { max(0, ($0 - lapseNow) / .seconds(1)) }
        guard let length = left ?? Self.length(of: lasts, message: alertDuration) else { return }
        alertDismissTimer?.invalidate()
        alertDismissTimer = Timer.commonMode(interval: length, repeats: false) { [weak self] in
            guard let self else { return }
            self.carryOut(self.shown(.itsTimeIsOver))
        }
    }

    /// A siren that starts quietly is dismissed only once it has been loud for a message's whole time: an 8 s dismiss against its 10 s of
    /// quiet used to stop it before it was ever heard, and Siren mode seemed completely broken.
    nonisolated static func length(of lasts: Shown.Lasts, message: TimeInterval, hold: TimeInterval = SirenPlayer.rampHoldSeconds,
                                   rise: TimeInterval = SirenPlayer.rampFadeSeconds) -> TimeInterval? {
        switch lasts {
        case .aMessagesTime:             return message
        case .aMessagesTimeAfterTheRise: return hold + rise + message
        case .untilItsOwnEnd:            return nil
        }
    }

    /// What is up ends by its own time, or the network's with its return; the disarm ends everything.
    func endWhatIsUp() {
        let ended = alarm.end(at: lapseNow)
        alertDismissTimer?.invalidate(); alertDismissTimer = nil
        noteVolumeWhileArmed()   // somebody may have turned it down for the alert alone
        noteSirenOutcome(of: ended)
        // Not where the screen stays lit: a photo's light tells of its own end, and the PIN pad is as bright as before.
        if ended != nil, !captureFlash, !disarmEntryActive { theScreenWentDark() }
        siren.stop()
        resumeAudioAfterSiren()
        refreshBrightness()
    }

    /// The screen goes dark after a warning, an alarm or the Calibrated card. That is no movement: Vision's event of it would bring the next warning, with nobody there. It
    /// costs some seconds of Vision each time (ADR 0123). The rear lens doesn't see the screen.
    private func theScreenWentDark() { if camera.visionLens != .rear { visionMonitor?.lightWentOff() } }

    /// Stop the Audio tripwire so the siren can own the audio session.
    /// Frees the audio session so the alarm can actually sound.
    ///
    /// Two things can hold it. The audio tripwire's metering recorder is the obvious one.
    /// The subtler one is the **camera**: a clip-configured `AVCaptureSession` keeps a
    /// microphone input attached and, while warm, keeps running — and a capture session owns
    /// the app's audio session. Activating the siren's `.playback` session then fails with
    /// `insufficientPriority` (OSStatus 561017449, `'!pri'`) and the alarm is never heard.
    /// Since a clip is the DEFAULT capture, that meant Siren mode never worked at all.
    ///
    /// **What gets released is the microphone, not the camera**. The original fix
    /// shut the whole session down, which was correct and verifiable under submission pressure
    /// but coarser than the conflict requires: only the mic input holds the audio session. The
    /// video pipeline can keep running, which matters now that the vision tripwire exists —
    /// it stays watching through the alarm rather than going blind for its entire duration,
    /// at exactly the moment someone is most likely to be moving in front of the lens. It also
    /// spares the following trigger a ~1–2 s cold start.
    ///
    /// Nothing is lost on the capture side: `ResponseTable` already collapses clips to
    /// stills whenever an alarm sounds or is about to, so the movie output is idle during
    /// an alarm regardless — and a clip's audio track during a blaring siren records the siren.
    ///
    /// The ordering discipline is unchanged and is load-bearing: the session deactivates the
    /// app's audio session when its mic goes away, and firing that off without waiting means
    /// the release lands a second or two later and kills a just-started alarm — heard as the
    /// siren sounding briefly and then dying. So await the release, then sound. Releasing is
    /// safe: this trigger's evidence is already captured and pushed by the time any response
    /// fires. The wait is bounded since 1.8.1: a session queue that never
    /// answers must not keep the alarm silent, and a release that lands late restarts it.
    func sound(_ kind: Shown.Siren, lasts: Shown.Lasts) {
        noteVolumeWhileArmed()   // as an alarm is about to sound
        // Once for as long as alarms follow each other: its stop hands iOS's audio back, and that would silence a siren that sounds.
        if !audioPausedForSiren, sensorEnabled(.audio) { monitors[.audio]?.stop() }
        audioPausedForSiren = true
        let mustReleaseMic = settings.captureMode.isClip && settings.isEnabled(.camera)
        // An engine warm-up asked before this, which may want the microphone for clips, is dropped at the camera's queue
        // instead of attaching it under the alarm. The release itself has no gate.
        if mustReleaseMic { _ = camera.moveAdmissionCount() }
        let itsAlarm = alarm.up?.number
        Task { @MainActor in
            // Release the microphone, not the camera. The conflict is over the
            // audio session, which only the mic input holds — so the video pipeline can keep
            // running, and the vision tripwire keeps watching through the alarm instead of
            // going blind for its whole duration.
            var releasedInTime = true
            if mustReleaseMic { releasedInTime = await releaseMicForSiren() }   // at most timing.sirenMicReleaseWait
            // Its alarm may be over by now, by the disarm or the network's return, and another one up that is silent.
            guard let itsAlarm, alarm.up?.number == itsAlarm else { return }
            // The request dropped above can have been for another lens, whose pictures Vision waits for: it is made again, now for photos, which need no microphone.
            // Not while a photo or clip is taken, whose end decides about the camera.
            if visionMonitor?.lensPaused == true, cameraShouldBeWarm, !capturePipeline.isBusy { warmActiveCamera() }
            // Released late, Malinois's own camera may have the audio: a refused start then names no cause.
            if !releasedInTime { siren.noteOwnMicrophoneLate() }
            let onSpeaker = ResponseTable.sirenIsFromTheSpeaker(situation())   // in Siren mode (ADR 0062)
            guard case .ofATrip(let startsQuietly) = kind else { return siren.goFullVolume(onSpeaker: onSpeaker) }
            siren.start(rampUp: startsQuietly, onSpeaker: onSpeaker)
            // The dismiss clock runs from the audible start: the mic
            // release above took time the interval knew nothing about, and the full-volume
            // tail of the ramp lost exactly that much.
            scheduleItsEnd(lasts)
        }
    }

    /// Resume the Audio tripwire once the siren has released the audio session.
    func resumeAudioAfterSiren() {
        guard audioPausedForSiren else { return }
        audioPausedForSiren = false
        // `.triggered` counts as watching: an alert window that ends while
        // a capture is still in flight must not leave the Sound tripwire stopped for the session.
        guard Self.audioMayResume(state: state) else { return }
        if sensorEnabled(.audio) { monitors[.audio]?.start() }
        if sessionPhase == .watching, cameraShouldBeWarm { warmActiveCamera() }   // undo the release above — never mid-capture
    }

    /// Stop the Audio tripwire while a clip records WITH audio: a capture session that
    /// takes the microphone seizes the app's audio session, which otherwise silently interrupts
    /// our metering recorder; making the contention deliberate means the recorder isn't left
    /// stalled after the clip. This pause releases only metering, preserving the shared audio
    /// session that the already-warm camera needs to record sound. A clip that takes no microphone — the default since clips
    /// have a setting for sound — has nothing to contend for, and the tripwire keeps listening through
    /// it; the monitor's own self-heal covers a video-only session
    /// that still disturbs the recorder. Not needed while the siren already owns the session.
    @discardableResult func pauseAudioForCapture() -> Bool {
        guard sensorEnabled(.audio), !audioPausedForCapture, !audioPausedForSiren, camera.clipAudio else { return false }
        monitors[.audio]?.pauseForCapture()
        audioPausedForCapture = true
        return true
    }

    func resumeAudioAfterCapture() {
        guard audioPausedForCapture else { return }
        audioPausedForCapture = false
        // Don't restart under the siren (it owns the session); resumeAudioAfterSiren will.
        // The pipeline resumes here the moment the clip ends, while `respond` still owns the
        // response — the engine is `.triggered`, not `.armed`, and gating on `.armed` alone meant
        // the monitor never came back: the Sound tripwire was silently dead from the first clip
        // capture until disarm (shipped that way in 1.2).
        if Self.audioMayResume(state: state), sensorEnabled(.audio), !audioPausedForSiren {
            monitors[.audio]?.start()
        }
    }

    /// Pure (unit-tested). The Sound tripwire may be restarted after a pause
    /// while the watch is live — armed, or mid-response (`.triggered`, the state every capture
    /// runs in). Never on the way to disarmed, where the monitors are being stopped.
    nonisolated static func audioMayResume(state: MonitoringState) -> Bool {
        SessionPhase(state: state, sensorsStarted: false).covert   // ADR 0089
    }

    // MARK: - The jamming response (connectivity blackout): in MonitoringEngine+Jamming.swift

    // MARK: - The camera chosen for a capture

    /// How the phone lies, for Auto: read while the phone is armed or Test Sensors is open.
    let phonePosition = PhonePosition()

    /// From the ARM tap, or Test Sensors' opening, to its end: with Auto chosen and the camera on, how the phone lies is read.
    func readHowThePhoneLies() {
        if effectiveCameraPosition == .auto, settings.isEnabled(.camera) { phonePosition.start() }
    }

    /// The phone has lain one way for a while (`PhonePosition.onSettled`): Auto's lens is chosen again where the camera is kept warm
    /// on the other one, or was last asked onto it, as after a phone laid down once the armed session was live, put back after a
    /// photo in the hand, or knocked just before going live. Vision pauses and re-anchors as at every change of lens
    /// (`warmActiveCamera`). A photo or clip that has the camera, and a trip still answered, choose at their own end.
    private func chooseAutosLensAgain() {
        guard effectiveCameraPosition == .auto, cameraShouldBeWarm, !isHandlingTrigger,
              sessionPhase.runningAndIdle || (dryRunActive && visionTapWanted) else { return }
        let lens = nextPicture.lens
        if camera.visionLens != lens || lensAskedFor != lens { warmActiveCamera() }
    }

    /// Whether the phone lies face down (screen hidden, rear lens up), for the "Auto (Rear when face down)" camera: by the
    /// accelerometer, or, with no reading of the last second, by the orientation iOS reports, which stands still under Portrait
    /// Orientation Lock. Not for any other orientation, propped and standing included — Auto cannot know which side of an
    /// upright phone faces the room (the short Settings label drops the "otherwise Front" that used to
    /// spell this out, because it was truncated in the settings row).
    var liesFaceDown: Bool { phonePosition.isFaceDown ?? iOSSaysFaceDown }

    /// iOS's own orientation, which stands still while Portrait Orientation Lock is on.
    private var iOSSaysFaceDown: Bool {
        #if DEBUG
        if let iOSSaysFaceDownForTesting { return iOSSaysFaceDownForTesting }
        #endif
        return UIDevice.current.orientation == .faceDown
    }
    #if DEBUG
    /// What iOS's orientation says in a test, the Simulator's own otherwise.
    var iOSSaysFaceDownForTesting: Bool?
    #endif

    /// The full-screen black overlay calls this on any touch.
    func reportTouch() { handleTrip(.touch) }

    // Test Sensors lives in MonitoringEngine+TestSensors.swift. Trip correlation, refractory re-arm,
    // response and flood capture belong to MonitoringTripResponder. EvidenceCapturePipeline owns
    // the capture mechanism; this engine remains its host and performs physical response actions.

    // MARK: - Published cloud-sweep mirrors; coordination state belongs to MonitoringCloudCoordinator

    /// True for the whole life of a pending sweep, whoever started it — the foreground, a
    /// reconnect, the launch, or the Event Log. The log's banner used to show its
    /// spinner only for its OWN request, which the single-flight guard turns away at once when
    /// a sweep is already running: the spinner vanished while rows were still turning green.
    @Published private(set) var pendingSweepActive = false

    /// True while the sweep waits out a throttle or an outage between passes. The
    /// banner says so, because a count that has stopped moving otherwise reads as stuck.
    @Published private(set) var pendingSweepWaiting = false

    // MARK: - Disarm (PIN-gated by caller)

    /// The one end of an armed session, or of an attempt that has not gone live (ADR 0122). The UI must verify the PIN before calling
    /// this; `cancelArming` is the one other way here, before going live only and never on an automatic re-arm.
    ///
    /// Its eight steps are in the order that matters: whatever is written goes on the session's own terms, everything that runs
    /// stops, "disarmed" is on disk before the marks that tell a launch of an armed phone go, and only then is the phone disarmed
    /// for whoever asks. It is one step for everything else in the app: nothing comes in between.
    func disarm() {
        // 1. What the session's phase alone tells.
        // A live watch ended with the PIN (the armed screen's pad) is the hold learned: the tamper
        // warning drops its tip from then on. A countdown cancelled before going live
        // does not count. Recorded here, not by the screen, so a test can run it.
        if sessionPhase.covert { OnboardingState.hasDisarmedOnce = true }
        if !sessionPhase.isLive, !armWasAutoRecovered { eventLogAskedForWhileArmed = false }   // cancelled, by anybody: the log's pad is not before the owner
        // An automatic re-arm stopped before its watch went live: only the PIN on its countdown reaches here then
        // (`cancelArming` refuses it), and no "disarmed" record follows. On the record as a cancelled countdown is,
        // and pushed as one, so the other devices hear of it the same way (the stop left nothing).
        if armWasAutoRecovered, sessionPhase == .countdown || sessionPhase == .calibrating {
            logStateChange(.fixed(.armingCancelled))
        }

        // 2. The session's number counts no more, so an answer still under way is late from here and brings nothing back, and no
        // move is admitted but the end. Its ID, its start and its brightness hold until step 8, for what is written and given back
        // below.
        armedSession.stopsCounting()

        // 3. What is the owner's, and what a flood has still to say.
        // A correct PIN means the owner: anything captured while the pad was open, since the last wrong PIN on it, was their
        // own handling, so attribute it rather than spamming the log with it. The coordinator
        // tears its own state down (which clears the @Published mirror) and hands back the set.
        let ownerHandled = disarmEntry.takeOwnerEventsOnDisarm()
        if !ownerHandled.isEmpty {
            ownerHandled.forEach(cloudCoordinator.reopenUntilItsFactLands)   // before the mark is saved
            eventStore.markOwnerAttributed(ownerHandled)
            reExfiltrateOwnerAttributed(ownerHandled)   // update the cloud copy too
        }
        tripResponder.sealFloodAtDisarm()   // a flood still open sends its final count

        // 4. The capture, the warning and the siren.
        capturePipeline.cancelUntilClear()
        let ended = alarm.end(at: lapseNow)
        _ = alarm.stopWaiting()   // the owner's PIN: a warning the pad held back is owed no more
        alertDismissTimer?.invalidate(); alertDismissTimer = nil
        noteSirenOutcome(of: ended)
        siren.stop()
        // Safe to just clear the flags: the audio monitor is stopped with the others below, so no explicit resume is needed here.
        audioPausedForSiren = false
        audioPausedForCapture = false

        // 5. The timers, the tripwires and the camera.
        armingFlow.stopCountdownAndCalibration()
        blackoutTimer?.invalidate(); blackoutTimer = nil
        cameraStandbyTimer?.invalidate(); cameraStandbyTimer = nil
        tripResponder.endWhatIsOwed()
        for (_, m) in monitors { m.stop() }
        phonePosition.stop()
        stopThermalSentinel()
        endCoveredScreen()            // before "disarmed"
        settleTheLoss()               // as is a lost network that has lasted; it gets no return here
        lookAtVisionsPictures()       // and a camera that had stopped giving pictures
        stopObservingArmedEntries()
        clockWatch.stop()
        // The disarm's stop has no gate: beside a capture's quarantine above, it stops
        // the camera, and its move of the count makes a warm-up still running stale.
        stopCamera()

        // 6. "disarmed", for a session that was live: cancelling the arming flow before it goes live makes no such entry. The
        // auditable proof of exactly when protection stopped, written (and journaled, synchronously) BEFORE the armed marker goes,
        // so a crash between the two leaves a recoverable session rather than neither the record nor the marker.
        let end = Date()
        if let watch = armedSession.watch {
            summarizeTheTimeOffScreen()   // first: a ZIP shows a session's entries up to "disarmed"
            logStateChange(.fixed(.disarmed))
            noteDisarmForRatingRequest(watchStartedAt: watch.since)   // a calm watch may ask for a rating
            noteDisarmForWalkthrough()   // in the same step, as the rating request waits for it
        }

        // 7. The brightness, the marks a launch reads and the published name.
        releaseCovertScreen()

        // 8. The heartbeats, and the session itself: a live watch is the last completed one from here.
        stopHeartbeat()
        tripResponder.clearTriggerStateAfterDisarm()
        armedSession.end(at: end)
        resetGuidedAccessScreenHold()   // auto-lock back, or held a while under Guided Access
        moveCompleted(.end)
    }

    /// Where a run of cancelled countdowns is kept between launches: its record and its last cancel.
    nonisolated static let cancelRunKey = "com.malinois.arming.cancelRun"
    /// And a run of countdowns during which Malinois was closed ("Arming did not complete").
    nonisolated static let unfinishedRunKey = "com.malinois.arming.unfinishedRun"

    /// The longest quiet between two cancels of one run.
    nonisolated static let cancelRunGap: TimeInterval = 600

    /// A cancel this long or more after the last one the other devices were told of is a record of its own, uploaded and
    /// alerted as any cancel is: within it, cancels count on that record; a minute bounds the alerts.
    nonisolated static let cancelToldGap: TimeInterval = 60

    /// The first cancels of a run each have a record, and an alert, of their own, as the first times Malinois leaves the screen do
    /// (`maxLapseRecords`): with every cancel of the first minute on one record, someone else's Cancel right
    /// after the owner's own left the phone unarmed and no device told of it.
    nonisolated static let cancelsToldEach = 5

    /// How long a cancel that counts on its run's record waits for the log's queued write: a clip being
    /// stored ahead of it can hold the queue for seconds, and the owner's cancel must not wait that out.
    nonisolated static let cancelWriteWait: TimeInterval = 2

    /// How long Start countdown waits for the ARM tap's save of the log, where it has not ended yet.
    nonisolated static let armSaveWait: TimeInterval = 1

}

// MARK: - Disarm-entry host

extension MonitoringEngine: DisarmEntryHost {
    var isSessionActive: Bool { countdownHasBegun }
    func disarmPresentationChanged() {
        refreshBrightness()
        presentOwedAlertIfDue()
    }

    /// Shows the warning the PIN pad's quiet window held back, once that window has ended or the pad has
    /// closed without a correct PIN, and not while the owner may still be typing, whatever repaints the screen; one
    /// already up is kept alive instead. A disarm clears what is owed.
    private func presentOwedAlertIfDue() {
        guard !disarmEntry.warningSuppressed, let owed = alarm.stopWaiting() else { return }
        carryOut(shown(.theTypingEnds(somethingWaits: true)), capture: owed)   // with the warning's own capture
    }
}

// MARK: - Capture pipeline host

extension MonitoringEngine: CapturePipelineHost {
    /// The one decision about the camera when a capture lets it go (ADR 0111), from
    /// the state at that moment: a trip response still running decides at its own end, after its escalation;
    /// else a retry that is due goes first, and one that takes no capture makes this decision again; else the camera as
    /// the arm or the go-live sets it (warm on the armed lens and use, or down), as Test Sensors sets it, or down on Home.
    func decideCameraAtRelease() {
        guard !isHandlingTrigger else { return }
        if tripResponder.captureRetry?.interruptionEnded == true {
            scheduleInterruptedCaptureRetry()
            return
        }
        cameraStandbyTimer?.invalidate(); cameraStandbyTimer = nil
        let warm = isUnderWay ? cameraShouldBeWarm : dryRunActive && visionTapWanted && cameraShouldBeWarm
        if warm { warmActiveCamera() } else { standDownCamera() }
    }

    var captureSessionIsOver: Bool { !isUnderWay }
    /// A warning starts. While the disarm pad is open it ends a lit clip's light, which the pad covers, and the clip goes on
    /// recording, unlit from here. With no pad the light stays: the warning stands on it (`AlertMessageView.lit`).
    func endCaptureLightBehindThePad() {
        if captureFlash, disarmEntry.isActive { setCaptureFlash(false) }
    }
    /// Alert mode's first warning during a long Until clear clip: shown once the clip has
    /// recorded as long as the default 3-second clip, not when it ends, up to two minutes later while the tampering
    /// itself keeps it recording. The clip goes on; the response's own decision after the capture extends the warning.
    /// The usual rule decides it (held back while the owner types their PIN, and shown after); Stealth
    /// shows none, and Siren mode records no clip.
    func untilClearClipReachedWarningTime() {
        guard isUnderWay else { return }
        carryOut(shown(.aLongClipHasShownEnough))
    }
    /// Skipped while the disarm PIN pad is up, which the armed screen never covers with the light
    /// (a light asked for then raised the screen to full and lit nothing). Not for the warning, which says that a recording is
    /// made and stands on the light.
    var mayFlashScreen: Bool { !disarmEntry.isActive }
    func setCaptureFlash(_ on: Bool) {
        if captureFlash, !on { visionMonitor?.lightWentOff() }
        captureFlash = on
        refreshBrightness()
    }
    /// Each look of an until-clear clip: every tripwire ready to fire again, the motion and camera tripwires measuring from
    /// where things are now and not from where they were at arming, and Sound from the level it has adapted to. A phone left
    /// in a new pose, a scene that changed and stayed changed, or a room at a level Sound has taken in is quiet
    /// (it tripped at every look, and the clip ran to its ceiling with nothing moving). A sound above the bar
    /// still holds the clip open, up to that ceiling: something is audibly going on. The trigger has fired by now, and the
    /// response's end moves the same baselines (`resetForTheNextTrip`), so a slow mover hides nothing: the armed watch trips on it afresh.
    /// During a noise's clip nothing has tripped: Sound alone is made ready, and the others stay as they are until something joins.
    func rearmTripwiresDuringCapture() {
        if tripResponder.isAnsweringANoiseAlone { return tripRebaselineSensor(.audio) }
        for (_, m) in monitors where m.isEnabled { m.rearmAndRebaseline() }
    }
    func suppressVision(for seconds: TimeInterval) { visionMonitor?.suppress(for: seconds) }
    func captureLampWentOff() { visionMonitor?.lightWentOff() }
    /// A capture let the camera go: the arm's line about a capture whose time ran out goes (a notice that replaced it
    /// stays), and the camera is decided once.
    func captureCameraBecameAvailable() {
        clearCaptureNotice(matching: Self.stuckCameraLine)
        noteThatACaptureLetTheCameraGo()
        objectWillChange.send()   // Settings' Capture row reads whether the camera is held
        decideCameraAtRelease()
    }
    /// A capture's time ran out and it still has the camera: Vision's outage once the threshold passes, and Sound's where it has the
    /// microphone, both until it lets go.
    func captureCameraQuarantined() {
        noteCameraStoodDown()
        noteVisionAwaitsTheCamera(.captureKeepsTheCamera)
        // Not under the siren, which has the audio: Sound starts again as it ends, and its own clock with it.
        if audioPausedForCapture, !audioPausedForSiren { (monitors[.audio] as? AudioMonitor)?.captureKeepsTheMicrophone() }
        objectWillChange.send()   // as at its release: Settings may be open as the camera gets stuck
    }
    /// A two-camera start failed: this visit's of Test Sensors while it is open, the armed session's otherwise.
    func noteBothCamerasFailed() {
        if testSensorsVisit == nil { tally.bothCamerasFailed = true } else { testSensorsVisit?.bothCamerasFailed = true }
    }

    /// The arm's line when the camera is still held by an earlier capture whose time ran out.
    static let stuckCameraLine = "Camera unavailable - an earlier capture has not finished, so photos and clips will fail. Close Malinois from the app switcher and open it again."
    /// The notice of the engine's fallback to the front camera after a failed Both, written in
    /// this one place. A capture's own fallback keeps its words, which
    /// point at the event it made (`EvidenceCapturePipeline`); an engine warm-up makes no event.
    static let bothFallbackNotice = "Rear camera unavailable - photos and clips may come from the front camera only."

    func clearCaptureNotice(matching notice: String) {
        if cameraNotice == notice { cameraNotice = nil }
    }
    func report(cameraNotice notice: String?) {
        // A capture that finishes after the disarm must not leave a warning on the disarmed
        // Home: only the next arm would have cleared it. Clearing (nil) always
        // passes; a new notice needs a live session, like the trip responder's session-event handlers.
        guard notice == nil || countdownHasBegun else { return }
        cameraNotice = notice
        // A capture-failure notice replaces the interruption text and must outlive the
        // interruption's end (ADR 0008 §4).
        tripResponder.noteCaptureNoticeReplacedInterruption()
    }
}

#if DEBUG
extension MonitoringEngine {
    /// Drives one real upload completion without cloud networking or sweep scheduling delays.
    func uploadSnapshotForTesting(_ event: Event, throughSweep: Bool) async {
        if throughSweep { _ = await sweepUpload(event, disarmSignal: false) } else {
            await exfiltrate(event, as: .ofATrip(after: alarm.haveRunOut(at: lapseNow)))
        }
    }

    /// Test-only: swap one tripwire for a fake so a test can watch the
    /// engine start and stop it — the real monitors want hardware the simulator does not have.
    /// Compiled out of Release, so no shipped path can consult it.
    func replaceMonitorForTesting(_ monitor: SensorMonitor) {
        monitors[monitor.type] = monitor
        monitor.onTrip = { [weak self] type in self?.handleTrip(type) }
    }

    /// Test-only: the tripwire the engine built, so a test can check how it is wired.
    func monitorForTesting(_ type: SensorType) -> SensorMonitor? { monitors[type] }

    /// Test-only: drives the connectivity monitor by hand, so a test can take the
    /// engine offline at a chosen moment — the simulator's own path never drops. See
    /// `ConnectivityMonitor.simulateForTesting(online:)`.
    func simulateConnectivityForTesting(online: Bool) {
        connectivity.simulateForTesting(online: online)
    }

    func forgetTheNetworksFirstReportForTesting() { connectivity.forgetTheFirstReportForTesting() }

    /// As its timer runs out.
    func networkHasBeenGoneForLongForTesting() { theNetworkHasBeenGoneForLong() }

    /// Drives the real optional cadence paths without waiting for their long monitoring timers.
    func captureCadenceForTesting(blackout: Bool) async {
        if blackout {
            await captureBlackoutEvidence(for: logBlackoutRecord(), of: alarm.up?.number, in: armSession)
        } else {
            await captureFloodEvidence([.motion])
        }
    }

}
#endif

/// What the evidence capture did in one alert: whether a capture of the alert's saved its photo or
/// clip, and whether one failed. Home's siren notice says the alert and evidence capture ran normally only when one saved
/// and none failed; an alert that made no capture (the camera off, a signal loss with no frame) says nothing of it.
struct AlertCaptures: Equatable {
    /// What one capture came to: saved with no camera missing, failed (no photo or clip, or a camera missing), or none
    /// made (the camera off).
    enum Outcome: Equatable, Sendable { case saved, failed, none }

    private(set) var saved = false
    private(set) var failed = false

    var ranNormally: Bool { saved && !failed }

    mutating func note(_ outcome: Outcome) {
        switch outcome {
        case .saved: saved = true
        case .failed: failed = true
        case .none: break
        }
    }

    /// Another record's captures, joined to this one's.
    mutating func merge(_ other: AlertCaptures) {
        saved = saved || other.saved
        failed = failed || other.failed
    }
}

/// Every duration the engine schedules against, in one place (the
/// timing seam). `.production` is what ships and what the app passes by default; the
/// characterization tests inject a compressed copy so a full arm → trip → capture → disarm
/// cycle runs in well under a second instead of the ~6 s the real calibration and review
/// take. The values are the constants the engine has always used — moved, not changed — and
/// the comments beside their engine or component timing adapters explain why each number
/// is what it is.
struct EngineTiming: Sendable {
    var calibrationDuration: TimeInterval = 3.0
    var correlationWindow: TimeInterval = 2.0
    var refractorySweepInterval: TimeInterval = 0.5
    var autoExposureSettle: TimeInterval = 0.5
    var blackoutDebounce: TimeInterval = 30
    var stationaryWindow: TimeInterval = 10
    var cameraStandbyDelay: TimeInterval = 2
    /// How long a tripwire's stop lasts before it is an outage: Sound's 30 s, for Vision.
    var tripwireOutageThreshold: TimeInterval = 30
    var floodWindow: TimeInterval = 60
    var sustainedIdleClear: TimeInterval = 30
    var floodCaptureInterval: TimeInterval = 20
    /// How long a flood's count waits at least from one send to iCloud to the next while it lasts.
    var floodSendInterval: TimeInterval = 20
    var disarmEntryTimeout: TimeInterval = 30
    var disarmEntryCeiling: TimeInterval = 120
    var disarmCandidateWindow: TimeInterval = 8
    var disarmActivityGrace: TimeInterval = 20
    /// The longest a fresh warning waits after the PIN pad opened, whatever keys are pressed.
    var disarmWarningCap: TimeInterval = 30
    var alertDuration: TimeInterval = 8
    /// How long the network's alarm lasts from its start, whatever comes meanwhile.
    var networkAlarmDuration: TimeInterval = 120
    /// Disarmed under Guided Access, how long the screen stays on after Guided Access
    /// starts, a disarm or a cancelled countdown, or the app's return to the screen. Ten minutes
    /// covers setting the phone up and arming; a phone left in Guided Access still sleeps.
    var guidedAccessScreenHold: TimeInterval = 600
    /// ADR 0050's decision 8: how long "Before you arm" waits without a touch before
    /// the arm is cancelled back to Home. A minute: enough to read it, and scrolling counts as a touch.
    var firstArmBriefingTimeout: TimeInterval = 60
    /// How long the first arming screen, the one with Start countdown, waits without a touch before Malinois goes back to Home (ADR 0050).
    var firstArmingScreenTimeout: TimeInterval = 300
    /// How long the Event Log and Settings stay open without a touch (ADR 0149).
    var openScreenTimeout: TimeInterval = 60
    /// How long the siren waits for the camera to release the microphone before sounding anyway
    /// (MonitoringEngine+SirenMicRelease.swift). The release is queued work that may never run (ADR 0038).
    var sirenMicReleaseWait: TimeInterval = 1.5
    /// The "calibration complete" card's dwell before the screen goes covert.
    /// The "Calibrated" card: 6 s (2 s before). The sensors are live for the
    /// whole review and a trip goes covert at once, so the only cost is a lit screen a few
    /// seconds longer after the countdown.
    var calibrationReview: TimeInterval = 6.0
    /// Exposure settle after a camera reconfigure (a lens change or a cold start).
    var reconfigureSettle: TimeInterval = 0.8
    /// Screen-flash settle before a front still.
    var flashSettle: TimeInterval = 0.35
    /// Until-clear: the quiet period that ends the clip, its ceiling, and its poll cadence.
    var untilClearIdle: TimeInterval = 5
    var untilClearMax: TimeInterval = 120
    var untilClearPoll: TimeInterval = 0.4
    /// How long an Until clear clip records before Alert mode's first warning: as long as the default 3-second
    /// clip, instead of the whole clip, up to `untilClearMax`.
    var untilClearWarningAfter: TimeInterval = 3
    /// How long a camera warm-up may take before the caller stops waiting. Generous — a cold
    /// start takes ~0.5–2 s — because a false timeout costs one capture, while no bound at
    /// all wedges the capture: `AVCaptureSession.startRunning()` can block indefinitely,
    /// and an awaited warm-up hanging on the trigger path left the engine's trigger-handling
    /// flag stuck — detection dead until disarm, with nothing logged.
    var warmUpDeadline: TimeInterval = 8
    /// Whole-attempt allowance after setup/recording for light queries, capture, finalization and inspection.
    var captureFinalizationDeadline: TimeInterval = 12
    /// How long after an interruption-class capture failure its one retry may still
    /// run once the interruption ends; a wrong PIN's, once the capture that had the camera is over.
    var captureRetryWindow: TimeInterval = 120
    /// Repeats of a camera runtime error inside this window are the same storm.
    var cameraErrorDebounce: TimeInterval = 60
    /// The pending sweep's wait between passes after a throttle or an outage — never
    /// shorter than the floor, never longer than the ceiling, whatever the server suggested.
    var sweepWaitFloor: TimeInterval = 2
    var sweepWaitCeiling: TimeInterval = 120
    /// The heartbeat's interval while a watch is live (five
    /// minutes: a longer silence shows, and twelve small beats an hour cost little).
    var heartbeatInterval: TimeInterval = 300

    static let production = EngineTiming()
}

// MARK: - Current watch facts and actions for cloud coordination

/// Narrow weak-host boundary. Same-file conformance can update private-set UI properties directly.
extension MonitoringEngine: MonitoringCloudHost {
    var cloudHostState: MonitoringState { state }
    var cloudHostSessionPhase: SessionPhase { sessionPhase }
    var cloudHostArmedSince: Date? { armedSince }
    var cloudHostIsCharging: Bool { isCharging }
    var cloudHostLiveFloodAnchorID: UUID? { liveFloodAnchorID }
    func cloudEventCountDidChange(to count: Int) {
        eventCount = count
        noteOtherDevices()
    }
    func cloudShown(_ send: FailedSend) -> Shown { shown(.aSendFailed(send)) }
    func cloudCarryOut(_ shown: Shown) { carryOut(shown) }
    var cloudHostLiveArmedSessionName: String? { liveArmedSession == nil ? nil : armedSessionName }
    func cloudRefreshNotificationHealth() async { await refreshNotificationHealth() }
    func cloudRecordBackupChange(_ kind: StatusKind) { _ = logStateChange(kind) }
    func cloudLogStatusEntry(_ kind: StatusKind, id: UUID, armedSession: String) {
        _ = logStateChange(kind, id: id, armedSession: armedSession)
    }
    func cloudWriteOwedReinstallRecord() { writeOwedReinstallRecord() }
    func cloudHostArmedCheck() { runArmedCheck() }
}

// MARK: - Current watch facts and physical actions for trip coordination

extension MonitoringEngine: MonitoringTripHost {
    func tripSituation() -> Situation { situation() }
    var tripAlarmsRunOut: Int { alarm.haveRunOut(at: lapseNow) }
    var tripState: MonitoringState { state }
    var tripSession: Int { armSession }
    var tripDryRunActive: Bool { dryRunActive }
    var tripCameraShouldBeWarm: Bool { cameraShouldBeWarm }

    /// The original dry-run path consumes a trip before motion bookkeeping or any armed-state guard.
    func tripConsumeDryRun(_ sensor: SensorType) -> Bool {
        if dryRunActive {
            dryRunTrips[sensor] = Date()
            dryRunCounts[sensor, default: 0] += 1
            monitors[sensor]?.rearm()
            return true
        }
        return false
    }
    func tripNoteMotion() { tally.lastMotionTrip = lapseNow }
    /// The readings a record of this armed session takes from `sensor`'s monitor: none from a tripwire off for the
    /// session, whatever its monitor holds, and none of Vision's while Vision is out or has not been watching:
    /// those its monitor holds are from before, however long ago. Every record writer
    /// reads them here.
    func tripRecentTrace(for sensor: SensorType) -> [Double]? {
        monitors[sensor].map { $0.isEnabled && (sensor != .vision || visionIsWatching) ? $0.recentTrace() : [] }
    }
    /// Whether Vision watches at this moment: it is on for the armed session, has judged a picture in it, and isn't out since. The wait for the camera's first
    /// picture, which follows each photo, is no outage before its time is over (`VisionWatch.isOut`).
    var visionIsWatching: Bool { monitors[.vision]?.isEnabled == true && outages.vision.hasCompared && !outages.vision.isOut(at: outageNow()) }
    /// The same for a movement, after which Vision takes what its camera faces as the normal view: that goes for the moment too in which the camera starts again, as after
    /// each photo and clip, until its threshold makes it an outage.
    func tripVisionIsWatching() -> Bool {
        if visionIsWatching { return true }
        guard monitors[.vision]?.isEnabled == true, outages.vision.hasCompared, case .expected(let wait) = outages.vision.state else { return false }
        return [.notStarted, .captureStuck, .noPictures].contains(wait.cause)
    }
    /// Every monitor's readings emptied, at each start of Test sensors and of each arm's calibration:
    /// a record carries only its own armed session's.
    func clearMonitorReadings() {
        for (_, m) in monitors { m.clearReadings() }
    }
    func tripTakeVisionReferenceStill() -> VisionStill? { visionMonitor?.takeTripStill() }
    func tripRearmSensor(_ sensor: SensorType) { monitors[sensor]?.rearm() }
    func tripRebaselineEnabledSensors() {
        for (_, m) in monitors where m.isEnabled { m.rearmAndRebaseline() }
    }
    func tripRebaselineSensor(_ sensor: SensorType) { monitors[sensor]?.rearmAndRebaseline() }
    func tripGoCovert() { goCovert() }
    func tripRespond() -> Int? {
        guard let session = armedSession.respond().admitted else { return nil }
        moveCompleted(.respond)
        return session
    }
    func tripStampTrigger(at date: Date) { lastTriggerDate = date }
    func tripPublishEventCount(_ count: Int) { eventCount = count }
    func tripNoteCandidateEvent(_ id: UUID) { disarmEntry.noteCandidateEvent(id) }
    func tripNoteWrongPIN() { disarmEntry.noteWrongPIN() }
    func tripFilesStayOnThisPhone(_ armedSession: String?) -> Bool? { filesStayOnThisPhone(session: armedSession) }
    func tripNoteMarkedEvent(_ event: Event) { noteMarkedEvent(event) }
    func tripMayReturn(after session: Int) -> Bool { armedSession.refusalToReturn(after: session) == nil }
    func tripReturnToWatching(after session: Int) {
        guard armedSession.returnToWatching(after: session).admitted != nil else { return }
        moveCompleted(.returnToWatching)
    }
    func tripRecheckBlackout(afterANoise: Bool) { recheckBlackoutOnReturnToArmed(afterANoise: afterANoise) }
    func tripShow(_ moment: ShownMoment, capture: AlertCaptures.Outcome?) {
        var captures = AlertCaptures()
        if let capture { captures.note(capture) }
        carryOut(shown(moment), capture: captures)
    }
    /// Under a warning only for somebody at the phone: a noise can keep a flood, and the warning, going all night, with a photo every
    /// 20 seconds, and the room would flash white with each. With no warning up, as in Stealth, always: that photo can be the only
    /// picture of somebody who is in the room and touches nothing.
    func tripLightsAFloodsPhoto(handled: Bool) -> Bool { handled || !alertActive }
    /// A signal loss's frame, taken: noted for its alert while that alert is still under way.
    func tripNoteSignalLossFrame(saved: Bool, alarm number: Int?) {
        guard let number, alarm.up?.number == number else { return }   // a later loss's alarm is not told of it
        var itsPhoto = AlertCaptures()
        itsPhoto.note(saved ? .saved : .failed)
        alarm.note(itsPhoto)
    }
    func tripDecideCameraAtRelease() { decideCameraAtRelease() }
    func tripWarmActiveCamera() { warmActiveCamera() }
    func tripNoteVisionAwaitsTheCamera() { noteVisionAwaitsTheCamera() }
    var tripSessionPhase: SessionPhase { sessionPhase }
    func tripSetCameraNotice(_ notice: String?) { cameraNotice = notice }
    func tripClearCameraNotice(matching notice: String) { clearCaptureNotice(matching: notice) }
    func tripReportCaptureNotice(_ notice: String?) { report(cameraNotice: notice) }
    /// The camera's error, reported a step before this runs: named for the session live when it was reported, which
    /// the report carries (ADR 0095's decision 3); with none carried, as written now.
    func tripLogCameraError() { _ = logStateChange(.fixed(.cameraError), armedSession: LateReport.cameraReportedIn) }
    var tripArmedSessionName: String { armedSessionName }
}

// MARK: - Current watch facts and physical actions for arming

extension MonitoringEngine: MonitoringArmingHost {
    var armingSession: ArmedSession { armedSession }
    var armingGuidedAccessEnabled: Bool { guidedAccessEnabled }
    var armingDryRunActive: Bool { dryRunActive }
    func armingStopDryRun() { stopDryRun() }
    func armingRefreshGuidedAccess() { refreshGuidedAccess() }
    func armingRefreshSirenVolumeWarning() { refreshSirenVolumeWarning() }
    func armingRefreshIdleTimer() { refreshIdleTimer() }
    func armingSetDevicePasscodeMissing(_ missing: Bool) { devicePasscodeMissing = missing }
    var armingArmAnywayAsked: Bool { armAnywayAsked }
    func armingSetArmAnywayAsked(_ asked: Bool) { armAnywayAsked = asked }
    var armingArmAnywayRisks: ArmCheck.Risks { armAnywayRisks }
    func armingAskArmAnyway(about risks: ArmCheck.Risks) { (armAnywayRisks, armAnywayAsked) = (risks, true) }
    /// The original physical preparation, before the flow evaluates the first-arm lift. `origin`: only the owner's own ARM
    /// tap ends Home's line that an armed session was interrupted.
    func armingStartHasLooked() -> Bool {
        if !startHasLooked { runDeferredRecovery(appIsActive: true) }   // whoever taps ARM has Malinois on the screen
        return startHasLooked
    }
    func armingPrepareWatch(origin: ArmOrigin) {
        ratingRequestPending = false   // a rating request still waiting was for the calm watch before
        recordProtectionChanges()             // A change is on the record before the session starts
        // The clip-audio decision must reach the camera on EVERY arm, not only when the
        // readiness policy pre-warms it: on battery with Auto readiness the camera cold-starts
        // at the trigger, and 1.3 (40) left the mic off there.
        camera.clipAudio = Self.clipAudioAllowed(setting: settings.clipAudio,
                                                 micGranted: camera.microphonePermission == .granted)
        if origin == .ownerTap {   // the owner's own arm, never the automatic re-arm the recovery starts
            recoveredInterruptedSession = false
            UserDefaults.standard.removeObject(forKey: Self.interruptedSessionNoticeKey)
            interruptedSessionRecord = nil   // and the record it named
            UserDefaults.standard.removeObject(forKey: Self.interruptedSessionRecordKey)
        }
        armICloudChecks = nil   // an earlier arm's checks say nothing of this one's
        iCloudCheckFailedAtArm = false
        reArmSkipped = false                  // and the skipped re-arm's, saved one included
        UserDefaults.standard.removeObject(forKey: Self.reArmSkippedNoticeKey)
        visionTapUnavailable = false          // last session's verdict on the tap is not this session's
        cloudCoordinator.resetWatchNotices()   // a new watch gets fresh cloud notices; an iCloud refusal stays (ADR 0101)
        sliderSeen = nil                      // an earlier arm's
        refreshSirenVolumeWarning()
        refreshFreeStorage()                  // the arm check's storage line (ADR 0101)
        refreshDeviceName()
        refreshGuidedAccess()
        assistiveTouchWasOff = guidedAccessEnabled && !assistiveFeatures.assistiveTouch   // for this arm, with none owed
        assistiveEntriesOwed = []
        // The attempt begins here, after everything above that is still asked of a disarmed phone, with its counts afresh and the
        // display's brightness as it is NOW, while the owner is holding the phone and looking at it — this is the level they
        // actually chose.
        //
        // It used to be sampled at go-live instead, by which time the phone has been lying
        // face down through the countdown and calibration. Face down covers the ambient light
        // sensor, so iOS auto-brightness has already driven the display to near-minimum, and
        // that minimum got recorded as "the user's level" and faithfully restored on disarm —
        // a phone that came back from a watch with the screen almost black.
        coveredScreen.count = 0               // and the other screens over it
        tally = SessionTally()
        armedSession.begin(origin: origin, brightness: displayBrightness)
        readHowThePhoneLies()                 // for Auto, before the camera's first lens
        lookForMotionReadings()               // the arming list's line when none come
        if origin == .ownerTap { eventStore.saveForTheArm() }   // so that Start countdown can ask; after the tap's own entries
    }

    /// What the armed session being prepared needs, or, while disarmed, the next one.
    var armNeeds: ArmNeeds {
        ArmNeeds.forArm(settings: settings, multiCam: camera.supportsMultiCam, cameraAllowed: camera.videoPermission == .authorized)
    }

    /// The boxes and the unanswered lines, from the arm's needs: a box only where the owner's own ARM
    /// tap's question was stopped by Guided Access, so an automatic re-arm, which asked nothing, gets none; and a line for
    /// a camera or microphone this arm needs that iOS has not been asked about, its step the screen's own.
    private func refreshPermissionQuestions(origin: ArmOrigin) {
        let needs = armNeeds
        let ownTap = origin == .ownerTap
        let micUnasked = camera.microphonePermission == .undetermined
        cameraAskBlockedByGuidedAccess = ownTap && Self.cameraAskBlocked(guidedAccessOn: guidedAccessEnabled,
                                                                         cameraNeeded: needs.camera,
                                                                         undetermined: camera.videoPermission == .notDetermined)
        micAskBlockedByGuidedAccess = ownTap && guidedAccessEnabled && micUnasked ? needs.micClause : nil
        cameraUnanswered = needs.camera && camera.videoPermission == .notDetermined
        micUnanswered = micUnasked ? needs.micClause : nil
    }
    /// Home's unanswered lines after the owner may have answered iOS, or switched off what needed the camera or the
    /// microphone: while disarmed, a line goes once its permission has an answer or the next
    /// arm would not need it, the microphone's clause follows what still needs it, and none is added (only an arm does
    /// that).
    func refreshUnansweredPermissions() {
        guard !isUnderWay else { return }
        let needs = armNeeds
        if cameraUnanswered { cameraUnanswered = needs.camera && camera.videoPermission == .notDetermined }
        if micUnanswered != nil { micUnanswered = camera.microphonePermission == .undetermined ? needs.micClause : nil }
    }
    /// The owner's ARM tap's check of iCloud, which the warm-up starts with its lease;
    /// none for the automatic re-arm.
    private func iCloudCheck(for origin: ArmOrigin, generation: Int) -> (@MainActor (CloudEnrollment.Lease) -> Void)? {
        guard origin == .ownerTap else { return nil }
        return { [weak self] lease in
            guard let self else { return }
            armICloudSavesMade.insert(generation)   // made: counted until it answers
            noteArmICloudSaveCheck(generation, out: true)   // out until it answers
            cloudCoordinator.checkICloudTakesASave(lease: lease) { [weak self] answer in
                self?.noteArmICloudSaveCheck(generation, out: false, failed: answer.failedUnnamed)
            }
        }
    }

    /// The original physical setup after the lift choice, including root-owned finite cloud/health work.
    func armingPresentGuidedAccessCheck(origin: ArmOrigin) {
        // Know the charging state so the camera-readiness policy is correct from the
        // very first pre-warm decision (and stays live via the battery observer).
        UIDevice.current.isBatteryMonitoringEnabled = true
        isCharging = chargingNow
        // Hold the device awake for the WHOLE arming flow, not just once armed.
        //
        // The owner is told to set the phone down and leave it — that is what the grace
        // countdown exists for, and face down on a desk is the ordinary gesture. There are no
        // touches then, so iOS auto-lock ran out, the device locked, the app suspended, and
        // calibration stopped partway through. Picking the phone up resumed it mid-stride.
        // The countdown itself is driven by a clock and self-corrects, but calibration is
        // sampled continuously and cannot be: it needs the process alive.
        //
        // The failure mode is the one this app exists to avoid — the owner walks away
        // believing the watch started, and it did not. Guided Access does not prevent it: it
        // locks the app to the foreground, not the display on. (Reported on device 2026-08-26.)
        refreshIdleTimer()
        // Warm CloudKit while the user reads; sets up the cross-device push subscriptions while the
        // owner's choice, asked again after each wait, wants them, and never removes them.
        alertSetupOwed = false   // this arm's setup answers for itself (ADR 0100's decision 3)
        let generation = beginAlertSetup()
        // The owner's ARM tap's checks, out from here until each answers: "Checking iCloud…".
        if origin == .ownerTap {
            armICloudChecks = ArmICloudChecks(generation: generation)
            // Counted across arms from the account lookup's start: a cancelled tap's lookup can still make its save.
            armICloudSavesOut.insert(generation)
        }
        // As for the refresh on a returning connection: the callback holds the engine weakly, the task the cloud
        // and, weakly, the engine, which notes whether the setup is still owed.
        let alertsWanted: @MainActor () -> Bool = { [weak self] in self?.alertSubscriptionWanted ?? false }
        // The owner's ARM tap checks that iCloud takes a save, as soon as the lookup answers, whatever the alerts
        // switch says; the automatic re-arm checks nothing.
        let checkICloud = iCloudCheck(for: origin, generation: generation)
        Task { [cloud, weak self] in
            let nothingOwed = await cloud.warmUp(alertsWanted: alertsWanted, onLease: checkICloud)
            self?.noteAlertSetup(generation, nothingOwed: nothingOwed)
            self?.noteArmICloudSetupAnswered(generation)
        }
        // Note up front if "Both" can't use multi-cam on this device.
        cameraNotice = (effectiveCameraPosition == .both && !camera.supportsMultiCam)
            ? Self.bothUnsupportedNotice
            : nil
        // The camera still held by an earlier capture whose time ran out:
        // every capture fails until its work returns or Malinois is opened again, so the arm says so. Its release clears
        // the line (`captureCameraBecameAvailable`).
        if capturePipeline.holdsExpiredCapture { cameraNotice = Self.stuckCameraLine }
        audioNotice = nil
        sirenNotice = nil
        alarm.forgetItsCaptures()
        networkLoss?.isAnEarlierSessions()
        refreshPermissionQuestions(origin: origin)
        refreshPermissionNotices()
        Task { await refreshNotificationHealth() }   // Before the owner walks away
        guard settings.isEnabled(.camera) else { return }
        // Battery saver — and Auto while on battery — skip the pre-warm and instead
        // cold-start the camera on a trigger (see EvidenceCapturePipeline.capture). Everything else keeps
        // the session warm so the first capture is instant.
        guard cameraShouldBeWarm else { return }
        warmActiveCamera()
    }
    func armingSetGuidedAccessLift(_ lifted: Bool) { armedSession.setGuidedAccessLift(lifted) }
    func armingStartCountdown(endsAt deadline: ContinuousClock.Instant) -> Bool {
        guard armedSession.startCountdown(endsAt: deadline).admitted != nil else { return false }
        saved.countdownBegan()
        noteGuidedAccessWhileArming()
        // Guided Access started since the ARM tap: iOS has an answer for AssistiveTouch from here.
        if guidedAccessEnabled, !assistiveFeatures.assistiveTouch { assistiveTouchWasOff = true }
        handleBatteryStateChange(charging: chargingNow)   // iOS tells nothing of one that came or went while Malinois was off the screen
        visionToWatchAtTheCountdown = visionTapWanted && cameraShouldBeWarm && camera.videoPermission == .authorized
        tally.theListSaidLowVolume = sirenVolumeLow && sirenVolumeNotKnown == nil && !armWasAutoRecovered   // where it is not known, the list says that instead
        return true
    }
    func armingStartCalibrating(after deadline: ContinuousClock.Instant) -> Int? {
        armedSession.startCalibrating(after: deadline, now: lapseNow).admitted
    }
    func armingLeave() -> Bool { armedSession.leave(at: .init(date: Date(), instant: lapseNow)).admitted != nil }
    func armingComeBack() -> ArmedSession.Return? { armedSession.comeBack(at: lapseNow).admitted }
    func armingRecordThatItStaysDisarmed() { recordThatItStaysDisarmed() }
    func armingAbandonMonitorCalibration() {
        for (_, m) in monitors where m.isEnabled && m.requiresCalibration { m.stop() }
    }
    func armingBeginMonitorCalibration() {
        clearMonitorReadings()
        applyEnabledAndSensitivity()

        // Begin calibration on monitors that need it.
        for (_, m) in monitors where m.isEnabled && m.requiresCalibration {
            m.beginCalibration()
        }

    }
    func armingFinishMonitorCalibration() {
        for (_, m) in monitors where m.isEnabled && m.requiresCalibration {
            m.endCalibration()
        }
        lastCalibration = makeCalibrationSummary()
    }
    func armingStartWatching(run: Int) { startWatching(run: run) }
    func armingGoCovert() {
        guard armedSession.goCovert().admitted != nil else { return }
        engageCovertScreen()
        theScreenWentDark()   // where a trip ended the card, its photo's longer pause stands
        recheckBlackoutOnReturnToArmed()   // a path lost during the review
        moveCompleted(.goCovert)
    }
    func armingDisarm() { disarm() }
    func armingMoveCompleted(_ move: ArmedMove) { moveCompleted(move) }
    @discardableResult func armingLogStateChange(_ kind: StatusKind) -> Event { logStateChange(kind) }
}
