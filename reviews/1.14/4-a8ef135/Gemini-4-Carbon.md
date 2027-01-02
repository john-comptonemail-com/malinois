What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# Independent Adversarial Review — Malinois 1.14 (92) (`a8ef135`)

- **Reviewer:** Gemini 4 Carbon (`gemini-4-carbon`)
- **Date:** 2026-11-25
- **Commit reviewed:** `a8ef135426725b04f3290939fd83cdb9864050b5` (`1.14`, build `92`)
- **Tests run** (isolated scratch copy on self-created simulator `Malinois-Review-gemini-4-carbon`, iPhone 17 Pro, iOS 27.0, deleted immediately after):
  1. Probe suite against unfixed `a8ef135` (`-only-testing:MalinoisTests/Gemini4CarbonProbeTests`):
     - `Test Suite 'Gemini4CarbonProbeTests' failed at 2026-11-25 21:43:26.673.`
     - `Executed 3 tests, with 5 failures (0 unexpected) in 1.368 (1.370) seconds` (each failure reproducing its target bug).
  2. Probe suite plus existing 1.14 cross-device Home suites against scratch minimal fixes (`-only-testing:MalinoisTests/Gemini4CarbonProbeTests -only-testing:MalinoisTests/Item248RoundNTests -only-testing:MalinoisTests/Item248RoundOTests -only-testing:MalinoisTests/Item248RoundPTests`):
     - `Test Suite 'Gemini4CarbonProbeTests' passed at 2026-11-25 21:45:31.235. Executed 3 tests, with 0 failures (0 unexpected) in 1.340 (1.342) seconds`
     - `Test Suite 'Item248RoundNTests' passed at 2026-11-25 21:45:32.097. Executed 13 tests, with 0 failures (0 unexpected) in 0.860 (0.862) seconds`
     - `Test Suite 'Item248RoundOTests' passed at 2026-11-25 21:45:36.277. Executed 13 tests, with 0 failures (0 unexpected) in 4.176 (4.180) seconds`
     - `Test Suite 'Item248RoundPTests' passed at 2026-11-25 21:45:50.122. Executed 14 tests, with 0 failures (0 unexpected) in 13.841 (13.845) seconds`
     - `Test Suite 'Selected tests' passed at 2026-11-25 21:45:50.123. Executed 43 tests, with 0 failures (0 unexpected) in 20.217 (20.230) seconds`

---

## 1. For the owner, in plain English

### Overall judgement

Malinois's core security architecture is unusually strong and disciplined. I found **no Critical vulnerabilities**: no way past the PIN or Guided Access in the app's own logic, no silent loss or forgery of local or signed evidence, no path that uploads evidence to the wrong iCloud account or leaks private records when backup is off or before the phone's first unlock after a restart, and nothing in the binaries, entitlements, or privacy manifests that should trigger an App Review rejection.

However, **1.14's headline new feature — "Armed on your other devices" on Home — has a High-severity flaw (`gemini-4-carbon-1`) that tells the owner another device is still armed right now even after that device has stopped monitoring and sent a "Monitoring interrupted" alert**, and **1.14's proposed App Store "What's New" text makes a false claim about Settings → Sensitivity**. I also found two Medium defects in how 1.14 cleans up old test-alert records in iCloud (`gemini-4-carbon-2` and `gemini-4-carbon-3`), plus two minor stale passages in `store/support.html` and `_PUBLIC_README.md`.

### The problems that matter (most serious first)

1. **Home keeps listing another device under "Armed on your other devices" after that device stops monitoring with "Monitoring interrupted" (`gemini-4-carbon-1`, High, everyday / uncommon).**
   Home only removes a device from "Armed on your other devices" when it sees a normal disarm, a PIN-cancelled recovery countdown, or a crash-loop skip. It ignores **"Monitoring interrupted"** completely. In real life, there are several common ways monitoring stops with "Monitoring interrupted" and no disarm record follows:
   - Someone presses the Side Button on the armed phone while Guided Access's Side Button option is still at iOS's default "on", or swipes out of Malinois during a session armed without Guided Access (such as a new install's first arm). Monitoring stops immediately and your other devices get an alert, yet when you open Malinois on your iPad or main iPhone, Home still lists that phone under **"Armed on your other devices"** with its recent heartbeat and battery — directly contradicting the alert and giving a false sense that it is still watching.
   - After a crash or forced restart (which ends Guided Access), someone opens Malinois on that phone and swipes away or locks the screen during the 15-second recovery countdown (no PIN is needed to leave the app then). Monitoring never resumes and no disarm or cancel record is ever written, so your other devices' Home screens keep claiming that phone is armed indefinitely.
   - An armed phone restarts overnight (an iOS update, or a dead battery recharged and unlocked) and Malinois wakes briefly in the background from a push notification without anyone opening Malinois on screen. It uploads "Monitoring interrupted" and waits to re-arm until someone opens the app; meanwhile, your other devices' Home screens keep listing it as armed.
   **What to do:** Update the Home device-list rule so "Monitoring interrupted" takes a device off the armed list (comparing the interruption's end time as well as its start time, since 1.14 dates a restart's start back to when monitoring last ran), and put the device back on the list under that same armed session if a "Monitoring resumed" entry arrives later for a screen lock or app switch.

2. **1.14's "What's New" says Settings → Sensitivity hides tripwires that are off, which build 92 does not do (Section 3, High — false published claim).**
   The fifth bullet of 1.14's "What's New" ends with *"and in Settings, Sensitivity now hides tripwires that are off."* In build 92, Sensitivity still shows **Device motion**, **Sound**, and **Vision** even when they are switched off (Sound and Vision are off by default); what 1.14 actually changed was removing **Touch** from Sensitivity because Touch trips on any contact regardless of sensitivity.
   **What to do:** Before submitting to App Store Connect, change that clause in "What's New" to say *"and in Settings, Sensitivity no longer lists Touch, which trips on any contact"* (no new build needed unless you actually want Settings changed to hide switched-off tripwires too).

3. **Tapping "Send a test alert" on the arming screen and then "Start countdown" leaves the previous test-alert record in iCloud (`gemini-4-carbon-2`, Medium, everyday).**
   Malinois promises (including in the Privacy Policy) to keep at most one test-alert record per device in iCloud by deleting the previous test's record after the next test goes out. On the arming screen, "Send a test alert" sits right above "Start countdown". If you tap "Send a test alert", hear the test chime on your other device a second later as the iCloud save lands, and immediately tap "Start countdown" as the button finishes, Malinois exits the test-alert routine early before running the cleanup step that deletes the earlier test record. If you don't run another test alert later, both records stay in iCloud.
   **What to do:** Run the earlier-test-record cleanup step on that early exit whenever the iCloud part of the test already ran (a one-line fix).

4. **Deleting an earlier test-alert record in iCloud doesn't check per-record errors or an iCloud account change mid-delete (`gemini-4-carbon-3`, Medium, uncommon).**
   Every other iCloud delete in Malinois checks CloudKit's per-item result and verifies that the iCloud account didn't change while the request was in flight. The new helper that deletes old test-alert records skips both checks. If CloudKit finishes the operation without confirming the individual record's deletion, or if the device's iCloud account changes mid-request, Malinois still marks the old test record deleted and drops its name from the retry list, stranding the record in iCloud permanently.
   **What to do:** Wire the existing per-record delete result collector and post-await account check into test-record deletion (~25 lines, matching how media and heartbeat deletes already work).

### Ship 1.14 (92) as-is, or cut build 93?

- **Do not submit 1.14 with the current "What's New" text unchanged:** at minimum, fix the Sensitivity clause in "What's New" (and update `store/support.html` and `_PUBLIC_README.md` before publishing the docs/site).
- **My recommendation is to cut a new 1.14 build (build 93) before App Store submission** to fix **`gemini-4-carbon-1`**, and fold in the small fixes for **`gemini-4-carbon-2`** and **`gemini-4-carbon-3`** at the same time. "Armed on your other devices" is the lead bullet of 1.14, and telling an owner on Home that their spare phone is armed right after it alerted them with "Monitoring interrupted" undermines trust in that exact feature on day one. All three code fixes together touch ~60 lines across three files and pass the probe tests and existing 1.14 regression suites cleanly.
- If you prefer not to invalidate TestFlight testing on build 92, build 92 is **safe against App Review rejection and data/evidence loss** once the "What's New" wording is corrected, in which case `gemini-4-carbon-1`, `-2`, and `-3` should sit at the top of 1.15.

---

## 2. Findings

### Group 1 — Everyday and uncommon

---

#### `gemini-4-carbon-1` — Home's "Armed on your other devices" keeps listing a device as armed after receiving its "Monitoring interrupted" record

- **Severity:** High
- **Who encounters it:** `everyday` (locking the screen with the Side Button while Guided Access's Side Button option is at iOS's default on, or leaving Malinois on an unconfined first arm) and `uncommon` (swiping away the post-restart recovery countdown, or a restarted/force-closed phone waking in the background)
- **Status:** VERIFIED

**What is wrong**

`Heartbeat.armedOtherDevices(_:thisDevice:include:)` (`Malinois/Models/Heartbeat.swift:110-129`) inspects only events where `event.stateChange` is `"armed"` or in `monitoringEnds` (`["disarmed", "armingCancelled", "reArmSkipped"]`). Every interruption of monitoring writes `event.interrupted = true` with `event.stateChange == nil` (`Malinois/Services/MonitoringEngine.swift:888-900`) — pushed immediately as a `TamperEventMetaV2` record that triggers a Time Sensitive alert and a background pull on the owner's other devices. Because `Heartbeat.armedOtherDevices` ignores `event.interrupted == true` (and also ignores `stateChange == "resumed.<seconds>"` when a locked/backgrounded session later returns to the screen), Home continues displaying the interrupted device under **"Armed on your other devices"** whenever no `"disarmed"`, `"armingCancelled"`, or `"reArmSkipped"` record follows. In addition, `EventStore.pruneToCountCap` (`Malinois/Services/EventStore.swift:792,801,913`) uses `Heartbeat.listedOnHome(events)` to set `armsAListedDevice = true`, permanently exempting that stale `"armed"` row from the 100-entry mirrored status budget.

There is also a 1.14 timestamp interaction (`ADR 0100`): for a restart or kill while armed, `MonitoringEngine.stopRecordTimes` (`Malinois/Services/MonitoringEngine+ArmedCheck.swift:106-112`) sets the interruption record's `startDate` to `max(lastRan, sessionsNewest)` and its `endDate` to `startedUp` (or `now`). If the device restarted before the first five-minute check and had no triggers, `interrupted.startDate == armed.startDate` while `interrupted.endDate > armed.startDate`. Ordering solely by `startDate` with `known.startDate >= event.startDate` (`Heartbeat.swift:117`) would treat the `"armed"` record as newer/tied even if `interrupted` were inspected.

**Concrete situation**

1. On Pro, the owner arms a spare iPhone ("Spare iPhone") and leaves it on a desk. Either Guided Access's Side Button option was left at iOS's default ON, or this is the install's first arm where Guided Access is waived.
2. Someone presses the Side Button (locking the screen, `interruptionCause = "locked"`) or swipes up to Home (`"backgrounded"`), or forces a restart and later swipes away the unconfined 15-second recovery countdown (`"backgroundedDuringCountdown"`), or the phone restarts overnight and wakes in the background after unlock (`"rebooted"`, where `recoverInterruptedSessionIfNeeded` uploads the interruption and defers `performRecoveryReArm()` because `applicationState == .background`, `MonitoringEngine.swift:656-674,706-708`).
3. Spare iPhone stops monitoring, uploads the `"Monitoring interrupted"` record to iCloud, and sends a Time Sensitive push to the owner's primary iPhone or iPad.
4. The owner hears the alert, opens Malinois on their primary iPhone/iPad, and looks at Home: Home pulls and merges the `"Monitoring interrupted"` record (incrementing the `Event Log (N new)` badge), yet right below it Home still displays **"Armed on your other devices — Spare iPhone — Last heard 1 min. ago… — Battery 92%, plugged in"**, falsely reporting that Spare iPhone is armed right now.

**Technical evidence**

- Code:
  - `Malinois/Models/Heartbeat.swift:110-137` (`armedOtherDevices`, `monitoringEnds`, `listedOnHome`)
  - `Malinois/Services/MonitoringEngine.swift:656-689,706-708,862-900` (`recoverInterruptedSessionIfNeeded`, `handleEnteredBackground`, `logInterruptedSession`)
  - `Malinois/Services/MonitoringEngine+Screen.swift:93-112` (`"resumed.<seconds>"` written without a new `"armed"` record when a locked/backgrounded session returns to the screen)
  - `Malinois/Services/MonitoringEngine+ArmedCheck.swift:106-112` (`stopRecordTimes` setting `start = armed.startDate` before the first 5-minute check)
  - `Malinois/Services/EventStore.swift:792,801,913` (`armsAListedDevice` pinning `listedOnHome` sessions against `mirroredAuditCap`)
- Command run:
  ```sh
  xcodebuild -project <scratch>/malinois-probe/Malinois.xcodeproj -scheme Malinois \
    -destination 'platform=iOS Simulator,OS=27.0,name=Malinois-Review-gemini-4-carbon' \
    -derivedDataPath <scratch>/DerivedData -collect-test-diagnostics never \
    -only-testing:MalinoisTests/Gemini4CarbonProbeTests test
  ```
- Unfixed `a8ef135` result: `testAnInterruptedOtherDeviceIsNotListedAsArmedOnHome` failed (`HomeView` rendered `"Armed on your other devices"` with the interrupted devices and their battery lines). With the fix below, `Gemini4CarbonProbeTests` and all 40 tests in `Item248RoundNTests`, `Item248RoundOTests`, and `Item248RoundPTests` passed (`0 failures`).

**Smallest fix**

In `Heartbeat.armedOtherDevices` (`Malinois/Models/Heartbeat.swift:110-124`), treat `event.interrupted == true` as stopping monitoring (comparing transitions at `max(event.startDate, event.endDate)` and breaking timestamp ties in favor of a stop over a start so pre-first-check restarts with `startDate == armed.startDate` end the row), and treat valid `Event.resumedSeconds(kind:) != nil` records as resuming the device's latest `"armed"` session provided no permanent session-ending record (`monitoringEnds` or a non-`locked`/non-`backgrounded` interruption) occurred since that `"armed"` record:

```swift
static func armedOtherDevices(_ events: [Event], thisDevice: String? = nil,
                              include: (Event) -> Bool = { _ in true }) -> [ArmedDevice] {
    var newestArm: [String: Event] = [:]
    var newestEnd: [String: Date] = [:]
    var newestTransition: [String: (at: Date, running: Bool)] = [:]
    for event in events {
        guard let device = event.sourceDevice, device != thisDevice, include(event) else { continue }
        let at = max(event.startDate, event.endDate)
        let running: Bool
        if let kind = event.stateChange {
            if kind == "armed" {
                if newestArm[device].map({ $0.startDate < event.startDate }) ?? true {
                    newestArm[device] = event
                }
                running = true
            } else if Event.resumedSeconds(kind: kind) != nil {
                running = true
            } else if monitoringEnds.contains(kind) {
                if newestEnd[device].map({ $0 < at }) ?? true { newestEnd[device] = at }
                running = false
            } else {
                continue
            }
        } else if event.interrupted == true {
            let pauseCauses: Set<String> = [InterruptionCause.locked.rawValue, InterruptionCause.backgrounded.rawValue]
            if !pauseCauses.contains(event.interruptionCause ?? "") {
                if newestEnd[device].map({ $0 < at }) ?? true { newestEnd[device] = at }
            }
            running = false
        } else {
            continue
        }
        if let known = newestTransition[device],
           known.at > at || (known.at == at && (!known.running || running)) {
            continue
        }
        newestTransition[device] = (at, running)
    }
    return newestTransition.compactMap { device, transition in
        guard transition.running, let arm = newestArm[device], arm.startDate <= transition.at,
              newestEnd[device].map({ $0 < arm.startDate }) ?? true else { return nil }
        return ArmedDevice(name: device, session: arm.id, armedAt: arm.startDate)
    }
    .sorted { $0.name < $1.name }
}
```

**Probe test**

```swift
func testAnInterruptedOtherDeviceIsNotListedAsArmedOnHome() async throws {
    DeviceInfo.name = "Owner iPhone 17 Pro"

    let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
    let spareEnrollment = CloudEnrollment(
        file: root.appendingPathComponent("spare-enrollment/state.json"), authenticate: { _ in false })
    let spareSettings = AppSettings()
    spareSettings.gracePeriodSeconds = 0
    spareSettings.requireGuidedAccess = true
    spareSettings.enabledSensors = [.touch, .motion]
    let spareStore = EventStore()
    let spareEngine = TestIsolation.track(MonitoringEngine(
        settings: spareSettings, eventStore: spareStore, cloud: CloudExfiltrator(enrollment: spareEnrollment),
        camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
        timing: EngineCharacterizationTests.fastTiming, thermalState: { .nominal }))
    spareEngine.simulateGuidedAccessForTesting(on: true)
    spareEngine.beginArming()
    spareEngine.confirmGuidedAccessAndStartGrace()
    let deadline = Date().addingTimeInterval(5)
    while spareEngine.state != .armed && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    XCTAssertEqual(spareEngine.state, .armed)

    spareEngine.handleEnteredBackground()
    let rawArm = try XCTUnwrap(spareStore.events.first { $0.stateChange == "armed" })
    let rawLocked = try XCTUnwrap(spareStore.events.first { $0.interrupted == true })

    func asMirror(_ event: Event, start: Date, end: Date) -> Event {
        Event(id: UUID(), startDate: start, endDate: end,
              triggeredSensors: event.triggeredSensors, cloudSyncState: .synced,
              interrupted: event.interrupted, interruptionCause: event.interruptionCause,
              stateChange: event.stateChange, sourceDevice: "Spare iPhone")
    }

    let t0 = Date(timeIntervalSince1970: 1_795_000_000)
    let mirroredArm = asMirror(rawArm, start: t0, end: t0)
    let mirroredLocked = asMirror(rawLocked, start: t0.addingTimeInterval(90), end: t0.addingTimeInterval(90))

    let homeSettings = AppSettings()
    let homeEntitlements = ProEntitlements(resolvedAs: .trial)
    let homeCloud = CloudExfiltrator()
    let homeStore = EventStore()
    let homeEngine = TestIsolation.track(MonitoringEngine(
        settings: homeSettings, eventStore: homeStore, cloud: homeCloud,
        camera: FakeCamera(), entitlements: homeEntitlements,
        timing: EngineCharacterizationTests.fastTiming, thermalState: { .nominal }))
    homeEngine.latestBeatFetchForTesting = { _ in
        .at(t0.addingTimeInterval(60), battery: BeatBattery(level: 0.92, charging: true))
    }

    let airArm = Event(startDate: t0, endDate: t0, triggeredSensors: [], cloudSyncState: .synced,
                       stateChange: "armed", sourceDevice: "Desk iPhone Air")
    let airTimes = MonitoringEngine.stopRecordTimes(
        cause: .rebooted, lastRan: nil, sessionsNewest: airArm.startDate,
        startedUp: t0.addingTimeInterval(120), now: t0.addingTimeInterval(600))
    let airRebooted = Event(startDate: airTimes.start, endDate: airTimes.end, triggeredSensors: [],
                            cloudSyncState: .synced, interrupted: true,
                            interruptionCause: InterruptionCause.rebooted.rawValue,
                            sourceDevice: "Desk iPhone Air")

    let padArm = Event(startDate: t0, endDate: t0, triggeredSensors: [], cloudSyncState: .synced,
                       stateChange: "armed", sourceDevice: "Bedroom iPad")
    let padCountdownLapse = Event(startDate: t0.addingTimeInterval(300), endDate: t0.addingTimeInterval(300),
                                  triggeredSensors: [], cloudSyncState: .synced, interrupted: true,
                                  interruptionCause: InterruptionCause.backgroundedDuringCountdown.rawValue,
                                  sourceDevice: "Bedroom iPad")
    homeStore.merge([mirroredArm, mirroredLocked, airArm, airRebooted, padArm, padCountdownLapse])

    let view = HomeView()
        .environmentObject(homeEngine).environmentObject(homeSettings).environmentObject(homeCloud)
        .environmentObject(homeStore).environmentObject(homeEntitlements)
        .environment(\.scenePhase, .active)
    let shown = try await shownOnScreen(view, until: { $0.contains("Settings") }, timeout: .seconds(3)).shown

    XCTAssertEqual(Heartbeat.listedOnHome(homeStore.events).map(\.name), [])
    XCTAssertFalse(shown.contains(Heartbeat.otherDevicesTitle))

    let mirroredResumed = Event(startDate: t0.addingTimeInterval(135), endDate: t0.addingTimeInterval(135),
                                triggeredSensors: [], cloudSyncState: .synced,
                                stateChange: Event.resumedKind(seconds: 45), sourceDevice: "Spare iPhone")
    homeStore.merge([mirroredResumed])
    XCTAssertEqual(Heartbeat.listedOnHome(homeStore.events),
                   [Heartbeat.ArmedDevice(name: "Spare iPhone", session: mirroredArm.id, armedAt: mirroredArm.startDate)])
}
```

**When to fix:** **Before 1.14 ships (cut build 93).** This directly affects 1.14's lead feature on Home in normal two-device use.

---

#### `gemini-4-carbon-2` — Starting the arming countdown right after `Send a test alert` saves its iCloud record skips `removeEarlierTestRecords(forTest:)`, leaving earlier test records in iCloud

- **Severity:** Medium
- **Who encounters it:** `everyday` (an owner on the first arming screen who taps **Send a test alert**, sees/hears the push arrive on their second device, and taps **Start countdown** as `sendTestAlert` finishes)
- **Status:** VERIFIED

**What is wrong**

Inside `CloudExfiltrator.sendTestAlert` (`Malinois/Services/CloudExfiltrator.swift:3576,3604-3615`), `testRecordRemoval = (id, lease)` is stored, `saveTestRecord(record, lease: lease)` saves the `TamperEventTestV2` record to CloudKit, and `noteTestRecordSaved` moves the previous `lastTestRecordKey` into `testRecordsToRemove` (or, on a timeout at line 3611, `listTestRecordForRemoval` queues the unanswered record itself). However, back in `MonitoringEngine.sendTestAlert()` (`Malinois/Services/MonitoringEngine+TestAlert.swift:79-103`), if the owner tapped **Start countdown** (`state = .arming`) while `cloud.sendTestAlert` was awaiting CloudKit, `MonitoringEngine.state.didSet` (`Malinois/Services/MonitoringEngine.swift:65-68`) sets `testAlertAttempt = nil`, causing `MonitoringEngine.sendTestAlert()` to `return` at line 91 **before** line 102 (`if iCloudReason == nil { await cloud.removeEarlierTestRecords(forTest: id) }`).

As a result:
1. Even though iCloud's part ran and saved a new `TamperEventTestV2` record, `removeEarlierTestRecords(forTest: id)` never runs, leaving the earlier `TamperEventTestV2` record in the user's private CloudKit database indefinitely if no further test alert is sent — contradicting `ADR 0105` Decision 6 (*"One test record per device: once its send has ended, a test whose iCloud part ran removes this iPhone's earlier ones by their names"*), `README.md:573-574`, and `store/PRIVACY_POLICY.md:103-104`.
2. `CloudExfiltrator.testRecordRemoval` (`(test: UUID, lease: CloudEnrollment.Lease)?`) remains non-nil in memory because only `removeEarlierTestRecords` clears it (`CloudExfiltrator.swift:3683`).

**Concrete situation**

1. The owner previously sent a test alert, leaving `test-v2-<old>` in iCloud as this iPhone's single test record.
2. On a later arm, the owner opens the arming screen (`ArmingView`), taps **Send a test alert** at the foot of the arm check list, hears the test chime on their nearby iPad as soon as `saveTestRecord` lands in CloudKit, and immediately taps **Start countdown** right below it before `sendTestAlert()` resumes on the main actor.
3. The countdown starts cleanly (suppressing the late watch relay and status line as intended), **but** `removeEarlierTestRecords` is skipped, leaving both `test-v2-<old>` and `test-v2-<new>` in iCloud.

**Technical evidence**

- Code:
  - `Malinois/Services/MonitoringEngine+TestAlert.swift:79-103`
  - `Malinois/Services/MonitoringEngine.swift:65-68`
  - `Malinois/Services/CloudExfiltrator.swift:3576,3604-3615,3661-3693`
- Command run: same `xcodebuild ... -only-testing:MalinoisTests/Gemini4CarbonProbeTests test` command as above.
- Unfixed `a8ef135` result: `testStartingCountdownAfterTestAlertSavesRecordStillRemovesEarlierTestRecord` failed (`deletedRecords` was `[]`, and `com.malinois.testAlert.recordsToRemove` still held `["test-v2-332AD90D-2891-4F67-850A-1C3704FAB00E"]`). Passed (`0 failures`) with the one-line fix below.

**Smallest fix**

In `MonitoringEngine.sendTestAlert()` (`Malinois/Services/MonitoringEngine+TestAlert.swift:86-92`), still run `removeEarlierTestRecords(forTest: id)` when `iCloudReason == nil` before returning early on a superseded/ended UI phase:

```swift
guard testAlertAttempt == attempt, testAlertPhaseAllowsIt else {
    if testAlertAttempt == attempt {
        testAlertSending = false
        testAlertLine = nil
    }
    if iCloudReason == nil { await cloud.removeEarlierTestRecords(forTest: id) }
    return
}
```

**Probe test**

```swift
func testStartingCountdownAfterTestAlertSavesRecordStillRemovesEarlierTestRecord() async throws {
    UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.lastStart")
    UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.lastRecord")
    UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.recordsToRemove")
    defer {
        UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.lastStart")
        UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.lastRecord")
        UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.recordsToRemove")
    }

    let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
    let enrollment = CloudEnrollment(
        file: root.appendingPathComponent("grant-probe2/state.json"), authenticate: { _ in true })
    let enrolled = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
    XCTAssertTrue(enrolled)

    var savedRecords: [String] = []
    var deletedRecords: [String] = []
    var now = Date(timeIntervalSince1970: 1_795_000_000)

    func makeArmingRig(onSecondSave: @escaping @MainActor () -> Void = {}) -> MonitoringEngine {
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = {
            [CloudExfiltrator.makeTamperSubscription(),
             CloudExfiltrator.makeDisarmSubscription(),
             CloudExfiltrator.makeTestSubscription()]
        }
        cloud.subscriptionSaveForTesting = { _ in true }
        cloud.readSubmitForTesting = { _ in }
        cloud.testRecordSaveForTesting = { record in
            savedRecords.append(record.recordID.recordName)
            if savedRecords.count == 2 { onSecondSave() }
        }
        cloud.testRecordDeleteForTesting = { name in
            deletedRecords.append(name)
            return true
        }
        let settings = AppSettings()
        settings.gracePeriodSeconds = 60
        settings.requireGuidedAccess = true
        settings.notifyOtherDevices = true
        settings.enabledSensors = [.touch, .motion]
        let engine = TestIsolation.track(MonitoringEngine(
            settings: settings, eventStore: EventStore(), cloud: cloud,
            camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
            timing: EngineCharacterizationTests.fastTiming, thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.simulateGuidedAccessForTesting(on: true)
        engine.testAlertNowForTesting = { now }
        return engine
    }

    let firstEngine = makeArmingRig()
    await firstEngine.sendTestAlert()
    let firstRecordName = try XCTUnwrap(savedRecords.first)

    now = now.addingTimeInterval(65)
    var secondEngineRef: MonitoringEngine?
    let secondEngine = makeArmingRig {
        secondEngineRef?.confirmGuidedAccessAndStartGrace()
    }
    secondEngineRef = secondEngine
    secondEngine.beginArming()

    await secondEngine.sendTestAlert()
    defer { secondEngine.cancelArming() }

    XCTAssertEqual(savedRecords.count, 2)
    XCTAssertEqual(deletedRecords, [firstRecordName])
    XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "com.malinois.testAlert.recordsToRemove") ?? [], [])
}
```

**When to fix:** Include in **1.14 build 93** alongside `gemini-4-carbon-1` (one line); if build 92 ships without a rebuild, fix in **1.15**.

---

#### `gemini-4-carbon-3` — `CloudExfiltrator.deleteTestRecord` omits `PerRecordDeleteResults` and post-await `enrollment.isCurrent(lease)`, dropping unremoved test records from `testRecordsToRemove`

- **Severity:** Medium
- **Who encounters it:** `uncommon` (per-record CloudKit failure or unanswered record ID on `CKModifyRecordsOperation`, or an iCloud account change / invalidation while a test-record deletion is in flight)
- **Status:** VERIFIED

**What is wrong**

Every other CloudKit modify/delete path in `CloudExfiltrator` — `save` (`:1618-1647`), `saveTestRecord` (`:3632-3653`), `pushBeat` (`:3369-3391`), `delete(_:from:lease:)` (`:2502-2533`), and `deleteSubscriptions` (`:2924-2949`) — collects per-item results (`perRecordSaveBlock` / `perRecordDeleteBlock` / `perSubscriptionDeleteBlock`) and re-verifies `try requireCurrent(lease)` after `awaitWithDeadline`, because CloudKit's Swift operation-level completion block can report `.success(())` when individual items failed or went unanswered (`ADR 0004`) and an account change mid-flight invalidates the lease (`Item175SubscriptionDeleteTests.testAnAccountChangeBeforeDeletionCompletesStillFailsClosed`).

`CloudExfiltrator.deleteTestRecord(named:lease:)` (`Malinois/Services/CloudExfiltrator.swift:3710-3733`) omits both:
1. It wires only `operation.modifyRecordsResultBlock = { @Sendable result in resume(result) }`, without `perRecordDeleteBlock` / `PerRecordDeleteResults` / `Self.deleteFailed(...)`.
2. Neither the `#if DEBUG` path (`testRecordDeleteForTesting`, lines 3712-3715) nor the production path (lines 3723-3729) checks `enrollment.isCurrent(lease)` after `await`.

When `deleteTestRecord` returns `true` under either condition, `removeEarlierTestRecords` (`CloudExfiltrator.swift:3690-3691`) executes `testRecordsToRemove.removeAll { $0 == name }`, permanently erasing the unremoved `TamperEventTestV2` record's name from `UserDefaults` so future test alerts never retry deleting it. *(Note: `_REVIEW_PROMPT_OPEN.md` lists `saveSubscription`'s missing per-subscription check for 1.15; `deleteTestRecord` is the separate record-deletion counterpart in `TamperEventTestV2` cleanup.)*

**Concrete situation**

1. A user sends a test alert (`test-v2-A`), and later sends a second test alert (`test-v2-B`).
2. During `removeEarlierTestRecords` after `test-v2-B`, `deleteTestRecord` submits `CKModifyRecordsOperation` for `test-v2-A`. Either CloudKit reports a per-record failure / unanswered item without failing `modifyRecordsResultBlock`, or iOS posts `.CKAccountChanged` while the delete is in flight before the operation callback fires.
3. `deleteTestRecord` returns `true`, `removeEarlierTestRecords` removes `test-v2-A` from `com.malinois.testAlert.recordsToRemove`, and `test-v2-A` stays orphaned in CloudKit permanently.

**Technical evidence**

- Code:
  - `Malinois/Services/CloudExfiltrator.swift:3710-3733` (`deleteTestRecord`), contrasted with `Malinois/Services/CloudExfiltrator.swift:2497-2538` (`delete(_:from:lease:)`, which already implements `PerRecordDeleteResults`, `Self.deleteFailed`, and post-await `try requireCurrent(lease)`).
- Command run: same `xcodebuild ... -only-testing:MalinoisTests/Gemini4CarbonProbeTests test` command as above.
- Unfixed `a8ef135` result: `testAccountInvalidationDuringTestRecordDeleteKeepsRecordQueuedForRemoval` failed (`com.malinois.testAlert.recordsToRemove` became `[]` instead of retaining `["test-v2-DA861347-55B9-4F3C-9E5B-8298CD22B3D8"]`). Passed (`0 failures`) with the fix below.

**Smallest fix**

Use `PerRecordDeleteResults` + `Self.deleteFailed` + post-await `requireCurrent(lease)` in `deleteTestRecord` (`Malinois/Services/CloudExfiltrator.swift:3710-3733`), matching `delete(_:from:lease:)` at `:2497-2538` (and add a `testRecordDeleteSubmitForTesting` seam at `submit(operation, ...)` if unit tests should drive `CKModifyRecordsOperation` callbacks directly):

```swift
private func deleteTestRecord(named name: String, lease: CloudEnrollment.Lease) async -> Bool {
    #if DEBUG
    if let delete = testRecordDeleteForTesting {
        guard enrollment.isCurrent(lease) else { return false }
        let deleted = await delete(name)
        return deleted && enrollment.isCurrent(lease) && !Task.isCancelled
    }
    #endif
    guard enrollment.isCurrent(lease), let database else { return false }
    let ids = [CKRecord.ID(recordName: name)]
    let operation = CKModifyRecordsOperation(recordsToSave: nil, recordIDsToDelete: ids)
    let results = PerRecordDeleteResults()
    operation.perRecordDeleteBlock = { @Sendable id, result in results.record(id, result) }
    let token = UUID()
    activeOperations[token] = operation
    defer { activeOperations[token] = nil }
    do {
        let confirmed = try await Self.awaitWithDeadline(Self.testDeadline,
            onDeadline: { operation.cancel() }, timeoutError: CKError(.networkFailure),
            start: { (resume: @escaping @Sendable (Result<Bool, Error>) -> Void) in
                operation.modifyRecordsResultBlock = { @Sendable result in
                    let operationError: Error?
                    if case .failure(let error) = result { operationError = error } else { operationError = nil }
                    let (absent, failures) = results.snapshot()
                    let failed = Self.deleteFailed(operationError: operationError, confirmedAbsent: absent,
                                                   failures: failures, expecting: ids)
                    resume(.success(!failed))
                }
                submit(operation, to: database, lease: lease) { resume(.failure(CKError(.notAuthenticated))) }
            })
        try requireCurrent(lease)
        return confirmed
    } catch {
        return false
    }
}
```

**Probe test**

```swift
func testAccountInvalidationDuringTestRecordDeleteKeepsRecordQueuedForRemoval() async throws {
    UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.lastStart")
    UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.lastRecord")
    UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.recordsToRemove")
    defer {
        UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.lastStart")
        UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.lastRecord")
        UserDefaults.standard.removeObject(forKey: "com.malinois.testAlert.recordsToRemove")
    }

    let root = try XCTUnwrap(EventStore.rootOverrideForTesting)
    let enrollment = CloudEnrollment(
        file: root.appendingPathComponent("grant-probe3/state.json"), authenticate: { _ in true })
    let enrolled = await enrollment.enroll(account: "account-a", resolve: { "account-a" })
    XCTAssertTrue(enrolled)

    var savedRecords: [String] = []
    var deleteAttempts: [String] = []
    var invalidateDuringDelete = false
    var now = Date(timeIntervalSince1970: 1_795_010_000)

    func makeEngine() -> MonitoringEngine {
        let cloud = CloudExfiltrator(enrollment: enrollment)
        cloud.accountIdentityForTesting = { "account-a" }
        cloud.accountStatusForTesting = .available
        cloud.existingSubscriptionsForTesting = {
            [CloudExfiltrator.makeTamperSubscription(),
             CloudExfiltrator.makeDisarmSubscription(),
             CloudExfiltrator.makeTestSubscription()]
        }
        cloud.subscriptionSaveForTesting = { _ in true }
        cloud.readSubmitForTesting = { _ in }
        cloud.testRecordSaveForTesting = { record in savedRecords.append(record.recordID.recordName) }
        cloud.testRecordDeleteForTesting = { name in
            deleteAttempts.append(name)
            if invalidateDuringDelete {
                NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
            }
            return true
        }
        let settings = AppSettings()
        settings.notifyOtherDevices = true
        let engine = TestIsolation.track(MonitoringEngine(
            settings: settings, eventStore: EventStore(), cloud: cloud,
            camera: FakeCamera(), entitlements: ProEntitlements(resolvedAs: .trial),
            timing: EngineCharacterizationTests.fastTiming, thermalState: { .nominal }))
        engine.simulateConnectivityForTesting(online: true)
        engine.testAlertNowForTesting = { now }
        return engine
    }

    let first = makeEngine()
    await first.sendTestAlert()
    let firstRecordName = try XCTUnwrap(savedRecords.first)

    now = now.addingTimeInterval(65)
    invalidateDuringDelete = true
    let second = makeEngine()
    await second.sendTestAlert()

    XCTAssertEqual(deleteAttempts, [firstRecordName])
    XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "com.malinois.testAlert.recordsToRemove"),
                   [firstRecordName])
}
```

**When to fix:** Include in **1.14 build 93** if cutting a build for `gemini-4-carbon-1`; otherwise **1.15** alongside `saveSubscription`'s per-subscription result check.

---

### Group 2 — Rare compound and adversarial

- **`gemini-4-carbon-4` (Medium, `adversarial`, VERIFIED):** `EventStore.countEvictionOrder` (`Malinois/Services/EventStore.swift:792,801,913`) exempts every `armsAListedDevice` row from the 100-entry `mirroredAuditCap` with no bound on distinct `deviceName`s, so someone with the owner's iCloud credentials writing `N` fabricated `TamperEventState` `"armed"` records under distinct device labels bypasses the 100-row mirrored status cap completely, renders `N` rows on Home, and causes `OtherDevicesSection.read` (`Malinois/Views/OtherDevicesSection.swift:74-90`) to issue `2N` serial CloudKit requests every five minutes (fix in 1.15 or state as a limit: cap `listedOnHome` / pinned arms at e.g. the 20 newest armed devices).

---

## 3. Wrong claims in the documents

### 1. 1.14 App Store "What's New" — Settings → Sensitivity claim is false against build 92 (High)

- **Claim:**
  > *"• Also: sharing a signed event's evidence ZIP now includes only that armed session's status entries; Home warns when Sounds or Time Sensitive is off for Malinois's notifications; and in Settings, Sensitivity now hides tripwires that are off."*
- **Where:** `_REVIEW_PROMPT_OPEN.md:40` (the 1.14 "What's New" text to be pasted into `store/APP_STORE_LISTING.md`, App Store Connect, and `_PUBLIC_README.md` via `tools/release/lib/readme.py`).
- **Why it is wrong:** `SettingsView.sensitivitySection` (`Malinois/Views/SettingsView.swift:252-268`) renders `MainActorForEach(SensorType.sensitivityPickers)` unconditionally, where `SensorType.sensitivityPickers` (`Malinois/Models/CoreTypes.swift:93-95`) is `[.motion, .audio, .vision]` — it never checks `settings.isEnabled(sensor)`. Disabled tripwires (`Sound` and `Vision` are off by default, and `Device motion` can also be toggled off) are still shown in Sensitivity; `Item258RoundTTests.testSettingsOffersNoSensitivityForTouch` (`MalinoisTests/Item258RoundTTests.swift:307-319`) explicitly asserts that `Sensitivity: Sound` and `Sensitivity: Vision` appear on screen while both tripwires are off. What 1.14 actually changed (`Codex-7` in Round T) was removing **Touch** from Sensitivity because Touch has no sensitivity threshold.
- **Suggested wording:**
  > *"• Also: sharing a signed event's evidence ZIP now includes only that armed session's status entries; Home warns when Sounds or Time Sensitive is off for Malinois's notifications; and in Settings, Sensitivity no longer lists Touch, which trips on any contact."*

### 2. `store/support.html` — Apple Watch section still claims every relayed alert from the paired iPhone shows when the event happened (Medium)

- **Claim:**
  > *"When the watch is near its iPhone, the iPhone sends its own alerts straight to the watch. watchOS decides when to wake the watch app for them, so they can take a little while; each says when it happened."*
  > …
  > *"The watch shows only the alert text (with its time, for its own iPhone's alerts) or a summary's count, never photos or details."*
- **Where:** `store/support.html:249-251` and `store/support.html:256-258`.
- **Why it is wrong:** `README.md` (`:506-508`, `:539-540`, `:548-549`) and `SECURITY.md` (`:295-296`, `:1578-1580`) were updated in 1.14 for two exceptions in the code, while `store/support.html` was missed:
  1. A relayed **test alert** (`WatchAlertMessage.Kind.test`) shows **no time** on the watch (`MalinoisWatch/WatchRelayInbox.swift:225-230`).
  2. A relayed **interruption record** written on a later launch after a restart or force-quit (`event.interrupted == true`) stamps `max(event.startDate, now)` (`Malinois/Services/WatchAlertRelay.swift:40`) — i.e., **when the iPhone sent/recorded it**, not when monitoring stopped or when the restart happened (so the watch does not fold an hours-old stop into the "While your watch was away" summary).
- **Suggested wording:**
  - At `store/support.html:250-251`:
    > *"watchOS decides when to wake the watch app for them, so they can take a little while; tamper and disarm alerts say when the event happened (or, after a restart or forced quit, when the iPhone sent the alert), and a test alert shows no time."*
  - At `store/support.html:256-258`:
    > *"The watch shows only the alert text (with a time on its own iPhone's tamper and disarm alerts) or a summary's count, never photos or details."*

### 3. `_PUBLIC_README.md` — Practical guide line count for `SECURITY.md` is stale and not updated by `tools/release/lib/readme.py` (Low)

- **Claim:**
  > *"If you read one file, read this one: its first part, from [Start here](SECURITY.md#start-here), is a practical guide of about 480 lines, and the technical reference after it is for reviewers."*
- **Where:** `_PUBLIC_README.md:141-142`.
- **Why it is wrong:** In 1.14, `SECURITY.md`'s practical guide (`## Start here` at line 17 up to `## Technical reference` at line 558) is **541 lines** (`about 540 lines`, while total `SECURITY.md` is 2,226 lines). `tools/release/lib/readme.py` (`update_security_line_count`, lines 66-77) automatically updates `about 2,100` on line 139 to `about 2,200` when staging the public release, leaving `about 480 lines` on line 142 untouched.
- **Suggested wording:**
  > *"If you read one file, read this one: its first part, from [Start here](SECURITY.md#start-here), is a practical guide of about 540 lines, and the technical reference after it is for reviewers."*
  *(Optionally teach `tools/release/lib/readme.py` to round `## Start here` → `## Technical reference` to the nearest 20 lines too.)*

---

## 4. Where you went

### Examined and found sound

- **PIN storage, lockout, recovery, and Face ID binding (`KeychainService.swift`, `PINViews.swift`, `MonitoringEngine+ArmPINCheck.swift`, `MonitoringEngine+Reinstall.swift`):** PBKDF2-HMAC-SHA256 (200,000 iterations, constant-time compare), `WhenUnlockedThisDeviceOnly` protection, explicit seal-vs-absence separation (`errSecInteractionNotAllowed` never treated as "no PIN" or offering fresh setup), monotonic failed-attempt persistence across restarts when passcode-protected, `LAContext.evaluatedPolicyDomainState` binding that disables optional Face ID unlock when enrolled biometrics change, and 14-day periodic PIN check on user-initiated arming.
- **Crash-durable Event Log, WAL journal, file-protection waiting, and set-aside quarantine (`ProtectedFile.swift`, `EventStore.swift`, `AppSettings.swift`, `MonitoringEngine+SettingsGuard.swift`, `MonitoringEngine+AuditRecords.swift`):** `lstat`-based `ProtectedFile.look` refuses symlinks and non-regular files across every startup file; `F_FULLFSYNC` durability before response actions and before retiring journal lines; coordinated `UnlockWait` across `AppSettings` and `EventStore` so launches before first unlock neither reset sealed files nor upload under default settings; `keptLocal` + `CloudEnrollment` local-hold registration permanently keeping pre-unlock and backup-off events on-device; PIN-gated set-aside log deletion writing its durable owed note before deleting files.
- **Monitoring state machine, trip response ordering, disarm hold, and audio/camera handling (`MonitoringEngine*.swift`, `MonitoringArmingFlow*.swift`, `MonitoringTripResponder*.swift`, `DisarmEntryCoordinator.swift`, `EvidenceCapturePipeline.swift`, `CameraController.swift`, `SirenPlayer.swift`):** Synchronous local record creation + `F_FULLFSYNC` before siren/flash/camera capture; touch layer disabled only while the PIN pad is up while motion/power/audio/vision keep watching; wrong-PIN front-camera capture and attribution cleanup on valid PIN; `ArmCheck` single-screen warning consolidation and `Arm anyway` second-tap gating strictly on `loadFailed || persistDegraded` (`ADR 0101`); 5-minute `runArmedCheck` (`ADR 0100`) retrying pending sweeps and owed alert subscriptions without false blackout escalation on earlier sessions' records (`Item258RoundTTests` / `RoundVTests`); `SirenPlayer` `.playAndRecord` speaker override, route-change re-override, and 5-second common-mode interruption recovery timer.
- **Cloud enrollment, account-state ordering, quota refusals, and untrusted mirror decoding (`CloudEnrollment.swift`, `CloudExfiltrator.swift`, `MonitoringCloudCoordinator*.swift`):** Fresh lease authorization checked before and after async suspension points across evidence saves, presence fetches, subscription deletes, and media purges; generation-ordered `AccountState` resolution (`ADR 0105`) preventing stale lookups across `.CKAccountChanged` from reviving another account's full-iCloud banner; strict defensive decoding of CloudKit mirrors (clamping future timestamps to server modification + 24h, rejecting NaN/infinite dates and battery levels, bounding device labels to 64 chars / 2,048 bytes and thumbnails to 64 KiB, and never allowing mirrors to overwrite first-hand records).
- **Cryptographic evidence signing, `armedSession` export scoping, and Mac CLI verifier (`MalinoisEvidence/*`, `EvidenceSigner.swift`, `EvidenceSignatureFile.swift`, `EvidenceKeyService.swift`, `EvidenceExporter.swift`, `MalinoisVerifier/MalinoisVerifier.swift`):** Canonical JSON/CBOR/DER parsing without ambiguity; App Attest certificate chain validation pinned to Apple's App Attestation Root CA and Malinois's App ID SHA-256; Keychain key-lineage anchoring against backup-injected keys; App Attest counter rollback, unkept-counter, retention, and non-limit absence statements; 1.14's `armedSession` windowing in `EvidenceExporter.watch(around:in:)` cleanly isolating concurrent/late/disarmed status entries up to `"disarmed"` while preserving order-based fallback for pre-1.14 `nil`-session rows; `MalinoisVerifier` ZIP structure validation cross-checking raw central-directory/local-header binary layout against both `zipinfo -l` and `bsdtar -tv` and rejecting symlinks, path traversal, extra fields, and unlisted files.
- **Extensions, Watch app, entitlements, privacy manifests, App Review posture, and release scripts (`MalinoisNotificationService/*`, `MalinoisWatch/*`, `MalinoisWatchNotificationService/*`, `*.entitlements`, `PrivacyInfo.xcprivacy`, `Info.plist`, `tools/release/*`):** Both notification service extensions hold empty entitlements, fetch no CloudKit records, mark only tamper and test subscriptions `.timeSensitive`, and exclude test alerts from `AlertBurst` quieting; Watch app deduplicates relayed vs CloudKit alerts, drops >10-minute-stale relayed test alerts, and finishes background wakes within budget; Debug vs Release entitlements match capabilities with `aps-environment` / CloudKit container environment properly set to `production` in Release; all four `PrivacyInfo.xcprivacy` manifests match actual required-reason API calls (`volumeAvailableCapacityForImportantUsage`, `systemUptime`, `kern.boottime`, modification dates, `UserDefaults`); recording indicator (`REC` badge) and Guideline 2.5.14 disclosures are intact across covert, arming, and briefing views.

### Blind spots in how Malinois is built, tested, or reviewed

1. **CloudKit test seams placed *above* `CKDatabaseOperation` construction hide callback-bridge bugs:** `testRecordDeleteForTesting` (`CloudExfiltrator.swift:233,3712`) and `subscriptionSaveForTesting` (`:212`) intercept *before* `CKModifyRecordsOperation` / `CKModifySubscriptionsOperation` is built, leaving `deleteTestRecord`'s and `saveSubscription`'s real callback blocks (`perRecordDeleteBlock`, `perSubscriptionSaveBlock`) and post-await `requireCurrent(lease)` checks completely unexercised by all 3,025 unit tests. By contrast, `submitForTesting` (`:205`) and `subscriptionDeleteSubmitForTesting` (`:215`) intercept right at `database.add(operation)`, forcing tests through the real `CKOperation` result reducers. Moving `testRecordSaveForTesting`, `testRecordDeleteForTesting`, and `subscriptionSaveForTesting` down to `submit(operation, ...)` will close that gap permanently.
2. **Testing derived cross-device views with hand-built `Event` fixtures instead of `MonitoringEngine`-emitted lifecycles:** `Item248RoundNTests` and `Item248RoundOTests` built synthetic `Event(..., stateChange: ...)` fixtures for `Heartbeat.armedOtherDevices`, making it easy to assume every session-stopping event is a `stateChange` string and miss that `MonitoringEngine` represents interruptions via `interrupted = true, stateChange = nil` (and foreground returns via `stateChange = "resumed.<seconds>"`).
3. **Late-round scope adjustments vs pre-drafted release notes:** `tools/release/` automatically verifies character caps, version stamps, hidden-feature keywords, and total `SECURITY.md` line count, but nothing checks drafted "What's New" bullets or `store/support.html` when late review rounds (`Round T`–`V`) narrow or change how a feature works (such as removing `Touch` from Sensitivity vs hiding disabled tripwires).

### What could not be checked and why

- **Live Secure Enclave / Apple App Attest service behavior:** Hardware key attestation, live Apple server certificate issuance, and Secure Enclave counter persistence across physical forced restarts cannot run in the iOS Simulator (`DCAppAttestService.isSupported` is false there); verified via the real `AirFixture` attestation/assertion bytes and full inspection of `MalinoisEvidence` and `EvidenceSigner`.
- **Live CloudKit Production container, APNs push delivery, and paired Apple Watch transport:** Simulator builds lack CloudKit/APNs entitlements and paired WatchConnectivity hardware, so live `TamperEventTestV2` query subscription firing, Time Sensitive breakthrough under real iOS/watchOS Focus modes, and physical Watch background wake timing could not be observed end-to-end here.
- **Physical Guided Access, dual-camera (`AVCaptureMultiCamSession`), and hardware audio routing:** Hardware button lockouts under Guided Access, Face ID wake prompts over Guided Access, real multi-cam thermal/pressure shedding, and physical wired/Bluetooth speaker-override transitions require physical iPhones and accessories.
