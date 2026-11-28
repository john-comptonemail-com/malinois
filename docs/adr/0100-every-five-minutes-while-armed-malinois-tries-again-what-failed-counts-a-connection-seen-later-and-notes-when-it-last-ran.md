# ADR 0100: Every five minutes while armed, Malinois tries again what failed, counts a connection seen later, and notes when it last ran

- **Status:** accepted (the owner, 2026-11-20: "a, a, wording approved"; proposed the same day for BACKLOG item 248's
  first everyday item, in the shape the owner ruled on 2026-11-18, "queue up a", and with item 255's ruling of
  2026-11-20 on the alert setup's retry). It changes the jamming response's rule in SECURITY.md's "Canary baseline",
  which no decision record stated before, and what a restart's or a kill's record carries (BACKLOG item 53's record).
- **Date:** 2026-11-20
- **Amended:** 2026-11-20, round m2 (BACKLOG item 252's look by gpt-6.2-astra): two stated limits. Again by round m3
  (the owner: "a, wording approved" on the look at round m2): decision 3's answers, the sentence on earlier builds'
  records, one stated limit.

## Context

Four things about an armed session are decided once and not looked at again while it runs:

- A failed upload is tried again only at a launch, a return to the foreground, a returning connection or the Event Log
  (item 242's A3; item 253's C1). Under Guided Access the app stays on screen, so an upload refused at 02:00 waits for
  the owner's return.
- The alert subscriptions are set up at the arm and when a connection returns. When that setup fails while the
  connection is up, nothing tries again (item 253's N2).
- The jamming response asks whether the phone had a network when calibration ended (`hadConnectivityAtArm`, set once). A
  phone armed at a moment with none has no signal-loss siren, no loud response to a trip while offline and no loud
  response to a failed upload for the whole armed session, though its connection may come back a minute later (item
  253's D2; item 255's M8).
- After a restart or a kill, the next launch's record says what ended monitoring, timed at that launch: a restart at
  02:00 found at 09:00 is recorded at 09:00 (item 253's A1; item 255's M6). The new boot time is read at that launch and
  saved nowhere.

The heartbeat's timer already fires every five minutes for the whole armed session, on every tier; only the beat itself
needs Pro, a connection and backup on.

## Decision

1. **One check, every five minutes while the sensors run, on every tier,** on the heartbeat's timer, from go-live to the
   disarm. It backs up the instant triggers (a returning connection, the app coming forward, a launch, the Event Log)
   and replaces none.
2. **A waiting upload is tried again.** With a connection, the check asks for a sweep when something waits for one and
   the backup rules allow it (`sweepIfSomethingWaits`), one sweep at a time, as the other triggers do. A refusal, a full
   iCloud among them, is asked again at the next check: at most one sweep every five minutes.
3. **The alert setup is tried again only when it failed** (the owner's ruling on item 255's M2). The arm's setup and a
   returning connection's setup each record whether every subscription was saved. While a setup is owed and the owner's
   switch is on, each check with a connection tries again. A setup that succeeded is not repeated, so a switch turned
   off on another device stays off until a device arms or regains its connection, as README.md says; the armed phone
   does not notice it (a stated limit). An answer is noted unless a setup begun later has answered (a test that never
   reached the setup gives none), and the arm's comes before its warm-up query.
4. **A connection seen at any time in the armed session counts.** The jamming response's question becomes "has this
   phone had a network since it was armed": yes at go-live as now, and from the first moment a connection is seen while
   armed, by a returning connection or by a check. A phone armed in a dead zone has no signal-loss response until it has
   seen a network, and from then on has the response a phone armed online has. Nothing else in the response changes: the
   30-second wait, the motion exception, and a brief jam that cannot use the alarm up.
5. **A stopped armed session's record says when monitoring last ran.** Each check saves the time on this phone, beside
   the armed marker, and the disarm clears both. The next launch's record of a restart or a kill takes as its start the
   latest of that time and the armed session's newest record, and as its end the phone's start-up time after a restart,
   or otherwise the time the record is written. Its sentence names both times. The record's format does not change:
   these are its own start and end, signed as now.

## Consequences

- The everyday case: an upload refused or failed while the owner is away goes up within five minutes of iCloud taking it
  again, not at the owner's return; a failed alert setup is set up within five minutes; a phone armed in a lift or a
  garage gets its signal-loss response once it sees a network; a restart's record sits in the log where monitoring
  stopped, to within five minutes, and says when the phone started again.
- The cost: one check every five minutes, a time saved on the phone at each, and at most one sweep every five minutes
  while something waits. On a full iCloud each check is refused again until room is made, and Home's notice stays.
- Records of a restart or a kill from earlier builds have a start and end within a second of each other and show
  the sentence they show today.
  A new one's start can be earlier than records the same launch writes, since it is placed where monitoring stopped.
  Both times come from the phone's clock, as every time Malinois records does; SECURITY.md's paragraph on a clock set
  back applies to them.
- A stated limit: another device's alerts switch, turned off while this phone is armed, is not noticed by it (decision
  3). Its own paired watch is still told.
- Tests (`Item248RoundKTests`, red first): the check runs on the timer, on the free tier too, and saves when monitoring
  last ran, cleared at the disarm; a waiting upload goes up at the next check with a connection, and none without one; a
  setup that failed at the arm, or found no account, is tried again, one that fails again is tried at the next check,
  the checks stop once it is done, and one that succeeded is not run again; a connection that returns while armed, or is
  first seen at a check, turns the signal-loss response on, and one never seen leaves it off; a restart's and a kill's
  record take the saved time and the start-up time or their writing, the armed session's newest record wins over an
  earlier check, a removal reported at the relaunch does not, and a marker with no saved time has today's times; the
  record is placed at its start, in a merge too, where an interruption written as it happened still goes first; its two
  sentences and an earlier record's; and the readers the path inventory found (below).
- Words (the owner's "wording approved", W1 to W6): README.md's sentence on the alarm on suspected attack; SECURITY.md's
  "Canary baseline", its sentence on a dead-zone arm, and its two sentences on when a restart's record appears; the
  restart's and the kill's record sentences.
- Found while building, by two path inventories of an interruption record's start (Claude's, and an Opus 5.5
  subagent's): the record is placed in the log by its time, by the merge too (the journal's recovery, the unlock's
  reload), as the signer's lines are; the paired watch is told of it as it is sent, since dated hours back the watch
  would sum it up as an alert heard while it was away, in place of iCloud's copy (ADR 0051); another device believes its
  end up to a day past its upload, not a day past its start; the log gives its whole sentence, the detail screen no
  Duration, and Share's sentence one full stop; a removal reported at a later launch, which names the armed session,
  does not count as the session's newest record.
- Stated limits (round k, under the owner's rule of 2026-11-19: rare compound states): a phone restored from a device
  backup made while armed writes, at its first launch, a restart's record dated at that backup's last check, possibly
  weeks back; after two restarts before the next launch, the record names the later start-up; a far-back record can
  leave another device's log as it arrives when that device's hundred copies of status entries are all newer; while a
  restore is owed, a copy dated before the install is counted as seen; an earlier build on another device shows its end
  at most a day after its start, and keeps that end after it updates (gpt-6.2-astra-m.6, round m2); after a go-live
  before the network monitor's first report, as at an automatic re-arm at a launch, a connection lost again before the
  first check is not counted, so the alarm on signal loss waits for the next connection seen (m.23). A second stop
  between the recovery marker's retirement and the event log's reading after an unlock loses the first stop's record
  (GPT-6-m2.16, round m3).
- Not chosen: (b) a second status entry at the next launch, as "resumed" follows a lapse, with the times in its kind: no
  meaning changes, but two entries per stop out of the hundred, and older builds show an entry they do not know; (c) new
  signed fields for the two times: the bundle's format and the verifier change for one record; (d) a connection counted
  only once it has been seen for a minute (Mythos 5.2's M8): a phone armed online has no such wait today, and one rule
  serves both; (e) the alert setup run at every check: it would put back a switch turned off on another device, which
  the owner ruled out (item 255).
