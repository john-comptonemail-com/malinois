# ADR 0020: The heartbeat: a beat every five minutes, a trail and a latest record

- **Status:** accepted; how long the trail is kept amended by ADR 0022; where the reader is and what it shows
  (decision 4) amended by ADR 0106 (1.14), superseded by ADR 0107: Home also shows each other device armed, with its
  battery
- **Amended 2026-12-22** (1.17, BACKLOG 290; full-90 of the full review): a beat's priority. It went at CloudKit's own,
  the ordinary one, which by Apple's page on `CKOperation` is discretionary and pauses while an iPhone is in Low Power Mode, so
  an armed iPhone could fall silent with nobody near it. It goes now at the priority the evidence has
  (`CloudExfiltrator.awaitedPriority`), and so does everything else the owner or an armed session waits for: the ARM tap's
  check, the alerts' setup and removal, the test alert, and every read. iCloud's clean-up of old photos, clips and heartbeats
  stays below it. Not measured on an iPhone, so the documents go on advising against Low Power Mode (the developer, 2026-12-22).
- **Amended 2026-12-28** (BACKLOG 290): the measurement that was missing. An iPhone with 1.17 on iOS 27.3.1 was armed on battery
  for one night with Low Power Mode on, and its log shows no two beats in a row missed; so from 1.17 on the documents no longer
  advise against the mode, and keep the advice for earlier versions (the developer, 2026-12-28). It was one night on one iPhone,
  and the log doesn't show a single missed beat, nor one that iCloud was too busy to take.
- **Date:** 2026-09-28

## Context

An attacker's best moves against an armed phone are to silence it: a forced restart, a Faraday bag,
destruction. Each leaves nothing on the phone's own record, and on Pro the cloud copy holds only
what went up before. Item 52 (filed 2026-09-01) made the silence itself evidence. The developer ruled
on the design pass (2026-09-28): a beat every five minutes while armed and
online, the reader on the arm record's detail, a beat that cannot be sent dropped and never sent
late, the battery and charging state in each beat; and, for how a reader finds the latest beat
when every field is encrypted, a per-session record saved over (choice (a) of three).

## Decision

1. **A beat every five minutes while a watch is live on a Pro session and online,** the first at
   go-live, so the session's latest record exists from the start. Numbered from 1; a beat that
   cannot go out still takes its number, so a gap shows.
2. **Two records per beat, one type (`TamperEventBeatV2`), every field encrypted:** the trail's,
   created once (`beat-v2-<session>-<n>`), and the session's latest (`beat-latest-v2-<session>`),
   saved over. The session is the id of the watch's "armed" record, which the owner's other devices
   already mirror. The trail is the durable history; the latest record is the one exception to
   write-once in the app's iCloud, and holds nothing the trail does not.
3. **Dropped, never sent late:** one attempt under a 30 s deadline, on its own path, so a failed
   beat is never counted as an evidence upload's failure (item 79's sweep reads those).
4. **The reader** is one row on an arm record from another phone, on Pro: "Last heard from", the
   latest record's server modification time, fetched by name. No record reads "No heartbeat on
   record"; a failed fetch reads "Could not check iCloud".
5. **Silent:** no subscription names the type, so a beat never alerts; a gap is never a siren on
   the phone (ADR 0001: no escalation on ambiguous evidence). Why no alert follows a silence on the owner's other
   devices either: ADR 0107, under "Not chosen" (the developer, 2026-12-28).

## Consequences

- A silenced phone leaves the time it went quiet, readable from any device on the account.
- Twelve small records an hour while armed. Nothing deleted old beats at first; since ADR 0022
  (1.5) the retention setting's auto modes delete a watch's trail once its last beat is older
  than the setting, and keep its latest record.
- Apple sees that the records exist and when they arrive, as with the disarm signal; SECURITY.md
  says so.
- The new record type must be deployed to Production in the CloudKit Console before a release
  carries it (the developer's step; Part 4 of `store/CLOUDKIT_SCHEMA_1_1.md` has the steps).
- The thermal state rides the beat (follow-up 1, after 1.4): each beat carries iOS's state in item
  38's words, encrypted, left out when it has no name. The field needs its own deploy to
  Production before the release that carries it (Part 5 of `store/CLOUDKIT_SCHEMA_1_1.md`).
- Not taken: one record updated in place with no trail (no history); the reader walking the trail
  by number (a fetch per beat); a plaintext, indexed session field (the platform learns which
  records belong together).
- Since 1.15 (ADR 0112, BACKLOG item 265's group 3): two beats in a row that miss iCloud while the phone shows a
  network, when each is sent and when its result comes, write a quiet status entry, and the next beat that reaches
  iCloud with a network showing in the same way its end (a beat sent or answered with no network counts for neither),
  with a length counted from the first of the two, leaving out time Malinois was off the screen, which can include
  time with no network (1.16: the developer's ruling on neon-10, BACKLOG 276); at most three such stretches an armed
  session, the third one's end not written; a beat
  that iCloud refuses for a full iCloud names it on Home; and the ARM tap saves, then deletes, one empty record of this
  type named
  `beat-check-v2-` and a random ID, which no version reads and no release build subscribes to. A beat still never
  sounds anything.
