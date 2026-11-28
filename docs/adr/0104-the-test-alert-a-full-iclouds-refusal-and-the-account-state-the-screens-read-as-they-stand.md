# ADR 0104: The test alert, a full iCloud's refusal and the account state the screens read, as they stand

- **Superseded** by ADR 0105 (2026-11-21), which states the test alert, a full iCloud's refusal and the account state
  the screens read as they stand after round m10, with their rare compound limits in BACKLOG item 252: round m10's
  change would have been this record's third amendment (the owner's rule of 2026-11-01). This record keeps its decision
  as of round m9; the history is in BACKLOG item 252.
- **Status:** accepted: the owner's rulings of 2026-11-20 on the test alert (ADR 0102's) and of 2026-11-21 on the looks
  at rounds m3 to m6 (BACKLOG item 252: "a, wording approved" on the first two, "a" on the others), as they stand after
  round m7. It replaces ADR 0103, whose two amendments and the change round m7 would have made a third (the owner's rule
  of 2026-11-01); ADR 0103 keeps its decision as of round m6. How an iCloud refusal goes, which ADR 0101's decision 4
  began, is stated here too, and how the screens follow the account state. Each defect, the review that found it and
  the ruling: BACKLOG item 252 and `docs/verification/1.14-development.md`.
- **Date:** 2026-11-21
- **Amended:** 2026-11-21, round m8 (the owner: "a" on the look at round m7; BACKLOG item 252): decision 5's account
  state (a lookup that names an account sets it too; an answer stays set aside once an account was named after a discard
  made since its check began, though a later lookup's "no account" cleared the name) and the verified account's warning
  (kept while the app cannot read which account it is verified for); the Consequences' sentence on another account;
  three stated limits reworded (a failed lookup's notice, another account, a status error after a "no account" set
  aside). Again by round m9 (the owner: "a" on the look at round m8): the rule's two cases that apply an answer (a
  repeat naming, and a first naming from no name, the second a stated limit); the warning on an installation with no
  verification file; the lifetimes of a status error and of the full-iCloud line; the line under the test's button after
  a relaunch.
- **Summary:** A test goes each part where a real alert's would go and enters no event log; a full iCloud's refusal is
  the verified account's, and only a save that began after it clears it; the screens follow iOS's newest answer on the
  account.

## Context

Nothing let the owner confirm that an alert from this iPhone reaches their other devices, and how each one shows it
(item 252: the owner's proposal, from Mythos's advice). The alerts are the account's query subscriptions, one per record
type, each with one fixed sentence (`CloudExfiltrator.makeSubscription`). Apple pushes them to every device on the
account that has Malinois, whatever its version, and never to the device that wrote the record (Apple's QA1917; ADR
0043); since 1.8 (74) that device's paired watch gets iCloud's copy too, beside the relay's, and keeps one entry for the
two (ADR 0052). The iPhone's alert extension makes only the tamper alert Time Sensitive and counts only it for the burst
(ADRs 0045 and 0061); anything else is shown as sent, by every version back to 1.5 (55). A test written as a tamper
record would put a false incident in every device's event log, and an earlier version would show "Tamper detected". In
1.6 (66) a field added to the alert records stopped every alert push (ADR 0046). This iPhone cannot read another
device's notification settings (item 253's N3), and nothing checked for room in iCloud before the owner left (item
255's M4).

The looks at rounds m2 and m3 found most of their defects in one part: the full-iCloud refusal a test meets, saved
across a launch so the arm check still names it. A refusal is iCloud's answer for one account, but the saved one
followed whatever account came next, a failed account lookup deleted it, and a save that returned late cleared a
newer one. The looks at rounds m4 to m6 found the rest in how the screens follow the account: its state was read only
when Home or Settings appeared, a failed lookup counted as iCloud's refusal, and iOS's answer on the account could be
overwritten by an older one, or dropped because a lookup had given the same answer first.

## Decision

1. **The button, "Send a test alert"**, in Settings under Cross-device alerts, with its caption, behind the PIN as all of
   Settings is; and at the foot of the first arming screen's list (ADR 0101), which the PIN does not guard. Hidden on
   the free tier; never sent while armed, nor while the alerts switch's change is under way (the button is greyed then,
   wherever it is shown).
2. **A record type and a subscription of its own.** `TamperEventTestV2`: a record with no field, named `test-v2-` and the
   test's ID. `malinois-test-v2-sub`: every such record, the sentence "Test alert: Malinois alerts reach this device.",
   and a real alert's title, sound, wake and extension. The subscription is saved only by a test, after the alert setup
   (the tamper and disarm subscriptions, as an arm makes them), never by the setup itself, so its failure never reads as
   the setup's; the switch's off removes it with the others, in the same operation, without counting it. The owner
   deploys the record type to CloudKit's Production schema before the release (`store/CLOUDKIT_SCHEMA_1_1.md`, Part 7);
   a deployed type cannot be removed.
3. **As a real alert.** Both alert extensions, the iPhone's and the watch's, show a test Time Sensitive and never count
   it in the burst nor word it as one. It wakes the other devices' apps as a real alert does, so the watch clears
   iCloud's copy beside the relay's and keeps one entry. A tapped test opens Malinois as it was, not the Event Log (a
   version before 1.14 opens the Event Log, behind its PIN). It enters no event log, on any device: no app reads its
   record type. The iPhone that sends it saves its last test's time, its last test record's name and the names of up to
   20 earlier ones not yet removed, and whether a test last found iCloud full; the watch saves the test's ID among the
   alerts it showed, to pair its two copies.
4. **Each part where a real alert's would go** (the owner's (2)). The watch's part, through the relay, whenever a real
   alert would reach the watch: Pro, the switch on, a paired watch running Malinois; sent after iCloud's answer, by the
   link as it is then. iCloud's part when Pro, the switch on, backup on, iCloud available, the installation verified (or
   new events bound to the verified account, as the arm check has it) and a network; otherwise it is not tried, and the
   arm check's own line says why (offline beside a full iCloud, the full-iCloud line, as the list has it). A test clears
   the last test's line as it begins; once it has gone, the line says what went (both, iCloud's only, the watch's only,
   or neither), then why the rest did not, and "Sent at" names the time it went, not the tap's; when iCloud did not
   answer, it claims nothing of iCloud's part, which may have gone: "iCloud didn't answer. Try again in a minute.",
   after "Sent to this iPhone's paired Apple Watch." when the watch's part went (the owner's words, 2026-11-21). The
   watch shows the test's sentence with no time, never holds a test as owed, never sums one up, and drops one that is
   ten minutes stale.
5. **A full iCloud's refusal.**
   - *Noted* when an evidence upload is refused for a full iCloud (named plainly on Home and in the arm check's list,
     ADR 0101) and when a test is; a test's is saved across a launch, since nothing else would find it again (an
     upload's is found again by the pending sweep).
   - *Cleared* only by a save that went through and began after the newest refusal: an evidence upload that went through
     in full, its record, photos or clips and any thumbnail owed, which clears any refusal, or a test or any status
     entry, an arm, a disarm or a PIN change among them, which clear a full iCloud's. A save that began before a newer
     refusal and returns after it, such as a disarm record whose disarm signal follows it, leaves that refusal, as an
     upload's refusal that began before a newer one changes nothing. The test's line that names a full iCloud goes with
     it.
   - *Forgotten*, the saved one, when an evidence upload is refused for another reason, the newest refusal then; an
     upload whose account lookup failed tried no save, so it changes no full iCloud's refusal. Nor is it counted among
     the refusals, so it keeps no later answer from being named and no save from clearing one.
   - *The verified account's.* Only the account this installation is verified for can upload or send a test, so every
     refusal is that account's. When iCloud names an account other than the one the app reads as verified, the first
     lookup after a launch included, the full-iCloud line and the saved refusal go. An installation with no verification
     file, a new one or one restored from a device backup (which leaves that file out but brings the saved refusal
     back), is verified for none, so its first lookup that names any account, the same one included, makes them go.
     While the file cannot be read (before the first unlock after a restart, or damaged), they stay, and a lookup then
     changes nothing (GPT-6-m7.8, m8.6). A lookup that fails, iOS's notice that the account changed (until iCloud names
     one), and an arm or disarm record that iCloud refuses change nothing. While iCloud says there is no account, Home
     and the arm check name no full iCloud; the saved refusal stays for the account's return. The test's line names none
     then either.
   - *The account state* that Home, the arm check and the test's line read is iOS's answer, read again at iOS's notice
     that the account changed and when the app comes forward, as well as when Home or Settings appears; an account
     lookup that names an account also sets it to available, unless the account was invalidated while that lookup waited
     (GPT-6-m7.1). Only the newest reading's answer is applied, and iOS's notice counts as newer than every reading
     begun before it. Even the newest is set aside when the account was invalidated after it began (ADR 0076, section 2)
     and a lookup has named an account after that, as older than that account (ADR 0039), though a later lookup's "no
     account" has cleared the name (GPT-6-m7.7); with none named after an invalidation, as when the lookup's own "no
     account" came first, or when the only naming was a repeat of the account held or the first naming from no name, it
     is applied (m8.1, m8.4).
6. **Bounds.** One test a minute per device, by the clock no setting moves within a run and by the wall clock across
   launches. A test asks the alerts switch after each wait, as an automatic setup does, and a countdown ends it for
   good, even one cancelled since, and its sending at once; an answer that comes after changes nothing of a newer
   test's: an ended test's record that iCloud took is listed for removal, and the last record's name stays the newer
   test's. With no newer test, an ended test's record is the last one, as the record of a test that went through is. The
   alert setup's answer is noted as soon as the setup has answered, before the test's own subscription and record,
   unless a setup begun later has answered (ADR 0100). One test record per device: once its send has ended, a test whose
   iCloud part ran removes this iPhone's earlier ones by their names, and its own when iCloud did not answer its save,
   which may have landed, with its own lease, one at a time under iOS's background time, never a record whose name is
   not a test record's; the backup switch and the list are read again before each, so backup turned off stops the next,
   and a record a later test listed meanwhile is removed by the removal under way; the first removal that fails stops
   the rest, which wait for the next test. The record is written on a path of its own, as a heartbeat's is, under iOS's
   background time, and its save notes nothing for the evidence sweep; the account lookup it shares with uploads notes a
   timeout as every caller's does, and the line then says iCloud didn't answer, or, for a server's wait, that iCloud
   refused the test. An account status that ended in an error greys nothing: the test's own lookup decides.

## Consequences

- **The ordinary case:** the owner taps the button, and within seconds the iPad and the watch show the test; a device
  that shows nothing has its notification settings looked at before the owner relies on it. **A theft of the disarmed,
  unlocked iPhone:** Settings needs the PIN, and the arming screen's button sends at most one test a minute, which tells
  the owner that someone has the phone; nothing is recorded and no evidence leaves it. **Someone who has the PIN** can
  send tests too, once a minute, and gains nothing the PIN does not already give, such as turning the alerts off.
- **A full iCloud, named for the right account:** the arm check names it after a relaunch on the same account (not after
  a restore from a device backup, whose first lookup forgets it: m8.6), and not on another once a lookup has named that
  one while the app can read which account it is verified for (GPT-6-m6.4, m7.8, below); signed out, it is named
  nowhere, and signed back in to the same account the saved one is named again at once; once a lookup has named another
  account while the app could read which account it is verified for, a full iCloud that only a test met is named again
  only at the next test or upload that meets it; a name seen while that file could not be read leaves the warning, named
  again at once on signing back in to the first account.
- **Limits, stated in README.md and SECURITY.md:** the device that sends never shows its own test; a device with a
  version before 1.14 shows it at the ordinary level; the switch turned off from such a device leaves the test
  subscription, so a test from 1.14 still arrives; like an arm, a test restores the alerts another device turned off
  while this device's switch is on; Apple sees that a test was sent and when, as it does for a disarm; a test that
  arrives shows that the path works then, and Apple does not promise that every push is delivered; a reinstall, or a
  change to another iCloud account, leaves the last test record in the account it was written to (GPT-6-m4.6).
- **Rare compound limits** (under the owner's rule of 2026-11-19; here and in BACKLOG item 252): a clock set back
  between launches allows another test within the minute (gpt-6.2-astra-m.25); Apple keeps only the latest notification
  for an app while a device is offline, so a test sent then can take the place of a real alert not yet delivered (m.22,
  not observed); a paired watch running a version before 1.14 drops a test sent to it alone (m.16); a test counts among
  the 500 alerts the watch remembers showing, so it can push the oldest out (m.12); past 20 earlier test records not yet
  removed, the oldest name is dropped and its record stays in iCloud (GPT-6-m3.16); the alerts switch changed while a
  test is under way can leave the test saying the alerts are off when the change then fails (m3.11); a test that a
  countdown ended can still answer the alert setup as failed after the arm's own setup went through, so the countdown's
  list says the alerts aren't set up until the next check sets them up again (m4.11); a test's full-iCloud refusal that
  returns after a later save went through names a full iCloud until the next save goes through (found in checking
  m4.10); so does an evidence upload's, applied once its photos' step has ended (GPT-6-m5.11); a status check that ends
  in an error after iCloud said there is no account, or while an older check's "no account" was set aside for it, names
  the full iCloud again: the error until a later check answers or a lookup names an account, and the full iCloud until a
  check says there is no account or the refusal itself goes (m5.5's part; the second found in checking GPT-6-m7.3;
  m8.5); turning backup off between an upload's attempts reads as a refusal for another reason, which forgets a test's
  saved full-iCloud refusal (found in checking m5.3); Home's notice for an upload whose own account lookup failed is
  cleared by an evidence upload that then goes through, even one begun earlier, while that upload is still on the phone,
  red in the Event Log until the next sweep tries it again (GPT-6-m6.2; 1.13's rule for every refusal), and by a test or
  a status entry that goes through only when a full iCloud's refusal stands and none was noted since it began (m7.5);
  signed in to another account, iOS's answer reads available before any lookup names the new account, so the first
  account's saved full iCloud is named again on Home and in the arm check, and under the test's button when this run's
  last test line named it or, offline, when no watch can take the test, until a lookup names it while the app can read
  which account it is verified for, usually within seconds on Pro; while that file is damaged, it stays (m6.4, m7.8,
  m8.7); a status check begun before the first lookup after a launch names an account is applied though a later lookup's
  "no account" has cleared that name, where the rule before round m7 set it aside: its answer is about the account iOS
  had when it began, most likely the one named (GPT-6-m8.4).
- **Device checks on 1.14's TestFlight:** the iPad shows the test, under a Focus too; the paired watch keeps one entry
  for it; tamper and disarm alerts still arrive once the test subscription exists (ADR 0046); a full iCloud, on a test
  account, is named, and goes once a save goes through; the switch's off removes the test subscription; the first test
  after its subscription is made arrives (a new subscription can take a moment to be active: gpt-6.2-astra-m.7).
- **Not chosen:** the tamper type (a false incident in every log, and "Tamper detected" on earlier versions); the button
  in Settings only, or on the arming screen only; the test at the ordinary level; a test that wakes nothing (the watch
  would keep a quiet second entry); nothing sent when iCloud cannot take the test (real alerts still reach the watch);
  the test's subscription in the alert setup (its failure would fail the switch's on and show "not set up yet"); a
  test's refusal not saved across a launch (the simpler rule, put to the owner at the looks of 2026-11-21 and not
  chosen: after a relaunch a full iCloud that only a test met would be off the arm check); the account's name saved
  beside the refusal (it would then be in the iPhone's settings, which a device backup carries; the verified account is
  the only one a refusal can come from); a lookup's "no account" written into the account state the screens read (the
  lookup gives that answer for any error it cannot classify too, so the screens would say there is no account for an
  unknown error).
