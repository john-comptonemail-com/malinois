//
//  HomeView.swift
//  Malinois
//
//  The disarmed home. Big Arm control, iCloud status, a quick trigger-mode
//  toggle, and PIN-gated access to the event log and settings.
//

import StoreKit
import SwiftUI

struct HomeView: View {
    /// Where Home's navigation stack's REC row is, for a test (BACKLOG 276's C′): over Home and every screen pushed on it.
    static let stackBadgePlace = "Home"

    /// A status row's dot (item 240).
    enum StatusDot: Equatable { case ready, warning, neutral }

    /// Pure (unit-tested): Guided Access's row. Off is neutral, not a warning (item 221's ruling 3): Guided Access is
    /// started on the arming screen, so off is the normal state at Home, and the arming screen says what it is for.
    static func guidedAccessDot(enabled: Bool) -> StatusDot { enabled ? .ready : .neutral }

    /// The Event Log's Back, as a test presses it (`reportedAction`; round p): never shown.
    static let eventLogBack = "Event Log: Back"
    /// Where a gate's REC badge says it is, to a test (gpt6.3-astra-f5e10); never drawn.
    static let gateBadgePlace = "Home's PIN gate"
    /// Home's ARM button and its three gates' buttons, as a test presses them (`reportedAction`; BACKLOG item 265's
    /// A10). Each button reports the function it runs.
    static let armAction = "ARM"
    static let armFrame = "Home's ARM button"
    static let eventLogAction = "Event Log"
    static let settingsAction = "Settings"
    static let testSensorsAction = "Test sensors"
    /// At the large text sizes, the line under DISARMED that says how many events are new, and its tap (full-14).
    static let newEventsLine = "Home's line on new events"
    /// Home's own part in `gate`'s right answer, as a test gives it past the pad's own checks (BACKLOG 290). A wrong PIN's is the
    /// pad's to hand over (`PINEntryView.failureAction`).
    static func answerAction(_ gate: Gate) -> String { "Home's answer: " + gate.prompt }
    /// The colour a line on Home is drawn in, as a test reads it: orange for a fault, plain for a choice (BACKLOG 290).
    static func tintReport(_ line: String, warns: Bool) -> String { (warns ? "Orange: " : "Plain: ") + line }
    /// What VoiceOver reads for a line that is drawn in orange or plainly: the colour in a word, where it warns (full-115; approved by the
    /// owner for both such lines, 2026-12-22).
    static func spoken(_ line: String, warns: Bool) -> String { warns ? "Warning: " + line : line }
    /// Where Home's middle part is laid out, as a test reads it (`reportedFrame`; item 271's B): never shown.
    static let middlePartFrame = "Home's middle part"

    /// Home's orange line while what this installation records stays on this iPhone until it verifies iCloud access:
    /// before its first verification, or after another account was seen (item 140 pins its words).
    /// Said when the crash-loop guard declined an automatic re-arm (fable-3 on Fable's review of 75; item 132).
    static let reArmSkippedNotice = "Not re-armed automatically: Malinois was closed again too soon. Arm it again when you're ready."
    static let iCloudPausedNotice = "iCloud is paused. Verify iCloud access in Settings to back up new events; Malinois won't upload events recorded before then."
    /// The same while another account than the verified one is signed in: "Verify" alone would send everything there (BACKLOG 290's
    /// number 24; the owner, 2026-12-22: "Approve all").
    static let iCloudOtherAccountNotice = "iCloud is paused: this iPhone is signed in to another iCloud account than the one you verified. Sign in to your own again, or verify this one in Settings."
    /// The same with iCloud backup off, when nothing is paused and nothing would go there (W10; the owner, 2026-12-22: "Approve all 4").
    static let iCloudOtherAccountBackupOffNotice = "This iPhone is signed in to another iCloud account than the one you verified."
    /// The iCloud row while a verified installation waits for iCloud, offline or after a relaunch: what it records
    /// uploads once iCloud names the verified account again (item 140's codex-1).
    static let iCloudWaitingRow = "Waiting for iCloud"

    /// The iCloud row's words on Pro with iCloud backup on: iOS's account state, or, while iOS reports an account but
    /// this installation's access is not current, whether new events wait for the verified account (`newEventsBound`,
    /// `CloudEnrollment.newEventsBindToVerifiedAccount`) or a verification is needed.
    static func iCloudRow(_ account: CloudExfiltrator.AccountState, verified: Bool, newEventsBound: Bool) -> String {
        guard account.isReady, !verified else { return account.displayName }
        return newEventsBound ? iCloudWaitingRow : "iCloud verification needed"
    }

    /// With iCloud backup off: what keeps the other devices' alerts from this iPhone, for a row under that line, in the words above;
    /// nil for nothing, with the alerts off, or while no other device has been seen (BACKLOG 290's number 26). A verified iPhone
    /// that only waits for iCloud (`grantStands`) is not one: with backup off nothing asks for the account's name. Nor, with
    /// `anotherAccount` signed in, is there a row: Home's orange line says that (`iCloudPauseLine`).
    static func iCloudRowWithBackupOff(_ account: CloudExfiltrator.AccountState, verified: Bool, grantStands: Bool, alertsOn: Bool,
                                       otherDeviceSeen: Bool, anotherAccount: Bool = false) -> String? {
        guard !anotherAccount, alertsOn, otherDeviceSeen, account != .unknown, !(account.isReady && (verified || grantStands)) else { return nil }
        return iCloudRow(account, verified: verified, newEventsBound: false)
    }

    /// Home's orange iCloud line, or nil for none (item 140's codex-1): on Pro, with iCloud backup on (off, the
    /// backup-off line says new events stay here), in a build with iCloud, while this installation's access is not
    /// current and new events are tied to no verified account (`newEventsBound` false): only a verification helps, or, with
    /// `anotherAccount` signed in than the verified one, one's own account again (BACKLOG 290's number 24). With backup off, that other
    /// account alone is said (W10): it can be somebody's doing, and turning backup on would lead to it.
    static func iCloudPauseLine(proActive: Bool, backupOn: Bool, verified: Bool, newEventsBound: Bool,
                                cloudUnavailable: Bool, enrollmentDamaged: Bool = false, anotherAccount: Bool = false) -> String? {
        guard proActive, !verified, !newEventsBound, !cloudUnavailable else { return nil }
        guard backupOn else { return anotherAccount ? iCloudOtherAccountBackupOffNotice : nil }
        if enrollmentDamaged { return CloudEnrollment.damagedRecordLine }
        return anotherAccount ? iCloudOtherAccountNotice : iCloudPausedNotice
    }

    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var cloud: CloudExfiltrator
    @EnvironmentObject private var eventStore: EventStore
    @EnvironmentObject private var entitlements: ProEntitlements
    @ObservedObject private var enrollment = CloudEnrollment.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview   // Apple's rating request (item 137)
    @Environment(\.dynamicTypeSize) private var typeSize

    /// PIN-gated areas: the event log, Settings and Test Sensors, and the ARM tap when the PIN
    /// has not been entered correctly for 14 days (ADR 0054).
    enum Gate: Identifiable {
        case log, settings, test, arm
        var id: Int {
            switch self { case .log: 0; case .settings: 1; case .test: 2; case .arm: 3 }
        }
        var prompt: String {
            switch self {
            case .log:      "Enter PIN to view log"
            case .settings: "Enter PIN for Settings"
            case .test:     "Enter PIN to test sensors"
            case .arm:      "Enter PIN to arm"
            }
        }
        /// Which gates may ALSO open by Face ID when the owner opts in (item 30 option A,
        /// narrowed by eighth-review M1): the log and Test Sensors are READ surfaces;
        /// Settings is a WRITE surface — a presented face could disable every tripwire,
        /// switch to Stealth, kill cross-device alerts, and purge cloud media — so it
        /// stays PIN-only, and SECURITY.md's "read surfaces" boundary is true word for word.
        /// That holds only while nothing behind these two gates deletes or changes anything on a
        /// face or finger: an action there that does asks for the PIN itself, as a set-aside
        /// log's Delete does on its screen, reached from the Event Log (item 232).
        var allowsBiometrics: Bool {
            switch self {
            case .log, .test: true
            case .settings, .arm: false
            }
        }
        /// The pad a wrong PIN at this gate names in its status entry (ADR 0109).
        var wrongPINPad: WrongPINPad {
            switch self {
            case .log:      .log
            case .settings: .settings
            case .test:     .test
            case .arm:      .arm
            }
        }
    }

    /// One opening of a gate's PIN pad (BACKLOG 290): its answer and its Cancel count only while it is the one up, not
    /// another opening of the same gate, and each press asks iOS for a pad anew.
    struct GateOpening: Identifiable {
        let id = UUID()
        let gate: Gate
    }

    /// Pure (unit-tested; ADR 0054): the gate the ARM tap's outcome opens, if any: the PIN pad when the engine asks for
    /// the PIN first (`MonitoringEngine.armTapped`), otherwise none, the arming having begun.
    static func armTapGate(_ outcome: MonitoringEngine.ArmTapOutcome) -> Gate? { outcome == .askForPIN ? .arm : nil }

    /// Pure (unit-tested; item 137, ADR 0058): whether Home makes Apple's rating request now. Only when a calm disarm has
    /// Home's offer of notifications for cross-device alerts (item 69).
    static let notificationAskLine = "Cross-device alerts need notifications on this device. You can also allow it later in Settings → iCloud."
    /// Home's line while iCloud has refused an upload that has not gone through since (32.R1): the arm check shows it
    /// too (ADR 0101).
    static let uploadRefusedNotice = "iCloud refused an evidence upload. It stays on this iPhone, and Malinois will try again. "
        + "If this line stays, check your iCloud storage."   // A20, full-167; the owner, 2026-12-22
    /// The refusal's line on Home and in the arm check: a full iCloud named plainly (item 255's M4; the owner's N7).
    static func uploadRefusedLine(quota: Bool) -> String { quota ? ArmCheck.iCloudFullLine : uploadRefusedNotice }
    /// Whether Home shows the refusal: since 1.14 it outlasts the arm (ADR 0101), so only while an upload can still go
    /// through, on Pro with backup on.
    static func showsUploadRefused(refused: Bool, pro: Bool, backupOn: Bool) -> Bool { refused && pro && backupOn }
    /// Home's line after an armed session was interrupted, from the launch that recovered it until the owner's own ARM tap,
    /// across relaunches (BACKLOG 276's mythos-12; the owner, 2026-12-15: "words approved").
    static let interruptedSessionNotice = "An armed session was interrupted: Malinois stopped or the iPhone restarted "
        + "while armed. The Event Log has the record."
    /// Home's line when the Event Log does not have the interruption's record (BACKLOG 276's f5w6; the owner, 2026-12-16:
    /// "yes, words approved").
    static let interruptedSessionNoticeShort = "An armed session was interrupted: Malinois stopped or the iPhone restarted "
        + "while armed."
    /// Pure (unit-tested; f5w6): Home's line, with its last sentence only while the log has the record it names.
    static func interruptedSessionLine(recordInLog: Bool) -> String {
        recordInLog ? interruptedSessionNotice : interruptedSessionNoticeShort
    }
    /// Home's line when the settings could not be read and were reset to the defaults; the arm check shows it too.
    static let settingsResetNotice = "Your settings couldn't be read and have been reset to defaults. Check Settings "
        + "before arming - tripwires and Guided Access enforcement may not be as you left them."
    /// Home's notice while the log's writes fail (item 73): new events are not being saved.
    static let logNotice = "New events aren't being saved to this device - storage may be full. Anything already uploaded to iCloud is unaffected."
    /// Home's notice while the journal's appends fail and the log is still saving (item 73).
    static let journalNotice = "Recent events may not survive a crash - the event journal can't be written. The log itself is saving normally."
    /// Home's line from a launch that could not read the journal in full (`EventStore.journalNotReadInFull`), in the
    /// owner's words (item 224's point 12; ADR 0090; "wording approved", 2026-11-16).
    static let journalNotReadInFullNotice = "The event journal couldn't be read in full - an event recorded just before "
        + "Malinois last closed may be missing from the log."
    /// Home's line at the launch that set aside an event log the list does not show (`EventStore.setAsideNotListed`), in
    /// 1.11's words (item 224's point 1; the owner, 2026-11-12: "as you recommend").
    static let setAsideNotListedNotice = "The event log couldn't be read and was set aside as a backup - new events go to a fresh log."
    /// Home's line when the event log could be neither read nor set aside (`EventStore.loadFailed`): opening Malinois again
    /// tries both again, and reinstalling, which starts a new log, deletes every photo, clip and set-aside log on the
    /// phone (item 227; the owner's "wording approved", 2026-11-12, W10).
    static let logUnreadableNotice = "The event log couldn't be read and new events aren't being saved on this iPhone. "
        + "Close Malinois and open it again to retry. Reinstalling starts a new log, but deletes every photo, clip and "
        + "set-aside log on this iPhone."

    /// asked for it (`MonitoringEngine.ratingRequestPending`), with no PIN pad or anything else over Home
    /// (`askForRatingIfDue`) and Guided Access off; otherwise it waits for the next chance on Home.
    static func mayAskForRating(pending: Bool, pinGateOpen: Bool, guidedAccessOn: Bool) -> Bool {
        pending && !pinGateOpen && !guidedAccessOn
    }

    @State private var pinGate: GateOpening?   // PIN prompt currently showing
    @State private var unlocked: Gate?     // area to open once the PIN clears
    @State private var showSettings = false
    @State private var showLog = false
    @State private var showTest = false
    @State private var showFirstSessionCard = false   // item 240's D1
    /// Whether Malinois is in front, kept here from the scene phase: a screen's `onDismiss` reads the scene phase as it was
    /// when that screen came up, but this as it is now (BACKLOG 290).
    @State private var inFront = false
    /// Each listed device's latest answer, the last one shown while the next read runs: read by Home's own task, outside
    /// Home's scroll view, so each device is read once a round (round p, GPT-6-o.8).
    @State private var otherDevicesHeard: [UUID: LastHeard] = [:]
    /// Those already old as they were read (field-15).
    @State private var otherDevicesSilent: Set<UUID> = []

    /// The other devices armed now, as Home lists them, on Pro (ADR 0107).
    private var otherArmedDevices: [Heartbeat.ArmedDevice] {
        entitlements.proActive ? Heartbeat.listedOnHome(eventStore.events) : []
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                wordmark

                // One scroll view between the wordmark and the buttons (item 82: it scrolls on the iPhone Duo's
                // outer display, an iPhone SE or at large text, instead of squeezing the notices to one line each).
                // Since 1.16 it is always there and always bounces, so Home can be pulled down to refresh (item
                // 271's B): its content is at least the room's height, centred when it fits and growing from the top
                // when it does not. At the accessibility text sizes the buttons are its last part (item 119,
                // `bottomButtons`).
                MainActorGeometryReader { room in   // built on the main thread (item 246)
                    ScrollView {
                        // The armed session before, and what the log says of it until it is opened, with ARM on the screen (ADR 0125).
                        let story = HomeAfterDisarm(of: eventStore, reArmNotice: engine.reArmSkipped)
                        HomeMiddleLayout(room: room.height, hasLines: !story.lines.isEmpty) {
                            statusBadge
                            HomeAfterDisarmLines(story: story)
                            VStack(spacing: HomeMiddleLayout.gap) {
                                notices

                                if showFirstSessionCard { firstSessionCard }

                                // The owner's other devices armed now, when each was last heard from and its battery,
                                // in plain view (ADR 0107); on Pro, where beats are. Their reads run outside this scroll
                                // view (round p, GPT-6-o.8).
                                let others = otherArmedDevices
                                if !others.isEmpty {
                                    OtherDevicesSection(devices: others, heard: otherDevicesHeard, silent: otherDevicesSilent,
                                                        online: engine.isOnline)
                                }
                            }

                            Button(action: armTapped) { HomeARMFace() }
                                .buttonStyle(.plain)
                                // Arming is held until the entitlement check completes, so a session can't be
                                // snapshotted as free-tier while StoreKit is still answering. While every install
                                // has Pro the check does not wait for StoreKit, so this is over at once (ADR 0128).
                                .disabled(engine.armingBlockedByEntitlementCheck)
                                .opacity(engine.armingBlockedByEntitlementCheck ? 0.5 : 1)
                                .reportedAction(Self.armAction) { armTapped() }
                                .reportedFrame(Self.armFrame)

                            VStack(spacing: HomeMiddleLayout.gap) {
                                // PIN-gated like the log and Settings: the test view lists exactly which
                                // tripwires are enabled and shows their live thresholds, which is the same
                                // reconnaissance the Settings gate exists to deny.
                                Button {
                                    ask(.test)
                                } label: {
                                    Label("Test sensors", systemImage: "dot.radiowaves.left.and.right")
                                        .font(.subheadline)
                                }
                                .reportedTap(Self.testSensorsAction)
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                if typeSize.isAccessibilitySize { bottomButtons }
                            }
                        }
                        .reportedFrame(Self.middlePartFrame)   // its natural size, for a test of the centring
                        .frame(maxWidth: .infinity, minHeight: room.height)
                    }
                    .scrollBounceBehavior(.always, axes: .vertical)
                    .scrollIndicatorsFlash(onAppear: true)
                    // Home's own pull, awaited so the spinner follows it; iOS's status asked beside it (item 271's B).
                    .refreshable { await engine.refreshHome() }
                }

                if !typeSize.isAccessibilitySize { bottomButtons }
            }
            .padding()
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(item: $pinGate, onDismiss: openUnlocked) { opening in
                let gate = opening.gate
                PINEntryView(title: gate.prompt, allowBiometrics: gate.allowsBiometrics,
                             onUnlockTurnedOff: engine.noteUnlockTurnedOff) {
                    answered(opening)
                } onCancel: {
                    if pinGate?.id == opening.id { pinGate = nil }
                } onFailure: {
                    engine.noteWrongPIN(on: gate.wrongPINPad)   // a status entry naming the gate, up or not (ADR 0109)
                }
                // Over Home, which a queued alert's gate covers at a disarm, the camera may still be stopping: its own
                // badge (gpt6.3-astra-f5e2). A gate that replaces another starts afresh (f5e4).
                .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher, reportedAs: Self.gateBadgePlace)
                .reportedAction(Self.answerAction(gate)) { answered(opening) }
                .id(opening.id)
            }
            .sheet(isPresented: $showSettings, onDismiss: {
                engine.recordProtectionChanges()   // item 91
                Task { await engine.refreshNotificationHealth() }   // an answer given in Settings (gemini-4-neon-m2.4)
                engine.refreshDeviceName()   // a label given there, at once (GPT-6-n.5)
                engine.refreshUnansweredPermissions()   // an answer or a switch there: Home's lines (the end look's astra-2)
                showSettings = false   // gone, whatever the binding still says
                takeWhatWaits()
            },
                   content: { SettingsView() })
            .sheet(isPresented: $showTest, onDismiss: { showTest = false; takeWhatWaits() }, content: { DryRunView() })
            .navigationDestination(isPresented: eventLogPresentation) {
                // Back is drawn by iOS, so a unit test cannot press it: this lets a test close the log as Back does
                // (round p). Nothing in Release.
                EventLogView().reportedAction(Self.eventLogBack) { eventLogPresentation.wrappedValue = false }
            }
            .task { await cloud.refreshAccountState() }
            // Home could be read: a second with nothing over it, so not the moment before a tapped alert's PIN pad comes (full-180).
            .task(id: canBeRead && eventStore.journalNotReadInFull) {
                guard canBeRead, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                eventStore.homeCouldBeRead()
            }
            // A PIN-opened area must not outlive the foreground session. Without this the gate
            // is first-open only: unlock the log, background the app for an hour, come back,
            // and it is still open with no PIN asked — a formality for anyone who picks the
            // phone up after the owner used it.
            //
            // `.background`, not `.inactive`: the latter fires for Control Centre, the
            // notification shade and incoming-call banners, and slamming the log shut for a
            // glance at a notification would train the owner to stop using it. The app-switcher
            // cover handles those transient cases — it is a different job with a different hook.
            .onChange(of: scenePhase) { old, phase in
                // Come forward from the background: pull, for another device armed meanwhile, whose arm record no push
                // announces (ADR 0106, as amended; round o, GPT-6-n.1).
                if old == .background { Task { await engine.pullForHome() } }
                inFront = phase == .active
                if inFront { takeWhatWaits() }
                guard phase == .background else { return }
                eventLogPresentation.wrappedValue = false
                engine.settingsToldToClose()   // a change that fails before Settings has gone waits for the next time (item 278)
                showSettings = false
                showTest = false
                pinGate = nil
                unlocked = nil
            }
            // A tapped tamper alert deep-links here (behind the same PIN gate as the log
            // button — the tap saves a hop, never a credential). Both hooks are needed: the
            // cold-launch tap sets the flag before Home exists (`onAppear` picks it up), and
            // a tap while Home is already showing arrives as a change, a second one too: the engine counts them.
            .onChange(of: engine.eventLogOpenRequests) { _, _ in takeWhatWaits() }
            .onAppear {
                showFirstSessionCard = FirstSessionCard.shows(hasDisarmedOnce: OnboardingState.hasDisarmedOnce,
                                                              dismissed: OnboardingState.firstSessionCardDismissed)
                Task { await engine.refreshNotificationHealth() }   // a pull-to-refresh or Settings may have changed the picture (item 69)
                // Another device armed meanwhile (round o, GPT-6-n.1); not in the background: coming forward pulls then
                // (round p, GPT-6-o.10).
                if scenePhase != .background { Task { await engine.pullForHome() } }
                inFront = scenePhase == .active
                takeWhatWaits()
            }
            // The Event Log closed: pull, for a device armed while it was open; its own pull ran when it opened. Not
            // when Home's background hook closes it (round p, GPT-6-o.1).
            .onChange(of: showLog) { _, shown in
                if !shown, scenePhase != .background { Task { await engine.pullForHome() } }
                if !shown { takeWhatWaits() }
            }
            // The connection back: the pull owed since one was asked for offline (round p, GPT-6-o.2).
            .onChange(of: engine.isOnline) { _, online in
                if online, scenePhase != .background { Task { await engine.pullForHomeIfOwed() } }
            }
            // The listed devices' beats, read here, outside Home's scroll view, and not restarted by its pull to refresh:
            // when the list, the foreground or the connection changes, then every five minutes; no read starts offline,
            // where a read could only fail, or in the background, but one as the app goes there (ADR 0107; P.3).
            .task(id: OtherDevicesSection.Reading(sessions: otherArmedDevices.map(\.session),
                                                  foreground: scenePhase != .background, online: engine.isOnline)) {
                let devices = otherArmedDevices
                guard scenePhase != .background, engine.isOnline, !devices.isEmpty else { return }
                await OtherDevicesSection.read(devices, engine: engine) { session, heard in
                    otherDevicesHeard[session] = heard
                    if Heartbeat.isSilent(heard, readAt: Date()) { otherDevicesSilent.insert(session) }
                    else { otherDevicesSilent.remove(session) }
                }
            }
            // Apple's rating request after a calm disarm (item 137): when Home is back, or once Guided Access ends, the
            // walkthrough has been read or a screen over Home closes, whichever comes last.
            .onChange(of: engine.ratingRequestPending) { _, _ in takeWhatWaits() }
            .onChange(of: engine.guidedAccessEnabled) { _, _ in takeWhatWaits() }
            .onChange(of: engine.guidedAccessWalkthroughDue) { _, _ in takeWhatWaits() }
        }
        // The REC badge while a camera session runs, for the moment the camera takes to stop after a disarm (BACKLOG
        // 276's mythos-6): above the whole stack, so Home, the Event Log and every screen pushed on it show it, above
        // their bars (C′; gpt6.3-astra-f5d9, f5r8).
        .recordingRowAboveBar(reportedAs: Self.stackBadgePlace, whileLive: engine.camera.isRecordingActivePublisher)
    }

    /// Home's card after the first disarm (item 240's D1 (a)): "Open the Event Log" goes through the usual gate.
    private var firstSessionCard: some View {
        VStack(spacing: 10) {
            Text(FirstSessionCard.text)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .reportedOnScreen(FirstSessionCard.text)
            // Each button reports its action, for a test to press: the same function the button runs.
            HStack(spacing: 12) {
                Button(FirstSessionCard.notNow, action: dismissFirstSessionCard)
                    .buttonStyle(.bordered)
                    .reportedAction(FirstSessionCard.notNow) { dismissFirstSessionCard() }
                Button(FirstSessionCard.openLog, action: openLogFromFirstSessionCard)
                    .buttonStyle(.borderedProminent)
                    .reportedAction(FirstSessionCard.openLog) { openLogFromFirstSessionCard() }
            }
            .controlSize(.small)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.12)))
    }

    /// Either button removes the card for good.
    private func dismissFirstSessionCard() {
        OnboardingState.firstSessionCardDismissed = true
        showFirstSessionCard = false
    }

    /// "Open the Event Log": the card goes, and the log opens behind its usual gate, the PIN or (where the owner turned
    /// it on) a face or finger, as Home's own Event Log button.
    private func openLogFromFirstSessionCard() {
        dismissFirstSessionCard()
        ask(.log)
    }

    /// Whether Home is in front with nothing over it, and nothing about to be.
    private var canBeRead: Bool {
        inFront && pinGate == nil && unlocked == nil && !showLog && !showSettings && !showTest
            && !engine.guidedAccessWalkthroughDue && !engine.eventLogOpenRequested
    }

    /// Takes what waits for Home, once Home is free (BACKLOG 290): a tapped alert's log first, otherwise Apple's rating
    /// request. Nothing here remembers a wait: the engine keeps both, and each event that can free Home asks again, so a
    /// wait cannot hang on a report that never comes.
    private func takeWhatWaits() {
        // Not under the Guided Access walkthrough either, which is `RootView`'s screen over Home (full-217, f5d4): its button asks
        // again (`guidedAccessWalkthroughDue`).
        guard inFront, !showSettings, !showTest, !engine.guidedAccessWalkthroughDue else { return }
        if engine.eventLogOpenRequested { openLogFromNotification() } else { askForRatingIfDue() }
    }

    /// Apple's rating request at a calm moment (item 137, ADR 0058): iOS decides whether to show it. Not with a PIN pad, an
    /// answer about to open something, the Event Log or the Guided Access walkthrough on Home.
    private func askForRatingIfDue() {
        let somethingUp = pinGate != nil || unlocked != nil || showLog || engine.guidedAccessWalkthroughDue
        guard Self.mayAskForRating(pending: engine.ratingRequestPending, pinGateOpen: somethingUp,
                                   guidedAccessOn: engine.guidedAccessEnabled) else { return }
        engine.ratingRequestHandled()
        requestReview()
    }

    /// The ARM tap: the engine decides (ADR 0054; item 162's G1). After 14 days without a correct PIN, or with none on
    /// record, the PIN first, Cancel staying on Home; otherwise the camera question when due, then the arming screen.
    private func armTapped() {
        if let gate = Self.armTapGate(engine.armTapped()) { ask(gate) }
    }

    /// A gate's button: its PIN pad (ADR 0014), a new opening each time. What an earlier answer was still to open goes with
    /// it, so no later Cancel can open it, whatever iOS reports of the earlier pad (full-25).
    private func ask(_ gate: Gate) {
        unlocked = nil
        pinGate = GateOpening(gate: gate)
    }

    /// The right answer on `opening`'s pad, in front or not: the pad goes, and its area opens once it has. Nothing for an
    /// opening no longer up, whose answer comes late (BACKLOG 290).
    private func answered(_ opening: GateOpening) {
        guard pinGate?.id == opening.id else { return }
        unlocked = opening.gate
        pinGate = nil
    }

    /// A tapped tamper alert wants the log: consume the request and act on it in EVERY
    /// branch (eighth review, L8 — the old order consumed first and then dropped the
    /// request if any PIN gate happened to be up, losing the one notification the owner
    /// most wants). The log open, about to open, or its pad up already: nothing to do. A different gate mid-prompt, or
    /// an area an answer is about to open: the log's gate in its place — the tapped alert's intent wins; the PIN still
    /// gates as always.
    private func openLogFromNotification() {
        engine.consumeEventLogOpenRequest()
        guard !showLog, unlocked != .log, pinGate?.gate != .log else { return }
        ask(.log)
    }

    private var eventLogPresentation: Binding<Bool> {
        Self.eventLogPresentation($showLog, store: eventStore)
    }

    /// A real log transition acknowledges the current records BEFORE navigation
    /// publishes its new state. Opening is reached only after authentication; Back
    /// and backgrounding close the same visit. Redundant closes (including a cancelled
    /// PIN prompt) cannot acknowledge events that arrived after the visit ended.
    @MainActor
    static func eventLogPresentation(_ destination: Binding<Bool>, store: EventStore) -> Binding<Bool> {
        Binding(get: { destination.wrappedValue }, set: { presented in
            guard presented != destination.wrappedValue else { return }
            store.markAllSeen(opening: presented)
            destination.wrappedValue = presented
        })
    }

    /// Opens the area unlocked by a successful PIN, once the prompt has dismissed. An alert tapped meanwhile wins over any
    /// area but the log, though it can be taken only once Malinois is in front (BACKLOG 290).
    private func openUnlocked() {
        let area = unlocked
        unlocked = nil
        guard let dest = area, dest == .log || !engine.eventLogOpenRequested else { return takeWhatWaits() }
        switch dest {
        case .log:      eventLogPresentation.wrappedValue = true
        case .settings: showSettings = true
        case .test:     showTest = true
        case .arm:      engine.armAfterPINCheck()   // the PIN was remembered: on to the arming screen (ADR 0054)
        }
    }

    /// "Event Log (3 new)": the records new since the owner last opened the log (item 81;
    /// arm/disarm and the other state records never count), hidden at 0. It shows without the
    /// PIN, a glanceability trade: it reveals how many, never what, and only opening the
    /// PIN-gated log clears it. A convenience, not a tamper-evidence guarantee: it's the local
    /// count, which an iCloud-only attacker doesn't change (BACKLOG 9a/10).
    private var eventLogTitle: String { Self.eventLogTitle(newCount: eventStore.newRecordCount) }

    /// Pure (unit-tested; item 81): the button's words.
    nonisolated static func eventLogTitle(newCount: Int) -> String {
        newCount > 0 ? "Event Log (\(newCount) new)" : "Event Log"
    }

    /// The Event Log and Settings buttons (item 119). Below the part of Home that scrolls they sit side
    /// by side. At the accessibility text sizes, half the width each, their names broke into a few
    /// letters a line ("E / v / …"), so there they stack, each the full width with its name whole, at
    /// the end of the part that scrolls: pinned below it, stacked, they left it a window a few lines
    /// tall, with ARM out of sight (BACKLOG 128).
    private var bottomButtons: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            Button {
                ask(.log)
            } label: {
                Label { Text(eventLogTitle).fixedSize(horizontal: false, vertical: true).reportedOnScreen(eventLogTitle) }
                      icon: { Image(systemName: "list.bullet.rectangle") }
                    .frame(maxWidth: .infinity)
            }
            .reportedTap(Self.eventLogAction)
            .buttonStyle(.bordered)

            Button {
                ask(.settings)
            } label: {
                Label { Text("Settings").fixedSize(horizontal: false, vertical: true).reportedOnScreen("Settings") }
                      icon: { Image(systemName: "gearshape") }
                    .frame(maxWidth: .infinity)
            }
            .reportedTap(Self.settingsAction)
            .buttonStyle(.bordered)
        }
        .padding(.horizontal)
    }

    private var wordmark: some View {
        MalinoisLockup()
    }

    private var statusBadge: some View {
        VStack(spacing: 6) {
            Text("DISARMED")
                .font(.headline)
                .foregroundStyle(.secondary)
            // At the large text sizes the Event Log's button ends the part that scrolls, below the first screen: the number of new
            // events stands here too, and a tap asks for the PIN as the button does (full-14; BACKLOG 290).
            if typeSize.isAccessibilitySize && eventStore.newRecordCount > 0 {
                Button { ask(.log) } label: {
                    Text(eventLogTitle)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .reportedFrame(Self.newEventsLine)
                }
                .reportedTap(Self.newEventsLine)
                .buttonStyle(.bordered)
            }
            // The account's real state, on every install, since each has all of Malinois (ADR 0128); so too in the moment before the
            // check for Pro has answered. Without Pro, which no install is, the row would say so plainly instead of a green
            // "iCloud ready" (P-05).
            let backsUp = entitlements.proActive || !entitlements.hasResolved
            if backsUp, !settings.cloudBackup {
                // Item 120, F1: with iCloud backup off Malinois uploads nothing new, and the
                // green "iCloud ready" said the opposite. The arming screens say it too.
                // Plain: the owner's choice, not a fault (the owner, 2026-12-21). A warning where a settings reset made it, not
                // the owner (full-215). The arming list warns of it in orange either way.
                let warns = AppSettings.backupOffByReset
                Label(MonitoringEngine.backupOffNotice, systemImage: "icloud.slash")
                    .font(.caption2)
                    .foregroundStyle(warns ? Color.orange : Color.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(MonitoringEngine.backupOffNotice)
                    .read(as: Self.spoken(MonitoringEngine.backupOffNotice, warns: warns))
                    .reportedFact(Self.tintReport(MonitoringEngine.backupOffNotice, warns: warns))
                if let fault = Self.iCloudRowWithBackupOff(cloud.accountState, verified: enrollment.verified,
                                                           grantStands: enrollment.grantStands, alertsOn: settings.notifyOtherDevices,
                                                           otherDeviceSeen: engine.otherDeviceKnown,
                                                           anotherAccount: engine.anotherAccountSignedIn) {
                    statusRow(ready: false, text: fault)
                }
            } else if backsUp {
                statusRow(ready: cloud.accountState.isReady && enrollment.verified,
                          text: Self.iCloudRow(cloud.accountState, verified: enrollment.verified,
                                               newEventsBound: enrollment.newEventsBindToVerifiedAccount))
            } else {
                // What Malinois does, not where the evidence stays: the iPhone's own backups can copy it (item 168's deepseek-2).
                statusRow(ready: false, text: "iCloud backup is Pro - Malinois uploads no evidence")
            }
            statusRow(dot: Self.guidedAccessDot(enabled: engine.guidedAccessEnabled),
                      text: engine.guidedAccessEnabled ? "Guided Access ready" : "Guided Access off")
        }
    }

    /// What Home has to say besides, under the lines on the armed session before.
    private var notices: some View {
        VStack(spacing: 6) {
            // A camera or microphone the last arm needed and iOS has not been asked about, with Home's step (W5, W6;
            // BACKLOG 265's group 6, part 1 (d)).
            if engine.cameraUnanswered {
                Label(ArmCheck.unansweredCameraLine(on: .home), systemImage: "video.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(ArmCheck.unansweredCameraLine(on: .home))
            } else if let notice = engine.cameraNotice {
                Label(notice, systemImage: "video.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            if let clause = engine.micUnanswered {
                Label(ArmCheck.unansweredMicLine(clause, on: .home), systemImage: "mic.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(ArmCheck.unansweredMicLine(clause, on: .home))
            }
            if let notice = engine.audioNotice {
                Label(notice, systemImage: "mic.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            if let notice = engine.sirenNotice {
                Label(notice, systemImage: "speaker.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            if let notice = engine.notificationNotice {
                // A warning once another device has been seen: before that there is no alert to miss (the owner, 2026-12-21).
                let warns = engine.otherDeviceKnown
                Label(notice, systemImage: "bell.slash")
                    .font(.caption2)
                    .foregroundStyle(warns ? Color.orange : Color.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .read(as: Self.spoken(notice, warns: warns))
                    .reportedFact(Self.tintReport(notice, warns: warns))
            }
            // Never under Guided Access, where iOS shows no permission question (ADR 0011: the camera's blocked
            // question was taken as a refusal; Codex's note on 1.8.2): the line waits until it ends. The engine's rule
            // asks it first, before any file (GPT-6-m4.15).
            if engine.notificationAskDue {
                // Asked here, in context, on the device that would show the alert — and only
                // once another device's evidence has arrived in this log (item 69) or this
                // installation is verified for iCloud (item 155's A11). Hide keeps it out of
                // the way; Settings → iCloud carries the same ask.
                VStack(spacing: 4) {
                    Label(Self.notificationAskLine, systemImage: "bell.badge")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .reportedOnScreen(Self.notificationAskLine)
                    HStack(spacing: 10) {
                        Button("Allow notifications") {
                            Task {
                                await NotificationPermission.requestIfUndetermined()
                                await engine.refreshNotificationHealth()
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button("Hide") { engine.hideNotificationAsk() }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal)
            }
            if engine.recoveredInterruptedSession {   // until the owner's own ARM tap (BACKLOG 276's mythos-12)
                // "The Event Log has the record." only while it does (f5w6): a save that failed, or the limit of the log's
                // status entries, can take it away.
                let line = Self.interruptedSessionLine(recordInLog: engine.interruptedSessionRecord.map { record in
                    eventStore.events.contains { $0.id == record }
                } ?? false)
                Label(line, systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(line)
            }
            if engine.reArmSkipped {   // fable-3: the crash-loop guard declined the automatic re-arm
                Label(Self.reArmSkippedNotice, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(Self.reArmSkippedNotice)
            }
            if engine.cloudRestoreInProgress {
                // The launch pull (owner, 2026-09-04): while it runs, an empty log is "loading".
                // It says "Restoring" only for a real restore, otherwise "Checking" (2026-10-11).
                Label(engine.currentLaunchPull.homeLabel, systemImage: "icloud.and.arrow.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            // How the last pull from iCloud went (item 227's Codex-1; the owner's W6 and W8): until a pull runs to the end,
            // and while the last one found records this version cannot read. Not while a pull runs. Only a Pro pull sets it.
            if !engine.cloudRestoreInProgress {
                MainActorForEach(engine.lastCloudPull?.homeLines ?? [], id: \.self) { line in
                    Label(line, systemImage: "icloud.slash")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                        .reportedOnScreen(line)
                }
            }
            if !engine.isOnline && entitlements.proActive {
                // Only meaningful when cloud backup is in use; a free user's evidence stays
                // on-device regardless of connectivity, so this would be misleading (P-05).
                Label("Offline - captured evidence can't upload until you reconnect.",
                      systemImage: "wifi.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            if !settings.hasActiveTripwire(pro: entitlements.proActive) {
                // Two ways to have no *effective* tripwire: none enabled at all, or (free tier)
                // the only one enabled is the Pro-locked audio sensor — which needs its own
                // honest message rather than "turn one on" when one already is (P-04).
                Label(settings.hasActiveTripwire
                      ? "Your only enabled tripwire is audio, which is Pro - enable a free tripwire in Settings or upgrade, or nothing will trigger."
                      : "No tripwires enabled - nothing will trigger. Turn one on in Settings.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            // The defaults include PIN-pad scrambling off and the Sound and Vision tripwires off,
            // so a settings reset the owner didn't ask for can reduce protection.
            // It has to be said, not just logged.
            if AppSettings.loadWasReset {
                Label(Self.settingsResetNotice, systemImage: "gear.badge.xmark")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(Self.settingsResetNotice)
            }
            if eventStore.loadFailed {
                Label(Self.logUnreadableNotice, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(Self.logUnreadableNotice)
            }
            if eventStore.persistDegraded {
                Label(Self.logNotice, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(Self.logNotice)
            }
            // An event log set aside at this launch that the list does not show (a folder or a link in its place), in 1.11's
            // words (item 224's point 1).
            if eventStore.setAsideNotListed {
                Label(Self.setAsideNotListedNotice, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(Self.setAsideNotListedNotice)
            }
            // While any set-aside log is kept, not only at the launch that set it aside (item 122's decision 4 (a)).
            if !eventStore.setAsideLogs.isEmpty {
                let words = SetAsideLogWords.home(of: eventStore.setAsideLogs.count)
                Label(words, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(words)
            }
            // Only while the log is saving: the notice says it is. When the log's write fails too (a full disk fails
            // both; an event that cannot be encoded does), the notice above says new events are not being saved, and
            // this one beside it said the opposite (item 220; the owner, 2026-11-10: "as you recommend").
            if eventStore.journalDegraded && !eventStore.persistDegraded {
                Label(Self.journalNotice, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(Self.journalNotice)
            }
            // From a launch that could not read the journal in full, until the Event Log was opened after Home could show this
            // (item 224's point 12; ADR 0090, as amended).
            if eventStore.journalNotReadInFull {
                Label(Self.journalNotReadInFullNotice, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(Self.journalNotReadInFullNotice)
            }
            if let notice = engine.cloudResetNotice {
                Label(notice, systemImage: "icloud.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(notice)
            }
            if Self.showsUploadRefused(refused: engine.cloudRefusalShown, pro: entitlements.proActive,
                                       backupOn: settings.cloudBackup) {   // not a full iCloud while signed out (GPT-6-m4.5)
                Label(Self.uploadRefusedLine(quota: engine.cloudRefusalNamesFullICloud), systemImage: "icloud.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(Self.uploadRefusedLine(quota: engine.cloudRefusalNamesFullICloud))
            }
            if let line = Self.iCloudPauseLine(proActive: entitlements.proActive, backupOn: settings.cloudBackup,
                                               verified: enrollment.verified,
                                               newEventsBound: enrollment.newEventsBindToVerifiedAccount,
                                               cloudUnavailable: cloud.cloudUnavailable,
                                               enrollmentDamaged: enrollment.isDamaged,
                                               anotherAccount: engine.anotherAccountSignedIn) {
                Label(line, systemImage: "icloud.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(line)
            }
            if cloud.cloudUnavailable {
                Label("iCloud backup isn't available in this build - evidence is kept on-device only. A signed build with an iCloud container restores off-device sync.",
                      systemImage: "icloud.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
        }
    }

    /// A status line — colored dot + label — matching the iCloud/Guided Access rows.
    private func statusRow(ready: Bool, text: String) -> some View {
        statusRow(dot: ready ? .ready : .warning, text: text)
    }

    /// A status line with its dot: green when ready, orange for a warning, grey when neither (item 240).
    private func statusRow(dot: StatusDot, text: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dot == .ready ? Color.green : dot == .warning ? Color.orange : Color.secondary)
                .frame(width: 8, height: 8)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .reportedOnScreen(text)
    }

}

extension View {
    /// Read so by VoiceOver, and told to a test, which has no accessibility elements to ask (full-115).
    func read(as words: String) -> some View { accessibilityLabel(words).reportedFact("Spoken: " + words) }
}
