# ADR 0118: A PIN pad's answer counts only for its own visit, REC shows on every Malinois screen, and the Guided Access line comes first through calibration

- **Status:** accepted (the developer's ruling on 1.16's feature 5, task 1, BACKLOG item 276, 2026-12-16,
  after gpt6.3-astra's design follow-up look at `2110a1d`: task 1 built from its design page with the
  look's directions, without another design look; Home's one-at-a-time order set apart as task 4, with a page and a
  design look of its own); and for the Guided Access line's size the developer's ruling the same day: no larger than
  accessibility size 3. The design is `docs/design/pin-answers-and-rec-badge.md`. It supersedes ADR 0101's decision
  1 in part: calibration and the Calibrated card no longer show only item 120's notices.
- **Corrected 2026-12-19:** the first consequence holds for a pad's own visit; Home's part, a success answered just as
  Home's gate closes or Malinois leaves the screen, can still open the Event Log or Test Sensors until a later release
  (1.16's feature 5, task 4's limits). **Closed in 1.17** (BACKLOG 290; `docs/design/1.17/small-fixes-home.md`): Home takes
  an answer or a Cancel only from the opening of the gate that is up, and a tapped alert drops what an earlier answer would
  have opened.
- **Decision 1 corrected in 1.17, 2026-12-22** (BACKLOG 290): a departure does not always end a visit for good. When a pad is
  asked for while another screen is closing, iOS takes it away on its way up and brings the same one back. In 1.16 that pad came
  back dead: its title and Cancel, with Face ID on its symbol, no keys, and no answer taken. A pad brought back now starts a new
  visit, with its Face ID request and its keys. That holds only for a visit its departure ended: after the pad's Cancel or its
  success none begins. The first visit's request stays ended, so its late answer opens nothing in the second, and no key is drawn
  on the way out. The owner can be asked for Face ID a second time in that moment, as before 1.16.
- **Date:** 2026-12-16

## Context

Item 275's review of 1.15 (BACKLOG item 276's feature 5) and gpt6.3-astra's three looks at task 1's design found three
gaps. A PIN pad's answer could act after the pad's own visit had ended: a Face ID success after the pad's Cancel opened
the screen, the Guided Access notice or the protected data's notice made a new offer on a pad that was leaving, a
failure then drew keys on it, and an offer could be made while Malinois was not active (f5d2, f5d17, f5d18, f5e3). The
PIN reset's screen applied any answer its child screen handed it (f5d14). The REC badge showed on the arming screens,
the armed screen, Test Sensors, Home and the screens that cover Home at a disarm, but not on Settings, the support
screen, Change PIN, a set-aside log's Delete PIN pad or the first run's screens, though the camera can still be
stopping behind them after a disarm or Test Sensors (f5f2, f5d9, f5d28, f5r13); a badge moved onto a navigation stack
as its top inset covered Done and Share at the largest text (f5r8). And the line that Guided Access is off for this arm
showed on the countdown alone: an arm whose Guided Access ended during calibration said nothing on "Calibrating
sensors…" or the Calibrated card, nor on the stop PIN pad of an automatic re-arm (f5f3, f5d11 to f5d13).

## Decision

1. **A pad's answer counts only for its own visit.** A visit ends at the pad's Cancel and at its success, once and for
   good, and at its departure, unless iOS brings the pad back (corrected in 1.17, above); the pad's Cancel ends its Face ID request before its presenter's Cancel runs. With its
   visit ended a pad makes no offer, draws no key, takes no typing and reports no success, and the Face ID symbol, if
   it is up, stays through its departure. The background ends only the request out: a pad still up at the return has
   its keys. A pad offers Face ID only while Malinois is active; an offer that had to wait for that is made once Malinois is,
   and is the only offer becoming active makes. Which visit Home shows, and in what order Home presents its screens,
   is task 4's.
2. **The PIN reset's answers carry its count.** Every revoke ("Cancel reset", the background, the screen leaving, a
   save) moves the count on; each device-owner request carries the count from its start; an answer to a request begun
   at an earlier count changes nothing, the storage line included. The storage check at the save stays.
3. **REC on every Malinois screen the camera can be live behind (C′), with no wait.** Each presentation's root has its
   own row: Home's navigation stack (Home, the Event Log, an event's detail and a set-aside log), Settings, the support
   screen, Test Sensors, Change PIN through both its steps, a set-aside log's Delete PIN pad, Welcome, the first PIN's
   setup, the first run's Verify step and the trial welcome, besides the screens that had one. On a screen with a
   navigation bar the row is a row of its own above the bar, the screen laid out below it, so it is never over a title,
   Done, Share or Restore; elsewhere it is the row at the top that items 120 and 126 built (corrected 2026-12-16, in
   the round after gpt6.3-astra's end look, f5b1: that row is a row of its own above the screen too, the screen laid
   out below it, since in a top inset a scroll view painted under it). Test Sensors reads the
   engine's camera, which production shares with it; the screens with no engine of their own read the camera's signal
   set once at the app's root. Each row tells a test its place, except those of the first arm's briefing, the arming
   screens and the disarm pad, which tell it "REC" alone (gpt6.3-astra-f5c10). iOS's own screens cannot show it.
4. **The Guided Access line through calibration.** One rule for the countdown, "Calibrating sensors…", the Calibrated
   card and the stop PIN pad of an automatic re-arm: every arm going ahead with Guided Access off, the requirement on
   included. Guided Access is read again as calibration starts and just before the sensors start, which is before the
   card appears; the line shows the value read last. On those four screens the screen-recording line and the Guided
   Access line come first, under REC, whole and in view without a drag at every text size, drawn no larger than
   accessibility size 3 (the developer's choice, 2026-12-16): both then fit the smallest phone at the largest text,
   and the rest of each screen is drawn at the owner's size. The countdown's list no longer repeats the line; the stop
   pad draws the two lines in a region of their own above the pad, which scrolls in the room left below; the card's
   press is still a Touch trip.

## Consequences

- An answer given in the moment a pad leaves, by Cancel or by its own success, opens nothing and draws nothing; an
  owner who comes back to Malinois with a pad up is not asked twice. A reset answer from before "Cancel reset" or the
  background cannot grant the reset or show the storage line.
- The badge is on whichever Malinois screen is in front while the camera runs, from the first frame of that screen,
  and never covers its controls. The cost: screens with a navigation bar move down by the row's height while it shows,
  and a new sheet, cover or navigation stack must carry its row (the self-review checklist says so).
- At the two largest text sizes the two warnings are drawn smaller than the rest of the screen, at accessibility size
  3, still about two and a half to three times the standard size: no wording alone fits both whole on the smallest
  phone (measured 2026-12-16), and the armed screen's alert already stops growing for the same reason (BACKLOG 128).
- A change of Guided Access that iOS's notice does not bring is still caught as calibration starts and before the
  sensors start. A change in the last moment before one of those screens ends may never be drawn (the design's
  limit); Guided Access ending before the sensors start still writes no "guidedAccessEnded" record, a finding older
  than 1.16 filed to the rebuild's group 7.
- Not taken: B and B′, a wait before Home until the camera has stopped (the developer chose C′); one badge in a window above
  every screen (it covers a sheet's Done or iOS's indicators, and the privacy cover sits on the key window).
