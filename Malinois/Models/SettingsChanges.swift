//
//  SettingsChanges.swift
//  Malinois
//
//  The changes made in Settings that iCloud or iOS answers later:
//  which are under way, and what each came to. The engine keeps them, so a change goes on, once, whatever
//  the owner does meanwhile, and its result waits until it has been on screen. iOS ending Malinois loses both, as ever.
//

import Foundation

/// The four changes of Settings that take time: which are under way, and each one's result until the owner has seen it.
struct SettingsChanges: Equatable {
    enum Change: Hashable {
        /// Verify iCloud access.
        case verify
        /// iCloud backup, turned off after the device check, or on at once.
        case backup
        /// Cross-device alerts, on or off.
        case alerts
        /// "Free up iCloud space".
        case cleanUp
    }

    /// What a change came to, in words, and whether they have been on screen.
    struct Result: Equatable {
        let line: String
        /// Whether the change failed, or part of it.
        var failed = false
        var seen = false
        /// Said at the top of the iCloud page, where it can't be missed: it failed while that page was not open, or was never
        /// scrolled to. One that comes while the page is open stands beside its control.
        var atTheTop = false
    }

    private(set) var running: Set<Change> = []
    private(set) var results: [Change: Result] = [:]
    /// Whether Settings is open: a change of the alerts that lands while it is not is put on the record at once.
    private(set) var settingsOpen = false
    /// Whether its iCloud page is, where the changes are made and their failures said.
    private(set) var iCloudPageOpen = false
    /// Whether Settings has been told to close since it opened. It may stay on the screen for a moment, and nobody reads what
    /// comes in it then.
    private(set) var toldToClose = false

    /// What the changes that failed came to, those not yet on screen: the overview's "Last change failed".
    var unseenFailures: [String] { Self.order.compactMap { results[$0] }.filter { $0.failed && !$0.seen }.map(\.line) }

    /// The failures said at the top of the iCloud page, in one order.
    var failuresAtTheTop: [Change] { Self.order.filter { results[$0]?.atTheTop == true } }

    /// Those with a result to say; Verify's is said under its button, which the page's own heading leads to.
    private static let order: [Change] = [.backup, .alerts, .cleanUp]

    func isRunning(_ change: Change) -> Bool { running.contains(change) }

    /// Whether what `change` came to is a failure: its line warns.
    func failed(_ change: Change) -> Bool { results[change]?.failed == true }

    /// What `change` came to, for Settings to show; nil while there is nothing to say.
    func line(_ change: Change) -> String? { results[change]?.line }

    /// The same beside its control: nil too while the top of the page says it.
    func lineBesideItsControl(_ change: Change) -> String? { results[change].flatMap { $0.atTheTop ? nil : $0.line } }

    /// Begins `change`, and its earlier result goes. False while it is under way: it is not begun twice.
    mutating func begin(_ change: Change) -> Bool {
        guard running.insert(change).inserted else { return false }
        results[change] = nil
        return true
    }

    /// `change` has ended. `line`: what to say of it; nil where the screen shows it already (a switch that moved).
    mutating func finish(_ change: Change, line: String?, failed: Bool) {
        running.remove(change)
        results[change] = line.map { Result(line: $0, failed: failed, atTheTop: failed && !iCloudPageOpen) }
    }

    mutating func iCloudPageOpened() { iCloudPageOpen = true }

    /// The iCloud page has closed: a failure that was further down it than was shown goes to its top, for the next time.
    mutating func iCloudPageClosed() {
        iCloudPageOpen = false
        for change in Self.order where results[change]?.failed == true && results[change]?.seen == false {
            results[change]?.atTheTop = true
        }
    }

    /// The result of `change` has been on screen; not once Settings has been told to close, so that it waits for the next time.
    mutating func saw(_ change: Change) {
        guard !toldToClose else { return }
        results[change]?.seen = true
    }

    /// The result of `change` is no longer true.
    mutating func forget(_ change: Change) { results[change] = nil }

    mutating func settingsOpened() {
        settingsOpen = true
        toldToClose = false
    }

    /// Settings has been told to close, by Done or because Malinois left the screen: nothing counts as seen from then on, until
    /// it is opened again. Of a swipe nobody hears before Settings has gone.
    mutating func settingsToldToClose() { toldToClose = true }

    /// Settings has closed: the results that were on screen go; one that never was waits for the next time.
    mutating func settingsClosed() {
        settingsOpen = false
        iCloudPageClosed()   // with Settings, whichever of the two iOS tells first
        results = results.filter { !$0.value.seen }
    }

    // MARK: - The words

    static let backupStillOffLine = "iCloud backup is still off: it can be changed only while disarmed."
    static let backupStillOnLine = "iCloud backup is still on: it can be changed only while disarmed."
    static let backupNotConfirmedLine = "iCloud backup is still on: turning it off needs Face ID, Touch ID or your passcode, with Guided Access ended."
    /// Where no account is verified, the switch is this iPhone's own: the device check declined, and what iOS asks
    /// it for.
    static let alertsStillOnLine = "Cross-device alerts are still on: turning them off needs Face ID, Touch ID or your passcode, with Guided Access ended."
    static let alertsOffHereReason = "Turn off Cross-device alerts on this iPhone"
    static let alertsNotConfirmedLine = "iCloud could not confirm the change. Your local preference is unchanged; retry after verifying iCloud access and ending Guided Access. Turning alerts off requires device authentication. A failed cloud request may have changed some subscriptions."
    /// While a clean-up is under way.
    static let deletingLine = "Deleting…"

    /// What Settings says once a purge has run: the events of which iCloud deleted a full photo or clip, as the Event Log's
    /// entry counts them, a name already gone counting for none; when part failed, that count with the failure's words,
    /// or the failure's words alone when nothing was confirmed deleted (ADR 0117).
    static let nothingDeleted = "Nothing was deleted. The last 30 days always stay. If iCloud is full, make room in iOS Settings → your name → iCloud."

    static func purgeNote(_ result: CloudExfiltrator.CloudPurgeResult) -> String {
        let deleted = "Deleted full media from \(result.eventsDeleted) event(s)."
        let failed = "Some records couldn't be deleted - check iCloud and try again."
        guard result.failed else { return result.eventsDeleted > 0 ? deleted : nothingDeleted }
        return result.eventsDeleted > 0 ? deleted + " " + failed : failed
    }
}
