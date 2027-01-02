What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# OpenAI Codex (GPT-6) · November 23, 2026

**Independent review of Malinois 1.14 (92), snapshot 42c2924.** I built a scratch copy with Xcode 27.2 and ran five new XCTest probes on a dedicated iPhone 17 Pro simulator running iOS 27.0. A pass means the probe reproduced the behavior described below. I granted no simulator permissions and deleted the simulator afterward.

```text
Run 1 — selected tests
Item248RoundLTests/testCodexVisionEnabledWithoutCapture
Item248RoundLTests/testCodexTwoTestAlertsLookAlike
Item248RoundNTests/testCodexOnePhonesDisarmHidesItsStillArmedTwin
Item52HeartbeatTests/testCodexCheckMarksMonitoringDuringAnOpenLapse
Executed 4 tests, with 0 failures (0 unexpected) in 1.119 (1.123) seconds
** TEST SUCCEEDED **

Run 2 — selected test
Item144MotionStallTests/testCodexMinuteWithoutMotionSamplesStillReadsAFewSeconds
Executed 1 test, with 0 failures (0 unexpected) in 0.805 (0.808) seconds
** TEST SUCCEEDED **
```

## 1. For the owner

**Hold build 92 from TestFlight and the App Store.** Two things you might reasonably do before walking away give the wrong answer. You can turn Vision on, see a green “Nothing to fix,” and leave a phone that will never detect movement in front of its camera. You can also check Home from a second phone of the same model and see no sign of the phone you just armed. Both happen with a working connection.

For 1.14, show when Vision cannot run and make Home disclose when it cannot distinguish phones. Fix three smaller problems before trusting the app to describe an incident. The restart record can give a time inside a period the app itself calls unwatched. The motion record can describe a minute without readings as “a few seconds.” A delayed test alert can look exactly like the one you have just sent. Finally, tell first-time buyers that the first arm can proceed without Guided Access.

I would send a corrected build to TestFlight, then use two same-model phones and a paired watch to check those owner-facing results before the App Store. The Touch sensitivity picker can wait for 1.15. Touch currently responds to all presses at every setting.

## 2. Findings

### Codex-1 · High · everyday · VERIFIED — Vision can be on and silently inactive

An owner wants movement detection without saving photos. In Settings they enable Vision, select Instant camera readiness, and turn off Camera, whose caption describes saving evidence when a tripwire fires. Guided Access is on. The first arming screen can show “Nothing to fix.” Someone moving through the camera's view without touching the phone produces no Vision event.

**Evidence and probe.** The switches are independent (`Malinois/Views/SettingsView.swift:168` and `:371`). Their captions distinguish watching from capturing (`Malinois/Models/CoreTypes.swift:48–49`). Camera off disables the Vision monitor, frame feed, and camera warm-up (`Malinois/Services/MonitoringEngine.swift:1706–1707`, `:1727–1729`, `:2480–2485`). The countdown's Vision advice also requires both switches (`Malinois/Views/ArmingView.swift:135–139`). The probe used the Pro engine with Vision and Touch enabled, Instant selected, simulated Guided Access and a verified test account. It observed the saved Vision switch on, the monitor disabled, no frame feed requested, and the exact condition for showing the green message true (`Malinois/Views/ArmingView.swift:536–548`).

**1.14 fix.** Keep Camera off when the owner chooses that. Beside Vision and on both arming screens, say “Vision won't watch this session while Camera is off.” Use the same effective Vision state for the monitor and the warning. The green message must disappear in the probe's configuration.

### Codex-2 · High · uncommon · VERIFIED — One phone's disarm hides another phone that is still armed

Arm two iPhone 17 Pros on one account, leaving their device labels at the defaults. A third iPhone with a distinct label shows one row. Disarm the newer session and the row disappears even though the first phone remains armed. On a receiving iPhone 17 Pro with its default label, the other phone's row is missing from the outset. Waiting for all records to arrive cannot resolve either result.

**Evidence and probe.** A blank label defaults to the model name (`Malinois/Models/AppSettings.swift:337`, `Malinois/Services/MonitoringEngine.swift:1246–1255`). Home discards records bearing its own name, groups the rest by name, and uses the latest arm or end for the whole group (`Malinois/Models/Heartbeat.swift:110–122`, `:134–136`). An empty result hides the section (`Malinois/Views/HomeView.swift:165–171`). The probe supplied two distinct arm records and the later disarm to that production rule and reproduced both results. ADR 0107, lines 129–130, acknowledges the collision. My judgment is that silently losing the still-armed phone makes this tradeoff unsuitable for the new Home feature. Settings currently tells owners that a label names evidence (`Malinois/Views/SettingsView.swift:529–540`).

**1.14 fix.** Use the armed-session identifier to associate an end with its arm wherever the records support it. For unresolved names or older records, keep an explicit “Can't distinguish devices with this name” notice visible even when the list would otherwise disappear. Tell owners to choose distinct labels before their next arm. A private per-install identifier, with compatibility for older records, can follow in 1.15.

### Codex-3 · Medium · uncommon · VERIFIED — The restart record overstates when monitoring last ran

Suppose the last check was at 10:00, the phone stayed quietly armed, and it restarted at 10:04. The log can read “Monitoring last ran at 10:00.” The app has a last recorded check, but cannot establish when monitoring stopped. The time can also err in the opposite direction. If a check falls due while the app still has execution time after leaving the screen, it can advance the timestamp *inside* a period already recorded as unwatched. A subsequent restart can carry that timestamp into the owner's log.

**Evidence and probe.** Background entry opens the lapse and logs the interruption (`Malinois/Services/MonitoringEngine.swift:862–870`). That record can request extra runtime to finish its upload (`Malinois/Services/MonitoringCloudCoordinator+PushAssertion.swift:22–33`). The timer runs the heartbeat and the armed check (`Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:84–88`). The check writes the time based on logical arming state alone (`Malinois/Services/MonitoringEngine+ArmedCheck.swift:17–23`, `Malinois/Models/CoreTypes.swift:182–194`). Recovery uses the newer of this time and a session record (`Malinois/Services/MonitoringEngine+ArmedCheck.swift:94–111`, `Malinois/Models/Event.swift:525–532`). The probe entered the app's background lifecycle, kept its run loop available, and observed both a later saved time and a heartbeat handed to the test transport while the lapse remained open. It accelerated the real timer to 0.2 seconds. How frequently a physical phone gets that scheduling opportunity remains unmeasured. [Apple's background execution documentation](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time)

**1.14 fix.** Preserve the last foreground observation on background entry and exclude checks and bookkeeping during the open lapse from the monitoring timestamp. Allow uploads to finish. In the restart record label the time “Last recorded monitoring check” or “Last recorded session activity,” according to its source, and say the exact stop time is unknown.

### Codex-4 · Medium · uncommon · VERIFIED — A long motion outage leaves a short-outage message

The motion sensor stops delivering readings while the phone is armed. The app asks for updates again every few seconds. Even after a full minute with no readings, the owner's single entry still says “a few seconds were not watched.” Someone reconstructing what happened has no way to tell from that entry whether readings ever resumed.

**Evidence and probe.** The watchdog calls its reporting callback immediately after requesting a restart. It waits for no sample (`Malinois/Monitors/MotionMonitor.swift:85–95`, `:139–150`). Only the first callback writes an owner-visible record (`Malinois/Services/MonitoringEngine+MotionHealth.swift:24–32`), with a fixed duration claim (`Malinois/Models/Event.swift:497`). The probe drove the engine's own motion monitor through 15 watchdog checks, four seconds apart on a controlled clock, with zero samples. It counted 15 restart attempts and exactly one entry with that text.

**1.14 fix.** Change the entry to “Motion readings stopped. Malinois requested a restart.” Apply that wording to existing records too. If a duration is shown, close the gap on the first fresh sample and measure it then. One entry per outage is enough.

### Codex-5 · Medium · uncommon · VERIFIED — An old test alert can look like confirmation of a retry

An owner sends a test while the watch is out of range, sees nothing, and tries again two minutes later after reconnecting. The first queued test can now appear with exactly the text the second would show. Seeing it establishes that an alert reached the watch. It cannot tell the owner whether the latest test reached it.

**Evidence and probe.** Another test is allowed after 60 seconds (`Malinois/Models/TestAlert.swift:163–179`). The watch relay queues even when unreachable (`Malinois/Services/WatchAlertRelay.swift:254–268`). Each message carries its own ID and send time, yet the watch omits both from the test text and accepts it for ten minutes (`Malinois/Models/WatchAlertMessage.swift:27–29`, `:44–58`, `:72–79`). The watch uses that text in its notification (`MalinoisWatch/WatchRelayInbox.swift:285–296`). The probe verified that after 120 seconds a retry was allowed, the first message was still eligible, and the two distinct IDs yielded identical visible bodies. The iCloud test subscription also uses fixed text, although its record name includes the test ID (`Malinois/Services/CloudExfiltrator.swift:3519–3530`).

**1.14 fix.** Show a short matching code from the existing test ID on the sender and on receiving devices that can render it. This needs no evidence fetch or device name. For older clients or a generic notification, tell the sender that an unmarked alert cannot confirm a particular retry.

### Codex-6 · Medium · everyday · VERIFIED — The store omits the first-arm Guided Access exception

A new owner reading the listing can expect arming to stop until Guided Access is on. On a fresh install, the default settings allow the first session to start with it off. The app does warn at the time and logs the exception. The mismatch is in what the buyer was told to expect.

**Evidence and probe.** The first-arm path automatically lifts the requirement (`Malinois/Services/MonitoringArmingFlow+Transitions.swift:24–33`, `:52–63`). The warning itself is explicit (`Malinois/Views/ArmingView.swift:178–185`). The supplied characterization at `MalinoisTests/EngineCharacterizationTests.swift:849–870` shows a fresh installation reaching armed and the second arm blocking. I checked the code and assertions without rerunning this existing test. **1.14 fix.** Correct the listing as below.

### Codex-7 · Low · everyday · VERIFIED — The Touch sensitivity control has no effect

An owner selects Low for Touch to avoid recording light contact. The change can appear in the settings history, yet press-down still reports the same trip at every level.

**Evidence and probe.** Tracing the picker data shows Touch among the adjustable tripwires (`Malinois/Models/CoreTypes.swift:79–89`, `Malinois/Views/SettingsView.swift:246–255`). Its changed value can produce a settings record (`Malinois/Models/ProtectionSettings.swift:104–108`). Following a press shows a fixed zero-distance gesture and unconditional report (`Malinois/Views/ArmedView.swift:86–95`, `:155–165`, `Malinois/Services/MonitoringEngine.swift:1954`). There is no Touch monitor to receive the sensitivity (`Malinois/Services/MonitoringEngine.swift:990–998`). **1.15 fix.** Remove the picker, explain that any contact counts, and retain decoding and display of historical Touch settings records.

## 3. Wrong claims in the documents

| Where | What the owner is told | Suggested wording |
|---|---|---|
| 1.14 What's New, line 1, and `README.md:377–380` | The arming screen lists what will not work. The silent Vision configuration in Codex-1 is a counterexample. | “Before you arm, Malinois flags detected problems with tripwires, alerts, backup, storage, and siren volume.” Include Vision's Camera dependency in the list itself. |
| 1.14 What's New, line 3, and `README.md:554–557` | Home lists the owner's other armed devices. Default names can hide a phone altogether (Codex-2). | For the name-based implementation, “Home shows armed sessions reported by your other devices. Give each device a distinct label so Home can tell them apart.” |
| 1.14 What's New, line 5, and ADR 0100, decision 5, line 51 | A restart or forced-quit record says when monitoring last ran. The saved observations cannot establish an exact stop time (Codex-3). | “After a restart or forced quit, the log shows the latest recorded sign of monitoring when available. The exact stop time can be unknown.” Use this after correcting the timestamp source. |
| `store/APP_STORE_LISTING.md:182` and `_LIVE_APP_STORE.md:39` | Guided Access is required to arm by default. The first arm automatically waives it (Codex-6). | “Your first arm can run without Guided Access. Later manual arms require it by default.” Keep the listing's explanation of Voice Control, the passcode, and restart behavior. |

## 4. Where I went

I followed three owner decisions from the interface to the code that has to back them up. Can I walk away now? Is the other phone still armed? What does the record establish afterward? Reading the settings, arming flow, Home state reduction, watch delivery, background lifecycle and motion watchdog together exposed gaps that an isolated test of each component can miss. In particular, the existing same-name tests enforce the collapsing behavior (`MalinoisTests/Item248RoundNTests.swift:57–73`). A test from the third phone owner's perspective would assert that one phone's disarm cannot end another's session.

Several evidence safeguards held up to source inspection. The exporter checks attachment bytes after copying them and bounds status records for named sessions at disarm (`Malinois/Services/EvidenceExporter.swift:63–75`, `:184–197`). The verifier checks the app identity hash, signature and supplied statement bytes (`MalinoisEvidence/EvidenceVerifier.swift:176–192`). The cloud authorization code checks the current account lease against record or session ownership (`Malinois/Services/CloudEnrollment.swift:414–424`). Deleting a set-aside log asks for the Malinois PIN and a separate destructive confirmation (`Malinois/Views/SetAsideLogView.swift:100–114`).

The probes exercised application decisions with controlled inputs. Physical sensor recovery, actual background scheduling, multi-device CloudKit and watch delivery, production App Attest and the eventual archive require hardware or release services outside this review. The supplied full-suite results were background information. Only the five new probes above were run.

