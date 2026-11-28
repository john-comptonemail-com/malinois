# ADR 0106: Each armed device's last word, shown on the owner's other devices

- **Status:** accepted (the owner, 2026-11-21: "b, wording approved": the section on Home, in plain view, with the words
  below; round n of ADR 0100's plan; BACKLOG item 248's (1b), from item 255's M1 and M11). It amends ADR 0020's decision
  4 (where the reader is and what it shows); ADR 0020's decision 5 (a beat never alerts) stands. **Amended 2026-11-22**
  (round o; the owner: "a, wording approved"; BACKLOG item 248, the look at rounds m10 and n): Home pulls when it
  appears and when the app comes forward; a re-arm stopped or skipped ends a row; only the verified account's devices;
  "plugged in"; no reads in the background; the reads' cost and words, and a limit, corrected (the amendment below).
  **Superseded by ADR 0107** (2026-11-22, round p): its decisions as of round o, kept here as decided; ADR 0107 restates
  them as the code has them after round p, with the claims the look at round o found wrong put right.
- **Date:** 2026-11-21
- **Summary:** The owner's other devices show, for each device armed now, when it was last heard from and its battery,
  read from the beat record that exists; nothing alerts when the beats stop.

## Context

Cut the network, or force a restart with the buttons, before touching an armed phone, and nobody is told: every alert to
another device is made by iCloud when the armed phone's record lands; a beat that cannot go out is dropped (ADR 0020's
decision 3); and the beat's only reader is one row on the "armed" record's detail screen on another Pro device (ADR
0020's decision 4). Item 255's M1 (High in effect, everyday) and M11 (each beat carries the battery level and charging
state, which nothing reads). The plan approved on 2026-11-20 (item 248's (1b)): the other devices show when each armed
device was last heard from, with its battery, from the reader that exists, and no alert; an alert after a silence stays
the owner's open decision for 1.15, after a measurement on devices.

Three facts shape it:

- A record from another device names that device (its label in Settings, or its model when it has none) but not the
  armed session its disarm ends: the session's id stays on the phone that wrote it. So whether a device is armed is
  read per device, from the newest of its arm and disarm records that this device has.
- Each armed session saves its latest beat over one record, named for the session; the reader fetches it whole, by
  name, under the verified account's lease, and it already holds the battery level and whether the phone was charging.
  The time shown is iCloud's time of that save, not the armed phone's clock.
- Home is shown without Malinois's PIN. The arming screen's list of tripwires is behind the PIN, as reconnaissance,
  and an armed phone can run covert: a line on another device saying that this phone is armed tells whoever sees it.

## Decision

1. **Where: on Home, in plain view** (the owner's choice), below the status lines: a section, "Armed on your other
   devices", with one row for each other device armed as this device knows it: the newest of its arm and disarm records
   here says armed (as amended: a re-arm stopped or skipped ends a row as a disarm does, and only the verified
   account's devices are listed). No section when none is. A record with this device's own name is this device's
   own, come back after a reinstall, as Home's notifications line already takes it.
2. **What a row says, in the owner's words:** the device's name; "Last heard 4 min. ago, at 14:05" (iOS's words for the
   time gone by, then the time, the day before it when it is not today: "at Nov 18, 9:52 PM"); "Battery 64%, plugged
   in" ("charging" until the amendment) or "Battery 64%", as of that beat, and no battery line when the beat carried
   no level. Until a device's first answer, "Checking iCloud", and at a later read its last answer stays until the new
   one comes; with no beat yet, "No heartbeat on record"; when the read fails, "Could not check iCloud" (ADR 0020's
   words). Under the section: "A device that loses power or its connection, or is turned off, stops being heard
   from. Malinois sends no alert when it does." The time shown is iCloud's time of the beat's save, not the armed
   phone's clock.
3. **When it reads:** when the section appears, when the app comes forward while it is shown, and every five minutes
   while it is on screen (a beat's interval), counted from the end of one round of reads; nothing while the app is in
   the background (the amendment). Each round reads the armed devices one after another, each read two iCloud
   requests: the account check, then the fetch of that session's latest beat.
4. **No alert, no sound, no badge:** ADR 0020's decision 5 stands.
5. **The row on an arm record's detail screen** (ADR 0020's decision 4) stays, with the battery line under it.
6. **On Pro, on the iPhone and the iPad**, where the reader has the verified account's iCloud; the watch shows nothing
   (ADR 0042: it reads no records).

## Consequences

- **The ordinary case:** away from home, the owner opens Malinois on the iPad and sees the iPhone at home last heard
  from three minutes ago, at 64%, plugged in. **A silenced phone:** its row keeps the time it went quiet, older at each
  look, until it arms or disarms again.
- **Limits:** a device armed whose arm record this device has not pulled yet has no row until the next pull (since the
  amendment, Home's own when it appears or the app comes forward); a device whose disarm record never reached iCloud
  keeps its row until it arms or disarms again (the retention setting never removes arm and disarm records, and since
  the amendment neither does the budget of other devices' status entries, ADR 0088); two devices with the same name
  (no label set in Settings) show as one, the newer, and a device with this device's own name shows none; anyone who
  sees this device unlocked sees which devices are armed (the owner's choice of plain view); nothing tells the owner
  when the beats stop; the battery is as of the last beat.
- **Cost:** at each refresh, one read per armed device, of two iCloud requests; and since the amendment, Home's pulls
  (below).
- **Public text:** README.md's "Heartbeat silence sends no alarm" stays true; its sentences and SECURITY.md's on where
  the beat is read change, drafted with the TestFlight candidate's wording (the owner's rule of 2026-11-20).
- **Device checks on 1.14's TestFlight:** with the iPhone armed, the iPad's Home shows it with its battery when the
  iPad's Malinois comes forward after the arm (as amended: a pull, not five minutes), and the line's time moves on;
  the iPhone switched off or put out of reach of any network keeps its row with the time it went quiet; disarmed, its
  row goes once the disarm record reaches the iPad.
- **Not chosen:** the section at the top of the Event Log, behind the PIN (Claude's recommendation (a): whoever holds
  this device unlocked without the PIN would learn nothing of the armed one; the owner chose plain view, seen at a
  glance); an alert after a silence (ADR 0020's decision 5; 1.15's open decision, after a measurement); the watch (ADR
  0042); a device told apart by an identifier of its own (records carry only a name: a new field is a schema step); a
  stronger look once three beats are missed (a notice in all but name, which the plan leaves out).

## Amendment (2026-11-22, 1.14's round o): Home pulls; what ends a row; the account; the words; the reads

The look at rounds m10 and n (gpt6.2-astra; BACKLOG item 248, every finding checked in the code) found the section's
ordinary case missed: another device's arm and disarm records are silent, no subscription announcing them (an
interruption record, a disarm signal and a test alert each push), and records came in only at a launch, at Verify iCloud
access, at an alert's push or when the Event Log opened; coming forward pulled nothing. So a device armed after this
device's Malinois started was not listed until one of those happened (GPT-6-n.1). The owner ruled (a) (2026-11-22: "a,
wording approved"):

1. **Home pulls** (n.1): on Pro, when Home appears and when the app comes forward from the background, one page of each
   record type, as a push's pull: up to a hundred of the newest records of each type, thumbnails included. One at a
   time; none while the device is offline, where it could only fail and leave Home saying the event log could not be
   read; and not on a timer. A pull every five minutes while Home is on screen (the ruling's (b)) was not chosen, for
   what each pull downloads. Home appears at a launch, after a disarm and on coming back from the Event Log; a glance
   at Control Center or a notification pulls nothing.
2. **What ends a row** (n.4): an automatic re-arm stopped with the PIN before it went live ("armingCancelled") and one
   the crash-loop guard skipped ("reArmSkipped") end a device's row as a disarm does. Neither is followed by a disarm,
   and the interruption before each has already alerted the other devices; before, the device stayed listed as armed.
3. **Only the verified account's devices** (n.3): Home lists a device from the copies the account this installation is
   verified for supplied, and from copies with no supplier noted; after another account is verified, the devices of the
   account before are not listed (each copy stays bound to the account that supplied it).
4. **This device's name** (n.5): read again when Settings closes, so a label given there takes effect on Home at once,
   in this list and in the notifications line, not at the next relaunch or arm.
5. **The words** (n.6): "Battery 64%, plugged in" in place of "Battery 64%, charging": iOS's flag is true on a charger,
   charging or full, so a full phone on a charger read "charging" (the owner: "wording approved"; the app's word for the
   same flag elsewhere). A level that is not a finite number is read as none, and no battery line shows (n.12, an
   adversarial finding fixed against the rule's default: one line in this feature's new code, the failure a crash).
6. **No reads in the background** (n.7): the section's reads end when the app goes to the background and start again
   when it comes forward.
7. **Corrected:** decision 2 on "Checking iCloud" (n.9); decision 3 and the cost on what a read is (n.8); and the limit
   that blamed the retention setting, which never removes arm and disarm records: the budget of other devices' status
   entries did, and since ADR 0088's amendment of the same day it keeps the arm record of a device listed as armed
   (n.2).

**Limits, added:** a device that arms while Home stays on screen is listed at the next coming forward, at the next pull
of another kind (an alert's push, the Event Log) or at the next launch; a device's arm and disarm are ordered by the
times its own clock gave them, so a clock set back between the two can show the wrong state until the device arms or
disarms again (n.11, rare compound). **Tests:** `Item248RoundOTests`; round n's test of the time line on fixed times,
with a case across midnight (n.10: it read the clock, and failed between 00:00 and 00:04).
