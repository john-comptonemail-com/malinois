# ADR 0091: What this phone made while the event log's reading waited is taken as it is in memory at the unlock

- **Status:** accepted (the developer, 2026-11-16, on BACKLOG item 248's options for gpt6-astra's look at round c2).
  It states the current decision for what the event log's reading has in memory while it waits for the unlock, and
  what the unlock's reload takes from memory: ADR 0090's decision 3 as amended twice in round c2, restated with round
  c3's change (the developer's rule: an amendment that would revise an earlier one becomes a new ADR). ADR 0090 keeps the
  rest of its decisions; the history is in BACKLOG item 248 and `docs/verification/1.14-development.md`.
- **Corrected** (1.14's round h; the developer, 2026-11-18; gpt6.2-astra-g.9, BACKLOG
  item 252): decision 3 gained the sentence on their places. Before, one with a journal line came back through the
  journal's merge and was placed below one without.
- **Corrected** (round i; the developer, 2026-11-18;
  gpt6.2-astra-h.3 to h.5 and the second path inventory's N1, N3 to N5, BACKLOG item 252): decisions 1 and 3 say where
  in the reload these records are placed, that they stay new, that a log set aside at the unlock is read as no log,
  and that the removals' reports wait while the reading waits. Before: with the log set aside, an older row only the
  journal had came back above them, the signer was told the log as read had them, and with no readable record of what
  is new they were taken for seen; with no journal, or one that could not be read, they were placed after the reload
  had attached photos and clips and read the Deletes' notes, so a note could be found owed again and its entry written
  a second time; with a readable journal and no readable record of what is new they were taken for seen, and no
  restore from iCloud was owed for an empty older log; and a reading that waited again at the journal still handed the
  removals' reports to the engine, before the journal could take one back.
- **Changed in part by ADR 0140** (1.18, BACKLOG 290): decision 3's records of the wait stay new, and where nothing says what was read the older rows count as
  new too.
- **In part superseded by ADR 0099** (round j; the developer, 2026-11-19;
  gpt6.2-astra-i.2, i.7, i.8, BACKLOG item 252): the removals' reports, the Deletes'
  entries owed and a settings reset's entry wait on one list that the reload drains once it has settled, a note or a
  report owed goes only by a saved log that has its entry, and the restore owed is decided when the log is first read
  in the run, never while the reading waits (as corrected in round j2). The records made while the reading waits are
  still taken as they are in memory; this record's other decisions stand.
- **Date:** 2026-11-16

## Context

ADR 0090 made a launch while the phone is locked wait for every file the store reads with the event log, and named the
reading's states. Three questions about the wait itself were then answered in 1.14, each after a review or a test found
a gap:

- Round c's wait once the log was read left the log's records in memory while the reading waited. The storage limits
  could then delete photos the log on disk still named, and the unlock's merge, which prefers the disk's copy of a record
  of this phone's, undid a change made to one of them (gpt6-astra's look at round c: GPT-6-c1 and c2).
- A record made while the reading waits goes into the journal as it is added, and what changes it afterwards (an
  upload's completion, an update) waits for a write of the log, which waits with the reading. The unlock's reload read
  the journal back, and the merge put the record back as it was added. Older than 1.14; found when round c2's own test
  of it failed in the developer's chain c3.
- Round c2's answer took the copy in memory of any record for its journal line. But a pull from iCloud while the reading
  waits brings this phone's own uploads back as copies from a device, so a record only the journal has could be replaced
  by its own copy from iCloud. And the unlock's reload writes the log with the journal's recovery before it reads the
  Deletes' notes, the seen mark and the restore note: if the keys go in between, the reading waits again with the record
  already in the log, and a change made in that second wait lost to the copy written (gpt6-astra's look at round c2:
  GPT-6-c2.1 and c2.2).

## Decision

1. **While the reading waits, none of the log's records is in memory.** The files read with the log are looked at as
   soon as the log decodes, before its records are used, and a sealed one makes the reading wait with only what was
   recorded meanwhile. A file found sealed later in the reading (the keys going in the moment after) drops what was
   read, the log's records and the journal's, except the records of decision 3, which stay in memory as they are; the
   removals' reports are not handed on while the reading waits, and at the unlock's reload only once the journal has
   been read (round i). A journal that can be read while the log is taken for sealed is still recovered at the launch;
   on a locked phone both are sealed.
2. **No media goes without a write that drops its names.** A deletion is owed, as after a write that failed, when no
   write was made (the reading waiting, or the log frozen), and the file goes only once a write that succeeded no longer
   names it. The byte limit's pass waits for the reading to settle.
3. **What this phone made while the reading waited is taken as it is in memory.** The store notes each record it makes
   itself (`add`) while the reading waits, until a reload ends with the reading settled. At the unlock's reload, of
   what was in memory when the reading began again, those records, and never a copy from iCloud under one's ID, take
   the place of their saved rows: the journal's lines (the record as it was added) and the log's rows (written by a
   reload that waited again part-way through). So such a record has every change made to it since: an upload's
   completion, an update, what a reload's own steps attached to it. They take their places at the top of the log
   together, in the order they were made, whether or not the journal has a line for each (round h): once the journal's
   other rows are back, whatever its reading came to (read, absent, unreadable, not a plain file, the log set aside),
   and before the reload attaches photos and clips; a journal still sealed makes the reading wait again, with them in
   memory. They stay new: the record of what is new is taken from the older rows. A log set aside at the unlock is
   read as no log: nothing of what was in memory stands for it (round i). A record only the journal has comes back as
   the journal has it, first-hand.
4. **Everything else meets the merge's rule for copies, as before:** a copy of a record of this phone's never replaces
   it, wherever the copy came from.

## Consequences

- Against 1.13: a launch that waits never has the log's records in memory, as a sealed log never had them, and media
  goes only after a write that drops its names; a record made while the reading waits has its later changes after the
  unlock, where 1.13 put it back as it was added; a copy from iCloud never takes the place of a record of this phone's
  that only the journal has, as in 1.13.
- On a phone, while it is locked, an existing journal cannot be opened, so the journal takes a line during a wait only
  where an add creates it, mostly for the first record of the wait; a record with no line reaches the unlock's merge
  from memory, as before. A record the count limit took out of memory meanwhile is not taken from memory; its saved rows
  stand.
- Tests: `Item247RoundC2Tests` (nothing of the log's in memory while the reading waits; the limits' deletions; a
  record made while waiting with its change after the unlock, an upload's completion and an update; a copy of a log
  record arriving meanwhile) and `Item247RoundC3Tests` (a copy from iCloud of a record only the journal has; a change
  made in a second wait after the reload wrote the record; what the reload attached staying through a second wait; the
  two deletion safeguards reached through a frozen log whose journal is read; which copies are taken, pure). The undo
  checks `undo_247c2`, `undo_247c2b` and `undo_247c3`. Corrected in rounds h and i: round h's test of the order
  (`Item252RoundHTests`), round i's five (`Item252RoundITests`), and `undo_252i`'s mutations 15 to 19.
- Left: an iCloud encrypted-data reset found while the reading waits re-queues only what is in memory (BACKLOG item
  248, ruled for round d). The note of what was made is cleared once a reload ends with the reading settled; no test
  reaches a second wait after that in one run.
- The cost: `EventStore.swift` (the note in `add`, the reload's taking of the copies, the journal's recovery, the wait
  part-way through a reload), and the tests above.
