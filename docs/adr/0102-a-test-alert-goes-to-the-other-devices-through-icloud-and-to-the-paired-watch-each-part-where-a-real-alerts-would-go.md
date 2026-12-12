# ADR 0102: A test alert goes to the other devices through iCloud and to the paired watch, each part where a real alert's would go

- **Superseded** by ADR 0103 (2026-11-21), which states the test alert and a full iCloud's refusal as they stand after
  round m4: round m4's change would have been this record's third amendment (the owner's rule of 2026-11-01). This
  record keeps its decision as of round m3; the history is in BACKLOG item 252.
- **Status:** accepted (the owner, 2026-11-20: "a, a, a, wording approved", then, after the second path inventory, "a,
  a, wording approved"; the test alert as ruled on 2026-11-17, "go, and a for the arm check and test alert": both ways,
  through iCloud with a record type and subscription of its own, the owner deploying the schema, and to the paired watch
  through the direct relay; BACKLOG item 248's first everyday item, round m of the plan in ADR 0100's rounds)
- **Date:** 2026-11-20
- **Amended:** 2026-11-20, round m2 (the owner: "a, wording approved" on BACKLOG item 252's look by gpt-6.2-astra):
  decisions 3 to 6, the device checks and the rare compound limits. Again by round m3 (the owner: "a, wording approved"
  on the look at round m2): decisions 3, 5 and 6.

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

## Decision

1. **The button, "Send a test alert"**, in Settings under Cross-device alerts, with its caption, behind the PIN as all of
   Settings is; and at the foot of the first arming screen's list (ADR 0101), which the PIN does not guard. Hidden on the
   free tier; never sent while armed.
2. **A record type and a subscription of its own.** `TamperEventTestV2`: a record with no field, named `test-v2-` and the
   test's ID. `malinois-test-v2-sub`: every such record, the sentence "Test alert: Malinois alerts reach this device.",
   and a real alert's title, sound, wake and extension. The subscription is saved only by a test, after the alert setup
   (the tamper and disarm subscriptions, as an arm makes them), never by the setup itself, so its failure never reads as
   the setup's; the switch's off removes it with the others, in the same operation, without counting it. The owner
   deploys the record type to CloudKit's Production schema before the release (`store/CLOUDKIT_SCHEMA_1_1.md`, Part 7);
   a deployed type cannot be removed.
   Since 1.15 (ADR 0113, BACKLOG item 265's group 4): a test saves its own subscription again when it is missing, gives
   the extension no turn, fires on other records or on none, alerts with a test sentence this build knows to be retired,
   or has no words at all; a later build's test sentence is left alone.
3. **As a real alert.** Both alert extensions, the iPhone's and the watch's, show a test Time Sensitive and never count
   it in the burst nor word it as one. It wakes the other devices' apps as a real alert does, so the watch clears
   iCloud's copy beside the relay's and keeps one entry. A tapped test opens Malinois as it was, not the Event Log (a
   version before 1.14 opens the Event Log, behind its PIN). It enters no event log, on any device: no app reads its
   record type; the iPhone that sends it keeps its last test's time, the names of its test records not yet removed (at
   most 20) and whether a test last found iCloud full, and the watch the test's ID among the alerts it showed, to pair
   its two copies.
4. **Each part where a real alert's would go** (the owner's (2)). The watch's part, through the relay, whenever a real
   alert would reach the watch: Pro, the switch on, a paired watch running Malinois; sent after iCloud's answer, by the
   link as it is then. iCloud's part when Pro, the switch on, backup on, iCloud available, the installation verified (or
   new events bound to the verified account, as the arm check has it) and a network; otherwise it is not tried, and the
   arm check's own line says why. The line under the button says what went (both, the watch only, or neither), then why
   the rest did not. The watch shows the test's sentence with no time, never holds a test as owed, never sums one up,
   and drops one that is ten minutes stale.
5. **A full iCloud.** A test refused for a full iCloud sets the arm check's and Home's full-iCloud line, as an upload's
   refusal does (ADR 0101); a test that goes through clears a full iCloud's refusal, and no other. A test's refusal
   outlasts a launch until an upload or a test goes through, since nothing else would find it again. An arm or disarm
   record that goes through clears it too; an upload refused for another reason, or another iCloud account, forgets the
   kept one.
6. **Bounds.** One test a minute per device, by the clock no setting moves within a run and by the wall clock across
   launches. A test asks the alerts switch after each wait, as an automatic setup does, and a countdown ends it for
   good, even one cancelled since. One test record per device: once its send has ended, a test whose iCloud part ran
   removes this iPhone's earlier ones by their names, with its own lease and backup on, one at a time under iOS's
   background time, never a record whose name is not a test record's; the first removal that fails stops the rest, which
   wait for the next test. The record is written on a path of its own, as a heartbeat's is, under iOS's background time,
   and its save notes nothing for the evidence sweep; the account lookup it shares with uploads notes a timeout as every
   caller's does, and the line then says iCloud didn't answer, or, for a server's wait, that iCloud refused the test. An
   account status that ended in an error greys nothing: the test's own lookup decides.

## Consequences

- **The ordinary case:** the owner taps the button, and within seconds the iPad and the watch show the test; a device
  that shows nothing has its notification settings looked at before the owner relies on it. **A theft of the disarmed,
  unlocked iPhone:** Settings needs the PIN, and the arming screen's button sends at most one test a minute, which tells
  the owner that someone has the phone; nothing is recorded and no evidence leaves it. **Someone who has the PIN** can
  send tests too, once a minute, and gains nothing the PIN does not already give, such as turning the alerts off.
- **Limits, stated in README.md and SECURITY.md:** the device that sends never shows its own test; a device with a
  version before 1.14 shows it at the ordinary level; the switch turned off from such a device leaves the test
  subscription, so a test from 1.14 still arrives; like an arm, a test restores the alerts another device turned off
  while this device's switch is on; Apple sees that a test was sent and when, as it does for a disarm; a test that
  arrives shows that the path works then, and Apple does not promise that every push is delivered; a reinstall leaves
  its last test record behind.
- **Rare compound limits** (round m2, under the owner's rule of 2026-11-19; here and in BACKLOG item 252): a clock set
  back between launches allows another test within the minute (gpt-6.2-astra-m.25); Apple keeps only the latest
  notification for an app while a device is offline, so a test sent then can take the place of a real alert not yet
  delivered (m.22, not observed); a paired watch running a version before 1.14 drops a test sent to it alone (m.16); a
  test counts among the 500 alerts the watch remembers showing, so it can push the oldest out (m.12).
- **Device checks on 1.14's TestFlight:** the iPad shows the test, under a Focus too; the paired watch keeps one entry
  for it; tamper and disarm alerts still arrive once the test subscription exists (ADR 0046); a full iCloud, on a test
  account, is named; the switch's off removes the test subscription; the first test after its subscription is made
  arrives (a new subscription can take a moment to be active: gpt-6.2-astra-m.7).
- **Not chosen:** the tamper type (a false incident in every log, and "Tamper detected" on earlier versions); the button
  in Settings only, or on the arming screen only; the test at the ordinary level; a test that wakes nothing (the watch
  would keep a quiet second entry); nothing sent when iCloud cannot take the test (real alerts still reach the watch);
  the test's subscription in the alert setup (its failure would fail the switch's on and show "not set up yet").
