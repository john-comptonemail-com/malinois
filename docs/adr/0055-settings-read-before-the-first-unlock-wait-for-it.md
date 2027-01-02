# ADR 0055: Settings that cannot be read yet are not the owner's choices

- **Status:** accepted (the developer's ruling on BACKLOG 152, 2026-10-22: 1.8.1 takes the audit's recommended fixes;
  lead 3 with lead 17 and hardening note (a)). In 1.8.1 (78), BACKLOG 145 step 12. Decision 4 extended in 1.13 to a
  retention value that alone cannot be read (BACKLOG item 224's point 3; the developer, 2026-11-12).
  Since 1.14 the canary is read through the event log's look, which follows no link (a folder or a link in its place
  is a canary that cannot be read), and the wait is the event log's (ADR 0090); the decisions are unchanged.
- **Corrected 2026-11-17** (1.14's round e, BACKLOG item 252's gpt6.2-astra-3; Claude, told to the developer): the path
  inventory's "Not covered" paragraph expected no record while the settings wait, since the launch recovery waits for
  the unlock; it waits on its own signal, and could write its record a turn before the settings' own wait ended. The
  recovery now reads the settings first, and the paragraph says so.
- **Superseded in part by ADR 0092** (1.14's round d4): decision 3's sweep at the settings' resolution, asked with
  backup on only; it is asked now whenever something waits that the switch's answer allows, the "backup turned off"
  entry with backup off among it, by the condition the end of the event log's wait asks with.
- **Amended by ADR 0094, since superseded with it by ADR 0097 (the next note)** (1.14's round f, gpt6.2-astra's look at round e, e.1 and e.2; the developer, 2026-11-17):
  decision 2's "uploads wait without marking anything" and the "Not covered" paragraph.
  Records are written while the settings wait, by more writers and in more orders than round e's correction above
  allowed for; each is now marked as waiting for the switch, sends nothing, and is decided when the settings are read.
  Nothing is marked to stay on the phone, held or sent on the strength of a default, as before; the consequences' "nothing is marked" now has this one exception, the store's mark that a record waits for the switch.
- **Amended by ADR 0097** (1.14's round h; the developer, 2026-11-18), in ADR
  0094's place: a record the store takes while the settings wait is marked to stay on the phone and registered to no
  account, as one taken with backup off is, because nothing says backup is on; what was recorded before that launch
  is as it was, and still waits. Decision 2's last sentence and the "Not covered" paragraph's end say so.
- **Corrected** (round i, 2026-11-18; BACKLOG item 252, the documents sweep): two sentences name ADR 0097's decision
  7.
- **Corrected** (round j2, 2026-11-19; BACKLOG item 252, round j's documents sweep): those sentences name ADR 0098,
  which superseded ADR 0097's decision 7.
- **Corrected 2026-12-22** (1.17, BACKLOG 290; the test audit of 1.17's code so far): decision 1's reading at a launch. It
  read the store first and the canary after, so an unlock that fell between the two gave an empty store and a readable canary,
  and the owner's settings were taken for a new install's, which could then be saved over them. The canary is now read first,
  as decision 3's reading at the unlock always did: an unlock after it leaves the settings waiting for the next signal.
  This does not cover every such launch.
- **Decision 1 extended by ADR 0141** (1.18, BACKLOG 290): the canary says also whether settings were stored here. Where it does and the store is empty, that is
  no fresh install: Malinois waits as before the unlock, and asks again on the screen.
- **Date:** 2026-10-22

## Context

A silent CloudKit push, or iOS's prewarming after a restart, can start Malinois before the phone's first unlock.
The event log has handled that since 1.3.3: a sealed file is told from a damaged one and the load waits for the
unlock (ADR 0016). The settings did not. They live in the preferences store, which reads as empty before the first
unlock, and `AppSettings.load` took an empty read for a fresh install and returned the defaults: iCloud backup on,
media retention Auto-delete after 12 months, the Sound and Vision tripwires off, Alert. The whole process then ran
on those. An upload could go out although the owner keeps backup off; the retention pass could run on 12 months
with Keep forever chosen; the launch seeds (the disarm tip, the first-arm screen's parts) and the protection-settings
baseline (item 91) were written from the defaults, so the tip could show again and the next arm could record
changes nobody made; and a Settings screen closed later in the same run saved the defaults over the owner's
choices. Nothing on Home said so. Whether iOS runs the app's initializer before the first unlock could not be
confirmed from the source (the audit's deciding fact); the guard is cheap either way.

A second, related gap: a settings store that does not decode is reset to the defaults, keeping the iCloud switches
where they can be read (ADR 0049) but taking retention back to 12 months and saving it at once, so a reset could
start deleting the owner's iCloud media.

## Decision

1. **A canary tells a sealed store from a fresh install.** A file in Application Support, written with first-unlock
   protection after every launch that read the settings. At launch, a canary that exists but cannot be read means
   the keys are not available yet: the store's empty answer is not a fresh install. A missing canary (a fresh
   install, or an install from before 1.8.1 at its first launch) or a readable one leaves the store's answer as it
   is. The rule is pure: `AppSettings.storeReading(canary:stored:)`.
2. **Sealed, the settings start unresolved.** `AppSettings.load` returns the defaults flagged `awaitingUnlock`, the
   one object the app shares. While the flag is set: no save (`save` returns at once, the autosave included); the
   retention pass does not run; the launch seeds and the protection baseline wait (`whenResolved`); Home's Settings
   switch for backup cannot be moved; and uploads wait: `backupAllows` refuses every record and no heartbeat goes out
   (`cloudBackupKnownOn`). A record the store takes then (a record written again under its first ID goes only where
   its first writing went: ADR 0098) is marked to stay on the phone and registered to no account, as one
   taken with backup off is: the store and the enrollment ask whether backup is known to be on (since 1.14, ADR 0097,
   in ADR 0094's place; until then the store marked nothing and the enrollment registered such a record as the account
   stood, while the switch could not be read).
3. **The unlock loads the stored settings into the same object.** At the unlock notice or the app becoming active,
   whichever comes first (the log's two signals, ADR 0016), the canary is read again. Readable: the stored settings
   load (or a damaged store resets, as at launch) into the shared object, the flag clears, the canary is written
   again, the deferred work runs in order (the seeds, the baseline, the device name), and, with backup on, a
   pending sweep carries up what waited (since 1.14's round d4, ADR 0092: whenever something waits that the switch's
   answer allows). Still unreadable: the wait goes on, unless UIKit says the phone is
   unlocked, in which case the canary is broken, not sealed, and is replaced (the log's rule, mirrored).
4. **A damaged store falls back to Keep forever.** The reset keeps the iCloud switches where they can be read (ADR
   0049) and sets retention to Keep forever, not 12 months: nothing in iCloud is deleted on the strength of a
   setting the owner never chose. Home's reset notice is unchanged. Since 1.13 a retention value that alone cannot be
   read (a later build's choice, read by this one) falls back to Keep forever too, the other settings as saved; a store
   from before the setting existed keeps its default of 12 months (`AppSettings.init(from:)`).
   Since 1.15 (ADR 0114, BACKLOG item 265's group 5): a new install's own default is Keep forever, and an install with
   no settings stored and a readable protection baseline takes the baseline's period.

## Path inventory

Every reader of the settings at launch, and what it does while they are unresolved:

- `MalinoisApp.makeServices`: the two launch seeds (`OnboardingState.seedHasDisarmedOnce`,
  `seedFirstArmBriefing`) run through `whenResolved`: at once on an unlocked launch, at the unlock otherwise. Until
  then the flags read as a new install's, which errs towards showing the tip and the screen.
- `MonitoringEngine.init`: the protection baseline and the device name run through `whenResolved` the same way
  (`MonitoringEngine+SettingsGuard.swift`); `recordProtectionChanges` (Settings closing, every arm) returns without
  comparing or adopting while unresolved.
- The retention pass (`enforceCloudRetentionIfDue`, the foreground pass): not run while unresolved; the next
  foreground runs it on the owner's policy.
- What leaves the phone: `backupAllows` (every upload and retry, the uploader's `backupPermits`), the store's
  `keepsNewEventsLocal`, the enrollment's `holdsNewEventsLocal`, the uploader's `backupOn` (heartbeats). All read the
  switch as known: unresolved, nothing uploads and nothing is sent, and a record made then is marked to stay and
  registered to no account (since 1.14, ADR 0097; before, nothing was marked). An upload refused this way leaves a
  record from before that launch pending for the sweep, which reads `backupAllows` afresh; the sweep at resolution
  carries it. A record made during the wait stays on the phone (a record written again under its first ID goes only
  where its first writing went: ADR 0098).
- Writers: `save` (the Settings screen's Done, its dismissal, the autosave, `setCloudBackup`) returns at once while
  unresolved; `setCloudBackup` refuses, so no "backup turned off" entry is written against the defaults.
- Screens: Home, the arming screens and Settings read the shared object and re-render when it resolves; while
  unresolved they show the defaults, as before. The PIN gate's own sealed handling (RootView: "PIN storage
  unavailable", the Keychain's items are readable only while unlocked) keeps Settings and the ARM tap out of reach
  before the unlock, so no edit can be made against the defaults in practice; the guards above hold regardless.
- Older versions: no new stored field in the settings. The canary is a file older builds never read; a 1.8 build
  installed over 1.8.1 ignores it and behaves as before. A reset's Keep forever is an ordinary stored value.
- Not covered until 1.14, covered since by ADR 0097 (first by ADR 0094): an event recorded during the window was neither marked kept-local
  nor held to no account by the switch, and none was expected. Records are written then: by the launch's recovery when
  the app comes on screen before the phone's keys arrive (its own read of the settings first, round e's, helps only when
  they can be read), by the writers at the end of the event log's reading, and by any writer at a launch whose canary is
  damaged on disk. With backup saved off such a record went up once backup was turned on. Each now stays on
  the phone from its writing (ADR 0097; rounds f and g marked it and decided it when the settings were read, ADR
  0094). A canary that cannot be written (storage full) is logged, and a launch before the
  unlock reads as a fresh install until the next launch writes it, as before 1.8.1.

## Consequences

- A launch before the first unlock changes nothing the owner chose and sends nothing on the strength of a default.
  The owner's settings are in force from the unlock, not from the next launch.
- One launch stays as before: an install's first launch of 1.8.1, if it happens before the first unlock, has no
  canary yet and reads as fresh. The canary exists from the first unlocked launch on.
- The simulator cannot seal a file by Data Protection, so the tests plant a canary the process cannot read by its
  permissions, the one way the simulator gives "exists but cannot be read"; the rule and the wait are tested through
  the real load and the real notices. A real pre-first-unlock launch is the developer's check on a spare device, if one
  is available (BACKLOG 152's device run).
- A damaged settings store no longer starts deleting iCloud media; the owner sees the reset notice and chooses the
  policy again. ADR 0049's decision on the iCloud switches stands.
- Not chosen: trusting `isProtectedDataAvailable` at launch (it reads false on an unlocked phone inside the app's
  initializer, ADR 0016); reading the preferences file's protection directly (an implementation detail of the
  system); refusing to run at all before the unlock (the push handler's fetch and the log's own deferral are
  wanted).

## Amendment (2026-10-25, 1.8.2): the recovery re-arm and the watch relay wait as well

The settings resolve on the unlock notice or the app becoming active, and the launch recovery runs from the same two
notices on its own, so nothing ordered the two: the app becoming active first started the recovery re-arm's countdown
on the default length and let the watch relay send the interruption's alert on the default alerts switch (Codex's
codex-4 on the full review of 1.8.2, BACKLOG item 165's A3). Now the recovery re-arm defers until the settings resolve
(`settings.whenResolved`, the flag staying owed), and the relay holds what is new until they have, as it holds it for
the first Pro check. Tests: `Item152SettingsGuardTests.testRecoveryAndTheWatchRelayWaitForTheStoredSettings`.
