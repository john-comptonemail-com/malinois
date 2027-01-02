//
//  PINViews.swift
//  Malinois
//
//  Reusable PIN pad plus the first-launch setup flow and a modal entry sheet
//  used to gate disarming and viewing the event log.
//

import SwiftUI
import Combine
import LocalAuthentication
import UIKit

// MARK: - PIN pad

struct PINPad: View {
    @Binding var digits: String
    let maxLength: Int
    /// When true, show a dot only per *typed* digit (no empty placeholders revealing the
    /// count) and, without `autoSubmitLength`, submit via an explicit ✓ (so the pad doesn't give the
    /// PIN's length away; one that submits by itself does, ADR 0041). Used for the disarm/gate pad;
    /// setup leaves it off.
    var conceal: Bool = false
    /// When true, randomize the digit positions so an observer can't read the PIN from
    /// finger positions (shoulder-surf / smudge / thermal). ✓ and ⌫ stay put — only the
    /// digits carry information, and you never want the owner hunting for backspace/submit.
    var scramble: Bool = false
    /// Called on every keypress — lets the disarm flow reset its inactivity timeout.
    var onActivity: (() -> Void)?
    var onComplete: (() -> Void)?
    /// The PIN's confirmed length. When set, the pad submits itself once that many
    /// digits are typed, like the iPhone's passcode, and shows no ✓; the entry is checked exactly
    /// as an explicit submit is, so a wrong one counts toward the lockout. Nil keeps the ✓.
    var autoSubmitLength: Int?

    /// Pure (unit-tested): whether the entry submits itself after this keypress.
    nonisolated static func submitsAutomatically(count: Int, maxLength: Int, conceal: Bool,
                                                 autoSubmitLength: Int?) -> Bool {
        if let autoSubmitLength { return count == autoSubmitLength }
        return !conceal && count == maxLength
    }

    /// Pure (unit-tested): whether the pad shows the explicit submit key.
    nonisolated static func showsSubmitKey(conceal: Bool, autoSubmitLength: Int?) -> Bool {
        conceal && autoSubmitLength == nil
    }

    private static let minLength = 4
    private static let naturalOrder = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    /// The digit layout, fixed for the life of this pad presentation. Shuffled once at
    /// construction when `scramble` is on — via `State(initialValue:)`, which SwiftUI honors
    /// only on first appearance — so there's no first-frame flash of the natural order and
    /// the layout stays stable across keystrokes (re-scrambling per keystroke would be
    /// hostile even to the owner). A fresh presentation is a fresh view identity → a fresh shuffle.
    @State private var digitOrder: [String]

    init(digits: Binding<String>, maxLength: Int, conceal: Bool = false, scramble: Bool = false,
         autoSubmitLength: Int? = nil,
         onActivity: (() -> Void)? = nil, onComplete: (() -> Void)? = nil) {
        self.autoSubmitLength = autoSubmitLength
        self._digits = digits
        self.maxLength = maxLength
        self.conceal = conceal
        self.scramble = scramble
        self.onActivity = onActivity
        self.onComplete = onComplete
        _digitOrder = State(initialValue: scramble ? Self.naturalOrder.shuffled() : Self.naturalOrder)
    }

    private var keys: [[String]] {
        [Array(digitOrder[0...2]),
         Array(digitOrder[3...5]),
         Array(digitOrder[6...8]),
         [Self.showsSubmitKey(conceal: conceal, autoSubmitLength: autoSubmitLength) ? "✓" : "",
          digitOrder[9], "⌫"]]
    }
    private var canSubmit: Bool { digits.count >= Self.minLength }
    /// The most dots the pad shows: no pad takes more digits (setup's 4 or 6, the entry pad's 6), and `tap` stops at
    /// `maxLength`.
    nonisolated static let maxDots = 6

    // The dots and the keys are laid out without loops. While an animation runs, SwiftUI may build a loop's
    // rows on its background render thread, where Swift 6 stops the app at the first line of a row builder written
    // here: the crash of 1.12 (87) on an iPhone 16, as a first PIN went on to "Confirm your PIN". The pad never
    // changes shape, so it needs none: six places for dots, and four rows of three keys.
    var body: some View {
        VStack(spacing: 24) {
            // Dots — placeholders reveal the length, so when concealing show only what's
            // been typed. Reserve a little height so the pad doesn't jump as dots appear.
            HStack(spacing: 16) {
                dot(0); dot(1); dot(2); dot(3); dot(4); dot(5)
            }
            .frame(height: 16)

            VStack(spacing: 12) {
                keyRow(0)
                keyRow(1)
                keyRow(2)
                keyRow(3)
            }
        }
        // A light tap on every keypress so the PIN can be entered without looking
        // at the (often dim) screen. Fires on append and delete.
        .sensoryFeedback(.impact(flexibility: .soft), trigger: digits)
    }

    /// The `index`th place for a dot: when concealing, a dot for a typed digit and nothing past them; otherwise a
    /// ring for each of `maxLength` digits, filled once typed.
    @ViewBuilder
    private func dot(_ index: Int) -> some View {
        if conceal {
            if index < digits.count {
                Circle().fill(Color.accentColor).frame(width: 16, height: 16)
            }
        } else if index < maxLength {
            Circle()
                .strokeBorder(Color.primary.opacity(0.4), lineWidth: 1.5)
                .background(Circle().fill(index < digits.count ? Color.accentColor : .clear))
                .frame(width: 16, height: 16)
        }
    }

    /// The `row`th row of three keys.
    private func keyRow(_ row: Int) -> some View {
        let three = keys[row]
        return HStack(spacing: 24) {
            keyButton(three[0])
            keyButton(three[1])
            keyButton(three[2])
        }
    }

    @ViewBuilder
    private func keyButton(_ key: String) -> some View {
        if key.isEmpty {
            Color.clear.frame(width: 72, height: 72)
        } else {
            let isSubmit = key == "✓"
            Button {
                tap(key)
            } label: {
                Text(key)
                    .font(.title.weight(.regular))
                    .frame(width: 72, height: 72)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                    .foregroundStyle(isSubmit && !canSubmit ? Color.secondary : .primary)
            }
            .buttonStyle(PINKeyStyle())   // unlit while the screen is recorded or mirrored
            .disabled(isSubmit && !canSubmit)
            // For a test that lays out a screen with a pad on it, to type on the pad itself.
            .reportedActionAsDrawn("PIN key " + key) { tap(key) }
        }
    }

    private func tap(_ key: String) {
        onActivity?()
        if key == "⌫" {
            if !digits.isEmpty { digits.removeLast() }
            return
        }
        if key == "✓" {
            if canSubmit { onComplete?() }
            return
        }
        guard digits.count < maxLength else { return }
        digits.append(key)
        // Setup advances at its fixed length; the entry pad at the confirmed length, or via ✓
        // without one.
        if Self.submitsAutomatically(count: digits.count, maxLength: maxLength, conceal: conceal,
                                     autoSubmitLength: autoSubmitLength) { onComplete?() }
    }
}

// MARK: - A recorded or mirrored screen

/// What a PIN screen says while the screen is recorded or mirrored.
enum ScreenCapture {
    /// The line above every PIN pad and atop the arming screen while the screen is recorded or
    /// mirrored.
    static let line = "Screen recording or mirroring is on. The PIN keys won't light up while it is."

    /// What a key of a PIN pad tells a test of its face: whether it lights up under a finger. Never drawn.
    static func keyReport(lightsUp: Bool) -> String { lightsUp ? "PIN key's face: lights up" : "PIN key's face: stays unlit" }
}

/// The line above every PIN pad and atop the arming screen while iOS reports the screen recorded, mirrored or
/// captured over a cable; nothing otherwise. In orange with an icon, as the arming screen's
/// notices are.
struct ScreenCaptureLine: View {
    /// iOS's answer, which can change while the line's screen is up.
    @Environment(\.isSceneCaptured) private var screenCaptured

    var body: some View {
        if screenCaptured {
            Label(ScreenCapture.line, systemImage: "record.circle")
                .font(.footnote)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)   // never cut short on a small screen
                .reportedOnScreen(ScreenCapture.line)
        }
    }
}

/// A PIN key's face, from the press iOS reports: dimmed while pressed, the feedback a finger has, except while the
/// screen is recorded or mirrored, when a pressed key draws as one not pressed, so a capture shows only the dots
/// filling.
struct PINKeyFace<Label: View>: View {
    let label: Label
    let pressed: Bool
    @Environment(\.isSceneCaptured) private var captured

    var body: some View {
        label.opacity(pressed && !captured ? 0.3 : 1)
            .reportedFact(ScreenCapture.keyReport(lightsUp: !captured))
    }
}

/// The PIN keys' button style: `PINKeyFace`, in place of `.plain`, which dims a pressed key whatever the screen's
/// capture.
struct PINKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PINKeyFace(label: configuration.label, pressed: configuration.isPressed)
    }
}

// MARK: - First-launch setup

struct PINSetupView: View {
    /// Where the first PIN's setup has its REC row, for a test: RootView's, as Change PIN has its own.
    static let badgePlace = "PIN setup"

    /// Recovery supplies a guarded save; ordinary first setup and PIN-authorized changes
    /// retain the existing service path. A failed write never completes the view. Main-actor typed,
    /// as `setPIN` is: a save runs where the lockout's state lives.
    var savePIN: @MainActor (String) -> Bool = KeychainService.setPIN
    var onDone: () -> Void

    @State private var stage: Stage = .create
    @State private var first = ""
    @State private var confirm = ""
    @State private var error: String?
    /// The red line whose row stays after the next digit takes the line off, blank, until the new first entry moves on
    /// to the confirmation: the keys do not move under the retry.
    @State private var reservedErrorRow: String?
    @State private var length = PINSetupView.defaultLength
    @State private var easyToGuess = false

    /// New PINs are 4 digits by default, with 6 available; the pad
    /// advances by itself at the chosen length. An existing 5-digit PIN keeps working until changed.
    nonisolated static let defaultLength = 4
    nonisolated static let allowedLengths = [4, 6]
    enum Stage { case create, confirm }
    /// The red line after a confirmation that does not match the first entry, on screen back at the first entry until
    /// its next digit is typed.
    nonisolated static let mismatchLine = "PINs didn't match. Try again."
    /// The red line after a save that fails, on screen as `mismatchLine` is.
    nonisolated static let saveFailedLine = "Couldn't save PIN."

    /// What forgetting the PIN costs: "Forgot PIN?" shows only after Malinois is deleted and installed again.
    nonisolated static let forgettingCost = "If you forget it, the only way to set a new one is to delete and reinstall "
        + "Malinois, which deletes the evidence on this iPhone."

    /// What the PIN is for, a code to avoid sharing, and what forgetting it costs.
    private var advice: String {
        "\(length) digits. Required to disarm Malinois and to view captured evidence. Use a code different from your iPhone passcode and your Guided Access passcode. " + Self.forgettingCost
    }

    var body: some View {
        VStack(spacing: 28) {
            Image("MalinoisEmblem")
                .resizable()
                .scaledToFit()
                .frame(height: 92)
                .accessibilityLabel("Malinois")
            Text(stage == .create ? "Create a PIN" : "Confirm your PIN")
                .font(.title2.weight(.semibold))
            // 4 digits by default with 6 one tap away; the easy-to-guess warning below
            // replaced a "6 recommended" nudge, since people's 6-digit choices are
            // barely harder to guess; the lockout remains the real defense (SECURITY.md).
            // A code shared with the iPhone or Guided
            // Access falls with it, to one glance over the owner's shoulder.
            Text(advice)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .reportedOnScreen(advice)

            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
                    .reportedOnScreen(error)
            } else if let reservedErrorRow {
                // The red line's row, blank, as tall as the line was: the keys stay where they were.
                Text(reservedErrorRow).font(.footnote).hidden().accessibilityHidden(true)
            }

            // While the screen is recorded or mirrored: the line above setup's pad.
            ScreenCaptureLine()

            PINPad(digits: stage == .create ? $first : $confirm,
                   maxLength: length, onComplete: advance)

            if stage == .create {
                Button(length == 4 ? "Use 6 digits" : "Use 4 digits") {
                    length = length == 4 ? 6 : 4
                    first = ""
                }
                .font(.footnote)
            }
        }
        .padding()
        // Scrolls when taller than the screen (the iPhone Duo's outer display, an iPhone SE,
        // large text) instead of cutting the explanation short; laid out as before where it fits.
        .scrollingIfNeeded()
        // Match PINEntryView's dark treatment so setup and disarm-entry look like one flow.
        // (Entry must stay black — it doubles as the disarm pad on the covert armed screen.)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        // A red line stays until the next digit is typed. Cleared on any change, it went with the update that empties
        // both entries, and never showed. Only the first entry's digits clear it: a red line is set
        // only on the way back to the first entry. Its row stays (`reservedErrorRow`).
        .onChange(of: first) { old, new in if new.count > old.count { error = nil } }
        .alert("This PIN is easy to guess", isPresented: $easyToGuess) {
            Button("Use Anyway") { toConfirmation() }
            Button("Choose Another", role: .cancel) { first = "" }
        } message: {
            Text("PINs like 1234, repeated digits and years are among the first an intruder tries.")
        }
    }

    private func advance() {
        switch stage {
        case .create:
            guard first.count == length else { return }
            if PINStrength.isEasilyGuessed(first) { easyToGuess = true; return }
            toConfirmation()
        case .confirm:
            guard confirm.count == first.count else { return }
            guard first == confirm else {
                showRedLine(Self.mismatchLine)
                first = ""; confirm = ""
                withAnimation { stage = .create }
                return
            }
            if savePIN(first) {
                onDone()
            } else {
                showRedLine(Self.saveFailedLine)
                first = ""; confirm = ""
                withAnimation { stage = .create }
            }
        }
    }

    /// The red line `line`, on screen until the next digit, and its row until the new first entry moves
    /// on (`reservedErrorRow`).
    private func showRedLine(_ line: String) {
        error = line
        reservedErrorRow = line
    }

    /// On to the confirmation; the row a red line left goes with the move, which shifts the screen anyway.
    private func toConfirmation() {
        withAnimation {
            reservedErrorRow = nil
            stage = .confirm
        }
    }
}

// MARK: - Modal entry (disarm / view log)

/// Ephemeral permission granted only by the device-owner authentication callback. The
/// view revokes it on background/dismissal. Credentials remain intact until a successful
/// replacement write; unreadable Keychain state never authorizes replacement. Main-actor isolated, which
/// its guarded save needs: `KeychainService.setPIN` lives with the lockout's state there.
@MainActor
final class PINResetPermission: ObservableObject {
    @Published private(set) var authorized = false

    /// The reset's count: it moves on at every revoke ("Cancel reset", the background, the screen
    /// leaving, a save), so an answer to a request begun before it is stale.
    private(set) var count = 0

    /// What a device owner's answer did: granted the reset; not granted (after a success, the PIN's storage
    /// sealed: the storage line); or nothing at all, its request begun at an earlier count.
    enum Answer: Equatable { case authorized, storageUnavailable, stale }

    /// The device owner's answer to the request begun at `asked`: stale once the count has moved on, and then dropped
    /// before any assignment, a newer grant untouched; otherwise the grant, unless the PIN's storage is sealed.
    func authenticationFinished(success: Bool, count asked: Int) -> Answer {
        guard asked == count else { return .stale }
        authorized = success && KeychainService.pinPresence != .sealedByLock
        return authorized ? .authorized : .storageUnavailable
    }

    /// An answer to a request begun at the current count.
    @discardableResult
    func authenticationFinished(success: Bool) -> Bool {
        authenticationFinished(success: success, count: count) == .authorized
    }

    func revoke() {
        authorized = false
        count &+= 1
    }

    func savePIN(_ pin: String) -> Bool {
        guard authorized else { return false }
        guard KeychainService.pinPresence != .sealedByLock else { revoke(); return false }
        guard KeychainService.setPIN(pin) else { return false }
        revoke()
        return true
    }
}

/// Local recovery for a missing setup marker or damaged credential. A surviving PIN
/// resumes access without a new device-auth policy for ordinary disarm. The explicit
/// forgotten-PIN route instead requests device-owner authentication before replacement.
struct PINContinuityView: View {
    private static let keptExplanation = "Enter your existing PIN to resume. If you forgot it, verify with Face ID, Touch ID, or your device passcode to choose a new one."
    /// The screen's two buttons (a test presses them by these words).
    static let useExistingPIN = "Use existing PIN"
    static let forgotPIN = "Forgot PIN?"
    /// When the PIN's storage could not be read just after the PIN or the device owner's authentication was given.
    static let storageUnavailableLine = "PIN storage is unavailable. Unlock this device and try again."
    /// The new PIN's step's way back (a test presses it by these words).
    static let cancelReset = "Cancel reset"
    let kind: KeychainService.RecoveryKind
    /// A wrong PIN on the screen's pad: RootView hands it to the engine, a status entry (ADR 0109).
    var onWrongPIN: () -> Void
    var onDone: () -> Void
    @StateObject private var permission = PINResetPermission()
    @State private var showPIN = false
    @State private var requestedReset = false
    @State private var error: String?

    var body: some View {
        Group {
            if permission.authorized {
                VStack {
                    PINSetupView(savePIN: permission.savePIN, onDone: onDone)
                    Button(Self.cancelReset, action: cancelReset)
                        .padding(.bottom)
                        .reportedAction(Self.cancelReset, cancelReset)   // the function the button runs
                }
            } else if kind == .lostHash || requestedReset {
                // The storage's line on this screen too, where the authentication was given.
                // Each request carries the reset's count from its start: an answer to one begun before "Cancel reset",
                // the background or the screen leaving changes nothing, the storage line included.
                PINRecoveryView(kind: .lostHash, replacingExistingPIN: kind == .lostSetupFlag, problem: error,
                                countAtRequest: { permission.count }, onAuthenticated: { asked in
                    switch permission.authenticationFinished(success: true, count: asked ?? permission.count) {
                    case .stale: break
                    case .authorized: error = nil
                    case .storageUnavailable: error = Self.storageUnavailableLine
                    }
                }, onCancel: kind == .lostSetupFlag ? { cancelReset() } : nil)   // the count moves on
            } else {
                VStack(spacing: 24) {
                    Image(systemName: "lock.shield").font(.system(size: 54))
                    Text("Your Malinois PIN was kept").font(.title2.weight(.semibold))
                        .reportedOnScreen("Your Malinois PIN was kept")
                    Text(Self.keptExplanation)
                        .multilineTextAlignment(.center)
                        .reportedOnScreen(Self.keptExplanation)
                    if let error { Text(error).foregroundStyle(.orange) }
                    // Each button reports its action, for a test to press: the same function the button runs.
                    Button(action: askForTheExistingPIN) {
                        Text(Self.useExistingPIN).reportedOnScreen(Self.useExistingPIN)
                    }
                    .buttonStyle(.borderedProminent)
                    .reportedAction(Self.useExistingPIN) { askForTheExistingPIN() }
                    Button(Self.forgotPIN, action: askToReset)
                        .reportedAction(Self.forgotPIN) { askToReset() }
                }
                .padding(32)
                .scrollingIfNeeded()   // its text was cut off at the largest text sizes
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $showPIN) {
            PINEntryView(title: "Enter your existing Malinois PIN", onSuccess: {
                showPIN = false
                if KeychainService.markSetupCompleted() { onDone() }
                else { error = Self.storageUnavailableLine }
            }, onCancel: { showPIN = false }, onFailure: onWrongPIN)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in permission.revoke(); requestedReset = false }
        .onDisappear { permission.revoke() }
    }

    /// "Use existing PIN": the pad, over the screen.
    private func askForTheExistingPIN() { showPIN = true }

    /// "Forgot PIN?": the device-owner authentication before a new PIN.
    private func askToReset() { requestedReset = true }

    /// "Cancel reset", and the surviving PIN's Cancel of its verification: the grant revoked, the reset's count moved on, so
    /// an answer to a request begun before it changes nothing.
    private func cancelReset() { permission.revoke(); requestedReset = false }
}

/// Requests the existing device-owner policy, never changing credentials itself. A
/// dismissed/backgrounded prompt cannot deliver a late authorization to a replacement view.
struct PINRecoveryView: View {
    /// What to do while Guided Access holds back iOS's verification screen; an iPhone SE triple-clicks its Home button.
    static func guidedAccessBlockedLine(onIOS major: Int = EndingGuidedAccess.thisIOS) -> String {
        "End Guided Access first \(EndingGuidedAccess.click(onIOS: major)) - iOS won't show the verification screen while it's on. Then tap Try Again."
    }

    let kind: KeychainService.RecoveryKind
    var replacingExistingPIN = false
    /// A problem to show under the explanation: the PIN's storage unreadable after the authentication was given.
    var problem: String?
    /// The reset's count as each request begins, handed back with its answer; nil where no reset
    /// counts (the Debug preview).
    var countAtRequest: (() -> Int)?
    /// The device owner's success, with the count its request began at.
    var onAuthenticated: (_ countAtRequest: Int?) -> Void
    var onCancel: (() -> Void)?
    #if DEBUG
    @Environment(\.onScreenRecorder) private var recorder
    /// What the screen offers a test as each request goes out: the request's success handed to the screen's parent as
    /// if iOS had given it and the screen's own check had passed, so a test reaches the parent's check of the reset's
    /// count. Never in Release.
    static let successPastItsOwnCheck = "PIN reset: this request's success, past the screen's own check"
    #endif
    @State private var context: LAContext?
    @State private var requestID: UUID?
    @State private var failed = false
    @State private var authUnavailable = false
    @State private var guidedAccessBlocked = false

    /// With no PIN that this iPhone can read, as after a move to a new one.
    static let unreadablePIN = "Your Malinois PIN can't be read on this iPhone. A PIN doesn't move to a new iPhone. Authenticate with Face ID, Touch ID, or your device passcode to set a new one."

    private var title: String {
        replacingExistingPIN ? "Reset Malinois PIN" : (kind == .lostHash ? "PIN unavailable" : "Verify it's you")
    }
    private var explanation: String {
        if replacingExistingPIN {
            return "Verify with Face ID, Touch ID, or your device passcode to choose a new Malinois PIN. Your existing PIN stays in place until the new one is saved."
        }
        switch kind {
        case .lostHash:
            return Self.unreadablePIN
        case .lostSetupFlag:
            return "Your Malinois PIN was kept. Authenticate with Face ID, Touch ID, or your device passcode to continue."
        }
    }

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .font(.system(size: 54))
                .foregroundStyle(.orange)
            Text(title)
                .font(.title2.weight(.semibold))
            Text(explanation)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                    .reportedOnScreen(problem)
            }
            if guidedAccessBlocked {
                Text(Self.guidedAccessBlockedLine())
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                Button("Try Again", action: authenticate)
                    .buttonStyle(.borderedProminent)
                    .reportedActionAsDrawn("Try Again", authenticate)   // the function the button runs
            } else if authUnavailable {
                Text(BiometricKind.current.recoveryNeedsPasscode)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
                Button("Try Again", action: authenticate)
                    .buttonStyle(.borderedProminent)
                    .reportedActionAsDrawn("Try Again", authenticate)
            } else if failed {
                Button("Authenticate", action: authenticate)
                    .buttonStyle(.borderedProminent)
                    .reportedActionAsDrawn("Authenticate", authenticate)
            }
            if onCancel != nil {
                Button("Cancel", action: cancelThisStep)
                    .reportedActionAsDrawn("Cancel: " + title, cancelThisStep)   // the function the button runs
            }
        }
        .scrollingIfNeeded()   // at the largest text sizes, as the screen beside it does
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())   // same dark treatment as setup/entry
        .environment(\.colorScheme, .dark)
        .onAppear(perform: authenticate)
        .onDisappear(perform: cancelAuthentication)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in cancelAuthentication(); failed = true }
    }

    private func cancelAuthentication() {
        requestID = nil
        context?.invalidate()
        context = nil
    }

    /// The screen's Cancel: its request ended, then its parent's Cancel.
    private func cancelThisStep() {
        cancelAuthentication()
        onCancel?()
    }

    private func authenticate() {
        cancelAuthentication()
        guard UIApplication.shared.applicationState == .active else { failed = true; return }
        // Same OS behavior as the gate's Face ID offer: under Guided Access
        // the system auth sheet is DEFERRED, not refused — canEvaluatePolicy still says
        // yes, and the request queues silently until GA ends. Recovery is fail-closed,
        // so without this branch that hang reads as a dead-end. The
        // owner ends GA (it is their session) and taps Try Again.
        guard !UIAccessibility.isGuidedAccessEnabled else {
            guidedAccessBlocked = true
            return
        }
        guidedAccessBlocked = false
        let ctx = LAContext()
        context = ctx
        let id = UUID()
        requestID = id
        let count = countAtRequest?()
        // Fail CLOSED when device authentication can't run: "cannot be
        // performed" must not become success on the one gate protecting PIN re-setup — on a
        // device with no passcode, anyone holding the phone could reset the PIN. The owner
        // is never trapped: setting a device passcode re-enables recovery immediately, and
        // the copy above says exactly that.
        guard PINScreenAuthentication.canEvaluateDeviceOwner(ctx) else {
            authUnavailable = true
            return
        }
        authUnavailable = false
        let reason = kind == .lostHash
            ? "Authenticate to reset your Malinois PIN"
            : "Authenticate to restore access to Malinois"
        #if DEBUG
        recorder?.offered(Self.successPastItsOwnCheck) { [onAuthenticated] in onAuthenticated(count) }
        #endif
        PINScreenAuthentication.evaluate(ctx, policy: .deviceOwnerAuthentication, reason: reason) { ok, _ in
            Task { @MainActor in
                guard requestID == id else { return }
                requestID = nil
                context = nil
                if ok { onAuthenticated(count) }
                failed = true // If storage refused recovery, the still-visible view offers retry.
            }
        }
    }
}

struct PINEntryView: View {
    let title: String
    /// Whether this gate may ALSO open by biometrics, when the owner has
    /// turned the unlock on. Default false, so callers opt IN and every gate is PIN-only until
    /// argued otherwise: only Home's two read gates (the log and Test Sensors) pass true;
    /// Settings, ARM, disarm, stop-re-arming, Change PIN, a set-aside log's Delete and the
    /// resume screen never do — a face must not be able to stop the watch or change what
    /// guards it. Biometrics-only policy (no device-passcode fallback door). While Face ID or
    /// Touch ID answers, the pad shows its title and the biometric's symbol, not its dots and
    /// keys; failure or cancel shows the keys at once. The pad reports it to a
    /// test.
    var allowBiometrics: Bool = false
    /// Whether the pad draws the screen-recording line above its keys; false where the screen draws it above the pad, as
    /// the stop pad of an automatic re-arm does with the Guided Access line (ADR 0118).
    var showsCaptureLine = true
    /// Told when this pad turns the unlock off, with why (ADR 0056): a gate that allows biometrics hands it to the engine,
    /// which puts it on the record at once (`MonitoringEngine.noteUnlockTurnedOff`).
    var onUnlockTurnedOff: ((BiometricBinding.Verdict) -> Void)?
    /// Told once for a request of this pad's in which iOS refused a face or a finger (`PINScreenAuthentication.wasRefused`): Home puts it on the
    /// record, as it does a wrong PIN (ADR 0109).
    var onBiometricRefused: ((_ byCancel: Bool) -> Void)?
    var onSuccess: () -> Void
    var onCancel: () -> Void
    var onActivity: (() -> Void)? = nil
    /// A wrong guess, after `KeychainService.verifyEntry` has counted it; never a refusal that compared no PIN,
    /// and never on a pad drawn locked, which compares nothing. Every pad hands it to the
    /// engine (no default, so none can leave it out): the armed screen's records the attempt, every other
    /// pad a status entry naming itself (`MonitoringEngine.noteWrongPIN(on:)`, ADR 0109).
    var onFailure: () -> Void

    /// The red line after a wrong PIN, on screen until the next digit is typed. After one this pad has no length to submit
    /// at by itself (`check`), so its ✓ key is there for the next.
    nonisolated static let incorrectPINLine = "Incorrect PIN. Type it again, then tap ✓."
    /// The orange line after an entry that iOS did not let Malinois compare, until the next digit is typed: without it the digits just vanish, and
    /// whoever typed takes it for a mistake of their own. No advice beside "try again": anybody can read it on the armed screen.
    nonisolated static let cannotCheckLine = "Malinois can't check a PIN right now. Try again in a moment."

    /// What the pad tells a test that lays it out while Face ID or Touch ID answers, never drawn.
    nonisolated static let biometricWaitReport = "PIN pad: Face ID or Touch ID answering, no keys"

    /// Pure (unit-tested): whether the dots and keys are drawn. Not while Face ID or Touch ID
    /// answers, nor, on a gate that may offer it, before the gate has decided whether it does, so no key shows for an
    /// instant before the symbol; a gate that never offers it, at once.
    nonisolated static func showsKeys(awaitingBiometric: Bool, offerSettled: Bool, allowBiometrics: Bool) -> Bool {
        !awaitingBiometric && (offerSettled || !allowBiometrics)
    }

    /// What a test gives the pad titled `title` a wrong PIN by, past the pad's own checks: the very answer its caller handed
    /// it. Never drawn.
    nonisolated static func failureAction(_ title: String) -> String { "Wrong PIN: " + title }

    /// What the pad tells a test that lays it out of its caller's `allowBiometrics`, never
    /// drawn: a simulator has no Face ID or Touch ID to show the offer itself.
    nonisolated static func faceIDReport(allowed: Bool) -> String {
        allowed ? "PIN pad: may offer Face ID or Touch ID" : "PIN pad: PIN only"
    }

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.scenePhase) private var scenePhase
    @State private var digits = ""
    @State private var error = false
    /// The entry before the next digit could not be compared (`cannotCheckLine`).
    @State private var couldNotCheck = false
    /// From a wrong PIN, or one that could not be compared, until the next entry is checked, its line's row stays after the next digit takes the
    /// line off, blank: the keys do not move under the retry. A new
    /// presentation starts without it, laid out as a pad with no wrong entry always was.
    @State private var reservedLine: String?
    @State private var shakes: CGFloat = 0   // bumped on a wrong PIN to shake the pad
    /// The Face ID or Touch ID request this pad made, if one is out.
    @State private var biometricRequest = BiometricRequest()
    /// From the request's start until its failure or end, and after a success until the pad closes: the symbol in place
    /// of the dots and keys.
    @State private var awaitingBiometric = false
    /// The pad's first offer has been decided, made or not.
    @State private var offerSettled = false
    /// This pad's one retry after a binding's read sealed for now.
    @State private var sealedRetry = SealedReadRetry()
    /// This pad's visit has ended: at its Cancel,
    /// at its success, or at its departure. Then the pad makes no offer, draws no key, takes no typing and reports no
    /// success, and the Face ID symbol, if it is up, stays through its departure. The background ends only the request
    /// out: a pad still up at the return has its keys.
    @State private var visitEnded = false
    /// The visit ended by the pad's departure alone. iOS takes a pad away on its way up and brings the same one back when it
    /// was asked for while another screen was closing: it then starts a new visit, with its offer and its
    /// keys. After its Cancel or a right answer it never does.
    @State private var onlyLeft = false
    /// An offer that waits because Malinois was not active, made once it is: the only offer Malinois becoming
    /// active makes, so it never replaces a request out, asks again after a refusal or a Cancel, or spends the sealed
    /// read's one retry.
    @State private var offerWaiting = false
    /// Guided Access was on at the offer's last reading of the gates: an end of Guided Access, when iOS tells the pad,
    /// makes the offer. A reading that found it off uses that end up, so iOS's notice of the same end, coming after the
    /// reading, asks nothing.
    @State private var guidedAccessBarredTheOffer = false
    @State private var lockoutRemaining: TimeInterval = KeychainService.lockoutRemaining()
    /// Read once per presentation; nil keeps the explicit submit.
    @State private var autoSubmitLength = KeychainService.confirmedPINLength
    @State private var gaActive = PINScreenAuthentication.guidedAccessEnabled
    /// Why the biometric was not offered although the owner had turned it on (ADR 0056): the unlock is no longer bound
    /// to the enrolled faces or fingers, or never was. The pad says so; the unlock is off until Settings turns it on.
    @State private var bindingLapse: BiometricBinding.Verdict?

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private var isLocked: Bool { lockoutRemaining > 0 }
    /// Whether Malinois is active, as an offer needs: iOS's answer for the app, and the screen not reported
    /// inactive. A screen laid out in a test's window is told `.background` when no test sets its phase, while the app is
    /// active: the scene phase alone would hold back every offer there.
    private var malinoisActive: Bool {
        scenePhase != .inactive && UIApplication.shared.applicationState == .active
    }
    private var lockoutMessage: String { "Too many attempts. Try again in \(Int(lockoutRemaining.rounded(.up)))s" }
    /// The offer was wanted in every respect except an active Guided Access session —
    /// the one case worth a caption, so the missing Face ID prompt reads as iOS policy,
    /// not a breakage.
    private var biometricsVetoedByGuidedAccess: Bool {
        allowBiometrics && settings.biometricUnlock && !isLocked && gaActive
    }

    var body: some View {
        // The pad scrolls when it is taller than the room, as at the largest text sizes on a
        // short screen, instead of squeezing its title and lockout message to a line or two. Laid out
        // at least as tall as the room, it sits centred as before wherever it fits, and does not move
        // under a finger then. One pad throughout (the recovery PIN's fix from 1.7, now every PIN
        // screen's), so the digits typed and the lockout survive a change of size. The room's size reaches
        // the pad's screen built on the main thread, as SwiftUI may measure the room on its render thread while the
        // pad shakes after a wrong PIN.
        MainActorGeometryReader { room in
            ScrollView {
                VStack(spacing: 28) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .reportedOnScreen(title)
                        .reportedFact(Self.faceIDReport(allowed: allowBiometrics))
                    if isLocked {
                        Text(lockoutMessage)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .reportedOnScreen(lockoutMessage)
                    } else if error {
                        Text(Self.incorrectPINLine)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .reportedOnScreen(Self.incorrectPINLine)
                    } else if couldNotCheck {
                        Text(Self.cannotCheckLine)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .reportedOnScreen(Self.cannotCheckLine)
                    } else if let reservedLine {
                        // The line's row, blank, as tall as the line was: the keys stay where they were. Before
                        // the two captions below, which come back at the next presentation.
                        Text(reservedLine).font(.footnote).multilineTextAlignment(.center).hidden().accessibilityHidden(true)
                    } else if let lapse = bindingLapse {
                        Text(BiometricKind.current.bindingCaption(for: lapse))
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                            .reportedOnScreen(BiometricKind.current.bindingCaption(for: lapse))
                    } else if biometricsVetoedByGuidedAccess {
                        Text(BiometricKind.current.guidedAccessCaption)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                    }
                    // While the screen is recorded or mirrored: the line above the entry pad.
                    if showsCaptureLine { ScreenCaptureLine() }
                    if awaitingBiometric {
                        // Face ID or Touch ID answering: its symbol, which VoiceOver skips, iOS's own
                        // prompt speaking for itself.
                        Image(systemName: BiometricKind.current.symbolName)
                            .font(.system(size: 64, weight: .light))
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.vertical, 40)
                            .accessibilityHidden(true)
                            .reportedFact(Self.biometricWaitReport)
                    } else if !visitEnded, Self.showsKeys(awaitingBiometric: awaitingBiometric, offerSettled: offerSettled,
                                                          allowBiometrics: allowBiometrics) {
                        // Every key ends a sealed read's retry, ⌫ on an empty pad too, which changes no digit.
                        PINPad(digits: $digits, maxLength: 6, conceal: true, scramble: settings.scramblePINPad,
                               autoSubmitLength: autoSubmitLength, onActivity: { sealedRetry.drop(); onActivity?() },
                               onComplete: check)
                            .environment(\.colorScheme, .dark)
                            .disabled(isLocked)
                            .opacity(isLocked ? 0.35 : 1)
                            .modifier(Shake(animatableData: shakes))
                    }
                    // The pad's own Cancel ends its visit, its Face ID request included, before its presenter's Cancel
                    // runs; one function for the button and what it tells a test.
                    Button("Cancel", action: cancelVisit)
                        .foregroundStyle(.white.opacity(0.7))
                        .reportedAction("Cancel: " + title, cancelVisit)
                        .reportedAction(Self.failureAction(title)) { onFailure() }
                }
                .padding(40)
                .frame(maxWidth: .infinity, minHeight: room.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.black.ignoresSafeArea())
        .sensoryFeedback(.error, trigger: shakes)   // buzz on a wrong PIN
        // "Incorrect PIN" stays until the next digit is typed. Cleared on any change, it went with the update that
        // empties a wrong entry, and never showed. Its row stays (`reservedLine`). So with the line on an entry that could not be compared.
        .onChange(of: digits) { old, new in
            if new.count > old.count { (error, couldNotCheck) = (false, false) }
            sealedRetry.drop()   // a key typed: no retry
        }
        .onReceive(ticker) { _ in
            lockoutRemaining = KeychainService.lockoutRemaining()
        }
        // Ending Guided Access mid-gate lifts the caption AND makes the offer the owner
        // originally wanted — the clean version of what iOS did by itself pre-fix (the
        // deferred sheet popping the moment GA ended, from behind the privacy cover).
        .onReceive(NotificationCenter.default.publisher(
            for: UIAccessibility.guidedAccessStatusDidChangeNotification)) { _ in
            gaActive = PINScreenAuthentication.guidedAccessEnabled
            // Guided Access on, or its end after it barred the offer: the gates read again. An end that a reading has
            // already found makes no second request.
            if gaActive || guidedAccessBarredTheOffer { tryBiometrics() }
        }
        // The phone's protected data now available: a sealed read's one retry, reading every gate again, never
        // cancelling an offer already out.
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            sealedRetry.protectedDataAvailable(request: biometricRequest,
                                               available: BiometricBinding.protectedDataAvailable) { offerBiometrics() }
        }
        // The first offer is decided before the first frame is drawn (SwiftUI runs this before it), so a gate that
        // offers Face ID never shows its keys first.
        .onAppear {
            if onlyLeft { onlyLeft = false; visitEnded = false }   // brought back: a new visit
            tryBiometrics()
            offerSettled = !offerWaiting   // waiting: neither keys nor the symbol until it is made or not
        }
        // A gate that leaves ends its visit with the symbol still up: its keys are never drawn on the way out.
        .onDisappear {
            if !visitEnded { onlyLeft = true }
            endVisit()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in endBiometricRequest(); sealedRetry.drop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, offerWaiting {   // the offer that waited, and no other
                offerWaiting = false
                tryBiometrics()
                offerSettled = !offerWaiting
            }
        }
    }

    /// Pure (unit-tested): whether the pad may offer Face ID / Touch ID. All four gates
    /// must agree — the caller allows it (write surfaces never do), the owner opted in,
    /// no lockout stands (the pad is the locked thing; a face opening a locked gate would
    /// read as the lockout being decorative), and NO Guided Access session is active:
    /// iOS defers the biometric sheet under GA without erroring, which left
    /// the request queued behind the privacy cover — a dead-end covering the very pad
    /// that could have answered. Under GA the pad simply stands.
    nonisolated static func shouldOfferBiometrics(allow: Bool, optedIn: Bool,
                                                  locked: Bool, guidedAccess: Bool) -> Bool {
        allow && optedIn && !locked && !guidedAccess
    }

    /// Offers Face ID / Touch ID over the pad per `shouldOfferBiometrics`, and only while the unlock is still bound to
    /// the faces or fingers enrolled when the owner turned it on (ADR 0056): a changed set, or none on record, turns
    /// the unlock off until Settings turns it on again, and the pad says why. PIN counters are untouched either way —
    /// a biometric open neither spends nor resets attempts.
    private func tryBiometrics() {
        guard !visitEnded else { return }   // a pad whose visit has ended offers nothing
        guard malinoisActive else { offerWaiting = true; return }   // only while Malinois is active
        endBiometricRequest()   // a new offer ends any earlier request
        offerBiometrics()
    }

    /// Ends this pad's visit, for good unless the pad only left and is brought back (`onlyLeft`): its Face ID
    /// request, whose answer then opens nothing, leaving the symbol up if it is; its sealed read's retry; and an offer that
    /// waits.
    private func endVisit() {
        visitEnded = true
        biometricRequest.cancel()
        sealedRetry.drop()
        offerWaiting = false
    }

    /// The pad's Cancel: its visit ended, then its presenter's Cancel.
    private func cancelVisit() {
        endVisit()
        onCancel()
    }

    /// Ends the request out, if any: its answer opens nothing, and the keys are back.
    private func endBiometricRequest() {
        biometricRequest.cancel()
        awaitingBiometric = false
    }

    /// The offer itself, every gate read afresh, the lockout too, not the once-a-second copy; a
    /// sealed read's retry comes here directly, with no request out (`SealedReadRetry`), so it never cancels one.
    private func offerBiometrics() {
        guard !visitEnded else { return }   // the sealed read's retry comes here directly
        guard malinoisActive else { offerWaiting = true; return }   // made once Malinois is active
        lockoutRemaining = KeychainService.lockoutRemaining()
        let guidedAccess = PINScreenAuthentication.guidedAccessEnabled
        guidedAccessBarredTheOffer = guidedAccess
        guard Self.shouldOfferBiometrics(allow: allowBiometrics,
                                         optedIn: settings.biometricUnlock,
                                         locked: isLocked,
                                         guidedAccess: guidedAccess)
        else { return }
        let ctx = PINScreenAuthentication.makeContext()
        guard BiometricBinding.canEvaluateBiometrics(ctx) else { return }
        let verdict = BiometricBinding.checkBeforeOffer(context: ctx, settings: settings)
        if verdict == .sealed {   // no offer and no caption this time, and the one retry armed
            bindingLapse = nil
            sealedRetry.arm()
            sealedRetry.listen(request: biometricRequest, available: BiometricBinding.protectedDataAvailable) {
                offerBiometrics()
            }
            return
        }
        guard verdict == .bound else {
            bindingLapse = verdict
            if !settings.biometricUnlock { onUnlockTurnedOff?(verdict) }
            return
        }
        let request = biometricRequest.begin(ctx)
        awaitingBiometric = true   // the symbol, not the keys, while it answers
        PINScreenAuthentication.evaluate(ctx, policy: .deviceOwnerAuthenticationWithBiometrics,
                                         reason: BiometricKind.unlockPromptReason) { ok, why in
            // Only the request still out opens the screen: a late answer to an earlier one, or one that came after
            // the pad went away or the app went to the background, opens nothing. A failure or a
            // cancel shows the keys at once; after a success the symbol stays until the pad closes.
            Task { @MainActor in
                guard biometricRequest.finish(request), !visitEnded else { return }
                if ok { return passed() }
                awaitingBiometric = false
                if PINScreenAuthentication.wasRefused(why, by: PINScreenAuthentication.kind) { onBiometricRefused?(why == .userCancel) }
            }
        }
    }

    /// The visit ends with the right face, finger or PIN, and its area opens.
    private func passed() {
        endVisit()
        onSuccess()
    }

    /// Pure (unit-tested): whether a refused entry goes on the record, the armed pad's attempt
    /// or any other pad's status entry (ADR 0109): a real wrong guess only. A refusal that compared no PIN (a
    /// lockout the ticker had not shown yet, a sealed Keychain, a PIN gone from the Keychain) is no attempt, and
    /// recording one put a false "Wrong PIN entered" in the log.
    nonisolated static func recordsAttempt(_ result: KeychainService.PINEntryResult) -> Bool {
        result == .wrong
    }

    /// Pure (unit-tested): whether a refused entry is shown as a wrong PIN: the red caption, the
    /// shake and its buzz, and ✓ for the rest of the entry. A real wrong guess only, as `recordsAttempt` has it: a
    /// refusal that compared no PIN (a lockout the ticker had not shown yet, a sealed Keychain) clears the digits and
    /// shows the lockout line if there is one, else that Malinois can't check a PIN now (`showsCannotCheck`).
    nonisolated static func showsIncorrect(_ result: KeychainService.PINEntryResult) -> Bool {
        result == .wrong
    }

    /// Pure (unit-tested): whether the pad says that it can't check a PIN: no PIN was compared, and no lockout is the reason, which has a line of
    /// its own.
    nonisolated static func showsCannotCheck(_ result: KeychainService.PINEntryResult, lockedOut: Bool) -> Bool {
        result == .notChecked && !lockedOut
    }

    private func check() {
        guard !visitEnded else { return }   // no typing after the visit's end
        guard !isLocked else { digits = ""; return }
        // Fires on the explicit ✓ or, with a confirmed length, once that many digits are typed.
        // Either way `verifyEntry` counts a wrong guess, and the pad's `onFailure`
        // records it (the armed pad's attempt, any other pad's entry): auto-submit gives no free
        // guesses.
        let result = KeychainService.verifyEntry(digits)
        if result == .correct {
            // `verifyEntry` itself cleared the failure counter (the service owns BOTH halves of
            // the rate-limit contract); nothing to reset here.
            passed()
        } else {
            digits = ""
            // The next entry checked: its line's row stays after a wrong one, and after one that could not be compared; during a lockout, which
            // compares none either, the lockout's own line is there alone. A right one closes the pad.
            couldNotCheck = Self.showsCannotCheck(result, lockedOut: KeychainService.lockoutRemaining() > 0)
            reservedLine = Self.showsIncorrect(result) ? Self.incorrectPINLine : couldNotCheck ? Self.cannotCheckLine : nil
            if couldNotCheck { AccessibilityNotification.Announcement(Self.cannotCheckLine).post() }   // else nothing tells VoiceOver's user
            if Self.showsIncorrect(result) {
                error = true
                // The rest of this entry submits with ✓: were the confirmed length
                // ever wrong, auto-submit would fire at it on every try and the owner could never
                // enter the real PIN. The next presentation reads the length again.
                autoSubmitLength = nil
                withAnimation(.linear(duration: 0.4)) { shakes += 1 }   // shake + error haptic
            }
            // `verifyEntry` already counted a wrong guess (the service owns rate limiting;
            // counting here too would escalate the lockout at double rate). Just read the
            // authoritative remaining time back from the Keychain (the ticker's source too)
            // so the display always reflects stored state, never a local copy that drifts.
            lockoutRemaining = KeychainService.lockoutRemaining()
            if Self.recordsAttempt(result) { onFailure() }   // on the record: the armed pad's attempt, any other's entry
        }
    }
}

/// A quick horizontal shake, driven by an incrementing `animatableData` — applied
/// to the PIN pad on an incorrect entry.
struct Shake: GeometryEffect {
    var travel: CGFloat = 9
    var shakesPerUnit: CGFloat = 3
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let dx = travel * sin(animatableData * .pi * shakesPerUnit)
        return ProjectionTransform(CGAffineTransform(translationX: dx, y: 0))
    }
}

/// The biometric this iPhone has, for the words on screen. The biometric unlock
/// accepts whichever the phone has (`.deviceOwnerAuthenticationWithBiometrics`), but four texts
/// named Face ID on every iPhone, wrong on the Touch ID iPhones the app supports (iPhone SE, 2nd
/// and 3rd generation). Pure apart from `current`, and unit-tested.
enum BiometricKind: Equatable, CaseIterable {
    case faceID, touchID, opticID, none

    init(_ type: LABiometryType) {
        switch type {
        case .faceID:  self = .faceID
        case .touchID: self = .touchID
        case .opticID: self = .opticID
        default:       self = .none   // no biometric, or one a later iOS adds
        }
    }

    /// This iPhone's, read once per launch. `biometryType` is set by `canEvaluatePolicy`
    /// whatever it returns, so a phone with nothing enrolled, or no passcode, still names its
    /// hardware.
    static let current: BiometricKind = {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return BiometricKind(context.biometryType)
    }()

    /// Its SF Symbol, shown on a PIN gate while it answers.
    var symbolName: String {
        switch self {
        case .faceID, .none: return "faceid"
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        }
    }

    /// As iOS names it.
    var name: String {
        switch self {
        case .faceID:  return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        case .none:    return "Face ID or Touch ID"
        }
    }

    /// The arming screen's line on an iPhone without a device passcode,
    /// naming this phone's Settings screen.
    var noPasscodeWarning: String { Self.noPasscode + "Set one in Settings → \(settingsScreen)." }
    /// The same at the top of Settings' Security page, where "Settings" alone would be read as that screen.
    var noPasscodeInSettings: String { Self.noPasscode + "Set one in iOS Settings → \(settingsScreen)." }
    private static let noPasscode = "This iPhone has no passcode, so a forced restart opens it and ends Guided Access. "

    /// The iOS Settings screen that holds the device passcode.
    var settingsScreen: String {
        // With no biometry reported (a phone without a passcode can read that way), name both
        // real screens: every supported iPhone has one or the other, and none has a plain
        // "Passcode" screen.
        self == .none ? "Face ID & Passcode (or Touch ID & Passcode)" : "\(name) & Passcode"
    }

    /// What can be held up to it: why a biometric never opens a write surface.
    private var presentable: String {
        switch self {
        case .faceID:  return "a face"
        case .touchID: return "a finger"
        case .opticID: return "an eye"
        case .none:    return "a face or a finger"
        }
    }

    /// Settings: the opt-in toggle and its caption.
    var unlockToggleTitle: String { "\(name) unlock" }
    var unlockToggleCaption: String {
        "Open the Event Log and Test Sensors with \(name) instead of the PIN. Settings, disarming, and changing "
            + "the PIN always require the PIN: \(presentable) can be presented; a PIN has to be given. Tied to "
            + "\(enrolledPlural) now: if one is added or removed, this turns off until you turn it on again."
    }
    /// PIN recovery on a phone without a device passcode.
    var recoveryNeedsPasscode: String {
        "Recovery requires a device passcode. Set one in iOS Settings → \(settingsScreen), then come back and try again."
    }
    /// The PIN pad's caption when Guided Access keeps the biometric from being offered.
    var guidedAccessCaption: String { "\(name) is unavailable during Guided Access - enter your PIN." }

    /// The enrolled set, plural: what the unlock is tied to (ADR 0056).
    private var enrolledPlural: String {
        switch self {
        case .faceID:  return "the faces enrolled"
        case .touchID: return "the fingers enrolled"
        case .opticID: return "the eyes enrolled"
        case .none:    return "the faces or fingers enrolled"
        }
    }

    /// The PIN pad's caption when the unlock is no longer bound to the enrolled biometrics, or never was (ADR 0056):
    /// what happened, and that Settings (behind the PIN) turns it on again. Nothing while bound.
    func bindingCaption(for verdict: BiometricBinding.Verdict) -> String {
        switch verdict {
        case .bound:
            return ""
        case .changed:
            // Where to look before it is turned on again, which takes whatever is enrolled by then.
            return "\(name) unlock turned off: a face or finger was added or removed on this iPhone since you turned it "
                + "on. Enter your PIN. If that wasn't you, check iOS Settings → \(settingsScreen) before you turn it on again."
        case .unbound:
            return "\(name) unlock is off until you turn it on again in Settings, which now ties it to \(enrolledPlural) "
                + "on this iPhone. Enter your PIN."
        case .sealed:
            return ""   // nothing to say: the PIN works, and the pad may try once more
        case .lasting:
            return "\(name) unlock can't be checked on this iPhone right now. Enter your PIN. Turning \(name) unlock off "
                + "and on in Settings may set it up again."
        }
    }

    /// The reason line under a Touch ID prompt (Face ID shows none): only what a biometric can
    /// open. Settings, disarming and changing the PIN never accept one.
    static let unlockPromptReason = "Open the Event Log or Test Sensors"
}

// MARK: - iOS's authentication, as the PIN screens ask it

/// iOS's local authentication as the PIN screens ask it:
/// whether the device owner's policy can run, and a policy's answer. In Debug a test may stand in for iOS, which a
/// simulator cannot answer for with a face, a finger or a passcode. Main-actor isolated: the PIN screens and the tests
/// alone use it, there.
@MainActor
enum PINScreenAuthentication {
    #if DEBUG
    /// A test's answer to whether the device owner's authentication can run, in place of iOS's.
    static var canEvaluateDeviceOwnerForTesting: Bool?
    /// A test's stand-in for iOS's answer to a policy: handed the policy and the reply, which it gives when the test says.
    static var evaluateForTesting: ((LAPolicy, @escaping @Sendable (Bool) -> Void) -> Void)?
    /// A test's answer to whether this iPhone looks for a face or a finger, in place of the Simulator's.
    static var kindForTesting: BiometricKind?
    /// The reason a test's "no" to the next requests comes with; none, as an answer Malinois does not know.
    static var refusalForTesting: LAError.Code?
    /// How many Face ID or Touch ID requests a pad has ended while they were out, for a test that reads it at a moment of
    /// its choosing (inside a presenter's Cancel).
    static var requestsEndedForTesting = 0
    /// A test's answer to whether Guided Access is on, in place of iOS's, which a simulator always gives as off
    /// (a later end of Guided Access).
    static var guidedAccessForTesting: Bool?
    /// A test's context for a pad's Face ID or Touch ID request, so it can see the context itself invalidated.
    static var contextForTesting: (() -> LAContext)?
    #endif

    /// Whether Guided Access is on, as a PIN pad reads it.
    static var guidedAccessEnabled: Bool {
        #if DEBUG
        if let guidedAccessForTesting { return guidedAccessForTesting }
        #endif
        return UIAccessibility.isGuidedAccessEnabled
    }

    /// Whether a request looks for a face or a finger: what a Cancel says depends on it (`wasRefused`).
    static var kind: BiometricKind {
        #if DEBUG
        if let kindForTesting { return kindForTesting }
        #endif
        return .current
    }

    /// A new context for a pad's request.
    static func makeContext() -> LAContext {
        #if DEBUG
        if let contextForTesting { return contextForTesting() }
        #endif
        return LAContext()
    }

    /// Whether the device owner's authentication can run now: Face ID, Touch ID or the passcode, with a passcode set.
    static func canEvaluateDeviceOwner(_ context: LAContext) -> Bool {
        #if DEBUG
        if let canEvaluateDeviceOwnerForTesting { return canEvaluateDeviceOwnerForTesting }
        #endif
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    /// Asks iOS for `policy` with `reason` on `context`; `reply` is told whether it was given, and if not iOS's reason, on whatever thread iOS
    /// answers.
    static func evaluate(_ context: LAContext, policy: LAPolicy, reason: String, reply: @escaping @Sendable (Bool, LAError.Code?) -> Void) {
        #if DEBUG
        if let evaluateForTesting {
            let why = refusalForTesting
            evaluateForTesting(policy) { ok in reply(ok, ok ? nil : why) }
            return
        }
        #endif
        context.evaluatePolicy(policy, localizedReason: reason) { ok, error in reply(ok, (error as? LAError)?.code) }
    }

    /// Pure (unit-tested): whether iOS's reason for a "no" says that it refused a face or a finger in this request. By Apple's header: that nobody
    /// showed a valid one; that too many failed, which is said of a lockout that this request brought, since with one before it a pad makes none; and
    /// a tap on "Enter Password", a button that comes only after a refusal. For Cancel see Apple's page on `localizedCancelTitle`. Not iOS's own Cancel
    /// or Malinois's, and no reason not known (ADR 0109, as amended for 1.18).
    nonisolated static func wasRefused(_ why: LAError.Code?, by kind: BiometricKind) -> Bool {
        switch why {
        case .authenticationFailed, .userFallback, .biometryLockout: true
        case .userCancel: kind == .faceID
        default: false
        }
    }
}
