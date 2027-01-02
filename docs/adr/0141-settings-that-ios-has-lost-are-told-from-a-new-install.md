# ADR 0141: Settings that iOS has lost are told from a new install

- **Status:** accepted (the developer, 2026-12-26; BACKLOG 290). It adds to ADR 0055 (decision 1), ADR 0049 and ADR 0122
- **Amended** 2026-12-27, after the look at the branch that built it: decision 5's last sentence, and the first of the consequences. Approved (the developer, 2026-12-28)
- **Amended** 2026-12-28, after a third look at it: the second of the consequences. Approved (the developer, 2026-12-28)
- **Date:** 2026-12-27

## Context

iOS keeps all of Malinois's saved values in one file. If that file is gone, or iOS answers "nothing" for a while after an unlock, Malinois took itself for a
new install: Sound and Vision off, iCloud backup on, and no word of it. An armed session's marks lie in the same file. Nobody has seen it happen.

## Decision

1. **The canary (ADR 0055) says also that settings were stored here,** by its content. It is written so only by a launch that has read some, never as settings
   are saved: the canary reaches the storage at once and the settings a while later, and a power cut in between would look like a loss. A new install
   and a reinstall have no canary, and one that an earlier version wrote says nothing of it. It is written only where its content changes, whole and
   pushed through (ADR 0139).
2. **Where it says so and iOS has none, Malinois waits as for a locked iPhone,** saving, uploading and arming nothing, and asks once more when it is on the
   screen. If the settings are there, nothing happened.
3. **If there are still none, that is told as damaged settings are:** an entry, once for each loss, Home's line and the arming list's. The standard
   settings apply, with iCloud backup off, which Home says too.
4. **The standard settings are not stored** until the owner has been in Settings or has armed by hand, so that a later start finds the old ones should iOS
   have them again. The canary goes on saying "stored" meanwhile. Nor are they what a later change is compared with: with the owner's settings back, each
   of theirs would be told as switched in Settings. They are, from the moment on in which they are the owner's.
5. **A stopped armed session is told where its file or marks are there, and Malinois doesn't arm itself again** until then. The PIN's screen stands before any re-arm after a loss, so
   whoever gets there can arm by hand; Home and the arming list ask them to check Settings first. Damaged settings re-arm as before: there a stranger may be the one who opens Malinois.
   A re-arm that was still owed from before the loss waits as well, for a start at which iOS has the owner's settings again. Once the owner has been in
   Settings or has armed by hand it is given up, or its countdown would come by surprise.
6. The next arm doesn't waive Guided Access as a new install's first one does. The screen that asks for the kept PIN goes by itself if the settings
   come back.

## Consequences

- After a loss the stop's alert doesn't go out through iCloud, since nobody knows whether backup was on. A paired Apple Watch can still get it: that needs no
  iCloud.
- If a re-arm is still owed from before the loss, and Malinois is closed during a countdown that you began by hand, there is no "Arming did not complete". Nothing
  was being watched yet. As long as the settings are lost, Home says that Malinois is disarmed and that the settings were reset.
- A loss before the first start of 1.18 that reads the settings is not known as one.
- Not chosen: putting settings back from what the log last recorded, which lies in the same file, or from a copy of Malinois's own. The copy may follow if a
  loss is ever seen.
- Tests: `Item290LostSettingsTests`, `Item290LostWhileArmedTests`, `Item152SettingsGuardTests`.
