# ADR 0131: The Mac verifier's check ends by itself, leaves nothing behind, and says what a reader would want to ask about

- **Status:** accepted by the developer, 2026-12-26, and as changed, 2026-12-27.
  It adds to ADR 0070's sections 5 and 6.
- **Date:** 2026-12-26

## Context

A recipient runs the verifier on a file that somebody else made. The check judged such a file correctly, but it could take very long over
one, it could leave files on the Mac, and it passed over some things that a careful reader would want to ask the sender about.

## Decision

1. **A check ends after 30 minutes at most.** It then says that it was stopped and that nothing was checked, with exit status 2. One
   limit ends every kind of long check, so no limit was put on what the shared code reads: the iPhone reads its own keys and signatures
   with that code, and a limit set too low there would make it refuse its own evidence.
2. **It leaves nothing behind.** When a check ends, by itself, at its limit or at Control-C, the programs it started are ended and what it
   unpacked is removed, whatever permissions the ZIP gave its folders. One place decides how the program ends: a stop heard before the
   report is printed counts, and otherwise the check's answer or the limit, whichever comes first. It ends only once the clean-up is done,
   for which it has a minute at most, so that a disk that doesn't answer can't hold it. It can wait longer only where macOS doesn't answer
   while the check makes its folder or starts a tool. After such a stop it prints no report; a stop during the printing ends it at once. A
   forced kill or a crash leaves it no time to clean up. A folder that could not be deleted is named at the very end.
3. **A link in place of the bundle's folder is not followed,** and a folder with more than one bundle is said to hold them. Nothing is
   checked in either case.
4. **An attachment of another length than the one signed is different,** and is not read.
5. **A signature on two lines is counted once,** and the report names the line that repeats it. It is no problem: a phone with a full
   disk can write one twice.
6. **The revisions of another record out of order are a problem,** as the shared record's are. Both are judged by the lines the report
   counts and prints, over all the keys, in the order that the keys' certified statements and the counters prove. Where nothing signed
   proves which key came first, which is a problem of its own, the index's order stands.
7. **The report says, as information:**
   - what an earlier signed revision of the event, in the same ZIP, said otherwise, each revision compared with the next. What Malinois
     itself adds or updates while an event goes on stands on a line of its own: `EvidenceFactRule` says of every signed fact how the app
     goes on with it, and the app's tests require a rule for each;
   - that the event began before Apple's certificate for the key that first signed it was valid, and more than a day before the phone's own
     time of that key, with the innocent reasons first;
   - which later key's statement named an earlier key's counters as retired;
   - in every report, that the README and any comment in the ZIP are neither signed nor checked.
8. **A sender's text is shown sign by sign.** In a name or a value from the ZIP, a run of spaces and the signs that show nothing, as far
   as Unicode names them or macOS 27.3 draws them so, are printed as codes, but for a mark that belongs to the letter or the heart before
   it; and a long one is cut and says how much of it is left out. A report with problems ends with a line of the check's own, so that its
   last word is never the sender's.

## Consequences

- 30 minutes are meant to be far more than a genuine bundle needs. One that needed more would get no verdict; none is known. They are the
  check's own: time the Mac sleeps doesn't count, and the clean-up and the printing come after them.
- None of the four kinds of information takes a PASS away. Each can be true of a genuine event, so the report gives the reader a question
  for the sender, not a finding.
- The first event after a restore or a move to a new iPhone can begin before the new key exists, since Malinois signs it once Apple has
  certified the key. That is why the report speaks only of more than a day, and names that reason first.
- An iPhone whose count went back at a forced restart on a version before 1.11 can have signed the revisions of one entry at counters that
  cross (ADR 0077). A ZIP that shows such an entry now ends in problems, also when it is a status entry and not the event itself.
- The iPhone app runs one of these changes: it reads a certification's and a signature's map in one pass, with the same answers as before.
- Not taken: a repeated line as a problem, since a genuine bundle would fail; the ZIP's size limit for a folder given directly, since
  nothing in one is read any more beyond what its signatures cover.
