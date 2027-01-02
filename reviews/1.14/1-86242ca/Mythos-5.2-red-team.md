What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# Malinois 1.14 (92) at 86242ca: red-team review by Mythos

Reviewer: Mythos 5.2 (claude-mythos-5-2), in Claude Code, 2026-11-17. Notes and proofs: `_REVIEW_NOTES_mythos/`.

## 1. Summary for the owner

**I did not get past the PIN.** Every way to end a live armed session goes through the PIN pad. I did not forge
a bundle that passes against Apple's built-in root, and I found no way to change or delete a single record
from the pad or without the PIN. The parts of the app that have had many review rounds (the PIN, the evidence
format, the verifier's reading of a ZIP) held.

**What is most at risk is the other half of the promise: that you hear about it.** The findings that matter
most are ordinary situations in which the phone looks ready and the alert or the off-phone copy does not
happen. None needs a skilled attacker. In order of what I would fix first:

1. **A new install backs nothing up and sends no iCloud alert until "Verify iCloud access" is done in
   Settings.** Only a paired Apple Watch is still alerted, directly. The welcome screen lists backup and
   alerts as included. The arming screens say nothing. Only Home has a small orange line. Events recorded
   before verifying never upload, also not after. (A1)
2. **After three tamper alerts inside a minute, every later tamper alert is silent on your other devices
   for as long as trips keep coming, with no time limit.** A phone being carried away makes a new alert
   every 20 seconds, so the audible part of a theft is about its first minute. Someone at the phone can
   start the quiet with three cheap taps. The project's own tests assert it: sixty relayed alerts in a row,
   each five seconds old, arrive silent. (A2)
3. **A phone you have used for some months keeps no copy of another device's incident.** Its log holds 500
   incidents, each disarm adds one, and copies from other devices are the first to go. Once the 500 are its
   own, a copy is removed in the same step that adds it. The alert arrives; the log it opens has nothing.
   (A3)
4. **Arming is allowed, with nothing on the arming screens, while Home knows something is wrong:** the event
   log cannot be saved or read, iCloud refused an upload, iCloud is unverified, notifications are off. The
   app never checks free disk space. (A4)
5. **An upload that fails while armed is not tried again until someone opens the app, the network path
   changes, or the Event Log is opened.** An unattended phone does none of these. (A5)

**What a person holding the phone can do without the PIN** is narrower, and each needs a particular setting
or patience: keep the siren off during a flood when "Alarm on suspected attack" is off (B1); leave the
Vision tripwire looking through the wrong lens with one tap when the camera is set to Rear (B2); push the
record of their own arrival out of the log in about half an hour to an hour of paced tripping when nothing
has uploaded (B3); guess the PIN four times at Home's gates with no record, a count the owner's next correct
PIN clears silently (B4).

**The Mac verifier** has one real hole in how it presents itself, not in its checks: with `--root` it
accepts any root, still says "certified by Apple", and the README inside a bundle, which the sender controls
and nothing checks, is where a reader would be told to use it (C1). It also reports a chain as bad when it
could not ask macOS at all (C2).

**How bad overall:** for an owner on the free tier who uses Guided Access as told, the local protection
(tripwires, capture, the PIN, the log) is in good shape. For an owner relying on Pro's alerts and iCloud
copies, items 1 to 5 mean the app can be armed and quiet in several ordinary states, and the documents'
short texts do not say so.

**What I could not do:** no iOS test could run (the session's sandbox cannot reach the simulator), so
everything about the app is from reading code, plus pure pieces of it compiled and run on macOS. Section 2
says what "confirmed" means for each finding.

## 2. How this was done, and how sure each finding is

- I read the evidence format, the Mac verifier, the signer, the PIN and Keychain code, the disarm path, the
  engine and the arming flow myself, whole. Eight forks of this session (the same model) each read one other
  area whole: the event store, iCloud, capture and sensors, watch and alerts, the release tools,
  README/SECURITY, the store texts and Apple's rules, and the tests. Their notes are in
  `_REVIEW_NOTES_mythos/` (one file per area).
- For every finding in section 3 marked **confirmed**, I opened the code myself and read the path. Marked
  **run**: a build of the shipped source was run, by me or by a fork (the notes give the commands). Marked
  **fork**: a fork traced it in code with line numbers and I did not re-read it. Nothing is marked proven on
  a device, because nothing was.
- Runs made (macOS, scratch folders outside this one): the verifier built and run on a forged bundle; the
  trust-service probe; the CBOR timing; the alert burst rule and the watch's inbox run on crafted arrival
  times; the eviction orders; 254 mutants of the evidence core and verifier against the Mac-lane tests;
  300,000 damaged inputs to the decoders, 11,094 single alterations of a passing bundle and 20,000 damaged
  ZIPs; the release tools' own tests and crafted inputs to the gate and the public stage.
- The usage limit stopped all nine agents once, about fifteen minutes in. All were resumed and finished.

## 3. Findings

Severity is my estimate of harm to an owner who trusts the app: High, Medium, Low.

### A. The phone looks ready; the alert or the copy does not happen

**A1. New installs: no iCloud copy and no alert until "Verify iCloud access"; nothing at the arm says so.
High. Confirmed.**
- An installation gets an iCloud lease only when its stored grant names the account
  (`CloudEnrollment.swift:119-148`). The grant is written only by Settings' Verify iCloud access (`:167-191`).
  Without it, each new record is bound to no account, "a durable hold" (`:235-250`), and `authorizeUpload`
  (`:319-321`) never lets it up, also after a later verification. Home's own line says so: "Malinois won't
  upload events recorded before then" (`HomeView.swift:25`). No lease also means this phone never creates
  the alert subscriptions. The direct relay to a paired Apple Watch does not depend on iCloud (the watch
  fork's reading of `WatchAlertRelay.swift:108`), so the watch is still alerted.
- The welcome screen shown right after PIN setup lists "Evidence backed up to your private iCloud. Uploading
  starts as soon as a tamper fires" and "Alerts on your other Apple devices" under "Included during the
  trial" (`OnboardingViews.swift:255-264`). Nothing in onboarding, the first-arm screen or the arming screens
  mentions the step (no match for "erif" in `OnboardingViews.swift`, `FirstArmBriefing*.swift`,
  `ArmingView.swift`, `PaywallView.swift`).
- The arming screens repeat Home's backup-off, camera and microphone notices only
  (`ArmingView.swift:461-472`). Item 120 added those because "Only Home showed them, after the disarm".
- On such an install the "removed to make room" entry is not written either: events held for good are left
  out of it (`MonitoringEngine+Retention.swift:44-56`), which is every event there.
- Documents: both "Try it out" lists and the defaults table read as if backup and alerts work at once
  (`README.md:7-25`, `:85-111`, `:901-920`; `_PUBLIC_README.md:28`, `:37`, `:41`). The step is stated in full
  only in `SECURITY.md:250-272`, `:1373-1378` and in the spare-iPhone section (`README.md:723-726`).
- Fix direction: ask for the verification in onboarding or at the first arm on Pro; put Home's paused line on
  the arming screens; say the step in the welcome screen and the quick-start texts. The rule that earlier
  records never upload looks deliberate (an account verified later must not receive them); if it stays, the
  owner has to be told before the first arm, not after.

**A2. The burst rule silences every tamper alert after the first three, with no end. High. Confirmed; run by
the fork.**
- `AlertBurst.swift:20-25`: three alerts within 60 seconds start a burst; `:62-68`: an arrival is quiet while
  it follows the burst's last by less than 150 seconds, "however long it runs"; `burstLast` is set on every
  quiet arrival. Quiet means passive level, no sound, and the body replaced by "one of many alerts arriving
  at once" (`NotificationService.swift:43-47`). The same rule runs in the watch's extension and on the
  watch's relayed copies.
- The rule reads arrival times only. A re-upload after "Delete Data from iCloud" (its reason: 334 alerts on
  the owner's iPad) and a live incident look the same to it.
- The armed phone supplies the cadence. Every trigger is a new record and a new alert; in a flood the phone
  writes a new record every 20 seconds (`MonitoringEngine.swift:2029`). The fork's run of the shipped file:
  three trips in 40 seconds, then one every 149 seconds for six hours: 151 alerts, 3 loud, the last loud one
  at 40 seconds (`watch.md`, section 5.1).
- Three ways it bites: a real theft is audible on the other devices for its first minute only; the person at
  the phone can spend three cheap taps first and then act; and each receiving device keeps one count for
  all senders, so a noisy device quiets the alerts about another. A fourth, not measured: the owner's own
  disarm raises tamper alerts before the PIN is typed (the code says so, `DisarmEntryCoordinator.swift:52-56`),
  so a re-arm followed by a grab within 150 seconds of the last of them may never tap.
- The suite pins this as intended. `Item170ReviewTests.swift:234-243` requires sixty alerts at 40-second and
  at 120-second spacing to all be quiet, and its comment records the earlier bounded behaviour as the fault
  ("loud again at the 53rd, and after the hour"). `:287-300` requires sixty relayed tamper alerts, each five
  seconds old, to be passive on the watch. A bound would turn the suite red.
- Documents: "the rest of that burst arrive quietly" (`README.md:493-496`, `:766-772`); `SECURITY.md:1491-1495`
  gives both numbers but not that there is no limit or that live trips count; `README.md:804-807` and
  `SECURITY.md:1263-1265` tell the owner to expect an alert about every 20 seconds in a sustained run. The
  public README and the support page do not mention the rule (`store/support.html:216-217`, `:231-232` say
  tamper alerts get through Focus).
- Fix direction: give a burst an end (for example one loud alert every few minutes while it runs); never
  quiet a relayed alert whose event is seconds old, since a re-upload never relays; do not count the alerts
  the owner's own disarm raised.

**A3. A phone with 500 incidents of its own keeps no copy of another device's incident. High for an owner
with two devices. Confirmed; the order run by the fork.**
- `EventStore.swift:599-611`: `merge` inserts the copies, then applies the count limit in the same call.
  `:856-884`: within the incident budget (500, `:151`) copies from other devices are taken first.
- Every disarm adds an incident of the phone's own: the hold's first touch is a Touch trip
  (`ArmedView.swift:155-166`), and marking it the owner's only sets a flag (`EventStore.swift:2357-2365`); the
  limit never reads the flag. A phone armed daily reaches 500 in months.
- From then on each arriving copy is the only copy in the budget and is removed at once. The alert text is
  fixed ("Tamper detected on your device."), so without the copy the owner cannot see which device, what
  tripped or the photo on that phone.
- `docs/adr/0088-...md:37-38` accepted this: "no document promises otherwise, and a phone rarely gets there".
  The second half does not hold for regular use.
- Fix direction: a budget of their own for other devices' incidents, as ADR 0088 gave their status entries;
  or shed the owner's own attributed rows before copies.

**A4. Arming goes ahead, with nothing on the arming screens, while Home shows a fault. Medium to High.
Confirmed.**
- Only `HomeView.swift` reads `loadFailed` (`:552`, "new events aren't being saved on this iPhone"),
  `persistDegraded` (`:560`), `journalDegraded` (`:591`), `cloudPushRefused` (`:615`), the iCloud pause line
  (`:623`) and `notificationNotice` (`:443`). The arming flow and `ArmingView` read none; ARM is not held back.
- `resetWatchNotices()` clears the "iCloud refused an evidence upload" line at every arm
  (`MonitoringCloudCoordinator.swift:117-121`, called at `MonitoringEngine.swift:2214`), and a refused status
  entry never sets it (`MonitoringCloudCoordinator+Transfers.swift:225-235`). With a full iCloud, Home's row
  stays green "iCloud ready" through a session with no trips.
- No code checks free disk space (no use of `volumeAvailableCapacity`, `systemFreeSize` or
  `NSFileSystemFreeSize`). The fork traced that once the disk is full the journal, the log and media saves
  all fail and records live in memory until the app ends (`store.md`, S-3).
- Fix direction: one arm-time check that repeats every line Home would show, and refuses or warns loudly
  when the log cannot be written.

**A5. No timed retry of a failed upload while armed. Medium. Confirmed.**
- Every caller of the pending sweep: a reconnect (`MonitoringEngine+Jamming.swift:25`), the launch, the end
  of a locked launch's wait, the scene becoming active (`MonitoringEngine+Screen.swift:84`), late evidence,
  the Event Log (`EventLogView.swift:267`). There is no timer. By the fork's reading a trip's own save makes
  three attempts with at most 4 seconds between them (`CloudExfiltrator.swift:2827-2905`, `:3006-3036`); after
  that the record waits for one of those callers.
- Related, from the fork (`cloud.md`, C4 to C6): any unclassified account-lookup error is read as "no
  account" and cancels every upload in flight (`CloudExfiltrator.swift:917-931`), where `SECURITY.md:1024-1025`
  says only a missing or different account does; a record whose binding could not be written (full disk)
  cannot upload; the check that iCloud still has this phone's records samples the 20 newest, at launch only.

**A6. A disarm's alert is not sent again when its second save fails. Low to Medium. Confirmed; known to the
project.** `CloudExfiltrator.swift:1123-1131` says so itself ("item 242's A9, for 1.14"). Open at this commit.
The row is marked synced, so no sweep picks it up.

**A7. Receiving devices that show nothing. Low to Medium.**
- An armed device discards alerts about the owner's other devices: `willPresent` answers `[]` while armed,
  so there is not even a Notification Center entry (`MalinoisApp.swift:244-246`). Confirmed. `.list` alone
  would keep it without lighting the screen.
- A device never asked for notification permission shows no alert, and Home offers the ask only after
  another device's record has arrived or iCloud was verified there (`MonitoringEngine.swift:1331-1341`,
  `:1395-1399`). So the first alert to a second device is never shown. Confirmed in those two rules; the
  whole path is the fork's (`watch.md`, W-3).
- The armed iPhone cannot tell whether its watch can show an alert; alerts relayed before the watch app has
  permission are dropped after three tries (fork, rule run: `watch.md`, W-7).

**A8. Status entries alert nobody. Design; fork.** "Guided Access ended while armed", "PIN changed", a camera
error and a stalled Motion sensor go up as a record type nothing subscribes to (`watch.md`, section 1). Of
these, Guided Access ending during an armed session is the one I would alert on.

### B. What the person holding the phone can do without the PIN

**B1. With "Alarm on suspected attack" off, the siren can be kept off for the rest of a flood. Medium.
Confirmed.**
- During a flood, a coalesced trip only extends a running alarm: "Extend only: a faded alarm is not started
  again" (`MonitoringTripResponder+Responses.swift:330-337`; `MonitoringEngine.swift:2147-2150`). With the
  switch on, the same trip raises the warning again (`MonitoringEngine+Jamming.swift:137-159`).
- The alarm ends 8 seconds after the last trip, 28 with the ramp (`MonitoringEngine.swift:1611`). The flood
  ends after 30 seconds without a trip (`:2028`). A trip between the two, then one at least every 30
  seconds, raises nothing: about 16 quick taps, hands off, one tap in the gap, then carry the phone.
  With the ramp off the gap is 22 seconds wide and a pause while carrying does it unprompted.
- The switch is on by default. `README.md:741-749` (spare phone, step 5) offers it off as a choice about
  false jamming alarms only.
- Fix direction: let a coalesced trip start a faded alarm in Alert and Siren modes whatever the switch says.

**B2. The Vision tripwire is left on the lens of the last capture. Medium; High for the README's spare-phone
setup. Confirmed in the response path; camera internals by the fork; not run.**
- A wrong PIN is always photographed from the front; with the camera set to Rear, a trigger that starts
  with Touch uses the front lens too (`MonitoringTripResponder+Responses.swift:581-589`). After the capture
  nothing brings the running session back to the configured lens (`:694-702`;
  `MonitoringEngine.swift:1911-1916`). Only the siren's end re-warms it (`:1684-1692`).
- So with Vision on and Camera Rear in Alert or Stealth, one tap leaves Vision watching what the front lens
  sees until a later capture happens to use the rear lens. `Item49WrongPINTests.swift:116` asserts the last
  warm-up after a wrong PIN is `.front`. The fork gives a device check and a test the suite's fake camera
  can hold (`capture.md`, F-1).
- Related (fork, F-3): Vision has no health record. After a capture's deadline expires the camera is shut
  down, Home's notice is cleared when the worker drains, and nothing warms the camera again; Sound and
  Motion both write a status entry when they stop.

**B3. With nothing uploaded, the limits remove the oldest evidence first. Medium, design. Confirmed; order
run by the fork.**
- `EventStore.swift:856-884` and `:1435-1460`: after copies, flood rows and synced rows, the last pass takes
  pending rows and media oldest first. Nothing protects the first captures of an armed session.
- Below the flood bar (more than 10 trips of one sensor or 15 triggers a minute) every trip is an ordinary
  record with a capture. Paced under it, 500 records take about 35 minutes; 2 GB of clips, by the fork's
  estimate, about half an hour, less with Until clear. The first clip, the one of the person arriving, goes
  first. This applies on the free tier, offline, shielded, and on every unverified install (A1).
- Stated as the removal order in `README.md:1281-1290` and `SECURITY.md:1064-1095`; the consequence is not.
- Fix direction: keep the first N records and captures of each armed session out of the limit's reach.

**B4. Wrong PINs at Home's gates leave no trace. Low to Medium. Confirmed.**
- Only the armed pad records a wrong PIN (`ArmedView.swift:49`; `PINViews.swift:503-506`). At the Event Log,
  Settings, Test Sensors and arm gates (`HomeView.swift:188-194`) there is no record and no photo; four
  guesses cost no wait; the owner's next correct PIN clears the count with no word
  (`KeychainService.swift:379-394`, `:501-506`).
- Someone with a few minutes at the disarmed app each day gets four guesses a day that nobody hears about.
  The setup screen lets an easy PIN through with "Use Anyway".
- Fix direction: after a correct PIN, say how many wrong ones came before it; or record them as a bounded
  status entry.

**B5. With the PIN: the status history can be rolled over, and some weakening changes are not recorded. Low
to Medium. Confirmed.**
- The phone keeps 100 status entries of its own and sheds the oldest, uploaded or not
  (`EventStore.swift:874-878`). Each changed setting writes one entry at each close of Settings, with no
  limit (`MonitoringEngine+SettingsGuard.swift:76-86`). About seven visits push out every earlier
  "disarmed" and "PIN changed". The entries that push them out do record the visit, which limits the gain.
  The store text says "no way to delete a single entry, not even with your PIN" (`_PUBLIC_README.md:24`).
- Not among the recorded settings (`ProtectionSettings.swift:16-56`): the camera choice (front, rear, both,
  auto), the capture mode, clip audio, the alert message, the siren's ramp, the scrambled pad. Pointing
  captures at the lens that faces the table leaves no entry.

**B6. "Always" illumination is not always. Low to Medium. Confirmed.** `MonitoringEngine.swift:1942`: no front
capture is lit while the warning is up. In a dark room only the first photo of an incident is lit.
`README.md:650` says "flash on every capture".

**B7. Leads from the forks, traced and not re-read by me.**
- During a flood no sensor's trip gets a record or an alert of its own, and the flood's first record, the
  one with the full capture, is marked a flood row and so shed first (`store.md`, "For other areas").
- A correct PIN marks everything captured since the pad's hold began as the owner's, up to about 150
  seconds (`DisarmEntryCoordinator.swift:109`, `:165`, `:173`).
- The low-volume warning at arm shows only in Siren mode (`MonitoringEngine.swift:1490`, confirmed), though
  the jamming siren sounds in every mode.
- Needs a device first: Camera Auto reads `UIDevice.orientation == .faceDown`; if iOS stops updating that
  under Portrait Orientation Lock, Auto always answers "front" (`capture.md`, LEAD-i). Guided Access's own
  Motion and Touch options may switch those tripwires off (`capture.md`, LEAD-b; `docs.md`, D7e).

### C. The Mac verifier and the evidence format

**C1. `--root` accepts any root and still says "Apple"; the bundle's README is unchecked. Medium. Confirmed;
shown by the project's own test.**
- `MalinoisVerifier.swift:74-80`: the root given replaces the built-in one; nothing compares them. The KEYS
  line says "certified by Apple for Malinois" (`:419`) and the PASS words say "a key Apple certified"
  (`:346-355`) whatever root was used.
- `README.txt` in a bundle is not signed and its bytes are compared with nothing
  (`EvidenceBundle.swift:52-72`, `:672`). It is where a reader looks for the command.
- `Item239VerifierTests.swift:36-47` builds a chain from keys made in the test, gives it Malinois's real App
  ID hash, runs the verifier with `--root` and asserts status 0 and PASS; `:56-62` does the same with the
  verifier built as a program. My forged bundle with a rewritten README is in
  `_REVIEW_NOTES_mythos/forge-main.swift` with the commands to run it in Terminal.
- Fix direction: when the root given is not byte for byte the built-in one, say so in the first lines and in
  the PASS line, and stop saying "Apple"; compare README.txt with the built-in text and say when it differs.

**C2. An unreachable trust service is reported as a bad chain. Low to Medium. Run.**
- `EvidenceVerifier.swift:293-306` passes `nil` for the evaluation's error and answers false for any failure;
  `:155` turns that into "Apple's certificate chain does not check out to the root".
- In this session's sandbox the trust service cannot be reached: `SecTrustEvaluateWithError` failed with
  OSStatus -26276 for a chain made exactly as the tests make theirs. The verifier printed PROBLEMS (5) and
  status 1 for a bundle whose chain it never judged, with and without `--root`.
- The public README says "Run it as an ordinary program". The file's own rule is "a verifier that cannot
  read something says so and judges nothing" (`EvidenceVerifier.swift:8-9`). People now run tools through
  sandboxed agents; a genuine bundle would be called a problem there.
- Fix direction: read the error; when it is not a trust verdict, print that nothing was checked, status 2.

**C3. The report never shows what the signed record says. Low to Medium, design. Confirmed.**
`MalinoisVerifier.swift:538-544` prints the record's revision, time, version and attachment names. The facts
(`Event+Evidence.swift:40-74`) are not printed and the file that holds them is not named. A true record
passed on with a false description prints PASS.

**C4. Only the first eight characters of a key ID are printed. Low. Confirmed.** `MalinoisVerifier.swift:723`.
`SECURITY.md` tells an owner to give the key to a recipient who "compares it with the export's key the check
names": that is 32 bits. Print the whole ID for the export's key.

**C5. A crafted attestation slows the check. Low. Run.** The CBOR reader's duplicate-key check is quadratic
(`EvidenceCBOR.swift:138`): 10,000 entries 0.03 s, 20,000 0.12 s, 40,000 0.53 s; about 10 seconds for a 1 MB
attestation, and the attestation of every key the index lists is decoded before anything is verified
(`EvidenceVerifier.swift:142`; `EvidenceBundle.swift:303-308`).

**C6. Twelve guards no test pins. Medium for the tests, no fault in the code. Run by the fork.** Of 254
mutants of the evidence core and verifier, 28 survive the Mac-lane tests; twelve are real guards
(`tests.md`, section 3.1). The two that keep a check inside the bundle (`EvidenceBundle.swift:481`, `:485`)
are among them: with `:485` removed, an edited index made the check report `primary: matches` for a file
beside the bundle's folder. As shipped both refuse it. Also unpinned: `EvidenceBundle.swift:310`,
`EvidenceVerifier.swift:264` (the phone's own check of its signature file rests on it),
`MalinoisVerifier.swift:277`, `:288`, `:289`, `:182`.

Also noted: `notes.jsonl` is unsigned, and a note added, dropped or rewritten still ends in PASS; the report
labels the notes as unsigned.

### D. Documents

From the documents fork (`docs.md`); every number it looked up matched the code.
- The short texts leave out A1 and understate A2 (places given above).
- `SECURITY.md:552-560` files backup, edit and restore under "compromised devices and advanced tooling". A
  computer backup needs only the iPhone passcode and holds the whole log outside the Malinois PIN (the log is
  in Documents, `EventStore.swift:261-266`; only the iCloud grant is excluded from backups). The headline
  says the design holds against someone who knows the passcode (`_PUBLIC_README.md:17-22`).
- `README.md:1289-1292` promises a "removed to make room" entry; on an unverified install it is not written
  (A1).
- `SECURITY.md:1171-1172` ("not renewable without another") against `:1179-1181` and the code: any key,
  backspace on an empty field included, holds the fresh warning back for the pad's life
  (`PINViews.swift:155-160`).
- `SECURITY.md:1753-1756` says heat prompts "a recording attempt"; the code writes a status entry and takes
  no photo (`MonitoringEngine+Thermal.swift:49-55`).
- `README.md:5` and `SECURITY.md:5` say 1.13 (91) while carrying "since 1.14" sentences.
- Share's ZIP sits in the temporary folder without the evidence files' protection class
  (`EvidenceExporter.swift:42-58`).

### E. Store texts and what Apple could object to

From the Apple fork (`apple.md`); guideline numbers are from memory. The privacy manifests, entitlements,
purpose strings and the policy's lists match the code; the listing file and the live listing are identical.
- **The signal-loss siren is on by default and loud in every mode. Medium. Confirmed.** `AppSettings.swift:343`;
  `MonitoringEngine+Jamming.swift:84-96`, `:137-159`. After about 30 seconds with no network, a stationary
  armed phone that had one at arm sounds the siren at full volume until the network returns or the PIN, in
  Stealth and Alert too. The listing suggests "a gym locker, or in a hotel room"
  (`store/APP_STORE_LISTING.md:150`) and calls Alert "a silent on-screen warning" (`:176`). The support page
  and the arming screens do not mention it.
- **The microphone runs with no indicator of the app's own. Medium as a review risk. Confirmed in the
  views.** With Sound on the microphone is active all session behind a black screen; the REC badge and the
  brightness floor follow the camera only (`ArmedView.swift:129`; `MonitoringEngine+Screen.swift:21-57`).
  The review notes say "RECORDING IS ALWAYS INDICATED" (`store/APP_REVIEW_NOTES.md:107`).
- App Store Connect's Notes field still holds the first approval's text, by the owner's recorded choice; a
  reviewer who sees the microphone dot has no note for it.
- Settings has a "Considering" section describing a feature that does not exist (`SettingsView.swift:708-716`).
- The policy's "images are written only when a tripwire fires, or" signal loss omits the wrong-PIN photo
  (`store/PRIVACY_POLICY.md:27-30`).
- Smaller: a cancelled purchase is reported as a failure; `store/screenshots/iap-paywall.png` shows a
  purchase screen the app no longer has; `store/PRIVACY_POLICY.md` and `store/privacy-policy.html` are kept
  alike by hand and differ in one phrase.

### F. Release tools

From the tools fork (`tools.md`); every file read, proofs in its section 6. Nothing High. The gates refuse
failing, short, skipped, crashed and unlinted runs; the push is atomic and unforced; the live checks pass
only on byte equality.
- **The ThreadSanitizer pass is accepted whatever number of tests it ran. Medium. Confirmed.**
  `run-gate.zsh:149` and `archive-gate.zsh:52` call `testlog.py --tsan` with no `--tests`. The fork ran the
  real gate to `GATE PASSED` on "Executed 0 tests" with stand-in tools. The list (`run-gate.zsh:42-54`) holds
  none of the 17 test classes written since item 240 (`tests.md`, T9).
- **The "no Debug-only name in any binary" check cannot see functions, properties or globals. Medium for
  the check's promise, Low for harm today.** It printed clean on a stripped binary carrying six unguarded
  seams (`verify_release.py:101-103`; `hidden_feature_scan.py:53-58`). About 72 of the 156 names are of these
  kinds, the PIN lockout seams among them. Every one is inside `#if DEBUG` today (I read the Keychain ones).
- Low, each proven in scratch unless said: the public commit's author is printed, never checked
  (`stage-public.zsh:195-199`); the local-path sweeps miss the path forms this Mac's agents print; a decision
  record is withheld only if its Status begins "proposed"; `review-snapshot.zsh` leaves `.claude/` out of
  the folder but not out of `_CHANGES.diff`; record number 0100 will stop the public stage (fail-closed); a
  git failure reads as "clean" at `common.zsh:209`; the suite tests Debug while the archive is Release.

### G. The tests, and how this project checks its own work

What I think is right: no test seam reaches Release; no test passes by skipping; the decoders and statement
forms kill every mutant; the PIN service is tested against a real Keychain.

What I think is wrong, in order:

1. **Several of this review's main findings are rules the suite asserts as intended.** The unbounded burst
   (A2), oldest-first eviction (B3) and the extend-only flood alarm (B1) each have tests that would fail if
   the behaviour were fixed. The project's method (a ruling, an ADR, a red test, a fix, an undo check) proves
   the code does what was ruled. It has no step that asks what the ruling costs the owner in the cases it was
   not written for. ADR 0061 was written for a re-upload and governs a theft. ADR 0088 rests on "a phone
   rarely gets there".
2. **The default test rig is an unverified install whose uploads are faked as landing** (`tests.md`, T5). Four
   tests take the real account lease. That is how A1 sat unseen: `Item120ScreensTests.swift:81-92` runs on
   such a rig and asserts only that the backup-off line is absent.
3. **"A 5-second press and the PIN" is proved by no test** (`tests.md`, T1). I read every caller of
   `engine.disarm()` in the app and each is behind the pad (`ArmedView.swift:45`, `ArmingView.swift:556`) or
   limited to the countdown. The suite calls `disarm()` directly 266 times, never references the hold, and
   has no UI-test target. A future screen that calls it without the pad would pass.
4. **Home is where the app tells the truth, and the tests follow Home.** The notices are tested as pure
   functions feeding Home. No test asks "can the owner arm in this state, and what did the arming screens
   say?" (A4).
5. Smaller, from the fork: no test reads the Keychain protection class of the PIN items (T2); no real Apple
   attestation is ever parsed, so the built-in root certifies nothing in any test (T3); the file-protection
   check is compiled out on the Simulator (T4); `WatchAppDelegate.swift` is in no test target and twelve
   tests assert strings in its source (T6); 57 tests assert on source text (T7).

A judgement on where the effort went: the evidence format, signer and verifier have the deepest tests and
the most review rounds in the code's comments, and what a PASS shows to a third party is, by the verifier's
own words, narrow. The path a new owner walks in the first hour (welcome, first arm, first alert on another
device) has the findings A1, A2 and A7.

### H. Design questions for the owner

- **Silence.** ADR 0020 and the README say a phone that goes dark alerts nobody; the heartbeat is read on
  demand. A sketch worth a trial, not tested: each beat already creates a record; a silent push for it could
  wake the receiving device, which pushes back a pending local notification ("no word from this iPhone for
  15 minutes"). If the beats stop, the notification fires with no server. iOS throttles silent pushes, so
  the cadence would need testing.
- **One sentence for every alert.** A wrong PIN, the cable, Guided Access ending and a tap all read "Tamper
  detected on your device." The extensions read no record by design; the relay path to the watch already
  carries a kind and could carry more.
- **What the owner is told at the arm.** A1, A4 and E's siren item are the same gap: the app knows, Home
  says it, and the screen the owner looks at last does not.

## 4. Checked and found sound

- Every path that ends a live armed session goes through `PINEntryView`'s success; biometrics are never
  offered there; the automatic re-arm's countdown cannot be cancelled without the PIN.
- The PIN: PBKDF2 with a per-device salt, constant-time compare, counting inside the service, lockout
  doubling to one hour, update-in-place Keychain writes, recovery only behind device-owner authentication,
  fail-closed on a sealed Keychain.
- No external entry point (no URL scheme, intent, widget or activity handler); the only environment and
  launch hooks are inside `#if DEBUG`, which only the Debug configuration defines
  (`project.pbxproj:1885`); the archive action uses Release.
- The evidence format: every statement is re-written and compared byte for byte; the attestation checks
  follow Apple's published steps; the ZIP is read three ways and counted after unpacking; every file is
  inventoried; a sender's text is escaped in the report. The fork's fuzzing found no trap and no altered
  signed part that ends in PASS.
- iCloud: private database only; copies never replace or evict a first-hand record; alert texts carry no
  detail; retention uses server time and a 30-day floor; only an authenticated switch removes subscriptions.
- The alert extensions fail loud on every unknown; a disarm alert is never quieted by a burst.
- The release gates and live checks, as listed in F.

## 5. Not checked

- Anything on a device or simulator: all capture timing, every statement about what iOS does (Guided Access
  options, Focus, calls, Siri, what a backup carries), the watch.
- A real App Store attestation against the built-in root.
- The signer and exporter were read, not mutation-tested (they need the Simulator).
- What App Store Connect holds now, beyond the listing text in the folder.
- The forks' findings marked **fork** above were not re-read by me.

## 6. Repeating the runs

- The forged bundle and `--root`: `_REVIEW_NOTES_mythos/forge-main.swift`, commands in its header, in Terminal.
- The burst rule, the watch's inbox: `watch.md`, section 5. Eviction orders: `store.md`. Mutants and fuzzing:
  `tests.md`, section 3. Gate and stage proofs: `tools.md`, section 6. iCloud harnesses: `cloud.md`.
- Scratch folders (a restart may clear them) are under
  (a temporary folder)
  in `lead/`, `store/`, `cloud/`, `capture/`, `watch/`, `tools/`, `docs/`, `apple/`, `tests/`.
