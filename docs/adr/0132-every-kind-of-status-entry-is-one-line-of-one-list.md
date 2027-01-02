# ADR 0132: Every kind of status entry is one line of one list

- **Status:** accepted (the developer, 2026-12-24 and 2026-12-26; BACKLOG 290). It changes where the rules of ADRs 0088, 0109, 0113, 0114, 0115
  and 0125 stand in the code, and none of what they say, but for what a full log keeps (decision 6, beside ADR 0114's).
  Decision 6 amended (the developer, 2026-12-27): the clean-ups that were cut off share one place (ADR 0136)
- **Date:** 2026-12-26

## Context

A status entry is what the Event Log has beside the events: "Monitoring armed", a setting changed, a tripwire that was out. Each kind of entry
is saved as a short text. What Malinois does with a kind was written in eleven places: its words, its symbol, whether its row shows the whole
sentence, what Home makes of it, whether another device's copy is taken from iCloud, whether Home counts it as new, whether a full log keeps
it. Whoever added a kind had to know them all, and a place forgotten showed late: a kind missing in iCloud's list never reached another device,
and one missing in the list of whole sentences was cut in the middle.

## Decision

1. **One list, `StatusKind`, has every kind once, and each kind is one line:** the words, the symbol, the place on Home, whether the row shows
   the whole sentence, and marks for what is so for a few kinds only. A kind without one of the first four does not build. Whoever writes an entry
   names a kind of the list, never a text, and a test build stops where a text could not be read back.
2. **What is so for most needs no mark.** An entry goes to iCloud and is taken from it, is not counted as new, and gives way to newer ones on a
   full log. A kind that differs says so in its line, so that a forgotten mark never keeps an entry from the owner's other devices.
3. **The text of a kind never changes once a version has written it:** it is saved, sent, signed, and in every ZIP that was shared. A text that
   the list does not have, or that is spelled another way, is refused from iCloud; in this phone's own log it stays and is called an entry that
   this version does not recognize.
4. **An entry's own facts can add to the list's words,** as how long another screen was there, and can only make Home ask for the log where the
   list would not. Both stand beside the facts, in `Event` and in `HomeAfterDisarm`, not in the list.
5. **The kinds that carry a value keep their spelling and its bounds in `Event`.** The list asks it.
6. **What nobody has read yet, and says that somebody tried to get in, that evidence is gone or may not have got out, or how long in all
   nothing was watched, has places of its own on a full log:** ten for the tries and ten for the losses, so that no number of later entries
   takes it out before its owner is back. Since 1.17 wrong PINs on another pad than the armed screen's have the first ten; since 1.18 a
   refused face or finger, and a change of the faces or fingers enrolled, share them. Of most warnings only the first with the very same words
   has such a place; each wrong PIN, each line on signed records that are gone and each total of absences has its own. The clean-ups that were cut
   off share one. The ten are the first in the log's order, so a signer's line with an earlier date can take the tenth's place; the log then says
   that an unread entry is gone. A single absence has no such place.
   Amended 2026-12-29 (1.18, BACKLOG 290): the first ten wrong PINs on the armed screen that nobody has seen, each an event, have places of
   their own too.
7. **What an entry or event says beyond its kind is a fact of its own on the record, signed, and only where it is so.** 1.18 adds seven, in this
   order, after every fact there was: `soundHadNoReadings`, `visionHadNoCamera` and `armedByItself` on an arm, `volumeWentBelowHalf` on the entry of
   a low volume, `visionWatchedTheMove` on an event of Device motion, `camerasLost` on one whose files are gone, and `armedOnBattery` on an arm
   that began on battery with Power / Cable on. Each changes what this iPhone
   shows, so a ZIP without it would say less than the phone does. By ADR 0081's decision 4 a record without one is signed as before, byte for
   byte; so none is signed again for them. Their names and their order stay, since shared ZIPs have them, and a later fact goes behind them. They
   stay on this iPhone: iCloud's record has none of them. Four things are kept on a record and not signed, since Home alone asks for them, and the record's words are the same
   without them: that iOS didn't allow the microphone, on an arm at which Sound had no readings (`soundWasNotAllowed`), or motion data, on one at which
   Device motion had none (`motionWasNotAllowed`); that an event of Sound began as a noise; and that a low
   volume can't be compared with the arm's. The last two stand as `false` in the field that is signed where it is true.
8. **What Malinois does with a record because of what it is stands in one file too, `RecordRules`,** one function for each question: whether it
   goes up to iCloud as evidence or as a status entry, what the Watch is told, whether it is new, how a full log counts it, whether a ZIP shows it, whether it
   ends an armed session on another device's Home, how its row and its screen look. No label for a record: the answers differ on purpose. An
   interruption is evidence for its upload and an entry for the log's limits, and one label would silence its alert or change what a full log removes.
   The functions only read a record. What it is for its signature is not asked there.

## Consequences

- A new kind is one line, and the test table of every kind (`RecordTable.json`) then shows each answer it gives, from the saved text to the row.
- The rules stay where they were ruled: what a kind's mark means is written at the mark, with the function that obeys it.
- Seven kinds that never had a symbol of their own are named in the list with the one they always showed, so nobody sees a change.
- One change can be seen: a changed setting is shown whole in its row, at every text size.
- On a full log up to twenty of this iPhone's own hundred status entries can be such unread ones, and the rest give way a little sooner.
- Not chosen: a table that a file outside the code holds, which could be wrong without a build failing.
- Whoever asks what Malinois does with an interruption reads one file, not a dozen. The order of the uploads keeps its own (`UploadRules`), and so
  does what Home says after a disarm (`HomeAfterDisarm`): each is one place already.
- Tests: `Item290RecordRulesTests`, `Item290StatusKindTests`, `Item290NewKindsTests`, `Item290NewFactsTests`, `Item290RecordTableTests`, `Item290HomeAfterDisarmTests`.
