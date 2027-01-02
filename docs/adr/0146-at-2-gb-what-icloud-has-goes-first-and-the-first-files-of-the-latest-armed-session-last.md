# ADR 0146: At 2 GB what iCloud has goes first, and the first files of the latest armed session last

- **Status:** accepted (the developer, 2026-12-28; BACKLOG 290). The order the developer ruled on 2026-12-24 and 2026-12-25, and the words on the event's screen on 2026-12-24. It takes the
  place of the first consequence of ADR 0117, on which ADR 0114 and decision 5 of ADR 0035 rest
- **Date:** 2026-12-28

## Context

The photos and clips that the Event Log names may take 2 GB on the iPhone. Past that some are removed; their events stay, with the small picture. The files of a long
handling went first, those of the same night too, whether iCloud had them or not; then the files that iCloud has; then the others. So the only picture of whoever handled the
iPhone could go before older ones of which iCloud had a copy.

Of a capture with two cameras iCloud was asked about both files as one. Where it had one of them, the event said nothing of the other's loss.

## Decision

1. **Three steps, the oldest first in each:** the files that iCloud has; those that are only on this iPhone; and last the first files of the latest armed session, whether iCloud
   has them or not. A long handling has no step of its own any more. "iCloud has it" is what it was: the event shows as synced, and is not one whose files stay on this iPhone.
   Amended 2026-12-29 (1.18, BACKLOG 290): another device's clip that was downloaded here, and of which iCloud is known to have no copy any more, counts as one that is
   only on this iPhone.
2. **The first files** are those of the incidents that a full log spares as well (ADR 0114), up to a limit of their own. The latest armed session is the one that the newest "Monitoring armed" or "disarmed" names, since
   a long session's beginning can have left a full log. They are spared until the next arming and not only until the
   disarm: a disarm ends a running clip, which is saved after it, and would take the night's first files in the moment before the owner looks.
3. **Neither counted nor taken** are the files of an event whose upload is running, and those of an event of which a set-aside log names a file: such a file is never deleted while
   that log is kept (ADR 0048), and since ADR 0147 both logs can name it. Where a set-aside log can't be read, nothing is taken. **On a locked iPhone it can't be, so while one is
   kept the limit takes nothing for the whole time of a lock:** photos and clips can grow past 2 GB until the unlock. A download has the room that the limit sees. Once
   a set-aside log is deleted, the limit looks at once. Vision's still is counted and never taken, as before (ADR 0117).
4. **iCloud is asked about each camera's file,** also where one of the two is here again, or iCloud's copies are found gone after that. The one that it doesn't have, and that is not here again, is noted on the event for good (`camerasLost`). The event's screen names the
   camera, and the badge reads "Record synced". Until iCloud has answered, the screen says that it isn't known. The note stays on this iPhone: another device goes by the list of
   files in the record.
5. **Only the files' sizes are measured beside the app's main work.** The decision follows in one step, from the log, the uploads and the latest armed session as they are then. A new event's file that came meanwhile has no size yet, isn't
   taken, and has asked for another look. The second file of an event that was measured can go with the first, and is then marked as lost. So an upload that has just begun holds the limit up, as one that ran before does, and no older photo
   that is nowhere else goes in its place. A still counts only while the log has
   its event.
6. **The limit looks after each file that is saved, once at each start, and at each return to the screen.** Malinois can have been stopped between a file's save and that look; and a set-aside log that a locked iPhone couldn't
   read can be read once the owner is back.

## Consequences

- Older files that are only on this iPhone can go so that the first ones of the latest armed session stay.
- Delete a set-aside log that you no longer need: then the limit holds on a locked iPhone too, and what it takes is freed at once (ADR 0147, decision 1). Not taken: remembering what such a log names from the last time it could be read.
- A download has the room that the limit sees, and measures again if a set-aside log goes meanwhile. In the moment in which that log's file is gone and the list of them not read again, it doesn't see it: an older file that
  counts from then on can go for the download.
- Which files iCloud's own clean-up has deleted Malinois still doesn't learn (ADR 0117's second consequence), so such a file goes as one that iCloud has.
- The event limit is another matter: on a full log a long handling's photos are thinned out before other events go (ADR 0133).
- Not taken: letting a first file go because iCloud has it. On an iPhone full of files that are nowhere else, those of the last armed session would go as soon as they had arrived in
  iCloud, and the iPhone couldn't download them again for want of room. And an order by each file's receipt, which ADR 0117 left for a later release.
- Tests: `Item290MediaLimitTests`, `Item290StorageLimitTests`, `Item290CameraMarkTests`, `Item290LostCameraTests`, `Item290RecordTableTests`.
