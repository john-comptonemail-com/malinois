# Security and privacy — Malinois

<a id="security-model--malinois"></a>

This document describes **Malinois 1.17 (99)**. Start with the practical guide below.
The [technical reference](#technical-reference) contains the implementation details
and design rationale for security reviewers and maintainers.

Malinois requires iOS 18 or later (since 1.9); its Apple Watch companion still requires watchOS 10 or later.

Use Malinois only on your own device. It is intended to help you notice and record
someone handling your unattended phone, not to monitor other people without their
knowledge.

<a id="contents"></a>

## Start here

- [What Malinois is designed to protect](#what-malinois-is-designed-to-protect)
- [What to enable before leaving your phone](#what-to-enable-before-leaving-your-phone)
- [When you come back](#when-you-come-back)
- [What happens when a sensor triggers](#what-happens-when-a-sensor-triggers)
- [Your PIN, Guided Access and device authentication](#your-pin-guided-access-and-device-authentication)
- [Where events and recordings are stored](#where-events-and-recordings-are-stored)
- [iCloud verification and recovery](#icloud-verification-and-recovery)
- [Evidence someone else can check](#evidence-someone-else-can-check)
- [Limits to understand](#limits-to-understand)
- [Report a security issue](#report-a-security-issue)
- [Other reviews by AI models](#reported-from-outside)
- [Technical reference](#technical-reference)

## What Malinois is designed to protect

Malinois is designed for an unattended, unlocked iPhone that someone might pick up,
unplug, move or otherwise disturb. Enabled sensors can trigger an event, a camera
capture attempt and the response you selected.

The event log helps you review what the phone detected. Depending on your settings,
an event can include the time, triggering sensors, sensor measurements, and a photo
or video. An event and its recording are separate: a sensor can detect activity even
when the camera cannot produce usable footage.

Motion, power and touch detection, local capture, the PIN-protected
log and the siren work without iCloud. iCloud evidence storage and cross-device
alerts need verified iCloud access, and the Sound and Vision tripwires are off until you turn them on.
Malinois is free, and there is nothing to buy in it. See [What uploads depend on](#protection-tiering-free-vs-pro).

The app's intended use is distinct from protection against a compromised operating
system. The [threat model](#threat-model) describes the assumed attacker capabilities
and the boundaries attached to each credential.

## What to enable before leaving your phone

**Use Guided Access.** This is Apple's feature for keeping the phone in one app.
Malinois normally requires it before arming. The first arm on a fresh installation
has an automatic one-session exception; you can also choose a one-session exception
from the arming screen. That exception does not switch off the saved requirement.
While an arm goes ahead with Guided Access off, under this exception or with the requirement
switched off in Settings, the arming screen, the countdown, "Calibrating sensors…" and the
Calibrated card warn that anyone who picks up the phone can leave Malinois and use it unlocked.
The automatic re-arm, when Malinois opens again after it was closed or the iPhone restarted while armed, also goes
ahead without Guided Access, so the phone is watched again; its countdown shows the same warning. Without Guided
Access, Control Center, Notification Center and Siri can also be opened over the armed screen without leaving
Malinois. Since 1.17 the log normally says that another screen covered Malinois, and for how long. A touch on that
screen is not a Touch trip; the other tripwires keep running.

In Guided Access options, disable the Side Button (called Sleep/Wake on some devices)
so a normal button press does not lock the screen and suspend monitoring. In Siren
mode, disable Volume Buttons too. Leave its other options at their defaults: Malinois is not
tested with them changed. Keep Time Limit off: once it runs out, Malinois can't see anything until the Guided Access
passcode is entered. It then watches again by itself. On an iPhone Duo, turn **Close to Lock** off: it locks the phone when it is
folded shut, and whether Guided Access stops it, which would otherwise end monitoring as a Side Button
press does, has not been tested. In Guided Access's Passcode Settings, give it a passcode of its own and leave Face ID
(or Touch ID) off as a way to end it: anyone who knows your iPhone passcode can add their
own face or fingerprint and end Guided Access with it. Malinois has its own PIN, so leave
iOS's Require Face ID off for it. With it on, a phone locked and woken while armed shows
iOS's Face ID prompt over Malinois, with the siren playing behind it, before you can
reach the PIN pad.

**Leave the other accessibility settings at their defaults.** For the strongest protection,
leave accessibility settings other than Guided Access at their defaults while Malinois is
armed. Guided Access does not
switch them all off: Voice Control's command to close an application has been observed to
close Malinois even under Guided Access, and AssistiveTouch can lock the phone. If you rely
on these features, [Covert operation](#covert-operation) says more.

**Keep iOS up to date.** Some of Apple's fixes close ways around what Malinois relies on: bugs that
let a nearby device crash or restart an iPhone with no touch, which ends an armed session, or
interfere with its alarm.

**Update Malinois before you arm, not after.** An update closes Malinois, and nothing is watched until you
open it again. On an iPhone you leave armed for days, turn off automatic app updates.

**Turn Low Power Mode off on the iPhone you arm.** With iCloud access verified and iCloud backup on, an armed
iPhone sends a heartbeat to iCloud every five minutes, and Low Power Mode can hold it back. Your other devices then say that the
iPhone was not heard from, which looks the same as an iPhone someone has silenced, and its own Event
Log can say "iCloud unreachable while armed". Since 1.17 heartbeats have the priority that evidence and
alerts have. We haven't measured on an iPhone whether that is enough, so keep the mode off.

**Know which settings Malinois can check.** It checks that Guided Access is on: Home
shows it, and by default arming requires it. Since 1.17 the arming list also warns when
VoiceOver is on and, under Guided Access, AssistiveTouch. It can't check most of the rest,
so these are up to you: Guided Access's own passcode, with Face ID or Touch ID off for ending it;
its Side Button option off (and Volume Buttons off in Siren mode), its other options at their defaults; on an iPhone
Duo, Close to Lock off; the other accessibility settings at their defaults, Voice Control off
among them; Screen Time's **Deleting Apps** set to **Don't Allow**, behind
a Screen Time passcode of its own; and iOS set to ask before new wired accessories
connect.

**Choose the sensors, camera and response you need.** Wait for the countdown and
calibration to finish. Monitoring begins when calibration finishes, including while
the brief calibration-complete screen is still visible. The earlier countdown and
calibration are not live monitoring.

**Check cloud and notification status separately.** For the cloud features, complete
iCloud verification on the installation. A device receiving alerts needs notification
permission. A working cloud connection does not by itself mean that another device
can display an alert.

**Understand the camera's power setting.** In Auto mode, charging keeps the camera
ready. On battery, Auto uses a cold camera, which adds startup delay and does not
supply continuous frames to Vision. A live camera displays the REC badge and iOS's
camera indicator. Sound monitoring uses the microphone; iOS shows its microphone indicator, with the
green camera indicator taking precedence while the camera is live. Metering alone
does not save an audio recording.

**For Vision on a phone lying face down, choose Rear, or Auto since 1.16.2, but not Both.** With Both
cameras, Vision watches through the front camera only. On a phone lying face down it then sees only
the surface beneath it and never trips; photos and clips still come from both cameras. Auto now goes
by the accelerometer. Vision moves to the rear camera a few seconds after the phone is laid face
down, also while Portrait Orientation Lock is on. It doesn't watch while it changes over. Through
1.16, Auto stayed on the front camera while that lock was on, so Vision, photos and clips all faced
the surface, and a hint in Settings suggested Auto or Both. When a phone lying face down is picked
up, Auto films with the rear camera and can miss the face of whoever lifts it; Both films both
sides. The other tripwires keep working. Since 1.17 the arming screen says which camera Vision
watches through: read that line before you leave the phone.

## When you come back

**Before typing your PIN,** look at "Armed for" above the pad: it should match how long
ago the countdown ended. **After disarming,** Home's "Last armed" line should start when
the countdown ended. If it starts later, the armed session you started ended and another began: someone
disarmed and re-armed with your PIN; Malinois was interrupted and re-armed itself; or someone
cancelled your countdown and armed again, or armed again after an interruption, neither of which
needs the PIN unless 14 days have passed since it was last entered. If the line is missing right
after a disarm, read every entry in the Event Log.

Since 1.17 Home says below that line what the log has of the time before: when the first event came, that
monitoring was interrupted, or since when nothing was monitored. These lines normally stay until the
Event Log has been opened. "No events recorded until 14 seconds before the disarm" is about the armed
session in the line above it, so check that one's start first. Someone who knows your PIN can open the
log, and the lines are gone: read the log whatever Home says.

**Then read every Event Log entry since you armed,** not just the newest or those marked **New** (since 1.17):
entries such as "Monitoring disarmed" never are. A disarm you
didn't make or a wrong PIN means someone tried, even if the phone looks exactly as you
left it. "Monitoring interrupted" means Malinois stopped while armed, and the entry
normally says how: someone may have caused it, but so can a crash or a flat battery, so
read the
entries around it. Since 1.17, look at **Last opened** at the top as well: a time you
don't recognize can mean that somebody else has read the log. Someone who has your PIN and changes the
iPhone's clock can make this line show a wrong time. Look at the alerts on your other devices
too.

## What happens when a sensor triggers

The app first attempts to save an event record. For eligible events, it begins
uploading the small event-details record before camera capture. Photos, videos and
thumbnails follow separately. In 1.9, if a local thumbnail staging write fails, the event details and full media
still attempt their uploads, while the event remains pending for the thumbnail's retry. Another device accepts the
new thumbnail at the same metadata revision without losing evidence already held. This gives the event details a head start; the
[upload reference](#evidence-integrity) explains the delivery limits and retry rules.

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
8). From 1.8.1 it also has a part on turning Voice
Control off, which Guided Access leaves running; every install sees that part once, updated ones
included. From 1.11, under Guided Access, it also has a part asking to turn Guided Access's Side
Button option off, with which one press locks the screen and stops monitoring; every install sees it
once, at its next arm under Guided Access (ADR 0072). Siren mode uses photos instead of clips so capture does not
take over the audio needed for the alarm. Its optional volume ramp can give you time
to disarm before the alarm reaches full volume.

When a capture fails, look in the event details for a recorded reason (except a clip still recording when
Malinois is closed or the iPhone restarts: it is not attached to its event, and the event gives no reason). The
[detection and camera reference](#detection-reliability) explains interruptions and
partial recordings; the [recovery reference](#resilience-notes-added-after-red-team-review)
explains when a failed capture gets another attempt. A clip's displayed length is based on the
returned movie rather than just the requested duration.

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
has guessed incorrectly. The [PIN reference](#pin-disarm--evidence-access) explains
storage, recovery and the exact lockout rules.

From 1.6 the PIN pad submits once your PIN's last digit is typed, as the iPhone's passcode
does; each such entry counts as an attempt, exactly like the ✓ it replaces, so the PIN's
length is not secret. After a wrong entry, ✓ returns for the rest of that entry, so a
stored length that is ever wrong cannot keep the real PIN from being entered. New PINs are
4 digits by default, with 6 available; a PIN that is easy to guess draws a warning, and the
setup screen advises a code different from the iPhone passcode and the Guided Access
passcode, so one code learned over a shoulder does not open all three.

From 1.8.1, when the PIN has not been entered correctly for 14 days, or no correct entry is
on record, Home's ARM tap asks for it first, so a forgotten PIN is found before Guided Access
locks the phone in Malinois rather than at the disarm pad. It is PIN only, under the same
lockout, and each PIN typed there and found wrong is on the record, as on every screen that
checks the PIN (the [PIN reference](#pin-disarm--evidence-access) says how). The automatic
re-arm after a crash never asks. An install updating to 1.8.1 is asked once at its first ARM.

Reinstalling does not authorize clearing a surviving Malinois PIN. You can use that
PIN to restore local access, or choose **Forgot PIN?** and complete device
authentication before selecting a replacement. Cancellation, backgrounding during
recovery, or a failed save does not complete the reset. Restoring local access does
not separately verify iCloud. Since 1.8.1 a recognised reinstall leaves a status entry in
the new log; the [PIN reference](#pin-disarm--evidence-access) says when it is written.

The [detailed threat model](#threat-model) explains how credential and client access
affect local and cloud evidence.

## Where events and recordings are stored

**On this device:** the log and saved media use iOS file protection. The local log
has separate limits of **500 incidents**, **100 recent status entries** (such as
arming, disarming and settings changes) made on this phone, and, since 1.13, **100 status
entries from the owner's other devices**. Saved media also has a shared limit of
approximately **2 GB**. Retention can remove records or recordings as these limits
are reached. The [storage reference](#evidence-at-rest) explains removal order and
which losses are reported.

There is no individual-event Delete button in Malinois. That UI rule is different
from automatic retention. It also does not prevent deleting the app through iOS;
app deletion removes its local container.

**In iCloud:** event details and thumbnails can be restored, and full
photos or videos can be downloaded from an event's detail screen, subject to account
verification and availability. An event restored from iCloud has no
sensor graphs and can't be shared with the signed ZIP. Cloud copies have a separate retention policy from
the local log.

**Stopping uploads (1.7):** Settings → iCloud → **iCloud backup**, on by default, changeable
only while disarmed. Turning it off needs iOS device-owner authentication. A "backup turned
off" status entry is recorded first and queued for upload: it is the one record that still
uploads while backup is off, retried like any other, so the cloud log shows when once it
reaches iCloud (a phone offline at the time sends it later, and devices running a version
before 1.7 do not show it). While off, this phone starts no other upload: events, media,
status entries and heartbeats stay on it. The switch is checked before every step of an
upload and every retry, so an upload under way when it is turned off stops at its next step;
a file CloudKit has already accepted stays there. While off, this phone's events raise no
iCloud alerts on other devices, while theirs still arrive; a paired Apple Watch still gets
this phone's alerts directly from it, without iCloud. An event recorded while backup was off
stays on this phone for good, even after backup is turned back on: it is marked, and also
registered to no iCloud account, which keeps it on the phone even if an older version of
Malinois is installed over this one. So does a record Malinois writes before it can read its
settings, as after a restart before the first unlock (since 1.14): the switch is not known
then, and the record is treated as one recorded with backup off. A status entry it owed from
an earlier launch and writes again then is not a new record: it stays if its first writing
stayed, and otherwise goes only to the iCloud account that writing was tied to, staying on
this phone when that is not known. Events recorded before it
was turned off upload when it
is back on. Existing iCloud copies are not deleted. Turning Malinois off for iCloud in iOS
Settings also stops uploads, but what was recorded meanwhile uploads when it is back on.
While backup is off, Home shows it in place of its iCloud row (since 1.17 in orange only where a settings reset
switched it off), and the Guided Access
step and the countdown warn of it in orange before each arm (1.7 (70)). ADR 0047. If the stored settings ever
cannot be read (the app then starts from its defaults, and says so), the backup and cross-device
alerts switches keep the owner's choices where the damaged settings still show them; where
backup's cannot be read, backup is off rather than on (1.8, ADR 0049).

The cloud storage setting can keep full media indefinitely, clean it up manually,
or remove it automatically after the selected age. App cleanup preserves event
details, thumbnails and audit records. Automatic cleanup also trims eligible old
heartbeat trails while keeping each armed session's latest heartbeat. The policy has a
30-day minimum age, with conservative server-time checks; see
[Cloud storage and retention](#cloud-cloudkit) for the exact rules and exceptions.

**Cloud privacy and alteration:** Malinois uses encrypted CloudKit fields and media.
Apple's Advanced Data Protection setting determines whether those fields and media
receive end-to-end protection. Record identifiers, types and server timestamps still
reveal activity and timing. See [Encryption and backups](#encryption-and-backups).

The absence of an individual-event Delete button does not make cloud records
immutable. A developer with appropriate container access can inspect and alter their
own private records through Apple's tools; an unrelated developer account does not
by itself grant access to Malinois's container or another person's private data.
See [Cloud access and integrity](#cloud-cloudkit).

Until an installation has verified iCloud access, and while iCloud backup is off, Malinois does not upload
evidence to its CloudKit storage.
**Local-only** describes that upload behavior; device backup settings may create
additional copies of local app data.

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
| **Synced** | The upload completed. A previous successful upload is not proof that the remote copy still exists today. |

Verification does not silently adopt records whose original account is unknown.
For example, an event with an unknown original account stays local after verification;
a new event bound to the verified account can be submitted for upload. This does not
make every hold permanent: a temporary verification pause is a different condition.
Home tells the two apart: while a verified installation waits for iCloud (offline, or just
after a relaunch) its iCloud row says **Waiting for iCloud**, and since 1.17 so does Settings, without
asking for a new verification; while new events would be tied to
no account (before the first verification, or after another account was seen) it asks for
verification and says that Malinois won't upload events recorded before then or, since 1.17, that this iPhone is
signed in to another iCloud account. Since 1.16, while
iOS says the account is temporarily unavailable, as when an Apple Account needs attention, the row
says **iCloud needs attention - check iCloud in iOS Settings**, and so does the Apple Watch app's
screen.

Account changes invalidate pending cloud work, and stale results must not be
attached to the local log. Work already accepted by the server cannot be recalled.
The [cloud reference](#cloud-cloudkit) describes these checks and the existing
cloud-deletion detection and recovery conditions.

Cross-device notifications use generic tamper and disarm text, and since 1.14 a test alert's. On a
device that is itself arming or armed, with Malinois on screen, an alert shows no banner and plays no
sound; since 1.16 it waits in Notification Center. Neither alert
extension (the iPhone's, and from 1.8 (75) the watch's) fetches private event details. From 1.6 an Apple Watch on
which Malinois has been opened once shows the same alerts: from your other devices through iCloud,
and from its own iPhone straight over Bluetooth or shared Wi-Fi, and in testing also with the watch
on a different network from the phone. Its own iPhone's alerts now come through iCloud too; since
1.8 (75) the watch pairs the two copies of an event and keeps one entry, with the event's time; since 1.8 (77) the
watch asks for an alert for the relayed copy every time, so when iCloud's comes first there can be two taps; watchOS
and the notification settings decide the actual sound and tap (details under the Apple Watch app below). Its own
iPhone's tamper and disarm alerts, but for the quiet ones of a burst, name the event's time (since 1.14 a record of a restart or a forced quit, the time it
was sent), and since 1.8 (73)
those more than an hour old, for example after the watch was off, arrive as one summary: how many
there were, and the latest one's kind and time. It reads no event records. With iCloud backup on, an armed
iPhone with verified cloud access and a matching account binding attempts a heartbeat every five minutes.
Another device can show when that iPhone was last heard from: on the armed session's arm record, and since 1.14 on Home,
which lists the owner's other armed devices with each one's last-heard time and battery (ADR 0107). Home opens
without the PIN, so anyone who sees the unlocked device can see which of the owner's devices are armed.
Since 1.15 a device's records carry an identifier it makes for itself, so two devices with the same name are two rows.
A record made on an earlier version has none, and a 1.15 device sends some without it, for example before its first
unlock after a restart, or after iCloud refused a status entry that carried it. Records without one are told apart by
the Device label in Settings, or by the model when it is blank, so give each device its own label. A device
leaves the list once its record of an interruption reaches iCloud: at once when Malinois is sent to the background or the
phone locks, but after a restart or a forced quit only when Malinois next runs on that device. It comes back when it
arms again. Before you leave a device, wait for its Calibrated card. If Malinois leaves the screen before that, nothing is
monitored until it is opened again; since 1.17 this list doesn't show the device as armed meanwhile, as 1.16's could (see
"Leaving the screen as monitoring starts" below).
When more than ten are armed, Home lists the ten armed most recently.
Failed heartbeats are not uploaded later; a gap can reflect a connection problem and is not proof of tampering.

**The test alert (1.14).** *Send a test alert*, in Settings under Cross-device alerts (behind the PIN, as all of
Settings is) and at the foot of the first arming screen's list (which the PIN does not guard), sends a test at most once
a minute: a `TamperEventTestV2` record with no field, whose own subscription alerts the account's other devices with a
fixed sentence, Time Sensitive and outside the burst rule, and a message over the direct link to this iPhone's paired
watch, each only where a real alert's would go. It adds nothing to any event log, on any device, and uploads no evidence
(this iPhone keeps its last test's time, its last test record's name and those of up to 20 earlier ones not yet
removed, past which the oldest name is dropped and its record stays in iCloud, as the last one does in an iCloud
account this iPhone has left for another; until 1.15 it also saved whether a test last found iCloud full; the paired
watch keeps the
test's ID among the alerts it has shown, to pair its two copies); its iCloud part
needs verified iCloud access and backup on, as real alerts do. Like an arm, it restores the account's tamper
and disarm subscriptions if another device turned alerts off while this iPhone's switch is on. A device with a version
before 1.14 shows the test at the ordinary level, and the device that sends it never shows it (ADR 0105).

## Evidence someone else can check

Since 1.10 the iPhone signs its event records, so someone you share an event with can
check that it has not changed since the phone signed it. The key is made in the phone's
Secure Enclave and never leaves it; Apple's App Attest service certifies that it belongs
to Malinois on a genuine iPhone. Malinois asks for that certification at launch, which
needs a network connection once; after a restore from a backup or a move to a new iPhone,
it asks again when Malinois next comes to the front or when you share an event, but not always as soon as the phone
signs something. After such a move, arm and disarm once with a connection, then leave Malinois and open it again,
before you rely on signed evidence. Records the log held
when the first certification was asked for are never signed, even if they change later.
If the phone has no network then, Malinois asks again when it comes back to the front, at most once a minute, not
while it stays on screen; an armed session that starts before Apple answers stays unsigned, except for events
recorded after Malinois came back to the front and Apple answered.

Each record written after the certification is signed whenever its content changes, for
example when a photo or clip is attached. The signatures are kept in a file of their own
beside the event log: signing never rewrites a record, and a failure to sign leaves the
record unsigned, never lost. The phone also keeps the list of the keys it has had in its
Keychain, for this iPhone only, where an edited backup cannot change it (a backup restored
to this iPhone brings the list back as it was when the backup was made): if a backup restored to it
has lost an earlier key's signatures, the next key normally says it follows that key, which every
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
your picking where to send it, the share goes on without it. After a share of a signed event that went without the
ZIP, the event's screen says so, except after Copy, Save Image or Save Video, Print and the like, which never take the
ZIP and after which nothing is said. It contains the event's record as signed, at each revision; the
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
"Checking an evidence bundle"). Since 1.15 the check also prints the shared record as a revision
signed it: when it began and ended by the phone's clock, what tripped or what kind of entry it is,
and whether it carries the You (disarm) mark (recorded while the phone was being disarmed, and the
correct PIN followed); a fact the record lacks is printed as lacking. A check that passes shows:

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

Settings shows the phone's current signing key (its first eight characters, as the check prints
them, and the whole ID to copy). An owner can give it to a recipient before sending anything, and
the recipient compares it with the export's key the check names. A different key means the ZIP was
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
- that the app that signed was the one on the App Store: a build that Malinois's developer
  makes, for TestFlight or for development, can sign whatever it is made to. The verifier
  names each key's Apple environment, and from iOS 27 its kind of build (App Store,
  TestFlight or development), on its KEYS line;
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
  had removed before and that came back;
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

The bundle's README is not signed: get the verifier from this repository, not from a link
that came with a bundle. Never pass `--root` a file that came with a bundle: the verifier then
checks against that file's root, not Apple's, and reports NOT CHECKED AGAINST APPLE in place
of PASS, with exit status 3.

## Limits to understand

- **The app needs to keep running in the foreground.** A locked, suspended or stopped
  app is not continuously monitoring. Guided Access helps keep it on screen.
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
- **Some failures have no owner notice.** Sound, Motion or Vision stopping during an armed session normally leaves a
  status entry, and another when it works again; so does iCloud out of reach while the phone shows a network (with
  iCloud access verified and iCloud backup on). Not every stop does, and a Sound microphone that never started shows only on the card after
  calibration, which since 1.17 is then titled **Not fully calibrated**. Since 1.16 an alert whose siren could
  not sound leaves an entry; a siren cut off later leaves none. Other sensor failures can
  produce neither an event nor a warning. Storage failure can also prevent saving an
  event, and a notification attempt does not guarantee delivery.
- **Retention and deletion can remove evidence.** The local and cloud copies have
  different limits and controls; neither should be treated as an indefinite archive. The iPhone's media cap counts a
  file synced to iCloud as one iCloud has, and does not learn which of those iCloud's own clean-up has since deleted:
  such a file can go as if iCloud still had it (since 1.16 stated, for a later release).
- **Rare combinations are stated, not handled one by one (1.14).** Some failures need several
  unlikely things at once. By kind:
  - *A stop at the wrong moment.* A power loss, a forced restart or the app closing between two
    writes can lose a record's latest change, a notice that was due or an upload's report. The
    next launch recovers what it can, and normally records the interruption if an armed session was running.
  - *A full disk or a full iCloud.* A record or its photos may not be saved, or not uploaded.
    Home and the arming screen say so where Malinois can tell: a full iCloud, checked with
    a tiny save when you tap ARM (1.15), or met by an upload's record, a test alert, a status entry or a
    heartbeat; a photo or clip that iCloud refuses is reported as a refused upload (1.15).
    The save at ARM adds a line to the list only for a full iCloud: one that gets no answer, or is refused for another
    reason, adds none, so after **Checking iCloud…** the list can still read **Nothing to fix.** A refusal that shows
    iCloud's encrypted data was reset starts the usual re-upload, and Home says so.
    Since 1.15 Malinois uploads an armed session's full photos and clips up to about 1 GB: an event already being
    recorded when that is reached goes up whole. Past that, its events, thumbnails and alerts still go, but Malinois
    does not upload those full files, then or later, and the Event Log says so once per armed session where its new
    events go to the verified iCloud account (since 1.16), and each such event's badge reads **Record synced** in grey
    once its record is in iCloud, on every device, a thumbnail, when the capture made one, following with a later update
    of the record (one still waiting or failed reads as any other), and the event's screen says so once the
    record names its capture; they remain on the iPhone, in its own backups where those are on, and can be shared from
    the Event Log. Several armed sessions can still fill iCloud. Since 1.17 the same badge is also on events that came
    from iCloud, and on one whose photo or clip the size limit removed before it was known to be in iCloud; there it
    says only that the record is in iCloud.
    On a full disk, or after a power cut just after a save the iPhone could not confirm, Malinois's record of which
    iCloud account it last heard may not reach storage. After the relaunch, until iCloud names an account again, new
    events can then go to the previously verified account if it returns, or stay on the iPhone for good (1.16).
    On a full disk a new event is not uploaded either, and no alert for it goes through iCloud: the record of which
    iCloud account it belongs to cannot be written, and a write that fails pauses iCloud access by design (ADR 0076).
    The iPhone still tries to send its own alert to its paired Apple Watch.
    The event can upload only after storage is freed and a later write succeeds while Malinois is still running; if
    Malinois closes first, whatever of it was saved stays on the iPhone for good. The arming list warns when less than
    1 GB is free, and since 1.17 an entry on this iPhone normally says when it falls below that while armed.
  - *Damaged or edited files.* A log or settings file that cannot be read is set aside or reset,
    and a journal that cannot be read is left as it is; either way Home says so. An edit that
    still reads correctly, such as a changed backup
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
    that moment counts only if Malinois is still running once the files can be read (1.16). A clean-up of iCloud that
    ends after another account was verified writes its Event Log entry, about the first account's deletions, under the
    second.
  - *Clocks.* Records carry the phone's own time, so a clock set back can put their times out of order.

For the detailed boundaries, including a compromised device, siren volume, wired
accessories and Guided Access exceptions, see [Known limitations](#non-goals--known-limitations).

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

Reviews made beside those of each release, and what each changed. All were made by AI models: no person from outside has reviewed Malinois's code or its security so far. A review by one would be enthusiastically welcomed; [Report a security issue](#report-a-security-issue) says where to send it. A finding still open is added once its change ships.

- **A review of 1.7.1** (October 2026, by an AI model): a damaged lockout value can no longer lock the PIN pad for good; the PIN check and its lockout run on one thread; an interruption is recorded before the flag that marks it; a record when the motion sensor stalls; a Voice Control step before the first arm; every test run fails on a skipped test (1.8.1). Each GitHub Release's notes end with the suite's test line (from 1.8).
- **First feedback on the source** (October 2026, by an AI model): the log was not tamper-evident, and the cloud merge was logical, not cryptographic. The professional-adversary tier says so in plain words (1.8.1); since 1.10 the phone signs its records with a key Apple certifies, which anyone can check with the Mac verifier.
- **Tiered recommendations** (October 2026, by an AI model): the retry sweep sends incidents before status entries; a reinstall leaves a status entry; the readers of iCloud records are fuzz-tested; the README says to turn on Advanced Data Protection for iCloud copies only your devices can read; the release notes carry a build manifest (1.8.1). A duress PIN is not taken for now.
- **A critique of the README** (October 2026, by an AI model): the decision records are published with an index, and the README has a reviewer's map and its invariants (1.8); the plans section went (1.8.1).
- **A follow-up on this document** (October 2026, by an AI model that had reviewed it before): why the tamper-evident log chain was removed and what replaced it, the status of the CloudKit Console observation, and a key to the review labels (1.8.1); the debug symbols on each GitHub Release (from 1.8); the tier summaries in the threat model and this section (1.11).
- **An adversarial audit of 1.8** (October 2026, by an AI model; fourteen findings, none critical or high): evidence pushes ask for iOS's extra running time from their first step; the log records a PIN change and Guided Access ending while armed (1.8.1); a burst of tamper alerts arrives quietly after its first three; each record's account binding reaches the disk before its journal line, and old bindings are pruned; more settings changes leave a record (1.8.2); "Before you arm" says to turn Guided Access's Side Button off (1.11).
- **Readings of 1.11's source** (November 2026, by AI models): Share no longer waits without end for the signed evidence ZIP: after a minute it goes without it, and the event's screen says so; an event whose journal line can't be written is reported on Home like any other journal failure; two event logs set aside in the same second no longer collide; five values the event store may change only from its file queue are checked for that in test builds (1.12). The README now says which iOS versions Malinois needs, where to report what you find, why this repository starts at 1.2, and that the app sends nothing about how it's used; it shows three screenshots, and "Try it out" mentions Test sensors (1.12).
- **Readings of 1.15's source** (December 2026, by GLM 5.3 Flash, DeepSeek V4.1 Flash and MiniMax M3.1 Flash): this document says that the order of one event's uploads holds within one run of the app, and that the Apple Watch can show a relayed alert twice after a stop at the wrong moment; the README no longer speaks of a reviewers' consensus, and says that the decision records name files this repository does not have (1.16).

<a id="defenses"></a>

## Technical reference

The sections below give the detailed design explanations, operating limits and review
history. Some limits are stated here without saying how they could be used. Expand the
topic you need. Labels such as "eighth review, M3" name the
project's private review passes, each made by an AI model, and their findings; they are kept as the audit trail's
markers.

**Terms used in the reference:** *first-hand* means recorded on this device;
*mirror* means a copy downloaded from iCloud; *metadata* means event details rather
than the full photo or video; *exfiltration* means uploading evidence off the phone;
*coalescing* means combining repeated triggers; *fail closed* means refusing the
operation when its required authorization or safe state cannot be established.

<a id="the-model-on-one-page"></a>
<details>
<summary>Detailed overview and protection boundaries</summary>

**Threat:** someone with brief physical access to your unattended, unlocked iPhone —
picking it up, unplugging it, plugging it into a computer, searching around it, or
trying to power it off before the evidence escapes.

**Adversary tiers:**
- **Tier 1 — opportunistic snoop or intruder, no credentials.** The design target,
  subject to sensor coverage, foreground execution, storage and delivery limits below.
- **Tier 2 — someone holding one of the owner's credentials.** Bounded outcomes: a PIN
  holder can stop *future* monitoring. The app has no individual-event delete control;
  storage limits and cloud cleanup can still remove eligible records or media. Handling
  normally triggers a capture attempt, subject to camera settings and availability;
  a Guided Access passcode holder can close the app; on a later launch Malinois attempts
  an interruption record and, when authorized, a cross-device notification. With the
  device in hand and unlocked, that passcode holder can wholesale-delete the cloud copy
  from iOS Settings. An iPhone passcode holder can force-restart the armed phone, which
  ends Guided Access and the armed session, unlock it, and after reinstalling Malinois set a new
  Malinois PIN and verify iCloud with that passcode alone; the handling before the
  restart is normally recorded and, with iCloud access verified, iCloud backup on and a connection, sent, but the reset
  raises no alert on the owner's other devices (since 1.8.1 a quiet "reinstalled" status entry normally reaches
  their logs, with iCloud backup on). Access to the iCloud account can also enable wholesale deletion.
  The local log is not removed by that cloud deletion. This ordinary storage control
  is not an individual-record editor; it does not make the cloud records immutable.
  There is no immediate deletion alert. On a later launch, missing-record checks can
  report the loss and requeue eligible records still held locally, subject to account
  verification. An encrypted-data reset can also start recovery after an authorized
  write reports the relevant error. Recovery cannot recreate records no device retains.
  What the local log does **not** survive is the app being deleted from the unlocked home
  screen — no credential beyond reaching that screen, no record left behind; Guided Access
  is what keeps a snoop from the home screen, and iOS's Screen Time restriction on deleting
  apps can deny it outright (README, *Enable it*). A cloud copy that still exists can
  be restored after reinstall and cloud verification.
- **Tier 3 — compromised devices and advanced tooling.** Outside the guarantees.
  A professional handling an otherwise intact phone may trigger it, but there is no
  assured ordering between detection, upload and compromise. The local log is not
  tamper-evident on the phone alone: an attacker with code execution on it can alter or
  remove records unnoticed. With its passcode and a backup, an edit restored to the same
  iPhone shows only in part: the phone signs with a new key, and says so when a key it
  listed or a signed record is gone, but what the edit put in is signed like the phone's
  own, and signatures cut from the end of a key leave no trace. See Evidence someone else
  can check, and the design note under Evidence integrity.

**Implemented protections and their limits:**
1. **Monitoring is maintained with sensor-specific pauses.** PIN keys are not touch
   trips. Sound pauses for clips recording audio
   and while the siren owns audio, and for a moment after either. Vision requires a live camera and temporarily suppresses comparison around
   capture startup, interruption and resettling. The countdown and calibration are not live
   monitoring. A rearm or watchdog is not proof of continuous sensor health.
2. **The event precedes the response.** The app attempts to journal the event before
   alerting and attempts metadata upload before camera capture for eligible events
   with verified cloud access and matching account bindings. Write failures,
   shutdown and network conditions can still prevent preservation or delivery.
3. **No individual-event delete action in the UI.** Retained records gain annotations,
   but retention can remove records and media, including pending evidence under pressure.
4. **Recording is always indicated** (the REC badge and iOS's camera dot; with the Sound
   tripwire on, iOS's microphone dot for the whole armed session) — covertness has a deliberate,
   non-negotiable bound.
5. **Failure reporting.** Interrupted sessions, refused uploads, degraded persistence
   (a full disk, a quarantined log, a journal that cannot be written or, since 1.14, read in
   full), and silent-clip
   conditions (a denied microphone, one that could not be attached), and since 1.16 a siren
   that could not sound during an alert (a quiet status entry, which the other devices receive
   with no alert) all surface to the owner when the relevant detection, storage and presentation paths succeed. One exception:
   when the camera starts only for each capture (Battery saver, or Auto on battery), a
   microphone that could not be attached to a clip is not reported, and that clip is silent
   without a warning. A Sound
   tripwire whose microphone worked and then stays down for 30 seconds of an armed session leaves a
   quiet status entry, and another when it works again (1.6; at most three outages per
   armed session). A motion stream that delivers nothing for more than 3 seconds is restarted, and
   the first restart of an outage leaves a quiet status entry (1.8.1; until 1.15 only an armed session's first);
   since 1.15 the first reading after it leaves another, with how long readings were missing (at most three outages
   per armed session, the third one's end not recorded). Restarts within one outage are not recorded; since 1.17 one more entry normally says when they don't bring the readings back.
   A device clock moved by a minute or more during an armed session leaves a quiet status
   entry naming the jump (1.7): event times come from the device clock, and the entry
   explains a change without correcting them; the phone's own events normally stay in the order they were written. The clock is compared while the
   app runs, so a change made while iOS had ended the app is not recorded. This does not cover every failure: other sensor restarts and persistent
   sensor-health failures have no event record or owner notice. Recording attempts,
   durable storage and delivered notifications are separate outcomes.

**Honest limits:** a hardware force-restart can be raced but not blocked; no network at
trigger time can prevent upload; a compromised OS is out of scope. Malinois uploads evidence
only while iCloud access is verified and iCloud backup is on, but device backups may contain local app data.

Passages marked **Design note** record *why* something is built (or deliberately not
built) the way it is — skip them on a first read; return to them before proposing changes.

</details>

<a id="threat-model"></a>
<details>
<summary>Threat model and credentials</summary>

**Who:** an opportunistic snoop or intruder with brief **physical access** to your
unattended, unlocked iPhone while you're away from it. They can pick it up,
tilt/move it, unplug it (or **plug it into a computer** to pull data off it), make
noise near it, tap the screen, or try to power it off.

**What they want:** to handle or take the device without leaving a trace, and — if
they realize it's monitored — to destroy the evidence before it escapes the device.

**What we protect:** the *fact and evidence* of tampering — a timestamp, which
sensors tripped, sensor traces, and any successful photo/clip. The app attempts local
preservation and eligible uploads before a later shutdown; neither capture nor
delivery before shutdown is guaranteed.

**Adversary tiers.** Three, each analyzed and *bounded* below:

**Tier 1 — the design target.** The opportunistic snoop or intruder above, with
no credentials. The documented operating conditions and limits still apply.

- **Adversary wins:** little they can count on: ordinary handling normally trips its sensors.
- **Owner sees:** an event in the log, with the time, the sensors and a photo or clip when the camera could take one; with iCloud access verified and iCloud backup on, its iCloud copy and an alert on the other devices.
- **Residual risk:** sensor thresholds, the log's size limits, iOS stopping the app, and a phone destroyed
  before anything leaves it.

**Tier 2 — credentialed insiders (in scope, with bounded outcomes).** A partner, colleague,
or repeat visitor who has obtained one of the owner's credentials. Each credential buys
something specific and leaves something behind (details in
[Non-goals](#non-goals--known-limitations)):

- **Malinois PIN.**
  - **Adversary wins:** can disarm, which stops future monitoring, weaken the next session's settings, and change the cloud clean-up of old media.
  - **Owner sees:** a disarm record (with iCloud access verified and iCloud backup on, an alert on the other devices), the Touch record and photo the pad's hold takes, and records of a PIN change and of most settings changes.
  - **Residual risk:** those records can be lost to the log's limits, the app's deletion before upload or a storage failure, and some settings change with no record.
  - **Disarming.** The PIN stops *future* monitoring; there is no individual-event delete control. The app attempts a timestamped disarm record and, with verified cloud access, iCloud backup on, an eligible account binding and cross-device alerts enabled, the disarm notification; connectivity and system delivery still apply. Disarms that could not be sent while offline are retried later, and a backlog of them raises one alert per upload pass, for the newest whose record went up, not one alert each.
  - **The hold.** Detection continues during PIN entry, and the Touch tripwire has no switch (ADR 0015), so the hold that reveals the pad normally creates a Touch record and attempts capture, unless the camera was switched off in Settings, which needs the PIN and attempts a record of its own. A touch normally counts when it begins on the armed screen or on the Calibrated card before it: a finger already on the screen when either appears, such as one held through the change from the card to the armed screen, is not counted until it is lifted and pressed again. It gains nothing: the hold that reveals the pad must also begin on the armed screen, and the other tripwires keep watching.
  - **A PIN change** in Settings attempts a status entry ("Malinois PIN changed in Settings"), uploaded like the other audit records, so a PIN-holder who locks the owner out leaves the time of it in the log (1.8.1; ADR 0057).
  - **Settings.** A PIN-holder can weaken the *next* session's configuration: every tripwire but Touch, the camera, the Guided Access requirement, Alarm on suspected attack and the settings named below. Turning off account-wide cross-device alerts also needs fresh device authentication. Such changes attempt an audit record ("Camera switched off in Settings"), written when Settings closes or, if not recorded then, at the next arm (1.4); a change of the alerts that iCloud confirms after Settings has closed is written as it is confirmed (1.17). Sensitivity, the response mode, illumination, the battery mode, the arming delay, Face ID unlock and the cloud storage setting normally leave a record too ("Response mode set to Stealth (covert) in Settings"; 1.8.2). iCloud backup has its own entries; the rest of Settings changes with no record, so if someone may know your PIN, change it and look through Settings before you arm. The first launch remembers the existing configuration before Settings can edit it, without inventing an audit row, and later launches keep that baseline, so an unreported change is still caught (ADR 0019). The audit records follow the usual verified, account-bound iCloud upload path.
  - **Removal.** The PIN also opens the cloud clean-up of eligible old media and heartbeat trails; the log's automatic local retention is a separate source of removal. Retention, the app's deletion before upload, or a storage failure can remove these records, and the audit attempts, which help make changes visible, can fail.
- **Guided Access passcode.**
  - **Adversary wins:** can interfere with the monitoring, close the app and, on the unlocked phone, delete the app's iCloud data in iOS Settings.
  - **Owner sees:** "Guided Access ended while armed" in the Event Log at once, with no alert, normally "Monitoring interrupted" at the next launch, and, at a later launch, a notice that most iCloud copies are gone, which the phone can put back.
  - **Residual risk:** the records need storage and a connection; the iCloud deletion raises no alert of its own,
    and its notice can be gone before the owner reads it (since 1.17 the Event Log normally has an entry too).
  - **Closing the app.** On the next eligible launch the app attempts a "Monitoring interrupted — the app was closed or crashed while armed" record and an authorized notification; both need successful storage and delivery. Evidence already pushed has already escaped.
  - **Ending Guided Access** while the armed session is live, the calibration review included, attempts a status entry at once ("Guided Access ended while armed; monitoring went on"), written while the phone is still online and uploaded with iCloud access verified and iCloud backup on, before anything the person who ended it does next (1.8.1; ADR 0057). Since 1.17 one that ended during the countdown or calibration is an entry too, as the armed session begins ("Guided Access ended during the countdown; Malinois armed without it"). Whether they used the passcode or Face ID, when its settings allow that, the app cannot tell.
  - **iCloud's copy.** With Guided Access ended and the device unlocked, iOS Settings → iCloud → Manage Account Storage offers **Delete Data from iCloud** for this app, with no Apple ID password asked (verified on device). That is the wholesale loss described under iCloud credentials below: it removes the app's cloud data rather than editing an individual event. It causes no immediate alert; a later eligible launch may detect missing records and report recovery. That check looks at records already synced: a record still waiting to upload whose photos had reached iCloud before the deletion still counts them as sent, so they are not sent again. It does not reach the other devices' local copies of what they had already mirrored, nor this device's own log.
- **iPhone passcode.**
  - **Adversary wins:** a forced restart ends the armed session; then they can reinstall Malinois, choose a new PIN and verify iCloud access, which opens the iCloud copy and the switches.
  - **Owner sees:** what happened before the restart, normally recorded and, with iCloud access verified and iCloud backup on, uploaded with its alert, and normally a quiet "reinstalled" entry in the other devices' logs at their next pull.
  - **Residual risk:** the PIN reset and the reinstall raise no alert, and on an iPhone with no passcode a forced restart leaves it open.
  - **The restart.** A forced restart, which nothing can block (*Non-goals*), ends Guided Access and the armed session, and the passcode then unlocks the phone; without the passcode, it leaves the phone locked. A Guided Access passcode different from the device passcode stops this person from ending Guided Access on the screen, not from forcing a restart.
  - **The reinstall.** With the passcode, someone can delete and reinstall Malinois, which removes the local log with the app, then choose a new Malinois PIN with **Forgot PIN?** and verify iCloud access: both accept the passcode as device authentication (ADR 0040, ADR 0039). That opens the iCloud copy of the evidence, the cross-device alerts and iCloud backup switches, and iOS's **Delete Data from iCloud** for the app.
  - **What remains.** What happened before the restart is normally recorded and, with iCloud access verified, iCloud backup on and a connection, uploaded with its alert. The PIN reset and the new installation's verification raise no alert on the other devices, and the heartbeat's silence raises none either (ADR 0020). The verification writes a quiet "reinstalled" status entry (1.8.1), which with iCloud backup on normally uploads and appears in the other devices' logs at their next pull; its absence there proves nothing.
  - **No passcode at all.** On an iPhone without one, a forced restart leaves the phone open, Guided Access gone, though the Malinois log still needs the PIN. **Don't count on the PIN there: without a passcode, neither the log nor the iCloud copy is safe from someone who holds the phone. Set one before you arm.** The arming screen says that there is no passcode (1.8.2). A restart there also normally clears the PIN pad's wait after wrong PINs (their count stays), so after the first five wrong PINs, each restart allows one more guess.
- **iCloud credentials and authorized clients.**
  - **Adversary wins:** wholesale deletion of the app's iCloud data; an authorized client could also alter records or add made-up ones.
  - **Owner sees:** at the next launch, or since 1.15 when the app comes forward (at most once an hour), a notice when at least two, and most, of either group of copies it checks are gone, and the phone's own records that iCloud no longer has can go back up; copies from iCloud never replace the phone's own records.
  - **Residual risk:** until that check the loss shows only in iCloud itself, a deletion of fewer than two, or half or fewer, of each group goes unseen, the notice can be gone before the owner reads it (since 1.17 the Event Log normally has an entry too), and missing records show a loss, not who caused it.
  - **What Apple's controls allow.** Ordinary iCloud.com and iOS storage controls do not provide an individual-record editor for Malinois. Account access can enable wholesale deletion, including an encrypted-data reset; on an unlocked device, the per-app **Delete Data from iCloud** control needs no further password (see the Guided Access passcode above). These limits of Apple's screens are not guarantees against selective alteration by an authorized client: Apple documents inspecting, editing and deleting one's own private records through its developer tools when the developer has access to the relevant app container. An unrelated developer account does not by itself grant that access or access to another person's private data. [Apple's container-data documentation](https://developer.apple.com/documentation/cloudkit/handling-an-icloud-container-s-data).
  - **Deletion noticed.** An encrypted-data reset can trigger recovery when an authorized write reports the relevant error. The ordinary storage-settings deletion raises no corresponding zone-removal error (the app writes to the default zone, which such a deletion empties but does not remove), so at each launch, and since 1.15 at most once an hour when the app comes forward, the app asks iCloud by name for its ten newest records that went up and ten spread over its older ones, and when at least two, and most, of either group are gone it can requeue for upload the eligible local records that iCloud no longer has (since 1.15 it asks iCloud about each first, and leaves those still there as they are) and say so on Home (1.4) and normally in the Event Log (1.17). Cloud verification and account checks apply; requeueing does not mean the upload that follows has succeeded. Each re-uploaded tamper record fires the alert subscription on the owner's other devices, whose alert extensions take such a burst quietly after its first three alerts, except the first one at least ten minutes after the last that sounded (1.8.2 and 1.15; ADR 0061). The check also runs with iCloud backup off; the requeued records then wait until backup is turned back on, as Home's notice says. So an owner's own deletion in iOS Settings lasts only while this phone keeps iCloud backup off or no longer has the events. The check and the requeue happen only while the device is signed into the account this installation is verified for, and only for the records bound to that account when they were recorded (1.8.2). Until the next check, and on a device that never held the rows, the loss shows only to someone who consults the cloud copy. Missing records indicate loss, not its cause.
  - **Uploads bound to their account.** Before this installation is verified, new events have no iCloud account. After verification, Malinois ties each new event, as it is recorded, to the verified account when iCloud backup is known to be on and no other account is on record; an event recorded with backup off or not known has no account, and Malinois never uploads an event with no account. Since 1.16 Malinois applies an account name as soon as a current account check returns it, Verify iCloud access's included: once another account is on record, new events have no account until iCloud names the verified account again or the owner verifies the new one. This never changes an existing event's account. After an account switch, events recorded before Malinois learns of the new account can still upload to the previously verified account if it returns (1.5.1; ADR 0039; *Installation enrollment* under Cloud).
  - **Made-up records.** An authorized client capable of writing the account's records could also submit fabricated records. Malinois treats downloaded records as clamped, labeled mirrors: never superseding first-hand evidence, timestamps believed at most a day ahead of the record's own server stamp, and first against the retention cap but for this phone's records marked You (disarm), which since 1.15 go before them (since 1.17 once the Event Log has been opened after them), so made-up copies can push those out, a record wrongly marked as the owner's among them. Each copy is also held to what a real record carries: each tripwire and each photo name once, a thumbnail of at most 64 KiB, a device name of at most 64 characters and 2,048 bytes, and a status entry's number only as the app writes it (1.8.2). Since 1.13 a copy whose start time is not a real date (not a number, or infinite) is not read. Insertion buys distraction in the log, not reach into the on-device record (fourth pass, R2-F3 + R3-4), with two exceptions: since 1.15 made-up copies can push this phone's records marked You (disarm) out of the log, as above; and a photo saved in iCloud under the name of one of this iPhone's own photos is attached by a later download into that record when no signature of the phone's covers it (for example, a record from before 1.10); one the phone signed joins only as it signed it (1.11; *Evidence comes back*, below).
  - **Made-up devices and changed subscriptions.** Someone using the owner's iCloud account can add made-up devices: Home lists at most ten, those armed most recently, so made-up ones can push the owner's real devices off the list. The 100-entry budget for other devices' status entries spares the newest arm of at most ten devices until that device's monitoring ends or it arms again, and removes older entries instead. Such a client can also add records that every pull downloads in full and reads past, costing data, battery and time, and can change the cross-device alerts' subscriptions so that they alert on nothing or on something else. The alert setup runs at an arm, a reconnection, a test alert and when Cross-device alerts is turned on. It saves the tamper and disarm subscriptions again when one is missing, alerts with words an earlier Malinois used and has since retired, lacks the setting that lets Malinois adjust its alerts as they arrive, or, since 1.15, would fire on other records or on none, and a test alert saves its own again in the same cases. When iCloud refuses the save at an arm, the arm check says the alerts aren't set up; a refused save of the test's own shows only on the test's line. A subscription changed only to other words, sound or wake-up is left as it is.

**Tier 3 — professional adversaries (outside the guarantees, stated honestly).** The
realistic top of this app's threat ladder is not a government — it is the private-sector
surveillance industry: investigators and private-intelligence firms working a divorce, a
custody dispute, a lawsuit, or corporate espionage, with budgets for commercial spyware and
device-forensics tooling. Malinois does not claim to defeat this tier; here is where the
lines fall:
- **Adversary wins:** a phone compromised by spyware or an exploit is outside Malinois's guarantees: its local evidence can be read and altered.
- **Owner sees:** on an intact phone, ordinary handling is still detected, and evidence already uploaded may remain.
- **Residual risk:** the iCloud copies cannot be promised against an attacker controlling an authorized client, and an alert carries no proof of which device sent it.
- **An intact phone can still detect ordinary handling.** The same tripwires apply
  regardless of the person's occupation or equipment. That is not a defense against
  spyware or forensic compromise: physical handling is not a prerequisite for every
  compromise, and detection or upload need not finish before monitoring is defeated.
  Already-uploaded evidence may remain available, subject to the cloud boundaries below.
- **What fails: the device itself.** Spyware or an exploit with sufficient access can
  read local evidence and app memory, and may alter the local record. A compromised
  device is outside Malinois's guarantees, including any guarantee that its cloud
  copy cannot be altered. Existing cloud copies may remain available, but the app
  cannot promise they are beyond an attacker controlling an authorized client.
- **Compromised credentials:** the outcome depends on the credential and interface obtained.
  Ordinary storage controls permit wholesale deletion; access through an authorized
  cloud client can have broader consequences. The app's verification and account-binding
  checks are not cryptographic proof of a record's originating device or integrity (evidence signing, under *Evidence someone else can check*, does that for the records the phone signs). The
  same goes for alerts: any device signed in to the same Apple Account with Malinois can
  raise a genuine tamper or disarm alert on the owner's other devices, since an alert
  carries no proof of which device sent it. Tamper alerts after a burst's first three arrive quietly, whichever
  device sends them: while one of your armed devices raises a long run of alerts, another's tamper alert in that time
  arrives quietly too, until ten minutes have passed since one sounded.
- **Where the data lives:** local evidence uses iOS Data Protection as described under
  [Evidence at rest](#evidence-at-rest). Cloud fields, media and device backups have
  separate protection rules; see [Encryption and backups](#encryption-and-backups).
  Malinois does not require a particular ADP setting.

</details>

<a id="protection-tiering-free-vs-pro"></a>
<details>
<summary>What uploads depend on</summary>

Malinois is free, and there is nothing to buy in it. Detection, on-device capture, the event log, the PIN's lockout and
the siren work without iCloud. **What Malinois uploads depends on iCloud:** on verified iCloud access, on
*iCloud backup*, and on a connection. The "two-shot exfiltration races a power-off" design below applies only then, and
delivery can fail. If a device without them is lost or wiped, Malinois has no cloud copy of its events to restore. Device
backups may contain separate copies, but their completion and contents are not assured by the app.

</details>

<a id="pin-disarm--evidence-access"></a>
<details>
<summary>PIN (disarm + evidence access)</summary>

- **What it gates.** A PIN, 4 digits by default or 6 (an existing 5-digit PIN keeps working),
  is required to **disarm** and to **view the event log**, so a snoop who reaches the app
  can't stop monitoring or delete evidence. Since 1.8.1 it is also asked at the ARM tap when it
  has not been entered correctly for 14 days (ADR 0054): the time of the last correct entry, or
  of the PIN's setting, is kept beside the hash in the Keychain (this device only); a Face ID or
  Touch ID open never counts, and a missing, unreadable or future time asks. Setting one that is among the easiest to guess
  (repeated digits, runs like 1234, repeated pairs, mirror images, keypad lines, years)
  draws a warning with "Use Anyway" (1.6); nothing is blocked. The setup screen also advises
  a code different from the iPhone passcode and the Guided Access passcode.
- **How it's stored.** As **PBKDF2-HMAC-SHA256, 120,000 iterations**, with a per-install random
  16-byte salt, in the Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
  The PIN itself is never stored. Comparison is constant-time.
- **Legacy hashes upgrade in place.** Hashes written by older builds (a single salted
  SHA-256) are verified, then upgraded to PBKDF2 on the next correct entry — no lockout,
  no reset. **Both hash generations depend on the stored salt, and verification is
  strictly read-only**: a lost or malformed salt fails closed and routes to
  device-authenticated recovery, rather than minting a replacement salt over the gap —
  which could never match, silently bricking the PIN (fourth pass, R1-M1).
- **Brute-force lockout:** after 5 failed attempts the pad locks with escalating
  backoff (30s → 1m → 2m → … up to **1 hour**, doubling, and then every further wrong PIN waits
  the full hour, so guessing on the phone itself stays impractical). Each correct PIN
  starts the count again, so someone who reaches a pad between the owner's entries gets
  five tries without a wait each time. Since 1.15 each try the lockout counts is on the
  record: on the armed screen as a "Wrong PIN entered" record, or added to the capture
  already under way when that capture ends, and on the other screens as a status entry.
  If Malinois is closed or crashes, or the phone restarts, before that capture ends
  (seconds, or up to about two minutes with Until clear), the lockout still counts the
  try but the capture's record does not show it. The counter lives
  in the Keychain, so **killing the app does not reset it** (while the Keychain accepts the write; if it
  refuses one, the count lasts for that run of the app), and the remaining wait is
  measured against the **monotonic uptime clock, not the wall clock** — so moving the
  device's date forward can't skip it, and a reboot is a dead end rather than a bypass
  (the full argument is a few bullets down). That clock does not run while the phone is
  asleep, so a wait can last longer than stated. Since 1.17 a wait from before a restart normally never
  comes back; until 1.16 it could, for up to an hour. A correct PIN clears everything — a
  property of `KeychainService.verify` itself, not of any screen. One honest consequence,
  stated so it reads as design rather than a bug: a snoop's failed guesses lock the pad
  for the **owner** too, siren included, until the backoff passes — the wait is the price
  of the brute-force defense, and nothing on the pad shortens it, for the owner either; what a
  restart does is explained below.
  A stored deadline that is not one the app could have written (damage) is replaced by a fresh
  one from the failure count, so the pad is locked for the right time, never for good and
  never not at all (since 1.8.1); a deadline in an older version's format that lies further
  ahead than the longest wait counts as damage too. A damaged failure count at the largest
  number the app can store stays there, and the next wrong PIN is refused with the full
  hour's wait instead of crashing the app (since 1.8.2).
  On the armed screen a wrong guess also attempts a **"Wrong PIN entered"**
  event with a front-camera still (whoever is typing faces it),
  eligible for authorized upload and notification like any trip — the owner's own typos
  included; an attempt typed while a capture is still running is added to that capture's record when the
  capture ends (one typed while Malinois takes a flood's timed photo, a Signal loss entry's photo or the one retry
  of an interrupted capture is a record of its own); if Malinois is closed or crashes, or the phone restarts, before
  then, that record does not show it.
  The lockout itself is unchanged, the right PIN adds no record of its own (the "disarmed"
  audit record already stands), and a PIN found wrong on any other PIN screen (Home's
  four, Change PIN, a set-aside log's Delete, the one that stops an automatic re-arm and
  the one that resumes after a reinstall) writes a status entry naming the screen on the
  phone, with no photo and no alert (since 1.15). With iCloud backup on, a phone
  whose iCloud access is verified starts its upload at once, as for the other status
  entries, and it is off the phone once iCloud accepts it; the resume screen's entries
  come before a reinstalled app's first verification and stay on the phone, as everything
  recorded then does. An entry refused without a PIN being compared (the Keychain
  unreadable, or a lockout already in force) is no guess and records nothing (since 1.8.2).
- **Durable writes.** Keychain writes **update in place** rather than delete-then-add,
  so a failed write (e.g. one attempted while the device is locked) can't destroy the
  PIN hash or silently reset the lockout counter. And "no hash on file" is only
  treated as first-time setup on a genuine fresh install: if setup was completed
  before but the hash is readably missing or malformed, re-setup is **gated behind device
  authentication**, so a stranger can't just set a new PIN and open the log.
- **A surviving PIN is kept across reinstall (ADR 0040).** Missing local setup markers
  or a missing event log never authorize deleting a PIN. Entering the existing PIN repairs
  setup. Its rate limit remains in force. “Forgot PIN?” explicitly requests Face ID,
  Touch ID, or the device passcode before a replacement can be chosen; ordinary disarm
  stays app-PIN-only. The old credential stays stored until the replacement succeeds.
  Cancellation, backgrounding, unavailable device authentication and failed writes do
  not complete recovery. No device passcode means device-authenticated reset is unavailable.
  Known prior setup or surviving local evidence without a usable PIN requires recovery;
  the journal, media and attachment intents count even when `events.json` is absent.
  Empty directories alone do not count; filesystem inspection errors take the conservative
  recovery route. Recovery does not delete evidence. Since 1.8.1 a recognised reinstall (a
  surviving PIN, no setup marker and no earlier local evidence) leaves one status entry, "Malinois
  was reinstalled: its earlier event log was deleted with the app", normally written at the first
  successful iCloud verification, tied to that account so that with iCloud backup on it
  uploads like any status entry. It can also stay on the phone. A
  damaged credential leaves none, and the entry raises no alert.
  Locked Keychain reads, unexpected errors and missing success payloads defer judgment.
  Only an explicit item-not-found result is absence. Verification does not count an
  unreadable credential as a wrong guess or mint a salt over it. A malformed hash or salt
  remains a recovery case, while a sealed component prevents classification entirely.
  Local PIN recovery does not itself grant permission to access cloud history.
  Debug builds expose a recovery preview inside authenticated Settings for cancellation
  checks. It uses the same device-authentication view, but success only updates the preview's
  message: it cannot reset the PIN, repair the setup flag, or unlock another screen. The
  preview and its entry point are compiled out of Release builds.
- **Design note — why a reboot is not a rate-limit bypass.** Two AI reviewers have now
  read the reboot note above and concluded that force-restarting clears an in-progress
  lockout and lets guessing resume, then proposed adding a *wall-clock* deadline alongside
  the uptime one. Both halves are wrong, so the reasoning is spelled out here:
  1. A reboot normally clears the current *wait* (uptime is monotonic and resets at boot), but it
     drops the attacker at the **device-passcode prompt**, not at the Malinois PIN pad. After
     a restart iOS demands the device passcode before first unlock — biometrics don't apply,
     and `WhenUnlockedThisDeviceOnly` keeps the counter and the hash unreadable until then.
     A Tier 1 attacker doesn't have that passcode, so the cleared wait is unreachable by
     exactly the attacker it would benefit; one who has it (Tier 2) needs no guesses at all,
     since after a reinstall the passcode alone sets a new PIN. The failure *count* survives regardless, so even
     an attacker who could get back in faces a longer next lockout, never a shorter one. On an
     iPhone with no passcode there is no such prompt, so there a restart does allow one more
     guess (*No passcode at all*, above).
  2. A wall-clock floor would be strictly **weaker**, not stronger: a wall deadline is skipped
     by moving the device clock forward, which is the F-09 attack the uptime clock was chosen
     to defeat. Adding it back would reintroduce a bypass that needs only Settings access, in
     exchange for defending one that needs the device passcode.
- **Design note — the iteration count.** A 4-digit PIN has only 10,000 possibilities (a
  6-digit one, a million), so no key derivation can protect it from an offline attack:
  anyone holding the hash and salt could try every 4-digit PIN within minutes. PBKDF2
  only raises the cost of each try. What keeps the hash out of reach is the Keychain:
  the item is this-device-only and unreadable while the phone is locked, so a device
  backup carries no usable copy. On the phone itself, the lockout above is what stops
  guessing.
- **Anti-observation (opt-in): scramble the PIN pad.** A snoop watching a disarm — the
  core anti-snoop scenario — could learn the PIN from finger *positions* alone, and fixed
  layouts also leak via smudge or thermal residue on the glass. An optional setting
  randomizes the disarm/gate keypad's digit positions on each presentation (✓ and ⌫ stay
  put; only digits carry information), defeating positional inference. It's **off by
  default**: it costs muscle-memory speed, which matters when disarming a sounding siren
  under stress, so it's the owner's choice. It composes with the pad's automatic submit
  (below). VoiceOver reads each key's digit,
  so scrambling doesn't harm assistive navigation.
- **While iOS says the screen is being recorded or mirrored, Malinois's PIN keys don't
  light up when tapped.** Malinois then says so above the pad and on the arming screen, and
  a recording or the mirrored screen shows the dots filling: the PIN's length, not which
  keys were tapped. What it cannot hide: a key tapped in the instant a recording starts can
  show lit in its first frame; with VoiceOver on, VoiceOver's cursor shows each key it
  reads; a camera, or a person watching the hand, sees what the hand does.

</details>

<a id="evidence-integrity"></a>
<details>
<summary>Evidence integrity</summary>

- The **event log has no individual-event delete control** and is PIN-gated. This
  does not make it an indefinite archive: local storage budgets can evict events,
  and PIN-protected cloud cleanup can remove eligible old full media and heartbeat
  trails. The cloud cleanup floor does not protect local records from count or byte limits.
  (The Home button's event *count* shows without the PIN — a deliberate glanceability
  trade: it counts the log's records, including those mirrored from the owner's other devices,
  so someone with the owner's iCloud account can add to it; it reveals volume, never content. Since 1.4 it counts only the records
  that are new since the Event Log was last opened or closed. Opening the log takes the PIN, or
  Face ID or Touch ID where the owner turned that on for the log. Records can also drop out of a
  full log before anyone reads them, so a button without a count doesn't mean that nothing happened.
  The acknowledgment happens before the authenticated navigation transition; cancelling a PIN
  prompt or receiving a late cloud result after closure does not clear unread records.)
- **Since 1.17 the top of the Event Log says when it was last opened before now** (ADR 0124), what came since then, and how many
  entries it has; the first time you open it after the update or a new install, only how many. If you don't recognize the time, somebody
  else may be able to open your log: change the PIN, look at who can use Face ID or Touch ID on this iPhone if you turned that on for the
  log, and read every entry since you last looked yourself, since what somebody else has opened no longer says "New". "Unknown" means
  that it was opened and Malinois cannot say when; treat it the same way unless you know why. A time you recognize is no proof that nobody
  else opened the log: only the last opening shows, and it does not say who. An orange row says, once, that entries of this phone's own
  dropped out of a full log before anybody had read them. Malinois puts none of this in an alert, a share or iCloud; the iPhone's own
  backups can contain it, as they can the log.
- **The screens that show the log or change settings are PIN-gated too.** Once a PIN exists, the Event Log,
  Settings, and *Test sensors* all sit behind the same gate (Home and the arming screens show status without the
  PIN, such as iCloud, Guided Access and the camera; the arming screens also say when some protections are off for the
  armed session about to start, such as Cross-device alerts or Camera). Before then, a new install's welcome screen opens Test
  sensors with **See it work**, only when Malinois finds no PIN, no events and no sign of an earlier install, so
  there is nothing yet to protect; it records nothing (1.13, ADR 0086). The owner may opt the two READ surfaces —
  the Event Log and Test sensors — into Face ID, or Touch ID on an iPhone SE (off by default);
  **Settings never accepts a face or a finger, whatever the toggle says**: it is a *write*
  surface (tripwires, response mode,
  cross-device alerts, the retention purge), and a presented face reconfiguring the
  protection posture is exactly what the boundary exists to prevent (eighth review, M1). Since
  1.8.1 the opt-in is bound to the faces or fingers enrolled at that moment: iOS's enrolment
  state is kept in the Keychain (this device only) when the toggle is turned on, the pad offers
  the biometric only while the current state matches, and a face or finger added or removed
  since, with the iPhone passcode or otherwise, turns the unlock off before any prompt, with a
  caption saying so and, since 1.17, an entry in the log; the PIN opens the log as always, and Settings (behind the PIN) turns the
  unlock on again, binding it afresh (ADR 0056). An install updating with the unlock on is asked
  to turn it on again once. Since 1.8.2 a face or finger opens only the screen whose pad asked for
  it: an answer that arrives after that pad closed, after the app went to the background, or
  after a newer request opens nothing (until 1.17, with one exception). Only a face or finger enrolled on the iPhone can succeed. A tapped tamper alert asks for the PIN, a face
  or a finger before it opens the Event Log.
  Viewing is a convenience; the security boundary is unmoved: disarm, stopping a recovery
  re-arm, and ordinary PIN changes require the Malinois PIN. Behind those two gates a face or
  finger can also share an event's evidence or a set-aside log, download an event's full photo
  or clip from iCloud, and dismiss the Event Log's notices; it cannot delete a set-aside log. Since
  1.13 such a download never removes older photos and clips: one that would take the phone over
  its storage limit is not saved, and the event's screen says so. Explicit Forgot PIN
  recovery is a separate flow: device authentication can authorize a replacement,
  but does not separately grant iCloud access. Inside a Guided
  Access session the Face ID offer is skipped entirely and the pad stands with a caption:
  iOS defers the biometric sheet under GA without erroring, and pre-fix the
  queued request left the privacy cover over the pad — a fail-closed hang, but a
  dead-end. Test sensors records nothing, but it lists
  exactly which tripwires are enabled and renders their live thresholds — the same
  reconnaissance the Settings gate exists to deny — so gating the log and Settings while
  leaving it open would have been an inconsistency worth nothing to the owner and quite a lot
  to a snoop holding the disarmed device.
- **Design note: the outbound links.** The app's only links to the outside sit in Settings, behind the PIN
  and reachable only while disarmed, so following one is harmless: Help & FAQ, the privacy policy and the
  public source on its Help & feedback page and, since 1.17, the App Store's review page for Malinois at
  the foot of its first screen. Nothing on the armed screen can leave the app: under Guided Access that is
  precisely what the single-app lock exists to prevent, and a link there would be a door. The four
  destinations live in one place in the code (`AppLinks`), HTTPS on three pinned hosts, so they cannot
  drift from the App Store Connect entries or be quietly repointed. Under Guided Access the help page says
  that a tap will do nothing and offers copy-the-address instead, and the review row is not shown. Opening
  the review page sends nothing from Malinois, which never learns whether a review was left.
- **Design note — no log chain; signed records instead.** A tamper-evident log chain
  was built and removed. It was removed because it could only detect attacks the threat
  model already excludes, and on a real phone it raised false "tampering" warnings,
  which for a tool like this is worse than the gap it closed. Since 1.10 the phone
  signs its records instead, with a Secure Enclave key certified by Apple, and the
  signatures are checked outside the phone, so that a reader who does not trust the
  phone's storage can check an exported record ("Evidence someone else can check",
  above). The app has no individual-event delete control, and its cloud cleanup
  preserves facts and recent evidence, but those app policies do not make local or
  cloud records immutable. CloudKit account isolation does not prove which device
  created a record or that an authorized client has not altered it. Wholesale cloud
  loss can be noticed on a later check; absence alone does not prove tampering.
- **Retained first-hand facts and annotations.** The core facts of an event —
  `id`, `startDate`, `motionTrace`, `audioTrace` — are
  `let` properties in the event value. Other fields change during capture, coalescing,
  attribution and synchronization, including: `triggeredSensors` (flood coalescing folds later sensors into the open event),
  `endDate` and `sustainedCount` (how long the handling went on), and `ownerAttributed`
  (set when a correct PIN follows, so an owner disarm is *labelled* rather than removed).
  Storage caps can evict entire records. For records that remain, a re-downloaded full-resolution capture *attaches* media to an event, never
  replaces or removes anything — and that survives later refreshes: when a newer cloud
  copy supersedes a mirror, it inherits the locally-downloaded media reference rather
  than erasing it (eighth review, M3). Store updates as a class preserve monotonic
  fields: owner attribution and an advanced sync state can never be walked back by a
  stale in-flight copy (sixth review, F2 — ADR 0006), and since 1.8.2 neither can the capture-loss mark,
  which a copy held on another device takes from any later copy of the event. In 1.9 this also covers a full capture
  pruned locally whose last cloud copy was subsequently lost; it does not claim that the capture never uploaded.
- **Disposable upload thumbnails:** from 1.9, launch removes abandoned temporary JPG copies named by the uploader,
  while preserving active uploads, unrelated files and symlinks; older unlabelled temporary copies remain for iOS to purge.
- **Two-shot exfiltration** races a power-off: the instant a tamper is
  logged with verified cloud access, iCloud backup on and an eligible account binding — for *every*
  capture mode, *before* the camera capture even starts — a tiny
  metadata record ("the fact") starts uploading at `.userInitiated` QoS; the full-res media (and a thumbnail) follow. Every push attempt is
  **deadline-bounded**: 20 s per attempt, and since 1.8.1 a record carrying a photo, clip or
  thumbnail restarts its 20 s whenever bytes move, within a ten-minute cap (a photo or clip that needs longer is cancelled and tried again, so on a slow connection a long clip may not upload while its record and thumbnail do): a network path that *stalls* without failing — CloudKit's
  own resource timeout is measured in days — is cancelled and counted as a network-class
  failure, so a stall can neither wedge the per-event pipeline nor mute the
  observed-failure escalation by never technically failing (sixth review, F1). The
  account-status preflight ahead of each push is bounded the same way (10 s), so no step
  of the chain — check or write — can hang it (fourth pass, R3-1). Since 1.9 the reads are
  bounded too: one that carries no file (the check that uploads are still in iCloud, the alert
  subscriptions' listing, a heartbeat's read) fails at 20 s, and a restore's pages and a full
  download restart their 20 s as records and bytes arrive, within the same ten-minute cap.
  Each of these reads runs on a CloudKit operation of its own, cancelled at its deadline, at an
  account change and when its caller is cancelled (CloudKit's async calls could not be stopped
  before iOS 27); the iCloud clean-up's own two reads (its beats and its server-time query) keep
  their deadline and their account-change cancel, nothing cancelling their tasks. Before, a read that stalled held its caller for the session: a stalled check stopped
  every later retry of the pending uploads (ADR 0075). Since 1.10 the watch app's two reads, its account check and
  the alert subscription's listing, have the same 20 s: past it the watch's alert screen doesn't keep its last answer: it says
  that it couldn't check the alerts, or goes on saying "Checking…" if it was the account check that gave no answer; the read itself cannot be stopped, so it runs on and its answer is dropped.
  The event is also queued for the on-device store before capture (an asynchronous write — a runtime persist failure raises a Home banner rather than passing silently, F6; since 1.17 it is tried again every five minutes while armed and when Malinois returns to the screen), so a successful event write can preserve the detection even if capture fails — and without
  verified iCloud access, or with iCloud backup off, that on-disk write is the whole story. A still takes ~1 s to shoot
  and write and a clip far longer, so pushing the fact first (not just for clips)
  gives metadata a head start in every capture mode, without a delivery guarantee. Since 1.8.1 every push, and the
  task that starts one, holds a background-task assertion from its first step, the identity lookup included,
  so a lock or a kill in the same instant finds iOS's extra time already asked for; it used to be asked for only
  after the lookup and the per-event queue wait (ADR 0075). In 1.9 the cloud coordinator owns this work. Each finite
  task also retains its engine host through completion and cleanup; the persistent host and callbacks remain weak.
  The trip responder owns capture coordination, including one shared claim for flood, blackout and retry stills.
  Admitted responses retain the same engine through capture, stored-file updates and the cloud handoff. A parked
  interruption retry remains weak until its queued task finds a live host and the current session/slot; timers and
  camera callbacks do not keep an idle engine alive. Event binding, journaling and fact-upload scheduling still precede capture,
  and no new delivery, recording or background-execution guarantee follows from this separation.
  Arming progression similarly has its own timers and state owner. Its permission request retains the engine through
  the answer, while idle timers and review callbacks remain weak. Countdown/calibration publications keep their
  synchronous ordering, and the engine retains physical monitoring start, disarm and the existing recovery marker policy;
  moving those boundaries adds no permission, bypass or stronger crash-recovery guarantee.
  **Writes for one event are serialized within one run of the app** (ADR
  0075): each starts only after the previous write for that event has finished or timed out, in the order they were
  asked for, and since 1.8.2 each sends the event as the phone's log has it at that moment; a
  write carrying less evidence than one already sent in the same run is refused (after a relaunch Malinois has no
  record of what it sent before, so nothing is compared across the stop); different events'
  uploads stay concurrent. A save that times out is cancelled, not recalled: the app cannot see whether iCloud still
  applies one it had already received.
- **Partial camera evidence.** A Both-camera attempt keeps each successfully saved capture
  and records why front or rear coverage was missing, including a file that could not be
  saved or fallback to the front camera. These are original-attempt reasons and remain after
  a later retry. The encrypted metadata carries them to compatible receiving versions; older
  versions ignore the extra field. A receiver that already has a same-revision sparse record
  accepts newly present `captureFailure` on an equal revision; this is a specific
  enrichment rule, not a general acceptance of every changed field. Each camera's saved
  evidence raises the record's revision on its own, so a device that has the copy with one
  camera takes the later copy that adds the other, which can arrive after it as late
  evidence. This is not a guarantee that either camera always succeeds.
- **Bounded retry.** Because a single dropped push at trigger time can mean lost
  evidence — a device that is lost or destroyed never comes back to retry — each push retries transient
  CloudKit failures (network loss, throttling) with backoff, honoring the server's
  retry-after, but capped to a few attempts and to 4 s per wait to limit time spent
  racing a shutdown. These limits do not guarantee completion within iOS's background
  execution window. An unfinished eligible upload remains pending locally. With verified cloud access, iCloud backup on and matching account bindings, the
  pending sweep retries uploads at launch, on every
  foreground, when a network path returns, when the owner opens the log, and, since 1.14,
  every five minutes while armed. The sweep
  has no power-off to race, so it is patient where the trigger-time push is not: it
  honors the server's retry-after in full (2–120 s) from its first identity lookup on, stops handing out records the
  moment the server names a wait, and makes follow-up passes by itself until the backlog
  is up or it stops getting anywhere (at most 20 passes, 3 in a row that land nothing).
  Since 1.17 it sends the newest disarms and cancelled countdowns first, then incidents, then the other status
  entries, and what failed normally goes behind what was not yet tried. An event still goes up whole, its record
  with its photos and clips, so on a short connection an older event's record can wait behind newer events' files.
  See ADR 0075.
- **Cached account status does not replace authorization.** Every upload needs verified
  cloud access and an eligible account binding. Within that boundary, a stale or transient
  cached status is rechecked rather than disabling uploads for the whole armed session. Unknown
  ownership, a different account or unavailable authorization keeps evidence local. Since
  1.8.1 a temporary answer, from the account lookup (an account not ready yet included) or from
  iOS's account-status check (Home's and Settings' refresh), revokes nothing: it goes on record as a transient failure for the
  retry sweep. Only iCloud's answer that there is no usable account, or an error the lookup
  cannot class as temporary, invalidates the verification and the uploads in flight. A throttle
  from Apple on the lookup is an answer, not interference: it is surfaced on Home and never
  sounds the jamming siren (ADR 0076). Since 1.16 the iCloud row on Home, the arming list and the
  Event Log follow iOS's account-status answer alone; an account lookup no longer turns them green,
  and a check that a lookup or iCloud's error 36 asks for notes nothing for the sweep. While iOS says
  the account is temporarily unavailable, Home says "iCloud needs attention - check iCloud in iOS
  Settings". Malinois still sends its requests then, and they fail with error 36 (Apple asks apps to
  send none; a later release's single iCloud runner is to do that): an upload that meets it names no
  refusal and waits on this iPhone for a later sweep, and nothing is deleted on its account (ADR 0116).

</details>

<a id="evidence-at-rest"></a>
<details>
<summary>Evidence at rest</summary>

- **Encrypted at rest.** Local evidence (JSON + media) is written with **Data Protection
  `completeUnlessOpen`** — encrypted while the device is locked, unless a file is
  currently open for an in-flight upload. This is stronger than the container
  default. Media is written (and recorded clips are *moved*) into the store off the
  main actor, with the protection class applied **as one transaction with the move — a
  downloaded clip whose protection cannot be applied is removed, never left on disk
  under-protected** — so a large clip never lands in memory or blocks the UI at the moment
  of capture. Since 1.8.2 a recorded clip is raised to that protection before it leaves the
  folder it waits in (below), so one whose protection iOS will not raise stays there, whole,
  and its save is tried again the next time the app starts. Since 1.10 the signatures of evidence signing are kept
  in a file of their own beside the event log, under the same protection. The log is written as a new file each time,
  which that protection allows while the phone is locked; the signatures are appended to their file, which it does
  not, so a record written while the phone is locked is signed at the first write of the log after it unlocks (ADR
  0066).
- **Recordings waiting to be attached are protected less.** A clip records into
  Application Support/PendingCameraEvidence, which uses `completeUntilFirstUserAuthentication`:
  readable whenever the phone has been unlocked once since it started, so a finished clip
  can still be read and attached if the screen locks first. The store moves each clip out
  as it attaches it, under `completeUnlessOpen` as above, so only a clip no event took stays
  there, or one whose refused save waits for the next launch (above). A launch removes a clip
  there once it is 30 days old, unless an attachment intent names it as waiting, and the store
  keeps that intent past its own 30 days while the clip waits; while the
  intents cannot be read (they are sealed while the phone is locked) it removes none (since
  1.9; before, a waiting clip was removed at 30 days with the rest). So such a clip stays in
  this less protected folder until a launch with the phone unlocked saves it, however long
  that takes: the owner's ruling (2026-10-30), losing the recording being the greater cost. Since 1.8.2 a save that
  starts after the lock's grace period (about 10 seconds; a late camera file, or work done
  when a notification wakes the app) completes: the store flushes each file it writes without
  reopening it, which iOS refuses for a `completeUnlessOpen` file once the phone has locked.
  Before 1.8.2 such a save failed and the photo or clip was lost (found on a device check).
- **Retention has separate budgets: 500 incidents, 100 recent status entries of this phone's own, and, since 1.13,
  100 of the owner's other devices' status entries**, with the existing shared ~2 GB media cap. Arm/disarm, settings and
  interruption history cannot displace incidents, and incident flooding cannot consume status
  slots. Mirrored copies of incidents go first within the incident budget (since 1.15 after this phone's own disarm
  records, below; since 1.16 their sustained-activity copies before their other copies, so a long handling's first
  copies stay longest), and other devices' status entries keep to their own budget, so cloud input cannot evict
  first-hand evidence other than those disarm records. Incidents then discard coalesced flood records,
  synced evidence and finally pending evidence, oldest first within each class, except that since 1.17 this phone's own flood
  records are thinned out over their whole time instead; since 1.16 a record past its armed
  session's 1 GB allowance that still has its photo or clip counts as pending, as that file exists nowhere else, unless
  it is a coalesced flood record or one of the owner's disarm records, which go in their own earlier classes as
  before. Each status budget discards its oldest
  entries first, except that since 1.14 other devices' budget passes over the arm record of each device Home lists as
  armed (ADR 0088). Since 1.15 the live armed session's first 50 incidents and first 10 status entries are not taken
  while it is live (since 1.17 without the events of a noise that persists); the owner's own disarm records ("You (disarm)"),
  since 1.17 once the Event Log has been opened after
  them, go first, before other devices' copies; and when the
  limit takes any other record of the live armed session, the log says so. Since 1.17 up to ten of this
  phone's entries on a wrong PIN that nobody has seen yet stay until the Event Log is opened. Before 1.13 other devices'
  status entries shared this phone's status budget and went first, so
  a phone whose status history was full dropped each as it arrived (ADR 0088). The **newest first-hand
  row in each budget stays**, including an in-flight flood anchor, and since 1.17 so do the record of a flood that still goes
  on and an event whose photo or clip is still being taken. An event or status entry
  whose upload is running is left alone by both limits (an event's media too), and no newer
  row or media goes in its place; the limits apply again when the upload ends, by when it is
  usually synced (1.7). When the event limit removes records this phone was meant to
  upload and had not fully uploaded (incidents, and since 1.8.2 status entries; pending, or waiting for iCloud
  verification), the log
  keeps a status entry saying so, once per armed session or once a day while disarmed (kept across
  relaunches); it does not say how many. A trim made while the log loads at launch is reported
  too, normally within seconds. Since 1.8.2 the report a removal
  owes is written beside the log before the log that drops its events, and kept until it has run,
  so an app that ends first reports it at its next launch. On upgrade a
  readable legacy log adopts these limits; old status history beyond them is removed
  locally even if unsynced. Count trimming does not delete records from iCloud. The
  cloud-cleanup minimum age of 30 days does not apply to these local storage limits.
  A copy previously marked synced may no longer exist remotely; re-download is
  possible only while that cloud copy remains. Malinois does not learn which of its records iCloud's clean-up has
  emptied (this phone's, another device's, or Free up iCloud space): such a record still counts as one iCloud has, so
  past the media cap its file here can go before files with no other copy, unmarked, and its download finds nothing,
  below the cap too (a stated limit, for a later release). In 1.9, a detected cloud deletion or reset also
  schedules a cloud check for captures whose local files the storage cap already removed. If that check confirms
  that no cloud copy remains, and no photo or clip of it is back on this iPhone, the next metadata upload carries the
  loss mark and the download offer is removed.
  An inconclusive answer leaves the check owed. Since 1.8 the media cap is applied as soon as
  media is attached (a capture or a recovered file), not only at the next event:
  on a phone at the cap coalesced flood media goes first, then the oldest synced media, which can be a file downloaded
  earlier.
  Since 1.13 a download is saved only if it fits under the cap, and never removes anything to make room, so on a phone
  at the cap a capture the cap removed usually does not fit; another of your devices can download it. A
  pending capture the byte cap must discard in a storage emergency is
  **marked on its event** so the loss is visible; since 1.8.2 only when none of its files had
  reached iCloud, and a capture part of which had keeps its download instead: the file removed before it uploaded, such
  as the other camera's in a Both-camera capture, is not marked, and once the record uploads again the event can read
  **iCloud synced** (a stated limit, for a later release). Until iCloud has been asked, since 1.16
  the event says that whether iCloud has a copy is not known, unless a download has brought a photo or clip of it
  back; where the check cannot run (offline, a failed
  read, the record's account unavailable, or a restored record whose upload history is unknown) it says so for as
  long, and never claims a loss it has not confirmed (a stated limit). Since 1.16 the frame Vision compared against on
  a slow change counts toward the media cap and is never removed by it: it goes only with its record. After iCloud's copies
  are found deleted or reset, what had reached iCloud before no longer counts, nor an answer
  iCloud gave before: such a capture is checked against iCloud again before it is marked or kept.
  One exception: a
  capture whose iCloud account 1.8.1 or earlier could not tell, after a restore from a device
  backup or an update from before 1.5.1, is still marked, though part of it may have reached
  that account's iCloud. A launch-time
  sweep also reclaims media files no event references (true leaks); it deletes nothing
  while a corrupt-log backup exists — after a corruption, an unreferenced file may be
  evidence whose metadata was lost — and never touches referenced or recent files. Since
  1.7 (70) no backup is deleted automatically, and no limit deletes a file a backup refers
  to, so its photos and clips stay with it (and, while one exists, so do true leaks). Since 1.12 the owner can
  delete a backup from its screen; once the last one is deleted, the sweep runs again at later launches, as
  Delete's confirmation says. Until 1.7 (70) a launch deleted a backup 30 days old, or
  all but the newest three, and the sweep then deleted the media only that backup referred to.

</details>

<a id="detection-reliability"></a>
<details>
<summary>Detection reliability</summary>

- Tripwires latch on firing and are re-armed after the trigger or by a half-second
  sweep. That addresses stale latches, not every cause of missing sensor data. And a trip that lands
  **while a capture is already running is added to that event's record when the capture ends** rather
  than dropped: a grab-then-unplug lists both sensors even when the second step falls
  inside the 1–5 s capture window (34-review M1 — previously the one hole in
  "any enabled tripwire fires on its own").
- The **capture caller has an independent whole-attempt deadline**, including light
  and interruption queries and finalization. Expiry logs the failure, requests
  shutdown, and quarantines the camera until its old worker and shutdown drain.
  It does not prove a blocked Apple camera API stopped; a permanent stall may need
  relaunch. An arm that finds the camera still reserved this way says so, on the arming
  screen and in the arm check. From the expiry until the old work drains or the app is
  relaunched, the Vision tripwire receives no frames, and Sound detection may not work if
  the stalled capture was a clip recording sound; the other tripwires are unaffected.
  Later incidents can still be logged, but new evidence capture is refused
  while that camera is recovering. Late media retains its original event destination
  and cannot be consumed by a replacement capture, and once stored it starts an upload pass
  of its own (after any pass already running), rather than waiting for the next launch,
  foreground or reconnect. See ADR 0038.
- Clip lengths are measured from each returned movie, independently for each lens.
  Saved partial or unverified files carry a per-camera explanation; unknown duration
  stays unknown. A missing thumbnail or a delegate error alone does not discard bytes.
  Unclaimed movie files stay in protected Application Support/PendingCameraEvidence,
  outside temporary-file cleanup; a clip still recording when the app ends is not attached
  after relaunch, and whether its file plays is not known. Since 1.8.2, when a
  clip's save is refused after the store has written its intent (the record naming the clip
  and its event) and the clip is still in PendingCameraEvidence, the save is tried again the
  next time the app starts (above). A save that fails later, after the clip has moved into its
  staging file, is not tried again and the clip is not attached; the staged copy is removed
  once 30 days old. A clip refused before the intent, such as when the attachment folder is
  full, is not attached later, like any other clip still there, and one 30 days old is removed
  at launch. A separate
  pending allowance of 1,200 files / 2 GB limits admission. A clip is checked against it
  before
  its capture starts the camera, so when it is full (or contains an unreadable entry) that
  capture takes a photo instead, with one camera or with both: the event says that there was no
  room for the clip, whatever became of the photo, and Home says so. Photos do not count against
  it. A camera the armed session already keeps ready, and the
  Vision tripwire, run apart from this check. The torch lights only once a recording has been admitted; unreadable or
  linked entries refuse new recordings without deleting retained evidence. Both lenses share one reservation
  snapshot, and each movie output receives its share as a maximum file size. The limit
  is admission plus AVFoundation's stopping policy, not an exact disk reservation.
- **No arming gap after go-live.** The sensors start watching the moment calibration
  finishes — the brief "calibration complete" review the owner sees is not an unprotected
  window. A tamper during it fires normally (and drops the review straight to
  covert), rather than being missed until the review times out. Since 1.16, one exception:
  when Sound's calibration got no reading from the microphone (a call or another app using it,
  or the microphone restarting), Sound first learns the room from its next 15 readings, about a
  second and a half once the microphone works, and a sound in that time does not trip it.
  Likewise, when Motion's calibration got no reading, Motion takes the phone's resting position from its first
  reading once watching starts, so a turn made before that reading is not seen; jolts are still judged, and the
  Calibrated card says "Not calibrated: too few motion readings". The other tripwires are not affected. The scope
  is stated
  precisely (eighth review, L6): the ~3 s **calibration itself** — inside the owner's own
  set-down window, right after the deliberate grace period — is when baselines are
  learned, so power/touch adopt the settled state rather than tripping on it;
  watching begins at go-live, not at the ARM tap. This also applies to automatic
  recovery countdowns. Actions wholly inside these windows can be missed.
- **Detection keeps running through PIN entry, and an alert waits only for
  *active* entry.** Opening the disarm
  pad pauses no tripwire: motion, sound, vision and power go on detecting, with their usual
  pauses (above), and capture goes on running. The pad also replaces the
  covert touch surface while it is open, so keypresses are not themselves touch trips — the
  5-second hold that revealed the pad was already logged as one on press-down (32.R7).
  Suppression covers only the *presentation*: the capture flash and the start of a fresh
  on-screen alert, which would fight the raised pad brightness. Since 1.16 no screen light is asked
  for a front-camera capture while the pad is up, and none is made up later (the rear camera's own
  light is not affected): the armed screen never drew that light over the pad. A light already on
  when the pad opens, during a lit clip, stays on behind the pad, the screen at full brightness,
  until the clip ends, a warning starts or the phone is disarmed, as in 1.15. A fresh
  on-screen alert waits only while a keypress landed in the last 20 s (A-02/H1); the 5-second hold
  that opens the pad counts as the first keypress, and every key renews the 20 s, ⌫ included;
  since 1.15 it waits at most 30 s after the pad opened, whatever keys are pressed, and another
  30 s needs another logged hold. An idle pad past that window (it stays up 30 s past the last
  keypress; keypresses restart that only during the first 120 s, so a pad can stand to about
  150 s) and a mere touch on the glass do not make an alert wait; owner *attribution* still uses
  the wider any-touch window, but the alert's wait was deliberately narrowed to actual typing
  (F1). A warning held back this way is postponed, not dropped
  (since 1.8.2): it appears when that 20 s window ends, since 1.15 at the latest 30 s after the pad
  opened, or as soon as the pad closes without a correct PIN, whichever comes first, and only a
  correct PIN clears it. A suspected attack's alarm does not wait for typing. Since 1.15 someone
  tapping keys delays a fresh warning by at most 30 s from the pad's opening, while standing over an
  armed device whose motion, sound and vision tripwires are live.
  Detection and capture run underneath throughout; anything
  captured while the pad was open
  is flagged **owner-attributed** only if a correct PIN follows, and since 1.17 with no wrong PIN
  between them: nothing up to the last wrong PIN is flagged, nor a record that holds one, whoever
  typed it. The flag says how the handling ended, not who made each move; the pad auto-returns to
  covert on inactivity; and the tamper alert names the reveal hold only until the owner's first
  disarm from the black screen, as a tip for a new install (an install that had armed before 1.6
  never shows it; the hold opens the pad and nothing more). The suppression rule is
  presentation-only by construction: it stands in one table (`ResponseTable`), never ends an
  already-running alert/siren and only ever gates the start of a fresh one — a screen
  touch can never silence a sounding siren.
- **The siren ramps rather than suppressing.** In Siren mode a tamper alarm opens quiet,
  holds ~10 s, then rises to full over ~10 s. A trip's siren comes once its photo has been taken, normally within a
  second or two. If the camera hangs, it comes later. The owner's own disarm (a 5-second hold plus
  a PIN) normally fits inside the quiet phase, so handling your own device isn't punished — while anyone who
  doesn't disarm gets the full alarm. Each new tamper alarm opens quiet, even one that starts soon
  after the last one ended. Escalations do **not** ramp: with *Alarm on suspected attack* on, suspected
  jamming and sensor floods go to full volume immediately, and an escalation arriving
  mid-ramp overtakes it, and the alert window is extended to cover the whole ramp **plus** a
  period at full volume — otherwise the alarm would be stopped before it was ever loud. The
  ramp can be turned off (*Settings → Tripwire Response*) for instant maximum volume.
  **Siren mode uses photo attempts rather than video clips, including before the alarm
  starts** (F4), and the arming screen says so before you commit. Camera availability,
  repeated-trigger handling and capture failures can limit the images produced. Recording a clip needs the
  microphone, and a capture session with a mic input takes the app's audio session — so a
  clip capture would silence the siren. That made *further tampering quieten the alarm*:
  picking the device up fired a new trigger whose clip seized audio and stopped the siren.
  During an alarm Malinois therefore requests photos instead of clips, so capture does
  not take the microphone away from the siren. This does not guarantee a saved image for
  every trigger or uninterrupted system audio. Little is lost — a clip's audio
  track during a blaring siren records the siren. **Only the microphone is released, not the
  camera**: the video pipeline keeps running through the alarm, so the next trigger pays no
  cold start and the vision tripwire keeps watching between captures. The siren waits for
  that release, but since 1.8.1 at most about 1.5 s: a camera queue that does not answer no
  longer leaves the alarm silent, and a release that lands late makes it sound again, at the level its ramp had
  reached by then (since 1.8.2), so the quiet start is neither cut short nor begun again. Its coverage during a
  sustained alarm is bounded, stated honestly: every capture suppresses vision for ~5 s (the
  scene being recorded must not judge itself), so under continuous tampering the other
  tripwires carry detection; vision's win here is the quiet stretches and the warm restart. (Siren is
  **not** the default response — Alert, a silent on-screen warning, is; Siren is opt-in.)
- **The siren attempts to resume after an audio interruption.** Guided Access and
  iOS behavior vary: owner checks have seen both diverted calls and a call banner,
  and Siri has appeared without interrupting Malinois. These observations do not
  establish that calls or Siri can never interrupt audio. When iOS interrupts playback,
  the player can stop for the duration of that interruption. Malinois observes `AVAudioSession.interruptionNotification` and, when the
  interruption ends, restarts the alarm if it should still be sounding — **at full volume**,
  never re-granting the ramp's quiet window (so a stream of interruptions can't keep it quiet),
  and independent of the system's `.shouldResume` hint. Since 1.13 it also checks every 5 seconds
  while the alarm should be sounding and restarts it if it has stopped, at the volume its ramp has
  reached, because iOS does not report the end of every interruption. A siren the owner disarmed meanwhile
  stays silent. (Without GA, an *answered* call backgrounds the app and iOS suspends monitoring
  for the call's duration — the documented foreground limitation, distinct from this. Under GA
  behavior should be checked on the target iOS/device rather than assumed.)

Sensor thresholds and calibration reduce nuisance alarms; they also bound detection.
Small or slow movement can stay below a threshold. Motion's jolt bar is learned in the 3 seconds of
calibration: a knock, a bump or a surface that goes on moving can raise it for the armed session, up
to 0.25 g at Medium; since 1.15 the log's arm entry records the bar it learned and, when it was
raised, says Motion was less sensitive. Vision uses sampled pixel changes,
not person recognition, and can miss low-contrast or small scene changes. Its capture
suppression and re-anchoring can absorb a changed scene. Since 1.17 it also waits when the light for a photo
or clip goes off: after a lit clip it does not watch for a few seconds. On Auto battery operation,
the cold camera means Vision has no continuous frames; unplugging can change that
coverage during an armed session. Watchdog restarts do not establish complete sensor-health reporting.
These are limits to evaluate, not promises that environmental bypasses are impossible.

</details>

<a id="environmental-attacks-the-trigger-pattern-is-a-signal"></a>
<details>
<summary>Environmental attacks (the trigger pattern is a signal)</summary>

A stationary armed device pushes the viable attacks into the non-contact category,
where the tell is the *pattern* of triggers, not any single one:

- **Sensor flooding** (a vibration motor on the table leg, a loop of noise to
  overflow the 500-incident budget): a sustained high trip rate — more than 10 trips of one tripwire,
  or more than 15 triggers in all, within a minute: well above a plausible *human* tamper rate (~6/min),
  though a phone carried without pause can reach it, since Motion trips again as each capture ends — is
  treated as an attack. This is checked **both per-sensor and in aggregate**: an attacker could
  otherwise stay under the per-sensor bar by alternating two sources (say a motor and a
  speaker at ~8/min each), and every one of those trips would become an ordinary event,
  indistinguishable from real evidence at prune time and quietly pushing genuine events
  past the retention caps. The aggregate check counts *triggers*, not raw sensor trips,
  so a genuine tamper firing motion + touch together still counts once (F3);
  handling that goes on for most of a minute can reach the limit, as above. Repeats **coalesce** into one "sustained
  activity" counter event instead of hundreds, and, with *Alarm on suspected attack* on, the app **goes loud** (abandons Stealth with an on-screen warning; the siren joins only in Siren mode — suspected jamming is the one escalation that always sirens); with it off, an alert or siren already running stays up while the trips go on (since 1.8.2), and one that faded in a pause longer than its window (8 seconds, 28 with the ramp) comes back with the next trip (since 1.17; before, it stayed off for the rest of that handling). **Since 1.17 something new in a long handling stands out:** another tripwire than the one that keeps tripping, such as the cable pulled while the phone is being shaken, normally has a record of its own, with its photo or clip and its alert; its next trips within a minute may only be counted. Crucially, coalescing suppresses **log spam and upload volume, not
  evidence**: capture continues on a bounded cadence (a photo every ~20 s) so a real
  tamper that looks like a flood still gets capture attempts, subject to camera
  availability and the cadence limit. Each of those photos is its own record, so with
  cross-device alerts on, each also alerts the owner's other devices and the paired watch, about
  every 20 seconds while the flood lasts, normally without a sound after the first three (ADR 0061). A
  **byte-aware retention cap** keeps synthetic clips from filling storage (their log
  entries are kept), and **both** the media (byte) cap **and** the event (count) cap
  prefer dropping coalesced flood records before ordinary incidents. This reduces
  displacement; it does not prevent sustained below-threshold activity or ordinary
  storage pressure from eventually evicting old evidence, including pending records. Since 1.15 an armed session's first
  50 incidents (since 1.17 without the events of a noise that persists) stay while it is live, so on a full log the first ten minutes or so of a long handling at the start of an
  armed session, and its latest photo, remain, and so do a visit's first records when they are among the armed
  session's first 50 incidents, their photo files still under the 2 GB storage cap; past those, its later records go as
  before, and the log says so. A long flood then takes this phone's older records marked You (disarm)
  that have been seen (since 1.17),
  other devices' copies first, all of them if it lasts, and at
  most 51 other older incidents. Since 1.17 its own photos, and those of older floods, are then thinned out over their whole
  time, so that a visit in the middle of a long noise normally keeps some; don't count on every photo of it. The
  coalesced counter's *disk write* is itself throttled (~2 s cadence), so a flood can't be converted into a
  whole-log-rewrite storm (F2). The final count is
  written, and with iCloud access verified and iCloud backup on sent to iCloud, when the flood goes quiet, the owner disarms or, since 1.17, Malinois leaves the
  screen; while the flood lasts iCloud and the other devices can be a minute or more behind with the count, not with a
  tripwire that joins. If Malinois stops unexpectedly during it, they can stay behind, and the count on this iPhone can miss the last trips.
- **Audio baseline poisoning** (a slow noise ramp to walk the trip bar up and mask
  handling sounds): the rolling baseline may adapt for legitimate ambient change but
  is **clamped to the calibrated quiet + a fixed drift** — including the warm-up
  window right after `start()` (and after every siren stand-down), which sets the
  initial rolling value — so the bar can be moved by at most that much, never more. The
  clamp limits the bar from above only, so a microphone that is down is treated as missing
  data, not as silence: while it is not recording, its floor reading neither trips, nor moves
  the baseline, nor counts toward calibration or the warm-up. It used to sink the bar, and
  the unchanged room tripped a false Sound event when the microphone came back.
  **Since 1.17 a noise that persists is an event of its own:** when the room has slowly become much louder than it was
  calibrated and stays so for about half a minute, the log has **Sound, a noise that persists**, with a photo or clip and its
  alert, and again every two hours while it lasts; not where the room was already loud when the phone was armed. It never
  sounds the siren. A loud noise that begins suddenly trips Sound at once, as any loud sound does: separate events first, then
  one with a count ("sustained"), and in Siren mode it sounds the siren. A quieter noise leaves no event, and during any noise Sound hears only what is louder than that noise:
  where somebody near the phone matters, turn Vision on as well.
- **Vision-tripwire poisoning** (the camera watching its own field of view while
  plugged in): the obvious attacks are (a) a slow illumination ramp to mask an approach, and
  (b) creeping into frame below the per-frame threshold so the adaptive baseline absorbs the
  intruder. Against (a), frames are **mean-normalized** before comparison, so a change that
  moves every pixel by the same amount is never motion. A real change of light rarely does that: a lamp
  switched on or off can trip Vision, with a photo of an empty room. Against (b), the rolling baseline is **clamped per pixel
  to the calibrated session anchor**, and the anchor itself carries a **cumulative limit**
  that trips on its own — the AudioMonitor's drift clamp and the MotionMonitor's session-tilt
  defence, in two dimensions. The detector is suppressed around every capture (the scene
  being recorded must not judge itself) and re-anchors on resume. Every trip stores a
  `visionTrace` (changed-fraction per frame) so it can show *why* it fired. Scope is honest:
  it runs only while the camera is warm, nothing is stored while watching but the frame the slow
  check compares against, which is saved with an event only when that check trips (1.13), and
  the RECORDING indicator is already showing in that mode — the feature adds no new covert
  surface.
- **A slow, level lift.** The motion tripwire fires on a tilt past its threshold or on a jolt above
  the noise floor; a phone lifted slowly, kept level and held by its edges can stay under both.
  That is physics, not a defect: Vision (with the camera running) and the Power tripwire (on a
  charging phone) cover part of it, and Touch only when the screen is touched.
- **Camera blinding / low light**: a face-down placement with the rear camera hides
  the lens position (targeted IR is much harder) and brings its own LED light; the
  sensor traces evidence the tamper regardless of frame quality.

</details>

<a id="signal-jamming--exfiltration-blackout"></a>
<details>
<summary>Signal jamming / exfiltration blackout</summary>

The alarm described here needs *Alarm on suspected attack* on: since 1.17 that is off on a new install, and an update keeps
your setting. The Event Log's entries on a lost network don't need it.

Malinois cannot guarantee detection of every loss of service. It cannot force
bits out of a jammed radio, and iOS exposes no signal-strength API — so it detects
the **symptom** (total loss of every network path), never the cause. The
discriminators below make that meaningful for a phone left armed in one place
rather than jumpy:

- **Canary baseline.** It records whether a usable path has existed *while armed*: at arm,
  or at any moment after (since 1.14; before, at arm only). Only the *loss* of a path it
  demonstrably had is treated as suspicious — a device that has seen no network since it was
  armed never escalates on "no signal."
- **Stationary + debounced.** On a lost network alone, escalation requires no Motion trip in the 10 seconds before
  the check, as a sign the device *hasn't moved* (a moved-then-lost device is the tamper-carried-away case, which a
  trip handled with the network gone normally covers, below; with the Motion tripwire
  off nothing is checked, so a phone carried away can sound it too),
  and the loss to last 30 seconds (riding out registration flaps). Requiring loss of **all** interfaces rules out a
  lone Wi-Fi or cell blip. This is strongest with an active **cellular** connection; a Wi-Fi-only device is weaker
  (a router reboot looks the same). The check is made only while the phone is armed with no trip being handled and
  the calibration card gone: when the 30 seconds end during a trip's handling (an Until clear clip can run two
  minutes) or under the card, the loss is examined again the moment that ends, at once if it has lasted 30 seconds
  by then, so a jam timed to the last seconds of a capture is not missed (1.3.2); a trip's own end can start the
  alarm first (below).
- **Two more causes, stated in full since 1.16 (both are older).** Both need *Alarm on suspected attack* on and a network seen while armed
  (the canary baseline above), and both go loud as the next point says.
  - **A trip handled with the network gone.** The alarm starts when Malinois finishes its own response to a trip (the
    trip's record written and, with Camera on, its photo or clip taken and saved) while the phone shows no network and
    the loss has lasted 2 seconds or more by then. The 2 seconds are measured at that moment, not when the sensor
    fired, so a network lost during a clip counts. It applies with Camera off or a failed capture too, and to a wrong
    PIN typed while armed, which is handled as a Touch trip; not after a disarm during the handling. A trip with less
    loss than that gets its mode's ordinary response (in Siren mode, the quiet start and the timer), and since 1.17 so
    does one that came before this alarm last ran out its two minutes (below). In Alert or
    Stealth, a phone that someone keeps carrying may sound no such alarm though its network is gone. Its trips are
    still recorded, and the warning on the screen still shows (a stated limit).
  - **A send to iCloud that fails on the network.** With iCloud backup on, in a build with iCloud (the
    Simulator has none, and a build that has twice failed to open its iCloud container stays local-only), the alarm
    starts when the first full upload of a trip's own record fails on the network (until 1.17 a later retry, the
    record of an interruption and a flood's timed photo could start it too). That failure is judged
    twice: when the record's save fails, before its photos are tried, with the network as the phone shows it then;
    and, if that did not start the alarm, at the upload's end, after its photos, with the network as it shows then.
    Each needs the phone to show a network and be armed, a trip's handling included (not during the countdown,
    calibration or its card, nor after a disarm). So a record whose save failed while the network was gone can start
    the alarm at the upload's end, once the network is back, even if every later save goes through: a network's
    return ends an alarm already up, not a judgment still to come. That upload begins once the trip's photo or clip, if
    any, is saved, and it starts no alarm if the trip came before the last one ran out its two minutes (below). The first
    quick send of a record, the one that alerts the other devices, never starts it, and nor does a later retry: a
    record that could not be sent stays in the Event Log and goes up when it can. Failing on the network means iCloud's account
    check finding no network or no answer within 10 seconds, or the record's save meeting a network error, a lost
    connection or no response. Malinois checks the account before it decides whether the record may leave this
    iPhone, so that check alone can start the alarm with nothing sent, even for a record that stays here (on an iPhone
    whose iCloud access isn't verified, say). Only a record of the armed session live now, or one that names none,
    counts, and only the copy the upload was handed: when the record has changed since (a flood's count going up,
    say), that upload's failure is ignored. A record this iPhone has marked as fully uploaded (the record and each of
    its photos or clips) never counts; one it has not marked can, even when iCloud already has the record from the
    quick send. A refusal from iCloud (a full iCloud,
    an authentication or key problem, a throttle or an outage on Apple's side), a photo's or clip's failure on its
    own, and the uploads of status entries, beats and Signal loss records never start it.
- **Go loud.** On the gold trigger, or on either of the two causes above, Malinois **abandons covertness** in every
  response mode, Stealth included: it sounds the siren (which no jammer can block) at full volume, with no quiet
  start, and shows an on-screen interference warning, lighting the screen. Each of an armed session's first
  three escalations first attempts to write a separate **Signal loss** entry (later ones sound the siren and show
  the warning with no entry of their own, so neither the paired watch nor the account's other devices are alerted to
  them, and the fourth leaves one quiet status entry saying so: 1.15), including when a trip handled offline or a
  send that fails on the network starts the alarm. Repeated triggers during the
  same escalation do not duplicate it, and since 1.17 a lost network has one such entry, and counts once, however often its alarm
  starts. Since 1.15 an upload's failure is judged as soon as its small record fails,
  before its photos are tried, and, if that does not start the alarm, again at the upload's end: on a network that
  takes requests and never answers, the alarm comes within about two
  minutes of the tamper (about a minute after a clip ends, for a clip longer than a minute), and about 20 seconds after
  it (about 10 seconds after a longer clip ends), as before, when even iCloud's account lookup goes unanswered.
  For those first three, the timed canary also attempts a frame; paths
  attached to an existing capture keep that capture and add only the signal-loss record.
  The diagnostic's own upload failure cannot start another alarm, even if it completes
  after reconnect or in a later armed session; its record remains available for upload retries.
  **Since 1.17 the alarm stops two minutes after it started,** the warning and the siren, whatever happens meanwhile.
  Your PIN ends it sooner, and so does connectivity's return after the phone lost it; before 1.17 only those did.
  Nothing puts it back by itself. A trip that comes after it has stopped can start it again, on the same loss too; one
  that came before cannot. So a phone that has fallen silent may still have no network: the Event Log says what
  happened. It can also stop sooner, as when the phone is locked or Malinois leaves the screen: turn Side Button
  off in Guided Access's options. One that an upload's failure started while the phone still showed
  a connection (Wi-Fi up, the
  internet behind it gone) is not ended sooner by the internet's return alone, only by
  the PIN, or by the phone losing the network and getting it back. A stand-down ends the whole
  alert, a trip's
  warning and siren with it. This inverts the attack: the jammer meant to
  suppress your upload and instead triggered the loudest possible alarm. The
  escalation re-arms after stand-down. Any online transition clears the current
  offline interval and stands down this alarm. Repeated short outages can therefore
  evade the continuous-loss debounce; a reported path also does not prove CloudKit
  is reachable. Upload-failure escalation is a separate signal.
- **A lost network is in the log, with the alarm on or off (since 1.17).** When no network has shown for 30 seconds
  while the phone is armed, and no alarm started for it, Malinois writes a quiet entry, **Network lost while armed**,
  and another when the network is back, with how long it was gone. Neither takes a photo or alerts your other devices. An armed session
  records three such losses; the third entry says that its return and later ones are not recorded. A loss that sounded the alarm
  and has a **Signal loss** entry has its return in the log too, except that third one. Not recorded are a loss of less than 30 seconds that sounded no alarm, and one on a phone that has seen
  no network since it was armed. The entries say that the network was gone, not why. Another device of yours that still
  has an older version counts them as records it can't read, until you update it.
- **Retry on reconnect.** When a path returns, pending evidence with verified cloud
  access, iCloud backup on and a matching account binding is retried (metadata-first); reconnection does not confirm delivery. Events captured during a blackout are flagged
  (`capturedOffline`) to record observed connectivity, not an attacker or motive. The
  cross-device push subscriptions (tamper, and since 1.3 disarm; a test alert's own, since
  1.14, is made only by a test) are also re-established
  through the authorized cloud path on reconnect — if either failed to set up at arm (the network was briefly down then), the owner's other devices
  would otherwise get no alert for the whole session. Since 1.14 a setup that failed is also
  tried again every five minutes while armed; one that succeeded is not repeated. Caveat:
  subscription setup is a
  background task started at arm, so a tamper in the very first moments of the *first*
  arm of a session can beat it and miss the *proactive* push. If the separate evidence
  upload succeeds, other authorized devices can fetch that record later. Arming deliberately does **not**
  block on this network round-trip; the ~15–20 s of grace + calibration before monitoring
  starts covers it in practice. More broadly, as 1.16 states (ADR 0116): while a setup that
  failed is still owed, an upload does not wait for it, so an incident can reach iCloud before the
  missing subscription exists, and the other devices then never alert for that incident; they see
  it later in the event log. A later release is to order the setup before uploads.

Honesty: this infers interference, it does not prove deliberate jamming. The logged
entry says **Signal loss**. Its **captured offline** flag reflects the observed network
path; a failed request can cause escalation while the path still looks online, in which
case that flag stays false. The on-screen deterrent uses stronger wording. A simultaneous carrier
+ Wi-Fi outage is a rare false positive whose cost is an alarm that stops by itself after two minutes (before 1.17, one that
went on until the PIN). Off-device escape remains the only real durability — local copies do not
survive a device wipe.

</details>

<a id="cloud-cloudkit"></a>
<details>
<summary>Cloud (CloudKit)</summary>

**Installation enrollment.** Cloud evidence access and account-wide controls require
an installation-bound grant for the resolved CloudKit account. The owner explicitly
verifies with iOS device-owner authentication (Face ID, Touch ID, or device passcode).
Existing cloud users verify once after migration; a new installation cannot obtain a
grant from a newly selected app PIN or a surviving Keychain item.
Until verified, local monitoring remains available and cloud operations are paused.
The grant file is atomic, protected, and excluded from backups. Read/write errors,
cancellation, unavailable authentication, and unknown account identity fail closed.

Cloud service entry points, queued writes, retry pages, downloads, subscription changes,
and cleanup carry account/generation checks. Account changes invalidate pending work;
stale results cannot be applied to local evidence. Already accepted server operations
cannot be recalled. First-hand evidence is bound at capture to an enrolled account.
Since 1.8.2 the one-time rebuild after a restore from a device backup, or an update from before
1.5.1, binds no restored record: nothing the backup keeps proves which account a record went to,
so restored history remains local rather than being adopted by any account, and copies from
other devices are bound again by the next fetch. The Event Log separates
held evidence from retryable uploads and explains the hold without exposing account IDs.
This presentation is not authorization: every upload still requires a fresh account lease.
A lookup that fails for want of a network, or by its deadline, denies only that request and
counts as a network-class transient failure for the pending sweep's follow-up and the
interference verdict; only iCloud's answer that there is no account, or a different one, or an
error the lookup cannot class as temporary, voids the leases in flight (1.8.1, ADR 0076).
An explicit alerts-OFF
requires fresh device authentication; a cancellation changes neither the saved setting
nor subscriptions. CloudKit failures can leave a partial server change, which is reported.

This policy trusts this device's owner credentials. It does not authenticate the producer
of a cloud record, sign evidence (evidence signing, under *Evidence someone else can check*, does that for the records the phone signs), revoke older clients on Apple's servers, prevent app
deletion, or prevent deletion through Apple's iCloud controls. Ordinary disarm still
requires the Malinois PIN. See ADR 0076 for migration and notification-extension boundaries.


> Malinois's CloudKit evidence uploads, and the alerts that travel through iCloud, need verified iCloud
> access and *iCloud backup* on. A device without them keeps its evidence local. Device backups are a separate copy mechanism.

- Evidence goes to the user's **private CloudKit database** (`privateCloudDatabase`),
  which CloudKit scopes to the signed-in iCloud account. Malinois also applies its
  installation verification and account-binding checks. These controls do not prove
  that a particular device created a record or that it has never been altered by an
  authorized client. Developer access to a container does not grant routine access
  to every customer's private records. A developer with the appropriate container
  access can inspect and alter their own private records through Apple's tools.
  The cross-device push subscription is scoped to the owner's private database.
- **Evidence comes back, not just up (1.1).** After a reinstall — or on another of the
  owner's devices — after cloud verification, the app attempts to restore the log's facts
  and thumbnails at launch (1.3: everything the
  local cap allows when the log is empty, the newest hundred or so of each record type otherwise) and on
  pull-to-refresh, and each
  event's full photo/clip can be **downloaded on demand** from its detail view when
  account authorization permits and the cloud copy still exists. Retrieval
  fetches the photo records by their deterministic record names (no query, no schema
  dependency — ADR 0074), and a downloaded capture gets the same at-rest protection as a
  fresh one. This closes the loop: evidence that survived the device
  can be *recovered*, not merely proven to exist. A download of an event's photos and
  clips never confuses failure with absence (ninth review, R3-3): "iCloud has nothing" is
  claimed only when every slot actually answered, and a download that couldn't check
  everything says so and offers a retry instead of presenting a partial result as the
  whole story. A restore of the event log keeps what it could read when part of it fails (since
  1.16, a read that Malinois itself stopped adds nothing), and while part of it failed it is
  asked for again: while the restore owed since the install stands (or the log is
  empty), each launch asks for everything; otherwise a launch asks for a hundred of each record
  type, and the Event Log's pull to refresh, on an observed connection, for everything. Since 1.13
  Home and the Event Log say when the last pull from iCloud did not run to the end, until
  one does, and how many records in iCloud it could not read. Since 1.16 the two have rules
  of their own (ADR 0116). The line that a pull did not run to the end comes only from the pulls
  the owner is there for (Home's own, the Event Log's and Verify iCloud access's), and only
  while the account is verified this launch, as 1.15's line was: a read that fails while the
  phone still waits to confirm its account (a relaunch, iOS's account notice) says nothing, and
  Home's iCloud row explains the account. A pull Malinois itself stopped (the Event Log closed,
  iCloud's error 36) says nothing and merges nothing, so a stopped read cannot list a device whose
  interruption it did not read; and each pull reads the status entries before the evidence.
  Home can still list another phone that has stopped until a later read brings its end: when
  that phone's uploads finish in another order, when a read that does not finish brings its arm
  without its end, when this phone's log, at its limit for other devices' entries, drops the
  end, or when the end never reaches iCloud. These are stated limits until a later release. Losing the verification clears the line, and only a pull
  that asks as far as the one that failed clears it. The count of records it could not read
  comes from any pull that finishes, a launch's or an alert's too, a shorter one included (the
  deeper retry stays up); an owner's pull that did not finish shows what it counted before it
  stopped. Since 1.8.2 a
  download into this iPhone's own record asks only for the names its own upload gave its
  photos, one for each camera the record names, so a photo saved under another name cannot
  join it or give it a camera it never used. One saved under the name of this iPhone's
  own photo or clip joins a record the phone signed only if it is the capture the
  record's latest revision naming it signed, compared by fingerprint (since 1.11): one
  that differs is not added, the event's screen says so, and iCloud's copy is left as it
  is (ADR 0074). It still joins where no signature of the phone's names that photo or
  clip (a record from before 1.10, for example, or one signed before the capture was
  stored), and the Mac verifier says when a signed photo's bytes changed between the
  record's revisions. Malinois does not take its earlier records back as its own, so after a reinstall or an erase (a
  DFU restore included) the device's own
  earlier records come back as copies, labelled with the name they were stamped with, as another
  device's records are. Images that come back are cloud input, so they decode within explicit
  bounds (1.6): the size a file declares is read before any pixel is decoded, a photo over 50
  million pixels or a thumbnail over 4 million is not shown, and accepted images are decoded
  at display size. Thumbnails of new captures are made the same way.
- **Full-media retention is the owner's policy, floored for safety (1.2).** A Settings
  picker keeps full-resolution cloud media forever, prunes it manually, or auto-deletes
  it past 1, 3, 6 or 12 months (since 1.15 Keep forever on a new install, a reinstall or a new device, until the owner
  chooses, unless the device is restored from a backup, which brings back its setting; 12 months before, which an
  updated install goes on with). Only photo records (and old heartbeat trails,
  below) are
  deleted by this cleanup — it retains facts, thumbnails and audit records — and no EVENT newer than **30 days** can
  have media deleted by Malinois cleanup: the floor lives inside the purge entry point.
  Both the selected month policy and the floor use a lower bound from CloudKit system
  creation dates on existing audit/fact records. Device clock changes cannot advance
  that cutoff. An old observation delays cleanup; no usable observation means no deletion.
  This is not a fresh-server-time claim and does not constrain external iCloud deletion. (Precisely: eligibility keys on the event's age —
  a photo record that finished uploading late for an old event follows its event's age,
  which avoids treating upload delay as a new capture; eighth review, L2.) A purge whose walk couldn't
  read every candidate record reports failure, never "Deleted" alone (since 1.16 Free up iCloud space gives the count
  of events iCloud deleted a file of with the failure, when there are any) — under-deletion
  stays the safe direction, but observably so (ninth review, R3-3). The photo cleanup, manual or
  automatic, walks every device's events on the account, not only this phone's, so with several
  devices the shortest setting among them applies to all. It knows each old event by its record's name, whose age is
  the record's own: since 1.16 a record whose event field names another event is skipped, nothing deleted for it.
  Before, the field decided, so an authorized client could change an old record to turn the clean-up onto another
  event's full photos and clips, a newer one's included. Since 1.13 the manual clean-up (Free up
  iCloud space) leaves a status entry in the Event Log when iCloud confirms at least one deletion: the
  period chosen and, since 1.16, how many events iCloud deleted a full photo or clip of (before, how many it was asked
  about), with "some couldn't be deleted" when part of it failed; Settings shows the same count, and when part failed,
  the count with that warning. A name iCloud reports already gone counts for none (before 1.16 an entry was written
  when iCloud reported any name absent, one already gone too). A batch whose answer does not come in time fails, and
  counts what iCloud answered deleted before then, under the same account. Since 1.15 the automatic clean-up
  acts only on the period recorded when Settings last closed or at an arm, or, on an install updated from an earlier
  version, the one it had, never on one still being picked in Settings; it leaves one entry the first time it deletes a
  full photo or clip under each period on each device, and none for its later daily deletions or for a period it has
  reported before. The auto modes also
  delete the per-beat heartbeat records of this phone's past armed sessions, keeping each armed session's
  latest beat (ADR 0022). A trail goes only when its armed session's last beat, by the server's
  clock, is older than the setting. The trim independently obtains the same conservative
  server-time lower bound, and the same floor lives inside its own decisions, so no beat newer than 30 days is deleted in any mode; an armed session that beat inside
  the window keeps its whole trail. Only this phone's own armed sessions are trimmed, from a list it
  keeps as each goes live: another device's keep their trails, and so do this phone's own
  from before a reinstall, which come back as copies, or before a restore from a device backup (the safe
  direction again).
- **Notification health is surfaced, not assumed (34.H7).** The cross-device alert fires
  server-side, so the *sending* device needs no notification permission — but a device
  with Notifications denied for Malinois, or a failed push registration, cannot **show**
  the alert. That state used to be invisible behind a green "iCloud ready"; Home now says
  plainly that alerts from other devices won't appear on this one, re-checked on every
  foreground because a toggle flipped in iOS Settings is unobservable while suspended. Since
  1.14 it also says when Time Sensitive is off for Malinois, when its notifications go to the
  Scheduled Summary, and when their sounds are off, each of which can keep an alert from
  another device behind a Focus, make it late or make it silent. It cannot say when a Focus itself
  has Time Sensitive notifications off, since iOS does not tell an app; that Focus then holds the
  alert. Since 1.3 (40) the permission itself is asked in context on the receiving side — Home's "Allow
  notifications" line (shown once another device's evidence has arrived or, since 1.8.2, once
  iCloud access is verified on this device; hideable; mirrored under Settings → iCloud), or the
  Cross-device alerts switch — never at launch.
- **Generic alerts preserve the enrollment boundary (ADR 0039).** The notification service
  extension immediately delivers the subscription's fixed content and never reads private
  CloudKit records. Device/sensor details and Vision-only quieting from ADR 0017 are suspended
  from 1.5.1 on. Generic tamper alerts keep the subscription's sound and wording; from 1.6 the
  extension shows them Time Sensitive, decided from the subscription the push names without
  reading the record (ADR 0045), so a Vision-only trip is Time Sensitive too. Since 1.8.2, once
  three tamper alerts have arrived within a minute (counted from the extension's own record of
  tamper arrivals), the rest of that burst arrive passive, without sound, saying they are one of many, while
  each follows the one before by less than two and a half minutes (ADR 0061); since 1.15, during such a burst, the first
  alert at least ten minutes after the last one that sounded is Time Sensitive with its sound again: a re-upload after a
  deletion in iOS Settings raised one Time Sensitive alert per record. Routine arm records
  remain silent. This avoids an unenrolled background
  reader and introduces no shared authorization storage or new signing capability. Older
  installed builds retain their previous alert behavior.
- **The Apple Watch app only receives (1.6, ADR 0042 and 0043).** It registers its own push
  token, so the subscriptions' fixed alerts from the owner's other devices reach the wrist.
  In 1.6 iCloud did not send a watch a change made by its own iPhone while the watch was connected
  through that iPhone, so the armed iPhone also sends its own alerts straight to its paired watch
  over WatchConnectivity (Bluetooth or shared Wi-Fi, never iCloud), while this iPhone's
  Cross-device alerts setting is on; the message carries only the fixed alert
  text, the event's ID and its time. But for the quiet ones of a burst (ADR 0061), every relayed tamper or disarm alert the watch shows on its
  own names the event's time (since 1.8 (73); before, only when more than a minute late; since
  1.14 a record of a restart or a forced quit names when it was sent), and a relayed tamper
  alert is Time Sensitive (ADR 0045). A relayed test alert (1.14) is shown with no time and never summed
  up: one ten minutes stale is dropped (ADR 0105). One whose event is more than an hour old when the watch
  handles it, by the watch's clock, is not shown on its own (1.8 (73), ADR 0051): it joins one
  summary, which contains only how many alerts it sums up and the latest one's kind and time, lights
  the screen and taps when it starts (the ordinary level, not Time Sensitive) and then changes its
  count quietly; an old alert more than an hour after the summary last changed starts a new one.
  The watch handles relayed alerts one at a time and shows or counts each once, remembering it
  only after the post succeeded (a stop in the moment between the two, such as watchOS ending the
  app, shows it again at the next launch or wake): a later copy of one it failed to show is tried again, and a copy
  arriving while the first is being posted waits for it. Since 1.13 the watch writes down each
  queued alert the iPhone hands it, before handling it, and crosses it off once it is shown or
  counted, so an alert whose handling was cut off when a background wake ended is shown at the
  next launch or wake, even if watchOS ended the app in between; an alert whose post watchOS
  refuses three times is dropped. iCloud now sends the watch its own
  iPhone's alerts as well, a few seconds before the relayed copy (TestFlight 1.8 (74)). Since 1.8
  (75) the watch pairs the two by the event's ID, which iCloud's push carries in the name of the
  record that fired it (ADR 0052): the watch's alert extension shows iCloud's tamper copy Time
  Sensitive, as the iPhone's does, or quietly when the relayed copy of the event already tapped or when it is one of
  a burst (ADR 0061; relayed tamper alerts under an hour old follow the same rule, counted apart, each once it is shown); the
  watch app posts the relayed copy as before, a tamper Time Sensitive with sound, whatever the list contains, then
  removes iCloud's copy from the list. (In 75 and 76 it posted the relayed copy quietly when iCloud's copy was listed
  as loud; on the owner's watch, with the app closed, tamper alerts then came with no tap: a listed copy need not
  have tapped. Since 77 it does not.) It also tidies the list
  when an iCloud push wakes it (the remote-notification background mode; whether and when is up to
  watchOS), when it opens, and when a repeat of a relayed alert arrives; every clean-up read of the list has a 2-second
  deadline, and the alerts handed over in one run share 2 seconds for their reads of it before they are posted; past
  either, a relayed alert is posted as in 74. The watch asks for an
  alert for each copy it shows on its own: one when the relayed copy comes first (iCloud's then comes quietly); two
  when iCloud's does, the usual order with the watch app closed; two also when they arrive within a moment of each
  other, when the first was cleared before the second arrived, when the extension could not read the list, and for
  an old event, whose iCloud copy and the summary's first post both ask for one; later summary updates are quiet
  (ADR 0051). watchOS and the notification settings (haptics, Time Sensitive, a Focus) decide the actual sound and
  tap. One entry per event, subject to the deadline and the clean-up limits above. The setting is per iPhone: turning alerts off from another device stops the iCloud
  alerts at once, but this iPhone keeps relaying to its own watch until its own switch is turned
  off, and its next arm restores the subscriptions as before. The log read at unlock after a launch
  while the phone was locked is not relayed again. The watch reads no event records (its one server call lists the
  account's subscriptions to confirm the tamper alert exists), writes nothing to iCloud, never arms or
  disarms, and compiles none of the iPhone app's cloud code; a release check pins that, for its alert
  extension too, which reads only the push and the watch's list of notifications and keeps
  one short record of its own: the times of the tamper alerts that reached it in the last hour (at most 50) and of
  the last that sounded, so that the rest of a burst of alerts arrives quietly (ADR 0061). On the watch it
  keeps only the last alert's time and path, the same kind of record for relayed tamper alerts and, in one record,
  the identifiers of the newest 500
  relayed alerts shown on their own and of the 1,000 summed up with the newest events (with those
  events' times), and the current summary; and, until each is shown, at most 100 alerts handed
  over (each one's kind, its event's ID and its time). Opening an older alert from the watch's Notification Center
  makes it the watch app's **Last alert**, at the time it was opened, until a later alert arrives (a stated limit, for
  a later release). Nothing reaches the wrist beyond the fixed alert text, the event's time and
  a summary's count, so the watch needs no Malinois PIN: its own passcode
  and wrist detection are its boundary. It names the iPhone app's container literally and uses
  the production push environment in release builds.
- **Heartbeat records (1.4; ADR 0020).** While an armed session is live, with iCloud backup on,
  online, and authorized for its cloud account, the phone attempts to send a small encrypted record to the owner's private iCloud every five
  minutes, one created once for each beat and one per armed session that is saved over. Another of the
  owner's devices shows on that armed session's arm record when the phone was last heard from, by the
  server's clock, and since 1.14 lists the phone on its Home with the battery level the beat carried (ADR 0107).
  If a prior beat reached iCloud and remains available, it provides a
  last-heard time even if the phone never returns; it is not the exact time monitoring stopped. A beat that cannot be sent is
  dropped, never sent late: a gap is a gap, not a backlog. A gap is a fact with a time, not a
  verdict (a lost connection makes one too), and it never sounds anything on the phone. Since 1.15, two beats in a
  row that get no answer from iCloud (a lost connection or no reply in time, its account lookup included) while the
  phone shows a network, when each is sent and when its result comes, leave a quiet status entry, and the first beat
  after them that reaches iCloud with a network showing in the same way another (a beat sent or answered with no
  network counts for neither), with how long, counted from the first of the two and leaving out any time Malinois was
  off the screen; that length can include time with no network, when no beat is sent (at most three such stretches
  per armed session, the third one's end not recorded); a beat refused for a
  full iCloud names it on Home. When you tap ARM (not when Malinois re-arms itself after a relaunch), with
  backup on and verified iCloud access, an empty record of this type is saved and then deleted, to check that iCloud
  can take a save; the delete is best effort, so a lost connection can leave that empty record in iCloud.
  CloudKit can observe these records' existence and server timing. Their content follows
  the [encryption rules below](#encryption-and-backups), including the ADP distinction.
  In the retention setting's
  auto modes, once an armed session's last beat is older than the setting, the armed session keeps only its latest
  beat (ADR 0022): the time it was last heard from stays, the gaps in its old trail do not.
- **An encrypted-data reset is recovered, not looped on (34.H13).** If the owner resets
  their iCloud encrypted data, Apple purges the app's records and saves start answering
  `zoneNotFound`. That is classified as a refusal (never a siren — ADR 0001), and the
  recovery requeues eligible FIRST-HAND events this device still has, with a Home
  notice saying the cloud copies were cleared and, since 1.17, normally an entry in the Event Log. Uploads require verified cloud access
  and the original account binding; unknown or different-account evidence is not adopted.
  Requeueing is not confirmation that a new upload succeeded. The
  recovery runs at whichever cloud write first sees the signal — evidence, fast fact, an
  arm/disarm record or, since 1.15, the check when you tap ARM — so a reset can't sit
  detected-but-ignored through a session with no tamper events (fourth pass, R3-2).
  Mirrors are deliberately excluded (eighth review, M4): the capturing device owns its
  evidence's re-upload — re-publishing a mirror would stamp this device's name on another
  device's evidence and could race the capturing device's richer copy. This is the one
  sanctioned exception to sync-state monotonicity — a deliberate global truth-restoration,
  not a late duplicate's failure.
<a id="encryption-and-backups"></a>

**Encryption and backups**

- **Cloud fields and media.** Malinois writes event metadata through CloudKit's
  `encryptedValues` API and stores thumbnails and media as `CKAsset`. CloudKit encrypts
  asset content automatically; assigning an asset through an ordinary record property
  does not mean its bytes are unencrypted. Records written by 1.0 retain their ordinary
  fields; ADP does not convert those into encrypted fields.
  [Apple: encrypted values](https://developer.apple.com/documentation/cloudkit/ckrecord/encryptedvalues).
- **Apple access depends on the protection category.** For these encrypted CloudKit
  fields and assets, standard protection permits Apple access through service keys
  held in its data centers. With **Advanced Data Protection (ADP)** enabled, Apple
  says those fields and assets are protected end to end. This does not mean iCloud
  Keychain becomes readable by Apple when ADP is off: Keychain protection and CloudKit
  service-key custody are distinct. This describes documented capability, not evidence
  that an Apple employee viewed a recording. Malinois does not require ADP. If you want the
  evidence Malinois keeps in iCloud readable only on your own devices, turn on Advanced Data
  Protection in your iCloud settings: with it, Apple says these fields and media are protected
  end to end; without it, Apple's service keys can read them.
  [Apple: iCloud encryption](https://support.apple.com/guide/security/icloud-encryption-sec3cac31735/web),
  [Advanced Data Protection](https://support.apple.com/guide/security/advanced-data-protection-for-icloud-sec973254c5f/web).
- **Activity and timing remain visible.** CloudKit processes record identifiers,
  types and server timestamps. Record names embed event or session identifiers, and
  a purpose-specific record type can reveal an activity category. For example,
  `TamperEventDisarmV2` reveals that a disarm signal exists even though its payload
  fields are encrypted, and since 1.14 `TamperEventTestV2` reveals that a test alert was
  sent, and when (it carries no field). Payload encryption does not conceal all metadata or make
  records immutable. These protections are not a blanket defense against lawful process.
  [Apple: implicit record fields](https://developer.apple.com/documentation/cloudkit/integrating-a-text-based-schema-into-your-workflow).
- **Device backups are separate.** Depending on settings and file eligibility, iCloud
  Backup may include local app data. Backup content is protected end to end when ADP
  is enabled; under standard protection Apple holds backup service keys. Local iOS
  file protection does not determine the protection of a backup copy. “Local-only”
  describes Malinois's uploads, not a guarantee that evidence exists only on one device.
  A backup made on a computer is the same, and the Malinois PIN does not guard it: someone who
  knows the iPhone's passcode can back the iPhone up to a computer and read the Event Log, its
  photos and its clips there.
  [Apple: iCloud data security](https://support.apple.com/en-us/102651),
  [what iCloud backs up](https://support.apple.com/en-us/108770).
- **Developer access.** Malinois has no developer-operated evidence server. Cloud
  evidence resides in the user's private iCloud database; container administration
  does not grant routine access to customers' private data. This is distinct from
  Apple's documented service-key access and a developer inspecting their own records.
- **Historical observation.** On 2026-08-25 the owner reported plaintext `deviceName`
  and `duration` fields in CloudKit Console for new V2 records on a non-ADP account.
  That observation was not independently reproduced for this review and does not by
  itself establish key custody or access to other users' records. Status: explained.
  With Advanced Data Protection off, Apple holds the keys to CloudKit's encrypted
  fields, so its own surfaces can show them, the developer's Console session included;
  the rule is stated under Encryption and backups. Not re-tested with Advanced Data
  Protection on.

</details>

<a id="covert-operation"></a>
<details>
<summary>Covert operation</summary>

- Camera can't run in the true background on iOS, so covert mode keeps the app
  foregrounded with the screen forced black (brightness 0 + overlay + idle timer
  disabled). **Guided Access** (owner-enabled) locks the device to Malinois and
  restricts app-switching and ordinary power-off in the tested configuration. Call
  and Siri behavior has varied across owner tests; neither is an unconditional
  no-interruption guarantee. Guided Access remains the recommended configuration. Its Options should also disable the Side Button
  (Sleep/Wake Button on older phones): with it on (the default), one press locks the screen and suspends monitoring until
  the owner unlocks — recorded, with how long nothing was watched (since 1.8.2; since 1.15 the first five times in an
  armed session, after which the log says later ones are not recorded or sent), but nothing is watched meanwhile: on
  resume the Power and Motion tripwires compare the live state with their baselines, which catches a changed power
  connection or a tilt beyond Motion's threshold, not a change undone during the lapse or a phone moved and set down
  the same way up (README, *Enable it*). With it off, a
  press only shows the iOS banner that Guided Access is on and how to exit; the tripwires keep
  running, and ending Guided Access still needs its passcode, or Face ID or Touch ID if you allowed them in Guided Access's settings.
- **Disarmed under Guided Access, the screen stays on for ten minutes** (since 1.4,
  ADR 0021). iOS can wake a phone that slept under Guided Access into a stuck notification
  screen, so after Guided Access starts, a disarm or a cancelled countdown, or the app's return
  to the screen, Malinois turns auto-lock off for ten minutes. For those minutes a disarmed
  phone left alone stays awake on the Malinois screen that is open instead of going to sleep and
  locking. Home shows counts and times, never the evidence; the Guided Access passcode still
  keeps anyone inside Malinois, and the Malinois PIN guards the Event Log, Settings and
  the sensor test. But a screen already opened with the PIN (the Event Log, Settings, Test sensors, a PIN change)
  stays open until you close it, Malinois leaves the screen or the iPhone locks, and under Guided Access that is not
  before these ten minutes end: close it before you put the phone down (a stated limit, for a later release). With
  Guided Access off, auto-lock is never held while disarmed.
- **The arming screen keeps the phone awake, with no time limit.** After ARM, the screen
  with Start countdown holds auto-lock off until the countdown starts or you cancel:
  Malinois expects you to be holding the phone there. Left on that screen, a phone stays
  awake, unlocked and unarmed, so don't set it down there. "Before you arm", the one-time
  screen a first Start countdown brings, returns to Home after a minute without a touch;
  the arming screen does not, by design.
- **Covertness has a hard, deliberate bound: the recording indicator.** Whenever any
  capture session is live, the app shows a non-disableable `REC` badge (on the armed screen,
  in Test Sensors, since 1.7 (70) on the arming screens, where the camera can start at the
  ARM tap, and since 1.16 on every other Malinois screen, where the camera can still be stopping after a disarm, in a
  row of its own above the screen's title and buttons) and, while armed, floors screen brightness at 0.33; iOS draws its
  own camera indicator in the Dynamic Island or the top corner whatever the app does with the status bar, which stays
  hidden. The badge follows the capture sessions' own notices of starting and stopping (App Store guideline 2.5.14), so
  every camera start shows it, with three exceptions: iOS's own screens, such as the share sheet, cannot draw it;
  Malinois's privacy cover, which hides the app in the app switcher, hides it with the rest of the screen while Malinois
  is not active; and a start that a stop overtakes can run for that stop's length with no badge drawn. iOS's camera
  indicator shows in all three.
  iOS's indicator appears the moment the camera starts; the badge follows a moment later, once
  the app has seen the start and redrawn. Nothing holds a shot until the badge is drawn: it is up
  first because a capture from a camera that was not already running waits 0.8 s for the
  exposure to settle, and a camera already running has shown the badge since it started. The
  consequence is easy to understate: under the default Battery mode (*Auto*)
  on a **charging** device the camera is held warm for the *entire* armed session, so the
  badge is up the whole time — a plugged-in armed phone does not look switched off. Only
  *Battery saver*, or *Auto* on battery, gives a genuinely black screen, at the cost of a
  cold-start delay on the first frame. This is the single largest limit on covert operation,
  it is not defeatable from inside the app, and it is not meant to be: the alternative was
  not shipping. A second, smaller one: with the Sound tripwire on, the microphone is open
  for the whole armed session — metered, never stored — and iOS shows its orange indicator for the
  whole armed session (one indicator at a time: green takes over while the camera is live, verified on
  device). The screen is black; the device is not idle. Since 1.17 photos are taken without iOS's
  shutter sound where iOS allows it; in some countries it always plays.
- **The intended configuration, enforced by default.** Guided Access is what the armed
  threat model assumes; without it the app can be swiped away or force-quit and monitoring
  stops — and, found on device, even the side-button press of a force-restart
  backgrounds the session first. *Require Guided Access* makes the app **refuse to arm**
  while it is off. It shipped **off** through 1.2 so a first run worked without configuring
  iOS accessibility first; from 1.3 it ships **on** (owner ruling, 2026-09-02), because the
  one-arm lift below makes the strict default humane. The **first arm on a fresh install
  auto-applies that lift** (owner ruling, 2026-09-04, ADR 0010): a brand-new user reaches the
  countdown with no tap and no accessibility setup, the lift is logged like any other so the
  first session's record is honest about having run without the requirement, and every arm
  after the first enforces it — the post-session nudge teaches Guided Access with context.
  While a lifted arm proceeds, automatic or chosen, the arming screen and the countdown say
  plainly that anyone who picks up the phone can leave Malinois and use it unlocked, and to
  stay nearby (owner ruling, 2026-10-13, ADR 0010). A
  first arm made with Guided Access already on gets no lift and no record. Turning the requirement off for good is an explicit choice
  in Settings, and since 1.16 each arm made with it off and Guided Access off gets the same warning, as does an arm
  whose Guided Access is turned off during its countdown or calibration, which goes on: the requirement is checked on
  the first arming screen. The warning shows on the countdown, on "Calibrating sensors…", on the Calibrated card and on
  the stop PIN pad of an automatic re-arm, as Guided Access was when Malinois last read it (at iOS's notice, at the
  return to Malinois, as calibration starts and just before the sensors start); a change in the last moment before one
  of those screens ends may never be drawn. Two deliberate carve-outs: the blocked arming screen offers both
  remedies
  inline (enable Guided Access, or lift the requirement **for that one arm** — the stored
  setting never changes from the arming screen, the lift expires with the arming screen or
  session, and a lift is logged and pushed as an audit record, so it cannot be a silent
  permanent downgrade by whoever holds the unlocked phone; eighth review, M2. Repeat taps
  with no arm in between coalesce into that one record — ninth review, R3-8 — so the
  "someone poked at it" signal stands without handing the holder a mint-records-forever
  primitive) so it never dead-ends, and
  **crash-recovery re-arm ignores the requirement** — a crash can end Guided Access, and
  refusing to re-arm there would leave the device silently unprotected, the exact failure the
  automatic re-arm exists to prevent. Exiting Guided Access mid-session does **not** disarm,
  either; that would hand a snoop a kill switch.
- **Apart from Guided Access, leave accessibility settings at their defaults while Malinois
  is armed.** Several of
  iOS's accessibility features are built to act on the phone for the person holding it, and
  Guided Access does not switch them all off: Voice Control can close Malinois, and
  AssistiveTouch can lock the phone. Many people rely on these features. If you do, bear in
  mind that while Malinois is armed, they work for anyone who picks up the phone, too.
  Verified on device: a pre-enabled Voice Control session persists under Guided Access, and
  its "Close application" command can *close* Malinois. Important bounds: it does **not**
  escape GA — it can't reach another app, exit Guided Access, or touch any data — so it's a
  denial-of-monitoring action, not evidence destruction or a covert-defense bypass.
  AssistiveTouch, on before arming, keeps its button on screen under GA; a press on it is
  not seen by the Touch tripwire, and its Lock Screen item locks the phone, which stops
  monitoring as a Side Button press does. With iOS's Require Face ID on for Malinois, as in
  that test (an iPhone 17 Pro with iOS 27.3, 2026-12-19), the phone woke to its Face ID
  prompt over Malinois, and only a forced restart, which Malinois recorded, cleared it. Back
  Tap, by contrast,
  does **not** fire under GA (verified), and on that iPhone neither Camera Control (a click,
  a double click, a press and hold) nor the Action button (set to Camera, Magnifier or a
  shortcut that opens Settings) took Malinois off the screen; Guided Access has no option
  for either. Mitigation: the arming coaching instructs users to turn Voice Control off;
  with it off, the command doesn't exist. And a close-while-armed
  is no longer silent — see the interruption record below.
- iOS's own **green camera indicator** joins the REC badge whenever a session is live —
  equally non-suppressible, equally intentional: Malinois guards its own device; it is not
  covert surveillance of others. In every battery mode, eligible events with
  verified cloud access and matching account bindings attempt metadata upload before
  capture. A cold camera delays the photo/clip; it does not delay that upload attempt.
  This ordering does not guarantee preservation or delivery.

</details>

<a id="non-goals--known-limitations"></a>
<details>
<summary>Known limitations</summary>

These are out of scope by design — Malinois does not claim to defend against them:

- **Hardware force-restart.** Holding the buttons to force a restart cannot be
  blocked by any app or by Guided Access. Mitigation, not prevention: the
  early metadata upload is a race, not a guarantee of delivery before shutdown.
- **Induced shutdowns that trip no sensor.** Thermal shutdown is the one "power-off" an
  attacker can cause without touching the device: heat it until iOS kills itself — slow,
  conspicuous, and nothing in the public APIs lets an app veto it. In the same family: an
  OS crash (SpringBoard "text-bomb"-class bugs end Guided Access and the app together) and
  plain battery death. And bugs that let a nearby device crash or restart an iPhone from within
  radio range, with no touch, which Apple has fixed in iOS updates of 2026; on an iOS without those
  fixes, someone within range could end an armed session that way. None can be prevented from
  inside an app, and all of these end a session
  without a tripwire firing. On a later launch, Malinois attempts a
  "Monitoring interrupted" record and, when authorized, a cross-device notification.
  Storage and delivery can still fail. If the last entry is "Monitoring armed" but Malinois isn't armed,
  assume that monitoring was interrupted. The record normally distinguishes a **device restart** from the
  app ending (a boot-time stamp planted at arm is compared at relaunch), so a battery death or an OS
  panic reads differently from a force-quit. Since 1.15 an armed session on battery also leaves an
  entry when the battery is at or below 20% and at or below 10%, as far as iOS reports it while
  Malinois runs, so the log can show a low battery before a restart, though not what caused it. After a restart the
  record appears once the phone is unlocked (normally when Malinois is next opened), not at
  the restart: the app cannot read its own log before the first unlock. Since 1.14 the record
  is normally placed at the time monitoring last ran, which Malinois notes every five minutes while
  armed, so to within five minutes of the stop, and after a restart it also says when the
  phone started again. A phone can also be
  heated until iOS shuts it down: while an armed session is live, iOS's thermal state reaching
  "serious", and then "critical", each leaves a status entry in the event log when iOS supplies
  the notification in time (uploaded like the others). Each capture's record
  carries the thermal state it was made in, except the extra photos a flood takes on a timer,
  whose records carry none. It never sounds the siren: ambient heat looks like
  induced heat (ADR 0001). Related, found on device (iOS 26.6): triggering the
  five-press Emergency SOS flow under Guided Access froze the phone until a force-restart —
  it can end monitoring like a force-restart. Handling may trip a sensor first, but
  neither detection nor upload before the freeze is assured.
- **A compromised / jailbroken device.** With code execution, an attacker can read
  the Keychain-protected hash, the on-disk evidence, and app memory. Data Protection
  and PBKDF2 raise the cost but don't stop a rooted attacker.
- **An attacker at the unlocked home screen can delete the app,** and the on-device log
  goes with its container — no credential beyond reaching that screen, no record left. A
  Guided Access passcode holder gets there by ending Guided Access; with Guided Access off,
  so does anyone, and the first arm is Guided-Access-free by design. Guided Access is the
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
  clean-up asks again before every batch whether the setting still wants it, so Keep forever, Manual or another period
  chosen while a pass is under way stops what it has not yet sent). So a PIN-holder cannot use "free
  up iCloud space" to destroy the evidence of what they just did. What the PIN defeats is
  narrower — it stops *future* monitoring and silences the response; the GA passcode
  unlocks the single-app restriction. Recorded interruptions and notification
  attempts depend on the app running or being reopened; they cannot block deletion. Detection
  continues during disarm, and Touch cannot be switched off (ADR 0015), so a PIN-holder's
  handling — the hold that reveals the pad — normally creates a record and starts
  an authorized upload attempt (flagged owner-attributed, not redacted). The armed
  pad attempts to record each wrong PIN, joining the existing event when capture is
  underway (ADR 0014). Both attempt photography unless the camera was switched off in Settings
  beforehand, which needs the PIN and since 1.4 leaves a record of its own (ADR 0019). And every arm and
  disarm is written to the log as an explicit **"Monitoring
  armed"/"disarmed"** record, so a PIN-holder who turns protection off leaves proof of
  when the app recorded it, provided that record survives retention and storage or
  is successfully uploaded. These timestamps are not proof of an unaltered device clock.
  The one residual gap is *avoidance*, not destruction: a PIN-holder who
  disarms can then snoop with monitoring off — but even then the disarm is
  normally logged and the re-armed session has a different start time. If the phone
  stays offline and the app is deleted before uploading, the local disarm record is
  lost; a previous cloud arm/heartbeat may be the only remaining indication.
- **No network / jamming at trigger time.** The app attempts to keep evidence locally.
  Eligible evidence is retried after connectivity returns and cloud authorization
  succeeds, and, with *Alarm on suspected attack* on, a suspected blackout triggers the go-loud
  response (see *Signal jamming* above) — but if the device is destroyed before the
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
  Mitigations shipped: the arming screen tells Siren-mode users to disable **Volume
  Buttons** in Guided Access → Options (so the siren's volume can't be lowered while
  armed), and warns when the media volume is low (since 1.14 in every mode where a siren can
  sound: Siren mode, or Alarm on suspected attack on, which sounds it on a signal loss in Alert
  and Stealth too), read as arming begins and then each
  second of the countdown, right after the coaching that says to turn it up. The warning should go
  once the volume is up, but on an iPhone it has been seen to stay, and it may not appear if the
  volume is turned down there: check the volume yourself before you leave the iPhone. A volume
  lowered after the countdown shows no warning; since
  1.15, while armed in such a mode, a volume iOS reports below half (read at the five-minute check,
  at a return to the screen and as an alarm starts, as far as iOS reports it while no sound plays)
  leaves one entry in the log per armed session.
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
  which has not been tested. The countdown's low-volume warning reads the volume iOS reports for its
  current output, which with headphones connected may be theirs rather than the speaker's (ADR 0062). On an iPhone the
  warning has been seen to stay after the volume was turned up (1.16); it may also not appear if the volume is turned
  down while the arming screens show.
- **Power tripwire is bidirectional but connection-state only.** The Power / Cable
  tripwire fires on a power-connection change in **either** direction — unplugged, or
  plugged in (the latter catches a device armed on battery being connected to a computer
  or forensic tool). Which direction is live follows the arm-time state, so the single
  tripwire is never inert. Known limits, by design of the public APIs: iOS exposes **no**
  way to tell a charger from a computer, or to see a data connection at all. So a computer
  connected to a phone that is already charging may leave **no** trip, and a quick swap of
  the cable can show as one trip. Wireless charging counts as "connected," so lifting the
  phone off a Qi pad also trips. **Set iOS to ask before new wired accessories connect**
  (Settings — search "Accessories"). A new wired device then cannot open a data connection
  silently: it needs an on-screen Allow, and a computer additionally needs the device
  passcode to pair ("Trust This Computer"). The setting gates what the connection can do,
  not whether Malinois sees it. A computer the phone already trusts is not asked about
  again,
  and Malinois cannot see what it does over the cable: charge an armed phone from a wall
  charger or a power bank, not from a computer.

</details>

<a id="resilience-notes-added-after-red-team-review"></a>
<details>
<summary>Resilience notes (added after an adversarial review by an AI model)</summary>

- **The event log is never silently overwritten.** If `events.json` is genuinely
  corrupt at launch, it's preserved as a timestamped backup rather than clobbered by
  the next write. Since 1.7 (70) no launch deletes the backup or the photos and clips it
  refers to. One record that does not decode (for example a value an older build does not
  know) sets aside the whole log. Since 1.12 Home says so while any backup is still on the phone, and the
  Event Log lists each at its top: its screen shows the records it could read, read one by
  one, those not also in the Event Log with the iCloud state the file recorded ("Synced when set aside" or "Local
  only"): Malinois does not ask iCloud about them again, and the retention setting may since
  have removed their full photos and clips there. Share sends an exact copy of the whole file, with
  the photos and clips it names that are still on the phone. Delete asks for the Malinois
  PIN, however the Event Log was opened, and once the owner confirms, removes it and at once
  the photos and clips only it names. Where Malinois cannot
  tell which those are (the backup, the event log, another backup or a capture's record
  cannot be read at that moment), it deletes the backup, leaves the photos and clips, and
  says so in the Event Log. A Delete leaves a status entry in the Event Log, uploaded like
  the others: when the log had been set aside, how many records it could read, and
  how many photos and clips went with it. Since 1.13 the Delete writes a note first, so if
  Malinois is stopped in the moment between the two, the next launch writes the entry, without
  its counts. If the phone's storage is too full to write the note, the Delete still goes ahead,
  and a stop in that moment leaves no entry. While Home says the event log couldn't be read
  and new events aren't being saved, or while Malinois waits for the iPhone's unlock to read
  its event log, Malinois does not delete a set-aside log at all, since its note could not be
  saved either (since 1.14). Since 1.14 the entry is also written when the next
  launch comes while the iPhone is locked and there is no event log file yet, as after a log is
  set aside and before anything new is saved: the note waits for the unlock, where 1.13 took it
  for damaged and removed it. A backup names a photo or clip only by a file name Malinois
  gives one, a UUID and `.jpg` or `.mov`: a file under any other name, which only an edited
  backup restored to the phone can bring, is not shown, shared or deleted with it. Since 1.13
  Share also leaves out a photo or clip the current log names, which Delete
  already left alone. Nothing read
  from it goes back into the log. Once a log has been set aside, the phone has signed that its
  records left the log, and the check of every evidence ZIP this iPhone shares afterwards ends in
  problems that name them. A file that's merely *unreadable because the device hasn't been
  unlocked since boot* (Data Protection) is treated differently: a silent CloudKit push
  can background-launch the app before first unlock, and the healthy-but-encrypted log
  must not be mistaken for corruption and renamed away. The two are told apart by what
  can be read: a file whose contents read but do not decode is damaged whatever the lock
  state (a sealed file cannot be read at all) and is set aside at once; a file whose
  contents cannot be read is deferred — writes are blocked and the load is tried again
  at the unlock or when the app is opened — and is set aside only once iOS reports the
  phone unlocked and it still cannot be read. Being on screen alone is not taken to mean
  unlocked: a tap on a lock-screen alert can open the app an instant before the keys
  arrive (ADR 0016). Since 1.14 the same care covers every file Malinois reads with the log at
  launch (the journal, the record of which events are new, and its notes of work still owed):
  while any of them cannot be read because the phone is locked, the whole reading waits for the
  unlock, even when there is no event log file yet. Before, with no log file, those files were
  taken for damaged, and set aside, removed or written over. A folder or a link in the log's
  place is never read through: it is set aside, and Home says so (ADR 0090). Since 1.15 the evidence signer's file is
  opened the same way, and a link in its place is never followed: it is removed once the launch has answered whether an
  earlier install's evidence is there, and the phone then goes on as after a restore that lost the file. Where the
  device supports it, the phone has Apple certify a new key once it has a network and, if that succeeds, signs what
  comes next with it; the lost signatures are not made again. The first time it detects that a key this iPhone
  certified is no longer in the file, if the log it read at launch held one of its own records, the event log says that
  signatures this iPhone made earlier are missing. Since 1.8.1 the
  settings get the same care. The preferences store reads
  as empty before the first unlock, and that used to pass for a fresh install, so a launch
  before the unlock ran on the defaults (iCloud backup on, a 12-month media retention, fewer
  tripwires) and could save them over the owner's choices. A canary file with first-unlock
  protection, written after every launch that read the settings, now tells a sealed store
  from a fresh install: sealed, the settings wait in memory, flagged, and until the unlock
  nothing saves them, no retention pass runs, the launch's one-time flags and the
  protection-settings baseline wait, and uploads wait, with nothing sent on the strength of a
  default; the unlock then loads the stored settings. If that file could never be written (storage full at
  every earlier launch, or an install from before 1.8.1 not opened unlocked since), a start before the first
  unlock after a restart reads as a fresh install and runs on the default settings until Malinois next starts
  (ADR 0055). Since 1.14 a record that Malinois itself
  writes before the settings can be read stays on the iPhone for good, as one recorded with backup
  off does: it is marked to stay and registered to no iCloud account, and nothing of it is sent,
  whatever the switch then turns out to say. What was recorded before that launch is as it was:
  it waits, and follows the switch unless it was already marked to stay. A status entry owed
  from before that launch and written again during it stays if its first writing stayed, and
  otherwise goes only to the iCloud account that writing was tied to, or stays on the phone
  when that is not known. The launch's recovery,
  when it has waited for the unlock, reads the
  settings first, so that its record of an interruption is written with the switch known wherever
  the settings can be read by then. A
  settings store that cannot be decoded is reset with
  retention at Keep forever, never 12 months (ADR 0055); since 1.13 a retention choice this
  version cannot read (a later version's) becomes Keep forever too, with the other settings as
  saved.
- **With *Alarm on suspected attack* on, an armed session's first three suspected-jamming blackouts each attempt a Signal loss
  record** (since 1.15; later ones sound the siren and show the warning with no record, so neither the paired watch
  nor the other devices are alerted to them, and the fourth leaves one quiet status entry saying so), even with the
  camera disabled. This records the observed loss, not proof of an attacker. Event storage and
  authorized upload attempts do not depend on a successful frame; they can still fail.
  A device armed *offline to begin with* (a dead-zone arm) is not treated as jamming until it
  sees a network: a real tamper there attempts local storage and an eligible upload on
  reconnect, without force-sirening a Stealth-mode device. Once it has seen one while armed
  (since 1.14), a later loss is treated as for a device armed online.
- **Interruption reporting after termination.** If the armed app is terminated without a
  clean disarm — a force-quit, Voice Control "Close application", or an OS/OOM crash — the
  kill itself captures nothing (the app is gone). But an armed marker persists from the
  moment monitoring starts — under the calibration card, not from the black screen — and the next
  launch's crash recovery attempts a **"Monitoring interrupted"** event and authorized
  notification. A local record needs successful storage; an alert needs delivery. When the app is
  opened, the recovery runs straight away. When a notification wakes it in the background,
  iOS can report the phone as locked even when it is not, and the recovery then waits for
  the unlock or for the app to be opened, whichever comes first (ADR 0016): a record written
  while the phone really is locked could be lost before it is saved. The record is written
  *before* the crash-loop guard runs, so even when a rapid series of kills correctly stops
  the auto-re-arm (to avoid re-arming into a loop), each eligible recovery can still
  attempt a record and authorized notification. Neither outcome is guaranteed. The
  record also says **what ended the session**: the kernel's boot time is stored
  beside the armed marker, and at the next launch a pure, unit-tested rule compares it with
  the current one — a jump of more than 30 s, or uptime that shrank, means the device
  restarted; otherwise the app alone was closed or crashed. Sending an active session to the
  background is its own cause — named a lock when Guided Access was on, since the lock
  button is then the usual exit (not the only one: a call or Siri can interrupt, so since 1.8.2 the record says "or
  Malinois otherwise left the screen"); a live armed session's return is recorded with how long nothing was watched (since
  1.8.2; since 1.15 the first five in an armed session), and on resume the Power and Motion tripwires compare the live state with their baselines, so a power
  connection that differs on return, or a tilt beyond Motion's threshold, trips, while a smaller tilt, a change undone
  during the lapse, or a phone moved and set down the same way up, goes unseen. Cancelling a countdown, and a
  kill during one, leave records too: the one needs no PIN and used to leave nothing. Leaving the screen during a
  countdown (or the calibration before its card) is recorded too, the first five times in countdowns in a row (since
  1.16; a new count starts when Malinois arms, or when the iPhone dates a departure earlier than the last one or at
  least ten minutes later); then one entry says later times are not recorded or sent, and a later one is recorded, at
  the next launch, only if Malinois is closed or the iPhone restarts during it. A marker from a build before the stamp stays a bare
  "interrupted" rather than a guess. Someone with the iPhone's passcode can mislead the rule, so that a restart reads
  as the app having been closed. The interruption is normally recorded either way: don't take "the app was closed or
  crashed"
  as proof that nobody restarted and unlocked the phone. After a restart the record appears once the
  phone is unlocked (normally when Malinois is next opened), since the app cannot read its
  own log before then. Its two times, when monitoring last ran and when the phone started
  again, come from the phone's clock, like every time Malinois records, so they move with it.
- **Leaving the screen as monitoring starts.** Arm under Guided Access with Side Button off in its Options, so that a press can't
  lock the phone, and stay with it until its Calibrated card shows. If Malinois leaves the screen before that, nothing is
  monitored. Since 1.17 the phone doesn't count as armed then, here or on your other devices, and the log normally says "Malinois
  left the screen before it was armed". If it is back within the countdown, the countdown goes on. Later, an arm you started stays
  disarmed: Home says since when nothing was monitored, and the log normally has an entry for when Malinois was opened again. Read
  the log and arm it again. An automatic re-arm goes on once Malinois is opened. A close before it is back on the screen is
  recorded at the next launch where you had started the countdown yourself; an automatic re-arm normally starts again. In 1.16 the log, Home and your other devices could show such a phone as armed: in a log
  from then, don't count on an armed session that comes right after such an entry. One case 1.15 leaves behind: if Malinois was
  closed after such an arm and updated before it was next opened, that close may have no record, and the other devices are
  not alerted that the armed session ended.
- **The PIN pad submits once the PIN's length is typed (1.6, ADR 0041)**, as the iPhone's
  passcode does, so the length is not secret. Every such entry is checked exactly like the
  explicit submit it replaces: a wrong one counts toward the lockout and, on the armed pad,
  is a wrong-PIN record with its photo, so submitting automatically gives no free guesses.
  The length used is one a successful PIN change or entry confirmed; a PIN change
  unconfirms it first, so a stale length can never submit early, and without a confirmed
  length the pad shows the explicit submit. The pad still shows one dot per typed digit.
  Hiding the length was worth little: a guesser starts with 4-digit PINs anyway, and the
  lockout, not the length, is what limits online guessing.
- **Keychain writes update-in-place** so a failed write can't destroy
  the PIN or reset the brute-force counter — and an in-process mirror of the count and the
  deadline means a refused write cannot lower either. The brute-force lockout is enforced inside
  `KeychainService.verify` itself, which both refuses a locked-out attempt **and counts
  the failed guess** — callers must not count it again. Rate limiting is therefore a
  property of the service, not of any screen: a non-UI caller cannot get unlimited
  guesses, and a unit test drives `verify()` with no view in the loop to prove the
  lockout still engages (F2).
- **A journal reduces event loss after process termination.** The event's birth record is
  appended to a write-ahead journal synchronously at detection — before capture, push, or
  response — and the next launch folds back anything the (async) full log write never
  landed. A force-quit, Voice Control "Close application", or OOM kill in that window used
  to erase the record entirely where nothing had been uploaded; now the journal line survives the process,
  a successful full write retires it, and a torn final line (the kill arriving mid-append)
  is skipped without voiding the rest; since 1.7.1 the next append starts on a line of its
  own, so the fragment cannot swallow it. Since 1.14 Home says so when a launch cannot read the
  journal, or when a line of it that was written in full (an empty line included) cannot be decoded,
  at a launch or later, before Malinois clears it away (since 1.17 Home's notice stays, also after
  Malinois was closed, until the Event Log is opened after Home could show it; until 1.16 it went
  when Malinois closed);
  only a torn last line, cut off mid-write, is passed over without a word, and the next append
  removes it when it can; where it cannot, it ends that line, and Home then says so. An event
  recorded just before Malinois last closed may then be missing
  from the log. A completed write survives the *process*, but it sits
  in OS caches until the kernel flushes — an undocumented interval that can be tens of
  seconds — so **every append is followed by a full disk sync before anything else
  proceeds** when storage succeeds. A line is retired only after the replacement
  full log has synced. This reduces loss windows; it does not guarantee survival
  of storage failure or abrupt power loss. The sync
  costs are logged so they can be re-read on a device (ADR 0005, as amended).
- **Completed first-hand media has an attachment recovery record (ADR 0037).** The
  event must already exist. A protected, synced intent identifies its event, start time,
  physical camera, primary/secondary slot and media filename before publication. A
  staging file becomes attachable only after complete bytes, protection and file sync.
  Relaunch (including deferred unlock) validates the intent and file, enriches only the
  matching first-hand event, and reopens cloud sync. It never creates an event from a
  manifest or guesses between conflicting slots. The intent retires only after a synced
  event snapshot contains the attachment. Recovered in-memory references can prevent
  aging but cannot authorize retirement. Unresolved intents suspend orphan sweeping;
  bounded cleanup cannot age out a complete file still eligible for attachment. This
  does not authenticate local files against an attacker who can rewrite the app's data,
  guarantee directory-rename durability under abrupt power loss, or identify legacy
  orphan media. Downloads retain their separate current-record merge behavior.
- **Capture failures can carry a reason** (ADR 0008). The record carries the
  reason — permission denied, the camera would not start or did not start in time, the shot
  or clip failed, the session was interrupted (with the system's reason: the app left the
  foreground, another app took the camera or the microphone, iOS shed the camera under
  pressure), the file could not be written, or the owner disarmed while the capture was in
  flight — and the event's detail view reads it out.
  An interruption-class failure, or a shot refused because an earlier capture still
  owns the camera, gets **one bounded retry**: when the interruption ends — or
  at once, if it ended while the shot was still failing — if the session is still armed, the
  event is recent and still without media, and no other capture owns the camera, a single
  still is taken and attached, labelled as the second attempt if an interruption was the cause; the slot is cleared before
  the eligible attempt, so it is one try, never a loop. A busy camera preserves the
  opportunity until release, within the same armed session and retry window; expiry, camera
  disablement, existing media or disarm ends it. Queued work is bound to its original
  incident/armed session, and an old attempt cannot stand down a replacement armed session's camera.
  A camera
  session killed by a runtime error — previously down and unlogged until the next trigger
  (32.R9) — leaves a "camera session failed" audit record, is surfaced on Home, and is
  re-warmed per the readiness policy, at most once per minute so a storm of errors cannot
  become a storm of records. Since 1.17 a session that fails again within that minute is
  started again once a minute, with no further "camera session failed" record. In
  until-clear mode, a trip that extends the recording is now
  folded into the record's sensor list rather than only into the clip's length.
- **App updates end an armed session like any other process kill** (owner-observed on the
  2026-08-30 TestFlight pair). The next launch attempts an interruption record and
  recovery re-arm, as for a force-quit — but nothing resumes until the app is
  opened once, so update, then open. Existing server-side subscriptions do not require
  the sending phone's armed session to keep running, but notification delivery still depends on iOS
  and connectivity.
- **Crash-recovery re-arm is deferred to the foreground.** After a crash/force-quit
  while armed, the app re-protects itself with a *visible, cancellable* grace countdown.
  If the app is instead background-launched (by a push) it waits until the owner brings
  it forward, so the device never goes armed-and-covert while nobody is watching. That
  owed re-arm is **persisted**, not just held in memory, so if iOS terminates the
  background launch before the owner foregrounds it, the next launch still recovers rather
  than silently dropping the re-arm (M4). The crash-loop guard is timed against actual
  re-arm *attempts*, so a re-arm that was only deferred never counts toward it. Two attempts
  within 90 seconds stop the automatic re-arm (since 1.17 the arming delay you chose is added to them); since 1.8 (76) Home then says so ("Not re-armed
  automatically ..."), across a relaunch too since 1.15, and since 1.8.2 the Event Log records the skip as a
  quiet status entry. Someone who can close the app twice within that time gets the same, and each close, or
  the departure before it, is still recorded.
  Don't rely on Home alone: this notice, and its line that an armed session was interrupted, may be gone before you
  are back. Since 1.17 Home's "Monitoring was interrupted while armed." stays until the Event Log has been opened with the
  PIN. The Event Log keeps both records.
  Stopping the re-arm's countdown takes the Malinois PIN; since 1.8.2 the stop is recorded as a cancelled countdown is
  ("Arming cancelled before going live"), and alerts the owner's other devices the same way.
- **Recovery marker handoffs:** since 1.9, an interrupted armed session or recovery countdown records the interruption
  and preserves the owed re-arm before retiring its old marker. An ordinary interrupted countdown records its end before
  retiring its marker, preserving its existing no-auto-rearm rule. A re-arm installs its countdown marker, or logs a
  crash-loop refusal, before consuming the owed flag. An already logged background lapse still suppresses a duplicate
  interruption. These writes are ordered, not one atomic transaction across the log and settings. Since 1.14, when the
  event log is not yet read after an unlock, the record waits for its reading; since 1.17 what an armed session's record will say is
  saved meanwhile, so a second stop in that moment no longer loses it. A stopped countdown's record still can be lost so.
- **The recovery countdown itself leaves a marker (F1, review round 11).** The window
  between consuming the owed re-arm flag and re-engaging covert used to have no persistent
  state, so killing the app a second time *during* the visible recovery countdown left the next
  launch blind — no log entry, no re-arm. A recovery-in-progress marker now covers that window:
  a kill there leads to another interruption-record attempt and owes a fresh re-arm, with the attempt-timed
  crash-loop guard still breaking kill loops. The first interruption already had its
  record and authorized upload attempted before the window opened; this closes an
  additional re-arm gap.
- **Go-loud observes the real push result (F3), and only for the network class (ADR 0001).**
  The trigger-time decision keys on network-path reachability, which a hostile router can keep
  "satisfied" while blocking CloudKit or its DNS. With *Alarm on suspected attack* on, the engine also escalates when a push
  actually exhausts its retries, judged when the record fails and again when the upload ends, each time only while a
  network seen while armed shows — but only when the
  terminal failure is consistent with interference (no path, a request that vanished). A
  **refusal** — iCloud answering no: a full quota, an auth lapse, a schema mismatch, an
  encrypted-key reset — reached the server, so nothing is jammed; it is surfaced on Home
  instead of sounding a permanent false alarm in the owner's absence; since 1.14 the arm no longer
  clears it: it stays until an upload that began after it goes through in full, its record and its photos or
  clips (a full quota's also until a test alert, the check when you tap ARM or any status entry that began after it
  goes through, or until iCloud names an account other than the one this iPhone is verified for; since 1.15 none
  outlasts a launch, and after one a full iCloud is named again once an upload, a test, a status entry, a heartbeat
  or the next ARM tap meets it; a failed account lookup, an upload's
  included, changes nothing, nor does a refusal that began before a newer one; ADR 0105), shown while backup is
  on, on the arming screen's list too; a full quota is named plainly, except while iCloud says there is no
  account. That notice covers the
  event's own record. Since 1.15, a photo or clip that iCloud refuses after the record landed is reported
  too, as a refused upload, never as a full iCloud (iCloud accepted the event's record; only its photo or clip was
  refused). The notice stays until that event's own upload goes through in full, and its event shows "Local only"
  until then (after a relaunch, "Syncing…" while a retry fails on the network); after a relaunch the notice returns once a retry of that upload is refused.

</details>

<a id="build-hygiene-not-a-runtime-property"></a>
<details>
<summary>Build hygiene (not a runtime property)</summary>

- **`DEVELOPMENT_TEAM` must be stripped before the project is shared — expect it to be
  present the rest of the time.** Xcode's Automatic signing re-writes your team ID into
  `project.pbxproj` on **every device deploy**, and a team ID is *required* to build,
  archive, and submit — so a working tree will normally contain one, and that is not a
  defect. The rule is a release step, not a steady state: strip it (and any
  `CODE_SIGN_STYLE`/provisioning specifics) immediately before publishing the source, then
  verify with `grep -n "DEVELOPMENT_TEAM" Malinois.xcodeproj/project.pbxproj`. Note what
  a *correct* result looks like: in a published tree that grep still returns hits, but with
  **empty** values (`DEVELOPMENT_TEAM = "";`) — that is the stripped state, not a leak, and
  an absent key would only make Xcode's signing UI stranger for a fresh cloner.
  `CODE_SIGN_STYLE = Automatic` is deliberately left in place: it carries no identifying
  information and it is what prompts a cloner to pick their own team under Signing &
  Capabilities.
- **Push entitlement is per-configuration.** Debug signs with `Malinois.entitlements`
  (`aps-environment` = `development`); Release signs with `Malinois-Release.entitlements`
  (`production`). A shipped build carrying the development value would receive an APNs
  *sandbox* token, and the CloudKit subscription that alerts the owner's other devices
  would silently never arrive. Keep the two files in sync when adding capabilities (both
  carry Time Sensitive Notifications since 1.4). The alert extension signs with its own file,
  which contains no entitlement since 1.8 (until then it named the app's CloudKit container, unused
  since 1.5.1): it reads only which subscription sent the push. The Time Sensitive level it sets
  on tamper alerts works through the app's capability, as device tests in 1.4 and 1.6 showed
  (ADR 0045). Apple does not document that, so a signing change calls for that device test again,
  and 1.8's TestFlight repeated it. The watch's alert extension (1.8 (75)) signs with its own empty
  file as well; its Time Sensitive level relies on the watch app's capability, which TestFlight
  1.8 (75) checked with a Focus on the wrist.

</details>
