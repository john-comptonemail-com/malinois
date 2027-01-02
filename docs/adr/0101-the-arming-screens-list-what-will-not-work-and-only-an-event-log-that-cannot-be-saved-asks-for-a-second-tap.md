# ADR 0101: The arming screens list what will not work, and only an event log that cannot be saved asks for a second tap

- **Status:** accepted (the developer, 2026-11-20; the arm check as ruled on 2026-11-17,
  with its second tap only when the log cannot be saved; BACKLOG item 248's
  first everyday item, round l of the plan in ADR 0100's rounds); amended 2026-11-23 by item 258's round t: Vision's
  line in the list
- **Date:** 2026-11-20
- **Amended:** 2026-11-20, round m2 (the developer's ruling on BACKLOG item 252's look by gpt-6.2-astra):
  decisions 2 to 6. Again by round m3 (the developer's ruling on the look at round m2): decisions 2, 3, 4 and
  6. What clears a refusal, and when, which decision 4 began, is stated as it stands in ADR 0105 (round m10), which
  replaced ADR 0104 (round m7), which replaced ADR 0103 (round m4).
- **Corrected 2026-11-23** (round s; GPT-6-c.1 and c.2 of the look at all of 1.14 by gpt6.2-astra, BACKLOG item 248):
  "Nothing to fix." also waits for a Start countdown greyed out until Guided Access is on, whose notice is below it; and
  the line for Guided Access off for this arm covers the automatic re-arm after an interruption, which skips the
  requirement on purpose and whose countdown is the only screen with the list that it shows (corrected again the same
  day: calibration and the Calibrated card follow it; GPT-6-s.5 of the short look at round s). The decisions are
  unchanged.
- **Corrected 2026-12-15** (1.16's feature 5; BACKLOG 273 (3) and 276's mythos-15 and -17, and f5e1 and f5e12 of the
  end look at `fb2b26f` by gpt6.3-astra): the list's heading is "Check before you arm" (the developer, 2026-12-11);
  the line for Guided Access off for this arm is given to every arm that goes ahead with Guided Access off,
  one with Require Guided Access switched off included, where the list said "Nothing to fix.", and the countdown gives
  it whenever Guided Access is off, one turned off during the countdown included; and decision 6's reason says what the
  phone shows while armed since 1.16. The decisions are unchanged.
- **Superseded in part 2026-12-16** by ADR 0118 (1.16's feature 5, task 1's build; the developer's
  ruling): decision 1's "Calibration and the Calibrated card keep item 120's notices" no longer holds alone. The line
  for Guided Access off for this arm follows one rule on the countdown, "Calibrating sensors…", the Calibrated card and
  the stop PIN pad of an automatic re-arm, Guided Access read again as calibration starts and just before the sensors
  start. The sensors start before the card appears, the pad over it or not; a change in the last moment before one of
  those screens ends may never be drawn. Decision 6's reason is qualified: with Malinois on screen.
- **Corrected 2026-12-22** (1.17, BACKLOG 290's second round; field-6 and field-25 of the field review, full-12 and full-85 of the
  full one; the developer's ruling): four lines join decision 2's. Orange: Device motion off, the tripwire that notices a
  pick-up; a choice, but so are backup and alerts off. VoiceOver on, which keeps a finger's touches from the armed screen.
  AssistiveTouch on, whose button locks the phone: iOS answers for it only under Guided Access, so the line comes as Guided Access
  starts, on the same screen. Grey, before the alarm's: Camera off, unless Vision is on, whose own line says it. Before, the
  list said "Nothing to fix." of all four. The decisions are unchanged.
- **Corrected again 2026-12-15** (feature 5's task 2; BACKLOG 276's mythos-16, -18 and -19; approved by
  the developer): two orange lines join decision 2's, a battery at 20% or less and not charging, and Proximity on a device
  without the sensor; and while the owner's ARM tap's iCloud checks are out, on Pro with backup on, the first screen
  says "Checking iCloud…" in place of "Nothing to fix.", and the countdown's list ends with it in grey. The decisions
  are unchanged.
- **Corrected 2026-12-16** (feature 5's task 2, the round after gpt6.3-astra's end look at `1b9f7b6`, its f5w1, and the
  last round after the follow-up look at `f8e7bcb`, its f5v1 and f5v11): "Checking iCloud…" also shows while an
  earlier ARM tap's test save is out or may still be made, that arm cancelled or not: from that tap's account lookup's
  start until the lookup ends with no save made or the save answers. The save's answer can still be a full iCloud,
  which shows at once, so no arm says "Nothing to fix." before it. The decisions are unchanged.
- **Amended 2026-12-23** (1.17, BACKLOG 290's full-15; the developer, that day): decision 3. The owner's ARM tap tries one save of
  the event log, so that Start countdown can ask on an iPhone that was full before.
- **Corrected 2026-12-23** (1.17, BACKLOG 290; the developer, 2026-12-23): a grey line joins decision 2's, before the alarm's: with
  Vision on, which camera it watches through. On a phone lying face down the front camera, the default, sees only the table, and
  nothing said so before the arm. It is there only while Vision will watch and no line says that the camera fails. It takes the
  place of the countdown's sentence on Both. The decisions are unchanged.
- **Corrected 2026-12-24** (1.17, BACKLOG 290; approved by the developer, 2026-12-21): the orange line on "Alarm on suspected attack" switched off is gone from
  decision 2's list, since the switch starts off on a new install (ADR 0126). The decisions are unchanged.
- **Corrected 2026-12-24** (1.17, BACKLOG 290; the developer, 2026-12-24): another grey line joins decision 2's, before the alarm's: with Sound on
  and Vision off, that Sound can't hear quieter noises during a persistent one, and that with Vision on the camera still watches (ADR 0127). It is
  there only where Vision would watch if it were on. The decisions are unchanged.
- **Superseded in part 2026-12-23** by ADR 0121 (1.16.2): the line for Proximity on a device without the sensor is
  gone from the list, with the tripwire. The other lines are unchanged.

## Context

Before 1.14 the arming screens showed a few notices: on the first screen, below Start countdown, Guided Access off for
this arm, no device passcode, the camera permission under Guided Access and item 120's three arm-time notices (iCloud
backup off, the camera, the microphone); on the countdown, the free tier, the low volume and the same notices. Home,
which the owner has left by then, showed the rest: an event log that cannot be read or saved, a journal that cannot be
written, settings reset to their defaults, iCloud paused or missing, and an iCloud refusal. Arming went ahead whatever
Home showed, and the ARM tap cleared "iCloud refused an evidence upload" (item 252's mythos-A4).

Five more things were nowhere at the arm: an installation that has not verified iCloud access uploads nothing and
alerts no one (item 252's mythos-A1); the low-volume warning showed in Siren mode only, though Alarm on suspected
attack sounds the siren on a signal loss in every mode (mythos-B7 (c)); with that alarm off, a flood of triggers does
not escalate (mythos-B1); a phone armed with no network has no signal-loss response until it sees one (item 255's M8;
ADR 0100's decision 4); and no code read the free storage. A failed alert setup at the arm was noted (ADR 0100's
decision 3) and read by no screen (item 253's N2). Home's notification line read a refusal and the push registration,
not Time Sensitive, the Scheduled Summary or sounds, which decide whether a shown alert gets through (item 253's N3).

## Decision

1. **One list, "Check before you arm" ("Check before you leave" until 1.16), on the first arming screen**, between "How
   to disarm" and Start countdown, in place of the screen's notices: red lines first, then orange, then grey, and
   "Nothing to fix." when no line is a problem and Start countdown is not waiting for Guided Access. The countdown
   repeats the lines without the heading; it is the only screen with the list that an automatic re-arm after a crash
   shows. Calibration and the Calibrated card keep item 120's notices.
2. **The lines** (a pure function, `ArmCheck.lines`, of what the phone knows at the arm), in this order:
   - red: an event log that cannot be read, and one whose writes fail, in Home's words;
   - orange: under 1 GB of free storage (as iOS counts it; a look that fails warns of nothing); the journal, while the
     log saves; a settings reset; the free tier; iCloud backup off, then, with Cross-device alerts on, that the other
     devices are not alerted; no iCloud account, or, on an installation never verified, that nothing from the armed
     session will upload or alert the other devices; iCloud access not verified (not beside no account); a refused
     upload, a full iCloud named plainly; Cross-device alerts off; an alert setup not yet done, only when no other line
     says why the other devices are not alerted; no network, for uploads (on Pro with backup on, where an upload can
     follow: not with no account, nor where what is recorded stays on this iPhone, nor beside a full iCloud; with
     Cross-device alerts off, in the developer's line for uploads alone) and for the alarm on signal loss (with it on);
     Alarm on suspected attack off; a low volume; the camera permission under Guided Access, in place of the camera's
     notice; Vision that will not monitor (Camera off, the camera not allowed, Battery saver, Auto on battery, or its
     frames not come up; since BACKLOG item 258's rounds t and u); the microphone; Guided Access off for this arm; no
     device passcode;
   - grey: in Alert and Stealth with the alarm on, that the siren sounds on a signal loss.
   The iCloud lines apply on Pro with backup on, in a build with iCloud.
3. **Only an event log that cannot be saved asks again.** While the log cannot be read or its writes fail, Start
   countdown asks "Arm anyway"; the answer goes on as Start countdown would (the one-time screen first when due) and
   holds for that arm. Every other line only warns. The automatic re-arm never comes to Start countdown, so it never
   waits for a tap. The one-time screen's "I understand" asks it too, once the screen has gone, when the log's failure
   began while the screen was up.
   **The ARM tap tries a save** (1.17). Only a save that has failed says that the log can't be saved. On an iPhone that was
   full before, none had: Malinois armed without the question, and the first save failed when the owner had gone. The
   owner's tap on ARM now saves the log once, by the ordinary way of saving, and does not wait for it: the list says it as
   the save fails. Start countdown, and "I understand", ask the file queue how the last save ended. Where it has not ended,
   they wait a second at most; a clip still being stored can hold the queue longer, and the countdown then starts, its list
   saying so once the save has failed. A save already waiting is that try, and a failed save's second try (ADR 0100's
   decision 6) asked for at the same moment gives way to it. The automatic re-arm tries nothing.
   **Amended 2026-12-29** (1.18; the developer): a wait after wrong PINs asks too. Whoever arms during it can't disarm or stop a siren until
   it is over, and a line on the list was easy to pass by. The question says for how long; with both reasons it gives both.
   The answer accepts what the question said and nothing else: what comes after it, during the one-time screen too, is asked about before the
   countdown. The question goes when its reason does, and nothing starts by itself then (2026-12-30).
4. **An iCloud refusal outlasts the arm.** The ARM tap no longer clears it; an upload that goes through does. A refusal
   for a full iCloud is read from the meta record's failure (a partial failure's too) and named plainly, on Home and in
   the list. Since it now outlasts the arm, Home shows it only on Pro with backup on, when an upload can still go
   through. A test alert's refusal for a full iCloud outlasts a launch too (ADR 0102). An arm or disarm record that goes
   through clears a full iCloud's refusal too.
   Since 1.15 (ADR 0112, BACKLOG item 265's group 3) a test's refusal no longer outlasts a launch, and a photo's or
   clip's refusal is a refused upload, never named as a full iCloud.
5. **The low-volume warning shows wherever a siren can sound:** Siren mode, or Alarm on suspected attack in any mode.
   The arming screens read the volume once a second, so that the line follows it. **Since 1.18** the first one has
   Apple's own volume slider wherever a siren can sound, and the line goes by where that stands. iOS's number, by
   which it went before, stays old after a change in Control Center, over the Home Screen or by that slider, as long
   as Malinois has no sound session on (seen on an iPhone 17 Pro, 2026-12-29): the line could stay after the volume
   was turned up, and be missing while it was low. A sound session of Malinois's own was tried in its place and not
   taken: a silent one misses a change over the Home Screen, and one that doesn't breaks off other apps' music. After
   that screen the slider's last place counts until iOS tells another number: on the countdown, as monitoring begins,
   and in the looks while armed. Once a siren has sounded in Siren mode that number counts, whatever it is
   (2026-12-29): its sound session made it right on the same iPhone. In an arm that Malinois begins by itself, iOS's number counts as before. With
   headphones or a speaker connected the slider would be theirs, so the list asks to disconnect them. While Guided
   Access is on, the slider shows the volume and can't be moved. With Guided Access's Volume Buttons option off, which
   Malinois advises, eleven of twelve drags left the volume as it was, four of them with the slider at the new place;
   and with "Change with Buttons" on in iOS Settings, the iPhone went on vibrating (iPhone 17 Pro, iOS 27.3.1,
   2026-12-29). Four other ways of showing the slider were tried, and with none of them could the volume be set
   reliably.
6. **Home's notification line**, on a device that shows other devices' alerts (Pro, Cross-device alerts on), also says
   when Time Sensitive is off for Malinois, when its notifications go to the Scheduled Summary and when their sounds are
   off, in that order, after a refusal or a failed registration, which say it alone. The phone being armed leaves its
   own notification settings off its list: while armed, with Malinois on screen, it shows no banner and plays no sound
   for another device's alert, which since 1.16 goes to its Notification Center alone, from the countdown on (BACKLOG 276's mythos-15;
   until 1.16 it showed none). Its Time Sensitive line says alerts
   won't break through a Focus that doesn't allow Malinois (the developer's words, 2026-11-20), and the line, and Home's
   invitation to allow notifications, follow the switch and the plan as they are now; Settings reads the notifications
   again after an answer, and Home when Settings closes.

## Consequences

- The everyday case: an owner sees at the arm, on the screen they last read, that iCloud has never been verified, that
  their iCloud is full, that the phone has no network or little storage, or that the volume is low, instead of on Home
  after the disarm, or never. An owner whose phone cannot save its log is asked once more before arming.
- The cost: a list on every arm, usually "Nothing to fix." and, in Alert and Stealth, the grey line; one storage
  reading at the ARM tap. Home's refusal line now stays across arms until an upload goes through, and is left out with
  backup off or on the free tier.
- Words: the developer's N1 to N13 (the development record's round l section), and Home's for the lines it shows too.
  README.md's arming step, SECURITY.md's notification health, low volume and refusal passages, and the App Review notes
  say so; their wording waits for the TestFlight candidate (the developer's rule of 2026-11-20).
- A stated limit (a rare compound state, under the developer's rule of 2026-11-19): Start countdown asks about a log that
  cannot be read at all through the same rule as one whose writes fail, a state no test here makes.
- Device checks for 1.14's TestFlight: the free storage as iOS reports it; Home's line with Time Sensitive off, the
  Scheduled Summary on and sounds off; and a first arm on a new install whose log cannot be saved, where "Arm anyway"
  and then the one-time screen come one after the other, which the tests press through their reported twins.
- Tests: `Item248RoundLTests` (42, red first: 36 fail at the red commit, 6 guards), through the real paths: the list
  state by state and in order; the engine's ARM tap, Start countdown, "Arm anyway" and the automatic re-arm with a log
  whose writes really fail; a refusal from iCloud's own quota error through the engine's upload; the arming screens and
  Home as laid out.
- Not chosen: (b) a full summary of what will happen at every arm (alerts, backup, siren, camera, Guided Access), since
  the ordinary arm then shows a long list; (b) no storage check; (b) this phone's own notification settings on its
  arming list, which do not change what it sends while armed.

## Amendment (2026-12-22, 1.17): notifications that iOS shows nowhere

BACKLOG item 290's number 30 (the developer, 2026-12-22). Decision 6's line on what keeps a shown alert
back has a case before it: notifications allowed, and Lock Screen, Notification Center and Banners all off, so that iOS shows no alert of
another device here, where Settings read "Allowed". Home and Settings' iCloud page say that alone. It rests on what iOS
answers for the three switches (`UNNotificationSettings`); **a look on a phone is owed:** with all three off, the three answers read in a test
build. If they are not "disabled", the banner's style is asked instead. Test: `Item290AfterSettingsTests`.

## Amendment (2026-12-30, 1.18; the developer): iCloud that gives the check no answer

The owner's ARM tap saves an empty record to see that iCloud takes one. Where no answer came within thirty seconds, nothing was noted, and the list went from
"Checking iCloud…" to "Nothing to fix.", which reads as if evidence would get out. Now it says "The iCloud check failed. Uploads and alerts may have to
wait.", or of uploads alone where Cross-device alerts are off or not set up yet, unless another line speaks of iCloud or of a missing network. It goes with the next arm, asks for no second tap, and changes nothing that Malinois tries. **Not taken:**
a second attempt by itself, since the arm goes on meanwhile and every upload tries again anyway. The same line comes where iCloud refused the save for a reason
that no other line names, which had read "Nothing to fix." too (the last review of 1.18). And with the camera refused, or never asked because Guided Access was on first, the countdown no longer speaks of a warm
camera or of silent clips below the line that says so. Tests: `Item265ArmTapCheckTests`, `Item276ScreensFixesTests`.
