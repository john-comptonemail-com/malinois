# ADR 0125: Until the Event Log is opened, Home says what it has of the time before, and says it calmly only where nothing speaks against it

- **Status:** accepted (the developer, 2026-12-22 and 2026-12-23; BACKLOG 290 and 245)
- **Date:** 2026-12-23

## Context

Whoever came back and disarmed saw on Home when the last armed session was, and a number of new events. The number is never nought after a
disarm, since the hold leaves an event of its own, so it did not tell a quiet night from one in which the phone was handled. A cancelled
countdown, a time without monitoring or a tripwire that was out showed nowhere before the log was opened. And since 1.17 an arm that left the
screen before it was armed stays disarmed, which somebody has to say.

The first draft had up to four lines and did not count the owner's own disarm as new. The developer kept the count, since that event shows who
had the PIN, and gave the calm line its form: the real number of seconds before the disarm, up to 30, and past them the event's time.

## Decision

1. **The lines are read from the event log, and stand until it has been opened,** also after Malinois was closed. Home then
   shows when the last armed session was, as before, a time with its day when that isn't today. Where the disarm is dated before the arm, it
   leaves that line out.
2. **"No events recorded until 14 seconds before the disarm." stands alone or not at all.** The last armed session must be whole in the log,
   with no event more than 30 seconds before its disarm, and nothing that nobody has read may speak against it: no earlier event, no entry
   that is not quiet, no other disarm, no arm since that came to nothing. Where that cannot be told, no such line is shown; where entries are known to be
   missing, Home asks for the log to be read. **Amended 2026-12-24** (1.17's full review; the developer's ruling): the 30 seconds are for a pick-up, the
   hold and the PIN. With a wrong PIN on the armed screen, a signal loss or a noise that persists among the events in them, none of those events
   counts as the disarm's own: Home says when the first of them all came, and asks for the log to be read. A flood is no such event, since the
   owner's own handling can be one. **Amended 2026-12-27** (1.18; the developer, 2026-12-24, 2026-12-26 and 2026-12-28): a noise that persists is one whether or not a
   tripwire joined it, Sound's own trip too, which gives the event its name. And from the second disarm that nobody has read on, Home says how often the phone was disarmed since the log was last opened, before
   the first event's time, or where that alone is why it asks for the log: whoever disarmed once knows then that somebody else has the PIN. Not beside an
   interruption, not where the log may lack a disarm, and not where it isn't known what was read: an unread disarm from before the log was last opened shows that the
   list of what was read was lost, and a number would make its owner suspect somebody who isn't there.
3. **Every kind of status entry has its place in one list:** quiet, never asked, or the line it calls for. What anybody can cause without the
   PIN, as a wrong PIN on Home, is not quiet either. **Amended 2026-12-29** (1.18): nor is a wrong PIN at a set-aside log's Delete, since the Event Log
   may also open with a face or finger. A kind without a place is not quiet. Since 1.18 none of
   this version's can lack one: it would not build (ADR 0132). A test goes through every kind. **Amended 2026-12-27** (1.18; the developer, 2026-12-24, 2026-12-27 and 2026-12-28): what an
   entry says beyond its kind can change its place. An arm at which Sound got no readings asks for the log to be read; so does one at which Vision had no
   camera, but only where Malinois armed by itself: at the owner's own arm the arming list has said so, and a line that comes every morning is soon not
   read any more. The same holds for Sound without the microphone's permission, and for Device motion where iOS doesn't allow motion data. So does a volume that went below half while armed, and a low one that can't be compared
   with the arm's (ADR 0115).
4. **An entry that is not quiet counts as long as nobody has read it,** not only one of the last armed session: an earlier night, or the time
   between two, is told as well.
5. **Nobody without the PIN takes a line away or moves its time.** **Amended 2026-12-29** (1.18; the developer, 2026-12-29): beside the first event's time
   stands that of the last, where it came more than a minute later and did not come with the last disarm either: "First event at Mon 11:02 PM, last at 3:12 AM." The first can be
   the owner's own hand, just after the arm or at an earlier disarm, and the sentence would then be the same with a later event and without one. A later event can move
   the second time, never the first. **Amended 2026-12-29** (1.18): the weekday stands for the five days before today. From six days before on each time on Home has its date,
   "Dec 15, 7:00 AM", so that no weekday stands for two days and the last can't read as before the first. Where the log lacks entries, nobody can say which event was the first or the last: Home then names both
   times, "Events at Mon 11:02 PM and 3:12 AM.", and calls neither so. ARM, Cancel, a lock and a close need no PIN, so of the cancelled
   countdowns, and of the arms that left the screen, the first that nobody has read is told, not the last, until the phone has been armed
   again. After that Home asks for the log to be read. Many in a row share one entry (ADR 0115); once that has been read, the next one has an
   entry again. A departure during an automatic re-arm's countdown is not told as an arm that stayed disarmed, since the re-arm goes on by itself.
   **Amended 2026-12-26** (1.18): an arm that ended by itself, because nobody touched the "Before you arm" screen, is told as a cancelled
   countdown is, and of the two together the first that nobody has read. Where new entries were never saved, no earlier armed session is
   named as the last one, and no line says that nothing was monitored since a time before them.
6. **No line names a tripwire, a photo or a wrong PIN,** since anybody can read Home.
7. **ARM stays whole on the screen without scrolling, whatever the lines say:** its button is smaller where they leave it less room, down to 150
   points, and stands above them where even that is not enough, as at the largest text sizes. It goes by what fits. Without lines Home is laid
   out as before. **Amended 2026-12-29** (1.18; the developer, 2026-12-29): no notice takes the lines' place. Home's notices stand under ARM, and
   while what stands there ends below the screen's edge, a line over Home's two buttons says "More below"; a tap leads to the end. That line was
   the developer's idea, who wanted to be sure that the text gets seen. It takes its room from ARM, with lines or without, which is then at least 106 points high, never
   from the lines.

## Consequences

- An owner sees before opening anything whether the phone was handled, and since when nothing watched it.
- It speaks of the log, not of who had the phone. Somebody with the PIN can open the log, and the lines are gone; or disarm and arm again, and
  the calm line is about the later armed session, whose start stands above it.
- An owner who mistypes the PIN once and then disarms is asked to read the log too (since the amendment of decision 2).
- Home asks for the log to be read more often than something happened: after a phone that ran out of iCloud's reach, or a Face ID unlock
  switched off in Settings, whose entry is the same as when it goes off by itself.
- A full log is the limit of decision 5: what drops out of it is told no more, and a later entry is told in its place, no longer as the
  first. Home then asks for the log to be read, and calls no night a quiet one.
- Orange lines can stand together: a cancelled countdown and an arm that left the screen, each with its own time.
- Not chosen: a fixed 30 seconds in the calm line; "nobody came", which the log cannot say; the last cancelled countdown's time instead of the
  first's.
- Tests: `Item290HomeAfterDisarmTests`, `Item290HomeLinesTests`.
