# ADR 0097: A record written while the backup switch cannot be read stays on this iPhone

- **Status:** accepted (the developer, 2026-11-18; proposed the same day on the
  developer's ruling on gpt6.2-astra's look at round g, after a second path inventory;
  BACKLOG item 252, round h). It takes ADR 0094's place, which it supersedes whole, and amends ADR 0055's decision 2
  and ADR 0076's section 4 where ADR 0094 had amended them; the sentences of ADRs 0006, 0047, 0049 and 0075 that named
  the mark or the switch's refusals went with it. Corrected as its code was written (Claude, told to the developer):
  decision 6 named the discard check and the flag that owes it; the event's screen offers no download for such a
  record either, the offer's fetch naming the record as the check's would.
- **A start's record of an interruption is no such record any more** (1.18, ADR 0139): a start waits for the settings, so that record goes where the backup
  switch says. The other writers named here are as they were.
- **Amended** (round i; the developer, 2026-11-18): decision 7 is
  new, decision 6 names every place a record is named to iCloud, three sentences are corrected, and two limits are
  stated (N2 and D1, as the developer ruled) (gpt6.2-astra's look at round h, BACKLOG item 252; the developer's
  ruling: its fixes whole).
- **Decision 7 superseded by ADR 0098** (round j; the developer, 2026-11-19):
  a record written again goes only where its first writing went, and the bindings'
  pruning waits for the evidence signer, so the limit D1 goes and N2 narrows (both below). Four limits are stated for
  rows only a 1.14 development build wrote (gpt6.2-astra's look at round i, BACKLOG item 252), and the consequence on
  a record written again whose first writing was held for the account's sake is corrected (i.15).
- **Date:** 2026-11-18

## Context

Before the phone's first unlock after a restart the settings cannot be read, and Malinois runs on the defaults,
flagged as waiting (ADR 0055). Whether a record may go to iCloud is the backup switch's answer. ADR 0055 made uploads
wait and expected no record to be written then. Records can be: ADR 0094 (round f) gave such a record a mark and
decided it once the settings were read, so that it followed the owner's switch either way.

Deciding later needed more each time it was looked at. A pass at three moments. The store's memory of the records it
had marked, for a writer's own copy. A switch that waits for the decisions, with two refusals and a write it waits
for. A rule for what may be asked of iCloud meanwhile, and one for an upload's completion. gpt6.2-astra's look at
round f found four things in it, and its look at round g nine (BACKLOG item 252): a marked record the limit removed
before its decision, a log or a journal not read when the switch was changed, requests to iCloud that named a marked
record, a decision long saved that still stopped the switch, a wait with no limit, a "removed to make room" entry for
an upload that was never due, a save not synced before the switch moved.

The state all of this served is narrow. As the code stands:

- At a launch before the first unlock nothing of this phone's is written: the event log and its journal are sealed,
  the launch's recovery waits for the unlock, and the markers it reads are in the preferences store, which reads as
  empty for as long as the settings' canary is sealed (the canary has that store's protection, ADR 0055).
- At that unlock the settings' wait is the first registered (`MalinoisApp.makeServices`), and the launch's recovery
  reads the settings itself before it writes (round e); nothing else in the code fixes the order. A record is written
  with the switch unknown where the event log's reading ends before the settings are read, as when their retry finds
  the canary still sealed a moment before the log's retry reads: the writers at the end of the log's reading can then
  write (an owed set-aside Delete's entry, the limit's "removed to make room" entry, the evidence signer's owed
  line).
- At a launch whose canary is damaged on disk, every writer of the launch is in that state until the app comes on
  screen and replaces the canary: the recovery's record of an interruption among them, where UIKit answers
  "unlocked" inside the app's initializer.
- No armed session is known to begin in that state: the recovery's re-arm waits for the settings (ADR 0055's
  amendment of 1.8.2), and an arm by hand needs the app on screen and the PIN's storage readable (ADR 0055's path
  inventory), by when the settings are read or the canary replaced. No code refuses it; one begun then would have
  what it writes before the settings are read stay on the phone like any other record.

ADR 0049 answered the same question for settings that cannot be decoded: where the backup switch cannot be read,
backup is off, and what is recorded until the owner turns it on stays on the phone for good.

## Decision

1. **Not known is off, for a record written then.** A record of this phone's that the event log takes while the
   backup switch is not known (the settings waiting) is treated exactly as one taken while backup is off (ADR 0047):
   the store marks it to stay on the phone (`keptLocal`), in its journal line and in the log, and the enrollment
   registers it to no account, the hold every version since 1.5.1 honours. Both at its writing: by the one function
   through which every record of this phone's enters the log (`EventStore.add`), and by its registration with the
   enrollment, which each writer makes before that. Nothing is decided later.
2. **One answer for both.** The store's and the enrollment's question, "is a record made now to stay?", is answered
   "yes, unless backup is known to be on", where it was "yes, when backup is known to be off".
3. **The hold is fixed at the writing, also where the enrollment file cannot be read then.** A binding owed because
   that file could not be read is written at the file's first read as the backup rule decided it when the record was
   made: to no account for a record made while backup was off or not known, and otherwise, as before, to the account
   the file names then (ADR 0076's section 4). Before, the whole choice was made at the first read, by the switch as
   it was by then.
4. **What goes.** The mark that a record waits for the switch, the passes that decided it, the store's memory of the
   records it marked, the switch's wait for the decisions with its two refusals and the write it waited for, the
   discard check's rule for a marked record and the upload completion's. The backup switch is again changed only
   while disarmed, with the settings read (ADR 0047, ADR 0055): Settings loses the two reasons for a refusal it
   gained in round g.
   No binding is changed once written; ADR 0094 had allowed one change, toward the hold.
5. **A row saved with the old mark.** Only a 1.14 development build wrote it; no released version did. Wherever the
   store reads saved records of its own to use them (the log, the journal, a report owed), such a row is read as a
   record marked to stay, and is saved without the old mark from then on. Its binding is left as it was written.
6. **Nothing is asked of iCloud about a record marked to stay**, whatever its binding and whatever is noted of its
   upload. The check of a capture the storage limit discarded passes over it, so does the flag that owes that check
   when iCloud's copies are found gone, and the event's screen offers no download for it. Nor does the launch's check
   of iCloud's copies sample it, a download name it, retention ask iCloud for the heartbeat trail of an arm marked to
   stay, or a reset count it among the records to upload again (round i). An arm read with the old mark leaves the
   list of armed sessions whose trails retention trims, so its name is not asked of iCloud once its row has gone
   either. (A record made with backup off was already left out by its empty binding. The copies check, a download and
   a reset's count now say it by the mark too; retention's trim of an arm still goes by the arm's binding, and an arm
   read with the old mark leaves its list.)
   Since 1.15 (ADR 0114, BACKLOG item 265's group 5): an event past its armed session's allowance for iCloud is marked
   as it is built; its record goes up and its files never do, and the storage limit marks their discard a loss at once.
7. *Superseded by ADR 0098 (round j): a record written again goes only where its first writing went, and the bindings'
   pruning waits for the evidence signer. As it read in round i:* **A record written again takes the decision of its
   first writing** (round i). Two records can be written again
   under the ID of their first writing, at a later launch, with the switch then reading otherwise: the status entry of
   a set-aside log's Delete, which its note owes until a saved log takes the entry (ADR 0078's decision 7), and the
   evidence signer's line, which its statement owes, written under the ID of its copy in iCloud where that copy came
   back (BACKLOG item 182). Such a writing is not a new record: it takes the first writing's decision, not the
   switch's answer at the second. A Delete's note records that decision when it is written, before the Delete, and the
   entry's first writing and every later one take it. For the signer's line, its binding, written at its first writing
   and never changed (decision 4), is the decision: to no account, the line stays; to an account, it does not; and
   where the binding has gone, a copy of the line from iCloud in the log shows it went up. Only a record with none of
   these is decided by the switch as it reads at the writing (decision 1). The store's mark and the enrollment's
   registration take the same answer, and so that the binding is there to be read, the bindings' pruning leaves those
   of the records still owed a writing: each Delete's note, and each of the signer's lines owed that the signer has
   named (at a launch, after the launch's own pruning). A writing that finds this phone's own row under its ID in the
   log adds nothing. (The entry of a settings reset can be written again too, but only from the same saved settings,
   so both writings take the same answer.)

## In three cases

- The ordinary case: the settings are read at launch, the switch is known, and nothing changes.
- A theft: the phone is restarted by force. If iOS starts Malinois before the first unlock, it writes nothing of its
  own until the unlock. Its record of the interruption is written once the preferences can be read, and the settings
  with them, which the recovery reads first: it follows the switch, as before. A status entry written for the first
  time in the moment before the settings are read stays on the phone: it is in the Event Log, which says why, and with
  backup on the owner's other devices do not get it. An owed entry written again then goes only where its first
  writing went (ADR 0098).
- The other person has the PIN: nothing here depends on the PIN. The switch is changed only while disarmed; turning
  it off asks for device authentication, turning it on asks for none (item 115).

## Consequences

- The cost: with backup on, a record written in that state never reaches iCloud and raises no iCloud alert on the
  owner's other devices; a paired Apple Watch still gets the alert for an incident or an interruption directly from
  this phone, which the backup switch does not stop (ADR 0043, ADR 0047). On a phone whose settings canary is whole
  that is a status entry of the three kinds above, written for the first time in one moment at the first unlock after
  a restart (an owed entry written again then goes only where its first writing went: ADR 0098). With a canary damaged
  on disk it can be the record of an interruption. ADR 0094 did not choose this rule for that reason; it is chosen now
  because the rule that avoided the cost could not be made whole in three rounds, and this one has no later step to
  get wrong.
- ADR 0055's "nothing is marked to stay on the phone on the strength of a default" has this exception now: a record
  written while the switch is not known is marked to stay, not because a default says off but because nothing says
  on. What was recorded before that launch is as it was: it still waits, and follows the switch once it is read unless it
  was already marked to stay.
- The backup switch waits for nothing but a disarmed Malinois and the settings read: a full disk, an event log still
  being read or a log that takes no writes no longer stops a change.
- A writer's own copy of such a record is refused as one made with backup off is: by the record's row while the row is
  in the log, and by its binding to no account once the row has gone, which the upload asks before and after it is
  queued (`mayUpload`), its save loop then asking the lease and the backup rule at each try. The store's memory of
  this run's marks is not needed for it. Since round i the store hands back the record as it took it, and a status
  entry's writer (`logStateChange`), whose own copy is what its upload sends, sends that: the copy has the mark
  itself. The copies of the other writers (an interruption, a signal loss, an incident) are still without it, refused
  by the row and the binding as before.
- A record written again whose first writing was held for the account's sake (no verified account, another account
  seen, a restored hold) keeps its binding to no account and is not marked: the Event Log gives the account's reason
  for it, as at its first writing, and it is never sent (ADR 0098; round i had this sentence say it was marked, which
  held for a signer's line and an older note, not for a Delete's note written since: gpt6.2-astra-i.15).
- Left (round i, narrowed by ADR 0098): a signer's line whose row and binding have both gone and whose copy has not
  come back stays on the phone when it is written again, bound to no account; each later pull that meets its copy in
  iCloud is then refused that copy and counts as not complete, so Home says part of the log in iCloud could not be
  read (BACKLOG item 252: the second path inventory's N2). With the pruning waiting for the signer, a line loses its
  binding only after a restore of the phone from a device backup or a binding write that failed in a process that then
  ended, or never had one, made just before Malinois stopped and never written (ADR 0098's decision 7, round j2); and
  it stays with backup on too.
- Gone (round j): the limit D1, that the launch's pruning of the bindings came before the evidence signer named the
  lines it owed. The pruning waits for the signer, at a launch and when the app comes forward after an unlock (ADR
  0098's decision 5).
- Left (round j), for rows only a 1.14 development build wrote (gpt6.2-astra's look at round i, BACKLOG item 252; the
  developer's ruling). An arm that a round f or g build bound to the account, which round h wrote back marked to stay without
  the old mark, stays on the list of armed sessions whose heartbeat trails retention trims, so its beats are asked of
  iCloud by name (i.5). An arm read with the old mark from a journal line that a later decision made stale leaves that
  list although the log has it decided and eligible, so its beats are not trimmed (i.6). Two of this phone's rows
  under one ID, saved by a build before round i, both load and both count toward the event limit, until the first
  merge that changes the log makes them one (i.9). A retention pass begun before an unlock can ask iCloud about an arm
  that the unlock's reload then takes off that list (i.16, suspected). No released version wrote such a row, and a
  phone that ran no 1.14 development build has none.
- `Event.backupUndecided` is still decoded, for decision 5, and never written. An older version installed over this
  one ignores it, as before; the App Store installs no older version.
- A row saved with the old mark keeps the binding it had, the account's where it had one. Nothing of it is sent (the
  mark to stay), and decision 6 leaves it out of the discard check.
- A record marked to stay that an earlier version had flagged as owing the discard check (after iCloud's copies were
  found gone) stays flagged and is never asked about: its screen shows neither a loss nor a download.
- At an unlock the enrollment file's first read can come before the settings' (the app coming on screen, the end of
  the event log's reading). With decision 3 that order decides nothing any more.
- Not chosen: deciding later (ADR 0094, superseded here); making every writer wait for the settings (each fix by
  order has left another writer, and the next writer added would have to remember); having the launch's recovery
  read the settings inside the app's initializer too, so that its record is never written in that state (a new order
  in the initializer, for a canary damaged on disk).
- Tests (`Item252RoundHTests`, red first; round f's and round g's tests of the decision went, two became tests of the
  store's mark to stay, and two older tests that said a record made while the settings wait is not marked now say it
  is): a record written with the switch unknown is marked to stay and registered to no account at its writing, with
  backup saved on and saved off, by the recovery on screen, which is then never sent, and by the launch's own; a
  writer's own copy of it is refused with its row in the log and with its row gone; a hold, and a binding, decided at
  the writing stand when the enrollment file is read later; the switch changes with the event log's reading still
  waiting, with a log that cannot be saved and with one that takes no writes; a row with the old mark read from the
  log, the journal and a report owed; the discard check, the flag that owes it and the download's offer pass over a
  record marked to stay; backup known on leaves a record unmarked (a guard). Round i's (`Item252RoundITests`, red
  first): a Delete's entry written again takes the decision its note recorded, before the Delete, also at its first
  writing, and a note with none its binding's; the signer's line its binding's, or its copy's account (ADR 0098);
  the pruning leaves the bindings of records still owed a writing; a registration while the enrollment file cannot be
  read takes the decision given; a second row under one ID is refused; and, round h's test of a writer's copy changed,
  a status entry's writer has the store's copy; nothing is asked of iCloud about a record marked to stay by the copies
  check, a download or retention, and a reset counts none.
