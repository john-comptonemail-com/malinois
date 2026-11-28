# ADR 0098: A record written again goes only where its first writing went

- **Status:** accepted (the owner, 2026-11-19: "ADR 0098 and 0099 approved, wording approved"; proposed the same day
  on the owner's "b, Mythos now" to gpt6.2-astra's look at round i, then "a" on the pruning; BACKLOG item 252). It
  takes the place of ADR 0097's decision 7, which it supersedes; ADR 0097's other decisions stand. It amends ADR
  0076's pruning of the bindings (decision 5 here) and states, for a record written again, ADR 0076's rule that a
  record uploads only to the account it was bound to when it was made.
- **Corrected** (round j2, 2026-11-19; the owner: "a, a, wording approved" on round j's documents sweep, BACKLOG item
  252): a record written once goes by the backup rule, as it always has (decision 7, new); decision 5 names the
  Keychain's list of the signer's keys beside its file, and the consequences the limit decision 7 leaves. Round j had
  sent every signer's line through decisions 1 and 2, new ones too, so each new line, which nothing ties to an account
  yet, was held on the phone and never uploaded (the sweep's J1); a settings reset's record owed from an earlier launch
  went by the backup rule (J4), and one made while the enrollment file was damaged was not marked (J5). A second sweep
  (the owner: "a, a, wording approved" again): a statement whose line the file refused at first is the signer's own
  too (K1), and a settings reset's binding is registered when the reset is recorded, as a Delete's is with its note
  (K5).
- **Corrected** (round j4, 2026-11-19; the owner: "a" on the look at rounds j to j3, and "wording approved", BACKLOG
  item 252): decision 5 says the pruning runs as soon as the signer has named its lines, and at the end of the unlock's
  wait, where before it waited for the app's next foreground (gemini-4-neon-j.1, gpt6.2-astra-j.2), and that the signer
  names its lines only once it has dealt with any keys its file lost (gemini-4-neon-j.4); the consequences state one
  limit (gpt6.2-astra-j.8).
- **Date:** 2026-11-19

## Context

Three records of this phone's can be written again under the ID of their first writing, at a later launch or at the
unlock: the status entry of a set-aside log's Delete, which its note owes until a saved log has it (ADR 0083); the
evidence signer's line, which its statement owes (BACKLOG item 182); and the entry of a settings reset, which its note
owes (ADR 0049). ADR 0097's decision 7 (round i) had such a writing take its first writing's decision: the Delete
note's answer to the backup rule, the line's binding, or, the binding gone, "went up" from a copy of the line from
iCloud in the log; with none of these, the switch as it read then.

The outside look at round i and a second path inventory (BACKLOG item 252) found where that rule is not whole. A line
written again after another account was verified is bound to that account and uploaded there, whether or not its copy
came from the first (i.1; the inventory's P1c, with backup on and no copy at all). An enrollment file that cannot be
read is taken for one with no binding, and the switch then decides (i.3). A Delete's note records the backup rule's
answer but not the account's hold, and a stop during the Delete leaves no binding, so a hold since cleared lets the
entry go (i.4; P2d). And the Event Log's reason for such an entry is not what ADR 0097 says (i.15). Beneath most of
them: the bindings' pruning runs before the signer names the lines it still owes, so a lost line's binding has gone by
the time it is written again: at a launch (ADR 0097's stated limit D1) and, the inventory found, when the app comes
forward after an unlock (D11b). A rule that only refused an unknown account would, with that order, keep almost every
lost line on the phone, where today, with one account and backup on, it rightly goes.

## Decision

1. **The first writing's answer, then its account.** A record written again under its first ID takes its first
   writing's answer to the backup rule: a Delete's note's, or, where the record has a binding, the binding's (to no
   account: it stays). Where that answer is that it goes, it goes only to the iCloud account its first writing was
   tied to: the account its binding names, or, with no binding, the account its copy from iCloud came from
   (`remoteOwners`). It uploads under that account's lease only. While another account is verified it waits, as a
   record bound to an account does (ADR 0076): it is never bound to the account verified at its second writing.
2. **Not known, it stays.** A record written again that nothing ties to an account (no binding, no copy) is bound to no
   account and never uploads. It is not marked to stay: the Event Log then says it has no verified iCloud account,
   which is so. A record whose first writing was marked to stay (a Delete's note written while backup was off or not
   known) is marked again.
3. **A Delete's binding goes with its note.** A set-aside log's Delete registers its entry's ID with the enrollment
   when it writes its note, before the Delete, so that the binding records the account, or the account's hold, as it
   is at that moment; the note records the backup rule's answer, as before. A note written before round j has no
   binding with it, unless the entry's first writing made one: decisions 1 and 2 then go by what is there.
4. **A file not yet readable defers the writing; a damaged one does not.** Where the enrollment file cannot be read
   yet (sealed, before the first unlock), the writing waits: the note or the line stays owed, written at the next
   launch, reload or pass that can read it. Where the file is damaged (it opens and does not decode), the record is
   written, bound to no account.
5. **The pruning waits for the signer.** The bindings' pruning, at a launch and when the app comes forward after an
   unlock, prunes no binding until the evidence signer has named the lines it still owes, which it does once it has read
   its own file and the Keychain's list of its keys and dealt with any keys its file lost; the pruning then runs at
   once, and at the end of the unlock's wait, with no foreground needed (round j4); those lines' bindings then stay for
   their next writing, as each Delete's note's do. ADR 0097's limit D1 goes.
6. **The settings reset's entry** is written, for the first time or again, only once the event log's reading has
   settled, against the log as read, and its note goes only when a saved log has the entry (ADR 0099). So it is not
   written a second time over its saved row, and its time is its first writing's (i.10).
7. **Which writing is the first** (round j2). A record written once goes by the backup rule, as every record written
   once does; decisions 1, 2 and 4 are for one written again. The evidence signer says whether it made a line in this
   run (an absence statement it signed, one the file refused at first included, or keys it found missing that its file
   did not name already): such a line is its first writing, and a line read back from its file is owed from an earlier
   launch and written again. A settings reset's record is its first writing in the run of the reset, made by the
   launch's load or by the load at the unlock, and its binding is registered when the reset is recorded, before the
   record waits for the reading, as a Delete's is with its note (decision 3); from the note of a reset an earlier launch
   made, it is written again.

## Consequences

- Nothing goes to an account its first writing did not go to. A line or entry whose first writing went to the account
  verified now goes, as today; one tied to another account waits for that account, and the Event Log says it belongs
  to a different account.
- What waits longer, while the enrollment file is sealed: a signer's line written again until the signer's next pass
  (the writer's answer goes back to the signer, which tries again); a Delete's entry until the next launch or reload; a
  reset's entry until the reading has settled, at the latest the next launch. And the pruning, until the signer has
  named its lines: while the signer cannot read its own file or the Keychain's list of its keys, or keys its file lost
  wait for the log the launch read, no binding is pruned, so bindings of records long gone stay longer, which changes
  nothing that is sent.
- What stays that went before: a record written again that nothing ties to an account. With the pruning waiting, a lost
  line still has its binding; one with neither binding nor copy remains only after a restore of the phone from a device
  backup, a binding whose write failed in a process that then ended (ADR 0076's owed bindings in memory, BACKLOG item
  250), or, by decision 7, a line made just before Malinois stopped and never written: at the next launch it is taken
  for one written again. A settings reset made then has its binding from the reset, unless the enrollment file could
  not be read at that moment either. Such a line stays, with backup on too, and each later pull that meets its
  copy in iCloud is refused that copy and counts as not complete, so Home says part of the log in iCloud could not be
  read (ADR 0097's N2, which this narrows to those causes and widens to backup on).
- A signer's line whose first writing stayed because backup was off is bound to no account then, as now, but its row
  and its mark have gone: written again, it is not marked, and the Event Log gives the account's reason for it, not
  the backup's. A reason only: it is never sent either way.
- No released version's record changes: each of these writings happens only after a stop, a failed save or a restore,
  and a record written once is untouched (decision 7).
- Stated limit (round j4, under the owner's rule of 2026-11-19): a settings reset's entry already on disk can be written
  a second time, with a later launch's time, if it was the oldest status entry in a full log and that launch's journal
  recovery pushed it out while its note was still owed. The second copy takes another status entry's place. It needs a
  reset still owed, a full log and a journal line to recover, all at one launch (gpt6.2-astra-j.8).
- Stated limit (round m2, 2026-11-20, BACKLOG item 252's look by gpt-6.2-astra): a signer whose file cannot take a lost
  key's line still names its lines, so the pruning can take that line's earlier binding before the line is written
  again; it needs a lost key's history and an unwritable signer file together (gpt-6.2-astra-m.24).
- Tests (`Item252RoundJTests`, red first): a line written again goes only to the account its copy came from, and is held
  where nothing names one, as is an owed Delete's entry whose note says it goes with no binding or copy; written while
  the enrollment file cannot be read on an unlocked phone it is not marked, and while the file is sealed it waits; a
  Delete's binding is written with its note, so the account's hold at the Delete outlives a stop; the pruning waits for
  the signer and leaves a settings reset's binding owed; a reset's record waits for the reading and keeps its time.
  Round i's tests of a held line (not marked now) and of a copy that came back (registered as a fetch registers it)
  read the rule as it is. Round j2: the Delete's test stops once the log is gone, and a Delete's entry written after
  another account is verified goes only to the account of the Delete; decision 7 (`Item252RoundJ2Tests`, and
  `Item90SignerTests` for the signer's part): a line made in this run is handed over as its first writing and, after a
  relaunch, as written again; its first writing is bound to the account verified now with backup on and marked with
  backup off; a reset's entry from its note is held where nothing names an account, and one made in this run, at the
  launch or by the load at the unlock, goes by the backup rule, marked with backup off though the enrollment file
  cannot be read.
- Not chosen: keeping the pruning's order and accepting that a lost line stays on the phone (the owner's (b));
  following the binding or the copy where there is one and the account verified now where there is neither, which
  leaves a line bound to an account it never went to after an account change (the owner's (c)); recording the
  account in the signer's own file with each line it owes (new saved state, where the binding already says it once
  the pruning waits).
