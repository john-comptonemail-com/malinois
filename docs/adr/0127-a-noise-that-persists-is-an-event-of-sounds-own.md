# ADR 0127: A noise that persists is an event of Sound's own

- **Status:** accepted (the developer, 2026-12-23 and 2026-12-24; BACKLOG 290)
- **Date:** 2026-12-24

## Context

The Sound tripwire trips on a sound that is louder than the room by its margin, and follows the room as it slowly changes, up to a limit, so that heating or an evening's traffic do not
trip it. A room that grows much louder that way left nothing in the log, though Sound hears less in it: only what is louder still. The developer objected to
leaving it at that and proposed recording at intervals for as long as the room is louder, and objected to setting the limit from the rooms of one home.

And in a loud noise, where Sound trips several times a second and the trips are joined into one record, each of them made every other tripwire start afresh.

## Decision

1. **A noise that persists is an event,** "Sound, a noise that persists" (the developer's words), with a photo or clip and an alert, as a trip's. It is due once the level that
   Sound follows has stood 10 dB or more over the calibrated room for half of the last minute, whatever the sensitivity.
2. **10 dB** is the lowest whole number above every ordinary step that was found measured in published work: of 13, ventilation in rooms and flats, the largest is 9.3.
3. **It is over** after a minute in which Sound did not trip and the room was within 6 dB of its calibrated level. While it lasts it has another event every two hours, if the room is still louder at that moment; once it is
   over, the next comes no sooner than half an hour after the last, so that a fan that goes on and off does not alert each time.
4. **Never a siren,** in Siren mode either, nor a lost network's alarm: a fan or an air conditioner would sound them at night. Its message shows in Alert, and waits while somebody types on the PIN pad, as a trip's does. In Siren mode
   none shows, since with a message
   up the next trip's siren would not start.
5. **It is no trip:** no flood counts it. While a trip's photo or clip is being taken it waits, and what joins its own photo or clip is a trip like any other, with that trip's answer; if Sound itself trips then, the record says "Sound".
   That it began as a noise is kept on it all the same (1.18), for Home alone (ADR 0125).
   It is no record of Sound's own, is never marked as the owner's, takes no photo that a trip is owed, and gives a lost network no second check.
6. **The calibrated room is the one that was measured,** not the ceiling that Sound's bar has. A phone armed in a loud room hears no noise in the room itself.
7. **A trip of Sound that joins a flood starts Sound afresh and no other tripwire.** One of another tripwire that joins starts them all, as before. A noise's event starts Sound alone afresh too, unless something joined it.
8. The rule is a value of its own, `PersistentNoise`, which is told each reading. The record has one more optional field, `persistentNoise`, which iCloud's copy carries, and which is signed only where it is set,
   so that no other record changes.

## Consequences

- A machine that is loud near the phone makes an event where there was none: at most one in half an hour, at night too. Sound is off by default.
- A noise that grows less than that still leaves no event, and Sound is less sensitive during it. SECURITY.md says so, and to turn Vision on where somebody near the phone matters. With Vision off, the arming screen says it too where Vision could watch.
- In a room that is already loud as the phone is armed there is no such event: Sound follows a room up to a fixed level only, which is then less than 10 dB away.
- Another device that still has an older version shows the event as "Sound".
- **Not taken:** a higher mark, since none of the measured steps lies between; and a siren for a noise.
