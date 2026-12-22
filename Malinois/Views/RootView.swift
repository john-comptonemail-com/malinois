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
    @EnvironmentObject private var entitlements: ProEntitlements
    @Environment(\.scenePhase) private var scenePhase
    @State private var needsPINSetup = KeychainService.pinPresence == .absent
    // Retained PINs must be verified after a reinstall; missing credentials with known
    // evidence need device-owner recovery. Storage errors must never mean open setup.
    @State private var recovery: KeychainService.RecoveryKind? = KeychainService.pendingRecovery
    @State private var pinStateUnresolved = KeychainService.pinPresence == .sealedByLock

    /// One-time trial explainer, shown between setup and Home — and only when there is a trial
    /// to explain. The trial starts at first launch, so without it the first experience silently
    /// *is* Pro and the eventual lapse reads as features being taken away. During Early-Access
    /// (BACKLOG 66) and for a purchase nothing expires, so setup goes straight to Home: as little
    /// friction as possible before the first arm (owner, 2026-09-04). Only for genuine first-time
    /// setup — a returning owner coming through PIN recovery has seen it, and the flag survives
    /// in UserDefaults.
    @State private var showTrialWelcome = false

    /// The one-time step offering Verify iCloud access, at the end of PIN setup and of PIN recovery (ADR 0113), and the
    /// trial welcome that follows it there.
    @State private var showVerificationStep = false
    @State private var trialWelcomeAfterStep = false

    /// One-time Guided Access nudge, evaluated when a session ends (see `maybePromptGuidedAccess`).
    @State private var showGuidedAccessPrompt = false

    /// The welcome screen's "Set a PIN" was tapped, and its "See it work" (Test sensors before any PIN) is open
    /// (item 240; `Welcome.launchScreen`).
    @State private var pinSetupChosen = false
    @State private var showWelcomeTest = false

    var body: some View {
        Group {
            switch Welcome.launchScreen(pinUnresolved: pinStateUnresolved, disarmed: engine.state == .disarmed,
                                        recovery: recovery != nil, needsPINSetup: needsPINSetup,
                                        pinSetupChosen: pinSetupChosen) {
            case .pinStorageUnavailable:
                VStack(spacing: 20) {
                    Text("PIN storage unavailable").font(.headline)
                    Text("Unlock this device, then retry. Your PIN and evidence have not been reset.")
                        .multilineTextAlignment(.center)
                    Button("Retry", action: refreshPINStateIfUnresolved)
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
                    let next = FirstRunVerification.afterPINSetup(
                        stepWanted: engine.firstRunVerificationWanted,
                        trialWelcomeDue: !OnboardingState.hasSeenTrialWelcome && entitlements.status == .trial)
                    showVerificationStep = next.step
                    trialWelcomeAfterStep = next.step && next.trialWelcome
                    showTrialWelcome = !next.step && next.trialWelcome
                }
                // Its own row here, as Change PIN has its own around the same view (C′).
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
        // "See it work" (item 240): Test sensors before any PIN exists, from the welcome screen only. Nothing is
        // recorded, and with no PIN there is nothing to hide; once a PIN exists Home's button asks for it, as before.
        .sheet(isPresented: $showWelcomeTest) { DryRunView() }
        .animation(.easeInOut, value: engine.state)
        // Don't leave the whole system dimmed if the app is backgrounded while
        // armed; re-apply the covert/alert brightness when it returns.
        .onChange(of: scenePhase) { _, phase in
            engine.handleScenePhase(phase == .active)
            if phase == .active { refreshPINStateIfUnresolved() }
            // `.background` specifically, not `.inactive`: the latter fires for Control Centre,
            // the notification shade and call banners, none of which stop monitoring.
            if phase == .background { engine.handleEnteredBackground() }
        }
        // The sealed case's other exit: protected data becoming available on a background-
        // launched process, before any foreground activation delivers a scene-phase change.
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            refreshPINStateIfUnresolved()
        }
        // Fires when a watch ends: `lastArmedDuration` is set only by `disarm()`, and only for a
        // session that actually went live — so cancelling the arming flow never triggers this.
        .onChange(of: engine.lastArmedDuration) { _, duration in
            guard duration != nil else { return }
            maybePromptGuidedAccess()
        }
        .onAppear { noteLaunchQuestionIfAnswered() }
        .fullScreenCover(isPresented: $showVerificationStep, onDismiss: {
            if trialWelcomeAfterStep { trialWelcomeAfterStep = false; showTrialWelcome = true }
        }, content: {
            FirstRunVerificationView { showVerificationStep = false }
        })
        .fullScreenCover(isPresented: $showTrialWelcome) {
            TrialWelcomeView { OnboardingState.hasSeenTrialWelcome = true; showTrialWelcome = false }
        }
        .fullScreenCover(isPresented: $showGuidedAccessPrompt) {
            GuidedAccessPromptView {
                OnboardingState.hasSeenGuidedAccessPrompt = true
                showGuidedAccessPrompt = false
            }
            // It comes at a disarm, over Home, while the camera may still be stopping: its own badge
            // (gpt6.3-astra-f5e2).
            .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher,
                            reportedAs: GuidedAccessPromptView.badgePlace)
        }
        // The camera's live signal for the REC rows of the screens with no engine of their own: Welcome, the trial
        // welcome and the support screen, wherever they open (BACKLOG 276's C′).
        .environment(\.recordingSignal, engine.camera.isRecordingActivePublisher)
    }

    /// Offer the Guided Access walkthrough once, after the owner has actually watched a session
    /// run. The arming screen already coaches this, but it's easy to skim past while impatient to
    /// arm; afterwards there's context for why it matters. Skipped entirely when Guided Access is
    /// already on — telling an owner who set it up that they're unprotected is how a security
    /// prompt gets trained into reflexive dismissal.
    private func maybePromptGuidedAccess() {
        guard OnboardingState.shouldPromptForGuidedAccess(
                completedASession: true,
                guidedAccessOn: engine.guidedAccessEnabled,
                alreadySeen: OnboardingState.hasSeenGuidedAccessPrompt) else { return }
        showGuidedAccessPrompt = true
    }

    /// Re-runs the launch-time setup/recovery judgment once the Keychain can actually
    /// answer — the deferred half of the sealed-read rule (see the @State declarations).
    /// Still sealed → keep deferring; the flag stays set for the next signal.
    private func refreshPINStateIfUnresolved() {
        guard pinStateUnresolved else { return }
        let presence = KeychainService.pinPresence
        guard presence != .sealedByLock else { return }
        pinStateUnresolved = false
        recovery = KeychainService.pendingRecovery
        needsPINSetup = presence == .absent
        noteLaunchQuestionIfAnswered()
    }

    /// The launch's question whether an earlier install's evidence is there has had its answer once the PIN decision has
    /// read the folder and no recovery is due: the evidence signer may then remove a link in its file's place (ADR 0113).
    private func noteLaunchQuestionIfAnswered() {
        guard !pinStateUnresolved, recovery == nil else { return }
        EvidenceSignatureFile.noteLaunchQuestionAnswered()
    }

    /// Local recovery completed with either the existing PIN or a successfully written
    /// replacement after device authentication. This does not authorize cloud enrollment.
    private func finishRecovery() {
        // Finished whatever the Keychain answers next: a reinstall owes a record in the new log (item 148's 5).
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
