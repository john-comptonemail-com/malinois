# ADR 0136: A clean-up of iCloud by hand is noted before its first deletion

- **Status:** accepted (the developer, 2026-12-27; decision 4 with "Never auto-delete", 2026-12-28; BACKLOG 290; 1.18, rows 11 and 102). Ruled by the developer in its designs, `docs/design/1.17/settings-defaults.md`, section 4, and
  `docs/design/1.18/three-small.md` (2026-12-23 and 2026-12-26). It states when a clean-up leaves an entry, in place of ADR 0084's decision 1 and its amendment of
  2026-11-14, and changes the daily rhythm of ADR 0114's decision 1.
- **Date:** 2026-12-27

## Context

"Free up iCloud space…" deletes the full photos and clips of older events from iCloud. Its entry in the Event Log came at its end, and only with a deletion that
iCloud had confirmed. The button showed only while "Manual only" was chosen, a setting that few would look for.

## Decision

1. **A note is saved just before the first deletion is sent:** the entry's ID, the age chosen, the time, this iPhone's identifier, and whether the entry stays on this iPhone.
   In the same moment the entry is tied to the iCloud account (ADR 0098), so it goes to none that is verified later;
   that tie stays while the note does.
2. **The entry is written under that ID.** With something deleted: the finished entry with its count. Where iCloud confirmed none of what was sent: that some may be
   gone. Where nothing was there: none. If Malinois was closed meanwhile, the next start writes that it was stopped, dated to the clean-up, once the log can be
   read; an entry that is in the log already is not written twice. The note goes once a saved log holds the entry. While the Keychain can't say which iPhone this is, the
   note waits for the next start. On a full log all entries of clean-ups that were cut off or not confirmed share one place until somebody has read them (ADR 0132, decision 6).
3. **Only files that iCloud has are asked to go.** iCloud's answer for a name that never existed could count as a deletion, and nothing would then ever read "Nothing was
   deleted."
4. **The button is always there,** greyed without verified iCloud access. "Manual only" is no longer offered, and "Keep forever" is called "Never auto-delete". Where "Manual only"
   was set, Settings shows "Never auto-delete", which does the same. It stays a value that can be read, since old entries name it. Claude had proposed to go on showing
   "Keep forever"; the developer pointed out that neither name says what the choice does.
5. **Where the automatic clean-up found nothing to delete, its next look through the old events comes after a week,** or at the next daily pass with another
   period. Old signs of life are still deleted daily.

## Consequences

- Whoever has the PIN can still delete older photos and clips from iCloud, never those of the last 30 days, and the Event Log normally says so.
- A photo can stay in iCloud about a week longer than the period, or longer while Malinois isn't opened.
- **Limits.** If Malinois is deleted before a clean-up ends, no entry says that it began. On a full iPhone the note may not be kept, and there, or while the
  Keychain can't say which iPhone this is, a second clean-up can take the place of a first one's note, so that only the second is told.
- The automatic clean-up keeps its own note (ADR 0114, decision 2): its period is in the log already.
- Tests: `Item290CleanUpTests` and `Item290NeverAutoDeleteTests`, red first.
