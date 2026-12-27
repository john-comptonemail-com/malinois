# ADR 0121: The Proximity tripwire is taken out, and its name stays for older events

- **Status:** accepted; supersedes ADR 0064
- **Date:** 2026-12-22

## Context

The Proximity tripwire, on by default, needed an iOS feature that also acts on the display; ADR 0064 had accepted that. A check by the
developer on an iPhone with 1.16 (2026-12-22) showed that it costs more than the tripwire gives: its only entry of its own was a hand near the
top of the phone that neither touches nor moves it.

## Decision

1. Malinois never switches iOS's proximity monitoring on, not even for a moment to learn whether a device has the sensor. A static rule
   (`no-proximity-monitoring`) keeps it out of the app, its watch app and their extensions, and the release checks look for the switch's
   name in what ships.
2. Proximity is no tripwire: Settings, Test Sensors, the arming list and the engine go without it. The PIN screen pauses no tripwire any
   more. An iPad's two lines on having no such sensor go too.
3. The name stays a value of `SensorType` that is only read. An event from an earlier version, or from another device still on one, says
   "Proximity", is counted, shared and signed as before, and so is an entry that the tripwire was switched on or off.
4. Settings stored by an earlier version load without it, whether it was on or off, with every other setting as it was. The comparison of
   the protection settings passes it over, so no entry says that the owner switched it off.

## Consequences

- ADR 0064's limit is gone.
- A hand that comes near the top of the phone without touching or moving it leaves no event any more, unless Vision or Sound notices.
- An owner who had only Proximity on besides Touch has Touch alone after the update. The release notes say that Proximity is gone.
- The proof is a step on a phone: the Simulator has no such sensor.
- Not taken: keeping the tripwire with a way round that side effect, new and delicate code for one rare entry.
