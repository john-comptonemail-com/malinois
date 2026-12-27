//
//  BiometricBinding.swift
//  Malinois
//
//  Item 152's lead 4 (item 145 step 13, ADR 0056): Face ID or Touch ID unlock is bound to the faces or fingers enrolled
//  on the iPhone when the owner turned it on. iOS reports the enrolled set as an opaque state
//  (`domainState.biometry.stateHash`, available on the iOS 18 minimum) that changes when a face or finger is added or
//  removed; the state at opt-in is kept in the Keychain, this device only, and the pad offers the biometric only while
//  the current state matches. Nothing here leaves the phone.
//

import Foundation
import LocalAuthentication
import Security
import UIKit

enum BiometricBinding {
    /// Whether the unlock may be offered: bound (the enrolled set is the one at opt-in), unbound (nothing on record),
    /// or changed (a face or finger was added or removed, or iOS reports none); sealed (the binding cannot be read yet)
    /// or lasting (its read fails while it could be read) (BACKLOG 265's group 6, part 4).
    enum Verdict: Equatable { case bound, unbound, changed, sealed, lasting }

    /// Pure (unit-tested): the state at opt-in against the state iOS reports now. Nothing on record is unbound (an
    /// install updating with the unlock on, or a binding whose write was refused); a different state, or none now, is
    /// changed. Either way the pad falls back to the PIN and never blocks it.
    nonisolated static func verdict(stored: Data?, current: Data?) -> Verdict {
        guard let stored, !stored.isEmpty else { return .unbound }
        guard let current, !current.isEmpty, current == stored else { return .changed }
        return .bound
    }

    /// The enrolled biometrics' state as `context` reports it after a successful `canEvaluatePolicy` for a biometric
    /// policy; nil when no biometric is enrolled.
    nonisolated static func state(of context: LAContext) -> Data? {
        #if DEBUG
        if let injected = stateForTesting { return injected() }
        #endif
        return context.domainState.biometry.stateHash
    }

    /// Whether a biometric can be evaluated now (enrolled, available, not locked out).
    nonisolated static func canEvaluateBiometrics(_ context: LAContext) -> Bool {
        #if DEBUG
        if let injected = canEvaluateForTesting { return injected }
        #endif
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    /// Whether no face or finger can be used now for a reason that lasts, for Settings (item 278's A13): none is enrolled,
    /// Malinois may not use it, or the iPhone has no passcode.
    nonisolated static var unusable: Bool {
        #if DEBUG
        if let injected = unusableForTesting { return injected }
        #endif
        var error: NSError?
        guard !LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { return false }
        return lasts(error)
    }

    /// Pure (unit-tested): whether `error`, iOS's reason that no biometric can be used, lasts: a lock after failed tries
    /// ends by itself, with the passcode.
    nonisolated static func lasts(_ error: NSError?) -> Bool {
        !(error?.domain == LAError.errorDomain && error?.code == LAError.Code.biometryLockout.rawValue)
    }

    /// The state now, from a fresh context; nil when no biometric can be evaluated.
    nonisolated static func currentState() -> Data? {
        let context = LAContext()
        guard canEvaluateBiometrics(context) else { return nil }
        return state(of: context)
    }

    #if DEBUG
    /// A test's enrolled state, in place of iOS's (the simulator enrolls nothing).
    nonisolated(unsafe) static var stateForTesting: (() -> Data?)?
    /// A test's answer to whether the phone's protected data is available (part 4).
    nonisolated(unsafe) static var protectedDataAvailableForTesting: Bool?
    /// A test's answer to the binding's read alone (part 4): its status and data, in place of the Keychain's.
    nonisolated(unsafe) static var bindingReadForTesting: (() -> (status: OSStatus, data: Data?))?
    #endif

    /// What the binding's read answers (BACKLOG 265's group 6, part 4 (a)): sealed for now, the state on record (none
    /// for "not found"), or a lasting failure.
    enum BindingRead: Equatable { case sealed, stored(Data?), lasting }

    /// Whether the phone's protected data is available now, as the Keychain needs for the binding's read.
    @MainActor static var protectedDataAvailable: Bool {
        #if DEBUG
        if let protectedDataAvailableForTesting { return protectedDataAvailableForTesting }
        #endif
        return UIApplication.shared.isProtectedDataAvailable
    }

    /// The binding's read, its five answers told apart in this order (part 4 (a)): the protected data not available is
    /// sealed for now, whatever the Keychain answered; then "interaction not allowed" is sealed too; a success is the
    /// state on record (bound, changed or, read as empty, unbound); "not found" is none on record (unbound); any other
    /// failure is lasting.
    @MainActor static func readBinding() -> BindingRead {
        guard protectedDataAvailable else { return .sealed }
        let read = rawBindingRead()
        switch read.status {
        case errSecSuccess: return .stored(read.data)
        case errSecInteractionNotAllowed: return .sealed
        case errSecItemNotFound: return .stored(nil)
        default: return .lasting
        }
    }

    private static func rawBindingRead() -> (status: OSStatus, data: Data?) {
        #if DEBUG
        if let bindingReadForTesting { return bindingReadForTesting() }
        #endif
        return KeychainService.enrolledBiometricStateRead()
    }

    #if DEBUG
    /// A test's answer to whether a biometric can be evaluated.
    nonisolated(unsafe) static var canEvaluateForTesting: Bool?
    /// A test's answer to whether no biometric can be used, for a reason that lasts (item 278).
    nonisolated(unsafe) static var unusableForTesting: Bool?
    #endif

    /// How the unlock stands with the faces or fingers enrolled now, for Settings (item 278, full-18): the pad's comparison,
    /// changing nothing. Nil while no biometric can be evaluated: none is enrolled (`unusable` says so), or it is locked after
    /// failed tries, and then nothing can be compared.
    @MainActor static func standing() -> Verdict? {
        let context = LAContext()
        guard canEvaluateBiometrics(context) else { return nil }
        return compare(context)
    }

    /// The binding on record against the state `context` reports, after `canEvaluateBiometrics` succeeded on it.
    @MainActor private static func compare(_ context: LAContext) -> Verdict {
        switch readBinding() {
        case .sealed: .sealed
        case .lasting: .lasting
        case .stored(let data): verdict(stored: data, current: state(of: context))
        }
    }

    /// Whether a PIN screen turned the unlock off for changed faces or fingers, until the owner next moves its switch: Settings
    /// goes on saying so, where turning it on again would take whatever is enrolled by then (item 278, W17).
    nonisolated static var endedByNewFaces: Bool {
        get { UserDefaults.standard.bool(forKey: endedByNewFacesKey) }
        set { UserDefaults.standard.set(newValue, forKey: endedByNewFacesKey) }
    }
    nonisolated private static let endedByNewFacesKey = "com.malinois.unlock.endedByNewFaces"

    /// Settings' toggle (behind the PIN): on binds the unlock to the biometrics enrolled now; off clears the binding.
    /// With no state to read (nothing enrolled), or a Keychain write refused, the unlock turns on unbound, and the pad's
    /// first offer turns it off again with its caption: the safe direction.
    @MainActor static func setUnlock(_ on: Bool, settings: AppSettings) {
        if on, let state = currentState(), !state.isEmpty {
            KeychainService.recordEnrolledBiometricState(state)
        } else {
            KeychainService.clearEnrolledBiometricState()
        }
        endedByNewFaces = false
        settings.biometricUnlock = on
    }

    /// The pad's check before an offer, after `canEvaluateBiometrics` succeeded on `context`: bound, or the unlock
    /// turns off and the binding clears, with the verdict for the pad's caption. Off stays off until Settings, behind
    /// the PIN, turns it on again and binds it afresh. A read sealed for now, or failing for good, changes nothing: no
    /// offer, the setting on and the binding where it is (part 4 (b), (c)).
    @MainActor static func checkBeforeOffer(context: LAContext, settings: AppSettings) -> Verdict {
        let verdict = compare(context)
        if verdict == .changed || verdict == .unbound {
            settings.biometricUnlock = false   // off until Settings turns it on again (ADR 0056)
            endedByNewFaces = verdict == .changed
            KeychainService.clearEnrolledBiometricState()
        }
        return verdict
    }
}

/// A pad's biometric request as its one retry sees it (part 4): whether one is out, and its end.
@MainActor
protocol BiometricRequesting: AnyObject {
    var isOut: Bool { get }
    func cancel()
}

/// The one retry of a pad whose binding's read was sealed for now (BACKLOG 265's group 6, part 4 (b)): this pad's
/// alone, run once when the phone's protected data becomes available while the pad is still up, or at once if it
/// already is when the pad listens. A key, a cancel, the pad gone, another gate or the background drops it; an offer
/// already out is never cancelled for it.
@MainActor
final class SealedReadRetry {
    /// Pure (unit-tested): whether the retry runs: only while still waiting (no key, cancel, departure, background or
    /// other gate since), not yet retried, with the protected data available and no offer out.
    nonisolated static func mayRetry(waiting: Bool, alreadyRetried: Bool, protectedDataAvailable: Bool,
                                     offerOut: Bool) -> Bool {
        waiting && !alreadyRetried && protectedDataAvailable && !offerOut
    }

    private var waiting = false
    private var retried = false

    /// A sealed read: the pad waits for the protected data, unless its one retry was spent.
    func arm() { if !retried { waiting = true } }

    /// A key, a cancel, the pad gone, another gate or the background: no retry.
    func drop() { waiting = false }

    /// The protected data's notice: the one retry, when the rule allows, through `retry`, which reads every gate again.
    func protectedDataAvailable(request: BiometricRequesting, available: Bool, retry: () -> Void) {
        guard Self.mayRetry(waiting: waiting, alreadyRetried: retried, protectedDataAvailable: available,
                            offerOut: request.isOut) else { return }
        retried = true
        waiting = false
        retry()
    }

    /// The pad starts listening after a sealed read: the data already available, the retry at once.
    func listen(request: BiometricRequesting, available: Bool, retry: () -> Void) {
        protectedDataAvailable(request: request, available: available, retry: retry)
    }
}

/// The pad's one biometric request at a time (item 153's MAL-12): a success opens the screen only while the request
/// that asked for it is still the current one. A newer request, the pad going away or the app going to the background
/// ends it, so a late answer to an earlier request cannot open a screen asked for later. Like `PINRecoveryView`'s
/// `requestID`. Unit-tested.
@MainActor
final class BiometricRequest: BiometricRequesting {
    private var current: UUID?
    private var context: LAContext?

    /// Whether a request is out.
    var isOut: Bool { current != nil }

    /// Starts a request for `context`, ending any earlier one; returns its token.
    func begin(_ context: LAContext) -> UUID {
        cancel()
        let id = UUID()
        current = id
        self.context = context
        return id
    }

    /// Ends the current request: its answer, when it comes, is ignored, and its sheet is ended.
    func cancel() {
        #if DEBUG
        if current != nil { PINScreenAuthentication.requestsEndedForTesting += 1 }
        #endif
        current = nil
        context?.invalidate()
        context = nil
    }

    /// Whether `id`'s answer counts: true once, for the current request, which it ends.
    func finish(_ id: UUID) -> Bool {
        guard current == id else { return false }
        current = nil
        context = nil
        return true
    }
}
