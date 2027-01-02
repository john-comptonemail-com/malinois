# ADR 0090: The event log's reading is one named state, and a locked launch waits for every file it reads

- **Status:** accepted (the developer, 2026-11-16, the settings' half and Home's
  line included; BACKLOG items 247 and 248, round c: the inventory's M4, ruled to be named in 1.14, with item 242's
  A11 and item 224's points 11 and 12, ruled to go with it; the developer's rulings, 2026-11-16).
  Corrected the same day as its code was written (Claude, told to the developer): decision 4's folder or link waits first
  beside a sealed file, which Home's line needs; decision 3 names the empty log read, a frozen log, and the keys going
  in the moment after the log was read (a second inventory's S1, which decision 3 already covered). Amended the same
  day after gpt6-astra's look at round c (the developer's ruling; item 248's round c2): decision 5's
  sentence on the journal made exact; the consequences' count of older tests; and decision 3 twice (the developer's
  rulings), which round c3 then changed again (the developer's ruling): **what the wait has in memory and
  what the unlock takes from it is now ADR 0091**, which restates those two amendments with round c3's change. The
  history is in BACKLOG item 248. Corrected 2026-11-17 (1.14's round e, BACKLOG item 252's gpt6.2-astra-2; Claude, told
  to the developer): decision 5's "a line that is not the last" was read as any last line; the exception it means is the
  torn last line it names, one with no newline after it, so a last line that ended and does not decode is said on Home
  too. Corrected again the same day (1.14's round f, gpt6.2-astra-e.5 and e.6; the developer's ruling): decision 5 said the
  checkpoint drops undecodable lines "after Home has said so", which held only for lines a launch had read; the
  checkpoint now says so itself, the next append cuts a torn last line away, and an empty line that ended counts.
  **Decision 5 is restated as ADR 0096** (accepted 2026-11-18, round g; the developer's ruling):
  amended once
  and corrected twice here, it changes again (the append and the checkpoint no longer follow a link; a look at the
  journal's last byte that fails), and by the rule for decision records its current form is a record of its own.
- **Added to by ADR 0147, 2026-12-28** (1.18; accepted by the developer, 2026-12-28): a file that can't be read is read once more before it is called broken; and a log that is damaged, too, waits in its place while
  another file that the launch reads is sealed.
- **Date:** 2026-11-16

## Context

`EventStore` reads the event log at launch, and again at the unlock when the launch could not read it (ADR 0016,
item 86). Where that reading stands is spread over these values (`EventStore.swift`, lines at `d955d460`):

- `loadFailed` (:24): the log could be neither read nor moved aside; nothing is written, and Home says so in red;
- `awaitingUnlock` (:34): the log could not be read while UIKit said the phone was locked, so the reading waits for
  the unlock notice or the app becoming active;
- `loadedCleanly` (:40): this launch read and decoded the log;
- `logWasQuarantined` (:63): the log was moved aside and a fresh one started (read by tests only), and
  `setAsideNotListed` (:68) when what was moved was a folder or a link, which Home names (ADR 0085);
- `isReadingHistory` (:54): true while the unlock's reload brings the history into memory, so that the watch relay
  sends nothing for it;
- two gates derived from them: `acceptsWrites` (:267, `!loadFailed && !awaitingUnlock`) and `hasReadTheLog` (:49,
  `loadedCleanly && !loadFailed && !awaitingUnlock`).

The reading has five real states: no log yet, read, waiting for the unlock, set aside (a fresh log started), and frozen
(the log could not be set aside). Fourteen guards in the store spell out their own subset of the flags instead of
asking the gates. Read one by one, they ask three questions: may the store write (ten: the log's save; the saves of
the reports owed, the limit's removals and the Deletes' notes; the loads of the last two, and the removals' check
against the log after the journal's recovery; a capture's save; the attachments' recovery and the waiting clips); has
this launch read the log (one: the media sweep, beside the gate's two readers in the store and
the retention's three); and is the reading still waiting (three: the seen mark and the reports owed's load, which run
on a frozen log too, and the unlock's reload, which runs only while waiting). Nothing is wrong at those places today
(both passes of item 247's inventory), but the next guard can pick the wrong subset.

Three defects in the same reading were ruled to go with it (item 248's ruling 3 (a)):

1. **Item 242's A11 (a), wider than recorded.** The reading learns that the phone is locked only from the log: a read
   that fails asks UIKit (ADR 0016). With no log at its place (`load`, :2977: a first launch, or a log set aside at an
   earlier launch with nothing written since), a launch while the phone is locked (a silent push, iOS's prewarming)
   never asks. It takes itself for unlocked and reads the store's other files, which are sealed as the log would be:
   every file of the store's has "complete unless open" protection, so none can be read while the phone is locked.
   Each failed read is then taken for damage:
   - the Deletes' notes are removed, so ADR 0083's entry is never written (A11 (a); :3414-3418);
   - the reports owed (:1143-1147) and the limit's removals (:963-968) are set aside as unreadable, so the
     reports still owed are dropped, and the signer names the removed records gone, not retired;
   - the seen mark and the restore note cannot be read, so they are written again as at a first launch
     (`establishSeenMark`, :636-651), and the next launch pull's records dated before that moment count as seen
     (ADR 0018);
   - the journal is passed over (:1792) and not read again until the next launch.

   CONFIRMED by reading for each file (A11 (a) named the Deletes' notes only); narrow: it needs a locked launch with
   no log and those files beside it.
2. **Item 224's point 11.** `load` asks `fileExists` (:2977), which follows a link and answers no when it cannot
   reach the link's file. So a link at the log's place whose file cannot be reached is taken for a first launch: the
   log behind it is neither read nor set aside, and the next save writes a new log in the link's place (the store's
   writes are atomic). A link whose file can be reached is read through. The launch's media sweep (:1544) and the
   camera's launch sweep (`waitingClipNamesClaimedByIntents`, :2494) ask the same of the attachments folder: a link
   there that cannot be reached counts as no folder, and each sweep skips its check of captures still being saved.
   Each case needs an edited backup restored to the phone.
3. **Item 224's point 12.** `recoverFromJournal` returns without a word when the journal cannot be read (:1792), and
   skips a line that does not decode (:1779-1782), which the next checkpoint's rewrite then drops (:1928). A torn last
   line, left by an append a power cut interrupted, is skipped by design (item 144's F5). Home's journal notice covers
   a journal that cannot be written, not one that cannot be read.

The settings have a second form of the same machine (ADR 0055): `AppSettings.awaitingUnlock` (:490) with its own queue
of waiting work, its own read of its canary file (`canaryState`, :597: `fileExists`, then a read) and its own wait for
the same two notices (`waitForUnlock`, :507).

## Decision

1. **One reading state, stored in one place.** `EventStore.reading` has five values:
   - `noLog`: nothing at the log's place, and nothing else the launch reads is sealed: a first launch, or a log set
     aside at an earlier launch with nothing written since;
   - `read`: this launch, or the unlock's reload, read the log and decoded it;
   - `waitingForUnlock`: a file the launch reads could not be read while UIKit said the phone was locked (decision
     3); the reading runs again at the unlock notice or the app becoming active (ADR 0016);
   - `setAside(listed:)`: the log could not be read on an unlocked phone, did not decode, or was not a plain file, and
     was moved aside under a new name; a fresh log started. `listed` is false for a folder or a link, which the Event
     Log's list does not show and Home names (ADR 0085);
   - `frozen`: the log could not be read and could not be moved; nothing is written, and Home says so in red.

   Only the reading's own steps change it (`load`, `setAside`, the unlock's reload). Where Home or the tests read the
   old flags, read-only names derived from it stand in their place (`loadFailed` is `frozen`, `setAsideNotListed` is
   `setAside(listed: false)`, `logWasQuarantined` is `setAside`); `loadedCleanly` and the stored `awaitingUnlock` go.
2. **Three named questions, and each guard asks one.**
   - `acceptsWrites`: `noLog`, `read` or `setAside` (today `!loadFailed && !awaitingUnlock`): the ten writers' guards
     and the gate's present readers;
   - `hasReadTheLog`: `read` (today `loadedCleanly && !loadFailed && !awaitingUnlock`): the media sweep and the
     gate's present readers;
   - `isWaitingForUnlock`: `waitingForUnlock`. The seen mark and the reports owed's load run unless the reading waits
     (a frozen log included, as today); the unlock's reload runs only while it waits.

   Each of the 14 guards takes the question it means, and its name says which. A reload that finds the log still
   sealed stops after the reading and waits again; today it runs every step after the reading, each stopped by its own
   guard (the inventory's probe point). `isReadingHistory` stays a flag of its own: it marks the moment the reload
   brings history into memory, not a state the reading rests in.
3. **A locked launch waits for every file it reads, not only the log (item 242's A11).** One reader serves every file
   the launch and the reload read: the log, the journal, the reports owed, the limit's removals, the Deletes' notes,
   the seen mark and the restore note. It looks at the name without following a link, reads a plain file, and when
   the read fails asks UIKit, as ADR 0016's rule does for the log today. It answers one of five: nothing there; the
   bytes; sealed (a plain file that cannot be read while UIKit says the phone is locked); unreadable (a plain file that
   cannot be read on an unlocked phone: broken); not a plain file (a folder or a link). The first sealed answer makes
   the reading wait, whichever file gave it, with no log too. Nothing of the store's is set aside, removed or written
   over because the phone was locked, and the whole reading runs again at the unlock. An unreadable file, or one that
   is not a plain file, is taken as each file takes an unreadable one today (the log, the reports owed and the limit's
   removals set aside, the Deletes' notes removed), except the journal (decision 5). The attachment intents keep their
   own reader, which already leaves an intent it cannot read where it is. A sealed answer after the log was read (the
   keys going in the moment after the read, a launch just after a lock) makes the reading wait too, and the unlock reads
   the log again.

   **What the wait has in memory and what the unlock takes from it** (round c2's two amendments of this decision, and
   round c3's change): ADR 0091. While the reading waits none of the log's records is in memory; no media goes
   without a write that drops its names; and what this phone made while the reading waited is taken as it is in
   memory at the unlock, never a copy from iCloud under one's ID.

   The log read with no log is empty, so what was recorded while the reading waited is never taken for
   records the log held (the signer's history). A frozen log stays frozen beside a sealed file: nothing more of it is
   read in this run, and the file is left as it is.
4. **A link is never followed at the log's place (item 224's point 11).** A link there is set aside as a folder there
   is, whether or not its file can be reached, and Home says so in 1.11's words (ADR 0085's line). A folder or a link
   is set aside whatever the lock state, since nothing sealed is either: at once, unless another file the launch reads
   is sealed, when the reading waits first and sets it aside at the unlock, where Home then says so (set aside before
   the wait, the reading would end as no log at the unlock, and Home would say nothing). The two sweeps ask the same
   look of the attachments folder: anything there but nothing is not "no folder", and each sweep then removes
   nothing, as for a folder it cannot list.
5. **A journal that cannot be read in full is said on Home (item 224's point 12).** (Its current form is ADR 0096:
   since 1.14's round g the append and the checkpoint no longer follow a link, and an append that cannot look at the
   journal's last byte writes a newline first. What follows is the decision as it stood before.) When the reader
   answers unreadable
   or not a plain file for the journal, or a line that ended (its newline written) does not decode, Home shows one line
   from that launch until Malinois closes, in the developer's words (approved 2026-11-16): "The event journal couldn't be
   read in full - an event recorded just before Malinois last closed may be missing from the log." A journal that cannot
   be opened or read is never written over: the append does not write over a journal it cannot open, and
   the checkpoint does not rewrite one it cannot read. A link in the journal's place is not read at the launch,
   but the append and the checkpoint follow it as before (item 224's point 7's other places), and the checkpoint's
   rewrite of a journal it can read drops the lines that do not decode, and says so on Home first when one of them
   had ended, an empty one included, whether or not a launch read it. A torn last line says nothing, by design
   (item 144's F5): the next append cuts it away, so that it does not become a line that ended. A whole record
   lacking only its newline is ended instead, and so is a fragment the append cannot read or cut, which a later
   read then says.
6. **The settings take the same reader and the same wait.** `AppSettings` reads its canary through the reader, its
   answers mapped to today's three (missing; readable; and unreadable for sealed, broken or not a plain file, which
   waits at launch and, at a notice on an unlocked phone, is replaced, as ADR 0055 says), and watches the two notices
   through the same wait as the store: the first notice ends it, and a reading still sealed waits again. Its own
   `awaitingUnlock`, its queue of waiting work and its three answers (fresh, sealed, stored) stay; they belong to its
   own reading.

## Consequences

- Behaviour changes only at the three points and the reload:
  - a launch while the phone is locked, with no log and a sealed file of the store's beside it, waits for the unlock
    instead of taking those files for damaged. A record written meanwhile waits in memory, as on any locked launch
    that has a log (ADR 0016's accepted gap), where today such a launch saved it at once;
  - a link at the log's place is set aside whether or not its file can be reached, and a folder or a link there is
    set aside at once even while UIKit says the phone is locked, unless another file the launch reads is sealed
    (today a folder there waits on such a launch). For the
    launch's reads this is also item 224's point 7; that point's other places stay as recorded (until 1.14's round g:
    the journal's append and its checkpoint follow no link since, ADR 0096; the evidence signer's file is the place
    left);
  - a journal that cannot be read in full is said on Home;
  - a file read with the log that is sealed once the log was read (the keys going in the moment after the read) makes
    the reading wait, where it was taken for damaged;
  - a reload that finds the log still sealed does nothing more until the next notice;
  - a record made while the reading waits has its later changes after the unlock (an upload's completion, an update),
    where it was put back as it was added (ADR 0091).

  Everywhere else each guard means what it meant. The settings behave as today, but for a link in the canary's place,
  which is no longer followed.
- **Tests, red first where there is a defect to show** (`Item247RoundCTests`). Pinning tests first, which pass either
  side: for each of the five states, what the store does (whether a write lands, the media sweep runs, the signer hears
  the log read, the seen mark is set) and Home's flags. Red at the same commit:
  - A11's launch: locked, no log, with the Deletes' note, the reports owed, the limit's removals, the seen mark or the
    journal sealed beside it. Each is left as it is and read at the unlock, where the Delete's entry is written, and the
    signer hears no log read before then;
  - the same five sealed once the log was read (a second inventory's S1);
  - item 224's 11: a link at the log's place whose file cannot be reached is set aside and named on Home, never
    written over; one that can be reached is not read through; a folder there on a launch that reads locked is set
    aside at once; a link at the attachments folder stops both sweeps;
  - item 224's 12: a journal that cannot be read, and a line that does not decode before the last, show Home's line;
  - a link in the settings' canary's place is not followed.

  Guards beside them: a first launch with nothing on disk writes at once; the signer hears an empty log read after a
  wait with no log; a folder beside a sealed file is set aside at the unlock and said on Home; a frozen log stays
  frozen beside a sealed file; a torn last line shows nothing; the probe, a reload that finds the log still sealed,
  changes nothing. With the fix, the reader's five answers (pure, with UIKit's answer given). As before, a plain file
  with its read permission removed stands in for a sealed one (the Simulator has no Data Protection). Ten older tests
  that stood a folder in the log's place for a sealed log now seal a plain file; the settings' own tests stay as they
  are. Round c2's and round c3's tests, for what the wait has in memory and what the unlock takes from it: ADR 0091.
- **The cost:** `EventStore.swift` (the state, the 14 guards, `load`, `setAside`, the reload, the five readers and the
  two sweeps' looks), Home's two reads, a new small file for the reader and the wait (with `look(at:)`, which moves
  there), and the settings' canary read and wait. The signer and the retention read the same two names as today.
- For whoever edits the store next, a person or an agent: one value says where the reading stands, and a new guard
  picks one of three questions by its name.
- **Not taken:**
  - asking UIKit whenever there is no log: inside `MalinoisApp.init` UIKit reads an unlocked phone as locked (ADR
    0016), so every launch with no log would wait; the store's own files tell instead;
  - a canary for the store, as the settings have: a new file written at each launch, for what the store's files
    already tell;
  - a wait of its own for each file: more states and more waits for the same protection;
  - setting an unreadable journal aside and starting a fresh one, so that the journal works again: under the log's
    set-aside name it would be listed as a log, and the media sweep would need a rule for it. Left as item 224's
    point 12 recorded its fix, said on Home;
  - one state for the reports owed and the limit's removals too: their "could not be set aside" flags stay single
    flags with one meaning each.
