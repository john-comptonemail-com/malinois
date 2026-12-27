# ADR 0096: The journal is opened only as a plain file, and what an append may change in it

- **Status:** accepted (the developer, 2026-11-18; proposed the same day on
  the developer's ruling on gpt6.2-astra's look at round f,
  its findings f.5 and f.8, and a second path inventory; BACKLOG item 252, round g). It restates ADR 0090's decision 5
  as it now stands, that decision having been amended once and corrected twice, with two changes: the append and the
  checkpoint no longer follow a link in the journal's place, and an append that cannot look at the journal's last byte
  ends what is there. ADR 0090's other decisions stand, and so does ADR 0005, the journal itself, as amended.
  Corrected as its code was written (Claude, told to the developer): decision 2 said the append and the checkpoint both
  open the journal without following a link; the append does, and the checkpoint first looks at what is there,
  following no link, and reads only a plain file, as the launch's reading does.
- **Corrected** (1.14's round h; the developer, 2026-11-18; gpt6.2-astra-g.12, BACKLOG
  item 252): decision 2 said the checkpoint reads the journal "as the launch's reading does"; the launch's reading
  also reads where the look itself failed, and the decision now says so.
- **Amended 2026-12-23** (1.17, BACKLOG 290's full-180; the developer, that day): decision 1's line on Home no longer goes when
  Malinois closes, but once the Event Log has been opened after Home could show it.
- **Date:** 2026-11-18

## Context

The journal (ADR 0005) is the first place a record of this phone's is written: one line, appended and synced to the
disk before the event log's own write, so that a kill or a power cut in between does not lose the record. ADR 0090's
decision 5 said what Home is told when the journal cannot be read in full, and was changed at each of three looks: a
damaged last line that ended is said (round e); the checkpoint says a damaged line before it drops it, an empty line
counts, and the next append cuts a torn last line away so that it never becomes a line that ended (round f).

gpt6.2-astra's look at round f found two things in the append (BACKLOG item 252):

- The append opens the journal's path as it is, and so follows a link planted there, as an edited backup could plant
  one. The launch's reading refuses such a link and Home says so; that the append and the checkpoint still followed it
  was recorded as known (item 224's point 7). With round f's cut the append now reads the link's file and, where its
  last bytes are not a record, truncates it at the start of its last line: at its first byte where it has no newline,
  and no JSON file the store writes has one. Pointed at the event log, an add empties it; the add's own write puts it
  back from memory, and a stop before that write leaves a log of one line, which the next launch sets aside, the
  history gone.
- The append looks at the journal's last byte in one condition. When that look fails, it takes neither the cut nor the
  newline, and writes its line straight onto whatever is there: a torn fragment then swallows the new line (item 129's
  F1, left open for a look that fails).

## Decision

1. **What Home is told** (ADR 0090's decision 5, unchanged). When a launch cannot read the journal, because it is
   unreadable or is not a plain file, or when a line that ended does not decode, an empty line included, whether a
   launch or the checkpoint meets it, Home shows one line (until when: below), in the developer's words of 2026-11-16:
   "The event journal couldn't be read in full - an event recorded just before Malinois last closed may be missing
   from the log." A torn last line, one with no newline after it, says nothing, by design (item 144's F5).
   **Until when** (amended 2026-12-23): until 1.16 the line went when Malinois closed, so a start that nobody saw, a silent
   push's, used it up, and the log has no entry of the damage. Since 1.17 it is kept, also across starts, until the
   Event Log is opened, behind its gate, after Home was in front for a second with nothing over it. Looking at Home
   takes nothing away: anybody can look at Home. A log that a tapped alert opens before Home could be read leaves the
   line. A damaged line that Home was told of is not told again as the checkpoint drops it; new damage is, also where it
   is found while the log is open.
2. **The journal is opened only as a plain file.** The append opens the journal without following a link, and goes on
   only when what it has opened is a plain file. The checkpoint reads the journal only where a look that follows no
   link has found a plain file. The launch's reading (ADR 0090's decision 3) refuses whatever such a look finds not to
   be a plain file and reads otherwise, also where the look itself failed, as it does for every file read with the
   log: it has to tell a sealed file from a broken one. A link in the journal's place is
   removed by the append, the link itself and never the file it points to, and the journal begins again with the line
   being appended: a link has no bytes of its own to lose. A folder, or anything else that is not a plain file, is
   left as it is: the append fails, as one that cannot open the journal does (Home says the journal could not be
   written, and the record rests on the log's own write). The checkpoint leaves whatever is not a plain file where it
   is, a link included: the next append removes a link, and the next launch says what it cannot read.
3. **What an append may change** is the journal's own tail, and nothing else. It cuts away a torn last line (the bytes
   after the last newline, when they are not a record), ends a whole record that lacks only its newline, and adds its
   line. When it cannot look at the last byte, or cannot make the cut, it writes a newline first: the new line then
   stands by itself, and what was before it has ended, for a later read to say if it is not a record.
4. **The checkpoint** rewrites a journal it has read as a plain file: without the lines the log has saved, and without
   those that do not decode, having said the latter on Home first. It writes a new file of its own and puts it in the
   journal's place; it never changes the journal where it lies. A journal it cannot read is never rewritten.

## In three cases

- The ordinary case: the journal is a plain file, appended to and retired as before. Nothing changes.
- A theft: a forced restart in the middle of an append leaves a torn line. The next record's append cuts it away, and
  that record's own line is whole.
- The other person has had the phone's backup: a link stands where the journal was, pointing at another of Malinois's
  files. Home says at the launch that the journal could not be read in full. The next record removes the link and
  starts a journal of its own; the file the link pointed to is not read, cut or written.

## Consequences

- Not covered: a second name for one file (a hard link) is the same file to every check here; a restore makes none.
  And a link in the place of the folder the journal is in is followed, as it is for every file of the store's in that
  folder.
- The evidence signer's own file is still appended to through a link (item 224's point 7, its other place): left for
  that item.
  Since 1.15 (ADR 0113, BACKLOG item 265's group 4): the signer's file is opened as the journal is, and a link in its
  place is removed once the launch has answered whether an earlier install's evidence is there.
- An append whose look failed can leave an empty line, or end a fragment, which a later read says on Home: a notice
  where the alternative was a record's line lost.
- ADR 0090's decision 5 is marked as restated here, and ADR 0005's amendment of round f has gained the look that
  fails.
- Tests (`Item252RoundGTests`, round g), red first: an append with a link in the journal's place, the link's file
  untouched and the record's line in a new journal; a look at the last byte that fails, the new line by itself; the
  checkpoint with a link in the journal's place. Guards, passing before the fix too: a folder there, left, the append
  failing; an append to a journal that is there and empty, its line alone; the journal's line written from the
  store's own copy of the record. Round f's tests of the cut, the whole last line, the checkpoint's notice and the
  empty line stand.
