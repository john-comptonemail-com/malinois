# ADR 0129: Nothing in Malinois asks for Pro, and a start does its work in a step of its own

- **Status:** accepted; replaces points 5 to 7 of ADR 0128.
- **Date:** 2026-12-27

## Context

Malinois has no paid part since 1.17 (ADR 0128), but the check for Pro stayed in its code, always answering "yes": about ninety places
asked it, among them the ones that decide what an armed iPhone watches, records and uploads. Its first answer was also the signal that
began four pieces of a start's work, two of which had no other signal.

## Decision

1. **The check is gone,** with the App Store, the trial and the texts that only an install without Pro could show. Each place that asked
   does what it did on every install. What stood beside the check there stays: the owner's switches, the settings having been read, the
   verified account, the backup rules, and an armed session being under way.
2. **A start does its own work in a step of its own,** once, a moment after Malinois's parts are built, with a screen or without: it listens
   for what the event log's limit removes, tries the automatic re-arm that is owed, asks for what waits for iCloud to be sent, and then
   reads iCloud. No automatic re-arm begins before that step, and since no screen says that one is owed, Malinois's coming on screen brings
   the step if it has not had its turn. For the same reason a re-arm that waited because the PIN could not be read yet is asked for again
   once it can, by iOS's notice or by Retry. It begins only with Malinois on screen.
3. **A disarmed iPhone runs no tripwire, camera or microphone,** whatever is switched on. The tripwires and the camera are in use from the
   arm to the disarm's last step, or while Test Sensors is open. While they are, two rules hold over what is saved: Touch is always on
   (ADR 0015), and Rear and Auto are Front while Vision is off (ADR 0012).
4. **The two Keychain items of the time when Malinois was sold stay where they are:** the date of the first start and the mark of Early
   Access. Nothing reads or writes them, and their names are never used for anything else. Malinois writes neither on an iPhone
   that first has it with 1.18 or later; the mark can still reach it through iCloud Keychain.

## Consequences

- Nothing waits for an answer any more: ARM works as soon as Home stands, and a push that starts Malinois reads iCloud at once.
- An entry written while Malinois is being built is sent to iCloud at once where iCloud backup is on, and found again by the start's own sending:
  at most one record in iCloud, and one alert.
- Somebody who bought Pro has what everybody has. An older version that is still on an iPhone tells Apple itself that a purchase was
  delivered; from 1.18 on Malinois doesn't ask the App Store about purchases.
- Not taken: the step's one signal, as first planned. A re-arm that never began would have been told nowhere.
- Not taken: the two Keychain items deleted. They hold nothing about the owner, and the mark also stands on their other devices.
