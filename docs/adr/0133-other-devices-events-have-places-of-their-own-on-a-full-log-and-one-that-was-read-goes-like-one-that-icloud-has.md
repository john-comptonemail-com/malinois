# ADR 0133: Other devices' events have places of their own on a full log, and one that was read goes like one that iCloud has

- **Status:** accepted (the developer, 2026-12-21, 2026-12-24 and 2026-12-26; BACKLOG 290). It states the whole order in which a full log gives up its
  records, in place of ADR 0035's decision 2, ADR 0088's decision 3 and ADR 0114's decision 4, and widens ADR 0124's decision 5
- **Date:** 2026-12-27

## Context

The Event Log keeps 500 events and 100 status entries of this iPhone, and 100 status entries of its owner's other devices (ADR 0088). Copies of other
devices' events counted with the 500 and went first. So on an iPhone that had 500 events of its own, another device's event was removed in the
step that brought it: the alert had come, and the log showed nothing.

Copies of this iPhone's own older records come back from iCloud as well, and counted as any other copy, so they could take the places of
another device's.

Two more rules asked the wrong thing. Records made at a disarm with the right PIN went before all others once they had been read, though the PIN says
nothing of who typed it. And a record that iCloud has went before one that it has not, whatever their age: last night's, unread, before last year's.

## Decision

1. **100 events of other devices have places beside this iPhone's 500.** They are not counted with them and not taken for them. Which 100: the newest of
   all, so that what an alert told of is there; then other devices' ordinary events, the newest first; then their sustained activity.
2. **They are a reserve and no ceiling.** Further copies compete for the 500 and go first there, sustained activity before the others (ADR 0117).
3. **This iPhone's own records that come back as copies only have places that other devices leave free,** of the 100 for events and of the 100 for status
   entries. The other copies of its own status entries count with those entries, and go before them. Such a copy is known by this iPhone's identifier
   (ADR 0113), never by its name.
4. **Then this iPhone's own events, in this order:** the photos of a long handling, thinned out (ADR 0114); those that iCloud has and those that were read in the Event
   Log, as one group; and last those that nobody has read and that are on this iPhone alone. Within each the oldest go first. A photo or clip that never
   goes to iCloud (ADR 0114's allowance) counts with the last group until it was read.
   Amended 2026-12-30 (1.18, BACKLOG 290; the developer's ruling): of the group in the middle first those that are both in iCloud and read, then the others. So of what
   was read, what is on this iPhone alone outlasts what is in both places.
5. **The mark "Right PIN entered" changes nothing on a full log.** Before 1.18 it read "You (disarm)", and the row stood faded. Malinois knows the PIN and not
   the person, so it names nobody, its symbol is a key, and the row is as strong as any other.
6. **The log's header says once that unread entries of other devices dropped out,** as it does of this iPhone's own. Only of those that had stood in the log: what a
   read of iCloud brings and the limit takes at once is not told, nor a copy of this iPhone's own. Where both went, the row for this iPhone's own stands.
   Should the Keychain not give this iPhone's identifier, the one last read is used; if none was, no such copy is told of, since it may be this iPhone's own.
   Home's line on the night before goes by this iPhone's own alone.

What is never taken stands as it was: the live armed session's first records, a record whose photo is being taken or whose upload runs, the first unread entries
that say that somebody tried to get in or that something is missing (ADR 0132), the arm of a device that Home lists.

## Consequences

- An alert from another device leaves its event in the log, on a full one too; only of its sustained activity just the newest is sure of a place.
- Nobody can push another device's events out of the hundred places by tripping this iPhone, nor anything that this iPhone recorded out of the log by copies in
  iCloud.
- **A limit:** on a full log an event that is only on this iPhone can go once it has been read, before a newer one that iCloud has. What matters should be shared.
- **A limit:** more than 100 events of other devices do not all stay on a full log, and one that arrives weeks late can go at once. Each device's own log has its own.
- **A limit:** records that this iPhone sent before 1.15, or that went up without it because iCloud or the Keychain refused, carry no identifier, and
  count as another device's when they come back.
- A log can hold 800 rows, where it was 700. The first read of iCloud after the update can show events of other devices as new that an earlier version had removed as
  they came.
- Nothing new is sent, and one empty file is new beside the log, for the header. A version before 1.18 ignores it.
- Not chosen: to leave this iPhone's own records out of a read of iCloud, which would need a list of what the limit had removed; and to let every unread event outlast every read one.
- Tests: `Item290OtherDevicesPlacesTests`, `Item265FullLogTests`, `Item290FullLogTests`, `Item276FileCopiesTests`, `Item290LogOpeningsTests`.
