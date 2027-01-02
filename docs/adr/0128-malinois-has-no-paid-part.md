# ADR 0128: Malinois has no paid part, and no screen names Pro

- **Status:** accepted; supersedes ADR 0009. Points 5 to 7 are replaced by ADR 0129 (2026-12-27, 1.18): the check is out of the code.
- **Date:** 2026-12-24

## Context

Since 1.3 every install has had all of Malinois for nothing (ADR 0009), but its screens still named Pro: a badge on Home, a row and
marks in Settings, two captions, the first run's iCloud step, and a purchase that added nothing. Some people bought it all the same.

The developer would rather have people use Malinois and help improve it than have them see a purchase and take it for the reason the
app exists.

## Decision

1. **Malinois has no paid part.** From the first release with this record, no screen names Pro, a trial or a price, and none offers a
   purchase. Gone are Home's badge and its line "Checking Pro status…", the purchase screen, Settings' row "Malinois Pro", the collar
   beside five controls, and the word in three texts.
2. **Nothing else changes.** Arming, detection, what is captured, saved, uploaded and recorded, and the alerts are as they were, and so
   are the settings.
3. **Somebody who bought Pro loses nothing.** The purchase still counts, and gives what every install has. ARM and the uploads do not
   wait for the App Store's answer on it, and if the App Store no longer knows it, nothing is taken away.
4. **The purchase ends as Apple advises.**
   - The first release with this record stops offering it. The support page and What's New say so, and that buyers keep everything.
     The app has no note on it.
   - The product stays on sale in App Store Connect for at least 31 days after that release. Until then an earlier version can still
     sell it, and a purchase made there counts like any other.
   - Then Apple is told, and the product goes off sale. Buyers keep their access, and their purchase stays known to the App Store.
5. **The check stays in the code for now:** `ProEntitlements` with `earlyAccessProgramOpen` true, the gates that ask it, and the
   texts that only an install without Pro could show. There is no such install. `Item290NoProTests` lists those texts, and fails if
   any other names Pro. A later release takes the check out.
6. **The Keychain's items stay,** the first launch's date and the membership (ADR 0009's decision 2). They go on being written.
7. **In the moment before the check has answered,** Home shows the iCloud line that follows it. ARM is greyed for that moment, as before.

## Consequences

- Nobody can pay for Malinois in the app any more.
- Until the check goes, Malinois still asks the App Store about the product at its start, though no screen shows it. Without an answer
  nothing is missing.
- What goes and what is left are in `docs/design/1.17/no-pro.md`.
- Apple's advice is in App Store Connect Help, as read on 2026-12-24: "Set availability for In-App Purchases" (tell people, and stop
  offering it in the app, at least 31 days before) and "In-App Purchase statuses" (customers who bought it keep their access).
- Not taken: all of it at once. About ninety places in the code ask for Pro, nobody sees any of them, and each is about what an armed
  iPhone does; they get a release's time and its whole review.
- Not taken: the purchase kept as support for the project, on a page of its own. It would still be a purchase in the app.
- Not taken: a note for buyers in the app. Everybody would read it, and it would name Pro once more.
