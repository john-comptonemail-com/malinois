# ADR 0107: The owner's other armed devices on Home, as it stands

- **Status:** accepted (round p; the developer, 2026-11-22;
  BACKLOG item 248). It supersedes ADR 0106 (2026-11-21, amended once on 2026-11-22) and restates its
  decisions as the code has them after round p, with rounds q's and r's corrections, so that one record says what
  Home's list does. Like ADR 0106, it amends ADR 0020's decision 4 (where the beat is read and what it shows); ADR
  0020's decision 5 (a beat never alerts) stands. ADR 0088's amendment (the event store keeps a listed device's arm
  record) reads "listed" as decision 1 here. Decision 3 changed in 1.16 (ADR 0116): only Home's own, the Event Log's
  and Verify's pulls put up the line, a pull Malinois stopped changes nothing shown, and Home can be pulled down to
  check again.
- **Date:** 2026-11-22
- **Summary:** Home shows, in plain view, each of the owner's other devices armed now, when it was last heard from and
  its battery. Home pulls records from iCloud when it asks for them, not on a timer, and nothing alerts.

## Context

Cut the network, or force a restart with the buttons, before touching an armed phone, and nobody is told (item 255's
M1). ADR 0106 (round n) put the answer the developer chose on Home: each other device armed now, with when it was last
heard from and its battery, read from the beat record each armed session already saves. The looks at rounds m10 and n
and at round o (gpt6.2-astra; BACKLOG item 248) found twelve things each, most in how Home learns which devices are
armed. Rounds o and p fixed them as the developer ruled. ADR 0106 had by then been corrected in place and amended once, and
the next change would have been a second amendment correcting the first. This record restates the design as it now
stands instead.

Facts the design rests on:

- Each armed session saves its latest beat over one record named for the session. The reader fetches that record
  whole, by name, under the verified account's lease. The record holds the battery level and whether the phone was on
  a charger. The time shown is iCloud's time of that save, not the armed phone's clock.
- Arm and disarm records reach the other devices only when one of them pulls. No subscription announces them, as one
  announces an interruption, a disarm signal and a test alert.
- A record names its device (the label in Settings, or the model when there is none), not the session its disarm ends.
- Home is shown without Malinois's PIN, and only while this device is disarmed.

## Decision

1. **Which devices are listed** (`Heartbeat.listedOnHome`). The list is read from the records mirrored to this device.
   For each device name, it takes the newest of that device's records that start or end its monitoring, newest by the
   time the device gave it:
   - "armed" starts it;
   - "disarmed" ends it, and so do "armingCancelled" (an automatic re-arm stopped with the PIN before it went live) and
     "reArmSkipped" (one the crash-loop guard skipped).
   A device is listed when that newest record is an arm; its row reads that arm's session. Two kinds of record are
   left out:
   - those that carry this device's own name, which are this device's own, come back after a reinstall. The name is
     the one this device last read: at launch, at each arm the owner starts, and when Settings closes;
   - copies another iCloud account supplied. Each copy is noted, when fetched, with the account that supplied it.
     Copies with no account noted stay in.
   The list is shown on Pro only, as a section below Home's status lines. There is no section when no device is
   listed.
   Since 1.15 (ADR 0113, BACKLOG item 265's group 4): devices are told apart by an identifier each makes for itself,
   records with none by name; every interruption, and a "reinstalled" record with the identifier, end a row too, "at or
   after" its arm; at most ten are listed. This limits "One name is one row" and the rows renamed or reinstalled devices
   left, below.
2. **What a row says, in the developer's words:**
   - the device's name;
   - "Last heard 4 min. ago, at 14:05": iOS's words for the time gone by, then the time, with the date before it when it
     is not today ("at Nov 18, 9:52 PM");
   - "Battery 64%, plugged in" or "Battery 64%", as of that beat. There is no battery line when the beat carried no
     level, or a level that is not a finite number.
   Before a device's first answer the row says "Checking iCloud", or, while the device is offline and nothing can be
   read, "Could not check iCloud". After that it shows the last answer until the next one arrives. A read whose failure
   arrives while the device is offline does not replace it, and neither does one that Home stops because it saw the
   connection drop. A failure that arrives while the device is online does, as a read that failed online: one that
   came before the drop, or after a drop and return within one screen update (a limit below). With no beat yet the row
   says "No heartbeat on record"; when a read fails while the device is online, "Could not check iCloud".
   Under the section: "A device that loses power or its connection, or is turned off, stops being heard from. Malinois
   sends no alert when it does."
   **Amended 2026-12-22** (1.17, BACKLOG 290's second round, field-15; the developer's ruling): where the last beat was more than
   15 minutes old as it was read, three beats missed, the row says in orange, read aloud as a warning, "Not heard from since
   2:04 PM. It may no longer be watching.", with the date where it is not today. By the time of the read, not the time now: an answer
   from before this device was in the background or offline says nothing new of the other.
3. **When Home pulls** (`pullForHome`). Each pull asks iCloud for the newest records of each record type in pages of up
   to a hundred, as a push's pull does, and stops between pages once a hundred readable records of a type are in;
   records it cannot read do not count, so a pull can ask for more pages. Evidence records come with their thumbnails.
   Home asks for a pull:
   - when it appears, unless the app is in the background;
   - when the app comes forward from the background;
   - when the Event Log closes, unless the app is in the background.
One of Home's pulls runs at a time. A pull asked for meanwhile is owed and made once the running one ends, if the device
   is online; when only the connection returns meanwhile, the running pull tries once more if it ended incomplete. A
   pull asked for while the device is offline is also owed, and is made when the connection returns while Home is open
   and the app is not in the background, or at Home's next request. A pull that did not run to the end (the connection
   lost part-way, an iCloud error) is owed the same way, asked again at once only when the connection came back while it
   ran. A skipped pull changes nothing that Home shows. A pull that runs leaves its outcome where Home and the Event Log
   show it, as every pull does. There is no pull on a timer.
   Since 1.16 (ADR 0116, BACKLOG item 262): only Home's own, the Event Log's and Verify's pulls put up the line, a pull
   Malinois stopped changes nothing shown, and only a pull that asked as far clears it. Since 1.16 too (BACKLOG item
   271's B, `docs/design/home-reads.md`): pulling Home down asks for Home's pull, its spinner following that pull.
4. **The reads** (`OtherDevicesSection.read`, run by Home). One task of Home's reads the beats. It runs outside Home's
   scroll view, and pulling Home down does not restart it (since 1.16). It reads each listed device's latest beat, one
   device after another; each read is an account check, then the fetch of one record. The reads start again when the
   list, the foreground or the connection changes, and otherwise five minutes after a round ends. No read starts while
   the device is offline, where a read could only fail, or while the app is in the background, except one as the app
   goes there (a limit below); the task ends at once when no device is listed. The reads go on while a sheet or cover
   is over Home, such as Settings or the PIN pad.
5. **No alert, no sound, no badge:** ADR 0020's decision 5.
6. **The row on an arm record's detail screen** (ADR 0020's decision 4) stays, with the battery line under it.
7. **On Pro, on the iPhone and the iPad**, where the reader has the verified account's iCloud. The watch shows nothing
   (ADR 0042: it reads no records).
8. **The event store** keeps the arm record of each device in decision 1's list out of the budget for other devices'
   status entries, and takes the next oldest entry in its place (ADR 0088, as amended). A merge that this budget hands
   back unchanged, every copy taken in being removed again, writes nothing to the event log and reports no new record;
   a merge reports only the copies the log keeps.
   Since 1.15 (ADR 0113, BACKLOG item 265's group 4): the arms it spares are those of the devices Home lists, at most
   ten.

## Consequences

- **The ordinary case:** away from home, the owner opens Malinois on the iPad. Coming forward pulls, and the iPhone at
  home is listed: last heard from three minutes ago, at 64%, plugged in. **A silenced phone:** its row keeps the time
  it went quiet, older each time the owner looks, until it arms or disarms again.
- **Limits.** The rare compound ones are stated, by the developer's rule of 2026-11-20:
  - Home left open in the foreground with the connection up lists a device that arms meanwhile at the next pull of any
    kind: the next coming forward, closing of the Event Log, push, Verify iCloud access or launch.
  - A pull reaches only the newest records of each type. It asks for them in pages of up to a hundred and stops between
    pages once it holds a hundred readable records of a type (Home's pulls and a push's) or six hundred (the deeper
    ones: the Event Log's, at its opening and on pull to refresh, Verify iCloud access, and a launch with an empty log
    or a restore owed), the rest of the page that crosses the number included. Records it cannot read (a kind of
    record a newer version wrote, a damaged one) do not count, so it reaches further when it meets them. A disarm
    further back leaves its device listed until a pull reaches it, and none reaches one behind seven hundred readable
    records of its type. That needs the disarm's own
    alert, whose pull would have reached it, missed or never sent (alerts turned off, the app closed from the app
    switcher, Background App Refresh off), and the newer records arriving before this device's next pull (rare
    compound). By another route, an arm uploaded after its disarm, across a page's cut-off, can list a disarmed
    device again at Home's pull after a deeper one (rare compound).
  - A pull owed while one of Home's runs is made when that one ends, even if the owner has meanwhile left the app, and
    so is the one more attempt after a return during a pull that ended incomplete; it then runs in the background for
    as long as iOS lets the app run (rare compound).
  - Home learns of the connection's return at a screen update. A connection lost and back within one update goes
    unseen: a pull it cut short is owed, not tried again at once, and is made at Home's next request; until then Home
    says "Malinois couldn't read all of your event log from iCloud". A return Home first sees as the app comes forward
    counts as one during the pull that coming forward starts, which then tries once more if it ends incomplete (rare
    compound).
  - A read whose failure arrives after the connection dropped and came back within one screen update replaces the
    row's last answer with "Could not check iCloud" until the next read, five minutes later (rare compound).
  - As the app goes to the background, a read can end before Home's task is cancelled and the next device's read
    start. The cancellation ends it: its fetch is not sent if the cancellation comes first, and nothing it answers is
    shown (rare compound).
  - A device that never ends its monitoring (lost, wiped, reinstalled, or renamed while armed) stays listed until a
    record under its name arms or ends monitoring. The store keeps its arm record, and nothing on Home dismisses a row.
    A "reinstalled" record does not end a row: it carries the reinstalled phone's name, often its model's, and could
    end the row of another, still-armed phone of that model.
  - One name is one row: two devices with the same name show as one, the newer, and when the newer ends its armed
    session the row goes, though the other is still armed; a device with this device's own name shows none (BACKLOG
    item 258's Codex-2).
  - A device's records are ordered by the times its own clock gave them. A clock set back between an arm and its end
    can show the wrong state until the device's next record (rare compound).
  - A label changed while a disarm is still waiting to upload sends the disarm under the new label, so the old label's
    row stays (rare compound).
  - While the file that notes each copy's account cannot be read (damaged, or before the first unlock), every copy is
    listed, whichever account supplied it (rare compound).
  - Anyone who sees this device unlocked sees which devices are armed: plain view is the developer's choice.
  - Nothing tells the owner when the beats stop, and the battery is as of the last beat.
- **Cost:** each pull asks for pages of up to a hundred records of each of four record types until a hundred readable
  records of a type are in, thumbnails included. Each read is an account check and the fetch of one record, every five
  minutes while Home is open and the device online. When a pull brings a copy the log does not keep (behind a kept arm,
  or past a full budget), the small file that notes each copy's account is written twice at each coming forward: the
  foreground's cleanup removes that copy's note and the pull writes it again.
- **Public text:** the sentences of README.md and SECURITY.md change with the TestFlight candidate's wording (the
  developer's rule of 2026-11-20).
- **Device checks on 1.14's TestFlight:**
  - with the iPhone armed, the iPad's Home lists it with its battery when the iPad's Malinois comes forward after the
    arm, and the line's time moves on;
  - the iPhone switched off, or put out of reach of any network, keeps its row with the time it went quiet;
  - once disarmed, its row goes when the disarm record reaches the iPad.
- **Not chosen:**
  - the list in the Event Log, behind the PIN: Claude's recommendation for round n, and option (b) after the look at
    round o;
  - a pull on a timer, for what each pull downloads;
  - an alert after a silence: ADR 0020's decision 5. Its measurement for 1.15 failed (2026-12-02), so it was to come in
    1.16, redesigned (BACKLOG item 265). **Not built, and not planned any more (the developer, 2026-12-28):** the usual cause
    of a silence is an empty battery, and an iPhone that is off shows nobody anything without its passcode. Back at the
    phone, the Event Log normally says that monitoring stopped, and after a restart when the iPhone started again. Measured
    for 1.15: a locked iPhone in Low Power Mode was woken for none of 142 heartbeats in a night, so it would have reported a
    silence that was none, and a false alarm is worse than none. A server of our own could watch for a silence, and would
    end the promise that an owner's data goes to their own iCloud alone. The first reason is the developer's; Claude had wanted to keep
    the alert for a later release. What stays: Home on the owner's other devices says when each armed iPhone was last heard from, and its
    battery;
  - the watch: ADR 0042;
  - ending a row on "reinstalled" (above);
  - a device told apart by an identifier of its own: records carry only a name, and a new field is a schema step.

## History

ADR 0106 (round n) decided the section and its words. Its amendment in round o added several things:
- Home's pulls when it appears and comes forward;
- the two records that end monitoring with no disarm;
- the account rule;
- the name read when Settings closes;
- "plugged in";
- no reads in the background.

The look at round o found that coming back from the Event Log pulled nothing and that a skipped pull was never made. It
also found that the section read each device twice, that Home pulled even in the background, and that the store's list
differed from Home's. Finally, it found that an unchanged merge was written and reported as new. Round p fixed each of
these. An Opus 5.5 subagent's look at round p, before the outside one, found that a pull cut off by the connection was
not owed and that an offline read replaced a row's last answer; round p fixed both. The look at round p found an offline
row saying "Checking iCloud", a reconnect during a failing pull and a read failing as the connection dropped, a merge's
count, this record's page bounds and two weak tests; round q fixed or corrected each, and states the account notes' two
writes as a cost. An Opus 5.5 subagent's look at round q, before the outside one, found that a reconnect during a pull
that ran to the end repeated it and that the next device was read offline after a drop; round q fixed both and corrected
this record's page bound. The look at round q found the reach of a pull stated in pages where the pull counts readable
records, three tests that could pass without their rule, and three timing cases around the connection's return and
the background; round r made the tests firm, corrected decisions 2 and 4 and the reach, and states the timing cases.
This record also states, as limits, the rare compound cases those looks found and the never-ending row.
