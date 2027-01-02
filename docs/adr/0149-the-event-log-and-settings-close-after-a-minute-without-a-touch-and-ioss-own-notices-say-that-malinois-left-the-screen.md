# ADR 0149: The Event Log and Settings close after a minute without a touch, and iOS's own notices say that Malinois left the screen

- **Status:** accepted (the developer, 2026-12-28; decisions 2 and 6 completed 2026-12-29; BACKLOG 290)
- **Date:** 2026-12-28

## Context

Under Guided Access a disarmed iPhone stays awake for ten minutes (ADR 0021). A screen that its owner had opened with the PIN stayed open for as long, for whoever picked the iPhone up: to read the log, to change settings, or,
behind the current PIN, to set a new one. Whoever read on in an open log left no sign, since everything in it counted as read when it closed.

## Decision

1. **The Event Log, with whatever opened from it, and Settings, with the change of the PIN, close to Home after one minute without a touch,** and the PIN is asked for again. Claude had proposed two minutes; the developer chose one, since
   with several Settings pages somebody who reads scrolls or touches within a minute.
2. **A finger anywhere in Malinois, a step of VoiceOver and a changed setting begin the minute anew.** A clip that plays, Share, the making of a set-aside log's ZIP, a download from
   iCloud, and a change in Settings that is still under way hold the screen open; a whole minute begins at their end.
3. **Test sensors stays open:** it is watched without touching the iPhone.
4. **Nothing says that a screen closed by itself.** Apple's rating request waits until somebody has touched the iPhone.
5. **An entry that comes while the log is open counts as read at the next touch while the list itself shows, and not when the log closes.** For the rest of the visit it still says "New". A step of VoiceOver reads nothing, since iOS can
   report one by itself. **Amended 2026-12-30** (1.18's full review): nor does the finger that closes the log, on Back or swiping back. What it read is taken back as the log closes by hand. And a log
   that closes by itself, untouched since it opened, takes back what its opening read (ADR 0018, decision 3; the developer, 2026-12-29).
6. **Malinois learns that it left the screen, and that it is back, by iOS's notices to the app** and no longer by the scene's phase, which can lose a change while the app is busy. A PIN pad that
   waits to offer a face or a finger, and what Settings counts as read, still go by the phase.

## Consequences

- Somebody who comes within the first minute, or goes on touching, can still use an open screen; an open Share sheet and Test sensors have no end of their own.
- An owner who looks at a photo for longer than a minute without touching enters the PIN once more; no setting is lost.
- An entry that was seen without a touch can be new once more.
- Tests: `Item290OpenScreensTests`, `Item290LogOpeningsTests`, `Item290StartStepTests`, `Item290OffScreenTests`.
