# ADR 0122: The armed session is one value, and changes by moves that are admitted whole or refused

- **Status:** accepted (the developer, 2026-12-21, 2026-12-23 and 2026-12-24; BACKLOG 290); supersedes ADR 0089's decisions 1 and 4
- **Amended 2026-12-27 by ADR 0129** (1.18): Pro's answer is no part of an attempt, nor of Test Sensors, any more. Which tripwires and
  which camera are in use goes by an armed session being under way, or Test Sensors being open.
- **Decision 11 changed by ADR 0139** (1.18, BACKLOG 290): beside the settings a small file says that a session is live, a start takes nothing away before it has
  written what takes its place, and a session that the log calls disarmed is over. No re-arm follows a loss of the settings (ADR 0141).
- **Date:** 2026-12-23

## Context

What an armed session is, which part of it Malinois is in, and what it was armed with stood in some twenty fields of the engine and of two
of its parts. An arm set them and a disarm cleared them, one by one, at six different moments. ADR 0089 gave one of the questions, whether
the sensors run, one answer, read from two of the fields. The others could still be combined in ways that mean nothing (live without a
start, an answer under way while disarmed), and each place that changed them had to know which others to change with them. A step could also
begin before a later check refused it.

## Decision

1. **One value, `ArmedSession`:** disarmed; arming (the first screen, the countdown, calibrating); or live (the "Calibrated" card, watching,
   answering). An attempt holds what it was begun with until it ends: a number of its own, who began it, Pro as it answered then, the
   display's brightness, and whether the Guided Access requirement was lifted for it. A live session always has its ID and its start. A mix
   that means nothing cannot be written down.
2. **Ten moves lead from one stage to another, and nothing else does:** begin, start the countdown, start calibrating, go live, go
   covert, answer, return to watching, end; and before go-live, leave the screen and come back to it (12). Each is admitted whole, with what its caller needs, or refused with a reason, and a refused move changes nothing. It is
   asked before its first step that cannot be undone, and what it is asked with is its own: this countdown's deadline, this calibration, the
   number of the session a trip was answered in. A refusal is expected, as at a second tap, so it is quiet.
3. **The end is never refused,** and is asked for as before: with the PIN, or by the cancel that acts before going live only and never on an
   automatic re-arm. As it begins, the attempt's number counts no more and no other move is admitted, so work still under way finds that its
   session is over. The ID, the start, the brightness and the Pro answer stay to be read to its last step, so that whatever the disarm writes
   goes where the session's other entries went. **It is one function in one order:** what is the owner's is marked, everything that runs
   stops, "disarmed" is written, the saved marks go, and only then is the phone disarmed for whoever asks.
4. **The last completed watch stands beside it.** Only a live session's end replaces it, so Home's "Last armed" outlives a cancelled attempt.
5. **What a session has counted is a second value, `SessionTally`,** made afresh by each arm. No screen, sensor or iCloud type is in either.
6. **The older names stay, to be read:** `state`, `sessionPhase`, `armedSince` and the rest are views of the value. ADR 0089's phase is read
   from it and is no longer worked out from two fields; its three questions, and its rule that a place takes the question it means, stand.
7. **The screens are told when the value changes,** by the value's own observer, so that no change can leave them behind: once for each move
   or lift, and not for one that was refused.
8. **Test Sensors has its own Pro answer and its own verdict on the two cameras,** for one visit. It borrowed the armed session's fields.
9. **The ID is still kept twice more, on purpose:** as the name that the log and the camera's queue read (ADR 0095), and as the session the
   heartbeats run for. A Debug build compares the name with the value after each move, and the heartbeats' session at the two moves that
   give and take it, going live and the end.
10. **An answer has one start,** for a trip, for the trip that makes a flood and for a wrong PIN. Each keeps what is its own: when it began, and
    how it is photographed.
11. **What a stop leaves for the next start has one file, `SavedSession`:** ten settings under the names 1.16 saves them by, since 1.17
    the stops whose records wait for the event log's reading, and since 1.18 the times off the screen (ADR 0134). A departure is marked as recorded only once its record is on the storage. Each step of an arm, a departure, a disarm and a start has a function there; no
    copy of them all is written back, since Malinois can be stopped between any two writes. What a start does with what it finds is one table,
    decided before anything is written. A static rule holds that no other file names these settings.
12. **It goes live on the screen alone** (the developer, 2026-12-22 and 2026-12-23). Off the screen iOS stops Malinois within seconds, and a phone whose countdown
    ran out there counted as armed with nothing watching. Now it waits: neither the countdown's end nor a calibration is admitted while
    Malinois is away, and a calibration under way is over. On the return a countdown with time left goes on. How long Malinois was
    away is measured on a clock that no setting moves, and one time away is one departure, however often iOS says it. **Amended 2026-12-28** (1.18; the developer, 2026-12-26 and 2026-12-28): the countdown's end is itself a moment on that clock, on the screen too, so it takes as long as it says,
    whichever way the iPhone's is set, and no return moves it. After that, **an arm the owner
    started stays disarmed** (the developer, 2026-12-23): they have the phone in their hand and want to see what happened, and no screen after
    the countdown has a Cancel. A quiet entry says so at the return, for the first five departures of a run as the departures' own records.
    **An automatic re-arm goes on,** as only the PIN ends one: calibration begins anew, for its whole time on a clock that
    no setting moves, and the arming screens say since when nothing was monitored. The countdown says beforehand not to lock the phone, and a
    start after a close while it waited says that arming did not complete, beside the departure's own record. Only iOS's background counts, not
    Control Centre or a banner. Not taken: to go live as before with the time away recorded; to calibrate at once at every return, as first
    built, which arms the phone in its owner's hand; and to run the arming delay once more. What it gives up is a picture of somebody else
    who opens Malinois meanwhile, who had the phone unlocked and unmonitored already.
13. **Nothing late acts for something that is over** (approved by the developer, 2026-12-21; built 2026-12-24). A timer that had run out, and a photo about to be taken, acted a
    moment after they were due, and what they were for could be over by then, or have been given more time. (a) A trip or a wrong PIN is on record in the
    step that takes it in, with its place on the PIN pad's list and its first send, and so is a flood's warning. A right PIN straight after it
    finds the record, and marks it. What was taken in is always finished. (b) Just before the camera a photo asks whether its armed session is still
    the live one: a trip's, a flood's timed one, a lost network's. If not, none is taken. (c) A timer does its work in the step in which it runs out, so
    stopping it, or setting it anew, is the whole check. (d) The siren's start, which waits for the microphone, and the note that a lost network's photo
    was saved ask whether their own alarm is still up, by its number. **Not taken:** a numbered ticket for each piece of late work, in one shared list. It is
    more to keep than the four together, and refusing late work by it would have lost a wrong PIN typed just before the right one. **Left as it is:** two
    taps on ARM while iOS asks for the camera, with a Cancel between the two answers, can bring the arming screen up once more.

## Consequences

- From decisions 1 to 10, nothing a person can notice, with one exception nobody meets while Pro is free for everyone: when Pro ends during a visit of Test Sensors,
  its Pro answer counts for its own rows and camera alone. It no longer counts for what goes to iCloud meanwhile, for setting up the alerts
  to the owner's other devices again, or for the log's quiet entry on records removed before they were uploaded.
- Whoever changes or checks the code reads in one place what an arm sets, what a disarm ends, and when a step may happen.
- A later trip of a flood is not a move: the phone never leaves "watching". What it shares with the end of an answer (the sensors ready for
  the next trip, a lost network looked at again, a photo still owed) is one function that both call.
- Tests ask every move from every stage, with where it leads or why it is refused, and that a refused one leaves no timer, saved mark, record
  or change of the screen behind.
- Outside the value, as before: the saved settings a restart reads (decision 11), the alert and the siren, the PIN pad, the network, the charger, Guided
  Access, and whether a sensor works. They are facts of their own.
- **Not taken:** a separate object with its own announcements, which every screen would have to watch as well; a refusal that stops a Debug
  build, since a second tap is no fault; and announcing at the end of each move by hand, which one forgotten call would turn into a screen
  that shows the wrong state.
