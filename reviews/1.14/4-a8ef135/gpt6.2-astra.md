What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# GPT-6.2 Astra · November 25, 2026

Independent review of Malinois 1.14 (92), snapshot `a8ef135`. I wrote and ran eight focused tests against a scratch copy of the app on a private iPhone 17 Pro simulator running iOS 27.0. Each test passed by reproducing the behavior described below. These are the counts from Xcode's result summaries.

| Run | Result | Total | Passed | Failed | Skipped |
|---|---|---:|---:|---:|---:|
| ReviewProbes | Passed | 5 | 5 | 0 | 0 |
| RearmProbe | Passed | 1 | 1 | 0 | 0 |
| UpgradeProbes | Passed | 2 | 2 | 0 | 0 |

## 1. For the owner

**I would hold build 92 and submit a replacement for 1.14.** An owner can check the phone before leaving it, see no reason to change anything, and later find that the footage they expected was never taken or never reached iCloud.

1. **iCloud can accept the event and refuse its full photo or clip.** The phone knows iCloud ran out of room for that file, yet the event keeps saying “Syncing…”. The owner may get the alert and assume the footage is safe. If the phone disappears, the copy in iCloud can be incomplete. Before shipping, say which file is still only on the phone and why.
2. **The arming screen can say “Nothing to fix” with the camera off.** Someone who switched it off yesterday can leave today expecting a picture. A trip or wrong PIN still leaves a record, but no photo. With a saved clip-audio setting and microphone permission reset, Settings can also explicitly promise sound the clip will lack. Show both conditions before the countdown.
3. **Alert setup can look healthier than it is.** Tapping ARM again clears a known failure before iCloud answers. Separately, the app ignores iCloud's answer for each requested alert subscription, an issue already planned for 1.15. Fix both before shipping. A test is complete for the owner when they see it on the device they plan to carry.
4. **Bring the planned camera crash fix forward.** The owner reports one crash on live 1.13. Build 92 still asks for a photo without checking whether that camera output can take it. A missed photo is bad enough. A crash also interrupts monitoring until the app runs again. I could confirm the missing check in 92, but could not reproduce the crash on hardware.
5. **Narrow the promise about shared ZIPs before submission.** Sharing an event from 1.13 can also share a later status entry written after monitoring stopped. The detailed security guide already explains this. The proposed App Store text promises that every ZIP contains only the event's own session.
6. **In 1.15, retry the separate notice that protection stopped.** Today the disarm can appear in iCloud history while the other iPhone never receives a disarm notification. The owner may learn what happened only when they next open the app. Explain that limit in the meantime.

## 2. Findings

### gpt6.2-astra-1 · High · uncommon · VERIFIED

**A full-resolution upload can hit the iCloud limit without a storage warning.** A Pro owner has room for a small event record but too little for its camera file. iCloud accepts the first write, which can trigger a remote alert, and refuses the second. The original remains on the phone and is eligible for retry. Neither the event nor the next arm tells the owner that freeing space is necessary. Apple's quota error applies to the particular record being saved. [Apple's CloudKit quota documentation](https://developer.apple.com/documentation/cloudkit/ckerror/code/quotaexceeded)

`Malinois/Services/CloudExfiltrator.swift:762–790` performs the two writes. The media path at lines 1177–1191 reduces the error to a Boolean. Only a metadata error supplies the quota flag. A partial upload becomes `.pending`, which the coordinator treats as quiet at `Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:260–269`. Its label is “Syncing…” at `Malinois/Models/CoreTypes.swift:222–231`. The arming screen reads the missing refusal flag at `Malinois/Models/ArmCheck.swift:199–215`. The security guide acknowledges this exact limit at `SECURITY.md:2188–2191`.

**Probe.** `testReviewClipAloneExceedsQuota` let the real upload code save the metadata and returned `CKError.quotaExceeded` only for the media record. Both writes happened. The result was pending, the quota flag was false, and the owner-warning decision was quiet.

**Before 1.14.** Carry the media refusal through to the event and arming screen. Say “The event reached iCloud. Its full photo or clip is still on this iPhone because iCloud has too little space.” Keep that warning until the affected file lands or is explicitly retired. A successful tiny test alert cannot establish that the file fits.

### gpt6.2-astra-2 · High · everyday · VERIFIED

**An ordinary setting can disable all pictures under a green arming check.** With Camera and camera-motion detection off, other tripwires still work. An owner arms in Alert mode with Guided Access ready and the other checks healthy. The first screen offers “Nothing to fix.” A subsequent touch or wrong PIN gets a log entry and no photo.

The permission warning requires Camera to be enabled at `Malinois/Services/MonitoringEngine.swift:1431–1437`. The camera-off line requires Vision to be on at `Malinois/Models/ArmCheck.swift:280–283`. The first screen renders the green result and the countdown repeats the same list at `Malinois/Views/ArmingView.swift:548–563`. The responder records the event, then gates capture, including the wrong-PIN still, on the Camera setting at `Malinois/Services/MonitoringTripResponder+Responses.swift:540–545,602–606`.

**Probe.** `testReviewCameraOffBeforeArming` passed those settings to the production arming rules. The list contained no camera line and qualified for “Nothing to fix.”

**Before 1.14.** Show “Camera is off. Trips and wrong PINs will be logged without a photo or clip.” Keep the owner's setting and allow the countdown as usual.

### gpt6.2-astra-3 · High · uncommon · VERIFIED for the omitted check

**The test-alert sender can declare setup complete without confirming the requested subscription.** This is the known 1.15 item. For a Pro owner with working connectivity, build 92 accepts operation-level success as the answer for a subscription save. If the individual subscription was refused while the operation reported success, the setup is counted as complete. A successful write of the separate test record can then yield “Sent.” If iCloud refused the test subscription itself, the receiving phone can stay silent. If it refused the real tamper subscription while the test subscription works, a test notification can arrive even though that phone will miss a real alert.

`Malinois/Services/CloudExfiltrator.swift:3332–3358` installs only the operation completion handler. Lines 3587–3615 record setup success, create the test subscription if needed, and return `.sent` after saving the test record. The real alert and test subscriptions use different record types at lines 3208–3226 and 3523–3526. The displayed message already asks the owner to look on their other devices at `Malinois/Models/TestAlert.swift:45–50`. Apple exposes the success or error for each requested subscription separately. [Apple's per-subscription save result](https://developer.apple.com/documentation/cloudkit/ckmodifysubscriptionsoperation/persubscriptionsaveblock-8y9zn?changes=_2_6)

**Probe and limit.** Source inspection establishes which callback controls the verdict. I did not observe a mixed response from production iCloud. A regression probe should supply an individual failure followed by operation success and require setup to stay owed. The existing Boolean test hook at line 3334 skips the two callbacks entirely.

**Before 1.14.** Require a successful result for the requested subscription ID as well as operation completion. Preserve failures and missing answers for the retry. This directly affects the advertised test and retry features.

### gpt6.2-astra-4 · High · uncommon · SUSPECTED on build 92

**A still-photo request can end monitoring when its camera connection is unavailable.** The open brief reports one production crash on 1.13. In 92 a trip can request a still while the session reports that it is running but the selected photo output has lost its video connection. The request goes to AVFoundation. If the reported failure recurs, subsequent trips go unmonitored until the app runs again.

`Malinois/Services/CameraController.swift:1290–1309` checks capture ownership and the session's running state. It then stores the waiting request and calls `capturePhoto` without checking the selected output's video connection. The earlier crash is owner-supplied history. I did not have its diagnostic report or a physical iPhone on which to confirm recurrence.

**Before 1.14.** On the existing camera queue, require a present, enabled and active video connection for that output before registering the request. Return the existing capture failure otherwise. A regression probe should give the camera a running session with no usable connection and verify a recorded failure and continued monitoring. Verify the replacement on a physical iPhone through an ordinary camera interruption.

### gpt6.2-astra-5 · High for the published promise · uncommon · VERIFIED

**Sharing an older event can disclose a later status entry from outside its session.** Suppose a 1.13 phone records a trip, restarts before a clean disarm, and later records that unsynced events were removed to make room while disarmed. After upgrading, the owner shares the earlier trip. Its ZIP can include the later housekeeping entry. The extra disclosure shown here is the housekeeping entry and its timing.

`Malinois/Services/EvidenceExporter.swift:189–201,216–245` uses session identifiers for new records and order for older ones. A restart interruption and this housekeeping entry do not end the legacy search window. The real-world ambiguity is documented at `docs/adr/0093-a-shared-records-zip-shows-its-own-armed-sessions-status-entries-and-only-them.md:56–63` and `SECURITY.md:368–372`.

**Probe.** `testReviewLegacyShareIncludesAStatusAfterInterruption` passed those four older rows to the production ZIP selector. It selected both the interruption and the later housekeeping entry. This checks what the exporter chooses to disclose. It did not generate an attested ZIP.

**Before submission.** Qualify What's New for existing owners, as in section 3. This finding alone needs a copy change. If the unqualified promise must hold for every event, omit ambiguous legacy context from the ZIP.

### gpt6.2-astra-6 · Medium · uncommon · VERIFIED

**Starting a second arm temporarily erases a known alert-setup failure.** On the first arm, iCloud refuses setup and the arming screen warns. The owner cancels and taps ARM again on the same account with alerts still enabled. The warning disappears immediately, even if the second attempt will fail too. An owner with Guided Access ready can start the countdown in that gap.

`Malinois/Services/MonitoringEngine.swift:2467–2476` clears `alertSetupOwed` before launching asynchronous setup. The eventual answer resets it at `Malinois/Services/MonitoringEngine+ArmedCheck.swift:55–67`. The list consumes it at `Malinois/Models/ArmCheck.swift:218–223,335–337`. This happens even when iCloud's failure was recognized correctly, independently of finding 3.

**Probe.** `testReviewRearmingAfterSubscriptionFailure` forced two setup failures. It observed the warning on the first arm, its absence on the second arm before any new setup completed, and its return after the second refusal.

**Before 1.14.** Keep the last confirmed failure for the current account and settings until setup succeeds. During the retry the screen can say “Checking again.” No extra confirmation is needed.

### gpt6.2-astra-7 · Medium · uncommon · VERIFIED

**Settings can say that clips include sound while arming configures the camera to record silently.** An owner previously enabled audio for single-camera clips. After resetting iOS privacy permissions, they allow Camera again and leave the Sound tripwire off. The saved clip-audio switch is still on. Microphone permission is now undecided. Settings says “Clips include sound from the microphone.” The arming screen gives no microphone warning. [Apple's guide to resetting privacy settings](https://support.apple.com/guide/iphone/reset-iphone-settings-iphea1c2fe48/27/ios/27)

`Malinois/Views/SettingsView.swift:343–352,398–405` uses that caption for an enabled switch with undecided permission and asks for permission on enabling the switch. The ARM action asks only for Camera at `Malinois/Services/MonitoringArmingFlow+PIN.swift:39–49`. The engine requires an actual microphone grant for clip audio, but warns only on denial at `Malinois/Services/MonitoringEngine.swift:1439–1449,2412–2420`. The movie session takes its microphone input from this decision at `Malinois/Services/CameraController.swift:773–779`.

**Probe.** `testReviewSavedClipAudioAfterPrivacyReset` started with the simulator's real undecided microphone permission and the retained setting. On arming, the preference was on, the camera's audio was off, and the arming list had no microphone warning. The test checked the session configuration rather than playing a physical recording.

**Before 1.14.** Give undecided permission its own Settings caption and arming notice whenever the chosen clip needs audio. “Microphone access has not been granted. Clips will be silent.” Offer the existing permission request where iOS can present it.

### gpt6.2-astra-8 · Medium · uncommon · VERIFIED

**A disarm can sync successfully while its iCloud alert is dropped for good.** A Pro owner disarms with alerts on. iCloud accepts the history entry but refuses the separate notification record. The entry is marked synced. Another iPhone can fetch it on a later refresh, but a fresh disarm has no subsequent attempt to create that alert. The direct path to the originating iPhone's paired Watch is separate.

`Malinois/Services/CloudExfiltrator.swift:1225–1249` reports the two outcomes separately. `Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:155–166,281–283` decides the history row's sync state from the first alone. The extra attempt at `Malinois/Services/MonitoringCloudCoordinator+PendingSweep.swift:88–118` covers late disarms in an upload pass. The regular sweep excludes synced rows at lines 182–188. The code expressly treats the live signal as best effort. My objection is the consequence for someone relying on that notification.

**Probe.** `testReviewCurrentDisarmSignalIsSeparate` accepted the history write and refused just the signal. It observed both writes, a successful history result, a failed alert result, a synced row, and a fresh event outside the late-alert fallback.

**1.15.** Track the unsent signal separately and retry using its existing event-specific identity and account, respecting subsequent opt-outs and the policy for grouping old alerts. Clarify the present behavior before 1.14 ships.

## 3. Wrong claims and replacement wording

| Location | What an owner could reasonably infer | Wording I would use |
|---|---|---|
| Approved 1.14 What's New, line 1 (`_REVIEW_PROMPT_OPEN.md:34`), and `README.md:377–381` | “Lists anything that won't work” and “a full iCloud once an upload … has met it” include cases the app already has enough information to recognize. Findings 1, 2, 6 and 7 give counterexamples. | “Before you arm, Malinois shows the problems it has detected with recording, alerts and backup. If the Event Log can't be saved, it asks you to confirm before starting.” |
| Settings → Capture, `Malinois/Views/SettingsView.swift:343–352` | “Clips include sound from the microphone” appears while the microphone permission is undecided. | “Allow microphone access to include sound. Until then, clips are video only.” Reserve the existing affirmative wording for a grant. |
| Approved What's New, line 3 (`_REVIEW_PROMPT_OPEN.md:34`) | “Home lists your other devices that are armed” suggests each physical phone has a row. Two phones left on the same default label can merge, hide one another, or both disappear from the list when one disarms. The README correctly describes this at lines 553–562. | “Home shows the last reported arm status and battery for your other devices. Give each iPhone a different Device label so it appears separately.” |
| Approved What's New, line 5 (`_REVIEW_PROMPT_OPEN.md:34`) | “Only the status entries of the event's own armed session” includes older events despite finding 5. | “For events recorded with 1.14, shared ZIPs use the session recorded with the event. For older events, Malinois estimates the session from the log, so a later status entry can be included.” |
| `README.md:486–494` | The description of a live disarm writing a second record and raising an alert omits what happens when just that write fails. | “After saving the disarm to iCloud, Malinois tries to send a separate alert. If that alert can't be saved, the disarm can appear in your other devices' logs without a notification.” |

I would keep the test-alert feature and clarify the last step in What's New, line 2. “Send a test, then check each device you plan to rely on for the notification.” The sender reports the outcome of its own attempts. It receives no receipt proving an alert appeared on a particular screen.

## 4. Where I went

- **PIN, recovery and account boundaries.** I followed the locked-Keychain branch into the protected-data notification and recovery UI at `Malinois/Views/RootView.swift:18–20,87,123–140`. A sealed PIN read waits for unlock. I followed the restrictive account-change handling at `Malinois/Services/CloudEnrollment.swift:127–160,405–424` and the account check before queued cloud writes. I found no evidence in these paths of a PIN bypass or an upload to another account.
- **Shared evidence.** The exporter checks current facts and attachment bytes against the signed revision and checks the bytes copied into the bundle at `Malinois/Services/EvidenceExporter.swift:63–75,130–140`. The Mac verifier checks archive names and compares independent archive readings before extracting at `MalinoisVerifier/MalinoisVerifier.swift:96–149`. **Verified boundary.** `testReviewSessionFieldCoverage` confirmed that ordinary new records are grouped by a session ID that is deliberately excluded from each record's signed facts, as specified at `Malinois/Models/Event+Evidence.swift:15–33` and ADR 0095, lines 104–106. A recipient can authenticate the records and the list disclosed at export. They cannot independently attest from those signatures which session each record was assigned when first recorded. This matters to a recipient assessing a restored log. The probe used ordinary records and intact data.
- **Other devices and history.** I followed Home's list to the name-keyed selection at `Malinois/Views/HomeView.swift:145–148` and `Malinois/Models/Heartbeat.swift:104–136`. It excludes records from a different enrolled account. The last-heard time is a useful part of the display. Unique device labels and a recent report are real preconditions for interpreting it. I also checked rapid countdown cancellations. `testReviewRepeatedCountdownCloudRoundTrip` took a history row with two cancellations 15 seconds apart through the production cloud encoder and decoder. The cloud copy kept the first time and omitted the count, exactly as `README.md:1338–1342` discloses. I would keep that distinction in recovery guidance.
- **Test coverage.** The five ReviewProbes methods above were added to `Item152AssetStallDeadlineTests` in scratch. The re-arming probe ran in `Item248RoundKTests`. The microphone and legacy ZIP probes ran in `Item248RoundLTests`. Each run used `xcodebuild -scheme Malinois … -only-testing:MalinoisTests/<class>/<method> test`, in sequence. For cloud probes I injected outcomes at the save boundary and exercised the app's real upload, state and warning code. I would keep regression tests for “one write succeeds and the next fails” and “the old failure is still known while a new attempt waits.” Single success/failure fixtures hide both cases.
- **Limits.** I did not rerun the previously passing full suites or inspect the archived binary. The simulator received no permissions and was deleted after testing. I did not exercise live CloudKit, push delivery, a paired Watch, App Attest, physical Guided Access, a hardware camera interruption, or App Review. The reported 1.13 crash and earlier release-test results come from the open brief. My release decision concerns the reproducible gaps in this source snapshot and the consequence of the known camera failure.
