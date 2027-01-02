# ADR 0115: The microphone asked at the ARM tap, Motion's bar recorded, and the other arming, Share and Settings rules of 1.15

- **Status:** accepted (the developer's rulings on BACKLOG item 265's group 6, 2026-12-05:
  every question A; and on gpt6.2-astra's three design looks, part 5 moved to 1.16
  by the last; each revision's words approved; the design `docs/design/arming-share-settings.md`);
  decision 6's light amended 2026-12-14 (1.16), and decision 7's countdown lapses 2026-12-15 (1.16; the amendments
  below)
- **Corrected 2026-12-24** (1.17, BACKLOG 290): what our privacy file says of free storage (the amendment of 2026-12-22).
- **Amended 2026-12-27 by ADR 0129** (1.18): decision 1's needs come from the settings alone, and the consequence on a change of Pro
  between the tap and the arm falls away.
- **Amended 2026-12-27 by ADR 0134** (1.18): the departures past the fifth, which decision 7 leaves without an entry, are counted, and one entry gives the
  number and the length of all of an armed session's.
- **Date:** 2026-12-05
- **Summary:** the ARM tap asks for the microphone when the armed session needs it, as for the camera, never under
  Guided Access, and the screens say when either is unanswered; Motion's noise starts from the default at each
  calibration and the bar it learned is recorded on the "armed" record; Share and the Mac verifier say what a record is;
  a Face ID binding that cannot be read yet changes nothing; the PIN pad's warning waits at most 30 seconds; five lapses
  are recorded per armed session; the volume, a new audio output and a low battery leave entries; a shared iPad screen
  is its own reason.

## Context

The ARM tap asked iOS for the camera only (ADR 0011's decision 3); a microphone never asked, as after a reset of iOS's
privacy settings, left the Sound tripwire deaf and clips silent with nothing said until the owner switched a setting
again, and the arming screens' camera line said "End Guided Access" where that step was not the one the screen allowed.
Motion's noise was learned in calibration's 3 seconds, an arm with fewer than two readings used the last arm's, nothing
recorded the bar, and the Calibrated card's "Unsteady - may false-trip" pointed the wrong way. Share called a record the
correct PIN marked "You (disarm)", and a signal loss, "detected tampering"; the event's screen showed no mark; the Mac
verifier never printed the record's own signed facts. A Face ID binding the Keychain could not read yet, as an instant
after a lock-screen tap, read as none and turned Face ID unlock off (ADR 0056). Someone tapping keys on the PIN pad
delayed a fresh warning for the pad's lifetime, on the phone's adjustable clock (ADR 0060's decision 2). Every lapse
while armed wrote a record and an alert. Nothing said the media volume was low, a new audio output connected, or the
battery low while armed. A screen shared with other apps on an iPad read as "another app was using the camera".

## Decision

1. **The microphone at the ARM tap** (part 1, changing ADR 0011's decision 3). One pure rule (`ArmNeeds`) gives what
   the armed session the ARM tap starts needs, from Pro read once and the settings Pro gives: the camera (Camera on,
   which Vision needs too), Sound (the Sound tripwire on and Pro's) and clips with sound (Camera on and allowed, clips
   as the armed session records them: not Siren mode's photos, not Both on a phone that records both cameras at once,
   Record audio in clips on). The ARM tap asks for the camera when that need is there and iOS has never asked, then,
   Guided Access and the answer read again, for the microphone when Sound or clips need it, iOS has never asked and
   Guided Access is off. Nothing else asks: not the countdown, an automatic re-arm, Test sensors or a capture; Settings'
   switches ask only with Guided Access off. Under Guided Access the owner's own tap shows a box for each stopped
   question (W3, W4), an automatic re-arm none; a camera or microphone the arm needs and iOS has not been asked about
   gets a line with the step the screen it is on allows (W5, W6), on Home, the arming list and the calibration screens.
   Settings says so too (W1, W2, W25, W30), and its Both caption follows the camera the armed session would use (W29).
   Whether a clip has sound stays the grant's alone. The engine reads the microphone's answer through the camera's
   protocol. **Amended 2026-12-28** (the developer, 2026-12-28): Sound asks iOS for the iPhone's own microphone, whatever is connected (1.18).
2. **Motion's bar** (part 2). The estimate is today's calculation, moved into one pure function; the noise goes back
   to the default (0.02 g) at each calibration's start, and with 0 or 1 reading there is no estimate: the default's bar
   is used, nothing is recorded and the Calibrated card says so (W27). With an estimate and Motion on, the "armed"
   record carries `motionJoltBarMicroG` (whole millionths of a g) and `motionSensitivity`, set before the store adds
   it and signed among its facts last, only when present. "Raised" is the recorded bar above its sensitivity's floor,
   one criterion for the record's words (W7, its summary, so the log's row shown whole, the entry's screen and Share's
   sentence read it) and the card's (W9); the entry's screen gives the bar rounded up and the tilt (W8). A development
   build alone saves each calibration's readings and the armed readings to a file, for 1.16's estimate.
3. **What Share and the verifier say** (part 3). Share's sentence for a marked record and for a signal loss is a log
   entry (W10, W11); the event's screen shows the mark (W12). The Mac verifier prints the record as the last revision
   the ZIP shows signed it, called the export's only when the check passed and its number is the export's (W13); a fact
   the revision lacks reads "not in the record", one of another type "unreadable", never filled in, every name and
   value quoted. Its first line says the name is not signed (W14), "an App Store build" (W15), and the words under PASS
   say what the ZIP shows in full and two more things a pass cannot show (W16). Nothing is checked that was not before.
4. **A Face ID binding's read** (part 4, beside ADR 0056). Five answers, in order: the protected data not available is
   sealed for now whatever the Keychain answered; "interaction not allowed" is sealed too; a success is bound or
   changed as before; "not found" and empty are unbound, turning the unlock off as before; any other failure is
   lasting. Sealed changes nothing and offers nothing, and that pad may try once more when the protected data becomes
   available (at once if it already is), dropped at a key, a cancel, the pad gone or the background, never cancelling
   an offer already out. A lasting failure offers nothing, deletes nothing, leaves the setting on and shows W26.
5. **The siren's quiet start** (part 5): every alarm in Siren mode opens quiet with the ramp on, as before; the repeat
   rule is 1.16's and not decided here.
6. **The PIN pad's two deadlines** (part 6, changing ADR 0060's decision 2 and its consequences). A fresh warning waits
   while a key was pressed in the last 20 seconds and never past 30 seconds after the pad opened; the front camera's
   screen light still waits 20 seconds after each key, with no 30-second end, and none is made up later. Both on the
   uptime clock; each pad numbered, an earlier pad's timer refused; a timer's callback reads the deadlines again; a
   deadline passed while the app was away is acted on at the return.
7. **Lapses** (part 7). An armed session's first five lapses are recorded and alerted as before; the sixth writes one
   entry (W18), which the log does not take while the armed session is live, and later ones write and send nothing. A
   lapse counts when one opens, never at a second notice of leaving; the count starts again at each arm; the
   countdown's lapse is its own.
8. **The armed entries** (part 8), best effort, each once per armed session while its sensors run: the media volume iOS
   reports below half where a siren can sound (W19), the first new audio output iOS reports, by its identifier (W20),
   and the battery at or below 20% and 10% while unplugged (W21, W22). Other devices read the new kinds.
   **Amended 2026-12-27** (1.18; the developer, 2026-12-24 and 2026-12-28): the volume's entry says whether it was at half or more as monitoring began, "Media volume
   went below half while armed: …", and Home then asks for the log to be read. One that was low from the start, as the arming list had said, keeps its words and stays quiet.
   With headphones or a speaker connected at the arm the list asks to disconnect them and says nothing of the volume, so Home asks for the log (2026-12-29).
   Where it was low only as monitoring began, or Malinois armed the phone again by itself, no list had said it: the entry keeps its plain words, and Home asks.
   One that was at half or more is compared only where the iPhone's own speaker is the output both times, since iOS keeps a volume for each output: otherwise the entry keeps
   its plain words and Home asks for the log. The first low reading of an armed session has the entry, and a later one has none. The volume is also read as an alert ends by
   itself, not at the disarm: an owner who comes back to a siren may turn it down first.
9. **A shared iPad screen** (part 9) is an interruption of its own (`interruptedBySharedScreen`, W23), and the camera
   notice it raises names it too (shown on Home and the arming screens while it lasts, as ADR 0008's decision 4 has it)
   (W34, after the end look). **The watch** (part 10) names its two routes (W24, W31);
   **the StoreKit description** (part 11) names the Sound and Vision tripwires.

## Consequences

- An automatic re-arm asks nothing: with the microphone or the camera unanswered its armed session runs without it
  until the owner's next ARM tap, and its screens say so. A change of Pro between the tap and the arm's snapshot can
  ask a question the armed session no longer needs, or miss one, which its notice names.
- A knock or a surface that moves while Motion calibrates can still raise the bar for the armed session, up to 0.25 g
  at Medium: recorded and named, not prevented; a better estimate is designed in 1.16 from the device step's readings.
- The verifier prints what a revision signed; it cannot say whether a record left the phone or whether the status
  entries a ZIP includes are all of the armed session's (SECURITY.md).
- Someone tapping keys can still have the pad stay up for its lifetime; only the warning is no longer delayed past 30
  seconds.
- Past the fifth lapse the other devices are not told of later ones, unless Malinois is closed or the iPhone restarts
  during one.
- The armed entries are as far as iOS reports while Malinois runs; an output's entry can carry the name iOS gives it,
  which can include a person's name (the privacy policy says so).
- Pointers, not amendments: ADR 0011 (decision 3), ADR 0042 (the watch's screen), ADR 0056, ADR 0060 (decision 2 and
  its consequences), ADR 0062 (the output entry reuses its name rule), ADR 0068 and ADR 0070 (the verifier's report),
  ADR 0095 (a kill after the fifth lapse).

## Amendment (2026-12-14, 1.16): no screen light while the pad is up

BACKLOG item 276's neon-2, from Gemini 4 Neon's part of 1.15's full review (item 275), in 1.16's scope as ruled (a) on
2026-12-11. Decision 6's light changes: no screen light is asked for a front-camera capture while the disarm pad is
up, and none is made up later. The armed screen never drew the white light over the pad, so a capture more than 20
seconds after the last key raised the screen to full and waited for a light that never came. A light already on when
the pad opens (a lit clip) stays, as decided in 1.15. A fresh warning's two deadlines are as decided. Tests:
`Item276ReadingsTests`.

## Amendment (2026-12-15, 1.16): the countdown's lapses under a cap of five

BACKLOG item 276's neon-6, from Gemini 4 Neon's part of 1.15's full review (item 275), in 1.16's scope as ruled (a) on
2026-12-11. Decision 7's countdown lapse, its own, is no longer without a limit: the times Malinois leaves the screen
before the sensors run (the countdown, or calibration before its card) are counted in a run across countdowns, as a
cancelled countdown's run is since 1.8.2. A run's first five are recorded and alerted as before; the sixth writes one
entry (its words in `Event.swift`); later ones write and send nothing, unless Malinois is closed or the iPhone restarts
during one, which the next launch records. A run ends when an armed session goes live, or at a lapse ten minutes or
more after its last, or one dated before it; it is saved, so a relaunch goes on with it. An armed session's own count
of five is unchanged. The limit: a clock moved so that the iPhone dates a lapse earlier than the run's last, or ten
minutes or more after it, starts a new run, as it does for cancels. Tests: `Item276CountdownLapseCapTests`.

## Amendment (2026-12-22, 1.17): the first five countdowns cancelled in a row

BACKLOG item 290's second round, full-77 of the full review (the developer's ruling). Cancelling a countdown needs no PIN.
Since 1.8.2 a run of cancels counted on one record, and since 1.14 only one a minute was told to the owner's other devices (item
258's mythos-6). So someone else's Cancel within a minute of the owner's own left the phone unarmed, and no device said so. Now a
run's first five cancels each have a record and an alert of their own, by this decision's own number. From the sixth on, today's
rule: a cancel within a minute of the last one told counts on its record, a later one has its own. A run ends as before: when an
armed session goes live, ten minutes after its last cancel, or at one dated before it. The number is saved with the run; a run that
1.16 kept counts as one. The cost: up to five alerts within a minute from someone who plays with the button. Tests:
`Item290SecondRoundTests.testTheFirstFiveCancelsInARowEachHaveTheirOwnEntry`, and those of items 169 to 171 and 258.

## Amendment (2026-12-22, 1.17): storage running out while armed

BACKLOG item 290's number 33 (the developer, 2026-12-22). Free storage was read once, at the ARM tap,
and Malinois's own clips can use up what was there. A fourth entry beside decision 8's: at the five-minute check, free storage under 1 GB
in an armed session that began with more, or whose look at the ARM tap failed: "Less than 1 GB of storage left while armed: if it fills up,
new events, photos and clips can't be saved", once an armed session. **It stays on this iPhone,** whatever iCloud backup is: our privacy file
says of free storage that Malinois itself sends nothing derived from it, which Apple's reason for reading it asks. So it is bound to no account,
counts nowhere as waiting for iCloud, and reads "Local only" in grey with no reason beside it. Its own screen offers no Share, and the
ZIP of another event of its armed session shows its signature as a hash alone, as it shows any record outside that session. Not taken: a warning level above 1 GB in the
arming list, which would show at every arm of many phones. Test: `Item290AfterSettingsTests`.

Amended 2026-12-23 (1.17, BACKLOG 290): once the entry that stands for the later departures of a run has been read, the next departure writes one again,
and a cancelled countdown is no longer counted on an entry that has been read. Without it a phone that stayed disarmed after its owner had
looked at the log had no entry, and Home could say nothing of it (ADR 0125). Tests: `Item290HomeLinesTests`.

## Amendment (2026-12-23, 1.17): an arming that did not complete, many times in a row

A close of Malinois during a countdown its owner began leaves "Arming did not complete" at the next start. None of that needs the PIN, and each start
wrote an entry, so that many of them could take the place of other entries in a full log. Since 1.17 they make a run of their own, as cancelled countdowns
do and with the same rules: the first five each have an entry, and a later one counts on the last of those ("Arming did not complete, 3 times in a row"),
until that entry has been read or the run is over: when an armed session goes live, ten minutes after its last, or at one dated before it. No other
device is alerted of any, so none has an entry of its own again after a minute. The run is saved, so that it goes on across the starts it counts. Tests:
`Item290StagesCuresTests`.

**Amended 2026-12-28** (1.18; the developer): a close on "Before you arm", the one-time screen before the countdown, leaves the same entry (ADR 0072), and it
reads "Arming did not complete: Malinois ended before the phone was armed" for both. Tests: `Item290ArmLeftAloneTests`.
