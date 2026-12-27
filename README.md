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

**Before you rely on it:** turn on Guided Access with its Side Button option off and its other options at their defaults, give Guided Access and Malinois codes of their own rather than your iPhone passcode, with Face ID and Touch ID off for ending Guided Access, leave the other accessibility settings at their defaults (Voice Control and AssistiveTouch off among them), and set iOS to ask before new wired accessories connect. Malinois checks that Guided Access is on and, since 1.17, warns when VoiceOver is on and, under Guided Access, AssistiveTouch. It can't check most of the other settings: those are up to you. Your iPhone needs a passcode too (the arming screen warns when it has none): without one, a forced restart leaves it open and clears the wait Malinois sets after wrong PINs.

**While Guided Access is on, your iPhone can't call emergency services, and Crash Detection doesn't work.** To call for help, end Guided Access first: triple-click the side (or Home) button, enter your Guided Access passcode and tap **End**.

**What you'll find afterwards**

| If someone… | You'll find |
|---|---|
| picks up, moves, touches or unplugs the phone | An event in the Event Log: the time, the sensors that fired, and a photo or clip when the camera could take one. With iCloud access verified, iCloud backup on and a connection, the event's record reaches your iCloud before the photo, and your other devices get an alert once Malinois on each iPhone or iPad has a PIN, verified iCloud access and notifications allowed, and Malinois has been opened once on your Apple Watch. |
| keeps jostling or tapping it to bury the real event | One "sustained activity" record instead of a flooded log, with photos still taken on a timer. Since 1.17 another tripwire, such as the cable, normally still leaves an event of its own. |
| tries wrong PINs | Wrong disarm PINs are in the Event Log, with a front-camera photo when available. Since 1.15 a wrong PIN on any other PIN screen leaves a status entry naming the screen. |
| disarms it with your PIN | A disarm record. With iCloud access verified and iCloud backup on, your other devices get a disarm alert. |
| knows your iPhone passcode and forces a restart to get in | The phone is normally at its lock screen when you return, not Malinois's dark screen. The handling before the restart is normally recorded, and the next time Malinois runs it normally records "Monitoring interrupted" and that the phone restarted. |
| knows your Guided Access passcode and closes Malinois | The next time Malinois runs, it normally records "Monitoring interrupted". |
| deletes Malinois | The app and its log are gone, which is itself the sign. With Guided Access on, getting to the Home Screen to delete it takes one of your passcodes. Events already uploaded can survive in your iCloud; SECURITY.md says when they can't. |
| switches the phone off or destroys it straight away | With iCloud access verified, iCloud backup on and a connection, the event's record goes up before the photo, so it can reach your iCloud first. Without a connection, nothing leaves the phone. |
| blocks its signal | Since 1.17, normally an entry in the Event Log that the network was lost, and another when it is back. With *Alarm on suspected attack* on (off on a new install since 1.17; an update keeps your setting), once the phone has had a connection while armed: losing every connection for 30 seconds normally sounds the siren at full volume and leaves a signal-loss entry, and a tripwire that fires with the connection gone normally sounds it too. With iCloud backup on, a trip's send to iCloud that fails can sound it as well. That siren stops after two minutes, at your PIN, or when a lost network returns; another trip can start it again. An ordinary outage can set it off; a phone that someone keeps carrying may stay silent. Read the Event Log. |

**When you come back:** before typing your PIN, look at "Armed for" above the pad: it should match how long ago the countdown ended. After disarming, Home's "Last armed" line should start when the countdown ended; if it starts later, your armed session may have ended and another begun. Then open the Event Log and read every entry since you armed, not just the newest or those marked New (entries such as "Monitoring disarmed" never are): a disarm you didn't make or a wrong PIN means someone tried, even if the phone looks untouched. "Monitoring interrupted" means Malinois stopped while armed, and the entry normally says how: someone may have caused it, but so can a crash or a flat battery, so read the entries around it.

Until you verify iCloud access, and while iCloud backup is off, Malinois sends none of your events to iCloud, so a wiped or destroyed phone takes its record with it (your paired Apple Watch can still get an alert straight from the phone, and Malinois asks Apple to certify the key it signs events with, which carries none of them); only an earlier iOS backup might hold a copy. Sensors have thresholds and iOS can stop any app: [SECURITY.md](SECURITY.md) lists the known gaps. You can check all of this against the code: this repository holds the source of every release since 1.2, with no third-party code ([what this repository is](#what-this-repository-is), and what it can't prove).

**Check it yourself**, in a clone of this repository (`git clone https://github.com/john-comptonemail-com/malinois.git`, then `cd malinois`). The app has no networking code of its own. This searches its Swift for `URLSession`, the usual way an iOS app talks to a web server, and for web addresses, written out or built from parts:

```sh
grep -rnE 'URLSession|URLComponents|URL\(string|https?://' --include='*.swift' Malinois MalinoisEvidence MalinoisWatch MalinoisNotificationService MalinoisWatchNotificationService
```

It prints only lines from `Malinois/Support/Brand.swift`, which builds the app's four web addresses, all rows in Settings: Help & FAQ, Privacy policy and View source open in Safari when you tap them, and Rate Malinois opens the App Store. The app itself fetches nothing from them.

Anything the app itself sends goes through one of five Apple frameworks; this lists the files that use them:

```sh
grep -rlE '^import (CloudKit|StoreKit|WatchConnectivity|DeviceCheck|Network)$' --include='*.swift' Malinois MalinoisWatch MalinoisNotificationService MalinoisWatchNotificationService
```

CloudKit carries the iCloud copies and alerts (the alert extension and the watch use it only to read which alert a push is, and the watch to check the account and its alert subscription); StoreKit, Apple's rating request and a check for an earlier purchase; WatchConnectivity, the iPhone's link to its own watch; DeviceCheck, App Attest, which certifies the key the phone signs its records with; Network only watches whether a connection is up. When iCloud Keychain is on, iOS also syncs one Malinois item through it, a mark called Early Access, as the privacy policy says. What you send yourself is separate: Share hands a copy to iOS's share sheet.

## Try it out

To see the sensors react before you arm anything, tap **Test sensors** on the home screen: nothing is recorded and no events are logged.

1. **First run** — a new install opens on a welcome screen: **See it work** tries the sensors with nothing recorded, before any PIN. Then **Set a PIN**, 4 digits (or 6).
2. Tap **ARM**. The camera prompt appears the first time; allow it.
3. On the arming screen, **triple-click the side button** to start **Guided Access** (one-time iOS setup: Settings → Accessibility → Guided Access).
4. Tap **Start countdown**, set the device down, screen up, and go about your business. The countdown ends, sensors calibrate, and the screen goes dark.
5. **To disarm:** press and hold the screen for 5 seconds, enter your PIN, then triple-click again to end Guided Access. Evidence is in the **Event Log**.

**Enable Guided Access before you trust an armed phone unattended.** You can skip it while getting a feel for the app, but it's what stops someone from simply closing Malinois. One-time setup: Settings → Accessibility → Guided Access. Triple-click the side button on the arming screen to start Guided Access, and triple-click again after disarming to end it. In Guided Access's Passcode Settings, give it a passcode of its own and leave Face ID (or Touch ID) off: anyone who knows your iPhone passcode can add their own face or fingerprint and end Guided Access with it, and Face ID there also seems to make the open "Guided Access is not available" iOS bug more likely. In Guided Access's **Options**, turn **Side Button** off (Sleep/Wake Button on older phones), so one press can't lock the screen and pause monitoring; a press then only shows the iOS reminder, and ending Guided Access still needs its passcode, or Face ID or Touch ID if you allowed them in Guided Access's settings. Malinois has its own PIN, so leave iOS's Require Face ID off for it. With it on, a phone locked and woken while armed shows iOS's Face ID prompt over Malinois, with the siren playing behind it, before you can reach the PIN pad. Leave Guided Access's other options at their defaults: Malinois is not tested with them changed. For the strongest protection, leave accessibility settings other than Guided Access at their defaults while Malinois is armed: Guided Access does not switch them all off. Voice Control's "Close application" command can close Malinois even under Guided Access, and AssistiveTouch can lock the phone. Many people rely on these features; if you do, bear in mind that while Malinois is armed, they work for anyone who picks up the phone, too. Optional hardening: Screen Time → Content & Privacy Restrictions → Deleting Apps → Don't Allow, behind a Screen Time passcode, since deleting the app is the one thing that destroys the on-device log.

## AI Disclosure

**I am a data engineer who wanted an app that didn't exist, but I am not an iOS developer and don't read Swift.** Malinois was developed in its entirety using AI tools; primarily Fable 5, with Opus 5.5 currently used. Rounds of adversarial reviews are performed with multiple passes from different models (currently GPT-6.3 Astra, Mythos 5.2, Gemini 4 Neon and DeepSeek V4.1 Flash) and I decide, from their findings, when a release is ready (they do not always agree: [reviews](reviews/README.md) has what was done about each finding of the full reviews). The proposals come from AI too, and I accept, change or refuse them. I test on an iPhone 17 Pro, an iPhone Air and an Apple Watch Ultra 3. The majority of the documentation is also AI-generated. As with most docs these days, I find it frustrating to read at times, but I also feel it would be deceptive on my part to try and conceal it by rewriting, so I've reviewed it for obvious errors and largely left it as-is.

This is ultimately a personal project, but it's a project I think others might find a use for, and it would not have happened without AI. As such, please poke holes in the code, the assumptions and decisions I made, threat model thinking, anything and everything: I'm relying on it too.

**What you can check rather than take on trust.** Most rules in SECURITY.md are pinned by a unit test; [Where to look](#where-to-look) names the files, and the tests behind each invariant. Every release goes through adversarial reviews by other AI models, some of them from this public repository alone. No person from outside has reviewed Malinois's code or its security yet, but I would enthusiastically welcome that. If you find something, [SECURITY.md](SECURITY.md#report-a-security-issue) says how to reach me. Each finding and what was done about it is tracked in a numbered ledger before the fix ships. Builds are tested on two iPhones and an Apple Watch. The full test run for each release is in its [GitHub Release notes](https://github.com/john-comptonemail-com/malinois/releases). From 1.12, what was done about each finding of the full reviews is in [reviews](reviews/README.md), with the reports; from 1.17 a release's reports follow once the fixes planned from them are out.

## How this is engineered

- About 56,000 lines of Swift across the app, its watch app, two extensions and the Mac verifier, and no third-party code: what you see is everything that runs.
- 5,077 unit tests in 349 files, 141,228 lines of tests. Most rules in SECURITY.md are pinned by one.
- The decisions that matter are pure functions, 352 of them, most tested on their own.
- 119 design decisions are written up as records in `docs/adr`, which the code cites ("ADR 0039").
- Fixes cite a numbered findings ledger by item number, which stays private.

## What it costs

Malinois is free. There is nothing to buy in it. Besides detection, on-device capture and the local log it comes with cloud backup/restore (each event's record reaches iCloud first, then its photo or clip, so a phone destroyed seconds later can still leave its record behind), cross-device alerts, Vision/Audio tripwires, more capture options, and helping me further enrich Anthropic investors. I believe the defaults are sufficient for the vast majority of use cases.

Turn on iCloud's Advanced Data Protection if you want your iCloud copies readable only on your own devices.

## What's new in 1.17

- Settings opens on a new first page: what is on, and a warning when something you turned on can't work.
- The arming screen warns you in more cases, such as Device motion being off, or VoiceOver or, under Guided Access, AssistiveTouch being on.
- The Event Log marks tripwire events you haven't seen yet as New, and says more often when a tripwire stopped working.
- When the network is lost, the Event Log now normally says so. The siren for it (Alarm on suspected attack) stops after two minutes, and is off on new installs; an update keeps your setting.
- After a disarm, Home says when the first event was recorded, or that monitoring was interrupted.
- Home shows a warning when another armed device hasn't been heard from for 15 minutes.
- Everything in Malinois is free for everybody, and the app no longer offers a purchase. Malinois Pro goes off sale no sooner than 31 days after this version's release. If you bought it, you lose nothing.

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

- **[SECURITY.md](SECURITY.md)** — a full threat model and technical reference, about 2,600
  lines: every defense mechanism, the attacks the app explicitly does *not* defend against, and how to
  report a vulnerability. If you read one file, read this one: its first part, from
  [Start here](SECURITY.md#start-here), is a practical guide of about 700 lines, and the technical reference after it is for reviewers.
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

It prints each key Apple certified, the signatures, the counters, the export, the record's revisions and its attachments, then PASS or the problems it found. Apple's App Attestation root certificate is built in; to check against your own copy from https://www.apple.com/certificateauthority/, add `--root Apple_App_Attestation_Root_CA.pem`. Never use `--root` with a file that came with a bundle or from its sender: the verifier then checks against that file instead of Apple's root, and reports NOT CHECKED AGAINST APPLE in place of PASS, with exit status 3. Run it as an ordinary program: the certificate check uses macOS's trust service. What a check shows, and what it cannot, is in SECURITY.md ("Evidence someone else can check").

A ZIP from Malinois 1.11 or later can also include the phone's signed statement naming signatures it made and did not keep (it stopped before saving them), which the verifier reports as information, not as a problem; such a ZIP needs the verifier from 1.11 or later, since 1.10's says it is "in another format".

If Malinois on that iPhone ever had to set aside an event log it couldn't read, every ZIP the iPhone shares afterwards ends its check with problems that name that log's records, since the iPhone signed that they left the log.

## License

GPL-3.0-or-later — see [LICENSE](LICENSE), with an App Store additional
permission and a name/artwork reservation in
[LICENSE-EXCEPTION.md](LICENSE-EXCEPTION.md).
