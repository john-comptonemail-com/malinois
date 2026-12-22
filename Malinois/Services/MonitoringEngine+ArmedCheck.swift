//
//  MonitoringEngine+ArmedCheck.swift
//  Malinois
//
//  ADR 0100 (BACKLOG item 248's first everyday item, round k): every five minutes while armed, on every tier, Malinois
//  tries again what failed, counts a connection seen later, and notes when it last ran. Kept apart from
//  MonitoringEngine.swift, which sits near the lint size limits.
//

import Foundation

/// The owner's ARM tap's iCloud checks under way (BACKLOG 276's mythos-16): the arm's alert setup, from the tap, and its
/// test save, from the account lookup's answer. Its generation is the arm's alert setup's, so a later arm's checks are
/// never taken for an earlier one's. The arming list says "Checking iCloud…" while either is out.
struct ArmICloudChecks: Equatable {
    let generation: Int
    var setupOut = true
    var saveOut = false
    var out: Bool { setupOut || saveOut }
}

extension MonitoringEngine {

    /// The check, on the heartbeat's timer from go-live to the disarm, on every tier (ADR 0100's decision 1). It backs
    /// up the instant triggers (a returning connection, the app coming forward, a launch, the Event Log) and replaces
    /// none.
    func runArmedCheck() {
        guard sessionPhase.sensorsRunning else { return }
        noteMonitoringRan()                          // decision 5: the next launch's record of a stop starts here
        noteVolumeWhileArmed()                       // before the test for a network (BACKLOG 265's group 6, part 8)
        guard connectivity.observedOnline else { return }
        connectionSeenWhileArmed = true              // decision 4: a path seen at any time in the armed session
        sweepIfSomethingWaits()                      // decision 2: a waiting upload, at most one sweep at a time
        if alertSetupOwed { refreshAlertSetup() }    // decision 3: only a setup that failed
    }

    /// Sets the account's alert subscriptions up again when they are wanted, and notes whether that setup is still owed
    /// (ADR 0100's decision 3); with the alerts off, notes that nothing is (GPT-6-m4.1). A returning connection asks for
    /// it, and the check while a setup is owed. The callback
    /// holds the engine weakly, and the task the cloud object and, weakly, the engine: built inside the task, the
    /// callback's weak hold would sit under a strong one (Xcode 27.2's warning).
    func refreshAlertSetup() {
        guard alertSubscriptionWanted else {
            // Nothing is owed with the alerts off: an "off" that landed after an arm's setup stood down (GPT-6-m4.1).
            noteAlertSetup(beginAlertSetup(), nothingOwed: true)
            return
        }
        let stillWanted: @MainActor () -> Bool = { [weak self] in self?.alertSubscriptionWanted ?? false }
        let generation = beginAlertSetup()
        Task { [cloud, weak self] in
            let nothingOwed = await cloud.refreshSubscription(stillWanted: stillWanted)
            self?.noteAlertSetup(generation, nothingOwed: nothingOwed)
        }
    }

    /// The owner's alerts switch, changed for the account from Settings (`CloudExfiltrator.setCrossDeviceAlerts`). A
    /// change that lands answers for the alert setup: nothing is owed, as an "on" saved every subscription and an "off"
    /// wants none, so an arm's setup that the change made stand down, answering later, is set aside (GPT-6-m5.6). One
    /// that fails answers nothing, so an "off" that failed while an arm began stays owed (GPT-6-m4.1).
    func changeCrossDeviceAlerts(_ enabled: Bool) async -> Bool {
        let landed = await cloud.setCrossDeviceAlerts(enabled)
        if landed { noteAlertSetup(beginAlertSetup(), nothingOwed: true) }
        return landed
    }

    /// A new alert setup begins: its generation, the newest (gpt-6.2-astra-m.15).
    func beginAlertSetup() -> Int {
        alertSetupGeneration += 1
        return alertSetupGeneration
    }

    /// An alert setup's answer, noted unless a setup begun after it has already answered: an older setup that finishes
    /// later never writes over a newer one's answer (gpt-6.2-astra-m.15), and a newer one that gave no answer (a test
    /// that never reached the setup) silences nothing (GPT-6-m2.3).
    func noteAlertSetup(_ generation: Int, nothingOwed: Bool) {
        guard generation > alertSetupAnsweredGeneration else { return }
        alertSetupAnsweredGeneration = generation
        alertSetupOwed = !nothingOwed
    }

    // MARK: - The ARM tap's iCloud checks, for the arming list (BACKLOG 276's mythos-16)

    /// The arm's alert setup answered (nothing owed or owed: either way, no longer out). Its warm-up is over, so a tap
    /// whose account lookup made no save can no longer make one: no longer counted across arms (BACKLOG 276's f5v1).
    func noteArmICloudSetupAnswered(_ generation: Int) {
        if !armICloudSavesMade.contains(generation) { armICloudSavesOut.remove(generation) }
        guard armICloudChecks?.generation == generation else { return }
        armICloudChecks?.setupOut = false
    }

    /// The arm's test save is out (`out`), from the account lookup's answer, or answered: for its own arm's checks, and,
    /// whatever arm is the current one, among the saves out across arms (BACKLOG 276's f5w1), where the tap has counted
    /// since its lookup began (f5v1).
    func noteArmICloudSaveCheck(_ generation: Int, out: Bool) {
        if out { armICloudSavesOut.insert(generation) } else { armICloudSavesOut.remove(generation) }
        if !out { armICloudSavesMade.remove(generation) }
        guard armICloudChecks?.generation == generation else { return }
        armICloudChecks?.saveOut = out
    }

    // MARK: - When monitoring last ran (decision 5)

    /// Where the check saves when monitoring last ran, beside the armed marker; the disarm and the next launch's
    /// recovery clear it with the marker.
    nonisolated static let armedLastRanKey = "com.malinois.armedSession.lastRan"

    func noteMonitoringRan(now: Date = Date()) {
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.armedLastRanKey)
    }

    func clearMonitoringRan() {
        UserDefaults.standard.removeObject(forKey: Self.armedLastRanKey)
    }

    /// Reads and clears the saved time: nil when none was saved, as for a session armed under a version before 1.14, and
    /// when it is not a finite time, which no path writes: the interruption's record then has real times, which the log
    /// can save.
    func consumeMonitoringRan() -> Date? {
        defer { clearMonitoringRan() }
        return (UserDefaults.standard.object(forKey: Self.armedLastRanKey) as? Double)
            .flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }
    }

    /// When the armed session `session` last left a record of this phone's in the log: the latest start or end among
    /// them, a capture's end included (monitoring ran until then). Nil for no session, as for one armed before 1.14.
    /// A removal's "removed to make room" entries, Pro's and the one of the session's own records (ADR 0114), name the
    /// session they were made in but can be written at a later launch, so they are left out: they say nothing of when
    /// monitoring ran.
    func armedSessionsNewestRecord(_ session: String) -> Date? {
        guard session != Event.noArmedSession else { return nil }
        return eventStore.events.lazy
            .filter { $0.armedSession == session && !$0.isMirrored && $0.stateChange != "unsyncedRemoved"
                && $0.stateChange != Event.sessionRecordsRemovedKind }
            .map { max($0.startDate, $0.endDate) }.max()
    }

    /// Pure (unit-tested through the launch): the times of the next launch's record of a restart or a kill (ADR 0100's
    /// decision 5). Its start is the latest of when the check last saw monitoring run and the armed session's newest
    /// record; its end the phone's start-up time after a restart, otherwise `now`, its writing. With neither time known
    /// (an earlier build's marker) both are `now`, as before. No time is later than `now`, and the end is never before
    /// the start: every time here is the phone's clock's, which can be set back.
    nonisolated static func stopRecordTimes(cause: InterruptionCause?, lastRan: Date?, sessionsNewest: Date?,
                                            startedUp: Date?, now: Date) -> (start: Date, end: Date) {
        guard let ran = [lastRan, sessionsNewest].compactMap({ $0 }).max() else { return (now, now) }
        let start = min(ran, now)
        guard cause == .rebooted, let startedUp else { return (start, now) }
        return (start, min(max(startedUp, start), now))
    }
}
