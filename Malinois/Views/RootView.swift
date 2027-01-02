//
//  RootView.swift
//  Malinois
//
//  Routes between first-launch PIN setup, the disarmed home, the arming flow,
//  and the covert armed (black) screen based on engine state.
//

import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var settings: AppSettings
    // Whether the PIN can be read at all, asked before the two questions that rest on it: with the phone unlocked between them, the other order
    // took the lock's answers for a PIN that is there, and Home came up.
    @State private var pinStateUnresolved = KeychainService.pinPresence == .sealedByLock
    @State private var needsPINSetup = KeychainService.pinPresence == .absent
    // Retained PINs must be verified after a reinstall; missing credentials with known
    // evidence need device-owner recovery. Storage errors must never mean open setup.
    @State private var recovery: KeychainService.RecoveryKind? = KeychainService.pendingRecovery

    /// The one-time step offering Verify iCloud access, at the end of PIN setup and of PIN recovery (ADR 0113).
    @State private var showVerificationStep = false

    /// The welcome screen's "Set a PIN" was tapped, and its "See it work" (Test sensors before any PIN) is open
    /// (`Welcome.launchScreen`).
    @State private var pinSetupChosen = false
    @State private var showWelcomeTest = false

    /// What the button on the screen "PIN storage unavailable" reports to a test.
    static let retry = "Retry the PIN's storage"

    var body: some View {
        Group {
            switch Welcome.launchScreen(pinUnresolved: pinStateUnresolved, disarmed: !engine.isUnderWay,
                                        recovery: recovery != nil, needsPINSetup: needsPINSetup,
                                        pinSetupChosen: pinSetupChosen) {
            case .pinStorageUnavailable:
                VStack(spacing: 20) {
                    Text("PIN storage unavailable").font(.headline)
                    Text("Unlock this device, then retry. Your PIN and evidence have not been reset.")
                        .multilineTextAlignment(.center)
                    Button("Retry", action: refreshPINStateIfUnresolved)
                        .reportedTap(Self.retry)
                }.padding(32)
            case .recovery:
                if let recovery {
                    PINContinuityView(kind: recovery, onWrongPIN: { engine.noteWrongPIN(on: .resume) },
                                      onDone: { finishRecovery() })
                        .onAppear { engine.noteRecoveryShown() }   // the reinstall record's question, asked now (ADR 0109)
                }
            case .welcome:
                WelcomeView(onSeeItWork: { showWelcomeTest = true }, onSetAPIN: { pinSetupChosen = true })
            case .pinSetup:
                PINSetupView {
                    needsPINSetup = false
                    showVerificationStep = engine.firstRunVerificationWanted
                }
                // Its own row here, as Change PIN has its own around the same view.
                .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher, reportedAs: PINSetupView.badgePlace)
            case .app:
                switch engine.state {
                case .disarmed:
                    HomeView()
                case .guidedAccessCheck, .arming, .calibrating:
                    ArmingView()
                case .armed, .triggered:
                    ArmedView()
                }
            }
        }
        // "See it work": Test sensors before any PIN exists, from the welcome screen only. Nothing is
        // recorded, and with no PIN there is nothing to hide; once a PIN exists Home's button asks for it, as before.
        .sheet(isPresented: $showWelcomeTest) { DryRunView() }
        .animation(.easeInOut, value: engine.state)
        // Don't leave the whole system dimmed if the app is backgrounded while
        // armed; re-apply the covert/alert brightness when it returns.
        // By iOS's own notices to the app: the scene's phase can lose a change while the app is busy (ADR 0149).
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in engine.handleScenePhase(false) }
        // This one specifically: the one before comes for Control Centre, the notification shade and call banners too, none of
        // which stop monitoring.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            engine.handleScenePhase(false)
            engine.handleEnteredBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            engine.handleScenePhase(true)
            refreshPINStateIfUnresolved()
        }
        // The sealed case's other exit: protected data becoming available on a background-
        // launched process, before any foreground activation delivers a scene-phase change.
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            refreshPINStateIfUnresolved()
        }
        // iOS can have the settings a moment late, and the mark that a PIN was set up is one of them (ADR 0141): the resume screen was for want of it, and
        // goes with it.
        .onChange(of: settings.awaitingUnlock) { _, waits in
            guard !waits, recovery != nil else { return }
            recovery = KeychainService.pendingRecovery
            noteLaunchQuestionIfAnswered()
        }
        .onAppear { noteLaunchQuestionIfAnswered() }
        .fullScreenCover(isPresented: $showVerificationStep) {
            FirstRunVerificationView { showVerificationStep = false }
        }
        // The one-time walkthrough, raised by the disarm (`MonitoringEngine.noteDisarmForWalkthrough`).
        .fullScreenCover(isPresented: $engine.guidedAccessWalkthroughDue) {
            GuidedAccessPromptView {
                OnboardingState.hasSeenGuidedAccessPrompt = true
                engine.guidedAccessWalkthroughDue = false
            }
            // It comes at a disarm, over Home, while the camera may still be stopping: its own badge.
            .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher,
                            reportedAs: GuidedAccessPromptView.badgePlace)
        }
        // The camera's live signal for the REC row of a screen with no engine of its own: Welcome.
        .environment(\.recordingSignal, engine.camera.isRecordingActivePublisher)
    }

    /// Re-runs the launch-time setup/recovery judgment once the Keychain can actually
    /// answer — the deferred half of the sealed-read rule (see the @State declarations).
    /// Still sealed → keep deferring; the flag stays set for the next signal.
    ///
    /// An automatic re-arm that is owed waits for the same answer, and no screen says that it does. So it is asked for again each time, also
    /// where no screen waited, and begins only under its own conditions (`tryTheOwedReArm`).
    private func refreshPINStateIfUnresolved() {
        defer { engine.tryTheOwedReArm() }
        guard pinStateUnresolved else { return }
        let presence = KeychainService.pinPresence
        guard presence != .sealedByLock else { return }
        pinStateUnresolved = false
        recovery = KeychainService.pendingRecovery
        needsPINSetup = presence == .absent
        noteLaunchQuestionIfAnswered()
    }

    /// The launch's question whether an earlier install's evidence is there has had its answer once the PIN decision has
    /// read the folder and no recovery is due: the evidence signer may then free its file's place of what is no plain file (ADR 0113).
    private func noteLaunchQuestionIfAnswered() {
        guard !pinStateUnresolved, recovery == nil else { return }
        EvidenceSignatureFile.noteLaunchQuestionAnswered()
    }

    /// Local recovery completed with either the existing PIN or a successfully written
    /// replacement after device authentication. This does not authorize cloud enrollment.
    private func finishRecovery() {
        // Finished whatever the Keychain answers next: a reinstall owes a record in the new log.
        engine.noteRecoveryFinished(recovery)
        let presence = KeychainService.pinPresence
        guard presence != .sealedByLock else { pinStateUnresolved = true; return }
        recovery = KeychainService.pendingRecovery
        needsPINSetup = presence == .absent
        noteLaunchQuestionIfAnswered()
        showVerificationStep = FirstRunVerification.afterRecovery(goesOnToPINSetup: needsPINSetup,
                                                                  stepWanted: engine.firstRunVerificationWanted)
    }
}
