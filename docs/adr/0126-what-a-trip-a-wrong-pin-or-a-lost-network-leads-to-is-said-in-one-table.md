# ADR 0126: What a trip, a wrong PIN or a lost network leads to is said in one table

- **Status:** accepted (the developer, 2026-12-21 and 2026-12-24; BACKLOG 290). It changes where the rules of ADRs 0001, 0044, 0060 and
  0062 stand in the code, and none of what they say; what has changed in it since stands below
- **Date:** 2026-12-23

## Context

When something trips, Malinois decides whether there is a new record or an older one is added to, whether there is a photo or a clip and from
which camera, what is sent, and what shows and sounds. 37 functions and properties in eight files each held a part of that, and read the
settings, the network and the alarm for themselves. Nobody could read in one place what happens in a given case, or see that two places
answered the same question differently. What was up on the screen stood in several flags that had to be set and cleared together.

## Decision

1. **One table, `ResponseTable`,** with two questions: what is kept (the record, the photo or clip, what is sent, a quiet entry), and what shows
   and sounds. Each is asked at a named moment, such as "a trip arrives" or "the network is back".
2. **It answers and never acts.** It has no clock, timer, camera, screen or setting of its own. The code that records, photographs, sends and
   sounds asks it, and carries the answer out in the order it always had: the record first.
3. **It is asked with plain facts, gathered in one function,** `MonitoringEngine.situation()`. The three settings a response depends on are read
   in its file, `MonitoringEngine+Response.swift`, and in no other of the services.
4. **The alarm is one value, `Alarm`:** what is up, with a number of its own, its kind and what its photos came to; and, apart from it, a trip's
   warning that waits while somebody types a PIN. The one can end while the other still comes. **The network's loss is another,**
   `NetworkLoss`: since when, whether its alarm has started, and what the log says of it. What the screens read, whether a warning shows and which,
   are views of the first.
5. **Each full send to iCloud says whose it is:** a trip's, a persistent noise's, a flood's photo's, a "Signal loss"'s, a late photo's, one tried
   again, or a status entry's. The network's alarm is decided by it: of the sends that fail, only a trip's own can start it.
6. **What is no response stays outside:** counting the trips, running a capture and what one camera's failure leads to, saving and joining
   records, whether and when a send may go, and playing the siren. The table is given their results.
7. **A static rule of the release tools, "response-rules", keeps it so:** it fails if one of those settings is read elsewhere among the
   services, if one of the old rules that are gone comes back under its name, or if the table gets a clock, a task or the settings.

## The table

As 1.17 has it, with what 1.18 changed. Comments in the code and in the tests name its rows. "The switch" is *Alarm on suspected attack*, which starts off on a new install.

**What is kept**

| Row | What happens | In the Event Log | Photo or clip | Alert on the owner's other devices |
|---|---|---|---|---|
| **1** | A tripwire trips, or Sound hears a noise that persists (ADR 0127) | A new event, saved before the camera starts | What is chosen in Settings. A photo instead of a clip in Siren mode, while a siren sounds, while the network's alarm is up, and where there is no room for a clip | At once |
| **2** | A trip while the photo or clip of row 1, 3a or 4 is being taken | The tripwire's name is added to that event at once | None of its own. An Until clear clip goes on longer | None of its own |
| **3a** | The trip with which a flood begins | A new event, which becomes the flood's | As row 1 | At once |
| **3b** | A later trip in the flood | Added to the flood's event, which counts them: "sustained ×12" | A photo at most every 20 seconds, each an event of its own | With each of those photos |
| **4** | A wrong PIN on the armed screen, also while a photo or clip is being taken | A new event | One photo, from the front camera. While a photo or clip is being taken it comes afterwards, for the last such wrong PIN | At once |
| **5** | The network's alarm starts (rows E and F) | "Signal loss"; one lost network has one, however often its alarm starts. A quiet entry when that network is back. Three in an armed session; the fourth leaves a quiet entry that says that later ones are not recorded | One photo, if no trip led to the alarm | As soon as it can be sent |
| **6** | The network has been gone for 30 seconds, and no alarm has started for it | A quiet entry, and one when it is back, with how long it was gone. Three such losses in an armed session; the third entry says that its return and later ones are not recorded | None | None |
| **7** | Malinois leaves the screen | "Monitoring interrupted", and a quiet entry when it is back, with how long nothing was watched. Five in an armed session; the sixth leaves a quiet entry that says that later ones are not recorded | None | At once, for those five |
| **8** | Guided Access ends, the iPhone runs hot, its battery or volume is low, a tripwire stops working, its clock is changed, and the like | A quiet entry, each under its own conditions | None | None |

Which of rows 1 to 4 it is, asked in this order:

1. A wrong PIN: row 4.
2. The photo or clip of row 1, 3a or 4 is still being taken: row 2. A noise that persists waits instead, until no photo or clip is being taken, and is row 1 then.
3. Any other trip is counted. A flood is more than 10 trips of one tripwire within a minute, or more than 15 trips in all. Within both limits: row 1.
4. Over a limit, with no flood going on: row 3a.
5. Over a limit in a flood: row 3b. But row 1 for a tripwire that is within its own limit and has begun no event in the last minute.

Only what is counted in step 3 leads to a flood. A flood is over 30 seconds after the last trip that was added to it, or after its first photo or clip.
**Amended 2026-12-27** (1.18; the developer, 2026-12-28): all of a flood's times run on the clock that no setting moves: the minute, its photos, its saves and its sends.

**What shows and sounds**

| Row | When | On the screen | Siren | Until |
|---|---|---|---|---|
| **A** | A trip in Stealth | No message | None | |
| **B** | A trip in Alert | The owner's message | None | 8 seconds after the last trip, or after its photo or clip |
| **C** | A trip in Siren mode | The owner's message | Quiet for 10 seconds, rising for 10, then full. With the quiet start off, full at once | 28 seconds after the last trip, or after its photo or clip. With the quiet start off, 8 |
| **D** | A flood, with the switch on | "SUSTAINED TAMPERING DETECTED", in every mode | Full at once in Siren mode, none in the others | As row C in Siren mode, as row B in the others |
| **E** | The network is gone, with the switch on: for 30 seconds, if Motion has not tripped in the last 10; or for 2 seconds or more once a trip's new event has been handled | "POSSIBLE SIGNAL INTERFERENCE", in every mode | Full at once, in every mode | The right PIN, the network's return or two minutes, whichever comes first |
| **F** | A trip's record fails on the network in its first full send, though the iPhone shows a network, with the switch on | As row E | As row E | The right PIN, two minutes, or the network lost and back |
| **G** | Anything else | Nothing new | Nothing new | What is up goes on |

A wrong PIN counts as a trip here. A noise that persists leads to row B in Alert, and to nothing in the other modes.

- **When it starts.** Rows A to C, and row E after a trip, once the event's photo or clip is done; during an Until clear clip the message comes after 3 seconds. Row D does not wait for a photo or clip; row E with no trip waits only for one that is being taken.
- **Two at once.** The network's alarm takes over from a flood's warning, and a flood's from the owner's message. When it ends, what it took over ends with it.
- **While somebody types a PIN,** a new warning of row B or C waits: until the pad closes or 20 seconds after the last key, and at most 30 seconds from the pad's opening. Rows D to F do not wait. What is up goes on, and events and alerts never wait.
- **After the network's alarm** nothing is put back. A trip that came before its two minutes ran out does not start it again; a later one can.
- **The right PIN** ends whatever is up.
- **The camera** is the one chosen in Settings. Rear changes to front when a touch is among what started the event, and Auto takes the rear camera only while the iPhone lies on its screen. Where both are chosen, the photos of rows 3b and 5 are the front camera's, and so is everything on an iPhone that cannot run both at once. A new event that finds the camera taken, by a photo of row 3b or 5, by a wrong PIN's later one or by iOS, can get one photo later in place of its own.
- **What it takes.** An armed iPhone, the "Calibrated" card included; for row E without a trip, and for row F, that card gone. With Camera off there is no photo or clip, and so row 3b has no events of its own and no alerts. Rows 6, E and F need a network seen since arming, and row F iCloud backup on. An alert needs iCloud access verified, iCloud backup and Cross-device alerts on; without a network it comes once the event has gone up.
- **Not in the table:** an armed session that ends without a disarm, because the iPhone restarted or Malinois was closed. It normally gets "Monitoring interrupted", with its alert, when Malinois next runs.

## Changed in the table since

- **Another tripwire in a flood** (2026-12-24; approved by the developer, 2026-12-21, and amended on 2026-12-23: the design's change 2). In a flood a trip only added its name to the
  flood's record. Now a tripwire has a record of its own there, with its photo or clip and its alert, unless it had one in the last minute or is itself over its limit of ten trips.
  With "Alarm on suspected attack" on it brings the flood's warning back at once, as a trip that joins does. Its
  other trips join, as before. Its records count and not its trips, so that trips which join never keep a later one from having its own. What joined a photo being taken is no
  record of its own. And a flood's photo that a touch brings is the front camera's where Rear is chosen, as every other photo that a touch starts. **Not
  taken:** a record for each trip of another tripwire, since the log has room for a limited number of records.

- **A lost network is in the log** (2026-12-24; approved by the developer, 2026-12-21, with its words: the design's change 6). A loss of 30 seconds with no alarm left nothing. Now it has a
  quiet entry, and one when the network is back, with how long; three such losses in an armed session, counted apart from "Signal loss", the third with neither its return nor later
  ones. A loss that sounded the alarm has its return too. The loss has a clock of its own, which no setting moves, so that it is written with the switch off, during a clip and under
  the "Calibrated" card; one whose timer comes late is settled before the loss is over, at the network's return and at the disarm. iOS's first report of a network counts as one seen.
  **Not taken:** more than three, since the log has room for a limited number of quiet entries; and a return made up at a disarm.

- **"Alarm on suspected attack" starts off on a new install** (2026-12-24; approved by the developer, 2026-12-21). It takes the place of ADR 0001's default. With it on, a router that
  restarts sounds the siren in an empty room. With it off, a lost network is in the log (above), and Alert and Stealth never sound a siren. **An update keeps a phone's
  setting.** Asked once, as the settings are first read after the unlock: the stored switch, also in settings too damaged to be read otherwise; else what the log last recorded of the
  protection settings; else on, if the phone has ever armed. A PIN alone does not tell, since one outlives a reinstall. The arming list's orange line on a switch that is off goes with it
  (ADR 0101): a new owner would be warned at every arm, and never see "Nothing to fix.". **Not taken:** off for everybody, which would take a siren from phones that count on it.

- **A warning that faded in a flood comes back** (2026-12-24; approved by the developer, 2026-12-21: the design's change 7). With "Alarm on suspected attack" off, a pause longer than
  the warning's time left it off for the rest of the handling, however long that went on. Now the next trip starts it again, as any trip's: it waits for typing on the PIN pad, starts
  quietly in Siren mode, and Stealth still shows none. It matters more since that switch starts off.

- **With no room for a clip, a photo** (2026-12-24; approved by the developer, 2026-12-21, with its words: the design's change 10). A trip whose clip had no room in the store that
  holds new clips had neither clip nor photo. Now the same capture takes a photo, or two with both cameras, before Sound gives up its microphone, and the record has the reason
  beside whatever became of the photo. The rule is the capture's own and not the table's, since the room is counted once the capture has begun. With it: a good start of both cameras took
  every camera line from Home, that of an earlier capture that could not be saved too; it takes only the lines that say that the rear camera is unavailable.

- **The right PIN marks nothing up to the last wrong one** (2026-12-24; approved by the developer, 2026-12-21: the design's change 9; it supersedes a part of ADR 0014). Two wrong PINs, and
  then the right one on the same pad, were all marked "You (disarm)", photos and all, whoever typed the wrong ones. Now a wrong PIN empties the pad's list of what
  the right one may mark, and its own record never joins it. The rule stands with that list, in `DisarmEntryCoordinator`, and not in the table: it alters what is marked, not what
  is kept or shown. It is one line because a trip's record joins the list in the step that takes the trip in (ADR 0122). **The cost:** the owner's own typo stays unmarked too. The mark
  says how the handling ended, and not who made each move.

- **The network's alarm ends two minutes after its start** (2026-12-24; approved by the developer, 2026-12-21, with its words: the design's change 3). With the alarm's switch on, a router that lost its power sounded the siren
  until its owner came back. The end is set as the alarm starts, on the clock that goes on while the phone sleeps, and nothing moves it: not a trip that joins, a flood, a closed pad
  or a warning it took over. Its timer can come late, after a call or a sleep, so whether it is over is asked before each start of the siren, those the siren makes by itself
  included, every five seconds while it sounds, and at Malinois's return to the screen. At the end nothing is put back.
  **Who may start it:** the network's own check once for a loss; a trip, when it is handled with the network gone; and the first full send of a trip's own record. No longer a retry, a
  departure's record, a flood's photo or a late one, which can fail at any time with nobody there. And not a trip that came before the last such alarm ran out: its photo or its
  send can end minutes later. A trip takes along how many alarms had run out when it came; if that number is another by then, it starts none. A count and not a time, so that
  no clock decides it.
  **One "Signal loss" for each loss,** however often its alarm starts, and one place among the armed session's three. A loss that has lasted 30 seconds while a failed send's alarm sounds is
  covered by it: no second alarm by itself, and its quiet entry. This supersedes parts of ADR 0001. **Not taken:** an end that a new trip moves, since a phone shaken by its own siren
  would then never stop; and an alarm put back after the end while the network is still gone, which is the router again.

- **A wrong PIN is always an event of its own, and a tripwire's name joins at once** (2026-12-28; ruled by the developer, 2026-12-25, and accepted, 2026-12-28). What came while a photo or clip was being
  taken was in memory alone until that ended, up to about two minutes with Until clear. Now a wrong PIN has its event, saved and sent, with the reason that the camera was busy; its
  typing is the running event's Touch, and keeps an Until clear clip going. Another tripwire's name is saved on the running event and sent once, without a photo, before the event's own
  full send, which is the one that can start the network's alarm. The same tripwire again changes nothing. In a flood a name that is new to its event is saved at once, where it waited
  with the count for up to two seconds or the next trip. **The cost:** one visit leaves more events; and a
  trip in the second or two in which a wrong PIN's later photo is taken finds the camera busy, as during any extra photo, and gets a photo afterwards in place of a clip. **Not taken:** a wrong PIN that joins the running event and is saved at once,
  since no alert would go out for it.

- **The siren's screen after a lost network says "POSSIBLE SIGNAL INTERFERENCE"** (2026-12-30; the developer). It said "DETECTED". A router that starts again, or a room without
  reception, looks the same to the phone, and the share sentence has said "suspected" all along. What the phone does is unchanged.

## Consequences

- The move itself changed nothing a person can notice. For each step the answers of the old rules, copied into the tests, are compared with the table's over every
  combination of what they depend on; and 22 tests written before the move go through the app and are the same after it.
- A change of what Malinois does when something trips is now a change of one row, and its test names the row.
- A search cannot find an old rule that is written again under a new name. For that there is a list, `docs/design/1.17/response-rules/build-notes.md`:
  each of the 37, the moment that answers it now, and a test that gets there through the app. Two of them, in the capture itself, stay where they
  are, and it says why.
- **Not taken:** a table that also acts, which would have to hold the order of the steps and could be tested only with a camera and a network
  beside it; and a file of data in place of code, since the compiler would then not say when a case is left out.
