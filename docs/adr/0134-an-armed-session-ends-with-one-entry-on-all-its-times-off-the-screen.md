# ADR 0134: An armed session with more than five times off the screen has one entry on all of them

- **Status:** accepted (the developer, 2026-12-21, the words too, and 2026-12-24; BACKLOG 290). It amends ADR 0115's decision 7
- **Date:** 2026-12-27

## Context

While Malinois is off the screen nothing is watched. Each of the first five times in an armed session has a record and an alert, and an entry at the return says how long
it was. The sixth wrote one entry, that later ones are not recorded, and those wrote nothing (ADR 0115), so that many of them could not flood the owner's devices. How
often it was after that, and for how long, stood nowhere.

## Decision

1. **One entry gives the number and the length of all of them, the first five included:** "Malinois left the screen 9 times while armed: 1 h 4 min not watched in all". It
   is written at the disarm, just before "Monitoring disarmed", and names its armed session, so that a ZIP of that session shows it.
2. **Where Malinois was closed or the iPhone restarted, the next start writes it,** just after its entry on that: "Malinois left the screen 9 times before it stopped: at
   least 1 h 4 min not watched in all". At least, since the last time has no end then.
3. **The length is measured on a clock that no setting moves,** and the exact times are added, so that many short ones count.
4. **What the next start needs is saved as one value,** with the session's name, the number and the length: from the sixth departure on, before anything else is
   written of a departure, and at each return. It goes once the entry is written. Malinois can be stopped between any two of these writes: the next start then asks the log
   whether that session has its entry, and writes it if not.
5. **It alerts nobody and is not counted as new,** as the entries on each return. Home says that monitoring was interrupted until the log was read. It has one of the places for unread entries on a full
   log (ADR 0132, decision 6).
6. **The sixth departure's entry says so:** later times "get no entry of their own and are not sent to your other devices".

## Consequences

- An hour off the screen is in the log, however often Malinois had left it before.
- Later departures still alert no other device, one by one or together. Whoever wants to know at once arms under Guided Access, where there are few.
- On an iPhone whose storage is full at the disarm the entry can be lost with "Monitoring disarmed", if Malinois is closed before it can be saved.
- While nothing can be saved, a later session's total can take an earlier one's place, and a power cut just after a departure or a return can take back
  the last number.
- A device with 1.17 can't read the entry in iCloud and says that a record can't be read by its version.
- A session with five departures or fewer has no such entry: each has its own.
- Not chosen: a record and an alert for every departure, which anybody with the phone could repeat without end.
- Tests: `Item290TimeOffScreenTests`, `Item265LapseCapTests`, `Item290NewKindsTests`.
