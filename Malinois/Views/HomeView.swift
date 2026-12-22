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
    static let eventLogAction = "Event Log"
    static let settingsAction = "Settings"
    static let testSensorsAction = "Test sensors"
    /// Where Home's middle part is laid out, as a test reads it (`reportedFrame`; item 271's B): never shown.
    static let middlePartFrame = "Home's middle part"

    /// Home's orange line while what this installation records stays on this iPhone until it verifies iCloud access:
    /// before its first verification, or after another account was seen (item 140 pins its words).
    /// Said when the crash-loop guard declined an automatic re-arm (fable-3 on Fable's review of 75; item 132).
    static let reArmSkippedNotice = "Not re-armed automatically: Malinois was closed again within 90 seconds of re-arming "
        + "itself. Arm it again when you're ready."
    static let iCloudPausedNotice = "iCloud is paused. Verify iCloud access in Settings to back up new events; Malinois won't upload events recorded before then."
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

    /// Home's orange iCloud line, or nil for none (item 140's codex-1): on Pro, with iCloud backup on (off, the
    /// backup-off line says new events stay here), in a build with iCloud, while this installation's access is not
    /// current and new events are tied to no verified account (`newEventsBound` false): only a verification helps.
    static func iCloudPauseLine(proActive: Bool, backupOn: Bool, verified: Bool, newEventsBound: Bool,
                                cloudUnavailable: Bool, enrollmentDamaged: Bool = false) -> String? {
        guard proActive, backupOn, !verified, !newEventsBound, !cloudUnavailable else { return nil }
        return enrollmentDamaged ? CloudEnrollment.damagedRecordLine : iCloudPausedNotice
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

    /// Pure (unit-tested; ADR 0054): the gate the ARM tap's outcome opens, if any: the PIN pad when the engine asks for
    /// the PIN first (`MonitoringEngine.armTapped`), otherwise none, the arming having begun.
    static func armTapGate(_ outcome: MonitoringEngine.ArmTapOutcome) -> Gate? { outcome == .askForPIN ? .arm : nil }

    /// Pure (unit-tested; item 137, ADR 0058): whether Home makes Apple's rating request now. Only when a calm disarm has
    /// Home's offer of notifications for cross-device alerts (item 69).
    static let notificationAskLine = "Cross-device alerts need notifications on this device. You can also allow it later in Settings → iCloud."
    /// Home's line while iCloud has refused an upload that has not gone through since (32.R1): the arm check shows it
    /// too (ADR 0101).
    static let uploadRefusedNotice = "iCloud refused an evidence upload - evidence is kept on this device and will "
        + "retry. Check your iCloud storage."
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

    /// asked for it (`MonitoringEngine.ratingRequestPending`), with no PIN pad up and Guided Access off; otherwise it
    /// waits for the next chance on Home.
    static func mayAskForRating(pending: Bool, pinGateOpen: Bool, guidedAccessOn: Bool) -> Bool {
        pending && !pinGateOpen && !guidedAccessOn
    }

    @State private var pinGate: Gate?      // PIN prompt currently showing
    @State private var unlocked: Gate?     // area to open once the PIN clears
    @State private var showSettings = false
    @State private var showLog = false
    @State private var showTest = false
    @State private var showPaywall = false
    @State private var showFirstSessionCard = false   // item 240's D1
    /// Each listed device's latest answer, the last one shown while the next read runs: read by Home's own task, outside
    /// Home's scroll view, so each device is read once a round (round p, GPT-6-o.8).
    @State private var otherDevicesHeard: [UUID: LastHeard] = [:]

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
                        VStack(spacing: 18) {
                            statusBadge

                            if showFirstSessionCard { firstSessionCard }

                            // The owner's other devices armed now, when each was last heard from and its battery,
                            // in plain view (ADR 0107); on Pro, where beats are. Their reads run outside this scroll
                            // view (round p, GPT-6-o.8).
                            let others = otherArmedDevices
                            if !others.isEmpty {
                                OtherDevicesSection(devices: others, heard: otherDevicesHeard, online: engine.isOnline)
                            }

                            Button(action: armTapped) {
                                VStack(spacing: 6) {
                                    Image("MalinoisEmblem")
                                        .resizable()
                                        .scaledToFit()
                                        .frame(height: 118)
                                    Text("ARM")
                                        .font(.largeTitle.weight(.bold))
                                        .tracking(4)
                                        .foregroundStyle(Brand.blueDeep)   // matches the logo blue on the dark ground
                                }
                                .frame(width: 220, height: 220)
                                .background(
                                    Circle().fill(Brand.emblemGround)
                                        .overlay(Circle().strokeBorder(Brand.blue, lineWidth: 3))
                                )
                            }
                            .buttonStyle(.plain)
                            // Arming is held until the entitlement check completes, so a session can't be
                            // snapshotted as free-tier while StoreKit is still answering. The wait is a
                            // local cache read, and the status row above says "Checking Pro status…"
                            // throughout — a visible pause rather than a silently degraded watch.
                            .disabled(engine.armingBlockedByEntitlementCheck)
                            .opacity(engine.armingBlockedByEntitlementCheck ? 0.5 : 1)
                            .reportedAction(Self.armAction) { armTapped() }

                            // PIN-gated like the log and Settings: the test view lists exactly which
                            // tripwires are enabled and shows their live thresholds, which is the same
                            // reconnaissance the Settings gate exists to deny.
                            Button {
                                ask(.test)
                            } label: {
                                Label("Test sensors", systemImage: "dot.radiowaves.left.and.right")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .reportedAction(Self.testSensorsAction) { ask(.test) }

                            if typeSize.isAccessibilitySize { bottomButtons }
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
            .fullScreenCover(item: $pinGate, onDismiss: openUnlocked) { gate in
                PINEntryView(title: gate.prompt, allowBiometrics: gate.allowsBiometrics) {
                    unlocked = gate     // open it after the PIN cover dismisses
                    pinGate = nil
                } onCancel: {
                    pinGate = nil
                } onFailure: {
                    engine.noteWrongPIN(on: gate.wrongPINPad)   // a status entry naming the gate (ADR 0109)
                }
                // Over Home, which a queued alert's gate covers at a disarm, the camera may still be stopping: its own
                // badge (gpt6.3-astra-f5e2). A gate that replaces another starts afresh (f5e4).
                .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher, reportedAs: Self.gateBadgePlace)
                .id(gate)
            }
            .sheet(isPresented: $showSettings, onDismiss: {
                engine.recordProtectionChanges()   // item 91
                Task { await engine.refreshNotificationHealth() }   // an answer given in Settings (gemini-4-neon-m2.4)
                engine.refreshDeviceName()   // a label given there, at once (GPT-6-n.5)
                engine.refreshUnansweredPermissions()   // an answer or a switch there: Home's lines (the end look's astra-2)
            },
                   content: { SettingsView() })
            .sheet(isPresented: $showTest) { DryRunView() }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .navigationDestination(isPresented: eventLogPresentation) {
                // Back is drawn by iOS, so a unit test cannot press it: this lets a test close the log as Back does
                // (round p). Nothing in Release.
                EventLogView().reportedAction(Self.eventLogBack) { eventLogPresentation.wrappedValue = false }
            }
            .task { await cloud.refreshAccountState() }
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
                guard phase == .background else { return }
                eventLogPresentation.wrappedValue = false
                showSettings = false
                showTest = false
                pinGate = nil
                unlocked = nil
            }
            // A tapped tamper alert deep-links here (behind the same PIN gate as the log
            // button — the tap saves a hop, never a credential). Both hooks are needed: the
            // cold-launch tap sets the flag before Home exists (`onAppear` picks it up), and
            // a tap while Home is already showing arrives as a change.
            .onChange(of: engine.eventLogOpenRequested) { _, requested in
                if requested { openLogFromNotification() }
            }
            .onAppear {
                showFirstSessionCard = FirstSessionCard.shows(hasDisarmedOnce: OnboardingState.hasDisarmedOnce,
                                                              dismissed: OnboardingState.firstSessionCardDismissed)
                if engine.eventLogOpenRequested { openLogFromNotification() }
                Task { await engine.refreshNotificationHealth() }   // a pull-to-refresh or Settings may have changed the picture (item 69)
                // Another device armed meanwhile (round o, GPT-6-n.1); not in the background: coming forward pulls then
                // (round p, GPT-6-o.10).
                if scenePhase != .background { Task { await engine.pullForHome() } }
                askForRatingIfDue()
            }
            // The Event Log closed: pull, for a device armed while it was open; its own pull ran when it opened. Not
            // when Home's background hook closes it (round p, GPT-6-o.1).
            .onChange(of: showLog) { _, shown in
                if !shown, scenePhase != .background { Task { await engine.pullForHome() } }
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
                await OtherDevicesSection.read(devices, engine: engine) { otherDevicesHeard[$0] = $1 }
            }
            // Apple's rating request after a calm disarm (item 137): when Home is back, or once Guided Access ends or
            // the PIN pad closes, whichever comes last.
            .onChange(of: engine.ratingRequestPending) { _, _ in askForRatingIfDue() }
            .onChange(of: engine.guidedAccessEnabled) { _, _ in askForRatingIfDue() }
            .onChange(of: pinGate) { _, _ in askForRatingIfDue() }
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
        pinGate = .log
    }

    /// Apple's rating request at a calm moment (item 137, ADR 0058): iOS decides whether to show it.
    private func askForRatingIfDue() {
        guard Self.mayAskForRating(pending: engine.ratingRequestPending, pinGateOpen: pinGate != nil,
                                   guidedAccessOn: engine.guidedAccessEnabled) else { return }
        engine.ratingRequestHandled()
        requestReview()
    }

    /// The ARM tap: the engine decides (ADR 0054; item 162's G1). After 14 days without a correct PIN, or with none on
    /// record, the PIN first, Cancel staying on Home; otherwise the camera question when due, then the arming screen.
    private func armTapped() {
        if let gate = Self.armTapGate(engine.armTapped()) { pinGate = gate }
    }

    /// A gate's button: its PIN pad (ADR 0014).
    private func ask(_ gate: Gate) { pinGate = gate }

    /// A tapped tamper alert wants the log: consume the request and act on it in EVERY
    /// branch (eighth review, L8 — the old order consumed first and then dropped the
    /// request if any PIN gate happened to be up, losing the one notification the owner
    /// most wants). Already-open log: nothing to do. A different gate mid-prompt: retarget
    /// it to the log — the tapped alert's intent wins; the PIN still gates as always.
    private func openLogFromNotification() {
        engine.consumeEventLogOpenRequest()
        guard !showLog else { return }
        pinGate = .log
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
            store.markAllSeen()
            destination.wrappedValue = presented
        })
    }

    /// Opens the area unlocked by a successful PIN, once the prompt has dismissed.
    private func openUnlocked() {
        guard let dest = unlocked else { return }
        unlocked = nil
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
            .buttonStyle(.bordered)
            .reportedAction(Self.eventLogAction) { ask(.log) }

            Button {
                ask(.settings)
            } label: {
                Label { Text("Settings").fixedSize(horizontal: false, vertical: true).reportedOnScreen("Settings") }
                      icon: { Image(systemName: "gearshape") }
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .reportedAction(Self.settingsAction) { ask(.settings) }
        }
        .padding(.horizontal)
    }

    /// "Last armed 2:15 PM – 3:42 PM · 1:23:45" when the wall-clock window is known;
    /// falls back to duration-only for a session recorded before the interval was tracked.
    private func lastArmedText(duration: TimeInterval, interval: (start: Date, end: Date)?) -> String {
        guard let interval else { return "Last armed for \(duration.clockString)" }
        let hm = Date.FormatStyle.dateTime.hour().minute()
        return "Last armed \(interval.start.formatted(hm)) – \(interval.end.formatted(hm)) · \(duration.clockString)"
    }

    private var wordmark: some View {
        MalinoisLockup()
    }

    private var statusBadge: some View {
        VStack(spacing: 6) {
            Text("DISARMED")
                .font(.headline)
                .foregroundStyle(.secondary)
            // Cloud backup is Pro. Only show real iCloud account status when it's actually in
            // use; on the free tier say so plainly instead of a green "iCloud ready" the free
            // user never benefits from (P-05).
            if !entitlements.hasResolved {
                // Same discipline as the iCloud row's own "Checking iCloud…": say we don't
                // know yet rather than guessing a tier and correcting it a moment later.
                statusRow(ready: false, text: "Checking Pro status…")
            } else if entitlements.proActive, !settings.cloudBackup {
                // Item 120, F1: with iCloud backup off Malinois uploads nothing new, and the
                // green "iCloud ready" said the opposite. The arming screens say it too.
                Label(MonitoringEngine.backupOffNotice, systemImage: "icloud.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(MonitoringEngine.backupOffNotice)
            } else if entitlements.proActive {
                statusRow(ready: cloud.accountState.isReady && enrollment.verified,
                          text: Self.iCloudRow(cloud.accountState, verified: enrollment.verified,
                                               newEventsBound: enrollment.newEventsBindToVerifiedAccount))
            } else {
                // What Malinois does, not where the evidence stays: the iPhone's own backups can copy it (item 168's deepseek-2).
                statusRow(ready: false, text: "iCloud backup is Pro - Malinois uploads no evidence")
            }
            statusRow(dot: Self.guidedAccessDot(enabled: engine.guidedAccessEnabled),
                      text: engine.guidedAccessEnabled ? "Guided Access ready" : "Guided Access off")
            if let last = engine.lastArmedDuration {
                Label(lastArmedText(duration: last, interval: engine.lastArmedInterval),
                      systemImage: "clock.arrow.circlepath")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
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
                Label(notice, systemImage: "bell.slash")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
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
                Label(SetAsideLogWords.home,
                      systemImage: "externaldrive.badge.exclamationmark")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                    .reportedOnScreen(SetAsideLogWords.home)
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
            // From a launch that could not read the journal in full, until Malinois closes (item 224's point 12; ADR 0090).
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
                                               enrollmentDamaged: enrollment.isDamaged) {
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
            proBanner
        }
    }

    /// Pro status line. Purchased and Early-Access Pro share the collar badge; only
    /// Early-Access links to the support screen. Otherwise: the 30-day trial
    /// starts at first launch, so a new install shows a low-key "Pro trial active — N days
    /// left" indicator (a positive status, not an upsell nag); once the trial lapses it makes
    /// the reduced protection explicit.
    @ViewBuilder
    private var proBanner: some View {
        HomeProBadge(status: entitlements.status) { showPaywall = true }
        if entitlements.trialEnded {
            VStack(spacing: 6) {
                Label("Pro trial ended - your device is still protected. Local detection and evidence keep working; cloud backup and cross-device alerts are off.",
                      systemImage: "lock.circle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                Button(PaywallView.priced("Restore protection", displayPrice: entitlements.product?.displayPrice)) { showPaywall = true }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(.horizontal)
        } else if entitlements.status == .trial, let days = entitlements.trialDaysRemaining {
            Button { showPaywall = true } label: {
                Label {
                    Text(days <= 3 ? "\(days) day\(days == 1 ? "" : "s") of Pro left - tap to keep it"
                                   : "Pro trial active - \(days) days left")
                } icon: {
                    CollarIcon(height: 12)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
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

/// The same permanent Pro branding for purchasers and Early-Access members. Only
/// Early-Access opens the support sheet; purchasers are not offered another upgrade.
struct HomeProBadge: View {
    let status: ProEntitlements.Status
    var showSupport: @MainActor () -> Void
    /// The badge's way to the support screen, as a test presses it (gpt6.3-astra-f5b9: a real route to it).
    static let supportAction = "Pro badge: the support screen"

    @ViewBuilder
    var body: some View {
        if status == .pro {
            badge
        } else if status == .earlyAccess {
            Button(action: showSupport) { badge }
                .buttonStyle(.plain)
                .reportedAction(Self.supportAction, showSupport)   // the closure the button runs
        }
    }

    private var badge: some View {
        Label {
            Text("Pro")
        } icon: {
            CollarIcon(height: 12)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}
