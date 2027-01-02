# ADR 0109: A wrong PIN on any pad but the armed screen's is a status entry, at once

- **Status:** accepted (the developer's ruling B on item 242's A10, 2026-12-02;
  BACKLOG items 242, 252, 255 and 265; the design `docs/design/pin-screens.md`, revised after gpt6.2-astra's look of
  2026-12-02; after its look at the feature as built, the same day, three statements corrected and a consequence and a
  limit added). Supersedes in part ADR 0014 (decision 5 and its 2026-10-27 amendment's last sentence); amends ADR 0018
  (decision 1) and ADR 0054 (decision 2).
- **Corrected 2026-12-23** (1.17, BACKLOG 290; the developer, that day): decision 3 says "normally" now of what a
  restart does to a wait.
- **Date:** 2026-12-02

## Context

Since ADR 0014 a wrong PIN on the armed screen's disarm pad is a record with a photo; every other pad only counts
toward the lockout (its decision 5: the camera is for armed sessions; ADR 0054's decision 2 says the same of the ARM
tap's pad). Those pads are reached while no session is live: Home's four gates (the Event Log, Settings, Test Sensors
and ARM; ADR 0054), Change PIN's first step, a set-aside log's Delete, the pad that stops the automatic re-arm after
Malinois closed while armed, and the one that resumes with a PIN that outlived a reinstall (ADR 0040). Someone with the
iPhone's passcode could try five PINs between two of the owner's correct entries with no wait, and leave nothing on the
record.

## Decision

1. Each wrong PIN on these eight pads writes one status entry that names the pad, timed when it was typed, through the
   engine's status path: the kinds `wrongPIN.log`, `wrongPIN.settings`, `wrongPIN.test`, `wrongPIN.arm`,
   `wrongPIN.changePIN`, `wrongPIN.deleteSetAside`, `wrongPIN.stopReArm` and `wrongPIN.resume`, whose sentences are
   "Wrong PIN entered to view the Event Log", "... to open Settings", "... to test sensors", "... to arm", "... to
   change the PIN", "... to delete a set-aside log", "... to stop re-arming" and "... to resume with the existing PIN".
2. Only a real wrong guess writes one: a refusal that compared no PIN (a sealed Keychain, a lockout in force, a PIN
   gone from the Keychain) writes nothing, as on the armed pad, and a pad drawn locked compares nothing.
3. No second count is stored beside the lockout's. Its count and wait are unchanged and bound the rate: five wrong
   PINs without a wait, then a wait from 30 s doubling to an hour, so 11 entries in the first hour, then one an hour,
   and five more after each of the owner's correct PINs, on a phone left running (the wait's clock stops while the
   phone sleeps, and a restart normally ends a wait in progress, not the count).
4. No photo and no alert: a quiet status entry, written on the phone first. On Pro with iCloud backup on, a phone whose
   iCloud access is verified starts its upload at once, as for the other status entries, and the entry is off the
   phone once iCloud accepts it.
5. Home's "Event Log (N new)" counts these entries, though it leaves out every other state record (ADR 0018). What the
   log marks seen, and when, is unchanged.
6. A pad's wrong-PIN handler has no default: each pad says what a wrong PIN does, and a new pad must.
7. Whether earlier evidence survived a reinstall, which decides the "reinstalled" entry (ADR 0040, as amended), is
   asked when a launch first shows the resume screen, before its pad can write, and the answer is stored in the app's
   settings until the recovery finishes: a wrong PIN there, before or after a relaunch, cannot cost that entry. When
   the entry is written is unchanged.
   Since 1.15 (ADR 0114, BACKLOG item 265's group 5): where the Keychain has a PIN while the setup flag is gone and the
   settings can be read, the launch asks first, before its services write there; the resume screen asks only when no
   answer is stored.

## Where an entry goes

Checked against the code as built (2026-12-02):
- this phone's log, in the 100-entry pool of its own status entries;
- iCloud, as a quiet status record, as decision 4 says; one written before the installation's first iCloud
  verification (on a reinstall, the resume screen's always is) or while backup is off is tied to no account and stays
  on the phone for good (ADR 0039); one tied to the account but written while Pro had lapsed can go up when Pro returns;
- the owner's other devices, through the cloud decoder's list of status kinds (1.15 adds the eight, and drops any
  other kind that begins "wrongPIN."; 1.13 and 1.14 count them as records they cannot read; 1.12 and older drop them
  without a word);
- never the watch, whose relay sends incidents and, of the status entries, only the disarm signal;
- signed by the evidence signer, as this phone's other records are;
- a shared ZIP shows it alone: it names no session (ADR 0095), but for the limit below;
- by the owner's own hand or settings, whatever the backup switch says: Share on its row (its time and sentence, with
  the signed ZIP when this phone signed it); a set-aside log's ZIP, if the log it is in is later set aside (a wrong PIN
  at a set-aside log's Delete goes into the current log, never into the file on screen); a device backup, by the
  owner's iOS settings;
- no schema change: the kind rides in the record's existing `kind` field.

## Consequences

- The owner's own mistypes are on the record, one entry each, and counted on Home until the log next opens: one typed
  at the log's own gate is marked seen when the log opens, and one at a set-aside log's Delete when that visit to the
  log ends. Another device's, pulled from iCloud, counts too, with that device's name on its row; one a restore brings
  in, dated before this install, is history and does not. One the owner has seen stays seen after this phone's pool
  drops it: if a pull brings back its iCloud copy, under its own ID, Home does not count it again (the seen mark lists
  up to 2,400 records the log has dropped, as many as one pull can bring back).
- Failed Face ID or Touch ID tries are iOS's and are not recorded (until 1.17; since 1.18 normally they are, by the second amendment below).
- This phone's own status entries share a pool of 100: once it is full, each new entry, a single mistype's included,
  takes the oldest one's place, and on Pro one removed before it reached iCloud brings the existing entry "Events not
  fully backed up to iCloud were removed to make room (log full)", at most once per armed session or once a day while
  disarmed; one that stays on the phone for good (written with no verified iCloud account or under another account, or
  while backup was off) never brings it. Guessing for days replaces the whole pool at the lockout's pace, about 89 hours
  for 100 entries on a phone left running, sooner with restarts; on Pro the entries already in iCloud stay there (rare
  compound, adversarial, Low).
- The lockout counts a wrong PIN a step before its entry is written: a stop in that instant leaves a counted try with
  no entry (rare compound).
- The reinstall record's question is answered when the resume screen first shows, and the answer stands for the whole
  recovery: a read error then (the log's folder cannot be listed, or the evidence signer's file cannot be read) counts
  as an earlier log though it passes, and no "reinstalled" entry is written (rare compound; a limit).
- The re-arm's pad, opened before its session goes live, can stay up through the calibration card after it does: a
  wrong PIN typed then is a status entry naming that session, not the armed pad's photographed record (rare compound;
  a limit).
- The owner's other devices on 1.13 or 1.14 say on Home and atop their Event Log that a record in iCloud can't be read
  by their version, after each of their pulls that reaches one of these entries (a pull reads the newest records first,
  up to its limit), so no longer once newer records fill the pull, and in any case once they are updated (uncommon,
  Low). 1.12 and older drop the entries without a word. On this phone, going back to an older version (TestFlight
  testers only) shows them as "Status entry this version of Malinois does not recognize" from 1.6 on, and as "Signal
  loss" before 1.6.
- Not taken: one entry at the owner's next correct PIN, with the count of wrong ones (the review's proposal): a second
  count stored beside the lockout's, a later step that could lose or repeat it, nothing in iCloud until the owner next
  types the PIN, and the attempts' times lost. Nor a run of attempts on one record, as a cancelled countdown's run is:
  it brings that state back. Nor a record type of their own, which 1.13 and 1.14 would not fetch: a CloudKit schema
  change with its own deployment, for a line on their screens that ends with the update. Nor a kind those versions
  already read: none means a wrong PIN.

## Amendment (2026-12-22, 1.17): one more status entry counts as new on Home

The Face ID unlock's going off for changed faces or fingers (ADR 0056) counts on Home until the Event Log next opens, by the same rule
as a wrong PIN and for the same reason: someone else may have been at the pad (`Event.isStatusEntryCountedAsNew`).

## Amendment (2026-12-27, 1.18; accepted by the developer, 2026-12-28): a refused face or finger is on the record too, and an entry that could not be compared is said

- **A face or finger that iOS refuses** at the Event Log or at Test sensors is a status entry like a wrong PIN there: at once, quiet, without a
  photo, naming the screen, and counted as new on Home. The first one for each screen that nobody has read keeps its place in a full log, among the ten that do. Until now a wrong PIN at these two left an
  entry and a refused face left none, though either can be somebody else at the pad. At most one entry for each request of the pad's; which of iOS's answers
  count is one pure function (`PINScreenAuthentication.wasRefused`). It doesn't count on the keypad that comes up by itself right after a disarm, when an
  alert had been tapped while Malinois was armed. Not every attempt leaves an entry, so nobody should take a log without one for
  proof that nobody tried. Settings, ARM and the armed screen offer no face, and what opens the two screens is unchanged (ADR 0056).
- **Decision 2 stands:** an entry that compared no PIN is no wrong PIN and writes nothing. Now the pad says so, "Malinois can't check a PIN right
  now. Try again in a moment.", in orange until the next digit. Before, the digits vanished without a word, and whoever typed took it for a mistake
  of their own. During a wait the wait's own line stands alone.
- Tests: `Item290PadAnswersTests`.
