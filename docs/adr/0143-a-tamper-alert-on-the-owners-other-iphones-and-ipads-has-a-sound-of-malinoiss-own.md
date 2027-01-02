# ADR 0143: A tamper alert on the owner's other iPhones and iPads has a sound of Malinois's own

- **Status:** accepted, 2026-12-27 (BACKLOG 290; for 1.18). It changes one thing of ADR 0045's decision 1, the sound of a tamper alert; its level, its
  words and what iCloud sends stay as they are.
- **Date:** 2026-12-27

## Context

A tamper alert on the owner's other iPhone or iPad had the standard sound, so it sounded like any message. The developer asked for a sound by
which one knows that it is Malinois. The sound could be named in what iCloud sends, but a change there once stopped the alerts (ADR 0046). The
alert extension already decides how an alert is shown (ADRs 0045 and 0061), on the device that shows it.

## Decision

1. **The alert extension gives Malinois's own sound to an alert that it shows Time Sensitive and that came with a sound:** a tamper alert, and
   the test alert, which is there to show how one arrives. An alert sent without a sound stays without. One of a burst comes quietly as before,
   and the one that sounds again after ten minutes has Malinois's sound. "Disarmed" and anything else keep the sound that was sent, so the two
   can be told apart by ear.
2. **No alert loses its sound over this.** iOS looks for the file in the app, so the app has it, and the extension names it only where it finds
   it there. Otherwise the alert keeps the standard sound, as it does where iOS shows an alert without running the extension.
   A file that iOS can't play would leave the alert silent, so a test opens the app's file the way iOS does, whichever sound it is.
3. **One file under one name,** made by a program and of nobody else's work. Another sound takes its place without a change to the code.
4. **Nothing changes in iCloud, and nothing on the Apple Watch:** the watch keeps its own sounds, since watchOS lets no app name one.

## Consequences

- Don't rely on hearing an alert: silent mode, the volume, a Focus and the notification settings still decide.
- Whoever is near the owner's other device and knows the sound knows what it means, as they would from the alert's words on its screen.
- Not taken: a critical alert, which would sound in silent mode too. It needs Apple's permission, and an alert can come from a pet or a lamp.
