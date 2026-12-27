//
//  OnboardingViews.swift
//  Malinois
//
//  Two one-time screens that fire at the moments the owner is actually receptive:
//
//  1. `TrialWelcomeView` — right after PIN setup. During Early-Access (BACKLOG 66) it states
//     the promise: Pro is free for this install, permanently. Otherwise it states plainly that
//     the 30-day Pro trial has already started and that some of what they're about to use will
//     switch off when it ends. The trial begins at first launch (see `ProEntitlements`), so
//     without this the first experience silently *is* Pro and the eventual downgrade reads as
//     features being taken away.
//  2. `GuidedAccessPromptView` — after the first completed armed session. Guided Access is the
//     difference between "logs a tamper" and "can't be stopped", and the arming screen's
//     coaching is easy to skim past while impatient to arm. After a real session the owner has
//     context for why it matters.
//
//  Both are shown once and never again; the flags live in `OnboardingState`.
//

import SwiftUI

/// One-time onboarding flags. Kept together so the "seen" keys can't drift apart from the
/// screens that consume them, and so tests/reset paths have a single place to look.
enum OnboardingState {
    private static let welcomeKey = "com.malinois.onboarding.seenTrialWelcome"
    private static let guidedAccessKey = "com.malinois.onboarding.seenGuidedAccessPrompt"
    private static let armedOnceKey = "com.malinois.onboarding.hasArmedOnce"
    private static let disarmedOnceKey = "com.malinois.onboarding.hasDisarmedOnce"
    private static let notificationAskHiddenKey = "com.malinois.onboarding.notificationAskHidden"
    private static let disarmBriefingKey = "com.malinois.onboarding.acknowledgedDisarmBriefing"
    private static let guidedAccessBriefingKey = "com.malinois.onboarding.acknowledgedGuidedAccessBriefing"
    private static let voiceControlBriefingKey = "com.malinois.onboarding.acknowledgedVoiceControlBriefing"
    private static let sideButtonBriefingKey = "com.malinois.onboarding.acknowledgedSideButtonBriefing"
    private static let firstSessionCardKey = "com.malinois.onboarding.firstSessionCardDismissed"
    private static let noDeleteBriefingKey = "com.malinois.onboarding.acknowledgedNoDeleteBriefing"
    private static let emergencyCallsBriefingKey = "com.malinois.onboarding.acknowledgedEmergencyCallsBriefing"
    private static let armedUnderGuidedAccessKey = "com.malinois.onboarding.hasArmedUnderGuidedAccess"

    static var hasSeenTrialWelcome: Bool {
        get { UserDefaults.standard.bool(forKey: welcomeKey) }
        set { UserDefaults.standard.set(newValue, forKey: welcomeKey) }
    }

    static var hasSeenGuidedAccessPrompt: Bool {
        get { UserDefaults.standard.bool(forKey: guidedAccessKey) }
        set { UserDefaults.standard.set(newValue, forKey: guidedAccessKey) }
    }

    /// The owner tapped Hide on Home's "Allow notifications" line (item 69, owner ask
    /// 2026-09-05); the ask stays reachable under Settings → iCloud.
    static var notificationAskHidden: Bool {
        get { UserDefaults.standard.bool(forKey: notificationAskHiddenKey) }
        set { UserDefaults.standard.set(newValue, forKey: notificationAskHiddenKey) }
    }

    /// Whether a watch has ever gone live on this install (BACKLOG 68). Set when the first
    /// watch reaches covert; read by `beginArming` to auto-lift the Guided Access requirement
    /// for the very first arm only. Cleared with the app (a reinstall is a fresh first arm).
    static var hasArmedOnce: Bool {
        get { UserDefaults.standard.bool(forKey: armedOnceKey) }
        set { UserDefaults.standard.set(newValue, forKey: armedOnceKey) }
    }

    /// Whether the owner has disarmed from the black screen with the PIN on this install (item
    /// 107). Until then the tamper warning shows how to disarm (`DisarmTip`). Set by a correct PIN
    /// on the armed screen's pad; cleared with the app, so a reinstall shows the tip again.
    static var hasDisarmedOnce: Bool {
        get { UserDefaults.standard.bool(forKey: disarmedOnceKey) }
        set { UserDefaults.standard.set(newValue, forKey: disarmedOnceKey) }
    }

    /// Whether the owner has acknowledged the first-arm screen's part on disarming (item 131). Cleared with the app,
    /// so a reinstall shows it again; seeded at launch, so an install that armed before 1.8 never sees it.
    static var acknowledgedDisarmBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: disarmBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: disarmBriefingKey) }
    }

    /// The same for its part on ending Guided Access, due at the first arm under Guided Access (item 131).
    static var acknowledgedGuidedAccessBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: guidedAccessBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: guidedAccessBriefingKey) }
    }

    /// The same for its part on turning Voice Control off (item 144 (e)), due at every arm the owner starts until
    /// acknowledged, with or without Guided Access. Never seeded (`seedFirstArmBriefing` leaves it alone), so every
    /// install sees it once, updated ones included (ADR 0050, amended for 1.8.1).
    static var acknowledgedVoiceControlBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: voiceControlBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: voiceControlBriefingKey) }
    }

    /// The same for its part on turning Guided Access's Side Button off (BACKLOG 153), due at every arm the owner
    /// starts with Guided Access on, until acknowledged. Never seeded, so every install sees it once (ADR 0072).
    static var acknowledgedSideButtonBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: sideButtonBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: sideButtonBriefingKey) }
    }

    /// The same for its part on emergency calls (BACKLOG 290's W1), due at every arm the owner starts with Guided Access on, until
    /// acknowledged. Never seeded, so every install sees it once.
    static var acknowledgedEmergencyCallsBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: emergencyCallsBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: emergencyCallsBriefingKey) }
    }

    /// Writes both acknowledgments' starting values once, at launch, before anything can arm (item 131; the owner's
    /// choice, new installs only: `FirstArmBriefing.initialAcknowledged`). Stored values are kept.
    static func seedFirstArmBriefing() {
        let defaults = UserDefaults.standard
        for key in [disarmBriefingKey, guidedAccessBriefingKey, noDeleteBriefingKey] {   // item 240's D2: new installs only
            defaults.set(FirstArmBriefing.initialAcknowledged(stored: defaults.object(forKey: key) as? Bool,
                                                              hasArmedOnce: hasArmedOnce), forKey: key)
        }
    }

    /// The same for the "No one can delete an entry" part (item 240's D2 (a)), seeded with the disarm part's rule, so
    /// only a new install sees it.
    static var acknowledgedNoDeleteBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: noDeleteBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: noDeleteBriefingKey) }
    }

    /// Whether an armed session has gone live under Guided Access on this install (item 240's D3): after it, the arming
    /// screen folds its setup steps into one line. Cleared with the app.
    static var hasArmedUnderGuidedAccess: Bool {
        get { UserDefaults.standard.bool(forKey: armedUnderGuidedAccessKey) }
        set { UserDefaults.standard.set(newValue, forKey: armedUnderGuidedAccessKey) }
    }

    /// Home's card after the first disarm was dismissed (item 240's D1): seeded at launch, so an install that armed
    /// before this build never sees it; cleared with the app.
    static var firstSessionCardDismissed: Bool {
        get { UserDefaults.standard.bool(forKey: firstSessionCardKey) }
        set { UserDefaults.standard.set(newValue, forKey: firstSessionCardKey) }
    }

    /// Writes the card's starting value once, at launch (`FirstSessionCard.initialDismissed`). A stored value is kept.
    static func seedFirstSessionCard() {
        let defaults = UserDefaults.standard
        let stored = defaults.object(forKey: firstSessionCardKey) as? Bool
        defaults.set(FirstSessionCard.initialDismissed(stored: stored, hasArmedOnce: hasArmedOnce), forKey: firstSessionCardKey)
    }

    /// Writes `hasDisarmedOnce`'s starting value once, at launch, before anything can arm: a new
    /// install starts with the tip; an install that armed before this build starts without it
    /// (`DisarmTip.initialHasDisarmedOnce`). A stored value is kept.
    static func seedHasDisarmedOnce() {
        let defaults = UserDefaults.standard
        let stored = defaults.object(forKey: disarmedOnceKey) as? Bool
        defaults.set(DisarmTip.initialHasDisarmedOnce(stored: stored, hasArmedOnce: hasArmedOnce),
                     forKey: disarmedOnceKey)
    }

    /// Whether the post-session Guided Access nudge is due. Pure (unit-tested).
    ///
    /// Deliberately narrow. It fires only after a session that actually *ran* (so cancelling the
    /// arming flow doesn't count), and never when Guided Access is already on — an owner who has
    /// set it up doesn't need to be told it matters, and nagging them is how a security prompt
    /// gets trained into reflexive dismissal.
    static func shouldPromptForGuidedAccess(completedASession: Bool,
                                            guidedAccessOn: Bool,
                                            alreadySeen: Bool) -> Bool {
        completedASession && !guidedAccessOn && !alreadySeen
    }
}

// MARK: - Welcome (item 240)

/// The first screen of an install with no PIN, and what a launch shows (BACKLOG items 221 and 240;
/// docs/design/onboarding.md, APPROVED 2026-11-12). Its words are approved text: the App Store description's first
/// sentence and SECURITY.md's own-device sentence. "See it work" opens Test sensors before any PIN exists: with no PIN
/// there is nothing to hide, and a reinstall still has its PIN, so an owner's phone never comes back here (PIN
/// continuity); once a PIN exists, Test sensors asks for it on Home as before.
enum Welcome {
    static let summary = "Malinois detects when someone handles your unattended iPhone, even someone who knows your iPhone passcode."
    static let ownDevice = "Use Malinois only on your own device. It is intended to help you notice and record someone handling your unattended phone, not to monitor other people without their knowledge."
    static let seeItWork = "See it work"
    static let setAPIN = "Set a PIN"

    /// What a launch shows.
    enum LaunchScreen: Equatable { case pinStorageUnavailable, recovery, welcome, pinSetup, app }

    /// Pure (unit-tested): in RootView's order. A PIN store that cannot be read yet, while disarmed, says so; a
    /// recovery owed (a reinstall that still has its PIN, or evidence without one) comes next; an install with no PIN
    /// opens on the welcome screen, and its "Set a PIN" leads to setup; otherwise the app.
    static func launchScreen(pinUnresolved: Bool, disarmed: Bool, recovery: Bool, needsPINSetup: Bool,
                             pinSetupChosen: Bool) -> LaunchScreen {
        if pinUnresolved, disarmed { return .pinStorageUnavailable }
        if recovery { return .recovery }
        if needsPINSetup { return pinSetupChosen ? .pinSetup : .welcome }
        return .app
    }
}

/// Home's card after the owner's first disarm (item 240's D1 (a), the owner's words of 2026-11-12): it leads to the
/// Event Log through the usual PIN or face gate, and either button removes it for good.
enum FirstSessionCard {
    static let text = "Your first armed session is over. The Event Log has what it recorded."
    static let openLog = "Open the Event Log"
    static let notNow = "Not now"

    /// Pure (unit-tested): after the first disarm, until dismissed.
    static func shows(hasDisarmedOnce: Bool, dismissed: Bool) -> Bool { hasDisarmedOnce && !dismissed }

    /// Pure (unit-tested): the starting value, written once when this build first runs. A stored value always wins;
    /// without one, an install that has armed before starts dismissed, so only a new install sees the card.
    static func initialDismissed(stored: Bool?, hasArmedOnce: Bool) -> Bool { stored ?? hasArmedOnce }
}

/// The welcome screen (item 240): what Malinois does, whose device it is for, and two ways on.
struct WelcomeView: View {
    /// Where Welcome's REC row is, for a test (BACKLOG 276's C′).
    static let badgePlace = "Welcome"

    var onSeeItWork: () -> Void
    var onSetAPIN: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image("MalinoisEmblem")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 118)
                    .accessibilityHidden(true)
                Text(Welcome.summary)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .reportedOnScreen(Welcome.summary)
                Text(Welcome.ownDevice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .reportedOnScreen(Welcome.ownDevice)
                // Each button reports its action, for a test to press (item 240): the same closure the button runs.
                VStack(spacing: 12) {
                    Button(action: onSeeItWork) {
                        Text(Welcome.seeItWork).frame(maxWidth: 260)
                    }
                    .buttonStyle(.bordered)
                    .reportedAction(Welcome.seeItWork) { onSeeItWork() }
                    Button(action: onSetAPIN) {
                        Text(Welcome.setAPIN).frame(maxWidth: 260)
                    }
                    .buttonStyle(.borderedProminent)
                    .reportedAction(Welcome.setAPIN) { onSetAPIN() }
                }
                .padding(.top, 8)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        // After "See it work" with Vision on, the camera may still be stopping: its own row, from the root's signal (C′).
        .recordingBadge(reportedAs: Self.badgePlace)
    }
}

// MARK: - Verification in the first run (ADR 0113)

/// The one-time step at the end of PIN setup and of PIN recovery that offers Verify iCloud access (ADR 0113): nothing is
/// saved for it, so it shows at that moment or not at all.
enum FirstRunVerification {
    static let title = "Back up to iCloud and alert your other devices"
    /// With what the other devices need for the alerts: on an iPhone or iPad, a PIN and iCloud access verified there, as
    /// only then does Malinois ask it for notifications (BACKLOG 286's mythos-2; the owner, 2026-12-20: "Approve as
    /// written").
    static let text = "Malinois uploads evidence to your private iCloud and alerts your other Apple devices "
        + "through iCloud only after you verify iCloud access on this iPhone. Malinois won't upload anything recorded "
        + "before you verify. For the alerts on your other devices: on an iPhone or iPad, install Malinois, set a PIN, "
        + "verify iCloud access there too and allow notifications; on an Apple Watch, open it once."
    static let verifyButton = "Verify iCloud access"
    static let notNowButton = "Not now"
    static let underTheButton = "Uses Face ID, Touch ID, or your device passcode."
    static let noAccountLine = "iCloud isn't available on this iPhone right now. When it is, verify in Settings → iCloud."

    /// Pure (unit-tested): whether the step shows, at the end of PIN setup or recovery: on Pro (nil: the entitlement
    /// check has not answered yet, and there is no step), with iCloud backup on, when the enrollment file reads with no
    /// account ever granted, not under Guided Access, where iOS holds the device check, and only while the engine is
    /// disarmed, so it never covers a countdown or an armed session.
    static func stepWanted(pro: Bool?, backupOn: Bool, noAccountEverGranted: Bool, guidedAccess: Bool,
                           disarmed: Bool) -> Bool {
        pro == true && backupOn && noAccountEverGranted && !guidedAccess && disarmed
    }

    /// What follows PIN setup: the step, when wanted, then the trial welcome, when due.
    static func afterPINSetup(stepWanted: Bool, trialWelcomeDue: Bool) -> (step: Bool, trialWelcome: Bool) {
        (stepWanted, trialWelcomeDue)
    }

    /// What follows a PIN recovery: the step, when wanted, unless the recovery goes on to Set a PIN, whose end offers it.
    static func afterRecovery(goesOnToPINSetup: Bool, stepWanted: Bool) -> Bool {
        stepWanted && !goesOnToPINSetup
    }
}

/// The step's screen (ADR 0113): why to verify, Verify iCloud access and Not now. The verification is the engine's, as
/// Settings' button runs it; the screen closes once it is verified or the owner chooses Not now.
struct FirstRunVerificationView: View {
    /// Where the first run's Verify step has its REC row, for a test (gpt6.3-astra-f5r13).
    static let badgePlace = "the first run's Verify step"

    @EnvironmentObject private var engine: MonitoringEngine
    var onDone: () -> Void
    @State private var busy = false
    @State private var note: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(systemName: "icloud.and.arrow.up")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                    .padding(.top, 24)
                Text(FirstRunVerification.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .reportedOnScreen(FirstRunVerification.title)
                Text(FirstRunVerification.text)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .reportedOnScreen(FirstRunVerification.text)
                VStack(spacing: 8) {
                    Button(busy ? "Verifying…" : FirstRunVerification.verifyButton) { verify() }
                        .reportedAction(FirstRunVerification.verifyButton) { verify() }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy)
                    Text(FirstRunVerification.underTheButton)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .reportedOnScreen(FirstRunVerification.underTheButton)
                    if let note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .reportedOnScreen(note)
                    }
                }
                Button(FirstRunVerification.notNowButton, action: onDone)
                    .reportedAction(FirstRunVerification.notNowButton) { onDone() }
                    .disabled(busy)
            }
            .padding(24)
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled()
        .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher, reportedAs: Self.badgePlace)   // f5r13
    }

    private func verify() {
        busy = true
        note = nil
        Task {
            let outcome = await engine.verifyCloudAccess()
            busy = false
            switch outcome {
            case .verified: onDone()
            case .unavailable: note = FirstRunVerification.noAccountLine
            case .notVerified: note = engine.cloud.enrollment.notice
            }
        }
    }
}

// MARK: - Trial welcome

/// Shown once, immediately after PIN setup.
struct TrialWelcomeView: View {
    /// Where the trial welcome's REC row is, for a test (gpt6.3-astra-f5r13).
    static let badgePlace = "the trial welcome"

    @EnvironmentObject private var entitlements: ProEntitlements
    var onDismiss: () -> Void

    /// What Pro adds: icon, title, detail (item 140 pins its words).
    static let proRows: [(String, String, String)] = [
        ("icloud.and.arrow.up", "Evidence backed up to your private iCloud",
         "Once you verify iCloud access, uploading starts as soon as a tamper fires, so evidence can outlast the phone being "
            + "switched off or lost."),
        ("iphone.radiowaves.left.and.right", "Alerts on your other Apple devices",
         "Once you verify iCloud access, your other devices get a tamper alert through iCloud when they can be reached. "
            + "On an iPhone or iPad, install Malinois, set a PIN, verify iCloud access there too and allow notifications; "
            + "on an Apple Watch, open it once."),   // BACKLOG 286's mythos-2
        ("camera.on.rectangle", "Both cameras at once, longer clips", "More frames, and the face plus the room together."),
        ("waveform", "The Sound tripwire", "Trips on a sudden sound nearby."),
        ("eye", "The Vision tripwire", "While the camera is ready (on a charger by default), it watches its view for movement.")
    ]

    private var daysLeft: Int { entitlements.trialDaysRemaining ?? ProEntitlements.trialDays }

    // This screen fires on first *setup*, which is not the same as a first-ever install: the
    // trial start and a purchase both survive app deletion (Keychain / the App Store account).
    // So a reinstall can arrive here already owning Pro, or with the trial long lapsed —
    // announcing "your trial has started" in either case would simply be false.
    private var headline: String {
        switch entitlements.status {
        case .pro:         "Malinois Pro is active"
        case .earlyAccess: "Malinois Pro is free for Early-Access installs"
        case .trial:       "Your \(ProEntitlements.trialDays)-day Pro trial has started"
        case .free:        "Welcome to Malinois"
        }
    }
    private var subhead: String {
        switch entitlements.status {
        case .pro:         "You own Pro - everything below is unlocked, permanently."
        case .earlyAccess: "Permanently · no card, nothing to cancel"
        case .trial:       "\(daysLeft) days left · no card, nothing to cancel"
        case .free:        "This device has already used its Pro trial."
        }
    }
    private var includedTitle: String {
        entitlements.status == .trial ? "Included during the trial" : "Included with Pro"
    }
    private var closingNote: String {
        switch entitlements.status {
        case .pro:
            "Nothing expires and there's nothing to renew. Your events and evidence stay on this device and in your own private iCloud - the developer can't read them, and with Advanced Data Protection on, neither can Apple."
        case .earlyAccess:
            "Nothing expires and there's nothing to renew. If Pro ever becomes a paid unlock, that will apply to new installs only. Your data stays yours. No account, no server, nothing sent to the developer."
        case .trial:
            "When the trial ends, your device stays protected - only the iCloud backup, the cross-device alerts and the richer capture options switch off. Nothing you've recorded is lost, and your settings are kept."
        case .free:
            "Your device is still fully protected: detection, capture, the local log and the alarm all keep working. Pro restores the iCloud backup, the cross-device alerts and the richer capture options whenever you want it."
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image("MalinoisEmblem")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 84)
                    .accessibilityHidden(true)

                VStack(spacing: 6) {
                    Text(headline)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text(subhead)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                // The honest framing: say what STOPS, not just what's included. The trial starts
                // at first launch, so everything below is already on — and a user who never
                // learns that reads the lapse as features being removed.
                section(title: includedTitle,
                        tint: Brand.blue,
                        icon: "sparkles",
                        rows: Self.proRows)

                section(title: "Free forever, for everyone",
                        tint: .green,
                        icon: "checkmark.shield",
                        rows: [
                            ("sensor.tag.radiowaves.forward", "Detection and capture", "Motion, touch and power tripwires, with photo and video evidence."),
                            ("list.bullet.rectangle", "Your PIN-locked event log", "On this device, with export."),
                            ("bell", "The alarm and every hardening feature", "Siren, brute-force lockout, Guided Access support, anti-flooding.")
                        ])

                Text(closingNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .reportedOnScreen(closingNote)

                Button(action: onDismiss) {
                    Text("Start using Malinois").frame(maxWidth: 260)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
            }
            .padding(24)
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled()
        .recordingBadge(reportedAs: Self.badgePlace)   // from the root's signal (f5r13)
    }

    private func section(title: String, tint: Color, icon: String,
                         rows: [(String, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
            MainActorForEach(rows, id: \.1) { row in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: row.0)
                        .font(.body)
                        .foregroundStyle(tint)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.1).font(.subheadline.weight(.semibold))
                        Text(row.2).font(.caption).foregroundStyle(.secondary)
                            .reportedOnScreen(row.2)   // as drawn, for a test (BACKLOG 276's f5w14)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(tint.opacity(0.10)))
    }
}

// MARK: - Guided Access prompt

/// Shown once, after the first armed session that ran without Guided Access.
struct GuidedAccessPromptView: View {
    /// The walkthrough's button, for a test that lays it out; never drawn under this name.
    static let doneAction = "Guided Access walkthrough: Got it"
    /// Where its REC badge says it is, to a test (gpt6.3-astra-f5e10); never drawn.
    static let badgePlace = "the Guided Access walkthrough"
    /// Its passcode step; "the armed session" for "the watch" (item 240; the owner, 2026-11-12: "(a), (i), 1 to 4
    /// approved").
    static let passcodeStep = "Guided Access → Passcode Settings → set a passcode. Make it **different** from your device passcode, and turn off the Face ID (or Touch ID) switch there, so someone who knows your unlock code can't end Guided Access. A forced restart still ends the armed session."

    var onDismiss: @MainActor () -> Void

    /// What the screen says a session without Guided Access risked (item 140 pins its words).
    static let sessionNotice = "That session ran **without Guided Access**. Malinois caught what happened - but anyone holding your phone could have swiped the app away or powered it off before the evidence uploaded."
    /// What Guided Access does about calls and Siri (item 140 pins its words).
    static let callsAndSiri = "Calls and Siri are restricted"
    /// The walkthrough's last paragraph: that arming requires it, and where that is switched off.
    static let requirementNote = "Malinois requires it to arm by default - the arming screen has these steps too, with a one-arm skip for testing. Turning the requirement off for good is in Settings → Security → Require Guided Access."
    /// The setup's last step, at each arm; an iPhone SE triple-clicks its Home button.
    static let armingStep = "Then whenever you arm Malinois: tap ARM first, and on the arming screen "
        + "triple-click the side (or Home) button and tap Start."

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "lock.open.trianglebadge.exclamationmark")
                    .font(.system(size: 54))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)

                Text("Malinois isn't fully protected yet")
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)

                // The specific failure, not a vague exhortation. Someone who just watched the app
                // work needs to know what it still can't stop.
                Text(.init(Self.sessionNotice))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: 12) {
                    Label("Guided Access locks the phone to Malinois", systemImage: "lock.shield")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Brand.blue)
                    bullet("It can't be swiped away or app-switched")
                    bullet("The power-off slider is blocked")
                    bullet(Self.callsAndSiri)
                    bullet("With Volume Buttons turned off in its Options, the siren can't be turned down")
                    bullet("With Side Button turned off in its Options, one press can't lock the phone and pause monitoring")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 14).fill(Brand.blue.opacity(0.10)))

                VStack(alignment: .leading, spacing: 10) {
                    Text("Set it up once - about a minute")
                        .font(.subheadline.weight(.bold))
                    step(1, "Settings → Accessibility → Guided Access → turn it on.")
                    step(2, Self.passcodeStep)
                    step(3, Self.armingStep)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.06)))

                ReportedCaption(text: Self.requirementNote)
                    .multilineTextAlignment(.center)

                Button(action: onDismiss) {
                    Text("Got it").frame(maxWidth: 260)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
                .reportedAction(Self.doneAction, onDismiss)   // a test knows the walkthrough is up (gpt6.3-astra-f5e10)
            }
            .padding(24)
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(Brand.blue)
                .frame(width: 16)
            Text(.init(text)).font(.caption)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Brand.blue.opacity(0.25)))
            Text(.init(text)).font(.caption)
        }
        .reportedOnScreen(text)
    }
}
