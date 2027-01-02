# ADR 0088: Other devices' status entries have a budget of their own

- **Status:** accepted (the developer, 2026-11-14, on TestFlight 88's step 8, BACKLOG item 242).
  Amends ADR 0035's budgets, where mirrored copies went first within either budget. **Amended 2026-11-22** (1.14's
  round o; the developer's ruling; BACKLOG item 248): the arm record of a device Home lists as armed is never
  taken by other devices' budget (the amendment below; Home's own list since round p, ADR 0107).
- **Corrected 2026-11-23** (1.14's round r; gpt6.2-astra's GPT-6-q.1; the developer's ruling): the consequence on what a pull
  asks for said "up to 600 records of each type"; Home's pulls and a push's ask for a hundred, and every pull counts
  only the records it can read. The decisions are unchanged.
- **Amended by ADR 0133** (1.18): other devices' incidents have 100 places of their own too (decision 3, and the consequence that they still go
  first). Copies of this phone's own entries that come back from iCloud count with its own, and may use only what the other devices leave free
  of their hundred (decisions 1 and 2).
- **Date:** 2026-11-14

## Context

ADR 0035 keeps 500 incidents and 100 status entries on a device, and mirrored copies go first within either budget, so
that cloud input cannot evict first-hand evidence. A phone's own status history (its arms, disarms and settings
changes) reaches 100 within weeks of use; from then on each status entry another device sends went as it arrived, the
oldest first. TestFlight 88's step 8 showed it: an iPad's "reinstalled" entry reached iCloud ("iCloud synced" on the
iPad) and never appeared on the iPhone, whose status history was full, though SECURITY.md and the README promise that
entry in the owner's other devices' logs. The same held for every status entry another device sends: a PIN change,
iCloud backup turned off, a set-aside log deleted, iCloud space freed.

## Decision

1. **Three count budgets:** 500 incidents, 100 of this phone's own status entries, and 100 of other devices' status
   entries, all of them together (`EventStore.maxMirroredAuditEvents`).
2. **Each status budget takes its oldest entries first.** Other devices' entries never count against this phone's own,
   so cloud input still cannot displace this phone's status history, and this phone's own entries no longer push
   other devices' out. (As amended below: other devices' budget passes over the arm record of a device Home lists as
   armed.)
3. **The incident budget is as ADR 0035 has it:** mirrored copies of incidents go first.
   Since 1.15 (ADR 0114, BACKLOG item 265's group 5): after this phone's own disarm records (question 4).
4. As before (ADR 0035 and its amendments): the newest first-hand row in each of this phone's budgets stays, and a row
   whose upload is running is left alone until it ends.

## Consequences

- A phone keeps up to 100 status entries from its owner's other devices, so an iPad's "reinstalled" entry stays on the
  iPhone until a hundred newer ones from the other devices replace it.
- A log can hold up to 700 rows, not 600; a status entry is small and carries no media.
- A deep pull (the Event Log's, Verify iCloud access, a launch with an empty log or a restore owed) asks iCloud for 600
  readable records of each type (`EventStore.maxEvents`), more than both status budgets need; Home's pulls and a push's
  ask for 100 (ADR 0107). A pull stops between pages once it holds its number, and records it cannot read do not
  count.
- An entry a phone dropped before this change comes back at its next pull that reaches it: a pull asks for the newest
  records, and the entry is still in iCloud.
- Other devices' incidents still go first once a phone has 500 incidents of its own: no document promises otherwise,
  and a phone rarely gets there; noted in BACKLOG item 242. Since 1.15 they go after the owner's own disarm records
  (ADR 0114).
- The Debug seed of status records fills this phone's own budget only; no copy gives way to it.
- Tests: `Item242RoundQTests`, through the rule (`EventStore.countEvictionOrder`) and through the real store with a pulled
  "reinstalled" entry.

## Amendment (2026-11-22, 1.14's round o): a listed device's arm record stays

Home lists the owner's other devices armed now from each device's newest record that starts or ends its monitoring (ADR
0107, which restates ADR 0106). This budget took the oldest of other devices' status entries first, so a device armed
for weeks, while the other devices recorded a hundred status entries, lost its arm record and with it its row, though
still armed (gpt6.2-astra's GPT-6-n.2: about three to five weeks with three devices in daily use); a later pull brought
the record back only for the budget to take it again. Now the budget passes over the arm record of each device Home
lists as armed (`EventStore.EvictionRow.armsAListedDevice`) and takes the next oldest entry in its place; the arm record
of a device disarmed since goes as before. The pool stays over its 100 only if more devices than that are listed. Since
round p (gpt6.2-astra's GPT-6-o.4) the store reads Home's own list (`Heartbeat.listedOnHome`): before, it read the list
across iCloud accounts and with this device's own name, so after an account change another account's newer record under
the same name could leave the arm Home showed to the budget. And a merge this budget hands back as it was, every copy
taken in removed again, writes nothing to the event log and reports no new record (GPT-6-o.11). Since round q a merge
reports only the copies the log keeps (GPT-6-p.5). Tests: `Item248RoundOTests`, `Item248RoundPTests` and
`Item248RoundQTests`, through the real store.

Since 1.15 (ADR 0113, BACKLOG item 265's group 4): Home lists at most ten devices, so the arms spared are at most ten
and count within the pool's 100, which stays at 100.
