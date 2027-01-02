# ADR 0092: The pending sweep's requests: none is lost, and none runs for nothing

- **Status:** accepted (the developer, 2026-11-17, on BACKLOG item 248's options for gpt6-astra's look at round d3).
  It states the current decision for when the pending sweep is asked for and what a request that comes while one runs
  is owed: ADR 0075's section 5, its first two bullets, as amended twice in 1.14 (rounds d2 and d3), restated with round
  d4's change (the developer's rule: a third amendment becomes a new ADR); and the part of ADR 0055's decision 3 that asked
  for a sweep once the settings are read with backup on. The rest of ADR 0075's decisions stand, the sweep's passes
  and their waits among them, and so does the rest of ADR 0055's decision 3. The history is in BACKLOG item 248 and
  `docs/verification/1.14-development.md`.
- **Amended 2026-11-20 by ADR 0100** (1.14): the five-minute check while armed asks too, with a connection, by
  decision 2's condition (`sweepIfSomethingWaits`); decision 3's list is otherwise as it stands (found by the
  documents sweep at 1.14's candidate).
- **Amended 2026-12-27 by ADR 0129** (1.18): decision 3's launch asks in the start's own step, a moment after Malinois is built; it
  waits for no answer.
- **Amended 2026-12-27** (1.18, BACKLOG 290): four more ask, by decision 2's condition or for a disarm alone: an account note that could be saved at last (ADR 0076),
  iOS's notice about the account once it is answered and the account is the verified one, a sign of life that gets through again (ADR 0137), and a disarm or a
  cancelled countdown whose own sending failed. That one asks at once, and then every five minutes while it waits and no armed session is live; it also asks when
  another device's alert wakes Malinois. Woken by another device's alert, Malinois waits ten seconds at most for a waiting disarm before it tells iOS that it is
  done. It isn't sent from an iPhone that is locked or on which Malinois was closed. Tests: `Item290DisarmAgainTests`,
  `Item290AccountNoticeTests`.
- **Date:** 2026-11-17

## Context

The pending sweep uploads whatever this phone has not yet got into iCloud. It runs one at a time (`retryingSync`): it
chooses its records at each pass, after its identity lookup, and makes another pass only after a transient failure. A
request that came while one ran was turned away, on the ground that the requests of that time (the launch, the
foreground, a reconnection) fire together and want the same records, which the running sweep already had.

Some requests come with records the running sweep did not choose: records made sendable after its choice. Item 116's N1
gave those a request that cannot be lost (`sweepAfterTheRunningOne`: with a sweep running, another is owed when it
ends), and each later caller had to be sorted into "a trigger" or "new work". In 1.14 that sorting failed four times:
an encrypted-data reset's re-queue (GPT-6-d.2), the iCloud-copies check's (found while checking GPT-6-d2.1), Verify
iCloud access, which makes the newly verified account's records sendable (GPT-6-d3.2), and the foreground's request
after a launch recovery's record (the second path inventory of round d3). And some records became sendable with nothing
asking at all: after a launch while the phone was locked, once the event log could be read (GPT-6-d2.1, fixed in round
d3); the "backup turned off" entry when the settings were read after the log (GPT-6-d3.1); the record a launch's
recovery writes at the unlock.

## Decision

1. **No request is lost.** A request for a sweep that comes while one runs, any request, is owed one more sweep after
   it (`retryPendingSync` sets `sweepRerunOwed`, as `sweepAfterTheRunningOne` does): the running sweep chose its records
   before the request. However many requests come during one sweep, one more is owed.
2. **None runs for nothing.** An owed sweep runs when the running one ends only if something is still waiting
   (`endPendingSweep`), by one condition (`somethingWaitsForASweep`): a record of this phone's not yet sent that the
   backup rules allow (`backupAllows`) and that is not held on this phone for good (`CloudEnrollment.holdsForGood`:
   an empty binding, written or owed, which no lease ever uploads), or a capture owing iCloud's answer before it is
   marked lost (`discardChecksOwed`). A record held for good alone asks for no sweep and so no identity lookup.
   Since 1.15 (ADR 0112, BACKLOG item 265's group 3) an owed "disarmed" alert asks too, under a row's filters: its
   event in the log, synced, allowed by the backup rules and not held for good.
3. **What asks.** The launch (once the Pro check answers), every return to the foreground, a network path coming back,
   the Event Log (opening it, pull-to-refresh, Retry), Verify iCloud access, an encrypted-data reset's re-queue, the
   iCloud-copies check's re-queue, late camera evidence and a waiting clip attached late, and iCloud backup turned back
   on ask outright. These ask by the condition of decision 2 (`sweepIfSomethingWaits`), each when it happens: the end of
   the event log's wait for the unlock (ADR 0090), after any re-queue a reset found meanwhile owed; the settings read
   after a wait (ADR 0055), whatever the backup switch says, so that whichever of the two comes last asks; and a
   launch's recovery once it has written its record at the unlock (ADR 0016's wait).
4. **The iCloud-copies check waits with the log.** Met while the event log's reading waits, when none of the log's
   records is in memory to look for, the check is owed and made once a reload has read the log
   (`cloudCopiesCheckOwedAfterTheReading`).

## Consequences

- A request that meets a running sweep no longer has to be the right kind: whatever it brings is sent when that sweep
  ends, without waiting for the next foreground, reconnection or retry. The cost is at most one more sweep, and its
  identity lookup, after a sweep that another request overlapped, and only when something was still waiting then: at a
  launch, the requests that fire together add nothing when the first sweep sends it all. A record that sweep refused
  (an answer, not a transient failure) is asked again once by it, as the next trigger would.
- The settings' own request after a wait was made only with backup on; now it is made whenever something waits that
  the switch's answer allows, the "backup turned off" entry with backup off among it.
- The engine's tests that held a sweep and asked again are unchanged in what they show, but one (the two coordinators'
  separate state) now brings the late evidence's record its request is for: an owed sweep with nothing to send no
  longer runs.
- Tests: `Item250RoundD4Tests` (the "backup turned off" entry with the log read first, and the guard for the settings
  first; Verify's request and a plain one while a sweep runs; no further sweep when nothing is left waiting; a record
  held for good; the record of an interrupted armed session written at the unlock; the copies check once the log is
  read), with round d2's and round d3's tests of the requests a running sweep owes. The undo checks `undo_250d4`, and
  round d2's and round d3's lists brought to round d4's lines.
- Not changed: a record whose upload ended in a refusal with no request meanwhile waits for the next trigger, as ADR
  0075's section 5 says; a push's transient failure outside a sweep earns no follow-up.
- The cost: `MonitoringCloudCoordinator+PendingSweep.swift` (the owed request, the condition, the end of a wait),
  `CloudEnrollment.swift` (`holdsForGood`), `MonitoringEngine+SettingsGuard.swift`, the launch recovery's runner, the
  copies check, the engine's facade, and the tests above.
