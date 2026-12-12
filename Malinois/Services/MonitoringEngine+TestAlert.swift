//
//  MonitoringEngine+TestAlert.swift
//  Malinois
//
//  The test alert's button and its sending (BACKLOG item 248's round m; ADR 0102; the owner's rulings of 2026-11-20):
//  iCloud's part first, when it can go, then the watch's, whenever a real alert would reach the watch; the line under
//  the button says what went and why the rest did not. A test enters no event log, here or anywhere.
//

import Foundation

extension MonitoringEngine {
    /// The test alert's button, as the screens show it: from what the arm check reads, the link's answer for the watch,
    /// a test under way, the minute since the last began, and the alerts switch's change under way, which greys it on
    /// every screen that shows it (`TestAlert.availability`; GPT-6-m4.12).
    var testAlertAvailability: TestAlert.Availability {
        TestAlert.availability(armCheckInput, watchReady: testAlertWatchReady, sending: testAlertSending,
                               tooSoon: testAlertTooSoon(now: Date()), switchChanging: cloud.alertsChoiceChangeUnderWay)
    }

    /// The test's line as the screens show it: one that names a full iCloud is not shown while iCloud says there is no
    /// account, as Home and the arm check name none then; the line itself stays for the account's return (GPT-6-m5.4).
    var testAlertLineShown: String? {
        guard let line = testAlertLine else { return nil }
        return TestAlert.namesFullICloud(line) && ArmCheck.accountConfirmedAbsent(cloud.accountState) ? nil : line
    }

    /// Whether a paired watch running Malinois gets the watch's part now: the link's own answer (`WatchLink.canDeliver`).
    var testAlertWatchReady: Bool {
        #if DEBUG
        if let testAlertWatchReadyForTesting { return testAlertWatchReadyForTesting }
        #endif
        return WatchLink.shared.canDeliver
    }

    /// Whether another test must wait: this run's last start on the clock no setting moves, or, after a launch, the wall
    /// clock's time of the last, kept across launches (`TestAlert.tooSoon`).
    private func testAlertTooSoon(now: Date) -> Bool {
        TestAlert.tooSoon(sinceInThisRun: testAlertLastStart.map { Self.seconds(lapseNow - $0) },
                          lastWall: UserDefaults.standard.object(forKey: TestAlert.lastStartKey) as? Date, now: now)
    }

    /// The wall clock a test reads: `Date()`, or a test's stand-in.
    private var testAlertNow: Date {
        #if DEBUG
        if let testAlertNowForTesting { return testAlertNowForTesting() }
        #endif
        return Date()
    }

    nonisolated private static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// Sends a test alert (ADR 0102), when its button is ready, the iPhone is not armed and the alerts switch's change
    /// is not under way (the switch reads the owner's old choice until it lands: GPT-6-m3.11). The last test's line goes
    /// as it begins (GPT-6-m3.1). iCloud's part goes first when it can (`CloudExfiltrator.sendTestAlert`): its outcome
    /// notes a full iCloud as an upload's refusal does, and clears a full iCloud's refusal noted before it began when it
    /// goes through (ADR 0103); whether the alert setup is owed is noted as soon as the setup has answered, as an arm's
    /// is (GPT-6-m3.12). The watch's part follows iCloud's answer, whenever a real alert would reach the watch (the
    /// owner's (2), 2026-11-20), and the line names the time it went, not the tap's (GPT-6-m3.3).
    func sendTestAlert() async {
        guard state != .armed, !cloud.alertsChoiceChangeUnderWay,
              case .ready(let iCloudReason, _) = testAlertAvailability else { return }
        let started = testAlertNow
        let attempt = UUID()
        testAlertAttempt = attempt   // a countdown ends it for good (GPT-6-m2.8)
        testAlertSending = true
        testAlertLine = nil
        testAlertLastStart = lapseNow
        UserDefaults.standard.set(started, forKey: TestAlert.lastStartKey)
        let id = UUID()
        let outcome: TestAlert.ICloudOutcome
        if let iCloudReason {
            outcome = .notTried(iCloudReason)
        } else {
            let generation = beginAlertSetup()
            let refusalsBefore = cloudCoordinator.refusalsNoted
            outcome = await cloud.sendTestAlert(
                id: id, alertsWanted: { [weak self] in self?.testAlertMayGoOn(attempt) ?? false },
                setupAnswered: { [weak self] done in self?.noteAlertSetup(generation, nothingOwed: done) }).outcome
            noteTestAlertRefusal(outcome, begun: refusalsBefore)
        }
        // A countdown begun meanwhile ended the test, even one cancelled since, and its sending with it: no watch part,
        // and nothing of a newer test's is changed (gpt-6.2-astra-m.5, GPT-6-m2.8, m3.10).
        guard testAlertAttempt == attempt, testAlertPhaseAllowsIt else {
            if testAlertAttempt == attempt {
                testAlertSending = false
                testAlertLine = nil
            }
            // This iPhone's earlier test records go as at the ordinary end, where iCloud's part ran (ADR 0113).
            if iCloudReason == nil { await cloud.removeEarlierTestRecords(forTest: id) }
            return
        }
        // The watch's part is decided now, by the link as it is (gpt-6.2-astra-m.16), and before this iPhone's earlier
        // test records are removed (gpt-6.2-astra-m.17).
        let sentAt = testAlertNow
        let watchSent = testAlertWatchReady && entitlements.proActive && settings.notifyOtherDevices
        if watchSent { sendTestToWatch(WatchAlertMessage(kind: .test, eventID: id, at: sentAt)) }
        testAlertLine = TestAlert.line(iCloud: outcome, watchSent: watchSent, at: sentAt)
        // The send has ended; the earlier records' removal follows it, only where iCloud's part ran (GPT-6-m2.1, m2.9;
        // gemini-4-neon-m2.1, m2.8).
        testAlertSending = false
        if iCloudReason == nil { await cloud.removeEarlierTestRecords(forTest: id) }
    }

    /// Whether the arming has not gone past its first screen: a test runs from Settings or that screen, and stops once a
    /// countdown begins (gpt-6.2-astra-m.5).
    private var testAlertPhaseAllowsIt: Bool { state == .disarmed || state == .guidedAccessCheck }

    /// Whether the test `attempt` may go on, asked by iCloud's part after each wait: still this test (no countdown has
    /// ended it), the owner's switch on, and the arming not past its first screen (gpt-6.2-astra-m.5, GPT-6-m2.8).
    private func testAlertMayGoOn(_ attempt: UUID) -> Bool {
        testAlertAttempt == attempt && settings.notifyOtherDevices && testAlertPhaseAllowsIt
    }

    /// A test refused for a full iCloud sets the arm check's and Home's full-iCloud line, as an upload's refusal does
    /// (the owner's (3), 2026-11-20), for this run of the app: since 1.15 it is not saved across a launch, where the next
    /// ARM tap's check finds a full iCloud again (BACKLOG 265's group 3, part 3(c)). A test that goes through clears
    /// a full iCloud's refusal, and only that one, if none was noted since the test began (`begun`, the count then:
    /// GPT-6-m3.6): another refusal stays for the upload it is about (the second path inventory's D11). ADR 0103.
    private func noteTestAlertRefusal(_ outcome: TestAlert.ICloudOutcome, begun: Int) {
        switch outcome {
        case .full:
            cloudCoordinator.noteRefusal(quota: true)
        case .sent:
            cloudCoordinator.clearFullICloudRefusal(ifNoneSince: begun)
        default:
            break
        }
    }

    private func sendTestToWatch(_ message: WatchAlertMessage) {
        #if DEBUG
        if let testAlertWatchSendForTesting { testAlertWatchSendForTesting(message); return }
        #endif
        WatchLink.shared.send(message)
    }
}
