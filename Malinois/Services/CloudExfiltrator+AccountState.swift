//
//  CloudExfiltrator+AccountState.swift
//  Malinois
//
//  iOS's account status and the row it sets (1.16's feature 1, cut back; docs/design/home-icloud-pulls.md, part 2), apart
//  from CloudExfiltrator.swift, which sits at the strict-lint size limits. Only iOS's status check sets the state the
//  screens read; "temporarily unavailable" is a display state of its own, and requests go on as before. iCloud's error 36
//  asks iOS again and changes nothing else. The stored state stays on the class.
//

import CloudKit
import Foundation

extension CloudExfiltrator {

    /// Pure: whether `error` is iCloud's error 36 (`accountTemporarilyUnavailable`), or nests one.
    nonisolated static func iCloudAnswered36(_ error: Error) -> Bool {
        guard let ck = error as? CKError else { return false }
        if ck.code == .accountTemporarilyUnavailable { return true }
        return ck.partialErrorsByItemID?.values.contains { iCloudAnswered36($0) } ?? false
    }

    /// Asks iOS again when `error` is iCloud's error 36: only iOS's answer changes the row.
    func askIOSIfICloudAnswered36(_ error: Error) {
        if Self.iCloudAnswered36(error) { askIOSAgain() }
    }

    /// Reads iOS's account status and applies it (item 155's A2). Only the newest check's answer is applied, so an older
    /// one that answers late changes nothing (GPT-6-m6.3); an answer begun before the account's resolution was discarded
    /// is set aside once a lookup has named an account since (ADR 0039), even if a later lookup's "no account" has
    /// cleared that name (GPT-6-m7.7), and applied when only a lookup's own "no account" came between (m6.1). ADR 0104.
    func refreshAccountState() async {
        await checkAccountStatus(notingTransient: true, needsAnAnswer: false)
    }

    /// One status check. `notingTransient` false for one a naming lookup or error 36 asked for, which notes nothing for
    /// the sweep. With `needsAnAnswer`, a build with no container applies nothing. An answer set aside is followed by a
    /// fresh check unless a newer one runs.
    func checkAccountStatus(notingTransient: Bool, needsAnAnswer: Bool) async {
        newestStatusCheck += 1
        let check = newestStatusCheck
        let invalidations = accountInvalidations
        #if DEBUG
        if let accountStatusForTesting {
            applyAccountStatus(accountStatusForTesting, notingTransient: notingTransient)
            return
        }
        #endif
        runningStatusCheck = (check, invalidations)
        defer { if runningStatusCheck?.check == check { runningStatusCheck = nil } }
        do {
            guard let status = try await accountStatusAnswer() else {
                if !needsAnAnswer { applyAccountStatus(.noAccount) }   // no container
                return
            }
            guard statusAnswerApplies(check: check, invalidations: invalidations) else { return askAgainIfSetAside(check) }
            let state: AccountState
            switch status {
            case .available:            state = .available
            case .noAccount:            state = .noAccount
            case .restricted:           state = .restricted
            case .couldNotDetermine:    state = .error("could not determine")
            case .temporarilyUnavailable: state = .temporarilyUnavailable
            @unknown default:           state = .error("unknown")
            }
            applyAccountStatus(state, notingTransient: notingTransient)
        } catch {
            guard statusAnswerApplies(check: check, invalidations: invalidations) else { return askAgainIfSetAside(check) }
            // Error 36 thrown by the check shows the account needs attention and asks nothing more; the caller's choice of
            // noting a transient stands, as for an answer of "temporarily unavailable" (the end look's c3).
            if Self.iCloudAnswered36(error) {
                return applyAccountStatus(.temporarilyUnavailable, notingTransient: notingTransient)
            }
            // A status error, the deadline included, is a temporary answer: nothing is revoked (item 155's A2).
            applyAccountStatus(.error(error.localizedDescription), notingTransient: notingTransient)
        }
    }

    /// The newest check's answer set aside, a lookup having named an account after a discard since it began, is followed
    /// by a fresh check; an older check's is not, the newer one answering.
    func askAgainIfSetAside(_ check: Int) {
        guard check == newestStatusCheck else { return }
        askIOSAgain()
    }

    /// A check one of Malinois's own rules asks for (a naming lookup, error 36, an answer set aside), noting nothing for the
    /// sweep. In a test that stands in the lookup and not iOS's status, none is asked (Debug only), so the Simulator's
    /// container is not made for it and no check takes an answer the test gives another.
    func askIOSAgain() {
        #if DEBUG
        if accountIdentityForTesting != nil, accountStatusForTesting == nil, accountStatusAnswerForTesting == nil { return }
        #endif
        Task { [weak self] in await self?.checkAccountStatus(notingTransient: false, needsAnAnswer: true) }
    }

    /// The status check a naming lookup asks for while iOS's answer is not "available": it joins the running check only
    /// while that check's answer can still apply, else starts one.
    func askIOSAfterNaming() {
        if let running = runningStatusCheck, statusAnswerApplies(check: running.check, invalidations: running.invalidations) {
            return
        }
        askIOSAgain()
    }

    /// Whether a status check's answer still applies when it comes: only the newest check's does, and not one begun
    /// before the account's resolution was discarded if a lookup has named an account since (ADR 0039), even if a later
    /// lookup's "no account" has cleared that name (GPT-6-m7.7). A lookup's own "no account" alone leaves the answer to
    /// apply (GPT-6-m6.1). `invalidations` is the count when the check began.
    func statusAnswerApplies(check: Int, invalidations: Int) -> Bool {
        check == newestStatusCheck && namedAtInvalidation <= invalidations
    }

    /// iOS's account status: the container's answer within its deadline, or a test's; nil with no container.
    func accountStatusAnswer() async throws -> CKAccountStatus? {
        #if DEBUG
        if let accountStatusAnswerForTesting { return try await accountStatusAnswerForTesting() }
        #endif
        guard let ask = accountStatusQuestion() else { return nil }
        return try await Self.awaitWithDeadline(
            Self.accountStatusDeadline,
            onDeadline: { Log.cloud.error("accountStatus stalled past \(Self.accountStatusDeadline, privacy: .public)s — treating as an error state") },
            timeoutError: CKError(.networkFailure),
            start: ask)
    }

    /// The question to iOS, or a test's in its place; nil with no container.
    private func accountStatusQuestion() -> ((@escaping @Sendable (Result<CKAccountStatus, Error>) -> Void) -> Void)? {
        #if DEBUG
        if let accountStatusAskForTesting { return accountStatusAskForTesting }
        #endif
        guard let container else { return nil }
        return { resume in
            container.accountStatus { status, error in
                if let error { resume(.failure(error)) } else { resume(.success(status)) }
            }
        }
    }

    #if DEBUG
    /// Test-only (BACKLOG 290, the audit's 13, 16, 18 and 195): what every limit that `awaitWithDeadline` waits is multiplied by, and
    /// both of `awaitWithStallDeadline`'s. At 0.05 a limit of 20 s is 1 s and one of 600 s is 30 s, so a test need not wait the real
    /// time and still tells one limit from another, which it couldn't if it put a limit of its own in their place. Set on the main
    /// thread only, and back to 1 in tearDown.
    nonisolated(unsafe) static var deadlineScaleForTesting: Double = 1
    #endif

    /// Whether one test alert's iCloud part met error 36 at any step (Q8 A): read before each reply is reduced to a yes or
    /// a no. CloudKit's blocks can note it on their own queue: behind a lock.
    final class ThirtySixSeen: @unchecked Sendable {
        private let lock = NSLock()
        private var seen = false

        func note(_ error: Error) {
            guard CloudExfiltrator.iCloudAnswered36(error) else { return }
            lock.withLock { seen = true }
        }

        var met: Bool { lock.withLock { seen } }
    }

    /// A test alert's iCloud part that met error 36 (Q8 A, the owner, 2026-12-13): not sent, in Q2's approved words.
    static var attentionTest: TestAlert.ICloudOutcome { .notTried(AccountState.temporarilyUnavailable.displayName) }
}
