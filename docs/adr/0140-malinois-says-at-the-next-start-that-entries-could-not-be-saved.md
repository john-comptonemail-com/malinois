# ADR 0140: Malinois says at the next start that entries could not be saved

- **Status:** accepted (the developer, 2026-12-26 and 2026-12-27; BACKLOG 290). It changes ADR 0018's decision 4 and adds to ADR 0005, ADR 0100's decision 6 and ADR
  0125
- **Amended** 2026-12-27, after the look at the branch that built it: decision 3 and two of the consequences. Approved (the developer, 2026-12-28)
- **Amended** 2026-12-28, after a third look: two of the consequences ("While the iPhone stays full …", "After a power cut …"). Approved (the developer, 2026-12-28)
- **Date:** 2026-12-27

## Context

On an iPhone with no room at all, a new record can be in memory alone. While Malinois runs, Home says that new events aren't being saved. Once it is
closed, they are gone, and nothing at the next start said that the log lacked anything. Home could even call an earlier night, still unread, a quiet one.

## Decision

1. **The number of a record that could not be saved is noted in the settings at once,** up to fifty, and of more that there were. The note goes when the
   event log has been saved with them, or their lines have been written. A record without a line has the saved log alone, so that is pushed through to the
   storage first: until then a power cut could bring the old log back, without the record and without a word.
2. **The armed session's file (ADR 0139) says it by its name, which needs no room for its content** and holds after a restart too. At the first
   record that can't be saved while the session is live: "live, and entries are missing". At a disarm with such records left it is not deleted, but
   renamed: "that session was disarmed, and entries are missing", and a start never reads that one as a live session. Once everything is saved after
   all, a live file has its first name again, and a renamed one goes. An arm that follows a stop on a full iPhone takes the word over: from the
   earlier session's file to its own, and the earlier one is not called disarmed.
3. **The next start reads the log, writes the stops that waited, and then compares.** Where a number is not in the log, or where a session's file
   says so by its name, it writes one entry, "Some earlier events couldn't be saved and may be missing from the log", and Home says it until the Event
   Log has been opened. The file's name is enough, whatever the note has: a restart can bring an older note back, and not an older name. The entry has
   its number noted before it is written, and where a file says it that number is the session's own, so a close brings no second one; without a file, a
   power cut just after can. An entry that somebody has read and that was never saved is not used again: the next start has a new one, so that what was
   lost meanwhile doesn't count as read. Note and file go once the entry, or its line, is on the storage. Where the log has every number and no file says
   otherwise, the note goes without a word. Of a session that was disarmed the entry has the name, and stands for its "disarmed", which may be among what is missing. What is
   lost after the entry has a new one.
4. **Lines that could not be written are tried again:** with the next record, at the five-minute check and at each return to the screen, the oldest first
   and as each record is by then, until one fails.
5. **Where no note says what was read, nothing counts as read.** The first such note may be what a full iPhone could not save. Until 1.18 everything
   counted as read then.
6. **What was read is saved again where that failed,** at the five-minute check and at each return.
7. Home's warning that recent events may not survive a crash goes once the log has been saved again after a save that failed.

## Consequences

- On an iPhone that was full before the arm, a restart can take the word along. Make room before you arm.
- The entry says that something is missing, not what. It alerts nobody.
- Closed in the moment between the saving of the log and the end of the file, Malinois says that entries may be missing though none is.
- While the iPhone stays full, each start says it anew once the last word was read. The same can happen once there is room again, if the file can't be
  deleted.
- After a power cut, Malinois can take an entry about missing entries that you have already read for the one about a later loss. Then it says nothing new about
  the later loss; and after a second power cut a session can come back as stopped, though it was disarmed.
- A copy that comes back from iCloud ends no doubt: only this iPhone's own records are compared, as Home leaves copies out.
- What is added later to a saved record (a second tripwire, a count) can be lost without this word.
- On an iPhone that was full before the arm, a restart can also bring a stop and a re-arm after the owner's own disarm.
- Somebody who updates straight from 1.3 sees the old events as new, once.
- Not chosen: deleting Malinois's own old photos to make room, which would destroy evidence to save evidence.
- Tests: `Item290UnsavedEntriesTests`, `Item290UnsavedNoteTests`, `Item290LogAtAStartTests`, `Item290ArmedStopsTests`, `Item81NewSinceLastLookTests`.

**Added 2026-12-29:** Make room before you arm. The limits above for an iPhone that was full before the arm also hold for one that fills up while it
is armed: with no space left, it refuses to rename a file too, as an iPhone Air did 43 of 44 times. After your disarm, and once Malinois was closed,
the next start then says that some events may be missing, but not of which armed session, and the log shows a session with no end. If the iPhone is
restarted by force right after the disarm, Malinois can also report a stop and arm itself again.
