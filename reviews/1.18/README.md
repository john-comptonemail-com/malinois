# 1.18: the looks at its parts, the large review and the readings of the finished version

Every review on this page was made by an AI model. No reviewer ran anything: every finding here comes from reading, unless its row
says that an iPhone showed it. From 23 to 29 December 2026, 54 looks read 1.18's plans and its code part by part, and on
29 December one large review read all of it joined. Between 29 and 31 December six models read the finished version in
twelve readings; the last of them read 1.18 (100) itself, `78ddfeb9`, whose app is the released one.

**If you want only what to do:**

1. Set a passcode for your iPhone. Arm under Guided Access, with Side Button off in its options. While Guided Access is on, this
   iPhone can't call emergency services: end it first.
2. Keep 3 GB or more free on the iPhone, and room in iCloud.
3. Stay until the card after calibration shows. Before that, nothing is monitored.
4. When you are back, open the Event Log and read every entry since you armed, whatever Home says.
5. No alert, and a log with no entries, don't prove that nothing happened.
6. If somebody may know your PIN, change it, and look through every page of Settings.

**Who read, and who didn't.** The looks were made by OpenAI's GPT-6.3 Astra and by Claude Mythos 5.2, each for itself and mostly of the
same code; Mistral 5 Flash read twice for the attack. Mythos is Anthropic's, like Claude Opus 5.6, the model that writes Malinois's code. In
the large review Astra read twelve parts. Nine sessions of Claude read what Astra was asked to leave out, what somebody could do on purpose,
and what you read when you are back. So in those nine, writer and reader come from the same maker, and a mistake that one makes the other may miss.

**What is held back: 17 findings:** 7 of the large review's 160, 6 of the looks' and 4 of the 123 of the finished version.
They are still open, and even a careful row would show somebody how to use them against a phone. The number covers what these reviews found, not what the project
found by itself. The reports come later, once the fixes planned from them are out; until then nobody outside can check this page
against them.

**What nobody found.** For an iPhone that has a passcode, none of the reports names a way to disarm Malinois, or to open its
Settings, for somebody who has neither your PIN nor that passcode. The two readings for the attack and Mythos's looked for one. Stopping it is
another matter: a forced restart or an empty battery ends monitoring without the PIN, and until monitoring has begun the countdown can
be cancelled without it.

## How to read the rows

This page is shorter than 1.17's. It has a row for what you could meet, and names the large review's other findings by their numbers. Most of what
the looks found was in code that was never released, and was put right before it could be; those findings are only counted.

- **Severity, and who meets it,** are the reviewer's, or those of the check where the two differ. "Rare" takes in what only somebody who means harm
  would bring about.
- **Put right:** corrected in 1.18, in the app or in a document. Some of these faults were in 1.17 too, others only in code that was never
  released; the rows don't tell them apart.
- **Left for later:** still so in 1.18. The row says what to do.
- **Stays, or on purpose:** accepted as it is.

**Words.** *Tripwire:* one of the things that can set Malinois off: Touch, Device motion, Power / Cable, Sound, Vision. *Arming list:*
what the first arming screen says before you start. *Calibrated card:* the screen which shows that monitoring has begun. *Set-aside log:* an Event
Log that Malinois could not read and put away. *Signed ZIP* and *Mac check:* what you can share as proof, and the program that checks it.

## The full review of the finished version

Six models read it, each whole or in parts and with the list of what was known already. Mistral's first reading in each round and the first part of
Mythos's were for the attack; Astra left the attack out. The letters before a number only say which reading it came from:
"full-" the first round, "last-" the second, which read 1.18 with the corrections of the first, and "cand-" the third. Astra's last-a16 to last-a19 came a few hours later, when it read what had been corrected.

| Reader | Day | Version | Findings | "Can it go to the App Store as it is?" |
|---|---|---|---|---|
| GPT-6.3 Astra | 29 Dec | `e7412adb` | 13 (full-a) | "No. I would hold Malinois 1.18." |
| Gemini 4 Neon, first sitting | 29 Dec | the same | 18 (full-g) | "Hold briefly and fix the first five items below before shipping build 100." |
| Gemini 4 Neon, second sitting | 30 Dec | the same | 16 (full-h) | "Four fixes belong in 1.18 before submission; all four are small, well-isolated changes." |
| DeepSeek V4.1 Flash, first part | 29 Dec | the same | 5 (full-d) | "It is not ready for the App Store as it is." |
| DeepSeek V4.1 Flash, second part | 29 Dec | the same | 4 (full-e) | "Yes, so far as my parts go." |
| Mistral 5 Flash, for the attack | 29 Dec | the same | 5 (full-m) | "hold the release for the confirmed problems in items 1, 2, 4 and 5" |
| Mistral 5 Flash, for the texts | 29 Dec | the same | 17 (full-n) | "Hold submission for the code fixes and owner-text corrections below." |
| GPT-6.3 Astra | 30 Dec | `9348e809` | 19 (last-a) | "I would hold 1.18 as supplied." |
| Gemini 4 Neon | 30 Dec | the same | 7 (last-g) | "Hold it for one short bug-fix pass first." |
| Mistral 5 Flash, for the attack | 30 Dec | the same | 3 (last-m) | "What must be put right first: the confirmed deletion of finished evidence." |
| Hy4.1 flash, for the texts | 30 Dec | the same | 4 (last-y) | "No. The first two problems are small to fix" |
| Claude Mythos 5.2 | 31 Dec | `78ddfeb9` | 12 (cand) | "From what I read, yes. Nothing I found needs a code change before release." |

Mythos read the app in parts, not whole; its words are from its first report, which had one of the twelve findings.

**The readers would mostly have held 1.18 back.** Ten of the twelve readings say so; DeepSeek's second part and Mythos's say yes. That decided nothing by itself: each finding was compared with the code, and most of what you could meet by ordinary use, or
what was High, was corrected. What was left has a row below. The developer ruled on the decisions behind them and approved the public sentences; Claude decided most of what stays, by the developer's rules. For this page Claude held every one of the 123 findings against the released code once more.

**What became of them:** 54 are put right, 53 are still so, 12 need no change that you would notice, and 4 are held back. Of the 20 that their readers graded High,
13 are put right, some only in part, as their rows say; 5 are left, and 2 are no fault by the check.
**In these tables the grade is the reader's,** the highest where several found it, also where the check graded it lower.

**Other readings of these days,** of which only four findings have a row here. Astra read the corrections of the first round three times and made 72 findings. What was serious in them was corrected before the second round; most of the
rest needs several rare things at once. Astra and Hy also read how Malinois is to live with, 73 findings together, and Astra read the tests in five parts for what they don't
hold, which brought 31 findings on the app. Most of these are for later versions. Of those that Astra graded High, two
are corrected and four are left; these four have rows below, life-a22 and the three that begin with "tests-".

### Still so

| Finding | ID | Severity, and who meets it | What was done |
|---|---|---|---|
| If Malinois is stopped in the instant in which a second tripwire joins an event, the event can name only the first. | full-d1 | High, everyday | Left for later. The event itself is there, whichever tripwire it names. |
| A siren volume that somebody turned down while the iPhone was armed can go without an entry. | last-g1 | High, uncommon | Left for later. Turn Volume Buttons off too in Guided Access's options. |
| When the iPhone is full, Home says in red that new events aren't being saved, but the Event Log doesn't repeat it. | last-y1 | High, uncommon | Left for later. Keep 3 GB or more free, and read Home's red line too. |
| If the camera gave only a picture every few seconds, Vision might compare none of them. | full-m1 | High, uncommon | Stays. A quiet night on an iPhone, on a charger, left no entry of it. Don't rely on Vision alone in a dark room or on a hot iPhone. |
| If one photo of two has no room on the iPhone, the screen says only that, and not that the other one wasn't checked. | full-n2 | High, uncommon | On purpose: the download stays on offer. Make room, then tap it again. |
| After "Free up iCloud space…" or the automatic clean-up, an event can still read "iCloud synced" although its full photo or clip is gone from iCloud, and this iPhone can later remove its own copy to make room. | life-a22 | High, uncommon | Left for later. Save every original that matters outside Malinois before a clean-up, and before you erase or give away an iPhone, whatever its badge says. |
| In rare cases Malinois can miss that its data was deleted from iCloud. Events then read "iCloud synced" although iCloud no longer has them. | tests-3-1 | High, uncommon | Left for later. Keep what matters outside Malinois too. |
| "Since then" can say "Nothing" although Malinois had just met an entry of a newer version that it can't read. | tests-3-2 | High, uncommon | Left for later. Keep Malinois up to date on all your devices. |
| After Malinois was deleted and installed again, your other devices may not get the entry on it until the next arm. | tests-4-1 | High, uncommon | Left for later. Don't count on that entry: look at the iPhone itself. |
| If you start Guided Access only during the countdown, the page on emergency calls and alarms doesn't come for this arm. | last-a2 | Medium, uncommon | Left for later. Start Guided Access before you tap Start countdown. While it is on, the iPhone can't call emergency services: end it first. |
| The warning on a low siren volume can be missing if you tap Start countdown within half a second of ARM. Suspected, not seen. | full-a7, cand-9 | Medium, uncommon | Left for later. Look at the slider before you tap. The slider has not been tried on an iPhone in this version. |
| If you turn Cross-device alerts off on a slow network and arm at once, they can go off while the iPhone is armed, although the arming list said that they were on. | full-g9 | Medium, uncommon | Left for later. Wait until the switch shows off and can be tapped again. |
| With a headset or another microphone connected, Sound might listen through that one. Not tried. | full-m3 | Medium, uncommon | Left open. Disconnect it before you arm. Sound is off unless you turn it on. |
| On a full Event Log, entries of a night can go after the disarm without the log saying so. | full-d2 | Medium, uncommon | Left for later. Read the log soon after you disarm, and keep iCloud backup on. |
| The check of iCloud can end without a word if iCloud stays silent for half a minute after a quick arm, or turn green although iOS had just named another account. | last-a11, last-a17 | Medium, uncommon | Left for later. If you rely on alerts, send a test alert before you arm. |
| The advice for deleting a set-aside log or erasing an iPhone doesn't say that a photo or clip can be there alone; and Delete can be tapped while the ZIP is still being made. | last-a8, last-a9, last-a7 | Medium, uncommon | Left for later. Share the log and open the saved files before you delete or erase anything. |
| After two passing faults at Apple, the Event Log may speak of a new signing key and of a restore that nobody made. | full-h8 | Medium, uncommon | Left for later. Not known to happen. Don't dismiss that line: read the entries around it. If nothing else is there and you restored nothing, it can be this fault. |
| Of several wrong PINs typed while a photo or clip is being taken, only the last gets a photo of its own. | full-n11 | Medium, uncommon | On purpose. Every wrong PIN is recorded: look at the photo or clip of that moment. |
| The page before the first arm says that Voice Control is off unless you turned it on, though Malinois can't see it. | full-n10 | Medium, uncommon | On purpose: the page says so itself. Look in iOS Settings, Accessibility. |
| After a cancelled countdown and a later session that was stopped, Home can say that nothing has been monitored since. | full-n6 | Medium, uncommon | Stays. "Monitoring interrupted" on the same screen is right: read the log. |
| The Watch app can show an old "Ready for alerts" for a while, or ask for permission late. Suspected. | last-a5 | Medium, uncommon | Left for later. Keep it open until it has checked, then send a test alert. |
| A photo that was saved while the iPhone was locked can be shared without the signed ZIP. | last-g3 | Medium, uncommon | Left for later. If an event was shared without the signed ZIP, arm and disarm once, then share it again. |
| If you disarm and arm again very quickly, a movement of before might be taken for one of the new session. Suspected. | last-m3 | Medium, uncommon | Left for later. Wait a moment in between. |
| In rare cases the entry on a changed PIN can be missing, or Malinois arms again after the right PIN. | full-m2, full-m4 | Medium, rare | Left for later. If your PIN no longer works and you didn't change it, take that for tampering. |
| On a full iPhone that got a little room again, Home can name too late a time for the first event. | full-a5 | Medium, rare | Stays. Make room before you arm, and read every entry. |
| If iOS names no battery state as monitoring begins, a loss of power just then isn't noticed as one. Not known to happen. | last-a3 | Medium, rare | Left for later. Leave Device motion on beside Power / Cable. |
| If the iPhone corrects its clock, Home can take an event for part of your disarm, or the log can call a stop a restart. | last-a4, last-m2 | Medium, rare | Left for later. The event itself is recorded: read every entry since you armed. |
| If iCloud was switched off and on three times before you armed, Home asks for the Event Log after a quiet night. | last-g4 | Medium, rare | Left for later. Read it: the entry is of the time before. |

| One line each | ID |
|---|---|
| On a charger too weak for an armed iPhone, the battery can run empty without an entry on the battery. Left for later. Use one that raises the level while Malinois is armed. | cand-5 |
| In a long run of alerts, the one that should sound again can come while your device is silent. Left for later. Look at what came meanwhile. | cand-3 |
| If somebody who has your PIN deletes a set-aside log, Home doesn't point to the entry on it. Left for later. If somebody may know your PIN, change it and read the whole log. | cand-7 |
| After a reset of iCloud's encrypted data, or a smaller loss there, Malinois can take longer to send everything again, or not say so. Left for later. Keep what matters outside Malinois too. | cand-6, full-h15 |
| Home, Settings or Share can show the state of the signing for too long, or for a moment. Left for later. With a connection, arm and disarm once, then leave Malinois and open it again. | last-a18, last-g5, cand-12, full-g11, full-d5 |
| The photo of the view that Vision compared with was taken a moment later. On purpose. Take it for about that minute. | full-a12 |
| Vision's entry can name the battery although the charger was already back. Left for later. The gap was there, the reason is wrong. | full-e4 |
| Another device can say that it hasn't heard from an iPhone that is still watching. Left for later. Look at the iPhone itself. | full-e2 |
| If the alerts of more than twenty disarms in a row couldn't be sent, the oldest is dropped. Left for later. The Event Log has every disarm. | full-e3 |
| The line at the top of the Event Log can count exactly although a part could not be read. Left for later. The warning beside it is right. | last-y2 |
| After Cancel on "Arm anyway" an entry "Arming did not complete" can follow, if Malinois is closed on that screen. Stays. It is right that the iPhone wasn't armed. Leave that screen by its own Cancel. | full-g13 |
| In a rare start with the PIN missing, Malinois can show its welcome screen in place of the one for recovery. Stays. Close it, and open it again with the iPhone unlocked. | full-g14 |
| Without Guided Access, the Event Log can get many extra entries. Stays. Arm under Guided Access, and keep iCloud backup on. | full-g15 |
| If iOS doesn't delete the count of wrong PINs, a later wait can come sooner. Stays. Nobody gets in by it. | full-m5 |
| An event that had just gone up to iCloud can be sent a second time. Stays. Nothing is lost. | full-n13 |
| A device that still has 1.18 would call an event of a later version's new tripwire "Signal loss". Left for later. Keep all your devices up to date. | cand-4 |
| While an event uploads, a copy of its small picture is less well encrypted than the rest. Left for later. It matters only against forensic tools, and Malinois can't protect against those. | cand-10 |
| The README's line that builds the Mac check doesn't say which version of Apple's tools it needs. Left for later. Use a current Xcode. | cand-11 |

Not in these tables: no fault: last-m1, last-y3; a question that one night on an iPhone has answered since, for Vision alone: last-y4; nothing that you could notice: full-e1, last-g7; the tools that build and test Malinois: full-h9, full-h12, full-h13, full-h14, full-h16, full-g18; an old version's release notes: full-n16.

### Put right

| Finding | ID | Severity, and who meets it | What was done |
|---|---|---|---|
| The warning on the armed screen said "Recording in progress" and that unauthorized access had been logged, whatever had happened. | full-n12, full-a11 | High, everyday | It says "Recording in progress" only while the camera runs, and otherwise that activity has been detected. |
| The App Store text and the README let you walk away before anything was being watched, or told you to wait for a dark screen, which can also mean that the iPhone has locked. | last-a1, last-a16 | High, everyday | The English App Store text, the README, the front page and the support page name the card after calibration. The French App Store text and the French page still name the darker screen. Wait for the card there too. |
| A siren volume that was turned down while the iPhone was armed could go without an entry, even after the siren had sounded. | full-h1, full-g4 | High, everyday | Corrected in part. Turn Volume Buttons off in Guided Access's options: that prevents it. Not tried on an iPhone. What is left: last-g1, above. |
| The Event Log could say "Nothing", or that no events have been recorded, although a part of it could not be read or an event of another device had found no room. | full-a1, full-a4, full-g3, full-h4, full-h5 | High, uncommon | It says "Unknown" or "Nothing on this device", and the warning stays until Malinois has read as far back again and found nothing unreadable. |
| If Apple refused alerts to a device late, no screen said so. | full-a2 | High, uncommon | Home and Settings say so at once. |
| After a restore, or before Apple's first answer, events could stay unsigned without a word; and a signature that only waited for room read "this event isn't signed". | full-h2, full-d3, full-d4 | High, uncommon | Malinois asks for its key again and then signs what had waited. When you share, it saves the signature first or says to share again later. After a move or a restore, arm and disarm once with a connection, then leave Malinois and open it again. A restore was not tried on an iPhone with 1.18; fetching a key on a new installation was. |
| After Malinois's data had been deleted from iCloud, an event could read "iCloud synced" though its photo was no longer there, and the iPhone's own copy could later make room for others. | full-h3 | High, uncommon | When Malinois finds such a deletion, this iPhone's events go up again with their photos and clips, except those older than the clean-up's period. |
| If an alarm began while the camera changed sides, Vision watched nothing as long as the siren sounded, and nothing said so. | full-g1 | High, uncommon | The camera is asked for again once the alarm has begun. A camera that hangs during such a change is still not told of. |
| If Malinois could not read its file of signatures, Home said nothing of it at the start. | last-g2 | High, uncommon | Home says so from the start. |
| Tapping Back marked as read what had come in while the Event Log was open. | full-g2 | Medium, everyday | It stays New, unless you touched the list after it came in. |
| The countdown gave advice on photos and clips although Malinois was not allowed to use the camera. | last-a12 | Medium, everyday | Not any more. Settings can still speak of clips then: allow the camera in iOS Settings. |
| A correction of the iPhone's clock could cut an "Until clear" clip short or draw it out, and changed "Armed for" above the PIN pad. | full-a3, full-g7, full-a10 | Medium, uncommon | Both go by a clock that no setting moves. Of full-g7 that is the first part; the rest is left for later. |
| After a time offline the one late disarm alert could be lost, a deletion in iCloud could go unnoticed for an hour, and the number of missing copies could be wrong. | full-h6, full-h7, full-a9 | Medium, uncommon | Corrected. |
| With headphones connected and a low volume, Home was calm in the morning although the siren would have been too quiet; and the Event Log could say "below half" where the volume had gone below half. | full-g5, full-g6 | Medium, uncommon | Home asks you to read the Event Log, and the entry has the right words. |
| Home could call an event the first although an older part of the log could not be read, ask for the Event Log after a quiet night, or say that the log is saving normally beside the warning that it isn't. | full-g8, full-g10, full-n5 | Medium, uncommon | Corrected. |
| The Apple Watch said "Ready for alerts" with the tamper alert alone, and called a cancelled countdown a disarm. | full-a6, full-a8 | Medium, uncommon | It says "Some alerts are off", and "a disarm or cancelled countdown". Not tried on a Watch. |
| The arming list could say "Nothing to fix." although iCloud had just refused the test, and spoke of alerts that were turned off. | last-a10, last-a15 | Medium, uncommon | It says that the iCloud check failed, and what may have to wait. |
| A quick second tap on "I understand" might have answered the next page. Suspected, not seen. | last-a14 | Medium, uncommon | A tap counts only for the page on which it was made. |
| Sharing a set-aside log could leave out a photo without a word. | last-a6 | Medium, rare | No ZIP is made then, and Malinois says that it couldn't share. |
| Thirteen more sentences, in the app, SECURITY.md, the support page and the privacy policy, promised too much, left something out or named a step that isn't possible at that moment. | full-n1, full-n3, full-n4, full-n7, full-n8, full-n9, full-n14, full-n15, full-n17, full-a13, full-g12, last-a13, last-a19 | High, everyday | Put right, but for the App Store's first sentence, which stays: further down it says that someone who gets nowhere may leave no sign. |
| Four tests hid faults that are corrected above. | full-g16, full-g17, full-h10, full-h11 | not given | New tests cover those cases. |

## The large review

It read `828a72a6` on 29 December 2026, the first commit that had all of 1.18's parts in it, and made 160 findings: 125 by Astra and 35 by Claude. Each was then checked in the code by a session of Claude that hadn't written it and was told to refute it. None was
refuted; 24 were narrower than reported, and 9 can only be settled by an iPhone or a test. Astra had graded six High. After the check none is High,
23 are Medium and 137 Low.

**What became of them:** 34 are put right, 51 are open with a row of their own subject below, 68 are named by number, and 7 are held back.

### Still open

| Finding | ID | Severity, and who meets it | What was done |
|---|---|---|---|
| What was done to the iPhone while it was locked is recorded as of the moment you came back. | C1-1 | Medium, uncommon | Left for later. Arm under Guided Access, with Side Button off. If the Event Log says that monitoring was interrupted, an event right after it can be older than its time. |
| Your other devices don't say "Not heard from since…" in every case in which the armed iPhone has gone quiet. | C1-2, G2-3 | Medium, uncommon | Left for later. Don't take the missing line as a sign that the iPhone is monitoring. |
| Home's "Monitoring was interrupted while armed." doesn't say how often, or for how long. Of several cancelled countdowns it names the first, and its line on a quiet night has no day. | G4-3, C2-3, G4-4 | Medium, uncommon | Left for later. The Event Log has each of them, with its time. |
| The Calibrated card doesn't say whether Vision could see anything. | G1-3, G1-4 | Medium, uncommon | Left for later. Before you arm, look at Vision in Test sensors, with the iPhone where it will be. |
| The Apple Watch can say "Ready for alerts" although watchOS delivers them silently. After a time out of reach it taps for the oldest alerts first. | G2-1, G2-2 | Medium, uncommon | Left for later; partly suspected, and not tried on a Watch. Open the Event Log, whatever the Watch showed. |
| Opening the Event Log clears "New" and Home's line, also for an entry that you haven't looked at, or that came in while the log was open. | G4-2, W12-1, W8-7, W12-5, W8-5, W12-4 | Medium, uncommon | On purpose: opening the log is reading it. Go through the whole list before you close it. Only a log that closes by itself after a minute, untouched, leaves its entries new. |
| After iOS has once refused the microphone for a clip, later clips can be silent too, until a photo comes between. | W7-2 | Medium, rare | Left for later. If you want sound in clips, look whether the latest one has it. |
| After a restore, Malinois has the settings of the backup, and no entry says so. | C4-4 | Low, uncommon | Stays. After a restore, look through every page of Settings. |
| A fan or another steady noise can trip Sound, more than once, and is announced like any other tripwire. The Event Log doesn't always say how long Sound was out. | W6-6, W7-7, W7-8 | Low, uncommon | Stays. Leave Sound off where something hums. |
| Home can say that new events aren't being saved although they are, and the entry on a time without iCloud can name too long a time. | W6-4, W6-7 | Low, uncommon | Stays: both err on the careful side. |
| If the camera hangs just as the cable is pulled, the Event Log can leave out that Vision had stopped. | W1-1, W5-1, W7-5, W10-1 | Low, rare | Left for later. The event says that the camera didn't answer: don't count on Vision after it. |
| With "Both" cameras, one of an event's two files can be missing in iCloud or on another device while the event reads "iCloud synced". | W2-3, W4-3, W9-1, W10-5, W11-1 | Low, rare | Left for later. Choose one camera, or share what matters to you from the iPhone that recorded it. |
| If the iPhone corrects its clock while armed, a warning can come late, a photo, a clip or the automatic re-arm can be left out, and Home can take an event for part of your disarm. | W1-4, W1-6, W4-7, W5-6, W5-7, W5-8, W7-10, W7-11, W10-3, W10-6, W11-2, W11-6, W6-1 | Low, rare | Left for later. The event itself is recorded: read every entry. |
| On a full iPhone, entries that are saved late can stand in the wrong place, and Home can then leave out an event or an interruption. | W5-2, W5-9, W6-3, W10-4, W11-3 | Low, rare | Left for later. Make room before you arm, and read every entry. |
| On iOS 18 to 26.0, Volume Buttons switched off in Guided Access's options doesn't lock the buttons on headphones. | W8-6 | Low, rare | Stays. Disconnect headphones and speakers before you arm. |

### Named by number

Each of these 68 needs several unlikely things at once, and all are Low. SECURITY.md states most of these kinds under
"[Limits to understand](../../SECURITY.md#limits-to-understand)". What helps most: arm under Guided Access, on a charger, with room on the iPhone, and read
every entry when you are back.

| What can happen | IDs |
|---|---|
| A stop, a restart or a power cut at the wrong moment can cost a record's latest change, a photo, or an entry of its own. | W1-2, W2-4, W2-8, W3-5, W3-6, W3-8, W4-2, W4-4, W5-10, W6-11, W8-3, W8-8, W10-7, W11-5 |
| A full iPhone, or storage that fails for a moment, can cost an entry, a photo or a clip, or leave Home with the wrong line. | W2-9, W2-12, W3-1, W3-2, W3-3, W3-4, W3-7, W4-10, W4-12, W5-12, W6-2, W6-12, W8-2, W12-9 |
| iCloud, the account and your other devices can show an older state, wait longer than they need to, or count wrongly. | W2-6, W2-7, W2-10, W4-6, W4-8, W4-9, W4-11, W5-5, W8-4, W8-9, W9-7, W10-8, W11-4 |
| Vision, Device motion, Sound or the camera can be out for a short while without an entry, or be named with the wrong cause. | W1-3, W1-7, W1-8, W1-9, W6-9, W6-10, W7-3, W7-4, W7-6, W7-9, W7-12, W10-2, W12-3, W12-7 |
| Just after an update, a move to another iPhone or a restore, single entries can be missing or name the wrong cause. | W9-2, W9-3, W9-4, W9-5, W9-6, W9-8, C4-3 |
| A screen can stay open, close or wait at the wrong moment, or show two times in the wrong order. | W5-11, W12-6, W12-8, W12-10, W12-11, W12-12 |

### Put right

| Finding | ID | Severity, and who meets it | What was done |
|---|---|---|---|
| Home named only the first event's time. A touch of your own just after arming could hide a later one by somebody else. | G4-1 | Medium, uncommon | Home names the last event's time too, if it came more than a minute after the first. Read every entry all the same. |
| If the cable came out between "Start countdown" and the end of the calibration, Power / Cable took "on battery" as its normal state, and nothing said so. | G1-1 | Medium, uncommon | The Event Log says "Monitoring armed, on battery". Look at that entry if you left the iPhone on a charger. |
| With motion data refused in iOS Settings, Home said after every quiet night that monitoring was interrupted. | G3-1 | Medium, uncommon | Home is quiet about it if you armed the iPhone yourself: the arming list has said it before. |
| In a dark room Vision could take the end of Malinois's own light for movement. Suspected, not seen. | G1-2, W6-8 | Medium, uncommon | Vision waits after each such light. With the front camera that is about three seconds without Vision after each warning; the other tripwires go on. |
| The arming list didn't say that the rear camera sees only the table if the iPhone lies on its back. | G3-2 | Medium, uncommon | It says so. Turn the iPhone over, or choose the front camera. |
| Five passages in the documents said too much, contradicted each other or left out a menu's other name. | C5-1, C5-2, C5-4, C5-5, W8-10 | Medium, uncommon | Put right. |
| Pulling down in the Event Log without a connection could leave "Nothing" standing, though iCloud hadn't been asked. | W8-1 | Medium, rare | It says "Nothing on this device" until iCloud has answered. |
| A wrong PIN typed on the armed screen had no lasting place in a full Event Log, though one typed elsewhere in Malinois had. | C2-1 | Medium, rare | The first ten stay until the Event Log has been opened. |
| If Malinois's data had been deleted from iCloud, Malinois could miss it, because it sent waiting events before it looked. | W2-5, W2-1, W2-2 | Medium, rare | It looks first. |
| A clip from another of your devices, already gone from iCloud, was the first to be removed when space ran out. | W2-11 | Medium, rare | Malinois treats it as the only copy. |
| On an iPhone restored from an edited backup, the entry that tells of the restore could be missing in one case. | C4-1 | Medium, rare | Corrected for that case. An edited backup can still go unnoticed in others: SECURITY.md says so. |
| In a noisy room the Calibrated card said "Moderate". | W6-5 | Low, uncommon | It says "Noisy - may false-trip". Sound can still trip there again and again: leave it off in a noisy room. |
| Test sensors asked for a charger where the real reason was that iOS keeps the camera from Malinois. | G3-3 | Low, uncommon | It names the reason. |
| Settings offered to ask for notifications under Guided Access, where iOS shows no question. | G3-4 | Low, uncommon | The button is gone there, and the text says to end Guided Access first. |
| The night's first events could leave a full Event Log just after the disarm. | C2-4, W4-1 | Low, rare | The first 50 of the latest armed session stay until you arm again. |
| A wrong PIN typed to delete a set-aside log didn't make Home ask you to read the Event Log. | C2-5 | Low, rare | Home asks. |
| In rare cases a countdown that ended by itself left no entry of its own. | W5-3, W12-2, W3-9 | Low, rare | It leaves one. |
| A cable that was out only for an instant could go unnoticed. | W7-1, W4-5 | Low, rare | Malinois reads the charger's state as iOS reports the change. |
| A trip could be lost if the iPhone corrected its clock in that same instant. | W5-4, W1-5 | Low, rare | One reading of the clock decides. |
| Three of Malinois's own tests accepted too much. | W11-7, W11-8, W11-9 | Low, rare | They are stricter. |

## The looks at 1.18's parts

54 looks, at 28 subjects: Astra made 27 of them with 503 findings, Mythos 25 with 122, and Mistral 2 with 7. Astra would have held the code back
in most of its looks, Mythos in hardly any. Neither verdict decided alone: each finding was compared with the code, and what
you could meet was corrected or is below. Looks at the tools that build, test and publish Malinois are not counted here: nobody who uses the
app meets what they found.

| Look | Date | Read | Findings, and the verdict in the reader's own words | What became of them |
|---|---|---|---|---|
| designs | 12-23 | two plans: what an armed session leaves behind for the next start, and one noise as one event | Astra: 32, "build it changed" | Both plans were changed in fourteen points before any code. The second one is left for later. |
| comments | 12-25 | the comments in the code, in new words | Astra: 99 comments, "Put them in after the changes below" | The comments were changed first. No line of the app. |
| mac1 | 12-26 | the Mac check | Astra: 40, "I wouldn’t ship the Mac verifier in 1.18 yet, even if the current tests pass."<br>Mythos: 13, "Yes, once your test run passes and two small things are put right." | Seventeen points went in before the next look. |
| mac2 | 12-27 | the Mac check, corrected | Astra: 24, "I would hold the Mac verifier even if the current tests pass."<br>Mythos: 2, "Yes, once your test run passes." | Ten more. |
| mac3 | 12-27 | the same once more | Astra: 18, "I would hold the Mac verifier for two fixes, even if the current tests pass."<br>Mythos: 2, "Yes, once your test run passes." | Two lines of the report and three sentences. |
| pro | 12-27 | Malinois without its check for Pro | Astra: 16, "I would fix one recovery gap before shipping 1.18, even if the existing tests pass."<br>Mythos: 2, "Yes: as far as reading can tell, this is ready to go into 1.18 once its tests pass." | The gap is closed. It was older than 1.18. |
| ground | 12-27 | the groundwork: every kind of entry, and what becomes of it | Astra: 9, "I would keep this groundwork and build on it once the tests pass, with two issues to settle first."<br>Mythos: 10, "Yes: the later branches of 1.18 can stand on this once its tests pass." | Thirteen points, among them ten lasting places in a full Event Log for unread entries that say that something is missing. |
| after | 12-27 | the corrections after the two looks before | Astra: 21, "I would hold 1.18 even if the current tests pass."<br>Mythos: 6, "Ready for 1.18 once your test run passes." | Three corrections and four sentences. |
| session | 12-27 | how long nothing was monitored, and iCloud | Astra: 31, "I would hold both branches for fixes."<br>Mythos: 10, "Both branches can go on to the release." | Nine corrections and six sentences. |
| attack | 12-27 | three parts joined, for the attack alone | Mistral: 2, "release-blocking until the phone test settles it" | Both corrected. |
| orders | 12-27 | tests that try events in every order | Astra: 23, "They cannot yet support all twelve promises."<br>Mythos: 12, "they show less than they say, in one way that matters most." | The tests were made stricter. No fault in the app. |
| sounds | 12-27 | a sound of Malinois's own for alerts, and a choice of ten | Astra: 11, "I’d hold the ten choices."<br>Mythos: 6, "the choice of ten: not yet." | 1.18 has the one sound. The choice is left for later. |
| start | 12-27 | what Malinois does at a start after it was stopped while armed | Astra: 24, "Hold this branch."<br>Mythos: 3, "Yes, by reading, once one thing is put right."<br>Mistral: 5, "Do not release 1.18 as keeping its recovery promises yet." | Eight corrections. |
| camera | 12-27 | a plan for the camera's code | Astra: 16, "Leave steps 1 and 2 out of this release."<br>Mythos: 9, "not as it stands." | Both steps are left out. The new tests went in. |
| start2 | 12-28 | the corrections to the start | Astra: 8, "Hold the release."<br>Mythos: 3 | Three more corrections, and two tests. |
| key1 | 12-28 | a new signing key after a move to another iPhone | Astra: 12, "Hold the merge, keep the main fix."<br>Mythos: 4, "can be merged as it is." | Corrected, and read again. |
| key2 | 12-28 | the same, corrected | Astra: 11, "hold the merge."<br>Mythos: 3, "Part A can be merged as it is." | An iPhone was asked how iOS answers, and the code became simpler. |
| screens1 | 12-28 | Malinois's screens | Astra: 16, "I’d hold the release."<br>Mythos: 2, "Yes, after one ruling." | Twelve of Astra's were corrected; four are left. |
| trip1 | 12-28 | the tripwires and the siren | Astra: 26, "I would hold this branch back from release."<br>Mythos: 8, "Yes, after two trials on a phone, one small cure and three corrected sentences." | Thirteen points, among them a camera that gives no pictures for a while and then goes on. |
| key3 | 12-28 | the signing key's new form, and tests behind a locked screen | Astra: 9, "Hold."<br>Mythos: 2, "can merge as it is." | Four corrections, the rest words or limits. |
| trip2 | 12-28 | the tripwires, corrected | Astra: 21, "Hold the merge, with or without the last three commits."<br>Mythos: 5, "Yes. With its last three commits" | Seventeen of Astra's went in, three wait for an iPhone, one is stated. |
| saving1 | 12-28 | how photos, clips and the log are saved | Astra: 24, "Hold the release for fixes."<br>Mythos: 3, "Can the branch go on to the release? Yes." | Most were corrected; a few are left for later. |
| screens2 | 12-28 | the screens, corrected | Astra: 15, "I’d hold part one for two wording fixes and a Motion check."<br>Mythos: 6, "Can part one merge? Yes." | Seven points; the rest is stated. |
| saving2 | 12-28 | the saving, corrected | Astra: 21, "I would hold the merge."<br>Mythos: 3, "Can the branch merge? Yes." | One was serious, and is corrected: a photo's only copy could be removed while its event read "iCloud synced". |
| screens3 | 12-28 | the screens for the third time | Astra: 18, "I'd hold the merge until Test sensors and the Guided Access walkthrough are corrected."<br>Mythos: 2, "Can the branch merge? Yes." | Seven points; the rest is left. |
| trip3 | 12-28 | the tripwires for the third time | Astra: 23, "I would hold the merge."<br>Mythos: 3, "Can the branch merge? Yes." | One rule for every silence of the camera, and some smaller points. |
| key4 | 12-28 | the signing key for the last time | Astra: 17, "I would hold the merge."<br>Mythos: 0, "Can the branch merge? Yes, as it is." | Five corrections in the app; the rest is stated. |
| join | 12-29 | what the large review changed, and the volume slider | Astra: 17, "I would hold this snapshot for a short round of fixes before shipping 1.18."<br>Mythos: 3, "Can this go into 1.18? Yes." | Ten of Astra's were put right; the rest is stated. |

### Still open from the looks

| Finding | Look | Severity, and who meets it | What was done |
|---|---|---|---|
| An alert that says "disarmed" can come late, even after the iPhone was armed again. | session-a, session-m | Medium, uncommon | On purpose: to leave it out could hide that somebody else used your PIN. Look at the Event Log, which has the time. |
| An event's graph doesn't show a tripwire that joined the event later. | screens1-a | Medium, uncommon | Left for later. The event names every tripwire. |
| Test sensors can say something wrong for a moment, as while Sound is learning the room. | screens3-a | Low, uncommon | Left for later. Wait a few seconds and look again. |
| On a full iPhone, a signed ZIP can lack the beginning of the armed session, and an entry saved late can stand above newer ones. | start-a, start-m | Low, rare | Stays. Make room before you arm. |
| A clip can lack sound without a word if iOS refuses the microphone for that clip alone. Never seen. | camera-a | Medium, rare | Left for later. |
| After a loss of the settings, a countdown that you started and that was closed can leave no entry. | start2-a | Low, rare | Stays. Home says that the settings were lost: look through every page of Settings, then arm again. |
| After a restart, ARM can do nothing until iOS tells Malinois that the iPhone is unlocked. Never seen. | start-a | Low, rare | Stays. Close Malinois, open it again, and stay until the Calibrated card shows. |
