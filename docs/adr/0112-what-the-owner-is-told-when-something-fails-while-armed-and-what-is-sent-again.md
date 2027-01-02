# ADR 0112: What the owner is told when something fails while armed, and what is sent again

- **Status:** accepted (the developer's rulings on BACKLOG item 265's group 3, 2026-12-03,
  and on gpt6.2-astra's design look and its follow-up look, with the picks 2 A, 7 C,
  11 A, 17 a, 28 C, 32 a and 36 a; the design `docs/design/owner-told.md`); decision 4 amended in 1.17 (BACKLOG 290;
  the developer, 2026-12-21): a camera that did not start is Vision's outage too
- **Date:** 2026-12-03
- **Summary:** a refused photo or clip is reported; a disarm alert that failed is owed and sent again; the ARM tap
  checks that iCloud takes a save; Motion's, Vision's and iCloud's outages are written with their ends; an upload's
  record failing on the network goes loud before its photos; an armed session writes at most three Signal loss
  records; a skipped re-arm's notice is saved until the next arm. P-1 and P-2, which came with them, are fixes, in
  BACKLOG and the development record.

## Context

Seven gaps in what the owner learns, each found by a review. A photo or clip that iCloud refused after its record
landed was dropped: the event read "Syncing…" for good and Home said nothing (A6). A disarm's alert that failed after
its record landed was never sent again: the other devices saw the disarm at their next pull, with no alert (A9, P6).
The arm check named a full iCloud only after an upload or a test alert met it, so an owner whose iCloud filled since
armed to "Nothing to fix." (mythos-3). Motion wrote its first stall only, Vision wrote nothing when it stopped, and
nothing said when either worked again (mythos-5, Codex-4). On a network that takes requests and never answers, the
alarm waited for the whole upload's end, photos included, three or four minutes, and nothing said iCloud was out of
reach between trips (mythos-7). A network that came and went wrote a Signal loss record each time, all night
(glm-5.3-5). Home's notice of a skipped re-arm lived in memory, while SECURITY.md said it lasted until the next arm
(S6). ADR 0057's decision 3 stands: every new entry is a silent status entry.

## Decision

1. **A refused photo or clip** (RULED 7 C, 28 C). After the record landed, a file that iCloud refused (a full iCloud,
   a size limit, a rejected request, a permission failure, the encrypted-data reset) makes the upload "Local only", a
   refusal of the file, never of the record: it names no full iCloud and never goes loud. The event joins a list of
   refused events of its own, in memory, apart from the one refusal slot: Home and the arm check show today's general
   refusal line while the list or the slot holds one, the full-iCloud line while the slot holds a full iCloud's. An
   event leaves the list only when its own upload goes through in full or it leaves the log; a relaunch forgets the
   list until a retry of that upload is refused again. Every other failure of a file stays as before, pending and
   quiet. An upload sends no camera file whose receipt the log's copy already holds; a reset voids the receipts.
2. **A disarm's alert that fails once** (question 1). A disarm's or cancelled countdown's alert that fails after its
   record landed is owed: a list of event IDs in the settings store, at most 20, the oldest dropped first, written
   before the row is marked synced, read once the settings have loaded and never written while they wait for the
   unlock. Each sweep pass sends the owed alerts again, through a row's filters (in the log, the backup rules, not
   held for good, the pass's lease), before its late rule is taken: a row pending again goes as an ordinary upload,
   its alert behind its record; a synced one sends its alert alone, by the same record name. Owed alerts follow the
   pass's rules (three at a time, the closed door, the follow-up's wait, the late rule, which counts an owed one as
   landed for the stand-in), ask for a sweep and count in the follow-up's, and a pass counts as progress only what it
   did itself. One that went leaves the list; a muted one leaves once the pass's late alert went; a failed stand-in is
   owed, and none is sent after a wait iCloud named in the pass. The state push and the alert sent alone answer sent,
   failed with its class, or not asked for; both signal saves flag the encrypted-data reset.
3. **A full iCloud at the arm** (question 2, A; 3b; 11 A). (a) The owner's ARM tap, never the automatic re-arm, with
   the arm's Pro, backup on and verified iCloud access, saves one new empty record of the beat type, named
   `beat-check-v2-` and a random ID, create-only, in one attempt within 30 s on an operation of its own, as soon as
   the warm-up's account lookup answers, whatever the alerts switch says. Its answer is applied only while the
   lookup's lease is current: a full iCloud's refusal noted at once, a confirmed save clearing a full iCloud's refusal
   noted before it began, a reset flagged for the recovery, anything else noting nothing. After a confirmed save or a
   save with no answer it deletes that record once, by its name, under the same lease and with backup on. (b) A full
   iCloud's refusal of the "armed" record, of any status entry, of a disarm alert (behind its record or alone) and of
   a beat is noted as an upload's is, the record's answer first; a landed beat clears nothing. (c) The test's saved
   refusal (ADR 0105's decisions 3 and 5) is removed; a launch removes the key a 1.14 install left, unread.
4. **A tripwire's outages** (question 4: (a) as Sound, (b) yes; 36 a). Motion and Vision follow Sound's rule: an entry
   when an outage opens and one when it ends, with its length; at most three outages of each per armed session, the
   third's end not written; the disarm ends nothing; the app's time away is left out of a length. Motion's outage
   opens at its first stall, timed from the last real reading, and ends at the first reading after it. Vision's opens
   30 s after it stopped, once it had run in that armed session: stood down on battery under Battery mode Auto, or iOS
   interrupting the camera while Malinois is in front; it ends at the first frame Vision evaluates with the camera
   warm and its tap up. Sound's 30 s threshold pauses across a suspension and starts again on the return; Vision's goes on there (1.18).
   **Amended in 1.17:** a third cause, the camera that did not start. Each time the engine asks for the camera with Vision
   to watch, whether Vision has run in that armed session or not, a stop begins, and ends with nothing written when the
   camera runs; so however a start fails, it is Vision's outage after 30 s: "Vision tripwire unavailable while armed: the
   camera didn't start". An interruption by iOS is named as one; a stand-down on battery, or a photo or clip that has the
   camera as the 30 s end, ends the wait; a camera iOS refused writes nothing, the arming screen having said it. The cap
   counts all causes together. Not Vision's outage: a
   camera that runs without giving Vision a frame. A camera session that fails again within the minute in which it is not
   restarted counts from that failure (corrected 2026-12-22 with ADR 0008's decision 3; it was left out before). Versions before 1.17 cannot read the new kind on another device.
   **Amended 2026-12-22 (1.17, full-9):** a cable that slips out during the countdown is Vision's outage too. When the
   countdown begins the engine notes whether Vision was to watch; if so, and Battery mode Auto has the camera off at
   go-live, the stand-down counts from go-live though Vision never ran; and so does one that comes later, before
   Vision's first picture, from when it comes, a tap that gives no frame included (36 a stands for the missing frames
   themselves). A phone on battery as its countdown began writes nothing: its arming list said that Vision would be
   off. **Amended 2026-12-23 (the developer):** the same holds where iOS takes the camera before Vision's
   first picture, with Malinois in front: that outage too is named as iOS's interruption, and one that ends within the
   30 s writes nothing. **And of Motion (full-181):** once its open outage is 30 s old, the app's time away left out, the log says
   once: "Motion tripwire unavailable while armed: its readings stopped, and restarting it didn't bring them back", for
   the first entry ends in "was restarted". Past the cap of three it says so once more in the armed session, of a stall
   that grows as old, so that the log's last word is never "restarted" (an independent look, the same evening). **And
   of a capture that does not finish (full-193):** a photo or clip whose time ran out and that still has the camera is
   Vision's outage 30 s later, also where the next arm or the charger finds it still held, where Vision was to watch:
   "Vision tripwire unavailable while armed: a photo or clip that didn't finish still has the camera"; the first frame
   after the camera is free ends it. A camera let go within the 30 s writes nothing, and what follows has its own
   cause. Where the clip has the microphone, Sound's 30 s run too, its recorder left alone, and its existing entries
   say it. A frame that the camera handed over before a stop ends no outage (full-191). Versions before 1.17 cannot
   read Motion's and Vision's new kinds on another device. **Amended 2026-12-27** (1.18; the developer, 2026-12-28): stops of less than 30 s are added up and told once in an armed
   session (ADR 0148). **Amended 2026-12-28** (1.18; the developer, 2026-12-27 and 2026-12-28, in place of 36 a): a camera that runs and gives Vision no
   picture for 30 s is Vision's outage, whatever keeps the pictures away: "Vision tripwire unavailable while armed: the camera ran, but Vision got no pictures from it". A
   picture that arrives counts, though Vision leaves it out, as around a photo's light. One silence has one beginning and one deadline: the 30 s run from the last picture, or
   from the request for the camera, its start included, and only a photo or clip of Malinois's own begins them anew. iOS's interruption, the change to battery and another
   request don't, nor does a photo or clip whose time ran out as it lets the camera go. Whatever happens first once they are over tells of them: the timer, the check every
   five minutes, the next picture, a photo, another request, iOS's interruption, the change to battery, or the disarm; at most three outages in an armed session, as above.
   Time off the screen is left out, and what passed before it counts on after the return. The entry names iOS or the charger only where pictures still came until then, at
   most five seconds before; a longer silence keeps the cause that it had. Where Vision was not to watch and needs the camera no more, as with the charger gone again on a
   phone that was armed on battery, nothing is told. All of it is one value with one table (`VisionWatch`). (Until the looks at 1.18's cures there were two records of it, and
   between them a time could be lost.)
   Whether Vision was to watch is noted as monitoring begins too, for a charger that came during the countdown. And a silence of Sound whose last silent reading comes just
   before the 30 s are over is told as it ends, together with its end, but for the third. Such an entry has the time at which it is written, not that of the last picture or
   reading.
5. **A network that swallows requests** (question 5, A; 2 A; 32 a). (a) The full upload's record failing on the
   network is judged at once, before its photos, by today's rule, against the copy the upload was handed and while its
   lease holds; it goes loud once, and the upload's end never judges that failure again. The photos are still tried.
   (b) Two beats in a row that miss iCloud while a network shows (a network-class failure at the lookup or the save,
   or the deadline) write a quiet entry, timed from the first; the first beat that reaches iCloud after them writes
   its end. A failed lookup counts only for an armed session this phone bound to its verified account; iCloud's own
   answers end a run; an unconfirmed save, an account not ready and the app's own gates count for nothing. Part 4's
   cap and time away apply. On Pro with backup on only; never a siren (ADR 0020).
6. **Signal loss records** (question 6, A; 17 a). An armed session writes at most three Signal loss records, counting
   new losses only. Later losses sound the siren and show the warning as before, with no record, no frame and so no
   alert to the paired watch or the other devices; the fourth writes one quiet entry saying so. The count starts from
   zero at each armed session, the automatic re-arm's included.
7. **The skipped re-arm's notice** (question 7, B). Home's notice is saved until the next arm: set beside the memory
   flag, before the owed re-arm's marker retires, cleared at the next arm (even a cancelled one), and read once the
   settings have loaded.
8. **The privacy policy** (question 8) says that the ARM tap saves and deletes an empty record in the owner's iCloud.

## Consequences

- What the owner sees: Home's and the arm check's general line for a refused file, the event "Local only"; the other
  devices alerted at the next pass after a disarm alert failed, instead of never; the full-iCloud line on the first
  arming screen within about 40 s of the ARM tap; quiet entries for Motion's, Vision's and iCloud's outages and their
  ends; the alarm within about two minutes of a tamper on a network that takes requests and never answers, as the
  approved words say; three Signal loss records and one quiet entry on a night of Wi-Fi that comes and goes; the
  skipped re-arm's notice across a relaunch until the next arm. The new entries' words are the approved ones
  (`Event.swift`).
- The group's saved state grows by the owed list alone; the test's saved refusal goes.
- Limits (the design's sections 1 to 7): each refusal gets the general line, not its cause; an owed alert goes only
  when a sweep pass runs, the oldest of more than 20 dropped, and one that goes late reads on the other devices like a
  new disarm; the check proves only that a tiny record fits, and a delete that fails leaves one empty record nothing
  reads; a long clip moves the early alarm to about a minute after the clip ends, and a sweep's upload queued ahead to
  about three minutes; an iCloud stretch shorter than two beats writes nothing; past the Signal loss cap a real jam's
  loss has no record and reaches neither the paired watch nor the other devices; a device backup restored onto a phone
  brings the re-arm notice's flag back until the next arm. Rare compounds are named in the design.
- The end look's limits (gpt6.2-astra at `4ecfcaf0`, RULED A), each Low, one line each in the design's parts:
  - -1: a late disarm's stand-in not sent for want of a lease is not owed; the alert waits for the newer disarm's
    record, and is lost only if that never lands.
  - -3: a heartbeat that meets an encrypted-data reset reads it as iCloud's answer and runs no recovery, as heartbeats
    never did; SECURITY.md's recovery sentence names the writes that run it, and no heartbeat.
  - -6: a clip longer than the 3 s default, an open Vision outage and a plug-in mid-clip: the clip's frames end the
    outage early.
  - -7: a beat in flight at the disarm can still note a full iCloud, true at the time, after the next ARM tap's check.
  - -8 (suspected): a Motion stall during a background lapse can take one of the three entries; 1.14 wrote the first
    stall the same way; a question for a phone.
  - -9: after a reset, a late alert can go ahead of its restored record.
  - -10: an owed alert can be sent after its row left the log or Pro lapsed.
  - -11: a stand-in's success is not counted as a pass's progress.
  - -12: storage pressure can remove a Both capture's refused file, and a later upload of the record alone then marks
    the row synced and clears the line.
- Pointers, not amendments (the developer's rule of 2026-11-01): ADR 0001 (decisions on the escalation: parts 5(a) and 6),
  ADR 0020 (the heartbeat: part 5(b), and part 3's beat refusals), ADR 0105 (decisions 3 and 5 and its consequences:
  the test's saved refusal removed, "at another account" staying for the line in memory), ADR 0101 (decision 4: a
  test's refusal no longer outlasts a launch, and a file's refusal never names a full iCloud), ADR 0075 (sections 2, 5
  and 7: a landed file not sent again, a file's refusal "Local only", owed alerts in a pass; amended twice and
  superseded in part by ADR 0092, so its third change is here) and ADR 0092 (decision 2: owed alerts ask for a sweep,
  under a row's filters).
- Tests: `Item265RefusedFileTests`, `Item265OwedDisarmAlertTests` (with `Item187ReviewTests`' P6),
  `Item265ArmTapCheckTests`, `Item265TripwireOutageTests`, `Item265EarlyDecisionTests`, `Item265BeatOutageTests`,
  `Item265SignalLossCapTests`, `Item265ReArmNoticeTests` and `Item265OwnerToldWordsTests`; the undo list
  `undo_265told.py`.
- Not taken: leaving the missed alert as a limit (question 1); a new record type for the check (B, an irreversible
  Production schema step) or no check (C); keeping the test's saved refusal (3b); only each tripwire's first outage;
  ending the upload at the record's failure (5 B); one Signal loss record with a count (6 B, it rewrites a signed
  record) or no cap (6 C); the notice's sentence alone (7 A) or the notice read from the log (7 C).
