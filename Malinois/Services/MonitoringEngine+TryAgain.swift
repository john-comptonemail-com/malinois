//
//  MonitoringEngine+TryAgain.swift
//  Malinois
//
//  What failed and is tried again at the five-minute check while armed and at each return to the screen (ADR 0100): one list, in one
//  order, and one function that both places ask. Each place decides when it asks, and for what.
//

import Foundation

/// One thing that Malinois tries again after it failed. The cases stand in the order in which they are tried: what this iPhone keeps
/// for itself first, since it needs no network and a sending may need what it saves, then what goes to iCloud.
enum TryAgain: CaseIterable {
    /// The lines of records that could not be written, before the log's save, which needs more room (ADR 0140).
    case missedLines
    /// A failed save of the event log (ADR 0100's decision 6).
    case logSave
    /// A failed save of the file that says which iCloud account each event belongs to (`CloudEnrollment.saveWhatIsOwed`; ADR 0076). Closed
    /// before it is saved, Malinois no longer knows whose the event is, and the event stays on this iPhone.
    case accountNote
    /// A failed save of what was read (`EventStore.saveSeenIDs`): the next start would count it as new.
    case seenMark
    /// The uploads that wait: a round of them, only where something waits for one (decision 2).
    case waitingUploads
    /// The same round, begun also where nothing seems to wait: it asks whose account is signed in, and acts on a reset of iCloud's
    /// protected data that was noticed since the last one.
    case uploadRound
    /// An alert setup that failed (decision 3). One that succeeded is left alone.
    case alertSetup

    /// What needs no network. Both places ask for all of it before they write an entry of their own, so that no entry comes between a
    /// failed save and its second try.
    static let onThisPhone: Set<TryAgain> = [.missedLines, .logSave, .accountNote, .seenMark]

    /// `these`, in the order in which they are tried.
    static func inOrder(_ these: Set<TryAgain>) -> [TryAgain] { allCases.filter(these.contains) }
}

extension MonitoringEngine {
    /// Tries `these` again now, each once, in the list's order whatever the caller names first. Nothing here asks whether the time is right:
    /// whether there is a network, and whether a round of uploads may begin yet, is the caller's to say.
    func tryAgain(_ these: Set<TryAgain>) {
        for one in TryAgain.inOrder(these) {
            switch one {
            case .missedLines: eventStore.tryMissedLinesAgain()
            case .logSave: eventStore.tryAFailedSaveAgain()
            case .accountNote: if cloud.enrollment.saveWhatIsOwed() { sweepIfSomethingWaits() }   // now what waits can go for certain
            case .seenMark: eventStore.trySeenMarkAgain()
            case .waitingUploads: sweepIfSomethingWaits()   // at most one round at a time
            case .uploadRound: Task { await retryPendingSync() }
            case .alertSetup: if alertSetupOwed { refreshAlertSetup() }
            }
        }
    }
}
