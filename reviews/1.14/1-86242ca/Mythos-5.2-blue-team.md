What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# Malinois 1.14 (92) at 86242ca: blue-team report by Mythos

Reviewer: Mythos 5.2 (claude-mythos-5-2), in Claude Code, 2026-11-17. Brief: `_REVIEW_PROMPT_MYTHOS_BLUE.md`
(written by the reviewer at the owner's request). Inputs: the snapshot, the red-team report
`_REVIEW_REPORT_mythos.md` with its notes in `_REVIEW_NOTES_mythos/`, and the public repository as read today.

## 1. Summary for the owner

This report takes fifteen things Malinois promises an owner and asks of each, under every condition that can
break it: is it kept; if not, are you told in time; or does it fail without a word.

**The count.** 89 cases across the fifteen promises:

| Verdict | Cases | Meaning |
|---|---|---|
| HOLDS | 21 | The promise is kept. |
| SAYS SO | 21 | It is not kept, and a screen you will see tells you in time. |
| SILENT | 42 | It is not kept and you are not told in time. |
| UNKNOWN | 5 | Only a device can say. |

**Where the silent cases sit.** Not in the lock: the PIN, the log's own writes and the evidence format hold.
Thirteen of the 42 are in two promises, "my other devices alert me" and "it goes to my iCloud", and they come
from a handful of causes. Most of the rest are things the phone knows about itself and tells Home but not the
screen you look at last.

**What to build first.** Seven controls close 19 of the 42, and they are the 19 that matter most:

1. **One check at the arm** that repeats every line Home would show and refuses to arm when the log cannot
   be written (K1). Closes 8.
2. **Verify iCloud access in onboarding**, and stop the welcome screen saying backup and alerts are included
   before it is done (K2). Two of K1's eight then stop happening, where K1 alone only announces them.
3. **Give the alert burst an end** (K3). Closes 1 case, the one with the widest reach: every long incident.
4. **A timed retry of uploads while armed**, at each heartbeat (K5). Closes 2.
5. **A budget of its own for other devices' incidents** (K4). Closes 1.
6. **A short report after each armed session, and a test alert** (K10, K9). The report closes 3. The test
   alert closes none by itself; it lets you check the whole alert path on your own devices at any time,
   which no test does today.
7. **The verifier's four wording fixes** (K17). Closes 4.

The other 23 silent cases are spread over thirteen smaller controls (section 4).

**What needs your decision, not work:** how a burst should end (K3); whether the first records of a session
are protected from the limit (K13); whether the microphone gets an indicator of the app's own (K18); whether
the signal-loss siren stays on by default in Stealth and Alert (K19); whether to try an alert for a phone
that has gone quiet (K22).

**Limits of this report.** Nothing ran on a device or simulator. Verdicts come from reading the code and
from pure pieces of it run on a Mac. In the tables, L means I read the code myself, F means a fork of the
red-team session read it, R means it was run. IDs such as A1 or B3 point to the red-team report's sections,
which hold the line numbers.

## 2. What the public is told

A promise here is what an owner reads before trusting the app: the public README, the store listing, the
support page, the welcome screen and the arming screens. I read the local copies; a background agent read
the live repository (README.md and SECURITY.md on `main`) and reported in its own words.

- The public README's table of "what you'll find afterwards" is careful row by row. Its first row ties
  iCloud copies and alerts to "verified iCloud access" and a connection. It names no step, no Settings path
  and no consequence for what was recorded earlier. The disarm-alert row attaches no such condition.
- The public README says nothing about alerts arriving quietly after the first three. The public
  SECURITY.md states the rule with both numbers, far down, under the iCloud reference section.
- Neither says in one sentence that a phone switched off, taken or cut off alerts nobody by its silence. The
  nearest are the restart row ("the next time Malinois runs") and the heartbeat paragraphs of SECURITY.md.
- The README says size limits remove records and names the 2 GB cap. The counts and the order are in
  SECURITY.md only.
- The signal-loss siren is in the README's table with its two conditions. That it sounds in every response
  mode is in SECURITY.md only.
- The public SECURITY.md is about 176,000 characters. It opens with sections written for an owner (what to
  enable, what to look at when you come back). The rules on verification, quiet alerts and the limits are
  further down, in its reference sections.

So for this report a limit stated only in SECURITY.md counts as SILENT: the question is what the app or the
short texts say at the moment it matters.

## 3. The promises, case by case

### P1. Only the 5-second hold and my PIN end an armed session

- Made in: public README, "Try it out", step 5; the PIN setup screen (`PINViews.swift:198`).
- Kept by: `ArmedView.swift:44-49`, `:81-85`; `ArmingView.swift:554-556`;
  `MonitoringArmingFlow+Transitions.swift:195-207`; `KeychainService.swift:379-394` (L).
- Proved by: the PIN service on a real Keychain (F). The hold, the pad and the pad's link to the disarm: no
  test (red-team G3). See K-T in section 5.2.

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| Person at the phone, no PIN | HOLDS | 5 wrong PINs then 30 s doubling to 1 h; each wrong PIN recorded with a photo (L) | |
| Phone restarted or app killed | SAYS SO | "Monitoring interrupted" at the next launch; the re-arm's countdown needs the PIN to stop (L) | K22 |
| Someone with the iPhone passcode reinstalls and sets a new PIN | SAYS SO | The owner's PIN no longer works and the log is gone; the README says this is the sign (L) | K21 |

### P2. The Event Log, Settings and Test Sensors open only with my PIN, or my face where I allowed it

- Made in: public README, opening ("a PIN-gated Event Log").
- Kept by: `HomeView.swift:59-86`, `:188-195`, `:211-218`; the app-switcher cover, `MalinoisApp.swift:331-393` (L).
- Proved by: pure helpers only; the gate inside its cover and the app-switcher cover run in no test (F).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| App sent to the background with a gate open | HOLDS | Everything closes at `.background` (L) | |
| Face or finger | HOLDS | Offered at the log and Test Sensors only, never Settings, disarm or PIN change (L) | |
| Someone guessing the PIN at the disarmed app | SILENT | Four guesses a cycle, no record, count cleared by the next correct PIN (B4) | K14 |
| Someone with the passcode and a computer backup | SILENT | The log is in the backup, outside the PIN; said only in SECURITY.md's third tier (D) | K21 |

### P3. While armed, a move, tilt, touch, unplug or approach makes a record and a photo or clip

- Made in: public README, opening and table row 1.
- Kept by: the tripwires and `MonitoringTripResponder+Responses.swift` (F; `:274-420`, `:574-612`, `:686-704`
  L); the record is journaled before anything else (`EventStore.swift:364-385`, L).
- Proved by: the real engine with a stand-in camera and driven sensors (F). No real capture runs in a test.

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| The good path | HOLDS | Every trip in every engine state reaches a record; none is dropped during a capture (F) | |
| Thresholds and Guided Access's own Motion and Touch options | UNKNOWN | Needs a device (capture notes, LEAD-b; docs notes, D7e) | 5.3 |
| Microphone lost for 30 s or more | SAYS SO | "Sound unavailable" and "restored" entries, three a session (F) | |
| Microphone lost again and again for under 30 s | SILENT | 200 outages of 29.5 s: deaf 93 % of the time, no entry (F, R) | K10 |
| Motion sensor stalls | SAYS SO | Restarted; the first stall of a session is recorded (F) | |
| Camera cannot capture | SAYS SO | The reason is on the record and on Home (F) | |
| Vision gets no frames after the camera was shut down | SILENT | No watchdog, no entry; Home's notice is cleared (B2) | K11 |
| Vision left on the wrong lens after a tap (camera Rear) | SILENT | Nothing returns the camera to the set lens (B2) | K11 |
| Proximity on an iPad | SILENT | It can never fire and no screen says so (F, capture F-6) | K1 |
| Dark room, Illumination on Always, warning on screen | SILENT | No capture is lit while the warning is up (B6) | K16 |
| More than 15 triggers a minute | SAYS SO | One "sustained activity" record with a count, a still every 20 s; the README's table says so (F) | |

### P4. Leaving, closing or restarting the phone leaves a record

- Made in: public README, table rows on a forced restart and on closing Malinois.
- Kept by: `MonitoringEngine.swift:753-762` (the record as the app leaves the screen), `:503-600` (the marker
  and the record at the next launch), `:656-698` (the re-arm) (L).
- Proved by: engine tests (F).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| Sent to the background | HOLDS | "Monitoring interrupted" at once, sent on Pro; the return says how long nothing was watched (L) | |
| Killed or restarted, and opened again later | SAYS SO | The record and its cause appear at the next launch (L) | |
| Killed twice within 90 s | SAYS SO | Not re-armed; Home says so and a record is written (L) | |
| Guided Access ended while armed | SAYS SO | A status entry in the log; no alert on any device (red-team A8) | K6 |
| The phone never runs Malinois again | SILENT | Nothing watches for silence; said in the private README, in no short text (L) | K21, K22 |

### P5. When something trips, my other devices and my watch alert me (Pro)

- Made in: public README, table row 1; the welcome screen (`OnboardingViews.swift:255-264`); the listing.
- Kept by: the first save of each event's record, which fires the account's subscription
  (`CloudExfiltrator.swift:3081-3111`, F); the direct relay to the watch (`WatchAlertRelay.swift`, F); the
  alert extension (`NotificationService.swift`, L).
- Proved by: nothing end to end. iCloud never runs in a test; the extensions' rules have pure tests (F).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| The good path | HOLDS | In code; end to end only by the owner's own device steps (F) | K9 |
| Network lost at the trip | SAYS SO | Siren after about 30 s when set; the record goes up, and alerts, when the network returns (L) | |
| iCloud access not verified | SILENT | Nothing leaves, nothing at the arm says so (A1) | K1, K2 |
| iCloud full or refusing | SILENT | Home's row stays green; the notice is wiped at each arm (A4) | K1 |
| An upload fails with the network up | SILENT | Not tried again until someone opens the app (A5) | K5 |
| More than three alerts inside a minute | SILENT | Every later alert has no sound, with no end (A2) | K3 |
| The account's alert subscription is missing | SILENT | Created only at an arm or a reconnect; nothing shows whether it exists (F, cloud L1) | K8 |
| A disarm's second save fails | SILENT | Its alert is never sent again (A6) | K6 |
| Receiving device never asked for notifications | SILENT | No alert is shown; Home there warns only when refused (A7) | K7 |
| Receiving device is itself armed | SILENT | The alert is discarded, not even listed (A7) | K7 |
| Watch app never opened, or no permission there | SILENT | Relayed alerts are dropped after three tries; the iPhone cannot tell (F, watch W-7) | K7 |
| Focus, Scheduled Summary, Time Sensitive off on the receiver | UNKNOWN | The app's "Ready for alerts" reads permission only (F, watch W-6) | K9, 5.3 |

### P6. What is recorded goes to my iCloud at once, so it survives the phone (Pro)

- Made in: the welcome screen; public README, table rows on switching off and on deleting.
- Kept by: the upload chain and per-record confirmation (`CloudExfiltrator.swift:590-684`, `:2946-2961`, F);
  the pending sweep (`MonitoringCloudCoordinator+PendingSweep.swift:166-322`, F; its callers L).
- Proved by: the real logic against stand-in answers; most tests skip the account lease (red-team G2).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| The good path | HOLDS | "Uploaded" is believed only on each record's own confirmation (F) | |
| Free tier | SAYS SO | Home: "iCloud backup is Pro - Malinois uploads no evidence" (L) | |
| Backup switch off | SAYS SO | Said on Home and on the arming screens (L) | |
| Another iCloud account signed in | SAYS SO | Home: "iCloud is paused"; nothing is sent to the other account (F) | |
| iCloud's copies deleted from outside | SAYS SO | Checked at launch on the 20 newest only; ten newer uploads hide a wipe (F, R, cloud C6) | K8 |
| iCloud access not verified | SILENT | As P5; earlier records never upload (A1) | K1, K2 |
| iCloud full or refusing | SILENT | As P5 (A4) | K1 |
| An upload fails with the network up | SILENT | As P5 (A5) | K5 |
| The disk is full when a record is made | SILENT | Its account binding cannot be written, so it cannot upload (F, R, cloud C5) | K1 |

### P7. What was recorded is still there when I look, and no entry can be deleted, even with my PIN

- Made in: public README, opening.
- Kept by: no delete of a live entry on any screen (F); the journal line before anything else
  (`EventStore.swift:364-385`, L); the limits (`:752-884`, `:1435-1460`, L).
- Proved by: the real store on a temporary folder, with copies taken mid-write as the "kill" (F).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| App killed between two steps | HOLDS | The journal brings the record back (F) | |
| Phone locked at launch | HOLDS | The reading waits; nothing is written over (F) | |
| Limits, with everything uploaded | HOLDS | Uploaded records and media go first, as the documents say (L) | |
| Log file damaged | SAYS SO | Set aside, never overwritten; Home line and a status entry (F) | |
| Disk full | SILENT | Saves fail; arming is still allowed; only Home says so (A4) | K1 |
| Limits, with nothing uploaded | SILENT | Oldest first; no marker on the free tier or an unverified install (B3, A1) | K13 |
| With the PIN: the status history rolled over | SILENT | 100 entries, one per changed setting per visit (B5) | K15 |
| With the PIN: camera choice, capture mode, siren ramp changed | SILENT | Not among the recorded settings (B5) | K15 |
| With the passcode: an older backup restored | SILENT | Newest records gone; signs are a new signing key and an unverified iCloud line (D) | K21 |
| "Free up iCloud space" whose answer comes late | SILENT | No entry is written; known to the project, open (F, cloud C3) | K6 |

### P8. The warning or siren happens as I set it

- Made in: the listing; Settings' response section.
- Kept by: `MonitoringEngine.swift:1557-1628`, `:1659-1681` (L); the siren player (F).
- Proved by: engine tests. The siren plays at zero volume under test; loudness is never tested (F).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| The good path | HOLDS | A running alarm is never stopped by a touch or the pad; only the PIN stops it (L) | |
| Media volume low, Siren mode | SAYS SO | Warned on the arming screen, followed each second of the countdown (L) | |
| Volume buttons usable while armed | SAYS SO | Settings tells the owner to switch them off in Guided Access (L) | |
| Sound output held by a call or another app | SAYS SO | Home notice after the session (L) | |
| Media volume low, Stealth or Alert | SILENT | No warning, though the signal-loss siren sounds in every mode (B7) | K19 |
| Flood, "Alarm on suspected attack" off | SILENT | A faded alarm is never restarted (B1) | K12 |
| Signal lost for 30 s in Stealth or Alert | SILENT | Full-volume siren; said in Settings and the README, not at the arm (red-team E) | K19 |

### P9. Before I walk away, the arming screen tells me what will not work

- Made in: the arming screens themselves; the code states the purpose (`ArmingView.swift:457-460`).
- Proved by: one test, for the backup-off line (`Item120ScreensTests.swift:68-78`, F).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| Backup off, camera or microphone refused, Guided Access off, no passcode, low volume in Siren mode | SAYS SO | `ArmingView.swift:461-472` and the Guided Access step (L) | |
| iCloud unverified or refusing, log unwritable, alerts not set up, a tripwire that cannot run | SILENT | Read by Home only (A4) | K1 |

### P10. When I come back, Home and the Event Log tell me what happened

- Made in: public README, "When you come back".
- Kept by: "Armed for" above the pad (`ArmedView.swift:211-218`); "Last armed" (`HomeView.swift:374-378`);
  "(N new)" (`EventStore.swift:647-650`) (L).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| An incident while away | HOLDS | Counted as new and listed (L) | |
| The log could not be read | SAYS SO | Home's red line; the Event Log's own empty-state sentence is wrong then (F, store L8) | K10 |
| A status entry that matters: Guided Access ended, a signed record gone | SILENT | Home's count leaves out every status entry (F, store S-5; L) | K10 |
| A tripwire was down for part of the session | SILENT | Nothing on Home; at most an entry among the others (P3) | K10 |

### P11. Nothing about my events leaves the phone except to my own iCloud; without Pro nothing leaves

- Made in: public README, opening and "Check it yourself"; the privacy policy.
- Kept by: the private database only, no other network code (F; the README's own search); the tier check
  before any upload (`MonitoringCloudCoordinator+Transfers.swift:140-165`, L).
- Proved by: `Item183InvariantTests.testAFreeInstallsRecordsStayOnThePhone`, named in the public README (F).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| Any upload | HOLDS | Private database, default zone; no shared or public database, no share links (F) | |
| Alert text on a lock screen | HOLDS | Fixed sentences; no device, sensor or evidence detail (F) | |
| System log | HOLDS | Nothing sensitive at the public level (F) | |
| The iPhone's own backups | SAYS SO | Settings says they include the evidence (L) | |
| A shared ZIP waiting in the temporary folder | SILENT | Not under the evidence files' protection class (F, docs D7b) | K21 |

### P12. Anyone being recorded is shown that recording is on

- Made in: the privacy policy (`store/PRIVACY_POLICY.md:23-25`); the review notes.
- Kept by: the REC badge and the brightness floor (`ArmedView.swift:121-137`; `MonitoringEngine+Screen.swift:45-57`, L).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| Camera live on the armed, arming and test screens | HOLDS | The badge cannot be switched off; brightness is raised (L) | |
| Microphone alone: Sound on, camera off | SILENT | No badge, screen at zero; only iOS's own dot (red-team E) | K18 |
| Camera still stopping just after a disarm | UNKNOWN | Home has no badge; needs timing on a device (F, apple P4) | 5.3 |

### P13. A bundle that passes the verifier is what my phone signed

- Made in: public README, "Checking an evidence bundle"; the verifier's own PASS words.
- Kept by: `EvidenceVerifier.swift:141-194`; `EvidenceBundle.swift:298-392`; `MalinoisVerifier.swift:96-316` (L).
- Proved by: 159 Mac tests; 226 of 254 mutants killed; 11,094 single alterations, none passing (F, R).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| Record, attachment or statement altered; built-in root | HOLDS | Refused in every run (L, R) | |
| A real App Store attestation | UNKNOWN | No test parses one; the built-in root certifies nothing in any test (red-team G5) | 5.3 |
| The reader passes `--root` | SILENT | Any root passes and the report says "Apple" (C1) | K17 |
| The trust service cannot be reached | SILENT | Reported as a bad chain (C2) | K17 |
| The sender describes the event falsely | SILENT | The report never prints what the record says (C3) | K17 |
| The reader compares the key | SILENT | Eight characters are printed (C4) | K17 |

### P14. Another device of mine has a copy that the person at the phone cannot reach (Pro)

- Made in: public README, "Where to look" (copies go to your own account and devices); the code's stated
  purpose (`MonitoringEngine.swift:884-891`).
- Kept by: the pull on each alert (F); `EventStore.swift:599-611` (L).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| Receiving phone with fewer than 500 incidents of its own | HOLDS | The copy is merged and never replaces a record of the phone's own (L) | |
| Other devices' status entries | HOLDS | A budget of their own since 1.13 (L) | |
| Receiving phone with 500 incidents of its own | SILENT | The copy is removed as it arrives (A3) | K4 |

### P15. What ships is what was tested, and nothing private is published

- Made in: `tools/release/README.md`; public README, "What this repository is".
- Kept by: the gate, the archive gate, the public stage and push (F).

| Condition | Verdict | Evidence | Control |
|---|---|---|---|
| A failing, short, skipped or crashed test run | HOLDS | Refused by the gate and the archive gate (F, R) | |
| A test hook in a Release build | HOLDS | Every one is inside `#if DEBUG` today (L, F); the check for it is weaker than it says (red-team F) | K20 |
| A ThreadSanitizer run with fewer tests, or none | SILENT | No expected count (L); none of the 17 newest classes is in its list (F) | K20 |
| A local path or the wrong author in the public copy | SILENT | The sweeps miss this Mac's path forms; the author is printed, not checked (F, R) | K20 |
| The Release build behaves as the tested Debug build | UNKNOWN | The suite runs Debug only, by design (F) | 5.3 |

## 4. Controls

Each control: what changes, where, what you would see, a test named for the outcome, and what stays open.

**K1. One check at the arm.** A single function answers "what will not work this session", feeding both Home
and the arming screens, so the two cannot disagree.
- Lines: iCloud not verified; iCloud refused the last upload; the alert subscription is missing; the log
  cannot be read or saved; free space below a floor; a tripwire that is on but cannot run (Proximity on an
  iPad, Vision on battery); the watch cannot show alerts.
- Refuses to arm, with the reason, when the log cannot be written. Everything else warns.
- Where: beside `HomeView.iCloudPauseLine` (`HomeView.swift:41-45`); shown by `ArmingView.armTimeNotices`
  (`ArmingView.swift:461-472`); the refusal in `MonitoringArmingFlow.beginArming`
  (`MonitoringArmingFlow+Transitions.swift:8-31`). Stop `resetWatchNotices()` clearing a refusal
  (`MonitoringCloudCoordinator.swift:117-121`); clear it on a successful save.
- Test: "the arming screen says every thing Home says", one case per line, on a rig that takes the real
  account lease.
- Still open: what iOS hides (Guided Access's options).

**K2. Verify iCloud access in onboarding.** Ask at the end of the welcome screen on Pro, or at the first
ARM, while the phone is disarmed and Guided Access is off. Until it is done, the welcome screen says
"after you verify iCloud access" (`OnboardingViews.swift:255-264`).
- Test: "a new install that arms without verifying is told so before the countdown".
- Still open: an owner who declines; K1's line covers it.

**K3. Give the burst an end.** (Decision: which.) Either let one tamper alert through with sound every few
minutes while a burst runs (`AlertBurst.swift:62-68`), or never quiet a relayed alert whose event is seconds
old (`WatchRelayInbox.swift:173-182`), or both. Separately, a flood's 20-second stills need not each raise
an alert: one for the flood and one every few minutes it continues.
- Test: "a phone carried for an hour taps the owner at least every N minutes", replacing
  `Item170ReviewTests.testABurstOutlastingItsRecordStaysQuiet`.
- Still open: a re-upload of hundreds of records makes a few more alerts than today.

**K4. A budget for other devices' incidents.** A fourth pool in `EventStore.countEvictionOrder`
(`EventStore.swift:856-884`), or shed the owner's own attributed records before copies.
- Test: "a phone with 500 incidents of its own still shows the other phone's incident".

**K5. Retry on a timer while armed.** At each heartbeat (every five minutes), if anything waits, start the
sweep (`MonitoringCloudCoordinator+PendingSweep.swift:194`).
- Test: "an upload that failed once goes up within ten minutes with nobody touching the phone".
- Still open: a server that refuses for longer; K1 and K10 report it.

**K6. Alerts that are owed stay owed.** A disarm keeps a "signal owed" mark until its alert is sent (the
project's item 242 A9). "Free up iCloud space" writes its entry when it sends its deletions (A8). Decide
whether "Guided Access ended while armed" raises an alert; I would.
- Test: "a disarm whose alert failed is alerted at the next sweep".

**K7. The receiving side.**
- An armed device keeps the alert in Notification Center: `.list` instead of nothing (`MalinoisApp.swift:244-246`).
- A Pro device with alerts on that has never been asked for notifications shows Home's warning now, not
  after the first missed alert (`MonitoringEngine.swift:1331-1341`, `:1395-1399`).
- The watch reports back whether it can show an alert, and the iPhone shows that in K1.
- Test: "a second iPhone that was never asked says so on Home".

**K8. Know the subscriptions exist.** Read them at the arm (the watch app already does,
`WatchAppDelegate.swift:230-251`), show a line in K1 when missing, and record when they had to be made
again. Widen the "iCloud still has my records" check beyond the 20 newest.
- Test: "an armed phone whose alert subscription was removed says so at the next arm".

**K9. A test alert.** A button that sends one real alert through the real path and says what to expect on
each device. See 5.1.

**K10. A report after each armed session, and a Home that counts what matters.** See 5.1. Home's "(N new)"
counts Guided Access ended, a signed record gone and a set-aside log deleted, and stops counting the owner's
own disarm (`EventStore.swift:647-650`). The Event Log's empty-state sentence changes while the log is frozen.
- Test: "a session in which Sound was down for 40 seconds says so on Home after the disarm".

**K11. Vision.** After every response under a warm policy, bring the camera back to the set lens, as the
siren's end does (`MonitoringTripResponder+Responses.swift:694-702`). Add a frame watchdog: no frame for some
seconds when frames are due means re-warm and a "Vision stopped" entry, then "resumed".
- Test: the capture fork's (`capture.md`, F-1): arm with Vision, Rear and Instant; a Touch trip; the last
  warm-up is the rear lens.

**K12. Flood alarm.** A coalesced trip starts a faded alarm in Alert and Siren modes whatever the attack
switch says (`MonitoringTripResponder+Responses.swift:330-337`).
- Test: "carry, pause ten seconds, carry on: the siren sounds again".

**K13. Limits.** (Decision.) Keep the first records and captures of each armed session out of the limit's
reach, or stop saving new media when only unsent media is left. Write the "removed to make room" entry on
every tier (`MonitoringEngine+Retention.swift:29-39`).
- Test: "five hundred paced trips do not remove the session's first clip".

**K14. Wrong PINs at Home's gates.** Store the count and the first time beside the attempts
(`KeychainService.swift:453-463`); after a correct PIN, say "3 wrong PINs since your last correct one, the
first at 14:02" before clearing (`:391`).
- Test: "four wrong PINs at the Event Log's gate are told to the owner at the next correct PIN".

**K15. Status history.** One entry per Settings visit, naming every change, so a visit costs one of the 100
(`MonitoringEngine+SettingsGuard.swift:76-86`). Add the camera choice, capture mode, clip audio, alert
message, siren ramp and scrambled pad to the recorded settings (`ProtectionSettings.swift:16-56`).
- Test: "ten Settings visits leave the earlier disarm entry in the log".

**K16. Illumination.** Light a capture while the warning is up when the setting is Always
(`MonitoringEngine.swift:1942`), or change `README.md:650`.
- Test: "with Always, the third capture of an incident in the dark is lit".

**K17. The verifier.**
- With `--root`, say in the first lines and in the PASS line that the root is not the built-in one, and
  drop "Apple" (`MalinoisVerifier.swift:74-80`, `:346-355`, `:419`).
- Read the trust evaluation's error; when it is not a verdict, print "nothing was checked", status 2
  (`EvidenceVerifier.swift:293-306`).
- Print the shared record's facts and the whole ID of the export's key (`MalinoisVerifier.swift:538-544`, `:723`).
- Compare README.txt with the built-in text and say when it differs.
- Tests for the twelve unpinned guards (`tests.md`, section 3.1).

**K18. The microphone.** (Decision.) Either an indicator of the app's own while Sound is on, or a sentence in
the review notes and the policy that iOS's indicator is the indication. Today the review notes say recording
is always indicated.

**K19. The siren.** Show the low-volume warning in every mode while "Alarm on suspected attack" is on
(`MonitoringEngine.swift:1490`). On the arming screen in Stealth and Alert, say that a 30-second loss of
signal sounds the siren. (Decision: whether that default stays on for Stealth.)
- Test: "in Stealth with the attack alarm on and the volume at zero, the arming screen warns".

**K20. Release tools.** Give the ThreadSanitizer run an expected count and build its list from the test
target (`run-gate.zsh:42-54`, `:149`; `archive-gate.zsh:52`). Check the public commit's author before the
push. Add this Mac's path forms to the sweeps. Scan symbols, not only names, for test hooks.
- Tests, in the tools' own suite: "a ThreadSanitizer log with no tests fails the gate"; "a public commit
  under another author stops the push".

**K21. Words.** Five sentences, on the welcome screen, the arming screen or the public README's opening,
whichever is read at the moment: backup and alerts start after you verify iCloud access; a phone that is
switched off or taken alerts nobody by going quiet; after three alerts in a minute the rest are silent
(until K3); someone with your iPhone passcode and a computer can read the log from a backup; the signal-loss
siren sounds in every mode.

**K22. An alert for silence.** (Decision and a trial.) Each heartbeat wakes the receiving device, which
pushes back a pending local notification, "no word from this iPhone for 15 minutes". If the beats stop, it
fires. iOS limits silent pushes, so this needs a week on a real pair before any promise is made.
- Test: the trial's own record: how many of a week's beats arrived, and how many false alarms a day.

Two controls carry no test of their own. K18 is a decision; if the indicator is chosen, its test is "with
Sound on and the camera off, the armed screen shows the microphone is live". K21 is words; the project's
existing checks of named texts can hold the five sentences.

## 5. Detection from now on

### 5.1 In the app

| Part | Tells the owner today | Missing | Control |
|---|---|---|---|
| Motion | First stall of a session | | |
| Sound | Outages of 30 s or more, three a session | Total time deaf | K10 |
| Vision | Nothing | Frames stopped; which lens | K11 |
| Proximity | Nothing | Cannot run on this device | K1 |
| Camera | Why a capture failed | An interruption that ends without a capture | K11 |
| Uploads | "Refused" on Home after a trip | Anything at the arm; anything while armed | K1, K5 |
| Alerts | Notifications refused on this device | Never asked; subscription missing; watch not ready | K7, K8 |
| Log | Cannot read, cannot save, set aside | Free space; at the arm | K1 |

**The test alert (K9).** One button on Home or in Settings, behind the PIN.
- It writes one real record marked as a test and sends it the way a trip is sent. Other devices show the
  usual tamper alert; the app says beforehand "your other devices will show one tamper alert now".
- It reports each step it can see: saved to iCloud at 14:02; the subscription exists; the watch answered.
  What it cannot see (the alert on another iPhone) it asks you to confirm.
- It does not count toward a burst and its record reads "Test alert" in every log.
- Test: "a test alert on an unverified install says why it could not be sent".

**The session report (K10).** A card on Home after each disarm, from records and counters the app already
has plus two new ones (time deaf, time without Vision frames):
- armed from 09:12 to 11:40; 3 events; 3 uploaded; 3 alerts sent, 3 with sound;
- Motion ran throughout; Sound was down 40 s; Vision watched through the rear lens throughout;
- the siren was not needed; nothing was removed to make room; iCloud accepted every save.
A line turns orange when it is not the expected one. The same lines go into the log as one status entry, so
the report is kept and, on Pro, reaches the other devices.

### 5.2 In the build

- **Scenario tests, named for the owner's outcome**, on a rig that takes the real account lease by default:
  the test names given under each control above, plus "a new install: what uploads?", "a theft that lasts an
  hour: how many alerts with sound?", "a full disk: can the owner arm, and what are they told?".
- **K-T. A UI-test target with two tests**: the pad opens only after a five-second press; and Home returns
  only after the right PIN is typed on that pad. These are the two things the whole app rests on and no test
  touches them today.
- **Mutation testing as a routine** on the files where one changed character matters: the evidence core and
  verifier (the fork's scripts did 254 mutants on the Mac lane), `AlertBurst.swift`, the eviction-order
  functions, the lockout rules in `KeychainService.swift`. Pass means no surviving mutant among guards.
- **The gate**: K20.
- **A rule for new rulings**: before one is accepted, three written lines: what the owner sees in the
  ordinary case, in a theft, and when the other person has the PIN.

### 5.3 On devices, repeated on every iOS release

1. New install on Pro: arm before verifying iCloud access; trip; note what each screen said.
2. Verified: trip; time to the alert on the second iPhone, the iPad and the watch.
3. Carry the phone for ten minutes; count alerts with and without sound on each device.
4. Disarm, re-arm, trip within two minutes: does the alert have sound?
5. A receiving phone holding 500 incidents of its own: does the other phone's incident appear?
6. Network on, uploads failing for a minute during a trip: when does the alert arrive, phone untouched?
7. Signal lost for 30 s in Stealth and in Alert, with the media volume at zero and at full.
8. Camera Rear with Vision: tap once, then wave at the rear lens.
9. Camera Auto, phone face down, Portrait Orientation Lock on: which lens takes the photo?
10. Guided Access with its Motion option off, then its Touch option off: tripwires and the hold.
11. Charging held at 80 %: a false Power trip? Then a real unplug.
12. An incoming call under Guided Access with Sound on, in Siren mode.
13. Focus, Sleep and Scheduled Summary on the receiver: the first alert, and the fourth.
14. Fill the phone's storage: arm, trip, read Home.
15. Fill iCloud: arm, trip, read Home and the other devices.
16. Forced restart mid-session: the log and the "Last armed" line afterwards.
17. Just after a disarm: is the camera's own indicator still lit on Home, and for how long?
18. The verifier on a real App Store bundle in Terminal, then in a sandboxed shell.

### 5.4 In the field, with no telemetry

- Crash reports in Xcode's Organizer: the project already reads them two weeks after each release.
- The session report gives an owner something exact to read out in a support mail. A "copy this report"
  button, sent only when the owner chooses, would serve as the app's telemetry.
- Support mail and store reviews, sorted by the fifteen promises: a second report against the same promise
  is the signal to re-open its row.

## 6. Response when a break is found

1. Name the class, not the instance: "an alert the phone believes it sent", not "the disarm signal's second
   save".
2. Find the row in section 3, or add one. Change its verdict.
3. Add the standing check for the class: a scenario test, a line in K1 or K10, or a device check.
4. Change the short text if the promise changed.
5. Say it in the release notes in the owner's words.

## 7. Work plan

| Order | Item | Kind |
|---|---|---|
| 1 | K1 the check at the arm, with K2 | work |
| 2 | K3 the burst's end | decision, then work |
| 3 | K5 timed retry; K6 owed alerts | work |
| 4 | K4 other devices' incidents | work |
| 5 | K9 test alert; K10 session report and Home's count | work |
| 6 | Device checks 1 to 7 of section 5.3, before and after the above | work, on your devices |
| 7 | K11 Vision; K12 flood alarm | work |
| 8 | K13 the limits | decision, then work |
| 9 | K7, K8 the receiving side and the subscriptions | work |
| 10 | K14 wrong PINs; K15 status history | work |
| 11 | K17 the verifier | work |
| 12 | K21 the words; K16 | work |
| 13 | K-T the two UI tests; mutation routine; K20 | work |
| 14 | K18 microphone; K19 siren defaults | decision |
| 15 | K22 an alert for silence | decision and a trial |

## 8. What I could not check

- Anything on a device: all five UNKNOWN cases, and every statement about what iOS does.
- The live store pages; only the copies in `store/` were read. The public repository's README and
  SECURITY.md were read by a background agent, whose report I used in its own words.
- The rows marked F rest on a fork's reading. I re-read the ones the red-team report marks confirmed.
- Whether each control is as small as it looks: none was built.
