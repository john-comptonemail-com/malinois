# ADR 0094: A record written while the settings wait is marked, and decided when they are read

- **Status:** superseded by ADR 0097 (2026-11-18; the note below). Accepted before (the owner, 2026-11-17: "ADRs 0094 and 0095 approved, wording approved"; proposed the same day on
  the owner's "a" to gpt6.2-astra's look at round e, its findings e.1 and e.2; BACKLOG item 252, round f). It amends ADR
  0055: decision 2's "uploads wait without marking anything" and its "Not covered" paragraph; the rest of ADR 0055
  stands, and so does round e's order (the launch's recovery, where it waited, reads the settings first when they can be read). Corrected
  as its code was written (Claude, told to the owner): decision 4 said the check of an upload's copy passes over the
  mark and the name; it passes over the name, the mark needing no such care.
  **Amended 2026-11-18** (the owner: "ADR amendments approved, wording approved"; proposed the same day on the owner's
  "a" to gpt6.2-astra's look at round f, its findings f.1 to f.4, f.11 and f.12, and a second path inventory; BACKLOG
  item 252, round g): decisions 6 to 9 added (the switch waits for the decisions; a writer's own copy; nothing of a
  marked record asked of iCloud; an upload's completion passes over the mark, which decision 4's parenthesis had
  denied), the third case's sentence on the switch corrected, the consequence on a hold still owed restated, three
  consequences added. Corrected as its code was written, and after a documents sweep of it (Claude, told to the
  owner): decision 6 and the consequence on a refused change read as if the log were written and awaited at every
  change of the switch (it is where a decision is not yet known to be on disk, and with nothing decided a log that
  cannot be saved does not stop a change); decision 6's "or a record can be given neither restriction" is said as what
  it means for a record in the log, and decision 7 says what holds for a copy whose row has gone; decision 7's "for
  the rest of the run" is now what the code does (as first written, a later change of the switch released such a
  copy); decision 3 names the third moment of the pass; the consequence on a reset names ADR 0049.
- **Superseded by ADR 0097** (1.14's round h; the owner, 2026-11-18: "ADR 0097 approved, wording approved"): a record
  written while the backup switch cannot be read stays on the phone for good, as one written with backup off does,
  and nothing is decided later. What follows is the record of rounds f and g, as it stood.
- **Date:** 2026-11-17

## Context

Before the phone's first unlock after a restart the settings cannot be read, and Malinois runs on the defaults,
flagged as waiting (ADR 0055). Whether a record may go to iCloud is the backup switch's answer, so ADR 0055 made
uploads wait and marked nothing: a record written during the wait was neither marked to stay on the phone nor held
from the account. ADR 0055 expected no record then.

Records are written then. Round e found one writer, the launch's recovery, and put the settings' read before its
write. gpt6.2-astra's look at round e found the rest (BACKLOG item 252):

- the recovery still writes while the settings wait when the app comes on screen before the phone's keys arrive
  (item 165's A3 has that record written at once), and the launch's own recovery can run past round e's line;
- an owed set-aside Delete's entry, the limit's "removed to make room" entry and the signer's owed line are written
  when the event log has been read, which can be before the settings are;
- with a settings canary damaged on disk, every writer at a launch is one of these until the app's activation
  replaces the canary.

Such a record is never looked at again. With backup saved off it stays on the phone only as long as backup stays off:
turned on later, it goes up, against the rule that a record made while backup is off never uploads (item 115). The
reach is narrow, a moment at the first unlock or a damaged file. But no order of the writers is right for a state in
which the settings cannot be read at all, and each fix by order has left another writer: round e's path inventory
missed three.

## Decision

1. **The mark.** A record of this phone's that the event log takes while the backup switch is not known (the settings
   waiting) is saved with a mark saying so (`Event.backupUndecided`), in its journal line and in the log. The store
   sets it, in the one function through which every record of this phone's enters the log (`EventStore.add`), so no
   writer has to remember it. A record made with the switch known is not marked; with backup off it is marked to stay
   on the phone, as before (`keptLocal`).
2. **Nothing marked is sent.** The upload's rule (`backupAllows`) refuses a marked record, on every path that asks it:
   the upload after a record is written, the fact sent to the owner's other devices, the pending sweep. While the
   settings wait the rule already refuses every record; the mark carries the refusal past the wait, to the decision.
3. **The decision.** Once the settings are read, each marked record is decided, in one pass:
   - backup off: the record is marked to stay on the phone and held from the account for good, as a record made with
     backup off is: `keptLocal` in the log, and its binding in the enrollment set to no account, the hold older
     versions honour too. A binding is changed only this way, toward the hold.
   - backup on: the mark is cleared. The record goes up with the sweep asked for next, tied to the account it was tied
     to when it was made.

   The pass runs when the settings are read (at a launch, or at the unlock after a wait) and when the event log's
   reading ends after a wait, whichever comes last, each time before the sweep it asks for; and, since round g, before
   each change of the switch (decision 6). So a mark that outlived the app, stopped between the write and the
   decision, is decided at the next launch.
4. **Once decided, never undecided.** The mark is the store's own, as the session name of ADR 0095 is: a caller's copy
   of a record, made before the store set them or read before the decision, changes neither when it is written back
   (`EventStore.preservingMonotonicFields`), as `keptLocal` once set already stays. (The check that an upload's copy is
   still the saved record passes over the name, which not every writer's copy has, and over the mark: decision 9.) A
   decision whose hold cannot be written (a full disk) leaves the mark, with the record already marked to stay on the
   phone, and a later pass, backup still off, tries the hold again.
5. **The mark is not evidence and is not uploaded.** It says whether a record may upload, not what it records
   (`Event.notEvidenceFields`, beside `keptLocal`), and no iCloud record carries it.
6. **The switch waits for the decisions** (round g). The backup switch is changed only when no decision is
   outstanding. Not while the event log's reading waits: marked records may be on disk unread, and the switch as it is
   when they are read would decide them. And at a change, either way, the marked records in the log are decided first,
   by the switch as it still is, and, where a decision made in this run of the app is not yet known to be on disk, the
   log is written and its write awaited, so that what was decided is on disk before the switch moves: a record decided
   to stay has its hold or, where the hold could not be written, its row marked to stay; a record decided to go has its
   mark cleared. Where that write does not land, the switch stays where it was, and Settings says so (the line
   approved with this amendment): a record in the log that could be given no hold would otherwise have neither
   restriction on disk, and one decided to go would still be marked there. Before, the switch asked only that
   Malinois was disarmed and the settings read, and a record made with
   backup saved off could be decided by a switch turned on a moment later, or lose an unsaved decision at a stop and
   be decided again the other way.
7. **A writer's own copy** (round g). The store remembers the records it marked in this run of the app. A
   writer's copy of one, made before the add and so without the mark, is refused by the upload's rule while its record
   is undecided, whether or not its row is still in the log (a full log can drop a row during its capture). An off
   decision holds each of them from the account, row or no row, and they stay refused for the rest of the run,
   whatever the switch does afterwards; an on decision releases those still undecided. No such copy outlives its
   process. A copy whose row has gone has no row to mark: where its hold cannot be written either, this run's memory
   alone refuses it, which is enough for a copy that does not outlive the run, and the switch does not wait for it.
8. **Nothing of a marked record is asked of iCloud** (round g). A marked record has never been sent, so the
   check of a capture the storage limit discarded has nothing to ask iCloud: the capture is marked lost at once, as
   for a record made with backup off. The check's fetch would have named the record; and after an off decision the
   check would have stayed owed for good, the event's screen offering a download that is always refused.
9. **An upload's completion passes over the mark** (round g), as it passes over the session's name. A
   writer's copy read from the log while its record was marked, and sent after the decision cleared the mark, is still
   that record: without this its completion was dropped, and the record sent a second time by the next sweep.

## In three cases

- The ordinary case: the settings are read at launch, nothing is marked, and nothing changes.
- A theft: the phone is restarted by force; Malinois, started before the first unlock, writes its record of the
  interruption as the app comes on screen. With backup on, the record goes up as soon as the settings are read, as
  before. With backup off, it now stays on the phone for good.
- The other person has the PIN: nothing here depends on the PIN. The switch itself is still changed only while
  disarmed; turning it off asks for device authentication, turning it on asks for none (item 115).

## Consequences

- ADR 0055's "nothing is marked, held or sent on the strength of a default" still holds: the mark says only that the
  switch was not known, and what the record becomes is decided by the switch as the owner left it.
- The record of an interruption written before the settings are read is in the log at once, as item 165's A3 has it;
  only its upload waits.
- A new saved field on a record. An older version ignores it, and installed over this one would treat a marked
  record as an ordinary one; the App Store installs no older version.
- A hold still owed when the owner turns backup on: the change is accepted only once the record's row, marked to stay
  on the phone, is on disk (decision 6); the next pass then clears the mark and writes no hold. This version never
  sends the record; its binding stays on the account, which only an older version would act on.
- The switch can refuse a change: for a moment after an unlock, while the event log is still being read; and, where a
  decision made in this run is not yet known to be on disk, until the write of the log it waits for (five seconds at
  most) lands, which it does not with the storage full, nor for the rest of the run with a log that takes no writes.
  Settings says which. With nothing decided in this run, or all of it seen saved, a log that cannot be saved does not
  stop a change.
- A marked record whose binding was only owed, the enrollment file being unreadable when it was written, loses that
  binding if the app stops before the file is first read. Decided with backup on, it has no account to go to: it stays
  on the phone, shown as a record with no verified account (ADR 0076's rule for a binding that is not known). Left as
  it is: the side that sends nothing.
- Settings that could not be decoded are reset with the backup switch as it could be read from the damaged bytes, or
  else off (ADR 0049's ruling, which ADR 0055's reset follows): the marked records are decided by that. And a log set
  aside as damaged in the moment between a
  decision's write and the retirement of the record's journal line brings the marked line back; it is decided again,
  by the switch as it is then.
- Not chosen: reading "not known" as "off" (with backup on, the record of an interruption would then never reach the
  owner's other devices); making every writer wait for the settings (each has work of its own to save meanwhile, and
  the next writer added would have to remember); a note beside the log listing the marked records (one more file a
  locked launch has to read, where the record's own line is written and synced first, ADR 0005).
- Tests: `Item252RoundFTests`, red first: the recovery writing on screen before the keys arrive, with backup read off
  and turned on later (marked, not sent, held for good) and with backup read on (sent when the settings are read),
  through the real iCloud
  lease; the launch's own recovery; an owed Delete's entry written when the log is read first; a mark that outlived the
  app; a marked record the log reads back after the settings; a hold that cannot be written; a writer's copy written
  back; the upload's rule itself, for a record this run marked and, since round g, for one it did not.
  `Item252RoundGTests`, red first (round g): the switch refused while the log's reading waits, the record then decided
  by the switch as the owner left it; a change that decides first, by the switch as it still is; a change refused
  while what was decided is not on disk (the hold's and the log's writes both failing; the change's own decision; a
  log that takes no writes); a writer's copy refused and held though its row has left the log, released by an on
  decision, and still refused, once an off decision has held it, after the switch is turned on, off and on again; no
  check of a discarded capture for a marked record; an upload's completion for a copy read while its record was
  marked; Settings' lines.
