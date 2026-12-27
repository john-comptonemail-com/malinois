# ADR 0089: One derived phase answers whether an armed session's sensors are running

- **Status:** accepted (the developer, 2026-11-16; BACKLOG items 247 and 248, round b: the
  inventory's M1, ruled to be named in 1.14). Corrected the same day before its code was committed (Claude, told to
  the developer): the phase reads whether the sensors have started, not the card's flag (decision 1 says why). Amended
  the same day after Fable's look at round b found two places this decision had left out (the developer's ruling; item 248's
  round b2): the camera's warming again after a failure, and the arming flow's cancel that needs no PIN, ask the
  phase too (decision 2); decision 2's last sentence and the consequences' D1 test made exact.
- **Superseded in part by ADR 0122** (1.17, BACKLOG 290): decision 1's "derived, never stored" and decision 4. The phase
  is read from the armed session's one value, which also gives `state`, so neither has a setter. Decision 2's questions
  and decision 3 stand.
- **Date:** 2026-11-16

## Context

`MonitoringState` (`CoreTypes.swift`) has six cases: disarmed, the Guided Access check, the countdown (`.arming`),
calibrating, armed and triggered. The sensors start when calibration ends, before the 6-second "Calibrated" card
(`finishCalibrationAndArm`), so they run under the card while the state is still `.calibrating`; the card's own flag
(`showingCalibrationReview`) is the arming flow's, mirrored on the engine, and `armedSince` is set when the sensors
start.

So "are the sensors running?" spans three cases and a flag, and the code asks it, and two narrower questions, six
different ways at about 30 places: `armedSince != nil` (7), `state == .armed || state == .triggered` (6), `state ==
.armed || (state == .calibrating && showingCalibrationReview)` (2), `state == .armed || dryRunActive` (2), a bare
`state == .armed` (12), and once all three cases spelled out (the audit record of a Guided Access ending). Read site by
site they mean one of four things: the sensors are running (the card included); they are running and the screen is
covert (past the card); they are running and no trip is being answered; or the plain armed state, covert and idle.

One site asked the wrong question (item 247's D1, CONFIRMED by reading): the charger handler tests `.armed`, so a
plug-in under the card, with the Power tripwire off, left the camera cold for the whole armed session in Auto, though
SECURITY.md says charging keeps the camera ready; an unplug there left it warm on battery. The camera standby check has
the same test. The developer ruled this machine named in 1.14 (item 247's ruling 2 (a)).

## Decision

1. **One phase, derived, never stored.** The engine computes `sessionPhase` from `state` and whether the sensors have
   started (`armedSince`, set as go-live starts them): `disarmed`, `guidedAccessCheck`, `countdown`, `calibrating` (the
   sensors not yet running), `card` (running; the "Calibrated" card shows, the screen not yet covert), `watching`
   (running, covert, no trip being answered) and `responding` (running, covert, a trip being answered). It mirrors
   `MonitoringState`, with `.calibrating` split where the sensors start. A pure function of the two values, so each case
   has a test without an engine. The trip responder, the cloud coordinator and, since the amendment, the arming flow
   read the engine's phase through their hosts; there is one derivation. Not the card's flag: the arming flow raises
   it a moment after go-live has started the sensors and run their first checks (the thermal sentinel reads the
   phone's temperature at once), which would then have read "calibrating".
2. **Three named tests of it**, for the three questions the code asks:
   - `sensorsRunning`: `card`, `watching` or `responding` (today `armedSince != nil`, and the audit record's long test);
   - `covert`: `watching` or `responding` (today `state == .armed || state == .triggered`);
   - `runningAndIdle`: `card` or `watching` (today the trip's and the wrong PIN's `.armed || (.calibrating && card)`).
   A place that means the plain armed state tests `sessionPhase == .watching` (the blackout's evaluation, the re-warm
   after a siren, a parked retry's admission, the refractory sweep). Each of the about 30 places takes the test it
   means, and the test's name says which. `armedSince` stays the moment the sensors started; the phase reads it, and
   no other place asks it whether the sensors run (three places still read its value: the sensors' start, the
   disarm's duration and record, and the retention marker's armed session).

   **Amended (round b2):** the camera's warming again after a runtime error or an interruption's end asks
   `runningAndIdle`, the card included. It asked for the plain armed state, so under the card a failure left the camera
   down for the armed session and the Vision tripwire seeing nothing (Fable's b1). And the arming flow's cancel, which
   needs no PIN, acts only before the sensors run (`guidedAccessCheck`, `countdown` or `calibrating`), reading the
   engine's phase through its host as the trip responder and the cloud coordinator do. It asked the state alone, so
   under the card it ended a live armed session without the PIN, though no screen offers Cancel there (Fable's b3,
   item 140's A4).
3. **D1:** the charger handler and the camera standby check take `runningAndIdle`, so a charger change under the card
   applies the camera-readiness setting at once.
4. **`state` gets a private setter:** the engine's transitions are its only writers (today they are, but nothing says
   so).

## Consequences

- Behaviour is unchanged except under the card: a plug-in there warms the camera in Auto, an unplug stands it down
  after the standby delay; since the amendment, a camera failure or an interruption's end there warms it again, and
  the cancel that needs no PIN refuses it. Everywhere else each place's test means what it meant.
- New tests: the phase and its three tests over every combination of the two values (pure); D1's red test (a plug-in
  under the card, the Power tripwire off, Auto readiness: a warm-up while the card shows; nothing at going covert
  stands the camera down); the amendment's in `Item247RoundB2Tests`. The existing tests at those places stay as they
  are, but for two that ended an arm under the card with the cancel and now take the PIN's way.
- The cost is the engine and its extensions (the jamming, screen, thermal, motion, sound and clock parts, the audit
  records), the trip responder's guards and the cloud coordinator's two, through their host protocols, and since the
  amendment the arming flow's cancel through its own. The views and the records are untouched; `MonitoringState`
  keeps its six cases.
- For whoever edits the code next, a person or an agent: one place says what "running" means, and a new place picks a
  test by its name instead of writing a sixth.
- **Not taken:** reconciling the camera at the card's end only (it fixes D1 and leaves the five tests); a seventh
  `MonitoringState` case for the card (the views, the tests and the arming flow read `.calibrating` today, so the case
  would change what they mean, for the same gain); and item 247's larger M2 (an armed session's values in one value
  made at the arm and dropped at the disarm), which is its own later ruling.
