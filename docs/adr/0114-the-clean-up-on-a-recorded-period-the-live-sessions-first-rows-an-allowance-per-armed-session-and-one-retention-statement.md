# ADR 0114: The clean-up on a recorded period, the live session's first rows, an allowance per armed session, and one retention statement

- **Status:** accepted (the developer's rulings on BACKLOG item 265's group 5, 2026-12-05:
  every question A and question 6's size 1 GB; and on gpt6.2-astra's design look; the revision's words
  approved; the design `docs/design/event-log-retention.md`). Decisions 4 and 5 changed in 1.16
  (ADR 0117, decisions 1 and 3): another device's sustained-activity copies go first among its copies, a record past
  its allowance that still has its file goes with the records waiting to upload, and the allowance's entry waits for
  new events to go to the verified account; the size limit no longer removes a Vision still, so the limit below of an
  evicted still on a marked Vision event no longer arises from it. Two more of the limits below no longer hold since
  1.16: deletions iCloud confirmed in a batch that then timed out now count, and an older check that queues nothing
  again after an encrypted-data reset no longer replaces the notice with one saying 0 records upload again.
- **The size limit spares the latest armed session's first files since 1.18 (ADR 0146, 2026-12-28; accepted by the developer, 2026-12-28),** which decision 4 left to it.
- **Decision 4's order replaced by ADR 0133** (1.18), with what the amendments of 2026-12-23 say of records marked "You (disarm)", now "Right PIN
  entered": those count like any other, seen or not. What is never taken, and how a long handling is thinned out, holds as it stands here.
- **Added to decision 7 in 1.18** (2026-12-28; accepted by the developer, 2026-12-28): where the check finds iCloud's copies deleted, an event of which only one file had gone up, and that still waits, loses what was noted of that file and goes up
  whole. So does one that a retry of the same run had sent on by that note just before, as at each start. One sent on so in an earlier run isn't found yet.
- **Changed in 1.18** (2026-12-27; ADR 0136, decision 5): where a pass found nothing to delete, the next look through the old events comes after a week.
- **Date:** 2026-12-05
- **Summary:** a new install starts at Keep forever, and the automatic clean-up acts only on the period the log
  recorded, with one entry at its first deletion under each period; the live armed session's first rows stay on a full
  log, the owner's own disarm records go first, and the log says when the session's own records went; each armed session
  may upload 1 GB of full photos and clips; the signature file has one retention statement; the check of iCloud's copies
  looks at two groups, at a return to the screen too.

## Context

A new install, a reinstall or a second device started at "delete after 12 months", a period nobody chose there, and
the automatic clean-up deleted every device's photos and clips on it with no entry (ADR 0084's decision 3); a period
picked in Settings acted before the log recorded it. The reinstall entry's question was asked of the log's folder after
the launch's services had written there (ADR 0109's decision 7). On a log already at its 500 incidents, a long
handling's photos replaced one another and steady taps took a visit's first records (ADR 0035's order), with no entry
on the free tier; once a phone had 500 incidents of its own, other devices' copies went as they arrived (ADR 0088);
trips to the background pushed the live session's "armed" entry out of the status budget. Nothing limited what an
armed session uploaded. Each retirement left a retention statement in the signature file for good, and every shared ZIP
showed them with their times (ADR 0069, ADR 0067). The check of iCloud's copies asked only for the 20 newest records,
only after a pull, and sent everything bound to the account again when it found a deletion (ADR 0076).

## Decision

1. **The clean-up's period.** A new install starts at Keep forever (question 1, A; called "Never auto-delete" since 1.18, ADR 0136); an install updated from an earlier
   version reads what it stored, 12 months included (question 2, A), and one that never had its settings stored, with
   a readable protection baseline, goes on with the baseline's period, or 12 months where it has none, with no change
   entry. The automatic clean-up acts only on the period the log last recorded (the baseline Settings' close and an arm
   write), never on the picker's live value; it sends a batch only while that period and the live setting both ask for
   it, and with no readable baseline deletes nothing.
2. **The clean-up's entry** (question 3, A). The first pass that has iCloud delete a full photo or clip under a period
   on this iPhone writes one quiet status entry: the period, the events of which iCloud answered a file deleted in the
   batches sent (never one answered as already gone), and whether part failed (a pass the period's change stopped has
   not, unless part of it failed before the stop). The reported periods are a set tied to this iPhone's identifier (ADR
   0113); the entry's ID is noted before it is written (ADR 0083's order), and the period counts as reported once a
   saved log has it. It names no armed session.
3. **The reinstall question at launch.** When the Keychain has a PIN while the setup flag is gone and the settings can
   be read, the launch asks the log's folder whether an earlier log survived before it builds the services that write
   there, and only when no answer is stored; the resume screen asks otherwise, as ADR 0109's decision 7 says.
4. **A full log while an armed session is live** (questions 4 and 5, A). In both of this phone's budgets the live armed
   session's first rows (its first 50 incidents and first 10 status entries, by their place in the log, never by their
   times) and the newest row are never taken while it is live, and they do not count as going: the budget is met by
   taking other rows. The owner's own disarm records ("You (disarm)") go first among the incidents, before other
   devices' copies, then copies, flood rows, synced rows and the rest. When the limit takes any other record of the
   session, one quiet entry says so, once per armed session, on every tier, naming that session; while the session is
   live the limit passes over it, and over the allowance's entry, as over the first rows; the restart's estimate of when
   monitoring last ran leaves it out.
   Amended 2026-12-29 (1.18, BACKLOG 290): the first 50 incidents of the latest armed session stay until the next
   arming, not only while it is live. The limit can wait for an upload that ends after the disarm, and took the
   night's first event then, just before its owner looked.
5. **An allowance per armed session** (question 6, A, 1 GB). The engine counts, for each armed session, the bytes of
   every uploadable camera file stored for its records (both cameras', never the Vision reference), on every tier. Once
   a session has stored 1 GB, each later event of it is marked as it is built; its record, thumbnail and alert go as
   before, and Malinois never uploads its full photo or clip, by any path. The mark rides the record's `metadataJSON`,
   so another device offers no download; the storage cap never takes a marked file for one iCloud has, and marks its
   discard a loss at once, a synced record going up again with it. The first marked event of a session armed with Pro
   and backup on writes one entry naming the session, if that event is built before the disarm.
   Amended 2026-12-30 (1.18, BACKLOG 290; the developer's ruling): a wrong PIN's photo always goes up, past the
   gigabyte too, and uses up nothing of it. It shows who tried, and the waits after wrong PINs let only about 19 of
   them come in a night.
6. **One retention statement** (item 184's plan). Each retention statement names, besides the counters it retires, the
   counter of every earlier retention statement in the file and every counter those named, and the earlier ones leave
   the file with the signatures retired; a share that finds several first signs one naming them, at the share's time,
   and has no bundle until it is signed (a key App Attest lost there renewed first).
   An export statement over the readers' limit (`EvidenceJSON.maximumBytes`) is not signed.
7. **The check of iCloud's copies** (question 7, A). It looks at the 10 newest synced records and 10 spread over the
   older ones, each group by the old rule (at least two, and more than half, missing); also at a return to the screen,
   at most once an hour. One check runs at a time, and an unlock's owed check runs after a running one. When a group
   reads deleted, the rest are asked about in batches, and only the records found missing, still synced at the receipt
   generation the check read, go up again; a batch with no answer is asked about at the next check, whatever its groups
   read.
   Amended 2026-12-29 (1.18, BACKLOG 290): at a start the check begins before what waits is sent, so that what was
   just sent doesn't count as proof that the rest is there, and once more after the read. An event of which only the
   right PIN's mark or a last count was sent again, without its photo, goes up whole where the same run finds a
   deletion.
   Amended 2026-12-29 (1.18, BACKLOG 290): where checks are asked for while one runs, one more runs after it for them
   all, not only for the unlock's, since the running one's answer can be older than a deletion, or never come. After
   a check without an answer the next goes by the records that were there at that one.
   Amended 2026-12-30 (1.18, BACKLOG 290): where a deletion is found, every event of this phone's with a photo or clip
   noted as sent goes up whole again, in one change of the log with the records that are gone, whether its own record is
   there or waits; not one that the clean-up's period is past. A photo that is there after all goes up a second time.
   Home and the log give the number of records that were gone, not of all that go up again. Records that a check got no
   answer on don't count when the next one judges whether there was a deletion, since they are of the one found before.
   After a check without an answer on one record alone, the next goes by all.
8. **The new entries' sessions.** The clean-up's entry names none; the removal's and the allowance's name their session,
   so a ZIP of the session's records shows them, but for a removals' entry written after the disarm (a report replayed
   at a later launch), past the ZIP's window. None is a kind written only while disarmed.

## Consequences

- A new install deletes nothing in iCloud until the owner picks a period, and that pick is recorded; an untouched
  earlier install goes on deleting at 12 months, now with an entry at its first deletion. Later daily deletions under
  the same period, and a period chosen again, write none; another device's clean-up still covers this iPhone's photos.
- On a full log a long handling's first minutes and its latest photo remain, if the handling begins among its armed
  session's first 50 incidents (a later one has no first rows of its own), its photo files still under the 2 GB storage
  cap; a long flood can take every older owner record, copy and flood row, and at most 51 other older incidents. A
  record wrongly marked as the owner's now goes first, and a made-up copy can push it out (a stated limit).
- Past 1 GB an armed session's files stay on the iPhone and in its own backups; a noisy start can use the allowance
  before a handling that matters, whose records and thumbnails still go.
- A ZIP shows at most one retention statement and one time for the removals once the phone has rewritten the file;
  absence and unkept statements still show their times, and export statements still grow the file.
- A deletion found by neither group goes unseen until a later check; a record found missing goes up whole, a file a
  clean-up deleted from it included.
- Limits found by the end look (gpt6.2-astra and Gemini 4 Neon), each rare: a device that fetched a marked event on 1.14
  and then updated offers a download that cannot succeed; deletions iCloud confirmed in a batch that then timed out are
  not counted; a marked Vision event whose reference still is evicted reads as a lost full capture; a stop between a
  pass's batches, or no device identifier on the only deleting pass, can lose the clean-up's entry for good, and a
  second deleting pass can count the period reported while the first entry is only in memory; a switch between two
  verified accounts during a long check of iCloud's copies may mix their answers (suspected); an older check ending
  after an encrypted-data reset replaces its notice with one saying 0 records upload again; earlier statements a
  retention statement written late or not rewritten named are not owed for removal, so the next share signs one
  statement more.
- Limits found by the follow-up look (gpt6.2-astra and Gemini 4 Neon), each rare: while a check's own groups get no
  answer, the records owed a question wait for a check whose groups do; a log save that fails after the owed records
  were asked can drop the reminder of one still missing; an older check can send a loss record's metadata once more
  after it went up, with no file; a disarm before the session's first over-allowance trigger's record is built leaves
  that Pro session without its entry; after a key renewal that failed at a share's compaction, a share tapped again in
  the same visit does not try the renewal again (only the next launch or return to the app does, at most once a minute;
  a log write does not, with no key).
- Each part's limits are in the design's sections 1 to 6. ADR 0084 (decision 3 and its amendment's A4 sentence), ADR
  0055 (the defaults' 12 months), ADR 0109 (decision 7), ADR 0035 (decision 2's order), ADR 0088 (copies first in the
  incident budget), ADR 0069 and ADR 0067 (every retention statement in every bundle), ADR 0097 (a record's files never
  uploaded) and ADR 0076 (the 20 newest synced records) point here.

## Amendment (2026-12-22, 1.17): what the check of iCloud's copies finds goes on the record

BACKLOG item 290's number 25 (the developer, 2026-12-22). That iCloud's copies are gone can be the
tampering itself, and only Home's line said it, which the next ARM takes away. Now an entry says it too, and Home counts it as new
(ADR 0018): "12 of this iPhone's events were missing from iCloud and will upload again", each time the check sends some again; and after
a reset of iCloud's protected data, once a run of the app and only where something goes up again, "iCloud's protected data was reset,
which cleared the cloud copies. This iPhone's events will upload again.", with no number, which would grow as a log that waited for
the unlock is read. With iCloud backup off the entry says "... were missing from iCloud. They will upload once iCloud backup is on." The reset's entry
has no such form yet. The
two answers that send nothing again, another account and an account that can't be confirmed, stay Home's line alone. Tests:
`Item290AfterSettingsTests`.

Amended 2026-12-23 (1.17, BACKLOG 290): decision 4's order holds for records the owner has seen. A record marked "You (disarm)" goes
first only once the Event Log has been opened after it; until then it has the place of any other record of its class, since the mark says
that the correct PIN followed, not who entered it. And in the status budget the first ten wrong-PIN entries of this phone that nobody has
seen are passed over, as the live session's first rows are, until the Event Log has been opened. Ten, so that most of the budget stays
free. Tests: `Item290FullLogTests`. Since 1.18 more kinds stay so, and a second ten: ADR 0132, decision 6.

Amended 2026-12-23 (1.17, BACKLOG 290): **which of a long handling's photos go.** Decision 4's order took them from the oldest on, so on a full log somebody who came
in the middle of a long noise was in none of the photos that were left, while its beginning and its end were. Now, among the photos of one handling, each time the one
goes whose neighbours in the log are closest together in time, so that those left are spread over the whole of it: in eight hours with
a photo every 20 seconds and 450 places about one a minute. A handling's first record, with its count, and its last go only when no photo between any may, the
oldest first. **Of photos alike close, those that iCloud has go first,** so what is on this iPhone alone stands better. No stretch of the night is emptied for
it: taken all before the others, they would leave a visit from before a network was cut in no photo on this iPhone. The classes, their order, and what is
never taken are as they were; so is the order for the 2 GB of photos and clips, which takes a flood's oldest first. Test: `Item290LongFloodTests`.

Amended 2026-12-24 (1.17, BACKLOG 290; approved by the developer, 2026-12-24): **of a long handling's records, those that have no picture go before its photos,** the closest
together first; its first record and its last stay as above. A record has none where the attempt failed and there is no file, no thumbnail and no receipt of an upload. The
failure alone does not say so, since a photo can still come late, and a record with neither a photo nor a failure counts as a photo: it is not finished. Test: the same.

Amended 2026-12-24 (1.17, BACKLOG 290; approved by the developer, 2026-12-24): the record of a flood that still goes on, which counts its triggers, is never taken; once the flood is
over it goes with the floods, as before. Nor is an event whose photo or clip is still being taken. And a persistent noise that nothing joined (ADR 0127) has none of the 50 places of
an armed session's first incidents. Tests: `Item290LongFloodTests`, `Item290NoiseThatPersistsTests`.
