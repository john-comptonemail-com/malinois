# ADR 0148: Short stops of Sound or Vision are added up, and told once in an armed session

- **Status:** accepted (the developer: that short stops are told, and the words of the two entries, 2026-12-24; this record, 2026-12-28)
- **Date:** 2026-12-27

## Context

A tripwire that stops for 30 seconds leaves an entry (ADR 0112, decision 4). A shorter stop leaves none, so that a moment's interruption doesn't fill the log. But
several short ones left none either, however many there were, and Home could call such a night a quiet one.

## Decision

1. **Stops of less than 30 seconds are added up, Sound's and Vision's apart.** From the second on, once they come to 30 seconds in all, an entry says so: "Sound tripwire
   unavailable more than once while armed, for 30 s or more in all", and the same for Vision. Home then says that monitoring was interrupted.
2. **Once in an armed session for each,** so that nobody fills the log with them. A stop of 30 seconds or more has entries of its own and is not added, and the limit of three
   such stops doesn't end the counting of the short ones.
3. **What Malinois does itself is not counted:** the moment in which the camera starts again after a photo or a clip, and the one in which the microphone does, after those or the siren.
   Malinois can't always tell the microphone's from another, so a very short silence of the microphone doesn't count. A doubt every morning, for nothing, would be as bad as silence.
   Pictures that stop while the camera runs, for no reason that Malinois knows, do count (added after the outside look, 2026-12-28): from more than five seconds on, from which on
   Vision takes a new picture to compare with and has compared nothing. A camera that only gives fewer pictures, as it may in a dark room, is not told: Vision is given
   enough of them to go on comparing (1.18). What iOS or the change to battery began counts until the next picture, with the camera's start after it: Vision sees nothing until
   then either. A stop is one from the last picture to the next, whatever iOS, the charger or Malinois's own request does in between; such a request
   takes one out of the count only where it comes within five seconds of the last picture. One that begins with Malinois's own start or photo stays out, whatever comes in it.
4. **A stop that something else cuts short is dropped:** Sound's by a clip with sound, by the siren or by time off the screen, Vision's by a photo or clip or by time off
   the screen. Malinois can't tell how long it would have gone on, and time off the screen has entries of its own.
5. **How short "very short" is, and that a stop cut short is dropped, are a guess.** No iPhone has been measured. One quiet night with Sound and Vision on has to bear them out: if a
   healthy iPhone then has either entry, this doesn't ship as it is.

## Consequences

- The entry alerts nobody, as an outage's doesn't: a call takes the microphone too.
- What stays under 30 seconds in all leaves no entry, nor does a stop that still goes on at the disarm.
- The length of each stop, of one that is dropped too, goes to the iPhone's system log, which stays on the iPhone, so that a quiet night on a phone can show whether a healthy one has any.
- Not taken: today's entry for them, whose words, that the microphone could not be restarted, would be untrue; and a limit for a single stop that is shorter than 30 seconds.
- Tests: `Item290ShortGapsTests`, `Item265TripwireOutageTests`, `Item290VisionPicturesTests`, `Item290PicturesOrderTests`.
