//
//  OnboardingViews.swift
//  Malinois
//
//  The one-time screens, each at a moment when the owner is actually receptive. Among them `GuidedAccessPromptView`, after the first
//  completed armed session: Guided Access is the difference between "logs a tamper" and "can't simply be swiped away", and the arming
//  screen's coaching is easy to skim past while impatient to arm. After a real session the owner has context for why it matters.
//
//  Each is shown once and never again; the flags live in `OnboardingState`.
//

import SwiftUI

/// One-time onboarding flags. Kept together so the "seen" keys can't drift apart from the
/// screens that consume them, and so tests/reset paths have a single place to look.
enum OnboardingState {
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

    static var hasSeenGuidedAccessPrompt: Bool {
        get { UserDefaults.standard.bool(forKey: guidedAccessKey) }
        set { UserDefaults.standard.set(newValue, forKey: guidedAccessKey) }
    }

    /// The owner tapped Hide on Home's "Allow notifications" line;
    /// the ask stays reachable under Settings → iCloud.
    static var notificationAskHidden: Bool {
        get { UserDefaults.standard.bool(forKey: notificationAskHiddenKey) }
        set { UserDefaults.standard.set(newValue, forKey: notificationAskHiddenKey) }
    }

    /// Whether a watch has ever gone live on this install: an earlier version's owner is told apart from a new one by it. Set when the first
    /// watch reaches covert. Cleared with the app (a reinstall is a fresh first arm).
    static var hasArmedOnce: Bool {
        get { UserDefaults.standard.bool(forKey: armedOnceKey) }
        set { UserDefaults.standard.set(newValue, forKey: armedOnceKey) }
    }

    /// Whether the owner has disarmed from the black screen with the PIN on this install.
    /// Until then the tamper warning shows how to disarm (`DisarmTip`). Set by a correct PIN
    /// on the armed screen's pad; cleared with the app, so a reinstall shows the tip again.
    static var hasDisarmedOnce: Bool {
        get { UserDefaults.standard.bool(forKey: disarmedOnceKey) }
        set { UserDefaults.standard.set(newValue, forKey: disarmedOnceKey) }
    }

    /// Whether the owner has acknowledged the first-arm screen's part on disarming. Cleared with the app,
    /// so a reinstall shows it again; seeded at launch, so an install that armed before 1.8 never sees it.
    static var acknowledgedDisarmBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: disarmBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: disarmBriefingKey) }
    }

    /// The same for its part on ending Guided Access, due at the first arm under Guided Access.
    static var acknowledgedGuidedAccessBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: guidedAccessBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: guidedAccessBriefingKey) }
    }

    /// The same for its part on turning Voice Control off, due at every arm the owner starts until
    /// acknowledged, with or without Guided Access. Never seeded (`seedFirstArmBriefing` leaves it alone), so every
    /// install sees it once, updated ones included (ADR 0050, amended for 1.8.1).
    static var acknowledgedVoiceControlBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: voiceControlBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: voiceControlBriefingKey) }
    }

    /// The same for its part on turning Guided Access's Side Button off, due at every arm the owner
    /// starts with Guided Access on, until acknowledged. Never seeded, so every install sees it once (ADR 0072).
    static var acknowledgedSideButtonBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: sideButtonBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: sideButtonBriefingKey) }
    }

    /// The same for its part on emergency calls, due at every arm the owner starts with Guided Access on, until
    /// acknowledged. Never seeded, so every install sees it once.
    static var acknowledgedEmergencyCallsBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: emergencyCallsBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: emergencyCallsBriefingKey) }
    }

    /// Writes three acknowledgments' starting values once, at launch, before anything can arm (new
    /// installs only: `FirstArmBriefing.initialAcknowledged`). Stored values are kept.
    static func seedFirstArmBriefing() {
        let defaults = UserDefaults.standard
        for key in [disarmBriefingKey, guidedAccessBriefingKey, noDeleteBriefingKey] {   // New installs only
            defaults.set(FirstArmBriefing.initialAcknowledged(stored: defaults.object(forKey: key) as? Bool,
                                                              hasArmedOnce: hasArmedOnce), forKey: key)
        }
    }

    /// The same for the "No one can delete an entry" part, seeded with the disarm part's rule, so
    /// only a new install sees it.
    static var acknowledgedNoDeleteBriefing: Bool {
        get { UserDefaults.standard.bool(forKey: noDeleteBriefingKey) }
        set { UserDefaults.standard.set(newValue, forKey: noDeleteBriefingKey) }
    }

    /// Whether an armed session has gone live under Guided Access on this install: after it, the arming
    /// screen folds its setup steps into one line. Cleared with the app.
    static var hasArmedUnderGuidedAccess: Bool {
        get { UserDefaults.standard.bool(forKey: armedUnderGuidedAccessKey) }
        set { UserDefaults.standard.set(newValue, forKey: armedUnderGuidedAccessKey) }
    }

    /// Home's card after the first disarm was dismissed: seeded at launch, so an install that armed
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

// MARK: - Welcome

/// The first screen of an install with no PIN, and what a launch shows.
/// Its words are the App Store description's first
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

/// Home's card after the owner's first disarm: it leads to the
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

/// The welcome screen: what Malinois does, whose device it is for, and two ways on.
struct WelcomeView: View {
    /// Where Welcome's REC row is, for a test.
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
                // Each button reports its action, for a test to press: the same closure the button runs.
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
        // After "See it work" with Vision on, the camera may still be stopping: its own row, from the root's signal.
        .recordingBadge(reportedAs: Self.badgePlace)
    }
}

// MARK: - Verification in the first run (ADR 0113)

/// The one-time step at the end of PIN setup and of PIN recovery that offers Verify iCloud access (ADR 0113): nothing is
/// saved for it, so it shows at that moment or not at all.
enum FirstRunVerification {
    static let title = "Back up to iCloud and alert your other devices"
    /// With what the other devices need for the alerts: on an iPhone or iPad, a PIN and iCloud access verified there, as
    /// only then does Malinois ask it for notifications.
    static let text = "Malinois uploads evidence to your private iCloud and alerts your other Apple devices "
        + "through iCloud only after you verify iCloud access on this iPhone. Malinois won't upload anything recorded "
        + "before you verify. For the alerts on your other devices: on an iPhone or iPad, install Malinois, set a PIN, "
        + "verify iCloud access there too and allow notifications; on an Apple Watch, open it once."
    static let verifyButton = "Verify iCloud access"
    static let notNowButton = "Not now"
    static let underTheButton = "Uses Face ID, Touch ID, or your device passcode."
    static let noAccountLine = "iCloud isn't available on this iPhone right now. When it is, verify in Settings → iCloud."

    /// Pure (unit-tested): whether the step shows, at the end of PIN setup or recovery: with iCloud backup on, when the
    /// enrollment file reads with no
    /// account ever granted, not under Guided Access, where iOS holds the device check, and only while the engine is
    /// disarmed, so it never covers a countdown or an armed session.
    static func stepWanted(backupOn: Bool, noAccountEverGranted: Bool, guidedAccess: Bool, disarmed: Bool) -> Bool {
        backupOn && noAccountEverGranted && !guidedAccess && disarmed
    }

    /// What follows a PIN recovery: the step, when wanted, unless the recovery goes on to Set a PIN, whose end offers it.
    static func afterRecovery(goesOnToPINSetup: Bool, stepWanted: Bool) -> Bool {
        stepWanted && !goesOnToPINSetup
    }
}

/// The step's screen (ADR 0113): why to verify, Verify iCloud access and Not now. The verification is the engine's, as
/// Settings' button runs it; the screen closes once it is verified or the owner chooses Not now.
struct FirstRunVerificationView: View {
    /// Where the first run's Verify step has its REC row, for a test.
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
        .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher, reportedAs: Self.badgePlace)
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

// MARK: - Guided Access prompt

/// Shown once, after the first armed session that ran without Guided Access.
struct GuidedAccessPromptView: View {
    /// The walkthrough's button, for a test that lays it out; never drawn under this name.
    static let doneAction = "Guided Access walkthrough: Got it"
    /// Where its REC badge says it is, to a test; never drawn.
    static let badgePlace = "the Guided Access walkthrough"
    /// Its passcode step; "the armed session" for "the watch".
    static let passcodeStep = "Guided Access → Passcode Settings → set a passcode. Make it **different** from your device passcode, and turn off the Face ID (or Touch ID) switch there, so someone who knows your unlock code can't end Guided Access. A forced restart still ends the armed session."

    var onDismiss: @MainActor () -> Void

    /// What the screen says a session without Guided Access risked (a test pins its words).
    static let sessionNotice = "Monitoring began **without Guided Access**. Anyone holding your phone could have swiped Malinois away or switched the phone off, and monitoring would have stopped."
    /// What Guided Access does about calls and Siri (a test pins its words).
    static let callsAndSiri = "Calls and Siri are restricted"
    /// What two of its settings do for an armed session, by the name that this iOS gives the button they are behind.
    static func volumeButtonsOff(onIOS major: Int = EndingGuidedAccess.thisIOS) -> String {
        "With Volume Buttons turned off in its \(EndingGuidedAccess.settingsButton(onIOS: major)), the siren can't be turned down"
    }
    static func sideButtonOff(onIOS major: Int = EndingGuidedAccess.thisIOS) -> String {
        "With Side Button turned off in its \(EndingGuidedAccess.settingsButton(onIOS: major)), one press can't lock the phone and pause monitoring"
    }
    /// The walkthrough's last paragraph: that arming requires it, and where that is switched off.
    static let requirementNote = "Malinois requires it to arm by default - the arming screen has these steps too, with a one-arm skip for testing. Turning the requirement off for good is in Settings → Security → Require Guided Access."
    /// The setup's last step, at each arm; an iPhone SE triple-clicks its Home button.
    static let armingStep = "Then whenever you arm Malinois: tap ARM first, and on the arming screen "
        + "triple-click the side (or Home) button, and tap Start if it shows."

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
                    bullet(Self.volumeButtonsOff())
                    bullet(Self.sideButtonOff())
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
                .reportedAction(Self.doneAction, onDismiss)   // a test knows the walkthrough is up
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
