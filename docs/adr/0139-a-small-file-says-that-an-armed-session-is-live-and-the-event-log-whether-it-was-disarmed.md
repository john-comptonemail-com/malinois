# ADR 0139: A small file says that an armed session is live, and the event log says whether it was disarmed

- **Status:** accepted (the developer, 2026-12-23, 2026-12-26 and 2026-12-27; BACKLOG 290). It changes ADR 0095's decision 4 and ADR 0122's decision 11
- **Amended** 2026-12-27 and 2026-12-28, after two looks at this branch: decision 3 and four of the consequences. Approved (the developer, 2026-12-28)
- **Amended** 2026-12-28, after a third look: two sentences of decision 3 ("If Malinois came back …") and two of the consequences. Approved (the developer, 2026-12-28)
- **Date:** 2026-12-27
- **Summary:** a start knows of a stopped session, and that a disarmed one is over, whatever a power cut took back of the settings

## Context

What an armed session leaves for the next start lay in the settings alone, and iOS puts a setting on the storage some time after it was set. The
event log's entries are there at once. So a power cut in the first moments after arming could leave the entry "Monitoring armed" and nothing that
told the next start of it: no entry of the stop, no alert, no automatic re-arm. One just after a disarm could bring the settings back, and
Malinois reported a stop and armed itself again, though the right PIN had ended the session.

## Decision

1. **One small file says that a session is live:** its ID, the display's brightness, when the iPhone had started up and when that was read, and
   which iPhone wrote it. It is written whole beside its place, pushed through to the storage, moved there, and its folder pushed through too,
   just before "Monitoring armed" is written (`WholeFile`, `LiveSessionFile`). The disarm deletes it last, or renames it (ADR 0140). The settings stay as they were, so where the
   file can't be written the phone is armed all the same, and a close is told as before.
2. **A start looks at both places, the file first.** Name, brightness and start-up time of a session always come from the same place.
3. **It asks the event log about the session of each.** Has this iPhone's log the session's "disarmed"? Then it is over: no stop, no re-arm, and the
   brightness is given back. It is over too where the log has its stop or its departure, and the newest of the sessions that began after that was disarmed.
   If Malinois came back after it had left the screen, leaving it was not the session's end. And of the later sessions, only the newest says whether an
   earlier one is over.
   Which ones began later is read from their "armed": it stands above the earlier session's last entry, and is dated neither before that entry nor before
   the earlier "armed". Where one of these is missing, or place and time disagree, the session is not over: a line that a full iPhone took late can stand above what
   came after it.
   Has the log the entry of the session's stop? Then none is written a second time; the re-arm is still owed, unless the file was only left over. A copy
   from iCloud answers none of this. A re-arm that the settings have as owed or under way names no session to ask about, so it stays owed.
4. **Nothing is taken away before what takes its place is written:** the stop's entry, then the note that a re-arm is owed, then the marks, and the
   file last, once the entry is on the storage. Where no stop entry is written, the file goes before the marks. A second stop anywhere in between finds what the first one found.
5. **The start waits** until the event log, the file and the settings can be read, or are known to be damaged, and until then nothing arms, cancels or
   clears: not the ARM tap, the PIN, the automatic re-arm or the return to the screen. The ARM tap makes the start look first.
6. **What can't be deleted counts no more:** one setting names the session whose file is left over. A stop that a full iPhone can't save waits in the
   settings, as one did that was found before the log could be read, and its file stays until it is saved.
7. **A file that is damaged, or a folder or link in its place, is no missing file.** The settings answer; where they know of no session, the start tells one
   stop with no known cause, and a re-arm is owed.
8. **Going live takes an earlier session's name out of the settings before it sets its own mark,** so that the log is never asked about the wrong one.
9. The file's folder is kept out of backups, which iOS does on request and doesn't promise. So a start-up time that another iPhone wrote counts as
   not known.

## Consequences

- A stop of Malinois just after "Monitoring disarmed" re-arms no more. ADR 0095 had accepted that as "once more than asked".
- A restart while Malinois is off the screen is told, also where the start that finds it is stopped too: a limit that 1.17 stated.
- Where the PIN ended the automatic re-arm's countdown, or the session that came of it, a power cut within seconds can bring that countdown back, and with it
  the entry of a stop that never was. The settings of that moment name no session. So do those of the instant in which any session goes live, one armed by
  hand included: where they come back after its disarm, the same happens. And "cancelled", which a cancel without the PIN leaves too, can't answer either.
  The PIN ends it again. On an iPhone too full to store its settings, each restart may bring it back.
- If Malinois is closed at the very moment in which your PIN ends the countdown of an automatic re-arm, that countdown can begin again when Malinois is next
  opened. Your PIN ends it again.
- If a re-arm is still owed from an earlier stop, a damaged file (decision 7) brings no entry of its own, only that re-arm. Otherwise one stop could be told
  twice.
- Where iOS says that it could not push the file's folder through, the phone is armed all the same.
- After two power cuts, each just after Malinois had written something, the re-arm can be lost, and the log can say that arming did not complete, below the
  stop that it tells.
- After a power cut a stop can be dated from an earlier time off the screen.
- On a full iPhone a stop can wait to be saved while the automatic re-arm goes live with a file of its own. If the power then goes and the settings come
  back as of before that start, the newer session's stop is told, and the older one's is not: its file has given way to the newer one's.
- A power cut in the first moments of the countdown may still leave no word of it. Nothing was being watched yet, and Home shows DISARMED.
- Not chosen: all settings in the file. A step before the start had read would have erased what an earlier run left, and a backup restored on the
  same iPhone would no longer report a stop. Nor the event log alone: after a disarm that a full iPhone could not save, the phone would arm itself again.
- That the storage obeys a push through can't be shown by a test, only that Malinois asks for each, and in which order.
- Tests: `Item290PowerCutTests`, `Item290LiveSessionFileTests`, `Item290WholeFileTests`, `Item290ArmedStopsTests`, `Item290SavedSessionTests`.
