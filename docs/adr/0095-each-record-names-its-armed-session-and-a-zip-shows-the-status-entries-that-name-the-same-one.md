# ADR 0095: Each record names its armed session, and a ZIP shows the status entries that name the same one

- **Status:** accepted (the developer, 2026-11-17, SECURITY.md's sentence
  on the ZIP included; proposed the same day on the developer's ruling on gpt6.2-astra's look at round e, its findings
  e.3, e.4 and e.9; BACKLOG item 252, round f). It states the window of a shared record's ZIP for records made from 1.14
  on, in the place of ADR 0093's rule, which stands for records made before, with two kinds added (decision 5). ADR
  0070's other sections stand.
  **Amended 2026-11-18** (the developer; proposed the same day on the developer's
  ruling on gpt6.2-astra's look at round f,
  its findings f.6, f.7 and f.10, and a second path inventory; BACKLOG item 252, round g): decision 4 says where a
  session's entries end; decision 3 gains the entry for something iOS reports a step before it is written; the first
  consequence restated by what happened, not by when it was written; the limit's entry named at the removal; two
  limits added. Corrected after a documents sweep of the code (Claude, told to the developer): decision 4 said one writer
  can write an entry that names a session after its "disarmed" entry, and there are two (the limit's entry is the
  second); decisions 1, 2 and 4 and the first consequence say so; the last limit said a late entry "names none" where
  the one such entry, a camera error, is not recorded at all; one limit added (a "disarmed" entry the limit has
  removed).
- **Corrected** (1.14's round h; the developer, 2026-11-18; gpt6.2-astra-g.8, BACKLOG
  item 252): decision 3's entry for something iOS reports a step before Malinois writes it is named by the session
  the report carries. Before, it was worked out from two times of the phone's clock, which can be set back. The three
  tests of round g that this record's Tests name for the camera's report went with the times; `Item252RoundHTests` has
  the session's.
- **Corrected** (round i; the developer, 2026-11-18; gpt6.2-astra-h.9, BACKLOG item 252):
  decision 2 says when a session's name is published, and that a report the camera hears in that moment names it.
- **Corrected** (round j4; the developer, 2026-11-19; gpt6.2-astra-j.13, BACKLOG item 252): decisions 1
  and 3 say that since round j a removal reported at a later launch names the armed session its report owed saved (ADR
  0099's decision 2). Before, they said it names none.
- **Decision 4 changed by ADR 0139** (1.18, BACKLOG 290): a stop between the disarm's entry and the removal of the armed marker leaves no session to recover any
  more, since the log says "disarmed". The limit's entry is the one that can still come after.
- **Date:** 2026-11-17

## Context

ADR 0093 (round e, the same day) made a shared record's ZIP show the status entries of the record's own armed session,
and worked out the session's bounds from the log's order: from the "armed" entry before the record to the "disarmed"
entry after it, or else to the next "armed" entry or the first entry of a kind written only while disarmed. It turned
down a field naming each entry's session, "for what the log's order already gives".

gpt6.2-astra's look at round e showed what the order does not give (BACKLOG item 252):

- kinds missing from the list though written only before a session is live: the Guided Access waiver, written at an
  arm before its "armed" entry, and the countdown's own lapse, an interruption with no status kind;
- kinds on the list that are written during a live session, because their writers finish other work first: "Free up
  iCloud space" writes its entry when iCloud's deletions end, a set-aside log's Delete after its file work. A trip's
  ZIP then came without its own arm and disarm;
- an entry placed by a saved time (an owed Delete's), which after a clock change can land inside an earlier session;
- kinds written on both sides (the limit's "removed to make room" entry): after a session with no disarm, one written
  while disarmed came with the old session, against SECURITY.md's "an entry made while disarmed comes alone".

In each, an entry's place in the log is not where the session's state changed. No list is complete against writers
that write late.

## Decision

1. **Each record names its armed session, or none.** Every record of this phone's that the event log takes is saved with
   the armed session that was live when what it records happened (`Event.armedSession`): the ID of that session's
   "armed" entry, or "none"; decision 3 names the exceptions (the next launch's record of an interruption names the
   session it ended, and a removal reported at a later launch names none (until round j: see decision 3)). The store
   sets it in the one function through which every record of this phone's enters the log (`EventStore.add`), from what
   the engine says at that moment, which is right for every writer that writes in the same step as the thing it records.
   The writers that write later state the name themselves (decision 3). Records made before 1.14 have no such field.
2. **When a session is live.** From its "armed" entry, which names itself, to its "disarmed" entry, which names it and
   ends it. Its name is published the moment before its entry is written, so that the entry names itself; a report the
   camera hears in that moment names the session too (round i; the developer, 2026-11-18;
   gpt6.2-astra-h.9). So the countdown, the calibration before the sensors go live, the Guided Access waiver, a
   cancelled countdown and what is written while disarmed name none, but for the records decision 3 gives a session
   though they are written after it: the next launch's record of an interruption, an incident whose trip was in the
   session, and the limit's entry for a removal made in the session. A session that the app's end cut short (a forced
   restart, a kill) is named once more when the next launch writes a record of the interruption for it: the session's
   ID is saved beside the armed marker when the session goes live, and read back there. (A kill after the session was
   sent to the background has the lapse's record, written in the session, in its place. Since 1.15, ADR 0115, that is
   true of an armed session's first five lapses: past the fifth no lapse's record is written, and the next launch
   records the kill.)
3. **The writers that write later than what they record state the name:**
   - a flood's still, whose record is written a step after its trip: the session live at the trip. (A trip's and a wrong PIN's
     records were written so too. Since 2026-12-24 they are written in the trip's own step: ADR 0122, decision 13.);
   - the next launch's record of an interruption: the session the interruption ended (decision 2);
   - an entry written under a time of its own (the signer's line, an owed Delete's entry), and the entry of work begun
     while disarmed and finished later (iCloud space freed, a set-aside log's Delete): none;
   - an entry for something iOS reports to Malinois a step before Malinois writes it (the camera's error; round g):
     the session live when it was reported, read where the report arrives, and none when none was; a report that
     names a session no longer live when it is heard is not recorded (round h: it was worked out from two times of
     the phone's clock). The other entries that begin with a notice from iOS (the phone's temperature, its clock, the
     sound's route, Guided Access) read the state again as they are written, and record that.

   The limit's "removed to make room" entry, written a step after the removal it reports or at a later launch, names the
   session live at the removal when it is written in the same run of the app, and none at a later launch (round g). As
   first decided it named the session live at its writing, the one writer left to the store: a removal made while
   disarmed could then be shown with a session that began afterwards. *Changed in 1.14's round j (ADR 0099's decision
   2):* a report owed now saves the armed session live at its removal, so the entry written at a later launch names that
   session too. Only a report saved before round j has none, and its entry names none.
4. **The window.** A shared record that names a session shows the status entries (state changes and interruptions) of
   this phone's that name the same session, wherever they are in the log up to the session's "disarmed" entry, the
   record itself left out. A shared record that names none is shown alone. **A session's entries end with its
   "disarmed" entry** (round g): an entry that names the session and comes after that entry in the log is not among
   them, and such a status entry, shared, comes alone. Two writers can write it: the next launch's record of an
   interruption, where the app stopped between the disarm's entry and the removal of the armed marker (the order item
   73 chose, so that such a stop leaves a session to recover and never neither); and the limit's "removed to make
   room" entry, where the removal was made in the session and its report runs after the disarm, as for a removal the
   "disarmed" entry's own writing makes. The rest is ADR 0070's section 2, unchanged: every retention, absence and
   unkept statement and the export statement in full; every other signature as its hash; the export statement naming
   what is shown.
5. **Records made before 1.14** name nothing, and ADR 0093's rule decides for them, read over the records that name
   nothing: the log's order, its bounds, its list. The list gains the Guided Access waiver, and the rule reads the
   countdown's lapse (an interruption whose cause says so) as written while no session was live: the two the look
   found missing. What the order cannot tell stays untold for those records: an entry written late inside an old
   session, and where a session with no disarm ended (ADR 0093's consequences).
6. **The name is the phone's bookkeeping.** It is not one of the record's signed facts (`Event.notEvidenceFields`) and
   no iCloud record carries it: it decides what a ZIP shows, as the log's order did. A recipient checks, as before,
   that the bundle shows what its export statement names.

## In three cases

- The ordinary case: arm, a trip, disarm. The trip's ZIP shows the arm and the disarm, as before. A PIN change made
  afterwards names none: shared, it comes alone, and it is in no session's ZIP.
- A theft: arm, a trip, a forced restart. The next launch's record of the interruption names the old session, so the
  trip's ZIP shows the arm and that record. What is written afterwards (a new countdown's lapse, the next arm's
  waiver, a later "removed to make room" entry) names another session or none, and is not shown.
- The other person has the PIN: they can disarm, which the session's ZIP shows as its end. What they then do in
  Settings names none: it is in no session's ZIP, and each such entry can still be shared by itself.

## Consequences

- An entry for something that happened while Malinois was not armed comes alone, for every entry made from 1.14 on.
  What is written while disarmed for something that happened to an armed session names that session: the next launch's
  record of an interruption, shown with the session it ended, and an event tripped while armed whose record is written
  just after the disarm (decision 3). The limit's entry for a removal made in a session and reported after its disarm
  names that session too, and by decision 4 comes alone. For older entries SECURITY.md says what the order can tell.
- Two limits (round g). A saved session name can outlive its session where the app stops between the armed marker's
  removal and the name's, two adjacent steps at a disarm and at a launch's recovery; a later arm stopped before it has
  saved its own name then has its interruption named for the old session. Decision 4's end covers an old session that
  was disarmed; one that was itself interrupted would show that second interruption. Two stops at two exact moments:
  left. A camera error reported in the last instant of a session and heard after its disarm is not recorded at all:
  the engine records one only while a session is active (older than this round). And where the limit has removed a
  session's "disarmed" entry while an entry written after it that names the session is still in the log, that later
  entry is shown with what is left of the session, until the limit removes it too.
- "Free up iCloud space" finishing after an arm no longer takes the arm and the disarm out of a ZIP, and no entry has
  to be on a list to be left out of one. An entry placed by its time cannot move a session's bounds.
- A new saved field on every record this phone makes. An older version ignores it.
- At the update itself: a session that was live under 1.13 when the update ended it has no saved ID, so the next
  launch's record of its interruption names none and comes alone; that session's ZIP, by ADR 0093's rule, ends with
  its last record made before the update.
- Not chosen: signing the name as one of the record's facts, which would let a recipient check that the entries shown
  belong together (a change to the public evidence format and its checker: a later ruling, if wanted); naming a
  session on the waiver that comes before its arm (the waiver is written before the session exists, and may be
  followed by none); the order's rule with a longer list (the look's findings are of writers' timing, which no list
  can state).
- Tests: `Item252RoundFTests`, red first, through the engine's own writers: every writer naming its session or none; the
  waiver and its countdown's lapse; a forced restart's record naming its session, and what is written after it; a
  set-aside log's Delete finishing during a live session; an incident, a wrong PIN's record, a flood's onset and a
  flood's still, each written after a disarm in the same step; the window by name, and records from before the field
  under the order's rule (pure); an upload's completion still marking its record sent; a writer's copy written back.
  `Item235PurgeEntryTests`: iCloud space freed names none. (The flood's two tests were added after the first chain:
  this record first said no test reached them, which item 153's tests show to be wrong.)
  `Item252RoundGTests`, red first (round g): a session's entries ending with its "disarmed" entry (pure), and through
  a launch that finds the armed marker left behind after a disarm; the camera's own hand-over of a report with its
  time; the camera's error reported before the session went live; the limit's entry named for the session live at the
  removal, the store's report of a removal carrying that session, or none for one it had before anyone listened, and
  the whole path through the store and the engine, the entry written after the disarm and coming alone. Guards,
  passing before the fix too: the camera's error reported during the session; the window chosen by the record as the
  log has it.
