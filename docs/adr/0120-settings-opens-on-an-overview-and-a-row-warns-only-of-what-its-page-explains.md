# ADR 0120: Settings opens on an overview, and a row warns only of what its page explains

- **Status:** accepted; superseded in part by ADR 0128 (2026-12-24, below)
- **Decision 3 widened by ADR 0149** (1.18, BACKLOG 290): a minute without a touch closes Settings too, from any page.
- **Date:** 2026-12-22

## Context

Settings was one form of eleven sections, about 4,730 points tall on an iPhone 17 Pro that shows about 700. A setting that was
on but could not work, such as Camera when iOS refuses it or Vision while the camera is never kept warm, looked as it does when it
works, and Settings did not say so. A change that iCloud answers later belonged to the form: closing Settings lost its result,
and "Free up iCloud space" could be started twice. The developer approved the overview and every word on it on 2026-12-21
(BACKLOG 278, 279 and 290; the design, its reasons and what was turned down are in `docs/design/1.17/settings`).

## Decision

1. **Settings opens on nine rows in three groups,** Monitoring, Device and Malinois, each with its present value. Six open a page.
   Arming delay is the setting itself and opens a menu; Malinois Pro opens the Pro screen; Rate Malinois opens the App Store. No page
   opens another page, and none exists for one setting alone.
2. **A row shows its good value only when everything switched on behind it can work.** What can't work is said in amber, the worst
   first; what the owner switched off is said plainly. One list for each page serves both screens (`SettingsFacts`, plain values):
   the row says its first fault, the page says every one, with what to do. So a page is amber exactly when its row is. There are
   two exceptions: Siren mode's note on the clip settings, and a change that failed, whose row clears once its page has been seen.
   What only needs a moment, such as a network that is gone, is said plainly on both. Without Pro the iCloud row says "Backup is Pro",
   plainly too: both its switches are on by default, and backup's is not shown, so nothing there could end a warning.
   The first overview showed only the state of the iCloud account on its row. The developer asked that a row look good only when
   everything behind it is set up, and it became the rule for every row.
3. **It is still one visit.** The PIN alone opens Settings, once for all its pages; a face or a finger never does. Done closes it
   from any page, and so does Malinois leaving the screen. Changes are saved and recorded when Settings closes, not when a page does (ADR 0019). The REC
   row shows above every page (ADR 0118).
4. **A change that iCloud answers later belongs to the engine** (`SettingsChanges`), not to a page. It goes on when its page or
   Settings closes, can't be started twice, and its result waits until it has been on screen.
5. **Alarm on suspected attack is on Tripwire Response,** beside the notes that depend on it. This replaces the developer's ruling of
   2026-09-05, which had it under Arming.
6. **Rate Malinois is not shown under Guided Access,** where a tap could do nothing (ADR 0058's amendment).

## Consequences

- A switch is one tap further away than it was, and what is wrong can be seen without scrolling.
- Something new in Settings that can be on and not work needs its place in `SettingsFacts`, its few words for the row and its
  sentence on the page, all three approved by the developer.
- iCloud stays one page, so every direction to Settings → iCloud still holds.
- iOS ending Malinois while a change is under way still loses its result.
- An iPad's Proximity, which could not trip there, was to be such a warning (the developer, 2026-12-22). It went with that tripwire in
  1.16.2 (ADR 0121).
- A warning is told from a plain value by more than its colour: its triangle is spoken as "Warning".
- Not taken: iCloud split into four pages (perhaps after the iCloud rebuild); two pages for the general explanations, which
  stay beside their controls; a page for Arming, which would hold one setting; the Rate row on Help & feedback.
- Tests: `Item278SettingsRowsTests` (the rule, over every combination), `Item278SettingsToFixTests` (each page held to its row),
  `Item278SettingsOverviewTests`, `Item278ArmingDelayTests`, `Item278SettingsChangesTests`, `Item279RateRowTests`, and
  `Item278ReviewTests` and `Item278UnlockTests` for what 1.17's full review found.

## Superseded in part (2026-12-24) by ADR 0128

The row "Malinois Pro" is gone, so Settings opens on eight rows. "Backup is Pro" is left in the code for now; no install shows it.
Since ADR 0129 (1.18) it is out of the code, with every other text on Pro.

## Amendment (2026-12-27, 1.18; accepted by the developer, 2026-12-28): the tripwires' count, Device motion, and a note that is not a warning

- The Tripwires row counts the four tripwires that have a switch. Touch has none (ADR 0015); with the four off the row
  says "Touch only".
- Device motion, on, that can't trip is among the faults that decision 2 speaks of: first on the row, and in the arming list's words under its
  switch. Settings looks for its readings from its opening to its close, as the arming screen does. An arm has a look of its own, which Settings'
  close leaves alone.
- What a photo or clip does to Stealth's dark screen was half a sentence in its caption. Since 1.18 the page has a note of its own while Stealth is
  chosen and a photo can light the room, as the developer proposed; it is plain, since all works as it is set.
- Tests: `Item290ScreensSettingsTests`.
