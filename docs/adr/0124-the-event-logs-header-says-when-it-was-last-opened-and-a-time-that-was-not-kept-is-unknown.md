# ADR 0124: The Event Log's header says when it was last opened, and a time that was not kept is "Unknown"

- **Status:** accepted (the developer, 2026-12-23; BACKLOG 290). Decision 5 widened by ADR 0133 (1.18): the row speaks for other devices'
  unread entries too
- **Date:** 2026-12-23

## Context

Only the PIN opens the Event Log, or Face ID or Touch ID where the owner turned that on. Somebody else who knew the PIN could read the log
and leave no sign: Home's count went back to nothing, as after the owner's own look (ADR 0018). A log that was full said nowhere that
entries had dropped out before anybody read them.

The developer asked for a header with the number of entries. The first draft told in whole sentences when the log was last opened and what
had come since; the developer had it made a short table, with the total in a column of its own.

## Decision

1. **Above the entries, and scrolling with them, the log says when it was last opened, what came since then, and how many entries it has and
   since when.** The opening is the one before this one. The first visit after the update has the total alone; an empty log has no header. Since 1.18 the header says "entries" where it said "status", since "3 status" did not say what it
   counts. Since 1.18 it also says for how long the log was open, from the opening to the close, or to the moment at which Malinois left the front; a forced restart with the log open in front leaves no length, and a visit of less than a minute is given none.
2. **An opening is noted when the PIN, or the unlock, opens the log, before anything is shown,** also while the log itself cannot be read or
   saved. Its time is kept on this device, beside the seen mark and with its protection.
3. **A time that could not be kept or read, or that a change of the iPhone's clock puts in doubt, shows as "Unknown".** An older time never
   stands in for it: that would hide the opening the line is there to show. A doubt stays, over later openings too, until the iPhone has been
   restarted. That it was restarted is taken only from how long it has been running, which no setting shortens, and Malinois looks at each of its own
   starts; that an opening lies before the iPhone's last start proves nothing, since that start moves with the clock.
4. **"Since then" goes by what nobody had seen, not by dates,** and counts what comes while the log is open. Entries of other devices count;
   history that a restore brings does not. Events and status entries are told apart as the log's limits tell them apart.
   Amended 2026-12-30 (1.18, BACKLOG 290): where a part of the log could not be read as it opened, it says "Unknown" where it would say
   "Nothing"; and "Nothing on this device" where a read of iCloud brought another device's entry that nobody has seen and that had no place
   in a full log. A journal that could not be read in full has its line in the log too, for that visit.
5. **An orange row, "Log full" and "Unread entries dropped out", stands only when the limit on the log's length took entries of this phone's
   own that nobody had read.** A log that is merely full says nothing. The row outlasts a restart and goes once a visit has shown it.
6. **It is the Event Log's alone:** Malinois puts nothing of it on Home, in an alert, in iCloud or in a share.

## Consequences

- An owner who sees a time that was not theirs knows that somebody else can open the log, and can change the PIN.
- A time the owner recognizes is no proof that nobody else opened the log. The line says when, not who, and only the last opening, the
  owner's own among them.
- After the iPhone's clock was corrected, the header can say "Unknown" until the iPhone has been restarted. After a restart it can say so once, where the
  iPhone had not been running for long at the last opening and Malinois was not started soon after.
- **What cannot be told apart on the phone:** somebody who has the PIN and changes the clock can still make the line show a wrong time. Nothing on the phone
  says for certain what the time was. SECURITY.md says so.
- The orange row is shown once, whoever opened the log, and does not say how many entries dropped out, or which.
- Not chosen: a list of every opening, and a row for a log that is full with everything read, which would stand there for good.
- Tests: `Item290LogOpeningsTests`, `Item290LogHeaderTests`.
