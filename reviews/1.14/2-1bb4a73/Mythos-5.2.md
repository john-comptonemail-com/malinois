What became of each finding: see [the page for this release](../README.md). The report below stands as its writer left it.

# Malinois 1.14 (92) at 1bb4a73: attacking a guarded phone

Reviewer: Mythos 5.2 (claude-mythos-5-2). Date: 2026-11-19, 15:35 to 16:00.

**How this was done, and its limits.** Twenty-five minutes, by reading the code only. Nothing was built or run, no
simulator was created, and no forged bundle or edited backup was made. Six forks of this reviewer each took one group
of attacks; their working notes, with more file and line references than fit here, are in `_REVIEW_NOTES_mythos/`
(A to F). "Checked twice" below means I read the cited lines again myself after the fork reported. Everything not
marked so is one fork's reading that I did not re-read: it is here, at the owner's word, for the working session to
check. One fork claim that I did re-read was wrong (see M5), and one was weaker than reported (the watch line under
"Smaller items"), so treat the unmarked ones as leads. Where an answer depends on what iOS or iCloud does, the entry
says so and gives a test.

**Added after filing.** The report above the addendum is as filed at 15:55. The addendum at the end was added
at 16:17 at the owner's request: the reviewer's view on which of these to mitigate, for the working session to
review and consider. It is not a directive.

## Summary for the owner

What I did not find: a way to disarm without the PIN, a remote disarm or silence from another device, a forged
bundle that passes against Apple's built-in root, or an attack that breaks a sentence in README.md or SECURITY.md
outright. The documents already admit most of what works. The attacks that work are of three kinds: the phone goes
quiet and nobody is told; the alert path is cut or muted somewhere other than the phone; and the record afterwards
says less, or something other, than what happened.

Ranked by how likely they are and how much they cost the owner:

1. **Cut the phone off, or force a restart, before touching it (M1).** Nobody is told, now or later, unless the phone
   comes back online with Malinois running. Documented, and still the cheapest complete win: buttons only, no tools.
2. **A full iCloud (M4).** No alert reaches the other devices and nothing leaves the phone; the only notice is a line
   on the armed phone's Home. No attacker is needed: a 5 GB account that fills up does it.
3. **Alerts muted by a burst (M3).** After three tamper alerts in a minute, later ones arrive silently for as long as
   one follows another within 150 seconds, with no end, and alerts from all of the owner's devices are counted together.
4. **Alerts switched off from another device (M2).** One switch on the owner's iPad removes the alerts for every
   device; the armed phone does not notice, does not put them back, and writes nothing.
5. **Someone who watched the PIN (M5).** The disarm alert arrives at the ordinary level, which a Focus hides, and the
   intruder's own photo is filed as "You (disarm)" and dimmed.
6. **Turning the status entries over (M13).** With Guided Access off, or with its Side Button option left on, fifty
   trips to the Home screen and back push every older status entry off the phone: the "armed" entry, an earlier
   disarm, and the long gap of the real intrusion. No PIN. Lasting on the free tier, offline or with iCloud backup off.
7. **The restart record carries the wrong time (M6)**, and **a dying battery gives no warning (M11)**.
8. **Guessing the PIN at Home's gates leaves no trace (M7)**: four tries per visit, for ever.
9. Smaller: no jamming alarm for an armed session that started without a network (M8); the delete key delays the siren
   and warning (M9); the Mac verifier's `--root` option, its 8-character key IDs and its unused time check (M10);
   records from the owner's other devices are believed unsigned (M12).

**Fix first:** (a) a "not heard from" notice on the receiving devices (M1); (b) an arm-time test write and test alert,
which catches M4, M2 and a muted receiving device before the owner leaves; (c) an end to the quiet burst after a fixed
time, counted per sending device (M3); (d) while armed, re-check the alert subscription on the heartbeat's timer and
log its loss (M2); (e) the boot time in the restart record (M6); (f) a count of wrong PINs since the last correct one,
shown to the owner (M7); (g) one interruption record per run of them, and uploaded status entries removed before
ones not yet uploaded (M13).

**Where each entry's full notes are** (`_REVIEW_NOTES_mythos/`): M1 is C1 and B3; M2 is D1; M3 is C3 and C7; M4 is D2;
M5 is C4 and E2; M6 is B1; M7 is E1; M8 is C2; M9 is A1 and E3; M10 is F1 to F3; M11 is B2; M12 is D3; M13 is B4.

## The attacks

Paths are relative to the folder. "CE" is `Malinois/Services/CloudExfiltrator.swift`; "ME" is
`Malinois/Services/MonitoringEngine.swift`.

### M1. Cut the phone off, or restart it, before touching it: nobody is told (High in effect; a documented limit; code checked twice)
- **Attacker:** anyone. A shielded bag, a jammer, the Wi-Fi router's plug; or only the buttons (volume up, volume
  down, hold the side button: a forced restart, which no app can block).
- **Steps:** cut the network, then touch, unplug or take the phone. Or force the restart and take it.
- **What Malinois does:** every alert to another device is made by Apple's server when the armed phone's record lands
  in iCloud (CE:3094-3110); no record landing, no alert. The heartbeat is sent by the armed phone only, every 300 s,
  and a beat that cannot go out is dropped (`Malinois/Services/MonitoringCloudCoordinator+Transfers.swift:78-109`;
  ME:2122). Its only reader is the "armed" record's detail screen, when the owner opens it on another phone
  (`Malinois/Views/EventDetailView.swift:113-114, 363-364`; `Malinois/Models/Heartbeat.swift:103-105`); the watch app has
  no reader. Locally, 30 s without a network sounds the siren only if the jamming response is on, the phone had a
  network when armed, and no motion trip came in the last 10 s (`Malinois/Services/MonitoringEngine+Jamming.swift:86-104`;
  ME:2063-2064); a trip while offline for 2 s or more also goes loud (same file, 121-125). After a restart nothing runs
  until the phone is unlocked and Malinois opened (ME:509-518).
- **What the owner learns, and when:** nothing while away. The paired Apple Watch hears its phone directly, but only
  within Bluetooth range or on the same Wi-Fi (`Malinois/Services/WatchAlertRelay.swift:5-8`). If the phone is taken,
  wiped or stays offline: never.
- **Evidence that survives:** what is on the phone. In iCloud, the "armed" record and the last heartbeat.
- **How sure:** sure of the code. The documents say it: "Heartbeat silence sends no alarm." (`README.md:554`); also
  `README.md:798` and `SECURITY.md:670`. Test: arm on Pro, switch the router off, wait 15 minutes, and look at the other
  phone and the watch without opening the app.
- **Fix:** a notice on the receiving side. Each of the owner's devices that has seen an "armed" record schedules a
  local notification, "Not heard from <device> since 14:37", and each arriving beat moves it forward (beats are not
  pushed today: add a silent subscription on the beat record, or re-schedule at each background refresh); a disarm
  cancels it. It will not be punctual, and its words should say an outage looks the same.

### M2. Another device on the account switches the alerts off for every device; the armed phone neither notices nor restores them (Medium; checked twice)
- **Attacker:** a partner or colleague who can open the owner's iPad or second iPhone (its passcode or Face ID), or who
  can sign a device of their own in to the owner's Apple ID.
- **Steps:** on that device: Malinois, Settings, iCloud, "Cross-device alerts" off. Go to the armed phone. Afterwards
  turn the switch back on.
- **What Malinois does:** the switch asks only for that device's own Face ID or passcode and then removes the
  account's alert subscriptions; the code's comment says "OFF removes it for every device" and "arm and reconnect are
  create-only" (CE:3055-3077; `Malinois/Services/CloudEnrollment.swift:202-209`). The armed phone sets the
  subscriptions up only when it arms (CE:402-410) and when its network returns after a loss
  (`MonitoringEngine+Jamming.swift:33-41`; CE:431-437). With a steady connection it never looks again, and when it does
  put them back it writes nothing about the gap.
- **What the owner learns:** no alert on the other iPhone, iPad or Mac. The phone's own paired watch is still told
  (`WatchAlertRelay.swift:27-36, 107-111`, fork's reading). The device that flipped the switch writes a quiet entry in
  its own log; it raises no alert, and it stays on that device if its iCloud backup is off.
- **Evidence that survives:** the armed phone's records and photos upload as usual. Nothing says the alerts were off.
- **How sure:** code read end to end. That subscriptions are per account is CloudKit's behaviour and the app's stated
  design (`README.md:473-476`). Test: arm phone A; on device B turn the switch off; trip A; no alert on B or a third
  device; then look in A's log for any word of it.
- **Fix:** while armed, check the subscriptions on the heartbeat's timer; when one is gone, put it back, write a
  status entry ("Alerts were switched off from another device") and relay it to the watch.

### M3. Three tamper alerts in a minute make every later one silent, with no end, and all devices are counted together (Medium; receiving side checked twice)
- **Attacker:** someone who can trip a sensor without being seen (noise or a knock through a wall), or who has any
  other armed device on the account (a spare phone watching a room).
- **Steps:** cause three alert-making trips within 60 s, then one more at least every 150 s. Do the real thing whenever.
- **What Malinois does:** on each receiving iPhone and watch, once three tamper alerts have arrived within 60 s, each
  later one is shown at the passive level, without sound, with the words "one of many alerts arriving at once", for as
  long as each follows the last by less than 150 s, "however long it runs"
  (`MalinoisNotificationService/AlertBurst.swift:20-25, 57-68, 92`; `MalinoisNotificationService/NotificationService.swift:22-51`;
  the watch's extension uses the same rule). The count is of tamper pushes as such: the extension reads no record, so
  it cannot tell which device sent one (`NotificationService.swift:9-16, 53-56`). A noisy second device therefore
  mutes the alerts of the phone that matters.
- **What the owner learns:** three alerts that sound, then silence; the rest wait in Notification Center.
- **Evidence that survives:** every record and photo. Only the alert's sound and level are lost.
- **How sure:** the receiving rule is certain. The sending side was read too (by a fork; not checked twice): below
  the flood limit every trip is its own record, pushed at once
  (`Malinois/Services/MonitoringTripResponder+Responses.swift:279-306, 580-585`), and above it a flood still makes a new
  pushed record every 20 s (same file, 457-470). The pushes that go quiet are all of the tamper subscription's: any
  sensor's trip, a wrong PIN, "Monitoring interrupted" and "Signal loss". The disarm alert has its own subscription and
  is not quieted. Test: trip the armed phone three times in a minute, then every two minutes, with another device beside you.
- **Fix:** end a quiet burst after a fixed length (say 10 minutes from its first alert), let one alert in every few
  minutes sound, and count per sending device if the push can carry a device mark without changing what ADR 0046
  protects.

### M4. A full iCloud stops the alerts and the copies, and only the armed phone says so (Medium; code checked twice; iCloud's answer for a full account is assumed)
- **Attacker:** none needed (a nearly full 5 GB account). Or anyone who can add data to the owner's iCloud.
- **Steps:** the account's storage is full. Handle the armed phone.
- **What Malinois does:** the tamper record's save is refused. A refusal is not retried as a network loss is ("auth,
  quota, permission" are named as not worth retrying, CE:3002-3023) and is not treated as interference
  (`MonitoringCloudCoordinator+Transfers.swift:192`), so no siren. With no record created, iCloud has nothing to push.
  The notice is a line on the armed phone's Home: "iCloud refused an evidence upload ... Check your iCloud storage."
  (`Malinois/Views/HomeView.swift:615-616`; ME:139-142), cleared at the next arm. Nothing checks for room at arm.
- **What the owner learns:** nothing while away, the paired watch in range excepted. On return, the Home line, if
  they read it before arming again.
- **Evidence that survives:** the phone's own copy only.
- **How sure:** the refusal path is read. Test: on a test account with full storage, arm, trip, watch the other device.
  `SECURITY.md:2108-2112` describes the Home notice; the gap is that Home is on the phone the intruder has.
- **Fix:** at arm, try a small test write and say plainly when it is refused. When a tamper record is refused while
  armed, tell the watch, and do not clear the notice at the next arm.

### M5. Someone who watched the PIN: an ordinary-level alert, and their photo filed as "You (disarm)" (Medium; checked twice; the Focus part is iOS's)
- **Attacker:** anyone who saw the PIN typed.
- **Steps:** press and hold 5 s, type the PIN. Optionally re-arm so the phone looks as it was left.
- **What Malinois does:** the hold is a Touch trip with a photo and a Time Sensitive tamper alert. The disarm then
  sends its own alert, "Malinois was disarmed, or arming was cancelled, on one of your devices." (CE:3086-3092), but
  only tamper alerts are raised to Time Sensitive (`NotificationService.swift:62-68`), so under Sleep or a Focus it
  arrives silently. A correct PIN then marks every event captured during the hold and while the pad was open as the
  owner's (ME:1833-1840; `Malinois/Services/DisarmEntryCoordinator.swift:164-182`), and the log shows those rows at half
  strength with the label "You (disarm)" (`Malinois/Views/EventLogView.swift:302-303, 332`); the mark goes to iCloud too.
  No photo is taken because of the correct PIN itself. With M9's delete-key taps the pad stays open about 150 s, and
  what is captured in that time is marked the same way (fork's reading).
- **What the owner learns:** a tamper alert, then an ordinary alert. In the log, the intruder's photo is there, but the
  app has labelled it as the owner. One fork reported "no alert on a disarm"; that is wrong, the subscription exists.
- **How sure:** code certain. Documented in part (`SECURITY.md:650-652, 1197, 1803-1816`). The app cannot know who typed
  the PIN, so "You" is a claim it cannot support.
- **Fix:** label it "PIN entered (disarm)", not "You", and do not dim it; make the disarm alert Time Sensitive; take a
  front photo at every correct PIN on the armed pad.

### M6. The record of a restart or a kill is timed at the next launch, not at the restart (Medium; checked twice)
- **Attacker:** anyone at the phone; no PIN or passcode.
- **Steps:** force a restart at 02:00. The owner opens Malinois at 09:00.
- **What Malinois does:** at that launch it compares boot times and calls the ending a restart (ME:523;
  `Malinois/Support/BootStamp.swift:61-69`), then writes the record with start and end both "now" (ME:786-789). The
  new boot time, which is seconds after the restart, is in hand at ME:523 and is not saved in any record.
- **What the owner learns:** "Monitoring interrupted: the device restarted while armed", timed 09:00. On Pro and
  online, the last heartbeat bounds the restart to five minutes, if the owner looks for it; on the free tier, offline
  or with iCloud backup off, nothing places it.
- **Evidence that survives:** the record, and in a shared bundle its signed time, which a reader will take for the
  restart's.
- **How sure:** certain of the code. No promise broken (`SECURITY.md:1763` says when the record appears, not what time
  it carries).
- **Fix:** put the boot time in the restart record, in words ("the phone started again at 02:00:41"), signed with it;
  for an app that iOS ended, say "at some time before this record".

### M7. Wrong PINs at Home's gates are never recorded, and the owner's next correct PIN wipes the count (Medium; checked twice)
- **Attacker:** someone with repeated access to the phone while it is disarmed and unlocked (a partner, a housemate).
- **Steps:** open Malinois, tap Event Log or Settings, try four PINs, cancel. Come back after the owner's next entry.
- **What Malinois does:** the wait starts at the fifth wrong try (`Malinois/Services/KeychainService.swift:50, 484-488`);
  a correct entry deletes the count (`KeychainService.swift:391, 498-506`); the Home gates pass no failure handler, so
  nothing is logged (`Malinois/Views/HomeView.swift:188-194`). Dates are not flagged as easy PINs
  (`Malinois/Models/PINStrength.swift:14-15`: "Dates are not checked").
- **What the owner learns:** nothing, ever, at four tries a visit. With the default 4-digit PIN and a person who knows
  the owner's dates, the odds are real over weeks.
- **How sure:** certain. `SECURITY.md:173` says a wrong entry at the arm gate is not logged because the phone is "in
  the owner's hands"; a disarmed phone is not always.
- **Fix:** count wrong tries since the last correct entry, show the number at the next correct PIN, and write one
  status entry.

### M8. An armed session that starts with no network seen has no jamming alarm for its whole length, and nothing says so (Low to Medium; checked twice)
- **Steps:** the network is down at the moment the armed session goes live (a dropped Wi-Fi, a garage). It returns.
  Later someone cuts it on purpose.
- **What Malinois does:** "had a network at arm" is set once, when the sensors start (ME:1495), and nowhere else.
  With it false, the 30-second check, the loud response to a trip while offline, and the loud response to a failed
  upload are all off (`MonitoringEngine+Jamming.swift:49, 100-104, 121-125`;
  `MonitoringCloudCoordinator+Transfers.swift:231`). No screen mentions it (no use of the flag under `Malinois/Views/`).
- **Fix:** raise the flag once a network has been seen for a minute during the armed session; say on the arming screen
  when the jamming alarm is not in force.

### M9. Tapping the delete key on the open PIN pad holds a new siren and warning back for about 150 seconds (Low to Medium; checked twice)
- **Steps:** hold 5 s (a recorded Touch trip). Tap the delete key every 15 s, typing nothing. Meanwhile unplug or lift
  the phone.
- **What Malinois does:** every key calls the "typing" hook before the key is looked at, the delete key on an empty
  pad included (`Malinois/Views/PINViews.swift:155-160`); each call renews the 20 s quiet window
  (`DisarmEntryCoordinator.swift:88-91, 139-147`) up to the pad's life of 120 s plus 30 s (ME:2069-2072). While it is
  open a new trip's warning and siren are postponed (ME:2202-2213), and proximity is paused. An alarm already sounding
  is not stopped. No PIN is submitted, so there is no wrong-PIN record and no try is spent.
- **What the owner learns:** the trips are still recorded, photographed and pushed. The loss is the siren and the
  warning in the room.
- **How sure:** certain. `SECURITY.md:1192-1194` accepts that tapping keys holds suppression for the pad's life, while
  lines 1184-1185 say "one window per logged hold, not renewable without another". The two disagree.
- **Fix:** count only digit keys, or give the quiet window one fixed end from the pad's opening.

### M10. The Mac verifier: `--root`, 8-character key IDs, and a time check it does not make (Low to Medium; `--root` and the short key IDs checked twice)
- **Attacker:** someone who wants a recipient to accept a bundle that no iPhone signed.
- **Steps:** build a certificate chain of one's own, sign a bundle with it, and send it with a file named
  `Apple_App_Attestation_Root_CA.pem` and the instruction the public README itself gives (`_PUBLIC_README.md:188`).
- **What the verifier does:** `--root` replaces Apple's built-in root with any certificate file
  (`MalinoisVerifier/MalinoisVerifier.swift:72-80, 261-267`). Only the report's second line names the file (377-378).
  The KEYS lines still say "certified by Apple for Malinois" (419), the words under PASS still say "a key Apple
  certified" (346-348), and the exit status is 0. Separately, every key ID is printed as its first 8 characters
  (419, 723), though Settings tells the owner to give someone the ID so they can tell which iPhone signed
  (`Malinois/Models/SigningKeyRow.swift:27-29`). And no statement's time is compared with Apple's time for the key
  (`MalinoisEvidence/EvidenceVerifier.swift:76-79, 154, 170`).
- **How sure:** the option and the wording are read; no forged chain was built.
- **Fix:** compare the given root with the built-in one and, when it differs, say "PASS against the root you gave, not
  Apple's" with a non-zero status; print whole key IDs; report a signature dated before its key's certificate.

### M11. A phone running out of battery gives no warning; the battery level it sends is never read (Medium; checked twice)
- **What Malinois does:** each heartbeat carries the battery level, charging state and heat (CE:1753-1755), and the
  only reader takes the beat's server time and nothing else (CE:1804-1811). Nothing observes the battery level or Low
  Power Mode (no such observer anywhere under `Malinois/`; I checked this by search). A dying battery and a forced
  restart look the same from the other devices.
- **Fix:** show the last beat's battery level beside "last heard"; one status entry with its alert when an armed phone
  on battery falls below 20% and 10%.

### M12. Records from another device on the account are believed as written (Medium; documented at `SECURITY.md:679`)
- A stock Malinois on any signed-in device, with its label set to the guarded phone's name, raises tamper and disarm
  alerts and log rows under that name on every other device; the decoders check bounds, not signatures
  (CE:1269-1376, 1442-1476; `Malinois/Views/SettingsView.swift:532`). The guarded phone's own log is not changed.
  Combined with M3, such a device can also keep every real alert silent.
- **Fix:** carry the recording phone's signature in the cloud record and mark rows that do not verify.

### M13. Fifty trips to the Home screen and back push every older status entry off the phone (Medium; lasting on the free tier or offline; checked twice)
- **Attacker:** anyone at a phone armed without Guided Access, or under Guided Access with its Side Button option left
  on (then each press of the side button is one trip, if iOS behaves as the code expects). No PIN.
- **Steps:** do what you came to do. Then go to the Home screen and back fifty times, about three minutes.
- **What Malinois does:** each time the armed app goes to the background it writes an interruption record, with no
  limit on how often (ME:762-769), and each return writes a "resumed" record
  (`Malinois/Services/MonitoringEngine+Screen.swift:99-103`). This phone's own status entries are limited to 100, oldest
  out first, uploaded or not: the pass that takes uploaded records first runs for incidents only
  (`Malinois/Services/EventStore.swift:154, 886-912`). So the "armed" entry, an earlier "disarmed", "Guided Access
  ended" and the long gap of the real intrusion are removed. On Pro one "removed before upload" entry is written per
  armed session, with no count, and it can be pushed out in turn; on the free tier nothing is written
  (`Malinois/Services/MonitoringEngine+Retention.swift:20-31`).
- **What the owner learns:** a log of 100 short interruptions; the real gap and what came before it are gone from the
  phone. On Pro and online the entries went up as they were written, and each also fired a tamper alert, which starts
  the quiet burst of M3.
- **Evidence that survives:** incidents (trips with their photos) have a separate limit of 500 and are not touched.
  What the signer and a shared bundle then show for the removed entries was not traced.
- **How sure:** the three pieces are read. Test: arm without Guided Access, note the log, make fifty trips to the
  Home screen and back, read the log again.
- **Fix:** one interruption record per run of them, as cancelled countdowns already count on one record
  (`Malinois/Services/MonitoringArmingFlow+Transitions.swift:209-236`); and take uploaded status entries before ones
  not yet uploaded.

### Smaller items (details in the notes files; not checked twice unless it says so)
- Siren mode: every alarm starts again at 15% for 10 s and stops by itself after 28 s (`Malinois/Services/SirenPlayer.swift:237-241`; ME:1631-1666). A-physical.md, A2.
- Without Guided Access, Control Centre (volume to zero, Airplane Mode) leaves no record: only backgrounding is logged (`Malinois/Views/RootView.swift:77-82`). Depends on iOS; test in A-physical.md, A3.
- Time Sensitive only, no Critical Alerts, and no arm-time check that another device can receive an alert. C-network-alerts.md, C5.
- With the PIN, the iPhone's passcode and a way out of Guided Access, turning iCloud backup off stops the saved trips and the disarm from ever uploading; only the quiet "backup turned off" entry goes up (`Malinois/Services/MonitoringCloudCoordinator+Backup.swift:34-38, 51`). A watched PIN alone cannot do it (see "What held"). C-network-alerts.md, C8.
- A settings change is recorded when Settings closes or at the next arm, with that moment's time (`Malinois/Services/MonitoringEngine+SettingsGuard.swift:86-103`, checked twice). A PIN-holder who switches a tripwire off and swipes the app away with Settings open leaves nothing until the owner's next arm, and the entry then carries the owner's arming time. Fix: write the entry when the switch changes. E-pin.md, E8.
- Two closes of the app inside 90 seconds leave Malinois disarmed with no PIN entered, with a quiet "not re-armed" entry (ME:689-700, checked twice); possible without Guided Access, or with Voice Control left on. Home's notice of it is in memory only and is gone after another close (ME:149, checked twice). B-restart-power-time.md, B5.
- No record is written when a call or another interruption silences a sounding siren and it later returns (`Malinois/Services/SirenPlayer.swift:352-372, 505-509`), nor when the camera is interrupted while armed (`MonitoringTripResponder+Responses.swift:94-108`). A muffled microphone is neither a trip nor reported (`Malinois/Monitors/AudioMonitor.swift:316-344`); a covered lens on a flat or dark view looks the same as an uncovered one (`Malinois/Monitors/VisionDetector.swift:45-96`). A-physical.md, A4 to A7.
- One shared event's bundle shows its own armed session's status entries and nothing of other incidents beside it, and the words under PASS do not say so (`Malinois/Services/EvidenceExporter.swift:166-197`; `MalinoisVerifier/MalinoisVerifier.swift:350-354, 568`). F-evidence-backups.md, F6.
- A device that joins the account later needs only its own Face ID or passcode for "Verify iCloud access", then reads every event, photo and clip; no entry or alert tells the other devices that an installation joined (`Malinois/Services/CloudEnrollment.swift:175-199, 520`). Rows from other devices are marked as copies, not as unverified (`Malinois/Views/EventLogView.swift:306-313`). D-icloud-account.md, D6.
- Any enrolled device can remove every device's full photos and clips older than 30 days from iCloud, behind that device's Malinois PIN only (CE:2059-2071; `Malinois/Views/SettingsView.swift:788-795`). D4.
- A PIN replaced through "Forgot PIN?" leaves no record that it was replaced (`Malinois/Services/MonitoringEngine+Reinstall.swift:24-26, 47-70`). E4.
- The PIN pad does not check for screen recording or mirroring (no such check anywhere under `Malinois/`; checked twice by search). E7.
- The event log, photos and clips are in an unencrypted computer backup (`SECURITY.md:610` says so). F-evidence-backups.md.
- The watch's "Ready for alerts" line does not look at its link to the iPhone (`MalinoisWatch/WatchAlertStatus.swift:113-128`, checked twice). `SECURITY.md:288-289` says a watch away from its own iPhone is alerted through iCloud; I could not test that. Test: arm, leave with the watch only, have someone trip the phone.
- A relayed alert whose event time is over an hour behind the watch's clock joins a passive summary; it needs the armed phone's clock moved (`Malinois/Models/WatchAlertMessage.swift:61-68`; `MalinoisWatch/WatchRelayInbox.swift:162-166`). C10.
- Deleting the app's iCloud data in iOS Settings from any signed-in device removes every off-phone copy, and an armed phone finds out at its next launch (`SECURITY.md:677`). Whether that also removes the alert subscriptions was not checked. D5.
- On another iPhone restored from the owner's backup the PIN is absent and the log present; that phone's own Face ID or passcode sets a new PIN and opens the log (`Malinois/Services/KeychainService.swift:189-193, 728`; `Malinois/Views/PINViews.swift:329-334, 471-479`). The restore depends on iOS. E5.
- The wait after wrong PINs counts only time awake, so a wait slept through is still there; with M7's unrecorded tries a housemate can leave the owner up to an hour's wait (`KeychainService.swift:458-459, 513`). E6.
- A bundle and the verifier say nothing about whether a record ever left the phone; the owner's only sign is the red "Local only" label on the phone (`Malinois/Models/Event+Evidence.swift:24, 30`). F5.
- Not settled: whether someone who knows the iPhone's passcode can force a restart and act before the settings load, so that the records of it stay on the phone for good under ADR 0097. Test: armed, iCloud backup on, online; force a restart; unlock; check that the interruption record reaches the iPad and is not "Local only" on the phone. F4.

## What held

- No entry disarms without the PIN: no URL scheme, App Intent, widget or Live Activity (search, and the Info.plist); the only disarm call on the armed screen is behind the pad (`Malinois/Views/ArmedView.swift:44-49`).
- No remote disarm, silence or settings change: a push only pulls records into the log (`MonitoringCloudCoordinator+Transfers.swift:48-58`).
- A record from iCloud never replaces or edits one the phone made itself (`Malinois/Services/EventStore.swift:375, 469-470`).
- Wrong PINs on the armed pad: each is recorded with a front photo and pushed; 5 tries, then waits doubling from 30 s to 1 hour on a clock no setting moves; the count survives a kill (`Malinois/Services/MonitoringTripResponder+WrongPIN.swift:16-40`; `KeychainService.swift:453-491`).
- The PIN is stored as PBKDF2-SHA256, 120,000 rounds, for this device only, and does not travel in iCloud or an unencrypted backup (`KeychainService.swift:48-49, 728`).
- Face ID never disarms; "Forgot PIN?" exists only after a reinstall, needs device authentication and is refused under Guided Access (`Malinois/Views/PINViews.swift:329-347, 448-488`).
- A watched PIN alone cannot turn iCloud backup or the other devices' alerts off: both ask for Face ID, Touch ID or the iPhone's passcode, and the backup switch is refused under Guided Access and while armed (`Malinois/Views/SettingsView.swift:658-674`; `CloudEnrollment.swift:516-522`; `MonitoringCloudCoordinator+Backup.swift:48-49`).
- The automatic re-arm's countdown cannot be tapped away: Cancel asks for the PIN (`Malinois/Services/MonitoringArmingFlow+Transitions.swift:195-200`, checked twice).
- A restart is told from an app kill even across a clock change; a clock change of a minute or more while armed is caught (`BootStamp.swift:61-69`; `Malinois/Services/ClockWatch.swift:46-61`).
- Siren: plays with the ring switch on silent; pinned to the phone's speaker in Siren mode whatever is connected; comes back after a call (`SirenPlayer.swift:40-43, 201-226, 429-486`).
- A brief jam cannot use up the jamming alarm (`MonitoringEngine+Jamming.swift:176-187`, checked twice); captive Wi-Fi still goes loud after a failed upload (`MonitoringCloudCoordinator+Transfers.swift:194-235`).
- The alert-firing fact is pushed before the capture starts, so cutting the network a second after a trip loses the photo, not the alert (`Malinois/Services/MonitoringTripResponder+Responses.swift:580-585`).
- The paired watch is still alerted by its own iPhone with the subscriptions removed and with a full iCloud (`WatchAlertRelay.swift:66, 107-111, 239-256`).
- Tilting in small steps still trips at 15 degrees in total; a cable change either way trips; the sound baseline cannot be walked up more than 12 dB (`Malinois/Monitors/MotionMonitor.swift:264-299`; `Malinois/Monitors/PowerMonitor.swift:63-73`; `AudioMonitor.swift:102, 284-291`).
- The verifier against the built-in root: a key for another app, a swapped or missing photo, a removed statement, statements from another phone, ZIP tricks and bundle text posing as a PASS line are all refused or reported (`MalinoisEvidence/EvidenceVerifier.swift:155-168, 231-249`; `MalinoisVerifier/MalinoisVerifier.swift:98-195, 638-659`).
- The log has no delete control for an event, and flooding from iCloud cannot push the phone's own records out (`EventStore.swift:872-912`). A flood of cancelled countdowns counts on one record (`MonitoringArmingFlow+Transitions.swift:209-236`, checked twice).

## Not reached

Most of the camera controller, the restore of an edited backup, what a launch by a silent push writes before the
first unlock, how many alerts iOS delivers when a hundred records go up at once, and anything that needs a real phone
(Guided Access with a call, Emergency SOS, Voice Control, a trusted computer's backup while armed). The tests listed
in the entries above are the ones that would settle the iOS-dependent parts.

## Addendum: the reviewer's view on mitigation (added 2026-11-19, 16:17)

After the report was filed the owner asked the reviewer whether it would attempt to mitigate any of these, and then
asked for the answer to be added here **for the working session to review and consider. It is not a directive, and
the owner has ruled on none of it.**

How to weigh it:

- It is one reviewer's judgment after 25 minutes of reading the code. "Small" is an estimate, not a measurement.
- Several findings are unverified leads (see the top of the report). A finding should be confirmed before its change
  is considered. The "Fix" lines in the entries above are suggestions in the same spirit.
- The working session knows what the reviewer does not: the ledger, the earlier reviews and rulings, and the state of
  the rounds in progress. Where a suggestion meets a ruling or a decision record the reviewer saw named in the code or
  the documents, it says so; there may be others.
- The reviewer opened no ledger, handoff, earlier review or other brief. The session it ran in did load this Mac's
  memory index for the project (one line per topic), which names earlier rounds and rulings. Two remarks below come
  from that index and are marked.

### Small and low-risk, in the reviewer's view

- **M4, full iCloud:** a small test write at arming, with a plain message when iCloud refuses it. (From the memory
  index: an arm check and test alert are listed as already ruled for 1.14; this would sit with them.)
- **M9, the delete key:** one fixed quiet window per hold, 20 to 30 seconds from the pad's opening, not renewable.
  By a fork's reading, `SECURITY.md:1184-1185` already states that as the rule.
- **M7, PIN guesses at Home's gates:** count wrong tries since the last correct PIN, show the number at the next
  correct entry, and write one status entry.
- **M8, armed with no network:** say on the arming screen that the signal-loss alarm is off for this armed session.
- **M11, battery:** show the last heartbeat's battery level beside "last heard".
- **M5, the label:** "PIN entered (disarm)" in place of "You (disarm)". The app cannot know who typed the PIN.
- **M10, the Mac verifier:** print whole key IDs, and say so beside PASS when `--root` is not Apple's built-in root.
  The words under PASS were approved by the owner (the comment at `MalinoisVerifier/MalinoisVerifier.swift:343-345`),
  so any change to them is the owner's to approve.

### Worth considering, but each meets an earlier decision or has a cost

| Finding | What the reviewer would consider | What stands in the way |
|---|---|---|
| M1, the phone goes quiet | First, show "last heard from" on the other devices' Home and on the watch, where the owner sees it without opening a record. Later, an opt-in "not heard from since 14:37" notice after a long silence. | The notice reverses ADR 0020. iOS may wake the other device late, so false alarms are the risk; it needs measuring on the owner's devices. The first step has no such risk. |
| M3, the quiet burst | End a quiet burst after about 10 minutes, or let one alert sound every few minutes. | It changes ADR 0061's numbers: a re-upload after an iCloud deletion would sound a few more times than three. |
| M2, alerts switched off elsewhere | On a periodic check while armed, write a status entry and tell the paired watch. Optionally put the alerts back. | Putting them back overrides "one switch for the whole account" (`README.md:473-476`). Logging alone does not. |
| M13, status entries turned over | Limit the interruption records of one armed session and protect that session's first entries from removal. | It changes how records are written and removed. (From the memory index: rounds h to j of 1.14 are still settling those rules, with ADR 0097 to 0099; the reviewer would wait for them.) |
| M6, the restart's time | Add the phone's start-up time to the restart record. | It adds a signed field, so the bundle's format and the verifier change with it. |

### The reviewer would leave these as they are

- **M12, signing records between the owner's devices:** large, and the attacker already needs the owner's Apple ID.
- **The disarm alert's level (part of M5):** the code records the owner's ruling of 2026-10-12 and ADR 0045
  (`MalinoisNotificationService/NotificationService.swift:62-65`). The 5-second hold already sends a Time Sensitive
  alert before the disarm's.
- **A forced restart itself, and the siren's quiet start:** no app can block the first; the second is a setting the
  owner already has.
- **Critical Alerts:** not a code change. It needs an entitlement from Apple, which may be worth asking for.

### If only a few are taken up

The reviewer would look first at M4, M3 and the first step of M1: each removes a way for the alerts to fail without
the owner knowing, for little work.
