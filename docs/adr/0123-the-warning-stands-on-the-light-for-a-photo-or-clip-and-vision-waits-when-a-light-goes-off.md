# ADR 0123: The warning stands on the light for a photo or clip, and Vision waits when a light of Malinois's own goes off

- **Status:** accepted (the developer, 2026-12-23; BACKLOG 290; the design `docs/design/1.17/warning-light.md`)
- **Amended 2026-12-29** (1.18; BACKLOG 290): decision 5 holds for every light of Malinois's own. With the front
  camera, which alone sees the screen, Vision also waits when an ordinary warning ends and when the Calibrated card
  gives way to the dark screen. At first a warning's end was left out, since the wait costs about three seconds of
  Vision each time. In a dark room its end can look like a movement, whose event brings the next warning, and that
  costs more.
- **Date:** 2026-12-23

## Context

In a dim room the white screen lights what the front camera takes (Illumination). Since 1.8.2 a warning that came ended that light, so
that the black warning could be read, and nothing was lit while it was up. In the dark, only the first photo or clip then showed anybody.
The developer saw this on their phone and proposed to show the warning on the bright white screen instead.

When a light of Malinois's own goes off, the room is dark again at once, and the Vision tripwire could take that for movement. With later
clips lit too, one such false event could have led to the next.

## Decision

1. **While the front camera takes something that Illumination lights, a warning that is up is drawn in black on the white screen,** whichever
   warning it is, and the light stays until the photo or clip is done. Then it is white on black again.
2. **The first photo or clip still comes before the warning.** Stealth, the rear camera's lamp and Illumination's own choice are as they were.
3. **The PIN pad comes first.** No screen light starts while it is open, and a warning that starts then ends one still on behind it.
4. **In a flood of trips, the front camera's photo every 20 seconds is lit under a warning only within a minute of somebody touching or moving
   the phone or its cable.** Otherwise a noise that lasts would flash the room white all night; one that shakes the phone still does. With no warning
   up it is lit as before.
5. **Once a light of Malinois's own has gone off, the screen's or the lamp's, Vision waits one second** and takes what it sees then as the
   new normal, as it does after a capture's start. A longer pause already running stands. The same where the network's alarm ends, by itself or with
   the network's return, and its bright screen goes dark (ADR 0126): Vision would take that for movement, and its event could start the alarm again with
   nobody there. It costs a few seconds of Vision, once for each alarm; the other tripwires go on.

## Consequences

- In the dark, the later photos and clips show who is there, an Until clear clip after its first three seconds too.
- The screen going white tells whoever is there that a picture is being taken; the warning says that a recording is in progress.
- After a clip that was lit, Vision does not watch for a few seconds.
- Under a warning, somebody in a dark room who makes noise and does not touch the phone may be missing from a flood's photos.
- Not chosen: a warning that stays white for as long as it is up, which would be at full brightness all night in a noise that lasts.
- Tests: `Item290WarningLightTests`, `Item290LightGoesOffTests`, `Item152TwoGuardsTests`.
