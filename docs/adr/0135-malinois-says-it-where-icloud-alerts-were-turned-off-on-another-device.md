# ADR 0135: Malinois says it where iCloud's alerts were turned off on another device

- **Status:** accepted (the developer, 2026-12-27; BACKLOG 290; 1.18, row 26). The questions of its design, `docs/design/1.18/alerts-off.md`, are ruled by the developer
  (2026-12-26): the entry in the Event Log, asked for while armed too, and the words where only one of the two alerts is off. It ends the stated limit of
  ADR 0100's decision 3, and adds to ADR 0113's decision 6.
- **Date:** 2026-12-27

## Context

The owner's other devices are alerted because the iCloud account holds two alerts from Malinois, one for a tamper and one for a disarm. They belong to the account, so
every device on it can turn them off for all, and this iPhone's own switch goes on saying "on". Whoever carries the other device then takes the silence for a
quiet day. A setup at the next arm put the alerts back and said nothing.

## Decision

1. **Malinois asks iCloud for the two alerts:** as Home comes up and with the five-minute check while armed, at most every 15 minutes; at once, at most once a minute,
   where somebody pulls Home down or opens Settings' iCloud page. Not with the switch or iCloud backup off here, without verified access, without a network, or
   within a minute of a setup, a test alert or a change of the switch. The pauses run on the clock that no setting moves.
2. **Off counts only after two whole answers, ten seconds apart,** under the same account, with nothing of the kind begun between them. Off is an alert that
   isn't there, that is set to another kind of record, or that has no words. Every other answer changes nothing on the screen. Not every other
   change counts as off: a later version may have words of its own, and no device has shown yet that iCloud gives back every part as it was saved. A setup puts right
   what it can (ADR 0113, decision 6).
3. **Then it is said:** on Home, in Settings (the iCloud row and its page), and in the Event Log, once in an armed session and once between two, counted as new. "Once"
   is read from the Event Log itself, so nothing is saved beside it. Home's line goes with a whole answer that finds both, with a setup that worked, with the switch or
   backup turned off here, or with another account; not for want of an answer.
4. **A setup that finds the alerts gone writes that entry before it puts them back,** once it has asked a second time at once. With no answer the second time, the
   first stands: the setup acts on it, and the owner should learn of it. Within a minute of this iPhone's own last setup or change nothing is said, since iCloud's list
   may lag behind it. The setup goes by the newest whole list, since another device may have changed the alerts between the two.
5. **It is said only where the alerts were all set up once since iCloud access was verified** (ADR 0100, as amended). Without that nobody took anything away, and
   Malinois does the setup that is still to be done, and so it does where one of its own has failed and is still owed: the entry comes first then, as with any setup.
6. **Otherwise a look never turns the alerts on again.** The switch on another device is the quick way to end one alert after another from an iPhone left at home. An arm, a
   network's return, a test alert, Verify and the switch do so, as before.
7. **A setup saves an alert again that has no words or no sound,** beside those of ADR 0113's decision 6. Words that this version doesn't know are left alone.

## Consequences

- One request to iCloud each time, two where something is off; 32 in a night of eight hours armed.
- **Limits.** Not every change is noticed. That Home has no line is no sign that the alerts work, and no screen
  says so. No alert is no proof that nothing happened. On a full log an old warning that nobody has read can stand for a new one.
  In two rare cases the entry can speak of another device though no other device turned the alerts off: this iPhone's own switch did, but that couldn't be saved,
  iCloud's answer was lost and Malinois was then closed; or Malinois was started again within a minute of a setup, while iCloud's list lagged behind it.
- An iPhone updated from 1.17 has no note yet that the alerts were set up: if they are off then, its first look sets them up without a word.
- A later version that gave the alerts other names would read as "off" to every 1.18.
- Not chosen: that Home points to the other device's entry about its switch, which misses every other way and can't tell when the alerts are back; an armed iPhone that
  turns them on again by itself (decision 6).
- Tests: `Item290AlertsLookTests`, red first.
