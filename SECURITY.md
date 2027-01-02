# Security and privacy — Malinois
<a id="security-model--malinois"></a>

<a id="what-malinois-is-designed-to-protect"></a>

**Malinois tells you if someone got into your iPhone while you were away.**

Sometimes you have to leave your iPhone behind: at work, in a hotel room, at home. If someone there may know its
passcode, the lock screen won't stop them, and afterwards the iPhone looks the same. With Malinois you will know.

You arm it before you walk away. Guided Access, Apple's feature for keeping an iPhone in one app, keeps Malinois on the
screen. Set up as described below, it lets nobody past without its passcode or a forced restart, and either one leaves a
sign.

| If someone… | You find… |
|---|---|
| picks it up, touches its dark screen or unplugs it | an entry with the time, and a photo or clip if one could be taken; a very small or slow movement can go unnoticed |
| tries to guess your Malinois PIN | "Wrong PIN entered", with a photo if one could be taken |
| ends Guided Access with its passcode | "Guided Access ended while armed" and, once they left Malinois, "Monitoring interrupted" and for how long |
| restarts it to get in with the iPhone's passcode | Malinois no longer on the screen, or armed for less time than you were away. Once you open it, the log says "Monitoring interrupted", and when |
| disarms Malinois with your PIN and arms it again | "Monitoring disarmed", and a start that is later than yours |
| deletes Malinois | no Malinois, or one with an empty log |

Nobody can delete a single entry, not even with your PIN.

So when you come back, you know. If Malinois has been armed since you left, and the log shows nothing from the time you
were away, nobody got past it, except by one of the [two ways that leave no sign](#what-can-get-around-malinois). If
something is there, you know that something happened, and when.

This document describes **Malinois 1.18 (100)**. Malinois requires iOS 18 or later (since 1.9), its Apple Watch companion
watchOS 10 or later. It is free, and there is nothing to buy in it. Use it only on your own device: it is meant to help
you notice and record someone handling your unattended phone, not to monitor other people without their knowledge.

<a id="contents"></a>

## Start here

**The next four sections are what you need, about six minutes:** [what can get around
Malinois](#what-can-get-around-malinois), [set it up](#set-it-up), [arm, and wait for
calibration](#arm-and-wait-for-calibration), and [when you come back](#when-you-come-back).

The rest is there when you want it: [what happens when a sensor triggers](#what-happens-when-a-sensor-triggers), [your
PIN, Guided Access and device authentication](#your-pin-guided-access-and-device-authentication), [where events and
recordings are stored](#where-events-and-recordings-are-stored), [iCloud verification and
recovery](#icloud-verification-and-recovery), [known limitations](#non-goals--known-limitations), [evidence someone else
can check](#evidence-someone-else-can-check), [report a security issue](#report-a-security-issue), [other reviews by AI
models](#reported-from-outside). Some limits stand only in [SECURITY-REFERENCE.md](SECURITY-REFERENCE.md), by subject.
It explains how Malinois works and why, for security reviewers and maintainers ([its parts](#technical-reference)).

## What can get around Malinois

Two things leave no sign:

- **A computer that your iPhone trusts.** It may read the iPhone without Malinois noticing. If someone else can use such
  a computer, take the trust back before you rely on Malinois: iOS Settings → General → Transfer or Reset iPhone → Reset
  → **Reset Location & Privacy**. That puts iOS's other privacy settings back as well, so open Malinois afterwards and
  check that it may use the camera. Charge an armed iPhone from a wall charger or a power bank, not from a computer.
- **An operating system that has been broken into,** or someone with spyware or forensic tools. Malinois can't protect
  against that and doesn't claim to. Keep iOS up to date. The [threat model](SECURITY-REFERENCE.md#threat-model)
  explains what Malinois assumes someone can do, and what each passcode, PIN or account allows.

<a id="what-to-enable-before-leaving-your-phone"></a>

## Set it up

What Malinois promises rests on these settings. Malinois checks that Guided Access is on: Home shows it, and by default
arming requires it. Since 1.17 the arming list also warns when VoiceOver is on and, under Guided Access, AssistiveTouch.
It can't check most of the rest, so look yourself.

**The codes**

- **Set an iPhone passcode.** Without one, a forced restart leaves the phone open, Guided Access gone. The log still
  asks for the Malinois PIN, but neither the log nor the iCloud copy is safe then from someone who holds the phone.
- **Choose a different code each** for the iPhone, Guided Access and Malinois, so that one seen over your shoulder
  doesn't open all three.

**Guided Access,** in iOS Settings → Accessibility, and in its **Session Settings** (Options on iOS 18) as you start it

- **Passcode Settings:** a passcode of its own, and Face ID (or Touch ID) off as a way to end it. Anyone who knows your
  iPhone passcode can add their own face or fingerprint and end Guided Access with it.
- **Side Button off** (Sleep/Wake on some devices): a normal press then doesn't lock the screen and stop monitoring.
- **Volume Buttons off,** in Siren mode and whenever *Alarm on suspected attack* is on: the buttons then can't turn the
  alarm down.
- **Time Limit off, the others at their defaults:** once a time limit runs out, Malinois can't see anything until the
  Guided Access passcode is entered. It then watches again by itself. Malinois is not tested with the others changed.
- **On an iPhone Duo, Close to Lock off:** it locks the phone when it is folded shut, which would end monitoring as a
  Side Button press does. Whether Guided Access stops that has not been tested.

To check or change them later, triple-click while Guided Access is on, enter its passcode, and tap Session Settings
instead of End. If that does nothing on iOS 18, double-click.

**Other settings of iOS**

- **Voice Control and AssistiveTouch off, the other accessibility settings at their defaults,** while armed. Guided
  Access does not switch them all off: Voice Control's command to close an application has been observed to close
  Malinois even under Guided Access, and AssistiveTouch can lock the phone. Many people rely on these features. If you
  do, bear in mind that they work for anyone who picks up the armed phone, too
  ([more](SECURITY-REFERENCE.md#covert-operation)).
- **Require Face ID off for Malinois,** which has its own PIN. Otherwise a phone locked and woken while armed shows
  iOS's Face ID prompt over Malinois, with the siren playing behind it, before you can reach the PIN pad.
- **Screen Time's Deleting Apps on Don't Allow,** behind a Screen Time passcode of its own.
- **Wired accessories on Always Ask or Ask for New Accessories,** on an iPhone with USB-C: iOS Settings → Privacy &
  Security → Wired Accessories. iOS then asks before new wired accessories connect. An iPhone with a Lightning port
  doesn't have this choice.
- **iOS and Malinois up to date before you arm, not after.** Apple has fixed bugs that let a nearby device crash or
  restart an iPhone with no touch, which ends an armed session, or interfere with its alarm. An update of Malinois
  closes it, and nothing is watched until you open it again. On an iPhone you leave armed for days, turn off automatic
  app updates.

**Copies and alerts on your other devices**

- **Verify iCloud access** on each installation, and allow notifications where alerts should arrive: a working iCloud
  connection does not by itself mean that another device can display an alert. Give each device its own Device label in
  Settings.

**To call for help, end Guided Access first.** While Guided Access is on, your iPhone can't call emergency services, and
Crash Detection doesn't work. Don't count on the iPhone's alarm clock either.

## Arm, and wait for calibration

1. **Tap ARM, and keep the phone in your hand.** The screen with Start countdown keeps the phone awake until the
   countdown starts or you cancel. Since 1.18 it goes back to Home after five minutes without a touch, unarmed.
2. **Start Guided Access,** with its Session Settings as above. Don't arm without it: anyone who picks up the phone can
   then leave Malinois and use it ([more](#without-guided-access)).
3. **Tap Start countdown, and stay until the Calibrated card shows.** The countdown and calibration are not live
   monitoring. Monitoring begins when calibration finishes, while the brief card is still visible. If the card is titled
   **Not fully calibrated** (since 1.17), read what it says before you leave.

If Malinois leaves the screen before that, nothing is monitored. Since 1.17 the phone doesn't count as armed then, here
or on your other devices, and the log says "Malinois left the screen before it was armed". If it is back within
the countdown, the countdown goes on. Later, an arm you started stays disarmed: Home says since when nothing was
monitored, and the log has an entry for when Malinois was opened again. Read the log and arm it again.

Don't arm while a wait after wrong PINs runs, since you couldn't disarm either. Since 1.18 the arming screen says how
long it still lasts, and Start countdown asks before it goes on. If Home says that your settings were reset, go through Malinois's
Settings, then arm.

## When you come back

1. **Before typing your PIN,** look at "Armed for" above the pad: it should match how long ago the Calibrated card
   showed.
2. **After disarming,** look at "Last armed" on Home: it should start when that card showed. If it starts later, it isn't
   the armed session you started: the log says whether Malinois was disarmed, interrupted or armed again. If the
   line is missing right after a disarm, read every entry in the Event Log.
3. **Read every Event Log entry since you armed, whatever Home says,** not just the newest or those marked **New**
   (since 1.17): entries such as "Monitoring disarmed" never are, and what someone else has opened no longer is. A
   disarm you didn't make or a wrong PIN means someone tried, even if the phone looks exactly as you left it.
4. **Look at "Last opened" at the top of the log** (since 1.17). If you don't recognize the time, someone else may be
   able to open your log: change the PIN. Someone who has your PIN and changes the iPhone's clock can make this line
   show a wrong time. ([More](#home-and-the-top-of-the-log))
5. **Look at the alerts on your other devices too.**

**"Monitoring interrupted" means that Malinois stopped while armed.** Someone may have
caused it, but so can a crash or a flat battery, so read the entries around it. Don't take "the app was closed or
crashed" as proof that nobody restarted and unlocked the phone.

**If Malinois is gone, that is the sign:** its log went with it. On an iPhone whose storage is full, entries can be
lost; Malinois warns you before you arm, and says so afterwards if it can.

**After a restart, arm Malinois again yourself, with Guided Access.** If it re-arms itself when you open it, that is
without Guided Access.

**Before you put the iPhone down, close a screen that you opened with your PIN,** such as the Event Log or Settings.
Since 1.18 those two also close by themselves after a minute without a touch, though not while a clip plays, Share is
open, or a download or a change in Settings is still under way. Until then anyone who picks up the iPhone can use them.
Test sensors stays open.

Someone who does none of the things in the table at the top, and gets nowhere, may leave no entry.

## What happens when a sensor triggers

The event log helps you review what the phone detected. Depending on your settings,
an event can include the time, triggering sensors, sensor measurements, and a photo
or video. An event and its recording are separate: a sensor can detect activity even
when the camera cannot produce usable footage.

The app first attempts to save an event record. For eligible events, it begins
uploading the small event-details record before camera capture. Photos, videos and
thumbnails follow separately. In 1.9, if a local thumbnail staging write fails, the event details and full media
still attempt their uploads, while the event remains pending for the thumbnail's retry. Another device accepts the
new thumbnail at the same metadata revision without losing evidence already held. This gives the event details a head start; the
[upload reference](SECURITY-REFERENCE.md#evidence-integrity) explains the delivery limits and retry rules.

If another sensor triggers during a capture, its activity can join the same event.
Rapid repeated triggers can be combined into a sustained-activity record, with
further capture attempts at a limited rate. Several triggers therefore do not
necessarily produce several separate rows or videos.

Your response setting controls the normal on-device reaction. Alert, the default,
shows a silent warning. On a new install the warning also shows how to disarm until
your first disarm; after that it never does, so a later intruder is not told. Since 1.8 a
new install's first Start countdown also brings a one-time screen, seen only by the owner
before the countdown, with the hold and, under Guided Access, how to end it (including that
a forced restart ends it); the countdown waits for its "I understand", and the automatic
re-arm after a crash never shows it (ADR 0050). From 1.8.1 the screen holds nothing open: while it
shows the phone may sleep as on Home, and a minute without a touch cancels the arm back to Home with
the screen still due, so a phone set down on it is not left awake and unarmed (ADR 0050, decision
8). Since 1.18 the Event Log has an entry for that, and Home gives the time at which arming
stopped. From 1.8.1 it also has a part on turning Voice
Control off, which Guided Access leaves running; every install sees that part once, updated ones
included. From 1.11, under Guided Access, it also has a part asking to turn Guided Access's Side
Button option off, with which one press locks the screen and stops monitoring; every install sees it
once, at its next arm under Guided Access (ADR 0072). Siren mode uses photos instead of clips so capture does not
take over the audio needed for the alarm. Its optional volume ramp can give you time
to disarm before the alarm reaches full volume.

Since version 1.17 Malinois records when an armed iPhone has had no network for 30 seconds, and **Network back
after…** when it returns. These entries take no photo and send no alert; Home asks you to read the Event Log. A short
loss may not be recorded. Alerts through iCloud can't go out without a network; with iCloud access verified and iCloud
backup on, Malinois sends what it recorded once the network is back. If you want a siren when the network stays gone,
turn on **Alarm on suspected attack** under **Settings → Tripwire Response**. If it sounds, the entry is **Signal loss** instead,
and a router that restarts can set it off too.

Read the log also when a siren has stopped by itself: the iPhone may still have no network.

Calls and Siri can interrupt Malinois or its siren. Guided Access helps, but what it did with them has differed from
test to test.

While armed, Malinois darkens the screen so the iPhone looks switched off. It is still watching. An iPhone that is off
looks the same. To check, press and hold the screen for 5 seconds: if the keypad comes up, it is armed.

Where Malinois keeps the camera ready, the screen is dimmed rather than black, with a red **REC** badge, and iOS shows
its own camera indicator: with **Battery mode** on Auto while the iPhone charges, on Instant always, on Battery saver
not at all.

When a capture fails, look in the event details for a recorded reason (except a clip still recording when
Malinois is closed or the iPhone restarts: it is not attached to its event, and the event gives no reason). The
[detection and camera reference](SECURITY-REFERENCE.md#detection-reliability) explains interruptions and
partial recordings; the [recovery reference](SECURITY-REFERENCE.md#resilience-notes-added-after-red-team-review)
explains when a failed capture gets another attempt. A clip's displayed length is based on the
returned movie rather than just the requested duration.

### Choosing the sensors and the camera

Where somebody near the phone matters, turn Vision on as well as Sound. During any noise Sound hears only what is louder
than that noise, and a steady noise that isn't much louder than the room was leaves no event of its own.

**Understand the camera's power setting.** In Auto mode, charging keeps the camera
ready. On battery, Auto uses a cold camera, which adds startup delay and does not
supply continuous frames to Vision. A live camera displays the REC badge and iOS's
camera indicator. Sound monitoring uses the microphone; iOS shows its microphone indicator, with the
green camera indicator taking precedence while the camera is live. Metering alone
does not save an audio recording.

**For Vision on a phone lying face down, choose Rear, or Auto since 1.16.2, but not Both.** With Both cameras, Vision
watches through the front camera only. On a phone lying face down it then sees only the surface beneath it and never
trips; photos and clips still come from both cameras, on an iPhone that can run them at once. Auto now goes by the
accelerometer. Vision moves to the rear camera a few seconds after the phone is laid face down, also while Portrait
Orientation Lock is on. It doesn't watch while it changes over. Through 1.16, Auto stayed on the front camera while that
lock was on, so Vision, photos and clips all faced the surface, and a hint in Settings suggested Auto or Both. When a
phone lying face down is picked up, Auto films with the rear camera and can miss the face of whoever lifts it; Both
films both sides. The other tripwires keep working. Since 1.17 the arming screen says which camera Vision watches
through: read that line before you leave the phone.

In the iPad's Settings, under Multitasking & Gestures, choose Full Screen Apps before you arm. Malinois is an iPhone
app, and iPadOS can make the camera unavailable to it while other apps share the screen (windowed apps, Stage Manager,
Split View or Slide Over). Each event then says so.

## Your PIN, Guided Access and device authentication

These are separate controls. Knowing one does not make it interchangeable with the
others.

| Control | What it is used for |
|---|---|
| **Malinois PIN** | Disarming, opening Settings and protected app screens, ordinary PIN changes, and arming when it has not been entered for 14 days. |
| **Guided Access passcode** | Ending Apple's restriction that keeps the phone inside Malinois. |
| **Face ID or Touch ID for viewing** | Optional access to the Event Log and Test Sensors. Settings and ordinary disarm remain PIN-only. Since 1.8.1 the unlock is bound to the faces or fingers enrolled when it is turned on (ADR 0056). |
| **iOS device-owner authentication** | Explicit PIN recovery, iCloud verification, turning off account-wide cross-device alerts, and turning off iCloud backup. This may use Face ID, Touch ID or the device passcode. |
| **Apple Account / iCloud access** | The account in which CloudKit stores the cloud copies. Malinois also requires its own installation verification. |

Repeated incorrect Malinois PIN entries cause increasing delays. The failure count
survives closing the app. This can also delay the owner's access after someone else
has guessed incorrectly. The [PIN reference](SECURITY-REFERENCE.md#pin-disarm--evidence-access) explains
storage, recovery and the exact lockout rules.

From 1.6 the PIN pad submits once your PIN's last digit is typed, as the iPhone's passcode
does; each such entry counts as an attempt, exactly like the ✓ it replaces, so the PIN's
length is not secret. After a wrong entry, ✓ returns for the rest of that entry, so a
stored length that is ever wrong cannot keep the real PIN from being entered. New PINs are
4 digits by default, with 6 available; a PIN that is easy to guess draws a warning, and the
setup screen advises a code different from the iPhone passcode and the Guided Access
passcode, so one code learned over a shoulder does not open all three.

On the armed screen, each wrong PIN is recorded in the Event Log and Malinois tries to take a photo. If a wrong PIN was
typed while a photo or clip was being taken, look at that event too: its photo or clip may show who typed.

**While iOS says the screen is being recorded or mirrored, Malinois's PIN keys don't
light up when tapped.** Malinois then says so above the pad and on the arming screen, and
a recording or the mirrored screen shows the dots filling: the PIN's length, not which
keys were tapped. What it cannot hide: a key tapped in the instant a recording starts can
show lit in its first frame; with VoiceOver on, VoiceOver's cursor shows each key it
reads; a camera, or a person watching the hand, sees what the hand does.

From 1.8.1, when the PIN has not been entered correctly for 14 days, or no correct entry is
on record, Home's ARM tap asks for it first, so a forgotten PIN is found before Guided Access
locks the phone in Malinois rather than at the disarm pad. It is PIN only, under the same
lockout, and each PIN typed there and found wrong is on the record, as on every screen that
checks the PIN (the [PIN reference](SECURITY-REFERENCE.md#pin-disarm--evidence-access) says how). The automatic
re-arm after a crash never asks. An install updating to 1.8.1 is asked once at its first ARM.

Reinstalling does not authorize clearing a surviving Malinois PIN. You can use that
PIN to restore local access, or choose **Forgot PIN?** and complete device
authentication before selecting a replacement. Cancellation, backgrounding during
recovery, or a failed save does not complete the reset. Restoring local access does
not separately verify iCloud. Since 1.8.1 a recognised reinstall leaves a status entry in
the new log; the [PIN reference](SECURITY-REFERENCE.md#pin-disarm--evidence-access) says when it is written.

No device passcode means device-authenticated reset is unavailable.

The [detailed threat model](SECURITY-REFERENCE.md#threat-model) explains how credential and client access
affect local and cloud evidence.

### If someone has one of your codes

**Whoever gets past Malinois with one of your codes leaves a sign.** Here is which one, code by code. (Alerts and copies
in iCloud need iCloud access verified and iCloud backup on.)

**If someone may know your PIN, change it and look through Settings before you arm,** since not every change there has
an entry. (The [threat model](SECURITY-REFERENCE.md#threat-model) has the details, as Tier 2, and [Known
limitations](#non-goals--known-limitations) the limits.)

**Your Malinois PIN**

- *You find* "Monitoring disarmed" in the Event Log, and the touch that opened the PIN pad, with a
  photo if one could be taken. Your other devices get an alert. A change of the PIN, and of most settings, has an entry
  too.
- *With it, someone can* disarm Malinois, which stops the watching, open the log, weaken the settings for the next armed
  session, and change the clean-up of old photos and clips in iCloud.
- *What can take the sign away:* a full log or a storage failure. Deleting Malinois takes the entries that hadn't
  uploaded, but then Malinois is gone or its log is empty, and that is the sign.

**Your Guided Access passcode**

- *You find* "Guided Access ended while armed" in the Event Log, with no alert for that alone. Once they left Malinois,
  you find "Monitoring interrupted" too, and your other devices get an alert as they leave. If they closed
  Malinois, both come when it next runs.
- *With it, someone can* leave Malinois and use the iPhone, close or delete Malinois, and delete its iCloud data in iOS
  Settings.
- *What can take the sign away:* the same as with the PIN. Deleting the iCloud data raises no alert, but it leaves the
  entries on the iPhone, and at a later launch Malinois tells you that most copies are gone, and can upload the
  iPhone's own again.

**Your iPhone passcode**

- *You find* Malinois no longer on the screen, or armed for less time than you were away. Once you open it, the log
  says "Monitoring interrupted", and when. What Malinois noticed before the restart
  is in the log too, and was uploaded with its alert if there was time. If they reinstalled Malinois, your other devices' logs
  may get a quiet "reinstalled" entry at their next check, but don't count on it. **If the iPhone restarted while you were away and Face
  ID or Touch ID still unlocks it straight away, somebody has entered its passcode since.** iOS asks for the passcode
  after every restart.
- *With it, someone can* end the armed session with a forced restart and unlock the iPhone, then reinstall Malinois,
  choose a new PIN and verify iCloud access, which opens the copies in iCloud and the switches for alerts and iCloud
  backup.
- *What can take the sign away:* the same as with the PIN. The new PIN and the reinstall raise no alert, but the new log
  says that Malinois was reinstalled.

**Your iCloud account**

- *You find* a notice on Home, and since 1.17 an entry in the Event Log, when at least two, and more than half,
  of either group of copies that Malinois checks are gone. It checks at each launch and, since 1.15, when it comes
  forward, at most once an hour. The iPhone's own records stay: copies from iCloud never replace them, and those that
  iCloud no longer has can go back up.
- *With it, someone can* delete all of Malinois's data in iCloud. A program that iCloud lets write there could also
  alter records or add made-up ones.
- *What you may not see:* a smaller loss, and any loss before the next check. Missing records show a loss, not who
  caused it.

### Without Guided Access

**Use Guided Access.** This is Apple's feature for keeping the phone in one app.
By default Malinois requires it before arming, since 1.18 before the first arm too. You can choose
a one-session exception from the arming screen. That exception does not switch off the saved requirement.
While an arm goes ahead with Guided Access off, under this exception or with the requirement
switched off in Settings, the arming screen, the countdown, "Calibrating sensors…" and the
Calibrated card warn that anyone who picks up the phone can leave Malinois and use it unlocked.
The automatic re-arm, when Malinois opens again after it was closed or the iPhone restarted while armed, also goes
ahead without Guided Access, so the phone is watched again; its countdown shows the same warning. Without Guided
Access, Control Center, Notification Center and Siri can also be opened over the armed screen without leaving
Malinois. Since 1.17 the log says that another screen covered Malinois, and for how long, if iOS reports it. A touch on that
screen is not a Touch trip; the other tripwires keep running.

If Malinois is closed while armed, it re-arms itself the next time it opens, with its countdown. But Malinois stays
disarmed if it has to re-arm itself again too soon, because it was closed and opened again, and Home and the Event Log
say so: a phone closed over and over, or a version that crashes while armed, must not re-arm for ever. It also stays
disarmed if iOS has lost its settings.

## Where events and recordings are stored

Motion, power and touch detection, local capture, the PIN-protected log and the siren work without iCloud. iCloud
evidence storage and alerts on your other iPhones and iPads need verified iCloud access (a paired Apple Watch gets this
iPhone's alerts directly from it), and the Sound and Vision tripwires are off until you turn them on. Malinois is free,
and there is nothing to buy in it. See [What uploads depend on](SECURITY-REFERENCE.md#protection-tiering-free-vs-pro).

**On this device:** the log and saved media use iOS file protection. The local log
has separate limits of **500 incidents**, **100 recent status entries** (such as
arming, disarming and settings changes) made on this phone, **100 status
entries from the owner's other devices** (since 1.13) and, in addition to the 500, **100 incidents
from those devices** (since 1.18). Saved media also has a shared limit of
approximately **2 GB**. Retention can remove records or recordings as these limits
are reached. The [storage reference](SECURITY-REFERENCE.md#evidence-at-rest) explains removal order and
which losses are reported.

There is no individual-event Delete button in Malinois. That UI rule is different
from automatic retention. It also does not prevent deleting the app through iOS;
app deletion removes its local container.

On a full log not every incident of your other devices stays, and one that arrives weeks late can be removed at once. If
an event matters to you, share it: on a full log an event that is only on this iPhone can be removed once you have read
it, before a newer one that iCloud has.

Keep iCloud backup on, so that copies are in iCloud before this iPhone's log is full.

**In iCloud:** event details and thumbnails can be restored, and full
photos or videos can be downloaded from an event's detail screen, subject to account
verification and availability. An event restored from iCloud has no
sensor graphs and can't be shared with the signed ZIP. Cloud copies have a separate retention policy from
the local log.

**If you want to stop uploads:** disarm, then turn **iCloud backup** off in Settings → iCloud (1.7). It is on by default
and can be changed only while disarmed. **An event recorded while it is off is never uploaded,** even after
backup is turned back on or an older version of Malinois is installed over this one. While it is off, this phone's
events raise no iCloud alerts on your other devices, while theirs still arrive here; a paired Apple Watch still gets
this phone's alerts directly from it, without iCloud.

The cloud storage setting can keep full media indefinitely or remove it automatically
after the selected age. Since 1.18 "Free up iCloud space…" is shown with every choice, and
removes older full media when you ask. App cleanup preserves event
details, thumbnails and audit records. Automatic cleanup also trims eligible old
heartbeat trails while keeping each armed session's latest heartbeat. The policy has a
30-day minimum age, with conservative server-time checks; see
[Cloud storage and retention](SECURITY-REFERENCE.md#cloud-cloudkit) for the exact rules and exceptions.

The setting covers the photos and clips from all your devices: if they are set differently, the shortest setting applies
to all of them.

**If you want the evidence in iCloud readable only on your own devices,** turn on **Advanced Data Protection** in your
iCloud settings. Malinois uses encrypted CloudKit fields and media: with Advanced Data Protection on, Apple says they
are protected end to end; without it, Apple's service keys can read them. Even then, record identifiers, types and
server timestamps still reveal activity and timing. See [Encryption and
backups](SECURITY-REFERENCE.md#encryption-and-backups).

The absence of an individual-event Delete button does not make cloud records
immutable. A developer with appropriate container access can inspect and alter their
own private records through Apple's tools; an unrelated developer account does not
by itself grant access to Malinois's container or another person's private data.
See [Cloud access and integrity](SECURITY-REFERENCE.md#cloud-cloudkit).

Until an installation has verified iCloud access, and while iCloud backup is off, Malinois does not upload
evidence to its CloudKit storage.
**Local-only** describes that upload behavior; device backup settings may create
additional copies of local app data.

A backup made on a computer is the same, and the Malinois PIN does not guard it: someone who knows the iPhone's passcode
can back the iPhone up to a computer and read the Event Log, its photos and its clips there.

### Home, and the top of the log

**Before typing your PIN,** look at "Armed for" above the pad: it should match how long ago the Calibrated card showed.
**After disarming,** Home's "Last armed" line should start when that card showed. If it starts later, the armed
session you started ended, or never began, and another followed: someone disarmed and re-armed with your PIN; Malinois
was interrupted and re-armed itself; or someone cancelled your countdown and armed again, or armed again after an
interruption, neither of which needs the PIN unless 14 days have passed since it was last entered. If the line is
missing right after a disarm, read every entry in the Event Log.

Since 1.17 Home says below that line what the log has of the time before: when the first event came, that
monitoring was interrupted, or since when nothing was monitored. Since 1.18 it also says when the last event came,
if the log is whole and that was more than a minute after the first. A line that asks you to read the
Event Log stays until it has been opened. "No events recorded until 14 seconds before the disarm" is about the armed
session in the line above it, so check that one's start first. Someone who knows your PIN can open the
log, and the lines are gone: read the log whatever Home says.

**Since 1.17 the top of the Event Log says when it was last opened before now** (ADR 0124), what came since then, and
how many entries it has, and since 1.18 for how long the log was open, if that was a minute or more and Malinois could
keep it; the first time you open it after the update to 1.17 or a new install, only how many. If you don't recognize the
time, somebody else may be able to open your log: change the PIN, look at who can use Face ID or Touch ID on this iPhone
if you turned that on for the log, and read every entry since you last looked yourself, since what somebody else has
opened no longer says "New" (since 1.18 it does if the log then closed by itself and nobody had touched it). "Unknown"
beside "Last opened" means that it was opened and Malinois cannot say when; treat it the same way unless you know why.
Since 1.18 "Unknown" beside "Since then" means that a part of the log could not be read, and "Nothing on this device"
that Malinois can't vouch for what is in iCloud: there may be entries that you don't see. A time you recognize is no proof
that nobody else opened the log: only the last opening shows, and
it does not say who. An orange row says, once, that entries dropped out of a full log before anybody had read them: this
phone's own and, since 1.18, your other devices'. Malinois puts none of this in an alert, a share or iCloud; the
iPhone's own backups can contain it, as they can the log.

## iCloud verification and recovery

Each installation must verify access to its iCloud account using iOS device-owner
authentication. Choosing a new Malinois PIN, or finding an old PIN in
the Keychain, does not grant this cloud permission. Until verification succeeds,
local monitoring remains available and cloud operations stay paused. If the file that records which iCloud account
this installation is verified for is damaged, or was written by a newer version, Malinois says so in Settings and
uploads nothing. There is no way back inside the app yet: if an update doesn't fix it, only deleting and reinstalling
Malinois turns iCloud backup back on, and that deletes the evidence on this iPhone that is not in iCloud.

Events have different upload states:

| Event state | What it means |
|---|---|
| **Eligible but waiting to upload** | An event associated with the verified account could not upload yet, for example because the phone was offline. It can be retried. |
| **Kept on this device** | The Event Log explains why this event is held separately from ordinary upload retries. Unknown or different account bindings are examples. |
| **Synced** | The upload completed; a file that was removed before it uploaded can be missing. A previous successful upload is not proof that the remote copy still exists today. |

**Home's iCloud row tells you whether you have to do something:**

- **Waiting for iCloud:** nothing to do. This installation is verified and waits, because it is offline or was just
  relaunched. Since 1.17 Settings says the same.
- **It asks you to verify:** do that in Settings. Until then new events are tied to no account, and Malinois won't
  upload them later either. It asks before the first verification, and after another account was seen. If it then says
  that this iPhone is signed in to another iCloud account (since 1.17), sign in to your own again, or verify this one.
- **iCloud needs attention - check iCloud in iOS Settings:** do that. iOS says the account is temporarily unavailable,
  as when an Apple Account needs attention. Since 1.16 the row and the Apple Watch app's screen say so.

Verifying doesn't take over events whose original account is unknown: such an event stays on this device, while a new
event tied to the verified account can be submitted for upload.

Account changes invalidate pending cloud work, and stale results must not be
attached to the local log. Work already accepted by the server cannot be recalled.
The [cloud reference](SECURITY-REFERENCE.md#cloud-cloudkit) describes these checks and the existing
cloud-deletion detection and recovery conditions.

### Alerts on your other devices

**What Malinois noticed is in the Event Log, even if no alert came.** Each entry is written on the iPhone itself, with
no connection needed. An alert needs one, so it can come late or not at all, and some entries never raise one.

**If an alert surprises you, look up the time in the Event Log.** An alert that comes late, for example because the
armed iPhone was offline, shows when it arrived, not when it happened; a "disarmed" alert can even come after the iPhone
was armed again.

**To see how an armed iPhone is doing, look on Home of another device.** Home lists your other armed devices and when
each was last heard from; no alert tells you that one has fallen silent. That is on purpose: the usual cause is an empty
battery, and an iPhone that is off shows nobody anything without its passcode ([ADR
0107](https://github.com/john-comptonemail-com/malinois/blob/main/docs/adr/0107-the-owners-other-armed-devices-on-home-as-it-stands.md)).
One that you have just armed is listed once its arm reaches iCloud: pull Home down to check again.

- **"Not heard from since…": go and look.** It may already have been disarmed. It may also have no power or no
  connection, so this alone doesn't prove tampering, and a sign of life that didn't get through isn't sent later.
- **No longer listed:** it was disarmed or interrupted, or Malinois was reinstalled there. After a restart or a forced quit it stays listed until
  Malinois runs there again and its record of that reaches iCloud.

**If Home says that the alerts are off, and you didn't turn them off,** remove devices that are no longer yours from
your Apple Account, then arm: Malinois tries to turn the alerts on again. Home says so since 1.18, though not every
change is noticed.

**To hear an alert, let it through your Focus:** iOS Settings → Focus → the Focus → Apps, and allow Time Sensitive
notifications. Tamper alerts are Time Sensitive and then get through, Do Not Disturb and Sleep included. Disarm alerts
are not Time Sensitive. Silent mode, the volume and the notification settings count too, so don't rely on hearing one.

- When three tamper alerts come within a minute, the ones after them arrive quietly until two and a half minutes pass
  without one; since 1.15 one sounds again after ten minutes without a sound.
- On a device that is itself arming or armed, with Malinois on screen, an alert shows no banner and plays no sound;
  since 1.16 it waits in Notification Center.

**If an event is missing on another device, open Malinois there,** or read the log on the iPhone where it happened: each
device keeps its own. A device copies the others' events only when Malinois runs on it: when the alert wakes it, if iOS
does, or when you open it. iOS does not wake an app you closed from the app switcher. An event can also reach iCloud
before Malinois has set up the alerts for your other devices there; it then shows in their logs without an alert.

**You can leave Low Power Mode on, since version 1.17.** An armed iPhone sends a heartbeat to iCloud every five minutes,
and since 1.17 it has the priority that evidence and alerts have. An iPhone armed on battery for a night with the mode
on had no gap in its log (iOS 27.3.1). Before 1.17, turn the mode off: it can hold the heartbeats back, and your other
devices then say that the iPhone was not heard from.

<a id="non-goals--known-limitations"></a>

## Known limitations

### Limits to understand

- **The app needs to keep running in the foreground.** If the iPhone locks, or Malinois is suspended or stopped, nothing
  is watched. Guided Access helps keep it on screen.
- **Sensors have thresholds and pauses.** Small or slow changes can be missed. Sound
  pauses for clips that record audio and while the siren uses audio. Vision needs a
  live camera and pauses comparison around capture and recovery. PIN keypresses do not
  count as touch trips.
- **A hand near the phone that doesn't touch or move it leaves no event,** unless Vision or
  Sound notices. The Proximity tripwire was removed in 1.16.2 (ADR 0121); older events, and those
  of a device on an earlier version, still show it.
- **Recording quality depends on the scene and camera.** Darkness, camera coverage,
  startup delay and interruptions can limit the usefulness of a capture.
- **Network loss can delay or prevent off-device preservation.** A connectivity
  warning identifies observed signal loss or failed delivery, not proof of a jammer.
  An ordinary outage can resemble interference.
- **Restart, power loss and iOS failures can end an armed session.** Later interruption records
  depend on the app running again. Automatic re-arming has its own countdown and guards.
- **Some failures have no owner notice.** A longer stop of Sound, Motion or Vision during an armed session leaves a
  status entry, and another when the tripwire works again; so does iCloud out of reach for several minutes while the phone shows a network (with
  iCloud access verified and iCloud backup on). Not every stop does. Since 1.18 more of them do: Sound without readings or Vision without a camera as
  monitoring started, a camera that gives Vision no pictures, and several short stops of Sound or Vision that add up to 30
  seconds. Since 1.16 an alert whose siren could not sound leaves an entry, and since 1.18 so does a siren that
  stops before the alert is over. Other sensor failures can still
  produce neither an event nor a warning. Storage failure can also prevent saving an
  event, and a notification attempt does not guarantee delivery.
- **Something taken off the iPhone, or a safe or locker opened.** Malinois doesn't notice what is taken away.
- **What someone read.** Malinois can't see it. An iPad or a computer on your Apple Account can also show your messages,
  and Malinois watches only this iPhone.
- When the camera starts only for each capture (Battery saver, or Auto on battery), a microphone that could not be
  attached to a clip is not reported, and that clip is silent without a warning.
- **Retention and deletion can remove evidence.** The local and cloud copies have
  different limits and controls; neither should be treated as an indefinite archive. If a photo or clip matters to you, share it: the iPhone's media cap counts a
  file synced to iCloud as one iCloud has, and does not learn which of those iCloud's own clean-up has since deleted, so
  such a file can go as if iCloud still had it.
- On a slow connection a long clip may not upload while its record and thumbnail do.

These are out of scope by design — Malinois does not claim to defend against them:

- **Hardware force-restart.** Holding the buttons to force a restart cannot be
  blocked by any app or by Guided Access. Mitigation, not prevention: the
  early metadata upload is a race, not a guarantee of delivery before shutdown.

- **If the iPhone restarted or switched off while armed, the Event Log shows the stop once you open Malinois:**
  "Monitoring interrupted", since 1.14 with the time monitoring last ran, to within five minutes, and after a restart
  also when the phone started again. If the last entry is "Monitoring armed" but Malinois isn't armed, assume that
  monitoring was interrupted.
  - **When it comes.** After a restart the entry is written once the phone is unlocked, at the latest when you next open
    Malinois, not at the restart. Malinois then also tries to alert your other devices, where alerts are set up.
  - **What can cause it.** An empty battery, heat, or a crash of iOS, which can end Guided Access and Malinois together.
    No app can prevent these, and each can end an armed session without a tripwire firing. The entry tells a
    **device restart** from the app ending, though not with certainty, and not what caused it. Since 1.15 an armed session on battery also leaves an
    entry when the battery is at or below 20% and at or below 10%, as far as iOS reports it while Malinois runs, so you
    can see a low battery before a restart.
  - **Keep iOS up to date.** Apple's iOS updates of 2026 fixed bugs that let a nearby device crash or restart an iPhone
    with no touch.
  - **A hot iPhone has its entries too:** one when iOS's thermal state reaches "serious", and one at "critical",
    uploaded like the others, when iOS supplies the notice in time. Each capture's record carries the thermal state too,
    except the extra photos a flood takes on a timer. Heat never sounds the siren: ambient heat looks like heat that
    someone caused (ADR 0001).
  - **Emergency SOS.** On iOS 26.6 the five-press Emergency SOS under Guided Access froze a phone until a forced
    restart, and that can end monitoring like a forced restart. Handling may trip a sensor first, but neither detection
    nor upload before the freeze is assured.

- **A compromised / jailbroken device.** With code execution, an attacker can read
  the Keychain-protected hash, the on-disk evidence, and app memory. Data Protection
  and PBKDF2 raise the cost but don't stop a rooted attacker.
- **An attacker at the unlocked home screen can delete the app,** and the on-device log
  goes with its container — no credential beyond reaching that screen, no record left. A
  Guided Access passcode holder gets there by ending Guided Access; with Guided Access off,
  so does anyone. Guided Access is the
  control, iOS's Screen Time restriction on deleting apps the belt to it; a cloud copy
  can remain available for restore after reinstall and cloud verification.
- **An attacker who can reach the cloud copy** can delete the off-device evidence from
  the user's CloudKit database — with the iCloud credentials from anywhere, or, on the
  unlocked device itself, from iOS Settings (Manage Account Storage → Delete Data from
  iCloud, no password asked), which a **Guided Access passcode** holder can
  reach once they end Guided Access. There is no immediate deletion alert. Later
  missing-record checks can report loss and requeue eligible retained events after
  account verification. The on-device log is untouched by the cloud deletion, and so
  are copies other devices had already downloaded. The
  **Malinois PIN** does not provide an individual-event delete control. It does open
  Settings, including cleanup of eligible old cloud media and heartbeat trails;
  Malinois's cloud deletion is limited to the owner's retention policy over **old
  full-resolution media and old heartbeat trails**, and to its own empty test records — facts, thumbnails, audit records
  and each armed session's latest beat have no deletion path inside the app, and no event newer than
  **30 days** loses its photo or clip to these cleanup paths, nor is any beat newer than 30 days deleted (an event's
  age is its iCloud record's, so a photo or clip uploaded late for an older event goes with it; server-date-anchored
  policy and floor are enforced inside each deleting call, not the UI; unavailable time defers deletion; since 1.8.2 the automatic
  clean-up asks again before every batch whether the setting still wants it, so Never auto-delete or another period chosen while a pass
  is under way stops what it has not yet sent). So a PIN-holder cannot use "free
  up iCloud space" to destroy the evidence of what they just did. What the PIN defeats is
  narrower — it stops *future* monitoring and silences the response; the GA passcode
  unlocks the single-app restriction. Recorded interruptions and notification
  attempts depend on the app running or being reopened; they cannot block deletion. Detection
  continues during disarm, and Touch cannot be switched off (ADR 0015), so a PIN-holder's
  handling — the hold that reveals the pad — is recorded and starts
  an authorized upload attempt (flagged owner-attributed, not redacted). The armed
  pad attempts to record each wrong PIN, since 1.18 each as an event of its own
  (ADR 0014). Both attempt photography unless the camera was switched off in Settings
  beforehand, which needs the PIN and since 1.4 leaves a record of its own (ADR 0019). And every arm and
  disarm is written to the log as an explicit **"Monitoring
  armed"/"disarmed"** record, so a PIN-holder who turns protection off leaves proof of
  when the app recorded it, provided that record survives retention and storage or
  is successfully uploaded. These timestamps are not proof of an unaltered device clock.
  The one residual gap is *avoidance*, not destruction: a PIN-holder who
  disarms can then snoop with monitoring off — but even then the disarm is
  logged and the re-armed session has a different start time. If the phone
  stays offline and the app is deleted before uploading, the local disarm record is
  lost; a previous cloud arm/heartbeat may be the only remaining indication.
- **No network / jamming at trigger time.** The app attempts to keep evidence locally.
  Eligible evidence is retried after connectivity returns and cloud authorization
  succeeds, and, with *Alarm on suspected attack* on, a suspected blackout triggers the go-loud
  response (see *Signal jamming* in the technical reference) — but if the device is destroyed before the
  jam lifts, the local-only copy doesn't escape. Off-device delivery is the only
  durability; jamming is mitigated, not defeated.
- **Very low light with illumination off.** Stealth-mode shots may be too dark to
  identify a face; the sensor traces still evidence the tamper.
- **A hard crash while covert.** Covert mode forces the *system* screen brightness
  to 0; the app restores it on disarm and on backgrounding, but a crash or an
  out-of-memory kill gives no chance to run that restore, so the device can be left
  dark until the owner raises brightness (or auto-brightness intervenes). Already
  committed evidence can survive, but a crash can interrupt capture, persistence or
  upload. Relaunch attempts automatic re-arm with its guards and countdown (since 1.8.1
  never while a PIN recovery is pending: a backup restored onto another iPhone carries the
  owed re-arm but not the PIN, and the re-arm waits for the recovery to finish); there
  is no monitoring while the app is stopped or during the new countdown/calibration.
- **Siren volume.** iOS gives no app a way to override the hardware volume buttons,
  so whoever has the phone can turn the siren down. The siren's audio settings (`.playAndRecord` in
  Siren mode since 1.8.2, `.playback` otherwise) both play with the silent switch on, and the
  on-screen warning + already-escaped evidence are the deterrents
  that don't depend on audio — but the alarm's loudness itself isn't guaranteed.
  Mitigations shipped: the arming screen says to turn off **Volume Buttons** in Guided Access → Session Settings (Options on iOS 18), so the siren's volume can't be lowered while armed (since 1.18 wherever a siren can sound, before that in Siren mode alone), and warns when the media volume is low (since 1.14 in every mode where a siren can
  sound: Siren mode, or Alarm on suspected attack on, which sounds it on a signal loss in Alert
  and Stealth too), read as arming begins and then each
  second of the countdown, right after the coaching that says to turn it up. Set the volume with the
  slider on the first arming screen, before you start Guided Access: while that is on, the slider can't be moved. Since 1.18
  the warning goes by it. Before 1.18, check the volume in
  Control Center: the warning could stay after you turned the volume up, or be missing while it was low. A volume
  lowered after you tap Start countdown may show no warning; since
  1.15, while armed in such a mode, a volume iOS reports below half (read at the five-minute check,
  at a return to the screen and as an alarm starts, as far as iOS reports it while no sound plays)
  leaves one entry in the log per armed session. Since 1.18 the entry says if, as far as iOS reports it, the volume was at
  half or more when you armed and fell below half later. Home then asks you to read the log, as it does when the volume is
  low and Malinois can't tell whether it was turned down after you armed.
- **Siren route.** Until 1.8.2 the siren played wherever the iPhone's sound went: with headphones,
  AirPods, a Bluetooth speaker, AirPlay or a car connected it played there, not in the room (on the
  owner's iPhone with AirPods, 2026-10-20, and with AirPods connected during an armed session, 2026-10-27).
  Since 1.8.2, in Siren mode it plays from the iPhone's speaker whatever is connected: the recording
  audio setting, with `defaultToSpeaker` and without the Bluetooth and AirPlay options, and the
  speaker asked for at each start and again at any change of route while it plays. Malinois records
  nothing with that setting, but iOS may show its microphone indicator while the siren plays. With
  the microphone permission never answered, starting it asked nothing on the Simulator or on a real
  iPad with 1.8.2's TestFlight build (2026-10-29); an iPhone in that state has not been tried. If
  the setting will not start, the siren plays with the playback one, which goes wherever the sound
  goes. The suspected-attack alarm in Alert and
  Stealth keeps the playback setting. An alarm that plays anywhere but the speaker without the
  speaker setting, or with its speaker request refused, is logged once, naming the output as iOS
  names it; an output connected after an alarm on the playback setting started (the fallback, or Alert and Stealth's) is not, though since 1.15 the first
  audio output iOS reports connected in an armed session leaves an entry naming it as iOS does. AirPlay screen mirroring is an output of the recording setting too; the speaker request is to take the sound off it as well,
  which has not been tested. Disconnect headphones and speakers before you arm: the volume iOS shows is
  theirs then, not the siren's (ADR 0062). Since 1.18 the arming screens ask you to.

- **Power / Cable notices that power comes or goes, not what is at the other end.** If the phone was charging when you
  armed, it trips when power is lost, also when the phone is lifted off a Qi pad, since wireless charging counts as
  connected. If it was on battery, it trips when power is connected, from a computer or forensic tool too. iOS gives
  apps **no** way to tell a charger from a computer, or to see a data connection or what goes over it. So a computer
  connected to a phone that is already charging may leave **no** trip, and a quick swap of the cable can show as one
  trip: charge an armed phone from a wall charger or a power bank, not from a computer.

  On an iPhone with USB-C, set iOS to ask before new wired accessories connect ([where](#set-it-up)). A new wired device
  then can't open a data connection silently: it needs an on-screen Allow, and a computer also needs the device passcode
  ("Trust This Computer"). iOS does not ask again about a computer the phone already trusts. The setting limits what the
  connection can do, not whether Malinois sees it.

Sensor thresholds and calibration reduce nuisance alarms; they also bound detection.
Small or slow movement can stay below a threshold. Motion's jolt bar is learned in the 3 seconds of
calibration: a knock, a bump or a surface that goes on moving can raise it for the armed session, up
to 0.25 g at Medium; since 1.15 the log's arm entry records the bar it learned and, when it was
raised, says Motion was less sensitive. Vision uses sampled pixel changes,
not person recognition, and can miss low-contrast or small scene changes. Its capture
suppression and re-anchoring can absorb a changed scene. Since 1.18, if Vision was watching, the
screen of a Device motion event on the iPhone that recorded it says that the camera may
have faced something else once the iPhone was moved, and that Vision may have missed somebody, unless the event is marked **Right PIN entered**. It also doesn't watch for a few seconds after a light of
Malinois's own goes off: after a lit photo or clip (since 1.17) and, with the front camera, after each warning and just after
monitoring begins (since 1.18). The other tripwires go on. On Auto battery operation,
the cold camera means Vision has no continuous frames; unplugging can change that
coverage during an armed session. Watchdog restarts do not establish complete sensor-health reporting.
These are limits to evaluate, not promises that environmental bypasses are impossible.

- **A slow, level lift.** The motion tripwire fires on a tilt past its threshold or on a jolt above
  the noise floor; a phone lifted slowly, kept level and held by its edges can stay under both.
  That is physics, not a defect: Vision (with the camera running) and the Power tripwire (on a
  charging phone) cover part of it, and Touch only when the screen is touched.
- **Rare combinations are stated, not handled one by one (1.14).** Some failures need several
  unlikely things at once. By kind:
  - *A stop at the wrong moment.* A power loss, a forced restart or the app closing between two
    writes can lose a record's latest change, a notice that was due or an upload's report. The
    next launch recovers what it can, and records the interruption if an armed session was running.
  - *A full disk or a full iCloud.* A record or its photos may not be saved, or not uploaded.
    Home and the arming screen say so where Malinois can tell: a full iCloud, checked with
    a tiny save when you tap ARM (1.15), or met by an upload's record, a test alert, a status entry or a
    heartbeat; a photo or clip that iCloud refuses is reported as a refused upload (1.15).
    If that save fails while the list is still on the screen, the list says so: it names a full iCloud, a missing
    network or a problem with the account, and since 1.18 it says **The iCloud check failed** for anything else. A
    refusal that shows iCloud's encrypted data was reset also starts the usual re-upload, and Home says so.
    Since 1.15 Malinois uploads an armed session's full photos and clips up to about 1 GB: an event already being
    recorded when that is reached goes up whole. Past that, its events, thumbnails and alerts still go, but Malinois
    does not upload those full files, then or later, except a wrong PIN's photo (since 1.18), and the Event Log says so once per armed session where its new
    events go to the verified iCloud account (since 1.16), and each such event's badge reads **Record synced** in grey
    once its record is in iCloud, on every device, a thumbnail, when the capture made one, following with a later update
    of the record (one still waiting or failed reads as any other), and the event's screen says so once the
    record names its capture; they remain on the iPhone, in its own backups where those are on, and can be shared from
    the Event Log. Several armed sessions can still fill iCloud. Since 1.17 the same badge is also on events that came
    from iCloud, and on one whose photo or clip the size limit removed before it was known to be in iCloud (since 1.18
    also where it removed the file of one of two cameras); there it says only that the record is in iCloud.
    On a full disk, or after a power cut just after a save the iPhone could not confirm, Malinois's record of which
    iCloud account it last heard may not reach storage. After the relaunch, until iCloud names an account again, new
    events can then go to the previously verified account if it returns, or stay on the iPhone for good (1.16).
    Don't rely on a full iPhone: make room before you arm. Before 1.18 a new event was not uploaded from a full iPhone, and
    no alert for it went through iCloud. Since 1.18 both are tried while Malinois is running, and the iPhone still tries to
    send its own alert to its paired Apple Watch. If Malinois closes before such an event has gone out, don't count on its being
    sent: if it was saved, it is on this iPhone only, and if it was not, it is lost. At the next start Home
    and the Event Log say that entries may be missing, if the iPhone had room to note it. The arming list warns when less than
    1 GB is free, and since 1.17 an entry on this iPhone says when it falls below that while armed.
  - *Damaged or edited files.* A log that cannot be read completely is set aside, and since 1.18
    the records that can be read are copied into the new log; settings that cannot be read, or since 1.18 are gone, are
    reset; and a journal that cannot be read is left as it is. Each time Home says so.
    Before you delete a set-aside log, check that the Event Log has the records you need.
    An edit that still reads correctly, such as a changed backup
    restored to the phone, may go unnoticed on the phone; signed records can be checked with the
    Mac verifier. A record restored without the photo it names, from an edited backup or one made while the photo was
    saved or removed, still counts as having it: its screen offers no download of it, and an ordinary one past its armed
    session's allowance then goes with the records waiting to upload at the event limit, so an older one of those goes
    first (1.16).
  - *Quick changes across devices and the network.* A connection lost and back within a moment,
    an iCloud account changed part-way, or two devices acting at once can leave a screen out of
    date until its next check, Home's list of other armed devices among them. Account checks that
    cross during an account switch can leave the wrong decision in place, tying new events to the
    previously verified account or leaving one of its events only on the iPhone, until a later check
    corrects it or the owner verifies; a restart does not end it. Just after a restart, before the
    phone's protected files can be read, an event recorded then is tied to the account Malinois had
    on record only if backup was known to be on, no other account was on record, and Malinois was
    still running when the files could be read; otherwise it stays on the iPhone. An account named in
    that moment counts only if Malinois is still running once the files can be read (1.16). If another account is
    verified while the automatic clean-up of iCloud runs, its Event Log entry, about the first account's deletions, is
    written under the second.
  - *Clocks.* Records carry the phone's own time, so a clock set back can put their times out of order.

## Evidence someone else can check

Since 1.10 the iPhone signs its event records, so someone you share an event with can
check that it has not changed since the phone signed it. The key is made in the phone's
Secure Enclave and never leaves it; Apple's App Attest service certifies that it belongs
to Malinois on a genuine iPhone. Malinois asks for that certification at launch, which
needs a network connection once; after a restore from a backup or a move to a new iPhone,
it asks again the first time the phone signs a record or shares one; if Apple can't be reached then, it asks when
Malinois next comes to the front. After such a move, arm and disarm once with a connection, then leave Malinois and
open it again, before you rely on signed evidence. What is still in the log is then signed, beginning at the next entry.
(Before 1.18 it did not always ask, so after such a move everything could stay unsigned.) If Home says that new events
aren't signed yet, connect to the internet and open Malinois again (since 1.18). Records the log held
when the first certification was asked for are never signed, even if they change later.
If the phone has no network then, Malinois asks again each time it comes back to the front, not
while it stays on screen. What it records until Apple answers is then signed as it stands in the log
(before 1.18 it stayed unsigned). If the Event Log says that Malinois has a new signing
key, and you neither moved to a new iPhone nor restored a backup, someone may have restored this iPhone (since 1.18).

Once there is a key, each record written since that first request is signed whenever its content
changes, for example when a photo or clip is attached. The signatures are kept in a file of their own
beside the event log: signing never rewrites a record, and a failure to sign leaves the
record unsigned, never lost. The phone also keeps the list of the keys it has had in its
Keychain, for this iPhone only, where an edited backup cannot change it (a backup restored
to this iPhone brings the list back as it was when the backup was made): if a backup restored to it
has lost an earlier key's signatures, the next key still says which key it follows, which every
later bundle then shows, and the event log says "Signatures this iPhone made earlier are missing".
The log doesn't notice every such loss; the check of a ZIP can show more. If the backup kept the
earlier keys and lost only the last one, the check of
every later ZIP also reports the earlier keys as cut off from the export's key. If someone
edits a backup to add a key to the signature file, that key never joins the list, so the
phone's next key never follows it, and the check of every later ZIP reports it as a
problem. This holds as long as the list already has at least one of this iPhone's keys;
the limits below cover the cases where it has none.

The log removes records when it is full (the storage section gives the order), and the phone signs a statement naming
the signatures that went with them. Its list of what the limit removed is checked with a
key only this iPhone can use, so an edited backup cannot add to it. If a record whose
signatures the phone still has ever leaves the log any other way, the phone signs a
statement saying so, keeps the record's signatures, and adds a line to the event log: "A signed record from Oct 14,
9:03 PM is no longer in the log. Later checks of evidence from this iPhone will report it".

When you share a signed event, Share adds one more file: a ZIP named "Malinois evidence"
with the event's date and time. It adds it once the phone has checked its signatures
against the event log it read, and while the event's record, photos, clips and traces are the ones
the phone last signed (a change is signed a moment after it is saved); if the log could not
be read, Share leaves the ZIP out, and Home says why; if the signature file could not be,
Share leaves it out too. After a restore from a backup or a
move to a new iPhone, Share leaves the ZIP out until Apple has certified the phone's new
key, which needs a network connection. Since 1.12, if the ZIP is not ready within a minute of
your picking where to send it, the share goes on without it. After a share of an event of this iPhone's that went
without the ZIP, the event's screen says so, since 1.18 also where the event was never signed, except after Copy,
Save Image or Save Video, Print and the like, which never take the ZIP and after which nothing is said. It contains the event's record as signed, at each revision; the
status entries of the armed session it belongs to: since 1.14 every entry Malinois writes names its
armed session, or none, and the ZIP shows the entries that name the same session as the event, from
its arming to its disarming or, after a forced restart, to the next launch's record of the
interruption; an entry that names none comes alone, and so does an entry for anything that happens
while Malinois is not armed; the entries of a set-aside log's Delete, of iCloud space freed by hand or, since 1.15, by
the automatic clean-up, and of the evidence signer come alone whenever they are written; since 1.17 the entry on less
than 1 GB of storage left is in no event's ZIP, except as its fingerprint. Entries made before 1.14
name nothing, and for those the ZIP goes by the log's order: from the arming before the entry to the
disarming after it or, without one, to the next arming or the first entry Malinois writes only while
disarmed, such as a PIN change, or else to the last entry made before 1.14; an entry made while
disarmed after such a session can come with it. The ZIP also contains the event's photos, clips and
sensor traces, and the frame Vision was comparing against when it tripped on a slow change;
Apple's certification of the key; the phone's statements about records that left the log
and about signatures it made and did not keep; and the rest of your log only as
fingerprints of what was signed, so its content stays
private (the fingerprints do show how many signatures the phone made and, from iOS 27, the
app's version at each). Since 1.15 each statement about records the limit removed also names the earlier ones, which
then leave the phone's file, so a ZIP shows at most one such statement (more only if the phone could not rewrite that
file, as on a full disk), and its time is when the phone signed it: at a removal or, the first time after the update, at
the share itself. Statements about records that left the log in another way, and about signatures it made and did not
keep, carry the times they were made.
Making it adds one signature, of the moment it was exported, which
also lists everything the ZIP shows in full (and, when that signature shows the phone made
one it did not keep, a statement naming it and a second export signature; if that statement
cannot be made then, Share leaves the ZIP out, and the next share names the gap first). The first share after the update
to 1.15 can add one more signature before it: the statement that replaces the earlier ones about records the limit
removed.

Anyone with a Mac can check it with Malinois's verifier, built from this repository (README,
"Checking an evidence bundle"). Build it from the newest release: an older verifier can print PASS
where this one doesn't. Since 1.15 the check also prints the shared record as a revision
signed it: when it began and ended by the phone's clock, what tripped or what kind of entry it is,
and whether it carries the "Right PIN entered" mark, called "You (disarm)" before 1.18 (recorded while
the phone was being disarmed, and the correct PIN followed); a fact the record lacks is printed as
lacking. Since 1.18 it also says what an earlier signed revision in the same ZIP said otherwise, and
when the event began long before its signing key: before Apple's certificate for that key was valid and,
by the iPhone's clock, more than a day before the key was made. Ask the sender about either.
A check that passes shows:

- that each signature was made by a key Apple certified for Malinois;
- that the record, and each photo, clip and trace in the ZIP, is byte for byte what was
  signed;
- that the ZIP accounts for every counter of the export's key up to the export: shown
  in the ZIP, named by the phone as removed by the log's size limit, or named by it as made
  and not kept, so no later version of the record signed with that key was left out, unless
  it is among those the phone names;
- that the ZIP shows in full exactly what the export lists, from the export's key and the
  keys it follows alone;
- that while it used the export's key, the phone never said a signed record left its log
  other than by the log's size limit.

The last three rest on the counters, so they say less at a counter the phone's count went
back over (below).

Settings shows the phone's current signing key (its first eight characters, and the whole ID to
copy). An owner can give the whole ID to a recipient before sending anything, and the recipient
compares all 64 characters with the key that the check prints under THE EXPORT (since 1.18; an
earlier verifier prints only eight). A different key means the ZIP was
signed under another key: an earlier or a later key of the same iPhone (a restore or a reinstall
makes a new one), another iPhone's, or someone else's.

It cannot show:

- that the phone's clock was right: every time in the bundle is the phone's;
- what an event means: a recording shows what the camera saw, not who was there or why;
- whether a record ever left the phone: nothing in a ZIP says whether it reached iCloud or
  anywhere else;
- that the status entries it includes are all of the armed session's: the phone picks them
  from its log at the share, and some can be missing;
- what other events the phone recorded, before or after this one: ask whoever sent it;
- which iPhone made the ZIP, or whose: any copy of Malinois on any iPhone signs the same
  way, so a check ties a ZIP to a key, not to a person or a phone;
- that the phone was not compromised: App Attest is Apple's check against that, not a
  guarantee;
- that P-256 itself still holds: App Attest signs with this kind of signature and has offered
  no other so far, and NIST, the US standards agency, has recommended moving off it since
  December 30, 2026. If a ZIP matters, keep it as you received it and note the date;
- that the app that signed was the one on the App Store: a build that Malinois's developer
  makes, for TestFlight or for development, can sign whatever it is made to, and a ZIP from a
  TestFlight build passes. Since 1.18 a ZIP gets MADE WITH A DEVELOPMENT COPY in place of PASS,
  with exit status 4, if it has a key of Apple's development environment or, from iOS 27, a key
  or signature of a build of another kind on Apple's list than the App Store's or TestFlight's;
  an earlier verifier prints PASS. The KEYS part names each key's Apple environment, and from
  iOS 27 the kind of build (App Store, TestFlight, development, or Apple's number for another);
- anything about events recorded before the key was certified, or on another device;
- that the phone recorded everything it signed: records someone adds to an edited backup
  before restoring it are signed like the phone's own, and so is a record they change after
  taking out its signatures, if those were the last the key made (the restore shows as a
  new key, below);
- what an earlier key signed after its last signature in the ZIP: after a restore from a
  backup the phone signs with a new key, and a restore can take the newest records off
  the phone (the verifier says when a key follows an earlier one);
- what a backup edited and restored onto another iPhone, or a backup made before 1.10,
  took out of the signature file: the list of keys that shows it on the first iPhone does
  not move to another iPhone, and an older backup has none, so there a key the edit put
  in can be the one the next key follows;
- that a key which follows an earlier one was made on the same iPhone: a key only says what
  it follows, and every ZIP contains what it takes to say it. With a key's certification from a
  ZIP in an edited backup, an iPhone where Malinois has never run makes its first key follow
  that key, and with a record's signatures too, it can sign a later version of that record.
  A check reports this as it reports a restore;
- any key the phone made after a backup was taken, once that backup is restored to the
  same iPhone: the list comes back as it was then, so it names no later key, and nothing
  shows that key was ever there;
- that the size limit removed a record the phone says it removed: someone who can restore
  an edited backup can fill the log with made-up records until the limit removes the one
  they want, with every older one; once the log is full, they can also move a record to
  the end of the log, or mark an incident as part of a flood or as backed up to iCloud, so
  that the limit removes it before older ones; and someone who can restore edited backups
  more than once can reuse an old list of what the limit removed, for a record the limit
  had removed before and that came back. Since 1.18 the check says when a later key, and not the
  key itself, named them as removed;
- that every signature at a counter the count went back over is in the ZIP: a check sees the
  counters, not how many times each was given out, and an export names statements by their
  counters. A statement taken out there, or cut down to its fingerprint, leaves no gap, even
  one the export means to show or one saying a record left the log, and with one of the two
  gone nothing shows the count went back. From 1.11 the phone keeps no counter twice, so only
  a key that signed on an earlier build can have one;
- that a signature the phone says it made and did not keep was lost that way: the check
  takes the phone's signed word for it, as it does for the size limit.

If the phone stops in the instant after making a signature (a crash, a forced restart, a
flat battery), that signature is never kept. Since 1.11, where that leaves a gap, the phone
notices it the next time it signs with the same key and signs a statement naming it, and a
check reports those signatures as made by App Attest and not kept by the phone, not as a
problem. A stop that also takes the count back, as a forced restart can, leaves no gap: the
counter is given out again, and nothing names the signature lost there. If the phone cannot
save a signature (a full disk), it keeps it and saves it first the next time it signs, so
only a stop leaves a gap. Where the phone can no longer name the gap, a check still reports
a problem no one caused: a signature missing on a key the phone no longer
uses (after a restore from a backup), or in a ZIP that 1.10 made, just as it would report a
signature someone removed. A ZIP with such a statement in it needs the verifier from 1.11
or later: 1.10's says it is in another format.

A forced restart can also take App Attest's count back, so that it gives out counters it has
already used, though their signatures were kept. Since 1.11 the phone throws such a signature
away and asks again until the count is past what it has kept, so it keeps no counter twice. A
phone that kept one twice before that still shows it in every later ZIP of that key: a check
reports the two signatures as information, not as a problem. 1.10's verifier reports a
problem.

The bundle's README is not signed, and neither is a comment in the ZIP: get the verifier from this
repository, not from a link that came with a bundle. Never pass `--root` a file that came with a bundle: the verifier then
checks against that file's root, not Apple's, and reports NOT CHECKED AGAINST APPLE in place
of PASS, with exit status 3. Don't rely on a ZIP whose check ended with
status 2: it says nothing for or against the ZIP. If macOS gave no answer about certificates, run the check again from the
Terminal app.

The verifier's exit status is 0 for PASS, 1 for problems, 2 when nothing was checked, 3 for NOT
CHECKED AGAINST APPLE and 4 for MADE WITH A DEVELOPMENT COPY. A script should take only 0 as a pass.
Since 1.18 a check that has not ended after 30 minutes stops and says that nothing was checked: do
not rely on that bundle.

<a id="reporting"></a>
<a id="reporting-a-vulnerability"></a>

## Report a security issue

Report it privately, either way:

- **On GitHub:** **Report a vulnerability**, on the public repository's
  [Security tab](https://github.com/john-comptonemail-com/malinois/security). Only you
  and the developer see the report.
- **By email:** **support@comptonemail.com**.

Please don't put security details in a public issue. If Malinois missed something that it
should have noticed or recorded, report that privately too: it may be a way past it.
Include the app and iOS versions, the steps that reproduce the problem, what you expected,
and what happened instead. Name relevant source files if you know them; you do not need to
read code to report a problem.

You will get a reply within 7 days. Confirmed problems are fixed in an App Store update,
and this repository mirrors the source for each release since 1.2. Malinois is a
one-person project and has no bug bounty.

<a id="reported-from-outside"></a>

## Other reviews by AI models

No person from outside has reviewed Malinois's code or its security.

- [Other reviews by AI models](reviews/README.md#other-reviews-by-ai-models)

<a id="defenses"></a>

## Technical reference

- <a id="the-model-on-one-page"></a>[Detailed overview and protection boundaries](SECURITY-REFERENCE.md#the-model-on-one-page)
- <a id="threat-model"></a>[Threat model and credentials](SECURITY-REFERENCE.md#threat-model)
- <a id="protection-tiering-free-vs-pro"></a>[What uploads depend on](SECURITY-REFERENCE.md#protection-tiering-free-vs-pro)
- <a id="pin-disarm--evidence-access"></a>[PIN (disarm + evidence access)](SECURITY-REFERENCE.md#pin-disarm--evidence-access)
- <a id="evidence-integrity"></a>[Evidence integrity](SECURITY-REFERENCE.md#evidence-integrity)
- <a id="evidence-at-rest"></a>[Evidence at rest](SECURITY-REFERENCE.md#evidence-at-rest)
- <a id="detection-reliability"></a>[Detection reliability](SECURITY-REFERENCE.md#detection-reliability)
- <a id="environmental-attacks-the-trigger-pattern-is-a-signal"></a>[Environmental attacks (the trigger pattern is a signal)](SECURITY-REFERENCE.md#environmental-attacks-the-trigger-pattern-is-a-signal)
- <a id="signal-jamming--exfiltration-blackout"></a>[Signal jamming / exfiltration blackout](SECURITY-REFERENCE.md#signal-jamming--exfiltration-blackout)
- <a id="cloud-cloudkit"></a>[Cloud (CloudKit)](SECURITY-REFERENCE.md#cloud-cloudkit)
- <a id="encryption-and-backups"></a>[Encryption and backups](SECURITY-REFERENCE.md#encryption-and-backups)
- <a id="covert-operation"></a>[Covert operation](SECURITY-REFERENCE.md#covert-operation)
- <a id="resilience-notes-added-after-red-team-review"></a>[Resilience notes (added after an adversarial review by an AI model)](SECURITY-REFERENCE.md#resilience-notes-added-after-red-team-review)
- <a id="build-hygiene-not-a-runtime-property"></a>[Build hygiene (not a runtime property)](SECURITY-REFERENCE.md#build-hygiene-not-a-runtime-property)
