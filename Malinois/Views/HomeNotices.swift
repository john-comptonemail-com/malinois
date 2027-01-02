//
//  HomeNotices.swift
//  Malinois
//
//  Orange lines among Home's notices, each with its words, its symbol and when it shows in one place: events that were never saved, an event
//  log that was set aside, iCloud's alerts found off, and new events that aren't signed. `HomeView` shows whatever `HomeNotice.now` names,
//  and the last by itself.
//

import SwiftUI

enum HomeNotice: Hashable, Sendable {
    /// The event log has an entry of this iPhone's own that says so, and nobody has read it.
    case eventsNotSaved
    /// Set-aside logs are kept, so many. `partsNotRead`: how many parts of the one log couldn't be read, where the rest is back in the event log. Nil
    /// where that isn't known.
    case logsSetAside(Int, partsNotRead: Int?)
    /// Cross-device alerts is on here, and iCloud has none set up; `some`: it has one of the two (`MonitoringEngine.alertsFoundOff`).
    case alertsOff(some: Bool)
    /// This iPhone has no signing key that Apple has certified, and a request for one has failed (`EventStore.newEventsWaitForAKey`). Home has
    /// it behind those on evidence that is gone.
    case newEventsNotSigned
    /// New events can't be signed on this iPhone, and no connection would help (`EventStore.newEventsCannotBeSigned`). In the same place.
    case newEventsCannotBeSigned

    /// What Home says now, in this order.
    /// - Parameters:
    ///   - log: the event log.
    ///   - seen: the records somebody with the PIN has seen; nil while that is not known, and then nothing is said of the log's entries.
    ///   - logsSetAside: how many set-aside logs are kept, whichever launch set them aside.
    ///   - partsNotRead: how many parts of the one log couldn't be read, where the rest is back in the event log; nil where that isn't known.
    ///   - alertsOff: whether iCloud's alerts were found off, true where one of the two was; nil where nothing says so.
    static func now(log: [Event], seen: Set<UUID>?, logsSetAside: Int, partsNotRead: Int? = nil, alertsOff: Bool? = nil) -> [HomeNotice] {
        var notices: [HomeNotice] = []
        // Another device's entry, and one that came back from iCloud, tell of another time.
        if let seen, log.contains(where: { $0.stateChange == StatusKind.Fixed.eventsNotSaved.rawValue && !$0.isMirrored && !seen.contains($0.id) }) {
            notices.append(.eventsNotSaved)
        }
        if logsSetAside > 0 { notices.append(.logsSetAside(logsSetAside, partsNotRead: partsNotRead)) }
        if let alertsOff { notices.append(.alertsOff(some: alertsOff)) }
        return notices
    }

    var words: String {
        switch self {
        case .eventsNotSaved:
            "Some earlier events couldn't be saved and may be missing from the log. This iPhone's storage may have been full."   // no night: it can be read nights later
        case .logsSetAside(1, let parts?) where parts > 0:
            "Malinois couldn't read \(parts) part\(parts == 1 ? "" : "s") of the event log, and entries may be missing there. What it could read is kept. "
                + "The log as it was is at the top of the Event Log."
        case .logsSetAside(let count, _): SetAsideLogWords.home(of: count)
        case .alertsOff(let some):
            (some ? "Some iCloud alerts" : "iCloud alerts") + " are off, though Cross-device alerts is on here. Another of your devices may have turned them off. "
                + "When you arm this iPhone, Malinois tries to turn them on again."
        case .newEventsNotSigned:
            "New events aren't signed yet. Connect to the internet and open Malinois again, so that Apple can certify this iPhone's signing key."
        case .newEventsCannotBeSigned:
            "New events can't be signed on this iPhone, so they are shared without the signed evidence ZIP."
        }
    }

    /// Events never saved and alerts off: the symbol that the entry on it has in the Event Log.
    var symbol: String {
        switch self {
        case .eventsNotSaved, .logsSetAside: "externaldrive.badge.exclamationmark"
        case .alertsOff: "bell.slash"
        case .newEventsNotSigned, .newEventsCannotBeSigned: "signature"
        }
    }
}

/// One of them on Home, like the notices beside it.
struct HomeNoticeLine: View {
    let notice: HomeNotice

    var body: some View {
        Label(notice.words, systemImage: notice.symbol)
            .font(.caption2)
            .foregroundStyle(.orange)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
            .reportedOnScreen(notice.words)
    }
}
