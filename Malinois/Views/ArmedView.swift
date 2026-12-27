//
//  ArmedView.swift
//  Malinois
//
//  The covert armed screen. Full-screen black overlay (the engine has already
//  forced brightness to 0 and disabled the idle timer). A quick TAP is logged as
//  an interaction attempt (the TouchMonitor tripwire); a press-and-HOLD reveals
//  the disarm PIN pad. Using a hold (not a hidden corner) makes disarming
//  reliable. A press logs its Touch trip when it starts, the hold's own start
//  included; the reveal itself does not flash the screen.
//
//  Disarm sequence for the owner:
//    1. Press and hold anywhere for 5 seconds. The engine raises the brightness
//       and the PIN pad appears (works even while Guided Access is still on).
//    2. Enter the MALINOIS PIN to disarm; the Home screen returns.
//    3. Then triple-click the side button and enter the Guided Access passcode
//       to end Guided Access.
//

import Combine
import SwiftUI

struct ArmedView: View {
    @EnvironmentObject private var engine: MonitoringEngine
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var camera: CameraController

    // The PIN pad follows the engine's disarm-entry flag (not local state), so the
    // engine's inactivity timeout can dismiss it and return to covert.

    /// True while a finger is down, so the touch trip is logged once per press. A `GestureState`
    /// (item 120, F6): SwiftUI resets it when the touch ends AND when iOS cancels it (the Guided
    /// Access triple-click, leaving the app). The `@State` flag before it was cleared only when a
    /// touch ended, so after a cancelled touch every later tap was ignored until a full hold.
    @GestureState private var fingerDown = false

    private let holdSeconds: Double = 5
    /// What a test finds the Touch layer's shape by: where a finger is a touch (BACKLOG 290).
    static let touchArea = "Touch tripwire's area"
    /// What a test puts a finger down on the Touch layer by, and lifts it (`onPress`; BACKLOG 290).
    static let touchPress = "Touch tripwire's press"

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if engine.disarmEntryActive {
                // Item 126: the armed time and, while a camera runs, the REC badge sit in rows of their
                // own above the pad, so at any text size neither lies over its title (both were laid
                // over the top of the pad, which scrolls at the largest sizes). The screen's own REC
                // badge below steps aside for the pad's while the pad is up. So does the full-screen
                // warning: a warning that is up while the pad is open shows in a row of its own under
                // the armed time (codex-4 on 0920241, the owner's option 1). The pad is laid out below
                // the rows, so it scrolls under none of them: in a top inset, its scroll view painted
                // into the inset (gpt6.3-astra-f5b1).
                VStack(spacing: 0) {
                    armedDurationBadge
                    padWarning
                    PINEntryView(title: "Enter PIN to disarm", onSuccess: {
                        engine.disarm()   // restores brightness + returns to Home; records the first disarm (item 107)
                    }, onCancel: {
                        engine.endDisarmEntry()   // back to covert black
                    }, onActivity: { engine.noteDisarmActivity() },
                    onFailure: { engine.noteWrongDisarmPIN() })   // a wrong PIN is on the record (item 49)
                }
                .recordingBadge(whileLive: engine.camera.isRecordingActivePublisher)
                .transition(.opacity)
            } else {
                // Full-screen black layer: a press logs a touch trip when it starts (contacts
                // that start together count once), the start of a press-and-hold too; the
                // hold reveals the disarm pad (and raises brightness so the pad is visible).
                Color.black
                    // The shape first, then past the safe areas: the other way round it stops at them, and a finger at the
                    // very top or bottom of the screen is no touch (full-5). The Calibrated card has the same order.
                    .contentShape(Rectangle())
                    .reportedFrame(Self.touchArea)
                    .ignoresSafeArea()
                    // `fingerDown` turns on at press-DOWN and off at release or cancellation, and
                    // the change below logs the touch trip and closes the attribution window.
                    .touchTripwireLayer(press: $fingerDown,
                                        hold: (holdSeconds, { withAnimation { engine.beginDisarmEntry() } }))
            }
        }
        .onPress(fingerDown, reportedAs: Self.touchPress) { down in down ? notePressDown() : notePressUp() }
        .overlay {
            // Capture flash: white screen that lights the scene for the front
            // camera, then disappears. Non-interactive so it never blocks the
            // disarm hold. Under the warning, which stands on it in black. Suppressed
            // while the PIN pad is up — during a lit clip
            // the flash persists for the whole recording, and it would otherwise
            // cover the pad with an un-enterable white screen.
            if engine.captureFlash && !engine.disarmEntryActive {
                Color.white.ignoresSafeArea().allowsHitTesting(false)
            }
        }
        .overlay {
            // Tamper warning (alert / siren modes). Non-interactive so the
            // press-and-hold to disarm still works underneath it. An escalation
            // (jamming blackout / tamper flood) shows its own aggressive warning.
            // Until the owner's first disarm it also says how to disarm (item 107).
            // While the disarm pad is up it steps aside, and shows above the pad
            // instead (`padWarning`, codex-4 on 0920241).
            if engine.alertActive && !engine.disarmEntryActive {
                AlertMessageView(
                    message: alertMessage,
                    disarmTip: DisarmTip.alertTip(hasDisarmedOnce: OnboardingState.hasDisarmedOnce),
                    lit: engine.captureFlash)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topTrailing) {
            // Recording indicator (Guideline 2.5.14): a clear, always-on-top REC badge
            // whenever any capture session is live. Deliberately NOT gated on response
            // mode, disarm state, or any setting — it cannot be disabled, and the engine
            // raises the screen brightness while it shows so the screen is never blank
            // during recording (see MonitoringEngine.brightnessLevel). While the disarm pad
            // is up, the pad shows the same badge in a row of its own above its title
            // (item 126), so this one steps aside rather than lie over the title.
            if camera.isRecordingActive && !engine.disarmEntryActive {
                RecordingIndicator()
                    .safeAreaPadding(.top, 18)
                    .padding(.trailing, 18)
                    // A tap on the badge's corner is a Touch trip like a tap anywhere else, and a hold
                    // there opens the pad (item 124: the badge used to catch them).
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: engine.alertActive)
        .animation(.easeInOut(duration: 0.2), value: camera.isRecordingActive)
        // A tactile confirmation the moment the 5-second hold registers and the pad
        // reveals — the owner feels it without needing to see the (still-black) screen.
        .sensoryFeedback(trigger: engine.disarmEntryActive) { _, revealed in revealed ? .impact(weight: .medium) : nil }
        // The status bar stays hidden while recording (owner ruling 2026-09-06, item 73): iOS
        // draws its camera and microphone indicator in the Dynamic Island or the top corner
        // whatever the app does with the bar — seen on device — so un-hiding it lit a strip of
        // clock, carrier and battery over the black screen for nothing. The REC badge and its
        // brightness floor remain the app's own indication (guideline 2.5.14).
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }

    /// Press-down, once per press (`fingerDown` turning on). Reveals nothing on its own — that's
    /// the long-press gesture's job — it only records the interaction.
    private func notePressDown() {
        // Open the owner-attribution window at press-down, BEFORE reporting the touch, so
        // the touch that starts a legitimate disarm hold is a candidate for attribution
        // rather than an un-attributed self-tamper (R-02). Confirmed by a correct PIN;
        // discarded on early release or a failed entry.
        engine.noteDisarmCandidate()
        // Any contact counts as a touch trip (F-08): report on press-DOWN, not only on a
        // sub-second release. A lingering finger, a drag, or the start of the disarm hold
        // itself is exactly the interaction a snoop makes — and it must be logged. Touch has
        // no switch (item 83, ADR 0015), so there is no setting to ask.
        engine.reportTouch()
    }

    /// Release or cancellation (`fingerDown` turning off). If the pad didn't open, this was a tap
    /// rather than a disarm, so close the attribution window and let that touch stand as evidence.
    private func notePressUp() {
        if !engine.disarmEntryActive { engine.cancelDisarmCandidate() }
    }

    /// The warning's message, as both its views show it: an escalation's own, or the owner's. Clamped at the render
    /// (R1-L4, the deviceLabel rule): bounded and never blank, whatever the stored value or decode admitted.
    private var alertMessage: String {
        AppSettings.shownAlertMessage(engine.escalation?.message ?? settings.alertMessage, cameraOn: settings.isEnabled(.camera))
    }

    /// The tamper warning while the disarm pad is open (codex-4 on 0920241, the owner's option 1, the armed time kept):
    /// the full-screen warning steps aside for the pad, so a warning that is up while the pad is open (a new trip's on a
    /// pad nobody is typing on, one the owner's typing held back once the typing stops, or one already up when the pad
    /// opened) shows here, in a row of its own under the armed time, the keys clear. Its text stops growing where the
    /// full-screen warning's does; a long message of the owner's own shrinks, then stops at four lines, and the
    /// full-screen warning shows it whole if the pad closes while it is still up.
    @ViewBuilder
    private var padWarning: some View {
        if engine.alertActive {
            let message = alertMessage
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(.red)
                Text(message)
                    .lineLimit(4)
                    .minimumScaleFactor(0.6)
                    .reportedOnScreen(message)
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.white)
            .dynamicTypeSize(...AlertMessageView.largestTextSize)
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .transition(.opacity)
        }
    }

    /// Live "Armed for H:MM:SS" shown above the disarm pad.
    @ViewBuilder
    private var armedDurationBadge: some View {
        if let since = engine.armedSince {
            MainActorTimelineView(.periodic(from: .now, by: 1)) { date in
                Text("Armed for \(date.timeIntervalSince(since).clockString)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
                    .reportedOnScreen("Armed for")
            }
            // Safe-area-relative so it clears the Dynamic Island on all models,
            // instead of a hardcoded top inset.
            .safeAreaPadding(.top, 24)
        }
    }
}

extension View {
    /// The REC badge at the top trailing corner while `live` says a camera session runs, in a row of its own above the
    /// screen, which is laid out in the room below it, so nothing on the screen is drawn under the badge at any text
    /// size or scroll position (item 120: the arming screens and the recovery PIN, F4, V3, V4; item 126: the disarm pad;
    /// gpt6.3-astra-f5b1: in a top inset, a scroll view painted into it). The covert armed screen, which has no text
    /// beneath it, overlays its own; a screen with a navigation bar has the row above its bar (`recordingRowAboveBar`).
    /// `backdrop` fills the screen behind the row, as a dark screen's own background did under the inset; nil, for a
    /// screen on the system's background: what is behind it shows there.
    /// `place`, when given, is told to a test that lays the screen out with the badge ("REC: " and the place), never
    /// drawn: a screen over another tells its own badge apart from the one beneath (gpt6.3-astra-f5e10). `live` nil: the
    /// root's signal (`recordingSignal`), for a screen with no engine of its own (BACKLOG 276's C′).
    func recordingBadge(whileLive live: AnyPublisher<Bool, Never>? = nil, reportedAs place: String? = nil,
                        backdrop: Color? = .black) -> some View {
        modifier(RecordingBadgeRow(live: live, place: place, backdrop: backdrop))
    }

    /// The REC badge of a screen with a navigation bar (BACKLOG 276's feature 5, C′; gpt6.3-astra-f5r8): in a row of its
    /// own ABOVE the screen, its bar included, while a camera session runs, the screen laid out in the room below and
    /// cut at its top edge, so the badge is never over its title, Done, Share or Restore at any text size, and the
    /// screen, its navigation and its sheets stay as they are when the badge comes and goes. Nothing else is cut: the
    /// screen runs on under the home indicator, and with the row down under the status bar, as it does without the row.
    /// `live` nil: the root's signal. `place` is told to a test ("REC: " and the place), never drawn.
    func recordingRowAboveBar(reportedAs place: String, whileLive live: AnyPublisher<Bool, Never>? = nil) -> some View {
        modifier(RecordingRowAboveBar(live: live, place: place))
    }
}

extension EnvironmentValues {
    /// The camera's live signal, set once at the app's root from the engine's camera, which production shares with Test
    /// Sensors: the REC rows of the screens that have no engine of their own read it (BACKLOG 276's C′). Nil: no row.
    @Entry var recordingSignal: AnyPublisher<Bool, Never>?
}

private struct RecordingRowAboveBar: ViewModifier {
    let live: AnyPublisher<Bool, Never>?
    let place: String
    @Environment(\.recordingSignal) private var rootSignal
    @State private var running = false

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if running {
                RecordingIndicator()
                    .padding(.trailing, 16)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity)
                    .reportedFact("REC: " + place)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(TopEdgeCut(cuts: running))
        }
        .animation(.easeInOut(duration: 0.2), value: running)
        .onReceive(live ?? rootSignal ?? Empty().eraseToAnyPublisher()) { running = $0 }
    }
}

/// What a screen under a REC row may draw: while the row is up, nothing above the screen's own top edge, so nothing is
/// drawn under the row; never a cut on its other edges, so its background, a form and a bar run on under the home
/// indicator to the window's edges as they do without the row. With the row down, nothing is cut. A shape, not a
/// modifier that comes and goes, so the screen stays the same view while the row comes and goes.
private struct TopEdgeCut: Shape {
    /// Whether the row is up, and the screen's top edge cut.
    let cuts: Bool

    func path(in rect: CGRect) -> Path {
        let reach = max(rect.width, rect.height)   // the screen's own size past each open edge, past any safe area
        let top = cuts ? rect.minY : rect.minY - reach
        return Path(CGRect(x: rect.minX - reach, y: top, width: rect.width + 2 * reach, height: rect.maxY + reach - top))
    }
}

private struct RecordingBadgeRow: ViewModifier {
    let live: AnyPublisher<Bool, Never>?
    let place: String?
    let backdrop: Color?
    @Environment(\.recordingSignal) private var rootSignal
    @State private var running = false

    func body(content: Content) -> some View {
        // The row above the screen, the screen below it: the screen stays the same view while the row comes and goes,
        // so a pad's digits and a scroll position survive the camera's changes.
        VStack(spacing: 0) {
            if running {
                Group {
                    if let place {
                        RecordingIndicator()
                            .padding(.trailing, 16)
                            .padding(.bottom, 4)
                            .reportedFact("REC: " + place)
                    } else {
                        RecordingIndicator()
                            .padding(.trailing, 16)
                            .padding(.bottom, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .transition(.opacity)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { backdrop?.ignoresSafeArea() }
        .animation(.easeInOut(duration: 0.2), value: running)
        .onReceive(live ?? rootSignal ?? Empty().eraseToAnyPublisher()) { running = $0 }
    }
}

/// The always-on-top recording badge: red dot + "REC". Shown whenever a capture session is
/// live (2.5.14). The dot pulses so it reads as "recording now", not decoration.
struct RecordingIndicator: View {
    @State private var pulsing = false

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Color.red)
                .frame(width: 11, height: 11)
                .opacity(pulsing ? 0.35 : 1.0)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulsing)
            Text("REC")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.black.opacity(0.55)))
        .overlay(Capsule().strokeBorder(Color.red.opacity(0.9), lineWidth: 1.5))
        .onAppear { pulsing = true }
        .accessibilityLabel("Recording in progress")
        .reportedOnScreen("REC")
    }
}

/// The full-screen tamper warning shown on trigger (alert / siren modes).
struct AlertMessageView: View {
    let message: String
    /// How to disarm, shown under the warning until the owner's first disarm, then `nil`
    /// (`DisarmTip.alertTip`, item 107, ADR 0044). The hold only opens the PIN pad: a running
    /// alarm stays up until a correct PIN, and a wrong one is recorded and counts toward the
    /// lockout. Still, after the first disarm the owner knows it and a later intruder is not shown it.
    var disarmTip: String?
    /// Whether it stands on the white screen that lights a photo or clip (BACKLOG 290): then in black, or it could not be read,
    /// and on white, so that the screen goes on lighting the scene.
    var lit = false

    private var ink: Color { lit ? .black : .white }

    /// What it tells a test of its colours. Never drawn.
    static func colours(lit: Bool) -> String { lit ? "Warning: black on white" : "Warning: white on black" }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 68))
                .foregroundStyle(.red)
            Text(message)
                .font(.title3.weight(.bold))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)   // a long message of the owner's own still fits a small screen
                .reportedOnScreen(message)
            if let disarmTip {
                VStack(spacing: 8) {
                    Image(systemName: "hand.tap.fill")
                        .font(.title2)
                    Text(disarmTip)
                        .font(.callout.weight(.semibold))
                        .reportedOnScreen(disarmTip)
                    Text(DisarmTip.alertTipFootnote)
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.6))
                        .reportedOnScreen(DisarmTip.alertTipFootnote)
                }
                .foregroundStyle(ink.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 14).fill(ink.opacity(0.1)))
                .padding(.top, 10)
                // Laid out before the message, which can shrink to fit: a stack offers its parts equal shares of the
                // room, and at the capped size on a short screen the box's share was a line short of 1.13's longer tip
                // though the warning had room for it, so the tip lost its last line (item 240).
                .layoutPriority(1)
            }
        }
        .padding(36)
        // The warning cannot scroll: touches must reach the armed screen beneath it (Touch, and the
        // hold that opens the pad). So its text stops growing two steps above the standard size, where
        // the message and the disarm tip fit a short screen whole with room to spare (at the larger
        // sizes they were cut off, BACKLOG 128).
        .dynamicTypeSize(...Self.largestTextSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background((lit ? Color.white : Color.black).ignoresSafeArea())
        .overlay(
            Rectangle().stroke(Color.red.opacity(0.85), lineWidth: 4).ignoresSafeArea()
        )
        .reportedFact(Self.colours(lit: lit))
    }

    /// The largest text size the warning uses, whatever the owner's setting.
    static let largestTextSize = DynamicTypeSize.xxLarge
}

// MARK: - The Touch tripwire's layer (the armed screen's, and the Calibrated card's in ArmingView)

extension View {
    /// The Touch tripwire's layer: its gestures, and the label a test finds the layer by ("Touch tripwire", drawn in
    /// Debug builds only), attached in one place, so that the label is where the gestures are (BACKLOG 253's T2).
    /// `press` is the screen's own `@GestureState`, on while a finger is down; the screen logs the Touch trip when it
    /// turns on. A function and not a `ViewModifier`: a modifier storing that state would have storage of its own, and
    /// the screen would hear no press.
    ///
    /// With `hold` (the armed screen): the label, then a press of `hold.seconds` that opens the disarm pad, enforced by
    /// SwiftUI's own gesture machinery, so that it fires only if the finger stays down that long and no release has to
    /// be seen to cancel it; its `maximumDistance` has no bound, since the default ten points cancels on the slightest
    /// drift. The press gesture runs alongside it only to see each press, and never opens the pad. Without `hold` (the
    /// Calibrated card): the press gesture, then the label.
    @ViewBuilder
    func touchTripwireLayer(press: GestureState<Bool>,
                            hold: (seconds: Double, opensThePad: @MainActor () -> Void)?) -> some View {
        if let hold {
            reportedOnScreen("Touch tripwire")
                .gesture(
                    LongPressGesture(minimumDuration: hold.seconds, maximumDistance: .greatestFiniteMagnitude)
                        .onEnded { _ in hold.opensThePad() }
                )
                .simultaneousGesture(DragGesture(minimumDistance: 0).updating(press) { _, down, _ in down = true })
        } else {
            gesture(DragGesture(minimumDistance: 0).updating(press) { _, down, _ in down = true })
                .reportedOnScreen("Touch tripwire")
        }
    }
}
