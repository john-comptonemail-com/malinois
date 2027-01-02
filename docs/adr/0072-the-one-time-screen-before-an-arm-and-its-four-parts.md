# ADR 0072: The one-time screen before an arm, and its four parts

- **Status:** accepted: the developer's word for each part (BACKLOG 131, 2026-10-18; item 144 (e), 2026-10-21; item 153,
  2026-11-04) and for the screen's minute (item 152's hardening note (b), the developer's option A). It
  states ADR 0050's design with that record's three amendments and the Side Button part (item 153, item 192's step
  5), as it stands in 1.11; ADR 0050 keeps its decision. Built on `claude/1.11` (red `aca8c5ed`, `14223498`).
  Corrected 2026-12-19 (BACKLOG 276, feature 8's part A): the context's two settings are not the only ones Malinois
  cannot read that decide how far Guided Access holds; AssistiveTouch, if on, keeps working under it and can lock the
  phone (SECURITY.md). The screen's parts stand as decided; the documents advise leaving accessibility settings at
  their defaults while armed. Corrected 2026-12-22 (BACKLOG 290's second round, full-85): Malinois can read AssistiveTouch after
  all, while Guided Access is on (`UIAccessibility.h`), and since 1.17 the arming list warns of it (ADR 0101). Voice Control it
  cannot.
- **Date:** 2026-11-04

## Context

How to disarm is on the arming screen's card at every arm, in the countdown's red reminder, and on the tamper warning
until the first disarm (ADR 0044). How to end Guided Access is the card's third step, turning Voice Control off a line
of the card, and turning Guided Access's Side Button option off the card's step 7. Nothing makes an owner read them.
Under Guided Access the hold and the PIN are the only way to disarm, and the Guided Access passcode the only way out of
the app short of a forced restart, with Face ID and Touch ID off for ending Guided Access, as the setup advises (with
them allowed, an enrolled face or finger ends it too, ADR 0057). Two settings Malinois cannot read decide how far
Guided Access holds: Voice Control keeps working under Guided Access and can be told to close Malinois, and with the
Side Button option on, one press locks the screen and the watch stops until the owner unlocks (recorded as a lock;
nothing is watched meanwhile). The developer asked for a screen to acknowledge before the first arm, and then for these
two settings on it.

## Decision

1. When the owner taps Start countdown on the Guided Access step and a part is due, one screen comes first ("Before
   you arm"). Its one button, "I understand", acknowledges every part it showed and starts the countdown through the
   same gate as Start countdown ("Require Guided Access" still holds).
2. Its parts, in the screen's order: how to disarm, until acknowledged; how to end Guided Access, with the line that a
   forced restart ends it if the passcode is forgotten (after disarming), only when Guided Access is on for that arm,
   until acknowledged; turning Guided Access's Side Button option off, only when Guided Access is on for that arm
   (the option is Guided Access's own), until acknowledged; turning Voice Control off, with or without Guided Access
   (it is set before arming), until acknowledged. Every part due is on the one screen.
3. Never in front of an arm the owner did not start: the automatic re-arm after a crash calls the countdown directly,
   with nobody watching, and never reaches the screen.
4. Who sees which part. How to disarm and how to end Guided Access: new installs only (the developer's choice, as ADR
   0044); their acknowledgments' starting values are written once, at launch, before anything can arm, and an install
   that armed before starts with both acknowledged. Voice Control (from 1.8.1) and the Side Button (from 1.11): never
   seeded, so every install sees each once, updated ones included; the Side Button part at its first arm under Guided
   Access. The acknowledgments live in the app's local settings with the other onboarding flags: a reinstall shows the
   screen again; an older build ignores them.
5. The screen scrolls at any text size with its button kept in view, and shows the REC badge while a camera runs
   (guideline 2.5.14), as the arming screens do.
6. The arming card, the countdown's reminder and the warning's tip stay as they are; the card keeps its Voice Control
   line and its Side Button step.
7. The screen holds nothing open. While it shows, the arming flow does not hold auto-lock: the phone may sleep as on
   Home (under Guided Access item 92's screen hold applies, as on Home). A minute without a touch on the screen cancels
   the arm back to Home, disarmed, with the parts still due and no record (the countdown never started); any touch, a
   scroll included, starts the minute afresh, and "I understand" ends it with the countdown. The screen comes again at
   the next arm. **Amended 2026-12-27** (1.18; the developer, 2026-12-24 and 2026-12-28): an entry says so, "Arming stopped: the “Before you arm” screen was
   left untouched for a minute", and Home gives the time (ADR 0125), since whoever walked away believed that the phone was armed. The entry has the
   time at which the minute was over, not that at which Malinois notices it: the iPhone can sleep on this screen. One that nobody has read stands for
   ten minutes, so that nobody fills the log with them. **Amended 2026-12-28** (1.18; the developer): where Malinois ended on this screen, as iOS can do
   while the iPhone sleeps, that entry was never written. The next start says it then, as after a countdown: "Arming did not complete: Malinois ended before
   the phone was armed" (ADR 0115).
8. The words are the developer's approved ones (`FirstArmBriefing`): the first two parts' of 2026-10-18, Voice Control's
   of 2026-10-21, the Side Button's of 2026-11-04.

## Consequences

- A new owner meets the hold, the PIN, the way out of Guided Access and the two settings Malinois cannot read once,
  with a tap to confirm, before the first watch: one more step before the first countdown, where item 68 removed steps.
- An updated owner sees the Voice Control part once (from 1.8.1) and the Side Button part once, at the first arm under
  Guided Access on 1.11: one more tap each. The first two parts they never see; the arming card keeps the same steps.
- Malinois cannot read whether Voice Control or the Side Button option is on, so those parts ask rather than check.
- The screen says a forced restart ends Guided Access. Only the owner sees it, before the countdown; the fact is
  Apple's public advice and already in SECURITY.md.
- The acknowledgments are local: nothing about them leaves the phone.
- A phone set down on the screen is not left awake, unlocked and unarmed: it sleeps as on Home, and the arm is
  cancelled after a minute untouched. A slow reader who does not scroll for a minute meets the cancel and taps ARM
  again; the minute is a timing constant (`EngineTiming.firstArmBriefingTimeout`).
- The arming screen itself (the Guided Access step with Start countdown, before this screen) keeps auto-lock off with
  no time limit: the owner is expected to be holding the phone there (the developer's ruling, 2026-10-23, BACKLOG 157);
  SECURITY.md (Covert operation) and the README's arming steps say so.
- Not taken: the first two parts once to everyone, updates included (the developer chose new installs only); an alert
  instead of a screen (an alert cannot scroll at the largest text sizes); keeping the screen's hold on auto-lock with
  only a timeout (option B, 2026-10-23); the Side Button line inside the Guided Access part, for new installs only
  (option (a), 2026-11-04).

## Amendment (2026-12-22, 1.17): emergency calls and alarms

BACKLOG item 290's W1, from the full review's field-32 and field-37; the developer's approved words (2026-12-22, and again after the
developer's own test of an alarm and a timer). A part of its own, "Emergency calls and alarms": while Guided Access is on, this
iPhone can't call emergency services, Crash Detection doesn't work, and alarms and timers may make no sound. To call for help Guided Access
has to end first. Due as the Side Button part is: with Guided Access on for the arm, until it is acknowledged, never for an
automatic re-arm, and never seeded, so an owner who armed before 1.17 sees it once too. It stands right after the way to end Guided
Access. The cost: one more tap, once, for every owner who arms under Guided Access. Tests: `Item290SecondRoundTests`.

## Amendment (2026-12-27, 1.18; accepted by the developer, 2026-12-28): how Guided Access is ended on iOS 18

A triple-click of the side (or Home) button ends it. For iOS 18 Apple's two pages disagree: the one on Guided Access (https://support.apple.com/en-us/111795) has a
double-click there, and the iPhone User Guide for iOS 18 (https://support.apple.com/guide/iphone/lock-iphone-to-one-app-iph7fad0d10/18.0/ios/18.0) a triple-click with the
passcode, and a double-click only where Face ID or Touch ID may end it, which Malinois advises against. The parts on ending Guided Access and on emergency calls add
"If that does nothing on iOS 18, double-click." there, which holds by either page, and only there: Malinois knows its iOS, so nobody else reads an exception that is not
theirs. The arming screen's third step gets the same sentence. The four other texts that name the click, on the camera's and the microphone's permission, on a PIN's reset and under the links, have it inside their brackets: at the end, after "then start Guided Access", it would
seem to be about the start, which takes a triple-click on every iOS. One place writes both (`EndingGuidedAccess`). A web page can't know its
reader's iOS and shows the sentence to everybody. Tests: `Item290EndingGuidedAccessTests`.

The button behind which Side Button and Volume Buttons are is called "Session Settings" since iOS 26 and "Options" on iOS 18; the app uses the name of its own
iOS. After its first time Guided Access starts at once and never shows that button, so the arming screen says how to reach it once Guided Access is on. The
developer noticed that this way wasn't told where people need it.

## Amendment (2026-12-30, 1.18; the developer): Guided Access begun while the screen is up

The parts were chosen once, at Start countdown. Whoever then began Guided Access with the screen up and tapped "I understand" had the countdown, and
"Emergency calls and alarms", "How to end Guided Access" and "Side Button" waited for the next arm. Now "I understand" acknowledges what was shown and looks once
more at what is due, by Guided Access as it is then; what is new comes in the same place, before the countdown. The button answers for the
page that it stands on: a second tap on the one that is going doesn't answer the next (the last review of 1.18). Two readers found it, each on its own.
Test: `Item290SecondRoundTests`.
