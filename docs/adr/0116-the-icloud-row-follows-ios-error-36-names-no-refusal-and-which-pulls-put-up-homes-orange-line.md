# ADR 0116: The iCloud row follows iOS, error 36 names no refusal, and which pulls put up Home's orange line

- **Status:** accepted (the developer's rulings of 2026-12-11 on BACKLOG items 262 (A), 273 and 274; of 2026-12-12 on 1.16's
  feature 1, Q2, Q3, Q5, Q7 and the Apple Watch's request; and of 2026-12-13: (b),
  the split; Q8 A; s3 accepted as a limit; (b), simplify, after the cut-back's follow-up look; (b), split again, after
  its end look's follow-up). The design is `docs/design/home-icloud-pulls.md`, cut back after gpt6.3-astra's end look
  and follow-up look of the first build (`claude/1.16-home-icloud`, `3db241e1`, never merged). It replaces ADR 0105's
  decision 5 where a lookup that names an account set the account state to available, and ADR 0107's decision 3 where
  every pull's outcome was shown. Feature 1's task 2 brought pull to refresh on Home (item 271's B; ADR 0107's
  decision 3); Home's five-minute read moved to the next release's rebuild.
- **Date:** 2026-12-13

## Context

TestFlight 94 (1.15) showed the iPhone Air's iCloud row green while iOS said the Apple Account needed attention: any
account lookup that named the account set the state to available. iOS's own "temporarily unavailable" showed as a
generic iCloud error. Home's orange line, "Malinois couldn't read all of your event log from iCloud…", showed when
nothing was wrong: the Event Log's own pull, cancelled as it closed (the 17 Pro's log of 2026-12-12), counted as
unfinished, as did the launch's and an alert's pulls and a pull iOS's account notice cut short. Apple's headers ask an
app to send no CloudKit request while the status is "temporarily unavailable" or iCloud answers error 36. A first
build did that, with a pause and its recovery. Two outside looks found the same three kinds of defect in it each time:
the recovery racing other triggers, error 36 lost before a reply is reduced, and a stop read as a failure. So the
feature went back to its design.

## Decision

1. **The row follows iOS alone.** Only iOS's status check sets the state Home, the arming list and the Event Log read.
   - A lookup that names the account asks iOS again while the state is not "available". Such a check joins a running
     one only if that check's answer can still apply, and notes nothing for the upload sweep. An answer set aside is
     followed by a fresh check unless a newer one runs.
   - "Temporarily unavailable", or a status check that throws error 36, is a state of its own: a display, in Q2's
     approved words, "iCloud needs attention - check iCloud in iOS Settings". It does not grey the test alert.
   - The Event Log's banner asks the owner to sign in only with no account.
2. **No pause.** Requests go on as in 1.15. Error 36 at an upload's record save or at that upload's lookup is a
   temporary result: no refusal named, an earlier reason untouched, the row left for a later sweep. Error 36 asks iOS
   again when its operation answers, and changes nothing else: at a record save (the evidence record, its photos, a
   fact, a status entry), a pull, the account lookup, the ARM tap's check and a test record. A listed subscription's
   error 36 fails no listing; only a test alert reads it. A test alert that did not send, after error 36 at any step,
   says Q2's words (Q8 A); a test that sent says sent (an account change during it aside), and a full iCloud and no
   answer say their own words. The Apple Watch skips its subscription listing while iOS says the account is
   temporarily unavailable, or its status check throws error 36, and shows "iCloud needs attention".
3. **Which pulls put up the orange line** (item 262's ruling A, with Q5 A): Home's own, the Event Log's (its opening,
   its pull-down and Retry) and Verify iCloud access's. The launch's and an alert's never do, and clear it when they
   finish as deep.
   - Only while the account is verified this launch, by a lookup that named it (the developer's ruling (b), simplify), as
     1.15's line did. A verified pull's real failure, at its own lookup too, is said. Without a live verification (a
     relaunch before the first lookup, after iOS's notice, another account named, signed out) a pull says nothing, and
     Home's row and Settings explain the account. A Verify that names another account notes it as its lookup's answer
     arrives, as any lookup does since item 277, so Home asks for a verification; Settings drops its "verified" caption
     when the verification goes.
   - A pull Malinois stopped changes nothing shown: its task cancelled, its lookup or lease made stale by iOS's notice,
     or error 36, each read where the step fails, so a real failure stays one. Since task 2's end look it merges nothing
     either, and every pull reads the status entries before the evidence (item 271's B, v1).
   - An unfinished outcome records how far it asked, and only a finished pull that asked as far clears it. An older
     read's failure is not shown over a later one that finished as deep.
   - Losing the verification clears the line, its count and its depth. The count of records a pull could not read is
     shown after any pull that finishes, a shorter one leaving the deeper retry up.
   Amended 2026-12-29 (1.18, BACKLOG 290): of two finished pulls that asked as far, the one that began last gives the
   count of records it cannot read. While there is such a record, the Event Log's "Since then" says "Nothing on this
   device" where it would say "Nothing".
   Amended 2026-12-30 (1.18, BACKLOG 290): a shorter pull can add to that count and never lowers it, since what a deeper
   one could not read lies further back. Only one that asks as far takes it back.
4. **The Event Log's reads.**
   - The opening read runs on the screen's own task, cancelled when the Event Log closes.
   - Its pull-down and Retry run their own read, under the screen's busy flag; Retry is not stopped by the close.
   - All three read only on an observed connection, checked after their sweep.
5. **Words.** The re-upload notice in the approved words, with none when nothing was queued again (item 273's (1)). The
   empty Event Log says "No events on this device yet" over "Your event log in iCloud hasn't been read yet. Pull down to
   try again." (Q7) while a restore is owed on a Pro installation verified this launch and no read of that account's
   has run to the end since the launch. **Amended 2026-12-22** (1.17, BACKLOG 290's second round; full-22, field-26; the developer's
   ruling): a restore need not be owed, and only a read that ran to its end in this visit to the Event Log counts, so an
   empty log is no all-clear while the read runs, offline, or after a read that failed. While a read runs, "Checking iCloud for
   new events…" stands at the top of the log, a filled one too, and keeps its room when it has ended. Offline a filled log still
   says nothing.
   **And a fresh start** (the same evening, after an independent look): the words ask for an installation verified before, not for
   iCloud's answer in this run, which offline never comes. That takes the place of limit 8 for the empty log's words; for a
   failure's line the limit stands. Signed out, or with another account named, a pull-down can't read, and today's words stay.
   **Amended 2026-12-24** (1.17's full review; the developer's ruling): they no longer stay. Once iCloud access has been verified, the
   empty log then says "No events on this device yet" over "Malinois can't read your event log in iCloud right now. Check iCloud in
   Settings.", and so it does where iCloud is restricted or the verification record is damaged.
   Amended 2026-12-29 (1.18, BACKLOG 290): the last read of a visit counts. One that didn't run to its end, as offline,
   takes back what an earlier one had confirmed; not one that was only cancelled.
   Amended 2026-12-30 (1.18, BACKLOG 290): so does the loss of the account's verification, until the log's next own read.

## Consequences

- **The ordinary case:** an Apple Account that needs its password shows orange "iCloud needs attention" until iOS says
  otherwise. Opening and closing the Event Log no longer flashes the orange line.
- **Limits:** the design's ten stated limits stand. Above all:
  - while iOS says "temporarily unavailable", requests still go and fail with error 36, against Apple's guidance, until
    the rebuild's single CloudKit runner gives the pause one gate;
  - an incident can reach iCloud before a missing alert subscription exists, so the other devices never alert for it.
    That one is an uncommon High, accepted by the developer as a limit until the rebuild orders setup before uploads; since 1.18 the alerts are set up at
    Verify and before what waits (ADR 0100, as amended 2026-12-27), and it can still happen where that setup has not worked within five seconds, or to a tamper in the seconds
    around a network's return;
  - a real read failure while the installation waits for its verified account (a relaunch, a notice) says nothing,
    as in 1.15 (limit 8, with ruling (b), simplify).
- **Outside this decision:** item 277 (gpt6.3-astra's i1, older than 1.16): each account answer is applied once, as it
  arrives, Verify's included, which makes the code meet ADR 0076's section 2 (`docs/design/identity-answers.md`).
- **Pointers, not amendments:** ADR 0076 (section 3, the temporary answer), ADR 0105 (decision 5), ADR 0107
  (decision 3).
- **Not chosen:** the pause and its recovery in 1.16 (the first build; the developer's ruling (b)); a read's own account
  state for the waiting case (gpt6.3-astra's follow-up advice; ruling (b), simplify, sends it to the rebuild); a row
  back at "resumed" (item 275's astra-5, Q4 B); Home's line saying "Pull down to try again" (Q3 B).
