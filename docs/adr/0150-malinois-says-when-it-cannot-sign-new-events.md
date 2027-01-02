# ADR 0150: Malinois says when it can't sign new events

- **Status:** accepted (the developer, 2026-12-28; BACKLOG 290 and 299). It adds to ADR 0066 ("The key"), changes that record's wait of a minute after a failed request, and changes
  ADR 0080's decision 1. Its decision 4 adds to ADR 0069's section 5
- **Amended** 2026-12-28, after a review by an AI model: decisions 1 ("the first turn of signing …", "if iOS says so only …", "Whatever way …"), 2 ("Apple asks for the same key …") and 4 ("if it is
  among the first ten …"), decision 5, and five of the consequences. Approved (the developer, 2026-12-29).
- **Date:** 2026-12-28

## Context

After a move to a new iPhone or a restore from a backup, App Attest no longer has the key that signed before. Without a connection Apple can't certify another, and nothing new
is signed until it does. Settings showed that a key was waiting, to whoever looked there. After sharing an event that was never signed, the screen said nothing.

That Malinois says itself when it can't sign was the developer's idea; Claude had proposed a text on the support page and an entry in the log in a later version.

## Decision

1. **Home says it while new events can't be signed for want of a key:** "New events aren't signed yet. Connect to the internet and open Malinois again, so that Apple can certify
   this iPhone's signing key." From the first request that failed, or the first turn of signing that ended without a key that can sign (the one in use is lost, no new one could be made
   and saved, or there is none and nobody asks for one, since the start couldn't read the Keychain or the log), until Apple has certified a key or a key signs. A first start with a
   connection shows nothing: Apple is asked, and nothing has failed. Nor is it said where App Attest has no key to give on this iPhone, since nothing the owner does helps there; if
   iOS says so only when a certificate is asked for, the sentence goes again. It isn't kept: the next start asks Apple first. It stands on Home alone, behind the notices on evidence
   that is gone. Whatever way a turn of signing took, its end says what is still wanting then.
   Amended 2026-12-30 (1.18, BACKLOG 290; the developer's ruling): where new events can't be signed and no connection would help, Home says that too: "New events can't be
   signed on this iPhone, so they are shared without the signed evidence ZIP." That is so where App Attest has no key to give on this iPhone, and where the signature file can't be read or written though the phone is unlocked, or the Keychain's list of keys not read: from a start on, before any entry comes. It goes once new events can be signed.
2. **Opening Malinois again asks Apple at once** where a key waits already. The minute's wait after a failed request stays only where the next try would make another key: Apple refused
   the last one, or none could be made or saved. Apple asks for the same key again after one error alone, "server unavailable"; after any other the key is given up, or a fault tied to
   that key could keep everything unsigned for good. The exception is an iPhone without App Attest: there the waiting key stays. That a key was given up holds beyond the next start only
   if the signature file could note it.
   Amended 2026-12-30 (1.18, BACKLOG 290): where something that is no plain file stood in the signature file's place, or the start waited for the PIN's question, the key
   is asked for as soon as that question has its answer (ADR 0113).
3. **After sharing an event of this iPhone's that was never signed,** to a destination that takes files, its screen says: "Sent without the signed evidence ZIP: this event isn't
   signed." Also for an event from before the first key. Not for another device's copy.
4. **The event log has one entry for each new key that takes the place of a lost one:** "Malinois has a new signing key. That is normal after a move to a new iPhone or a restore from a
   backup. If you did neither, someone may have restored this iPhone." What is owed stands in the certificate's own line of the signature file, so no stop comes between the two,
   and the entry's ID comes from the new key, so nobody can note it as written beforehand. There is none for an installation's first key, none after an ordinary reinstall, and none
   made up later for a key that an earlier version certified. It is written, held from the log's limit until it is noted, signed and sent to iCloud like the signer's other entries.
   Home asks for the log to be read and its button counts the entry. A full log keeps it until somebody has read it, if it is among the first ten unread entries of its sort, and of
   several new keys the first (ADR 0132). It isn't red, since everybody who moves to a new iPhone reads it.
5. **A new key that a turn of signing asked for, and that is lost before it has signed anything, is replaced only once Malinois comes to the front or starts anew.** The entry of
   decision 4 is a write of the log like any other, so each new key would otherwise bring the next, with a request to Apple, while nobody has the phone in hand. One that Malinois got
   as it came to the front can be replaced once more at once.

## Consequences

- There are faults with which nothing is signed and Home says nothing, since its sentence would advise what doesn't help. After a share the event's screen says that the ZIP was left
  out. **No longer so** since the amendment of decision 1, 2026-12-30.
- After a refusal by Apple, opening Malinois again within a minute asks nothing, and the notice stays until a later return. A refusal that would have passed costs a key: one a
  minute at most while Malinois runs, and one at each new start, since the minute is kept in memory alone. The iPhone's clock, set back, ends the minute.
- Where no new key could be made, opening Malinois again takes nothing back. The next entry that is signed does.
- If iOS never answers a request, nothing is signed until Malinois starts anew. Home says so only where a turn that lost the key had ended meanwhile. Nobody has seen that.
- The line after sharing says what was so when Share opened. An event that is signed while the sheet is open has its ZIP at the next share.
- Each return to the front without a connection makes one request that fails at once.
- After an ordinary move the log says two things: this, and since 1.17 that it may come from a backup (ADR 0076). Neither depends on the other. Neither comes after every
  restore, so a log without them can still be an older one; on another iPhone the missing PIN shows the move.
- A device with 1.17 or earlier doesn't show the entry. It says that a record in iCloud can't be read by its version, as for every kind of entry that is new in 1.18.
- A good key that is lost by mistake (ADR 0066: two "invalid input" in a row) has the entry too, and its "someone may have restored this iPhone" is wrong then. No iPhone has shown that.
