# ADR 0093: A shared record's ZIP shows its own armed session's status entries, and only them

- **Status:** accepted (the owner, 2026-11-17: "b", then "go", on BACKLOG item 252's round e: item 243's fable-2 with
  gpt6.2-astra-1, as recommended there). It states the window of ADR 0070's section 2 ("the status records of the
  watch around it"), whose rule it changes; ADR 0070's other sections stand. The history is in BACKLOG items 243 and
  252 and `docs/verification/1.14-development.md`.
- **Superseded in part by ADR 0095** (1.14's round f, gpt6.2-astra's look at round e, e.3, e.4 and e.9; the owner,
  2026-11-17: "ADRs 0094 and 0095 approved"): a record made from 1.14 on names its armed session, and its window is the
  status entries that name the same one. This record's rule stands for records made before, which name nothing, read
  among themselves; its list gains the Guided Access waiver, and a countdown's own lapse is read as written while no
  session was live (decision 2 said no interruption is). Corrected with it: the consequences' example of an entry of
  another kind (a clock change is written only during a session; the limit's "removed to make room" entry is one);
  decision 3's list of what is shown in full, which left out the unkept statements; and decision 2's "so none falls
  inside a session", which two kinds of its list can (iCloud space freed and a set-aside log's Delete write their entry
  when their work ends).
- **Date:** 2026-11-17

## Context

Since 1.10 a shared record's ZIP shows in full, beside the record, "the status records of the watch around it, this
phone's own, from the arm before it to the disarm after it (to the next arm, or the log's end, without one; from the
record itself when its arm is gone)" (ADR 0070, section 2). Two reviews found that window wider than a session:

- Item 243's fable-2: a forced restart ends a session with no disarm, so the window of one of its records ran on past
  the next launch's record of the interruption, to the next arm or the log's end: a PIN change, settings changes and
  the iCloud switch made afterwards, in full.
- Item 252's gpt6.2-astra-1: the arm before the record was looked for across a disarm, so a status entry made after a
  clean disarm (a PIN change, shared to show when the code was changed) brought in the earlier session's entries, and
  every later one to the log's end. Its probe: five signed records, the fourth shared, all five read in full by the
  bundle's check.

What shows is status entries, their kinds and times, never another record's photos or clips; but the recipient was
chosen for one record.

## Decision

1. **A session's bounds.** In this phone's own rows, in the log's order: a session starts at an "armed" entry and ends
   at its "disarmed" entry; without one, at the row before the next "armed" entry, or before the first entry this
   phone writes only while disarmed, or at the log's end.
2. **Entries written only while disarmed** (`Event.isWrittenOnlyWhileDisarmed`): a PIN change, a settings change or
   reset, backup turned off or on, a set-aside log's Delete, iCloud space freed, a reinstall's entry, a re-arm skipped,
   a countdown cancelled or interrupted before its watch went live. Each is written from Settings or another screen
   behind the disarmed app's PIN, at a launch before any re-arm, or at an arm before its "armed" entry, so none falls
   inside a session. An interruption is not among them: a lapse inside a session (the app sent to the background)
   writes one, and the session goes on.
3. **The window.** A shared record inside a session shows that session's status entries in full, from its arm (or from
   the record itself, when the limit retired the arm) to the session's end. A shared "armed" entry starts its own
   session, and a shared "disarmed" entry ends its own. A record made after its session ended (a disarm, or an entry
   written only while disarmed, between it and the arm before it), or one that is itself written only while disarmed,
   is shown alone. The rest is ADR 0070's section 2: the log's order, never the clock; every retention, absence and
   unkept statement and the export statement in full; every other signature as its hash; the export statement naming
   what is shown.

## Consequences

- A recipient of a status entry made while disarmed learns that entry alone, with the signatures' bookkeeping; a
  recipient of a session's record learns that session's arm, disarm, lapses and other status entries, and nothing done
  after it ended, where the phone can tell.
- A session that ended with neither a disarm nor a later entry written only while disarmed (a forced restart followed
  only by entries of other kinds, such as the limit's "removed to make room" entry, until the next arm) still shows
  those later entries: the
  phone cannot tell where such a session ended. They are this phone's status entries, and fewer than before.
- A kind added later is outside the list until it is added: such an entry ends no session, as before this record. The
  list's test walks every kind on it.
- Not chosen: ending a session at an interruption (a lapse inside a session writes one too); showing every record
  alone (a session's record would lose the arm and disarm that date it, which ADR 0067 chose to show); a field marking
  each entry with its session (a change to every record's form, for what the log's order already gives).
- Tests: `Item252RoundETests` (each bound, each kind on the list, a real export through the bundle's check);
  `Item90ExportTests`' earlier cases, unchanged.
