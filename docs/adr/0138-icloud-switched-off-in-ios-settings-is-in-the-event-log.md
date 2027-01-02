# ADR 0138: iCloud switched off in iOS Settings is in the Event Log

- **Status:** accepted (the developer, 2026-12-27; BACKLOG 290; 1.18, row 21). Added to 1.18 and its words approved by the developer (2026-12-24); how often it may be written was left to the
  build.
- **Date:** 2026-12-27

## Context

iOS has a switch of its own for iCloud, for each app, and an iPhone can be signed out. Uploads and iCloud's alerts then wait. Home said so, and only while it was so.

## Decision

1. **Where iOS says that there is no iCloud account for Malinois, on an iPhone verified for iCloud with backup on, the Event Log has an entry,** counted as new, and
   another once iCloud is available again and names the verified account: another account that signs in brings no upload back. iOS gives one answer for "switched off" and "signed out", and the entry names both. Its other answers, such as an account that
   needs attention, are no such thing.
2. **It is written as Malinois learns it:** after iOS's notice, at a start, or as Malinois comes back to the screen. So its time is when Malinois found it, and the
   entry on the return says nothing of how long it was off.
3. **Whether it is off already is read from the Event Log,** so a start goes on where the last one ended, with nothing saved beside the log.
4. **At most three times in one armed session, and three between two.** The third stands for all that follow in that time, and its return isn't written, so the log never ends with
   "available again" while iCloud may be off once more. The next time begins with what is so then.

## Consequences

- What was recorded meanwhile uploads once iCloud is back (ADR 0076), this entry too.
- **Limits.** A short time without iCloud may leave no entry. The third entry of a time stands for all later ones, and its words don't say so: the log can then end with
  "iCloud off" while iCloud takes records again. On a full log an old entry that nobody has read can stand for a new one, or "available again" can come once too often.
- **Amended 2026-12-30** (1.18's full review): "iCloud available again" asks on Home for the log only where iCloud came back while armed. Before the arm it takes the calm line from no quiet
  night; the entry that iCloud was off asks for the log as before.
- Tests: `Item290ICloudOffTests`, red first.
