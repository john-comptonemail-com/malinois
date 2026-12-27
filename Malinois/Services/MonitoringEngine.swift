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
        case .blackout: return "SIGNAL INTERFERENCE DETECTED\nTHIS DEVICE IS PROTECTED"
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
            // A countdown ends a test (GPT-6-m2.8), and its sending at once: the minute since the tap still counts
            // (GPT-6-m3.10).
            if state == .arming || state == .armed, testAlertAttempt != nil {
                testAlertAttempt = nil
                testAlertSending = false
            }
            #if DEBUG
            if !armedSession.looksTheSame(as: oldValue) { armedSessionToldForTesting.send(armedSession) }
            #endif
            refreshCoverTouches()   // BACKLOG 290
        }
    }
    /// The protection settings whose change has its entry in memory alone, the log not saved yet (`recordProtectionChanges`).
    var protectionAwaitingTheLog: ProtectionSettings?
    /// What the armed session has counted and written once: made afresh by each arm. Not published, as no screen shows it.
    var tally = SessionTally()
    @Published private(set) var guidedAccessEnabled: Bool = UIAccessibility.isGuidedAccessEnabled {
        didSet {
            // On while disarmed, the screen stays on a while; off, it may sleep at once (item 92).
            if guidedAccessEnabled != oldValue { resetGuidedAccessScreenHold() }
            noteGuidedAccessChange(from: oldValue, to: guidedAccessEnabled)   // ended during a watch: a record (item 153)
        }
    }

    /// Whether this iPhone has no device passcode (1.8.2's step 34, item 155's F3): a forced restart then opens it and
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
    /// `cameraNotice`, surfaced on Home (F7).
    @Published private(set) var audioNotice: String?

    /// Set when an alert ended with the siren asked for, never sounding and failing to start (eighth-review M5; BACKLOG
    /// 276's f5w2 to f5w5): Home's notice once the owner is back, in the words for a known cause or without one, its
    /// second sentence only when that alert's evidence capture ran normally (f5v4). It follows the last alert: gone when a
    /// later alert's siren has sounded (f5v3), and at the next arm.
    @Published private(set) var sirenNotice: String?
    /// Home's siren notice when the cause is known: every failed start was iOS refusing the audio (the words of 1.15).
    nonisolated static let sirenNoticeWithCause = "The siren couldn't sound during the last alert - the audio output was held (a call or another app). The alert and evidence capture ran normally."
    /// Home's siren notice when the cause is not known (BACKLOG 276's f5w5; the owner, 2026-12-16: "yes, words approved").
    nonisolated static let sirenNoticeNoCause = "The siren couldn't sound during the last alert. The alert and evidence capture ran normally."
    /// The two notices' first sentences alone, for an alert whose evidence capture did not run normally or made none: the
    /// second says it ran normally (BACKLOG 276's f5v4).
    nonisolated static let sirenNoticeWithCauseAlone = "The siren couldn't sound during the last alert - the audio output was held (a call or another app)."
    nonisolated static let sirenNoticeNoCauseAlone = "The siren couldn't sound during the last alert."
    /// The interruption's record that Home's line names (BACKLOG 276's f5w6): the recovery's own record, or the lapse
    /// logged as the armed session went to the background; saved beside the line until the owner's own ARM tap. Home
    /// says "The Event Log has the record." only while the log has it.
    @Published private(set) var interruptedSessionRecord: UUID?

    /// TAKES the siren's record of the alert just ended (BACKLOG 276's f5w2 to f5w5), at each of its ends: its own time
    /// (`endWhatIsUp`), the disarm and the network's return, before the siren stops, with the
    /// alert's record of its evidence capture (f5v4). An alert in which the siren was asked for, never played and failed
    /// to start, however few its tries, sets Home's notice and writes a quiet entry, which outlives the notice
    /// (mythos-14); at a disarm the entry comes before "disarmed". Each names the cause only when it is known (f5w5), and
    /// the notice says the capture ran normally only when it did (f5v4). An alert whose siren sounded takes an earlier
    /// alert's notice away: it follows the last alert (f5v3); a disarm with no alert under way leaves it. Taking it (SR-1)
    /// leaves no alert's silence to a later one. `ended`: the alarm just over, nil where none was up.
    func noteSirenOutcome(of ended: Alarm.Current?) {
        let captures = ended?.captures ?? AlertCaptures()
        switch siren.takeAlertOutcome() {
        case .nothing:
            return
        case .sounded:
            sirenNotice = nil
        case .didNotSound(let causeKnown):
            sirenNotice = Self.sirenNotice(causeKnown: causeKnown, captureRanNormally: captures.ranNormally)
            logStateChange(causeKnown ? Event.sirenNotSoundedKind : Event.sirenNotSoundedNoCauseKind)
        }
    }

    /// Pure (unit-tested): Home's siren notice for an alert whose siren did not sound, with or without its cause (f5w5),
    /// its second sentence, that the alert and evidence capture ran normally, only when the capture did (f5v4).
    nonisolated static func sirenNotice(causeKnown: Bool, captureRanNormally: Bool) -> String {
        switch (causeKnown, captureRanNormally) {
        case (true, true): sirenNoticeWithCause
        case (true, false): sirenNoticeWithCauseAlone
        case (false, true): sirenNoticeNoCause
        case (false, false): sirenNoticeNoCauseAlone
        }
    }

    /// Cross-device alerts can be silently impossible on THIS device — Notifications denied
    /// for the app, or APNs registration failed — while Home still says "iCloud ready"
    /// (34.H7). Surfaced beside the camera/mic notices; nil when healthy or when the
    /// feature isn't in play. Made from what iOS said at the last refresh with the alerts switch and the plan as they
    /// are now, so a change in Settings shows at once (gpt-6.2-astra-m.14).
    var notificationNotice: String? {
        Self.notificationNotice(authDenied: notificationFacts.authDenied,
                                registrationFailed: notificationFacts.registrationFailed,
                                notifyOtherDevices: settings.notifyOtherDevices, pro: entitlements.proActive,
                                timeSensitiveOff: notificationFacts.timeSensitiveOff,
                                scheduledSummary: notificationFacts.scheduledSummary,
                                soundsOff: notificationFacts.soundsOff, shownNowhere: notificationFacts.shownNowhere)
    }
    /// What iOS said of this device's notifications at the last refresh (`refreshNotificationHealth`).
    @Published private(set) var notificationFacts = NotificationFacts()
    /// Whether iOS has been asked for them in this run: before that, Settings says nothing of them (full-118).
    private(set) var notificationsRead = false
    /// Home offers the notifications prompt while this is true (item 69): a device that will
    /// receive cross-device alerts, and iOS has never been asked. Made from what iOS said at the last refresh with the
    /// switch, the plan and the account as they are now (GPT-6-m2.13). The cheap conditions first: the enrollment's file
    /// and the event log are read only when they decide, not each time Home is drawn (GPT-6-m3.17). Never under Guided
    /// Access, where iOS shows no permission question (ADR 0011): asked before anything else (GPT-6-m4.15).
    var notificationAskDue: Bool {
        guard !guidedAccessEnabled else { return false }
        let cheapOnesHold = Self.notificationAskIsDue(
            authUndetermined: notificationFacts.authUndetermined, notifyOtherDevices: settings.notifyOtherDevices,
            pro: entitlements.proActive, cloudReady: cloud.accountState.isReady,
            otherDeviceSeen: true,   // the rule with the costly conditions granted
            hidden: OnboardingState.notificationAskHidden)
        guard cheapOnesHold else { return false }
        return cloud.enrollment.enrolledAccount != nil || anotherDeviceSeen   // its durable grant (item 155's A11)
    }
    /// Whether another device's evidence has reached this log (`otherDeviceSeen`). It searches the log and reads this device's
    /// identifier: not for a screen to ask as it draws (`otherDeviceKnown` is Home's).
    var anotherDeviceSeen: Bool {
        #if DEBUG
        otherDeviceSearchesForTesting += 1
        #endif
        return Self.otherDeviceSeen(events: eventStore.events, thisDevice: DeviceInfo.name, thisDeviceID: DeviceIdentity.current())
    }
    /// `anotherDeviceSeen` as last asked, for Home's line, which is drawn often (full-45): asked where a record of
    /// another device can have come in, when the log is read and when a pull has added to it, and at each refresh of iOS's
    /// answers (`noteOtherDevices`).
    @Published private(set) var otherDeviceKnown = false
    private func noteOtherDevices() {
        let known = anotherDeviceSeen
        if known != otherDeviceKnown { otherDeviceKnown = known }
    }
    /// Whether this iPhone is signed in to another iCloud account than the one verified here (BACKLOG 290's number 24): what Home,
    /// Settings and the arming list say then. Not once iOS has no account, or a restricted one, which they say instead; still so while
    /// iOS calls the account temporarily unavailable or can't say (1.17's review by Mythos, finding 2). The arming list has a line on
    /// that state, which takes this one's place there (`ArmCheck.iCloudLines`).
    var anotherAccountSignedIn: Bool {
        cloud.enrollment.anotherAccountSeen && !cloud.accountState.isDefinitiveAbsence
    }
    /// Home makes Apple's rating request while this is true (BACKLOG 137; `MonitoringEngine+RatingRequest.swift`).
    @Published var ratingRequestPending = false
    /// The one-time Guided Access walkthrough is due or up, over Home, from the disarm that raised it until its button
    /// (`noteDisarmForWalkthrough`); `RootView` shows it.
    @Published var guidedAccessWalkthroughDue = false
    /// The arming screen says the camera could not be asked for because Guided Access was on
    /// (item 69, leg 11 on 40); computed at every arm, for the owner's own ARM tap only (BACKLOG 265's group 6, part 1 (c)).
    @Published private(set) var cameraAskBlockedByGuidedAccess = false
    /// The same for the microphone, with what needs it (W3); nil when its question was not stopped.
    @Published private(set) var micAskBlockedByGuidedAccess: MicClause?
    /// The camera this arm needs, unanswered by iOS (W5), and the microphone, with what needs it (W6); computed at every
    /// arm, and Home says them after it (part 1 (d)).
    @Published private(set) var cameraUnanswered = false
    @Published private(set) var micUnanswered: MicClause?

    /// iCloud's encrypted data was reset (34.H13): Apple purged the cloud copies, and this
    /// device is re-uploading what it still holds. Surfaced until the next arm.
    @Published private(set) var cloudResetNotice: String?

    /// iCloud REFUSED an evidence upload (quota, auth, schema, key reset) — the server
    /// answered, so it is not interference and must not siren (32.R1); it IS an owner
    /// problem, so Home says so. Cleared when an upload goes through; since 1.14 not at the arm, whose check shows it
    /// (ADR 0101; item 252's mythos-A4).
    @Published private(set) var cloudPushRefused = false
    /// The refusal was iCloud's answer that its storage is full (item 255's M4): Home and the arm check say so plainly
    /// (ADR 0101). Set and cleared with `cloudPushRefused`. The test's line that names a full iCloud goes with it
    /// (GPT-6-m4.4).
    @Published private(set) var cloudPushRefusedForQuota = false {
        didSet {
            if oldValue, !cloudPushRefusedForQuota, let line = testAlertLine, TestAlert.namesFullICloud(line) {
                testAlertLine = nil
            }
        }
    }
    /// Whether an event waits in the coordinator's list of refused files: a photo or clip iCloud refused after its record
    /// landed, until the event's own upload goes through in full or it leaves the log (BACKLOG 265's group 3, part 1;
    /// RULED 28 C). In memory: a relaunch forgets it.
    @Published private(set) var fileRefusalsPending = false
    /// Whether the refusal slot is named: a full iCloud's is the verified account's, so it is not named while iCloud says
    /// there is no account, and is named again when the account is back (GPT-6-m4.5).
    var slotRefusalShown: Bool {
        cloudPushRefused && !(cloudPushRefusedForQuota && ArmCheck.accountConfirmedAbsent(cloud.accountState))
    }
    /// Whether Home and the arm check show a refusal: the slot's, or a refused file's (BACKLOG 265's group 3, part 1).
    var cloudRefusalShown: Bool { slotRefusalShown || fileRefusalsPending }
    /// Whether the refusal shown names a full iCloud: only the slot's, never a refused file's, whose record reached iCloud
    /// and alerted the other devices (RULED 7 C). A full iCloud's line shows first; the general line once it clears.
    var cloudRefusalNamesFullICloud: Bool { cloudPushRefusedForQuota && slotRefusalShown }
    /// Home's refusal line, nil while none shows (BACKLOG 265's group 3, part 1).
    var uploadRefusalLine: String? {
        cloudRefusalShown ? HomeView.uploadRefusedLine(quota: cloudRefusalNamesFullICloud) : nil
    }

    /// Set at launch when a prior armed session didn't end cleanly (force-quit /
    /// crash): we recovered the screen brightness and kicked off a re-sync. Shown
    /// on Home, saved across relaunches, and cleared at the owner's own ARM tap, never by the automatic re-arm that
    /// follows the recovery (BACKLOG 276's mythos-12).
    @Published private(set) var recoveredInterruptedSession = false
    /// Set when the crash-loop guard declines an automatic re-arm (fable-3; item 132): Home says so. Cleared on the next arm.
    @Published private(set) var reArmSkipped = false
    /// The owner's ARM tap's iCloud checks are out, or an earlier ARM tap's test save is out or may still be made: the
    /// arming list says "Checking iCloud…" (BACKLOG 276's mythos-16, f5w1 and f5v1).
    @Published private(set) var iCloudCheckingAtArm = false
    /// Which arm's checks, and which of them is still out; nil at each arm until the owner's ARM tap on Pro begins them.
    var armICloudChecks: ArmICloudChecks? {
        didSet { refreshICloudCheckingAtArm() }
    }
    /// The owner's ARM taps whose test save is out or may still be made, by their arm's generation, across arms (BACKLOG
    /// 276's f5w1 and f5v1): each from its account lookup's start until the lookup ends with no save made or the save
    /// answers. An earlier arm's save, its arm cancelled or not, before or after its lookup answered, can still answer
    /// with a full iCloud, which shows at once, so no arm says "Nothing to fix." until every such tap is done.
    var armICloudSavesOut: Set<Int> = [] {
        didSet { refreshICloudCheckingAtArm() }
    }
    /// Those of them whose save has been made (f5v1): a tap whose lookup made none can make none once its warm-up is over.
    var armICloudSavesMade: Set<Int> = []

    private func refreshICloudCheckingAtArm() {
        let out = (armICloudChecks?.out ?? false) || !armICloudSavesOut.isEmpty
        if iCloudCheckingAtArm != out { iCloudCheckingAtArm = out }
    }
    /// A launch-time pull from iCloud is running (owner, 2026-09-04): Home says so, so an
    /// empty log on a fresh install reads as "still loading", not "gone". `currentLaunchPull`
    /// says whether it is a restore or a routine check.
    @Published private(set) var cloudRestoreInProgress = false
    /// What the running launch pull is doing, for Home's wording (owner, 2026-10-11): a restore
    /// only for an empty log or an owed restore, otherwise a routine check for new events.
    @Published private(set) var currentLaunchPull: LaunchPullKind = .checking
    /// How the last pull of the event log from iCloud went (item 227's Codex-1): Home and the Event Log say it.
    @Published private(set) var lastCloudPull: CloudPullOutcome?
    /// The parts of the one-time screen before the first arm while it shows (item 131); set only by
    /// `startCountdownTapped`, cleared by `acknowledgeFirstArmBriefing`, when an arm begins, and when its minute
    /// without a touch runs out (ADR 0050's decision 8); auto-lock and the minute follow it (`firstArmBriefingDidChange`).
    @Published var firstArmBriefing: FirstArmBriefing.Parts? { didSet { firstArmBriefingDidChange() } }

    /// Set at arm when a siren can sound in the armed session (Siren mode, or Alarm on suspected attack in any mode:
    /// ADR 0101) but the device's media volume is low — the siren plays at system volume and can't override the
    /// hardware buttons, so warn the owner while they can still turn it up (F-13). Surfaced in the arming screens'
    /// list.
    @Published private(set) var sirenVolumeLow = false
    /// The free storage the arm check reads (ADR 0101), at the ARM tap; nil when not read or the look failed.
    @Published private(set) var freeStorageBytes: Int64?
    /// Start countdown's second question, "Arm anyway", is up (ADR 0101): asked by the arming flow while the event log
    /// can't be saved, and cleared by either answer.
    @Published var armAnywayAsked = false

    /// What is up on the armed screen, and the warning that waits (BACKLOG 290; ADR 0126). It changes where `ResponseTable`'s answers are carried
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
    /// Test-only (BACKLOG 290): tells of the alarm each time the screens are told of it, once the change is made.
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
    /// straight to calibrating and learn garbage (BACKLOG 12). Nil once calibrating/running.
    @Published var dryRunCountdown: Int?
    nonisolated static let dryRunSettleSeconds = 3
    /// Bumped by a re-calibration or a stop, so the completion of a calibration that was
    /// abandoned mid-flight finds itself stale and does nothing (item 65, finding 17).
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
    /// The capture mechanism (1.3 step 5): warm-up, settle, illumination, still or clip, the
    /// both-cameras path. This engine is its host — the conformance sits at the end of the file.
    let capturePipeline: EvidenceCapturePipeline
    /// The disarm-entry state machine (1.3 step 7): the attribution candidate window, the
    /// "actively typing" grace, the pad's timeout/ceiling, and the owner-attribution event
    /// set. This engine hosts it and mirrors its `isActive` into `disarmEntryActive` below.
    let disarmEntry: DisarmEntryCoordinator
    let entitlements: ProEntitlements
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
    /// noted, so an older setup that finishes later never writes over a newer one's (gpt-6.2-astra-m.15).
    var alertSetupGeneration = 0
    /// The newest alert setup that has answered: an answer is noted unless one begun later has (GPT-6-m2.3).
    var alertSetupAnsweredGeneration = 0
    /// A test alert under way (item 248's round m; ADR 0102): its button reads T12 until the test ends.
    @Published var testAlertSending = false
    /// The line under the test alert's button after a test: what went, then why the rest did not (ADR 0102).
    @Published var testAlertLine: String?
    /// When this run's last test alert began, on the clock no setting moves (`lapseNow`); nil when none began in this run.
    /// Another waits a minute (`TestAlert.tooSoon`).
    var testAlertLastStart: ContinuousClock.Instant?
    /// The test under way, until it ends or a countdown ends it (GPT-6-m2.8).
    var testAlertAttempt: UUID?
    /// The changes made in Settings that iCloud or iOS answers later, under way or answered and not yet seen (item 278;
    /// `MonitoringEngine+SettingsChanges.swift`). Kept here because they outlive the Settings that began them.
    @Published var settingsChanges = SettingsChanges()
    /// When the current total connectivity loss began (nil while online). Feeds the
    /// trigger-time go-loud's blip filter: a WiFi↔cellular handoff can read as a sub-second
    /// unsatisfied path, and a trigger landing inside that instant must not sound the
    /// blackout siren on a coincidence (39.R2.2).
    var networkLoss: NetworkLoss?

    /// True while the disarm PIN pad is open — a **mirror** of `DisarmEntryCoordinator.isActive`
    /// (1.3 step 7), kept @Published so the PIN pad view binding is unchanged. Suppresses only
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
    /// Hears iOS's answers on the iCloud account, for Settings' no-account line (item 278).
    private var accountStateSub: AnyCancellable?
    /// One-shot on the FIRST entitlement resolution, releasing the launch work the 31.F2
    /// gate deferred (fifth review, round 3 — the flag's third consumer). See `init`.
    private var entitlementResolutionSub: AnyCancellable?
    /// The Audio sensor is paused while the siren sounds so their audio sessions
    /// (mic capture vs. alarm playback) don't fight; resumed when the siren stops.
    private(set) var audioPausedForSiren = false
    /// True while the audio tripwire is paused because a clip is recording (F-14).
    private var audioPausedForCapture = false

    #if DEBUG
    /// Test-only (BACKLOG 290): the display a test stands in for the phone's, which `displayBrightness` then reads and sets.
    var displayForTesting: DisplayForTesting?
    /// Test-only (BACKLOG 290): hears each move's comparison of the live session's ID with its two copies, in place of the stop
    /// (`moveCompleted`): the move, and what disagreed.
    var moveComparedForTesting: ((ArmedMove, [String]) -> Void)?
    /// Test-only (BACKLOG 290): tells of the armed session each time the screens are told of it, once the change is made.
    let armedSessionToldForTesting = PassthroughSubject<ArmedSession, Never>()
    #endif

    /// Pure (unit-tested). The display never comes back from a watch below 0.4 (item 69, leg 3
    /// on 40): the pre-arm level is sampled while the owner holds the phone, but auto-brightness
    /// in a dim room can leave it near the floor, and the disarm then drops the screen from the
    /// PIN pad's 0.6 to that. The crash-recovery restore has used this floor since 32; now every
    /// restore does. A saved level that is not finite, which only a damaged store has, restores the floor.
    nonisolated static func restoredBrightness(previous: CGFloat) -> CGFloat { previous.isFinite ? max(previous, 0.4) : 0.4 }

    /// The ten settings an armed session leaves for the next start (BACKLOG 290): saved and read there alone.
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
    /// while nobody was watching (BACKLOG 24b). Deliberately narrow: the app cannot observe
    /// GA changes while suspended at all — the notification only reaches a running process,
    /// and GA locks the device to a *single* app, so while Malinois is backgrounded any GA
    /// session belongs to something else. Comparing across a disarm is the one question the
    /// code can actually answer, and it is the one that means something: it only fires when
    /// the current state contradicts the owner's own last configuration.
    /// Item 24 part B's memory, retired by item 70 (owner, 2026-09-06): the state was sampled
    /// inside the disarm, before the owner's own exit from Guided Access, so the arming screen
    /// told the person who had ended it "you didn't leave it this way" after every normal
    /// cycle. A launch removes what a 1.3 (44) install left behind.
    private static let retiredGuidedAccessAtDisarmKey = "com.malinois.guidedAccess.atLastDisarm"
    /// Whether a test last found iCloud full, saved by 1.14 (ADR 0105's decision 5), retired by 1.15 (BACKLOG 265's group
    /// 3, part 3(c)): each ARM tap checks iCloud itself. A launch removes what a 1.14 install left, without reading it.
    nonisolated static let retiredFullICloudRefusalKey = "com.malinois.testAlert.fullICloudRefusal"
    /// Home's notice that the automatic re-arm was skipped, saved until the next arm (BACKLOG 265's group 3, part 7).
    nonisolated static let reArmSkippedNoticeKey = "com.malinois.recovery.reArmSkippedNotice"
    /// Home's line that an armed session was interrupted, saved until the owner's own ARM tap (BACKLOG 276's mythos-12).
    nonisolated static let interruptedSessionNoticeKey = "com.malinois.recovery.interruptedSessionNotice"
    /// The ID of the record Home's line names, saved beside the line until the owner's own ARM tap (BACKLOG 276's f5w6).
    nonisolated static let interruptedSessionRecordKey = "com.malinois.recovery.interruptedSessionRecord"

    /// Installs synchronous one-way mirrors before settings resolution can write or upload a record.
    private func installCloudCoordinatorMirrors() {
        cloudCoordinator.host = self
        cloudCoordinator.onCloudResetNoticeChange = { [weak self] in self?.cloudResetNotice = $0 }
        cloudCoordinator.onCloudPushRefusedChange = { [weak self] in self?.cloudPushRefused = $0 }
        cloudCoordinator.onCloudPushRefusedForQuotaChange = { [weak self] in self?.cloudPushRefusedForQuota = $0 }
        cloudCoordinator.onFileRefusalsChange = { [weak self] in self?.fileRefusalsPending = $0 }
        // Since 1.15 no refusal outlasts a launch: each ARM tap checks iCloud itself (BACKLOG 265's group 3, part 3(c)).
        // What a 1.14 install saved goes, unread.
        UserDefaults.standard.removeObject(forKey: Self.retiredFullICloudRefusalKey)
        // It is the verified account's: iCloud naming another clears it, the first lookup after a launch included; a
        // lookup that fails, or iOS's notice alone, clears nothing (GPT-6-m3.4, m3.5).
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
    /// readable and writable right now. Injected so a test can stage a locked launch
    /// (item 65, finding 18); production reads UIKit. UIKit answers false while the app is
    /// still being built, even on an unlocked phone (item 85), so a false here only makes the
    /// launch recovery wait — for the unlock, or for the app becoming active.
    private let protectedDataAvailable: @MainActor () -> Bool

    /// iOS's thermal state (item 38): `ProcessInfo`'s, injected so a test does not read the
    /// host's (a hot Mac could flake the sentinel's tests: the 2026-09-28 review, item 89 D1).
    let thermalState: @MainActor () -> ProcessInfo.ThermalState   // internal for MonitoringEngine+Thermal.swift

    init(settings: AppSettings,
         eventStore: EventStore,
         cloud: CloudExfiltrator,
         camera: any EvidenceCamera,
         entitlements: ProEntitlements,
         timing: EngineTiming = .production,
         protectedDataAvailable: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable },
         thermalState: @escaping @MainActor () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState }) {
        let connectivity = ConnectivityMonitor()
        self.connectivity = connectivity
        self.settings = settings
        self.eventStore = eventStore
        self.cloud = cloud
        self.camera = camera
        self.entitlements = entitlements
        self.timing = timing
        self.protectedDataAvailable = protectedDataAvailable
        self.thermalState = thermalState
        let capturePipeline = EvidenceCapturePipeline(camera: camera, timing: timing)
        self.capturePipeline = capturePipeline
        self.disarmEntry = DisarmEntryCoordinator(timing: timing)
        let cloudCoordinator = MonitoringCloudCoordinator(
            settings: settings, eventStore: eventStore, cloud: cloud, entitlements: entitlements,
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
        // The backup-off rules come first (item 115): the settings' resolution below can write a record at once, a
        // reset's (codex-12 on 1.8.2), and a record made while backup is off must be kept on this phone like any other.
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
        siren.isOver = { [weak self] in self?.endAnAlarmThatIsOver() ?? false }   // BACKLOG 290

        // The first-use protection baseline (kept if a valid one was saved, so a change left unreported across a
        // restart is still caught, D6) and the device name, once the settings can be read (ADR 0055).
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
            KeychainService.deleteAFinishedLockout()   // with the phone unlocked, as the PIN's items need it (full-200)
        }
        connectivity.onChange = { [weak self] online in self?.handleConnectivityChange(online) }
        connectivity.onUnchangedFirstReport = { [weak self] online in
            if let self, online, self.isLive { self.tally.connectionSeen = true }   // a network, seen though it is no change (BACKLOG 290)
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
        handTheUploaderTheLog()   // item 162's A10
        watchSetAsideDeletesOwed()   // item 235's A11
        recoverInterruptedSessionIfNeeded()
        UserDefaults.standard.removeObject(forKey: Self.retiredGuidedAccessAtDisarmKey)   // item 70
        // The launch-order hole (fifth review, round 3): this init runs inside the app's
        // synchronous construction chain, so the entitlement check CANNOT have resolved yet —
        // the recovery re-arm above always defers behind the 31.F2 gate, the scene-activation
        // pass (`handleScenePhase`) merely races StoreKit's first answer, and nothing else
        // ever re-ran it. Observe the first resolution and release what the gate deferred:
        // the owed re-arm (SECURITY.md's "visible, cancellable countdown" promise) and the
        // pending-evidence flush (which also pushes a just-logged interruption record).
        // `.filter` drops the initial unresolved value, `.prefix(1)` completes after the
        // first resolution, and `.receive(on:)` defers past the @Published willSet so
        // `hasResolved` reads true inside the handler (same trick as above).
        entitlementResolutionSub = entitlements.$hasResolved
            .filter { $0 }
            .prefix(1)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.handleEntitlementResolved() }
    }

    /// What a start does with what an earlier run of Malinois left, in four parts (the armed session's design, Appendix E). `appIsActive`:
    /// the app has just become active, which settles the lock question: an app on screen means an unlocked phone (item 85).
    ///
    /// The evidence retry rides the entitlement-resolution hook instead of running here: this method runs before the Pro check can
    /// possibly have resolved, so a retry fired from here always no-oped behind its Pro gate (fifth review, R1.2).
    private func recoverInterruptedSessionIfNeeded(appIsActive: Bool = false) {
        // 1. May it act? Once, after the unlock or on screen, whichever comes first; before that, nothing is read or taken away.
        // Item 65, finding 18: a push can launch the app while the device is locked. Consuming
        // the marker and boot stamp now, the record below goes into a store that cannot
        // persist until the unlock — and if iOS ended the process first, the interruption was
        // gone for good (the owed re-arm survived; the evidence did not). Wait for the unlock,
        // everything untouched, and run once then. The re-arm defers to the foreground anyway.
        // Item 85: this runs inside `MalinoisApp.init`, where UIKit answers "locked" even on an
        // unlocked phone, and an unlocked phone sends no unlock notice — 1.3.2 waited until the
        // next lock and unlock. So the wait also ends when the app becomes active.
        guard appIsActive || protectedDataAvailable() else { observeProtectedDataForRecovery(); return }

        // 2. What was left, and what is to be done with it: a table, decided before anything is written.
        let startUp = BootStamp.current()
        let found = saved.readAtAStart(startUp: startUp)
        let outcome = found.outcome

        // 3. The record, then what is owed, then the marks go, so that another stop in between cannot erase what is not written yet.
        if let brightness = found.armed {
            // Covert mode may have stranded the SYSTEM brightness near 0 with no chance to reset it.
            displayBrightness = Self.restoredBrightness(previous: CGFloat(brightness))
            recoveredInterruptedSession = true
            UserDefaults.standard.set(true, forKey: Self.interruptedSessionNoticeKey)   // until the owner's own ARM tap (mythos-12)
        }
        if outcome.leftScreenGoes { saved.backOnScreen() }
        // Those that an earlier start had found and could not record before it was stopped too come first.
        for stop in saved.stopsToRecord { writeTheStop(stop, waited: true) }
        switch outcome.record {
        case .stop: recordTheStop(found, startUp: startUp)
        case .reArmStopped: logInterruptedSession(cause: found.cause)
        case .armingInterrupted: armingFlow.recordUnfinishedCountdown()
        case nil: if found.armed != nil { nameTheDeparture(of: found.session) }
        }
        if outcome.reArmOwed, !found.reArmOwed { saved.reArmIsOwed() }
        saved.retire(outcome.goes)

        // 4. The attempt. Re-arm re-enters the arming flow with a *visible*, cancellable grace countdown —
        // the owner's cancel window (F-12/R-04). `init` also runs on a background (push)
        // launch where nobody's watching, so it waits for the first foreground there; on a foreground launch it is
        // tried now (V-04) — where it waits again behind the entitlement gate, and the resolution hook tries it
        // the moment the check completes (round 3). It stays owed throughout, so a terminate before any of those loses nothing.
        if outcome.reArmOwed { tryTheOwedReArm() }
    }

    /// The armed app was ended without a disarm (force-quit, Voice Control "Close application", a crash, a restart): the kill itself
    /// leaves no capture, so the log says it. Its push to the owner's other devices, and the retry of anything else pending, rides
    /// `handleEntitlementResolved`. Written whether or not the re-arm is later declined.
    ///
    /// Dated from when monitoring last ran to the start-up after a restart, otherwise to now (ADR 0100). The
    /// armed session's newest record is read once the event log's reading has settled: the app can be active
    /// an instant before the store has read its log, whose records would be missing from memory
    /// (gpt-6.2-astra-m.3). Written then, as a record made while the reading waits would be kept (ADR 0091).
    /// While it waits, the stop is saved by itself: its marks go in this step, and Malinois can be stopped again before the reading ends,
    /// as in the second after a restart (audit-19, BACKLOG 290).
    private func recordTheStop(_ found: SavedSession.Found, startUp: BootStamp?) {
        let stop = SavedSession.WaitingStop(id: UUID(), session: found.session, cause: found.cause, lastRan: found.lastRan,
                                            startedUp: startUp.map { Date(timeIntervalSince1970: $0.bootTime) }, foundAt: Date(),
                                            hadLeftTheScreen: found.leftScreen ? true : nil)
        let waits = eventStore.isWaitingForUnlock
        if waits { saved.stopWaits(stop) }
        writeTheStop(stop, waited: waits)
    }

    private func writeTheStop(_ stop: SavedSession.WaitingStop, waited: Bool) {
        eventStore.whenTheReadingHasSettled { [weak self] in
            guard let self else { return }
            if waited, eventStore.events.contains(where: { $0.id == stop.id && !$0.isMirrored }) {   // written by a start before this one
                return eventStore.whenOnDisk(stop.id) { [weak self] in self?.saved.stopIsRecorded(stop.id) }
            }
            // Monitoring ended at a departure, whatever the session was still to write: a photo's end, or a lost network's entry (astra-117d-10).
            let departure = stop.hadLeftTheScreen == true ? self.newestInterruption(of: stop.session)?.startDate : nil
            let times = Self.stopRecordTimes(cause: stop.cause, lastRan: departure ?? stop.lastRan,
                                             sessionsNewest: departure ?? self.armedSessionsNewestRecord(stop.session),
                                             startedUp: stop.startedUp, now: stop.foundAt)
            let record = self.logInterruptedSession(id: stop.id, cause: stop.cause, ended: stop.session, times: times)
            self.noteInterruptionRecord(record.id)   // the record Home's line names (BACKLOG 276's f5w6)
            guard waited else { return }
            self.eventStore.whenOnDisk(record.id) { [weak self] in self?.saved.stopIsRecorded(stop.id) }
            // Written after the launch's and the unlock's sweeps had looked: it asks for one itself (GPT-6-m2.4).
            self.sweepIfSomethingWaits()
        }
    }

    /// The lapse logged as the armed session went to the background is this interruption's record: Home's line
    /// names it while the log has it, read once the log's reading has settled (BACKLOG 276's f5w6).
    private func nameTheDeparture(of session: String) {
        eventStore.whenTheReadingHasSettled { [weak self] in
            guard let self, session != Event.noArmedSession else { return }
            self.noteInterruptionRecord(self.newestInterruption(of: session)?.id)
        }
    }

    /// The newest interruption the log has of `session`: while Malinois is off the screen, its departure's record.
    private func newestInterruption(of session: String) -> Event? {
        guard session != Event.noArmedSession else { return nil }
        return eventStore.events.first { $0.interrupted == true && $0.armedSession == session }
    }

    /// The entitlement check just resolved for the first time (see the subscription in
    /// `init`). Run the launch work its gate deferred, the moment that becomes possible
    /// rather than on the next app switch: the owed crash-recovery re-arm, and the
    /// pending-evidence retry — the same pair `handleScenePhase` re-attempts on foreground,
    /// which remains the backstop. A background (push) launch still defers the *visible*
    /// re-arm to the first foreground (V-04): a countdown nobody can see or cancel must not
    /// start unwatched, and the owed flag persists for `handleScenePhase` (M4). The retry
    /// runs either way — it is what pushes an interruption record logged at init, and it
    /// no-ops off Pro.
    private func handleEntitlementResolved() {
        // Item 114's marker is Pro only: hear the event limit's removals from now on, the trims
        // made while the log loaded at launch included, which the store kept (item 116, R6).
        watchCountEvictions()
        tryTheOwedReArm()
        Task {
            await retryPendingSync()
            await restoreFromCloudAtLaunch()   // owner, 2026-09-04: the log fills without a visit to it
        }
    }

    // The launch pull's pure rules (`launchSyncLimit`, `launchPullKind`) are in
    // MonitoringCloudCoordinator+LaunchPull.swift; the compatibility facade forwards existing calls.

    // MARK: - Recovery re-arm, going to the background, the interruption records

    #if DEBUG
    /// Observes an existing recovery marker immediately after its real removal, without adding a scheduling hop.
    var recoveryMarkerRetiredForTesting: ((String) -> Void)? {
        get { saved.retiredForTesting }
        set { saved.retiredForTesting = newValue }
    }
    #endif

    /// Tries the automatic re-arm that is still owed, at each signal that can end a wait of its: Malinois on screen, Pro's first answer,
    /// the settings' load, the end of a PIN recovery. Only on a disarmed phone, with Malinois on screen, where its countdown can be
    /// seen and cancelled (V-04), and never before the start's own look, which tries it itself: that would read this countdown's mark
    /// as a stopped one's and record a false interruption (item 88). `onScreen`: a scene that has just become active is.
    func tryTheOwedReArm(onScreen: Bool? = nil) {
        guard !isUnderWay, !launchRecoveryWaiting, saved.owesAReArm,
              onScreen ?? (UIApplication.shared.applicationState != .background) else { return }
        performRecoveryReArm()
    }

    /// Executes an owed crash-recovery re-arm, applying the crash-loop guard. Retires the owed
    /// flag after installing recovery-in-progress, or recording the declined crash-loop attempt.
    /// Times actual *attempts* (not mere detections), so a re-arm that was only deferred
    /// never counts toward the loop. Called from the foreground: directly on a foreground
    /// launch, from `handleEntitlementResolved` the moment the 31.F2 gate first opens, or
    /// from `handleScenePhase` when a deferred re-arm comes due.
    func performRecoveryReArm() {   // internal for MonitoringEngine+Reinstall.swift
        // Same reasoning as the manual path, with the deferral mechanism that already exists:
        // leave the owed re-arm flagged and let the next foreground pass retry it, rather than
        // re-protecting the device with a session that has lost its Pro tripwires.
        guard !armingBlockedByEntitlementCheck else {
            Log.engine.info("Recovery re-arm deferred until the entitlement check completes")
            return
        }
        // No watch behind the PIN-recovery screen (item 152's lead 18): a backup restored onto another iPhone
        // carries the owed re-arm but not the PIN, and a watch nobody can stop must not start. The flag stays owed,
        // and the recovery's end runs it (`noteRecoveryFinished`).
        guard !pinRecoveryPending else {
            Log.engine.info("Recovery re-arm deferred until the PIN recovery completes")
            return
        }
        // Not on the defaults a launch before the first unlock holds (item 165's A3): the countdown's length, the
        // tripwires and the response are the owner's settings, which load at the unlock. The flag stays owed, and their
        // load runs it.
        guard !settings.awaitingUnlock else {
            Log.engine.info("Recovery re-arm deferred until the settings load")
            settings.whenResolved { [weak self] _ in self?.tryTheOwedReArm() }   // item 165's A3
            return
        }
        // Asked before the try is noted and the owed mark is used up: a phone already arming or armed keeps it owed.
        guard armedSession.refusalToBegin(proKnown: true) == nil else { return }
        // Re-protect automatically (F-12), but if two re-arm attempts land within the window
        // the armed state itself is crashing the app — stop, so we don't loop; better to
        // stay put (the interruption was logged) so the owner can intervene.
        let now = Date().timeIntervalSince1970
        let window = Self.crashLoopWindow(armingDelay: settings.gracePeriodSeconds)
        guard !Self.isCrashLoop(lastAttempt: saved.reArmTried(at: now), now: now, window: window) else {
            reArmSkipped = true   // Home says so (fable-3)
            // Saved until the next arm, before the owed re-arm's marker retires (BACKLOG 265's group 3, part 7; -20).
            UserDefaults.standard.set(true, forKey: Self.reArmSkippedNoticeKey)
            logStateChange("reArmSkipped")   // and the Event Log, quietly (item 132's remainder; item 153's MAL-10)
            saved.reArmDeclined()
            return
        }
        saved.reArmBegan(startUp: BootStamp.current())
        reArmAfterRecovery()
    }

    /// Pure (unit-tested): two re-arm attempts inside the window mean arming is crash-looping.
    /// A clock set back between attempts makes the delta negative — not "less than 90 seconds
    /// later" but an unknowable gap; it reads as no loop, so a legitimate recovery is never
    /// refused for an epoch that ran backwards (item 73, review 1 F2).
    nonisolated static func isCrashLoop(lastAttempt: TimeInterval, now: TimeInterval,
                                        window: TimeInterval = 90) -> Bool {
        let delta = now - lastAttempt
        return lastAttempt > 0 && delta >= 0 && delta < window
    }

    /// Pure: how soon after the last try another is a loop: within 90 seconds of its re-arming, whose arming delay comes before that. A
    /// try is noted as it begins, so with a delay of 90 seconds or more none was ever within 90 (full-221, BACKLOG 290).
    nonisolated static func crashLoopWindow(armingDelay: Int) -> TimeInterval { 90 + TimeInterval(max(0, armingDelay)) }

    /// When a live watch was last sent to the background, on the clock no setting moves (`lapseNow`): its return
    /// records how long nothing was watched (item 153's MAL-06). In memory only: a process killed meanwhile never
    /// resumes, and its relaunch records the interruption instead.
    var backgroundLapseStartedAt: ContinuousClock.Instant?

    /// An active session — arming, calibrating or armed — has been sent to the background,
    /// so protection has stopped, or never finished starting (32.R6).
    ///
    /// iOS gives no way to keep watching: the camera cannot run in the background, and the only
    /// background mode this app declares is `remote-notification`, so the process is suspended
    /// shortly after. Under Guided Access — the configuration Malinois is designed to run in —
    /// this cannot happen at all. Without it, it can, and until now it produced **nothing**: a
    /// stretch with no protection and no entry in the log saying so, which is exactly the
    /// silence this app exists to replace. Someone swiping the app away to handle a device
    /// unobserved is not a hypothetical attacker; it is the obvious move.
    func handleEnteredBackground() {
        guard countdownHasBegun else { return }
        Log.engine.warning("Armed session sent to the background; monitoring has stopped")
        screenUncovered(toTheBackground: true)   // before the lapse, so the log reads in order (BACKLOG 290)
        // Before the sensors are live (the countdown, or calibration before its card) the lapse is the countdown's;
        // under the card they are, and it is one while armed (item 74's line 6, BACKLOG item 247).
        if !isLive {
            // It waits there: nothing goes live off the screen (BACKLOG 290, stage 7). Recorded within a cap of five, counted across countdowns
            // (BACKLOG 276's neon-6).
            if armingFlow.leaveTheScreen() { recordCountdownLapse() }
        } else if backgroundLapseStartedAt == nil {
            // A lapse counts, and for the first five is recorded, only when one opens (BACKLOG 265's group 6, part 7).
            backgroundLapseStartedAt = lapseNow   // item 153's MAL-06
            tally.lapses += 1
            let kept = ResponseTable.kept(.malinoisLeavesTheScreen(departures: tally.lapses), situation())
            if kept.record == .aDeparture {
                logInterruptedSession(cause: Self.backgroundInterruptionCause(guidedAccessOn: guidedAccessEnabled,
                                                                              duringCountdown: false))
                markTheDepartureRecorded()
            }
            if kept.entry == .laterDeparturesHaveNoRecord { logStateChange(Event.lapsesCappedKind) }
            tripResponder.sendFloodAtDeparture()   // after the departure's own alert
        }
        noteOutagesAppLeft()   // open outages stop running while away (BACKLOG 265's group 3, part 4)
    }

    /// Pure (unit-tested; review 3, R3.3 + item 74, line 6): what sent an active session to the
    /// background. During the countdown the watch is not live yet, and the lapse is named for
    /// the countdown. Under Guided
    /// Access nothing but the lock button can background a live watch — no app switcher, no
    /// Home, calls to voicemail — so that lapse is named a lock; without it a swipe-away is as
    /// likely, and the generic cause stands.
    nonisolated static func backgroundInterruptionCause(guidedAccessOn: Bool, duringCountdown: Bool) -> InterruptionCause {
        if duringCountdown { return .backgroundedDuringCountdown }
        return guidedAccessOn ? .locked : .backgrounded
    }

    /// Logs the interruption record. `cause` is what could be told about the ending — a
    /// restart, an app kill, a backgrounding (BACKLOG 53); nil keeps the bare record. `times`: a later launch's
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
        pushFactIfCloud(event)   // cross-device alert (Pro); free tier keeps it in the local log
        return stored
    }

    #if DEBUG
    /// Debug builds: an entry of a kind that Home's list does not place stops the app, or is told to the test that listens.
    static var kindWithoutAPlaceInTesting: (String) -> Void = { assertionFailure("Home's list has no place for \($0): HomeAfterDisarm.place(ofKind:)") }
    #endif

    /// Logs an explicit "armed" / "disarmed" record so the timeline of when protection was
    /// on or off is auditable — the point being the disarm case: an attacker who knows the
    /// PIN can turn monitoring off, but the event log has no delete affordance, so the "disarmed"
    /// entry stands as proof of exactly when it happened (rather than the owner having to infer it
    /// from a re-armed session's start time). A set-aside log's Delete (1.12), which removes
    /// records and photos from the phone behind the PIN, writes an entry here itself
    /// (`deleteSetAsideLog`, item 234). Pushed to the cloud as a silent audit record
    /// (BACKLOG 8); a disarm additionally writes the disarm signal that fires the
    /// correctly-worded push on the owner's other devices (BACKLOG 59) — never through the
    /// tamper subscription, whose static body would be wrong and noisy for a routine arm.
    @discardableResult
    func logStateChange(_ kind: String, id: UUID = UUID(), at: Date? = nil,
                        armedSession: String? = nil, staysOnThisPhone: Bool? = nil,
                        writtenAgain: WrittenAgain? = nil,
                        motionBar: (microG: Int?, sensitivity: Sensitivity, readings: Int?)? = nil) -> Event {
        // `.pending` rather than `.localOnly`: these now DO leave the device (BACKLOG 8),
        // via the silent `TamperEventState` type. `exfiltrate` resolves the state — and
        // marks it `.localOnly` for a genuinely free user, so the badge stays honest.
        // `id` is the caller's when the record must be found again: a reset's (codex-17 on 1.8.2). `at` is the caller's
        // when the record's time is not the time of writing: the signer's line, at its absence statement's (codex-2 on
        // eaac8b96).
        #if DEBUG
        if HomeAfterDisarm.place(ofKind: kind) == nil { Self.kindWithoutAPlaceInTesting(kind) }   // ADR 0125
        #endif
        let time = at ?? Date()
        var event = Event(id: id, startDate: time, endDate: time,
                          triggeredSensors: [], cloudSyncState: .pending, stateChange: kind)
        // The store names the session live now; a writer that writes later than what it records states it, and an entry
        // under a time of its own is not of this moment: none (ADR 0095's decision 3), unless its writer states the session.
        event.armedSession = armedSession ?? (at != nil ? Event.noArmedSession : nil)
        // The "armed" record's Motion facts, set before the store adds it, so its first signed revision has them
        // (BACKLOG 265's group 6, part 2 (b)).
        event.motionJoltBarMicroG = motionBar?.microG
        event.motionSensitivity = motionBar?.sensitivity.rawValue
        event.motionReadings = motionBar?.readings
        // A first writing is registered by the backup rule, or by the decision given; one written again under its first
        // ID only to the account its first writing was tied to, or to none (ADR 0098).
        if let writtenAgain { cloud.enrollment.registerWrittenAgain(id, to: writtenAgain.account) }
        else { cloud.enrollment.registerLocalEvent(event, staysOnThisPhone: staysOnThisPhone) }
        // The store's copy, its mark included, is what goes up: once the limit has taken the row, the copy itself still
        // says it stays (gpt6.2-astra-h.2). The signer's line goes by its time (the clock, on 92bf0605).
        let record = eventStore.add(event, placedByItsTime: at != nil && armedSession == nil,   // one with its session goes first
                                    staysOnThisPhone: writtenAgain.map(\.marked) ?? staysOnThisPhone)
        eventCount = eventStore.events.count
        // Authorization decided NOW, when the record is created: the task runs after the caller returns, and by then the armed
        // session, whose Pro answer it is, may be over (34 review).
        let allowed = cloudAllowed
        let hold = BackgroundAssertion.begin("malinois-state-task")   // before the task (item 153's MAL-01)
        beginBindingUse(record.id)   // until the upload ends: its pin starts only in the task (codex-6 on 0ed887f)
        Task {
            defer { hold.end(); endBindingUse(record.id) }
            await exfiltrate(record, as: .ofAStatusEntry, cloudAllowedOverride: allowed)
        }
        return record
    }

    /// The evidence signer's line (item 182): a status record written as `logStateChange` writes one, under the ID the
    /// signer made from its statement and at the time it gives, its statement's, so a line written again is the line as
    /// signed (codex-2 on eaac8b96), unless this phone's own log has that ID already; an iCloud copy under it gives way
    /// to it (`EventStore.add`; codex-4 on 417158fe). `firstWriting`: the signer made the line in this run, so this is
    /// its first writing, which goes by the backup rule as every record written once does. Otherwise the line is owed
    /// from an earlier launch and is written again: it goes only where its first writing went (ADR 0098), to the account
    /// its binding names, or, the binding gone, the account its copy came from, and is held where nothing names one; a
    /// caller that does not say is taken as writing it again. Answers whether it was written: a line written again waits
    /// while the enrollment file is sealed, so the signer tries again.
    @discardableResult
    func logSignerLine(_ kind: String, id: UUID, at: Date, firstWriting: Bool = false) -> Bool {
        guard !eventStore.events.contains(where: { $0.id == id && !$0.isMirrored }) else { return true }
        guard !firstWriting else {
            logStateChange(kind, id: id, at: at)   // written once: by the backup rule (round j2; the sweep's J1)
            return true
        }
        return logWrittenAgain(kind, id: id, at: at, noteSays: nil)
    }

    // MARK: - Thermal sentinel (item 38): the records and the listener are in
    // MonitoringEngine+Thermal.swift; the listener itself stays here.

    var thermalObserver: NSObjectProtocol?
    /// Times each watch against a clock no setting can move (item 113; MonitoringEngine+ClockWatch.swift).
    let clockWatch = ClockWatch()
    /// Motion's and Vision's outages in the live armed session (BACKLOG 265's group 3, part 4).
    var outages = TripwireOutages()
    /// Whether Vision was to watch when this arm's countdown began: on, its camera allowed and to be kept ready. A camera that Battery mode
    /// turns off after that, or that iOS takes, is Vision's outage though Vision never ran, from go-live to its first picture, after which
    /// that it ran says the same (`TripwireOutages.visionRan`; full-9, and finding 5 of 1.17's review by Mythos; BACKLOG 290).
    var visionToWatchAtTheCountdown = false
    /// Another screen over Malinois, and how many the armed session has had (MonitoringEngine+CoveredScreen.swift; BACKLOG 290).
    var coveredScreen = CoveredScreen()
    /// Whether Malinois's scene is in front, as SwiftUI said last; nil where it has said nothing yet, as in the first instant after a start (`isInFront`).
    var sceneIsActive: Bool?
    /// Whether iOS said that AssistiveTouch was off: at the ARM tap, at Start countdown, as the sensors began to run, or at its own
    /// notice since the last of them. iOS says so only under Guided Access (BACKLOG 290).
    var assistiveTouchWasOff = false
    /// The entries owed at go-live for VoiceOver and AssistiveTouch switched on since the ARM tap (BACKLOG 290).
    var assistiveEntriesOwed: Set<String> = []
    /// The observers of the volume, output, battery, VoiceOver and AssistiveTouch entries (part 8; BACKLOG 290).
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

    /// Home's notice of a skipped re-arm, saved until the next arm (BACKLOG 265's group 3, part 7; RULED B), shown by a
    /// later launch once the settings have loaded, as the skip itself waits for them (-18). Only a stored true shows it:
    /// a text or a number put under the key by hand does not (BACKLOG 276; the owner, 2026-12-16).
    func showSavedReArmSkippedNotice() {
        guard let saved = UserDefaults.standard.object(forKey: Self.reArmSkippedNoticeKey) as? NSNumber,
              CFGetTypeID(saved) == CFBooleanGetTypeID(), saved.boolValue else { return }
        reArmSkipped = true
    }

    /// Home's line that an armed session was interrupted, saved until the owner's own ARM tap (BACKLOG 276's mythos-12),
    /// shown by a later launch once the settings have loaded, as the skipped re-arm's is. Only a stored true shows it: a
    /// text or a number put under the key by hand does not (f5w8).
    func showSavedInterruptedSessionNotice() {
        guard let saved = UserDefaults.standard.object(forKey: Self.interruptedSessionNoticeKey) as? NSNumber,
              CFGetTypeID(saved) == CFBooleanGetTypeID(), saved.boolValue else { return }
        recoveredInterruptedSession = true
        // With the record it names, if one was noted (BACKLOG 276's f5w6).
        interruptedSessionRecord = UserDefaults.standard.string(forKey: Self.interruptedSessionRecordKey).flatMap(UUID.init(uuidString:))
    }

    /// The record Home's line names: the recovery's own, or the lapse that already said so; saved beside the line until
    /// the owner's own ARM tap (BACKLOG 276's f5w6). None found: none named, and Home's line leaves out its last sentence.
    private func noteInterruptionRecord(_ id: UUID?) {
        interruptedSessionRecord = id
        if let id { UserDefaults.standard.set(id.uuidString, forKey: Self.interruptedSessionRecordKey) }
        else { UserDefaults.standard.removeObject(forKey: Self.interruptedSessionRecordKey) }
    }

    /// Re-enter the arming flow after a recovered interruption, skipping the Guided
    /// Access coaching (it was presumably already set up) so the device re-protects on
    /// its own. The grace countdown still runs, so the owner can cancel if present.
    private func reArmAfterRecovery() {
        beginArming(origin: .automaticReArm)   // checks no iCloud (BACKLOG 265's group 3, part 3; -9)
        refreshGuidedAccess()
        // Bypasses the "Require Guided Access" gate on purpose: a crash may well have ended
        // Guided Access, and refusing to re-arm would leave the device unprotected (F-12).
        beginGraceCountdown()
    }

    private func buildMonitors() {
        let motion = makeMotionMonitor()   // stall reports wired (item 144 (g))
        let power = PowerMonitor()
        let audio = makeAudioMonitor()   // health reports wired (item 105, F-09)
        let vision = VisionMonitor()
        monitors = [
            .motion: motion, .power: power, .audio: audio, .vision: vision
        ]
        // Frames from the camera's video tap feed the vision tripwire (BACKLOG 16).
        // With each frame, the still of Vision's reference when it asked for one; and its asking goes to the camera
        // (item 239, ADR 0081).
        camera.onVisionFrame = { [weak vision] frame, still in vision?.ingest(frame, still: still) }
        vision.onReferenceStillWanted = { [camera] number in camera.requestVisionStill(generation: number) }
        vision.onEvaluatedFrame = { [weak self] takenAt in self?.handleVisionFrameEvaluated(takenAt: takenAt) }   // BACKLOG 265's group 3, part 4
        for (_, m) in monitors {
            m.onTrip = { [weak self] type in self?.handleTrip(type) }
        }
    }

    #if DEBUG

    /// Test-only (item 153's MAL-06): the clock a lapse is timed on, in place of `ContinuousClock`.
    var lapseClockForTesting: (() -> ContinuousClock.Instant)?
    /// Test-only (round j; gpt6.2-astra-i.13): each record the engine's upload is handed (`exfiltrate`), seen as the
    /// upload receives it, a status entry's writer's among them (round j2, the documents sweep's U7).
    var statusUploadForTesting: ((Event) -> Void)?
    /// Test-only (Codex's note on d084392): the alert-subscription refreshes a reconnect has asked for, counted as it
    /// asks, so a test sees that none was without waiting for a task that would come later.
    var alertRefreshesAskedForTesting = 0

    #endif

    /// A CloudKit push means another of the owner's devices just recorded a tamper. Pull the
    /// evidence down and keep a copy here (BACKLOG 9b) — the point being that the copy then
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
        // A tapped tamper alert routes to the Event Log (owner ask, 2026-08-30). The flag
        // is consumed by Home when it can actually present the PIN gate — a tap while armed
        // waits for the disarm, and a cold-launch tap survives until Home first appears.
        RemotePushCoordinator.shared.onOpenEventLog = { [weak self] in
            self?.eventLogOpenRequests += 1
        }
    }

    /// A tapped cross-device alert asked for the Event Log. Home consumes this (and shows
    /// its PIN gate); published so it survives launch/arming states until Home is visible. Counted, so that a second tap
    /// while the first waits is a change Home sees (BACKLOG 290).
    @Published private(set) var eventLogOpenRequests = 0
    var eventLogOpenRequested: Bool { eventLogOpenRequests > 0 }
    func consumeEventLogOpenRequest() { eventLogOpenRequests = 0 }

    /// The one-shot observers behind the locked-launch deferral above: the unlock (item 65,
    /// finding 18) and the app becoming active (item 85), whichever comes first. Idempotent:
    /// only the first locked launch arms them. The first to fire removes both, so the recovery
    /// runs once — a second run would find the recovery countdown's own marker and record it as
    /// a new interruption.
    private var protectedDataRecoveryObserver: NSObjectProtocol?
    private var activeRecoveryObserver: NSObjectProtocol?

    /// The launch recovery has not run yet: it waits for the unlock or the app becoming active
    /// (items 65 and 85). The entitlement hook and the foreground pass defer to it (item 88).
    var launchRecoveryWaiting: Bool { protectedDataRecoveryObserver != nil }   // internal for +Reinstall.swift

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

    /// Runs the waiting launch recovery from whichever observer fired first, or from the app on screen, and removes both.
    /// The stored settings are read first, if they can be (item 252's gpt6.2-astra-3). After the unlock it re-checks,
    /// and waits again if the device re-locked meanwhile.
    func runDeferredRecovery(appIsActive: Bool) {
        guard let unlockToken = protectedDataRecoveryObserver else { return }   // already ran
        NotificationCenter.default.removeObserver(unlockToken)
        if let activeToken = activeRecoveryObserver { NotificationCenter.default.removeObserver(activeToken) }
        protectedDataRecoveryObserver = nil
        activeRecoveryObserver = nil
        // (Where the settings still cannot be read, the record written below stays on this phone: ADR 0097.)
        // The settings first: whether the recovery's record stays on this phone is backup's answer, which the settings' own
        // wait gives a turn later; written before it, the record would stay whatever backup says. Where the keys can be read
        // now, the settings can be too (ADR 0055), and a re-arm this launch owes starts on them.
        settings.resolveIfReadable()
        recoverInterruptedSessionIfNeeded(appIsActive: appIsActive)
        sweepIfSomethingWaits()   // its record of the interruption, after the launch's sweep had run (round d4)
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

    /// VoiceOver and AssistiveTouch, which the arming list warns of (full-12, full-85; BACKLOG 290). iOS answers for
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
    /// Test-only (item 92): turns Guided Access on or off as the engine sees it, the way iOS's
    /// notice does. The simulator cannot start a Guided Access session.
    func simulateGuidedAccessForTesting(on: Bool) {
        guidedAccessForTesting = on
        refreshGuidedAccess()
    }
    /// Test-only (the end look's astra-20): changes Guided Access as iOS would before its notice is handled, the engine
    /// not reading it: only the engine's own next read takes the change.
    func setGuidedAccessAnswerForTesting(on: Bool) { guidedAccessForTesting = on }
    private var guidedAccessForTesting: Bool?
    /// Test-only (1.8.2's step 34): whether the phone has no passcode, as the engine reads it. The Simulator has one.
    var devicePasscodeMissingForTesting: Bool?
    /// Test-only (BACKLOG item 247's D5): the system volume, as the siren's low-volume warning reads it.
    var outputVolumeForTesting: (() -> Float)?
    /// Test-only (round l): the free storage, as the arm check reads it at the ARM tap.
    var freeStorageForTesting: (() -> Int64?)?
    /// Test-only (round l): whether the settings were reset at their load, as the arm check reads it; the process-wide
    /// `AppSettings.loadWasReset` is kept until Settings was open, so another test's reset can be read.
    var settingsWereResetForTesting: Bool?
    /// Test-only (BACKLOG item 247's D1): whether the phone is on a charger, as the engine reads it at the arm, at go-live
    /// and for Test Sensors (`chargingNow`).
    var chargingForTesting: Bool?
    /// Test-only (BACKLOG 265's group 6, part 6): the PIN pad's deadlines, for their clock.
    var disarmEntryForTesting: DisarmEntryCoordinator { disarmEntry }
    /// Test-only (BACKLOG 265's group 6, part 2): the Motion tripwire's monitor, for its calibration's readings.
    var motionMonitorForTesting: MotionMonitor? { monitors[.motion] as? MotionMonitor }
    /// Test-only (BACKLOG 265's group 6, part 8): the battery's level and state, as the armed entries read them.
    var batteryForTesting: (() -> (level: Float, state: UIDevice.BatteryState))?
    /// Test-only (round m): whether a paired watch running Malinois would get the test alert's watch part, in place of
    /// the link's answer (the Simulator has no watch).
    var testAlertWatchReadyForTesting: Bool?
    /// Test-only (round m): takes the test alert's watch part in place of the link.
    var testAlertWatchSendForTesting: ((WatchAlertMessage) -> Void)?
    /// Test-only (round m4): the test alert's wall clock, in place of `Date()`.
    var testAlertNowForTesting: (() -> Date)?
    #endif

    // MARK: - Camera battery-readiness

    nonisolated static func isChargingState(_ state: UIDevice.BatteryState) -> Bool {
        state == .charging || state == .full
    }

    /// Whether the phone is on a charger now, as the camera-readiness setting reads it: the battery state, or in DEBUG a
    /// test's value when it sets one (BACKLOG item 247's D1). Internal for MonitoringEngine+Screen.swift, which reads it
    /// on the return from a suspension (item 247's fable-b2).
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
                Task { @MainActor in self?.handleBatteryStateChange() }
            }
    }

    /// Reacts to plug/unplug. Only the Auto policy cares — Instant and Battery saver
    /// are fixed. Plugging in mid-watch restores instant capture; unplugging stands
    /// the camera down (deferred, so a simultaneous unplug trigger still shoots warm).
    private func handleBatteryStateChange() {
        handleBatteryStateChange(charging: chargingNow)
    }

    /// As the plug or unplug the system reports, `charging` the new state. Internal for a test (item 190's codex-2) and
    /// for the return from a suspension, which reports what the app slept through (item 247's fable-b2).
    /// Test Sensors follows it as a watch does, for its Vision row (the owner's "A6 a").
    func handleBatteryStateChange(charging: Bool) {
        guard charging != isCharging else { return }
        isCharging = charging
        if !charging { noteBatteryWhileArmed() }   // an unplugging (BACKLOG 265's group 6, part 8)
        objectWillChange.send()   // the arm check's Vision line follows the charger (item 258's mythos-5)
        // Test Sensors runs only disarmed: arming ends it. An armed session's sensors run under the "Calibrated" card
        // too, so a charger change there applies the setting at once (ADR 0089; item 247's D1).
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

    /// Test Sensors' camera, kept as the armed watch keeps it (item 190's codex-2, the owner's "A6 a"): warmed for the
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
              !isCapturingUntilClear else { return }   // the card too (ADR 0089; item 247's D1)
        standDownCamera()
    }

    /// Stands the camera down, and Vision with it: a frame still on its way, or from a warm-up still running, counts for
    /// nothing until the engine has the camera up again, and that warm-up's late answer writes nothing (no tap state, no
    /// failure notice), as at the disarm (item 190's codex-5 on 29d6501 and deepseek-1 on 1c083ab, the owner's "a").
    /// Every stand-down the engine decides comes here. Nothing while a capture has the camera: its release decides then
    /// (BACKLOG 265's group 2, B's rule 1; ADR 0111). Internal for MonitoringEngine+TestSensors.swift.
    func standDownCamera() {
        guard !capturePipeline.isBusy else { return }
        noteVisionStopped(.stoodDown)   // on battery under Auto, once Vision ran or was to: its outage's stop (BACKLOG 265's group 3, part 4)
        stopCamera()
    }

    /// The stop itself, with no gate: the stand-down's bookkeeping, then the camera's stop. The disarm calls it directly,
    /// so no capture holds its stop back (BACKLOG 265's group 2, B's rule 1). The count moves before the stop reaches the
    /// camera, so a warm-up decided earlier cannot be admitted behind the stop and start the camera after it (the end
    /// look's -8).
    private func stopCamera() {
        noteCameraStoodDown()
        camera.shutDown()
    }

    /// The camera stood down, by the engine or by a capture's timeout (the pipeline's quarantine,
    /// `captureCameraQuarantined`): a stop moves the camera's count, so a warm-up still on its way is dropped at the camera's
    /// queue and its late answer is stale (BACKLOG 265's group 2, B's rule 2), and Vision counts frames for nothing until
    /// the engine has the camera up again (item 190's deepseek-1 on 1c083ab, codex-1 and deepseek-1 on f476178).
    private func noteCameraStoodDown() {
        _ = camera.moveAdmissionCount()
        visionMonitor?.cameraStoodDown()
    }

    // MARK: - Arming flow

    /// Step 1: user tapped Arm → show the Guided Access coaching screen.
    /// Evidence metadata's device name: the owner's label if set, else the (generic on
    /// modern iOS) system name. Refreshed each arm so a Settings edit takes effect (F-24), and when
    /// Settings closes (round o, GPT-6-n.5); a new name tells the screens that read it, Home's list
    /// of the other devices armed among them.
    func refreshDeviceName() {   // internal for MonitoringEngine+SettingsGuard.swift
        // Unlabeled fallback is the MODEL name, not `UIDevice.name` — iOS hands apps a
        // generic "iPhone" there, which made every unlabeled device's mirrors anonymous
        // (owner's call, 2026-08-30: two "iPhone Air"s in a log beat two "iPhone"s).
        let name = Self.sanitizedDeviceLabel(
            settings.deviceLabel,
            fallback: DeviceInfo.marketingName(forIdentifier: DeviceInfo.modelIdentifier))
        guard name != DeviceInfo.name else { return }
        objectWillChange.send()
        DeviceInfo.name = name
    }

    /// Pure (unit-tested). The label rides in every cloud record and cross-device alert, so
    /// it is bounded here at the source (34 review, validation) — an unbounded free-text
    /// field has no business inside evidence metadata.
    nonisolated static func sanitizedDeviceLabel(_ raw: String, fallback: String) -> String {
        let label = raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)
        return label.isEmpty ? fallback : String(label)
    }

    /// Pure (unit-tested). The tamper warning is owner-authored free text rendered
    /// full-screen at trigger time — same rule as the device label (R1-L4, "store intent,
    /// clamp at use"): bounded at the render so no stored value, however it got there,
    /// can turn the alert screen into an unbounded scroll, and blank falls back to the
    /// default so a cleared field can't blank the tamper screen.
    nonisolated static func sanitizedAlertMessage(_ raw: String, fallback: String) -> String {
        let message = raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)
        return message.isEmpty ? fallback : String(message)
    }

    // MARK: - Pro gating (snapshot at arm; "store intent, clamp at use")

    /// What this visit of Test Sensors has to itself; nil while it is closed.
    var testSensorsVisit: TestSensorsVisit?
    /// Pro for the sensors and the camera that run now: an armed session's, or Test Sensors' own while it is open.
    private var sensorsPro: Bool { testSensorsVisit?.pro ?? armedPro }
    private var effectiveSensors: Set<SensorType> { settings.effectiveEnabledSensors(pro: sensorsPro) }
    private func sensorEnabled(_ t: SensorType) -> Bool { effectiveSensors.contains(t) }
    var effectiveCameraPosition: CameraChoice { settings.effectiveCameraPosition(pro: sensorsPro) }
    var effectiveCaptureMode: CaptureMode { settings.effectiveCaptureMode(pro: sensorsPro) }

    /// Pushes the tamper fact to CloudKit only for a Pro/in-trial session — the free tier
    /// keeps evidence on-device. Single choke point so every push is gated identically.
    /// Cloud is allowed when this session armed as Pro (the `armedPro` snapshot) OR the user
    /// is Pro right now. The `||` only ever ADDS capability, so it can't downgrade a live
    /// session — and because each arm takes the answer afresh and the disarm lets go of it, the snapshot is
    /// never stale outside a live session. (It used to survive
    /// disarm, which left `cloudAllowed` true for a lapsed-trial user and let a connectivity
    /// change re-establish the push subscription off-session.) The non-session retry path
    /// stays on the strict `entitlements.proActive` gate (`retryPendingSync`) regardless.
    /// This is the coherent gate for every mid-session cloud call — exfiltrate, the fast
    /// fact-push, and the reconnect subscription (P-01).
    var cloudAllowed: Bool { armedPro || entitlements.proActive }

    /// Whether the camera session should be kept warm right now, per the user's
    /// battery-readiness setting and the current charging state. Internal for MonitoringEngine+TripwireOutages.swift: a
    /// frame counts for Vision's outages only with the camera warm under this policy (BACKLOG 265's group 3, part 4).
    var cameraShouldBeWarm: Bool {
        settings.isEnabled(.camera) && settings.cameraReadiness.keepsCameraWarm(charging: isCharging)
    }

    // MARK: - Camera warm-up at arm (the bounded warm-up itself is EvidenceCapturePipeline.withDeadline)

    /// Brings up the session for whichever camera(s) the settings select — used both
    /// for the pre-arm warm and when Auto flips back to warm (device plugged in).
    ///
    /// One user of the camera at a time (BACKLOG 265's group 2; ADR 0111): nothing while a capture has the camera, whose
    /// release decides then (B's rule 1). Each call is a new decision: it moves the camera's count, and the warm-up carries
    /// the count's new value, so the camera's queue drops it once anything later has moved the count (rule 2): a newer
    /// decision, a stop, a capture's claim, the siren taking the microphone. Its timeout, its success, the Vision tap's
    /// state and its failure notice are this request's only while the count is still its own.
    func warmActiveCamera() {
        guard !capturePipeline.isBusy else {
            // Still held by a capture whose time ran out earlier, before this arm or on battery: Vision's outage (BACKLOG 290).
            if capturePipeline.holdsExpiredCapture { noteVisionAwaitsTheCamera(.captureStuck) }
            return
        }
        guard settings.isEnabled(.camera) else { return }
        // Never asked yet (Guided Access blocked the ARM tap's ask, item 69): no warm-up and
        // no "camera unavailable" notice — the arming screen carries the honest one.
        guard camera.videoPermission != .notDetermined else { return }
        noteVisionAwaitsTheCamera()   // Vision's outage if it does not run (BACKLOG 290)
        syncVisionTap()
        visionMonitor?.cameraWarming()   // Test Sensors' Vision row: no frames until this warm-up finishes (item 190's codex-3)
        // Warm the shape the NEXT CAPTURE will actually use, not the configured one.
        //
        // These two decisions used to disagree, and the disagreement was expensive. Warming
        // used `effectiveCaptureMode` (a clip → mic attached), while every capture during an
        // alarm uses a still (no mic, F4: `ResponseTable`). So each trigger rebuilt the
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
        // A warm-up onto another lens than the camera last ran pauses Vision until its own completion (item 252's
        // mythos-B2): frames carry no lens, so one from the lens before must not count against the new one.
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
        // Both cameras run: the engine's own rear notice from an earlier fallback is no longer true (the end look's -5).
        if target == .both, state == .running { clearCaptureNotice(matching: Self.bothFallbackNotice) }
        if state == .interrupted { noteCameraHeldByIOS() }   // it started, and iOS has it (BACKLOG 290)
        // One camera left stopped: iOS's notice of it is taken only from the countdown on, so the first arming screen hears it
        // from this answer (BACKLOG 290).
        if state == .notRunning { reportCameraWarmupFailure(CameraController.CameraError.sessionNotRunning) }
        noteEngineWarmUpAnswered()
        return .done
    }

    /// A warm-up answered that iOS has the camera: Vision's stop in a live armed session, and the interruption's line where no
    /// other camera line shows, from the ARM tap on (full-65).
    private func noteCameraHeldByIOS() {
        noteVisionStopped(.interrupted)
        if cameraNotice == nil { tripResponder.noteCameraHeldAtAStart() }
    }

    /// The engine's fallback after a failed two-camera start (BACKLOG 265's group 2, B's rule 5): the front camera alone,
    /// under the same count, so a stop or a disarm landing meanwhile drops it too. It succeeds only with the front running
    /// afterwards; then the rear's notice shows, where no other notice does. A front iOS has interrupted writes no rear's notice,
    /// only the interruption's own (the end look's -3; full-65). A failing front gives the warm-up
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
    /// now (item 190's codex-2 on 63e77b0 and codex-1 on 6223aae, the owner's "a"), and Vision's pause across a lens change
    /// ends (item 252's mythos-B2).
    private func engineWarmUpRan(_ admission: Int) {
        guard camera.admissionIsCurrent(admission) else { return }
        endTheWaitForTheCamera()
        visionMonitor?.cameraWarmed()
        visionMonitor?.endLensPause()
    }

    /// A current engine warm-up answered, whether it ran, failed or timed out (as 1.14 did after any; BACKLOG 265's group
    /// 2): the Vision tap's state and the microphone's notice, from the setup as it stands.
    private func noteEngineWarmUpAnswered() {
        visionMonitor?.tapActive = camera.visionTapActive
        visionTapUnavailable = (camera.visionTapActive == false)
        refreshMicNotice()
    }

    /// Permission preflight (F7): a denied camera or microphone must be surfaced at ARM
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
        // A camera never asked is said by its own line, with each screen's step (W5; BACKLOG 265's group 6, part 1 (d)).
        // Clips need the mic as much as the Sound tripwire does (34.H12): with Sound off
        // and clip capture on, a denied microphone meant every clip recorded SILENTLY with
        // no warning anywhere — discovered only on playback, after the incident. The arm's needs decide it, so Siren
        // mode's photos bring no denied-clip warning (part 1 (a)).
        if armNeeds.microphone, camera.microphonePermission == .denied {
            audioNotice = "Microphone access is denied - the Sound tripwire won't run and video clips will have no audio. Allow Microphone in iOS Settings → Privacy."
        }
    }

    /// Pure (unit-tested). Whether a denied microphone deserves a warning at arm time: the
    /// Sound tripwire needs it, and so does clip capture — a clip session without a mic
    /// records silently (34.H12).
    nonisolated static func micPermissionMatters(audioSensorOn: Bool, cameraOn: Bool,
                                                 captureIsClip: Bool, multiCam: Bool = false,
                                                 clipAudioOn: Bool = true) -> Bool {
        // In multi-cam ("Both") mode the clip half is moot: those clips carry no audio track
        // by design (31.F10, disclosed) — a GRANTED mic records nothing either, so a denied
        // one is not the reason and the warning would mislead (eighth review, L9). The same
        // holds when the owner keeps clip audio off (item 69). The Sound tripwire's claim on
        // the mic stands in every mode.
        audioSensorOn || (cameraOn && captureIsClip && !multiCam && clipAudioOn)
    }

    /// Pure (unit-tested). A clip session attaches the microphone only when the owner turned
    /// "Record audio in clips" on AND iOS has granted the microphone (item 69).
    nonisolated static func clipAudioAllowed(setting: Bool, micGranted: Bool) -> Bool {
        setting && micGranted
    }

    /// After a warm-up (item 73, review 1 R7): a clip session that asked for the microphone and
    /// could not attach it records silent clips although the owner asked for sound — the
    /// denied-permission notice never covered this, and the console line reached nobody.
    private func refreshMicNotice() {
        guard camera.micUnavailableForClips else { return }
        audioNotice = "The microphone couldn't be attached to the camera - video clips will have no sound."
    }

    /// The camera refused, or barred by a restriction, as the arm finds it and as a warm-up that fails for it says.
    static let cameraRefusedNotice = "Camera access is denied - no photo or video evidence can be captured. Allow Camera in iOS Settings → Privacy."
    /// A warm-up that failed with nothing more precise to say; iOS's own error goes to the system log alone.
    static let warmUpFailedNotice = "Camera unavailable - evidence capture may fail. Check camera permission."
    static let bothUnsupportedNotice = "This device doesn't support multi-cam - “Both” captures the front camera only."

    /// The camera's line once a warm-up has failed for `failure`, over the line shown before (BACKLOG 290): the failure always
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
        if line != cameraNotice { cameraNotice = line }
    }

    /// Pure (unit-tested). Only the RECEIVING side is at stake: the cross-device
    /// subscription fires server-side, so the sending device needs no notification
    /// permission — but a device that cannot show the "tamper detected" push must say so
    /// instead of implying it will arrive (34.H7). Silent on the free tier and when the
    /// owner has the feature off — there is no alert to miss.
    /// What keeps a received alert back on this device (item 253's N3; the owner's N13, approved 2026-11-20).
    nonisolated static let timeSensitiveOffLine = "Time Sensitive is off for Malinois, so alerts from your other devices "
        + "won't break through a Focus that doesn't allow Malinois."   // the owner's words (gpt-6.2-astra-m.13)
    nonisolated static let scheduledSummaryLine = "Malinois's notifications go to the Scheduled Summary, so alerts from "
        + "your other devices can arrive late."
    nonisolated static let soundsOffLine = "Sounds are off for Malinois's notifications, so alerts from your other devices "
        + "arrive silently."

    /// The owner's words, 2026-12-22 ("Approve all"; BACKLOG 290's number 30).
    nonisolated static let shownNowhereLine = "Lock Screen, Notification Center and Banners are all off for Malinois's notifications, so "
        + "you may not see alerts from your other devices here."

    /// What iOS said of this device's notifications at the last refresh (item 253's N3; ADR 0101's decision 6).
    struct NotificationFacts: Equatable, Sendable {
        var authDenied = false
        var registrationFailed = false
        var timeSensitiveOff = false
        var scheduledSummary = false
        var soundsOff = false
        /// iOS has never been asked for notifications on this device.
        var authUndetermined = false
        /// Allowed, and shown in none of the places iOS has for them (BACKLOG 290's number 30).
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
    /// Sets what iOS said of this device's notifications, as a refresh would (round m2's tests).
    func setNotificationFactsForTesting(_ facts: NotificationFacts) {
        notificationsRead = true
        notificationFacts = facts
    }
    /// How often the log was searched for another device's record (BACKLOG 290).
    private(set) var otherDeviceSearchesForTesting = 0
    #endif

    /// Since 1.14 it also says what keeps a shown alert back (item 253's N3; ADR 0101): Time Sensitive off, the
    /// Scheduled Summary, sounds off, in that order, after a refusal or a failed registration, which say it alone; and so, since
    /// 1.17, does an alert that iOS shows nowhere (BACKLOG 290's number 30).
    nonisolated static func notificationNotice(authDenied: Bool, registrationFailed: Bool,
                                               notifyOtherDevices: Bool, pro: Bool, timeSensitiveOff: Bool = false,
                                               scheduledSummary: Bool = false, soundsOff: Bool = false,
                                               shownNowhere: Bool = false) -> String? {
        guard pro, notifyOtherDevices else { return nil }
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

    /// Pure (unit-tested; item 69 leg 10, item 73): whether evidence from ANOTHER device on the
    /// account has reached this log.
    /// A device's own pre-reinstall records come back mirrored through the launch restore
    /// (item 67), so "any mirrored record" showed the notifications line on a single-device
    /// account after any reinstall (leg 10 on 43, fail-accepted). Only a record stamped with
    /// another device's name counts; a relabelled device sees the line once, and Hide covers it.
    nonisolated static func otherDeviceSeen(events: [Event], thisDevice: String, thisDeviceID: UUID? = nil) -> Bool {
        events.contains { event in
            guard event.isMirrored else { return false }
            if let id = event.sourceDeviceID, let thisDeviceID { return id != thisDeviceID }   // ADR 0113
            return event.sourceDevice != thisDevice
        }
    }

    /// Home's Hide button (item 69): remembered per install; Settings → iCloud keeps the ask.
    func hideNotificationAsk() {
        OnboardingState.notificationAskHidden = true
        objectWillChange.send()   // the invitation reads the flag (GPT-6-m2.13)
    }

    /// Pure (unit-tested). iOS shows no permission alert while Guided Access is on, so an ARM
    /// tap under it cannot ask for the camera (item 69, leg 11 on 40): the arming screen says
    /// so when the camera is needed and has never been asked.
    nonisolated static func cameraAskBlocked(guidedAccessOn: Bool, cameraNeeded: Bool,
                                             undetermined: Bool) -> Bool {
        guidedAccessOn && cameraNeeded && undetermined
    }

    /// Pure (unit-tested). Whether Home should offer the notifications prompt (item 69): only
    /// a device that will RECEIVE cross-device alerts is asked — Pro, iCloud ready, Cross-device
    /// alerts on — only while iOS has never been asked, only once evidence from ANOTHER device
    /// on this iCloud account has arrived in this device's log (a record stamped with another
    /// device's name — `otherDeviceSeen`; owner ask 2026-09-05 —
    /// "that number will be very small for a while") or, since 1.8.2, once this installation has
    /// been verified for iCloud (`verified`; item 155's A11: two devices with one name, or an
    /// account with no events yet, never saw it), and not after the owner tapped Hide.
    nonisolated static func notificationAskIsDue(authUndetermined: Bool, notifyOtherDevices: Bool,
                                                 pro: Bool, cloudReady: Bool,
                                                 otherDeviceSeen: Bool, verified: Bool = false, hidden: Bool) -> Bool {
        authUndetermined && notifyOtherDevices && pro && cloudReady && (otherDeviceSeen || verified) && !hidden
    }

    /// Whether a user-initiated arm is currently blocked for want of Guided Access.
    /// Drives the arming screen, which offers both remedies (turn GA on, or lift the
    /// requirement for this arm) rather than dead-ending.
    var armingBlockedByGuidedAccess: Bool {
        armingFlow.armingBlockedByGuidedAccess
    }

    /// Drives the ARM control. Published so the button can disable itself and say why.
    var armingBlockedByEntitlementCheck: Bool {
        armingFlow.armingBlockedByEntitlementCheck
    }

    /// The bar Motion's calibration learned for this arm, in whole micro-g with its sensitivity, when Motion is on
    /// (BACKLOG 265's group 6, part 2 (b)): the "armed" record's two facts; the sensitivity and the number of readings when the
    /// calibration got too few to learn one (BACKLOG 290); nil otherwise.
    var armedMotionBar: (microG: Int?, sensitivity: Sensitivity, readings: Int?)? {
        guard sensorEnabled(.motion), let motion = monitors[.motion] as? MotionMonitor, motion.isEnabled else { return nil }
        if let bar = motion.calibratedBar { return (microG: bar.microG, sensitivity: bar.sensitivity, readings: nil) }
        guard motion.calibrationLearnedNothing else { return nil }
        return (microG: nil, sensitivity: motion.sensitivity, readings: motion.calibrationReadingCount)
    }

    /// Why Device motion, on, can't trip, while the arming list shows (`MotionMonitor.silence`; BACKLOG 290).
    @Published var motionSilence: MotionMonitor.Silence?

    /// The Calibrated card's Motion words (part 2 (c)): with no estimate, W27; a raised bar, W9, on the row's criterion;
    /// otherwise today's "Very stable" or "Stable" by the noise.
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
                // F7: a dead recorder reports the -160 floor, which the thresholds below
                // would praise as "Very quiet" — a failure dressed as excellence.
                audioQ = Self.microphoneUnavailableWords
                audioD = a.allowed ? AudioMonitor.didNotStart : "check mic permission"
            } else if a.calibrationHeardNothing {
                audioQ = AudioMonitor.heardNothing   // no level to give: the one it starts from is no measurement
            } else {
                let db = a.calibratedBaselineDB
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
        // OBSERVED one, not the optimistic default (R1-L2): before NWPath's first report — the
        // crash-recovery re-arm at launch — no path has been seen, or a later offline trigger
        // force-sirens in Stealth on a false jamming call. A path seen later counts (ADR 0100).
        tally.connectionSeen = connectivity.observedOnline
        tally.lastMotionTrip = nil
        for (_, m) in monitors where m.isEnabled { m.start() }
        startRefractorySweep()
        // Live from here, so that its first records and the first checks below find a live session.
        let watch = ArmedSession.Watch(id: UUID(), since: Date())
        guard armedSession.goLive(run: run, as: watch).admitted != nil else { return }   // asked in this step; refused, nothing may say "armed"
        markWatchLive()              // recoverable from THIS moment, not from covert (review 1, F1)
        UserDefaults.standard.removeObject(forKey: Self.cancelRunKey)   // the next cancel is its own (item 169's codex-1)
        UserDefaults.standard.removeObject(forKey: Self.countdownLapseRunKey)   // and the next countdown lapse (neon-6)
        UserDefaults.standard.removeObject(forKey: Self.unfinishedRunKey)   // and the next that does not complete (BACKLOG 290)
        logWatchStart(watch.id)      // "armed", after an owed reinstall record (item 148's 5)
        noteGuidedAccessEndedWhileArming()
        startHeartbeat(session: watch.id)   // item 52: its beats name this record
        armingFlow.consumeLiftSpree() // the watch going live consumes the lift spree (R3-8, narrowed by item 73 R3.4)
        OnboardingState.hasArmedOnce = true   // the first-arm Guided Access auto-lift is now spent (68)
        if guidedAccessEnabled { OnboardingState.hasArmedUnderGuidedAccess = true }   // item 240's D3: the steps fold
        startThermalSentinel()           // item 38; idempotent within a watch
        startClockWatch()                // item 113
        observeArmedEntries()            // BACKLOG 265's group 6, part 8
        noteBatteryWhileArmed()          // a phone already low at go-live
        // Reconcile the camera to the readiness policy at go-live: charging may have
        // changed during the grace/calibration since beginArming's pre-warm decision.
        isCharging = chargingNow
        if cameraShouldBeWarm { warmActiveCamera() } else { standDownCamera() }
    }

    /// Recomputes the "siren too quiet to be heard" warning. Reads `outputVolume` on the
    /// *inactive* shared audio session — the property reflects the system volume without
    /// us activating a session, so we don't risk ducking or interrupting other audio just
    /// to sample it (deliberately conservative per M-02; on-device confirmation pending).
    /// Called at `beginArming` and re-sampled at `confirmGuidedAccessAndStartGrace` — the
    /// point just before the grace step that actually renders the warning (V-06).
    private func refreshSirenVolumeWarning() {
        var volume = AVAudioSession.sharedInstance().outputVolume
        #if DEBUG
        if let outputVolumeForTesting { volume = outputVolumeForTesting() }
        #endif
        let low = aSirenCanSound && volume < 0.5
        if low != sirenVolumeLow { sirenVolumeLow = low }   // asked each second while the arming screens show (m.10)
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
        // Use the effective (Pro-aware) set: the audio tripwire is Pro, so on the free tier
        // its monitor stays disabled (the other tripwires are always free).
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
    /// (seventh review, #4: that read was half of the cross-queue race).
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
        noteSirenOutcome(of: ended)
        // The network's alarm had the screen bright for up to two minutes. Its going dark is no movement: Vision's event of it would start the alarm again, with
        // nobody there. Not where the screen stays lit: a photo's light tells of its own end, and the PIN pad is as bright as before. An ordinary warning's
        // end is not told: it would cost some seconds of Vision after each.
        if ended?.kind == .theNetwork, !captureFlash, !disarmEntryActive { visionMonitor?.lightWentOff() }
        siren.stop()
        resumeAudioAfterSiren()
        refreshBrightness()
    }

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
    /// **What gets released is the microphone, not the camera** (BACKLOG 17). The original fix
    /// shut the whole session down, which was correct and verifiable under submission pressure
    /// but coarser than the conflict requires: only the mic input holds the audio session. The
    /// video pipeline can keep running, which matters now that the vision tripwire exists —
    /// it stays watching through the alarm rather than going blind for its entire duration,
    /// at exactly the moment someone is most likely to be moving in front of the lens. It also
    /// spares the following trigger a ~1–2 s cold start.
    ///
    /// Nothing is lost on the capture side: `ResponseTable` already collapses clips to
    /// stills whenever an alarm sounds or is about to (F4), so the movie output is idle during
    /// an alarm regardless — and a clip's audio track during a blaring siren records the siren.
    ///
    /// The ordering discipline is unchanged and is load-bearing: the session deactivates the
    /// app's audio session when its mic goes away, and firing that off without waiting means
    /// the release lands a second or two later and kills a just-started alarm — heard as the
    /// siren sounding briefly and then dying. So await the release, then sound. Releasing is
    /// safe: this trigger's evidence is already captured and pushed by the time any response
    /// fires. The wait is bounded since 1.8.1 (item 152's lead 6): a session queue that never
    /// answers must not keep the alarm silent, and a release that lands late restarts it.
    func sound(_ kind: Shown.Siren, lasts: Shown.Lasts) {
        noteVolumeWhileArmed()   // as an alarm is about to sound (BACKLOG 265's group 6, part 8)
        if sensorEnabled(.audio) { monitors[.audio]?.stop() }
        audioPausedForSiren = true
        let mustReleaseMic = effectiveCaptureMode.isClip && settings.isEnabled(.camera)
        // An engine warm-up asked before this, which may want the microphone for clips, is dropped at the camera's queue
        // instead of attaching it under the alarm (BACKLOG 265's group 2, B's rule 4). The release itself has no gate.
        if mustReleaseMic { _ = camera.moveAdmissionCount() }
        let itsAlarm = alarm.up?.number
        Task { @MainActor in
            // Release the microphone, not the camera (BACKLOG 17). The conflict is over the
            // audio session, which only the mic input holds — so the video pipeline can keep
            // running, and the vision tripwire keeps watching through the alarm instead of
            // going blind for its whole duration.
            var releasedInTime = true
            if mustReleaseMic { releasedInTime = await releaseMicForSiren() }   // at most timing.sirenMicReleaseWait (item 152's lead 6)
            // Its alarm may be over by now, by the disarm or the network's return, and another one up that is silent (BACKLOG 290).
            guard let itsAlarm, alarm.up?.number == itsAlarm else { return }
            // Released late, Malinois's own camera may have the audio: a refused start then names no cause (f5w5).
            if !releasedInTime { siren.noteOwnMicrophoneLate() }
            let onSpeaker = ResponseTable.sirenIsFromTheSpeaker(situation())   // in Siren mode (ADR 0062)
            guard case .ofATrip(let startsQuietly) = kind else { return siren.goFullVolume(onSpeaker: onSpeaker) }
            siren.start(rampUp: startsQuietly, onSpeaker: onSpeaker)
            // The dismiss clock runs from the audible start (item 73, review 2 R2.4): the mic
            // release above took time the interval knew nothing about, and the full-volume
            // tail of the ramp lost exactly that much.
            scheduleItsEnd(lasts)
        }
    }

    /// Resume the Audio tripwire once the siren has released the audio session.
    func resumeAudioAfterSiren() {
        guard audioPausedForSiren else { return }
        audioPausedForSiren = false
        // `.triggered` counts as watching (item 65, finding 1): an alert window that ends while
        // a capture is still in flight must not leave the Sound tripwire stopped for the session.
        guard Self.audioMayResume(state: state) else { return }
        if sensorEnabled(.audio) { monitors[.audio]?.start() }
        if sessionPhase == .watching, cameraShouldBeWarm { warmActiveCamera() }   // undo the release above — never mid-capture
    }

    /// Stop the Audio tripwire while a clip records WITH audio (F-14): a capture session that
    /// takes the microphone seizes the app's audio session, which otherwise silently interrupts
    /// our metering recorder; making the contention deliberate means the recorder isn't left
    /// stalled after the clip. This pause releases only metering, preserving the shared audio
    /// session that the already-warm camera needs to record sound. A clip that takes no microphone — the default since item 69's
    /// clip-audio setting — has nothing to contend for, and the tripwire keeps listening through
    /// it (item 73, review 1 R2 (a)); the monitor's own self-heal covers a video-only session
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
        // capture until disarm (item 65, finding 1; shipped that way in 1.2).
        if Self.audioMayResume(state: state), sensorEnabled(.audio), !audioPausedForSiren {
            monitors[.audio]?.start()
        }
    }

    /// Pure (unit-tested; item 65, finding 1). The Sound tripwire may be restarted after a pause
    /// while the watch is live — armed, or mid-response (`.triggered`, the state every capture
    /// runs in). Never on the way to disarmed, where the monitors are being stopped.
    nonisolated static func audioMayResume(state: MonitoringState) -> Bool {
        SessionPhase(state: state, sensorsStarted: false).covert   // ADR 0089
    }

    // MARK: - The jamming response (connectivity blackout): in MonitoringEngine+Jamming.swift

    // MARK: - The camera chosen for a capture

    /// How the phone lies, for Auto: read while the phone is armed or Test Sensors is open (BACKLOG 290, full-2).
    let phonePosition = PhonePosition()

    /// From the ARM tap, or Test Sensors' opening, to its end: with Auto chosen and the camera on, how the phone lies is read.
    func readHowThePhoneLies() {
        if effectiveCameraPosition == .auto, settings.isEnabled(.camera) { phonePosition.start() }
    }

    /// The phone has lain one way for a while (`PhonePosition.onSettled`): Auto's lens is chosen again where the camera is kept warm
    /// on the other one, or was last asked onto it, as after a phone laid down once the armed session was live, put back after a
    /// photo in the hand, or knocked just before going live (full-8). Vision pauses and re-anchors as at every change of lens
    /// (`warmActiveCamera`). A photo or clip that has the camera, and a trip still answered, choose at their own end.
    private func chooseAutosLensAgain() {
        guard effectiveCameraPosition == .auto, cameraShouldBeWarm, !isHandlingTrigger,
              sessionPhase.runningAndIdle || (dryRunActive && visionTapWanted) else { return }
        let lens = nextPicture.lens
        if camera.visionLens != lens || lensAskedFor != lens { warmActiveCamera() }
    }

    /// Whether the phone lies face down (screen hidden, rear lens up), for the "Auto (Rear when face down)" camera: by the
    /// accelerometer, or, with no reading of the last second, by the orientation iOS reports, which stands still under Portrait
    /// Orientation Lock (full-2). Not for any other orientation, propped and standing included — Auto cannot know which side of an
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
    /// reconnect, the launch, or the Event Log (item 79). The log's banner used to show its
    /// spinner only for its OWN request, which the single-flight guard turns away at once when
    /// a sweep is already running: the spinner vanished while rows were still turning green.
    @Published private(set) var pendingSweepActive = false

    /// True while the sweep waits out a throttle or an outage between passes (item 79). The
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
        // warning drops its tip from then on (item 107). A countdown cancelled before going live
        // does not count. Recorded here, not by the screen, so a test can run it (the test-suite
        // audit's P4).
        if sessionPhase.covert { OnboardingState.hasDisarmedOnce = true }
        // An automatic re-arm stopped before its watch went live: only the PIN on its countdown reaches here then
        // (`cancelArming` refuses it, R-04), and no "disarmed" record follows. On the record as a cancelled countdown is,
        // and pushed as one, so on Pro the other devices hear of it the same way (item 168's deepseek-5: the stop left nothing).
        if armWasAutoRecovered, sessionPhase == .countdown || sessionPhase == .calibrating {
            logStateChange("armingCancelled")
        }

        // 2. The session's number counts no more, so an answer still under way is late from here and brings nothing back, and no
        // move is admitted but the end. Its Pro answer, its ID, its start and its brightness hold until step 8, for what is
        // written and given back below: an entry goes where the session's others went, though the trial ran out meanwhile.
        armedSession.stopsCounting()

        // 3. What is the owner's, and what a flood has still to say.
        // A correct PIN means the owner: anything captured while the pad was open, since the last wrong PIN on it, was their
        // own handling, so attribute it rather than spamming the log with it. The coordinator
        // tears its own state down (which clears the @Published mirror) and hands back the set.
        let ownerHandled = disarmEntry.takeOwnerEventsOnDisarm()
        if !ownerHandled.isEmpty {
            eventStore.markOwnerAttributed(ownerHandled)
            reExfiltrateOwnerAttributed(ownerHandled)   // update the cloud copy too (R-06)
        }
        tripResponder.sealFloodAtDisarm()   // a flood still open sends its final count (item 247's D2)

        // 4. The capture, the warning and the siren.
        capturePipeline.cancelUntilClear()
        let ended = alarm.end(at: lapseNow)
        _ = alarm.stopWaiting()   // the owner's PIN: a warning the pad held back is owed no more (item 167's A1)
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
        stopThermalSentinel()   // item 38
        endCoveredScreen()            // before "disarmed" (BACKLOG 290)
        settleTheLoss()               // as is a lost network that has lasted; it gets no return here
        stopObservingArmedEntries()   // BACKLOG 265's group 6, part 8
        clockWatch.stop()       // item 113
        // The disarm's stop has no gate (BACKLOG 265's group 2, B's rule 1): beside a capture's quarantine above, it stops
        // the camera, and its move of the count makes a warm-up still running stale (review 3, R3.1).
        stopCamera()

        // 6. "disarmed", for a session that was live: cancelling the arming flow before it goes live makes no such entry. The
        // auditable proof of exactly when protection stopped, written (and journaled, synchronously) BEFORE the armed marker goes,
        // so a crash between the two leaves a recoverable session rather than neither the record nor the marker (item 73,
        // review 3 R11).
        let end = Date()
        if let watch = armedSession.watch {
            logStateChange("disarmed")
            noteDisarmForRatingRequest(watchStartedAt: watch.since)   // a calm watch may ask for a rating (item 137)
            noteDisarmForWalkthrough()   // in the same step, as the rating request waits for it (BACKLOG 290)
        }

        // 7. The brightness, the marks a launch reads and the published name.
        releaseCovertScreen()

        // 8. The heartbeats (item 52), and the session itself: a live watch is the last completed one from here. Its Pro answer goes
        // with it: kept, it let a later return of the network set the alerts up again for an owner no longer on Pro.
        stopHeartbeat()
        tripResponder.clearTriggerStateAfterDisarm()
        armedSession.end(at: end)
        resetGuidedAccessScreenHold()   // auto-lock back, or held a while under Guided Access (item 92)
        moveCompleted(.end)
    }

    /// Where a run of cancelled countdowns is kept between launches (item 169's codex-1): its record and its last cancel.
    nonisolated static let cancelRunKey = "com.malinois.arming.cancelRun"
    /// And a run of countdowns during which Malinois was closed ("Arming did not complete"; BACKLOG 290).
    nonisolated static let unfinishedRunKey = "com.malinois.arming.unfinishedRun"

    /// The longest quiet between two cancels of one run (item 169's codex-1).
    nonisolated static let cancelRunGap: TimeInterval = 600

    /// A cancel this long or more after the last one the other devices were told of is a record of its own, uploaded and
    /// alerted as any cancel is (item 258's mythos-6): within it, cancels count on that record; a minute bounds the alerts.
    nonisolated static let cancelToldGap: TimeInterval = 60

    /// The first cancels of a run each have a record, and an alert, of their own, as the first times Malinois leaves the screen do
    /// (`maxLapseRecords`; full-77, BACKLOG 290): with every cancel of the first minute on one record, someone else's Cancel right
    /// after the owner's own left the phone unarmed and no device told of it.
    nonisolated static let cancelsToldEach = 5

    /// How long a cancel that counts on its run's record waits for the log's queued write (item 171): a clip being
    /// stored ahead of it can hold the queue for seconds, and the owner's cancel must not wait that out.
    nonisolated static let cancelWriteWait: TimeInterval = 2

    /// How long Start countdown waits for the ARM tap's save of the log, where it has not ended yet (full-15).
    nonisolated static let armSaveWait: TimeInterval = 1

}

// MARK: - Disarm-entry host (1.3 step 7)

extension MonitoringEngine: DisarmEntryHost {
    var isSessionActive: Bool { countdownHasBegun }
    func disarmPresentationChanged() {
        refreshBrightness()
        presentOwedAlertIfDue()
    }

    /// Shows the warning the PIN pad's quiet window held back (item 167's A1), once that window has ended or the pad has
    /// closed without a correct PIN, and not while the owner may still be typing, whatever repaints the screen; one
    /// already up is kept alive instead. A disarm clears what is owed.
    private func presentOwedAlertIfDue() {
        guard !disarmEntry.warningSuppressed, let owed = alarm.stopWaiting() else { return }
        carryOut(shown(.theTypingEnds(somethingWaits: true)), capture: owed)   // with the warning's own capture (f5v4)
    }
}

// MARK: - Capture pipeline host (1.3 step 5)

extension MonitoringEngine: CapturePipelineHost {
    /// The one decision about the camera when a capture lets it go (BACKLOG 265's group 2, B's rule 3; ADR 0111), from
    /// the state at that moment: a trip response still running decides at its own end, after its escalation (rule 4);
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
    /// recording, unlit from here. With no pad the light stays: the warning stands on it (`AlertMessageView.lit`; BACKLOG 290).
    func endCaptureLightBehindThePad() {
        if captureFlash, disarmEntry.isActive { setCaptureFlash(false) }
    }
    /// Alert mode's first warning during a long Until clear clip (item 152's hardening (c)): shown once the clip has
    /// recorded as long as the default 3-second clip, not when it ends, up to two minutes later while the tampering
    /// itself keeps it recording. The clip goes on; the response's own decision after the capture extends the warning.
    /// The usual rule decides it (held back while the owner types their PIN, and shown after: item 167's A1); Stealth
    /// shows none, and Siren mode records no clip (F4).
    func untilClearClipReachedWarningTime() {
        guard isUnderWay else { return }
        carryOut(shown(.aLongClipHasShownEnough))
    }
    /// Skipped while the disarm PIN pad is up, which the armed screen never covers with the light (BACKLOG 276's neon-2:
    /// a light asked for then raised the screen to full and lit nothing). Not for the warning, which says that a recording is made
    /// and stands on the light (BACKLOG 290).
    var mayFlashScreen: Bool { !disarmEntry.isActive }
    func setCaptureFlash(_ on: Bool) {
        if captureFlash, !on { visionMonitor?.lightWentOff() }
        captureFlash = on
        refreshBrightness()
    }
    /// Each look of an until-clear clip: every tripwire ready to fire again, the motion and camera tripwires measuring from
    /// where things are now and not from where they were at arming, and Sound from the level it has adapted to. A phone left
    /// in a new pose, a scene that changed and stayed changed, or a room at a level Sound has taken in is quiet (item 204,
    /// TestFlight 83: it tripped at every look, and the clip ran to its ceiling with nothing moving). A sound above the bar
    /// still holds the clip open, up to that ceiling: something is audibly going on. The trigger has fired by now, and the
    /// response's end moves the same baselines (`resetForTheNextTrip`), so a slow mover hides nothing: the armed watch trips on it afresh.
    /// During a noise's clip nothing has tripped: Sound alone is made ready, and the others stay as they are until something joins (BACKLOG 290).
    func rearmTripwiresDuringCapture() {
        if tripResponder.isAnsweringANoiseAlone { return tripRebaselineSensor(.audio) }
        for (_, m) in monitors where m.isEnabled { m.rearmAndRebaseline() }
    }
    func suppressVision(for seconds: TimeInterval) { visionMonitor?.suppress(for: seconds) }
    func captureLampWentOff() { visionMonitor?.lightWentOff() }
    /// A capture let the camera go: the arm's line about a capture whose time ran out goes (a notice that replaced it
    /// stays), and the camera is decided once (B's rule 3).
    func captureCameraBecameAvailable() {
        clearCaptureNotice(matching: Self.stuckCameraLine)
        if outages.visionStop?.kind == .captureStuck { endTheWaitForTheCamera() }   // what follows has a cause of its own
        objectWillChange.send()   // Settings' Capture row reads whether the camera is held (full-112)
        decideCameraAtRelease()
    }
    /// A capture's time ran out and it still has the camera: Vision's outage once the threshold passes, and Sound's where it has the
    /// microphone, both until it lets go (full-193; BACKLOG 290).
    func captureCameraQuarantined() {
        noteCameraStoodDown()
        noteVisionAwaitsTheCamera(.captureStuck)
        // Not under the siren, which has the audio: Sound starts again as it ends, and its own clock with it.
        if audioPausedForCapture, !audioPausedForSiren { (monitors[.audio] as? AudioMonitor)?.captureKeepsTheMicrophone() }
        objectWillChange.send()   // as at its release: Settings may be open as the camera gets stuck
    }
    /// A two-camera start failed: this visit's of Test Sensors while it is open, the armed session's otherwise.
    func noteBothCamerasFailed() {
        if testSensorsVisit == nil { tally.bothCamerasFailed = true } else { testSensorsVisit?.bothCamerasFailed = true }
    }

    /// The arm's line when the camera is still held by an earlier capture whose time ran out (BACKLOG 265's group 2, part
    /// 2; the owner's approved words, 2026-12-02).
    static let stuckCameraLine = "Camera unavailable - an earlier capture has not finished, so photos and clips will fail. Close Malinois from the app switcher and open it again."
    /// The notice of the engine's fallback to the front camera after a failed Both (BACKLOG 265's group 2, B's rule 5), in
    /// the owner's words (b) of 2026-12-03: the one place they are written. A capture's own fallback keeps its words, which
    /// point at the event it made (`EvidenceCapturePipeline`); an engine warm-up makes no event.
    static let bothFallbackNotice = "Rear camera unavailable - photos and clips may come from the front camera only."

    func clearCaptureNotice(matching notice: String) {
        if cameraNotice == notice { cameraNotice = nil }
    }
    func report(cameraNotice notice: String?) {
        // A capture that finishes after the disarm must not leave a warning on the disarmed
        // Home (item 63 leg 6): only the next arm would have cleared it. Clearing (nil) always
        // passes; a new notice needs a live session, like the trip responder's session-event handlers.
        guard notice == nil || countdownHasBegun else { return }
        cameraNotice = notice
        // A capture-failure notice replaces the interruption text and must outlive the
        // interruption's end (item 65, finding 4; ADR 0008 §4).
        tripResponder.noteCaptureNoticeReplacedInterruption()
    }
}

#if DEBUG
extension MonitoringEngine {
    /// Drives one real upload completion without cloud networking or sweep scheduling delays.
    func uploadSnapshotForTesting(_ event: Event, throughSweep: Bool) async {
        if throughSweep { _ = await sweepUpload(event, disarmSignal: false) } else {
            await exfiltrate(event, as: .ofATrip(after: alarm.haveRunOut(at: lapseNow)), cloudAllowedOverride: true)
        }
    }

    /// Test-only (item 65, finding 1): swap one tripwire for a fake so a test can watch the
    /// engine start and stop it — the real monitors want hardware the simulator does not have.
    /// Compiled out of Release, so no shipped path can consult it.
    func replaceMonitorForTesting(_ monitor: SensorMonitor) {
        monitors[monitor.type] = monitor
        monitor.onTrip = { [weak self] type in self?.handleTrip(type) }
    }

    /// Test-only (item 144 (g)): the tripwire the engine built, so a test can check how it is wired.
    func monitorForTesting(_ type: SensorType) -> SensorMonitor? { monitors[type] }

    /// Test-only (item 77): drives the connectivity monitor by hand, so a test can take the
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
            await captureBlackoutEvidence(for: logBlackoutRecord(), of: alarm.up?.number, in: armSession, cloudAllowed: cloudAllowed)
        } else {
            await captureFloodEvidence([.motion])
        }
    }

}
#endif

/// What the evidence capture did in one alert (BACKLOG 276's f5v4): whether a capture of the alert's saved its photo or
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

/// Every duration the engine schedules against, in one place (1.3 consolidation, step 3: the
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
    /// How long a tripwire's stop lasts before it is an outage (BACKLOG 265's group 3, part 4): Sound's 30 s, for Vision.
    var tripwireOutageThreshold: TimeInterval = 30
    var floodWindow: TimeInterval = 60
    var sustainedIdleClear: TimeInterval = 30
    var floodCaptureInterval: TimeInterval = 20
    /// How long a flood's count waits at least from one send to iCloud to the next while it lasts (BACKLOG 290).
    var floodSendInterval: TimeInterval = 20
    var disarmEntryTimeout: TimeInterval = 30
    var disarmEntryCeiling: TimeInterval = 120
    var disarmCandidateWindow: TimeInterval = 8
    var disarmActivityGrace: TimeInterval = 20
    /// The longest a fresh warning waits after the PIN pad opened, whatever keys are pressed (BACKLOG 265's group 6, part 6).
    var disarmWarningCap: TimeInterval = 30
    var alertDuration: TimeInterval = 8
    /// How long the network's alarm lasts from its start, whatever comes meanwhile (BACKLOG 290).
    var networkAlarmDuration: TimeInterval = 120
    /// Item 92: disarmed under Guided Access, how long the screen stays on after Guided Access
    /// starts, a disarm or a cancelled countdown, or the app's return to the screen. Ten minutes
    /// covers setting the phone up and arming; a phone left in Guided Access still sleeps.
    var guidedAccessScreenHold: TimeInterval = 600
    /// Item 152's hardening note (b), ADR 0050's decision 8: how long "Before you arm" waits without a touch before
    /// the arm is cancelled back to Home. A minute: enough to read it, and scrolling counts as a touch.
    var firstArmBriefingTimeout: TimeInterval = 60
    /// Item 152's lead 6: how long the siren waits for the camera to release the microphone before sounding anyway
    /// (MonitoringEngine+SirenMicRelease.swift). The release is queued work that may never run (ADR 0038).
    var sirenMicReleaseWait: TimeInterval = 1.5
    /// The "calibration complete" card's dwell before the screen goes covert.
    /// The "Calibrated" card: 6 s (owner, 2026-09-05; 2 s before). The sensors are live for the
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
    /// How long an Until clear clip records before Alert mode's first warning: as long as the default 3-second clip
    /// (item 152's hardening (c)), instead of the whole clip, up to `untilClearMax`.
    var untilClearWarningAfter: TimeInterval = 3
    /// How long a camera warm-up may take before the caller stops waiting. Generous — a cold
    /// start takes ~0.5–2 s — because a false timeout costs one capture, while no bound at
    /// all is the H10 wedge shape: `AVCaptureSession.startRunning()` can block indefinitely,
    /// and an awaited warm-up hanging on the trigger path left the engine's trigger-handling
    /// flag stuck — detection dead until disarm, with nothing logged.
    var warmUpDeadline: TimeInterval = 8
    /// Whole-attempt allowance after setup/recording for light queries, capture, finalization and inspection.
    var captureFinalizationDeadline: TimeInterval = 12
    /// Item 54: how long after an interruption-class capture failure its one retry may still
    /// run once the interruption ends.
    var captureRetryWindow: TimeInterval = 120
    /// Item 54: repeats of a camera runtime error inside this window are the same storm.
    var cameraErrorDebounce: TimeInterval = 60
    /// Item 65, finding 10: how long a push that cold-launches the app waits for the
    /// entitlement check before deciding whether there is a cloud to pull from.
    var pushResolveWait: TimeInterval = 5
    /// Item 79: the pending sweep's wait between passes after a throttle or an outage — never
    /// shorter than the floor, never longer than the ceiling, whatever the server suggested.
    var sweepWaitFloor: TimeInterval = 2
    var sweepWaitCeiling: TimeInterval = 120
    /// Item 52: the heartbeat's interval while a watch is live (the owner's choice 1a, five
    /// minutes: a longer silence shows, and twelve small records an hour cost little).
    var heartbeatInterval: TimeInterval = 300

    static let production = EngineTiming()
}

// MARK: - Current watch facts and actions for cloud coordination

/// Narrow weak-host boundary. Same-file conformance can update private-set UI properties directly.
extension MonitoringEngine: MonitoringCloudHost {
    var cloudHostState: MonitoringState { state }
    var cloudHostSessionPhase: SessionPhase { sessionPhase }
    var cloudHostAllowsUpload: Bool { cloudAllowed }
    var cloudHostArmedPro: Bool { armedPro }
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
    func cloudRecordBackupChange(_ kind: String) { _ = logStateChange(kind) }
    func cloudLogStatusEntry(_ kind: String, id: UUID, armedSession: String) {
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
    var tripCloudAllowed: Bool { cloudAllowed }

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
    func tripNoteMotion(at date: Date) { tally.lastMotionTrip = date }
    /// The readings a record of this armed session takes from `sensor`'s monitor: none from a tripwire off for the
    /// session, whatever its monitor holds (BACKLOG 276's astra-2), and none of Vision's while Vision is out or has not been watching:
    /// those its monitor holds are from before, however long ago (BACKLOG 290's second round, field-18; full-76). Every record writer
    /// reads them here.
    func tripRecentTrace(for sensor: SensorType) -> [Double]? {
        let isOut = sensor == .vision && (!outages.visionRan || outages.visionStop != nil)
        return monitors[sensor].map { $0.isEnabled && !isOut ? $0.recentTrace() : [] }
    }
    /// Every monitor's readings emptied, at each start of Test sensors and of each arm's calibration (BACKLOG 276's
    /// astra-2): a record carries only its own armed session's.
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
    /// A signal loss's frame, taken: noted for its alert while that alert is still under way (BACKLOG 276's f5v4).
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
    /// the report carries (ADR 0095's decision 3; gpt6.2-astra-f.7, g.8); with none carried, as written now.
    func tripLogCameraError() { _ = logStateChange("cameraError", armedSession: LateReport.cameraReportedIn) }
    var tripArmedSessionName: String { armedSessionName }
}

// MARK: - Current watch facts and physical actions for arming

extension MonitoringEngine: MonitoringArmingHost {
    var armingSession: ArmedSession { armedSession }
    var armingEntitlementResolved: Bool { entitlements.hasResolved }
    var armingGuidedAccessEnabled: Bool { guidedAccessEnabled }
    var armingDryRunActive: Bool { dryRunActive }
    func armingStopDryRun() { stopDryRun() }
    func armingRefreshGuidedAccess() { refreshGuidedAccess() }
    func armingRefreshSirenVolumeWarning() { refreshSirenVolumeWarning() }
    func armingRefreshIdleTimer() { refreshIdleTimer() }
    func armingSetDevicePasscodeMissing(_ missing: Bool) { devicePasscodeMissing = missing }
    var armingArmAnywayAsked: Bool { armAnywayAsked }
    var armingProActive: Bool { entitlements.proActive }
    func armingSetArmAnywayAsked(_ asked: Bool) { armAnywayAsked = asked }
    /// The original physical preparation, before the flow evaluates the first-arm lift. `origin`: only the owner's own ARM
    /// tap ends Home's line that an armed session was interrupted (BACKLOG 276's mythos-12).
    func armingPrepareWatch(origin: ArmOrigin) {
        ratingRequestPending = false   // a rating request still waiting was for the calm watch before (codex-16)
        recordProtectionChanges()             // item 91: a change is on the record before the session starts
        // The clip-audio decision must reach the camera on EVERY arm, not only when the
        // readiness policy pre-warms it: on battery with Auto readiness the camera cold-starts
        // at the trigger, and 1.3 (40) left the mic off there (item 69, leg 8 on 40).
        camera.clipAudio = Self.clipAudioAllowed(setting: settings.clipAudio,
                                                 micGranted: camera.microphonePermission == .granted)
        if origin == .ownerTap {   // the owner's own arm, never the automatic re-arm the recovery starts (mythos-12)
            recoveredInterruptedSession = false
            UserDefaults.standard.removeObject(forKey: Self.interruptedSessionNoticeKey)
            interruptedSessionRecord = nil   // and the record it named (f5w6)
            UserDefaults.standard.removeObject(forKey: Self.interruptedSessionRecordKey)
        }
        armICloudChecks = nil   // an earlier arm's checks say nothing of this one's (mythos-16)
        reArmSkipped = false                  // and the skipped re-arm's (fable-3), saved one included (part 7)
        UserDefaults.standard.removeObject(forKey: Self.reArmSkippedNoticeKey)
        visionTapUnavailable = false          // last session's verdict on the tap is not this session's (item 65, finding 15)
        cloudCoordinator.resetWatchNotices()   // a new watch gets fresh cloud notices; an iCloud refusal stays (ADR 0101)
        refreshSirenVolumeWarning()
        refreshFreeStorage()                  // the arm check's storage line (ADR 0101)
        refreshDeviceName()
        refreshGuidedAccess()
        assistiveTouchWasOff = guidedAccessEnabled && !assistiveFeatures.assistiveTouch   // for this arm, with none owed (BACKLOG 290)
        assistiveEntriesOwed = []
        // The attempt begins here, after everything above that is still asked of a disarmed phone, with Pro as it answers now for
        // the whole of it, its counts afresh, and the display's brightness as it is NOW, while the owner is holding the phone and
        // looking at it — this is the level they actually chose.
        //
        // It used to be sampled at go-live instead, by which time the phone has been lying
        // face down through the countdown and calibration. Face down covers the ambient light
        // sensor, so iOS auto-brightness has already driven the display to near-minimum, and
        // that minimum got recorded as "the user's level" and faithfully restored on disarm —
        // a phone that came back from a watch with the screen almost black.
        coveredScreen.count = 0               // and the other screens over it (BACKLOG 290)
        tally = SessionTally()
        armedSession.begin(origin: origin, proKnown: entitlements.hasResolved, pro: entitlements.proActive, brightness: displayBrightness)
        readHowThePhoneLies()                 // for Auto, before the camera's first lens (full-2)
        lookForMotionReadings()               // the arming list's line when none come (BACKLOG 290)
        if origin == .ownerTap { eventStore.saveForTheArm() }   // so that Start countdown can ask (full-15); after the tap's own entries
    }

    /// What the armed session being prepared needs (BACKLOG 265's group 6, part 1 (a)), from its own Pro snapshot.
    var armNeeds: ArmNeeds {
        ArmNeeds.forArm(settings: settings, pro: armedPro, multiCam: camera.supportsMultiCam,
                        cameraAllowed: camera.videoPermission == .authorized)
    }

    /// The boxes and the unanswered lines, from the arm's needs (part 1 (c), (d)): a box only where the owner's own ARM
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
    /// microphone (the end look's astra-2): while disarmed, a line goes once its permission has an answer or the next
    /// arm would not need it, the microphone's clause follows what still needs it, and none is added (only an arm does
    /// that). The needs from Pro as it answers now: the disarm left the armed session's snapshot off.
    func refreshUnansweredPermissions() {
        guard !isUnderWay else { return }
        let needs = ArmNeeds.forArm(settings: settings, pro: entitlements.proActive, multiCam: camera.supportsMultiCam,
                                    cameraAllowed: camera.videoPermission == .authorized)
        if cameraUnanswered { cameraUnanswered = needs.camera && camera.videoPermission == .notDetermined }
        if micUnanswered != nil { micUnanswered = camera.microphonePermission == .undetermined ? needs.micClause : nil }
    }
    /// The owner's ARM tap's check of iCloud, which the warm-up starts with its lease (BACKLOG 265's group 3, part 3(a));
    /// none for the automatic re-arm.
    private func iCloudCheck(for origin: ArmOrigin, generation: Int) -> (@MainActor (CloudEnrollment.Lease) -> Void)? {
        guard origin == .ownerTap else { return nil }
        return { [weak self] lease in
            guard let self else { return }
            armICloudSavesMade.insert(generation)   // made: counted until it answers (BACKLOG 276's f5v1)
            noteArmICloudSaveCheck(generation, out: true)   // out until it answers (BACKLOG 276's mythos-16)
            cloudCoordinator.checkICloudTakesASave(lease: lease) { [weak self] in
                self?.noteArmICloudSaveCheck(generation, out: false)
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
        // The countdown itself is wall-clock driven and self-corrects, but calibration is
        // sampled continuously and cannot be: it needs the process alive.
        //
        // The failure mode is the one this app exists to avoid — the owner walks away
        // believing the watch started, and it did not. Guided Access does not prevent it: it
        // locks the app to the foreground, not the display on. (Reported on device 2026-08-26.)
        refreshIdleTimer()
        // Warm CloudKit while the user reads; sets up the cross-device push subscriptions while the
        // owner's choice, asked again after each wait, wants them (codex-21), and never removes them.
        // Cloud is a Pro feature — the free tier keeps evidence on-device, so skip it entirely.
        if armedPro {
            alertSetupOwed = false   // this arm's setup answers for itself (ADR 0100's decision 3)
            let generation = beginAlertSetup()
            // The owner's ARM tap's checks, out from here until each answers: "Checking iCloud…" (mythos-16).
            if origin == .ownerTap {
                armICloudChecks = ArmICloudChecks(generation: generation)
                // Counted across arms from the account lookup's start: a cancelled tap's lookup can still make its save
                // (BACKLOG 276's f5v1).
                armICloudSavesOut.insert(generation)
            }
            // As for the refresh on a returning connection: the callback holds the engine weakly, the task the cloud
            // and, weakly, the engine, which notes whether the setup is still owed.
            let alertsWanted: @MainActor () -> Bool = { [weak self] in self?.alertSubscriptionWanted ?? false }
            // The owner's ARM tap checks that iCloud takes a save, as soon as the lookup answers, whatever the alerts
            // switch says; the automatic re-arm checks nothing (BACKLOG 265's group 3, part 3(a); -1, -9).
            let checkICloud = iCloudCheck(for: origin, generation: generation)
            Task { [cloud, weak self] in
                let nothingOwed = await cloud.warmUp(alertsWanted: alertsWanted, onLease: checkICloud)
                self?.noteAlertSetup(generation, nothingOwed: nothingOwed)
                self?.noteArmICloudSetupAnswered(generation)
            }
        }
        // Note up front if "Both" can't use multi-cam on this device.
        cameraNotice = (effectiveCameraPosition == .both && !camera.supportsMultiCam)
            ? Self.bothUnsupportedNotice
            : nil
        // The camera still held by an earlier capture whose time ran out (BACKLOG 265's group 2, part 2; item 247's D6):
        // every capture fails until its work returns or Malinois is opened again, so the arm says so. Its release clears
        // the line (`captureCameraBecameAvailable`).
        if capturePipeline.holdsExpiredCapture { cameraNotice = Self.stuckCameraLine }
        audioNotice = nil
        sirenNotice = nil
        alarm.forgetItsCaptures()   // BACKLOG 276's f5v4
        networkLoss?.isAnEarlierSessions()
        refreshPermissionQuestions(origin: origin)
        refreshPermissionNotices()
        Task { await refreshNotificationHealth() }   // 34.H7 — before the owner walks away
        guard settings.isEnabled(.camera) else { return }
        // Battery saver — and Auto while on battery — skip the pre-warm and instead
        // cold-start the camera on a trigger (see EvidenceCapturePipeline.capture). Everything else keeps
        // the session warm so the first capture is instant.
        guard cameraShouldBeWarm else { return }
        warmActiveCamera()
    }
    func armingSetGuidedAccessLift(_ lifted: Bool) { armedSession.setGuidedAccessLift(lifted) }
    func armingStartCountdown(endsAt deadline: Date) -> Bool {
        guard armedSession.startCountdown(endsAt: deadline).admitted != nil else { return false }
        saved.countdownBegan()
        noteGuidedAccessWhileArming()
        // Guided Access started since the ARM tap: iOS has an answer for AssistiveTouch from here (BACKLOG 290).
        if guidedAccessEnabled, !assistiveFeatures.assistiveTouch { assistiveTouchWasOff = true }
        handleBatteryStateChange(charging: chargingNow)   // iOS tells nothing of one that came or went while Malinois was off the screen (BACKLOG 290)
        visionToWatchAtTheCountdown = visionTapWanted && cameraShouldBeWarm && camera.videoPermission == .authorized
        return true
    }
    func armingStartCalibrating(after deadline: Date, now: Date) -> Int? {
        armedSession.startCalibrating(after: deadline, now: now).admitted
    }
    func armingLeave(at now: Date) -> Bool { armedSession.leave(at: .init(date: now, instant: lapseNow)).admitted != nil }
    func armingComeBack(at now: Date) -> ArmedSession.Return? { armedSession.comeBack(at: .init(date: now, instant: lapseNow)).admitted }
    func armingRecordThatItStaysDisarmed() { recordThatItStaysDisarmed() }
    func armingAbandonMonitorCalibration() {
        for (_, m) in monitors where m.isEnabled && m.requiresCalibration { m.stop() }
    }
    func armingBeginMonitorCalibration() {
        clearMonitorReadings()   // BACKLOG 276's astra-2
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
        recheckBlackoutOnReturnToArmed()   // a path lost during the review (item 65, finding 8)
        moveCompleted(.goCovert)
    }
    func armingDisarm() { disarm() }
    func armingMoveCompleted(_ move: ArmedMove) { moveCompleted(move) }
    @discardableResult func armingLogStateChange(_ kind: String) -> Event { logStateChange(kind) }
}
