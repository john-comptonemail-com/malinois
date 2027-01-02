What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# Review report: attacking a phone that Malinois 1.14 (92) is guarding

- **Reviewer:** Claude Mythos 5.2 (`claude-mythos-5-2`). Six forks of the same model each took one group of attacks
  (hands on the armed phone; restarts, power and time; the network and iCloud; the PIN; evidence and backups; what the
  owner is told). I took the watch app, the alert extensions and the project settings, then re-read the code behind
  the findings below.
- **Folder reviewed:** (the review folder) (commit `42c2924`, 2026-11-23). Report written 2026-11-23.
- **Brief followed:** `_REVIEW_PROMPT_MYTHOS.md` only. No other prompt, report or notes file in the folder was opened.
- **Delivery:** nothing in the folder was changed but this file. A first attempt to write it was refused: the Mac's
  managed settings deny Claude Code every write under (the folder of the reviews) (an Edit rule and the sandbox's write list).
  The report was then returned as the session's last message, as the brief allows, and saved in the session's scratch
  space; this copy was put in the folder afterwards.

## How this was checked, and what was not

- By reading the code, by small programs run on copies of the app's own pure rules (the log's removal order, the PIN
  lockout, the restart classification), and by building the Mac verifier unmodified from a scratch copy.
- **No test ran on a simulator.** This session's sandbox has no pseudo-terminal, so `xcodebuild test` cannot start
  there. I created no simulator. Tests I wrote for the working session are in Appendix A, marked as not compiled and
  not run.
- **No real iPhone was used.** Four questions depend on what iOS does. They are in section 3, each with a short test.
- In each finding, **confirmed** means I re-read the cited lines myself; **reported** means a fork read them and I
  did not re-read every line. File paths are under `Malinois/` unless they start with another folder's name.

---

## 1. Summary for the owner

**What held.** I found no way to disarm Malinois, open its Settings, or stop an alarm that is sounding, without the
PIN, and no way into the Event Log without the PIN or a face the owner enrolled for it. PIN guessing at the armed
screen is slow and photographed (about 18 guesses in 8 hours). "Forgot PIN?" cannot be reached while armed. Evidence
does not go to the wrong iCloud account. A signed record cannot be changed without the Mac verifier saying so, when
the verifier is run as the README says. Section 7 lists what held.

**What did not hold** falls in four places:

1. **What the phone removes when its log is full.** The rule that sheds "flood" records first was written for a
   vibrating desk. On a log that already has 500 incidents, which ordinary use reaches, it removes the records of a
   long handling while that handling is still going on. A person who knows the rule can also push their own first
   photos out of a log that is not copied to iCloud.
2. **What iOS itself may let a bystander do without touching the phone:** Siri by voice, and a computer the phone
   already trusts. I could not test either. If either works under Guided Access it matters more than anything else
   here, and the test takes a few minutes.
3. **iCloud.** A full iCloud is not noticed when you arm; nothing limits how much an armed session uploads; and the
   siren for a failed upload has no way to stop by itself.
4. **What the screens say.** "Nothing to fix." can show while the app knows Vision will not run, and before its own
   checks have answered. A countdown can be cancelled by someone else with no alert in one case.

### Ranked list

| # | Attack or failure | Who meets it | Severity | How sure |
|---|---|---|---|---|
| 1 | On a full log, a long handling erases its own later records | everyday (once the log has 500 incidents) | High | confirmed; rule run |
| 2 | Steady tapping for 35 to 50 minutes pushes the intruder's first photos out of a log that is not in iCloud | uncommon | High | confirmed; rule run |
| 3 | A full iCloud is not noticed at the arm; the first tamper then alerts no one | uncommon | High | code confirmed; iCloud's answer not tested |
| 4 | "Until clear": nothing after the first trip is saved until the clip ends; a forced restart loses the clip, the later trips and the wrong PINs | uncommon | Medium | confirmed |
| 5 | Room watching: cutting the mains switches Vision off with no word; the arming list never says Vision will not run | uncommon | Medium | confirmed |
| 6 | A second Cancel within ten minutes of your own cancel stops the countdown with no alert | uncommon | Medium | confirmed |
| 7 | The "can't upload" siren never stops by itself; the five-minute retry can start it with nobody there | uncommon | Medium | code confirmed; trigger needs a phone |
| 8 | Nothing limits what an armed session uploads: someone near the phone can fill your iCloud | uncommon | Medium | confirmed; sizes estimated |
| 9 | Siren mode with "Alarm on suspected attack" off: after one pause the siren stays off while the handling goes on | uncommon | Medium | confirmed |
| 10 | The verifier's `--root` option accepts any root and still prints "certified by Apple" | adversarial | Medium | confirmed |
| 11 to 17 | Smaller items (section 4) | mixed | Low | mixed |
| T1 to T4 | Siri; a trusted computer; the first unlock after a restart; a charge limit (section 3) | uncommon | High if a test fails | not tested |

### What to fix first

1. **The log's removal order** (#1, #2). Do not let the limits take a record of the live armed session while older
   rows remain, and never its flood records first. Write the "removed to make room" entry on every tier.
2. **Run tests T1 and T2 on a phone** (Siri, a trusted computer). About fifteen minutes. If either works, add it to
   "Before you arm" as Voice Control is.
3. **iCloud at the arm** (#3, #8, #7): one small save at the ARM tap so a full iCloud shows in the list; read a
   refusal of the "armed" entry and of a heartbeat; a limit on full-size uploads per armed session; a stand-down for
   the upload-failure siren.
4. **Until clear** (#4): write later trips and wrong PINs as they happen, save a first picture early, attach a cut
   clip at the next launch.
5. **Vision** (#5): a line in the arming list when Vision will not run, Instant in the room-watching recipe, a status
   entry when Vision stops.
6. **The second cancel** (#6) and **the verifier's `--root` wording** (#10): both are small changes.

---

## 2. Findings in detail

### #1. On a full log, a long handling erases its own later records

**Tag:** everyday, once the log has 500 incidents. **Severity:** High.

- **Who:** anyone who handles the armed phone for more than about a minute. No PIN, no tools, no knowledge of the
  app. It needs only a log that already has 500 incidents. Every disarm adds one (the 5-second hold is a Touch
  incident at press-down: `Views/ArmedView.swift:150-166`), so regular use gets there: about a year at one disarm
  a day, sooner with false trips.
- **Steps:** pick the armed phone up and go on handling it for several minutes: carry it, turn it over, search it.
- **What Malinois does:**
  1. In the first minute it makes up to ten ordinary events, each with its clip. More than 10 trips of one tripwire
     in 60 seconds (or more than 15 triggers in all) counts as a flood
     (`Services/MonitoringTripResponder.swift:93, 213`; `MonitoringTripResponder+Responses.swift:327-346`).
  2. From then on there is one "sustained activity" record and one still every 20 seconds. The sustained record and
     each still carry the flood mark (`+Responses.swift:551` and `:427-441`).
  3. The 500 limit takes flood-marked rows before any ordinary row, oldest first. It spares only the row just added
     and rows whose upload is running (`Services/EventStore.swift:902-931`; `:377-403`; `:784-803`). On a full log
     the first still removes the sustained record, each still removes the one before, and the next ordinary event
     (your own disarm hold is one) removes the last.
  4. At the 2 GB media limit the same order applies to the files, with nothing spared: a flood photo's file is
     deleted as it is saved, and its record is not marked as a loss (`EventStore.swift:1623-1648`).
  5. No "removed to make room" entry is written: flood records never count as missed uploads
     (`Models/Event.swift:200-202`; `Services/MonitoringEngine+Retention.swift:58-66`).
  6. The code states its assumption beside the rule: "a genuine attack never runs long enough to reach the cap,
     whereas a vibrating desk does" (`+Responses.swift:425`). It does not consider a log that is already at the cap.
- **What the owner learns:** with Pro and iCloud working, the alerts at the time (the first events, then one about
  every 20 seconds). In the phone's log afterwards: about ten events from the first minute and nothing after.
  Nothing says records were removed. The log reads as one minute of handling when it was ten.
- **What survives:** the first ten or so events and their clips. With Pro and iCloud working, copies of the flood
  records are in iCloud, but this phone's log does not show them: copies pulled back from iCloud are the first
  class the limit removes on a full log (`EventStore.swift:920`).
- **How sure:** confirmed by reading. The removal rule, copied word for word and run, gives exactly this sequence:
  "adding flood still 1 removes: the flood's anchor", "adding flood still 2 removes: flood still 1", "adding an
  ordinary event after the flood removes: flood still 4". Not run through the app on a simulator; a test for that
  is in Appendix A.
- **Fix:**
  1. Treat flood rows of the live armed session as ordinary rows until that session ends, for the count limit and
     the media limit. A vibrating desk's flood from an earlier session is then still shed first.
  2. When the limit takes any record of the live session, write the "removed to make room" entry on every tier.
  3. Take rows marked "You (disarm)" before unattributed incidents. Each disarm adds one, with a clip of the owner,
     and they are what fills the log.

### #2. Steady tapping pushes the intruder's own first photos out of the log

**Tag:** uncommon (a log that is not copied to iCloud; an intruder who knows the rule and has under an hour).
**Severity:** High.

- **Who:** an intruder who has read the public source or SECURITY.md (which gives the human rate as "~6/min"), with
  35 to 50 minutes at the phone or a cheap screen-tapping gadget. No PIN. The log must be local only: iCloud not
  verified on this installation, backup off, or no network during the visit.
- **Steps:** handle the phone (the first records and clip show a face). Cover the lens. Tap the screen once every 6
  to 7 seconds. Ten trips of one tripwire a minute never count as a flood; alternating two tripwires allows fifteen.
  After 500 new records the visit's first records are gone: 50 minutes at ten a minute, 34 at fifteen.
- **What Malinois does:** each tap is an ordinary record with its own capture. The limit removes the oldest record
  that is not uploaded: the whole row, its thumbnail and its files (`EventStore.swift:902-931`, `:377-403`). With
  "Until clear" chosen the media limit is reached without pacing: about ten two-minute clips (twenty minutes of
  continuous movement) delete the files of older clips; their records and thumbnails stay
  (`EventStore.swift:1623-1648`).
- **What the owner learns:** 500 new records with dark thumbnails, so that someone was there for a long time, but not
  the first photos. The entry "Events not fully backed up to iCloud were removed to make room (log full)" is written
  only for records that were still waiting to upload to a verified account. Records that stay on the phone for good
  (never verified, backup off) are left out of it (`MonitoringEngine+Retention.swift:30, 58-66`). The evidence signer
  treats the removal as an ordinary one, so a later shared ZIP checks out clean.
- **With Pro, verified and online:** the alerts went out and iCloud has every record. Reported, not re-read by me:
  the app pulls only the newest 600 records, so after 500 newer ones no device's Event Log shows the first ones.
- **How sure:** removal rule confirmed and run (500 more ordinary incidents remove the target whatever was in the log
  before). The tap rate is from reading the flood rule. Not tried on a phone.
- **Documents:** SECURITY.md:1316-1318 states the mechanism as "eventually evicting old evidence". Not stated: that
  "eventually" is under an hour, that what goes is the same visit's first records, and that no entry is written for
  a local-only log. SECURITY.md:672 says of this attacker "nothing they can hide", and SECURITY.md:434-440 says only
  someone who can restore an edited backup can fill the log until the limit removes a record.
- **Fix:** the limit never takes the first 20 incident records of the live armed session, nor their media. Once a
  session has made about 60 ordinary incidents, later ones join a sustained record. Write the "removed" entry, and a
  line on Home, on every tier.

### #3. A full iCloud is not noticed at the arm; the first tamper then alerts no one

**Tag:** uncommon (a full iCloud). **Severity:** High.

- **Who:** any owner with iCloud verified whose iCloud storage is completely full: photos or a device backup filled
  it since Malinois last uploaded, or it was full from the start. Nobody needs to attack.
- **Steps:** tap ARM. The list says "Nothing to fix." and Home's iCloud row is green. Walk away. Someone handles the
  phone.
- **What Malinois does:**
  1. At the ARM tap nothing is saved to iCloud (reported: the alert setup lists the subscriptions and saves only a
     missing one, `Services/CloudExfiltrator.swift:3289-3311`).
  2. At go-live the "armed" entry and the first heartbeat are saved. If iCloud refuses them, nothing is noted: the
     status-entry branch only clears a refusal on success
     (`Services/MonitoringCloudCoordinator+Transfers.swift:150-167`), and a heartbeat's result is dropped (`:111`).
  3. The list's full-iCloud line needs a refusal already noted from an evidence upload or a test alert
     (`Models/ArmCheck.swift:168-189`; `+Transfers.swift:222-235`). ADR 0105, decision 5, says so on purpose: "an arm
     or disarm record that iCloud refuses change nothing".
  4. The tamper's record is refused. A refusal is not treated as interference, so no siren (ADR 0001). The alert on
     the other devices fires when a record is created in iCloud, so none goes out. Nothing uploads. A paired watch
     still gets the direct message from the phone.
- **What the owner learns:** on return, Home says "Your iCloud storage is full...". From then on the arming list says
  it too. The other devices were never told, and did not list the phone as armed.
- **Documents:** README.md:377-380 says the arming screen lists "a full iCloud". That is true only after an evidence
  upload or a test alert was refused.
- **How sure:** code confirmed. Not tested: that iCloud refuses even a small record when the account is full (Apple
  documents its "quota exceeded" answer for any save that would exceed the quota). **Test:** a test Apple Account
  filled to its limit; verify, tap ARM and read the list; trip a sensor; look at the second device, then at Home.
- **Fix:**
  1. At the ARM tap, with Pro and backup on, save one small record under a fixed name, of a type no alert follows,
     and let the list wait for the answer as it does for the alert setup.
  2. Read a "storage full" refusal of the "armed" entry, of a heartbeat and of a photo or clip, as the app reads an
     evidence record's.

### #4. "Until clear": nothing after the first trip is saved until the clip ends

**Tag:** uncommon (the Until clear capture option, and a stop while the phone is being handled). **Severity:** Medium.

- **Who:** an owner who chose Capture, Until clear. An intruder who forces a restart while handling the phone (the
  move the documents name first), or a battery that dies, or the app closed where there is no Guided Access.
- **Steps:** pick the phone up (the first trip). Go on handling it: touch the screen, pull the cable, try PINs.
  Within two minutes press the buttons for a forced restart.
- **What Malinois does:**
  1. First trip: the record is written and its bare fact pushed, so the alert can go
     (`+Responses.swift:538-585`).
  2. The clip then stays open while any trip arrives within 5 seconds, up to 120 seconds (reported:
     `Services/EvidenceCapturePipeline.swift:663-706`).
  3. While it is open, later trips go only into a set in memory and wrong PINs into a count in memory
     (`+Responses.swift:27-32`). They reach the record, the disk and iCloud only when the clip ends (`:682-691`).
  4. The clip is a file in a waiting folder. The note that ties it to its event is written only when a finished
     clip is stored (reported: `EventStore.swift:2872-2905`). After a restart the launch sweep's own comment calls
     such a clip one "no path will ever attach ... whose app was ended mid-recording", removed after a month
     (`Services/CameraController.swift:1431-1454`). No fragment interval is set anywhere, so how much of a cut clip
     can be played is iOS's default.
  5. The suspected-attack siren for a grab with the network cut is decided when the capture ends
     (`Services/MonitoringEngine.swift:2352-2365`), so in Alert and Stealth it waits up to two minutes as well.
- **What the owner learns:** one alert at the first trip. After the restart, once the phone is unlocked and Malinois
  opened: "Monitoring interrupted" (the device restarted) and the first trip's record, naming one tripwire, with no
  clip and no reason for its absence. The reason is written only when a capture ends (`+Responses.swift:660-666`).
- **For comparison,** with the default 3-second clip a clip and thumbnail are stored and uploading about five
  seconds after the pickup, each later trigger is its own record, and each wrong PIN outside a capture is a
  photographed record. The option meant to record more records less against this attack.
- **Documents:** README.md:663-665 "Even a 2-minute clip doesn't delay the early upload attempt" is true of the bare
  fact only. README.md:455 "If the capture produces nothing, the record says why": not in this case.
- **How sure:** confirmed by reading. Not run. **Test:** Until clear; arm; pick the phone up, move it about, tap the
  screen, pull the cable, type two wrong PINs, force a restart at about a minute; unlock, open Malinois, read the
  event.
- **Fix:** (1) write a trip or a wrong PIN that joins a running capture to the record at once, at most once a second
  or two, and push the fact again; (2) in Until clear save something early: a still at the start, or close a first
  3-second file and go on recording a second; (3) write the clip's name against its event when recording starts, set
  a fragment interval of about a second, and attach a cut clip at the next launch marked "recording cut short";
  (4) make the suspected-attack decision at the 3-second warning time too; (5) give an event whose capture never
  ended a reason at the next launch.

### #5. Room watching: a mains cut switches Vision off with no word, and the arming list never says Vision will not run

**Tag:** uncommon (owners who turn Vision on; it is off by default). **Severity:** Medium.

- **Part (a), the mains cut.** The README's recipe for watching a room from a spare iPhone says "Leave Battery mode
  on Auto and keep the phone plugged in" (README.md:762-764).
  - **Steps:** someone cuts the power to the charger from outside the camera's view (a breaker, an extension lead, a
    wall switch; a power cut or a hotel key-card switch does the same), waits a few seconds, enters, searches the
    room without bumping the phone, and restores the power on the way out.
  - **What Malinois does:** the Power tripwire trips once: one record, one clip of an empty room, one alert. Two
    seconds later, or when that capture ends, the camera stands down, because Auto keeps it running only on a
    charger (`MonitoringEngine.swift:1175-1193, 1215-1220`). Vision gets no frames from then on. No status entry is
    written: a Sound microphone that goes down and a stalled motion sensor each have one, Vision stopping has none.
    When power returns, Power trips again and Vision takes the room as it now is.
  - **What the owner learns:** two "Tamper detected" alerts that read as a power cut. Nothing says the camera
    watched nothing in between.
- **Part (b), the arming list.** With Vision on and the phone on battery (Auto), or in Battery saver, or when the
  camera could not supply Vision's frames, the list "Check before you leave" has no line and can say "Nothing to
  fix." (`Models/ArmCheck.swift:138-231, 243`). The only words are in grey on the countdown, the same sentence on a
  charger and on battery: "Vision detection watches through the camera only while it's warm - on a charger (Auto)
  or in Instant mode. On battery it's off; the other tripwires still run." (`Views/ArmingView.swift:107-114`).
  store/support.html:347 says "On battery with Auto, Vision is off and the arming screen says so".
- **How sure:** confirmed by reading. Not run. The mechanism is stated in general (README.md:999-1000,
  SECURITY.md:1284-1286), not where the owner decides.
- **Fix:** (1) in the recipe, Battery mode Instant for room watching (the phone is on a charger anyway; on a power
  cut Vision then runs on the battery), and a line in its Limits on what a power cut does; (2) an orange line in the
  arming list when Vision is on and will not run now; (3) a status entry when Vision stops, and when it resumes, in
  a live armed session ("Vision tripwire not running: the phone is on battery"), uploaded like the others.

### #6. A second Cancel within ten minutes of your own cancel stops the countdown with no alert

**Tag:** uncommon. **Severity:** Medium.

- **Who:** anyone in the room as the owner leaves. No PIN. It works under Guided Access, since Cancel is on
  Malinois's own countdown screen.
- **Steps:** (1) the owner taps ARM, Start countdown, then Cancel (to move the phone, say); the other devices get
  "Malinois was disarmed, or arming was cancelled...". (2) Within ten minutes the owner arms again and walks away
  during the countdown, as the screen says to ("Set the device down and step away"). (3) Someone taps Cancel before
  the countdown ends. (4) Optional: they use the phone, then tap ARM, which needs no PIN, and let it go live.
- **What Malinois does:** a cancel within 600 seconds of the run's last one, with no armed session live since, only
  raises a count on the earlier entry: no new record, no upload, no alert, nothing to the watch
  (`Services/MonitoringArmingFlow+Transitions.swift:221-239`; the run ends only at go-live,
  `MonitoringEngine.swift:1651`). The rule was made so that a hundred cancels cannot push out the status history,
  and the project's tests pin it (`MalinoisTests/Item169ReviewTests.swift:89, 125`). The owner's own cancel coming
  first was not weighed.
- **What the owner learns:** nothing while away. Without step 4 the phone is on Home, plainly not armed. With step
  4: "Armed for" is shorter than it should be, "Last armed" starts late, and the log has "Arming cancelled before
  going live, 2 times in a row" and a "Monitoring armed" entry at the other person's time. No photo and no sensor
  record: the sensors never ran.
- **How sure:** confirmed by reading. Not run.
- **Fix:** send the alert again (and upload the entry's new count and time) for a cancel that follows a new tap on
  Start countdown, at most once a minute. The flood the run rule was built against stays bounded by that minute.

### #7. The "can't upload" siren never stops by itself; the five-minute retry can start it with nobody there

**Tag:** uncommon (Wi-Fi up, internet down; an iCloud outage; a hotel network that stops passing traffic).
**Severity:** Medium.

- **What Malinois does:**
  1. An evidence upload that fails for a network reason while the phone still reports a network sounds the
     interference alarm: full-volume siren in every response mode, "SIGNAL INTERFERENCE DETECTED"
     (`+Transfers.swift:207-221, 249-259`; `MonitoringEngine+Jamming.swift:135-169`). "Alarm on suspected attack" is
     on by default.
  2. That alarm ends in two places only: when the phone's network goes from down to up
     (`MonitoringEngine+Jamming.swift:19-25, 174-185`; `Services/ConnectivityMonitor.swift:69-71` reports changes
     only), or at the disarm. The ordinary alert timer refuses it (`MonitoringEngine.swift:1818`).
  3. Here the network never went down, so nothing ends it. An upload that succeeds later only clears the refusal
     flags (`+Transfers.swift:196-204`). The siren plays until someone types the PIN, or the battery is flat.
  4. Since 1.14 the five-minute check sweeps whatever still waits to upload
     (`MonitoringEngine+ArmedCheck.swift:17-24`), and a sweep's upload is judged by the same rule. So an incident
     from hours ago that is still waiting can start the alarm with no new trip, if the internet is down behind the
     Wi-Fi for about a minute during one of those tries.
- **A related delay (Low):** on a network that is up but passes nothing, the verdict waits behind the bare fact's
  three tries, then the record's, then each photo's or clip's: about three minutes from the trip to the siren with
  one camera (reported: `CloudExfiltrator.swift:700-723, 763-787`). Someone who cut the internet and is gone within
  three minutes never hears it.
- **What the owner learns:** a Signal loss entry in the log, late alerts when the internet returns, and a phone that
  has been sounding for hours.
- **Documents:** SECURITY.md:1389-1393 says the alarm "stands down if connectivity returns"; ADR 0001 says the same.
  That is not so for this alarm.
- **How sure:** code confirmed. Not tested: that the phone goes on reporting a network when only the internet behind
  the Wi-Fi is gone (expected on a phone with no usable cellular), and what iCloud's account lookup answers then.
  **Test:** a phone or iPad with no SIM, Stealth, the alarm on; arm on home Wi-Fi; pull the router's internet cable
  and leave Wi-Fi up; trip a sensor and time the siren; plug the cable back. By the code the siren does not stop.
- **Fix:** remember that the alarm was raised by an upload failure with the network up, and end it at the first save
  that succeeds afterwards (a heartbeat bounds that to five minutes). Do not let a sweep's retry of an old record
  start the alarm, or only for a record of the live armed session. Give the verdict as soon as the record's save has
  failed for a network reason.

### #8. Nothing limits what an armed session uploads: someone near the phone can fill your iCloud

**Tag:** uncommon. **Severity:** Medium.

- **Who:** a person at or near the armed phone, with ten minutes to some hours (noise through a door is enough if
  Sound is on); or a noisy night; or a pet in front of Vision.
- **What Malinois does:** every incident uploads its full photo or clip (`CloudExfiltrator.swift:763-781`). There is
  no size, count or rate limit for iCloud and no Wi-Fi-only rule; the only limits are on the phone (about 2 GB of
  media). Clips are recorded at the camera's high preset (`CameraController.swift:800`). My estimate, not measured:
  about 5 MB for a 3-second clip and 150 to 250 MB for a two-minute Until clear clip. Under the flood rate that is
  roughly 3 GB an hour at the default, and a gigabyte every ten minutes with Until clear.
- **What follows:** when the space is gone, photos and clips stop uploading first, and then records and alerts stop
  (#3). Your device backups and photo sync stop too. The app's clean-up cannot remove anything newer than 30 days,
  by design, so the only quick way back is to delete all of Malinois's iCloud data in iOS Settings. Without Wi-Fi
  the same uploads use mobile data.
- **How sure:** confirmed that no limit exists. Sizes are estimates.
- **Fix:** a limit on full-size uploads per armed session or per day; past it, only the small records and
  thumbnails go up and the files wait on the phone. Say the limit in the arming list. Optionally full-size media on
  Wi-Fi only.

### #9. Siren mode with "Alarm on suspected attack" off: after one pause, the siren stays off while the handling goes on

**Tag:** uncommon (the switch turned off; README.md:772-781 offers that for a spare phone without a SIM).
**Severity:** Medium.

- **Steps:** Siren mode, the switch off. Grab the phone and move it about: the siren sounds. After about twenty
  seconds the trips are being counted as sustained activity. Stop moving the phone for 8 to 29 seconds (28 to 29
  with the siren's ramp on). The siren stops. Move again and go on moving: no siren.
- **What Malinois does:** once a sustained record is open, each further trip only extends an alarm that is up. With
  the switch on, each such trip also escalates, which starts a faded alarm again. With it off, the code says "a
  faded alarm is not started again" (`+Responses.swift:348-357`). The alarm's window is 8 seconds after the last
  trip (28 with the ramp); the sustained record stays open for 30. A pause between the two leaves the flood open and
  the alarm off for as long as the handling stays above the flood rate.
- **What the owner learns:** the alert at the first trip, the sustained record, a still and an alert about every 20
  seconds. Nothing says the siren was silent for most of it.
- **How sure:** the rule is pinned by the project's own test
  (`MalinoisTests/Item152FloodAlarmTests.swift:100`, the owner's ruling "they extend the running alarm"), so it is a
  ruling, not a slip. What I add is its consequence in Siren mode, which no document states. SECURITY.md:1308 and
  README.md:973-975 ("until the tamper stops or you disarm") are true only while no gap exceeds the window.
- **Fix:** when a coalesced trip finds no alarm up, give it the response an ordinary trigger gets, whatever the
  switch says. Or state the limit.

### #10. The verifier's `--root` option accepts any root and still prints "certified by Apple"

**Tag:** adversarial (someone forging a bundle for a recipient who follows the sender's instructions).
**Severity:** Medium.

- **Steps:** make a certificate chain of your own whose root is named like Apple's, sign a made-up record with it for
  Malinois's App ID, and send the ZIP, the root file and a command line that includes `--root` (the bundle's README
  is not signed, so it can carry that command).
- **What the verifier does:** `--root FILE` replaces the built-in Apple root with whatever the file contains
  (`MalinoisVerifier/MalinoisVerifier.swift:72-80`). The report says "Checked against the root certificate in
  FILE" (`:378`), and then still prints "certified by Apple for Malinois" for each key (`:419`) and, under PASS, "each
  signature was made by a key Apple certified for Malinois" (`:346-347`).
- **How sure:** confirmed by reading. A forged bundle of an event that never happened, built by the evidence fork
  with the repository's own writer, prints PASS and those words when the Mac's trust call is answered "yes" in a
  scratch copy. The unmodified program could not show it here: the sandbox cannot reach macOS's trust service, so it
  rejects every chain, Apple's included. The repository's own macOS test does show it with the real call: it gives
  the verifier a chain made in the test with `--root` and asserts PASS
  (`MalinoisTests/Item90VerifierTests.swift:936-955`).
- **Fix:** when `--root` is given, compare its SHA-256 with the built-in root's. If equal, say so. If different,
  print its SHA-256, write "certified under the root given" in place of "certified by Apple", and leave the Apple
  sentence out of the pass words. Or drop the option (the built-in root is valid to 2045). Add `--root` to
  SECURITY.md's warning about what comes with a bundle.

---

## 3. To test on a real phone (iOS decides; none of this is proved)

### T1. Siri, by voice, on the armed phone. High if Siri answers under Guided Access

The documents say only that "Call and Siri behavior has varied across owner tests" and that Siri "has appeared
without interrupting Malinois" (SECURITY.md:1267-1279, 1698-1700). They do not say what Siri could do. The armed
phone is unlocked, so Siri asks for no passcode. With the default tripwires (Sound is off) a voice trips nothing.

**Test:** "Listen for Siri" on. Arm in Siren mode under Guided Access, Side Button option off. Say each of these, in
your voice and in someone else's:

1. "Hey Siri, set the volume to zero" (then trip a sensor: is the siren audible? Malinois does not read the volume
   after the countdown, SECURITY.md:1893-1898).
2. "Hey Siri, turn on Airplane Mode" (uploads and alerts stop; the suspected-attack siren follows, at the volume
   just set).
3. "Hey Siri, restart this iPhone" (it asks to confirm; a yes would end the armed session with no touch).
4. "Hey Siri, read my messages".

Repeat without Guided Access. Note what Siri does and what Malinois's log shows.

**If any works:** add "turn off Listen for Siri before arming" to the one-time screen and to the list of settings
Malinois can't check, as for Voice Control. Recording a volume drop while armed would also help (section 4, item 17).

### T2. A computer the phone already trusts, by cable or over the network. High if confirmed

The documents' answer to "plugged into a computer" covers a new computer only: it "needs the device passcode to
pair" (SECURITY.md:1927-1934; README.md:366-369). A computer the phone trusted before needs no passcode and raises
no prompt while the phone is unlocked, and an armed phone is unlocked. If the cable is already in, or the computer
reaches the phone over Wi-Fi, nothing changes at the phone: no Power trip, no Motion, no Touch. As far as I know
iOS, such a computer can restart the phone and remove an app. A restart ends the armed session as a forced restart
does. Removing the app deletes Malinois and its log without the Home screen. Your own Mac with Xcode is such a
computer for your test phones.

**Test, on a test phone** (the third command deletes Malinois and its log from it). Arm under Guided Access, then
on the Mac, from any folder:

```bash
xcrun devicectl list devices
```

```bash
xcrun devicectl device reboot --device 'DEVICE_NAME'
```

```bash
xcrun devicectl device uninstall app --device 'DEVICE_NAME' com.johncompton.Malinois
```

Put the phone's name from the first command in place of DEVICE_NAME. Try each with the cable in and, if the phone
shows as a network device, with the cable out. Repeat the uninstall with Screen Time's Deleting Apps set to Don't
Allow.

**If either works:** say in the documents that the wired-accessory advice covers new computers only; advise charging
an armed phone from a wall charger, never from a computer it trusts; add it to the list of what Malinois can't
check; and for a spare phone, advise clearing its trusted computers (iOS Settings, General, Transfer or Reset
iPhone, Reset, Reset Location & Privacy).

### T3. What the settings store answers at the first unlock, when iOS started Malinois before it. High if the test fails

After a restart, a silent iCloud push from another of your devices can start Malinois before the phone's first
unlock (it needs cellular). The settings, the armed marker and the setup flag are read from the preferences store at
the unlock, in that same process (`Models/AppSettings.swift:525-549`; `MonitoringEngine.swift:1077-1090`, reported).
The code relies on the store answering with the saved values then. ADR 0055 says a real launch before the first
unlock was never run. If the store still answered "nothing saved", the defaults would be adopted and saved, with no
"Monitoring interrupted" record, no automatic re-arm, and the PIN recovery screen. My guess is that iOS answers
correctly.

**Test (15 minutes, two devices, the test phone with a SIM):**

1. On the test phone set the countdown to 30 seconds and the response to Siren. Arm it.
2. Force-restart it. Do not unlock it. Wait two minutes.
3. On the other device send a test alert, twice, a minute apart.
4. Unlock the test phone and open Malinois at once.
5. Good: the re-arm countdown starts, at 30 seconds; the log gains "Monitoring interrupted: the device restarted";
   Settings still shows 30 seconds and Siren. Bad: default settings, no interruption record, no countdown, or the
   PIN recovery screen.

**If it fails:** save those few values in files of Malinois's own, read as the settings' marker file already is.

### T4. What the battery state reports when charging is on hold. Medium if it changes

The Power tripwire and the camera's Auto setting read only iOS's battery state. If iOS reports "unplugged" while the
cable is in and charging is on hold (an 80 % charge limit, Optimized Charging, heat), there would be a false Power
trip when the hold begins, pulling the cable would then trip nothing, and Vision would stop on a plugged-in phone.

**Test:** set Battery, Charging, Charge Limit to 80 %; charge to the limit; open Test Sensors: does Power say
plugged in? Arm and pull the cable: is there a Power record? Arm at 78 % and let it reach the limit: is there a
Power record at that moment?

### T5. Shorter checks, five minutes each

- Ring the armed phone during a siren under Guided Access, with and without a Focus that silences calls. The siren
  stops while a call rings (stated, SECURITY.md:1267-1279); someone who knows your number can use that on purpose.
- The Action button and Camera Control under Guided Access: does anything open, and is a lapse recorded?
- Guided Access Options with Motion off, and with Touch off: do the Motion and Touch tripwires still trip?
- iOS's low-battery alert at 20 % and 10 % under Guided Access: does it cover the armed screen and take touches away
  from the Touch tripwire until dismissed?
- During an automatic re-arm's countdown tap Cancel, leave the PIN pad up, and wait for the session to go live. The
  pad has no timeout and records no wrong PIN (`Views/ArmingView.swift:656-673`). If it stayed up over the armed
  screen it would cover the Touch tripwire.
- Under Guided Access with the Side Button option on: press it, wake the phone, and try the PIN. If iOS wakes into
  the app with the keys still locked, the PIN cannot be compared until Guided Access is ended.

---

## 4. Smaller findings (Low)

**11. Tapping keys on the PIN pad delays a fresh warning or siren (everyday; stated and accepted, ADR 0060,
SECURITY.md:1227-1229).** One detail the documents do not give: every key counts, the delete key on an empty entry
included, because the pad reports activity before it looks at the key (`Views/PINViews.swift:155-160`). So no digit
is entered, no "Wrong PIN entered" record is made and the lockout never starts. In Siren mode with the ramp, someone
who opens the pad again every 150 seconds hears about 20 to 30 seconds of siren, most of it quiet, in each 150.
Records, photos and alerts are not delayed. Fix, if wanted: count only a key that changes the entry, and give each
pad opening one quiet stretch of 20 to 30 seconds in all.

**12. Each time the armed app leaves the screen and comes back, two status entries are written, with no limit
(uncommon).** Fifty rounds push every older status entry off the phone: arm and disarm times, a PIN change, settings
changes (`MonitoringEngine.swift:862-871`; `MonitoringEngine+Screen.swift:103-108`; limit of 100,
`EventStore.swift:154`). It needs no Guided Access, or Guided Access with the Side Button option on. Incidents and
photos are in a separate budget. Fix: count a lapse on the session's last lapse entry when it follows within a few
minutes, as cancelled countdowns are counted.

**13. A push that wakes the app during a lapse sends a heartbeat and moves "monitoring last ran" (uncommon).** The
heartbeat and the five-minute check ask only whether the session's sensors were started, not whether the app is on
screen (`+Transfers.swift:102-112`; `MonitoringEngine+ArmedCheck.swift:17-24`). So while the phone is locked, your
other devices' "Last heard" can move forward, and a later restart record can say monitoring ran after it had
stopped. The timer firing in a background wake is ordinary iOS behaviour, not tested here. Fix: no heartbeat and no
stamp while a lapse is open.

**14. Screens that say more than the app knows.**

- "Armed for" on the pad and "Last armed" on Home include time when nothing was watched (a side-button lock, the app
  sent away). The gap shows only as two rows in the log, one of them a status entry that Home's "(N new)" does not
  count. The store listing says the timer is there "so a gap in coverage shows afterwards" (_LIVE_APP_STORE.md:40),
  while README.md:710-712 says the time is inside it. Fix: show the not-watched total beside the timer.
- Home's line "Recovered an interrupted armed session" is cleared by the automatic re-arm in the same launch that
  sets it (`MonitoringEngine.swift:639`, cleared at `:2415` through the re-arm). After a crash or a kill and the
  re-arm, Home has no line about it; the log's "Monitoring interrupted" record and the later "Last armed" start
  remain. Fix: clear it at an arm the owner starts, and word it as what happened, with the two times.
- ARM then Cancel on the first arming screen needs no PIN, leaves no record, and clears Home's "Not re-armed
  automatically" line and the camera, microphone and siren notices (`MonitoringEngine.swift:2415-2418, 2473-2477`).
  Fix: leave last-session warnings up until the PIN is next entered.
- "Nothing to fix." is drawn before the checks it stands for have answered: the alert setup is marked as not owed at
  the tap (`MonitoringEngine.swift:2462`) and the camera's warm-up has 8 seconds. On a network that passes nothing
  the answer can come after the default 15-second countdown, the last screen that shows the list. Fix: show
  "Checking iCloud and the camera" until both have answered.
- With "Require Guided Access" switched off, an arm without Guided Access shows no line in the list: the line needs a
  lift or an automatic re-arm (`ArmCheck.swift:303-304`). The orange box lower on the first screen says it; the
  countdown does not.
- Calibration's verdicts ("Unsteady - may false-trip", "Microphone unavailable") show for six seconds on a card the
  owner was told to walk away from, and are not saved. "Unsteady" is worded as a false-alarm risk, yet a noisy
  calibration raises Motion's bump threshold from 0.06 g to as much as 0.25 g for the whole session
  (`Monitors/MotionMonitor.swift:171-191`). A microphone that never worked in the session leaves no entry.
- On an iPad the Proximity tripwire can never trip (no sensor), and Test Sensors still says "Clear"
  (`Monitors/ProximityMonitor.swift:46-63` never reads the setting back). Fix: read it back and say "Not available on
  this device".

**15. Wrong PINs at any pad other than the armed one leave no record (uncommon: someone with repeated access to the
unlocked, disarmed phone).** Only the armed pad records a wrong PIN (`Views/ArmedView.swift:49` is the one caller).
The count is never shown, and a correct PIN clears it. So four guesses can be made each time before the owner next
enters the PIN, with no trace: about 120 a month, and the 24 orders of four smudged digits within a week. A lockout
built at a Home gate is not looked at by ARM and has no line in the arming list, so the owner can arm a session they
cannot disarm until the wait ends. Reported by the PIN fork, with the lockout rule run from a copy. Fix: a quiet
status entry for wrong PINs at disarmed pads, one per run; show the count after a correct PIN; a line in the arming
list while a wait is running.

**16. The verifier's report.** It prints when each revision was signed, never when the event happened or what
tripped, although those are signed (seen in its output). The sentence that travels with a share is unsigned, and
nothing on the reader's screen contradicts a wrong time. Fix: print the shared record's last revision in words.
Also: a very large map in a hostile attestation makes the verifier spin (2.6 seconds for 80,000 keys, growing with
the square; `MalinoisEvidence/EvidenceCBOR.swift:136-139`; no false PASS); and "a App Store build" in the KEYS line.

**17. Hardening for limits that are already stated** (each fix is small):

- A status entry when the media volume drops while armed (today nothing reads it after the countdown).
- A status entry when a wired audio output is connected while armed.
- A status entry at 20 % and 10 % battery, as heat has, and the battery level in the restart record, so a flat
  battery can be told from a forced restart.
- Advice in Siren mode to turn on a Focus that silences calls.
- Every trigger re-anchors Motion's pose for all tripwires, so the 15-degree limit against tilting a little at a
  time applies only between triggers (`Monitors/MotionMonitor.swift:309-315`). Re-anchor only the tripwires that
  tripped.

---

## 5. One line each

### Limits already stated that remain the practical ways to beat a guarded phone

- **A forced restart.** Handling normally trips a sensor first, so one alert goes out. After the restart the phone is
  locked and silent; the interruption record waits for the phone to be unlocked and Malinois opened. Heartbeat
  silence raises no alert; since 1.14 Home on another device shows "Last heard", for whoever looks. A device that
  went quiet stays listed as armed, in the same grey text.
- **A shielded bag or a jammer.** The siren, if "Alarm on suspected attack" is on and a network was seen while
  armed. Nothing reaches the other devices until the phone reconnects. A network cut before go-live disables that
  alarm for the session; the arming list says so.
- **The Side Button option left on in Guided Access.** One press locks the screen; the lapse is recorded and alerted,
  and nothing is watched until it is back.
- **The first arm, and any arm without Guided Access.** Anyone can leave Malinois; the arming screen says so.
- **A slow, level lift; the volume buttons; a call that rings during the siren.** All stated.

**A suggestion for the first of these.** When a heartbeat from another armed device arrives, the receiving device
could schedule a local notification for some minutes later ("No word from Office shelf since 2:05 PM") and move it
forward at each beat; a disarm cancels it. It needs no server. Silent pushes are not reliable, so it would raise
false alarms on a poor network; that is why it would be the owner's choice, off by default.

### Needs one of the owner's credentials (adversarial; below High)

- **The PIN alone can lock the owner out.** Change PIN asks only for the current PIN
  (`Views/SettingsView.swift:859-881`). Someone who watched it can disarm, change it and re-arm. The documented way
  back (delete and reinstall, store/support.html:159-170) deletes the evidence on the phone. Fix: ask for Face ID,
  Touch ID or the passcode at Change PIN, as turning off alerts and backup already do, and send the change as an
  alert.
- **Settings a PIN holder weakened do not show at the next arm.** Motion, Power, Proximity and the Camera off, and
  Stealth, each leave a status entry, but the arming list reads nothing about them and can say "Nothing to fix."
  The arm already computes the difference; show it ("Changed since your last armed session: ...").
- **"You (disarm)"** marks, and dims, everything recorded from the hold to a correct PIN, whoever opened the pad.
  Word it "Disarmed with the PIN".
- **A passcode holder can guess the Malinois PIN quietly across restarts:** a restart drops the lockout's wait (41
  guesses in 1.1 hours by the PIN fork's run of the rule), at a disarmed pad with no record. Stated only for a phone
  with no passcode.
- **Another device on the Apple Account** can leave, under the tamper alert's own subscription ID, a subscription
  that never fires; the setup checks only the ID, the sentence and one flag, and a test alert still passes
  (reported: `CloudExfiltrator.swift:3248-3272`). Compare the record type and the rule too. It can also switch the
  account's alerts off mid-session unnoticed (stated, ADR 0100), and arm under this phone's label so Home shows that
  name as heard from (stated, ADR 0107).
- **A device backup** carries the log, photos and clips, readable without the Malinois PIN (stated). The PIN's hash
  is not in it.

### Rare compound, or by design

- A clock changed between a stop and the next launch can make a restart read as an app kill, or the reverse, and
  misdate the record (stated; needs iOS Settings).
- The test alert's one-a-minute limit goes by the wall clock; a clock change gets around it.
- Earlier shares of the same event can be dated to the millisecond from their fingerprints in a later ZIP (found in
  7 seconds). SECURITY.md says the fingerprints show how many signatures were made, not this.
- Three quick harmless trips use up the three loud alerts of a burst; later ones within 150 seconds of each other
  arrive quietly (ADR 0061, by design). The burst count cannot tell two armed devices apart.
- The owner's own disarm sends "Tamper detected" before the PIN is typed, then "disarmed". A PIN holder's disarm
  looks the same on the other devices.

---

## 6. Document sentences to correct

Not among the four the brief says are already corrected.

| Where | Sentence | What the code does |
|---|---|---|
| README.md:377-380 | the arming screen lists "a full iCloud" | only after an evidence upload or a test alert was refused (#3) |
| store/support.html:347 | "On battery with Auto, Vision is off and the arming screen says so" | a general sentence in grey on the countdown; nothing in the list (#5) |
| README.md:762-764 | "Leave Battery mode on Auto" for room watching | a mains cut then switches Vision off (#5) |
| SECURITY.md:1389-1393, ADR 0001 | the alarm "stands down if connectivity returns" | not when an upload failure raised it with the network up (#7) |
| SECURITY.md:1308, README.md:973-975 | a siren "stays up while the trips go on", "until the tamper stops" | only while no gap exceeds 8 seconds (28 with the ramp), with the switch off (#9) |
| README.md:663-665, :455 | "Even a 2-minute clip doesn't delay the early upload"; "the record says why" | true of the bare fact only; no reason for a clip cut by a stop (#4) |
| SECURITY.md:672, :434-440, :1316-1318 | "nothing they can hide"; only an edited backup can fill the log; "eventually ... old evidence" | #1 and #2 |
| SECURITY.md:97-100 | a later "Last armed" start means the PIN was used or Malinois re-armed itself | two more causes need no PIN: a cancelled countdown, and an arm by hand after an interruption |
| _LIVE_APP_STORE.md:40, store/APP_STORE_LISTING.md:183 | the timer is there "so a gap in coverage shows afterwards" | a lapse is inside the timer (item 14) |
| SECURITY.md:1927-1934, README.md:366-369 | a computer "needs your device passcode" to pair | a computer already trusted does not (T2) |
| SECURITY.md:1816-1819 | heat "prompts a recording attempt" | a status entry, no photo or clip (`MonitoringEngine+Thermal.swift:49-54`) |
| store/PRIVACY_POLICY.md | lists tamper and disarm alerts, status entries, heartbeats | no word on the test alert's iCloud record, its push and its watch message |
| SECURITY.md:470-471 | "get the verifier from this repository" | add: and never use `--root` with a file that came with a bundle (#10) |

---

## 7. Attacks tried that Malinois stops

- **Disarming without the PIN.** Two places end a live armed session, both after a correct PIN
  (`Views/ArmedView.swift:45`, `Views/ArmingView.swift:669`). Cancel is refused once the sensors run, and for an
  automatic re-arm (`MonitoringArmingFlow+Transitions.swift:198-210`).
- **Guessing the PIN at the armed pad.** One check for every pad, one counter in the Keychain; five free tries, then
  30 seconds doubling to an hour; 18 guesses in 8 hours, each a photographed record
  (`Services/KeychainService.swift:379-395`). Moving the clock, closing the app, or a second way in: none works.
- **The PIN from a backup.** The hash is for this device only and unreadable while locked.
- **"Forgot PIN?" while armed, from an ordinary pad, or under Guided Access.** Not there
  (`Views/RootView.swift:51-52`).
- **A face or finger to disarm, open Settings or change the PIN.** Never offered. A face added with the passcode
  does not open the log: the unlock is tied to the faces enrolled when it was turned on.
- **Stopping or shortening a running warning or siren by touching the screen or opening the pad.** A running one is
  always extended (`MonitoringEngine.swift:1755-1760`).
- **Pausing detection by opening the pad.** Only Proximity pauses.
- **Poisoning calibration without bound.** Motion, Sound and Vision each clamp what they learn.
- **A camera that hangs.** The capture has its own deadline; later trips still get records.
- **A call to silence the siren for good.** It restarts when the call ends, and a 5-second check restarts it.
- **Headphones or a Bluetooth speaker taking Siren mode's alarm.** The speaker is asked for at each start and each
  route change.
- **Trip first, then cut the network.** The bare fact goes up before the camera starts (`+Responses.swift:585`).
- **A brief jam to use the alarm up; a jam timed to a capture's end.** The alarm is ready again after a stand-down
  and is checked again when the capture ends (`MonitoringEngine+Jamming.swift:72-77, 177-180`).
- **Evidence going to another iCloud account; iCloud copies replacing or pushing out the phone's own records.**
  Neither.
- **Deleting recent evidence with "Free up iCloud space".** The 30-day floor is inside each deleting call, on
  iCloud's own dates.
- **Turning the account's alerts off with the PIN alone.** It needs Face ID, Touch ID or the passcode.
- **Owner attribution without the PIN.** A cancelled or timed-out pad clears its candidates.
- **A record lost between a trip and a forced restart.** The record's journal line is fully written before the
  response goes on.
- **The verifier, run as the README says.** Another root, another app's key, a changed or missing photo, a removed
  or added statement, reordered revisions and ZIP tricks are each refused or named. Sixty thousand rounds of damaged
  input against its ten readers produced no crash and no statement with two spellings.
- **The watch and the alert extensions.** Only the paired iPhone's messages are taken; each event is shown once; an
  alert cut off is shown later; clearing the notification list does not reset the burst count.
- **Hidden doors.** No URL scheme, no file sharing, no network endpoint other than Apple's frameworks; the test
  hooks that read environment variables are compiled out of release builds.
- **The test alert.** Its line claims sending, not arrival; it cannot run while armed.

---

## Appendix A. Tests for the working session (written, not compiled, not run)

**For #1 and #2.** A new file in `MalinoisTests/`, in the style of the repository's store tests. Each test is
written to pass on `42c2924`, showing the behaviour; turn the assertions round for the red commit.

```swift
import XCTest
@testable import Malinois

@MainActor
final class MythosEvidenceProofTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestIsolation.setUp(folderPrefix: "MythosEvidenceProof")
    }

    override func tearDown() {
        TestIsolation.tearDown()
        super.tearDown()
    }

    private func incident(_ sensor: SensorType, flood: Bool = false) -> Event {
        Event(startDate: Date(), endDate: Date(), triggeredSensors: [sensor], cloudSyncState: .localOnly,
              sustainedCount: flood ? 1 : nil)
    }

    /// #2: ten trips a minute of one sensor, fifteen triggers a minute in all, are ordinary incidents.
    func testTheFloodBarLetsTenTripsAMinuteThroughAsOrdinaryIncidents() {
        XCTAssertFalse(MonitoringTripResponder.isFloodCount(10))
        XCTAssertTrue(MonitoringTripResponder.isFloodCount(11))
        XCTAssertFalse(MonitoringTripResponder.isAggregateFlood(15))
        XCTAssertTrue(MonitoringTripResponder.isAggregateFlood(16))
    }

    /// #2: 500 more ordinary local-only incidents remove the visit's first record.
    func testFiveHundredOrdinaryIncidentsRemoveTheVisitsFirstRecord() {
        let store = EventStore()
        for _ in 0..<20 { store.add(incident(.motion)) }
        let first = incident(.motion)
        store.add(first)
        for _ in 0..<(EventStore.maxIncidentEvents - 1) { store.add(incident(.touch)) }
        XCTAssertTrue(store.events.contains { $0.id == first.id }, "499 more: still there")
        store.add(incident(.touch))
        XCTAssertFalse(store.events.contains { $0.id == first.id }, "the 500th removes it")
    }

    /// #1: on a full log a flood's sustained record is removed by the flood's own first still, and that still
    /// by the next ordinary incident.
    func testOnAFullLogASustainedRecordIsRemovedWhileItsFloodGoesOn() {
        let store = EventStore()
        for _ in 0..<EventStore.maxIncidentEvents { store.add(incident(.motion)) }
        let anchor = incident(.motion, flood: true)
        store.add(anchor)
        XCTAssertTrue(store.events.contains { $0.id == anchor.id }, "the row just added is spared")
        let still = incident(.motion, flood: true)
        store.add(still)
        XCTAssertFalse(store.events.contains { $0.id == anchor.id }, "the first still removes the sustained record")
        store.add(incident(.touch))
        XCTAssertFalse(store.events.contains { $0.id == still.id }, "the next ordinary incident removes the still")
    }
}
```

**For #7.** In `MalinoisTests/Item77RegressionTests.swift`, which has the helpers this uses (`makeRig`, `arm`,
`pump`, `settle`):

```swift
/// An upload-failure alarm raised while the network looks up is not stood down when uploads work again.
func testMythosAnUploadFailureAlarmStaysOnceUploadsWorkAgain() {
    let rig = makeRig {
        $0.jammingResponse = true
        $0.enabledSensors.remove(.camera)
    }
    var failing = true
    rig.engine.evidencePushForTesting = { _ in
        failing ? .init(syncState: .localOnly, metaFailureWasInterference: true)
                : .init(syncState: .synced, metaFailureWasInterference: nil)
    }
    rig.engine.simulateConnectivityForTesting(online: true)
    arm(rig)
    defer { rig.engine.disarm() }
    rig.engine.handleTrip(.touch)
    XCTAssertTrue(pump(until: { rig.engine.escalation == .blackout }, timeout: 3))
    failing = false                       // the internet is back; the network never went down
    rig.engine.handleTrip(.motion)        // a new event, whose upload goes through
    XCTAssertTrue(pump(until: {
        rig.store.events.contains { $0.triggeredSensors == [.motion] && $0.cloudSyncState == .synced }
    }, timeout: 3))
    settle(1.0)
    XCTAssertEqual(rig.engine.escalation, .blackout, "nothing stands the alarm down")
    XCTAssertTrue(rig.engine.alertActive)
}
```

**For item 14's Home line.** As `Item131FirstArmBriefingTests.testTheAutomaticReArmNeverShowsTheScreen`
(`MalinoisTests/Item131FirstArmBriefingTests.swift:168-184`), but plant the armed marker
(`UserDefaults.standard.set(0.5, forKey: MonitoringEngine.armedMarkerKey)`) in place of the owed flag and pass
`protectedDataAvailable: { true }`. After `engine.state == .arming`,
`XCTAssertTrue(engine.recoveredInterruptedSession)` fails today.

**For #3.** In the style of `MalinoisTests/Item248RoundLTests.swift:512-526` (its `makeVerifiedRig`): refuse the save
with `CKError(.quotaExceeded)`, push a status event (`stateChange: "armed"`), then `cloudPushRefused`,
`cloudPushRefusedForQuota` and `armCheckInput.uploadRefused` are all still false.

## Appendix B. What was run in scratch space

- The log's two removal rules, copied word for word from `EventStore.swift` and run: the outputs quoted under #1 and
  #2.
- The PIN lockout rule and the restart rule, copied and run by the PIN fork: 11 guesses in the first hour, 18 in 8
  hours, 34 in a day.
- The PIN-strength rule as shipped: it warns on 447 of the 10,000 four-digit PINs, among them the 20 most common,
  and on 47 of the 588 month-and-day dates.
- The Mac verifier, built unmodified with `swiftc` from a copy of `MalinoisEvidence/` and `MalinoisVerifier/`, on a
  forged bundle, a truncated bundle, a bundle with reordered keys and oversized attestations.
- Sixty thousand rounds of damaged input against the evidence core's ten readers.

The scratch space belongs to this session and is cleared at a restart. This report does not depend on it.
