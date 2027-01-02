# ADR 0113: Other devices told apart by an identifier, what ends their rows, and the other iCloud rules of 1.15

- **Status:** accepted (the developer's rulings on BACKLOG item 265's group 4, 2026-12-04, and
  on gpt6.2-astra's design look and on its follow-up look, with its two
  simplifications; the changed words approved; the design `docs/design/icloud-devices.md`)
- **Amended 2026-12-27 by ADR 0129** (1.18): decision 7's step goes by its other conditions alone. There is no Pro and no trial
  welcome any more, and no check whose answer it could miss.
- **Date:** 2026-12-04
- **Summary:** each device makes an identifier for itself, and Home tells devices apart by it; every interruption ends a
  device's row until its next arm, and Home lists at most ten; a long burst of tamper alerts sounds again every ten
  minutes; the evidence signer's file is opened as the journal is; the alert subscriptions' shape is checked; a new
  install is offered Verify iCloud access at the end of PIN setup or recovery. Round w, carbon-2, carbon-3 and the
  damaged enrollment file's notice are fixes, in BACKLOG and the development record.

## Context

Home listed other devices by name, so two with one name were one row, and one with this device's name was hidden (ADR
0107's limit "One name is one row"). It read no interruption, so a phone whose armed session a restart, a forced quit
or a background lapse ended stayed listed as armed. Made-up devices could fill the list and keep their arms past the
budget. After three tamper alerts within a minute, the rest of a burst came quietly for as long as it lasted, so
tampering that went on was not heard (ADR 0061). The evidence signer read and appended its file through a link. A
subscription under a known ID was checked only for its words and its mutable flag. A new install uploaded nothing
until the owner found Settings' Verify iCloud access, and nothing in the first run offered it.

## Decision

1. **An identifier per device** (question 1, A). A random UUID, made once (an add only, never over an item that cannot
   be read) and stored in the Keychain for this device only, readable after the first unlock, never synced: it outlasts
   a reinstall on the same iPhone. A status entry carries it in an encrypted field, `deviceID`, on `TamperEventStateV2`
   (a schema step: `store/CLOUDKIT_SCHEMA_1_1.md`'s Part 9); an evidence or interruption record carries it in its JSON.
   A record sent while it cannot be read goes without it. A decoder drops a value that is not a UUID and still reads the
   record; the log reads such a value as none. A status entry iCloud refuses with the field, as `.invalidArguments` or
   `.serverRejectedRequest` for its own record ID, is sent again without it, inside the same gates (the event's queue,
   its lease, its backup permission); once that lands, later status entries leave it out until the next launch. The
   merge learns an identifier one way: a held mirror with none takes the one a copy of the same event carries, and a
   newer copy that replaces it takes over the held one's; never over one already there, and never on first-hand
   evidence.
2. **Home's list** (`Heartbeat.armedOtherDevices`). A device's monitoring starts with an arm and ends with a disarm, a
   stopped or skipped re-arm, any interruption whatever its cause, or, from a record with the identifier, a
   reinstall. A device is listed while no end comes at or after its newest arm. Records with an identifier are grouped
   by it, and this device's own identifier is never listed; until it can be read, this device's name is. A record
   with none is read by name and lists its name only while no start or end of that name with an identifier comes at
   or after it; an end with none never closes a row that has one. "Resumed" lists nothing. A row shows the name on its
   device's newest record.
3. **At most ten listed** (question 5, A): those whose arms are newest, in order of name. The event store spares only
   their arms, so other devices' status entries stay within their 100 (ADR 0088).
4. **The burst's reminder** (question 4, A; a record of its own, ADR 0061 having three amendments). During a running
   burst, the first tamper alert at least ten minutes after the last one that sounded is Time Sensitive with its sound
   again. Each path decides once and gives the same decision to its record and to the delivery; an arrival becomes the
   last that sounded only when the path shows it Time Sensitive with its sound, and the record says what last sounded,
   none included; only a record from before 1.15 is read as that version left it. The watch's extension decides its
   pairing first, so a quiet copy of an alert the relay already showed takes no reminder's slot; the relay counts only
   alerts shown on their own, once posted.
5. **The signature file** (question 2, A; ADR 0096's rule). One descriptor of a plain file, opened without following a
   link, for the read, the check and the append; a missing file made exclusively; a new or empty file given the
   store's protection before its first line, or not written. A link in its place is removed, never followed, once the
   launch has answered whether an earlier install's evidence is there; until then it reads as "cannot read now" and
   counts as evidence. **Since 1.18** the same goes for anything else there that is no plain file, except that it is
   moved aside and kept under another name. The signer then goes on as after a lost file (item 190's A3).
6. **The subscriptions' shape** (question 6, A). A tamper, disarm or test subscription of another kind, record type,
   filter, firing or zone is saved again under its own ID at the next setup (the test's at the next test). The test
   subscription has its own rule: missing, no mutable pushes, another shape, a test sentence this build knows to be
   retired, or no alert text and no localization key. A later build's words are left alone (ADR 0017's decision 1).
   An alert moved to another record type, filter, firing or zone takes a new ID, and a changed test sentence lists the
   earlier ones as retired. **Since 1.18** the tamper and the disarm alert are saved again too where they have no words or no sound (ADR 0135).
7. **Verification in the first run** (question 8, A, made a step by the follow-up look). A one-time step at the end of
   PIN setup and of PIN recovery, before the trial welcome where that shows, offers Verify iCloud access on Pro, with
   backup on, when the enrollment file reads with no account ever granted, not under Guided Access, and only while the
   engine is disarmed, so it never covers a countdown. Nothing is saved for it: it is not offered to an installation set
   up before 1.15, nor when the entitlement check has not answered as the PIN step ends. The verification answers with
   an outcome (unavailable, not verified, verified) once the grant and the last lookup are known; its follow-up goes on
   after the answer and runs only when the last lookup names the granted account or fails, and a last lookup naming
   another account sets that account's hold. A deeper pull asked while one runs is owed and run after it, unless the
   running one asked for as many and ran to the end. ADR 0039's rule stands: nothing recorded before the verification
   uploads.

## Consequences

- **The ordinary case:** two phones of one model with no labels are two rows; a phone sent to the background drops off
  the other devices' Home until it arms again; a long tamper on a re-upload sounds every ten minutes; a new owner on
  Pro meets Verify iCloud access right after setting a PIN.
- **Limits** (rare compound or adversarial, stated): a clock set back between an arm and a restart dates the stop before
  the arm, which stays listed; once both an arm and its interruption have left the log, a pull can bring the arm back
  alone; the identity transitions (a 1.14 arm under one label and the first 1.15 stop under another; an identified arm,
  then a disarm and an arm without the identifier) can list a phone twice or leave an old row; a test-ID subscription
  of another shape left after Off, when its removal alone is refused, can fire on ordinary records; a device whose
  switch is off cannot send the repair; made-up arms dated as late as the clamp allows push real devices off the list;
  a 1.14 client and a later build that changes the test's sentence take turns saving it.
- **Pointers, not amendments:** ADR 0107 (decisions 1 and 8, its limits for one name and a renamed or reinstalled
  device, its silenced phone, its "Not chosen" identifier); ADR 0088 (the spared arms, at most ten); ADR 0061 (decision
  1); ADR 0096 (the signer's file); ADR 0017 (decision 1); ADR 0076 (the damaged file's notice; section 8's screens);
  ADR 0086 (the first run); ADR 0102's decision 2 and ADR 0105's decision 2 (the test subscription).
- **Not chosen:** the identifier in the default name (no schema step, but the code everywhere the name shows, and a
  stale row after an update while armed); a way to dismiss a row; adopting the records made before the first
  verification (question 8's B); reading a link in the signature file's place as "cannot write now" (question 2's B).
