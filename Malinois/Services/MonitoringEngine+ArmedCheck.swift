//
//  MonitoringEngine+ArmedCheck.swift
//  Malinois
//
//  ADR 0100: every five minutes while armed, on every tier, Malinois
//  tries again what failed, a save of the event log included, counts a connection seen later, and notes when
//  it last ran. Kept apart from MonitoringEngine.swift, which sat near the lint size limits.
//

import Foundation

/// The owner's ARM tap's iCloud checks under way: the arm's alert setup, from the tap, and its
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
        guard isLive else { return }
        // Decision 5: the next launch's record of a stop starts here. Off the screen nothing ran.
        if !outages.appAway { saved.monitoringRan() }
        tryAgain(TryAgain.onThisPhone)               // decision 6: with or without a network, before an entry of its own
        noteVolumeWhileArmed()                       // before the test for a network
        noteStorageWhileArmed()                      // as is storage
        lookAtVisionsPictures()                      // and a camera that gives none any more
        guard connectivity.observedOnline else { return }
        tally.connectionSeen = true                  // decision 4: a path seen at any time in the armed session
        // Decisions 2 and 3; what waits, less often while iCloud turns all of it down (ADR 0137).
        tryAgain(cloudCoordinator.checkWait.mayBegin() ? [.waitingUploads, .alertSetup] : [.alertSetup])
        lookAtTheAlerts(.armedCheck)                 // after the setup that is still to be done
    }

    /// Sets the account's alert subscriptions up again when they are wanted, and notes whether that setup is still owed
    /// (ADR 0100's decision 3); with the alerts off, notes that nothing is. A returning connection asks for
    /// it, and the check while a setup is owed. The callback
    /// holds the engine weakly, and the task the cloud object and, weakly, the engine: built inside the task, the
    /// callback's weak hold would sit under a strong one (Xcode 27.2's warning). A run of uploads that needs the alerts first gives its `lease`;
    /// answers the setup, for whoever waits for its end.
    @discardableResult
    func refreshAlertSetup(under lease: CloudEnrollment.Lease? = nil) -> Task<Void, Never>? {
        guard alertSubscriptionWanted else {
            // Nothing is owed with the alerts off: an "off" that landed after an arm's setup stood down.
            noteAlertSetup(beginAlertSetup(), nothingOwed: true)
            return nil
        }
        let stillWanted: @MainActor () -> Bool = { [weak self] in self?.alertSubscriptionWanted ?? false }
        let generation = beginAlertSetup()
        return Task { [cloud, weak self] in
            let nothingOwed = await cloud.refreshSubscription(under: lease, stillWanted: stillWanted)
            self?.noteAlertSetup(generation, nothingOwed: nothingOwed)
        }
    }

    /// The owner's alerts switch, changed for the account from Settings (`CloudExfiltrator.setCrossDeviceAlerts`). A
    /// change that lands answers for the alert setup: nothing is owed, as an "on" saved every subscription and an "off"
    /// wants none, so an arm's setup that the change made stand down, answering later, is set aside. One
    /// that fails answers nothing, so an "off" that failed while an arm began stays owed.
    func changeCrossDeviceAlerts(_ enabled: Bool) async -> Bool {
        let landed = await cloud.setCrossDeviceAlerts(enabled)
        if landed { noteAlertSetup(beginAlertSetup(), nothingOwed: true) }
        return landed
    }

    /// A new alert setup begins: its generation, the newest.
    func beginAlertSetup() -> Int {
        alertSetupGeneration += 1
        cloudCoordinator.alertsLook.lastChange = lapseNow
        return alertSetupGeneration
    }

    /// An alert setup's answer, noted unless a setup begun after it has already answered: an older setup that finishes
    /// later never writes over a newer one's answer, and a newer one that gave no answer (a test
    /// that never reached the setup) silences nothing.
    func noteAlertSetup(_ generation: Int, nothingOwed: Bool) {
        if nothingOwed { cloudCoordinator.alertsLook.lastDone = lapseNow }
        guard generation > alertSetupAnsweredGeneration else { return }
        alertSetupAnsweredGeneration = generation
        alertSetupOwed = !nothingOwed
        cloudCoordinator.alertsLook.lastChange = lapseNow
        if nothingOwed { cloudCoordinator.alertsLook.off = nil }   // they are there again, or not wanted any more
    }

    // MARK: - The ARM tap's iCloud checks, for the arming list

    /// The arm's alert setup answered (nothing owed or owed: either way, no longer out). Its warm-up is over, so a tap
    /// whose account lookup made no save can no longer make one: no longer counted across arms.
    func noteArmICloudSetupAnswered(_ generation: Int) {
        if !armICloudSavesMade.contains(generation) { armICloudSavesOut.remove(generation) }
        guard armICloudChecks?.generation == generation else { return }
        armICloudChecks?.setupOut = false
    }

    /// The arm's test save is out (`out`), from the account lookup's answer, or answered: for its own arm's checks, and,
    /// whatever arm is the current one, among the saves out across arms, where the tap has counted
    /// since its lookup began. `failed`: iCloud was silent or refused it (`ArmCheckAnswer.failedUnnamed`), which this arm's list says.
    func noteArmICloudSaveCheck(_ generation: Int, out: Bool, failed: Bool = false) {
        if out { armICloudSavesOut.insert(generation) } else { armICloudSavesOut.remove(generation) }
        if !out { armICloudSavesMade.remove(generation) }
        guard armICloudChecks?.generation == generation else { return }
        if failed { iCloudCheckFailedAtArm = true }   // before the list stops saying "Checking iCloud…"
        armICloudChecks?.saveOut = out
    }

    // MARK: - When monitoring last ran (ADR 0100's decision 5)

    /// When the armed session `session` last left a record of this phone's in the log: the latest start or end among
    /// them, a capture's end included (monitoring ran until then). Nil for no session, as for one armed before 1.14.
    /// A removal's "removed to make room" entries, of what was not backed up and of the session's own records (ADR 0114), name the
    /// session they were made in but can be written at a later launch, so they are left out (`StatusKind.Marks.writtenLater`):
    /// they say nothing of when monitoring ran.
    func armedSessionsNewestRecord(_ session: String) -> Date? {
        guard session != Event.noArmedSession else { return nil }
        return eventStore.events.lazy
            .filter { $0.armedSession == session && !$0.isMirrored && $0.statusLine?.marks.contains(.writtenLater) != true }
            .map { max($0.startDate, $0.endDate) }.max()
    }

    /// Pure (unit-tested through the launch): the times of the next launch's record of a restart or a kill (ADR 0100's
    /// decision 5). Its start is the latest of when the check last saw monitoring run and the armed session's newest
    /// record, or a departure's time in place of both (`writeTheStop`); its end the phone's start-up time after a restart,
    /// otherwise `now`, its writing. With neither time known (an earlier build's marker) both are `now`, as before. No time is
    /// later than `now`, and the end is never before the start: every time here is the phone's clock's, which can be set back.
    nonisolated static func stopRecordTimes(cause: InterruptionCause?, lastRan: Date?, sessionsNewest: Date?,
                                            startedUp: Date?, now: Date) -> (start: Date, end: Date) {
        guard let ran = [lastRan, sessionsNewest].compactMap({ $0 }).max() else { return (now, now) }
        let start = min(ran, now)
        guard cause == .rebooted, let startedUp else { return (start, now) }
        return (start, min(max(startedUp, start), now))
    }
}
