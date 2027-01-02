# ADR 0117: A record past its allowance reads "Record synced", the still stays with its record, and the clean-up counts what iCloud deleted

- **Status:** accepted (the developer's rulings on 1.16's feature 2, BACKLOG item 276: route (B), 2026-12-14,
  with Q1 (a), Q3 and Q4 and their wording; then route (b), the narrower 1.16, built directly, the same day,
  after gpt6.3-astra's follow-up design look; and decision 6's end at a download,
  after gpt6.3-astra's end look). The design is
  `docs/design/files-no-other-copy.md`. It amends ADR 0081's decision 6 (the still and the size limit), ADR 0114's
  decisions 4 and 5 (the event limit's order; the allowance's entry), and ADR 0084's decisions 1 and 2 (the manual
  clean-up's entry).
- **Corrected 2026-12-20:** the first consequence's "marks nothing" no longer holds. Since 1.16's feature 6, task D
  (BACKLOG item 281), a sustained-activity file the size limit removes before it uploaded is marked on its event, as
  any other such file is, unless a file of the same capture reached iCloud. The order is as it was, so of the two
  stated limits named there, only the second remains: the last step takes the oldest file first.
- **Decision 2 amended in 1.17** (BACKLOG item 290, small fix 2; the words are those approved here): two more kinds of record read
  "Record synced" in grey, since this device knows of them too only that the record is in iCloud. They are every copy from
  another device, with or without a capture, and this iPhone's record whose photo or clip the size limit removed before it
  was known to be in iCloud, checked with iCloud or not. Both read "iCloud synced" in green before. One property of the
  record decides it for the row and the event's screen (`Event.onlyItsRecordIsKnownSynced`).
- **Amended 2026-12-27 by ADR 0129** (1.18): what decisions 2, 3 and 6 say of Pro holds on every iPhone.
- **Amended 2026-12-27 by ADR 0133** (1.18): decision 1 holds for the copies beyond the 100 that have places of their own, and no record goes before them for
  the right PIN's mark. A record past its allowance goes by age with those that iCloud has once it has been read.
- **The first consequence replaced by ADR 0146, 2026-12-28** (1.18; accepted by the developer, 2026-12-28): the size limit's order, and of two cameras' files the mark for the one that iCloud doesn't have.
- **Date:** 2026-12-14

## Context

The full review of 1.15 (BACKLOG item 275) found that the 2 GB size limit can remove a file that exists nowhere else
before one iCloud has (gpt6.2-astra's astra-1, Mythos 5.2's mythos-21, -22 and -43), and smaller faults around it
(mythos-10, -23 and -25). A design that ordered the size limit by which files have another copy went through two
design looks by gpt6.3-astra; each found more of the same kind, from the phone's knowledge of iCloud: receipts that a
deletion outside Malinois or iCloud's clean-up can make untrue, and checks the sweep cannot always run. The developer moved
that order to the next release's rebuild, which restructures the upload and receipt state, and left in 1.16 the parts
that need no such knowledge.

## Decision

1. **The event limit** (mythos-10, Q4 (a)). On a full log, another device's sustained-activity copies go before its
   other copies, after the owner's own disarm records, so a long handling's first copies stay longest. This phone's own
   record past its armed session's allowance that still has a photo or clip here goes with the records waiting to
   upload, by age, not with the synced ones: that file exists nowhere else. A sustained-activity record or one of the
   owner's disarm records goes in its own earlier pass, as before, marked or not. Its upload state and the missed-upload
   entry do not change.
2. **The badge** (mythos-23, Q3). A record past its allowance, once in iCloud, reads "Record synced" in grey in the
   Event Log's row and on its screen, on this phone and on another device's copy: its record is in iCloud, its photo or
   clip is not. A thumbnail, when the capture made one, goes up with a later update of the record, so another device
   can show the badge before the thumbnail arrives. The event's screen says that the files stayed on the iPhone on Pro,
   once the record names its capture (ADR 0114). A set-aside, waiting or failed record, or one Malinois does not upload,
   reads as before. One rule gives both screens their words and colour.
3. **The allowance's entry** (mythos-23). The first marked event of a session armed with Pro and backup on writes the
   session's one entry only while new events go to the verified iCloud account; otherwise nothing of the session goes
   to iCloud, and a later marked event writes it once they do.
4. **Free up iCloud space's count** (mythos-25, f2d12). Its entry is written only when iCloud deleted a full photo or
   clip of at least one event, and counts those events; a name iCloud reports already gone counts for none. Settings
   shows the same count, and when part failed, the count with the failure's words, or those words alone when nothing
   was confirmed deleted.
5. **The still** (astra-1 (b), Q1 (a)). A slow Vision trip's still counts toward the size limit, in the download's room
   check too, and the size limit never removes it: it goes only with its record (the event limit, a set-aside log's
   Delete). A record left with only its still is no candidate, and when only stills are over the budget the limit
   removes nothing more.
6. **A removal whose check is owed** (Q4 (b)). An event whose file the size limit removed, with iCloud not yet asked
   whether it has a copy, says "The storage cap removed the local full capture. It isn't known whether iCloud has a
   copy.", with or without a thumbnail, on every tier; on Pro its download stays offered. It says so while the record
   names no photo or clip of the capture: a download that brought one back ends it (f2d14, f2f7). Where the check
   cannot run it says so for as long, and it never claims a loss it has not confirmed.

## Consequences

- The size limit's order is 1.15's: sustained-activity files first, whatever iCloud has, then files of synced records,
  then the rest. Removing a sustained-activity file that never uploaded marks nothing (astra-1 (a), mythos-43; no longer
  so since 1.16, as corrected under Status), unless
  its record is past its armed session's allowance, which is marked lost at once (ADR 0114); and the last step takes
  the oldest file first, whether it could still upload or never will (mythos-21). Both are stated limits until the
  rebuild, with the 1.15 behaviours the two design looks found (`BACKLOG.md`, item 276).
- Malinois does not learn which of its records iCloud's clean-up emptied, its own, another device's, or Free up iCloud
  space (mythos-22). Such a record still counts as one iCloud has: past the cap its file here can go first, unmarked,
  and its download finds nothing, below the cap too. An exception to the triage rule the developer accepted, until the
  rebuild; so is the check that cannot run (decision 6). These are the two exceptions. As in 1.15, another device's
  downloaded copy after a reset of iCloud's encrypted data still counts as one iCloud has: a rare compound limit (the
  design's limit 10), not an exception.
- A still can count toward the 2 GB though its photo is gone: a JPEG at most 640 pixels on its long side, whose size
  depends on the scene (no check of its bytes), one for each slow Vision trip's record the event limit's 500 incidents
  leave.
- Not taken: ordering the size limit by each file's receipt (the two design looks), and learning the clean-up's answer
  per record (the two-route design at `8e6bc4e2`, section 5), both for the rebuild.
