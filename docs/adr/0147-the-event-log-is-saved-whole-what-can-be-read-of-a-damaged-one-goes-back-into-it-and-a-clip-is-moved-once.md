# ADR 0147: The event log is saved whole, what can be read of a damaged one goes back into it, and a clip is moved once

- **Status:** accepted (the developer, 2026-12-28; BACKLOG 290). All three the developer ruled on 2026-12-26, and the words on Home and on the set-aside log's screen on 2026-12-24. It
  changes ADR 0078's decision 1 and ADR 0037's order for clips, and adds to ADR 0090's decision 3
- **Date:** 2026-12-28

## Context

One entry that can't be read made Malinois set the whole event log aside and begin a new one. The entries had a screen of their own from then on (ADR 0078). But those that waited for
iCloud never went there, and the check of every later evidence ZIP ended in problems that named each of them. A power cut in the seconds after a save can perhaps leave such a
log, since iOS puts a file on the storage in its own time; nobody has seen it happen.

A clip was moved twice on its way to the Event Log's folder. A stop of Malinois between the two moves left it where no start looked for it.

## Decision

1. **Each save of the event log is whole** (`WholeFile`, ADR 0139): written beside its place, pushed through to the storage, moved there, its folder pushed through, and then the file itself once more, in its place and
   by the handle that wrote it. So are the two small files that have to be there before it, what a full log gave up and the reports owed for that. **Some things may go only once a power cut can't bring the log before it back:** a
   journal line, a clip's note, the note that entries may be missing (ADR 0140), a set-aside log's release, and a photo or clip that the log no longer names. They go by the answer to that last push, and nobody opens the log again
   for them, which a locked iPhone refuses. Where the push is refused they wait for the next save that gets it. A folder that can't be pushed through makes no failed save, and holds nothing back.
2. **A file that can't be read is read once more** before it is called damaged. If that fails too, iOS is asked again whether the iPhone is locked; locked means wait.
3. **A damaged log is still set aside whole. Then every entry of it that can be read goes into the new log** in the same start: each once, in the file's order, through the same steps
   as at an ordinary start, and saved once the journal and the clips' notes have been looked at. So what waited for iCloud still goes, and the start finds the last session's
   "disarmed". A log that is whole never comes there. Nor does one that an earlier version set aside: the iPhone has signed that its entries left the log.
4. **Damage costs its own entry.** The reader goes on at the next entry's beginning, whatever the damage has taken. How far it looks for one entry's end is limited, so that a file made for
   it can't hold a start up. Only a bracket with nothing behind it ends the list: a damaged comma, or a list inside an entry that this version doesn't know, costs no other entry.
5. **If another file that the start reads is still sealed, the reading waits,** and the damaged log stays in its place until the unlock (ADR 0091 keeps in memory only what was made meanwhile).
6. **How many parts couldn't be read is said once a save has the entries and is pushed through,** by a setting with the file's name, which goes when that log is deleted. Until then Home and the log's screen
   say what they said before, and that log can't be deleted: it is the only file that has them.
7. **A clip stays where it was recorded** until it is whole, protected, pushed through and noted, and then goes to its folder in one move. A photo is written to a staging file first, as
   before. A clip that a start finds shorter than its note says is taken as it is, and its event says that the recording is partial.

## Consequences

- An evidence ZIP made later names the damaged entry alone, and only if the iPhone had signed it.
- An entry that is back is an entry of the Event Log like any other: its photos and clips stay when the set-aside log is deleted, count towards the 2 GB from then on, and can go by that limit. Share of that log leaves them out (ADR 0087).
- Every save waits for the storage: writing a full log, 5 MB, took 63 ms at most on an iPhone Air (iOS 27.3.1, 2026-12-28).
- A stop between the set-aside and the save leaves what an earlier version left: the set-aside log, and nothing put back later.
- The moment between the end of a recording and its first note stays as it was: a stop there leaves the event without its clip.
- Not taken: reading every log entry by entry at each start, which would put a new way of reading in front of every healthy log; and finishing a clip's second move at the next start,
  which repairs a state that need not arise.
- Tests: `Item290WholeLogTests`, `Item290DamagedLogTests`, `Item290TakenBackTests`, `Item290StoredEntryTests`, `Item290OneMoveTests`, `Item290PowerCutTests`, `Item90SignerTests`.
