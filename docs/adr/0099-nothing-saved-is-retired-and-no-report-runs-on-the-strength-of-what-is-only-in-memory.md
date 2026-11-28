# ADR 0099: Nothing saved is retired, and no report runs, on the strength of what is only in memory

- **Status:** accepted (the owner, 2026-11-19: "ADR 0098 and 0099 approved, wording approved"; proposed the same day
  on the owner's "b, Mythos now" to gpt6.2-astra's look at round i, then "a"; BACKLOG item 252). It supersedes in part
  ADR 0091 (its decision 1's last clause, that the removals' reports wait while the reading waits, and where its round
  i correction had the restore owed decided) and ADR 0083 (decision 3's "one whose entry is in the log was done, and
  goes", read now as a saved log; and a Delete refused while its note cannot be saved). ADR 0091 and ADR 0083
  otherwise stand.
- **Corrected** (round j2, 2026-11-19; the owner: "a, a, wording approved" on round j's documents sweep, BACKLOG item
  252): decision 1 is so for a report owed too, where round j retired it as soon as its report ran (the sweep's J3),
  and, after a second sweep (the owner: "a, a, wording approved" again), the entry's allowance is spent only once the
  entry is saved and the pruning keeps the records a report still owed names (K2), a report owed being retired once its
  report has run while its file is frozen (K3); decision 3 is decided only on a reading that has read the log, where
  round j decided it at any launch whose reading waited, on what that launch had (J2); decision 1 says which entry is
  handed over again; the consequence on a set-aside log's Delete is in the owner's words as reworded (W-j4); this status
  line named ADR 0091's decision 3 for its decision 1.
- **Corrected** (round j4, 2026-11-19; the owner: "a" on the look at rounds j to j3, and "wording approved", BACKLOG
  item 252): the consequences state the limits the owner's rule of 2026-11-19 leaves (gpt6.2-astra-j.1, j.3, j.6, j.7
  and j.10; gemini-4-neon-j.3).
- **Date:** 2026-11-19

## Context

Since rounds h and i the unlock's reload places the records made while the event log's reading waited, in memory,
before it reads the set-aside Deletes' notes; the notes' reader takes every ID in memory for an entry written, so a
note is removed on the file queue after a log write that may fail, and a stop then leaves neither the entry nor the note
(the look at round i's i.2; ADR 0083 promises that a stop never loses an entry whose note was written). The removals'
reports, which round i held back while the reading waits, are checked when they are scheduled, not when they run; the
reload reads the notes and the seen mark after scheduling them, either of which can make the reading wait again; and
the count limit's own report never checks at all (i.7). A report that runs during a wait is retired in memory only and
handed over again at the next reload. The restore owed is decided after the recovery's count limit, which can take
every older row (i.8). A settings reset's note is cleared as soon as its entry is handed to the store (the second path
inventory's D4), and a Delete goes ahead with no note on disk while the event log takes no writes (D1d). Each callback
checking for itself has left three that do not: the shape of ADR 0097's "Not chosen" reason for fixes by order, where
the next one added has to remember.

## Decision

1. **Written means saved.** A set-aside Delete's note, a settings reset's note and a report owed are retired only by a
   saved log that has their entry (the store's callback after a saved write), never because the entry is in memory: a
   report owed, once a saved log has the entry its report wrote, or at once where its report wrote none (round j2).
   The marker's allowance for that entry, one an armed session or a day while disarmed, is spent only once the entry
   is saved, and the bindings' pruning keeps the records a report still owed names, which its next run reads; while
   the file of reports owed is frozen (neither read nor set aside) a report owed never reaches disk, and is retired
   once its report has run (round j2's second sweep). At a launch and at the unlock the notes' reader counts an entry
   as written only where the log as read from disk, or the journal's lines, have this phone's own row of it; an entry
   in memory only, or only a copy from iCloud, leaves its note owed. One in memory is not handed over a second time;
   one with only a copy from iCloud is written again under its first ID, which the copy gives way to (ADR 0098).
2. **One list, drained once the reading has settled.** While the event log's reading waits, the removals' reports
   (those owed from earlier launches and those made now, the count limit's own among them), the Deletes' entries owed
   and the settings reset's entry go on one list, and the reload drains it once it has settled, a wait begun part-way
   through included. None of them runs during a wait, however it was scheduled. A report owed on disk carries the
   armed session it was made in, which its entry names (ADR 0095).
3. **The restore owed, from the log as read.** Whether a restore from iCloud is owed is decided when the log is first
   read in the run, at the launch or at the unlock's reload, never while the reading waits (round j2), on the log as
   read and the journal's lines, before any merge or trim, and stands for the run, a second wait included.
4. **No Delete without its note.** A set-aside log's Delete is refused while its note cannot be saved (the event log
   takes no writes, or its reading waits): the Delete button is not offered, and the screen says why (the owner's
   words). On storage too full for the note's own write, as before (ADR 0083's consequence).

## Consequences

- Nothing stays on the phone that goes today. Reports come later: once the reload has settled, or after the next
  unlock when the reading waits again. A Delete's or a reset's entry made in memory during a wait is saved by the
  reload, as before; its note now waits for that save.
- On a full disk a note or a report stays owed and is handed over at each launch until a save has its entry. A second
  row under one ID adds nothing (ADR 0097's N1); a removal report's entry has a fresh ID each time and rests on the
  marker's allowance, one entry an armed session, or a day while disarmed (ADR 0035).
- The settings reset's entry, on the list, is written against the log as read, so it is not written again over its
  saved row, and its time is its first writing's (ADR 0098's decision 6; i.10).
- A set-aside log cannot be deleted while Home says the event log couldn't be read and new events aren't being saved,
  or while Malinois waits for the iPhone's unlock to read its event log (any launch while the iPhone is locked, the
  store's files being "complete unless open"); it can once Malinois is saving new events again (the owner's words,
  W-j4 as reworded in round j2). On a full disk Home says new events are not being saved too, and the Delete goes ahead
  (decision 4).
- Stated limits (round j4, under the owner's rule of 2026-11-19: rare compound states, and one everyday cost too small
  to matter):
  - Malinois's list of which records are on disk grows with every save in a run, rows the limit has since removed
    included, until the log is next read: roughly 160 KB of memory per 10,000 records saved in one run
    (gpt6.2-astra-j.1).
  - Reports owed that are handed over together are retired together, once a saved log has every entry any of them wrote.
    If a save fails meanwhile, a report that wrote nothing runs again at the next launch, its records' bindings kept
    until then; a second entry from it is still held to the marker's allowance (j.3).
  - If Malinois stops in the instant between a "removed to make room" entry reaching the disk and Malinois noting it,
    the next launch writes the entry again: one removal, two entries, on healthy storage too (j.6; the same question as
    round j2's K2).
  - If entries from two armed sessions first reach the disk in one save (the saves before it having failed), the
    allowance may be saved as the older session's, so a later removal in the newer session writes a second entry in it
    (j.7, gemini-4-neon-j.3).
  - A log that can be neither read nor set aside, with no other sign of earlier records, is taken for a new install's: a
    Pro launch then asks iCloud for every record, as a new install does, and Home calls the pull a restore. This is
    older than round j (j.10).
- Tests (`Item252RoundJTests`, red first): a Delete's note is not retired by an entry only in memory, nor by an iCloud
  copy, and is by the journal's line; a report handed over at the reload, the limit's own report and the Deletes'
  hand-over wait when the reading waits again, and a report for a record the journal brings back never runs; a report
  owed is saved with its armed session and names it; the restore owed is decided on the log as read; no Delete while its
  note cannot be saved; a reset's note waits for a saved log. Round g's test of a report saved before anything listened
  now hears its armed session. Round j2 (`Item252RoundJ2Tests`): a report owed stays owed until a saved log has the
  entry its report wrote, one from an earlier launch and the count limit's own, and one whose report writes no entry is
  retired once it has run; the Deletes' hand-over's test now waits after the notes were read; the restore test passes
  with decision 3 as it is now; and, after the second sweep, a report's entry never saved before a stop is written at
  the next run, the allowance holds within a run and is spent for good only once its entry is saved, the pruning keeps
  the records a report owed names, and with the reports' file frozen a report owed is retired once it has run.
- Not chosen: each callback checking the wait when it runs (three did not, and the next one added would have to
  remember); refusing a Delete on a full disk too (the note's write is the file queue's, after the Delete has begun;
  the owner's ruling on ADR 0083's case stands); deciding the restore owed later, on the merged log (the count limit
  can take every older row first).
