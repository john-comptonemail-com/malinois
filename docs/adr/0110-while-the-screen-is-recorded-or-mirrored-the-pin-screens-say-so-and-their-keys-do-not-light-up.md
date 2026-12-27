# ADR 0110: While the screen is recorded or mirrored, the PIN screens say so and their keys do not light up

- **Status:** accepted (the developer's ruling B on item 243's fable-4, 2026-11-24, and its words, approved 2026-12-02;
  BACKLOG items 243 and 265; the design `docs/design/pin-screens.md`)
- **Date:** 2026-12-02

## Context

A screen recording shows the PIN pad and which keys were tapped (confirmed on a phone with TestFlight 92, 2026-11-24):
a pressed key lights up, so a recording, or a screen mirrored to a Mac or a TV, gives the PIN away, scrambled or not.
No code read whether the screen was captured. Since 1.14 SECURITY.md has said so and asked the owner to stop recording
or mirroring before entering the PIN.

## Decision

1. While iOS reports the screen captured (SwiftUI's `isSceneCaptured`: a recording, Screen Mirroring, a capture over a
   cable), one line, "Screen recording or mirroring is on. The PIN keys won't light up while it is.", shows above every
   PIN pad (the entry pad, which every PIN screen but setup uses, and setup's pad) and atop the arming screen, in each
   of its steps. It follows iOS's answer as it changes, with a pad on screen. When the screen is not captured, nothing
   shows and nothing moves.
2. While the screen is captured, a pressed key draws exactly as one not pressed: the keys' button style is the app's
   own (`PINKeyStyle`), which otherwise dims a pressed key much as SwiftUI's plain style did. A capture shows only the
   dots filling.
3. Nothing is stored or logged, and the PIN is taken as at any other time.

## Consequences

- A recording or a mirrored screen shows how many digits were typed (the PIN's length, which the pad's automatic
  submit already makes no secret), not which.
- While the screen is captured, the owner's finger gets no light from a key; the tap's haptic and the dots remain.
- Every recording of the app from 1.15 on (a demo video, an App Store preview) shows the line atop the arming screen
  and above each PIN pad.
- Limits: what iOS draws over a touch still shows (VoiceOver's cursor, when VoiceOver is on); a camera, or a person
  watching the hand, is beyond what the screen can do; a key pressed in the instant a capture starts can show lit in
  the capture's first frame; when a capture starts with a pad on screen, the line moves the pad down by its height.
  Which captures iOS reports is iOS's to say: 1.15's TestFlight check covers a recording and Screen Mirroring.
- The tests set the capture state on a laid-out screen and draw a key's face pressed and not pressed
  (`Item265PINScreensTests`); no unit test can hold a key down, so the keys' use of the style is the TestFlight
  check's.
- Not taken: a status entry when a capture starts (fable-4's first proposal; not in the ruling); refusing the PIN while
  the screen is captured (a step more under a sounding siren); hiding the pad from recordings with the layer iOS uses
  for password fields (Apple does not document it for this use).
