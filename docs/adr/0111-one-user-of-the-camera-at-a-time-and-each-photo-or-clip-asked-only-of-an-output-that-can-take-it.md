# ADR 0111: One user of the camera at a time, and each photo or clip asked only of an output that can take it

- **Status:** accepted (the developer's rulings on BACKLOG item 265's group 2, 2026-12-02: the crash B, a stuck camera A,
  the arm's line approved; 2026-12-03: the engine fallback's notice (b), and A on gpt6.2-astra's end look at `91072ec6`
  (its fixes, tests and limits); BACKLOG items 259, 243 (glm-5.3-1), 247 (D6), 252 (glm53-3, mythos-B2) and 265; the
  design `docs/design/camera-capture.md`, revised for gpt6.2-astra's two looks)
- **Amended 2026-12-22** (1.16.2, BACKLOG 290; full-8 of the full review): when Auto's lens is chosen. It was chosen at each warm-up
  and each photo alone, so a phone laid face down once the armed session was live, put back face down after a photo in the hand,
  or knocked just before going live, left Vision on the front lens, watching the table (the last of the first limits below, now
  gone). Once the phone has lain one way for three seconds since it last turned, or since its readings began or began again, and
  where the camera is kept warm on the other lens or was last asked onto it, the engine warms it on the right one: a warm-up like
  any other, under decisions 4, 5 and 10, so a photo or clip that has the camera is not disturbed and Vision pauses and re-anchors
  (in Test Sensors, whose calibration it can fall into, that starts over, in the time it has left). Three seconds, so that a phone being handled does not
  start the camera again and again. A phone still held steadily in a hand is on the front lens, as before.
- **Corrected 2026-12-24** (1.17, BACKLOG 290): what the log says where the camera's recovery was skipped (the third of the limits from the end look).
- **Date:** 2026-12-02

## Context

The App Store's 1.13 (91) quit on 2026-11-22 when it asked the camera for a photo: Apple's capture framework raised an
exception inside the photo call, which Swift cannot catch (item 259; 1.14 has the same code). Apple's photo call and a
clip's start raise when the output cannot take the request at that moment: no active and enabled video connection
(both reproduced in the simulator), or a photo request outside the output's codecs, quality maximum or flash modes
(`AVCapturePhotoOutput.h`). The camera checked only that it was running. Each Both photo asked for balanced quality,
above the two-camera setup's default maximum. The engine's own camera moves (a charger plugged in or out, an
interruption's end, the siren's end, the go-live's warm-up) could rebuild the setup between a capture's warm-up and its
request. The report gives no reason, so which of these ended that armed session is not known.

Three findings came with it: a photo waited only for Apple's processing callback, not for its last one (item 243's
glm-5.3-1); an arm cleared the notice that said the camera was still reserved by an earlier capture whose time ran
out, and in Battery saver, or Auto on battery, nothing raised it again (item 247's D6, with item 252's glm53-3); after a
capture on the other lens, the warm camera stayed on that lens, so Vision watched what it saw (item 252's mythos-B2).
ADR 0038's relaunch decision stands: a capture's reservation ends only when its camera work returns.

## Decision

1. **The guard.** On the camera's queue, before anything else is done for a photo or a clip's start, each output is
   checked: the camera running and not interrupted; the output in its setup; its video connection present, enabled and
   active; for a photo, JPEG among its codecs, the quality asked not above the output's maximum, and the flash mode
   submitted among its supported modes. A refused output gets nothing (no torch, no file registered, no waiter), and the
   refusal goes to the log; the capture fails with today's notice and the record's reason. Each photo asks for balanced
   quality where the output's maximum allows, else that maximum; the LED only where asked and supported.
2. **A clip's start answers what started.** None: the capture fails at once. One of Both: its clip is saved and the
   record names the missing lens. The clips' end stops and collects only the outputs that attempt started.
3. **Each lens on the record is the camera's:** a photo's bound to its request as it is submitted, a clip's to its file.
4. **One user of the camera at a time.** Nothing the engine decides warms the camera or stands it down while a capture
   has it (`warmActiveCamera`, `standDownCamera`). The disarm's stop has no gate.
5. **The count.** Each engine warm-up decision moves a count in the camera controller, and the warm-up carries the new
   value; the camera's queue drops a warm-up whose value is no longer the count's, at its submission and before each
   step that touches the camera, with no notice. The count also moves at every stop, when a capture takes the camera,
   and when the siren takes the microphone. A warm-up's timeout, success, Vision tap state and failure notice count only
   while its value is still the count's.
6. **One decision when a capture lets the camera go,** from the state then: a trip response still running decides at
   its own end, after its escalation decision; else a retry that is due goes first, and one that takes no capture
   decides again; else, arming or armed, the camera as the readiness setting says (warm on the armed lens and use, or
   down); during Test Sensors, as it sets it; on Home, down.
7. **The Both fallback.** A two-camera start counts only if the setup runs afterwards. The engine's fallback warms the
   front camera alone under the same count, succeeds only with it running, and shows "Rear camera unavailable - photos
   and clips may come from the front camera only." where no other notice shows (the developer's words, 2026-12-03;
   `MonitoringEngine.bothFallbackNotice`); a failing front gives the warm-up failure notice. A capture's own fallback
   still says "Rear camera unavailable - see the event for capture details.", which points at the event it made. A start
   iOS has interrupted tries no fallback, as an interruption takes the front camera too: a capture's interrupted Both
   start fails with the interruption's reason for both lenses, so the response's retry takes the photo when the
   interruption ends. After a failed Both start the engine asks for the front alone until the next arm or Test Sensors'
   next opening; captures still try both cameras each time.
8. **Apple's last photo callback** ends a photo still waiting, as a failed capture.
9. **The arm says a stuck camera.** An arm that finds the camera still reserved by an earlier capture whose time ran
   out shows, on the arming screen and in the arm check: "Camera unavailable - an earlier capture has not finished, so
   photos and clips will fail. Close Malinois from the app switcher and open it again." The capture's release clears
   that line, and only that line. The arm is not refused.
10. **Vision across a lens change.** When the engine warms the camera onto another lens than it last ran, Vision counts
    no frame until that warm-up has the camera running under the current count; its first frames after that only
    re-anchor. A dropped or failed warm-up, or a stand-down, leaves the pause; a capture's longer pause is not
    shortened; the disarm ends it.

## Consequences

- Where 1.13 quit, a capture fails with "A camera capture failed - an event may be missing its photo or clip." (a Both
  capture: "A camera capture failed - see the event for missing camera coverage.") and the record gives its reason; an
  interruption's retry can still take the photo. The crash cannot be made on a phone: the simulator tests that ended
  their runs before the guard are its proof, with the crash reports after 1.15.
- A warm-up that waited for a capture runs when the capture ends. After a capture on the other lens the camera goes back
  to the owner's lens, with a second or so without Vision while it switches.
- A true stall still needs Malinois closed and opened again (ADR 0038), now said at each arm; README and SECURITY say
  what works meanwhile (Vision sees nothing, and Sound may not work if the stalled capture was a clip recording sound).
- Limits, each rare unless it says otherwise (the design's sections 1 to 3): iOS can change the camera between the guard
  and Apple's call; a capture's clip admitted before the siren can attach the microphone after the siren released it
  (clip audio on, a Stealth clip, an escalation during the clip's preparation); after one lens of Both is refused, a
  later disarm, interruption or deadline can relabel that lens's reason; the screen stays lit through a rear-only clip
  when the front was refused; the torch's mode is not checked (suspected, no iPhone found without it); the siren's move
  of the count can drop the only pending warm-up for Vision; the gates read `isBusy`, so after a stall the camera comes
  back only at the stalled work's late end; a disarm during a quarantine's release can leave the camera refused with no
  line at the next arm; a capture whose time runs out just after an arm brings its line at the following arm.
- Limits from the end look (gpt6.2-astra at `91072ec6`, ruled 2026-12-03), each rare or suspected:
  - a stop skips Apple's stop call while iOS has the camera interrupted, and iOS can start it again when the
    interruption ends (a disarm, or a release in Battery saver, during an interruption; suspected; 1.14's code);
  - an engine Both warm-up that outlasts its 8 s deadline and then fails gets no front fallback (1.14 had none);
  - a camera error, or an interruption's end, while a flood's, a blackout's or a retry's photo is still being saved
    skips the camera's recovery, so Vision can stay down until the next camera event (suspected). Read again 2026-12-24, for 1.17: that is still
    so, and the log tells of it in part. An interruption by iOS with Malinois in front is Vision's outage 30 seconds after it began, until
    a picture comes (ADR 0112, decision 4; in 1.17 also before Vision's first picture). A camera error has its entry at once, but none
    says then that Vision is down;
  - two cameras that iOS accepts one at a time but not together raise instead of falling back to the front (suspected;
    1.14's code; no shipping iPhone known);
  - a permission notice can replace the stuck-camera line at the same arm (nearly unreachable: iOS ends an app whose
    camera permission is withdrawn);
  - in Test Sensors, a camera start that iOS interrupts leaves Vision's row at "No frames" until Test Sensors is opened
    again.
- The start states (running, interrupted, left stopped) are read after a setup's start; the simulator has no camera to
  start, so the tests read them from the test camera.
- Tests: `Item265CameraGuardTests` (the real controller, with its DEBUG test switches) and `Item265CameraOwnershipTests`
  (the engine and the pipeline, with the test camera); the undo lists `undo_265camg.py` and `undo_265camo.py`.
- Not taken: for the crash, the guard alone (A: the races would remain, each a refused capture) and catching the
  exception in an Objective-C file (C: Apple treats these as programming errors and does not say what state the
  framework is in after one); for a stall, ending the reservation after a confirmed stop (B) or a new controller (C).
