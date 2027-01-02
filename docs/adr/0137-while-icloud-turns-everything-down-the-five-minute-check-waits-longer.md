# ADR 0137: While iCloud turns everything down, the five-minute check waits longer

- **Status:** accepted (the developer, 2026-12-27; BACKLOG 290; 1.18, row 44). Ruled by the developer in its design, `docs/design/1.18/three-small.md` (2026-12-26). It replaces the last
  sentence of ADR 0100's decision 2 and that decision's cost, "each check is refused again until room is made".
- **Date:** 2026-12-27

## Context

With a full iCloud, the five-minute check sent everything that waited again, each record and each clip, and wrote the whole event log after each refusal. An iPhone that gets
warm can lose its camera, and an empty battery ends the watch.

## Decision

1. **After a run in which iCloud turned down a part of every record that was sent, the check begins its next run after 10 minutes, then 20, 40, and then every 60.** Counted in
   checks. A run that sent nothing, or in which iCloud named a wait of its own, changes nothing here.
2. **The wait ends** with a sign of life that gets through after one that iCloud had turned down, full or for another reason, which also begins a run at once: the other
   devices read this iPhone as "just heard from" then. It ends too with an event or entry sent in full that gets through whole; with any sending of an event
   or entry that had no answer, which needs its next try soon; with iOS's notice about the account, where the verified account isn't confirmed after it; and with each
   arm. An event's record sent alone, such as the right PIN's mark or a long handling's count, ends it only where it had no answer.
3. **It stands before the check's own request for a run and nowhere else.** A tamper's first sending, its alert and its clip go through no run. A disarm sends itself. The
   network's return, the return to the screen, a start, the Event Log and its Retry, a saved account note and iOS's notice about the account begin a run as before.
4. **An event whose upload state doesn't change writes no log.**

## Consequences

- About ten runs in a night of eight hours, not 96, and new room in iCloud is used within five minutes if signs of life had been refused too, otherwise within about an hour.
- An iPhone left on Home with a disarm that waits goes on trying every five minutes, with a full iCloud too: the owner's other devices list it as armed until then.
- In a nearly full iCloud a clip that waits can go up to an hour later; its event, its small picture and its alert have gone.
- The wait is in memory: a start sends at once.
- Not chosen: to end a run after a few refusals, which saves less and changes the order in which waiting events are tried (ADR 0092).
- Tests: `Item290FullICloudTests`, red first.
