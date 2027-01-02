# Malinois

An unattended-device tamper detector for iPhone.

**[Download on the App Store](https://apps.apple.com/us/app/malinois-device-anti-tampering/id6797636246)**

[What it catches, what it cannot do, and how to set it up](https://john-comptonemail-com.github.io/malinois/), on one page.

Malinois needs iOS 18 or later; its Apple Watch app needs watchOS 10 or later.

<p>
<img src="screenshots/1-home.png" width="250" alt="Home">
<img src="screenshots/3-arming.png" width="250" alt="The arming screen">
<img src="screenshots/2-event-log.png" width="250" alt="The Event Log">
</p>

*Home, the arming screen and the Event Log, as in the App Store listing.*

Malinois' singular objective is that you either:

- **A.** Return to an unattended device in the same state you left it, or
- **B.** Know that unauthorized access was attempted (or succeeded)

It is designed for that to hold even when the person who handles your phone knows your iPhone passcode. Malinois is a detector, not a lock: knowing is the goal, and the photo or clip it takes is best-effort evidence on top. It watches only while it's open on the screen.

Once armed, if the phone is moved, tilted, unplugged, handled or touched, Malinois logs a tripwire event, tries to capture a photo or clip, and writes it to a PIN-gated Event Log. Arms, disarms and tripwire events are logged with no way to delete a single entry, not even with your PIN.

> ⚠️ Use this only on **your own device**. It is a personal anti-tampering / anti-snoop tool, not a surveillance tool for other people.

**Before you rely on it:** turn on Guided Access with its Side Button option off, its Volume Buttons option off too if a siren can sound (in Siren mode, or with *Alarm on suspected attack* on), and its other options at their defaults, give Guided Access and Malinois codes of their own rather than your iPhone passcode, with Face ID and Touch ID off for ending Guided Access, leave the other accessibility settings at their defaults (Voice Control and AssistiveTouch off among them), and, on an iPhone with USB-C, set iOS to ask before new wired accessories connect (iOS Settings → Privacy & Security → Wired Accessories). Malinois checks that Guided Access is on and, since 1.17, warns when VoiceOver is on and, under Guided Access, AssistiveTouch. It can't check most of the other settings: those are up to you. Your iPhone needs a passcode too (the arming screen warns when it has none): without one, a forced restart leaves it open and clears the wait Malinois sets after wrong PINs.

**While Guided Access is on, your iPhone can't call emergency services, and Crash Detection doesn't work.** To call for help, end Guided Access first: triple-click the side (or Home) button, enter your Guided Access passcode and tap **End**. If that does nothing on iOS 18, double-click.

**What you'll find afterwards**

<table>
<tr><th align="left" width="28%">If someone…</th><th align="left">You'll find</th></tr>
<tr><td valign="top">picks up, moves, touches or unplugs the phone</td><td valign="top">An event in the Event Log: the time, the sensors that fired, and a photo or clip when the camera could take one; a very small or slow movement can go unnoticed. With iCloud access verified, iCloud backup on and a connection, the event's record reaches your iCloud before the photo, and your other devices get an alert once Malinois on each iPhone or iPad has a PIN, verified iCloud access and notifications allowed, and Malinois has been opened once on your Apple Watch.</td></tr>
<tr><td valign="top">keeps jostling or tapping it to bury the real event</td><td valign="top">One "sustained activity" record instead of a flooded log, with photos still taken on a timer. Since 1.17 another tripwire, such as the cable, still shows: as an event of its own, or in the one being recorded.</td></tr>
<tr><td valign="top">tries wrong PINs</td><td valign="top">Wrong disarm PINs are in the Event Log, with a front-camera photo when available. Since 1.15 a wrong PIN on any other PIN screen leaves a status entry naming the screen.</td></tr>
<tr><td valign="top">disarms it with your PIN</td><td valign="top">A disarm record. With iCloud access verified and iCloud backup on, your other devices get a disarm alert.</td></tr>
<tr><td valign="top">knows your iPhone passcode and forces a restart to get in</td><td valign="top">Malinois is no longer on the screen, or it has been armed for less time than you were away. Once you open it, the log says "Monitoring interrupted", and when.</td></tr>
<tr><td valign="top">knows your Guided Access passcode and closes Malinois</td><td valign="top">The next time Malinois runs, it records "Monitoring interrupted".</td></tr>
<tr><td valign="top">deletes Malinois</td><td valign="top">The app and its log are gone, which is itself the sign. With Guided Access on, getting to the Home Screen to delete it takes one of your passcodes. Events already uploaded can survive in your iCloud; SECURITY.md says when they can't.</td></tr>
<tr><td valign="top">switches the phone off or destroys it straight away</td><td valign="top">With iCloud access verified, iCloud backup on and a connection, the event's record goes up before the photo, so it can reach your iCloud first. Without a connection, nothing leaves the phone.</td></tr>
<tr><td valign="top">blocks its signal</td><td valign="top">Since 1.17, an entry in the Event Log once the network has been gone for 30 seconds, and another when it is back. With <em>Alarm on suspected attack</em> on (off on a new install since 1.17; an update keeps your setting), once the phone has had a connection while armed: losing every connection for 30 seconds sounds the siren at full volume and leaves a signal-loss entry, and a tripwire that fires with the connection gone sounds it too. With iCloud backup on, a trip's send to iCloud that fails can sound it as well. That siren stops after two minutes, at your PIN, or when a lost network returns; another trip can start it again. An ordinary outage can set it off; a phone that someone keeps carrying may stay silent. Read the Event Log.</td></tr>
</table>

**When you come back:** before typing your PIN, look at "Armed for" above the pad: it should match how long ago the countdown ended. After disarming, Home's "Last armed" line should start when the countdown ended; if it starts later, your armed session may have ended and another begun. Then open the Event Log and read every entry since you armed, not just the newest or those marked New (entries such as "Monitoring disarmed" never are): a disarm you didn't make or a wrong PIN means someone tried, even if the phone looks untouched. "Monitoring interrupted" means Malinois stopped while armed: someone may have caused it, but so can a crash or a flat battery, so read the entries around it.

Until you verify iCloud access, and while iCloud backup is off, Malinois sends none of your events to iCloud, so a wiped or destroyed phone takes its record with it (your paired Apple Watch can still get an alert straight from the phone, and Malinois asks Apple to certify the key it signs events with, which carries none of them); only an earlier iOS backup might hold a copy. What can get around Malinois, and its limits, stand in [SECURITY.md](SECURITY.md). You can check all of this against the code: this repository holds the source of every release since 1.2, with no third-party code ([what this repository is](#what-this-repository-is), and what it can't prove).

**Check it yourself**, in a clone of this repository (`git clone https://github.com/john-comptonemail-com/malinois.git`, then `cd malinois`). The app has no networking code of its own. This searches its Swift for `URLSession`, the usual way an iOS app talks to a web server, and for web addresses, written out or built from parts:

```sh
grep -rnE 'URLSession|URLComponents|URL\(string|https?://' --include='*.swift' Malinois MalinoisEvidence MalinoisWatch MalinoisNotificationService MalinoisWatchNotificationService
```

It prints only lines from `Malinois/Support/Brand.swift`, which builds the app's four web addresses, all rows in Settings: Help & FAQ, Privacy policy and View source open in Safari when you tap them, and Rate Malinois opens the App Store. The app itself fetches nothing from them.

Anything the app itself sends goes through one of five Apple frameworks; this lists the files that use them:

```sh
grep -rlE '^import (CloudKit|StoreKit|WatchConnectivity|DeviceCheck|Network)$' --include='*.swift' Malinois MalinoisWatch MalinoisNotificationService MalinoisWatchNotificationService
```

CloudKit carries the iCloud copies and alerts (the alert extension and the watch use it only to read which alert a push is, and the watch to check the account and its alert subscription); StoreKit, Apple's rating request; WatchConnectivity, the iPhone's link to its own watch; DeviceCheck, App Attest, which certifies the key the phone signs its records with; Network only watches whether a connection is up. When iCloud Keychain is on, iOS also syncs one item that Malinois versions before 1.18 left in it, a mark called Early Access, as the privacy policy says. What you send yourself is separate: Share hands a copy to iOS's share sheet.

## Try it out

To see the sensors react before you arm anything, tap **Test sensors** on the home screen: nothing is recorded and no events are logged.

1. **First run** — a new install opens on a welcome screen: **See it work** tries the sensors with nothing recorded, before any PIN. Then **Set a PIN**, 4 digits (or 6).
2. Tap **ARM**. The camera prompt appears the first time; allow it.
3. On the arming screen, **triple-click the side button** to start **Guided Access** (one-time iOS setup: Settings → Accessibility → Guided Access).
4. Tap **Start countdown** and set the device down, screen up. The first time, one more screen comes: read it and tap **I understand**. Stay until the card after the calibration shows: monitoring begins with it. If its title is **Not fully calibrated**, read what it says. Then go about your business. The screen goes dark.
5. **To disarm:** press and hold the screen for 5 seconds, enter your PIN, then triple-click again to end Guided Access. If that does nothing on iOS 18, double-click. Evidence is in the **Event Log**.

**Enable Guided Access before you trust an armed phone unattended.** You can skip it while getting a feel for the app, but it's what stops someone from simply closing Malinois. One-time setup: Settings → Accessibility → Guided Access. Triple-click the side button on the arming screen to start Guided Access, and triple-click again after disarming to end it (if that does nothing on iOS 18, double-click). In Guided Access's Passcode Settings, give it a passcode of its own and leave Face ID (or Touch ID) off: anyone who knows your iPhone passcode can add their own face or fingerprint and end Guided Access with it, and Face ID there also seems to make the open "Guided Access is not available" iOS bug more likely. In Guided Access's **Session Settings** (Options on iOS 18), turn **Side Button** off (Sleep/Wake Button on older phones), so one press can't lock the screen and pause monitoring; a press then only shows the iOS reminder, and ending Guided Access still needs its passcode, or Face ID or Touch ID if you allowed them in Guided Access's settings. Malinois has its own PIN, so leave iOS's Require Face ID off for it. With it on, a phone locked and woken while armed shows iOS's Face ID prompt over Malinois, with the siren playing behind it, before you can reach the PIN pad. In Siren mode, or with *Alarm on suspected attack* on, turn Volume Buttons off there too, so that nobody can turn the siren down. If Guided Access starts at once, triple-click again, enter its passcode and tap Session Settings (Options on iOS 18) instead of End. If that does nothing on iOS 18, double-click. Turn Side Button off there, and tap Resume. Leave Guided Access's other options at their defaults: Malinois is not tested with them changed. For the strongest protection, leave accessibility settings other than Guided Access at their defaults while Malinois is armed: Guided Access does not switch them all off. Voice Control's "Close application" command can close Malinois even under Guided Access, and AssistiveTouch can lock the phone. Many people rely on these features; if you do, bear in mind that while Malinois is armed, they work for anyone who picks up the phone, too. Optional hardening: Screen Time → Content & Privacy Restrictions → Deleting Apps → Don't Allow, behind a Screen Time passcode, since deleting the app is the one thing that destroys the on-device log.

## AI Disclosure

**I am a data engineer who wanted an app that didn't exist, but I am not an iOS developer and don't read Swift.** Malinois was developed in its entirety using AI tools; primarily Claude Opus 5.5, with Claude Opus 5.6 currently used. Rounds of adversarial reviews are performed with multiple passes from different models (currently GPT-6.3 Astra, Mythos 5.2, Gemini 4 Neon and DeepSeek V4.1 Flash) and I decide, from their findings, when a release is ready (they do not always agree: [reviews](reviews/README.md) has what was done about each finding of the full reviews). The proposals come from AI too, and I accept, change or refuse them. I test on an iPhone 17 Pro, an iPhone Air and an Apple Watch Ultra 3. The majority of the documentation is also AI-generated. As with most docs these days, I find it frustrating to read at times, but I also feel it would be deceptive on my part to try and conceal it by rewriting, so I've reviewed it for obvious errors and largely left it as-is.

This is ultimately a personal project, but it's a project I think others might find a use for, and it would not have happened without AI. As such, please poke holes in the code, the assumptions and decisions I made, threat model thinking, anything and everything: I'm relying on it too.

**What you can check rather than take on trust.** Most rules in SECURITY.md are pinned by a unit test; [Where to look](#where-to-look) names the files, and the tests behind each invariant. Every release goes through adversarial reviews by other AI models, some of them from this public repository alone. No person from outside has reviewed Malinois's code or its security yet, but I would enthusiastically welcome that. If you find something, [SECURITY.md](SECURITY.md#report-a-security-issue) says how to reach me. Each finding and what was done about it is tracked in a numbered ledger before the fix ships. Builds are tested on two iPhones and an Apple Watch. The full test run for each release is in its [GitHub Release notes](https://github.com/john-comptonemail-com/malinois/releases). From 1.12, what was done about each finding of the full reviews is in [reviews](reviews/README.md), with the reports; from 1.17 a release's reports follow once the fixes planned from them are out.

## How this is engineered

- About 61,000 lines of Swift across the app, its watch app, two extensions and the Mac verifier, and no third-party code: what you see is everything that runs.
- 6,119 unit tests in 432 files, 172,422 lines of tests. Most rules in SECURITY.md are pinned by one.
- The decisions that matter are pure functions, 370 of them, most tested on their own.
- 138 design decisions are written up as records in `docs/adr`, which the code cites ("ADR 0039").
- Fixes cite a numbered findings ledger by item number, which stays private.

## What it costs

Malinois is free. There is nothing to buy in it. The only people it has enriched so far are Anthropic's investors.

## What's new in 1.18

- The Event Log now reports more gaps in monitoring: a tripwire that couldn't start, short stops that add up, and the total time Malinois was off the screen. It also says if a siren was interrupted.
- A wrong PIN typed while a photo or clip is being taken is now an event of its own, saved at once and sent like any other.
- Home tells you if it finds the iCloud alerts to your other devices off, or if some earlier events couldn't be saved.
- Malinois now signs your new events even after a move to a new iPhone or a restore from a backup: it gets a new signing key by itself. If it can't yet, Home tells you what to do. The Event Log notes the new key.
- The Event Log now keeps room for up to 100 events from your other devices, even when it is full.
- "You (disarm)" is now "Right PIN entered", since Malinois can tell that the PIN was right, but not who typed it.
- The Event Log and Settings close by themselves after a minute without a touch.
- "Free up iCloud space…" (Settings → iCloud) is now shown whatever storage setting you have chosen.
- If a siren can sound, the arming screen now has a slider for its volume. Set it before you start Guided Access.
- Update Malinois on your other iPhone or iPad too: a tamper alert there now has a sound of Malinois's own. A disarm alert keeps the standard sound, and Apple Watch its own.

Earlier releases are listed in [CHANGELOG.md](CHANGELOG.md).

Solo project, no dates. If something here matters to you, or something missing does, support@comptonemail.com reaches me.

**Found something?** A security problem: report it privately, with **Report a vulnerability** on this repository's [Security tab](https://github.com/john-comptonemail-com/malinois/security) or by email ([SECURITY.md](SECURITY.md#report-a-security-issue) says what helps). A question about using the app: [Help & FAQ](https://john-comptonemail-com.github.io/malinois/support/). A bug or an idea: open an [issue](https://github.com/john-comptonemail-com/malinois/issues). Everybody can read it, so leave out anything private, and never put a security problem there. Pull requests stay closed. The app itself sends me nothing about how it's used (no analytics, no crash reporter of its own), so apart from the figures Apple gives every developer, I only hear of a problem when someone tells me.

---

## What this repository is

This is the **source of each release since 1.2**, published so the app's privacy
and security claims can be checked against the code rather than taken on
trust. Each commit here corresponds to one App Store release (1.3 has a second commit, which corrects its build number). This repository starts at 1.2; 1.0 and 1.1 shipped before it was set up and are not here. 1.0 could not have been published as shipped anyway: it was archived from a working copy with changes that were never committed, so its tag in the private repository does not have the exact source of the build (a comment in `Malinois/Support/Info.plist` says so). The app source
is byte-identical to what was submitted, with two changes: the developer
team ID is removed from the project file, and the lint settings drop the exclusion of a local folder this mirror
doesn't have. (This README, CHANGELOG.md, the licence files, .gitignore and the decision records' index
exist only in this mirror. SECURITY.md is published as written from 1.6 on;
earlier releases carried light adaptations to it.)

It is a **mirror**: development happens in another repository, the two histories never merge, and new code
appears here when — and only when — a release ships. So pull requests stay closed. Issues are open for bugs and
ideas: if you know the change you want, describe it there.

One honest limitation: iOS offers no reproducible builds, so this repository
cannot *prove* that the binary on the App Store was compiled from exactly this
tree. What it can do is let you read what the app is designed to do — every
claim in the privacy policy and in [SECURITY.md](SECURITY.md) is checkable
against this source.

## Where to look

- **[SECURITY.md](SECURITY.md)** — what Malinois tells you, how to set it up, what to look for when you come back, and its limits, about 1,100
  lines. If you read one file, read this one.
- **[SECURITY-REFERENCE.md](SECURITY-REFERENCE.md)** — a full threat model and technical reference, for reviewers, about 1,800
  lines.
- **`Malinois/`** — the app. No third-party dependencies, by design: what you
  see is everything that runs.
- **`MalinoisTests/`** — the unit tests. Most security rules in SECURITY.md
  are pinned by a test here.
- **[`reviews/`](reviews/README.md)** — from 1.12, each release's full-review reports, as the reviewers wrote them, and what was done about each finding; from 1.17 the reports follow once the fixes planned from them are out.
- **`docs/adr/`** — the design decisions, one record each, as written when they were made; the code
  cites them by number, and [the index](docs/adr/README.md) lists them. Some records also name files that stay in the private repository (design pages, development records, the store texts and the release tools); those are not here.

**A reviewer's map**, one line each:

- The PIN's storage and lockout: `Malinois/Services/KeychainService.swift`.
- The crash-durable log, its write-ahead journal and quarantine: `Malinois/Services/EventStore.swift`.
- What happens at a trip, the record before the response: `Malinois/Services/MonitoringTripResponder+Responses.swift` (`startAnswer`); what follows from it, in one table: `Malinois/Services/ResponseTable.swift`.
- Which account may receive evidence, and the upload chain: `Malinois/Services/CloudEnrollment.swift` and `Malinois/Services/CloudExfiltrator.swift`.
- The disarm hold and the attribution window: `Malinois/Services/DisarmEntryCoordinator.swift`.

**Invariants**, each checkable against the code and its tests:

- The record is written and synced to disk before anything responds: before the alarm, before the camera. If that write fails, the response still goes ahead and Home reports the failure.
  Code: `Malinois/Services/MonitoringTripResponder+Responses.swift` (`startAnswer`), `Malinois/Services/EventStore.swift` (`add`). Tests: `EngineCharacterizationTests.testTheFactIsRecordedBeforeTheCaptureAnswers`, `Item77RegressionTests.testTheBlackoutRecordExistsBeforeTheEscalation`, `EventTests.testEveryJournalAppendIsFullySyncedBeforeAddReturns`, `Item73RegressionTests.testAJournalThatCannotBeWrittenIsSurfaced`, `Item183InvariantTests.testATripWhoseRecordCannotBeWrittenStillResponds`.
- There is no delete control for the event log's records; only its size limits remove them, and SECURITY.md says which removals the log reports. An event log Malinois had to set aside can be deleted whole, with the PIN, and that leaves a status entry.
  Code: `Malinois/Services/EventStore.swift` (`pruneToCountCap`), `Malinois/Services/MonitoringEngine+AuditRecords.swift` (`deleteSetAsideLog`). Tests: `EventTests.testEventStorePrunesToCapKeepingNewest`, `Item114UnsyncedRemovalTests.testTheEngineRecordsOneMarkerOnPro`, `Item90SignerTests.testOnlyTheLimitsRemovalsAreRetiredAndAnyOtherLeavingIsDeclared`, `Item122SetAsideLogTests.testDeletesStepsAskForThePINFirstEveryTime`, `Item122SetAsideLogTests.testTheEnginesDeleteWritesAStatusEntryWithItsNumbers`.
- A Keychain that cannot be read is never taken for "no PIN": setup is never offered over a sealed one.
  Code: `Malinois/Services/KeychainService.swift`. Tests: `KeychainServiceTests.testItemReadKeepsSealDistinctFromAbsence`, `KeychainServiceTests.testASealedKeychainDefersClassificationEntirely`.
- Monitoring continues during PIN entry; PIN keys are not touch trips.
  Code: `Malinois/Services/DisarmEntryCoordinator.swift`, `Malinois/Views/ArmedView.swift`. Tests: `Item167ReviewTests.testAnEarlyUntilClearWarningThePadHeldBackShowsWhenThePadCloses`, `DisarmEntryCoordinatorTests.testBeginOpensThePadAndSeedsTheGrace`, `Item183InvariantTests.testWhileThePINPadIsUpTheArmedScreenHasNoTouchLayer`.
- Malinois sends your events only to your own iCloud account, once you have verified iCloud access and while iCloud backup is on, and its alerts only to your own devices (it also asks Apple to certify its signing key; the phone's own iCloud or computer backups are separate).
  Code: `Malinois/Services/MonitoringCloudCoordinator+Transfers.swift` (`exfiltrate`), `Malinois/Services/CloudEnrollment.swift`. Tests: `CloudEnrollmentTests.testUnverifiedEngineDoesNotAttemptEveryPendingUpload`, `Item115CloudBackupTests.testNothingUploadsWhileBackupIsOffExceptTheEntryThatSaysSo`, `Item115CloudBackupTests.testHeartbeatsStopWhileBackupIsOff`, `CloudEnrollmentTests.testNewEvidenceCannotTransferToAnotherAccount`.

Building requires Xcode and your own signing settings; the project file ships
with no development team set.

## Checking an evidence bundle

When Malinois 1.10 or later shares an event the iPhone signed, it adds a ZIP named "Malinois evidence" with the event's date and time. To check one on a Mac with Xcode, or only its command-line tools (`xcode-select --install`), build the verifier from this repository and run it on the ZIP as you received it:

```sh
git clone https://github.com/john-comptonemail-com/malinois.git
cd malinois
swiftc -O MalinoisEvidence/*.swift MalinoisVerifier/*.swift -o malinois-verify
./malinois-verify "Malinois evidence 2026-10-31 1302.zip"
```

Build it from the newest release: an older verifier can print PASS where this one doesn't.

It prints each key Apple certified, the signatures, the counters, the export, the record's revisions and its attachments, then PASS or the problems it found. Apple's App Attestation root certificate is built in; to check against your own copy from https://www.apple.com/certificateauthority/, add `--root Apple_App_Attestation_Root_CA.pem`. Never use `--root` with a file that came with a bundle or from its sender: the verifier then checks against that file instead of Apple's root, and reports NOT CHECKED AGAINST APPLE in place of PASS, with exit status 3. Run it as an ordinary program: the certificate check uses macOS's trust service. What a check shows, and what it cannot, is in SECURITY.md ("Evidence someone else can check").

A ZIP from Malinois 1.11 or later can also include the phone's signed statement naming signatures it made and did not keep (it stopped before saving them), which the verifier reports as information, not as a problem; such a ZIP needs the verifier from 1.11 or later, since 1.10's says it is "in another format".

If Malinois on that iPhone ever had to set aside an event log, tell the recipient before you send a ZIP: its check can end with problems, since the iPhone signed that records left its log. Since 1.18 the problems name only the records that Malinois couldn't read. If an earlier version set the log aside, they name all of that log's records.

## License

GPL-3.0-or-later — see [LICENSE](LICENSE), with an App Store additional
permission and a name/artwork reservation in
[LICENSE-EXCEPTION.md](LICENSE-EXCEPTION.md).
